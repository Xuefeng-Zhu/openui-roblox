--!strict

type Weights = { primary: string, secondary: string, tertiary: string }
type Entry = { weights: Weights?, next: { [number]: Entry }? }
type Data = {
	entries: { [number]: Entry },
	classes: { [number]: number },
	decompositions: { [number]: { number } },
}

local Collation = {}
local loaded: Data?

local function codepoints(hex: string): { number }
	local points = {}
	for point in hex:gmatch("%x+") do
		table.insert(points, assert(tonumber(point, 16)))
	end
	return points
end

local function load(): Data
	local source = require("./collation_data")
	local data: Data = { entries = {}, classes = {}, decompositions = {} }
	for code, class in source.classes:gmatch("(%x+);(%d+)") do
		data.classes[assert(tonumber(code, 16))] = assert(tonumber(class))
	end
	for code, sequence in source.decompositions:gmatch("(%x+);([ %x]+)") do
		data.decompositions[assert(tonumber(code, 16))] = codepoints(sequence)
	end
	for _, chunk in source.weights do
		for sequence, primary, secondary, tertiary in chunk:gmatch("([ %x]+);(%x*);(%x*);(%x*)") do
			local points = codepoints(sequence)
			local entries = data.entries
			for index, point in points do
				local entry: Entry = entries[point] or {}
				entries[point] = entry
				if index == #points then
					entry.weights = { primary = primary, secondary = secondary, tertiary = tertiary }
				else
					local children = entry.next or {}
					entry.next = children
					entries = children
				end
			end
		end
	end
	loaded = data
	return data
end

local function normalize(value: string, data: Data): { number }
	local result: { number } = {}
	local function append(point: number)
		local class = data.classes[point] or 0
		local at = #result + 1
		if class ~= 0 then
			while at > 1 and (data.classes[result[at - 1]] or 0) > class do
				at -= 1
			end
		end
		table.insert(result, at, point)
	end
	for _, point in utf8.codes(value) do
		local decomposition = data.decompositions[point]
		if decomposition then
			for _, part in decomposition do
				append(part)
			end
		elseif point >= 0xAC00 and point <= 0xD7A3 then
			-- Unicode specifies Hangul decomposition algorithmically.
			local syllable = point - 0xAC00
			append(0x1100 + math.floor(syllable / 588))
			append(0x1161 + math.floor(syllable % 588 / 28))
			if syllable % 28 ~= 0 then
				append(0x11A7 + syllable % 28)
			end
		else
			append(point)
		end
	end
	return result
end

function Collation.key(value: string): (string, string, string)
	if utf8.len(value) == nil then
		return "FFFF" .. value, "", ""
	end
	local data = loaded or load()
	local points = normalize(value, data)
	local primary, secondary, tertiary = {}, {}, {}
	local index = 1
	while index <= #points do
		local point = points[index]
		local entry = data.entries[point]
		local weights = if entry then entry.weights else nil
		local last = index
		local nextIndex = index + 1
		while entry and entry.next and points[nextIndex] do
			entry = entry.next[points[nextIndex]]
			if entry and entry.weights then
				weights, last = entry.weights, nextIndex
			end
			nextIndex += 1
		end
		if weights then
			table.insert(primary, weights.primary)
			table.insert(secondary, weights.secondary)
			table.insert(tertiary, weights.tertiary)
		else
			-- Unsupported scripts retain deterministic code-point order after explicit weights.
			table.insert(primary, string.format("FFFF%04X%04X", math.floor(point / 0x10000), point % 0x10000))
		end
		index = last + 1
	end
	return table.concat(primary), table.concat(secondary), table.concat(tertiary)
end

return Collation
