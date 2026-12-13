--!strict

local OpenUI = require("../src")
local Json = require("../src/lang/json")
local Support = require("./support")
local Mock = require("./mock/roblox")
local Harness = require("./mock/chat")
local WebStream = require("./mock/web_stream")
local SSE = OpenUI.LLM.SSE

local function event(text: string, reason: string?): string
	return "data: "
		.. Json.encode({
			choices = { { index = 0, delta = { content = text }, finish_reason = reason } },
		})
		.. "\n\n"
end

local function body(text: string): string
	return event(text, "stop") .. "data: [DONE]\n\n"
end

local function response(text: string, status: number?): any
	return { Success = not status or status < 300, StatusCode = status or 200, Body = text }
end

local function buffered(replies: { any }, options: any?): (any, { any })
	local specs = {}
	local http = {}
	function http:RequestAsync(spec)
		table.insert(specs, spec)
		local nextReply = table.remove(replies, 1)
		assert(nextReply, "Unexpected HTTP call")
		return if type(nextReply) == "function" then nextReply() else nextReply
	end
	local settings = table.clone(options or {})
	settings.mode = "buffered"
	settings.httpService = http
	settings.baseURL, settings.model = "https://provider.invalid/v1", "test-model"
	settings.getApiKey = function()
		return "test-provider-key"
	end
	settings.interval = settings.interval or 0
	return Harness.new(settings), specs
end

local form = [[
root = Stack([heading, fields])
heading = TextContent("Crew form")
fields = Form("crew", Buttons([submit]), [field])
field = FormControl("Name", nameInput)
nameInput = Input("name", "Callsign", "text", {required: true}, $name)
submit = Button("Rename", Action([@ToAssistant("Rename the form", {edit: true})]))
]]

local studio = {
	IsStudio = function()
		return true
	end,
}

return function(): Support.Counts
	return Support.run("LLM and chat", {
		{
			name = "Chat pauses target polls during edits and resumes once after completion, failure or stop",
			check = function()
				for _, outcome in { "commit", "failure", "stop" } do
					local calls = 0
					local http = WebStream.new(function() end)
					local host = Harness.new({
						baseURL = "https://provider.invalid/v1",
						model = "mock",
						httpService = http,
						webStreamType = WebStream.RawStream,
						runService = studio,
						getApiKey = function()
							return "provider-test"
						end,
					})
					local chat = host:client(nil, {
						viewOptions = {
							tools = {
								provider = {
									read = function()
										calls += 1
										return { text = "read" .. calls }
									end,
								},
							},
						},
					})
					assert(chat:send("Show a counter"))
					local first = assert(http.clients[1])
					first:open()
					first:receive(
						body(
							'root = Stack([label])\nlabel = TextContent(q.text)\nq = Query("read", {}, {text:"waiting"}, 1)'
						)
					)
					host:tick()
					local label = assert(chat.lastReply.view:instanceFor("label"))
					assert(calls == 1 and label.Text == "read1")
					assert(chat:send("Change the heading", { edit = true }))
					local patch = assert(http.clients[2])
					patch:open()
					patch:receive(event('label = TextContent("New '))
					host:tick(1.2)
					assert(chat.active and calls == 1 and label.Text == "read1")
					if outcome == "commit" then
						patch:receive(body('" + q.text)'))
					elseif outcome == "failure" then
						patch:finish()
					else
						assert(chat:stop())
					end
					host:tick()
					assert(not chat.active and calls == 1)
					host:tick(1.1)
					assert(
						calls == 2 and label.Text == (if outcome == "commit" then "New read2" else "read2")
					)
					chat:destroy()
					host.server:destroy()
				end
			end,
		},
		{
			name = "SSE byte partitions, multiline data, BOM, CRLF, JSON and DONE",
			check = function()
				local decoder = SSE.new()
				local wire = '\239\187\191: heartbeat\r\nid: 2\r\ndata: {"choices":[\r\ndata: {"delta":{"content":"α🚀"}}]}\r\n\r\n'
					.. "data: [DONE]\r\r"
					.. event("late")
				local events = {}
				for index = 1, #wire do
					for _, item in decoder:push(wire:sub(index, index)) do
						table.insert(events, item)
					end
				end
				assert(#events == 2 and events[1].text == "α🚀" and events[2].kind == "done")
				assert(#decoder:finish() == 0)
			end,
		},
		{
			name = "SSE provider errors, truncation, JSON error, caps and EOF",
			check = function()
				local decoder = SSE.new()
				assert(
					decoder:push('event: error\ndata: {"error":{"message":"failed"}}\n\n')[1].text == "failed"
				)
				assert(SSE.new():push(event("partial", "length"))[2].code == "output_limit")
				assert(SSE.new():push("data: <html>\n\n")[1].code == "invalid_stream")
				assert(SSE.new(5):push("data: too large")[1].code == "response_too_large")
				assert(SSE.new():finish()[1].code == "incomplete_response")
				local eof = SSE.new()
				eof:push(event("complete", "stop"))
				assert(eof:finish()[1].kind == "done")
				local done = SSE.new()
				done:push("data: [DONE]")
				assert(done:finish()[1].kind == "done")
			end,
		},
		{
			name = "active prompt, tools, edit messages and bounded stored history",
			check = function()
				local active = OpenUI.register("ChatChip", {
					type = "object",
					properties = { label = { type = "string" } },
					required = { "label" },
				}, function(ctx)
					return ctx.part("Chip", "TextLabel", { Text = ctx.props.label })
				end)
				local history = OpenUI.LLM.History.new(1)
				history:commit("discard", "old")
				local stored = OpenUI.Source.writeMessage("root = Stack([])", { hidden = true }, nil, true)
				history:commit("create a view", stored)
				assert(OpenUI.Source.readMessage(history.turns[1].assistant).complete)
				local options = {
					model = "mock",
					library = active,
					tools = { { name = "ping", description = "Read status." } },
				}
				local request = OpenUI.LLM.Request.build(options, history, "change it", "root = Stack([])")
				assert(#request.messages == 4 and request.stream and request.n == 1)
				assert(request.messages[3].content == "root = Stack([])")
				assert(request.messages[4].content:find("Current OpenUI program", 1, true))
				local system = request.messages[1].content
				assert(system:find("ChatChip(", 1, true) and system:find("ping(", 1, true))
				assert(
					system:find("## Edit Mode", 1, true)
						and system:find("Tools run in the rendered UI", 1, true)
				)
				local fresh =
					Json.encode(OpenUI.LLM.Request.build(options, OpenUI.LLM.History.new(), "change it"))
				local trimmed = assert(OpenUI.LLM.Request.encode(options, history, "change it", nil, #fresh))
				assert(#Json.decode(trimmed).messages == 2)
			end,
		},
		{
			name = "buffered playback into chat, form action and in-place edit retain typed input",
			check = function()
				local host, requests = buffered({
					response(event(form) .. event("", "stop")),
					response(body('heading = TextContent("Updated crew form")')),
				}, { interval = 0.05 })
				local chat = host:client()
				chat.input.Text = "Create a form"
				Mock.click(chat.sendButton)
				host:tick()
				local view = chat.views[1].view
				local input = assert(view:instanceFor("nameInput"))
				assert(chat.stopButton.Visible and chat.modeLabel.Text == "LIVE · BUFFERED PLAYBACK")
				host:tick(0.1)
				Mock.typeText(input, "NOVA")
				Mock.click(assert(view:instanceFor("submit")))
				host:tick(0.1)
				assert(#chat.views == 1 and view:instanceFor("nameInput") == input and input.Text == "NOVA")
				assert(view:instanceFor("heading").Text == "Updated crew form")
				local request = Json.decode(requests[2].Body)
				assert(requests[1].Url == "https://provider.invalid/v1/chat/completions")
				assert(requests[1].Headers.Authorization == "Bearer test-provider-key")
				assert(request.messages[1].content:find("Edit Mode", 1, true))
				assert(request.messages[4].content:find("NOVA", 1, true))
				assert(request.messages[4].content:find("Current OpenUI program", 1, true))
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "invalid chat edits leave the current form and a retryable program",
			check = function()
				local edits = 0
				local host = Harness.new({
					mode = "offline",
					interval = 0.05,
					replay = function(prompt, current)
						if prompt == "New invalid response" then
							return { 'root = MissingWidget("bad")' }
						elseif current then
							assert(current == form)
							edits += 1
							return if edits == 1
								then { 'root = MissingWidget("bad")' }
								else { 'heading = TextContent("Recovered")' }
						end
						return { form }
					end,
				})
				local chat = host:client()
				assert(chat:send("Create a form"))
				host:tick(0.1)
				local reply = assert(chat.lastReply)
				local view, id = reply.view, reply.id
				local input, submit = view:instanceFor("nameInput"), view:instanceFor("submit")
				Mock.typeText(input, "NOVA")
				assert(chat:send("Change the form", { edit = true }))
				host:tick()
				assert(chat.active and not submit.Active)
				host:tick(0.1)
				assert(chat.lastReply == reply and reply.id == id)
				assert(view:instanceFor("heading").Text == "Crew form")
				assert(view:instanceFor("nameInput") == input and input.Text == "NOVA" and submit.Active)
				assert(chat.errorBanner.Visible and chat.retryButton.Visible)
				assert(chat.errorLabel.Text:find("MissingWidget", 1, true))
				Mock.click(chat.retryButton)
				host:tick(0.1)
				assert(edits == 2 and reply.id ~= id and not chat.errorBanner.Visible)
				assert(view:instanceFor("heading").Text == "Recovered" and input.Text == "NOVA")
				assert(chat:send("New invalid response", { edit = false }))
				host:tick(0.1)
				assert(chat.lastReply == reply and chat.retryButton.Visible and chat.views[2].id == nil)
				assert(view:instanceFor("nameInput") == input and input.Text == "NOVA")
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "automatic chat edits start after the full action plan and preserve its event order",
			check = function()
				local program = [[
root = Stack([label, submit])
$x = "before"
label = TextContent($x)
save = Mutation("save", { value: $x })
submit = Button("Submit", Action([
  @ToAssistant("First"), @Set($x, "saving"), @Run(save), @Set($x, save.data.value),
  @OpenUrl("https://example.com"), @ToAssistant("Second")
]))
]]
				local env: any
				local events, requests = {}, {}
				local function record(event: OpenUI.Event)
					table.insert(
						events,
						if event.type == "open_url" then event.type else event.humanFriendlyMessage
					)
				end
				local function save(args: any)
					assert(args.value == "saving")
					table.insert(events, "save started")
					env.task.wait(0.05)
					table.insert(events, "save finished")
					return { value = "after" }
				end
				local host = Harness.new({
					mode = "offline",
					interval = 0.05,
					tools = {
						save = {
							kind = "mutation",
							run = function(_, args)
								return save(args)
							end,
						},
					},
					replay = function(prompt, current)
						if prompt == "Create a view" then
							return { program }
						end
						assert(current)
						table.insert(requests, prompt)
						assert(#events == 5 and events[5] == "Second")
						return {
							if prompt == "First"
								then 'label = TextContent("edited " + $x)'
								else 'label = TextContent("final " + $x)',
						}
					end,
				})
				env = host.env
				local plain = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					onAction = record,
					tools = { provider = { save = save } },
				})
				plain:setResponse(program)
				env.task.spawn(function()
					Mock.click(assert(plain:instanceFor("submit")))
				end)
				Support.equal(events, { "First", "save started" }, "Plain mount while Run is waiting")
				host:tick(0.1)
				local plainEvents = events
				local finalState = plain:getState()
				Support.equal(
					plainEvents,
					{ "First", "save started", "save finished", "open_url", "Second" },
					"Plain mount action order"
				)
				assert(finalState.state["$x"] == "after")
				events = {}

				local chat = host:client(nil, { viewOptions = { onAction = record } })
				assert(chat:send("Create a view"))
				host:tick(0.1)
				local reply = assert(chat.lastReply)
				local view = reply.view
				env.task.spawn(function()
					Mock.click(assert(view:instanceFor("submit")))
				end)
				Support.equal(events, { "First", "save started" }, "Chat while Run is waiting")
				assert(not chat.active and #requests == 0)
				host:tick(0.1)
				Support.equal(events, plainEvents, "Edit mode action order")
				Support.equal(view:getState(), finalState, "Edit mode state when the first request starts")
				Support.equal(requests, { "First" }, "Only the first follow-up is in flight")
				host:tick(0.1)
				assert(view:instanceFor("label").Text == "edited after")
				host:tick(0.1)
				Support.equal(requests, { "First", "Second" }, "Automatic follow-up request order")
				Support.equal(view:getState(), finalState, "Edit mode final state")
				assert(chat.lastReply == reply and #chat.views == 1 and not chat.active)
				assert(view:instanceFor("label").Text == "final after")
				plain:destroy()
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "chat presents each delta and commits only a completed stream",
			check = function()
				local chunks = { "root = Stack([title])\n", 'title = TextContent("Online', ' now")' }
				for _, interrupted in { false, true } do
					local http = WebStream.new(function() end)
					local host = Harness.new({
						baseURL = "https://provider.invalid/v1",
						model = "mock",
						httpService = http,
						webStreamType = WebStream.RawStream,
						runService = studio,
						getApiKey = function()
							return "provider-test"
						end,
					})
					local player = {}
					local chat, remotes = host:client(player)
					local completions, failure = 0, nil
					remotes.done.OnClientEvent:Connect(function()
						completions += 1
					end)
					remotes.error.OnClientEvent:Connect(function(_, _, code)
						failure = code
					end)
					assert(chat:send("Show status"))
					local stream = assert(http.clients[1])
					local view = chat.views[1].view
					stream:open()
					for index, chunk in chunks do
						stream:receive(event(chunk))
						host:tick()
						assert(chat.active and not view._runtime.finished and completions == 0)
						assert(view:instanceFor("root"))
						local title = view:instanceFor("title")
						if index == 1 then
							assert(not title and #view._runtime.frame.root.props.children == 0)
						else
							assert(
								title.Visible
									and title.Text == (if index == 2 then "Online" else "Online now")
							)
						end
					end
					if interrupted then
						stream:finish()
					else
						stream:receive("data: [DONE]\n\n")
					end
					host:tick()
					assert(not chat.active and view:instanceFor("title").Text == "Online now")
					local messages = host.server.states[player].history:messages()
					if interrupted then
						assert(failure == "incomplete_response" and chat.errorBanner.Visible)
						assert(completions == 0 and #messages == 0)
						assert(not view._runtime.finished, "Interrupted reply was finalized")
					else
						assert(not failure and completions == 1 and view._runtime.finished)
						assert(#messages == 2 and messages[2].content == table.concat(chunks))
					end
					chat:destroy()
					host.server:destroy()
				end
			end,
		},
		{
			name = "default Studio stream paints a visible label before provider completion without a relay",
			check = function()
				local http = WebStream.new(function(spec)
					assert(spec.Url == "https://provider.invalid/v1/chat/completions")
					assert(spec.Headers.Accept == "text/event-stream")
					assert(spec.Headers["Content-Type"] == "application/json")
					assert(spec.Headers.Authorization == "Bearer provider-test")
					assert(Json.decode(spec.Body).stream)
				end)
				local host = Harness.new({
					baseURL = "https://provider.invalid/v1",
					model = "mock",
					httpService = http,
					webStreamType = WebStream.RawStream,
					runService = studio,
					getApiKey = function()
						return {
							AddPrefix = function(_, prefix)
								return prefix .. "provider-test"
							end,
						}
					end,
				})
				local chat = host:client()
				assert(chat:send("Show direct status"))
				local stream = assert(http.clients[1])
				stream:open()
				local firstEvent = event('root = Stack([first, second])\nfirst = TextContent("Direct")\n')
				stream:receive(firstEvent:sub(1, 11))
				stream:receive(firstEvent:sub(12))
				host:tick()
				local view = chat.views[1].view
				local first = assert(view:instanceFor("first"))
				assert(first.Text == "Direct" and first.Visible and first.Parent)
				assert(view:instanceFor("second") == nil and chat.active and stream.ConnectionState == "Open")
				stream:receive(body('second = TextContent("Finished")'))
				host:tick()
				assert(chat.active == nil and stream.aborted and #http.clients == 1)
				assert(view:instanceFor("second").Text == "Finished" and view:instanceFor("first") == first)
				assert(chat:send("Start another stream"))
				local stopped = assert(http.clients[2])
				stopped:open()
				Mock.click(chat.stopButton)
				host:tick()
				assert(stopped.aborted and chat.active == nil)
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "an unavailable direct stream tries the relay before buffered playback",
			check = function()
				local urls = {}
				local http: any = WebStream.new(function() end)
				function http:RequestAsync(spec)
					table.insert(urls, spec.Url)
					if spec.Url == "https://relay.invalid/streams" then
						assert(spec.Headers.Authorization == "Bearer relay-test")
						return response("", 503)
					end
					assert(spec.Url == "https://provider.invalid/v1/chat/completions")
					assert(spec.Headers.Authorization == "Bearer provider-test")
					return response(body('root = TextContent("Recovered")'))
				end
				local host = Harness.new({
					baseURL = "https://provider.invalid/v1",
					relayURL = "https://relay.invalid",
					model = "mock",
					httpService = http,
					webStreamType = WebStream.RawStream,
					runService = studio,
					getApiKey = function()
						return "provider-test"
					end,
					getRelayToken = function()
						return "relay-test"
					end,
					interval = 0,
				})
				local chat = host:client()
				assert(chat:send("Try fallback"))
				http.clients[1]:fail(0, "private socket error")
				host:tick()
				assert(#urls == 2 and http.clients[1].aborted and not chat.active)
				assert(chat.views[1].view:instanceFor("root").Text == "Recovered")
				assert(chat:send("No fallback after opening"))
				http.clients[2]:open()
				http.clients[2]:fail(0, "private socket error")
				host:tick()
				assert(#urls == 2 and chat.errorBanner.Visible and http.clients[2].aborted)
				assert(not chat.errorLabel.Text:find("private"))
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "published servers skip WebStreamClient and select the relay or buffered transport",
			check = function()
				for _, relay in { true, false } do
					local http: any = WebStream.new(function()
						error("Published servers must skip WebStreamClient")
					end)
					local urls = {}
					function http:RequestAsync(spec)
						table.insert(urls, spec.Url)
						if spec.Url == "https://relay.invalid/streams" then
							return response("", 503)
						end
						return response(body('root = TextContent("Published")'))
					end
					local host = Harness.new({
						baseURL = "https://provider.invalid/v1",
						relayURL = if relay then "https://relay.invalid" else nil,
						model = "mock",
						httpService = http,
						webStreamType = WebStream.RawStream,
						runService = {
							IsStudio = function()
								return false
							end,
						},
						allowUnauthenticated = true,
						interval = 0,
					})
					assert(host.server.mode == (if relay then "incremental" else "buffered"))
					local chat = host:client()
					assert(chat:send("Show published status"))
					host:tick()
					assert(#http.clients == 0)
					assert(#urls == (if relay then 2 else 1))
					if relay then
						assert(urls[1] == "https://relay.invalid/streams")
					end
					assert(urls[#urls] == "https://provider.invalid/v1/chat/completions")
					assert(chat.views[1].view:instanceFor("root").Text == "Published")
					chat:destroy()
					host.server:destroy()
				end
			end,
		},
		{
			name = "without WebStreamClient the default relay paints before the second upstream event",
			check = function()
				local polls, deleted = 0, false
				local env
				local http = {}
				function http:RequestAsync(spec)
					if spec.Method == "POST" then
						assert(spec.Url == "https://relay.invalid/streams")
						return response('{"id":"relay_1"}', 201)
					elseif spec.Method == "DELETE" then
						deleted = true
						return response("{}")
					end
					polls += 1
					if polls == 1 then
						assert(spec.Url == "https://relay.invalid/streams/relay_1?from=0")
						return response(Json.encode({
							chunks = {
								event('root = Stack([first, second])\nfirst = TextContent("Online")\n'),
							},
							next = 1,
							done = false,
						}))
					end
					assert(spec.Url == "https://relay.invalid/streams/relay_1?from=1")
					env.task.wait(0.1)
					return response(Json.encode({
						chunks = { body('second = TextContent("Ready")') },
						next = 2,
						done = true,
					}))
				end
				local host = Harness.new({
					model = "mock",
					relayURL = "https://relay.invalid",
					httpService = http,
					allowUnauthenticated = true,
					pollInterval = 0.02,
				})
				env = host.env
				local chat = host:client()
				assert(chat:send("Show the status"))
				host:tick()
				local view = chat.views[1].view
				local first = view:instanceFor("first")
				assert(chat.modeLabel.Text == "LIVE · INCREMENTAL STREAMING")
				assert(
					chat.active and first.Text == "Online" and first.Visible and first.Parent and not deleted
				)
				assert(view:instanceFor("second") == nil)
				host:tick(0.2)
				assert(chat.active == nil and deleted and polls == 2)
				assert(view:instanceFor("second").Text == "Ready" and view:instanceFor("first") == first)
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "partial stream errors and HTTP failure retry in the same message view",
			check = function()
				local host, requests = buffered({
					response("private provider text", 503),
					response(body("Sorry, no view is available.")),
					response(
						event('root = TextContent("Partial")') .. 'data: {"error":{"message":"private"}}\n\n'
					),
					response(body('root = TextContent("Recovered")')),
				})
				local chat = host:client()
				assert(chat:send("Try it"))
				assert(chat.errorBanner.Visible and chat.retryButton.Visible)
				assert(not chat.errorLabel.Text:find("private"))
				Mock.click(chat.retryButton)
				assert(chat.errorLabel.Text:find("renderable OpenUI view", 1, true))
				Mock.click(chat.retryButton)
				local view = chat.views[1].view
				assert(chat.errorBanner.Visible and view:instanceFor("root").Text == "Partial")
				Mock.click(chat.retryButton)
				assert(not chat.errorBanner.Visible and view:instanceFor("root").Text == "Recovered")
				assert(#chat.views == 1 and #chat.rows == 2 and #requests == 4)
				assert(#Json.decode(requests[4].Body).messages == 2)
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "stop, timeout and late worker isolation while retrying",
			check = function()
				local env
				local function late()
					env.task.wait(1)
					return response(body('root = TextContent("Late")'))
				end
				local host = buffered(
					{ late, late, response(body('root = TextContent("Current")')) },
					{ timeout = 0.2 }
				)
				env = host.env
				local chat = host:client()
				assert(chat:send("Cancel this"))
				Mock.click(chat.stopButton)
				assert(chat.errorLabel.Text == "Response stopped.")
				assert(chat:retry())
				host:tick(0.3)
				assert(chat.errorLabel.Text:find("timed out", 1, true))
				host:tick(1)
				assert(chat:retry() and not chat.active)
				assert(chat.views[1].view:instanceFor("root").Text == "Current")
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "remote queries and mutations round trip with authorization scoped to the player",
			check = function()
				local stock = 8
				local env
				local player = {}
				local host = Harness.new({
					mode = "buffered",
					getApiKey = function()
						error("Studio secret is unavailable")
					end,
					interval = 0,
					replay = function()
						return {
							[[
root = Stack([label, reserve])
stock = Query("stock", {}, {count: 0})
label = TextContent(stock.count == 7 ? "Seven remaining" : "Available")
reserve = Button("Reserve", Action([@Run(change), @Run(stock)]))
change = Mutation("reserve", {item: "Med kit"})
]],
						}
					end,
					tools = {
						stock = {
							kind = "query",
							run = function(caller)
								assert(caller == player)
								return { count = stock }
							end,
						},
						reserve = {
							kind = "mutation",
							run = function(caller, args)
								assert(caller == player and args.item == "Med kit")
								env.task.wait(0.05)
								stock -= 1
								return { reserved = true }
							end,
						},
					},
				})
				env = host.env
				local chat, remotes = host:client(player)
				assert(chat.modeLabel.Text == "OFFLINE REPLAY")
				assert(chat:send("Show stock"))
				host:tick()
				local view = chat.views[1].view
				env.task.spawn(function()
					Mock.click(assert(view:instanceFor("reserve")))
				end)
				assert(stock == 8)
				host:tick(0.1)
				assert(stock == 7 and view:instanceFor("label").Text == "Seven remaining")
				local denied
				remotes.error.OnClientEvent:Connect(function(_, kind, code)
					if kind == "tool" then
						denied = code
					end
				end)
				remotes.request:FireServer(
					"tool",
					"wrong_kind",
					{ name = "reserve", kind = "query", args = "{}" }
				)
				assert(denied == "unknown_tool" and stock == 7)
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "request rate limit is per player and recovers after the window",
			check = function()
				local answer = response(body('root = TextContent("Ready")'))
				local host, requests = buffered({ answer, answer, answer }, { requestsPerMinute = 1 })
				local first, second = host:client(), host:client()
				assert(first:send("One") and first:send("Two", { edit = false }))
				assert(first.errorLabel.Text:find("Too many", 1, true))
				assert(second:send("Other player") and not second.errorBanner.Visible)
				assert(#requests == 2)
				host:tick(61)
				assert(first:retry() and #requests == 3 and not first.errorBanner.Visible)
				first:destroy()
				second:destroy()
				host.server:destroy()
			end,
		},
	})
end
