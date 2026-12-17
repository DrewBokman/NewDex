-- Run with `lune run Tests/DexEditors.spec.luau` from the repository root.
-- Checks the parts of Dex's editors that don't need Roblox.
local Highlighter = require("../src/Dex_Client/main_NewDex/Core/Highlighter")
local Sequence = require("../src/Dex_Client/main_NewDex/Core/Sequence")

-- Highlighter: nothing is lost, whatever the code, and it ends
local SOURCES = {
	"",
	"local x = 1",
	'print("a < b & c", \'d\')',
	"-- comment",
	"--[[ long ]] x",
	"--[==[ a ]] b ]==] y",
	"[[ long string ]] z",
	'"unfinished',
	'"escaped \\" quote"',
	'"backslash\\',
	"--[[ unfinished",
	"`{1}`",
	"0x1F 1e5 .5 1_000",
	"a.b:c(d)[e]",
	"\t \n \r",
	"héllo ☃",
	"~= <= >= .. ...",
}
for _, source in SOURCES do
	local text = ""
	for _, token in Highlighter.tokenize(source) do
		assert(#token.Text > 0, `empty token in {source}`)
		text ..= token.Text
	end
	assert(text == source, `lost part of {source}: {text}`)
end

local function kindOf(source, word)
	for _, token in Highlighter.tokenize(source) do
		if token.Text == word then
			return token.Kind
		end
	end
	return "missing"
end
assert(kindOf("local x = nil", "local") == "Keyword", "keyword")
assert(kindOf("local x = nil", "nil") == "Number", "literal")
assert(kindOf("print(x)", "print") == "Call", "call")
assert(kindOf("x = workspace", "workspace") == "Global", "global")
assert(kindOf("localx = 1", "localx") == nil, "words aren't split")
assert(kindOf('x = "local"', '"local"') == "String", "string")
assert(kindOf("--[==[ a ]] b ]==] y", "y") == nil, "long comment ends at its own level")

local formatted = Highlighter.format('x = "<b>" -- &', { String = "00ff00" })
assert(not string.find(formatted, "<b>", 1, true), "rich text is escaped")
assert(string.find(formatted, '<font color="#00ff00">&quot;&lt;b&gt;&quot;</font>', 1, true), "strings are colored")
assert(string.find(formatted, "&amp;", 1, true), "ampersands are escaped")

-- Long code is colored from a byte on: what's before is read, not shown, so a comment open there still colors
local code = "--[[ open\nstill ]] x = 1"
local from = string.find(code, "still", 1, true)
local part = Highlighter.format(code, { Comment = "888888", Number = "ff0000" }, nil, from)
assert(not string.find(part, "open", 1, true), "the text before is left out")
assert(string.find(part, '^<font color="#888888">still %]%]</font>'), `the rest of the comment is colored ({part})`)
assert(string.find(part, '<font color="#ff0000">1</font>', 1, true), "and so is what follows")

-- Sequence
local points = Sequence.normalize({ { Time = 0.8, Value = 3 }, { Time = 0.1, Value = 1 }, { Time = 0.5, Value = 2 } })
assert(points[1].Value == 1 and points[2].Value == 2 and points[3].Value == 3, "sorted")
assert(points[1].Time == 0 and points[3].Time == 1, "starts at 0 and ends at 1")

local original = points[2].Time
local moved = Sequence.update(points, 2, { Time = 5 })
assert(moved[2].Time == 1 and points[2].Time == original, "limited by its neighbor, and the original is unchanged")
assert(Sequence.update(points, 1, { Time = 0.5 })[1].Time == 0, "the first can't be moved")
assert(Sequence.update(points, 3, { Time = 0.5 })[3].Time == 1, "the last can't be moved")

local added, index = Sequence.add(points, { Time = 0.7, Value = 9 })
assert(index == 3 and added[3].Value == 9 and #added == 4 and #points == 3, "added in order")
added, index = Sequence.add(points, { Time = 0, Value = 9 })
assert(index == 2 and added[1].Value == 1, "never added before the first")
added, index = Sequence.add(points, { Time = 1, Value = 9 })
assert(index == 3 and added[4].Value == 3 and added[4].Time == 1, "never added after the last")

local full = points
for position = 1, 30 do
	full = Sequence.add(full, { Time = position / 31, Value = position }) or full
end
assert(#full == Sequence.MAX_POINTS, "limited in number")
for position = 2, #full do
	assert(full[position].Time >= full[position - 1].Time, "times never decrease")
end

assert(Sequence.remove(points, 1) == points and Sequence.remove(points, 3) == points, "ends can't be removed")
assert(#Sequence.remove(points, 2) == 2, "others can be removed")

print("Dex editor checks passed")
