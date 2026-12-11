--!strict

local Focus = {}

type Modal = { overlay: any, close: () -> () }
type ActiveModal = { owner: any, modal: Modal, controls: { any }, previous: any, textBox: any }
type Controller = {
	active: { ActiveModal },
	connections: { any },
	adjusting: boolean,
}
local controllers: { [any]: Controller } = {}

function Focus.visible(control: any, boundary: any?): boolean
	while control do
		if
			control:IsA("GuiObject") and not control.Visible
			or control:IsA("LayerCollector") and not control.Enabled
		then
			return false
		end
		if control == boundary then
			return true
		end
		control = control.Parent
	end
	return boundary == nil
end

function Focus.link(controls: { any }, wrap: boolean)
	for index, control in controls do
		local previous = controls[index - 1] or (if wrap then controls[#controls] else nil)
		local following = controls[index + 1] or (if wrap then controls[1] else nil)
		if control.SelectionOrder ~= index then
			control.SelectionOrder = index
		end
		if control.NextSelectionUp ~= previous then
			control.NextSelectionUp = previous
		end
		if control.NextSelectionLeft ~= previous then
			control.NextSelectionLeft = previous
		end
		if control.NextSelectionDown ~= following then
			control.NextSelectionDown = following
		end
		if control.NextSelectionRight ~= following then
			control.NextSelectionRight = following
		end
	end
end

local function canRestore(control: any): boolean
	return control ~= nil and control.Parent ~= nil and Focus.visible(control)
end

local function capture(env: any, controller: Controller, control: any, textBox: any?)
	if control and not control.Parent then
		control = nil
	end
	controller.adjusting = true
	local input = env.UserInputService
	if input then
		local focused = input:GetFocusedTextBox()
		if focused and focused ~= textBox then
			focused:ReleaseFocus()
		end
	end
	local gui = env.GuiService
	if gui and gui.SelectedObject ~= control then
		gui.SelectedObject = control
	end
	if textBox and not textBox:IsFocused() then
		textBox:CaptureFocus()
	end
	controller.adjusting = false
end

local function trap(env: any, controller: Controller)
	local gui, input = env.GuiService, env.UserInputService
	if gui then
		table.insert(
			controller.connections,
			gui:GetPropertyChangedSignal("SelectedObject"):Connect(function()
				local current = controller.active[#controller.active]
				if
					current
					and not controller.adjusting
					and not table.find(current.controls, gui.SelectedObject)
				then
					capture(env, controller, current.controls[1])
				end
			end)
		)
	end
	if not input then
		return
	end
	local keys = env.Enum.KeyCode
	table.insert(
		controller.connections,
		input.TextBoxFocused:Connect(function(box)
			local current = controller.active[#controller.active]
			if current and not controller.adjusting and not table.find(current.controls, box) then
				capture(env, controller, if gui then gui.SelectedObject else current.controls[1])
			end
		end)
	)
	table.insert(
		controller.connections,
		input.InputBegan:Connect(function(event)
			local current = controller.active[#controller.active]
			if not current then
				return
			end
			local key = event.KeyCode
			if key == keys.Escape or key == keys.ButtonB then
				current.modal.close()
			elseif key == keys.Tab and #current.controls > 0 then
				local focused = input:GetFocusedTextBox() or (gui and gui.SelectedObject)
				local reverse = input:IsKeyDown(keys.LeftShift) or input:IsKeyDown(keys.RightShift)
				local index = table.find(current.controls, focused) or (if reverse then 1 else 0)
				local control =
					current.controls[(index - 1 + (if reverse then -1 else 1)) % #current.controls + 1]
				capture(env, controller, control, if control:IsA("TextBox") then control else nil)
			end
		end)
	)
end

function Focus.updateModals(owner: any, env: any, modals: { Modal }, controls: { any }): boolean
	local key = env.GuiService or env
	local controller = controllers[key]
	if not controller then
		if #modals == 0 then
			return false
		end
		controller = { active = {}, connections = {}, adjusting = false }
		controllers[key] = controller
		trap(env, controller)
	end
	local active = controller.active
	local previousTop = active[#active]
	local retained: { [any]: boolean } = {}
	for _, modal in modals do
		local dialog = modal.overlay:FindFirstChild("Dialog")
		if not dialog or not modal.overlay.Parent then
			continue
		end
		retained[modal.overlay] = true
		local record
		for _, existing in active do
			if existing.modal.overlay == modal.overlay then
				record = existing
				break
			end
		end
		if not record then
			record = {
				owner = owner,
				modal = modal,
				controls = {},
				previous = if env.GuiService then env.GuiService.SelectedObject else nil,
				textBox = if env.UserInputService then env.UserInputService:GetFocusedTextBox() else nil,
			}
			table.insert(active, record)
		end
		record.modal = modal
		record.controls = {}
		for _, control in controls do
			-- The overlay itself stays hidden when a newer modal covers it.
			if control.Selectable and Focus.visible(control, dialog) then
				table.insert(record.controls, control)
			end
		end
		Focus.link(record.controls, true)
	end
	for index = #active, 1, -1 do
		local record = active[index]
		if record.owner == owner and not retained[record.modal.overlay] then
			local nextModal = active[index + 1]
			if
				nextModal
				and (
					nextModal.previous == nil
					or nextModal.previous:IsDescendantOf(record.modal.overlay)
					or not canRestore(nextModal.previous)
				)
			then
				nextModal.previous, nextModal.textBox = record.previous, record.textBox
			end
			table.remove(active, index)
		end
	end
	local top = active[#active]
	if previousTop and previousTop ~= top and previousTop.modal.overlay.Parent then
		previousTop.modal.overlay.Visible = false
	end
	for _, record in active do
		record.modal.overlay.Visible = record == top
	end
	if top then
		local selected = env.GuiService and env.GuiService.SelectedObject
		if not table.find(top.controls, selected) then
			local prior = previousTop and previousTop.previous
			local textBox = previousTop and previousTop.textBox
			capture(
				env,
				controller,
				if table.find(top.controls, prior) then prior else top.controls[1],
				if table.find(top.controls, textBox) then textBox else nil
			)
		end
	else
		controllers[key] = nil
		for _, connection in controller.connections do
			connection:Disconnect()
		end
		if previousTop then
			capture(
				env,
				controller,
				if canRestore(previousTop.previous) and previousTop.previous.Selectable
					then previousTop.previous
					else nil,
				if canRestore(previousTop.textBox) then previousTop.textBox else nil
			)
		end
	end
	return top ~= nil
end

return Focus
