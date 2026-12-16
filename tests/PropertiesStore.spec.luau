--!nocheck
-- Checks the Properties store (Stores/Properties) with fake instances and a fake server: how changes are
-- written and reported, rows of an old selection, searching, tags that scripts change, and the client
-- view reading values that physics changes.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local ROOT = "src/Dex_Client/main_NewDex"

local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(handler)
		local key = {}
		handlers[key] = handler
		local connection = {}
		function connection.Disconnect()
			handlers[key] = nil
		end
		connection.Destroy = connection.Disconnect
		return connection
	end
	function signal:Fire(...)
		for _, handler in table.clone(handlers) do
			handler(...)
		end
	end
	function signal:Count(): number
		local count = 0
		for _ in handlers do
			count += 1
		end
		return count
	end
	return signal
end

local heartbeat = newSignal()
local warnings = {}
local GLOBALS = {
	game = {
		GetService = function(_, name)
			assert(name == "RunService", `unexpected service {name}`)
			return { Heartbeat = heartbeat }
		end,
	},
	task = task,
	warn = function(message)
		table.insert(warnings, message)
	end,
	Vector3 = roblox.Vector3,
	PhysicalProperties = roblox.PhysicalProperties,
	Enum = roblox.Enum,
}
for _, name in { "Vector2", "UDim", "UDim2", "CFrame", "Rect", "Ray", "NumberRange", "Color3", "BrickColor" } do
	GLOBALS[name] = roblox[name]
end
for _, name in { "NumberSequence", "ColorSequence", "Content", "Font", "Faces", "Axes" } do
	GLOBALS[name] = roblox[name]
end

-- Loads modules below ROOT like Roblox would. overrides replace modules, by their path below ROOT.
local function loader(overrides: { [string]: any })
	local cache = {}
	local function scriptAt(parts: { string })
		return setmetatable({ Parts = parts }, {
			__index = function(_, key)
				local next = table.clone(parts)
				if key == "Parent" then
					table.remove(next)
				else
					table.insert(next, key)
				end
				return scriptAt(next)
			end,
		})
	end
	local function load(target)
		local name = table.concat(rawget(target, "Parts"), "/")
		if overrides[name] ~= nil then
			return overrides[name]
		elseif cache[name] == nil then
			local path = if fs.isFile(`{ROOT}/{name}.lua`) then `{ROOT}/{name}.lua` else `{ROOT}/{name}/init.lua`
			local environment = table.clone(GLOBALS)
			environment.script = scriptAt(string.split(name, "/"))
			environment.require = load
			cache[name] = luau.load(fs.readFile(path), { debugName = path, environment = environment })()
		end
		return cache[name]
	end
	return function(name: string)
		return load(scriptAt(string.split(name, "/")))
	end
end

local function waitFor(condition: () -> boolean, message: string)
	local started = os.clock()
	while not condition() do
		assert(os.clock() - started < 3, message)
		task.wait(0.01)
	end
end

---------------------------------------------------------------------------------------------------
-- Fake instances: properties in Locked can't be set on this client

local function newObject(name: string, values: { [string]: any }?)
	local data = values or {}
	data.Name = name
	local signals, tags, attributes, locked = {}, {}, {}, {}
	local object = {}
	local methods = {
		GetPropertyChangedSignal = function(_, property)
			signals[property] = signals[property] or newSignal()
			return signals[property]
		end,
		GetAttributeChangedSignal = function(_, attribute)
			signals[`@{attribute}`] = signals[`@{attribute}`] or newSignal()
			return signals[`@{attribute}`]
		end,
		AttributeChanged = newSignal(),
		GetAttribute = function(_, attribute)
			return attributes[attribute]
		end,
		GetAttributes = function()
			return table.clone(attributes)
		end,
		SetAttribute = function(_, attribute, value)
			attributes[attribute] = value
		end,
		GetTags = function()
			return table.clone(tags)
		end,
		AddTag = function(_, tag)
			table.insert(tags, tag)
		end,
		RemoveTag = function(_, tag)
			table.remove(tags, table.find(tags, tag))
		end,
		IsA = function(_, className)
			return className == "Part"
		end,
	}
	return setmetatable(object, {
		__index = function(_, key)
			if key == "ClassName" then
				return "Part"
			elseif key == "Locked" then
				return locked
			elseif key == "Tags" then
				return tags
			elseif methods[key] then
				return methods[key]
			end
			return data[key]
		end,
		__newindex = function(_, key, value)
			if locked[key] then
				error(`Unable to assign property {key}. Property is read only`, 0)
			end
			data[key] = value
		end,
	})
end

local function propertyOf(name: string, typeName: string, category: string, readOnly: boolean?)
	return {
		Name = name,
		Class = "Part",
		ValueType = { Name = typeName, Category = if typeName == "Vector3" then "DataType" else "Primitive" },
		Category = category,
		Tags = { ReadOnly = readOnly },
	}
end

local API = {
	Classes = {
		Part = {
			Name = "Part",
			Superclass = nil,
			Properties = {
				propertyOf("Name", "string", "Data"),
				propertyOf("Anchored", "bool", "Behavior"),
				propertyOf("CanCollide", "bool", "Behavior"),
				propertyOf("Position", "Vector3", "Transform"),
			},
		},
	},
	CategoryOrder = { Data = 1, Behavior = 2, Transform = 3, Attributes = 4 },
}

local function newSettings()
	return {
		Properties = {
			MaxConflictCheck = 50,
			ShowDeprecated = false,
			ShowHidden = false,
			NumberRounding = 3,
			ShowAttributes = false,
			MaxAttributes = 50,
		},
	}
end

-- A fake server. respond(action, object, name, value) returns what invoke returns; each request waits a
-- little, like a round trip, and the most requests in flight at once is counted.
local function newServer(respond)
	local server = { Requests = {}, InFlight = 0, MostInFlight = 0 }
	server.Module = {
		isPortable = function()
			return false
		end,
		invoke = function(action, object, name, value)
			server.InFlight += 1
			server.MostInFlight = math.max(server.MostInFlight, server.InFlight)
			table.insert(server.Requests, { Action = action, Object = object, Name = name, Value = value })
			task.wait(0.05)
			server.InFlight -= 1
			return respond(action, object, name, value)
		end,
	}
	return server
end

local function accepted()
	return true, true
end

-- Makes a Properties store for the client view (the real ClientAccess) or for access
local function newProperties(server, access)
	local load = loader({ ["Stores/Server"] = server.Module })
	local Scope = load("Core/Scope")
	local scope = Scope.new()
	local selection = load("Stores/Selection").new(scope)
	local properties = load("Stores/Properties").new(
		scope,
		selection,
		newSettings(),
		API,
		{ PropertyOrders = {} },
		access or load("Stores/ClientAccess")
	)
	return properties, selection, scope, load
end

local function rowWithKey(properties, key: string)
	for _, row in properties.Rows:get() do
		if row.Key == key then
			return row
		end
	end
	return nil
end

local function collectProblems(properties)
	local problems = {}
	properties.Problem:Connect(function(key, message)
		table.insert(problems, { Key = key, Message = message })
	end)
	return problems
end

---------------------------------------------------------------------------------------------------
-- writeProblem: when a change counts as failed

do
	local Properties = loader({ ["Stores/Server"] = newServer(accepted).Module })("Stores/Properties")
	assert(Properties.writeProblem(nil, nil, true, true) == nil, "the server made it")
	assert(Properties.writeProblem(true, nil, false, "x:1: The target must be an instance.") == nil, "client-only")
	assert(Properties.writeProblem(true, nil, false, "Refused") == nil, "made on this client, the server refused")
	assert(Properties.writeProblem(nil, nil, false, "Actions:9: Nope.") == "Nope.", "the server's reason, cleaned")
	assert(Properties.writeProblem(nil, nil, true, false) ~= nil, "the server answering false is a failure")
	local reason = Properties.writeProblem(false, "Read only", false, "The target must be an instance.")
	assert(reason == "Read only", "a client-only instance that couldn't be changed here gives this client's reason")
	assert(Properties.writeProblem(false, "Read only", false, "Too far") == "Too far", "else the server's")
end

---------------------------------------------------------------------------------------------------
-- Writing to many instances: changed here at once, sent to the server in parallel, in one write

do
	local server = newServer(accepted)
	local properties, selection = newProperties(server)
	local parts = {}
	for index = 1, 40 do
		parts[index] = newObject(`Part{index}`, { Anchored = false })
	end
	selection:Set(parts)
	waitFor(function()
		return rowWithKey(properties, "Part.Anchored") ~= nil
	end, "rows are made for the selection")

	local started = os.clock()
	properties:Write(rowWithKey(properties, "Part.Anchored"), true)
	task.wait()
	for _, part in parts do
		assert(part.Anchored == true, "every instance is changed on this client before the server answers")
	end
	waitFor(function()
		return #server.Requests == 40 and server.InFlight == 0
	end, "every instance is sent to the server")
	assert(server.MostInFlight > 1, "requests are sent in parallel")
	assert(os.clock() - started < 40 * 0.05, "so many instances don't take one round trip each")
end

---------------------------------------------------------------------------------------------------
-- Failed changes are reported, with the row they're for

do
	local refused = "Actions:120: A player's Name can't be changed."
	local server = newServer(function(action, _object, name)
		if action == "SetProperty" and name == "Name" then
			return false, refused
		end
		return true, true
	end)
	local properties, selection = newProperties(server)
	local problems = collectProblems(properties)
	local one = newObject("One")
	one.Locked.Name = true
	selection:Set({ one })
	waitFor(function()
		return rowWithKey(properties, "Part.Name") ~= nil
	end, "rows are made")

	properties:Write(rowWithKey(properties, "Part.Name"), "Renamed")
	waitFor(function()
		return #problems == 1
	end, "a change neither this client nor the server made is reported")
	assert(problems[1].Key == "Part.Name", "for its row")
	assert(problems[1].Message == "Couldn't change Name: A player's Name can't be changed.", problems[1].Message)
	assert(one.Name == "One", "nothing changed")

	-- Instances that only exist here: the server can't see them, but the change was made here
	local clientOnly = newServer(function()
		return false, "Actions:30: The target must be an instance."
	end)
	local local_, localSelection = newProperties(clientOnly)
	local localProblems = collectProblems(local_)
	local ghost = newObject("Ghost", { Anchored = false })
	localSelection:Set({ ghost })
	waitFor(function()
		return rowWithKey(local_, "Part.Anchored") ~= nil
	end, "rows are made")
	local_:Write(rowWithKey(local_, "Part.Anchored"), true)
	waitFor(function()
		return #clientOnly.Requests == 1 and clientOnly.InFlight == 0
	end, "the server is asked")
	task.wait(0.05)
	assert(#localProblems == 0 and ghost.Anchored == true, "a change made here to a client-only instance is fine")

	-- Several failures are summed up, with the reasons in the console
	local many = {}
	for index = 1, 3 do
		many[index] = newObject(`Locked{index}`)
		many[index].Locked.Name = true
	end
	selection:Set(many)
	waitFor(function()
		local row = rowWithKey(properties, "Part.Name")
		return row ~= nil and row.Objects[1] == many[1]
	end, "rows are made for the new selection")
	table.clear(warnings)
	properties:Write(rowWithKey(properties, "Part.Name"), "Renamed")
	waitFor(function()
		return #problems == 2
	end, "the failures are reported once")
	assert(problems[2].Message == "Couldn't change Name on 3 instances. The reasons are in the Console.", problems[2].Message)
	assert(#warnings == 3, "each reason is in the console")
end

---------------------------------------------------------------------------------------------------
-- Rows of an old selection can't change it; the server view shows nothing while the new one loads

do
	local server = newServer(accepted)
	local pending = {}
	local access = {
		Poll = function() end,
		prepare = function(_items, callback)
			table.insert(pending, callback)
		end,
		read = function(object, name)
			return true, object[name]
		end,
		attribute = function()
			return nil
		end,
		attributes = function()
			return {}
		end,
		tags = function()
			return {}
		end,
		observe = function() end,
		observeAttributes = function() end,
		change = function() end,
	}
	local properties, selection = newProperties(server, access)
	local problems = collectProblems(properties)
	local first, second = newObject("First", { Anchored = false }), newObject("Second", { Anchored = false })

	selection:Set({ first })
	waitFor(function()
		return #pending == 1
	end, "the values are fetched")
	assert(properties.Loading:get() == true and #properties.Rows:get() == 0, "nothing is shown while they load")
	pending[1]()
	assert(properties.Loading:get() == false, "loaded")
	local oldRow = rowWithKey(properties, "Part.Anchored")
	assert(oldRow and oldRow.Objects[1] == first, "the rows are for the selection")

	selection:Set({ second })
	assert(#properties.Rows:get() == 0, "the old rows go as soon as the selection changes")
	assert(properties.Loading:get() == true, "and the new ones are loading")
	properties:Write(oldRow, true)
	task.wait(0.1)
	assert(#server.Requests == 0, "a row of the old selection doesn't change it")
	assert(#problems == 1 and problems[1].Key == "Part.Anchored", "and says why")
	assert(problems[1].Message == "Couldn't change Anchored: the selection changed.", problems[1].Message)

	properties.Query:set("anch")
	task.wait()
	assert(#properties.Rows:get() == 0, "searching while loading shows nothing yet")
	waitFor(function()
		return #pending == 2
	end, "the new selection is fetched")
	pending[2]()
	local newRow = rowWithKey(properties, "Part.Anchored")
	assert(newRow and newRow.Objects[1] == second, "the new rows are shown once loaded")
	properties:Write(newRow, true)
	waitFor(function()
		return #server.Requests == 1
	end, "and can be changed")
	assert(server.Requests[1].Object == second, "the change is for the new selection")

	-- Selecting the same instances again keeps the rows, as they're still for what's selected
	selection:Set({ second })
	assert(properties.Loading:get() == false, "nothing needs loading first")
	assert(rowWithKey(properties, "Part.Anchored") ~= nil, "the rows stay")
	properties:Write(newRow, false)
	waitFor(function()
		return #server.Requests == 2
	end, "and they can still be changed")
	assert(#problems == 1, "without a problem")
end

---------------------------------------------------------------------------------------------------
-- Searching: a category can be closed during a search, and is open again after it

do
	local properties, selection = newProperties(newServer(accepted))
	selection:Set({ newObject("Searched", { Anchored = false, CanCollide = true }) })
	waitFor(function()
		return rowWithKey(properties, "Category Behavior") ~= nil
	end, "rows are made")

	properties.Query:set("an")
	waitFor(function()
		return rowWithKey(properties, "Part.Name") == nil and rowWithKey(properties, "Part.Anchored") ~= nil
	end, "the search filters the rows")
	local category = rowWithKey(properties, "Category Behavior")
	assert(category.Expanded == true, "a search opens every category")
	properties:Toggle(category)
	waitFor(function()
		return rowWithKey(properties, "Part.Anchored") == nil
	end, "a category clicked during a search closes")
	assert(rowWithKey(properties, "Category Behavior").Expanded == false, "and shows that it's closed")

	properties.Query:set("")
	waitFor(function()
		return rowWithKey(properties, "Part.Anchored") ~= nil
	end, "it's open again once the search is cleared")
	assert(rowWithKey(properties, "Category Behavior").Expanded == true, "as it was before the search")

	-- With attributes shown, a search that matches nothing shows no rows, so "No properties found" can show
	properties._settings.Properties.ShowAttributes = true
	properties.Refresh()
	properties.Query:set("nothing matches this")
	task.wait(0.05)
	assert(#properties.Rows:get() == 0, `no empty Attributes heading ({#properties.Rows:get()} rows)`)
end

---------------------------------------------------------------------------------------------------
-- Tags that a script adds or removes show up when checked

do
	local properties, selection = newProperties(newServer(accepted))
	local tagged = newObject("Tagged")
	selection:Set({ tagged })
	waitFor(function()
		return rowWithKey(properties, "AddTag") ~= nil
	end, "rows are made")
	properties:CheckTags()
	task.wait()
	assert(rowWithKey(properties, "Tag Enemy") == nil, "no tag yet")
	tagged:AddTag("Enemy")
	properties:CheckTags()
	waitFor(function()
		return rowWithKey(properties, "Tag Enemy") ~= nil
	end, "a tag added by a script appears")
	tagged:RemoveTag("Enemy")
	properties:CheckTags()
	waitFor(function()
		return rowWithKey(properties, "Tag Enemy") == nil
	end, "and goes when it's removed")
end

---------------------------------------------------------------------------------------------------
-- The client view reads values that physics changes every so often, while the window is shown

do
	local properties, selection, scope = newProperties(newServer(accepted))
	selection:Set({ newObject("Falling", { Position = roblox.Vector3.new(0, 10, 0), Anchored = false }) })
	waitFor(function()
		return rowWithKey(properties, "Part.Position") ~= nil
	end, "rows are made")

	local before = heartbeat:Count()
	local observing = scope:Child()
	local reads, shown = 0, true
	properties:Observe(observing, rowWithKey(properties, "Part.Position"), function()
		reads += 1
	end, function()
		return shown
	end)
	assert(heartbeat:Count() == before + 1, "Position is read again every so often")
	for _ = 1, 3 do
		heartbeat:Fire(0.1)
	end
	assert(reads == 1, `about every quarter of a second ({reads} reads)`)
	shown = false
	for _ = 1, 10 do
		heartbeat:Fire(0.1)
	end
	assert(reads == 1, "not while the window is hidden")
	observing:Destroy()
	assert(heartbeat:Count() == before, "it stops with the row")

	properties:Observe(observing, rowWithKey(properties, "Part.Anchored"), function() end)
	assert(heartbeat:Count() == before, "values physics doesn't change aren't read again")
end

print("Properties store checks passed")
