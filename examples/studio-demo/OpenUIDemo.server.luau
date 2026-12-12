--!strict

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI"))
local modules = ReplicatedStorage:WaitForChild("OpenUIDemoModules")
local replay = require(modules:WaitForChild("DemoReplay"))
local tools, removePlayer = require(modules:WaitForChild("DemoTools")).create()

require(modules:WaitForChild("InventorySlot"))(OpenUI)
Players.PlayerRemoving:Connect(removePlayer)

local transport = script:GetAttribute("Transport")
local relayURL = script:GetAttribute("RelayURL")
local hasRelay = type(relayURL) == "string" and relayURL ~= ""
local remotes = OpenUI.ChatRemotes.create(ReplicatedStorage)
OpenUI.OpenUIServer.start({
	remotes = remotes,
	httpService = HttpService,
	players = Players,
	mode = if transport == "buffered"
			or transport == "incremental"
			or transport == "offline"
		then transport
		else nil,
	relayURL = if hasRelay then relayURL else nil,
	baseURL = script:GetAttribute("BaseURL") or "https://api.tokenfactory.nebius.com/v1",
	model = script:GetAttribute("Model") or "Qwen/Qwen3-30B-A3B-Instruct-2507",
	getApiKey = function()
		return HttpService:GetSecret("OPENUI_API_KEY")
	end,
	getRelayToken = function()
		return HttpService:GetSecret("OPENUI_RELAY_TOKEN")
	end,
	maxTokens = 1600,
	tools = tools,
	replay = replay,
	promptOptions = {
		additionalRules = {
			"InventorySlot takes an optional ActionExpression as its last argument. Pass null for plain display slots.",
			"Put reserve buttons directly in a Stack and refresh get_inventory after a successful reserve_item action.",
		},
	},
})
