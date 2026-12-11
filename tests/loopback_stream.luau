--!strict

local net = require("@lune/net")
local process = require("@lune/process")
local task = require("@lune/task")
local Harness = require("./mock/chat")

local http, deleted = {}, false
function http:RequestAsync(spec: any)
	local result =
		net.request({ url = spec.Url, method = spec.Method, headers = spec.Headers, body = spec.Body })
	if not result.ok then
		warn("Loopback HTTP " .. spec.Method .. " returned " .. tostring(result.statusCode))
	end
	if spec.Method == "DELETE" then
		deleted = result.ok
	end
	return { Success = result.ok, StatusCode = result.statusCode, Body = result.body }
end

local host = Harness.new({
	scheduler = task,
	httpService = http,
	relayURL = assert(process.env.OPENUI_TEST_RELAY),
	model = "test",
	getApiKey = function()
		return "loopback-token"
	end,
	pollInterval = 0.02,
	timeout = 8,
})
local chat = host:client()
local function waitFor(predicate: () -> boolean)
	for _ = 1, 500 do
		host:tick()
		if predicate() then
			return
		end
		assert(not chat.errorBanner.Visible, chat.errorLabel.Text)
		task.wait(0.01)
	end
	error("Timed out waiting for streamed UI")
end

assert(chat.modeLabel.Text == "LIVE · INCREMENTAL STREAMING")
assert(chat:send("Show relay status"))
local start = os.clock()
local view = chat.views[1].view
waitFor(function()
	local first = view:instanceFor("first")
	return first
		and first:IsA("TextLabel")
		and first.Text == "Online ω"
		and first.Visible
		and first.Parent ~= nil
end)
local first = view:instanceFor("first")
local firstMs = (os.clock() - start) * 1000
assert(chat.active and view:instanceFor("second") == nil)
-- The upstream cannot write event two until this request acknowledges visible text.
assert(net.request(assert(process.env.OPENUI_TEST_RELEASE)).ok)
waitFor(function()
	return chat.active == nil and deleted
end)
assert(view:instanceFor("second").Text == "Ready" and view:instanceFor("first") == first)
print(
	string.format(
		"Loopback relay 1/1 (first visible text %.0f ms, complete %.0f ms)",
		firstMs,
		(os.clock() - start) * 1000
	)
)
chat:destroy()
host.server:destroy()
process.exit(0)
