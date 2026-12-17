-- Run with `lune run tests/LuauAnalysis.spec.luau` from the repository root.
-- Checks how the script editor's Luau tools read code that's easy to get wrong: the lexer, the highlighter,
-- the linter and completion.
local luau = require("@lune/luau")
local Helpers = require("./Helpers")

local DIRECTORY = "src/Dex_Client/main_NewDex/Extensions/CodeExecution/Luau/"
-- The modules require their siblings through script.Parent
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
local Lexer = load("Lexer")
load("Globals")
local Linter = load("Linter")
local Completion = load("Completion")
-- The highlighter is shared with the Remote Spy, so it lives in Core
local Highlighter = Helpers.load("src/Dex_Client/main_NewDex/Core/Highlighter.luau")

-- Luau itself accepts the code, so the linter mustn't call it wrong
local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

local function messages(source: string): { string }
	local result = {}
	for _, diagnostic in (Linter.lint(source)) do
		table.insert(result, `{diagnostic.Severity}: {diagnostic.Message}`)
	end
	return result
end
local function clean(source: string)
	assert(compiles(source), `{source}\ndoesn't compile`)
	local found = messages(source)
	assert(#found == 0, `{source}\nhas {table.concat(found, ", ")}`)
end
local function has(source: string, expected: string)
	local found = messages(source)
	for _, message in found do
		if string.find(message, expected, 1, true) then
			return
		end
	end
	error(`{source}\nlacks {expected}: {table.concat(found, ", ")}`)
end

-- If-expressions inside if-expressions
clean("local a, b = true, false\nlocal x = if a then 1 else if b then 2 else 3\nprint(x)")
clean("local a, b = true, false\nlocal x = if a then if b then 1 else 2 else 3\nprint(x)")
clean("local a = true\nlocal f = if a then function() return 1 end else nil\nprint(f)")
-- The 'end' after them still closes the block around them
clean("local a, b = true, false\nif a then\n\tlocal x = if a then 1 else if b then 2 else 3\n\tprint(x)\nend")
has("local a = 1\nlocal x = if a then 1 else if a then 2 else 3\nend", "'end' has nothing to close")
clean("local a, b = 1, 2\nlocal x, y\nif a then x = if b then 1 else 2 else y = 3 end\nprint(x, y)")
clean("local a, b = 1, 2\nlocal x = if a then 1 elseif b then 2 else 3\nprint(x)")
-- A local isn't visible in its own if-expression
has("local x = if true then 1 else x\nprint(x)", "Unknown global 'x'")

-- Only assignments make globals, not the names 'local', 'for' and 'type' declare
has("do local ok, err = pcall(print) print(ok) end print(err)", "Unknown global 'err'")
has("do local a: number, b: string = 1, 'b' print(a) end print(b)", "Unknown global 'b'")
has("for i = 1, 3 do print(i) end print(i)", "Unknown global 'i'")
has("for k, v in pairs({}) do print(k, v) end print(v)", "Unknown global 'v'")
has("type Foo = string\nprint(Foo)", "Unknown global 'Foo'")
has("type T<A = string> = { A }\nprint(A)", "Unknown global 'A'")
has("local g: <T>(T) -> T = nil\nprint(g, T)", "Unknown global 'T'")
clean("first, second = 1, 2\nprint(first, second)")
clean("local function f() return total end\ntotal = 1\nprint(f())")

-- Attributes
clean("@native local function f() end\nf()")
clean("@[native] local function f() end\nf()")
clean("@[deprecated { use = 'g' }] local function f() end\nf()")

-- Type packs and generic function types
clean("local function f(): ...any return 1 end\nf()")
clean("type F = () -> ...number\nlocal f: F = nil\nprint(f)")
clean("local f = function(...): ...unknown return ... end\nprint(f)")
clean("type F = <T>(T) -> T\nlocal f: F = nil\nprint(f)")
clean("local f: <T, U...>(T, U...) -> (T, U...) = nil\nprint(f)")

-- Interpolated strings end at a line break, like other strings
do
	local source = "local s = `Hello \nprint(s)"
	assert(not compiles(source), "Luau doesn't allow line breaks in interpolated strings")
	local tokens = Lexer.tokenize(source)
	assert(tokens[4].Kind == "String" and tokens[4].Unfinished, "the string isn't finished")
	assert(tokens[4].Text == "`Hello ", "it ends at the line break")
	assert(tokens[5].Text == "print" and tokens[5].Line == 2, "the next line is code")
	has(source, "This string isn't closed")

	-- The code after it is still checked
	has("print(`Hello \nprint(undefinedThing)", "Unknown global 'undefinedThing'")
	local afterString = messages("local players = {}\nlocal s = `Hello \nprint(s)\nfor _, p in players do print(p) end")
	assert(#afterString == 1 and afterString[1] == "Error: This string isn't closed", table.concat(afterString, ", "))
	-- Escaped line breaks don't end it
	clean("print(`a\\\nb`)")
	clean("print(`a\\z\n   b {1}`)")
	-- The rest of a string after the code in it can end at a line break too
	local after = Lexer.tokenize("print(`{1} b\nx")
	assert(after[5].Text == "} b" and after[5].Unfinished, "the part after the code isn't finished")
	assert(after[#after].Text == "x" and after[#after].Kind == "Name", "the next line is code")
end

-- Highlighter
do
	local function kinds(source: string): { [string]: { string } }
		local result = {}
		local text = ""
		for _, token in Highlighter.tokenize(source) do
			text ..= token.Text
			result[token.Text] = result[token.Text] or {}
			table.insert(result[token.Text], token.Kind or "none")
		end
		assert(text == source, `lost part of {source}`)
		return result
	end

	-- A line break ends an interpolated string, so the code after it is colored as code
	local found = kinds("print(`Hello \nfor x in y do\nend")
	assert(found["for"] and found["for"][1] == "Keyword", "the next line is code")
	assert(found["`Hello \n"] and found["`Hello \n"][1] == "String", "the string ends at the line break")
	assert(kinds("print('Hello \nend')")["end"][1] == "Keyword", "quoted strings end at a line break too")

	-- The code in an interpolated string is colored as code
	found = kinds("print(`Hello {player.Name}!`)")
	assert(found["`Hello {"][1] == "String", "the text before the code")
	assert(found["player"][1] == "none" and found["Name"][1] == "none", "the code")
	assert(found["}!`"][1] == "String", "the text after the code")
	found = kinds("print(`{workspace} and {{1}}`)")
	assert(found["workspace"][1] == "Global", "globals in the code")
	assert(found["} and {"][1] == "String", "between two pieces of code")
	assert(found["}`"][1] == "String", "a table in the code doesn't end it")
	found = kinds("print(`a {`b {c}`} d`)")
	assert(found["`b {"][1] == "String" and found["c"][1] == "none", "interpolated strings inside interpolated strings")
	assert(found["} d`"][1] == "String", "the outer string goes on after the inner one")
	assert(kinds("print(`\\u{1F600} {x}`)")["`\\u{1F600} {"][1] == "String", "escaped code points aren't code")
	assert(kinds("print(`\\{x}`)")["`\\{x}`"][1] == "String", "escaped braces aren't code")

	-- Members aren't colored as globals, whatever their name
	found = kinds("part.CFrame = CFrame.new()")
	assert(found["CFrame"][1] == "none" and found["CFrame"][2] == "Global", "a property named like a global")
	found = kinds("label.Font = Enum.Font.Gotham")
	assert(found["Font"][1] == "none" and found["Font"][2] == "none", "a property and an enum")
	assert(found["Enum"][1] == "Global", "the global itself")
	assert(kinds("x = result.Instance")["Instance"][1] == "none", "after a dot")
	-- After ':' it's a method, which is a call, or a type, which is colored the same everywhere
	found = kinds("local function f(cf: CFrame): CFrame return cf end\ntype F = (CFrame) -> CFrame")
	for index = 1, 4 do
		assert(found["CFrame"][index] == "Global", "types are colored the same after ':' and '->'")
	end
	assert(kinds("obj:Destroy()")["Destroy"][1] == "Call", "methods are calls")
	assert(kinds("x = 'a' .. Vector3")["Vector3"][1] == "Global", "after '..' it's a global")
	assert(kinds("x = y :: Instance")["Instance"][1] == "Global", "after '::' it's a global")
	assert(kinds("x = part. CFrame")["CFrame"][1] == "none", "with a space after the dot")
	assert(kinds("part.Destroy(part)")["Destroy"][1] == "Call", "calls are still colored")
end

-- Completion
local PROVIDER = {
	Global = function(name)
		if name == "game" then
			return { Kind = "Instance", Class = "DataModel" }
		elseif name == "workspace" then
			return { Kind = "Instance", Class = "Workspace" }
		end
		return nil
	end,
	Members = function()
		return {
			{ Name = "Name", Kind = "Property" },
			{ Name = "Character", Kind = "Property" },
			{ Name = "CharacterAdded", Kind = "Event" },
			{ Name = "Humanoid", Kind = "Child" },
			{ Name = "HumanoidRootPart", Kind = "Child" },
			{ Name = "GetService", Kind = "Method" },
		}
	end,
	Index = function()
		return { Kind = "Instance", Class = "Instance" }
	end,
	Call = function(_, name, given)
		if name == "GetService" then
			return { Kind = "Instance", Class = given[1] }
		end
		return nil
	end,
}
local function suggest(source: string, explicit: boolean?)
	local cursor = string.find(source, "|", 1, true)
	local text = string.gsub(source, "|", "")
	return Completion.complete(text, cursor, PROVIDER, { Explicit = explicit })
end
local function labels(source: string, explicit: boolean?): { string }
	local result = suggest(source, explicit)
	local names = {}
	for _, item in if result then result.Items else {} do
		table.insert(names, item.Label)
	end
	return names
end
local function suggests(source: string, label: string, explicit: boolean?)
	local names = labels(source, explicit)
	assert(table.find(names, label), `{source} doesn't suggest {label}: {table.concat(names, ", ")}`)
end
local function suggestsNothing(source: string, explicit: boolean?)
	local names = labels(source, explicit)
	assert(#names == 0, `{source} suggests {table.concat(names, ", ")}`)
end

-- A word that's already typed in full closes the suggestions, so Enter ends the line or runs the code
suggestsNothing("for i = 1, 10 do|")
suggestsNothing("if x then\nelse|")
suggestsNothing("workspace.Part.Parent = nil|")
suggestsNothing("local player = game:GetService('Players')\nlocal n = player.Name|")
suggestsNothing("local c = workspace.Character|")
suggestsNothing("local hum = workspace.Humanoid|")
suggestsNothing("local f = math.floor|")
-- They're back while the word goes on, and on request
suggests("local hum = workspace.Humanoid|", "HumanoidRootPart", true)
suggests("local hum = workspace.HumanoidR|", "HumanoidRootPart")
suggests("local c = workspace.Character|", "CharacterAdded", true)
suggests("for i = 1, 10 do|", "do", true)
assert(labels("local c = workspace.Character|", true)[1] == "Character", "what's typed comes first")
assert(labels("local done = 1\nwhile do|", true)[1] == "do", "what's typed comes first, before locals")
suggests("local done = 1\nwhile do|", "done", true)
suggests("local done = 1\nprint(don|)", "done")

-- A local isn't visible in its own value
do
	local names = labels("local players = game:GetService('Players')\nlocal player = pla|")
	assert(names[1] == "players", `the local being declared isn't suggested: {table.concat(names, ", ")}`)
	assert(not table.find(names, "player"), "the local being declared isn't suggested")
end
suggestsNothing("local humanoid = hum|")
suggests("local humanoid = 1\nhum|", "humanoid")
suggests("local abc = 1\nab|", "abc")
suggests("local abc = 1 ab|", "abc")
suggests("local abc = 1\n|", "abc", true)
suggests("local abc = 1; |", "abc", true)
assert(not table.find(labels("local abc = |", true), "abc"), "not while its value is being written")
assert(not table.find(labels("local abc = 1 + |", true), "abc"), "not while its value goes on")
-- It can be used once its statement ends, even in the same line
suggests("local x, y = 1, 2 print(x|)", "x", true)
suggests("local x = if true then 1 else 2\nprint(|)", "x", true)
assert(not table.find(labels("local x = if true then 1 else |", true), "x"), "not in its own if-expression")
-- Its type comes from the earlier local of the same name
suggests("local gui = game\nlocal gui = gui.|", "GetService")
suggests("local gui = game\nlocal gui2 = gui.|", "GetService")

-- Locals that are out of scope aren't suggested as globals
assert(not table.find(labels("do local ok, response = pcall(print) end\nresp|"), "response"), "a second local")
assert(not table.find(labels("for index = 1, 3 do end\ninde|"), "index"), "a loop variable")
assert(not table.find(labels("type Foo = string\nFo|"), "Foo"), "a type")
suggests("first, second = 1, 2\nsec|", "second")

-- Globals assigned after the cursor can be given
do
	local text = "pri|\nfunction helper() end"
	local cursor = string.find(text, "|", 1, true)
	local source = string.gsub(text, "|", "")
	local result = Completion.complete(source, cursor, PROVIDER, { Globals = { helper = true } })
	local found = false
	for _, item in result.Items do
		found = found or (item.Label == "helper" and item.Kind == "Global")
	end
	assert(not found, "helper doesn't match pri")
	result = Completion.complete("hel", 4, PROVIDER, { Globals = { helper = true } })
	assert(result and result.Items[1].Label == "helper" and result.Items[1].Kind == "Global", "given globals")
end

-- Comments
suggestsNothing("--[TODO] fix pri|")
suggestsNothing("--[==[ a pri|")
suggestsNothing("print(1) -- pri|")
suggests("-- note\npri|", "print")
suggests("-- note\n|", "print", true)
suggests("print(1) -- note\n  |", "print", true)
suggests("--[[ note ]] pri|", "print")
suggests("--[==[ a ]==]\npri|", "print")

print("Luau analysis checks passed")
