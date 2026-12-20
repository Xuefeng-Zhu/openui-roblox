--!strict

export type Position = { offset: number, line: number, column: number }
export type Value = any
export type Object = { [string]: Value }

export type Node =
	{ kind: "literal", pos: Position, value: Value }
	| { kind: "ref", pos: Position, name: string }
	| { kind: "assign", pos: Position, name: string, value: Node }
	| { kind: "array", pos: Position, items: { Node } }
	| { kind: "object", pos: Position, entries: { { key: string, value: Node } } }
	| { kind: "unary", pos: Position, op: string, value: Node }
	| { kind: "binary", pos: Position, op: string, left: Node, right: Node }
	| { kind: "ternary", pos: Position, test: Node, yes: Node, no: Node }
	| { kind: "member" | "index", pos: Position, value: Node, key: Node }
	| {
		kind: "call",
		pos: Position,
		name: string,
		implicitClose: boolean?,
		delimitedState: boolean?,
		prefixed: boolean,
		args: { Node },
	}
	| {
		kind: "component",
		pos: Position,
		name: string,
		id: string,
		pendingInput: boolean?,
		pendingSlots: { [string]: boolean }?,
		named: boolean,
		props: { [string]: Node },
	}
	| { kind: "omit", pos: Position }

export type StatementKind = "value" | "state" | "query" | "mutation"
export type Statement = {
	id: string,
	kind: StatementKind,
	expression: Node,
	pos: Position,
	source: string,
}

export type Diagnostic = {
	source: string,
	code: string,
	message: string,
	statementId: string?,
	component: string?,
	path: string?,
	hint: string?,
	severity: string?,
	toolName: string?,
	position: Position?,
}

export type Deferred = { expression: Node, statementId: string, locals: Object }
export type ActionStep = {
	name: string,
	args: { Value },
	params: Object?,
	deferred: Deferred?,
	source: Deferred?,
}
export type Action = { steps: { ActionStep } }
export type Element = {
	type: string,
	props: Object,
	pendingInput: boolean?,
	pendingSlots: { [string]: boolean }?,
	id: string,
	named: boolean,
}
export type Binding = { name: string }
export type Result = {
	root: Element?,
	errors: { Diagnostic },
	unresolved: { string },
	orphans: { string },
	incomplete: boolean,
	state: Object,
	statements: { Statement },
	entry: string?,
	resolveDeferred: (Deferred) -> Value,
}

local null = table.freeze({})
local omit = table.freeze({})
local objectTag = table.freeze({})
local elementTag = table.freeze({})
local bindingTag = table.freeze({})
local actionTag = table.freeze({})
local order = setmetatable({} :: { [Object]: { string } }, { __mode = "k" })

local Model = {
	null = null,
	omit = omit,
}

function Model.object(values: Object?, keys: { string }?): Object
	local object = setmetatable(values or {}, objectTag)
	if keys then
		order[object] = keys
	end
	return object
end

function Model.keys(object: Object): { string }
	local recorded = order[object]
	local keys, seen = {}, {}
	for _, key in recorded or {} do
		if object[key] ~= nil then
			table.insert(keys, key)
			seen[key] = true
		end
	end
	local extra = {}
	for key in object do
		if not seen[key] then
			table.insert(extra, key)
		end
	end
	table.sort(extra)
	for _, key in extra do
		table.insert(keys, key)
	end
	return keys
end

function Model.isNull(value: Value): boolean
	return value == nil or value == null
end

function Model.isArray(value: Value): boolean
	if type(value) ~= "table" or getmetatable(value) ~= nil or value == null or value == omit then
		return false
	end
	local size = #value
	for key in value do
		if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > size then
			return false
		end
	end
	return true
end

function Model.isObject(value: Value): boolean
	return type(value) == "table"
		and value ~= null
		and value ~= omit
		and (getmetatable(value) == objectTag or (getmetatable(value) == nil and not Model.isArray(value)))
end

function Model.element(name: string, props: Object, id: string, named: boolean): Element
	return setmetatable({ type = name, props = props, id = id, named = named }, elementTag)
end

function Model.isElement(value: Value): boolean
	return type(value) == "table" and getmetatable(value) == elementTag
end

function Model.binding(name: string): Binding
	return setmetatable({ name = name }, bindingTag)
end

function Model.isBinding(value: Value): boolean
	return type(value) == "table" and getmetatable(value) == bindingTag
end

function Model.action(steps: { ActionStep }): Action
	return setmetatable({ steps = steps }, actionTag)
end

function Model.isAction(value: Value): boolean
	return type(value) == "table" and getmetatable(value) == actionTag
end

function Model.equal(left: Value, right: Value): boolean
	if left == right then
		return true
	end
	if type(left) ~= "table" or type(right) ~= "table" or getmetatable(left) ~= getmetatable(right) then
		return false
	end
	if left == null or right == null or left == omit or right == omit then
		return false
	end
	for key, value in left do
		if not Model.equal(value, right[key]) then
			return false
		end
	end
	for key in right do
		if left[key] == nil then
			return false
		end
	end
	return true
end

return Model
