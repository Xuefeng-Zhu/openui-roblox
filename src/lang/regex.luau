--!strict

-- A small, flag-free regular expression matcher for validation. Each term
-- advances a set of candidate positions so alternatives cannot backtrack exponentially.
type Predicate = (number) -> boolean
type Atom =
	{ kind: "character", matches: Predicate }
	| { kind: "start" | "end" | "boundary" | "nonboundary" }
	| { kind: "group" | "lookahead" | "negative", expression: Expression }
type Term = { atom: Atom, minimum: number, maximum: number }
type Expression = { { Term } }
type Positions = { [number]: boolean }

local Regex = {}

local function units(text: string): { number }
	local points = {}
	local success = pcall(function()
		for _, point in utf8.codes(text) do
			if point >= 0x10000 then
				table.insert(points, 0xD800 + math.floor((point - 0x10000) / 1024))
				table.insert(points, 0xDC00 + (point - 0x10000) % 1024)
			else
				table.insert(points, point)
			end
		end
	end)
	if not success then
		table.clear(points)
		for index = 1, #text do
			table.insert(points, text:byte(index))
		end
	end
	return points
end

Regex.units = units

function Regex.space(point: number): boolean
	return point >= 9 and point <= 13
		or point == 32
		or point == 0xA0
		or point == 0x1680
		or point >= 0x2000 and point <= 0x200A
		or point == 0x2028
		or point == 0x2029
		or point == 0x202F
		or point == 0x205F
		or point == 0x3000
		or point == 0xFEFF
end

local function digit(point: number): boolean
	return point >= 48 and point <= 57
end

local function word(point: number): boolean
	return digit(point) or point == 95 or point >= 65 and point <= 90 or point >= 97 and point <= 122
end

local function lineTerminator(point: number): boolean
	return point == 10 or point == 13 or point == 0x2028 or point == 0x2029
end

local function literal(code: number): Predicate
	return function(point)
		return code == point
	end
end

local function parse(pattern: string): Expression
	local codepoints = units(pattern)
	local cursor = 1
	local function peek(): number
		return codepoints[cursor] or -1
	end
	local function take(): number
		local point = peek()
		cursor += 1
		return point
	end
	local function accept(character: string): boolean
		if peek() == character:byte() then
			cursor += 1
			return true
		end
		return false
	end
	local function escape(): (Predicate, number?)
		local point = take()
		assert(point ~= -1, "Incomplete regular expression escape")
		if point == 100 then
			return digit, nil
		elseif point == 68 then
			return function(p)
				return not digit(p)
			end, nil
		elseif point == 115 then
			return Regex.space, nil
		elseif point == 83 then
			return function(p)
				return not Regex.space(p)
			end, nil
		elseif point == 119 then
			return word, nil
		elseif point == 87 then
			return function(p)
				return not word(p)
			end, nil
		end
		local control = ({ [48] = 0, [98] = 8, [102] = 12, [110] = 10, [114] = 13, [116] = 9, [118] = 11 })[point]
		if point == 120 or point == 117 then
			local value = 0
			for _ = 1, if point == 120 then 2 else 4 do
				local unit = take()
				local hex = if unit >= 0 and unit < 128 then tonumber(string.char(unit), 16) else nil
				assert(hex, "Invalid hex escape")
				value = value * 16 + hex
			end
			point = value
		elseif point == 99 then
			local letter = take()
			assert(letter >= 65 and letter <= 90 or letter >= 97 and letter <= 122, "Invalid control escape")
			point = letter % 32
		elseif control then
			point = control
		elseif digit(point) then
			error("Backreferences are outside the validation pattern grammar")
		end
		return literal(point), point
	end
	local function item(): (Predicate, number?)
		if accept("\\") then
			return escape()
		end
		local point = take()
		return literal(point), point
	end
	local expression: (number) -> Expression
	local function atom(depth: number): Atom
		if accept("(") then
			local kind: "group" | "lookahead" | "negative" = "group"
			if accept("?") then
				if accept("=") then
					kind = "lookahead"
				elseif accept("!") then
					kind = "negative"
				else
					assert(accept(":"), "Unsupported regular expression group")
				end
			end
			local body = expression(depth + 1)
			assert(accept(")"), "Unclosed regular expression group")
			return { kind = kind, expression = body }
		elseif accept("[") then
			local invert = accept("^")
			local checks: { Predicate } = {}
			while peek() ~= 93 and peek() ~= -1 do
				local check, from = item()
				if peek() == 45 and codepoints[cursor + 1] ~= 93 then
					take()
					local _, to = item()
					assert(from and to and from <= to, "Invalid regular expression range")
					local low, high = from, to
					check = function(point)
						return point >= low and point <= high
					end
				end
				table.insert(checks, check)
			end
			assert(accept("]"), "Unclosed regular expression class")
			return {
				kind = "character",
				matches = function(point)
					for _, check in checks do
						if check(point) then
							return not invert
						end
					end
					return invert
				end,
			}
		elseif accept("^") then
			return { kind = "start" }
		elseif accept("$") then
			return { kind = "end" }
		elseif accept(".") then
			return {
				kind = "character",
				matches = function(point)
					return not lineTerminator(point)
				end,
			}
		elseif accept("\\") then
			if accept("b") then
				return { kind = "boundary" }
			elseif accept("B") then
				return { kind = "nonboundary" }
			end
			local check = escape()
			return { kind = "character", matches = check }
		end
		local point = take()
		assert(point ~= 42 and point ~= 43 and point ~= 63, "Quantifier needs an operand")
		return { kind = "character", matches = literal(point) }
	end
	local function integer(): number?
		local value: number? = nil
		while digit(peek()) do
			value = (value or 0) * 10 + take() - 48
		end
		return value
	end
	expression = function(depth: number): Expression
		assert(depth < 64, "Pattern nesting limit exceeded")
		local alternatives = {}
		repeat
			local sequence = {}
			while peek() ~= -1 and peek() ~= 41 and peek() ~= 124 do
				local value = atom(depth)
				local minimum, maximum = 1, 1
				if accept("*") then
					minimum, maximum = 0, math.huge
				elseif accept("+") then
					maximum = math.huge
				elseif accept("?") then
					minimum = 0
				elseif peek() == 123 and codepoints[cursor + 1] and digit(codepoints[cursor + 1]) then
					take()
					minimum = integer() :: number
					maximum = if accept(",") then integer() or math.huge else minimum
					assert(accept("}") and minimum <= maximum, "Invalid regular expression repetition")
				end
				if minimum ~= 1 or maximum ~= 1 then
					accept("?") -- The choice of greedy or lazy does not change match existence.
				end
				table.insert(sequence, { atom = value, minimum = minimum, maximum = maximum })
			end
			table.insert(alternatives, sequence)
		until not accept("|")
		return alternatives
	end
	local result = expression(0)
	assert(peek() == -1, "Unexpected closing parenthesis")
	return result
end

local cache: { [string]: Expression } = {}

function Regex.matches(pattern: string, value: string): boolean
	local regex = cache[pattern]
	if not regex then
		local success, parsed = pcall(parse, pattern)
		if not success then
			return false
		end
		if #pattern < 1024 then
			-- Keep validation schemas reusable without allowing unbounded cache growth.
			if next(cache) and Regex.cacheSize >= 128 then
				table.clear(cache)
				Regex.cacheSize = 0
			end
			cache[pattern] = parsed
			Regex.cacheSize += 1
		end
		regex = parsed
	end
	local points = units(value)
	local after = #points + 1
	local steps = 0
	local memo: { [Expression]: { [number]: Positions } } = {}
	local match: (Expression, number) -> Positions
	local function apply(atom: Atom, position: number): Positions
		if atom.kind == "character" then
			return if position < after and atom.matches(points[position])
				then { [position + 1] = true }
				else {}
		elseif atom.kind == "group" or atom.kind == "lookahead" or atom.kind == "negative" then
			local ends = match(atom.expression, position)
			if atom.kind == "group" then
				return ends
			end
			return if (next(ends) ~= nil) == (atom.kind == "lookahead") then { [position] = true } else {}
		end
		local success = if atom.kind == "start"
			then position == 1
			elseif atom.kind == "end" then position == after
			else (
				(word(points[position - 1] or -1) ~= word(points[position] or -1))
				== (atom.kind == "boundary")
			)
		return if success then { [position] = true } else {}
	end
	match = function(expression, start)
		local previous = memo[expression]
		if not previous then
			previous = {}
			memo[expression] = previous
		elseif previous[start] then
			return previous[start]
		end
		local result: Positions = {}
		for _, sequence in expression do
			local frontier: Positions = { [start] = true }
			for _, term in sequence do
				local accepted: Positions = {}
				for repeatCount = 0, math.min(term.maximum, after + 1) do
					if repeatCount >= term.minimum then
						for position in frontier do
							accepted[position] = true
						end
					end
					if repeatCount == term.maximum or next(frontier) == nil then
						break
					end
					local following: Positions = {}
					for position in frontier do
						steps += 1
						if steps >= 500000 then
							return {}
						end
						for ending in apply(term.atom, position) do
							following[ending] = true
						end
					end
					if #points < term.minimum or repeatCount >= term.minimum then
						local stable = true
						for position in frontier do
							stable = stable and following[position] == true
						end
						for position in following do
							stable = stable and frontier[position] == true
						end
						if stable then
							for position in following do
								accepted[position] = true
							end
							break
						end
					end
					frontier = following
				end
				frontier = accepted
				if next(frontier) == nil then
					break
				end
			end
			for ending in frontier do
				result[ending] = true
			end
		end
		previous[start] = result
		return result
	end
	for start = 1, after do
		if next(match(regex, start)) ~= nil then
			return true
		elseif steps >= 500000 then
			break
		end
	end
	return false
end

Regex.cacheSize = 0

return Regex
