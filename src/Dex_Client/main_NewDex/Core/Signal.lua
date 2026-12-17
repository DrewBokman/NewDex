--!strict
-- Handlers can disconnect while it fires

local Signal = {}
Signal.__index = Signal

type Data = { _handlers: { [any]: (...any) -> () } }
export type Signal = typeof(setmetatable({} :: Data, Signal))

function Signal.new(): Signal
	return setmetatable({ _handlers = {} } :: Data, Signal)
end

--- Returns a disconnect function
function Signal.Connect(self: Signal, handler: (...any) -> ()): () -> ()
	local key = {}
	self._handlers[key] = handler
	return function()
		self._handlers[key] = nil :: any
	end
end

--- Errors in one handler don't stop the rest
function Signal.Fire(self: Signal, ...: any)
	for key, handler in table.clone(self._handlers) do
		if self._handlers[key] then
			task.spawn(handler, ...)
		end
	end
end

return Signal
