--!strict
-- Checks the server's sessions: giving and taking Dex away, closing, server output, ranks changing
-- while Dex is open, and protecting NewDex's own instances. Api runs with fake services, the real
-- Actions, Permissions and ServerContext, and a fake Remote Spy.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

---------------------------------------------------------------------------------------------------
-- Fake instances and services

local function newSignal()
	local handlers = {}
	local signal = { Connections = 0 }
	function signal:Connect(handler)
		local key = {}
		handlers[key] = handler
		signal.Connections += 1
		return {
			Disconnect = function()
				handlers[key] = nil
			end,
		}
	end
	function signal:Fire(...)
		for _, handler in table.clone(handlers) do
			handler(...)
		end
	end
	return signal
end

local fields = setmetatable({}, { __mode = "k" }) -- instance -> its fields
local methods = {}
local fired = {} -- { Remote, Player, Message } for each FireClient

local function new(className: string, name: string?, parent: any?): any
	local instance = {}
	fields[instance] = {
		ClassName = className,
		Name = name or className,
		Parent = nil,
		Children = {},
		Attributes = {},
		OnServerEvent = if className == "RemoteEvent" then newSignal() else nil,
	}
	setmetatable(instance, {
		__index = function(_, key)
			local own = fields[instance]
			if methods[key] then
				return methods[key]
			elseif own[key] ~= nil then
				return own[key]
			end
			for _, child in own.Children do
				if fields[child].Name == key then
					return child
				end
			end
			return nil
		end,
		__newindex = function(_, key, value)
			local own = fields[instance]
			if key == "Parent" then
				if own.Parent then
					local siblings = fields[own.Parent].Children
					table.remove(siblings, table.find(siblings, instance))
				end
				own.Parent = value
				if value then
					table.insert(fields[value].Children, instance)
				end
			else
				own[key] = value
			end
		end,
		__tostring = function()
			return fields[instance].Name
		end,
	})
	if parent then
		instance.Parent = parent
	end
	return instance
end

function methods:GetChildren()
	return table.clone(fields[self].Children)
end
function methods:FindFirstChild(name)
	for _, child in fields[self].Children do
		if fields[child].Name == name then
			return child
		end
	end
	return nil
end
methods.WaitForChild = methods.FindFirstChild
function methods:FindFirstChildOfClass(className)
	for _, child in fields[self].Children do
		if fields[child].ClassName == className then
			return child
		end
	end
	return nil
end
function methods:IsA(className)
	return className == "Instance" or fields[self].ClassName == className
end
function methods:IsDescendantOf(ancestor)
	local current = fields[self].Parent
	while current do
		if current == ancestor then
			return true
		end
		current = fields[current].Parent
	end
	return false
end
function methods:Destroy()
	for _, child in self:GetChildren() do
		child:Destroy()
	end
	self.Parent = nil
end
function methods:Clone()
	local copy = new(fields[self].ClassName, fields[self].Name)
	for key, value in fields[self] do
		if key ~= "Parent" and fields[copy][key] == nil then
			fields[copy][key] = value
		end
	end
	fields[copy].Attributes = table.clone(fields[self].Attributes)
	for _, child in fields[self].Children do
		child:Clone().Parent = copy
	end
	return copy
end
function methods:SetAttribute(name, value)
	fields[self].Attributes[name] = value
end
function methods:GetAttribute(name)
	return fields[self].Attributes[name]
end
function methods:FireClient(player, message)
	table.insert(fired, { Remote = fields[self].Name, Player = player, Message = message })
end

local function mockTypeof(value: any): string
	return if fields[value] then "Instance" else typeof(value)
end

local game = new("DataModel", "Game")
local Players = new("Players", "Players", game)
local ReplicatedStorage = new("ReplicatedStorage", "ReplicatedStorage", game)
local ServerScriptService = new("ServerScriptService", "ServerScriptService", game)
local Workspace = new("Workspace", "Workspace", game)
local TextChatService = new("TextChatService", "TextChatService", game)
local LogService = { MessageOut = newSignal() }
local services = {
	Players = Players,
	ReplicatedStorage = ReplicatedStorage,
	ServerScriptService = ServerScriptService,
	Workspace = Workspace,
	TextChatService = TextChatService,
	LogService = LogService,
	RunService = {
		IsStudio = function()
			return false
		end,
	},
	CollectionService = {},
}
function game:GetService(name)
	return services[name]
end
game.CreatorType = "User"
game.CreatorId = 1

-- Delayed work runs when the test says so
local delayed = {}
local fakeTask = {
	delay = function(seconds, callback, ...)
		table.insert(delayed, { Seconds = seconds, Run = callback, Args = table.pack(...) })
	end,
	spawn = function(callback, ...)
		local thread = coroutine.create(callback)
		coroutine.resume(thread, ...)
		return thread
	end,
	wait = function() end,
}
--- Runs the delayed work due within seconds
local function runDelayed(seconds: number)
	for _, item in table.clone(delayed) do
		if item.Seconds <= seconds then
			table.remove(delayed, table.find(delayed, item))
			item.Run(table.unpack(item.Args, 1, item.Args.n))
		end
	end
end

---------------------------------------------------------------------------------------------------
-- NewDex, as it's laid out in the game

local tools = new("Folder", "Tools", ServerScriptService)
local root = new("Script", "NewDex", tools)
local configModule = new("ModuleScript", "Config", root)
local apiModule = new("ModuleScript", "Api", root)
local serverFolder = new("Folder", "Server", root)
local modules = {}
for _, name in { "Actions", "CodeExecution", "Permissions", "RemoteSpy", "ServerContext" } do
	modules[name] = new("ModuleScript", name, serverFolder)
end
local template = new("ScreenGui", "Dex_Client", root)
local main = new("LocalScript", "main_NewDex", template)
main.Enabled = false
local extensionFolder = new("Folder", "Extensions", main)
local spyExtension = new("ModuleScript", "RemoteSpy", extensionFolder)
local formatModule = new("ModuleScript", "Format", spyExtension)
local codeExtension = new("ModuleScript", "CodeExecution", extensionFolder)
local lumenModule = new("ModuleScript", "Lumen", codeExtension)
local coreFolder = new("Folder", "Core", main)
local printedModule = new("ModuleScript", "Printed", coreFolder)

local config = {
	Users = { [10] = 1, [20] = 2, [30] = 3, [40] = 1, [50] = 2, [60] = 1, [70] = 3 },
	Features = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 },
	ChatCommands = {},
	KickUnauthorized = false,
	CodeExecution = {},
	RemoteSpy = {},
}

-- What the fake Remote Spy was asked to do
local spyCalls = {}
local FakeRemoteSpy = {
	new = function(options)
		return {
			Options = options,
			Watch = function(_, player, filters)
				table.insert(spyCalls, { "Watch", player, filters })
			end,
			Unwatch = function(_, player, reason)
				table.insert(spyCalls, { "Unwatch", player, reason })
			end,
		}
	end,
}

local warnings = {}
local function warn(message)
	table.insert(warnings, message)
end

local loaded = {}
local function fakeRequire(module)
	if loaded[module] == nil then
		if module == configModule then
			loaded[module] = config
		elseif module == modules.RemoteSpy then
			loaded[module] = FakeRemoteSpy
		elseif module == modules.CodeExecution then
			loaded[module] = {
				install = function()
					return { Forget = function() end }
				end,
			}
		elseif module == formatModule or module == lumenModule then
			loaded[module] = {}
		elseif module == printedModule then
			loaded[module] = Helpers.load("src/Dex_Client/main_NewDex/Core/Printed.lua", { typeof = mockTypeof })
		elseif module == modules.ServerContext then
			loaded[module] = Helpers.load("src/Server/ServerContext.luau", {
				game = game,
				typeof = mockTypeof,
				task = { spawn = function() end }, -- Not the idle sweep, it runs forever
			})
		elseif module == modules.Actions then
			loaded[module] = Helpers.load("src/Server/Actions.luau", { game = game, typeof = mockTypeof, task = fakeTask })
		elseif module == modules.Permissions then
			loaded[module] = Helpers.load("src/Server/Permissions.luau", { warn = warn })
		else
			error(`unexpected require of {module}`)
		end
	end
	return loaded[module]
end

local Api = luau.load(fs.readFile("src/Api.luau"), {
	debugName = "src/Api.luau",
	environment = {
		game = game,
		script = apiModule,
		require = fakeRequire,
		typeof = mockTypeof,
		task = fakeTask,
		warn = warn,
		Enum = { CreatorType = { Group = "Group" } },
		Instance = {
			new = function(className)
				return new(className)
			end,
		},
	} :: any,
})()

local event = ReplicatedStorage:FindFirstChild("NewDex_Event")
local logEvent = ReplicatedStorage:FindFirstChild("NewDex_LogEvent")
local spyEvent = ReplicatedStorage:FindFirstChild("NewDex_SpyEvent")
assert(event and logEvent and spyEvent, "the remotes are made")

local function newPlayer(userId: number): any
	local player = new("Player", `Player{userId}`, Players)
	player.UserId = userId
	player.DisplayName = player.Name
	player.Kick = function() end
	new("PlayerGui", "PlayerGui", player)
	Api.Permissions:Load(player)
	return player
end

--- Calls NewDex_Event as the player would. Returns success and the result or error.
local function invoke(player, action: string, ...): (boolean, any)
	return pcall(event.OnServerInvoke, player, action, ...)
end

--- What the log remote sent to the player since the given index
local function sentTo(player, since: number): { any }
	local found = {}
	for index = since + 1, #fired do
		if fired[index].Player == player and fired[index].Remote == "NewDex_LogEvent" then
			table.insert(found, fired[index].Message)
		end
	end
	return found
end

local function guiOf(player)
	return player.PlayerGui:FindFirstChild("Dex_Client")
end

local function says(text: any, expected: string): boolean
	return string.find(tostring(text), expected, 1, true) ~= nil
end

---------------------------------------------------------------------------------------------------
-- Clients never fire the events, and what they send isn't kept

assert(logEvent.OnServerEvent.Connections == 1, "the log event has a listener on the server")
assert(spyEvent.OnServerEvent.Connections == 1, "the spy event has a listener on the server")

---------------------------------------------------------------------------------------------------
-- Players who left aren't kept

local gone = newPlayer(30)
gone.Parent = nil
assert(Api.Give(gone) == false, "a player who left isn't given Dex")
Api.SetRank(gone, 3)
assert(Api.Permissions._overrides[gone] == nil, "a player who left gets no rank")
local ok = invoke(gone, "GetServerLogHistory")
assert(ok and #warnings == 1 and says(warnings[1], "without being given it"), "they have no session")

---------------------------------------------------------------------------------------------------
-- Giving Dex: a session id on the copy, and only the extensions the rank allows

local alice = newPlayer(10)
assert(Api.Give(alice), "alice is given Dex")
local aliceGui = guiOf(alice)
local aliceSession = aliceGui:GetAttribute("DexSession")
assert(type(aliceSession) == "number", "her copy has its session id")
assert(aliceGui.main_NewDex.Enabled == true, "her copy runs")
assert(aliceGui.main_NewDex.Extensions:FindFirstChild("RemoteSpy") == nil, "no Remote Spy at rank 1")
assert(aliceGui.main_NewDex.Extensions:FindFirstChild("CodeExecution") == nil, "no code execution at rank 1")

---------------------------------------------------------------------------------------------------
-- NewDex's own instances can't be changed, copied or removed through requests

local part = new("Part", "Part", Workspace)
local function refused(...): string
	local done, problem = invoke(alice, ...)
	assert(not done, `{select(1, ...)} should be refused`)
	return tostring(problem)
end
assert(says(refused("Destroy", event), "Dex's own instances"), "the remotes can't be deleted")
assert(event.Parent == ReplicatedStorage, "and it's still there")
assert(says(refused("SetProperty", logEvent, "Name", "Other"), "Dex's own"), "or renamed")
assert(says(refused("Copy", template), "Dex's own"), "the template can't be copied")
assert(says(refused("Destroy", root), "Dex's own"), "the script can't be deleted")
assert(says(refused("SetPropertyAttribute", template, "Portable", true), "Dex's own"), "or changed")
assert(says(refused("Copy", aliceGui), "Dex's own"), "copies given to players can't be copied")
assert(says(refused("Paste", aliceGui.main_NewDex), "Dex's own"), "or pasted into")
assert(says(refused("SetProperty", part, "Parent", template), "Dex's own"), "or moved into")
assert(says(refused("Destroy", tools), "contains Dex's own"), "what holds NewDex can't be deleted")
assert(says(refused("Copy", tools), "can't be copied"), "or copied, which would copy the template too")
assert(says(refused("Duplicate", tools, Workspace, true), "can't be copied"), "or duplicated")
assert(says(refused("SetProperty", tools, "Parent", Workspace), "contains Dex's own"), "or moved")
assert(says(refused("Destroy", alice.PlayerGui), "contains Dex's own"), "nor what holds a given copy")
local done, result, problem = invoke(alice, "Destroy", part)
assert(done and result == true and part.Parent == nil, `other instances can be deleted ({result})`)
done, result = invoke(alice, "SetProperty", tools, "Name", "Admin tools")
assert(done and result == true, "what holds NewDex can still be renamed")

---------------------------------------------------------------------------------------------------
-- Server output: cut, batched, and limited each second

local start = #fired
for index = 1, 1000 do
	LogService.MessageOut:Fire(`line {index}`, "Output")
end
assert(#sentTo(alice, start) == 0, "nothing is sent at once")
runDelayed(0.5)
local batches = sentTo(alice, start)
assert(#batches == 1, `one batch is sent, got {#batches}`)
assert(#batches[1].Logs == 200 and batches[1].Logs[1].message == "line 1", "up to the limit is sent")
assert(batches[1].Dropped == 800, `the rest is counted, got {batches[1].Dropped}`)

LogService.MessageOut:Fire(string.rep("x", 10000), "Output")
runDelayed(0.5)
local history
done, history = invoke(alice, "GetServerLogHistory")
assert(done and #history == 500, "the history keeps the last 500 messages")
local long = history[#history].message
assert(#long < 4100 and says(long, "(6000 characters cut)"), `long messages are cut, got {#long} characters`)

-- Cutting doesn't leave half a character
LogService.MessageOut:Fire(string.rep("a", 3999) .. string.rep("é", 10), "Output")
done, history = invoke(alice, "GetServerLogHistory")
local cut = history[#history].message
assert(string.sub(cut, 1, 4002) == string.rep("a", 3999) .. "...", `the broken character is left out: {string.sub(cut, 3990)}`)
assert(says(cut, "(10 characters cut)"), `characters are counted, not bytes: {string.sub(cut, 3990)}`)
runDelayed(0.5)

---------------------------------------------------------------------------------------------------
-- Closing Dex: only the current copy can, and nothing is sent to it afterwards

done, result = invoke(alice, "Close", aliceSession + 1000)
assert(done and result == false, "a close from an older copy is ignored")
start = #fired
LogService.MessageOut:Fire("still open", "Output")
runDelayed(0.5)
assert(#sentTo(alice, start) == 1, "output still goes to her")

done, result = invoke(alice, "Close", aliceSession)
assert(done and result == true, "her copy closes")
start = #fired
LogService.MessageOut:Fire("after closing", "Output")
runDelayed(0.5)
assert(#sentTo(alice, start) == 0, "nothing goes to a closed copy")
done = invoke(alice, "GetServerLogHistory")
assert(done, "requests still on their way are answered")
Api.Revoke(alice)
assert(#sentTo(alice, start) == 0, "a closed copy isn't told to close, the next copy would get it")
runDelayed(10)
assert(aliceGui.Parent == nil, "the closed copy is removed")

---------------------------------------------------------------------------------------------------
-- Taking Dex away: the open copy is told once, with the reason

local bob = newPlayer(20)
Api.Give(bob)
local bobSession = guiOf(bob):GetAttribute("DexSession")
assert(bobSession ~= aliceSession, "each copy has its own session")
start = #fired
Api.Revoke(bob, "Testing is over.")
local messages = sentTo(bob, start)
assert(#messages == 1 and messages[1].Close == true, "his copy is told to close")
assert(messages[1].Session == bobSession and messages[1].Reason == "Testing is over.", "with its session and why")
Api.Revoke(bob)
done, problem = invoke(bob, "RemoteSpy", false)
assert(not done and says(problem, "permission"), "a revoked copy's requests are refused")
assert(#sentTo(bob, start) == 1, "but it isn't told to close again")

local carol = newPlayer(40)
start = #fired
Api.Revoke(carol)
assert(#sentTo(carol, start) == 0, "nobody is told to close a Dex they never had")
Api.Revoke(newPlayer(41))

-- Revoking without a reason says so plainly
local erin = newPlayer(60)
Api.Give(erin)
start = #fired
Api.Revoke(erin)
messages = sentTo(erin, start)
assert(#messages == 1 and type(messages[1].Reason) == "string" and messages[1].Reason ~= "", "a default reason is given")

---------------------------------------------------------------------------------------------------
-- Ranks changing while Dex is open

local dave = newPlayer(40)
Api.Give(dave)
start = #fired
Api.SetRank(dave, 3)
messages = sentTo(dave, start)
assert(#messages == 1 and type(messages[1].Notice) == "string", "a higher rank tells them to open Dex again")
assert(messages[1].Close == nil, "without closing it")
Api.SetRank(dave, 3)
assert(#sentTo(dave, start) == 1, "only once")

local frank = newPlayer(70)
Api.Give(frank)
start = #fired
Api.SetRank(frank, 2)
messages = sentTo(frank, start)
assert(#messages == 1 and messages[1].Close == true and says(messages[1].Reason, "rank changed"), "a lower rank closes Dex")
Api.SetRank(frank, nil)
assert(#sentTo(frank, start) == 1, "and isn't told again")

local gina = newPlayer(50)
Api.Give(gina)
start = #fired
Api.SetRank(gina, 0)
messages = sentTo(gina, start)
assert(#messages == 1 and says(messages[1].Reason, "doesn't allow Dex"), "losing Dex says so")

-- A request finds a rank that went down
local hank = newPlayer(50)
Api.Give(hank)
Api.Permissions:SetOverride(hank, 1)
start = #fired
done, problem = invoke(hank, "GetServerLogHistory")
assert(not done and says(problem, "permission"), "the request is refused")
messages = sentTo(hank, start)
assert(#messages == 1 and messages[1].Close == true, "and Dex is closed")
invoke(hank, "GetServerLogHistory")
assert(#sentTo(hank, start) == 1, "only once")

---------------------------------------------------------------------------------------------------
-- The Remote Spy: filters reach it, and losing the rank for it stops it with a reason

local ivy = newPlayer(10)
Api.Give(ivy)
Api.SetRank(ivy, 2)
table.clear(spyCalls)
local filters = { Ignored = { "game.ReplicatedStorage.Hit" }, OnlyMine = true }
done = invoke(ivy, "RemoteSpy", true, filters)
assert(done and spyCalls[1][1] == "Watch" and spyCalls[1][3] == filters, "the filters are passed on")
Api.SetRank(ivy, 1)
local last = spyCalls[#spyCalls]
assert(last[1] == "Unwatch" and last[2] == ivy and last[3] == "Permission", "the spy stops and says why")
done = invoke(ivy, "RemoteSpy", false)
assert(done, "stopping is always allowed")
assert(guiOf(ivy) ~= nil and #sentTo(ivy, 0) >= 1, "Dex stays open")

print("ServerApi: ok")
