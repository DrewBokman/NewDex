-- Run with `lune run tests/LuauFormat.spec.luau` from the repository root.
-- Checks the script editor's Beautify and Minify: indentation by blocks and brackets, strings and comments
-- left alone, and minified code that still means the same.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local DIRECTORY = "src/Dex_Client/main_NewDex/Extensions/CodeExecution/Luau/"
local modules = {}
local function load(name: string): any
	modules[name] = Helpers.load(`{DIRECTORY}{name}.luau`, {
		script = { Parent = modules },
		require = function(module)
			return module
		end,
	})
	return modules[name]
end
load("Lexer")
local Format = load("Format")

local function check(name: string, got: string?, expected: string)
	assert(got == expected, `{name}:\n{got}\n---- expected ----\n{expected}`)
end

-- Beautify
check(
	"blocks",
	Format.beautify("local function f(x)\nif x then\nreturn 1\nelseif x == 2 then\nreturn 2\nelse\nreturn 3\nend\nend\n"),
	"local function f(x)\n    if x then\n        return 1\n    elseif x == 2 then\n        return 2\n    else\n        return 3\n    end\nend\n"
)
check(
	"a callback is one level",
	Format.beautify("task.spawn(function()\nprint(1)\nend)\n"),
	"task.spawn(function()\n    print(1)\nend)\n"
)
check(
	"tables and loops",
	Format.beautify("local t = {\n1,\n{\n2,\n},\n}\nfor i = 1, 3 do\n  while true do\nbreak\n      end\nend\nrepeat\nx += 1\nuntil x > 3"),
	"local t = {\n    1,\n    {\n        2,\n    },\n}\nfor i = 1, 3 do\n    while true do\n        break\n    end\nend\nrepeat\n    x += 1\nuntil x > 3\n"
)
check(
	"strings and comments across lines stay as they are",
	Format.beautify("do\nlocal s = [[\n  keep\n    this]]\n--[[\n  and this\n]]\nend"),
	"do\n    local s = [[\n  keep\n    this]]\n    --[[\n  and this\n]]\nend\n"
)
check("blank lines and trailing spaces", Format.beautify("a()   \n\n\n\nb()\n\n"), "a()\n\nb()\n")
assert(Format.beautify("local s = 'unfinished") == nil, "an unfinished string isn't beautified")

-- Minify: the result runs the same
local source = [==[
-- Adds numbers
local function add(a, b) --[[ two of them ]]
	return a + b
end
local t = { 1, 2, n = -(-3) }
local x = 1 .. "" .. 2
local y = 5 - -2
local s = `sum {add(t[1], t[2])} and {t.n}`
return add(x, 1), y, s, [[long]], #t
]==]
local minified = Format.minify(source) :: string
assert(not string.find(minified, "\n") and not string.find(minified, "Adds numbers"), `on one line, without comments: {minified}`)
assert(#minified < #source * 0.75, `shorter ({#minified} of {#source})`)
local function run(code: string)
	return table.pack(luau.load(code)())
end
local before, after = run(source), run(minified)
for index = 1, before.n do
	assert(before[index] == after[index], `result {index} is the same: {before[index]} and {after[index]}\n{minified}`)
end
assert(Format.minify("print('x") == nil, "an unfinished string isn't minified")

-- If-expressions open no blocks: a statement after one isn't indented further
local expressions = table.concat({
	"local a = if x then 1 else 2",
	"local b = f(if x then 1 elseif y then 2 else 3)",
	"print(`{if x then \"a\" else \"b\"}`)",
	"local c = if x then if y then 1 else 2 else 3",
	"return function()",
	"if x then",
	"y()",
	"end",
	"end",
	"",
}, "\n")
local expected = table.concat({
	"local a = if x then 1 else 2",
	"local b = f(if x then 1 elseif y then 2 else 3)",
	"print(`{if x then \"a\" else \"b\"}`)",
	"local c = if x then if y then 1 else 2 else 3",
	"return function()",
	"    if x then",
	"        y()",
	"    end",
	"end",
	"",
}, "\n")
local indented = Format.beautify(expressions)
assert(indented == expected, `if-expressions:\n{indented}`)

-- Code on one line, as minified, is laid out again: a statement per line, blocks indented
local oneLine = "local function f(a,b) if a then return a+b elseif b then return-b else return nil end end "
	.. "for i=1,3 do print(f(i,2)) end local t={x=1,y={2,3}} while false do end"
assert(Format.beautify(oneLine) == table.concat({
	"local function f(a, b)",
	"    if a then",
	"        return a + b",
	"    elseif b then",
	"        return -b",
	"    else",
	"        return nil",
	"    end",
	"end",
	"for i = 1, 3 do",
	"    print(f(i, 2))",
	"end",
	"local t = { x = 1, y = { 2, 3 } }",
	"while false do",
	"end",
	"",
}, "\n"), `laid out again:\n{Format.beautify(oneLine)}`)
-- Types, methods and empty functions keep their shape
assert(Format.beautify("local x:number?=nil function M:go(n:number):string return `{n}` end local f=function() end")
	== "local x: number? = nil\nfunction M:go(n: number): string\n    return `{n}`\nend\nlocal f = function() end\n",
	Format.beautify("local x:number?=nil function M:go(n:number):string return `{n}` end local f=function() end"))

-- Minify gives locals short names, which compile to the same code as without
local function bytecode(code: string)
	return luau.compile(code, { debugLevel = 0, optimizationLevel = 1 })
end
for _, code in {
	"local total = 0 for index, value in ipairs({1, 2}) do total += index * value end print(total)",
	"local self = {} function self:Get(key) return self[key] end print(self:Get('x'))", -- A method's own self
	"local resized\nresized, other = 1, 2 print(resized)", -- A local with no value, then a statement
	"local function f(...) local a, b = 1, ...\nif a then return b end end print(f(1))", -- if after ...
	"local x = 1 local t = { f = function() x = 2 end, x = x } print(t)", -- = in a function in a table
	"local function f(): number? if true then return nil end return 1 end print(f())", -- if after a type
	"local count = 1 repeat local step = count count += step until step > 4 print(count)",
	"local name = 'a' print(`{name}!`, { name = name }, name)",
} do
	local short = assert(Format.minify(code))
	local plain = assert(Format.minify(code, { Rename = false }))
	assert(#short <= #plain, `names don't get longer: {short}`)
	assert(bytecode(short) == bytecode(plain), `the same code after renaming:\n{code}\n{short}`)
end
assert(Format.minify("print(game, workspace)") == "print(game,workspace)", "globals keep their names")
assert(Format.minify("local value = 1 local other = 2 print(value + other)") == "local a=1 local b=2 print(a+b)",
	Format.minify("local value = 1 local other = 2 print(value + other)"))
-- A global named like a short name stays clear of the locals
assert(Format.minify("local value = 1 print(a, value)") == "local b=1 print(a,b)", Format.minify("local value = 1 print(a, value)"))

print("Luau format checks passed")
