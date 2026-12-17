--!strict
-- Works out which rows of a VirtualList to show

local Window = {
	OVER = 4, -- Extra rows above and below the view
	STEP = 4, -- Rows are added this many at a time
}

--- Returns the first and last row to show. The last is lower than the first if there are none.
function Window.range(count: number, rowHeight: number, top: number, view: number): (number, number)
	if count <= 0 or view <= 0 then
		return 1, 0
	end
	-- The list might have gotten shorter
	top = math.clamp(top, 0, math.max(0, count * rowHeight - view))

	local first = math.floor(top / rowHeight) + 1 - Window.OVER
	local last = math.ceil((top + view) / rowHeight) + Window.OVER
	first = math.floor((first - 1) / Window.STEP) * Window.STEP + 1
	last = math.ceil(last / Window.STEP) * Window.STEP
	return math.max(1, first), math.min(count, last)
end

--- Most rows range can return, used for the pool size
function Window.capacity(rowHeight: number, view: number): number
	if view <= 0 then
		return 0
	end
	return math.ceil(view / rowHeight) + 1 + Window.OVER * 2 + Window.STEP * 2
end

--- Returns the closest scroll position that fully shows a row
function Window.reveal(index: number, rowHeight: number, top: number, view: number): number
	local rowTop = (index - 1) * rowHeight
	if rowTop < top then
		return rowTop
	elseif rowTop + rowHeight > top + view then
		return math.max(0, rowTop + rowHeight - view)
	end
	return top
end

return Window
