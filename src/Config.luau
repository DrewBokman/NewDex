--[[
	NewDex configuration

	Who may use Dex is decided by ranks. A player's rank is the highest one any rule below
	gives them; a player with no rank can't use Dex at all. Each feature needs a minimum rank,
	or can be turned off with false.

	Changes here take effect when the server starts. Use the API module (NewDex.Api) to grant
	ranks at run time, for example from your own admin system.
]]

return {
	-- Ranks by user id or username, for example [123456789] = 3 or ["Builderman"] = 2. Usernames
	-- ignore case. A user id keeps working when the player changes their name; a username doesn't.
	Users = {},

	-- Ranks by group role: { GroupId = 123, MinRank = 250, Rank = 3 } gives rank 3 to members of
	-- group 123 whose role rank is 250 or higher. MinRank is 1 (any member) or more; players outside
	-- the group never match. Group ranks are looked up when a player joins.
	Groups = {},

	-- Rank for the owner of the game (the user who owns it, or the owner role of the group).
	-- nil to give them no rank by default.
	OwnerRank = 3,

	-- Rank for everyone in a Roblox Studio play test. nil to turn this off.
	StudioRank = 3,

	-- Optional function(player): number? for your own checks, such as a game pass or another
	-- admin system. It runs when the player joins; its result is used if it's higher.
	GetRank = nil,

	-- The minimum rank for each feature, or false to turn it off for everyone.
	Features = {
		-- Opening Dex: the explorer, properties, console and the server view.
		Dex = 1,
		-- Seeing remote traffic in the Remote Spy window.
		RemoteSpy = 2,
		-- Running code on the server and on your own client, and saving scripts.
		CodeExecution = 3,
	},

	-- What players type in chat to open Dex. Only players who can use Dex are answered.
	-- An empty list turns chat commands off.
	ChatCommands = { "/dex", ";dex" },

	-- Give Dex to players who can use it as soon as they join.
	GiveOnJoin = false,

	-- Kick players who use Dex's remotes without being allowed to. They're always refused;
	-- normal players can't reach the remotes without an exploit.
	KickUnauthorized = false,

	CodeExecution = {
		-- "Auto" uses Roblox's loadstring when ServerScriptService.LoadStringEnabled is on, and the
		-- bundled Lumen compiler otherwise. "Native" and "Bundled" force one of them.
		-- Code run on clients always uses Lumen. Both understand modern Luau.
		ServerCompiler = "Auto",
		-- Print the name and user id of the player, where the code ran and its length to the server
		-- output when they run code. Every player with Dex can read the server output.
		LogToOutput = true,
		-- Also print the code itself. Every player with Dex can read it, including ranks that can't run code.
		LogSource = false,
	},

	Sounds = {
		-- false mutes every Dex sound for everyone. Players can also turn them off in Dex's Settings.
		Enabled = true,
		-- Scales every sound's volume: 0.5 is half as loud, 1 as they are.
		Volume = 1,
		-- Your own sounds in place of Dex's, by name: a sound id, such as Click = "rbxassetid://123" or
		-- Click = 123, or "" to mute that one. The names are Click, Toggle, Select (Explorer rows), Open, Close, Snap, Success,
		-- Error, Ready, and GoodbyeOpen, GoodbyeType, GoodbyeBye and GoodbyeClose for the goodbye as
		-- Dex unloads. By default Dex uses Roblox's own UI sounds, which play in any game.
		Custom = {},
	},
	RemoteSpy = {
		-- Remotes whose names are in this list are never shown.
		IgnoredNames = {},
		-- Most calls sent to each player per second. Calls over this are counted, not sent.
		MaxCallsPerSecond = 120,
		-- How deep tables in arguments are shown, and how many entries of each.
		MaxDepth = 3,
		MaxEntries = 40,
	},
}
