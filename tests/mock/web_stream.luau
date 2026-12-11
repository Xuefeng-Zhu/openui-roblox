--!strict

local Signal = require("../../src/render/signal")

local WebStream = { RawStream = { Name = "RawStream" } }

function WebStream.new(handler: (any, any) -> ())
	local http = { clients = {} }
	function http:CreateWebStreamClient(streamType: any, request: any)
		assert(streamType == WebStream.RawStream and request.Method == "POST")
		local client = {
			Opened = Signal.new(),
			MessageReceived = Signal.new(),
			Error = Signal.new(),
			Closed = Signal.new(),
			ConnectionState = "Connecting",
			aborted = false,
		}
		function client:open(status: number?, headers: string?)
			assert(self.ConnectionState == "Connecting")
			self.ConnectionState = "Open"
			self.Opened:Fire(status or 200, headers or "content-type: text/event-stream")
		end
		function client:receive(message: string)
			assert(self.ConnectionState == "Open")
			self.MessageReceived:Fire(message)
		end
		function client:fail(status: number, message: string)
			assert(self.ConnectionState == "Connecting" or self.ConnectionState == "Open")
			self.ConnectionState = "Error"
			self.Error:Fire(status, message)
		end
		function client:finish()
			assert(self.ConnectionState ~= "Closed")
			self.ConnectionState = "Closed"
			self.Closed:Fire()
		end
		function client:Close()
			if self.ConnectionState ~= "Closed" then
				self.aborted = true
				self:finish()
			end
		end
		handler(request, client)
		table.insert(self.clients, client)
		return client
	end
	return http
end

return WebStream
