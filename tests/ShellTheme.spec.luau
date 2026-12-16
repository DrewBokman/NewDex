-- Run with `lune run tests/ShellTheme.spec.luau` from the repository root.
-- Checks that text stays readable in every theme, and that Motion follows Roblox's Reduce Motion setting.
local Helpers = require("./Helpers")
local State = require("../src/Dex_Client/main_NewDex/Core/State")

local THEME = "src/Dex_Client/main_NewDex/Theme/init.lua"
local MOTION = "src/Dex_Client/main_NewDex/Theme/Motion.lua"

--- Loads Theme with UIBlur available or not. Colors are { r, g, b }.
local function loadTheme(hasBlur: boolean)
	return Helpers.load(THEME, {
		script = { Parent = { Core = { State = "State", New = "New" } } },
		require = function(target)
			return if target == "State" then State else function() end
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
	})
end

--- WCAG contrast ratio between two { r, g, b } colors
local function contrast(a, b): number
	local function luminance(color)
		local total = 0
		for index, weight in { 0.2126, 0.7152, 0.0722 } do
			local channel = color[index] / 255
			channel = if channel <= 0.03928 then channel / 12.92 else ((channel + 0.055) / 1.055) ^ 2.4
			total += weight * channel
		end
		return total
	end
	local high, low = math.max(luminance(a), luminance(b)), math.min(luminance(a), luminance(b))
	return (high + 0.05) / (low + 0.05)
end

--- color drawn transparency see-through over backdrop
local function over(color, transparency: number, backdrop)
	local result = {}
	for index = 1, 3 do
		result[index] = color[index] * (1 - transparency) + backdrop[index] * transparency
	end
	return result
end

local BACKGROUNDS = { "Surface", "SurfaceRaised", "Field" }

local Theme = loadTheme(true)
local function color(name: string)
	return Theme.color(name):get()
end

-- Each kind of text is easier to read than the next one down, in every mode
for _, mode in Theme.Modes do
	Theme.Mode:set(mode)
	for _, background in BACKGROUNDS do
		local text = contrast(color("Text"), color(background))
		local muted = contrast(color("TextMuted"), color(background))
		local disabled = contrast(color("TextDisabled"), color(background))
		assert(text > muted and muted > disabled, `{mode}: text colors are out of order on {background}`)
		assert(muted >= 4.5, `{mode}: TextMuted is hard to read on {background} ({muted})`)
	end
end

-- Light's TextDisabled is used for timestamps, line numbers and empty lists, so it has to be readable
Theme.Mode:set("Light")
for _, background in BACKGROUNDS do
	local ratio = contrast(color("TextDisabled"), color(background))
	assert(ratio >= 4.5, `Light TextDisabled is hard to read on {background} ({ratio})`)
end

-- Glass: fields stay opaque like everywhere else, and panels let little enough through that muted
-- text stays readable even over a white game
Theme.Mode:set("Glass")
assert(Theme.transparency("Field") == 0, "Glass fields are opaque, as nothing makes them see-through")
local white = { 255, 255, 255 }
for _, panel in { "Surface", "SurfaceRaised" } do
	local transparency = Theme.transparency(panel)
	assert(transparency > 0.1, `Glass {panel} should still be see-through`)
	local shown = over(color(panel), transparency, white)
	for _, text in { "Text", "TextMuted" } do
		local ratio = contrast(color(text), shown)
		assert(ratio >= 4.5, `Glass {text} is hard to read on {panel} over a bright game ({ratio})`)
	end
end

-- Motion: Reduced follows Roblox's setting, and animations stop while it's on
local reducedSignal = { handlers = {} }
function reducedSignal:Connect(handler)
	table.insert(self.handlers, handler)
end
local GuiService = { ReducedMotionEnabled = false }
function GuiService.GetPropertyChangedSignal(_, name)
	assert(name == "ReducedMotionEnabled", `unexpected property {name}`)
	return reducedSignal
end
local Motion = Helpers.load(MOTION, {
	game = {
		GetService = function(_, name)
			return if name == "GuiService" then GuiService else {}
		end,
	},
	script = { Parent = { Parent = { Core = { State = "State" } } } },
	require = function()
		return State
	end,
	Enum = {
		EasingDirection = { Out = "Out" },
		EasingStyle = { Quad = "Quad", Quart = "Quart" },
	},
	TweenInfo = { new = function() end },
})
assert(Motion.Reduced:get() == false and Motion.isActive(), "animations play by default")
GuiService.ReducedMotionEnabled = true
for _, handler in reducedSignal.handlers do
	handler()
end
assert(Motion.Reduced:get() == true, "Reduced follows Roblox's Reduce Motion setting")
assert(not Motion.isActive() and Motion.Enabled:get(), "Reduce Motion stops animations but keeps Dex's setting")

print("ShellTheme: ok")
