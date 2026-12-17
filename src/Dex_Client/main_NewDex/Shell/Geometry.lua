--!strict
-- Sizes and positions for windows, docked sides and the launcher, worked out from numbers only

local Geometry = {
	MIN_WIDTH = 220, -- Narrowest a window or a docked side gets
	MIN_HEIGHT = 120,
	MAX_SIDE = 0.6, -- Widest a docked side gets, as a share of the screen
	MIN_GAME = 120, -- Width of the game that stays visible between two docked sides
	MARGIN = Vector2.new(16, 8), -- Space a floating window leaves on a screen that's too small for it
	KEEP_VISIBLE = 60, -- Width of a floating window that stays on screen when it's dragged off the side
}

-- Where something is on the screen
export type Box = { Position: Vector2, Size: Vector2 }
-- A line that shows what a window lined up with
export type Guide = { Axis: string, At: number, From: number, To: number }
type Line = { At: number, From: number?, To: number?, Center: boolean? }
-- A side of the screen and its width, for Geometry.sideWidths
type SideWidth = { Width: number, Shown: boolean }

-- A Vector2's X or Y, by the axis's name
local function on(vector: Vector2, axis: string): number
	return if axis == "X" then vector.X else vector.Y
end

--- The size a floating window is shown at: the size it wants, but never larger than the screen
function Geometry.floatSize(wanted: Vector2, screen: Vector2): Vector2
	local available = screen - Geometry.MARGIN
	return Vector2.new(math.min(wanted.X, math.max(available.X, 1)), math.min(wanted.Y, math.max(available.Y, 1)))
end

--- Where a floating window of that size can be: its title bar stays on the screen, at least
--- KEEP_VISIBLE across, and never above the top
function Geometry.floatPosition(position: Vector2, size: Vector2, screen: Vector2, titleHeight: number): Vector2
	local right = math.max(0, screen.X - Geometry.KEEP_VISIBLE)
	return Vector2.new(
		math.clamp(position.X, math.min(Geometry.KEEP_VISIBLE - size.X, right), right),
		math.clamp(position.Y, 0, math.max(0, screen.Y - titleHeight))
	)
end

--- The closest position that shows all of a window of that size, or as much as fits from its top left
function Geometry.onScreen(position: Vector2, size: Vector2, screen: Vector2): Vector2
	return Vector2.new(
		math.clamp(position.X, 0, math.max(0, screen.X - size.X)),
		math.clamp(position.Y, 0, math.max(0, screen.Y - size.Y))
	)
end

--[[
	The parts of the top of the screen that Roblox's own buttons cover, as { { Position, Size } }. free is
	the part of the top bar left for games, as GuiService.TopbarInset gives it (Min and Max): whatever is left
	or right of it, as tall as it, has Roblox's buttons.
]]
function Geometry.topbarBlocked(freeMin: Vector2, freeMax: Vector2, screenX: number): { Box }
	local blocked: { Box } = {}
	local height = freeMax.Y
	if height <= 0 then
		return blocked
	end
	if freeMin.X > 0 then
		table.insert(blocked, { Position = Vector2.new(0, 0), Size = Vector2.new(freeMin.X, height) })
	end
	if freeMax.X < screenX then
		table.insert(blocked, { Position = Vector2.new(freeMax.X, 0), Size = Vector2.new(screenX - freeMax.X, height) })
	end
	return blocked
end

--- How far down something across the top of the screen, from x and width wide, starts to stay clear of
--- the blocked parts: below the ones it's under, or 0
function Geometry.clearTop(x: number, width: number, blocked: { Box }): number
	local top = 0
	for _, box in blocked do
		if x < box.Position.X + box.Size.X and box.Position.X < x + width then
			top = math.max(top, box.Position.Y + box.Size.Y)
		end
	end
	return top
end

--[[
	The lines a dragged or resized box can line up with on one axis ("X" for vertical lines, "Y" for
	horizontal ones), as { At, From, To, Center }: the screen's edges, the line below Roblox's buttons (top),
	and the edges of other boxes near it the other way. From and To is how far the line's guide reaches, or
	nil for the box's own extent. Center lines line up the box's middle, with centers true.
]]
local function lines(axis: string, position: Vector2, size: Vector2, screen: Vector2, boxes: { Box }, distance: number, top: number?, centers: boolean?): { Line }
	local other = if axis == "X" then "Y" else "X"
	local result: { Line } = {
		{ At = 0 },
		{ At = on(screen, axis) },
	}
	if centers then
		table.insert(result, { At = on(screen, axis) / 2, From = 0, To = on(screen, other), Center = true })
	end
	if axis == "Y" and top and top > 0 then
		table.insert(result, { At = top })
	end
	for _, box in boxes do
		local at, extent = box.Position, box.Size
		local near = on(position, other) < on(at, other) + on(extent, other) + distance
			and on(at, other) < on(position, other) + on(size, other) + distance
		if near then
			local from, to = on(at, other), on(at, other) + on(extent, other)
			table.insert(result, { At = on(at, axis), From = from, To = to })
			table.insert(result, { At = on(at, axis) + on(extent, axis), From = from, To = to })
		end
	end
	return result
end

-- The closest line within distance to one of the box's ends (offsets from its start), or to its middle for
-- center lines. Returns the box's new start and the line, or nil.
local function nearest(current: number, length: number, candidates: { Line }, ends: { number }, distance: number): (number?, Line?)
	local start: number?, line: Line?, closest = nil, nil, math.huge
	for _, candidate in candidates do
		local offsets: { number } = if candidate.Center then { length / 2 } else ends
		for _, ending in offsets do
			local gap = math.abs(current + ending - candidate.At)
			if gap <= distance and gap < closest then
				start, line, closest = candidate.At - ending, candidate, gap
			end
		end
	end
	return start, line
end

-- A guide for a line the box lined up with: { Axis, At, From, To }, reaching over the box and what it
-- lined up with
local function guide(axis: string, line: Line, position: Vector2, size: Vector2): Guide
	local other = if axis == "X" then "Y" else "X"
	local from, to = on(position, other), on(position, other) + on(size, other)
	if line.From and line.To then
		from, to = math.min(from, line.From), math.max(to, line.To)
	end
	return { Axis = axis, At = line.At, From = from, To = to }
end

--[[
	Snaps a box being dragged, at position with size, to the screen's edges and middle, to just below
	Roblox's buttons (top, how far down they reach, or nil), and to the edges of boxes ({ { Position, Size } },
	other windows) within distance. Another box's edges only pull it if the two are near each other the other
	way, so windows across the screen don't. Each axis snaps on its own. Returns the position and the guides
	to show, { { Axis, At, From, To } }.
]]
function Geometry.snap(position: Vector2, size: Vector2, screen: Vector2, boxes: { Box }, distance: number, top: number?): (Vector2, { Guide })
	local result: { [string]: number }, lined: { [string]: Line } = { X = position.X, Y = position.Y }, {}
	for _, axis in { "X", "Y" } do
		local candidates = lines(axis, position, size, screen, boxes, distance, top, true)
		local start, line = nearest(on(position, axis), on(size, axis), candidates, { 0, on(size, axis) }, distance)
		if start and line then
			result[axis] = start
			lined[axis] = line
		end
	end
	local snapped: Vector2, guides: { Guide } = Vector2.new(result.X, result.Y), {}
	for _, axis in { "X", "Y" } do
		local line = lined[axis]
		if line then
			table.insert(guides, guide(axis, line, snapped, size))
		end
	end
	return snapped, guides
end

--[[
	Snaps a box being resized from its bottom right corner, at position and size, the way Geometry.snap does:
	its right and bottom edges line up with the same lines, except the screen's middle. Returns the size and
	the guides.
]]
function Geometry.snapResize(position: Vector2, size: Vector2, screen: Vector2, boxes: { Box }, distance: number, top: number?): (Vector2, { Guide })
	local result: { [string]: number }, lined: { [string]: Line } = { X = size.X, Y = size.Y }, {}
	for _, axis in { "X", "Y" } do
		local candidates = lines(axis, position, size, screen, boxes, distance, top, false)
		local start, line = nearest(on(position, axis) + on(size, axis), 0, candidates, { 0 }, distance)
		if start and line then
			result[axis] = start - on(position, axis)
			lined[axis] = line
		end
	end
	local snapped: Vector2, guides: { Guide } = Vector2.new(result.X, result.Y), {}
	for _, axis in { "X", "Y" } do
		local line = lined[axis]
		if line then
			table.insert(guides, guide(axis, line, position, snapped))
		end
	end
	return snapped, guides
end

--[[
	Resizes a box at position with size by dragging the edges in direction (each axis -1 for the left or
	top edge, 1 for the right or bottom one, 0 to leave it) by delta. The moving edges snap like a dragged
	box's (see Geometry.snap) and the box keeps at least minimum, with its other edges where they were.
	Returns the new position, size and guides.
]]
function Geometry.resizeBox(
	position: Vector2,
	size: Vector2,
	direction: Vector2,
	delta: Vector2,
	minimum: Vector2,
	screen: Vector2,
	boxes: { Box },
	distance: number,
	top: number?
): (Vector2, Vector2, { Guide })
	local low: { [string]: number } = { X = position.X, Y = position.Y }
	local high: { [string]: number } = { X = position.X + size.X, Y = position.Y + size.Y }
	local lined: { [string]: Line? } = {}
	for _, axis in { "X", "Y" } do
		local moving = on(direction, axis)
		if moving == 0 then
			continue
		end
		local candidates = lines(axis, position, size, screen, boxes, distance, top, false)
		if moving > 0 then
			local edge = high[axis] + on(delta, axis)
			local snapped, line = nearest(edge, 0, candidates, { 0 }, distance)
			high[axis] = math.max(snapped or edge, low[axis] + on(minimum, axis))
			lined[axis] = if snapped and high[axis] == snapped then line else nil
		else
			local edge = low[axis] + on(delta, axis)
			local snapped, line = nearest(edge, 0, candidates, { 0 }, distance)
			low[axis] = math.min(snapped or edge, high[axis] - on(minimum, axis))
			lined[axis] = if snapped and low[axis] == snapped then line else nil
		end
	end
	local newPosition = Vector2.new(low.X, low.Y)
	local newSize = Vector2.new(high.X - low.X, high.Y - low.Y)
	local guides: { Guide } = {}
	for _, axis in { "X", "Y" } do
		local line = lined[axis]
		if line then
			table.insert(guides, guide(axis, line, newPosition, newSize))
		end
	end
	return newPosition, newSize, guides
end

--[[
	The side of the screen a box (or, with a zero size, a point such as the pointer) is at: "Left" or "Right"
	if any part of it is inside the strip along that side (edge across, its inner line included), corners
	included. Parts off the screen count as inside. Returns nil when it's in neither.
]]
function Geometry.zoneAt(position: Vector2, size: Vector2, screen: Vector2, edge: number): string?
	if position.X <= edge then
		return "Left"
	elseif position.X + size.X >= screen.X - edge then
		return "Right"
	end
	return nil
end

--- True if two boxes, each given by its top left position and its size, cover some of the same area
function Geometry.overlaps(position: Vector2, size: Vector2, otherPosition: Vector2, otherSize: Vector2): boolean
	return position.X < otherPosition.X + otherSize.X
		and otherPosition.X < position.X + size.X
		and position.Y < otherPosition.Y + otherSize.Y
		and otherPosition.Y < position.Y + size.Y
end

--- True if both docked sides fit next to each other at their narrowest, with some of the game between them
function Geometry.fitsBothSides(screenX: number): boolean
	return 2 * Geometry.MIN_WIDTH + Geometry.MIN_GAME <= screenX
end

--[[
	The widths of the docked sides. sides is { Left = side, Right = side }, each { Width, Shown }:
	the width the side wants and whether it's on the screen. Returns { Left = number, Right = number }.

	Each side stays between MIN_WIDTH and MAX_SIDE of the screen. When both are shown and would leave
	less than MIN_GAME of the game between them, the side that isn't keep ("Left" or "Right", Right if
	not given) gets narrower first, down to MIN_WIDTH, then keep does. If they don't fit even at
	MIN_WIDTH, they're left as they are: the caller hides one of them (see fitsBothSides).
]]
function Geometry.sideWidths(sides: { [string]: SideWidth }, screenX: number, keep: string?): { [string]: number }
	local widths: { [string]: number } = {}
	for name, side in sides do
		widths[name] = math.max(Geometry.MIN_WIDTH, math.min(side.Width, screenX * Geometry.MAX_SIDE))
	end
	if not (sides.Left.Shown and sides.Right.Shown) or not Geometry.fitsBothSides(screenX) then
		return widths
	end

	local over = widths.Left + widths.Right - (screenX - Geometry.MIN_GAME)
	local order: { string } = if keep == "Left" then { "Right", "Left" } else { "Left", "Right" }
	for _, name in order do
		if over <= 0 then
			break
		end
		local given = math.min(over, widths[name] - Geometry.MIN_WIDTH)
		widths[name] -= given
		over -= given
	end
	return widths
end

--- The launcher panel's height: all of its content, or as much as fits in available, but at least minimum
function Geometry.launcherHeight(content: number, available: number, minimum: number): number
	return math.max(minimum, math.min(content, available))
end

return Geometry
