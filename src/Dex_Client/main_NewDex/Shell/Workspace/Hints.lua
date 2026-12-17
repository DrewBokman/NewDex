--!strict
-- What shows while a window is dragged or resized: where it would dock, and which edges it lined up with

local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Parent.Geometry)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local Screen = require(script.Parent.Screen)
local Theme = require(script.Parent.Parent.Parent.Theme)
local Types = require(script.Parent.Types)

local GUIDE_TRANSPARENCY = 0.3
local ZONE_INSET = 6 -- Space around the dock zone's preview, so it reads as a place rather than a window
local ZONE_TRANSPARENCY = 0.82

local Hints = {}
Hints.__index = Hints

type Data = {
	Preview: any,
	Stroke: any,
	Zone: Types.Zone?, -- What Preview shows
	Lines: { [string]: any }, -- The guides, by axis
	_gui: ScreenGui,
	_shown: { [string]: Geometry.Guide },
	_hiding: { [string]: boolean? }, -- The guides that are fading out
}
export type Hints = typeof(setmetatable({} :: Data, Hints))

function Hints.new(scope: any, gui: ScreenGui): Hints
	local self: Hints = setmetatable({ Lines = {}, _gui = gui, _shown = {}, _hiding = {} } :: any, Hints)
	-- Where a dragged window would dock. It grows out of the window into the zone, and fades when it leaves.
	self.Preview = New(scope, "Frame", {
		Name = "DockPreview",
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 5,
		Parent = gui,
	})
	Corner(scope, self.Preview, "Large")
	self.Stroke = New(scope, "UIStroke", {
		Color = Theme.color("Accent"),
		Thickness = 2,
		Transparency = 1,
		Parent = self.Preview,
	})
	-- Lines showing which edges a dragged or resized window lined up with
	for _, axis in { "X", "Y" } do
		self.Lines[axis] = New(scope, "Frame", {
			Name = axis .. "SnapGuide",
			BackgroundColor3 = Theme.color("Accent"),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 5,
			Parent = gui,
		})
	end
	return self
end

--- Shows the guides from Geometry.snap, fading each line in when it appears and out when it goes
function Hints.ShowGuides(self: Hints, guides: { Geometry.Guide }?)
	local shown: { [string]: Geometry.Guide } = {}
	for _, line in (guides or {}) :: { Geometry.Guide } do
		shown[line.Axis] = line
	end
	self._shown = shown
	for axis, frame in self.Lines do
		local line = shown[axis]
		if line then
			local length = math.max(1, line.To - line.From)
			if axis == "X" then
				frame.Position = UDim2.fromOffset(math.min(line.At, Screen.size(self._gui).X - 1), line.From)
				frame.Size = UDim2.fromOffset(1, length)
			else
				frame.Position = UDim2.fromOffset(line.From, math.min(line.At, Screen.size(self._gui).Y - 1))
				frame.Size = UDim2.fromOffset(length, 1)
			end
			if not frame.Visible or self._hiding[axis] then
				self._hiding[axis] = nil
				frame.Visible = true
				Motion.set(frame, { BackgroundTransparency = 1 })
				Motion.to(frame, Motion.Fast, { BackgroundTransparency = GUIDE_TRANSPARENCY })
			end
		elseif frame.Visible and not self._hiding[axis] then
			self._hiding[axis] = true
			Motion.to(frame, Motion.Fast, { BackgroundTransparency = 1 }, function()
				self._hiding[axis] = nil
				if not self._shown[axis] then
					frame.Visible = false
				end
			end)
		end
	end
end

--- Shows where a dragged window would dock, or hides it if zone is nil.
--- From the window's own box, it grows into the zone, slides between zones, and fades when it leaves.
function Hints.ShowZone(self: Hints, window: Types.Window, zone: Types.Zone?)
	local preview, stroke = self.Preview, self.Stroke
	local current = self.Zone
	if zone then
		local position = UDim2.fromOffset(zone.Position.X.Offset + ZONE_INSET, zone.Position.Y.Offset + ZONE_INSET)
		local size = UDim2.fromOffset(zone.Size.X.Offset - 2 * ZONE_INSET, zone.Size.Y.Offset - 2 * ZONE_INSET)
		if current and current.Side == zone.Side and current.Index == zone.Index then
			return
		end
		if not current then
			-- Comes out of the window
			local frame = window.Frame
			Motion.stop(preview, "Fade")
			Motion.set(preview, {
				Position = UDim2.fromOffset(frame.Position.X.Offset, frame.Position.Y.Offset),
				Size = frame.Size,
				BackgroundTransparency = 1,
			})
			Motion.set(stroke, { Transparency = 1 })
			preview.Visible = true
		end
		self.Zone = zone
		Motion.to(preview, Motion.Normal, { Position = position, Size = size, BackgroundTransparency = ZONE_TRANSPARENCY })
		Motion.to(stroke, Motion.Normal, { Transparency = 0.2 })
	elseif current then
		self.Zone = nil
		-- Shrinks a little toward its middle as it fades
		local x, y = preview.Position.X.Offset, preview.Position.Y.Offset
		local width, height = preview.Size.X.Offset, preview.Size.Y.Offset
		local shrinkX, shrinkY = math.round(width * 0.05), math.round(height * 0.05)
		Motion.to(stroke, Motion.Fast, { Transparency = 1 })
		Motion.to(preview, Motion.Fast, {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(x + shrinkX, y + shrinkY),
			Size = UDim2.fromOffset(width - 2 * shrinkX, height - 2 * shrinkY),
		}, function()
			if self.Zone == nil then
				preview.Visible = false
			end
		end)
	end
end

return Hints
