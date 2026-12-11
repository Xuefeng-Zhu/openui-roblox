--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")

return function()
	local names, lines = {}, {}
	for index = 1, 128 do
		local name = "metric" .. index
		table.insert(names, name)
		table.insert(
			lines,
			string.format(
				'%s = TextContent("Engine bay %03d  |  nominal reading %04d")',
				name,
				index,
				index * 2
			)
		)
	end
	local source = "root = Stack([" .. table.concat(names, ", ") .. "])\n" .. table.concat(lines, "\n")
	local env = Mock.new()
	local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
	local samples = {}
	local started = os.clock()
	for offset = 1, #source, 16 do
		local start = os.clock()
		view:push(source:sub(offset, offset + 15))
		env.tick()
		table.insert(samples, (os.clock() - start) * 1000)
	end
	local elapsed = (os.clock() - started) * 1000
	local first = assert(view:instanceFor("metric1"))
	view:finish()
	assert(view:instanceFor("metric1") == first and view:instanceFor("metric128"))
	table.sort(samples)
	print(
		string.format(
			"Native streaming perf %d bytes, %d chunks of up to 16 bytes, %.2f ms total, %.3f ms median, %.3f ms p95",
			#source,
			#samples,
			elapsed,
			samples[math.ceil(#samples * 0.5)],
			samples[math.ceil(#samples * 0.95)]
		)
	)
	view:destroy()
end
