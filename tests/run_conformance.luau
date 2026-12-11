--!strict

local fs = require("@lune/fs")
local Model = require("../src/lang/model")
local Parser = require("../src/lang/parser")
local Serializer = require("../src/lang/serializer")
local Validation = require("../src/lang/validation")
local Support = require("./support")
local Json = require("../src/lang/json")

local function multiset(actual: { Model.Diagnostic }, expected: { Model.Object }, partial: boolean?)
	assert(partial or #actual == #expected, "Wrong number of errors\n" .. Json.encode(actual))
	local used: { [number]: boolean } = {}
	local sorted = table.clone(expected)
	table.sort(sorted, function(a, b)
		return if a.statementId ~= nil then b.statementId == nil else false
	end)
	for _, wanted in sorted do
		local match = false
		for index, found in actual do
			if not used[index] and Support.subset(found, wanted) then
				used[index] = true
				match = true
				break
			end
		end
		assert(match, "Missing error " .. Json.encode(wanted) .. "\n" .. Json.encode(actual))
	end
end

local function compare(result: Model.Result, expected: Model.Object)
	Support.equal(Support.summarize(result), expected.root, "Root")
	multiset(result.errors, expected.errors)
	if expected.errorObjects then
		multiset(result.errors, expected.errorObjects, true)
	end
	for _, name in { "unresolved", "orphans" } do
		local left, right = {}, {}
		for _, id in (result :: any)[name] do
			left[id] = true
		end
		for _, id in expected[name] do
			right[id] = true
		end
		Support.equal(left, right, name)
	end
	assert(result.incomplete == expected.incomplete, "Wrong incomplete flag")
	if expected.state then
		Support.equal(result.state, expected.state, "State defaults")
	end
	if expected.statements then
		local names = {}
		for index, statement in result.statements do
			names[index] = statement.id
		end
		Support.equal(names, expected.statements, "Statement order")
	end
end

local function equivalent(actual: Model.Result, batch: Model.Result)
	Support.equal(Support.summarize(actual), Support.summarize(batch), "Stream/batch root")
	Support.equal(actual.errors, batch.errors, "Stream/batch diagnostics")
	Support.equal(actual.state, batch.state, "Stream/batch defaults")
	Support.equal(actual.statements, batch.statements, "Stream/batch statements")
	Support.equal(actual.unresolved, batch.unresolved, "Stream/batch unresolved")
	Support.equal(actual.orphans, batch.orphans, "Stream/batch orphans")
	assert(actual.incomplete == batch.incomplete and actual.entry == batch.entry, "Stream/batch metadata")
end

return function(): Support.Counts
	local tests = {}
	for _, path in Support.cases() do
		table.insert(tests, {
			name = path,
			check = function()
				if fs.isFile(path .. "/validation.json") then
					for index, case in Support.json(path .. "/validation.json").cases do
						assert(
							(Validation.check(case.value, case.rules) == nil) == case.valid,
							"Validation case " .. index
						)
					end
					return
				end
				local parser = Parser.new(Support.library, Support.functions)
				local source, chunks = Support.source(path)
				if fs.isFile(path .. "/patch.oui") then
					source = parser:merge(source, Support.read(path .. "/patch.oui"))
				end
				local expected = Support.json(path .. "/expected.json")
				local batch = parser:parse(source)
				compare(batch, expected)
				if chunks then
					for _, chunk in chunks do
						parser:push(chunk)
					end
					equivalent(parser:finish(), batch)
					compare(parser:finish(), expected)
				end
				for _, widths in { { 1 }, { 2, 13, 5 }, { 16 }, { #source + 1 } } do
					parser:begin()
					local start, chunk = 1, 1
					while start <= #source do
						local width = widths[(chunk - 1) % #widths + 1]
						parser:push(source:sub(start, start + width - 1))
						start += width
						chunk += 1
					end
					local streamed = parser:finish()
					equivalent(streamed, batch)
					compare(streamed, expected)
				end
				if path:find("-roundtrip-", 1, true) then
					local serialized = Serializer.tree(batch, Support.library, batch.state)
					local reparsed = parser:parse(serialized)
					Support.equal(Support.summarize(reparsed), expected.root, "Round-trip tree")
					assert(#reparsed.errors == 0, "Serializing the rendered tree introduced diagnostics")
				end
			end,
		})
	end
	return Support.run("Level 1 conformance", tests)
end
