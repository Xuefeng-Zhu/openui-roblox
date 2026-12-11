--!strict

local Json = require("../lang/json")
local Model = require("../lang/model")
local Source = require("../lang/source")

local History = {}
History.__index = History

export type Message = { role: string, content: string }
type Turn = { user: string, assistant: string, bytes: number }
type Data = { turns: { Turn }, maxTurns: number, maxBytes: number, bytes: number }
export type History = typeof(setmetatable({} :: Data, History))

function History.new(maxTurns: number?, maxBytes: number?): History
	return setmetatable(
		{ turns = {}, maxTurns = maxTurns or 12, maxBytes = maxBytes or 128 * 1024, bytes = 0 },
		History
	)
end

function History.user(content: string, context: Model.Value?): string
	if context == nil then
		return content
	end
	return content .. "\n\nAction context and form values:\n" .. Json.encode(context)
end

function History.commit(self: History, user: string, content: string, edit: boolean?)
	local assistant = Source.writeMessage(
		Source.readMessage(content).content,
		nil,
		if edit then Model.object({ mode = "edit" }) else nil,
		true
	)
	local bytes = #user + #assistant
	table.insert(self.turns, { user = user, assistant = assistant, bytes = bytes })
	self.bytes += bytes
	while #self.turns > self.maxTurns or self.bytes > self.maxBytes do
		local removed = table.remove(self.turns, 1) :: Turn
		self.bytes -= removed.bytes
	end
end

function History.messages(self: History): { Message }
	local messages: { Message } = {}
	for _, turn in self.turns do
		table.insert(messages, { role = "user", content = turn.user })
		table.insert(messages, { role = "assistant", content = Source.readMessage(turn.assistant).content })
	end
	return messages
end

return History
