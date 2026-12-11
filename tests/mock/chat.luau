--!strict

local OpenUI = require("../../src")
local Signal = require("../../src/render/signal")
local Mock = require("./roblox")

local Harness = {}

function Harness.new(options: any)
	local env = Mock.new()
	local now = 0
	local function spawn(callback: any, ...: any)
		local thread = if type(callback) == "thread" then callback else coroutine.create(callback)
		local ok, issue = coroutine.resume(thread, ...)
		assert(ok, debug.traceback(thread, tostring(issue)))
	end
	env.task.spawn = spawn
	env.task.wait = function(seconds)
		local thread = coroutine.running()
		env.task.delay(seconds, function()
			spawn(thread)
		end)
		coroutine.yield()
	end
	env.toolScheduler.spawn = spawn
	local modeChanged = Signal.new()
	local folder = { mode = nil }
	function folder:SetAttribute(_, value)
		self.mode = value
		modeChanged:Fire()
	end
	function folder:GetAttribute(_)
		return self.mode
	end
	function folder:GetAttributeChangedSignal(_)
		return modeChanged
	end
	local replicated: any = { folder = folder }
	local channels = { "request", "chunk", "done", "error", "cancel" }
	local endpoints = {}
	for _, name in channels do
		local channel = { OnServerEvent = Signal.new() }
		function channel:FireClient(player, ...)
			local remote = endpoints[player]
			if remote then
				remote[name].OnClientEvent:Fire(...)
			end
		end
		replicated[name] = channel
	end
	local players = { PlayerRemoving = Signal.new() }
	local settings = table.clone(options)
	settings.remotes, settings.players = replicated, players
	settings.scheduler = settings.scheduler or env.task
	settings.clock = function()
		return now
	end
	local server = OpenUI.OpenUIServer.start(settings)
	local result = { env = env, server = server, players = players, channels = replicated }
	function result:tick(seconds: number?)
		local advance = seconds or 0.03
		now += advance
		env.tick(advance)
	end
	function result:client(player: any?, chatOptions: any?)
		player = player or {}
		local remotes: any = { folder = folder }
		for _, name in channels do
			remotes[name] = {
				OnClientEvent = Signal.new(),
				FireServer = function(_, ...)
					replicated[name].OnServerEvent:Fire(player, ...)
				end,
			}
		end
		endpoints[player] = remotes
		local options = table.clone(chatOptions or {})
		options.viewOptions = table.clone(options.viewOptions or {})
		options.viewOptions.env = env
		options.remotes = remotes
		return OpenUI.OpenUIChat.mount(env.Instance.new("ScreenGui"), options), remotes
	end
	return result
end

return Harness
