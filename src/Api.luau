--[[
	NewDex server

	The NewDex script starts this. Other server scripts can require it to work with Dex:

		local NewDex = require(game:GetService("ServerScriptService").NewDex.Api)
		NewDex.SetRank(player, 3) -- From your own admin system
		NewDex.Give(player)

	Everything here can be called before the NewDex script has started it.
]]

local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local root = script.Parent
local Config = require(root.Config)
local Actions = require(root.Server.Actions)
local CodeExecution = require(root.Server.CodeExecution)
local Permissions = require(root.Server.Permissions)
local RemoteSpy = require(root.Server.RemoteSpy)
local ServerContext = require(root.Server.ServerContext)

local VERSION = "2.0.0"
local MAX_LOG_HISTORY = 500
local REMOTE_NAMES = { "NewDex_Event", "NewDex_LogEvent", "NewDex_SpyEvent" }

local template = root:WaitForChild("Dex_Client")
local extensions = template.main_NewDex.Extensions

local Api = {}

Api.Version = VERSION

Api.Permissions = Permissions.new(Config, {
	IsStudio = RunService:IsStudio(),
	CreatorType = if game.CreatorType == Enum.CreatorType.Group then "Group" else "User",
	CreatorId = game.CreatorId,
})

local sessions = {} -- Player -> { Clipboard, Rank, Revoked }, while they have Dex
local logHistory = {}
local remotes = {}

--- What the client may ask for. Add functions here to make your own actions: they're called
--- as action(session, args, player) for players who can use Dex. Names must be lowercase.
Api.Actions = Actions.new({
	Permissions = Api.Permissions,
	ServerContext = ServerContext,
	LogHistory = logHistory,
})

local function makeRemotes()
	-- Left over if the script was restarted
	for _, name in REMOTE_NAMES do
		local old = ReplicatedStorage:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end
	remotes.Event = Instance.new("RemoteFunction")
	remotes.Event.Name = "NewDex_Event"
	remotes.Log = Instance.new("RemoteEvent")
	remotes.Log.Name = "NewDex_LogEvent"
	remotes.Spy = Instance.new("RemoteEvent")
	remotes.Spy.Name = "NewDex_SpyEvent"
	for _, remote in remotes do
		remote.Parent = ReplicatedStorage
	end
end
makeRemotes()

--- Records remote calls; see Server/RemoteSpy. Use Log and WrapInvoke for calls the spy can't see.
Api.RemoteSpy = RemoteSpy.new({
	Config = Config.RemoteSpy,
	Format = require(extensions.RemoteSpy.Format),
	Excluded = { [remotes.Event] = true, [remotes.Log] = true, [remotes.Spy] = true },
	Event = remotes.Spy,
	CanWatch = function(player)
		return sessions[player] ~= nil and not sessions[player].Revoked and Api.Permissions:Allows(player, "RemoteSpy")
	end,
})

local codeExecution = nil
if Api.Permissions:IsEnabled("CodeExecution") then
	codeExecution = CodeExecution.install({
		Config = Config,
		Permissions = Api.Permissions,
		Actions = Api.Actions,
		Lumen = require(extensions.CodeExecution.Lumen),
	})
end

local function remoteSpyAction(_session, args, player: Player)
	assert(Api.Permissions:Allows(player, "RemoteSpy"), "You don't have permission to use the remote spy.")
	if args[1] == true then
		Api.RemoteSpy:Watch(player)
	else
		Api.RemoteSpy:Unwatch(player)
	end
	return true
end
Api.Actions.remotespy = remoteSpyAction

--- The player's rank, or nil if they have none
function Api.GetRank(player: Player): number?
	return Api.Permissions:GetRank(player)
end

--- Whether the player's rank allows a feature: "Dex", "RemoteSpy" or "CodeExecution"
function Api.Allows(player: Player, feature: string): boolean
	return Api.Permissions:Allows(player, feature)
end

-- Every copy of Dex the player has, including empty ones left by copies that unloaded
local function findGuis(player: Player): { Instance }
	local found = {}
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	for _, child in if playerGui then playerGui:GetChildren() else {} do
		if child.Name == "Dex_Client" then
			table.insert(found, child)
		end
	end
	return found
end

local function destroyLater(guis: { Instance })
	-- Long enough for the client to unload first, it can't once its script is gone
	task.delay(5, function()
		for _, gui in guis do
			gui:Destroy()
		end
	end)
end

--- Takes Dex away: the client is told to close it, and its requests are refused until they're
--- given it again.
function Api.Revoke(player: Player)
	local session = sessions[player]
	if session then
		session.Revoked = true
	end
	ServerContext.remove(player)
	Api.RemoteSpy:Unwatch(player)
	if player.Parent == Players then
		remotes.Log:FireClient(player, { Close = true })
	end
	destroyLater(findGuis(player))
end

--- Replaces the rank the config gives a player. nil goes back to the config's rank.
--- Dex is taken away if they can't use it anymore, or their rank went down.
function Api.SetRank(player: Player, rank: number?)
	Api.Permissions:SetOverride(player, rank)
	local session = sessions[player]
	local newRank = Api.Permissions:GetRank(player)
	if session and (not Api.Permissions:Allows(player, "Dex") or newRank == nil or newRank < session.Rank) then
		Api.Revoke(player)
	elseif not Api.Permissions:Allows(player, "RemoteSpy") then
		Api.RemoteSpy:Unwatch(player)
	end
end

--- Gives the player Dex, restarting it if they have it. Returns false if they can't use it.
function Api.Give(player: Player): boolean
	if not Api.Permissions:Allows(player, "Dex") then
		return false
	end
	ServerContext.remove(player)
	Api.RemoteSpy:Unwatch(player)
	sessions[player] = { Clipboard = {}, Rank = Api.Permissions:GetRank(player) }

	-- The old copy unloads itself when the new one arrives
	local old = findGuis(player)
	local gui = template:Clone()
	local main = gui.main_NewDex
	-- Only what they can use, the client can read everything it's given
	for feature, extension in { RemoteSpy = "RemoteSpy", CodeExecution = "CodeExecution" } do
		if not Api.Permissions:Allows(player, feature) then
			local found = main.Extensions:FindFirstChild(extension)
			if found then
				found:Destroy()
			end
		end
	end
	main.Enabled = true
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	gui.Parent = playerGui
	destroyLater(old)
	return true
end

local lastRefusal = {}

-- Server output goes to every Dex user, so repeated refusals are only warned once in a while
local function refuse(player: Player, reason: string)
	if Config.KickUnauthorized then
		player:Kick("You aren't allowed to use Dex.")
	end
	local now = os.clock()
	if not lastRefusal[player] or now - lastRefusal[player] > 30 then
		lastRefusal[player] = now
		warn(`[NewDex] Refused {player.Name} ({player.UserId}): {reason}`)
	end
end

remotes.Event.OnServerInvoke = function(player: Player, action, ...)
	local session = sessions[player]
	if not session then
		refuse(player, "used Dex without being given it")
		return nil
	end
	-- Their rank went down since they were given Dex
	local rank = Api.Permissions:GetRank(player)
	if session.Revoked or not Api.Permissions:Allows(player, "Dex") or rank == nil or rank < session.Rank then
		Api.Revoke(player)
		error("You don't have permission to use Dex anymore.", 0)
	end

	assert(type(action) == "string", "Missing action.")
	action = string.lower(action)
	local run = Api.Actions[action]
	if not run then
		error(`Unknown action: {action}`, 0)
	end

	local args = table.pack(...)
	args.n = nil
	if action == "servercontext" then
		return run(session, args, player)
	end
	-- They sent ids, so send ids back
	local usesReferences = ServerContext.decode(player, args)
	local result = run(session, args, player)
	return if usesReferences then ServerContext.encode(player, result) else result
end

LogService.MessageOut:Connect(function(message, messageType)
	local entry = { message = message, messageType = messageType, timestamp = os.time() }
	table.insert(logHistory, entry)
	if #logHistory > MAX_LOG_HISTORY then
		table.remove(logHistory, 1)
	end
	for player, session in sessions do
		if not session.Revoked and player.Parent == Players then
			remotes.Log:FireClient(player, entry)
		end
	end
end)

local lastCommand = {}
local function onCommand(player: Player)
	-- The chat command can arrive twice: as a TextChatCommand and from Player.Chatted
	local now = os.clock()
	if lastCommand[player] and now - lastCommand[player] < 1 then
		return
	end
	lastCommand[player] = now
	Api.Give(player)
end

local commands = {}
for _, command in Config.ChatCommands or {} do
	commands[string.lower(command)] = true
end

local function onPlayerAdded(player: Player)
	Api.Permissions:Load(player)
	-- Loading yields, they may have left already
	if player.Parent ~= Players then
		Api.Permissions:Forget(player)
		return
	end
	player.Chatted:Connect(function(message)
		if commands[string.lower(string.match(message, "^%s*(.-)%s*$") or "")] then
			onCommand(player)
		end
	end)
	if Config.GiveOnJoin then
		Api.Give(player)
	end
end

local started = false

--- Starts NewDex. The NewDex script calls this; calling it again does nothing.
function Api.start()
	if started then
		return
	end
	started = true

	for _, old in TextChatService:GetChildren() do
		if old:IsA("TextChatCommand") and string.match(old.Name, "^NewDex_") then
			old:Destroy() -- Left over if the script was restarted
		end
	end
	for command in commands do
		-- Also stops the command from showing in chat when TextChatService is used
		if string.sub(command, 1, 1) == "/" then
			local chatCommand = Instance.new("TextChatCommand")
			chatCommand.Name = `NewDex_{string.sub(command, 2)}`
			chatCommand.PrimaryAlias = command
			chatCommand.Triggered:Connect(function(source)
				local player = Players:GetPlayerByUserId(source.UserId)
				if player then
					onCommand(player)
				end
			end)
			chatCommand.Parent = TextChatService
		end
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		sessions[player] = nil
		lastCommand[player] = nil
		lastRefusal[player] = nil
		ServerContext.remove(player)
		Api.RemoteSpy:Unwatch(player)
		Api.Permissions:Forget(player)
		if codeExecution then
			codeExecution.Forget(player)
		end
	end)
end

return Api
