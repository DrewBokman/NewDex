--[[
	What the Remote Spy shows for a recorded call, and how calls are filtered and ordered. Kept
	apart from the window and the store so it can be tested without Roblox.

	A call is { Id, Time, Direction, Method, Remote, Name, ClassName, Player?, UserId?, Arguments,
	Types, Omitted?, Returned?, ReturnedOmitted?, Error? }. Time is the server's time
	(Workspace:GetServerTimeNow) on both sides, so calls recorded by the server and by this client
	can be put in order. Player is who sent a call to the server, or who the server sent it to.
]]

local Format = require(script.Parent.Format)

local SUMMARY_LENGTH = 160
local DETAIL_LENGTH = 16000

local Calls = {}

-- Text worked out once per call, so scrolling and filtering don't redo it
local summaries = setmetatable({}, { __mode = "k" })
local searchTexts = setmetatable({}, { __mode = "k" })

--- Text cut to at most length bytes, without splitting a character made of several bytes
local function cutText(text: string, length: number): string
	if #text <= length then
		return text
	end
	local cut = length
	for _ = 1, 3 do
		local nextByte = string.byte(text, cut + 1)
		if cut > 0 and nextByte and nextByte >= 0x80 and nextByte < 0xC0 then
			cut -= 1
		else
			break
		end
	end
	return string.sub(text, 1, cut)
end

--- Text on one line, for a -- comment
local function oneLine(text: string): string
	return (string.gsub(text, "[\r\n]+", " "))
end

--- A time from Workspace:GetServerTimeNow as hours, minutes, seconds and milliseconds
function Calls.time(time: number): string
	local whole = math.floor(time)
	return `{os.date("%H:%M:%S", whole)}.{string.format("%03d", math.floor((time - whole) * 1000))}`
end

--- A remote's path the way the Explorer shows it: ReplicatedStorage.Remotes.Hit for
--- game:GetService("ReplicatedStorage").Remotes.Hit
function Calls.dotted(path: string): string
	local text = string.gsub(path, '^game:GetService%("([^"]*)"%)', "%1")
	text = string.gsub(text, '%["(.-)"%]', ".%1")
	return (string.gsub(text, "^game%.", ""))
end

--- The arguments on one line, for the call's row
function Calls.summary(call): string
	local cached = summaries[call]
	if cached then
		return cached
	end
	local parts, length = {}, 0
	for _, argument in call.Arguments or {} do
		table.insert(parts, argument)
		length += #argument + 2
		if length > SUMMARY_LENGTH then
			break -- The rest is cut anyway
		end
	end
	local text = string.gsub(table.concat(parts, ", "), "%s+", " ")
	if #text > SUMMARY_LENGTH then
		text = cutText(text, SUMMARY_LENGTH - 3) .. "..."
	end
	summaries[call] = text
	return text
end

--- The player column: who sent a call to the server, or "→ name" for another player the server
--- sent it to. Empty for calls this client got.
function Calls.playerText(call, localUserId: number?): string
	if call.Direction == "ToServer" then
		return call.Player or ""
	elseif call.Player and call.UserId ~= localUserId then
		return `→ {call.Player}`
	end
	return ""
end

--- Who sent or got a call, such as "Sent to the server by Alice (1)" or "Sent to Bob (2)"
function Calls.origin(call, localUserId: number?): string
	if call.Direction == "ToServer" then
		return if call.Player then `Sent to the server by {call.Player} ({call.UserId})` else "Sent to the server"
	elseif call.Player and call.UserId ~= localUserId then
		return `Sent to {call.Player} ({call.UserId})`
	end
	return "Sent to this client"
end

--- Code that makes the call again. Calls sent to a client can only be made again from the
--- server, and FireClient and InvokeClient are given the player who got them.
function Calls.code(call): string
	if call.Direction == "ToServer" then
		return Format.call(call.Remote, call.Method, call.Arguments, nil, call.Omitted)
	end
	local target = nil
	if call.Player and (call.Method == "FireClient" or call.Method == "InvokeClient") then
		target = `game:GetService("Players"):FindFirstChild({Format.string(call.Player)})`
	end
	return `-- Run this on the server\n{Format.call(call.Remote, call.Method, call.Arguments, target, call.Omitted)}`
end

--- Text cut at the end of a line before length bytes, with a line saying it was cut
function Calls.cut(text: string, length: number): string
	if #text <= length then
		return text
	end
	local kept = cutText(text, length)
	local lastLine = string.find(kept, "\n[^\n]*$")
	if lastLine and lastLine > 1 then
		kept = string.sub(kept, 1, lastLine - 1)
	end
	return `{kept}\n-- Cut here, the rest is longer than {length} characters`
end

--- The selected call as text: what it was, its argument types, what it returned, and code that
--- makes it again
function Calls.detail(call, localUserId: number?): string
	if not call then
		return ""
	end
	local lines = {
		`-- {call.ClassName} {call.Remote}`,
		`-- {Calls.origin(call, localUserId)} at {Calls.time(call.Time)}`,
	}
	local omitted = if type(call.Omitted) == "number" then call.Omitted else 0
	if call.Types and (#call.Types > 0 or omitted > 0) then
		local described = {}
		for index, kind in call.Types do
			described[index] = `[{index}] {kind}`
		end
		if omitted > 0 then
			table.insert(described, `and {omitted} more not shown`)
		end
		table.insert(lines, `-- Arguments: {table.concat(described, ", ")}`)
	end
	if call.Error then
		table.insert(lines, `-- Error: {oneLine(tostring(call.Error))}`)
	elseif call.Returned then
		local returned = table.clone(call.Returned)
		local returnedOmitted = if type(call.ReturnedOmitted) == "number" then call.ReturnedOmitted else 0
		if returnedOmitted > 0 then
			table.insert(returned, `--[[ and {returnedOmitted} more not shown ]]`)
		end
		table.insert(
			lines,
			if #returned == 0 then "-- Returned nothing" else `-- Returned: {oneLine(table.concat(returned, ", "))}`
		)
	end
	table.insert(lines, "")
	table.insert(lines, Calls.code(call))
	return Calls.cut(table.concat(lines, "\n"), DETAIL_LENGTH)
end

--- Whether a call the server reported is an event this client records itself: one sent to
--- this player, or to every player
function Calls.isOwnDelivery(call, localUserId: number?): boolean
	return call.Direction == "ToClient"
		and (call.ClassName == "RemoteEvent" or call.ClassName == "UnreliableRemoteEvent")
		and (call.UserId == nil or call.UserId == localUserId)
end

--- The lowercase text the filter field searches: the remote's path, as code and as the Explorer
--- shows it, and its name
local function searchText(call): string
	local cached = searchTexts[call]
	if not cached then
		cached = string.lower(`{call.Remote}\n{Calls.dotted(call.Remote)}\n{call.Name or ""}`)
		searchTexts[call] = cached
	end
	return cached
end

--[[
	Whether a call passes the window's filters. filter has:
	Direction: "ToServer", "ToClient", or nil for both
	OnlyMine, UserId: hide calls another player sent or got, UserId being this player's
	Ignored: a set of remote paths to hide
	Exact: a remote path the call's must equal, from "Show only this remote"
	Query: lowercase text to find in the remote's path or name, when there's no Exact
]]
function Calls.matches(call, filter): boolean
	if filter.Direction and call.Direction ~= filter.Direction then
		return false
	elseif filter.OnlyMine and call.UserId ~= nil and call.UserId ~= filter.UserId then
		return false
	elseif filter.Ignored and filter.Ignored[call.Remote] then
		return false
	elseif filter.Exact then
		return call.Remote == filter.Exact
	elseif filter.Query and filter.Query ~= "" then
		return string.find(searchText(call), filter.Query, 1, true) ~= nil
	end
	return true
end

--- Puts a call into a list ordered by Time, after calls with the same time. Calls mostly arrive
--- in order, so this looks from the end.
function Calls.insert(list, call)
	local index = #list
	while index > 0 and list[index].Time > call.Time do
		index -= 1
	end
	table.insert(list, index + 1, call)
end

--- How many calls in list aren't in shown
function Calls.countNew(shown, list): number
	local seen = {}
	for _, call in shown do
		seen[call] = true
	end
	local count = 0
	for _, call in list do
		if not seen[call] then
			count += 1
		end
	end
	return count
end

return Calls
