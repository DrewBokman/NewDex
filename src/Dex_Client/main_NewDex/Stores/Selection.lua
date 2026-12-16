local State = require(script.Parent.Parent.Core.State)

local Selection = {}
Selection.__index = Selection

--- Creates an empty selection. Instances which leave the game are removed from it, all at once at the end of the frame.
function Selection.new(scope)
	local self = setmetatable({
		Items = State.value({}),
		--- { Class, OnPicked, OnRejected? } while a property is picking an instance
		Pick = State.value(nil),
		_map = {},
		_pivot = nil,
		_leaving = nil, -- [instance] = true for instances that left the game, until they're removed
	}, Selection)

	-- One connection per selected instance, kept for as long as it stays selected
	local connections = {}
	scope:Add(self.Items:onChange(function(items)
		local present = {}
		for _, instance in items do
			present[instance] = true
		end
		for instance, connection in connections do
			if not present[instance] then
				connections[instance] = nil
				connection:Disconnect()
			end
		end
		for _, instance in items do
			if connections[instance] or typeof(instance) ~= "Instance" then
				continue -- Already watched, or a RemoteInstance
			end
			connections[instance] = instance.AncestryChanged:Connect(function()
				if not instance:IsDescendantOf(game) then
					self:_removeSoon(instance)
				end
			end)
		end
	end))
	scope:Add(function()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
	end)
	return self
end

--- pivot is where shift ranges start, defaults to the first instance
function Selection:Set(instances: { Instance }, pivot: Instance?)
	local map, items = {}, {}
	for _, instance in instances do
		if not map[instance] then
			map[instance] = true
			table.insert(items, instance)
		end
	end
	self.Pick:set(nil) -- Its target isn't selected anymore
	self._map = map
	self._pivot = pivot or items[1]
	self.Items:set(items)
end

function Selection:Has(instance: Instance): boolean
	return self._map[instance] == true
end

--- Adds or removes an instance and makes it the pivot.
function Selection:Toggle(instance: Instance)
	local items = table.clone(self.Items:get())
	local index = table.find(items, instance)
	if index then
		table.remove(items, index)
	else
		table.insert(items, instance)
	end
	self:Set(items, instance)
end

--- Removes a set of instances with a single change. The pivot stays if it's still selected.
function Selection:_without(removed: { [any]: boolean })
	local items, changed = {}, false
	for _, instance in self.Items:get() do
		if removed[instance] then
			changed = true
		else
			table.insert(items, instance)
		end
	end
	if changed then
		local pivot = self._pivot
		self:Set(items, if pivot ~= nil and not removed[pivot] then pivot else nil)
	end
end

--- Removes an instance that left the game at the end of the frame, together with the others that left,
--- so that clearing thousands of selected instances changes the selection only once.
function Selection:_removeSoon(instance: Instance)
	if not self._leaving then
		self._leaving = {}
		task.defer(function()
			local leaving = self._leaving
			self._leaving = nil
			for left in leaving do
				if left:IsDescendantOf(game) then
					leaving[left] = nil -- Came back before it was removed
				end
			end
			self:_without(leaving)
		end)
	end
	self._leaving[instance] = true
end

--- Removes one instance, keeping the pivot unless it was that instance.
function Selection:Remove(instance: Instance)
	self:_without({ [instance] = true })
end

--- Selects from the pivot to instance
function Selection:SetRange(order: { Instance }, instance: Instance)
	local from, to = table.find(order, self._pivot :: any), table.find(order, instance)
	if not from or not to then
		self:Set({ instance })
		return
	end
	self:Set(table.move(order, math.min(from, to), math.max(from, to), 1, {}), self._pivot)
end

return Selection
