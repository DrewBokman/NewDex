-- Server version of InstanceTree. Children are fetched when expanded, and changes are polled.

local Batch = require(script.Parent.Parent.Core.Batch)
local InstanceTree = require(script.Parent.InstanceTree)
local RemoteInstance = require(script.Parent.RemoteInstance)
local Server = require(script.Parent.Server)
local Signal = require(script.Parent.Parent.Core.Signal)
local State = require(script.Parent.Parent.Core.State)

local UPDATE_INTERVAL = 0.1
local SEARCH_DELAY = 0.3
local SEARCH_POLLS = 10 -- Polls after which a search is repeated
local SEARCH_LIMIT = 500 -- Matches the server sends at most
local EXPAND_LIMIT = 50 -- Instances opened at once at most, as each is a request
local LOAD_PROBLEM = "The server's view couldn't be loaded"

local ServerTree = {}
ServerTree.__index = ServerTree

local function isBefore(a, b): boolean
	if a.Order ~= b.Order then
		return a.Order < b.Order
	end
	return a.Key < b.Key
end

--- Whether a row drawn from what the watcher remembers still looks like the instance
local function looksSame(watcher, instance): boolean
	return watcher.Name == instance.Name
		and watcher.Enabled == instance.Enabled
		and watcher.HasChildren == instance.HasChildren
end

--- Remembers what a row shows of the instance
local function remember(watcher, instance)
	watcher.Name, watcher.Enabled, watcher.HasChildren = instance.Name, instance.Enabled, instance.HasChildren
end

--- Runs the callbacks of a watcher. Errors in one don't stop the rest.
local function notify(watcher)
	for _, callback in table.clone(watcher.Callbacks) do
		local ok, problem = pcall(callback)
		if not ok then
			task.spawn(error, problem, 0)
		end
	end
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
		--- True while the view loads for the first time
		Loading = State.value(false),
		--- Why the view couldn't be loaded, or nil
		Problem = State.value(nil),
		Revealed = Signal.new(),
		--- Fired when all RemoteInstances become invalid
		Restarted = Signal.new(),
		_scope = scope,
		_settings = settings,
		_rmd = rmd,
		_children = {}, -- [instance] = its children, while it is expanded
		_expanded = {},
		_found = nil,
		_foundLimited = false, -- The server stopped at SEARCH_LIMIT matches
		_collapsed = {},
		_search = 0,
		_rowOf = {},
		_truncated = {},
		_unsorted = {}, -- [instance] = true when one of its children was renamed since they were sorted
		_watchers = {}, -- [instance] = { Callbacks = { [key] = callback }, and what its row shows }
		_loading = false,
		_problem = nil,
		_revealing = nil,
		_hiddenShown = false, -- The services Studio doesn't show are unfolded
		_foldRow = nil,
		_revealReady = false, -- The ancestors of _revealing were loaded, so it's shown now or never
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

--- Sorts instances by class order, then by name, when sorting is on.
function ServerTree:_sorted(children)
	if not self._settings.Explorer.Sorting then
		return children
	end
	local entries = {}
	for index, child in children do
		local class = self._rmd.Classes[child.ClassName]
		entries[index] = {
			Instance = child,
			Order = class and class.ExplorerOrder or 9999,
			Key = string.lower(child.Name),
		}
	end
	table.sort(entries, isBefore)
	local sorted = {}
	for index, entry in entries do
		sorted[index] = entry.Instance
	end
	return sorted
end

--- Stores the children the server described. response has Count, and either Children, the whole list, or
--- Added (new and changed children) and Removed (ids) when only the differences are sent. Differences for an
--- instance whose children aren't held, such as one collapsed since, are ignored: it's fetched whole when opened.
function ServerTree:_store(instance, response)
	local children = {}
	if response.Children then
		for index, description in response.Children do
			children[index] = RemoteInstance.from(description)
		end
	else
		local previous = self._children[instance]
		if not previous then
			return
		end
		local removed, kept = {}, {}
		for _, id in response.Removed or {} do
			removed[id] = true
		end
		for _, child in previous do
			if not removed[child.Id] then
				kept[child] = true
				table.insert(children, child)
			end
		end
		for _, description in response.Added or {} do
			local child = RemoteInstance.from(description)
			if not kept[child] then
				kept[child] = true
				table.insert(children, child)
			end
		end
	end
	-- From Count, as a list cut at the server's limit, or built from differences, can differ from what's there
	instance.HasChildren = response.Count > 0
	self._children[instance] = self:_sorted(children)
	self._unsorted[instance] = nil
	self._truncated[instance] = if response.Count > #children then response.Count - #children else nil
end

-- Fetches and watches the children of an instance. Returns whether that succeeded.
function ServerTree:_fetch(instance): boolean
	local ok, response = Server.request("children", instance.Id, true)
	if ok and not self._scope:IsDestroyed() then
		self:_store(instance, response)
		self:CheckRows()
	end
	return ok
end

function ServerTree:_rebuild()
	for instance in self._unsorted do
		local children = self._children[instance]
		if children then
			self._children[instance] = self:_sorted(children)
		end
	end
	table.clear(self._unsorted)

	local rows, maxDepth, hidden = {}, 1, 0
	local rowOf = {}
	local visit
	local function add(child, depth)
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
	local function childrenOf(instance)
		hidden += self._truncated[instance] or 0
		return (if self._found then self._found[instance] else self._children[instance]) or {}
	end
	function visit(instance, depth)
		maxDepth = math.max(maxDepth, depth)
		for _, child in childrenOf(instance) do
			add(child, depth)
		end
	end
	if self._root and self._found then
		visit(self._root, 1) -- Search results show every service
	elseif self._root then
		-- The services Studio's Explorer doesn't show are folded away at the bottom
		InstanceTree.addTopLevel(self, rows, childrenOf(self._root), function(child)
			add(child, 1)
		end)
	end
	self._rowOf = rowOf
	local notice = self._problem
	if not notice and self._found then
		notice = if self._foundLimited then `Showing the first {SEARCH_LIMIT} matches` else nil
	elseif not notice and hidden > 0 then
		notice = `{hidden} more instances aren't shown`
	end
	self.Notice:set(notice or "")
	self.MaxDepth:set(maxDepth)
	self.Rows:set(rows)
	self.Problem:set(self._problem)
	self.Loading:set(self._loading)

	local target = self._revealing
	if target then
		local shown = false
		for index, row in rows do
			if row.Instance == target then
				self._revealing = nil
				self.Revealed:Fire(index)
				shown = true
				break
			end
		end
		if not shown and self._revealReady then
			self._revealing = nil -- Everything it needed was loaded and it isn't there, so it won't be
		end
	end
end

--- Yields. Keeps what was expanded if it can.
function ServerTree:Start()
	if not self._problem then
		self._loading = true
		self.Loading:set(true)
	end
	local ok, id = Server.request("root")
	if not ok then
		self._problem = LOAD_PROBLEM
		self._loading = false
		self._update()
		return
	end
	if self._root and self._root.Id ~= id then
		self:_forget()
	end
	self._root = self._root or RemoteInstance.root(id)
	self._problem = if self:_fetch(self._root) then nil else LOAD_PROBLEM
	self._loading = false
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
	if not self._children[self._root] and self:_fetch(self._root) then
		self._problem = nil -- The first load failed, this one didn't
		self._update()
	end
	for _, change in response.Changes do
		local instance = RemoteInstance.byId(change.Id)
		if instance then
			self:_store(instance, change)
		end
	end
	if #response.Changes > 0 then
		self:CheckRows()
		self._update()
	end

	self._polls = (self._polls or 0) + 1
	-- Not while a new query is being searched: the repeat would replace it, and keep the old results if it failed
	local isDue = self._polls % SEARCH_POLLS == 0 and not self.Searching:get()
	if self._found and self._settings.Explorer.AutoUpdateSearch and isDue then
		self:_runSearch(true)
	end
end

--- Yields. Makes a request so that the server keeps our session while the view isn't polled.
function ServerTree:KeepAlive()
	if self._root then
		Server.request("root")
	end
end

-- Ids are only valid for one session
function ServerTree:_forget()
	RemoteInstance.reset()
	self._search += 1 -- Cancels the running search
	self._root, self._found, self._revealing = nil, nil, nil
	self._foundLimited, self._revealReady = false, false
	self._children, self._expanded, self._truncated, self._rowOf, self._unsorted = {}, {}, {}, {}, {}
	self.Restarted:Fire()
end

function ServerTree:_restart()
	self:_forget()
	self:Start()
end

-- Asks the server to search after a short pause. A new search cancels the old one.
-- quiet: a repeat, which doesn't show "Searching".
function ServerTree:_runSearch(quiet: boolean?)
	self._search += 1
	local search, query = self._search, self.Query:get()
	if query == "" then
		self._found = nil
		self._foundLimited = false
		self.Searching:set(false)
		self._update()
		return
	end
	if not quiet then
		self.Searching:set(true)
	end
	task.delay(SEARCH_DELAY, function()
		if search ~= self._search or self._scope:IsDestroyed() then
			return
		end
		local ok, response = Server.request("search", query)
		if search ~= self._search or not self._root then
			return
		elseif not ok or type(response) ~= "table" then
			if not quiet then -- A failed repeat keeps the results it would have updated
				self._found = {}
				self._foundLimited = false
			end
			self.Searching:set(false)
			self._update()
			return
		end
		-- Either the list of chains, or { Results, Truncated }
		local chains, limited = response, #response >= SEARCH_LIMIT
		if response.Results then
			chains, limited = response.Results, response.Truncated == true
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
		self._foundLimited = limited
		self.Searching:set(false)
		self:CheckRows()
		self._update()
	end)
end

function ServerTree:IsExpanded(instance): boolean
	if self._found then
		return self._found[instance] ~= nil and not self._collapsed[instance]
	end
	return self._expanded[instance] == true
end

--- Shows or folds away the services Studio's Explorer doesn't show
function ServerTree:SetHiddenShown(shown: boolean)
	self._hiddenShown = shown
	self._update()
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

--- Stops at EXPAND_LIMIT. In the search results, only opens or closes what was found, without requests.
function ServerTree:SetAllExpanded(instances, expanded: boolean)
	if self._found then
		local queue = table.clone(instances)
		while #queue > 0 do
			local instance = table.remove(queue)
			self._collapsed[instance] = if expanded then nil else true
			for _, child in self._found[instance] or {} do
				table.insert(queue, child)
			end
		end
		self._update()
		return
	end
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

--- Expands the ancestors of an instance and scrolls to it. Gives up if it still isn't shown once they're loaded.
function ServerTree:Reveal(instance)
	self._revealing = instance
	self._revealReady = false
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
		if self._revealing == instance then
			self._revealReady = true
		end
		self._update()
	end)
end

--- Yields. Returns the RemoteInstance for a client instance, or nil.
function ServerTree:Locate(instance: Instance)
	local ok, chain = Server.request("locate", instance)
	if not ok then
		return nil
	end
	local located = RemoteInstance.fromChain(chain)
	self:CheckRows()
	return located
end

--- Yields. Finds an instance that code run with Dex printed on the server, from its link's number
function ServerTree:LocatePrinted(token: number)
	local ok, chain = Server.request("locatePrinted", token)
	if not ok then
		return nil
	end
	local located = RemoteInstance.fromChain(chain)
	self:CheckRows()
	return located
end

--- Yields. Updates the instance's parent, name and state, and redraws its row if they changed.
function ServerTree:Relocate(instance)
	local ok, chain = Server.request("describe", instance.Id)
	if ok then
		RemoteInstance.fromChain(chain)
		self:CheckRows()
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

--- Runs callback when the row needs to update: when the instance's name, state or children change.
function ServerTree:Watch(scope, instance, callback)
	local watcher = self._watchers[instance]
	if not watcher then
		watcher = { Callbacks = {} }
		remember(watcher, instance)
		self._watchers[instance] = watcher
	end
	local key = {}
	watcher.Callbacks[key] = callback
	scope:Add(function()
		watcher.Callbacks[key] = nil
		if next(watcher.Callbacks) == nil and self._watchers[instance] == watcher then
			self._watchers[instance] = nil
		end
	end)
end

--- Redraws the rows of watched instances that changed since they were drawn, and sorts renamed ones again.
--- Only rows on screen are watched, so this is cheap.
function ServerTree:CheckRows()
	local changed = {}
	for instance, watcher in self._watchers do
		if not looksSame(watcher, instance) then
			if watcher.Name ~= instance.Name and instance.Parent then
				self._unsorted[instance.Parent] = true
			end
			remember(watcher, instance)
			table.insert(changed, watcher)
		end
	end
	for _, watcher in changed do
		notify(watcher)
	end
	if next(self._unsorted) ~= nil then
		self._update()
	end
end

return ServerTree
