local Dex = script:FindFirstAncestor("main_NewDex")

local Corner = require(Dex.Components.Corner)
local Label = require(Dex.Components.Label)
local New = require(Dex.Core.New)
local Theme = require(Dex.Theme)

local ROWS = 8
local ROW_HEIGHT = 22
local WIDTH = 320
local BADGES = {
	Local = { "L", "CodeGlobal" },
	Parameter = { "P", "CodeGlobal" },
	Loop = { "L", "CodeGlobal" },
	Function = { "F", "CodeCall" },
	Method = { "M", "CodeCall" },
	Property = { "P", "Info" },
	Field = { "F", "Info" },
	Child = { "C", "CodeString" },
	Event = { "E", "Warning" },
	Enum = { "E", "CodeNumber" },
	EnumItem = { "E", "CodeNumber" },
	Global = { "G", "CodeGlobal" },
	Library = { "G", "CodeGlobal" },
	String = { "S", "CodeString" },
	Keyword = { "K", "CodeKeyword" },
}

--- below and above are where it opens, depending on the space left
return function(parentScope, overlay: ScreenGui, onAccept)
	local scope = parentScope:Child()
	local items, selected, first = {}, 1, 1
	local popup = nil
	local rows = {}
	local anchorBelow, anchorAbove = Vector2.zero, Vector2.zero

	local function create()
		popup = New(scope, "Frame", {
			BackgroundColor3 = Theme.color("SurfaceRaised"),
			BackgroundTransparency = 0,
			Visible = false,
			ZIndex = 50,
			Parent = overlay,
		})
		Corner(scope, popup, "Medium", "Border")
		for index = 1, ROWS do
			local button = New(scope, "TextButton", {
				BackgroundColor3 = Theme.color("Selected"),
				Position = UDim2.fromOffset(4, 4 + (index - 1) * ROW_HEIGHT),
				Size = UDim2.new(1, -8, 0, ROW_HEIGHT),
				ZIndex = 51,
				Parent = popup,
				On = {
					Activated = function()
						local item = items[first + index - 1]
						if item then
							onAccept(item)
						end
					end,
				},
			})
			Corner(scope, button, "Small")
			rows[index] = {
				Button = button,
				Badge = Label(scope, {
					Font = Theme.FontBold,
					Size = UDim2.new(0, 22, 1, 0),
					TextSize = Theme.Text.Small,
					TextXAlignment = Enum.TextXAlignment.Center,
					ZIndex = 52,
					Parent = button,
				}),
				Label = Label(scope, {
					Font = Enum.Font.Code,
					Position = UDim2.fromOffset(24, 0),
					Size = UDim2.new(1, -120, 1, 0),
					ZIndex = 52,
					Parent = button,
				}),
				Detail = Label(scope, {
					Position = UDim2.new(1, -96, 0, 0),
					Size = UDim2.new(0, 90, 1, 0),
					TextColor3 = Theme.color("TextDisabled"),
					TextSize = Theme.Text.Small,
					TextXAlignment = Enum.TextXAlignment.Right,
					ZIndex = 52,
					Parent = button,
				}),
			}
		end
	end

	local function draw()
		if selected < first then
			first = selected
		elseif selected >= first + ROWS then
			first = selected - ROWS + 1
		end
		for index, row in rows do
			local item = items[first + index - 1]
			row.Button.Visible = item ~= nil
			if item then
				local badge = BADGES[item.Kind] or { "?", "TextMuted" }
				row.Badge.Text = badge[1]
				row.Badge.TextColor3 = Theme.color(badge[2]):get()
				row.Label.Text = item.Label
				row.Detail.Text = item.Detail or item.Kind or ""
				row.Button.BackgroundTransparency = if first + index - 1 == selected then 0 else 1
			end
		end
		local height = math.min(ROWS, #items) * ROW_HEIGHT + 8
		local screen = overlay.AbsoluteSize
		local y = anchorBelow.Y
		if y + height > screen.Y - 4 then
			y = anchorAbove.Y - height
		end
		local x = math.clamp(anchorBelow.X - 28, 4, math.max(4, screen.X - WIDTH - 4))
		popup.Position = UDim2.fromOffset(x, y)
		popup.Size = UDim2.fromOffset(WIDTH, height)
		popup.Visible = true
	end
	scope:Add(Theme.Mode:onChange(function()
		if popup and popup.Visible then
			draw()
		end
	end))

	local controller = {}

	function controller.Show(list, below: Vector2, above: Vector2)
		if not popup then
			create()
		end
		items, selected, first = list, 1, 1
		anchorBelow, anchorAbove = below, above
		draw()
	end

	function controller.Hide()
		items = {}
		if popup then
			popup.Visible = false
		end
	end

	function controller.Move(step: number)
		if #items > 0 then
			selected = ((selected - 1 + step) % #items) + 1
			draw()
		end
	end

	function controller.Selected()
		return items[selected]
	end

	return controller
end
