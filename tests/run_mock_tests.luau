--!strict

local Mock = require("./mock/roblox")
local Support = require("./support")

return function(): Support.Counts
	return Support.run("Roblox mock", {
		{
			name = "unknown properties fail on the specific Roblox class",
			check = function()
				local env = Mock.new()
				local label = env.Instance.new("TextLabel")
				label.Text = "OpenUI"
				assert(label.Text == "OpenUI")
				assert(not pcall(function()
					label.Tex = "Typo"
				end))
				local frame = env.Instance.new("Frame")
				frame.Visible = false
				assert(not frame.Visible)
				assert(not pcall(function()
					frame.Text = "Text belongs to a label"
				end))
			end,
		},
		{
			name = "Instance lifecycle and input signals",
			check = function()
				local env = Mock.new()
				local parent = env.Instance.new("Frame")
				local child = env.Instance.new("TextBox")
				local changes, submitted = 0, false
				child:GetPropertyChangedSignal("Text"):Connect(function()
					changes += 1
				end)
				child.FocusLost:Connect(function(enter)
					submitted = enter
				end)
				child.Parent = parent
				assert(parent:GetChildren()[1] == child)
				assert(child:IsA("GuiObject"))
				Mock.typeText(child, "hello", true)
				assert(changes == 1 and submitted)
				parent:Destroy()
				assert(child.Parent == nil and #parent:GetChildren() == 0)
				child.Text = "ignored"
				assert(changes == 1)
			end,
		},
		{
			name = "manual frames and cancellable timers",
			check = function()
				local env = Mock.new()
				local ran = 0
				env.schedule(function()
					ran += 1
					env.schedule(function()
						ran += 1
					end)
				end)
				env.toolScheduler.delay(1, function()
					ran += 1
				end)
				env.schedule(function()
					error("cancelled")
				end)()
				env.tick()
				assert(ran == 1)
				env.tick(1)
				assert(ran == 3)
			end,
		},
	})
end
