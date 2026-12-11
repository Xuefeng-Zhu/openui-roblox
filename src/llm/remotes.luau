--!strict

local Remotes = {}
local names = { "request", "chunk", "done", "error", "cancel" }

function Remotes.create(parent: any, env: any?): any
	local factory = if env then env.Instance else Instance
	local folder = factory.new("Folder")
	folder.Name = "OpenUIChatRemotes"
	local remotes = { folder = folder }
	for _, name in names do
		local event = factory.new("RemoteEvent")
		event.Name = name
		event.Parent = folder
		remotes[name] = event
	end
	folder.Parent = parent
	return remotes
end

function Remotes.fromFolder(folder: any): any
	local remotes = { folder = folder }
	for _, name in names do
		remotes[name] = folder:WaitForChild(name)
	end
	return remotes
end

return Remotes
