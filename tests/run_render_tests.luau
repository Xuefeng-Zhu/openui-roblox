--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")
local Support = require("./support")

return function(): Support.Counts
	return Support.run("Native renderer", {
		{
			name = "coalesces chunks and retains named nodes on late siblings and finish",
			check = function()
				local env = Mock.new()
				local parent = env.Instance.new("Frame")
				local view = OpenUI.mount(parent, { env = env, library = Support.library })
				view:push("root = Stack([late, tail])\n")
				view:push('tail = Text("Tail")\n')
				assert(view:instanceFor("tail") == nil)
				env.tick()
				local tail = assert(view:instanceFor("tail"))
				assert(tail.Text == "Tail" and view:instanceFor("late") == nil)
				assert(view.content:FindFirstChild("PendingContent") == nil)
				view:push('late = Text("Earlier")\n')
				env.tick()
				assert(view:instanceFor("tail") == tail)
				assert(view:instanceFor("late").LayoutOrder < tail.LayoutOrder)
				view:finish()
				assert(view:instanceFor("tail") == tail)
				view:edit('tail = Text("Edited")')
				assert(view:instanceFor("tail") == tail and tail.Text == "Edited")
				view:destroy()
				assert(#parent:GetChildren() == 0)
			end,
		},
		{
			name = "pending placeholder is opt-in and removed at finish",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					library = Support.library,
					placeholders = true,
				})
				view:push("root = Stack([pending])\n")
				env.tick()
				assert(view.content:FindFirstChild("PendingContent"))
				view:finish()
				assert(view.content:FindFirstChild("PendingContent") == nil)
				view:destroy()
			end,
		},
	})
end
