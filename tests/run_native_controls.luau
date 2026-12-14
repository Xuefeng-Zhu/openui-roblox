--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")
local Support = require("./support")

local function mount(source: string)
	local env = Mock.new()
	local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
	view:setResponse(source)
	return view, env
end

local function press(env: any, key: string, device: string?)
	env.UserInputService.InputBegan:Fire({
		KeyCode = env.Enum.KeyCode[key],
		UserInputType = env.Enum.UserInputType[device or "Keyboard"],
	}, false)
	env.tick()
end

local function click(env: any, control: any)
	Mock.click(control)
	env.tick()
end

return function(): Support.Counts
	return Support.run("Native controls and focus", {
		{
			name = "The mock rejects unknown layout enum members",
			check = function()
				local env = Mock.new()
				assert(env.Enum.SortOrder.LayoutOrder.Name == "LayoutOrder")
				assert(not pcall(function()
					return env.Enum.SortOrder.InvalidLayout
				end))
			end,
		},
		{
			name = "Stacked bars share slots and use separate positive and negative totals",
			check = function()
				local view = mount([[
root = Stack([bars, grouped, horizontal])
data = [Series("A", [4]), Series("B", [8]), Series("C", [-3]), Series("D", [-1])]
bars = BarChart(["Mon"], data, "stacked")
grouped = BarChart(["Mon"], data, "grouped")
horizontal = HorizontalBarChart(["Mon"], data, "stacked")
]])
				local function bar(id, index)
					return assert(view:instanceFor(id):FindFirstChild("Bar_" .. index .. "_1", true))
				end
				local function close(a, b)
					assert(math.abs(a - b) < 0.00001)
				end
				local bars = view:instanceFor("bars")
				assert(bars:FindFirstChild("YTick_4", true).Text == "12")
				assert(bars:FindFirstChild("YTick_0", true).Text == "-4")
				local a, b, c, d = bar("bars", 1), bar("bars", 2), bar("bars", 3), bar("bars", 4)
				assert(a.Position.X.Scale == b.Position.X.Scale and c.Position.X.Scale == a.Position.X.Scale)
				close(b.Position.Y.Scale + b.Size.Y.Scale, a.Position.Y.Scale)
				close(a.Position.Y.Scale + a.Size.Y.Scale, c.Position.Y.Scale)
				close(c.Position.Y.Scale + c.Size.Y.Scale, d.Position.Y.Scale)
				close(b.Size.Y.Scale, 2 * a.Size.Y.Scale)
				assert(bar("grouped", 1).Position.X.Scale < bar("grouped", 2).Position.X.Scale)
				local left, right = bar("horizontal", 1), bar("horizontal", 2)
				close(left.Position.Y.Scale, right.Position.Y.Scale)
				close(left.Position.X.Scale + left.Size.X.Scale, right.Position.X.Scale)
				view:destroy()
			end,
		},
		{
			name = "Table paginates the 101st row and reports omitted columns",
			check = function()
				local rows, columns = {}, { 'Col("First", rows)' }
				for index = 1, 101 do
					rows[index] = tostring(index)
				end
				for index = 2, 17 do
					columns[index] = string.format('Col("Column %d", ["cell"])', index)
				end
				local view, env = mount(
					"root = Stack([data])\ndata = Table(["
						.. table.concat(columns, ",")
						.. "])\nrows = ["
						.. table.concat(rows, ",")
						.. "]"
				)
				local data = assert(view:instanceFor("data"))
				local navigation = assert(data:FindFirstChild("Pagination"))
				local previous, nextPage = navigation.PreviousPage, navigation.NextPage
				assert(data.ColumnNotice.Text == "Showing 16 of 17 columns")
				assert(data.Row_0:GetAttribute("ColumnCount") == 16)
				assert(data:FindFirstChild("Row_100") and not data:FindFirstChild("Row_101"))
				assert(navigation.PageNumber.Text == "Page 1 of 2" and not previous.Interactable)
				click(env, nextPage)
				assert(navigation.PageNumber.Text == "Page 2 of 2" and not nextPage.Interactable)
				assert(
					data.Row_101.Row_101_1.Row_101_1_text.Text == "101" and not data:FindFirstChild("Row_100")
				)
				click(env, previous)
				assert(navigation.PageNumber.Text == "Page 1 of 2" and data:FindFirstChild("Row_100"))
				click(env, nextPage)
				view:edit("rows = [1]")
				assert(not data:FindFirstChild("Pagination") and data:FindFirstChild("Row_1"))
				view:destroy()
			end,
		},
		{
			name = "slider handles captured mouse and touch drags, keyboard steps and gamepad shoulders",
			check = function()
				local view, env = mount([[
root = Stack([level])
$volume = [10]
level = Slider("volume", "discrete", 0, 100, 10, null, "Volume", null, $volume)
]])
				local track = assert(view:instanceFor("level"))
				local inputTypes = env.Enum.UserInputType
				local input = env.UserInputService
				track.AbsolutePosition, track.AbsoluteSize =
					env.Vector2.new(100, 40), env.Vector2.new(200, 36)
				local function pointer(kind, x)
					return { UserInputType = kind, Position = env.Vector2.new(x, 50) }
				end
				local function checkAmount(expected: number)
					Support.equal(view:getState().state["$volume"], { expected }, "Bound volume")
					local thumb = track:FindFirstChild("Thumb_1")
					assert(
						thumb.Size.X.Offset == 16 and math.abs(thumb.Position.X.Scale - expected / 100) < 1e-9
					)
				end
				local mouse = pointer(inputTypes.MouseButton1, 143)
				track.InputBegan:Fire(mouse)
				env.tick()
				checkAmount(20)
				assert(env.GuiService.SelectedObject == track)
				input.InputChanged:Fire(pointer(inputTypes.MouseMovement, 253))
				env.tick()
				checkAmount(80)
				input.InputEnded:Fire(mouse)
				input.InputChanged:Fire(pointer(inputTypes.MouseMovement, 300))
				env.tick()
				checkAmount(80)
				local touch = pointer(inputTypes.Touch, 179)
				track.InputBegan:Fire(touch)
				input.InputChanged:Fire(pointer(inputTypes.Touch, 300))
				env.tick()
				checkAmount(40)
				touch.Position = env.Vector2.new(222, 50)
				input.InputChanged:Fire(touch)
				input.InputEnded:Fire(touch)
				env.tick()
				checkAmount(60)
				press(env, "Right")
				checkAmount(70)
				press(env, "ButtonR1", "Gamepad1")
				checkAmount(80)
				press(env, "Home")
				checkAmount(0)
				press(env, "End")
				checkAmount(100)
				view:destroy()
				assert(env.GuiService.SelectedObject == nil)
			end,
		},
		{
			name = "continuous range sliders move the nearest thumb without rounding or crossing",
			check = function()
				local view, env = mount([[
root = Stack([limits])
$bounds = [0.2, 0.8]
limits = Slider("limits", "continuous", 0, 1, null, null, "Limits", null, $bounds)
]])
				local track = view:instanceFor("limits")
				track.AbsoluteSize = env.Vector2.new(1000, 36)
				local inputTypes = env.Enum.UserInputType
				local touch = { UserInputType = inputTypes.Touch, Position = env.Vector2.new(347, 0) }
				track.InputBegan:Fire(touch)
				env.tick()
				Support.equal(view:getState().state["$bounds"], { 0.347, 0.8 }, "Continuous position")
				touch.Position = env.Vector2.new(950, 0)
				env.UserInputService.InputChanged:Fire(touch)
				env.UserInputService.InputEnded:Fire(touch)
				env.tick()
				Support.equal(view:getState().state["$bounds"], { 0.8, 0.8 }, "Thumbs cannot cross")
				press(env, "ButtonA", "Gamepad1")
				press(env, "ButtonR1", "Gamepad1")
				assert(math.abs(view:getState().state["$bounds"][2] - 0.81) < 1e-9)
				view:destroy()
			end,
		},
		{
			name = "calendar lays out leap days and commits a single ISO date",
			check = function()
				local view, env = mount([[
root = Stack([day])
$chosen = "2024-01-12"
day = DatePicker("date", "single", null, $chosen)
]])
				local box = view:instanceFor("day")
				local toggle = box.Parent:FindFirstChild("CalendarToggle")
				click(env, toggle)
				local panel = assert(box.Parent:FindFirstChild("Calendar"))
				assert(panel:FindFirstChild("Month", true).Text == "January 2024")
				click(env, panel:FindFirstChild("NextMonth", true))
				assert(panel:FindFirstChild("Month", true).Text == "February 2024")
				local grid = assert(panel:FindFirstChild("Days"))
				assert(
					grid.Size.Y.Offset > 200
						and grid:FindFirstChildOfClass("UIGridLayout").FillDirectionMaxCells == 7
				)
				assert(grid:FindFirstChild("Day_1").LayoutOrder == 12)
				assert(grid:FindFirstChild("Day_30") == nil)
				local leap = grid:FindFirstChild("Day_29")
				assert(leap.Text == "29" and leap:GetAttribute("OpenUIDate") == "2024-02-29")
				env.GuiService.SelectedObject = leap
				click(env, leap)
				assert(view:getState().state["$chosen"] == "2024-02-29" and box.Text == "2024-02-29")
				assert(
					box.Parent:FindFirstChild("Calendar") == nil and env.GuiService.SelectedObject == toggle
				)
				view:destroy()
			end,
		},
		{
			name = "calendar commits a sorted range spanning two months after the second click",
			check = function()
				local view, env = mount([[
root = Stack([dates])
$trip = {start: "2024-12-01", end: "2024-12-03"}
dates = DatePicker("trip", "range", null, $trip)
]])
				local box = view:instanceFor("dates")
				click(env, box.Parent:FindFirstChild("CalendarToggle"))
				local panel = box.Parent:FindFirstChild("Calendar")
				click(env, panel:FindFirstChild("NextMonth", true))
				assert(panel:FindFirstChild("Month", true).Text == "January 2025")
				click(env, panel:FindFirstChild("Day_2", true))
				assert(view:getState().state["$trip"].start == "2024-12-01")
				click(env, panel:FindFirstChild("PreviousMonth", true))
				click(env, panel:FindFirstChild("Day_29", true))
				local range = view:getState().state["$trip"]
				assert(range.start == "2024-12-29" and range["end"] == "2025-01-02")
				assert(box.Text == "2024-12-29 / 2025-01-02")
				view:destroy()
			end,
		},
		{
			name = "modal escapes scrolling, traps keyboard and gamepad focus, and closes three ways",
			check = function()
				local env = Mock.new()
				local playerGui = env.Instance.new("PlayerGui")
				local screen = env.Instance.new("ScreenGui")
				screen.Parent, screen.DisplayOrder = playerGui, 3
				local scroll = env.Instance.new("ScrollingFrame")
				scroll.Parent = screen
				local view = OpenUI.mount(scroll, { env = env, embedded = true })
				view:setResponse([[
root = Stack([launch, outside, popup])
$open = false
launch = Button("Open", @Set($open, true))
outside = Input("outside", "Outside")
popup = Modal("Crew details", $open, [form], "sm")
form = Form("crew", Buttons([save]), [FormControl("Name", field)])
save = Button("Save")
field = Input("name", "Name")
]])
				local launch = view:instanceFor("launch")
				local outside = view:instanceFor("outside")
				env.GuiService.SelectedObject = launch
				outside:CaptureFocus()
				click(env, launch)
				local overlay = view:instanceFor("popup")
				local dialog = overlay:FindFirstChild("Dialog")
				local close = dialog:FindFirstChild("Close")
				local field, save = view:instanceFor("field"), view:instanceFor("save")
				assert(overlay.Visible and overlay.Size.Y.Scale == 1 and not overlay:IsDescendantOf(scroll))
				assert(overlay.Parent:IsA("ScreenGui") and overlay.Parent.DisplayOrder == 4)
				assert(dialog:FindFirstChild("Title").Text == "Crew details")
				assert(dialog:FindFirstChild("DialogLimit").MaxSize.X == 360 and dialog.SelectionGroup)
				assert(env.GuiService.SelectedObject == close and not outside:IsFocused())
				assert(close.NextSelectionUp == save and save.NextSelectionDown == close)
				env.GuiService.SelectedObject = launch
				assert(env.GuiService.SelectedObject == close)
				outside:CaptureFocus()
				assert(not outside:IsFocused())
				press(env, "Tab")
				assert(env.GuiService.SelectedObject == field and field:IsFocused())
				env.UserInputService.pressed = { [env.Enum.KeyCode.LeftShift] = true }
				press(env, "Tab")
				assert(env.GuiService.SelectedObject == close and not field:IsFocused())
				env.UserInputService.pressed = nil
				press(env, "Escape")
				assert(
					view:getState().state["$open"] == false
						and screen.Parent:FindFirstChild("OpenUIModals") == nil
				)
				assert(env.GuiService.SelectedObject == launch and outside:IsFocused())
				click(env, launch)
				click(env, view:instanceFor("popup"):FindFirstChild("Backdrop"))
				assert(view:getState().state["$open"] == false)
				click(env, launch)
				click(env, view:instanceFor("popup"):FindFirstChild("Close", true))
				assert(view:getState().state["$open"] == false)
				view:destroy()
			end,
		},
		{
			name = "top modal across embedded views receives gamepad input and releases focus on destruction",
			check = function()
				local env = Mock.new()
				local container = env.Instance.new("Frame")
				local first = OpenUI.mount(container, { env = env, embedded = true })
				local second = OpenUI.mount(container, { env = env, embedded = true })
				first:setResponse([[
root = Stack([open, dialog])
$show = false
open = Button("Open", @Set($show, true))
dialog = Modal("First", $show, [TextContent("Body")])
]])
				local open = first:instanceFor("open")
				env.GuiService.SelectedObject = open
				click(env, open)
				local previous = first:instanceFor("dialog")
				second:setResponse([[
root = Stack([dialog])
$show = true
dialog = Modal("Second", $show, [TextContent("Body")])
]])
				local active = second:instanceFor("dialog")
				assert(active.Visible and not previous.Visible)
				assert(env.GuiService.SelectedObject == active:FindFirstChild("Close", true))
				press(env, "ButtonB", "Gamepad1")
				assert(second:getState().state["$show"] == false and previous.Visible)
				assert(env.GuiService.SelectedObject == previous:FindFirstChild("Close", true))
				first:destroy()
				assert(env.GuiService.SelectedObject == nil and previous.Parent == nil)
				second:destroy()
			end,
		},
		{
			name = "Select draws a reversible chevron without adding glyphs to its caption",
			check = function()
				local view, env = mount([[
root = Stack([picker])
picker = Select("pick", [SelectItem("day", "Day Shift")])
]])
				local picker = view:instanceFor("picker")
				assert(picker.Text == "Choose an option")
				local left = assert(picker:FindFirstChild("ChevronLeft"))
				local right = assert(picker:FindFirstChild("ChevronRight"))
				assert(left.Rotation == 45 and right.Rotation == -45)
				click(env, picker)
				assert(left.Rotation == -45 and right.Rotation == 45)
				click(env, picker.NextSelectionDown)
				assert(picker.Text == "Day Shift")
				assert(left.Rotation == 45 and right.Rotation == -45)
				view:destroy()
			end,
		},
		{
			name = "native selection order skips hidden or disabled controls and recovers after edits",
			check = function()
				local view, env = mount([[
root = Stack([first, picker, disabled, last])
first = Button("First")
picker = Select("pick", [SelectItem("1", "One")])
disabled = OptionCards("disabled", "single", [OptionCard("disabled", "Disabled", null, null, true)])
last = Button("Last")
]])
				local first, picker, last =
					view:instanceFor("first"), view:instanceFor("picker"), view:instanceFor("last")
				env.GuiService:Select(view.root)
				assert(env.GuiService.SelectedObject == first and first.SelectionOrder == 1)
				env.GuiService.SelectedObject = first.NextSelectionDown
				assert(env.GuiService.SelectedObject == picker and picker.NextSelectionRight == last)
				click(env, picker)
				local option = picker.NextSelectionDown
				assert(option.Text == "One" and option.NextSelectionDown == last)
				env.GuiService.SelectedObject = option
				click(env, option)
				assert(env.GuiService.SelectedObject == last and picker.NextSelectionDown == last)
				view:edit("root = Stack([first, picker])")
				assert(env.GuiService.SelectedObject == picker and picker.NextSelectionDown == nil)
				assert(picker.NextSelectionLeft == first and first.NextSelectionLeft == nil)
				view:destroy()
			end,
		},
		{
			name = "chart downsampling keeps the full domain and late spikes with labelled axes",
			check = function()
				local labels, values = {}, {}
				for index = 1, 128 do
					labels[index] = '"Day ' .. index .. '"'
					values[index] = if index == 115 then "100" elseif index == 128 then "25" else "0"
				end
				local view = mount(
					"root = Stack([trend, bars])\n"
						.. 'trend = LineChart(labels, [Series("Load", values)], null, "Day", "Requests")\n'
						.. 'bars = BarChart(labels, [Series("Load", values)])\n'
						.. "labels = ["
						.. table.concat(labels, ",")
						.. "]\n"
						.. "values = ["
						.. table.concat(values, ",")
						.. "]"
				)
				local trend, bars = view:instanceFor("trend"), view:instanceFor("bars")
				local plot = assert(trend:FindFirstChild("Plot"))
				assert(plot.Size.Y.Offset > 100 and plot:FindFirstChild("YAxis"))
				assert(
					trend:FindFirstChild("XLabel").Text == "Day"
						and trend:FindFirstChild("YLabel").Text == "Requests"
				)
				assert(plot:FindFirstChild("YTick_4").Text == "100")
				assert(trend:FindFirstChild("XTick_5", true).Text == "Day 128")
				local points, foundPeak, last = 0, false, nil
				for _, child in plot:GetChildren() do
					if child.Name:match("^Point_") then
						points += 1
						local x, y = child.Position.X.Scale, child.Position.Y.Scale
						foundPeak = foundPeak or (x > 0.85 and y < 0.1)
						if not last or x > last.Position.X.Scale then
							last = child
						end
					end
				end
				assert(foundPeak and points <= 64 and last.Position.X.Scale > 0.95)
				assert(last.Position.Y.Scale > 0.68 and last.Position.Y.Scale < 0.72)
				local finalBar = bars:FindFirstChild("Bar_1_64", true)
				assert(finalBar and finalBar.Position.X.Scale > 0.94 and finalBar.Size.Y.Scale > 0.10)
				assert(bars:FindFirstChild("Bar_1_65", true) == nil)
				view:destroy()
			end,
		},
	})
end
