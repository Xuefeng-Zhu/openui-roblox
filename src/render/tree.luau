--!strict

local Model = require("../lang/model")
local State = require("../lang/state")
local Environment = require("./environment")

type InstanceLike = any
type Callback = (...any) -> ()
type Props = Model.Object
type Draw = (Context) -> InstanceLike

export type Placement = { scope: string?, submit: boolean?, scopesForm: boolean?, flex: boolean? }
export type FieldOptions = { name: string?, value: any, rules: Props?, componentType: string?, slot: string? }
export type Context = {
	id: string,
	type: string,
	props: Props,
	env: Environment.Environment,
	theme: any,
	localState: Props,
	scope: string?,
	submit: boolean,
	actionsEnabled: boolean,
	canEditInput: (any?) -> boolean,
	isSubmission: (any, any, any?) -> boolean,
	part: (string, string, Props?, InstanceLike?) -> InstanceLike,
	mount: (string, any, InstanceLike?, Placement?) -> (),
	bind: (string, FieldOptions) -> (any, (any) -> (), string?),
	dispatch: (any, any, boolean?, any?) -> boolean,
	submitForm: () -> (),
	onSubmit: (InstanceLike, () -> ()) -> (),
	expose: (InstanceLike) -> (),
	listen: (string, any, Callback, boolean?) -> (),
	onCleanup: (Callback) -> (),
	focus: (InstanceLike) -> (),
	modal: (() -> ()) -> InstanceLike,
	invalidate: () -> (),
}
type Binding = { field: State.Field, cleanup: () -> () }
type Listener = { signal: any, connection: any, callback: Callback, before: (() -> ())? }
type Entry = {
	element: Model.Element,
	children: { [string]: Entry },
	parts: { [string]: InstanceLike },
	listeners: { [string]: Listener },
	bindings: { [string]: Binding },
	localState: Props,
	cleanups: { Callback },
	root: InstanceLike?,
	exposed: InstanceLike?,
}
export type Driver = {
	env: Environment.Environment,
	actionsEnabled: boolean,
	isSubmission: (any, any, any?) -> boolean,
	theme: any,
	draw: (string) -> Draw,
	isCustom: ((string) -> boolean)?,
	report: (Model.Diagnostic) -> (),
	registerField: (State.Field) -> () -> (),
	readField: (State.Field) -> any,
	writeField: (State.Field, any) -> (),
	fieldError: (State.Field) -> string?,
	dispatch: (any, any, string?, boolean, any?) -> boolean,
	refreshActions: () -> (),
	submitForm: (string?) -> (),
	onSubmit: (string?, InstanceLike, () -> ()) -> (),
	invalidate: () -> (),
	modalHost: () -> InstanceLike,
	registerModal: (InstanceLike, () -> ()) -> (),
}
type Pass = {
	driver: Driver,
	instances: { [string]: InstanceLike },
	focus: { InstanceLike },
	remaining: number,
}

local Tree = {}

-- Native instances cannot enumerate their properties at runtime. Journal all
-- writes made by part(), plus common properties assigned directly by custom factories.
local customProperties = {
	"Parent",
	"Name",
	"Visible",
	"LayoutOrder",
	"Size",
	"Position",
	"Rotation",
	"BackgroundTransparency",
	"BackgroundColor3",
	"Text",
	"TextColor3",
	"TextTransparency",
	"TextSize",
	"FontFace",
	"Image",
	"ImageColor3",
	"ImageTransparency",
}

local function dispose(entry: Entry)
	for _, child in entry.children do
		dispose(child)
	end
	for _, listener in entry.listeners do
		listener.connection:Disconnect()
	end
	for _, binding in entry.bindings do
		binding.cleanup()
	end
	for _, cleanup in entry.cleanups do
		cleanup()
	end
	for _, instance in entry.parts do
		instance:Destroy()
	end
	if entry.root then
		entry.root:Destroy()
	end
end

local function retain(pass: Pass, entry: Entry)
	for _, child in entry.children do
		retain(pass, child)
	end
	if entry.exposed then
		pass.instances[entry.element.id] = entry.exposed
	end
end

local function update(
	pass: Pass,
	entry: Entry?,
	element: Model.Element,
	parent: InstanceLike,
	order: number,
	placement: Placement,
	depth: number
): Entry
	-- Draw incompatible replacements separately so a failed factory cannot
	-- destroy the mounted subtree or remove its descendants from instanceFor.
	if entry and (entry.element.id ~= element.id or entry.element.type ~= element.type) then
		local replacement = update(pass, nil, element, parent, order, placement, depth)
		if replacement.root then
			dispose(entry)
			return replacement
		end
		retain(pass, entry)
		return entry
	end
	local driver = pass.driver
	if not entry then
		entry = {
			element = element,
			parts = {},
			children = {},
			bindings = {},
			listeners = {},
			localState = {},
			cleanups = {},
		}
	end
	local node = entry
	local custom = driver.isCustom and driver.isCustom(element.type)
	local previousParts, previousBindings = {}, {}
	local changes: { { instance: InstanceLike, name: string, value: any } } = {}
	local changed: { [InstanceLike]: { [string]: boolean } } = {}
	local queued: { () -> () } = {}
	local oldState = if custom then table.clone(node.localState) else nil
	local cleanupCount, focusCount = #node.cleanups, #pass.focus
	local function remember(instance: InstanceLike, name: string, value: any)
		local recorded = changed[instance]
		if not recorded then
			recorded = {}
			changed[instance] = recorded
		end
		if not recorded[name] then
			recorded[name] = true
			table.insert(changes, { instance = instance, name = name, value = value })
		end
	end
	local function assign(instance: InstanceLike, name: string, value: any)
		local old = instance[name]
		if old ~= value then
			instance[name] = value
			remember(instance, name, old)
		end
	end
	local function afterDraw(callback: () -> ())
		if custom then
			table.insert(queued, callback)
		else
			callback()
		end
	end
	local usedParts, usedChildren, usedFields, usedListeners = {}, {}, {}, {}
	local occurrences: { [string]: number } = {}
	local orders: { [InstanceLike]: number } = {}
	local exposed
	local scope, submit = placement.scope, placement.submit == true
	local ctx: Context
	ctx = {
		id = element.id,
		actionsEnabled = driver.actionsEnabled,
		isSubmission = driver.isSubmission,
		canEditInput = function()
			return not element.pendingInput
		end,
		type = element.type,
		props = element.props,
		env = driver.env,
		theme = driver.theme,
		localState = node.localState,
		scope = scope,
		submit = submit,
		part = function(key, class, props, target)
			local instance = node.parts[key]
			if not instance or instance.ClassName ~= class then
				table.insert(previousParts, { key = key, original = instance })
				instance = driver.env.Instance.new(class)
				instance.Name = if key:sub(1, 1) == "\0" then class else key
				node.parts[key] = instance
			elseif custom and not changed[instance] then
				for _, name in customProperties do
					local readable, value = pcall(function()
						return instance[name]
					end)
					if readable then
						remember(instance, name, value)
					end
				end
			end
			usedParts[key] = true
			for name, value in props or {} do
				assign(instance, name, value)
			end
			if target and instance.Parent ~= target then
				assign(instance, "Parent", target)
			end
			return instance
		end,
		mount = function(slot, value, target, options)
			local container = target or node.root
			assert(container, "Mount children into an Instance")
			local childPlacement: Placement = if options and options.scopesForm
				then options
				else {
					scope = scope,
					submit = submit or (options and options.submit),
					flex = options and options.flex,
				}
			local function nextOrder(): number
				local value = (orders[container] or 0) + 10
				orders[container] = value
				return value
			end
			local function walk(item: any, path: string, nested: number, renderText: boolean)
				if pass.remaining <= 0 or nested > 192 then
					return
				end
				pass.remaining -= 1
				if Model.isElement(item) then
					local base = path .. "\0" .. item.id
					local occurrence = (occurrences[base] or 0) + 1
					occurrences[base] = occurrence
					local key = base .. "\0" .. tostring(occurrence)
					local child = node.children[key]
					usedChildren[key] = true
					node.children[key] =
						update(pass, child, item, container, nextOrder(), childPlacement, nested + 1)
				elseif
					renderText
					and (type(item) == "string" or type(item) == "number" or type(item) == "boolean")
				then
					local base = "\0text\0" .. path
					local occurrence = (occurrences[base] or 0) + 1
					occurrences[base] = occurrence
					local key = base .. "\0" .. occurrence
					local env, theme = ctx.env, ctx.theme
					local label = ctx.part(key, "TextLabel", {
						Text = tostring(item),
						TextColor3 = theme.text,
						TextSize = theme.textSize,
						FontFace = env.Font.fromEnum(theme.font),
						TextWrapped = true,
						TextXAlignment = env.Enum.TextXAlignment.Left,
						BackgroundTransparency = 1,
						BorderSizePixel = 0,
						Size = env.UDim2.new(1, 0, 0, 0),
						AutomaticSize = env.Enum.AutomaticSize.Y,
						LayoutOrder = nextOrder(),
					}, container)
					if childPlacement.flex then
						ctx.part(
							key .. "\0flex",
							"UIFlexItem",
							{ FlexMode = env.Enum.UIFlexMode.Fill },
							label
						)
					end
				elseif Model.isArray(item) then
					for _, child in item do
						walk(child, path, nested + 1, renderText)
					end
				elseif Model.isObject(item) then
					for _, key in Model.keys(item) do
						walk(item[key], path .. "." .. key, nested + 1, false)
					end
				end
			end
			afterDraw(function()
				walk(value, slot, depth, true)
			end)
		end,
		bind = function(key, options)
			local field: State.Field = {
				name = options.name or key,
				scope = scope,
				componentType = options.componentType or element.type:lower(),
				rules = options.rules or {},
				initial = if Model.isBinding(options.value) then nil else options.value,
				binding = if Model.isBinding(options.value) then options.value.name else nil,
			}
			local bound = node.bindings[key]
			if not bound or not Model.equal(bound.field, field) then
				table.insert(previousBindings, { key = key, original = bound })
				bound = { field = field, cleanup = driver.registerField(field) }
				node.bindings[key] = bound
			end
			usedFields[key] = true
			local active = bound.field
			return driver.readField(active),
				function(value)
					local slots = element.pendingSlots
					if not (if slots then slots[options.slot or key] else element.pendingInput) then
						driver.writeField(active, value)
					end
				end,
				driver.fieldError(active)
		end,
		dispatch = function(action, label, shouldSubmit, variant)
			return driver.dispatch(
				action,
				label,
				scope,
				if shouldSubmit == nil then submit else shouldSubmit,
				variant
			)
		end,
		onSubmit = function(instance, callback)
			afterDraw(function()
				driver.onSubmit(scope, instance, callback)
			end)
		end,
		submitForm = function()
			driver.submitForm(scope)
		end,
		expose = function(instance)
			exposed = instance
		end,
		listen = function(key, event, callback, activation)
			afterDraw(function()
				local listener = node.listeners[key]
				if listener and listener.signal ~= event then
					listener.connection:Disconnect()
					listener = nil
				end
				if not listener then
					local record: Listener = { signal = event, connection = nil, callback = callback }
					record.connection = event:Connect(function(...)
						if record.before then
							record.before()
							if not record.connection.Connected then
								return
							end
						end
						record.callback(...)
					end)
					listener = record
					node.listeners[key] = listener
				else
					listener.callback = callback
				end
				listener.before = if activation then driver.refreshActions else nil
				usedListeners[key] = true
			end)
		end,
		onCleanup = function(callback)
			if not node.root then
				table.insert(node.cleanups, callback)
			end
		end,
		focus = function(instance)
			table.insert(pass.focus, instance)
		end,
		modal = function(close)
			local overlay = ctx.part("ModalOverlay", "Frame", nil, driver.modalHost())
			driver.registerModal(overlay, close)
			return overlay
		end,
		invalidate = driver.invalidate,
	}
	local ok, root = pcall(function()
		local instance = driver.draw(element.type)(ctx)
		if
			instance
			and (typeof(instance) == "Instance" or type(instance) == "table")
			and type(instance.IsA) == "function"
			and instance:IsA("GuiObject")
		then
			for _, callback in queued do
				callback()
			end
		end
		return instance
	end)
	if
		not ok
		or not root
		or typeof(root) ~= "Instance" and type(root) ~= "table"
		or type(root.IsA) ~= "function"
		or not root:IsA("GuiObject")
	then
		for index = #changes, 1, -1 do
			local change = changes[index]
			pcall(function()
				if change.instance[change.name] ~= change.value then
					change.instance[change.name] = change.value
				end
			end)
		end
		for index = #previousParts, 1, -1 do
			local part = previousParts[index]
			if node.parts[part.key] ~= part.original then
				node.parts[part.key]:Destroy()
				node.parts[part.key] = part.original
			end
		end
		for index = #previousBindings, 1, -1 do
			local binding = previousBindings[index]
			if node.bindings[binding.key] ~= binding.original then
				node.bindings[binding.key].cleanup()
				node.bindings[binding.key] = binding.original
			end
		end
		for index = #node.cleanups, cleanupCount + 1, -1 do
			pcall(table.remove(node.cleanups, index))
		end
		for index = #pass.focus, focusCount + 1, -1 do
			pass.focus[index] = nil
		end
		if oldState then
			table.clear(node.localState)
			for key, value in oldState do
				node.localState[key] = value
			end
		end
		driver.report({
			source = "runtime",
			code = "render-error",
			statementId = element.id,
			component = element.type,
			message = if ok then "Component must return a GuiObject" else tostring(root),
		})
		root = node.root
		if root then
			retain(pass, node)
		else
			dispose(node)
			table.clear(node.parts)
			table.clear(node.children)
			table.clear(node.listeners)
			table.clear(node.bindings)
			table.clear(node.cleanups)
		end
		return node
	end
	for _, part in previousParts do
		if part.original then
			part.original:Destroy()
		end
	end
	for _, binding in previousBindings do
		if binding.original then
			binding.original.cleanup()
		end
	end
	node.element = element
	if node.root and node.root ~= root then
		node.root:Destroy()
	end
	node.root = root
	local first = exposed or root
	node.exposed = first
	first.Name = element.id
	first:SetAttribute("OpenUIComponent", element.type)
	if placement.flex then
		ctx.part("Flex", "UIFlexItem", { FlexMode = driver.env.Enum.UIFlexMode.Fill }, root)
	end
	if root.LayoutOrder ~= order then
		root.LayoutOrder = order
	end
	if root.Parent ~= parent then
		root.Parent = parent
	end
	-- Children populate the lookup during drawing. The parent wins when it shares a name.
	pass.instances[element.id] = first
	for key, stale in node.children do
		if not usedChildren[key] then
			dispose(stale)
			node.children[key] = nil
		end
	end
	for key, stale in node.parts do
		if not usedParts[key] then
			stale:Destroy()
			node.parts[key] = nil
		end
	end
	for key, stale in node.bindings do
		if not usedFields[key] then
			stale.cleanup()
			node.bindings[key] = nil
		end
	end
	for key, stale in node.listeners do
		if not usedListeners[key] then
			stale.connection:Disconnect()
			node.listeners[key] = nil
		end
	end
	return node
end

function Tree.reconcile(
	driver: Driver,
	entry: Entry?,
	root: Model.Element?,
	parent: InstanceLike,
	order: number?
): (Entry?, { [string]: InstanceLike }, { InstanceLike })
	local pass: Pass = { driver = driver, instances = {}, focus = {}, remaining = 10000 }
	if entry and not root then
		dispose(entry)
		entry = nil
	end
	if root then
		entry = update(pass, entry, root, parent, order or 10, {}, 0)
	end
	return entry, pass.instances, pass.focus
end

Tree.dispose = dispose

return Tree
