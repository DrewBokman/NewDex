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
local NAME_LIMIT = 200 -- Children watched for renames, per instance
local WATCH_LIMIT = 500
local IDLE_TIME = 15 -- Stop watching after this many seconds without a request

local ServerContext = {}

local sessions = {}
local nextId = 1 -- Never reused, old ids could point to the wrong instance

local function getSession(player: Player)
	local session = sessions[player]
	if not session then
		session = { Ids = {}, Instances = {}, Watched = {}, WatchCount = 0, Dirty = {}, LastRequest = os.clock() }
		sessions[player] = session
	end
	return session
end

local function getId(session, instance: Instance): number
	local id = session.Ids[instance]
	if not id then
		id = nextId
		nextId += 1
		session.Ids[instance] = id
		session.Instances[id] = instance
	end
	return id
end

-- { id, name, class name, has children, parent id, is enabled, the instance itself if the client has it }
local function describe(session, instance: Instance)
	local name, parent = instance.Name, instance.Parent -- Errors if we can't access it
	return {
		getId(session, instance),
		name,
		instance.ClassName,
		instance:FindFirstChildWhichIsA("Instance") ~= nil,
		if parent then getId(session, parent) else 0,
		not instance:IsA("BaseScript") or instance.Enabled,
		instance,
	}
end

-- Describes the instance and its ancestors, outermost first
local function describeChain(session, instance: Instance)
	local chain = {}
	local current: Instance? = instance
	while current and current ~= game do
		table.insert(chain, 1, describe(session, current))
		current = current.Parent
	end
	return chain
end

local function unwatch(session, id: number)
	local disconnect = session.Watched[id]
	if disconnect then
		session.Watched[id] = nil
		session.Dirty[id] = nil
		session.WatchCount -= 1
		disconnect()
	end
end

local function watch(session, id: number, instance: Instance)
	if session.Watched[id] or session.WatchCount >= WATCH_LIMIT then
		return
	end
	local function changed()
		session.Dirty[id] = true
	end
	local connections = {}
	local names, count = {}, 0
	local function watchName(child)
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
			names[child] = {
				child:GetPropertyChangedSignal("Name"):Connect(changed),
				child.ChildAdded:Connect(checkChildren),
				child.ChildRemoved:Connect(checkChildren),
			}
		end
	end
	connections.Added = instance.ChildAdded:Connect(function(child)
		pcall(watchName, child)
		changed()
	end)
	connections.Removed = instance.ChildRemoved:Connect(function(child)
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
		connections.Added:Disconnect()
		connections.Removed:Disconnect()
		for _, childConnections in names do
			for _, connection in childConnections do
				connection:Disconnect()
			end
		end
	end
end

local function describeChildren(session, instance: Instance)
	local children, described = instance:GetChildren(), {}
	for index = 1, math.min(#children, CHILD_LIMIT) do
		local ok, description = pcall(describe, session, children[index])
		if ok then
			table.insert(described, description)
		end
	end
	return described, #children
end

-- Clears removed instances so they can be garbage collected
local function sweep(session)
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

--- Turns { DexRef } args into instances. Returns true if there were any.
function ServerContext.decode(player: Player, args): boolean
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
		local encoded = {}
		for index, value in result do
			encoded[index] = if typeof(value) == "Instance"
				then { DexChain = describeChain(session, value) }
				else value
		end
		return encoded
	end
	return result
end

local Requests = {}

-- Describes the children of an instance and watches them, if asked to
function Requests.children(session, id, shouldWatch)
	local instance = assert(session.Instances[id], "This instance doesn't exist anymore.")
	if shouldWatch then
		watch(session, id, instance)
		session.Dirty[id] = nil
	end
	local children, count = describeChildren(session, instance)
	return { Children = children, Count = count }
end

function Requests.unwatch(session, id)
	unwatch(session, id)
	return true
end

-- The game's id lets the client check that its session still exists
function Requests.changes(session)
	local changes = {}
	local dirty = session.Dirty
	session.Dirty = {}
	for id in dirty do
		local instance = session.Instances[id]
		if instance and (instance == game or instance:IsDescendantOf(game)) then
			local children, count = describeChildren(session, instance)
			table.insert(changes, { Id = id, Children = children, Count = count })
		end
	end
	return { Root = getId(session, game), Changes = changes }
end

function Requests.root(session)
	return getId(session, game)
end

-- For selecting a client instance in the server view
function Requests.locate(session, instance)
	assert(typeof(instance) == "Instance" and instance:IsDescendantOf(game), "This instance isn't on the server.")
	return describeChain(session, instance)
end

function Requests.describe(session, id)
	local instance = assert(session.Instances[id], "This instance doesn't exist anymore.")
	return describeChain(session, instance)
end

function Requests.search(session, query)
	assert(type(query) == "string" and #query > 0 and #query <= 200, "Invalid search.")
	query = string.lower(query)
	session.Search = (session.Search or 0) + 1
	local search = session.Search
	local results = {}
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
			local described, chain = pcall(describeChain, session, instance)
			if described then
				table.insert(results, chain)
			end
			if #results >= SEARCH_LIMIT then
				break
			end
		end
	end
	return results
end

-- names: properties to read, by class name
function Requests.inspect(session, ids, names)
	assert(type(ids) == "table" and type(names) == "table", "Invalid request.")
	local results = {}
	for index = 1, math.min(#ids, INSPECT_LIMIT) do
		local instance = session.Instances[ids[index]]
		local properties = instance and names[instance.ClassName]
		-- Left out if it's gone, the client checks for that
		if not instance or type(properties) ~= "table" or not (instance == game or instance:IsDescendantOf(game)) then
			continue
		end
		local values, failed = {}, {}
		for position = 1, math.min(#properties, PROPERTY_LIMIT) do
			local name = properties[position]
			local ok, value = pcall(function()
				return instance[name]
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
