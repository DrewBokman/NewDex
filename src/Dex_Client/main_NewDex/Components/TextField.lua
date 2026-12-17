--!strict
local Corner = require(script.Parent.Corner)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--[[
	options: Placeholder, Text (State), Clearable, Editable, OnSubmit(text, enterPressed), Props.
	Editable is a boolean or a State, true if left out: text that can't be edited is muted.
	Returns the frame and TextBox.
]]
export type Options = {
	Placeholder: string?,
	Text: State.State<string>?,
	Clearable: boolean?,
	Editable: (boolean | State.State<boolean>)?,
	OnSubmit: ((text: string, enterPressed: boolean) -> ())?,
	Name: string?,
	Props: New.Props?,
}

return function(scope: Scope.Scope, options: Options): (Frame, TextBox)
	local text = options.Text or State.value("")
	local focused = State.value(false)
	local editable: boolean | State.State<boolean> = if options.Editable == nil then true else options.Editable
	local textColor = if State.is(editable)
		then State.computed(scope, { editable, Theme.Mode }, function(isEditable: boolean)
			return Theme.color(if isEditable then "Text" else "TextMuted"):get()
		end)
		else Theme.color(if editable then "Text" else "TextMuted")

	local container = New(scope, "Frame", { Name = options.Name or "TextField", BackgroundTransparency = 0, BackgroundColor3 = Theme.color("Field") })
	for property, value in (options.Props or {}) :: New.Props do
		(container :: any)[property] = value
	end
	Corner(scope, container, "Medium")
	local stroke = New(scope, "UIStroke", { Parent = container })
	local function strokeColor()
		return Theme.color(if focused:get() then "Accent" else "BorderSubtle"):get()
	end
	scope:Add(Theme.Mode:observe(function()
		Motion.set(stroke, { Color = strokeColor() })
	end))
	scope:Add(focused:onChange(function()
		Motion.to(stroke, Motion.Normal, { Color = strokeColor() })
	end))

	local box: TextBox
	box = New(scope, "TextBox", {
		Name = "Box",
		Font = Theme.Font,
		PlaceholderColor3 = Theme.color("TextDisabled"),
		PlaceholderText = options.Placeholder or "",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, options.Clearable and -32 or -16, 1, 0),
		Text = text:get(),
		TextColor3 = textColor,
		TextEditable = editable,
		TextSize = Theme.Text.Body,
		ClipsDescendants = true,
		Parent = container,
		On = {
			Focused = function()
				focused:set(true)
			end,
			FocusLost = function(enterPressed: boolean)
				focused:set(false)
				local onSubmit = options.OnSubmit
				if onSubmit then
					onSubmit(box.Text, enterPressed)
				end
			end,
		},
	})
	scope:Connect(box:GetPropertyChangedSignal("Text"), function()
		text:set(box.Text)
	end)
	scope:Add(text:onChange(function(value: string)
		if box.Text ~= value then
			box.Text = value
		end
	end))

	if options.Clearable then
		New(scope, "TextButton", {
			Name = "ClearButton",
			Font = Theme.FontBold,
			Position = UDim2.new(1, -24, 0, 0),
			Size = UDim2.new(0, 24, 1, 0),
			Text = "×",
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Title,
			Visible = State.computed(scope, { text }, function(value: string)
				return value ~= ""
			end),
			Parent = container,
			On = {
				Activated = function()
					text:set("")
				end,
			},
		})
	end

	return container, box
end
