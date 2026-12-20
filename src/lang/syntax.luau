--!strict

local Model = require("./model")
local Lexer = require("./lexer")

type Token = Lexer.Token
type Cursor = Lexer.Cursor
type Node = Model.Node
type Statement = Model.Statement
type Position = Model.Position

export type Segment = {
	statement: Statement?,
	next: Cursor?,
	incomplete: boolean,
	limited: Position?,
	growingState: string?,
}

local Syntax = {}
local closing: { [string]: string } = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local closers = { [")"] = true, ["]"] = true, ["}"] = true }
local operand = { name = true, state = true, literal = true, [")"] = true, ["]"] = true, ["}"] = true }
local precedence: { [string]: number } = {
	["||"] = 1,
	["&&"] = 2,
	["=="] = 3,
	["!="] = 3,
	[">"] = 4,
	["<"] = 4,
	[">="] = 4,
	["<="] = 4,
	["+"] = 5,
	["-"] = 5,
	["*"] = 6,
	["/"] = 6,
	["%"] = 6,
}

local function parse(
	tokens: { Token },
	source: string,
	unprefixed: { [string]: boolean }
): (Statement?, Position?)
	local start = tokens[1]
	if #tokens < 3 or (start.kind ~= "name" and start.kind ~= "state") or tokens[2].kind ~= "=" then
		return nil, nil
	end

	local index = 3
	local failed = false
	local limited: Position? = nil
	local function peek(): string
		local token = tokens[index]
		return if token then token.kind else ""
	end
	local function take(): Token
		local token = tokens[index]
		index += 1
		if token then
			return token
		end
		failed = true
		return { kind = "", value = nil, pos = start.pos, last = #source }
	end
	local function accept(kind: string): boolean
		if peek() == kind then
			index += 1
			return true
		end
		return false
	end
	local function expect(kind: string)
		if not accept(kind) then
			failed = true
		end
	end
	local function key(token: Token): string
		if token.kind == "name" or (token.kind == "literal" and type(token.value) == "string") then
			return token.value
		elseif token.kind == "state" then
			return token.value:sub(2)
		elseif token.kind == "literal" then
			return source:sub(token.pos.offset, token.last)
		end
		return "?"
	end
	local expression: (number, number) -> Node
	local function startsComponent(at: number): boolean
		local token, open = tokens[at], tokens[at + 1]
		return token ~= nil
			and token.kind == "name"
			and token.value:match("^[A-Z]") ~= nil
			and token.value ~= "Action"
			and open ~= nil
			and open.kind == "("
	end
	-- Synchronize on the next sibling only for an explicitly closed component.
	-- Never salvage a partial action plan or guess the end of an unfinished call.
	local function skipMalformedChild(first: number): boolean
		if limited or not startsComponent(first) then
			return false
		end
		local nesting = 0
		for cursor = first + 1, #tokens do
			local current = tokens[cursor]
			if closing[current.kind] then
				nesting += 1
			elseif closers[current.kind] then
				nesting -= 1
				if nesting == 0 then
					local following = tokens[cursor + 1]
					if
						current.pos.offset <= current.last
						and following
						and (following.kind == "," or following.kind == "]" or startsComponent(cursor + 1))
					then
						index = cursor + 1
						return true
					end
					break
				end
			end
		end
		return false
	end
	local function sequence(terminator: string, depth: number): { Node }
		local items: { Node } = {}
		while not failed and not accept(terminator) do
			if not accept(",") then
				local first = index
				local item = expression(0, depth + 1)
				if failed and terminator == "]" and tokens[first] and skipMalformedChild(first) then
					failed = false
					item = { kind = "omit", pos = tokens[first].pos }
				end
				table.insert(items, item)
			end
		end
		return items
	end
	local function primary(depth: number): Node
		local token = take()
		local kind, name, pos = token.kind, token.value, token.pos
		if kind == "literal" then
			return { kind = "literal", pos = pos, value = name }
		elseif kind == "(" then
			local inner = expression(0, depth + 1)
			expect(")")
			return inner
		elseif kind == "[" then
			return { kind = "array", pos = pos, items = sequence("]", depth) }
		elseif kind == "{" then
			local entries = {}
			while not failed and not accept("}") do
				if not accept(",") then
					local field = key(take())
					expect(":")
					table.insert(entries, { key = field, value = expression(0, depth + 1) })
				end
			end
			return { kind = "object", pos = pos, entries = entries }
		elseif kind == "name" or kind == "state" or kind == "function" then
			if kind == "state" and accept("=") then
				return { kind = "assign", pos = pos, name = name, value = expression(0, depth + 1) }
			end
			if accept("(") then
				local args = sequence(")", depth)
				-- Keep this local to the call. An outer array or a sibling may
				-- still be open after this call has already closed.
				-- A streamed last argument is settled only by a trailing comma.
				-- Whitespace may still be followed by an operator.
				local close, previous = tokens[index - 1], tokens[index - 2]
				local implicit = close and close.pos.offset > close.last
				if kind == "function" or (name:match("^[A-Z]") and not unprefixed[name]) then
					return {
						kind = "call",
						pos = pos,
						name = name,
						prefixed = kind == "function",
						implicitClose = implicit or nil,
						delimitedState = implicit and previous and previous.kind == "," or nil,
						args = args,
					}
				end
			end
			if kind ~= "function" then
				return { kind = "ref", pos = pos, name = name }
			end
		end
		failed = true
		return { kind = "omit", pos = pos }
	end

	expression = function(minimum: number, depth: number): Node
		if depth >= 192 then
			limited = if tokens[index] then tokens[index].pos else start.pos
			failed = true
		end
		if failed then
			return { kind = "omit", pos = start.pos }
		end
		local left: Node
		if peek() == "-" or peek() == "!" then
			local token = take()
			left = { kind = "unary", pos = token.pos, op = token.kind, value = expression(7, depth + 1) }
		else
			left = primary(depth)
			while not failed and (peek() == "." or peek() == "[") do
				local token = take()
				if token.kind == "." then
					local field = take()
					left = {
						kind = "member",
						pos = token.pos,
						value = left,
						key = { kind = "literal", pos = field.pos, value = key(field) },
					}
				else
					left = { kind = "index", pos = token.pos, value = left, key = expression(0, depth + 1) }
					expect("]")
				end
			end
		end
		local binding = precedence[peek()]
		while not failed and binding and binding >= minimum do
			local op = take()
			left = {
				kind = "binary",
				pos = op.pos,
				op = op.kind,
				left = left,
				right = expression(binding + 1, depth + 1),
			}
			binding = precedence[peek()]
		end
		if not failed and minimum == 0 and accept("?") then
			local yes = expression(0, depth + 1)
			expect(":")
			left = { kind = "ternary", pos = left.pos, test = left, yes = yes, no = expression(0, depth + 1) }
		end
		return left
	end

	local tree = expression(0, 0)
	if failed then
		return nil, limited
	end
	local id: string = start.value
	local kind: Model.StatementKind = if start.kind == "state" then "state" else "value"
	if tree.kind == "call" and not tree.prefixed then
		if tree.name == "Query" then
			kind = "query"
		elseif tree.name == "Mutation" then
			kind = "mutation"
		end
	end
	return {
		id = id,
		kind = kind,
		expression = tree,
		pos = start.pos,
		source = source:sub(start.pos.offset, tokens[#tokens].last),
	},
		nil
end

function Syntax.segment(
	source: string,
	from: Cursor,
	final: boolean,
	unprefixed: { [string]: boolean },
	completeSource: boolean?
): Segment
	local cursor = table.clone(from)
	local tokens: { Token } = {}
	local brackets: { string } = {}
	local branches: { boolean } = {}
	local nextCursor: Cursor? = nil
	while true do
		local token = Lexer.next(source, cursor)
		if not token then
			break
		end
		local kind = token.kind
		if kind == "\n" then
			if #tokens == 0 then
				nextCursor = table.clone(cursor)
				nextCursor.previous = ""
				break
			end
			if #brackets == 0 and #branches == 0 then
				local nextCharacter, nextOffset = Lexer.lookahead(source, cursor.offset, true)
				if nextCharacter ~= "?" then
					local splitComment = nextCharacter == "/" and nextOffset == #source
					if final or (nextCharacter ~= "" and not splitComment) then
						nextCursor = table.clone(cursor)
						nextCursor.previous = ""
					end
					break
				end
			end
			continue
		end
		if
			#tokens < 2
			and ((#tokens == 0 and kind ~= "name" and kind ~= "state") or (#tokens == 1 and kind ~= "="))
		then
			-- Prose and malformed headers cannot open a multiline statement.
			local newline = source:find("\n", token.pos.offset, true)
			if newline then
				cursor = table.clone(from)
				Lexer.advance(source, cursor, newline + 1)
				cursor.previous = ""
				nextCursor = cursor
			end
			break
		end
		if closers[kind] then
			if brackets[#brackets] ~= kind then
				continue
			end
			table.remove(brackets)
		elseif closing[kind] then
			table.insert(brackets, closing[kind])
		end
		if #brackets == 0 then
			if kind == "?" then
				table.insert(branches, false)
			elseif kind == ":" and #branches > 0 then
				branches[#branches] = true
			elseif operand[kind] then
				while branches[#branches] == true do
					table.remove(branches)
				end
			end
		end
		table.insert(tokens, token)
	end
	local tail = tokens[#tokens]
	local stringSuffix = if tail then tail.stringSuffix else nil
	local incomplete = stringSuffix ~= nil or #brackets > 0 or #branches > 0
	local last = if tail then tail.last else from.offset
	local growingState: string? = nil
	if not final and tail and tail.kind == "state" and last == #source then
		growingState = tail.value
		for index = 1, #tokens - 1 do
			local token = tokens[index]
			if token.kind == "state" and token.value == growingState then
				growingState = nil
				break
			end
		end
	end
	local pos = { offset = cursor.offset, line = cursor.line, column = cursor.column }
	for index = #brackets, 1, -1 do
		table.insert(tokens, { kind = brackets[index], pos = pos, value = nil, last = last })
	end
	local statement, limited = parse(tokens, source, unprefixed)
	if statement and incomplete and completeSource then
		-- Keep the same implicit terminators when this statement is followed by another one.
		statement.source ..= stringSuffix or ""
		for index = #brackets, 1, -1 do
			statement.source ..= brackets[index]
		end
	end
	return {
		statement = statement,
		next = nextCursor,
		incomplete = incomplete,
		limited = limited,
		growingState = growingState,
	}
end

return Syntax
