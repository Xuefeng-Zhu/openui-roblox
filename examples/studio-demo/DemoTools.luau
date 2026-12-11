--!strict

local DemoTools = {}

function DemoTools.create()
	local inventories: { [any]: { [string]: number } } = {}
	local initial = { ["Med kit"] = 8, ["Shield cell"] = 12, ["Flare pack"] = 5 }
	local function inventory(player: any): { [string]: number }
		if not inventories[player] then
			inventories[player] = table.clone(initial)
		end
		return inventories[player]
	end
	local tools = {
		get_inventory = {
			kind = "query",
			description = "Get the player's available medKits, shieldCells, and flarePacks. Takes no arguments.",
			inputSchema = { type = "object", properties = {} },
			outputSchema = {
				type = "object",
				properties = {
					medKits = { type = "number" },
					shieldCells = { type = "number" },
					flarePacks = { type = "number" },
				},
			},
			run = function(player: any)
				local stock = inventory(player)
				return {
					medKits = stock["Med kit"],
					shieldCells = stock["Shield cell"],
					flarePacks = stock["Flare pack"],
				}
			end,
		},
		reserve_item = {
			kind = "mutation",
			description = 'Reserve exactly one item for the current player. Pass item as "Med kit", "Shield cell", or "Flare pack".',
			inputSchema = {
				type = "object",
				properties = { item = { type = "string" } },
				required = { "item" },
			},
			outputSchema = { type = "object", properties = { remaining = { type = "number" } } },
			run = function(player: any, args: any)
				local stock = inventory(player)
				local current = if type(args.item) == "string" then stock[args.item] else nil
				assert(current and current > 0, "Unknown item or out of stock")
				stock[args.item] = current - 1
				return { remaining = current - 1 }
			end,
		},
	}
	return tools, function(player: any)
		inventories[player] = nil
	end
end

return DemoTools
