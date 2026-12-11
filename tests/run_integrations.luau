--!strict

local OpenUI = require("../src")
local Mock = require("./mock/roblox")
local Support = require("./support")
local inventory = require("../examples/inventory_slot")

return function(): Support.Counts
	return Support.run("Native integration", {
		{
			name = "unrestricted custom slots reconcile primitives and components in order",
			check = function()
				OpenUI.register("MixedSlot", {
					type = "object",
					properties = OpenUI.object({ items = { type = "array" } }, { "items" }),
					required = { "items" },
				}, function(ctx)
					local root = ctx.part("root", "Frame")
					ctx.part(
						"Layout",
						"UIListLayout",
						{ SortOrder = ctx.env.Enum.SortOrder.LayoutOrder },
						root
					)
					ctx.mount("items", ctx.props.items, root)
					return root
				end)
				local env = Mock.new()
				local view = OpenUI.mount(env.Instance.new("Frame"), { env = env })
				view:setResponse('root = MixedSlot(["note", 7, true, null, TextContent("tail")])')
				local root = assert(view:instanceFor("root"))
				local function labels()
					local found = {}
					for _, item in root:GetChildren() do
						if item:IsA("TextLabel") then
							table.insert(found, item)
						end
					end
					table.sort(found, function(a, b)
						return a.LayoutOrder < b.LayoutOrder
					end)
					return found
				end
				local before = labels()
				assert(#before == 4)
				for index, text in { "note", "7", "true", "tail" } do
					assert(before[index].Text == text and before[index].LayoutOrder == index * 10)
				end
				view:edit('root = MixedSlot(["revised", 8, false, null, TextContent("tail")])')
				local after = labels()
				assert(#after == #before)
				for index, text in { "revised", "8", "false", "tail" } do
					assert(after[index] == before[index] and after[index].Text == text)
				end
				view:setResponse('root = Card(["note", 7, true, null, TextContent("tail")])')
				local count = 0
				for _, item in view:instanceFor("root"):GetChildren() do
					if item:IsA("TextLabel") then
						count += 1
						assert(item.Text == "tail")
					end
				end
				assert(count == 1 and #view._runtime.frame.errors > 0)
				view:destroy()
			end,
		},
		{
			name = "query skeleton, retry and stale data after a later failure",
			check = function()
				local env = Mock.new()
				local first, second
				local runs = 0
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					tools = {
						provider = {
							stock = function()
								runs += 1
								if runs == 1 then
									first = coroutine.running()
									coroutine.yield()
									error("Inventory service is offline", 0)
								elseif runs == 2 then
									second = coroutine.running()
									coroutine.yield()
									return { label = "12 units available" }
								end
								error("Inventory service timed out", 0)
							end,
						},
					},
				})
				view:setResponse([[
root = Stack([quantity])
$region = "east"
stock = Query("stock", { region: $region })
quantity = TextContent(stock.label)
]])
				assert(view.root:FindFirstChild("Skeleton_1", true))
				assert(coroutine.resume(first))
				env.tick()
				Mock.click(assert(view.root:FindFirstChild("Retry", true)))
				env.tick()
				assert(view.root:FindFirstChild("Skeleton_1", true))
				assert(coroutine.resume(second))
				env.tick()
				local label = assert(view:instanceFor("quantity"))
				assert(label.Text == "12 units available")
				assert(view:instanceFor("ToolStatus:stock") == nil)
				view:setState({ state = { ["$region"] = "west" }, forms = {} })
				assert(view:instanceFor("quantity") == label)
				assert(view.root:FindFirstChild("Retry", true) and runs == 3)
				view:destroy()
			end,
		},
		{
			name = "custom factory receives slots, fields, actions, theme and active prompt schema",
			check = function()
				inventory(OpenUI)
				local env = Mock.new()
				local events = {}
				local view = OpenUI.mount(env.Instance.new("Frame"), {
					env = env,
					onAction = function(event)
						table.insert(events, event)
					end,
				})
				view:setResponse([[
root = Stack([slot])
$count = 2
slot = InventorySlot("Fuel cell", $count, details, Action([@ToAssistant("Selected")]))
details = TextContent("Cargo inventory")
]])
				assert(OpenUI.Prompt.generate(view.library):find("InventorySlot(", 1, true))
				local button = assert(view:instanceFor("slot"))
				assert(view:instanceFor("details").Text == "Cargo inventory")
				assert(button.Text == "Fuel cell ×2" and button.BackgroundColor3 == view.theme.accent)
				Mock.click(button)
				env.tick()
				assert(view:getState().state["$count"] == 3 and #events == 1)
				assert(view:instanceFor("slot") == button and button.Text == "Fuel cell ×3")
				view:destroy()
			end,
		},
	})
end
