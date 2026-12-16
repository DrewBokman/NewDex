-- Sizes and positions for windows, docked sides and the launcher, worked out from numbers only

local Geometry = {
	MIN_WIDTH = 220, -- Narrowest a window or a docked side gets
	MIN_HEIGHT = 120,
	MAX_SIDE = 0.6, -- Widest a docked side gets, as a share of the screen
	MIN_GAME = 120, -- Width of the game that stays visible between two docked sides
	MARGIN = Vector2.new(16, 8), -- Space a floating window leaves on a screen that's too small for it
	KEEP_VISIBLE = 60, -- Width of a floating window that stays on screen when it's dragged off the side
}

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
function Geometry.sideWidths(sides, screenX: number, keep: string?)
	local widths = {}
	for name, side in sides do
		widths[name] = math.max(Geometry.MIN_WIDTH, math.min(side.Width, screenX * Geometry.MAX_SIDE))
	end
	if not (sides.Left.Shown and sides.Right.Shown) or not Geometry.fitsBothSides(screenX) then
		return widths
	end

	local over = widths.Left + widths.Right - (screenX - Geometry.MIN_GAME)
	local order = if keep == "Left" then { "Right", "Left" } else { "Left", "Right" }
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
