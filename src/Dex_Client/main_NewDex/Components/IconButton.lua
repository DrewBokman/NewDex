--!strict
local Corner = require(script.Parent.Corner)
local Interaction = require(script.Parent.Interaction)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--- Active is whether it shows in the accent color. Name defaults to "IconButton". Props are set on the TextButton.
export type Options = {
	Active: State.State<boolean>?,
	Name: string?,
	OnActivated: ((...any) -> ())?,
	Props: New.Props?,
}

return function(scope: Scope.Scope, options: Options): TextButton
	local active = options.Active or State.value(false)
	local props: New.Props = {
		Name = options.Name or "IconButton",
		Font = Theme.Font,
		Size = UDim2.fromOffset(Theme.Control, Theme.Control),
		TextColor3 = State.computed(scope, { active, Theme.Mode }, function(isActive: boolean)
			return Theme.color(if isActive then "Accent" else "TextMuted"):get()
		end),
		TextSize = Theme.Text.Small,
		On = {
			Activated = function(...: any)
				Sounds.play("Click")
				local onActivated = options.OnActivated
				if onActivated then
					onActivated(...)
				end
			end,
		},
	}
	for property, value in (options.Props or {}) :: New.Props do
		props[property] = value
	end
	local button = New(scope, "TextButton", props)
	Corner(scope, button, "Small")
	Interaction(scope, button)
	return button
end
