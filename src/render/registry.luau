--!strict

local LibrarySpec = require("../lang/library_spec")
local Model = require("../lang/model")
local Schema = require("../lang/schema")
local Tree = require("./tree")

export type Factory = (Tree.Context) -> GuiObject
type Entry = { schema: Model.Object, factory: Factory }
local Registry = {}
local entries: { [string]: Entry } = {}
local names: { string } = {}
local default: LibrarySpec.Library?

local function extend(library: LibrarySpec.Library, name: string, entry: Entry): LibrarySpec.Library
	return LibrarySpec.extend(library, {
		id = library.document.id,
		version = library.document.version,
		schema = {
			properties = { [name] = { ["$ref"] = "#/$defs/" .. name } },
			["$defs"] = { [name] = entry.schema },
		},
	})
end

function Registry.get(base: LibrarySpec.Library?): LibrarySpec.Library
	if not base and default then
		return default
	end
	local library = base or LibrarySpec.default()
	for _, name in names do
		library = extend(library, name, entries[name])
	end
	if not base then
		default = library
	end
	return library
end

local types = { "array", "boolean", "integer", "null", "number", "object", "string" }

local function checkList(values: any, path: string)
	assert(type(values) == "table" and #values > 0, path .. " must be a nonempty list")
	local count = 0
	for index in values do
		count += 1
		assert(type(index) == "number" and index % 1 == 0 and index >= 1 and index <= #values, path)
	end
	assert(count == #values, path .. " must be a dense list")
end

local function checkSchema(rule: Model.Object, path: string, active: { [Model.Object]: boolean })
	assert(type(rule) == "table" and not Model.isNull(rule), path .. " must be a schema object")
	assert(not active[rule], path .. " contains a cyclic schema")
	active[rule] = true
	for key in rule do
		assert(type(key) == "string", path .. " must have string keys")
	end
	if rule.type ~= nil then
		local names = if type(rule.type) == "table" then rule.type else { rule.type }
		checkList(names, path .. ".type")
		for _, name in names do
			assert(table.find(types, name), path .. ".type is invalid: " .. tostring(name))
		end
	end
	if rule.properties ~= nil then
		assert(type(rule.properties) == "table", path .. ".properties must be an object")
		for name, property in rule.properties do
			assert(type(name) == "string", path .. ".properties must have string keys")
			checkSchema(property, path .. ".properties." .. name, active)
		end
	end
	if rule.required ~= nil then
		assert(type(rule.required) == "table", path .. ".required must be a list")
		if next(rule.required) then
			checkList(rule.required, path .. ".required")
		end
		local seen = {}
		for _, name in rule.required do
			assert(type(name) == "string" and not seen[name], path .. ".required needs unique names")
			assert(rule.properties and rule.properties[name], path .. ".required: unknown " .. name)
			seen[name] = true
		end
	end
	if rule.items ~= nil then
		checkSchema(rule.items, path .. ".items", active)
	end
	if rule.additionalProperties ~= nil and type(rule.additionalProperties) ~= "boolean" then
		checkSchema(rule.additionalProperties, path .. ".additionalProperties", active)
	end
	for _, key in { "oneOf", "anyOf" } do
		if rule[key] ~= nil then
			checkList(rule[key], path .. "." .. key)
			for index, choice in rule[key] do
				checkSchema(choice, path .. "." .. key .. "[" .. index .. "]", active)
			end
		end
	end
	if rule.enum ~= nil then
		checkList(rule.enum, path .. ".enum")
	end
	if rule["$ref"] ~= nil then
		assert(LibrarySpec.refName(rule), path .. ".$ref must reference a library definition")
	end
	if rule["x-openui-binding"] ~= nil then
		assert(type(rule["x-openui-binding"]) == "boolean", path .. ".x-openui-binding must be boolean")
	end
	if rule.default ~= nil then
		assert(Schema.typeMatches(rule.default, rule.type), path .. ".default has the wrong type")
	end
	active[rule] = nil
end

function Registry.register(name: string, schema: Model.Object, factory: Factory): LibrarySpec.Library
	assert(type(schema) == "table" and schema.type == "object", name .. " needs an object schema")
	checkSchema(schema, name, {})
	assert(type(factory) == "function", name .. " needs a component factory")
	assert(
		not entries[name] and not Registry.get().components[name],
		"Component already registered: " .. name
	)
	local entry = { schema = schema, factory = factory }
	local library = extend(Registry.get(), name, entry)
	entries[name] = entry
	table.insert(names, name)
	default = library
	return library
end

function Registry.factories(): { [string]: Factory }
	local result = {}
	for name, entry in entries do
		result[name] = entry.factory
	end
	return result
end

return Registry
