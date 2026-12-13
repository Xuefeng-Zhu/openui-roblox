--!strict

local Model = require("./model")
local Json = require("./json")
local bundled = require("../library/default")

type Object = Model.Object
type Value = Model.Value

export type Signature = {
	keys: { string },
	properties: Object,
	required: { [string]: boolean },
	bindable: { [string]: boolean },
	returns: Object?,
}

export type Library = {
	document: Object,
	compareStrings: ((string, string) -> number)?,
	root: string?,
	components: { [string]: Signature },
	functions: { [string]: Signature },
	actions: { [string]: Signature },
	definitions: Object,
	unprefixed: { [string]: boolean },
}

local LibrarySpec = {}
LibrarySpec.builtins = table.freeze({
	Count = true,
	First = true,
	Last = true,
	Sum = true,
	Avg = true,
	Min = true,
	Max = true,
	Filter = true,
	Sort = true,
	Round = true,
	Abs = true,
	Floor = true,
	Ceil = true,
	Each = true,
})
LibrarySpec.actions =
	table.freeze({ Set = true, Reset = true, Run = true, ToAssistant = true, OpenUrl = true })

local function bindingNames(signature: string): { [string]: boolean }
	local names = {}
	-- A nested field may contain ':' and '|' but only the top-level prop can be a binding.
	local nesting = 0
	local quoted = false
	local index = (signature:find("(", 1, true) or #signature) + 1
	while index <= #signature do
		local char = signature:sub(index, index)
		if quoted then
			if char == "\\" then
				index += 1
			elseif char == '"' then
				quoted = false
			end
		elseif char == '"' then
			quoted = true
		elseif char == "{" or char == "(" or char == "[" or char == "<" then
			nesting += 1
		elseif char == "}" or char == ")" or char == "]" or char == ">" then
			nesting -= 1
		elseif nesting == 0 then
			local name = signature:match("^([%w_]+)%??:%s*%$binding<", index)
			if name then
				names[name] = true
				index += #name - 1
			end
		end
		index += 1
	end
	return names
end

local function signature(schema: Object, printed: string, returns: Object?): Signature
	local properties = schema.properties or Model.object()
	local required, bindable = {}, bindingNames(printed)
	for _, name in schema.required or {} do
		required[name] = true
	end
	for name, rule in properties do
		if type(rule) == "table" and rule["x-openui-binding"] == true then
			bindable[name] = true
		end
	end
	return {
		keys = Model.keys(properties),
		properties = properties,
		required = required,
		bindable = bindable,
		returns = returns,
	}
end

function LibrarySpec.refName(schema: Object): string?
	local ref = schema["$ref"]
	return if type(ref) == "string" then ref:match("^#/%$defs/(.+)$") else nil
end

function LibrarySpec.alternatives(schema: Object): { Object }?
	return schema.anyOf or schema.oneOf
end

function LibrarySpec.new(input: string | Object): Library
	local document: Object = if type(input) == "string" then Json.decode(input) else input
	local schema: Object = document.schema or {}
	local definitions: Object = schema["$defs"] or {}
	local components: { [string]: Signature } = {}
	local functions: { [string]: Signature } = {}
	local actions: { [string]: Signature } = {}
	local unprefixed: { [string]: boolean } = {}
	for name in LibrarySpec.builtins do
		unprefixed[name] = true
	end
	for name in LibrarySpec.actions do
		unprefixed[name] = true
	end
	for name, property in schema.properties or {} do
		assert(
			name:match("^[A-Z][%w_]*$")
				and not unprefixed[name]
				and name ~= "Query"
				and name ~= "Mutation"
				and name ~= "Action",
			"Reserved or invalid component name " .. name
		)
		local ref = LibrarySpec.refName(property)
		local rule = (ref and definitions[ref]) or definitions[name] or property
		local printed = (document.components or {})[name]
		components[name] = signature(rule, if printed then printed.signature or "" else "")
	end
	for name, definition in schema.functions or {} do
		assert(
			not unprefixed[name]
				and not components[name]
				and name ~= "Query"
				and name ~= "Mutation"
				and name ~= "Action"
				and name:match("^[%a_][%w_]*$"),
			"Reserved or invalid function name " .. name
		)
		functions[name] = signature(definition.params or {}, "", definition.returns)
		unprefixed[name] = true
	end
	for name, definition in schema.actions or {} do
		assert(
			not unprefixed[name]
				and not components[name]
				and name ~= "Query"
				and name ~= "Mutation"
				and name ~= "Action"
				and name:match("^[%a_][%w_]*$"),
			"Reserved or invalid action name " .. name
		)
		actions[name] = signature(definition.params or {}, "")
		unprefixed[name] = true
	end
	local root = if Model.isNull(document.root) then nil else document.root
	assert(
		root == nil or type(root) == "string" and components[root] ~= nil,
		"The library root must name a component"
	)
	return {
		document = document,
		root = root,
		components = components,
		functions = functions,
		actions = actions,
		definitions = definitions,
		unprefixed = unprefixed,
	}
end

function LibrarySpec.slot(library: Library, schema: Object): string?
	local ref = LibrarySpec.refName(schema)
	if ref then
		if library.components[ref] then
			return "component"
		elseif ref == "ActionExpression" or LibrarySpec.actions[ref] or library.actions[ref] then
			return "action"
		end
		return nil
	end
	local alternatives = LibrarySpec.alternatives(schema)
	if not alternatives or #alternatives == 0 then
		return nil
	end
	local common: string? = nil
	for _, choice in alternatives do
		local slot = LibrarySpec.slot(library, choice)
		if not slot or common and slot ~= common then
			return nil
		end
		common = slot
	end
	return common
end

function LibrarySpec.dataSchema(library: Library, schema: Object): Object
	local visited: { [Object]: boolean } = {}
	while not visited[schema] do
		visited[schema] = true
		local ref = LibrarySpec.refName(schema)
		if not ref or LibrarySpec.slot(library, schema) or not library.definitions[ref] then
			break
		end
		schema = library.definitions[ref]
	end
	return schema
end

function LibrarySpec.hint(name: string, sig: Signature): string
	local keys = {}
	for _, key in sig.keys do
		table.insert(keys, key .. (if sig.required[key] then "*" else ""))
	end
	return "Signature: " .. name .. "(" .. table.concat(keys, ", ") .. "). * marks required"
end

local function overlay(base: Object, changes: Object): Object
	local keys = Model.keys(base)
	local values = table.clone(base)
	if getmetatable(values) then
		-- Clone preserves metatables, but ordering belongs to this new object.
		setmetatable(values, nil)
	end
	for _, key in Model.keys(changes) do
		if values[key] == nil then
			table.insert(keys, key)
		end
		values[key] = changes[key]
	end
	return Model.object(values, keys)
end

function LibrarySpec.extend(library: Library, input: string | Object): Library
	local extra: Object = if type(input) == "string" then Json.decode(input) else input
	local old = library.document
	local document = overlay(old, extra)
	local schema = overlay(old.schema or {}, extra.schema or {})
	document.schema = schema
	document.id = extra.id
	document.version = extra.version
	for _, key in { "properties", "$defs", "functions", "actions" } do
		schema[key] = overlay((old.schema or {})[key] or {}, (extra.schema or {})[key] or {})
	end
	for _, key in { "components", "functions", "actions", "promptOptions" } do
		document[key] = overlay(old[key] or {}, extra[key] or {})
	end
	if old.componentGroups or extra.componentGroups then
		local groups = table.clone(old.componentGroups or {})
		for _, group in extra.componentGroups or {} do
			table.insert(groups, group)
		end
		document.componentGroups = groups
	end
	local extended = LibrarySpec.new(document)
	extended.compareStrings = library.compareStrings
	return extended
end

function LibrarySpec.default(): Library
	return LibrarySpec.new(bundled)
end

return LibrarySpec
