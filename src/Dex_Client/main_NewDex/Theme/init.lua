-- The active theme. Theme.color returns a state, so bound properties follow mode changes automatically.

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
		TextDisabled = rgb(140, 147, 162),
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

local Theme = {
	Mode = State.value("Dark"),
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

return Theme
