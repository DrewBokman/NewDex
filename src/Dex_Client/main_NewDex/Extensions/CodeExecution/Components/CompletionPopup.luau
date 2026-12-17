local Dex = script:FindFirstAncestor("main_NewDex")

local Corner = require(Dex.Components.Corner)
local Input = require(Dex.Core.Input)
local Interaction = require(Dex.Components.Interaction)
local Label = require(Dex.Components.Label)
local New = require(Dex.Core.New)
local Theme = require(Dex.Theme)

local ROWS = 8
local ROW_HEIGHT = 22
local WIDTH = 320
local SCROLL_BAR = 3
local WHEEL_ROWS = 3 -- Rows scrolled by a notch of the mouse wheel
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

--[[
	The list of suggestions. onAccept(item) runs when a row is clicked or tapped, and onReleased(), if given,
	after a press on the list ends, deferred so a click is handled first. The mouse wheel and dragging a finger
	scroll the list. Returns { Show(list, below, above), Hide, Move(step), Selected, IsPressed }, where below
	and above are where the list opens, depending on the space left.
]]
return function(parentScope, overlay: ScreenGui, onAccept, onReleased)
	local scope = parentScope:Child()
	local items, selected, first = {}, 1, 1
	local popup, thumb = nil, nil
	local rows = {}
	local anchorBelow, anchorAbove = Vector2.zero, Vector2.zero
	local pressing = 0 -- Presses on the list that haven't ended
	local dragged = false -- The last press scrolled the list, so it doesn't pick a row
	local wheel = 0 -- Wheel movement that hasn't scrolled a whole row yet

	-- The first row shown when the list is scrolled to the end
	local function lastFirst(): number
		return math.max(1, #items - ROWS + 1)
	end

	local function draw()
		first = math.clamp(first, 1, lastFirst())
		for index, row in rows do
			local position = first + index - 1
			local item = items[position]
			row.Button.Visible = item ~= nil
			row.Highlight.Visible = item ~= nil and position == selected
			if item then
				local badge = BADGES[item.Kind] or { "?", "TextMuted" }
				row.Badge.Text = badge[1]
				row.Badge.TextColor3 = Theme.color(badge[2]):get()
				row.Label.Text = item.Label
				row.Detail.Text = item.Detail or item.Kind or ""
			end
		end
		local shown = math.min(ROWS, #items)
		local height = shown * ROW_HEIGHT + 8
		local screen = overlay.AbsoluteSize
		local y = anchorBelow.Y
		if y + height > screen.Y - 4 then
			y = anchorAbove.Y - height
		end
		local x = math.clamp(anchorBelow.X - 28, 4, math.max(4, screen.X - WIDTH - 4))
		popup.Position = UDim2.fromOffset(x, y)
		popup.Size = UDim2.fromOffset(WIDTH, height)
		popup.Visible = true
		-- Shows that there are more rows, and where these are
		thumb.Visible = #items > ROWS
		if #items > ROWS then
			local track = shown * ROW_HEIGHT
			local size = math.max(12, track * ROWS / #items)
			thumb.Size = UDim2.fromOffset(SCROLL_BAR, size)
			thumb.Position = UDim2.fromOffset(WIDTH - SCROLL_BAR - 1, 4 + (track - size) * (first - 1) / (lastFirst() - 1))
		end
	end

	-- Scrolls the list to start at row, without moving the selection. A hidden list stays hidden.
	local function scrollTo(row: number)
		local target = math.clamp(row, 1, lastFirst())
		if target ~= first and #items > 0 then
			first = target
			draw()
		end
	end

	-- Counts a press on a row until it ends. A finger dragged up or down scrolls the list.
	local function onPressed(input: InputObject)
		pressing += 1
		dragged = false
		local start = first
		local isTouch = input.UserInputType == Enum.UserInputType.Touch
		Input.drag(scope, input, function(_, moved)
			local rowsMoved = math.round(-moved.Y / ROW_HEIGHT)
			if isTouch and rowsMoved ~= 0 then
				dragged = true
				scrollTo(start + rowsMoved)
			end
		end, function()
			pressing = math.max(0, pressing - 1)
			if onReleased then
				task.defer(onReleased)
			end
		end)
	end

	local function create()
		popup = New(scope, "Frame", {
			Name = "CompletionPopup",
			BackgroundColor3 = Theme.color("SurfaceRaised"),
			BackgroundTransparency = 0,
			Visible = false,
			ZIndex = 50,
			Parent = overlay,
		})
		Corner(scope, popup, "Medium", "Border")
		thumb = New(scope, "Frame", {
			Name = "ScrollThumb",
			BackgroundColor3 = Theme.color("Border"),
			BackgroundTransparency = 0,
			Visible = false,
			ZIndex = 52,
			Parent = popup,
		})
		Corner(scope, thumb, "Full")
		for index = 1, ROWS do
			local position = UDim2.fromOffset(4, 4 + (index - 1) * ROW_HEIGHT)
			local size = UDim2.new(1, -8, 0, ROW_HEIGHT)
			-- The selected row is painted under the button, which shows the hover color
			local highlight = New(scope, "Frame", {
				Name = "SuggestionHighlight",
				BackgroundColor3 = Theme.color("Selected"),
				BackgroundTransparency = 0,
				Position = position,
				Size = size,
				Visible = false,
				ZIndex = 51,
				Parent = popup,
			})
			Corner(scope, highlight, "Small")
			local button = New(scope, "TextButton", {
				Name = "Suggestion",
				Position = position,
				Size = size,
				ZIndex = 52,
				Parent = popup,
				On = {
					Activated = function()
						local item = items[first + index - 1]
						if item and not dragged then
							onAccept(item)
						end
					end,
					InputBegan = function(input)
						if Input.isPrimary(input) then
							onPressed(input)
						end
					end,
					InputChanged = function(input)
						if input.UserInputType == Enum.UserInputType.MouseWheel then
							wheel -= input.Position.Z * WHEEL_ROWS
							local whole = if wheel > 0 then math.floor(wheel) else math.ceil(wheel)
							wheel -= whole
							scrollTo(first + whole)
						end
					end,
				},
			})
			Corner(scope, button, "Small")
			Interaction(scope, button)
			rows[index] = {
				Button = button,
				Highlight = highlight,
				Badge = Label(scope, {
					Name = "Kind",
					Font = Theme.FontBold,
					Size = UDim2.new(0, 22, 1, 0),
					TextSize = Theme.Text.Small,
					TextXAlignment = Enum.TextXAlignment.Center,
					ZIndex = 53,
					Parent = button,
				}),
				Label = Label(scope, {
					Name = "Label",
					Font = Enum.Font.Code,
					Position = UDim2.fromOffset(24, 0),
					Size = UDim2.new(1, -120, 1, 0),
					ZIndex = 53,
					Parent = button,
				}),
				Detail = Label(scope, {
					Name = "Detail",
					Position = UDim2.new(1, -96, 0, 0),
					Size = UDim2.new(0, 90, 1, 0),
					TextColor3 = Theme.color("TextDisabled"),
					TextSize = Theme.Text.Small,
					TextXAlignment = Enum.TextXAlignment.Right,
					ZIndex = 53,
					Parent = button,
				}),
			}
		end
	end

	scope:Add(Theme.Mode:onChange(function()
		if popup and popup.Visible then
			draw()
		end
	end))

	local controller = {}

	--- Shows list with the first item selected
	function controller.Show(list, below: Vector2, above: Vector2)
		if not popup then
			create()
		end
		items, selected, first, wheel = list, 1, 1, 0
		anchorBelow, anchorAbove = Input.toOffset(overlay, below), Input.toOffset(overlay, above)
		draw()
	end

	function controller.Hide()
		items = {}
		if popup then
			popup.Visible = false
		end
	end

	--- Moves the selection by step, wrapping around, and scrolls to it
	function controller.Move(step: number)
		if #items > 0 then
			selected = ((selected - 1 + step) % #items) + 1
			if selected < first then
				first = selected
			elseif selected >= first + ROWS then
				first = selected - ROWS + 1
			end
			draw()
		end
	end

	function controller.Selected()
		return items[selected]
	end

	--- True while the list is being pressed, which takes the focus from the text box
	function controller.IsPressed(): boolean
		return pressing > 0
	end

	return controller
end
