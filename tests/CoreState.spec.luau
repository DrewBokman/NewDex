-- Run with `lune run tests/CoreState.spec.luau` from the repository root.
-- Checks State: nested sets, computed States and batches, with the real Scope.
local Helpers = require("./Helpers")

local ROOT = "src/Dex_Client/main_NewDex/Core/"
local task = require("@lune/task")

-- Errors in observers are reported with task.spawn(error, problem, 0)
local reported = {}
local State = Helpers.load(`{ROOT}State.lua`, {
	task = setmetatable({
		spawn = function(_, problem)
			table.insert(reported, problem)
		end,
	}, { __index = task }),
})
local Scope = Helpers.load(`{ROOT}Scope.lua`)

local function listen(state)
	local heard = {}
	state:onChange(function(value)
		table.insert(heard, value)
	end)
	return heard
end

local function heardIs(heard, expected, message)
	local text = table.concat(heard, ",")
	assert(text == expected, `{message}: heard {text}, not {expected}`)
end

-- An observer that sets the state again: the ones after it end on the newer value
do
	local state = State.value(0)
	state:onChange(function(value)
		if value == 1 then
			state:set(2)
		end
	end)
	local heard = listen(state)
	state:set(1)
	assert(state:get() == 2)
	heardIs(heard, "2", "only the newest value")
end

-- The same when it's set back to what it was: nobody is left with the value in between
do
	local state = State.value(0)
	local first = listen(state)
	state:onChange(function(value)
		if value == 1 then
			state:set(0)
		end
	end)
	local last = listen(state)
	state:set(1)
	heardIs(first, "1,0", "told of both")
	heardIs(last, "0", "never told the old one")
end

-- Setting the same value does nothing, observers can stop, and one that errors doesn't stop the rest
do
	local state = State.value(1)
	local stop
	local heard = {}
	state:onChange(function()
		stop()
		error("broken")
	end)
	stop = state:onChange(function()
		table.insert(heard, "stopped")
	end)
	local after = listen(state)
	state:set(1)
	heardIs(after, "", "the same value")
	state:set(2)
	heardIs(heard, "", "stopped before its turn")
	heardIs(after, "2", "told after an error")
	assert(#reported == 1 and string.find(reported[1], "broken"), "the error is reported")
	table.clear(reported)
end

-- A batch tells each observer once, and works out a computed state once, from all the new values
do
	local scope = Scope.new()
	local a, b = State.value(1), State.value(10)
	local runs = 0
	local sum = State.computed(scope, { a, b }, function(x, y)
		runs += 1
		return x + y
	end)
	local heardA, heardSum = listen(a), listen(sum)
	a:set(2)
	b:set(20)
	assert(runs == 3 and sum:get() == 22, "one by one without a batch")
	State.batch(function()
		a:set(3)
		a:set(4)
		b:set(30)
		assert(a:get() == 4, "get returns what was set")
		heardIs(heardA, "2", "not told yet")
	end)
	assert(runs == 4, `worked out once ({runs - 3} times)`)
	heardIs(heardA, "2,4", "told once, the last value")
	heardIs(heardSum, "12,22,34", "no sum of old and new values")

	State.batch(function()
		a:set(0)
		a:set(4)
	end)
	heardIs(heardA, "2,4", "set back, so nothing changed")

	scope:Destroy()
	a:set(100)
	assert(sum:get() == 34, "follows nothing once its scope is destroyed")
end

-- Computed states made from each other run once each, in order
do
	local scope = Scope.new()
	local a, b = State.value(1), State.value(1)
	local runs = 0
	local left = State.computed(scope, { a }, function(x)
		return x * 10
	end)
	local right = State.computed(scope, { b }, function(x)
		return x * 100
	end)
	local both = State.computed(scope, { b, left, right, a }, function(_, x, y)
		runs += 1
		return x + y
	end)
	runs = 0
	State.batch(function()
		a:set(2)
		b:set(3)
	end)
	assert(runs == 1 and both:get() == 320, `after both of its own ({runs} runs, {both:get()})`)
end

-- An observer that reads a computed state gets its new value, also through another computed state
do
	local scope = Scope.new()
	local a, b = State.value(1), State.value(1)
	local seen = {}
	local double, quadruple
	a:onChange(function()
		table.insert(seen, double:get())
		table.insert(seen, quadruple:get())
	end)
	double = State.computed(scope, { b }, function(x)
		return x * 2
	end)
	quadruple = State.computed(scope, { double }, function(x)
		return x * 2
	end)
	State.batch(function()
		a:set(5)
		b:set(5)
	end)
	heardIs(seen, "10,20", "up to date during the batch's notifications")
end

-- A computed state may read a state it doesn't list, if an observer of one it lists sets that state:
-- Theme's colors follow Theme.Mode like this. Here it's read before the colors change, then again after.
do
	local scope = Scope.new()
	local hovered, mode, color = State.value(false), State.value("Dark"), State.value("black")
	mode:onChange(function(value)
		color:set(if value == "Dark" then "black" else "white")
	end)
	local shown = State.computed(scope, { hovered, mode }, function(isHovered)
		return `{color:get()} {isHovered}`
	end)
	hovered:onChange(function()
		shown:get()
	end)
	State.batch(function()
		hovered:set(true)
		mode:set("Light")
	end)
	assert(shown:get() == "white true", `the new color ({shown:get()})`)
end

-- A scope destroyed by one of the batch's observers takes its computed states with it
do
	local scope = Scope.new()
	local a = State.value(1)
	local runs = 0
	State.computed(scope, { a }, function()
		runs += 1
		return runs
	end)
	a:onChange(function()
		scope:Destroy()
	end)
	State.batch(function()
		a:set(2)
	end)
	assert(runs == 1, "not worked out again")
end

-- Batches in a batch join it. One that errors still tells what was set, and the next works.
do
	local a = State.value(1)
	local heard = listen(a)
	State.batch(function()
		State.batch(function()
			a:set(2)
		end)
		heardIs(heard, "", "waits for the outer one")
		a:set(3)
	end)
	heardIs(heard, "3", "told once")

	local ok, problem = pcall(State.batch, function()
		a:set(4)
		error("oops")
	end)
	assert(not ok and string.find(problem, "oops"), "the error comes out")
	heardIs(heard, "3,4", "and what was set counts")

	ok, problem = pcall(State.batch, function()
		a:set(5)
		coroutine.yield()
	end)
	assert(not ok and string.find(problem, "can't yield"), `yielding is an error ({problem})`)
	a:set(6)
	heardIs(heard, "3,4,5,6", "later sets aren't held back")
end

assert(#reported == 0, `nothing else errored: {reported[1]}`)
print("State checks passed")
