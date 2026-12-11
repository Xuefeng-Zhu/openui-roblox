--!strict

local fs = require("@lune/fs")
local Model = require("../src/lang/model")
local Json = require("../src/lang/json")
local LibrarySpec = require("../src/lang/library_spec")

local Support = {}
Support.path = "tests/fixtures/1.0"
Support.library = LibrarySpec.new(fs.readFile(Support.path .. "/library.json"))
Support.functions = {
	Upper = function(params: Model.Object): string
		return string.upper(params.text)
	end,
}

function Support.read(path: string): string
	return fs.readFile(path)
end

function Support.json(path: string): Model.Value
	return Json.decode(fs.readFile(path))
end

function Support.cases(): { string }
	local paths = {}
	for _, area in fs.readDir(Support.path) do
		local directory = Support.path .. "/" .. area
		if fs.isDir(directory) then
			for _, name in fs.readDir(directory) do
				local path = directory .. "/" .. name
				if fs.isDir(path) then
					table.insert(paths, path)
				end
			end
		end
	end
	table.sort(paths)
	return paths
end

function Support.source(path: string): (string, { string }?)
	if fs.isFile(path .. "/input.oui") then
		return fs.readFile(path .. "/input.oui"), nil
	end
	local chunks = Support.json(path .. "/chunks.json")
	return table.concat(chunks), chunks
end

function Support.subset(actual: Model.Value, expected: Model.Value): boolean
	if Model.isNull(expected) then
		return Model.isNull(actual)
	elseif type(expected) ~= "table" then
		return actual == expected
	elseif type(actual) ~= "table" or actual == Model.null then
		return false
	end
	for key, value in expected do
		if not Support.subset(actual[key], value) then
			return false
		end
	end
	return true
end

function Support.equal(actual: Model.Value, expected: Model.Value, description: string)
	assert(
		Model.equal(actual, expected),
		description .. "\nexpected " .. Json.encode(expected) .. "\nactual   " .. Json.encode(actual)
	)
end

function Support.summarize(result: Model.Result): Model.Value
	local function valueOf(value: Model.Value): Model.Value
		if Model.isElement(value) then
			local props = Model.object()
			for name, item in value.props do
				if not Model.isNull(item) then
					props[name] = valueOf(item)
				end
			end
			return Model.object({ type = value.type, props = props })
		elseif Model.isAction(value) then
			local actions = {}
			for index, step in value.steps do
				local args = {}
				for argIndex, item in step.args do
					args[argIndex] = valueOf(item)
				end
				if step.deferred then
					table.insert(args, valueOf(result.resolveDeferred(step.deferred)))
				end
				actions[index] = Model.object({ action = step.name, args = args })
			end
			return Model.object({ actions = actions })
		elseif Model.isBinding(value) then
			return Model.object({ ["$binding"] = value.name })
		elseif Model.isArray(value) then
			local items = {}
			for index, item in value do
				items[index] = valueOf(item)
			end
			return items
		elseif Model.isObject(value) then
			local fields = Model.object()
			for name, item in value do
				fields[name] = valueOf(item)
			end
			return fields
		end
		return if Model.isNull(value) then Model.null else value
	end
	return valueOf(result.root)
end

export type Counts = { passed: number, total: number }

function Support.run(title: string, cases: { { name: string, check: () -> () } }): Counts
	local passed = 0
	for _, case in cases do
		local success, issue = pcall(case.check)
		if success then
			passed += 1
		else
			print("FAIL " .. case.name .. "\n" .. tostring(issue))
		end
	end
	print(string.format("%s %d/%d", title, passed, #cases))
	return { passed = passed, total = #cases }
end

return Support
