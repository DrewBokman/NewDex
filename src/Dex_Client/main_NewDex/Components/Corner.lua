--!strict
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Theme = require(script.Parent.Parent.Theme)

-- Rounds parent's corners by a theme radius, which follows the mode (Classic is square)
return function(scope: Scope.Scope, parent: GuiObject, radius: string, border: string?)
	local corner = New(scope, "UICorner", { CornerRadius = Theme.Radius[radius], Parent = parent })
	if Theme.radius then
		scope:Add(Theme.Mode:observe(function()
			corner.CornerRadius = Theme.radius(radius)
		end))
	end
	if border then
		New(scope, "UIStroke", { Color = Theme.color(border), Parent = parent })
	end
end
