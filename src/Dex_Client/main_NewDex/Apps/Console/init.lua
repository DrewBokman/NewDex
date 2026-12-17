local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local IconButton = require(script.Parent.Parent.Components.IconButton)
local Input = require(script.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Components.Label)
local LineSelection = require(script.LineSelection)
local Logs = require(script.Parent.Parent.Stores.Logs)
local New = require(script.Parent.Parent.Core.New)
local Row = require(script.Row)
local SegmentedControl = require(script.Parent.Parent.Components.SegmentedControl)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)
local Toolbar = require(script.Toolbar)
local VirtualList = require(script.Parent.Parent.Components.VirtualList)

local FOOTER = 8
local DETAIL = 96
local DETAIL_BAR = 28 -- Above the selected lines: how many there are, and buttons for the selection
local TEXT_LIMIT = 16000 -- Characters shown for the selected lines
local FILTERS = {
	{ Text = "Output", Short = "Out", Types = { Enum.MessageType.MessageOutput } },
	{ Text = "Info", Short = "Info", Types = { Enum.MessageType.MessageInfo } },
	{ Text = "Warn", Short = "Warn", Types = { Enum.MessageType.MessageWarning } },
	{ Text = "Error", Short = "Err", Types = { Enum.MessageType.MessageError } },
}

-- Width of a line's time column at a text size
local function timeWidth(size: number): number
	local bounds = TextService:GetTextSize("00:00:00", size, Enum.Font.Code, Vector2.new(10000, 10000))
	return math.ceil(bounds.X) + 8
end

--[[
	What the app is given: the logs it shows, whether its window is open, which views it has ("Client",
	"Server" or both, the default), and what to do when a printed instance is clicked
]]
export type Context = {
	Logs: Logs.Logs,
	Open: State.State<boolean>,
	Views: { string }?,
	OnLink: (link: Logs.Link) -> (),
}

--- Returns what extensions can use
return function(scope, content: Frame, context: Context)
	local logs = context.Logs
	local views = context.Views or { "Client", "Server" }
	local view, query, footer = State.value(views[1]), State.value(""), State.value(FOOTER)
	local textSize = State.value(14)
	local selected = State.value({}) -- Set of the selected lines
	local anchor = nil -- The line a Shift-click selects from
	local shown = State.value({})
	local top = State.value(Toolbar.ROW_PITCH + 8) -- Where the list starts, below the toolbar
	local filters = {}
	for _, filter in FILTERS do
		filters[filter.Types[1]] = State.value(true)
	end

	local function deselect()
		anchor = nil
		selected:set({})
	end
	local function update()
		local needle, result = string.lower(query:get()), {}
		for _, entry in logs[view:get()]:get() do
			local isShown = not filters[entry.Type] or filters[entry.Type]:get()
			if isShown and (needle == "" or string.find(string.lower(entry.Text), needle, 1, true)) then
				table.insert(result, entry)
			end
		end
		shown:set(result)
	end
	for _, name in { "Client", "Server" } do
		scope:Add(logs[name]:onChange(function()
			if view:get() == name and context.Open:get() then
				update()
			end
		end))
	end
	scope:Add(context.Open:onChange(function(open)
		if open then
			update()
		end
	end))
	scope:Add(query:onChange(update))
	scope:Add(view:onChange(function()
		deselect()
		update()
	end))
	for _, filter in filters do
		scope:Add(filter:onChange(update))
	end
	update()
	-- The selected lines which are in view, in order
	local lines = State.computed(scope, { selected, shown }, LineSelection.ordered)

	local bar = New(scope, "Frame", {
		Name = "Toolbar",
		Position = UDim2.fromOffset(8, 4),
		Size = UDim2.new(1, -16, 0, Toolbar.ROW_HEIGHT),
		Parent = content,
	})
	local switch = if #views > 1
		then SegmentedControl(scope, {
			Choices = views,
			Value = view,
			OnSelected = function(name)
				view:set(name)
			end,
			Props = {
				Name = "ViewSwitcher",
				Size = UDim2.fromOffset(Toolbar.SWITCH_WIDTH, Toolbar.ROW_HEIGHT),
				Parent = bar,
			},
		})
		else nil
	local filterGroup = New(scope, "Frame", { Name = "Filters", Parent = bar })
	local filterButtons = {}
	for index, filter in FILTERS do
		local state = filters[filter.Types[1]]
		filterButtons[index] = IconButton(scope, {
			Active = state,
			OnActivated = function()
				state:set(not state:get())
			end,
			Props = { Name = filter.Text .. "Filter", Text = filter.Text, Parent = filterGroup },
		})
	end
	local filterField = TextField(scope, {
		Clearable = true,
		Placeholder = "Filter",
		Text = query,
		Props = { Name = "FilterBox", Parent = bar },
	})
	local buttonGroup = New(scope, "Frame", { Name = "Buttons", Parent = bar })
	local buttonsWidth = 104

	-- Places the toolbar's parts for its width, on more rows when one isn't wide enough
	local laidOut = nil
	local function layout()
		local width = bar.AbsoluteSize.X
		local key = `{width} {buttonsWidth}`
		if width <= 0 or key == laidOut then
			return
		end
		laidOut = key
		local parts, rows, compact = Toolbar.arrange(width, switch ~= nil, buttonsWidth)
		local function place(object, part, y, height)
			object.Position = UDim2.fromOffset(part.X, part.Row * Toolbar.ROW_PITCH + y)
			object.Size = UDim2.fromOffset(part.Width, height)
		end
		if switch then
			place(switch, parts.Switch, 0, Toolbar.ROW_HEIGHT)
		end
		place(filterGroup, parts.Filters, 2, 24)
		local filterWidth = if compact then Toolbar.COMPACT_FILTER_WIDTH else Toolbar.FILTER_WIDTH
		for index, button in filterButtons do
			button.Position = UDim2.fromOffset((index - 1) * filterWidth, 0)
			button.Size = UDim2.fromOffset(filterWidth, 24)
			button.Text = if compact then FILTERS[index].Short else FILTERS[index].Text
		end
		place(filterField, parts.Field, 2, Theme.Control)
		place(buttonGroup, parts.Buttons, 2, 24)
		local height = rows * Toolbar.ROW_PITCH - (Toolbar.ROW_PITCH - Toolbar.ROW_HEIGHT)
		bar.Size = UDim2.new(1, -16, 0, height)
		top:set(height + 10)
	end
	scope:Connect(bar:GetPropertyChangedSignal("AbsoluteSize"), layout)

	local function corner(text, offset, width, onActivated, name)
		return IconButton(scope, {
			OnActivated = onActivated,
			Props = {
				Name = name or (string.gsub(text, "%W", "") .. "Button"),
				Position = UDim2.new(1, offset, 0, 0),
				Size = UDim2.fromOffset(width, 24),
				Text = text,
				Parent = buttonGroup,
			},
		})
	end
	corner("A-", -104, 26, function()
		textSize:set(math.max(10, textSize:get() - 1))
	end, "SmallerTextButton")
	corner("A+", -78, 26, function()
		textSize:set(math.min(28, textSize:get() + 1))
	end, "LargerTextButton")
	corner("Clear", -50, 50, function()
		deselect()
		logs:Clear(view:get())
	end)
	layout()

	local listArea = New(scope, "Frame", {
		Name = "LogList",
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		Parent = content,
	})
	scope:Add(State.computed(scope, { lines, footer, top }, function(entries, height, listTop)
		return { listTop, height + (if #entries > 0 then DETAIL + DETAIL_BAR else 0) }
	end):observe(function(edges)
		listArea.Position = UDim2.fromOffset(8, edges[1])
		listArea.Size = UDim2.new(1, -16, 1, -edges[1] - edges[2])
	end))
	-- Row height depends on text size, so the list has to be rebuilt
	local listScope = scope:Child()
	scope:Add(textSize:observe(function(size)
		listScope:Clear()
		local width = timeWidth(size)
		VirtualList(listScope, {
			Items = shown,
			RowHeight = size + 4,
			Follow = true,
			CreateRow = function(rowScope, item, container)
				Row(rowScope, item, container, {
					TextSize = size,
					TimeWidth = width,
					Selected = selected,
					OnLink = context.OnLink,
					OnSelected = function(entry)
						local mode = if Input.isShiftDown() then "Range" elseif Input.isCtrlDown() then "Toggle" else nil
						local result
						result, anchor = LineSelection.click(selected:get(), shown:get(), anchor, entry, mode)
						selected:set(result)
					end,
				})
			end,
			Props = { Name = "Lines", Size = UDim2.fromScale(1, 1), Parent = listArea },
		})
	end))
	Label(scope, {
		Name = "EmptyMessage",
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "Nothing to show",
		TextColor3 = Theme.color("TextDisabled"),
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { shown }, function(entries)
			return #entries == 0
		end),
		Parent = listArea,
	})

	-- Selects every line in view
	local function selectAll()
		local entries = shown:get()
		anchor = entries[1]
		selected:set(LineSelection.all(entries))
	end
	-- Ctrl+A also selects them, while the pointer is over the list
	scope:Connect(UserInputService.InputBegan, function(input, processed)
		if
			not processed
			and input.KeyCode == Enum.KeyCode.A
			and Input.isCtrlDown()
			and not UserInputService:GetFocusedTextBox()
			and Input.isTopmost(listArea, Input.pointer())
		then
			selectAll()
		end
	end)

	-- The selected lines, so they can be copied
	local hasLines = State.computed(scope, { lines }, function(entries)
		return #entries > 0
	end)
	local detailBar = New(scope, "Frame", {
		Name = "SelectionBar",
		Position = State.computed(scope, { footer }, function(height)
			return UDim2.new(0, 8, 1, -height - DETAIL - DETAIL_BAR)
		end),
		Size = UDim2.new(1, -16, 0, DETAIL_BAR),
		Visible = hasLines,
		Parent = content,
	})
	Label(scope, {
		Name = "SelectionCount",
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(1, -150, 1, 0),
		Text = State.computed(scope, { lines }, function(entries)
			return if #entries == 1 then "1 line selected" else `{#entries} lines selected`
		end),
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		Parent = detailBar,
	})
	IconButton(scope, {
		OnActivated = selectAll,
		Props = {
			Name = "SelectAllButton",
			Position = UDim2.new(1, -140, 0, 2),
			Size = UDim2.fromOffset(70, 24),
			Text = "Select All",
			Parent = detailBar,
		},
	})
	IconButton(scope, {
		OnActivated = deselect,
		Props = {
			Name = "DeselectButton",
			Position = UDim2.new(1, -66, 0, 2),
			Size = UDim2.fromOffset(66, 24),
			Text = "Deselect",
			Parent = detailBar,
		},
	})
	local detail = New(scope, "ScrollingFrame", {
		Name = "SelectedLines",
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Position = State.computed(scope, { footer }, function(height)
			return UDim2.new(0, 8, 1, -height - DETAIL)
		end),
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 6,
		Size = UDim2.new(1, -16, 0, DETAIL),
		Visible = hasLines,
		Parent = content,
	})
	New(scope, "TextBox", {
		Name = "SelectedText",
		AutomaticSize = Enum.AutomaticSize.Y,
		Font = Enum.Font.Code,
		MultiLine = true,
		Position = UDim2.fromOffset(4, 6),
		Size = UDim2.new(1, -16, 0, 0),
		Text = State.computed(scope, { lines }, function(entries)
			return LineSelection.text(entries, TEXT_LIMIT)
		end),
		TextColor3 = Theme.color("Text"),
		TextEditable = false,
		TextSize = Theme.Text.Body,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})

	return {
		Content = content,
		View = view,
		Footer = footer,
		--- Adds a button to the toolbar, left of the others.
		AddButton = function(text: string, width: number, onActivated: () -> ()): TextButton
			buttonsWidth += width + 4
			local button = corner(text, -buttonsWidth, width, onActivated)
			layout()
			return button
		end,
	}
end
