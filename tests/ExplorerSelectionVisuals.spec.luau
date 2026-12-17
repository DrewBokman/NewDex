-- Run with `lune run tests/ExplorerSelectionVisuals.spec.luau` from the repository root.
-- Checks how selected UI is highlighted: Frames, whole ScreenGuis, hidden objects, and UI selected in StarterGui.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")

local State = Helpers.load("src/Dex_Client/main_NewDex/Core/State.lua")
local Scope = Helpers.load("src/Dex_Client/main_NewDex/Core/Scope.lua")
local Vector2, UDim2 = roblox.Vector2, roblox.UDim2

local function signal()
	local handlers = {}
	return {
		Connect = function(_, handler)
			table.insert(handlers, handler)
			local function disconnect()
				local index = table.find(handlers, handler)
				if index then
					table.remove(handlers, index)
				end
			end
			-- Scope cleans up what isn't an RBXScriptConnection with Destroy
			return { Disconnect = disconnect, Destroy = disconnect }
		end,
		Fire = function(_, ...)
			for _, handler in table.clone(handlers) do
				handler(...)
			end
		end,
	}
end

-- Fake instances: a tree with IsA from a list of classes, and the few methods the module uses
local CLASSES = {
	PlayerGui = { "PlayerGui", "Instance" },
	StarterGui = { "StarterGui", "Instance" },
	ScreenGui = { "ScreenGui", "LayerCollector", "GuiBase2d", "Instance" },
	Frame = { "Frame", "GuiObject", "GuiBase2d", "Instance" },
	UICorner = { "UICorner", "Instance" },
}
local Fake = {}
Fake.__index = Fake
local function fake(className: string, name: string, parent, props)
	local object = setmetatable({ ClassName = className, Name = name, Parent = parent, Children = {} }, Fake)
	for key, value in props or {} do
		object[key] = value
	end
	if parent then
		table.insert(parent.Children, object)
	end
	return object
end
function Fake:IsA(name)
	local classes = CLASSES[self.ClassName]
	return classes ~= nil and table.find(classes, name) ~= nil
end
function Fake:IsDescendantOf(ancestor)
	local current = self.Parent
	while current do
		if current == ancestor then
			return true
		end
		current = current.Parent
	end
	return false
end
function Fake:FindFirstAncestorWhichIsA(name)
	local current = self.Parent
	while current do
		if current:IsA(name) then
			return current
		end
		current = current.Parent
	end
	return nil
end
function Fake:GetChildren()
	return table.clone(self.Children)
end
function Fake:FindFirstChild(name)
	for _, child in self.Children do
		if child.Name == name then
			return child
		end
	end
	return nil
end
function Fake:FindFirstChildOfClass(className)
	for _, child in self.Children do
		if child.ClassName == className then
			return child
		end
	end
	return nil
end

-- What New makes: plain tables with their props, children parented to them
local made = {}
local function new(className: string, props, children)
	local object = {
		ClassName = className,
		Destroy = function(self)
			self.Destroyed = true
		end,
	}
	for key, value in props or {} do
		object[key] = if State.is(value) then value:get() else value
	end
	for _, child in children or {} do
		child.Parent = object
	end
	table.insert(made, object)
	return object
end

local RenderStepped = signal()
local tweens = {}
local playerGui = fake("PlayerGui", "PlayerGui")
local starterGui = fake("StarterGui", "StarterGui")
local services = {
	GuiService = {
		GetGuiInset = function()
			return Vector2.new(0, 58)
		end,
	},
	RunService = { RenderStepped = RenderStepped },
	StarterGui = starterGui,
}
local tree = { Core = { New = "New" }, Theme = { Motion = "Motion" } }
tree.Core.Parent = tree
tree.Theme.Parent = tree
local modules = {
	New = function(_, className, props, children)
		return new(className, props, children)
	end,
	Motion = {
		set = function(object, props)
			for key, value in props do
				object[key] = value
			end
		end,
		to = function(object, info, props, onDone)
			for key, value in props do
				object[key] = value
			end
			table.insert(tweens, { Object = object, Info = info, Props = props })
			if onDone then
				onDone()
			end
		end,
		stop = function() end,
		Slow = { Name = "Slow" },
		Fast = { Name = "Fast" },
	},
	Theme = {
		color = function()
			return State.value("Accent")
		end,
	},
}
local SelectionVisuals = Helpers.load("src/Dex_Client/main_NewDex/Apps/Explorer/SelectionVisuals.lua", {
	game = {
		GetService = function(_, name)
			return assert(services[name], `no fake {name}`)
		end,
	},
	require = function(target)
		if target == tree.Theme then
			return modules.Theme
		end
		return assert(modules[target], "nothing fakes that")
	end,
	script = { Parent = { Parent = { Parent = tree } } },
	typeof = function(value)
		return if getmetatable(value) == Fake then "Instance" else typeof(value)
	end,
	UDim = roblox.UDim,
	UDim2 = UDim2,
	Vector2 = Vector2,
	math = math,
	table = table,
})

local selection = { Items = State.value({}) }
SelectionVisuals(Scope.new(), playerGui, selection, { Explorer = { GuiSelectionBox = true, PartSelectionBox = true } })
local visualsGui = made[1]
assert(visualsGui.DisplayOrder >= 1_000_000_000, "drawn above any game UI")
-- As Roblox reports it: AbsolutePosition starts below the 58 pixel top bar, and a ScreenGui that ignores
-- it starts above that
visualsGui.AbsolutePosition = Vector2.new(0, -58)

-- The latest highlight frame made
local function outline()
	for index = #made, 1, -1 do
		if made[index].ClassName == "Frame" then
			return made[index]
		end
	end
	return nil
end
local function stroke(frame)
	for _, object in made do
		if object.ClassName == "UIStroke" and object.Parent == frame then
			return object
		end
	end
	return nil
end

-- A Frame in a ScreenGui that doesn't ignore the inset: tinted and outlined, moved down by the top bar
local hud = fake("ScreenGui", "Hud", playerGui, {
	Enabled = true,
	IgnoreGuiInset = false,
	AbsolutePosition = Vector2.new(0, 0),
	AbsoluteSize = Vector2.new(800, 600),
})
local panel = fake("Frame", "Panel", hud, {
	Visible = true,
	AbsolutePosition = Vector2.new(100, 50),
	AbsoluteSize = Vector2.new(200, 80),
})
selection.Items:set({ panel })
local box = outline()
assert(box.Position == UDim2.fromOffset(100, 108) and box.Size == UDim2.fromOffset(200, 80), `over the frame ({box.Position})`)
assert(box.BackgroundTransparency < 1 and stroke(box).Transparency == 0, "tinted with a solid outline")

-- In a ScreenGui that ignores the top bar too, the same: positions are all in one space
local overlay = fake("ScreenGui", "Overlay", playerGui, {
	Enabled = true,
	IgnoreGuiInset = true,
	AbsolutePosition = Vector2.new(0, -58),
	AbsoluteSize = Vector2.new(800, 658),
})
local banner = fake("Frame", "Banner", overlay, {
	Visible = true,
	AbsolutePosition = Vector2.new(20, -58), -- At the very top of the screen
	AbsoluteSize = Vector2.new(300, 40),
})
selection.Items:set({ banner })
box = outline()
assert(box.Position == UDim2.fromOffset(20, 0), `at the top of the screen ({box.Position})`)

-- Selecting something else reuses the same frame, sliding it there fast with its corners rounding to match
local first = outline()
local frameCount = #made
local rounded = fake("Frame", "Rounded", hud, {
	Visible = true,
	AbsolutePosition = Vector2.new(500, 400),
	AbsoluteSize = Vector2.new(60, 30),
})
fake("UICorner", "UICorner", rounded, { CornerRadius = roblox.UDim.new(0, 8) })
table.clear(tweens)
selection.Items:set({ rounded })
assert(#made == frameCount and outline() == first, "no new frame")
local slid, cornered = false, false
for _, tween in tweens do
	slid = slid or (tween.Object == first and tween.Info.Name == "Fast" and tween.Props.Position == UDim2.fromOffset(500, 458))
	cornered = cornered or (tween.Props.CornerRadius == roblox.UDim.new(0, 8) and tween.Info.Name == "Fast")
end
assert(slid and cornered, "it slides there and its corners animate")
table.remove(hud.Children, table.find(hud.Children, rounded))

-- A ScreenGui: the box its UI covers
local badge = fake("Frame", "Badge", hud, {
	Visible = true,
	AbsolutePosition = Vector2.new(400, 300),
	AbsoluteSize = Vector2.new(50, 50),
})
selection.Items:set({ hud })
box = outline()
assert(box.Position == UDim2.fromOffset(100, 108) and box.Size == UDim2.fromOffset(350, 300), `around its UI ({box.Size})`)
assert(box.BackgroundTransparency < 1, "shown while it's on")
table.remove(hud.Children, table.find(hud.Children, badge))

-- A ScreenGui with no UI in it isn't highlighted
local empty = fake("ScreenGui", "Empty", playerGui, { Enabled = true, IgnoreGuiInset = true })
local before = #made
selection.Items:set({ empty })
assert(#made == before, "nothing for an empty ScreenGui")

-- Hidden: a faint outline where it would be
panel.Visible = false
selection.Items:set({ panel })
box = outline()
assert(box.BackgroundTransparency == 1 and stroke(box).Transparency > 0, "a hidden frame only gets a faint outline")
panel.Visible = true
RenderStepped:Fire()
assert(box.BackgroundTransparency < 1 and stroke(box).Transparency == 0, "and a full highlight once it shows")

-- Selected in StarterGui: highlighted where the player's copy is
local template = fake("ScreenGui", "Hud", starterGui, { Enabled = true, IgnoreGuiInset = false })
local templatePanel = fake("Frame", "Panel", template, { Visible = true })
selection.Items:set({ templatePanel })
box = outline()
assert(box.Position == UDim2.fromOffset(100, 108), "the copy in the PlayerGui is highlighted")
local missing = fake("Frame", "NotCopied", template, { Visible = true })
local count = #made
selection.Items:set({ missing })
assert(#made == count, "nothing for UI that isn't on the screen")

print("ExplorerSelectionVisuals: ok")
