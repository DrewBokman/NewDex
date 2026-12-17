local Corner = require(script.Parent.Parent.Components.Corner)
local Label = require(script.Parent.Parent.Components.Label)
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

local PADDING = 14
local CARD_PADDING = 12
local AVATAR = 30

-- A person is { Name, Role }, and Role can be left out
export type Section = { Title: string, Highlight: boolean?, People: { { string } }? }

--- What the app is given: Dex's version, and the credits (see Data/Credits)
export type Context = { Version: string, Credits: { Section }? }

return function(scope, content: Frame, context: Context)
	local list = New(scope, "ScrollingFrame", {
		Name = "About",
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

	-- A rounded panel that grows to fit what's in it, stacked top to bottom
	local function card(parent: Instance, name: string, highlight: boolean?): Frame
		local frame = New(scope, "Frame", {
			Name = name,
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.color("SurfaceRaised"),
			BackgroundTransparency = 0,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 0),
			Parent = parent,
		}, {
			New(scope, "UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
			New(scope, "UIPadding", {
				PaddingBottom = UDim.new(0, CARD_PADDING),
				PaddingLeft = UDim.new(0, CARD_PADDING),
				PaddingRight = UDim.new(0, CARD_PADDING),
				PaddingTop = UDim.new(0, CARD_PADDING),
			}),
		})
		Corner(scope, frame, "Large", if highlight then "Accent" else "BorderSubtle")
		Theme.glass(scope, frame, "SurfaceRaised")
		return frame
	end

	-- Text that wraps onto as many lines as it needs
	local function text(parent: Instance, value: string, role: string, size: number, bold: boolean?, props)
		local label = Label(scope, {
			AutomaticSize = Enum.AutomaticSize.Y,
			Font = if bold then Theme.FontBold else Theme.Font,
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

	-- The header: the name, an accent line like the loading screen's, the version and what Dex is
	local hero = card(list, "Header")
	local title = New(scope, "Frame", {
		Name = "TitleRow",
		LayoutOrder = nextOrder(),
		Size = UDim2.new(1, 0, 0, 40),
		Parent = hero,
	})
	Label(scope, {
		Name = "Title",
		Font = Theme.FontBold,
		Size = UDim2.new(1, -120, 0, 34),
		Text = "Dex",
		TextSize = Theme.Text.Display,
		Parent = title,
	})
	local underline = New(scope, "Frame", {
		Name = "Underline",
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(1, 34),
		Size = UDim2.fromOffset(28, 3),
		Parent = title,
	})
	Corner(scope, underline, "Full")
	local version = Label(scope, {
		Name = "Version",
		AnchorPoint = Vector2.new(1, 0.5),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0.85,
		Font = Theme.FontBold,
		Position = UDim2.new(1, 0, 0, 18),
		Size = UDim2.fromOffset(0, 22),
		Text = context.Version,
		TextColor3 = Theme.color("Accent"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = title,
	})
	New(scope, "UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = version })
	Corner(scope, version, "Full")
	text(hero, "An in-game explorer for the Roblox games you make.", "TextMuted", Theme.Text.Body, false, { Name = "Tagline" })

	-- A person: a round badge with their initial, their name, and what they did
	local function person(parent: Instance, name: string, role: string?, highlight: boolean?)
		local row = New(scope, "Frame", {
			Name = name,
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, AVATAR),
			Parent = parent,
		})
		local badge = Label(scope, {
			Name = "Badge",
			BackgroundColor3 = Theme.color(if highlight then "Accent" else "Hover"),
			BackgroundTransparency = if highlight then 0.75 else 0,
			Font = Theme.FontBold,
			Size = UDim2.fromOffset(AVATAR, AVATAR),
			Text = string.upper(string.sub(name, 1, 1)),
			TextColor3 = Theme.color(if highlight then "Accent" else "TextMuted"),
			TextSize = Theme.Text.Title,
			TextXAlignment = Enum.TextXAlignment.Center,
			Parent = row,
		})
		Corner(scope, badge, "Full")
		local words = New(scope, "Frame", {
			Name = "Details",
			AutomaticSize = Enum.AutomaticSize.Y,
			Position = UDim2.fromOffset(AVATAR + 10, 0),
			Size = UDim2.new(1, -AVATAR - 10, 0, 0),
			Parent = row,
		}, {
			New(scope, "UIListLayout", { Padding = UDim.new(0, 1), SortOrder = Enum.SortOrder.LayoutOrder }),
		})
		text(words, name, "Text", if highlight then Theme.Text.Title else Theme.Text.Body, true, { Name = "PersonName" })
		if role then
			text(words, role, "TextMuted", Theme.Text.Small, false, { Name = "Role" })
		else
			-- Centred next to the badge when there's no role
			words.Position = UDim2.new(0, AVATAR + 10, 0, (AVATAR - Theme.Text.Body - 4) / 2)
		end
	end

	for _, section in context.Credits or {} do
		text(list, string.upper(section.Title), "TextMuted", Theme.Text.Small, true, {
			Name = `{section.Title}Heading`,
			Size = UDim2.new(1, -4, 0, Theme.Text.Small + 4),
			Position = UDim2.fromOffset(4, 0),
		})
		local group = card(list, `{section.Title}Card`, section.Highlight)
		for _, entry in section.People or {} do
			person(group, entry[1], entry[2], section.Highlight)
		end
	end

	text(list, "MIT licensed", "TextDisabled", Theme.Text.Small, false, {
		Name = "License",
		TextXAlignment = Enum.TextXAlignment.Center,
	})
end
