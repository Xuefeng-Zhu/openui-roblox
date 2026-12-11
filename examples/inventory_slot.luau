--!strict

local OpenUIPackage = require("../src")

-- Register this factory before mounting. It can be used with a Stack or a schema
-- slot that accepts InventorySlot.
return function(OpenUI: any)
	return OpenUI.register("InventorySlot", {
		type = "object",
		description = "An inventory slot with a selectable quantity",
		properties = OpenUI.object({
			item = { type = "string" },
			quantity = { type = "number", ["x-openui-binding"] = true },
			details = { ["$ref"] = "#/$defs/TextContent" },
			action = { ["$ref"] = "#/$defs/ActionExpression" },
		}, { "item", "quantity", "details", "action" }),
		required = { "item" },
	}, function(ctx: OpenUIPackage.ComponentContext)
		local env, theme, props = ctx.env, ctx.theme, ctx.props
		local count, write = ctx.bind("quantity", { name = ctx.id, value = props.quantity })
		local root = ctx.part("root", "Frame", {
			Size = env.UDim2.new(1, 0, 0, 0),
			AutomaticSize = env.Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
		})
		ctx.part("Layout", "UIListLayout", { SortOrder = env.Enum.SortOrder.LayoutOrder }, root)
		local button = ctx.part("Choose", "TextButton", {
			Size = env.UDim2.new(1, 0, 0, 36),
			BackgroundColor3 = theme.accent,
			TextColor3 = theme.onAccent,
			TextSize = theme.textSize,
			Selectable = true,
			Text = props.item .. " ×" .. tostring(tonumber(count) or 0),
		}, root)
		ctx.listen("Choose", button.Activated, function()
			write((tonumber(count) or 0) + 1)
			ctx.dispatch(props.action, props.item, false)
		end)
		ctx.focus(button)
		ctx.expose(button)
		ctx.mount("details", props.details, root)
		return root
	end)
end
