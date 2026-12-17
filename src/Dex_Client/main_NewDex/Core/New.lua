--!strict
-- New(scope, className, props, children?). Props can be States, and On = { Event = handler }.

local State = require(script.Parent.State)

export type Props = { [string]: any }
-- What New needs from a Core.Scope
type Owner = { Add: (self: any, object: any) -> any, Connect: (self: any, event: any, handler: any) -> any }

local DEFAULTS: { [string]: Props } = {
	Frame = { BorderSizePixel = 0, BackgroundTransparency = 1 },
	TextLabel = { BorderSizePixel = 0, BackgroundTransparency = 1, Text = "", TextXAlignment = Enum.TextXAlignment.Left },
	TextButton = { BorderSizePixel = 0, BackgroundTransparency = 1, Text = "", AutoButtonColor = false },
	TextBox = {
		BorderSizePixel = 0,
		BackgroundTransparency = 1,
		Text = "",
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
	},
	ViewportFrame = { BorderSizePixel = 0 },
	ImageLabel = { BorderSizePixel = 0, BackgroundTransparency = 1 },
	ScrollingFrame = { BorderSizePixel = 0, BackgroundTransparency = 1, CanvasSize = UDim2.new() },
	ScreenGui = { ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling },
	UIListLayout = { SortOrder = Enum.SortOrder.LayoutOrder },
	UIStroke = { ApplyStrokeMode = Enum.ApplyStrokeMode.Border },
}

return function(scope: Owner, className: string, props: Props?, children: { Instance }?): any
	local instance: any = scope:Add((Instance.new :: any)(className))

	local defaults: Props, given: Props = DEFAULTS[className] or {}, props or {}
	for property, value in defaults do
		instance[property] = value
	end
	for property, value in given do
		if property == "Parent" or property == "On" then
			continue
		elseif State.is(value) then
			scope:Add(value:observe(function(current)
				instance[property] = current
			end))
		else
			instance[property] = value
		end
	end
	if children then
		for _, child in children do
			child.Parent = instance
		end
	end
	if given.On then
		for event, handler in given.On do
			scope:Connect(instance[event], handler)
		end
	end
	if given.Parent then
		instance.Parent = given.Parent
	end

	return instance
end
