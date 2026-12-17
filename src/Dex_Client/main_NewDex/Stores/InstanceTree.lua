--!strict
-- Rows for Explorer. Only expanded instances are listened to, games can be huge.

local Batch = require(script.Parent.Parent.Core.Batch)
local Scope = require(script.Parent.Parent.Core.Scope)
local Signal = require(script.Parent.Parent.Core.Signal)
local State = require(script.Parent.Parent.Core.State)

local UPDATE_INTERVAL = 0.1
local SEARCH_DELAY = 0.3 -- After the last key, so typing doesn't start a search per key
local SEARCH_UPDATE_INTERVAL = 1 -- Shortest time between automatic searches
local SEARCH_LIMIT = 1000 -- Matches shown at most
local EXPAND_LIMIT = 5000
local SEARCH_CHUNK = 4000

local InstanceTree = {}
InstanceTree.__index = InstanceTree

-- What the trees read of Data/Reflection's RMD
-- The settings it reads (see Stores.Settings)
export type Settings = { Explorer: { Sorting: boolean, AutoUpdateSearch: boolean } }

export type RMD = { Classes: { [string]: { ExplorerOrder: number, HiddenService: boolean? } } }

--[[
	A row of the Explorer: an instance (a RemoteInstance on the server), or, with Fold, the row the services
	Studio doesn't show are folded under, with how many there are
]]
export type Row = {
	Instance: any,
	Depth: number,
	Expanded: boolean,
	Fold: boolean?,
	Count: number?,
}

-- A child, with what it's sorted by
type Entry = { Instance: Instance, Order: number, Name: string }

-- What addTopLevel reads and writes of a tree
export type Folding = { _rmd: RMD, _hiddenShown: boolean, _foldRow: Row? }

type Data = {
	Rows: State.State<{ Row }>,
	MaxDepth: State.State<number>,
	Query: State.State<string>,
	Searching: State.State<boolean>,
	Notice: State.State<string>,
	Loading: State.State<boolean>,
	Problem: State.State<string?>,
	Revealed: Signal.Signal,
	_scope: Scope.Scope,
	_settings: Settings,
	_rmd: RMD,
	_expanded: { [Instance]: Scope.Scope },
	_children: { [Instance]: { Entry } },
	_changes: { [Instance]: { [Instance]: boolean } },
	_rowOf: { [Instance]: Row },
	_found: { [Instance]: { Entry } }?,
	_foundLimited: boolean,
	_collapsed: { [Instance]: boolean? },
	_search: number,
	_scanning: boolean,
	_shown: boolean,
	_rerunPending: boolean,
	_rerunScheduled: boolean,
	_nextRerun: number,
	_revealing: Instance?,
	_hiddenShown: boolean,
	_foldRow: Row?,
	_update: () -> (),
}
export type InstanceTree = typeof(setmetatable({} :: Data, InstanceTree))

local function isBefore(a: { Order: number, Name: string }, b: { Order: number, Name: string }): boolean
	if a.Order ~= b.Order then
		return a.Order < b.Order
	end
	return a.Name < b.Name
end

local function readName(instance: Instance): string
	return instance.Name
end

--[[
	Returns whether two rows look the same. Rows are { Instance, Depth, Expanded }, or for the row the services
	Studio doesn't show are folded under, { Fold = true, Depth, Expanded, Count }.
]]
function InstanceTree.isSameRow(a: Row, b: Row): boolean
	return a.Instance == b.Instance and a.Depth == b.Depth and a.Expanded == b.Expanded and a.Count == b.Count
end

--[[
	Adds the game's children (entries with Instance) at the top level to rows, with the services Studio's
	Explorer doesn't show folded under a row at the bottom, and the rows of those shown. tree has _rmd,
	_hiddenShown and _foldRow. add(child) adds a child's row and the rows under it.
]]
function InstanceTree.addTopLevel(tree: Folding, rows: { Row }, children: { any }, add: (child: any) -> ())
	local hidden = {}
	local classes = tree._rmd.Classes
	local known = next(classes) ~= nil -- Without the API, nothing can be told apart
	for _, child in children do
		-- Hidden services, and internal objects such as FilteredSelection, which aren't in the API
		local class = classes[child.ClassName]
		if (known and not class) or (class and class.HiddenService) then
			table.insert(hidden, child)
		else
			add(child)
		end
	end
	if #hidden == 0 then
		return
	end
	local open = tree._hiddenShown
	local fold = tree._foldRow
	if not fold or fold.Expanded ~= open or fold.Count ~= #hidden then
		fold = { Fold = true, Depth = 1, Expanded = open, Count = #hidden }
		tree._foldRow = fold
	end
	table.insert(rows, fold :: Row)
	if open then
		for _, child in hidden do
			add(child)
		end
	end
end

--- Creates the tree of the game. RMD provides the order of classes.
function InstanceTree.new(scope: Scope.Scope, settings: Settings, rmd: RMD): InstanceTree
	local self: InstanceTree = setmetatable({
		Rows = State.value({} :: { Row }),
		MaxDepth = State.value(1),
		Query = State.value(""),
		Searching = State.value(false),
		Notice = State.value(""),
		--- Always false: the client's tree has nothing to load. Here so both trees can be shown the same way.
		Loading = State.value(false),
		--- Always nil, see Loading
		Problem = State.value(nil :: string?),
		--- Fired with a row index to scroll to
		Revealed = Signal.new(),
		_scope = scope,
		_settings = settings,
		_rmd = rmd,
		_expanded = {}, -- [instance] = scope of its connections
		_children = {}, -- [expanded instance] = the sort keys of its children, in order
		_changes = {}, -- [expanded instance] = set of children that came or went since
		_rowOf = setmetatable({}, { __mode = "k" }) :: any, -- Last row of each instance
		_found = nil, -- [instance] = its children that are, or lead to, search results
		_foundLimited = false, -- The search stopped at SEARCH_LIMIT matches
		_collapsed = {}, -- [instance] = true while collapsed in the search results
		_search = 0,
		_scanning = false, -- A search is going through the game
		_shown = true, -- Searches are only repeated while the tree is shown
		_rerunPending = false, -- The game changed since the last search
		_rerunScheduled = false,
		_nextRerun = 0, -- os.clock() before which no search is repeated
		_revealing = nil,
		_hiddenShown = false, -- The services Studio doesn't show are unfolded
		_foldRow = nil,
		_update = function() end,
	} :: Data, InstanceTree)

	self._update = Batch(scope, UPDATE_INTERVAL, function()
		self:_rebuild()
	end)
	local searchAgain = Batch(scope, SEARCH_UPDATE_INTERVAL, function()
		if self._found and settings.Explorer.AutoUpdateSearch then
			self:_rerun()
		end
	end)

	scope:Add(self.Query:onChange(function()
		table.clear(self._collapsed)
		self:_searchSoon()
	end))
	scope:Connect(game.DescendantAdded, searchAgain)
	scope:Connect(game.DescendantRemoving, searchAgain)
	self:SetExpanded(game, true)
	return self
end

-- Skips instances we can't access
function InstanceTree._entries(self: InstanceTree, instances: { Instance }): { Entry }
	local entries: { Entry } = {}
	for _, instance in instances do
		local ok, name = pcall(readName, instance)
		if ok then
			local class = self._rmd.Classes[instance.ClassName]
			table.insert(entries, {
				Instance = instance,
				Order = class and class.ExplorerOrder or 9999,
				Name = string.lower(name),
			})
		end
	end
	if self._settings.Explorer.Sorting then
		table.sort(entries, isBefore)
	end
	return entries
end

-- Changed children get merged in, sorting thousands of them again is slow
function InstanceTree._childrenOf(self: InstanceTree, instance: Instance): { Entry }
	local found = self._found
	if found then
		return found[instance] or {}
	end
	local children, changes = self._children[instance], self._changes[instance]
	self._changes[instance] = nil
	if not children then
		children = self:_entries(instance:GetChildren())
	elseif changes then
		local added: { Instance } = {}
		for child in changes do
			if child.Parent == instance then
				table.insert(added, child)
			end
		end
		local merged: { Entry }, position = {}, 1
		local newEntries = self:_entries(added)
		local sorting = self._settings.Explorer.Sorting
		for _, entry in children do
			if not changes[entry.Instance] then
				local new = newEntries[position]
				while sorting and new and isBefore(new, entry) do
					table.insert(merged, new)
					position += 1
					new = newEntries[position]
				end
				table.insert(merged, entry)
			end
		end
		table.move(newEntries, position, #newEntries, #merged + 1, merged)
		children = merged
	end
	self._children[instance] = children
	return children
end

function InstanceTree._rebuild(self: InstanceTree)
	for instance in self._expanded do
		if instance ~= game and not instance:IsDescendantOf(game) then
			self:_forget(instance)
		end
	end

	local rows: { Row }, maxDepth = {}, 1
	local visit: (instance: Instance, depth: number) -> ()
	local function add(child: Instance, depth: number)
		local isOpen = self:IsExpanded(child)
		local row: Row? = self._rowOf[child]
		if not row or row.Depth ~= depth or row.Expanded ~= isOpen then
			local new: Row = { Instance = child, Depth = depth, Expanded = isOpen }
			self._rowOf[child] = new
			row = new
		end
		table.insert(rows, row :: Row)
		if isOpen then
			visit(child, depth + 1)
		end
	end
	function visit(instance: Instance, depth: number)
		maxDepth = math.max(maxDepth, depth)
		for _, entry in self:_childrenOf(instance) do
			add(entry.Instance, depth)
		end
	end
	if self._found then
		visit(game, 1) -- Search results show every service
	else
		local children: { Instance } = {}
		for _, entry in self:_childrenOf(game) do
			table.insert(children, entry.Instance)
		end
		InstanceTree.addTopLevel(self :: any, rows, children, function(child)
			add(child, 1)
		end)
	end

	self.Notice:set(if self._found and self._foundLimited then `Showing the first {SEARCH_LIMIT} matches` else "")
	self.MaxDepth:set(maxDepth)
	self.Rows:set(rows)

	local target = self._revealing
	self._revealing = nil
	if target then
		for index, row in rows do
			if row.Instance == target then
				self.Revealed:Fire(index)
				break
			end
		end
	end
end

function InstanceTree._forget(self: InstanceTree, instance: Instance)
	local connections = self._expanded[instance]
	if connections then
		self._expanded[instance] = nil
		self._children[instance] = nil
		self._changes[instance] = nil
		connections:Destroy()
	end
end

--- Searches for the query after a short pause. An empty query shows the whole tree again at once.
function InstanceTree._searchSoon(self: InstanceTree)
	self._search += 1
	local search = self._search
	if self.Query:get() == "" then
		self:_runSearch()
		return
	end
	self.Searching:set(true)
	task.delay(SEARCH_DELAY, function()
		if search == self._search and not self._scope:IsDestroyed() then
			self:_runSearch()
		end
	end)
end

--- Repeats the search because the game changed. Waits for the running search to end, for the tree to be
--- shown, and for some time after the last search, in proportion to how long that one took.
function InstanceTree._rerun(self: InstanceTree)
	self._rerunPending = true
	if self._scanning or not self._shown or self._rerunScheduled then
		return
	end
	self._rerunScheduled = true
	task.delay(math.max(0, self._nextRerun - os.clock()), function()
		self._rerunScheduled = false
		if
			self._rerunPending
			and self._found
			and not self._scanning
			and self._shown
			and not self._scope:IsDestroyed()
			and self._settings.Explorer.AutoUpdateSearch
		then
			self:_runSearch(true)
		end
	end)
end

--- Tells the tree whether it can be seen. Searches are only repeated while it is.
function InstanceTree.SetShown(self: InstanceTree, shown: boolean)
	if self._shown == shown then
		return
	end
	self._shown = shown
	if shown and self._rerunPending and self._found then
		self:_rerun()
	end
end

-- Spread over several frames. A new search cancels the old one. quiet: a repeat, which doesn't show "Searching".
function InstanceTree._runSearch(self: InstanceTree, quiet: boolean?)
	self._search += 1
	local search, query = self._search, string.lower(self.Query:get())
	if query == "" then
		self._found = nil
		self._foundLimited = false
		self._scanning = false
		self._rerunPending = false
		self.Searching:set(false)
		self._update()
		return
	end

	if not quiet then
		self.Searching:set(true)
	end
	self._scanning = true
	self._rerunPending = false
	local started = os.clock()
	task.spawn(function()
		local unsorted: { [Instance]: { Instance } } = {}
		local included: { [Instance]: boolean } = { [game] = true }
		local matches, limited = 0, false
		for index, instance in game:GetDescendants() do
			if index % SEARCH_CHUNK == 0 then
				task.wait()
				if search ~= self._search or self._scope:IsDestroyed() then
					return
				end
			end
			local ok, name = pcall(readName, instance)
			if ok and string.find(string.lower(name), query, 1, true) then
				if matches == SEARCH_LIMIT then
					limited = true -- One more than can be shown
					break
				end
				matches += 1
				local current: Instance? = instance
				while current and not included[current] do
					included[current] = true
					local parent = current.Parent
					if parent then
						unsorted[parent] = unsorted[parent] or {}
						table.insert(unsorted[parent], current)
					end
					current = parent
				end
			end
		end
		if search ~= self._search or self._scope:IsDestroyed() then
			return
		end

		local found: { [Instance]: { Entry } } = {}
		for parent, children in unsorted do
			found[parent] = self:_entries(children)
		end
		self._found = found
		self._foundLimited = limited
		self._scanning = false
		self._nextRerun = os.clock() + math.max(SEARCH_UPDATE_INTERVAL, (os.clock() - started) * 2)
		self.Searching:set(false)
		self._update()
		if self._rerunPending then
			self:_rerun()
		end
	end)
end

--- Shows or folds away the services Studio's Explorer doesn't show
function InstanceTree.SetHiddenShown(self: InstanceTree, shown: boolean)
	self._hiddenShown = shown
	self._update()
end

function InstanceTree.IsExpanded(self: InstanceTree, instance: Instance): boolean
	local found = self._found
	if found then
		return found[instance] ~= nil and not self._collapsed[instance]
	end
	return self._expanded[instance] ~= nil
end

function InstanceTree.HasChildren(self: InstanceTree, instance: Instance): boolean
	local found = self._found
	if found then
		return found[instance] ~= nil
	end
	return instance:FindFirstChildWhichIsA("Instance") ~= nil
end

function InstanceTree.SetExpanded(self: InstanceTree, instance: Instance, expanded: boolean)
	if self._found then
		self._collapsed[instance] = if expanded then nil else true
		self._update()
		return
	end
	self:_setExpanded(instance, expanded)
	self._update()
end

function InstanceTree._setExpanded(self: InstanceTree, instance: Instance, expanded: boolean)
	if not expanded then
		self:_forget(instance)
	elseif not self._expanded[instance] then
		local connections = self._scope:Child()
		local function changed(child: Instance)
			self:_markChanged(instance, child)
		end
		connections:Connect(instance.ChildAdded, changed)
		connections:Connect(instance.ChildRemoved, changed)
		self._expanded[instance] = connections
	end
end

--- Marks a child of an expanded instance to be put back in its place on the next rebuild.
function InstanceTree._markChanged(self: InstanceTree, parent: Instance, child: Instance)
	local changes = self._changes[parent] or {}
	changes[child] = true
	self._changes[parent] = changes
	self._update()
end

function InstanceTree.SetAllExpanded(self: InstanceTree, instances: { Instance }, expanded: boolean)
	for _, root in instances do
		local descendants = root:GetDescendants()
		table.insert(descendants, root)
		for index, instance in descendants do
			if expanded and index > EXPAND_LIMIT and instance ~= root then
				continue
			elseif self._found then
				self._collapsed[instance] = if expanded then nil else true
			elseif not expanded or instance:FindFirstChildWhichIsA("Instance") then
				self:_setExpanded(instance, expanded)
			end
		end
	end
	self._update()
end

--- Expands the ancestors of an instance and scrolls to it.
function InstanceTree.Reveal(self: InstanceTree, instance: Instance)
	local parent = instance.Parent
	while parent and parent ~= game do
		if self._found then
			self._collapsed[parent] = nil
		else
			self:_setExpanded(parent, true)
		end
		parent = parent.Parent
	end
	self._revealing = instance
	self._update()
end

function InstanceTree.ClearSearchAndReveal(self: InstanceTree, instance: Instance)
	self.Query:set("")
	self:Reveal(instance)
end

function InstanceTree.IsDisabled(self: InstanceTree, instance: Instance): boolean
	return instance:IsA("BaseScript") and not (instance :: BaseScript).Enabled
end

--- Runs callback when the row needs to update. A renamed instance also moves to its new place when sorting.
function InstanceTree.Watch(self: InstanceTree, scope: Scope.Scope, instance: Instance, callback: () -> ())
	scope:Connect(instance:GetPropertyChangedSignal("Name"), function()
		callback()
		local parent = instance.Parent
		if parent and self._children[parent] and self._settings.Explorer.Sorting then
			self:_markChanged(parent, instance)
		end
	end)
	scope:Connect(instance.ChildAdded, callback)
	scope:Connect(instance.ChildRemoved, callback)
	if instance:IsA("BaseScript") then
		scope:Connect(instance:GetPropertyChangedSignal("Enabled"), callback)
	end
end

--- Used when a setting changes
function InstanceTree.Refresh(self: InstanceTree)
	table.clear(self._children)
	self._update()
end

return InstanceTree
