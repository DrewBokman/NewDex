--!strict
local Button = require(script.Parent.Button)
local Corner = require(script.Parent.Corner)
local Input = require(script.Parent.Parent.Core.Input)
local Label = require(script.Parent.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Theme = require(script.Parent.Parent.Theme)

local HEADER, FOOTER = 34, 44
local MARGIN = 8 -- Kept between a panel that had to shrink and the screen's edges
local MIN_SCALE = 0.5 -- Smaller than this, a panel would be too hard to read and use
local DIM = 0.6 -- The backdrop's transparency while a popover is open

--- How much a panel of that size is scaled to fit on the screen: at most 1, and at least MIN_SCALE
local function fitScale(size: Vector2, screen: Vector2): number
	if screen.X <= 0 or screen.Y <= 0 then
		return 1
	end
	local fit = math.min(1, (screen.X - MARGIN * 2) / size.X, (screen.Y - MARGIN * 2) / size.Y)
	return math.max(MIN_SCALE, fit)
end

--[[
	A panel in front of everything else, with a title bar to drag it by, and Apply, Cancel and Reset buttons
	when OnApply is given. It dims what's behind it, and shrinks to fit small screens.
	options: Title, Size, OnApply, OnReset?, Build(scope, body)
]]
export type Options = {
	Title: string,
	Size: Vector2, -- Of the body, where Build puts the popover's contents
	OnApply: (() -> ())?,
	OnReset: (() -> ())?,
	Build: (scope: Scope.Scope, body: Frame) -> (),
	Name: string?,
}

return function(parentScope: Scope.Scope, overlay: ScreenGui, options: Options)
	local scope = parentScope:Child()
	local size = options.Size + Vector2.new(0, HEADER + if options.OnApply then FOOTER else 8)
	local screen = overlay.AbsoluteSize
	local fit = fitScale(size, screen)

	local blocker = New(scope, "TextButton", {
		Name = options.Name or "Popover",
		BackgroundColor3 = Color3.new(),
		BackgroundTransparency = 1,
		Modal = true, -- Frees the mouse in first person and shift lock
		Size = UDim2.fromScale(1, 1),
		Parent = overlay,
	})
	-- Placed by its center, and scaled down when the panel doesn't fit the screen
	local holder = New(scope, "Frame", {
		Name = "Holder",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size.X, size.Y),
		Parent = blocker,
	})
	local fitter = New(scope, "UIScale", { Scale = fit, Parent = holder })
	local panel = New(scope, "TextButton", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Parent = holder,
	})
	Corner(scope, panel, "Large", "Border")
	Theme.glass(scope, panel, "Surface")
	local scale = New(scope, "UIScale", { Parent = panel })
	Motion.to(blocker, Motion.Normal, { BackgroundTransparency = DIM })
	Motion.popIn(scale)

	--- Returns the holder's position for a center. The title bar stays on the screen, and a panel taller
	--- than the screen can be moved up until its bottom shows.
	local function place(center: Vector2): UDim2
		local scaled = size * fit
		local left = math.clamp(center.X - scaled.X / 2, 40 - scaled.X, screen.X - 40)
		local top = math.clamp(
			center.Y - scaled.Y / 2,
			math.min(0, screen.Y - scaled.Y),
			math.max(0, screen.Y - HEADER * fit)
		)
		return UDim2.fromOffset(left + scaled.X / 2, top + scaled.Y / 2)
	end
	--- Returns the holder's position in the middle of the screen. A panel taller than the screen starts at
	--- the top instead, so its title bar shows.
	local function centered(): UDim2
		return place(Vector2.new(screen.X / 2, math.max(screen.Y, size.Y * fit) / 2))
	end
	holder.Position = centered()
	-- Fits again and goes back to the center when the screen changes size, like when a phone is turned
	scope:Connect(overlay:GetPropertyChangedSignal("AbsoluteSize"), function()
		screen = overlay.AbsoluteSize
		fit = fitScale(size, screen)
		fitter.Scale = fit
		holder.Position = centered()
	end)

	local closing = false
	local function close()
		if not closing then
			closing = true
			Motion.to(scale, Motion.Fast, { Scale = 0.96 })
			Motion.to(blocker, Motion.Fast, { BackgroundTransparency = 1 }, function()
				scope:Destroy()
			end)
		end
	end

	local header = New(scope, "TextButton", {
		Name = "TitleBar",
		Size = UDim2.new(1, 0, 0, HEADER),
		Parent = panel,
		On = {
			InputBegan = function(input: InputObject)
				if Input.isPrimary(input) then
					local start = holder.Position
					Input.drag(scope, input, function(_, delta: Vector2)
						holder.Position = place(Vector2.new(start.X.Offset + delta.X, start.Y.Offset + delta.Y))
					end)
				end
			end,
		},
	})
	Label(scope, {
		Name = "Title",
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 1, 0),
		Text = options.Title,
		Parent = header,
	})
	local body = New(scope, "Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(0, HEADER),
		Size = UDim2.fromOffset(options.Size.X, options.Size.Y),
		Parent = panel,
	})

	local onApply = options.OnApply
	if onApply then
		local function button(text: string, x: number, anchor: number, variant: string, onActivated: () -> ())
			Button(scope, {
				Variant = variant,
				OnActivated = function()
					if not closing then
						onActivated()
					end
				end,
				Props = {
					Name = `{text}Button`,
					AnchorPoint = Vector2.new(anchor, 1),
					Position = UDim2.new(anchor, x, 1, -12),
					Text = text,
					Parent = panel,
				},
			})
		end
		button("Apply", -14, 1, "Primary", function()
			onApply()
			close()
		end)
		button("Cancel", -102, 1, "Secondary", close)
		local onReset = options.OnReset
		if onReset then
			button("Reset", 14, 0, "Secondary", onReset)
		end
	end
	options.Build(scope, body)
end
