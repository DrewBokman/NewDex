-- Completion and linting. The server also compiles the code to find other syntax errors.

local Dex = script:FindFirstAncestor("main_NewDex")

local Completion = require(script.Parent.Parent.Luau.Completion)
local Linter = require(script.Parent.Parent.Luau.Linter)
local Server = require(Dex.Stores.Server)

local MAX_CHILDREN = 300 -- Any more and it gets slow
local MAX_CHECKED = 30000 -- Longest code which the server compiles; see the plugin

-- First argument is a child name
local CHILD_METHODS = { FindFirstChild = true, WaitForChild = true }
-- First argument is a class, true if it returns one
local CLASS_METHODS = {
	FindFirstChildOfClass = true,
	FindFirstChildWhichIsA = true,
	FindFirstAncestorOfClass = true,
	FindFirstAncestorWhichIsA = true,
	FindFirstDescendantOfClass = true,
	IsA = false,
}
local ARRAY_METHODS = { GetChildren = "Instance", GetDescendants = "Instance", GetPlayers = "Player", GetTagged = "Instance" }

local CodeAssist = {}
CodeAssist.__index = CodeAssist

local function instanceType(instance: Instance?, className: string?)
	if instance then
		return { Kind = "Instance", Instance = instance, Class = instance.ClassName }
	end
	return { Kind = "Instance", Class = className or "Instance" }
end

-- Converts a property's type
local function valueType(described)
	if not described then
		return nil
	elseif described.Category == "Class" then
		return instanceType(nil, described.Name)
	elseif described.Category == "Enum" then
		return { Kind = "Type", Name = "EnumItem" }
	end
	return { Kind = "Type", Name = described.Name }
end

--- Creates the code assistance for the classes in Dex's API data.
function CodeAssist.new(api)
	local self = setmetatable({ _api = api, _members = {}, _lookup = {}, _checks = {} }, CodeAssist)
	self.Provider = {
		Global = function(name)
			return self:_global(name)
		end,
		Members = function(value)
			return self:_membersOf(value)
		end,
		Index = function(value, name)
			return self:_index(value, name)
		end,
		Call = function(value, name, given)
			return self:_call(value, name, given)
		end,
		Strings = function(value, name)
			return self:_strings(value, name)
		end,
	}
	return self
end

-- Includes inherited members
function CodeAssist:_classMembers(className: string)
	local cached = self._members[className]
	if cached then
		return cached, self._lookup[className]
	end
	local items, lookup = {}, {}
	local class = self._api.Classes[className]
	while class do
		for _, property in class.Properties do
			local tags = property.Tags or {}
			if not lookup[property.Name] and not tags.Deprecated and not tags.Hidden then
				lookup[property.Name] = { Kind = "Property", Type = property.ValueType }
				table.insert(items, { Name = property.Name, Kind = "Property", Detail = property.ValueType.Name })
			end
		end
		for _, method in class.Functions do
			if not lookup[method.Name] and not (method.Tags and method.Tags.Deprecated) then
				lookup[method.Name] = { Kind = "Method", ReturnType = method.ReturnType }
				table.insert(items, { Name = method.Name, Kind = "Method", Detail = method.ReturnType })
			end
		end
		for _, event in class.Events do
			if not lookup[event.Name] and not (event.Tags and event.Tags.Deprecated) then
				lookup[event.Name] = { Kind = "Event" }
				table.insert(items, { Name = event.Name, Kind = "Event", Detail = "event" })
			end
		end
		class = class.Superclass
	end
	self._members[className] = items
	self._lookup[className] = lookup
	return items, lookup
end

function CodeAssist:_global(name: string)
	if name == "game" then
		return instanceType(game)
	elseif name == "workspace" or name == "Workspace" then
		return instanceType(workspace)
	elseif name == "Enum" then
		return { Kind = "Enums" }
	end
	return nil
end

function CodeAssist:_membersOf(value)
	if value.Kind == "Enums" then
		local items = { { Name = "GetEnums", Kind = "Method" } }
		for _, enum in Enum:GetEnums() do
			table.insert(items, { Name = tostring(enum), Kind = "Enum" })
		end
		return items
	elseif value.Kind == "Enum" then
		local items = {
			{ Name = "GetEnumItems", Kind = "Method" },
			{ Name = "FromName", Kind = "Method" },
			{ Name = "FromValue", Kind = "Method" },
		}
		local ok, enum = pcall(function()
			return (Enum :: any)[value.Name]
		end)
		if ok and enum then
			for _, item in enum:GetEnumItems() do
				table.insert(items, { Name = item.Name, Kind = "EnumItem", Detail = tostring(item.Value) })
			end
		end
		return items
	elseif value.Kind ~= "Instance" then
		return {}
	end

	local members = self:_classMembers(value.Class)
	local instance = value.Instance
	if not instance then
		return members
	end
	local items = table.clone(members)
	local ok, children = pcall(instance.GetChildren, instance)
	if ok then
		for index, child in children do
			if index > MAX_CHILDREN then
				break
			end
			table.insert(items, { Name = child.Name, Kind = "Child", Detail = child.ClassName })
		end
	end
	return items
end

function CodeAssist:_index(value, name: string)
	if value.Kind == "Enums" then
		return { Kind = "Enum", Name = name }
	elseif value.Kind == "Enum" then
		return { Kind = "Type", Name = "EnumItem" }
	elseif value.Kind ~= "Instance" then
		return nil
	end

	local _, lookup = self:_classMembers(value.Class)
	local member = lookup[name]
	local instance = value.Instance
	if member and member.Kind == "Property" then
		if instance and member.Type.Category == "Class" then
			local ok, current = pcall(function()
				return (instance :: any)[name]
			end)
			if ok and typeof(current) == "Instance" then
				return instanceType(current)
			end
		end
		return valueType(member.Type)
	elseif member and member.Kind == "Event" then
		return { Kind = "Type", Name = "RBXScriptSignal" }
	elseif instance then
		local ok, child = pcall(instance.FindFirstChild, instance, name)
		if ok and child then
			return instanceType(child)
		end
	end
	return nil
end

function CodeAssist:_call(value, name: string, given)
	local argument = given and given[1]
	if value.Kind == "Library" and value.Name == "Instance" then
		return if type(argument) == "string" then instanceType(nil, argument) else instanceType()
	elseif value.Kind == "Enums" and name == "GetEnums" then
		return { Kind = "Array", Of = { Kind = "Enum" } }
	elseif value.Kind == "Enum" then
		if name == "GetEnumItems" then
			return { Kind = "Array", Of = { Kind = "Type", Name = "EnumItem" } }
		end
		return { Kind = "Type", Name = "EnumItem" }
	elseif value.Kind ~= "Instance" then
		return nil
	end

	local instance = value.Instance
	if (name == "GetService" or name == "FindService") and type(argument) == "string" then
		local ok, service = pcall(game.FindService, game, argument)
		return instanceType(if ok then service else nil, argument)
	elseif CHILD_METHODS[name] then
		if instance and type(argument) == "string" then
			local ok, child = pcall(instance.FindFirstChild, instance, argument)
			if ok and child then
				return instanceType(child)
			end
		end
		return instanceType()
	elseif CLASS_METHODS[name] then
		return instanceType(nil, if type(argument) == "string" then argument else nil)
	elseif ARRAY_METHODS[name] then
		return { Kind = "Array", Of = instanceType(nil, ARRAY_METHODS[name]) }
	elseif name == "Clone" then
		return instanceType(nil, value.Class)
	elseif name == "GetPropertyChangedSignal" or name == "GetAttributeChangedSignal" then
		return { Kind = "Type", Name = "RBXScriptSignal" }
	end

	local _, lookup = self:_classMembers(value.Class)
	local member = lookup[name]
	local returnType = member and member.ReturnType
	if returnType and self._api.Classes[returnType] then
		return instanceType(nil, returnType)
	elseif returnType == "Objects" or returnType == "Instances" then
		return { Kind = "Array", Of = instanceType() }
	elseif returnType then
		return valueType({ Name = returnType })
	end
	return nil
end

-- Suggestions for a method's first argument, or for [
function CodeAssist:_strings(value, name: string)
	if value.Kind == "Library" and value.Name == "Instance" and name == "new" then
		local names = {}
		for className, class in self._api.Classes do
			if not class.Tags.NotCreatable and not class.Tags.Service and not class.Tags.Deprecated then
				table.insert(names, className)
			end
		end
		return names
	elseif value.Kind ~= "Instance" then
		return nil
	end

	if name == "GetService" or name == "FindService" then
		local names = {}
		for className, class in self._api.Classes do
			if class.Tags.Service then
				table.insert(names, className)
			end
		end
		return names
	elseif CHILD_METHODS[name] or name == "[" then
		local instance = value.Instance
		if not instance then
			return nil
		end
		local names = {}
		local ok, children = pcall(instance.GetChildren, instance)
		for index, child in if ok then children else {} do
			if index > MAX_CHILDREN then
				break
			end
			table.insert(names, child.Name)
		end
		return names
	elseif CLASS_METHODS[name] ~= nil then
		local names = {}
		for className in self._api.Classes do
			table.insert(names, className)
		end
		return names
	elseif name == "GetPropertyChangedSignal" then
		local names = {}
		for _, member in (self:_classMembers(value.Class)) do
			if member.Kind == "Property" then
				table.insert(names, member.Name)
			end
		end
		return names
	end
	return nil
end

-- Catches globals that aren't in the linter's list
local function isGlobal(name: string): boolean
	local ok, value = pcall(function()
		return (getfenv(0) :: any)[name]
	end)
	return ok and value ~= nil
end

--- Returns the diagnostics of code and what the linter learnt about it; see Luau/Linter.
function CodeAssist:Lint(source: string)
	return Linter.lint(source, { IsGlobal = isGlobal })
end

--- Returns suggestions at a position; see Luau/Completion. globals are more global names to suggest, such as
--- the Globals that the caller's last Lint of the whole code found, since only the code before the cursor is read.
function CodeAssist:Complete(source: string, cursor: number, explicit: boolean?, globals: { [string]: any }?)
	local options = { Explicit = explicit, Globals = globals }
	local ok, result = pcall(Completion.complete, source, cursor, self.Provider, options)
	if not ok then
		task.spawn(error, result, 0) -- Report it but don't break typing
		return nil
	end
	return result
end

--- Yields. Returns a diagnostic, or nil if it compiles or couldn't be checked.
function CodeAssist:CheckSyntax(source: string, owner: any)
	if #source > MAX_CHECKED or string.match(source, "^%s*$") then
		return nil
	end
	local request = (self._checks[owner] or 0) + 1
	self._checks[owner] = request
	local ok, result
	for _ = 1, 3 do
		ok, result = Server.invoke("CheckSyntax", source)
		-- Throttled, the console and editor share the limit
		if not (ok and type(result) == "table" and result.Throttled) then
			break
		end
		task.wait(0.3)
		if self._checks[owner] ~= request then
			return nil
		end
	end
	if self._checks[owner] ~= request or not ok or type(result) ~= "table" or result.Throttled then
		return nil
	end
	local line = tonumber(result.Line)
	if not line then
		return nil
	end
	return CodeAssist.problemAt(source, line, tostring(result.Message))
end

--[[
	A compiler error in source as a diagnostic: the compiler only gives the line, so it covers that line
	from its first character that isn't a space. A line past the end is the last line.
]]
function CodeAssist.problemAt(source: string, line: number, message: string)
	local position, current = 1, 1
	while current < line do
		local newline = string.find(source, "\n", position, true)
		if not newline then
			break
		end
		position = newline + 1
		current += 1
	end
	local lineEnd = string.find(source, "\n", position, true) or (#source + 1)
	local first = string.find(source, "%S", position)
	local start = if first and first < lineEnd then first else position
	return {
		Severity = "Error",
		Message = message,
		Start = start,
		Finish = math.max(start, lineEnd - 1),
		Line = current,
		Column = start - position + 1,
		FromCompiler = true,
	}
end

--[[
	The diagnostic for why running source failed, when the reason is that it doesn't compile: the server
	then gives reasons like "Line 3: Expected ...". nil for any other reason.
]]
function CodeAssist.failedRunProblem(source: string, reason: string)
	local line, message = string.match(reason, "^Line (%d+): (.+)$")
	if not line then
		return nil
	end
	return CodeAssist.problemAt(source, tonumber(line) :: number, message)
end

return CodeAssist
