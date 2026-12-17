
local Highlighter = {}

local KEYWORDS, GLOBALS = {}, {}
for word in
	string.gmatch(
		"and break continue do else elseif end export for function if in local not or repeat return self then until while",
		"%a+"
	)
do
	KEYWORDS[word] = true
end
for word in
	string.gmatch(
		"assert bit32 buffer coroutine debug error game getfenv getmetatable ipairs loadstring math next os pairs pcall"
			.. " print rawequal rawget rawset require script select setfenv setmetatable shared string table task tick time"
			.. " tonumber tostring type typeof unpack utf8 vector wait warn workspace xpcall Enum Instance CFrame Vector2"
			.. " Vector3 UDim UDim2 Color3 BrickColor Ray Rect Region3 TweenInfo NumberRange NumberSequence ColorSequence"
			.. " RaycastParams OverlapParams Random Font DateTime PhysicalProperties _G",
		"[%w_]+"
	)
do
	GLOBALS[word] = true
end

local function escape(text: string): string
	return (string.gsub(text, "[&<>\"']", {
		["&"] = "&amp;",
		["<"] = "&lt;",
		[">"] = "&gt;",
		['"'] = "&quot;",
		["'"] = "&apos;",
	}))
end

-- The end of the string or comment that starts at a position
local function findLongEnd(source: string, start: number, equals: string): number
	local _, finish = string.find(source, `]{equals}]`, start, true)
	return finish or #source
end

-- The end of the quoted string that starts at a position. Like in Luau, a line break ends it.
local function findStringEnd(source: string, start: number): number
	local quote = string.sub(source, start, start)
	local position = start + 1
	while position <= #source do
		local character = string.sub(source, position, position)
		if character == "\\" then
			position += 1
			if string.sub(source, position, position) == "z" then
				position = (string.find(source, "%S", position + 1) or #source + 1) - 1
			end
		elseif character == quote or character == "\n" then
			return position
		end
		position += 1
	end
	return #source
end

--[[
	Splits code into { Text, Kind }, where Kind is nil for text that isn't colored. Nothing of the code is lost.
	Interpolated strings are split at their braces, so the code inside them is colored as code.
]]
function Highlighter.tokenize(source: string)
	local tokens = {}
	local position = 1
	local length = #source
	-- The last two tokens that aren't whitespace, to tell a property such as part.CFrame from a global
	local last, beforeLast = nil, nil
	-- Brace depth of each open interpolated string
	local templates = {}

	local function add(finish, kind)
		local text = string.sub(source, position, finish)
		table.insert(tokens, { Text = text, Kind = kind })
		position = finish + 1
		if kind or not string.find(text, "^%s") then
			last, beforeLast = text, last
		end
	end

	-- Adds part of an interpolated string, up to its end, a line break or a brace. Returns true if code follows.
	local function addTemplate(): boolean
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
			elseif character == "`" or character == "\n" then
				add(index, "String")
				return false
			elseif character == "{" then
				add(index, "String")
				return true
			else
				index += 1
			end
		end
		add(length, "String")
		return false
	end

	while position <= length do
		local character = string.sub(source, position, position)
		if character == "-" and string.sub(source, position + 1, position + 1) == "-" then
			local equals = string.match(source, "^%-%-%[(=*)%[", position)
			if equals then
				add(findLongEnd(source, position, equals), "Comment")
			else
				local newline = string.find(source, "\n", position, true)
				add(if newline then newline - 1 else length, "Comment")
			end
		elseif character == "[" and string.find(source, "^%[=*%[", position) then
			add(findLongEnd(source, position, string.match(source, "^%[(=*)%[", position)), "String")
		elseif character == '"' or character == "'" then
			add(findStringEnd(source, position), "String")
		elseif character == "`" then
			if addTemplate() then
				table.insert(templates, 0)
			end
		elseif character == "}" and templates[#templates] == 0 then
			-- The end of the code in an interpolated string
			table.remove(templates)
			if addTemplate() then
				table.insert(templates, 0)
			end
		elseif string.find(character, "%d") then
			local _, finish = string.find(source, "^[%w_%.]+", position)
			add(finish, "Number")
		elseif string.find(character, "[%a_]") then
			local _, finish = string.find(source, "^[%w_]+", position)
			local word = string.sub(source, position, finish)
			-- A property follows '.', but not '..' or '...'. After ':' comes a method, which is colored as a call,
			-- or a type, which is colored like the global of the same name everywhere.
			local isMember = last == "." and beforeLast ~= "."
			local kind
			if KEYWORDS[word] then
				kind = "Keyword"
			elseif word == "true" or word == "false" or word == "nil" then
				kind = "Number"
			elseif string.find(source, "^%s*[%(\"'{]", finish + 1) then
				kind = "Call"
			elseif GLOBALS[word] and not isMember then
				kind = "Global"
			end
			add(finish, kind)
		else
			if #templates > 0 then
				if character == "{" then
					templates[#templates] += 1
				elseif character == "}" then
					templates[#templates] -= 1
				end
			end
			local _, finish = string.find(source, "^%s+", position)
			add(finish or position, nil)
		end
	end
	return tokens
end

--[[
	Returns code as rich text. Colors are hex codes by kind.
	ghost is text shown faded before byte At, such as a suggestion after the caret: { At, Text, Color }.
	It isn't part of the code, so it doesn't change how the code is colored.
	from leaves out the code before that byte, which is still read so what follows is colored right.
]]
function Highlighter.format(
	source: string,
	colors: { [string]: string },
	ghost: { At: number, Text: string, Color: string }?,
	from: number?
): string
	local parts = {}
	local function add(text: string, color: string?)
		if text ~= "" then
			text = escape(text)
			table.insert(parts, if color then `<font color="#{color}">{text}</font>` else text)
		end
	end
	local function addGhost()
		table.insert(parts, `<font color="#{ghost.Color}" transparency="0.45">{escape(ghost.Text)}</font>`)
	end
	local position = 1
	local placed = ghost == nil or ghost.Text == "" or ghost.At < (from or 1)
	local skip = from or 1
	for _, token in Highlighter.tokenize(source) do
		local color = token.Kind and colors[token.Kind]
		local finish = position + #token.Text - 1
		if finish < skip then
			position = finish + 1
			continue
		elseif position < skip then
			-- Starts before from: only the rest of it shows
			token = { Text = string.sub(token.Text, skip - position + 1), Kind = token.Kind }
			position = skip
		end
		if not placed and ghost.At <= finish then
			local cut = ghost.At - position
			add(string.sub(token.Text, 1, cut), color)
			addGhost()
			add(string.sub(token.Text, cut + 1), color)
			placed = true
		else
			add(token.Text, color)
		end
		position = finish + 1
	end
	if not placed then
		addGhost()
	end
	return table.concat(parts)
end

return Highlighter
