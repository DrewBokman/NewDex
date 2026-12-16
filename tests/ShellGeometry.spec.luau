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

print("ShellGeometry: ok")
