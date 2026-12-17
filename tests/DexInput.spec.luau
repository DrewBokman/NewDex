--!strict
-- Run with `lune run tests/DexInput.spec.luau` from the repository root.
-- Checks that Dex's Ctrl shortcuts take ⌘ on a Mac, which Roblox reports as the Super keys.
local Helpers = require("./Helpers")

local held = {}
local UserInputService = {
	IsKeyDown = function(_, key)
		return held[key] == true
	end,
}
-- Enum.KeyCode.X is the string "KeyCode.X"
local Enum = setmetatable({}, {
	__index = function(_, enum)
		return setmetatable({}, {
			__index = function(_, item)
				return `{enum}.{item}`
			end,
		})
	end,
})
local Input = Helpers.load("src/Dex_Client/main_NewDex/Core/Input.lua", {
	Enum = Enum,
	game = {
		GetService = function()
			return UserInputService
		end,
	},
})

assert(not Input.isCtrlDown(), "nothing held")
for _, key in { "LeftControl", "RightControl", "LeftSuper", "RightSuper" } do
	held[`KeyCode.{key}`] = true
	assert(Input.isCtrlDown(), `{key} counts as Ctrl`)
	held[`KeyCode.{key}`] = nil
end
held["KeyCode.LeftShift"] = true
assert(not Input.isCtrlDown(), "Shift doesn't")

print("DexInput: ok")
