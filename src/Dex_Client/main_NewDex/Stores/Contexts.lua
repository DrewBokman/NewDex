--!strict
-- The client and server views. Each has its own tree, selection, properties and actions.

local InstanceTree = require(script.Parent.InstanceTree)
local Properties = require(script.Parent.Properties)
local Scope = require(script.Parent.Parent.Core.Scope)
local Selection = require(script.Parent.Selection)
local ServerAccess = require(script.Parent.ServerAccess)
local ServerTree = require(script.Parent.ServerTree)
local State = require(script.Parent.Parent.Core.State)

--[[
	A view's stores. Tree is an InstanceTree in the client view and a ServerTree in the server view.
	Actions is the view's Actions.Instances, which stores can't name.
]]
export type Context<Tree> = {
	Tree: Tree,
	Selection: Selection.Selection,
	Properties: Properties.Properties,
	Actions: any,
}
export type ClientContext = Context<InstanceTree.InstanceTree>
export type ServerContext = Context<ServerTree.ServerTree>

-- How the console links a printed instance: the instance on the client, or a token for one on the server
export type Link = { Instance: Instance?, Token: number? }

export type Options = {
	Client: ClientContext,
	Server: ServerContext,
	Access: ServerAccess.ServerAccess, -- The server view's
	IsShown: () -> boolean,
	PropertiesShown: (() -> boolean)?,
}

local POLL_INTERVAL = 0.5
-- While the server view isn't polled, a request this often keeps the server from dropping our session
local KEEP_ALIVE_INTERVAL = 5
-- After this long without the server view, the session is let go so the server can stop watching
local KEEP_ALIVE_LIMIT = 600

local Contexts = {}
Contexts.__index = Contexts

type Data = {
	--- The view that's shown: "Client" or "Server"
	Current: State.State<string>,
	Client: ClientContext,
	Server: ServerContext,
	_access: ServerAccess.ServerAccess,
	_isShown: () -> boolean,
	_propertiesShown: (() -> boolean)?,
	_started: boolean, -- Whether the server view has started
	_switch: number, -- Goes up with every switch, so an older one stops
	_hiddenSince: number?, -- When the server view stopped being polled
	_lastRequest: number,
}
export type Contexts = typeof(setmetatable({} :: Data, Contexts))

--[[
	options: Client, Server, Access, IsShown() and PropertiesShown(). IsShown says whether a window that shows
	the trees is open; PropertiesShown, which is optional, whether Properties is open, as only it needs the
	server's property values polled.
]]
function Contexts.new(scope: Scope.Scope, options: Options): Contexts
	local self: Contexts = setmetatable({
		Current = State.value("Client"),
		Client = options.Client,
		Server = options.Server,
		_access = options.Access,
		_isShown = options.IsShown,
		_propertiesShown = options.PropertiesShown,
		_started = false,
		_switch = 0,
		_hiddenSince = nil,
		_lastRequest = -math.huge,
	} :: Data, Contexts)

	scope:Add(self.Server.Tree.Restarted:Connect(function()
		self.Server.Selection:Set({})
	end))
	scope:Add(options.Access.Missing:Connect(function(instance: any)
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
function Contexts._tick(self: Contexts, now: number)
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
			local propertiesShown = self._propertiesShown
			if not propertiesShown or propertiesShown() then
				self._access:Poll()
			end
			tree:CheckRows() -- Properties may have brought new names or states
		end)
		if not ok then
			warn(`Dex couldn't update the server's view: {problem}`)
		end
		return
	end
	local hiddenSince = self._hiddenSince or now
	self._hiddenSince = hiddenSince
	if now - hiddenSince < KEEP_ALIVE_LIMIT and now - self._lastRequest >= KEEP_ALIVE_INTERVAL then
		self._lastRequest = now
		pcall(tree.KeepAlive, tree)
	end
end

--- The context of the view that's shown
function Contexts.Get(self: Contexts): Context<any>
	return (self :: any)[self.Current:get()]
end

--- instance is always a client instance. While a property is picking an instance, the click picks it instead,
--- if it's of the right class, or is rejected with pick.OnRejected, and the selection stays.
function Contexts.Select(self: Contexts, instance: Instance)
	task.spawn(function()
		local context = self:Get()
		local item: any = if context == self.Server then self.Server.Tree:Locate(instance) else instance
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
function Contexts.ShowPrinted(self: Contexts, link: Link): boolean
	local instance, token = link.Instance, link.Token
	if instance then
		if not instance:IsDescendantOf(game) then
			return false
		end
		self:Switch("Client")
		self.Client.Selection:Set({ instance })
		self.Client.Tree:ClearSearchAndReveal(instance)
		return true
	elseif token then
		self:Switch("Server")
		-- The server view starts first, which would clear the selection
		local waited = 0
		while not self._started and waited < 10 do
			waited += task.wait(0.1)
		end
		local item = self.Server.Tree:LocatePrinted(token)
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
function Contexts.Switch(self: Contexts, name: string)
	if self.Current:get() == name then
		return
	end
	self._switch += 1
	local switch = self._switch
	local selected = self:Get().Selection.Items:get()
	self:Get().Selection.Pick:set(nil)
	self.Current:set(name)

	if name == "Client" then
		local instances: { Instance } = {}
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
		local remotes: { any } = {}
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
