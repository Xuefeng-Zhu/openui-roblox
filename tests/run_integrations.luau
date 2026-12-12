--!strict

local OpenUI = require("../src")
local replayDemo = require("../examples/studio-demo/DemoReplay")
local DemoReplays = require("../examples/studio-demo/DemoReplays")
local DemoTools = require("../examples/studio-demo/DemoTools")
local Harness = require("./mock/chat")
local Mock = require("./mock/roblox")
local Support = require("./support")
local inventory = require("../examples/inventory_slot")

return function(): Support.Counts
	inventory(OpenUI)
	return Support.run("Native integration", {
		{
			name = "dynamic Percent errors reach the host from text, tools and deferred Set",
			check = function()
				local library = OpenUI.LibrarySpec.extend(OpenUI.getLibrary(), {
					schema = {
						functions = {
							Percent = {
								params = {
									properties = { value = { type = "number" } },
									required = { "value" },
								},
								returns = { type = "string" },
							},
						},
					},
				})
				local cases = {
					{
						source = [[line = TextContent(@Percent($bad))]],
						statement = "line",
						path = "/text/value",
					},
					{
						source = [[lookup = Query("echo", { text: @Percent($bad) })
line = TextContent(lookup)]],
						statement = "lookup",
						path = "/text/value",
					},
					{
						source = [[save = Mutation("echo", { text: @Percent($bad) })
line = Button("Save", @Run(save))]],
						statement = "save",
						path = "/text/value",
						press = true,
					},
					{
						source = [[line = Button("Set", @Set($result, @Percent($bad)))]],
						statement = "line",
						path = "/value",
						press = true,
					},
				}
				for _, case in cases do
					local env = Mock.new()
					local emitted: { { OpenUI.Diagnostic } } = {}
					local view = OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						library = library,
						functions = {
							Percent = function(params)
								return tostring(params.value) .. "%"
							end,
						},
						tools = {
							provider = {
								echo = function(args)
									return if type(args.text) == "string" then args.text else "pending"
								end,
							},
						},
					})
					view.errors:Connect(function(errors)
						table.insert(emitted, errors)
					end)
					view:setResponse('root = Stack([line])\n$bad = "x"\n' .. case.source)
					for _ = 1, 2 do
						if case.press then
							Mock.click(assert(view:instanceFor("line")))
						end
						env.tick()
						assert(#emitted == 1 and #emitted[1] == 1, case.statement)
						local issue = emitted[1][1]
						assert(issue.source == "runtime" and issue.code == "runtime-error")
						assert(issue.component == "Percent" and issue.statementId == case.statement)
						assert(issue.position and issue.path == case.path and issue.message ~= "")
					end
					view:setState({ state = { ["$bad"] = 25 }, forms = {} })
					if case.press then
						Mock.click(assert(view:instanceFor("line")))
					end
					env.tick()
					assert(#emitted == 2 and #emitted[2] == 0, case.statement)
					view:destroy()
				end
			end,
		},
		{
			name = "invalid registrations identify the component and leave the library unchanged",
			check = function()
				local library = OpenUI.getLibrary()
				local function factory(ctx)
					return ctx.part("root", "Frame")
				end
				local invalid = { "inventorySlot", "_Inventory", "InventorySlot", "Stack", "Query" }
				for _, name in invalid do
					local ok, issue = pcall(OpenUI.register, name, { type = "object" }, factory)
					assert(not ok and tostring(issue):find(name, 1, true))
				end
				for _, property in
					{
						{ type = "bogus" },
						{ type = { "number", "bogus" } },
						{ type = "array", items = { type = "bogus" } },
						{ anyOf = { { type = "string" }, false } },
						{ type = "integer", default = 1.5 },
						{ type = "object", required = { "missing" } },
					}
				do
					local ok, issue = pcall(OpenUI.register, "CheckedSlot", {
						type = "object",
						properties = { item = property },
					}, factory)
					assert(not ok and tostring(issue):find("CheckedSlot.properties.item", 1, true))
					assert(OpenUI.getLibrary() == library and not library.components.CheckedSlot)
				end
			end,
		},
		{
			name = "missing native factory identifies the setup error and a clean render clears it",
			check = function()
				local env, emitted = Mock.new(), {}
				local library = OpenUI.LibrarySpec.extend(OpenUI.getLibrary(), {
					schema = { properties = { MissingWidget = { type = "object" } } },
				})
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env, library = library })
				view.errors:Connect(function(errors)
					table.insert(emitted, errors)
				end)
				view:setResponse("root = MissingWidget()")
				assert(#emitted == 1 and #emitted[1] == 1)
				local issue = emitted[1][1]
				assert(issue.code == "render-error" and issue.component == "MissingWidget")
				assert(issue.message:find("No native factory registered for MissingWidget", 1, true))
				view:setResponse('root = Stack([hello])\nhello = TextContent("Hello")')
				assert(view:instanceFor("hello").Text == "Hello" and #emitted == 2 and #emitted[2] == 0)
				view:destroy()
			end,
		},
		{
			name = "failed root and child replacements retain mounted instances until a successful retry",
			check = function()
				OpenUI.register("FailRoot", { type = "object" }, function(ctx)
					ctx.part("temporary", "Frame")
					error("Replacement failed", 0)
				end)
				for _, target in { "root", "hello" } do
					local env, emitted = Mock.new(), {}
					local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
					view.errors:Connect(function(errors)
						table.insert(emitted, errors)
					end)
					view:setResponse([[
root = Stack([hello, sibling])
hello = TextContent("Hello")
sibling = TextContent("World")
]])
					local root = assert(view:instanceFor("root"))
					local hello = assert(view:instanceFor("hello"))
					local sibling = assert(view:instanceFor("sibling"))
					assert(#emitted == 0)
					for _ = 1, 2 do
						view:edit(target .. " = FailRoot()")
						assert(view:instanceFor("root") == root and root.Parent == view.content)
						assert(view:instanceFor("hello") == hello and hello.Parent and hello.Text == "Hello")
						assert(view:instanceFor("sibling") == sibling and sibling.Parent)
						assert(#emitted == 1 and #emitted[1] == 1)
						local issue = emitted[1][1]
						assert(issue.code == "render-error" and issue.statementId == target)
						assert(issue.component == "FailRoot" and issue.message == "Replacement failed")
					end
					view:edit(target .. ' = TextContent("Ready")')
					assert(view:instanceFor(target).Text == "Ready")
					assert(#emitted == 2 and #emitted[2] == 0)
					if target == "root" then
						assert(root.Parent == nil and view:instanceFor("hello") == nil)
					else
						assert(view:instanceFor("hello") == hello and view:instanceFor("sibling") == sibling)
					end
					view:destroy()
				end
			end,
		},
		{
			name = "failed factory restores retained properties and clears its error on recovery",
			check = function()
				OpenUI.register("FallibleLabel", {
					type = "object",
					properties = OpenUI.object({ text = { type = "string" } }, { "text" }),
					required = { "text" },
				}, function(ctx)
					local label = ctx.part("root", "TextLabel", { Text = ctx.props.text })
					label.Text = ctx.props.text .. "!"
					if ctx.props.text == "bad" then
						ctx.part("NewLabel", "TextLabel", { Text = "leaked" }, label)
						error("Label failed", 0)
					end
					return label
				end)
				local env, emitted = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.errors:Connect(function(errors)
					table.insert(emitted, errors)
				end)
				view:setResponse('root = Stack([label])\n$text = "good"\nlabel = FallibleLabel($text)')
				local label = assert(view:instanceFor("label"))
				assert(label.Text == "good!" and #emitted == 0)
				for _ = 1, 2 do
					view:setState({ state = { ["$text"] = "bad" }, forms = {} })
					assert(view:instanceFor("label") == label and label.Text == "good!")
					assert(label:FindFirstChild("NewLabel") == nil)
					assert(#emitted == 1 and #emitted[1] == 1 and emitted[1][1].message == "Label failed")
				end
				view:setState({ state = { ["$text"] = "recovered" }, forms = {} })
				assert(view:instanceFor("label") == label and label.Text == "recovered!")
				assert(#emitted == 2 and #emitted[2] == 0)
				view:destroy()
			end,
		},
		{
			name = "unrestricted custom slots reconcile primitives and components in order",
			check = function()
				OpenUI.register("MixedSlot", {
					type = "object",
					properties = OpenUI.object({ items = { type = "array" } }, { "items" }),
					required = { "items" },
				}, function(ctx)
					local root = ctx.part("root", "Frame")
					ctx.part(
						"Layout",
						"UIListLayout",
						{ SortOrder = ctx.env.Enum.SortOrder.LayoutOrder },
						root
					)
					ctx.mount("items", ctx.props.items, root)
					return root
				end)
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:setResponse('root = MixedSlot(["note", 7, true, null, TextContent("tail")])')
				local root = assert(view:instanceFor("root"))
				local function labels()
					local found = {}
					for _, item in root:GetChildren() do
						if item:IsA("TextLabel") then
							table.insert(found, item)
						end
					end
					table.sort(found, function(a, b)
						return a.LayoutOrder < b.LayoutOrder
					end)
					return found
				end
				local before = labels()
				assert(#before == 4)
				for index, text in { "note", "7", "true", "tail" } do
					assert(before[index].Text == text and before[index].LayoutOrder == index * 10)
				end
				view:edit('root = MixedSlot(["revised", 8, false, null, TextContent("tail")])')
				local after = labels()
				assert(#after == #before)
				for index, text in { "revised", "8", "false", "tail" } do
					assert(after[index] == before[index] and after[index].Text == text)
				end
				view:setResponse('root = Card(["note", 7, true, null, TextContent("tail")])')
				local count = 0
				for _, item in view:instanceFor("root"):GetChildren() do
					if item:IsA("TextLabel") then
						count += 1
						assert(item.Text == "tail")
					end
				end
				assert(count == 1 and #view._runtime.frame.errors > 0)
				view:destroy()
			end,
		},
		{
			name = "drawing errors stay private during a stream and publish once at finish",
			check = function()
				local failures = 0
				OpenUI.register("StreamingLabel", {
					type = "object",
					properties = OpenUI.object({ text = { type = "string" } }, { "text" }),
					required = { "text" },
				}, function(ctx)
					if #ctx.props.text < 3 then
						failures += 1
						error("Label needs three characters", 0)
					end
					return ctx.part("root", "TextLabel", { Text = ctx.props.text })
				end)
				local env = Mock.new()
				local emitted: { { OpenUI.Diagnostic } } = {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.errors:Connect(function(errors)
					table.insert(emitted, errors)
				end)
				view:push('root = StreamingLabel("a')
				env.tick()
				assert(failures == 1 and #emitted == 0)
				view:push('bc")')
				env.tick()
				assert(view:instanceFor("root").Text == "abc" and #emitted == 0)
				view:finish()
				assert(#emitted == 0)

				view:push('$text = "a"\nroot = StreamingLabel($text)')
				env.tick()
				assert(failures == 2 and #emitted == 0)
				view:finish()
				assert(failures == 3 and #emitted == 1 and #emitted[1] == 1)
				assert(
					emitted[1][1].code == "render-error"
						and emitted[1][1].message == "Label needs three characters"
				)
				view:finish()
				assert(#emitted == 1)
				view:setState({ state = { ["$text"] = "recovered" }, forms = {} })
				assert(view:instanceFor("root").Text == "recovered")
				assert(#emitted == 2 and #emitted[2] == 0)
				view:destroy()
			end,
		},
		{
			name = "query skeleton, retry and stale data after a later failure",
			check = function()
				local env = Mock.new()
				local first, second
				local runs = 0
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							stock = function()
								runs += 1
								if runs == 1 then
									first = coroutine.running()
									coroutine.yield()
									error("Inventory service is offline", 0)
								elseif runs == 2 then
									second = coroutine.running()
									coroutine.yield()
									return { label = "12 units available" }
								end
								error("Inventory service timed out", 0)
							end,
						},
					},
				})
				view:setResponse([[
root = Stack([quantity])
$region = "east"
stock = Query("stock", { region: $region })
quantity = TextContent(stock.label)
]])
				assert(view.root:FindFirstChild("Skeleton_1", true))
				assert(coroutine.resume(first))
				env.tick()
				Mock.click(assert(view.root:FindFirstChild("Retry", true)))
				env.tick()
				assert(view.root:FindFirstChild("Skeleton_1", true))
				assert(coroutine.resume(second))
				env.tick()
				local label = assert(view:instanceFor("quantity"))
				assert(label.Text == "12 units available")
				assert(view:instanceFor("ToolStatus:stock") == nil)
				view:setState({ state = { ["$region"] = "west" }, forms = {} })
				assert(view:instanceFor("quantity") == label)
				assert(view.root:FindFirstChild("Retry", true) and runs == 3)
				view:destroy()
			end,
		},
		{
			name = "custom factory receives slots, fields, actions, theme and active prompt schema",
			check = function()
				local env = Mock.new()
				local events = {}
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					onAction = function(event)
						table.insert(events, event)
					end,
				})
				view:setResponse([[
root = Stack([slot])
$count = 2
slot = InventorySlot("Fuel cell", $count, details, Action([@ToAssistant("Selected")]))
details = TextContent("Cargo inventory")
]])
				assert(OpenUI.Prompt.generate(view.library):find("InventorySlot(", 1, true))
				local button = assert(view:instanceFor("slot"))
				assert(view:instanceFor("details").Text == "Cargo inventory")
				assert(button.Text == "Fuel cell ×2" and button.BackgroundColor3 == view.theme.accent)
				Mock.click(button)
				env.tick()
				assert(view:getState().state["$count"] == 3 and #events == 1)
				assert(view:instanceFor("slot") == button and button.Text == "Fuel cell ×3")
				view:destroy()
			end,
		},
		{
			name = "offline crew replay streams the header and confirms the submitted callsign",
			check = function()
				local submitted
				local host = Harness.new({
					mode = "offline",
					interval = 0.025,
					replay = function(text, current, player, context)
						submitted = context
						return replayDemo(text, current, player, context)
					end,
				})
				local chat = host:client()
				assert(chat:send(DemoReplays.form.prompt))
				local reply = chat.views[1]
				local function find(class: string, prefix: string)
					for _, child in reply.view.root:GetDescendants() do
						if child:IsA(class) and child.Text:sub(1, #prefix) == prefix then
							return child
						end
					end
					return nil
				end
				local sawHeader = false
				for _ = 1, #DemoReplays.form.chunks + 2 do
					host:tick()
					if chat.active and find("TextLabel", "Crew Registration") then
						sawHeader = true
					end
				end
				assert(sawHeader and chat.modeLabel.Text == "OFFLINE REPLAY")
				assert(chat.lastReply == reply and not chat.active)
				for _, child in reply.view.root:GetDescendants() do
					if child:IsA("TextBox") then
						local email = child.PlaceholderText == "your@email.com"
						Mock.typeText(child, if email then "ada@example.org" else "Beacon")
					end
				end
				host:tick()
				Mock.click(assert(find("TextButton", "Select your shift")))
				host:tick()
				Mock.click(assert(find("TextButton", "Day Shift")))
				host:tick()
				Mock.click(assert(find("TextButton", "Submit")))
				host:tick()
				assert(submitted.form == "crew")
				local fields = submitted.values.crew
				assert(fields.callsign.value == "Beacon" and fields.email.value == "ada@example.org")
				assert(fields.shift.value == "day")
				assert(chat.lastReply == reply and not chat.active and not chat.errorBanner.Visible)
				assert(find("TextLabel", "Registered Beacon"))
				chat:destroy()
				host.server:destroy()
			end,
		},
		{
			name = "supply shop replay keeps the provider stock and count clicks stay local",
			check = function()
				local tools = DemoTools.create()
				local replay, turns, actions = DemoReplays.inventory, 0, {}
				local host = Harness.new({
					mode = "offline",
					interval = 0,
					tools = tools,
					replay = function(...)
						turns += 1
						return replayDemo(...)
					end,
				})
				local player = {}
				local chat = host:client(player, {
					viewOptions = {
						onAction = function(event)
							table.insert(actions, event)
						end,
					},
				})
				assert(chat:send(replay.prompt))
				host:tick()
				local view = assert(chat.lastReply).view
				local count = assert(view:instanceFor("medKitSlot"))
				assert(count.Text == "Med kit ×8" and not count.Interactable)
				count.Activated:Fire()
				host:tick()
				assert(count.Text == "Med kit ×8" and turns == 1 and #actions == 0)
				Mock.click(view:instanceFor("reserveButton"))
				host:tick()
				assert(tools.get_inventory.run(player).medKits == 7)
				assert(count.Text == "Med kit ×7" and turns == 1 and #actions == 0)
				chat:destroy()
				host.server:destroy()
			end,
		},
	})
end
