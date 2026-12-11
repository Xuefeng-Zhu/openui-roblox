--!strict

local DataWidgets = require("./data")
local Content = require("./content")
local Actions = require("../lang/actions")
local Environment = require("./environment")
local Forms = require("./forms")
local Validation = require("../lang/validation")
local Evaluator = require("../lang/evaluator")
local LibrarySpec = require("../lang/library_spec")
local Model = require("../lang/model")
local Runtime = require("../lang/runtime")
local Signal = require("./signal")
local Theme = require("./theme")
local Tools = require("../lang/tools")
local Tree = require("./tree")
local Widgets = require("./widgets")

export type Snapshot = { state: Model.Object, forms: { [string]: Model.Object } }
export type Options = {
	env: Environment.Environment?,
	library: LibrarySpec.Library?,
	theme: Theme.Options | string?,
	tools: Tools.Options?,
	functions: Evaluator.Functions?,
	onAction: ((Actions.Event) -> ())?,
	placeholders: boolean?,
}
type Data = {
	root: any,
	content: any,
	action: Signal.Signal,
	stateChanged: Signal.Signal,
	errors: Signal.Signal,
	env: Environment.Environment,
	theme: any,
	library: LibrarySpec.Library,
	_runtime: Runtime.Runtime,
	_options: Options,
	_entry: any,
	_instances: { [string]: any },
	_focus: { any },
	_snapshot: Snapshot,
	_chunks: { string },
	_cancel: (() -> ())?,
	_placeholder: any,
	_disposed: boolean,
	_processing: boolean,
	_validated: { [string]: boolean },
	_submitters: { [string]: { instance: any, callback: () -> () } },
}
local View = {}
View.__index = View
export type View = typeof(setmetatable({} :: Data, View))

local function perform(self: View, callback: () -> ())
	local outer = self._processing
	self._processing = true
	local ok, issue = pcall(callback)
	self._processing = outer
	if not ok then
		error(issue, 0)
	end
end

local function cancelFrame(self: View)
	if self._cancel then
		self._cancel()
		self._cancel = nil
	end
end

local function flushChunks(self: View)
	if #self._chunks > 0 then
		local text = table.concat(self._chunks)
		table.clear(self._chunks)
		self._runtime:push(text)
	end
end

local function render(self: View)
	if self._disposed then
		return
	end
	local frame = self._runtime.frame
	table.clear(self._submitters)
	local driver: Tree.Driver = {
		env = self.env,
		theme = self.theme,
		draw = function(name)
			return Forms.mapping[name]
				or Content[name]
				or DataWidgets[name]
				or Widgets.mapping[name]
				or Widgets.fallback
		end,
		registerField = function(field)
			return self._runtime:registerField(field)
		end,
		readField = function(field)
			return self._runtime:readField(field)
		end,
		writeField = function(field, value)
			self._runtime:writeField(field, value)
		end,
		fieldError = function(field)
			if self._validated[field.scope or ""] then
				return Validation.check(self._runtime:readField(field), field.rules)
			end
			return nil
		end,
		dispatch = function(action, label, scope, submit)
			if submit then
				self._validated[scope or ""] = true
			end
			local completed = self._runtime:press(action, label, scope, submit)
			if submit then
				self:_schedule()
			end
			return completed
		end,
		onSubmit = function(scope, instance, callback)
			local key = scope or ""
			if not self._submitters[key] then
				self._submitters[key] = { instance = instance, callback = callback }
			end
		end,
		submitForm = function(scope)
			local submitter = self._submitters[scope or ""]
			if submitter and submitter.instance.Visible then
				submitter.callback()
			end
		end,
		invalidate = function()
			self:_schedule()
		end,
	}
	self._entry, self._instances, self._focus = Tree.reconcile(driver, self._entry, frame.root, self.content)
	for index, control in self._focus do
		local previous, following = self._focus[index - 1], self._focus[index + 1]
		control.NextSelectionUp = previous
		control.NextSelectionLeft = previous
		control.NextSelectionDown = following
		control.NextSelectionRight = following
	end
	local pending = self._options.placeholders == true
		and not self._runtime.finished
		and (frame.incomplete or #frame.unresolved > 0)
	if pending and not self._placeholder then
		local shell = self.env.Instance.new("Frame")
		shell.Name = "PendingContent"
		shell.Size = self.env.UDim2.new(1, 0, 0, 22)
		shell.BackgroundColor3 = self.theme.raised
		shell.BorderSizePixel = 0
		shell.LayoutOrder = 20
		shell.Parent = self.content
		self._placeholder = shell
	elseif not pending and self._placeholder then
		self._placeholder:Destroy()
		self._placeholder = nil
	end
	local snapshot = self._runtime:snapshot()
	if not Model.equal(snapshot, self._snapshot) then
		self._snapshot = snapshot
		self.stateChanged:Fire(snapshot)
	end
end

function View._render(self: View)
	local ok, issue = pcall(render, self)
	if not ok then
		self.errors:Fire({ { source = "runtime", code = "render-error", message = tostring(issue) } })
	end
end

function View._schedule(self: View)
	if self._processing or self._cancel or self._disposed then
		return
	end
	self._cancel = self.env.schedule(function()
		self._cancel = nil
		perform(self, function()
			flushChunks(self)
		end)
		self:_render()
	end)
end

function View.mount(parent: any, options: Options?): View
	local settings: Options = options or {}
	local env = settings.env or Environment()
	local theme = Theme(env, settings.theme)
	local root = env.Instance.new("ScrollingFrame")
	root.Name = "OpenUIView"
	root.Size = env.UDim2.fromScale(1, 1)
	root.BackgroundColor3 = theme.background
	root.BorderSizePixel = 0
	root.CanvasSize = env.UDim2.fromOffset(0, 0)
	root.AutomaticCanvasSize = env.Enum.AutomaticSize.Y
	root.ScrollingDirection = env.Enum.ScrollingDirection.Y
	root.ScrollBarThickness = 5
	root.ScrollBarImageColor3 = theme.border
	local content = env.Instance.new("Frame")
	content.Name = "Content"
	content.BorderSizePixel = 0
	content.BackgroundTransparency = 1
	content.Size = env.UDim2.new(1, -5, 0, 0)
	content.AutomaticSize = env.Enum.AutomaticSize.Y
	content.Parent = root
	local layout = env.Instance.new("UIListLayout")
	layout.SortOrder = env.Enum.SortOrder.LayoutOrder
	layout.Padding = env.UDim.new(0, theme.gap)
	layout.Parent = content
	local padding = env.Instance.new("UIPadding")
	local inset = env.UDim.new(0, theme.padding)
	padding.PaddingLeft, padding.PaddingRight, padding.PaddingTop, padding.PaddingBottom =
		inset, inset, inset, inset
	padding.Parent = content
	local library = settings.library or LibrarySpec.default()
	local self: View = setmetatable({
		root = root,
		content = content,
		env = env,
		theme = theme,
		library = library,
		action = Signal.new(),
		stateChanged = Signal.new(),
		errors = Signal.new(),
		_runtime = nil :: any,
		_options = settings,
		_entry = nil,
		_instances = {},
		_focus = {},
		_snapshot = { state = Model.object(), forms = {} },
		_chunks = {},
		_validated = {},
		_submitters = {},
		_disposed = false,
		_processing = false,
	}, View)
	local tools = table.clone(settings.tools or {}) :: Tools.Options
	tools.scheduler = tools.scheduler or env.toolScheduler
	self._runtime = Runtime.new({
		library = library,
		functions = settings.functions,
		tools = tools,
		onFrame = function()
			self:_schedule()
		end,
		onEvent = function(event)
			if self._disposed then
				return
			end
			self.action:Fire(event)
			if settings.onAction then
				settings.onAction(event)
			end
		end,
		onErrors = function(diagnostics)
			if not self._disposed then
				self.errors:Fire(diagnostics)
			end
		end,
	})
	root.Parent = parent
	root.Destroying:Connect(function()
		self:destroy()
	end)
	return self
end

function View.push(self: View, chunk: string)
	assert(not self._disposed, "OpenUIView was destroyed")
	if chunk ~= "" then
		table.insert(self._chunks, chunk)
		self:_schedule()
	end
end

function View.finish(self: View)
	cancelFrame(self)
	perform(self, function()
		flushChunks(self)
		self._runtime:finish()
	end)
	self:_render()
end

function View.setResponse(self: View, source: string)
	assert(not self._disposed, "OpenUIView was destroyed")
	cancelFrame(self)
	table.clear(self._chunks)
	table.clear(self._validated)
	perform(self, function()
		self._runtime:mount(source)
	end)
	self:_render()
end

function View.edit(self: View, patch: string)
	assert(not self._disposed, "OpenUIView was destroyed")
	cancelFrame(self)
	perform(self, function()
		flushChunks(self)
		self._runtime:merge(patch)
	end)
	self:_render()
end

function View.getState(self: View): Snapshot
	return self._runtime:snapshot()
end

function View.setState(self: View, snapshot: Snapshot)
	assert(not self._disposed, "OpenUIView was destroyed")
	perform(self, function()
		self._runtime:restore(snapshot.state, snapshot.forms)
	end)
	self:_render()
end

function View.instanceFor(self: View, id: string): any
	return self._instances[id]
end

function View.reset(self: View)
	self:setResponse("")
	self:setState({ state = Model.object(), forms = {} })
end

function View.destroy(self: View)
	if self._disposed then
		return
	end
	self._disposed = true
	cancelFrame(self)
	table.clear(self._chunks)
	self._runtime:begin()
	if self._entry then
		Tree.dispose(self._entry)
		self._entry = nil
	end
	table.clear(self._instances)
	table.clear(self._focus)
	self.action:Destroy()
	self.stateChanged:Destroy()
	self.errors:Destroy()
	self.root:Destroy()
end

return View
