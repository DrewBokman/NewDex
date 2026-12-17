--!strict
-- Checks where the Script Editor puts its parts at every size: Save and Run stay in view, nothing
-- overlaps, the problems list gives way to the code, and the console opens beside the editor.
local Helpers = require("./Helpers")

local Layout = Helpers.load("src/Dex_Client/main_NewDex/Extensions/CodeExecution/ScriptEditor/Layout.luau")

local ORDER = { "Scripts", "Title", "Save", "SaveAs", "Rename", "Delete", "More", "Beautify", "Minify", "Switch", "Run" }

-- The width the toolbar has in content of this width
local function toolbarWidth(width: number, layout): number
	return width - layout.MainX - 2 * Layout.PADDING
end

-- The names of the items on the row at y, left to right
local function row(layout, y: number): { string }
	local names = {}
	for _, name in ORDER do
		local place = layout.Places[name]
		if place and place.Y == y then
			table.insert(names, name)
		end
	end
	table.sort(names, function(a, b)
		return layout.Places[a].X < layout.Places[b].X
	end)
	return names
end

-- Every rule that holds at any size
local function check(width: number, height: number, hasSwitch: boolean)
	local layout = Layout.arrange(width, height, hasSwitch)
	local places = layout.Places
	local where = `{width}x{height}{if hasSwitch then " with the switch" else ""}`
	local available = toolbarWidth(width, layout)

	assert(places.Save and places.Run and places.Title, `Save, Run and the name are shown at {where}`)
	assert((places.Switch ~= nil) == hasSwitch, `the switch is only shown when there is one at {where}`)
	assert((places.Scripts ~= nil) == not layout.SideBySide, `the Scripts button opens the list over the code at {where}`)
	assert((places.More ~= nil) == (places.SaveAs == nil), `Save as is a button or in the menu at {where}`)
	assert((places.Beautify ~= nil) == (places.Minify ~= nil), `Beautify and Minify go together at {where}`)
	assert(places.Beautify or places.More, `Beautify is a button or in the menu at {where}`)
	assert((places.SaveAs ~= nil) == (places.Rename ~= nil) and (places.Rename ~= nil) == (places.Delete ~= nil), where)
	assert(layout.SideBySide == (width >= Layout.SIDE_BY_SIDE), `the list is beside wide code only at {where}`)
	assert(
		layout.SideBySide or layout.SidebarWidth + 2 * Layout.OVERLAY_INSET <= width,
		`the list over the code stays inside the window at {where}`
	)

	local rows = 0
	for y = 0, layout.ToolbarHeight - 1 do
		local names = row(layout, y)
		if #names == 0 then
			continue
		end
		rows += 1
		for index, name in names do
			local place = places[name]
			assert(place.Width >= 0, `{name} has a width at {where}`)
			assert(place.X >= 0 and place.X + place.Width <= available + 0.001, `{name} is in the toolbar at {where}`)
			local before = names[index - 1]
			if before then
				assert(places[before].X + places[before].Width < place.X, `{before} and {name} don't overlap at {where}`)
			end
		end
		-- Every row ends at the right edge
		local last = places[names[#names]]
		assert(math.abs(last.X + last.Width - available) < 0.001, `a row ends at the right at {where}`)
	end
	assert(layout.ToolbarHeight == rows * Layout.CONTROL + (rows - 1) * Layout.ROW_GAP, `toolbar height at {where}`)

	-- Top to bottom: toolbar, code, problems, status bar, and they never overlap
	assert(layout.CodeTop >= Layout.TOP + layout.ToolbarHeight, `the code is below the toolbar at {where}`)
	assert(layout.CodeHeight >= 0, `the code has no negative height at {where}`)
	local bottom = layout.CodeTop + layout.CodeHeight + Layout.GAP
	if layout.Problems > 0 then
		bottom += layout.Problems + Layout.GAP
	end
	local roomy = height >= layout.CodeTop + Layout.GAP + Layout.STATUS
	assert(not roomy or bottom + Layout.STATUS <= height + 0.001, `the problems stay above the status bar at {where}`)
	assert(
		layout.Problems == 0 or layout.CodeHeight >= Layout.MIN_SHORT_CODE,
		`the problems give way to the code at {where}`
	)
	return layout
end

for width = 220, 1600, 7 do
	for _, height in { 60, 120, 160, 200, 260, 300, 489, 900 } do
		check(width, height, true)
		check(width, height, false)
	end
end

-- The default floating window: the list beside the code, every button in one row
local wide = check(820, 489, true)
assert(wide.SideBySide and wide.MainX == Layout.SIDEBAR, "the list is beside the code")
assert(#row(wide, 0) == 7 and wide.ToolbarHeight == Layout.CONTROL, "one row with every button")
assert(wide.Problems == Layout.PROBLEMS, "the whole problems list")
assert(wide.CodeTop == 38 and wide.CodeHeight == 489 - 164, "the code has the same room as before")

-- Docked on the right of a 1366 pixel screen: Save as, Rename and Delete go in the menu, and the switch
-- and Run get a row of their own, still in view
local docked = check(340, 300, true)
assert(not docked.SideBySide and docked.SidebarWidth == Layout.OVERLAY_SIDEBAR, "the list opens over the code")
assert(table.concat(row(docked, 0), " ") == "Scripts Title Save More", `first row: {table.concat(row(docked, 0), " ")}`)
local second = Layout.CONTROL + Layout.ROW_GAP
assert(table.concat(row(docked, second), " ") == "Switch Run", "the switch and Run on the second row")
assert(docked.Places.Title.Width >= Layout.MIN_TITLE, "the name keeps its room")
assert(docked.Places.Switch.Width == 120, "the switch keeps its width")

-- Without the switch (portable Dex), one row is enough there
local portable = check(340, 300, false)
assert(table.concat(row(portable, 0), " ") == "Scripts Title Save More Run", "one row without the switch")

-- At the narrowest a window gets, nothing is cut off
for _, hasSwitch in { true, false } do
	local narrow = check(220, 300, hasSwitch)
	assert(narrow.Places.Run.X + narrow.Places.Run.Width <= 220 - 2 * Layout.PADDING, "Run fits")
end

-- Short windows: the problems shrink to one line, then go, before the code gets too small
assert(check(820, 240, true).Problems == Layout.PROBLEM_LINE, "one line of problems in a short window")
assert(check(820, 120, true).Problems == 0, "no problems list in a very short window")
assert(check(820, 160, true).CodeHeight >= Layout.MIN_SHORT_CODE, "the code keeps its room")

-- The console opens where it covers as little of the editor as it can
local function covered(x: number, y: number, area, width: number, height: number): number
	local across = math.min(x + width, area.X + area.Width) - math.max(x, area.X)
	local down = math.min(y + height, area.Y + area.Height) - math.max(y, area.Y)
	return math.max(0, across) * math.max(0, down)
end
do
	-- A large screen has room beside the editor, on its left first
	local editor = { X = 870, Y = 460, Width = 820, Height = 520 }
	local x, y = Layout.beside(editor, 720, 420, 2560, 1440)
	assert(covered(x, y, editor, 720, 420) == 0, "beside the editor when there's room")
	assert(x + 720 <= editor.X and y == editor.Y, "on its left")

	-- A smaller one doesn't: the least of it is covered, its left (the saved scripts) before its right (Run)
	editor = { X = 550, Y = 280, Width = 820, Height = 520 }
	x, y = Layout.beside(editor, 720, 420, 1920, 1080)
	assert(covered(x, y, editor, 720, 420) == 170 * 420, `covers as little as it can: {x}, {y}`)
	assert(x == 0, "on the left")

	-- A docked editor on the right
	editor = { X = 1026, Y = 0, Width = 340, Height = 768 }
	x, y = Layout.beside(editor, 720, 420, 1366, 768)
	assert(covered(x, y, editor, 720, 420) == 0 and x >= 0, "beside a docked editor")

	-- Always on the screen, even when it's larger than the screen
	x, y = Layout.beside({ X = 0, Y = 0, Width = 600, Height = 300 }, 720, 420, 667, 375)
	assert(x == 0 and y == 0, "on a small screen")
end

-- The saved scripts list beside the code can be hidden, which gives the code its room and puts the Scripts
-- button back, and resized, within limits
do
	local shown = Layout.arrange(900, 500, false)
	local hidden = Layout.arrange(900, 500, false, { Hidden = true })
	assert(shown.SideBySide and shown.Wide and shown.MainX == Layout.SIDEBAR, "beside the code at first")
	assert(not hidden.SideBySide and hidden.Wide and hidden.MainX == 0, "hidden, the code starts at the edge")
	assert(hidden.Places.Scripts ~= nil and shown.Places.Scripts == nil, "the Scripts button shows it again")

	local resized = Layout.arrange(900, 500, false, { Width = 260 })
	assert(resized.SidebarWidth == 260 and resized.MainX == 260, "resized")
	assert(Layout.arrange(900, 500, false, { Width = 20 }).SidebarWidth == Layout.MIN_SIDEBAR, "not too narrow")
	local widest = Layout.arrange(900, 500, false, { Width = 2000 })
	assert(widest.SidebarWidth == 900 - Layout.MIN_MAIN, "the code keeps its room")
	assert(Layout.arrange(500, 500, false, { Width = 260 }).SidebarWidth == Layout.OVERLAY_SIDEBAR, "over the code, the usual width")
end

print("Script editor layout checks passed")
