--!strict
-- A checkbox bound to a state of true, false, or nil for mixed values.

local Corner = require(script.Parent.Corner)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local SIZE = 16
local REACH = Vector2.new(6, 5) -- How far around the box a click or tap still toggles it

--[[
	Value is nil for mixed values. OnToggled is called with the value asked for, and Value doesn't change until
	it's set. Returns the box, which Props apply to. A disabled checkbox looks faded whatever its value, and
	doesn't toggle.
]]
export type Options = {
	Value: State.State<boolean?>,
	Disabled: State.State<boolean>?,
	OnToggled: (value: boolean) -> (),
	Name: string?,
	Props: New.Props?,
}

return function(scope: Scope.Scope, options: Options): TextButton
	local value, disabled = options.Value, options.Disabled or State.value(false)
	local dependencies: { any } = { value, disabled, Theme.Mode }

	local scale: UIScale
	-- Asks for the opposite value, unless disabled
	local function toggle()
		if not disabled:get() then
			options.OnToggled(not value:get())
			Motion.popIn(scale, 0.7)
		end
	end

	local props: New.Props = {
		Name = options.Name or "Checkbox",
		BackgroundTransparency = State.computed(scope, dependencies, function(checked, isDisabled)
			return if isDisabled and not checked then 0.5 else 0
		end),
		BackgroundColor3 = State.computed(scope, dependencies, function(checked, isDisabled)
			local role = (checked and (isDisabled and "TextDisabled" or "Accent")) or "Field"
			return Theme.color(role):get()
		end),
		Font = Theme.FontBold,
		Size = UDim2.fromOffset(SIZE, SIZE),
		Text = State.computed(scope, { value }, function(checked)
			return (checked and "✓") or (checked == nil and "-") or ""
		end),
		TextColor3 = State.computed(scope, dependencies, function(checked, isDisabled)
			return Theme.color((checked and "OnAccent") or (isDisabled and "TextDisabled") or "TextMuted"):get()
		end),
		TextSize = Theme.Text.Small,
	}
	for property, propValue in (options.Props or {}) :: New.Props do
		props[property] = propValue
	end

	local button = New(scope, "TextButton", props)
	Corner(scope, button, "Small")
	New(scope, "UIStroke", {
		Color = State.computed(scope, dependencies, function(_, isDisabled)
			return Theme.color(if isDisabled then "BorderSubtle" else "Border"):get()
		end),
		Parent = button,
	})
	scale = New(scope, "UIScale", { Parent = button })
	-- Takes the clicks and taps: it covers the box and a little around it
	New(scope, "TextButton", {
		Name = "HitArea",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, REACH.X * 2, 1, REACH.Y * 2),
		Parent = button,
		On = {
			Activated = function()
				Sounds.play("Toggle")
				toggle()
			end,
		},
	})
	return button
end
