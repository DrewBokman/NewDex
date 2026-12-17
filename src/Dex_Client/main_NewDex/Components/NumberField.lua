--!strict
local Label = require(script.Parent.Label)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.TextField)
local Theme = require(script.Parent.Parent.Theme)

--[[
	A number with a label before it. Decimals is how many it shows, and a value typed in is given to
	OnChanged, and shown once Value changes. Editable is as in TextField. Props are set on the Frame.
]]
export type Options = {
	Label: string,
	LabelWidth: number?,
	Value: State.State<number>,
	Decimals: number?,
	Editable: (boolean | State.State<boolean>)?,
	OnChanged: (value: number) -> (),
	Name: string?,
	Props: New.Props?,
}

return function(scope: Scope.Scope, options: Options): Frame
	local container = New(scope, "Frame", options.Props)
	if not (options.Props and options.Props.Name) then
		container.Name = options.Name or "NumberField"
	end
	local width = options.LabelWidth or 16
	Label(scope, {
		Name = "Label",
		Size = UDim2.new(0, width, 1, 0),
		Text = options.Label,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		Parent = container,
	})
	local box: TextBox
	local shownText = ""
	local function show()
		local text = string.format(`%.{options.Decimals or 0}f`, options.Value:get())
		if string.find(text, ".", 1, true) then
			text = (string.gsub((string.gsub(text, "0+$", "")), "%.$", ""))
		end
		shownText = text
		box.Text = text
	end
	local _
	_, box = TextField(scope, {
		Editable = options.Editable,
		Props = {
			Name = "ValueField",
			Position = UDim2.fromOffset(width + 4, 0),
			Size = UDim2.new(1, -width - 4, 1, 0),
			Parent = container,
		},
		OnSubmit = function(text: string)
			-- Text is rounded, so ignore it unless it was edited
			local number = if text ~= shownText then tonumber(text) else nil
			if number and number == number and math.abs(number) < math.huge then
				options.OnChanged(number)
			end
			show()
		end,
	})
	scope:Add(options.Value:observe(function()
		if not box:IsFocused() then
			show()
		end
	end))
	return container
end
