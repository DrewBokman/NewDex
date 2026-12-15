local State = require(script.Parent.Parent.Core.State)

local Selection = {}
Selection.__index = Selection

--- Creates an empty selection. Instances which leave the game are removed from it.
function Selection.new(scope)
	local self = setmetatable({
		Items = State.value({}),
		--- { Class, OnPicked } while a property is picking an instance
		Pick = State.value(nil),
		_map = {},
		_pivot = nil,
	}, Selection)

	local watchers = scope:Child()
	scope:Add(self.Items:onChange(function(items)
		watchers:Clear()
		for _, instance in items do
			if typeof(instance) ~= "Instance" then
				continue -- RemoteInstance
			end
			watchers:Connect(instance.AncestryChanged, function()
				if not instance:IsDescendantOf(game) then
					self:Remove(instance)
				end
			end)
		end
	end))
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

function Selection:Remove(instance: Instance)
	local items = table.clone(self.Items:get())
	local index = table.find(items, instance)
	if index then
		table.remove(items, index)
		self:Set(items, if self._pivot == instance then nil else self._pivot)
	end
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
