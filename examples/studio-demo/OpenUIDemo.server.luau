--!strict

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI"))
local modules = ReplicatedStorage:WaitForChild("OpenUIDemoModules")
local recordings = require(modules:WaitForChild("DemoReplays"))
local tools, removePlayer = require(modules:WaitForChild("DemoTools")).create()

require(modules:WaitForChild("InventorySlot"))(OpenUI)
Players.PlayerRemoving:Connect(removePlayer)

local transport = script:GetAttribute("Transport")
local relayURL = script:GetAttribute("RelayURL")
local hasRelay = type(relayURL) == "string" and relayURL ~= ""
local function replay(text: string, current: string?): { string }?
	local request = text:lower()
	if current then
		-- These short sample patches let the offline demo exercise in-place editing.
		if current:find("stationHeader =", 1, true) and request:find("title", 1, true) then
			return { 'stationHeader = CardHeader("Station Alpha", "Operations dashboard")' }
		elseif current:find("formHeader =", 1, true) and request:find("register", 1, true) then
			return { 'formHeader = InlineHeader("Crew details received", "Registration submitted")' }
		elseif current:find("inventoryQuery =", 1, true) and request:find("title", 1, true) then
			local heading = current:match('(%w+)%s*=%s*TextContent%("Orbital')
			if heading then
				return { heading .. ' = TextContent("Outpost Supplies", "large-heavy")' }
			end
		end
		return nil
	end
	if request:find("dashboard", 1, true) then
		return recordings.dashboard.chunks
	elseif request:find("registration", 1, true) or request:find("form", 1, true) then
		return recordings.form.chunks
	elseif request:find("shop", 1, true) or request:find("inventory", 1, true) then
		return recordings.inventory.chunks
	end
	return nil
end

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
