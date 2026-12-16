--!nocheck
-- Checks how Properties turns values into text and back (Stores/PropertyTypes), and the asset marker that
-- Data/Reflection gives asset id properties.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local Helpers = require("./Helpers")

local ROOT = "src/Dex_Client/main_NewDex"
local Enum = roblox.Enum
local Vector3, CFrame, UDim2, Font = roblox.Vector3, roblox.CFrame, roblox.UDim2, roblox.Font
local NumberSequence, NumberSequenceKeypoint = roblox.NumberSequence, roblox.NumberSequenceKeypoint
local ColorSequence, ColorSequenceKeypoint, Color3 = roblox.ColorSequence, roblox.ColorSequenceKeypoint, roblox.Color3

local GLOBALS = {}
for _, name in
	{
		"Axes",
		"BrickColor",
		"CFrame",
		"Color3",
		"ColorSequence",
		"Content",
		"Enum",
		"Faces",
		"Font",
		"NumberRange",
		"NumberSequence",
		"PhysicalProperties",
		"Ray",
		"Rect",
		"UDim",
		"UDim2",
		"Vector2",
		"Vector3",
	}
do
	GLOBALS[name] = roblox[name]
end

local PropertyTypes = Helpers.load(`{ROOT}/Stores/PropertyTypes.lua`, GLOBALS)

local function typeOf(name: string, extra: { [string]: any }?)
	local valueType = { Name = name, Category = "DataType" }
	for key, value in extra or {} do
		valueType[key] = value
	end
	return valueType
end

---------------------------------------------------------------------------------------------------
-- Asset ids: a number alone becomes rbxassetid:// for asset properties, other strings stay as typed

do
	local asset = { Name = "string", Category = "Primitive", Asset = true }
	local plain = { Name = "string", Category = "Primitive" }
	assert(PropertyTypes.parse(asset, "123") == "rbxassetid://123", "a number alone is an asset id")
	assert(PropertyTypes.parse(asset, "rbxassetid://5") == "rbxassetid://5", "an id with its prefix stays")
	assert(PropertyTypes.parse(asset, "") == "", "an empty id stays empty")
	assert(PropertyTypes.parse(plain, "123") == "123", "other strings aren't asset ids")
end

---------------------------------------------------------------------------------------------------
-- Fonts: what format shows can be read back, with the weight and style changed

do
	local fontType = typeOf("Font")
	assert(PropertyTypes.isTextEditable(fontType), "fonts can be typed")
	local original = Font.fromName("SourceSansPro", Enum.FontWeight.Regular, Enum.FontStyle.Normal)
	local text = PropertyTypes.format(fontType, original, 3)
	assert(text == "SourceSansPro, Regular, Normal", `format shows family, weight, style ({text})`)
	local same = PropertyTypes.parse(fontType, text)
	assert(same == original, `what format shows reads back as the same font ({same})`)

	local bold = PropertyTypes.parse(fontType, "SourceSansPro, bold, italic")
	assert(bold.Family == original.Family, "the family is kept")
	assert(bold.Weight == Enum.FontWeight.Bold and bold.Style == Enum.FontStyle.Italic, "weight and style ignore case")
	assert(PropertyTypes.parse(fontType, " Source Sans Pro , Semi Bold ").Weight == Enum.FontWeight.SemiBold, "and spaces")

	local legacy = PropertyTypes.parse(fontType, "Gotham")
	assert(legacy.Family == Font.fromEnum(Enum.Font.Gotham).Family, `Enum.Font names give their family ({legacy})`)
	local cloud = PropertyTypes.parse(fontType, "rbxassetid://12187365364, Heavy")
	assert(cloud.Family == "rbxassetid://12187365364" and cloud.Weight == Enum.FontWeight.Heavy, "a URI is the family")

	assert(PropertyTypes.parse(fontType, "SourceSansPro, Boldest") == nil, "an unknown weight isn't valid")
	assert(PropertyTypes.parse(fontType, "SourceSansPro, Bold, Slanted") == nil, "nor an unknown style")
	assert(PropertyTypes.parse(fontType, " , Bold") == nil, "a family is needed")
	assert(PropertyTypes.parse(fontType, "A, Bold, Italic, More") == nil, "and nothing after the style")
end

---------------------------------------------------------------------------------------------------
-- Full precision: without decimals, numbers are written so that they read back exactly

do
	local vectorType = typeOf("Vector3")
	local position = Vector3.new(10.12345, 5, 0.3)
	assert(PropertyTypes.format(vectorType, position, 3) == "10.123, 5, 0.3", "rounded for display")
	local full = PropertyTypes.format(vectorType, position)
	assert(full == "10.12345, 5, 0.3", `in full, singles are as short as they can be ({full})`)
	local edited = PropertyTypes.parse(vectorType, string.gsub(full, ", 5,", ", 6,"))
	assert(edited.X == position.X and edited.Y == 6 and edited.Z == position.Z, "editing one part keeps the others")

	local cframeType = typeOf("CFrame")
	local rotated = CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3)
	local back = PropertyTypes.parse(cframeType, PropertyTypes.format(cframeType, rotated))
	local a, b = { rotated:GetComponents() }, { back:GetComponents() }
	for index = 1, 12 do
		assert(a[index] == b[index], `a CFrame's matrix reads back exactly (component {index})`)
	end
	assert(
		#PropertyTypes.format(cframeType, rotated, 3) < #PropertyTypes.format(cframeType, rotated),
		"rounding still applies when decimals are given"
	)

	local udimType = typeOf("UDim2")
	local third = UDim2.new(1 / 3, 5, 0.5, -2)
	assert(PropertyTypes.parse(udimType, PropertyTypes.format(udimType, third)) == third, "UDim2 scales read back")

	local double = { Name = "double", Category = "Primitive" }
	assert(PropertyTypes.format(double, 0.1) == "0.1", "doubles are as short as they can be")
	assert(tonumber(PropertyTypes.format(double, 1 / 3)) == 1 / 3, "a third reads back exactly")
	assert(PropertyTypes.format(double, 10) == "10", "whole numbers have no decimals")
	assert(PropertyTypes.format(double, 1500) == "1500", "and no exponent")
	assert(PropertyTypes.format(double, 1e20) == "1e+20", "unless they're huge")
	assert(tonumber(PropertyTypes.format(double, 1.5e-30)) == 1.5e-30, "tiny numbers read back")
	assert(PropertyTypes.format(double, -0) == "0", "no negative zero")
end

---------------------------------------------------------------------------------------------------
-- Sequences are summed up instead of listing every keypoint

do
	local numberType = typeOf("NumberSequence")
	assert(PropertyTypes.format(numberType, NumberSequence.new(0.5), 3) == "0.5", "a constant sequence is its value")
	local fade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	local text = PropertyTypes.format(numberType, fade, 3)
	assert(text == "3 keypoints, 0 to 1", `a changing one says how it starts and ends ({text})`)

	local colorType = typeOf("ColorSequence")
	local red = Color3.fromRGB(255, 0, 0)
	assert(PropertyTypes.format(colorType, ColorSequence.new(red), 3) == "255, 0, 0", "a constant one is its color")
	local rainbow = ColorSequence.new({
		ColorSequenceKeypoint.new(0, red),
		ColorSequenceKeypoint.new(0.5, Color3.new(0, 1, 0)),
		ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
	})
	assert(PropertyTypes.format(colorType, rainbow, 3) == "3 colors", "a changing one counts its colors")
end

---------------------------------------------------------------------------------------------------
-- Hints and articles

do
	assert(PropertyTypes.hint({ Name = "float", Category = "Primitive" }) == "Enter a number", "numbers")
	assert(string.find(PropertyTypes.hint(typeOf("Vector3")), "3 numbers", 1, true), "vectors say how many numbers")
	assert(string.find(PropertyTypes.hint(typeOf("Font")), "Bold", 1, true), "fonts give an example")
	assert(PropertyTypes.hint(typeOf("Region3")) ~= "", "other types still say something")
	assert(PropertyTypes.withArticle("Attachment") == "an Attachment", "an before a vowel")
	assert(PropertyTypes.withArticle("BasePart") == "a BasePart", "a otherwise")
	assert(PropertyTypes.withArticle("UnionOperation") == "a UnionOperation", "U sounds like you")
end

---------------------------------------------------------------------------------------------------
-- Reflection: ContentId properties are strings marked as assets

do
	local capability = {}
	function capability:Contains()
		return true
	end
	local function property(name, engineType, scriptType)
		return {
			Name = name,
			Type = { EngineType = engineType, ScriptType = scriptType },
			Permits = { Read = capability, Write = capability },
			Display = { Category = "Data" },
		}
	end
	local reflectionService = {}
	function reflectionService:GetClasses()
		return { { Name = "Shirt", Permits = { New = capability }, Superclass = nil } }
	end
	function reflectionService:GetPropertiesOfClass(name)
		assert(name == "Shirt", "only the given class is asked for")
		return { property("ShirtTemplate", "ContentId", "string"), property("Name", "string", "string") }
	end
	local environment = {
		game = {
			GetService = function(_, name)
				assert(name == "ReflectionService", `unexpected service {name}`)
				return reflectionService
			end,
		},
		SecurityCapabilities = {
			new = function()
				return capability
			end,
			fromCurrent = function()
				return capability
			end,
		},
		Enum = { SecurityCapability = { GetEnumItems = function()
			return {}
		end } },
	}
	local modules = {}
	local function load(name)
		if not modules[name] then
			local path = `{ROOT}/Data/{name}.lua`
			local env = table.clone(environment)
			env.script = { Parent = { ClassData = "ClassData" } }
			env.require = load
			modules[name] = luau.load(fs.readFile(path), { debugName = path, environment = env })()
		end
		return modules[name]
	end
	local api = load("Reflection").FetchAPI()
	local properties = {}
	for _, entry in api.Classes.Shirt.Properties do
		properties[entry.Name] = entry
	end
	local template = properties.ShirtTemplate.ValueType
	assert(template.Name == "string" and template.Asset == true, "ContentId is a string marked as an asset")
	assert(properties.Name.ValueType.Asset == nil, "other strings aren't")
	assert(PropertyTypes.parse(template, "42") == "rbxassetid://42", "so a number alone becomes an asset id")
end

print("Properties type checks passed")
