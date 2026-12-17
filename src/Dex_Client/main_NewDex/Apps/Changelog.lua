local Corner = require(script.Parent.Parent.Components.Corner)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

local PADDING = 14
local CARD_PADDING = 12
local HEADER_HEIGHT = 26

local function escape(text: string): string
	return (string.gsub(text, "[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
end

--[[
	What's New: Dex's changelog, newest release first. Each release is a card that opens and closes from
	its header, and only the newest starts open.
	context: Releases (see Data/Changelog, made from docs/Changelog.md)
]]
export type Block = { Title: string?, Text: string, Bullet: boolean? }
export type Release = {
	Version: string,
	Date: string?,
	Sections: { { Title: string?, Blocks: { Block } } },
}
export type Context = { Releases: { Release }? }

return function(scope, content: Frame, context: Context)
	local list = New(scope, "ScrollingFrame", {
		Name = "Changelog",
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 6,
		Size = UDim2.fromScale(1, 1),
		Parent = content,
	}, {
		New(scope, "UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, PADDING),
			PaddingLeft = UDim.new(0, PADDING),
			PaddingRight = UDim.new(0, PADDING),
			PaddingTop = UDim.new(0, PADDING),
		}),
	})
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	-- Text that wraps onto as many lines as it needs
	local function text(parent: Instance, value: string, role: string, size: number, props)
		local label = Label(scope, {
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, size + 4),
			Text = value,
			TextColor3 = Theme.color(role),
			TextSize = size,
			TextTruncate = Enum.TextTruncate.None,
			TextWrapped = true,
			Parent = parent,
		})
		for property, propValue in props or {} do
			(label :: any)[property] = propValue
		end
		return label
	end

	local function stack(parent: Instance, name: string, padding: number): Frame
		return New(scope, "Frame", {
			Name = name,
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 0),
			Parent = parent,
		}, {
			New(scope, "UIListLayout", { Padding = UDim.new(0, padding), SortOrder = Enum.SortOrder.LayoutOrder }),
		})
	end

	-- A change: a dot, then its title in bold and what it does
	local function block(parent: Instance, entry)
		local words = if entry.Title
			then `<b>{escape(entry.Title)}.</b> <font transparency="0.25">{escape(entry.Text)}</font>`
			else escape(entry.Text)
		if not entry.Bullet then
			text(parent, words, "TextMuted", Theme.Text.Body, { Name = "Note", RichText = true })
			return
		end
		local row = New(scope, "Frame", {
			Name = entry.Title or "Change",
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, Theme.Text.Body + 4),
			Parent = parent,
		})
		local dot = New(scope, "Frame", {
			Name = "Dot",
			BackgroundColor3 = Theme.color("Accent"),
			BackgroundTransparency = 0,
			Position = UDim2.fromOffset(2, math.floor((Theme.Text.Body + 4) / 2) - 2),
			Size = UDim2.fromOffset(4, 4),
			Parent = row,
		})
		Corner(scope, dot, "Full")
		text(row, words, "Text", Theme.Text.Body, {
			Name = "Words",
			Position = UDim2.fromOffset(14, 0),
			RichText = true,
			Size = UDim2.new(1, -14, 0, Theme.Text.Body + 4),
		})
	end

	for index, release in context.Releases or {} do
		local newest = index == 1
		local card = New(scope, "Frame", {
			Name = `Release{release.Version}`,
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.color("SurfaceRaised"),
			BackgroundTransparency = 0,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 0),
			Parent = list,
		}, {
			New(scope, "UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
			New(scope, "UIPadding", {
				PaddingBottom = UDim.new(0, CARD_PADDING),
				PaddingLeft = UDim.new(0, CARD_PADDING),
				PaddingRight = UDim.new(0, CARD_PADDING),
				PaddingTop = UDim.new(0, CARD_PADDING),
			}),
		})
		Corner(scope, card, "Large", if newest then "Accent" else "BorderSubtle")
		Theme.glass(scope, card, "SurfaceRaised")

		-- The header opens and closes the release
		local header = New(scope, "TextButton", {
			Name = "Header",
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
			Text = "",
			Parent = card,
		})
		local chevron = Label(scope, {
			Name = "Chevron",
			AnchorPoint = Vector2.new(0, 0.5),
			Font = Theme.FontBold,
			Position = UDim2.new(0, 0, 0.5, 0),
			Size = UDim2.fromOffset(14, HEADER_HEIGHT),
			Text = "›",
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Title,
			TextXAlignment = Enum.TextXAlignment.Center,
			Parent = header,
		})
		local version = Label(scope, {
			Name = "Version",
			AutomaticSize = Enum.AutomaticSize.X,
			Font = Theme.FontBold,
			Position = UDim2.fromOffset(20, 0),
			Size = UDim2.fromOffset(0, HEADER_HEIGHT),
			Text = release.Version,
			TextSize = Theme.Text.Title,
			Parent = header,
		})
		if newest then
			local pill = Label(scope, {
				Name = "Latest",
				AnchorPoint = Vector2.new(0, 0.5),
				AutomaticSize = Enum.AutomaticSize.X,
				BackgroundColor3 = Theme.color("Accent"),
				BackgroundTransparency = 0.85,
				Font = Theme.FontBold,
				Position = UDim2.new(0, 0, 0.5, 0),
				Size = UDim2.fromOffset(0, 18),
				Text = "Latest",
				TextColor3 = Theme.color("Accent"),
				TextSize = Theme.Text.Small,
				TextXAlignment = Enum.TextXAlignment.Center,
				Parent = header,
			})
			New(scope, "UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), Parent = pill })
			Corner(scope, pill, "Full")
			local function place()
				pill.Position = UDim2.new(0, 20 + version.AbsoluteSize.X + 8, 0.5, 0)
			end
			scope:Connect(version:GetPropertyChangedSignal("AbsoluteSize"), place)
			place()
		end
		if release.Date then
			Label(scope, {
				Name = "Date",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.new(0.5, 0, 0, HEADER_HEIGHT),
				Text = release.Date,
				TextColor3 = Theme.color("TextMuted"),
				TextSize = Theme.Text.Small,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = header,
			})
		end

		local body = stack(card, "Body", 10)
		for _, section in release.Sections do
			local group = stack(body, section.Title or "Summary", 6)
			if section.Title then
				text(group, string.upper(section.Title), "TextMuted", Theme.Text.Small, {
					Name = "Heading",
					Font = Theme.FontBold,
				})
			end
			for _, entry in section.Blocks do
				block(group, entry)
			end
		end

		local open = newest
		local function show(animate: boolean)
			body.Visible = open
			local rotation = if open then 90 else 0
			if animate then
				Motion.to(chevron, Motion.Normal, { Rotation = rotation })
			else
				Motion.set(chevron, { Rotation = rotation })
			end
		end
		show(false)
		scope:Connect(header.Activated, function()
			open = not open
			show(true)
		end)
	end
end
