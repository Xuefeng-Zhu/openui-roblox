--!strict

local Json = require("../lang/json")
local Model = require("../lang/model")
local Request = require("./request")
local SSE = require("./sse")

local Transport = {}

export type Failure = { code: string, message: string }
export type Options = {
	http: any,
	mode: string,
	baseURL: string,
	authorization: any?,
	webStreamType: any?,
	wait: (number) -> (),
	spawn: ((() -> ()) -> ())?,
	pollInterval: number?,
	interval: number,
	maxBodyBytes: number,
}

local messages = {
	authentication = "The model or relay rejected the server credentials.",
	rate_limit = "The model or relay is busy. Try again shortly.",
	upstream_error = "The model or relay could not complete the request.",
	network_error = "The server could not reach the model or relay.",
	stream_unavailable = "Direct streaming is unavailable on this server.",
	provider_error = "The model provider returned an error.",
	invalid_stream = "The model returned an invalid stream event.",
	invalid_relay = "The streaming relay sent an invalid response.",
	incomplete_response = "The model response ended before completion.",
	output_limit = "The model reached its output limit. Try a shorter request.",
	response_too_large = "The model response exceeded the byte limit.",
}

function Transport.webStreamType(http: any, enumItem: any?): any?
	local ok, streamType = pcall(function()
		if type(http.CreateWebStreamClient) == "function" then
			return enumItem or Enum.WebStreamClientType.RawStream
		end
		return nil
	end)
	return if ok then streamType else nil
end

function Transport.failure(code: string): Failure
	return { code = code, message = messages[code] or messages.upstream_error }
end

local function statusFailure(status: number): Failure
	if status == 401 or status == 403 then
		return Transport.failure("authentication")
	elseif status == 429 then
		return Transport.failure("rate_limit")
	elseif status == 413 then
		return Transport.failure("response_too_large")
	end
	return Transport.failure("upstream_error")
end

local function request(
	options: Options,
	method: string,
	url: string,
	body: string?,
	accept: string
): (string?, Failure?)
	local headers = { Accept = accept, Authorization = options.authorization }
	if body then
		headers["Content-Type"] = "application/json"
	end
	local ok, result = pcall(function()
		return options.http:RequestAsync({ Url = url, Method = method, Headers = headers, Body = body })
	end)
	if not ok or type(result) ~= "table" then
		return nil, Transport.failure("network_error")
	end
	if not result.Success then
		return nil, statusFailure(result.StatusCode)
	end
	if type(result.Body) ~= "string" then
		return nil, Transport.failure("invalid_stream")
	end
	if #result.Body > options.maxBodyBytes then
		return nil, Transport.failure("response_too_large")
	end
	return result.Body, nil
end

local function packet(body: string?): Model.Object?
	if body then
		local ok, value = pcall(Json.decode, body)
		if ok and Model.isObject(value) then
			return value
		end
	end
	return nil
end

function Transport.stream(
	options: Options,
	body: string,
	active: () -> boolean,
	emit: (string) -> boolean
): (Failure?, boolean?)
	local decoder = SSE.new()
	local completed = false
	local function consume(events: { SSE.Event }, paced: boolean): Failure?
		for _, event in events do
			if not active() then
				break
			elseif event.kind == "error" then
				return Transport.failure(event.code or "invalid_stream")
			elseif event.kind == "done" then
				completed = true
			elseif event.text and emit(event.text) and paced and options.interval > 0 then
				options.wait(options.interval)
			end
		end
		return nil
	end
	if options.mode == "direct" then
		-- RawStream preserves SSE framing for the same decoder used by other transports.
		local ok, client = pcall(function()
			return options.http:CreateWebStreamClient(options.webStreamType, {
				Url = Request.url(options.baseURL),
				Method = "POST",
				Headers = {
					Accept = "text/event-stream",
					["Content-Type"] = "application/json",
					Authorization = options.authorization,
				},
				Body = body,
			})
		end)
		if not ok or not client then
			return Transport.failure("stream_unavailable"), true
		end
		local opened, closed, bytes = false, false, 0
		local issue: Failure?
		local connections = {
			client.Opened:Connect(function(status)
				if status >= 200 and status < 300 then
					opened = true
				else
					issue = statusFailure(status)
				end
			end),
			client.MessageReceived:Connect(function(chunk)
				if issue or closed or completed or not active() then
					return
				end
				opened = true
				bytes += #chunk
				issue = if bytes > options.maxBodyBytes
					then Transport.failure("response_too_large")
					else consume(decoder:push(chunk), false)
			end),
			client.Error:Connect(function(status, _message)
				if not completed and not closed and not issue then
					issue = if status >= 400
						then statusFailure(status)
						else Transport.failure("network_error")
				end
			end),
			client.Closed:Connect(function()
				closed = true
			end),
		}
		while active() and not (closed or completed or issue) do
			options.wait(0.025)
		end
		for _, connection in connections do
			connection:Disconnect()
		end
		if not closed then
			client:Close()
		end
		if not active() then
			return nil
		end
		if not opened and (not issue or issue.code == "network_error" or issue.code == "upstream_error") then
			return issue or Transport.failure("stream_unavailable"), true
		end
		return issue or consume(decoder:finish(), false)
	end
	if options.mode == "buffered" then
		local response, failure =
			request(options, "POST", Request.url(options.baseURL), body, "text/event-stream")
		if not response or not active() then
			return failure
		end
		local issue = consume(decoder:push(response), true)
		return issue or consume(decoder:finish(), true)
	end

	local endpoint = options.baseURL:gsub("/+$", "") .. "/streams"
	local start, failure = request(options, "POST", endpoint, body, "application/json")
	local initial = packet(start)
	local id = if initial then initial.id else nil
	if type(id) ~= "string" or #id > 128 or not id:match("^[%w_-]+$") then
		return failure or Transport.failure("invalid_relay"),
			failure == nil or failure.code == "network_error" or failure.code == "upstream_error"
	end

	local streamURL = endpoint .. "/" .. id
	local offset, bytes = 0, 0
	local function poll(): Failure?
		while active() and not completed do
			local reply, problem =
				request(options, "GET", streamURL .. "?from=" .. offset, nil, "application/json")
			if not active() then
				break
			end
			if not reply then
				return problem
			end
			local batch = packet(reply)
			if
				not batch
				or not Model.isArray(batch.chunks)
				or batch.next ~= offset + #batch.chunks
				or type(batch.done) ~= "boolean"
			then
				return Transport.failure("invalid_relay")
			end
			for _, chunk in batch.chunks do
				if type(chunk) ~= "string" then
					return Transport.failure("invalid_relay")
				end
				bytes += #chunk
				if bytes > options.maxBodyBytes then
					return Transport.failure("response_too_large")
				end
				local issue = consume(decoder:push(chunk), false)
				if issue then
					return issue
				end
			end
			offset = batch.next
			if completed then
				break
			elseif type(batch.error) == "string" then
				return Transport.failure(if messages[batch.error] then batch.error else "upstream_error")
			elseif batch.done then
				return consume(decoder:finish(), false)
			else
				options.wait(options.pollInterval or 0.25)
			end
		end
		return nil
	end
	local issue = poll()
	-- DELETE also runs after Roblox cancellation or timeout. The in-flight poll may
	-- still occupy a RequestAsync slot until the relay returns.
	local function close()
		request(options, "DELETE", streamURL, nil, "application/json")
	end
	if options.spawn then
		options.spawn(close)
	else
		close()
	end
	return issue
end

return Transport
