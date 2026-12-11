--!strict

local Model = require("./model")
type Value = Model.Value
type Object = Model.Object

local Json = {}

local escapes: { [string]: string } = {
	['"'] = '"',
	["\\"] = "\\",
	["/"] = "/",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
}

-- Returns the decoded character and the next byte after a valid Unicode escape.
function Json.unicode(source: string, from: number): (string?, number)
	local digits = source:sub(from, from + 3)
	local code = if digits:match("^%x%x%x%x$") then tonumber(digits, 16) else nil
	if not code then
		return nil, from
	end
	local cursor = from + 4
	if code >= 0xD800 and code <= 0xDBFF and source:sub(cursor, cursor + 1) == "\\u" then
		local lowDigits = source:sub(cursor + 2, cursor + 5)
		local low = if lowDigits:match("^%x%x%x%x$") then tonumber(lowDigits, 16) else nil
		if low and low >= 0xDC00 and low <= 0xDFFF then
			code = 0x10000 + (code - 0xD800) * 1024 + low - 0xDC00
			cursor += 6
		end
	end
	if code >= 0xD800 and code <= 0xDFFF then
		code = 0xFFFD
	end
	return utf8.char(code), cursor
end

function Json.decode(source: string): Value
	local cursor = 1
	local function skip()
		cursor = source:find("%S", cursor) or #source + 1
	end
	local function expect(character: string)
		assert(source:sub(cursor, cursor) == character, "Expected " .. character .. " at byte " .. cursor)
		cursor += 1
	end
	local function readString(): string
		expect('"')
		local parts = {}
		while cursor <= #source do
			local special = source:find('[%z\1-\31"\\]', cursor) or #source + 1
			table.insert(parts, source:sub(cursor, special - 1))
			local character = source:sub(special, special)
			cursor = special + 1
			if character == '"' then
				return table.concat(parts)
			end
			assert(character == "\\", "Invalid JSON string")
			local escape = source:sub(cursor, cursor)
			cursor += 1
			if escape == "u" then
				local decoded, nextByte = Json.unicode(source, cursor)
				assert(decoded, "Invalid Unicode escape")
				table.insert(parts, decoded)
				cursor = nextByte
			else
				local decoded = escapes[escape]
				assert(decoded, "Invalid JSON escape")
				table.insert(parts, decoded)
			end
		end
		error("Unterminated JSON string")
	end
	local function read(depth: number): Value
		assert(depth < 256, "JSON nesting limit exceeded")
		skip()
		local character = source:sub(cursor, cursor)
		if character == '"' then
			return readString()
		elseif character == "{" or character == "[" then
			cursor += 1
			skip()
			local isObject = character == "{"
			local closing = if isObject then "}" else "]"
			local result: Object = {}
			local keys = {}
			if source:sub(cursor, cursor) ~= closing then
				repeat
					if isObject then
						local key = readString()
						skip()
						expect(":")
						if result[key] == nil then
							table.insert(keys, key)
						end
						result[key] = read(depth + 1)
					else
						table.insert(result, read(depth + 1))
					end
					skip()
					if source:sub(cursor, cursor) == closing then
						break
					end
					expect(",")
					skip()
				until false
			end
			expect(closing)
			return if isObject then Model.object(result, keys) else result
		end
		for word, value in { ["true"] = true, ["false"] = false, ["null"] = Model.null } do
			if source:sub(cursor, cursor + #word - 1) == word then
				cursor += #word
				return value
			end
		end
		local token = source:match("^%-?%d+%.?%d*[eE]?[+%-]?%d*", cursor)
		local number = if token then tonumber(token) else nil
		assert(
			token
				and number
				and not token:match("^%-?0%d")
				and not token:match("%.[^%d]")
				and not token:match("%.$"),
			"Invalid JSON number at byte " .. cursor
		)
		cursor += #token
		return number
	end
	local result = read(0)
	skip()
	assert(cursor > #source, "Unexpected JSON suffix at byte " .. cursor)
	return result
end

local function quote(value: string): string
	local escaped = value:gsub('[%z\1-\31"\\]', function(character)
		if character == '"' or character == "\\" then
			return "\\" .. character
		end
		for escape, decoded in escapes do
			if decoded == character then
				return "\\" .. escape
			end
		end
		return string.format("\\u%04x", string.byte(character))
	end)
	return '"' .. escaped .. '"'
end

Json.quote = quote

function Json.encode(value: Value): string
	local active: { [Value]: boolean } = {}
	local function write(item: Value): string
		if Model.isNull(item) or type(item) == "number" and (item ~= item or math.abs(item) == math.huge) then
			return "null"
		elseif type(item) == "string" then
			return quote(item)
		elseif type(item) == "boolean" or type(item) == "number" then
			return tostring(item)
		end
		assert(type(item) == "table" and not active[item], "Expected an acyclic JSON value")
		active[item] = true
		local parts = {}
		local array = Model.isArray(item)
		if array then
			for _, element in item do
				table.insert(parts, write(element))
			end
		else
			for _, key in Model.keys(item) do
				table.insert(parts, quote(key) .. ":" .. write(item[key]))
			end
		end
		active[item] = nil
		return if array
			then "[" .. table.concat(parts, ",") .. "]"
			else "{" .. table.concat(parts, ",") .. "}"
	end
	return write(value)
end

return Json
