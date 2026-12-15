-- Wraps NewDex_Event. RemoteInstances are sent as ids.
-- Portable Dex has no server: Server.Local then holds actions that run on this client instead.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteInstance = require(script.Parent.RemoteInstance)

local Server = {}

--- Lowercase action name -> function(...), set when Dex runs without a server
Server.Local = nil :: { [string]: (...any) -> any }?

local event: RemoteFunction? = nil
local function getEvent(): RemoteFunction
	if not event then
		event = ReplicatedStorage:WaitForChild("NewDex_Event") :: RemoteFunction
	end
	return event :: RemoteFunction
end

--- Whether Dex runs without a server
function Server.isPortable(): boolean
	return Server.Local ~= nil
end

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
	local actions = Server.Local
	if actions then
		local run = actions[string.lower(action)]
		if not run then
			return false, `{action} needs the NewDex server.`
		end
		return pcall(run, ...)
	end
	local count = select("#", ...)
	local arguments, hasReference = { ... }, false
	for index = 1, count do
		if RemoteInstance.is(arguments[index]) then
			arguments[index] = { DexRef = arguments[index].Id }
			hasReference = true
		end
	end
	local remote = getEvent()
	local ok, result = pcall(remote.InvokeServer, remote, action, table.unpack(arguments, 1, count))
	return ok, if ok and hasReference then decode(result) else result
end

--- Like invoke, but for ServerContext
function Server.request(name: string, ...: any): (boolean, any)
	if Server.Local then
		return false, "The server view needs the NewDex server."
	end
	local remote = getEvent()
	return pcall(remote.InvokeServer, remote, "ServerContext", name, ...)
end

return Server
