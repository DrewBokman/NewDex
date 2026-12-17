--[[
	Where the Script Editor's parts go, worked out from sizes only. Narrow editors (docked,
	resized, or on a small screen) keep Save and Run in view: the saved scripts list opens over
	the code instead of beside it, Save as, Rename and Delete move into a menu, and the Client and
	Server switch moves to a second toolbar row. Short editors shrink the problems list to one
	line, or hide it, so the code keeps its room.
]]

local Layout = {
	SIDEBAR = 180, -- The saved scripts list beside the code, until it's resized
	MIN_SIDEBAR = 140, -- The narrowest it's resized to
	MIN_MAIN = 360, -- The code keeps this width when the list beside it is resized
	OVERLAY_SIDEBAR = 220, -- The saved scripts list when it opens over the code
	OVERLAY_INSET = 4, -- Between that list and the left and bottom edges
	SIDE_BY_SIDE = 600, -- Narrowest content that has the list beside the code
	CONTROL = 24, -- Height of a toolbar row, the same as Theme.Control
	PADDING = 8, -- Left and right of the toolbar, the code and the problems
	TOP = 7, -- Above and below the toolbar
	ROW_GAP = 6, -- Between toolbar rows
	PROBLEMS = 96, -- The whole problems list
	PROBLEM_LINE = 24, -- The problems list shrunk to one problem
	STATUS = 22, -- The status bar
	GAP = 4, -- Between the code, the problems and the status bar
	MIN_CODE = 120, -- The code keeps this height before the problems list shrinks to one line
	MIN_SHORT_CODE = 48, -- and this before it's hidden
	MIN_TITLE = 80, -- The script's name keeps this width before buttons move
	WINDOW_GAP = 8, -- Between the editor and a window placed beside it
}

-- Width of each toolbar item. The Title takes what the others leave.
local WIDTHS = {
	Scripts = 60,
	Save = 44,
	SaveAs = 56,
	Rename = 56,
	Delete = 50,
	More = 24,
	Beautify = 64,
	Minify = 52,
	Switch = 120,
	Run = 64,
}
-- Items of a group are closer to each other than to other groups
local GROUPS = {
	Scripts = 1,
	Title = 2,
	Save = 3,
	SaveAs = 3,
	Rename = 3,
	Delete = 3,
	More = 3,
	Beautify = 4,
	Minify = 4,
	Switch = 5,
	Run = 6,
}
local ITEM_GAP, GROUP_GAP = 4, 6

export type Place = { X: number, Y: number, Width: number }
export type Area = { X: number, Y: number, Width: number, Height: number }

--[[
	Places one toolbar row of the named items, left to right, at y. A row with a Title fills the width:
	the Title gets what the other items leave, at least 0. A row without one is pushed to the right
	edge, and its Switch narrows if the row is wider than width. Adds the places to places and returns
	the width left for the Title, which is negative when the other items don't fit.
]]
local function placeRow(names: { string }, width: number, y: number, places: { [string]: Place }): number
	local widths, fixed = {}, 0
	for index, name in names do
		widths[index] = WIDTHS[name] or 0
		if index > 1 then
			fixed += if GROUPS[name] == GROUPS[names[index - 1]] then ITEM_GAP else GROUP_GAP
		end
		fixed += widths[index]
	end
	local room = width - fixed
	local hasTitle = table.find(names, "Title") ~= nil
	if not hasTitle and room < 0 then
		local switch = table.find(names, "Switch")
		if switch then
			local narrowed = math.max(0, widths[switch] + room)
			room += narrowed - widths[switch]
			widths[switch] = narrowed
		end
	end

	local x = if hasTitle then 0 else math.max(0, room)
	for index, name in names do
		if index > 1 then
			x += if GROUPS[name] == GROUPS[names[index - 1]] then ITEM_GAP else GROUP_GAP
		end
		local itemWidth = if name == "Title" then math.max(0, room) else widths[index]
		places[name] = { X = x, Y = y, Width = itemWidth }
		x += itemWidth
	end
	return room
end

--- Joins lists of names into a new list
local function join(...: { string }): { string }
	local joined = {}
	for _, names in { ... } do
		table.move(names, 1, #names, #joined + 1, joined)
	end
	return joined
end

--[[
	The layout for content of the given size. hasSwitch is whether there's a Client and Server switch.
	sidebar is optional: its Width is how wide the list beside the code was resized to, and Hidden is
	whether it was hidden from beside the code.
	Returns:
	- Wide: whether there's room for the saved scripts list beside the code.
	- SideBySide: whether the saved scripts list is beside the code: there's room, and it isn't hidden. If
	  not, the Scripts button shows it again, or opens it over the code.
	- SidebarWidth: the list's width (over the code, it leaves OVERLAY_INSET on both sides), MainX: where
	  the toolbar, code and problems start.
	- Places: a Place in the toolbar for each item shown (Scripts, Title, Save, SaveAs, Rename, Delete,
	  More, Beautify, Minify, Switch and Run), from the toolbar's top left. Items that aren't shown have
	  none: More holds Save as, Rename and Delete when they don't fit, and Beautify and Minify too in
	  narrower editors.
	- ToolbarHeight: the height of the toolbar's rows.
	- CodeTop and CodeHeight: where the code is, from the top of the content.
	- Problems: the height of the problems list, 0 when it's hidden.
]]
function Layout.arrange(width: number, height: number, hasSwitch: boolean, sidebar: { Width: number?, Hidden: boolean? }?)
	local wide = width >= Layout.SIDE_BY_SIDE
	local sideBySide = wide and not (sidebar and sidebar.Hidden)
	local besideWidth = Layout.sidebarWidth(width, sidebar and sidebar.Width)
	local mainX = if sideBySide then besideWidth else 0
	local toolbarWidth = math.max(0, width - mainX - 2 * Layout.PADDING)

	local lead = if sideBySide then {} else { "Scripts" }
	local switch = if hasSwitch then { "Switch" } else {}
	-- Each attempt is a list of rows. The first that leaves the name enough room is used, or else the last.
	local format = { "Beautify", "Minify" }
	local attempts = {
		{ join(lead, { "Title", "Save", "SaveAs", "Rename", "Delete" }, format, switch, { "Run" }) },
		{ join(lead, { "Title", "Save", "More" }, format, switch, { "Run" }) },
		{ join(lead, { "Title", "Save", "More" }, switch, { "Run" }) },
		if hasSwitch
			then { join(lead, { "Title", "Save", "More" }), { "Switch", "Run" } }
			else { join(lead, { "Title" }), { "Save", "More", "Run" } },
	}
	local places, rows = {}, 1
	for index, attempt in attempts do
		places, rows = {}, #attempt
		local room = 0
		for row, names in attempt do
			local left = placeRow(names, toolbarWidth, (row - 1) * (Layout.CONTROL + Layout.ROW_GAP), places)
			if table.find(names, "Title") then
				room = left
			end
		end
		if room >= Layout.MIN_TITLE or index == #attempts then
			break
		end
	end

	local toolbarHeight = rows * Layout.CONTROL + (rows - 1) * Layout.ROW_GAP
	local codeTop = Layout.TOP + toolbarHeight + Layout.TOP
	-- Height of the code with a problems list of this height below it
	local function codeHeight(problems: number): number
		local below = if problems > 0 then Layout.GAP + problems + Layout.GAP else Layout.GAP
		return height - codeTop - below - Layout.STATUS
	end
	local problems = if codeHeight(Layout.PROBLEMS) >= Layout.MIN_CODE
		then Layout.PROBLEMS
		elseif codeHeight(Layout.PROBLEM_LINE) >= Layout.MIN_SHORT_CODE then Layout.PROBLEM_LINE
		else 0

	return {
		Wide = wide,
		SideBySide = sideBySide,
		SidebarWidth = if sideBySide
			then besideWidth
			else math.max(0, math.min(Layout.OVERLAY_SIDEBAR, width - 2 * Layout.OVERLAY_INSET)),
		MainX = mainX,
		Places = places,
		ToolbarHeight = toolbarHeight,
		CodeTop = codeTop,
		CodeHeight = math.max(0, codeHeight(problems)),
		Problems = problems,
	}
end

--- How wide the saved scripts list beside the code is in content width wide, resized to wanted (or not, nil)
function Layout.sidebarWidth(width: number, wanted: number?): number
	local most = math.max(Layout.MIN_SIDEBAR, width - Layout.MIN_MAIN)
	return math.floor(math.clamp(wanted or Layout.SIDEBAR, Layout.MIN_SIDEBAR, most))
end

--- How much of two areas overlap, in square pixels
local function overlap(a: Area, b: Area): number
	local across = math.min(a.X + a.Width, b.X + b.Width) - math.max(a.X, b.X)
	local down = math.min(a.Y + a.Height, b.Y + b.Height) - math.max(a.Y, b.Y)
	return math.max(0, across) * math.max(0, down)
end

--[[
	Where a window of width and height goes on a screen of screenWidth and screenHeight so it covers as
	little of area as it can: left of it, right of it, below it or above it, each moved fully onto the
	screen. On a tie the earlier of those wins, so the editor's saved scripts list on its left is covered
	before its Run button on the right. Returns the window's top left x and y.
]]
function Layout.beside(
	area: Area,
	width: number,
	height: number,
	screenWidth: number,
	screenHeight: number
): (number, number)
	width, height = math.min(width, screenWidth), math.min(height, screenHeight)
	local function onScreen(x: number, y: number): Area
		return {
			X = math.clamp(x, 0, math.max(0, screenWidth - width)),
			Y = math.clamp(y, 0, math.max(0, screenHeight - height)),
			Width = width,
			Height = height,
		}
	end
	local gap = Layout.WINDOW_GAP
	local candidates = {
		onScreen(area.X - gap - width, area.Y),
		onScreen(area.X + area.Width + gap, area.Y),
		onScreen(area.X, area.Y + area.Height + gap),
		onScreen(area.X, area.Y - gap - height),
	}
	local best, covered = candidates[1], math.huge
	for _, candidate in candidates do
		local amount = overlap(candidate, area)
		if amount < covered then
			best, covered = candidate, amount
		end
	end
	return best.X, best.Y
end

return Layout
