--!strict
-- The space the Workspace has on a ScreenGui

local GuiService = game:GetService("GuiService")

local Geometry = require(script.Parent.Parent.Geometry)

local Screen = {}

function Screen.size(gui: ScreenGui): Vector2
	local size = gui.AbsoluteSize
	return Vector2.new(math.max(size.X, 1), math.max(size.Y, 1))
end

--- The parts of the top of the screen that Roblox's buttons cover, see Geometry.topbarBlocked
function Screen.blocked(gui: ScreenGui): { Geometry.Box }
	local ok, free = pcall(function()
		return GuiService.TopbarInset
	end)
	if not ok or typeof(free) ~= "Rect" then
		return {}
	end
	return Geometry.topbarBlocked(free.Min, free.Max, Screen.size(gui).X)
end

return Screen
