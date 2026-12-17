--!strict
local Input = require(script.Parent.Parent.Core.Input)
local Motion = require(script.Parent.Parent.Theme.Motion)
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

-- A theme color name, or a State of a Color3
export type Color = string | State.State<Color3>

export type Options = { Base: Color?, Hover: Color?, Press: Color? }

--- Returns the State of a color given by its theme name, or the State itself
local function resolve(color: Color): State.State<Color3>
	return if type(color) == "string" then Theme.color(color) else color
end

--[[
	Hover and press colors. options: Base, Hover, Press, each a theme color name or a State of a Color3.
	Colors given as States are opaque in Glass.
]]
return function(scope: Scope.Scope, button: GuiButton, given: Options?)
	local options: Options = given or {}
	local hovered, pressed = State.value(false), State.value(false)
	local base = if options.Base then resolve(options.Base) else nil
	local hover = resolve(options.Hover or "Hover")
	local press = resolve(options.Press or "Press")

	-- The color name goal() picks, for its Glass transparency
	local function goalName(): string?
		local color = (pressed:get() and (options.Press or "Press")) or (hovered:get() and (options.Hover or "Hover")) or options.Base
		return if type(color) == "string" then color else nil
	end
	local function goal(): Color3?
		local color = (pressed:get() and press) or (hovered:get() and hover) or base
		return color and color:get()
	end
	local function animate()
		local color = goal()
		if not color then
			Motion.to(button, Motion.Fast, { BackgroundTransparency = 1 }, nil, "Background")
			return
		end
		if button.BackgroundTransparency >= 1 then
			button.BackgroundColor3 = color -- Don't fade from the old color
		end
		Motion.to(button, Motion.Fast, { BackgroundColor3 = color, BackgroundTransparency = Theme.transparency(goalName()) }, nil, "Background")
	end
	local function show()
		local color = goal()
		Motion.set(button, {
			BackgroundColor3 = color or hover:get(),
			BackgroundTransparency = if color then Theme.transparency(goalName()) else 1,
		}, "Background")
	end

	scope:Connect(button.InputBegan, function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			hovered:set(true)
		elseif Input.isPrimary(input) then
			pressed:set(true)
		end
	end)
	scope:Connect(button.InputEnded, function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			hovered:set(false)
			pressed:set(false)
		elseif Input.isPrimary(input) then
			pressed:set(false)
		end
	end)
	scope:Add(hovered:onChange(animate))
	scope:Add(pressed:onChange(animate))
	scope:Add(Theme.Mode:observe(show))
end
