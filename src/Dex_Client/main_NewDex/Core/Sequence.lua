-- Points of a Number/ColorSequence, as { Time, Value, ... }

local Sequence = {
	MAX_POINTS = 20, -- Roblox doesn't allow more
}

local function copy(points)
	local result = {}
	for index, point in points do
		result[index] = table.clone(point)
	end
	return result
end

--- Returns the points in order, with the first at 0 and the last at 1.
function Sequence.normalize(points)
	local result = copy(points)
	for index, point in result do
		point.Order = index -- Keeps the sort stable
	end
	table.sort(result, function(a, b)
		if a.Time ~= b.Time then
			return a.Time < b.Time
		end
		return a.Order < b.Order
	end)
	for _, point in result do
		point.Order = nil
		point.Time = math.clamp(point.Time, 0, 1)
	end
	result[1].Time = 0
	result[#result].Time = 1
	return result
end

--- Changes a point. The first and last can't be moved in time, and the others can't pass their neighbors.
function Sequence.update(points, index: number, changes)
	local result = copy(points)
	local point = result[index]
	for key, value in changes do
		point[key] = value
	end
	if index == 1 then
		point.Time = 0
	elseif index == #result then
		point.Time = 1
	else
		point.Time = math.clamp(point.Time, result[index - 1].Time, result[index + 1].Time)
	end
	return result
end

--- Adds a point. Returns the points and its index, or nil if there are too many already.
function Sequence.add(points, point)
	if #points >= Sequence.MAX_POINTS then
		return nil
	end
	local result = copy(points)
	local time = math.clamp(point.Time, 0, 1)
	local index = #result -- Before the last, which stays at 1
	for position = 2, #result do
		if time < result[position].Time then
			index = position
			break
		end
	end
	local added = table.clone(point)
	added.Time = time
	table.insert(result, index, added)
	return result, index
end

function Sequence.remove(points, index: number)
	if index <= 1 or index >= #points then
		return points
	end
	local result = copy(points)
	table.remove(result, index)
	return result
end

return Sequence
