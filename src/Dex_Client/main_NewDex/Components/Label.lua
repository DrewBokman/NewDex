
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

return function(scope, props): TextLabel
	local merged = {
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
