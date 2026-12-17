local TextService = game:GetService("TextService")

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

local function escape(text: string): string
	return (string.gsub(text, "[<>&\"']", {
		["<"] = "&lt;",
		[">"] = "&gt;",
		["&"] = "&amp;",
		['"'] = "&quot;",
		["'"] = "&apos;",
	}))
end

--- A line with its links underlined in color, as rich text
local function linked(text: string, links, color: Color3): string
	local parts, position = {}, 1
	for _, link in links do
		if link.Start >= position then
			table.insert(parts, escape(string.sub(text, position, link.Start - 1)))
			table.insert(
				parts,
				`<font color="#{color:ToHex()}"><u>{escape(string.sub(text, link.Start, link.Finish))}</u></font>`
			)
			position = link.Finish + 1
		end
	end
	table.insert(parts, escape(string.sub(text, position)))
	return table.concat(parts)
end

--- The link at a column of a line (counted in characters from 1), or nil
local function linkAt(text: string, links, column: number)
	for _, link in links do
		local first = utf8.len(string.sub(text, 1, link.Start - 1)) or (link.Start - 1)
		local last = utf8.len(string.sub(text, 1, link.Finish)) or link.Finish
		if column > first and column <= last then
			return link
		end
	end
	return nil
end

--[[
	context: TextSize, TimeWidth (of the time column), Selected (State of a set of lines), OnSelected(entry)
	and OnLink(link, entry), for a click on an instance in the line
]]
local function Row(scope, item, container, context)
	local timeWidth = context.TimeWidth or TIME_WIDTH
	local text
	local button = New(scope, "TextButton", {
		Name = "Row",
		BackgroundColor3 = Theme.color("Selected"),
		Size = UDim2.fromScale(1, 1),
		Parent = container,
		On = {
			Activated = function(input: InputObject?)
				local entry = item:get()
				if entry and entry.Links and context.OnLink and input then
					local charWidth =
						TextService:GetTextSize("M", context.TextSize, Enum.Font.Code, Vector2.new(1e6, 1e6)).X
					local x = input.Position.X - text.AbsolutePosition.X
					local link = linkAt(entry.Text, entry.Links, math.floor(x / charWidth) + 1)
					if link then
						context.OnLink(link, entry)
						return
					end
				end
				context.OnSelected(entry)
			end,
		},
	})
	local timeLabel = Label(scope, {
		Name = "Time",
		Font = Enum.Font.Code,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(0, timeWidth, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = context.TextSize,
		Parent = button,
	})
	text = Label(scope, {
		Name = "Message",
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
			if entry.Links then
				text.RichText = true
				text.Text = linked(entry.Text, entry.Links, Theme.color("Accent"):get())
			else
				text.RichText = false
				text.Text = entry.Text
			end
		end
	end
	scope:Add(item:onChange(function(entry)
		if entry then
			timeLabel.Text = entry.Time
			paint()
		end
	end))
	scope:Add(context.Selected:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))
end

return Row
