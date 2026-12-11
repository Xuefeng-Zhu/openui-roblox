--!strict
-- Manual only. The loopback relay owns the provider key.
local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local OpenUI = require("../src")
local Transport = require("../src/llm/transport")
local DemoTools = require("../examples/studio-demo/DemoTools")
local Mock = require("./mock/roblox")

local model = process.env.OPENUI_MODEL or "Qwen/Qwen3-30B-A3B-Instruct-2507"
local base = process.env.OPENUI_BASE_URL or "http://127.0.0.1:8788"
local mode = process.env.OPENUI_SMOKE_MODE or "incremental"
local key = if mode == "incremental"
	then process.env.OPENUI_RELAY_TOKEN
	else process.env.OPENUI_API_KEY or process.env.NEBIUS_API_KEY
local http = {}
function http:RequestAsync(spec: any)
	local result =
		net.request({ url = spec.Url, method = spec.Method, headers = spec.Headers, body = spec.Body })
	if not result.ok then
		warn("Smoke HTTP status " .. tostring(result.statusCode) .. " for " .. spec.Method)
	end
	return { Success = result.ok, StatusCode = result.statusCode, Body = result.body }
end

require("../examples/inventory_slot")(OpenUI)
local demoTools = DemoTools.create()
local provider, descriptions = {}, {}
for name, tool in demoTools do
	provider[name] = function(args)
		return (tool.run :: any)("local smoke player", args)
	end
	table.insert(descriptions, {
		name = name,
		description = tool.description,
		inputSchema = tool.inputSchema,
		outputSchema = tool.outputSchema,
	})
end
table.sort(descriptions, function(a, b)
	return a.name < b.name
end)

local samples = {
	{
		name = "dashboard",
		prompt = "Build a compact orbital station operations dashboard. Show a station name, two KPI cards for uptime and power reserve, and a weekly LineChart. Use static sample data and no tools. Emit root as a Stack first. Sky blue and warm white are the station colors.",
	},
	{
		name = "form",
		prompt = "Build a compact crew registration form for an orbital station. Include a callsign, email, and a short shift selector. Validate callsign and email, and have the Submit button send the form via @ToAssistant. Use a Stack root. Do not use data tools.",
	},
	{
		name = "inventory",
		prompt = 'Build a compact orbital outpost supply shop. Use Stack root, a heading, Query("get_inventory", {}, {medKits: 8, shieldCells: 12, flarePacks: 5}) and one InventorySlot for each item ("Med kit", "Shield cell", "Flare pack"), with counts from the query. Pass null for the last two InventorySlot arguments. Declare a separate reserveButton = Button(...) statement and include reserveButton directly in the root Stack array. Wire it to Mutation("reserve_item", {item: "Med kit"}) and @Run for the mutation then the inventory query. Add a button with @ToAssistant("Make the inventory title shorter") for a follow-up edit.',
	},
}

local record = table.find(process.args, "--record") ~= nil
if record then
	fs.writeDir("examples/replays")
end
local failures = 0
local selected
for _, sample in samples do
	if table.find(process.args, sample.name) then
		selected = sample.name
	end
end
for index, sample in samples do
	if (selected and sample.name ~= selected) or (not selected and index > 1 and not record) then
		continue
	end
	local body = assert(OpenUI.LLM.Request.encode({
		model = model,
		library = OpenUI.getLibrary(),
		tools = if index == 3 then descriptions else {},
		maxTokens = 1300,
		temperature = 0.2,
	}, OpenUI.LLM.History.new(), sample.prompt, nil, 192 * 1024))
	local env = Mock.new()
	local view = OpenUI.mount(env.Instance.new("ScreenGui"), { env = env, tools = { provider = provider } })
	local diagnostics = {}
	view.errors:Connect(function(issues)
		for _, issue in issues do
			diagnostics[issue.code .. " " .. issue.message] = true
		end
	end)
	local chunks, elapsed = {}, {}
	local start = datetime.now().unixTimestampMillis
	local first: number? = nil
	local failure = Transport.stream(
		{
			http = http,
			mode = mode,
			baseURL = base,
			authorization = if key then "Bearer " .. key else nil,
			wait = task.wait,
			interval = 0,
			pollInterval = 0,
			maxBodyBytes = 2 * 1024 * 1024,
		},
		body,
		function()
			return datetime.now().unixTimestampMillis - start < 120000
		end,
		function(chunk)
			table.insert(chunks, chunk)
			table.insert(elapsed, datetime.now().unixTimestampMillis - start)
			view:push(chunk)
			env.tick()
			if not first and view:instanceFor("root") then
				first = datetime.now().unixTimestampMillis - start
			end
			return true
		end
	)
	view:finish()
	local total = datetime.now().unixTimestampMillis - start
	local issues = {}
	if #view._runtime.frame.errors > 0 then
		for _, issue in view._runtime.frame.errors do
			table.insert(issues, issue.code .. " " .. issue.message)
		end
	end
	local all = {}
	for issue in diagnostics do
		table.insert(all, issue)
	end
	table.sort(all)
	print(
		string.format(
			"%s | %s | %d deltas | first instance %s ms | %d ms total | %d final / %d distinct emitted diagnostics",
			sample.name,
			model,
			#chunks,
			tostring(first),
			total,
			#issues,
			#all
		)
	)
	for _, issue in all do
		print("  " .. issue)
	end
	if failure or not first then
		failures += 1
		warn(if failure then failure.code .. ": " .. failure.message else "No root instance appeared.")
	elseif record then
		local capture = {
			model = model,
			mode = mode,
			prompt = sample.prompt,
			chunks = chunks,
			chunkAtMs = elapsed,
			firstInstanceMs = first,
			totalMs = total,
			diagnostics = issues,
			emittedDiagnostics = all,
		}
		fs.writeFile(
			"examples/replays/" .. sample.name .. ".json",
			serde.encode("json", capture, true) .. "\n"
		)
	end
	view:destroy()
end
if failures > 0 then
	process.exit(1)
end
