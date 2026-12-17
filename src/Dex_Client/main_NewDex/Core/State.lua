--!strict
-- Observable value. Replace tables instead of changing them, or nothing gets notified.
-- docs/UI.md explains when to use State.computed and State.batch.

local State = {}
State.__index = State

type Observer = {
	Active: boolean,
	Callback: (any) -> (),
	Computed: any, -- The computed State this observer updates, or nil
}

-- What computed needs from a Core.Scope
type Owner = { Add: <T>(self: any, object: T) -> T }

type Data<T> = {
	_value: T,
	_version: number, -- Goes up each time the value changes
	_observers: { Observer },
	_order: number, -- States made later have a higher one. A computed State is always made after what it uses.
	_update: (() -> T)?, -- Only computed States have one
	_dirty: boolean, -- A computed State whose dependencies changed in a batch, not worked out again yet
}
type Self<T> = typeof(setmetatable({} :: Data<T>, State))

-- What a State offers. A plain table type, so a State<T> converts to itself wherever it's written.
export type State<T> = {
	get: (self: State<T>) -> T,
	set: (self: State<T>, value: T) -> (),
	onChange: (self: State<T>, callback: (T) -> ()) -> () -> (),
	observe: (self: State<T>, callback: (T) -> ()) -> () -> (),
	_observe: (self: State<T>, callback: (T) -> (), computed: any) -> () -> (),
}

local made = 0
local batching = false -- While State.batch's function runs
local changed: { any } = {} -- The States set in the batch, in the order they were first set
local before: { [any]: { Value: any } } = {} -- What each was when the batch started

local function report(problem)
	task.spawn(error, problem, 0)
end

local function create(initial: any): any
	made += 1
	return setmetatable({
		_value = initial,
		_version = 0,
		_observers = {},
		_order = made,
		_update = nil,
		_dirty = false,
	}, State)
end

-- Marks the computed States that use a State, and the ones that use those, to be worked out again
local function mark(state: any, waiting: { [any]: boolean })
	local observers: { Observer } = state._observers
	for _, observer in observers do
		local computed = observer.Computed
		if computed and not (computed._dirty and waiting[computed]) then
			computed._dirty = true
			waiting[computed] = true
			mark(computed, waiting)
		end
	end
end

-- Tells a State's observers its value. If one of them sets the State again, that set has already told every
-- observer the newer value, so the rest aren't told the old one after it. With waiting, the computed States
-- that use it are marked instead of updated.
local function notify(state: any, waiting: { [any]: boolean }?)
	local version, value = state._version, state._value
	if waiting then
		mark(state, waiting)
	end
	local observers: { Observer } = table.clone(state._observers)
	for _, observer in observers do
		if state._version ~= version then
			return
		elseif observer.Active and not (waiting and observer.Computed) then
			local ok, problem = pcall(observer.Callback :: any, value)
			if not ok then
				report(problem)
			end
		end
	end
end

-- Changes the value without telling anyone. Returns false if it's the same.
local function write(state: any, value: any): boolean
	if state._value == value then
		return false
	end
	if batching and not before[state] then
		before[state] = { Value = state._value }
		table.insert(changed, state)
	end
	state._value = value
	state._version += 1
	return true
end

-- Works a computed State out again, if it still has to be
local function refresh(state: any, waiting: { [any]: boolean }?)
	if not state._dirty then
		return
	end
	state._dirty = false
	local ok, value = pcall(state._update)
	if not ok then
		report(value)
	elseif write(state, value) and not batching then
		notify(state, waiting)
	end
end

local function flush(states: { any }, olds: { [any]: { Value: any } })
	local waiting: { [any]: boolean } = {}
	-- All of them before anyone is told, so an observer that reads a computed State gets its new value
	for _, state in states do
		if state._value ~= olds[state].Value then
			mark(state, waiting)
		end
	end
	for _, state in states do
		if state._value ~= olds[state].Value then
			notify(state, waiting)
		end
	end
	-- The oldest first, so each runs once, after everything it uses
	while next(waiting) do
		local oldest: any = nil
		for state in waiting do
			if not oldest or state._order < oldest._order then
				oldest = state
			end
		end
		waiting[oldest] = nil
		refresh(oldest, waiting)
	end
end

function State.value<T>(initial: T): State<T>
	return create(initial)
end

--- Updates when any dependency changes, until the scope is destroyed
function State.computed<T>(scope: Owner, dependencies: { any }, compute: (...any) -> T): State<T>
	local function update(): T
		local values = {}
		for index, dependency in ipairs(dependencies) do
			values[index] = dependency:get()
		end
		return compute(table.unpack(values, 1, #dependencies))
	end
	local state = create(nil)
	state._update = update
	local function onDependency()
		state._dirty = false
		state:set(update())
	end
	for _, dependency in ipairs(dependencies) do
		local observer = dependency:_observe(onDependency, state)
		scope:Add(function()
			state._dirty = false -- Not worked out again if the scope goes in the middle of a batch
			observer()
		end)
	end
	state._value = update()
	return state
end

--[[
	Sets several States as one change: run() sets them, and their observers are told once, after it returns.
	A computed State that uses more than one of them is worked out once, from all of the new values.

	Inside run(), get() returns what was just set, but computed States catch up only when it's done. A batch
	in a batch joins it. run() can't yield. If it errors, what it set before that still counts.
]]
function State.batch(run: () -> ())
	if batching then
		run()
		return
	end
	batching = true
	-- In its own thread, so a run that yields is caught instead of holding back every other change in Dex
	local thread = coroutine.create(run)
	local ok, problem = coroutine.resume(thread)
	local yielded = ok and coroutine.status(thread) ~= "dead"
	batching = false
	local states, olds = changed, before
	changed, before = {}, {}
	flush(states, olds)
	if yielded then
		pcall(coroutine.close, thread)
		error("State.batch's function can't yield", 2)
	elseif not ok then
		error(problem, 0)
	end
end

function State.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == State
end

function State.get<T>(self: Self<T>): T
	if self._dirty then
		refresh(self)
	end
	return self._value
end

--- Doesn't do anything if the value is the same. Errors in one observer don't stop the rest.
function State.set<T>(self: Self<T>, value: T)
	if write(self, value) and not batching then
		notify(self)
	end
end

function State._observe<T>(self: Self<T>, callback: (T) -> (), computed: any): () -> ()
	local observer: Observer = { Active = true, Callback = callback, Computed = computed }
	table.insert(self._observers, observer)
	return function()
		observer.Active = false
		local index = table.find(self._observers, observer)
		if index then
			table.remove(self._observers, index)
		end
	end
end

--- Returns a function to stop observing
function State.onChange<T>(self: Self<T>, callback: (T) -> ()): () -> ()
	return self:_observe(callback, nil)
end

--- Like onChange, but also runs now
function State.observe<T>(self: Self<T>, callback: (T) -> ()): () -> ()
	local stop = self:onChange(callback)
	callback(self:get())
	return stop
end

return State
