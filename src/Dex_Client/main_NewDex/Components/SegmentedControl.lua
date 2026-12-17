local Corner = require(script.Parent.Corner)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--- options: Choices, Value (State), OnSelected(choice), Props
return function(scope, options): Frame
	local container = New(scope, "Frame", {
		Name = options.Name or "SegmentedControl",
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
	})
	for property, value in options.Props or {} do
		(container :: any)[property] = value
	end
	Corner(scope, container, "Medium", "BorderSubtle")

	local width = 1 / #options.Choices
	local function thumbPosition(choice)
		return UDim2.new(width * ((table.find(options.Choices, choice) or 1) - 1), 2, 0, 2)
	end
	local thumb = New(scope, "Frame", {
		Name = "Thumb",
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Position = thumbPosition(options.Value:get()),
		Size = UDim2.new(width, -4, 1, -4),
		Parent = container,
	})
	Corner(scope, thumb, "Small")
	scope:Add(options.Value:onChange(function(choice)
		Motion.to(thumb, Motion.Normal, { Position = thumbPosition(choice) })
	end))

	for index, choice in options.Choices do
		New(scope, "TextButton", {
			Name = `{choice}Choice`,
			Font = Theme.FontBold,
			Position = UDim2.fromScale(width * (index - 1), 0),
			Size = UDim2.fromScale(width, 1),
			Text = choice,
			TextColor3 = State.computed(scope, { options.Value, Theme.Mode }, function(value)
				return Theme.color(if value == choice then "OnAccent" else "TextMuted"):get()
			end),
			TextSize = Theme.Text.Small,
			ZIndex = 2,
			Parent = container,
			On = {
				Activated = function()
					options.OnSelected(choice)
				end,
			},
		})
	end
	return container
end
