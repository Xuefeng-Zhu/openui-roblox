--!strict

local History = require("./history")
local Json = require("../lang/json")
local Model = require("../lang/model")
local Parser = require("../lang/parser")
local Render = require("../render")
local Request = require("./request")
local Source = require("../lang/source")
local Transport = require("./transport")

local Server = {}
Server.__index = Server

export type Tool = {
	kind: "query" | "mutation",
	description: string?,
	inputSchema: Model.Object?,
	outputSchema: Model.Object?,
	run: (any, Model.Object) -> Model.Value,
}
export type Options = {
	remotes: any,
	httpService: any?,
	players: any?,
	scheduler: any?,
	clock: (() -> number)?,
	mode: ("buffered" | "incremental" | "offline")?,
	baseURL: string?,
	relayURL: string?,
	model: string?,
	library: any?,
	getApiKey: (() -> any)?,
	allowUnauthenticated: boolean?,
	replay: ((string, string?, any) -> { string }?)?,
	tools: { [string]: Tool }?,
	promptOptions: Model.Object?,
	maxTokens: number?,
	timeout: number?,
	interval: number?,
	pollInterval: number?,
	maxInputBytes: number?,
	maxRequestBytes: number?,
	maxResponseBytes: number?,
	maxBodyBytes: number?,
	requestsPerMinute: number?,
	toolsPerMinute: number?,
	maxConcurrent: number?,
}
type Job = { id: string, timer: any }
type PlayerState = {
	history: History.History,
	programs: { [string]: string },
	order: { string },
	chat: { number },
	tools: { number },
	active: Job?,
	workers: number,
	toolJobs: { [string]: Job },
	toolWorkers: number,
}
type Data = {
	remotes: any,
	mode: string,
	transport: Transport.Options,
	request: Request.Options,
	settings: Options,
	scheduler: any,
	clock: () -> number,
	states: { [any]: PlayerState },
	connections: { any },
	workers: number,
	closed: boolean,
}
export type Server = typeof(setmetatable({} :: Data, Server))

local function take(timestamps: { number }, now: number, limit: number): boolean
	while timestamps[1] and timestamps[1] <= now - 60 do
		table.remove(timestamps, 1)
	end
	if #timestamps >= limit then
		return false
	end
	table.insert(timestamps, now)
	return true
end

local function validId(id: any): boolean
	return type(id) == "string" and #id <= 64 and id:match("^[%w_-]+$") ~= nil
end

local function fail(self: Server, player: any, id: string, kind: string, code: string, message: string)
	self.remotes.error:FireClient(player, id, kind, code, message)
end

local function clearTimer(self: Server, job: Job)
	local timer = job.timer
	job.timer = nil
	if timer then
		self.scheduler.cancel(timer)
	end
end

local function stateFor(self: Server, player: any): PlayerState
	local state = self.states[player]
	if not state then
		state = {
			history = History.new(),
			programs = {},
			order = {},
			chat = {},
			tools = {},
			active = nil,
			workers = 0,
			toolJobs = {},
			toolWorkers = 0,
		}
		self.states[player] = state
	end
	return state
end

local function runChat(self: Server, player: any, state: PlayerState, id: string, payload: any)
	local cap = self.settings.maxInputBytes or 12 * 1024
	if
		type(payload) ~= "table"
		or type(payload.text) ~= "string"
		or not payload.text:find("%S")
		or #payload.text > cap
		or utf8.len(payload.text) == nil
		or (payload.context ~= nil and (type(payload.context) ~= "string" or #payload.context + #payload.text > cap))
		or (payload.edit ~= nil and not validId(payload.edit))
	then
		fail(self, player, id, "chat", "invalid_request", "The message is empty, invalid, or too large.")
		return
	end
	if state.active then
		if state.active.id ~= id then
			fail(self, player, id, "chat", "busy", "A response is already in progress.")
		end
		return
	end
	if state.workers >= 2 or self.workers >= (self.settings.maxConcurrent or 12) then
		fail(self, player, id, "chat", "busy", "The server is busy. Try again shortly.")
		return
	end
	if not take(state.chat, self.clock(), self.settings.requestsPerMinute or 10) then
		fail(self, player, id, "chat", "rate_limit", "Too many messages. Try again in a minute.")
		return
	end
	local current = if payload.edit then state.programs[payload.edit] else nil
	if payload.edit and not current then
		fail(self, player, id, "chat", "edit_expired", "This view is too old to edit. Start a new response.")
		return
	end
	local context
	if payload.context then
		local ok, parsed = pcall(Json.decode, payload.context)
		if not ok then
			fail(self, player, id, "chat", "invalid_request", "Invalid action context.")
			return
		end
		context = parsed
	end
	local user = History.user(payload.text, context)
	local body = if self.mode ~= "offline"
		then Request.encode(
			self.request,
			state.history,
			user,
			current,
			self.settings.maxRequestBytes or 192 * 1024
		)
		else nil
	if self.mode ~= "offline" and not body then
		fail(
			self,
			player,
			id,
			"chat",
			"request_too_large",
			"The message and current view exceed the request limit."
		)
		return
	end
	local job: Job = { id = id, timer = nil }
	state.active = job
	state.workers += 1
	self.workers += 1
	local response = {}
	local total = 0
	local maximum = self.settings.maxResponseBytes or 64 * 1024
	local function active(): boolean
		return state.active == job and self.states[player] == state and not self.closed
	end
	local function reject(code: string, message: string)
		if active() then
			state.active = nil
			clearTimer(self, job)
			fail(self, player, id, "chat", code, message)
		end
	end
	local function emit(chunk: string): boolean
		if not active() then
			return false
		end
		total += #chunk
		if total > maximum then
			reject("response_too_large", "The model response exceeded the byte limit.")
			return false
		end
		if chunk ~= "" then
			table.insert(response, chunk)
			self.remotes.chunk:FireClient(player, id, chunk)
		end
		return true
	end
	job.timer = self.scheduler.delay(self.settings.timeout or 90, function()
		job.timer = nil
		reject("timeout", "The response timed out. Try again.")
	end)
	self.scheduler.spawn(function()
		local ok, issue = pcall(function(): Transport.Failure?
			if self.mode == "offline" then
				local replay = self.settings.replay
				local chunks = if replay then replay(payload.text, current, player) else nil
				if not chunks then
					return {
						code = "offline_unavailable",
						message = "No recording is available for this request.",
					}
				end
				for _, chunk in chunks do
					if not emit(chunk) then
						break
					end
					if self.transport.interval > 0 then
						self.scheduler.wait(self.transport.interval)
					end
				end
				return nil
			end
			return Transport.stream(self.transport, body :: string, active, emit)
		end)
		state.workers -= 1
		self.workers -= 1
		if not active() then
			return
		end
		if not ok then
			reject("server_error", "The server could not complete the request.")
		elseif issue then
			reject(issue.code, issue.message)
		elseif total == 0 then
			reject("empty_response", "The model returned an empty response.")
		else
			local source = Source.readMessage(table.concat(response)).content
			local program = if current
				then Parser.new(self.request.library):merge(current, source)
				else source
			if #program > maximum then
				reject("response_too_large", "The edited view exceeded the byte limit.")
				return
			end
			local validation = Parser.new(self.request.library)
			validation:pushProgram(program)
			if not validation:finishProgram().entry then
				reject("invalid_response", "The model did not return a renderable OpenUI view.")
				return
			end
			state.history:commit(user, source, current ~= nil)
			state.programs[id] = program
			if payload.edit then
				state.programs[payload.edit] = nil
				local index = table.find(state.order, payload.edit)
				if index then
					table.remove(state.order, index)
				end
			end
			table.insert(state.order, id)
			if #state.order > 12 then
				local expired = table.remove(state.order, 1) :: string
				state.programs[expired] = nil
			end
			state.active = nil
			clearTimer(self, job)
			self.remotes.done:FireClient(player, id, "chat")
		end
	end)
end

local function runTool(self: Server, player: any, state: PlayerState, id: string, payload: any)
	local tools = self.settings.tools or {}
	local cap = self.settings.maxInputBytes or 12 * 1024
	if
		type(payload) ~= "table"
		or type(payload.name) ~= "string"
		or #payload.name > 128
		or type(payload.args) ~= "string"
		or #payload.args > cap
	then
		fail(self, player, id, "tool", "invalid_tool", "Invalid tool request.")
		return
	end
	local tool = tools[payload.name]
	if not tool or tool.kind ~= payload.kind then
		fail(
			self,
			player,
			id,
			"tool",
			"unknown_tool",
			"This tool is unavailable for the requested operation."
		)
		return
	end
	if state.toolJobs[id] then
		return
	end
	if state.toolWorkers >= 8 or not take(state.tools, self.clock(), self.settings.toolsPerMinute or 60) then
		fail(self, player, id, "tool", "rate_limit", "Too many tool requests. Try again shortly.")
		return
	end
	local ok, args = pcall(Json.decode, payload.args)
	if not ok or not Model.isObject(args) then
		fail(self, player, id, "tool", "invalid_tool", "Tool arguments must be a JSON object.")
		return
	end
	local job: Job = { id = id, timer = nil }
	state.toolJobs[id] = job
	state.toolWorkers += 1
	job.timer = self.scheduler.delay(self.settings.timeout or 90, function()
		job.timer = nil
		state.toolJobs[id] = nil
		fail(self, player, id, "tool", "timeout", "The tool timed out.")
	end)
	self.scheduler.spawn(function()
		local success, result = pcall(function()
			return Json.encode(tool.run(player, args))
		end)
		state.toolWorkers -= 1
		if self.states[player] ~= state or state.toolJobs[id] ~= job then
			return
		end
		state.toolJobs[id] = nil
		clearTimer(self, job)
		if success and #result <= (self.settings.maxResponseBytes or 64 * 1024) then
			self.remotes.done:FireClient(player, id, "tool", result)
		else
			fail(self, player, id, "tool", "tool_error", "The tool could not complete the operation.")
		end
	end)
end

local function removePlayer(self: Server, player: any)
	local state = self.states[player]
	if state then
		self.states[player] = nil
		if state.active then
			clearTimer(self, state.active)
		end
		for _, job in state.toolJobs do
			clearTimer(self, job)
		end
	end
end

function Server.start(settings: Options): Server
	local mode = settings.mode or (if settings.relayURL then "incremental" else "buffered")
	local url = if mode == "incremental" then settings.relayURL or settings.baseURL else settings.baseURL
	local authorization
	if mode ~= "offline" and settings.getApiKey then
		local ok, key = pcall(settings.getApiKey)
		if ok and key ~= nil then
			if type(key) == "string" then
				authorization = if key ~= "" then "Bearer " .. key else nil
			else
				authorization = key:AddPrefix("Bearer ")
			end
		end
	end
	if mode ~= "offline" and not authorization and not settings.allowUnauthenticated then
		assert(settings.replay, "Configure a server API key or an offline replay")
		mode = "offline"
	end
	assert(mode == "offline" or (url and settings.model), "Configure the live endpoint and model")
	local scheduler = settings.scheduler or task
	local descriptions = {}
	for _, name in Model.keys(settings.tools or {}) do
		local tool = (settings.tools :: { [string]: Tool })[name]
		table.insert(
			descriptions,
			Model.object({
				name = name,
				description = (if tool.kind == "query" then "Read (Query). " else "Write (Mutation). ")
					.. (tool.description or ""),
				inputSchema = tool.inputSchema,
				outputSchema = tool.outputSchema,
			})
		)
	end
	local remotes = settings.remotes
	local self: Server = setmetatable({
		settings = settings,
		remotes = remotes,
		mode = mode,
		scheduler = scheduler,
		clock = settings.clock or os.clock,
		request = {
			model = settings.model or "",
			library = Render.getLibrary(settings.library),
			tools = descriptions,
			promptOptions = settings.promptOptions,
			maxTokens = settings.maxTokens,
		},
		transport = {
			http = if mode == "offline" then nil else settings.httpService or game:GetService("HttpService"),
			mode = mode,
			baseURL = url or "",
			authorization = authorization,
			wait = scheduler.wait,
			spawn = scheduler.spawn,
			pollInterval = settings.pollInterval,
			interval = settings.interval or 0.025,
			maxBodyBytes = settings.maxBodyBytes or 2 * 1024 * 1024,
		},
		states = {},
		connections = {},
		workers = 0,
		closed = false,
	}, Server)
	if remotes.folder then
		remotes.folder:SetAttribute("Mode", mode)
	end
	table.insert(
		self.connections,
		remotes.request.OnServerEvent:Connect(function(player, kind, id, payload)
			if self.closed or not validId(id) or (kind ~= "chat" and kind ~= "tool") then
				return
			end
			local state = stateFor(self, player)
			if kind == "chat" then
				runChat(self, player, state, id, payload)
			else
				runTool(self, player, state, id, payload)
			end
		end)
	)
	table.insert(
		self.connections,
		remotes.cancel.OnServerEvent:Connect(function(player, id)
			local state = self.states[player]
			local job = if state then state.active else nil
			if job and job.id == id then
				state.active = nil
				clearTimer(self, job)
			end
		end)
	)
	local players = settings.players or (if settings.scheduler then nil else game:GetService("Players"))
	if players then
		table.insert(
			self.connections,
			players.PlayerRemoving:Connect(function(player)
				removePlayer(self, player)
			end)
		)
	end
	return self
end

function Server.destroy(self: Server)
	self.closed = true
	for _, connection in self.connections do
		connection:Disconnect()
	end
	table.clear(self.connections)
	for player in self.states do
		removePlayer(self, player)
	end
end

return Server
