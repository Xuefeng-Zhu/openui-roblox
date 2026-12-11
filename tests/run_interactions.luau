--!strict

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

return function(): Support.Counts
	local tests = {}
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
						provider[name] = function(args)
							local call = Model.object({ tool = name, args = args })
							if not Model.equal(calls[#calls], call) then
								table.insert(calls, call)
							end
							return results[name]
						end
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
				local started = false
				for _, interaction in fixture.interactions do
					if interaction.tool then
						results[interaction.tool] = interaction.result
					else
						if not started then
							local source = Support.source(path)
							runtime:mount(source)
							started = true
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
					assert(
						Support.subset(runtime:snapshot().state, expected.state),
						"State mismatch: " .. Json.encode(runtime:snapshot().state)
					)
				end
				if expected.toolCalls then
					Support.equal(calls, expected.toolCalls, "Tool calls")
				end
			end,
		})
	end
	return Support.run("Level 2 interactions", tests)
end
