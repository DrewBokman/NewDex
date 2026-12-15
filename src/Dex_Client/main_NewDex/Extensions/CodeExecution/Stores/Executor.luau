local Dex = script:FindFirstAncestor("main_NewDex")

local Lumen = require(script.Parent.Parent.Lumen)
local Server = require(Dex.Stores.Server)

local LIMIT = 50

local Executor = {}
Executor.__index = Executor

function Executor.new()
	return setmetatable({
		Confirmed = false,
		_history = {},
		_position = 0,
	}, Executor)
end

--- Yields. Code with a label is logged by that, and stays out of the history.
function Executor:Run(code: string, context: string, label: string?)
	if label then
		print(`> Running {label} on the {string.lower(context)}`)
	else
		if self._history[#self._history] ~= code then
			table.insert(self._history, code)
			if #self._history > LIMIT then
				table.remove(self._history, 1)
			end
		end
		self._position = 0
		print(`> {code}`)
	end
	local ok, result = Server.invoke(if context == "Server" then "Loadstring" else "LoadstringClient", code)
	if ok and context ~= "Server" and type(result) == "string" then
		-- The server compiled it, it runs here
		ok, result = pcall(Executor.runBytecode, result)
	end
	if not ok or result ~= true then
		local reason = if ok then "It was refused." else string.gsub(tostring(result), "^[%w_%.]+:%d+: ", "")
		warn(`Running code on the {string.lower(context)} failed: {reason}`)
	end
end

--- Runs Lumen bytecode from the server in a new thread, with the usual globals but no script.
function Executor.runBytecode(bytecode: string): boolean
	local globals = getfenv(0)
	local env = setmetatable({}, {
		__index = function(_, name)
			if name ~= "script" then
				return globals[name]
			end
			return nil
		end,
	})
	local run, problem = Lumen(bytecode, env)
	if not run then
		error(problem, 0)
	end
	task.spawn(run)
	return true
end

function Executor:StopBrowsing()
	self._position = 0
end

--- step is 1 for older, -1 for newer. Returns nil at either end.
function Executor:Browse(step: number): string?
	local position = math.clamp(self._position + step, 0, #self._history)
	if position == self._position then
		return nil
	end
	self._position = position
	return self._history[#self._history - self._position + 1] or ""
end

return Executor
