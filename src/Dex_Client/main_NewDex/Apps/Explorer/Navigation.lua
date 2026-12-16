-- Where the keyboard and drag and drop can go in the Explorer's tree. Rows are { Instance, Depth, Expanded }.

local Navigation = {}

--[[
	Returns what a key does from the row at index, which is nil when no row is current:
	"Select" and the row to select, "Expand" or "Collapse" and the row to change, or nil.
	key is "Up", "Down", "Left", "Right" or "Enter". hasChildren(instance) tells if a row can expand.
]]
function Navigation.resolve(rows, index: number?, key: string, hasChildren: (any) -> boolean): (string?, number?)
	local count = #rows
	if count == 0 then
		return nil, nil
	elseif not index then
		if key == "Down" then
			return "Select", 1
		elseif key == "Up" then
			return "Select", count
		end
		return nil, nil
	end

	local row = rows[index]
	if key == "Up" then
		return "Select", math.max(1, index - 1)
	elseif key == "Down" then
		return "Select", math.min(count, index + 1)
	elseif key == "Left" then
		if row.Expanded and hasChildren(row.Instance) then
			return "Collapse", index
		end
		-- The parent is the closest row above with less depth
		for above = index - 1, 1, -1 do
			if rows[above].Depth < row.Depth then
				return "Select", above
			end
		end
	elseif key == "Right" then
		if not hasChildren(row.Instance) then
			return nil, nil
		elseif not row.Expanded then
			return "Expand", index
		end
		local below = rows[index + 1]
		if below and below.Depth > row.Depth then
			return "Select", index + 1
		end
	elseif key == "Enter" and hasChildren(row.Instance) then
		return if row.Expanded then "Collapse" else "Expand", index
	end
	return nil, nil
end

--- Whether the dragged instances can be moved into target: not into one of them or their descendants,
--- and not where all of them already are. Works with instances and RemoteInstances.
function Navigation.canDrop(dragged: { any }, target): boolean
	local isDragged = {}
	for _, instance in dragged do
		isDragged[instance] = true
	end
	local current = target
	while current do
		if isDragged[current] then
			return false
		end
		current = current.Parent
	end
	for _, instance in dragged do
		if instance.Parent ~= target then
			return true
		end
	end
	return false
end

return Navigation
