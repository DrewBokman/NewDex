local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Icon = require(script.Parent.Parent.Parent.Components.Icon)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local Sounds = require(script.Parent.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)

local INDENT = 16
local INSERT_SIZE = 20 -- The + that shows on the hovered row
local DOUBLE_CLICK = 0.3
local SQUARED = 8 -- How far the selection reaches past an edge it shares with a selected row, more than any corner
local NAME_SLACK = 12 -- Pixels past the end of a name that still drag the row; further right drags a box
local RIPPLE_WINDOW = 0.6 -- Seconds a press on the row can take to select it and still ripple from there

--[[
	One row of the Explorer. context:
	Tree, Selection
	Renaming: State of the instance being renamed
	Draft: { Instance, Text, Focused, Editor }, what was typed for it, so it carries over when another row shows it.
	Editor is the TextBox of the row editing it, if any.
	DropTarget: State of { Instance, Valid } while something is dragged over a row
	OnPressed(instance, input, onName): onName is false when the row was pressed on its blank space, right of
	the name, where a drag selects with a box instead of moving the row. OnSelected(instance), OnMenu(instance, position, isTouch), OnRenamed(instance, text)
	OnInsert(instance, position): optional, the + on the hovered row, to add an object inside it
	NeighborSelected(instance, offset): optional, whether the row offset rows away (-1 above, 1 below) is selected
	Rows: optional State that changes when the rows around this one may have
	A row with Fold is the one the services Studio doesn't show are folded under: its caret, or a click on
	it, shows or folds them with Tree:SetHiddenShown.
]]
return function(scope, item, container, context)
	local tree, selection, draft = context.Tree, context.Selection, context.Draft
	local hovered = State.value(false)
	local lastClick, lastInstance = 0, nil
	local listening = scope:Child()
	local shownKey = nil
	local editing = nil
	local releasing = false -- The row is taking the editor's focus away, it's not the user leaving it

	local row = New(scope, "TextButton", {
		Name = "Row",
		ClipsDescendants = true, -- The ripple stays inside the row
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(1, -8, 1, 0),
		Parent = container,
	})
	Corner(scope, row, "Small")
	-- The selection. Where the row above or below is selected too, it reaches past that edge and the row
	-- clips it, so that side's corners are square and the selected rows read as one block.
	local fill = New(scope, "Frame", {
		Name = "SelectionFill",
		BackgroundColor3 = Theme.color("Selected"),
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 0,
		Parent = row,
	})
	Corner(scope, fill, "Small")
	-- The selection grows out in a circle from where the row was pressed, then the row's own background
	-- takes over
	local ripple = New(scope, "Frame", {
		Name = "Ripple",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.color("Selected"),
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 0,
		Parent = row,
	})
	Corner(scope, ripple, "Full")
	local pressedAt = nil -- { X, Y, Time, Instance } of the last press on the row, X and Y within it
	local rippling = nil -- The instance whose selection is growing
	local wasSelected = false
	local shownFor = nil -- The instance wasSelected is about
	local dropStroke = New(scope, "UIStroke", { Enabled = false, Thickness = 1, Parent = row })
	local arrow = New(scope, "TextButton", {
		Name = "Arrow",
		Font = Theme.FontBold,
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(20, 20),
		Text = "›",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		Parent = row,
	})
	local icon = Icon.new(scope, { AnchorPoint = Vector2.new(0, 0.5), Parent = row })
	local name = Label(scope, { Name = "NameLabel", Parent = row })
	-- Adds an object inside the row's instance. Shows while the pointer is over the row.
	local insert = New(scope, "TextButton", {
		Name = "InsertButton",
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundColor3 = Theme.color("Hover"),
		BackgroundTransparency = 1,
		Font = Theme.FontBold,
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(INSERT_SIZE, INSERT_SIZE),
		Text = "+",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		Visible = false,
		ZIndex = 2,
		Parent = row,
	})
	Corner(scope, insert, "Small")
	local editor = New(scope, "TextBox", {
		Name = "RenameBox",
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		ClipsDescendants = true,
		Font = Theme.Font,
		TextColor3 = Theme.color("Text"),
		TextSize = Theme.Text.Body,
		Visible = false,
		Parent = row,
	})

	-- Background for the selection and hover, and an outline while something is dragged over the row
	local function paint()
		local data = item:get()
		local selected = data ~= nil and data.Instance ~= nil and selection:Has(data.Instance)
		local instance = data and data.Instance
		-- Newly selected by a press on this row: grow from the press
		local pressed = pressedAt
		if
			selected
			and not (wasSelected and shownFor == instance)
			and pressed
			and pressed.Instance == instance
			and os.clock() - pressed.Time < RIPPLE_WINDOW
			and Motion.isActive()
		then
			pressedAt = nil
			rippling = instance
			local size = row.AbsoluteSize
			local x, y = math.clamp(pressed.X, 0, size.X), math.clamp(pressed.Y, 0, size.Y)
			-- Big enough to reach the row's farthest corner
			local reach = Vector2.new(math.max(x, size.X - x), math.max(y, size.Y - y)).Magnitude
			local diameter = math.ceil(2 * reach)
			ripple.BackgroundTransparency = Theme.transparency("Selected")
			ripple.Visible = true
			Motion.set(ripple, {
				Position = UDim2.fromOffset(x, y),
				Size = UDim2.fromOffset(0, 0),
			})
			Motion.to(ripple, Motion.Slow, {
				Size = UDim2.fromOffset(diameter, diameter),
			}, function()
				if rippling == instance then
					rippling = nil
					ripple.Visible = false
					paint()
				end
			end)
		elseif rippling ~= nil and (not selected or rippling ~= instance) then
			-- Deselected, or the row shows something else now
			rippling = nil
			Motion.stop(ripple)
			ripple.Visible = false
		end
		wasSelected, shownFor = selected, instance
		selected = selected and rippling == nil
		fill.Visible = selected
		if selected then
			local neighbor = context.NeighborSelected
			local above = neighbor ~= nil and neighbor(instance, -1)
			local below = neighbor ~= nil and neighbor(instance, 1)
			local top = if above then SQUARED else 0
			fill.Position = UDim2.fromOffset(0, -top)
			fill.Size = UDim2.new(1, 0, 1, top + (if below then SQUARED else 0))
			fill.BackgroundTransparency = Theme.transparency("Selected")
		end
		row.BackgroundTransparency = if not selected and hovered:get() then Theme.transparency("Hover") else 1
		local showInsert = context.OnInsert ~= nil
			and hovered:get()
			and data ~= nil
			and not data.Fold
			and data.Instance ~= nil
			and editing == nil
		insert.Visible = showInsert
		-- Long names stop short of it
		local left = if data then (data.Depth - 1) * INDENT else 0
		name.Size = UDim2.new(1, -left - 46 - (if showInsert then INSERT_SIZE + 4 else 0), 1, 0)
		row.BackgroundColor3 = Theme.color("Hover"):get()
		local target = context.DropTarget:get()
		local isTarget = data ~= nil and target ~= nil and target.Instance == data.Instance
		dropStroke.Enabled = isTarget
		if isTarget then
			dropStroke.Color = Theme.color(if target.Valid then "Accent" else "Danger"):get()
		end
	end

	local function update()
		local data = item:get()
		if not data then
			return
		end
		local instance = data.Instance
		local key = if data.Fold then "Fold" else instance
		arrow.Visible = data.Fold == true or tree:HasChildren(instance)
		local rotation = if data.Expanded then 90 else 0
		if shownKey == key and arrow.Rotation ~= rotation then
			Motion.to(arrow, Motion.Normal, { Rotation = rotation })
		elseif shownKey ~= key then
			Motion.set(arrow, { Rotation = rotation }) -- The row was reused
		end
		shownKey = key
		icon.Visible = not data.Fold
		if data.Fold then
			name.Text = `Hidden services ({data.Count})`
			return
		end
		name.Text = instance.Name

		Icon.setClass(icon, instance.ClassName, tree:IsDisabled(instance))
	end

	scope:Add(item:onChange(function(data)
		listening:Clear()
		if not data or (if data.Fold then "Fold" else data.Instance) ~= shownKey then
			hovered:set(false) -- The pointer may not be over the row where it's shown now
		end
		if not data then
			return
		end
		local left = (data.Depth - 1) * INDENT
		arrow.Position = UDim2.new(0, left, 0.5, 0)
		icon.Position = UDim2.new(0, left + 20, 0.5, 0)
		name.Position = UDim2.fromOffset(left + 42, 0)
		editor.Position = UDim2.fromOffset(left + 40, 2)
		editor.Size = UDim2.new(1, -left - 44, 1, -4)

		if data.Instance then
			tree:Watch(listening, data.Instance, update)
		end
		update()
		paint()
	end))
	scope:Add(selection.Items:onChange(paint))
	scope:Add(hovered:onChange(paint))
	scope:Add(context.DropTarget:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))
	if context.Rows then
		scope:Add(context.Rows:onChange(paint))
	end

	-- Hides the editor and keeps what was typed in the draft. The rename itself goes on.
	local function stopEditing()
		if editing and draft.Instance == editing then
			draft.Text = editor.Text
			if draft.Editor and draft.Editor ~= editor then
				draft.Editor.Text = draft.Text -- The row that took over first may have missed the last key
			end
		end
		if draft.Editor == editor then
			draft.Editor = nil
		end
		editing = nil
		editor.Visible = false
		name.Visible = true
		paint() -- The + comes back
		if editor:IsFocused() then
			releasing = true
			editor:ReleaseFocus()
		end
	end
	-- Starts editing if this row shows the instance being renamed. What was typed in another row carries over.
	local function updateEditing()
		local data = item:get()
		local instance = context.Renaming:get()
		if not data or data.Instance ~= instance then
			if editing then
				stopEditing()
			end
		elseif editing ~= instance then
			editing = instance
			draft.Editor = editor
			local resumed = draft.Instance == instance and draft.Focused
			editor.Text = if draft.Instance == instance then draft.Text else instance.Name
			editor.Visible = true
			name.Visible = false
			paint() -- No + while renaming
			task.defer(function() -- Otherwise the click takes focus back
				if editing == instance and editor.Visible then
					editor:CaptureFocus()
					editor.CursorPosition = #editor.Text + 1
					-- The whole name is selected at first, so typing replaces it
					editor.SelectionStart = if resumed then -1 else 1
					if draft.Instance == instance then
						draft.Focused = true
					end
				end
			end)
		end
	end
	scope:Add(context.Renaming:onChange(updateEditing))
	-- Rows are reused for other instances. The rename isn't cancelled: the row that shows it next takes over.
	-- If no row shows it once the list is drawn, it went out of view, and the rename ends.
	scope:Add(item:onChange(function(data)
		local released = editing
		if editing and (not data or data.Instance ~= editing) then
			stopEditing()
		end
		updateEditing()
		if released and editing ~= released then
			task.defer(function()
				if draft.Editor == nil and draft.Instance == released and context.Renaming:get() == released then
					context.Renaming:set(nil)
				end
			end)
		end
	end))
	scope:Connect(editor:GetPropertyChangedSignal("Text"), function()
		if editing and draft.Instance == editing then
			draft.Text = editor.Text
		end
	end)
	scope:Connect(editor.FocusLost, function(enterPressed)
		if releasing then
			releasing = false
			return
		end
		local instance = editing
		if not instance then
			return
		end
		local text = editor.Text
		stopEditing()
		context.Renaming:set(nil)
		if enterPressed and text ~= instance.Name then
			context.OnRenamed(instance, text)
		end
	end)

	scope:Connect(row.InputBegan, function(input)
		local data = item:get()
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			hovered:set(true)
		elseif not data or data.Fold then
			return -- Only opens and closes, on Activated
		elseif insert.Visible and Input.isWithin(insert, input.Position) then
			return -- The + has it
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			pressedAt = {
				X = input.Position.X - row.AbsolutePosition.X,
				Y = input.Position.Y - row.AbsolutePosition.Y,
				Time = os.clock(),
				Instance = data.Instance,
			}
			local nameEnds = name.AbsolutePosition.X + name.TextBounds.X + NAME_SLACK
			local onName = editing ~= nil or input.Position.X <= nameEnds
			context.OnPressed(data.Instance, input, onName)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			pressedAt = {
				X = input.Position.X - row.AbsolutePosition.X,
				Y = input.Position.Y - row.AbsolutePosition.Y,
				Time = os.clock(),
				Instance = data.Instance,
			}
		end
	end)
	scope:Connect(row.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			hovered:set(false)
		end
	end)
	scope:Connect(row.Activated, function()
		local data = item:get()
		if not data then
			return
		end
		Sounds.play("Select")
		if data.Fold then
			tree:SetHiddenShown(not data.Expanded)
			return
		end
		local now = os.clock()
		local isDouble = lastInstance == data.Instance and now - lastClick < DOUBLE_CLICK
		lastClick, lastInstance = now, data.Instance
		if isDouble and tree:HasChildren(data.Instance) then
			tree:SetExpanded(data.Instance, not data.Expanded)
		end
		context.OnSelected(data.Instance)
	end)
	scope:Connect(row.MouseButton2Click, function()
		local data = item:get()
		if data and not data.Fold then
			context.OnMenu(data.Instance, Input.pointer(), false)
		end
	end)
	scope:Connect(row.TouchLongPress, function(positions, state)
		local data = item:get()
		if data and not data.Fold and state == Enum.UserInputState.Begin then
			context.OnMenu(data.Instance, positions[1], true)
		end
	end)
	scope:Connect(insert.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			insert.BackgroundTransparency = Theme.transparency("Hover")
			insert.TextColor3 = Theme.color("Text"):get()
		end
	end)
	scope:Connect(insert.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			insert.BackgroundTransparency = 1
			insert.TextColor3 = Theme.color("TextMuted"):get()
		end
	end)
	scope:Connect(insert.Activated, function()
		local data = item:get()
		if data and data.Instance and not data.Fold and context.OnInsert then
			Sounds.play("Click")
			local position = insert.AbsolutePosition + Vector2.new(0, insert.AbsoluteSize.Y + 2)
			context.OnInsert(data.Instance, position)
		end
	end)
	scope:Connect(arrow.Activated, function()
		local data = item:get()
		if data then
			Sounds.play("Select")
		end
		if data and data.Fold then
			tree:SetHiddenShown(not data.Expanded)
		elseif data then
			tree:SetExpanded(data.Instance, not data.Expanded)
		end
	end)
end
