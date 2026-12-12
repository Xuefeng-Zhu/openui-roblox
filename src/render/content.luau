--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
local UI = require("./widgets")

type Context = Tree.Context
local mapping: { [string]: (Context) -> any } = {}

local function stack(ctx: Context, panel: boolean?, gap: number?): any
	local root = if panel then UI.panel(ctx, "root") else UI.frame(ctx, "root")
	UI.list(ctx, "root", root, false, gap)
	return root
end

local function heading(ctx: Context, root: any, name: string, label: any, size: number?, order: number?): any
	return UI.text(ctx, name, root, label, {
		FontFace = ctx.env.Font.fromEnum(ctx.theme.boldFont),
		TextSize = size or 20,
		LayoutOrder = order or 0,
	})
end

local function caption(ctx: Context, root: any, name: string, label: any, order: number?)
	UI.text(ctx, name, root, label, { TextColor3 = ctx.theme.muted, TextSize = 14, LayoutOrder = order or 1 })
end

local function title(ctx: Context): any
	local props = ctx.props
	local root = stack(ctx, false, 4)
	heading(ctx, root, "Heading", props.title or props.heading, if ctx.type == "CardHeader" then 23 else 18)
	if props.subtitle or props.description then
		caption(ctx, root, "Description", props.subtitle or props.description)
	end
	return root
end

local function escape(text: string): string
	return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function markdown(text: string): string
	local output = {}
	for line in (text .. "\n"):gmatch("(.-)\n") do
		local value = escape(line)
		value = value:gsub("^`%s*", "`")
		value = value:gsub("`([^`]+)`", '<font face="monospace">%1</font>')
		value = value:gsub("%*%*(.-)%*%*", "<b>%1</b>"):gsub("__([^_]+)__", "<b>%1</b>")
		value = value:gsub("%*([^*]+)%*", "<i>%1</i>"):gsub("~~(.-)~~", "<s>%1</s>")
		value = value:gsub("%[([^%]]+)%]%([^%)]+%)", "<u>%1</u>")
		local level, header = value:match("^(#+)%s+(.*)$")
		if level then
			value = string.format('<font size="%d"><b>%s</b></font>', math.max(16, 27 - #level * 2), header)
		else
			value = value:gsub("^%s*[-*]%s+", "•  "):gsub("^&gt;%s?", "│  ")
		end
		table.insert(output, value)
	end
	return table.concat(output, "\n")
end

local glyphs = {
	["circle-check"] = "✓",
	check = "✓",
	["arrow-right"] = "→",
	["arrow-up"] = "↑",
	["arrow-down"] = "↓",
	plus = "+",
	minus = "−",
	x = "×",
	star = "★",
	heart = "♥",
	info = "ⓘ",
	menu = "☰",
	search = "⌕",
	download = "↓",
	["external-link"] = "↗",
	["triangle-alert"] = "⚠",
	bolt = "ϟ",
	zap = "ϟ",
	clock = "◷",
	calendar = "▦",
	user = "●",
	package = "◇",
}
local function icon(value: any): string
	local name = UI.textValue(value, "icon")
	return glyphs[name] or "◇"
end

local function image(
	ctx: Context,
	key: string,
	parent: any,
	src: any,
	alt: any,
	height: number,
	order: number?
): any
	local env, theme = ctx.env, ctx.theme
	local asset = UI.textValue(src)
	local supported = asset:match("^rbxasset[%w]*://")
		or asset:match("^https?://www%.roblox%.com/asset/%?id=%d+")
	if asset:match("^%d+$") then
		asset, supported = "rbxassetid://" .. asset, true
	end
	local wrapper = UI.frame(ctx, key, parent, {
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, 0, 0, height),
		BackgroundColor3 = theme.raised,
		BackgroundTransparency = 0,
		LayoutOrder = order or 0,
	})
	UI.round(ctx, key, wrapper, 8)
	local photo = ctx.part(key .. "_asset", "ImageLabel", {
		Size = env.UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		BackgroundTransparency = 1,
		ScaleType = env.Enum.ScaleType.Fit,
		Image = if supported then asset else "",
	}, wrapper)
	photo:SetAttribute("Alt", UI.textValue(alt))
	ctx.listen(key .. "_loaded", photo:GetPropertyChangedSignal("IsLoaded"), ctx.invalidate)
	UI.text(ctx, key .. "_alt", wrapper, alt, {
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = env.UDim2.new(1, -24, 1, 0),
		Position = env.UDim2.fromOffset(12, 0),
		TextColor3 = theme.muted,
		TextXAlignment = env.Enum.TextXAlignment.Center,
		Visible = not photo.IsLoaded,
	})
	return wrapper
end

local function tone(theme: any, variant: any): any
	local colors = {
		info = theme.accent,
		success = theme.success,
		warning = theme.warning,
		error = theme.danger,
		danger = theme.danger,
		neutral = theme.muted,
		green = theme.success,
		red = theme.danger,
	}
	return colors[variant] or theme.text
end

local function tag(ctx: Context): any
	local p, theme = ctx.props, ctx.theme
	local prefix = if p.icon
		then icon(if Model.isElement(p.icon) then p.icon.props.name else p.icon) .. "  "
		else ""
	local root = UI.text(ctx, "root", nil, prefix .. UI.textValue(p.text), {
		BackgroundColor3 = theme.raised,
		BackgroundTransparency = 0,
		TextColor3 = tone(theme, p.variant or p.color),
		TextSize = if p.size == "lg" then 16 else 13,
		Size = ctx.env.UDim2.fromOffset(0, 26),
		AutomaticSize = ctx.env.Enum.AutomaticSize.X,
		TextWrapped = false,
		FontFace = ctx.env.Font.fromEnum(theme.boldFont),
	})
	UI.round(ctx, "root", root, 13)
	UI.padding(ctx, "root", root, 10, 0)
	return root
end

local function callout(ctx: Context): any
	local p, theme = ctx.props, ctx.theme
	local visible = p.visible
	if Model.isBinding(visible) then
		visible =
			ctx.bind("visible", { name = ctx.id .. ":visible", value = visible, componentType = "callout" })
	end
	local root = stack(ctx, true, 5)
	root.Visible = visible ~= false
	local color = tone(theme, p.variant)
	UI.stroke(ctx, "root", root, color)
	ctx.part(
		"Tint",
		"UIGradient",
		{ Color = ctx.env.ColorSequence.new(theme.surface, theme.raised), Rotation = 90 },
		root
	)
	if p.title then
		local titleLabel = heading(ctx, root, "Title", p.title, 16)
		titleLabel.TextColor3 = color
	end
	if p.description then
		caption(ctx, root, "Description", p.description)
	end
	return root
end

local function narrative(ctx: Context): any
	local p = ctx.props
	local root = stack(ctx, false, 4)
	local size = ({ xs = 13, sm = 14, md = 16, lg = 20, xl = 25 })[p.size] or ctx.theme.textSize
	local value = p.value or p.text or p.label
	local marker = if p.trend == "up" then "  ↑" elseif p.trend == "down" then "  ↓" else ""
	local strong = ctx.type ~= "Text"
	UI.text(ctx, "Value", root, UI.textValue(value) .. marker, {
		TextSize = if ctx.type:match("^Metric") then math.max(size, 24) else size,
		FontFace = ctx.env.Font.fromEnum(
			if strong or p.variant == "heading" then ctx.theme.boldFont else ctx.theme.font
		),
		TextColor3 = if p.trend == "up"
			then ctx.theme.success
			elseif p.trend == "down" then ctx.theme.danger
			else ctx.theme.text,
	})
	if p.previousValue then
		UI.text(
			ctx,
			"PreviousValue",
			root,
			"<s>" .. escape(UI.textValue(p.previousValue)) .. "</s>",
			{ RichText = true, TextColor3 = ctx.theme.muted, LayoutOrder = 1, TextSize = 13 }
		)
	end
	local detail = p.subtext or (if ctx.type == "Metric" then p.label else nil)
	if detail then
		caption(ctx, root, "Detail", detail, 2)
	end
	return root
end

local function mediaText(ctx: Context): any
	local p = ctx.props
	local root = stack(ctx, false, 5)
	if p.src then
		image(ctx, "Photo", root, p.src, p.alt, if ctx.type == "ImageTextLarge" then 160 else 74)
	end
	if p.image then
		ctx.mount("image", p.image, root)
	end
	local label = (
		if p.icon then icon(if Model.isElement(p.icon) then p.icon.props.name else p.icon) .. "  " else ""
	) .. UI.textValue(p.title)
	heading(ctx, root, "Title", label, if p.bold == false then 15 else 17, 30)
	if p.subtitle then
		caption(ctx, root, "Subtitle", p.subtitle, 31)
	end
	if p.actionLabel or p.action then
		UI.button(ctx, "Action", root, p.actionLabel or p.title, function()
			ctx.dispatch(p.action, p.actionLabel or p.title)
		end, { LayoutOrder = 40, Size = ctx.env.UDim2.new(1, 0, 0, 32) }, not ctx.actionsEnabled)
	end
	return root
end

local function cardItem(ctx: Context): any
	local p = ctx.props
	local root = stack(ctx, true, 9)
	if p.bgImageSrc then
		image(ctx, "Cover", root, p.bgImageSrc, p.bgImageAlt, 110)
	end
	if p.title then
		heading(ctx, root, "Title", p.title, 17, 1)
	end
	for _, key in { "tag", "header", "lhs", "rhs", "top", "body", "bottom", "footer" } do
		ctx.mount(key, p[key], root)
	end
	return root
end

local function collection(ctx: Context): any
	local p, env = ctx.props, ctx.env
	local root = UI.frame(ctx, "root")
	local row = p.layout == "row" or p.layout == "horizontal" or p.layout == "grid"
	UI.list(ctx, "root", root, row, tonumber(p.gap) or ctx.theme.gap, {
		Wraps = p.layout == "grid",
		HorizontalFlex = if row then env.Enum.UIFlexAlignment.Fill else env.Enum.UIFlexAlignment.None,
	})
	ctx.mount("header", p.header, root)
	ctx.mount("items", p.items or p.rows or p.tags, root, if row then { flex = true } else nil)
	ctx.mount("footer", p.footer, root)
	if p.action then
		UI.button(ctx, "Action", root, "View details", function()
			ctx.dispatch(p.action, "View details")
		end, { LayoutOrder = 10000 }, not ctx.actionsEnabled)
	end
	return root
end

local function accordionItem(ctx: Context): any
	local p = ctx.props
	local root = stack(ctx, false, 7)
	UI.button(
		ctx,
		"Toggle",
		root,
		UI.textValue(p.trigger) .. (if ctx.localState.open then "  −" else "  +"),
		function()
			ctx.localState.open = not ctx.localState.open
			ctx.invalidate()
		end,
		{ BackgroundColor3 = ctx.theme.raised, TextColor3 = ctx.theme.text }
	)
	local body = UI.frame(ctx, "Body", root, { LayoutOrder = 10, Visible = ctx.localState.open == true })
	UI.list(ctx, "Body", body)
	ctx.mount("content", p.content, body)
	return root
end

local function pages(ctx: Context): any
	local root = stack(ctx)
	local props, env, theme = ctx.props, ctx.env, ctx.theme
	local tabs = ctx.type == "Tabs"
	local items = props.items or props.children or {}
	local active = ctx.localState.active
	local first
	local hasActive = false
	for _, item in items do
		if Model.isElement(item) then
			local key = if tabs then item.props.value or item.id else item.id
			first = first or key
			hasActive = hasActive or key == active
		end
	end
	if not hasActive then
		active = first
	end
	local row = UI.frame(ctx, "Navigation", root)
	UI.list(ctx, "Navigation", row, true, 6, { HorizontalFlex = env.Enum.UIFlexAlignment.Fill, Wraps = true })
	local body = UI.frame(ctx, "Pages", root, { LayoutOrder = 10 })
	UI.list(ctx, "Pages", body)
	for index, item in items do
		if not Model.isElement(item) then
			continue
		end
		local key = if tabs then item.props.value or item.id else item.id
		local current = key == active
		UI.button(ctx, "Page_" .. key, row, if tabs then item.props.trigger else tostring(index), function()
			ctx.localState.active = key
			ctx.invalidate()
		end, {
			Size = env.UDim2.fromOffset(if tabs then 110 else 36, 32),
			LayoutOrder = index,
			BackgroundColor3 = if current then theme.accent else theme.raised,
			TextColor3 = if current then theme.onAccent else theme.text,
		})
		local page = UI.frame(ctx, "Content_" .. key, body, { LayoutOrder = index, Visible = current })
		UI.list(ctx, "Content_" .. key, page)
		ctx.mount("page_" .. key, item, page)
	end
	return root
end

mapping.CardHeader = title
mapping.InlineHeader = title
mapping.MarkDownRenderer = function(ctx)
	return UI.text(ctx, "root", nil, markdown(UI.textValue(ctx.props.textMarkdown)), { RichText = true })
end
mapping.CodeBlock = function(ctx)
	local root = stack(ctx, true, 7)
	caption(ctx, root, "Language", ctx.props.language, 0)
	UI.text(
		ctx,
		"Code",
		root,
		ctx.props.codeString,
		{ LayoutOrder = 10, FontFace = ctx.env.Font.fromEnum(ctx.theme.monoFont) }
	)
	return root
end
mapping.Callout = callout
mapping.TextCallout = callout
mapping.Image = function(ctx)
	return image(ctx, "root", nil, ctx.props.src, ctx.props.alt, 126)
end
mapping.ImageBlock = function(ctx)
	return image(ctx, "root", nil, ctx.props.src, ctx.props.alt, 182)
end
mapping.ImageGallery = function(ctx)
	local root = stack(ctx)
	local images = ctx.props.images
	if Model.isArray(images) then
		for index, item in images do
			if Model.isObject(item) then
				image(ctx, "Photo_" .. index, root, item.src, item.alt, 126, index)
			end
		end
	end
	return root
end
mapping.Tag = tag
mapping.TagBlock = collection
mapping.Icon = function(ctx)
	local label =
		UI.text(ctx, "root", nil, icon(ctx.props.name), { TextColor3 = ctx.theme.accent, TextSize = 20 })
	label:SetAttribute("IconName", ctx.props.name)
	return label
end
mapping.IconButton = function(ctx)
	local button =
		UI.actionButton(ctx, icon(ctx.props.icon) .. "  " .. UI.textValue(ctx.props.name), ctx.props.action)
	if ctx.props.shape == "circle" then
		UI.round(ctx, "root", button, 18)
	end
	return button
end
mapping.Separator = function(ctx)
	local env = ctx.env
	return UI.frame(ctx, "root", nil, {
		AutomaticSize = env.Enum.AutomaticSize.None,
		Size = if ctx.props.orientation == "vertical"
			then env.UDim2.new(0, 1, 0, 36)
			else env.UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = ctx.theme.border,
		BackgroundTransparency = 0,
	})
end
mapping.Tabs = pages
mapping.Carousel = pages
mapping.TabItem = function(ctx)
	local root = stack(ctx)
	ctx.mount("content", ctx.props.content, root)
	return root
end
mapping.Accordion = collection
mapping.AccordionItem = accordionItem
mapping.Steps = collection
mapping.StepsItem = function(ctx)
	local root = stack(ctx, false, 5)
	heading(ctx, root, "Step", "•  " .. UI.textValue(ctx.props.title), 16)
	local details = ctx.props.details
	if type(details) == "string" then
		caption(ctx, root, "Details", details)
	else
		ctx.mount("details", details, root)
	end
	return root
end
mapping.Modal = function(ctx)
	local env, theme = ctx.env, ctx.theme
	local placeholder = UI.frame(ctx, "root", nil, { Visible = false })
	local open = ctx.props.open
	local write
	if Model.isBinding(open) then
		open, write = ctx.bind("open", { name = ctx.id .. ":open", value = open, componentType = "modal" })
	end
	if open ~= true then
		ctx.localState.closed = nil
	end
	if open ~= true or ctx.localState.closed then
		return placeholder
	end
	local function close()
		if write then
			write(false)
		else
			ctx.localState.closed = true
		end
		ctx.invalidate()
	end
	local overlay = ctx.modal(close)
	overlay.Size = env.UDim2.fromScale(1, 1)
	overlay.BackgroundTransparency = 1
	overlay.BorderSizePixel = 0
	overlay.ZIndex = 100
	ctx.expose(overlay)
	local backdrop = ctx.part("Backdrop", "TextButton", {
		Size = env.UDim2.fromScale(1, 1),
		BackgroundColor3 = env.Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Active = true,
		Selectable = false,
		Modal = true,
	}, overlay)
	ctx.listen("DismissBackdrop", backdrop.Activated, close)
	local dialog = UI.panel(ctx, "Dialog", overlay)
	dialog.Active = true
	dialog.ZIndex = 2
	dialog.AutomaticSize = env.Enum.AutomaticSize.None
	dialog.AnchorPoint = env.Vector2.new(0.5, 0.5)
	dialog.Position = env.UDim2.fromScale(0.5, 0.5)
	dialog.Size = env.UDim2.fromScale(0.9, 0.8)
	dialog.SelectionGroup = true
	dialog.SelectionBehaviorUp = env.Enum.SelectionBehavior.Stop
	dialog.SelectionBehaviorDown = env.Enum.SelectionBehavior.Stop
	dialog.SelectionBehaviorLeft = env.Enum.SelectionBehavior.Stop
	dialog.SelectionBehaviorRight = env.Enum.SelectionBehavior.Stop
	local widths = { sm = 360, md = 520, lg = 720 }
	ctx.part("DialogLimit", "UISizeConstraint", {
		MaxSize = env.Vector2.new(widths[ctx.props.size] or widths.md, 620),
	}, dialog)
	UI.text(ctx, "Title", dialog, ctx.props.title, {
		Size = env.UDim2.new(1, -82, 0, 36),
		AutomaticSize = env.Enum.AutomaticSize.None,
		FontFace = env.Font.fromEnum(theme.boldFont),
		TextSize = 18,
		TextTruncate = env.Enum.TextTruncate.AtEnd,
		TextWrapped = false,
	})
	UI.button(ctx, "Close", dialog, "Close", close, {
		Position = env.UDim2.new(1, 0, 0, 0),
		AnchorPoint = env.Vector2.new(1, 0),
		Size = env.UDim2.fromOffset(72, 32),
		BackgroundColor3 = theme.raised,
		TextColor3 = theme.text,
	})
	local body = ctx.part("DialogBody", "ScrollingFrame", {
		Position = env.UDim2.fromOffset(0, 42),
		Size = env.UDim2.new(1, 0, 1, -42),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = env.UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = env.Enum.AutomaticSize.Y,
		ScrollingDirection = env.Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		Selectable = false,
	}, dialog)
	UI.list(ctx, "DialogBody", body)
	ctx.mount("children", ctx.props.children, body)
	return placeholder
end
mapping.FollowUpItem = function(ctx)
	return UI.actionButton(ctx, UI.textValue(ctx.props.text), nil)
end
for _, name in
	{
		"FollowUpBlock",
		"EntityList",
		"ListBlock",
		"SnippetCardBlock",
		"OverviewCardBlock",
		"ContextCardBlock",
		"CompositeCardBlock",
		"VisualCardBlock",
	}
do
	mapping[name] = collection
end
for _, name in
	{ "SnippetCardItem", "OverviewCardItem", "ContextCardItem", "CompositeCardItem", "VisualCardItem" }
do
	mapping[name] = cardItem
end
for _, name in { "ListItem", "IconText", "ImageText", "ImageTextLarge" } do
	mapping[name] = mediaText
end
for _, name in { "BoldText", "Metric", "MetricIndicatorInline", "MetricIndicatorWithStrikethrough" } do
	mapping[name] = narrative
end

mapping.Text = function(ctx)
	if ctx.props.text ~= nil then
		return UI.mapping.Text(ctx)
	end
	return narrative(ctx)
end

return mapping
