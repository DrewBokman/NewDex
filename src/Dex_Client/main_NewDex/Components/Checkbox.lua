-- A checkbox bound to a state of true, false, or nil for mixed values.

local Corner = require(script.Parent.Corner)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--- options: Value and Disabled states, OnToggled(newValue), Props
return function(scope, options): TextButton
	local value, disabled = options.Value, options.Disabled or State.value(false)
	local dependencies = { value, disabled, Theme.Mode }

	local scale
	local props = {
		BackgroundTransparency = 0,
		BackgroundColor3 = State.computed(scope, dependencies, function(checked, isDisabled)
			local role = (checked and (isDisabled and "TextDisabled" or "Accent")) or "Field"
			return Theme.color(role):get()
		end),
		Font = Theme.FontBold,
		Size = UDim2.fromOffset(16, 16),
		Text = State.computed(scope, { value }, function(checked)
			return (checked and "✓") or (checked == nil and "-") or ""
		end),
		TextColor3 = State.computed(scope, dependencies, function(checked)
			return Theme.color(checked and "OnAccent" or "TextMuted"):get()
		end),
		TextSize = Theme.Text.Small,
		On = {
			Activated = function()
				if not disabled:get() then
					options.OnToggled(not value:get())
					Motion.popIn(scale, 0.7)
				end
			end,
		},
	}
	for property, propValue in options.Props or {} do
		props[property] = propValue
	end

	local button = New(scope, "TextButton", props)
	Corner(scope, button, "Small", "Border")
	scale = New(scope, "UIScale", { Parent = button })
	return button
end
