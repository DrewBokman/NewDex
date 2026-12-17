--!strict
-- Run with `lune run tests/ShellGeometry.spec.luau` from the repository root.
-- Checks the sizes and positions of floating windows, docked sides and the launcher.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")

local Vector2 = roblox.Vector2
local Geometry = Helpers.load("src/Dex_Client/main_NewDex/Shell/Geometry.lua", { Vector2 = Vector2 })

local TITLE = 30
local phone = Vector2.new(844, 330)
local desktop = Vector2.new(1920, 1080)

-- A floating window is never larger than the screen, but keeps its size where it fits
for _, wanted in { Vector2.new(820, 520), Vector2.new(720, 420), Vector2.new(360, 480), Vector2.new(760, 460) } do
	local size = Geometry.floatSize(wanted, phone)
	assert(size.X <= phone.X - Geometry.MARGIN.X and size.Y <= phone.Y - Geometry.MARGIN.Y, `{wanted} doesn't fit`)
	assert(Geometry.floatSize(wanted, desktop) == wanted, `{wanted} should keep its size on a large screen`)
end
local tiny = Geometry.floatSize(Vector2.new(400, 400), Vector2.new(10, 5))
assert(tiny.X >= 1 and tiny.Y >= 1, "a tiny screen still gives a size")

-- A window centered on a phone fits it entirely, so its resizer and buttons can be reached
local size = Geometry.floatSize(Vector2.new(820, 520), phone)
local centered = Geometry.floatPosition((phone - size) / 2, size, phone, TITLE)
assert(centered.Y >= 0 and centered.Y + size.Y <= phone.Y, "the bottom of a centered window is on screen")
assert(centered.X >= 0 and centered.X + size.X <= phone.X, "the sides of a centered window are on screen")

-- Dragged off the screen, its title bar stays reachable
local dragged = Geometry.floatPosition(Vector2.new(5000, 5000), size, phone, TITLE)
assert(dragged.X <= phone.X - Geometry.KEEP_VISIBLE and dragged.Y <= phone.Y - TITLE, "the title bar stays on screen")
dragged = Geometry.floatPosition(Vector2.new(-5000, -5000), size, phone, TITLE)
assert(dragged.X + size.X >= Geometry.KEEP_VISIBLE and dragged.Y == 0, "the title bar can't leave to the top left")
-- No error even when the window is narrower than what stays visible, on a screen narrower than that
Geometry.floatPosition(Vector2.new(0, 0), Vector2.new(10, 10), Vector2.new(30, 20), TITLE)

-- onScreen brings a window fully into view, and leaves one that's already in view
local away = Geometry.onScreen(Vector2.new(1700, 900), Vector2.new(720, 420), Vector2.new(1000, 600))
assert(away == Vector2.new(280, 180), `onScreen moved it to {away}`)
local inView = Vector2.new(100.5, 40)
assert(Geometry.onScreen(inView, Vector2.new(720, 420), desktop) == inView, "a window in view doesn't move")

-- overlaps is true only for boxes that share some area, not for ones that just touch
local box = Vector2.new(100, 100)
assert(Geometry.overlaps(Vector2.new(0, 0), box, Vector2.new(50, 50), box), "boxes that cross overlap")
assert(Geometry.overlaps(Vector2.new(0, 0), box, Vector2.new(10, 10), Vector2.new(5, 5)), "a box inside overlaps")
assert(not Geometry.overlaps(Vector2.new(0, 0), box, Vector2.new(100, 0), box), "boxes side by side don't overlap")
assert(not Geometry.overlaps(Vector2.new(0, 0), box, Vector2.new(0, 300), box), "boxes far apart don't overlap")

-- Docked sides
local function sides(left: number, leftShown: boolean, right: number, rightShown: boolean)
	return { Left = { Width = left, Shown = leftShown }, Right = { Width = right, Shown = rightShown } }
end

-- One side alone keeps the width it wants, between MIN_WIDTH and MAX_SIDE of the screen
local alone = Geometry.sideWidths(sides(320, false, 340, true), 1280, "Right")
assert(alone.Left == 320 and alone.Right == 340, "a side alone keeps its width")
alone = Geometry.sideWidths(sides(100, true, 5000, false), 1280, "Right")
assert(alone.Left == Geometry.MIN_WIDTH and alone.Right == 1280 * Geometry.MAX_SIDE, "sides stay within their limits")

-- Both shown on a narrow screen: the other side gives way so they don't cover the game or each other
for _, screenX in { 560, 640, 667, 700, 844 } do
	for _, keep in { "Left", "Right" } do
		local widths = Geometry.sideWidths(sides(320, true, 340, true), screenX, keep)
		assert(widths.Left + widths.Right <= screenX - Geometry.MIN_GAME, `sides overlap the game at {screenX}`)
		assert(widths.Left >= Geometry.MIN_WIDTH and widths.Right >= Geometry.MIN_WIDTH, "sides stay usable")
	end
end
local kept = Geometry.sideWidths(sides(320, true, 340, true), 700, "Left")
assert(kept.Left == 320 and kept.Right == 260, `the kept side keeps its width ({kept.Left}, {kept.Right})`)
kept = Geometry.sideWidths(sides(320, true, 340, true), 700, "Right")
assert(kept.Right == 340 and kept.Left == 240, `the kept side keeps its width ({kept.Left}, {kept.Right})`)
local roomy = Geometry.sideWidths(sides(320, true, 340, true), 1280, "Right")
assert(roomy.Left == 320 and roomy.Right == 340, "with room for both, nothing changes")

-- Two sides that can't fit at all: the caller hides one
assert(Geometry.fitsBothSides(560) and not Geometry.fitsBothSides(559), "both fit from two minimum widths and the game")
local cramped = Geometry.sideWidths(sides(320, true, 340, true), 400, "Right")
assert(cramped.Left >= Geometry.MIN_WIDTH and cramped.Right >= Geometry.MIN_WIDTH, "no side is squeezed to nothing")

-- The launcher: all of it when it fits, scrolling when it doesn't, and never less than the minimum
assert(Geometry.launcherHeight(373, 900, 149) == 373, "the launcher shows all its rows on a tall screen")
assert(Geometry.launcherHeight(373, 310, 149) == 310, "the launcher stops above the bottom of a short screen")
assert(Geometry.launcherHeight(373, 50, 149) == 149, "the launcher keeps its settings rows")

-- Dragged windows line up with the screen's edges and middle, Roblox's buttons, and other windows'
do
	local screen, size = Vector2.new(1000, 800), Vector2.new(300, 200)
	-- Where the guide on an axis is, or nil
	local function at(guides, axis: string)
		for _, line in guides do
			if line.Axis == axis then
				return line.At, line
			end
		end
		return nil
	end
	local position, guides = Geometry.snap(Vector2.new(7, 250), size, screen, {}, 10)
	assert(position == Vector2.new(0, 250) and at(guides, "X") == 0 and at(guides, "Y") == nil, "to the left")
	local _, line = at(guides, "X")
	assert(line.From == 250 and line.To == 450, "its guide runs along the window")
	position, guides = Geometry.snap(Vector2.new(693, 250), size, screen, {}, 10)
	assert(position == Vector2.new(700, 250) and at(guides, "X") == 1000, "its right side to the right")
	position, guides = Geometry.snap(Vector2.new(380, 595), size, screen, {}, 10)
	assert(position == Vector2.new(380, 600) and at(guides, "Y") == 800, "its bottom to the bottom")
	position, guides = Geometry.snap(Vector2.new(380, 250), size, screen, {}, 10)
	assert(position == Vector2.new(380, 250) and #guides == 0, "not when far from every line")
	position, guides = Geometry.snap(Vector2.new(345, 295), size, screen, {}, 10)
	assert(position == Vector2.new(350, 300), `its middle to the screen's middle ({position})`)
	_, line = at(guides, "X")
	assert(line.From == 0 and line.To == 800, "the middle's guide crosses the screen")
	position = Geometry.snap(Vector2.new(380, 50), size, screen, {}, 10, 44)
	assert(position.Y == 44, "just below Roblox's buttons")

	local other = { Position = Vector2.new(500, 100), Size = Vector2.new(200, 300) }
	position, guides = Geometry.snap(Vector2.new(194, 150), size, screen, { other }, 10)
	assert(position == Vector2.new(200, 150) and at(guides, "X") == 500, "its right side against another's left")
	_, line = at(guides, "X")
	assert(line.From == 100 and line.To == 400, "the guide reaches over both windows")
	local narrow = { Position = Vector2.new(500, 100), Size = Vector2.new(150, 300) }
	position, guides = Geometry.snap(Vector2.new(655, 150), size, screen, { narrow }, 10)
	assert(position == Vector2.new(650, 150) and at(guides, "X") == 650, "its left side against another's right")
	position, guides = Geometry.snap(Vector2.new(560, 406), size, screen, { other }, 10)
	assert(position == Vector2.new(560, 400) and at(guides, "Y") == 400, "below another window")
	position = Geometry.snap(Vector2.new(503, 380), size, screen, { other }, 10)
	assert(position.X == 500, "lined up with its left side")
	position, guides = Geometry.snap(Vector2.new(194, 560), size, screen, { other }, 10)
	assert(position.X == 194 and at(guides, "X") == nil, "not to a window far away the other way")

	-- Resizing lines up the right and bottom edges, but not with the middle
	local resized
	resized, guides = Geometry.snapResize(Vector2.new(100, 100), Vector2.new(394, 200), screen, { other }, 10)
	assert(resized == Vector2.new(400, 200) and at(guides, "X") == 500, `the right edge to another window ({resized})`)
	resized = Geometry.snapResize(Vector2.new(100, 100), Vector2.new(305, 200), screen, {}, 10)
	assert(resized.X == 305, "not to the screen's middle")
	resized = Geometry.snapResize(Vector2.new(100, 100), Vector2.new(300, 695), screen, {}, 10)
	assert(resized.Y == 700, "the bottom to the bottom of the screen")

end

-- Resizing from any edge: the opposite edges stay, the box keeps its minimum, and moving edges snap
do
	local screen, minimum = Vector2.new(1000, 800), Vector2.new(200, 150)
	local at, size = Vector2.new(300, 200), Vector2.new(400, 300)
	local position, resized = Geometry.resizeBox(at, size, Vector2.new(-1, 0), Vector2.new(-50, 0), minimum, screen, {}, 0)
	assert(position == Vector2.new(250, 200) and resized == Vector2.new(450, 300), "the left edge moves, the right stays")
	position, resized = Geometry.resizeBox(at, size, Vector2.new(-1, -1), Vector2.new(300, 300), minimum, screen, {}, 0)
	assert(position == Vector2.new(500, 350) and resized == Vector2.new(200, 150), "not smaller than the minimum")
	local guides
	position, resized, guides = Geometry.resizeBox(at, size, Vector2.new(1, 1), Vector2.new(290, 0), minimum, screen, {}, 24)
	assert(resized.X == 700 and #guides == 1, "the right edge snaps to the screen's")
end

-- Docking zones go by the window: any part of it inside a side's strip, corners included
do
	local screen, size = Vector2.new(1000, 800), Vector2.new(300, 200)
	local function zone(x, y)
		return Geometry.zoneAt(Vector2.new(x, y), size, screen, 24)
	end
	assert(zone(24, 300) == "Left", "the left strip")
	assert(zone(-200, 300) == "Left", "partly off the screen counts")
	assert(zone(676, 300) == "Right", "the right strip")
	assert(zone(10, 0) == "Left" and zone(690, 600) == "Right", "corners are just their side")
	assert(zone(25, 300) == nil, "near a side, but not in its strip")
	assert(zone(300, 0) == nil, "at the top, away from the sides")
end

-- Roblox's top bar buttons: left and right of the part of the top bar it leaves free
do
	local blocked = Geometry.topbarBlocked(Vector2.new(60, 0), Vector2.new(900, 44), 1000)
	assert(#blocked == 2, "buttons on both sides")
	assert(blocked[1].Position == Vector2.new(0, 0) and blocked[1].Size == Vector2.new(60, 44), "left")
	assert(blocked[2].Position == Vector2.new(900, 0) and blocked[2].Size == Vector2.new(100, 44), "right")
	assert(#Geometry.topbarBlocked(Vector2.new(60, 0), Vector2.new(1000, 44), 1000) == 1, "nothing on the right")
	assert(#Geometry.topbarBlocked(Vector2.new(0, 0), Vector2.new(0, 0), 1000) == 0, "no top bar")

	assert(Geometry.clearTop(0, 320, blocked) == 44, "a left side goes below the left buttons")
	assert(Geometry.clearTop(660, 340, blocked) == 44, "a right side below the right ones")
	assert(Geometry.clearTop(300, 400, blocked) == 0, "a window between them stays at the top")
	assert(Geometry.clearTop(880, 100, blocked) == 44, "one partly under them moves down")
end

print("ShellGeometry: ok")
