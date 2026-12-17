-- Run with `lune run tests/ExplorerStores.spec.luau` from the repository root.
-- Checks the Explorer's stores (selection, the client and server trees, the views) with fake instances.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")

local ROOT = "src/Dex_Client/main_NewDex"

-- Signals and instances, close enough to Roblox's for the stores
local function newSignal()
	local handlers = {}
	local signal = { Handlers = handlers }
	function signal:Connect(handler)
		local key = {}
		handlers[key] = handler
		local connection = {}
		function connection.Disconnect()
			handlers[key] = nil
		end
		connection.Destroy = connection.Disconnect
		return connection
	end
	function signal:Fire(...)
		for _, handler in table.clone(handlers) do
			handler(...)
		end
	end
	function signal:Count(): number
		local count = 0
		for _ in handlers do
			count += 1
		end
		return count
	end
	return signal
end

local Fake = {}
Fake.__index = Fake
local connects = 0 -- AncestryChanged connections made
local function newInstance(name: string, className: string?, parent: any?): any
	local self = setmetatable({
		Name = name,
		ClassName = className or "Folder",
		Parent = nil,
		Children = {},
		ChildAdded = newSignal(),
		ChildRemoved = newSignal(),
		Changed = {},
	}, Fake)
	local ancestry = newSignal()
	self.AncestryChanged = {
		Connect = function(_, handler)
			connects += 1
			return ancestry:Connect(handler)
		end,
		Fire = function(_, ...)
			ancestry:Fire(...)
		end,
		Count = function()
			return ancestry:Count()
		end,
	}
	if parent then
		self:SetParent(parent)
	end
	return self
end
function Fake:GetChildren()
	return table.clone(self.Children)
end
function Fake:GetDescendants()
	local found = {}
	local function visit(instance)
		for _, child in instance.Children do
			table.insert(found, child)
			visit(child)
		end
	end
	visit(self)
	return found
end
function Fake:IsDescendantOf(ancestor): boolean
	local current = self.Parent
	while current do
		if current == ancestor then
			return true
		end
		current = current.Parent
	end
	return false
end
function Fake:IsA(className: string): boolean
	return className == "Instance" or className == self.ClassName or (className == "BasePart" and self.ClassName == "Part")
end
function Fake:FindFirstChildWhichIsA()
	return self.Children[1]
end
function Fake:GetPropertyChangedSignal(name: string)
	self.Changed[name] = self.Changed[name] or newSignal()
	return self.Changed[name]
end
function Fake:SetParent(parent)
	local old = self.Parent
	if old then
		table.remove(old.Children, table.find(old.Children, self))
		old.ChildRemoved:Fire(self)
	end
	self.Parent = parent
	if parent then
		table.insert(parent.Children, self)
		parent.ChildAdded:Fire(self)
	end
	self.AncestryChanged:Fire(self, parent)
end
function Fake:Rename(name: string)
	self.Name = name
	self:GetPropertyChangedSignal("Name"):Fire()
end

local game = newInstance("Game", "DataModel")
game.DescendantAdded = newSignal()
game.DescendantRemoving = newSignal()
local scans = 0 -- Calls to game:GetDescendants
function game:GetDescendants()
	scans += 1
	return Fake.GetDescendants(self)
end

-- task.wait in the stores takes this long, so a search over many instances takes a while
local frameTime = 0
local storeTask = setmetatable({
	wait = function(seconds)
		return task.wait(seconds or frameTime)
	end,
}, { __index = task })

local warnings = {}
local GLOBALS = {
	game = game,
	task = storeTask,
	typeof = function(value)
		return if getmetatable(value) == Fake then "Instance" else typeof(value)
	end,
	warn = function(...)
		table.insert(warnings, table.concat({ ... }, " "))
	end,
	print = print,
	setmetatable = setmetatable,
	getmetatable = getmetatable,
	table = table,
	string = string,
	math = math,
	os = os,
	pcall = pcall,
	error = error,
	type = type,
	tostring = tostring,
	tonumber = tonumber,
	next = next,
	select = select,
	ipairs = ipairs,
	pairs = pairs,
	assert = assert,
	rawget = rawget,
}

-- Loads modules below ROOT like Roblox would: script.Parent and friends lead to the module's neighbours.
-- overrides replace modules, by their path below ROOT.
local function loader(overrides: { [string]: any })
	local cache = {}
	local function scriptAt(parts: { string })
		return setmetatable({ Parts = parts }, {
			__index = function(_, key)
				local next = table.clone(parts)
				if key == "Parent" then
					table.remove(next)
				else
					table.insert(next, key)
				end
				return scriptAt(next)
			end,
		})
	end
	local function load(target)
		local name = table.concat(rawget(target, "Parts"), "/")
		if overrides[name] ~= nil then
			return overrides[name]
		elseif cache[name] == nil then
			local path = if fs.isFile(`{ROOT}/{name}.lua`) then `{ROOT}/{name}.lua` else `{ROOT}/{name}/init.lua`
			local environment = table.clone(GLOBALS)
			environment.script = scriptAt(string.split(name, "/"))
			environment.require = load
			cache[name] = luau.load(fs.readFile(path), { debugName = path, environment = environment :: any })()
		end
		return cache[name]
	end
	return function(name: string)
		return load(scriptAt(string.split(name, "/")))
	end
end

local function waitFor(condition: () -> boolean, timeout: number, message: string)
	local started = os.clock()
	while not condition() do
		assert(os.clock() - started < timeout, message)
		task.wait(0.02)
	end
end

local Scope = loader({})("Core/Scope")
local settings = { Explorer = { Sorting = true, AutoUpdateSearch = true } }
local rmd = { Classes = {} }

---------------------------------------------------------------------------------------------------
-- Selection: removing selected instances takes one change, and connections aren't made again

do
	local require = loader({})
	local Selection = require("Stores/Selection")
	local scope = Scope.new()
	local selection = Selection.new(scope)
	local folder = newInstance("Folder", "Folder", game)
	local parts = {}
	for index = 1, 300 do
		parts[index] = newInstance(`Part{index}`, "Part", folder)
	end
	local changes = 0
	selection.Items:onChange(function()
		changes += 1
	end)

	connects = 0
	selection:Set(parts, parts[5])
	assert(connects == 300, `each selected instance is watched once, {connects} connections`)
	selection:Set({ parts[1], parts[2], parts[3], parts[4], parts[5], parts[6] }, parts[5])
	assert(connects == 300, "instances that stay selected aren't connected again")
	assert(parts[7].AncestryChanged:Count() == 0, "deselected instances aren't watched anymore")
	selection:Set(parts, parts[5])
	assert(connects == 594, "newly selected instances are watched")

	changes = 0
	for index = 10, 300 do
		parts[index]:SetParent(nil)
	end
	parts[9]:SetParent(nil)
	parts[9]:SetParent(folder) -- Back before the end of the frame
	assert(changes == 0, "removals wait for the end of the frame")
	task.wait()
	assert(changes == 1, `instances that left are removed with one change, not {changes}`)
	local items = selection.Items:get()
	assert(#items == 9, `nine stay selected, not {#items}`)
	assert(selection:Has(parts[9]), "an instance that came back stays selected")
	assert(not selection:Has(parts[10]), "an instance that left is removed")
	assert(selection._pivot == parts[5], "the pivot stays when it wasn't removed")
	assert(connects == 594, "nothing is connected again after removals")

	selection:Remove(parts[5])
	assert(selection._pivot == parts[1], "removing the pivot moves it to the first instance")
	scope:Destroy()
	assert(parts[1].AncestryChanged:Count() == 0, "destroying the scope disconnects everything")
	folder:SetParent(nil)
end

---------------------------------------------------------------------------------------------------
-- InstanceTree: searches wait for typing to stop, aren't restarted by changes, and stop at 1000 matches

local function rowNames(tree): string
	local names = {}
	for _, row in tree.Rows:get() do
		table.insert(names, row.Instance.Name)
	end
	return table.concat(names, ",")
end

-- Services Studio's Explorer doesn't show are folded under a row at the bottom, opened by tree:SetHiddenShown
do
	local require = loader({})
	local InstanceTree = require("Stores/InstanceTree")
	local scope = Scope.new()
	local shownService = newInstance("Workspace", "Workspace", game)
	local hiddenService = newInstance("CoreGui", "CoreGui", game)
	local filtered = newInstance("FilteredSelection", "", game) -- Internal: its class isn't in the API
	local foldRmd = {
		Classes = {
			Workspace = { Name = "Workspace", ExplorerOrder = 1 },
			CoreGui = { Name = "CoreGui", ExplorerOrder = 9999, HiddenService = true },
		},
	}
	local tree = InstanceTree.new(scope, settings, foldRmd)
	task.wait(0.15)
	local rows = tree.Rows:get()
	assert(#rows == 2 and rows[1].Instance == shownService, "the shown service, then the fold")
	assert(rows[2].Fold and rows[2].Count == 2 and not rows[2].Expanded, "folded at first, FilteredSelection too")
	tree:SetHiddenShown(true)
	task.wait(0.15)
	rows = tree.Rows:get()
	assert(rows[2].Expanded and rows[3] and rows[3].Instance == hiddenService, "its caret shows them under it")
	assert(InstanceTree.isSameRow(rows[2], rows[2]), "the fold row compares")
	scope:Destroy()
	shownService:SetParent(nil)
	hiddenService:SetParent(nil)
	filtered:SetParent(nil)
end

do
	local require = loader({})
	local InstanceTree = require("Stores/InstanceTree")
	local scope = Scope.new()
	local folder = newInstance("Folder", "Folder", game)
	for index = 1, 1500 do
		newInstance(`Match{index}`, "Part", folder)
	end
	for index = 1, 7000 do
		newInstance(`Other{index}`, "Part", folder)
	end
	local tree = InstanceTree.new(scope, settings, rmd)

	-- Typing a word starts one search, after the last key
	scans = 0
	tree.Query:set("m")
	tree.Query:set("ma")
	tree.Query:set("match")
	assert(tree.Searching:get(), "searching shows at once")
	task.wait(0.2)
	assert(scans == 0, "no search while typing")
	waitFor(function()
		return not tree.Searching:get()
	end, 3, "the search should end")
	assert(scans == 1, `typing a word searches once, not {scans} times`)
	task.wait(0.2)
	assert(#tree.Rows:get() == 1001, `the folder and 1000 matches are shown, not {#tree.Rows:get()}`)
	assert(tree.Notice:get() == "Showing the first 1000 matches", "a notice tells that matches were left out")

	-- Exactly as many matches as can be shown leaves nothing out
	local exact = newInstance("Exact", "Folder", game)
	for index = 1, 999 do
		newInstance(`Exactly{index}`, "Part", exact)
	end
	tree.Query:set("exact")
	waitFor(function()
		return not tree.Searching:get()
	end, 3, "the exact search should end")
	task.wait(0.2)
	assert(#tree.Rows:get() == 1000, `the folder and its 999 children are shown, not {#tree.Rows:get()}`)
	assert(tree.Notice:get() == "", "nothing is said to be left out")
	exact:SetParent(nil)

	-- Changes during a long search don't restart it
	frameTime = 0.15
	scans = 0
	tree.Query:set("other")
	waitFor(function()
		return scans == 1
	end, 2, "the search should start")
	for _ = 1, 5 do
		game.DescendantAdded:Fire()
		task.wait(0.05)
	end
	waitFor(function()
		return not tree.Searching:get()
	end, 5, "the search should end")
	assert(scans == 1, `changes during a search don't restart it, it ran {scans} times`)
	frameTime = 0

	-- While hidden, changes don't search again until the tree is shown
	tree:SetShown(false)
	scans = 0
	game.DescendantAdded:Fire()
	task.wait(2.5)
	assert(scans == 0, "nothing is searched while hidden")
	tree:SetShown(true)
	waitFor(function()
		return scans == 1
	end, 3, "showing the tree searches again for what changed")
	task.wait(0.1)
	assert(not tree.Searching:get(), "a repeated search doesn't show as searching")

	-- Clearing the search shows the tree, and renaming moves an instance to its sorted place
	tree.Query:set("")
	assert(not tree.Searching:get(), "clearing the search ends it at once")
	local small = newInstance("Small", "Folder", game)
	local b = newInstance("b", "Part", small)
	local c = newInstance("c", "Part", small)
	tree:SetExpanded(small, true)
	task.wait(0.25)
	assert(string.find(rowNames(tree), "Small,b,c", 1, true), `rows are sorted, got {rowNames(tree)}`)
	local watching = Scope.new()
	local redraws = 0
	tree:Watch(watching, c, function()
		redraws += 1
	end)
	c:Rename("a")
	assert(redraws == 1, "the row is redrawn")
	task.wait(0.25)
	assert(string.find(rowNames(tree), "Small,a,b", 1, true), `a renamed instance moves, got {rowNames(tree)}`)
	watching:Destroy()
	scope:Destroy()
	folder:SetParent(nil)
	small:SetParent(nil)
end

---------------------------------------------------------------------------------------------------
-- ServerTree: rows are only redrawn for what changed, searches don't make requests to expand,
-- unfinished reveals are dropped, and limits and problems are shown

-- { id, name, class name, has children, parent id, is enabled }
local function describe(id, name, className, hasChildren, parentId, enabled)
	return { id, name, className, hasChildren, parentId, if enabled == nil then true else enabled }
end

local requests = {}
local answers = {}
local FakeServer = {
	request = function(name, ...)
		table.insert(requests, name)
		local answer = answers[name]
		if type(answer) == "function" then
			return answer(...)
		end
		return answer ~= nil, answer
	end,
}

do
	local require = loader({ ["Stores/Server"] = FakeServer })
	local ServerTree = require("Stores/ServerTree")
	local RemoteInstance = require("Stores/RemoteInstance")
	local scope = Scope.new()
	local tree = ServerTree.new(scope, settings, rmd)

	-- A failed start shows why, and trying again keeps showing it rather than flickering
	local failing = ServerTree.new(scope, settings, rmd)
	answers.root = nil
	failing:Start()
	assert(failing.Loading:get(), "loading while waiting for the server")
	task.wait(0.15)
	assert(failing.Problem:get() == "The server's view couldn't be loaded", "the problem is shown")
	assert(not failing.Loading:get(), "not loading after a failure")
	failing:Start()
	assert(not failing.Loading:get(), "trying again keeps the problem shown")

	-- Loads: game > Workspace (1 child), Lighting
	answers.root = 1
	answers.children = function(id)
		if id == 1 then
			return true,
				{
					Children = { describe(3, "Workspace", "Workspace", true, 1), describe(2, "Lighting", "Lighting", false, 1) },
					Count = 2,
				}
		elseif id == 3 then
			return true, { Children = { describe(4, "Script", "Script", false, 3) }, Count = 3 }
		end
		return false, "no"
	end
	tree:Start()
	assert(tree.Loading:get(), "loading until the rows are built")
	task.wait(0.15)
	assert(not tree.Loading:get() and tree.Problem:get() == nil, "loaded")
	assert(rowNames(tree) == "Lighting,Workspace", `rows are sorted by name, got {rowNames(tree)}`)

	local workspace, lighting = RemoteInstance.byId(3), RemoteInstance.byId(2)
	local counts = {}
	local watching = Scope.new()
	for _, instance in { workspace, lighting } do
		counts[instance] = 0
		tree:Watch(watching, instance, function()
			counts[instance] += 1
		end)
	end

	tree:SetExpanded(workspace, true)
	task.wait(0.15)
	assert(rowNames(tree) == "Lighting,Workspace,Script", `the child is shown, got {rowNames(tree)}`)
	assert(tree.Notice:get() == "2 more instances aren't shown", "children that weren't sent are counted")
	assert(counts[workspace] == 0 and counts[lighting] == 0, "rows that look the same aren't redrawn")

	-- Polls that send the same children redraw nothing
	answers.changes = {
		Root = 1,
		Changes = {
			{
				Id = 1,
				Children = { describe(3, "Workspace", "Workspace", true, 1), describe(2, "Lighting", "Lighting", false, 1) },
				Count = 2,
			},
		},
	}
	tree:Poll()
	assert(counts[workspace] == 0 and counts[lighting] == 0, "unchanged children aren't redrawn")

	-- A rename redraws that row only, and sorts it again
	answers.changes.Changes[1].Children[2] = describe(2, "ZLighting", "Lighting", false, 1)
	tree:Poll()
	assert(counts[lighting] == 1 and counts[workspace] == 0, "only the renamed row is redrawn")
	task.wait(0.15)
	assert(rowNames(tree) == "Workspace,Script,ZLighting", `sorted again, got {rowNames(tree)}`)

	-- Changes that come with Properties' updates are found too
	RemoteInstance.fromChain({ describe(3, "Workspace", "Workspace", true, 1, false) })
	tree:CheckRows()
	assert(counts[workspace] == 1, "a change made outside of the tree redraws the row")
	tree:CheckRows()
	assert(counts[workspace] == 1, "and only once")

	-- Only the differences can be sent
	answers.changes = {
		Root = 1,
		Changes = { { Id = 3, Added = { describe(5, "Baseplate", "Part", false, 3) }, Removed = { 4 }, Count = 1 } },
	}
	tree:Poll()
	task.wait(0.15)
	assert(rowNames(tree) == "Workspace,Baseplate,ZLighting", `differences are applied, got {rowNames(tree)}`)
	assert(tree.Notice:get() == "", "nothing is left out anymore")

	-- Differences for an instance that was collapsed since are ignored, it's fetched whole when opened again
	tree:SetExpanded(workspace, false)
	answers.changes = { Root = 1, Changes = { { Id = 3, Added = {}, Removed = { 5 }, Count = 0 } } }
	tree:Poll()
	assert(workspace.HasChildren == true, "a collapsed instance can still be opened")
	assert(tree._children[workspace] == nil, "nothing is kept for it")

	-- Searches: limits are shown, and expanding or collapsing all doesn't make requests
	local chains = {}
	for index = 1, 500 do
		chains[index] = { describe(3, "Workspace", "Workspace", true, 1), describe(100 + index, `Part{index}`, "Part", false, 3) }
	end
	answers.search = chains
	tree.Query:set("part")
	assert(tree.Searching:get(), "searching shows at once")
	waitFor(function()
		return not tree.Searching:get()
	end, 2, "the search should end")
	task.wait(0.15)
	assert(#tree.Rows:get() == 501, `the results are shown, {#tree.Rows:get()} rows`)
	assert(tree.Notice:get() == "Showing the first 500 matches", "a full answer says matches may be missing")

	table.clear(requests)
	tree:SetAllExpanded({ workspace }, false)
	task.wait(0.15)
	assert(#tree.Rows:get() == 1, "Collapse All closes the results")
	tree:SetAllExpanded({ workspace }, true)
	task.wait(0.15)
	assert(#tree.Rows:get() == 501, "Expand All opens them again")
	assert(#requests == 0, `the search results are opened without requests, made {table.concat(requests, ",")}`)

	-- Repeating the search as polls come in doesn't show as searching, and a failed repeat keeps the results
	answers.changes = { Root = 1, Changes = {} }
	answers.search = nil
	table.clear(requests)
	tree._polls = 9
	tree:Poll()
	assert(not tree.Searching:get(), "a repeated search doesn't show as searching")
	task.wait(0.5)
	assert(table.find(requests, "search"), "the search was repeated")
	assert(#tree.Rows:get() == 501, `a failed repeat keeps the results, {#tree.Rows:get()} rows`)

	answers.search = { Results = { chains[1] }, Truncated = true }
	tree.Query:set("part1")
	waitFor(function()
		return not tree.Searching:get()
	end, 2, "the second search should end")
	task.wait(0.15)
	assert(tree.Notice:get() == "Showing the first 500 matches", "the server can say it stopped early")

	-- A reveal that can't be shown is dropped instead of scrolling later
	local revealed = 0
	tree.Revealed:Connect(function()
		revealed += 1
	end)
	local lightingAgain = RemoteInstance.byId(2)
	tree:Reveal(lightingAgain) -- Not in the results
	task.wait(0.15)
	tree.Query:set("")
	task.wait(0.15)
	assert(string.find(rowNames(tree), "ZLighting", 1, true), "it's shown without a search")
	task.wait(0.05)
	assert(revealed == 0, "the old reveal doesn't scroll to it")
	tree:Reveal(lightingAgain)
	task.wait(0.15)
	assert(revealed == 1, "a new reveal does")

	-- Keeping the session alive is a cheap request
	table.clear(requests)
	tree:KeepAlive()
	assert(requests[1] == "root", "keeping the session alive asks for the root")

	watching:Destroy()
	scope:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Contexts: a click in the world picks for a property, and the server session is kept while hidden

do
	-- Contexts requires Properties and ServerAccess only for their types, and they need more of Roblox
	local require = loader({ ["Stores/Server"] = FakeServer, ["Stores/Properties"] = {}, ["Stores/ServerAccess"] = {} })
	local Contexts = require("Stores/Contexts")
	local Selection = require("Stores/Selection")
	local Signal = require("Core/Signal")
	local scope = Scope.new()
	local loopScope = { Add = function() end, IsDestroyed = function()
		return true
	end }

	local shownCalls, keptAlive, polls = {}, 0, 0
	local function fakeTree()
		return {
			Restarted = Signal.new(),
			Reveal = function() end,
			Locate = function(_, instance)
				return instance
			end,
			SetShown = function(_, shown)
				table.insert(shownCalls, shown)
			end,
			KeepAlive = function()
				keptAlive += 1
			end,
			Poll = function()
				polls += 1
			end,
			CheckRows = function() end,
		}
	end
	local shown = true
	local contexts = Contexts.new(loopScope, {
		Client = { Tree = fakeTree(), Selection = Selection.new(scope) },
		Server = { Tree = fakeTree(), Selection = Selection.new(scope) },
		Access = { Missing = Signal.new(), Poll = function() end },
		IsShown = function()
			return shown
		end,
	})

	local folder = newInstance("Folder", "Folder", game)
	local part = newInstance("Part", "Part", folder)
	local selection = contexts.Client.Selection
	selection:Set({ folder })
	local picked = nil
	selection.Pick:set({
		Class = "BasePart",
		OnPicked = function(instance)
			picked = instance
		end,
	})
	contexts:Select(folder)
	task.wait()
	assert(picked == nil and selection.Pick:get() ~= nil, "a click on the wrong class doesn't pick or cancel")
	assert(selection.Items:get()[1] == folder, "and the selection stays")
	contexts:Select(part)
	task.wait()
	assert(picked == part, "a click on the right class picks it")
	assert(selection.Pick:get() == nil, "which ends the pick")
	assert(selection.Items:get()[1] == folder, "the property's instance stays selected")
	contexts:Select(part)
	task.wait()
	assert(selection.Items:get()[1] == part, "without a pick, a click selects")

	-- The client tree knows if it's shown
	contexts:_tick(0)
	assert(shownCalls[#shownCalls] == true, "the client tree is shown")
	shown = false
	contexts:_tick(0)
	assert(shownCalls[#shownCalls] == false, "and hidden")

	-- The server session is kept alive while the server view isn't polled, for a while
	contexts._started = true
	for time = 0, 20 do
		contexts:_tick(time)
	end
	assert(keptAlive == 5, `the session is kept every 5 seconds, {keptAlive} times`)
	assert(polls == 0, "nothing is polled while hidden")
	for time = 600, 700 do
		contexts:_tick(time)
	end
	assert(keptAlive == 5, "after 10 minutes the session is let go")
	shown = true
	contexts.Current:set("Server")
	contexts:_tick(701)
	assert(polls == 1 and keptAlive == 5, "the shown server view is polled instead")
	shown = false
	contexts:_tick(702)
	contexts:_tick(705)
	assert(keptAlive == 5, "the poll counted as a request")
	contexts:_tick(706)
	assert(keptAlive == 6, "and it's kept alive again once hidden")

	scope:Destroy()
	folder:SetParent(nil)
end

assert(#warnings == 0, `unexpected warnings: {table.concat(warnings, "; ")}`)
print("Explorer store checks passed")
