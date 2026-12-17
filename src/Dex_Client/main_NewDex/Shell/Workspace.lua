local UserInputService = game:GetService("UserInputService")

local Corner = require(script.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Geometry)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

-- Fingers need bigger targets: on touch screens grips, buttons and tabs are larger, their visible parts stay thin
local TOUCH = UserInputService.TouchEnabled
local TITLE_HEIGHT = 30
local BUTTON = if TOUCH then 30 else 22 -- The title bar's buttons
local BUTTONS_WIDTH = 2 * BUTTON + 7 -- From the right of the title bar to the left of its buttons
local GRIP = if TOUCH then 20 else 8
local RESIZER = if TOUCH then 28 else 16
local TAB = if TOUCH then Vector2.new(24, 56) else Vector2.new(16, 48)
local SNAP = 24
local ENTER_STAGGER = 0.12 -- Seconds between windows coming in as Dex starts
local MIN_WIDTH, MIN_HEIGHT = Geometry.MIN_WIDTH, Geometry.MIN_HEIGHT

local Workspace = {}
Workspace.__index = Workspace

--- Lays out windows on gui: docked on its left and right sides, or floating
function Workspace.new(scope, gui: ScreenGui)
	local self = setmetatable({
		_scope = scope,
		_gui = gui,
		_order = 10,
		_recent = "Right", -- The side last docked to, shown or resized. It keeps its width when space is short.
		_windows = {},
		_sides = {
			Left = { Windows = {}, Width = 320, Hidden = State.value(false), Grips = scope:Child() },
			Right = { Windows = {}, Width = 340, Hidden = State.value(false), Grips = scope:Child() },
		},
	}, Workspace)

	-- Roblox only frees the mouse in first person and shift lock while a visible button is Modal. This one
	-- is visible while a window can be seen (see _updateModal).
	self._modal = New(scope, "TextButton", { Modal = true, Size = UDim2.new(), Visible = false, Parent = gui })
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
		self:_giveBack()
		self:_makeRoom(self._recent)
		self:_layout()
		-- Floating windows come back onto a screen that got smaller
		for _, window in self._windows do
			if window.Open:get() and not window.Docked:get() and window.FloatPosition then
				self:_fit(window, window.FloatPosition)
			end
		end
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
		Size = UDim2.fromOffset(TAB.X, TAB.Y),
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Title,
		ZIndex = 9,
		Parent = self._gui,
		On = {
			Activated = function()
				if side.Hidden:get() then
					side.Hidden:set(false)
					self:_makeRoom(name)
				else
					side.Hidden:set(true)
				end
			end,
		},
	})
	Corner(scope, tab, "Small")
	Interaction(scope, tab, { Base = "SurfaceRaised" })
	side.Tab = tab
	scope:Add(side.Hidden:observe(function(hidden)
		if not hidden then
			side.MadeRoom = nil
		end
		tab.Text = if hidden == isLeft then "›" else "‹"
		self:_layout(true)
		self:_updateModal()
	end))
end

--- Frees the mouse while any window is open where it can be seen: floating, or docked on a side that isn't
--- hidden
function Workspace:_updateModal()
	local shown = false
	for _, window in self._windows do
		local docked = window.Docked:get()
		if window.Open:get() and not (docked and self._sides[docked].Hidden:get()) then
			shown = true
			break
		end
	end
	self._modal.Visible = shown
end

function Workspace:_screen(): Vector2
	local size = self._gui.AbsoluteSize
	return Vector2.new(math.max(size.X, 1), math.max(size.Y, 1))
end

-- The width of each side, as { Left, Right }. A side counts as shown if it has windows and isn't
-- hidden, or if it's adding, the side a window is about to be docked on.
function Workspace:_widths(adding: string?)
	local sides = {}
	for name, side in self._sides do
		sides[name] = { Width = side.Width, Shown = name == adding or (#side.Windows > 0 and not side.Hidden:get()) }
	end
	return Geometry.sideWidths(sides, self:_screen().X, adding or self._recent)
end

-- Remembers the side that was just used, so it keeps its width, and hides the other side if the
-- screen is too narrow for both
function Workspace:_makeRoom(name: string)
	self._recent = name
	local function isShown(side)
		return #side.Windows > 0 and not side.Hidden:get()
	end
	local side, other = self._sides[name], self._sides[if name == "Left" then "Right" else "Left"]
	if isShown(side) and isShown(other) and not Geometry.fitsBothSides(self:_screen().X) then
		other.Hidden:set(true)
		other.MadeRoom = true
	end
end

-- Shows a side again that was hidden only to make room for the other one, once the other side has no
-- windows or the screen is wide enough for both
function Workspace:_giveBack()
	local fits = Geometry.fitsBothSides(self:_screen().X)
	for name, side in self._sides do
		local other = self._sides[if name == "Left" then "Right" else "Left"]
		if side.MadeRoom and side.Hidden:get() and (fits or #other.Windows == 0) then
			side.Hidden:set(false)
		end
	end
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

-- Places the docked windows, the side tabs and the grips
function Workspace:_layout(animate: boolean?)
	local screen = self:_screen()
	local widths = self:_widths()
	for name, side in self._sides do
		if not side.Tab then
			continue
		end
		local isLeft, hidden = name == "Left", side.Hidden:get()
		local width = widths[name]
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
		self:_placeGrips(name, side, x, width)
	end
end

-- Only recreates grips if the window count changed
function Workspace:_placeGrips(name, side, x, width)
	local isLeft = name == "Left"
	local count = #side.Windows
	if side.GripCount ~= count then
		side.GripCount = count
		side.Grips:Clear()
		side.Edge, side.Splits = nil, {}
		if count == 0 then
			return
		end
		side.Edge = self:_grip(side.Grips, true, if isLeft then 0 else 1, function()
			self._recent = name
			local initial = self:_widths()[name]
			return function(delta)
				side.Width = math.max(MIN_WIDTH, initial + (if isLeft then delta.X else -delta.X))
			end
		end)
		for index = 1, count - 1 do
			side.Splits[index] = self:_grip(side.Grips, false, 0.5, function()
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
	-- Outside the side, so it doesn't cover the windows' scrollbars
	side.Edge.Position = UDim2.fromOffset(if isLeft then width else x - GRIP, 0)
	side.Edge.Size = UDim2.new(0, GRIP, 1, 0)
	for index, grip in side.Splits do
		local area = side.Windows[index].Area
		grip.Visible = visible
		grip.Position = UDim2.fromOffset(x, area.Y + area.Height - GRIP / 2)
		-- Stops before the buttons in the title bar of the window below
		grip.Size = UDim2.fromOffset(math.max(0, width - BUTTONS_WIDTH), GRIP)
	end
end

-- A grip that resizes when it's dragged: begin() returns a function that gets the drag delta.
-- Vertical grips run down the screen, and align (0 to 1) is where the thin highlight sits across it.
function Workspace:_grip(scope, vertical: boolean, align: number, begin)
	local hovered, dragging = false, false
	local highlight
	local function update()
		-- Touch screens have no hover, so their grips always show faintly
		highlight.BackgroundTransparency = if hovered or dragging then 0.3 elseif TOUCH then 0.75 else 1
	end
	local grip = New(scope, "TextButton", {
		ZIndex = 8,
		Parent = self._gui,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					local move = begin()
					dragging = true
					update()
					Input.drag(self._scope, input, function(_, delta)
						move(delta)
						self:_layout()
					end, function()
						dragging = false
						update()
					end)
				end
			end,
			MouseEnter = function()
				hovered = true
				update()
			end,
			MouseLeave = function()
				hovered = false
				update()
			end,
		},
	})
	highlight = New(scope, "Frame", {
		AnchorPoint = if vertical then Vector2.new(align, 0) else Vector2.new(0, align),
		BackgroundColor3 = Theme.color("Accent"),
		Position = if vertical then UDim2.fromScale(align, 0) else UDim2.fromScale(0, align),
		Size = if vertical then UDim2.new(0, 2, 1, 0) else UDim2.new(1, 0, 0, 2),
		Parent = grip,
	})
	update()
	return grip
end

-- Takes a window off the side it's docked on, if any
function Workspace:_undock(window)
	for _, side in self._sides do
		local index = table.find(side.Windows, window)
		if index then
			table.remove(side.Windows, index)
			self:_giveBack()
		end
	end
	window.Docked:set(nil)
end

-- Docks a window on a side, at index or at the bottom, and shows that side. Animates unless animate is false.
function Workspace:_dock(window, name, index: number?, animate: boolean?)
	self:_undock(window)
	local side = self._sides[name]
	window.Docked:set(name)
	window.Home = name
	table.insert(side.Windows, math.min(index or #side.Windows + 1, #side.Windows + 1), window)
	Motion.set(window.Scale, { Scale = 1 })
	side.Hidden:set(false)
	self:_makeRoom(name)
	self:_layout(animate ~= false)
end

-- The size a floating window is shown at on this screen
function Workspace:_floatSize(window): Vector2
	return Geometry.floatSize(window.FloatSize, self:_screen())
end

-- Sizes and places a floating window so that it fits the screen, without bringing it to the front
function Workspace:_fit(window, position: Vector2, animate: boolean?)
	local screen = self:_screen()
	local size = Geometry.floatSize(window.FloatSize, screen)
	position = Geometry.floatPosition(position, size, screen, TITLE_HEIGHT)
	window.FloatPosition = position
	place(window.Frame, animate, {
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.fromOffset(position.X, position.Y),
	})
end

-- Undocks a window if needed and shows it floating at position, in front of the others
function Workspace:_float(window, position: Vector2, animate: boolean?)
	local wasDocked = window.Docked:get() ~= nil
	self:_undock(window)
	self:_fit(window, position, animate)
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
	local width = self:_widths(name)[name]
	local height = screen.Y / (#side.Windows + 1)
	return name, index, UDim2.fromOffset(if name == "Left" then 0 else screen.X - width, (index - 1) * height),
		UDim2.fromOffset(width, height)
end

-- Moves a window with the pointer from its title bar, and docks it if it's dropped at an edge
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
			local offset = math.min(position.X - start.X, self:_floatSize(window).X - 80)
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
		end
	end)
end

--- Opens a window, or brings it into view if it's open: shows the side it's docked on, or puts it in
--- front of the other windows and moves it fully onto the screen
function Workspace:Show(window)
	if not window.Open:get() then
		window.Open:set(true)
		return
	end
	local docked = window.Docked:get()
	if docked then
		self._sides[docked].Hidden:set(false)
		self:_makeRoom(docked)
	else
		local screen, size = self:_screen(), self:_floatSize(window)
		local position = window.FloatPosition or (screen - size) / 2
		self:_fit(window, Geometry.onScreen(position, size, screen), true)
		self:_focus(window)
	end
end

--- True if a window is open and can be seen: docked on a side that isn't hidden, or floating fully on
--- the screen with no floating window in front of it covering any of it
function Workspace:IsShown(window): boolean
	if not window.Open:get() then
		return false
	end
	local docked = window.Docked:get()
	if docked then
		return not self._sides[docked].Hidden:get()
	end
	local position, size = window.FloatPosition, self:_floatSize(window)
	if position == nil or Geometry.onScreen(position, size, self:_screen()) ~= position then
		return false
	end
	for _, other in self._windows do
		local isInFront = other ~= window
			and other.Open:get()
			and not other.Docked:get()
			and other.FloatPosition ~= nil
			and other.Frame.ZIndex > window.Frame.ZIndex
		if isInFront and Geometry.overlaps(position, size, other.FloatPosition, self:_floatSize(other)) then
			return false
		end
	end
	return true
end

--[[
	Opens windows as Dex starts. Docked windows slide in from their edge one after another, after
	delay seconds, and floating ones settle in. The windows are laid out where they end up first, so
	none of them moves again when the next one arrives.
]]
function Workspace:Enter(windows, delay: number?)
	self._entering = true
	for _, window in windows do
		window.Open:set(true)
	end
	self._entering = false
	if not Motion.isActive() then
		return
	end

	local screen = self:_screen()
	local wait = delay or 0
	local tabs = {}
	for _, window in windows do
		local info = Motion.delayed(Motion.Enter, wait)
		local frame, side = window.Frame, window.Docked:get()
		if side then
			local target = frame.Position
			local x = if side == "Left" then -frame.Size.X.Offset else screen.X
			Motion.set(frame, { Position = UDim2.fromOffset(x, target.Y.Offset) })
			Motion.to(frame, info, { Position = target })
			-- The side's tab comes out with its first window
			local tab = self._sides[side].Tab
			if tab and not tabs[tab] then
				tabs[tab] = true
				local tabTarget = tab.Position
				Motion.set(tab, { Position = UDim2.new(tabTarget.X.Scale, 0, 0.5, 0) })
				Motion.to(tab, info, { Position = tabTarget })
			end
		else
			Motion.set(window.Scale, { Scale = 0.9 })
			Motion.to(window.Scale, Motion.delayed(Motion.Settle, wait), { Scale = 1 })
		end
		wait += ENTER_STAGGER
	end
end

--- options: Title, Size, Dock ("Left" or "Right"), Build(scope, content). Returns the window: its Open
--- and Docked States, Show() which opens it or brings it into view, and IsShown() (see Workspace:IsShown).
function Workspace:AddWindow(options)
	local scope = self._scope
	local window = {
		Open = State.value(false),
		Docked = State.value(nil),
		FloatSize = options.Size or Vector2.new(320, 400),
		Home = options.Dock,
		Weight = 1,
	}
	window.Show = function()
		self:Show(window)
	end
	window.IsShown = function(): boolean
		return self:IsShown(window)
	end
	table.insert(self._windows, window)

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
		Size = UDim2.new(1, -21 - BUTTONS_WIDTH, 1, 0),
		Text = options.Title,
		Parent = title,
	})
	local function titleButton(text, offset, onActivated)
		local button = New(scope, "TextButton", {
			Font = Theme.FontBold,
			Position = UDim2.new(1, offset, 0, (TITLE_HEIGHT - BUTTON) / 2),
			Size = UDim2.fromOffset(BUTTON, BUTTON),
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
	titleButton("×", -5 - BUTTON, function()
		window.Open:set(false)
	end)
	local dockButton = titleButton("", -BUTTONS_WIDTH, function()
		if not window.Open:get() then
			return -- Closing
		elseif window.Docked:get() then
			self:_float(window, (self:_screen() - self:_floatSize(window)) / 2, true)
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
		Size = UDim2.fromOffset(RESIZER, RESIZER),
		ZIndex = 5,
		Parent = window.Frame,
		On = {
			InputBegan = function(input)
				if Input.isPrimary(input) then
					-- From the size it's shown at, which is smaller than FloatSize on a small screen
					local initial = self:_floatSize(window)
					Input.drag(scope, input, function(_, delta)
						local width = math.max(MIN_WIDTH, initial.X + delta.X)
						local height = math.max(MIN_HEIGHT, initial.Y + delta.Y)
						window.FloatSize = Geometry.floatSize(Vector2.new(width, height), self:_screen())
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
		self:_updateModal()
	end))
	scope:Add(window.Open:onChange(function(open)
		Motion.stop(window.Frame)
		if open and window.Home and not window.WasFloating then
			-- Slides in from its edge, into the place it had before it was closed
			local side, screen = self._sides[window.Home], self:_screen()
			local count = #side.Windows + 1
			local index = math.min(window.DockIndex or count, count)
			local width = self:_widths(window.Home)[window.Home]
			window.Frame.Size = UDim2.fromOffset(width, screen.Y / count)
			window.Frame.Position = UDim2.fromOffset(
				if window.Home == "Left" then -width else screen.X,
				screen.Y * (index - 1) / count
			)
			-- Workspace:Enter slides it in itself
			self:_dock(window, window.Home, index, not self._entering)
		elseif open then
			local position = window.LastPosition or (self:_screen() - self:_floatSize(window)) / 2
			self:_float(window, position)
			Motion.popIn(window.Scale)
		else
			local docked = window.Docked:get()
			window.WasFloating = docked == nil
			window.DockIndex = if docked then table.find(self._sides[docked].Windows, window) else nil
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
		self:_updateModal()
	end))

	options.Build(scope, content)
	return window
end

return Workspace
