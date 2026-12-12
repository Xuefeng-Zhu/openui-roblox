--!strict

local recordings = require("./DemoReplays")

return function(text: string, current: string?, _: any, context: any): { string }?
	local request = text:lower()
	if current then
		-- These short sample patches let the offline demo exercise in-place editing.
		if current:find("stationHeader =", 1, true) and request:find("title", 1, true) then
			return { 'stationHeader = CardHeader("Station Alpha", "Operations dashboard")' }
		elseif current:find("formHeader =", 1, true) and request:find("register", 1, true) then
			local values = type(context) == "table" and context.values
			local crew = type(values) == "table" and values.crew
			local field = type(crew) == "table" and crew.callsign
			local callsign = type(field) == "table" and field.value
			if type(callsign) == "string" and callsign:match("^[%w_%-]+$") and #callsign <= 12 then
				local receipt = 'formHeader = InlineHeader("Crew details received", "Registered %s")'
				return { receipt:format(callsign) }
			end
			return { 'formHeader = InlineHeader("Crew details received", "Registration submitted")' }
		elseif current:find("inventoryQuery =", 1, true) and request:find("title", 1, true) then
			local heading = current:match('(%w+)%s*=%s*TextContent%("Orbital')
			if heading then
				return { heading .. ' = TextContent("Outpost Supplies", "large-heavy")' }
			end
		end
		return nil
	end
	if request:find("dashboard", 1, true) then
		return recordings.dashboard.chunks
	elseif request:find("registration", 1, true) or request:find("form", 1, true) then
		return recordings.form.chunks
	elseif request:find("shop", 1, true) or request:find("inventory", 1, true) then
		return recordings.inventory.chunks
	end
	return nil
end
