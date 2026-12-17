--!strict
--[[
	Lets Dex see instances that aren't replicated.
	Clients can't receive those, so they get an id and send back { DexRef = id }.
	Check that the player is authorized before calling any of this.
]]

local CHILD_LIMIT = 5000
local SEARCH_LIMIT = 500
local SEARCH_CHUNK = 5000
local INSPECT_LIMIT = 50
local PROPERTY_LIMIT = 400
local NAME_LIMIT = 200 -- Children watched for renames and Enabled changes, per instance
local WATCH_LIMIT = 500
local IDLE_TIME = 15 -- Stop watching after this many seconds without a request

-- { id, name, class name, has children, parent id, is enabled, the instance itself if the client has it }
export type Description = { any }

-- What the client was last sent of a watched instance's children: [child id] = signature, and how many
type Sent = { Children: { [number]: string }, Count: number }

-- What the server keeps for each player
type Session = {
	Ids: { [Instance]: number },
	Instances: { [number]: Instance },
	Watched: { [number]: () -> () }, -- [watched id] = stops watching it
	WatchCount: number,
	Dirty: { [number]: boolean }, -- Watched instances whose children changed since the last changes request
	Sent: { [number]: Sent },
	LastRequest: number,
	Search: number?, -- Goes up with each search, so an older one stops
}

-- A request: its arguments are what the client sent, so they're checked before use
type Request = (session: Session, ...any) -> any

local ServerContext = {}

local sessions: { [Player]: Session } = {}
-- Finds an instance printed by code run with Dex from its link's number. Set by the Api.
ServerContext.findPrinted = nil :: ((any) -> Instance?)?
local nextId = 1 -- Never reused, old ids could point to the wrong instance

local function getSession(player: Player): Session
	local session = sessions[player]
	if not session then
		session = {
			Ids = {},
			Instances = {},
			Watched = {},
			WatchCount = 0,
			Dirty = {},
			-- [watched id] = { Children = { [child id] = signature }, Count }, what the client was last sent
			Sent = {},
			LastRequest = os.clock(),
		}
		sessions[player] = session
	end
	return session :: Session
end

local function getId(session: Session, instance: Instance): number
	local known = session.Ids[instance]
	if known then
		return known
	end
	local id = nextId
	nextId += 1
	session.Ids[instance] = id
	session.Instances[id] = instance
	return id
end

-- See Description
local function describe(session: Session, instance: Instance): Description
	local name, parent = instance.Name, instance.Parent -- Errors if we can't access it
	return {
		getId(session, instance),
		name,
		instance.ClassName,
		instance:FindFirstChildWhichIsA("Instance") ~= nil,
		if parent then getId(session, parent) else 0,
		not instance:IsA("BaseScript") or (instance :: BaseScript).Enabled,
		instance,
	}
end

-- Describes the instance and its ancestors, outermost first
local function describeChain(session: Session, instance: Instance): { Description }
	local chain: { Description } = {}
	local current: Instance? = instance
	while current and current ~= game do
		table.insert(chain, 1, describe(session, current))
		current = current.Parent
	end
	return chain
end

-- What a row shows of a description: name, class name, whether it has children, and whether it's enabled
local function signature(description: Description): string
	return `{description[2]}\0{description[3]}\0{description[4]}\0{description[6]}`
end

-- Remembers which children of a watched instance the client was sent, so that later only the
-- differences are sent
local function remember(session: Session, id: number, children: { Description }, count: number)
	local sent: { [number]: string } = {}
	for _, description in children do
		sent[description[1]] = signature(description)
	end
	session.Sent[id] = { Children = sent, Count = count }
end

local function unwatch(session: Session, id: number)
	local disconnect = session.Watched[id]
	if disconnect then
		session.Watched[id] = nil
		session.Dirty[id] = nil
		session.Sent[id] = nil
		session.WatchCount -= 1
		disconnect()
	end
end

local function watch(session: Session, id: number, instance: Instance)
	if session.Watched[id] or session.WatchCount >= WATCH_LIMIT then
		return
	end
	local function changed()
		session.Dirty[id] = true
	end
	local names: { [Instance]: { RBXScriptConnection } }, count = {}, 0
	local function watchName(child: Instance)
		if count < NAME_LIMIT and not names[child] then
			count += 1
			local hadChildren = child:FindFirstChildWhichIsA("Instance") ~= nil
			local function checkChildren()
				local hasChildren = child:FindFirstChildWhichIsA("Instance") ~= nil
				if hasChildren ~= hadChildren then
					hadChildren = hasChildren
					changed()
				end
			end
			local childConnections = {
				child:GetPropertyChangedSignal("Name"):Connect(changed),
				child.ChildAdded:Connect(checkChildren),
				child.ChildRemoved:Connect(checkChildren),
			}
			-- Rows show disabled scripts differently
			if child:IsA("BaseScript") then
				table.insert(childConnections, child:GetPropertyChangedSignal("Enabled"):Connect(changed))
			end
			names[child] = childConnections
		end
	end
	local added = instance.ChildAdded:Connect(function(child: Instance)
		pcall(watchName, child)
		changed()
	end)
	local removed = instance.ChildRemoved:Connect(function(child: Instance)
		if names[child] then
			for _, connection in names[child] do
				connection:Disconnect()
			end
			names[child] = nil
			count -= 1
		end
		changed()
	end)
	for _, child in instance:GetChildren() do
		pcall(watchName, child)
	end
	session.WatchCount += 1
	session.Watched[id] = function()
		added:Disconnect()
		removed:Disconnect()
		for _, childConnections in names do
			for _, connection in childConnections do
				connection:Disconnect()
			end
		end
	end
end

local function describeChildren(session: Session, instance: Instance): ({ Description }, number)
	local children, described: { Description } = instance:GetChildren(), {}
	for index = 1, math.min(#children, CHILD_LIMIT) do
		local ok, description = pcall(describe, session, children[index])
		if ok then
			table.insert(described, description)
		end
	end
	return described, #children
end

-- Clears removed instances so they can be garbage collected
local function sweep(session: Session)
	for id, instance in session.Instances do
		local ok, isPresent = pcall(function()
			return instance == game or instance:IsDescendantOf(game)
		end)
		if not ok or not isPresent then
			unwatch(session, id)
			session.Instances[id] = nil
			session.Ids[instance] = nil
		end
	end
end

function ServerContext.remove(player: Player)
	local session = sessions[player]
	if session then
		for id in table.clone(session.Watched) do
			unwatch(session, id)
		end
		sessions[player] = nil
	end
end

--[[
	Marks the parent of an instance as changed for every session that watches it, so their next
	changes request describes the instance again. For edits made through Dex, as only the first
	NAME_LIMIT children of an instance are watched for renames and Enabled changes.
]]
function ServerContext.changed(instance: Instance)
	local parent = instance.Parent
	if not parent then
		return
	end
	for _, session in sessions do
		local id = session.Ids[parent]
		if id and session.Watched[id] then
			session.Dirty[id] = true
		end
	end
end

--- Turns { DexRef } args into instances. Returns true if there were any.
function ServerContext.decode(player: Player, args: { any }): boolean
	local found = false
	for index, value in args do
		if type(value) == "table" and value.DexRef ~= nil then
			local session = sessions[player]
			local instance = session and session.Instances[value.DexRef]
			local isPresent = instance and (instance == game or instance:IsDescendantOf(game))
			args[index] = assert(isPresent and instance, "This instance doesn't exist anymore.")
			found = true
		end
	end
	return found
end

--- Opposite of decode, for results
function ServerContext.encode(player: Player, result: any): any
	local session = getSession(player)
	if typeof(result) == "Instance" then
		return { DexChain = describeChain(session, result) }
	elseif type(result) == "table" then
		local encoded: { [any]: any } = {}
		for index, value in result do
			encoded[index] = if typeof(value) == "Instance"
				then { DexChain = describeChain(session, value) }
				else value
		end
		return encoded
	end
	return result
end

local Requests: { [string]: Request } = {}

-- Describes the children of an instance and watches them, if asked to
function Requests.children(session: Session, id: any, shouldWatch: any): any
	local instance = assert(session.Instances[id], "This instance doesn't exist anymore.")
	if shouldWatch then
		watch(session, id, instance)
		session.Dirty[id] = nil
	end
	local children, count = describeChildren(session, instance)
	if shouldWatch and session.Watched[id] then
		remember(session, id, children, count)
	end
	return { Children = children, Count = count }
end

function Requests.unwatch(session: Session, id: any): any
	unwatch(session, id)
	return true
end

-- What changed in the children of a watched instance since they were last sent: { Id, Added, Removed,
-- Count }, where Added has the descriptions of new children and of children whose rows look different,
-- and Removed has the ids of children that are gone. nil if nothing the client shows changed.
local function differences(session: Session, id: number, children: { Description }, count: number): { [string]: any }?
	local sent = session.Sent[id]
	remember(session, id, children, count)
	if not sent then
		return { Id = id, Children = children, Count = count }
	end
	local now, added: { Description }, removed: { number } = session.Sent[id].Children, {}, {}
	for _, description in children do
		if sent.Children[description[1]] ~= now[description[1]] then
			table.insert(added, description)
		end
	end
	for childId in sent.Children do
		if now[childId] == nil then
			table.insert(removed, childId)
		end
	end
	if #added == 0 and #removed == 0 and count == sent.Count then
		return nil
	end
	return { Id = id, Added = added, Removed = removed, Count = count }
end

-- The children of watched instances that changed, as differences from what was sent before.
-- The game's id lets the client check that its session still exists.
function Requests.changes(session: Session): any
	local changes: { { [string]: any } } = {}
	local dirty = session.Dirty
	session.Dirty = {}
	for id in dirty do
		local instance = session.Instances[id]
		if instance and (instance == game or instance:IsDescendantOf(game)) then
			local children, count = describeChildren(session, instance)
			local change = differences(session, id, children, count)
			if change then
				table.insert(changes, change)
			end
		end
	end
	return { Root = getId(session, game), Changes = changes }
end

function Requests.root(session: Session): any
	return getId(session, game)
end

-- For selecting a client instance in the server view
function Requests.locate(session: Session, instance: any): any
	assert(typeof(instance) == "Instance" and instance:IsDescendantOf(game), "This instance isn't on the server.")
	return describeChain(session, instance)
end

--- An instance that code run with Dex printed, by its link's number
function Requests.locatePrinted(session: Session, token: any): any
	local find = ServerContext.findPrinted
	local instance = assert(if find then find(token) else nil, "This instance doesn't exist anymore.")
	assert(instance:IsDescendantOf(game), "This instance isn't in the game anymore.")
	return describeChain(session, instance)
end

function Requests.describe(session: Session, id: any): any
	local instance = assert(session.Instances[id], "This instance doesn't exist anymore.")
	return describeChain(session, instance)
end

-- Finds instances whose name contains the query, ignoring case. Returns { Results, Truncated }: the
-- chains of the first SEARCH_LIMIT matches, and whether there were more. nil if a newer search started.
function Requests.search(session: Session, query: any): any
	assert(type(query) == "string" and #query > 0 and #query <= 200, "Invalid search.")
	query = string.lower(query)
	session.Search = (session.Search or 0) + 1
	local search = session.Search
	local results: { { Description } }, truncated = {}, false
	for index, instance in game:GetDescendants() do
		if index % SEARCH_CHUNK == 0 then
			task.wait()
			if session.Search ~= search then
				return nil
			end
		end
		local ok, name = pcall(function()
			return string.lower(instance.Name)
		end)
		if ok and string.find(name, query, 1, true) and instance:IsDescendantOf(game) then
			if #results >= SEARCH_LIMIT then
				truncated = true
				break
			end
			local described, chain = pcall(describeChain, session, instance)
			if described then
				table.insert(results, chain)
			end
		end
	end
	return { Results = results, Truncated = truncated }
end

-- names: properties to read, by class name
function Requests.inspect(session: Session, ids: any, names: any): any
	assert(type(ids) == "table" and type(names) == "table", "Invalid request.")
	local results: { { [string]: any } } = {}
	for index = 1, math.min(#ids, INSPECT_LIMIT) do
		local instance = session.Instances[ids[index]]
		local properties = instance and names[instance.ClassName]
		-- Left out if it's gone, the client checks for that
		if not instance or type(properties) ~= "table" or not (instance == game or instance:IsDescendantOf(game)) then
			continue
		end
		local values: { [string]: any }, failed: { string } = {}, {}
		for position = 1, math.min(#properties, PROPERTY_LIMIT) do
			local name = properties[position]
			local ok, value = pcall(function()
				return (instance :: any)[name]
			end)
			if not ok or type(value) == "function" or typeof(value) == "RBXScriptSignal" then
				table.insert(failed, name)
			elseif typeof(value) == "Instance" then
				local described, chain = pcall(describeChain, session, value)
				values[name] = if described and #chain > 0 then { DexChain = chain } else nil
			else
				values[name] = value
			end
		end
		table.insert(results, {
			Id = ids[index],
			Chain = describeChain(session, instance),
			Values = values,
			Failed = failed,
			Attributes = instance:GetAttributes(),
			Tags = instance:GetTags(),
		})
	end
	return results
end

function ServerContext.request(player: Player, name: string, ...: any): any
	local request = assert(Requests[name], "Unknown server context request.")
	local session = getSession(player)
	session.LastRequest = os.clock()
	return request(session, ...)
end

task.spawn(function()
	while true do
		task.wait(IDLE_TIME)
		for player, session in table.clone(sessions) do
			if not player.Parent or os.clock() - session.LastRequest > IDLE_TIME then
				ServerContext.remove(player) -- The client restarts if it's still there
			else
				sweep(session)
			end
		end
	end
end)

return ServerContext
