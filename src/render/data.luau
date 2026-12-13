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

type Point = { number }
local sampleLimit = 64

local function sampleExtremes(points: { Point }): { Point }
	if #points <= sampleLimit then
		return points
	end
	-- Keep the endpoints and both extremes in each consecutive bucket.
	local samples = { points[1] }
	local buckets = (sampleLimit - 2) // 2
	for bucket = 0, buckets - 1 do
		local first = 2 + bucket * (#points - 2) // buckets
		local last = 1 + (bucket + 1) * (#points - 2) // buckets
		local low, high = first, first
		for index = first + 1, last do
			if points[index][2] < points[low][2] then
				low = index
			elseif points[index][2] > points[high][2] then
				high = index
			end
		end
		table.insert(samples, points[math.min(low, high)])
		if low ~= high then
			table.insert(samples, points[math.max(low, high)])
		end
	end
	table.insert(samples, points[#points])
	return samples
end

local function binBars(points: { Point }, count: number): { Point }
	if count <= sampleLimit then
		return points
	end
	local samples = {}
	for bucket = 1, sampleLimit do
		local first = 1 + (bucket - 1) * count // sampleLimit
		local last = math.min(#points, bucket * count // sampleLimit)
		if first > last then
			break
		end
		local sum = 0
		for index = first, last do
			sum += points[index][2] / (last - first + 1)
		end
		table.insert(samples, { bucket, sum })
	end
	return samples
end

-- Each binned bar stores its end and baseline in data coordinates.
local function stackBars(series: { { Point } }, count: number): (number, number)
	local positive, negative = {}, {}
	local low, high = 0, 0
	for index, original in series do
		local points = binBars(original, count)
		series[index] = points
		for _, point in points do
			local category, value = point[1], point[2]
			local totals = if value < 0 then negative else positive
			local start = totals[category] or 0
			local finish = start + value
			totals[category] = finish
			point[2], point[3] = finish, start
			low, high = math.min(low, finish), math.max(high, finish)
		end
	end
	return low, high
end

local function cartesian(ctx: Context): any
	local props, theme, env = ctx.props, ctx.theme, ctx.env
	local root = panel(ctx)
	local kind = ctx.type
	local horizontal = kind == "HorizontalBarChart"
	local bar = kind == "BarChart" or horizontal
	local stacked = bar and props.variant == "stacked"
	local scatter = kind == "ScatterChart"
	local radar = kind == "RadarChart"
	local height = math.clamp(tonumber(props.height) or 166, 75, 400)
	UI.text(
		ctx,
		"YLabel",
		root,
		props.yLabel or (if horizontal then "Category" elseif scatter then "Y" else "Value"),
		{
			LayoutOrder = -1,
			TextColor3 = theme.muted,
			TextSize = 13,
		}
	)
	local plot, rect = drawPlot(ctx, root, height)
	local data, labels = props.series or props.datasets or {}, props.labels or {}
	local count, low, high = math.max(1, #labels), 0, 0
	local minX, maxX = math.huge, -math.huge
	local series: { { Point } } = {}
	local names = {}
	for _, spec in data do
		if not Model.isElement(spec) or #series >= 12 then
			continue
		end
		local p = spec.props
		local points: { Point } = {}
		if p.points then
			for _, point in p.points do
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
				local y = tonumber(value) or 0
				low, high = math.min(low, y), math.max(high, y)
				table.insert(points, { index, y })
			end
		end
		if scatter and #points > sampleLimit then
			table.sort(points, function(a, b)
				return a[1] < b[1]
			end)
		end
		table.insert(series, points)
		table.insert(names, p.name or p.category or "Series")
	end
	if stacked then
		low, high = stackBars(series, count)
	end
	if minX > maxX then
		minX, maxX = 0, 1
	elseif minX == maxX then
		minX, maxX = minX - 1, maxX + 1
	end
	if high == low then
		high = low + 1
	end
	local span = high - low
	local xStart, xEnd, yStart, yEnd = 0.18, 0.96, 0.08, 0.92
	local plotWidth, plotHeight = xEnd - xStart, yEnd - yStart
	local function scale(y: number): number
		return yEnd - plotHeight * ((y - low) / span)
	end
	local function tickLabel(
		key: string,
		parent: any,
		value: string,
		position: any,
		width: number,
		right: boolean
	)
		UI.text(ctx, key, parent, value, {
			AnchorPoint = env.Vector2.new(if right then 1 else 0.5, 0.5),
			Position = position,
			Size = env.UDim2.new(width, 0, 0, 16),
			TextColor3 = theme.muted,
			TextSize = 12,
			TextWrapped = false,
			TextTruncate = env.Enum.TextTruncate.AtEnd,
			TextXAlignment = if right then env.Enum.TextXAlignment.Right else env.Enum.TextXAlignment.Center,
			AutomaticSize = env.Enum.AutomaticSize.None,
		})
	end
	local xTicks = UI.frame(ctx, "XTicks", root, {
		LayoutOrder = 20,
		Size = env.UDim2.new(1, 0, 0, 16),
		AutomaticSize = env.Enum.AutomaticSize.None,
	})
	local function tickX(key: string, label: string, x: number)
		tickLabel(key, xTicks, label, env.UDim2.fromScale(math.clamp(x, 0.075, 0.925), 0.5), 0.15, false)
	end
	rect("XAxis", xStart, yEnd, plotWidth, 0.006, theme.border)
	rect("YAxis", xStart, yStart, 0.003, plotHeight, theme.border)
	local steps = if height < 110 then 2 else 4
	for tick = 0, steps do
		local fraction = tick / steps
		local value = string.format("%.4g", low + span * fraction)
		if horizontal then
			local x = xStart + plotWidth * fraction
			rect("Grid_" .. tick, x, yStart, 0.003, plotHeight, theme.border)
			tickX("XTick_" .. tick, value, x)
		else
			local y = yEnd - plotHeight * fraction
			rect("Grid_" .. tick, xStart, y, plotWidth, 0.004, theme.border)
			tickLabel("YTick_" .. tick, plot, value, env.UDim2.new(xStart, -5, y, 0), xStart - 0.01, true)
		end
	end
	if scatter then
		for tick = 0, 4 do
			local fraction = tick / 4
			tickX(
				"XTick_" .. tick,
				string.format("%.4g", minX + (maxX - minX) * fraction),
				xStart + plotWidth * fraction
			)
		end
	else
		local tickCount = math.min(count, if height < 110 and horizontal then 3 else 5)
		for tick = 1, tickCount do
			local index = if tickCount == 1
				then 1
				else 1 + math.round((tick - 1) * (count - 1) / (tickCount - 1))
			local fraction = (index - 0.5) / count
			local label = UI.textValue(labels[index], tostring(index))
			if horizontal then
				tickLabel(
					"YTick_" .. tick,
					plot,
					label,
					env.UDim2.new(xStart, -5, yStart + fraction * plotHeight, 0),
					xStart - 0.01,
					true
				)
			else
				tickX("XTick_" .. tick, label, xStart + plotWidth * fraction)
			end
		end
	end
	local base = scale(0)
	local pageWidth = if plot.AbsoluteSize.X > 0 then plot.AbsoluteSize.X else 600
	if not bar then
		ctx.listen("ResizePlot", plot:GetPropertyChangedSignal("AbsoluteSize"), ctx.invalidate)
	end
	local function segment(key: string, x: number, y: number, nx: number, ny: number, tint: any)
		local dx, dy = (nx - x) * pageWidth, (ny - y) * height
		rect(
			key,
			(nx + x) / 2,
			(ny + y) / 2,
			math.sqrt(dx * dx + dy * dy) / pageWidth,
			2 / height,
			tint,
			math.deg(math.atan2(dy, dx))
		)
	end
	local function categoryX(index: number): number
		return xStart + plotWidth * (index - 0.5) / count
	end
	for index, original in series do
		local tint = color(ctx, index)
		local points = if stacked
			then original
			elseif bar then binBars(original, count)
			else sampleExtremes(original)
		local px, py, firstX, firstY
		for pointIndex, point in points do
			local key = index .. "_" .. pointIndex
			local x, y = categoryX(point[1]), scale(point[2])
			if scatter then
				x = xStart + plotWidth * (point[1] - minX) / (maxX - minX)
			elseif radar then
				local angle = (point[1] - 1) * math.pi * 2 / count - math.pi / 2
				local radius = math.clamp((point[2] - low) / span, 0, 1) * 0.38
				x, y =
					0.57 + math.cos(angle) * radius * math.min(height / pageWidth, 1),
					0.5 + math.sin(angle) * radius
			end
			if bar then
				local slot = (if horizontal then plotHeight else plotWidth) / math.min(count, sampleLimit)
				local baseline = if stacked then scale(point[3]) else base
				local width = slot * 0.8 / (if stacked then 1 else math.max(1, #series))
				local cross = (if horizontal then yStart else xStart)
					+ (point[1] - 0.9) * slot
					+ (if stacked then 0 else (index - 1) * width)
				local length = math.max(if stacked then 0 else 0.002, math.abs(y - baseline))
				if horizontal then
					local from = xStart + (yEnd - math.max(y, baseline)) / plotHeight * plotWidth
					rect("Bar_" .. key, from, cross, length / plotHeight * plotWidth, width * 0.88, tint)
				else
					rect("Bar_" .. key, cross, math.min(y, baseline), width * 0.88, length, tint)
				end
			else
				if kind == "AreaChart" then
					local nextPoint = points[pointIndex + 1]
					local left = if px then (px + x) / 2 else xStart
					local right = if nextPoint
						then (x + categoryX(nextPoint[1])) / 2
						else xStart + plotWidth * #original / count
					local area =
						rect("Area_" .. key, left, math.min(y, base), right - left, math.abs(y - base), tint)
					area.BackgroundTransparency = 0.78
					area.ZIndex = 2
				end
				if px and py and not scatter then
					segment("Line_" .. key, px, py, x, y, tint)
				end
				local marker = rect(
					"Point_" .. key,
					x - 2.5 / pageWidth,
					y - 2.5 / height,
					5 / pageWidth,
					5 / height,
					tint
				)
				marker.ZIndex = 4
				UI.round(ctx, "Point_" .. key, marker, 4)
				firstX, firstY = firstX or x, firstY or y
				px, py = x, y
			end
		end
		if radar and px and py and firstX and firstY then
			segment("Close_" .. index, px, py, firstX, firstY, tint)
		end
	end
	UI.text(
		ctx,
		"XLabel",
		root,
		props.xLabel or (if horizontal then "Value" elseif scatter then "X" else "Category"),
		{
			LayoutOrder = 30,
			TextSize = 13,
			TextColor3 = theme.muted,
			TextXAlignment = env.Enum.TextXAlignment.Center,
		}
	)
	legend(ctx, root, names)
	return root
end

local function proportion(ctx: Context): any
	local props, env = ctx.props, ctx.env
	local root = panel(ctx)
	local labels, values = props.labels or {}, props.values or {}
	local total, bounds, entries = 0, {}, {}
	local other = 0
	for index, value in values do
		local amount = math.max(0, tonumber(value) or 0)
		total += amount
		if index < 12 or #values <= 12 then
			bounds[index] = total
			entries[index] = UI.textValue(labels[index], tostring(index))
				.. " "
				.. string.format("%.4g", amount)
		else
			other += amount
		end
	end
	if #values > 12 then
		bounds[12] = total
		entries[12] = "Other " .. string.format("%.4g", other)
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
	local length, columnCount = 0, 0
	local columnLimit, pageSize = 16, 100
	for _, column in ctx.props.columns or {} do
		if Model.isElement(column) then
			columnCount += 1
			if columnCount <= columnLimit then
				table.insert(columns, column)
				length =
					math.max(length, (if Model.isArray(column.props.data) then #column.props.data else 0))
			end
		end
	end
	if columnCount > columnLimit then
		UI.text(
			ctx,
			"ColumnNotice",
			root,
			string.format("Showing %d of %d columns", columnLimit, columnCount),
			{
				LayoutOrder = -20,
				TextColor3 = ctx.theme.muted,
			}
		)
	end
	local pages = math.max(1, math.ceil(length / pageSize))
	local page = math.clamp(ctx.localState.page or 1, 1, pages)
	ctx.localState.page = page
	if pages > 1 then
		local env = ctx.env
		local navigation = UI.frame(ctx, "Pagination", root, { LayoutOrder = -10 })
		UI.list(ctx, "Pagination", navigation, true, 8)
		local size = env.UDim2.new(1 / 3, -6, 0, 32)
		local function move(delta: number)
			ctx.localState.page = math.clamp(page + delta, 1, pages)
			ctx.invalidate()
		end
		UI.button(ctx, "PreviousPage", navigation, "Previous", function()
			move(-1)
		end, { LayoutOrder = 1, Size = size }, page == 1)
		UI.text(ctx, "PageNumber", navigation, string.format("Page %d of %d", page, pages), {
			LayoutOrder = 2,
			Size = size,
			AutomaticSize = env.Enum.AutomaticSize.None,
			TextXAlignment = env.Enum.TextXAlignment.Center,
		})
		UI.button(ctx, "NextPage", navigation, "Next", function()
			move(1)
		end, { LayoutOrder = 3, Size = size }, page == pages)
	end
	local offset = (page - 1) * pageSize
	for rowIndex = 0, math.min(length - offset, pageSize) do
		local index = if rowIndex == 0 then 0 else offset + rowIndex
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
