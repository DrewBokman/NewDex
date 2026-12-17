-- Run with `lune run tests/AdonisPlugin.spec.luau` from the repository root.
-- Runs the Server-NewDex Adonis plugin with a fake Adonis and a fake NewDex, and checks that it
-- loads NewDex with ranks from admin levels, replaces :dex, keeps Adonis's level rules for closing
-- Dex and removing players, logs code runs, and fills in Variables.NewDex.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")

local PLUGIN = "adonis/Server-NewDex.luau"

--- A fake player
local function player(name: string)
	local self = { ClassName = "Player", Name = name, DisplayName = name, Destroyed = false }
	function self:IsA(class)
		return class == "Player" or class == "Instance"
	end
	function self:Destroy()
		self.Destroyed = true
	end
	return self
end

--- typeof that knows the fakes are instances
local function fakeTypeof(value)
	if type(value) == "table" and value.ClassName then
		return "Instance"
	end
	return typeof(value)
end

--[[
	Runs the plugin. options:
	- Source: changes to the plugin's source, as { [old] = new }
	- Asset: what require(ModuleId) does: "fail", or nil to give the published loader
	- Release: the tag of the latest GitHub release, or nil if HTTP requests are off
]]
local function run(options)
	options = options or {}
	local world = {
		Logs = {},
		Hints = {},
		Calls = {},
		Levels = {},
		Overrides = nil,
		Loaded = nil,
		Cleared = 0,
	}
	local function call(name, ...)
		table.insert(world.Calls, { name, ... })
	end

	-- NewDex's API
	local api = { Version = "1.1.0", Actions = {} }
	function api.SetRank(target, rank)
		call("SetRank", target, rank)
	end
	function api.Give(target)
		call("Give", target)
		return true
	end
	function api.Revoke(target, reason)
		call("Revoke", target, reason)
	end
	function api.Allows(target, feature)
		return feature == "Dex" and (world.Levels[target] or 0) >= 300
	end
	function api.Actions.destroy(_, args)
		call("destroy", args[1])
		return true
	end
	function api.Actions.loadstring(_, args)
		call("loadstring", args[1])
		return true
	end
	world.Api = api

	local function loader(from)
		return function(overrides)
			world.Overrides, world.Loaded = overrides, from
			return api
		end
	end
	local bundled = { Name = "MainModule" }

	-- Adonis
	local changed = {}
	local commands = {
		DexExplorerNew = { AdminLevel = 100, Commands = { "dex", "explore" }, Category = "Developer" },
		ClearGUIs = {
			Function = function()
				world.Cleared += 1
			end,
		},
	}
	local targets = {}
	world.Commands = commands
	world.Targets = targets
	world.Changed = changed
	local Vargs = {
		Server = {
			Admin = {
				GetLevel = function(target)
					return world.Levels[target] or 0
				end,
			},
			Commands = commands,
			Functions = {
				Hint = function(message, players)
					table.insert(world.Hints, { message, players[1] })
				end,
			},
			Logs = {
				AddLog = function(_, category, entry)
					table.insert(world.Logs, { Category = category, Text = entry.Text, Desc = entry.Desc })
				end,
			},
			Settings = { Prefix = ":" },
			Variables = {},
		},
		Service = {
			Events = {
				PlayerAdminChanged = {
					Connect = function(_, handler)
						table.insert(changed, handler)
					end,
				},
			},
			GetPlayers = function(_, argument)
				return targets[argument] or {}
			end,
		},
	}
	world.Variables = Vargs.Server.Variables

	local source = fs.readFile(PLUGIN)
	for old, new in options.Source or {} do
		local start, finish = string.find(source, old, 1, true)
		assert(start, `the plugin has no {old}`)
		source = string.sub(source, 1, start - 1) .. new .. string.sub(source, finish + 1)
	end
	local plugin = luau.load(source, {
		debugName = PLUGIN,
		environment = {
			task = task,
			typeof = fakeTypeof,
			script = {
				FindFirstChild = function(_, name)
					return if name == "MainModule" then bundled else nil
				end,
			},
			require = function(target)
				if target == bundled then
					return loader("bundled")
				elseif type(target) == "number" then
					if options.Asset == "fail" then
						error("asset is not trusted")
					end
					return loader("asset")
				end
				error(`unexpected require {target}`)
			end,
			game = {
				GetService = function(_, name)
					if name == "HttpService" then
						return {
							GetAsync = function()
								if not options.Release then
									error("Http requests are not enabled")
								end
								return options.Release
							end,
							JSONDecode = function(_, body)
								return { tag_name = body }
							end,
						}
					end
					return {
						FindFirstChild = function()
							return nil
						end,
					}
				end,
			},
		},
	})()
	plugin(Vargs, function() end)
	task.wait() -- The update check runs in its own thread
	return world
end

local function hasLog(world, category: string, pattern: string): boolean
	for _, entry in world.Logs do
		if entry.Category == category and string.find(entry.Text, pattern) then
			return true
		end
	end
	return false
end

local function lastCall(world, name: string)
	for index = #world.Calls, 1, -1 do
		if world.Calls[index][1] == name then
			return world.Calls[index]
		end
	end
	return nil
end

-- Without a ModuleId, the bundled copy is loaded, with ranks from Adonis and NewDex's own ways off
do
	local world = run()
	assert(world.Loaded == "bundled", "the bundled copy is used")
	assert(hasLog(world, "Script", "NewDex 1.1.0 loaded from the bundled copy"), "and that's logged")
	local overrides = world.Overrides
	assert(#overrides.ChatCommands == 0 and next(overrides.Users) == nil, "chat commands and Users are off")
	assert(overrides.OwnerRank == false and overrides.StudioRank == false, "and so are the owner and Studio ranks")
	assert(overrides.KickUnauthorized == true, "unauthorized use kicks, like Adonis's Dex")
	assert(overrides.Features.CodeExecution == 3, "NewDex settings from the plugin are passed on")

	local admin, head, creator = player("Admin"), player("Head"), player("Creator")
	world.Levels[admin], world.Levels[head], world.Levels[creator] = 100, 300, 900
	assert(overrides.GetRank(admin) == nil, "level 100 has no rank by default")
	assert(overrides.GetRank(head) == 2, "head admins get Dex and the Remote Spy")
	assert(overrides.GetRank(creator) == 3, "creators can also run code")
end

-- A published module is used when ModuleId is set, and the bundled copy if it can't be loaded
do
	local world = run({ Source = { ["ModuleId = 0,"] = "ModuleId = 123," } })
	assert(world.Loaded == "asset" and hasLog(world, "Script", "from asset 123"), "the published module is loaded")

	local failed = run({ Source = { ["ModuleId = 0,"] = "ModuleId = 123," }, Asset = "fail" })
	assert(failed.Loaded == "bundled", "the bundled copy is used when it can't be")
	assert(hasLog(failed, "Errors", "couldn't be loaded"), "and the failure is logged")
end

-- :dex replaces Adonis's command, keeping its level and aliases, and gives at least the rank for Dex
do
	local world = run()
	local dex = world.Commands.DexExplorerNew
	assert(dex.AdminLevel == 100, "the level set in Adonis carries over")
	assert(dex.Commands[2] == "explore" and dex.Category == "Developer", "so do the aliases and category")

	local moderator = player("Moderator")
	world.Levels[moderator] = 100
	dex.Function(moderator, {})
	local setRank = lastCall(world, "SetRank")
	assert(setRank[2] == moderator and setRank[3] == 1, "a player Adonis lets use :dex gets at least rank 1")
	assert(lastCall(world, "Give")[2] == moderator, "and is given Dex")

	local creator = player("Creator")
	world.Levels[creator] = 900
	dex.Function(creator, {})
	assert(lastCall(world, "SetRank")[3] == 3, "a creator gets rank 3")

	assert(world.Commands.NewDexClose.AdminLevel == 100, ":undex has the same level")
end

-- Rank follows admin level changes
do
	local world = run()
	local someone = player("Someone")
	world.Changed[1](someone, { Level = 300 }, { Level = 0 })
	assert(lastCall(world, "SetRank")[3] == 2, "promoted to head admin, rank 2")
	world.Changed[1](someone, { Level = 0 }, { Level = 300 })
	local call = lastCall(world, "SetRank")
	assert(call[2] == someone and call[3] == nil, "demoted, no rank")
end

-- :undex closes Dex for players below your level, and :clearguis closes it too
do
	local world = run()
	local admin, lower, equal = player("Admin"), player("Lower"), player("Equal")
	world.Levels[admin], world.Levels[lower], world.Levels[equal] = 300, 100, 300
	world.Targets.others = { lower, equal }
	world.Commands.NewDexClose.Function(admin, { "others" })
	local revoked = {}
	for _, call in world.Calls do
		if call[1] == "Revoke" then
			revoked[call[2]] = call[3]
		end
	end
	assert(revoked[lower] == "An admin closed your Dex.", "a lower level player's Dex is closed, and they're told why")
	assert(revoked[equal] == nil, "an equal level player's isn't")
	assert(world.Hints[1] and world.Hints[1][2] == admin, "and the admin is told")

	table.clear(world.Calls)
	world.Commands.ClearGUIs.Function(admin, { "others" })
	assert(world.Cleared == 1, ":clearguis still clears Adonis's guis")
	assert(#world.Calls == 2 and world.Calls[1][1] == "Revoke", "and closes NewDex for the targets")
end

-- Removing players goes by admin level, other instances go to NewDex
do
	local world = run()
	local admin, lower, higher = player("Admin"), player("Lower"), player("Higher")
	world.Levels[admin], world.Levels[lower], world.Levels[higher] = 300, 100, 900
	local destroy = world.Api.Actions.destroy
	local ok, problem = pcall(destroy, {}, { higher }, admin)
	assert(not ok and string.find(problem, "admin level isn't lower"), "a higher level player can't be removed")
	assert(not higher.Destroyed, "and isn't")
	ok = pcall(destroy, {}, { admin }, admin)
	assert(not ok, "nor can you remove yourself")
	assert(destroy({}, { lower }, admin) == true and lower.Destroyed, "a lower level player can")
	assert(hasLog(world, "Commands", "removed player Lower"), "which is logged")
	local part = { ClassName = "Part", IsA = function()
		return false
	end }
	destroy({}, { part }, admin)
	assert(lastCall(world, "destroy")[2] == part, "other instances go to NewDex's own action")
end

-- Code run with Dex is written to Adonis's command logs
do
	local world = run()
	local creator = player("Creator")
	world.Api.Actions.loadstring({}, { "print('hi')" }, creator)
	assert(lastCall(world, "loadstring")[2] == "print('hi')", "the code still runs")
	local found = false
	for _, entry in world.Logs do
		if entry.Category == "Commands" and string.find(entry.Text, "ran code on the server") then
			found = entry.Desc == "print('hi')"
		end
	end
	assert(found, "and is logged with the code")
end

-- Variables.NewDex works like Adonis's own
do
	local world = run()
	local NewDex = world.Variables.NewDex
	assert(NewDex.Actions == world.Api.Actions and NewDex.Api == world.Api, "actions and the API are shared")
	local head, nobody = player("Head"), player("Nobody")
	world.Levels[head] = 300
	assert(NewDex.Authorized[head] ~= nil and NewDex.Authorized[nobody] == nil, "Authorized follows access")
	NewDex.GiveDexToPlayer(head)
	assert(lastCall(world, "Give")[2] == head, "GiveDexToPlayer gives Dex")
end

-- A newer release is logged, a current one isn't, and HTTP being off is fine
do
	local newer = run({ Release = "v1.2.0" })
	assert(hasLog(newer, "Script", "NewDex 1.2.0 is out"), "a newer release is logged")
	local current = run({ Release = "v1.1.0" })
	assert(not hasLog(current, "Script", "is out"), "the current one isn't")
	local offline = run()
	assert(not hasLog(offline, "Errors", "."), "no HTTP isn't an error")
end

print("AdonisPlugin: ok")
