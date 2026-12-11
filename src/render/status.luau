--!strict

local Model = require("../lang/model")
local Runtime = require("../lang/runtime")
local Tree = require("./tree")
local UI = require("./widgets")

local Status = {}
type Context = Tree.Context

function Status.collect(runtime: Runtime.Runtime): Model.Element?
	if not runtime.finished then
		return nil
	end
	local children = {}
	for _, statement in runtime.program.statements do
		local name, kind = statement.id, statement.kind
		if kind ~= "query" and kind ~= "mutation" then
			continue
		end
		local state = runtime:toolStatus(name)
		if not state then
			continue
		end
		local errors = state.__openui_errors
		local problem = if errors and errors[1]
			then errors[1].message
			elseif state.status == "error" then state.error
			else nil
		local loading = state.__openui_loading or state.status == "loading"
		local refetching = state.__openui_refetching
		if problem or loading or refetching then
			table.insert(
				children,
				Model.element("_ToolStatus", {
					name = name,
					kind = kind,
					problem = problem,
					loading = loading,
				}, "ToolStatus:" .. name, true)
			)
		end
	end
	return if #children > 0
		then Model.element("_ToolStatuses", { children = children }, "ToolStatuses", true)
		else nil
end

function Status.list(ctx: Context): any
	local root = UI.frame(ctx, "root")
	UI.list(ctx, "root", root)
	ctx.mount("statuses", ctx.props.children, root)
	return root
end

function Status.item(ctx: Context, retry: (string) -> ()): any
	local p, theme, env = ctx.props, ctx.theme, ctx.env
	local card = UI.panel(ctx, "root")
	UI.list(ctx, "root", card, false, 9)
	local label = if p.problem
		then (if p.kind == "query" then "Couldn’t load " else "Couldn’t run ") .. p.name
		elseif p.loading then (if p.kind == "query" then "Loading " else "Running ") .. p.name .. "…"
		else "Refreshing " .. p.name .. "…"
	UI.text(ctx, "Status", card, label, {
		TextSize = 16,
		FontFace = env.Font.fromEnum(theme.boldFont),
		TextColor3 = if p.problem then theme.danger else theme.text,
	})
	if p.problem then
		UI.text(
			ctx,
			"ErrorMessage",
			card,
			p.problem,
			{ LayoutOrder = 5, TextColor3 = theme.muted, TextSize = 14 }
		)
		if p.kind == "query" then
			UI.button(ctx, "Retry", card, "Retry", function()
				retry(p.name)
			end, {
				Size = env.UDim2.fromOffset(104, 34),
				LayoutOrder = 10,
			}, not ctx.actionsEnabled)
		end
	elseif p.loading then
		for index = 1, 2 do
			local bar = UI.frame(ctx, "Skeleton_" .. index, card, {
				LayoutOrder = index,
				Size = env.UDim2.new(if index == 1 then 0.82 else 0.56, 0, 0, 10),
				BackgroundColor3 = theme.raised,
				BackgroundTransparency = 0,
				AutomaticSize = env.Enum.AutomaticSize.None,
			})
			UI.round(ctx, "Skeleton_" .. index, bar, 5)
			ctx.part(
				"Shading_" .. index,
				"UIGradient",
				{ Color = env.ColorSequence.new(theme.raised, theme.border) },
				bar
			)
		end
	end
	return card
end

return Status
