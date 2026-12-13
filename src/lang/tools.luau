--!strict

local Model = require("./model")
local Evaluator = require("./evaluator")
local Parser = require("./parser")
local Errors = require("./errors")
local Values = require("./values")

type Value = Model.Value
type Object = Model.Object
type Diagnostic = Model.Diagnostic
type Program = Parser.Program
type Evaluate = typeof(Evaluator.new({} :: Evaluator.Options))

export type Tool = (Object) -> Value
export type Cancel = () -> ()
export type Scheduler = {
	spawn: (() -> ()) -> (),
	delay: ((number, () -> ()) -> Cancel?)?,
}
export type Options = {
	provider: { [string]: Tool }?,
	remote: ((string, Object, "query" | "mutation") -> Value)?,
	resolveMcp: ((string) -> Tool?)?,
	scheduler: Scheduler?,
}

type Timer = { cancel: Cancel? }

type Query = {
	source: string,
	generation: number,
	loading: boolean,
	hasResult: boolean,
	value: Value,
	inputs: { Value }?,
	version: number,
	error: Diagnostic?,
	argumentErrors: { Diagnostic }?,
	timer: Timer?,
}
type Mutation = {
	source: string,
	generation: number,
	value: Object,
	error: Diagnostic?,
	argumentErrors: { Diagnostic }?,
}
type Data = {
	options: Options,
	program: Program?,
	queries: { [string]: Query },
	mutations: { [string]: Mutation },
	active: boolean,
	refreshing: boolean,
	dirty: boolean,
	evaluator: () -> Evaluate,
	state: () -> Object,
	changed: () -> (),
}

local Tools = {}
Tools.__index = Tools
export type Tools = typeof(setmetatable({} :: Data, Tools))

local function cancelTimer(query: Query)
	local timer = query.timer
	query.timer = nil
	if timer and timer.cancel then
		timer.cancel()
	end
end

local function idle(status: string): Object
	return Model.object({ status = status, data = Model.null, error = Model.null })
end

function Tools.new(options: Options, evaluator: () -> Evaluate, state: () -> Object, changed: () -> ()): Tools
	return setmetatable({
		options = options,
		evaluator = evaluator,
		state = state,
		changed = changed,
		program = nil,
		queries = {},
		mutations = {},
		active = false,
		refreshing = false,
		dirty = false,
	}, Tools)
end

function Tools.pause(self: Tools)
	self.active = false
	for _, query in self.queries do
		cancelTimer(query)
		query.argumentErrors = nil
		if query.loading then
			query.generation += 1
			query.loading = false
			query.inputs = nil
		end
	end
	for _, mutation in self.mutations do
		mutation.argumentErrors = nil
		if mutation.value.status == "loading" then
			mutation.generation += 1
			mutation.value = idle("idle")
		end
	end
end

function Tools.mount(self: Tools, program: Program)
	self.program = program
	for name, query in self.queries do
		local statement = program.byName[name]
		if not statement or statement.kind ~= "query" or statement.source ~= query.source then
			cancelTimer(query)
			self.queries[name] = nil
		end
	end
	for name, mutation in self.mutations do
		local statement = program.byName[name]
		if not statement or statement.kind ~= "mutation" or statement.source ~= mutation.source then
			self.mutations[name] = nil
		end
	end
	for _, name in program.order do
		local statement = program.byName[name]
		if statement.kind == "query" and not self.queries[name] then
			self.queries[name] = {
				source = statement.source,
				generation = 0,
				loading = false,
				hasResult = false,
				value = nil,
				version = 0,
			}
		elseif statement.kind == "mutation" and not self.mutations[name] then
			self.mutations[name] = { source = statement.source, generation = 0, value = idle("idle") }
		end
	end
	self.active = program.final
end

function Tools.values(self: Tools): Object
	local values = Model.object()
	for name, query in self.queries do
		if query.hasResult then
			values[name] = query.value
		end
	end
	for name, mutation in self.mutations do
		values[name] = mutation.value
	end
	return values
end

function Tools.errors(self: Tools): { Diagnostic }
	local problems = {}
	local program = self.program
	if program then
		for _, name in program.order do
			local tool = self.queries[name] or self.mutations[name]
			if tool then
				for _, problem in tool.argumentErrors or {} do
					table.insert(problems, problem)
				end
				if tool.error then
					table.insert(problems, tool.error)
				end
			end
		end
	end
	return problems
end

function Tools.status(self: Tools, name: string): Object?
	local query = self.queries[name]
	if query then
		return Model.object({
			__openui_loading = query.loading and not query.hasResult,
			__openui_refetching = query.loading and query.hasResult,
			__openui_errors = if query.error then { query.error } else {},
		})
	end
	local mutation = self.mutations[name]
	return if mutation then Model.object(table.clone(mutation.value)) else nil
end

local function arguments(evaluator: Evaluate, statement: Model.Statement): (string, Object, number?)
	local call = statement.expression
	if call.kind ~= "call" then
		return "", Model.object(), nil
	end
	local args = call.args
	local name = if args[1] then Values.string(evaluator.expression(args[1], statement.id)) else ""
	local input = if args[2] then evaluator.expression(args[2], statement.id) else nil
	local seconds = if args[4] then Values.number(evaluator.expression(args[4], statement.id)) else nil
	return name, if Model.isObject(input) then input else Model.object(), seconds
end

local function invoke(
	options: Options,
	statement: Model.Statement,
	name: string,
	args: Object
): (Value, Diagnostic?)
	local source = statement.kind
	local provider = options.provider or {}
	local operation = provider[name]
	local mcp = false
	local remote = options.remote
	if not operation and remote then
		operation = function(input)
			return remote(name, input, if source == "mutation" then "mutation" else "query")
		end
	end
	if not operation and options.resolveMcp then
		local success, resolved = pcall(options.resolveMcp, name)
		if not success then
			local problem = Errors.new(source, "mcp-error", tostring(resolved), statement.id, statement.pos)
			problem.toolName = name
			return nil, problem
		end
		operation, mcp = resolved, true
	end
	if not operation then
		local problem =
			Errors.new(source, "tool-not-found", "No tool named " .. name, statement.id, statement.pos)
		problem.toolName = name
		problem.hint = "Available tools: " .. table.concat(Model.keys(provider), ", ")
		return nil, problem
	end
	local success, value = pcall(operation, args)
	if not success then
		local problem = Errors.new(
			source,
			if mcp then "mcp-error" else "tool-error",
			tostring(value),
			statement.id,
			statement.pos
		)
		problem.toolName = name
		return nil, problem
	end
	return Values.normalize(value), nil
end

local function schedule(self: Tools, id: string, query: Query, generation: number, seconds: number?)
	local scheduler = self.options.scheduler
	local delay = if scheduler then scheduler.delay else nil
	if not query.timer and delay and seconds and seconds > 0 and seconds < math.huge then
		local timer: Timer = {}
		query.timer = timer
		timer.cancel = delay(seconds, function()
			if query.timer ~= timer then
				return
			end
			query.timer = nil
			if self.active and self.queries[id] == query and query.generation == generation then
				self:refresh(id)
			end
		end)
	end
end

local function start(
	self: Tools,
	statement: Model.Statement,
	query: Query,
	name: string,
	args: Object,
	seconds: number?
)
	cancelTimer(query)
	query.generation += 1
	query.loading, query.error = true, nil
	local generation, id = query.generation, statement.id
	self.changed()
	local function fetch()
		if not self.active or self.queries[id] ~= query or query.generation ~= generation then
			return
		end
		local value, problem = invoke(self.options, statement, name, args)
		if not self.active or self.queries[id] ~= query or query.generation ~= generation then
			return
		end
		query.loading, query.error = false, problem
		if not problem then
			if not query.hasResult or not Model.equal(value, query.value) then
				query.version += 1
			end
			query.value, query.hasResult = value, true
		end
		schedule(self, id, query, generation, seconds)
		self.changed()
		self:refresh()
	end
	if self.options.scheduler then
		self.options.scheduler.spawn(fetch)
	else
		coroutine.wrap(fetch)()
	end
end

function Tools.refresh(self: Tools, requested: string?)
	local program = self.program
	if not self.active or not program then
		return
	end
	if requested then
		local query = self.queries[requested]
		if query then
			query.inputs = nil
		end
	end
	if self.refreshing then
		self.dirty = true
		return
	end
	self.refreshing = true
	repeat
		self.dirty = false
		for _, id in program.order do
			local query, reads = self.queries[id], program.queries[id]
			if not query or not reads or program.cycles[id] or not self.active or self.program ~= program then
				continue
			end
			local versions = {}
			local ready = true
			for _, dependency in reads.queries do
				local upstream = self.queries[dependency]
				if not upstream or not upstream.hasResult or upstream.error then
					ready = false
					break
				end
				table.insert(versions, upstream.version)
			end
			if not ready then
				continue
			end
			local state = self.state()
			local watched = {}
			for index, name in reads.state do
				watched[index] = Values.normalize(state[name])
			end
			local evaluator = self.evaluator()
			local name, args, seconds = arguments(evaluator, program.byName[id])
			local errorsChanged = not Model.equal(query.argumentErrors or {}, evaluator.errors)
			query.argumentErrors = evaluator.errors
			local inputs = { name, args, versions, watched }
			if not Model.equal(inputs, query.inputs) then
				query.inputs = inputs
				start(self, program.byName[id], query, name, args, seconds)
			else
				if not query.loading then
					schedule(self, id, query, query.generation, seconds)
				end
				if errorsChanged then
					self.changed()
				end
			end
		end
	until not self.dirty or self.program ~= program
	self.refreshing = false
	if self.program ~= program and self.dirty then
		self:refresh()
	end
end

function Tools.run(self: Tools, name: string): boolean
	local program = self.program
	if not self.active or not program then
		return false
	end
	if self.queries[name] then
		self:refresh(name)
		return true
	end
	local mutation = self.mutations[name]
	if not mutation or mutation.value.status == "loading" then
		return false
	end
	local statement = program.byName[name]
	local evaluator = self.evaluator()
	local tool, args = arguments(evaluator, statement)
	mutation.argumentErrors = evaluator.errors
	mutation.generation += 1
	local generation = mutation.generation
	mutation.value, mutation.error = idle("loading"), nil
	self.changed()
	if not self.active or self.mutations[name] ~= mutation or mutation.generation ~= generation then
		return false
	end
	local value, problem = invoke(self.options, statement, tool, args)
	if not self.active or self.mutations[name] ~= mutation or mutation.generation ~= generation then
		return false
	end
	mutation.error = problem
	mutation.value = Model.object({
		status = if problem then "error" else "success",
		data = if problem then Model.null else value,
		error = if problem then problem.message else Model.null,
	})
	self.changed()
	self:refresh()
	return problem == nil
end

return Tools
