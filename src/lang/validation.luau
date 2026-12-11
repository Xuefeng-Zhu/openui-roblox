--!strict

local Model = require("./model")
local Values = require("./values")
local Regex = require("./regex")

local Validation = {}

local function empty(value: Model.Value): boolean
	return Model.isNull(value) or value == "" or (type(value) == "table" and next(value) == nil)
end

local function validEmail(value: string): boolean
	for _, point in Regex.units(value) do
		if Regex.space(point) then
			return false
		end
	end
	return value:match("^[^@]+@[^@]+%.[^@]+$") ~= nil
end

local function validUrl(value: string): boolean
	for _, point in Regex.units(value) do
		if Regex.space(point) or point < 32 then
			return false
		end
	end
	local authority = value:match("^[%a][%w+%.%-]*://([^/?#]+)")
	if not authority then
		return false
	end
	local hostPort = authority:match(".*@(.*)$") or authority
	local host, port
	if hostPort:sub(1, 1) == "[" then
		host, port = hostPort:match("^(%[[%x:%.]+%]):?(%d*)$")
		if host and not host:find(":", 1, true) then
			return false
		end
	else
		host, port = hostPort:match("^([^:%[%]<>\\" .. '"' .. "|^%%]+):?(%d*)$")
	end
	return host ~= nil and (not port or port == "" or (tonumber(port) :: number) <= 65535)
end

function Validation.check(value: Model.Value, rules: Model.Object?): string?
	if not rules then
		return nil
	end
	if empty(value) then
		return if rules.required == true then "This field is required" else nil
	end
	if rules.required == true and Model.isObject(value) then
		local allUnchecked = true
		for _, selected in value do
			if selected ~= false then
				allUnchecked = false
				break
			end
		end
		if allUnchecked then
			return "At least one option is required"
		end
	end
	local text = Values.string(value)
	if rules.email == true and not validEmail(text) then
		return "Enter a valid email address"
	elseif rules.url == true and not validUrl(text) then
		return "Enter an absolute URL"
	elseif
		rules.numeric == true
		and (
			type(value) ~= "number" and (type(value) ~= "string" or Values.parseFloat(text) == nil)
			or type(value) == "number" and value ~= value
		)
	then
		return "Enter a number"
	end
	if type(rules.minLength) == "number" or type(rules.maxLength) == "number" then
		local length = if Model.isArray(value) then #value else #Regex.units(text)
		if type(rules.minLength) == "number" and length < rules.minLength then
			return "Use at least " .. rules.minLength .. " characters"
		elseif type(rules.maxLength) == "number" and length > rules.maxLength then
			return "Use at most " .. rules.maxLength .. " characters"
		end
	end
	local number = if type(value) == "number" then value else Values.parseFloat(text)
	if type(rules.min) == "number" and number and number < rules.min then
		return "Enter a value of at least " .. rules.min
	elseif type(rules.max) == "number" and number and number > rules.max then
		return "Enter a value of at most " .. rules.max
	elseif type(rules.pattern) == "string" and not Regex.matches(rules.pattern, text) then
		return "Match the required pattern"
	end
	return nil
end

return Validation
