-- Handlers can disconnect while it fires

local Signal = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({ _handlers = {} }, Signal)
end

--- Returns a disconnect function
function Signal:Connect(handler: (...any) -> ())
	local key = {}
	self._handlers[key] = handler
	return function()
		self._handlers[key] = nil
	end
end

--- Errors in one handler don't stop the rest
function Signal:Fire(...)
	for key, handler in table.clone(self._handlers) do
		if self._handlers[key] then
			task.spawn(handler, ...)
		end
	end
end

return Signal
