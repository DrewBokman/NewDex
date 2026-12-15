--[[
	Turns values into Luau source text, for showing remote arguments and the code that repeats a call.

	Used by the server and the client, so it only uses what both have. Output is limited by
	options: MaxDepth (nested tables), MaxEntries (per table) and MaxString (characters).
]]

export type Options = {
	MaxDepth: number?,
	MaxEntries: number?,
	MaxString: number?,
}

local DEFAULTS = { MaxDepth = 3, MaxEntries = 40, MaxString = 400 }

local KEYWORDS = {}
for _, word in
	string.split(
		"and break do else elseif end false for function if in local nil not or repeat return then true until while continue",
		" "
	)
do
	KEYWORDS[word] = true
end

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

--- A quoted string, cut to MaxString characters with a comment saying how long it was.
function Format.string(value: string, options: Options?): string
	local limit = option(options, "MaxString")
	if #value > limit then
		return `{string.format("%q", string.sub(value, 1, limit))} --[[ {#value} characters ]]`
	end
	return (string.gsub(string.format("%q", value), "\\\n", "\\n"))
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

local function vector(constructor: string, ...: number): string
	local parts = {}
	for index = 1, select("#", ...) do
		parts[index] = Format.number((select(index, ...)))
	end
	return `{constructor}({table.concat(parts, ", ")})`
end

local formatValue

local function formatTable(value, depth: number, options: Options?, seen): string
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
		count += 1
		if count <= limit then
			table.insert(parts, formatValue(rawget(value, index), depth + 1, options, seen))
		end
	end
	for key, item in value do
		if type(key) == "number" and key >= 1 and key <= length and key == math.floor(key) then
			continue
		end
		count += 1
		if count > limit then
			continue
		end
		local text = formatValue(item, depth + 1, options, seen)
		if type(key) == "string" and isIdentifier(key) then
			table.insert(parts, `{key} = {text}`)
		else
			table.insert(parts, `[{formatValue(key, depth + 1, options, seen)}] = {text}`)
		end
	end
	seen[value] = nil
	if count > limit then
		table.insert(parts, `--[[ {count - limit} more ]]`)
	end
	return if #parts == 0 then "{}" else `\{ {table.concat(parts, ", ")} }`
end

function formatValue(value: any, depth: number, options: Options?, seen): string
	local kind = typeof(value)
	if kind == "nil" or kind == "boolean" then
		return tostring(value)
	elseif kind == "number" then
		return Format.number(value)
	elseif kind == "string" then
		return Format.string(value, options)
	elseif kind == "table" then
		return formatTable(value, depth, options, seen)
	elseif kind == "Instance" then
		return Format.path(value)
	elseif kind == "Vector3" then
		return vector("Vector3.new", value.X, value.Y, value.Z)
	elseif kind == "Vector2" then
		return vector("Vector2.new", value.X, value.Y)
	elseif kind == "Vector3int16" then
		return vector("Vector3int16.new", value.X, value.Y, value.Z)
	elseif kind == "Vector2int16" then
		return vector("Vector2int16.new", value.X, value.Y)
	elseif kind == "CFrame" then
		return vector("CFrame.new", value:GetComponents())
	elseif kind == "Color3" then
		return vector("Color3.fromRGB", math.round(value.R * 255), math.round(value.G * 255), math.round(value.B * 255))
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
	elseif kind == "EnumItem" or kind == "Enum" then
		return `Enum.{(string.gsub(tostring(value), "^Enum%.", ""))}`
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

--- Any value as Luau source. Values that can't be written as code become a commented nil.
function Format.value(value: any, options: Options?): string
	local ok, text = pcall(formatValue, value, 0, options, {})
	return if ok then text else `nil {comment(`couldn't show this: {tostring(text)}`)}`
end

--- Each of the first count arguments as source
function Format.arguments(args: { any }, count: number, options: Options?): { string }
	local result = table.create(count)
	for index = 1, count do
		result[index] = Format.value(args[index], options)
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

--- Code that makes the same call again. remotePath is from Format.path.
function Format.call(remotePath: string, method: string, formatted: { string }): string
	if #formatted == 0 then
		return `{remotePath}:{method}()`
	end
	local lines = { "local args = {" }
	for _, text in formatted do
		table.insert(lines, `\t{text},`)
	end
	table.insert(lines, "}")
	table.insert(lines, `{remotePath}:{method}(table.unpack(args, 1, {#formatted}))`)
	return table.concat(lines, "\n")
end

return Format
