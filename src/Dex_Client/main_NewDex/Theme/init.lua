-- The active theme. Theme.color returns a state, so bound properties follow mode changes automatically.
-- Glass is the dark palette on see-through panels, with Roblox's UIBlur blurring the game behind them.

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
	Modes = { "Dark", "Light", "Glass" },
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
	for name, color in COLORS[mode] do
		colors[name]:set(color)
	end
end)

--- Returns a State, errors if the color doesn't exist
function Theme.color(name: string)
	return colors[name] or error(`Unknown theme color {name}`, 2)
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

-- Menus in Dark and Light let this much of the blurred game through (none without UIBlur)
local FROSTED_FILL = if blurSupported then 0.14 else 0

--- Like glass, but blurred in every mode: menus are frosted in Dark and Light too, and in Glass they
--- look like the other Glass panels.
function Theme.frosted(scope, panel: GuiObject, color: string)
	scope:Add(Theme.Mode:observe(function(mode)
		panel.BackgroundTransparency = if mode == "Glass" then Theme.transparency(color) else FROSTED_FILL
	end))
	if blurSupported then
		New(scope, BLUR_CLASS, {
			Strength = (Enum :: any).UIBlurStrength.Heavy,
			Parent = panel,
		})
	end
end

return Theme
