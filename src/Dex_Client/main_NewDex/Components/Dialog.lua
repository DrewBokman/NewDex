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
	Fields are { Key, Label, Placeholder?, Default?, Choices? }
	OnSubmit can return an error to show instead of closing
]]
return function(parentScope, overlay: ScreenGui, options)
	local scope = parentScope:Child()
	local values, failure = {}, State.value("")

	-- What has the focus is covered by the dialog
	local focused = UserInputService:GetFocusedTextBox()
	if focused then
		focused:ReleaseFocus()
	end

	local blocker = New(scope, "TextButton", {
		BackgroundColor3 = Color3.new(),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = overlay,
	})
	local panel = New(scope, "Frame", {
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
	local function close()
		if closing then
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
	local function wrapped(text, color, visible)
		return add(Label, {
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
		Font = Theme.FontBold,
		Size = UDim2.new(1, 0, 0, 20),
		Text = options.Title,
		TextSize = Theme.Text.Title,
	})
	if options.Message then
		wrapped(options.Message, "TextMuted", true)
	end

	if options.Code then
		local area = add(function(_, props)
			return New(scope, "ScrollingFrame", props)
		end, {
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.color("Field"),
			BackgroundTransparency = 0,
			ScrollBarImageColor3 = Theme.color("Border"),
			ScrollBarThickness = 6,
			Size = UDim2.new(1, 0, 0, 120),
		})
		Label(scope, {
			AutomaticSize = Enum.AutomaticSize.Y,
			Font = Enum.Font.Code,
			Position = UDim2.fromOffset(8, 6),
			Size = UDim2.new(1, -20, 0, 0),
			Text = options.Code,
			TextColor3 = Theme.color("Text"),
			TextTruncate = Enum.TextTruncate.None,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = area,
		})
	end

	local submitting = false
	local function submit()
		if closing or submitting then
			return
		end
		submitting = true
		local ok, message = pcall(options.OnSubmit, values)
		submitting = false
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
		add(Label, { Size = UDim2.new(1, 0, 0, 16), Text = field.Label, TextColor3 = Theme.color("TextMuted") })
		order += 1
		if field.Choices then
			local choice = State.value(field.Default or field.Choices[1])
			values[field.Key] = choice:get()
			local button
			button = Button(scope, {
				Props = {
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
				Props = { LayoutOrder = order, Parent = panel, Size = UDim2.new(1, 0, 0, Theme.Control) },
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

	local failureLabel = wrapped(failure, "Danger", false)
	scope:Add(failure:observe(function(message)
		failureLabel.Visible = message ~= ""
	end))

	local footer = add(function(_, props)
		return New(scope, "Frame", props)
	end, { Size = UDim2.new(1, 0, 0, Theme.Control) })
	New(scope, "UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 8),
		Parent = footer,
	})
	Button(scope, {
		Props = { LayoutOrder = 1, Parent = footer, Text = options.OnSubmit and "Cancel" or "Close" },
		OnActivated = close,
	})
	if options.OnSubmit then
		Button(scope, {
			Variant = "Primary",
			Props = { LayoutOrder = 2, Parent = footer, Text = options.SubmitText or "Save" },
			OnActivated = submit,
		})
	end
end
