--!strict
-- Checks the parts of Dex's UI core that keep long lists fast. Runs outside Roblox.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")

local CORE = "src/Dex_Client/main_NewDex/Core/"

local function load(name: string): any
	local path = `{CORE}{name}.lua`
	return luau.load(fs.readFile(path), {
		debugName = path,
		environment = { task = task } :: any,
	})()
end

local Window, State, Batch = load("Window"), load("State"), load("Batch")

-- Window: every visible row is made, few others are, and the pool is always large enough
for _, height in { 1, 18, 24, 27, 900 } do
	for _, count in { 1, 3, 50, 253, 100000 } do
		for _, view in { 1, 150, 700, 1440 } do
			local length = count * height
			local bottom = math.max(0, length - view)
			for step = 0, 40 do
				local top = bottom * step / 40
				local first, last = Window.range(count, height, top, view)
				local firstVisible = math.floor(top / height) + 1
				local lastVisible = math.min(count, math.ceil((top + view) / height))
				assert(first <= firstVisible and last >= lastVisible, `missing rows: {count} x {height} at {top}`)
				assert(first >= 1 and last <= count, "rows outside of the list")
				assert(last - first + 1 <= Window.capacity(height, view), "pool is too small")
			end
		end
	end
end

local none, nothing = Window.range(0, 24, 0, 300)
assert(nothing < none, "an empty list has no rows")
none, nothing = Window.range(100, 24, 0, 0)
assert(nothing < none, "a hidden list has no rows")
local first, last = Window.range(3, 24, 90000, 300)
assert(first == 1 and last == 3, "a list which became short shows its end")

local unchanged = 0
for offset = 0, 23 do
	local a, b = Window.range(1000, 24, 4800, 300)
	local c, d = Window.range(1000, 24, 4800 + offset, 300)
	unchanged += if a == c and b == d then 1 else 0
end
assert(unchanged >= 20, "a small movement changes nothing")

assert(Window.reveal(1, 24, 100, 300) == 0, "reveals a row above")
assert(Window.reveal(20, 24, 0, 300) == 180, "reveals a row below")
assert(Window.reveal(5, 24, 0, 300) == 0, "does not move for a visible row")

-- State: equal values tell nobody, and stopping or failing observers don't affect others
local state = State.value(1)
local calls = {}
local stopSecond
state:onChange(function()
	table.insert(calls, "first")
	stopSecond()
end)
stopSecond = state:onChange(function()
	table.insert(calls, "second")
end)
state:onChange(function(value)
	table.insert(calls, `third {value}`)
end)
state:set(1)
assert(#calls == 0, "an equal value tells nobody")
state:set(2)
assert(table.concat(calls, ",") == "first,third 2", "observers run in order and can be stopped meanwhile")

-- Batch: a burst runs once, and requests made by the run aren't lost
local cleanups: { () -> () } = {}
local scope = {
	Add = function(_, cleanup)
		table.insert(cleanups, cleanup)
	end,
}
local runs = 0
local request
request = Batch(scope, 0, function()
	runs += 1
	if runs == 1 then
		request()
	end
end)
for _ = 1, 1000 do
	request()
end
assert(runs == 0, "a run never happens within the change itself")
task.wait(0.05)
assert(runs == 2, `1000 requests and one from the run should run twice, ran {runs} times`)
request() -- Still pending when everything is cleaned up
for _, cleanup in cleanups do
	cleanup()
end
request()
task.wait(0.05)
assert(runs == 2, "nothing runs after cleanup")

print("Dex window, state and batch checks passed")
