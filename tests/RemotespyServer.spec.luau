--!strict
-- Checks how the server's Remote Spy decides which calls to write out, queue and send.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local Format = Helpers.load("src/Dex_Client/main_NewDex/Extensions/RemoteSpy/Format.luau")

local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

local function connection()
	return {
		Connect = function()
			return { Disconnect = function() end }
		end,
	}
end

-- Roblox, as far as the spy uses it
local serverTime = 1000.25
local Players = { Name = "Players" }
local Workspace = {
	GetServerTimeNow = function()
		return serverTime
	end,
}
local RunService = { Heartbeat = connection() }
local game = {
	DescendantAdded = connection(),
	DescendantRemoving = connection(),
	GetChildren = function()
		return {}
	end,
	GetService = function(_, name)
		return if name == "Players" then Players elseif name == "Workspace" then Workspace else RunService
	end,
}
local function mockTypeof(value: any): string
	return if type(value) == "table" and value.MockType then value.MockType else typeof(value)
end
local RemoteSpy = Helpers.load("src/Server/RemoteSpy.luau", { game = game, typeof = mockTypeof })

local function remote(name: string, className: string?)
	local class = className or "RemoteEvent"
	return {
		MockType = "Instance",
		Name = name,
		ClassName = class,
		IsA = function(_, wanted)
			return wanted == class or (wanted == "BaseRemoteEvent" and class ~= "RemoteFunction")
		end,
	}
end
local function player(name: string, userId: number)
	return { Name = name, UserId = userId, Parent = Players }
end

-- Counts how many arguments are written out, to check work is skipped
local written = 0
local countingFormat = table.clone(Format)
countingFormat.path = function(instance)
	return `game.{instance.Name}`
end
countingFormat.arguments = function(args, count, options)
	written += 1
	return Format.arguments(args, count, options)
end

local sent = {}
local canWatch = true
local spy = RemoteSpy.new({
	Config = { MaxCallsPerSecond = 3, IgnoredNames = { "Noisy" } },
	CanWatch = function()
		return canWatch
	end,
	Format = countingFormat,
	Event = {
		FireClient = function(_, target, batch)
			table.insert(sent, { Player = target, Batch = batch })
		end,
	},
})
local hit = remote("Hit")
local alice, bob = player("Alice", 1), player("Bob", 2)
local NO_ARGUMENTS = { n = 0 }

spy:Log(hit, "ToServer", "FireServer", alice, table.pack(1))
assert(written == 0 and next(spy._watchers) == nil, "nothing is written out without watchers")

-- The per-second limit decides what is written out, not only what is sent
spy:Watch(alice)
for index = 1, 5 do
	spy:Log(hit, "ToServer", "FireServer", alice, table.pack(index, "x"))
end
spy:Log(remote("Noisy"), "ToServer", "FireServer", alice, NO_ARGUMENTS)
local watcher = spy._watchers[alice]
assert(#watcher.Queue == 3 and watcher.Dropped == 2, "calls over the limit are counted as dropped")
assert(written == 3, `calls over the limit aren't written out ({written})`)
local first = watcher.Queue[1]
assert(first.Player == "Alice" and first.UserId == 1 and first.Arguments[2] == '"x"', "calls are described")
assert(first.Types[1] == "number" and first.Omitted == 0 and first.Time == serverTime, "types, omitted and server time")
assert(first.Code == nil and compiles(Format.call(first.Remote, first.Method, first.Arguments)), "watchers make the code")

spy:_send()
assert(#sent == 1 and #sent[1].Batch.Calls == 3 and sent[1].Batch.Dropped == 2, "the queue is sent with the dropped count")
spy:Log(hit, "ToServer", "FireServer", alice, NO_ARGUMENTS)
assert(written == 3 and #watcher.Queue == 0, "the limit lasts a second")
spy:_send()
assert(#sent == 2 and #sent[2].Batch.Calls == 0 and sent[2].Batch.Dropped == 1, "dropped calls are still reported")

-- A new second
watcher.Window = -math.huge
spy:Log(hit, "ToServer", "FireServer", alice, table.pack(table.create(40, string.rep("y", 400))))
assert(#watcher.Queue == 1, "a new second has room again")
assert(string.find(watcher.Queue[1].Arguments[1], "too long to show", 1, true), "long arguments are replaced")

-- One call with many arguments stays within the limits
watcher.Queue, watcher.Window = {}, -math.huge
local many = table.create(5000, "a")
spy:Log(hit, "ToServer", "FireServer", alice, table.pack(table.unpack(many)))
local big = watcher.Queue[1]
assert(#big.Arguments == 50 and #big.Types == 50 and big.Omitted == 4950, "at most 50 arguments are written")
local code = Format.call(big.Remote, big.Method, big.Arguments, nil, big.Omitted)
assert(compiles(code) and string.find(code, "4950 more arguments not shown", 1, true), `left out arguments are noted: {code}`)
watcher.Queue, watcher.Window = {}, -math.huge
-- Arguments of about 1500 characters each
spy:Log(hit, "ToServer", "FireServer", alice, table.pack(table.unpack(table.create(10, table.create(4, string.rep("b", 370))))))
local long = watcher.Queue[1]
local total = 0
for _, text in long.Arguments do
	total += #text
end
assert(total <= 8000 and #long.Arguments + long.Omitted == 10 and long.Omitted > 0, "a call's arguments stop at 8000 characters")

-- Large calls are also limited by their characters each second
spy = RemoteSpy.new({ Config = { MaxCallsPerSecond = 1000 }, Format = countingFormat, Event = { FireClient = function() end } })
spy:Watch(alice)
watcher = spy._watchers[alice]
local large = table.pack(table.unpack(table.create(5, table.create(4, string.rep("d", 370)))))
for _ = 1, 40 do
	spy:Log(hit, "ToServer", "FireServer", alice, large)
end
assert(#watcher.Queue > 5 and #watcher.Queue < 20 and watcher.Dropped == 40 - #watcher.Queue, `large calls fill the limit ({#watcher.Queue})`)
watcher.Window = -math.huge
spy:Log(hit, "ToServer", "FireServer", alice, table.pack(1))
assert(watcher.Queue[#watcher.Queue].Arguments[1] == "1", "and it lasts a second")

-- Filters from the watcher's client: ignored remotes, and only their own calls
spy = RemoteSpy.new({
	Config = { MaxCallsPerSecond = 100 },
	Format = countingFormat,
	Event = { FireClient = function() end },
})
spy:Watch(alice, { Ignored = { "game.Hit" }, OnlyMine = true })
watcher = spy._watchers[alice]
written = 0
spy:Log(hit, "ToServer", "FireServer", alice, table.pack(1))
spy:Log(remote("Move"), "ToServer", "FireServer", bob, table.pack(1))
assert(#watcher.Queue == 0 and watcher.Dropped == 0 and written == 0, "filtered calls aren't written out or counted")
spy:Log(remote("Move"), "ToServer", "FireServer", alice, table.pack(1))
assert(#watcher.Queue == 1, "their own calls still come")
spy:Watch(alice)
assert(watcher.Ignored["game.Hit"] and watcher.OnlyMine, "watching again without filters keeps them")
spy:Watch(alice, { Ignored = {}, OnlyMine = false })
spy:Log(remote("Move"), "ToServer", "FireServer", bob, table.pack(1))
assert(#watcher.Queue == 2, "new filters replace the old ones")

local paths = {}
for index = 1, 300 do
	paths[index] = `game.Remote{index}`
end
paths[1] = string.rep("x", 2000)
paths[2] = 42 :: any
spy:Watch(alice, { Ignored = paths, OnlyMine = "yes" })
local count = 0
for _ in watcher.Ignored do
	count += 1
end
assert(count == 198 and not watcher.OnlyMine, `filters from the client are checked ({count})`)
spy:Watch(alice, "nonsense")
assert(next(watcher.Ignored) == nil, "filters that aren't a table mean none")

-- Events sent to a watcher come from their own client
spy:Unwatch(alice)
spy:Watch(alice)
spy:Watch(bob)
written = 0
spy:Log(hit, "ToClient", "FireClient", alice, table.pack(1))
assert(#spy._watchers[alice].Queue == 0 and #spy._watchers[bob].Queue == 1, "events aren't sent to the player who got them")
spy:Log(hit, "ToClient", "FireAllClients", nil, table.pack(1))
assert(#spy._watchers[bob].Queue == 1 and written == 1, "events sent to everyone aren't written out")
spy:Log(remote("Ask", "RemoteFunction"), "ToClient", "InvokeClient", alice, table.pack(1))
assert(#spy._watchers[alice].Queue == 1, "invokes are, since clients can't record them")

-- Losing the rank tells the client
sent = {}
spy = RemoteSpy.new({
	Format = countingFormat,
	CanWatch = function()
		return canWatch
	end,
	Event = {
		FireClient = function(_, target, batch)
			table.insert(sent, { Player = target, Batch = batch })
		end,
	},
})
spy:Watch(alice)
canWatch = false
spy:Log(hit, "ToServer", "FireServer", alice, NO_ARGUMENTS)
spy:_send()
assert(spy._watchers[alice] == nil, "watchers who lose the rank stop getting calls")
assert(#sent == 1 and sent[1].Batch.Stopped == "Permission" and #sent[1].Batch.Calls == 0, "and are told why")
canWatch = true
spy:Watch(alice)
alice.Parent = nil
spy:Log(hit, "ToServer", "FireServer", alice, NO_ARGUMENTS)
spy:_send()
spy:Unwatch(alice, "Permission")
assert(#sent == 1, "players who left aren't sent anything")
alice.Parent = Players

-- WrapInvoke writes the arguments before the handler runs, and records errors
spy:Watch(alice)
local ask = remote("Buy", "RemoteFunction")
spy:WrapInvoke(ask :: any, function(_, order)
	order.Quantity = 0
	if order.Fail then
		error("out of stock", 0)
	end
	return "ok", nil
end)
local invoke = (ask :: any).OnServerInvoke
local results = table.pack(invoke(alice, { Quantity = 5 }))
local queue = spy._watchers[alice].Queue
assert(results.n == 2 and results[1] == "ok", "the handler's results are returned")
assert(queue[1].Arguments[1] == "{ Quantity = 5 }", `arguments are written before the handler runs: {queue[1].Arguments[1]}`)
assert(queue[1].Returned[1] == '"ok"' and queue[1].Returned[2] == "nil" and queue[1].ReturnedOmitted == 0, "returns are recorded")
local ok, problem = pcall(invoke, alice, { Quantity = 1, Fail = true })
assert(not ok and problem == "out of stock", "the error reaches the caller unchanged")
assert(queue[2].Error == "out of stock" and queue[2].Returned == nil, "failing invokes are recorded with their error")

spy:WrapInvoke(ask :: any, function()
	spy:Unwatch(alice)
	return true
end)
spy:Watch(bob)
invoke = (ask :: any).OnServerInvoke
invoke(alice)
assert(spy._watchers[alice] == nil and #spy._watchers[bob].Queue == 1, "watchers who stop while it runs don't get it")

print("Remote Spy server checks passed")
