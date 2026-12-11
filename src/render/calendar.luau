--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
local UI = require("./widgets")

local months = {
	"January",
	"February",
	"March",
	"April",
	"May",
	"June",
	"July",
	"August",
	"September",
	"October",
	"November",
	"December",
}
local monthLengths = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local weekdays = { "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa" }

local function monthLength(year: number, month: number): number
	if month == 2 and year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) then
		return 29
	end
	return monthLengths[month]
end

local function firstWeekday(year: number, month: number): number
	local previous = year - 1
	-- January 1 of year 1 was a Monday in the proleptic Gregorian calendar.
	local days = 365 * previous + previous // 4 - previous // 100 + previous // 400 + 1
	for index = 1, month - 1 do
		days += monthLength(year, index)
	end
	return days % 7
end

return function(ctx: Tree.Context, root: any, value: any, write: (any) -> ())
	local env, theme, state = ctx.env, ctx.theme, ctx.localState
	local range = ctx.props.mode == "range"
	local startDate = if range and Model.isObject(value)
		then UI.textValue(value.start)
		else UI.textValue(value)
	local endDate = if range and Model.isObject(value) then UI.textValue(value["end"]) else ""
	local toggle = UI.button(
		ctx,
		"CalendarToggle",
		root,
		if state.calendarOpen then "Hide calendar" else "Show calendar",
		function()
			state.calendarOpen = not state.calendarOpen
			state.rangeStart = nil
			if state.calendarOpen then
				local year, month = startDate:match("^(%d%d%d%d)%-(%d%d)%-%d%d$")
				local today = os.date("*t")
				if
					year
					and month
					and tonumber(year) >= 1
					and tonumber(month) >= 1
					and tonumber(month) <= 12
				then
					state.calendarMonth = tonumber(year) * 12 + tonumber(month) - 1
				else
					state.calendarMonth = today.year * 12 + today.month - 1
				end
			end
			ctx.invalidate()
		end,
		{ LayoutOrder = 1, Size = env.UDim2.new(1, 0, 0, 30) }
	)
	if not state.calendarOpen then
		return
	end
	local monthIndex: number = state.calendarMonth
	local year, month = monthIndex // 12, monthIndex % 12 + 1
	local panel = UI.panel(ctx, "Calendar", root)
	panel.LayoutOrder = 2
	UI.list(ctx, "Calendar", panel, false, 5)
	local header = UI.frame(ctx, "MonthNavigation", panel, {
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, 0, 0, 32),
	})
	UI.text(ctx, "Month", header, string.format("%s %d", months[month], year), {
		Size = env.UDim2.new(1, -72, 1, 0),
		Position = env.UDim2.fromOffset(36, 0),
		TextXAlignment = env.Enum.TextXAlignment.Center,
		TextTruncate = env.Enum.TextTruncate.AtEnd,
		TextWrapped = false,
		AutomaticSize = env.Enum.AutomaticSize.None,
	})
	for _, direction in { -1, 1 } do
		local previous = direction == -1
		local target = monthIndex + direction
		if target >= 12 and target < 10000 * 12 then
			UI.button(
				ctx,
				if previous then "PreviousMonth" else "NextMonth",
				header,
				if previous then "‹" else "›",
				function()
					state.calendarMonth = target
					ctx.invalidate()
				end,
				{
					Size = env.UDim2.fromOffset(32, 32),
					Position = if previous then env.UDim2.fromOffset(0, 0) else env.UDim2.new(1, -32, 0, 0),
				}
			)
		end
	end
	local grid = UI.frame(ctx, "Days", panel, {
		LayoutOrder = 1,
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, 0, 0, 7 * 31),
	})
	ctx.part("DaysLayout", "UIGridLayout", {
		SortOrder = env.Enum.SortOrder.LayoutOrder,
		CellSize = env.UDim2.new(1 / 7, -3, 0, 28),
		CellPadding = env.UDim2.fromOffset(3, 3),
		FillDirectionMaxCells = 7,
	}, grid)
	for index, day in weekdays do
		UI.text(ctx, "Weekday_" .. index, grid, day, {
			LayoutOrder = index,
			AutomaticSize = env.Enum.AutomaticSize.None,
			TextXAlignment = env.Enum.TextXAlignment.Center,
			TextSize = 12,
			TextColor3 = theme.muted,
		})
	end
	local offset = firstWeekday(year, month)
	for index = 1, offset do
		UI.frame(ctx, "Blank_" .. index, grid, {
			LayoutOrder = 7 + index,
			AutomaticSize = env.Enum.AutomaticSize.None,
		})
	end
	for day = 1, monthLength(year, month) do
		local date = string.format("%04d-%02d-%02d", year, month, day)
		local picked = state.rangeStart
		local selected = if picked
			then date == picked
			else date == startDate or (range and startDate ~= "" and date > startDate and date <= endDate)
		local button = UI.button(ctx, "Day_" .. day, grid, tostring(day), function()
			if range and not state.rangeStart then
				state.rangeStart = date
				ctx.invalidate()
				return
			end
			if range then
				local first = state.rangeStart
				write(Model.object({
					start = if first < date then first else date,
					["end"] = if first < date then date else first,
				}))
			else
				write(date)
			end
			state.rangeStart = nil
			state.calendarOpen = false
			if
				env.GuiService
				and env.GuiService.SelectedObject
				and env.GuiService.SelectedObject:IsDescendantOf(panel)
			then
				env.GuiService.SelectedObject = toggle
			end
			ctx.invalidate()
		end, {
			LayoutOrder = 7 + offset + day,
			BackgroundColor3 = if selected then theme.accent else theme.raised,
			TextColor3 = if selected then theme.onAccent else theme.text,
		})
		button:SetAttribute("OpenUIDate", date)
	end
end
