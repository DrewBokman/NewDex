-- Run with `lune run tests/Components.spec.luau` from the repository root.
-- Runs Dex's real components (popovers, dialogs, menus, checkboxes, buttons and the value editors) on fake
-- instances, and checks what they show and do.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local Vector2, UDim, Color3 = roblox.Vector2, roblox.UDim, roblox.Color3
-- Roblox rounds offsets that aren't whole numbers, where Lune refuses them
local UDim2 = {
	new = function(xScale, xOffset, yScale, yOffset)
		return roblox.UDim2.new(xScale or 0, math.round(xOffset or 0), yScale or 0, math.round(yOffset or 0))
	end,
	fromOffset = function(x, y)
		return roblox.UDim2.fromOffset(math.round(x), math.round(y))
	end,
	fromScale = roblox.UDim2.fromScale,
}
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

local EVENTS = {
	Activated = true,
	MouseButton2Click = true,
	TouchLongPress = true,
	FocusLost = true,
	Focused = true,
	InputBegan = true,
	InputEnded = true,
	MouseButton1Down = true,
	MouseButton2Down = true,
}

-- Until layout() is called, scrolling frames have no size, like before Roblox lays them out
local pending = false
local made = {}

local absoluteSize, absolutePosition
--- A fake instance: properties are stored, events are signals, and setting a property fires its
--- GetPropertyChangedSignal. AbsolutePosition and AbsoluteSize come from Position, Size and AnchorPoint,
--- unless they're set. UIScale is ignored.
local function instance(className: string)
	local values = { ClassName = className, Visible = true, ZIndex = 1, AnchorPoint = Vector2.new(0, 0) }
	if className == "ScrollingFrame" then
		values.CanvasPosition = Vector2.new(0, 0)
	end
	if className == "TextLabel" then
		values.TextBounds = Vector2.new(40, 14)
	end
	local signals = {}
	local object = {}
	local function changed(name)
		signals[name] = signals[name] or signal()
		return signals[name]
	end
	local methods = {
		GetPropertyChangedSignal = function(_, name)
			return changed(name)
		end,
		Destroy = function()
			values.Destroyed = true
		end,
		CaptureFocus = function()
			values.Focused = true
		end,
		ReleaseFocus = function()
			values.Focused = false
		end,
		IsFocused = function()
			return values.Focused == true
		end,
	}
	setmetatable(object, {
		__index = function(_, key)
			if values[key] ~= nil then
				return values[key]
			elseif key == "AbsoluteSize" or key == "AbsoluteWindowSize" then
				return absoluteSize(object)
			elseif key == "AbsolutePosition" then
				return absolutePosition(object)
			elseif EVENTS[key] then
				return changed(`Event {key}`)
			end
			return methods[key]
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

function absoluteSize(object)
	local size, parent = object.Size, object.Parent
	if not size or (pending and object.ClassName == "ScrollingFrame") then
		return Vector2.new(0, 0)
	end
	local within = if parent then parent.AbsoluteSize else Vector2.new(0, 0)
	return Vector2.new(size.X.Offset + size.X.Scale * within.X, size.Y.Offset + size.Y.Scale * within.Y)
end

function absolutePosition(object)
	local position, parent = object.Position, object.Parent
	local origin = if parent then parent.AbsolutePosition else Vector2.new(0, 0)
	local within = if parent then parent.AbsoluteSize else Vector2.new(0, 0)
	local offset = if position
		then Vector2.new(position.X.Offset + position.X.Scale * within.X, position.Y.Offset + position.Y.Scale * within.Y)
		else Vector2.new(0, 0)
	return origin + offset - object.AnchorPoint * object.AbsoluteSize
end

--- Gives scrolling frames their size, and tells them
local function layout()
	pending = false
	for _, object in made do
		if object.ClassName == "ScrollingFrame" then
			object:GetPropertyChangedSignal("AbsoluteWindowSize"):Fire()
		end
	end
end

local modules = {}
local tree = {
	Components = {
		Button = "Button",
		Checkbox = "Checkbox",
		Corner = "Corner",
		Dialog = "Dialog",
		Icon = "Icon",
		Interaction = "Interaction",
		Label = "Label",
		Menu = "Menu",
		NumberField = "NumberField",
		Popover = "Popover",
		TextField = "TextField",
		VirtualList = "VirtualList",
		Editors = {
			BrickColorEditor = "BrickColorEditor",
			ColorEditor = "ColorEditor",
			SequenceEditor = "SequenceEditor",
		},
	},
	Core = {
		Batch = "Batch",
		Input = "Input",
		New = "New",
		Scope = "Scope",
		Sequence = "Sequence",
		State = "State",
		Window = "Window",
	},
	Theme = { Motion = "Motion", Sounds = "Sounds" },
}
tree.Components.Parent = tree
tree.Components.Editors.Parent = tree.Components
tree.Core.Parent = tree
tree.Theme.Parent = tree

local function fakeRequire(target)
	if target == tree.Theme then
		return modules.Theme
	end
	return assert(modules[target], `nothing fakes {target}`)
end

local UserInputService = {
	InputBegan = signal(),
	KeyboardEnabled = true,
	GetFocusedTextBox = function()
		return nil
	end,
}
local game = {
	GetService = function(_, name)
		return assert(({ UserInputService = UserInputService })[name], `no fake {name}`)
	end,
}

local globals = {
	BrickColor = roblox.BrickColor,
	Color3 = Color3,
	ColorSequence = roblox.ColorSequence,
	ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
	Enum = Enum,
	Instance = { new = instance },
	NumberSequence = roblox.NumberSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
	UDim = UDim,
	UDim2 = UDim2,
	Vector2 = Vector2,
	game = game,
	require = fakeRequire,
}
--- Loads a module of Dex with the fakes, from a path within main_NewDex, as if it were in folder
local function load(path: string, folder)
	local environment = table.clone(globals)
	environment.script = { Parent = folder }
	return Helpers.load(`{ROOT}{path}.lua`, environment)
end

modules.State = State
modules.New = load("Core/New", tree.Core)
modules.Sequence = load("Core/Sequence", tree.Core)
modules.Window = load("Core/Window", tree.Core)
modules.Batch = load("Core/Batch", tree.Core)
modules.Scope = load("Core/Scope", tree.Core)

local drags = {}
modules.Input = {
	isPrimary = function(input)
		return input.UserInputType == "UserInputType.MouseButton1" or input.UserInputType == "UserInputType.Touch"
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

-- Applies everything right away, like Motion does with animations off
-- Records the sounds played, by name
modules.Sounds = {
	Played = {},
	play = function(name)
		table.insert(modules.Sounds.Played, name)
	end,
}
modules.Motion = {
	Enabled = State.value(true),
	Fast = {},
	Normal = {},
	Slow = {},
	stop = function() end,
	set = function(object, properties)
		for property, value in properties do
			object[property] = value
		end
	end,
	to = function(object, _, properties, onDone)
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
}

-- Every color is different. Accent is a real blue, so its shades can be checked.
local COLORS = { "Surface", "SurfaceRaised", "Field", "Hover", "Press", "Selected", "Border", "BorderSubtle" }
for _, name in { "OnAccent", "Text", "TextMuted", "TextDisabled", "Warning", "IconTint", "Danger" } do
	table.insert(COLORS, name)
end
local colors = { Accent = State.value(Color3.fromRGB(92, 140, 255)) }
for index, name in COLORS do
	colors[name] = State.value(Color3.fromRGB(index, index, index))
end
modules.Theme = {
	Mode = State.value("Dark"),
	Font = "Font",
	FontBold = "FontBold",
	Text = { Small = 13, Body = 14, Title = 15, Display = 28 },
	Radius = { Small = UDim.new(0, 4), Medium = UDim.new(0, 6), Large = UDim.new(0, 10), Full = UDim.new(1, 0) },
	Control = 24,
	color = function(name)
		return (assert(colors[name], `unknown color {name}`))
	end,
	transparency = function()
		return 0
	end,
	glass = function() end,
	frosted = function() end,
}
local function color(name: string)
	return colors[name]:get()
end

modules.Icon = {
	new = function(scope, props)
		return modules.New(scope, "ImageLabel", props)
	end,
	setClass = function() end,
	setMisc = function() end,
}
for _, name in { "Corner", "Label", "Interaction", "TextField", "NumberField", "VirtualList", "Button", "Checkbox" } do
	modules[name] = load(`Components/{name}`, tree.Components)
end
modules.Menu = load("Components/Menu", tree.Components)
modules.Popover = load("Components/Popover", tree.Components)
modules.Dialog = load("Components/Dialog", tree.Components)
modules.ColorEditor = load("Components/Editors/ColorEditor", tree.Components.Editors)
modules.BrickColorEditor = load("Components/Editors/BrickColorEditor", tree.Components.Editors)
modules.SequenceEditor = load("Components/Editors/SequenceEditor", tree.Components.Editors)

local click = { UserInputType = "UserInputType.MouseButton1", Position = Vector2.new(0, 0) }

--- The first fake made after index that matches
local function find(check, after: number?)
	for index = (after or 0) + 1, #made do
		if check(made[index]) and not made[index].Destroyed then
			return made[index]
		end
	end
	return nil
end
local function all(check)
	local found = {}
	for _, object in made do
		if check(object) and not object.Destroyed then
			table.insert(found, object)
		end
	end
	return found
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
--- The TextButton showing text, made after index
local function button(text: string, after: number?)
	return find(function(object)
		return object.ClassName == "TextButton" and object.Text == text
	end, after)
end
local function label(text: string, after: number?)
	return find(function(object)
		return object.ClassName == "TextLabel" and object.Text == text
	end, after)
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 0.001
end

local function overlayOf(size)
	local overlay = instance("ScreenGui")
	overlay.AbsoluteSize = size
	overlay.AbsolutePosition = Vector2.new(0, 0)
	return overlay
end

--- The popover's holder frame, its scale to fit the screen, and its box on the screen
local function popoverBox(blocker)
	local holder = find(function(object)
		return object.ClassName == "Frame" and object.Parent == blocker
	end)
	local fitter = find(function(object)
		return object.ClassName == "UIScale" and object.Parent == holder
	end)
	local scaled = holder.Size.Y.Offset * fitter.Scale
	local top = holder.Position.Y.Offset - scaled / 2
	return holder, fitter, top, top + scaled
end
local function blockerAfter(start: number, overlay)
	return find(function(object)
		return object.ClassName == "TextButton" and object.Parent == overlay
	end, start)
end

-- Menus open at the pointer although Dex's guis start above it, under Roblox's top bar
do
	local overlay = overlayOf(Vector2.new(1280, 756))
	overlay.AbsolutePosition = Vector2.new(0, -36) -- Ignores the inset
	local start = #made
	modules.Menu.open(Scope.new(), overlay, {
		Items = { { Text = "Copy", OnActivated = function() end } },
		Position = Vector2.new(100, 200), -- Where the pointer is, in AbsolutePosition's space
	})
	local blocker = blockerAfter(start, overlay)
	local panel = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == blocker
	end, start)
	assert(panel.Position == UDim2.fromOffset(100, 236), `the menu opens at the pointer ({panel.Position})`)
	modules.Menu.close()
end

-- Popover: a tall editor fits a short phone screen, so Apply can be reached, and it dims the game
do
	local phone = Vector2.new(640, 300)
	local overlay = overlayOf(phone)
	local start = #made
	local applied = false
	modules.Popover(Scope.new(), overlay, {
		Title = "Color",
		Size = Vector2.new(410, 254),
		OnApply = function()
			applied = true
		end,
		Build = function() end,
	})
	local blocker = blockerAfter(start, overlay)
	assert(blocker.Modal == true, "the popover frees a locked mouse")
	assert(blocker.BackgroundTransparency < 1, "what's behind the popover is dimmed")
	local _, fitter, top, bottom = popoverBox(blocker)
	assert(fitter.Scale < 1, "the popover is scaled down")
	assert(top >= 0 and bottom <= phone.Y, `the popover fits the screen ({top}, {bottom})`)
	assert(bottom - 12 * fitter.Scale <= phone.Y, "so Apply can be reached")

	local header = find(function(object)
		return object.ClassName == "TextButton" and object.Size == UDim2.new(1, 0, 0, 34)
	end, start)
	header.InputBegan:Fire(click)
	drags[#drags].Move(nil, Vector2.new(0, -1000))
	_, _, top = popoverBox(blocker)
	assert(top >= 0, "a popover that fits can't be dragged off the top")
	drags[#drags].Move(nil, Vector2.new(0, 1000))
	_, _, top = popoverBox(blocker)
	-- Offsets are rounded, so allow a pixel
	assert(top <= phone.Y - 34 * fitter.Scale + 1 and top > phone.Y - 60, `its title bar stays on the screen ({top})`)

	overlay.AbsoluteSize = Vector2.new(1280, 720)
	local holder
	holder, fitter = popoverBox(blocker)
	assert(fitter.Scale == 1, "a larger screen shows it at its full size")
	assert(holder.Position == UDim2.fromOffset(640, 360), "and centered")

	button("Apply", start).Activated:Fire()
	assert(applied and blocker.Destroyed and blocker.BackgroundTransparency == 1, "Apply applies and closes")
end

-- Popover: on a screen too small even for the smallest scale, it can be dragged up until its bottom shows
do
	local tiny = Vector2.new(300, 150)
	local overlay = overlayOf(tiny)
	local start = #made
	modules.Popover(Scope.new(), overlay, {
		Title = "BrickColor",
		Size = Vector2.new(314, 270),
		OnApply = function() end,
		Build = function() end,
	})
	local blocker = blockerAfter(start, overlay)
	local _, _, top, bottom = popoverBox(blocker)
	assert(math.abs(top) <= 1 and bottom > tiny.Y, `it opens at the top, so its title bar shows ({top}, {bottom})`)
	local header = find(function(object)
		return object.ClassName == "TextButton" and object.Size == UDim2.new(1, 0, 0, 34)
	end, start)
	header.InputBegan:Fire(click)
	drags[#drags].Move(nil, Vector2.new(0, -1000))
	_, _, top, bottom = popoverBox(blocker)
	assert(top < 0 and math.abs(bottom - tiny.Y) <= 1, `dragged up, its bottom shows ({top}, {bottom})`)
end

-- Dialog: a slow OnSubmit shows that it's busy, can't be cancelled, and its error is shown
do
	local overlay = overlayOf(Vector2.new(1280, 720))
	local start = #made
	local release, answer, calls = false, "The server said no.", 0
	modules.Dialog(Scope.new(), overlay, {
		Title = "Rename script",
		SubmitText = "Rename",
		OnSubmit = function()
			calls += 1
			while not release do
				task.wait()
			end
			return answer
		end,
	})
	local blocker = blockerAfter(start, overlay)
	assert(blocker.Modal == true, "the dialog frees a locked mouse")
	local cancel, submit = button("Cancel", start), button("Rename", start)
	assert(cancel.TextColor3 == color("Text"), "Cancel starts enabled")

	task.spawn(function()
		submit.Activated:Fire()
	end)
	assert(submit.Text == "..." and cancel.TextColor3 == color("TextDisabled"), "busy: the buttons show it")
	submit.Activated:Fire()
	assert(calls == 1, "submitting again while busy does nothing")
	cancel.Activated:Fire()
	assert(not blocker.Destroyed, "Cancel does nothing while busy")

	release = true
	task.wait()
	task.wait()
	assert(not blocker.Destroyed, "an error keeps the dialog open")
	assert(label(answer, start) and label(answer, start).Visible, "and shows the error")
	assert(submit.Text == "Rename" and cancel.TextColor3 == color("Text"), "the buttons are back")

	answer = nil
	submit.Activated:Fire()
	task.wait()
	assert(blocker.Destroyed, "a submit without an error closes the dialog")
end

-- Menu.search: exact matches first, then ones that start with the query, then the rest
do
	local divider = { Divider = true, Text = "Deprecated" }
	local items = {
		{ Text = "MeshPart" },
		{ Text = "PartOperation" },
		{ Text = "Part" },
		divider,
		{ Text = "Partial", Disabled = true },
		{ Text = "Sound" },
	}
	local found = modules.Menu.search(items, "PART")
	local names = {}
	for _, item in found do
		table.insert(names, item.Text)
	end
	assert(table.concat(names, ",") == "Part,PartOperation,Partial,MeshPart", table.concat(names, ","))
	assert(modules.Menu.search(items, "") == items, "an empty search shows everything")
	assert(#modules.Menu.search(items, "deprecated") == 0, "dividers aren't searched")
end

-- Menu: Enter activates the highlighted match, the arrow keys move the highlight, and nothing found says so
do
	local overlay = overlayOf(Vector2.new(1280, 720))
	local activated
	local function item(text, disabled)
		return {
			Text = text,
			Disabled = disabled,
			OnActivated = function()
				activated = text
			end,
		}
	end
	local function open()
		local start = #made
		pending = true
		modules.Menu.open(Scope.new(), overlay, {
			Items = { item("MeshPart"), item("PartOperation"), item("Part"), item("Partial", true), item("Sound") },
			Position = Vector2.new(100, 100),
			Searchable = true,
		})
		layout()
		task.wait()
		local box = find(function(object)
			return object.ClassName == "TextBox"
		end, start)
		return blockerAfter(start, overlay), box, start
	end
	--- The texts of the rows that are highlighted
	local function highlighted(start)
		local texts = {}
		for _, frame in all(function(object)
			return object.ClassName == "Frame" and object.BackgroundColor3 == color("Selected") and object.Visible
		end) do
			for _, text in all(function(object)
				return object.ClassName == "TextLabel" and isInside(object, frame.Parent) and object.Text ~= ""
			end) do
				table.insert(texts, text.Text)
			end
		end
		return table.concat(texts, ",")
	end
	local function key(name)
		UserInputService.InputBegan:Fire({ KeyCode = `KeyCode.{name}`, UserInputType = "UserInputType.Keyboard" })
	end

	local blocker, box, start = open()
	assert(blocker.Modal == true, "the menu frees a locked mouse")
	assert(box:IsFocused(), "the search box has the focus")
	box.FocusLost:Fire(true)
	assert(not blocker.Destroyed and activated == nil, "Enter without a search does nothing")

	box:CaptureFocus()
	box.Text = "part"
	task.wait()
	assert(highlighted(start) == "Part", `the best match is highlighted ({highlighted(start)})`)
	key("Down")
	assert(highlighted(start) == "PartOperation", "Down moves the highlight")
	key("Down")
	assert(highlighted(start) == "MeshPart", "and skips disabled items")
	key("Down")
	assert(highlighted(start) == "MeshPart", "and stops at the end")
	key("Up")
	assert(highlighted(start) == "PartOperation", "Up moves it back")
	box.FocusLost:Fire(true)
	assert(activated == "PartOperation" and blocker.Destroyed, "Enter activates it and closes the menu")

	activated = nil
	blocker, box, start = open()
	box.Text = "PART"
	box.FocusLost:Fire(true)
	assert(activated == "Part", "Enter after typing activates the best match")

	blocker, box, start = open()
	local empty = label("No matches found", start)
	assert(empty and not empty.Visible, "the empty message is hidden while there are matches")
	box.Text = "zzz"
	assert(empty.Visible, "a search without matches says so")
	box.FocusLost:Fire(true)
	assert(not blocker.Destroyed, "and Enter does nothing")
	box.Text = ""
	assert(not empty.Visible, "clearing the search shows the items again")

	-- On a phone, the return key puts the touch keyboard away, so it mustn't activate a match
	activated = nil
	UserInputService.KeyboardEnabled = false
	blocker, box, start = open()
	box.Text = "part"
	assert(highlighted(start) == "", "without a keyboard, typing highlights nothing")
	box.FocusLost:Fire(true)
	assert(activated == nil and not blocker.Destroyed, "and the return key doesn't pick an item")
	UserInputService.KeyboardEnabled = true
	modules.Menu.close()
end

-- Checkbox: disabled looks disabled whatever its value, and a larger area toggles it
do
	local value, disabled = State.value(false), State.value(false)
	local toggled = {}
	local start = #made
	local box = modules.Checkbox(Scope.new(), {
		Value = value,
		Disabled = disabled,
		OnToggled = function(new)
			table.insert(toggled, new)
		end,
	})
	local stroke = find(function(object)
		return object.ClassName == "UIStroke" and object.Parent == box
	end, start)
	local hit = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == box
	end, start)
	assert(box.TextColor3 == color("TextMuted") and box.BackgroundTransparency == 0, "enabled looks enabled")
	assert(stroke.Color == color("Border"), "with a clear border")
	assert(hit.AbsoluteSize.X >= 28 and hit.AbsoluteSize.Y >= 26, "the area that toggles is larger than the box")
	hit.Activated:Fire()
	assert(toggled[1] == true, "it toggles")

	disabled:set(true)
	assert(box.TextColor3 == color("TextDisabled") and box.BackgroundTransparency > 0, "unchecked and disabled is faded")
	assert(stroke.Color == color("BorderSubtle"), "with a faint border")
	value:set(nil)
	assert(box.Text == "-" and box.TextColor3 == color("TextDisabled"), "mixed and disabled is faded")
	value:set(true)
	assert(box.BackgroundColor3 == color("TextDisabled"), "checked and disabled is gray")
	hit.Activated:Fire()
	assert(#toggled == 1, "disabled doesn't toggle")
end

-- Button: Primary buttons get darker when hovered and pressed
do
	local primary = modules.Button(Scope.new(), { Variant = "Primary", Props = { Text = "Apply" } })
	local accent = color("Accent")
	primary.InputBegan:Fire({ UserInputType = "UserInputType.MouseMovement" })
	local hovered = primary.BackgroundColor3
	primary.InputBegan:Fire(click)
	local pressed = primary.BackgroundColor3
	local _, _, base = accent:ToHSV()
	local _, _, hover = hovered:ToHSV()
	local _, _, press = pressed:ToHSV()
	assert(hover < base and press < hover, `hover and press are darker ({base}, {hover}, {press})`)
	assert(primary.TextColor3 == color("OnAccent"), "the text keeps its color")

	local secondary = modules.Button(Scope.new(), { Props = { Text = "Cancel" } })
	secondary.InputBegan:Fire({ UserInputType = "UserInputType.MouseMovement" })
	assert(secondary.BackgroundColor3 == color("Hover"), "Secondary buttons still hover with Hover")
end

--- Opens a NumberSequence editor and returns helpers for it
local function sequenceEditor(keypoints)
	local overlay = overlayOf(Vector2.new(1280, 720))
	local start = #made
	local result
	local sequence = roblox.NumberSequence.new(keypoints)
	modules.SequenceEditor(Scope.new(), overlay, false, sequence, function(new)
		result = new
	end)
	local area = find(function(object)
		return object.ClassName == "TextButton" and object.Size == UDim2.fromOffset(440, 170)
	end, start)
	local editor = { Area = area }
	--- The handles, in order of their keypoints
	function editor.handles()
		return all(function(object)
			return object.ClassName == "TextButton" and object.Parent == area and object.ZIndex == 4
		end)
	end
	--- Types text in the field with that label
	function editor.type(fieldLabel: string, text: string)
		local labelObject = label(fieldLabel, start)
		local box = find(function(object)
			return object.ClassName == "TextBox" and isInside(object, labelObject.Parent)
		end, start)
		box.Text = text
		box.FocusLost:Fire(true)
		return box
	end
	function editor.field(fieldLabel: string)
		local labelObject = label(fieldLabel, start)
		return find(function(object)
			return object.ClassName == "TextBox" and isInside(object, labelObject.Parent)
		end, start)
	end
	--- Presses a handle, and returns the drag
	function editor.press(index: number, input)
		editor.handles()[index].InputBegan:Fire(input or click)
		return drags[#drags]
	end
	function editor.apply()
		button("Apply", start).Activated:Fire()
		return result
	end
	function editor.button(text: string)
		return button(text, start)
	end
	function editor.hint()
		return find(function(object)
			return object.ClassName == "TextLabel" and object.Size == UDim2.fromOffset(440, 18)
		end, start)
	end
	return editor
end
local function keypoint(time, value, envelope)
	return roblox.NumberSequenceKeypoint.new(time, value, envelope or 0)
end

-- SequenceEditor: negative values are kept, shown on the graph, and editing them doesn't fail
do
	local editor = sequenceEditor({ keypoint(0, 0), keypoint(0.5, -1), keypoint(1, 0) })
	for _, handle in editor.handles() do
		local y = handle.Position.Y.Offset
		assert(y >= 0 and y <= 170, `a keypoint is drawn outside the graph ({y})`)
	end
	editor.press(2).End(Vector2.new(0, 0))
	editor.type("Time", "0.4")
	editor.type("Envelope", "0.5")
	editor.type("Value", "-2.5")
	local result = editor.apply()
	local middle = result.Keypoints[2]
	assert(near(middle.Time, 0.4) and near(middle.Value, -2.5) and near(middle.Envelope, 0.5), tostring(result))
end
do
	local editor = sequenceEditor({ keypoint(0, -1), keypoint(1, 2) })
	editor.type("Envelope", "3")
	editor.type("Envelope", "-1")
	local result = editor.apply()
	assert(result.Keypoints[1].Value == -1, "a negative value is kept")
	assert(result.Keypoints[1].Envelope == 0, "an envelope can't be negative")
end

-- SequenceEditor: the graph keeps its scale while a keypoint is dragged, then fits it when released
do
	local editor = sequenceEditor({ keypoint(0, 0), keypoint(0.5, 2.5), keypoint(1, 0) })
	local drag = editor.press(2)
	local area = editor.Area.AbsolutePosition
	local pointer = area + Vector2.new(220, 170 * 0.7)
	drag.Move(pointer)
	local handle = editor.handles()[2]
	assert(near(handle.Position.Y.Offset, 170 * 0.7), `the keypoint stays under the pointer ({handle.Position.Y.Offset})`)
	drag.End(pointer)
	assert(near(handle.Position.Y.Offset, 170 * (1 - 0.9)), "once released, the graph fits the new values")
	assert(near(editor.apply().Keypoints[2].Value, 0.9), "the value is where it was dragged to")
end

-- SequenceEditor: endpoints can't be deleted or moved in time, and refused actions say why
do
	local editor = sequenceEditor({ keypoint(0, 0), keypoint(0.5, 1), keypoint(1, 0) })
	local delete, hint = editor.button("Delete"), editor.hint()
	assert(hint.TextColor3 == color("TextMuted"), "the hint starts muted")
	assert(delete.TextColor3 == color("TextDisabled"), "Delete is grayed for the first keypoint")
	assert(editor.field("Time").TextEditable == false, "the first keypoint's time can't be edited")
	delete.Activated:Fire()
	assert(string.find(hint.Text, "can't be deleted", 1, true) and hint.TextColor3 == color("Warning"), hint.Text)
	assert(#editor.handles() == 3, "nothing was deleted")

	editor.press(2).End(Vector2.new(0, 0))
	assert(delete.TextColor3 == color("Text") and editor.field("Time").TextEditable == true, "a keypoint between them can")
	assert(hint.TextColor3 == color("TextMuted"), "selecting another keypoint clears the message")
	delete.Activated:Fire()
	assert(#editor.handles() == 2 and #editor.apply().Keypoints == 2, "Delete deletes it")
end
do
	local editor = sequenceEditor({ keypoint(0, 0), keypoint(1, 0) })
	local area = editor.Area.AbsolutePosition
	for step = 1, 25 do
		editor.Area.InputBegan:Fire({ UserInputType = "UserInputType.MouseButton1", Position = area + Vector2.new(step * 16, 80) })
	end
	assert(#editor.handles() == 20, "at most 20 keypoints")
	assert(string.find(editor.hint().Text, "at most 20", 1, true), editor.hint().Text)
end

-- SequenceEditor: handles are large, and a tap close to a keypoint selects it instead of adding one
do
	local editor = sequenceEditor({ keypoint(0, 0), keypoint(0.5, 0.5), keypoint(1, 0) })
	local handle = editor.handles()[2]
	assert(handle.AbsoluteSize.X >= 28 and handle.AbsoluteSize.Y >= 28, "handles are large enough for a finger")
	local center = handle.AbsolutePosition + handle.AbsoluteSize / 2
	local beside = center + Vector2.new(15, 15)
	local count = #drags
	editor.Area.InputBegan:Fire({ UserInputType = "UserInputType.Touch", Position = beside })
	assert(#editor.handles() == 3 and #drags == count + 1, "a tap near a keypoint drags it")
	drags[#drags].End(beside)
	assert(editor.button("Delete").TextColor3 == color("Text"), "and selects it")
	editor.Area.InputBegan:Fire({ UserInputType = "UserInputType.MouseButton1", Position = beside })
	assert(#editor.handles() == 4, "a click there adds a keypoint")
end

-- SequenceEditor: a ColorSequence opens, and its keypoints can be dragged, tapped and added
do
	local overlay = overlayOf(Vector2.new(1280, 720))
	local start = #made
	local result
	local red, blue = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
	local sequence = roblox.ColorSequence.new({
		roblox.ColorSequenceKeypoint.new(0, red),
		roblox.ColorSequenceKeypoint.new(0.5, Color3.new(0, 1, 0)),
		roblox.ColorSequenceKeypoint.new(1, blue),
	})
	modules.SequenceEditor(Scope.new(), overlay, true, sequence, function(new)
		result = new
	end)
	local area = find(function(object)
		return object.ClassName == "TextButton" and object.Size == UDim2.fromOffset(440, 60)
	end, start)
	local function handles()
		return all(function(object)
			return object.ClassName == "TextButton" and object.Parent == area and object.ZIndex == 4
		end)
	end
	assert(#handles() == 3, "a ColorSequence editor shows its keypoints")
	local origin = area.AbsolutePosition
	handles()[2].InputBegan:Fire(click)
	local drag = drags[#drags]
	drag.Move(origin + Vector2.new(440 * 0.25, 30))
	drag.End(origin + Vector2.new(440 * 0.25, 30))
	assert(near(handles()[2].Position.X.Offset, 110), "a keypoint can be dragged")

	local count = #drags
	area.InputBegan:Fire({ UserInputType = "UserInputType.Touch", Position = origin + Vector2.new(110 + 20, 50) })
	assert(#handles() == 3 and #drags == count + 1, "a tap near a keypoint drags it")
	drags[#drags].End(origin)
	area.InputBegan:Fire({ UserInputType = "UserInputType.MouseButton1", Position = origin + Vector2.new(330, 30) })
	assert(#handles() == 4, "a click adds a keypoint")

	button("Apply", start).Activated:Fire()
	assert(#result.Keypoints == 4 and near(result.Keypoints[2].Time, 0.25), tostring(result))
	assert(result.Keypoints[1].Value == red and result.Keypoints[4].Value == blue, "the colors are kept")
end

-- BrickColorEditor: it opens scrolled to the chosen color, can be searched by number, and every cell has a border
local brickColors = 0
for number = 1, 1032 do
	if roblox.BrickColor.new(number).Number == number then
		brickColors += 1
	end
end
--- Opens the editor on a color before the list has a size, then lays it out. Returns the list, the chosen
--- color's cell, and where the editor started.
local function brickColorEditor(chosen)
	local overlay = overlayOf(Vector2.new(1280, 720))
	local start = #made
	pending = true
	modules.BrickColorEditor(Scope.new(), overlay, chosen, function() end)
	local list = find(function(object)
		return object.ClassName == "ScrollingFrame"
	end, start)
	assert(list.CanvasPosition.Y == 0, "nothing scrolls before the list has a size")
	layout()
	task.wait()
	local cell = find(function(object)
		return object.ClassName == "TextButton" and object.BackgroundColor3 == chosen.Color and object.Visible
	end, start)
	return list, cell, start
end
for _, name in { "Medium stone grey", "Really red" } do
	local list, cell = brickColorEditor(roblox.BrickColor.new(name))
	local view, top = list.AbsoluteWindowSize.Y, list.CanvasPosition.Y
	local cellTop = cell.Parent.Position.Y.Offset
	assert(top > 0 and cellTop >= top and cellTop + 28 <= top + view, `{name} is in view ({cellTop}, {top})`)
	local middle = math.clamp(cellTop + 14 - view / 2, 0, math.ceil(brickColors / 10) * 28 - view)
	assert(math.abs(top - middle) <= 1, `{name} is in the middle, as far as the list allows ({cellTop}, {top})`)
end
do
	local chosen = roblox.BrickColor.new("Really red")
	local list, cell, start = brickColorEditor(chosen)
	local strokes = all(function(object)
		return object.ClassName == "UIStroke" and object.Parent.ClassName == "TextButton" and isInside(object, list)
	end)
	local accents = 0
	for _, stroke in strokes do
		if stroke.Parent.Visible then
			assert(stroke.Enabled ~= false and stroke.Thickness >= 1, "every cell has a border")
			if stroke.Color == color("Accent") then
				accents += 1
				assert(stroke.Parent == cell and stroke.Thickness == 2, "the chosen cell's is thicker")
			else
				assert(stroke.Color == color("Border"), "the others use Border")
			end
		end
	end
	assert(accents == 1, "one cell is chosen")

	local box = find(function(object)
		return object.ClassName == "TextBox"
	end, start)
	box.Text = "1004"
	task.wait()
	local shown = all(function(object)
		return object.ClassName == "TextButton" and isInside(object, list) and object.Visible and object.Parent.Visible
	end)
	assert(#shown == 1 and shown[1].BackgroundColor3 == chosen.Color, `searching by number finds it ({#shown})`)
end

-- The About window shows the credits it's given, from Data/Credits
do
	local Credits = Helpers.load(`{ROOT}Data/Credits.lua`, {})
	local About = load("Apps/About", { Parent = tree })
	local content = instance("Frame")
	content.Size = UDim2.fromOffset(340, 400)
	About(Scope.new(), content, { Version = "NewDex 1.1.1", Credits = Credits })
	local function shows(text: string): boolean
		return find(function(object)
			return object.ClassName == "TextLabel" and object.Text == text
		end) ~= nil
	end
	assert(shows("NewDex 1.1.1"), "the version")
	assert(shows("DrewBokman") and shows("Moon") and shows("xs4u"), "everyone in the credits")
	assert(shows("REMADE BY") and shows("ORIGINAL DEX"), "the sections")
	assert(shows(Credits[1].People[1][2]), "and what they did")
end

-- Explorer rows: a click's selection grows out from where the row was pressed
do
	local explorerFolder = { Parent = { Parent = tree } }
	modules.Motion.isActive = function()
		return true
	end
	local Row = load("Apps/Explorer/Row", explorerFolder)
	local part = { Name = "Part", ClassName = "Part" }
	local selected = State.value({})
	local selection = {
		Items = selected,
		Has = function(_, instance)
			return table.find(selected:get(), instance) ~= nil
		end,
	}
	local container = instance("Frame")
	container.Size = UDim2.fromOffset(200, 24)
	container.Position = UDim2.fromOffset(0, 0)
	local item = State.value(nil)
	local neighbors = {} -- Which rows next to it are selected, by offset
	Row(Scope.new(), item, container, {
		Tree = {
			HasChildren = function()
				return false
			end,
			Watch = function() end,
			IsDisabled = function()
				return false
			end,
		},
		Selection = selection,
		Draft = {},
		Renaming = State.value(nil),
		DropTarget = State.value(nil),
		OnPressed = function() end,
		OnSelected = function() end,
		OnMenu = function() end,
		OnRenamed = function() end,
		NeighborSelected = function(_, offset)
			return neighbors[offset] == true
		end,
	})
	item:set({ Instance = part, Depth = 1, Expanded = false })
	local row = find(function(object)
		return object.ClassName == "TextButton" and object.Parent == container
	end)
	local ripple = find(function(object)
		return object.ClassName == "Frame" and object.Parent == row and object.ZIndex == 0 and object.AnchorPoint.X == 0.5
	end)
	local fill = find(function(object)
		return object.ClassName == "Frame" and object.Parent == row and object.ZIndex == 0 and object.AnchorPoint.X == 0
	end)
	assert(ripple and not ripple.Visible, "no ripple before a click")

	-- Hold the animation, to see where it starts and ends
	local to, held = modules.Motion.to, nil
	modules.Motion.to = function(object, info, properties, onDone)
		if object == ripple then
			held = { Properties = properties, Done = onDone }
			return
		end
		to(object, info, properties, onDone)
	end
	-- The row is 4 pixels in, so a press at 50, 10 is at 46, 10 in it
	row.InputBegan:Fire({ UserInputType = Enum.UserInputType.MouseButton1, Position = Vector2.new(50, 10) })
	selected:set({ part })
	assert(ripple.Visible and ripple.Position == UDim2.fromOffset(46, 10), `it starts at the press ({ripple.Position})`)
	assert(ripple.Size == UDim2.fromOffset(0, 0), "as a point")
	-- A circle that reaches the farthest corner, 146 across and 14 down
	local diameter = math.ceil(2 * Vector2.new(146, 14).Magnitude)
	assert(held and held.Properties.Size == UDim2.fromOffset(diameter, diameter), "and grows in a circle past every corner")
	assert(not fill.Visible, "the selection waits")
	held.Done()
	assert(not ripple.Visible and fill.Visible, "then takes over")

	-- Selecting with the keyboard has no press to grow from
	selected:set({})
	held = nil
	selected:set({ part })
	assert(held == nil and not ripple.Visible and fill.Visible, "keyboard selection shows at once")
	modules.Motion.to = to

	-- Next to other selected rows, the selection reaches past the shared edge, so the row clips its corners
	assert(fill.Position == UDim2.fromOffset(0, 0) and fill.Size == UDim2.new(1, 0, 1, 0), "alone: rounded all round")
	neighbors[1] = true
	selected:set({ part, "below" })
	assert(fill.Position == UDim2.fromOffset(0, 0) and fill.Size == UDim2.new(1, 0, 1, 8), "square only at the bottom")
	neighbors[-1], neighbors[1] = true, nil
	selected:set({ part, "above" })
	assert(fill.Position == UDim2.fromOffset(0, -8) and fill.Size == UDim2.new(1, 0, 1, 8), "square only at the top")
	neighbors[1] = true
	selected:set({ part, "above", "below" })
	assert(fill.Position == UDim2.fromOffset(0, -8) and fill.Size == UDim2.new(1, 0, 1, 16), "square at both")
end

print("Components: all passed")
