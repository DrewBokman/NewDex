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

--- Renaming is a State of the instance being renamed
return function(scope, item, container, context)
	local tree, selection = context.Tree, context.Selection
	local hovered = State.value(false)
	local lastClick, lastInstance = 0, nil
	local listening = scope:Child()
	local shownKey = nil
	local editing = nil

	local row = New(scope, "TextButton", {
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(1, -8, 1, 0),
		Parent = container,
	})
	Corner(scope, row, "Small")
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

	local function paint()
		local data = item:get()
		local selected = data ~= nil and selection:Has(data.Instance)
		row.BackgroundTransparency = if selected or hovered:get() then 0 else 1
		row.BackgroundColor3 = Theme.color(if selected then "Selected" else "Hover"):get()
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
	scope:Add(Theme.Mode:onChange(paint))

	local function stopEditing()
		editing = nil
		editor.Visible = false
		name.Visible = true
	end
	local function updateEditing()
		local data = item:get()
		local instance = context.Renaming:get()
		if not data or data.Instance ~= instance then
			stopEditing()
		elseif editing ~= instance then
			editing = instance
			editor.Text = instance.Name
			editor.Visible = true
			name.Visible = false
			task.defer(function() -- Otherwise the click takes focus back
				if editing == instance and editor.Visible then
					editor:CaptureFocus()
					editor.SelectionStart = 1
					editor.CursorPosition = #editor.Text + 1
				end
			end)
		end
	end
	scope:Add(context.Renaming:onChange(updateEditing))
	scope:Add(item:onChange(function()
		if editing then
			local previous = editing
			stopEditing()
			editor:ReleaseFocus()
			-- Cancel renaming if it scrolls out of view
			if context.Renaming:get() == previous then
				context.Renaming:set(nil)
			end
		end
		updateEditing()
	end))
	scope:Connect(editor.FocusLost, function(enterPressed)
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

	scope:Connect(row.MouseEnter, function()
		hovered:set(true)
	end)
	scope:Connect(row.MouseLeave, function()
		hovered:set(false)
	end)
	scope:Connect(row.InputBegan, function(input)
		local data = item:get()
		if data and input.UserInputType == Enum.UserInputType.MouseButton1 then
			context.OnPressed(data.Instance, input)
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
			context.OnMenu(data.Instance, Input.pointer())
		end
	end)
	scope:Connect(row.TouchLongPress, function(positions, state)
		local data = item:get()
		if data and state == Enum.UserInputState.Begin then
			context.OnMenu(data.Instance, positions[1])
		end
	end)
	scope:Connect(arrow.Activated, function()
		local data = item:get()
		if data then
			tree:SetExpanded(data.Instance, not data.Expanded)
		end
	end)
end
