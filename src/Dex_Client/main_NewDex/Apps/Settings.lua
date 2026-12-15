-- Settings reset when Dex is closed

local Checkbox = require(script.Parent.Parent.Components.Checkbox)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local PropertyTypes = require(script.Parent.Parent.Stores.PropertyTypes)
local SegmentedControl = require(script.Parent.Parent.Components.SegmentedControl)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)

local DEFINITIONS = {
	{
		Category = "Explorer",
		Settings = {
			{ Name = "Sorting", Text = "Sort instances", Type = "boolean" },
			{ Name = "AutoUpdateSearch", Text = "Keep search results up to date", Type = "boolean" },
			{ Name = "ClickToSelect", Text = "Select parts by clicking them", Type = "boolean" },
			{ Name = "PartSelectionBox", Text = "Outline selected parts", Type = "boolean" },
			{ Name = "GuiSelectionBox", Text = "Outline selected UI", Type = "boolean" },
			{ Name = "CopyPathUseGetChildren", Text = "Paths by index if names repeat", Type = "boolean" },
			{ Name = "TeleportToOffset", Text = "Teleport offset", Type = "Vector3" },
		},
	},
	{
		Category = "Properties",
		Settings = {
			{ Name = "ShowAttributes", Text = "Show attributes", Type = "boolean" },
			{ Name = "ShowDeprecated", Text = "Show deprecated properties", Type = "boolean" },
			{ Name = "ShowHidden", Text = "Show hidden properties", Type = "boolean" },
			{ Name = "NumberRounding", Text = "Decimals shown", Type = "number", Min = 0, Max = 10 },
			{ Name = "MaxConflictCheck", Text = "Instances compared", Type = "number", Min = 1, Max = 500 },
			{ Name = "MaxAttributes", Text = "Attributes shown", Type = "number", Min = 1, Max = 500 },
		},
	},
}

local ROW_HEIGHT = 32

--- context: Settings, Opened (State) and OnChanged(category, name)
return function(scope, content: Frame, context)
	local list = New(scope, "ScrollingFrame", {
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
	local order = 0
	local function row(height)
		order += 1
		return New(scope, "Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, height), Parent = list })
	end
	local function heading(text)
		Label(scope, {
			Font = Theme.FontBold,
			Position = UDim2.fromOffset(0, 8),
			Size = UDim2.new(1, 0, 1, -8),
			Text = text,
			TextColor3 = Theme.color("TextMuted"),
			Parent = row(36),
		})
	end
	local function setting(text)
		local frame = row(ROW_HEIGHT)
		Label(scope, { Size = UDim2.new(1, -140, 1, 0), Text = text, Parent = frame })
		return frame
	end
	local function checkbox(frame, value, onToggled)
		Checkbox(scope, {
			Value = value,
			OnToggled = onToggled,
			Props = { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Parent = frame },
		})
	end

	heading("Appearance")
	SegmentedControl(scope, {
		Choices = { "Dark", "Light" },
		Value = Theme.Mode,
		OnSelected = function(mode)
			Theme.Mode:set(mode)
		end,
		Props = {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(130, 26),
			Parent = setting("Theme"),
		},
	})
	checkbox(setting("Animations"), Motion.Enabled, function(enabled)
		Motion.Enabled:set(enabled)
	end)

	for _, section in DEFINITIONS do
		local values = context.Settings[section.Category]
		heading(section.Category)
		for _, definition in section.Settings do
			local frame = setting(definition.Text)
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
				checkbox(frame, state, function(value)
					state:set(value)
					change(value)
				end)
				continue
			end

			local valueType = { Name = if definition.Type == "number" then "double" else definition.Type }
			local box
			local function show()
				box.Text = PropertyTypes.format(valueType, values[definition.Name], 3)
			end
			local _
			_, box = TextField(scope, {
				Props = {
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.fromScale(1, 0.5),
					Size = UDim2.fromOffset(130, Theme.Control),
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
