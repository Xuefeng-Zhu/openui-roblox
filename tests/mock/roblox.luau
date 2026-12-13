--!strict

local Signal = require("../../src/render/signal")
local roblox = require("@lune/roblox")
local luneTask = require("@lune/task")

local Mock = {}
local methods = {}
local events = {
	Activated = true,
	FocusLost = true,
	Focused = true,
	MouseButton1Click = true,
	Destroying = true,
	ChildAdded = true,
	ChildRemoved = true,
	InputBegan = true,
	InputChanged = true,
	InputEnded = true,
}
local reflection = roblox.getReflectionDatabase()
local classes = {}
local function classInfo(name: string)
	local known = classes[name]
	if known then
		return known
	end
	local properties, ancestors = { Parent = true }, {}
	local class = assert(reflection:GetClass(name), "Unknown Roblox class " .. name)
	while class do
		ancestors[class.Name] = true
		for property in class.Properties do
			properties[property] = true
		end
		class = if class.Superclass then reflection:GetClass(class.Superclass) else nil
	end
	known = { properties = properties, ancestors = ancestors }
	classes[name] = known
	return known
end

local mt = {}
function mt.__index(self: any, key: string): any
	if methods[key] then
		return methods[key]
	elseif key == "Changed" or events[key] then
		if not self._signals[key] then
			self._signals[key] = Signal.new()
		end
		return self._signals[key]
	end
	local value = self._props[key]
	if value ~= nil then
		return value
	end
	return methods.FindFirstChild(self, key)
end

function mt.__newindex(self: any, key: string, value: any)
	if not self._class.properties[key] then
		error(self.ClassName .. " has no property " .. key, 2)
	end
	local old = self._props[key]
	if old == value then
		return
	end
	assert(not self._destroyed or key ~= "Parent" or value == nil, "Cannot parent a destroyed Instance")
	self._props[key] = value
	if key == "Parent" then
		if old then
			table.remove(old._children, assert(table.find(old._children, self)))
			old.ChildRemoved:Fire(self)
		end
		if value then
			table.insert(value._children, self)
			value.ChildAdded:Fire(self)
		end
	end
	local signal = self._changes[key]
	if signal then
		signal:Fire()
	end
	if self._signals.Changed then
		self._signals.Changed:Fire(key)
	end
end

function methods.GetChildren(self: any): { any }
	return table.clone(self._children)
end

function methods.GetDescendants(self: any): { any }
	local result = {}
	local function visit(parent: any)
		for _, child in parent._children do
			table.insert(result, child)
			visit(child)
		end
	end
	visit(self)
	return result
end

function methods.FindFirstChild(self: any, name: string, recursive: boolean?): any
	for _, child in if recursive then methods.GetDescendants(self) else self._children do
		if child.Name == name then
			return child
		end
	end
	return nil
end

function methods.FindFirstChildOfClass(self: any, class: string): any
	for _, child in self._children do
		if child.ClassName == class then
			return child
		end
	end
	return nil
end

function methods.IsA(self: any, class: string): boolean
	return self._class.ancestors[class] == true
end

function methods.IsDescendantOf(self: any, ancestor: any): boolean
	local parent = self.Parent
	while parent do
		if parent == ancestor then
			return true
		end
		parent = parent.Parent
	end
	return false
end

function methods.GetPropertyChangedSignal(self: any, key: string): Signal.Signal
	if not self._changes[key] then
		self._changes[key] = Signal.new()
	end
	return self._changes[key]
end

function methods.SetAttribute(self: any, key: string, value: any)
	self._attributes[key] = value
end

function methods.GetAttribute(self: any, key: string): any
	return self._attributes[key]
end

function methods.Destroy(self: any)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self.Destroying:Fire()
	self.Parent = nil
	for _, child in methods.GetChildren(self) do
		methods.Destroy(child)
	end
	for _, set in { self._signals, self._changes } do
		for _, signal in set do
			signal:Destroy()
		end
	end
end

function methods.IsFocused(self: any): boolean
	return self._focused
end

function methods.CaptureFocus(self: any)
	self._focused = true
	self.Focused:Fire()
end

function methods.ReleaseFocus(self: any, enterPressed: boolean?)
	self._focused = false
	self.FocusLost:Fire(enterPressed == true)
end

local function udim(scale: number?, offset: number?): any
	return { Scale = scale or 0, Offset = offset or 0 }
end
local function udim2(xs: number?, xo: number?, ys: number?, yo: number?): any
	return { X = udim(xs, xo), Y = udim(ys, yo) }
end
local function vector2(x: number?, y: number?): any
	return { X = x or 0, Y = y or 0 }
end
local function color3(r: number?, g: number?, b: number?): any
	return { R = r or 0, G = g or 0, B = b or 0 }
end
local function fromRGB(r: number, g: number, b: number): any
	return color3(r / 255, g / 255, b / 255)
end
local Enum = setmetatable({}, {
	__index = function(self, name: string)
		local category = setmetatable({}, {
			__index = function(items, item: string)
				-- Cache real members so keys such as pressed KeyCodes have stable identity.
				local value = assert(roblox.Enum[name][item], "Unknown enum " .. name .. "." .. item)
				rawset(items, item, value)
				return value
			end,
		})
		rawset(self, name, category)
		return category
	end,
})

function Mock.new(): any
	local callbacks: { [number]: () -> () } = {}
	local timers: { [number]: { at: number, callback: () -> () } } = {}
	local clock, nextId = 0, 0
	local env: any = {
		Enum = Enum,
		UDim = { new = udim },
		UDim2 = {
			new = udim2,
			fromOffset = function(x, y)
				return udim2(0, x, 0, y)
			end,
			fromScale = function(x, y)
				return udim2(x, 0, y, 0)
			end,
		},
		Vector2 = { new = vector2 },
		Color3 = { new = color3, fromRGB = fromRGB },
		Font = {
			fromEnum = function(value)
				return { Family = value.Name }
			end,
		},
		TweenInfo = {
			new = function(time)
				return { Time = time }
			end,
		},
		ColorSequence = {
			new = function(a, b)
				return { a, b or a }
			end,
		},
	}
	env.GuiService = {
		Select = function(self, ancestor)
			local selected
			for _, child in ancestor:GetDescendants() do
				if child:IsA("GuiObject") and child.Selectable and child.Visible then
					if not selected or (child.SelectionOrder or 0) < (selected.SelectionOrder or 0) then
						selected = child
					end
				end
			end
			self.SelectedObject = selected
		end,
	}
	local focusedBox
	local selectionChanged = Signal.new()
	local selection
	local gui = env.GuiService
	function gui:GetPropertyChangedSignal(name)
		assert(name == "SelectedObject")
		return selectionChanged
	end
	env.GuiService = setmetatable(gui, {
		__index = function(_, key)
			if key == "SelectedObject" then
				return selection
			end
		end,
		__newindex = function(self, key, value)
			if key == "SelectedObject" then
				if selection ~= value then
					selection = value
					selectionChanged:Fire()
				end
			else
				rawset(self, key, value)
			end
		end,
	})
	env.UserInputService = {
		InputBegan = Signal.new(),
		InputChanged = Signal.new(),
		InputEnded = Signal.new(),
		WindowFocusReleased = Signal.new(),
		TextBoxFocused = Signal.new(),
		GetFocusedTextBox = function()
			return focusedBox
		end,
		IsKeyDown = function(self, key)
			return self.pressed and self.pressed[key] == true
		end,
	}
	env.Instance = {
		new = function(class: string)
			local info = classInfo(class)
			local props = {
				ClassName = class,
				Name = class,
				Visible = true,
				LayoutOrder = 0,
				ZIndex = 1,
				Rotation = 0,
				BackgroundTransparency = 0,
				BackgroundColor3 = color3(1, 1, 1),
				TextColor3 = color3(),
				Text = "",
				TextSize = 14,
				TextTransparency = 0,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Center,
				AutomaticSize = Enum.AutomaticSize.None,
				Size = udim2(0, 100, 0, 100),
				Position = udim2(),
				AbsoluteSize = vector2(768, 600),
				AbsolutePosition = vector2(),
				AnchorPoint = vector2(),
				Enabled = true,
				DisplayOrder = 0,
			}
			for name in props do
				if not info.properties[name] then
					props[name] = nil
				end
			end
			local instance = setmetatable({
				_class = info,
				_props = props,
				_children = {},
				_signals = {},
				_changes = {},
				_attributes = {},
				_destroyed = false,
				_focused = false,
			}, mt)
			if class == "TextBox" then
				instance.Focused:Connect(function()
					if focusedBox and focusedBox ~= instance then
						focusedBox:ReleaseFocus()
					end
					focusedBox = instance
					env.UserInputService.TextBoxFocused:Fire(instance)
				end)
				local function clearFocus()
					if focusedBox == instance then
						focusedBox = nil
					end
				end
				instance.FocusLost:Connect(clearFocus)
				instance.Destroying:Connect(clearFocus)
			end
			return instance
		end,
	}
	env.TextService = {
		GetTextSize = function(_, value: string, size: number, _, bounds: any)
			local longest, height = 0, 0
			for line in (value .. "\n"):gmatch("(.-)\n") do
				local width = (utf8.len(line) or #line) * size * 0.54
				longest = math.max(longest, math.min(width, bounds.X))
				height += math.max(1, math.ceil(width / math.max(1, bounds.X))) * size * 1.22
			end
			return vector2(math.ceil(longest), math.ceil(height))
		end,
	}
	env.schedule = function(callback: () -> ())
		nextId += 1
		local ticket = nextId
		callbacks[ticket] = callback
		return function()
			callbacks[ticket] = nil
		end
	end
	local function delay(seconds: number, callback: () -> ())
		nextId += 1
		local ticket = nextId
		timers[ticket] = { at = clock + seconds, callback = callback }
		return function()
			timers[ticket] = nil
		end
	end
	env.task = {
		delay = delay,
		cancel = function(cancel)
			cancel()
		end,
		spawn = function(callback, ...)
			return luneTask.spawn(callback, ...)
		end,
		defer = env.schedule,
	}
	env.toolScheduler = {
		spawn = function(callback)
			coroutine.wrap(callback)()
		end,
		delay = delay,
	}
	env.tick = function(seconds: number?)
		clock += seconds or 1 / 60
		local due = {}
		for ticket, timer in timers do
			if timer.at <= clock then
				table.insert(due, ticket)
			end
		end
		table.sort(due)
		for _, ticket in due do
			local timer = timers[ticket]
			timers[ticket] = nil
			if timer then
				timer.callback()
			end
		end
		local frame = callbacks
		callbacks = {}
		local order = {}
		for ticket in frame do
			table.insert(order, ticket)
		end
		table.sort(order)
		for _, ticket in order do
			frame[ticket]()
		end
	end
	return env
end

function Mock.click(instance: any)
	assert(
		instance:IsA("GuiButton") and instance.Visible and instance.Interactable ~= false,
		"Expected an enabled visible button"
	)
	instance.Activated:Fire()
	instance.MouseButton1Click:Fire()
end

function Mock.typeText(instance: any, value: string, enter: boolean?)
	assert(instance:IsA("TextBox"), "Expected a TextBox")
	instance:CaptureFocus()
	instance.Text = value
	instance:ReleaseFocus(enter)
end

return Mock
