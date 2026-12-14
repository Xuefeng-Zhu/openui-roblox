--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI"))
local demo = ReplicatedStorage:WaitForChild("OpenUIDemoModules")
local recordings = require(demo:WaitForChild("DemoReplays"))
require(demo:WaitForChild("InventorySlot"))(OpenUI)

local gui = Instance.new("ScreenGui")
gui.Name = "OpenUIDemo"
gui.ResetOnSpawn = false
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

-- Keep the full-screen sample clear of Roblox overlays on small Studio viewports.
local starterGui = game:GetService("StarterGui")
for _, overlay in { Enum.CoreGuiType.Chat, Enum.CoreGuiType.PlayerList } do
	if starterGui:GetCoreGuiEnabled(overlay) then
		starterGui:SetCoreGuiEnabled(overlay, false)
		gui.Destroying:Connect(function()
			starterGui:SetCoreGuiEnabled(overlay, true)
		end)
	end
end

local panel = Instance.new("Frame")
panel.Name = "DemoPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.new(1, 0, 1, 0)
panel.BackgroundColor3 = Color3.fromRGB(13, 19, 32)
panel.BorderSizePixel = 0
panel.Parent = gui
local constraint = Instance.new("UISizeConstraint")
constraint.MaxSize = Vector2.new(960, 1080)
constraint.Parent = panel

local chatHost = Instance.new("Frame")
chatHost.Position = UDim2.fromOffset(0, 38)
chatHost.Size = UDim2.new(1, 0, 1, -38)
chatHost.BackgroundTransparency = 1
chatHost.Parent = panel

local chat = OpenUI.OpenUIChat.mount(chatHost, {
	title = "Orbital Station Assistant",
	remotes = OpenUI.ChatRemotes.fromFolder(ReplicatedStorage:WaitForChild("OpenUIChatRemotes")),
	onDiagnostics = function(issues)
		for _, issue in issues do
			warn("[OpenUI]", issue.code, issue.message)
		end
	end,
})

local samples = {
	{ label = "Dashboard", key = Enum.KeyCode.One, source = recordings.dashboard },
	{ label = "Crew form", key = Enum.KeyCode.Two, source = recordings.form },
	{ label = "Supply shop", key = Enum.KeyCode.Three, source = recordings.inventory },
}
for index, sample in samples do
	local button = Instance.new("TextButton")
	button.Name = sample.label
	button.Position = UDim2.new((index - 1) / 3, 12, 0, 5)
	button.Size = UDim2.new(1 / 3, -20, 0, 28)
	button.Text = sample.label
	button.Font = Enum.Font.GothamBold
	button.TextSize = 13
	button.BackgroundColor3 = Color3.fromRGB(33, 45, 67)
	button.TextColor3 = Color3.fromRGB(238, 243, 252)
	button.BorderSizePixel = 0
	button.Parent = panel
	button.Activated:Connect(function()
		chat:send(sample.source.prompt, { edit = false })
	end)
end

local shortcut = UserInputService.InputBegan:Connect(function(input, processed)
	if not processed then
		for _, sample in samples do
			if input.KeyCode == sample.key then
				chat:send(sample.source.prompt, { edit = false })
				break
			end
		end
	end
end)
gui.Destroying:Connect(function()
	shortcut:Disconnect()
end)
