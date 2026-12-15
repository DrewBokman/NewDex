-- Rows get reused, so one row handles every kind

local RunService = game:GetService("RunService")

local Checkbox = require(script.Parent.Parent.Parent.Components.Checkbox)
local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Icon = require(script.Parent.Parent.Parent.Components.Icon)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local PropertyTypes = require(script.Parent.Parent.Parent.Stores.PropertyTypes)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)

local INDENT = 14
local SWATCH_TYPES = { Color3 = true, BrickColor = true, ColorSequence = true }
local EDITOR_TYPES = { NumberSequence = true, ColorSequence = true }

--- The On callbacks get the row and the button that was clicked
return function(scope, item, container, context)
	local properties = context.Properties
	local listening = scope:Child()
	local shownKey = nil
	local checked, checkDisabled = State.value(false), State.value(false)
	local shownText = ""

	New(scope, "Frame", {
		BackgroundColor3 = Theme.color("BorderSubtle"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 0, 1, -1),
		Size = UDim2.new(1, 0, 0, 1),
		Parent = container,
	})
	local header = New(scope, "TextButton", { Size = UDim2.new(1, 0, 1, -1), Parent = container })
	Interaction(scope, header, { Base = "SurfaceRaised" })
	local action = New(scope, "TextButton", {
		Font = Theme.Font,
		Size = UDim2.new(1, 0, 1, -1),
		TextColor3 = Theme.color("Accent"),
		TextSize = Theme.Text.Body,
		Parent = container,
	})
	Interaction(scope, action)
	local arrow = New(scope, "TextButton", {
		Font = Theme.FontBold,
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(20, 20),
		Text = "›",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		ZIndex = 2,
		Parent = container,
	})
	local name = Label(scope, { ZIndex = 2, Parent = container })
	local value = New(scope, "Frame", {
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, 0, 1, -1),
		Parent = container,
	})
	local checkbox = Checkbox(scope, {
		Value = checked,
		Disabled = checkDisabled,
		OnToggled = function(newValue)
			local row = item:get()
			if row.Type.Name == "PhysicalProperties" then
				properties:Write(row, if newValue then properties:DefaultPhysical(row) else nil)
			else
				properties:Write(row, newValue)
			end
		end,
		Props = { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 8, 0.5, 0), Parent = value },
	})
	local swatch = New(scope, "TextButton", {
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 8, 0.5, 0),
		Size = UDim2.fromOffset(16, 16),
		Parent = value,
	})
	Corner(scope, swatch, "Small", "Border")
	local gradient = New(scope, "UIGradient", { Parent = swatch })
	local field = New(scope, "TextBox", {
		ClipsDescendants = true,
		Font = Theme.Font,
		PlaceholderColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Body,
		Parent = value,
	})
	local choice = New(scope, "TextButton", {
		Font = Theme.Font,
		TextColor3 = Theme.color("Text"),
		TextSize = Theme.Text.Body,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = value,
	})
	local more = New(scope, "TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Font = Theme.FontBold,
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(20, 20),
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		Parent = value,
	})
	Corner(scope, more, "Small")
	Interaction(scope, more)
	local play = New(scope, "TextButton", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 6, 0.5, 0),
		Size = UDim2.fromOffset(20, 20),
		Parent = value,
	})
	local playIcon = Icon.new(scope, { Position = UDim2.fromOffset(2, 2), Parent = play })
	local timeline = New(scope, "TextButton", {
		Position = UDim2.fromOffset(32, 0),
		Size = UDim2.new(1, -82, 1, 0),
		Parent = value,
	})
	local track = New(scope, "Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Theme.color("Press"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 4),
		Parent = timeline,
	})
	Corner(scope, track, "Full")
	local progress = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = track,
	})
	Corner(scope, progress, "Full")
	local length = Label(scope, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 0),
		Size = UDim2.new(0, 38, 1, 0),
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = value,
	})

	local function updateSound()
		local row = item:get()
		if row and row.Kind == "Sound" then
			local position, seconds = context.Sound:GetProgress(row.Objects[1])
			progress.Size = UDim2.fromScale(position, 1)
			length.Text = if seconds > 0 then string.format("%d:%02d", seconds // 60, math.floor(seconds % 60)) else ""
			Icon.setMisc(playIcon, if context.Sound.Playing:get() == row.Objects[1] then "Pause" else "Play")
		end
	end

	local function isPicking(row): boolean
		local pick = context.Selection.Pick:get()
		return pick ~= nil and pick.Row.Key == row.Key
	end

	local function updateValue()
		local row = item:get()
		if not row or row.Kind ~= "Property" then
			return
		end
		local current, mixed = properties:Read(row)
		local typeName, category = row.Type.Name, row.Type.Category
		field.PlaceholderText = if mixed then "Mixed" else ""

		if typeName == "bool" then
			checked:set(if mixed then nil else current)
		elseif typeName == "PhysicalProperties" then
			checked:set(if mixed then nil else current ~= nil)
		end
		if SWATCH_TYPES[typeName] then
			swatch.BackgroundTransparency = if current then 0 else 0.8
			local color = current
			if typeName == "BrickColor" and current then
				color = current.Color
			end
			if typeName == "ColorSequence" then
				gradient.Color = color or ColorSequence.new(Color3.new(1, 1, 1))
			else
				gradient.Color = ColorSequence.new(color or Color3.new(1, 1, 1))
			end
		end

		local text = PropertyTypes.format(row.Type, current, context.Settings.Properties.NumberRounding)
		if category == "Class" and isPicking(row) then
			choice.Text = `Select a {typeName} in Explorer`
		elseif mixed then
			choice.Text = "Mixed"
		else
			choice.Text = text
		end
		choice.TextColor3 = Theme.color(if row.ReadOnly or mixed then "TextDisabled" else "Text"):get()
		if not field:IsFocused() then
			shownText = text
			field.Text = text
		end
	end

	local function place(object, left, right)
		object.Position = UDim2.fromOffset(left, 0)
		object.Size = UDim2.new(1, -left - right, 1, 0)
	end

	local function update()
		listening:Clear()
		local row = item:get()
		if field:IsFocused() then
			shownText = field.Text -- Row got reused, don't write to the new property
			field:ReleaseFocus()
		end
		if not row then
			return
		end

		local kind = row.Kind
		local isProperty, isCategory = kind == "Property", kind == "Category"
		local isAction = kind == "AddTag" or kind == "AddAttribute"
		header.Visible = isCategory
		action.Visible = isAction
		action.Text = if isAction then `+ {row.Text}` else ""
		name.Visible = not isAction
		value.Visible = isProperty or kind == "Tag" or kind == "Sound"
		arrow.Visible = isCategory or (isProperty and row.Expandable == true)
		local rotation = if row.Expanded then 90 else 0
		if shownKey == row.Key and arrow.Rotation ~= rotation then
			Motion.to(arrow, Motion.Normal, { Rotation = rotation })
		elseif shownKey ~= row.Key then
			Motion.set(arrow, { Rotation = rotation }) -- The row was reused
		end
		shownKey = row.Key

		local left = (row.Depth or 0) * INDENT
		arrow.Position = UDim2.new(0, left + 2, 0.5, 0)
		name.Text = row.Text
		name.Font = if isCategory then Theme.FontBold else Theme.Font
		name.TextColor3 = Theme.color(if row.ReadOnly then "TextDisabled" else "Text"):get()
		name.Position = UDim2.fromOffset(left + 22, 0)
		name.Size = if isCategory then UDim2.new(1, -22, 1, 0) else UDim2.new(0.5, -left - 26, 1, 0)
		play.Visible = kind == "Sound"
		timeline.Visible = kind == "Sound"
		length.Visible = kind == "Sound"
		if kind == "Sound" then
			listening:Connect(RunService.Heartbeat, updateSound)
			updateSound()
		end

		local typeName = isProperty and row.Type.Name or ""
		local category = isProperty and row.Type.Category or ""
		local hasSwatch = SWATCH_TYPES[typeName] == true
		local isToggle = typeName == "bool" or typeName == "PhysicalProperties"
		local isEditable = isProperty and not row.ReadOnly
		local isText = isProperty and PropertyTypes.isTextEditable(row.Type)
		local isChoice = isProperty and not isText and not isToggle

		checkbox.Visible = isToggle
		checkDisabled:set(not isEditable)
		swatch.Visible = hasSwatch
		field.Visible = isText
		field.TextEditable = isEditable
		field.TextColor3 = Theme.color(if row.ReadOnly then "TextDisabled" else "Text"):get()
		choice.Visible = isChoice

		local moreText = ""
		local hasMenu = isProperty and row.Attribute and #row.Path == 0
		if hasMenu or (isEditable and EDITOR_TYPES[typeName]) then
			moreText = "…"
		elseif kind == "Tag" or (isEditable and category == "Class" and row.Name ~= "Parent") then
			moreText = "×"
		elseif isEditable and category == "Enum" then
			moreText = "›"
		end
		more.Rotation = if moreText == "›" then 90 else 0
		more.Text = moreText
		more.Visible = moreText ~= ""

		local valueLeft = if hasSwatch then 32 else 8
		place(field, valueLeft, if moreText ~= "" then 28 else 8)
		place(choice, valueLeft, if moreText ~= "" then 28 else 8)

		if isProperty then
			properties:Observe(listening, row, updateValue)
			updateValue()
		end
	end
	scope:Add(item:onChange(update))
	scope:Add(Theme.Mode:onChange(update))
	scope:Add(context.Selection.Pick:onChange(updateValue))

	scope:Connect(header.Activated, function()
		properties:Toggle(item:get())
	end)
	scope:Connect(arrow.Activated, function()
		properties:Toggle(item:get())
	end)
	scope:Connect(action.Activated, function()
		local row = item:get()
		if row.Kind == "AddTag" then
			context.OnAddTag()
		else
			context.OnAddAttribute()
		end
	end)
	scope:Connect(field.Focused, function()
		shownText = field.Text
		field.SelectionStart = 1
		field.CursorPosition = #field.Text + 1
	end)
	scope:Connect(field.FocusLost, function()
		local row = item:get()
		-- Text is rounded, so only write it if it was edited
		if row and row.Kind == "Property" and field.Text ~= shownText then
			local parsed = PropertyTypes.parse(row.Type, field.Text)
			if parsed ~= nil then
				properties:Write(row, parsed)
			end
		end
		task.defer(updateValue)
	end)
	scope:Connect(choice.Activated, function()
		local row = item:get()
		if row.ReadOnly then
			return
		elseif row.Type.Category == "Enum" then
			context.OnEnum(row, value)
		elseif row.Type.Category == "Class" then
			context.OnPick(row)
		elseif SWATCH_TYPES[row.Type.Name] or EDITOR_TYPES[row.Type.Name] then
			context.OnEditor(row, value)
		end
	end)
	scope:Connect(swatch.Activated, function()
		local row = item:get()
		if not row.ReadOnly then
			context.OnEditor(row, value)
		end
	end)
	scope:Connect(more.Activated, function()
		local row = item:get()
		if row.Kind == "Tag" then
			context.OnRemoveTag(row)
		elseif row.Attribute and #row.Path == 0 then
			context.OnAttributeMenu(row, value)
		elseif row.Type.Category == "Class" then
			context.OnClear(row)
		elseif row.Type.Category == "Enum" then
			context.OnEnum(row, value)
		else
			context.OnEditor(row, value)
		end
	end)
	scope:Connect(play.Activated, function()
		context.Sound:Toggle(item:get().Objects[1])
		updateSound()
	end)
	scope:Connect(timeline.InputBegan, function(input)
		if not Input.isPrimary(input) then
			return
		end
		local instance = item:get().Objects[1]
		local function seek(position)
			local offset = position.X - timeline.AbsolutePosition.X
			context.Sound:Seek(instance, offset / math.max(timeline.AbsoluteSize.X, 1))
		end
		seek(input.Position)
		Input.drag(scope, input, seek)
	end)
end
