--!strict
--[[
	Resizes a floating window from any of its edges and corners. Each edge has a thin area across it, and each
	corner a square one, above the window's contents. Hovering or dragging one lights up the edges it moves.
	The moving edges line up like a dragged window's.
]]

local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Parent.Geometry)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Metrics = require(script.Parent.Metrics)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Parent.Theme)
local Types = require(script.Parent.Types)

local RESIZER = if Metrics.TOUCH then 28 else 16 -- The corners a window resizes from
local RESIZE_EDGE = if Metrics.TOUCH then 16 else 8 -- How wide the areas along its edges are, half of them outside it
local BAR_INSET = 12 -- Where the lit edges start and end, clear of the rounded corners

--- workspace is the Workspace the window is on
return function(scope: any, workspace: any, window: Types.Window)
	local resizer = New(scope, "Frame", {
		Name = "Resizer",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = window.Frame,
	})
	local bars = {}
	for _, edge in { "Left", "Right", "Top", "Bottom" } do
		local across = edge == "Left" or edge == "Right"
		bars[edge] = New(scope, "Frame", {
			Name = edge .. "Edge",
			AnchorPoint = Vector2.new(if edge == "Right" then 1 else 0, if edge == "Bottom" then 1 else 0),
			BackgroundColor3 = Theme.color("Accent"),
			BackgroundTransparency = 1,
			Position = if across
				then UDim2.new(if edge == "Right" then 1 else 0, 0, 0, BAR_INSET)
				else UDim2.new(0, BAR_INSET, if edge == "Bottom" then 1 else 0, 0),
			Size = if across then UDim2.new(0, 2, 1, -2 * BAR_INSET) else UDim2.new(1, -2 * BAR_INSET, 0, 2),
			Parent = resizer,
		})
		Corner(scope, bars[edge], "Full")
	end
	local lit: { [any]: { string }? } = {} -- [handle] = the edges it lights, while it's hovered or dragged
	local function light()
		local wanted: { [string]: boolean } = {}
		for _, edges in lit :: { [any]: { string } } do
			for _, edge in edges do
				wanted[edge] = true
			end
		end
		for edge, bar in bars do
			Motion.to(bar, Motion.Fast, { BackgroundTransparency = if wanted[edge] then 0.1 else 1 })
		end
	end
	local function handle(direction: Vector2)
		local edges: { string } = {}
		if direction.X ~= 0 then
			table.insert(edges, if direction.X < 0 then "Left" else "Right")
		end
		if direction.Y ~= 0 then
			table.insert(edges, if direction.Y < 0 then "Top" else "Bottom")
		end
		local isCorner = #edges == 2
		local thickness = if isCorner then RESIZER else RESIZE_EDGE
		-- Corners and the ends of edges are where the window is; edges reach halfway outside it
		local function along(axis: number)
			if axis < 0 then
				return 0, -thickness / 2
			elseif axis > 0 then
				return 1, -thickness / 2
			end
			return 0, RESIZER / 2
		end
		local xScale, xOffset = along(direction.X)
		local yScale, yOffset = along(direction.Y)
		local button = New(scope, "TextButton", {
			Name = "Resize" .. (edges[2] or "") .. edges[1],
			Position = UDim2.new(xScale, math.round(xOffset), yScale, math.round(yOffset)),
			Size = UDim2.new(
				if direction.X == 0 then 1 else 0,
				if direction.X == 0 then -RESIZER else thickness,
				if direction.Y == 0 then 1 else 0,
				if direction.Y == 0 then -RESIZER else thickness
			),
			ZIndex = if isCorner then 6 else 5,
			Parent = resizer,
		})
		local dragging, hovering = false, false
		local function update()
			lit[button] = if dragging or hovering then edges else nil
			light()
		end
		scope:Connect(button.MouseEnter, function()
			hovering = true
			update()
		end)
		scope:Connect(button.MouseLeave, function()
			hovering = false
			update()
		end)
		scope:Connect(button.InputBegan, function(input)
			if not Input.isPrimary(input) then
				return
			end
			workspace:Focus(window)
			-- From the size it's shown at, which is smaller than FloatSize on a small screen
			local initialSize = workspace:FloatSize(window)
			local initialPosition = window.FloatPosition or Vector2.new(0, 0)
			dragging = true
			update()
			Input.drag(scope, input, function(_, delta)
				local screen = workspace:Screen()
				local boxes, top = workspace:SnapTargets(window, initialPosition, initialSize)
				local position, size, guides = Geometry.resizeBox(
					initialPosition,
					initialSize,
					direction,
					Vector2.new(delta.X, delta.Y),
					Vector2.new(Geometry.MIN_WIDTH, Geometry.MIN_HEIGHT),
					screen,
					boxes,
					Metrics.SNAP_EDGES,
					top
				)
				window.FloatSize = Geometry.floatSize(size, screen)
				workspace:Fit(window, position)
				workspace.Hints:ShowGuides(guides)
			end, function()
				dragging = false
				update()
				workspace.Hints:ShowGuides(nil)
			end)
		end)
		return button
	end
	for _, x in { -1, 0, 1 } do
		for _, y in { -1, 0, 1 } do
			if x ~= 0 or y ~= 0 then
				handle(Vector2.new(x, y))
			end
		end
	end
	-- The grip in the bottom right corner, to show it resizes
	New(scope, "Frame", {
		Name = "ResizeGrip",
		AnchorPoint = Vector2.new(1, 1),
		BackgroundColor3 = Theme.color("TextDisabled"),
		BackgroundTransparency = 0,
		Position = UDim2.new(1, -4, 1, -4),
		Size = UDim2.fromOffset(6, 6),
		Parent = resizer,
	})
	-- Docked windows resize with their side's grips
	scope:Add(window.Docked:observe(function(side)
		resizer.Visible = side == nil
	end))
end
