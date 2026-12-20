--!strict

local Model = require("./model")
local LibrarySpec = require("./library_spec")
local Schema = require("./schema")
local Values = require("./values")
local Errors = require("./errors")

type Value = Model.Value
type Object = Model.Object
type Node = Model.Node
type ActionStep = Model.ActionStep
type Context = { id: string, component: string?, path: string, locals: Object, active: { [string]: boolean } }

export type Functions = { [string]: (Object) -> Value }
export type Options = {
	library: LibrarySpec.Library,
	statements: { [string]: Model.Statement },
	state: Object,
	tools: Object?,
	functions: Functions?,
	final: boolean,
	defaultsOnly: boolean?,
}

local Evaluator = {}

local function context(id: string): Context
	return { id = id, path = "", locals = {}, active = {} }
end

local function at(ctx: Context, key: string | number): Context
	local nested = table.clone(ctx)
	nested.path = Errors.path(ctx.path, key)
	return nested
end

function Evaluator.new(options: Options)
	local library, statements = options.library, options.statements
	local state, tools, functions = options.state, options.tools or {}, options.functions or {}
	local final, defaultsOnly = options.final, options.defaultsOnly
	local diagnostics: { Model.Diagnostic } = {}
	local steps = 0
	local limitReported = false

	local function report(ctx: Context, node: Node, message: string, path: string?)
		if final and not defaultsOnly then
			local problem = Errors.new("runtime", "runtime-error", message, ctx.id, node.pos)
			problem.component = ctx.component
			problem.path = if path and path ~= "" then path elseif ctx.path ~= "" then ctx.path else nil
			table.insert(diagnostics, problem)
		end
	end

	local evaluate: (Node, Context, number) -> Value
	local function reference(name: string, ctx: Context, depth: number): Value
		local localValue = ctx.locals[name]
		if localValue ~= nil then
			return localValue
		elseif name:sub(1, 1) == "$" then
			return Values.normalize(state[name])
		end
		local target = statements[name]
		if not target or ctx.active[name] then
			return Model.omit
		end
		if target.kind == "mutation" then
			return if defaultsOnly
				then Model.null
				else tools[name] or Model.object({
					status = "idle",
					data = Model.null,
					error = Model.null,
				})
		end

		local localContext = table.clone(ctx)
		localContext.id = name
		localContext.locals = {}
		local node = target.expression
		ctx.active[name] = true
		local result: Value
		if target.kind == "query" then
			if defaultsOnly then
				result = Model.null
			elseif tools[name] ~= nil then
				result = tools[name]
			elseif node.kind == "call" and node.args[3] then
				result = evaluate(node.args[3], localContext, depth + 1)
			else
				result = Model.null
			end
		else
			result = evaluate(node, localContext, depth + 1)
		end
		ctx.active[name] = nil
		return result
	end

	local function parameter(
		value: Value,
		rule: Object,
		ctx: Context,
		node: Node,
		keepNull: boolean
	): Schema.Checked
		if value == Model.omit or Model.isNull(value) then
			return { value = if rule.default ~= nil then rule.default else Model.omit, bad = false }
		end
		return Schema.recover(value, rule, library, final, keepNull, ctx.path, function(path)
			report(ctx, node, "Value does not match its declared schema", path)
		end)
	end

	local function actionCall(node: Node & { kind: "call" }, ctx: Context, depth: number): Value
		local name, args = node.name, node.args
		if not args[1] then
			return Model.null
		end
		local step: ActionStep = { name = name, args = {} }
		if name == "Set" or name == "Reset" or name == "Run" then
			local count = if name == "Reset" then #args else 1
			for index = 1, count do
				local target = args[index]
				if target.kind ~= "ref" or name ~= "Run" and target.name:sub(1, 1) ~= "$" then
					return Model.null
				end
				step.args[index] = target.name
			end
			if name == "Set" then
				if not args[2] then
					return Model.null
				end
				step.deferred = { expression = args[2], locals = ctx.locals, statementId = ctx.id }
			elseif name == "Run" then
				local target = statements[step.args[1]]
				if not target or target.kind ~= "query" and target.kind ~= "mutation" then
					return Model.null
				end
			end
		else
			step.source = { expression = node, locals = ctx.locals, statementId = ctx.id }
			step.args[1] = Values.string(evaluate(args[1], ctx, depth))
			if name == "ToAssistant" and args[2] then
				local value = Values.normalize(evaluate(args[2], ctx, depth))
				if not Model.isNull(value) then
					step.args[2] = value
				end
			end
		end
		return Model.action({ step })
	end

	local function call(node: Node & { kind: "call" }, ctx: Context, depth: number): Value
		local name, args = node.name, node.args
		if name == "Each" and node.prefixed then
			if #args < 3 then
				return {}
			end
			local items = evaluate(args[1], ctx, depth)
			local variable = evaluate(args[2], ctx, depth)
			local result = {}
			if Model.isArray(items) and type(variable) == "string" then
				for _, item in items do
					local nested = table.clone(ctx)
					nested.locals = table.clone(ctx.locals)
					nested.locals[variable] = item
					local value = evaluate(args[3], nested, depth)
					if value ~= Model.omit then
						table.insert(result, value)
					end
				end
			end
			return result
		elseif node.prefixed and LibrarySpec.builtins[name] then
			local inputs = table.create(#args)
			for index, argument in args do
				inputs[index] = Values.normalize(evaluate(argument, ctx, depth))
			end
			return Values.builtin(name, inputs, library.compareStrings)
		elseif defaultsOnly then
			return Model.null
		elseif name == "Action" then
			local values = if args[1] then evaluate(args[1], ctx, depth) else Model.null
			local plan: { ActionStep } = {}
			if Model.isArray(values) then
				for _, value in values do
					if Model.isAction(value) then
						for _, action in value.steps do
							table.insert(plan, action)
						end
					end
				end
			end
			return Model.action(plan)
		elseif LibrarySpec.actions[name] then
			return actionCall(node, ctx, depth)
		end
		local isAction = library.actions[name] ~= nil
		local sig = library.actions[name] or library.functions[name]
		if not sig then
			return Model.null
		end
		local params = Model.object()
		local positional = {}
		local localContext = table.clone(ctx)
		localContext.component = name
		for index, key in sig.keys do
			local source = args[index]
			local argContext = at(localContext, key)
			local value = evaluate(source, argContext, depth)
			local checked = parameter(value, sig.properties[key], argContext, source, false)
			if
				(checked.bad and (isAction or not final))
				or (checked.value == Model.omit and sig.required[key])
			then
				return if isAction then Model.action({}) else Model.null
			end
			if checked.value ~= Model.omit then
				params[key] = checked.value
			end
			positional[index] = Values.normalize(checked.value)
		end
		if isAction then
			return Model.action({
				{
					name = name,
					args = positional,
					params = params,
					source = { expression = node, locals = ctx.locals, statementId = ctx.id },
				},
			})
		end
		local implementation = functions[name]
		if not implementation then
			report(localContext, node, "No implementation registered for @" .. name)
			return Model.null
		end
		local success, result = pcall(implementation, params)
		if not success then
			report(localContext, node, tostring(result))
			return Model.null
		end
		result = Values.normalize(result)
		if sig.returns and Schema.recover(result, sig.returns, library, final, false, "").bad then
			report(localContext, node, "@" .. name .. " returned a value outside its declared schema")
			return Model.null
		end
		return result
	end

	local function component(node: Node & { kind: "component" }, ctx: Context, depth: number): Value
		local sig = library.components[node.name]
		local localContext = table.clone(ctx)
		localContext.component, localContext.path = node.name, ""
		local props = Model.object()
		for _, key in sig.keys do
			local source = node.props[key]
			local rule = sig.properties[key]
			local child = at(localContext, key)
			if
				source
				and sig.bindable[key]
				and (source.kind == "assign" or source.kind == "ref" and source.name:sub(1, 1) == "$")
			then
				props[key] = Model.binding(source.name)
				continue
			end
			local errorsBefore = #diagnostics
			local value = if source then evaluate(source, child, depth) else Model.omit
			local checked = parameter(value, rule, child, source or node, true)
			if
				source
				and (checked.value == Model.omit or checked.bad)
				and LibrarySpec.slot(library, rule) == "action"
			then
				props[key] = Model.action({})
			elseif checked.value ~= Model.omit then
				props[key] = checked.value
			elseif sig.required[key] then
				if source and #diagnostics == errorsBefore then
					report(child, source, "Required prop " .. key .. " evaluated to null")
				end
				return Model.omit
			end
		end
		local element = Model.element(node.name, props, node.id, node.named)
		element.pendingInput = node.pendingInput
		element.pendingSlots = node.pendingSlots
		return element
	end

	evaluate = function(node: Node, ctx: Context, depth: number): Value
		steps += 1
		if depth >= 256 or steps > 300000 then
			if not limitReported then
				report(ctx, node, "Expression exceeds the evaluation limit")
				limitReported = true
			end
			return Model.omit
		end
		local nextDepth = depth + 1
		if node.kind == "literal" then
			return node.value
		elseif node.kind == "ref" then
			return reference(node.name, ctx, depth)
		elseif node.kind == "array" then
			local result = {}
			for index, item in node.items do
				local value = evaluate(item, at(ctx, index - 1), nextDepth)
				if value ~= Model.omit then
					table.insert(result, value)
				end
			end
			return result
		elseif node.kind == "object" then
			local result = Model.object()
			for _, entry in node.entries do
				result[entry.key] = Values.normalize(evaluate(entry.value, at(ctx, entry.key), nextDepth))
			end
			return result
		elseif node.kind == "member" or node.kind == "index" then
			return Values.access(
				evaluate(node.value, ctx, nextDepth),
				evaluate(node.key, ctx, nextDepth),
				node.kind == "member"
			)
		elseif node.kind == "ternary" then
			local branch = if Values.truthy(evaluate(node.test, ctx, nextDepth)) then node.yes else node.no
			return evaluate(branch, ctx, nextDepth)
		elseif node.kind == "binary" then
			local left = evaluate(node.left, ctx, nextDepth)
			if node.op == "&&" then
				return if Values.truthy(left) then evaluate(node.right, ctx, nextDepth) else left
			elseif node.op == "||" then
				return if Values.truthy(left) then left else evaluate(node.right, ctx, nextDepth)
			end
			return Values.binary(node.op, left, evaluate(node.right, ctx, nextDepth))
		elseif node.kind == "unary" then
			local value = evaluate(node.value, ctx, nextDepth)
			return if node.op == "!" then not Values.truthy(value) else -Values.number(value)
		elseif node.kind == "assign" then
			return evaluate(node.value, ctx, nextDepth)
		elseif node.kind == "component" then
			return component(node, ctx, nextDepth)
		elseif node.kind == "call" then
			return call(node, ctx, nextDepth)
		end
		return Model.omit
	end

	return {
		errors = diagnostics,
		statement = function(name: string): Value
			return reference(name, context(name), 0)
		end,
		expression = function(node: Node, id: string): Value
			return evaluate(node, context(id), 0)
		end,
		deferred = function(value: Model.Deferred): Value
			local ctx = context(value.statementId)
			ctx.locals = value.locals
			return Values.normalize(evaluate(value.expression, ctx, 0))
		end,
	}
end

return Evaluator
