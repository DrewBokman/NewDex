local Dex = script:FindFirstAncestor("main_NewDex")

local Lumen = require(script.Parent.Parent.Lumen)
local Printed = require(Dex.Core.Printed)
local Server = require(Dex.Stores.Server)

local LIMIT = 50

local Executor = {}
Executor.__index = Executor

--- Reports an error from code that ran here as an error of its own, without a traceback of the compiler
local function raise(message: string)
	task.spawn(error, message, 0)
end

--[[
	log(context, message, messageType) adds a line to the console's log for "Client" or "Server", where
	messageType is an Enum.MessageType. Without it, lines are printed here and only reach the client's log.
]]
function Executor.new(log: ((string, string, any) -> ())?)
	return setmetatable({
		Confirmed = false,
		_log = log,
		_history = {},
		_position = 0,
	}, Executor)
end

--[[
	Adds a line to the log of the place code ran ("Client" or "Server"), as messageType, the name of an
	Enum.MessageType. Without a log, fallback prints it here instead.
]]
function Executor:_report(context: string, message: string, messageType: string, fallback: (string) -> ())
	local log = self._log
	if log then
		log(context, message, (Enum.MessageType :: any)[messageType])
	else
		fallback(message)
	end
end

--[[
	Yields. Runs code on the "Client" or "Server", and logs it there as "> code", or as "> Running label"
	for code with a label, such as a saved script's name. Code with a label stays out of the history.
	Returns true once the code is running, or false and why it couldn't run, which is also logged. A reason
	like "Line 3: ..." means the code doesn't compile. Errors the code raises while it runs are logged only.
]]
function Executor:Run(code: string, context: string, label: string?): (boolean, string?)
	local where = string.lower(context)
	if label then
		self:_report(context, `> Running {label} on the {where}`, "MessageOutput", print)
	else
		if self._history[#self._history] ~= code then
			table.insert(self._history, code)
			if #self._history > LIMIT then
				table.remove(self._history, 1)
			end
		end
		self._position = 0
		self:_report(context, `> {code}`, "MessageOutput", print)
	end
	local ok, result = Server.invoke(if context == "Server" then "Loadstring" else "LoadstringClient", code)
	if ok and context ~= "Server" and type(result) == "string" then
		-- The server compiled it, it runs here
		ok, result = pcall(Executor.runBytecode, result, function(problem: string)
			self:_report("Client", problem, "MessageError", raise)
		end)
	end
	if ok and result == true then
		return true
	end
	local reason = if ok then "It was refused." else (string.gsub(tostring(result), "^[%w_%.]+:%d+: ", ""))
	self:_report(context, `Running code on the {where} failed: {reason}`, "MessageError", warn)
	return false, reason
end

--[[
	Runs Lumen bytecode from the server in a new thread, with the usual globals but no script. Returns true.
	An error while it runs goes to onError with its message, which names the line in the code: a traceback
	would only show the compiler's own lines. Without onError it's reported as an error of its own.
]]
function Executor.runBytecode(bytecode: string, onError: ((string) -> ())?): boolean
	local globals = getfenv(0)
	-- Instances print as their paths, which the console links to
	local env = setmetatable(Printed.install({}), {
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
	local report = onError or raise
	task.spawn(function()
		local ok, failure = xpcall(run, tostring)
		if not ok then
			report(failure)
		end
	end)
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
