--!strict

local Parser = require("../src/lang/parser")
local Support = require("./support")

return function()
	local count, width = 128, 16
	local names, lines = {}, {}
	for index = 1, count do
		local name = "line" .. index
		names[index] = name
		lines[index + 1] =
			string.format('%s = Text("Streaming content for row %03d in the OpenUI benchmark")', name, index)
	end
	lines[1] = "root = Stack([" .. table.concat(names, ", ") .. "])"
	local source = table.concat(lines, "\n")
	local stream = Parser.new(Support.library)
	local start = os.clock()
	local cached
	for offset = 1, #source, width do
		local frame = stream:push(source:sub(offset, offset + width - 1))
		if offset >= #source / 2 then
			cached = cached or frame.statements[1]
			assert(cached == frame.statements[1], "Completed root was recompiled on push")
		end
	end
	local result = stream:finish()
	local elapsed = os.clock() - start
	assert(#result.errors == 0 and #assert(result.root).props.children == count, "Benchmark program failed")
	print(
		string.format(
			"Streaming perf %d bytes, %d chunks of up to %d bytes, %.2f ms total",
			#source,
			math.ceil(#source / width),
			width,
			elapsed * 1000
		)
	)
end
