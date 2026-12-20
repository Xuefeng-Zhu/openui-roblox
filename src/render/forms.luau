--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
local Calendar = require("./calendar")
local UI = require("./widgets")

type Context = Tree.Context
local Forms = {}
local mapping: { [string]: (Context) -> any } = {}

local function section(ctx: Context): any
	local root = UI.frame(ctx, "root")
	UI.list(ctx, "root", root, false, 7)
	return root
end

function Forms.errorText(ctx: Context, root: any, message: string?)
	if message then
		UI.text(
			ctx,
			"ValidationError",
			root,
			message,
			{ TextColor3 = ctx.theme.danger, TextSize = 13, LayoutOrder = 1000 }
		)
	end
end

function Forms.textBox(
	ctx: Context,
	key: string,
	parent: any,
	value: string,
	write: (string) -> (),
	options: Model.Object?
): any
	local env, theme = ctx.env, ctx.theme
	local options = options or {}
	local multiline = options.multiline == true
	local password = options.password == true
	local placeholder = options.placeholder or ""
	local height = options.height or 38
	local box = ctx.part(key, "TextBox", {
		Size = options.size or env.UDim2.new(1, 0, 0, height),
		LayoutOrder = options.order or 0,
		BackgroundColor3 = theme.raised,
		BorderSizePixel = 0,
		TextColor3 = theme.text,
		TextTransparency = if password then 1 else 0,
		PlaceholderColor3 = theme.muted,
		PlaceholderText = if password then "" else placeholder,
		TextSize = theme.textSize,
		FontFace = env.Font.fromEnum(theme.font),
		ClearTextOnFocus = false,
		TextEditable = options.readOnly ~= true,
		ShowNativeInput = not password,
		MultiLine = multiline,
		TextWrapped = multiline,
		Selectable = true,
		TextXAlignment = env.Enum.TextXAlignment.Left,
		TextYAlignment = if multiline then env.Enum.TextYAlignment.Top else env.Enum.TextYAlignment.Center,
	}, parent)
	local mask
	if password then
		-- The native editor handles selection, paste and IME. Only the overlay draws the value.
		mask = ctx.part(key .. "Mask", "TextLabel", {
			BackgroundTransparency = 1,
			Position = env.UDim2.fromOffset(10, 0),
			Size = env.UDim2.new(1, -20, 1, 0),
			TextXAlignment = env.Enum.TextXAlignment.Left,
			TextTruncate = env.Enum.TextTruncate.AtEnd,
			TextSize = theme.textSize,
			FontFace = env.Font.fromEnum(theme.font),
			ZIndex = box.ZIndex + 1,
		}, box)
	end
	local function drawMask(text: string)
		if mask then
			mask.Text = if text == "" then placeholder else string.rep("•", utf8.len(text) or #text)
			mask.TextColor3 = if text == "" then theme.muted else theme.text
		end
	end
	drawMask(value)
	-- Record the expected text before assigning it. Roblox can defer property signals.
	local textKey = key .. "_textValue"
	ctx.localState[textKey] = value
	if box.Text ~= value then
		box.Text = value
	end
	local function readText()
		local text = box.Text
		if box.TextEditable and text ~= ctx.localState[textKey] then
			ctx.localState[textKey] = text
			drawMask(text)
			write(text)
		end
	end
	UI.round(ctx, key, box, 7)
	UI.stroke(
		ctx,
		key,
		box,
		if options.invalid then theme.danger elseif box:IsFocused() then theme.accent else theme.border
	)
	UI.padding(ctx, key, box, 10, 6)
	ctx.listen(key .. "_text", box:GetPropertyChangedSignal("Text"), readText)
	ctx.listen(key .. "_focus", box.Focused, ctx.invalidate)
	ctx.listen(key .. "_blur", box.FocusLost, function(enter)
		readText()
		ctx.invalidate()
		if enter and not multiline then
			ctx.submitForm()
		end
	end)
	ctx.focus(box)
	return box
end

local function bind(ctx: Context, initial: any?): (any, (any) -> (), string?)
	local props = ctx.props
	local value = if not Model.isNull(props.value) then props.value else initial
	local name = UI.textValue(props.name, ctx.id)
	return ctx.bind(name, { name = name, value = value, rules = props.rules, slot = "value" })
end

local function input(ctx: Context): any
	local root = section(ctx)
	local props = ctx.props
	local value, write, issue = bind(ctx)
	local date = ctx.type == "DatePicker"
	local dateRange = date and props.mode == "range"
	local multiline = ctx.type == "TextArea"
	local display = if dateRange and Model.isObject(value)
		then UI.textValue(value.start) .. " / " .. UI.textValue(value["end"])
		else UI.textValue(value)
	local box = Forms.textBox(ctx, "Input", root, display, function(text)
		ctx.localState.rangeStart = nil
		if dateRange then
			local first, last = text:match("^%s*(.-)%s*/%s*(.-)%s*$")
			write(if first and last then Model.object({ start = first, ["end"] = last }) else text)
		else
			write(text)
		end
	end, {
		-- A later positional argument may still supply a state binding.
		readOnly = not ctx.canEditInput(),
		height = if multiline then math.clamp(tonumber(props.rows) or 3, 2, 16) * 22 + 10 else 38,
		placeholder = props.placeholder
			or (if dateRange then "YYYY-MM-DD / YYYY-MM-DD" elseif date then "YYYY-MM-DD" else ""),
		multiline = multiline,
		password = ctx.type == "Input" and props.type == "password",
		invalid = issue ~= nil,
	})
	ctx.expose(box)
	if date and box.TextEditable then
		Calendar(ctx, root, value, write)
	end
	Forms.errorText(ctx, root, issue)
	return root
end

local function choices(ctx: Context): any
	local props, theme = ctx.props, ctx.theme
	local root = section(ctx)
	local select = ctx.type == "Select"
	local toggles = ctx.type == "CheckBoxGroup" or ctx.type == "SwitchGroup"
	local multiple = props.type == "multiple" or (ctx.type == "Chips" and props.type ~= "single")
	local initial = props.defaultValue
	local items = if Model.isArray(props.items) then props.items else {}
	if toggles then
		initial = Model.object()
		for _, item in items do
			if Model.isElement(item) then
				initial[item.props.name] = item.props.defaultChecked == true
			end
		end
	end
	local current, write, issue = bind(ctx, initial)
	local editable = ctx.canEditInput()
	local caption = props.placeholder or "Choose an option"
	if select then
		for _, item in items do
			if Model.isElement(item) and item.props.value == current then
				caption = item.props.label
			end
		end
		local env = ctx.env
		local trigger = UI.button(ctx, "Select", root, caption, function()
			ctx.localState.open = not ctx.localState.open
			ctx.invalidate()
		end, {
			BackgroundColor3 = theme.raised,
			TextColor3 = theme.text,
			TextTruncate = env.Enum.TextTruncate.AtEnd,
		}, not editable)
		-- Draw in the right padding so the indicator works with any font or caption length.
		UI.padding(ctx, "Select", trigger, 28, 0)
		local angle = if ctx.localState.open then -45 else 45
		for name, side in { ChevronLeft = -1, ChevronRight = 1 } do
			ctx.part(name, "Frame", {
				AnchorPoint = env.Vector2.new(0.5, 0.5),
				Position = env.UDim2.new(1, 12 + side * 3, 0.5, 0),
				Size = env.UDim2.fromOffset(9, 2),
				Rotation = -side * angle,
				BackgroundColor3 = trigger.TextColor3,
				BackgroundTransparency = trigger.TextTransparency,
				BorderSizePixel = 0,
			}, trigger)
		end
		ctx.expose(trigger)
	end
	if not select or ctx.localState.open then
		for index, item in items do
			if not Model.isElement(item) then
				continue
			end
			local option = item.props
			local value = if toggles then option.name else option.value
			local selected = (toggles and Model.isObject(current) and current[value] == true)
				or (multiple and Model.isArray(current) and table.find(current, value) ~= nil)
				or (not multiple and current == value)
			local prefix = if toggles
				then (if selected then "☑  " else "☐  ")
				elseif selected then "✓  "
				else ""
			local disabled = not editable or option.disabled == true
			local key = "Option_" .. item.id .. "_" .. tostring(index)
			local button = UI.button(
				ctx,
				key,
				root,
				prefix .. UI.textValue(option.label or option.title, value),
				function()
					if disabled then
						return
					end
					if select then
						ctx.localState.open = false
					end
					if toggles then
						local values = Model.object()
						for name, itemValue in if Model.isObject(current) then current else {} do
							values[name] = itemValue
						end
						values[value] = not selected
						write(values)
					elseif multiple then
						local values = if Model.isArray(current) then table.clone(current) else {}
						local at = table.find(values, value)
						if at then
							table.remove(values, at)
						else
							table.insert(values, value)
						end
						write(values)
					else
						write(value)
					end
					ctx.invalidate()
				end,
				{
					LayoutOrder = index * 10,
					BackgroundColor3 = if selected then theme.accent else theme.raised,
					TextColor3 = if selected
						then theme.onAccent
						elseif disabled then theme.muted
						else theme.text,
					Interactable = not disabled,
					Selectable = not disabled,
				}
			)
			button:SetAttribute("OpenUIOption", UI.textValue(value))
			if option.description or option.subtitle then
				UI.text(
					ctx,
					key .. "_description",
					root,
					option.description or option.subtitle,
					{ LayoutOrder = index * 10 + 1, TextColor3 = theme.muted, TextSize = 13 }
				)
			end
			ctx.mount(key .. "_visual", option.icon or option.topContent, root)
		end
	end
	Forms.errorText(ctx, root, issue)
	return root
end

local function slider(ctx: Context): any
	local root = section(ctx)
	local props, env, theme = ctx.props, ctx.env, ctx.theme
	local min = props.min or 0
	local max = math.max(min, props.max or 100)
	local span = max - min
	local step = props.step or 0
	local increment = if step > 0 then step elseif props.variant == "discrete" then 1 else span / 100
	local snap = step > 0 or props.variant == "discrete"
	local value, write, issue = bind(ctx, props.defaultValue or { min })
	local amounts: { number } = {}
	for _, item in if Model.isArray(value) then value else {} do
		if not Model.isNull(item) then
			table.insert(amounts, math.clamp(tonumber(item) or min, min, max))
		end
	end
	if #amounts == 0 then
		amounts[1] = min
	end
	table.sort(amounts)
	local state = ctx.localState
	local function ratio(amount: number): number
		return if span == 0 then 0 else (amount - min) / span
	end
	local function selectThumb(index: number)
		state.thumb = index
		ctx.invalidate()
	end
	local function adjust(index: number, target: number)
		if snap and increment > 0 and target > min and target < max then
			target = min + math.round((target - min) / increment) * increment
		end
		local amount = math.clamp(target, amounts[index - 1] or min, amounts[index + 1] or max)
		if amount ~= amounts[index] then
			amounts[index] = amount
			write(table.clone(amounts))
		end
	end
	local amountText = {}
	for _, amount in amounts do
		table.insert(amountText, string.format("%.6g", amount))
	end
	UI.text(
		ctx,
		"Amount",
		root,
		UI.textValue(props.label or props.name) .. "  ·  " .. table.concat(amountText, " – ")
	)
	local editable = span > 0 and ctx.canEditInput()
	local track = ctx.part("Track", "TextButton", {
		LayoutOrder = 1,
		Size = env.UDim2.new(1, -20, 0, 36),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Selectable = editable,
		Active = editable,
		Interactable = editable,
	}, root)
	local rail = UI.frame(ctx, "Rail", track, {
		AnchorPoint = env.Vector2.new(0, 0.5),
		Position = env.UDim2.fromScale(0, 0.5),
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, 0, 0, 6),
		BackgroundTransparency = 0,
		BackgroundColor3 = theme.raised,
	})
	UI.round(ctx, "Rail", rail, 3)
	local first = if #amounts == 1 then 0 else ratio(amounts[1])
	local fill = UI.frame(ctx, "Fill", rail, {
		Position = env.UDim2.fromScale(first, 0),
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.fromScale(ratio(amounts[#amounts]) - first, 1),
		BackgroundTransparency = 0,
		BackgroundColor3 = theme.accent,
	})
	UI.round(ctx, "Fill", fill, 3)
	for index, amount in amounts do
		local key = "Thumb_" .. index
		local thumb = UI.frame(ctx, key, track, {
			AnchorPoint = env.Vector2.new(0.5, 0.5),
			Position = env.UDim2.fromScale(ratio(amount), 0.5),
			AutomaticSize = env.Enum.AutomaticSize.None,
			Size = env.UDim2.fromOffset(16, 16),
			BackgroundTransparency = 0,
			BackgroundColor3 = if index == (state.thumb or 1) then theme.accent else theme.muted,
			ZIndex = if index == (state.thumb or 1) then 2 else 1,
		})
		UI.round(ctx, key, thumb, 8)
	end
	if editable then
		ctx.focus(track)
		local userInput, gui, enum = env.UserInputService, env.GuiService, env.Enum
		local function targetAt(input: any): number
			local fraction = (input.Position.X - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1)
			return min + math.clamp(fraction, 0, 1) * span
		end
		ctx.listen("SliderPress", track.InputBegan, function(input)
			local kind = input.UserInputType
			if
				state.drag or (kind ~= enum.UserInputType.MouseButton1 and kind ~= enum.UserInputType.Touch)
			then
				return
			end
			local target = targetAt(input)
			local nearest = 1
			for index = 2, #amounts do
				if
					math.abs(amounts[index] - target) < math.abs(amounts[nearest] - target)
					or amounts[index] == amounts[nearest] and target > amounts[index]
				then
					nearest = index
				end
			end
			state.drag = input
			selectThumb(nearest)
			adjust(nearest, target)
			if gui then
				gui.SelectedObject = track
			end
		end)
		if userInput then
			ctx.listen("SliderMove", userInput.InputChanged, function(input)
				local drag = state.drag
				if
					drag
					and (
						input == drag and drag.UserInputType == enum.UserInputType.Touch
						or drag.UserInputType == enum.UserInputType.MouseButton1
							and input.UserInputType == enum.UserInputType.MouseMovement
					)
				then
					adjust(math.min(state.thumb or 1, #amounts), targetAt(input))
				end
			end)
			ctx.listen("SliderRelease", userInput.InputEnded, function(input)
				local drag = state.drag
				if
					drag
					and (
						input == drag
						or drag.UserInputType == enum.UserInputType.MouseButton1
							and input.UserInputType == enum.UserInputType.MouseButton1
					)
				then
					state.drag = nil
				end
			end)
			ctx.listen("SliderFocusReleased", userInput.WindowFocusReleased, function()
				state.drag = nil
			end)
			ctx.listen("SliderStep", userInput.InputBegan, function(input)
				if not gui or gui.SelectedObject ~= track or userInput:GetFocusedTextBox() then
					return
				end
				local key = input.KeyCode
				local keys = enum.KeyCode
				local index = math.min(state.thumb or 1, #amounts)
				if key == keys.Left or key == keys.ButtonL1 then
					adjust(
						index,
						if amounts[index] == max and snap
							then min + math.ceil(span / increment - 1) * increment
							else amounts[index] - increment
					)
				elseif key == keys.Right or key == keys.ButtonR1 then
					adjust(index, amounts[index] + increment)
				elseif key == keys.Home then
					adjust(index, min)
				elseif key == keys.End then
					adjust(index, max)
				elseif #amounts > 1 and (key == keys.Space or key == keys.ButtonA) then
					selectThumb(index % #amounts + 1)
				end
			end)
		end
	else
		state.drag = nil
	end
	ctx.expose(track)
	Forms.errorText(ctx, root, issue)
	return root
end

mapping.Form = function(ctx)
	local root = section(ctx)
	local scope = UI.textValue(ctx.props.name, ctx.id)
	ctx.mount("fields", ctx.props.fields or ctx.props.children, root, { scopesForm = true, scope = scope })
	ctx.mount(
		"buttons",
		ctx.props.buttons or ctx.props.submit,
		root,
		{ scopesForm = true, scope = scope, submit = true }
	)
	return root
end
mapping.FormControl = function(ctx)
	local root = section(ctx)
	UI.text(ctx, "Label", root, ctx.props.label, { FontFace = ctx.env.Font.fromEnum(ctx.theme.boldFont) })
	ctx.mount("input", ctx.props.input, root)
	if ctx.props.hint then
		UI.text(
			ctx,
			"Hint",
			root,
			ctx.props.hint,
			{ LayoutOrder = 100, TextColor3 = ctx.theme.muted, TextSize = 13 }
		)
	end
	return root
end
mapping.Label = function(ctx)
	return UI.text(ctx, "root", nil, ctx.props.text, { FontFace = ctx.env.Font.fromEnum(ctx.theme.boldFont) })
end
for _, name in { "Input", "TextArea", "DatePicker" } do
	mapping[name] = input
end
for _, name in { "Select", "CheckBoxGroup", "RadioGroup", "SwitchGroup", "Chips", "OptionCards" } do
	mapping[name] = choices
end
mapping.Slider = slider
for _, name in { "SelectItem", "CheckBoxItem", "RadioItem", "SwitchItem", "ChipItem", "OptionCard" } do
	mapping[name] = function(ctx)
		local root = section(ctx)
		UI.text(ctx, "OptionLabel", root, ctx.props.label or ctx.props.title or ctx.props.name)
		if ctx.props.description or ctx.props.subtitle then
			UI.text(
				ctx,
				"Description",
				root,
				ctx.props.description or ctx.props.subtitle,
				{ LayoutOrder = 10, TextColor3 = ctx.theme.muted }
			)
		end
		ctx.mount("visual", ctx.props.icon or ctx.props.topContent, root)
		return root
	end
end
Forms.mapping = mapping

return Forms
