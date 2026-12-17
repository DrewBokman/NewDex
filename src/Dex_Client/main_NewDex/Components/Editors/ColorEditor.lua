local Corner = require(script.Parent.Parent.Corner)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Label)
local New = require(script.Parent.Parent.Parent.Core.New)
local NumberField = require(script.Parent.Parent.NumberField)
local Popover = require(script.Parent.Parent.Popover)
local State = require(script.Parent.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.TextField)
local Theme = require(script.Parent.Parent.Parent.Theme)

local SQUARE = 180
local SWATCHES = {
	"FFFFFF", "C1C1C1", "808080", "404040", "000000", "FF0000", "FF8000", "FFC800", "FFFF00", "80FF00",
	"00FF00", "00FF80", "00FFFF", "0080FF", "0000FF", "8000FF", "FF00FF", "FF0080", "7F3F00", "A3A2A5",
}

local function toHSV(color: Color3)
	local hue, saturation, value = color:ToHSV()
	return { H = hue, S = saturation, V = value }
end

return function(parentScope, overlay: ScreenGui, color: Color3?, onApply: (Color3) -> ())
	local initial = color or Color3.new(1, 1, 1)
	-- Kept as HSV so grey doesn't lose its hue
	local hsv = State.value(toHSV(initial))
	local function current(): Color3
		local value = hsv:get()
		return Color3.fromHSV(value.H, value.S, value.V)
	end
	local function change(changes)
		local new = table.clone(hsv:get())
		for key, value in changes do
			new[key] = math.clamp(value, 0, 1)
		end
		hsv:set(new)
	end

	Popover(parentScope, overlay, {
		Name = "ColorEditor",
		Title = "Color",
		Size = Vector2.new(410, 254),
		OnReset = function()
			hsv:set(toHSV(initial))
		end,
		OnApply = function()
			onApply(current())
		end,
		Build = function(scope, body)
			--- Gives a cursor a white ring with a thin dark ring around it, so it shows on light and dark colors
			local function ring(cursor: GuiObject, radius: string)
				New(scope, "UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2, Parent = cursor })
				local outline = New(scope, "Frame", {
					Name = "Outline",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.new(1, 4, 1, 4),
					Parent = cursor,
				})
				Corner(scope, outline, radius)
				New(scope, "UIStroke", { Color = Color3.new(), Thickness = 1, Transparency = 0.3, Parent = outline })
			end

			-- callback gets x and y from 0 to 1
			local function dragArea(object, callback)
				scope:Connect(object.InputBegan, function(input)
					if Input.isPrimary(input) then
						local function update(position)
							local offset = Vector2.new(position.X, position.Y) - object.AbsolutePosition
							callback(
								math.clamp(offset.X / math.max(object.AbsoluteSize.X, 1), 0, 1),
								math.clamp(offset.Y / math.max(object.AbsoluteSize.Y, 1), 0, 1)
							)
						end
						update(input.Position)
						Input.drag(scope, input, update)
					end
				end)
			end

			local square = New(scope, "TextButton", {
				Name = "SaturationValue",
				BackgroundTransparency = 0,
				BackgroundColor3 = State.computed(scope, { hsv }, function(value)
					return Color3.fromHSV(value.H, 1, 1)
				end),
				Position = UDim2.fromOffset(14, 4),
				Size = UDim2.fromOffset(SQUARE, SQUARE),
				Parent = body,
			})
			Corner(scope, square, "Small")
			local function shade(name, colorValue, rotation)
				local layer = New(scope, "Frame", {
					Name = name,
					BackgroundColor3 = colorValue,
					BackgroundTransparency = 0,
					Size = UDim2.fromScale(1, 1),
					Parent = square,
				})
				Corner(scope, layer, "Small")
				New(scope, "UIGradient", {
					Rotation = rotation,
					Transparency = NumberSequence.new(0, 1),
					Parent = layer,
				})
			end
			shade("WhiteShade", Color3.new(1, 1, 1), 0)
			shade("BlackShade", Color3.new(), -90)
			local cursor = New(scope, "Frame", {
				Name = "Cursor",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = State.computed(scope, { hsv }, function(value)
					return UDim2.fromScale(value.S, 1 - value.V)
				end),
				Size = UDim2.fromOffset(12, 12),
				ZIndex = 3,
				Parent = square,
			})
			Corner(scope, cursor, "Full")
			ring(cursor, "Full")
			dragArea(square, function(x, y)
				change({ S = x, V = 1 - y })
			end)

			local hueBar = New(scope, "TextButton", {
				Name = "HueBar",
				BackgroundColor3 = Color3.new(1, 1, 1),
				BackgroundTransparency = 0,
				Position = UDim2.fromOffset(14, SQUARE + 14),
				Size = UDim2.fromOffset(SQUARE, 14),
				Parent = body,
			})
			Corner(scope, hueBar, "Small")
			local hues = {}
			for index = 0, 6 do
				table.insert(hues, ColorSequenceKeypoint.new(index / 6, Color3.fromHSV(index / 6, 1, 1)))
			end
			New(scope, "UIGradient", { Color = ColorSequence.new(hues), Parent = hueBar })
			local hueCursor = New(scope, "Frame", {
				Name = "HueCursor",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = State.computed(scope, { hsv }, function(value)
					return UDim2.fromScale(value.H, 0.5)
				end),
				Size = UDim2.new(0, 6, 1, 4),
				Parent = hueBar,
			})
			Corner(scope, hueCursor, "Small")
			ring(hueCursor, "Small")
			dragArea(hueBar, function(x)
				change({ H = x })
			end)

			local function previewFrame(name, x, colorValue)
				local preview = New(scope, "Frame", {
					Name = name,
					BackgroundColor3 = colorValue,
					BackgroundTransparency = 0,
					Position = UDim2.fromOffset(x, SQUARE + 38),
					Size = UDim2.fromOffset(SQUARE / 2 - 4, 22),
					Parent = body,
				})
				Corner(scope, preview, "Small", "Border")
			end
			previewFrame("InitialPreview", 14, initial)
			previewFrame("CurrentPreview", 14 + SQUARE / 2 + 4, State.computed(scope, { hsv }, current))

			local function field(label, x, y, read, scaleBy, write)
				NumberField(scope, {
					Label = label,
					Value = State.computed(scope, { hsv }, function()
						return math.round(read() * scaleBy)
					end),
					OnChanged = function(number)
						write(math.clamp(number / scaleBy, 0, 1))
					end,
					Props = {
						Name = `{label}Field`,
						Position = UDim2.fromOffset(x, y),
						Size = UDim2.fromOffset(86, Theme.Control),
						Parent = body,
					},
				})
			end
			for index, key in { "H", "S", "V" } do
				field(key, 212, 4 + (index - 1) * 32, function()
					return hsv:get()[key]
				end, if key == "H" then 360 else 100, function(number)
					change({ [key] = number })
				end)
			end
			for index, key in { "R", "G", "B" } do
				field(key, 310, 4 + (index - 1) * 32, function()
					return (current() :: any)[key]
				end, 255, function(number)
					local parts = { R = current().R, G = current().G, B = current().B }
					parts[key] = number
					hsv:set(toHSV(Color3.new(parts.R, parts.G, parts.B)))
				end)
			end

			Label(scope, {
				Name = "HexLabel",
				Position = UDim2.fromOffset(212, 104),
				Size = UDim2.fromOffset(30, Theme.Control),
				Text = "Hex",
				TextColor3 = Theme.color("TextMuted"),
				TextSize = Theme.Text.Small,
				Parent = body,
			})
			local hexBox
			local _
			_, hexBox = TextField(scope, {
				Props = {
					Name = "HexField",
					Position = UDim2.fromOffset(242, 104),
					Size = UDim2.fromOffset(154, Theme.Control),
					Parent = body,
				},
				OnSubmit = function(text)
					local ok, parsed = pcall(Color3.fromHex, text)
					if ok and parsed:ToHex() ~= current():ToHex() then
						hsv:set(toHSV(parsed))
					end
					hexBox.Text = current():ToHex()
				end,
			})
			scope:Add(hsv:observe(function()
				if not hexBox:IsFocused() then
					hexBox.Text = current():ToHex()
				end
			end))

			for index, hex in SWATCHES do
				local column, rowIndex = (index - 1) % 10, (index - 1) // 10
				local swatch = New(scope, "TextButton", {
					Name = `Swatch{hex}`,
					BackgroundColor3 = Color3.fromHex(hex),
					BackgroundTransparency = 0,
					Position = UDim2.fromOffset(212 + column * 18.6, 144 + rowIndex * 20),
					Size = UDim2.fromOffset(16, 16),
					Parent = body,
					On = {
						Activated = function()
							hsv:set(toHSV(Color3.fromHex(hex)))
						end,
					},
				})
				Corner(scope, swatch, "Small", "Border")
			end
		end,
	})
end
