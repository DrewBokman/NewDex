local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local Corner = require(script.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Geometry)
local Input = require(script.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

-- Fingers need bigger targets: on touch screens grips, buttons and tabs are larger, their visible parts stay thin
local TOUCH = UserInputService.TouchEnabled
local TITLE_HEIGHT = 30
local BUTTON = if TOUCH then 30 else 22 -- The title bar's buttons
local BUTTONS_WIDTH = 2 * BUTTON + 7 -- From the right of the title bar to the left of its buttons
local GRIP = if TOUCH then 20 else 8
local RESIZER = if TOUCH then 28 else 16 -- The corners a window resizes from
local RESIZE_EDGE = if TOUCH then 16 else 8 -- How wide the areas along its edges are, half of them outside it
local BAR_INSET = 12 -- Where the lit edges start and end, clear of the rounded corners
local TAB = if TOUCH then Vector2.new(26, 64) else Vector2.new(18, 56)
local SNAP_EDGES = 24 -- How close a dragged window's edge gets to the screen's or another window's to line up
-- The strip along each side of the screen that a window docks to when it's dragged with the pointer inside it
local EDGE_ZONE = 24
local GUIDE_TRANSPARENCY = 0.3
local ZONE_INSET = 6 -- Space around the dock zone's preview, so it reads as a place rather than a window
local ZONE_TRANSPARENCY = 0.82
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
	self._modal = New(scope, "TextButton", {
		Name = "ModalUnlock",
		Modal = true,
		Size = UDim2.new(),
		Visible = false,
		Parent = gui,
	})
	-- Where a dragged window would dock. It grows out of the window into the zone, and fades when it leaves.
	self._preview = New(scope, "Frame", {
		Name = "DockPreview",
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 5,
		Parent = gui,
	})
	Corner(scope, self._preview, "Large")
	self._previewStroke = New(scope, "UIStroke", {
		Color = Theme.color("Accent"),
		Thickness = 2,
		Transparency = 1,
		Parent = self._preview,
	})
	self._zone = nil -- The side and index the preview shows
	-- Lines showing which edges a dragged or resized window lined up with
	self._guides, self._hidingGuides = {}, {}
	for _, axis in { "X", "Y" } do
		self._guides[axis] = New(scope, "Frame", {
			Name = axis .. "SnapGuide",
			BackgroundColor3 = Theme.color("Accent"),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 5,
			Parent = gui,
		})
	end
	for name in self._sides do
		self:_createTab(name)
	end
	local function refit()
		self:_giveBack()
		self:_makeRoom(self._recent)
		self:_layout()
		-- Floating windows come back onto a screen that got smaller, and out from under Roblox's buttons
		for _, window in self._windows do
			if window.Open:get() and not window.Docked:get() and window.FloatPosition then
				self:_fit(window, window.FloatPosition)
			end
		end
	end
	scope:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), refit)
	-- Roblox's top bar buttons come and go, like the chat and the leaderboard
	pcall(function()
		scope:Connect(GuiService:GetPropertyChangedSignal("TopbarInset"), function()
			refit()
			self:_layout(true)
		end)
	end)
	self:_layout()
	return self
end

-- The tab at the edge of the screen which hides a side
function Workspace:_createTab(name)
	local scope, side = self._scope, self._sides[name]
	local isLeft = name == "Left"
	-- A handle on the side's inner edge, with a chevron that turns to point where the side will go
	local tab = New(scope, "TextButton", {
		Name = name .. "SideTab",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(TAB.X, TAB.Y),
		Text = "",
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
	Corner(scope, tab, "Medium")
	local stroke = New(scope, "UIStroke", { Color = Theme.color("Border"), Thickness = 1, Parent = tab })
	Interaction(scope, tab, { Base = "SurfaceRaised" })
	local hovered = State.value(false)
	scope:Connect(tab.MouseEnter, function()
		hovered:set(true)
	end)
	scope:Connect(tab.MouseLeave, function()
		hovered:set(false)
	end)
	local chevron = Label(scope, {
		Name = "Chevron",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Font = Theme.FontBold,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Text = "›",
		TextColor3 = State.computed(scope, { hovered, Theme.Mode }, function(isHovered)
			return Theme.color(if isHovered then "Accent" else "TextMuted"):get()
		end),
		TextSize = Theme.Text.Title + 2,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 10,
		Parent = tab,
	})
	side.Tab, side.TabStroke, side.TabChevron = tab, stroke, chevron
	local first = true
	scope:Add(side.Hidden:observe(function(hidden)
		if not hidden then
			side.MadeRoom = nil
		end
		-- "›" points right: out of a hidden left side, or toward the edge to hide a right one
		local rotation = if hidden == isLeft then 0 else 180
		if first then
			Motion.set(chevron, { Rotation = rotation })
		else
			Motion.to(chevron, Motion.Normal, { Rotation = rotation })
		end
		first = false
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

-- The parts of the top of the screen that Roblox's buttons cover, see Geometry.topbarBlocked
function Workspace:_blocked()
	local ok, free = pcall(function()
		return GuiService.TopbarInset
	end)
	if not ok or typeof(free) ~= "Rect" then
		return {}
	end
	return Geometry.topbarBlocked(free.Min, free.Max, self:_screen().X)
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
-- How a floating window appears and disappears: see Workspace:_fade
local FADE_SCALE = 0.94 -- The size it grows from and shrinks to
local FADE_DRIFT = 10 -- Pixels lower it starts and ends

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

--[[
	Fades a floating window in (appearing) or out while it grows from, or shrinks toward, its middle and
	drifts a little. Its UIScale shrinks it toward its top left, so it moves by half of what it loses to
	stay centered, with the same easing. The fade is of its own transparencies (see Motion.fade), so its
	blur keeps working and nothing changes once it ends. onDone runs at the end, or at once without
	animations. delay holds the start, as windows come in one after another when Dex starts.
]]
function Workspace:_fade(window, appearing: boolean, onDone: (() -> ())?, delay: number?)
	local frame = window.Frame
	if window.Fading then
		window.Fading() -- Finishes the one running, so this one starts from the window as it is
	end
	local position = frame.Position
	local size = Vector2.new(frame.Size.X.Offset, frame.Size.Y.Offset) -- Floating windows are sized in pixels
	local shift = Vector2.new(math.round(size.X * (1 - FADE_SCALE) / 2), math.round(size.Y * (1 - FADE_SCALE) / 2))
	local small = UDim2.fromOffset(position.X.Offset + shift.X, position.Y.Offset + shift.Y + FADE_DRIFT)
	frame.Visible = true
	local finished = false
	local function finish()
		if finished then
			return
		end
		finished = true
		window.Fading = nil
		Motion.stop(frame)
		Motion.stop(window.Scale)
		window.Scale.Scale = 1
		-- A drag or a dock during the animation placed it already
		if frame.Position == small or frame.Position == position or appearing then
			frame.Position = position
		end
		if not appearing then
			frame.Visible = false
		end
		if onDone then
			onDone()
		end
	end
	if not Motion.isActive() then
		finish()
		return
	end
	window.Fading = finish
	local info = if appearing then Motion.Appear else Motion.Disappear
	if delay and delay > 0 then
		info = Motion.delayed(info, delay)
	end
	if appearing then
		Motion.set(window.Scale, { Scale = FADE_SCALE })
		Motion.set(frame, { Position = small })
	end
	Motion.to(window.Scale, info, { Scale = if appearing then 1 else FADE_SCALE })
	Motion.to(frame, info, { Position = if appearing then position else small })
	Motion.fade(frame, appearing, info, finish)
end

-- Places the docked windows, the side tabs and the grips
function Workspace:_layout(animate: boolean?)
	local screen = self:_screen()
	local widths = self:_widths()
	local blocked = self:_blocked()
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
		-- The side starts below Roblox's buttons where they're above it
		local top = Geometry.clearTop(x, width, blocked)
		local available = screen.Y - top
		local y = top
		for index, window in side.Windows do
			local height = if index == #side.Windows
				then screen.Y - y
				else math.round(available * window.Weight / total)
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
		Name = if vertical then "SideGrip" else "SplitGrip",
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
		Name = "Highlight",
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
	-- The title bar stays out from under Roblox's buttons
	local top = Geometry.clearTop(position.X, size.X, self:_blocked())
	if position.Y < top then
		position = Vector2.new(position.X, top)
	end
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
	if window.Fading then
		window.Fading() -- Pressed while it fades in: it can be dragged at once
	end
	if not window.Docked:get() then
		self._order += 1
		window.Frame.ZIndex = self._order
	end
end

-- Where a window at position with size would dock on side name ("Left" or "Right"): index, position and
-- size. It goes above the windows whose middle is below its own.
function Workspace:_dropTarget(name: string, position: Vector2, size: Vector2)
	local screen = self:_screen()
	local side = self._sides[name]
	local middle = position.Y + size.Y / 2
	local index = 1
	for _, window in side.Windows do
		local frame = Input.toOffset(self._gui, window.Frame.AbsolutePosition).Y
		if middle > frame + window.Frame.AbsoluteSize.Y / 2 then
			index += 1
		end
	end
	local width = self:_widths(name)[name]
	local x = if name == "Left" then 0 else screen.X - width
	local top = Geometry.clearTop(x, width, self:_blocked())
	local height = (screen.Y - top) / (#side.Windows + 1)
	return index, UDim2.fromOffset(x, top + (index - 1) * height), UDim2.fromOffset(width, height)
end

-- The other windows that can be seen, as boxes a dragged window lines up with
function Workspace:_snapBoxes(dragged)
	local boxes = {}
	for _, window in self._windows do
		local docked = window.Docked:get()
		local shown = window.Open:get()
			and window.Frame.Visible
			and not (docked and self._sides[docked].Hidden:get())
		if window ~= dragged and shown then
			table.insert(boxes, {
				Position = Input.toOffset(self._gui, window.Frame.AbsolutePosition),
				Size = window.Frame.AbsoluteSize,
			})
		end
	end
	return boxes
end

-- Shows the guides from Geometry.snap, fading each line in when it appears and out when it goes
function Workspace:_showGuides(guides)
	local shown = {}
	for _, line in guides or {} do
		shown[line.Axis] = line
	end
	self._shownGuides = shown
	for axis, frame in self._guides do
		local line = shown[axis]
		if line then
			local length = math.max(1, line.To - line.From)
			if axis == "X" then
				frame.Position = UDim2.fromOffset(math.min(line.At, self:_screen().X - 1), line.From)
				frame.Size = UDim2.fromOffset(1, length)
			else
				frame.Position = UDim2.fromOffset(line.From, math.min(line.At, self:_screen().Y - 1))
				frame.Size = UDim2.fromOffset(length, 1)
			end
			if not frame.Visible or self._hidingGuides[axis] then
				self._hidingGuides[axis] = nil
				frame.Visible = true
				Motion.set(frame, { BackgroundTransparency = 1 })
				Motion.to(frame, Motion.Fast, { BackgroundTransparency = GUIDE_TRANSPARENCY })
			end
		elseif frame.Visible and not self._hidingGuides[axis] then
			self._hidingGuides[axis] = true
			Motion.to(frame, Motion.Fast, { BackgroundTransparency = 1 }, function()
				self._hidingGuides[axis] = nil
				if not (self._shownGuides and self._shownGuides[axis]) then
					frame.Visible = false
				end
			end)
		end
	end
end

-- The other windows that can be seen and the line below Roblox's buttons, for snapping a window there
function Workspace:_snapTargets(window, position: Vector2, size: Vector2)
	return self:_snapBoxes(window), Geometry.clearTop(position.X, size.X, self:_blocked())
end

-- Shows where a dragged window would dock: zone is { Side, Index, Position, Size }, or nil to hide it.
-- From the window's own box, it grows into the zone, slides between zones, and fades when it leaves.
function Workspace:_showZone(window, zone)
	local preview, stroke = self._preview, self._previewStroke
	local current = self._zone
	if zone then
		local position = UDim2.fromOffset(zone.Position.X.Offset + ZONE_INSET, zone.Position.Y.Offset + ZONE_INSET)
		local size = UDim2.fromOffset(zone.Size.X.Offset - 2 * ZONE_INSET, zone.Size.Y.Offset - 2 * ZONE_INSET)
		if current and current.Side == zone.Side and current.Index == zone.Index then
			return
		end
		if not current then
			-- Comes out of the window
			local frame = window.Frame
			Motion.stop(preview, "Fade")
			Motion.set(preview, {
				Position = UDim2.fromOffset(frame.Position.X.Offset, frame.Position.Y.Offset),
				Size = frame.Size,
				BackgroundTransparency = 1,
			})
			Motion.set(stroke, { Transparency = 1 })
			preview.Visible = true
		end
		self._zone = zone
		Motion.to(preview, Motion.Normal, { Position = position, Size = size, BackgroundTransparency = ZONE_TRANSPARENCY })
		Motion.to(stroke, Motion.Normal, { Transparency = 0.2 })
	elseif current then
		self._zone = nil
		-- Shrinks a little toward its middle as it fades
		local x, y = preview.Position.X.Offset, preview.Position.Y.Offset
		local width, height = preview.Size.X.Offset, preview.Size.Y.Offset
		local shrinkX, shrinkY = math.round(width * 0.05), math.round(height * 0.05)
		Motion.to(stroke, Motion.Fast, { Transparency = 1 })
		Motion.to(preview, Motion.Fast, {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(x + shrinkX, y + shrinkY),
			Size = UDim2.fromOffset(width - 2 * shrinkX, height - 2 * shrinkY),
		}, function()
			if self._zone == nil then
				preview.Visible = false
			end
		end)
	end
end

-- Moves a window with the pointer from its title bar, and docks it if it's dropped at an edge. On the way,
-- its edges line up with the screen's and other windows' when they're close.
function Workspace:_drag(window, input)
	if not window.Open:get() then
		return -- Closing
	end
	local start = Input.toOffset(self._gui, window.Frame.AbsolutePosition)
	local moved = false
	local zone = nil -- Where it would dock if dropped now
	Input.drag(self._scope, input, function(position, delta)
		if not window.Open:get() or (not moved and delta.Magnitude < 6) then
			return
		end
		if not moved and window.Docked:get() then
			-- Keep the mouse on the title bar, the floating size may be narrower
			local offset = math.min(Input.toOffset(self._gui, position).X - start.X, self:_floatSize(window).X - 80)
			start = Vector2.new(Input.toOffset(self._gui, position).X - delta.X - offset, start.Y)
		end
		moved = true
		local screen, size = self:_screen(), self:_floatSize(window)
		local wanted = start + Vector2.new(delta.X, delta.Y)
		-- The side the window docks on, if the pointer is in that side's zone. It goes among the windows
		-- there by the pointer too.
		local pointer = Input.toOffset(self._gui, position)
		local area = Geometry.zoneAt(pointer, Vector2.zero, screen, EDGE_ZONE)
		local guides = nil
		if area then
			local index, targetPosition, targetSize = self:_dropTarget(area, pointer, Vector2.zero)
			zone = { Side = area, Index = index, Position = targetPosition, Size = targetSize }
		else
			zone = nil
			local boxes, top = self:_snapTargets(window, wanted, size)
			wanted, guides = Geometry.snap(wanted, size, screen, boxes, SNAP_EDGES, top)
		end
		self:_float(window, wanted)
		self:_showGuides(guides)
		self:_showZone(window, zone)
	end, function()
		self:_showZone(window, nil) -- Fades while the window goes into its place
		self:_showGuides(nil)
		if moved and zone and window.Open:get() then
			self:_dock(window, zone.Side, zone.Index)
			Sounds.play("Snap")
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
	local tabs, last = {}, nil
	for _, window in windows do
		local info = Motion.delayed(Motion.Enter, wait)
		local frame, side = window.Frame, window.Docked:get()
		if side then
			local target = frame.Position
			local x = if side == "Left" then -frame.Size.X.Offset else screen.X
			Motion.set(frame, { Position = UDim2.fromOffset(x, target.Y.Offset) })
			Motion.to(frame, info, { Position = target })
			local tab = self._sides[side].Tab
			if tab and not table.find(tabs, side) then
				table.insert(tabs, side)
			end
		else
			self:_fade(window, true, nil, wait)
		end
		last = wait
		wait += ENTER_STAGGER
	end

	-- Once every window is in, the sides' tabs slide out from behind them and fade in
	local after = (last or 0) + Motion.Enter.Time
	for _, name in tabs do
		local side = self._sides[name]
		local tab, target = side.Tab, side.Tab.Position
		local tucked = if name == "Left" then TAB.X else -TAB.X -- Behind the windows
		Motion.set(tab, {
			Position = UDim2.new(target.X.Scale, target.X.Offset - tucked, target.Y.Scale, target.Y.Offset),
			BackgroundTransparency = 1,
		})
		Motion.set(side.TabStroke, { Transparency = 1 })
		Motion.set(side.TabChevron, { TextTransparency = 1 })
		Motion.to(tab, Motion.delayed(Motion.Settle, after), {
			Position = target,
			BackgroundTransparency = Theme.transparency("SurfaceRaised"),
		})
		Motion.to(side.TabStroke, Motion.delayed(Motion.Normal, after), { Transparency = 0 })
		Motion.to(side.TabChevron, Motion.delayed(Motion.Normal, after + 0.05), { TextTransparency = 0 })
	end
end

--- options: Title, Size, Dock ("Left" or "Right"), Build(scope, content), Translucent (see-through with a
--- heavy blur, see Theme.translucent, except the title bar: Build puts solid backings behind its own bars). Returns the window: its Open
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
		Name = string.gsub(options.Title or "", "[^%w]", "") .. "Window",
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
	if options.Translucent then
		Theme.translucent(scope, window.Frame, "Surface", true)
	else
		Theme.glass(scope, window.Frame, "Surface")
	end
	window.Scale = New(scope, "UIScale", { Parent = window.Frame })
	local corner = New(scope, "UICorner", { Parent = window.Frame })
	local titleCorner = nil
	if options.Translucent then
		-- The window shows the game through it, but its title bar stays solid. Its backing reaches below
		-- the title bar and is clipped there, so only its top corners are rounded, like the window's.
		local clip = New(scope, "Frame", {
			Name = "TitleClip",
			ClipsDescendants = true,
			Size = UDim2.new(1, 0, 0, TITLE_HEIGHT),
			ZIndex = 0,
			Parent = window.Frame,
		})
		local backing = New(scope, "Frame", {
			Name = "TitleBacking",
			BackgroundColor3 = Theme.color("Surface"),
			Size = UDim2.new(1, 0, 0, TITLE_HEIGHT + 16),
			ZIndex = 0,
			Parent = clip,
		})
		Theme.glass(scope, backing, "Surface")
		titleCorner = New(scope, "UICorner", { Parent = backing })
	end
	New(scope, "UIStroke", { Color = Theme.color("Border"), Parent = window.Frame })

	local title = New(scope, "TextButton", {
		Name = "TitleBar",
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
		Name = "Title",
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -21 - BUTTONS_WIDTH, 1, 0),
		Text = options.Title,
		Parent = title,
	})
	local function titleButton(name, text, offset, onActivated)
		local button = New(scope, "TextButton", {
			Name = name,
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
	titleButton("CloseButton", "×", -5 - BUTTON, function()
		window.Open:set(false)
	end)
	local dockButton = titleButton("DockButton", "", -BUTTONS_WIDTH, function()
		if not window.Open:get() then
			return -- Closing
		elseif window.Docked:get() then
			self:_float(window, (self:_screen() - self:_floatSize(window)) / 2, true)
		else
			self:_dock(window, window.Home or "Right")
		end
	end)

	local content = New(scope, "Frame", {
		Name = "Content",
		ClipsDescendants = true,
		Position = UDim2.fromOffset(0, TITLE_HEIGHT),
		Size = UDim2.new(1, 0, 1, -TITLE_HEIGHT),
		Parent = window.Frame,
	})
	--[[
		A floating window resizes from any edge or corner. Each edge has a thin area across it, and each
		corner a square one, above the window's contents. Hovering or dragging one lights up the edges it
		moves. The moving edges line up like a dragged window's.
	]]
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
	local lit = {} -- [handle] = the edges it lights, while it's hovered or dragged
	local function light()
		local wanted = {}
		for _, edges in lit do
			for _, edge in edges do
				wanted[edge] = true
			end
		end
		for edge, bar in bars do
			Motion.to(bar, Motion.Fast, { BackgroundTransparency = if wanted[edge] then 0.1 else 1 })
		end
	end
	local function handle(direction: Vector2)
		local edges = {}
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
			self:_focus(window)
			-- From the size it's shown at, which is smaller than FloatSize on a small screen
			local initialSize = self:_floatSize(window)
			local initialPosition = window.FloatPosition or Vector2.new(0, 0)
			dragging = true
			update()
			Input.drag(scope, input, function(_, delta)
				local screen = self:_screen()
				local boxes, top = self:_snapTargets(window, initialPosition, initialSize)
				local position, size, guides = Geometry.resizeBox(
					initialPosition,
					initialSize,
					direction,
					Vector2.new(delta.X, delta.Y),
					Vector2.new(MIN_WIDTH, MIN_HEIGHT),
					screen,
					boxes,
					SNAP_EDGES,
					top
				)
				window.FloatSize = Geometry.floatSize(size, screen)
				self:_fit(window, position)
				self:_showGuides(guides)
			end, function()
				dragging = false
				update()
				self:_showGuides(nil)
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
	local function round()
		corner.CornerRadius = if window.Docked:get() then UDim.new() else Theme.radius("Large")
		if titleCorner then
			titleCorner.CornerRadius = corner.CornerRadius
		end
	end
	scope:Add(Theme.Mode:onChange(round))
	scope:Add(window.Docked:observe(function(side)
		round()
		resizer.Visible = side == nil
		dockButton.Text = if side then "‹›" else "»"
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
			if not self._entering then
				self:_fade(window, true) -- Workspace:Enter fades it in itself
			end
		else
			local docked = window.Docked:get()
			window.WasFloating = docked == nil
			window.DockIndex = if docked then table.find(self._sides[docked].Windows, window) else nil
			window.LastPosition = Input.toOffset(self._gui, window.Frame.AbsolutePosition)
			self:_undock(window)
			local frame = window.Frame
			local function hide()
				frame.Visible = false
				window.Scale.Scale = 1
			end
			if window.WasFloating then
				self:_fade(window, false, hide)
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
