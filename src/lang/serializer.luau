--!strict

local Model = require("./model")
local Values = require("./values")
local Json = require("./json")
local LibrarySpec = require("./library_spec")

type Value = Model.Value
type Element = Model.Element
type Node = Model.Node
type Object = Model.Object
type Library = LibrarySpec.Library

local Serializer = {}

local function key(name: string): string
	return if name:match("^[%a_][%w_]*$") then name else Json.quote(name)
end

local function number(value: number): string
	if value ~= value then
		return "null"
	elseif value == math.huge or value == -math.huge then
		return if value > 0 then "1e999" else "-1e999"
	end
	return Values.numberString(value)
end

local function positional(signature: LibrarySpec.Signature, props: { [string]: string }): string
	local arguments = {}
	local last = 0
	for index, name in signature.keys do
		local argument = props[name]
		arguments[index] = argument or "null"
		if argument and argument ~= "null" or signature.required[name] then
			last = index
		end
	end
	return table.concat(arguments, ", ", 1, last)
end

function Serializer.tree(result: Model.Result, library: Library, state: Object?): string
	local lines = {}
	local named = {}
	local used = { root = true }
	local emit: (Value, boolean?) -> string
	local function element(node: Element): string
		local signature = library.components[node.type]
		if not signature then
			return "null"
		end
		local props = {}
		for _, name in signature.keys do
			if node.props[name] ~= nil then
				props[name] = emit(node.props[name])
			end
		end
		return node.type .. "(" .. positional(signature, props) .. ")"
	end
	emit = function(value: Value, entry: boolean?): string
		if Model.isNull(value) or value == Model.omit then
			return "null"
		elseif type(value) == "string" then
			return Json.quote(value)
		elseif type(value) == "number" then
			return number(value)
		elseif type(value) == "boolean" then
			return tostring(value)
		elseif Model.isBinding(value) then
			return value.name
		elseif Model.isElement(value) then
			if entry or not value.named or not value.id:match("^[%a_][%w_]*$") then
				return element(value)
			end
			local previous = named[value.id]
			if previous then
				return previous
			end
			local name = value.id
			while used[name] do
				name ..= "_"
			end
			used[name] = true
			named[value.id] = name
			table.insert(lines, name .. " = " .. element(value))
			return name
		elseif Model.isAction(value) then
			local steps = {}
			for _, step in value.steps do
				local args = {}
				for index, argument in step.args do
					args[index] = if step.name == "Run"
							or step.name == "Reset"
							or step.name == "Set"
						then argument
						else emit(argument)
				end
				if step.deferred then
					table.insert(args, emit(result.resolveDeferred(step.deferred)))
				end
				table.insert(steps, "@" .. step.name .. "(" .. table.concat(args, ", ") .. ")")
			end
			return if #steps == 1 then steps[1] else "Action([" .. table.concat(steps, ", ") .. "])"
		elseif Model.isArray(value) then
			local items = {}
			for index, item in value do
				items[index] = emit(item)
			end
			return "[" .. table.concat(items, ", ") .. "]"
		elseif Model.isObject(value) then
			local fields = {}
			for _, name in Model.keys(value) do
				table.insert(fields, key(name) .. ": " .. emit(value[name]))
			end
			return "{" .. table.concat(fields, ", ") .. "}"
		end
		return "null"
	end
	if result.root then
		local root = emit(result.root, true)
		table.insert(lines, 1, "root = " .. root)
	end
	if state then
		for _, name in Model.keys(state) do
			table.insert(lines, name .. " = " .. emit(state[name]))
		end
	end
	return table.concat(lines, "\n")
end

local precedence = {
	["||"] = 1,
	["&&"] = 2,
	["=="] = 3,
	["!="] = 3,
	[">"] = 4,
	["<"] = 4,
	[">="] = 4,
	["<="] = 4,
	["+"] = 5,
	["-"] = 5,
	["*"] = 6,
	["/"] = 6,
	["%"] = 6,
}

function Serializer.expression(node: Node, library: Library): string
	local function emit(ast: Node, minimum: number): string
		local value, binding = "null", 10
		if ast.kind == "literal" then
			value = if type(ast.value) == "number" then number(ast.value) else Json.encode(ast.value)
		elseif ast.kind == "ref" then
			value = ast.name
		elseif ast.kind == "assign" then
			value, binding = ast.name .. " = " .. emit(ast.value, 0), 0
		elseif ast.kind == "unary" then
			value, binding = ast.op .. emit(ast.value, 7), 7
		elseif ast.kind == "binary" then
			binding = precedence[ast.op]
			value = emit(ast.left, binding) .. " " .. ast.op .. " " .. emit(ast.right, binding + 1)
		elseif ast.kind == "ternary" then
			value, binding = emit(ast.test, 1) .. " ? " .. emit(ast.yes, 0) .. " : " .. emit(ast.no, 0), 0
		elseif ast.kind == "member" or ast.kind == "index" then
			binding = 8
			local host = emit(ast.value, binding)
			if ast.kind == "member" and ast.key.kind == "literal" then
				value = host .. "." .. key(Values.string(ast.key.value))
			else
				value = host .. "[" .. emit(ast.key, 0) .. "]"
			end
		elseif ast.kind == "array" or ast.kind == "call" then
			local args = {}
			for index, item in if ast.kind == "array" then ast.items else ast.args do
				args[index] = emit(item, 0)
			end
			value = if ast.kind == "array"
				then "[" .. table.concat(args, ", ") .. "]"
				else (if ast.prefixed then "@" else "") .. ast.name .. "(" .. table.concat(args, ", ") .. ")"
		elseif ast.kind == "object" then
			local entries = {}
			for index, entry in ast.entries do
				entries[index] = key(entry.key) .. ": " .. emit(entry.value, 0)
			end
			value = "{" .. table.concat(entries, ", ") .. "}"
		elseif ast.kind == "component" then
			local signature = library.components[ast.name]
			local props = {}
			for name, child in ast.props do
				props[name] = emit(child, 0)
			end
			value = ast.name .. "(" .. positional(signature, props) .. ")"
		end
		return if binding < minimum then "(" .. value .. ")" else value
	end
	return emit(node, 0)
end

return Serializer
