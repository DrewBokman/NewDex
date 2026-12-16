--!strict
-- Checks what the Remote Spy window shows for calls, how it filters and orders them, and where
-- its controls go at every width.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local ROOT = "src/Dex_Client/main_NewDex/Extensions/RemoteSpy"
local Format = Helpers.load(`{ROOT}/Format.luau`)
local Calls = Helpers.load(`{ROOT}/Calls.luau`, {
	script = { Parent = { Format = Format } },
	require = function(module)
		return module
	end,
})
local Layout = Helpers.load(`{ROOT}/Layout.luau`)

local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

local ME, OTHER = 1, 2
local HIT = 'game:GetService("ReplicatedStorage").Remotes.Hit'
local function call(fields: { [string]: any }): any
	local result: { [string]: any } = {
		Time = 100,
		Direction = "ToServer",
		Method = "FireServer",
		Remote = HIT,
		Name = "Hit",
		ClassName = "RemoteEvent",
		Arguments = { "1", '"x"' },
		Types = { "number", "string" },
	}
	for key, value in fields do
		result[key] = value
	end
	return result
end

-- Times keep milliseconds
assert(string.match(Calls.time(3723.0456), "^%d%d:%d%d:%d%d%.045$"), Calls.time(3723.0456))

-- Calls are kept in the order they happened, even when the server's arrive late
local list = {}
for _, time in { 1, 3, 2, 3, 0.5 } do
	Calls.insert(list, call({ Time = time, Name = tostring(time) }))
end
local order = {}
for _, entry in list do
	table.insert(order, entry.Name)
end
assert(table.concat(order, " ") == "0.5 1 2 3 3", table.concat(order, " "))

-- Filters
local mine = call({ Player = "Me", UserId = ME })
local theirs = call({ Player = "Other", UserId = OTHER })
local toOther = call({ Direction = "ToClient", Method = "FireClient", Player = "Other", UserId = OTHER })
local toMe = call({ Direction = "ToClient", Method = "FireClient", Player = "Me", UserId = ME })
local effect = call({ Remote = HIT .. "Effect", Name = "HitEffect" })
local function matches(entry, filter): boolean
	filter.UserId = ME
	filter.Query = filter.Query or ""
	return Calls.matches(entry, filter)
end
assert(matches(mine, { OnlyMine = true }) and not matches(theirs, { OnlyMine = true }), "Mine hides others' calls")
assert(matches(toMe, { OnlyMine = true }) and not matches(toOther, { OnlyMine = true }), "in both directions")
assert(not matches(toMe, { Direction = "ToServer" }) and matches(mine, { Direction = "ToServer" }), "direction")
assert(not matches(mine, { Ignored = { [HIT] = true } }), "ignored remotes")
assert(matches(effect, { Query = "remotes.hit" }) and not matches(effect, { Exact = HIT }), "Show only is exact")
assert(matches(mine, { Exact = HIT, Query = string.lower(HIT) }), "the exact remote shows")
assert(matches(mine, { Query = "replicatedstorage.remotes.hit" }), "paths as the Explorer shows them")
assert(Calls.dotted('game:GetService("Workspace")["Two words"].Part') == "Workspace.Two words.Part", "dotted paths")

-- Events the server reported to this client, which it records itself
assert(Calls.isOwnDelivery(toMe, ME) and not Calls.isOwnDelivery(toOther, ME), "events sent to this player")
assert(Calls.isOwnDelivery(call({ Direction = "ToClient", Method = "FireAllClients" }), ME), "events sent to everyone")
assert(not Calls.isOwnDelivery(call({ Direction = "ToClient", ClassName = "RemoteFunction", UserId = ME }), ME), "invokes")

-- Who sent or got it
assert(Calls.origin(theirs, ME) == "Sent to the server by Other (2)", Calls.origin(theirs, ME))
assert(Calls.origin(toOther, ME) == "Sent to Other (2)" and Calls.origin(toMe, ME) == "Sent to this client", "recipients")
assert(Calls.playerText(theirs, ME) == "Other" and Calls.playerText(toOther, ME) == "→ Other", "player column")
assert(Calls.playerText(toMe, ME) == "", "calls to this client")

-- Code that repeats the call
local toClient = Calls.code(toMe)
assert(string.find(toClient, "^%-%- Run this on the server\n"), toClient)
assert(string.find(toClient, 'Hit:FireClient(game:GetService("Players"):FindFirstChild("Me"), table.unpack(args, 1, 2))', 1, true), toClient)
assert(compiles(toClient), toClient)
local everyone = Calls.code(call({ Direction = "ToClient", Method = "FireAllClients" }))
assert(string.find(everyone, ":FireAllClients(table.unpack", 1, true), everyone)
local cutShort = Calls.code(call({ Omitted = 7 }))
assert(compiles(cutShort) and string.find(cutShort, "7 more arguments not shown", 1, true), cutShort)

-- The detail pane
local failed = Calls.detail(call({ Error = "Script:4: out\nof stock", Omitted = 2 }), ME)
assert(string.find(failed, "-- Error: Script:4: out of stock\n", 1, true), failed)
assert(string.find(failed, "[2] string, and 2 more not shown", 1, true), failed)
assert(string.find(Calls.detail(call({ Returned = {} }), ME), "-- Returned nothing", 1, true), "empty returns")
local returned = Calls.detail(call({ Returned = { "1" }, ReturnedOmitted = 3 }), ME)
assert(string.find(returned, "-- Returned: 1, --[[ and 3 more not shown ]]", 1, true), returned)
local hugeArguments = table.create(20, `"{string.rep("z", 900)}"`)
local huge = Calls.detail(call({ Arguments = hugeArguments, Returned = hugeArguments }), ME)
assert(#huge <= 16100 and string.find(huge, "\n%-%- Cut here, the rest is longer than 16000 characters$"), "long text is cut with a note")
assert(Calls.detail(nil, ME) == "", "no call")

-- The row's summary
local summary = Calls.summary(call({ Arguments = table.create(100, '"a\tb"') }))
assert(#summary <= 160 and not string.find(summary, "\t", 1, true), summary)
local new = Calls.countNew({ mine }, { mine, theirs, toMe })
assert(new == 2, "new calls are counted")

-- The toolbar fits every width a window can have, without controls on top of each other
local function overlaps(a, b): boolean
	return a.Y == b.Y and a.X < b.X + b.Width and b.X < a.X + a.Width
end
for _, portable in { false, true } do
	for width = 204, 1400 do
		local tools = Layout.toolbar(width, portable)
		local placed = {}
		for _, name in { "Record", "Direction", "Mine", "Filter", "Clear" } do
			local place = tools[name]
			if place then
				assert(place.X >= 0 and place.X + place.Width <= width, `{name} is inside the bar at {width}`)
				for other, otherPlace in placed do
					assert(not overlaps(place, otherPlace), `{name} and {other} overlap at {width}`)
				end
				placed[name] = place
			end
		end
		assert(tools.Filter.Width >= 80, `the filter field is usable at {width}`)
		assert((tools.Direction == nil) == portable and (tools.Mine == nil) == portable, "portable has no direction or Mine")
	end
end
local docked = Layout.toolbar(324, false)
assert(docked.Height > 28 and docked.ShortLabels, "a docked window gets two rows and short labels")
local wide = Layout.toolbar(744, false)
assert(wide.Height == 28 and not wide.ShortLabels and wide.Filter.Width > 200, "a wide window gets one row")

-- Columns leave room for the arguments
for width = 204, 1400 do
	local columns = Layout.columns(width)
	assert(columns.Arguments and width - columns.Arguments.X - 8 >= 40, `arguments are visible at {width}`)
	for name, place in columns do
		if place.Width then
			assert(place.X + place.Width <= columns.Arguments.X, `{name} ends before the arguments at {width}`)
		end
	end
end
assert(Layout.columns(744).Player and not Layout.columns(324).Player, "narrow lists drop the player column")
assert(Layout.columns(700) == Layout.columns(800), "the same widths give the same columns")

print("Remote Spy view checks passed")
