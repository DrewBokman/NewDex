--!strict
--[[
	Row kinds: Category, Property, Tag, AddTag, AddAttribute, Sound
	Property rows are also used for attributes, and for parts of a value like Position.X
]]

local RunService = game:GetService("RunService")

local Batch = require(script.Parent.Parent.Core.Batch)
local PropertyTypes = require(script.Parent.PropertyTypes)
local Scope = require(script.Parent.Parent.Core.Scope)
local Selection = require(script.Parent.Selection)
local Server = require(script.Parent.Server)
local Signal = require(script.Parent.Parent.Core.Signal)
local State = require(script.Parent.Parent.Core.State)

type ValueType = PropertyTypes.ValueType

-- The settings it reads and changes (see Stores.Settings)
export type Settings = {
	Properties: {
		MaxConflictCheck: number,
		ShowDeprecated: boolean,
		ShowHidden: boolean,
		ShowAttributes: boolean,
		MaxAttributes: number,
	},
}

-- What it reads of the API
export type ApiProperty = {
	Name: string,
	Class: string, -- The class that has it
	Category: string,
	ValueType: ValueType,
	Tags: { [string]: boolean },
}
export type ApiClass = { Name: string, Superclass: ApiClass?, Properties: { ApiProperty } }
export type Api = {
	Classes: { [string]: ApiClass },
	CategoryOrder: { [string]: number }, -- [category] = where it's listed
}
-- What it reads of the reflection metadata: [class name] = { [property name] = where it's listed }
export type RMD = { PropertyOrders: { [string]: { [string]: number } } }

--[[
	How Properties reads and changes instances: ClientAccess, or a ServerAccess. The functions are called
	without self. Only a ServerAccess has Poll and Update, which are methods: Poll fetches the values shown
	again, and Update fetches every value of objects before part of one is changed.
]]
export type Access = {
	prepare: (items: { any }, callback: () -> ()) -> (),
	read: (object: any, name: string) -> (boolean, any),
	attribute: (object: any, name: string) -> any,
	attributes: (object: any) -> { [string]: any },
	tags: (object: any) -> { string },
	observe: (scope: Scope.Scope, object: any, name: string, isAttribute: boolean, callback: () -> ()) -> (),
	observeAttributes: (scope: Scope.Scope, object: any, callback: (name: string) -> ()) -> (),
	change: (callback: () -> ()) -> (),
	Poll: ((self: any, limit: number?) -> ())?,
	Update: ((self: any, objects: { any }) -> ())?,
}

--[[
	A row of a property, an attribute or a part of a value. Objects are the instances it's for, Path the
	parts of the value it changes (empty for the whole value), and Generation the selection it's from.
	Attribute is the type of an attribute's value, as typeof gives it.
]]
export type PropertyRow = {
	Kind: string,
	Key: string,
	Text: string,
	Name: string,
	Category: string,
	Order: number,
	Type: ValueType,
	RootType: ValueType, -- The type of the whole value
	Path: { string },
	Objects: { any },
	Generation: number,
	Attribute: string?,
	ReadOnly: boolean?,
	Parts: { PropertyRow }?, -- Cached rows of its parts, so they can be compared
	Depth: number?,
	Expandable: boolean?,
	Expanded: boolean?,
}

-- A row of any kind. Property rows have the fields of PropertyRow.
export type Row = {
	Kind: string,
	Key: string,
	Text: string,
	Expanded: boolean?,
	Expandable: boolean?,
	Depth: number?,
	Objects: { any }?,
	Name: string?,
	Category: string?,
	Order: number?,
	Type: ValueType?,
	RootType: ValueType?,
	Path: { string }?,
	Generation: number?,
	Attribute: string?,
	ReadOnly: boolean?,
	Parts: { PropertyRow }?,
}

-- A change to one instance, and whether this client could make it
type Write = { Object: any, Root: any, Applied: boolean?, Problem: string? }
type Failure = { Object: any, Reason: string }

local PARALLEL_LIMIT = 32 -- Server requests in flight at once, when a change is made to many instances
local PHYSICS_INTERVAL = 0.25 -- Seconds between reads of values that physics changes, in the client view
-- Properties that physics changes without firing a changed signal, so the client view reads them again
local PHYSICS_PROPERTIES: { [string]: boolean } = {
	Position = true,
	CFrame = true,
	Orientation = true,
	Rotation = true,
	AssemblyLinearVelocity = true,
	AssemblyAngularVelocity = true,
	AssemblyCenterOfMass = true,
	Velocity = true,
	RotVelocity = true,
	WorldPivot = true,
	WorldPosition = true,
	WorldCFrame = true,
	WorldOrientation = true,
	WorldAxis = true,
	WorldSecondaryAxis = true,
	TransformedCFrame = true,
	TransformedWorldCFrame = true,
}

local Properties = {}
Properties.__index = Properties

type Data = {
	Rows: State.State<{ Row }>,
	Query: State.State<string>,
	Loading: State.State<boolean>,
	Problem: Signal.Signal,
	--- Reads the selection again, then rebuilds the rows
	Refresh: () -> (),
	_update: () -> (),
	_access: Access,
	_selection: Selection.Selection,
	_settings: Settings,
	_api: Api,
	_rmd: RMD,
	_descriptors: { PropertyRow },
	_expanded: { [string]: boolean },
	_searchCollapsed: { [string]: boolean },
	_generation: number,
	_shownTags: { string },
	_readable: { [string]: boolean },
	_types: { [string]: string },
	_writing: boolean?,
}
export type Properties = typeof(setmetatable({} :: Data, Properties))

--- Returns whether two rows look the same.
function Properties.isSameRow(a: Row, b: Row): boolean
	return a.Key == b.Key and a.Objects == b.Objects and a.Expanded == b.Expanded and a.Type == b.Type
end

--- Whether two lists hold the same instances in the same order
local function isSameList(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for index, item in a do
		if item ~= b[index] then
			return false
		end
	end
	return true
end

--- The name of what a row changes, like Position.X
local function labelOf(row: PropertyRow): string
	return table.concat({ row.Name, table.unpack(row.Path) }, ".")
end

--- Removes where an error was raised from its message, which only matters to Dex's own code
local function clean(reason: any): string
	return (string.gsub(tostring(reason), "^[^\n]-:%d+: ", ""))
end

--- Whether a server error means the instance or value only exists on this client, so it reached the server as nil
local function isClientOnly(reason: any): boolean
	local text = tostring(reason)
	return string.find(text, "must be an instance", 1, true) ~= nil
		or string.find(text, "isn't on the server", 1, true) ~= nil
end

--[[
	Why a change to one instance failed, or nil if it was made.
	applied: whether this client made the change. nil in the server view, where only the server does.
	localProblem: why this client couldn't, if it couldn't.
	ok, result: what Server.invoke returned.
]]
function Properties.writeProblem(applied: boolean?, localProblem: string?, ok: boolean, result: any): string?
	if applied or (ok and result ~= false) then
		return nil
	elseif not ok and not (localProblem and isClientOnly(result)) then
		return clean(result)
	end
	return localProblem or "The server refused the change."
end

--[[
	Calls run(item) for every item and returns once all of them are done. Up to PARALLEL_LIMIT run at
	once, as each may wait for the server. An error in one is reported without stopping the others.
]]
local function each<T>(items: { T }, run: (T) -> ())
	local total, claimed, running = #items, 0, 0
	local caller, waiting = coroutine.running(), false
	local function work()
		while claimed < total do
			claimed += 1
			local item = items[claimed]
			local ok, problem: any = pcall(run :: any, item)
			if not ok then
				task.spawn(error, problem, 0)
			end
		end
		running -= 1
		if running == 0 and waiting then
			waiting = false
			if coroutine.status(caller) == "suspended" then
				task.spawn(caller)
			end
		end
	end
	for _ = 1, math.min(total, PARALLEL_LIMIT) do
		running += 1
		task.spawn(work)
	end
	if running > 0 then
		waiting = true
		coroutine.yield()
	end
end

--- access is ClientAccess or a ServerAccess
function Properties.new(
	scope: Scope.Scope,
	selection: Selection.Selection,
	settings: Settings,
	api: Api,
	rmd: RMD,
	access: Access
): Properties
	local self: Properties = setmetatable({
		Rows = State.value({} :: { Row }),
		Query = State.value(""),
		--- True while the values of a new selection are fetched from the server. Rows is empty meanwhile.
		Loading = State.value(false),
		--- Fired with a row's key and a message when a change to it couldn't be made
		Problem = Signal.new(),
		_access = access,
		_selection = selection,
		_settings = settings,
		_api = api,
		_rmd = rmd,
		_descriptors = {},
		_expanded = {
			["Category Surface"] = false,
			["Category Surface Inputs"] = false,
			["Sound.SoundId"] = true,
			["AudioPlayer.Asset"] = true,
		},
		_searchCollapsed = {}, -- Categories closed during a search, until the search is cleared
		_generation = 0, -- Goes up when other instances are selected, rows of an older selection can't be changed
		_shownTags = {}, -- The tags the rows were made with, to notice when a script changes them
		_readable = {},
		_types = {},
		Refresh = function() end,
		_update = function() end,
	} :: Data, Properties)

	self._update = Batch(scope, 0, function()
		self:_rebuild()
	end)
	local collect = Batch(scope, 0, function()
		access.prepare(selection.Items:get(), function()
			if not scope:IsDestroyed() then
				self:_collect()
				self.Loading:set(false)
				self:_rebuild()
			end
		end)
	end)
	self.Refresh = collect

	local watchers = scope:Child()
	local refreshLater = Batch(scope, 0.2, collect)
	local lastItems = selection.Items:get()
	scope:Add(selection.Items:onChange(function(items)
		-- Selecting the same instances again keeps the rows, as they're still for what's selected
		local isNew = not isSameList(items, lastItems)
		lastItems = items
		if isNew then
			self._generation += 1
		end
		if isNew and access.Poll then
			-- The server's values take a while to arrive. Until then the old rows are gone, so they can't be changed.
			self._descriptors = {}
			self.Loading:set(#items > 0)
			self.Rows:set({})
		end
		watchers:Clear()
		for index = 1, math.min(#items, settings.Properties.MaxConflictCheck) do
			access.observeAttributes(watchers, items[index], function(name)
				-- Rows only need rebuilding if it's new, removed or a different type
				local known = self._types[name]
				local value = access.attribute(items[index], name)
				if settings.Properties.ShowAttributes and (not known or typeof(value) ~= known) then
					refreshLater()
				end
			end)
		end
		collect()
	end))
	scope:Add(self.Query:onChange(function(query)
		if query == "" then
			table.clear(self._searchCollapsed)
		end
		self._update()
	end))
	return self
end

-- Same for every instance of a class
function Properties._canRead(self: Properties, object: any, property: ApiProperty): boolean
	if self._access.Poll then
		return (self._access.read(object, property.Name)) -- Might not be fetched yet
	end
	local key = `{property.Class}.{property.Name}`
	local readable = self._readable[key]
	if readable == nil then
		readable = (self._access.read(object, property.Name))
		self._readable[key] = readable
	end
	return readable
end

function Properties._collect(self: Properties)
	local settings = self._settings.Properties
	local items = self._selection.Items:get()
	local byClass: { [string]: { any } }, classes: { ApiClass } = {}, {}

	for _, instance in items do
		local class: ApiClass? = self._api.Classes[instance.ClassName]
		while class do
			if not byClass[class.Name] then
				byClass[class.Name] = {}
				table.insert(classes, class)
			end
			table.insert(byClass[class.Name], instance)
			class = class.Superclass
		end
	end

	local descriptors: { PropertyRow } = {}
	for _, class in classes do
		local objects = byClass[class.Name]
		local order = self._rmd.PropertyOrders[class.Name] or {}
		for _, property in class.Properties do
			local tags = property.Tags
			if
				(settings.ShowDeprecated or not tags.Deprecated)
				and (settings.ShowHidden or not tags.Hidden)
				and self:_canRead(objects[1], property)
			then
				table.insert(descriptors, {
					Kind = "Property",
					Key = `{class.Name}.{property.Name}`,
					Name = property.Name,
					Text = property.Name,
					Category = property.Category,
					Order = order[property.Name] or 9999,
					Type = property.ValueType,
					RootType = property.ValueType,
					Path = {},
					ReadOnly = tags.ReadOnly == true,
					Objects = objects,
					Generation = self._generation,
				})
			end
		end
	end

	table.clear(self._types)
	if settings.ShowAttributes then
		local count = 0
		for index = 1, math.min(#items, settings.MaxConflictCheck) do
			for name, value in self._access.attributes(items[index]) do
				local typeName = typeof(value)
				if self._types[name] or count >= settings.MaxAttributes then
					continue
				end
				count += 1
				self._types[name] = typeName
				local valueType = PropertyTypes.fromValue(value)
				table.insert(descriptors, {
					Kind = "Property",
					Key = `Attribute {name} {typeName}`,
					Name = name,
					Text = name,
					Category = "Attributes",
					Order = 0,
					Attribute = typeName,
					Type = valueType,
					RootType = valueType,
					Path = {},
					Objects = items,
					Generation = self._generation,
				})
			end
		end
	end

	local categories = self._api.CategoryOrder
	table.sort(descriptors, function(a, b)
		local first, second = categories[a.Category] or 9999, categories[b.Category] or 9999
		if first ~= second then
			return first < second
		elseif a.Order ~= b.Order then
			return a.Order < b.Order
		end
		local aText, bText = string.lower(a.Text), string.lower(b.Text)
		if aText ~= bText then
			return aText < bText
		end
		return a.Key < b.Key
	end)
	self._descriptors = descriptors
end

-- Cached so they can be compared
function Properties._parts(_self: Properties, parent: PropertyRow): { PropertyRow }
	local cached = parent.Parts
	if cached then
		return cached
	end
	local parts: { PropertyRow } = {}
	local components: { PropertyTypes.Component } = PropertyTypes.components(parent.Type.Name) or {}
	for _, component in components do
		local path = table.clone(parent.Path)
		table.insert(path, component.Name)
		local part = table.clone(parent)
		part.Key = `{parent.Key}.{component.Name}`
		part.Text = component.Name
		part.Type = { Name = component.Type, Category = "DataType" }
		part.Path = path
		part.Parts = nil
		table.insert(parts, part)
	end
	parent.Parts = parts
	return parts
end

--- The tags of the instances Properties compares, sorted, each once
function Properties._tags(self: Properties, items: { any }): { string }
	local tags: { string }, seen: { [string]: boolean } = {}, {}
	for index = 1, math.min(#items, self._settings.Properties.MaxConflictCheck) do
		for _, tag in self._access.tags(items[index]) do
			if not seen[tag] then
				seen[tag] = true
				table.insert(tags, tag)
			end
		end
	end
	table.sort(tags)
	return tags
end

function Properties._rebuild(self: Properties)
	if self.Loading:get() then
		self.Rows:set({}) -- The rows of the new selection aren't known yet
		return
	end
	local rows: { Row } = {}
	local items = self._selection.Items:get()
	local query = string.lower(self.Query:get())
	local category: string?, open = nil, false

	local function heading(name: string)
		local key = `Category {name}`
		-- A search opens every category, unless one was closed during it
		open = if query ~= "" then not self._searchCollapsed[key] else self._expanded[key] ~= false
		category = name
		table.insert(rows, { Kind = "Category", Key = key, Text = name, Expanded = open })
	end
	local function add(descriptor: PropertyRow, depth: number)
		local row = table.clone(descriptor)
		local parts = self:_parts(descriptor)
		row.Depth = depth
		row.Expandable = #parts > 0 or row.Key == "Sound.SoundId" or row.Key == "AudioPlayer.Asset"
		row.Expanded = row.Expandable and self._expanded[row.Key] == true
		table.insert(rows, row)
		if row.Expanded then
			for _, part in parts do
				add(part, depth + 1)
			end
			if #parts == 0 then
				table.insert(rows, {
					Kind = "Sound",
					Key = `{row.Key} Preview`,
					Text = "Preview",
					Depth = depth + 1,
					Objects = row.Objects,
				})
			end
		end
	end
	local function matches(text: string): boolean
		return query == "" or string.find(string.lower(text), query, 1, true) ~= nil
	end

	for _, descriptor in self._descriptors do
		if matches(descriptor.Text) and descriptor.Category ~= "Attributes" then
			if descriptor.Category ~= category then
				heading(descriptor.Category)
			end
			if open then
				add(descriptor, 0)
			end
		end
	end

	self._shownTags = {}
	if #items > 0 then
		self._shownTags = self:_tags(items)
		local tags: { string } = {}
		for _, tag in self._shownTags do
			if matches(tag) then
				table.insert(tags, tag)
			end
		end
		if query == "" or #tags > 0 then
			heading("Tags")
			if open then
				for _, tag in tags do
					table.insert(rows, { Kind = "Tag", Key = `Tag {tag}`, Text = tag, Objects = items })
				end
				if query == "" then
					table.insert(rows, { Kind = "AddTag", Key = "AddTag", Text = "Add tag" })
				end
			end
		end

		local shown = self._settings.Properties.ShowAttributes
		local attributes: { PropertyRow } = {}
		if shown then
			for _, descriptor in self._descriptors do
				if descriptor.Category == "Attributes" and matches(descriptor.Text) then
					table.insert(attributes, descriptor)
				end
			end
		end
		-- A search only lists the heading if an attribute matches, so "No properties found" can show
		if query == "" or #attributes > 0 then
			heading("Attributes")
			rows[#rows].Expanded = shown and open
			if shown and open then
				for _, descriptor in attributes do
					add(descriptor, 0)
				end
				if query == "" then
					table.insert(rows, { Kind = "AddAttribute", Key = "AddAttribute", Text = "Add attribute" })
				end
			end
		end
	end

	self.Rows:set(rows)
end

--- Rebuilds the rows if a script added or removed a tag of the selected instances since they were made.
--- Nothing says when that happens, so the Properties app calls this every so often while it's shown.
function Properties.CheckTags(self: Properties)
	local items = self._selection.Items:get()
	if self.Loading:get() or #items == 0 then
		return
	end
	local tags, shown = self:_tags(items), self._shownTags
	local changed = #tags ~= #shown
	if not changed then
		for index, tag in tags do
			if tag ~= shown[index] then
				changed = true
				break
			end
		end
	end
	if changed then
		self._update()
	end
end

--- Opens or closes a category or an expandable row. During a search, a category closes until the search
--- is cleared. The Attributes category also turns the ShowAttributes setting on or off.
function Properties.Toggle(self: Properties, row: Row)
	if row.Key == "Category Attributes" then
		self._settings.Properties.ShowAttributes = not row.Expanded
		self._expanded[row.Key] = true
		self.Refresh()
		return
	elseif row.Kind == "Category" and self.Query:get() ~= "" then
		self._searchCollapsed[row.Key] = row.Expanded == true
		self._update()
		return
	end
	self._expanded[row.Key] = not row.Expanded
	self._update()
end

function Properties._readRoot(self: Properties, row: PropertyRow, object: any): any
	if row.Attribute then
		local value = self._access.attribute(object, row.Name)
		return if typeof(value) == row.Attribute then value else nil
	end
	local ok, value = self._access.read(object, row.Name)
	return if ok then value else nil
end

--- Returns a property of an instance, or nil if it can't be read.
function Properties.Get(self: Properties, object: any, name: string): any
	local ok, value = self._access.read(object, name)
	return if ok then value else nil
end

--- Returns the value, and true if the selected instances differ
function Properties.Read(self: Properties, row: PropertyRow): (any, boolean)
	local first: any = nil
	for index = 1, math.min(#row.Objects, self._settings.Properties.MaxConflictCheck) do
		local value = PropertyTypes.getPath(self:_readRoot(row, row.Objects[index]), row.Path)
		if index == 1 then
			first = value
		elseif row.Type.Name == "PhysicalProperties" and #row.Path == 0 then
			if (value == nil) ~= (first == nil) then
				return nil, true
			end
		elseif value ~= first then
			return nil, true
		end
	end
	return first, false
end

--[[
	Calls the callback when the value of a row may have changed, until the scope is destroyed or cleared.
	In the client view, values that physics changes fire nothing, so they're read again every
	PHYSICS_INTERVAL, while isShown (if given) returns true.
]]
function Properties.Observe(
	self: Properties,
	scope: Scope.Scope,
	row: PropertyRow,
	callback: () -> (),
	isShown: (() -> boolean)?
)
	for index = 1, math.min(#row.Objects, self._settings.Properties.MaxConflictCheck) do
		self._access.observe(scope, row.Objects[index], row.Name, row.Attribute ~= nil, callback)
	end
	if not self._access.Poll and not row.Attribute and PHYSICS_PROPERTIES[row.Name] then
		local elapsed = 0
		scope:Connect(RunService.Heartbeat, function(deltaTime: number)
			elapsed += deltaTime
			if elapsed >= PHYSICS_INTERVAL then
				elapsed = 0
				if not isShown or isShown() then
					callback()
				end
			end
		end)
	end
end

--[[
	Writes to every selected instance, even if one fails. Changes are made on this client first, then sent
	to the server for all instances at once. Problem fires if any of them couldn't be changed, and when the
	row is from a selection that has since changed, as its instances aren't the ones shown anymore.
]]
function Properties.Write(self: Properties, row: PropertyRow, value: any)
	if row.Generation ~= nil and row.Generation ~= self._generation then
		self.Problem:Fire(row.Key, `Couldn't change {labelOf(row)}: the selection changed.`)
		return
	end
	task.spawn(function()
		-- One write at a time, editing part of a value needs the last one, and the server gets them in order
		while self._writing do
			task.wait()
		end
		self._writing = true
		local ok, problem = pcall(self._write, self, row, value)
		self._writing = false
		if not ok then
			warn(`Dex couldn't change {row.Name}: {problem}`)
		end
		local poll = self._access.Poll
		if poll then
			poll(self._access)
		end
	end)
end

--- Yields. Does the work of Write, then reports the instances that couldn't be changed.
function Properties._write(self: Properties, row: PropertyRow, value: any)
	local label = labelOf(row)
	local update = self._access.Update
	if update and #row.Path > 0 then
		pcall(update :: any, self._access, row.Objects)
	end

	local writes: { Write }, failures: { Failure } = {}, {}
	for _, object in row.Objects do
		local ok, root = pcall(function(): any
			if #row.Path == 0 then
				return value
			end
			local current = self:_readRoot(row, object)
			if current == nil and row.RootType.Name == "PhysicalProperties" then
				current = PhysicalProperties.new((select(2, self._access.read(object, "Material"))))
			end
			return PropertyTypes.withPath(row.RootType.Name, current, row.Path, value)
		end)
		if not ok then
			table.insert(failures, { Object = object, Reason = clean(root) })
			continue
		end
		-- The server view's access doesn't call this, so applied stays nil there
		local write: Write = { Object = object, Root = root, Applied = nil, Problem = nil }
		self._access.change(function()
			local done, problem = pcall(function()
				if row.Attribute then
					object:SetAttribute(row.Name, root)
				else
					(object :: any)[row.Name] = root
				end
			end)
			write.Applied, write.Problem = done, if done then nil else clean(problem)
		end)
		table.insert(writes, write)
	end

	each(writes, function(write: Write)
		local object, root = write.Object, write.Root
		local ok: boolean, result: any
		if root == nil then
			ok, result = Server.invoke("Clear", object, row.Name, row.Attribute ~= nil)
		else
			local action = if row.Attribute then "SetPropertyAttribute" else "SetProperty"
			ok, result = Server.invoke(action, object, row.Name, root)
		end
		local reason = Properties.writeProblem(write.Applied, write.Problem, ok, result)
		if reason then
			table.insert(failures, { Object = object, Reason = reason })
		elseif not ok and not isClientOnly(result) and not Server.isPortable() then
			-- Made here, refused by the server: other players won't see it
			warn(`Dex changed {label} of {object.Name} only on this client: {clean(result)}`)
		end
	end)

	if #failures == 0 then
		return
	end
	for _, failure in failures do
		warn(`Dex couldn't change {label} of {failure.Object.Name}: {failure.Reason}`)
	end
	self.Problem:Fire(
		row.Key,
		if #failures == 1
			then `Couldn't change {label}: {failures[1].Reason}`
			else `Couldn't change {label} on {#failures} instances. The reasons are in the Console.`
	)
end

--- Returns a new custom value for a row of type PhysicalProperties.
function Properties.DefaultPhysical(self: Properties, row: PropertyRow): PhysicalProperties
	local _, material = self._access.read(row.Objects[1], "Material")
	return PhysicalProperties.new(material)
end

function Properties.HasAttribute(self: Properties, name: string): boolean
	for _, object in self._selection.Items:get() do
		if self._access.attribute(object, name) ~= nil then
			return true
		end
	end
	return false
end

--- replaced is the row of the attribute being edited, its value is kept if the type is the same
function Properties.AddAttribute(self: Properties, name: string, typeName: string, replaced: PropertyRow?)
	local value = PropertyTypes.attributeDefault(typeName)
	local items = self._selection.Items:get()
	self._settings.Properties.ShowAttributes = true
	self._expanded["Category Attributes"] = true
	task.spawn(function()
		-- Values of a replaced attribute are read for every item, and the server view only polls some
		local update = self._access.Update
		if replaced and update then
			pcall(update :: any, self._access, items)
		end
		for _, object in items do
			local initial = value
			if replaced then
				local old = self._access.attribute(object, replaced.Name)
				if typeof(old) ~= replaced.Attribute then
					continue
				end
				initial = if typeof(old) == typeName then old else value
			end
			self._access.change(function()
				object:SetAttribute(name, initial)
			end)
			local ok, done = Server.invoke("SetPropertyAttribute", object, name, initial)
			-- The server can't change client-only instances
			local isSet = (ok and done == true) or self._access.attribute(object, name) == initial
			if not isSet then
				warn(`Dex couldn't set the attribute {name}: {done}`)
			elseif replaced and replaced.Name ~= name then
				self._access.change(function()
					object:SetAttribute(replaced.Name, nil)
				end)
				Server.invoke("Clear", object, replaced.Name, true)
			end
		end
		self.Refresh()
	end)
end

function Properties.SetTag(self: Properties, tag: string, present: boolean)
	local items = self._selection.Items:get()
	task.spawn(function()
		-- Tags are read for every item, and the server view only polls some
		local update = self._access.Update
		if update then
			pcall(update :: any, self._access, items)
		end
		for _, object in items do
			if (table.find(self._access.tags(object), tag) ~= nil) ~= present then
				self._access.change(function()
					if present then
						object:AddTag(tag)
					else
						object:RemoveTag(tag)
					end
				end)
				Server.invoke(if present then "AddTag" else "RemoveTag", object, tag)
			end
		end
		self.Refresh()
	end)
end

return Properties
