--!strict

local Model = require("./model")
local Values = require("./values")
local Validation = require("./validation")

type Object = Model.Object
type Value = Model.Value
type PreviousDefault = { default: Value, value: Value }

export type Field = {
	name: string,
	scope: string?,
	componentType: string,
	rules: Object,
	binding: string?,
	initial: Value,
}
type Data = {
	values: Object,
	defaults: Object,
	provisional: { [string]: PreviousDefault },
	touched: { [string]: boolean },
	formValues: { [string]: Object },
	fields: { [Field]: boolean },
}

local State = {}
State.__index = State
export type State = typeof(setmetatable({} :: Data, State))

function State.new(values: Object?, forms: { [string]: Object }?): State
	local initial = Model.object(table.clone(values or {}))
	local touched = {}
	for name in initial do
		touched[name] = true
	end
	local formValues = {}
	for name, fields in forms or {} do
		formValues[name] = Model.object(table.clone(fields))
	end
	return setmetatable({
		values = initial,
		defaults = Model.object(),
		provisional = {},
		touched = touched,
		formValues = formValues,
		fields = {},
	}, State)
end

local function removeProvisional(self: State, name: string, previous: PreviousDefault)
	self.defaults[name], self.provisional[name] = previous.default, nil
	if not self.touched[name] then
		self.values[name] = previous.value
	end
end

function State.discardProvisional(self: State)
	for name, previous in self.provisional do
		removeProvisional(self, name, previous)
	end
end

function State.applyDefaults(self: State, defaults: Object, streaming: boolean?)
	for name, value in defaults do
		if streaming and not self.provisional[name] then
			self.provisional[name] = { default = self.defaults[name], value = self.values[name] }
		end
		self.defaults[name] = value
		if not self.touched[name] then
			self.values[name] = value
		end
	end
	for name in self.defaults do
		if defaults[name] == nil then
			local previous = self.provisional[name]
			if previous then
				removeProvisional(self, name, previous)
			end
			if self.defaults[name] ~= nil then
				-- A settled store key persists when an edit removes its declaration.
				self.defaults[name] = Model.null
			end
		end
	end
	if not streaming then
		table.clear(self.provisional)
	end
end

function State.write(self: State, name: string, value: Value): boolean
	local before = self.values[name]
	self.values[name] = Values.normalize(value)
	self.touched[name] = true
	return not Model.equal(before, self.values[name])
end

function State.reset(self: State, name: string): boolean
	return self:write(name, Values.normalize(self.defaults[name]))
end

function State.register(self: State, field: Field): () -> ()
	self.fields[field] = true
	return function()
		self.fields[field] = nil
	end
end

function State.readField(self: State, field: Field): Value
	if field.binding then
		return Values.normalize(self.values[field.binding])
	end
	local scope = self.formValues[field.scope or ""]
	local fieldValue = if scope then scope[field.name] else nil
	return if fieldValue then fieldValue.value else Values.normalize(field.initial)
end

function State.writeField(self: State, field: Field, value: Value): boolean
	local name = field.scope or ""
	local scope = self.formValues[name]
	if not scope then
		scope = Model.object()
		self.formValues[name] = scope
	end
	local changed = not Model.equal(self:readField(field), Values.normalize(value))
	scope[field.name] = Model.object({ value = Values.normalize(value), componentType = field.componentType })
	if field.binding then
		return self:write(field.binding, value) or changed
	end
	return changed
end

function State.formState(self: State, scope: string?): Object
	local name = scope or ""
	-- Keep drafts for reinsertion, but submit only mounted fields.
	local drafts = self.formValues[name] or {}
	local fields = Model.object()
	for field in self.fields do
		if
			(field.scope or "") == name
			and (drafts[field.name] or field.binding or not Model.isNull(field.initial))
		then
			fields[field.name] =
				Model.object({ value = self:readField(field), componentType = field.componentType })
		end
	end
	if scope then
		return Model.object({ [scope] = fields })
	end
	for key, value in self.values do
		fields[key] = value
	end
	return fields
end

function State.validate(self: State, scope: string?): { [string]: string }
	local failures = {}
	for field in self.fields do
		if field.scope == scope then
			local failure = Validation.check(self:readField(field), field.rules)
			if failure then
				failures[field.name] = failure
			end
		end
	end
	return failures
end

function State.snapshot(self: State): { state: Object, forms: { [string]: Object } }
	local forms = {}
	for name, fields in self.formValues do
		forms[name] = Model.object(table.clone(fields))
	end
	return { state = Model.object(table.clone(self.values)), forms = forms }
end

return State
