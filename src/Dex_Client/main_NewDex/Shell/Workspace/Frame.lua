--!strict
-- A window's frame: its background, its title bar with its buttons, and the Frame its app builds in

local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Parent.Components.Label)
local Metrics = require(script.Parent.Metrics)
local New = require(script.Parent.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Parent.Theme)
local Types = require(script.Parent.Types)

-- What the frame's parts do when they're pressed
export type Actions = {
	Focus: () -> (),
	Drag: (input: InputObject) -> (),
	ToggleDock: () -> (),
}

--- Makes window.Frame and window.Scale on gui. Returns the Frame for the window's contents.
return function(scope: any, gui: ScreenGui, window: Types.Window, options: Types.Options, actions: Actions): any
	window.Frame = New(scope, "TextButton", {
		Name = string.gsub(options.Title or "", "[^%w]", "") .. "Window",
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Visible = false,
		Parent = gui,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					actions.Focus()
				end
			end,
		},
	})
	if options.Translucent then
		Theme.translucent(scope, window.Frame, "Surface", true)
	else
		Theme.glass(scope, window.Frame, "Surface")
	end
	window.Scale = New(scope, "UIScale", { Parent = window.Frame })
	local corner = New(scope, "UICorner", { Parent = window.Frame })
	local titleCorner = nil
	if options.Translucent then
		-- The window shows the game through it, but its title bar stays solid. Its backing reaches below
		-- the title bar and is clipped there, so only its top corners are rounded, like the window's.
		local clip = New(scope, "Frame", {
			Name = "TitleClip",
			ClipsDescendants = true,
			Size = UDim2.new(1, 0, 0, Metrics.TITLE_HEIGHT),
			ZIndex = 0,
			Parent = window.Frame,
		})
		local backing = New(scope, "Frame", {
			Name = "TitleBacking",
			BackgroundColor3 = Theme.color("Surface"),
			Size = UDim2.new(1, 0, 0, Metrics.TITLE_HEIGHT + 16),
			ZIndex = 0,
			Parent = clip,
		})
		Theme.glass(scope, backing, "Surface")
		titleCorner = New(scope, "UICorner", { Parent = backing })
	end
	New(scope, "UIStroke", { Color = Theme.color("Border"), Parent = window.Frame })

	local title = New(scope, "TextButton", {
		Name = "TitleBar",
		Size = UDim2.new(1, 0, 0, Metrics.TITLE_HEIGHT),
		Parent = window.Frame,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					actions.Focus()
					actions.Drag(input)
				end
			end,
		},
	})
	Label(scope, {
		Name = "Title",
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -21 - Metrics.BUTTONS_WIDTH, 1, 0),
		Text = options.Title,
		Parent = title,
	})
	local function titleButton(name, text, offset, onActivated)
		local button = New(scope, "TextButton", {
			Name = name,
			Font = Theme.FontBold,
			Position = UDim2.new(1, offset, 0, (Metrics.TITLE_HEIGHT - Metrics.BUTTON) / 2),
			Size = UDim2.fromOffset(Metrics.BUTTON, Metrics.BUTTON),
			Text = text,
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Title,
			Parent = title,
			On = { Activated = onActivated },
		})
		Corner(scope, button, "Small")
		Interaction(scope, button)
		return button
	end
	titleButton("CloseButton", "×", -5 - Metrics.BUTTON, function()
		window.Open:set(false)
	end)
	local dockButton = titleButton("DockButton", "", -Metrics.BUTTONS_WIDTH, actions.ToggleDock)

	local content = New(scope, "Frame", {
		Name = "Content",
		ClipsDescendants = true,
		Position = UDim2.fromOffset(0, Metrics.TITLE_HEIGHT),
		Size = UDim2.new(1, 0, 1, -Metrics.TITLE_HEIGHT),
		Parent = window.Frame,
	})
	local function round()
		corner.CornerRadius = if window.Docked:get() then UDim.new() else Theme.radius("Large")
		if titleCorner then
			titleCorner.CornerRadius = corner.CornerRadius
		end
	end
	scope:Add(Theme.Mode:onChange(round))
	scope:Add(window.Docked:observe(function(side)
		round()
		dockButton.Text = if side then "‹›" else "»"
	end))
	return content
end
