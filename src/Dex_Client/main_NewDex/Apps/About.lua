local Label = require(script.Parent.Parent.Components.Label)
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

local CONTRIBUTORS = {
	{ "SnowyShiro", "Modified GuiToLuaAE" },
	{ "karl-police" },
	{ "EasternBloxxer" },
	{ "xs4u" },
	{ "GuestDaProtogen", "Added additional features, Adonis Plugin" },
	{ "DrewBokman", "Rebuilt interface, server view, standalone release, Remote Spy" },
	{ "Adonis contributors", "Adonis admin system, where this Dex was developed" },
	{ "Lumen", "Luau compiler used for code execution" },
}

return function(scope, content: Frame, context)
	local list = New(scope, "Frame", { Size = UDim2.fromScale(1, 1), Parent = content }, {
		New(scope, "UIListLayout", {
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 4),
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})
	local order = 0
	local function line(text, role, size, isBold)
		order += 1
		Label(scope, {
			Font = if isBold then Theme.FontBold else Theme.Font,
			LayoutOrder = order,
			Size = UDim2.new(1, -32, 0, size + 6),
			Text = text,
			TextColor3 = Theme.color(role),
			TextSize = size,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			Parent = list,
		})
	end

	line("Dex", "Text", Theme.Text.Display, true)
	line(context.Version, "TextMuted", Theme.Text.Body)
	line("Developed by Moon, also known as LorekeeperZinnia", "Text", Theme.Text.Body)
	line("This version is modified. The original was never finished.", "TextMuted", Theme.Text.Small)
	line("", "Text", 6)
	line("Additional contributors", "TextMuted", Theme.Text.Body, true)
	for _, entry in CONTRIBUTORS do
		line(entry[1], "Text", Theme.Text.Body)
		if entry[2] then
			line(entry[2], "TextMuted", Theme.Text.Small)
		end
	end
end
