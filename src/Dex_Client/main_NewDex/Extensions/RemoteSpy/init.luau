--[[
	Remote Spy: a window listing remote calls between clients and the server.

	Dex calls this after it makes its windows. Recording runs while the window is open and
	Record is on. Selecting a call shows its arguments as Luau, and code that makes it again.
]]

local UserInputService = game:GetService("UserInputService")

local Dex = script:FindFirstAncestor("main_NewDex")

local Calls = require(script.Calls)
local IconButton = require(Dex.Components.IconButton)
local Input = require(Dex.Core.Input)
local Label = require(Dex.Components.Label)
local Layout = require(script.Layout)
local Menu = require(Dex.Components.Menu)
local New = require(Dex.Core.New)
local SegmentedControl = require(Dex.Components.SegmentedControl)
local State = require(Dex.Core.State)
local Store = require(script.Store)
local TextField = require(Dex.Components.TextField)
local Theme = require(Dex.Theme)
local VirtualList = require(Dex.Components.VirtualList)

local ROW_HEIGHT = 22
local DETAIL = 150 -- Height of the detail pane, when the window has room for it
local STATUS = 22
local TOOL_ROW = 28
-- Values of the direction filter, with their labels, and the labels for narrow windows
local DIRECTIONS = { "All", "ToServer", "ToClient" }
local LABELS = { "All", "To server", "To client" }
local SHORT_LABELS = { "All", "↑", "↓" }

--[[
	One row of the call list. context:
	Selected: State of the selected call
	OpenMenu(call, position?): opens the call's menu
	Columns: State of the columns from Layout.columns
	LocalUserId: this player's UserId
]]
local function createRow(scope, item, container, context)
	local button = New(scope, "TextButton", {
		BackgroundColor3 = Theme.color("Selected"),
		Size = UDim2.fromScale(1, 1),
		Parent = container,
		On = {
			Activated = function()
				local call = item:get()
				context.Selected:set(if context.Selected:get() == call then nil else call)
			end,
			MouseButton2Click = function()
				local call = item:get()
				if call then
					context.OpenMenu(call)
				end
			end,
			-- Touch has no right click
			TouchLongPress = function(positions, state)
				local call = item:get()
				if call and state == Enum.UserInputState.Begin then
					context.OpenMenu(call, positions[1])
				end
			end,
		},
	})
	local function label(props)
		props.Font = Enum.Font.Code
		props.TextSize = Theme.Text.Small
		props.TextTruncate = Enum.TextTruncate.AtEnd
		props.Parent = button
		return Label(scope, props)
	end
	local cells = {
		Time = label({ TextColor3 = Theme.color("TextDisabled") }),
		Arrow = label({}),
		Name = label({ TextColor3 = Theme.color("Text") }),
		Player = label({ TextColor3 = Theme.color("TextMuted") }),
		Arguments = label({ TextColor3 = Theme.color("TextMuted") }),
	}

	-- Columns follow the list's width, so a narrow list still shows the arguments
	scope:Add(context.Columns:observe(function(columns)
		for column, cell in cells do
			local place = columns[column]
			cell.Visible = place ~= nil
			if place then
				cell.Position = UDim2.fromOffset(place.X, 0)
				cell.Size = if place.Width then UDim2.new(0, place.Width, 1, 0) else UDim2.new(1, -place.X - 8, 1, 0)
			end
		end
	end))

	local function paint()
		local call = item:get()
		if call then
			button.BackgroundTransparency = if context.Selected:get() == call then 0 else 1
			cells.Arrow.TextColor3 = Theme.color(if call.Direction == "ToServer" then "Info" else "Warning"):get()
		end
	end
	scope:Add(item:onChange(function(call)
		if call then
			cells.Time.Text = Calls.time(call.Time)
			cells.Arrow.Text = if call.Direction == "ToServer" then "↑" else "↓"
			cells.Name.Text = call.Name
			cells.Player.Text = Calls.playerText(call, context.LocalUserId)
			cells.Arguments.Text = Calls.summary(call)
			paint()
		end
	end))
	scope:Add(context.Selected:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))
end

return function(dex)
	local scope = dex.Scope
	local store = Store.new(scope)
	local localPlayer = game:GetService("Players").LocalPlayer
	-- Without the NewDex server only calls sent to this client are recorded
	local portable = dex.Portable == true

	local direction, query = State.value("All"), State.value("")
	-- The remote picked with "Show only this remote". It's matched exactly while the filter
	-- field still holds its path.
	local exact = State.value(nil)
	local mineOnly, record = store.OnlyMine, State.value(true)
	local selected, shown = State.value(nil), State.value({})
	local columns = State.value(Layout.columns(math.huge))
	-- While the pointer is on the list, new calls wait so rows don't move under it
	local pointing, waiting = State.value(false), State.value(0)

	scope:Add(query:onChange(function(text)
		if exact:get() ~= nil and text ~= exact:get() then
			exact:set(nil)
		end
	end))

	-- Filters the calls into shown. force is set for changes the user makes, which show at once
	-- even while new calls wait. An empty list has no rows to move, so it never waits.
	local function update(force: boolean)
		local filter = {
			Direction = if direction:get() == "All" then nil else direction:get(),
			OnlyMine = mineOnly:get(),
			UserId = localPlayer.UserId,
			Ignored = store.Ignored:get(),
			Exact = exact:get(),
			Query = string.lower(query:get()),
		}
		local result = {}
		for _, call in store.Calls:get() do
			if Calls.matches(call, filter) then
				table.insert(result, call)
			end
		end
		if pointing:get() and not force and #shown:get() > 0 then
			waiting:set(Calls.countNew(shown:get(), result))
			return
		end
		waiting:set(0)
		shown:set(result)
	end
	scope:Add(store.Calls:onChange(function()
		update(false)
	end))
	for _, state in { direction, query, exact, mineOnly, store.Ignored } do
		scope:Add(state:onChange(function()
			update(true)
		end))
	end
	scope:Add(pointing:onChange(function(isPointing)
		if not isPointing then
			update(true)
		end
	end))

	local window
	--- Opens the menu of a call at position, or at the pointer
	local function openMenu(call, position: Vector2?)
		Menu.open(scope, dex.Overlay, {
			Position = position or Input.pointer(),
			Width = 220,
			Items = {
				{
					Text = "Show only this remote",
					OnActivated = function()
						exact:set(call.Remote)
						query:set(call.Remote)
					end,
				},
				{
					Text = "Ignore this remote",
					OnActivated = function()
						if selected:get() and selected:get().Remote == call.Remote then
							selected:set(nil)
						end
						store:Ignore(call.Remote)
					end,
				},
				{
					Text = "Stop ignoring remotes",
					Disabled = next(store.Ignored:get()) == nil,
					OnActivated = function()
						store:ClearIgnored()
					end,
				},
			},
		})
	end

	window = dex.AddWindow({
		Title = "Remote Spy",
		Size = Vector2.new(760, 460),
		Build = function(_windowScope, content)
			local bar = New(scope, "Frame", {
				Position = UDim2.fromOffset(8, 4),
				Size = UDim2.new(1, -16, 0, TOOL_ROW),
				Parent = content,
			})
			local recordButton = IconButton(scope, {
				Active = record,
				OnActivated = function()
					record:set(not record:get())
				end,
				Props = { Size = UDim2.fromOffset(58, 24), Text = "Record", Parent = bar },
			})
			-- Rebuilt with other labels when the window gets narrow or wide
			local directionScope, directionControl, shortLabels = nil, nil, nil
			--- Replaces the direction control with one that has the short or the full labels
			local function buildDirection(short: boolean)
				if directionScope then
					directionScope:Destroy()
				end
				directionScope = scope:Child()
				shortLabels = short
				local labels = if short then SHORT_LABELS else LABELS
				directionControl = SegmentedControl(directionScope, {
					Choices = labels,
					Value = State.computed(directionScope, { direction }, function(value)
						return labels[table.find(DIRECTIONS, value) or 1]
					end),
					OnSelected = function(choice)
						direction:set(DIRECTIONS[table.find(labels, choice) or 1])
					end,
					Props = { Parent = bar },
				})
			end
			local mineButton = if portable
				then nil
				else IconButton(scope, {
					Active = mineOnly,
					OnActivated = function()
						mineOnly:set(not mineOnly:get())
					end,
					Props = { Size = UDim2.fromOffset(48, 24), Text = "Mine", Parent = bar },
				})
			local field = TextField(scope, {
				Clearable = true,
				Placeholder = "Filter by remote",
				Text = query,
				Props = { Parent = bar },
			})
			local clearButton = IconButton(scope, {
				OnActivated = function()
					selected:set(nil)
					store:Clear()
				end,
				Props = { Size = UDim2.fromOffset(50, 24), Text = "Clear", Parent = bar },
			})

			local listArea = New(scope, "Frame", {
				BackgroundColor3 = Theme.color("Field"),
				BackgroundTransparency = 0,
				Parent = content,
			})
			VirtualList(scope, {
				Items = shown,
				RowHeight = ROW_HEIGHT,
				Follow = true,
				CreateRow = function(rowScope, item, container)
					createRow(rowScope, item, container, {
						Selected = selected,
						OpenMenu = openMenu,
						Columns = columns,
						LocalUserId = localPlayer.UserId,
					})
				end,
				Props = { Size = UDim2.fromScale(1, 1), Parent = listArea },
			})
			Label(scope, {
				Position = UDim2.fromOffset(0, 20),
				Size = UDim2.new(1, 0, 0, 20),
				Text = State.computed(scope, { record, shown, store.Calls }, function(isRecording, visible, all)
					if #all > 0 and #visible == 0 then
						return "No calls match the filters"
					end
					return if isRecording then "No calls yet" else "Recording is off"
				end),
				TextColor3 = Theme.color("TextDisabled"),
				TextXAlignment = Enum.TextXAlignment.Center,
				Visible = State.computed(scope, { shown }, function(calls)
					return #calls == 0
				end),
				Parent = listArea,
			})

			-- The selected call as code, selectable so it can be copied
			local detail = New(scope, "ScrollingFrame", {
				AutomaticCanvasSize = Enum.AutomaticSize.XY,
				ScrollBarImageColor3 = Theme.color("Border"),
				ScrollBarThickness = 6,
				Visible = State.computed(scope, { selected }, function(call)
					return call ~= nil
				end),
				Parent = content,
			})
			New(scope, "TextBox", {
				AutomaticSize = Enum.AutomaticSize.XY,
				Font = Enum.Font.Code,
				MultiLine = true,
				Position = UDim2.fromOffset(4, 6),
				Size = UDim2.fromOffset(0, 0),
				Text = State.computed(scope, { selected }, function(call)
					return Calls.detail(call, localPlayer.UserId)
				end),
				TextColor3 = Theme.color("Text"),
				TextEditable = false,
				TextSize = Theme.Text.Small,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = detail,
			})

			Label(scope, {
				Position = UDim2.new(0, 10, 1, -STATUS),
				Size = UDim2.new(1, -20, 0, STATUS),
				Text = State.computed(
					scope,
					{ shown, store.Calls, store.Dropped, store.Ignored, waiting, store.Problem },
					function(visible, all, dropped, ignored, newCalls, problem)
						local ignoredCount = 0
						for _ in ignored do
							ignoredCount += 1
						end
						local parts = { `{#visible} of {#all} calls` }
						if problem then
							table.insert(parts, 1, `Not recording calls to the server: {problem}`)
						end
						if newCalls > 0 then
							table.insert(parts, `{newCalls} new, shown when the pointer leaves the list`)
						end
						if dropped > 0 then
							table.insert(parts, `{dropped} not sent by the server (rate limit)`)
						end
						if ignoredCount > 0 then
							table.insert(parts, `{ignoredCount} remotes ignored`)
						end
						if portable then
							table.insert(parts, "Portable: only calls sent to this client are recorded")
						end
						return table.concat(parts, " · ")
					end
				),
				TextColor3 = State.computed(scope, { store.Problem, Theme.Mode }, function(problem)
					return Theme.color(if problem then "Danger" else "TextDisabled"):get()
				end),
				TextSize = Theme.Text.Small,
				Parent = content,
			})

			-- Places the controls for the window's size: see Layout
			local function relayout()
				local size = content.AbsoluteSize
				local tools = Layout.toolbar(math.max(0, size.X - 16), portable)
				bar.Size = UDim2.new(1, -16, 0, tools.Height)
				recordButton.Position = UDim2.fromOffset(tools.Record.X, tools.Record.Y + 2)
				if not portable then
					if shortLabels ~= tools.ShortLabels then
						buildDirection(tools.ShortLabels)
					end
					directionControl.Position = UDim2.fromOffset(tools.Direction.X, tools.Direction.Y)
					directionControl.Size = UDim2.fromOffset(tools.Direction.Width, TOOL_ROW)
					mineButton.Position = UDim2.fromOffset(tools.Mine.X, tools.Mine.Y + 2)
				end
				field.Position = UDim2.fromOffset(tools.Filter.X, tools.Filter.Y + 2)
				field.Size = UDim2.fromOffset(tools.Filter.Width, Theme.Control)
				clearButton.Position = UDim2.fromOffset(tools.Clear.X, tools.Clear.Y + 2)

				-- The detail pane leaves the list most of a short window
				local top = 4 + tools.Height + 6
				local detailHeight = math.min(DETAIL, math.floor(size.Y * 0.4))
				local shownDetail = if selected:get() then detailHeight else 0
				listArea.Position = UDim2.fromOffset(8, top)
				listArea.Size = UDim2.new(1, -16, 1, -top - STATUS - shownDetail)
				detail.Position = UDim2.new(0, 8, 1, -STATUS - detailHeight)
				detail.Size = UDim2.new(1, -16, 0, detailHeight)
				columns:set(Layout.columns(size.X - 16))
			end
			scope:Connect(content:GetPropertyChangedSignal("AbsoluteSize"), relayout)
			scope:Add(selected:onChange(relayout))
			relayout()

			--- Notes whether the pointer is on the list, and not on a window or menu in front of it
			local function track(position: Vector2 | Vector3)
				pointing:set(
					window ~= nil
						and window.Open:get()
						and Input.isWithin(listArea, position)
						and Input.isTopmost(listArea, position)
				)
			end
			scope:Connect(UserInputService.InputChanged, function(input)
				if input.UserInputType == Enum.UserInputType.MouseMovement then
					track(Input.pointer())
				end
			end)
			scope:Connect(UserInputService.InputBegan, function(input)
				if input.UserInputType == Enum.UserInputType.Touch then
					track(input.Position)
				end
			end)
			scope:Connect(UserInputService.InputEnded, function(input)
				if input.UserInputType == Enum.UserInputType.Touch then
					pointing:set(false)
				end
			end)
		end,
	})

	-- Only record while someone can see it
	local function sync()
		local wanted = window.Open:get() and record:get()
		task.spawn(store.SetRecording, store, wanted)
	end
	scope:Add(window.Open:onChange(function(open)
		if not open then
			pointing:set(false)
		end
		sync()
	end))
	scope:Add(record:onChange(sync))
end
