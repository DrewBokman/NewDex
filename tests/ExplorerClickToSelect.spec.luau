-- Run with `lune run tests/ExplorerClickToSelect.spec.luau` from the repository root.
-- Checks that clicking the game's own UI selects it, that clicks on Dex select nothing, and that the world
-- is still clicked through invisible frames.
local Helpers = require("./Helpers")

local function signal()
	local handlers = {}
	return {
		Connect = function(_, handler)
			table.insert(handlers, handler)
			return { Disconnect = function() end }
		end,
		Fire = function(_, ...)
			for _, handler in handlers do
				handler(...)
			end
		end,
	}
end

-- Fake GUI objects: ClassName, a ScreenGui they're in, and a few properties
local CLASSES = {
	TextButton = { "TextButton", "GuiButton", "GuiObject" },
	Frame = { "Frame", "GuiObject" },
	TextLabel = { "TextLabel", "GuiObject" },
}
local function gui(className: string, screen: string, props)
	local object = {
		ClassName = className,
		BackgroundTransparency = 0,
		Screen = { Name = screen },
	}
	for name, value in props or {} do
		object[name] = value
	end
	function object.IsA(self, name)
		return table.find(CLASSES[self.ClassName], name) ~= nil
	end
	function object.FindFirstAncestorWhichIsA(self)
		return self.Screen
	end
	return object
end

local atPointer = {} -- What GetGuiObjectsAtPosition returns, front first
local playerGui = {
	GetGuiObjectsAtPosition = function()
		return atPointer
	end,
}
local part = { Name = "Part" }
local mouse = { Target = part }
local Players = {
	LocalPlayer = {
		GetMouse = function()
			return mouse
		end,
		FindFirstChildOfClass = function()
			return playerGui
		end,
	},
}
local UserInputService = { InputBegan = signal(), TouchTap = signal() }
local Enum = { UserInputType = { MouseButton1 = "MouseButton1", Touch = "Touch" } }

local ClickToSelect = Helpers.load("src/Dex_Client/main_NewDex/Apps/Explorer/ClickToSelect.lua", {
	Enum = Enum,
	game = {
		GetService = function(_, name)
			return ({ Players = Players, UserInputService = UserInputService, Workspace = {} })[name]
		end,
	},
	pcall = pcall,
	string = string,
	table = table,
})

local selected = {}
local contexts = {
	Select = function(_, instance)
		table.insert(selected, instance)
	end,
}
local scope = {
	Connect = function(_, event, handler)
		event:Connect(handler)
	end,
}
ClickToSelect(scope, contexts, { Explorer = { ClickToSelect = true } })

local function click(processed: boolean)
	table.clear(selected)
	UserInputService.InputBegan:Fire({ UserInputType = "MouseButton1", Position = { X = 10, Y = 10 } }, processed)
	return selected[1]
end

-- The game's button is selected, in front of the world
local button = gui("TextButton", "ShopGui")
atPointer = { button }
assert(click(true) == button, "the game's own button")

-- Dex in front: nothing, not even what's behind it
atPointer = { gui("Frame", "Dex_Shell"), button }
assert(click(true) == nil, "clicks on Dex select nothing")
-- Dex's highlight over a selected button lets the click through to it
atPointer = { gui("Frame", "NewDex_SelectionVisuals"), button }
assert(click(true) == button, "through the highlight")

-- An invisible frame over the screen doesn't stop clicks on the world
atPointer = { gui("Frame", "HudGui", { BackgroundTransparency = 1 }) }
assert(click(false) == part, "the world behind an invisible frame")
-- But text on a see-through label counts
local label = gui("TextLabel", "HudGui", { BackgroundTransparency = 1, Text = "Coins", TextTransparency = 0 })
atPointer = { label }
assert(click(false) == label, "a label with text")

-- Nothing at the pointer: the world, unless Roblox's own UI took the click
atPointer = {}
assert(click(false) == part, "the world")
assert(click(true) == nil, "not through Roblox's UI")

print("ExplorerClickToSelect: ok")
