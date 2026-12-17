--!strict
-- Checks how ranks come from the config and decide which features a player has.
local Helpers = require("./Helpers")

local warnings = {}
local Permissions = Helpers.load("src/Server/Permissions.luau", {
	warn = function(message)
		table.insert(warnings, message)
	end,
})

local function player(userId: number, groups: { [number]: number }?): any
	return {
		Name = `Player{userId}`,
		UserId = userId,
		GetRankInGroup = function(_, groupId)
			if groupId == 666 then
				error("group service is down")
			end
			return (groups or {})[groupId] or 0
		end,
	}
end

local FEATURES = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 }
local LIVE_USER_GAME = { IsStudio = false, CreatorType = "User", CreatorId = 1 }

-- Users, the owner and Studio
local permissions = Permissions.new({ Users = { [10] = 2 }, OwnerRank = 3, StudioRank = 1, Features = FEATURES }, LIVE_USER_GAME)
assert(permissions:Compute(player(10)) == 2, "listed user")
assert(permissions:Compute(player(1)) == 3, "owner")
assert(permissions:Compute(player(99)) == nil, "nobody else has a rank")
-- Usernames, in any case, next to user ids
local named = Permissions.new({ Users = { player10 = 1, PLAYER11 = 2, [11] = 1, Other = 3 }, Features = FEATURES }, LIVE_USER_GAME)
assert(named:Compute(player(10)) == 1, "a username gives its rank")
assert(named:Compute(player(11)) == 2, "in any case, and the higher of name and id wins")
assert(named:Compute(player(12)) == nil, "other names don't match")
local studio = Permissions.new({ StudioRank = 1, Features = FEATURES }, { IsStudio = true, CreatorType = "User", CreatorId = 1 })
assert(studio:Compute(player(99)) == 1, "everyone in Studio")

-- The highest rule wins, and broken group lookups count as no role
local groupGame = { IsStudio = false, CreatorType = "Group", CreatorId = 500 }
local groups = Permissions.new({
	Users = { [20] = 1 },
	OwnerRank = 3,
	Groups = {
		{ GroupId = 7, MinRank = 100, Rank = 2 },
		{ GroupId = 666, MinRank = 1, Rank = 5 },
		{ GroupId = 8, Rank = 1 },
	},
	Features = FEATURES,
}, groupGame)
assert(groups:Compute(player(20, { [7] = 150 })) == 2, "group rule beats a lower user rank")
assert(groups:Compute(player(21, { [7] = 50 })) == nil, "below MinRank")
assert(groups:Compute(player(22, { [8] = 1 })) == 1, "MinRank defaults to members")
assert(groups:Compute(player(23, { [500] = 255 })) == 3, "group owner")
assert(groups:Compute(player(24, { [500] = 254 })) == nil, "only the group's owner role")

-- GetRank adds to the rules and failures are reported, not raised
local custom = Permissions.new({
	Users = { [30] = 3 },
	GetRank = function(target)
		if target.UserId == 31 then
			error("oops")
		end
		return if target.UserId == 32 then 2 else 1
	end,
	Features = FEATURES,
}, LIVE_USER_GAME)
assert(custom:Compute(player(30)) == 3, "GetRank can't lower a rank")
assert(custom:Compute(player(32)) == 2, "GetRank gives a rank")
assert(custom:Compute(player(31)) == nil and #warnings == 1, "GetRank errors are warned")

-- Features, overrides and forgetting
local features = Permissions.new({ Users = { [40] = 2 }, Features = { Dex = 1, RemoteSpy = 2, CodeExecution = false } }, LIVE_USER_GAME)
local p = player(40)
features:Load(p)
assert(features:Allows(p, "Dex") and features:Allows(p, "RemoteSpy"), "rank 2 has Dex and the spy")
assert(not features:Allows(p, "CodeExecution") and not features:IsEnabled("CodeExecution"), "false turns a feature off")
assert(not features:Allows(p, "Unknown"), "unknown features are refused")
features:SetOverride(p, 1)
assert(features:GetRank(p) == 1 and not features:Allows(p, "RemoteSpy"), "an override replaces the rank")
features:SetOverride(p, nil)
assert(features:GetRank(p) == 2, "removing the override goes back to the config")
features:Forget(p)
assert(features:GetRank(p) == nil and not features:Allows(p, "Dex"), "forgotten players have no rank")

print("Permission checks passed")
