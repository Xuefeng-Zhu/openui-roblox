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

local view = OpenUI.mount(screenGui)
view:setResponse('root = Stack([greeting])\ngreeting = TextContent("Hello")')

game:GetService("RunService").RenderStepped:Wait()
local label = assert(view:instanceFor("greeting"), "Missing greeting")
assert(label:IsA("TextLabel") and label.Text == "Hello" and label:IsDescendantOf(screenGui))
assert(label.Visible and label.AbsoluteSize.X > 0 and label.AbsoluteSize.Y > 0)
print("OpenUI Hello passed")
