--!strict

local Actions = require("../lang/actions")
local Environment = require("../render/environment")
local Json = require("../lang/json")
local Model = require("../lang/model")
local Render = require("../render")
local Theme = require("../render/theme")

local Chat = {}
Chat.__index = Chat
local sequence = 0

export type Options = {
	remotes: any,
	viewOptions: Render.Options?,
	title: string?,
	timeout: number?,
	maxMessages: number?,
	onDiagnostics: (({ Model.Diagnostic }) -> ())?,
}
export type SendOptions = { edit: boolean?, context: Model.Value? }
type Reply = { view: Render.View, frame: any, id: string? }
type FollowUp = { event: Actions.Event, reply: Reply }
type Turn = {
	id: string,
	text: string,
	context: string?,
	target: Reply?,
	reply: Reply,
	chunks: { string },
	timer: any,
}
type ToolCall = { result: string?, issue: string?, settled: boolean, thread: thread?, timer: any }
type Data = {
	env: Environment.Environment,
	settings: Options,
	remotes: any,
	root: any,
	list: any,
	messages: any,
	layout: any,
	input: any,
	sendButton: any,
	stopButton: any,
	modeLabel: any,
	editButton: any,
	errorBanner: any,
	errorLabel: any,
	retryButton: any,
	theme: any,
	views: { Reply },
	rows: { any },
	lastReply: Reply?,
	editing: boolean,
	active: Turn?,
	failed: Turn?,
	followUps: { FollowUp },
	toolCalls: { [string]: ToolCall },
	connections: { any },
	closed: boolean,
}
export type Chat = typeof(setmetatable({} :: Data, Chat))

local modeNames = {
	offline = "OFFLINE REPLAY",
	buffered = "LIVE · BUFFERED PLAYBACK",
	incremental = "LIVE · INCREMENTAL STREAMING",
	direct = "LIVE · DIRECT STREAMING (AUTO)",
}

local function nextId(): string
	sequence += 1
	return tostring(sequence)
end

local function create(
	env: Environment.Environment,
	class: string,
	parent: any,
	properties: { [string]: any }
): any
	local node = env.Instance.new(class)
	for key, value in properties do
		node[key] = value
	end
	node.Parent = parent
	return node
end

local function text(
	env: Environment.Environment,
	theme: any,
	class: string,
	parent: any,
	properties: { [string]: any }
): any
	local style = {
		BorderSizePixel = 0,
		BackgroundTransparency = if class == "TextLabel" then 1 else 0,
		Font = if class == "TextButton" then theme.boldFont else theme.font,
		TextColor3 = theme.text,
		TextSize = theme.textSize,
		TextWrapped = true,
		TextXAlignment = if class == "TextButton"
			then env.Enum.TextXAlignment.Center
			else env.Enum.TextXAlignment.Left,
	}
	for key, value in properties do
		style[key] = value
	end
	return create(env, class, parent, style)
end

local function controls(self: Chat, message: string?)
	local busy = self.active ~= nil
	local edits = self.editing and self.lastReply ~= nil
	self.input.TextEditable = not busy
	self.sendButton.Active = not busy
	self.sendButton.Visible = not busy
	self.stopButton.Visible = busy
	self.editButton.Visible = self.lastReply ~= nil
	self.editButton.Text = if edits then "Edit last" else "New view"
	self.input.PlaceholderText = if edits then "Describe a change" else "Describe a view"
	self.errorBanner.Visible = message ~= nil
	self.errorLabel.Text = message or ""
	self.retryButton.Visible = self.failed ~= nil
	self.list.Size = self.env.UDim2.new(1, 0, 1, if message then -128 else -86)
end

local function scroll(self: Chat)
	local canvas, window = self.list.AbsoluteCanvasSize, self.list.AbsoluteWindowSize
	if canvas and window then
		self.list.CanvasPosition = self.env.Vector2.new(0, math.max(0, canvas.Y - window.Y))
	end
end

local function row(self: Chat, name: string): any
	local env = self.env
	local frame = create(env, "Frame", self.messages, {
		Name = name,
		LayoutOrder = sequence * 2,
		Size = env.UDim2.new(1, 0, 0, 0),
		AutomaticSize = env.Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	})
	table.insert(self.rows, frame)
	return frame
end

local function trimRows(self: Chat)
	local limit = math.max(2, self.settings.maxMessages or 24)
	while #self.rows > limit do
		local evict
		for index, frame in self.rows do
			if
				(not self.active or frame ~= self.active.reply.frame)
				and (not self.lastReply or frame ~= self.lastReply.frame)
			then
				evict = index
				break
			end
		end
		if not evict then
			break
		end
		local removed = table.remove(self.rows, evict)
		for index, reply in self.views do
			if reply.frame == removed then
				reply.view:destroy()
				table.remove(self.views, index)
				break
			end
		end
		removed:Destroy()
	end
end

local function settleTool(self: Chat, id: string, result: string?, issue: string?)
	local call = self.toolCalls[id]
	if not call then
		return
	end
	self.toolCalls[id] = nil
	if call.timer then
		self.env.task.cancel(call.timer)
	end
	call.result, call.issue, call.settled = result, issue, true
	if call.thread then
		self.env.task.spawn(call.thread)
	end
end

local function invokeTool(self: Chat, name: string, args: Model.Object, kind: string): Model.Value
	assert(not self.closed, "The chat panel was closed.")
	local encoded = Json.encode(args)
	local id = nextId()
	local call: ToolCall = { settled = false, timer = nil }
	self.toolCalls[id] = call
	call.timer = self.env.task.delay(self.settings.timeout or 100, function()
		call.timer = nil
		settleTool(self, id, nil, "The tool request timed out.")
	end)
	self.remotes.request:FireServer("tool", id, { name = name, args = encoded, kind = kind })
	if not call.settled then
		call.thread = coroutine.running()
		coroutine.yield()
	end
	if call.issue then
		error(call.issue, 0)
	end
	return Json.decode(call.result :: string)
end

function Chat._sendFollowUps(self: Chat)
	while not self.closed and not self.active and #self.followUps > 0 do
		local followUp = table.remove(self.followUps, 1) :: FollowUp
		local event, reply = followUp.event, followUp.reply
		local context = event.params.context
		local edit = reply.id
			and table.find(self.views, reply)
			and (type(context) ~= "table" or context.edit ~= false)
		self:_send(
			event.humanFriendlyMessage,
			Model.object({ action = context, form = event.formName, values = event.formState }),
			if edit then reply else nil
		)
	end
end

local function replyFor(self: Chat): Reply
	local frame = row(self, "AssistantMessage")
	frame.LayoutOrder += 1
	local options = table.clone(self.settings.viewOptions or {}) :: Render.Options
	local hostAction = options.onAction
	options.env, options.embedded = self.env, true
	local tools = table.clone(options.tools or {})
	tools.remote = function(name, args, kind)
		return invokeTool(self, name, args, kind)
	end
	options.tools = tools
	options.onAction = nil
	local view = Render.mount(frame, options)
	local reply = { view = view, frame = frame, id = nil } :: Reply
	if hostAction then
		view.action:Connect(hostAction)
	end
	view._onActionComplete = function(events)
		for _, event in events do
			if event.type == "continue_conversation" then
				table.insert(self.followUps, { event = event, reply = reply })
			end
		end
		self:_sendFollowUps()
	end
	if self.settings.onDiagnostics then
		view.errors:Connect(self.settings.onDiagnostics)
	end
	table.insert(self.views, reply)
	return reply
end

local function sendTurn(self: Chat, turn: Turn)
	self.active, self.failed = turn, nil
	if turn.target then
		turn.target.view:_pauseForEdit(true)
	end
	controls(self)
	turn.timer = self.env.task.delay(self.settings.timeout or 100, function()
		turn.timer = nil
		if self.active == turn then
			self.remotes.cancel:FireServer(turn.id)
			self:_failure(turn, "The server did not respond in time.")
		end
	end)
	self.remotes.request:FireServer("chat", turn.id, {
		text = turn.text,
		context = turn.context,
		edit = if turn.target then turn.target.id else nil,
	})
end

local function clearActive(self: Chat, turn: Turn)
	self.active = nil
	if turn.target and not self.closed then
		turn.target.view:_pauseForEdit(false)
	end
	if turn.timer then
		self.env.task.cancel(turn.timer)
		turn.timer = nil
	end
end

function Chat._failure(self: Chat, turn: Turn, message: string, invalidResponse: boolean?)
	clearActive(self, turn)
	if not turn.target then
		if invalidResponse then
			turn.reply.view:reset()
		else
			-- Present pending text without enabling actions or starting tools.
			turn.reply.view:_flush()
		end
	end
	self.failed = turn
	controls(self, message)
	scroll(self)
end

function Chat._send(self: Chat, value: string, context: Model.Value?, target: Reply?): boolean
	if self.closed or self.active or not value:find("%S") then
		return false
	end
	local encoded
	if context ~= nil then
		local ok, result = pcall(Json.encode, context)
		if not ok then
			controls(self, "The action context could not be sent.")
			return false
		end
		encoded = result
	end
	local id = nextId()
	local env = self.env
	local bubble = row(self, "UserMessage")
	bubble.BackgroundTransparency = 0
	bubble.BackgroundColor3 = self.theme.raised
	create(env, "UIPadding", bubble, {
		PaddingLeft = env.UDim.new(0, 10),
		PaddingRight = env.UDim.new(0, 10),
		PaddingTop = env.UDim.new(0, 7),
		PaddingBottom = env.UDim.new(0, 7),
	})
	text(env, self.theme, "TextLabel", bubble, {
		Size = env.UDim2.new(1, 0, 0, 18),
		AutomaticSize = env.Enum.AutomaticSize.Y,
		Text = value,
	})
	local reply = target or replyFor(self)
	sendTurn(
		self,
		{ id = id, text = value, context = encoded, target = target, reply = reply, chunks = {}, timer = nil }
	)
	trimRows(self)
	scroll(self)
	return true
end

function Chat.send(self: Chat, value: string, options: SendOptions?): boolean
	local edit = if options and options.edit ~= nil then options.edit else self.editing
	return self:_send(value, if options then options.context else nil, if edit then self.lastReply else nil)
end

function Chat.retry(self: Chat): boolean
	local turn = self.failed
	if self.closed or self.active or not turn then
		return false
	end
	if not turn.target then
		turn.reply.view:reset()
	end
	turn.id = nextId()
	table.clear(turn.chunks)
	sendTurn(self, turn)
	return true
end

function Chat.stop(self: Chat): boolean
	local turn = self.active
	if not turn then
		return false
	end
	self.remotes.cancel:FireServer(turn.id)
	self:_failure(turn, "Response stopped.")
	return true
end

function Chat.mount(parent: any, settings: Options): Chat
	local env = (settings.viewOptions and settings.viewOptions.env) or Environment()
	local theme = Theme(env, if settings.viewOptions then settings.viewOptions.theme else nil)
	local remotes = settings.remotes
	local root = create(env, "Frame", parent, {
		Name = "OpenUIChat",
		Size = env.UDim2.fromScale(1, 1),
		BackgroundColor3 = theme.background,
		BorderSizePixel = 0,
	})
	text(env, theme, "TextLabel", root, {
		Position = env.UDim2.fromOffset(12, 0),
		Size = env.UDim2.new(0.55, -12, 0, 34),
		Text = settings.title or "OpenUI Chat",
		Font = theme.boldFont,
	})
	local modeLabel = text(env, theme, "TextLabel", root, {
		Name = "TransportMode",
		Position = env.UDim2.fromScale(0.55, 0),
		Size = env.UDim2.new(0.45, -12, 0, 34),
		TextXAlignment = env.Enum.TextXAlignment.Right,
		TextSize = 12,
		Font = theme.boldFont,
		TextColor3 = theme.accent,
	})
	local list = create(env, "ScrollingFrame", root, {
		Name = "Messages",
		Position = env.UDim2.fromOffset(0, 34),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = env.UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = env.Enum.AutomaticSize.Y,
		ScrollingDirection = env.Enum.ScrollingDirection.Y,
		ScrollBarThickness = 5,
	})
	local messages = create(env, "Frame", list, {
		Position = env.UDim2.fromOffset(12, 0),
		Size = env.UDim2.new(1, -29, 0, 0),
		AutomaticSize = env.Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	})
	local layout = create(env, "UIListLayout", messages, {
		SortOrder = env.Enum.SortOrder.LayoutOrder,
		Padding = env.UDim.new(0, 7),
	})
	local input = text(env, theme, "TextBox", root, {
		Name = "Message",
		Position = env.UDim2.new(0, 12, 1, -43),
		Size = env.UDim2.new(1, -187, 0, 34),
		Text = "",
		BackgroundColor3 = theme.surface,
		PlaceholderColor3 = theme.muted,
		ClearTextOnFocus = false,
	})
	local editButton = text(env, theme, "TextButton", root, {
		Name = "EditMode",
		Position = env.UDim2.new(1, -168, 1, -43),
		Size = env.UDim2.fromOffset(83, 34),
		BackgroundColor3 = theme.raised,
	})
	local function composerButton(name: string, background: any, foreground: any): any
		return text(env, theme, "TextButton", root, {
			Name = name,
			Text = name,
			Position = env.UDim2.new(1, -78, 1, -43),
			Size = env.UDim2.fromOffset(66, 34),
			BackgroundColor3 = background,
			TextColor3 = foreground,
		})
	end
	local errorBanner = create(env, "Frame", root, {
		Name = "RequestError",
		Position = env.UDim2.new(0, 12, 1, -85),
		Size = env.UDim2.new(1, -24, 0, 34),
		BorderSizePixel = 0,
		BackgroundColor3 = theme.raised,
	})
	local errorLabel = text(env, theme, "TextLabel", errorBanner, {
		Position = env.UDim2.fromOffset(7, 0),
		Size = env.UDim2.new(1, -79, 1, 0),
		TextColor3 = theme.danger,
	})
	local retryButton = text(env, theme, "TextButton", errorBanner, {
		Name = "Retry",
		Text = "Retry",
		Position = env.UDim2.new(1, -65, 0, 2),
		Size = env.UDim2.fromOffset(63, 30),
		BackgroundColor3 = theme.surface,
	})
	local self: Chat = setmetatable({
		env = env,
		settings = settings,
		remotes = remotes,
		root = root,
		list = list,
		messages = messages,
		layout = layout,
		input = input,
		editButton = editButton,
		modeLabel = modeLabel,
		errorBanner = errorBanner,
		errorLabel = errorLabel,
		retryButton = retryButton,
		theme = theme,
		sendButton = composerButton("Send", theme.accent, theme.onAccent),
		stopButton = composerButton("Stop", theme.raised, theme.danger),
		views = {},
		rows = {},
		editing = true,
		followUps = {},
		toolCalls = {},
		connections = {},
		closed = false,
	}, Chat)
	local function connect(signal: any, callback: (...any) -> ())
		table.insert(self.connections, signal:Connect(callback))
	end
	local function updateMode()
		local mode = if remotes.folder then remotes.folder:GetAttribute("Mode") else remotes.mode
		modeLabel.Text = modeNames[mode] or "Connecting…"
		modeLabel.TextColor3 = if mode == "offline" then theme.warning else theme.accent
	end
	updateMode()
	if remotes.folder then
		connect(remotes.folder:GetAttributeChangedSignal("Mode"), updateMode)
	end
	local function submit()
		if self:send(input.Text) then
			input.Text = ""
		end
	end
	connect(self.sendButton.Activated, submit)
	connect(input.FocusLost, function(enter: boolean)
		if enter then
			submit()
		end
	end)
	connect(self.stopButton.Activated, function()
		self:stop()
	end)
	connect(retryButton.Activated, function()
		self:retry()
	end)
	connect(editButton.Activated, function()
		self.editing = not self.editing
		controls(self, if self.errorBanner.Visible then self.errorLabel.Text else nil)
	end)
	connect(list:GetPropertyChangedSignal("AbsoluteCanvasSize"), function()
		scroll(self)
	end)
	connect(remotes.chunk.OnClientEvent, function(id, chunk)
		local turn = self.active
		if turn and turn.id == id then
			if turn.target then
				table.insert(turn.chunks, chunk)
			else
				turn.reply.view:push(chunk)
			end
		end
	end)
	connect(remotes.done.OnClientEvent, function(id, kind, result)
		if kind == "tool" then
			settleTool(self, id, result)
			return
		end
		local turn = self.active
		if turn and turn.id == id then
			if turn.target then
				turn.reply.view:edit(table.concat(turn.chunks))
			else
				turn.reply.view:finish()
			end
			turn.reply.id = id
			self.lastReply = turn.reply
			clearActive(self, turn)
			controls(self)
			scroll(self)
			self:_sendFollowUps()
		end
	end)
	connect(remotes.error.OnClientEvent, function(id, kind, code, message)
		if kind == "tool" then
			settleTool(self, id, nil, message)
			return
		end
		local turn = self.active
		if turn and turn.id == id then
			self:_failure(turn, message, code == "invalid_response")
		end
	end)
	connect(root.Destroying, function()
		self:destroy(true)
	end)
	controls(self)
	return self
end

function Chat.destroy(self: Chat, rootDestroying: boolean?)
	if self.closed then
		return
	end
	self.closed = true
	table.clear(self.followUps)
	if self.active then
		self.remotes.cancel:FireServer(self.active.id)
		clearActive(self, self.active)
	end
	for _, connection in self.connections do
		connection:Disconnect()
	end
	for _, reply in self.views do
		reply.view:destroy()
	end
	for id in self.toolCalls do
		settleTool(self, id, nil, "The chat panel was closed.")
	end
	if not rootDestroying then
		self.root:Destroy()
	end
end

return Chat
