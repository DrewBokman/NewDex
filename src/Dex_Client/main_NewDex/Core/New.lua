-- New(scope, className, props, children?). Props can be States, and On = { Event = handler }.

local State = require(script.Parent.State)

local DEFAULTS = {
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

return function(scope, className: string, props, children)
	local instance = scope:Add(Instance.new(className))

	for property, value in DEFAULTS[className] or {} do
		(instance :: any)[property] = value
	end
	for property, value in props or {} do
		if property == "Parent" or property == "On" then
			continue
		elseif State.is(value) then
			scope:Add(value:observe(function(current)
				(instance :: any)[property] = current
			end))
		else
			(instance :: any)[property] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	if props and props.On then
		for event, handler in props.On do
			scope:Connect((instance :: any)[event], handler)
		end
	end
	if props and props.Parent then
		instance.Parent = props.Parent
	end

	return instance
end
