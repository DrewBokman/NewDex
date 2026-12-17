local Corner = require(script.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Geometry)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local WIDTH = 220
local ROW_HEIGHT = 32
local PADDING = 6
local TOP = 42 -- Where the panel starts, below the button
local BOTTOM = 8 -- Space the panel leaves at the bottom of the screen
local DIVIDER = 9
local SETTINGS_HEIGHT = DIVIDER + 3 * ROW_HEIGHT

--[[
	options: Apps, an array of { Name, Open (State), SetOpen(open), Show(), IsShown() }, and OnUnload.
	Choosing an app opens it, brings it into view if it's open but can't be seen, and closes it otherwise.
]]
return function(scope, gui: ScreenGui, options)
	local open = State.value(false)

	local button = New(scope, "TextButton", {
		AnchorPoint = Vector2.new(0.5, 0),
		Font = Theme.FontBold,
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(64, 30),
		Text = "Dex",
		TextColor3 = Theme.color("Text"),
		TextSize = Theme.Text.Title,
		Parent = gui,
		On = {
			Activated = function()
				open:set(not open:get())
			end,
		},
	})
	Corner(scope, button, "Full", "Border")
	Interaction(scope, button, { Base = "SurfaceRaised" })
	Theme.glass(scope, button, "SurfaceRaised")

	local panel = New(scope, "Frame", {
		Active = true,
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0.5, 0, 0, TOP),
		Size = UDim2.fromOffset(WIDTH, 0),
		Visible = false,
		Parent = gui,
	}, {
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, PADDING),
			PaddingLeft = UDim.new(0, PADDING),
			PaddingRight = UDim.new(0, PADDING),
			PaddingTop = UDim.new(0, PADDING),
		}),
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "SurfaceRaised")
	-- Frees the mouse in first person and shift lock while the panel is open
	New(scope, "TextButton", { Modal = true, Size = UDim2.new(), Visible = open, Parent = gui })
	local scale = New(scope, "UIScale", { Parent = panel })
	local shown, hidden = UDim2.new(0.5, 0, 0, TOP), UDim2.new(0.5, 0, 0, TOP - 8)
	scope:Add(open:onChange(function(isOpen)
		if isOpen then
			panel.Visible = true
			Motion.set(panel, { Position = hidden })
			Motion.to(panel, Motion.Normal, { Position = shown })
			Motion.popIn(scale)
		else
			Motion.to(scale, Motion.Fast, { Scale = 0.96 })
			Motion.to(panel, Motion.Fast, { Position = hidden }, function()
				panel.Visible = false
			end)
		end
	end))

	-- The apps scroll on screens too short for all of them, and the settings stay below them
	local appList = New(scope, "ScrollingFrame", {
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 4,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Size = UDim2.new(1, 0, 1, -SETTINGS_HEIGHT),
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		Parent = panel,
	}, {
		New(scope, "UIListLayout"),
	})
	local settingsList = New(scope, "Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, SETTINGS_HEIGHT),
		Parent = panel,
	}, {
		New(scope, "UIListLayout"),
	})
	-- Tall enough for every row, or for as many as fit above the bottom of the screen
	local function resize()
		local content = #options.Apps * ROW_HEIGHT + SETTINGS_HEIGHT + 2 * PADDING
		local height = Geometry.launcherHeight(
			content,
			gui.AbsoluteSize.Y - TOP - BOTTOM,
			ROW_HEIGHT + SETTINGS_HEIGHT + 2 * PADDING
		)
		panel.Size = UDim2.fromOffset(WIDTH, height)
	end
	scope:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), resize)
	resize()

	local order = 0
	-- A row in parent, with text on the left and detail (text or a State) on the right
	local function row(parent, text, detail, color, onActivated)
		order += 1
		local item = New(scope, "TextButton", {
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			Parent = parent,
			On = { Activated = onActivated },
		})
		Corner(scope, item, "Medium")
		Interaction(scope, item)
		Label(scope, {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(1, -20, 1, 0),
			Text = text,
			TextColor3 = Theme.color(color),
			Parent = item,
		})
		Label(scope, {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(1, -20, 1, 0),
			Text = detail,
			TextColor3 = Theme.color("Accent"),
			TextSize = Theme.Text.Small,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = item,
		})
	end

	for _, app in options.Apps do
		local detail = State.computed(scope, { app.Open }, function(isOpen)
			return isOpen and "Open" or ""
		end)
		row(appList, app.Name, detail, "Text", function()
			if not app.Open:get() then
				app.SetOpen(true)
			elseif app.IsShown() then
				app.SetOpen(false)
			else
				app.Show()
			end
		end)
	end
	order += 1
	New(scope, "Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, DIVIDER), Parent = settingsList }, {
		New(scope, "Frame", {
			BackgroundColor3 = Theme.color("BorderSubtle"),
			BackgroundTransparency = 0,
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(1, 0, 0, 1),
		}),
	})
	row(settingsList, "Theme", Theme.Mode, "Text", function()
		Theme.Mode:set(Theme.nextMode())
	end)
	-- Roblox's Reduce Motion setting turns animations off whatever Dex's own setting is
	local motionText = State.computed(scope, { Motion.Enabled, Motion.Reduced }, function(enabled, reduced)
		return if reduced then "Off (Reduce Motion)" elseif enabled then "On" else "Off"
	end)
	row(settingsList, "Animations", motionText, "Text", function()
		-- While Roblox's setting keeps them off, switching Dex's would change nothing that can be seen
		if not Motion.Reduced:get() then
			Motion.Enabled:set(not Motion.Enabled:get())
		end
	end)
	row(settingsList, "Unload Dex", "", "Danger", function()
		open:set(false)
		options.OnUnload()
	end)

	scope:Connect(game:GetService("UserInputService").InputBegan, function(input)
		if open:get() and Input.isPrimary(input) then
			-- This gui ignores the inset
			local inset = game:GetService("GuiService"):GetGuiInset()
			local position = Vector2.new(input.Position.X, input.Position.Y)
			local isInside = Input.isWithin(panel, position)
				or Input.isWithin(button, position)
				or Input.isWithin(panel, position - inset)
				or Input.isWithin(button, position - inset)
			if not isInside then
				open:set(false)
			end
		end
	end)

	return {
		--- Drops the button in from above the screen after delay seconds, as Dex starts
		Enter = function(delay: number)
			local shown = button.Position
			Motion.set(button, { Position = UDim2.new(0.5, 0, 0, -button.Size.Y.Offset - 8) })
			Motion.to(button, Motion.delayed(Motion.Settle, delay), { Position = shown })
		end,
	}
end
