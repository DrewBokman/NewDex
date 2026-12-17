-- Skips animations if they're off or ReducedMotionEnabled is set

local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")

local State = require(script.Parent.Parent.Core.State)

local Out = Enum.EasingDirection.Out
local Back, Quad, Quart, Quint = Enum.EasingStyle.Back, Enum.EasingStyle.Quad, Enum.EasingStyle.Quart, Enum.EasingStyle.Quint

local Motion = {
	Enabled = State.value(true),
	--- Follows Roblox's Reduce Motion setting, which turns animations off whatever Enabled is
	Reduced = State.value(GuiService.ReducedMotionEnabled),
	Fast = TweenInfo.new(0.1, Quad, Out),
	Normal = TweenInfo.new(0.18, Quart, Out),
	Slow = TweenInfo.new(0.26, Quart, Out),
	--- Longer and softer, for what comes in as Dex starts
	Enter = TweenInfo.new(0.55, Quint, Out),
	--- Overshoots a little, then settles
	Settle = TweenInfo.new(0.45, Back, Out),
}

GuiService:GetPropertyChangedSignal("ReducedMotionEnabled"):Connect(function()
	Motion.Reduced:set(GuiService.ReducedMotionEnabled)
end)

local running = setmetatable({}, { __mode = "k" }) -- [object][channel] = tween

--- True if animations play: they're on in Dex and Roblox's Reduce Motion setting is off
function Motion.isActive(): boolean
	return Motion.Enabled:get() and not GuiService.ReducedMotionEnabled
end

function Motion.stop(object: Instance, channel: string?)
	local tweens = running[object]
	local tween = tweens and tweens[channel or "Main"]
	if tween then
		tweens[channel or "Main"] = nil
		tween:Cancel()
	end
end

--- Sets properties without animating, and stops any animation
function Motion.set(object: Instance, properties, channel: string?)
	Motion.stop(object, channel)
	for property, value in properties do
		(object :: any)[property] = value
	end
end

--- Tweens with different channels can run at once. onDone is skipped if another tween replaces this one.
function Motion.to(object: Instance, info: TweenInfo, properties, onDone: (() -> ())?, channel: string?)
	local key = channel or "Main"
	if not Motion.isActive() then
		Motion.set(object, properties, key)
		if onDone then
			onDone()
		end
		return
	end

	Motion.stop(object, key)
	local tween = TweenService:Create(object, info, properties)
	running[object] = running[object] or {}
	running[object][key] = tween
	tween.Completed:Once(function(state)
		local tweens = running[object]
		if tweens and tweens[key] == tween then
			tweens[key] = nil
			if onDone and state == Enum.PlaybackState.Completed then
				onDone()
			end
		end
		tween:Destroy()
	end)
	tween:Play()
end

--- The same animation, starting after delay seconds
function Motion.delayed(info: TweenInfo, delay: number): TweenInfo
	return TweenInfo.new(info.Time, info.EasingStyle, info.EasingDirection, 0, false, delay)
end

--- scale is the object's UIScale
function Motion.popIn(scale: UIScale, from: number?)
	Motion.set(scale, { Scale = if Motion.isActive() then from or 0.94 else 1 })
	Motion.to(scale, Motion.Normal, { Scale = 1 })
end

return Motion
