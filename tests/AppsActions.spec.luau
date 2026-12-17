-- Run with `lune run tests/AppsActions.spec.luau` from the repository root.
-- Checks the Explorer's actions (Actions/Instances) with fake instances and a fake server.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local ROOT = "src/Dex_Client/main_NewDex"
local Vector3, CFrame = roblox.Vector3, roblox.CFrame

---------------------------------------------------------------------------------------------------
-- Fake instances. Indexing one with a child's name gives the child, unless a member has that name.

local Methods = {}
local Fake = {}
Fake.__index = function(self, key)
	if key == "Parent" then
		return rawget(self, "_parent")
	elseif Methods[key] ~= nil then
		return Methods[key]
	end
	for _, child in rawget(self, "Children") do
		if child.Name == key then
			return child
		end
	end
	error(`{key} is not a valid member of {rawget(self, "ClassName")}`, 2)
end
Fake.__newindex = function(self, key, value)
	if key == "Parent" then
		self:SetParent(value)
	else
		rawset(self, key, value)
	end
end

local INHERITS = {
	Part = { "BasePart", "PVInstance" },
	Model = { "PVInstance" },
	Workspace = { "Model", "WorldRoot", "PVInstance" },
	RemoteFunction = {},
	RemoteEvent = { "BaseRemoteEvent" },
}

local function newInstance(name: string, className: string, parent: any?): any
	local self = setmetatable({ Name = name, ClassName = className, Archivable = true, Children = {} }, Fake)
	if parent then
		self:SetParent(parent)
	end
	return self
end
function Methods:SetParent(parent)
	local old = rawget(self, "_parent")
	if old then
		table.remove(old.Children, table.find(old.Children, self))
	end
	rawset(self, "_parent", parent)
	if parent then
		table.insert(parent.Children, self)
	end
end
function Methods:IsA(className: string): boolean
	return className == "Instance" or className == self.ClassName or table.find(INHERITS[self.ClassName] or {}, className) ~= nil
end
function Methods:GetChildren()
	return table.clone(self.Children)
end
function Methods:FindFirstChild(name: string)
	for _, child in self.Children do
		if child.Name == name then
			return child
		end
	end
	return nil
end
function Methods:Destroy()
	self:SetParent(nil)
end
function Methods:GetPivot()
	return rawget(self, "CFrame") or CFrame.new()
end
function Methods:Clone()
	if not self.Archivable then
		return nil
	end
	local copy = newInstance(self.Name, self.ClassName)
	for _, child in self.Children do
		child:Clone():SetParent(copy)
	end
	return copy
end

local game = newInstance("Game", "DataModel")
local workspace = newInstance("Workspace", "Workspace", game)

---------------------------------------------------------------------------------------------------
-- A fake server, which only knows the instances in `known`. Others reach it as nil, like client-only
-- instances do. Each request waits a frame, so requests can overlap.

local known = {}
local function share(...)
	for _, instance in { ... } do
		known[instance] = true
	end
end
local inFlight, mostInFlight, requests = 0, 0, {}
local ranks = {}
local serverClipboard = {}
local replicates = true -- Whether what the server creates reaches this client

local handlers = {}
local function target(value, what)
	assert(known[value], `{what} must be an instance.`)
	return value
end
function handlers.clearclipboard()
	serverClipboard = {}
	return true
end
function handlers.copy(instance)
	local copy = assert(target(instance, "The target"):Clone(), "This instance can't be copied.")
	table.insert(serverClipboard, copy)
	return true
end
function handlers.paste(parent)
	target(parent, "The parent")
	local pasted = {}
	for _, original in serverClipboard do
		local copy = original:Clone()
		copy:SetParent(parent)
		share(copy)
		table.insert(pasted, copy)
	end
	return pasted
end
function handlers.destroy(instance)
	target(instance, "The target")
	if instance:IsA("Player") then
		assert((ranks[instance] or 0) < 2, `You can't remove {instance.Name} (@{instance.Name}), their rank isn't lower than yours.`)
	end
	instance:Destroy()
	return true
end
function handlers.duplicate(instance, parent)
	local copy = assert(target(instance, "The target"):Clone(), "This instance can't be copied.")
	copy:SetParent(parent)
	share(copy)
	return if parent and replicates then copy else nil
end
function handlers.setproperty(instance, property, value)
	target(instance, "The target")
	if value == nil or property == "Locked" then
		return false
	end
	assert(property ~= "Guarded", "Guarded can't be changed.")
	instance[property] = value
	return true
end
-- Like a server from before it checked the parent: a parent which reached it as nil makes an orphan
function handlers.instancenew(className, parent)
	local new = newInstance(className, className, parent)
	share(new)
	return if parent and replicates then new else nil
end
function handlers.ungroup(model)
	target(model, "The model")
	local children = model:GetChildren()
	for _, child in children do
		child:SetParent(model.Parent)
	end
	model:Destroy()
	return children
end

-- Instances the server refuses to touch, like NewDex's own
local protected = {}

local FakeServer = {}
function FakeServer.isPortable()
	return false
end
function FakeServer.invoke(action, ...)
	local arguments = table.pack(...)
	for index = 1, arguments.n do
		if protected[arguments[index]] then
			task.wait()
			return false, "Dex's own instances can't be changed or copied."
		elseif getmetatable(arguments[index]) == Fake and not known[arguments[index]] then
			arguments[index] = nil
		end
	end
	table.insert(requests, string.lower(action))
	inFlight += 1
	mostInFlight = math.max(mostInFlight, inFlight)
	task.wait()
	inFlight -= 1
	return pcall(handlers[string.lower(action)], table.unpack(arguments, 1, arguments.n))
end
function FakeServer.request(name, instance)
	assert(name == "locate", "only locate is faked")
	return pcall(function()
		assert(known[instance], "This instance isn't on the server.")
		return {}
	end)
end

---------------------------------------------------------------------------------------------------
-- Loads modules below ROOT like Roblox would. overrides replace modules, by their path below ROOT.

local warnings = {}
local players = { LocalPlayer = {} :: any }
local GLOBALS = {
	game = setmetatable({
		GetService = function(_, name)
			return if name == "Players" then players else {}
		end,
	}, { __index = game }),
	task = task,
	typeof = function(value)
		return if getmetatable(value) == Fake then "Instance" else typeof(value)
	end,
	warn = function(...)
		table.insert(warnings, table.concat({ ... }, " "))
	end,
	Vector3 = Vector3,
	CFrame = CFrame,
	Instance = {
		new = function(className: string)
			return newInstance(className, className)
		end,
	},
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
	rawset = rawset,
	coroutine = coroutine,
}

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

local require = loader({
	["Stores/Server"] = FakeServer,
	["Stores/RemoteInstance"] = { is = function()
		return false
	end },
})
local Instances = require("Actions/Instances")

-- Runs an action in its own thread, as Dex does, and waits for it to finish
local function run(callback: () -> ())
	local done = false
	task.spawn(function()
		callback()
		done = true
	end)
	local started = os.clock()
	while not done do
		assert(os.clock() - started < 5, "an action never finished")
		task.wait()
	end
end

local function newSelection()
	local items = {}
	local selection = { Items = {} }
	function selection.Items:get()
		return items
	end
	function selection:Set(instances)
		items = instances
	end
	return selection
end
local tree = {
	Reveal = function() end,
	SetExpanded = function() end,
	Relocate = function() end,
}
local settings = { Explorer = { CopyPathUseGetChildren = true, TeleportToOffset = Vector3.zero } }
local api = {
	Classes = {
		Workspace = { Name = "Workspace", Tags = { Service = true }, Properties = {} },
		Folder = { Name = "Folder", Tags = {}, Properties = {} },
		Part = { Name = "Part", Tags = {}, Properties = { { Name = "Size" }, { Name = "Color" } } },
	},
}

-- Creates actions for the client view, and collects what they report
local function newActions(isServer: boolean?)
	local selection = newSelection()
	local actions = Instances.new(selection, tree, settings, api, isServer)
	local problems = {}
	actions.Problem:Connect(function(message)
		table.insert(problems, message)
	end)
	return actions, selection, problems
end

---------------------------------------------------------------------------------------------------
-- Call: arguments keep nils and empty positions, and functions give back what they returned

do
	local parsed = Instances.parseArguments([["a,b", 2, true, nil, , 'x', hello]])
	assert(parsed.n == 7, `seven arguments, not {parsed.n}`)
	assert(parsed[1] == "a,b" and parsed[2] == 2 and parsed[3] == true, "quotes keep commas, numbers and booleans are converted")
	assert(parsed[4] == nil and parsed[5] == nil, "an unquoted nil and an empty argument are nil")
	assert(parsed[6] == "x" and parsed[7] == "hello", "single quotes and bare words are text")
	local gaps = Instances.parseArguments("1,,2")
	assert(gaps.n == 3 and gaps[1] == 1 and gaps[2] == nil and gaps[3] == 2, "an empty position is kept as nil")
	assert(Instances.parseArguments("   ").n == 0, "nothing typed is no arguments")
	assert(Instances.parseArguments('"nil"')[1] == "nil", "a quoted nil is text")

	local actions = newActions()
	local remote = newInstance("GetShop", "RemoteFunction", workspace)
	local received
	rawset(remote, "InvokeServer", function(_, ...)
		received = table.pack(...)
		return 1, nil, "three"
	end)
	local called, results = actions:Call(remote, "5, nil")
	assert(called == true, "a call that works succeeds")
	assert(received.n == 2 and received[1] == 5 and received[2] == nil, "a trailing nil is passed")
	assert(results and results.n == 3 and results[1] == 1 and results[3] == "three", "what it returned is given back")

	local event = newInstance("Ping", "RemoteEvent", workspace)
	local fired = false
	rawset(event, "FireServer", function()
		fired = true
	end)
	local eventCalled, eventResults = actions:Call(event, "")
	assert(fired and eventCalled == true and eventResults.n == 0, "events are fired and return nothing")

	rawset(remote, "InvokeServer", function()
		error("the server broke", 0)
	end)
	local failedCall, failure = actions:Call(remote, "")
	assert(failedCall == false and failure == "the server broke", "errors are given back")
	remote:Destroy()
	event:Destroy()
end

---------------------------------------------------------------------------------------------------
-- GetPath: children named like a member of their parent, or like a keyword, are still found

do
	local actions = newActions()
	local list = newInstance("List", "Folder", workspace)
	local named = newInstance("Name", "TextLabel", list)
	local keyword = newInstance("end", "Folder", list)
	local spaced = newInstance("My Part", "Part", list)
	local method = newInstance("Destroy", "Folder", list)
	local plain = newInstance("Part", "Part", list)
	local first = newInstance("Twin", "Folder", list)
	local second = newInstance("Twin", "Folder", list)
	local base = 'game:GetService("Workspace").List'
	assert(actions:GetPath(plain) == `{base}.Part`, actions:GetPath(plain))
	assert(actions:GetPath(named) == `{base}:FindFirstChild("Name")`, actions:GetPath(named))
	assert(actions:GetPath(method) == `{base}:FindFirstChild("Destroy")`, actions:GetPath(method))
	assert(actions:GetPath(keyword) == `{base}["end"]`, actions:GetPath(keyword))
	assert(actions:GetPath(spaced) == `{base}["My Part"]`, actions:GetPath(spaced))
	assert(actions:GetPath(first) == `{base}.Twin`, actions:GetPath(first))
	assert(actions:GetPath(second) == `{base}:GetChildren()[7]`, actions:GetPath(second))

	-- The server view goes by the reflection data
	local serverActions = newActions(true)
	local function remote(name, className, parent)
		return { Name = name, ClassName = className, Parent = parent, IsA = function()
			return false
		end }
	end
	local remoteGame = remote("game", "DataModel", nil)
	local remotePart = remote("Part", "Part", remote("Folder", "Folder", remote("Workspace", "Workspace", remoteGame)))
	local size = remote("Size", "Folder", remotePart)
	local child = remote("Child", "Folder", remotePart)
	local parentNamed = remote("Parent", "Folder", remotePart)
	local partPath = 'game:GetService("Workspace").Folder.Part'
	assert(serverActions:GetPath(size) == `{partPath}:FindFirstChild("Size")`, serverActions:GetPath(size))
	assert(serverActions:GetPath(parentNamed) == `{partPath}:FindFirstChild("Parent")`, serverActions:GetPath(parentNamed))
	assert(serverActions:GetPath(child) == `{partPath}.Child`, serverActions:GetPath(child))
	list:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Delete: requests overlap, refusals are reported, and only what was deleted is deselected

do
	local actions, selection, problems = newActions()
	local folder = newInstance("Parts", "Folder", workspace)
	local parts = {}
	for index = 1, 40 do
		parts[index] = newInstance(`Part{index}`, "Part", folder)
		share(parts[index])
	end
	local player = newInstance("Builderman", "Player", game)
	share(player)
	ranks[player] = 3
	local selected = table.clone(parts)
	table.insert(selected, player)
	selection:Set(selected)

	mostInFlight, warnings = 0, {}
	run(function()
		actions:Delete(selected)
	end)
	assert(mostInFlight > 1, "deleting many instances doesn't wait for each one in turn")
	assert(#folder.Children == 0, "every part is deleted")
	assert(#selection.Items:get() == 1 and selection.Items:get()[1] == player, "the refused player stays selected")
	assert(player.Parent == game, "the player stays")
	task.wait()
	assert(#problems == 1 and string.find(problems[1], "rank isn't lower", 1, true), "the refusal is reported once")
	assert(#warnings == 1 and string.find(warnings[1], "Dex couldn't delete Builderman", 1, true), "and warned about")

	-- An instance inside another one that's deleted goes with it, without a request of its own
	local outer = newInstance("Outer", "Folder", folder)
	local inner = newInstance("Inner", "Folder", outer)
	share(outer, inner)
	selection:Set({ inner, outer, player })
	requests = {}
	run(function()
		actions:Delete({ inner, outer })
	end)
	assert(#requests == 1 and outer.Parent == nil, "only the outer instance is deleted")
	assert(#selection.Items:get() == 1 and selection.Items:get()[1] == player, "both are deselected")
	assert(#problems == 1, "nothing else is reported")
	player:Destroy()
	folder:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Client-only instances are copied, pasted, duplicated, created and ungrouped on this client

do
	local actions, selection, problems = newActions()
	local shared = newInstance("Shared", "Folder", workspace)
	local sharedPart = newInstance("SharedPart", "Part", shared)
	share(shared, sharedPart)
	local gui = newInstance("Gui", "Folder", game) -- Made by a LocalScript, so only this client has it
	local frame = newInstance("Frame", "Frame", gui)

	run(function()
		actions:Copy({ sharedPart, frame })
	end)
	assert(#serverClipboard == 1, "what the server has is copied there")
	assert(actions:CanPaste(), "both copies can be pasted")
	assert(#problems == 0, "nothing went wrong")

	run(function()
		actions:Paste({ gui })
	end)
	local names = {}
	for _, child in gui.Children do
		names[child.Name] = (names[child.Name] or 0) + 1
	end
	assert(names.Frame == 2, "the client-only copy is pasted here")
	assert(names.SharedPart == nil, "the server's copy can't reach a client-only parent")
	task.wait()
	assert(#problems == 1 and string.find(problems[1], "only exists on this client", 1, true), "which is reported")

	run(function()
		actions:Paste({ shared })
	end)
	assert(shared:FindFirstChild("Frame") and #shared.Children == 3, "both copies are pasted into a shared parent")

	-- Nothing that can be copied leaves the clipboard as it was
	local locked = newInstance("Locked", "Part", gui)
	locked.Archivable = false
	run(function()
		actions:Copy({ locked })
	end)
	assert(#serverClipboard == 1 and actions:CanPaste(), "a failed copy keeps the clipboard")

	run(function()
		actions:Duplicate({ frame })
	end)
	assert(#gui:GetChildren() == 4, "a client-only instance is duplicated here")
	assert(selection.Items:get()[1] ~= frame and selection.Items:get()[1].Name == "Frame", "and the copy is selected")

	-- A server which ignores the missing parent gives back nil, and the parent is then created here
	run(function()
		actions:Insert("Folder", { frame })
	end)
	assert(frame:FindFirstChild("Folder"), "an instance is created here in a client-only parent")

	-- In a shared parent, an instance which didn't arrive isn't made a second time here
	replicates = false
	local before = #problems
	run(function()
		actions:Insert("Folder", { shared })
	end)
	replicates = true
	assert(#shared:GetChildren() == 4, "the server made it")
	task.wait()
	assert(#problems == before + 1 and string.find(problems[#problems], "hasn't reached", 1, true), "it's reported")

	local model = newInstance("Model", "Model", gui)
	newInstance("Inside", "Part", model)
	run(function()
		actions:Ungroup({ model })
	end)
	assert(model.Parent == nil and gui:FindFirstChild("Inside"), "a client-only model is ungrouped here")

	-- Renames are only reported when neither side could do them
	local serverActions, _, serverProblems = newActions(true)
	run(function()
		serverActions:SetProperty(sharedPart, "Locked", true)
	end)
	task.wait()
	assert(serverProblems[1] == "Couldn't change Locked of SharedPart: Locked can't be changed.", serverProblems[1])
	run(function()
		actions:SetProperty(frame, "Name", "Renamed")
	end)
	assert(frame.Name == "Renamed", "a client-only instance is renamed here")

	-- A change the server refuses, but this client made, is only warned about
	warnings, before = {}, #problems
	run(function()
		actions:SetProperty(sharedPart, "Guarded", true)
	end)
	task.wait()
	assert(#problems == before, "a change made here isn't reported as failed")
	assert(
		#warnings == 1 and warnings[1] == "Dex changed Guarded of SharedPart only on this client: Guarded can't be changed.",
		"but other players won't see it, so it's warned about"
	)
	shared:Destroy()
	gui:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Dex's own instances aren't deleted, renamed or moved here when the server refuses them

do
	local actions, selection, problems = newActions()
	local remote = newInstance("NewDex_Event", "RemoteFunction", workspace)
	local folder = newInstance("Folder", "Folder", workspace)
	share(remote, folder)
	protected[remote] = true
	selection:Set({ remote })
	warnings = {}
	run(function()
		actions:Delete({ remote })
	end)
	assert(remote.Parent == workspace, "it isn't deleted on this client")
	assert(selection.Items:get()[1] == remote, "it stays selected")
	run(function()
		actions:SetProperty(remote, "Name", "Other")
	end)
	assert(remote.Name == "NewDex_Event", "it isn't renamed on this client")
	run(function()
		actions:Move({ remote }, folder)
	end)
	assert(remote.Parent == workspace, "it isn't moved on this client")
	task.wait()
	assert(#problems == 3 and string.find(problems[1], "Dex's own instances", 1, true), "each refusal is reported")
	protected[remote] = nil
	remote:Destroy()
	folder:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Teleport To lands on top of the target, however it's rotated

do
	local part = newInstance("Wall", "Part", workspace)
	rawset(part, "CFrame", CFrame.new(0, 10, 0) * CFrame.Angles(0, 0, math.rad(90)))
	rawset(part, "Size", Vector3.new(8, 2, 4))
	local top = Instances.topOf(part)
	assert(math.abs(top.Y - 14) < 1e-4 and math.abs(top.X) < 1e-4, `the top of a part on its side is at 14, not {top}`)

	local actions, _, problems = newActions()
	run(function()
		actions:TeleportTo({ part })
	end)
	task.wait()
	assert(problems[1] == "Couldn't teleport: your character hasn't spawned.", "no character is reported")

	local character = newInstance("Character", "Model", workspace)
	local root = newInstance("HumanoidRootPart", "Part", character)
	rawset(root, "CFrame", CFrame.new(50, 0, 50) * CFrame.Angles(0, math.rad(90), 0))
	players.LocalPlayer.Character = character
	run(function()
		actions:TeleportTo({ workspace, part })
	end)
	local landed = root.CFrame
	assert(math.abs(landed.Position.Y - 17) < 1e-4 and math.abs(landed.Position.X) < 1e-4, `lands above the top, not {landed}`)
	assert(landed.LookVector:Dot(Vector3.new(-1, 0, 0)) > 0.999, "and still faces the same way")

	run(function()
		actions:TeleportTo({ workspace })
	end)
	task.wait()
	assert(problems[2] == "Select a part or model to teleport to.", "Workspace has no top to stand on")
	players.LocalPlayer.Character = nil
	character:Destroy()
	part:Destroy()
end

-- With Server Authority, the server moves the character, and gets the target and the offset
do
	local part = newInstance("Tower", "Part", workspace)
	known[part] = true -- The server has it
	local actions, _, problems = newActions()
	local asked = nil
	handlers.teleport = function(target, offset)
		asked = { target, offset }
		return true
	end
	local isServerAuthority = Instances.isServerAuthority
	Instances.isServerAuthority = function()
		return true
	end
	settings.Explorer.TeleportToOffset = Vector3.new(0, 5, 0)
	run(function()
		actions:TeleportTo({ workspace, part })
	end)
	assert(requests[#requests] == "teleport", "the server is asked")
	assert(asked and asked[1] == part and asked[2] == Vector3.new(0, 5, 0), "with the part and the offset")
	assert(#problems == 0, "nothing went wrong")

	handlers.teleport = function()
		error("Your character hasn't spawned.", 0)
	end
	run(function()
		actions:TeleportTo({ part })
	end)
	assert(problems[1] == "Couldn't teleport: Your character hasn't spawned.", `the server's reason is shown ({problems[1]})`)
	Instances.isServerAuthority = isServerAuthority
	settings.Explorer.TeleportToOffset = Vector3.zero
	handlers.teleport = nil
	part:Destroy()
end

print("Explorer action checks passed")
