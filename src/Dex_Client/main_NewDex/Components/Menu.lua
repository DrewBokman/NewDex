--!strict
-- Items are { Text, Icon?, Class?, Shortcut?, Disabled?, OnActivated? } or { Divider = true, Text? }

local UserInputService = game:GetService("UserInputService")

local Corner = require(script.Parent.Corner)
local Icon = require(script.Parent.Icon)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Interaction)
local Label = require(script.Parent.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.VirtualList)

local ROW_HEIGHT = 26
local PADDING = 4
local SEARCH_HEIGHT = 32

--[[
	An item, or a divider with an optional heading. Icon is a name in the misc sheet, and Class shows a class's
	icon. Indent is set by open, so items line up when some have icons.
]]
export type Item = {
	Text: string?,
	Icon: string?,
	Class: string?,
	Shortcut: string?,
	Disabled: boolean?,
	OnActivated: (() -> ())?,
	Divider: boolean?,
	Indent: boolean?,
}

-- See open
export type Options = {
	Items: { Item },
	Position: Vector2,
	Width: number?,
	MaxHeight: number?,
	Searchable: boolean?,
	FlipHeight: number?,
	Name: string?,
}

local Menu = {}
local current: Scope.Scope? = nil

--- True for an item that can be activated: not a divider, and not disabled
local function isActivatable(item: Item): boolean
	return not item.Divider and not item.Disabled
end

--- Makes a VirtualList row. highlighted is the item Enter activates in a searchable menu, which is painted.
local function createRow(
	rowScope: Scope.Scope,
	item: State.State<Item?>,
	container: Frame,
	close: () -> (),
	highlighted: State.State<Item?>
)
	local highlight = New(rowScope, "Frame", {
		Name = "Highlight",
		BackgroundColor3 = Theme.color("Selected"),
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = container,
	})
	Corner(rowScope, highlight, "Small")
	local button = New(rowScope, "TextButton", { Name = "Item", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = container })
	Corner(rowScope, button, "Small")
	Interaction(rowScope, button)
	local icon = Icon.new(rowScope, { Name = "Icon", Position = UDim2.fromOffset(7, 5), Parent = button })
	local text = Label(rowScope, { Name = "Text", Size = UDim2.fromScale(1, 1), Parent = button })
	local shortcut = Label(rowScope, {
		Name = "Shortcut",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = button,
	})
	local divider = New(rowScope, "Frame", {
		Name = "Divider",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Theme.color("BorderSubtle"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 1),
		Parent = container,
	})
	local heading = Label(rowScope, {
		Name = "Heading",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		Font = Theme.FontBold,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		Parent = container,
	})

	-- Shows the highlight if the row's item is the highlighted one
	local function paint()
		local data = item:get()
		highlight.Visible = data ~= nil and data == highlighted:get()
	end
	rowScope:Add(highlighted:onChange(paint))
	rowScope:Add(item:observe(function(data: Item?)
		paint()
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

		local class, iconName = data.Class, data.Icon
		icon.Visible = (iconName or class) ~= nil
		icon.ImageTransparency = data.Disabled and 0.6 or 0
		if class then
			Icon.setClass(icon, class)
		elseif iconName then
			Icon.setMisc(icon, iconName)
		end
		text.Position = UDim2.fromOffset(data.Indent and 30 or 8, 0)
		text.Size = UDim2.new(1, data.Indent and -38 or -16, 1, 0)
		text.Text = data.Text or ""
		text.TextColor3 = Theme.color(data.Disabled and "TextDisabled" or "Text"):get()
		shortcut.Text = data.Shortcut or ""
	end))
	rowScope:Connect(button.Activated, function()
		local data = item:get()
		if data and not data.Disabled then
			close()
			local onActivated = data.OnActivated
			if onActivated then
				onActivated()
			end
		end
	end)
end

--[[
	Returns the items whose text contains the query, ignoring case: exact matches first, then those that
	start with it, then the rest, each in their original order. Dividers are left out, unless the query is
	empty: then it returns items itself.
]]
function Menu.search(items: { Item }, query: string): { Item }
	local needle = string.lower(query)
	if needle == "" then
		return items
	end
	local exact: { Item }, starts: { Item }, contains: { Item } = {}, {}, {}
	local seen: { [string]: boolean } = {} -- An item listed twice, as in a group and again at the top, is found once
	for _, item in items do
		local key = `{item.Text}\0{item.Class or ""}`
		if not item.Divider and not seen[key] then
			seen[key] = true
			local text = string.lower(item.Text or "")
			local at = string.find(text, needle, 1, true)
			if text == needle then
				table.insert(exact, item)
			elseif at == 1 then
				table.insert(starts, item)
			elseif at then
				table.insert(contains, item)
			end
		end
	end
	table.move(starts, 1, #starts, #exact + 1, exact)
	table.move(contains, 1, #contains, #exact + 1, exact)
	return exact
end

function Menu.close()
	local scope = current
	if scope then
		current = nil
		scope:Destroy()
	end
end

--[[
	Opens a menu, and closes any other. options: Items, Position, Width?, MaxHeight?, Searchable?, FlipHeight?
	FlipHeight is the height of the button, so the menu can open above it. A searchable menu has a search
	box: with a keyboard, typing highlights the best match, the up and down keys move the highlight, and
	Enter activates the highlighted item. Without one, nothing is highlighted, so the return key of a touch
	keyboard only puts that keyboard away.
]]
function Menu.open(parentScope: Scope.Scope, overlay: ScreenGui, options: Options)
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
	local highlighted = State.value(nil :: Item?)
	local header = options.Searchable and SEARCH_HEIGHT or 0
	local screen = overlay.AbsoluteSize
	local width = options.Width or 220
	local height = math.min(
		#options.Items * ROW_HEIGHT + PADDING * 2 + header,
		options.MaxHeight or 520,
		screen.Y - 8
	)

	local origin = Input.toOffset(overlay, options.Position)
	local x = math.clamp(origin.X, 4, math.max(4, screen.X - width - 4))
	local y = origin.Y
	if y + height > screen.Y - 4 then
		y -= height + (options.FlipHeight or 0)
	end
	y = math.clamp(y, 4, math.max(4, screen.Y - height - 4))

	local blocker = New(scope, "TextButton", {
		Name = options.Name or "Menu",
		Modal = true, -- Frees the mouse in first person and shift lock
		Size = UDim2.fromScale(1, 1),
		Parent = overlay,
		On = { MouseButton1Down = Menu.close, MouseButton2Down = Menu.close },
	})
	local panel = New(scope, "TextButton", {
		Name = "Panel",
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(width, height),
		Parent = blocker,
	})
	Corner(scope, panel, "Large", "Border")
	Theme.frosted(scope, panel, "SurfaceRaised")
	-- Grows away from where it was opened
	local opensUp = y < origin.Y - 4
	Motion.set(panel, { Position = UDim2.fromOffset(x, y + (if opensUp then 8 else -8)) })
	Motion.to(panel, Motion.Normal, { Position = UDim2.fromOffset(x, y) })
	Motion.popIn(New(scope, "UIScale", { Parent = panel }), 0.96)

	local list = VirtualList(scope, {
		Items = visible,
		RowHeight = ROW_HEIGHT,
		CreateRow = function(rowScope, item, container)
			createRow(rowScope, item, container, Menu.close, highlighted)
		end,
		Props = {
			Name = "Items",
			Position = UDim2.fromOffset(PADDING, PADDING + header),
			Size = UDim2.new(1, -PADDING * 2, 1, -PADDING * 2 - header),
			Parent = panel,
		},
	})

	if options.Searchable then
		--- Highlights an item, or nothing, and scrolls to it
		local function highlight(data: Item?)
			highlighted:set(data)
			local index = if data then table.find(visible:get(), data) else nil
			if index then
				list:ScrollTo(index)
			end
		end
		--- Moves the highlight by step, to the next item that can be activated
		local function move(step: number)
			local items = visible:get()
			local marked = highlighted:get()
			local index = (marked and table.find(items, marked)) or (if step > 0 then 0 else #items + 1)
			repeat
				index += step
			until index < 1 or index > #items or isActivatable(items[index])
			if items[index] then
				highlight(items[index])
			end
		end

		local query = State.value("")
		local _, box = TextField(scope, {
			Placeholder = "Search",
			Text = query,
			Props = {
				Name = "SearchField",
				Position = UDim2.fromOffset(PADDING + 2, PADDING + 2),
				Size = UDim2.new(1, -PADDING * 2 - 4, 0, Theme.Control),
				Parent = panel,
			},
			OnSubmit = function(_, enterPressed: boolean)
				local data = highlighted:get()
				if enterPressed and data and isActivatable(data) then
					Menu.close()
					local onActivated = data.OnActivated
					if onActivated then
						onActivated()
					end
				end
			end,
		})
		scope:Add(query:onChange(function(text: string)
			visible:set(Menu.search(options.Items, text))
			highlight(nil)
			-- On a phone, the return key is how the touch keyboard is put away, so it mustn't pick an item
			if text ~= "" and UserInputService.KeyboardEnabled then
				move(1)
			end
		end))
		scope:Connect(UserInputService.InputBegan, function(input: InputObject)
			if box:IsFocused() then
				if input.KeyCode == Enum.KeyCode.Down then
					move(1)
				elseif input.KeyCode == Enum.KeyCode.Up then
					move(-1)
				end
			end
		end)
		Label(scope, {
			Name = "NoMatches",
			Position = UDim2.fromOffset(PADDING, PADDING + header),
			Size = UDim2.new(1, -PADDING * 2, 0, ROW_HEIGHT),
			Text = "No matches found",
			TextColor3 = Theme.color("TextMuted"),
			TextXAlignment = Enum.TextXAlignment.Center,
			Visible = State.computed(scope, { visible }, function(items: { Item })
				return #items == 0
			end),
			Parent = panel,
		})
		if UserInputService.KeyboardEnabled then
			task.defer(function()
				if not scope:IsDestroyed() then
					box:CaptureFocus()
				end
			end)
		end
	end
end

return Menu
