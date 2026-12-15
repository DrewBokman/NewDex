-- The client and server views. Each has its own tree, selection, properties and actions.

local State = require(script.Parent.Parent.Core.State)

local POLL_INTERVAL = 0.5

local Contexts = {}
Contexts.__index = Contexts

--- options: Client, Server, Access, IsShown()
function Contexts.new(scope, options)
	local self = setmetatable({
		Current = State.value("Client"),
		Client = options.Client,
		Server = options.Server,
		_started = false,
		_switch = 0,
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
			elseif self._started and self.Current:get() == "Server" and options.IsShown() then
				local ok, problem = pcall(function()
					self.Server.Tree:Poll()
					options.Access:Poll()
				end)
				if not ok then
					warn(`Dex couldn't update the server's view: {problem}`)
				end
			end
		end
	end)
	return self
end

function Contexts:Get()
	return (self :: any)[self.Current:get()]
end

--- instance is always a client instance
function Contexts:Select(instance: Instance)
	task.spawn(function()
		local context = self:Get()
		local item = if context == self.Server then self.Server.Tree:Locate(instance) else instance
		if item then
			context.Selection:Set({ item })
			context.Tree:Reveal(item)
		end
	end)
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
