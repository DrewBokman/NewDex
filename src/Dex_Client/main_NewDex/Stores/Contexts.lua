-- The client and server views. Each has its own tree, selection, properties and actions.

local State = require(script.Parent.Parent.Core.State)

local POLL_INTERVAL = 0.5
-- While the server view isn't polled, a request this often keeps the server from dropping our session
local KEEP_ALIVE_INTERVAL = 5
-- After this long without the server view, the session is let go so the server can stop watching
local KEEP_ALIVE_LIMIT = 600

local Contexts = {}
Contexts.__index = Contexts

--[[
	options: Client, Server, Access, IsShown() and PropertiesShown(). IsShown says whether a window that shows
	the trees is open; PropertiesShown, which is optional, whether Properties is open, as only it needs the
	server's property values polled.
]]
function Contexts.new(scope, options)
	local self = setmetatable({
		Current = State.value("Client"),
		Client = options.Client,
		Server = options.Server,
		_access = options.Access,
		_isShown = options.IsShown,
		_propertiesShown = options.PropertiesShown,
		_started = false,
		_switch = 0,
		_hiddenSince = nil, -- When the server view stopped being polled
		_lastRequest = -math.huge,
	}, Contexts)

	scope:Add(self.Server.Tree.Restarted:Connect(function()
		self.Server.Selection:Set({})
	end))
	scope:Add(options.Access.Missing:Connect(function(instance)
		self.Server.Selection:Remove(instance)
	end))
	-- Can't cancel a thread that's waiting on the server, so check the scope instead
	task.spawn(function()
		while not scope:IsDestroyed() do
			task.wait(POLL_INTERVAL)
			if scope:IsDestroyed() then
				break
			end
			local ok, problem = pcall(self._tick, self, os.clock())
			if not ok then
				warn(`Dex couldn't update the server's view: {problem}`)
			end
		end
	end)
	return self
end

--- One step of the update loop: polls the server view while it's shown, otherwise keeps its session alive
--- for a while, and tells the client tree whether it's shown. Yields while it waits for the server.
function Contexts:_tick(now: number)
	local shown = self._isShown()
	local current = self.Current:get()
	self.Client.Tree:SetShown(shown and current == "Client")
	if not self._started then
		return
	end
	local tree = self.Server.Tree
	if current == "Server" and shown then
		self._hiddenSince = nil
		self._lastRequest = now
		local ok, problem = pcall(function()
			tree:Poll()
			if not self._propertiesShown or self._propertiesShown() then
				self._access:Poll()
			end
			tree:CheckRows() -- Properties may have brought new names or states
		end)
		if not ok then
			warn(`Dex couldn't update the server's view: {problem}`)
		end
		return
	end
	self._hiddenSince = self._hiddenSince or now
	if now - self._hiddenSince < KEEP_ALIVE_LIMIT and now - self._lastRequest >= KEEP_ALIVE_INTERVAL then
		self._lastRequest = now
		pcall(tree.KeepAlive, tree)
	end
end

function Contexts:Get()
	return (self :: any)[self.Current:get()]
end

--- instance is always a client instance. While a property is picking an instance, the click picks it instead,
--- if it's of the right class, or is rejected with pick.OnRejected, and the selection stays.
function Contexts:Select(instance: Instance)
	task.spawn(function()
		local context = self:Get()
		local item = if context == self.Server then self.Server.Tree:Locate(instance) else instance
		if not item then
			return
		end
		local pick = context.Selection.Pick:get()
		if pick then
			if item:IsA(pick.Class) then
				context.Selection.Pick:set(nil)
				pick.OnPicked(item)
			elseif pick.OnRejected then
				pick.OnRejected(item)
			end
			return
		end
		context.Selection:Set({ item })
		context.Tree:Reveal(item)
	end)
end

--[[
	Selects an instance that was printed in the console and shows it in the Explorer. link is from
	the console: an Instance on the client, or a Token for one on the server. Yields.
	Returns whether it was found.
]]
function Contexts:ShowPrinted(link): boolean
	if link.Instance then
		local instance = link.Instance
		if not instance:IsDescendantOf(game) then
			return false
		end
		self:Switch("Client")
		self.Client.Selection:Set({ instance })
		self.Client.Tree:ClearSearchAndReveal(instance)
		return true
	elseif link.Token then
		self:Switch("Server")
		-- The server view starts first, which would clear the selection
		local waited = 0
		while not self._started and waited < 10 do
			waited += task.wait(0.1)
		end
		local item = self.Server.Tree:LocatePrinted(link.Token)
		if not item then
			return false
		end
		self.Server.Selection:Set({ item })
		self.Server.Tree:ClearSearchAndReveal(item)
		return true
	end
	return false
end

--- Keeps whatever exists in both selected
function Contexts:Switch(name: string)
	if self.Current:get() == name then
		return
	end
	self._switch += 1
	local switch = self._switch
	local selected = self:Get().Selection.Items:get()
	self:Get().Selection.Pick:set(nil)
	self.Current:set(name)

	if name == "Client" then
		local instances = {}
		for _, remote in selected do
			local instance = remote.Instance
			if instance and instance:IsDescendantOf(game) then
				table.insert(instances, instance)
			end
		end
		if #instances > 0 then
			self.Client.Selection:Set(instances)
			self.Client.Tree:Reveal(instances[1])
		end
		return
	end

	local before = self.Server.Selection.Items:get()
	task.spawn(function()
		self.Server.Tree:Start()
		self._started = true
		local previous = self.Server.Selection.Items:get()
		if previous ~= before and #previous > 0 then
			return
		end
		local remotes = {}
		for index = 1, math.min(#selected, 50) do
			local remote = self.Server.Tree:Locate(selected[index])
			if remote then
				table.insert(remotes, remote)
			end
		end
		if switch == self._switch and #remotes > 0 and self.Server.Selection.Items:get() == previous then
			self.Server.Selection:Set(remotes)
			self.Server.Tree:Reveal(remotes[1])
		end
	end)
end

return Contexts
