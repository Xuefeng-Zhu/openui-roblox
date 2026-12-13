--!strict

local fs = require("@lune/fs")
local OpenUI = require("../src")
local Json = require("../src/lang/json")
local Model = require("../src/lang/model")
local Parser = require("../src/lang/parser")
local Support = require("./support")
local Validation = require("../src/lang/validation")

local function parser(): Parser.Parser
	return Parser.new(Support.library, Support.functions)
end

local function root(result: Model.Result): Model.Element
	return assert(result.root, "Expected a root component")
end

return function(): Support.Counts
	return Support.run("Language unit tests", {
		{
			name = "Recovery recognizes an adjacent component without a comma",
			check = function()
				local source = 'root=Stack([Text("ok"), Text(1 + ) Text("last")])'
				local result = parser():parse(source)
				local children = root(result).props.children
				assert(#children == 2 and children[1].props.text == "ok" and children[2].props.text == "last")
				local issue = assert(result.errors[1])
				assert(#result.errors == 1 and issue.code == "parse-failed")
				assert(issue.position and issue.position.offset == source:find("Text(1", 1, true))
			end,
		},
		{
			name = "Repeated edits coalesce diagnostics until a repair or new stream",
			check = function()
				local counts = {}
				local runtime = OpenUI.Runtime.new({
					onErrors = function(errors)
						table.insert(counts, #errors)
					end,
				})
				local bad = "root=Stack([Mystery()])"
				runtime:mount(bad)
				runtime:mount(bad)
				runtime:merge(bad)
				runtime:merge("root=Stack([])")
				runtime:merge(bad)
				runtime:push(bad)
				runtime:finish()
				Support.equal(counts, { 1, 0, 1, 0, 1 }, "Diagnostic lifetime")
			end,
		},
		{
			name = "URL validation checks IPv6 group counts, compression and port separators",
			check = function()
				for _, host in
					{ "[::]", "[::1]:443", "[2001:db8::1]", "[::ffff:192.0.2.1]", "[1:2:3:4:5:6:7:8]" }
				do
					assert(not Validation.check("https://" .. host .. "/", { url = true }), host)
				end
				for _, host in
					{
						"[:::]",
						"[::1]443",
						"[::1]:65536",
						"[::1::2]",
						"[1:2]",
						"[::ffff:300.0.0.1]",
						"[1:2:3:4:5:6:7:8::]",
					}
				do
					assert(Validation.check("https://" .. host, { url = true }), host)
				end
			end,
		},
		{
			name = "A host comparator can supply mixed-script string ordering for Sort",
			check = function()
				local library = table.clone(Support.library)
				local order = { ["כ"] = 1, ["ך"] = 2, ["ก"] = 3, ["ア"] = 4, ["い"] = 5 }
				library.compareStrings = function(a, b)
					return order[a] - order[b]
				end
				local custom = Parser.new(library)
				local result =
					custom:parse('root=Stack([Table([Col("x",@Sort(["い","ア","ך","כ","ก"],""))])])')
				local data = root(result).props.children[1].props.columns[1].props.data
				Support.equal(data, { "כ", "ך", "ก", "ア", "い" }, "Host ordering")
			end,
		},
		{
			name = "An independent query survives a heading edit without refetching",
			check = function()
				local calls = 0
				local runtime = OpenUI.Runtime.new({
					tools = {
						provider = {
							read = function(args)
								calls += 1
								assert(args.n == 8)
								return args.n
							end,
						},
					},
				})
				runtime:mount(
					'root = TextContent("old")\nn = 8\nq = Query("read", {n:n}, {})\nm = Mutation("write", {id:id})\nid = 1'
				)
				local result = runtime:merge('root = TextContent("new")')
				assert(root(result).props.text == "new" and #result.statements == 5)
				assert(calls == 1 and runtime:toolStatus("q") and runtime:toolStatus("m"))
				result = runtime:merge("q = null\nm = null")
				assert(#result.statements == 1 and not runtime:toolStatus("q") and calls == 1)
			end,
		},
		{
			name = "A multiline conditional keeps its pending component until its branches arrive",
			check = function()
				local stream = parser()
				stream:push('root = Text("before")')
				local pending = stream:push('\n ? Text("yes") :\n')
				assert(pending.incomplete and root(pending).props.text == "before")
				stream:push('false ? Text("no") :\nText("last")')
				assert(root(stream:finish()).props.text == "yes")
				stream:push('root = false ? Text("yes") :\n')
				assert(stream:finish().root == nil)
			end,
		},
		{
			name = "Malformed component expressions drop one sibling and report its position",
			check = function()
				local result = parser():parse('root = Stack([Text("a"),Text("b" + ),Text("c")])')
				local children = root(result).props.children
				assert(#children == 2 and children[1].props.text == "a" and children[2].props.text == "c")
				assert(#result.errors == 1 and result.errors[1].code == "parse-failed")
				assert(result.errors[1].position and result.errors[1].statementId == "root")
			end,
		},
		{
			name = "Partial strings and escapes",
			check = function()
				local stream = parser()
				local partial = stream:push([=[root = Text("hello\]=])
				assert(partial.incomplete)
				assert(root(partial).props.text == "hello\\")
				partial = stream:push([=[n\uD83D\u]=])
				assert(partial.incomplete)
				assert(root(stream:push([=[DE00")]=])).props.text == "hello\n😀")
				assert(not stream:finish().incomplete)
			end,
		},
		{
			name = "Partial call retains finished array children",
			check = function()
				local stream = parser()
				local partial = stream:push('root = Stack([Text("ready"), Text(')
				assert(partial.incomplete)
				local children = root(partial).props.children
				assert(#children == 1 and children[1].props.text == "ready")
				local completed = stream:push('"next")])')
				assert(not completed.incomplete)
				assert(root(completed).props.children[2].props.text == "next")
			end,
		},
		{
			name = "Forward references omit pending children and reuse completed statements",
			check = function()
				local stream = parser()
				local first = stream:push("root = Stack([title, null])\n")
				Support.equal(first.unresolved, { "title" }, "Pending reference")
				Support.equal(root(first).props.children, { Model.null }, "Only explicit null is present")
				local second = stream:push('title = Text("Here")\n')
				assert(#second.unresolved == 0)
				local child = root(second).props.children[1]
				assert(child.id == "title" and child.props.text == "Here")
				local third = stream:push('other = Text("unused")')
				assert(second.statements[1] == third.statements[1], "The compiled root should be reused")
			end,
		},
		{
			name = "Incomplete duplicate leaves the completed definition visible",
			check = function()
				local stream = parser()
				local partial =
					stream:push('root = Stack([title])\ntitle = Text("first")\ntitle = Text("last')
				assert(root(partial).props.children[1].props.text == "first")
				assert(root(stream:finish()).props.children[1].props.text == "last")
			end,
		},
		{
			name = "CRLF and multiline ternary across every split point",
			check = function()
				local source =
					'root = true\r\n  // comment\r\n  ; ? Text(data.label)\r\n  : {label: "else"}\r\ndata = {label: "yes"}'
				local stream = parser()
				local expected = stream:parse(source)
				assert(root(expected).props.text == "yes")
				for index = 0, #source do
					stream:begin()
					stream:push(source:sub(1, index))
					stream:push(source:sub(index + 1))
					local actual = stream:finish()
					Support.equal(
						Support.summarize(actual),
						Support.summarize(expected),
						"Tree at split " .. index
					)
					Support.equal(actual.statements, expected.statements, "Statements at split " .. index)
					Support.equal(actual.errors, expected.errors, "Diagnostics at split " .. index)
				end
			end,
		},
		{
			name = "only double-quoted strings shield a program fence",
			check = function()
				local singleQuoted = [[root = Text('outside
```openui
root = Text("inside")
```
still outside')]]
				local doubleQuoted = [[root = Text("outside
```openui
root = Text('inside')
```
still outside")]]
				local stream = parser()
				local expected = stream:parse(singleQuoted)
				assert(#expected.errors == 0 and root(expected).props.text == "inside")
				for split = 0, #singleQuoted do
					stream:begin()
					stream:push(singleQuoted:sub(1, split))
					stream:push(singleQuoted:sub(split + 1))
					assert(root(stream:finish()).props.text == "inside")
				end
				assert(
					root(stream:parse(doubleQuoted)).props.text
						== "outside\n```openui\nroot = Text('inside')\n```\nstill outside"
				)
			end,
		},
		{
			name = "a discarded stream default restores the previous settled value",
			check = function()
				local runtime = OpenUI.Runtime.new({ library = Support.library })
				runtime:mount('root = Text($visible)\n$visible = "settled"')
				runtime:push('root = Text($visible)\n$visible = "stray"\n')
				assert(runtime:snapshot().state["$visible"] == "stray")
				runtime:push('```openui\nroot = Text("inside")\n```')
				assert(root(runtime:finish()).props.text == "inside")
				assert(runtime:snapshot().state["$visible"] == "settled")
			end,
		},
		{
			name = "Stored message framing handles retries and preserves trailing section text",
			check = function()
				local source =
					'root = Text("cut]]>openui:content?library=test%401.0\r\nroot = Stack([body])\r\n]]>openui:end\r\nbody = Text("kept")\r\n]]>openui:context\r\n{"count":2}'
				local decoded = OpenUI.Source.readMessage(source)
				assert(decoded.complete and decoded.attributes.library == "test@1.0")
				assert(
					decoded.context.count == 2
						and decoded.content == 'root = Stack([body])\nbody = Text("kept")'
				)
				local stream = parser()
				for index = 1, #source do
					stream:push(source:sub(index, index))
				end
				local result = stream:finish()
				assert(#result.errors == 0 and root(result).props.children[1].props.text == "kept")
				Support.equal(
					result.statements,
					stream:parse(source).statements,
					"Stored message stream parity"
				)
				local stored =
					OpenUI.Source.writeMessage(decoded.content, decoded.context, decoded.attributes, true)
				Support.equal(OpenUI.Source.readMessage(stored), decoded, "Stored message round trip")
			end,
		},
		{
			name = "An inline context marker is literal source text",
			check = function()
				local text = "example ]]>openui:context"
				local frame = parser():push('root = Text("' .. text .. '")')
				assert(not frame.incomplete and root(frame).props.text == text)
			end,
		},
		{
			name = "Deep expressions succeed within the parser limit",
			check = function()
				local input = "root = " .. string.rep("(", 128) .. 'Text("deep")' .. string.rep(")", 128)
				assert(root(parser():parse(input)).props.text == "deep")
				local excessive = "root = " .. string.rep("(", 200) .. 'Text("deep")' .. string.rep(")", 200)
				local failed = parser():parse(excessive)
				assert(failed.root == nil and failed.errors[1].code == "parse-exception")
				assert(failed.errors[1].position ~= nil)
			end,
		},
		{
			name = "A fence-like line inside a double-quoted literal stays part of the string",
			check = function()
				local source = '```openui-lang\nroot = Text("before\n```\nafter")\n```'
				assert(root(parser():parse(source)).props.text == "before\n```\nafter")
			end,
		},
		{
			name = "Diagnostic positions survive fence extraction and CRLF",
			check = function()
				local input =
					'Introduction\r\n```openui-lang\r\nroot = Stack([\r\n  Missing("oops")\r\n])\r\n```'
				local result = parser():parse(input)
				local issue = assert(result.errors[1])
				assert(issue.code == "unknown-component" and issue.statementId == "root")
				Support.equal(issue.position, {
					offset = input:find("Missing", 1, true),
					line = 4,
					column = 3,
				}, "Diagnostic position")
			end,
		},
		{
			name = "All nine form validation rules accept and reject representative values",
			check = function()
				local cases: { { rule: Model.Object, valid: Model.Value, invalid: Model.Value } } = {
					{ rule = { required = true }, valid = false, invalid = Model.null },
					{ rule = { email = true }, valid = "user@example.com", invalid = "user @example.com" },
					{
						rule = { url = true },
						valid = "https://example.com:443/path",
						invalid = "relative/path",
					},
					{ rule = { numeric = true }, valid = "3.5px", invalid = "NaN" },
					{ rule = { minLength = 2 }, valid = "😀", invalid = "a" },
					{ rule = { maxLength = 2 }, valid = { 1, 2 }, invalid = { 1, 2, 3 } },
					{ rule = { min = 2 }, valid = 2, invalid = 1.9 },
					{ rule = { max = 4 }, valid = 4, invalid = "4.1px" },
					{ rule = { pattern = "^(AB|CD)\\d{2}$" }, valid = "CD12", invalid = "CD1" },
				}
				for _, case in cases do
					local name = tostring(next(case.rule))
					assert(Validation.check(case.valid, case.rule) == nil, name .. " rejected a valid value")
					assert(
						Validation.check(case.invalid, case.rule) ~= nil,
						name .. " accepted an invalid value"
					)
				end
			end,
		},
		{
			name = "Sort follows numeric and collation ordering on mixed values",
			check = function()
				local source =
					'root = Stack([Table([Col("sort", [@Sort([9, 10, "2,500"], ""), @Sort(["É", "e", "é", "E", "Z"], "")])])])'
				local children = root(parser():parse(source)).props.children
				local data = children[1].props.columns[1].props.data
				Support.equal(data, { { 9, 10, "2,500" }, { "e", "E", "é", "É", "Z" } }, "Mixed sort")
				local items = {}
				for index = 80, 1, -1 do
					table.insert(items, tostring(index))
				end
				local large = 'root = Stack([Table([Col("sort", @Sort(['
					.. table.concat(items, ",")
					.. '], ""))])])'
				local sorted = root(parser():parse(large)).props.children[1].props.columns[1].props.data
				for index, value in sorted do
					assert(index == value)
				end
				assert(#sorted == 80)
			end,
		},
		{
			name = "Sort matches en-US localeCompare for Greek case and canonical accents",
			check = function()
				-- Node's en-US localeCompare gives equal weights to the composed and decomposed spellings.
				local latin = { "É", "E\u{301}", "é", "e\u{301}", "E", "e", "è", "ê", "ë", "Z" }
				local cases = {
					{
						input = { "Ω", "ω", "Σ", "ς", "σ", "Β", "β", "Ά", "α", "Α", "ά" },
						expected = { "α", "Α", "ά", "Ά", "β", "Β", "σ", "Σ", "ς", "ω", "Ω" },
					},
					{
						input = latin,
						expected = { "e", "E", "é", "e\u{301}", "É", "E\u{301}", "è", "ê", "ë", "Z" },
					},
					{
						input = latin,
						direction = "desc",
						expected = { "Z", "ë", "ê", "è", "É", "E\u{301}", "é", "e\u{301}", "E", "e" },
					},
					{
						input = { "ΐ", "Ϊ", "ι\u{308}\u{301}", "ϊ", "Ι\u{308}", "Ί", "ί", "Ι", "ι" },
						expected = {
							"ι",
							"Ι",
							"ί",
							"Ί",
							"ϊ",
							"Ϊ",
							"Ι\u{308}",
							"ΐ",
							"ι\u{308}\u{301}",
						},
					},
					{
						input = { "áa", "aà", "ÀA", "aa", "aü", "a\u{308}a", "Aa", "aá" },
						expected = { "aa", "Aa", "aá", "aà", "áa", "ÀA", "a\u{308}a", "aü" },
					},
				}
				for _, case in cases do
					local source = string.format(
						'root = Stack([Table([Col("sort", @Sort(%s, "", "%s"))])])',
						Json.encode(case.input),
						case.direction or "asc"
					)
					local data = root(parser():parse(source)).props.children[1].props.columns[1].props.data
					Support.equal(data, case.expected, source)
				end
			end,
		},
		{
			name = "Sort matches the generated Node English collation fixture",
			check = function()
				local fixture = Json.decode(fs.readFile("tests/fixtures/sort-en.json"))
				for _, case in fixture.cases do
					local source = string.format(
						'root = Stack([Table([Col("sort", @Sort(%s, "", "%s"))])])',
						Json.encode(case.input),
						case.direction
					)
					local actual = root(parser():parse(source)).props.children[1].props.columns[1].props.data
					assert(#actual == #case.expected, case.name .. " length")
					for index, expected in case.expected do
						Support.equal(actual[index], expected, case.name .. " at " .. index)
					end
				end
			end,
		},
		{
			name = "Built-in field paths index arrays inside rows",
			check = function()
				local source =
					'root = Stack([Table([Col("filter", @Filter([{data: [1]}, {data: [2]}], "data.0", "==", 2).data)])])'
				local data = root(parser():parse(source)).props.children[1].props.columns[1].props.data
				Support.equal(data, { { 2 } }, "Nested field path")
			end,
		},
		{
			name = "Merge respects multiline expressions, deletion and state declarations",
			check = function()
				local stream = parser()
				local current =
					'root = Stack([body, stale])\nbody = Text("Old")\nstale = Text("Remove")\n$draft = "saved"'
				local patch =
					'root = Stack([body, extra])\nbody = true\n  ? Text("New")\n  : Text("Other")\nstale = null\nextra = Text($draft)'
				local result = stream:parse(stream:merge(current, patch))
				local children = root(result).props.children
				assert(#result.statements == 4 and #result.errors == 0)
				assert(children[1].props.text == "New" and children[2].props.text == "saved")
				assert(result.state["$draft"] == "saved")
			end,
		},
		{
			name = "Edits retain independent tools and their arguments",
			check = function()
				local stream = parser()
				local current = [[root = Stack([panel, title, save])
panel = Text(obsolete)
obsolete = Query("old", discardedArgs)
discardedArgs = {id: 0}
title = Text(details)
details = Query("read", {id: inventory.id}, "Loading")
inventory = Query("list", {})
save = Button("Save", @Run(saving))
saving = Mutation("save", args)
args = {value: "Ready"}
$draft = "saved"]]
				local result = stream:parse(stream:merge(current, "root = Stack([title, save])"))
				local names = {}
				for index, statement in result.statements do
					names[index] = statement.id
				end
				Support.equal(names, {
					"root",
					"obsolete",
					"discardedArgs",
					"title",
					"details",
					"inventory",
					"save",
					"saving",
					"args",
					"$draft",
				}, "Remaining statements")
				assert(#result.errors == 0)
			end,
		},
		{
			name = "A sibling edit preserves a statement finished with implicit brackets",
			check = function()
				local runtime = OpenUI.Runtime.new({ library = Support.library })
				local start = 'root = Stack([body])\nbody = Stack([Text("Old")'
				runtime:push(start)
				assert(runtime:finish().incomplete)
				local edited = runtime:merge('root = Stack([body, extra])\nextra = Text("New")')
				local batch = parser():parse(
					'root = Stack([body, extra])\nbody = Stack([Text("Old")])\nextra = Text("New")'
				)
				Support.equal(root(edited), root(batch), "Rendered sibling edit")
				assert(#edited.errors == 0 and #edited.unresolved == 0 and not edited.incomplete)
			end,
		},
		{
			name = "A sibling edit preserves a truncated string and a trailing escape",
			check = function()
				for _, pair in
					{
						{ 'body = Text("Old', 'body = Text("Old")' },
						{ [[body = Text('Old\]], [[body = Text('Old\\')]] },
					}
				do
					local runtime = OpenUI.Runtime.new({ library = Support.library })
					runtime:push("root = Stack([body])\n" .. pair[1])
					local settled = runtime:finish()
					assert(settled.incomplete)
					local edited = runtime:merge('root = Stack([body, extra])\nextra = Text("New")')
					local batch =
						parser():parse("root = Stack([body, extra])\n" .. pair[2] .. '\nextra = Text("New")')
					Support.equal(root(edited), root(batch), "Rendered sibling edit")
					Support.equal(
						root(edited).props.children[1],
						root(settled).props.children[1],
						"Original text"
					)
					assert(#edited.errors == 0 and #edited.unresolved == 0 and not edited.incomplete)
				end
			end,
		},
		{
			name = "Yielding queries are independent and discard stale results",
			check = function()
				local pending: thread? = nil
				local calls = {}
				local runtime = OpenUI.Runtime.new({
					library = Support.library,
					tools = {
						provider = {
							search = function(args: Model.Object): string
								table.insert(calls, args.term)
								if args.term == "old" then
									pending = coroutine.running()
									coroutine.yield()
								end
								return args.term
							end,
							other = function(): string
								table.insert(calls, "other")
								return "ready"
							end,
						},
					},
				})
				local source = [=[root = Stack([Text(results), Text(side)])
$term = "old"
results = Query("search", {term: $term}, "waiting")
side = Query("other", {}, "waiting")]=]
				runtime:push(source)
				assert(#calls == 0)
				runtime:finish()
				Support.equal(calls, { "old", "other" }, "Independent query starts")
				assert(root(runtime.frame).props.children[2].props.text == "ready")
				assert(assert(runtime:toolStatus("results")).__openui_loading)
				runtime:set("$term", "new")
				assert(root(runtime.frame).props.children[1].props.text == "new")
				assert(coroutine.resume(assert(pending)))
				assert(root(runtime.frame).props.children[1].props.text == "new")
			end,
		},
		{
			name = "Refresh intervals remain unique when the scheduler has no cancellation",
			check = function()
				local calls = 0
				local scheduled: { () -> () } = {}
				local runtime = OpenUI.Runtime.new({
					library = Support.library,
					tools = {
						provider = {
							tick = function()
								calls += 1
								return tostring(calls)
							end,
						},
						scheduler = {
							spawn = function(work)
								work()
							end,
							delay = function(seconds, work)
								assert(seconds == 30)
								table.insert(scheduled, work)
								return nil
							end,
						},
					},
				})
				runtime:mount('root = Text(result)\nresult = Query("tick", {}, "waiting", 30)')
				runtime:set("$unrelated", true)
				assert(calls == 1 and #scheduled == 1)
				scheduled[1]()
				assert(calls == 2 and #scheduled == 2 and root(runtime.frame).props.text == "2")
				runtime:begin()
				scheduled[2]()
				assert(calls == 2 and #scheduled == 2)
			end,
		},
		{
			name = "Yielding mutation rejects duplicates and stops the failed action",
			check = function()
				local pending: thread? = nil
				local calls, events = 0, {}
				local runtime = OpenUI.Runtime.new({
					library = Support.library,
					onEvent = function(event)
						table.insert(events, event)
					end,
					tools = {
						provider = {
							save = function()
								calls += 1
								pending = coroutine.running()
								coroutine.yield()
								error("Offline")
							end,
						},
					},
				})
				local response = runtime:mount([=[root = Stack([Button("Save", plan), Text(saving.status)])
plan = Action([@Run(saving), @ToAssistant("Saved")])
saving = Mutation("save", {})]=])
				local action = root(response).props.children[1].props.action
				local completed: boolean? = nil
				coroutine.wrap(function()
					completed = runtime:press(action, "Save")
				end)()
				assert(root(runtime.frame).props.children[2].props.text == "loading")
				assert(not runtime:press(action, "Save"))
				assert(coroutine.resume(assert(pending)))
				assert(completed == false and calls == 1 and #events == 0)
				assert(root(runtime.frame).props.children[2].props.text == "error")
				assert(runtime.frame.errors[1].code == "tool-error")
			end,
		},
		{
			name = "A frame callback can write state without losing the newer frame",
			check = function()
				local runtime: OpenUI.Runtime
				runtime = OpenUI.Runtime.new({
					library = Support.library,
					onFrame = function(frame)
						if frame.state["$title"] == "default" then
							runtime:set("$title", "written")
						end
					end,
				})
				local frame = runtime:mount('root = Text($title)\n$title = "default"')
				assert(root(frame).props.text == "written" and root(runtime.frame).props.text == "written")
			end,
		},
		{
			name = "An invalid field blocks submit even when a valid field shares its name",
			check = function()
				local runtime = OpenUI.Runtime.new({ library = Support.library })
				runtime:mount('root = Button("Save")')
				runtime:registerField({
					name = "name",
					scope = "form",
					initial = "",
					rules = { required = true },
					componentType = "input",
				})
				runtime:registerField({
					name = "name",
					scope = "form",
					initial = "Ready",
					rules = {},
					componentType = "input",
				})
				local completed, failures = runtime:press(nil, "Save", "form", true)
				assert(not completed and assert(failures).name ~= nil)
			end,
		},
		{
			name = "LibrarySpec keeps positional key order after table edits",
			check = function()
				local library = OpenUI.LibrarySpec.new([=[
					{"root":"Panel","schema":{"properties":{"Panel":{"properties":{
						"z":{"type":"string"},"a":{"type":"number"},"obsolete":{"type":"number"}
					}}}}}
				]=])
				local properties = library.document.schema.properties.Panel.properties
				properties.obsolete = nil
				properties.added = { type = "boolean" }
				local updated = OpenUI.LibrarySpec.new(library.document)
				Support.equal(updated.components.Panel.keys, { "z", "a", "added" }, "Positional properties")
				local frame = OpenUI.Parser.new(updated):parse('root = Panel("hello", 2, true)')
				assert(
					root(frame).props.z == "hello"
						and root(frame).props.a == 2
						and root(frame).props.added == true
				)
				assert(not pcall(OpenUI.LibrarySpec.new, { root = "Missing" }))
			end,
		},
		{
			name = "Public API loads the bundled library without a filesystem",
			check = function()
				local stream = OpenUI.Parser.new()
				local names = Model.keys(stream.library.components)
				assert(#names == 84, "Wrong bundled signature count")
				local result = stream:parse('root = Card([TextContent("Hello")])')
				assert(#result.errors == 0 and root(result).props.children[1].props.text == "Hello")
			end,
		},
	})
end
