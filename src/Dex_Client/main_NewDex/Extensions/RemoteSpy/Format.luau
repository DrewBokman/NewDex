--[[
	Turns values into Luau source text, for showing remote arguments and the code that repeats a call.

	Used by the server and the client, so it only uses what both have. Output is limited by
	options: MaxDepth (nested tables), MaxEntries (per table), MaxString (characters of a string)
	and MaxLength (characters of one value, longer values become a note). Argument lists are also
	limited by MaxArguments (how many) and MaxTotal (characters of all of them).
]]

export type Options = {
	MaxDepth: number?,
	MaxEntries: number?,
	MaxString: number?,
	MaxLength: number?,
	MaxArguments: number?,
	MaxTotal: number?,
}

local DEFAULTS = {
	MaxDepth = 3,
	MaxEntries = 40,
	MaxString = 400,
	MaxLength = 2000,
	MaxArguments = 50,
	MaxTotal = 8000,
}

local KEYWORDS = {}
for _, word in
	string.split(
		"and break do else elseif end false for function if in local nil not or repeat return then true until while continue",
		" "
	)
do
	KEYWORDS[word] = true
end

-- The sides of a Faces value and the axes of an Axes value, by property name
local FACES = { "Right", "Top", "Back", "Left", "Bottom", "Front" }
local AXES = { "X", "Y", "Z" }

local Format = {}

local function option(options: Options?, name: string): number
	local value = options and (options :: any)[name]
	return if type(value) == "number" then value else (DEFAULTS :: any)[name]
end

--- A block comment holding text from anywhere. The text can't end the comment or the line.
local function comment(text: string): string
	local safe = string.gsub(string.gsub(text, "[%c]", " "), "%]=*%]", "] ]")
	return `--[[ {safe} ]]`
end

local function isIdentifier(text: string): boolean
	return string.match(text, "^[%a_][%w_]*$") ~= nil and not KEYWORDS[text]
end

--- Text as a quoted string on one line: the escaped line breaks %q writes become \n
local function quote(text: string): string
	return (string.gsub(string.format("%q", text), "\\\n", "\\n"))
end

--- The note that takes the place of a value longer than limit characters
local function tooLong(limit: number): string
	return `nil --[[ more than {limit} characters, too long to show ]]`
end

--- A number as Luau source. Keeps integers short and handles inf and nan.
function Format.number(value: number): string
	if value ~= value then
		return "0 / 0"
	elseif value == math.huge then
		return "math.huge"
	elseif value == -math.huge then
		return "-math.huge"
	elseif value == math.floor(value) and math.abs(value) < 2 ^ 53 then
		return string.format("%d", value)
	end
	local short = string.format("%.7g", value)
	return if tonumber(short) == value then short else string.format("%.17g", value)
end

--- A quoted string on one line, cut to MaxString characters with a comment saying how long it was.
--- The cut never splits a character made of several bytes.
function Format.string(value: string, options: Options?): string
	local limit = option(options, "MaxString")
	if #value > limit then
		local cut = limit
		for _ = 1, 3 do
			local nextByte = string.byte(value, cut + 1)
			-- A continuation byte after the cut means its character started before it
			if cut > 0 and nextByte and nextByte >= 0x80 and nextByte < 0xC0 then
				cut -= 1
			else
				break
			end
		end
		return `{quote(string.sub(value, 1, cut))} --[[ {#value} characters ]]`
	end
	return quote(value)
end

--- Code that finds an instance from the game, such as game:GetService("Workspace").Part
function Format.path(instance: Instance): string
	local names = {}
	local current: Instance? = instance
	while current and current ~= game do
		local parent = current.Parent
		if parent == game then
			local ok, isService = pcall(function()
				return game:GetService(current.ClassName) == current
			end)
			if ok and isService then
				table.insert(names, 1, `game:GetService("{current.ClassName}")`)
				return table.concat(names)
			end
		end
		local name = current.Name
		table.insert(names, 1, if isIdentifier(name) then `.{name}` else `[{Format.string(name)}]`)
		current = parent
	end
	if current == game then
		table.insert(names, 1, "game")
		return table.concat(names)
	end
	return `nil {comment(`{instance.ClassName} {Format.string(instance.Name)}, not in the game`)}`
end

--- A number from a Roblox value, which keeps its numbers as 32-bit floats. Written with the
--- fewest digits that give the same float, such as 0.1 for 0.10000000149011612. Numbers that
--- aren't such a float are written exactly.
local function component(value: number): string
	if value == value and value ~= math.floor(value) and math.abs(value) < 3e38 then
		for _, pattern in { "%.7g", "%.8g", "%.9g" } do
			local text = string.format(pattern, value)
			if string.unpack("f", string.pack("f", tonumber(text) :: number)) == value then
				return text
			end
		end
	end
	return Format.number(value)
end

--- A constructor call with the given numbers from a Roblox value, such as Vector3.new(1, 2, 3)
local function vector(constructor: string, ...: number): string
	local parts = {}
	for index = 1, select("#", ...) do
		parts[index] = component((select(index, ...)))
	end
	return `{constructor}({table.concat(parts, ", ")})`
end

--- A Color3 as fromRGB when each channel is a whole number out of 255, so common colors stay
--- short, and as Color3.new otherwise, so the value stays exactly the same
local function color(value: Color3): string
	local bytes = {}
	for index, channel in { value.R, value.G, value.B } do
		local scaled = channel * 255
		local rounded = math.round(scaled)
		-- Channels are stored with less precision than numbers, hence the tolerance
		if math.abs(scaled - rounded) > 1e-4 or rounded < 0 or rounded > 255 then
			return vector("Color3.new", value.R, value.G, value.B)
		end
		bytes[index] = rounded
	end
	return vector("Color3.fromRGB", bytes[1], bytes[2], bytes[3])
end

--- An Enum item, or an Enum, as source, such as Enum.Material.Plastic
local function enumItem(value: EnumItem): string
	return `Enum.{(string.gsub(tostring(value), "^Enum%.", ""))}`
end

--- A Vector3 as source
local function vector3(value: Vector3): string
	return vector("Vector3.new", value.X, value.Y, value.Z)
end

--- A Vector3int16 as source
local function vector3int16(value: Vector3int16): string
	return vector("Vector3int16.new", value.X, value.Y, value.Z)
end

--- A constructor given the Enum items whose properties are true, such as Faces.new(Enum.NormalId.Top)
local function flags(constructor: string, enum: string, value: any, names: { string }): string
	local parts = {}
	for _, name in names do
		if value[name] then
			table.insert(parts, `Enum.{enum}.{name}`)
		end
	end
	return `{constructor}({table.concat(parts, ", ")})`
end

--- Any value that isn't a table as source. Values that can't be written as code become a commented nil.
local function formatLeaf(value: any, kind: string, options: Options?): string
	if kind == "nil" or kind == "boolean" then
		return tostring(value)
	elseif kind == "number" then
		return Format.number(value)
	elseif kind == "string" then
		return Format.string(value, options)
	elseif kind == "Instance" then
		return Format.path(value)
	elseif kind == "Vector3" then
		return vector3(value)
	elseif kind == "Vector2" then
		return vector("Vector2.new", value.X, value.Y)
	elseif kind == "Vector3int16" then
		return vector3int16(value)
	elseif kind == "Vector2int16" then
		return vector("Vector2int16.new", value.X, value.Y)
	elseif kind == "CFrame" then
		return vector("CFrame.new", value:GetComponents())
	elseif kind == "Color3" then
		return color(value)
	elseif kind == "BrickColor" then
		return `BrickColor.new({Format.string(value.Name)})`
	elseif kind == "UDim" then
		return vector("UDim.new", value.Scale, value.Offset)
	elseif kind == "UDim2" then
		return vector("UDim2.new", value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset)
	elseif kind == "NumberRange" then
		return vector("NumberRange.new", value.Min, value.Max)
	elseif kind == "Rect" then
		return vector("Rect.new", value.Min.X, value.Min.Y, value.Max.X, value.Max.Y)
	elseif kind == "NumberSequenceKeypoint" then
		return vector("NumberSequenceKeypoint.new", value.Time, value.Value, value.Envelope)
	elseif kind == "ColorSequenceKeypoint" then
		return `ColorSequenceKeypoint.new({component(value.Time)}, {color(value.Value)})`
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		local points = {}
		for _, point in value.Keypoints do
			table.insert(points, formatLeaf(point, `{kind}Keypoint`, options))
		end
		return `{kind}.new(\{ {table.concat(points, ", ")} })`
	elseif kind == "Ray" then
		return `Ray.new({vector3(value.Origin)}, {vector3(value.Direction)})`
	elseif kind == "Region3" then
		-- A Region3 keeps its center and size, and is made from two corners
		local center, half = value.CFrame.Position, value.Size / 2
		return `Region3.new({vector3(center - half)}, {vector3(center + half)})`
	elseif kind == "Region3int16" then
		return `Region3int16.new({vector3int16(value.Min)}, {vector3int16(value.Max)})`
	elseif kind == "PhysicalProperties" then
		return vector(
			"PhysicalProperties.new",
			value.Density,
			value.Friction,
			value.Elasticity,
			value.FrictionWeight,
			value.ElasticityWeight
		)
	elseif kind == "Faces" then
		return flags("Faces.new", "NormalId", value, FACES)
	elseif kind == "Axes" then
		return flags("Axes.new", "Axis", value, AXES)
	elseif kind == "Font" then
		return `Font.new({Format.string(value.Family)}, {enumItem(value.Weight)}, {enumItem(value.Style)})`
	elseif kind == "EnumItem" or kind == "Enum" then
		return enumItem(value)
	elseif kind == "buffer" then
		local size = buffer.len(value)
		if size <= option(options, "MaxString") then
			return `buffer.fromstring({Format.string(buffer.tostring(value), options)})`
		end
		return `buffer.create({size}) --[[ {size} bytes, not shown ]]`
	elseif kind == "DateTime" then
		return `DateTime.fromUnixTimestampMillis({value.UnixTimestampMillis})`
	end
	return `nil {comment(`{kind}: {tostring(value)}`)}`
end

local formatValue

--[[
	context holds the tables being written (Seen), and Used, a count of the characters written so
	far that is never more than the length of the text. Once Used passes Limit, the text is going
	to be replaced by a note, so tables stop adding entries instead of writing the rest for nothing.
]]
local function formatTable(value, depth: number, options: Options?, context): string
	local seen = context.Seen
	if seen[value] then
		return "{ --[[ already shown ]] }"
	elseif depth >= option(options, "MaxDepth") then
		return "{ --[[ deeper table ]] }"
	end
	seen[value] = true

	local limit, count, parts = option(options, "MaxEntries"), 0, {}
	local length = rawlen(value)
	-- The array part in order, nil included, so positions stay the same
	for index = 1, length do
		if context.Used > context.Limit then
			break
		end
		count += 1
		if count <= limit then
			table.insert(parts, formatValue(rawget(value, index), depth + 1, options, context))
			context.Used += 2 -- ", "
		end
	end
	for key, item in value do
		if context.Used > context.Limit then
			break
		elseif type(key) == "number" and key >= 1 and key <= length and key == math.floor(key) then
			continue
		end
		count += 1
		if count > limit then
			continue
		end
		local text = formatValue(item, depth + 1, options, context)
		if type(key) == "string" and isIdentifier(key) then
			context.Used += #key + 5 -- " = " and ", "
			table.insert(parts, `{key} = {text}`)
		else
			local keyText = formatValue(key, depth + 1, options, context)
			context.Used += 7 -- "[", "] = " and ", "
			table.insert(parts, `[{keyText}] = {text}`)
		end
	end
	seen[value] = nil
	if count > limit then
		table.insert(parts, `--[[ {count - limit} more ]]`)
	end
	return if #parts == 0 then "{}" else `\{ {table.concat(parts, ", ")} }`
end

--- Any value as source, counting what it writes in context.Used (see formatTable)
function formatValue(value: any, depth: number, options: Options?, context): string
	if type(value) == "table" then
		return formatTable(value, depth, options, context)
	end
	local text = formatLeaf(value, typeof(value), options)
	context.Used += #text
	return text
end

--- A value as source, or nil if it's longer than limit characters
local function write(value: any, options: Options?, limit: number): string?
	local context = { Seen = {}, Used = 0, Limit = limit }
	local ok, text = pcall(formatValue, value, 0, options, context)
	if not ok then
		text = `nil {comment(`couldn't show this: {tostring(text)}`)}`
	end
	return if #text > limit then nil else text
end

--- Any value as Luau source. Values that can't be written as code become a commented nil, and
--- values longer than MaxLength become a note.
function Format.value(value: any, options: Options?): string
	local limit = option(options, "MaxLength")
	return write(value, options, limit) or tooLong(limit)
end

--- Each of the first count arguments as source. At most MaxArguments are written, and they stop
--- at the first one that doesn't fit in MaxTotal characters for all of them, so the result can
--- be shorter than count. An argument longer than MaxLength on its own becomes a note.
function Format.arguments(args: { any }, count: number, options: Options?): { string }
	local maxLength, maxTotal = option(options, "MaxLength"), option(options, "MaxTotal")
	local result, total = {}, 0
	for index = 1, math.min(count, option(options, "MaxArguments")) do
		local room = math.min(maxLength, maxTotal - total)
		local text = write(args[index], options, room)
		if not text then
			if room < maxLength then
				break -- It doesn't fit in what's left for the call
			end
			text = tooLong(maxLength)
		end
		result[index] = text
		total += #text
	end
	return result
end

--- The type of each of the first count arguments, as typeof gives it
function Format.types(args: { any }, count: number): { string }
	local result = table.create(count)
	for index = 1, count do
		result[index] = typeof(args[index])
	end
	return result
end

--- Code that makes the same call again. remotePath is from Format.path. target, if given, is code
--- for the argument that goes before the recorded ones, such as the player for FireClient.
--- omitted is how many arguments were left out of formatted; the code says so.
function Format.call(remotePath: string, method: string, formatted: { string }, target: string?, omitted: number?): string
	local missing = if type(omitted) == "number" and omitted > 0 then omitted else 0
	if #formatted == 0 and missing == 0 then
		return `{remotePath}:{method}({target or ""})`
	end
	local lines = { "local args = {" }
	for _, text in formatted do
		table.insert(lines, `\t{text},`)
	end
	if missing > 0 then
		table.insert(lines, `\t-- {missing} more {if missing == 1 then "argument" else "arguments"} not shown`)
	end
	table.insert(lines, "}")
	local first = if target then `{target}, ` else ""
	table.insert(lines, `{remotePath}:{method}({first}table.unpack(args, 1, {#formatted}))`)
	return table.concat(lines, "\n")
end

return Format
