--!strict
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

local VERSION = "1.5.1"
local MAX_LOG_HISTORY = 500
local MAX_LOG_LENGTH = 4000 -- Bytes of a server message that are kept, the rest is cut
local LOG_INTERVAL = 0.1 -- Server output is sent to Dex users in batches, this often
local MAX_LOGS_PER_SECOND = 200 -- Server messages sent each second; the rest are only counted
local MAX_LOG_CHARACTERS = 100000 -- Bytes of server output sent each second
local SESSION_ATTRIBUTE = "DexSession" -- On each copy of Dex, the id of the session it belongs to
local REMOTE_NAMES = { "NewDex_Event", "NewDex_LogEvent", "NewDex_SpyEvent" }

-- What players are told
local NO_ACCESS = "You don't have permission to use Dex anymore."
local REVOKED = "You no longer have access to Dex."
local RANK_TOO_LOW = "Your rank doesn't allow Dex anymore."
local RANK_LOWERED = "Your rank changed. Open Dex again to keep using it."
local NEW_TOOLS = "Your rank changed. Open Dex again to get the new tools."
local PROTECTED = "Dex's own instances can't be changed or copied."

local template = root:WaitForChild("Dex_Client")
local extensions = template.main_NewDex.Extensions
local Printed = require(template.main_NewDex.Core.Printed)
ServerContext.findPrinted = Printed.byToken

local Api = {}

Api.Version = VERSION

Api.Permissions = Permissions.new(Config, {
	IsStudio = RunService:IsStudio(),
	CreatorType = if game.CreatorType == Enum.CreatorType.Group then "Group" else "User",
	CreatorId = game.CreatorId,
})

--[[
	Player -> their session, from when they're given Dex until they leave:
	- Id: a number, also put on their copy of Dex, so a copy can tell messages for it from old ones
	- Clipboard: the copies they made
	- Rank: their rank when they were given Dex
	- Features: [feature] = whether their copy has it
	- Gui: their copy
	- Revoked: Dex was taken away. Their requests are refused.
	- Closed: they unloaded Dex. Nothing is sent to them, but their requests still work.
	- Notified: they were told that their rank allows more
]]
type Session = Actions.Session

-- A line of server output, as Dex's console is sent it
type LogEntry = { message: string, messageType: Enum.MessageType, timestamp: number, links: { any }? }

-- The remotes Dex's clients use, made by makeRemotes
type Remotes = { Event: RemoteFunction, Log: RemoteEvent, Spy: RemoteEvent }

local sessions: { [Player]: Session } = {}
local nextSession = 0
-- Copies of Dex given to players. Weak, so ones that are destroyed are forgotten.
local givenGuis: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local logHistory: { LogEntry } = {}
local remotes: Remotes = {} :: any

-- Whether the player's copy of Dex is still open, so it can be sent things
local function isOpen(session: Session): boolean
	return not session.Revoked and not session.Closed
end

--- Whether an instance belongs to NewDex: this script and its modules, the template Dex is copied
--- from, the remotes, or a copy given to a player. Requests can't change or copy these, which also
--- keeps players from getting extensions their rank doesn't allow.
local function isPartOfDex(instance: Instance): boolean
	local current: Instance? = instance
	while current do
		if
			current == root
			or givenGuis[current]
			or current == remotes.Event
			or current == remotes.Log
			or current == remotes.Spy
		then
			return true
		end
		current = current.Parent
	end
	return false
end

--- Whether removing, moving or copying an instance would take part of NewDex with it. Players are left
--- to the rank check in the destroy action.
local function holdsDex(instance: Instance): boolean
	if instance:IsA("Player") then
		return false
	end
	for _, part in { root, remotes.Event, remotes.Log, remotes.Spy } do
		if part:IsDescendantOf(instance) then
			return true
		end
	end
	for gui in givenGuis do
		if gui:IsDescendantOf(instance) then
			return true
		end
	end
	return false
end

--- What the client may ask for. Add functions here to make your own actions: they're called
--- as action(session, args, player) for players who can use Dex. Names must be lowercase.
Api.Actions = Actions.new({
	Permissions = Api.Permissions,
	ServerContext = ServerContext,
	LogHistory = logHistory,
	HoldsDex = holdsDex,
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
	-- Clients never fire these. Without a listener, the server would keep what they send in a queue.
	remotes.Log.OnServerEvent:Connect(function() end)
	remotes.Spy.OnServerEvent:Connect(function() end)
	for _, remote: Instance in { remotes.Event, remotes.Log, remotes.Spy } :: { Instance } do
		remote.Parent = ReplicatedStorage
	end
end
makeRemotes()

--- Records remote calls; see Server/RemoteSpy. Use Log and WrapInvoke for calls the spy can't see.
Api.RemoteSpy = RemoteSpy.new({
	Config = Config.RemoteSpy,
	Format = require(extensions.RemoteSpy.Format),
	Excluded = { [remotes.Event :: Instance] = true, [remotes.Log :: Instance] = true, [remotes.Spy :: Instance] = true },
	Event = remotes.Spy,
	CanWatch = function(player)
		return sessions[player] ~= nil and isOpen(sessions[player]) and Api.Permissions:Allows(player, "RemoteSpy")
	end,
})

local codeExecution = nil
if Api.Permissions:IsEnabled("CodeExecution") then
	codeExecution = CodeExecution.install({
		Config = Config,
		Permissions = Api.Permissions,
		Actions = Api.Actions,
		Lumen = require(extensions.CodeExecution.Lumen),
		Printed = Printed,
	})
end

-- args: whether to record, and the filters from the Remote Spy window (see RemoteSpy:Watch).
-- Stopping is always allowed.
local function remoteSpyAction(_session: Session, args: { any }, player: Player)
	if args[1] ~= true then
		Api.RemoteSpy:Unwatch(player)
		return true
	end
	assert(Api.Permissions:Allows(player, "RemoteSpy"), "You don't have permission to use the remote spy.")
	Api.RemoteSpy:Watch(player, args[2])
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
	local found: { Instance } = {}
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local children: { Instance } = if playerGui then playerGui:GetChildren() else {}
	for _, child in children do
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

--- Takes Dex away: the client is told to close it, and shows reason if it's given. Their requests
--- are refused until they're given it again.
function Api.Revoke(player: Player, reason: string?)
	local session = sessions[player]
	-- Only a copy that's still open is told. Roblox keeps events that nothing listens to for the next
	-- listener, which would be the next copy they're given, and it would close at once.
	if session and isOpen(session) and player.Parent == Players then
		remotes.Log:FireClient(player, {
			Close = true,
			Session = session.Id,
			Reason = if type(reason) == "string" then reason else REVOKED,
		})
	end
	if session then
		session.Revoked = true
	end
	ServerContext.remove(player)
	Api.RemoteSpy:Unwatch(player)
	destroyLater(findGuis(player))
end

--- Replaces the rank the config gives a player. nil goes back to the config's rank.
--- Dex is taken away if they can't use it anymore, or their rank went down. If it went up and
--- allows a feature their copy doesn't have, they're told to open Dex again.
function Api.SetRank(player: Player, rank: number?)
	-- They may have left while the caller waited, and then nothing would forget them
	if player.Parent ~= Players then
		return
	end
	Api.Permissions:SetOverride(player, rank)
	local session = sessions[player]
	local newRank = Api.Permissions:GetRank(player)
	local allowed = Api.Permissions:Allows(player, "Dex")
	if session and not session.Revoked and (not allowed or newRank == nil or newRank < session.Rank) then
		Api.Revoke(player, if allowed then RANK_LOWERED else RANK_TOO_LOW)
		return
	end
	if not Api.Permissions:Allows(player, "RemoteSpy") then
		Api.RemoteSpy:Unwatch(player, "Permission")
	end
	if session and isOpen(session) and not session.Notified then
		for feature, has in session.Features do
			if not has and Api.Permissions:Allows(player, feature) then
				session.Notified = true
				remotes.Log:FireClient(player, { Notice = NEW_TOOLS, Session = session.Id })
				break
			end
		end
	end
end

--- Gives the player Dex, restarting it if they have it. Returns false if they can't use it.
function Api.Give(player: Player): boolean
	-- They may have left while the caller waited, and then nothing would forget them
	if player.Parent ~= Players or not Api.Permissions:Allows(player, "Dex") then
		return false
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	ServerContext.remove(player)
	Api.RemoteSpy:Unwatch(player)
	nextSession += 1
	local session: Session = {
		Id = nextSession,
		Clipboard = {},
		Rank = Api.Permissions:GetRank(player) :: number, -- They have one, as they're allowed Dex
		Features = {},
	}

	-- The old copy unloads itself when the new one arrives
	local old = findGuis(player)
	local gui = template:Clone()
	local main = gui.main_NewDex
	-- Only what they can use, the client can read everything it's given
	local extensionOf: { [string]: string } = { RemoteSpy = "RemoteSpy", CodeExecution = "CodeExecution" }
	for feature, extension in extensionOf do
		session.Features[feature] = Api.Permissions:Allows(player, feature)
		if not session.Features[feature] then
			local found = main.Extensions:FindFirstChild(extension)
			if found then
				found:Destroy()
			end
		end
	end
	gui:SetAttribute(SESSION_ATTRIBUTE, session.Id)
	-- Sounds from Config, which the client reads from these attributes (see Theme/Sounds)
	local sounds = Config.Sounds
	if type(sounds) == "table" then
		if sounds.Enabled == false then
			gui:SetAttribute("Sounds", false)
		end
		if type(sounds.Volume) == "number" then
			gui:SetAttribute("SoundVolume", sounds.Volume)
		end
		local custom: { [any]: any } = if type(sounds.Custom) == "table" then sounds.Custom else {}
		for name, id in custom do
			if type(name) == "string" and (type(id) == "string" or type(id) == "number") then
				gui:SetAttribute(`Sound{name}`, id)
			end
		end
	end
	main.Enabled = true
	session.Gui = gui
	givenGuis[gui] = true
	sessions[player] = session
	gui.Parent = playerGui
	destroyLater(old)
	return true
end

--- Sent by a copy of Dex when the player unloads it, with the session id the copy was given. Server
--- output stops going to them, but the session is kept, so requests still on their way aren't
--- refused. An id that isn't the current session's is ignored: that copy was already replaced.
Api.Actions.close = function(session: Session, args: { any }, player: Player)
	if args[1] ~= session.Id or session.Closed then
		return false
	end
	session.Closed = true
	ServerContext.remove(player)
	Api.RemoteSpy:Unwatch(player)
	destroyLater({ session.Gui :: Instance })
	return true
end

local lastRefusal: { [Player]: number } = {}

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

remotes.Event.OnServerInvoke = function(player: Player, action: any, ...: any): any
	local session = sessions[player]
	if not session then
		refuse(player, "used Dex without being given it")
		return nil
	end
	-- Their copy was already told to close, it may be cleaning up
	if session.Revoked then
		error(NO_ACCESS, 0)
	end
	-- Their rank went down since they were given Dex
	local rank = Api.Permissions:GetRank(player)
	local allowed = Api.Permissions:Allows(player, "Dex")
	if not allowed or rank == nil or rank < session.Rank then
		Api.Revoke(player, if allowed then RANK_LOWERED else RANK_TOO_LOW)
		error(NO_ACCESS, 0)
	end

	assert(type(action) == "string", "Missing action.")
	action = string.lower(action)
	local run = Api.Actions[action]
	if not run then
		error(`Unknown action: {action}`, 0)
	end

	local args: { any } = table.pack(...) :: any
	(args :: any).n = nil
	if action == "servercontext" then
		return run(session, args, player)
	end
	-- They sent ids, so send ids back
	local usesReferences = ServerContext.decode(player, args)
	for _, value in args do
		if typeof(value) == "Instance" and isPartOfDex(value) then
			error(PROTECTED, 0)
		end
	end
	local result = run(session, args, player)
	return if usesReferences then ServerContext.encode(player, result) else result
end

--- Cuts a message to MAX_LOG_LENGTH bytes, and says how many characters were cut
local function shorten(message: string): string
	if #message <= MAX_LOG_LENGTH then
		return message
	end
	-- Without the start of a character that was cut in two
	local kept = string.gsub(string.sub(message, 1, MAX_LOG_LENGTH), "[\192-\255][\128-\191]*$", "")
	-- Bytes, if the message isn't valid UTF-8
	local cut = utf8.len(message, #kept + 1) or #message - #kept
	return `{kept}... ({cut} characters cut)`
end

--[[
	Server output waiting to be sent to Dex users. It goes out every LOG_INTERVAL as one
	{ Logs, Dropped } batch for each of them, so a script that prints a lot can't flood them: past
	MAX_LOGS_PER_SECOND messages or MAX_LOG_CHARACTERS characters a second, messages are only counted
	in Dropped. The history keeps them all.
]]
local logStream = { Queue = {}, Dropped = 0, Window = -math.huge, Count = 0, Characters = 0, Scheduled = false }

--- Sends the waiting server output to every copy of Dex that's open, as one batch
local function flushLogs()
	logStream.Scheduled = false
	local batch = { Logs = logStream.Queue, Dropped = logStream.Dropped }
	logStream.Queue, logStream.Dropped = {}, 0
	for player, session in sessions do
		if isOpen(session) and player.Parent == Players then
			remotes.Log:FireClient(player, batch)
		end
	end
end

--- Adds a message to the next batch, or counts it as dropped once this second's limits are reached
local function queueLog(entry: LogEntry)
	local now = os.clock()
	if now - logStream.Window >= 1 then
		logStream.Window, logStream.Count, logStream.Characters = now, 0, 0
	end
	if logStream.Count >= MAX_LOGS_PER_SECOND or logStream.Characters + #entry.message > MAX_LOG_CHARACTERS then
		logStream.Dropped += 1
	else
		logStream.Count += 1
		logStream.Characters += #entry.message
		table.insert(logStream.Queue, entry)
	end
	if not logStream.Scheduled then
		logStream.Scheduled = true
		task.delay(LOG_INTERVAL, flushLogs)
	end
end

LogService.MessageOut:Connect(function(message: string, messageType: Enum.MessageType)
	local entry: LogEntry = { message = shorten(message), messageType = messageType, timestamp = os.time() }
	-- Instances printed by code run with Dex, which the console links to
	local links = Printed.take(message)
	if links then
		entry.links = Printed.toWire(links, MAX_LOG_LENGTH)
	end
	table.insert(logHistory, entry)
	if #logHistory > MAX_LOG_HISTORY then
		table.remove(logHistory, 1)
	end
	if next(sessions) ~= nil then
		queueLog(entry)
	end
end)

local lastCommand: { [Player]: number } = {}
local function onCommand(player: Player)
	-- The chat command can arrive twice: as a TextChatCommand and from Player.Chatted
	local now = os.clock()
	if lastCommand[player] and now - lastCommand[player] < 1 then
		return
	end
	lastCommand[player] = now
	Api.Give(player)
end

local commands: { [string]: boolean } = {}
for _, command: string in (Config.ChatCommands or {}) :: { string } do
	commands[string.lower(command)] = true
end

local function onPlayerAdded(player: Player)
	Api.Permissions:Load(player)
	-- Loading yields, they may have left already
	if player.Parent ~= Players then
		Api.Permissions:Forget(player)
		return
	end
	player.Chatted:Connect(function(message: string)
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
			chatCommand.Triggered:Connect(function(source: TextSource)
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
	Players.PlayerRemoving:Connect(function(player: Player)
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
