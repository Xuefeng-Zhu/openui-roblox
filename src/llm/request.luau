--!strict

local History = require("./history")
local Json = require("../lang/json")
local LibrarySpec = require("../lang/library_spec")
local Model = require("../lang/model")
local Prompt = require("../lang/prompt")

local Request = {}

export type Options = {
	model: string,
	library: LibrarySpec.Library,
	tools: { Model.Object }?,
	promptOptions: Model.Object?,
	maxTokens: number?,
	temperature: number?,
}

function Request.url(baseURL: string): string
	local url = baseURL:gsub("/+$", "")
	return if url:sub(-17) == "/chat/completions" then url else url .. "/chat/completions"
end

function Request.build(
	options: Options,
	history: History.History,
	user: string,
	current: string?
): Model.Object
	local settings = table.clone(options.promptOptions or {})
	settings.editMode = current ~= nil
	settings.bindings = if settings.bindings == nil then true else settings.bindings
	settings.tools = options.tools or {}
	settings.runtimeTools = true
	local messages = { { role = "system", content = Prompt.generate(options.library, settings) } }
	for _, message in history:messages() do
		table.insert(messages, message)
	end
	if current then
		user ..= "\n\nCurrent OpenUI program for this edit:\n" .. current
	end
	table.insert(messages, { role = "user", content = user })
	return Model.object({
		model = options.model,
		stream = true,
		n = 1,
		messages = messages,
		max_tokens = options.maxTokens or 2048,
		temperature = options.temperature,
	})
end

-- Keep the last complete turn pairs that fit the HTTP body cap.
function Request.encode(
	options: Options,
	history: History.History,
	user: string,
	current: string?,
	limit: number
): string?
	local request = Request.build(options, history, user, current)
	local encoded = Json.encode(request)
	while #encoded > limit and #request.messages > 2 do
		table.remove(request.messages, 2)
		table.remove(request.messages, 2)
		encoded = Json.encode(request)
	end
	return if #encoded <= limit then encoded else nil
end

return Request
