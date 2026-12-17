--!strict
--[[
	Works out players' ranks from the config, and whether a rank allows a feature.

	Kept free of services so it can be tested outside Roblox: the place's details are passed in.
]]

export type Place = {
	IsStudio: boolean,
	CreatorType: string, -- "User" or "Group"
	CreatorId: number,
}

-- A rule of Config.Groups: members at MinRank or above in the group get Rank
type GroupRule = { GroupId: any, MinRank: any, Rank: any }

--[[
	What it reads of Config. It's written by hand, so values are checked before they're used.
]]
export type Config = {
	Users: any,
	Groups: any,
	OwnerRank: any,
	StudioRank: any,
	GetRank: any,
	Features: { [string]: any }?,
}

local Permissions = {}
Permissions.__index = Permissions

type Data = {
	_config: Config,
	_place: Place,
	_ranks: { [Player]: number? }, -- Worked out when they join
	_overrides: { [Player]: number? }, -- Set at run time
	_warned: { [GroupRule]: boolean }, -- Group rules whose MinRank was too low, warned about once
}
type Self = typeof(setmetatable({} :: Data, Permissions))

-- What it offers. A plain table type, so modules can describe the part they use.
export type Permissions = {
	Compute: (self: Permissions, player: Player) -> number?,
	Load: (self: Permissions, player: Player) -> (),
	Forget: (self: Permissions, player: Player) -> (),
	SetOverride: (self: Permissions, player: Player, rank: number?) -> (),
	GetRank: (self: Permissions, player: Player) -> number?,
	RankAllows: (self: Permissions, rank: number?, feature: string) -> boolean,
	Allows: (self: Permissions, player: Player, feature: string) -> boolean,
	IsEnabled: (self: Permissions, feature: string) -> boolean,
}

--- Creates the rank table for a config. place describes where the game runs.
function Permissions.new(config: Config, place: Place): Permissions
	local self: Self = setmetatable({
		_config = config,
		_place = place,
		_ranks = {}, -- Player -> number, worked out when they join
		_overrides = {}, -- Player -> number?, set at run time
		_warned = {}, -- Group rules whose MinRank was too low, warned about once
	} :: Data, Permissions)
	return self :: any
end

--- The rank Users gives a player: by user id, or by username in any case, such as
--- { [123456789] = 3, ["Builderman"] = 2 }. A username only matches while the player has it.
local function userRank(users: any, player: Player): number?
	if type(users) ~= "table" then
		return nil
	end
	local rank = users[player.UserId]
	local name = string.lower(player.Name)
	for key, value in users do
		if type(key) == "string" and string.lower(key) == name and type(value) == "number" then
			rank = if type(rank) == "number" then math.max(rank, value) else value
		end
	end
	return rank
end

local function higher(current: number?, candidate: any): number?
	if type(candidate) ~= "number" then
		return current
	end
	return if current == nil or candidate > current then candidate else current
end

--- The lowest role rank a group rule matches: its MinRank, 1 by default, but never below 1. Players
--- outside the group, and players whose lookup failed, have role rank 0, so only members can match.
--- A rule set lower is warned about once, and so is a MinRank that isn't a number, which matches nobody.
function Permissions._minimumRank(self: Self, rule: GroupRule): number
	local minimum = rule.MinRank
	if minimum == nil then
		return 1
	elseif type(minimum) == "number" and minimum >= 1 then
		return minimum
	end
	local isNumber = type(minimum) == "number"
	if not self._warned[rule] then
		self._warned[rule] = true
		warn(
			if isNumber
				then `[NewDex] The rule for group {rule.GroupId} has MinRank {minimum}. It's treated as 1, so only members of the group get its rank.`
				else `[NewDex] The rule for group {rule.GroupId} has a MinRank that isn't a number, so it gives nobody its rank.`
		)
	end
	return if isNumber then 1 else math.huge
end

--- Yields for group lookups. Works out the rank the config gives a player.
function Permissions.Compute(self: Self, player: Player): number?
	local config, place = self._config, self._place
	local rank = higher(nil, userRank(config.Users, player))

	if place.IsStudio then
		rank = higher(rank, config.StudioRank)
	end

	if place.CreatorType == "User" and player.UserId == place.CreatorId then
		rank = higher(rank, config.OwnerRank)
	end

	local groupRanks: { [number]: number } = {}
	local function groupRank(groupId: number): number
		if groupRanks[groupId] == nil then
			local ok, result = pcall(player.GetRankInGroup, player, groupId)
			groupRanks[groupId] = if ok and type(result) == "number" then result else 0
		end
		return groupRanks[groupId]
	end

	if place.CreatorType == "Group" and config.OwnerRank ~= nil and groupRank(place.CreatorId) >= 255 then
		rank = higher(rank, config.OwnerRank)
	end

	for _, rule: GroupRule in config.Groups or {} do
		if type(rule) == "table" and type(rule.GroupId) == "number" then
			if groupRank(rule.GroupId) >= self:_minimumRank(rule) then
				rank = higher(rank, rule.Rank)
			end
		end
	end

	if type(config.GetRank) == "function" then
		local ok, result = pcall(config.GetRank, player)
		if ok then
			rank = higher(rank, result)
		else
			warn(`[NewDex] Config.GetRank failed for {player.Name}: {result}`)
		end
	end

	return rank
end

--- Yields. Stores the player's rank; call when they join.
function Permissions.Load(self: Self, player: Player)
	self._ranks[player] = self:Compute(player)
end

function Permissions.Forget(self: Self, player: Player)
	self._ranks[player] = nil
	self._overrides[player] = nil
end

--- Sets a rank that replaces the computed one, or removes it with nil.
function Permissions.SetOverride(self: Self, player: Player, rank: number?)
	self._overrides[player] = rank
end

--- The player's rank, or nil if they have none.
function Permissions.GetRank(self: Self, player: Player): number?
	local override = self._overrides[player]
	if override ~= nil then
		return override
	end
	return self._ranks[player]
end

--- Whether the rank meets the feature's minimum. Unknown and disabled features are refused.
function Permissions.RankAllows(self: Self, rank: number?, feature: string): boolean
	local minimum = self._config.Features and self._config.Features[feature]
	return rank ~= nil and type(minimum) == "number" and rank >= minimum
end

function Permissions.Allows(self: Self, player: Player, feature: string): boolean
	return self:RankAllows(self:GetRank(player), feature)
end

--- Whether the feature is turned on for anyone
function Permissions.IsEnabled(self: Self, feature: string): boolean
	local features = self._config.Features
	return features ~= nil and type(features[feature]) == "number"
end

return Permissions
