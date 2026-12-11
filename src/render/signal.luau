--!strict

export type Connection = { Connected: boolean, Disconnect: (Connection) -> () }
type Listener = { connection: Connection, callback: (...any) -> () }
type Data = { _listeners: { Listener }, _destroyed: boolean }
local Signal = {}
Signal.__index = Signal
export type Signal = typeof(setmetatable({} :: Data, Signal))

function Signal.new(): Signal
	return setmetatable({ _listeners = {}, _destroyed = false }, Signal)
end

function Signal.Connect(self: Signal, callback: (...any) -> ()): Connection
	local connection = { Connected = not self._destroyed } :: Connection
	local listener = { connection = connection, callback = callback }
	local listenerSignal = self
	function connection:Disconnect()
		if self.Connected then
			self.Connected = false
			local index = table.find(listenerSignal._listeners, listener)
			if index then
				table.remove(listenerSignal._listeners, index)
			end
		end
	end
	if connection.Connected then
		table.insert(self._listeners, listener)
	end
	return connection
end

function Signal.Fire(self: Signal, ...: any)
	for _, listener in table.clone(self._listeners) do
		if listener.connection.Connected then
			listener.callback(...)
		end
	end
end

function Signal.Destroy(self: Signal)
	self._destroyed = true
	for _, listener in self._listeners do
		listener.connection.Connected = false
	end
	table.clear(self._listeners)
end

return Signal
