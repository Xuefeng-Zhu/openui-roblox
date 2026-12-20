--!strict

local Model = require("./model")
local Actions = require("./actions")
local Errors = require("./errors")
local Evaluator = require("./evaluator")
local LibrarySpec = require("./library_spec")
local Parser = require("./parser")
local State = require("./state")
local Tools = require("./tools")

type Object = Model.Object
type Value = Model.Value
type Diagnostic = Model.Diagnostic
type Result = Model.Result

export type Options = {
	library: LibrarySpec.Library?,
	functions: Evaluator.Functions?,
	tools: Tools.Options?,
	state: Object?,
	forms: { [string]: Object }?,
	onFrame: ((Result) -> ())?,
	onErrors: (({ Diagnostic }) -> ())?,
	onEvent: ((Actions.Event) -> ())?,
	onActionComplete: (({ Actions.Event }) -> ())?,
	onReset: ((string) -> ())?,
	canDispatch: (() -> boolean)?,
}

type Data = {
	options: Options,
	parser: Parser.Parser,
	store: State.State,
	tools: Tools.Tools,
	frame: Result,
	program: Parser.Program,
	source: string,
	finished: boolean,
	generation: number,
	_lastErrors: { Diagnostic },
	_setErrors: { [Model.Node]: { Diagnostic } },
}

local Runtime = {}
Runtime.__index = Runtime
export type Runtime = typeof(setmetatable({} :: Data, Runtime))

local function evaluator(self: Runtime)
	return Evaluator.new({
		library = self.parser.library,
		functions = self.parser.functions,
		statements = self.program.byName,
		state = self.store.values,
		tools = if self.finished then self.tools:values() else nil,
		final = self.finished,
	})
end

local function notifyErrors(self: Runtime, errors: { Diagnostic })
	if not Model.equal(errors, self._lastErrors) then
		self._lastErrors = errors
		if self.options.onErrors then
			self.options.onErrors(errors)
		end
	end
end

local function publish(self: Runtime): Result
	local diagnostics = if self.finished then self.tools:errors() else nil
	if diagnostics then
		for _, problems in self._setErrors do
			for _, problem in problems do
				table.insert(diagnostics, problem)
			end
		end
	end
	local frame = self.parser:evaluate(
		self.program,
		self.store.values,
		if self.finished then self.tools:values() else nil,
		diagnostics
	)
	local previous = self.frame
	self.frame = frame
	if self.options.onFrame then
		local success, problem = pcall(self.options.onFrame, frame)
		if self.frame == frame and not success then
			frame.root = previous.root
			table.insert(frame.errors, Errors.new("runtime", "render-error", tostring(problem), frame.entry))
		end
	end
	if self.frame == frame and self.finished then
		notifyErrors(self, frame.errors)
	end
	return self.frame
end

function Runtime.new(options: Options?): Runtime
	local settings: Options = options or {}
	local parser = Parser.new(settings.library, settings.functions)
	local program = parser:pushProgram("")
	local store = State.new(settings.state, settings.forms)
	local data = {
		options = settings,
		parser = parser,
		store = store,
		tools = nil :: any,
		frame = parser:evaluate(program, store.values),
		program = program,
		source = "",
		finished = false,
		generation = 0,
		_lastErrors = {},
		_setErrors = {},
	}
	local self: Runtime = setmetatable(data, Runtime)
	self.tools = Tools.new(settings.tools or {}, function()
		return evaluator(self)
	end, function()
		return self.store.values
	end, function()
		publish(self)
	end)
	return self
end

local function beginResponse(self: Runtime, editing: boolean)
	self.tools:pause()
	self.parser:begin()
	self.store:discardProvisional()
	self.source = ""
	self.finished = false
	self.generation += 1
	table.clear(self._setErrors)
	self.program = self.parser:pushProgram("")
	if not editing then
		-- Retire completed reads and mutation status along with in-flight work.
		self.tools:mount(self.program)
	end
end

function Runtime.begin(self: Runtime)
	beginResponse(self, false)
	notifyErrors(self, {})
end

function Runtime.push(self: Runtime, chunk: string): Result
	if self.finished then
		self:begin()
	end
	self.source ..= chunk
	self.program = self.parser:pushProgram(chunk)
	self.store:applyDefaults(self.program.defaults, true)
	return publish(self)
end

function Runtime.finish(self: Runtime): Result
	if not self.finished then
		self.program = self.parser:finishProgram()
		self.store:applyDefaults(self.program.defaults)
		self.tools:mount(self.program)
		self.finished = true
		publish(self)
		self.tools:refresh()
	end
	return self.frame
end

local function loadResponse(self: Runtime, source: string, editing: boolean): Result
	beginResponse(self, editing)
	self.source = source
	self.parser:pushProgram(source)
	return self:finish()
end

function Runtime.mount(self: Runtime, source: string): Result
	return loadResponse(self, source, false)
end

function Runtime.merge(self: Runtime, patch: string): Result
	return loadResponse(self, self.parser:merge(self.source, patch), true)
end

local function stateChanged(self: Runtime)
	publish(self)
	self.tools:refresh()
end

function Runtime.set(self: Runtime, name: string, value: Value)
	if self.store:write(name, value) then
		stateChanged(self)
	end
end

function Runtime.reset(self: Runtime, name: string)
	local changed = self.store:reset(name)
	if self.options.onReset then
		self.options.onReset(name)
	end
	if changed then
		stateChanged(self)
	end
end

function Runtime.registerField(self: Runtime, field: State.Field): () -> ()
	return self.store:register(field)
end

function Runtime.readField(self: Runtime, field: State.Field): Value
	return self.store:readField(field)
end

function Runtime.writeField(self: Runtime, field: State.Field, value: Value)
	if self.store:writeField(field, value) then
		stateChanged(self)
	end
end

function Runtime.validate(self: Runtime, scope: string?): { [string]: string }
	return self.store:validate(scope)
end

function Runtime.restore(self: Runtime, values: Object, forms: { [string]: Object }?)
	local restored = State.new(values, forms)
	restored:applyDefaults(self.program.defaults, not self.finished)
	restored.fields = self.store.fields
	self.store = restored
	stateChanged(self)
end

function Runtime.clear(self: Runtime)
	-- Reset to an idle stream. Finalizing empty input would report a missing root.
	self:begin()
	self:restore(Model.object(), {})
end

function Runtime.snapshot(self: Runtime): { state: Object, forms: { [string]: Object } }
	return self.store:snapshot()
end

function Runtime.retry(self: Runtime, name: string)
	if self.finished and (not self.options.canDispatch or self.options.canDispatch()) then
		self.tools:refresh(name)
	end
end

function Runtime.toolStatus(self: Runtime, name: string): Object?
	return self.tools:status(name)
end

function Runtime.isSubmission(self: Runtime, action: Value, label: Value, variant: Value?): boolean
	-- Messages to the assistant submit form state from a primary or
	-- default button, or when they carry explicit context. Other buttons,
	-- such as Back or a localized cancel, send their message without
	-- validation.
	local primary = variant == nil or Model.isNull(variant) or variant == "primary"
	if Model.isNull(action) then
		return primary
	end
	if not Model.isAction(action) then
		return false
	end
	for _, step in action.steps do
		if step.name == "Run" then
			local target = self.program.byName[step.args[1]]
			if target and target.kind == "mutation" then
				return true
			end
		elseif step.name == "ToAssistant" then
			local context = step.args[2]
			if primary or (context ~= nil and not Model.isNull(context)) then
				return true
			end
		elseif step.name ~= "Set" and step.name ~= "Reset" and step.name ~= "OpenUrl" then
			return true
		end
	end
	return false
end

function Runtime.press(
	self: Runtime,
	action: Value,
	label: Value,
	scope: string?,
	submit: boolean?,
	variant: Value?
): (boolean, { [string]: string }?)
	local generation = self.generation
	local function active(): boolean
		return self.finished
			and self.generation == generation
			and (not self.options.canDispatch or self.options.canDispatch())
	end
	if not active() then
		return false, nil
	end
	if (scope ~= nil or submit) and self:isSubmission(action, label, variant) then
		local failures = self:validate(scope)
		if next(failures) then
			return false, failures
		end
	end
	if Model.isNull(action) then
		action = Actions.default(label)
	elseif not Model.isAction(action) then
		return false, nil
	end
	local onEvent, onActionComplete = self.options.onEvent, self.options.onActionComplete
	local events: { Actions.Event } = {}
	local completed = Actions.dispatch(action, scope, {
		set = function(name, deferred)
			local current = evaluator(self)
			local value = current.deferred(deferred)
			local expression = deferred.expression
			local errorsChanged = not Model.equal(self._setErrors[expression] or {}, current.errors)
			self._setErrors[expression] = if #current.errors > 0 then current.errors else nil
			if self.store:write(name, value) then
				stateChanged(self)
			elseif errorsChanged then
				publish(self)
			end
		end,
		reset = function(name)
			self:reset(name)
		end,
		run = function(name)
			return self.tools:run(name)
		end,
		formState = function(form)
			return self.store:formState(form)
		end,
		active = active,
		emit = function(event)
			if onActionComplete then
				table.insert(events, event)
			end
			if onEvent then
				onEvent(event)
			end
		end,
	})
	if onActionComplete and #events > 0 and active() then
		onActionComplete(events)
	end
	return completed, nil
end

return Runtime
