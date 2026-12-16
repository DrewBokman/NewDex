local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Icon = require(script.Parent.Parent.Parent.Components.Icon)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)

local INDENT = 16
local DOUBLE_CLICK = 0.3

--[[
	One row of the Explorer. context:
	Tree, Selection
	Renaming: State of the instance being renamed
	Draft: { Instance, Text, Focused, Editor }, what was typed for it, so it carries over when another row shows it.
	Editor is the TextBox of the row editing it, if any.
	DropTarget: State of { Instance, Valid } while something is dragged over a row
	OnPressed(instance, input), OnSelected(instance), OnMenu(instance, position, isTouch), OnRenamed(instance, text)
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
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(1, -8, 1, 0),
		Parent = container,
	})
	Corner(scope, row, "Small")
	local dropStroke = New(scope, "UIStroke", { Enabled = false, Thickness = 1, Parent = row })
	local arrow = New(scope, "TextButton", {
		Font = Theme.FontBold,
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(20, 20),
		Text = "›",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		Parent = row,
	})
	local icon = Icon.new(scope, { AnchorPoint = Vector2.new(0, 0.5), Parent = row })
	local name = Label(scope, { Parent = row })
	local editor = New(scope, "TextBox", {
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
		local selected = data ~= nil and selection:Has(data.Instance)
		row.BackgroundTransparency = if selected
			then Theme.transparency("Selected")
			elseif hovered:get() then Theme.transparency("Hover")
			else 1
		row.BackgroundColor3 = Theme.color(if selected then "Selected" else "Hover"):get()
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
		local hasChildren = tree:HasChildren(instance)
		arrow.Visible = hasChildren
		local rotation = if data.Expanded then 90 else 0
		if shownKey == data.Instance and arrow.Rotation ~= rotation then
			Motion.to(arrow, Motion.Normal, { Rotation = rotation })
		elseif shownKey ~= data.Instance then
			Motion.set(arrow, { Rotation = rotation }) -- The row was reused
		end
		shownKey = data.Instance
		name.Text = instance.Name

		Icon.setClass(icon, instance.ClassName, tree:IsDisabled(instance))
	end

	scope:Add(item:onChange(function(data)
		listening:Clear()
		if not data or data.Instance ~= shownKey then
			hovered:set(false) -- The pointer may not be over the row where it's shown now
		end
		if not data then
			return
		end
		local left = (data.Depth - 1) * INDENT
		arrow.Position = UDim2.new(0, left, 0.5, 0)
		icon.Position = UDim2.new(0, left + 20, 0.5, 0)
		name.Position = UDim2.fromOffset(left + 42, 0)
		name.Size = UDim2.new(1, -left - 46, 1, 0)
		editor.Position = UDim2.fromOffset(left + 40, 2)
		editor.Size = UDim2.new(1, -left - 44, 1, -4)

		tree:Watch(listening, data.Instance, update)
		update()
		paint()
	end))
	scope:Add(selection.Items:onChange(paint))
	scope:Add(hovered:onChange(paint))
	scope:Add(context.DropTarget:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))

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
		elseif data and input.UserInputType == Enum.UserInputType.MouseButton1 then
			context.OnPressed(data.Instance, input)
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
		if data then
			context.OnMenu(data.Instance, Input.pointer(), false)
		end
	end)
	scope:Connect(row.TouchLongPress, function(positions, state)
		local data = item:get()
		if data and state == Enum.UserInputState.Begin then
			context.OnMenu(data.Instance, positions[1], true)
		end
	end)
	scope:Connect(arrow.Activated, function()
		local data = item:get()
		if data then
			tree:SetExpanded(data.Instance, not data.Expanded)
		end
	end)
end
