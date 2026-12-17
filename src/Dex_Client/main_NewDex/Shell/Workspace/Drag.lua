--!strict
-- Moves a window with the pointer from its title bar, and docks it if it's dropped at an edge. On the way,
-- its edges line up with the screen's and other windows' when they're close.

local Geometry = require(script.Parent.Parent.Geometry)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Metrics = require(script.Parent.Metrics)
local Sounds = require(script.Parent.Parent.Parent.Theme.Sounds)
local Types = require(script.Parent.Types)

-- The strip along each side of the screen that a window docks to when it's dragged with the pointer inside it
local EDGE_ZONE = 24

--- workspace is the Workspace the window is on
return function(workspace: any, window: Types.Window, input: InputObject)
	if not window.Open:get() then
		return -- Closing
	end
	local gui = workspace.Gui
	local start = Input.toOffset(gui, window.Frame.AbsolutePosition)
	local moved = false
	local zone: Types.Zone? = nil -- Where it would dock if dropped now
	Input.drag(workspace.Scope, input, function(position, delta)
		if not window.Open:get() or (not moved and delta.Magnitude < 6) then
			return
		end
		if not moved and window.Docked:get() then
			-- Keep the mouse on the title bar, the floating size may be narrower
			local offset = math.min(Input.toOffset(gui, position).X - start.X, workspace:FloatSize(window).X - 80)
			start = Vector2.new(Input.toOffset(gui, position).X - delta.X - offset, start.Y)
		end
		moved = true
		local screen, size = workspace:Screen(), workspace:FloatSize(window)
		local wanted = start + Vector2.new(delta.X, delta.Y)
		-- The side the window docks on, if the pointer is in that side's zone. It goes among the windows
		-- there by the pointer too.
		local pointer = Input.toOffset(gui, position)
		local area = Geometry.zoneAt(pointer, Vector2.zero, screen, EDGE_ZONE)
		local guides: { Geometry.Guide }? = nil
		if area then
			zone = workspace.Sides:DropTarget(area, pointer, Vector2.zero)
		else
			zone = nil
			local boxes, top = workspace:SnapTargets(window, wanted, size)
			wanted, guides = Geometry.snap(wanted, size, screen, boxes, Metrics.SNAP_EDGES, top)
		end
		workspace:Float(window, wanted)
		workspace.Hints:ShowGuides(guides)
		workspace.Hints:ShowZone(window, zone)
	end, function()
		workspace.Hints:ShowZone(window, nil) -- Fades while the window goes into its place
		workspace.Hints:ShowGuides(nil)
		if moved and zone and window.Open:get() then
			workspace:Dock(window, zone.Side, zone.Index)
			Sounds.play("Snap")
		end
	end)
end
