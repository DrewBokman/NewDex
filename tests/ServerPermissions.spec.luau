--!strict
-- Checks that group rules only give ranks to members of the group.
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

-- MinRank 0 or below would match everyone, as players outside the group have role rank 0
local permissions = Permissions.new({
	Groups = {
		{ GroupId = 7, MinRank = 0, Rank = 3 },
		{ GroupId = 666, MinRank = -5, Rank = 2 },
	},
	Features = FEATURES,
}, LIVE_USER_GAME)
assert(permissions:Compute(player(1)) == nil, "players outside the group don't match MinRank 0")
assert(permissions:Compute(player(2, { [7] = 1 })) == 3, "members match MinRank 0")
assert(permissions:Compute(player(3, { [666] = 10 })) == nil, "failed lookups don't match a low MinRank")
assert(#warnings == 2, `each rule with a low MinRank is warned about, got {#warnings} warnings`)
assert(string.find(warnings[1], "group 7", 1, true) or string.find(warnings[2], "group 7", 1, true), "the warning names the group")
permissions:Compute(player(4))
assert(#warnings == 2, "and only once")

-- A MinRank that isn't a number matches nobody, rather than every member
local typo = Permissions.new({ Groups = { { GroupId = 11, MinRank = "250", Rank = 3 } }, Features = FEATURES }, LIVE_USER_GAME)
assert(typo:Compute(player(9, { [11] = 255 })) == nil, "a MinRank that isn't a number matches nobody")
assert(#warnings == 3 and string.find(warnings[3], "isn't a number", 1, true), "and is warned about")
table.remove(warnings)

-- Rules without MinRank, or with a valid one, aren't warned about
local fine = Permissions.new({
	Groups = { { GroupId = 8, Rank = 1 }, { GroupId = 9, MinRank = 1, Rank = 2 }, { GroupId = 10, MinRank = 200, Rank = 3 } },
	Features = FEATURES,
}, LIVE_USER_GAME)
assert(fine:Compute(player(5, { [8] = 1 })) == 1, "MinRank defaults to members")
assert(fine:Compute(player(6, { [10] = 199 })) == nil, "below MinRank")
assert(fine:Compute(player(7, { [9] = 1, [10] = 200 })) == 3, "the highest rule wins")
assert(fine:Compute(player(8)) == nil, "no group, no rank")
assert(#warnings == 2, "valid rules aren't warned about")

print("ServerPermissions: ok")
