--!strict
--[[
	Server version of ClientAccess. Values are fetched and then polled.

	Polls only refresh what Properties shows: the instances it compares, which are the first
	MaxConflictCheck (a setting) of each class. Every selected instance, up to FETCH_LIMIT, is
	fetched once when the selection changes, and again by Update before an edit that needs it.
]]

local RemoteInstance = require(script.Parent.RemoteInstance)
local Server = require(script.Parent.Server)
local Settings = require(script.Parent.Settings)
local Scope = require(script.Parent.Parent.Core.Scope)
local Signal = require(script.Parent.Parent.Core.Signal)

type RemoteInstance = RemoteInstance.RemoteInstance

-- What it reads of the API: each class's properties, and the class it inherits from
type Class = { Properties: { { Name: string } }, Superclass: Class? }
export type Api = { Classes: { [string]: Class } }

-- What the server's inspect request replies with for each instance
type Result = {
	Id: number,
	Values: { [string]: any },
	Failed: { string },
	Attributes: { [string]: any },
	Tags: { string },
	Chain: { RemoteInstance.Description },
}

local LIMIT = 50 -- Instances per request, the most the server inspects at once
local FETCH_LIMIT = 500

local ServerAccess = {}
ServerAccess.__index = ServerAccess

type Data = {
	_api: Api,
	_names: { [string]: { string } }, -- [class name] = the names of its readable properties
	_items: { RemoteInstance }, -- The selection being shown
	_version: number, -- Increased whenever the selection changes
	--- Fired with instances that no longer exist
	Missing: Signal.Signal,
	-- The functions Properties calls, without self (see Properties.Access)
	prepare: (items: { RemoteInstance }, callback: () -> ()) -> (),
	read: (object: RemoteInstance, name: string) -> (boolean, any),
	attribute: (object: RemoteInstance, name: string) -> any,
	attributes: (object: RemoteInstance) -> { [string]: any },
	tags: (object: RemoteInstance) -> { string },
	observe: (
		scope: Scope.Scope,
		object: RemoteInstance,
		name: string,
		isAttribute: boolean,
		callback: () -> ()
	) -> (),
	observeAttributes: (scope: Scope.Scope, object: RemoteInstance, callback: (name: string) -> ()) -> (),
	change: (callback: () -> ()) -> (),
}
export type ServerAccess = typeof(setmetatable({} :: Data, ServerAccess))

--- Creates the access for the classes in the given API.
function ServerAccess.new(api: Api): ServerAccess
	local self: ServerAccess = setmetatable({
		_api = api,
		_names = {},
		_items = {},
		_version = 0,
		Missing = Signal.new(),
	} :: any, ServerAccess)

	-- Called without self, like ClientAccess
	self.prepare = function(items: { RemoteInstance }, callback: () -> ())
		self:_prepare(items, callback)
	end
	self.read = function(object: RemoteInstance, name: string): (boolean, any)
		local data = object.Data
		if not data or data.Failed[name] then
			return false, nil
		end
		return true, data.Values[name]
	end
	self.attribute = function(object: RemoteInstance, name: string): any
		local data = object.Data
		return data and data.Attributes[name]
	end
	self.attributes = function(object: RemoteInstance): { [string]: any }
		local data = object.Data
		return (data and data.Attributes) or {}
	end
	self.tags = function(object: RemoteInstance): { string }
		local data = object.Data
		return (data and data.Tags) or {}
	end
	self.observe = function(
		scope: Scope.Scope,
		object: RemoteInstance,
		name: string,
		isAttribute: boolean,
		callback: () -> ()
	)
		scope:Add(self:_changed(object):Connect(function(changedName, changedAttribute)
			if changedName == name and changedAttribute == isAttribute then
				callback()
			end
		end))
	end
	self.observeAttributes = function(scope: Scope.Scope, object: RemoteInstance, callback: (name: string) -> ())
		scope:Add(self:_changed(object):Connect(function(name, isAttribute)
			if isAttribute then
				callback(name)
			end
		end))
	end
	self.change = function() end
	return self
end

function ServerAccess._changed(_self: ServerAccess, object: RemoteInstance): Signal.Signal
	local changed = object.Changed or Signal.new()
	object.Changed = changed
	return changed
end

-- The readable properties of a class, including those it inherits
function ServerAccess._namesOf(self: ServerAccess, className: string): { string }
	if not self._names[className] then
		local names = {}
		local class: Class? = self._api.Classes[className]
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

local function apply(self: ServerAccess, result: Result)
	local object = RemoteInstance.byId(result.Id)
	if not object then
		return
	end
	local old = object.Data
	local failed: { [string]: boolean } = {}
	for _, name in result.Failed do
		failed[name] = true
	end
	for name, value in result.Values do
		if type(value) == "table" and value.DexChain then
			result.Values[name] = RemoteInstance.fromChain(value.DexChain)
		end
	end
	local data: RemoteInstance.Fetched = { Values = result.Values, Failed = failed, Attributes = result.Attributes, Tags = result.Tags }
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
function ServerAccess._fetch(self: ServerAccess, items: { RemoteInstance }, first: number?): boolean
	local from = first or 1
	local ids: { number }, names: { [string]: { string } } = {}, {}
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
	local received: { [number]: boolean } = {}
	for _, result: Result in results do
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
function ServerAccess._fetchAll(self: ServerAccess, list: { RemoteInstance }, version: number?): boolean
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
function ServerAccess._shown(_self: ServerAccess, items: { RemoteInstance }, limit: number?): { RemoteInstance }
	local count = limit or Settings.Properties.MaxConflictCheck
	local shown: { RemoteInstance }, counts: { [string]: number } = {}, {}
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
function ServerAccess._prepare(self: ServerAccess, items: { RemoteInstance }, callback: () -> ())
	self._version += 1
	local version = self._version
	self._items = items
	task.spawn(function()
		local shown = self:_shown(items)
		if not self:_fetchAll(shown, version) then
			return
		end
		callback()
		local isShown: { [RemoteInstance]: boolean }, rest: { RemoteInstance } = {}, {}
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
function ServerAccess.Update(self: ServerAccess, objects: { RemoteInstance })
	self:_fetchAll(table.move(objects, 1, math.min(#objects, FETCH_LIMIT), 1, {}))
end

--- Yields. Fetches the values Properties shows again (see _shown, limit replaces the setting).
--- Stops if the selection changes meanwhile.
function ServerAccess.Poll(self: ServerAccess, limit: number?)
	self:_fetchAll(self:_shown(self._items, limit), self._version)
end

return ServerAccess
