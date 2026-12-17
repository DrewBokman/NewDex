--!strict
--!nolint DeprecatedApi
--[[
	Runs code for players with the CodeExecution feature, and keeps their saved scripts.

	Server code runs with Roblox's loadstring when it's available, and with the bundled Lumen
	compiler otherwise. Both understand modern Luau. Client code is compiled here into Lumen
	bytecode, so only permitted players get something runnable, and run by the client that asked.
]]

local MAX_SCRIPTS = 100
local MAX_SCRIPT_NAME = 60
local MAX_SCRIPT_SOURCE = 100000
local MAX_SAVED_SOURCE = 1000000 -- All of a player's scripts together
local MAX_CHECKED_SOURCE = 30000 -- Compiling longer code lags the server
local CHECK_INTERVAL = 0.2 -- Seconds between a player's syntax checks
local CHUNK_NAME = "NewDex"

-- What it reads of Config.CodeExecution (see log)
export type Options = { ServerCompiler: string?, LogToOutput: boolean?, LogSource: boolean? }

-- What it uses of the bundled Lumen compiler: calling it compiles source to run with env
export type Lumen = typeof(setmetatable(
	{} :: {
		toBytecode: (source: string, chunkName: string?) -> (string?, string?),
		compile: (source: string, chunkName: string?) -> (any, string?),
	},
	{} :: { __call: (any, source: string, env: { [any]: any }, chunkName: string?) -> (((...any) -> ...any)?, string?) }
))

-- A saved script
export type Script = { Name: string, Source: string }

--- See install
export type Context = {
	Config: { CodeExecution: Options? },
	Permissions: { Allows: (self: any, player: Player, feature: string) -> boolean },
	Actions: { [string]: (session: any, args: { any }, player: Player) -> any },
	Lumen: Lumen,
	Printed: { install: (env: { [any]: any }) -> () }?,
}

local CodeExecution = {}

-- Errors look like [string "NewDex"]:5: Expected '=' near 'x', or NewDex:5: ...
local function parseError(problem: string): (number, string)
	local cleaned = problem
	local line, message = string.match(cleaned, "%]:(%d+): ([^\n]+)")
	if not line then
		line, message = string.match(cleaned, ":(%d+): ([^\n]+)")
	end
	return tonumber(line) or 1, message or string.match(cleaned, "^[^\n]*") or "Invalid code."
end

--- Whether Roblox's loadstring works here (ServerScriptService.LoadStringEnabled)
local function nativeAvailable(): boolean
	local ok, compiled = pcall(loadstring :: any, "return true")
	return ok and type(compiled) == "function"
end

--- context: Config (the whole config), Permissions, Actions (to add to), Lumen (the module) and
--- Printed (Core.Printed, optional).
function CodeExecution.install(context: Context): { UsesNative: boolean, Forget: (player: Player) -> () }
	local config, permissions, actions = context.Config, context.Permissions, context.Actions
	-- ServerCompiler, LogToOutput and LogSource (see log)
	local options: Options = config.CodeExecution or {}
	local savedScripts: { [Player]: { Script } } = {} -- By player, until they leave
	local lastChecks: { [Player]: number } = {}

	local useNative = false
	if options.ServerCompiler == "Native" then
		useNative = true
	elseif options.ServerCompiler ~= "Bundled" then
		useNative = nativeAvailable()
	end

	local Lumen = context.Lumen
	local Printed = context.Printed

	--- The globals code runs with: the usual ones, and owner, the player who ran it
	local function makeEnv(player: Player): { [any]: any }
		local globals: any = getfenv(0)
		local env: { [any]: any } = { owner = player }
		-- Instances print as their paths, which the console links to
		if Printed then
			Printed.install(env)
		end
		return setmetatable(env :: any, {
			__index = function(_, name: any): any
				if name ~= "script" then
					return globals[name]
				end
				return nil
			end,
		})
	end

	--- Errors if they can't run code or it's too long
	local function checkAllowed(player: Player, source: any)
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		assert(type(source) == "string" and #source <= MAX_SCRIPT_SOURCE, "Missing or too long code.")
	end

	--[[
		Prints who ran code, where, and how long it was to the server output, unless LogToOutput is off.
		Every player with Dex can read that output, including ranks that can't run code, so the code itself
		is only printed when LogSource is on.
	]]
	local function log(player: Player, where: string, source: string)
		if options.LogToOutput == false then
			return
		elseif options.LogSource == true then
			print(`[NewDex] {player.Name} ({player.UserId}) ran code on the {where}:\n{source}`)
		else
			print(`[NewDex] {player.Name} ({player.UserId}) ran code on the {where} ({#source} characters)`)
		end
	end

	-- Returns the compiled code, or why it didn't compile
	local function compileForServer(source: string, player: Player): (((...any) -> ...any)?, string?)
		if useNative then
			local compiled, problem = loadstring(source, CHUNK_NAME)
			if compiled then
				setfenv(compiled, makeEnv(player))
			end
			return compiled, problem
		end
		return Lumen(source, makeEnv(player), CHUNK_NAME)
	end

	--- Returns an array of { Name, Source }
	local function getScripts(player: Player): { Script }
		local list = savedScripts[player]
		if not list then
			list = {}
			savedScripts[player] = list
		end
		return list
	end

	--- Trims the name, errors if it's invalid
	local function checkName(name: any): string
		assert(type(name) == "string", "The name must be text.")
		local trimmed = string.match(name, "^%s*(.-)%s*$") or ""
		assert(trimmed ~= "", "The name can't be empty.")
		assert(#trimmed <= MAX_SCRIPT_NAME, `The name can't be longer than {MAX_SCRIPT_NAME} characters.`)
		assert(not string.find(trimmed, "%c"), "The name can't contain control characters.")
		return trimmed
	end

	local function findScript(list: { Script }, name: string): number?
		for index, entry in list do
			if entry.Name == name then
				return index
			end
		end
		return nil
	end

	function actions.loadstring(_session, args: { any }, player: Player)
		local source = args[1]
		checkAllowed(player, source)
		local compiled, problem = compileForServer(source, player)
		if not compiled then
			local line, message = parseError(tostring(problem))
			error(`Line {line}: {message}`, 0)
		end
		log(player, "server", source)
		-- Lumen's errors already name the line in the code, and a traceback would only list Lumen's own lines
		local handler = if useNative then debug.traceback else tostring
		task.spawn(function()
			local ok, failure = xpcall(compiled, handler :: any)
			if not ok then
				warn(`[NewDex] Code from {player.Name} errored: {failure}`)
			end
		end)
		return true
	end

	--- Returns Lumen bytecode for the client to run
	function actions.loadstringclient(_session, args: { any }, player: Player)
		local source = args[1]
		checkAllowed(player, source)
		local bytecode, problem = Lumen.toBytecode(source, CHUNK_NAME)
		if type(bytecode) ~= "string" then
			local line, message = parseError(tostring(problem))
			error(`Line {line}: {message}`, 0)
		end
		log(player, "client", source)
		return bytecode
	end

	--- Compiles without running. Returns nil if there's no syntax error.
	function actions.checksyntax(_session, args: { any }, player: Player): { [string]: any }?
		local source = args[1]
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		assert(type(source) == "string" and #source <= MAX_CHECKED_SOURCE, "Invalid code.")

		local last = lastChecks[player]
		if last and os.clock() - last < CHECK_INTERVAL then
			return { Throttled = true }
		end
		lastChecks[player] = os.clock()

		local compiled: any, problem: any
		if useNative then
			compiled, problem = loadstring(source, CHUNK_NAME)
		else
			compiled, problem = Lumen.compile(source, CHUNK_NAME)
		end
		if compiled or type(problem) ~= "string" then
			return nil
		end
		local line, message = parseError(problem)
		return { Line = line, Message = message }
	end

	function actions.listscripts(_session, _args, player: Player)
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		return getScripts(player)
	end

	--- args: name, source, and isNew, true when the script is saved under a new name, so that a script
	--- that already has the name isn't replaced. Without it, a script with the name is replaced.
	function actions.savescript(_session, args: { any }, player: Player)
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		local name, source = checkName(args[1]), args[2]
		assert(type(source) == "string", "The script must be text.")
		assert(#source <= MAX_SCRIPT_SOURCE, `Scripts can't be longer than {MAX_SCRIPT_SOURCE} characters.`)

		local list = getScripts(player)
		local index = findScript(list, name)
		assert(not (index and args[3] == true), "A script with that name already exists.")
		local total = #source
		for position, entry in list do
			if position ~= index then
				total += #entry.Source
			end
		end
		assert(total <= MAX_SAVED_SOURCE, "There isn't room for this script. Delete scripts you don't need.")
		assert(index or #list < MAX_SCRIPTS, `You can't save more than {MAX_SCRIPTS} scripts.`)

		list[index or #list + 1] = { Name = name, Source = source }
		return true
	end

	function actions.renamescript(_session, args: { any }, player: Player)
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		local name, newName = checkName(args[1]), checkName(args[2])
		local list = getScripts(player)
		local index = assert(findScript(list, name), "That script doesn't exist.")
		assert(name == newName or not findScript(list, newName), "A script with that name already exists.")
		list[index] = { Name = newName, Source = list[index].Source }
		return true
	end

	function actions.deletescript(_session, args: { any }, player: Player)
		assert(permissions:Allows(player, "CodeExecution"), "You don't have permission to run code.")
		local list = getScripts(player)
		local index = findScript(list, checkName(args[1]))
		if index then
			table.remove(list, index)
		end
		return true
	end

	return {
		UsesNative = useNative,
		--- Call when a player leaves
		Forget = function(player: Player)
			savedScripts[player] = nil
			lastChecks[player] = nil
		end,
	}
end

CodeExecution.parseError = parseError

return CodeExecution
