--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
local Widgets = {}
type Context = Tree.Context

function Widgets.textValue(value: any, fallback: string?): string
	if type(value) == "string" then
		return value
	end
	if type(value) == "number" or type(value) == "boolean" then
		return tostring(value)
	end
	return fallback or ""
end

function Widgets.frame(ctx: Context, key: string, parent: any?, props: Model.Object?): any
	local settings = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = ctx.env.UDim2.new(1, 0, 0, 0),
		AutomaticSize = ctx.env.Enum.AutomaticSize.Y,
	}
	for name, value in props or {} do
		settings[name] = value
	end
	return ctx.part(key, "Frame", settings, parent)
end

function Widgets.list(
	ctx: Context,
	key: string,
	parent: any,
	horizontal: boolean?,
	gap: number?,
	extra: Model.Object?
)
	local env = ctx.env
	local props = {
		SortOrder = env.Enum.SortOrder.LayoutOrder,
		FillDirection = if horizontal
			then env.Enum.FillDirection.Horizontal
			else env.Enum.FillDirection.Vertical,
		Padding = env.UDim.new(0, gap or ctx.theme.gap),
	}
	for name, value in extra or {} do
		props[name] = value
	end
	return ctx.part(key .. "_layout", "UIListLayout", props, parent)
end

function Widgets.round(ctx: Context, key: string, parent: any, radius: number?)
	ctx.part(
		key .. "_corner",
		"UICorner",
		{ CornerRadius = ctx.env.UDim.new(0, radius or ctx.theme.radius) },
		parent
	)
end

function Widgets.stroke(ctx: Context, key: string, parent: any, color: any?)
	ctx.part(key .. "_stroke", "UIStroke", {
		Color = color or ctx.theme.border,
		Thickness = 1,
		ApplyStrokeMode = ctx.env.Enum.ApplyStrokeMode.Border,
	}, parent)
end

function Widgets.padding(ctx: Context, key: string, parent: any, x: number, y: number?)
	local udim = ctx.env.UDim.new
	ctx.part(key .. "_padding", "UIPadding", {
		PaddingLeft = udim(0, x),
		PaddingRight = udim(0, x),
		PaddingTop = udim(0, y or x),
		PaddingBottom = udim(0, y or x),
	}, parent)
end

function Widgets.panel(ctx: Context, key: string, parent: any?, color: any?): any
	local frame = Widgets.frame(
		ctx,
		key,
		parent,
		{ BackgroundTransparency = 0, BackgroundColor3 = color or ctx.theme.surface }
	)
	Widgets.round(ctx, key, frame)
	Widgets.stroke(ctx, key, frame)
	Widgets.padding(ctx, key, frame, ctx.theme.padding)
	return frame
end

function Widgets.text(ctx: Context, key: string, parent: any?, value: any, extra: Model.Object?): any
	local env, theme = ctx.env, ctx.theme
	local settings = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = env.UDim2.new(1, 0, 0, 0),
		AutomaticSize = env.Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextXAlignment = env.Enum.TextXAlignment.Left,
		Text = Widgets.textValue(value),
		TextSize = theme.textSize,
		TextColor3 = theme.text,
		FontFace = env.Font.fromEnum(theme.font),
		RichText = false,
	}
	for name, item in extra or {} do
		settings[name] = item
	end
	local label = ctx.part(key, "TextLabel", settings, parent)
	ctx.part(key .. "_text_size", "UITextSizeConstraint", { MinTextSize = 12, MaxTextSize = 48 }, label)
	return label
end

function Widgets.button(
	ctx: Context,
	key: string,
	parent: any?,
	label: any,
	callback: () -> (),
	extra: Model.Object?,
	disabled: boolean?
): any
	local env, theme = ctx.env, ctx.theme
	local settings = {
		BackgroundColor3 = theme.accent,
		TextColor3 = theme.onAccent,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = env.UDim2.new(1, 0, 0, 36),
		Text = Widgets.textValue(label),
		TextSize = theme.textSize,
		FontFace = env.Font.fromEnum(theme.boldFont),
		AutoButtonColor = true,
		Selectable = true,
	}
	for name, item in extra or {} do
		settings[name] = item
	end
	if disabled ~= nil then
		settings.Active = not disabled
		settings.Interactable = not disabled
		settings.AutoButtonColor = not disabled
		settings.Selectable = not disabled
		settings.TextTransparency = if disabled then 0.45 else 0
	end
	local button = ctx.part(key, "TextButton", settings, parent)
	Widgets.round(ctx, key, button, 7)
	ctx.part(key .. "_text_size", "UITextSizeConstraint", { MinTextSize = 12, MaxTextSize = 28 }, button)
	ctx.listen(key .. "_activated", button.Activated, callback)
	if settings.Selectable then
		ctx.focus(button)
	end
	return button
end

function Widgets.container(ctx: Context): any
	local props, env = ctx.props, ctx.env
	local row = props.direction == "row" or props.direction == "horizontal"
	local root = if ctx.type == "Card" and props.variant ~= "clear"
		then Widgets.panel(ctx, "root")
		else Widgets.frame(ctx, "root")
	local flex = { between = "SpaceBetween", around = "SpaceAround", evenly = "SpaceEvenly" }
	local vertical = { start = "Top", center = "Center", ["end"] = "Bottom" }
	local horizontal = { start = "Left", center = "Center", ["end"] = "Right" }
	local sizes = { none = 0, xs = 4, s = 8, m = 12, l = 18, xl = 24, ["2xl"] = 32 }
	local gap = tonumber(props.gap) or sizes[props.gap] or ctx.theme.gap
	local children = props.children or props.buttons
	local count = if Model.isArray(children) then #children else 0
	if row and props.wrap and count > 0 then
		local columns = math.min(count, 3)
		ctx.part("root_layout", "UIGridLayout", {
			SortOrder = env.Enum.SortOrder.LayoutOrder,
			FillDirectionMaxCells = columns,
			CellPadding = env.UDim2.fromOffset(gap, gap),
			CellSize = env.UDim2.new(1 / columns, -gap * (columns - 1) / columns, 0, 110),
		}, root)
	else
		Widgets.list(ctx, "root", root, row, gap, {
			HorizontalFlex = env.Enum.UIFlexAlignment[if row then flex[props.justify] or "Fill" else "None"],
			HorizontalAlignment = env.Enum.HorizontalAlignment[horizontal[if row
				then props.justify
				else props.align] or "Left"],
			VerticalAlignment = env.Enum.VerticalAlignment[vertical[if row
				then props.align
				else props.justify] or "Top"],
		})
	end
	if props.title then
		Widgets.text(
			ctx,
			"title",
			root,
			props.title,
			{ TextSize = 20, FontFace = env.Font.fromEnum(ctx.theme.boldFont) }
		)
	end
	ctx.mount("children", children, root, if row and not props.wrap then { flex = true } else nil)
	return root
end

function Widgets.actionButton(ctx: Context, label: string, action: any): any
	local theme, props = ctx.theme, ctx.props
	local primary = not props.variant or props.variant == "primary"
	local submit = primary and (ctx.submit or ctx.scope ~= nil)
	if submit and Model.isAction(action) then
		submit = false
		for _, step in action.steps do
			if step.name ~= "Set" and step.name ~= "Reset" and step.name ~= "OpenUrl" then
				submit = true
				break
			end
		end
	end
	local function activate()
		ctx.dispatch(action, label, submit)
	end
	local heights = { ["extra-small"] = 28, small = 32, large = 44 }
	local control = Widgets.button(ctx, "root", nil, label, activate, {
		Size = ctx.env.UDim2.new(1, 0, 0, heights[props.size] or 36),
		BackgroundColor3 = if props.type == "destructive"
			then theme.danger
			elseif primary then theme.accent
			else theme.raised,
		TextColor3 = if primary or props.type == "destructive" then theme.onAccent else theme.text,
		BackgroundTransparency = if props.variant == "ghost" or props.variant == "tertiary" then 1 else 0,
	}, not ctx.actionsEnabled)
	if submit and ctx.actionsEnabled then
		ctx.onSubmit(control, activate)
	end
	return control
end

Widgets.mapping = {
	Stack = Widgets.container,
	Card = Widgets.container,
	Buttons = Widgets.container,
	Text = function(ctx: Context)
		return Widgets.text(ctx, "root", nil, ctx.props.text or ctx.props.value, {
			TextSize = if ctx.props.variant == "heading" then 22 else ctx.theme.textSize,
		})
	end,
	TextContent = function(ctx: Context)
		local size = ctx.props.size or ""
		local large = size:find("large", 1, true) ~= nil
		local heavy = size:find("heavy", 1, true) ~= nil
		return Widgets.text(ctx, "root", nil, ctx.props.text, {
			TextSize = if large then 26 elseif size:find("small", 1, true) then 13 else ctx.theme.textSize,
			FontFace = ctx.env.Font.fromEnum(if heavy then ctx.theme.boldFont else ctx.theme.font),
		})
	end,
	Button = function(ctx: Context)
		return Widgets.actionButton(ctx, Widgets.textValue(ctx.props.label), ctx.props.action)
	end,
}

return Widgets
