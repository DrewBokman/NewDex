-- Which log lines are selected in the Console, and the text shown for them so they can be copied

local LineSelection = {}

local TIME_PAD = string.rep(" ", 9) -- As wide as a time and the space after it, for lines without one

--[[
	The selection after a line is clicked. selected is a set of entries, shown the lines in view, and
	anchor the line a range starts from. mode is "Range" (Shift held), "Toggle" (Ctrl held) or nil. A plain
	click selects only that line, or nothing if it was the only one selected.
	Returns the new set and anchor.
]]
function LineSelection.click(selected, shown, anchor, entry, mode: string?)
	if mode == "Range" and anchor ~= nil then
		local from, to = table.find(shown, anchor), table.find(shown, entry)
		if from and to then
			local result = {}
			for index = math.min(from, to), math.max(from, to) do
				result[shown[index]] = true
			end
			return result, anchor
		end
	end
	if mode == "Toggle" then
		local result = table.clone(selected)
		result[entry] = if result[entry] then nil else true
		return result, entry
	elseif selected[entry] and next(selected, next(selected)) == nil then
		return {}, nil
	end
	return { [entry] = true }, entry
end

--- Every line in view, selected
function LineSelection.all(shown)
	local result = {}
	for _, entry in shown do
		result[entry] = true
	end
	return result
end

--- The selected lines which are in view, in the order they're shown
function LineSelection.ordered(selected, shown)
	local result = {}
	if next(selected) == nil then
		return result
	end
	for _, entry in shown do
		if selected[entry] then
			table.insert(result, entry)
		end
	end
	return result
end

--[[
	The text for the lines, at most limit characters. One line shows its whole message. More show each
	line with its time, as they appear in the Console.
]]
function LineSelection.text(entries, limit: number): string
	if #entries == 0 then
		return ""
	elseif #entries == 1 then
		return string.sub(entries[1].Message, 1, limit)
	end
	local lines, length = {}, 0
	for _, entry in entries do
		local line = if entry.Time ~= "" then `{entry.Time} {entry.Text}` else TIME_PAD .. entry.Text
		table.insert(lines, line)
		length += #line + 1
		if length > limit then
			break
		end
	end
	return string.sub(table.concat(lines, "\n"), 1, limit)
end

return LineSelection
