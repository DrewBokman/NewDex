-- A button. Its Variant is "Primary" or "Secondary" (the default).

local Corner = require(script.Parent.Corner)
local Interaction = require(script.Parent.Interaction)
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

local VARIANTS = {
	Primary = { Base = "Accent", Hover = "Accent", Press = "Selected", Text = "OnAccent" },
	Secondary = { Base = "SurfaceRaised", Border = "Border", Text = "Text" },
}

--- options: Variant, OnActivated, Props
return function(scope, options): TextButton
	local variant = VARIANTS[options.Variant or "Secondary"]
	local props = {
		Font = Theme.Font,
		Size = UDim2.fromOffset(80, Theme.Control),
		TextColor3 = Theme.color(variant.Text),
		TextSize = Theme.Text.Body,
		On = { Activated = options.OnActivated },
	}
	for property, value in options.Props or {} do
		props[property] = value
	end

	local button = New(scope, "TextButton", props)
	Corner(scope, button, "Medium", variant.Border)
	Interaction(scope, button, variant)
	return button
end
