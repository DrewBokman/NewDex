--!strict

local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Theme = require(script.Parent.Parent.Theme)

--- A TextLabel in the theme's font and text color. props are set after those.
return function(scope: Scope.Scope, props: New.Props): TextLabel
	local merged: New.Props = {
		Name = "Label",
		Font = Theme.Font,
		TextColor3 = Theme.color("Text"),
		TextSize = Theme.Text.Body,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}
	for property, value in props do
		merged[property] = value
	end
	return New(scope, "TextLabel", merged)
end
