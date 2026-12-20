--!strict

local Model = require("./model")
local LibrarySpec = require("./library_spec")
local Schema = require("./schema")
local Errors = require("./errors")
local Dependencies = require("./dependencies")

type Node = Model.Node
type Object = Model.Object
type Statement = Model.Statement
type Diagnostic = Model.Diagnostic
type Library = LibrarySpec.Library
type Signature = LibrarySpec.Signature

export type Compiled = { statement: Statement, errors: { Diagnostic }, references: { string } }

local Compiler = {}

function Compiler.compile(raw: Statement, library: Library, final: boolean, references: { string }?): Compiled
	local diagnostics: { Diagnostic } = {}
	local inlineIndex = 0
	local limited = false
	local function report(code: string, node: Node, name: string?, path: string?, sig: Signature?)
		local problem = Errors.new(
			"parser",
			code,
			code:gsub("-", " ") .. (if path then " at " .. path else ""),
			raw.id,
			node.pos
		)
		problem.component, problem.path = name, path
		if name then
			problem.hint = if sig
				then LibrarySpec.hint(name, sig)
				else "Available: " .. table.concat(
					Model.keys(if code == "unknown-component" then library.components else library.unprefixed),
					", "
				)
		end
		table.insert(diagnostics, problem)
	end

	local compileNode: (Node, boolean, boolean, number) -> Node

	local function checked(
		node: Node,
		original: Object,
		name: string,
		sig: Signature,
		path: string,
		keepNull: boolean,
		silent: boolean,
		depth: number
	): (Node, boolean)
		if node.kind == "omit" or keepNull and node.kind == "literal" and Model.isNull(node.value) then
			return node, false
		end
		local rule = LibrarySpec.dataSchema(library, original)
		local function mismatch(): (Node, boolean)
			if not silent then
				report("type-mismatch", node, name, path, sig)
			end
			return { kind = "omit", pos = node.pos }, true
		end
		if depth >= 192 then
			return mismatch()
		elseif node.kind == "literal" then
			local recovered = Schema.recover(node.value, rule, library, final, keepNull, path)
			if recovered.bad then
				return mismatch()
			end
		elseif node.kind == "component" then
			if
				Schema.recover(
					Model.element(node.name, Model.object(), node.id, node.named),
					rule,
					library,
					final,
					false,
					path
				).bad
			then
				return mismatch()
			end
		elseif node.kind == "call" then
			if
				(node.name == "Action" or LibrarySpec.actions[node.name] or library.actions[node.name])
				and Schema.recover(Model.action({}), rule, library, final, false, path).bad
			then
				return mismatch()
			end
		elseif node.kind == "array" or node.kind == "object" then
			local slot = LibrarySpec.slot(library, rule)
			if slot == "action" and node.kind == "array" then
				return node, false
			end
			local sample = if node.kind == "array" then {} else Model.object()
			if slot or not Schema.typeMatches(sample, rule.type) then
				return mismatch()
			end
			if not LibrarySpec.alternatives(rule) then
				if node.kind == "array" and type(rule.items) == "table" then
					local items: { Node } = {}
					local bad = false
					for index, item in node.items do
						local value, invalid = checked(
							item,
							rule.items,
							name,
							sig,
							Errors.path(path, index - 1),
							true,
							silent,
							depth + 1
						)
						table.insert(items, value)
						bad = bad or invalid
					end
					return { kind = "array", pos = node.pos, items = items }, bad
				elseif node.kind == "object" then
					local properties: Object = rule.properties or {}
					local required: { [string]: boolean } = {}
					for _, key in rule.required or {} do
						required[key] = true
					end
					local rawEntries: { [string]: Node } = {}
					local keys = {}
					for _, entry in node.entries do
						if not rawEntries[entry.key] then
							table.insert(keys, entry.key)
						end
						rawEntries[entry.key] = entry.value
					end
					local entries = {}
					local bad, failed = false, false
					for _, key in keys do
						local item = rawEntries[key]
						local childPath = Errors.path(path, key)
						if not properties[key] and rule.additionalProperties == false then
							bad = true
							if not silent then
								report("type-mismatch", item, name, childPath, sig)
							end
							continue
						end
						local property = properties[key]
							or (
								if type(rule.additionalProperties) == "table"
									then rule.additionalProperties
									else {}
							)
						local value, invalid =
							checked(item, property, name, sig, childPath, false, silent, depth + 1)
						if required[key] and item.kind == "literal" and Model.isNull(item.value) then
							if not silent then
								report("null-required", item, name, childPath, sig)
							end
							value, invalid = { kind = "omit", pos = item.pos }, true
						end
						if value.kind == "omit" and property.default ~= nil then
							value = { kind = "literal", pos = item.pos, value = property.default }
						end
						if value.kind ~= "omit" then
							table.insert(entries, { key = key, value = value })
						else
							failed = failed or required[key] == true
						end
						bad = bad or invalid
					end
					for _, key in Model.keys(properties) do
						if not rawEntries[key] then
							local property = properties[key]
							if required[key] then
								bad = true
								if not silent then
									report("missing-required", node, name, Errors.path(path, key), sig)
								end
								failed = failed or property.default == nil
							end
							if property.default ~= nil then
								table.insert(entries, {
									key = key,
									value = { kind = "literal", pos = node.pos, value = property.default },
								})
							end
						end
					end
					if failed then
						return { kind = "omit", pos = node.pos }, true
					end
					return { kind = "object", pos = node.pos, entries = entries }, bad
				end
			end
		end
		return node, false
	end

	local function parameters(
		call: Node & { kind: "call" },
		sig: Signature,
		component: boolean,
		action: boolean,
		depth: number
	): ({ [string]: Node }, boolean)
		local silent = not component and not final
		if #call.args > #sig.keys and not silent then
			report("excess-args", call, call.name, nil, sig)
		end
		local props: { [string]: Node } = {}
		local failed = false
		for index, key in sig.keys do
			local rawArg = call.args[index]
			local path = Errors.path("", key)
			local rule = sig.properties[key]
			local required = sig.required[key]
			local value: Node? = nil
			local invalid = false
			if rawArg then
				value = compileNode(rawArg, component, false, depth + 1)
			end
			if not value or value.kind == "literal" and Model.isNull(value.value) then
				if required then
					if not silent then
						report(
							if rawArg then "null-required" else "missing-required",
							rawArg or call,
							call.name,
							path,
							sig
						)
					end
					invalid = rawArg ~= nil
					failed = failed or rule.default == nil
				end
				value = nil
			elseif
				not (
					component
					and sig.bindable[key]
					and (value.kind == "assign" or value.kind == "ref" and value.name:sub(1, 1) == "$")
				)
			then
				value, invalid = checked(value, rule, call.name, sig, path, false, silent, depth + 1)
				if value.kind == "omit" then
					if required and (final or invalid) and rule.default == nil then
						failed = true
					end
					value = nil
				end
			end
			if action and invalid then
				failed = true
			end
			if
				component
				and rawArg
				and (rawArg.kind ~= "literal" or not Model.isNull(rawArg.value))
				and not value
				and LibrarySpec.slot(library, rule) == "action"
			then
				value = { kind = "call", pos = rawArg.pos, name = "Action", prefixed = false, args = {} }
			end
			if value then
				props[key] = value
			elseif rule.default ~= nil then
				props[key] =
					{ kind = "literal", pos = if rawArg then rawArg.pos else call.pos, value = rule.default }
			end
		end
		return props, failed
	end

	compileNode = function(node: Node, position: boolean, top: boolean, depth: number): Node
		local pos = node.pos
		if depth >= 256 then
			if not limited then
				limited = true
				report("parse-exception", node, nil, nil, nil)
			end
			return { kind = "omit", pos = pos }
		end
		local nextDepth = depth + 1
		if node.kind == "omit" then
			report("parse-failed", node, nil, nil, nil)
			return node
		elseif node.kind == "call" then
			local name = node.name
			if
				not node.prefixed
				and (name == "Query" or name == "Mutation")
				and not (top and (raw.kind == "query" or raw.kind == "mutation"))
			then
				if position then
					report("inline-reserved", node, name, nil, nil)
					return { kind = "omit", pos = pos }
				end
				return { kind = "literal", pos = pos, value = Model.null }
			end
			if
				name == "Action"
				or node.prefixed and (LibrarySpec.builtins[name] or LibrarySpec.actions[name])
				or top and (raw.kind == "query" or raw.kind == "mutation")
			then
				local args = {}
				for index, item in node.args do
					args[index] = compileNode(item, false, false, nextDepth)
				end
				return { kind = "call", pos = pos, name = name, prefixed = node.prefixed, args = args }
			elseif node.prefixed then
				local sig = library.actions[name] or library.functions[name]
				if not sig then
					report("unknown-function", node, name, nil, nil)
					return { kind = "literal", pos = pos, value = Model.null }
				end
				local action = library.actions[name] ~= nil
				local props, failed = parameters(node, sig, false, action, depth)
				if failed then
					if action then
						return { kind = "call", pos = pos, name = "Action", prefixed = false, args = {} }
					end
					return { kind = "literal", pos = pos, value = Model.null }
				end
				local args = {}
				for index, key in sig.keys do
					args[index] = props[key] or { kind = "literal", pos = pos, value = Model.null }
				end
				return { kind = "call", pos = pos, name = name, prefixed = true, args = args }
			end
			local sig = library.components[name]
			if not sig then
				report("unknown-component", node, name, nil, nil)
				return { kind = "omit", pos = pos }
			end
			local id = raw.id
			if not top then
				id ..= "." .. inlineIndex
				inlineIndex += 1
			end
			local props, failed = parameters(node, sig, true, false, depth)
			if failed then
				return { kind = "omit", pos = pos }
			end
			-- While the call is still open, each binding slot is settled
			-- once a comma follows it. Unreached slots may still bind.
			local pendingSlots: { [string]: boolean }? = nil
			local hasBindable = false
			if not final and node.implicitClose then
				local count = #node.args
				for index, key in sig.keys do
					if sig.bindable[key] then
						hasBindable = true
						if index > count or (index == count and not node.delimitedState) then
							pendingSlots = pendingSlots or {}
							;(pendingSlots :: { [string]: boolean })[key] = true
						end
					end
				end
			end
			local pendingInput = if hasBindable
				then pendingSlots ~= nil
				else not final and node.implicitClose == true
			return {
				kind = "component",
				pendingInput = pendingInput or nil,
				pendingSlots = pendingSlots,
				pos = pos,
				name = name,
				props = props,
				id = id,
				named = top,
			}
		elseif node.kind == "array" then
			local items = {}
			for index, item in node.items do
				items[index] = compileNode(item, true, false, nextDepth)
			end
			return { kind = "array", pos = pos, items = items }
		elseif node.kind == "object" then
			local entries = {}
			for index, entry in node.entries do
				entries[index] =
					{ key = entry.key, value = compileNode(entry.value, false, false, nextDepth) }
			end
			return { kind = "object", pos = pos, entries = entries }
		elseif node.kind == "ternary" then
			return {
				kind = "ternary",
				pos = pos,
				test = compileNode(node.test, false, false, nextDepth),
				yes = compileNode(node.yes, false, false, nextDepth),
				no = compileNode(node.no, false, false, nextDepth),
			}
		elseif node.kind == "binary" then
			return {
				kind = "binary",
				pos = pos,
				left = compileNode(node.left, false, false, nextDepth),
				op = node.op,
				right = compileNode(node.right, false, false, nextDepth),
			}
		elseif node.kind == "member" or node.kind == "index" then
			return {
				kind = node.kind,
				pos = pos,
				value = compileNode(node.value, false, false, nextDepth),
				key = compileNode(node.key, false, false, nextDepth),
			}
		elseif node.kind == "unary" then
			return {
				kind = "unary",
				pos = pos,
				op = node.op,
				value = compileNode(node.value, false, false, nextDepth),
			}
		elseif node.kind == "assign" then
			return {
				kind = "assign",
				pos = pos,
				name = node.name,
				value = compileNode(node.value, false, false, nextDepth),
			}
		end
		return node
	end

	local statement = table.clone(raw)
	statement.expression = compileNode(raw.expression, false, true, 0)
	return {
		statement = statement,
		errors = diagnostics,
		references = references or Dependencies.references(raw.expression),
	}
end

return Compiler
