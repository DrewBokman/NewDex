--!strict
-- How windows move, appear and disappear

local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local Types = require(script.Parent.Types)

local FADE_SCALE = 0.94 -- The size a floating window grows from and shrinks to
local FADE_DRIFT = 10 -- Pixels lower it starts and ends

local Animate = {}

--- Changes an instance's properties, at once if animate is false, as while dragging
function Animate.place(object: any, animate: boolean?, properties: { [string]: any }, onDone: (() -> ())?)
	if animate then
		Motion.to(object, Motion.Slow, properties, onDone)
	else
		Motion.set(object, properties)
		if onDone then
			onDone()
		end
	end
end

--[[
	Fades a floating window in (appearing) or out while it grows from, or shrinks toward, its middle and
	drifts a little. Its UIScale shrinks it toward its top left, so it moves by half of what it loses to
	stay centered, with the same easing. The fade is of its own transparencies (see Motion.fade), so its
	blur keeps working and nothing changes once it ends. onDone runs at the end, or at once without
	animations. delay holds the start, as windows come in one after another when Dex starts.
]]
function Animate.fade(window: Types.Window, appearing: boolean, onDone: (() -> ())?, delay: number?)
	local frame = window.Frame
	if window.Fading then
		window.Fading() -- Finishes the one running, so this one starts from the window as it is
	end
	local position = frame.Position
	local size = Vector2.new(frame.Size.X.Offset, frame.Size.Y.Offset) -- Floating windows are sized in pixels
	local shift = Vector2.new(math.round(size.X * (1 - FADE_SCALE) / 2), math.round(size.Y * (1 - FADE_SCALE) / 2))
	local small = UDim2.fromOffset(position.X.Offset + shift.X, position.Y.Offset + shift.Y + FADE_DRIFT)
	frame.Visible = true
	local finished = false
	local function finish()
		if finished then
			return
		end
		finished = true
		window.Fading = nil
		Motion.stop(frame)
		Motion.stop(window.Scale)
		window.Scale.Scale = 1
		-- A drag or a dock during the animation placed it already
		if frame.Position == small or frame.Position == position or appearing then
			frame.Position = position
		end
		if not appearing then
			frame.Visible = false
		end
		if onDone then
			onDone()
		end
	end
	if not Motion.isActive() then
		finish()
		return
	end
	window.Fading = finish
	local info: any = if appearing then Motion.Appear else Motion.Disappear
	if delay and delay > 0 then
		info = Motion.delayed(info, delay)
	end
	if appearing then
		Motion.set(window.Scale, { Scale = FADE_SCALE })
		Motion.set(frame, { Position = small })
	end
	Motion.to(window.Scale, info, { Scale = if appearing then 1 else FADE_SCALE })
	Motion.to(frame, info, { Position = if appearing then position else small })
	Motion.fade(frame, appearing, info, finish)
end

return Animate
