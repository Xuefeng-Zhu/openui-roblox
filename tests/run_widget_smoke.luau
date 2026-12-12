--!strict

local OpenUI = require("../src")
local LibrarySpec = require("../src/lang/library_spec")
local Model = require("../src/lang/model")
local Json = require("../src/lang/json")
local Mock = require("./mock/roblox")
local Support = require("./support")

local library = LibrarySpec.default()
local component: (string, number) -> string
local function sample(schema: Model.Object, depth: number): string
	local ref = LibrarySpec.refName(schema)
	if ref == "ActionExpression" then
		return 'Action([@ToAssistant("Continue")])'
	end
	if ref and library.components[ref] then
		return component(ref, depth + 1)
	end
	if ref and library.definitions[ref] then
		return sample(library.definitions[ref], depth + 1)
	end
	local alternatives = LibrarySpec.alternatives(schema)
	if alternatives then
		return sample(alternatives[1], depth + 1)
	end
	if schema.enum then
		return Json.encode(schema.enum[1])
	end
	if schema.const then
		return Json.encode(schema.const)
	end
	local kind = if type(schema.type) == "table" then schema.type[1] else schema.type
	if kind == "string" then
		return '"Sample"'
	end
	if kind == "boolean" then
		return "true"
	end
	if kind == "number" or kind == "integer" then
		return "12"
	end
	if kind == "array" then
		if depth >= 4 or not schema.items then
			return "[]"
		end
		local item = sample(schema.items, depth + 1)
		return "[" .. table.concat(table.create(math.max(1, schema.minItems or 0), item), ", ") .. "]"
	end
	if kind == "object" then
		local properties = {}
		for _, key in schema.required or {} do
			table.insert(properties, Json.encode(key) .. ": " .. sample(schema.properties[key], depth + 1))
		end
		return "{" .. table.concat(properties, ", ") .. "}"
	end
	return '"Sample"'
end

component = function(name, depth)
	local signature = library.components[name]
	local arguments, limit = {}, 0
	for index, key in signature.keys do
		if signature.required[key] then
			limit = index
		end
	end
	for index = 1, limit do
		local key = signature.keys[index]
		table.insert(
			arguments,
			if signature.required[key]
				then (if name == "Col" and key == "data"
					then '["Sample"]'
					else sample(signature.properties[key], depth))
				else "null"
		)
	end
	return name .. "(" .. table.concat(arguments, ", ") .. ")"
end

return function(): Support.Counts
	local cases = {}
	table.insert(cases, {
		name = "Nullable tags and a following sibling",
		check = function()
			local env = Mock.new()
			local view = OpenUI.mount(env.Instance.new("Frame"), { env = env, library = library })
			local errors = {}
			view.errors:Connect(function(diagnostics)
				for _, diagnostic in diagnostics do
					table.insert(errors, diagnostic.message)
				end
			end)
			view:setResponse([[
root = Stack([tags, null, ok])
tags = TagBlock(["A", null, "B"])
ok = TextContent("OK")
]])
			assert(#errors == 0, table.concat(errors, "\n"))
			local labels = {}
			for _, child in view:instanceFor("tags"):GetDescendants() do
				if child:IsA("TextLabel") and child.Visible then
					table.insert(labels, child.Text)
				end
			end
			assert(table.concat(labels, ",") == "A,B")
			local sibling = view:instanceFor("ok")
			assert(sibling.Visible and sibling.Text == "OK")
			view:destroy()
		end,
	})
	for _, name in Model.keys(library.components) do
		table.insert(cases, {
			name = name,
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env, library = library })
				local errors = {}
				view.errors:Connect(function(diagnostics)
					for _, diagnostic in diagnostics do
						table.insert(errors, diagnostic.message)
					end
				end)
				local source = "root = Stack([widget])\nwidget = " .. component(name, 0)
				view:setResponse(source)
				assert(#errors == 0, source .. "\n" .. table.concat(errors, "\n"))
				local widget = assert(view:instanceFor("widget"), "Missing " .. source)
				assert(widget:GetAttribute("OpenUIComponent") == name)
				assert(widget:IsA("GuiObject") and widget:IsDescendantOf(view.root))
				assert(widget.Visible == (name ~= "Modal"))
				local automatic = env.Enum.AutomaticSize
				assert(
					widget.Size.X.Scale > 0
						or widget.Size.X.Offset > 0
						or widget.AutomaticSize == automatic.X
						or widget.AutomaticSize == automatic.XY
				)
				assert(
					widget.Size.Y.Scale > 0
						or widget.Size.Y.Offset > 0
						or widget.AutomaticSize == automatic.Y
						or widget.AutomaticSize == automatic.XY
				)
				if name == "Button" or name == "TextContent" or name == "Tag" then
					assert(widget.Text == "Sample" and widget.TextSize > 0 and widget.FontFace.Family ~= "")
				elseif name == "Input" then
					assert(widget:IsA("TextBox") and not widget.ClearTextOnFocus and widget.Selectable)
				elseif name == "Slider" then
					assert(widget:IsA("TextButton") and widget.Size.Y.Offset >= 32)
					assert(widget:FindFirstChild("Rail").Size.Y.Offset > 0)
					assert(widget:FindFirstChild("Thumb_1").Size.X.Offset >= 12)
				elseif name == "DatePicker" then
					assert(widget.PlaceholderText == "YYYY-MM-DD")
					local toggle = assert(widget.Parent:FindFirstChild("CalendarToggle"))
					assert(toggle.Visible and toggle.Size.Y.Offset >= 28 and toggle.Text == "Show calendar")
				elseif name == "AreaChart" or name == "HorizontalBarChart" or name == "ScatterChart" then
					local plot = assert(widget:FindFirstChild("Plot"))
					assert(plot.Visible and plot.Size.Y.Offset >= 75)
					assert(
						widget:FindFirstChild("YLabel").Text ~= ""
							and widget:FindFirstChild("XLabel").Text ~= ""
					)
				elseif name == "Stack" or name == "Card" then
					local layout = assert(widget:FindFirstChildOfClass("UIListLayout"))
					assert(layout.SortOrder == env.Enum.SortOrder.LayoutOrder)
				end
				view:destroy()
			end,
		})
	end
	for _, inputType in library.components.Input.properties.type.enum do
		table.insert(cases, {
			name = "Input type " .. inputType,
			check = function()
				local env, errors = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env, library = library })
				view.errors:Connect(function(diagnostics)
					table.insert(errors, diagnostics)
				end)
				view:setResponse(
					'root = Stack([field])\nfield = Input("test", "Hint", "'
						.. inputType
						.. '", null, $value)'
				)
				local field = assert(view:instanceFor("field"))
				local mask = field:FindFirstChild("InputMask")
				local samples =
					{ email = "a@b.co", number = "42", url = "https://example.com", password = "p🔒7" }
				local value = samples[inputType] or "Smoke test"
				if inputType == "password" then
					assert(
						mask
							and mask.Text == "Hint"
							and field.TextTransparency == 1
							and not field.ShowNativeInput
					)
				else
					assert(mask == nil and field.PlaceholderText == "Hint" and field.TextTransparency == 0)
				end
				field:CaptureFocus()
				field.Text = value
				if mask then
					assert(mask.Text == "•••")
				end
				field:ReleaseFocus()
				env.tick()
				assert(#errors == 0 and view:getState().state["$value"] == value)
				if mask then
					assert(mask.Text == "•••" and field.TextTransparency == 1)
					view:setState({ state = OpenUI.object({ ["$value"] = "" }), forms = {} })
					assert(mask.Text == "Hint")
				end
				view:destroy()
			end,
		})
	end
	return Support.run("Bundled native widgets", cases)
end
