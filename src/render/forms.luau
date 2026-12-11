--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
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
	local height = options.height or 38
	local box = ctx.part(key, "TextBox", {
		Size = options.size or env.UDim2.new(1, 0, 0, height),
		LayoutOrder = options.order or 0,
		BackgroundColor3 = theme.raised,
		BorderSizePixel = 0,
		TextColor3 = theme.text,
		PlaceholderColor3 = theme.muted,
		PlaceholderText = options.placeholder or "",
		TextSize = theme.textSize,
		FontFace = env.Font.fromEnum(theme.font),
		ClearTextOnFocus = false,
		MultiLine = multiline,
		TextWrapped = multiline,
		Selectable = true,
		TextXAlignment = env.Enum.TextXAlignment.Left,
		TextYAlignment = if multiline then env.Enum.TextYAlignment.Top else env.Enum.TextYAlignment.Center,
	}, parent)
	-- Record the expected text before assigning it. Roblox can defer property signals.
	local textKey = key .. "_textValue"
	ctx.localState[textKey] = value
	if box.Text ~= value then
		box.Text = value
	end
	local function readText()
		local text = box.Text
		if text ~= ctx.localState[textKey] then
			ctx.localState[textKey] = text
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
	return ctx.bind(name, { name = name, value = value, rules = props.rules })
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
		if dateRange then
			local first, last = text:match("^%s*(.-)%s*/%s*(.-)%s*$")
			write(if first and last then Model.object({ start = first, ["end"] = last }) else text)
		else
			write(text)
		end
	end, {
		height = if multiline then math.clamp(tonumber(props.rows) or 3, 2, 16) * 22 + 10 else 38,
		placeholder = props.placeholder
			or (if dateRange then "YYYY-MM-DD / YYYY-MM-DD" elseif date then "YYYY-MM-DD" else ""),
		multiline = multiline,
		invalid = issue ~= nil,
	})
	ctx.expose(box)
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
	local caption = props.placeholder or "Choose an option"
	if select then
		for _, item in items do
			if Model.isElement(item) and item.props.value == current then
				caption = item.props.label
			end
		end
		local trigger = UI.button(
			ctx,
			"Select",
			root,
			caption .. (if ctx.localState.open then "  ▴" else "  ▾"),
			function()
				ctx.localState.open = not ctx.localState.open
				ctx.invalidate()
			end,
			{ BackgroundColor3 = theme.raised, TextColor3 = theme.text }
		)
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
			local disabled = option.disabled == true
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
	local minimum = props.min or 0
	local maximum = math.max(minimum, props.max or 100)
	local step =
		math.max(0.001, props.step or (if props.variant == "discrete" then 1 else (maximum - minimum) / 100))
	local value, write, issue = bind(ctx, props.defaultValue or { minimum })
	local numeric = if Model.isArray(value) then tonumber(value[1]) or minimum else minimum
	local amount = math.clamp(numeric, minimum, maximum)
	local ratio = if minimum == maximum then 0 else (amount - minimum) / (maximum - minimum)
	local function adjust(delta: number)
		local result =
			math.clamp(minimum + math.round((amount + delta - minimum) / step) * step, minimum, maximum)
		write({ result })
	end
	UI.text(
		ctx,
		"Amount",
		root,
		UI.textValue(props.label or props.name) .. "  ·  " .. string.format("%.4g", amount)
	)
	local track = UI.frame(ctx, "Track", root, {
		LayoutOrder = 1,
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, 0, 0, 6),
		BackgroundTransparency = 0,
		BackgroundColor3 = theme.raised,
	})
	UI.round(ctx, "Track", track, 3)
	local fill = UI.frame(ctx, "Fill", track, {
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.fromScale(ratio, 1),
		BackgroundTransparency = 0,
		BackgroundColor3 = theme.accent,
	})
	UI.round(ctx, "Fill", fill, 3)
	local row = UI.frame(ctx, "Stepper", root, { LayoutOrder = 2 })
	UI.list(ctx, "Stepper", row, true, 8)
	for index, delta in { -step, step } do
		UI.button(ctx, "Step" .. index, row, if delta < 0 then "−" else "+", function()
			adjust(delta)
		end, {
			LayoutOrder = index,
			Size = env.UDim2.new(0.5, -4, 0, 32),
			BackgroundColor3 = theme.raised,
			TextColor3 = theme.text,
		})
	end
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
