-- Wraps NewDex_Event. RemoteInstances are sent as ids.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteInstance = require(script.Parent.RemoteInstance)

local event = ReplicatedStorage:WaitForChild("NewDex_Event") :: RemoteFunction

local Server = {}

local function decode(value)
	if type(value) ~= "table" then
		return value
	elseif value.DexChain then
		return RemoteInstance.fromChain(value.DexChain)
	end
	local decoded = {}
	for key, item in value do
		decoded[key] = if type(item) == "table" and item.DexChain then RemoteInstance.fromChain(item.DexChain) else item
	end
	return decoded
end

--- Yields. Returns success and the result or error.
function Server.invoke(action: string, ...: any): (boolean, any)
	local count = select("#", ...)
	local arguments, hasReference = { ... }, false
	for index = 1, count do
		if RemoteInstance.is(arguments[index]) then
			arguments[index] = { DexRef = arguments[index].Id }
			hasReference = true
		end
	end
	local ok, result = pcall(event.InvokeServer, event, action, table.unpack(arguments, 1, count))
	return ok, if ok and hasReference then decode(result) else result
end

--- Like invoke, but for ServerContext
function Server.request(name: string, ...: any): (boolean, any)
	return pcall(event.InvokeServer, event, "ServerContext", name, ...)
end

return Server
