--!strict

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local OpenUI = require("../src")
local Mock = require("../tests/mock/roblox")
local ChatHarness = require("../tests/mock/chat")

local env = Mock.new()
local width = 800
local output = process.args[1] or "out/preview"

local function escape(value: string): string
	return (value:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function pixels(dim: any, size: number): number
	return if dim then (dim.Scale or 0) * size + (dim.Offset or 0) else 0
end

local function rgb(color: any): string
	return string.format(
		"rgb(%d %d %d)",
		math.round(color.R * 255),
		math.round(color.G * 255),
		math.round(color.B * 255)
	)
end

local function flag(value: any, name: string): boolean
	return value ~= nil and value.Name == name
end

local function textNode(node: any): boolean
	return node:IsA("TextLabel") or node:IsA("TextBox") or node:IsA("TextButton")
end

local function textContent(node: any): string
	return if node.Text ~= "" then node.Text else node.PlaceholderText or ""
end

local function htmlText(node: any): string
	local value = textContent(node)
	if not node.RichText then
		return escape(value)
	end
	-- Only translate the RichText tags emitted by the bundled renderer.
	value = value:gsub('<font size="(%d+)">', '<span style="font-size:%1px">')
	value = value:gsub('<font face="monospace">', '<span style="font-family:monospace">')
	return (value:gsub("</font>", "</span>"))
end

type Box = { x: number, y: number, w: number, h: number, node: any, children: { Box } }
local function measure(
	node: any,
	available: number,
	height: number,
	forcedWidth: number?,
	forcedHeight: number?
): Box
	local w = math.max(0, forcedWidth or pixels(node.Size.X, available))
	local h = math.max(0, forcedHeight or pixels(node.Size.Y, height))
	local autoY = not forcedHeight and (flag(node.AutomaticSize, "Y") or flag(node.AutomaticSize, "XY"))
	local autoX = not forcedWidth and (flag(node.AutomaticSize, "X") or flag(node.AutomaticSize, "XY"))
	local pad = node:FindFirstChildOfClass("UIPadding")
	local left = if pad then pixels(pad.PaddingLeft, w) else 0
	local right = if pad then pixels(pad.PaddingRight, w) else 0
	local top = if pad then pixels(pad.PaddingTop, h) else 0
	local bottom = if pad then pixels(pad.PaddingBottom, h) else 0
	local layout = node:FindFirstChildOfClass("UIListLayout")
	local grid = node:FindFirstChildOfClass("UIGridLayout")
	local children, order = {}, {}
	for index, child in node:GetChildren() do
		if child:IsA("GuiObject") and child.Visible ~= false then
			table.insert(children, child)
			order[child] = index
		end
	end
	table.sort(children, function(a, b)
		return if a.LayoutOrder == b.LayoutOrder then order[a] < order[b] else a.LayoutOrder < b.LayoutOrder
	end)
	local inner = math.max(1, w - left - right)
	local boxes = {}
	if textNode(node) then
		local content = textContent(node):gsub("<[^>]+>", ""):gsub("&[a-z]+;", "x")
		local maxWidth = if autoX or not node.TextWrapped then 10000 else inner
		local bounds = env.TextService:GetTextSize(content, node.TextSize, nil, { X = maxWidth, Y = 10000 })
		if autoX then
			w = math.max(w, bounds.X + left + right + 4)
		end
		if autoY then
			h = math.max(h, bounds.Y + top + bottom)
		end
	end
	if layout or grid then
		local row = grid ~= nil or flag(layout.FillDirection, "Horizontal")
		local gap = if grid then pixels(grid.CellPadding.X, inner) else pixels(layout.Padding, inner)
		local gapY = if grid then pixels(grid.CellPadding.Y, height) else gap
		local columns = if grid then grid.FillDirectionMaxCells elseif row then math.max(1, #children) else 1
		local flex = row and (grid ~= nil or flag(layout.HorizontalFlex, "Fill"))
		local space = math.max(1, (inner - (columns - 1) * gap) / columns)
		local x, y, lineHeight = left, top, 0
		for index, child in children do
			local box = measure(
				child,
				inner,
				height,
				if flex then space else nil,
				if grid then pixels(grid.CellSize.Y, height) else nil
			)
			if
				row
				and x > left
				and (
					grid and (index - 1) % columns == 0
					or layout and layout.Wraps and x + box.w > left + inner
				)
			then
				x, y, lineHeight = left, y + lineHeight + gapY, 0
			end
			box.x, box.y = x, y
			table.insert(boxes, box)
			if row then
				x += box.w + gap
				lineHeight = math.max(lineHeight, box.h)
			else
				y += box.h + gapY
			end
		end
		local contentHeight = if row then y + lineHeight else y - (if #boxes > 0 then gapY else 0)
		if autoY then
			h = math.max(h, contentHeight + bottom)
		end
	else
		for _, child in children do
			local box = measure(child, inner, h)
			box.x = left + pixels(child.Position.X, inner) - child.AnchorPoint.X * box.w
			box.y = top + pixels(child.Position.Y, h) - child.AnchorPoint.Y * box.h
			table.insert(boxes, box)
			if autoY then
				h = math.max(h, box.y + box.h + bottom)
			end
		end
	end
	return { x = 0, y = 0, w = w, h = h, node = node, children = boxes }
end

local function emit(box: Box, fragments: { string })
	local node = box.node
	local css =
		{ string.format("left:%.2fpx;top:%.2fpx;width:%.2fpx;height:%.2fpx", box.x, box.y, box.w, box.h) }
	if node:IsA("ScrollingFrame") then
		table.insert(css, "overflow:hidden")
	end
	if node.BackgroundTransparency < 1 then
		table.insert(
			css,
			string.format(
				"background:color-mix(in srgb, %s %g%%, transparent)",
				rgb(node.BackgroundColor3),
				(1 - node.BackgroundTransparency) * 100
			)
		)
	end
	local corner = node:FindFirstChildOfClass("UICorner")
	if corner then
		table.insert(css, "border-radius:" .. pixels(corner.CornerRadius, math.min(box.w, box.h)) .. "px")
	end
	local stroke = node:FindFirstChildOfClass("UIStroke")
	if stroke then
		table.insert(css, "box-shadow:inset 0 0 0 1px " .. rgb(stroke.Color))
	end
	if node.Rotation ~= 0 then
		table.insert(css, "transform:rotate(" .. node.Rotation .. "deg)")
	end
	if node.ZIndex then
		table.insert(css, "z-index:" .. node.ZIndex)
	end
	local text = ""
	if textNode(node) then
		local pad = node:FindFirstChildOfClass("UIPadding")
		if pad then
			table.insert(
				css,
				string.format(
					"padding:%gpx %gpx",
					pixels(pad.PaddingTop, box.h),
					pixels(pad.PaddingLeft, box.w)
				)
			)
		end
		local tint = if node.Text == "" and node.PlaceholderColor3
			then node.PlaceholderColor3
			else node.TextColor3
		table.insert(css, "color:" .. rgb(tint))
		table.insert(css, "font-size:" .. node.TextSize .. "px")
		local family = if node.FontFace then node.FontFace.Family else ""
		if family:find("Bold", 1, true) then
			table.insert(css, "font-weight:700")
		end
		if family == "Code" then
			table.insert(css, "font-family:monospace")
		end
		table.insert(
			css,
			"align-content:" .. (if flag(node.TextYAlignment, "Top") then "start" else "center")
		)
		table.insert(
			css,
			"text-align:"
				.. (if node:IsA("TextButton") then "center" else string.lower(node.TextXAlignment.Name))
		)
		table.insert(css, "white-space:" .. (if node.TextWrapped then "pre-wrap" else "pre"))
		text = htmlText(node)
	end
	table.insert(
		fragments,
		'<div data-name="' .. escape(node.Name) .. '" style="' .. table.concat(css, ";") .. '">' .. text
	)
	for _, child in box.children do
		emit(child, fragments)
	end
	table.insert(fragments, "</div>")
end

local dashboard = [[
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
]]

local form = [[
root = Stack([CardHeader("Request station access", "Crew authorization  /  Orbital relay 07"), card], null, "l")
card = Card([Form("crew", Buttons([save]), [mail, pin, callsign])])
mail = FormControl("Crew email", Input("email", "crew@example.com", "email", {required: true, email: true}, "crew@relay"), "Use your assigned crew address.")
pin = FormControl("Access code", Input("code", "Six digits", "text", {required: true, pattern: "^\\d{6}$"}, "04"), "The code is listed on your shift badge.")
callsign = FormControl("Callsign", Input("callsign", "Your flight callsign", "text", {required: true}))
save = Button("Request access", Action([@ToAssistant("Request station access")]))
]]

local query = [[
root = Stack([header, panel], null, "l")
header = CardHeader("Cargo inventory", "Orbital relay 07  /  Storage manifest")
$zone = "primary"
stock = Query("inventory", { zone: $zone })
panel = Card([TextContent("Storage bays", "large-heavy"), TextContent(stock.summary ? stock.summary : "Loading inventory…"), TextContent("The last known manifest stays available during a refresh.", "small")])
]]

local function saveHTML(name: string, root: any, background: any, height: number)
	local box = measure(root, width, height, width, height)
	local html = {
		'<!doctype html><html lang="en"><meta charset="utf-8"><title>OpenUI Roblox</title>',
		"<style>*{box-sizing:border-box}body{margin:0;font:15px system-ui;color:white;background:" .. rgb(
			background
		) .. "}div{position:absolute;line-height:1.2;overflow:visible}</style><body>",
	}
	emit(box, html)
	table.insert(html, "</body></html>")
	fs.writeFile(output .. "/" .. name .. ".html", table.concat(html))
end

local function save(name: string, source: string, theme: string?, interaction: string?)
	local view = OpenUI.mount(env.Instance.new("Frame"), {
		env = env,
		theme = theme,
		tools = {
			provider = {
				inventory = function(args)
					if args.zone == "primary" then
						return { summary = "248 units in 3 storage bays" }
					end
					error("The inventory service timed out. Check the connection and try again.", 0)
				end,
			},
		},
	})
	view.errors:Connect(function(errors)
		for _, issue in errors do
			if issue.source ~= "query" then
				print(name .. ": " .. issue.message)
			end
		end
	end)
	view:setResponse(source)
	if name == "query-retry" then
		view:setState({ state = { ["$zone"] = "secondary" }, forms = {} })
	end
	if interaction then
		Mock.click(assert(view:instanceFor(interaction)))
		env.tick()
	end
	saveHTML(name, view.root, view.theme.background, 900)
	view:destroy()
end

fs.writeDir(output)
save("dashboard", dashboard)
save("validation", form, nil, "save")
save("query-retry", query)
save("light-theme", dashboard, "light")

local recorded = serde.decode("json", fs.readFile("examples/replays/dashboard.json"))
local host = ChatHarness.new({
	mode = "offline",
	interval = 0.02,
	replay = function()
		return recorded.chunks
	end,
})
local chat = host:client(nil, { title = "Orbital Station Assistant" })
assert(chat:send(recorded.prompt))
for _ = 1, #recorded.chunks + 1 do
	host:tick(0.03)
end
assert(chat.active == nil and chat.views[1].view:instanceFor("root"), "Recorded dashboard did not mount")
saveHTML("chat-dashboard", chat.root, chat.theme.background, 740)
chat:destroy()
host.server:destroy()
