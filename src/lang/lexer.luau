--!strict

local Model = require("./model")
local Json = require("./json")

type Position = Model.Position
type Value = Model.Value
export type Token = { kind: string, value: Value, pos: Position, last: number, stringSuffix: string? }
export type Cursor = { offset: number, line: number, column: number, previous: string }

local Lexer = {}

local punctuation = {
	["="] = true,
	["!"] = true,
	[">"] = true,
	["<"] = true,
	["+"] = true,
	["-"] = true,
	["*"] = true,
	["/"] = true,
	["%"] = true,
	["?"] = true,
	[":"] = true,
	["."] = true,
	[","] = true,
	["("] = true,
	[")"] = true,
	["["] = true,
	["]"] = true,
	["{"] = true,
	["}"] = true,
	["&"] = true,
	["|"] = true,
}
local valueTokens = { literal = true, name = true, state = true, [")"] = true, ["]"] = true }
local basicEscapes = { n = "\n", t = "\t" }
local jsonEscapes = { r = "\r", b = "\b", f = "\f" }

function Lexer.start(): Cursor
	return { offset = 1, line = 1, column = 1, previous = "" }
end

function Lexer.advance(source: string, cursor: Cursor, nextByte: number)
	local consumed = source:sub(cursor.offset, nextByte - 1)
	local lastNewline = 0
	for newline in consumed:gmatch("()\n") do
		cursor.line += 1
		lastNewline = newline
	end
	cursor.column = if lastNewline > 0 then #consumed - lastNewline + 1 else cursor.column + #consumed
	cursor.offset = nextByte
end

function Lexer.lookahead(source: string, offset: number, tokensOnly: boolean?): (string, number?)
	local first = source:find("%S", offset)
	while first do
		local character = source:sub(first, first)
		local following = source:sub(first + 1, first + 1)
		if character == "#" or character == "/" and following == "/" then
			local newline = source:find("\n", first, true)
			first = if newline then source:find("%S", newline + 1) else nil
		elseif
			not tokensOnly
			or punctuation[character]
			or character:match("[%w_]")
			or character == '"'
			or character == "'"
			or ((character == "$" or character == "@") and following:match("[%a_]"))
		then
			return character, first
		else
			first = source:find("%S", first + 1)
		end
	end
	return "", nil
end

local function readString(source: string, start: number, quote: string): (string, number, string?)
	local parts = {}
	local cursor = start + 1
	while cursor <= #source do
		local special = source:find(if quote == '"' then '["\\]' else "['\\]", cursor) or #source + 1
		table.insert(parts, source:sub(cursor, special - 1))
		local character = source:sub(special, special)
		if character == quote then
			return table.concat(parts), special + 1, nil
		elseif character == "" then
			break
		end
		local escaped = source:sub(special + 1, special + 1)
		cursor = special + 2
		if escaped == "" then
			table.insert(parts, "\\")
			return table.concat(parts), #source + 1, "\\" .. quote
		elseif escaped == "u" and quote == '"' then
			local decoded, nextByte = Json.unicode(source, cursor)
			table.insert(parts, decoded or "u")
			cursor = nextByte
		else
			table.insert(
				parts,
				basicEscapes[escaped] or (if quote == '"' then jsonEscapes[escaped] else nil) or escaped
			)
		end
	end
	return table.concat(parts), #source + 1, quote
end

function Lexer.next(source: string, cursor: Cursor): Token?
	while cursor.offset <= #source do
		local start = cursor.offset
		local character = source:sub(start, start)
		local following = source:sub(start + 1, start + 1)
		local kind: string? = nil
		local value: Value = nil
		local stringSuffix: string? = nil
		local nextByte = start + 1
		if character == "\n" then
			kind = "\n"
		elseif character == "#" or character == "/" and following == "/" then
			nextByte = source:find("\n", start, true) or #source + 1
		elseif character == '"' or character == "'" then
			kind = "literal"
			value, nextByte, stringSuffix = readString(source, start, character)
		elseif
			character:match("%d")
			or (character == "-" and following:match("%d") and not valueTokens[cursor.previous])
		then
			nextByte = source:match("^%-?%d+()", start) :: number
			nextByte = source:match("^%.%d+()", nextByte) or nextByte
			local exponent = source:match("^[eE][+%-]?()", nextByte)
			if exponent then
				nextByte = source:match("^%d+()", exponent) or exponent
			end
			kind, value = "literal", tonumber(source:sub(start, nextByte - 1)) or Model.null
		elseif
			character:match("[%a_]") or ((character == "$" or character == "@") and following:match("[%a_]"))
		then
			local name, after = source:match(
				"^([%a_][%w_]*)()",
				if character == "$" or character == "@" then nextByte else start
			)
			nextByte = after
			if character == "$" then
				kind, value = "state", "$" .. name
			elseif character == "@" then
				kind, value = "function", name
			elseif name == "true" or name == "false" then
				kind, value = "literal", name == "true"
			elseif name == "null" then
				kind, value = "literal", Model.null
			else
				kind, value = "name", name
			end
		elseif punctuation[character] then
			kind = character
			if character == "&" or character == "|" then
				kind = character .. character
				if following == character then
					nextByte += 1
				end
			elseif
				following == "="
				and (character == "=" or character == "!" or character == ">" or character == "<")
			then
				kind ..= following
				nextByte += 1
			end
		end
		local pos = if kind then { offset = start, line = cursor.line, column = cursor.column } else nil
		if character == "\n" then
			cursor.line += 1
			cursor.column = 1
			cursor.offset = nextByte
		elseif kind == "literal" and type(value) == "string" then
			Lexer.advance(source, cursor, nextByte)
		else
			cursor.offset = nextByte
			cursor.column += nextByte - start
		end
		if kind and pos then
			if kind ~= "\n" then
				cursor.previous = kind
			end
			return { kind = kind, pos = pos, value = value, last = nextByte - 1, stringSuffix = stringSuffix }
		end
	end
	return nil
end

return Lexer
