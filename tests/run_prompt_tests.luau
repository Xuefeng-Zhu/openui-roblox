--!strict

local LibrarySpec = require("../src/lang/library_spec")
local Model = require("../src/lang/model")
local Parser = require("../src/lang/parser")
local Prompt = require("../src/lang/prompt")
local Support = require("./support")

local fixtures = "tests/fixtures/prompts/"
local options = Support.json(fixtures .. "options.json")

return function(): Support.Counts
	local tests = {}
	for _, mode in { "plain", "tools", "edit", "inline" } do
		table.insert(tests, {
			name = mode .. " matches the lang-core prompt",
			check = function()
				local library = LibrarySpec.default()
				if mode == "tools" then
					library = LibrarySpec.extend(library, {
						components = {
							InventorySlot = {
								signature = "InventorySlot(item: string, children?: TextContent[], share?: @OpenUrl | @ToAssistant)",
								description = "An inventory card.\nCan open a link or continue the conversation.",
							},
						},
					})
				end
				local expected, actual =
					Support.read(fixtures .. mode .. ".txt"), Prompt.generate(library, options[mode])
				if expected ~= actual then
					local index = 1
					while index <= #expected and expected:byte(index) == actual:byte(index) do
						index += 1
					end
					error(
						string.format(
							"Prompt differs at byte %d\nexpected %q\nactual   %q",
							index,
							expected:sub(index, index + 100),
							actual:sub(index, index + 100)
						)
					)
				end
			end,
		})
	end
	table.insert(tests, {
		name = "Active schema supplies component, function and action signatures",
		check = function()
			local library = LibrarySpec.new([=[
				{
					"root": "Panel",
					"tools": ["read_inventory"],
					"promptOptions": {"preamble": "Library preamble."},
					"schema": {
						"properties": {"Panel": {"$ref": "#/$defs/Panel"}},
						"$defs": {
							"Panel": {"type": "object", "properties": {
								"caption": {"type": "string", "x-openui-binding": true},
								"action": {"$ref": "#/$defs/Send"}
							}, "required": ["caption"]}
						},
						"functions": {"Label": {"params": {"properties": {"key": {"type": "string"}}, "required": ["key"]}, "returns": {"type": "string"}}},
						"actions": {"Send": {"params": {"properties": {"item": {"type": "number"}}, "required": ["item"]}}}
					}
				}
			]=])
			local prompt = Prompt.generate(library, { preamble = "Host preamble.", builtinFunctions = false })
			assert(prompt:sub(1, 14) == "Host preamble.")
			for _, expected in
				{
					"Panel(caption: $binding<string>, action?: @Send)",
					"@Label(key: string) → string",
					"@Send(item: number)",
					"- read_inventory",
				}
			do
				assert(prompt:find(expected, 1, true), expected)
			end
			assert(not prompt:find("@Count(array:", 1, true))
			local frame = Parser.new(library):parse("root = Panel($caption)")
			assert(Model.isBinding(assert(frame.root).props.caption))
		end,
	})
	return Support.run("Prompt tests", tests)
end
