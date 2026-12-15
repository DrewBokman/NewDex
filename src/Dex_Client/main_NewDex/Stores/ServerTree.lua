-- Server version of InstanceTree. Children are fetched when expanded, and changes are polled.

local Batch = require(script.Parent.Parent.Core.Batch)
local RemoteInstance = require(script.Parent.RemoteInstance)
local Server = require(script.Parent.Server)
local Signal = require(script.Parent.Parent.Core.Signal)
local State = require(script.Parent.Parent.Core.State)

local UPDATE_INTERVAL = 0.1
local SEARCH_DELAY = 0.3
local SEARCH_POLLS = 10 -- Polls after which a search is repeated
local EXPAND_LIMIT = 50 -- Instances opened at once at most, as each is a request

local ServerTree = {}
ServerTree.__index = ServerTree

local function isBefore(a, b): boolean
	if a.Order ~= b.Order then
		return a.Order < b.Order
	end
	return a.Key < b.Key
end

--- Creates the tree. Nothing is requested until Start is called.
function ServerTree.new(scope, settings, rmd)
	local self = setmetatable({
		Rows = State.value({}),
		MaxDepth = State.value(1),
		Query = State.value(""),
		Searching = State.value(false),
		--- Text shown below the tree
		Notice = State.value(""),
		Revealed = Signal.new(),
		--- Fired when all RemoteInstances become invalid
		Restarted = Signal.new(),
		_scope = scope,
		_settings = settings,
		_rmd = rmd,
		_children = {}, -- [instance] = its children, while it is expanded
		_expanded = {},
		_found = nil,
		_collapsed = {},
		_search = 0,
		_rowOf = {},
		_truncated = {},
		_renamed = Signal.new(),
	}, ServerTree)

	self._update = Batch(scope, UPDATE_INTERVAL, function()
		self:_rebuild()
	end)
	scope:Add(self.Query:onChange(function()
		table.clear(self._collapsed)
		self:_runSearch()
	end))
	return self
end

function ServerTree:_store(instance, response)
	local entries = {}
	for _, description in response.Children do
		local child = RemoteInstance.from(description)
		local class = self._rmd.Classes[child.ClassName]
		table.insert(entries, {
			Instance = child,
			Order = class and class.ExplorerOrder or 9999,
			Key = string.lower(child.Name),
		})
		self._renamed:Fire(child)
	end
	if self._settings.Explorer.Sorting then
		table.sort(entries, isBefore)
	end
	local children = {}
	for index, entry in entries do
		children[index] = entry.Instance
	end
	instance.HasChildren = #children > 0
	self._children[instance] = children
	self._truncated[instance] = if response.Count > #children then response.Count - #children else nil
	self._renamed:Fire(instance)
end

-- Fetches and watches the children of an instance. Returns whether that succeeded.
function ServerTree:_fetch(instance): boolean
	local ok, response = Server.request("children", instance.Id, true)
	if ok and not self._scope:IsDestroyed() then
		self:_store(instance, response)
	end
	return ok
end

function ServerTree:_rebuild()
	local rows, maxDepth, hidden = {}, 1, 0
	local rowOf = {}
	local function visit(instance, depth)
		maxDepth = math.max(maxDepth, depth)
		local children = if self._found then self._found[instance] else self._children[instance]
		hidden += self._truncated[instance] or 0
		for _, child in children or {} do
			local isOpen = self:IsExpanded(child)
			local row = self._rowOf[child]
			if not row or row.Depth ~= depth or row.Expanded ~= isOpen then
				row = { Instance = child, Depth = depth, Expanded = isOpen }
			end
			rowOf[child] = row
			table.insert(rows, row)
			if isOpen then
				visit(child, depth + 1)
			end
		end
	end
	if self._root then
		visit(self._root, 1)
	end
	self._rowOf = rowOf
	self.Notice:set(if hidden > 0 and not self._found then `{hidden} more instances aren't shown` else self._problem or "")
	self.MaxDepth:set(maxDepth)
	self.Rows:set(rows)

	local target = self._revealing
	if target then
		for index, row in rows do
			if row.Instance == target then
				self._revealing = nil
				self.Revealed:Fire(index)
				break
			end
		end
	end
end

--- Yields. Keeps what was expanded if it can.
function ServerTree:Start()
	local ok, id = Server.request("root")
	if not ok then
		self._problem = "The server's view couldn't be loaded"
		self._update()
		return
	end
	self._problem = nil
	if self._root and self._root.Id ~= id then
		self:_forget()
	end
	self._root = self._root or RemoteInstance.root(id)
	self:_fetch(self._root)
	self._update()
	if self.Query:get() ~= "" and not self._found then
		self:_runSearch()
	end
end

--- Yields. Restarts if the server dropped our session.
function ServerTree:Poll()
	local ok, response = Server.request("changes")
	if not self._root then
		self:Start()
		return
	elseif not ok then
		return
	elseif response.Root ~= self._root.Id then
		self:_restart()
		return
	end
	for _, change in response.Changes do
		local instance = RemoteInstance.byId(change.Id)
		if instance then
			self:_store(instance, change)
		end
	end
	if #response.Changes > 0 then
		self._update()
	end

	self._polls = (self._polls or 0) + 1
	if self._found and self._settings.Explorer.AutoUpdateSearch and self._polls % SEARCH_POLLS == 0 then
		self:_runSearch()
	end
end

-- Ids are only valid for one session
function ServerTree:_forget()
	RemoteInstance.reset()
	self._search += 1 -- Cancels the running search
	self._root, self._found, self._revealing = nil, nil, nil
	self._children, self._expanded, self._truncated, self._rowOf = {}, {}, {}, {}
	self.Restarted:Fire()
end

function ServerTree:_restart()
	self:_forget()
	self:Start()
end

function ServerTree:_runSearch()
	self._search += 1
	local search, query = self._search, self.Query:get()
	if query == "" then
		self._found = nil
		self.Searching:set(false)
		self._update()
		return
	end
	self.Searching:set(true)
	task.delay(SEARCH_DELAY, function()
		if search ~= self._search or self._scope:IsDestroyed() then
			return
		end
		local ok, chains = Server.request("search", query)
		if search ~= self._search or not self._root then
			return
		elseif not ok or not chains then
			self._found = {}
			self.Searching:set(false)
			self._update()
			return
		end
		local found, included = {}, {}
		for _, chain in chains do
			local parent = self._root
			for _, description in chain do
				local instance = RemoteInstance.from(description)
				if not included[instance] then
					included[instance] = true
					found[parent] = found[parent] or {}
					table.insert(found[parent], instance)
				end
				parent = instance
			end
		end
		self._found = found
		self.Searching:set(false)
		self._update()
	end)
end

function ServerTree:IsExpanded(instance): boolean
	if self._found then
		return self._found[instance] ~= nil and not self._collapsed[instance]
	end
	return self._expanded[instance] == true
end

function ServerTree:HasChildren(instance): boolean
	if self._found then
		return self._found[instance] ~= nil
	end
	return instance.HasChildren == true
end

function ServerTree:SetExpanded(instance, expanded: boolean)
	if self._found then
		self._collapsed[instance] = if expanded then nil else true
		self._update()
	elseif not expanded then
		self._expanded[instance] = nil
		self._children[instance] = nil
		self._truncated[instance] = nil
		self._update()
		task.spawn(Server.request, "unwatch", instance.Id)
	else
		self._expanded[instance] = true
		task.spawn(function()
			if not self:_fetch(instance) then
				self._expanded[instance] = nil
			end
			self._update()
		end)
	end
end

--- Stops at EXPAND_LIMIT
function ServerTree:SetAllExpanded(instances, expanded: boolean)
	task.spawn(function()
		local queue, count = table.clone(instances), 0
		while #queue > 0 and count < EXPAND_LIMIT and not self._scope:IsDestroyed() do
			local instance = table.remove(queue, 1)
			local children = self._children[instance]
			if not expanded then
				if self:IsExpanded(instance) then
					self:SetExpanded(instance, false)
				end
			elseif instance.HasChildren then
				count += 1
				self._expanded[instance] = self:_fetch(instance) or nil
				children = self._children[instance]
			end
			for _, child in children or {} do
				table.insert(queue, child)
			end
		end
		self._update()
	end)
end

--- Expands the ancestors of an instance and scrolls to it.
function ServerTree:Reveal(instance)
	self._revealing = instance
	task.spawn(function()
		local parent = instance.Parent
		while parent and parent ~= self._root do
			self._collapsed[parent] = nil
			if not self._found and not self._expanded[parent] then
				self._expanded[parent] = self:_fetch(parent) or nil
			elseif not self._found and not table.find(self._children[parent] or {}, instance) then
				self:_fetch(parent)
			end
			parent = parent.Parent
		end
		self._update()
	end)
end

--- Yields. Returns the RemoteInstance for a client instance, or nil.
function ServerTree:Locate(instance: Instance)
	local ok, chain = Server.request("locate", instance)
	return if ok then RemoteInstance.fromChain(chain) else nil
end

--- Yields. Updates the instance's parent.
function ServerTree:Relocate(instance)
	local ok, chain = Server.request("describe", instance.Id)
	if ok then
		RemoteInstance.fromChain(chain)
	end
end

function ServerTree:ClearSearchAndReveal(instance)
	self.Query:set("")
	self:Reveal(instance)
end

--- Sorts and shows everything again.
function ServerTree:Refresh()
	task.spawn(function()
		for instance in table.clone(self._children) do
			self:_fetch(instance)
		end
		self._update()
	end)
end

function ServerTree:IsDisabled(instance): boolean
	return instance.Enabled == false
end

--- Runs callback when the row needs to update
function ServerTree:Watch(scope, instance, callback)
	scope:Add(self._renamed:Connect(function(changed)
		if changed == instance then
			callback()
		end
	end))
end

return ServerTree
