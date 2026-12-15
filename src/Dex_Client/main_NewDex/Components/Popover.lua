local Button = require(script.Parent.Button)
local Corner = require(script.Parent.Corner)
local Input = require(script.Parent.Parent.Core.Input)
local Label = require(script.Parent.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Theme)

local HEADER, FOOTER = 34, 44

--- options: Title, Size, OnApply, OnReset?, Build(scope, body)
return function(parentScope, overlay: ScreenGui, options)
	local scope = parentScope:Child()
	local size = options.Size + Vector2.new(0, HEADER + if options.OnApply then FOOTER else 8)
	local screen = overlay.AbsoluteSize

	local blocker = New(scope, "TextButton", { Size = UDim2.fromScale(1, 1), Parent = overlay })
	local panel = New(scope, "TextButton", {
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset((screen.X - size.X) / 2, math.max(0, (screen.Y - size.Y) / 2)),
		Size = UDim2.fromOffset(size.X, size.Y),
		Parent = blocker,
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "Surface")
	local scale = New(scope, "UIScale", { Parent = panel })
	Motion.popIn(scale)

	local closing = false
	local function close()
		if not closing then
			closing = true
			Motion.to(scale, Motion.Fast, { Scale = 0.96 }, function()
				scope:Destroy()
			end)
		end
	end

	local header = New(scope, "TextButton", {
		Size = UDim2.new(1, 0, 0, HEADER),
		Parent = panel,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					local start = panel.Position
					Input.drag(scope, input, function(_, delta)
						panel.Position = UDim2.fromOffset(
							math.clamp(start.X.Offset + delta.X, 40 - size.X, screen.X - 40),
							math.clamp(start.Y.Offset + delta.Y, 0, math.max(0, screen.Y - HEADER))
						)
					end)
				end
			end,
		},
	})
	Label(scope, {
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 1, 0),
		Text = options.Title,
		Parent = header,
	})
	local body = New(scope, "Frame", {
		Position = UDim2.fromOffset(0, HEADER),
		Size = UDim2.fromOffset(options.Size.X, options.Size.Y),
		Parent = panel,
	})

	if options.OnApply then
		local function button(text, x, anchor, variant, onActivated)
			Button(scope, {
				Variant = variant,
				OnActivated = function()
					if not closing then
						onActivated()
					end
				end,
				Props = {
					AnchorPoint = Vector2.new(anchor, 1),
					Position = UDim2.new(anchor, x, 1, -12),
					Text = text,
					Parent = panel,
				},
			})
		end
		button("Apply", -14, 1, "Primary", function()
			options.OnApply()
			close()
		end)
		button("Cancel", -102, 1, "Secondary", close)
		if options.OnReset then
			button("Reset", 14, 0, "Secondary", options.OnReset)
		end
	end
	options.Build(scope, body)
end
