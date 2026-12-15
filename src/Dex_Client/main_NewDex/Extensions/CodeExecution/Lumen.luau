--!optimize 2
--[[
	Lumen
	=====
	A Luau compiler and runner written in Luau: a readable, faster replacement
	for Yueliang + FiOne.

	It understands Lua 5.1 plus modern Luau syntax:
	  * compound assignment      x += 1, s ..= "!", n //= 2
	  * continue                 for i = 1, 10 do if i % 2 == 0 then continue end end
	  * if-expressions           local x = if a then b else c
	  * floor division           7 // 2
	  * string interpolation     `Hello {name}, you have {#items} items`
	  * type annotations         local x: number = 1, function f<T>(a: T): T, x :: any
	  * type declarations        type Point = { x: number }, export type ...
	  * function attributes      @native function f() end
	  * generalized iteration    for k, v in someTable do
	  * number literals          0xFF, 0b1010, 1_000_000
	  * string escapes           \x41  \u{1F600}  \z

	How it works
	------------
	  1. Lexer     source text  -> tokens
	  2. Parser    tokens       -> syntax tree. It also decides, for each name,
	                               whether it is a local, an upvalue or a global.
	  3. Bytecode  syntax tree <-> a compact binary string (optional). Save it,
	                               or send it to a client, and load it later
	                               without parsing the source again.
	  4. Compiler  syntax tree  -> a tree of plain Luau closures.

	Running the script just calls those closures. Unlike FiOne, there is no
	loop that decodes every instruction at run time. That is where most of
	the speed comes from.

	Usage
	-----
	  local Lumen = require(path.to.Lumen)

	  -- Same shape as the built-in loadstring:
	  local fn, err = Lumen("print('hi')")
	  if fn then fn() else warn(err) end

	  -- With your own environment and a name used in error messages:
	  local fn, err = Lumen(source, { print = print, game = game }, "MyScript")

	  -- Parse once, run many times with different environments:
	  local proto, err = Lumen.compile(source, "MyScript")
	  local a = Lumen.load(proto, envA)
	  local b = Lumen.load(proto, envB)

	  -- Bytecode: compile on the server, run on a client.
	  local bytecode = Lumen.toBytecode(source, "ClientCode")  -- server
	  remote:FireClient(player, bytecode)
	  local fn, err = Lumen(bytecode, env)                     -- client

	  -- Or explicitly:
	  local proto, err = Lumen.fromBytecode(bytecode)

	Environments
	------------
	If you pass no environment, the script gets a fresh table whose missing
	keys fall back to the standard library and the Roblox globals (game,
	workspace, Instance, task, ...). Globals the script sets stay in its own
	table and never leak into yours or another script's: the shared fallback
	table is frozen and the metatable is locked. `_G` and `shared` are the
	host's, shared on purpose as in Roblox.

	Limits
	------
	  * getfenv/setfenv work on the script's own functions and levels. With
	    no environment passed, they cannot reach the host's environments.
	  * Runtime errors name the script's line (`[string "MyScript"]:12: attempt to ...`):
	    the line of the operator, call, index or statement that failed.
	  * Recursion goes about 10,000 calls deep (native Luau: about 20,000).
	  * Types are read and thrown away, exactly as Roblox does when it runs
	    a script: type checking only happens in the editor.
]]

local Lumen = {}

local byte, sub, find, gsub, char, format = string.byte, string.sub, string.find, string.gsub, string.char, string.format
local concat = table.concat
local match = string.match
local unpack = table.unpack or unpack
local pack = table.pack or function(...)
	return { n = select("#", ...), ... }
end
local clone = table.clone
local clear = table.clear
local create = table.create or function()
	return {}
end
local floor = math.floor

--------------------------------------------------------------------------------
-- 1. Lexer
--------------------------------------------------------------------------------

local KEYWORDS = {}
for word in string.gmatch(
	"and break do else elseif end false for function if in local nil not or repeat return then true until while",
	"%S+"
) do
	KEYWORDS[word] = true
end

local SYMBOLS3 = { ["..."] = true, ["..="] = true, ["//="] = true }
local SYMBOLS2 = {}
for symbol in string.gmatch("== ~= <= >= .. // += -= *= /= %= ^= -> ::", "%S+") do
	SYMBOLS2[symbol] = true
end
local SYMBOLS1 = {}
for symbol in string.gmatch("+-*/%^#<>=(){}[];:,.?|&@", ".") do
	SYMBOLS1[symbol] = true
end

local ESCAPES = {
	n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v",
	["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["`"] = "`", ["{"] = "{", ["\n"] = "\n",
}

local function utf8Char(code)
	if utf8 then
		return utf8.char(code)
	end
	if code < 0x80 then
		return char(code)
	elseif code < 0x800 then
		return char(0xC0 + floor(code / 64), 0x80 + code % 64)
	elseif code < 0x10000 then
		return char(0xE0 + floor(code / 4096), 0x80 + floor(code / 64) % 64, 0x80 + code % 64)
	end
	return char(0xF0 + floor(code / 262144), 0x80 + floor(code / 4096) % 64, 0x80 + floor(code / 64) % 64, 0x80 + code % 64)
end

-- Returns three parallel arrays: token kinds, token values and line numbers.
-- A kind is "name", "number", "string", "eof", one of the interpolated string
-- parts ("interpBegin", "interpMid", "interpEnd"), or the keyword or symbol
-- itself (for example "local" or "+=").
local function lex(src: string, chunkName: string)
	local kinds, values, lines = {}, {}, {}
	local count = 0
	local pos, line = 1, 1

	-- Tracks what each open '{' belongs to, so that a '}' can tell whether it
	-- closes a table or an `{expression}` inside an interpolated string.
	local braces = {}

	local function fail(message, near)
		error(format("%s:%d: %s near '%s'", chunkName, line, message, near), 0)
	end

	local function push(kind, value, atLine)
		count += 1
		kinds[count] = kind
		values[count] = value
		lines[count] = atLine or line
	end

	-- Reads [[...]] or [==[...]==] starting at `start` (the first '[').
	-- Returns the contents, or nil if there is no long bracket there.
	local function readLong(start)
		local _, openEnd, equals = find(src, "^%[(=*)%[", start)
		if not openEnd then
			return nil
		end
		local closeStart, closeEnd = find(src, "]" .. equals .. "]", openEnd + 1, true)
		if not closeStart then
			fail("unfinished long string or comment", "<eof>")
		end
		local text = sub(src, openEnd + 1, closeStart - 1)
		local _, newlines = gsub(text, "\n", "")
		line += newlines
		pos = closeEnd + 1
		-- A newline straight after the opening bracket is not part of the string.
		if byte(text, 1) == 13 then
			text = sub(text, byte(text, 2) == 10 and 3 or 2)
		elseif byte(text, 1) == 10 then
			text = sub(text, 2)
		end
		return text
	end

	-- Reads a quoted string body from `start` up to one of the stop characters
	-- in `stopClass` (a pattern class). Returns the text and the stop byte,
	-- and leaves `pos` just after the stop character.
	local function readQuoted(start, stopClass)
		local parts, n = {}, 0
		local p = start
		while true do
			local s = find(src, stopClass, p)
			if not s then
				fail("unfinished string", "<eof>")
			end
			local c = byte(src, s)
			n += 1
			parts[n] = sub(src, p, s - 1)
			if c == 10 then
				fail("unfinished string", sub(src, start - 1, s - 1))
			elseif c ~= 92 then -- not a backslash: we reached the stop character
				pos = s + 1
				return concat(parts, "", 1, n), c
			end

			local e = sub(src, s + 1, s + 1)
			n += 1
			if ESCAPES[e] then
				parts[n] = ESCAPES[e]
				if e == "\n" then
					line += 1
				end
				p = s + 2
			elseif e == "\r" then
				parts[n] = "\n"
				line += 1
				p = s + 2
				if byte(src, p) == 10 then
					p += 1
				end
			elseif find(e, "^%d") then
				local _, digitsEnd, digits = find(src, "^(%d%d?%d?)", s + 1)
				local value = tonumber(digits)
				if value > 255 then
					fail("escape sequence too large", "\\" .. digits)
				end
				parts[n] = char(value)
				p = digitsEnd + 1
			elseif e == "x" then
				local _, hexEnd, hex = find(src, "^x(%x%x)", s + 1)
				if not hexEnd then
					fail("invalid escape sequence", "\\x")
				end
				parts[n] = char(tonumber(hex, 16))
				p = hexEnd + 1
			elseif e == "u" then
				local _, hexEnd, hex = find(src, "^u{(%x+)}", s + 1)
				if not hexEnd then
					fail("invalid escape sequence", "\\u")
				end
				parts[n] = utf8Char(tonumber(hex, 16))
				p = hexEnd + 1
			elseif e == "z" then
				local _, spaceEnd, space = find(src, "^z(%s*)", s + 1)
				local _, newlines = gsub(space, "\n", "")
				line += newlines
				parts[n] = ""
				p = spaceEnd + 1
			else
				if e == "" then
					fail("unfinished string", "<eof>")
				end
				-- Luau keeps the character of an escape it does not know: "\(" is "(".
				parts[n] = e
				p = s + 2
			end
		end
	end

	-- Reads one piece of an interpolated string, starting just after a '`'
	-- (isFirst) or just after the '}' that closed an expression.
	local function readInterpolated(start, isFirst, startLine)
		local text, stop = readQuoted(start, "[\\`{\n]")
		if stop == 96 then -- '`': the string ends here
			push(isFirst and "string" or "interpEnd", text, startLine)
		else -- '{': an expression follows
			push(isFirst and "interpBegin" or "interpMid", text, startLine)
			braces[#braces + 1] = "interpolation"
		end
	end

	local function readNumber()
		local s, e = find(src, "^0[xX][%x_]*", pos)
		local text, value
		if s then
			text = sub(src, s, e)
			value = tonumber((gsub(sub(text, 3), "_", "")), 16)
		else
			s, e = find(src, "^0[bB][01_]*", pos)
			if s then
				text = sub(src, s, e)
				value = tonumber((gsub(sub(text, 3), "_", "")), 2)
			else
				s, e = find(src, "^[%d_]*%.?[%d_]*", pos)
				local _, exponentEnd = find(src, "^[eE][%+%-]?%d+", e + 1)
				if exponentEnd then
					e = exponentEnd
				end
				text = sub(src, s, e)
				value = tonumber((gsub(text, "_", "")))
			end
		end
		if find(src, "^[%w_]", e + 1) then
			local _, wordEnd = find(src, "^[%w_%.]*", e + 1)
			fail("malformed number", sub(src, pos, wordEnd))
		end
		if value == nil then
			fail("malformed number", text)
		end
		push("number", value)
		pos = e + 1
	end

	-- Skip a "#!" first line.
	if byte(src, 1) == 35 then
		pos = (find(src, "\n", 1, true) or #src + 1)
	end

	while true do
		local c = byte(src, pos)
		if c == nil then
			break
		end

		if c == 10 then
			line += 1
			pos += 1
		elseif c == 32 or c == 9 or c == 13 or c == 11 or c == 12 then
			pos += 1
		elseif c == 45 and byte(src, pos + 1) == 45 then -- "--" comment
			pos += 2
			if not (byte(src, pos) == 91 and readLong(pos)) then
				pos = find(src, "\n", pos, true) or #src + 1
			end
		elseif (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or c == 95 then -- name or keyword
			local _, e = find(src, "^[%w_]+", pos)
			local word = sub(src, pos, e)
			if KEYWORDS[word] then
				push(word)
			else
				push("name", word)
			end
			pos = e + 1
		elseif (c >= 48 and c <= 57) or (c == 46 and find(src, "^%d", pos + 1)) then
			readNumber()
		elseif c == 34 or c == 39 then -- "..." or '...'
			local startLine = line
			local text = readQuoted(pos + 1, c == 34 and '[\\"\n]' or "[\\'\n]")
			push("string", text, startLine)
		elseif c == 96 then -- `interpolated`
			readInterpolated(pos + 1, true, line)
		elseif c == 91 and find(src, "^%[=*%[", pos) then -- [[long string]]
			local startLine = line
			push("string", readLong(pos), startLine)
		elseif c == 123 then -- '{'
			braces[#braces + 1] = "table"
			push("{")
			pos += 1
		elseif c == 125 then -- '}'
			local top = braces[#braces]
			braces[#braces] = nil
			if top == "interpolation" then
				readInterpolated(pos + 1, false, line)
			else
				push("}")
				pos += 1
			end
		else
			local three, two, one = sub(src, pos, pos + 2), sub(src, pos, pos + 1), sub(src, pos, pos)
			if SYMBOLS3[three] then
				push(three)
				pos += 3
			elseif SYMBOLS2[two] then
				push(two)
				pos += 2
			elseif SYMBOLS1[one] then
				push(one)
				pos += 1
			else
				fail("unexpected symbol", one)
			end
		end
	end

	push("eof")
	return kinds, values, lines
end

--------------------------------------------------------------------------------
-- 2. Parser
--------------------------------------------------------------------------------

-- {left, right} binding power, as in the Lua 5.1 reference parser.
local BINARY_PRIORITY = {
	["or"] = { 1, 1 },
	["and"] = { 2, 2 },
	["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 }, ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
	[".."] = { 5, 4 }, -- right associative
	["+"] = { 6, 6 }, ["-"] = { 6, 6 },
	["*"] = { 7, 7 }, ["/"] = { 7, 7 }, ["//"] = { 7, 7 }, ["%"] = { 7, 7 },
	["^"] = { 10, 9 }, -- right associative
}
local UNARY_PRIORITY = 8

local COMPOUND_OPS = {
	["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/",
	["//="] = "//", ["%="] = "%", ["^="] = "^", ["..="] = "..",
}

local BLOCK_END = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true, eof = true }

-- If one of these follows a statement-leading `continue`, then `continue` is
-- an ordinary variable name (as in `continue = 5` or `continue()`).
local CONTINUE_IS_NAME = { ["="] = true, ["("] = true, ["."] = true, ["["] = true, [":"] = true, [","] = true, ["{"] = true, string = true }
for op in pairs(COMPOUND_OPS) do
	CONTINUE_IS_NAME[op] = true
end

-- Frame layout. Every running function gets one table `r` ("registers"):
--   r[1] = its upvalue boxes, r[2] = its extra arguments (...),
--   r[3] = the value(s) being returned, and r[4] onwards = its locals.
local UPVALUES, VARARGS, RESULT = 1, 2, 3
local FIRST_SLOT_OFFSET = 3

local ARITHMETIC_OPS = { ["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["//"] = true, ["%"] = true, ["^"] = true }

-- An empty table with room for `arrayCount` array items and `hashCount`
-- keyed ones (rounded up as Luau does). table.clear keeps a table's capacity
-- and table.clone copies it, so clones of this fill up without regrowing.
local function sizedTable(arrayCount, hashCount)
	local t = create(arrayCount)
	for i = 1, arrayCount do
		t[i] = true
	end
	if hashCount > 0 then
		local size = 1
		while size < hashCount do
			size *= 2
		end
		for i = 1, size do
			t[i + 0.5] = true -- never an array index
		end
	end
	clear(t)
	return t
end

local function isMultiValue(node)
	local k = node.k
	return k == "Call" or k == "Method" or k == "Vararg"
end

-- True if evaluating every node can neither fail nor change anything.
local function allSimple(nodes)
	for _, node in nodes do
		local k = node.k
		if not (k == "Const" or k == "LocalVar" or k == "Upvalue" or k == "Vararg") then
			return false
		end
	end
	return true
end

-- The function a script is about to call, set by the call right before it
-- calls. A script function that finds itself here knows a script called it
-- (see `entry`), which is cheaper than asking debug.info for its caller.
-- Arguments are evaluated after it is set, and a call among them sets it to
-- its own function, so the outer call then just takes the slower check.
local CALLEE = nil

-- o:name(...) once the object and the arguments have been evaluated.
local function invoke(o, name, ...)
	local f = o[name]
	CALLEE = f
	return f(o, ...)
end

local function parse(src: string, chunkName: string)
	local K, V, L = lex(src, chunkName)
	local p = 1
	local fs -- the function currently being parsed

	local expr, block, statements, parseType

	----------------------------------------------------------------- helpers

	local function describe(i)
		local k = K[i]
		if k == "name" or k == "number" or k == "string" then
			return tostring(V[i])
		elseif k == "eof" then
			return "<eof>"
		elseif k == "interpBegin" or k == "interpMid" or k == "interpEnd" then
			return "`" .. V[i]
		end
		return k
	end

	local function fail(message)
		error(format("%s:%d: %s near '%s'", chunkName, L[p], message, describe(p)), 0)
	end

	-- Native Luau refuses code nested more than 1,000 levels deep, counting
	-- as its parser recurses: each statement being parsed, each expression,
	-- each binary operator and each suffix (.x, [k], (...)) in a chain.
	local depth = 0
	local function deeper(what)
		depth += 1
		if depth > 1000 then
			error(format("%s:%d: Exceeded allowed recursion depth; simplify your %s to make the code compile", chunkName, L[p], what), 0)
		end
	end

	local function accept(kind)
		if K[p] == kind then
			p += 1
			return true
		end
		return false
	end

	local function expect(kind)
		if K[p] ~= kind then
			fail(format("'%s' expected", kind))
		end
		p += 1
	end

	local function expectClosing(kind, opener, openLine)
		if K[p] ~= kind then
			if L[p] == openLine then
				fail(format("'%s' expected", kind))
			end
			fail(format("'%s' expected (to close '%s' at line %d)", kind, opener, openLine))
		end
		p += 1
	end

	local function expectName()
		if K[p] ~= "name" then
			fail("<name> expected")
		end
		local name = V[p]
		p += 1
		return name
	end

	-------------------------------------------------------- variable scopes

	local function openFunction()
		fs = {
			parent = fs,
			active = {}, -- locals currently in scope, innermost last
			nactive = 0,
			maxSlot = FIRST_SLOT_OFFSET,
			upvals = {}, -- { fromParentLocal = bool, index = number }
			upvalLookup = {},
			isVararg = false,
			loops = 0, -- how many loops we are inside (for break/continue)
		}
		return fs
	end

	local function newLocals(names)
		local vars = {}
		for i, name in names do
			vars[i] = { name = name, slot = FIRST_SLOT_OFFSET + fs.nactive + i, captured = false }
		end
		return vars
	end

	local function activate(vars)
		for _, var in vars do
			fs.nactive += 1
			fs.active[fs.nactive] = var
		end
		local top = FIRST_SLOT_OFFSET + fs.nactive
		if top > fs.maxSlot then
			fs.maxSlot = top
		end
	end

	local function findLocal(f, name)
		local active = f.active
		for i = f.nactive, 1, -1 do
			if active[i].name == name then
				return active[i]
			end
		end
		return nil
	end

	-- Finds `name` in an enclosing function and returns its upvalue index in
	-- `f`, adding upvalues to every function in between as needed.
	local function findUpvalue(f, name)
		local parent = f.parent
		if not parent then
			return nil
		end
		local key, desc
		local var = findLocal(parent, name)
		if var then
			var.captured = true -- this local must now live in a shared box
			key = var
			desc = { fromParentLocal = true, index = var.slot }
		else
			local parentIndex = findUpvalue(parent, name)
			if not parentIndex then
				return nil
			end
			key = "upvalue" .. parentIndex
			desc = { fromParentLocal = false, index = parentIndex }
		end
		local index = f.upvalLookup[key]
		if not index then
			index = #f.upvals + 1
			f.upvals[index] = desc
			f.upvalLookup[key] = index
		end
		return index
	end

	local function resolve(name)
		local var = findLocal(fs, name)
		if var then
			return { k = "LocalVar", var = var }
		end
		local index = findUpvalue(fs, name)
		if index then
			return { k = "Upvalue", index = index }
		end
		return { k = "Global", name = name }
	end

	------------------------------------------------- types (read and ignored)

	local function skipGenericParams()
		-- <T, U..., V = number>
		expect("<")
		repeat
			expectName()
			accept("...")
			if accept("=") then
				parseType()
			end
		until not accept(",")
		expect(">")
	end

	local function skipTypeArgs()
		expect("<")
		if K[p] ~= ">" then
			repeat
				parseType()
			until not accept(",")
		end
		expect(">")
	end

	local function skipTableType()
		expect("{")
		while K[p] ~= "}" do
			if K[p] == "name" and (V[p] == "read" or V[p] == "write") and (K[p + 1] == "name" or K[p + 1] == "[") then
				p += 1
			end
			if accept("[") then
				parseType()
				expect("]")
				expect(":")
				parseType()
			elseif K[p] == "name" and K[p + 1] == ":" then
				p += 2
				parseType()
			else
				parseType() -- array shorthand: {number}
			end
			if not (accept(",") or accept(";")) then
				break
			end
		end
		expect("}")
	end

	local function skipSimpleType()
		local k = K[p]
		if k == "nil" or k == "true" or k == "false" or k == "string" then
			p += 1
		elseif k == "name" then
			if V[p] == "typeof" and K[p + 1] == "(" then
				p += 2
				expr()
				expect(")")
			else
				p += 1
				if accept(".") then
					expectName()
				end
				if K[p] == "<" then
					skipTypeArgs()
				end
				accept("...") -- generic pack, e.g. T...
			end
		elseif k == "{" then
			skipTableType()
		elseif k == "(" or k == "<" then
			if k == "<" then
				skipGenericParams()
			end
			expect("(")
			if K[p] ~= ")" then
				repeat
					if K[p] == "name" and K[p + 1] == ":" then
						p += 2 -- named parameter in a function type
					end
					parseType()
				until not accept(",")
			end
			expect(")")
			if accept("->") then
				parseType()
			end
		elseif k == "..." then
			p += 1
			parseType()
		else
			fail("type expected")
		end
		while accept("?") do
		end
	end

	parseType = function()
		if not accept("|") then
			accept("&")
		end
		skipSimpleType()
		while K[p] == "|" or K[p] == "&" do
			p += 1
			skipSimpleType()
		end
	end

	local function skipOptionalAnnotation()
		if accept(":") then
			parseType()
		end
	end

	local function skipAttributes()
		while accept("@") do
			if K[p] == "[" then
				local depth = 0
				repeat
					if K[p] == "[" then
						depth += 1
					elseif K[p] == "]" then
						depth -= 1
					elseif K[p] == "eof" then
						fail("']' expected")
					end
					p += 1
				until depth == 0
			else
				expectName()
			end
		end
	end

	------------------------------------------------------------- expressions

	local function exprList()
		local list = { expr() }
		while accept(",") do
			list[#list + 1] = expr()
		end
		return list
	end

	local function funcBody(isMethod, name, line)
		local f = openFunction()
		if K[p] == "<" then
			skipGenericParams()
		end
		local names = {}
		if isMethod then
			names[1] = "self"
		end
		expect("(")
		if K[p] ~= ")" then
			repeat
				if accept("...") then
					f.isVararg = true
					skipOptionalAnnotation()
					break
				end
				names[#names + 1] = expectName()
				skipOptionalAnnotation()
			until not accept(",")
		end
		expect(")")
		skipOptionalAnnotation() -- return type
		local params = newLocals(names)
		activate(params)
		local body = block()
		expectClosing("end", "function", line)
		fs = f.parent
		return {
			k = "Function",
			params = params,
			isVararg = f.isVararg,
			body = body,
			upvals = f.upvals,
			maxSlot = f.maxSlot,
			name = name,
			line = line,
		}
	end

	local function tableConstructor()
		local line = L[p]
		expect("{")
		local items = {}
		while K[p] ~= "}" do
			if K[p] == "[" then
				p += 1
				local key = expr()
				expect("]")
				expect("=")
				items[#items + 1] = { key = key, value = expr() }
			elseif K[p] == "name" and K[p + 1] == "=" then
				local key = { k = "Const", value = V[p] }
				p += 2
				local value = expr()
				if value.k == "Function" and value.name == nil then
					value.name = key.value -- { update = function() end } is named "update"
				end
				items[#items + 1] = { key = key, value = value }
			else
				items[#items + 1] = { value = expr() }
			end
			if not (accept(",") or accept(";")) then
				break
			end
		end
		expectClosing("}", "{", line)
		return { k = "Table", items = items }
	end

	local function callArgs()
		local k = K[p]
		if k == "string" then
			local value = V[p]
			p += 1
			return { { k = "Const", value = value } }
		elseif k == "{" then
			return { tableConstructor() }
		end
		local line = L[p]
		expect("(")
		if accept(")") then
			return {}
		end
		local args = exprList()
		expectClosing(")", "(", line)
		return args
	end

	local function primaryExpr()
		if K[p] == "name" then
			return resolve(expectName())
		elseif K[p] == "(" then
			local line = L[p]
			p += 1
			local inner = expr()
			expectClosing(")", "(", line)
			return { k = "Paren", inner = inner }
		end
		fail("unexpected symbol")
	end

	local function suffixedExpr()
		local e = primaryExpr()
		local outerDepth = depth
		while true do
			local k = K[p]
			local line = L[p]
			if k == "." then
				p += 1
				e = { k = "Index", obj = e, key = { k = "Const", value = expectName() }, line = line }
			elseif k == "[" then
				p += 1
				-- Luau reports a failed t[key] on the key's line, or on the line
				-- of the call that produced the key.
				local keyLine = L[p]
				local key = expr()
				expect("]")
				if key.k == "Call" or key.k == "Method" then
					keyLine = key.line
				end
				e = { k = "Index", obj = e, key = key, line = keyLine }
			elseif k == ":" then
				p += 1
				line = L[p] -- the method name's line
				local name = expectName()
				e = { k = "Method", obj = e, name = name, args = callArgs(), line = line }
			elseif k == "(" or k == "string" or k == "{" then
				e = { k = "Call", fn = e, args = callArgs(), line = line }
			else
				depth = outerDepth
				return e
			end
			deeper("expression")
		end
	end

	local function ifExpr()
		p += 1 -- 'if'
		local outerDepth = depth
		local conds, values = { expr() }, {}
		expect("then")
		values[1] = expr()
		while accept("elseif") do
			deeper("expression")
			conds[#conds + 1] = expr()
			expect("then")
			values[#values + 1] = expr()
		end
		expect("else")
		local node = { k = "IfExpr", conds = conds, values = values, elseValue = expr() }
		depth = outerDepth
		return node
	end

	local function interpolatedString()
		local strings, exprs = { V[p] }, {}
		p += 1 -- interpBegin
		while true do
			exprs[#exprs + 1] = expr()
			local k = K[p]
			if k ~= "interpMid" and k ~= "interpEnd" then
				fail("malformed interpolated string")
			end
			strings[#strings + 1] = V[p]
			p += 1
			if k == "interpEnd" then
				break
			end
		end
		return { k = "Interpolated", strings = strings, exprs = exprs }
	end

	local function simpleExpr()
		local k = K[p]
		if k == "number" or k == "string" then
			local value = V[p]
			p += 1
			return { k = "Const", value = value }
		elseif k == "nil" then
			p += 1
			return { k = "Const", value = nil }
		elseif k == "true" then
			p += 1
			return { k = "Const", value = true }
		elseif k == "false" then
			p += 1
			return { k = "Const", value = false }
		elseif k == "..." then
			if not fs.isVararg then
				fail("cannot use '...' outside a vararg function")
			end
			p += 1
			return { k = "Vararg" }
		elseif k == "{" then
			return tableConstructor()
		elseif k == "function" or k == "@" then
			local line = L[p]
			skipAttributes()
			expect("function")
			return funcBody(false, nil, line)
		elseif k == "if" then
			return ifExpr()
		elseif k == "interpBegin" then
			return interpolatedString()
		end
		return suffixedExpr()
	end

	local function subExpr(limit)
		local outerDepth = depth
		deeper("expression")
		local e
		local k = K[p]
		local startLine = L[p]
		if k == "not" or k == "-" or k == "#" then
			p += 1
			local line = L[p] -- the operand's line, as native Luau reports it
			local operand = subExpr(UNARY_PRIORITY)
			if k == "-" and operand.k == "Const" and type(operand.value) == "number" then
				e = { k = "Const", value = -operand.value } -- fold -5 into a constant
			else
				e = { k = "Unary", op = k, operand = operand, line = line }
			end
		else
			e = simpleExpr()
			while accept("::") do -- type cast, e.g. x :: number
				parseType()
			end
		end

		while true do
			local op = K[p]
			local priority = BINARY_PRIORITY[op]
			if not priority or priority[1] <= limit then
				break
			end
			p += 1
			local line = L[p] -- where the right operand starts: closest to native Luau's error lines
			local right = subExpr(priority[2])
			if right.k == "Const" and type(right.value) == "number" and ARITHMETIC_OPS[op] then
				line = startLine -- `x + 1` is one instruction, reported where the expression starts
			end
			e = { k = "Binary", op = op, left = e, right = right, line = line }
			deeper("expression")
		end
		depth = outerDepth
		return e
	end

	expr = function()
		return subExpr(0)
	end

	-------------------------------------------------------------- statements

	local function checkAssignable(e)
		local k = e.k
		if k ~= "LocalVar" and k ~= "Upvalue" and k ~= "Global" and k ~= "Index" then
			fail("syntax error")
		end
	end

	local function loopBody()
		fs.loops += 1
		local body = block()
		fs.loops -= 1
		return body
	end

	local function nameList()
		local names = { expectName() }
		skipOptionalAnnotation()
		while accept(",") do
			names[#names + 1] = expectName()
			skipOptionalAnnotation()
		end
		return names
	end

	local function statement()
		if K[p] == "@" then
			skipAttributes() -- e.g. @native function f() / @native local function f()
		end
		local line = L[p]
		local k = K[p]

		if k == ";" then
			p += 1
			return nil
		elseif k == "if" then
			p += 1
			local conds, blocks = { expr() }, {}
			expect("then")
			blocks[1] = block()
			while accept("elseif") do
				conds[#conds + 1] = expr()
				expect("then")
				blocks[#blocks + 1] = block()
			end
			local elseBlock = nil
			if accept("else") then
				elseBlock = block()
			end
			expectClosing("end", "if", line)
			return { k = "If", conds = conds, blocks = blocks, elseBlock = elseBlock }
		elseif k == "while" then
			p += 1
			local cond = expr()
			expect("do")
			local body = loopBody()
			expectClosing("end", "while", line)
			return { k = "While", cond = cond, body = body }
		elseif k == "do" then
			p += 1
			local body = block()
			expectClosing("end", "do", line)
			return { k = "Do", body = body }
		elseif k == "for" then
			p += 1
			local names = nameList()
			if #names == 1 and accept("=") then
				local start = expr()
				expect(",")
				local errorLine = L[p] -- Luau reports a bad bound on the last bound's line
				local limit = expr()
				local step = nil
				if accept(",") then
					errorLine = L[p]
					step = expr()
				end
				expect("do")
				local saved = fs.nactive
				local vars = newLocals(names)
				activate(vars)
				local body = loopBody()
				fs.nactive = saved
				expectClosing("end", "for", line)
				return { k = "NumericFor", var = vars[1], start = start, limit = limit, step = step, body = body, errorLine = errorLine }
			end
			expect("in")
			local errorLine = L[p] -- "attempt to iterate over a nil value" names this line
			local exprs = exprList()
			expect("do")
			local saved = fs.nactive
			local vars = newLocals(names)
			activate(vars)
			local body = loopBody()
			fs.nactive = saved
			expectClosing("end", "for", line)
			return { k = "GenericFor", vars = vars, exprs = exprs, body = body, errorLine = errorLine }
		elseif k == "repeat" then
			p += 1
			local saved = fs.nactive
			fs.loops += 1
			local body = statements() -- `until` can see the body's locals
			fs.loops -= 1
			expectClosing("until", "repeat", line)
			local cond = expr()
			fs.nactive = saved
			return { k = "Repeat", body = body, cond = cond }
		elseif k == "function" then
			p += 1
			local name = expectName()
			local fullName = name
			local target = resolve(name)
			local isMethod = false
			while K[p] == "." or K[p] == ":" do
				isMethod = K[p] == ":"
				p += 1
				local key = expectName()
				fullName ..= (isMethod and ":" or ".") .. key
				target = { k = "Index", obj = target, key = { k = "Const", value = key } }
				if isMethod then
					break
				end
			end
			return { k = "Assign", targets = { target }, exprs = { funcBody(isMethod, fullName, line) } }
		elseif k == "local" then
			p += 1
			if accept("function") then
				local name = expectName()
				local vars = newLocals({ name })
				activate(vars) -- visible inside its own body, for recursion
				return { k = "LocalFunction", var = vars[1], func = funcBody(false, name, line) }
			end
			local names = nameList()
			local exprs = {}
			if accept("=") then
				exprs = exprList()
			end
			local vars = newLocals(names)
			activate(vars) -- activated after the values, so `local x = x` works
			return { k = "Local", vars = vars, exprs = exprs }
		elseif k == "break" then
			if fs.loops == 0 then
				fail("no loop to break")
			end
			p += 1
			return { k = "Break" }
		elseif k == "name" then
			local word = V[p]
			if word == "continue" and not CONTINUE_IS_NAME[K[p + 1]] then
				if fs.loops == 0 then
					fail("no loop to continue")
				end
				p += 1
				return { k = "Continue" }
			end
			-- type declarations: [export] type Name<T> = ...   /   type function ...
			local isExport = word == "export" and K[p + 1] == "name" and V[p + 1] == "type"
			if isExport or (word == "type" and (K[p + 1] == "name" or K[p + 1] == "function")) then
				p += isExport and 2 or 1
				if accept("function") then
					-- A type function runs only during type checking: parse it and drop it.
					local typeFunctionLine = L[p]
					expectName()
					local savedFs = fs
					funcBody(false, nil, typeFunctionLine)
					fs = savedFs
				else
					expectName()
					if K[p] == "<" then
						skipGenericParams()
					end
					expect("=")
					parseType()
				end
				return nil
			end
		end

		-- Expression statement: a call, or an assignment.
		local e = suffixedExpr()
		if K[p] == "=" or K[p] == "," then
			local targets = { e }
			while accept(",") do
				targets[#targets + 1] = suffixedExpr()
			end
			expect("=")
			local exprs = exprList()
			for _, target in targets do
				checkAssignable(target)
			end
			return { k = "Assign", targets = targets, exprs = exprs }
		end
		local op = COMPOUND_OPS[K[p]]
		if op then
			checkAssignable(e)
			p += 1
			return { k = "CompoundAssign", target = e, op = op, value = expr() }
		end
		if e.k ~= "Call" and e.k ~= "Method" then
			fail("syntax error")
		end
		return { k = "CallStatement", call = e }
	end

	statements = function()
		local list = {}
		local outerDepth = depth
		while not BLOCK_END[K[p]] do
			local line = L[p]
			depth = outerDepth
			deeper("block")
			if K[p] == "return" then
				p += 1
				local exprs = {}
				if not BLOCK_END[K[p]] and K[p] ~= ";" then
					exprs = exprList()
				end
				accept(";")
				if not BLOCK_END[K[p]] then
					fail("'end' expected")
				end
				list[#list + 1] = { k = "Return", exprs = exprs, line = line }
				break
			end
			local s = statement()
			if s then
				s.line = s.errorLine or line -- used to put the script's line in runtime errors
				list[#list + 1] = s
			end
		end
		depth = outerDepth
		return list
	end

	block = function()
		local saved = fs.nactive
		local list = statements()
		fs.nactive = saved
		return list
	end

	-- The whole chunk is the body of a vararg function.
	local main = openFunction()
	main.isVararg = true
	local body = block()
	if K[p] ~= "eof" then
		fail("'<eof>' expected")
	end
	return {
		k = "Function",
		params = {},
		isVararg = true,
		body = body,
		upvals = {},
		maxSlot = main.maxSlot,
		name = "main chunk",
		line = 0,
		source = chunkName,
	}
end

--------------------------------------------------------------------------------
-- 3. Compiler: syntax tree -> Luau closures
--------------------------------------------------------------------------------

-- What a statement returns, to tell enclosing code how control should flow.
-- nil means "carry on with the next statement".
local BREAK, CONTINUE, RETURN_ONE, RETURN_MANY = 1, 2, 3, 4
local NO_VALUES = { n = 0 }

--[[
	Runtime error locations
	-----------------------
	Every closure the compiler makes is recorded in SITES: its value is
	"ChunkName:line" when the closure belongs to a statement, call or index
	with a known line, and `true` otherwise. That costs nothing while the
	script runs.

	When a script function is entered from outside the script (by the host,
	pcall, task.spawn, an event, ...), it runs under xpcall. If an error
	happens, the handler walks up the stack, which is still intact, to the
	innermost recorded closure, and swaps this module's "Module:123:" prefix
	for the script's own "ChunkName:line:". Calls from script to script run
	directly, so recursion depth and speed are barely affected.
]]
local SITES = setmetatable({}, { __mode = "k" })
local info = debug.info
local MODULE_SOURCE = info(1, "s")

local lastErrorLine = nil -- script line of the most recent error

local SITE_LINES, siteLineCount = {}, 0 -- site -> its line number, parsed once

local function siteLine(site)
	local line = SITE_LINES[site]
	if line == nil then
		line = tonumber(match(site, ":(%d+)$"))
		if siteLineCount >= 50000 then
			clear(SITE_LINES)
			siteLineCount = 0
		end
		SITE_LINES[site] = line
		siteLineCount += 1
	end
	return line
end

-- thread -> its frames when an error ended it. The key is weak, but Luau
-- keeps a weak key alive while its own value leads back to it, and a
-- script function often does (`co = coroutine.create(function() ... co ...)`).
-- So the saved frames hold only names, sources and lines; their functions
-- are in a weak-valued table, `fns`.
local DEAD_FRAMES = setmetatable({}, { __mode = "k" })
local noteFatalError -- set with the stand-ins below

local function locateError(message)
	CALLEE = nil -- an error between setting it and the call it was for
	noteFatalError()
	if type(message) ~= "string" or sub(message, 1, #MODULE_SOURCE + 1) ~= MODULE_SOURCE .. ":" then
		return message
	end
	local level = 2
	while true do
		local fn = info(level, "f")
		if fn == nil then
			return message
		end
		local site = SITES[fn]
		if site and site ~= true then
			local _, prefixEnd = find(message, "^:%d+: ", #MODULE_SOURCE + 1)
			if not prefixEnd then
				return message
			end
			lastErrorLine = siteLine(site)
			return site .. ": " .. sub(message, prefixEnd + 1)
		end
		level += 1
	end
end

local function finishProtected(ok, ...)
	if ok then
		return ...
	end
	error((...), 0)
end

local function protect(run, ...)
	return finishProtected(xpcall(run, locateError, ...))
end

local FINISH_LINE = info(finishProtected, "l")

--[[
	getfenv / setfenv
	-----------------
	Each script function instance keeps its environment in its own upvalue
	table, so setfenv can change one function, even while it runs, and the
	functions it creates afterwards inherit the change, as in native Luau.

	A script function is recognised by where it is defined (ENTRY_LINE and
	RUN_LINE below), so nothing extra is stored per closure. Its environment
	is read or written by calling it with ENV_SENTINEL, which scripts cannot
	reach.

	Scripts that look up getfenv/setfenv get stand-ins that understand
	script functions and levels. When the environment holds the real
	getfenv/setfenv, non-script functions and level 0 go to them; otherwise
	those raise an error, so a sandboxed script cannot reach host
	environments. This module never names getfenv/setfenv as globals, which
	keeps Luau's optimisations on for it.
]]
local ENV_SENTINEL = {}
local ENTRY_LINE, RUN_LINE -- set when the first script function is made

-- What a function on the stack is, cached per function so that walking the
-- stack costs one debug.info call a frame: one of the KIND_ numbers for this
-- module's own functions, or the source of any other function.
local KIND_OTHER, KIND_ENTRY, KIND_RUN, KIND_FINISH = 0, 1, 2, 3
local FRAME_KINDS = setmetatable({}, { __mode = "k" })

local function frameKind(fn)
	local kind = FRAME_KINDS[fn]
	if kind == nil then
		local source, defined = info(fn, "sl")
		if source ~= MODULE_SOURCE then
			kind = source
		elseif defined == ENTRY_LINE then
			kind = KIND_ENTRY
		elseif defined == RUN_LINE then
			kind = KIND_RUN
		elseif defined == FINISH_LINE then
			kind = KIND_FINISH
		else
			kind = KIND_OTHER
		end
		if ENTRY_LINE ~= nil then -- before the first script function, entry and run are unknown
			FRAME_KINDS[fn] = kind
		end
	end
	return kind
end

local function isScriptFunction(fn)
	return type(fn) == "function" and frameKind(fn) == KIND_ENTRY
end

-- Finds the function `level` levels above the caller of a stand-in, counting
-- each script function call once and every other frame once. Returns the
-- function and whether it is a script function, or nil past the stack's end.
local function frameAtLevel(level)
	local count = 0
	-- After a `run` frame (a script function entered from outside the
	-- script, whose body runs under xpcall), the frames up to and including
	-- its own entry function belong to the same call: "skip" them, or "want"
	-- the entry function if this call is the requested level.
	local pending = nil
	local i = 3 -- 1 is this function and 2 the stand-in that called it
	while true do
		local fn = info(i, "f")
		if fn == nil then
			return nil
		end
		local kind = frameKind(fn)
		if pending then
			if kind == KIND_ENTRY then
				if pending == "want" then
					return fn, true
				end
				pending = nil
			end
		elseif type(kind) == "number" then
			if kind == KIND_RUN then
				count += 1
				pending = if count == level then "want" else "skip"
			elseif kind == KIND_ENTRY then
				count += 1
				if count == level then
					return fn, true
				end
			end
		else
			count += 1
			if count == level then
				return fn, false
			end
		end
		i += 1
	end
end

--[[
	error, debug.traceback, debug.info
	----------------------------------
	The real ones would describe this module's closures. Scripts get stand-ins
	that describe the script instead: its own functions, names and lines,
	with the host's frames below them, as native Luau would show.
]]
local INFO_SENTINEL = {}

-- Lists the frames above the stand-in that called this, innermost first, up
-- to `limit` of them, or from stack level `start` if given, or the frames of
-- `thread` (another coroutine) from its innermost one. A script function call
-- is one frame, { fn, line }; every other function is
-- { host = true, fn, source, line, name }.
local function collectFrames(limit, thread, start)
	local frames, count = {}, 0
	local pendingLine = nil -- line of the innermost script closure since the last frame
	local inRun = false -- between a `run` frame and the entry function it belongs to
	local unwound = false -- passed finishProtected: the failing frames are gone
	local i = if thread then 0 else start or 3 -- 1 is this function and 2 the stand-in that called it
	while count < limit do
		local fn = if thread then info(thread, i, "f") else info(i, "f")
		if fn == nil then
			break
		end
		local kind = frameKind(fn)
		if kind == KIND_OTHER then
			if pendingLine == nil then
				local site = SITES[fn]
				if site and site ~= true then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			frames[count] = { fn = fn, line = pendingLine or (unwound and lastErrorLine) or -1 }
			pendingLine, inRun, unwound = nil, false, false
		elseif kind == KIND_RUN then
			inRun = true
		elseif kind == KIND_FINISH then
			unwound = true
		elseif not inRun then
			local line, name
			if thread then
				line, name = info(thread, i, "ln")
			else
				line, name = info(i, "ln")
			end
			count += 1
			frames[count] = { host = true, fn = fn, source = kind, line = line, name = name }
		end
		i += 1
	end
	return frames, count
end

-- Finds the frame `level` frames above the stand-in that called this,
-- counting as collectFrames does, without building a list. Returns its
-- function, its source if it is not a script function (nil if it is), its
-- line, and its stack index as seen from that stand-in; nothing past the
-- end of the stack.
local function findFrame(level)
	local count = 0
	local pendingLine = nil
	local inRun, unwound = false, false
	local i = 3 -- 1 is this function and 2 the stand-in that called it
	while true do
		local fn = info(i, "f")
		if fn == nil then
			return nil
		end
		local kind = frameKind(fn)
		if kind == KIND_OTHER then
			if pendingLine == nil then
				local site = SITES[fn]
				if site and site ~= true then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			if count == level then
				return fn, nil, pendingLine or (unwound and lastErrorLine) or -1, i - 1
			end
			pendingLine, inRun, unwound = nil, false, false
		elseif kind == KIND_RUN then
			inRun = true
		elseif kind == KIND_FINISH then
			unwound = true
		elseif not inRun then
			count += 1
			if count == level then
				return fn, kind, info(i, "l"), i - 1
			end
		end
		i += 1
	end
end


-- What a script function says about itself (name, defined line, parameter
-- count, vararg, chunk name), asked once per function.
local SCRIPT_INFO = setmetatable({}, { __mode = "k" })

local function scriptInfo(fn)
	local known = SCRIPT_INFO[fn]
	if known == nil then
		known = { fn(INFO_SENTINEL) }
		SCRIPT_INFO[fn] = known
	end
	return known[1], known[2], known[3], known[4], known[5]
end

-- The frames of `thread`, another coroutine, as collectFrames lists them.
-- For a thread an error ended, the third result holds the frames' functions,
-- which may have been collected since.
local function threadFrames(thread, limit)
	local dead = DEAD_FRAMES[thread]
	if dead and coroutine.status(thread) == "dead" then
		return dead, #dead, dead.fns
	end
	return collectFrames(limit, thread)
end

-- "source:line" of a frame, or nil for a built-in function. `source` is nil
-- for a script function.
local function positionOf(fn, source, line)
	if source == nil then
		local _, _, _, _, chunkName = scriptInfo(fn)
		return if line > 0 then chunkName .. ":" .. line else chunkName
	elseif source == "[C]" then
		return nil
	end
	return source .. ":" .. line
end

-- "source:line" of a frame from collectFrames, or nil for a built-in
-- function, and the frame's name.
local function framePosition(frame)
	if frame.host then
		return positionOf(nil, frame.source, frame.line), frame.name
	end
	local name, chunkName = frame.name, frame.chunkName
	if chunkName == nil then
		name, _, _, _, chunkName = scriptInfo(frame.fn)
	end
	local line = frame.line
	return if line > 0 then chunkName .. ":" .. line else chunkName, name
end

local function wholeLevel(level)
	level = tonumber(level)
	if level == nil or level ~= level then
		return nil
	end
	return level - level % 1 -- 1.5 means 1, as in Luau
end

--[[
	getfenv, setfenv and error look at stack levels, and would see this
	module's closures. Scripts get stand-ins that count a script function
	call as one level, as native Luau does, and that never reach host
	environments unless the script's environment holds the real ones.
]]

local function levelOf(target, name)
	local level = if target == nil then 1 else tonumber(target)
	if level == nil or level < 0 or level ~= level then
		error(format("invalid argument #1 to '%s' (invalid level)", name), 3)
	end
	return level - level % 1
end

local STANDIN_BUILTINS = setmetatable({}, { __mode = "k" }) -- stand-in -> the built-in it replaces

-- The function the real getfenv/setfenv may be given in place of `fn`, or
-- nil. This module's own functions never go to them: getfenv marks the
-- environment it returns as unsafe, which would turn off Luau's fast
-- built-ins for the whole module, and setfenv could replace it. A stand-in
-- answers as the built-in it replaces.
local function hostFunction(fn)
	if type(frameKind(fn)) == "number" then
		return STANDIN_BUILTINS[fn]
	end
	return fn
end

local function getfenvStandIn(native)
	return function(target)
		if type(target) == "function" then
			if isScriptFunction(target) then
				return target(ENV_SENTINEL)
			end
			target = hostFunction(target)
			if target and native then
				return native(target)
			end
			error("getfenv: cannot get the environment of a function outside the script", 2)
		end
		local level = levelOf(target, "getfenv")
		if level == 0 then
			if native then
				return native(0)
			end
			level = 1
		end
		local fn, isScript = frameAtLevel(level)
		if fn == nil then
			error("invalid argument #1 to 'getfenv' (invalid level)", 2)
		elseif isScript then
			return fn(ENV_SENTINEL)
		elseif native then
			return native(fn)
		end
		error("getfenv: cannot get the environment of a function outside the script", 2)
	end
end

local function setfenvStandIn(native)
	return function(target, env)
		if type(env) ~= "table" then
			error("invalid argument #2 to 'setfenv' (table expected, got " .. typeof(env) .. ")", 2)
		end
		if type(target) == "function" then
			if isScriptFunction(target) then
				target(ENV_SENTINEL, env)
				return target
			end
			local host = hostFunction(target)
			if host and native then
				native(host, env)
				return target
			end
			error("setfenv: cannot change the environment of a function outside the script", 2)
		end
		local level = levelOf(target, "setfenv")
		if level == 0 then
			if native then
				return native(0, env)
			end
			error("setfenv: level 0 (the thread's environment) is outside the script", 2)
		end
		local fn, isScript = frameAtLevel(level)
		if fn == nil then
			error("invalid argument #1 to 'setfenv' (invalid level)", 2)
		elseif isScript then
			fn(ENV_SENTINEL, env)
			return fn
		elseif native then
			return native(fn, env)
		end
		error("setfenv: cannot change the environment of a function outside the script", 2)
	end
end

local function errorStandIn(native)
	return function(message, level)
		level = if level == nil then 1 else wholeLevel(level)
		local kind = type(message)
		if level and level > 0 and (kind == "string" or kind == "number") then
			local fn, source, line = findFrame(level)
			local position = fn and positionOf(fn, source, line)
			if position then
				message = position .. ": " .. message
			end
			-- The script line that raised the error, for tracebacks taken
			-- while it unwinds.
			if level ~= 1 then
				fn, source, line = findFrame(1)
			end
			if fn and source == nil then
				lastErrorLine = line
			end
		end
		native(message, 0)
	end
end

local STANDIN_NAMES = setmetatable({}, { __mode = "k" }) -- stand-in -> name of the built-in it replaces

local function tracebackStandIn(native)
	return function(message, level, ...)
		-- debug.traceback(thread, message, level) describes that thread. The
		-- current one is the same as leaving it out; another one counts from
		-- its innermost frame, level 0, as native Luau does.
		local thread, arg = nil, 1
		if type(message) == "thread" then
			if message ~= coroutine.running() then
				thread = message
			end
			message, level, arg = level, ..., 2
		end
		if type(message) == "number" then
			message = tostring(message)
		elseif message ~= nil and type(message) ~= "string" then
			error(format("invalid argument #%d to 'traceback' (string expected, got %s)", arg, typeof(message)), 2)
		end
		level = if level == nil then (if thread then 0 else 1) else wholeLevel(level)
		if level == nil or level < 0 then
			error(format("invalid argument #%d to 'traceback' (number expected)", arg + 1), 2)
		end
		local frames, count
		if thread then
			frames, count = threadFrames(thread, math.huge)
			level += 1 -- frames[1] is the thread's level 0
		else
			frames, count = collectFrames(math.huge)
		end
		local lines, n = {}, 0
		if message then
			n = 1
			lines[1] = message
		end
		for i = math.max(level, 1), count do
			local frame = frames[i]
			local position, name = framePosition(frame)
			if position then
				n += 1
				lines[n] = if name ~= "" and name ~= nil then position .. " function " .. name else position
			end
		end
		lines[n + 1] = ""
		return table.concat(lines, "\n")
	end
end

local function infoStandIn(native)
	local self
	local function pick(option, source, line, name, fn)
		if option == "s" then
			return source
		elseif option == "l" then
			return line
		elseif option == "n" then
			return name
		elseif option == "f" then
			return fn
		end
		error("invalid argument #2 to 'info' (invalid option)", 4)
	end

	local function describe(options, source, line, name, arity, isVararg, fn)
		-- One to three options other than "a", without building a table.
		local count = #options
		if count <= 3 and not find(options, "a", 1, true) then
			local o1, o2, o3 = string.byte(options, 1, 3)
			if o1 == o2 or o1 == o3 or (o2 ~= nil and o2 == o3) then
				error("invalid argument #2 to 'info' (duplicate option)", 3)
			elseif count == 1 then
				return pick(options, source, line, name, fn)
			elseif count == 2 then
				return pick(string.char(o1), source, line, name, fn), pick(string.char(o2), source, line, name, fn)
			elseif count == 3 then
				return pick(string.char(o1), source, line, name, fn), pick(string.char(o2), source, line, name, fn), pick(string.char(o3), source, line, name, fn)
			end
		end
		local results, n = {}, 0
		for i = 1, #options do
			local option = sub(options, i, i)
			if find(options, option, i + 1, true) then
				error("invalid argument #2 to 'info' (duplicate option)", 3)
			end
			n += 1
			if option == "s" then
				results[n] = source
			elseif option == "l" then
				results[n] = line
			elseif option == "n" then
				results[n] = name
			elseif option == "f" then
				results[n] = fn
			elseif option == "a" then
				results[n] = arity
				n += 1
				results[n] = isVararg
			else
				error("invalid argument #2 to 'info' (invalid option)", 3)
			end
		end
		return unpack(results, 1, n)
	end

	self = function(target, options, ...)
		-- debug.info(thread, level, options): a level of that thread. The
		-- running thread is the same as leaving it out; another one counts
		-- from its innermost frame, level 0, as native Luau does.
		local thread = nil
		if type(target) == "thread" then
			if target ~= coroutine.running() then
				thread = target
			end
			target, options = options, ...
			if type(target) ~= "number" then
				error("invalid argument #2 to 'info' (function or level expected)", 2)
			elseif type(options) ~= "string" then
				error("missing argument #3 to 'info' (string expected)", 2)
			elseif target < 0 then
				error("invalid argument #2 to 'info' (level can't be negative)", 2)
			end
		elseif type(options) ~= "string" then
			if type(target) ~= "function" and type(target) ~= "number" then
				error("invalid argument #1 to 'info' (function or level expected)", 2)
			end
			error("missing argument #2 to 'info' (string expected)", 2)
		end
		if type(target) == "function" then
			if isScriptFunction(target) then
				local name, line, arity, isVararg, source = scriptInfo(target)
				return describe(options, source, line, name, arity, isVararg, target)
			end
			local standInFor = STANDIN_NAMES[target]
			if standInFor then
				return describe(options, "[C]", -1, standInFor, 0, true, target)
			end
			return native(target, options)
		elseif type(target) ~= "number" then
			error("invalid argument #1 to 'info' (function or level expected)", 2)
		elseif target < 0 then
			error("invalid argument #1 to 'info' (level can't be negative)", 2)
		end
		local level = wholeLevel(target)
		local fn, source, line, index
		if level == nil then
			return
		elseif thread then
			local frames, _, fns = threadFrames(thread, level + 1)
			local frame = frames[level + 1]
			if frame == nil then
				return
			end
			fn = frame.fn or (fns and fns[level + 1])
			local name, arity, isVararg = frame.name, frame.arity, frame.isVararg
			if frame.host then
				if arity == nil and fn and find(options, "a", 1, true) then
					arity, isVararg = info(fn, "a")
				end
				return describe(options, frame.source, frame.line, name, arity, isVararg, fn)
			end
			local chunkName = frame.chunkName
			if chunkName == nil then
				name, _, arity, isVararg, chunkName = scriptInfo(fn)
			end
			return describe(options, chunkName, frame.line, name, arity, isVararg, fn)
		elseif level == 0 then
			return describe(options, "[C]", -1, "info", 0, true, self)
		else
			fn, source, line, index = findFrame(level)
		end
		if fn == nil then
			return
		elseif options == "l" then
			return line
		elseif options == "f" then
			return fn
		elseif source then
			-- Only what was asked for: the name and arity cost a call each.
			local name = if find(options, "n", 1, true) then info(index, "n") else nil
			local arity, isVararg
			if find(options, "a", 1, true) then
				arity, isVararg = info(fn, "a")
			end
			return describe(options, source, line, name, arity, isVararg, fn)
		end
		local name, _, arity, isVararg, chunkName = scriptInfo(fn)
		return describe(options, chunkName, line, name, arity, isVararg, fn)
	end
	return self
end

local STANDIN_MAKERS = {
	getfenv = getfenvStandIn,
	setfenv = setfenvStandIn,
	error = errorStandIn,
	traceback = tracebackStandIn,
	info = infoStandIn,
}
local standIns = setmetatable({}, { __mode = "k" }) -- built-in -> its stand-in

local function isBuiltin(value, name)
	return type(value) == "function" and info(value, "s") == "[C]" and info(value, "n") == name
end

local function standInFor(name, builtin)
	local standIn = standIns[builtin]
	if standIn == nil then
		standIn = STANDIN_MAKERS[name](builtin)
		standIns[builtin] = standIn
		STANDIN_NAMES[standIn] = name
		STANDIN_BUILTINS[standIn] = builtin
	end
	return standIn
end

-- What a script gets when it reads the global `name` (getfenv, setfenv,
-- error or debug) and the environment holds `value`: a stand-in for the
-- built-in, or `value` itself if it is anything else.
local ADAPTED = setmetatable({}, { __mode = "k" }) -- value -> what scripts get, for values that are not built-ins

local function adapt(name, value)
	local known = standIns[value] or ADAPTED[value]
	if known ~= nil then
		return known
	end
	local kind = type(value)
	if kind ~= "function" and kind ~= "table" then
		return value
	end
	local result = value
	if name == "debug" then
		if kind == "table" then
			local traceback, getInfo = rawget(value, "traceback"), rawget(value, "info")
			local swapTraceback, swapInfo = isBuiltin(traceback, "traceback"), isBuiltin(getInfo, "info")
			if swapTraceback or swapInfo then
				local copy = {}
				for key, field in value do
					copy[key] = field
				end
				if swapTraceback then
					copy.traceback = standInFor("traceback", traceback)
				end
				if swapInfo then
					copy.info = standInFor("info", getInfo)
				end
				-- Every script reading this `debug` gets this copy: frozen, so one
				-- script cannot change it for the others.
				table.freeze(copy)
				standIns[value] = copy
				result = copy
			end
		end
	elseif isBuiltin(value, name) then
		result = standInFor(name, value)
	end
	if result == value then
		ADAPTED[value] = value
	end
	return result
end

local FENV_NAMES = { getfenv = true, setfenv = true, error = true, debug = true }

-- Environments that hold the built-ins themselves (read as `_G.getfenv`,
-- or by walking the table) get the stand-ins in their place.
local function adoptEnvironment(env)
	if type(env) ~= "table" or table.isfrozen(env) then
		return env
	end
	for name in FENV_NAMES do
		local value = rawget(env, name)
		if value ~= nil then
			local standIn = adapt(name, value)
			if standIn ~= value then
				rawset(env, name, standIn)
			end
		end
	end
	return env
end

-- Called by the error handler, locateError: when nothing on this thread
-- will catch the error, the thread dies with it. Native Luau keeps a dead
-- thread's frames where the error happened, for debug.traceback(thread) and
-- debug.info(thread, ...), but here they unwind to the outermost script call
-- first, so they are listed now. A caught error costs a walk up to the
-- pcall that catches it.
noteFatalError = function()
	-- 1 is this function, 2 locateError and 3 the function that raised the error.
	if info(3, "f") == error and info(4, "f") == finishProtected then
		return -- the error raised again on its way out: listed when first raised
	end
	local i, protecting = 4, false
	while true do
		local fn = info(i, "f")
		if fn == nil then
			break
		elseif protecting then
			if fn ~= protect then
				return -- a pcall or xpcall of the script's or the host's catches it
			end
			protecting = false
		end
		if fn == pcall or fn == xpcall then
			protecting = true -- unless it is this module's own, called by protect
		end
		i += 1
	end
	local frames, count = collectFrames(math.huge, nil, 3)
	local fns = setmetatable({}, { __mode = "v" })
	for k = 1, count do
		local frame = frames[k]
		local fn = frame.fn
		fns[k], frame.fn = fn, nil
		if frame.host then
			frame.arity, frame.isVararg = info(fn, "a")
		else
			local name, _, arity, isVararg, chunkName = scriptInfo(fn)
			frame.name, frame.arity, frame.isVararg, frame.chunkName = name, arity, isVararg, chunkName
		end
	end
	frames.fns = fns
	DEAD_FRAMES[coroutine.running()] = frames
end

local ARITHMETIC = {
	["+"] = function(a, b) return a + b end,
	["-"] = function(a, b) return a - b end,
	["*"] = function(a, b) return a * b end,
	["/"] = function(a, b) return a / b end,
	["//"] = function(a, b) return a // b end,
	["%"] = function(a, b) return a % b end,
	["^"] = function(a, b) return a ^ b end,
	[".."] = function(a, b) return a .. b end,
}

-- Luau iterates a table directly (`for k, v in t do`). Resolve that here
-- so the loops below always get a normal iterator function.
local function getIterator(f, s, c)
	if type(f) == "table" then
		local mt = getmetatable(f)
		if type(mt) == "table" then
			if mt.__iter then
				return mt.__iter(f)
			elseif mt.__call then
				return f, s, c
			end
		end
		return next, f, nil
	end
	return f, s, c
end

-- Creates a compiler whose global reads and writes go to `env`.
local function newCompiler(chunkName)
	local compileExpr, compileMulti, compileBlock, compileFunction

	-- Where the function being compiled keeps its environment: index
	-- `envIndex` of its upvalue table (just after its upvalue boxes).
	local envIndex = 1

	-- Records a closure in SITES (see "Runtime error locations" above). The
	-- innermost node wins, because it is compiled, and so recorded, first.
	local function mark(fn, line)
		local old = SITES[fn]
		if line and (old == nil or old == true) then
			SITES[fn] = chunkName .. ":" .. line
		elseif old == nil then
			SITES[fn] = true
		end
		return fn
	end

	-- The frame slot of a plain (not captured) local, or nil.
	local function localSlot(node)
		if node.k == "LocalVar" and not node.var.captured then
			return node.var.slot
		end
		return nil
	end

	-- Compiles a list of expressions where the last one may expand to many
	-- values (as in call arguments, `return a, f()` or `local a, b = f()`).
	-- The result returns a table of the values, and how many there are.
	local function compileList(nodes)
		local n = #nodes
		local items = {}
		for i, node in nodes do
			items[i] = if i == n then compileMulti(node) else compileExpr(node)
		end
		if n > 0 and isMultiValue(nodes[n]) then
			local last = items[n]
			if n == 1 then
				return function(r)
					local values = pack(last(r))
					return values, values.n
				end
			end
			local fixed = n - 1
			return function(r)
				local values = create(n)
				for i = 1, fixed do
					values[i] = items[i](r)
				end
				local rest = pack(last(r))
				local restCount = rest.n
				for j = 1, restCount do
					values[fixed + j] = rest[j]
				end
				return values, fixed + restCount
			end
		end
		if n == 0 then
			return function()
				return NO_VALUES, 0
			end
		end

		-- Plain locals and constants are copied in without a closure call
		-- each: constants come with a copy of `template`, locals are read
		-- from the frame. (No expression in the list can assign to a plain
		-- local, so reading those first changes nothing.)
		local template = create(n, false)
		local localIndex, localSlots, exprIndex, exprs = {}, {}, {}, {}
		for i, node in nodes do
			local slot = localSlot(node)
			if slot then
				localIndex[#localIndex + 1], localSlots[#localSlots + 1] = i, slot
			elseif node.k == "Const" then
				template[i] = node.value
			else
				exprIndex[#exprIndex + 1], exprs[#exprs + 1] = i, items[i]
			end
		end
		local localCount, exprCount = #localIndex, #exprs
		if exprCount == 0 and localCount == n then
			return function(r)
				local values = create(n)
				for i = 1, n do
					values[i] = r[localSlots[i]]
				end
				return values, n
			end
		elseif exprCount == 0 then
			return function(r)
				local values = clone(template)
				for j = 1, localCount do
					values[localIndex[j]] = r[localSlots[j]]
				end
				return values, n
			end
		elseif exprCount < n then
			return function(r)
				local values = clone(template)
				for j = 1, localCount do
					values[localIndex[j]] = r[localSlots[j]]
				end
				for j = 1, exprCount do
					values[exprIndex[j]] = exprs[j](r)
				end
				return values, n
			end
		end

		local i1, i2, i3, i4, i5, i6, i7, i8 = unpack(items, 1, 8)
		if n == 1 then
			return function(r)
				return { (i1(r)) }, 1
			end
		elseif n == 2 then
			return function(r)
				return { i1(r), i2(r) }, 2
			end
		elseif n == 3 then
			return function(r)
				return { i1(r), i2(r), i3(r) }, 3
			end
		elseif n == 4 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r) }, 4
			end
		elseif n == 5 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r) }, 5
			end
		elseif n == 6 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r) }, 6
			end
		elseif n == 7 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r), i7(r) }, 7
			end
		elseif n == 8 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r), i7(r), i8(r) }, 8
			end
		end
		return function(r)
			local values = create(n)
			for i = 1, n do
				values[i] = items[i](r)
			end
			return values, n
		end
	end

	-- Returns f(r) that stores the values of `e` (a call or `...`) in the
	-- plain local slots `slots`, without building a table when there are few.
	local function storeMulti(slots, e)
		local count = #slots
		local s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12 = unpack(slots, 1, 12)
		if count == 2 then
			return function(r)
				r[s1], r[s2] = e(r)
			end
		elseif count == 3 then
			return function(r)
				r[s1], r[s2], r[s3] = e(r)
			end
		elseif count == 4 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4] = e(r)
			end
		elseif count == 5 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5] = e(r)
			end
		elseif count == 6 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6] = e(r)
			end
		elseif count == 7 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7] = e(r)
			end
		elseif count == 8 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8] = e(r)
			end
		elseif count == 9 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9] = e(r)
			end
		elseif count == 10 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10] = e(r)
			end
		elseif count == 11 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11] = e(r)
			end
		elseif count == 12 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11], r[s12] = e(r)
			end
		end
		return function(r)
			local values = { e(r) }
			for i = 1, count do
				r[slots[i]] = values[i]
			end
		end
	end

	-- Like storeMulti, for one expression per slot (2 to 6 of them). Every
	-- expression is evaluated before any slot is written.
	local function storeEach(slots, exprs)
		local count = #slots
		local s1, s2, s3, s4, s5, s6 = unpack(slots, 1, 6)
		local e1, e2, e3, e4, e5, e6 = unpack(exprs, 1, 6)
		if count == 2 then
			return function(r)
				r[s1], r[s2] = e1(r), (e2(r))
			end
		elseif count == 3 then
			return function(r)
				r[s1], r[s2], r[s3] = e1(r), e2(r), (e3(r))
			end
		elseif count == 4 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4] = e1(r), e2(r), e3(r), (e4(r))
			end
		elseif count == 5 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5] = e1(r), e2(r), e3(r), e4(r), (e5(r))
			end
		end
		return function(r)
			r[s1], r[s2], r[s3], r[s4], r[s5], r[s6] = e1(r), e2(r), e3(r), e4(r), e5(r), (e6(r))
		end
	end

	-- The frame slots of `vars` if none of them is captured, else nil.
	local function plainSlots(vars)
		local slots = {}
		for i, var in vars do
			if var.captured then
				return nil
			end
			slots[i] = var.slot
		end
		return slots
	end

	---------------------------------------------------------------- expressions

	-- Describes `t[k]` when it can be read without calling a closure:
	--   1, tableSlot, keySlot     plain local indexed by a plain local
	--   2, tableSlot, constant    plain local indexed by a constant
	--   3, upvalueIndex, keySlot  upvalue indexed by a plain local
	-- Returns nil for anything else.
	local function simpleIndex(node)
		if node.k ~= "Index" then
			return nil
		end
		local tableSlot, keySlot = localSlot(node.obj), localSlot(node.key)
		if tableSlot and keySlot then
			return 1, tableSlot, keySlot
		elseif tableSlot and node.key.k == "Const" then
			return 2, tableSlot, node.key.value
		elseif node.obj.k == "Upvalue" and keySlot then
			return 3, node.obj.index, keySlot
		end
		return nil
	end

	local function compileIndex(node)
		local objNode, keyNode = node.obj, node.key
		local objSlot = localSlot(objNode)
		if keyNode.k == "Const" then
			local key = keyNode.value
			if objSlot then
				return function(r)
					return r[objSlot][key]
				end
			elseif objNode.k == "Global" and not FENV_NAMES[objNode.name] then
				local name, ei = objNode.name, envIndex
				return function(r)
					return r[UPVALUES][ei][name][key]
				end
			elseif objNode.k == "Upvalue" then -- e.g. a module-level table used inside a function
				local index = objNode.index
				return function(r)
					return r[UPVALUES][index][1][key]
				end
			elseif objNode.k == "LocalVar" then -- captured local
				local slot = objNode.var.slot
				return function(r)
					return r[slot][1][key]
				end
			end
			local obj = compileExpr(objNode)
			return function(r)
				return obj(r)[key]
			end
		end
		local keySlot = localSlot(keyNode)
		if objSlot and keySlot then
			return function(r)
				return r[objSlot][r[keySlot]]
			end
		elseif objSlot then
			-- registers[code[pc]], as interpreters written in Luau do.
			local kind, a, b = simpleIndex(keyNode)
			if kind == 1 then
				return function(r)
					return r[objSlot][r[a][r[b]]]
				end
			elseif kind == 2 then
				return function(r)
					return r[objSlot][r[a][b]]
				end
			elseif kind == 3 then
				return function(r)
					return r[objSlot][r[UPVALUES][a][1][r[b]]]
				end
			end
			local key = compileExpr(keyNode)
			return function(r)
				return r[objSlot][key(r)]
			end
		elseif objNode.k == "Upvalue" then
			local index = objNode.index
			if keySlot then
				return function(r)
					return r[UPVALUES][index][1][r[keySlot]]
				end
			end
			local key = compileExpr(keyNode)
			return function(r)
				return r[UPVALUES][index][1][key(r)]
			end
		end
		local obj, key = compileExpr(objNode), compileExpr(keyNode)
		return function(r)
			return obj(r)[key(r)]
		end
	end

	-- Calls are specialised by argument count so that the common cases never
	-- build an argument table. When the last argument is a call or `...`, Luau
	-- already spreads it out because it is in the last position.
	local function compileCall(node)
		local argNodes = node.args
		local n = #argNodes
		local a1, a2, a3, collect
		if n > 3 then
			collect = compileList(argNodes)
		else
			local args = {}
			for i, arg in argNodes do
				args[i] = if i == n then compileMulti(arg) else compileExpr(arg)
			end
			a1, a2, a3 = args[1], args[2], args[3]
		end

		if node.k == "Method" then
			local name = node.name
			local objSlot = localSlot(node.obj)
			-- Luau evaluates the arguments before it looks the method up, so
			-- `missing:method(f())` calls f and then fails. When an argument can
			-- do something, the lookup has to wait for it.
			if n >= 1 and n <= 3 and not allSimple(argNodes) then
				local spread = isMultiValue(argNodes[n])
				if objSlot then
					if spread then
						if n == 1 then
							return function(r)
								return invoke(r[objSlot], name, a1(r))
							end
						elseif n == 2 then
							return function(r)
								return invoke(r[objSlot], name, a1(r), a2(r))
							end
						elseif n == 3 then
							return function(r)
								return invoke(r[objSlot], name, a1(r), a2(r), a3(r))
							end
						end
					end
					if n == 1 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1)
						end
					elseif n == 2 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local v2 = a2(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1, v2)
						end
					elseif n == 3 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local v2 = a2(r)
							local v3 = a3(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1, v2, v3)
						end
					end
				else
					local obj = compileExpr(node.obj)
					if spread then
						if n == 1 then
							return function(r)
								return invoke(obj(r), name, a1(r))
							end
						elseif n == 2 then
							return function(r)
								return invoke(obj(r), name, a1(r), a2(r))
							end
						elseif n == 3 then
							return function(r)
								return invoke(obj(r), name, a1(r), a2(r), a3(r))
							end
						end
					end
					if n == 1 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1)
						end
					elseif n == 2 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local v2 = a2(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1, v2)
						end
					elseif n == 3 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local v2 = a2(r)
							local v3 = a3(r)
							local f = o[name]
							CALLEE = f
							return f(o, v1, v2, v3)
						end
					end
				end
			end
			if objSlot and n <= 3 then
				if n == 0 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						CALLEE = f
						return f(o)
					end
				elseif n == 1 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						CALLEE = f
						return f(o, a1(r))
					end
				elseif n == 2 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						CALLEE = f
						return f(o, a1(r), a2(r))
					end
				end
				return function(r)
					local o = r[objSlot]
					local f = o[name]
					CALLEE = f
					return f(o, a1(r), a2(r), a3(r))
				end
			end
			local obj = compileExpr(node.obj)
			if n == 0 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					CALLEE = f
					return f(o)
				end
			elseif n == 1 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					CALLEE = f
					return f(o, a1(r))
				end
			elseif n == 2 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					CALLEE = f
					return f(o, a1(r), a2(r))
				end
			elseif n == 3 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					CALLEE = f
					return f(o, a1(r), a2(r), a3(r))
				end
			end
			if objSlot and n <= 12 then
				local slots, allLocals = {}, true
				for i, arg in argNodes do
					local slot = localSlot(arg)
					if not slot then
						allLocals = false
						break
					end
					slots[i] = slot
				end
				if allLocals then
					local s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12 = unpack(slots, 1, 12)
					if n == 4 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4])
						end
					elseif n == 5 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5])
						end
					elseif n == 6 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6])
						end
					elseif n == 7 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7])
						end
					elseif n == 8 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8])
						end
					elseif n == 9 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9])
						end
					elseif n == 10 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10])
						end
					elseif n == 11 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11])
						end
					elseif n == 12 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11], r[s12])
						end
					end
				end
			end
			if objSlot then
				return function(r)
					local o = r[objSlot]
					local values, count = collect(r)
					local f = o[name]
					CALLEE = f
					return f(o, unpack(values, 1, count))
				end
			end
			return function(r)
				local o = obj(r)
				local values, count = collect(r)
				local f = o[name]
				CALLEE = f
				return f(o, unpack(values, 1, count))
			end
		end

		-- Callee is a global (print, ipairs, ...) or a plain local: no closure call to fetch it.
		local fnNode = node.fn
		local fnSlot = localSlot(fnNode)
		if fnNode.k == "Global" and n <= 3 and not FENV_NAMES[fnNode.name] then
			local name, ei = fnNode.name, envIndex
			if n == 0 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[UPVALUES][ei][name]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		elseif fnSlot and n <= 3 then
			if n == 0 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[fnSlot]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end

		-- Callee is an upvalue (a function local to an enclosing function).
		if fnNode.k == "Upvalue" and n <= 3 then
			local index = fnNode.index
			if n == 0 then
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				local s1 = localSlot(argNodes[1])
				if s1 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1])
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				-- bit32.band(x, 255)-style calls: plain locals and constants
				-- are passed without a closure call each.
				local s1, s2 = localSlot(argNodes[1]), localSlot(argNodes[2])
				local second = argNodes[2]
				if second.k == "Const" then
					local c = second.value
					if s1 then
						return function(r)
							local f = r[UPVALUES][index][1]
							CALLEE = f
							return f(r[s1], c)
						end
					end
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(a1(r), c)
					end
				elseif s1 and s2 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1], r[s2])
					end
				elseif s1 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1], a2(r))
					end
				elseif s2 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(a1(r), r[s2])
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[UPVALUES][index][1]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end

		-- Callee is a constant field of a local or upvalue table: lib.f(x), t[1](x).
		if fnNode.k == "Index" and fnNode.key.k == "Const" and n >= 1 and n <= 3 then
			local key = fnNode.key.value
			local tableSlot = localSlot(fnNode.obj)
			if tableSlot then
				local s1 = localSlot(argNodes[1])
				if n == 1 then
					if s1 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1])
						end
					end
					return function(r)
						local f = r[tableSlot][key]
						CALLEE = f
						return f(a1(r))
					end
				elseif n == 2 then
					local s2 = localSlot(argNodes[2])
					if s1 and s2 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1], r[s2])
						end
					elseif s1 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1], a2(r))
						end
					end
					return function(r)
						local f = r[tableSlot][key]
						CALLEE = f
						return f(a1(r), a2(r))
					end
				end
				return function(r)
					local f = r[tableSlot][key]
					CALLEE = f
					return f(a1(r), a2(r), a3(r))
				end
			elseif fnNode.obj.k == "Upvalue" then
				local index = fnNode.obj.index
				if n == 1 then
					return function(r)
						local f = r[UPVALUES][index][1][key]
						CALLEE = f
						return f(a1(r))
					end
				elseif n == 2 then
					return function(r)
						local f = r[UPVALUES][index][1][key]
						CALLEE = f
						return f(a1(r), a2(r))
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1][key]
					CALLEE = f
					return f(a1(r), a2(r), a3(r))
				end
			end
		end

		local fn = compileExpr(fnNode)
		if n == 0 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f()
			end
		elseif n == 1 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r))
			end
		elseif n == 2 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r), a2(r))
			end
		elseif n == 3 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end
		return function(r)
			local f = fn(r)
			local values, count = collect(r)
			CALLEE = f
			return f(unpack(values, 1, count))
		end
	end

	-- Binary operators are specialised on their operands: a plain local is
	-- read straight from the frame and a constant is inlined, so `i % 7`,
	-- `s + x` and `n <= 10` each run as one closure with no nested calls.
	-- `a .. b .. c ...`: native Luau evaluates every part, left to right, then
	-- joins them in one step, from the right. Joining pair by pair instead
	-- would copy each partial string again, which grows with the square of
	-- the chain's length. A closure that writes out up to six parts is joined
	-- by Luau in one step; up to 48 parts, the last of those six is a closure
	-- for the rest of the chain, which gives the same result, __concat calls
	-- included, as joining from the right is what native Luau does. Longer
	-- chains are joined with table.concat when every part is a string or
	-- number, and otherwise pair by pair from the right.
	local function joinParts(parts, from, n)
		local count = n - from + 1
		local a, b, c, d, e, f = parts[from], parts[from + 1], parts[from + 2], parts[from + 3], parts[from + 4], parts[from + 5]
		if count == 2 then
			return function(r) return a(r) .. b(r) end
		elseif count == 3 then
			return function(r) return a(r) .. b(r) .. c(r) end
		elseif count == 4 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) end
		elseif count == 5 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) end
		elseif count == 6 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) .. f(r) end
		end
		local rest = joinParts(parts, from + 5, n)
		return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) .. rest(r) end
	end

	local function compileConcatChain(node)
		local parts, n = {}, 0
		local last = node
		while node.k == "Binary" and node.op == ".." do
			n += 1
			parts[n] = compileExpr(node.left)
			last = node
			node = node.right
		end
		n += 1
		parts[n] = compileExpr(node)
		local fn
		if n <= 48 then
			fn = joinParts(parts, 1, n)
		else
			fn = function(r)
				local values, plain = table.create(n), true
				for i = 1, n do
					local value = parts[i](r)
					values[i] = value
					if plain then
						local kind = type(value)
						plain = kind == "string" or kind == "number"
					end
				end
				if plain then
					return concat(values, "", 1, n)
				end
				local joined = values[n]
				for i = n - 1, 1, -1 do
					joined = values[i] .. joined
				end
				return joined
			end
		end
		-- An error is reported on the line of the last part, as native Luau
		-- does. The inner closures of a long chain need no line of their own:
		-- the outermost marked closure on the stack names it.
		return mark(fn, last.line)
	end

	local function compileBinary(node)
		local op, left, right = node.op, node.left, node.right

		if op == "and" then
			local a, b = compileExpr(left), compileExpr(right)
			return function(r)
				return a(r) and b(r)
			end
		elseif op == "or" then
			local a, b = compileExpr(left), compileExpr(right)
			return function(r)
				return a(r) or b(r)
			end
		elseif op == ".." and right.k == "Binary" and right.op == ".." then
			return compileConcatChain(node)
		end

		-- One side is a call such as `fib(n - 1)` or `f(x)`: the operator closure
		-- makes the call itself, so the call uses one Luau stack frame less
		-- (deeper recursion) and one closure call less (faster).
		local callNode, callOnRight = nil, false
		if right.k == "Call" and #right.args >= 1 and #right.args <= 2 then
			callNode, callOnRight = right, true
		elseif left.k == "Call" and #left.args >= 1 and #left.args <= 2 then
			callNode = left
		end
		if callNode and (op == "+" or op == "-" or op == "*" or op == "/" or op == "..") then
			local other = compileExpr(if callOnRight then left else right)
			local fn = compileExpr(callNode.fn)
			local args = callNode.args
			if #args == 1 then
				local a1 = compileMulti(args[1])
				if callOnRight then
					if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f(a1(r)) end
					elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f(a1(r)) end
					elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f(a1(r)) end
					elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f(a1(r)) end
					elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f(a1(r)) end
					end
				end
				if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y + other(r) end
				elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y - other(r) end
				elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y * other(r) end
				elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y / other(r) end
				elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y .. other(r) end
				end
			end
			local a1, a2 = compileExpr(args[1]), compileMulti(args[2])
			if callOnRight then
				if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f(a1(r), a2(r)) end
				elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f(a1(r), a2(r)) end
				elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f(a1(r), a2(r)) end
				elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f(a1(r), a2(r)) end
				elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f(a1(r), a2(r)) end
				end
			end
			if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y + other(r) end
			elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y - other(r) end
			elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y * other(r) end
			elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y / other(r) end
			elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y .. other(r) end
			end
		end

		local s, t = localSlot(left), localSlot(right)
		local rightIsConst = right.k == "Const"
		if s and rightIsConst then
			local c = right.value
			if op == "+" then return function(r) return r[s] + c end
			elseif op == "-" then return function(r) return r[s] - c end
			elseif op == "*" then return function(r) return r[s] * c end
			elseif op == "/" then return function(r) return r[s] / c end
			elseif op == "//" then return function(r) return r[s] // c end
			elseif op == "%" then return function(r) return r[s] % c end
			elseif op == "^" then return function(r) return r[s] ^ c end
			elseif op == ".." then return function(r) return r[s] .. c end
			elseif op == "==" then return function(r) return r[s] == c end
			elseif op == "~=" then return function(r) return r[s] ~= c end
			elseif op == "<" then return function(r) return r[s] < c end
			elseif op == "<=" then return function(r) return r[s] <= c end
			elseif op == ">" then return function(r) return r[s] > c end
			elseif op == ">=" then return function(r) return r[s] >= c end
			end
		elseif s and t then
			if op == "+" then return function(r) return r[s] + r[t] end
			elseif op == "-" then return function(r) return r[s] - r[t] end
			elseif op == "*" then return function(r) return r[s] * r[t] end
			elseif op == "/" then return function(r) return r[s] / r[t] end
			elseif op == "//" then return function(r) return r[s] // r[t] end
			elseif op == "%" then return function(r) return r[s] % r[t] end
			elseif op == "^" then return function(r) return r[s] ^ r[t] end
			elseif op == ".." then return function(r) return r[s] .. r[t] end
			elseif op == "==" then return function(r) return r[s] == r[t] end
			elseif op == "~=" then return function(r) return r[s] ~= r[t] end
			elseif op == "<" then return function(r) return r[s] < r[t] end
			elseif op == "<=" then return function(r) return r[s] <= r[t] end
			elseif op == ">" then return function(r) return r[s] > r[t] end
			elseif op == ">=" then return function(r) return r[s] >= r[t] end
			end
		elseif s then
			local b = compileExpr(right)
			if op == "+" then return function(r) return r[s] + b(r) end
			elseif op == "-" then return function(r) return r[s] - b(r) end
			elseif op == "*" then return function(r) return r[s] * b(r) end
			elseif op == "/" then return function(r) return r[s] / b(r) end
			elseif op == "//" then return function(r) return r[s] // b(r) end
			elseif op == "%" then return function(r) return r[s] % b(r) end
			elseif op == "^" then return function(r) return r[s] ^ b(r) end
			elseif op == ".." then return function(r) return r[s] .. b(r) end
			elseif op == "==" then return function(r) return r[s] == b(r) end
			elseif op == "~=" then return function(r) return r[s] ~= b(r) end
			elseif op == "<" then return function(r) return r[s] < b(r) end
			elseif op == "<=" then return function(r) return r[s] <= b(r) end
			elseif op == ">" then return function(r) return r[s] > b(r) end
			elseif op == ">=" then return function(r) return r[s] >= b(r) end
			end
		end

		local a = compileExpr(left)
		if rightIsConst then
			local c = right.value
			if op == "+" then return function(r) return a(r) + c end
			elseif op == "-" then return function(r) return a(r) - c end
			elseif op == "*" then return function(r) return a(r) * c end
			elseif op == "/" then return function(r) return a(r) / c end
			elseif op == "//" then return function(r) return a(r) // c end
			elseif op == "%" then return function(r) return a(r) % c end
			elseif op == "^" then return function(r) return a(r) ^ c end
			elseif op == ".." then return function(r) return a(r) .. c end
			elseif op == "==" then return function(r) return a(r) == c end
			elseif op == "~=" then return function(r) return a(r) ~= c end
			elseif op == "<" then return function(r) return a(r) < c end
			elseif op == "<=" then return function(r) return a(r) <= c end
			elseif op == ">" then return function(r) return a(r) > c end
			elseif op == ">=" then return function(r) return a(r) >= c end
			end
		elseif t then
			if op == "+" then return function(r) return a(r) + r[t] end
			elseif op == "-" then return function(r) return a(r) - r[t] end
			elseif op == "*" then return function(r) return a(r) * r[t] end
			elseif op == "/" then return function(r) return a(r) / r[t] end
			elseif op == "//" then return function(r) return a(r) // r[t] end
			elseif op == "%" then return function(r) return a(r) % r[t] end
			elseif op == "^" then return function(r) return a(r) ^ r[t] end
			elseif op == ".." then return function(r) return a(r) .. r[t] end
			elseif op == "==" then return function(r) return a(r) == r[t] end
			elseif op == "~=" then return function(r) return a(r) ~= r[t] end
			elseif op == "<" then return function(r) return a(r) < r[t] end
			elseif op == "<=" then return function(r) return a(r) <= r[t] end
			elseif op == ">" then return function(r) return a(r) > r[t] end
			elseif op == ">=" then return function(r) return a(r) >= r[t] end
			end
		end

		local b = compileExpr(right)
		if op == "+" then return function(r) return a(r) + b(r) end
		elseif op == "-" then return function(r) return a(r) - b(r) end
		elseif op == "*" then return function(r) return a(r) * b(r) end
		elseif op == "/" then return function(r) return a(r) / b(r) end
		elseif op == "//" then return function(r) return a(r) // b(r) end
		elseif op == "%" then return function(r) return a(r) % b(r) end
		elseif op == "^" then return function(r) return a(r) ^ b(r) end
		elseif op == ".." then return function(r) return a(r) .. b(r) end
		elseif op == "==" then return function(r) return a(r) == b(r) end
		elseif op == "~=" then return function(r) return a(r) ~= b(r) end
		elseif op == "<" then return function(r) return a(r) < b(r) end
		elseif op == "<=" then return function(r) return a(r) <= b(r) end
		elseif op == ">" then return function(r) return a(r) > b(r) end
		elseif op == ">=" then return function(r) return a(r) >= b(r) end
		end
		error("unknown operator " .. tostring(op))
	end

	local function compileTable(node)
		local items = node.items
		local count = #items
		if count == 0 then
			return function()
				return {}
			end
		end

		local keys, constKeys, values = {}, {}, {}
		local allPositional, allConstKeys = true, true
		for i, item in items do
			local key = item.key
			if key then
				allPositional = false
				if key.k == "Const" and key.value ~= nil and key.value == key.value then
					constKeys[i] = key.value -- written directly, no closure call
				else
					allConstKeys = false
					keys[i] = compileExpr(key)
				end
			else
				allConstKeys = false
			end
			values[i] = if i == count and not key then compileMulti(item.value) else compileExpr(item.value)
		end
		local lastSpreads = not items[count].key and isMultiValue(items[count].value)

		-- Tables with keys start as a copy of an empty table that already has
		-- room for every item, as Luau's own constructor does. Besides saving
		-- the regrowing, that makes `pairs` and `next` visit the keys in the
		-- order they do in native Luau, which some scripts rely on.
		local template = nil
		if not allPositional and clone and clear then
			local arrayCount, hashCount, sequence = 0, 0, 0
			for i, item in items do
				if not item.key then
					arrayCount += 1
				else
					hashCount += 1
					if constKeys[i] == sequence + 1 then
						sequence += 1 -- { [1] = a, [2] = b } goes to the array part
					end
				end
			end
			if lastSpreads then
				arrayCount -= 1
			end
			if arrayCount == 0 and sequence > 0 then
				arrayCount, hashCount = sequence, hashCount - sequence
			end
			if hashCount <= 4096 then
				template = sizedTable(arrayCount, hashCount)
			end
		end

		if allConstKeys and template then
			return function(r)
				local t = clone(template)
				for i = 1, count do
					t[constKeys[i]] = values[i](r)
				end
				return t
			end
		end

		if allPositional and not lastSpreads then
			return function(r)
				local t = create(count)
				for i = 1, count do
					t[i] = values[i](r)
				end
				return t
			end
		end

		return function(r)
			local t = if template then clone(template) else {}
			local index = 0
			for i = 1, count do
				local constKey, key = constKeys[i], keys[i]
				if constKey ~= nil then
					t[constKey] = values[i](r)
				elseif key then
					t[key(r)] = values[i](r)
				elseif i == count and lastSpreads then
					local rest = pack(values[i](r))
					for j = 1, rest.n do
						t[index + j] = rest[j]
					end
				else
					index += 1
					t[index] = values[i](r)
				end
			end
			return t
		end
	end

	-- Returns a closure `f(r)` that evaluates `node`. For calls and `...` it
	-- may return several values; every other kind returns exactly one.
	local function compileExprRaw(node)
		local k = node.k

		if k == "Const" then
			local value = node.value
			return function()
				return value
			end
		elseif k == "LocalVar" then
			local slot = node.var.slot
			if node.var.captured then
				return function(r)
					return r[slot][1]
				end
			end
			return function(r)
				return r[slot]
			end
		elseif k == "Upvalue" then
			local index = node.index
			return function(r)
				return r[UPVALUES][index][1]
			end
		elseif k == "Global" then
			local name, ei = node.name, envIndex
			if FENV_NAMES[name] then
				return function(r)
					return adapt(name, r[UPVALUES][ei][name])
				end
			end
			return function(r)
				return r[UPVALUES][ei][name]
			end
		elseif k == "Index" then
			return compileIndex(node)
		elseif k == "Call" or k == "Method" then
			return compileCall(node)
		elseif k == "Vararg" then
			return function(r)
				return r[VARARGS][1]
			end
		elseif k == "Function" then
			return compileFunction(node)
		elseif k == "Paren" then
			local inner = node.inner
			if isMultiValue(inner) then
				local e = compileExpr(inner)
				return function(r)
					return (e(r)) -- parentheses keep only the first value
				end
			end
			return compileExpr(inner)
		elseif k == "Binary" then
			return compileBinary(node)
		elseif k == "Unary" then
			local e = compileExpr(node.operand)
			if node.op == "not" then
				return function(r)
					return not e(r)
				end
			elseif node.op == "-" then
				return function(r)
					return -e(r)
				end
			elseif node.op == "#" then
				return function(r)
					return #e(r)
				end
			end
			error("unknown operator " .. tostring(node.op))
		elseif k == "Table" then
			return compileTable(node)
		elseif k == "IfExpr" then
			local conds, values = {}, {}
			for i, cond in node.conds do
				conds[i] = compileExpr(cond)
				values[i] = compileExpr(node.values[i])
			end
			local elseValue = compileExpr(node.elseValue)
			local n = #conds
			if n == 1 then
				local cond, value = conds[1], values[1]
				return function(r)
					if cond(r) then
						return (value(r))
					end
					return (elseValue(r))
				end
			end
			return function(r)
				for i = 1, n do
					if conds[i](r) then
						return (values[i](r))
					end
				end
				return (elseValue(r))
			end
		elseif k == "Interpolated" then
			local strings, exprs = node.strings, {}
			for i, e in node.exprs do
				exprs[i] = compileExpr(e)
			end
			local n = #exprs
			if n == 1 then
				local before, e, after = strings[1], exprs[1], strings[2]
				return function(r)
					return before .. tostring((e(r))) .. after
				end
			end
			return function(r)
				local parts = { strings[1] }
				for i = 1, n do
					parts[2 * i] = tostring((exprs[i](r)))
					parts[2 * i + 1] = strings[i + 1]
				end
				return concat(parts)
			end
		end
		error("unknown expression " .. tostring(k))
	end

	compileExpr = function(node)
		return mark(compileExprRaw(node), node.line)
	end

	-- Like compileExpr, but `...` returns all of its values.
	compileMulti = function(node)
		if node.k == "Vararg" then
			return function(r)
				local va = r[VARARGS]
				return unpack(va, 1, va.n)
			end
		end
		return compileExpr(node)
	end

	----------------------------------------------------------------- statements

	-- Returns f(r, value) that declares a local (a fresh box if it is captured,
	-- so each loop iteration gets its own variable).
	local function localDeclarer(var)
		local slot = var.slot
		if var.captured then
			return function(r, value)
				r[slot] = { value }
			end
		end
		return function(r, value)
			r[slot] = value
		end
	end

	-- Returns f(r, value) that assigns to an existing local, upvalue or global.
	local function variableAssigner(target)
		if target.k == "LocalVar" then
			local slot = target.var.slot
			if target.var.captured then
				return function(r, value)
					r[slot][1] = value
				end
			end
			return function(r, value)
				r[slot] = value
			end
		elseif target.k == "Upvalue" then
			local index = target.index
			return function(r, value)
				r[UPVALUES][index][1] = value
			end
		end
		local name, ei = target.name, envIndex
		return function(r, value)
			r[UPVALUES][ei][name] = value
		end
	end

	local function compileLocal(node)
		local vars, exprs = node.vars, node.exprs
		if #vars == 1 and #exprs <= 1 then
			local slot, captured = vars[1].slot, vars[1].captured
			if #exprs == 0 then
				if captured then
					return function(r)
						r[slot] = {}
					end
				end
				return function(r)
					r[slot] = nil
				end
			end
			-- local x = f(a, b): make the call here, one stack frame less.
			local valueNode = exprs[1]
			if not captured and valueNode.k == "Call" and #valueNode.args <= 2 then
				local fn, args = compileExpr(valueNode.fn), valueNode.args
				if #args == 0 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						r[slot] = f()
					end, valueNode.line)
				elseif #args == 1 then
					local a1 = compileMulti(args[1])
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						r[slot] = f(a1(r))
					end, valueNode.line)
				end
				local a1, a2 = compileExpr(args[1]), compileMulti(args[2])
				return mark(function(r)
					local f = fn(r)
					CALLEE = f
					r[slot] = f(a1(r), a2(r))
				end, valueNode.line)
			end
			local e = compileExpr(valueNode)
			if captured then
				return function(r)
					r[slot] = { (e(r)) }
				end
			end
			local kind, a, b = simpleIndex(valueNode)
			if kind == 1 then
				return mark(function(r) r[slot] = r[a][r[b]] end, valueNode.line)
			elseif kind == 2 then
				return mark(function(r) r[slot] = r[a][b] end, valueNode.line)
			elseif kind == 3 then
				return mark(function(r) r[slot] = r[UPVALUES][a][1][r[b]] end, valueNode.line)
			end
			return function(r)
				r[slot] = e(r)
			end
		end

		-- local a, b = f() and local a, b = x, y with plain locals: store
		-- straight into the frame.
		local count = #vars
		local slots = plainSlots(vars)
		if slots and #exprs == 1 and isMultiValue(exprs[1]) then
			return mark(storeMulti(slots, compileMulti(exprs[1])), exprs[1].line)
		elseif slots and #exprs == count and count <= 6 and not isMultiValue(exprs[count]) then
			local each = {}
			for i, e in exprs do
				each[i] = compileExpr(e)
			end
			return storeEach(slots, each)
		end

		local list = compileList(exprs)
		if slots then
			return function(r)
				local values = list(r)
				for i = 1, count do
					r[slots[i]] = values[i]
				end
			end
		end
		local declarers = {}
		for i, var in vars do
			declarers[i] = localDeclarer(var)
		end
		return function(r)
			local values = list(r)
			for i = 1, count do
				declarers[i](r, values[i])
			end
		end
	end

	local function compileAssign(node)
		local targets, exprs = node.targets, node.exprs

		if #targets == 1 and #exprs == 1 then
			local target = targets[1]
			local value = compileExpr(exprs[1])
			if target.k == "Index" then
				local objSlot, keySlot = localSlot(target.obj), localSlot(target.key)
				if objSlot and target.key.k == "Const" then
					local key = target.key.value
					return function(r)
						r[objSlot][key] = value(r)
					end
				elseif objSlot and keySlot then
					return function(r)
						r[objSlot][r[keySlot]] = value(r)
					end
				elseif objSlot then
					local kind, a, b = simpleIndex(target.key)
					if kind == 1 then
						return function(r)
							r[objSlot][r[a][r[b]]] = value(r)
						end
					elseif kind == 2 then
						return function(r)
							r[objSlot][r[a][b]] = value(r)
						end
					elseif kind == 3 then
						return function(r)
							r[objSlot][r[UPVALUES][a][1][r[b]]] = value(r)
						end
					end
					local key = compileExpr(target.key)
					return function(r)
						r[objSlot][key(r)] = value(r)
					end
				end
				local obj = compileExpr(target.obj)
				if target.key.k == "Const" then
					local key = target.key.value
					return function(r)
						local o = obj(r)
						o[key] = value(r)
					end
				end
				local key = compileExpr(target.key)
				return function(r)
					local o, kk = obj(r), key(r)
					o[kk] = value(r)
				end
			elseif target.k == "LocalVar" and not target.var.captured then
				local slot = target.var.slot
				-- x = y + 1, s = s .. part: do the operator and the store in one closure.
				local valueNode = exprs[1]
				local leftSlot = valueNode.k == "Binary" and localSlot(valueNode.left)
				local op = valueNode.op
				if leftSlot and (op == "+" or op == "-" or op == "*" or op == "/" or op == "..") then
					if valueNode.right.k == "Const" then
						local c = valueNode.right.value
						if op == "+" then return mark(function(r) r[slot] = r[leftSlot] + c end, valueNode.line)
						elseif op == "-" then return mark(function(r) r[slot] = r[leftSlot] - c end, valueNode.line)
						elseif op == "*" then return mark(function(r) r[slot] = r[leftSlot] * c end, valueNode.line)
						elseif op == "/" then return mark(function(r) r[slot] = r[leftSlot] / c end, valueNode.line)
						end
						return mark(function(r) r[slot] = r[leftSlot] .. c end, valueNode.line)
					end
					local b = compileExpr(valueNode.right)
					if op == "+" then return mark(function(r) r[slot] = r[leftSlot] + b(r) end, valueNode.line)
					elseif op == "-" then return mark(function(r) r[slot] = r[leftSlot] - b(r) end, valueNode.line)
					elseif op == "*" then return mark(function(r) r[slot] = r[leftSlot] * b(r) end, valueNode.line)
					elseif op == "/" then return mark(function(r) r[slot] = r[leftSlot] / b(r) end, valueNode.line)
					end
					return mark(function(r) r[slot] = r[leftSlot] .. b(r) end, valueNode.line)
				end
				local kind, a, b = simpleIndex(valueNode)
				if kind == 1 then
					return mark(function(r) r[slot] = r[a][r[b]] end, valueNode.line)
				elseif kind == 2 then
					return mark(function(r) r[slot] = r[a][b] end, valueNode.line)
				elseif kind == 3 then
					return mark(function(r) r[slot] = r[UPVALUES][a][1][r[b]] end, valueNode.line)
				end
				return function(r)
					r[slot] = value(r)
				end
			elseif target.k == "Global" then
				local name, ei = target.name, envIndex
				return function(r)
					r[UPVALUES][ei][name] = value(r)
				end
			end
			local assign = variableAssigner(target)
			return function(r)
				assign(r, (value(r)))
			end
		end

		-- a, t[i] = x, y: work out the targets, then the values, then assign.
		local count = #targets

		-- a, b = f() and a, b = x, y with plain locals: store straight into
		-- the frame.
		local slots = {}
		for i, target in targets do
			local slot = localSlot(target)
			if slot == nil or table.find(slots, slot) then
				slots = nil
				break
			end
			slots[i] = slot
		end
		if slots and #exprs == 1 and isMultiValue(exprs[1]) then
			return mark(storeMulti(slots, compileMulti(exprs[1])), exprs[1].line)
		elseif slots and #exprs == count and count <= 6 and not isMultiValue(exprs[count]) then
			local each = {}
			for i, e in exprs do
				each[i] = compileExpr(e)
			end
			return storeEach(slots, each)
		end

		local objs, keys, assigners = {}, {}, {}
		local anyIndex = false
		for i, target in targets do
			if target.k == "Index" then
				anyIndex = true
				objs[i] = compileExpr(target.obj)
				keys[i] = compileExpr(target.key)
			else
				assigners[i] = variableAssigner(target)
			end
		end
		local list = compileList(exprs)
		if slots then
			return function(r)
				local values = list(r)
				for i = 1, count do
					r[slots[i]] = values[i]
				end
			end
		elseif not anyIndex then
			return function(r)
				local values = list(r)
				for i = 1, count do
					assigners[i](r, values[i])
				end
			end
		end
		return function(r)
			local objValues, keyValues = {}, {}
			for i = 1, count do
				if objs[i] then
					objValues[i] = objs[i](r)
					keyValues[i] = keys[i](r)
				end
			end
			local values = list(r)
			for i = 1, count do
				if objs[i] then
					objValues[i][keyValues[i]] = values[i]
				else
					assigners[i](r, values[i])
				end
			end
		end
	end

	local function compileCompoundAssign(node)
		local target, op = node.target, node.op
		local value = compileExpr(node.value)
		local arithmetic = ARITHMETIC[op]

		if target.k == "Index" then
			local obj, key = compileExpr(target.obj), compileExpr(target.key)
			return function(r)
				local o, kk = obj(r), key(r)
				o[kk] = arithmetic(o[kk], value(r))
			end
		elseif target.k == "LocalVar" and not target.var.captured then
			local slot = target.var.slot
			if op == "+" then
				return function(r)
					r[slot] += value(r)
				end
			elseif op == "-" then
				return function(r)
					r[slot] -= value(r)
				end
			elseif op == ".." then
				return function(r)
					r[slot] ..= value(r)
				end
			end
			return function(r)
				r[slot] = arithmetic(r[slot], value(r))
			end
		end

		local get = compileExpr(target)
		local set = variableAssigner(target)
		return function(r)
			set(r, arithmetic(get(r), value(r)))
		end
	end

	local function compileNumericFor(node)
		local start, limit = compileExpr(node.start), compileExpr(node.limit)
		local step = node.step and compileExpr(node.step)
		local body = compileBlock(node.body)
		local slot, captured = node.var.slot, node.var.captured

		local function bounds(r)
			local a0, b0, c0 = start(r), limit(r), 1
			if step then
				c0 = step(r)
			end
			local a, b, c = tonumber(a0), tonumber(b0), tonumber(c0)
			if not a then
				error("invalid 'for' initial value (number expected, got " .. typeof(a0) .. ")")
			elseif not b then
				error("invalid 'for' limit (number expected, got " .. typeof(b0) .. ")")
			elseif not c then
				error("invalid 'for' step (number expected, got " .. typeof(c0) .. ")")
			end
			return a, b, c
		end

		if captured then
			return function(r)
				local a, b, c = bounds(r)
				for i = a, b, c do
					r[slot] = { i }
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		end
		return function(r)
			local a, b, c = bounds(r)
			for i = a, b, c do
				r[slot] = i
				local signal = body(r)
				if signal and signal ~= CONTINUE then
					if signal == BREAK then
						break
					end
					return signal
				end
			end
			return nil
		end
	end

	local function compileGenericFor(node)
		local exprs, vars = node.exprs, node.vars
		local body = compileBlock(node.body)

		local first3
		if #exprs == 1 then
			first3 = compileMulti(exprs[1]) -- e.g. pairs(t): returns f, s, c directly
		else
			local list = compileList(exprs)
			first3 = function(r)
				local values = list(r)
				return values[1], values[2], values[3] -- (list's count is dropped)
			end
		end

		local count = #vars
		local anyCaptured = false
		for _, var in vars do
			anyCaptured = anyCaptured or var.captured
		end

		if count <= 2 and not anyCaptured then
			local slot1 = vars[1].slot
			local slot2 = vars[2] and vars[2].slot or slot1
			return function(r)
				for a, b in getIterator(first3(r)) do
					r[slot2] = b
					r[slot1] = a -- written last, so slot1 wins if there is only one variable
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		end

		local declarers = {}
		for i, var in vars do
			declarers[i] = localDeclarer(var)
		end
		return function(r)
			local f, s, control = getIterator(first3(r))
			while true do
				CALLEE = f
				local values = pack(f(s, control))
				local firstValue = values[1]
				if firstValue == nil then
					break
				end
				control = firstValue
				for i = 1, count do
					declarers[i](r, values[i])
				end
				local signal = body(r)
				if signal and signal ~= CONTINUE then
					if signal == BREAK then
						break
					end
					return signal
				end
			end
			return nil
		end
	end

	local function compileReturn(node)
		local exprs = node.exprs
		if #exprs == 0 then
			return function(r)
				r[RESULT] = NO_VALUES
				return RETURN_MANY
			end
		elseif #exprs == 1 and not isMultiValue(exprs[1]) then
			local e = compileExpr(exprs[1])
			return function(r)
				r[RESULT] = e(r)
				return RETURN_ONE
			end
		elseif #exprs == 1 then
			local e = compileMulti(exprs[1])
			return function(r)
				r[RESULT] = pack(e(r))
				return RETURN_MANY
			end
		end
		local list = compileList(exprs)
		return function(r)
			local values, count = list(r)
			values.n = count
			r[RESULT] = values
			return RETURN_MANY
		end
	end

	-- `if <cond> then return thenFn(r) else return elseFn(r) end` (elseFn may
	-- be nil). Comparing a plain local with a constant, or testing a plain
	-- local, happens in the same closure instead of in one of its own.
	local function compileIf(condNode, thenFn, elseFn)
		local s = localSlot(condNode)
		if s then
			if elseFn then
				return function(r) if r[s] then return thenFn(r) end return elseFn(r) end
			end
			return function(r) if r[s] then return thenFn(r) end return end
		end
		s = condNode.k == "Binary" and condNode.right.k == "Const" and localSlot(condNode.left)
		if s then
			local op, c = condNode.op, condNode.right.value
			local fn
			if elseFn then
				if op == "<=" then fn = function(r) if r[s] <= c then return thenFn(r) end return elseFn(r) end
				elseif op == "<" then fn = function(r) if r[s] < c then return thenFn(r) end return elseFn(r) end
				elseif op == ">=" then fn = function(r) if r[s] >= c then return thenFn(r) end return elseFn(r) end
				elseif op == ">" then fn = function(r) if r[s] > c then return thenFn(r) end return elseFn(r) end
				elseif op == "==" then fn = function(r) if r[s] == c then return thenFn(r) end return elseFn(r) end
				elseif op == "~=" then fn = function(r) if r[s] ~= c then return thenFn(r) end return elseFn(r) end
				end
			else
				if op == "<=" then fn = function(r) if r[s] <= c then return thenFn(r) end return end
				elseif op == "<" then fn = function(r) if r[s] < c then return thenFn(r) end return end
				elseif op == ">=" then fn = function(r) if r[s] >= c then return thenFn(r) end return end
				elseif op == ">" then fn = function(r) if r[s] > c then return thenFn(r) end return end
				elseif op == "==" then fn = function(r) if r[s] == c then return thenFn(r) end return end
				elseif op == "~=" then fn = function(r) if r[s] ~= c then return thenFn(r) end return end
				end
			end
			if fn then
				return mark(fn, condNode.line)
			end
		end
		local cond = compileExpr(condNode)
		if elseFn then
			return function(r)
				if cond(r) then
					return thenFn(r)
				end
				return elseFn(r)
			end
		end
		return function(r)
			if cond(r) then
				return thenFn(r)
			end
			return
		end
	end

	-- Decision trees. In
	--     if op <= 40 then if op <= 20 then A else B end elseif op <= 60 then C else D end
	-- every condition compares the same plain local with a constant and
	-- nothing runs between the tests, so the branch reached depends only on
	-- that local's value. Such a tree becomes one closure that walks the tree
	-- for a value the first time and remembers the branch, so later runs
	-- cost one table lookup however deep the tree is.
	local DECISION_OPS = { ["<="] = 1, ["<"] = 2, [">="] = 3, [">"] = 4, ["=="] = 5, ["~="] = 6 }
	local DECISION_MEMORY = 512 -- values remembered per tree

	local function decisionSlot(ifNode)
		local first = ifNode.conds[1]
		return first.k == "Binary" and DECISION_OPS[first.op] and first.right.k == "Const" and localSlot(first.left) or nil
	end

	-- Returns a tree node for `ifNode`, or nil if a condition does not fit.
	-- `compileBranch` compiles the blocks at the leaves. `counter[1]` counts
	-- the conditions.
	local function decisionNode(ifNode, s, compileBranch, counter)
		local n = #ifNode.conds
		for _, cond in ifNode.conds do
			local op = cond.k == "Binary" and DECISION_OPS[cond.op]
			if not op or cond.right.k ~= "Const" or localSlot(cond.left) ~= s then
				return nil
			elseif op <= 4 and type(cond.right.value) ~= "number" then
				return nil
			end
		end
		local function branch(nodes)
			if nodes == nil then
				return function()
					return
				end
			elseif #nodes == 1 and nodes[1].k == "If" then
				local inner = decisionNode(nodes[1], s, compileBranch, counter)
				if inner then
					return inner
				end
			end
			return compileBranch(nodes)
		end
		local node = { n = n, ops = create(n), consts = create(n), branches = create(n), line = ifNode.line }
		for i, cond in ifNode.conds do
			node.ops[i] = DECISION_OPS[cond.op]
			node.consts[i] = cond.right.value
			node.branches[i] = branch(ifNode.blocks[i])
		end
		node.elseBranch = branch(ifNode.elseBlock)
		counter[1] += n
		return node
	end

	-- Walks the tree for value `v` and returns the leaf closure.
	local function decide(node, v)
		while true do
			local ops, consts = node.ops, node.consts
			local nextNode = node.elseBranch
			for i = 1, node.n do
				local op, c = ops[i], consts[i]
				local hit
				if op == 1 then
					hit = v <= c
				elseif op == 2 then
					hit = v < c
				elseif op == 3 then
					hit = v >= c
				elseif op == 4 then
					hit = v > c
				elseif op == 5 then
					hit = v == c
				else
					hit = v ~= c
				end
				if hit then
					nextNode = node.branches[i]
					break
				end
			end
			if type(nextNode) == "function" then
				return nextNode
			end
			node = nextNode
		end
	end

	-- Returns the closure for a decision tree rooted at `ifNode`, or nil if
	-- it is not one (or has fewer than two conditions).
	local function compileDecision(ifNode, compileBranch)
		local s = decisionSlot(ifNode)
		if not s then
			return nil
		end
		-- Cheap check before compiling anything: two conditions at least.
		if #ifNode.conds < 2 then
			local function nested(nodes)
				return nodes ~= nil and #nodes == 1 and nodes[1].k == "If" and decisionSlot(nodes[1]) == s
			end
			if not nested(ifNode.blocks[1]) and not nested(ifNode.elseBlock) then
				return nil
			end
		end
		local counter = { 0 }
		local root = decisionNode(ifNode, s, compileBranch, counter)
		if not root then
			return nil
		end
		local memory, remembered = {}, 0
		return mark(function(r)
			local v = r[s]
			local leaf = memory[v]
			if leaf == nil then
				leaf = decide(root, v)
				local kind = type(v)
				if (kind == "number" and v == v or kind == "string") and remembered < DECISION_MEMORY then
					remembered += 1
					memory[v] = leaf
				end
			end
			return leaf(r)
		end, ifNode.line)
	end

	-- Every statement closure returns nil, or one of the signals above.
	-- If `nodes` is exactly `return <one expression>`, returns RETURN_ONE or
	-- RETURN_MANY and a closure for that expression; otherwise nil.
	local function branchReturn(nodes)
		if nodes == nil or #nodes ~= 1 or nodes[1].k ~= "Return" or #nodes[1].exprs ~= 1 then
			return nil
		end
		local e = nodes[1].exprs[1]
		if isMultiValue(e) then
			return RETURN_MANY, mark(compileMulti(e), nodes[1].line)
		end
		return RETURN_ONE, mark(compileExpr(e), nodes[1].line)
	end

	local function compileStatementRaw(node)
		local k = node.k
		if k == "Local" then
			return compileLocal(node)
		elseif k == "LocalFunction" then
			local slot, captured = node.var.slot, node.var.captured
			local make = compileFunction(node.func)
			if captured then
				return function(r)
					local box = {}
					r[slot] = box -- the box exists first, so the function can see itself
					box[1] = make(r)
				end
			end
			return function(r)
				r[slot] = make(r)
			end
		elseif k == "Assign" then
			return compileAssign(node)
		elseif k == "CompoundAssign" then
			return compileCompoundAssign(node)
		elseif k == "CallStatement" then
			-- f(a, b) and o:m(a, b) as statements: make the call here, one stack
			-- frame less. (A statement closure must return nil, so it cannot
			-- simply be the call closure.)
			local callNode = node.call
			local args = callNode.args
			if #args <= 2 then
				local a1, a2
				if #args == 1 then
					a1 = compileMulti(args[1])
				elseif #args == 2 then
					a1, a2 = compileExpr(args[1]), compileMulti(args[2])
				end
				if callNode.k == "Method" and not allSimple(args) then
					local call = compileExpr(callNode)
					return function(r)
						call(r)
					end
				elseif callNode.k == "Method" then
					local obj, name = compileExpr(callNode.obj), callNode.name
					if #args == 0 then
						return mark(function(r)
							local o = obj(r)
							local f = o[name]
							CALLEE = f
							f(o)
						end, callNode.line)
					elseif #args == 1 then
						return mark(function(r)
							local o = obj(r)
							local f = o[name]
							CALLEE = f
							f(o, a1(r))
						end, callNode.line)
					end
					return mark(function(r)
						local o = obj(r)
						local f = o[name]
						CALLEE = f
						f(o, a1(r), a2(r))
					end, callNode.line)
				end
				local fn = compileExpr(callNode.fn)
				if #args == 0 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						f()
					end, callNode.line)
				elseif #args == 1 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						f(a1(r))
					end, callNode.line)
				end
				return mark(function(r)
					local f = fn(r)
					CALLEE = f
					f(a1(r), a2(r))
				end, callNode.line)
			end
			local call = compileExpr(callNode)
			return function(r)
				call(r)
			end
		elseif k == "Do" then
			return compileBlock(node.body)
		elseif k == "While" then
			local cond, body = compileExpr(node.cond), compileBlock(node.body)
			local condSlot = localSlot(node.cond)
			if node.cond.k == "Const" and node.cond.value then -- while true do
				return function(r)
					while true do
						local signal = body(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			elseif condSlot then
				return function(r)
					while r[condSlot] do
						local signal = body(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			end
			return function(r)
				while cond(r) do
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		elseif k == "Repeat" then
			local body, cond = compileBlock(node.body), compileExpr(node.cond)
			return function(r)
				repeat
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				until cond(r)
				return nil
			end
		elseif k == "If" then
			-- A lone `if c then return x [else return y] end` keeps its own
			-- path below (it saves a stack frame for recursive calls).
			local simple = #node.conds == 1 and (branchReturn(node.blocks[1]) or branchReturn(node.elseBlock))
			if not simple then
				local decision = compileDecision(node, compileBlock)
				if decision then
					return decision
				end
			end
			local conds, blocks = {}, {}
			for i, cond in node.conds do
				conds[i] = compileExpr(cond)
				blocks[i] = compileBlock(node.blocks[i])
			end
			local elseBlock = node.elseBlock and compileBlock(node.elseBlock)
			if #conds == 1 then
				local cond, thenBlock = conds[1], blocks[1]
				-- A branch that is just `return <one expression>` is evaluated
				-- here, so a recursive call in it uses one stack frame less.
				local thenKind, thenValue = branchReturn(node.blocks[1])
				local elseKind, elseValue = branchReturn(node.elseBlock)
				if thenKind or elseKind then
					return function(r)
						if cond(r) then
							if thenKind == RETURN_ONE then
								r[RESULT] = thenValue(r)
								return RETURN_ONE
							elseif thenKind == RETURN_MANY then
								r[RESULT] = pack(thenValue(r))
								return RETURN_MANY
							end
							return thenBlock(r)
						end
						if elseKind == RETURN_ONE then
							r[RESULT] = elseValue(r)
							return RETURN_ONE
						elseif elseKind == RETURN_MANY then
							r[RESULT] = pack(elseValue(r))
							return RETURN_MANY
						elseif elseBlock then
							return elseBlock(r)
						end
						return nil
					end
				end
				return compileIf(node.conds[1], thenBlock, elseBlock)
			end
			local n = #conds
			return function(r)
				for i = 1, n do
					if conds[i](r) then
						return blocks[i](r)
					end
				end
				if elseBlock then
					return elseBlock(r)
				end
				return nil
			end
		elseif k == "NumericFor" then
			return compileNumericFor(node)
		elseif k == "GenericFor" then
			return compileGenericFor(node)
		elseif k == "Return" then
			return compileReturn(node)
		elseif k == "Break" then
			return function()
				return BREAK
			end
		elseif k == "Continue" then
			return function()
				return CONTINUE
			end
		end
		error("unknown statement " .. tostring(k))
	end

	local function compileStatement(node)
		return mark(compileStatementRaw(node), node.line)
	end

	compileBlock = function(nodes)
		local count = #nodes
		local last = nodes[count]
		-- A block ending in `return <one expression>` evaluates that expression
		-- itself instead of calling a separate return closure. Recursive
		-- calls such as `return f(n - 1)` then use one Luau stack frame less,
		-- so scripts can recurse deeper.
		if count >= 2 and last.k == "Return" and #last.exprs == 1 then
			local list = {}
			for i = 1, count - 1 do
				list[i] = compileStatement(nodes[i])
			end
			local tailNode = last.exprs[1]
			local many = isMultiValue(tailNode)
			local tail = if many then compileMulti(tailNode) else compileExpr(tailNode)
			local n = count - 1
			if n == 1 then
				local first = list[1]
				if many then
					return mark(function(r)
						local signal = first(r)
						if signal then
							return signal
						end
						r[RESULT] = pack(tail(r))
						return RETURN_MANY
					end, last.line)
				end
				return mark(function(r)
					local signal = first(r)
					if signal then
						return signal
					end
					r[RESULT] = tail(r)
					return RETURN_ONE
				end, last.line)
			end
			if many then
				return mark(function(r)
					for i = 1, n do
						local signal = list[i](r)
						if signal then
							return signal
						end
					end
					r[RESULT] = pack(tail(r))
					return RETURN_MANY
				end, last.line)
			end
			return mark(function(r)
				for i = 1, n do
					local signal = list[i](r)
					if signal then
						return signal
					end
				end
				r[RESULT] = tail(r)
				return RETURN_ONE
			end, last.line)
		end

		local list = {}
		for i, node in nodes do
			list[i] = compileStatement(node)
		end
		local n = #list
		if n == 0 then
			return function()
				return nil
			end
		elseif n == 1 then
			return list[1]
		elseif n == 2 then
			local first, second = list[1], list[2]
			return function(r)
				local signal = first(r)
				if signal then
					return signal
				end
				return second(r)
			end
		end
		return function(r)
			for i = 1, n do
				local signal = list[i](r)
				if signal then
					return signal
				end
			end
			return nil
		end
	end

	-- `return a, b, c` as a closure that returns the values themselves.
	local function compileReturnValues(node)
		local exprs = node.exprs
		local n = #exprs
		if n > 6 then
			local list = compileList(exprs)
			return function(r)
				local values, count = list(r)
				return unpack(values, 1, count)
			end
		end
		local items = {}
		for i, e in exprs do
			items[i] = if i == n then compileMulti(e) else compileExpr(e)
		end
		local e1, e2, e3, e4, e5, e6 = unpack(items, 1, 6)
		if n == 0 then
			return function()
				return
			end
		elseif n == 1 then
			return e1
		elseif n == 2 then
			return function(r)
				return e1(r), e2(r)
			end
		elseif n == 3 then
			return function(r)
				return e1(r), e2(r), e3(r)
			end
		elseif n == 4 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r)
			end
		elseif n == 5 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r), e5(r)
			end
		elseif n == 6 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r), e5(r), e6(r)
			end
		end
		return nil
	end

	-- Compiles a block that is the last thing its function does (the
	-- function's final statement, or a branch of a final `if`). Unlike a
	-- statement closure, the result returns the function's return values
	-- directly, so `if a then return x, y else return z end` at the end of a
	-- function builds no table of results.
	local compileTail
	compileTail = function(nodes)
		local count = #nodes
		local last = nodes[count]
		local final
		if last and last.k == "Return" then
			final = mark(compileReturnValues(last), last.line)
		elseif last and last.k == "If" then
			final = compileDecision(last, compileTail)
		end
		if final then
			-- done
		elseif last and last.k == "If" then
			local elseTail = last.elseBlock and compileTail(last.elseBlock)
			if #last.conds == 1 then
				final = compileIf(last.conds[1], compileTail(last.blocks[1]), elseTail)
			else
				local conds, tails = {}, {}
				for i, cond in last.conds do
					conds[i] = compileExpr(cond)
					tails[i] = compileTail(last.blocks[i])
				end
				local n = #conds
				final = function(r)
					for i = 1, n do
						if conds[i](r) then
							return tails[i](r)
						end
					end
					if elseTail then
						return elseTail(r)
					end
					return
				end
			end
		elseif last and last.k == "Do" then
			final = compileTail(last.body)
		end

		local n = if final then count - 1 else count
		if n == 0 then
			return final or function()
				return
			end
		end
		local list = {}
		for i = 1, n do
			list[i] = compileStatement(nodes[i])
		end
		if n == 1 and final then
			local first = list[1]
			return function(r)
				local signal = first(r)
				if signal == RETURN_ONE then
					return r[RESULT]
				elseif signal == RETURN_MANY then
					local values = r[RESULT]
					return unpack(values, 1, values.n)
				end
				return final(r)
			end
		end
		return function(r)
			for i = 1, n do
				local signal = list[i](r)
				if signal == RETURN_ONE then
					return r[RESULT]
				elseif signal == RETURN_MANY then
					local values = r[RESULT]
					return unpack(values, 1, values.n)
				end
			end
			if final then
				return final(r)
			end
			return
		end
	end

	-- Returns make(parentFrame), which creates the real Luau function. Each
	-- call of that function gets a fresh frame table `r`.
	compileFunction = function(proto)
		local upvalueCount = #proto.upvals
		local parentEnvIndex = envIndex
		local myEnvIndex = upvalueCount + 1
		envIndex = myEnvIndex
		-- The body's statements run straight from the function's own frame
		-- (not through a block closure), and a final `return <expression>`
		-- is returned directly. A script call then takes two Luau stack frames:
		-- the closure making the call and this function.
		-- Likewise a final `if c then return a else return b end`.
		local statements, statementCount, tail = {}, #proto.body, nil
		local tailCond, thenValue, elseValue
		local last = proto.body[statementCount]
		if last and last.k == "Return" and #last.exprs == 1 then
			statementCount -= 1
			tail = mark(compileMulti(last.exprs[1]), last.line)
		elseif last and last.k == "If" and #last.conds == 1 and branchReturn(last.blocks[1]) and branchReturn(last.elseBlock) then
			statementCount -= 1
			tailCond = compileExpr(last.conds[1])
			thenValue = select(2, branchReturn(last.blocks[1]))
			elseValue = select(2, branchReturn(last.elseBlock))
		elseif last and (last.k == "Return" or last.k == "If" or last.k == "Do") then
			-- Any other final return or `if`: see compileTail.
			statementCount -= 1
			tail = compileTail({ last })
		end
		for i = 1, statementCount do
			statements[i] = compileStatement(proto.body[i])
		end
		envIndex = parentEnvIndex
		local paramCount = #proto.params
		local isVararg = proto.isVararg
		-- What debug.info reports: `function a.b:c()` is named "c", the main chunk "".
		local shortName = if proto.name == nil or proto.name == "main chunk" then "" else match(proto.name, "[^.:]*$")
		local definedLine = if proto.line and proto.line > 0 then proto.line else 1

		local capturedParams = {}
		for _, var in proto.params do
			if var.captured then
				capturedParams[#capturedParams + 1] = var.slot
			end
		end
		local capturedCount = #capturedParams

		local fromParentLocal, sourceIndex = {}, {}
		for i, desc in proto.upvals do
			fromParentLocal[i] = desc.fromParentLocal
			sourceIndex[i] = desc.index
		end

		return function(parent)
			-- Collect the boxes this function shares with its parent.
			local upvalues = create(myEnvIndex)
			for i = 1, upvalueCount do
				if fromParentLocal[i] then
					upvalues[i] = parent[sourceIndex[i]]
				else
					upvalues[i] = parent[UPVALUES][sourceIndex[i]]
				end
			end
			-- A new function starts with the environment of the function
			-- that created it.
			upvalues[myEnvIndex] = parent[UPVALUES][parentEnvIndex]

			local function run(...)
				-- Arguments land straight in their slots (4, 5, ...). Any
				-- extra ones sit in later slots, which every local overwrites
				-- when it is declared.
				local varargs = if isVararg then pack(select(paramCount + 1, ...)) else false
				local r = { upvalues, varargs, false, ... }
				for i = 1, capturedCount do
					local slot = capturedParams[i]
					r[slot] = { r[slot] }
				end

				for i = 1, statementCount do
					local signal = statements[i](r)
					if signal == RETURN_ONE then
						return r[RESULT]
					elseif signal == RETURN_MANY then
						local values = r[RESULT]
						return unpack(values, 1, values.n)
					end
				end
				if tail then
					return tail(r)
				elseif tailCond then
					if tailCond(r) then
						return thenValue(r)
					end
					return elseValue(r)
				end
				return
			end

			local function entry(...)
				-- Called from inside the script: run directly (the body is repeated
				-- here, not called, to save a Luau stack frame per script call and
				-- so allow deeper recursion). Called from anywhere else: run under
				-- xpcall so errors name script lines.
				if CALLEE == entry or SITES[info(2, "f")] ~= nil then
					CALLEE = nil
					-- Arguments land straight in their slots (4, 5, ...). Any
					-- extra ones sit in later slots, which every local overwrites
					-- when it is declared.
					local varargs = if isVararg then pack(select(paramCount + 1, ...)) else false
					local r = { upvalues, varargs, false, ... }
					for i = 1, capturedCount do
						local slot = capturedParams[i]
						r[slot] = { r[slot] }
					end

					for i = 1, statementCount do
						local signal = statements[i](r)
						if signal == RETURN_ONE then
							return r[RESULT]
						elseif signal == RETURN_MANY then
							local values = r[RESULT]
							return unpack(values, 1, values.n)
						end
					end
					if tail then
						return tail(r)
					elseif tailCond then
						if tailCond(r) then
							return thenValue(r)
						end
						return elseValue(r)
					end
					return
				end
				if (...) == INFO_SENTINEL then -- debug.info / debug.traceback asking about this function
					return shortName, definedLine, paramCount, isVararg, chunkName
				end
				if (...) == ENV_SENTINEL then -- getfenv/setfenv on this function
					local _, newEnv = ...
					if newEnv ~= nil then
						upvalues[myEnvIndex] = adoptEnvironment(newEnv)
					end
					return upvalues[myEnvIndex]
				end
				return protect(run, ...)
			end

			if ENTRY_LINE == nil then
				ENTRY_LINE, RUN_LINE = info(entry, "l"), info(run, "l")
			end
			return entry
		end
	end

	return compileFunction
end

--------------------------------------------------------------------------------
-- 4. Default environment
--------------------------------------------------------------------------------

-- Globals a script sees when no environment is passed. Roblox-only names are
-- simply nil when this runs outside Roblox.
local DEFAULT_GLOBALS = {
	-- Luau standard library
	assert = assert, error = error, getmetatable = getmetatable, ipairs = ipairs,
	next = next, pairs = pairs, pcall = pcall, print = print, rawequal = rawequal,
	rawget = rawget, rawlen = rawlen, rawset = rawset, select = select,
	setmetatable = setmetatable, tonumber = tonumber, tostring = tostring,
	type = type, typeof = typeof, unpack = unpack, xpcall = xpcall,
	newproxy = newproxy, gcinfo = gcinfo, _VERSION = _VERSION,
	bit32 = bit32, buffer = buffer, coroutine = coroutine, debug = debug,
	math = math, os = os, string = string, table = table, utf8 = utf8, vector = vector,

	-- Roblox
	game = game, workspace = workspace, Game = Game, Workspace = Workspace,
	plugin = plugin, shared = shared, _G = _G, Enum = Enum, task = task,
	require = require, warn = warn, tick = tick, time = time, elapsedTime = elapsedTime,
	wait = wait, delay = delay, spawn = spawn, settings = settings, UserSettings = UserSettings,
	DebuggerManager = DebuggerManager, PluginManager = PluginManager, stats = stats,
	Instance = Instance, Vector2 = Vector2, Vector2int16 = Vector2int16,
	Vector3 = Vector3, Vector3int16 = Vector3int16, CFrame = CFrame, Color3 = Color3,
	ColorSequence = ColorSequence, ColorSequenceKeypoint = ColorSequenceKeypoint,
	NumberRange = NumberRange, NumberSequence = NumberSequence,
	NumberSequenceKeypoint = NumberSequenceKeypoint, UDim = UDim, UDim2 = UDim2,
	Rect = Rect, Region3 = Region3, Region3int16 = Region3int16, Ray = Ray,
	BrickColor = BrickColor, TweenInfo = TweenInfo, PhysicalProperties = PhysicalProperties,
	Random = Random, DateTime = DateTime, Faces = Faces, Axes = Axes,
	RaycastParams = RaycastParams, OverlapParams = OverlapParams, Font = Font,
	PathWaypoint = PathWaypoint, CatalogSearchParams = CatalogSearchParams,
	SharedTable = SharedTable, Content = Content, FloatCurveKey = FloatCurveKey,
	RotationCurveKey = RotationCurveKey, Path2DControlPoint = Path2DControlPoint,
	SecurityCapabilities = SecurityCapabilities,

	-- Script-aware stand-ins with no access to host environments.
	getfenv = getfenvStandIn(nil),
	setfenv = setfenvStandIn(nil),
}
-- Every script loaded without an environment reads through this one table,
-- so it is frozen and hidden: otherwise one script could replace `print`
-- (or the stand-ins) for every script loaded after it.
table.freeze(DEFAULT_GLOBALS)

local function newDefaultEnvironment()
	return setmetatable({}, { __index = DEFAULT_GLOBALS, __metatable = "The metatable is locked" })
end

--#if FULL (tools/build.luau leaves everything up to the matching --#end out of LumenLite.luau)
--------------------------------------------------------------------------------
-- 5. Bytecode: save a compiled script as a string, and read it back
--------------------------------------------------------------------------------
--[[
	The bytecode stores the syntax tree after the parser has resolved every
	name, so loading it skips the lexer and parser entirely and goes straight
	to building closures.

	Layout (every integer is an unsigned LEB128 varint):
	  "\27LSB"  version
	  string count, then each string as its length followed by its bytes
	  the main function node

	A node is its kind number from NODE_KINDS followed by its fields, in the
	order listed there. Kind number 0 means "no node".
]]

local BYTECODE_SIGNATURE = "\27LSB"
local BYTECODE_VERSION = 3 -- 2: lines and chunk name for runtime errors; 3: operator lines

-- Every node kind and its fields, as "name:type". The types are:
--   node, node?, nodes, nodes?, blocks (a list of node lists), var, vars,
--   uint, line (a uint where 0 means none), bool, string, string?, strings,
--   const, upvals, items
local NODE_KINDS = {
	-- expressions
	{ "Const", "value:const" },
	{ "LocalVar", "var:var" },
	{ "Upvalue", "index:uint" },
	{ "Global", "name:string" },
	{ "Index", "line:line obj:node key:node" },
	{ "Call", "line:line fn:node args:nodes" },
	{ "Method", "line:line obj:node name:string args:nodes" },
	{ "Vararg", "" },
	{ "Function", "params:vars isVararg:bool body:nodes upvals:upvals name:string? source:string?" },
	{ "Paren", "inner:node" },
	{ "Binary", "line:line op:string left:node right:node" },
	{ "Unary", "line:line op:string operand:node" },
	{ "Table", "items:items" },
	{ "IfExpr", "conds:nodes values:nodes elseValue:node" },
	{ "Interpolated", "strings:strings exprs:nodes" },
	-- statements
	{ "Local", "line:line vars:vars exprs:nodes" },
	{ "LocalFunction", "line:line var:var func:node" },
	{ "Assign", "line:line targets:nodes exprs:nodes" },
	{ "CompoundAssign", "line:line target:node op:string value:node" },
	{ "CallStatement", "line:line call:node" },
	{ "Do", "line:line body:nodes" },
	{ "While", "line:line cond:node body:nodes" },
	{ "Repeat", "line:line body:nodes cond:node" },
	{ "If", "line:line conds:nodes blocks:blocks elseBlock:nodes?" },
	{ "NumericFor", "line:line var:var start:node limit:node step:node? body:nodes" },
	{ "GenericFor", "line:line vars:vars exprs:nodes body:nodes" },
	{ "Return", "line:line exprs:nodes" },
	{ "Break", "line:line" },
	{ "Continue", "line:line" },
}

-- Lookups built from NODE_KINDS: kind name -> number, number -> fields.
local KIND_NUMBER, KIND_INFO = {}, {}

-- Nodes whose body may hold break and continue.
local LOOP_KINDS = { While = true, Repeat = true, NumericFor = true, GenericFor = true }

-- The operators each kind of node may hold; the decoder refuses others.
local OPERATORS = { Binary = BINARY_PRIORITY, Unary = { ["not"] = true, ["-"] = true, ["#"] = true }, CompoundAssign = {} }
for _, op in COMPOUND_OPS do
	OPERATORS.CompoundAssign[op] = true
end
for number, entry in NODE_KINDS do
	local fields = {}
	for name, fieldType in string.gmatch(entry[2], "(%w+):([%w?]+)") do
		fields[#fields + 1] = { name = name, type = fieldType }
	end
	KIND_NUMBER[entry[1]] = number
	KIND_INFO[number] = { kind = entry[1], fields = fields }
end

local function encode(proto)
	local out, n = {}, 0
	local strings, stringIndex = {}, {}

	local function emit(s)
		n += 1
		out[n] = s
	end

	local function uint(value)
		while value >= 128 do
			emit(char(value % 128 + 128))
			value = value // 128
		end
		emit(char(value))
	end

	-- Strings go into a shared table and are written as an index (0 = nil).
	local function str(s)
		if s == nil then
			uint(0)
			return
		end
		local index = stringIndex[s]
		if not index then
			index = #strings + 1
			strings[index] = s
			stringIndex[s] = index
		end
		uint(index)
	end

	local function const(value)
		local t = type(value)
		if value == nil then
			uint(0)
		elseif value == false then
			uint(1)
		elseif value == true then
			uint(2)
		elseif t == "number" then
			if value == floor(value) and value >= 0 and value < 2 ^ 53 and 1 / value > 0 then -- not -0
				uint(3)
				uint(value)
			elseif value == floor(value) and value < 0 and value > -2 ^ 53 then
				uint(4)
				uint(-value)
			else
				uint(5)
				emit(string.pack("<d", value))
			end
		elseif t == "string" then
			uint(6)
			str(value)
		else
			error("cannot save a constant of type " .. t)
		end
	end

	local writeNode

	local function writeNodes(list)
		uint(#list)
		for _, node in list do
			writeNode(node)
		end
	end

	local function writeVar(var)
		uint(var.slot * 2 + (if var.captured then 1 else 0))
	end

	local function writeField(fieldType, value)
		if fieldType == "node" then
			writeNode(value)
		elseif fieldType == "node?" then
			if value == nil then
				uint(0)
			else
				writeNode(value)
			end
		elseif fieldType == "nodes" then
			writeNodes(value)
		elseif fieldType == "nodes?" then
			if value == nil then
				uint(0)
			else
				uint(1)
				writeNodes(value)
			end
		elseif fieldType == "blocks" then
			uint(#value)
			for _, list in value do
				writeNodes(list)
			end
		elseif fieldType == "var" then
			writeVar(value)
		elseif fieldType == "vars" then
			uint(#value)
			for _, var in value do
				writeVar(var)
			end
		elseif fieldType == "uint" then
			uint(value)
		elseif fieldType == "line" then
			uint(value or 0)
		elseif fieldType == "bool" then
			uint(if value then 1 else 0)
		elseif fieldType == "string" or fieldType == "string?" then
			str(value)
		elseif fieldType == "strings" then
			uint(#value)
			for _, s in value do
				str(s)
			end
		elseif fieldType == "const" then
			const(value)
		elseif fieldType == "upvals" then
			uint(#value)
			for _, desc in value do
				uint(desc.index * 2 + (if desc.fromParentLocal then 1 else 0))
			end
		elseif fieldType == "items" then
			uint(#value)
			for _, item in value do
				if item.key then
					uint(1)
					writeNode(item.key)
				else
					uint(0)
				end
				writeNode(item.value)
			end
		else
			error("unknown field type " .. fieldType)
		end
	end

	writeNode = function(node)
		local number = KIND_NUMBER[node.k]
		uint(number)
		for _, field in KIND_INFO[number].fields do
			writeField(field.type, node[field.name])
		end
	end

	writeNode(proto)
	local body = concat(out, "", 1, n)

	-- Now the header and string table, which go in front of the tree.
	out, n = {}, 0
	emit(BYTECODE_SIGNATURE)
	uint(BYTECODE_VERSION)
	uint(#strings)
	for _, s in strings do
		uint(#s)
		emit(s)
	end
	emit(body)
	return concat(out, "", 1, n)
end

local function decode(data: string)
	local pos = #BYTECODE_SIGNATURE + 1
	local size = #data

	local function fail(message)
		error("invalid bytecode: " .. message, 0)
	end

	if sub(data, 1, #BYTECODE_SIGNATURE) ~= BYTECODE_SIGNATURE then
		fail("missing signature")
	end

	local function uint()
		local value, scale = 0, 1
		while true do
			local b = byte(data, pos)
			if not b then
				fail("unexpected end of data")
			end
			pos += 1
			if b < 128 then
				return value + b * scale
			end
			value += (b - 128) * scale
			scale *= 128
			if scale > 2 ^ 56 then
				fail("number too large")
			end
		end
	end

	local version = uint()
	if version ~= BYTECODE_VERSION then
		fail("unsupported version " .. version .. " (expected " .. BYTECODE_VERSION .. ")")
	end

	local strings = {}
	for i = 1, uint() do
		local length = uint()
		if pos + length - 1 > size then
			fail("string runs past the end")
		end
		strings[i] = sub(data, pos, pos + length - 1)
		pos += length
	end

	local function str()
		local index = uint()
		if index == 0 then
			return nil
		end
		local s = strings[index]
		if s == nil then
			fail("bad string index")
		end
		return s
	end

	local function const()
		local tag = uint()
		if tag == 0 then
			return nil
		elseif tag == 1 then
			return false
		elseif tag == 2 then
			return true
		elseif tag == 3 then
			return uint()
		elseif tag == 4 then
			return -uint()
		elseif tag == 5 then
			if pos + 7 > size then
				fail("unexpected end of data")
			end
			local value = string.unpack("<d", data, pos)
			pos += 8
			return value
		elseif tag == 6 then
			local s = str()
			if s == nil then
				fail("bad string constant")
			end
			return s
		end
		fail("bad constant tag " .. tag)
	end

	-- Slots 1-3 of a frame are internal, so no variable may point at them.
	local function var()
		local value = uint()
		local slot = value // 2
		if slot <= FIRST_SLOT_OFFSET then
			fail("bad variable slot")
		end
		return { slot = slot, captured = value % 2 == 1 }
	end

	local readNode

	local function readNodes()
		local list = {}
		for i = 1, uint() do
			list[i] = readNode(true)
		end
		return list
	end

	local function readField(fieldType)
		if fieldType == "node" then
			return readNode(true)
		elseif fieldType == "node?" then
			return readNode(false)
		elseif fieldType == "nodes" then
			return readNodes()
		elseif fieldType == "nodes?" then
			if uint() == 0 then
				return nil
			end
			return readNodes()
		elseif fieldType == "blocks" then
			local blocks = {}
			for i = 1, uint() do
				blocks[i] = readNodes()
			end
			return blocks
		elseif fieldType == "var" then
			return var()
		elseif fieldType == "vars" then
			local vars = {}
			for i = 1, uint() do
				vars[i] = var()
			end
			return vars
		elseif fieldType == "uint" then
			local value = uint()
			if value == 0 then
				fail("bad index")
			end
			return value
		elseif fieldType == "line" then
			local value = uint()
			return if value == 0 then nil else value
		elseif fieldType == "bool" then
			return uint() == 1
		elseif fieldType == "string" then
			local s = str()
			if s == nil then
				fail("missing string")
			end
			return s
		elseif fieldType == "string?" then
			return str()
		elseif fieldType == "strings" then
			local list = {}
			for i = 1, uint() do
				local s = str()
				if s == nil then
					fail("missing string")
				end
				list[i] = s
			end
			return list
		elseif fieldType == "const" then
			return const()
		elseif fieldType == "upvals" then
			local upvals = {}
			for i = 1, uint() do
				local value = uint()
				local desc = { index = value // 2, fromParentLocal = value % 2 == 1 }
				if desc.index == 0 or (desc.fromParentLocal and desc.index <= FIRST_SLOT_OFFSET) then
					fail("bad upvalue")
				end
				upvals[i] = desc
			end
			return upvals
		elseif fieldType == "items" then
			local items = {}
			for i = 1, uint() do
				local key = nil
				if uint() == 1 then
					key = readNode(true)
				end
				items[i] = { key = key, value = readNode(true) }
			end
			return items
		end
		fail("unknown field type " .. fieldType)
	end

	local inLoop = false
	readNode = function(required)
		local number = uint()
		if number == 0 then
			if required then
				fail("missing node")
			end
			return nil
		end
		local info = KIND_INFO[number]
		if not info then
			fail("unknown node kind " .. number)
		end
		local node = { k = info.kind }
		local kind = info.kind
		if (kind == "Break" or kind == "Continue") and not inLoop then
			fail(string.lower(kind) .. " outside a loop")
		end
		-- A loop's body may hold break and continue; a function's body only
		-- inside a loop of its own.
		local outerInLoop = inLoop
		if LOOP_KINDS[kind] then
			inLoop = true
		elseif kind == "Function" then
			inLoop = false
		end
		for _, field in info.fields do
			node[field.name] = readField(field.type)
		end
		inLoop = outerInLoop
		local known = OPERATORS[node.k]
		if known and not known[node.op] then
			fail("unknown operator " .. tostring(node.op))
		end
		return node
	end

	local proto = readNode(true)
	if proto.k ~= "Function" then
		fail("the main node must be a function")
	end
	if pos ~= size + 1 then
		fail("extra data after the end")
	end
	return proto
end

local function isBytecode(value)
	return type(value) == "string" and sub(value, 1, #BYTECODE_SIGNATURE) == BYTECODE_SIGNATURE
end

--#end
--------------------------------------------------------------------------------
-- 6. Public API
--------------------------------------------------------------------------------

-- The name error messages use for a chunk, built the way Luau builds it:
-- "=name" and "@name" give `name`, anything else gives `[string "name"]`
-- (first line only, shortened if long). Scripts that read their own error
-- messages rely on this shape.
local function chunkId(name: string): string
	local first = string.sub(name, 1, 1)
	if first == "=" or first == "@" then
		return string.sub(name, 2)
	end
	local line = string.match(name, "^[^\r\n]*")
	if #line > 241 then
		line = string.sub(line, 1, 241)
	end
	return '[string "' .. line .. (if #line < #name then '..."]' else '"]')
end

--[[
	Lumen.compile(source, chunkName?) -> proto | nil, errorMessage

	Parses `source` and returns a reusable "proto". Nothing runs yet.
	On a syntax error it returns nil and a message such as
	`[string "MyScript"]:3: 'end' expected (to close 'if' at line 1) near '<eof>'`.
	`chunkName` works as it does for loadstring: it defaults to the source,
	and "=MyScript" gives the bare name, `MyScript:3: ...`.
]]
function Lumen.compile(source: string, chunkName: string?)
	if type(source) ~= "string" then
		return nil, "source must be a string, got " .. type(source)
	end
	local ok, result = pcall(parse, source, chunkId(chunkName or source))
	if ok then
		return result
	end
	return nil, tostring(result)
end

--#if FULL
--[[
	Lumen.toBytecode(sourceOrProto, chunkName?) -> bytecode | nil, errorMessage

	Compiles source (or takes a proto from Lumen.compile) and returns it
	as a bytecode string that you can store or send, for example from the
	server to a client.
]]
function Lumen.toBytecode(sourceOrProto, chunkName: string?)
	local proto, err = sourceOrProto, nil
	if type(sourceOrProto) == "string" then
		proto, err = Lumen.compile(sourceOrProto, chunkName)
		if not proto then
			return nil, err
		end
	end
	local ok, result = pcall(encode, proto)
	if ok then
		return result
	end
	return nil, tostring(result)
end

--[[
	Lumen.fromBytecode(bytecode) -> proto | nil, errorMessage

	Reads a bytecode string back into a proto. Damaged or hand-made bytecode
	is rejected with a message instead of crashing later.
]]
function Lumen.fromBytecode(bytecode: string)
	if not isBytecode(bytecode) then
		return nil, "invalid bytecode: missing signature"
	end
	local ok, result = pcall(decode, bytecode)
	if ok then
		return result
	end
	return nil, tostring(result)
end

--#end
--[[
	Lumen.load(protoOrBytecode, env?) -> function | nil, errorMessage

	Turns a proto or a bytecode string into a function you can call.
	Global reads and writes inside the script go to `env`.
]]
function Lumen.load(protoOrBytecode, env: { [any]: any }?)
	--#if FULL
	local proto = protoOrBytecode
	if type(protoOrBytecode) == "string" then
		local err
		proto, err = Lumen.fromBytecode(protoOrBytecode)
		if not proto then
			return nil, err
		end
	end
	--#end
	-- Building the closures can still fail on a hand-made proto, or on code
	-- nested deeply enough to run out of stack: report it, as for a parse error.
	local ok, result = pcall(function()
		local compileFunction = newCompiler(proto.source or "Lumen")
		local make = compileFunction(proto)
		-- The main chunk inherits `env` from this root "parent frame".
		return make({ { adoptEnvironment(env or newDefaultEnvironment()) } })
	end)
	if ok then
		return result
	end
	-- Not "Lumen:123: unknown operator": the position is this module's.
	local message = tostring(result)
	local prefix = MODULE_SOURCE .. ":"
	if sub(message, 1, #prefix) == prefix then
		message = gsub(sub(message, #prefix + 1), "^%d+: ", "")
	end
	return nil, message
end

--[[
	Lumen(sourceOrBytecode, env?, chunkName?) -> function | nil, errorMessage

	Compiles and loads in one step, like the built-in loadstring. Bytecode
	strings from Lumen.toBytecode are recognised and loaded directly.
]]
function Lumen.loadstring(source: string, env: { [any]: any }?, chunkName: string?)
	--#if FULL
	if isBytecode(source) then
		return Lumen.load(source, env)
	end
	--#end
	local proto, err = Lumen.compile(source, chunkName)
	if not proto then
		return nil, err
	end
	return Lumen.load(proto, env)
end

--[[
	Lumen.getfenv(fn) -> environment
	Lumen.setfenv(fn, env) -> fn

	Read or replace the environment of a function from a loaded script (the
	function Lumen returns, or one the script created). Functions it creates
	afterwards inherit the new environment.
]]
function Lumen.getfenv(fn)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'getfenv' (function from a Lumen script expected)", 2)
	end
	return fn(ENV_SENTINEL)
end

function Lumen.setfenv(fn, env)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'setfenv' (function from a Lumen script expected)", 2)
	elseif type(env) ~= "table" then
		error("bad argument #2 to 'setfenv' (table expected, got " .. type(env) .. ")", 2)
	end
	fn(ENV_SENTINEL, env)
	return fn
end

--[[
	Lumen.run(sourceOrBytecode, env?, ...) -> results of the script

	Compiles, loads and runs. Throws if the source has a syntax error.
]]
function Lumen.run(source: string, env: { [any]: any }?, ...)
	local fn, err = Lumen.loadstring(source, env)
	if not fn then
		error(err, 2)
	end
	return fn(...)
end

return setmetatable(Lumen, {
	__call = function(_, source, env, chunkName)
		return Lumen.loadstring(source, env, chunkName)
	end,
})
