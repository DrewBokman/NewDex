--[[
	Types are { Kind, ... }:
		Library  Name   math, Vector3
		Type     Name   a value of a type in Globals.Types
		Array    Of

	The provider adds instances and enums:
		Global(name) -> type?
		Members(type) -> { Item }
		Index(type, name) -> type?
		Call(type, name, arguments) -> type?
		Strings(type, name) -> { string }?    name is "[" when indexing

	Items are { Label, Kind, Detail?, Insert?, From? }
]]

local Globals = require(script.Parent.Globals)
local Lexer = require(script.Parent.Lexer)
local Linter = require(script.Parent.Linter)

local Completion = {}

local LIMIT = 100
local MAX_DEPTH = 6 -- Also stops cycles
local KIND_ORDER = {
	Local = 1,
	Parameter = 1,
	Loop = 1,
	Function = 2,
	Child = 2,
	Property = 3,
	Field = 3,
	Method = 4,
	Event = 5,
	EnumItem = 2,
	Enum = 2,
	Global = 6,
	Library = 6,
	String = 1,
	Keyword = 7,
}

-- Types of fields and method results
local FIELD_TYPES = {
	Vector3 = { Unit = "Vector3" },
	Vector2 = { Unit = "Vector2" },
	CFrame = {
		Position = "Vector3",
		Rotation = "CFrame",
		LookVector = "Vector3",
		RightVector = "Vector3",
		UpVector = "Vector3",
		XVector = "Vector3",
		YVector = "Vector3",
		ZVector = "Vector3",
	},
	UDim2 = { X = "UDim", Y = "UDim", Width = "UDim", Height = "UDim" },
	Rect = { Min = "Vector2", Max = "Vector2" },
	Ray = { Origin = "Vector3", Direction = "Vector3", Unit = "Ray" },
	Region3 = { CFrame = "CFrame", Size = "Vector3" },
	RaycastResult = { Position = "Vector3", Normal = "Vector3" },
}
local METHOD_TYPES = {
	Vector3 = { Abs = "Vector3", Ceil = "Vector3", Floor = "Vector3", Sign = "Vector3", Cross = "Vector3", Lerp = "Vector3", Max = "Vector3", Min = "Vector3" },
	Vector2 = { Abs = "Vector2", Ceil = "Vector2", Floor = "Vector2", Sign = "Vector2", Lerp = "Vector2", Max = "Vector2", Min = "Vector2" },
	CFrame = {
		Inverse = "CFrame",
		Lerp = "CFrame",
		Orthonormalize = "CFrame",
		ToWorldSpace = "CFrame",
		ToObjectSpace = "CFrame",
		PointToWorldSpace = "Vector3",
		PointToObjectSpace = "Vector3",
		VectorToWorldSpace = "Vector3",
		VectorToObjectSpace = "Vector3",
	},
	Color3 = { Lerp = "Color3" },
	UDim2 = { Lerp = "UDim2" },
	RBXScriptSignal = { Connect = "RBXScriptConnection", Once = "RBXScriptConnection", ConnectParallel = "RBXScriptConnection" },
	string = { format = "string", gsub = "string", lower = "string", upper = "string", rep = "string", reverse = "string", sub = "string" },
	Random = { NextUnitVector = "Vector3", Clone = "Random" },
	DateTime = { ToUniversalTime = "table", ToLocalTime = "table" },
}
-- Functions that return a data type, other than constructors
local LIBRARY_RESULTS = {
	string = { format = "string", gsub = "string", lower = "string", upper = "string", rep = "string", reverse = "string", sub = "string", char = "string" },
	table = { concat = "string" },
	os = { date = "string" },
}

local function isIdentifier(name: string): boolean
	return string.match(name, "^[%a_][%w_]*$") ~= nil and not Lexer.Keywords[name]
end

-- Returns nil if it's not a plain string
local function literal(token): string?
	if not token or token.Kind ~= "String" or token.Unfinished or token.OpensExpression then
		return nil
	end
	local text = token.Text
	local equals = string.match(text, "^%[(=*)%[")
	if equals then
		return string.sub(text, #equals + 3, -#equals - 3)
	elseif string.sub(text, 1, 1) == "}" then
		return nil -- The end of an interpolated string
	end
	return string.sub(text, 2, -2)
end

-- Returns the index of the closing bracket
local function closing(tokens, index, limit)
	local open = tokens[index].Text
	local close = if open == "(" then ")" elseif open == "[" then "]" else "}"
	local depth = 0
	for position = index, limit do
		local text = tokens[position].Text
		if tokens[position].Kind == "Symbol" then
			if text == open then
				depth += 1
			elseif text == close then
				depth -= 1
				if depth == 0 then
					return position
				end
			end
		end
	end
	return nil
end

-- Returns the index of the opening bracket
local function opening(tokens, index)
	local close = tokens[index].Text
	local open = if close == ")" then "(" elseif close == "]" then "[" else "{"
	local depth = 0
	for position = index, 1, -1 do
		local token = tokens[position]
		if token.Kind == "Symbol" then
			if token.Text == close then
				depth += 1
			elseif token.Text == open then
				depth -= 1
				if depth == 0 then
					return position
				end
			end
		end
	end
	return nil
end

-- String arguments by position, others are nil
local function arguments(tokens, open, close)
	local result, position, depth, count = {}, 1, 0, 0
	for index = open + 1, close - 1 do
		local token = tokens[index]
		if token.Kind == "Symbol" and (token.Text == "(" or token.Text == "[" or token.Text == "{") then
			depth += 1
		elseif token.Kind == "Symbol" and (token.Text == ")" or token.Text == "]" or token.Text == "}") then
			depth -= 1
		end
		if depth == 0 and token.Text == "," then
			position += 1
			count = 0
		else
			count += 1
			result[position] = if count == 1 then literal(token) else nil
		end
	end
	return result
end

--[[
	Reads something like a.b["c"]:d("e"). Returns its steps and the index after it, or nil.
	Steps: { Base }, { String }, { Field }, { Index }, { Method, Arguments, Colon }, { Call }
]]
local function readChain(tokens, index, limit)
	local steps = {}
	local first = tokens[index]
	if not first or index > limit then
		return nil
	elseif first.Kind == "Name" then
		table.insert(steps, { Base = first.Text })
		index += 1
	elseif first.Kind == "String" then
		table.insert(steps, { String = true })
		index += 1
	elseif first.Text == "(" then
		local close = closing(tokens, index, limit)
		if not close or close ~= index + 2 or tokens[index + 1].Kind ~= "String" then
			return nil
		end
		table.insert(steps, { String = true })
		index = close + 1
	else
		return nil
	end

	while index <= limit do
		local token, following = tokens[index], tokens[index + 1]
		local text = token.Text
		if (text == "." or text == ":") and following and following.Kind == "Name" and index + 1 <= limit then
			local call = tokens[index + 2]
			if call and index + 2 <= limit and call.Text == "(" then
				local close = closing(tokens, index + 2, limit)
				if not close then
					return nil
				end
				table.insert(steps, {
					Method = following.Text,
					Arguments = arguments(tokens, index + 2, close),
					Colon = text == ":",
				})
				index = close + 1
			elseif call and index + 2 <= limit and call.Kind == "String" then
				table.insert(steps, { Method = following.Text, Arguments = { literal(call) }, Colon = text == ":" })
				index += 3
			elseif text == ":" then
				return nil
			else
				table.insert(steps, { Field = following.Text })
				index += 2
			end
		elseif text == "(" then
			local close = closing(tokens, index, limit)
			if not close then
				return nil
			end
			table.insert(steps, { Call = arguments(tokens, index, close) })
			index = close + 1
		elseif text == "[" then
			local close = closing(tokens, index, limit)
			if not close then
				return nil
			end
			local inner = tokens[index + 1]
			local value = if close == index + 2
				then (if inner.Kind == "Number" then tonumber(inner.Text) else literal(inner))
				else nil
			table.insert(steps, { Index = value or false })
			index = close + 1
		else
			break
		end
	end
	return steps, index
end

-- Returns where the expression ending at index starts
local function chainStart(tokens, index)
	local start = nil
	while index >= 1 do
		local token = tokens[index]
		if token.Kind == "Symbol" and (token.Text == ")" or token.Text == "]") then
			local open = opening(tokens, index)
			if not open then
				return nil
			end
			local before = tokens[open - 1]
			if before and (before.Kind == "Name" or before.Kind == "String" or before.Text == ")" or before.Text == "]") then
				index = open - 1
			else
				return open
			end
		elseif token.Kind == "Name" or token.Kind == "String" then
			start = index
			local before = tokens[index - 1]
			if before and (before.Text == "." or before.Text == ":") then
				index -= 2
			else
				return start
			end
		else
			return start
		end
	end
	return start
end

local Resolver = {}
Resolver.__index = Resolver

local function newResolver(tokens, info, cursor, provider)
	return setmetatable({ Tokens = tokens, Info = info, Cursor = cursor, Provider = provider }, Resolver)
end

-- Finds the declaration visible at the cursor. A local isn't visible in its own value.
function Resolver:Declaration(name)
	local found = nil
	for _, declaration in self.Info.Declarations do
		if
			declaration.Name == name
			and (declaration.Visible or declaration.Start) < self.Cursor
			and (declaration.ScopeFinish == nil or self.Cursor <= declaration.ScopeFinish)
		then
			found = declaration
		end
	end
	return found
end

-- Type of a local, from its declaration
function Resolver:Declared(declaration, depth)
	local tokens = self.Tokens
	local index = nil
	for position, token in tokens do
		if token.Finish == declaration.Start and token.Text == declaration.Name then
			index = position
			break
		end
	end
	if not index then
		return nil
	end

	-- local a, b = ...
	local position, first = 1, index
	while tokens[first - 1] and tokens[first - 1].Text == "," and tokens[first - 2] and tokens[first - 2].Kind == "Name" do
		position += 1
		first -= 2
	end
	local keyword = declaration.Kind == "Loop" and "in" or "="
	local values = nil
	for search = index + 1, math.min(#tokens, index + 40) do
		local token = tokens[search]
		if token.Text == keyword then
			values = search + 1
			break
		elseif token.Kind == "Keyword" or token.Text == "=" then
			break
		end
	end
	if not values then
		return nil
	end

	if declaration.Kind == "Loop" then
		local steps = readChain(tokens, values, #tokens)
		if not steps then
			return nil
		end
		-- ipairs(x) and pairs(x) iterate over x
		local base = steps[1].Base
		if (base == "ipairs" or base == "pairs") and #steps == 2 and steps[2].Call then
			steps = readChain(tokens, values + 2, #tokens)
			if not steps then
				return nil
			end
		end
		local collection = self:Steps(steps, depth + 1)
		return if collection and collection.Kind == "Array" and position == 2 then collection.Of else nil
	elseif declaration.Kind == "Local" then
		-- Skips the values before it
		for _ = 2, position do
			local _, after = readChain(tokens, values, #tokens)
			if not after or not tokens[after] or tokens[after].Text ~= "," then
				return nil
			end
			values = after + 1
		end
		local steps = readChain(tokens, values, #tokens)
		return steps and self:Steps(steps, depth + 1)
	end
	return nil
end

function Resolver:Base(name, depth)
	if depth > MAX_DEPTH then
		return nil
	end
	local declaration = self:Declaration(name)
	if declaration then
		return self:Declared(declaration, depth)
	elseif Globals.Libraries[name] then
		return { Kind = "Library", Name = name }
	elseif self.Provider.Global then
		return self.Provider.Global(name)
	end
	return nil
end

function Resolver:Index(value, name)
	if value.Kind == "Library" then
		local library = Globals.Libraries[value.Name]
		for _, member in library do
			if member.Name == name and member.Kind == "Field" and Globals.Types[value.Name] then
				return { Kind = "Type", Name = value.Name }
			end
		end
		return nil
	elseif value.Kind == "Type" then
		local fields = FIELD_TYPES[value.Name]
		local typeName = fields and fields[name]
		return typeName and { Kind = "Type", Name = typeName }
	elseif value.Kind == "Array" then
		return nil
	elseif self.Provider.Index then
		return self.Provider.Index(value, name)
	end
	return nil
end

function Resolver:Call(value, name, given)
	if value.Kind == "Library" then
		local results = LIBRARY_RESULTS[value.Name]
		if results and results[name] then
			return { Kind = "Type", Name = results[name] }
		elseif value.Name == "Instance" or not Globals.Types[value.Name] then
			return self.Provider.Call and self.Provider.Call(value, name, given)
		end
		return { Kind = "Type", Name = value.Name }
	elseif value.Kind == "Type" then
		local methods = METHOD_TYPES[value.Name]
		local typeName = methods and methods[name]
		return typeName and { Kind = "Type", Name = typeName }
	elseif value.Kind == "Array" then
		return nil
	elseif self.Provider.Call then
		return self.Provider.Call(value, name, given)
	end
	return nil
end

function Resolver:Steps(steps, depth)
	local value
	local first = steps[1]
	if first.String then
		value = { Kind = "Type", Name = "string" }
	else
		value = self:Base(first.Base, depth or 0)
	end
	for index = 2, #steps do
		if not value then
			return nil
		end
		local step = steps[index]
		if step.Field then
			value = self:Index(value, step.Field)
		elseif step.Method then
			value = self:Call(value, step.Method, step.Arguments)
		elseif step.Index ~= nil then
			if value.Kind == "Array" and type(step.Index) == "number" then
				value = value.Of
			elseif type(step.Index) == "string" then
				value = self:Index(value, step.Index)
			else
				value = nil
			end
		else
			value = nil -- Not supported
		end
	end
	return value
end

function Resolver:Members(value)
	if value.Kind == "Library" then
		return Globals.Libraries[value.Name] or {}
	elseif value.Kind == "Type" then
		return Globals.Types[value.Name] or {}
	elseif value.Kind == "Array" then
		return {}
	elseif self.Provider.Members then
		return self.Provider.Members(value) or {}
	end
	return {}
end

-- Lower is better, nil is no match. What's typed exactly comes first.
local function score(label: string, typed: string): number?
	if typed == "" then
		return 3
	elseif label == typed then
		return -1
	elseif string.sub(label, 1, #typed) == typed then
		return 0
	end
	local lowerLabel, lowerTyped = string.lower(label), string.lower(typed)
	if string.sub(lowerLabel, 1, #lowerTyped) == lowerTyped then
		return 1
	elseif string.find(lowerLabel, lowerTyped, 1, true) then
		return 2
	end
	-- Letters in order, like gc for GetChildren
	local position = 1
	for character in string.gmatch(lowerTyped, ".") do
		position = string.find(lowerLabel, character, position, true)
		if not position then
			return nil
		end
		position += 1
	end
	return 4
end

-- Suggestions picked lately, by label: when one was picked, counted in picks. They come first among
-- suggestions that match as well, so a name used a lot is at hand.
local recent = {}
local picks = 0
local MAX_RECENT = 300

--- Notes that a suggestion was picked
function Completion.remember(label: string)
	picks += 1
	recent[label] = picks
	-- Forget the oldest once there are too many
	if picks % MAX_RECENT == 0 then
		for name, pick in recent do
			if pick <= picks - MAX_RECENT then
				recent[name] = nil
			end
		end
	end
end

local function rank(candidates, typed)
	local seen, ranked = {}, {}
	for _, item in candidates do
		if not seen[item.Label] then
			local itemScore = score(item.Label, typed)
			if itemScore then
				seen[item.Label] = true
				item.Score = itemScore
				table.insert(ranked, item)
			end
		end
	end
	table.sort(ranked, function(a, b)
		if a.Score ~= b.Score then
			return a.Score < b.Score
		end
		local pickA, pickB = recent[a.Label] or 0, recent[b.Label] or 0
		if pickA ~= pickB then
			return pickA > pickB
		end
		local orderA, orderB = KIND_ORDER[a.Kind] or 5, KIND_ORDER[b.Kind] or 5
		if orderA ~= orderB then
			return orderA < orderB
		end
		return string.lower(a.Label) < string.lower(b.Label)
	end)
	for index = LIMIT + 1, #ranked do
		ranked[index] = nil
	end
	for _, item in ranked do
		item.Score = nil
	end
	return ranked
end

--[[
	Returns the suggestions for a typed word, or nil if the word is already the best one.
	Then Enter ends the line or runs the code instead of picking the same word again.
]]
local function suggestions(items, typed: string, from: number, explicit: boolean?)
	local best = items[1]
	if best and best.Label == typed and not best.Insert and (not explicit or #items == 1) then
		return nil
	end
	return { Items = items, From = from }
end

--[[
	Returns { Items, From }, or nil if there's nothing to suggest
	options.Explicit suggests even if nothing is typed yet, or if the typed word is already a suggestion
	options.Info is what Linter.lint returned for the code, if it's already known
	options.Globals are more names of globals, such as the ones the code assigns after the cursor
]]
function Completion.complete(
	source: string,
	cursor: number,
	provider,
	options: { Explicit: boolean?, Info: any?, Globals: { [string]: any }? }?
)
	provider = provider or {}
	local explicit = options and options.Explicit
	local before = string.sub(source, 1, cursor - 1)
	local typed = string.match(before, "[%w_]*$")
	local from = cursor - #typed
	if string.match(typed, "^%d") then
		return nil
	end

	local all = Lexer.tokenize(before)
	local last = all[#all]
	local tokens = {}
	for _, token in all do
		if token.Kind ~= "Comment" then
			table.insert(tokens, token)
		end
	end
	-- Only the code before the cursor matters for what's visible there, and its tokens are already known
	local info = options and options.Info or select(2, Linter.lint(before, { Tokens = all }))
	local resolver = newResolver(tokens, info, cursor, provider)

	-- Nothing in comments, only method strings in strings. A line comment ends at its line break.
	local isLongComment = last and string.find(last.Text, "^%-%-%[=*%[") ~= nil
	if
		last
		and last.Kind == "Comment"
		and (last.Unfinished or (not isLongComment and last.Finish == #before))
	then
		return nil
	elseif last and last.Kind == "String" and last.Unfinished and last.Finish == #before then
		local quote = string.sub(last.Text, 1, 1)
		if (quote ~= '"' and quote ~= "'") or not provider.Strings then
			return nil
		end
		local count = #tokens
		local open = tokens[count - 1]
		local name = tokens[count - 2]
		local owner, method = nil, nil
		if open and open.Text == "(" and name and name.Kind == "Name" and tokens[count - 3] then
			local separator = tokens[count - 3]
			if separator.Text == ":" or separator.Text == "." then
				local start = chainStart(tokens, count - 4)
				local steps = start and readChain(tokens, start, count - 4)
				owner = steps and resolver:Steps(steps)
				method = name.Text
			end
		elseif open and open.Text == "[" then
			local start = chainStart(tokens, count - 2)
			local steps = start and readChain(tokens, start, count - 2)
			owner = steps and resolver:Steps(steps)
			method = "["
		end
		local strings = owner and provider.Strings(owner, method)
		if not strings then
			return nil
		end
		local partial = string.sub(last.Text, 2)
		local candidates = {}
		for _, text in strings do
			table.insert(candidates, { Label = text, Kind = "String" })
		end
		return { Items = rank(candidates, partial), From = last.Start + 1 }
	end

	if typed ~= "" then
		table.remove(tokens)
	end
	local previous = tokens[#tokens]

	if previous and previous.Kind == "Symbol" and (previous.Text == "." or previous.Text == ":") then
		local start = chainStart(tokens, #tokens - 1)
		local steps, after = nil, nil
		if start then
			steps, after = readChain(tokens, start, #tokens - 1)
		end
		local value = steps and after == #tokens and resolver:Steps(steps)
		if not value then
			return nil
		end
		local methodsOnly = previous.Text == ":"
		local candidates = {}
		for _, member in resolver:Members(value) do
			local callable = member.Kind == "Function" or member.Kind == "Method"
			if callable or not methodsOnly then
				local item = { Label = member.Name, Kind = member.Kind, Detail = member.Detail }
				if not isIdentifier(member.Name) then
					if methodsOnly then
						continue
					end
					-- Like "Left Arm"
					item.Insert = `[{string.format("%q", member.Name)}]`
					item.From = previous.Start
				end
				table.insert(candidates, item)
			end
		end
		return suggestions(rank(candidates, typed), typed, from, explicit)
	end

	if typed == "" and not explicit then
		return nil
	elseif previous and (previous.Text == "local" or previous.Text == "function" or previous.Text == "for") then
		return nil -- Naming something new
	elseif previous and previous.Text == "," and string.find(before, "local%s+[%w_%s,]*$") then
		return nil
	end

	local candidates = {}
	local declarations = info.Declarations
	for index = #declarations, 1, -1 do
		local declaration = declarations[index]
		-- The typed word may itself be what ends the statement that declares a local
		local visible = (if declaration.Visible then declaration.Visible <= from else declaration.Start < from)
			and (declaration.ScopeFinish == nil or cursor <= declaration.ScopeFinish)
		if visible then
			table.insert(candidates, { Label = declaration.Name, Kind = declaration.Kind, Detail = "local" })
		end
	end
	for name in info.Globals do
		table.insert(candidates, { Label = name, Kind = "Global", Detail = "global" })
	end
	for name in options and options.Globals or {} do
		table.insert(candidates, { Label = name, Kind = "Global", Detail = "global" })
	end
	for name, kind in Globals.Values do
		table.insert(candidates, { Label = name, Kind = kind })
	end
	for name in Globals.Libraries do
		table.insert(candidates, { Label = name, Kind = "Library" })
	end
	for word in Lexer.Keywords do
		table.insert(candidates, { Label = word, Kind = "Keyword" })
	end
	return suggestions(rank(candidates, typed), typed, from, explicit)
end

return Completion
