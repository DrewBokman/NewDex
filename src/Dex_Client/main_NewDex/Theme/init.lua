-- The active theme. Theme.color returns a state, so bound properties follow mode changes automatically.
-- Glass is the dark palette on see-through panels, with Roblox's UIBlur blurring the game behind them.
-- Classic is Moon's original Dex, which old Adonis used: its own colors and square corners (see Theme.radius).

local New = require(script.Parent.Core.New)
local State = require(script.Parent.Core.State)

local rgb = Color3.fromRGB

local COLORS = {
	Dark = {
		Surface = rgb(24, 26, 31),
		SurfaceRaised = rgb(32, 34, 41),
		Field = rgb(15, 16, 20),
		Hover = rgb(40, 43, 52),
		Press = rgb(50, 54, 65),
		Selected = rgb(38, 66, 130),
		Border = rgb(48, 51, 61),
		BorderSubtle = rgb(36, 38, 46),
		Accent = rgb(92, 140, 255),
		OnAccent = rgb(255, 255, 255),
		Text = rgb(232, 234, 240),
		TextMuted = rgb(160, 166, 182),
		TextDisabled = rgb(108, 113, 128),
		Danger = rgb(255, 99, 99),
		IconTint = rgb(255, 255, 255),
		Info = rgb(120, 190, 255),
		Warning = rgb(255, 176, 92),
		CodeKeyword = rgb(248, 109, 124),
		CodeGlobal = rgb(132, 214, 247),
		CodeCall = rgb(253, 251, 172),
		CodeString = rgb(173, 241, 149),
		CodeNumber = rgb(255, 198, 0),
		CodeComment = rgb(120, 126, 142),
	},
	Glass = {
		Surface = rgb(16, 20, 30),
		SurfaceRaised = rgb(26, 31, 44),
		Field = rgb(8, 10, 16),
		Hover = rgb(60, 70, 96),
		Press = rgb(74, 86, 116),
		Selected = rgb(56, 88, 160),
		Border = rgb(98, 112, 146),
		BorderSubtle = rgb(58, 66, 88),
		Accent = rgb(120, 162, 255),
		OnAccent = rgb(255, 255, 255),
		Text = rgb(240, 243, 250),
		TextMuted = rgb(176, 184, 204),
		TextDisabled = rgb(122, 130, 150),
		Danger = rgb(255, 112, 112),
		IconTint = rgb(255, 255, 255),
		Info = rgb(130, 196, 255),
		Warning = rgb(255, 186, 104),
		CodeKeyword = rgb(248, 109, 124),
		CodeGlobal = rgb(132, 214, 247),
		CodeCall = rgb(253, 251, 172),
		CodeString = rgb(173, 241, 149),
		CodeNumber = rgb(255, 198, 0),
		CodeComment = rgb(130, 138, 158),
	},
	-- The colors of Moon's Dex (Settings.Theme in its main.lua), which old Adonis used
	Classic = {
		Surface = rgb(45, 45, 45), -- Main2
		SurfaceRaised = rgb(52, 52, 52), -- Main1
		Field = rgb(38, 38, 38), -- TextBox
		Hover = rgb(60, 60, 60), -- Button, which Explorer rows show on hover
		Press = rgb(40, 40, 40), -- ButtonPress
		Selected = rgb(11, 90, 175), -- ListSelection
		Border = rgb(33, 33, 33), -- Outline1
		BorderSubtle = rgb(32, 32, 32), -- Menu
		Accent = rgb(0, 170, 255), -- The line under the open app in its menu
		OnAccent = rgb(255, 255, 255),
		Text = rgb(255, 255, 255), -- Text
		TextMuted = rgb(204, 204, 204), -- Syntax.Text
		TextDisabled = rgb(100, 100, 100), -- PlaceholderText
		Danger = rgb(255, 0, 0), -- Important
		IconTint = rgb(255, 255, 255),
		Info = rgb(97, 161, 241), -- Syntax.LocalProperty
		Warning = rgb(255, 198, 0), -- Syntax.Number
		CodeKeyword = rgb(248, 109, 124), -- Syntax.Keyword
		CodeGlobal = rgb(132, 214, 247), -- Syntax.BuiltIn
		CodeCall = rgb(253, 251, 172), -- Syntax.FunctionName
		CodeString = rgb(173, 241, 149), -- Syntax.String
		CodeNumber = rgb(255, 198, 0), -- Syntax.Number
		CodeComment = rgb(102, 102, 102), -- Syntax.Comment
	},
	Light = {
		Surface = rgb(250, 251, 253),
		SurfaceRaised = rgb(255, 255, 255),
		Field = rgb(240, 242, 246),
		Hover = rgb(230, 233, 240),
		Press = rgb(218, 222, 232),
		Selected = rgb(196, 215, 255),
		Border = rgb(205, 210, 220),
		BorderSubtle = rgb(224, 227, 234),
		Accent = rgb(45, 98, 226),
		OnAccent = rgb(255, 255, 255),
		Text = rgb(27, 30, 38),
		TextMuted = rgb(84, 91, 107),
		TextDisabled = rgb(100, 106, 120),
		Danger = rgb(200, 40, 40),
		IconTint = rgb(150, 152, 162), -- The icons are made for dark backgrounds
		Info = rgb(20, 110, 190),
		Warning = rgb(176, 92, 0),
		CodeKeyword = rgb(190, 40, 70),
		CodeGlobal = rgb(0, 110, 160),
		CodeCall = rgb(120, 90, 0),
		CodeString = rgb(30, 120, 40),
		CodeNumber = rgb(160, 95, 0),
		CodeComment = rgb(120, 126, 140),
	},
}

-- UIBlur is new and may not exist on every client: without it, Glass panels are nearly opaque
-- so text stays readable over the game.
local BLUR_CLASS = "UIBlur"
local blurSupported = pcall(function()
	Instance.new(BLUR_CLASS):Destroy()
end)

-- How see-through each color is as a background in Glass (0 is opaque). Colors not listed are opaque,
-- like Field, so code and logs stay easy to read. Panels let little through, so muted text stays
-- readable even over a bright game.
local GLASS_FILL = if blurSupported
	then { Surface = 0.18, SurfaceRaised = 0.12, Hover = 0.35, Press = 0.25 }
	else { Surface = 0.06, SurfaceRaised = 0.04 }

local Theme = {
	Mode = State.value("Dark"),
	Modes = { "Dark", "Light", "Glass", "Classic" },
	BlurSupported = blurSupported,
	Font = Enum.Font.BuilderSans,
	FontBold = Enum.Font.BuilderSansBold,
	Text = { Small = 13, Body = 14, Title = 15, Display = 28 },
	Radius = { Small = UDim.new(0, 4), Medium = UDim.new(0, 6), Large = UDim.new(0, 10), Full = UDim.new(1, 0) },
	Control = 24,
}

local colors = {}
for name, color in COLORS.Dark do
	colors[name] = State.value(color)
end
Theme.Mode:onChange(function(mode)
	-- Together, so nothing is drawn with some of the old mode's colors
	State.batch(function()
		for name, color in COLORS[mode] do
			colors[name]:set(color)
		end
	end)
end)

--- Returns a State, errors if the color doesn't exist
function Theme.color(name: string)
	return colors[name] or error(`Unknown theme color {name}`, 2)
end

--- The current code colors as hex, by kind ("Keyword", "String", ...), for Core.Highlighter
function Theme.codeColors(): { [string]: string }
	local result = {}
	for name, color in colors do
		local kind = string.match(name, "^Code(%a+)$")
		if kind then
			result[kind] = color:get():ToHex()
		end
	end
	return result
end

--- The corner radius for a size ("Small", "Medium", "Large" or "Full") in the current mode. Classic is square,
--- except Full, which makes pills and dots.
function Theme.radius(size: string): UDim
	if Theme.Mode:get() == "Classic" and size ~= "Full" then
		return UDim.new(0, 0)
	end
	return Theme.Radius[size]
end

--- The background transparency for a color in the current mode: 0 except in Glass
function Theme.transparency(name: string?): number
	return if Theme.Mode:get() == "Glass" and name then GLASS_FILL[name] or 0 else 0
end

--- The next mode after the current one, for a control that cycles through them
function Theme.nextMode(): string
	local index = table.find(Theme.Modes, Theme.Mode:get()) or 0
	return Theme.Modes[index % #Theme.Modes + 1]
end

--- Makes a panel's background follow the mode: see-through with a UIBlur behind it in Glass,
--- opaque otherwise. color is the panel's background color name ("Surface" or "SurfaceRaised").
function Theme.glass(scope, panel: GuiObject, color: string)
	scope:Add(Theme.Mode:observe(function()
		panel.BackgroundTransparency = Theme.transparency(color)
	end))
	if blurSupported then
		New(scope, BLUR_CLASS, {
			Enabled = State.computed(scope, { Theme.Mode }, function(mode)
				return mode == "Glass"
			end),
			Strength = (Enum :: any).UIBlurStrength.Heavy,
			Parent = panel,
		})
	end
end

-- How much of the blurred game menus let through: in Dark and Light, and in Glass, where they're a
-- little clearer than Glass panels. None without UIBlur, which keeps their text readable.
local FROSTED_FILL = if blurSupported then 0.32 else 0
local FROSTED_GLASS_FILL = if blurSupported then 0.38 else GLASS_FILL.SurfaceRaised

--- Like glass, but blurred in every mode: menus are frosted in Dark and Light too, and in Glass they
--- look like the other Glass panels.
function Theme.frosted(scope, panel: GuiObject, color: string)
	scope:Add(Theme.Mode:observe(function(mode)
		panel.BackgroundTransparency = if mode == "Glass"
			then math.max(FROSTED_GLASS_FILL, Theme.transparency(color))
			else FROSTED_FILL
	end))
	if blurSupported then
		New(scope, BLUR_CLASS, {
			Strength = (Enum :: any).UIBlurStrength.Heavy,
			Parent = panel,
		})
	end
end

-- How much of the game translucent panels let through, and the lightest blur behind them that Roblox has.
-- Nearly opaque without UIBlur, so text stays readable over the game.
local TRANSLUCENT_FILL = if blurSupported then 0.28 else 0.06
local BLURRED_FILL = if blurSupported then 0.15 else 0.06 -- Heavily blurred, but only slightly see-through
local LIGHT_BLUR = nil
pcall(function()
	local strengths = (Enum :: any).UIBlurStrength
	for _, name in { "Light", "Low", "Medium" } do
		local found, item = pcall(function()
			return strengths[name]
		end)
		if found and item then
			LIGHT_BLUR = item
			break
		end
	end
end)

--- Makes a panel see-through with a very slight blur of the game behind it, in every mode, or a heavy one
--- if heavy is true. In Glass it's at least as see-through as other Glass panels.
function Theme.translucent(scope, panel: GuiObject, color: string, heavy: boolean?)
	local fill = if heavy then BLURRED_FILL else TRANSLUCENT_FILL
	scope:Add(Theme.Mode:observe(function(mode)
		panel.BackgroundTransparency = if mode == "Glass" then math.max(fill, Theme.transparency(color)) else fill
	end))
	if blurSupported then
		local blur = New(scope, BLUR_CLASS, { Parent = panel })
		if heavy then
			blur.Strength = (Enum :: any).UIBlurStrength.Heavy
		elseif LIGHT_BLUR then
			pcall(function()
				(blur :: any).Strength = LIGHT_BLUR
			end)
		end
	end
end

return Theme
