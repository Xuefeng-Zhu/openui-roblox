--!strict

local Tools = require("../lang/tools")

export type Environment = {
	Instance: typeof(Instance),
	UDim: typeof(UDim),
	UDim2: typeof(UDim2),
	Color3: typeof(Color3),
	ColorSequence: typeof(ColorSequence),
	Vector2: typeof(Vector2),
	Enum: typeof(Enum),
	Font: typeof(Font),
	TweenInfo: typeof(TweenInfo),
	task: typeof(task),
	TextService: TextService,
	UserInputService: UserInputService,
	GuiService: GuiService,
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
