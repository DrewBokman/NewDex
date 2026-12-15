--[[
	The calls the Remote Spy window shows.

	Calls clients send to the server come from the server's spy. Calls the server sends to this
	client are recorded here. Both are only recorded while Recording is on, which is only while
	the window is open.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Dex = script:FindFirstAncestor("main_NewDex")

local Batch = require(Dex.Core.Batch)
local Format = require(script.Parent.Format)
local Server = require(Dex.Stores.Server)
local State = require(Dex.Core.State)

local LIMIT = 1000
local UPDATE_INTERVAL = 0.15
local OWN_REMOTES = { NewDex_Event = true, NewDex_LogEvent = true, NewDex_SpyEvent = true }
local FORMAT_OPTIONS = { MaxDepth = 3, MaxEntries = 40, MaxString = 400 }

local Store = {}
Store.__index = Store

--- Creates the store. Nothing is recorded until SetRecording(true).
function Store.new(scope)
	local self = setmetatable({
		Calls = State.value({}),
		Recording = State.value(false),
		Dropped = State.value(0),
		--- Remote paths whose calls are hidden, as a set
		Ignored = State.value({}),
		_scope = scope,
		_entries = {},
		_listeners = scope:Child(),
		_nextId = -1, -- Negative, so they never match the server's ids
	}, Store)
	self._update = Batch(scope, UPDATE_INTERVAL, function()
		if #self._entries > LIMIT then
			self._entries = table.move(self._entries, #self._entries - LIMIT + 1, #self._entries, 1, {})
		end
		self.Calls:set(table.clone(self._entries))
	end)

	if Server.isPortable() then
		-- Only this client's side can be recorded, starting and stopping needs no server
		Server.Local.remotespy = function()
			return true
		end
	end
	task.spawn(function()
		if Server.isPortable() then
			return
		end
		local event = ReplicatedStorage:WaitForChild("NewDex_SpyEvent")
		if scope:IsDestroyed() then
			return
		end
		scope:Connect((event :: RemoteEvent).OnClientEvent, function(batch)
			if type(batch) ~= "table" or not self.Recording:get() then
				return
			end
			for _, call in batch.Calls or {} do
				if type(call) == "table" and type(call.Remote) == "string" and type(call.Arguments) == "table" then
					call.Code = Format.call(call.Remote, call.Method, call.Arguments)
					self:_add(call)
				end
			end
			if type(batch.Dropped) == "number" and batch.Dropped > 0 then
				self.Dropped:set(self.Dropped:get() + batch.Dropped)
			end
		end)
	end)
	scope:Add(function()
		if self.Recording:get() then
			task.spawn(Server.invoke, "RemoteSpy", false) -- Don't hold up unloading
		end
	end)
	return self
end

function Store:_add(call)
	if self.Ignored:get()[call.Remote] then
		return
	end
	table.insert(self._entries, call)
	self._update()
end

-- Records what the server sends to this client
function Store:_listen(remote: Instance)
	if OWN_REMOTES[remote.Name] or not remote:IsA("BaseRemoteEvent") then
		return
	end
	self._listeners:Connect((remote :: RemoteEvent).OnClientEvent, function(...)
		local args = table.pack(...)
		local path = Format.path(remote)
		local formatted = Format.arguments(args, args.n, FORMAT_OPTIONS)
		self._nextId -= 1
		self:_add({
			Id = self._nextId,
			Time = os.time(),
			Direction = "ToClient",
			Method = "FireClient",
			Remote = path,
			Name = remote.Name,
			ClassName = remote.ClassName,
			Arguments = formatted,
			Types = Format.types(args, args.n),
			-- Firing it again has to happen on the server
			Code = Format.call(path, "FireAllClients", formatted),
		})
	end)
end

--- Yields. Starts or stops recording on both sides.
function Store:SetRecording(recording: boolean)
	if self.Recording:get() == recording then
		return
	end
	self.Recording:set(recording)
	self._listeners:Clear()
	if recording then
		self._listeners:Connect(game.DescendantAdded, function(instance)
			pcall(self._listen, self, instance)
		end)
		for _, service in game:GetChildren() do
			local ok, descendants = pcall(service.GetDescendants, service)
			for _, instance in if ok then descendants else {} do
				pcall(self._listen, self, instance)
			end
		end
	end
	local ok, problem = Server.invoke("RemoteSpy", recording)
	if not ok then
		warn(`Remote Spy couldn't {if recording then "start" else "stop"} on the server: {problem}`)
	end
end

function Store:Ignore(path: string)
	local ignored = table.clone(self.Ignored:get())
	ignored[path] = true
	self.Ignored:set(ignored)
	local kept = {}
	for _, call in self._entries do
		if call.Remote ~= path then
			table.insert(kept, call)
		end
	end
	self._entries = kept
	self._update()
end

function Store:ClearIgnored()
	self.Ignored:set({})
end

function Store:Clear()
	self._entries = {}
	self.Dropped:set(0)
	self._update()
end

return Store
