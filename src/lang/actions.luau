--!strict

local Model = require("./model")
local Values = require("./values")

export type Event = {
	type: string,
	params: Model.Object,
	humanFriendlyMessage: string,
	formName: string?,
	formState: Model.Object,
}

type Driver = {
	set: (string, Model.Value) -> (),
	reset: (string) -> (),
	run: (string) -> boolean,
	resolve: (Model.Deferred) -> Model.Value,
	emit: (Event) -> (),
	formState: (string?) -> Model.Object,
	active: () -> boolean,
}

local Actions = {}

function Actions.default(label: Model.Value): Model.Action
	return Model.action({ { name = "ToAssistant", args = { Values.string(label) } } })
end

function Actions.dispatch(action: Model.Action, scope: string?, driver: Driver): boolean
	for _, step in action.steps do
		if not driver.active() then
			return false
		end
		local name, args = step.name, step.args
		if name == "Set" and step.deferred then
			driver.set(args[1], driver.resolve(step.deferred))
		elseif name == "Reset" then
			for _, target in args do
				driver.reset(target)
			end
		elseif name == "Run" then
			if not driver.run(args[1]) then
				return false
			end
		else
			local event: Event = {
				type = name,
				params = step.params or Model.object(),
				humanFriendlyMessage = "",
				formName = scope,
				formState = driver.formState(scope),
			}
			if name == "ToAssistant" then
				event.type = "continue_conversation"
				event.humanFriendlyMessage = args[1]
				event.params.context = args[2]
			elseif name == "OpenUrl" then
				event.type = "open_url"
				event.params.url = args[1]
			end
			driver.emit(event)
		end
	end
	return true
end

return Actions
