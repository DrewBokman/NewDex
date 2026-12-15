--!strict
-- Checks the code execution actions with the bundled Lumen compiler: permissions, running on
-- the server, bytecode for clients, syntax checks and saved scripts.
local task = require("@lune/task")
local Helpers = require("./Helpers")

local LUMEN = "src/Dex_Client/main_NewDex/Extensions/CodeExecution/Lumen.luau"
local Lumen = Helpers.load(LUMEN, { getfenv = getfenv, setmetatable = setmetatable })

local printed, warned = {}, {}
-- What code run on the "server" sees as globals
local reported = nil
local GLOBALS = {
	error = error,
	report = function(value)
		reported = value
	end,
}
local CodeExecution = Helpers.load("src/Server/CodeExecution.luau", {
	-- Lune has no loadstring, so the bundled compiler is used, as with LoadStringEnabled off
	loadstring = function()
		error("loadstring() is not available")
	end,
	print = function(message)
		table.insert(printed, message)
	end,
	warn = function(message)
		table.insert(warned, message)
	end,
	debug = debug,
	getfenv = function()
		return GLOBALS
	end,
})

local allowed = {}
local permissions = {
	Allows = function(_, player, feature)
		return feature == "CodeExecution" and allowed[player] == true
	end,
}
local actions = {}
local installed = CodeExecution.install({
	Config = { CodeExecution = { ServerCompiler = "Auto" } },
	Permissions = permissions,
	Actions = actions,
	Lumen = Lumen,
})
assert(installed.UsesNative == false, "falls back to Lumen without loadstring")

local admin, guest = { Name = "Admin", UserId = 1 }, { Name = "Guest", UserId = 2 }
allowed[admin] = true

local function refused(name: string, player, ...): boolean
	local ok, problem = pcall(actions[name], {}, { ... }, player)
	return not ok and string.find(tostring(problem), "permission", 1, true) ~= nil
end
for _, name in { "loadstring", "loadstringclient", "checksyntax", "listscripts", "savescript", "deletescript" } do
	assert(refused(name, guest, "print(1)", "x"), `{name} is refused without the feature`)
end

-- Server code runs with owner, modern Luau syntax included
assert(actions.loadstring({}, { "local n = 1\nn += 1\nleak = true\nreport(`{owner.Name} {n}`)" }, admin) == true, "server code runs")
task.wait()
assert(reported == "Admin 2", `the code ran with owner: {reported}`)
assert(GLOBALS.leak == nil, "the code's globals stay in its own environment")
assert(#printed == 1 and string.find(printed[1], "Admin (1) ran code", 1, true), "runs are logged")

local ok, problem = pcall(actions.loadstring, {}, { "local = 1" }, admin)
assert(not ok and string.match(tostring(problem), "^Line 1: "), `syntax errors name the line: {problem}`)

-- Runtime errors are warned, not raised
actions.loadstring({}, { "error('boom')" }, admin)
task.wait()
assert(#warned == 1 and string.find(warned[1], "boom", 1, true), "runtime errors are warned")

-- Client code comes back as Lumen bytecode that runs elsewhere
local bytecode = actions.loadstringclient({}, { "return 6 * 7" }, admin)
assert(type(bytecode) == "string", "client code is bytecode")
local loaded = assert(Lumen(bytecode, {}), "the client can load it")
assert(loaded() == 42, "and run it")

-- Syntax checks
allowed.checker = true
local checker = "checker" :: any
assert(actions.checksyntax({}, { "local x = 1" }, checker) == nil, "valid code has no problem")
local throttled = actions.checksyntax({}, { "local x = 1" }, checker)
assert(type(throttled) == "table" and throttled.Throttled, "checks are throttled")
task.wait(0.25)
local found = actions.checksyntax({}, { "local a = 1\nlocal = 2" }, checker)
assert(type(found) == "table" and found.Line == 2 and type(found.Message) == "string", "problems have a line")

-- Saved scripts
assert(actions.savescript({}, { "  Hello  ", "print(1)" }, admin) == true, "saving works")
assert(actions.listscripts({}, {}, admin)[1].Name == "Hello", "names are trimmed")
assert(actions.renamescript({}, { "Hello", "World" }, admin) == true, "renaming works")
assert(not pcall(actions.savescript, {}, { "", "x" }, admin), "empty names are refused")
assert(not pcall(actions.savescript, {}, { "Big", string.rep("x", 100001) }, admin), "long scripts are refused")
assert(actions.deletescript({}, { "World" }, admin) == true and #actions.listscripts({}, {}, admin) == 0, "deleting works")
installed.Forget(admin)

-- The server's error parser
local line, message = CodeExecution.parseError('[string "NewDex"]:12: attempt to index nil')
assert(line == 12 and message == "attempt to index nil", "parses chunk-named errors")

print("Code execution checks passed")
