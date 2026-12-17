--[[
	NewDex for Adonis

	Replaces Adonis's Dex with NewDex. Put this ModuleScript in Adonis_Loader > Config > Plugins.

	- :dex opens NewDex. It keeps the name, aliases and admin level of Adonis's own Dex command, so
	  a change to it in Adonis's Permissions setting still applies.
	- Admin levels decide what players get in NewDex (see Ranks below), and follow level changes.
	- :undex <player> closes Dex for players below your level, and :clearguis closes it too.
	- Players can only remove players whose admin level is lower than theirs, as with Adonis's Dex.
	- Code run with NewDex is written to Adonis's command logs.
	- Variables.NewDex works like Adonis's own: config plugins can add server actions to
	  Variables.NewDex.Actions and give Dex with Variables.NewDex.GiveDexToPlayer(player).

	Staying up to date: with ModuleId set, every new server loads the newest published NewDex. The
	copy bundled with this plugin is used when ModuleId is 0 or the published one can't be loaded.

	https://github.com/DrewBokman/NewDex
]]

local SETTINGS = {
	-- The published NewDex MainModule on Roblox. Each new server loads its latest version. 0 uses
	-- only the copy bundled with this plugin, which changes when you update the plugin.
	ModuleId = 0,

	-- The NewDex rank for each Adonis admin level: a player gets the highest rank whose Level they
	-- reach. NewDex rank 1 opens Dex, 2 adds the Remote Spy and 3 adds running code (see Features).
	Ranks = {
		{ Level = 300, Rank = 2 }, -- Head admins: Dex and the Remote Spy, like Adonis's own Dex
		{ Level = 900, Rank = 3 }, -- Creators: also running code
	},

	-- The admin level for :dex and :undex. nil keeps Adonis's level for :dex (300, HeadAdmins,
	-- unless your Permissions setting changes it).
	CommandLevel = nil,

	-- Changes to NewDex's Config (see https://drewbokman.github.io/NewDex/Setup/). Ranks come from
	-- Adonis, so NewDex's own ways to give them (Users, Groups, the owner, Studio and chat
	-- commands) are off unless you set them here.
	NewDex = {
		Features = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 },
		CodeExecution = { LogToOutput = true, LogSource = false },
	},

	-- Write a line to Adonis's script logs when a newer NewDex release is out than this server
	-- runs. Needs HTTP requests to be allowed.
	CheckForUpdates = true,
}

local RELEASES_URL = "https://api.github.com/repos/DrewBokman/NewDex/releases/latest"
local DEX_ALIASES = { "dex", "dexexplorer", "newdex", "dexnew", "dexnewexplorer" }
local MAX_LOGGED_SOURCE = 1000 -- Characters of code kept in Adonis's logs

--- Whether version a ("1.2.0") is newer than version b
local function isNewer(a: string, b: string): boolean
	local partsA, partsB = string.split(a, "."), string.split(b, ".")
	for index = 1, math.max(#partsA, #partsB) do
		local x, y = tonumber(partsA[index]) or 0, tonumber(partsB[index]) or 0
		if x ~= y then
			return x > y
		end
	end
	return false
end

return function(Vargs, GetEnv)
	local server, service = Vargs.Server, Vargs.Service
	local Admin, Commands, Functions = server.Admin, server.Commands, server.Functions
	local Logs, Settings, Variables = server.Logs, server.Settings, server.Variables

	local function log(category: string, text: string, desc: string?, player: Player?)
		Logs:AddLog(category, { Text = text, Desc = desc or text, Player = player })
	end

	local function levelOf(player: Player): number
		local ok, level = pcall(Admin.GetLevel, player)
		return if ok then tonumber(level) or 0 else 0
	end

	local function rankFor(level: number): number?
		local best = nil
		for _, rule in SETTINGS.Ranks do
			if level >= rule.Level and (best == nil or rule.Rank > best) then
				best = rule.Rank
			end
		end
		return best
	end

	-- The published module, or the bundled copy if that can't be loaded
	local loadNewDex, source
	if type(SETTINGS.ModuleId) == "number" and SETTINGS.ModuleId > 0 then
		local ok, result = pcall(require, SETTINGS.ModuleId)
		if ok and type(result) == "function" then
			loadNewDex, source = result, `asset {SETTINGS.ModuleId}`
		else
			log("Errors", `NewDex asset {SETTINGS.ModuleId} couldn't be loaded, using the bundled copy`, tostring(result))
		end
	end
	if not loadNewDex then
		local bundled = script:FindFirstChild("MainModule")
		if not bundled then
			log("Errors", "NewDex couldn't be loaded: ModuleId isn't set and the bundled MainModule is missing")
			return
		end
		loadNewDex, source = require(bundled), "the bundled copy"
	end

	local overrides = {
		Users = {},
		Groups = {},
		OwnerRank = false,
		StudioRank = false,
		ChatCommands = {},
		GiveOnJoin = false,
		-- Like Adonis's own Dex, using its remotes without being given Dex kicks the player
		KickUnauthorized = true,
		GetRank = function(player: Player)
			return rankFor(levelOf(player))
		end,
	}
	for key, value in SETTINGS.NewDex do
		overrides[key] = value
	end
	local NewDex = loadNewDex(overrides)
	log("Script", `NewDex {NewDex.Version} loaded from {source}`)

	local features = SETTINGS.NewDex.Features
	local dexRank = if features and features.Dex ~= nil then features.Dex else 1

	--- Gives Dex to a player Adonis lets use it, with at least the rank that opens it
	local function give(player: Player)
		if dexRank == false then
			error("Dex is turned off in this game's NewDex settings.", 0)
		end
		NewDex.SetRank(player, math.max(rankFor(levelOf(player)) or 0, dexRank))
		if not NewDex.Give(player) then
			error("NewDex couldn't be opened for you.", 0)
		end
	end

	-- Admin levels can change during the game, and aren't always known yet when players join
	service.Events.PlayerAdminChanged:Connect(function(player: Player, new)
		NewDex.SetRank(player, rankFor(tonumber(new and new.Level) or 0))
	end)

	-- Replaces Adonis's Dex command. Its level carries over, so Permissions overrides still apply.
	local previous = Commands.DexExplorerNew
	local commandLevel = SETTINGS.CommandLevel or (previous and previous.AdminLevel) or 300
	Commands.DexExplorerNew = {
		Prefix = Settings.Prefix,
		Commands = if previous and previous.Commands then previous.Commands else DEX_ALIASES,
		Args = {},
		Description = "Opens NewDex: the explorer and properties, plus the Remote Spy and running code if your admin level allows them",
		Category = if previous then previous.Category else nil,
		AdminLevel = commandLevel,
		Function = function(player: Player)
			give(player)
		end,
	}

	Commands.NewDexClose = {
		Prefix = Settings.Prefix,
		Commands = { "undex", "closedex", "removedex" },
		Args = { "player" },
		Description = "Closes NewDex for the target player(s), if their admin level is lower than yours",
		Category = if previous then previous.Category else nil,
		AdminLevel = commandLevel,
		Function = function(player: Player, args)
			local level = levelOf(player)
			for _, target in service.GetPlayers(player, args[1]) do
				if target ~= player and levelOf(target) >= level then
					Functions.Hint(`You can't close Dex for {target.Name}, their admin level isn't lower than yours`, { player })
				else
					NewDex.Revoke(target, if target == player then nil else "An admin closed your Dex.")
				end
			end
		end,
	}

	-- :clearguis removes Adonis's old Dex by name on the client. NewDex is closed properly instead.
	local clearGuis = Commands.ClearGUIs
	if clearGuis and type(clearGuis.Function) == "function" then
		local clear = clearGuis.Function
		clearGuis.Function = function(player: Player, args, ...)
			local result = clear(player, args, ...)
			for _, target in service.GetPlayers(player, args[1]) do
				NewDex.Revoke(target)
			end
			return result
		end
	end

	-- Removing a player goes by Adonis admin levels, as it did in Adonis's Dex
	local destroy = NewDex.Actions.destroy
	NewDex.Actions.destroy = function(session, args, player: Player)
		local target = args[1]
		if typeof(target) == "Instance" and target:IsA("Player") then
			if target == player or levelOf(target) >= levelOf(player) then
				error(
					`You can't remove {target.DisplayName} (@{target.Name}), their admin level isn't lower than yours.`,
					0
				)
			end
			log("Commands", `{player.Name}: removed player {target.Name} with Dex`, nil, player)
			target:Destroy()
			return true
		end
		return destroy(session, args, player)
	end

	-- Code run with Dex goes to Adonis's command logs, like :s does
	for action, where in { loadstring = "the server", loadstringclient = "their client" } do
		local run = NewDex.Actions[action]
		if run then
			NewDex.Actions[action] = function(session, args, player: Player)
				local result = run(session, args, player)
				local code = tostring(args[1])
				if #code > MAX_LOGGED_SOURCE then
					code = `{string.sub(code, 1, MAX_LOGGED_SOURCE)}... ({#code} characters)`
				end
				log("Commands", `{player.Name}: ran code on {where} with Dex`, code, player)
				return result
			end
		end
	end

	-- Like Adonis's own Variables.NewDex, for config plugins
	local root = game:GetService("ServerScriptService"):FindFirstChild("NewDex")
	Variables.NewDex = {
		Api = NewDex,
		Version = NewDex.Version,
		--- Server actions, called as action(session, args, player). session.Clipboard is kept.
		Actions = NewDex.Actions,
		--- The Dex_Client copied to players. Client extensions go in main_NewDex.Extensions.
		newDex_main = root and root:FindFirstChild("Dex_Client"),
		GiveDexToPlayer = function(player: Player)
			give(player)
		end,
		--- Whether a player's admin level lets them use Dex
		Authorized = setmetatable({}, {
			__index = function(_, player)
				if typeof(player) == "Instance" and player:IsA("Player") and NewDex.Allows(player, "Dex") then
					return { Clipboard = {} }
				end
				return nil
			end,
		}),
		MakeEvent = function() end, -- NewDex makes its remotes when it loads
	}

	if SETTINGS.CheckForUpdates then
		task.spawn(function()
			local HttpService = game:GetService("HttpService")
			local ok, body = pcall(HttpService.GetAsync, HttpService, RELEASES_URL)
			if not ok then
				return -- HTTP requests are off, or GitHub couldn't be reached
			end
			local decoded, release = pcall(HttpService.JSONDecode, HttpService, body)
			local latest = decoded and type(release) == "table" and string.match(tostring(release.tag_name), "^v?([%d%.]+)$")
			if latest and isNewer(latest, NewDex.Version) then
				local how = if SETTINGS.ModuleId > 0
					then "New servers load it once the published module is updated."
					else "Update the Server-NewDex plugin, or set its ModuleId, to get it."
				log("Script", `NewDex {latest} is out, this server runs {NewDex.Version}. {how}`)
			end
		end)
	end
end
