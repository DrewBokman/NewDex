-- Settings reset when Dex is closed

local Checkbox = require(script.Parent.Parent.Components.Checkbox)
local Corner = require(script.Parent.Parent.Components.Corner)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local PropertyTypes = require(script.Parent.Parent.Stores.PropertyTypes)
local SegmentedControl = require(script.Parent.Parent.Components.SegmentedControl)
local SettingsStore = require(script.Parent.Parent.Stores.Settings)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)

local DEFINITIONS = {
	{
		Category = "Explorer",
		Settings = {
			{ Name = "Sorting", Text = "Sort instances", Tip = "Lists children in Studio's order: services first, then by class and name. Off, they're in the order the game made them.", Type = "boolean" },
			{ Name = "AutoUpdateSearch", Text = "Keep search results up to date", Tip = "Searches again as instances are added or removed, so the results stay right.", Type = "boolean" },
			{ Name = "ClickToSelect", Text = "Select parts by clicking them", Tip = "Clicking a part in the world, or the game's own UI, selects it in the Explorer.", Type = "boolean" },
			{ Name = "PartSelectionBox", Text = "Outline selected parts", Tip = "Draws a box around selected parts and models in the world.", Type = "boolean" },
			{ Name = "GuiSelectionBox", Text = "Outline selected UI", Tip = "Highlights selected UI on the screen with a tinted box.", Type = "boolean" },
			{ Name = "CopyPathUseGetChildren", Text = "Paths by index if names repeat", Tip = "Copied paths use GetChildren()[n] where siblings share a name, so they point at the right one.", Type = "boolean" },
			{ Name = "TeleportToOffset", Text = "Teleport offset", Tip = "Added to where Teleport To puts your character, in studs.", Type = "Vector3" },
		},
	},
	{
		Category = "Properties",
		Settings = {
			{ Name = "ShowAttributes", Text = "Show attributes", Tip = "Lists the selection's attributes at the bottom of Properties.", Type = "boolean" },
			{ Name = "ShowDeprecated", Text = "Show deprecated properties", Tip = "Lists properties Roblox has replaced with newer ones.", Type = "boolean" },
			{ Name = "ShowHidden", Text = "Show hidden properties", Tip = "Lists properties Studio doesn't show, such as legacy lowercase aliases.", Type = "boolean" },
			{ Name = "NumberRounding", Text = "Decimals shown", Tip = "How many decimal places numbers in Properties are rounded to.", Type = "number", Min = 0, Max = 10 },
			{ Name = "MaxConflictCheck", Text = "Instances compared", Tip = "With many selected, how many are checked for differing values. More is slower.", Type = "number", Min = 1, Max = 500 },
			{ Name = "MaxAttributes", Text = "Attributes shown", Tip = "The most attributes listed for a selection.", Type = "number", Min = 1, Max = 500 },
		},
	},
	{
		Category = "ScriptEditor",
		Title = "Script editor",
		Settings = {
			{ Name = "SuggestWhileTyping", Text = "Suggest while typing", Tip = "Shows suggestions as you type. Off, press Ctrl+Space for them.", Type = "boolean" },
			{ Name = "InlineSuggestions", Text = "Show the suggestion after the caret", Tip = "Shows the selected suggestion faded after the caret. Tab fills it in.", Type = "boolean" },
			{ Name = "AutoEnd", Text = "Add end after blocks", Tip = "Pressing Enter after if, for, function and the like adds the matching end.", Type = "boolean" },
			{ Name = "AutoCloseBrackets", Text = "Close brackets", Tip = "Typing an opening bracket adds the closing one.", Type = "boolean" },
			{ Name = "AutoCloseQuotes", Text = "Close quotes", Tip = "Typing a quote adds the closing one.", Type = "boolean" },
			{ Name = "IndentGuides", Text = "Show indent guides", Tip = "Draws a faint line at each indent level.", Type = "boolean" },
		},
	},
}

local ROW_HEIGHT = 34
local CARD_PADDING = 12 -- Inside each group of settings, left and right
local LABEL_GAP = 12 -- Between a setting's name and its control
local HOVER_INSET = 6 -- How far a row that can be clicked reaches past the others, so its contents still line up
local CHECKBOX_WIDTH = 16
local FIELD_WIDTH = 130
local THEME_WIDTH = 260
local TIP_DELAY = 0.4 -- Seconds the pointer rests on a setting before its explanation shows
local TIP_GAP = 4 -- Between a setting and its explanation

--[[
	context: Settings, Opened (State) and OnChanged(category, name)
	Resting the pointer on a setting shows what it does, below it, or above it near the bottom.
]]
export type Context = {
	Settings: SettingsStore.Settings,
	--- Goes up whenever the window opens or closes
	Opened: State.State<number>,
	--- Called after a setting changed, with its category, like "Explorer", and its name
	OnChanged: (category: string, name: string) -> (),
}

return function(scope, content: Frame, context: Context)
	local list = New(scope, "ScrollingFrame", {
		Name = "Settings",
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 6,
		Size = UDim2.fromScale(1, 1),
		Parent = content,
	}, {
		New(scope, "UIListLayout"),
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
	})
	-- The explanation of the setting the pointer rests on
	local tipText = Label(scope, {
		Name = "TipText",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromScale(1, 0),
		TextColor3 = Theme.color("Text"),
		TextSize = Theme.Text.Small,
		TextTruncate = Enum.TextTruncate.None,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local tip = New(scope, "Frame", {
		Name = "Tooltip",
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Visible = false,
		ZIndex = 10,
		Parent = content,
	}, {
		New(scope, "UIPadding", {
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
			PaddingTop = UDim.new(0, 6),
		}),
		tipText,
	})
	Corner(scope, tip, "Small", "Border")
	local tipFor = nil -- The row whose explanation shows, or will once the pointer has rested on it
	local function hideTip(from)
		if from == nil or tipFor == from then
			tipFor = nil
			tip.Visible = false
		end
	end
	-- Explains the setting on frame when the pointer rests on it
	local function explain(frame: GuiObject, text: string?)
		if not text then
			return
		end
		scope:Connect(frame.MouseEnter, function()
			tipFor = frame
			task.delay(TIP_DELAY, function()
				if tipFor ~= frame or not frame:IsDescendantOf(content) then
					return
				end
				tipText.Text = text
				local left = frame.AbsolutePosition - content.AbsolutePosition
				tip.Position = UDim2.fromOffset(left.X, left.Y + frame.AbsoluteSize.Y + TIP_GAP)
				tip.Size = UDim2.fromOffset(frame.AbsoluteSize.X, 0)
				tip.Visible = true
				-- Above the setting where it wouldn't fit below
				task.defer(function()
					if tipFor == frame and left.Y + frame.AbsoluteSize.Y + TIP_GAP + tip.AbsoluteSize.Y > content.AbsoluteSize.Y then
						tip.Position = UDim2.fromOffset(left.X, left.Y - TIP_GAP - tip.AbsoluteSize.Y)
					end
				end)
				tip.BackgroundTransparency = 1
				tipText.TextTransparency = 1
				Motion.to(tip, Motion.Fast, { BackgroundTransparency = 0 })
				Motion.to(tipText, Motion.Fast, { TextTransparency = 0 })
			end)
		end)
		scope:Connect(frame.MouseLeave, function()
			hideTip(frame)
		end)
	end
	-- Scrolling moves the setting away from its explanation
	scope:Connect(list:GetPropertyChangedSignal("CanvasPosition"), function()
		hideTip(nil)
	end)

	local order = 0
	-- Settings come in cards, one for each heading, with a line between their rows
	local card, cardRows = nil, 0
	-- Adds a row to the current card, or the list. A clickable row is a button, which shows when it's
	-- hovered and pressed.
	local function row(name: string, height, clickable: boolean?, divided: boolean?)
		order += 1
		local parent = card or list
		if card and divided ~= false then
			cardRows += 1
			if cardRows > 1 then
				New(scope, "Frame", {
					Name = "Divider",
					BackgroundColor3 = Theme.color("BorderSubtle"),
					BackgroundTransparency = 0,
					BorderSizePixel = 0,
					LayoutOrder = order,
					Size = UDim2.new(1, 0, 0, 1),
					Parent = parent,
				})
				order += 1
			end
		end
		local frame = New(scope, "Frame", { Name = name, LayoutOrder = order, Size = UDim2.new(1, 0, 0, height), Parent = parent })
		if not clickable then
			return frame
		end
		local button = New(scope, "TextButton", {
			Name = "Button",
			Position = UDim2.fromOffset(-HOVER_INSET, 0),
			Size = UDim2.new(1, HOVER_INSET * 2, 1, 0),
			Parent = frame,
		}, {
			New(scope, "UIPadding", {
				PaddingLeft = UDim.new(0, HOVER_INSET),
				PaddingRight = UDim.new(0, HOVER_INSET),
			}),
		})
		Corner(scope, button, "Small")
		Interaction(scope, button)
		return button
	end
	-- A caption, and the card that the rows after it go in
	local function heading(name, text)
		card = nil
		Label(scope, {
			Name = "Caption",
			Font = Theme.FontBold,
			Position = UDim2.fromOffset(4, 14),
			Size = UDim2.new(1, -4, 0, 16),
			Text = string.upper(text),
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Small,
			Parent = row(`{name}Heading`, 36),
		})
		order += 1
		card = New(scope, "Frame", {
			Name = `{name}Card`,
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.color("SurfaceRaised"),
			LayoutOrder = order,
			Size = UDim2.fromScale(1, 0),
			Parent = list,
		}, {
			New(scope, "UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
			New(scope, "UIPadding", {
				PaddingBottom = UDim.new(0, 2),
				PaddingLeft = UDim.new(0, CARD_PADDING),
				PaddingRight = UDim.new(0, CARD_PADDING),
				PaddingTop = UDim.new(0, 2),
			}),
		})
		Corner(scope, card, "Large", "BorderSubtle")
		Theme.glass(scope, card, "SurfaceRaised")
		cardRows = 0
	end
	-- Adds a row with the setting's name, which leaves controlWidth on the right for its control
	-- tip explains the setting when the pointer rests on its row.
	local function setting(name, text, controlWidth: number, clickable: boolean?, tipText: string?)
		local frame = row(name, ROW_HEIGHT, clickable)
		Label(scope, { Name = "Label", Size = UDim2.new(1, -controlWidth - LABEL_GAP, 1, 0), Text = text, Parent = frame })
		explain(frame, tipText)
		return frame
	end
	-- Adds a row with a checkbox, which a click anywhere on the row also toggles unless disabled (a State)
	local function checkbox(name, text, value, onToggled, disabled, tipText: string?)
		local frame = setting(name, text, CHECKBOX_WIDTH, true, tipText)
		scope:Connect(frame.Activated, function()
			if not (disabled and disabled:get()) then
				onToggled(not value:get())
			end
		end)
		Checkbox(scope, {
			Value = value,
			Disabled = disabled,
			OnToggled = onToggled,
			Props = { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Parent = frame },
		})
	end

	heading("Appearance", "Appearance")
	SegmentedControl(scope, {
		Choices = Theme.Modes,
		Value = Theme.Mode,
		OnSelected = function(mode)
			Theme.Mode:set(mode)
		end,
		Props = {
			Name = "ThemeControl",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(THEME_WIDTH, 26),
			Parent = setting("Theme", "Theme", THEME_WIDTH, false, "How Dex looks. Classic uses the colors of the original Dex."),
		},
	})
	-- Roblox's Reduce Motion setting turns animations off whatever this is, so it shows them off then
	local animations = State.computed(scope, { Motion.Enabled, Motion.Reduced }, function(enabled, reduced)
		return enabled and not reduced
	end)
	checkbox("Animations", "Animations", animations, function(enabled)
		Motion.Enabled:set(enabled)
	end, Motion.Reduced, "Windows, menus and selections move and fade. Off, they change at once.")
	checkbox("Sounds", "Sounds", Sounds.Enabled, function(enabled)
		Sounds.Enabled:set(enabled)
	end, nil, "Soft sounds for windows, buttons, docking and code that runs. Your game can change them in Config.Sounds.")
	local hint = row("ReduceMotionHint", 20, false, false)
	scope:Add(Motion.Reduced:observe(function(reduced)
		hint.Visible = reduced
	end))
	Label(scope, {
		Name = "Text",
		Position = UDim2.fromOffset(0, -2),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "Off while Roblox's Reduce Motion is on",
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		Parent = hint,
	})

	for _, section in DEFINITIONS do
		local values = context.Settings[section.Category]
		if not values then
			continue -- Settings from before this section existed
		end
		heading(section.Category, section.Title or section.Category)
		for _, definition in section.Settings do
			local function change(value)
				values[definition.Name] = value
				context.OnChanged(section.Category, definition.Name)
			end
			if definition.Type == "boolean" then
				local state = State.value(values[definition.Name])
				-- ShowAttributes can also be changed from Properties
				scope:Add(context.Opened:onChange(function()
					state:set(values[definition.Name])
				end))
				checkbox(definition.Name, definition.Text, state, function(value)
					state:set(value)
					change(value)
				end, nil, definition.Tip)
				continue
			end

			local frame = setting(definition.Name, definition.Text, FIELD_WIDTH, false, definition.Tip)
			local valueType = { Name = if definition.Type == "number" then "double" else definition.Type }
			local box
			local function show()
				box.Text = PropertyTypes.format(valueType, values[definition.Name], 3)
			end
			local _
			_, box = TextField(scope, {
				Props = {
					Name = "ValueField",
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.fromScale(1, 0.5),
					Size = UDim2.fromOffset(FIELD_WIDTH, Theme.Control),
					Parent = frame,
				},
				OnSubmit = function(text)
					local parsed = PropertyTypes.parse(valueType, text)
					if definition.Type == "number" and parsed then
						parsed = if parsed == parsed
							then math.clamp(math.round(parsed), definition.Min, definition.Max)
							else nil
					end
					if parsed ~= nil and parsed ~= values[definition.Name] then
						change(parsed)
					end
					show()
				end,
			})
			show()
		end
	end
end
