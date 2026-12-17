--!strict
-- The left and right sides of the screen: the windows docked on them, their widths, the tabs that hide them
-- and the grips that resize them

local Animate = require(script.Parent.Animate)
local Corner = require(script.Parent.Parent.Parent.Components.Corner)
local Geometry = require(script.Parent.Parent.Geometry)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Interaction = require(script.Parent.Parent.Parent.Components.Interaction)
local Label = require(script.Parent.Parent.Parent.Components.Label)
local Metrics = require(script.Parent.Metrics)
local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local Screen = require(script.Parent.Screen)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)
local Types = require(script.Parent.Types)

local NAMES = { "Left", "Right" }
local GRIP = if Metrics.TOUCH then 20 else 8
local TAB = if Metrics.TOUCH then Vector2.new(26, 64) else Vector2.new(18, 56)

local Sides = {}
Sides.__index = Sides

type Data = {
	Left: Types.Side,
	Right: Types.Side,
	_scope: any,
	_gui: ScreenGui,
	_recent: string, -- The side last docked to, shown or resized. It keeps its width when space is short.
	_onHidden: () -> (),
}
export type Sides = typeof(setmetatable({} :: Data, Sides))

local function opposite(name: string): string
	return if name == "Left" then "Right" else "Left"
end

local function isShown(side: Types.Side): boolean
	return #side.Windows > 0 and not side.Hidden:get()
end

--- onHidden() runs when a side is hidden or shown
function Sides.new(scope: any, gui: ScreenGui, onHidden: () -> ()): Sides
	local function side(width: number): Types.Side
		return { Windows = {}, Width = width, Hidden = State.value(false), Grips = scope:Child(), Splits = {} } :: any
	end
	local self: Sides = setmetatable({
		Left = side(320),
		Right = side(340),
		_scope = scope,
		_gui = gui,
		_recent = "Right",
		_onHidden = onHidden,
	} :: Data, Sides)
	for _, name in NAMES do
		self:_createTab(name)
	end
	return self
end

--- The side by its name, "Left" or "Right"
function Sides.Get(self: Sides, name: string): Types.Side
	return if name == "Left" then self.Left else self.Right
end

-- The tab at the edge of the screen which hides a side
function Sides._createTab(self: Sides, name: string)
	local scope, side = self._scope, self:Get(name)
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
					self:MakeRoom(name)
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
		self:Layout(true)
		self._onHidden()
	end))
end

--- The width of each side, as { Left, Right }. A side counts as shown if it has windows and isn't
--- hidden, or if it's adding, the side a window is about to be docked on.
function Sides.Widths(self: Sides, adding: string?): { [string]: number }
	local sides: { [string]: any } = {}
	for _, name in NAMES do
		local side = self:Get(name)
		sides[name] = { Width = side.Width, Shown = name == adding or (#side.Windows > 0 and not side.Hidden:get()) }
	end
	return Geometry.sideWidths(sides, Screen.size(self._gui).X, adding or self._recent)
end

--- Remembers the side that was just used, so it keeps its width, and hides the other side if the
--- screen is too narrow for both
function Sides.MakeRoom(self: Sides, name: string)
	self._recent = name
	local side, other = self:Get(name), self:Get(opposite(name))
	if isShown(side) and isShown(other) and not Geometry.fitsBothSides(Screen.size(self._gui).X) then
		other.Hidden:set(true)
		other.MadeRoom = true
	end
end

--- Shows a side again that was hidden only to make room for the other one, once the other side has no
--- windows or the screen is wide enough for both
function Sides.GiveBack(self: Sides)
	local fits = Geometry.fitsBothSides(Screen.size(self._gui).X)
	for _, name in NAMES do
		local side, other = self:Get(name), self:Get(opposite(name))
		if side.MadeRoom and side.Hidden:get() and (fits or #other.Windows == 0) then
			side.Hidden:set(false)
		end
	end
end

--- Makes the sides fit a screen that changed size
function Sides.Refit(self: Sides)
	self:GiveBack()
	self:MakeRoom(self._recent)
	self:Layout()
end

--- Takes a window off the side it's docked on, if any, without moving it
function Sides.Remove(self: Sides, window: Types.Window)
	for _, name in NAMES do
		local side = self:Get(name)
		local index = table.find(side.Windows, window)
		if index then
			table.remove(side.Windows, index)
			self:GiveBack()
		end
	end
end

--- Places the docked windows, the side tabs and the grips
function Sides.Layout(self: Sides, animate: boolean?)
	local screen = Screen.size(self._gui)
	local widths = self:Widths()
	local blocked = Screen.blocked(self._gui)
	for _, name in NAMES do
		local side = self:Get(name)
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
			Animate.place(frame, animate, {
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
		Animate.place(side.Tab, animate, {
			Position = UDim2.new(if isLeft then 0 else 1, if isLeft then edge else -edge, 0.5, 0),
		})
		self:_placeGrips(name, side, x, width)
	end
end

-- Only recreates grips if the window count changed
function Sides._placeGrips(self: Sides, name: string, side: Types.Side, x: number, width: number)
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
			local initial = self:Widths()[name]
			return function(delta: Vector3)
				side.Width = math.max(Geometry.MIN_WIDTH, initial + (if isLeft then delta.X else -delta.X))
			end
		end)
		for index = 1, count - 1 do
			side.Splits[index] = self:_grip(side.Grips, false, 0.5, function()
				local above, below = side.Windows[index], side.Windows[index + 1]
				local top, bottom = (above.Area :: any).Height, (below.Area :: any).Height
				local weight = above.Weight + below.Weight
				return function(delta: Vector3)
					local height = math.clamp(top + delta.Y, Geometry.MIN_HEIGHT, math.max(Geometry.MIN_HEIGHT, top + bottom - Geometry.MIN_HEIGHT))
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
		local area = side.Windows[index].Area :: any
		grip.Visible = visible
		grip.Position = UDim2.fromOffset(x, area.Y + area.Height - GRIP / 2)
		-- Stops before the buttons in the title bar of the window below
		grip.Size = UDim2.fromOffset(math.max(0, width - Metrics.BUTTONS_WIDTH), GRIP)
	end
end

-- A grip that resizes when it's dragged: begin() returns a function that gets the drag delta.
-- Vertical grips run down the screen, and align (0 to 1) is where the thin highlight sits across it.
function Sides._grip(self: Sides, scope: any, vertical: boolean, align: number, begin: () -> (delta: Vector3) -> ()): any
	local hovered, dragging = false, false
	local highlight: any
	local function update()
		-- Touch screens have no hover, so their grips always show faintly
		highlight.BackgroundTransparency = if hovered or dragging then 0.3 elseif Metrics.TOUCH then 0.75 else 1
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
						self:Layout()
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

--- Where a window at position with size would dock on side name ("Left" or "Right"), among
--- the windows there. It goes above the windows whose middle is below its own.
function Sides.DropTarget(self: Sides, name: string, position: Vector2, size: Vector2): Types.Zone
	local screen = Screen.size(self._gui)
	local side = self:Get(name)
	local middle = position.Y + size.Y / 2
	local index = 1
	for _, window in side.Windows do
		local frame = Input.toOffset(self._gui, window.Frame.AbsolutePosition).Y
		if middle > frame + window.Frame.AbsoluteSize.Y / 2 then
			index += 1
		end
	end
	local width = self:Widths(name)[name]
	local x = if name == "Left" then 0 else screen.X - width
	local top = Geometry.clearTop(x, width, Screen.blocked(self._gui))
	local height = (screen.Y - top) / (#side.Windows + 1)
	return {
		Side = name,
		Index = index,
		Position = UDim2.fromOffset(x, top + (index - 1) * height),
		Size = UDim2.fromOffset(width, height),
	}
end

--- Slides a side's tab out from behind its windows as it fades in, after delay seconds
function Sides.EnterTab(self: Sides, name: string, delay: number)
	local side = self:Get(name)
	local tab, target = side.Tab, side.Tab.Position
	local tucked = if name == "Left" then TAB.X else -TAB.X -- Behind the windows
	Motion.set(tab, {
		Position = UDim2.new(target.X.Scale, target.X.Offset - tucked, target.Y.Scale, target.Y.Offset),
		BackgroundTransparency = 1,
	})
	Motion.set(side.TabStroke, { Transparency = 1 })
	Motion.set(side.TabChevron, { TextTransparency = 1 })
	Motion.to(tab, Motion.delayed(Motion.Settle, delay), {
		Position = target,
		BackgroundTransparency = Theme.transparency("SurfaceRaised"),
	})
	Motion.to(side.TabStroke, Motion.delayed(Motion.Normal, delay), { Transparency = 0 })
	Motion.to(side.TabChevron, Motion.delayed(Motion.Normal, delay + 0.05), { TextTransparency = 0 })
end

return Sides
