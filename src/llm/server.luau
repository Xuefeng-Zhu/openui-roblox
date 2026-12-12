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
	runService: any?,
	webStreamType: any?,
	players: any?,
	scheduler: any?,
	clock: (() -> number)?,
	mode: ("buffered" | "incremental" | "offline")?,
	baseURL: string?,
	relayURL: string?,
	model: string?,
	library: any?,
	getApiKey: (() -> any)?,
	getRelayToken: (() -> any)?,
	allowUnauthenticated: boolean?,
	replay: ((string, string?, any, Model.Value?) -> { string }?)?,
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
	transports: { Transport.Options },
	interval: number,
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
				local chunks = if replay then replay(payload.text, current, player, context) else nil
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
					if self.interval > 0 then
						self.scheduler.wait(self.interval)
					end
				end
				return nil
			end
			local issue
			for _, transport in self.transports do
				local retryable
				issue, retryable = Transport.stream(transport, body :: string, active, emit)
				if not retryable or not active() then
					break
				end
			end
			return issue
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
			local validation = Parser.new(self.request.library):parse(program)
			if not validation.root then
				local problem = validation.errors[1]
				local message = "The model did not return a renderable OpenUI view."
				if problem then
					message ..= if problem.component
						then string.format(" %s (%s).", problem.component, problem.message)
						else " " .. problem.message
				end
				reject("invalid_response", message)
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

local function bearer(getKey: (() -> any)?): any?
	if not getKey then
		return nil
	end
	local ok, value = pcall(function()
		local key = getKey()
		if type(key) == "string" then
			return if key ~= "" then "Bearer " .. key else nil
		end
		return if key then key:AddPrefix("Bearer ") else nil
	end)
	return if ok then value else nil
end

function Server.start(settings: Options): Server
	local scheduler = settings.scheduler or task
	local interval = settings.interval or 0.025
	local transports: { Transport.Options } = {}
	if settings.mode ~= "offline" then
		local relayOnly = settings.mode == "incremental" or not settings.baseURL
		local providerAuth = if not relayOnly then bearer(settings.getApiKey) else nil
		local relayURL = settings.relayURL
			or (if settings.mode == "incremental" then settings.baseURL else nil)
		local relayAuth = if relayURL and settings.mode ~= "buffered"
			then bearer(settings.getRelayToken or (if relayOnly then settings.getApiKey else nil))
			else nil
		local http = settings.httpService
		local function add(mode: string, url: string?, auth: any?, streamType: any?)
			if url and (auth or settings.allowUnauthenticated) then
				http = http or game:GetService("HttpService")
				table.insert(transports, {
					http = http,
					mode = mode,
					baseURL = url,
					authorization = auth,
					webStreamType = streamType,
					wait = scheduler.wait,
					spawn = scheduler.spawn,
					pollInterval = settings.pollInterval,
					interval = interval,
					maxBodyBytes = settings.maxBodyBytes or 2 * 1024 * 1024,
				})
			end
		end
		if not settings.mode and settings.baseURL and (providerAuth or settings.allowUnauthenticated) then
			local runService = settings.runService or (if game then game:GetService("RunService") else nil)
			-- Roblox blocks WebStreamClient outside Studio even when the method exists.
			if runService and runService:IsStudio() then
				http = http or game:GetService("HttpService")
				local streamType = Transport.webStreamType(http, settings.webStreamType)
				if streamType then
					add("direct", settings.baseURL, providerAuth, streamType)
				end
			end
		end
		if settings.mode ~= "buffered" then
			add("incremental", relayURL, relayAuth)
		end
		if settings.mode ~= "incremental" then
			add("buffered", settings.baseURL, providerAuth)
		end
	end
	local mode = if transports[1] then transports[1].mode else "offline"
	assert(
		mode ~= "offline" or settings.mode == "offline" or settings.replay,
		"Configure a live endpoint and credentials or an offline replay"
	)
	assert(mode == "offline" or settings.model, "Configure the live model")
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
		transports = transports,
		interval = interval,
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
