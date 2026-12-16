-- Works on tokens instead of a syntax tree so it can keep going after a mistake

local Globals = require(script.Parent.Globals)
local Lexer = require(script.Parent.Lexer)

local Linter = {}

local BEFORE_STATEMENT = {
	["do"] = true,
	["then"] = true,
	["else"] = true,
	["repeat"] = true,
	["end"] = true,
	["break"] = true,
	["continue"] = true,
}
local STATEMENT_KEYWORDS = {
	["local"] = true,
	["for"] = true,
	["while"] = true,
	["repeat"] = true,
	["return"] = true,
	["do"] = true,
	["end"] = true,
	["break"] = true,
	["continue"] = true,
	["until"] = true,
	["else"] = true,
	["elseif"] = true,
}
local CLOSERS = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local REPLACEMENTS = {
	["!="] = "Use '~=' for 'not equal'",
	["&&"] = "Use 'and' instead of '&&'",
	["||"] = "Use 'or' instead of '||'",
	["!"] = "Use 'not' instead of '!'",
}
local KNOWN_SYMBOLS = {}
for symbol in string.gmatch("+ - * / % ^ # = < > ( ) { } [ ] ; : , . ? | & @", "%S+") do
	KNOWN_SYMBOLS[symbol] = true
end

local function endsExpression(token): boolean
	if not token then
		return false
	elseif token.EndsType then
		return true -- Like the ? in string?
	end
	local kind, text = token.Kind, token.Text
	return kind == "Name"
		or kind == "Number"
		or (kind == "String" and not token.OpensExpression)
		or (kind == "Symbol" and (text == ")" or text == "]" or text == "}" or text == "..."))
		or (kind == "Keyword" and (text == "end" or text == "true" or text == "false" or text == "nil"))
end

-- Expression or statement after this token? The 'then' and 'else' of an if-expression are followed by expressions.
local function expectsExpression(token): boolean
	if token and token.InExpression then
		return true
	end
	return token ~= nil
		and not endsExpression(token)
		and token.Text ~= ";"
		and not (token.Kind == "Keyword" and BEFORE_STATEMENT[token.Text])
end

--[[
	Returns diagnostics and { Declarations, Globals }
	Diagnostics are { Severity, Message, Start, Finish, Line, Column }
	Declarations are { Name, Kind, Start, Line, ScopeFinish, Visible? }
		Start is the end of the name. A local declared by 'local' can be used from Visible on, which is where
		the next statement starts, or math.huge if its statement is still being written at the end of the code.
	options.Tokens are the source's tokens from Lexer.tokenize, if they're already known. Marks are added to them.
]]
function Linter.lint(source: string, options: { IsGlobal: ((string) -> boolean)?, Tokens: { any }? }?)
	local isGlobal = options and options.IsGlobal
	local diagnostics, declarations, assigned = {}, {}, {}
	local tokens = {}

	local function report(severity, token, message, last)
		table.insert(diagnostics, {
			Severity = severity,
			Message = message,
			Start = token.Start,
			Finish = (last or token).Finish,
			Line = token.Line,
			Column = token.Column,
		})
	end

	for _, token in options and options.Tokens or Lexer.tokenize(source) do
		if token.Kind == "Comment" then
			if token.Unfinished then
				report("Error", token, "This comment isn't closed")
			end
		else
			if token.Unfinished then
				report("Error", token, "This string isn't closed")
			end
			table.insert(tokens, token)
		end
	end

	local root = { Kind = "root", Brackets = 0, Scope = {} }
	local blocks = { root }
	local brackets = {}
	-- Locals aren't visible until their statement ends. Innermost last.
	local pending = {}

	local function top()
		return blocks[#blocks]
	end

	local function declare(block, token, kind)
		local declaration = {
			Name = token.Text,
			Kind = kind,
			Start = token.Finish,
			Line = token.Line,
			Token = token,
			Used = false,
		}
		table.insert(block.Scope, declaration)
		table.insert(declarations, declaration)
		return declaration
	end

	-- Declares the names of the innermost pending 'local', which can be used from visible on
	local function flush(visible)
		local statement = table.remove(pending)
		for _, token in statement.Names do
			declare(statement.Block, token, "Local").Visible = visible
		end
	end

	-- Ends the scope of a block's locals
	local function closeScope(block, finish)
		for _, declaration in block.Scope do
			declaration.ScopeFinish = finish
			local kind = declaration.Kind
			if
				not declaration.Used
				and (kind == "Local" or kind == "Function")
				and string.sub(declaration.Name, 1, 1) ~= "_"
			then
				report("Warning", declaration.Token, `'{declaration.Name}' is never used`)
			end
		end
		block.Scope = {}
	end

	local function closeBlock(block, finish)
		while #brackets > block.Brackets do
			local open = table.remove(brackets)
			report("Error", open, `'{open.Text}' isn't closed`)
		end
		closeScope(block, finish)
		local index = table.find(blocks, block)
		if index then
			table.remove(blocks, index)
		end
	end

	local function push(kind, token, fields)
		local block = { Kind = kind, Token = token, Brackets = #brackets, Scope = {} }
		for key, value in fields or {} do
			block[key] = value
		end
		table.insert(blocks, block)
		return block
	end

	local function resolve(token)
		local name = token.Text
		for index = #blocks, 1, -1 do
			local scope = blocks[index].Scope
			for position = #scope, 1, -1 do
				if scope[position].Name == name then
					scope[position].Used = true
					return
				end
			end
		end
		if assigned[name] then
			return
		elseif Globals.isKnown(name) or (isGlobal and isGlobal(name)) then
			local replacement = Globals.Deprecated[name]
			if replacement then
				report("Info", token, `'{name}' is deprecated, use {replacement} instead`)
			end
		else
			report("Warning", token, `Unknown global '{name}'`)
		end
	end

	-- Returns the index after the closing bracket
	local function skipBalanced(index, open, close)
		local depth = 0
		while tokens[index] do
			local text = tokens[index].Text
			if text == open then
				depth += 1
			elseif text == close then
				depth -= 1
				if depth == 0 then
					return index + 1
				end
			end
			index += 1
		end
		return index
	end

	-- Returns the index after the type
	local skipTypeTokens
	local function skipType(index)
		local after = skipTypeTokens(index)
		if after > index and tokens[after - 1] then
			tokens[after - 1].EndsType = true
		end
		return after
	end
	skipTypeTokens = function(index)
		if tokens[index] and (tokens[index].Text == "|" or tokens[index].Text == "&") then
			index += 1 -- type T = | "a" | "b"
		end
		while tokens[index] do
			local token, following = tokens[index], tokens[index + 1]
			if token.Text == "<" then
				-- A generic function, like <T>(T) -> T. Its parameters follow.
				index = skipBalanced(index, "<", ">")
				continue
			elseif
				token.Text == "..."
				and following
				and (following.Kind == "Name" or following.Kind == "String" or following.Text == "(" or following.Text == "{")
			then
				index += 1 -- A pack of values of a type, like ...number
				continue
			elseif token.Text == "(" then
				index = skipBalanced(index, "(", ")")
			elseif token.Text == "{" then
				index = skipBalanced(index, "{", "}")
			elseif
				token.Kind == "Name"
				or token.Kind == "String"
				or token.Text == "nil"
				or token.Text == "true"
				or token.Text == "false"
				or token.Text == "..."
			then
				index += 1
				if token.Text == "typeof" and tokens[index] and tokens[index].Text == "(" then
					index = skipBalanced(index, "(", ")")
				end
				while
					tokens[index]
					and tokens[index].Text == "."
					and tokens[index + 1]
					and tokens[index + 1].Kind == "Name"
				do
					index += 2
				end
				if tokens[index] and tokens[index].Text == "<" then
					index = skipBalanced(index, "<", ">")
				end
				if tokens[index] and tokens[index].Text == "..." then
					index += 1
				end
			else
				return index
			end
			while tokens[index] and tokens[index].Text == "?" do
				index += 1
			end
			local joiner = tokens[index] and tokens[index].Text
			if joiner == "|" or joiner == "&" or joiner == "->" then
				index += 1
			else
				return index
			end
		end
		return index
	end

	-- Returns the index where the body starts
	local function readFunction(index, isLocal, isExpression)
		local keyword = tokens[index]
		local position = index + 1
		local isMethod = false
		if isLocal then
			local name = tokens[position]
			if name and name.Kind == "Name" then
				declare(top(), name, "Function")
				position += 1
			else
				report("Error", name or keyword, "A name is expected after 'local function'")
			end
		elseif not isExpression then
			local name = tokens[position]
			if name and name.Kind == "Name" then
				resolve(name)
				position += 1
				while tokens[position] and (tokens[position].Text == "." or tokens[position].Text == ":") do
					isMethod = isMethod or tokens[position].Text == ":"
					position += 2
				end
			end
		end
		if tokens[position] and tokens[position].Text == "<" then
			position = skipBalanced(position, "<", ">")
		end

		local block = push("function", keyword)
		if isMethod then
			declare(block, { Text = "self", Start = keyword.Start, Finish = keyword.Finish, Line = keyword.Line }, "Parameter")
		end
		local open = tokens[position]
		if not open or open.Text ~= "(" then
			report("Error", open or keyword, "'(' is expected for the function's parameters")
			return position
		end
		position += 1
		while tokens[position] and tokens[position].Text ~= ")" do
			local token = tokens[position]
			if token.Kind == "Name" or token.Text == "..." then
				if token.Kind == "Name" then
					declare(block, token, "Parameter")
				end
				position += 1
				if tokens[position] and tokens[position].Text == ":" then
					position = skipType(position + 1)
				end
			elseif token.Text == "," then
				position += 1
			else
				report("Error", token, `Unexpected '{token.Text}' in the parameters`)
				break
			end
		end
		if tokens[position] and tokens[position].Text == ")" then
			position += 1
		else
			report("Error", open, "The parameters aren't closed with ')'")
		end
		if tokens[position] and tokens[position].Text == ":" then
			position = skipType(position + 1)
		end
		return position
	end

	-- Reads names that each may have a type, as in 'local a: number, b' or 'for k, v'.
	-- skip skips the types. Returns the name tokens and the index after them.
	local function readNames(index, skip)
		local names = {}
		while tokens[index] and tokens[index].Kind == "Name" do
			table.insert(names, tokens[index])
			index += 1
			if tokens[index] and tokens[index].Text == ":" then
				index = skip(index + 1)
			end
			if tokens[index] and tokens[index].Text == "," then
				index += 1
			else
				break
			end
		end
		return names, index
	end

	-- If a type alias such as 'type T<A = string> = { A }' starts at index, returns the index after it.
	-- skip skips the aliased type.
	local function skipAlias(index, skip)
		local name, after = tokens[index + 1], tokens[index + 2]
		if
			tokens[index].Text ~= "type"
			or not (name and name.Kind == "Name")
			or not (after and (after.Text == "=" or after.Text == "<"))
		then
			return nil
		end
		local position = index + 2
		if after.Text == "<" then
			position = skipBalanced(position, "<", ">")
		end
		if tokens[position] and tokens[position].Text == "=" then
			position = skip(position + 1)
		end
		return position
	end

	-- Could a statement start after this token? Used before the main pass, which knows better.
	local function endsStatement(token): boolean
		return token == nil
			or token.Text == ";"
			or (token.Kind == "Keyword" and BEFORE_STATEMENT[token.Text])
			or endsExpression(token)
	end

	-- Global assignments are found first, they can be used earlier in a function.
	-- Only names that are assigned to count, not the names that 'local', 'for' and 'type' declare.
	do
		local braces = {}
		local index = 1
		while index <= #tokens do
			local token = tokens[index]
			local text, kind = token.Text, token.Kind
			local previous, following = tokens[index - 1], tokens[index + 1]
			if kind == "Symbol" and (text == "(" or text == "[" or text == "{") then
				table.insert(braces, text)
			elseif kind == "Symbol" and CLOSERS[text] then
				table.remove(braces)
			elseif
				kind == "Keyword"
				and (text == "for" or (text == "local" and not (following and following.Text == "function")))
			then
				local _, after = readNames(index + 1, skipTypeTokens)
				index = after
				continue
			elseif kind == "Name" then
				local alias = if text == "type" then skipAlias(index, skipTypeTokens) else nil
				if alias then
					index = alias
					continue
				end
				local isMember = previous and (previous.Text == "." or previous.Text == ":")
				local isField = braces[#braces] == "{"
					and previous
					and (previous.Text == "{" or previous.Text == "," or previous.Text == ";")
				if not isMember and not isField and following and following.Text == "=" then
					assigned[text] = true
				elseif not isMember and not isField and following and following.Text == "," and endsStatement(previous) then
					-- a, b = 1, 2
					local names, position = {}, index
					while tokens[position] and tokens[position].Kind == "Name" and tokens[position + 1] do
						table.insert(names, tokens[position].Text)
						local separator = tokens[position + 1].Text
						if separator == "=" then
							for _, name in names do
								assigned[name] = true
							end
							break
						elseif separator ~= "," then
							break
						end
						position += 2
					end
				elseif previous and previous.Text == "function" then
					local before = tokens[index - 2]
					local isPath = following and (following.Text == "." or following.Text == ":")
					if not (before and before.Text == "local") and not isPath then
						assigned[text] = true
					end
				end
			end
			index += 1
		end
	end

	local function startsStatement(index)
		local token, previous = tokens[index], tokens[index - 1]
		if token.Kind == "Keyword" then
			if (token.Text == "else" or token.Text == "elseif") and top().Kind == "ifexpr" then
				return false -- Part of an if-expression
			elseif STATEMENT_KEYWORDS[token.Text] then
				return true
			elseif token.Text == "if" or token.Text == "function" then
				return not expectsExpression(previous)
			end
			return false
		end
		return token.Text == ";" or (token.Kind == "Name" and endsExpression(previous))
	end

	local index = 1
	while index <= #tokens do
		local token = tokens[index]
		local text, kind = token.Text, token.Kind
		local previous, following = tokens[index - 1], tokens[index + 1]

		local current = top()
		if current.Kind == "until" and #brackets == current.Brackets and startsStatement(index) then
			closeBlock(current, token.Start)
		end
		while #pending > 0 and #brackets == pending[#pending].Depth and startsStatement(index) do
			flush(token.Start)
		end
		current = top()

		if kind == "Keyword" then
			if text == "local" then
				if following and following.Text == "function" then
					index = readFunction(index + 1, true, false)
					continue
				end
				local names, position = readNames(index + 1, skipType)
				if #names == 0 then
					report("Error", following or token, "A name is expected after 'local'")
				end
				table.insert(pending, { Names = names, Block = current, Depth = #brackets })
				index = position
				continue
			elseif text == "function" then
				index = readFunction(index, false, expectsExpression(previous))
				continue
			elseif text == "if" then
				if expectsExpression(previous) then
					push("ifexpr", token, { AwaitThen = true })
				else
					push("if", token, { AwaitThen = true })
				end
			elseif text == "then" then
				if (current.Kind == "if" or current.Kind == "ifexpr") and current.AwaitThen then
					current.AwaitThen = false
					if current.Kind == "ifexpr" then
						token.InExpression = true
					end
				else
					report("Error", token, "'then' without 'if' or 'elseif'")
				end
			elseif text == "elseif" then
				if current.Kind == "if" or current.Kind == "ifexpr" then
					closeScope(current, token.Start)
					current.AwaitThen = true
				else
					report("Error", token, "'elseif' without 'if'")
				end
			elseif text == "else" then
				if current.Kind == "ifexpr" then
					token.InExpression = true
					table.remove(blocks)
				elseif current.Kind == "if" then
					closeScope(current, token.Start)
				else
					report("Error", token, "'else' without 'if'")
				end
			elseif text == "while" then
				push("while", token, { AwaitDo = true })
			elseif text == "for" then
				local block = push("for", token, { AwaitDo = true })
				local names, position = readNames(index + 1, skipType)
				for _, name in names do
					declare(block, name, "Loop")
				end
				-- for i = 1, 10
				if tokens[position] and tokens[position].Text == "=" then
					position += 1
				end
				index = position
				continue
			elseif text == "do" then
				if current.AwaitDo then
					current.AwaitDo = false
				else
					push("do", token)
				end
			elseif text == "repeat" then
				push("repeat", token)
			elseif text == "until" then
				if current.Kind == "repeat" then
					-- The condition can still use the loop's locals
					current.Kind = "until"
					current.Brackets = #brackets
				else
					report("Error", token, "'until' without 'repeat'")
				end
			elseif text == "end" then
				if current.Kind == "root" then
					report("Error", token, "'end' has nothing to close")
				elseif current.Kind == "repeat" then
					report("Error", token, "'repeat' is closed with 'until', not 'end'")
					closeBlock(current, token.Start)
				elseif current.Kind == "ifexpr" then
					report("Error", token, "An 'if' expression needs an 'else' and doesn't end with 'end'")
					table.remove(blocks)
				else
					if current.AwaitThen then
						report("Error", current.Token, "'then' is missing")
					elseif current.AwaitDo then
						report("Error", current.Token, "'do' is missing")
					end
					closeBlock(current, token.Start)
				end
			end
		elseif kind == "Name" then
			local isMember = previous and (previous.Text == "." or previous.Text == ":")
			local isField = following
				and following.Text == "="
				and previous
				and (previous.Text == "{" or previous.Text == "," or previous.Text == ";")
				and brackets[#brackets]
				and brackets[#brackets].Text == "{"
			local alias = if text == "type" then skipAlias(index, skipType) else nil
			if text == "export" and following and following.Text == "type" then
				index += 1
				continue
			elseif alias then
				index = alias
				continue
			elseif not isMember and not isField then
				resolve(token)
			end
		elseif kind == "Symbol" then
			if text == "(" or text == "[" or text == "{" then
				table.insert(brackets, token)
			elseif CLOSERS[text] then
				local open = brackets[#brackets]
				if not open or open.Text ~= CLOSERS[text] or #brackets <= current.Brackets then
					if not open or #brackets <= current.Brackets then
						report("Error", token, `Unexpected '{text}'`)
					else
						report("Error", token, `'{text}' doesn't close '{open.Text}' on line {open.Line}`)
						table.remove(brackets)
					end
				else
					table.remove(brackets)
				end
			elseif text == "::" then
				index = skipType(index + 1)
				continue
			elseif text == "@" then
				-- An attribute, such as @native or @[native]
				if following and following.Text == "[" then
					index = skipBalanced(index + 1, "[", "]")
				else
					index += 2
				end
				continue
			elseif text == "=" then
				local awaiting = (current.AwaitThen or (current.AwaitDo and current.Kind == "while"))
					and #brackets == current.Brackets
				if awaiting then
					report("Error", token, "Use '==' to compare")
				end
			elseif REPLACEMENTS[text] then
				report("Error", token, REPLACEMENTS[text])
			elseif not KNOWN_SYMBOLS[text] and (#text == 1 or string.byte(text) >= 128) then
				report("Error", token, `Unexpected character '{text}'`)
			end
		end
		index += 1
	end

	-- A 'local' that's still being written at the end doesn't declare its names yet
	local visible = if endsExpression(tokens[#tokens]) then #source + 1 else math.huge
	while #pending > 0 do
		flush(visible)
	end
	local finish = #source + 1
	while #blocks > 1 do
		local block = top()
		if block.Kind == "until" then
			closeBlock(block, finish)
			continue
		end
		local closer = if block.Kind == "repeat" then "until" elseif block.Kind == "ifexpr" then "else" else "end"
		report("Error", block.Token, `'{block.Token.Text}' on line {block.Token.Line} is missing '{closer}'`)
		if block.Kind == "ifexpr" then
			table.remove(blocks)
		else
			closeBlock(block, finish)
		end
	end
	closeBlock(root, finish)

	table.sort(diagnostics, function(a, b)
		if a.Start ~= b.Start then
			return a.Start < b.Start
		end
		return a.Message < b.Message
	end)
	for _, declaration in declarations do
		declaration.Token = nil
		declaration.Used = nil
	end
	return diagnostics, { Declarations = declarations, Globals = assigned }
end

return Linter
