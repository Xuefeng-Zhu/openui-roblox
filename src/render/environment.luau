--!strict

local Tools = require("../lang/tools")

export type Environment = {
	Instance: any,
	UDim: any,
	UDim2: any,
	Color3: any,
	ColorSequence: any,
	Vector2: any,
	Enum: any,
	Font: any,
	TweenInfo: any,
	task: any,
	TextService: any,
	UserInputService: any,
	GuiService: any,
	schedule: (() -> ()) -> () -> (),
	toolScheduler: Tools.Scheduler,
}

-- Only called when no environment was injected.
return function(): Environment
	local heartbeat = game:GetService("RunService").Heartbeat
	return {
		Instance = Instance,
		UDim = UDim,
		UDim2 = UDim2,
		Color3 = Color3,
		ColorSequence = ColorSequence,
		Vector2 = Vector2,
		Enum = Enum,
		Font = Font,
		TweenInfo = TweenInfo,
		task = task,
		TextService = game:GetService("TextService"),
		UserInputService = game:GetService("UserInputService"),
		GuiService = game:GetService("GuiService"),
		schedule = function(callback)
			local connection = heartbeat:Once(callback)
			return function()
				connection:Disconnect()
			end
		end,
		toolScheduler = {
			spawn = function(callback)
				task.spawn(callback)
			end,
			delay = function(seconds, callback)
				local thread = task.delay(seconds, callback)
				return function()
					if coroutine.status(thread) == "suspended" then
						task.cancel(thread)
					end
				end
			end,
		},
	}
end
