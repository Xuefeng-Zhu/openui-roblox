--!strict

local Model = require("../lang/model")
local Tree = require("./tree")
local UI = require("./widgets")
local Forms = require("./forms")

type Context = Tree.Context
local mapping: { [string]: (Context) -> any } = {}

local function panel(ctx: Context): any
	local root = UI.panel(ctx, "root")
	UI.list(ctx, "root", root, false, 8)
	return root
end

local function drawPlot(
	ctx: Context,
	root: any,
	height: number
): (any, (string, number, number, number, number, any, number?) -> any)
	local env = ctx.env
	local plot = UI.frame(ctx, "Plot", root, {
		Size = env.UDim2.new(1, 0, 0, height),
		AutomaticSize = env.Enum.AutomaticSize.None,
		BackgroundTransparency = 0,
		BackgroundColor3 = ctx.theme.background,
		LayoutOrder = 10,
	})
	UI.round(ctx, "Plot", plot, 7)
	local function rect(key, x, y, width, heightScale, color, rotation)
		return UI.frame(ctx, key, plot, {
			AutomaticSize = env.Enum.AutomaticSize.None,
			Position = env.UDim2.fromScale(x, y),
			Size = env.UDim2.fromScale(width, heightScale),
			AnchorPoint = if rotation then env.Vector2.new(0.5, 0.5) else env.Vector2.new(),
			BackgroundTransparency = 0,
			BackgroundColor3 = color,
			Rotation = rotation or 0,
		})
	end
	return plot, rect
end

local function color(ctx: Context, index: number): any
	local palette = ctx.theme.charts
	return palette[(index - 1) % #palette + 1]
end

local function legend(ctx: Context, root: any, labels: { any })
	local env, theme = ctx.env, ctx.theme
	local row = UI.frame(ctx, "Legend", root, { LayoutOrder = 40 })
	UI.list(ctx, "Legend", row, true, 14, { Wraps = true })
	for index, label in labels do
		UI.text(ctx, "Legend_" .. index, row, "●  " .. UI.textValue(label), {
			LayoutOrder = index,
			TextColor3 = color(ctx, index),
			TextSize = 13,
			TextWrapped = false,
			AutomaticSize = env.Enum.AutomaticSize.X,
			Size = env.UDim2.fromOffset(0, 18),
		})
	end
end

local function cartesian(ctx: Context): any
	local props, theme, env = ctx.props, ctx.theme, ctx.env
	local root = panel(ctx)
	local height = math.clamp(tonumber(props.height) or 166, 75, 400)
	local plot, rect = drawPlot(ctx, root, height)
	if props.yLabel then
		UI.text(ctx, "YLabel", root, props.yLabel, { TextColor3 = theme.muted, TextSize = 13 })
	end
	local data, labels = props.series or props.datasets or {}, props.labels or {}
	local count, low, high = math.max(1, #labels), 0, 0
	local minX, maxX = 0, 1
	local series, names = {}, {}
	for _, spec in data do
		if not Model.isElement(spec) or #series >= 12 then
			continue
		end
		local p = spec.props
		local points = {}
		if p.points then
			for index, point in p.points do
				if index > 64 then
					break
				end
				if Model.isElement(point) then
					local x, y = point.props.x, point.props.y
					minX, maxX = math.min(minX, x), math.max(maxX, x)
					low, high = math.min(low, y), math.max(high, y)
					table.insert(points, { x, y })
				end
			end
		else
			count = math.max(count, #(p.values or {}))
			for index, value in p.values or {} do
				if index > 64 then
					break
				end
				local y = tonumber(value) or 0
				low, high = math.min(low, y), math.max(high, y)
				table.insert(points, { index, y })
			end
		end
		table.insert(series, points)
		table.insert(names, p.name or p.category or "Series")
	end
	count = math.min(count, 64)
	local span = if high == low then 1 else high - low
	local function scale(y: number): number
		return 0.9 - 0.8 * ((y - low) / span)
	end
	for tick = 0, 4 do
		rect("Grid_" .. tick, 0.05, 0.1 + tick / 5, 0.9, 0.004, theme.border)
	end
	local base = scale(0)
	local kind = ctx.type
	local horizontal = kind == "HorizontalBarChart"
	local bar = kind == "BarChart" or horizontal
	local scatter = kind == "ScatterChart"
	local radar = kind == "RadarChart"
	local pageWidth = if plot.AbsoluteSize.X > 0 then plot.AbsoluteSize.X else 600
	if not bar then
		ctx.listen("ResizePlot", plot:GetPropertyChangedSignal("AbsoluteSize"), ctx.invalidate)
	end
	local function segment(key: string, x: number, y: number, nx: number, ny: number, tint: any)
		local dx, dy = (nx - x) * pageWidth, (ny - y) * height
		local angle = math.deg(math.atan2(dy, dx))
		rect(
			key,
			(nx + x) / 2,
			(ny + y) / 2,
			math.sqrt(dx * dx + dy * dy) / pageWidth,
			2 / height,
			tint,
			angle
		)
	end
	for index, points in series do
		local tint = color(ctx, index)
		local px, py, firstX, firstY
		for pointIndex, point in points do
			local key = index .. "_" .. pointIndex
			local slot = 0.86 / count
			local x = 0.07 + (pointIndex - 0.5) * slot
			local y = scale(point[2])
			if scatter then
				x = 0.07 + 0.86 * (point[1] - minX) / (maxX - minX)
			end
			if radar then
				local angle = (pointIndex - 1) * math.pi * 2 / math.max(1, #points) - math.pi / 2
				local radius = math.clamp((point[2] - low) / span, 0, 1) * 0.38
				x, y = 0.5 + math.cos(angle) * radius * height / pageWidth, 0.5 + math.sin(angle) * radius
			end
			if bar then
				local width = slot * 0.8 / math.max(1, #series)
				local cross = x - slot * 0.4 + (index - 1) * width
				if horizontal then
					rect(
						"Bar_" .. key,
						1 - math.max(y, base),
						cross,
						math.max(0.002, math.abs(y - base)),
						width * 0.88,
						tint
					)
				else
					rect(
						"Bar_" .. key,
						cross,
						math.min(y, base),
						width * 0.88,
						math.max(0.002, math.abs(y - base)),
						tint
					)
				end
			else
				if kind == "AreaChart" then
					local area = rect(
						"Area_" .. key,
						x - slot * 0.51,
						math.min(y, base),
						slot * 1.02,
						math.abs(y - base),
						tint
					)
					area.BackgroundTransparency = 0.78
					area.ZIndex = 2
				end
				if px and py and not scatter then
					segment("Line_" .. key, px, py, x, y, tint)
				end
				local pointFrame = rect(
					"Point_" .. key,
					x - 2.5 / pageWidth,
					y - 2.5 / height,
					5 / pageWidth,
					5 / height,
					tint
				)
				pointFrame.ZIndex = 4
				UI.round(ctx, "Point_" .. key, pointFrame, 4)
				firstX, firstY = firstX or x, firstY or y
				px, py = x, y
			end
		end
		if radar and px and py and firstX and firstY then
			segment("Close_" .. index, px, py, firstX, firstY, tint)
		end
	end
	if #labels > 0 then
		local stride = math.max(1, math.ceil(#labels / 6))
		local selected = {}
		for index = 1, #labels, stride do
			table.insert(selected, UI.textValue(labels[index]))
		end
		UI.text(ctx, "Ticks", root, table.concat(selected, "   ·   "), {
			LayoutOrder = 20,
			TextSize = 12,
			TextColor3 = theme.muted,
			TextXAlignment = env.Enum.TextXAlignment.Center,
		})
	end
	if props.xLabel then
		UI.text(
			ctx,
			"XLabel",
			root,
			props.xLabel,
			{ LayoutOrder = 30, TextSize = 13, TextColor3 = theme.muted }
		)
	end
	legend(ctx, root, names)
	return root
end

local function proportion(ctx: Context): any
	local props, env = ctx.props, ctx.env
	local root = panel(ctx)
	local labels, values = props.labels or {}, props.values or {}
	local total, bounds = 0, {}
	for index, value in values do
		if index > 12 then
			break
		end
		total += math.max(0, tonumber(value) or 0)
		bounds[index] = total
	end
	local stacked = ctx.type == "SingleStackedBarChart"
	local _, rect = drawPlot(ctx, root, if stacked then 30 else 155)
	if total > 0 then
		if stacked then
			local previous = 0
			for index, limit in bounds do
				rect("Slice_" .. index, previous / total, 0, (limit - previous) / total, 1, color(ctx, index))
				previous = limit
			end
		else
			-- Coalesce adjacent cells into horizontal spans, including the donut hole.
			local resolution, radius = 28, 13.7
			local donut = ctx.type == "RadialChart" or props.variant == "donut"
			local circle = ctx.part("Disc", "Frame", {
				AnchorPoint = env.Vector2.new(0.5, 0.5),
				Position = env.UDim2.fromScale(0.5, 0.5),
				BackgroundTransparency = 1,
				Size = env.UDim2.fromOffset(142, 142),
			}, ctx.part("Plot", "Frame"))
			for row = 0, resolution - 1 do
				local first, current = 0, 0
				for col = 0, resolution do
					local x, y = col + 0.5 - resolution / 2, row + 0.5 - resolution / 2
					local d = x * x + y * y
					local band = 0
					if col < resolution and d <= radius * radius and (not donut or d >= 53) then
						local at = ((math.atan2(x, -y) / (math.pi * 2)) % 1) * total
						for index, limit in bounds do
							if at < limit then
								band = index
								break
							end
						end
					end
					if band ~= current then
						if current > 0 then
							UI.frame(ctx, "Slice_" .. row .. "_" .. first, circle, {
								AutomaticSize = env.Enum.AutomaticSize.None,
								BackgroundTransparency = 0,
								BackgroundColor3 = color(ctx, current),
								Position = env.UDim2.fromScale(first / resolution, row / resolution),
								Size = env.UDim2.fromScale((col - first) / resolution, 1 / resolution),
							})
						end
						first, current = col, band
					end
				end
			end
		end
	end
	local entries = {}
	for index, label in labels do
		if index > 12 then
			break
		end
		entries[index] = UI.textValue(label) .. " " .. UI.textValue(values[index], "0")
	end
	legend(ctx, root, entries)
	return root
end

local function row(ctx: Context, parent: any, key: string, index: number, columns: number): any
	local env = ctx.env
	local frame = UI.frame(ctx, key, parent, {
		LayoutOrder = index,
		BackgroundTransparency = 0,
		BackgroundColor3 = if index % 2 == 0 then ctx.theme.raised else ctx.theme.surface,
	})
	UI.list(ctx, key, frame, true, 8, { HorizontalFlex = env.Enum.UIFlexAlignment.Fill })
	UI.padding(ctx, key, frame, 8, 5)
	frame:SetAttribute("ColumnCount", columns)
	return frame
end

local function tableView(ctx: Context): any
	local root = panel(ctx)
	local columns = {}
	local length = 0
	for _, column in ctx.props.columns or {} do
		if Model.isElement(column) and #columns < 16 then
			table.insert(columns, column)
			length = math.max(length, (if Model.isArray(column.props.data) then #column.props.data else 0))
		end
	end
	for index = 0, math.min(length, 100) do
		local key = "Row_" .. index
		local holder = row(ctx, root, key, index, #columns)
		for col, descriptor in columns do
			local cellKey = key .. "_" .. col
			local cell = UI.frame(ctx, cellKey, holder, { LayoutOrder = col })
			UI.list(ctx, cellKey, cell, false, 4)
			ctx.part(cellKey .. "_flex", "UIFlexItem", { FlexMode = ctx.env.Enum.UIFlexMode.Fill }, cell)
			local value = if index == 0
				then descriptor.props.label or descriptor.props.header
				elseif Model.isArray(descriptor.props.data) then descriptor.props.data[index]
				else nil
			if Model.isElement(value) then
				ctx.mount("cell_" .. index .. "_" .. descriptor.id, value, cell)
			else
				UI.text(ctx, cellKey .. "_text", cell, value, {
					TextSize = 14,
					FontFace = ctx.env.Font.fromEnum(
						if index == 0 then ctx.theme.boldFont else ctx.theme.font
					),
					TextColor3 = if index == 0 then ctx.theme.muted else ctx.theme.text,
				})
			end
		end
	end
	return root
end

local function editableTable(ctx: Context): any
	local root = panel(ctx)
	local props, env = ctx.props, ctx.env
	local columns = props.columns or {}
	local value, save = ctx.bind(
		"rows",
		{ name = props.name or ctx.id, value = props.data or {}, componentType = "editabletable" }
	)
	local draft = ctx.localState.draft or value
	if not Model.isArray(draft) then
		draft = {}
	end
	for index = 0, math.min(#draft, 60) do
		local key = "Row_" .. index
		local holder = row(ctx, root, key, index, #columns)
		for col, column in columns do
			if col > 16 then
				break
			end
			local name = key .. "_" .. col
			local width = env.UDim2.new(1 / #columns, -8, 0, 32)
			if index == 0 then
				UI.text(
					ctx,
					name,
					holder,
					column.header or column.key,
					{ Size = width, LayoutOrder = col, TextColor3 = ctx.theme.muted }
				)
			else
				local record = draft[index]
				local function update(nextValue: any)
					local latest = table.clone(ctx.localState.draft or draft)
					local copied = table.clone(latest[index])
					copied.values = table.clone(copied.values)
					copied.values[col] = nextValue
					latest[index] = copied
					ctx.localState.draft = latest
					ctx.invalidate()
				end
				local current = record.values[col]
				if column.type == "select" then
					local options = column.options or {}
					local selected = 0
					for optionIndex, option in options do
						if option.value == current then
							selected = optionIndex
							break
						end
					end
					UI.button(
						ctx,
						name,
						holder,
						if selected > 0 then options[selected].label else "Choose",
						function()
							if #options > 0 then
								update(options[selected % #options + 1].value)
							end
						end,
						{ Size = width, LayoutOrder = col }
					)
				else
					Forms.textBox(ctx, name, holder, UI.textValue(current), function(text)
						update(if column.type == "number" then tonumber(text) or text else text)
					end, { size = width, order = col })
				end
			end
		end
	end
	UI.button(ctx, "SaveChanges", root, "Save changes", function()
		save(ctx.localState.draft or draft)
		ctx.localState.draft = nil
		ctx.invalidate()
	end, { LayoutOrder = 1000 })
	return root
end

mapping.Table = tableView
mapping.EditableTable = editableTable
mapping.Col = function(ctx)
	local root = panel(ctx)
	UI.text(ctx, "Header", root, ctx.props.label or ctx.props.header)
	for index, item in if Model.isArray(ctx.props.data) then ctx.props.data else {} do
		if index > 100 then
			break
		end
		if Model.isElement(item) then
			ctx.mount("data", item, root)
		else
			UI.text(ctx, "Row_" .. index, root, item, { LayoutOrder = index })
		end
	end
	return root
end
for _, name in { "BarChart", "LineChart", "AreaChart", "RadarChart", "HorizontalBarChart", "ScatterChart" } do
	mapping[name] = cartesian
end
for _, name in { "PieChart", "RadialChart", "SingleStackedBarChart" } do
	mapping[name] = proportion
end
for _, name in { "Series", "Slice", "Point", "ScatterSeries" } do
	mapping[name] = function(ctx)
		local p = ctx.props
		local value = p.category or p.name or (UI.textValue(p.x) .. ", " .. UI.textValue(p.y))
		if p.value then
			value ..= " · " .. UI.textValue(p.value)
		end
		return UI.text(ctx, "root", nil, value)
	end
end

return mapping
