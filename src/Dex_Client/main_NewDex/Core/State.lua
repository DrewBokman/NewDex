-- Observable value. Replace tables instead of changing them, or nothing gets notified.

local State = {}
State.__index = State

local function report(problem)
	task.spawn(error, problem, 0)
end

function State.value(initial)
	return setmetatable({ _value = initial, _observers = {} }, State)
end

--- Updates when any dependency changes, until the scope is destroyed
function State.computed(scope, dependencies, compute)
	local state = State.value(nil)
	local function update()
		local values = {}
		for index, dependency in ipairs(dependencies) do
			values[index] = dependency._value
		end
		state:set(compute(table.unpack(values, 1, #dependencies)))
	end
	for _, dependency in ipairs(dependencies) do
		scope:Add(dependency:onChange(update))
	end
	update()
	return state
end

function State.is(value): boolean
	return type(value) == "table" and getmetatable(value) == State
end

function State:get()
	return self._value
end

--- Doesn't do anything if the value is the same. Errors in one observer don't stop the rest.
function State:set(value)
	if self._value == value then
		return
	end
	self._value = value
	for _, observer in ipairs(table.clone(self._observers)) do
		if observer.Active then
			local ok, problem = pcall(observer.Callback, value)
			if not ok then
				report(problem)
			end
		end
	end
end

--- Returns a function to stop observing
function State:onChange(callback)
	local observer = { Active = true, Callback = callback }
	table.insert(self._observers, observer)
	return function()
		observer.Active = false
		local index = table.find(self._observers, observer)
		if index then
			table.remove(self._observers, index)
		end
	end
end

--- Like onChange, but also runs now
function State:observe(callback)
	local stop = self:onChange(callback)
	callback(self._value)
	return stop
end

return State
