local UserInputService = game:GetService("UserInputService")

local Button = require(script.Parent.Button)
local Corner = require(script.Parent.Corner)
local Label = require(script.Parent.Label)
local Menu = require(script.Parent.Menu)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.TextField)
local Theme = require(script.Parent.Parent.Theme)

local WIDTH = 300

--[[
	options: Title, Message, Code, SubmitText, Fields, OnSubmit(values)
	Code is shown in a read-only box that selects all of it when focused, so it can be copied.
	Fields are { Key, Label, Placeholder?, Default?, Choices? }
	OnSubmit can return an error to show instead of closing. It can yield: until it returns, the submit
	button shows "..." and the dialog can't be closed.
]]
return function(parentScope, overlay: ScreenGui, options)
	local scope = parentScope:Child()
	local values, failure = {}, State.value("")
	local busy = State.value(false)

	-- What has the focus is covered by the dialog
	local focused = UserInputService:GetFocusedTextBox()
	if focused then
		focused:ReleaseFocus()
	end

	local blocker = New(scope, "TextButton", {
		Name = options.Name or "Dialog",
		BackgroundColor3 = Color3.new(),
		BackgroundTransparency = 1,
		Modal = true, -- Frees the mouse in first person and shift lock
		Size = UDim2.fromScale(1, 1),
		Parent = overlay,
	})
	local panel = New(scope, "Frame", {
		Name = "Panel",
		Active = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, 0),
		Parent = blocker,
	}, {
		New(scope, "UIListLayout", { Padding = UDim.new(0, 8) }),
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, 16),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
			PaddingTop = UDim.new(0, 16),
		}),
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "Surface")
	local scale = New(scope, "UIScale", { Parent = panel })
	Motion.to(blocker, Motion.Normal, { BackgroundTransparency = 0.5 })
	Motion.popIn(scale)

	local closing = false
	-- Not while OnSubmit runs: what it does would still happen, and its error would be lost
	local function close()
		if closing or busy:get() then
			return
		end
		closing = true
		Motion.to(scale, Motion.Fast, { Scale = 0.96 })
		Motion.to(blocker, Motion.Fast, { BackgroundTransparency = 1 }, function()
			scope:Destroy()
		end)
	end

	local order = 0
	local function add(component, props)
		order += 1
		props.LayoutOrder = order
		props.Parent = panel
		return component(scope, props)
	end
	local function wrapped(name, text, color, visible)
		return add(Label, {
			Name = name,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.fromScale(1, 0),
			Text = text,
			TextColor3 = Theme.color(color),
			TextTruncate = Enum.TextTruncate.None,
			TextWrapped = true,
			Visible = visible,
		})
	end

	add(Label, {
		Name = "Title",
		Font = Theme.FontBold,
		Size = UDim2.new(1, 0, 0, 20),
		Text = options.Title,
		TextSize = Theme.Text.Title,
	})
	if options.Message then
		wrapped("Message", options.Message, "TextMuted", true)
	end

	if options.Code then
		local area = add(function(_, props)
			return New(scope, "ScrollingFrame", props)
		end, {
			Name = "CodeArea",
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.color("Field"),
			BackgroundTransparency = 0,
			ScrollBarImageColor3 = Theme.color("Border"),
			ScrollBarThickness = 6,
			Size = UDim2.new(1, 0, 0, 120),
		})
		-- Read-only, but selectable so the code can be copied
		local codeBox: TextBox
		codeBox = New(scope, "TextBox", {
			Name = "CodeBox",
			AutomaticSize = Enum.AutomaticSize.Y,
			ClearTextOnFocus = false,
			Font = Enum.Font.Code,
			MultiLine = true,
			Position = UDim2.fromOffset(8, 6),
			Size = UDim2.new(1, -20, 0, 0),
			Text = options.Code,
			TextColor3 = Theme.color("Text"),
			TextEditable = false,
			TextSize = Theme.Text.Body,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = area,
			On = {
				-- Selects all of it, so Ctrl+C copies it. Deferred, so the click that focused it can't
				-- move the caret afterwards.
				Focused = function()
					task.defer(function()
						if not scope:IsDestroyed() and codeBox:IsFocused() then
							codeBox.CursorPosition = #codeBox.Text + 1
							codeBox.SelectionStart = 1
						end
					end)
				end,
			},
		})
	end

	-- Runs OnSubmit, then closes, or shows the error it returned
	local function submit()
		if closing or busy:get() then
			return
		end
		busy:set(true)
		local ok, message = pcall(options.OnSubmit, values)
		busy:set(false)
		if scope:IsDestroyed() then
			return
		elseif not ok then
			failure:set(tostring(message))
		elseif message then
			failure:set(message)
		else
			close()
		end
	end

	for index, field in options.Fields or {} do
		add(Label, { Name = `{field.Key}Label`, Size = UDim2.new(1, 0, 0, 16), Text = field.Label, TextColor3 = Theme.color("TextMuted") })
		order += 1
		if field.Choices then
			local choice = State.value(field.Default or field.Choices[1])
			values[field.Key] = choice:get()
			local button
			button = Button(scope, {
				Props = {
					Name = `{field.Key}Choice`,
					LayoutOrder = order,
					Parent = panel,
					Size = UDim2.new(1, 0, 0, Theme.Control),
					Text = choice,
				},
				OnActivated = function()
					local items = {}
					for _, name in field.Choices do
						table.insert(items, {
							Text = name,
							OnActivated = function()
								choice:set(name)
								values[field.Key] = name
							end,
						})
					end
					Menu.open(scope, overlay, {
						Items = items,
						Position = button.AbsolutePosition + Vector2.new(0, button.AbsoluteSize.Y),
						FlipHeight = button.AbsoluteSize.Y,
						MaxHeight = 220,
						Width = button.AbsoluteSize.X,
					})
				end,
			})
		else
			local text = State.value(field.Default or "")
			values[field.Key] = text:get()
			scope:Add(text:onChange(function(value)
				values[field.Key] = value
				failure:set("")
			end))
			local _, box = TextField(scope, {
				Placeholder = field.Placeholder,
				Text = text,
				Props = { Name = `{field.Key}Field`, LayoutOrder = order, Parent = panel, Size = UDim2.new(1, 0, 0, Theme.Control) },
				OnSubmit = function(_, enterPressed)
					if enterPressed then
						submit()
					end
				end,
			})
			if index == 1 then
				task.defer(function()
					if not scope:IsDestroyed() then
						box:CaptureFocus()
					end
				end)
			end
		end
	end

	local failureLabel = wrapped("Error", failure, "Danger", false)
	scope:Add(failure:observe(function(message)
		failureLabel.Visible = message ~= ""
	end))

	local footer = add(function(_, props)
		return New(scope, "Frame", props)
	end, { Name = "Footer", Size = UDim2.new(1, 0, 0, Theme.Control) })
	New(scope, "UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 8),
		Parent = footer,
	})
	Button(scope, {
		Props = {
			Name = "CancelButton",
			LayoutOrder = 1,
			Parent = footer,
			Text = options.OnSubmit and "Cancel" or "Close",
			TextColor3 = State.computed(scope, { busy, Theme.Mode }, function(isBusy)
				return Theme.color(if isBusy then "TextDisabled" else "Text"):get()
			end),
		},
		OnActivated = close,
	})
	if options.OnSubmit then
		local submitText = options.SubmitText or "Save"
		Button(scope, {
			Variant = "Primary",
			Props = {
				Name = "SubmitButton",
				LayoutOrder = 2,
				Parent = footer,
				Text = State.computed(scope, { busy }, function(isBusy)
					return if isBusy then "..." else submitText
				end),
			},
			OnActivated = submit,
		})
	end
end
