--!strict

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
	}, function(ctx: any)
		local env, theme, props = ctx.env, ctx.theme, ctx.props
		local count = props.quantity
		local write: ((any) -> ())? = nil
		if type(count) == "table" and type(count.name) == "string" then
			count, write = ctx.bind("quantity", { name = ctx.id, value = count })
		end
		local hasAction = props.action ~= nil and props.action ~= OpenUI.null
		local enabled = ctx.actionsEnabled and (write ~= nil or hasAction)
		local root = ctx.part("root", "Frame", {
			Size = env.UDim2.new(1, 0, 0, 0),
			AutomaticSize = env.Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
		})
		ctx.part("Layout", "UIListLayout", { SortOrder = env.Enum.SortOrder.LayoutOrder }, root)
		local button = ctx.part("Choose", "TextButton", {
			Size = env.UDim2.new(1, 0, 0, 36),
			BackgroundColor3 = if write or hasAction then theme.accent else theme.raised,
			TextColor3 = if write or hasAction then theme.onAccent else theme.text,
			TextSize = theme.textSize,
			Active = enabled,
			Interactable = enabled,
			AutoButtonColor = enabled,
			Selectable = enabled,
			Text = props.item .. " ×" .. tostring(tonumber(count) or 0),
		}, root)
		if enabled then
			ctx.listen("Choose", button.Activated, function()
				if write then
					write((tonumber(count) or 0) + 1)
				end
				if hasAction then
					ctx.dispatch(props.action, props.item, false)
				end
			end)
			ctx.focus(button)
		end
		ctx.expose(button)
		ctx.mount("details", props.details, root)
		return root
	end)
end
