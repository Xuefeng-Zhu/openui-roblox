--!strict

local LibrarySpec = require("../lang/library_spec")
local Model = require("../lang/model")
local Tree = require("./tree")

export type Factory = (Tree.Context) -> any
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

function Registry.register(name: string, schema: Model.Object, factory: Factory): LibrarySpec.Library
	assert(type(schema) == "table" and schema.type == "object", "Register a component object schema")
	assert(type(factory) == "function", "Register a component factory")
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
