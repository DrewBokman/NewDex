--!strict
-- Checks how the Remote Spy writes arguments as Luau. tests/RemotespyServer.spec.luau checks the server's queue.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local Format = Helpers.load("src/Dex_Client/main_NewDex/Extensions/RemoteSpy/Format.luau")

local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

-- Values
assert(Format.value(nil) == "nil" and Format.value(true) == "true", "nil and booleans")
assert(Format.value(42) == "42" and Format.value(-3) == "-3", "integers")
assert(Format.value(0.1) == "0.1" and tonumber(Format.value(1 / 3)) == 1 / 3, "decimals keep their value")
assert(Format.value(math.huge) == "math.huge" and Format.value(-math.huge) == "-math.huge", "infinity")
assert(Format.value(0 / 0) == "0 / 0", "nan")
assert(Format.value("hi") == '"hi"', "strings are quoted")
assert(Format.value("a\nb") == '"a\\nb"', "newlines are escaped")
assert(compiles(`return {Format.value('quote " back \\ tab \t nul \0')}`), "escapes compile")
local long = Format.value(string.rep("x", 1000), { MaxString = 10 })
assert(string.find(long, "1000 characters", 1, true) and compiles(`return {long}`), "long strings are cut")

-- Tables
assert(Format.value({}) == "{}", "empty table")
assert(Format.value({ 1, 2, 3 }) == "{ 1, 2, 3 }", "arrays")
assert(Format.value({ name = "x" }) == '{ name = "x" }', "identifier keys")
assert(Format.value({ ["two words"] = 1 }) == '{ ["two words"] = 1 }', "other keys")
assert(Format.value({ ["end"] = 1 }) == '{ ["end"] = 1 }', "keywords aren't identifiers")
local cyclic = {}
cyclic.self = cyclic
assert(string.find(Format.value(cyclic), "already shown", 1, true), "cycles stop")
local deep = Format.value({ { { { 1 } } } }, { MaxDepth = 2 })
assert(string.find(deep, "deeper table", 1, true), "depth is limited")
local many = {}
for index = 1, 100 do
	many[index] = index
end
local cut = Format.value(many, { MaxEntries = 5 })
assert(string.find(cut, "95 more", 1, true) and compiles(`return {cut}`), "entries are limited")
local mixed = Format.value({ 1, 2, x = { y = "z" }, [true] = false })
assert(compiles(`return {mixed}`), `mixed tables compile: {mixed}`)
assert(Format.value(function() end):match("^nil %-%-%[%[ function"), "functions become commented nil")
assert(Format.value({ 1, nil, 3 }) == "{ 1, nil, 3 }", "holes keep later positions")

-- Text from a call can't end a comment and add code
local hostile = setmetatable({}, {
	__tostring = function()
		return "x ]], (function() INJECTED = true end)(), --[==[ ]==] \n injected"
	end,
})
local userdata = newproxy(true)
getmetatable(userdata).__tostring = getmetatable(hostile).__tostring
local escaped = Format.call("game.Remote", "FireServer", Format.arguments(table.pack(userdata), 1))
assert(compiles(escaped), `escaped comments compile: {escaped}`)
local sandbox: any = { game = { Remote = { FireServer = function() end } }, table = table }
luau.load(escaped, { environment = sandbox })()
assert(sandbox.INJECTED == nil, "text in comments doesn't run")

-- Calls
local arguments = Format.arguments(table.pack(1, nil, "x"), 3)
assert(#arguments == 3 and arguments[2] == "nil", "nil arguments are kept")
local call = Format.call('game:GetService("ReplicatedStorage").Remote', "FireServer", arguments)
assert(compiles(call), `calls compile: {call}`)
assert(string.find(call, "table.unpack(args, 1, 3)", 1, true), "trailing nils are passed")
assert(Format.call("x", "FireServer", {}) == "x:FireServer()", "no arguments")

-- Types
assert(Format.types(table.pack(1, "x", nil), 3)[3] == "nil", "types include nil")

print("Remote Spy checks passed")
