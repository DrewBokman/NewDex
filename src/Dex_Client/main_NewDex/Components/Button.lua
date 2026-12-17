--!strict
-- A button. Its Variant is "Primary" or "Secondary" (the default).

local Corner = require(script.Parent.Corner)
local Interaction = require(script.Parent.Interaction)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

-- How a variant looks: theme color names, and for Primary the shades of Base it hovers and presses with
type Variant = {
	Base: string,
	Text: string,
	Border: string?,
	HoverShade: number?,
	PressShade: number?,
	Hover: Interaction.Color?,
	Press: Interaction.Color?,
}

-- Primary buttons hover and press with darker shades of Accent, so their light text stays readable
local VARIANTS: { [string]: Variant } = {
	Primary = { Base = "Accent", Text = "OnAccent", HoverShade = 0.92, PressShade = 0.82 },
	Secondary = { Base = "SurfaceRaised", Border = "Border", Text = "Text" },
}

--- Returns a State of the theme color named base, with its brightness multiplied by factor
local function shade(scope: Scope.Scope, base: string, factor: number): State.State<Color3>
	return State.computed(scope, { Theme.color(base) }, function(color: Color3)
		local hue, saturation, value = color:ToHSV()
		return Color3.fromHSV(hue, saturation, math.clamp(value * factor, 0, 1))
	end)
end

--- Name defaults to "Button". Props are set on the TextButton, after the button's own.
export type Options = {
	Variant: string?,
	Name: string?,
	OnActivated: ((...any) -> ())?,
	Props: New.Props?,
}

return function(scope: Scope.Scope, options: Options): TextButton
	local variant = VARIANTS[options.Variant or "Secondary"]
	local hoverShade, pressShade = variant.HoverShade, variant.PressShade
	if hoverShade and pressShade then
		variant = table.clone(variant)
		variant.Hover = shade(scope, variant.Base, hoverShade)
		variant.Press = shade(scope, variant.Base, pressShade)
	end
	local props: New.Props = {
		Name = options.Name or "Button",
		Font = Theme.Font,
		Size = UDim2.fromOffset(80, Theme.Control),
		TextColor3 = Theme.color(variant.Text),
		TextSize = Theme.Text.Body,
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
	Corner(scope, button, "Medium", variant.Border)
	Interaction(scope, button, { Base = variant.Base, Hover = variant.Hover, Press = variant.Press })
	return button
end
