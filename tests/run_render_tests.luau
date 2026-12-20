--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")
local Support = require("./support")

return function(): Support.Counts
	return Support.run("Native renderer", {
		{
			name = "A growing binding cannot write an existing variable with the same prefix",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push([[$a="A"
root=Stack([field,t])
t=TextContent("a="+$a)
field=Input("f",null,null,null,$a]])
				env.tick()
				local box = assert(view:instanceFor("field"))
				assert(not box.TextEditable)
				Mock.typeText(box, "user")
				env.tick()
				assert(view:getState().state["$a"] == "A" and not view:getState().forms[""])
				view:push("bc")
				env.tick()
				assert(not box.TextEditable)
				view:push(" ")
				env.tick()
				assert(not box.TextEditable)
				view:push(")")
				env.tick()
				assert(box.TextEditable)
				Mock.typeText(box, "user")
				view:push('\n$abc="B"')
				view:finish()
				assert(view:instanceFor("t").Text == "a=A" and box.Text == "user")
				assert(view:getState().state["$abc"] == "user")
				view:destroy()
			end,
		},
		{
			name = "Whitespace after a streamed binding does not settle it",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push([[$abc="A"
root=Stack([field])
field=Input("f",null,null,null,$abc ]])
				env.tick()
				local box = assert(view:instanceFor("field"))
				assert(not box.TextEditable)
				Mock.typeText(box, "user")
				env.tick()
				assert(view:getState().state["$abc"] == "A")
				view:push('+ "x")')
				view:finish()
				assert(view:getState().state["$abc"] == "A")
				view:destroy()
			end,
		},
		{
			name = "A modal with a settled open binding can be dismissed mid-stream",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push('$open=true\nroot=Modal("t",$open,[TextContent("a"')
				env.tick()
				local overlay = assert(view:instanceFor("root"))
				local close = assert(overlay:FindFirstChild("Close", true))
				Mock.click(close)
				env.tick()
				assert(view:getState().state["$open"] == false)
				view:push(")])")
				view:finish()
				assert(view:getState().state["$open"] == false)
				view:destroy()
			end,
		},
		{
			name = "A comma after a streamed binding settles it",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push('$t="A"\nroot=TextArea("f",null,null,null,$t,')
				env.tick()
				local box = assert(view:instanceFor("root"))
				assert(box.TextEditable)
				view:destroy()
			end,
		},
		{
			name = "Secondary messages skip validation whatever their label",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.action:Connect(function(event)
					table.insert(events, event)
				end)
				view:push([[
root = Form("f", Buttons([send, back, annuler]), [FormControl("Title", title)])
title = Input("title", "", "text", {required:true})
send = Button("Send", @ToAssistant("Send"))
back = Button("Back", @ToAssistant("Back"), "secondary")
annuler = Button("Annuler", @ToAssistant("Annuler"), "tertiary")
]])
				view:finish()
				env.tick()
				Mock.click(view:instanceFor("send"))
				env.tick()
				assert(#events == 0 and view.root:FindFirstChild("ValidationError", true))
				Mock.click(view:instanceFor("back"))
				Mock.click(view:instanceFor("annuler"))
				assert(#events == 2 and events[1].humanFriendlyMessage == "Back")
				assert(events[2].humanFriendlyMessage == "Annuler")
				view:destroy()
			end,
		},
		{
			name = "A complete unbound input can accept a draft before the stream ends",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push('root=Stack([field])\nfield=Input("na')
				env.tick()
				local box = assert(view:instanceFor("field"))
				assert(not box.TextEditable)
				view:push('me")')
				env.tick()
				assert(box.TextEditable)
				Mock.typeText(box, "Bob")
				view:push("\n")
				view:finish()
				local fields = view:getState().forms[""]
				assert(box.Text == "Bob" and fields.name.value == "Bob" and not fields.na)
				view:destroy()
			end,
		},
		{
			name = "Select waits for its binding and keeps a choice made before completion",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push([=[$days="7"
root=Stack([heading,days])
heading=TextContent("days="+$days)
days=Select("days",[SelectItem("7","7 days"),SelectItem("30","30 days")]]=])
				env.tick()
				local trigger = assert(view:instanceFor("days"))
				assert(not trigger.Interactable)
				view:push(",null,null,$days)")
				env.tick()
				Mock.click(trigger)
				env.tick()
				for _, child in view.root:GetDescendants() do
					if child:GetAttribute("OpenUIOption") == "30" then
						Mock.click(child)
						break
					end
				end
				view:finish()
				assert(
					trigger.Text:find("30 days", 1, true) and view:instanceFor("heading").Text == "days=30"
				)
				assert(view:getState().state["$days"] == "30")
				view:destroy()
			end,
		},
		{
			name = "Submit validates every style and reads the last keystroke on click and Enter",
			check = function()
				for _, variant in { "primary", "secondary", "tertiary" } do
					local env, events, reads = Mock.new(), {}, 0
					local view = OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						tools = {
							provider = {
								read = function()
									reads += 1
									return true
								end,
							},
						},
						onAction = function(event)
							table.insert(events, event)
						end,
					})
					view:setResponse(string.format(
						[[
root=Stack([Form("f",Buttons([refresh,send]),[FormControl("Name",field)])])
$x=""
field=Input("n",null,null,{required:true},$x)
send=Button("Submit",@ToAssistant("send "+$x,{n:$x}),"%s")
refresh=Button("Refresh",@Run(q))
q=Query("read",{})
]],
						variant
					))
					Mock.click(view:instanceFor("send"))
					env.tick()
					assert(#events == 0 and view.root:FindFirstChild("ValidationError", true))
					Mock.click(view:instanceFor("refresh"))
					Mock.click(view:instanceFor("refresh"))
					assert(reads == 3)
					for index, value in { "new", "latest" } do
						Mock.typeText(view:instanceFor("field"), value, index == 2)
						if index == 1 then
							Mock.click(view:instanceFor("send"))
						end
						local event = assert(events[index])
						assert(#events == index and event.humanFriendlyMessage == "send " .. value)
						assert(event.params.context.n == value and event.formState.f.n.value == value)
					end
					view:destroy()
				end
			end,
		},
		{
			name = "Fresh responses reset tools while a cosmetic edit keeps completed reads",
			check = function()
				local env, reads, writes = Mock.new(), 0, 0
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							read = function()
								reads += 1
								return "read-" .. reads
							end,
							write = function()
								writes += 1
								return true
							end,
						},
					},
				})
				local source = [[root=Stack([title,status,save])
title=TextContent(q)
status=TextContent(m.status)
save=Button("Save",@Run(m))
q=Query("read",{},"default")
m=Mutation("write",{})]]
				view:setResponse(source)
				Mock.click(view:instanceFor("save"))
				env.tick()
				view:edit('root=Stack([title,status,save,TextContent("extra")])')
				assert(view:instanceFor("status").Text == "success" and reads == 1)
				view:push(source)
				env.tick()
				assert(view:instanceFor("title").Text == "default" and reads == 1)
				assert(view:instanceFor("status").Text == "idle")
				view:finish()
				assert(view:instanceFor("title").Text == "read-2" and reads == 2)
				assert(view:instanceFor("status").Text == "idle" and writes == 1)
				view:destroy()
			end,
		},
		{
			name = "Form mutations validate before any step regardless of variant",
			check = function()
				for _, variant in { "primary", "secondary", "tertiary" } do
					local env, writes, events = Mock.new(), {}, {}
					local view = OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						tools = {
							provider = {
								create = function(args)
									table.insert(writes, args.title)
									return true
								end,
							},
						},
						onAction = function(event)
							table.insert(events, event)
						end,
					})
					view:setResponse(string.format(
						[[
root = Stack([form])
form = Form("ticket", Buttons([save, cancel, reset]), [FormControl("Title", title)])
title = Input("title", "", "text", {required:true}, $title)
$title = ""
m = Mutation("create", {title:$title})
save = Button("Create", Action([@ToAssistant("Creating"), @Run(m)]), "%s")
cancel = Button("Cancel", @ToAssistant("Cancelled"), "secondary")
reset = Button("Reset", @Reset($title))
]],
						variant
					))
					Mock.click(view:instanceFor("save"))
					env.tick()
					assert(
						#writes == 0 and #events == 0 and view.root:FindFirstChild("ValidationError", true)
					)
					Mock.click(view:instanceFor("cancel"))
					assert(#events == 1 and events[1].humanFriendlyMessage == "Cancelled")
					Mock.click(view:instanceFor("reset"))
					env.tick()
					assert(not view.root:FindFirstChild("ValidationError", true))
					Mock.typeText(view:instanceFor("title"), "Fix")
					Mock.click(view:instanceFor("save"))
					assert(#writes == 1 and writes[1] == "Fix")
					view:destroy()
				end
			end,
		},
		{
			name = "Removed fields retain drafts without leaking into submissions",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.action:Connect(function(event)
					table.insert(events, event)
				end)
				local fields =
					'form = Form("signup", Buttons([join]), [FormControl("Name", person)])\nperson = Input("name")'
				view:setResponse('root = Stack([form])\njoin = Button("Join")\n' .. fields)
				Mock.typeText(view:instanceFor("person"), "Ada")
				view:edit('form = Form("signup", Buttons([join]), [FormControl("New", Input("new"))])')
				Mock.click(view:instanceFor("join"))
				assert(
					events[1].formState.signup.name == nil
						and view:getState().forms.signup.name.value == "Ada"
				)
				view:edit(fields)
				assert(view:instanceFor("person").Text == "Ada")
				view:destroy()
			end,
		},
		{
			name = "A provisional input waits for a stable binding and keeps edits over late defaults",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.action:Connect(function(event)
					table.insert(events, event)
				end)
				view:push('root = Stack([field, go])\ngo = Button("Go")\nfield = Input("name", "Your name"')
				env.tick()
				local box = assert(view:instanceFor("field"))
				assert(box.TextEditable == false)
				view:push(', "text", null, $na')
				env.tick()
				assert(box.TextEditable == false)
				view:push("me)\n")
				env.tick()
				assert(box.TextEditable)
				Mock.typeText(box, "Ada")
				view:push('$name = "Jane"')
				view:finish()
				assert(view:instanceFor("field") == box and box.Text == "Ada")
				Mock.click(view:instanceFor("go"))
				assert(events[1].formState["$name"] == "Ada")
				view:destroy()
			end,
		},
		{
			name = "Split actions and object keys preserve the pending root only in the current stream",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:push('root = Stack([TextContent("A"), Button("Go", ')
				env.tick()
				local first = assert(view:instanceFor("root"))
				for _, chunk in { "@To", 'Assistant("go", {ke', "y:1}))])" } do
					view:push(chunk)
					env.tick()
					assert(view:instanceFor("root") == first and first.Parent)
				end
				view:finish()
				assert(view:instanceFor("root") == first and #view._runtime.frame.errors == 0)
				view:push('root = Stack([Button("B", @To')
				env.tick()
				assert(view:instanceFor("root") == nil)
				view:finish()
				assert(view:instanceFor("root") == nil)
				view:destroy()
			end,
		},
		{
			name = "Errors clear once even when the next stream finishes before a tick",
			check = function()
				local env, emitted = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.errors:Connect(function(errors)
					table.insert(emitted, #errors)
				end)
				view:setResponse("root = Stack([Mystery()])")
				view:push("root = Stack(")
				view:push("[Mystery()])")
				view:finish()
				Support.equal(emitted, { 1, 0, 1 }, "Stream diagnostics")
				view:reset()
				view:reset()
				Support.equal(emitted, { 1, 0, 1, 0 }, "Reset clears errors once")
				assert(view:instanceFor("root") == nil and #view._runtime.frame.errors == 0)
				view:destroy()
			end,
		},
		{
			name = "A queued response pauses the previous poll before the next frame",
			check = function()
				local env, calls = Mock.new(), 0
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							read = function()
								calls += 1
								return "online"
							end,
						},
					},
				})
				local source = 'root = TextContent(q)\nq = Query("read", {}, "waiting", 1)'
				view:setResponse(source)
				view:push('root = TextContent("next")')
				env.tick(1.2)
				assert(calls == 1)
				view:reset()
				view:setResponse(source)
				assert(calls == 2)
				view:destroy()
			end,
		},
		{
			name = "streaming actions and Enter wait for completion",
			check = function()
				local env, calls = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							save = function()
								table.insert(calls, "save")
								return true
							end,
						},
					},
					onAction = function(event)
						table.insert(calls, event.humanFriendlyMessage)
					end,
				})
				view:push([[
root = Stack([send, change, link, form])
send = Button("Send", Action([@Run(m), @ToAssistant("Saved")]))
change = Button("Change", @Set($changed, true))
link = Button("Open", @OpenUrl("https://example.com"))
form = Form("test", Buttons([submit]), [FormControl("Title", title)])
title = Input("title", "", "text", {required: true})
submit = Button("Submit")
]])
				env.tick()
				local send = assert(view:instanceFor("send"))
				assert(not send.Active and not send.AutoButtonColor and send.TextTransparency > 0)
				for _, id in { "send", "change", "link", "submit" } do
					view:instanceFor(id).Activated:Fire()
				end
				Mock.typeText(view:instanceFor("title"), "", true)
				env.tick()
				assert(#calls == 0 and view:getState().state["$changed"] == OpenUI.null)
				assert(view.root:FindFirstChild("ValidationError", true) == nil)
				view:push('m = Mutation("save", {})')
				env.tick()
				send.Activated:Fire()
				assert(#calls == 0)
				view:finish()
				assert(view:instanceFor("send") == send and send.Active and send.AutoButtonColor)
				assert(send.TextTransparency == 0)
				Mock.click(send)
				assert(#calls == 2 and calls[1] == "save" and calls[2] == "Saved")
				view:push("root = Stack([])")
				send.Activated:Fire()
				assert(#calls == 2)
				view:destroy()
			end,
		},
		{
			name = "stream chunk boundaries never add growing names to page state",
			check = function()
				local program = [[root = Stack([heading,b])
heading = TextContent("x=" + $days)
$days = "7"
b = Button("Go")]]
				local function replay(chunks: { string })
					local env, events = Mock.new(), {}
					local view = OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						onAction = function(event)
							table.insert(events, event)
						end,
					})
					for _, chunk in chunks do
						view:push(chunk)
						env.tick()
						for name in view:getState().state do
							assert(name == "$days", name)
						end
					end
					view:finish()
					Mock.click(view:instanceFor("b"))
					Support.equal(events[1].formState, OpenUI.object({ ["$days"] = "7" }), "Go page state")
					view:destroy()
				end
				local bytes = {}
				for index = 1, #program do
					bytes[index] = program:sub(index, index)
				end
				replay(bytes)
				for split = 0, #program do
					replay({ program:sub(1, split), program:sub(split + 1) })
				end
			end,
		},
		{
			name = "a late program fence drops outside defaults and keeps user input",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					onAction = function(event)
						table.insert(events, event)
					end,
				})
				view:push([[
root = Stack([draft, Button("Outside")])
$visible = "stray"
$draft = "initial"
draft = Input("draft", "", "text", null, $draft)
]])
				env.tick()
				assert(view:getState().state["$visible"] == "stray")
				Mock.typeText(view:instanceFor("draft"), "typed")
				view:push([[
```openui
root = Stack([draft, go])
$draft = "inside"
draft = Input("draft", "", "text", null, $draft)
go = Button("Go")
```
]])
				env.tick()
				assert(view:getState().state["$visible"] == nil)
				view:finish()
				assert(view:instanceFor("draft").Text == "typed")
				Mock.click(view:instanceFor("go"))
				assert(events[1].formState["$visible"] == nil and events[1].formState["$draft"] == "typed")
				view:destroy()
			end,
		},
		{
			name = "required checkbox and switch groups reject empty selections on submit",
			check = function()
				for _, group in
					{
						'CheckBoxGroup("choices", [CheckBoxItem("Airlock", "", "airlock")], {required: true})',
						'SwitchGroup("choices", [SwitchItem("Airlock", "", "airlock")], null, null, {required: true})',
					}
				do
					local env, events = Mock.new(), {}
					local view = OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						onAction = function(event)
							table.insert(events, event)
						end,
					})
					view:setResponse([[
root = Stack([Form("test", Buttons([save]), [FormControl("Choices", group)])])
save = Button("Save")
group = ]] .. group)
					local option
					for _, child in view:instanceFor("group"):GetDescendants() do
						if child:GetAttribute("OpenUIOption") == "airlock" then
							option = child
							break
						end
					end
					assert(option)
					local function click(control: any)
						Mock.click(control)
						env.tick()
					end
					local save = assert(view:instanceFor("save"))
					click(save)
					assert(
						view.root:FindFirstChild("ValidationError", true).Text
							== "At least one option is required"
					)
					assert(#events == 0)
					click(option)
					click(save)
					assert(#events == 1 and events[1].formState.test.choices.value.airlock == true)
					assert(view.root:FindFirstChild("ValidationError", true) == nil)
					click(option)
					click(save)
					assert(#events == 1 and view.root:FindFirstChild("ValidationError", true))
					view:destroy()
				end
			end,
		},
		{
			name = "serialized action source keeps state references, grouping and captured Each rows",
			check = function()
				local env, events = Mock.new(), {}
				local library = OpenUI.getLibrary()
				local source = [[
root = Stack([increment, reset, @Each(rows, "row", Button(row.name, @Set($n, $n + (row.delta - offset))))])
$n = 0
offset = half * 2
half = 1
increment = Button("Increment", Action([@Set($n, $n + (3 - offset)), @ToAssistant("Count: " + $n)]))
reset = Button("Reset", @Reset($n))
rows = [{ name: "First", delta: 5 }, { name: "Second", delta: 9 }]
]]
				local parsed = OpenUI.Parser.new(library):parse(source)
				local serialized = OpenUI.Serializer.tree(parsed, library, parsed.state)
				assert(serialized:find("$n + (3 - offset)", 1, true), serialized)
				assert(serialized:find("@Reset($n)", 1, true), serialized)
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					onAction = function(event)
						table.insert(events, event)
					end,
				})
				view:setResponse(serialized)
				assert(#view._runtime.frame.errors == 0, serialized)
				local function click(id: string)
					Mock.click(assert(view:instanceFor(id)))
					env.tick()
					return view:getState().state["$n"]
				end
				assert(click("increment") == 1)
				assert(click("increment") == 2)
				assert(events[2].humanFriendlyMessage == "Count: 1")
				assert(click("reset") == 0)
				local buttons = {}
				for _, item in view:instanceFor("root"):GetChildren() do
					if item:IsA("TextButton") then
						buttons[item.Text] = item.Name
					end
				end
				assert(click(assert(buttons.First)) == 3)
				assert(click(assert(buttons.Second)) == 10)
				view:destroy()
			end,
		},
		{
			name = "rejected custom actions are empty plans and plain buttons still send their labels",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					library = Support.library,
					onAction = function(event)
						table.insert(events, event)
					end,
				})
				view:setResponse([[
root = Stack([copy, badLiteral, missing, plain])
$input = 17
copy = Button("Copy", @CopyToClipboard($input))
badLiteral = Button("Wrong", @CopyToClipboard(17))
missing = Button("Missing", @CopyToClipboard())
plain = Button("Continue")
]])
				for _, id in { "copy", "badLiteral", "missing" } do
					local control = assert(view:instanceFor(id))
					Mock.click(control)
					env.tick()
					assert(#events == 0, id)
				end
				assert(#view._runtime.frame.errors > 0)
				Mock.click(assert(view:instanceFor("plain")))
				env.tick()
				assert(#events == 1 and events[1].type == "continue_conversation")
				assert(events[1].humanFriendlyMessage == "Continue")
				view:destroy()
			end,
		},
		{
			name = "coalesces chunks and retains named nodes on late siblings and finish",
			check = function()
				local env = Mock.new()
				local parent = env.Instance.new("Frame")
				local view = OpenUI.mount(parent, { env = env, library = Support.library })
				view:push("root = Stack([late, tail])\n")
				view:push('tail = Text("Tail")\n')
				assert(view:instanceFor("tail") == nil)
				env.tick()
				local tail = assert(view:instanceFor("tail"))
				assert(tail.Text == "Tail" and view:instanceFor("late") == nil)
				assert(view.content:FindFirstChild("PendingContent") == nil)
				view:push('late = Text("Earlier")\n')
				env.tick()
				assert(view:instanceFor("tail") == tail)
				assert(view:instanceFor("late").LayoutOrder < tail.LayoutOrder)
				view:finish()
				assert(view:instanceFor("tail") == tail)
				view:edit('tail = Text("Edited")')
				assert(view:instanceFor("tail") == tail and tail.Text == "Edited")
				view:destroy()
				assert(#parent:GetChildren() == 0)
			end,
		},
		{
			name = "pending placeholder is opt-in and removed at finish",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					library = Support.library,
					placeholders = true,
				})
				view:push("root = Stack([pending])\n")
				env.tick()
				assert(view.content:FindFirstChild("PendingContent"))
				view:finish()
				assert(view.content:FindFirstChild("PendingContent") == nil)
				view:destroy()
			end,
		},
		{
			name = "signup validates both fields and submits only the signup form",
			check = function()
				local env, events = Mock.new(), {}
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view.action:Connect(function(event)
					table.insert(events, event)
				end)
				view:setResponse([[
root = Stack([signup, other])
signup = Form("signup", Buttons([join]), [FormControl("Name", person), FormControl("Email", email)])
person = Input("name", "", "text", {required: true})
email = Input("email", "", "text", {email: true}, "invalid")
join = Button("Join", Action([@ToAssistant("Join")]))
other = Form("other", Buttons([Button("Save")]), [FormControl("Note", note)])
note = Input("note")
]])
				local function submit()
					Mock.click(assert(view:instanceFor("join")))
					env.tick()
				end
				submit()
				assert(#events == 0)
				for _, id in { "person", "email" } do
					assert(view:instanceFor(id).Parent:FindFirstChild("ValidationError"))
				end
				Mock.typeText(view:instanceFor("note"), "draft")
				Mock.typeText(view:instanceFor("person"), "Ada")
				Mock.typeText(view:instanceFor("email"), "ada@example.org")
				submit()
				assert(#events == 1 and view:getState().forms.other.note.value == "draft")
				local state = events[1].formState
				assert(state.other == nil and state.signup.name.value == "Ada")
				assert(state.signup.email.value == "ada@example.org")
				view:destroy()
			end,
		},
		{
			name = "native submit validates all nine rules and Enter submits the corrected form",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				local events = {}
				view.action:Connect(function(event)
					table.insert(events, event)
				end)
				local cases = {
					{ "required: true", "", "yes" },
					{ "email: true", "wrong", "a@b.co" },
					{ "url: true", "openui.com", "https://openui.com" },
					{ "numeric: true", "no", "2" },
					{ "min: 5", "4", "5" },
					{ "max: 5", "6", "5" },
					{ "minLength: 3", "hi", "hey" },
					{ "maxLength: 3", "long", "yes" },
					{ 'pattern: "^[A-Z]+$"', "abc", "ABC" },
				}
				local statements, controls = {}, {}
				for index, case in cases do
					table.insert(controls, "control" .. index)
					table.insert(
						statements,
						string.format('control%d = FormControl("Field %d", field%d)', index, index, index)
					)
					table.insert(
						statements,
						string.format(
							'field%d = Input("f%d", "", "text", {%s}, "%s")',
							index,
							index,
							case[1],
							case[2]
						)
					)
				end
				view:setResponse(
					'root = Stack([form])\nform = Form("test", Buttons([save]), ['
						.. table.concat(controls, ",")
						.. '])\nsave = Button("Save", Action([@ToAssistant("Save")]))\n'
						.. table.concat(statements, "\n")
				)
				Mock.click(assert(view:instanceFor("save")))
				env.tick()
				assert(#events == 0)
				for index, case in cases do
					local field = assert(view:instanceFor("field" .. index))
					assert(
						field.Parent:FindFirstChild("ValidationError"),
						"missing validation rule " .. case[1]
					)
					Mock.typeText(field, case[3], index == #cases)
				end
				env.tick()
				assert(#events == 1 and events[1].formState.test.f9.value == "ABC")
				assert(view:instanceFor("field1").Parent:FindFirstChild("ValidationError") == nil)
				view:destroy()
			end,
		},
		{
			name = "creating a ticket resets the fields and clears validation until the next submit",
			check = function()
				local env, rows = Mock.new(), {}
				local reject = true
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							list_tickets = function()
								return OpenUI.object({ rows = table.clone(rows) })
							end,
							create_ticket = function(args)
								assert(not reject, "Create failed")
								table.insert(
									rows,
									OpenUI.object({ title = args.title, priority = args.priority })
								)
								return OpenUI.object({ id = #rows })
							end,
						},
					},
				})
				view:setResponse([[
root = Stack([form, ticketsTable])
$title = ""
$priority = "medium"
tickets = Query("list_tickets", {}, {rows: []})
created = Mutation("create_ticket", {title: $title, priority: $priority})
form = Form("create", Buttons([submit]), [FormControl("Title", title), FormControl("Priority", priority)])
title = Input("title", "Ticket title", "text", {required: true}, $title)
priority = Select("priority", [SelectItem("medium", "Medium"), SelectItem("high", "High")], null, null, $priority)
submit = Button("Create", Action([@Run(created), @Run(tickets), @Reset($title, $priority)]), "primary")
ticketsTable = Table([Col("Title", tickets.rows.title), Col("Priority", tickets.rows.priority)])
]])
				local title = view:instanceFor("title")
				local submit = view:instanceFor("submit")
				local function clickCreate()
					Mock.click(submit)
					env.tick()
				end
				clickCreate()
				assert(title.Parent:FindFirstChild("ValidationError"))
				Mock.typeText(title, "Fix airlock")
				view._runtime:set("$priority", "high")
				clickCreate()
				assert(#rows == 0 and title.Text == "Fix airlock")
				reject = false
				clickCreate()
				assert(#rows == 1 and rows[1].priority == "high")
				assert(
					view:instanceFor("ticketsTable"):FindFirstChild("Row_1_1_text", true).Text
						== "Fix airlock"
				)
				assert(title.Text == "" and view:getState().state["$priority"] == "medium")
				assert(title.Parent:FindFirstChild("ValidationError") == nil)
				clickCreate()
				assert(#rows == 1 and title.Parent:FindFirstChild("ValidationError"))
				view:destroy()
			end,
		},
		{
			name = "an edit and state restore retain the mounted TextBox",
			check = function()
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:setResponse(
					'root = Stack([field, status])\nfield = Input("callsign", "Callsign")\nstatus = TextContent("Ready")'
				)
				local field = assert(view:instanceFor("field"))
				Mock.typeText(field, "Fox")
				view:edit('status = TextContent("Connected")')
				assert(view:instanceFor("field") == field and field.Text == "Fox")
				local saved = view:getState()
				Mock.typeText(field, "Raven")
				view:setState(saved)
				assert(view:instanceFor("field") == field and field.Text == "Fox")
				assert(view:instanceFor("status").Text == "Connected")
				view:destroy()
			end,
		},
	})
end
