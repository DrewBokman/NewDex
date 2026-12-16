-- Run with `lune run tests/CodeuiText.spec.luau` from the repository root.
-- Checks the text helpers of the code editor, the command bar and the run confirmation: where a typed line
-- break is, indenting, the undo history and the preview of code before it runs.
local Helpers = require("./Helpers")

local CodeText = Helpers.load("src/Dex_Client/main_NewDex/Extensions/CodeExecution/Components/CodeText.luau")

-- A line break typed at the end of a line that isn't the last one: the next character is a line break too, so
-- comparing the texts finds it one character late, and the caret has to say where it is
do
	local old, new = "if x then\nend", "if x then\n\nend"
	local _, inserted, at = CodeText.difference(old, new)
	assert(inserted == "\n" and at == 11, "the comparison alone is a character late")
	-- The box has moved the caret past the new line break
	assert(CodeText.newlineAt(new, 11, 10, at) == 10, "after the caret moved")
	-- The text changed but the caret hasn't moved yet
	assert(CodeText.newlineAt(new, 10, 10, at) == 10, "before the caret moved")
	local _, _, lineStart = CodeText.locate(new, 10)
	assert(string.sub(new, lineStart, 9) == "if x then", "the line Enter was pressed on")

	-- At the start of a line, after another line break
	new = "abc\n\ndef"
	assert(CodeText.newlineAt(new, 6, 5, 5) == 5, "start of a line, after the caret moved")
	assert(CodeText.newlineAt(new, 5, 5, 5) == 5, "start of a line, before the caret moved")
	assert(CodeText.newlineAt("ab\ncd", 3, 3, 3) == 3, "in the middle of a line")
	assert(CodeText.newlineAt("abc", 2, 2, 7) == 7, "no line break next to the caret")
end

-- Accepting a suggestion with Enter replaces the word up to where Enter was pressed, and keeps the line break
do
	local old = "local p = game:GetSer\nprint(p)"
	local new = "local p = game:GetSer\n\nprint(p)"
	local at = CodeText.newlineAt(new, 23, 22, select(3, CodeText.difference(old, new)))
	local accepted = string.sub(old, 1, 15) .. "GetService" .. string.sub(old, at)
	assert(accepted == "local p = game:GetService\nprint(p)", accepted)
end

-- Indentation after a line
assert(CodeText.indentAfter("if x then") == "    ", "after then")
assert(CodeText.indentAfter("    for i = 1, 3 do") == "        ", "after do, keeping the indentation")
assert(CodeText.indentAfter("    local f = function(a, b)") == "        ", "after function()")
assert(CodeText.indentAfter("    print(1)") == "    ", "keeps the indentation")
assert(CodeText.indentAfter("") == "", "nothing")

-- Lines that a selection touches
do
	local source = "aa\nbb\ncc\ndd"
	local start, finish = CodeText.lineRange(source, 5, 8)
	assert(start == 4 and finish == 9, `two lines ({start}, {finish})`)
	start, finish = CodeText.lineRange(source, 8, 5)
	assert(start == 4 and finish == 9, "either order")
	-- Ending at the start of a line leaves that line out
	start, finish = CodeText.lineRange(source, 4, 10)
	assert(start == 4 and finish == 9, `whole lines ({start}, {finish})`)
	start, finish = CodeText.lineRange(source, 11, 11)
	assert(start == 10 and finish == 12, "a caret on the last line")
end

-- Indenting and outdenting lines
do
	local changed, first = CodeText.indentLines("a\n\n  b")
	assert(changed == "    a\n\n      b" and first == 4, changed)
	changed, first = CodeText.indentLines("      a\n  b\nc", true)
	assert(changed == "  a\nb\nc" and first == -4, changed)
	changed, first = CodeText.indentLines("x", true)
	assert(changed == "x" and first == 0, "nothing to outdent")
end

-- Undo and redo
do
	local history = CodeText.history()
	-- Typing a word is one step
	history:Record("", 1, { Kind = "Type", At = 1 })
	history:Record("a", 2, { Kind = "Type", At = 2 })
	history:Record("ab", 3, { Kind = "Type", At = 3 })
	-- A space is a step of its own, and starts the next word
	history:Record("abc", 4)
	history:Record("abc ", 5, { Kind = "Type", At = 5 })
	local text, caret = history:Undo("abc d", 6)
	assert(text == "abc " and caret == 5, `undo the second word ({text})`)
	text, caret = history:Undo("abc ", 5)
	assert(text == "abc" and caret == 4, "undo the space")
	text, caret = history:Undo("abc", 4)
	assert(text == "" and caret == 1, "undo the first word")
	assert(history:Undo("", 1) == nil, "nothing left to undo")
	text = history:Redo("", 1)
	assert(text == "abc", "redo the first word")
	text = history:Redo("abc", 4)
	assert(text == "abc ", "redo the space")
	-- A new edit forgets what was undone
	history:Record("abc ", 5)
	assert(history:Redo("abc x", 6) == nil, "nothing to redo after an edit")

	-- Erasing with Backspace is one step
	history = CodeText.history()
	history:Record("hello", 6, { Kind = "Erase", At = 5 })
	history:Record("hell", 5, { Kind = "Erase", At = 4 })
	history:Record("hel", 4, { Kind = "Erase", At = 3 })
	assert(history:Undo("he", 3) == "hello", "one Backspace step")

	-- Steps that didn't change anything are skipped
	history = CodeText.history()
	history:Record("a", 2)
	history:Record("ab", 3)
	assert(history:Undo("ab", 3) == "a", "skips a step that matches the text now")

	-- Limits
	history = CodeText.history(3)
	for index = 1, 10 do
		history:Record(string.rep("x", index), index)
	end
	local count = 0
	while history:Undo("now", 1) do
		count += 1
	end
	assert(count == 3, `keeps 3 steps ({count})`)
	history = CodeText.history(100, 10)
	history:Record("12345678", 1)
	history:Record("abcdefgh", 1)
	assert(history:Undo("now", 1) == "abcdefgh" and history:Undo("abcdefgh", 1) == nil, "keeps 10 bytes")
	history:Record("a", 1)
	history:Clear()
	assert(history:Undo("b", 1) == nil, "cleared")
end

-- The preview before code runs keeps every line, so code can't look like part of a comment
do
	local source = "for _, p in game.Players:GetPlayers() do\n    -- don't kick:\n    p:Kick()\nend"
	local shown, lines = CodeText.preview(source)
	assert(shown == source and lines == 4, shown)

	-- A carriage return ends a comment for Luau too, so it's a line break
	shown, lines = CodeText.preview("-- note\rgame:Shutdown()")
	assert(shown == "-- note\ngame:Shutdown()" and lines == 2, shown)
	shown = CodeText.preview("a()\r\nb()")
	assert(shown == "a()\nb()", "Windows line breaks")

	-- Long gaps, deep indentation and many blank lines are shortened
	shown = CodeText.preview(`print(1){string.rep(" ", 300)}evil()`)
	assert(shown == "print(1)    evil()", shown)
	shown = CodeText.preview(`x(){string.rep("\n", 50)}y()`)
	assert(shown == "x()\n\ny()", shown)
	shown = CodeText.preview(`do\n{string.rep(" ", 200)}evil()\nend`)
	assert(shown == `do\n{string.rep(" ", 16)}evil()\nend`, shown)
	shown = CodeText.preview("\tx()")
	assert(shown == "    x()", "tabs")

	-- Characters that hide or reorder text are shown
	shown = CodeText.preview("a()\0b()")
	assert(shown == "a()\\0b()", shown)
	shown = CodeText.preview("-- \u{202E} x\u{200B}y")
	assert(shown == "-- \\u{202E} x\\u{200B}y", shown)
	-- Other spaces aren't shortened like ASCII ones, and a line separator might look like a line break
	shown = CodeText.preview(`s = "{string.rep("\u{3000}", 3)}\u{00A0}" -- a\u{2028}b()`)
	assert(shown == 's = "\\u{3000}\\u{3000}\\u{3000}\\u{00A0}" -- a\\u{2028}b()', shown)
	assert(CodeText.preview("print('héllo ☃')") == "print('héllo ☃')", "other characters stay")
	assert(CodeText.preview("print('–—…€')") == "print('–—…€')", "punctuation next to the escaped ones stays")

	-- Very long code is cut at a line, and says so
	local long = string.rep("print(1)\n", 5000)
	shown, lines = CodeText.preview(long)
	assert(lines == 5001, "counts the lines")
	assert(#shown < 21000, "cut")
	assert(string.find(shown, "print%(1%)\n%[The rest of the code isn't shown here%]$"), "cut at a line")
end

print("Code text checks passed")
