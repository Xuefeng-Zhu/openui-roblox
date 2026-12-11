--!strict

local Json = require("../lang/json")
local Model = require("../lang/model")

local SSE = {}
SSE.__index = SSE

export type Event = { kind: "delta" | "done" | "error", text: string?, code: string? }
type Data = {
	tail: string,
	lines: { string },
	eventBytes: number,
	maxEventBytes: number,
	skipLF: boolean,
	firstLine: boolean,
	stopped: boolean,
	finished: boolean,
}
export type Decoder = typeof(setmetatable({} :: Data, SSE))

function SSE.new(maxEventBytes: number?): Decoder
	return setmetatable({
		tail = "",
		lines = {},
		eventBytes = 0,
		maxEventBytes = maxEventBytes or 128 * 1024,
		skipLF = false,
		firstLine = true,
		stopped = false,
		finished = false,
	}, SSE)
end

local function terminal(self: Decoder, events: { Event }, code: string?, message: string?)
	self.finished = true
	table.insert(events, if code then { kind = "error", code = code, text = message } else { kind = "done" })
end

local function dispatch(self: Decoder, events: { Event })
	if #self.lines == 0 then
		return
	end
	local data = table.concat(self.lines, "\n")
	table.clear(self.lines)
	self.eventBytes = 0
	local trimmed = data:match("^%s*(.-)%s*$")
	if trimmed == "[DONE]" then
		terminal(self, events)
		return
	elseif trimmed == "" then
		return
	end

	local ok, payload = pcall(Json.decode, data)
	if not ok or type(payload) ~= "table" then
		terminal(self, events, "invalid_stream", "Invalid Chat Completions event.")
		return
	elseif not Model.isNull(payload.error) then
		local providerError = payload.error
		local message = if type(providerError) == "table" then providerError.message else providerError
		terminal(
			self,
			events,
			"provider_error",
			if type(message) == "string" then message:sub(1, 512) else nil
		)
		return
	end

	local choices = payload.choices
	if type(choices) ~= "table" then
		return
	end
	for _, choice in choices do
		if type(choice) == "table" and (choice.index == 0 or choice.index == nil) then
			local delta = choice.delta
			local content = if type(delta) == "table" then delta.content else nil
			if type(content) == "string" and content ~= "" then
				table.insert(events, { kind = "delta", text = content })
			end
			local reason = choice.finish_reason
			if reason == "stop" then
				self.stopped = true
			elseif type(reason) == "string" and reason ~= "" then
				terminal(
					self,
					events,
					if reason == "length" then "output_limit" else "incomplete_response",
					"Model stopped with finish reason " .. reason:sub(1, 64) .. "."
				)
			end
			break
		end
	end
end

local function line(self: Decoder, value: string, events: { Event })
	if self.firstLine then
		self.firstLine = false
		if value:sub(1, 3) == "\239\187\191" then
			value = value:sub(4)
		end
	end
	if value == "" then
		dispatch(self, events)
		return
	end
	local colon = value:find(":", 1, true)
	if (if colon then value:sub(1, colon - 1) else value) == "data" then
		local data = if colon then value:sub(colon + 1) else ""
		if data:sub(1, 1) == " " then
			data = data:sub(2)
		end
		self.eventBytes += #data + 1
		if self.eventBytes > self.maxEventBytes then
			terminal(self, events, "response_too_large", "An SSE event exceeded the byte limit.")
		else
			table.insert(self.lines, data)
		end
	end
end

function SSE.push(self: Decoder, chunk: string): { Event }
	local events: { Event } = {}
	local cursor = 1
	while cursor <= #chunk and not self.finished do
		if self.skipLF then
			self.skipLF = false
			if chunk:sub(cursor, cursor) == "\n" then
				cursor += 1
			end
		end
		if cursor > #chunk then
			break
		end
		local ending = chunk:find("[\r\n]", cursor)
		local last = if ending then ending - 1 else #chunk
		if #self.tail + last - cursor + 1 > self.maxEventBytes then
			terminal(self, events, "response_too_large", "An SSE line exceeded the byte limit.")
			break
		end
		self.tail ..= chunk:sub(cursor, last)
		if not ending then
			break
		end
		self.skipLF = chunk:sub(ending, ending) == "\r"
		line(self, self.tail, events)
		self.tail = ""
		cursor = ending + 1
	end
	return events
end

function SSE.finish(self: Decoder): { Event }
	local events: { Event } = {}
	if self.finished then
		return events
	end
	-- Accept providers that close immediately after their last data line.
	if self.tail ~= "" then
		line(self, self.tail, events)
		self.tail = ""
	end
	if not self.finished then
		dispatch(self, events)
	end
	if not self.finished then
		if self.stopped then
			terminal(self, events)
		else
			terminal(self, events, "incomplete_response", "The stream ended before completion.")
		end
	end
	return events
end

return SSE
