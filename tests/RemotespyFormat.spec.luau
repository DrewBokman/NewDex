--!strict
-- Checks the Remote Spy's Format: long strings, length limits, argument limits, the code that
-- repeats a call, and Roblox types.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

-- Roblox values are userdata here, typeof reads the MockType of their metatable
local function mockTypeof(value: any): string
	local meta = type(value) == "userdata" and getmetatable(value)
	return if type(meta) == "table" and meta.MockType then meta.MockType else typeof(value)
end
local Format = Helpers.load("src/Dex_Client/main_NewDex/Extensions/RemoteSpy/Format.luau", { typeof = mockTypeof })

-- Cut strings stay on one line and whole characters
local lines = Format.value(string.rep("a\n", 300))
assert(not string.find(lines, "\n", 1, true), "cut strings keep their line breaks escaped")
assert(string.find(lines, "600 characters", 1, true) and compiles(`return {lines}`), "and say how long they were")
local accents = Format.value(string.rep("é", 300), { MaxString = 401 })
local inside = string.match(accents, '^"(.*)" %-%-')
assert(inside and #inside == 400 and utf8.len(inside) == 200, "cuts don't split characters")
assert(#string.match(Format.value(string.rep("x", 1000), { MaxString = 10 }), '^"(x*)"') == 10, "ASCII is cut at MaxString")

-- Values longer than MaxLength become a note, and are only written as far as needed
local function sample(size: number)
	local value = {}
	for index = 1, size do
		value[`key{index}`] = { index, `text {index}`, { nested = index % 3 == 0 } }
	end
	return value
end
for _, size in { 0, 1, 5, 20, 40 } do
	local full = Format.value(sample(size), { MaxLength = math.huge })
	for _, limit in { 10, 100, 400, 800, 2000 } do
		local limited = Format.value(sample(size), { MaxLength = limit })
		if #full <= limit then
			assert(limited == full, `values that fit are kept whole ({size}, {limit})`)
		else
			assert(string.find(limited, `more than {limit} characters`, 1, true), `longer values become a note ({size}, {limit})`)
		end
	end
end
local visited = 0
local endless = setmetatable({}, {
	__iter = function()
		local index = 0
		return function()
			index += 1
			visited += 1
			if index <= 100000 then
				return `key{index}`, string.rep("v", 300)
			end
			return nil
		end
	end,
})
local note = Format.value(endless, { MaxEntries = 100000 })
assert(string.find(note, "too long to show", 1, true) and visited < 20, `writing stops at the limit ({visited} entries)`)

-- Argument lists
local arguments = Format.arguments(table.create(5000, 1), 5000)
assert(#arguments == 50, "at most MaxArguments are written")
local wide = Format.arguments(table.create(10, table.create(4, string.rep("b", 370))), 10)
local total = 0
for _, text in wide do
	total += #text
end
assert(#wide == 5 and total <= 8000, `arguments stop before MaxTotal ({#wide}, {total})`)
local single = Format.arguments({ table.create(40, string.rep("c", 400)), 2 }, 2)
assert(string.find(single[1], "more than 2000 characters", 1, true) and single[2] == "2", "a long argument becomes a note")
assert(#Format.arguments(table.pack(1, nil, "x"), 3) == 3, "nil arguments are kept")

-- Code that repeats a call
local packed = Format.arguments(table.pack(1, "x"), 2)
local withTarget = Format.call("game.Hit", "FireClient", packed, 'game:GetService("Players"):FindFirstChild("Bob")')
assert(compiles(withTarget), `code with a target compiles: {withTarget}`)
assert(string.find(withTarget, 'FireClient(game:GetService("Players"):FindFirstChild("Bob"), table.unpack(args, 1, 2))', 1, true), withTarget)
assert(Format.call("game.Hit", "FireClient", {}, "player") == "game.Hit:FireClient(player)", "a target without arguments")
local partial = Format.call("game.Hit", "FireServer", packed, nil, 3)
assert(compiles(partial) and string.find(partial, "-- 3 more arguments not shown", 1, true), partial)
assert(string.find(Format.call("game.Hit", "FireServer", {}, nil, 1), "1 more argument not shown", 1, true), "one left out")

-- Roblox types
local function mock(kind: string, fields: { [string]: any }, meta: { [string]: any }?): any
	local value = newproxy(true)
	local metatable = getmetatable(value)
	metatable.MockType = kind
	metatable.__index = fields
	for name, method in meta or {} do
		metatable[name] = method
	end
	return value
end
local vector3
local vectorMeta = {
	__add = function(a, b)
		return vector3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
	end,
	__sub = function(a, b)
		return vector3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end,
	__div = function(a, n)
		return vector3(a.X / n, a.Y / n, a.Z / n)
	end,
}
function vector3(x: number, y: number, z: number): any
	return mock("Vector3", { X = x, Y = y, Z = z }, vectorMeta)
end
local function enumItem(enum: string, name: string): any
	return mock("EnumItem", { Name = name }, {
		__tostring = function()
			return `Enum.{enum}.{name}`
		end,
	})
end
local function color(r: number, g: number, b: number): any
	return mock("Color3", { R = r, G = g, B = b })
end

local expected = {
	{ color(26 / 255, 51 / 255, 1), "Color3.fromRGB(26, 51, 255)" },
	{ color(0.1, 0.25, 2), "Color3.new(0.1, 0.25, 2)" },
	{
		mock("NumberSequence", {
			Keypoints = {
				mock("NumberSequenceKeypoint", { Time = 0, Value = 1, Envelope = 0 }),
				mock("NumberSequenceKeypoint", { Time = 1, Value = 0.5, Envelope = 0.25 }),
			},
		}),
		"NumberSequence.new({ NumberSequenceKeypoint.new(0, 1, 0), NumberSequenceKeypoint.new(1, 0.5, 0.25) })",
	},
	{
		mock("ColorSequence", {
			Keypoints = {
				mock("ColorSequenceKeypoint", { Time = 0, Value = color(1, 0, 0) }),
				mock("ColorSequenceKeypoint", { Time = 1, Value = color(0, 0, 1) }),
			},
		}),
		"ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)), ColorSequenceKeypoint.new(1, Color3.fromRGB(0, 0, 255)) })",
	},
	{ mock("Ray", { Origin = vector3(1, 2, 3), Direction = vector3(0, -10, 0) }), "Ray.new(Vector3.new(1, 2, 3), Vector3.new(0, -10, 0))" },
	{
		mock("Region3", { CFrame = { Position = vector3(0, 5, 0) }, Size = vector3(4, 10, 2) }),
		"Region3.new(Vector3.new(-2, 0, -1), Vector3.new(2, 10, 1))",
	},
	{
		mock("Region3int16", { Min = mock("Vector3int16", { X = -1, Y = 0, Z = 1 }), Max = mock("Vector3int16", { X = 2, Y = 3, Z = 4 }) }),
		"Region3int16.new(Vector3int16.new(-1, 0, 1), Vector3int16.new(2, 3, 4))",
	},
	{
		mock("PhysicalProperties", { Density = 0.7, Friction = 0.3, Elasticity = 0.5, FrictionWeight = 1, ElasticityWeight = 1 }),
		"PhysicalProperties.new(0.7, 0.3, 0.5, 1, 1)",
	},
	{ mock("Faces", { Top = true, Front = true }), "Faces.new(Enum.NormalId.Top, Enum.NormalId.Front)" },
	{ mock("Axes", { X = true, Z = true }), "Axes.new(Enum.Axis.X, Enum.Axis.Z)" },
	{
		mock("Font", {
			Family = "rbxasset://fonts/families/GothamSSm.json",
			Weight = enumItem("FontWeight", "Bold"),
			Style = enumItem("FontStyle", "Italic"),
		}),
		'Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic)',
	},
}
for _, case in expected do
	local text = Format.value(case[1])
	assert(text == case[2], `{case[2]} was written as {text}`)
	assert(compiles(`return {text}`), `{text} compiles`)
end

-- Roblox values keep 32-bit floats: they're written with the fewest digits that give them back
local roblox = require("@lune/roblox")
local constructors = { Color3 = roblox.Color3, Vector3 = roblox.Vector3, NumberRange = roblox.NumberRange }
local floats = {
	{ roblox.Color3.new(0.1, 0.2, 0.3), "Color3.new(0.1, 0.2, 0.3)" },
	{ roblox.Vector3.new(0.1, 1 / 3, -2.5), "Vector3.new(0.1, 0.33333334, -2.5)" },
	{ roblox.NumberRange.new(0.1, 0.9), "NumberRange.new(0.1, 0.9)" },
}
for _, case in floats do
	local text = Format.value(case[1])
	assert(text == case[2], `{case[2]} was written as {text}`)
	local made = luau.load(`return {text}`, { environment = constructors :: any })()
	assert(made == case[1], `{text} makes the same value`)
end
local seed = 1
for _ = 1, 2000 do
	seed = (seed * 1103515245 + 12345) % 2147483648
	local number = (seed / 2147483648 - 0.5) * 10 ^ (seed % 40 - 20)
	local value = roblox.Vector3.new(number, number / 7, -number * 3)
	local made = luau.load(`return {Format.value(value)}`, { environment = constructors :: any })()
	assert(made == value, `{Format.value(value)} makes the same value`)
end

print("Remote Spy format checks passed")
