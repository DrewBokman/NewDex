local Corner = require(script.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Geometry)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local WIDTH = 232
local ROW_HEIGHT = 32
local PADDING = 6
local CAPTION = 24 -- The name of a group of rows above it
local TOP = 42 -- Where the panel starts, below the button
local BOTTOM = 8 -- Space the panel leaves at the bottom of the screen
local DIVIDER = 9
local SETTINGS_HEIGHT = DIVIDER + CAPTION + 3 * ROW_HEIGHT
local OPEN_SCALE = 0.95 -- The size the panel grows from and shrinks to

--[[
	options: Apps, an array of { Name, Open (State), SetOpen(open), Show(), IsShown() }, and OnUnload.
	Choosing an app opens it, brings it into view if it's open but can't be seen, and closes it otherwise.
	The panel closes when an app opens or is brought into view.
]]
return function(scope, gui: ScreenGui, options)
	local open = State.value(false)

	-- A pill with Dex's accent dot, its name, and an arrow that turns while the panel is open
	local button = New(scope, "TextButton", {
		Name = "LauncherButton",
		AnchorPoint = Vector2.new(0.5, 0),
		Font = Theme.FontBold,
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(84, 30),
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
	local dot = New(scope, "Frame", {
		Name = "Dot",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		Parent = button,
	})
	Corner(scope, dot, "Full")
	local arrow = Label(scope, {
		Name = "Arrow",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(12, 12),
		Text = "▾",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = button,
	})
	scope:Add(open:onChange(function(isOpen)
		Motion.to(arrow, Motion.Fast, { Rotation = if isOpen then 180 else 0 })
	end))

	local panel = New(scope, "Frame", {
		Name = "Panel",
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
	-- Frosted, like Dex's menus
	Theme.frosted(scope, panel, "SurfaceRaised")
	-- Frees the mouse in first person and shift lock while the panel is open
	New(scope, "TextButton", { Name = "ModalUnlock", Modal = true, Size = UDim2.new(), Visible = open, Parent = gui })
	-- It fades in as it drops out from under the button, growing from its top, and fades out going back up
	local scale = New(scope, "UIScale", { Parent = panel })
	local shown, hidden = UDim2.new(0.5, 0, 0, TOP), UDim2.new(0.5, 0, 0, TOP - 10)
	scope:Add(open:onChange(function(isOpen)
		Sounds.play(if isOpen then "Open" else "Close")
		local info = if isOpen then Motion.Appear else Motion.Disappear
		if isOpen then
			panel.Visible = true
			if not Motion.isActive() then
				Motion.set(panel, { Position = shown })
				Motion.set(scale, { Scale = 1 })
			elseif panel.Position == shown and scale.Scale == 1 then
				Motion.set(panel, { Position = hidden })
				Motion.set(scale, { Scale = OPEN_SCALE })
			end
		end
		Motion.to(panel, info, { Position = if isOpen then shown else hidden })
		Motion.to(scale, info, { Scale = if isOpen then 1 else OPEN_SCALE })
		Motion.fade(panel, isOpen, info, function()
			panel.Visible = isOpen
		end)
	end))

	-- The apps scroll on screens too short for all of them, and the settings stay below them
	local appList = New(scope, "ScrollingFrame", {
		Name = "AppList",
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
		Name = "SettingsList",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, SETTINGS_HEIGHT),
		Parent = panel,
	}, {
		New(scope, "UIListLayout"),
	})
	-- Tall enough for every row, or for as many as fit above the bottom of the screen
	local function resize()
		local content = CAPTION + #options.Apps * ROW_HEIGHT + SETTINGS_HEIGHT + 2 * PADDING
		local height = Geometry.launcherHeight(
			content,
			gui.AbsoluteSize.Y - TOP - BOTTOM,
			CAPTION + ROW_HEIGHT + SETTINGS_HEIGHT + 2 * PADDING
		)
		panel.Size = UDim2.fromOffset(WIDTH, height)
	end
	scope:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), resize)
	resize()

	local order = 0
	-- The name of the rows after it, small and muted
	local function caption(parent, text)
		order += 1
		local label = Label(scope, {
			Name = string.gsub(text, " ", "") .. "Caption",
			Font = Theme.FontBold,
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, CAPTION),
			Text = string.upper(text),
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Small,
			Parent = parent,
		})
		New(scope, "UIPadding", { PaddingLeft = UDim.new(0, 10), Parent = label })
	end
	--[[
		A row in parent, with text on the left and detail (text or a State) on the right. For an app, marked
		is a State that shows an accent dot before the text while it's open, and its detail is in a pill. A
		setting's detail, its value, is plain muted text.
	]]
	local function row(parent, text, detail, color, onActivated, marked)
		order += 1
		local item = New(scope, "TextButton", {
			Name = string.gsub(text, " ", "") .. "Row",
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			Parent = parent,
			On = { Activated = onActivated },
		})
		Corner(scope, item, "Medium")
		Interaction(scope, item)
		if marked then
			local mark = New(scope, "Frame", {
				Name = "OpenMark",
				AnchorPoint = Vector2.new(0, 0.5),
				BackgroundColor3 = Theme.color("Accent"),
				BackgroundTransparency = 0,
				Position = UDim2.new(0, 10, 0.5, 0),
				Size = UDim2.fromOffset(6, 6),
				Visible = marked,
				Parent = item,
			})
			Corner(scope, mark, "Full")
		end
		Label(scope, {
			Name = "Title",
			Position = UDim2.fromOffset(if marked then 24 else 10, 0),
			Size = UDim2.new(1, if marked then -34 else -20, 1, 0),
			Text = text,
			TextColor3 = Theme.color(color),
			Parent = item,
		})
		local isApp = marked ~= nil
		local pill = Label(scope, {
			Name = "Detail",
			AnchorPoint = Vector2.new(1, 0.5),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = Theme.color("Accent"),
			BackgroundTransparency = if isApp then 0.85 else 1,
			Position = UDim2.new(1, if isApp then -8 else -2, 0.5, 0),
			Size = UDim2.fromOffset(0, 20),
			Text = detail,
			TextColor3 = Theme.color(if isApp then "Accent" else "TextMuted"),
			TextSize = Theme.Text.Small,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = item,
		})
		New(scope, "UIPadding", {
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
			Parent = pill,
		})
		Corner(scope, pill, "Full")
		-- No empty pill
		local function fit()
			pill.Visible = pill.Text ~= ""
		end
		scope:Connect(pill:GetPropertyChangedSignal("Text"), fit)
		fit()
	end

	caption(appList, "Apps")
	for _, app in options.Apps do
		local detail = State.computed(scope, { app.Open }, function(isOpen)
			return isOpen and "Open" or ""
		end)
		local marked = State.computed(scope, { app.Open }, function(isOpen)
			return isOpen
		end)
		row(appList, app.Name, detail, "Text", function()
			if not app.Open:get() then
				open:set(false) -- Out of the way of the window that opens
				app.SetOpen(true)
			elseif app.IsShown() then
				app.SetOpen(false) -- Stays open, to close others
			else
				open:set(false)
				app.Show()
			end
		end, marked)
	end
	order += 1
	New(scope, "Frame", {
		Name = "Divider",
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, DIVIDER),
		Parent = settingsList,
	}, {
		New(scope, "Frame", {
			Name = "Line",
			BackgroundColor3 = Theme.color("BorderSubtle"),
			BackgroundTransparency = 0,
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(1, 0, 0, 1),
		}),
	})
	caption(settingsList, "Dex")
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
