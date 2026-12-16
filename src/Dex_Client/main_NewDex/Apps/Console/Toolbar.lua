-- Where the parts of the Console's toolbar go, so that they fit in narrow windows by wrapping onto more rows

local Toolbar = {
	ROW_HEIGHT = 28, -- Height of one row of the toolbar
	ROW_PITCH = 30, -- From the top of one row to the next
	SWITCH_WIDTH = 130, -- The Client and Server switch
	FILTER_WIDTH = 48, -- Each message type filter, with its full name
	COMPACT_FILTER_WIDTH = 36, -- Each message type filter, with its short name
	MIN_FIELD = 90, -- The filter field is never narrower than this, unless the toolbar is
	GAP = 6,
}

--[[
	Places items left to right, and starts a new row when the next one doesn't fit. Items are
	{ Width, Flexible?, Right? }: a flexible item also takes the free space of its row, and a Right item
	that ends its row is pushed to the right edge. No item is wider than width.
	Returns { X, Row, Width } for each item, with rows counted from 0, and how many rows there are.
]]
function Toolbar.flow(width: number, items, gap: number)
	local placed, rows = {}, { {} }
	local x = 0
	for index, item in items do
		local itemWidth = math.min(item.Width, width)
		if x > 0 and x + gap + itemWidth > width then
			table.insert(rows, {})
			x = 0
		end
		local start = if x > 0 then x + gap else 0
		placed[index] = { X = start, Row = #rows - 1, Width = itemWidth }
		table.insert(rows[#rows], index)
		x = start + itemWidth
	end

	for _, indices in rows do
		local last = placed[indices[#indices]]
		if not last then
			continue
		end
		local free = math.max(0, width - last.X - last.Width)
		local grown = false
		for _, index in indices do
			local spot = placed[index]
			if grown then
				spot.X += free
			elseif items[index].Flexible then
				spot.Width += free
				grown = true
			end
		end
		if not grown and items[indices[#indices]].Right then
			last.X += free
		end
	end
	return placed, #rows
end

--[[
	Lays the toolbar out at a width. hasSwitch: whether there's a Client and Server switch. buttonsWidth:
	the width of the buttons on the right. The filters use their short names when that saves a row.
	Returns the parts, each { X, Row, Width } (Switch, Filters, Field and Buttons), the number of rows,
	and whether the filters are compact.
]]
function Toolbar.arrange(width: number, hasSwitch: boolean, buttonsWidth: number)
	local function attempt(compact: boolean)
		local names, items = {}, {}
		local function add(name, item)
			table.insert(names, name)
			table.insert(items, item)
		end
		if hasSwitch then
			add("Switch", { Width = Toolbar.SWITCH_WIDTH })
		end
		add("Filters", { Width = 4 * (if compact then Toolbar.COMPACT_FILTER_WIDTH else Toolbar.FILTER_WIDTH) })
		add("Field", { Width = Toolbar.MIN_FIELD, Flexible = true })
		add("Buttons", { Width = buttonsWidth, Right = true })
		local placed, rows = Toolbar.flow(width, items, Toolbar.GAP)
		local parts = {}
		for index, name in names do
			parts[name] = placed[index]
		end
		return parts, rows
	end
	local wide, wideRows = attempt(false)
	local compact, compactRows = attempt(true)
	if compactRows < wideRows then
		return compact, compactRows, true
	end
	return wide, wideRows, false
end

return Toolbar
