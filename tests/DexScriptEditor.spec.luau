-- Run with `lune run Tests/DexScriptEditor.spec.luau` from the repository root.
-- Checks the parts of Dex's script editor that don't need Roblox: its lexer, linter and completion.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local DIRECTORY = "src/Dex_Client/main_NewDex/Extensions/CodeExecution/Luau/"
local modules = {}
local function load(name: string): any
	local path = `{DIRECTORY}{name}.luau`
	-- The modules require their siblings through script.Parent
	modules[name] = luau.load(fs.readFile(path), {
		debugName = path,
		environment = {
			script = { Parent = modules },
			require = function(module)
				return module
			end,
		} :: any,
	})()
	return modules[name]
end
local Lexer = load("Lexer")
load("Globals")
local Linter = load("Linter")
local Completion = load("Completion")

-- Lexer: every character outside whitespace belongs to exactly one token, in order
local SOURCES = {
	"",
	"local x = 1",
	"--[==[ a ]] b ]==] y",
	'"unfinished',
	"`a {b} c {`d {e}`} f`",
	"x //= 2 ..= 'a' ... ~= ::",
	"0x1F 1e-5 .5 1_000 0b101",
	"héllo ☃",
}
for _, source in SOURCES do
	local covered, last = {}, 0
	for _, token in Lexer.tokenize(source) do
		assert(token.Start > last and token.Finish >= token.Start, `tokens overlap in {source}`)
		assert(string.sub(source, token.Start, token.Finish) == token.Text, `wrong text in {source}`)
		for position = token.Start, token.Finish do
			covered[position] = true
		end
		last = token.Finish
	end
	for position = 1, #source do
		local character = string.sub(source, position, position)
		assert(covered[position] or string.find(character, "%s"), `lost {character} at {position} of {source}`)
	end
end

local tokens = Lexer.tokenize("a\n  b `x{c}y`")
assert(tokens[2].Line == 2 and tokens[2].Column == 3, "positions")
assert(tokens[3].Kind == "String" and tokens[3].OpensExpression, "interpolation opens an expression")
assert(tokens[4].Text == "c" and tokens[4].Kind == "Name", "interpolated names are tokens")
assert(tokens[5].Kind == "String" and not tokens[5].OpensExpression, "interpolation ends")
assert(Lexer.tokenize("'a")[1].Unfinished, "unfinished string")

for _, source in {
	"print('a\\z\n  b')",
	"print(`\\u{1F600}`)",
	"local t = {f = function() z = 1 end} print(z, t)",
	"type T = | \"a\" | Foo<number>",
} do
	assert(#Linter.lint(source) == 0, `false positive in {source}`)
end
assert(#Lexer.tokenize("local x = é") == 4, "characters of several bytes are one token")

-- Linter
local function messages(source)
	local result = {}
	for _, diagnostic in (Linter.lint(source)) do
		table.insert(result, `{diagnostic.Severity}: {diagnostic.Message}`)
	end
	return result
end
local function clean(source)
	local found = messages(source)
	assert(#found == 0, `{source}\nhas {table.concat(found, ", ")}`)
end
local function has(source, expected)
	for _, message in messages(source) do
		if string.find(message, expected, 1, true) then
			return
		end
	end
	error(`{source}\nlacks {expected}: {table.concat(messages(source), ", ")}`)
end

clean("local x = 1 print(x)")
clean("for i = 1, 10 do print(i) end")
clean("for _, v in ipairs({}) do print(v) end")
clean("local function f(a, ...) return a, ... end f()")
clean("local t = {} function t.a() end function t:b() return self end")
clean("local x = if true then 1 else 2 print(x)")
clean("local x = 1 print(`{if x then x else 2}`)")
clean("repeat local done = true until done")
clean("local x: { number }? = nil print(x)")
clean("local function f<T>(a: T, b: (number) -> ()): T return a end f(1, print)")
clean("type Point = { x: number, y: number } export type Other = Point local p = {} :: Point print(p)")
clean("local t = { a = 1, [2] = 3, b = { c = 4 } } print(t)")
clean("count = 0 local function add() count += 1 end add()")
clean("local f f = function() return f end f()")
clean("local _unused = 1")
clean("local a = pcall(function() local b = 1 print(b) end) print(a)")
clean("print(game, workspace, script, Enum, Vector3.new(), task.wait, string.format('%d', 1))")
clean("local s = 'a' --[[ comment ]] print(s) -- end")
clean("local function f(a): string?\n\tif a then return a end\n\treturn nil\nend f()")
clean("local function f(): Map<string>\n\tif true then end\nend f()")
clean("local x: Instance?\nprint(x)")
clean("local x = (nil :: any)\nif x then end")

has("if x == 1 then", "'if' on line 1 is missing 'end'")
has("print(1", "'(' isn't closed")
has("print(1))", "Unexpected ')'")
has("end", "'end' has nothing to close")
has("local s = 'abc", "This string isn't closed")
has("--[[ comment", "This comment isn't closed")
has("if a != b then end", "Use '~=' for 'not equal'")
has("if a = b then end", "Use '==' to compare")
has("if a && b then end", "Use 'and'")
has("local x = 1", "'x' is never used")
has("print(undefinedThing)", "Unknown global 'undefinedThing'")
has("wait(1)", "'wait' is deprecated")
has("repeat end", "'repeat' is closed with 'until'")
has("while true print(1) end", "'do' is missing")
has("for i = 1, 2 print(i) end", "'do' is missing")
has("else", "'else' without 'if'")
has("local t = { [1] = (2 }", "doesn't close")
assert(#messages("local x = 1 print(x)") == 0, "no false positives")
local diagnostics = Linter.lint("local a = 1\nprint(b)")
assert(diagnostics[2].Line == 2 and diagnostics[2].Column == 7, "diagnostics have positions")

-- A large, ordinary script is linted quickly and without false errors
local large = fs.readFile("src/Dex_Client/main_NewDex/Stores/Properties.lua")
for _, diagnostic in (Linter.lint(large)) do
	assert(diagnostic.Severity ~= "Error", `false error in Properties.lua: {diagnostic.Message} at {diagnostic.Line}`)
end

-- Completion
local PROVIDER = {
	Global = function(name)
		if name == "game" then
			return { Kind = "Instance", Class = "DataModel" }
		elseif name == "workspace" then
			return { Kind = "Instance", Class = "Workspace", Children = { "Baseplate", "Left Arm" } }
		end
		return nil
	end,
	Members = function(value)
		local result = {
			{ Name = "Name", Kind = "Property" },
			{ Name = "FindFirstChild", Kind = "Method" },
			{ Name = "GetChildren", Kind = "Method" },
		}
		if value.Class == "DataModel" then
			table.insert(result, { Name = "GetService", Kind = "Method" })
		elseif value.Class == "Players" then
			table.insert(result, { Name = "LocalPlayer", Kind = "Property" })
		end
		for _, child in value.Children or {} do
			table.insert(result, { Name = child, Kind = "Child" })
		end
		return result
	end,
	Index = function(value, name)
		if value.Class == "Workspace" and name == "Baseplate" then
			return { Kind = "Instance", Class = "Part" }
		end
		return nil
	end,
	Call = function(value, name, given)
		if name == "GetService" then
			return { Kind = "Instance", Class = given[1] }
		elseif name == "GetChildren" then
			return { Kind = "Array", Of = { Kind = "Instance", Class = "Instance" } }
		elseif value.Kind == "Library" and value.Name == "Instance" then
			return { Kind = "Instance", Class = given[1] }
		end
		return nil
	end,
	Strings = function(_, name)
		if name == "GetService" then
			return { "Players", "Lighting", "ReplicatedStorage" }
		elseif name == "new" then
			return { "Part", "Model" }
		end
		return nil
	end,
}
local function suggest(source, options)
	local cursor = string.find(source, "|", 1, true)
	local text = string.gsub(source, "|", "")
	return Completion.complete(text, cursor, PROVIDER, options)
end
local function labels(source, options)
	local result = suggest(source, options)
	local names = {}
	for _, item in if result then result.Items else {} do
		table.insert(names, item.Label)
	end
	return names, result
end
local function suggests(source, label)
	local names = labels(source)
	assert(table.find(names, label), `{source} doesn't suggest {label}: {table.concat(names, ", ")}`)
end
local function suggestsNothing(source)
	local names = labels(source)
	assert(#names == 0, `{source} suggests {table.concat(names, ", ")}`)
end

suggests("local player = 1 print(pl|)", "player")
suggests("pri|", "print")
suggests("loc|", "local")
suggests("math.fl|", "floor")
suggests("string.|", "format")
suggests("local s = 'x' s:|", "upper")
suggests("('x'):|", "upper")
suggests("Vector3.|", "new")
suggests("local v = Vector3.new(1, 2, 3) v.|", "Magnitude")
suggests("local c = CFrame.new() c.Position.|", "Unit")
suggests("game:|", "GetService")
suggests("local p = game:GetService('Players') p.|", "LocalPlayer")
suggests("workspace.|", "Baseplate")
suggests("workspace.Baseplate.|", "Name")
suggests("for _, child in workspace:GetChildren() do child:| end", "FindFirstChild")
suggests("for _, child in ipairs(workspace:GetChildren()) do child.| end", "Name")
suggests("game:GetService(\"|", "Players")
suggests("game:GetService('Rep|", "ReplicatedStorage")
suggests("Instance.new(\"|", "Part")
suggests("local a = Instance.new('Part') a.|", "Name")
suggests("task.w|", "wait")
suggests("gtfv|", "getfenv") -- Typed letters in order
suggestsNothing("local pla|")
suggestsNothing("-- pri|")
suggestsNothing("print('pri|')")
suggestsNothing("local x = 1|")
suggestsNothing("unknownThing.|")
suggestsNothing("game:Name|")

local names = labels("game:|")
assert(not table.find(names, "Name"), "only methods after :")
local first = labels("local function format() end form|")
assert(first[1] == "format", "locals come first")
local _, spaced = labels("workspace.|")
for _, item in spaced.Items do
	if item.Label == "Left Arm" then
		assert(item.Insert == '["Left Arm"]' and item.From == 10, "names that aren't identifiers are indexed")
	end
end
local _, typed = labels("math.fl|")
assert(typed.From == 6, "replaces the typed word")
assert(#labels("|", { Explicit = true }) > 0, "explicit completion of nothing")
local scoped = labels("do local inner = 1 end inn|")
assert(not table.find(scoped, "inner"), "locals out of scope aren't suggested")

print("Dex script editor checks passed")
