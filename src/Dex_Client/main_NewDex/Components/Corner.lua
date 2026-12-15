local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

return function(scope, parent: GuiObject, radius: string, border: string?)
	New(scope, "UICorner", { CornerRadius = Theme.Radius[radius], Parent = parent })
	if border then
		New(scope, "UIStroke", { Color = Theme.color(border), Parent = parent })
	end
end
