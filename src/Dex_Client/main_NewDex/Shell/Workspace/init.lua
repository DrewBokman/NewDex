--[[
	Dex's windows: docked on the left and right of the screen, or floating. This decides where each window is
	and when it's shown. The parts it uses, beside it:

	  Frame    a window's background and title bar     Hints    where a dragged window docks, snap lines
	  Drag     moving a window by its title bar        Animate  moving and fading
	  Resizer  resizing a floating window              Screen   the space there is
	  Sides    the docked sides, their tabs and grips  Metrics  sizes they share
]]

local GuiService = game:GetService("GuiService")

local Animate = require(script.Animate)
local Drag = require(script.Drag)
local Frame = require(script.Frame)
local Geometry = require(script.Parent.Geometry)
local Hints = require(script.Hints)
local Input = require(script.Parent.Parent.Core.Input)
local Metrics = require(script.Metrics)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Resizer = require(script.Resizer)
local Screen = require(script.Screen)
local Sides = require(script.Sides)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Types = require(script.Types)

local ENTER_STAGGER = 0.12 -- Seconds between windows coming in as Dex starts

local Workspace = {}
Workspace.__index = Workspace

--- Lays out windows on gui: docked on its left and right sides, or floating
function Workspace.new(scope, gui: ScreenGui)
	local self = setmetatable({
		Scope = scope,
		Gui = gui,
		_order = 10, -- The ZIndex of the floating window in front
		_windows = {} :: { Types.Window },
		_entering = false,
	}, Workspace)

	-- Roblox only frees the mouse in first person and shift lock while a visible button is Modal. This one
	-- is visible while a window can be seen (see _updateModal).
	self._modal = New(scope, "TextButton", {
		Name = "ModalUnlock",
		Modal = true,
		Size = UDim2.new(),
		Visible = false,
		Parent = gui,
	})
	self.Hints = Hints.new(scope, gui)
	self.Sides = Sides.new(scope, gui, function()
		self:_updateModal()
	end)
	local function refit()
		self.Sides:Refit()
		-- Floating windows come back onto a screen that got smaller, and out from under Roblox's buttons
		for _, window in self._windows do
			if window.Open:get() and not window.Docked:get() and window.FloatPosition then
				self:Fit(window, window.FloatPosition)
			end
		end
	end
	scope:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), refit)
	-- Roblox's top bar buttons come and go, like the chat and the leaderboard
	pcall(function()
		scope:Connect(GuiService:GetPropertyChangedSignal("TopbarInset"), function()
			refit()
			self.Sides:Layout(true)
		end)
	end)
	self.Sides:Layout()
	return self
end

-- Frees the mouse while any window is open where it can be seen: floating, or docked on a side that isn't
-- hidden
function Workspace:_updateModal()
	local shown = false
	for _, window in self._windows do
		local docked = window.Docked:get()
		if window.Open:get() and not (docked and self.Sides:Get(docked).Hidden:get()) then
			shown = true
			break
		end
	end
	self._modal.Visible = shown
end

function Workspace:Screen(): Vector2
	return Screen.size(self.Gui)
end

--- The size a floating window is shown at on this screen
function Workspace:FloatSize(window: Types.Window): Vector2
	return Geometry.floatSize(window.FloatSize, self:Screen())
end

--- Sizes and places a floating window so that it fits the screen, without bringing it to the front
function Workspace:Fit(window: Types.Window, position: Vector2, animate: boolean?)
	local screen = self:Screen()
	local size = Geometry.floatSize(window.FloatSize, screen)
	position = Geometry.floatPosition(position, size, screen, Metrics.TITLE_HEIGHT)
	-- The title bar stays out from under Roblox's buttons
	local top = Geometry.clearTop(position.X, size.X, Screen.blocked(self.Gui))
	if position.Y < top then
		position = Vector2.new(position.X, top)
	end
	window.FloatPosition = position
	Animate.place(window.Frame, animate, {
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.fromOffset(position.X, position.Y),
	})
end

--- The other windows that can be seen, as boxes, and the line below Roblox's buttons: what a window at
--- position with size lines up with while it's dragged or resized
function Workspace:SnapTargets(dragged: Types.Window, position: Vector2, size: Vector2): ({ Geometry.Box }, number)
	local boxes: { Geometry.Box } = {}
	for _, window in self._windows do
		local docked = window.Docked:get()
		local shown = window.Open:get()
			and window.Frame.Visible
			and not (docked and self.Sides:Get(docked).Hidden:get())
		if window ~= dragged and shown then
			table.insert(boxes, {
				Position = Input.toOffset(self.Gui, window.Frame.AbsolutePosition),
				Size = window.Frame.AbsoluteSize,
			})
		end
	end
	return boxes, Geometry.clearTop(position.X, size.X, Screen.blocked(self.Gui))
end

function Workspace:Focus(window: Types.Window)
	if window.Fading then
		window.Fading() -- Pressed while it fades in: it can be dragged at once
	end
	if not window.Docked:get() then
		self._order += 1
		window.Frame.ZIndex = self._order
	end
end

-- Takes a window off the side it's docked on, if any
function Workspace:_undock(window: Types.Window)
	self.Sides:Remove(window)
	window.Docked:set(nil)
end

--- Docks a window on a side, at index or at the bottom, and shows that side. Animates unless animate is false.
function Workspace:Dock(window: Types.Window, name: string, index: number?, animate: boolean?)
	self:_undock(window)
	local side = self.Sides:Get(name)
	window.Docked:set(name)
	window.Home = name
	table.insert(side.Windows, math.min(index or #side.Windows + 1, #side.Windows + 1), window)
	Motion.set(window.Scale, { Scale = 1 })
	side.Hidden:set(false)
	self.Sides:MakeRoom(name)
	self.Sides:Layout(animate ~= false)
end

--- Undocks a window if needed and shows it floating at position, in front of the others
function Workspace:Float(window: Types.Window, position: Vector2, animate: boolean?)
	local wasDocked = window.Docked:get() ~= nil
	self:_undock(window)
	self:Fit(window, position, animate)
	window.Frame.Visible = true
	self:Focus(window)
	if wasDocked then
		self.Sides:Layout(true)
	end
end

--- Opens a window, or brings it into view if it's open: shows the side it's docked on, or puts it in
--- front of the other windows and moves it fully onto the screen
function Workspace:Show(window: Types.Window)
	if not window.Open:get() then
		window.Open:set(true)
		return
	end
	local docked = window.Docked:get()
	if docked then
		self.Sides:Get(docked).Hidden:set(false)
		self.Sides:MakeRoom(docked)
	else
		local screen, size = self:Screen(), self:FloatSize(window)
		local position = window.FloatPosition or (screen - size) / 2
		self:Fit(window, Geometry.onScreen(position, size, screen), true)
		self:Focus(window)
	end
end

--- True if a window is open and can be seen: docked on a side that isn't hidden, or floating fully on
--- the screen with no floating window in front of it covering any of it
function Workspace:IsShown(window: Types.Window): boolean
	if not window.Open:get() then
		return false
	end
	local docked = window.Docked:get()
	if docked then
		return not self.Sides:Get(docked).Hidden:get()
	end
	local position, size = window.FloatPosition, self:FloatSize(window)
	if position == nil or Geometry.onScreen(position, size, self:Screen()) ~= position then
		return false
	end
	for _, other in self._windows do
		local isInFront = other ~= window
			and other.Open:get()
			and not other.Docked:get()
			and other.FloatPosition ~= nil
			and other.Frame.ZIndex > window.Frame.ZIndex
		if isInFront and Geometry.overlaps(position, size, other.FloatPosition, self:FloatSize(other)) then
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
function Workspace:Enter(windows: { Types.Window }, delay: number?)
	self._entering = true
	for _, window in windows do
		window.Open:set(true)
	end
	self._entering = false
	if not Motion.isActive() then
		return
	end

	local screen = self:Screen()
	local wait = delay or 0
	local tabs: { string }, last = {}, nil
	for _, window in windows do
		local info = Motion.delayed(Motion.Enter, wait)
		local frame, side = window.Frame, window.Docked:get()
		if side then
			local target = frame.Position
			local x = if side == "Left" then -frame.Size.X.Offset else screen.X
			Motion.set(frame, { Position = UDim2.fromOffset(x, target.Y.Offset) })
			Motion.to(frame, info, { Position = target })
			if not table.find(tabs, side) then
				table.insert(tabs, side)
			end
		else
			Animate.fade(window, true, nil, wait)
		end
		last = wait
		wait += ENTER_STAGGER
	end

	-- Once every window is in, the sides' tabs slide out from behind them and fade in
	local after = (last or 0) + Motion.Enter.Time
	for _, name in tabs do
		self.Sides:EnterTab(name, after)
	end
end

function Workspace:_open(window: Types.Window)
	local home = window.Home
	if home and not window.WasFloating then
		-- Slides in from its edge, into the place it had before it was closed
		local side, screen = self.Sides:Get(home), self:Screen()
		local count = #side.Windows + 1
		local index = math.min(window.DockIndex or count, count)
		local width = self.Sides:Widths(home)[home]
		window.Frame.Size = UDim2.fromOffset(width, screen.Y / count)
		window.Frame.Position = UDim2.fromOffset(
			if home == "Left" then -width else screen.X,
			screen.Y * (index - 1) / count
		)
		-- Workspace:Enter slides it in itself
		self:Dock(window, home, index, not self._entering)
	else
		self:Float(window, window.LastPosition or (self:Screen() - self:FloatSize(window)) / 2)
		if not self._entering then
			Animate.fade(window, true) -- Workspace:Enter fades it in itself
		end
	end
end

-- Remembers where the window was, so it opens there again
function Workspace:_close(window: Types.Window)
	local docked = window.Docked:get()
	window.WasFloating = docked == nil
	window.DockIndex = if docked then table.find(self.Sides:Get(docked).Windows, window) else nil
	window.LastPosition = Input.toOffset(self.Gui, window.Frame.AbsolutePosition)
	self:_undock(window)
	local frame = window.Frame
	local function hide()
		frame.Visible = false
		window.Scale.Scale = 1
	end
	if window.WasFloating then
		Animate.fade(window, false, hide)
	else
		local isLeft = window.Home == "Left"
		local x = if isLeft then -frame.AbsoluteSize.X else self:Screen().X
		Animate.place(frame, true, { Position = UDim2.fromOffset(x, frame.Position.Y.Offset) }, hide)
	end
	self.Sides:Layout(true)
end

--- options: Title, Size, Dock ("Left" or "Right"), Build(scope, content), Translucent (see-through with a
--- heavy blur, see Theme.translucent, except the title bar: Build puts solid backings behind its own bars).
--- Returns the window: its Open and Docked States, Show() which opens it or brings it into view, and
--- IsShown() (see Workspace:IsShown).
function Workspace:AddWindow(options: Types.Options): Types.Window
	local scope = self.Scope
	local window = {
		Open = State.value(false),
		Docked = State.value(nil),
		FloatSize = options.Size or Vector2.new(320, 400),
		Home = options.Dock,
		Weight = 1,
	} :: any
	window.Show = function()
		self:Show(window)
	end
	window.IsShown = function(): boolean
		return self:IsShown(window)
	end
	table.insert(self._windows, window)

	local content = Frame(scope, self.Gui, window, options, {
		Focus = function()
			self:Focus(window)
		end,
		Drag = function(input)
			Drag(self, window, input)
		end,
		ToggleDock = function()
			if not window.Open:get() then
				return -- Closing
			elseif window.Docked:get() then
				self:Float(window, (self:Screen() - self:FloatSize(window)) / 2, true)
			else
				self:Dock(window, window.Home or "Right")
			end
		end,
	})
	Resizer(scope, self, window)

	scope:Add(window.Docked:onChange(function()
		self:_updateModal()
	end))
	scope:Add(window.Open:onChange(function(open)
		if window.Fading then
			window.Fading() -- Back out of its fade, where it can be placed
		end
		if not self._entering then
			Sounds.play(if open then "Open" else "Close")
		end
		Motion.stop(window.Frame)
		if open then
			self:_open(window)
		else
			self:_close(window)
		end
		self:_updateModal()
	end))

	options.Build(scope, content)
	return window
end

return Workspace
