local Label = require(script.Parent.Parent.Parent.Components.Label)
local New = require(script.Parent.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Parent.Theme)

local ROLES = {
	[Enum.MessageType.MessageOutput] = "Text",
	[Enum.MessageType.MessageInfo] = "Info",
	[Enum.MessageType.MessageWarning] = "Warning",
	[Enum.MessageType.MessageError] = "Danger",
}
local TIME_WIDTH = 66 -- When the context doesn't say

--- context: TextSize, TimeWidth (of the time column), Selected (State of a set of lines) and OnSelected(entry)
return function(scope, item, container, context)
	local timeWidth = context.TimeWidth or TIME_WIDTH
	local button = New(scope, "TextButton", {
		BackgroundColor3 = Theme.color("Selected"),
		Size = UDim2.fromScale(1, 1),
		Parent = container,
		On = {
			Activated = function()
				context.OnSelected(item:get())
			end,
		},
	})
	local timeLabel = Label(scope, {
		Font = Enum.Font.Code,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(0, timeWidth, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = context.TextSize,
		Parent = button,
	})
	local text = Label(scope, {
		Font = Enum.Font.Code,
		Position = UDim2.fromOffset(8 + timeWidth, 0),
		Size = UDim2.new(1, -timeWidth - 16, 1, 0),
		TextSize = context.TextSize,
		Parent = button,
	})

	local function paint()
		local entry = item:get()
		if entry then
			text.TextColor3 = Theme.color(ROLES[entry.Type] or "Text"):get()
			button.BackgroundTransparency = if context.Selected:get()[entry] then 0 else 1
		end
	end
	scope:Add(item:onChange(function(entry)
		if entry then
			timeLabel.Text = entry.Time
			text.Text = entry.Text
			paint()
		end
	end))
	scope:Add(context.Selected:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))
end
