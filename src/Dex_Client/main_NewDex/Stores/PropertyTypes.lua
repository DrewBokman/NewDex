local PropertyTypes = {}

local NUMBERS = { int = true, int64 = true, float = true, double = true }
local FACES = { "Back", "Bottom", "Front", "Left", "Right", "Top" }
local AXES = { "X", "Y", "Z" }
local PHYSICAL = { "Density", "Friction", "Elasticity", "FrictionWeight", "ElasticityWeight", "AcousticAbsorption" }

local function components(typeName: string, names: { string })
	local result = {}
	for index, name in names do
		result[index] = { Name = name, Type = typeName }
	end
	return result
end

-- In display order
local COMPONENTS = {
	Vector2 = components("float", { "X", "Y" }),
	Vector3 = components("float", AXES),
	UDim = { { Name = "Scale", Type = "float" }, { Name = "Offset", Type = "int" } },
	UDim2 = components("UDim", { "X", "Y" }),
	CFrame = components("Vector3", { "Position", "RightVector", "UpVector", "LookVector" }),
	Rect = components("Vector2", { "Min", "Max" }),
	PhysicalProperties = components("float", PHYSICAL),
	Ray = components("Vector3", { "Origin", "Direction" }),
	NumberRange = components("float", { "Min", "Max" }),
	Faces = components("bool", FACES),
	Axes = components("bool", AXES),
}

local COMPOSE = {
	Vector2 = function(get)
		return Vector2.new(get("X"), get("Y"))
	end,
	Vector3 = function(get)
		return Vector3.new(get("X"), get("Y"), get("Z"))
	end,
	UDim = function(get)
		return UDim.new(get("Scale"), get("Offset"))
	end,
	UDim2 = function(get)
		return UDim2.new(get("X"), get("Y"))
	end,
	CFrame = function(get)
		return CFrame.fromMatrix(get("Position"), get("RightVector"), get("UpVector"), -get("LookVector"))
	end,
	Rect = function(get)
		return Rect.new(get("Min"), get("Max"))
	end,
	PhysicalProperties = function(get)
		-- selene: allow(incorrect_standard_library_use)
		return PhysicalProperties.new(
			get("Density"),
			get("Friction"),
			get("Elasticity"),
			get("FrictionWeight"),
			get("ElasticityWeight"),
			get("AcousticAbsorption")
		)
	end,
	Ray = function(get)
		return Ray.new(get("Origin"), get("Direction"))
	end,
	NumberRange = function(get)
		return NumberRange.new(get("Min"), get("Max"))
	end,
	Faces = function(get)
		local faces = {}
		for _, name in FACES do
			if get(name) then
				table.insert(faces, (Enum.NormalId :: any)[name])
			end
		end
		return Faces.new(table.unpack(faces))
	end,
	Axes = function(get)
		local axes = {}
		for _, name in AXES do
			if get(name) then
				table.insert(axes, (Enum.Axis :: any)[name])
			end
		end
		return Axes.new(table.unpack(axes))
	end,
}

PropertyTypes.ATTRIBUTE_TYPES = {
	"string",
	"boolean",
	"number",
	"UDim",
	"UDim2",
	"BrickColor",
	"Color3",
	"Vector2",
	"Vector3",
	"CFrame",
	"NumberSequence",
	"ColorSequence",
	"NumberRange",
	"Rect",
}

local ATTRIBUTE_DEFAULTS = {
	string = "",
	boolean = false,
	number = 0,
	UDim = UDim.new(),
	UDim2 = UDim2.new(),
	BrickColor = BrickColor.new("Medium stone grey"),
	Color3 = Color3.new(1, 1, 1),
	Vector2 = Vector2.zero,
	Vector3 = Vector3.zero,
	CFrame = CFrame.identity,
	NumberSequence = NumberSequence.new(1),
	ColorSequence = ColorSequence.new(Color3.new(1, 1, 1)),
	NumberRange = NumberRange.new(0),
	Rect = Rect.new(0, 0, 0, 0),
}

function PropertyTypes.attributeDefault(typeName: string)
	return ATTRIBUTE_DEFAULTS[typeName]
end

function PropertyTypes.fromValue(value)
	local typeName = typeof(value)
	if typeName == "EnumItem" then
		return { Name = tostring(value.EnumType), Category = "Enum" }
	elseif typeName == "Instance" then
		return { Name = "Instance", Category = "Class" }
	end
	local names = { number = "double", boolean = "bool" }
	return { Name = names[typeName] or typeName, Category = COMPONENTS[typeName] and "DataType" or "Primitive" }
end

function PropertyTypes.components(typeName: string)
	return COMPONENTS[typeName]
end

--- Follows a path like { "Position", "X" }
function PropertyTypes.getPath(value, path: { string })
	for _, name in path do
		if value == nil then
			return nil
		end
		value = value[name]
	end
	return value
end

--- Returns a copy with the part at path replaced
function PropertyTypes.withPath(typeName: string, value, path: { string }, replacement, depth: number?)
	local level = depth or 1
	local name = path[level]
	if not name then
		return replacement
	end
	local changed
	for _, component in COMPONENTS[typeName] do
		if component.Name == name then
			changed = PropertyTypes.withPath(component.Type, value[name], path, replacement, level + 1)
		end
	end
	return COMPOSE[typeName](function(other)
		if other == name then
			return changed
		end
		return value[other]
	end)
end

function PropertyTypes.isTextEditable(valueType): boolean
	local name = valueType.Name
	if valueType.Category == "Enum" or valueType.Category == "Class" then
		return false
	end
	return NUMBERS[name] or name == "string" or name == "Content" or PropertyTypes.PARSE[name] ~= nil
end

--- The item of an enum whose name is the text, ignoring case and spaces, or nil
local function enumItem(enum, text: string)
	local wanted = string.lower((string.gsub(text, "%s", "")))
	for _, item in enum:GetEnumItems() do
		if string.lower(item.Name) == wanted then
			return item
		end
	end
	return nil
end

local function numbers(text: string, count: number): { number }?
	local result = {}
	for part in string.gmatch(text, "[^,%s{}%[%]]+") do
		local number = tonumber(part)
		if not number then
			return nil
		end
		table.insert(result, number)
	end
	return if #result == count then result else nil
end

local function fromNumbers(count: number, create)
	return function(text: string)
		local values = numbers(text, count)
		return values and create(table.unpack(values))
	end
end

PropertyTypes.PARSE = {
	Vector2 = fromNumbers(2, Vector2.new),
	Vector3 = fromNumbers(3, Vector3.new),
	UDim = fromNumbers(2, UDim.new),
	UDim2 = fromNumbers(4, UDim2.new),
	CFrame = function(text: string)
		local position = numbers(text, 3)
		if position then
			return CFrame.new(table.unpack(position))
		end
		local values = numbers(text, 12)
		return values and CFrame.new(table.unpack(values))
	end,
	Rect = fromNumbers(4, Rect.new),
	Ray = fromNumbers(6, function(x, y, z, dx, dy, dz)
		return Ray.new(Vector3.new(x, y, z), Vector3.new(dx, dy, dz))
	end),
	NumberRange = function(text: string)
		local values = numbers(text, 2) or numbers(text, 1)
		if not values or (values[2] and values[2] < values[1]) then
			return nil
		end
		return NumberRange.new(table.unpack(values))
	end,
	Color3 = fromNumbers(3, Color3.fromRGB),
	-- The text format shows: a family, then optionally a weight and a style. The family can be a font's
	-- name, an Enum.Font name or the URI of a family file. A weight or style left out stays as the family's.
	Font = function(text: string)
		local parts = string.split(text, ",")
		local family = string.match(parts[1], "^%s*(.-)%s*$") :: string
		if family == "" or #parts > 3 then
			return nil
		end
		local base
		if string.find(family, "://", 1, true) then
			base = Font.new(family)
		else
			local legacy = enumItem(Enum.Font, family)
			local ok, font = false, nil
			if legacy then
				ok, font = pcall(Font.fromEnum, legacy)
			end
			base = if ok then font else Font.fromName((string.gsub(family, "%s", "")))
		end
		local weight = if parts[2] then enumItem(Enum.FontWeight, parts[2]) else base.Weight
		local style = if parts[3] then enumItem(Enum.FontStyle, parts[3]) else base.Style
		if not weight or not style then
			return nil
		end
		return Font.new(base.Family, weight, style)
	end,
}

--- Returns nil if the text isn't valid. A number alone is an asset id in asset properties (valueType.Asset)
--- and in Content.
function PropertyTypes.parse(valueType, text: string)
	local name = valueType.Name
	if name == "string" then
		return if valueType.Asset and string.match(text, "^%d+$") then `rbxassetid://{text}` else text
	elseif NUMBERS[name] then
		return tonumber(text)
	elseif name == "Content" then
		if text == "" then
			return Content.none
		end
		return Content.fromUri(if string.match(text, "^%d+$") then `rbxassetid://{text}` else text)
	end
	local parse = PropertyTypes.PARSE[name]
	return parse and parse(text)
end

--- The number in single precision, as Roblox keeps most numbers in values like Vector3
local function toSingle(value: number): number
	return (string.unpack("<f", string.pack("<f", value)))
end

--[[
	The shortest text that reads back as the same number, written out plainly (12.5) unless it's very
	large or small (1.5e-30). A number that single precision can hold only needs to read back as it in
	single precision, so 0.3 kept as a single isn't shown as 0.300000012.
]]
local function precise(value: number): string
	if value ~= value or math.abs(value) == math.huge then
		return tostring(value)
	end
	local isSingle = math.abs(value) <= 3.4e38 and toSingle(value) == value
	local function readsBack(text: string): boolean
		local parsed = tonumber(text) :: number
		return parsed == value or (isSingle and toSingle(parsed) == value)
	end
	if math.abs(value) < 1e15 then
		for decimals = 0, 17 do
			local text = string.format(`%.{decimals}f`, value)
			if readsBack(text) then
				return if text == "-0" then "0" else text
			end
		end
	end
	for digits = 1, 17 do
		local text = string.format(`%.{digits}g`, value)
		if readsBack(text) then
			return text
		end
	end
	return string.format("%.17g", value)
end

--- Rounds numbers to the given decimals. Without decimals, numbers are shown in full, so the text can be
--- edited without changing the parts that are left alone.
function PropertyTypes.format(valueType, value, decimals: number?): string
	local name = valueType.Name
	local function number(input: number): string
		if not decimals then
			return precise(input)
		end
		local text = string.format(`%.{math.clamp(decimals, 0, 10)}f`, input)
		if string.find(text, ".", 1, true) then
			text = string.gsub(string.gsub(text, "0+$", ""), "%.$", "")
		end
		return if text == "-0" then "0" else text
	end
	local function join(...): string
		local parts = {}
		for index, part in { ... } do
			parts[index] = number(part)
		end
		return table.concat(parts, ", ")
	end

	if value == nil then
		return ""
	elseif valueType.Category == "Enum" then
		return if typeof(value) == "EnumItem" then value.Name else tostring(value)
	elseif name == "float" or name == "double" then
		return number(value)
	elseif name == "int" or name == "int64" then
		return string.format("%.0f", value)
	elseif name == "Content" then
		return value.Uri or (if value.SourceType == Enum.ContentSourceType.Object then "(object)" else "")
	elseif name == "Color3" then
		return `{math.round(value.R * 255)}, {math.round(value.G * 255)}, {math.round(value.B * 255)}`
	elseif name == "Vector2" then
		return join(value.X, value.Y)
	elseif name == "Vector3" then
		return join(value.X, value.Y, value.Z)
	elseif name == "UDim" then
		return join(value.Scale, value.Offset)
	elseif name == "UDim2" then
		return join(value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset)
	elseif name == "CFrame" then
		return join(value:GetComponents())
	elseif name == "Rect" then
		return join(value.Min.X, value.Min.Y, value.Max.X, value.Max.Y)
	elseif name == "NumberRange" then
		return join(value.Min, value.Max)
	elseif name == "Ray" then
		local origin, direction = value.Origin, value.Direction
		return join(origin.X, origin.Y, origin.Z, direction.X, direction.Y, direction.Z)
	elseif name == "Font" then
		return `{string.match(value.Family, "([^/]+)%.json$") or value.Family}, {value.Weight.Name}, {value.Style.Name}`
	elseif name == "NumberSequence" then
		-- The editor shows the curve, so only how it starts and ends
		local keypoints = value.Keypoints
		local first, last = keypoints[1].Value, keypoints[#keypoints].Value
		for _, keypoint in keypoints do
			if keypoint.Value ~= first then
				return `{#keypoints} keypoints, {number(first)} to {number(last)}`
			end
		end
		return number(first)
	elseif name == "ColorSequence" then
		-- The swatch shows the colors
		local keypoints = value.Keypoints
		for _, keypoint in keypoints do
			if keypoint.Value ~= keypoints[1].Value then
				return `{#keypoints} colors`
			end
		end
		return PropertyTypes.format({ Name = "Color3", Category = "DataType" }, keypoints[1].Value, decimals)
	end
	return tostring(value)
end

-- What to type for each type that text is parsed into
local HINTS = {
	Vector2 = "Enter 2 numbers, like 0, 0",
	Vector3 = "Enter 3 numbers, like 0, 5, 0",
	UDim = "Enter a scale and an offset, like 0.5, 0",
	UDim2 = "Enter 4 numbers: X scale, X offset, Y scale, Y offset",
	CFrame = "Enter 3 numbers for a position, or all 12 numbers",
	Rect = "Enter 4 numbers: min X, min Y, max X, max Y",
	Ray = "Enter 6 numbers: the origin, then the direction",
	NumberRange = "Enter a minimum and a maximum that isn't smaller, like 0, 10",
	Color3 = "Enter red, green and blue from 0 to 255, like 255, 128, 0",
	Font = "Enter a font, a weight and a style, like SourceSansPro, Bold, Italic",
}

--- The name of a class or type after "a" or "an", like "an Attachment"
function PropertyTypes.withArticle(name: string): string
	return if string.match(name, "^[AEIOaeio]") then `an {name}` else `a {name}`
end

--- Says what text a type takes, for when what was typed can't be read
function PropertyTypes.hint(valueType): string
	if NUMBERS[valueType.Name] then
		return "Enter a number"
	end
	return HINTS[valueType.Name] or `That isn't a valid {valueType.Name}`
end

return PropertyTypes
