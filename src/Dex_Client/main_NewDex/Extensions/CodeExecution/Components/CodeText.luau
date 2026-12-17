-- Text helpers for the code editor, the command bar and the run confirmation: where an edit happened,
-- indenting lines, the undo history, and a preview of code that can't hide any of it. They don't use Roblox.

local CodeText = {}

--- One level of indentation. Tabs are stored as this.
CodeText.INDENT = "    "

local INDENT = CodeText.INDENT
local HISTORY_STEPS = 200
local HISTORY_BYTES = 4000000 -- Text kept for undo, all steps together
local MAX_PREVIEW = 20000 -- Longest code shown when asking to run it
local MAX_PREVIEW_INDENT = 16
-- Indent after lines ending in these
local OPENERS = { "then%s*$", "do%s*$", "else%s*$", "repeat%s*$", "function%s*[%w_%.:]*%s*%b()%s*$", "[{%(%[]%s*$" }
-- Characters that don't show themselves, or show as blank space that the gaps rule doesn't shorten: spaces
-- other than the ASCII one, line and paragraph separators, zero width spaces and joiners, marks and
-- overrides of the writing direction, fillers and the byte order mark. Luau only allows them in strings
-- and comments, where they could still push code out of view or change how it reads.
local INVISIBLE = {
	"\xC2[\xA0\xAD]", -- U+00A0, U+00AD
	"\xCD\x8F", -- U+034F
	"\xD8\x9C", -- U+061C
	"\xE1\x85[\x9F\xA0]", -- U+115F, U+1160
	"\xE1\x9A\x80", -- U+1680
	"\xE1\xA0\x8E", -- U+180E
	"\xE2\x80[\x80-\x8F\xA8-\xAF]", -- U+2000 to U+200F, U+2028 to U+202F
	"\xE2\x81[\x9F-\xA4\xA6-\xA9]", -- U+205F to U+2064, U+2066 to U+2069
	"\xE3\x80\x80", -- U+3000
	"\xE3\x85\xA4", -- U+3164
	"\xEF\xBB\xBF", -- U+FEFF
	"\xEF\xBE\xA0", -- U+FFA0
}

--- Returns what was removed, what was inserted, and where, by comparing the text before and after an edit.
function CodeText.difference(old: string, new: string): (string, string, number)
	local limit = math.min(#old, #new)
	local prefix = 0
	while prefix < limit and string.byte(old, prefix + 1) == string.byte(new, prefix + 1) do
		prefix += 1
	end
	local suffix = 0
	while suffix < limit - prefix and string.byte(old, #old - suffix) == string.byte(new, #new - suffix) do
		suffix += 1
	end
	return string.sub(old, prefix + 1, #old - suffix), string.sub(new, prefix + 1, #new - suffix), prefix + 1
end

--- Returns the line, the column and the start of the line of a position in text.
function CodeText.locate(text: string, position: number): (number, number, number)
	local line, lineStart = 1, 1
	local index = string.find(text, "\n", 1, true)
	while index and index < position do
		line += 1
		lineStart = index + 1
		index = string.find(text, "\n", index + 1, true)
	end
	return line, position - lineStart + 1, lineStart
end

--[[
	Returns where a line break that was just typed is in source. Comparing the old and new text can't tell
	which of several line breaks in a row is the new one, so this uses the caret: it's after the new line break
	once the box has moved it, and on it before then. caretBefore is where the caret was before the edit.
	Returns fallback when the caret isn't next to a line break.
]]
function CodeText.newlineAt(source: string, caret: number, caretBefore: number, fallback: number): number
	local after = caret > 1 and string.sub(source, caret - 1, caret - 1) == "\n"
	local on = caret > 0 and string.sub(source, caret, caret) == "\n"
	if after and on then
		-- Between two line breaks: the caret only stayed if it's where it was before the edit
		return if caret == caretBefore then caret else caret - 1
	elseif after then
		return caret - 1
	elseif on then
		return caret
	end
	return fallback
end

--- Returns the indentation for the line after line: the same as line's, and a level more after a block opener.
function CodeText.indentAfter(line: string): string
	local indentation = string.match(line, "^[ ]*") or ""
	for _, pattern in OPENERS do
		if string.find(line, pattern) then
			return indentation .. INDENT
		end
	end
	return indentation
end

--- The brackets and quotes the editor closes, by what opens them
CodeText.PAIRS = { ["("] = ")", ["["] = "]", ["{"] = "}", ['"'] = '"', ["'"] = "'", ["`"] = "`" }

-- Openers and closers of blocks: while and for count by their do, and if by itself, as then and
-- elseif don't open another
local BLOCK_DEPTH = { ["function"] = 1, ["if"] = 1, ["do"] = 1, ["repeat"] = 1, ["end"] = -1, ["until"] = -1 }

--[[
	What closes the block the line before position opens, when code has fewer closers than openers:
	"end" after then, do or function(...), "until" after repeat, or nil. tokens are Lexer tokens of
	source; else and elseif lines continue a block, so they get nothing.
]]
function CodeText.blockCloser(source: string, position: number, tokens): string?
	local _, _, lineStart = CodeText.locate(source, position)
	local line = string.sub(source, lineStart, position - 1)
	local closer
	if string.find(line, "^%s*repeat%s*$") or string.find(line, "[^%w_]repeat%s*$") then
		closer = "until"
	elseif string.find(line, "^%s*else%s*$") or string.find(line, "^%s*elseif[^%w_]") then
		return nil
	elseif
		string.find(line, "[^%w_]then%s*$")
		or string.find(line, "[^%w_]do%s*$")
		or string.find(line, "^%s*do%s*$")
		or string.find(line, "function%s*[%w_%.:]*%s*%b()%s*$")
	then
		closer = "end"
	else
		return nil
	end
	return if CodeText.blockDepth(tokens) > 0 then closer else nil
end

--- How many more blocks code opens than it closes, from its Lexer tokens
function CodeText.blockDepth(tokens): number
	local depth = 0
	for _, token in tokens do
		if token.Kind == "Keyword" then
			depth += BLOCK_DEPTH[token.Text] or 0
		end
	end
	return depth
end

--[[
	The word a line that starts a block is missing at its end: "do" for for and while, "then" for if
	and elseif, or nil when it has it or isn't one. The line's brackets have to be closed, so a header
	still being typed, such as for i in pairs(, gets nothing.
]]
function CodeText.missingHeaderWord(line: string): string?
	local word
	if string.find(line, "^%s*for[%s%(]") or string.find(line, "^%s*while[%s%(]") then
		word = "do"
	elseif string.find(line, "^%s*if[%s%(]") or string.find(line, "^%s*elseif[%s%(]") then
		word = "then"
	else
		return nil
	end
	if string.find(line, "[^%w_]" .. word .. "%s*$") or string.find(line, "[^%w_]" .. word .. "[^%w_]") then
		return nil
	end
	local depth = 0
	for character in string.gmatch(string.gsub(line, "%b\"\"", ""), "[%(%)%[%]{}]") do
		depth += if string.find(character, "[%(%[{]") then 1 else -1
		if depth < 0 then
			return nil
		end
	end
	return if depth == 0 then word else nil
end

--[[
	Whether typing opener at position should add its closer after it: brackets close before blank
	space, the end of the line or another closer, and quotes also only after something that isn't a
	word, so isn't's apostrophe stays alone. source is the text before the opener was typed.
]]
function CodeText.shouldClose(source: string, position: number, opener: string): boolean
	local after = string.sub(source, position, position)
	if after ~= "" and not string.find(after, "[%s%)%]},;]") then
		return false
	end
	if opener == '"' or opener == "'" or opener == "`" then
		local before = string.sub(source, position - 1, position - 1)
		if string.find(before, "[%w_\\]") or before == opener then
			return false
		end
		-- Not inside a string on this line: an even number of the quote before
		local _, _, lineStart = CodeText.locate(source, position)
		local _, count = string.gsub(string.sub(source, lineStart, position - 1), "%" .. opener, "")
		return count % 2 == 0
	end
	return true
end

--[[
	Returns the start of the first line that a selection touches and the end of its last line, which is the line
	break after it or #source + 1. anchor and cursor are the ends of the selection in either order, and the same
	for a caret. A selection that ends at the start of a line doesn't include that line.
]]
function CodeText.lineRange(source: string, anchor: number, cursor: number): (number, number)
	local first, last = math.min(anchor, cursor), math.max(anchor, cursor)
	local _, _, start = CodeText.locate(source, first)
	local finish = string.find(source, "\n", if last > first then last - 1 else last, true) or (#source + 1)
	return start, finish
end

--[[
	Adds a level of indentation to each line of block that isn't blank, or with outdent, removes up to a level
	of spaces from each line. Returns the new block and how many characters its first line gained, which is
	negative when it lost some.
]]
function CodeText.indentLines(block: string, outdent: boolean?): (string, number)
	local firstChange = nil
	local changed = string.gsub(block .. "\n", "([^\n]*)\n", function(line)
		local result = line
		if outdent then
			result = string.gsub(line, "^ ? ? ? ?", "", 1)
		elseif string.find(line, "%S") then
			result = INDENT .. line
		end
		firstChange = firstChange or (#result - #line)
		return result .. "\n"
	end)
	return string.sub(changed, 1, -2), firstChange or 0
end

--[[
	Returns code as it's shown before it runs, and how many lines it has. Every line break stays, so nothing
	can look like part of the line above it; a line break that Luau sees ends a comment too. Long gaps in a
	line, deep indentation and runs of blank lines are shortened, so they can't push code out of view.
	Control characters, and characters that are invisible or only blank space, are shown as escapes, and
	very long code is cut at a line, with a note.
]]
function CodeText.preview(source: string): (string, number)
	local text = string.gsub(source, "\r\n?", "\n")
	text = string.gsub(text, "\t", INDENT)
	text = string.gsub(text, "[\v\f]", " ")
	text = string.gsub(text, "%c", function(character)
		return if character == "\n" then character else `\\{string.byte(character)}`
	end)
	for _, pattern in INVISIBLE do
		text = string.gsub(text, pattern, function(character)
			return string.format("\\u{%04X}", utf8.codepoint(character))
		end)
	end
	local _, breaks = string.gsub(text, "\n", "")
	local lines = breaks + 1
	text = string.gsub(text, "%s+", function(run)
		local _, count = string.gsub(run, "\n", "")
		if count == 0 then
			return if #run > #INDENT then INDENT else run
		end
		local indentation = string.match(run, "[^\n]*$") or ""
		return string.rep("\n", math.min(count, 2)) .. string.sub(indentation, 1, MAX_PREVIEW_INDENT)
	end)
	if #text > MAX_PREVIEW then
		local kept = string.sub(text, 1, MAX_PREVIEW)
		local lastBreak = string.match(kept, "^.*()\n")
		if lastBreak then
			kept = string.sub(kept, 1, lastBreak - 1)
		end
		text = `{kept}\n[The rest of the code isn't shown here]`
	end
	return text, lines
end

local History = {}
History.__index = History

--[[
	Creates an undo history of { Text, Cursor } snapshots. It keeps up to limit steps, and drops the oldest
	when they hold more than maxBytes of text together.
]]
function CodeText.history(limit: number?, maxBytes: number?)
	return setmetatable({
		_undo = {},
		_redo = {},
		_bytes = 0,
		_limit = limit or HISTORY_STEPS,
		_maxBytes = maxBytes or HISTORY_BYTES,
		_last = nil,
	}, History)
end

-- Adds a step that can be undone, dropping the oldest ones over the limits
function History:_push(text: string, cursor: number)
	local top = self._undo[#self._undo]
	if top and top.Text == text then
		return
	end
	table.insert(self._undo, { Text = text, Cursor = cursor })
	self._bytes += #text
	while #self._undo > self._limit or (self._bytes > self._maxBytes and #self._undo > 1) do
		self._bytes -= #table.remove(self._undo, 1).Text
	end
end

--[[
	Saves the text from before an edit, with the caret it had then, and forgets what was undone. edit is
	{ Kind, At }, so that typing a word or erasing one is a single step: Kind "Type" is a word character typed
	at At, and "Erase" is characters removed up to At. Other edits are steps of their own.
]]
function History:Record(text: string, cursor: number, edit: { Kind: string, At: number }?)
	local last = self._last
	self._last = edit
	table.clear(self._redo)
	if edit and last and edit.Kind == last.Kind then
		local continues = if edit.Kind == "Type"
			then edit.At == last.At + 1
			else edit.At <= last.At and edit.At >= last.At - 64 -- Held Backspace erases more at a time
		if continues then
			return
		end
	end
	self:_push(text, cursor)
end

--- Returns the text and caret before the last step, or nil if there's nothing to undo. current is the text now.
function History:Undo(current: string, cursor: number): (string?, number?)
	self._last = nil
	while #self._undo > 0 do
		local entry = table.remove(self._undo)
		self._bytes -= #entry.Text
		if entry.Text ~= current then
			table.insert(self._redo, { Text = current, Cursor = cursor })
			return entry.Text, entry.Cursor
		end
	end
	return nil, nil
end

--- Returns the text and caret of the last step that was undone, or nil if there's nothing to redo.
function History:Redo(current: string, cursor: number): (string?, number?)
	self._last = nil
	while #self._redo > 0 do
		local entry = table.remove(self._redo)
		if entry.Text ~= current then
			self:_push(current, cursor)
			return entry.Text, entry.Cursor
		end
	end
	return nil, nil
end

--- Forgets every step, for when other text is loaded.
function History:Clear()
	table.clear(self._undo)
	table.clear(self._redo)
	self._bytes = 0
	self._last = nil
end

return CodeText
