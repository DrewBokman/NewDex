local Corner = require(script.Parent.Corner)
local Interaction = require(script.Parent.Interaction)
local New = require(script.Parent.Parent.Core.New)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--- options: Active (State), OnActivated, Props
return function(scope, options): TextButton
	local active = options.Active or State.value(false)
	local props = {
		Name = options.Name or "IconButton",
		Font = Theme.Font,
		Size = UDim2.fromOffset(Theme.Control, Theme.Control),
		TextColor3 = State.computed(scope, { active, Theme.Mode }, function(isActive)
			return Theme.color(if isActive then "Accent" else "TextMuted"):get()
		end),
		TextSize = Theme.Text.Small,
		On = {
			Activated = function(...)
				Sounds.play("Click")
				if options.OnActivated then
					options.OnActivated(...)
				end
			end,
		},
	}
	for property, value in options.Props or {} do
		props[property] = value
	end
	local button = New(scope, "TextButton", props)
	Corner(scope, button, "Small")
	Interaction(scope, button)
	return button
end
