--!strict

local Model = require("./model")
type Value = Model.Value

local Values = {}
local null = Model.null
local whitespace = {
	"\194\160",
	"\225\154\128",
	"\226\128\168",
	"\226\128\169",
	"\226\128\175",
	"\226\129\159",
	"\227\128\128",
	"\239\187\191",
}
for point = 0x2000, 0x200A do
	table.insert(whitespace, utf8.char(point))
end

function Values.normalize(value: Value): Value
	return if value == nil or value == Model.omit then null else value
end

function Values.trim(value: string): string
	if value:find("[\128-\255]") then
		local changed = true
		while changed do
			local previous = value
			value = value:gsub("^%s+", ""):gsub("%s+$", "")
			for _, space in whitespace do
				if value:sub(1, #space) == space then
					value = value:sub(#space + 1)
				end
				if value:sub(-#space) == space then
					value = value:sub(1, -#space - 1)
				end
			end
			changed = previous ~= value
		end
		return value
	end
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function decimalPrefix(text: string): (string?, number?)
	local mantissa, cursor = text:match("^([+%-]?%d+%.?%d*)()")
	if not mantissa then
		mantissa, cursor = text:match("^([+%-]?%.%d+)()")
	end
	if not mantissa or not cursor then
		return nil, nil
	end
	local exponent, nextByte = text:match("^([eE][+%-]?%d+)()", cursor)
	if exponent then
		return mantissa .. exponent, nextByte
	end
	return mantissa, cursor
end

function Values.parseFloat(text: string): number?
	text = Values.trim(text)
	local infinity = text:match("^([+%-]?Infinity)")
	if infinity then
		return if infinity:sub(1, 1) == "-" then -math.huge else math.huge
	end
	local prefix = decimalPrefix(text)
	return if prefix then tonumber(prefix) else nil
end

function Values.numeric(value: Value): number?
	if type(value) == "number" then
		return if value == value then value else nil
	elseif type(value) ~= "string" then
		return nil
	end
	local text = Values.trim(value)
	if text == "" then
		return 0
	elseif text == "Infinity" or text == "+Infinity" then
		return math.huge
	elseif text == "-Infinity" then
		return -math.huge
	end
	local marker = text:sub(1, 2):lower()
	local base = if marker == "0x" then 16 elseif marker == "0b" then 2 elseif marker == "0o" then 8 else nil
	if base then
		local digits = text:sub(3)
		local pattern = if base == 16 then "^%x+$" elseif base == 2 then "^[01]+$" else "^[0-7]+$"
		if digits:match(pattern) then
			local result = 0
			for index = 1, #digits do
				result = result * base + (tonumber(digits:sub(index, index), base) :: number)
			end
			return result
		end
		return nil
	end
	local prefix, cursor = decimalPrefix(text)
	return if prefix and cursor == #text + 1 then tonumber(prefix) else nil
end

function Values.number(value: Value): number
	return if value == true then 1 else Values.numeric(value) or 0
end

function Values.truthy(value: Value): boolean
	return not (
		Model.isNull(value)
		or value == Model.omit
		or value == false
		or value == ""
		or type(value) == "number" and (value == 0 or value ~= value)
	)
end

function Values.numberString(value: number): string
	if value == 0 then
		return "0"
	elseif value == math.huge then
		return "Infinity"
	elseif value == -math.huge then
		return "-Infinity"
	elseif value ~= value then
		return "NaN"
	end
	local sign = if value < 0 then "-" else ""
	value = math.abs(value)
	local representation = ""
	for precision = 1, 17 do
		representation = string.format("%." .. tostring(precision - 1) .. "e", value)
		if tonumber(representation) == value then
			break
		end
	end
	local mantissa, exponent = representation:match("^([^e]+)e([+%-]%d+)$")
	local power = tonumber(exponent) :: number
	local digits = (mantissa:gsub("%.", ""):gsub("0+$", ""))
	if power < -6 or power >= 21 then
		local fraction = if #digits > 1 then "." .. digits:sub(2) else ""
		return sign
			.. digits:sub(1, 1)
			.. fraction
			.. "e"
			.. (if power >= 0 then "+" else "")
			.. tostring(power)
	elseif power < 0 then
		return sign .. "0." .. string.rep("0", -power - 1) .. digits
	elseif power + 1 >= #digits then
		return sign .. digits .. string.rep("0", power + 1 - #digits)
	end
	return sign .. digits:sub(1, power + 1) .. "." .. digits:sub(power + 2)
end

function Values.string(value: Value, depth: number?): string
	if Model.isNull(value) or value == Model.omit then
		return ""
	elseif type(value) == "string" then
		return value
	elseif type(value) == "number" then
		return Values.numberString(value)
	elseif type(value) == "boolean" then
		return tostring(value)
	elseif Model.isArray(value) then
		local level = depth or 0
		if level >= 192 then
			return ""
		end
		local parts = table.create(#value)
		for index, item in value do
			parts[index] = Values.string(item, level + 1)
		end
		return table.concat(parts, ",")
	end
	return "[object Object]"
end

function Values.looseEqual(left: Value, right: Value): boolean
	left, right = Values.normalize(left), Values.normalize(right)
	if left == right then
		return true
	elseif left == null or right == null then
		return false
	end
	local leftType, rightType = type(left), type(right)
	if leftType == rightType then
		return false
	elseif leftType == "boolean" then
		return Values.looseEqual(Values.number(left), right)
	elseif rightType == "boolean" then
		return Values.looseEqual(left, Values.number(right))
	elseif leftType == "table" then
		return Values.looseEqual(Values.string(left), right)
	elseif rightType == "table" then
		return Values.looseEqual(left, Values.string(right))
	elseif leftType == "string" then
		return Values.numeric(left) == right
	end
	return left == Values.numeric(right)
end

local function safeNumber(value: number): number
	return if value == value then value else 0
end

function Values.binary(op: string, left: Value, right: Value): Value
	if op == "==" then
		return Values.looseEqual(left, right)
	elseif op == "!=" then
		return not Values.looseEqual(left, right)
	elseif op == "+" and (type(left) == "string" or type(right) == "string") then
		return Values.string(left) .. Values.string(right)
	end
	local a, b = Values.number(left), Values.number(right)
	if op == "+" then
		return safeNumber(a + b)
	elseif op == "-" then
		return safeNumber(a - b)
	elseif op == "*" then
		return safeNumber(a * b)
	elseif op == "/" then
		return if b == 0 then 0 else safeNumber(a / b)
	elseif op == "%" then
		return if b == 0 then 0 else safeNumber(math.fmod(a, b))
	elseif op == ">" then
		return a > b
	elseif op == "<" then
		return a < b
	elseif op == ">=" then
		return a >= b
	end
	return a <= b
end

local privateKeys = { __openui_loading = true, __openui_refetching = true, __openui_errors = true }

local function property(value: Value, field: string): Value
	if privateKeys[field] then
		return null
	end
	if Model.isArray(value) then
		if field == "length" then
			return #value
		elseif field == "0" or field:match("^[1-9]%d*$") then
			local index = tonumber(field) :: number
			return Values.normalize(value[index + 1])
		end
	elseif Model.isObject(value) then
		return Values.normalize(value[field])
	end
	return null
end

function Values.access(value: Value, key: Value, member: boolean): Value
	if Model.isNull(key) or key == Model.omit then
		return null
	end
	local field = Values.string(key)
	if privateKeys[field] then
		return null
	end
	if Model.isArray(value) then
		if member then
			if field == "length" then
				return #value
			end
			local result = table.create(#value)
			for index, item in value do
				result[index] = property(item, field)
			end
			return result
		end
		local index = if type(key) == "number" or type(key) == "string" and key:match("^%d+$")
			then tonumber(key)
			else nil
		return if index and index >= 0 and index % 1 == 0 then Values.normalize(value[index + 1]) else null
	end
	return property(value, field)
end

local function fieldValue(value: Value, field: string): Value
	if field ~= "" then
		for part in (field .. "."):gmatch("(.-)%.") do
			value = property(value, part)
		end
	end
	return value
end

local comparisons = { ["=="] = true, ["!="] = true, [">"] = true, ["<"] = true, [">="] = true, ["<="] = true }

-- Match the Godot port's common Latin weights where Luau has no locale API.
local accents: { [string]: string } = {
	["à"] = "a1",
	["á"] = "a2",
	["â"] = "a3",
	["ã"] = "a4",
	["ä"] = "a5",
	["å"] = "a6",
	["ç"] = "c1",
	["è"] = "e1",
	["é"] = "e2",
	["ê"] = "e3",
	["ë"] = "e5",
	["ì"] = "i1",
	["í"] = "i2",
	["î"] = "i3",
	["ï"] = "i5",
	["ñ"] = "n4",
	["ò"] = "o1",
	["ó"] = "o2",
	["ô"] = "o3",
	["õ"] = "o4",
	["ö"] = "o5",
	["ø"] = "o6",
	["ù"] = "u1",
	["ú"] = "u2",
	["û"] = "u3",
	["ü"] = "u5",
	["ý"] = "y2",
	["ÿ"] = "y5",
}
local lowerLatin: { [string]: string } = { ["Ÿ"] = "ÿ" }
for point = 0xC0, 0xDE do
	if point ~= 0xD7 then
		lowerLatin[utf8.char(point)] = utf8.char(point + 0x20)
	end
end

local function collationKey(value: string): (string, string, string)
	local letters, marks, casing = {}, {}, {}
	for character in value:gmatch(".[\128-\191]*") do
		local lower = lowerLatin[character] or character:lower()
		local weight = accents[lower]
		table.insert(letters, if weight then weight:sub(1, 1) else lower)
		table.insert(marks, if weight then weight:sub(2) else "0")
		table.insert(casing, if lower == character then "0" else "1")
	end
	return table.concat(letters), table.concat(marks), table.concat(casing)
end

-- Mixing numeric and text comparisons can produce a non-transitive order.
-- Match V8's initial run and binary insertion for short lists, as the Swift
-- and Kotlin ports do. Stable merges handle longer lists without relying on
-- the stricter comparator contract of table.sort.
local function stableSort<T>(items: { T }, less: (T, T) -> boolean): { T }
	local count = #items
	if count < 2 then
		return items
	elseif count < 64 then
		local descending = less(items[2], items[1])
		local run = 2
		while run < count and less(items[run + 1], items[run]) == descending do
			run += 1
		end
		if descending then
			for index = 1, math.floor(run / 2) do
				local opposite = run + 1 - index
				items[index], items[opposite] = items[opposite], items[index]
			end
		end
		for index = run + 1, count do
			local value = items[index]
			local first, last = 1, index
			while first < last do
				local middle = math.floor((first + last) / 2)
				if less(value, items[middle]) then
					last = middle
				else
					first = middle + 1
				end
			end
			table.move(items, first, index - 1, first + 1)
			items[first] = value
		end
		return items
	end
	local buffer: { T } = table.create(count)
	local width = 1
	while width < count do
		for first = 1, count, 2 * width do
			local left, right = first, math.min(first + width, count + 1)
			local middle, after = right, math.min(right + width, count + 1)
			for destination = first, after - 1 do
				if right < after and (left == middle or less(items[right], items[left])) then
					buffer[destination] = items[right]
					right += 1
				else
					buffer[destination] = items[left]
					left += 1
				end
			end
		end
		items, buffer = buffer, items
		width *= 2
	end
	return items
end

function Values.builtin(name: string, args: { Value }): Value
	local input = args[1]
	if name == "Round" or name == "Abs" or name == "Floor" or name == "Ceil" then
		local places = math.clamp(Values.number(args[2]), -308, 308)
		local factor = 10 ^ places
		local function apply(value: Value, depth: number): Value
			if Model.isArray(value) and depth < 192 then
				local array = table.create(#value)
				for index, item in value do
					array[index] = apply(item, depth + 1)
				end
				return array
			end
			local number = Values.number(value)
			if name == "Abs" then
				return math.abs(number)
			elseif name == "Floor" then
				return math.floor(number)
			elseif name == "Ceil" then
				return math.ceil(number)
			end
			local scaled = number * factor
			local integer = math.floor(scaled)
			return (if scaled - integer >= 0.5 then integer + 1 else integer) / factor
		end
		return apply(input, 0)
	end
	if not Model.isArray(input) then
		if name == "Sort" then
			return Values.normalize(input)
		elseif name == "Filter" then
			return {}
		elseif name == "First" or name == "Last" then
			return null
		end
		return 0
	elseif name == "Count" then
		return #input
	elseif name == "First" or name == "Last" then
		return Values.normalize(input[if name == "First" then 1 else #input])
	elseif name == "Filter" then
		local result = {}
		local field = Values.string(args[2])
		local op = if Model.isNull(args[3]) then "==" else Values.string(args[3])
		for _, item in input do
			local value = fieldValue(item, field)
			if
				(op == "contains" and Values.string(value):find(Values.string(args[4]), 1, true))
				or (comparisons[op] and Values.binary(op, value, args[4]))
			then
				table.insert(result, item)
			end
		end
		return result
	elseif name == "Sort" then
		local sorted = {}
		local field = Values.string(args[2])
		local desc = args[3] == "desc"
		for index, value in input do
			local key = fieldValue(value, field)
			local letters, marks, casing = collationKey(Values.string(key))
			sorted[index] = {
				value = value,
				numeric = if key ~= "" then Values.numeric(key) else nil,
				letters = letters,
				marks = marks,
				casing = casing,
			}
		end
		sorted = stableSort(sorted, function(a, b)
			if a.numeric ~= nil and b.numeric ~= nil then
				if a.numeric ~= b.numeric then
					return if desc then a.numeric > b.numeric else a.numeric < b.numeric
				end
			else
				if a.letters ~= b.letters then
					return if desc then a.letters > b.letters else a.letters < b.letters
				elseif a.marks ~= b.marks then
					return if desc then a.marks > b.marks else a.marks < b.marks
				elseif a.casing ~= b.casing then
					return if desc then a.casing > b.casing else a.casing < b.casing
				end
			end
			return false
		end)
		local result = table.create(#sorted)
		for index, item in sorted do
			result[index] = item.value
		end
		return result
	end
	if #input == 0 then
		return 0
	end
	local total = if name == "Min" or name == "Max" then Values.number(input[1]) else 0
	for _, item in input do
		local number = Values.number(item)
		total = if name == "Min"
			then math.min(total, number)
			elseif name == "Max" then math.max(total, number)
			else safeNumber(total + number)
	end
	return if name == "Avg" then total / #input else total
end

return Values
