local Corner = require(script.Parent.Parent.Components.Corner)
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

--- options: Apps, an array of { Name, Open (State), SetOpen(open) }, and OnUnload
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
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0.5, 0, 0, 42),
		Size = UDim2.fromOffset(WIDTH, 0),
		Visible = false,
		Parent = gui,
	}, {
		New(scope, "UIListLayout"),
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, PADDING),
			PaddingLeft = UDim.new(0, PADDING),
			PaddingRight = UDim.new(0, PADDING),
			PaddingTop = UDim.new(0, PADDING),
		}),
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "SurfaceRaised")
	local scale = New(scope, "UIScale", { Parent = panel })
	local shown, hidden = UDim2.new(0.5, 0, 0, 42), UDim2.new(0.5, 0, 0, 34)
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

	local order = 0
	local function row(text, detail, color, onActivated)
		order += 1
		local item = New(scope, "TextButton", {
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			Parent = panel,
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
		row(app.Name, detail, "Text", function()
			app.SetOpen(not app.Open:get())
		end)
	end
	order += 1
	New(scope, "Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 9), Parent = panel }, {
		New(scope, "Frame", {
			BackgroundColor3 = Theme.color("BorderSubtle"),
			BackgroundTransparency = 0,
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(1, 0, 0, 1),
		}),
	})
	row("Theme", Theme.Mode, "Text", function()
		Theme.Mode:set(Theme.nextMode())
	end)
	local motionText = State.computed(scope, { Motion.Enabled }, function(enabled)
		return if enabled then "On" else "Off"
	end)
	row("Animations", motionText, "Text", function()
		Motion.Enabled:set(not Motion.Enabled:get())
	end)
	row("Unload Dex", "", "Danger", options.OnUnload)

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
end
