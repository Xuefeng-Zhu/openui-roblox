--!strict

local Model = require("./model")
local LibrarySpec = require("./library_spec")
local Errors = require("./errors")

type Object = Model.Object
type Value = Model.Value
type Library = LibrarySpec.Library

local Schema = {}

local function isType(value: Value, expected: string): boolean
	if expected == "null" then
		return Model.isNull(value)
	elseif expected == "array" then
		return Model.isArray(value)
	elseif expected == "object" then
		return Model.isObject(value)
	elseif expected == "integer" then
		return type(value) == "number" and value % 1 == 0
	end
	return type(value) == expected
end

function Schema.typeMatches(value: Value, expected: Value): boolean
	if type(expected) == "string" then
		return isType(value, expected)
	elseif type(expected) == "table" then
		for _, option in expected do
			if isType(value, option) then
				return true
			end
		end
		return false
	end
	return true
end

function Schema.shallow(value: Value, rule: Object, library: Library, final: boolean): boolean
	local slot = LibrarySpec.slot(library, rule)
	if slot == "component" then
		return Model.isElement(value)
	elseif slot == "action" then
		return Model.isAction(value) or Model.isArray(value)
	end
	if not Schema.typeMatches(value, rule.type) then
		return false
	end
	if final then
		if rule.const ~= nil and not Model.equal(value, rule.const) then
			return false
		end
		if rule.enum then
			for _, option in rule.enum do
				if Model.equal(value, option) then
					return true
				end
			end
			return false
		end
	end
	return true
end

type Report = (string) -> ()
export type Checked = { value: Value, bad: boolean }

function Schema.recover(
	value: Value,
	original: Object,
	library: Library,
	final: boolean,
	keepNull: boolean,
	path: string,
	report: Report?,
	depth: number?
): Checked
	local level = depth or 0
	if value == Model.omit or (keepNull and Model.isNull(value)) then
		return { value = value, bad = false }
	end
	local rule = LibrarySpec.dataSchema(library, original)
	local function invalid(): Checked
		if report then
			report(path)
		end
		local fallback = rule.default
		return { value = if fallback ~= nil then fallback else Model.omit, bad = true }
	end
	if level >= 192 or not Schema.shallow(value, rule, library, final) then
		return invalid()
	end
	if LibrarySpec.slot(library, rule) then
		return { value = value, bad = false }
	end
	local alternatives = LibrarySpec.alternatives(rule)
	if alternatives then
		local found = 0
		local match: Checked? = nil
		for _, choice in alternatives do
			local checked = Schema.recover(value, choice, library, final, false, path, nil, level + 1)
			if not checked.bad then
				found += 1
				match = checked
			end
		end
		if match and (not rule.oneOf or found == 1) then
			return match
		end
		return invalid()
	end
	if Model.isArray(value) then
		if rule.minItems and #value < rule.minItems or rule.maxItems and #value > rule.maxItems then
			return invalid()
		end
		if type(rule.items) == "table" then
			local items = table.create(#value)
			local bad = false
			for index, item in value do
				local checked = Schema.recover(
					item,
					rule.items,
					library,
					final,
					keepNull,
					Errors.path(path, index - 1),
					report,
					level + 1
				)
				if checked.value ~= Model.omit then
					table.insert(items, checked.value)
				end
				bad = bad or checked.bad
			end
			return { value = items, bad = bad }
		end
	elseif
		Model.isObject(value) and (rule.properties or rule.required or rule.additionalProperties ~= nil)
	then
		local result = Model.object()
		local required: { [string]: boolean } = {}
		for _, key in rule.required or {} do
			required[key] = true
		end
		local failed, bad = false, false
		local properties = rule.properties or {}
		for key, item in value do
			local property = properties[key]
			if not property and rule.additionalProperties == false then
				bad = true
				if report then
					report(Errors.path(path, key))
				end
			else
				local checked = Schema.recover(
					item,
					property
						or (
							if type(rule.additionalProperties) == "table"
								then rule.additionalProperties
								else {}
						),
					library,
					final,
					false,
					Errors.path(path, key),
					report,
					level + 1
				)
				if checked.value ~= Model.omit then
					result[key] = checked.value
				else
					failed = failed or required[key] == true
				end
				bad = bad or checked.bad
			end
		end
		for key, property in properties do
			if value[key] == nil and property.default ~= nil then
				result[key] = property.default
			end
		end
		for key in required do
			if result[key] == nil and value[key] == nil then
				if report then
					report(Errors.path(path, key))
				end
				failed, bad = true, true
			end
		end
		return { value = if failed then Model.omit else result, bad = bad }
	end
	return { value = value, bad = false }
end

return Schema
