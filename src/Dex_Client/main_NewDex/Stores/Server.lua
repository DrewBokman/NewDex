--!strict
-- Wraps NewDex_Event. RemoteInstances are sent as ids.
-- Portable Dex has no server: Server.Local then holds actions that run on this client instead.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteInstance = require(script.Parent.RemoteInstance)

local SESSION_ATTRIBUTE = "DexSession" -- Set by the server on the copy of Dex it gives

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

local function decode(value: any): any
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

--- The id of the session the server gave this copy of Dex, or nil if it has none, such as portable Dex.
--- Read it before Dex is destroyed: it's an attribute of the Dex_Client ScreenGui.
function Server.sessionId(): number?
	local stores = script.Parent
	local main = stores and stores.Parent
	local gui = main and main.Parent
	local id = gui and gui:GetAttribute(SESSION_ATTRIBUTE)
	return if type(id) == "number" then id else nil
end

--- Whether a message on NewDex_LogEvent is for this copy of Dex. Messages name the session they're for;
--- one for another session was meant for an older copy, and Roblox kept it until this copy listened.
function Server.isForThisCopy(message: any): boolean
	if type(message) ~= "table" or message.Session == nil then
		return true
	end
	local id = Server.sessionId()
	return id == nil or message.Session == id
end

--- Tells the server the player unloaded this copy of Dex, so it stops sending it server output.
--- Doesn't yield. Only call it when the player unloads Dex, not when a new copy replaces this one.
function Server.close()
	if Server.Local then
		return
	end
	local id = Server.sessionId()
	if id then
		task.spawn(Server.invoke, "Close", id)
	end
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
