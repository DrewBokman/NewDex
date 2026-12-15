local Corner = require(script.Parent.Parent.Components.Corner)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local TITLE_HEIGHT = 30
local GRIP = 6
local SNAP = 24
local MIN_WIDTH = 220
local MIN_HEIGHT = 120

local Workspace = {}
Workspace.__index = Workspace

function Workspace.new(scope, gui: ScreenGui)
	local self = setmetatable({
		_scope = scope,
		_gui = gui,
		_order = 10,
		_sides = {
			Left = { Windows = {}, Width = 320, Hidden = State.value(false), Grips = scope:Child() },
			Right = { Windows = {}, Width = 340, Hidden = State.value(false), Grips = scope:Child() },
		},
	}, Workspace)

	self._preview = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0.8,
		Visible = false,
		ZIndex = 5,
		Parent = gui,
	})
	for name in self._sides do
		self:_createTab(name)
	end
	scope:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		self:_layout()
	end)
	self:_layout()
	return self
end

-- The tab at the edge of the screen which hides a side
function Workspace:_createTab(name)
	local scope, side = self._scope, self._sides[name]
	local isLeft = name == "Left"
	local tab = New(scope, "TextButton", {
		Font = Theme.FontBold,
		Size = UDim2.fromOffset(16, 48),
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		ZIndex = 9,
		Parent = self._gui,
		On = {
			Activated = function()
				side.Hidden:set(not side.Hidden:get())
			end,
		},
	})
	Corner(scope, tab, "Small")
	Interaction(scope, tab, { Base = "SurfaceRaised" })
	side.Tab = tab
	scope:Add(side.Hidden:observe(function(hidden)
		tab.Text = if hidden == isLeft then "›" else "‹"
		self:_layout(true)
	end))
end

function Workspace:_screen(): Vector2
	local size = self._gui.AbsoluteSize
	return Vector2.new(math.max(size.X, 1), math.max(size.Y, 1))
end

function Workspace:_limit(side): number
	return math.max(MIN_WIDTH, math.min(side.Width, self:_screen().X * 0.6))
end

-- Don't animate while dragging
local function place(object, animate, properties, onDone)
	if animate then
		Motion.to(object, Motion.Slow, properties, onDone)
	else
		Motion.set(object, properties)
		if onDone then
			onDone()
		end
	end
end

function Workspace:_layout(animate: boolean?)
	local screen = self:_screen()
	for name, side in self._sides do
		if not side.Tab then
			continue
		end
		local isLeft, hidden = name == "Left", side.Hidden:get()
		local width = self:_limit(side)
		local x = if isLeft then 0 else screen.X - width
		local shownX = if not hidden then x elseif isLeft then -width else screen.X

		local total = 0
		for _, window in side.Windows do
			total += window.Weight
		end
		local y = 0
		for index, window in side.Windows do
			local height = if index == #side.Windows
				then screen.Y - y
				else math.round(screen.Y * window.Weight / total)
			local frame = window.Frame
			frame.ZIndex = 2
			if not hidden then
				frame.Visible = true
			end
			place(frame, animate, {
				Position = UDim2.fromOffset(shownX, y),
				Size = UDim2.fromOffset(width, height),
			}, function()
				if hidden then
					frame.Visible = false
				end
			end)
			window.Area = { Y = y, Height = height }
			y += height
		end

		local edge = if hidden then 0 else width
		side.Tab.Visible = #side.Windows > 0
		side.Tab.AnchorPoint = Vector2.new(if isLeft then 0 else 1, 0.5)
		place(side.Tab, animate, {
			Position = UDim2.new(if isLeft then 0 else 1, if isLeft then edge else -edge, 0.5, 0),
		})
		self:_placeGrips(side, isLeft, x, width)
	end
end

-- Only recreates grips if the window count changed
function Workspace:_placeGrips(side, isLeft, x, width)
	local count = #side.Windows
	if side.GripCount ~= count then
		side.GripCount = count
		side.Grips:Clear()
		side.Edge, side.Splits = nil, {}
		if count == 0 then
			return
		end
		side.Edge = self:_grip(side.Grips, function(start)
			local initial = self:_limit(side)
			return function(delta)
				side.Width = math.max(MIN_WIDTH, initial + (if isLeft then delta.X else -delta.X))
			end
		end)
		for index = 1, count - 1 do
			side.Splits[index] = self:_grip(side.Grips, function()
				local above, below = side.Windows[index], side.Windows[index + 1]
				local top, bottom = above.Area.Height, below.Area.Height
				local weight = above.Weight + below.Weight
				return function(delta)
					local height = math.clamp(top + delta.Y, MIN_HEIGHT, math.max(MIN_HEIGHT, top + bottom - MIN_HEIGHT))
					above.Weight = weight * height / (top + bottom)
					below.Weight = weight - above.Weight
				end
			end)
		end
	end
	if not side.Edge then
		return
	end

	local visible = not side.Hidden:get()
	side.Edge.Visible = visible
	side.Edge.Position = UDim2.fromOffset(if isLeft then width - GRIP / 2 else x - GRIP / 2, 0)
	side.Edge.Size = UDim2.new(0, GRIP, 1, 0)
	for index, grip in side.Splits do
		local area = side.Windows[index].Area
		grip.Visible = visible
		grip.Position = UDim2.fromOffset(x, area.Y + area.Height - GRIP / 2)
		grip.Size = UDim2.fromOffset(width, GRIP)
	end
end

-- begin() returns a function that gets the drag delta
function Workspace:_grip(scope, begin)
	local grip
	grip = New(scope, "TextButton", {
		ZIndex = 8,
		Parent = self._gui,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					local move = begin()
					Input.drag(self._scope, input, function(_, delta)
						move(delta)
						self:_layout()
					end)
				end
			end,
		},
	})
	local highlight = New(scope, "Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.color("Accent"),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -4, 1, 0),
		Parent = grip,
	})
	scope:Connect(grip.MouseEnter, function()
		local vertical = grip.AbsoluteSize.Y > grip.AbsoluteSize.X
		highlight.Size = if vertical then UDim2.new(0, 2, 1, 0) else UDim2.new(1, 0, 0, 2)
		highlight.BackgroundTransparency = 0.3
	end)
	scope:Connect(grip.MouseLeave, function()
		highlight.BackgroundTransparency = 1
	end)
	return grip
end

function Workspace:_undock(window)
	for _, side in self._sides do
		local index = table.find(side.Windows, window)
		if index then
			table.remove(side.Windows, index)
		end
	end
	window.Docked:set(nil)
end

function Workspace:_dock(window, name, index: number?)
	self:_undock(window)
	local side = self._sides[name]
	window.Docked:set(name)
	window.Home = name
	table.insert(side.Windows, math.min(index or #side.Windows + 1, #side.Windows + 1), window)
	Motion.set(window.Scale, { Scale = 1 })
	self:_layout(true)
end

function Workspace:_float(window, position: Vector2, animate: boolean?)
	local wasDocked = window.Docked:get() ~= nil
	self:_undock(window)
	local size, screen = window.FloatSize, self:_screen()
	place(window.Frame, animate, {
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.fromOffset(
			math.clamp(position.X, 60 - size.X, math.max(0, screen.X - 60)),
			math.clamp(position.Y, 0, math.max(0, screen.Y - TITLE_HEIGHT))
		),
	})
	window.Frame.Visible = true
	self:_focus(window)
	if wasDocked then
		self:_layout(true)
	end
end

function Workspace:_focus(window)
	if not window.Docked:get() then
		self._order += 1
		window.Frame.ZIndex = self._order
	end
end

-- Returns side, index, position and size, or nil if it wouldn't dock
function Workspace:_dropTarget(position)
	local screen = self:_screen()
	local name = (position.X <= SNAP and "Left") or (position.X >= screen.X - SNAP and "Right") or nil
	if not name then
		return nil
	end
	local side = self._sides[name]
	local index = 1
	for _, window in side.Windows do
		if position.Y > window.Frame.AbsolutePosition.Y + window.Frame.AbsoluteSize.Y / 2 then
			index += 1
		end
	end
	local width = self:_limit(side)
	local height = screen.Y / (#side.Windows + 1)
	return name, index, UDim2.fromOffset(if name == "Left" then 0 else screen.X - width, (index - 1) * height),
		UDim2.fromOffset(width, height)
end

function Workspace:_drag(window, input)
	if not window.Open:get() then
		return -- Closing
	end
	local start = window.Frame.AbsolutePosition
	local moved = false
	Input.drag(self._scope, input, function(position, delta)
		if not window.Open:get() or (not moved and delta.Magnitude < 6) then
			return
		end
		if not moved and window.Docked:get() then
			-- Keep the mouse on the title bar, the floating size may be narrower
			local offset = math.min(position.X - start.X, window.FloatSize.X - 80)
			start = Vector2.new(position.X - delta.X - offset, start.Y)
		end
		moved = true
		self:_float(window, start + Vector2.new(delta.X, delta.Y))

		local name, _, targetPosition, targetSize = self:_dropTarget(position)
		if name then
			-- Appears in place, but moves between places
			place(self._preview, self._preview.Visible, { Position = targetPosition, Size = targetSize })
		end
		self._preview.Visible = name ~= nil
	end, function(position)
		self._preview.Visible = false
		local name, index = self:_dropTarget(position)
		if moved and name and window.Open:get() then
			self:_dock(window, name, index)
			self._sides[name].Hidden:set(false)
		end
	end)
end

--- options: Title, Size, Dock ("Left" or "Right"), Build(scope, content)
function Workspace:AddWindow(options)
	local scope = self._scope
	local window = {
		Open = State.value(false),
		Docked = State.value(nil),
		FloatSize = options.Size or Vector2.new(320, 400),
		Home = options.Dock,
		Weight = 1,
	}

	window.Frame = New(scope, "TextButton", {
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Visible = false,
		Parent = self._gui,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					self:_focus(window)
				end
			end,
		},
	})
	Theme.glass(scope, window.Frame, "Surface")
	window.Scale = New(scope, "UIScale", { Parent = window.Frame })
	local corner = New(scope, "UICorner", { Parent = window.Frame })
	New(scope, "UIStroke", { Color = Theme.color("Border"), Parent = window.Frame })

	local title = New(scope, "TextButton", {
		Size = UDim2.new(1, 0, 0, TITLE_HEIGHT),
		Parent = window.Frame,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					self:_focus(window)
					self:_drag(window, input)
				end
			end,
		},
	})
	Label(scope, {
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -72, 1, 0),
		Text = options.Title,
		Parent = title,
	})
	local function titleButton(text, offset, onActivated)
		local button = New(scope, "TextButton", {
			Font = Theme.FontBold,
			Position = UDim2.new(1, offset, 0, 4),
			Size = UDim2.fromOffset(22, 22),
			Text = text,
			TextColor3 = Theme.color("TextMuted"),
			TextSize = Theme.Text.Title,
			Parent = title,
			On = { Activated = onActivated },
		})
		Corner(scope, button, "Small")
		Interaction(scope, button)
		return button
	end
	titleButton("×", -27, function()
		window.Open:set(false)
	end)
	local dockButton = titleButton("", -51, function()
		if not window.Open:get() then
			return -- Closing
		elseif window.Docked:get() then
			self:_float(window, (self:_screen() - window.FloatSize) / 2, true)
		else
			self:_dock(window, window.Home or "Right")
		end
	end)

	local content = New(scope, "Frame", {
		ClipsDescendants = true,
		Position = UDim2.fromOffset(0, TITLE_HEIGHT),
		Size = UDim2.new(1, 0, 1, -TITLE_HEIGHT),
		Parent = window.Frame,
	})
	local resizer = New(scope, "TextButton", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(16, 16),
		ZIndex = 5,
		Parent = window.Frame,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					local initial = window.FloatSize
					Input.drag(scope, input, function(_, delta)
						window.FloatSize = Vector2.new(
							math.max(MIN_WIDTH, initial.X + delta.X),
							math.max(MIN_HEIGHT, initial.Y + delta.Y)
						)
						window.Frame.Size = UDim2.fromOffset(window.FloatSize.X, window.FloatSize.Y)
					end)
				end
			end,
		},
	})

	New(scope, "Frame", {
		AnchorPoint = Vector2.new(1, 1),
		BackgroundColor3 = Theme.color("TextDisabled"),
		BackgroundTransparency = 0,
		Position = UDim2.new(1, -4, 1, -4),
		Size = UDim2.fromOffset(6, 6),
		Parent = resizer,
	})
	scope:Add(window.Docked:observe(function(side)
		corner.CornerRadius = if side then UDim.new() else Theme.Radius.Large
		resizer.Visible = side == nil
		dockButton.Text = if side then "‹›" else "»"
	end))
	scope:Add(window.Open:onChange(function(open)
		Motion.stop(window.Frame)
		if open and window.Home and not window.WasFloating then
			-- Slides in from its edge
			local side = self._sides[window.Home]
			local width = self:_limit(side)
			window.Frame.Size = UDim2.fromOffset(width, self:_screen().Y / (#side.Windows + 1))
			window.Frame.Position = UDim2.fromOffset(
				if window.Home == "Left" then -width else self:_screen().X,
				self:_screen().Y * #side.Windows / (#side.Windows + 1)
			)
			self:_dock(window, window.Home)
			self._sides[window.Home].Hidden:set(false)
		elseif open then
			local position = window.LastPosition or (self:_screen() - window.FloatSize) / 2
			self:_float(window, position)
			Motion.popIn(window.Scale)
		else
			window.WasFloating = window.Docked:get() == nil
			window.LastPosition = window.Frame.AbsolutePosition
			self:_undock(window)
			local frame = window.Frame
			local function hide()
				frame.Visible = false
				window.Scale.Scale = 1
			end
			if window.WasFloating then
				Motion.to(window.Scale, Motion.Fast, { Scale = 0.94 }, hide)
			else
				local isLeft = window.Home == "Left"
				local x = if isLeft then -frame.AbsoluteSize.X else self:_screen().X
				place(frame, true, { Position = UDim2.fromOffset(x, frame.Position.Y.Offset) }, hide)
			end
			self:_layout(true)
		end
	end))

	options.Build(scope, content)
	return window
end

return Workspace
