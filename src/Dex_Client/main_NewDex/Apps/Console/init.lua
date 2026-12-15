local IconButton = require(script.Parent.Parent.Components.IconButton)
local Label = require(script.Parent.Parent.Components.Label)
local New = require(script.Parent.Parent.Core.New)
local Row = require(script.Row)
local SegmentedControl = require(script.Parent.Parent.Components.SegmentedControl)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.Parent.Components.VirtualList)

local TOP = 38
local FOOTER = 8
local DETAIL = 96
local FILTERS = {
	{ Text = "Output", Types = { Enum.MessageType.MessageOutput } },
	{ Text = "Info", Types = { Enum.MessageType.MessageInfo } },
	{ Text = "Warn", Types = { Enum.MessageType.MessageWarning } },
	{ Text = "Error", Types = { Enum.MessageType.MessageError } },
}

--- Returns what extensions can use
return function(scope, content: Frame, context)
	local logs = context.Logs
	local views = context.Views or { "Client", "Server" }
	local view, query, footer = State.value(views[1]), State.value(""), State.value(FOOTER)
	local textSize = State.value(14)
	local selected = State.value(nil)
	local shown = State.value({})
	local filters = {}
	for _, filter in FILTERS do
		filters[filter.Types[1]] = State.value(true)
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
		selected:set(nil)
		update()
	end))
	for _, filter in filters do
		scope:Add(filter:onChange(update))
	end
	update()

	local bar = New(scope, "Frame", {
		Position = UDim2.fromOffset(8, 4),
		Size = UDim2.new(1, -16, 0, TOP - 10),
		Parent = content,
	})
	local x = 0
	if #views > 1 then
		SegmentedControl(scope, {
			Choices = views,
			Value = view,
			OnSelected = function(name)
				view:set(name)
			end,
			Props = { Size = UDim2.new(0, 130, 1, 0), Parent = bar },
		})
		x = 136
	end
	for _, filter in FILTERS do
		local state = filters[filter.Types[1]]
		IconButton(scope, {
			Active = state,
			OnActivated = function()
				state:set(not state:get())
			end,
			Props = {
				Position = UDim2.fromOffset(x, 2),
				Size = UDim2.fromOffset(48, 24),
				Text = filter.Text,
				Parent = bar,
			},
		})
		x += 48
	end
	local filterField = TextField(scope, {
		Clearable = true,
		Placeholder = "Filter",
		Text = query,
		Props = {
			Position = UDim2.fromOffset(x + 6, 2),
			Size = UDim2.new(1, -x - 12 - 104, 0, Theme.Control),
			Parent = bar,
		},
	})
	local function corner(text, offset, width, onActivated)
		return IconButton(scope, {
			OnActivated = onActivated,
			Props = {
				Position = UDim2.new(1, offset, 0, 2),
				Size = UDim2.fromOffset(width, 24),
				Text = text,
				Parent = bar,
			},
		})
	end
	corner("A-", -104, 26, function()
		textSize:set(math.max(10, textSize:get() - 1))
	end)
	corner("A+", -78, 26, function()
		textSize:set(math.min(28, textSize:get() + 1))
	end)
	corner("Clear", -50, 50, function()
		selected:set(nil)
		logs:Clear(view:get())
	end)
	local listArea = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(8, TOP),
		Parent = content,
	})
	scope:Add(State.computed(scope, { selected, footer }, function(entry, height)
		return height + (if entry then DETAIL else 0)
	end):observe(function(bottom)
		listArea.Size = UDim2.new(1, -16, 1, -TOP - bottom)
	end))
	-- Row height depends on text size, so the list has to be rebuilt
	local listScope = scope:Child()
	scope:Add(textSize:observe(function(size)
		listScope:Clear()
		VirtualList(listScope, {
			Items = shown,
			RowHeight = size + 4,
			Follow = true,
			CreateRow = function(rowScope, item, container)
				Row(rowScope, item, container, {
					TextSize = size,
					Selected = selected,
					OnSelected = function(entry)
						selected:set(if selected:get() == entry then nil else entry)
					end,
				})
			end,
			Props = { Size = UDim2.fromScale(1, 1), Parent = listArea },
		})
	end))
	Label(scope, {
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

	-- Full message of the selected line, so it can be copied
	local detail = New(scope, "ScrollingFrame", {
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Position = State.computed(scope, { footer }, function(height)
			return UDim2.new(0, 8, 1, -height - DETAIL)
		end),
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 6,
		Size = UDim2.new(1, -16, 0, DETAIL),
		Visible = State.computed(scope, { selected }, function(entry)
			return entry ~= nil
		end),
		Parent = content,
	})
	New(scope, "TextBox", {
		AutomaticSize = Enum.AutomaticSize.Y,
		Font = Enum.Font.Code,
		MultiLine = true,
		Position = UDim2.fromOffset(4, 6),
		Size = UDim2.new(1, -16, 0, 0),
		Text = State.computed(scope, { selected }, function(entry)
			return if entry then string.sub(entry.Message, 1, 16000) else ""
		end),
		TextColor3 = Theme.color("Text"),
		TextEditable = false,
		TextSize = Theme.Text.Body,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})

	local buttonsWidth = 104
	return {
		Content = content,
		View = view,
		Footer = footer,
		--- Adds a button to the toolbar, left of the others.
		AddButton = function(text: string, width: number, onActivated: () -> ()): TextButton
			buttonsWidth += width + 4
			filterField.Size = UDim2.new(1, -x - 12 - buttonsWidth, 0, Theme.Control)
			return corner(text, -buttonsWidth, width, onActivated)
		end,
	}
end
