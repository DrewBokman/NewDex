--[[
	Server version of ClientAccess. Values are fetched and then polled.

	Polls only refresh what Properties shows: the instances it compares, which are the first
	MaxConflictCheck (a setting) of each class. Every selected instance, up to FETCH_LIMIT, is
	fetched once when the selection changes, and again by Update before an edit that needs it.
]]

local RemoteInstance = require(script.Parent.RemoteInstance)
local Server = require(script.Parent.Server)
local Settings = require(script.Parent.Settings)
local Signal = require(script.Parent.Parent.Core.Signal)

local LIMIT = 50 -- Instances per request, the most the server inspects at once
local FETCH_LIMIT = 500

local ServerAccess = {}
ServerAccess.__index = ServerAccess

--- Creates the access for the classes in the given API.
function ServerAccess.new(api)
	local self = setmetatable({ _api = api, _names = {}, _items = {}, _version = 0 }, ServerAccess)
	--- Fired with instances that no longer exist
	self.Missing = Signal.new()

	-- Called without self, like ClientAccess
	self.prepare = function(items, callback)
		self:_prepare(items, callback)
	end
	self.read = function(object, name)
		local data = object.Data
		if not data or data.Failed[name] then
			return false, nil
		end
		return true, data.Values[name]
	end
	self.attribute = function(object, name)
		return object.Data and object.Data.Attributes[name]
	end
	self.attributes = function(object)
		return object.Data and object.Data.Attributes or {}
	end
	self.tags = function(object)
		return object.Data and object.Data.Tags or {}
	end
	self.observe = function(scope, object, name, isAttribute, callback)
		scope:Add(self:_changed(object):Connect(function(changedName, changedAttribute)
			if changedName == name and changedAttribute == isAttribute then
				callback()
			end
		end))
	end
	self.observeAttributes = function(scope, object, callback)
		scope:Add(self:_changed(object):Connect(function(name, isAttribute)
			if isAttribute then
				callback(name)
			end
		end))
	end
	self.change = function() end
	return self
end

function ServerAccess:_changed(object)
	object.Changed = object.Changed or Signal.new()
	return object.Changed
end

-- The readable properties of a class, including those it inherits
function ServerAccess:_namesOf(className)
	if not self._names[className] then
		local names = {}
		local class = self._api.Classes[className]
		while class do
			for _, property in class.Properties do
				table.insert(names, property.Name)
			end
			class = class.Superclass
		end
		self._names[className] = names
	end
	return self._names[className]
end

local function apply(self, result)
	local object = RemoteInstance.byId(result.Id)
	if not object then
		return
	end
	local old = object.Data
	local failed = {}
	for _, name in result.Failed do
		failed[name] = true
	end
	for name, value in result.Values do
		if type(value) == "table" and value.DexChain then
			result.Values[name] = RemoteInstance.fromChain(value.DexChain)
		end
	end
	local data = { Values = result.Values, Failed = failed, Attributes = result.Attributes, Tags = result.Tags }
	object.Data = data
	RemoteInstance.fromChain(result.Chain)

	if old then
		local changed = self:_changed(object)
		for _, name in self:_namesOf(object.ClassName) do
			if old.Values[name] ~= data.Values[name] then
				changed:Fire(name, false)
			end
		end
		for name, value in data.Attributes do
			if old.Attributes[name] ~= value then
				changed:Fire(name, true)
			end
		end
		for name in old.Attributes do
			if data.Attributes[name] == nil then
				changed:Fire(name, true)
			end
		end
	end
end

-- Fetches the values of instances. Returns whether that succeeded.
function ServerAccess:_fetch(items, first: number?): boolean
	local from = first or 1
	local ids, names = {}, {}
	for index = from, math.min(#items, from + LIMIT - 1) do
		table.insert(ids, items[index].Id)
		names[items[index].ClassName] = self:_namesOf(items[index].ClassName)
	end
	if #ids == 0 then
		return true
	end
	local ok, results = Server.request("inspect", ids, names)
	if not ok then
		return false
	end
	local received = {}
	for _, result in results do
		received[result.Id] = true
		apply(self, result)
	end
	for _, id in ids do
		local object = RemoteInstance.byId(id)
		if object and not received[id] then
			self.Missing:Fire(object)
		end
	end
	return true
end

--- Yields. Fetches the values of every instance in list, LIMIT at a time. When version is given, stops
--- once the selection changes from that version. Returns whether it got to the end.
function ServerAccess:_fetchAll(list, version: number?): boolean
	for first = 1, #list, LIMIT do
		if version and version ~= self._version then
			return false
		end
		self:_fetch(list, first)
	end
	return version == nil or version == self._version
end

--- The instances Properties shows values of, in selection order: the first limit of each class. Properties
--- compares that many instances for each class's rows, and the first of a class decides which rows it has.
--- That also covers the first limit of every class they inherit from, and of the whole selection. limit
--- defaults to the MaxConflictCheck setting. At most FETCH_LIMIT.
function ServerAccess:_shown(items, limit: number?)
	local count = limit or Settings.Properties.MaxConflictCheck
	local shown, counts = {}, {}
	for _, item in items do
		if #shown >= FETCH_LIMIT then
			break
		end
		local seen = counts[item.ClassName] or 0
		if seen < count then
			counts[item.ClassName] = seen + 1
			table.insert(shown, item)
		end
	end
	return shown
end

--- Fetches what Properties shows, then calls callback, then fetches the rest of the selection for edits.
--- An older selection's fetches stop when a new one is prepared.
function ServerAccess:_prepare(items, callback)
	self._version += 1
	local version = self._version
	self._items = items
	task.spawn(function()
		local shown = self:_shown(items)
		if not self:_fetchAll(shown, version) then
			return
		end
		callback()
		local isShown, rest = {}, {}
		for _, item in shown do
			isShown[item] = true
		end
		for index = 1, math.min(#items, FETCH_LIMIT) do
			if not isShown[items[index]] then
				table.insert(rest, items[index])
			end
		end
		self:_fetchAll(rest, version)
	end)
end

--- Yields. Needed before editing part of a value.
function ServerAccess:Update(objects)
	self:_fetchAll(table.move(objects, 1, math.min(#objects, FETCH_LIMIT), 1, {}))
end

--- Yields. Fetches the values Properties shows again (see _shown, limit replaces the setting).
--- Stops if the selection changes meanwhile.
function ServerAccess:Poll(limit: number?)
	self:_fetchAll(self:_shown(self._items, limit), self._version)
end

return ServerAccess
