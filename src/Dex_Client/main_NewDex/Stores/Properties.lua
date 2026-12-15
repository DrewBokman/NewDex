--[[
	Row kinds: Category, Property, Tag, AddTag, AddAttribute, Sound
	Property rows are also used for attributes, and for parts of a value like Position.X
]]

local Batch = require(script.Parent.Parent.Core.Batch)
local PropertyTypes = require(script.Parent.PropertyTypes)
local Server = require(script.Parent.Server)
local State = require(script.Parent.Parent.Core.State)

local Properties = {}
Properties.__index = Properties

--- Returns whether two rows look the same.
function Properties.isSameRow(a, b): boolean
	return a.Key == b.Key and a.Objects == b.Objects and a.Expanded == b.Expanded and a.Type == b.Type
end

--- access is ClientAccess or a ServerAccess
function Properties.new(scope, selection, settings, api, rmd, access)
	local self = setmetatable({
		Rows = State.value({}),
		Query = State.value(""),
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
		_readable = {},
		_types = {},
	}, Properties)

	self._update = Batch(scope, 0, function()
		self:_rebuild()
	end)
	local collect = Batch(scope, 0, function()
		access.prepare(selection.Items:get(), function()
			if not scope:IsDestroyed() then
				self:_collect()
				self._update()
			end
		end)
	end)
	self.Refresh = collect

	local watchers = scope:Child()
	local refreshLater = Batch(scope, 0.2, collect)
	scope:Add(selection.Items:onChange(function(items)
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
	scope:Add(self.Query:onChange(self._update))
	return self
end

-- Same for every instance of a class
function Properties:_canRead(object, property): boolean
	if self._access.Poll then
		return (self._access.read(object, property.Name)) -- Might not be fetched yet
	end
	local key = `{property.Class}.{property.Name}`
	if self._readable[key] == nil then
		self._readable[key] = self._access.read(object, property.Name)
	end
	return self._readable[key]
end

function Properties:_collect()
	local settings = self._settings.Properties
	local items = self._selection.Items:get()
	local byClass, classes = {}, {}

	for _, instance in items do
		local class = self._api.Classes[instance.ClassName]
		while class do
			if not byClass[class.Name] then
				byClass[class.Name] = {}
				table.insert(classes, class)
			end
			table.insert(byClass[class.Name], instance)
			class = class.Superclass
		end
	end

	local descriptors = {}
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
function Properties:_parts(parent)
	if not parent.Parts then
		local parts = {}
		for _, component in PropertyTypes.components(parent.Type.Name) or {} do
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
	end
	return parent.Parts
end

function Properties:_rebuild()
	local rows = {}
	local items = self._selection.Items:get()
	local query = string.lower(self.Query:get())
	local category, open

	local function heading(name)
		local key = `Category {name}`
		open = query ~= "" or self._expanded[key] ~= false
		category = name
		table.insert(rows, { Kind = "Category", Key = key, Text = name, Expanded = open })
	end
	local function add(descriptor, depth)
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
	local function matches(text)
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

	if #items > 0 then
		local tags, seen = {}, {}
		for index = 1, math.min(#items, self._settings.Properties.MaxConflictCheck) do
			for _, tag in self._access.tags(items[index]) do
				if not seen[tag] and matches(tag) then
					seen[tag] = true
					table.insert(tags, tag)
				end
			end
		end
		table.sort(tags)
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
		if query == "" or shown then
			heading("Attributes")
			rows[#rows].Expanded = shown and open
			if shown and open then
				for _, descriptor in self._descriptors do
					if descriptor.Category == "Attributes" and matches(descriptor.Text) then
						add(descriptor, 0)
					end
				end
				if query == "" then
					table.insert(rows, { Kind = "AddAttribute", Key = "AddAttribute", Text = "Add attribute" })
				end
			end
		end
	end

	self.Rows:set(rows)
end

function Properties:Toggle(row)
	if row.Key == "Category Attributes" then
		self._settings.Properties.ShowAttributes = not row.Expanded
		self._expanded[row.Key] = true
		self.Refresh()
		return
	end
	self._expanded[row.Key] = not row.Expanded
	self._update()
end

function Properties:_readRoot(row, object)
	if row.Attribute then
		local value = self._access.attribute(object, row.Name)
		return if typeof(value) == row.Attribute then value else nil
	end
	local ok, value = self._access.read(object, row.Name)
	return if ok then value else nil
end

--- Returns a property of an instance, or nil if it can't be read.
function Properties:Get(object, name: string)
	local ok, value = self._access.read(object, name)
	return if ok then value else nil
end

--- Returns the value, and true if the selected instances differ
function Properties:Read(row): (any, boolean)
	local first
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

--- Calls the callback when the value of a row may have changed, until the scope is destroyed or cleared.
function Properties:Observe(scope, row, callback)
	for index = 1, math.min(#row.Objects, self._settings.Properties.MaxConflictCheck) do
		self._access.observe(scope, row.Objects[index], row.Name, row.Attribute ~= nil, callback)
	end
end

--- Writes to every selected instance, even if one fails
function Properties:Write(row, value)
	task.spawn(function()
		-- One write at a time, editing part of a value needs the last one
		while self._writing do
			task.wait()
		end
		self._writing = true
		if self._access.Update and #row.Path > 0 then
			pcall(self._access.Update, self._access, row.Objects)
		end
		for _, object in row.Objects do
			local ok, root = pcall(function()
				if #row.Path == 0 then
					return value
				end
				local current = self:_readRoot(row, object)
				if current == nil and row.RootType.Name == "PhysicalProperties" then
					current = PhysicalProperties.new(select(2, self._access.read(object, "Material")))
				end
				return PropertyTypes.withPath(row.RootType.Name, current, row.Path, value)
			end)
			if not ok then
				warn(`Dex couldn't change {row.Name}: {root}`)
				continue
			end
			self._access.change(function()
				if row.Attribute then
					object:SetAttribute(row.Name, root)
				else
					(object :: any)[row.Name] = root
				end
			end)
			if root == nil then
				Server.invoke("Clear", object, row.Name, row.Attribute ~= nil)
			else
				Server.invoke(if row.Attribute then "SetPropertyAttribute" else "SetProperty", object, row.Name, root)
			end
		end
		self._writing = false
		if self._access.Poll then
			self._access:Poll()
		end
	end)
end

--- Returns a new custom value for a row of type PhysicalProperties.
function Properties:DefaultPhysical(row)
	local _, material = self._access.read(row.Objects[1], "Material")
	return PhysicalProperties.new(material)
end

function Properties:HasAttribute(name: string): boolean
	for _, object in self._selection.Items:get() do
		if self._access.attribute(object, name) ~= nil then
			return true
		end
	end
	return false
end

--- replaced is the row of the attribute being edited, its value is kept if the type is the same
function Properties:AddAttribute(name: string, typeName: string, replaced)
	local value = PropertyTypes.attributeDefault(typeName)
	local items = self._selection.Items:get()
	self._settings.Properties.ShowAttributes = true
	self._expanded["Category Attributes"] = true
	task.spawn(function()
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

function Properties:SetTag(tag: string, present: boolean)
	local items = self._selection.Items:get()
	task.spawn(function()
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
