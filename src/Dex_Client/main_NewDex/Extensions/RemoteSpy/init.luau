--[[
	Remote Spy: a window listing remote calls between clients and the server.

	Dex calls this after it makes its windows. Recording runs while the window is open and
	Record is on. Selecting a call shows its arguments as Luau, and code that makes it again.
]]

local Dex = script:FindFirstAncestor("main_NewDex")

local IconButton = require(Dex.Components.IconButton)
local Label = require(Dex.Components.Label)
local Menu = require(Dex.Components.Menu)
local New = require(Dex.Core.New)
local SegmentedControl = require(Dex.Components.SegmentedControl)
local State = require(Dex.Core.State)
local Store = require(script.Store)
local TextField = require(Dex.Components.TextField)
local Theme = require(Dex.Theme)
local VirtualList = require(Dex.Components.VirtualList)

local TOP = 38
local ROW_HEIGHT = 22
local DETAIL = 150
local STATUS = 22
local DIRECTIONS = { "All", "To server", "To client" }
local DIRECTION_KEYS = { ["To server"] = "ToServer", ["To client"] = "ToClient" }

local function summary(call): string
	local text = table.concat(call.Arguments or {}, ", ")
	text = string.gsub(text, "%s+", " ")
	return if #text > 160 then string.sub(text, 1, 157) .. "..." else text
end

local function detailText(call): string
	if not call then
		return ""
	end
	local lines = {
		`-- {call.ClassName} {call.Remote}`,
		`-- {if call.Direction == "ToServer" then "Sent to the server" else "Sent to this client"}{if call.Player
			then ` by {call.Player} ({call.UserId})`
			else ""} at {os.date("%H:%M:%S", call.Time)}`,
	}
	if call.Types and #call.Types > 0 then
		local described = {}
		for index, kind in call.Types do
			described[index] = `[{index}] {kind}`
		end
		table.insert(lines, `-- Arguments: {table.concat(described, ", ")}`)
	end
	if call.Returned then
		table.insert(lines, `-- Returned: {table.concat(call.Returned, ", ")}`)
	end
	table.insert(lines, "")
	table.insert(lines, call.Code)
	return string.sub(table.concat(lines, "\n"), 1, 16000)
end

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
		},
	})
	local function label(x: number, width: UDim, props)
		props.Font = Enum.Font.Code
		props.Position = UDim2.fromOffset(x, 0)
		props.Size = UDim2.new(width, UDim.new(1, 0))
		props.TextSize = Theme.Text.Small
		props.TextTruncate = Enum.TextTruncate.AtEnd
		props.Parent = button
		return Label(scope, props)
	end
	local time = label(8, UDim.new(0, 62), { TextColor3 = Theme.color("TextDisabled") })
	local arrow = label(70, UDim.new(0, 20), {})
	local name = label(92, UDim.new(0, 150), { TextColor3 = Theme.color("Text") })
	local player = label(246, UDim.new(0, 110), { TextColor3 = Theme.color("TextMuted") })
	local args = label(360, UDim.new(1, -368), { TextColor3 = Theme.color("TextMuted") })

	local function paint()
		local call = item:get()
		if call then
			button.BackgroundTransparency = if context.Selected:get() == call then 0 else 1
			arrow.TextColor3 = Theme.color(if call.Direction == "ToServer" then "Info" else "Warning"):get()
		end
	end
	scope:Add(item:onChange(function(call)
		if call then
			time.Text = os.date("%H:%M:%S", call.Time)
			arrow.Text = if call.Direction == "ToServer" then "↑" else "↓"
			name.Text = call.Name
			player.Text = call.Player or ""
			args.Text = summary(call)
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

	local direction, query = State.value("All"), State.value("")
	local mineOnly, record = State.value(false), State.value(true)
	local selected, shown = State.value(nil), State.value({})

	local function update()
		local needle, wanted = string.lower(query:get()), DIRECTION_KEYS[direction:get()]
		local result = {}
		for _, call in store.Calls:get() do
			if wanted and call.Direction ~= wanted then
				continue
			elseif mineOnly:get() and call.Direction == "ToServer" and call.UserId ~= localPlayer.UserId then
				continue
			elseif needle ~= "" and not string.find(string.lower(call.Remote), needle, 1, true) then
				continue
			end
			table.insert(result, call)
		end
		shown:set(result)
	end
	for _, state in { store.Calls, direction, query, mineOnly } do
		scope:Add(state:onChange(update))
	end

	local window
	local function openMenu(call)
		local position = game:GetService("UserInputService"):GetMouseLocation()
			- game:GetService("GuiService"):GetGuiInset()
		Menu.open(scope, dex.Overlay, {
			Position = position,
			Width = 220,
			Items = {
				{
					Text = "Show only this remote",
					OnActivated = function()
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
				Size = UDim2.new(1, -16, 0, TOP - 10),
				Parent = content,
			})
			IconButton(scope, {
				Active = record,
				OnActivated = function()
					record:set(not record:get())
				end,
				Props = { Position = UDim2.fromOffset(0, 2), Size = UDim2.fromOffset(58, 24), Text = "Record", Parent = bar },
			})
			SegmentedControl(scope, {
				Choices = DIRECTIONS,
				Value = direction,
				OnSelected = function(choice)
					direction:set(choice)
				end,
				Props = { Position = UDim2.fromOffset(64, 0), Size = UDim2.new(0, 230, 1, 0), Parent = bar },
			})
			IconButton(scope, {
				Active = mineOnly,
				OnActivated = function()
					mineOnly:set(not mineOnly:get())
				end,
				Props = { Position = UDim2.fromOffset(300, 2), Size = UDim2.fromOffset(48, 24), Text = "Mine", Parent = bar },
			})
			TextField(scope, {
				Clearable = true,
				Placeholder = "Filter by remote",
				Text = query,
				Props = {
					Position = UDim2.fromOffset(354, 2),
					Size = UDim2.new(1, -354 - 56, 0, Theme.Control),
					Parent = bar,
				},
			})
			IconButton(scope, {
				OnActivated = function()
					selected:set(nil)
					store:Clear()
				end,
				Props = { Position = UDim2.new(1, -50, 0, 2), Size = UDim2.fromOffset(50, 24), Text = "Clear", Parent = bar },
			})

			local listArea = New(scope, "Frame", {
				BackgroundColor3 = Theme.color("Field"),
				BackgroundTransparency = 0,
				Position = UDim2.fromOffset(8, TOP),
				Parent = content,
			})
			scope:Add(selected:observe(function(call)
				listArea.Size = UDim2.new(1, -16, 1, -TOP - STATUS - (if call then DETAIL else 0))
			end))
			VirtualList(scope, {
				Items = shown,
				RowHeight = ROW_HEIGHT,
				Follow = true,
				CreateRow = function(rowScope, item, container)
					createRow(rowScope, item, container, { Selected = selected, OpenMenu = openMenu })
				end,
				Props = { Size = UDim2.fromScale(1, 1), Parent = listArea },
			})
			Label(scope, {
				Position = UDim2.fromOffset(0, 20),
				Size = UDim2.new(1, 0, 0, 20),
				Text = State.computed(scope, { record }, function(isRecording)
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
				Position = UDim2.new(0, 8, 1, -STATUS - DETAIL),
				ScrollBarImageColor3 = Theme.color("Border"),
				ScrollBarThickness = 6,
				Size = UDim2.new(1, -16, 0, DETAIL),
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
				Text = State.computed(scope, { selected }, detailText),
				TextColor3 = Theme.color("Text"),
				TextEditable = false,
				TextSize = Theme.Text.Small,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = detail,
			})

			Label(scope, {
				Position = UDim2.new(0, 10, 1, -STATUS),
				Size = UDim2.new(1, -20, 0, STATUS),
				Text = State.computed(scope, { shown, store.Calls, store.Dropped, store.Ignored }, function(
					visible,
					all,
					dropped,
					ignored
				)
					local ignoredCount = 0
					for _ in ignored do
						ignoredCount += 1
					end
					local parts = { `{#visible} of {#all} calls` }
					if dropped > 0 then
						table.insert(parts, `{dropped} not sent by the server (rate limit)`)
					end
					if ignoredCount > 0 then
						table.insert(parts, `{ignoredCount} remotes ignored`)
					end
					return table.concat(parts, " · ")
				end),
				TextColor3 = Theme.color("TextDisabled"),
				TextSize = Theme.Text.Small,
				Parent = content,
			})
		end,
	})

	-- Only record while someone can see it
	local function sync()
		local wanted = window.Open:get() and record:get()
		task.spawn(store.SetRecording, store, wanted)
	end
	scope:Add(window.Open:onChange(sync))
	scope:Add(record:onChange(sync))
end
