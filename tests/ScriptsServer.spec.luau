--!strict
-- Checks what the code execution server prints about runs, which every player with Dex can read,
-- that runtime errors under Lumen come without Lumen's own traceback, and that a script saved under
-- a new name doesn't replace another one.
local task = require("@lune/task")
local Helpers = require("./Helpers")

local Lumen = Helpers.load(
	"src/Dex_Client/main_NewDex/Extensions/CodeExecution/Lumen.luau",
	{ getfenv = getfenv, setmetatable = setmetatable }
)

local printed, warned = {}, {}
local GLOBALS = { error = error }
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

local admin = { Name = "Admin", UserId = 1 }
local permissions = {
	Allows = function(_, player, feature)
		return feature == "CodeExecution" and player == admin
	end,
}

--- Installs the actions with these CodeExecution options
local function install(options)
	local actions = {}
	local installed = CodeExecution.install({
		Config = { CodeExecution = options },
		Permissions = permissions,
		Actions = actions,
		Lumen = Lumen,
	})
	assert(not installed.UsesNative, "uses Lumen")
	return actions
end

local SECRET = 'local key = "secret-key-123"\nprint(#key)'

-- By default, who ran code and where, but not the code
do
	local actions = install({ ServerCompiler = "Auto", LogToOutput = true })
	table.clear(printed)
	assert(actions.loadstring({}, { SECRET }, admin) == true, "runs")
	assert(actions.loadstringclient({}, { SECRET }, admin), "compiles for the client")
	assert(#printed == 2, "both are logged")
	for _, line in printed do
		assert(not string.find(line, "secret-key-123", 1, true), `the code stays out of the output: {line}`)
		assert(string.find(line, "Admin (1) ran code on the", 1, true), `who ran it: {line}`)
		assert(string.find(line, `({#SECRET} characters)`, 1, true), `how long it was: {line}`)
	end
	assert(string.find(printed[1], "on the server", 1, true) and string.find(printed[2], "on the client", 1, true), "where")
end

-- The code only with LogSource, and nothing without LogToOutput
do
	local actions = install({ LogSource = true })
	table.clear(printed)
	actions.loadstring({}, { SECRET }, admin)
	assert(#printed == 1 and string.find(printed[1], SECRET, 1, true), "the code with LogSource")

	actions = install({ LogToOutput = false, LogSource = true })
	table.clear(printed)
	actions.loadstring({}, { SECRET }, admin)
	assert(#printed == 0, "nothing without LogToOutput")
end

-- Runtime errors name the line in the code, without Lumen's lines
do
	local actions = install({})
	table.clear(warned)
	actions.loadstring({}, { "local t = nil\nprint(t.x)" }, admin)
	task.wait()
	assert(#warned == 1, "the error is warned")
	assert(string.find(warned[1], '[string "NewDex"]:2: attempt to index nil', 1, true), warned[1])
	assert(not string.find(warned[1], "\n", 1, true), `one line, without a traceback: {warned[1]}`)
end

-- Saving under a new name doesn't replace a script that has it
do
	local actions = install({})
	assert(actions.savescript({}, { "Mine", "print(1)" }, admin) == true, "saved")
	local ok, problem = pcall(actions.savescript, {}, { "Mine", "print(2)", true }, admin)
	assert(not ok and string.find(tostring(problem), "already exists", 1, true), "a new script can't take the name")
	assert(actions.listscripts({}, {}, admin)[1].Source == "print(1)", "the old one is kept")
	assert(actions.savescript({}, { "Mine", "print(3)", false }, admin) == true, "the script itself can be saved")
	assert(actions.savescript({}, { "Mine", "print(4)" }, admin) == true, "and by clients that don't say")
	assert(actions.listscripts({}, {}, admin)[1].Source == "print(4)", "replaced")
	assert(actions.savescript({}, { "Other", "print(5)", true }, admin) == true, "a new name is fine")
	assert(#actions.listscripts({}, {}, admin) == 2, "two scripts")
end

print("Script server checks passed")
