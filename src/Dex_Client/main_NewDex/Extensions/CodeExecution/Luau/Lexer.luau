--[[
	Tokens are { Kind, Text, Start, Finish, Line, Column, Unfinished? }
	Kind is Name, Keyword, Number, String, Comment or Symbol

	Interpolated strings are split at their braces. OpensExpression is set on parts that end with {
]]

local Lexer = {}

--- Words that can't be used as names. continue is contextual in Luau, but is treated as one.
Lexer.Keywords = {}
for word in
	string.gmatch(
		"and break continue do else elseif end false for function if in local nil not or repeat return then true until while",
		"%a+"
	)
do
	Lexer.Keywords[word] = true
end

-- Symbols of more than one character, by length
local SYMBOLS = { [2] = {}, [3] = {} }
for _, symbol in { "...", "..=", "//=", "..", "==", "~=", "<=", ">=", "+=", "-=", "*=", "/=", "%=", "^=", "//", "->", "::", "!=", "&&", "||" } do
	SYMBOLS[#symbol][symbol] = true
end

--- Splits code into tokens, comments included. Whitespace isn't kept.
function Lexer.tokenize(source: string)
	local tokens = {}
	local position, line, lineStart = 1, 1, 1
	local length = #source
	-- Brace depth of each open interpolated string
	local templates = {}

	local function add(kind, finish, unfinished)
		local text = string.sub(source, position, finish)
		local token = {
			Kind = kind,
			Text = text,
			Start = position,
			Finish = finish,
			Line = line,
			Column = position - lineStart + 1,
			Unfinished = unfinished or nil,
		}
		table.insert(tokens, token)
		-- Strings and comments may span lines
		if (kind == "String" or kind == "Comment") and string.find(text, "\n", 1, true) then
			for newline in string.gmatch(text, "()\n") do
				line += 1
				lineStart = position + newline
			end
		end
		position = finish + 1
		return token
	end

	-- Reads part of an interpolated string. Returns true if an expression follows.
	-- Like a quoted string, it isn't finished if the line ends first.
	local function readTemplate()
		local index = position + 1
		while index <= length do
			local character = string.sub(source, index, index)
			if character == "\\" then
				local _, escape = string.find(source, "^\\u{%x*}", index)
				index = if escape then escape + 1 else index + 2
				-- \z skips the following whitespace, including line breaks
				if not escape and string.sub(source, index - 1, index - 1) == "z" then
					index = string.find(source, "%S", index) or length + 1
				end
			elseif character == "`" then
				add("String", index)
				return false
			elseif character == "{" then
				add("String", index).OpensExpression = true
				return true
			elseif character == "\n" then
				add("String", index - 1, true)
				return false
			else
				index += 1
			end
		end
		add("String", length, true)
		return false
	end

	while position <= length do
		local character = string.sub(source, position, position)
		if character == "\n" then
			position += 1
			line += 1
			lineStart = position
		elseif string.find(character, "^%s") then
			local _, finish = string.find(source, "^[^%S\n]+", position)
			position = finish + 1
		elseif string.sub(source, position, position + 1) == "--" then
			local equals = string.match(source, "^%-%-%[(=*)%[", position)
			if equals then
				local _, finish = string.find(source, `]{equals}]`, position, true)
				add("Comment", finish or length, finish == nil)
			else
				local newline = string.find(source, "\n", position, true)
				add("Comment", if newline then newline - 1 else length)
			end
		elseif string.match(source, "^%[=*%[", position) then
			local equals = string.match(source, "^%[(=*)%[", position)
			local _, finish = string.find(source, `]{equals}]`, position, true)
			add("String", finish or length, finish == nil)
		elseif character == '"' or character == "'" then
			local index, finish = position + 1, nil
			while index <= length do
				local current = string.sub(source, index, index)
				if current == "\\" then
					-- \z skips the following whitespace, including line breaks
					index += 2
					if string.sub(source, index - 1, index - 1) == "z" then
						index = string.find(source, "%S", index) or length + 1
					end
				elseif current == character then
					finish = index
					break
				elseif current == "\n" then
					break
				else
					index += 1
				end
			end
			add("String", finish or math.min(index - 1, length), finish == nil)
		elseif character == "`" then
			if readTemplate() then
				table.insert(templates, 0)
			end
		elseif string.find(character, "%d") or (character == "." and string.find(source, "^%.%d", position)) then
			local _, finish = string.find(source, "^0[xXbB][%x_]*", position)
			if not finish then
				_, finish = string.find(source, "^[%d_]*%.?[%d_]*", position)
				local _, exponent = string.find(source, "^[eE][%+%-]?[%d_]+", finish + 1)
				finish = exponent or finish
			end
			add("Number", finish)
		elseif string.find(character, "[%a_]") then
			local _, finish = string.find(source, "^[%w_]+", position)
			local word = string.sub(source, position, finish)
			add(if Lexer.Keywords[word] then "Keyword" else "Name", finish)
		elseif character == "}" and #templates > 0 and templates[#templates] == 0 then
			table.remove(templates)
			if readTemplate() then
				table.insert(templates, 0)
			end
		else
			local _, finish = string.find(source, "^[\192-\255][\128-\191]*", position)
			finish = finish or position
			if SYMBOLS[3][string.sub(source, position, position + 2)] then
				finish = position + 2
			elseif SYMBOLS[2][string.sub(source, position, position + 1)] then
				finish = position + 1
			end
			if #templates > 0 then
				if character == "{" then
					templates[#templates] += 1
				elseif character == "}" then
					templates[#templates] -= 1
				end
			end
			add("Symbol", finish)
		end
	end
	return tokens
end

return Lexer
