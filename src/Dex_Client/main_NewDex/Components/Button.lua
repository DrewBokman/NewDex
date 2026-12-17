-- A button. Its Variant is "Primary" or "Secondary" (the default).

local Corner = require(script.Parent.Corner)
local Interaction = require(script.Parent.Interaction)
local New = require(script.Parent.Parent.Core.New)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

-- Primary buttons hover and press with darker shades of Accent, so their light text stays readable
local VARIANTS = {
	Primary = { Base = "Accent", Text = "OnAccent", HoverShade = 0.92, PressShade = 0.82 },
	Secondary = { Base = "SurfaceRaised", Border = "Border", Text = "Text" },
}

--- Returns a State of the theme color named base, with its brightness multiplied by factor
local function shade(scope, base: string, factor: number)
	return State.computed(scope, { Theme.color(base) }, function(color: Color3)
		local hue, saturation, value = color:ToHSV()
		return Color3.fromHSV(hue, saturation, math.clamp(value * factor, 0, 1))
	end)
end

--- options: Variant, OnActivated, Props
return function(scope, options): TextButton
	local variant = VARIANTS[options.Variant or "Secondary"]
	if variant.HoverShade then
		variant = table.clone(variant)
		variant.Hover = shade(scope, variant.Base, variant.HoverShade)
		variant.Press = shade(scope, variant.Base, variant.PressShade)
	end
	local props = {
		Name = options.Name or "Button",
		Font = Theme.Font,
		Size = UDim2.fromOffset(80, Theme.Control),
		TextColor3 = Theme.color(variant.Text),
		TextSize = Theme.Text.Body,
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
	Corner(scope, button, "Medium", variant.Border)
	Interaction(scope, button, variant)
	return button
end
