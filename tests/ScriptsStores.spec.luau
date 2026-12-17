--!strict
-- Checks the script editor's stores: loading saved scripts once for every caller, saving under a new
-- name, where run code is logged, runtime errors without the compiler's traceback, compiler problems
-- from a failed run, and unsaved code handed to the copy of Dex that replaces this one.
local task = require("@lune/task")
local Helpers = require("./Helpers")

local ROOT = "src/Dex_Client/main_NewDex/"
local EXTENSION = `{ROOT}Extensions/CodeExecution/`

local MessageType = {
	MessageOutput = "MessageOutput",
	MessageInfo = "MessageInfo",
	MessageWarning = "MessageWarning",
	MessageError = "MessageError",
}

-- What the fake server does with each action, and what it was asked
local handlers: { [string]: (...any) -> (boolean, any) } = {}
local invoked: { { any } } = {}
local Server = {
	invoke = function(action: string, ...: any): (boolean, any)
		table.insert(invoked, { action, ... })
		return handlers[action](...)
	end,
}

local printed, warned = {}, {}
local globals = {
	Enum = { MessageType = MessageType },
	getfenv = getfenv,
	setmetatable = setmetatable,
	print = function(message)
		table.insert(printed, message)
	end,
	warn = function(message)
		table.insert(warned, message)
	end,
}

local Lumen = Helpers.load(`{EXTENSION}Lumen.luau`, { getfenv = getfenv, setmetatable = setmetatable })
local State = Helpers.load(`{ROOT}Core/State.lua`)
local Printed = Helpers.load(`{ROOT}Core/Printed.lua`)
local Dex = { Stores = { Server = Server }, Core = { Printed = Printed, State = State } }
local Luau = { Completion = {}, Linter = {} }

--- Loads a module of the extension with the fakes. Requires return what they name.
local function load(path: string): any
	local environment = table.clone(globals)
	environment.script = {
		Parent = { Parent = { Lumen = Lumen, Luau = Luau } },
		FindFirstAncestor = function()
			return Dex
		end,
	}
	environment.require = function(module)
		return module
	end
	return Helpers.load(path, environment)
end

local Scripts = load(`{EXTENSION}Stores/Scripts.luau`)
local Executor = load(`{EXTENSION}Stores/Executor.luau`)
local CodeAssist = load(`{EXTENSION}Stores/CodeAssist.luau`)
local Draft = Helpers.load(`{EXTENSION}ScriptEditor/Draft.luau`)

local function countInvoked(action: string): number
	local count = 0
	for _, call in invoked do
		if call[1] == action then
			count += 1
		end
	end
	return count
end

---------------------------------------------------------------------------------------------------
-- Scripts: a load started while another runs waits for it, and failures can be retried

do
	local scripts = Scripts.new()
	handlers.ListScripts = function()
		task.wait(0.05)
		return true, { { Name = "b", Source = "2" }, { Name = "A", Source = "1" }, "junk" }
	end
	local results = {}
	for index = 1, 3 do
		task.spawn(function()
			results[index] = { scripts:Load() }
		end)
	end
	assert(countInvoked("ListScripts") == 1, "one request for every caller")
	assert(#results == 0, "callers wait for the load")
	task.wait(0.1)
	for index = 1, 3 do
		assert(results[index] and results[index][1] == true, `caller {index} got the scripts`)
	end
	assert(scripts.Loaded:get() and #scripts.List:get() == 2, "loaded once")
	assert(scripts.List:get()[1].Name == "A", "sorted by name")
	assert(scripts:Load() == true and countInvoked("ListScripts") == 1, "later loads return at once")
end

do
	local scripts = Scripts.new()
	handlers.ListScripts = function()
		task.wait(0.05)
		return false, "ServerScriptService.NewDex.Server.CodeExecution:186: You don't have permission to run code."
	end
	local waited
	task.spawn(function()
		waited = { scripts:Load() }
	end)
	local ok, problem = scripts:Load()
	assert(ok == false and problem == "You don't have permission to run code.", `failures say why: {problem}`)
	task.wait()
	assert(waited and waited[1] == false and waited[2] == problem, "callers that waited are told too")
	assert(scripts.Failed:get() == problem and not scripts.Loaded:get(), "Failed holds why")

	handlers.ListScripts = function()
		return true, {}
	end
	assert(scripts:Load() == true, "loading again works")
	assert(scripts.Failed:get() == nil and scripts.Loaded:get(), "and clears the failure")

	handlers.ListScripts = function()
		return true, nil
	end
	local other = Scripts.new()
	local loaded, reason = other:Load()
	assert(loaded == false and type(reason) == "string" and reason ~= "nil", "an empty answer is a failure")
end

do
	-- A save under a new name asks the server not to replace another script
	local scripts = Scripts.new()
	local saved
	handlers.SaveScript = function(...)
		saved = { ... }
		return true, true
	end
	assert(scripts:Save("Mine", "print(1)", true) == nil, "saves")
	assert(saved[1] == "Mine" and saved[2] == "print(1)" and saved[3] == true, "as a new script")
	assert(scripts:Save("Mine", "print(2)") == nil and saved[3] == false, "or replacing its own")
	assert(#scripts.List:get() == 1 and scripts:Get("Mine").Source == "print(2)", "the list follows")
	handlers.SaveScript = function()
		return false, "Server.CodeExecution:198: A script with that name already exists."
	end
	assert(scripts:Save("Mine", "x", true) == "A script with that name already exists.", "the server's refusal")
end

---------------------------------------------------------------------------------------------------
-- Executor: lines go to the log of where the code ran, and failures are returned

do
	local logged = {}
	local executor = Executor.new(function(context, message, messageType)
		table.insert(logged, { context, message, messageType })
	end)
	table.clear(printed)
	table.clear(warned)

	handlers.Loadstring = function()
		return false, "Line 1: Expected ')' (to close '(' at column 6), got <eof>"
	end
	local ok, reason = executor:Run('print("hi"', "Server")
	assert(ok == false and reason == "Line 1: Expected ')' (to close '(' at column 6), got <eof>", "the reason")
	assert(#logged == 2, "the code and the failure are logged")
	assert(logged[1][1] == "Server" and logged[1][2] == '> print("hi"' and logged[1][3] == "MessageOutput", "the code")
	assert(logged[2][1] == "Server" and logged[2][3] == "MessageError", "the failure, in the server's log")
	assert(logged[2][2] == `Running code on the server failed: {reason}`, logged[2][2])
	assert(#printed == 0 and #warned == 0, "nothing goes to the client's own output")

	handlers.Loadstring = function()
		return true, nil
	end
	ok, reason = executor:Run("x()", "Server", '"Saved"')
	assert(ok == false and reason == "It was refused.", "a refusal")
	assert(logged[3][2] == '> Running "Saved" on the server', "a saved script by its name")

	handlers.Loadstring = function()
		return true, true
	end
	assert(executor:Run("y()", "Server") == true, "success")
	assert(executor:Browse(1) == "y()" and executor:Browse(1) == 'print("hi"', "unlabelled runs are in the history")
	assert(executor:Browse(1) == nil, "labelled ones aren't")

	-- Client code: an error while it runs is logged with its line, without the compiler's traceback
	table.clear(logged)
	handlers.LoadstringClient = function(source)
		return true, Lumen.toBytecode(source, "NewDex")
	end
	assert(executor:Run("local x = 1\nerror('boom')", "Client") == true, "client code runs")
	task.wait()
	local last = logged[#logged]
	assert(last[1] == "Client" and last[3] == "MessageError", "the error is logged on the client")
	assert(last[2] == '[string "NewDex"]:2: boom', `just the error and its line: {last[2]}`)

	handlers.LoadstringClient = function()
		return false, "Line 2: Expected identifier when parsing expression, got '='"
	end
	ok, reason = executor:Run("local a\nlocal = 1", "Client")
	assert(ok == false and string.match(reason, "^Line 2: "), "client compile errors are returned")
end

do
	-- Without a log, lines are printed here as before
	local executor = Executor.new()
	table.clear(printed)
	table.clear(warned)
	handlers.Loadstring = function()
		return false, "Missing or too long code."
	end
	assert(executor:Run("z()", "Server") == false, "fails")
	assert(printed[1] == "> z()" and warned[1] == "Running code on the server failed: Missing or too long code.", "printed")

	local errors = {}
	Executor.runBytecode(Lumen.toBytecode("local t = nil\nprint(t.x)", "NewDex"), function(message)
		table.insert(errors, message)
	end)
	task.wait()
	assert(#errors == 1 and not string.find(errors[1], "\n"), `one line: {errors[1]}`)
	assert(string.find(errors[1], ':2: attempt to index nil', 1, true), errors[1])
end

---------------------------------------------------------------------------------------------------
-- CodeAssist: a failed run that names a line becomes a problem at that line

do
	local source = "local a = 1\n  local = 2\nprint(a)"
	local problem = CodeAssist.failedRunProblem(source, "Line 2: Expected identifier, got '='")
	assert(problem and problem.Line == 2 and problem.Column == 3, "at the line's first character")
	assert(string.sub(source, problem.Start, problem.Finish) == "local = 2", "covering the line")
	assert(problem.Message == "Expected identifier, got '='" and problem.Severity == "Error", "with the message")
	assert(problem.FromCompiler, "from the compiler")
	assert(CodeAssist.failedRunProblem(source, "It was refused.") == nil, "other reasons have none")
	assert(CodeAssist.failedRunProblem(source, "You don't have permission to run code.") == nil, "no line")
	local past = CodeAssist.problemAt(source, 9, "Expected 'end'")
	assert(past.Line == 3 and string.sub(source, past.Start, past.Finish) == "print(a)", "past the end is the last line")
end

---------------------------------------------------------------------------------------------------
-- Draft: unsaved code goes to the new copy of Dex, and only once

local function instance(name: string, parent)
	local object = { Name = name, Parent = parent, Children = {}, Attributes = {} }
	function object.GetChildren(self)
		return table.clone(self.Children)
	end
	function object.FindFirstChild(self, childName: string)
		for _, child in self.Children do
			if child.Name == childName then
				return child
			end
		end
		return nil
	end
	function object.GetAttribute(self, key: string)
		return self.Attributes[key]
	end
	function object.SetAttribute(self, key: string, value)
		self.Attributes[key] = value
	end
	if parent then
		table.insert(parent.Children, object)
	end
	return object
end

do
	local playerGui = instance("PlayerGui")
	local mine = instance("Dex_Client", playerGui)
	instance("main_NewDex", mine)
	instance("Chat", playerGui)
	-- An older copy that already unloaded keeps its ScreenGui for a while, without its script
	instance("Dex_Client", playerGui)
	assert(Draft.findReplacement(mine) == nil, "no new copy when Dex is only unloaded")

	local replacement = instance("Dex_Client", playerGui)
	instance("main_NewDex", replacement)
	assert(Draft.findReplacement(mine) == replacement, "the new copy")
	assert(Draft.findReplacement(instance("Dex_Client")) == nil, "a copy outside the PlayerGui has none")

	assert(Draft.take(replacement) == nil, "nothing to take at first")
	assert(Draft.put(replacement, { Code = "print(2)", Name = "Mine", Saved = "print(1)" }), "handed over")
	local draft = Draft.take(replacement)
	assert(draft and draft.Code == "print(2)" and draft.Name == "Mine" and draft.Saved == "print(1)", "taken")
	assert(Draft.take(replacement) == nil and next(replacement.Attributes) == nil, "only once")

	assert(Draft.put(replacement, { Code = "new()" }), "a script that was never saved")
	draft = Draft.take(replacement)
	assert(draft and draft.Code == "new()" and draft.Name == nil and draft.Saved == nil, "has no name")

	function replacement.SetAttribute()
		error("Attribute is too long")
	end
	assert(Draft.put(replacement, { Code = "x" }) == false, "a failure to store it doesn't raise")
end

---------------------------------------------------------------------------------------------------
-- Portable Dex: its local actions refuse a taken name for a new script, and fail to compile with
-- "Line N: ..." like the server, so the editor can show the problem at its line

do
	local localActions = {}
	local function stub()
		return {}
	end
	local Extension = {
		Stores = { CodeAssist = { new = stub }, Executor = { new = stub }, Scripts = { new = stub } },
		CommandBar = function() end,
		ScriptEditor = { Layout = {} },
		Lumen = Lumen,
		FindFirstAncestor = function()
			return { Stores = { Server = { Local = localActions } }, Core = { State = State } }
		end,
	}
	local install = Helpers.load(`{EXTENSION}init.luau`, {
		script = Extension,
		require = function(module)
			return module
		end,
		Vector2 = {
			new = function(x, y)
				return { X = x, Y = y }
			end,
		},
		error = error,
	})
	install({
		Portable = true,
		API = {},
		Console = { View = State.value("Client") },
		Scope = { Add = function() end },
		AddWindow = function()
			return { Open = State.value(false) }
		end,
	})

	local ok, problem = pcall(localActions.loadstringclient, "local a\nlocal = 1")
	assert(not ok and string.match(problem, "^Line 2: ") and not string.find(problem, "NewDex"), `by line: {problem}`)
	assert(CodeAssist.failedRunProblem("local a\nlocal = 1", problem).Line == 2, "which the editor places")
	assert(type(localActions.loadstringclient("return 1")) == "string", "code that compiles is bytecode")
	local syntax = localActions.checksyntax("local a\nlocal = 1")
	assert(syntax and syntax.Line == 2 and not string.find(syntax.Message, "NewDex"), "syntax checks still work")

	assert(localActions.savescript("Mine", "print(1)", true) == true, "a new script")
	assert(not pcall(localActions.savescript, "Mine", "print(2)", true), "a new script can't take its name")
	assert(localActions.savescript("Mine", "print(3)", false) == true, "the script itself can be saved")
	assert(localActions.listscripts()[1].Source == "print(3)", "and replaces itself")
end

print("Script store checks passed")
