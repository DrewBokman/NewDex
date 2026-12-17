--[[
	How code run with Dex prints: print and warn are replaced so an instance prints as its path,
	such as Workspace.Baseplate, and the console can link that path back to the instance.

	Printed.format(...) returns the text print would show and the links in it, as
	{ { Start, Finish, Instance } } with Start and Finish as byte positions in the text.

	Printed.link(text, links) keeps the links of a message about to be printed, and
	Printed.take(message) gives them back when the message reaches the output, once. Messages that
	never arrive are forgotten after a while.

	The server sends links to clients with a number for each instance, from Printed.toWire, as
	the client may not have the instance. Printed.byToken finds it again.

	Used on the server and the client, so it needs no Roblox service.
]]

local Printed = {}

local KEEP = 10 -- Seconds a message's links are kept while it's on its way to the output
local MAX_PENDING = 200

--- The text an argument prints as, and whether it's an instance
local function describe(value: any): (string, boolean)
	if typeof(value) == "Instance" then
		local ok, path = pcall(value.GetFullName, value)
		return if ok then path else tostring(value), true
	end
	return tostring(value), false
end

--- The text print shows for the arguments, and the instances in it
function Printed.format(...: any): (string, { any })
	local parts, links, length = {}, {}, 0
	for index = 1, select("#", ...) do
		local value = select(index, ...)
		local text, isInstance = describe(value)
		if index > 1 then
			length += 1 -- The space between arguments
		end
		if isInstance then
			table.insert(links, { Start = length + 1, Finish = length + #text, Instance = value })
		end
		table.insert(parts, text)
		length += #text
	end
	return table.concat(parts, " "), links
end

local pending = {} -- { Text, Links, Time }, oldest first

local function forgetOld(now: number)
	while pending[1] and (now - pending[1].Time > KEEP or #pending > MAX_PENDING) do
		table.remove(pending, 1)
	end
end

function Printed.link(text: string, links: { any })
	if #links == 0 then
		return
	end
	local now = os.clock()
	forgetOld(now)
	table.insert(pending, { Text = text, Links = links, Time = now })
end

--- The links of a message that was printed with Printed.link, or nil
function Printed.take(message: string): { any }?
	forgetOld(os.clock())
	for index, entry in pending do
		if entry.Text == message then
			table.remove(pending, index)
			return entry.Links
		end
	end
	return nil
end

-- Instances that were printed on the server, by number. Only the newest MAX_TOKENS are kept, so
-- printing doesn't keep instances forever.
local MAX_TOKENS = 1000
local tokens = {}
local tokenOf = {}
local nextToken = 0

--- Links to send to clients: { { Start, Finish, Token } }, kept below limit bytes of text
function Printed.toWire(links: { any }, limit: number?): { any }
	local wire = {}
	for _, link in links do
		if limit and link.Finish > limit then
			continue
		end
		local token = tokenOf[link.Instance]
		if not token then
			nextToken += 1
			token = nextToken
			tokens[token] = link.Instance
			tokenOf[link.Instance] = token
			local old = tokens[token - MAX_TOKENS]
			if old then
				tokens[token - MAX_TOKENS] = nil
				tokenOf[old] = nil
			end
		end
		table.insert(wire, { Start = link.Start, Finish = link.Finish, Token = token })
	end
	return wire
end

--- The instance a server link points to, or nil if it's gone
function Printed.byToken(token: any): Instance?
	return if type(token) == "number" then tokens[token] else nil
end

--[[
	Replaces print and warn in env, a table of globals code runs with. output is a table with the
	real print and warn.
]]
function Printed.install(env, output)
	local real = output or { print = print, warn = warn }
	for _, name in { "print", "warn" } do
		rawset(env, name, function(...)
			local text, links = Printed.format(...)
			Printed.link(text, links)
			real[name](text)
		end)
	end
	return env
end

return Printed
