-- Run with `lune run tests/ShellWindows.spec.luau` from the repository root.
-- Runs the real Workspace, Launcher, ContextSwitcher and LoadingScreen on fake instances, and checks
-- docking, floating windows on small screens, bringing windows into view, how windows come in as
-- Dex starts, the launcher's rows and the loading screen's failure message.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")

local Vector2, UDim2, UDim = roblox.Vector2, roblox.UDim2, roblox.UDim
local ROOT = "src/Dex_Client/main_NewDex/"

local State = Helpers.load(`{ROOT}Core/State.lua`)
local Scope = Helpers.load(`{ROOT}Core/Scope.lua`)

-- Enum.X.Y is the string "X.Y"
local Enum = setmetatable({}, {
	__index = function(_, kind)
		return setmetatable({}, {
			__index = function(_, item)
				return `{kind}.{item}`
			end,
		})
	end,
})

--- A signal with Connect and Fire. Its connections can be disconnected or destroyed by a Scope.
local function signal()
	local handlers = {}
	local self = {}
	function self:Connect(handler)
		local connection = {}
		handlers[connection] = handler
		function connection.Disconnect()
			handlers[connection] = nil
		end
		connection.Destroy = connection.Disconnect
		return connection
	end
	function self:Fire(...)
		for connection, handler in table.clone(handlers) do
			if handlers[connection] then
				handler(...)
			end
		end
	end
	return self
end

local EVENTS = { Activated = true, InputBegan = true, MouseEnter = true, MouseLeave = true }

local made = {}
--- A fake instance: properties are stored, events are signals, and setting a property fires its
--- GetPropertyChangedSignal. AbsolutePosition and AbsoluteSize come from offsets, except where set.
local function instance(className: string)
	local values = { ClassName = className, Visible = true, ZIndex = 1 }
	local signals = {}
	local object = {}
	local function changed(name)
		signals[name] = signals[name] or signal()
		return signals[name]
	end
	setmetatable(object, {
		__index = function(_, key)
			if values[key] ~= nil then
				return values[key]
			elseif key == "AbsolutePosition" then
				local position = values.Position
				return if position then Vector2.new(position.X.Offset, position.Y.Offset) else Vector2.new(0, 0)
			elseif key == "AbsoluteSize" then
				local size = values.Size
				return if size then Vector2.new(size.X.Offset, size.Y.Offset) else Vector2.new(0, 0)
			elseif EVENTS[key] then
				return changed(`Event {key}`)
			elseif key == "GetPropertyChangedSignal" then
				return function(_, name)
					return changed(name)
				end
			elseif key == "Destroy" then
				return function()
					values.Destroyed = true
				end
			end
			return nil
		end,
		__newindex = function(_, key, value)
			values[key] = value
			if signals[key] then
				signals[key]:Fire()
			end
		end,
	})
	table.insert(made, object)
	return object
end

local modules = {}
local tree = {
	Components = {
		Corner = "Corner",
		Interaction = "Interaction",
		Label = "Label",
		SegmentedControl = "SegmentedControl",
	},
	Core = { Input = "Input", New = "New", State = "State" },
	Theme = { Motion = "Motion", Sounds = "Sounds" },
	Shell = { Geometry = "Geometry", Workspace = {} },
}
for _, folder in tree do
	folder.Parent = tree
end
tree.Shell.Workspace.Parent = tree.Shell

local function fakeRequire(target)
	if target == tree.Theme then
		return modules.Theme
	end
	return assert(modules[target], `nothing fakes {target}`)
end

local globals = {
	Enum = Enum,
	Instance = { new = instance },
	UDim = UDim,
	UDim2 = UDim2,
	Vector2 = Vector2,
	require = fakeRequire,
}
--- Loads a module of Dex with the fakes, as if it were at folder/name
local function load(folder: string, name: string, extra: { [string]: any }?)
	local environment = table.clone(globals)
	environment.script = { Parent = tree[folder] }
	for key, value in extra or {} do
		environment[key] = value
	end
	return Helpers.load(`{ROOT}{folder}/{name}.lua`, environment)
end

modules.State = State
modules.New = load("Core", "New")
modules.Geometry = load("Shell", "Geometry")
modules.Corner = function() end
modules.Interaction = function() end
modules.SegmentedControl = function() end
modules.Label = function(scope, props)
	return modules.New(scope, "TextLabel", props)
end

local drags = {}
modules.Input = {
	isPrimary = function(input)
		return input.UserInputType == "MouseButton1"
	end,
	isWithin = function()
		return false
	end,
	--- Keeps onMove and onEnd, so a test can move and release
	drag = function(_, _, onMove, onEnd)
		table.insert(drags, { Move = onMove, End = onEnd })
	end,
	-- Dex's guis ignore the inset, so offsets in them start above AbsolutePosition's space
	toOffset = function(parent, position)
		return Vector2.new(position.X, position.Y) - (parent.AbsolutePosition or Vector2.new(0, 0))
	end,
}

-- Applies everything right away, like Motion does with animations off. isActive() is Active, and
-- tweens made with an info, which delayed() marks with its delay, are recorded in Tweens.
-- Records the sounds played, by name
modules.Sounds = {
	Played = {},
	play = function(name)
		table.insert(modules.Sounds.Played, name)
	end,
}
modules.Motion = {
	Enabled = State.value(true),
	Reduced = State.value(false),
	Active = false,
	Tweens = {},
	Fast = {},
	Normal = {},
	Slow = {},
	Enter = { Time = 0.55 },
	Settle = { Time = 0.4 },
	Appear = { Name = "Appear" },
	Disappear = { Name = "Disappear" },
	isActive = function()
		return modules.Motion.Active
	end,
	delayed = function(_, delay)
		return { Delay = delay }
	end,
	stop = function() end,
	set = function(object, properties)
		for property, value in properties do
			object[property] = value
		end
	end,
	to = function(object, info, properties, onDone)
		table.insert(modules.Motion.Tweens, { Object = object, Info = info, Properties = properties })
		for property, value in properties do
			object[property] = value
		end
		if onDone then
			onDone()
		end
	end,
	popIn = function(scale)
		scale.Scale = 1
	end,
	Fades = {},
	fade = function(root, appearing, info, onDone)
		table.insert(modules.Motion.Fades, { Root = root, Appearing = appearing, Info = info })
		if onDone then
			onDone()
		end
	end,
}

-- Colors are States of their own names
local colors = {}
modules.Theme = {
	Mode = State.value("Dark"),
	Font = "Font",
	FontBold = "FontBold",
	Text = { Small = 13, Body = 14, Title = 15, Display = 28 },
	Radius = { Small = "Small", Medium = "Medium", Large = "Large", Full = "Full" },
	radius = function(size)
		return size
	end,
	transparency = function()
		return 0
	end,
	color = function(name)
		colors[name] = colors[name] or State.value(name)
		return colors[name]
	end,
	glass = function() end,
	frosted = function() end,
	nextMode = function()
		return "Light"
	end,
}

local topbarFree = nil -- The free part of Roblox's top bar, as a Rect, or nil for none
local function game(touch: boolean)
	local services = {
		UserInputService = { TouchEnabled = touch, InputBegan = signal() },
		GuiService = setmetatable({
			GetGuiInset = function()
				return Vector2.new(0, 0)
			end,
			GetPropertyChangedSignal = function()
				return signal()
			end,
		}, {
			__index = function(_, key)
				if key == "TopbarInset" then
					return topbarFree
				end
				return nil
			end,
		}),
	}
	return {
		GetService = function(_, name)
			return services[name]
		end,
	}
end

local click = { UserInputType = "MouseButton1" }

--- The first fake made after index that matches
local function find(check, after: number?)
	for index = (after or 0) + 1, #made do
		if check(made[index]) then
			return made[index]
		end
	end
	return nil
end

local function isInside(object, ancestor)
	local current = object.Parent
	while current do
		if current == ancestor then
			return true
		end
		current = current.Parent
	end
	return false
end

--- Runs the real Workspace's init, and the modules beside it as it requires them
local function loadWorkspace(extra: { [string]: any })
	local folder = tree.Shell.Workspace
	local loaded = {}
	local environment = table.clone(globals)
	for key, value in extra do
		environment[key] = value
	end
	environment.require = function(target)
		if type(target) ~= "table" or target.Module == nil then
			return fakeRequire(target)
		end
		local name = target.Module
		if loaded[name] == nil then
			local own = table.clone(environment)
			own.script = { Parent = folder }
			loaded[name] = Helpers.load(`{ROOT}Shell/Workspace/{name}.lua`, own)
		end
		return loaded[name]
	end
	for _, name in { "Animate", "Drag", "Frame", "Hints", "Metrics", "Resizer", "Screen", "Sides", "Types" } do
		(folder :: any)[name] = { Module = name }
	end
	environment.script = folder
	return Helpers.load(`{ROOT}Shell/Workspace/init.lua`, environment)
end

--- A Workspace on a gui of that size, and a function to add windows to it
local function newWorkspace(screen, touch: boolean?)
	local Workspace = loadWorkspace({ game = game(touch == true) })
	local scope = Scope.new()
	local gui = instance("ScreenGui")
	gui.AbsoluteSize = screen
	local workspace = Workspace.new(scope, gui)
	local function add(title: string, size, dock: string?)
		return workspace:AddWindow({ Title = title, Size = size, Dock = dock, Build = function() end })
	end
	return workspace, gui, add
end

--- The title bar's button with that text, or the bottom right resize corner if text is nil
local function button(window, text: string?)
	return find(function(object)
		if object.ClassName ~= "TextButton" or not isInside(object, window.Frame) then
			return false
		end
		if text then
			return object.Text == text
		end
		return object.ZIndex == 6 and object.Position.X.Scale == 1 and object.Position.Y.Scale == 1
	end)
end

local function frameBox(window)
	local position, size = window.Frame.Position, window.Frame.Size
	return position.X.Offset, position.Y.Offset, size.X.Offset, size.Y.Offset
end

-- A floating window fades in and out by its own transparencies, growing from and shrinking to its middle
do
	local _, _, add = newWorkspace(Vector2.new(1280, 720))
	local console = add("Console", Vector2.new(400, 300))
	modules.Motion.Active = true
	table.clear(modules.Motion.Tweens)
	table.clear(modules.Motion.Fades)
	console.Open:set(true)
	local fadeIn = modules.Motion.Fades[1]
	assert(fadeIn and fadeIn.Root == console.Frame and fadeIn.Appearing and fadeIn.Info.Name == "Appear", "it fades in")
	local grow, move
	for _, tween in modules.Motion.Tweens do
		if tween.Object == console.Scale and tween.Properties.Scale == 1 then
			grow = tween
		elseif tween.Object == console.Frame and tween.Properties.Position then
			move = tween
		end
	end
	assert(grow and move and grow.Info == move.Info, "it grows as it moves, with the same easing, so it stays centered")
	assert(console.Frame.Visible and console.Scale.Scale == 1, "shown, at full size")
	local x, y = frameBox(console)
	assert(x == 440 and y == 210, `in its place ({x}, {y})`)

	table.clear(modules.Motion.Fades)
	console.Open:set(false)
	local fadeOut = modules.Motion.Fades[1]
	assert(fadeOut and not fadeOut.Appearing and fadeOut.Info.Name == "Disappear", "it fades out")
	assert(not console.Frame.Visible and console.Scale.Scale == 1, "then it's hidden, ready to open again")
	modules.Motion.Active = false
end

-- Opening and closing a window make their sounds
do
	local _, _, add = newWorkspace(Vector2.new(1280, 720))
	local console = add("Console", Vector2.new(400, 300))
	table.clear(modules.Sounds.Played)
	console.Open:set(true)
	console.Open:set(false)
	assert(modules.Sounds.Played[1] == "Open" and modules.Sounds.Played[2] == "Close", "open, then close")
end

-- A floating window resizes from its left edge and its top left corner, and hovering one lights its edges
do
	local _, _, add = newWorkspace(Vector2.new(1280, 720))
	local console = add("Console", Vector2.new(400, 300))
	console.Open:set(true)
	local x0, y0, w0, h0 = frameBox(console)
	-- The area along the left edge: as tall as the window, at its left
	local left = find(function(object)
		return object.ClassName == "TextButton"
			and isInside(object, console.Frame)
			and object.ZIndex == 5
			and object.Size.Y.Scale == 1
			and object.Position.X.Scale == 0
	end)
	assert(left, "the left edge has its own area")
	left.InputBegan:Fire(click)
	drags[#drags].Move(Vector2.new(0, 0), Vector2.new(-60, 0))
	drags[#drags].End(Vector2.new(0, 0))
	local x, y, w, h = frameBox(console)
	assert(x == x0 - 60 and w == w0 + 60 and y == y0 and h == h0, `wider to the left ({x}, {w})`)

	local leftBar = find(function(object)
		return object.ClassName == "Frame" and isInside(object, console.Frame) and object.Size.X.Offset == 2
			and object.Position.X.Scale == 0
	end)
	left.MouseEnter:Fire()
	assert(leftBar.BackgroundTransparency < 0.5, "hovering an edge lights it")
	left.MouseLeave:Fire()
	assert(leftBar.BackgroundTransparency == 1, "and it goes out after")
end

-- A window pushed into a corner docks on that side
do
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720))
	local console = add("Console", Vector2.new(400, 300))
	console.Open:set(true)
	local title = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == console.Frame and object.Size.Y.Offset == 30
	end)
	local startX, startY = console.Frame.Position.X.Offset, console.Frame.Position.Y.Offset
	title.InputBegan:Fire(click)
	local drag = drags[#drags]
	drag.Move(Vector2.new(0, 0), Vector2.new(-startX - 30, -startY))
	assert(workspace.Hints.Preview.Visible and workspace.Hints.Zone.Side == "Left", "the left side's zone shows")
	drag.End(Vector2.new(0, 0))
	assert(console.Docked:get() == "Left", "it docks on the left")
end

-- Windows stay out from under Roblox's top bar buttons
do
	topbarFree = roblox.Rect.new(60, 0, 1180, 44)
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720))
	local explorer = add("Explorer", nil, "Left")
	local console = add("Console", Vector2.new(400, 300))
	explorer.Open:set(true)
	console.Open:set(true)
	local _, y, _, height = frameBox(explorer)
	assert(y == 44 and height == 720 - 44, `the left side starts below the buttons ({y}, {height})`)
	workspace:Float(console, Vector2.new(500, 0))
	assert(console.FloatPosition.Y == 0, "a window between the buttons stays at the top")
	workspace:Float(console, Vector2.new(1000, 0))
	assert(console.FloatPosition.Y == 44, "one under the right buttons moves below them")
	topbarFree = nil
end

-- The dock button shows a side that was collapsed, instead of docking the window out of sight
do
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720))
	local explorer = add("Explorer", nil, "Right")
	local console = add("Console", Vector2.new(720, 420))
	explorer.Open:set(true)
	workspace.Sides.Right.Tab.Activated:Fire()
	assert(workspace.Sides.Right.Hidden:get(), "the tab collapses the side")
	console.Open:set(true)
	assert(console.Docked:get() == nil, "the console opens floating")
	button(console, "»").Activated:Fire()
	assert(console.Docked:get() == "Right", "the dock button docks it")
	assert(not workspace.Sides.Right.Hidden:get(), "docking shows the side it went to")
	assert(console.Frame.Visible and explorer.Frame.Visible, "the docked windows can be seen")
end

-- Floating windows fit small screens, and their resizer can't make them larger than the screen
do
	local phone = Vector2.new(844, 330)
	local _, _, add = newWorkspace(phone)
	local editor = add("Script Editor", Vector2.new(820, 520))
	editor.Open:set(true)
	local x, y, width, height = frameBox(editor)
	assert(x >= 0 and y >= 0 and x + width <= phone.X and y + height <= phone.Y, "the editor opens on the screen")
	assert(editor.FloatSize == Vector2.new(820, 520), "the size it wants is kept for larger screens")

	button(editor).InputBegan:Fire(click)
	drags[#drags].Move(nil, Vector2.new(600, 600))
	assert(editor.FloatSize.X <= phone.X and editor.FloatSize.Y <= phone.Y, "the resizer stops at the screen size")
	_, _, width, height = frameBox(editor)
	assert(width <= phone.X and height <= phone.Y, "the resized window fits the screen")
end

-- A floating window comes back when the screen gets smaller
do
	local workspace, gui, add = newWorkspace(Vector2.new(1920, 1080))
	local console = add("Console", Vector2.new(720, 420))
	console.Open:set(true)
	local title = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == console.Frame and object.Size.Y.Offset == 30
	end)
	title.InputBegan:Fire(click)
	local drag = drags[#drags]
	-- Near the right side, but not in its zone: it doesn't dock
	drag.Move(Vector2.new(1160, 400), Vector2.new(560, 0))
	drag.End(Vector2.new(1160, 400))
	assert(console.Docked:get() == nil and console.Frame.Position.X.Offset == 1160, "the console was dragged right")

	gui.AbsoluteSize = Vector2.new(1000, 600)
	local x, y, width, height = frameBox(console)
	assert(x <= 1000 - 60 and y <= 600 - 30, `the console is back on the screen ({x}, {y})`)
	assert(width <= 1000 and height <= 600, "and fits it")
	assert(not console.IsShown(), "it's only partly in view")
	console.Show()
	x, y, width, height = frameBox(console)
	assert(x >= 0 and y >= 0 and x + width <= 1000 and y + height <= 600, "Show brings all of it into view")
	assert(console.IsShown(), "and then it's shown")
	assert(workspace.Sides.Right.Hidden:get() == false, "nothing else changes")
end

-- Show brings a window into view: it shows a collapsed side, or puts a covered window in front
do
	local workspace, _, add = newWorkspace(Vector2.new(1920, 1080))
	local explorer = add("Explorer", nil, "Right")
	local console = add("Console", Vector2.new(720, 420))
	local editor = add("Script Editor", Vector2.new(820, 520))
	explorer.Open:set(true)
	workspace.Sides.Right.Tab.Activated:Fire()
	assert(explorer.Open:get() and not explorer.IsShown(), "a window on a collapsed side isn't shown")
	explorer.Show()
	assert(not workspace.Sides.Right.Hidden:get() and explorer.IsShown(), "Show opens the collapsed side")

	console.Open:set(true)
	editor.Open:set(true)
	assert(not console.IsShown() and editor.IsShown(), "the editor covers the console")
	console.Show()
	assert(console.Frame.ZIndex > editor.Frame.ZIndex and console.IsShown(), "Show puts the console in front")

	local model = add("Model Viewer", Vector2.new(380, 300))
	model.Show()
	assert(model.Open:get() and model.IsShown(), "Show opens a closed window")

	-- Only windows in front that cover it count: closing the one in front, or one elsewhere, shows it
	console.Show()
	editor.Show()
	assert(not console.IsShown(), "the editor covers the console again")
	editor.Open:set(false)
	assert(console.IsShown(), "with the editor closed, the console can be seen")
	local about = add("About", Vector2.new(340, 360))
	about.Open:set(true)
	workspace:Fit(about, Vector2.new(0, 0))
	assert(about.IsShown() and console.IsShown(), "a window in front that doesn't cover the console doesn't hide it")
end

-- A docked window that's closed and opened again goes back to its place
do
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720))
	local explorer = add("Explorer", nil, "Right")
	local properties = add("Properties", nil, "Right")
	explorer.Open:set(true)
	properties.Open:set(true)
	local windows = workspace.Sides.Right.Windows
	assert(windows[1] == explorer and windows[2] == properties, "Explorer starts above Properties")
	explorer.Open:set(false)
	explorer.Open:set(true)
	assert(windows[1] == explorer and windows[2] == properties, "Explorer goes back above Properties")
	assert(explorer.Frame.Position.Y.Offset == 0, "and is laid out at the top")
end

-- Two docked sides on a narrow screen leave some of the game between them, or only one is shown
do
	local function dockLeft(window, workspace)
		local title = find(function(object)
			return object.ClassName == "TextButton" and object.Parent == window.Frame and object.Size.Y.Offset == 30
		end)
		title.InputBegan:Fire(click)
		local drag = drags[#drags]
		-- Docking goes by the pointer: the window at the edge isn't enough, the pointer has to be in the strip
		local startX = window.Frame.Position.X.Offset
		drag.Move(Vector2.new(300, 200), Vector2.new(-startX + 10, 0))
		assert(not workspace.Hints.Preview.Visible, "the window at the edge, with the pointer far from it")
		drag.Move(Vector2.new(10, 200), Vector2.new(-startX + 10, 0))
		assert(workspace.Hints.Preview.Visible, "the pointer in the strip")
		drag.End(Vector2.new(10, 200))
		assert(not workspace.Hints.Preview.Visible, "and goes once it's dropped")
		assert(window.Docked:get() == "Left", "dragged to the left edge, it docks there")
	end

	local workspace, _, add = newWorkspace(Vector2.new(700, 600))
	local explorer = add("Explorer", nil, "Right")
	local model = add("Model Viewer", Vector2.new(380, 300))
	explorer.Open:set(true)
	model.Open:set(true)
	dockLeft(model, workspace)
	local leftX, _, leftWidth = frameBox(model)
	local rightX = frameBox(explorer)
	assert(leftX == 0 and leftX + leftWidth + 120 <= rightX, `the sides cover the game ({leftWidth}, {rightX})`)
	assert(not workspace.Sides.Right.Hidden:get(), "both sides are shown")

	local narrow, narrowGui, addNarrow = newWorkspace(Vector2.new(500, 600))
	local narrowExplorer = addNarrow("Explorer", nil, "Right")
	local narrowModel = addNarrow("Model Viewer", Vector2.new(380, 300))
	narrowExplorer.Open:set(true)
	narrowModel.Open:set(true)
	dockLeft(narrowModel, narrow)
	assert(narrow.Sides.Right.Hidden:get() and not narrow.Sides.Left.Hidden:get(), "too narrow: the other side hides")
	narrow.Sides.Right.Tab.Activated:Fire()
	assert(not narrow.Sides.Right.Hidden:get() and narrow.Sides.Left.Hidden:get(), "its tab swaps them")

	-- A side hidden only to make room comes back once there's room again
	narrowExplorer.Open:set(false)
	assert(not narrow.Sides.Left.Hidden:get(), "with the right side empty, the left side comes back")
	narrowExplorer.Open:set(true)
	assert(narrow.Sides.Left.Hidden:get(), "docking on the right hides the left side again")
	narrowGui.AbsoluteSize = Vector2.new(1280, 600)
	assert(not narrow.Sides.Left.Hidden:get(), "on a wider screen it comes back")
	assert(not narrow.Sides.Right.Hidden:get(), "and both sides show")
	narrow.Sides.Left.Tab.Activated:Fire()
	narrowGui.AbsoluteSize = Vector2.new(1300, 600)
	assert(narrow.Sides.Left.Hidden:get(), "a side hidden with its tab stays hidden")
end

-- Touch screens get larger grips and buttons, and grips sit outside the side
do
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720), true)
	local explorer = add("Explorer", nil, "Right")
	local properties = add("Properties", nil, "Right")
	explorer.Open:set(true)
	properties.Open:set(true)
	local side = workspace.Sides.Right
	local edge, split = side.Edge, side.Splits[1]
	assert(edge.Size.X.Offset >= 20 and split.Size.Y.Offset >= 20, "grips are large enough for a finger")
	local sideX = explorer.Frame.Position.X.Offset
	assert(edge.Position.X.Offset + edge.Size.X.Offset <= sideX, "the edge grip doesn't cover the windows")
	local highlight = find(function(object)
		return object.Parent == edge
	end)
	assert(highlight.BackgroundTransparency < 1, "on touch, grips show without hovering")
	assert(button(explorer, "×").Size.X.Offset >= 28, "the close button is large enough for a finger")
	assert(button(explorer).Size.X.Offset >= 28, "the resizer is large enough for a finger")

	edge.InputBegan:Fire(click)
	assert(highlight.BackgroundTransparency <= 0.3, "a grip shows clearly while it's dragged")
	drags[#drags].End(Vector2.new(0, 0))
	assert(highlight.BackgroundTransparency > 0.3, "and goes back after")
end

-- A floating window opens again where it was, although the gui starts above AbsolutePosition's space
do
	local workspace, gui, add = newWorkspace(Vector2.new(1280, 756))
	gui.AbsolutePosition = Vector2.new(0, -36) -- Ignores the inset, like Dex's guis
	local about = add("About", Vector2.new(300, 200))
	about.Open:set(true)
	local placed = about.Frame.Position
	-- Roblox measures AbsolutePosition from below the top bar
	about.Frame.AbsolutePosition = Vector2.new(placed.X.Offset, placed.Y.Offset - 36)
	about.Open:set(false)
	about.Open:set(true)
	assert(about.Frame.Position == placed, `it opens where it was ({about.Frame.Position}, was {placed})`)
	local _ = workspace
end

-- As Dex starts, docked windows are laid out where they end up, then slide in one after another
do
	local workspace, _, add = newWorkspace(Vector2.new(1280, 720))
	local explorer = add("Explorer", nil, "Right")
	local properties = add("Properties", nil, "Right")
	modules.Motion.Active = true
	table.clear(modules.Motion.Tweens)
	workspace:Enter({ explorer, properties }, 0.1)
	modules.Motion.Active = false
	assert(explorer.Open:get() and properties.Open:get(), "both windows open")
	assert(explorer.Docked:get() == "Right" and properties.Docked:get() == "Right", "and dock on their side")
	local slides = {}
	for _, tween in modules.Motion.Tweens do
		if (tween.Object == explorer.Frame or tween.Object == properties.Frame) and tween.Info.Delay then
			slides[tween.Object] = tween
		end
	end
	local first, second = slides[explorer.Frame], slides[properties.Frame]
	assert(first and second, "each window slides in")
	assert(second.Info.Delay > first.Info.Delay and first.Info.Delay == 0.1, "one after another, after the delay")
	assert(
		first.Properties.Position == explorer.Frame.Position and explorer.Frame.Position.Y.Offset == 0,
		"the Explorer slides into the top of the side"
	)
	assert(
		second.Properties.Position.Y.Offset == explorer.Frame.Size.Y.Offset,
		"and Properties into the slot under it, so the Explorer doesn't move again"
	)
	local tab = workspace.Sides.Right.Tab
	local tabSlides = {}
	for _, tween in modules.Motion.Tweens do
		if tween.Object == tab and tween.Info.Delay then
			table.insert(tabSlides, tween)
		end
	end
	assert(#tabSlides == 1, "the side's tab comes out once")
	assert(tabSlides[1].Info.Delay >= second.Info.Delay + modules.Motion.Enter.Time, "after the windows are in")

	-- With animations off they just open
	local other, _, addOther = newWorkspace(Vector2.new(1280, 720))
	local console = addOther("Console", nil, "Left")
	table.clear(modules.Motion.Tweens)
	other:Enter({ console })
	assert(console.Open:get() and console.Frame.Position.X.Offset == 0, "without animations, windows just open")
	for _, tween in modules.Motion.Tweens do
		assert(not tween.Info.Delay, "and nothing waits")
	end
end

-- The launcher
local Launcher = load("Shell", "Launcher", { game = game(false) })

--- A fake app that records what the launcher asked of it
local function app(name: string, open: boolean, shown: boolean)
	local entry = { Name = name, Open = State.value(open), Calls = {} }
	function entry.SetOpen(value)
		table.insert(entry.Calls, if value then "open" else "close")
	end
	function entry.Show()
		table.insert(entry.Calls, "show")
	end
	function entry.IsShown()
		return shown
	end
	return entry
end

local function row(text: string)
	local label = find(function(object)
		return object.ClassName == "TextLabel" and object.Text == text
	end)
	return assert(label, `no row {text}`).Parent
end

do
	local apps = {
		app("Closed", false, false),
		app("Visible", true, true),
		app("Covered", true, false),
	}
	for index = 1, 5 do
		table.insert(apps, app(`App {index}`, false, false))
	end
	local scope = Scope.new()
	local gui = instance("ScreenGui")
	gui.AbsoluteSize = Vector2.new(800, 360)
	local unloaded = 0
	local first = #made
	local launcher = Launcher(scope, gui, {
		Apps = apps,
		OnUnload = function()
			unloaded += 1
		end,
	})
	local panel = find(function(object)
		return object.ClassName == "Frame" and object.Parent == gui
	end, first)
	local height = panel.Size.Y.Offset
	assert(height > 0 and 42 + height <= 360, `the launcher fits a short screen ({height})`)
	local dexButton = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == gui and object.Text == "Dex"
	end, first)
	local shownAt = dexButton.Position
	table.clear(modules.Motion.Tweens)
	launcher.Enter(0.3)
	local drop = modules.Motion.Tweens[#modules.Motion.Tweens]
	assert(drop.Object == dexButton and drop.Info.Delay == 0.3, "the Dex button drops in after the delay")
	assert(dexButton.Position == shownAt, "back where it was")
	local unload = row("Unload Dex")
	assert(unload.Parent.ClassName == "Frame", "the settings rows don't scroll away")
	assert(row("Covered").Parent.ClassName == "ScrollingFrame", "the apps scroll")
	gui.AbsoluteSize = Vector2.new(800, 1000)
	assert(panel.Size.Y.Offset == 2 * 24 + 8 * 32 + 9 + 3 * 32 + 12, "on a tall screen everything shows, with the captions")

	local dex = find(function(object)
		return object.ClassName == "TextButton" and object.Text == "Dex"
	end, first)
	local panelOpen = { Visible = true, Closed = false, Shown = true }
	for _, entry in apps do
		dex.Activated:Fire()
		assert(panel.Visible, "the panel opens")
		row(entry.Name).Activated:Fire()
		panelOpen[entry.Name] = panel.Visible
		if panel.Visible then
			dex.Activated:Fire()
		end
	end
	assert(not panelOpen.Closed and not panelOpen.Covered, "opening or showing a window closes the panel")
	assert(panelOpen.Visible, "closing one leaves it open, to close others")
	assert(apps[1].Calls[1] == "open", "a closed app opens")
	assert(apps[2].Calls[1] == "close", "an app that can be seen closes")
	assert(apps[3].Calls[1] == "show", "an app that's open but can't be seen is brought into view")

	find(function(object)
		return object.ClassName == "TextButton" and object.Text == "Dex"
	end, first).Activated:Fire()
	assert(panel.Visible, "the button opens the panel")
	unload.Activated:Fire()
	assert(unloaded == 1 and not panel.Visible, "Unload Dex closes the panel and asks to unload")

	-- With animations, the panel fades in and out by its own transparencies, so its blur keeps working
	modules.Motion.Active = true
	table.clear(modules.Motion.Fades)
	dex.Activated:Fire()
	local fadeIn = modules.Motion.Fades[1]
	assert(fadeIn and fadeIn.Root == panel and fadeIn.Appearing and fadeIn.Info.Name == "Appear", "the panel fades in")
	assert(panel.Parent == gui and panel.Visible, "shown, in its place")
	table.clear(modules.Motion.Fades)
	dex.Activated:Fire()
	local fadeOut = modules.Motion.Fades[1]
	assert(fadeOut and not fadeOut.Appearing and fadeOut.Info.Name == "Disappear", "it fades out")
	assert(not panel.Visible, "then it's hidden")
	modules.Motion.Active = false

	local animations = row("Animations")
	local detail = find(function(object)
		return object.Parent == animations and object.TextXAlignment == "TextXAlignment.Right"
	end)
	assert(detail.Text == "On", "animations are on")
	modules.Motion.Reduced:set(true)
	assert(detail.Text == "Off (Reduce Motion)", "Roblox's Reduce Motion setting shows as off")
	animations.Activated:Fire()
	assert(modules.Motion.Enabled:get(), "and Dex's own setting can't be switched while it's on")
	modules.Motion.Reduced:set(false)
	modules.Motion.Enabled:set(false)
	assert(detail.Text == "Off", "turned off in Dex")
	modules.Motion.Enabled:set(true)
end

-- Without a switcher, the Server badge has its own strip below the view instead of covering rows
do
	local ContextSwitcher = load("Shell", "ContextSwitcher")
	local scope = Scope.new()
	local content = instance("Frame")
	local context = State.value("Client")
	local views = {}
	ContextSwitcher(scope, content, {
		Context = context,
		Build = function(_, view, name)
			views[name] = view
		end,
	})
	assert(views.Client.Size == UDim2.fromScale(1, 1), "the client view fills the window")
	context:set("Server")
	local badge = find(function(object)
		return object.ClassName == "TextLabel" and object.Text == "Server"
	end)
	assert(badge and not isInside(badge, views.Server), "the badge isn't drawn over the view")
	assert(views.Server.Size.Y.Offset <= -badge.Parent.Size.Y.Offset, "the view ends above the badge")
end

-- The loading screen says when Dex couldn't start
do
	modules.Theme.color("Accent"):set(roblox.Color3.fromRGB(92, 140, 255))
	local LoadingScreen = load("Shell", "LoadingScreen", {
		game = game(false),
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
	})
	local scope = Scope.new()
	local first = #made
	local setProgress, _, fail = LoadingScreen(scope, instance("Folder"), "NewDex")
	setProgress("Reading classes", 0.2)
	local status = find(function(object)
		return object.ClassName == "TextLabel" and object.Text == "Reading classes"
	end, first)
	assert(status.TextColor3 == "Text", "the status starts in the text color")
	fail("Dex couldn't start.")
	assert(status.Text == "Dex couldn't start." and status.TextColor3 == "Danger", "the failure shows in Danger")
	modules.Theme.Mode:set("Light")
	assert(status.TextColor3 == "Danger", "and stays Danger when the theme changes")
	local track = find(function(object)
		return object.ClassName == "Frame" and object.Size == UDim2.new(1, -40, 0, 4)
	end, first)
	assert(track and not track.Visible, "the progress bar is hidden")
end

print("ShellWindows: ok")
