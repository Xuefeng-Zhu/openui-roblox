--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")
local fs = require("@lune/fs")
local Model = require("../src/lang/model")
local Runtime = require("../src/lang/runtime")
local Tools = require("../src/lang/tools")
local State = require("../src/lang/state")
local Actions = require("../src/lang/actions")
local Support = require("./support")
local Json = require("../src/lang/json")

type Field = State.Field
type Value = Model.Value
type Object = Model.Object
type Button = { label: Value, action: Value, scope: string?, submit: boolean }

local function mountFields(runtime: Runtime.Runtime): ({ [string]: Field }, { [string]: Button }, () -> ())
	local fields, buttons, cleanups = {}, {}, {}
	local function walk(value: Value, scope: string?, submit: boolean)
		if Model.isElement(value) then
			local props = value.props
			if value.type == "Form" then
				scope = props.name
			elseif value.type == "Button" then
				buttons[value.id] =
					{ label = props.label, action = props.action, scope = scope, submit = submit }
			elseif value.type == "Input" or value.type == "Select" then
				local field: Field = {
					name = props.name,
					scope = scope,
					componentType = value.type:lower(),
					rules = props.rules or {},
					initial = if Model.isBinding(props.value) then nil else props.value,
					binding = if Model.isBinding(props.value) then props.value.name else nil,
				}
				fields[value.id] = field
				table.insert(cleanups, runtime:registerField(field))
			end
			for key, child in props do
				walk(child, scope, submit or value.type == "Form" and key == "submit")
			end
		elseif Model.isArray(value) then
			for _, child in value do
				walk(child, scope, submit)
			end
		end
	end
	walk(runtime.frame.root, nil, false)
	return fields, buttons, function()
		for _, cleanup in cleanups do
			cleanup()
		end
	end
end

local function recordingTool(name: string, calls: { Object }, results: Object): Tools.Tool
	return function(args)
		table.insert(calls, Model.object({ tool = name, args = args }))
		return results[name]
	end
end

return function(rendered: boolean?): Support.Counts
	local tests = {}
	if not rendered then
		table.insert(tests, {
			name = "Identical tool calls remain distinct in the interaction trace",
			check = function()
				local calls: { Object } = {}
				local read = recordingTool("read", calls, {})
				read(Model.object())
				local expected = table.clone(calls)
				read(Model.object())
				assert(not Model.equal(calls, expected), "A redundant read matched a single expected call")
				table.insert(expected, expected[1])
				Support.equal(calls, expected, "Two intentional reads")
			end,
		})
	end
	for _, path in Support.cases() do
		local interactionPath = path .. "/interactions.json"
		if not fs.isFile(interactionPath) then
			continue
		end
		table.insert(tests, {
			name = path,
			check = function()
				local fixture = Support.json(interactionPath)
				local calls: { Object } = {}
				local events: { Actions.Event } = {}
				local results: Object = {}
				local provider: { [string]: Tools.Tool } = {}
				for _, interaction in fixture.interactions do
					if interaction.tool and not provider[interaction.tool] then
						local name = interaction.tool
						provider[name] = recordingTool(name, calls, results)
					end
				end
				local runtime = Runtime.new({
					library = Support.library,
					functions = Support.functions,
					tools = { provider = provider },
					onEvent = function(event)
						table.insert(events, event)
					end,
				})
				local env = if rendered then Mock.new() else nil
				local view = if env
					then OpenUI.mount(env.Instance.new("Frame"), {
						env = env,
						library = Support.library,
						functions = Support.functions,
						tools = { provider = provider },
						onAction = function(event)
							table.insert(events, event)
						end,
					})
					else nil
				local started = false
				for _, interaction in fixture.interactions do
					if interaction.tool then
						results[interaction.tool] = interaction.result
					else
						if not started then
							local source = Support.source(path)
							if view then
								view:setResponse(source)
							else
								runtime:mount(source)
							end
							started = true
						end
						if view then
							if interaction.click then
								Mock.click(
									assert(
										view:instanceFor(interaction.click),
										"Missing native button " .. interaction.click
									)
								)
							elseif interaction.type then
								Mock.typeText(
									assert(
										view:instanceFor(interaction.type[1]),
										"Missing native input " .. interaction.type[1]
									),
									interaction.type[2]
								)
							end
							env.tick()
							continue
						end
						local fields, buttons, cleanup = mountFields(runtime)
						if interaction.click then
							local button =
								assert(buttons[interaction.click], "Missing button " .. interaction.click)
							runtime:press(button.action, button.label, button.scope, button.submit)
						elseif interaction.type then
							local field =
								assert(fields[interaction.type[1]], "Missing input " .. interaction.type[1])
							runtime:writeField(field, interaction.type[2])
						end
						cleanup()
					end
				end
				local expected = fixture.expected
				assert(#events == #expected.events, "Wrong event count: " .. Json.encode(events))
				for index, event in expected.events do
					assert(
						Support.subset(events[index], event),
						"Event mismatch: " .. Json.encode(events[index])
					)
				end
				if expected.state then
					local snapshot = if view then view:getState() else runtime:snapshot()
					assert(
						Support.subset(snapshot.state, expected.state),
						"State mismatch: " .. Json.encode(snapshot.state)
					)
				end
				if expected.toolCalls then
					Support.equal(calls, expected.toolCalls, "Tool calls")
				end
				if view then
					view:destroy()
				end
			end,
		})
	end
	return Support.run(if rendered then "Level 2 native interactions" else "Level 2 interactions", tests)
end
