-- Items are { Text, Icon?, Class?, Shortcut?, Disabled?, OnActivated? } or { Divider = true, Text? }

local Corner = require(script.Parent.Corner)
local Icon = require(script.Parent.Icon)
local Interaction = require(script.Parent.Interaction)
local Label = require(script.Parent.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.VirtualList)

local ROW_HEIGHT = 26
local PADDING = 4
local SEARCH_HEIGHT = 32

local Menu = {}
local current

local function createRow(rowScope, item, container, close)
	local button = New(rowScope, "TextButton", { Size = UDim2.fromScale(1, 1), Parent = container })
	Corner(rowScope, button, "Small")
	Interaction(rowScope, button)
	local icon = Icon.new(rowScope, { Position = UDim2.fromOffset(7, 5), Parent = button })
	local text = Label(rowScope, { Size = UDim2.fromScale(1, 1), Parent = button })
	local shortcut = Label(rowScope, {
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = button,
	})
	local divider = New(rowScope, "Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Theme.color("BorderSubtle"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 1),
		Parent = container,
	})
	local heading = Label(rowScope, {
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		Font = Theme.FontBold,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		Parent = container,
	})

	rowScope:Add(item:observe(function(data)
		if not data then
			return
		end
		local isDivider = data.Divider == true
		button.Visible = not isDivider
		divider.Visible = isDivider and not data.Text
		heading.Visible = isDivider
		heading.Text = isDivider and data.Text or ""
		if isDivider then
			return
		end

		local hasIcon = data.Icon or data.Class
		icon.Visible = hasIcon ~= nil
		icon.ImageTransparency = data.Disabled and 0.6 or 0
		if data.Class then
			Icon.setClass(icon, data.Class)
		elseif data.Icon then
			Icon.setMisc(icon, data.Icon)
		end
		text.Position = UDim2.fromOffset(data.Indent and 30 or 8, 0)
		text.Size = UDim2.new(1, data.Indent and -38 or -16, 1, 0)
		text.Text = data.Text
		text.TextColor3 = Theme.color(data.Disabled and "TextDisabled" or "Text"):get()
		shortcut.Text = data.Shortcut or ""
	end))
	rowScope:Connect(button.Activated, function()
		local data = item:get()
		if data and not data.Disabled then
			close()
			if data.OnActivated then
				data.OnActivated()
			end
		end
	end)
end

function Menu.close()
	if current then
		local scope = current
		current = nil
		scope:Destroy()
	end
end

--- FlipHeight is the height of the button, so the menu can open above it
function Menu.open(parentScope, overlay: ScreenGui, options)
	Menu.close()
	local scope = parentScope:Child()
	current = scope

	local indent = false
	for _, item in options.Items do
		indent = indent or item.Icon ~= nil or item.Class ~= nil
	end
	for _, item in options.Items do
		item.Indent = indent
	end

	local visible = State.value(options.Items)
	local header = options.Searchable and SEARCH_HEIGHT or 0
	local screen = overlay.AbsoluteSize
	local width = options.Width or 220
	local height = math.min(
		#options.Items * ROW_HEIGHT + PADDING * 2 + header,
		options.MaxHeight or 520,
		screen.Y - 8
	)

	local x = math.clamp(options.Position.X, 4, math.max(4, screen.X - width - 4))
	local y = options.Position.Y
	if y + height > screen.Y - 4 then
		y -= height + (options.FlipHeight or 0)
	end
	y = math.clamp(y, 4, math.max(4, screen.Y - height - 4))

	local blocker = New(scope, "TextButton", {
		Size = UDim2.fromScale(1, 1),
		Parent = overlay,
		On = { MouseButton1Down = Menu.close, MouseButton2Down = Menu.close },
	})
	local panel = New(scope, "TextButton", {
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(width, height),
		Parent = blocker,
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "SurfaceRaised")
	-- Grows away from where it was opened
	local opensUp = y < options.Position.Y - 4
	Motion.set(panel, { Position = UDim2.fromOffset(x, y + (if opensUp then 8 else -8)) })
	Motion.to(panel, Motion.Normal, { Position = UDim2.fromOffset(x, y) })
	Motion.popIn(New(scope, "UIScale", { Parent = panel }), 0.96)

	VirtualList(scope, {
		Items = visible,
		RowHeight = ROW_HEIGHT,
		CreateRow = function(rowScope, item, container)
			createRow(rowScope, item, container, Menu.close)
		end,
		Props = {
			Position = UDim2.fromOffset(PADDING, PADDING + header),
			Size = UDim2.new(1, -PADDING * 2, 1, -PADDING * 2 - header),
			Parent = panel,
		},
	})

	if options.Searchable then
		local query = State.value("")
		local _, box = TextField(scope, {
			Placeholder = "Search",
			Text = query,
			Props = {
				Position = UDim2.fromOffset(PADDING + 2, PADDING + 2),
				Size = UDim2.new(1, -PADDING * 2 - 4, 0, Theme.Control),
				Parent = panel,
			},
		})
		scope:Add(query:onChange(function(text)
			local needle = string.lower(text)
			local matches = {}
			for _, item in options.Items do
				if needle == "" or (not item.Divider and string.find(string.lower(item.Text), needle, 1, true)) then
					table.insert(matches, item)
				end
			end
			visible:set(matches)
		end))
		if game:GetService("UserInputService").KeyboardEnabled then
			task.defer(function()
				if not scope:IsDestroyed() then
					box:CaptureFocus()
				end
			end)
		end
	end
end

return Menu
