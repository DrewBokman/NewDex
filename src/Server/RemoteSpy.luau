--[[
	Records calls made to the game's remotes and sends them to the players watching.

	Roblox only lets the server see what clients send it, so this records RemoteEvent and
	UnreliableRemoteEvent calls from clients by itself. Each watcher's own client records what
	the server sends to them. RemoteFunction invokes, and events the server fires, are recorded
	only when the game reports them with Log or WrapInvoke.

	Remotes are only listened to while someone watches. A RemoteEvent that nothing listens to
	queues its calls until something does, so a remote that is listened to here for the first
	time can hand its queue to the spy instead of a script that connects later.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local FLUSH_INTERVAL = 0.1
local QUEUE_LIMIT = 200 -- Per watcher, between flushes

local RemoteSpy = {}
RemoteSpy.__index = RemoteSpy

--- options: Config (the RemoteSpy config), Format (the Format module), Excluded (instances to
--- never record) and Event (the RemoteEvent that carries calls to watchers).
function RemoteSpy.new(options)
	local config = options.Config or {}
	local ignored = {}
	for _, name in config.IgnoredNames or {} do
		ignored[name] = true
	end
	local self = setmetatable({
		_config = config,
		_format = options.Format,
		_excluded = options.Excluded or {},
		_event = options.Event,
		_ignored = ignored,
		_watchers = {}, -- Player -> { Queue, Dropped, Sent, Window }
		_connections = {}, -- Remote -> RBXScriptConnection
		_listeners = {},
		_nextId = 1,
		_flush = nil,
	}, RemoteSpy)
	return self
end

function RemoteSpy:_formatOptions()
	return {
		MaxDepth = self._config.MaxDepth,
		MaxEntries = self._config.MaxEntries,
		MaxString = 400,
	}
end

function RemoteSpy:_shouldRecord(remote: Instance): boolean
	return not self._excluded[remote] and not self._ignored[remote.Name]
end

--- Records a call. direction is "ToServer" or "ToClient". player is who sent or received it.
--- args is a table.pack result. result, if given, is a table.pack of what an invoke returned.
function RemoteSpy:Log(remote: Instance, direction: string, method: string, player: Player?, args, result)
	if next(self._watchers) == nil or not self:_shouldRecord(remote) then
		return
	end
	local Format, options = self._format, self:_formatOptions()
	local path = Format.path(remote)
	local formatted = Format.arguments(args, args.n or #args, options)
	local call = {
		Id = self._nextId,
		Time = os.time(),
		Direction = direction,
		Method = method,
		Remote = path,
		Name = remote.Name,
		ClassName = remote.ClassName,
		Player = if player then player.Name else nil,
		UserId = if player then player.UserId else nil,
		Arguments = formatted,
		Types = Format.types(args, args.n or #args),
		Returned = if result then Format.arguments(result, result.n or #result, options) else nil,
		Code = Format.call(path, method, formatted),
	}
	self._nextId += 1
	for _, watcher in self._watchers do
		if #watcher.Queue < QUEUE_LIMIT then
			table.insert(watcher.Queue, call)
		else
			watcher.Dropped += 1
		end
	end
end

function RemoteSpy:_listen(remote: Instance)
	if self._connections[remote] or not remote:IsA("BaseRemoteEvent") or not self:_shouldRecord(remote) then
		return
	end
	self._connections[remote] = (remote :: RemoteEvent).OnServerEvent:Connect(function(player, ...)
		self:Log(remote, "ToServer", "FireServer", player, table.pack(...))
	end)
end

function RemoteSpy:_start()
	local function visit(instance)
		pcall(self._listen, self, instance)
	end
	table.insert(self._listeners, game.DescendantAdded:Connect(visit))
	table.insert(
		self._listeners,
		game.DescendantRemoving:Connect(function(instance)
			local connection = self._connections[instance]
			if connection then
				connection:Disconnect()
				self._connections[instance] = nil
			end
		end)
	)
	for _, service in game:GetChildren() do
		local ok, descendants = pcall(service.GetDescendants, service)
		if ok then
			for _, instance in descendants do
				visit(instance)
			end
		end
	end

	local elapsed = 0
	self._flush = RunService.Heartbeat:Connect(function(delta)
		elapsed += delta
		if elapsed >= FLUSH_INTERVAL then
			elapsed = 0
			self:_send()
		end
	end)
end

function RemoteSpy:_stop()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	for _, connection in self._listeners do
		connection:Disconnect()
	end
	if self._flush then
		self._flush:Disconnect()
		self._flush = nil
	end
	table.clear(self._connections)
	table.clear(self._listeners)
end

-- Sends each watcher what was queued for them, up to their limit for this second
function RemoteSpy:_send()
	local perSecond = self._config.MaxCallsPerSecond or 120
	local now = os.clock()
	for player, watcher in self._watchers do
		if now - watcher.Window >= 1 then
			watcher.Window, watcher.Sent = now, 0
		end
		local queue = watcher.Queue
		if #queue == 0 and watcher.Dropped == 0 then
			continue
		end
		local allowed = math.max(0, perSecond - watcher.Sent)
		local calls = table.move(queue, 1, math.min(#queue, allowed), 1, {})
		local dropped = watcher.Dropped + (#queue - #calls)
		watcher.Queue, watcher.Dropped = {}, 0
		watcher.Sent += #calls
		if player.Parent == Players then
			self._event:FireClient(player, { Calls = calls, Dropped = dropped })
		end
	end
end

function RemoteSpy:Watch(player: Player)
	if self._watchers[player] then
		return
	end
	local first = next(self._watchers) == nil
	self._watchers[player] = { Queue = {}, Dropped = 0, Sent = 0, Window = os.clock() }
	if first then
		self:_start()
	end
end

function RemoteSpy:Unwatch(player: Player)
	if not self._watchers[player] then
		return
	end
	self._watchers[player] = nil
	if next(self._watchers) == nil then
		self:_stop()
	end
end

function RemoteSpy:IsWatching(player: Player): boolean
	return self._watchers[player] ~= nil
end

--- Sets remoteFunction.OnServerInvoke to handler, recording each invoke and what it returned.
function RemoteSpy:WrapInvoke(remoteFunction: RemoteFunction, handler: (Player, ...any) -> ...any)
	assert(typeof(remoteFunction) == "Instance" and remoteFunction:IsA("RemoteFunction"), "Expected a RemoteFunction.")
	assert(type(handler) == "function", "Expected a handler function.")
	remoteFunction.OnServerInvoke = function(player, ...)
		local args = table.pack(...)
		local result = table.pack(handler(player, ...))
		self:Log(remoteFunction, "ToServer", "InvokeServer", player, args, result)
		return table.unpack(result, 1, result.n)
	end
end

return RemoteSpy
