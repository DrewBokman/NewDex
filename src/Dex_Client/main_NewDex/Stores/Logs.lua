--!strict
-- Client and server logs, one entry per line

local LogService = game:GetService("LogService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Batch = require(script.Parent.Parent.Core.Batch)
local Printed = require(script.Parent.Parent.Core.Printed)
local Scope = require(script.Parent.Parent.Core.Scope)
local Server = require(script.Parent.Server)
local State = require(script.Parent.Parent.Core.State)

local LIMIT = 2000
local LINE_LIMIT = 100
local UPDATE_INTERVAL = 0.1

local Logs = {}
Logs.__index = Logs

-- An instance in a line that the console can show: where it is in the line, and the instance on the client
-- or a token for one on the server
export type Link = { Start: number, Finish: number, Instance: Instance?, Token: number? }

-- One line of a log
export type Entry = {
	Message: string, -- The whole message the line is from
	Text: string,
	Time: string, -- Only on the message's first line
	Type: Enum.MessageType,
	Links: { Link }?, -- The instances in the line that the console can show, from Printed
	Context: string, -- "Client" or "Server"
}

type Data = {
	Client: State.State<{ Entry }>,
	Server: State.State<{ Entry }>,
	_changed: { [string]: boolean },
	_entries: { [string]: { Entry } },
	_update: () -> (),
}
export type Logs = typeof(setmetatable({} :: Data, Logs))

--- Collects logs until the scope is destroyed
function Logs.new(scope: Scope.Scope): Logs
	local self: Logs = setmetatable({
		Client = State.value({}),
		Server = State.value({}),
		_changed = {},
		_entries = { Client = {}, Server = {} },
		_update = function() end,
	} :: Data, Logs)

	self._update = Batch(scope, UPDATE_INTERVAL, function()
		for context in self._changed do
			local entries = self._entries[context]
			-- Trim here, there can be a lot of messages
			if #entries > LIMIT then
				entries = table.move(entries, #entries - LIMIT + 1, #entries, 1, {})
				self._entries[context] = entries
			end
			(self :: any)[context]:set(table.clone(entries))
		end
		table.clear(self._changed)
	end)

	for _, log in LogService:GetLogHistory() do
		self:_add("Client", log.message, log.messageType, log.timestamp)
	end
	scope:Connect(LogService.MessageOut, function(message, messageType)
		self:_add("Client", message, messageType, os.time(), Printed.take(message))
	end)

	task.spawn(function()
		if Server.isPortable() then
			return -- No server to read from
		end
		local pending, loaded = {}, false
		local event = ReplicatedStorage:WaitForChild("NewDex_LogEvent")
		if scope:IsDestroyed() then
			return
		end
		scope:Connect((event :: RemoteEvent).OnClientEvent, function(message)
			if not Server.isForThisCopy(message) then
				return -- Meant for an older copy of Dex
			end
			for _, log in Logs.read(message) do
				if loaded then
					self:_add("Server", log.message, log.messageType, log.timestamp, log.links)
				else
					table.insert(pending, log)
				end
			end
		end)
		local ok, history = Server.invoke("GetServerLogHistory")
		history = if ok and type(history) == "table" then history else {}
		local known = {}
		for _, log in history do
			known[`{log.timestamp} {log.message}`] = true
			self:_add("Server", log.message, log.messageType, log.timestamp)
		end
		loaded = true
		for _, log in pending do
			-- Might already be in the history
			if not known[`{log.timestamp} {log.message}`] then
				self:_add("Server", log.message, log.messageType, log.timestamp, log.links)
			end
		end
	end)
	return self
end

--[[
	The lines to show for a message on NewDex_LogEvent, as { message, messageType, timestamp }:
	- one log, from servers that send them one at a time
	- { Logs, Dropped }, a batch, where Dropped counts what the server left out
	- { Notice }, something the server tells the player
	Anything else, such as the server closing Dex, has none.
]]
function Logs.read(message: any): { any }
	if type(message) ~= "table" then
		return {}
	end
	local now = os.time()
	local found = {}
	for _, log in if type(message.Logs) == "table" then message.Logs else { message } do
		if type(log) == "table" and type(log.message) == "string" then
			table.insert(found, log)
		end
	end
	local dropped = message.Dropped
	if type(dropped) == "number" and dropped > 0 then
		table.insert(found, {
			message = if dropped == 1
				then "Too much server output at once, so 1 message was left out."
				else `Too much server output at once, so {dropped} messages were left out.`,
			messageType = Enum.MessageType.MessageWarning,
			timestamp = now,
		})
	end
	if type(message.Notice) == "string" then
		table.insert(found, { message = message.Notice, messageType = Enum.MessageType.MessageInfo, timestamp = now })
	end
	return found
end

--[[
	The links on each line of a message: links are { Start, Finish, Instance or Token } in the whole
	message, and each line gets those inside it, with positions in the line. Links from the server
	are checked, as anything could be sent.
]]
function Logs.splitLinks(message: string, links: { any }?): { [number]: { Link } }
	local byLine: { [number]: { Link } } = {}
	if type(links) ~= "table" then
		return byLine
	end
	local starts, line = { 1 }, 1
	for position in string.gmatch(message, "()\n") do
		table.insert(starts, position + 1)
	end
	for _, link in links do
		if type(link) ~= "table" or type(link.Start) ~= "number" or type(link.Finish) ~= "number" then
			continue
		end
		line = 1
		while starts[line + 1] and starts[line + 1] <= link.Start do
			line += 1
		end
		local start = starts[line]
		local lineEnd = if starts[line + 1] then starts[line + 1] - 2 else #message
		if link.Finish >= link.Start and link.Finish <= lineEnd then
			byLine[line] = byLine[line] or {}
			table.insert(byLine[line], {
				Start = link.Start - start + 1,
				Finish = link.Finish - start + 1,
				Instance = if typeof(link.Instance) == "Instance" then link.Instance else nil,
				Token = if type(link.Token) == "number" then link.Token else nil,
			})
		end
	end
	return byLine
end

--- Adds a message to a context's entries, one entry per line, up to LINE_LIMIT lines. links are the
--- instances in it that the console can show, from Printed.
function Logs._add(self: Logs, context: string, message: string, messageType: Enum.MessageType, timestamp: number, links: { any }?)
	local entries = self._entries[context]
	local time = os.date("%H:%M:%S", timestamp)
	-- Links count bytes of the message as printed, so they're dropped if there's a \r to remove
	local byLine = if string.find(message, "\r", 1, true) then {} else Logs.splitLinks(message, links)
	for index, text in string.split(string.gsub(message, "\r", ""), "\n") do
		if index > LINE_LIMIT then
			break
		end
		table.insert(entries, {
			Message = message,
			Text = text,
			Time = if index == 1 then time else "",
			Type = messageType,
			Links = byLine[index],
			Context = context,
		})
	end
	self._changed[context] = true
	self._update()
end

--- Adds a message to a context's log now. For lines that don't come from LogService or the server, such as
--- code that Dex runs. context is "Client" or "Server".
function Logs.Add(self: Logs, context: string, message: string, messageType: Enum.MessageType)
	assert(self._entries[context], "The log must be Client or Server.")
	self:_add(context, tostring(message), messageType, os.time())
end

--- Removes every entry of a context
function Logs.Clear(self: Logs, context: string)
	self._entries[context] = {}
	self._changed[context] = true
	self._update()
end

return Logs
