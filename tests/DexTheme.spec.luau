-- Run with `lune run tests/DexTheme.spec.luau` from the repository root.
-- Checks the theme modes and Glass, with and without Roblox's UIBlur.
local Helpers = require("./Helpers")
local State = require("../src/Dex_Client/main_NewDex/Core/State")

local THEME = "src/Dex_Client/main_NewDex/Theme/init.lua"

--- Loads Theme with UIBlur available or not. Returns Theme and the instances New made.
local function loadTheme(hasBlur: boolean)
	local made = {}
	-- New(scope, className, props): records the instance and applies States like the real one
	local function New(scope, className, props)
		local instance = { ClassName = className }
		for property, value in props do
			if State.is(value) then
				value:observe(function(current)
					instance[property] = current
				end)
			else
				instance[property] = value
			end
		end
		table.insert(made, instance)
		return instance
	end
	local script = { Parent = { Core = { State = "State", New = "New" } } }
	local Theme = Helpers.load(THEME, {
		script = script,
		require = function(target)
			return if target == "State" then State else New
		end,
		Color3 = {
			fromRGB = function(r, g, b)
				return { r, g, b }
			end,
		},
		Enum = { Font = {}, UIBlurStrength = { Heavy = "Heavy" } },
		UDim = { new = function() end },
		Instance = {
			new = function(className)
				assert(hasBlur and className == "UIBlur", `no {className}`)
				return { Destroy = function() end }
			end,
		},
		error = error,
		pcall = pcall,
		table = table,
		pairs = pairs,
		next = next,
	})
	return Theme, made
end

local scope = { Add = function(_, value)
	return value
end }

-- With UIBlur
local Theme, made = loadTheme(true)
assert(Theme.BlurSupported, "UIBlur should be found")
assert(table.find(Theme.Modes, "Glass"), "Glass is a mode")

-- Every color exists in every mode
for _, mode in Theme.Modes do
	Theme.Mode:set(mode)
	for _, name in { "Surface", "SurfaceRaised", "Text", "Accent", "Border", "Selected", "CodeComment" } do
		assert(Theme.color(name):get() ~= nil, `{mode} has no {name}`)
	end
end

-- The switcher cycles through every mode and back
Theme.Mode:set("Dark")
local seen = {}
for _ = 1, #Theme.Modes do
	Theme.Mode:set(Theme.nextMode())
	seen[Theme.Mode:get()] = true
end
assert(Theme.Mode:get() == "Dark", "nextMode should come back to the first mode")
for _, mode in Theme.Modes do
	assert(seen[mode], `nextMode skipped {mode}`)
end

-- Opaque outside Glass, see-through in it
for _, mode in { "Dark", "Light" } do
	Theme.Mode:set(mode)
	assert(Theme.transparency("Surface") == 0, `{mode} panels should be opaque`)
end
Theme.Mode:set("Glass")
assert(Theme.transparency("Surface") > 0.1, "Glass panels should be see-through")
assert(Theme.transparency("Accent") == 0, "colors Glass doesn't list stay opaque")
assert(Theme.transparency(nil) == 0, "no color is opaque")

-- A glass panel follows the mode and gets a UIBlur that's on only in Glass
Theme.Mode:set("Dark")
local panel = { BackgroundTransparency = 0 }
Theme.glass(scope, panel, "Surface")
local blur = made[#made]
assert(blur and blur.ClassName == "UIBlur" and blur.Parent == panel, "glass should add a UIBlur to the panel")
assert(blur.Enabled == false and panel.BackgroundTransparency == 0, "no blur outside Glass")
Theme.Mode:set("Glass")
assert(blur.Enabled == true and panel.BackgroundTransparency > 0.1, "blur and see-through in Glass")
Theme.Mode:set("Light")
assert(blur.Enabled == false and panel.BackgroundTransparency == 0, "blur off again after Glass")

-- A frosted panel, like a menu, is blurred and a little see-through in every mode
Theme.Mode:set("Dark")
local menu = { BackgroundTransparency = 0 }
Theme.frosted(scope, menu, "SurfaceRaised")
local menuBlur = made[#made]
assert(menuBlur.ClassName == "UIBlur" and menuBlur.Parent == menu, "frosted should add a UIBlur to the panel")
assert(menuBlur.Enabled ~= false, "and keep it on")
local frostedDark = menu.BackgroundTransparency
assert(frostedDark > 0 and frostedDark < 0.3, "a little see-through in Dark")
Theme.Mode:set("Light")
assert(menu.BackgroundTransparency == frostedDark, "the same in Light")
Theme.Mode:set("Glass")
assert(menu.BackgroundTransparency == Theme.transparency("SurfaceRaised"), "and like other panels in Glass")

-- Without UIBlur: Glass still works, nearly opaque, and nothing is created
local Fallback, fallbackMade = loadTheme(false)
assert(not Fallback.BlurSupported, "UIBlur shouldn't be found")
Fallback.Mode:set("Glass")
local surface = Fallback.transparency("Surface")
assert(surface > 0 and surface < 0.1, "without blur, Glass panels should stay nearly opaque")
local plain = { BackgroundTransparency = 0 }
Fallback.glass(scope, plain, "Surface")
assert(#fallbackMade == 0, "no UIBlur without support")
assert(plain.BackgroundTransparency == surface, "the panel still follows Glass")
Fallback.Mode:set("Dark")
local plainMenu = { BackgroundTransparency = 1 }
Fallback.frosted(scope, plainMenu, "SurfaceRaised")
assert(#fallbackMade == 0 and plainMenu.BackgroundTransparency == 0, "without blur, menus stay opaque")

print("DexTheme: ok")
