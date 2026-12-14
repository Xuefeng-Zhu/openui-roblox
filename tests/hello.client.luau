--!strict
-- Run as a LocalScript in StarterPlayerScripts with only the exported model installed.
local storage = game:GetService("ReplicatedStorage")
local player = game:GetService("Players").LocalPlayer
local module = assert(storage:WaitForChild("OpenUI", 10), "Install OpenUI in ReplicatedStorage")
local OpenUI = require(module)

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "OpenUIHello"
screenGui.ResetOnSpawn = false
screenGui.Parent = player:WaitForChild("PlayerGui")

-- Keep the full-screen sample clear of Roblox overlays on small Studio viewports.
local starterGui = game:GetService("StarterGui")
for _, overlay in { Enum.CoreGuiType.Chat, Enum.CoreGuiType.PlayerList } do
	if starterGui:GetCoreGuiEnabled(overlay) then
		starterGui:SetCoreGuiEnabled(overlay, false)
		screenGui.Destroying:Connect(function()
			starterGui:SetCoreGuiEnabled(overlay, true)
		end)
	end
end

local view = OpenUI.mount(screenGui)
view:setResponse('root = Stack([greeting])\ngreeting = TextContent("Hello")')

game:GetService("RunService").RenderStepped:Wait()
local label = assert(view:instanceFor("greeting"), "Missing greeting")
assert(label:IsA("TextLabel") and label.Text == "Hello" and label:IsDescendantOf(screenGui))
assert(label.Visible and label.AbsoluteSize.X > 0 and label.AbsoluteSize.Y > 0)
print("OpenUI Hello passed")
