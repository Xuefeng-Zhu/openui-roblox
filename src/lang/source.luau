--!strict

local Json = require("./json")
local Model = require("./model")

local Source = {}
local prefix = "]]>openui:"

export type Message = { content: string, context: Model.Value, attributes: Model.Object, complete: boolean }

local function marker(line: string): (string?, number?, string?)
	local start, after, kind, tail = line:find("^%]%]>openui:([a-z]+)(.*)$")
	if not start then
		start, after, kind, tail = line:find("%]%]>openui:(content)(.*)$")
	end
	if after and (tail == "" or tail:sub(1, 1) == "?" or kind == "scripts" and tail:sub(1, 1) == " ") then
		return kind, start, tail
	end
	return nil, nil, nil
end

local function decodeAttribute(value: string): string
	return (
		value:gsub("+", " "):gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16) :: number)
		end)
	)
end

local function encodeAttribute(value: string): string
	return (
		value:gsub("[^%w_.%*-]", function(character)
			return if character == " " then "+" else string.format("%%%02X", string.byte(character))
		end)
	)
end

local function decodeContext(content: string): Model.Value
	local ok, context = pcall(Json.decode, content)
	return if ok then context else content
end

local function readSections(source: string, final: boolean): (Message, number, number)
	local result: Message = { content = "", context = nil, attributes = Model.object(), complete = false }
	local contentStart, contentEnd = 1, #source
	local section = "content"
	local sectionStart = 1
	local cursor = 1
	while cursor <= #source do
		local newline = source:find("\n", cursor, true)
		local line = source:sub(cursor, if newline then newline - 1 else #source):gsub("\r$", "")
		local kind, start, tail = marker(line)
		if not final and not newline then
			local possible = line:find("]]", 1, true)
			local remainder = if possible then line:sub(possible) else line
			if
				remainder ~= ""
				and (prefix:sub(1, #remainder) == remainder or remainder:sub(1, #prefix) == prefix)
			then
				kind, start = "pending", possible or 1
			end
		end
		if kind and start then
			local boundary = cursor + start - 1
			local last = boundary - 1
			if source:sub(last, last) == "\n" then
				last -= 1
				if source:sub(last, last) == "\r" then
					last -= 1
				end
			end
			if section == "content" then
				contentEnd = last
			elseif section == "context" then
				result.context = decodeContext(source:sub(sectionStart, last))
			end
			section = kind
			sectionStart = (newline or #source) + 1
			if kind == "content" then
				contentStart, contentEnd = sectionStart, #source
				result.attributes = Model.object()
				result.context = nil
				result.complete = false
				if tail and tail:sub(1, 1) == "?" then
					for pair in tail:sub(2):gmatch("[^&]+") do
						local key, value = pair:match("^([^=]+)=?(.*)$")
						if key then
							result.attributes[decodeAttribute(key)] = decodeAttribute(value)
						end
					end
				end
			elseif kind == "end" then
				result.complete = true
			end
		end
		cursor = (newline or #source) + 1
	end
	if section == "context" then
		result.context = decodeContext(source:sub(sectionStart))
	end
	result.content = source:sub(contentStart, contentEnd)
	return result, contentStart, contentEnd
end

function Source.readMessage(source: string): Message
	local message = readSections(source, true)
	return message
end

function Source.writeMessage(
	content: string,
	context: Model.Value?,
	attributes: Model.Object?,
	complete: boolean?
): string
	local params = {}
	if attributes then
		for _, key in Model.keys(attributes) do
			table.insert(params, encodeAttribute(key) .. "=" .. encodeAttribute(tostring(attributes[key])))
		end
	end
	local header = prefix .. "content" .. (if #params > 0 then "?" .. table.concat(params, "&") else "")
	local parts = { header, content }
	if context ~= nil then
		table.insert(parts, prefix .. "context")
		table.insert(parts, if type(context) == "string" then context else Json.encode(context))
	end
	if complete then
		table.insert(parts, prefix .. "end")
	end
	return table.concat(parts, "\n")
end

local function header(line: string): boolean
	local equalAt = line:match("^%s*%$?[%a_][%w_]*%s*=()")
	return equalAt ~= nil and line:sub(equalAt, equalAt) ~= "="
end

local function openQuote(line: string, quote: string, allow: boolean): string
	if quote == "" and not allow then
		return ""
	end
	local cursor = 1
	while cursor <= #line do
		local character = line:sub(cursor, cursor)
		if quote ~= "" then
			if character == "\\" then
				cursor += 1
			elseif character == quote then
				quote = ""
			end
		elseif character == '"' or character == "'" then
			quote = character
		elseif character == "#" or line:sub(cursor, cursor + 1) == "//" then
			break
		end
		cursor += 1
	end
	return if quote == '"' then quote else ""
end

local function mask(text: string): string
	return (text:gsub("[^\r\n]", " "))
end

-- Mask discarded source to retain byte positions and original lines for diagnostics.
function Source.prepare(source: string, final: boolean): string
	local contentStart, contentEnd = 1, #source
	if source:find("]]", 1, true) then
		local _, first, last = readSections(source, final)
		contentStart, contentEnd = first, last
	end
	local content = source:sub(contentStart, contentEnd)
	if content:find("```", 1, true) then
		local inside, outside = {}, {}
		local inBlock, scriptBlock, firstCode = false, false, false
		local fencedProgram, plainProgram = false, false
		local quote = ""
		local cursor = 1
		while cursor <= #content do
			local newline = content:find("\n", cursor, true) or #content
			local line = content:sub(cursor, newline)
			local leading, rest = line:match("^([ \t]*)```(.*)$")
			local inner, outer = mask(line), mask(line)
			if quote == "" and leading and rest and not rest:find("```", 1, true) then
				if inBlock then
					inBlock = false
				else
					inBlock, firstCode = true, true
					local body = rest:gsub("^[ \t]+", "")
					local tag, ending = body:match("^([%w_+%-]+)()")
					if tag and ending and not body:sub(ending, ending):match("[%s]") and ending <= #body then
						tag = nil
					end
					scriptBlock = tag == "openui-js"
					if not scriptBlock then
						if tag and ending and not header(body) then
							body = body:sub(ending)
						end
						inner = mask(line:sub(1, #line - #body)) .. body
					end
				end
			elseif inBlock then
				if not scriptBlock then
					inner = line
				end
			else
				outer = line
				plainProgram = plainProgram or header(line)
			end
			if inBlock and not scriptBlock then
				if
					firstCode
					and inner:find("%S")
					and not inner:match("^%s*#")
					and not inner:match("^%s*//")
				then
					fencedProgram = fencedProgram or header(inner)
					firstCode = false
				end
				quote = openQuote(inner, quote, true)
			elseif not inBlock then
				quote = openQuote(outer, quote, header(outer))
			end
			table.insert(inside, inner)
			table.insert(outside, outer)
			cursor = newline + 1
		end
		local fenced = table.concat(inside)
		content = if fencedProgram or (not plainProgram and fenced:find("%S"))
			then fenced
			else table.concat(outside)
	end
	return mask(source:sub(1, contentStart - 1)) .. content .. mask(source:sub(contentEnd + 1))
end

return Source
