--!strict
-- Checks the client's side of the server: the RemoteInstance registry, what ServerAccess polls,
-- how Logs reads server output, and how Stores/Server tells its own messages from older ones.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")
local Helpers = require("./Helpers")

local ROOT = "src/Dex_Client/main_NewDex"

local function newSignal()
	local handlers = {}
	local signal = {}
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
	return signal
end

local MessageType = {
	MessageOutput = "MessageOutput",
	MessageInfo = "MessageInfo",
	MessageWarning = "MessageWarning",
	MessageError = "MessageError",
}
local logEvent = { OnClientEvent = newSignal() }
local services = {
	LogService = {
		MessageOut = newSignal(),
		GetLogHistory = function()
			return {}
		end,
	},
	ReplicatedStorage = {
		WaitForChild = function(_, name)
			assert(name == "NewDex_LogEvent", `unexpected wait for {name}`)
			return logEvent
		end,
	},
}
local GLOBALS = {
	game = {
		GetService = function(_, name)
			return services[name]
		end,
	},
	task = task,
	Enum = { MessageType = MessageType },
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

local function describe(id: number, name: string, className: string, parentId: number): { any }
	return { id, name, className, false, parentId, true, nil }
end

---------------------------------------------------------------------------------------------------
-- RemoteInstance: instances nothing uses anymore can be collected

do
	local RemoteInstance = loader({})("Stores/RemoteInstance")
	local root = RemoteInstance.root(1)
	local kept = RemoteInstance.from(describe(2, "Kept", "Folder", 1))
	for id = 3, 2002 do
		RemoteInstance.from(describe(id, `Gone{id}`, "Part", 1))
	end
	-- Garbage, until the collector has run (the last one made may still be on the stack)
	local allocations = 0
	while RemoteInstance.byId(1000) ~= nil and allocations < 5e6 do
		local _ = { allocations }
		allocations += 1
	end
	assert(RemoteInstance.byId(1000) == nil, "instances nothing holds are collected")
	assert(RemoteInstance.byId(2) == kept and RemoteInstance.byId(1) == root, "held ones stay")
	assert(RemoteInstance.from(describe(2, "Renamed", "Folder", 1)) == kept and kept.Name == "Renamed", "and are updated")
	assert(kept.Parent == root, "with their parent")
	RemoteInstance.reset()
	assert(RemoteInstance.byId(2) == nil, "reset forgets every id")
end

---------------------------------------------------------------------------------------------------
-- ServerAccess: polls only what Properties shows, and stops fetching for an old selection

do
	local inspected = {} -- The ids of each inspect request
	local classOf = {} -- [id] = class name, as the server knows it
	local delay = 0
	local settings = { Properties = { MaxConflictCheck = 2 } }
	local FakeServer = {
		request = function(name, ids)
			assert(name == "inspect", `unexpected request {name}`)
			table.insert(inspected, table.clone(ids))
			if delay > 0 then
				task.wait(delay)
			end
			local results = {}
			for _, id in ids do
				table.insert(results, {
					Id = id,
					Chain = { describe(id, `Item{id}`, classOf[id] or "Part", 0) },
					Values = { Name = `Item{id}` },
					Failed = {},
					Attributes = {},
					Tags = {},
				})
			end
			return true, results
		end,
	}
	local require = loader({ ["Stores/Server"] = FakeServer, ["Stores/Settings"] = settings })
	local RemoteInstance = require("Stores/RemoteInstance")
	local ServerAccess = require("Stores/ServerAccess")
	local api = {
		Classes = {
			Part = { Name = "Part", Properties = { { Name = "Name" } } },
			Model = { Name = "Model", Properties = { { Name = "Name" } } },
			Folder = { Name = "Folder", Properties = { { Name = "Name" } } },
		},
	}
	local access = ServerAccess.new(api)

	local items = {}
	for id, className in { "Part", "Part", "Part", "Model", "Part", "Model", "Folder" } do
		classOf[id] = className
		items[id] = RemoteInstance.from(describe(id, `Item{id}`, className, 0))
	end
	local function idList(index: number): string
		return table.concat(inspected[index] or {}, ",")
	end

	-- Preparing: what's shown first, then the callback, then the rest
	local called = false
	access.prepare(items, function()
		called = true
		assert(#inspected == 1, "the callback comes once what's shown is fetched")
	end)
	waitFor(function()
		return #inspected == 2
	end, 1, "the rest is fetched after the callback")
	assert(called, "the callback ran")
	-- Properties compares the first MaxConflictCheck of each class, so the second Model is shown too
	assert(idList(1) == "1,2,4,6,7", `the compared items of each class are fetched first, got {idList(1)}`)
	assert(idList(2) == "3,5", `then the others, got {idList(2)}`)
	assert(access.read(items[5], "Name"), "everything selected has values")

	-- Polling: only what Properties shows
	table.clear(inspected)
	access:Poll()
	assert(#inspected == 1 and idList(1) == "1,2,4,6,7", `a poll refreshes only what's shown, got {idList(1)}`)
	table.clear(inspected)
	access:Poll(3)
	assert(idList(1) == "1,2,3,4,6,7", `a poll can compare more, got {idList(1)}`)

	-- A new selection stops the old one's fetches
	local many = {}
	for id = 100, 399 do
		many[#many + 1] = RemoteInstance.from(describe(id, `Many{id}`, "Part", 0))
	end
	settings.Properties.MaxConflictCheck = 200
	table.clear(inspected)
	delay = 0.05
	local oldCalled = false
	access.prepare(many, function()
		oldCalled = true
	end)
	task.wait(0.01)
	local newCalled = false
	access.prepare({ items[1] }, function()
		newCalled = true
	end)
	waitFor(function()
		return newCalled
	end, 2, "the new selection is prepared")
	task.wait(0.2)
	assert(not oldCalled, "the old selection's callback doesn't run")
	local oldRequests = 0
	for _, ids in inspected do
		if ids[1] >= 100 then
			oldRequests += 1
		end
	end
	assert(oldRequests == 1, `the old selection stopped after the request in flight, made {oldRequests}`)
	delay = 0
end

---------------------------------------------------------------------------------------------------
-- Logs: batches, single logs, dropped counts and notices

do
	local history = { { message = "from history", messageType = MessageType.MessageOutput, timestamp = 1 } }
	local FakeServer = {
		isPortable = function()
			return false
		end,
		invoke = function(action)
			assert(action == "GetServerLogHistory", `unexpected action {action}`)
			return true, history
		end,
		isForThisCopy = function(message)
			return message.Session == nil or message.Session == 1
		end,
	}
	local require = loader({ ["Stores/Server"] = FakeServer })
	local Logs = require("Stores/Logs")
	local Scope = require("Core/Scope")

	local read = Logs.read({ Logs = { { message = "a", messageType = MessageType.MessageOutput, timestamp = 2 } }, Dropped = 3 })
	assert(#read == 2 and read[1].message == "a", "a batch has its logs")
	assert(read[2].messageType == MessageType.MessageWarning and string.find(read[2].message, "3 messages", 1, true), "and says what was left out")
	assert(#Logs.read({ message = "single", messageType = MessageType.MessageOutput, timestamp = 3 }) == 1, "single logs still work")
	assert(#Logs.read({ Close = true, Session = 1, Reason = "Bye." }) == 0, "closing isn't a log")
	local notice = Logs.read({ Notice = "Open Dex again.", Session = 1 })
	assert(#notice == 1 and notice[1].message == "Open Dex again." and notice[1].messageType == MessageType.MessageInfo, "notices are shown")
	assert(#Logs.read({ Logs = { "broken", { message = 5 } }, Dropped = 1 }) == 1, "broken entries are skipped")
	assert(string.find(Logs.read({ Dropped = 1 })[1].message, "1 message was", 1, true), "one dropped message")
	assert(#Logs.read("nonsense") == 0, "anything else is ignored")

	-- Links to printed instances are split by line, with positions in their line
	local byLine = Logs.splitLinks("a Part\nb Workspace.Other", {
		{ Start = 3, Finish = 6, Token = 1 },
		{ Start = 10, Finish = 24, Token = 2 },
		{ Start = 5, Finish = 9, Token = 3 }, -- Across the line break, so left out
		{ Start = "3", Finish = 4 }, -- Broken
	})
	assert(byLine[1] and #byLine[1] == 1 and byLine[1][1].Start == 3 and byLine[1][1].Finish == 6, "the first line's link")
	assert(byLine[2] and byLine[2][1].Start == 3 and byLine[2][1].Finish == 17 and byLine[2][1].Token == 2, "the second line's, from its start")
	assert(next(Logs.splitLinks("x", "nonsense" :: any)) == nil, "anything else has none")

	local scope = Scope.new()
	local logs = Logs.new(scope)
	waitFor(function()
		return #logs.Server:get() == 1
	end, 1, "the history is loaded")
	logEvent.OnClientEvent:Fire({
		Logs = {
			{ message = "first", messageType = MessageType.MessageOutput, timestamp = 4 },
			{ message = "second\nline", messageType = MessageType.MessageError, timestamp = 4 },
		},
		Dropped = 0,
	})
	logEvent.OnClientEvent:Fire({ Close = true })
	logEvent.OnClientEvent:Fire({ Notice = "For an older copy.", Session = 2 })
	logEvent.OnClientEvent:Fire({ Notice = "For this copy.", Session = 1 })
	waitFor(function()
		return #logs.Server:get() == 5
	end, 1, "batched logs are added, one entry per line")
	local entries = logs.Server:get()
	assert(entries[2].Text == "first" and entries[4].Text == "line" and entries[4].Time == "", "in order")
	assert(entries[5].Text == "For this copy.", "only this copy's notices are shown")
	task.wait(0.15)
	assert(#logs.Server:get() == 5, "nothing else is added")
	scope:Destroy()
end

---------------------------------------------------------------------------------------------------
-- Stores/Server: the session id of this copy

do
	local attributes = { DexSession = 7 }
	local gui = {
		GetAttribute = function(_, name)
			return attributes[name]
		end,
	}
	local invoked = {}
	local remote = {
		InvokeServer = function(_, ...)
			table.insert(invoked, table.pack(...))
			return true
		end,
	}
	local Server = Helpers.load(`{ROOT}/Stores/Server.lua`, {
		game = {
			GetService = function()
				return {
					WaitForChild = function()
						return remote
					end,
				}
			end,
		},
		require = function()
			return {
				is = function()
					return false
				end,
			}
		end,
		script = { Parent = { Parent = { Parent = gui } } },
	})
	assert(Server.sessionId() == 7, "the id comes from the copy")
	assert(Server.isForThisCopy({ Close = true, Session = 7 }), "a message for this copy")
	assert(not Server.isForThisCopy({ Close = true, Session = 6 }), "not one for an older copy")
	assert(Server.isForThisCopy({ Close = true }), "messages without a session are for any copy")
	Server.close()
	waitFor(function()
		return #invoked == 1
	end, 1, "closing tells the server")
	assert(invoked[1][1] == "Close" and invoked[1][2] == 7, "with the session id")

	attributes.DexSession = nil
	assert(Server.sessionId() == nil and Server.isForThisCopy({ Close = true, Session = 6 }), "a copy without an id takes any")
	Server.close()
	task.wait(0.05)
	assert(#invoked == 1, "and can't close a session")
	Server.Local = {}
	attributes.DexSession = 7
	Server.close()
	task.wait(0.05)
	assert(#invoked == 1, "portable Dex has no server to tell")
end

print("ServerStores: ok")
