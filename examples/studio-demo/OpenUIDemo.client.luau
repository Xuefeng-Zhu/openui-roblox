--!strict
-- OpenUI Roblox Studio demo (OFFLINE REPLAY: canned responses streamed in small chunks, no LLM).
-- Keys: 1 = dashboard, 2 = form with validation, 3 = query with Retry, T = toggle light/dark.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI"))

local samples = {
	[[
root = Stack([header, summary, trend, activity, footer], null, "l")
header = CardHeader("Station operations", "Orbital relay 07  /  Shift report")
summary = Stack([uptime, stock, power], "row", "m")
uptime = Card([TextContent("Relay uptime", "small"), TextContent("99.96%", "large-heavy"), Tag("In service", null, "sm", "success")])
stock = Card([TextContent("Cargo on hand", "small"), TextContent("248 units", "large-heavy"), Tag("Above target", null, "sm", "info")])
power = Card([TextContent("Power reserve", "small"), TextContent("76%", "large-heavy"), Tag("Stable", null, "sm", "success")])
trend = Card([CardHeader("Power draw", "Daily average over the past week"), chart])
chart = AreaChart(["Mon","Tue","Wed","Thu","Fri","Sat","Sun"], [Series("Reactor A", [34, 49, 44, 61, 54, 73, 68]), Series("Reactor B", [22, 32, 28, 38, 35, 45, 42])], null, null, "Megawatts", 178)
activity = Card([CardHeader("Cargo inspection", "Latest sensor and visual checks"), Table([Col("Cargo bay", ["Bay 01", "Bay 03", "Bay 06"]), Col("Units", [96, 88, 64]), Col("Status", ["Cleared", "Cleared", "Queued"])])])
footer = TextContent("Telemetry updated at 08:45 UTC", "small")
]],
	[[
root = Stack([CardHeader("Request station access", "Crew authorization  /  Orbital relay 07"), card], null, "l")
card = Card([Form("crew", Buttons([save]), [mail, pin, callsign])])
mail = FormControl("Crew email", Input("email", "crew@example.com", "email", {required: true, email: true}, "crew@relay"), "Use your assigned crew address.")
pin = FormControl("Access code", Input("code", "Six digits", "text", {required: true, pattern: "^\\d{6}$"}, "04"), "The code is listed on your shift badge.")
callsign = FormControl("Callsign", Input("callsign", "Your flight callsign", "text", {required: true}))
save = Button("Request access", Action([@ToAssistant("Request station access")]))
]],
	[[
root = Stack([header, panel], null, "l")
header = CardHeader("Cargo inventory", "Orbital relay 07  /  Storage manifest")
$zone = "primary"
stock = Query("inventory", { zone: $zone })
panel = Card([TextContent("Storage bays", "large-heavy"), TextContent(stock.summary), TextContent("The last known manifest stays available during a refresh.", "small")])
]],
}

local gui = Instance.new("ScreenGui")
gui.Name = "OpenUIDemo"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

local banner = Instance.new("TextLabel")
banner.Size = UDim2.new(1, 0, 0, 24)
banner.BackgroundColor3 = Color3.fromRGB(120, 40, 40)
banner.TextColor3 = Color3.new(1, 1, 1)
banner.Font = Enum.Font.GothamBold
banner.TextSize = 14
banner.Text = "OFFLINE REPLAY  |  1 dashboard  2 form  3 query  T theme"
banner.Parent = gui

local holder = Instance.new("Frame")
holder.Position = UDim2.fromOffset(0, 24)
holder.Size = UDim2.new(1, 0, 1, -24)
holder.BackgroundTransparency = 1
holder.Parent = gui

local theme = "dark"
local current = 1
local view: any = nil
local generation = 0

local function play(index: number)
	current = index
	generation += 1
	local mine = generation
	if view then
		view:destroy()
	end
	view = OpenUI.mount(holder, {
		theme = theme,
		tools = {
			provider = {
				inventory = function(args)
					task.wait(0.6)
					if args.zone == "primary" then
						return { summary = "248 units in 3 storage bays" }
					end
					error("The inventory service timed out. Check the connection and try again.", 0)
				end,
			},
		},
		onAction = function(event)
			print("[OpenUI action]", event.type, event.humanFriendlyMessage)
		end,
	})
	view.errors:Connect(function(diagnostics)
		for _, d in diagnostics do
			warn("[OpenUI]", d.message)
		end
	end)
	local source = samples[index]
	for i = 1, #source, 16 do
		if mine ~= generation then
			return
		end
		view:push(string.sub(source, i, i + 15))
		task.wait(0.03)
	end
	view:finish()
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	local key = input.KeyCode
	if key == Enum.KeyCode.One then
		task.spawn(play, 1)
	elseif key == Enum.KeyCode.Two then
		task.spawn(play, 2)
	elseif key == Enum.KeyCode.Three then
		task.spawn(play, 3)
	elseif key == Enum.KeyCode.T then
		theme = if theme == "dark" then "light" else "dark"
		task.spawn(play, current)
	end
end)

task.spawn(play, 1)
