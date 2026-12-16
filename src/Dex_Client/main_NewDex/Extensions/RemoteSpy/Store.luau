--[[
	The calls the Remote Spy window shows.

	Calls clients send to the server come from the server's spy. Calls the server sends to this
	client are recorded here. Both are only recorded while Recording is on, which is only while
	the window is open. Calls are kept in the order they happened (see Calls).

	The server is told which remotes are ignored and whether only this player's calls are wanted,
	so it doesn't spend its limit on calls that would be hidden here.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Dex = script:FindFirstAncestor("main_NewDex")

local Batch = require(Dex.Core.Batch)
local Calls = require(script.Parent.Calls)
local Format = require(script.Parent.Format)
local Server = require(Dex.Stores.Server)
local State = require(Dex.Core.State)

local LIMIT = 1000
local UPDATE_INTERVAL = 0.15
local OWN_REMOTES = { NewDex_Event = true, NewDex_LogEvent = true, NewDex_SpyEvent = true }
-- Format's defaults also limit how long a call gets, the same way as on the server
local FORMAT_OPTIONS = { MaxDepth = 3, MaxEntries = 40, MaxString = 400 }
-- Why the server stopped sending calls, by the reason it gives
local STOPPED = { Permission = "You don't have permission to use the remote spy anymore." }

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
		--- Whether calls other players sent or got are hidden
		OnlyMine = State.value(false),
		--- Why calls to the server aren't being recorded, or nil
		Problem = State.value(nil),
		_scope = scope,
		_entries = {},
		_listeners = scope:Child(),
		_connected = {}, -- Remote -> the scope of its listener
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
			if batch.Stopped ~= nil then
				self.Problem:set(STOPPED[batch.Stopped] or "The server stopped sending them.")
			end
			local localUserId = Players.LocalPlayer.UserId
			for _, call in batch.Calls or {} do
				if
					type(call) == "table"
					and type(call.Remote) == "string"
					and type(call.Arguments) == "table"
					and not Calls.isOwnDelivery(call, localUserId)
				then
					if type(call.Time) ~= "number" then
						call.Time = Workspace:GetServerTimeNow()
					end
					self:_add(call)
				end
			end
			if type(batch.Dropped) == "number" and batch.Dropped > 0 then
				self.Dropped:set(self.Dropped:get() + batch.Dropped)
			end
		end)
	end)
	-- The server is told when the filters change, so it stops spending its limit on hidden calls
	local function sendFilters()
		if not self.Recording:get() or Server.isPortable() then
			return
		end
		task.spawn(function()
			local ok, problem = Server.invoke("RemoteSpy", true, self:_filters())
			if self.Recording:get() then
				self.Problem:set(if ok then nil else tostring(problem))
			end
		end)
	end
	scope:Add(self.Ignored:onChange(sendFilters))
	scope:Add(self.OnlyMine:onChange(sendFilters))
	scope:Add(function()
		if self.Recording:get() then
			task.spawn(Server.invoke, "RemoteSpy", false) -- Don't hold up unloading
		end
	end)
	return self
end

--- Keeps a call, in time order, unless its remote is ignored
function Store:_add(call)
	if self.Ignored:get()[call.Remote] then
		return
	end
	Calls.insert(self._entries, call)
	self._update()
end

--- The filters the server is told about: { Ignored = { remote path }, OnlyMine }
function Store:_filters()
	local ignored = {}
	for path in self.Ignored:get() do
		table.insert(ignored, path)
	end
	return { Ignored = ignored, OnlyMine = self.OnlyMine:get() }
end

-- Records what the server sends to this client. Each remote is listened to once, however
-- often it moves around the game.
function Store:_listen(remote: Instance)
	if self._connected[remote] or OWN_REMOTES[remote.Name] or not remote:IsA("BaseRemoteEvent") then
		return
	end
	local remoteScope = self._listeners:Child()
	self._connected[remote] = remoteScope
	remoteScope:Connect((remote :: RemoteEvent).OnClientEvent, function(...)
		local time = Workspace:GetServerTimeNow()
		local path = Format.path(remote)
		if self.Ignored:get()[path] then
			return
		end
		local args = table.pack(...)
		local formatted = Format.arguments(args, args.n, FORMAT_OPTIONS)
		local localPlayer = Players.LocalPlayer
		self._nextId -= 1
		self:_add({
			Id = self._nextId,
			Time = time,
			Direction = "ToClient",
			Method = "FireClient",
			Remote = path,
			Name = remote.Name,
			ClassName = remote.ClassName,
			Player = localPlayer.Name,
			UserId = localPlayer.UserId,
			Arguments = formatted,
			Types = Format.types(args, #formatted),
			Omitted = args.n - #formatted,
		})
	end)
end

-- Stops listening to a remote that left the game. Moving within the game can remove and add it
-- again, so this waits to see where it ends up.
function Store:_forget(instance: Instance)
	local remoteScope = self._connected[instance]
	if not remoteScope then
		return
	end
	task.defer(function()
		if self._connected[instance] == remoteScope and not instance:IsDescendantOf(game) then
			self._connected[instance] = nil
			remoteScope:Destroy()
		end
	end)
end

--- Yields. Starts or stops recording on both sides. If the server refuses, Problem says why.
function Store:SetRecording(recording: boolean)
	if self.Recording:get() == recording then
		return
	end
	self.Recording:set(recording)
	self._listeners:Clear()
	self._connected = {}
	if recording then
		self._listeners:Connect(game.DescendantAdded, function(instance)
			pcall(self._listen, self, instance)
		end)
		self._listeners:Connect(game.DescendantRemoving, function(instance)
			self:_forget(instance)
		end)
		for _, service in game:GetChildren() do
			local ok, descendants = pcall(service.GetDescendants, service)
			for _, instance in if ok then descendants else {} do
				pcall(self._listen, self, instance)
			end
		end
	else
		self.Problem:set(nil)
	end
	local ok, problem
	if recording then
		ok, problem = Server.invoke("RemoteSpy", true, self:_filters())
	else
		ok, problem = Server.invoke("RemoteSpy", false)
	end
	if self.Recording:get() ~= recording then
		return -- It changed again while the server answered
	elseif recording then
		self.Problem:set(if ok then nil else tostring(problem))
	elseif not ok then
		warn(`Remote Spy couldn't stop on the server: {problem}`)
	end
end

--- Hides a remote's calls, and stops the server sending them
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

--- Removes every call at once
function Store:Clear()
	self._entries = {}
	self.Dropped:set(0)
	self.Calls:set({})
end

return Store
