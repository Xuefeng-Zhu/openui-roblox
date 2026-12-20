--!strict

local Registry = require("./registry")
local Status = require("./status")
local DataWidgets = require("./data")
local Content = require("./content")
local Actions = require("../lang/actions")
local Environment = require("./environment")
local Forms = require("./forms")
local Focus = require("./focus")
local Validation = require("../lang/validation")
local Evaluator = require("../lang/evaluator")
local LibrarySpec = require("../lang/library_spec")
local Model = require("../lang/model")
local Runtime = require("../lang/runtime")
local State = require("../lang/state")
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
	embedded: boolean?,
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
	_statusEntry: any,
	_factories: { [string]: Registry.Factory },
	_instances: { [string]: any },
	_focus: { any },
	_modalLayer: any,
	_snapshot: Snapshot,
	_chunks: { string },
	_cancel: (() -> ())?,
	_placeholder: any,
	_disposed: boolean,
	_processing: boolean,
	_actionsDirty: boolean,
	_actionsPaused: boolean,
	_onActionComplete: (({ Actions.Event }) -> ())?,
	_validated: { [State.Field]: boolean },
	_submitters: { [string]: { instance: any, callback: () -> () } },
	_lastErrors: { Model.Diagnostic },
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

local function modalHost(self: View): any
	local ancestor, fallback = self.root.Parent, self.root
	while ancestor do
		if ancestor:IsA("ScreenGui") and ancestor.Parent then
			local layer = self._modalLayer
			if not layer then
				layer = self.env.Instance.new("ScreenGui")
				layer.Name = "OpenUIModals"
				layer.ResetOnSpawn = false
				self._modalLayer = layer
			end
			layer.DisplayOrder = ancestor.DisplayOrder + 1
			layer.Parent = ancestor.Parent
			return layer
		elseif ancestor:IsA("GuiObject") then
			fallback = ancestor
		end
		ancestor = ancestor.Parent
	end
	return fallback
end

local function canDispatch(self: View): boolean
	return not self._disposed and not self._actionsPaused and #self._chunks == 0
end

-- A field write publishes a new frame immediately, but its listeners normally
-- change on Heartbeat. Reconcile before looking up the activated action.
local function refreshActions(self: View)
	if self._actionsDirty and self._runtime.finished and canDispatch(self) then
		cancelFrame(self)
		self:_render()
	end
end

local function render(self: View, diagnostics: { Model.Diagnostic }?)
	if self._disposed then
		return
	end
	self._actionsDirty = false
	local frame = self._runtime.frame
	local modals = {}
	local gui = self.env.GuiService
	local selected = gui and gui.SelectedObject
	local previousIndex = table.find(self._focus, selected)
	table.clear(self._submitters)
	local driver: Tree.Driver = {
		env = self.env,
		actionsEnabled = self._runtime.finished and canDispatch(self),
		isSubmission = function(action, label, variant)
			return self._runtime:isSubmission(action, label, variant)
		end,
		report = function(diagnostic)
			if not diagnostics then
				return
			end
			for _, previous in diagnostics do
				if Model.equal(previous, diagnostic) then
					return
				end
			end
			table.insert(diagnostics, diagnostic)
		end,
		isCustom = function(name)
			return self._factories[name] ~= nil
		end,
		theme = self.theme,
		draw = function(name)
			if name == "_ToolStatuses" then
				return Status.list
			end
			if name == "_ToolStatus" then
				return function(ctx)
					return Status.item(ctx, function(id)
						self._runtime:retry(id)
					end)
				end
			end
			return self._factories[name]
				or Forms.mapping[name]
				or Content[name]
				or DataWidgets[name]
				or Widgets.mapping[name]
				or function()
					error("No native factory registered for " .. name, 0)
				end
		end,
		registerField = function(field)
			local unregister = self._runtime:registerField(field)
			return function()
				self._validated[field] = nil
				unregister()
			end
		end,
		readField = function(field)
			return self._runtime:readField(field)
		end,
		writeField = function(field, value)
			self._runtime:writeField(field, value)
		end,
		fieldError = function(field)
			if self._validated[field] then
				return Validation.check(self._runtime:readField(field), field.rules)
			end
			return nil
		end,
		dispatch = function(action, label, scope, submit, variant)
			if not self._runtime.finished or not canDispatch(self) then
				return false
			end
			local completed, failures = self._runtime:press(action, label, scope, submit, variant)
			if failures then
				for field in self._runtime.store.fields do
					if field.scope == scope then
						self._validated[field] = true
					end
				end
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
		refreshActions = function()
			refreshActions(self)
		end,
		submitForm = function(scope)
			refreshActions(self)
			local submitter = self._submitters[scope or ""]
			if submitter and Focus.visible(submitter.instance) then
				submitter.callback()
			end
		end,
		modalHost = function()
			return modalHost(self)
		end,
		registerModal = function(overlay, close)
			table.insert(modals, { overlay = overlay, close = close })
		end,
		invalidate = function()
			self:_schedule()
		end,
	}
	local entry, instances, controls = Tree.reconcile(driver, self._entry, frame.root, self.content)
	self._entry, self._instances = entry, instances
	local statusEntry, statusInstances, statusFocus =
		Tree.reconcile(driver, self._statusEntry, Status.collect(self._runtime), self.content, 0)
	self._statusEntry = statusEntry
	for id, instance in statusInstances do
		self._instances[id] = instance
	end
	local focus = {}
	for _, items in { statusFocus, controls } do
		for _, control in items do
			if control.Selectable and Focus.visible(control, self.root) then
				table.insert(focus, control)
			end
		end
	end
	Focus.link(focus, false)
	self._focus = focus
	local modalActive = Focus.updateModals(self, self.env, modals, controls)
	if #modals == 0 and self._modalLayer then
		self._modalLayer:Destroy()
		self._modalLayer = nil
	end
	if
		gui
		and not modalActive
		and previousIndex
		and not table.find(focus, selected)
		and (gui.SelectedObject == nil or gui.SelectedObject == selected)
	then
		gui.SelectedObject = focus[math.min(previousIndex, #focus)]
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

local function publishErrors(self: View, diagnostics: { Model.Diagnostic })
	if not self._disposed and not Model.equal(self._lastErrors, diagnostics) then
		self._lastErrors = diagnostics
		self.errors:Fire(diagnostics)
	end
end

function View._render(self: View)
	local diagnostics = if self._runtime.finished then table.clone(self._runtime.frame.errors) else nil
	local ok, issue = pcall(render, self, diagnostics)
	if not diagnostics then
		diagnostics = {}
	elseif not ok then
		table.insert(diagnostics, { source = "runtime", code = "render-error", message = tostring(issue) })
	end
	publishErrors(self, diagnostics)
end

function View._flush(self: View)
	cancelFrame(self)
	perform(self, function()
		flushChunks(self)
	end)
	self:_render()
end

function View._schedule(self: View)
	if self._processing or self._cancel or self._disposed then
		return
	end
	self._cancel = self.env.schedule(function()
		self._cancel = nil
		self:_flush()
	end)
end

function View.mount(parent: any, options: Options?): View
	local settings: Options = options or {}
	local env = settings.env or Environment()
	local theme = Theme(env, settings.theme)
	local root = env.Instance.new(if settings.embedded then "Frame" else "ScrollingFrame")
	root.Name = "OpenUIView"
	root.Size = env.UDim2.fromScale(1, 1)
	root.BackgroundColor3 = theme.background
	root.BorderSizePixel = 0
	if settings.embedded then
		root.Size = env.UDim2.new(1, 0, 0, 0)
		root.AutomaticSize = env.Enum.AutomaticSize.Y
	else
		root.CanvasSize = env.UDim2.fromOffset(0, 0)
		root.AutomaticCanvasSize = env.Enum.AutomaticSize.Y
		root.ScrollingDirection = env.Enum.ScrollingDirection.Y
		root.ScrollBarThickness = 5
		root.ScrollBarImageColor3 = theme.border
	end
	local content = env.Instance.new("Frame")
	content.Name = "Content"
	content.BorderSizePixel = 0
	content.BackgroundTransparency = 1
	content.Size = env.UDim2.new(1, if settings.embedded then 0 else -5, 0, 0)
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
	local library = Registry.get(settings.library)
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
		_statusEntry = nil,
		_factories = Registry.factories(),
		_instances = {},
		_focus = {},
		_snapshot = { state = Model.object(), forms = {} },
		_chunks = {},
		_validated = {},
		_submitters = {},
		_lastErrors = {},
		_disposed = false,
		_processing = false,
		_actionsDirty = false,
		_actionsPaused = false,
	}, View)
	local tools = table.clone(settings.tools or {}) :: Tools.Options
	tools.scheduler = tools.scheduler or env.toolScheduler
	self._runtime = Runtime.new({
		library = library,
		functions = settings.functions,
		tools = tools,
		canDispatch = function()
			return canDispatch(self)
		end,
		onFrame = function()
			self._actionsDirty = true
			self:_schedule()
		end,
		onReset = function(name)
			for field in self._validated do
				if field.binding == name then
					self._validated[field] = nil
					self:_schedule()
				end
			end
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
		onActionComplete = function(events)
			if self._onActionComplete then
				self._onActionComplete(events)
			end
		end,
	})
	root.Parent = parent
	root.Destroying:Connect(function()
		self:destroy(true)
	end)
	return self
end

function View._pauseForEdit(self: View, paused: boolean)
	self._actionsPaused = paused
	local tools = self._runtime.tools
	if paused then
		tools:pause()
	elseif self._runtime.finished and not tools.active then
		-- A successful edit already mounted and refreshed its new program.
		tools:mount(self._runtime.program)
		tools:refresh()
	end
	self:_schedule()
end

function View.push(self: View, chunk: string)
	assert(not self._disposed, "OpenUIView was destroyed")
	if chunk ~= "" then
		local first = #self._chunks == 0 and self._runtime.finished
		table.insert(self._chunks, chunk)
		self:_schedule()
		if first then
			-- A poll can fire before Heartbeat, or finish() can flush immediately.
			self._runtime.tools:pause()
			table.clear(self._validated)
			publishErrors(self, {})
		end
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
	assert(not self._disposed, "OpenUIView was destroyed")
	cancelFrame(self)
	table.clear(self._chunks)
	table.clear(self._validated)
	perform(self, function()
		self._runtime:clear()
	end)
	self:_render()
end

function View.destroy(self: View, rootDestroying: boolean?)
	if self._disposed then
		return
	end
	self._disposed = true
	self._onActionComplete = nil
	cancelFrame(self)
	table.clear(self._chunks)
	self._runtime:begin()
	Focus.updateModals(self, self.env, {}, {})
	if self._entry then
		Tree.dispose(self._entry)
		self._entry = nil
	end
	if self._statusEntry then
		Tree.dispose(self._statusEntry)
		self._statusEntry = nil
	end
	if self._modalLayer then
		self._modalLayer:Destroy()
		self._modalLayer = nil
	end
	local gui = self.env.GuiService
	if gui and table.find(self._focus, gui.SelectedObject) then
		gui.SelectedObject = nil
	end
	table.clear(self._instances)
	table.clear(self._focus)
	table.clear(self._submitters)
	self.action:Destroy()
	self.stateChanged:Destroy()
	self.errors:Destroy()
	if not rootDestroying then
		self.root:Destroy()
	end
end

return View
