-- Saved scripts. The server keeps them until the player leaves.

local Dex = script:FindFirstAncestor("main_NewDex")

local Server = require(Dex.Stores.Server)
local State = require(Dex.Core.State)

local Scripts = {}
Scripts.__index = Scripts

--- Call Load to get the scripts
function Scripts.new()
	return setmetatable({
		--- A state of the saved scripts as an array of { Name, Source }, sorted by name.
		List = State.value({}),
		--- A state of whether the list came from the server
		Loaded = State.value(false),
		--- A state of why the last load failed, or nil
		Failed = State.value(nil),
		-- The threads waiting for the load that's running, or nil when none is
		_waiting = nil,
	}, Scripts)
end

local function sorted(list)
	table.sort(list, function(a, b)
		return string.lower(a.Name) < string.lower(b.Name)
	end)
	return list
end

local function failure(ok, result): string?
	if ok and result == true then
		return nil
	end
	local reason = if ok then tostring(result) else string.gsub(tostring(result), "^[%w_%.]+:%d+: ", "")
	return reason
end

--[[
	Yields until the saved scripts are loaded. Returns true once they are, or false and why they couldn't
	be, which Failed also holds. Only loads once: a call made while a load is running waits for that one.
]]
function Scripts:Load(): (boolean, string?)
	if self.Loaded:get() then
		return true
	elseif self._waiting then
		table.insert(self._waiting, coroutine.running())
		return coroutine.yield()
	end
	self._waiting = {}
	self.Failed:set(nil)
	local ok, result = Server.invoke("ListScripts")
	local problem = nil
	if ok and type(result) == "table" then
		local list = {}
		for _, entry in result do
			if type(entry) == "table" and type(entry.Name) == "string" and type(entry.Source) == "string" then
				table.insert(list, { Name = entry.Name, Source = entry.Source })
			end
		end
		self.List:set(sorted(list))
		self.Loaded:set(true)
	else
		problem = if ok then "The server didn't send them." else failure(ok, result)
		self.Failed:set(problem)
	end
	local waiting = self._waiting
	self._waiting = nil
	for _, thread in waiting do
		-- Unless it was cancelled meanwhile
		if coroutine.status(thread) == "suspended" then
			task.spawn(thread, problem == nil, problem)
		end
	end
	return problem == nil, problem
end

function Scripts:Get(name: string)
	for _, entry in self.List:get() do
		if entry.Name == name then
			return entry
		end
	end
	return nil
end

--[[
	Yields. Returns an error message if it failed. isNew is true when name isn't the name the script was
	saved under (its first save, or Save as), so the server refuses it if another script has that name
	instead of replacing that script.
]]
function Scripts:Save(name: string, source: string, isNew: boolean?): string?
	local problem = failure(Server.invoke("SaveScript", name, source, isNew == true))
	if problem then
		return problem
	end
	local list = {}
	for _, entry in self.List:get() do
		if entry.Name ~= name then
			table.insert(list, entry)
		end
	end
	table.insert(list, { Name = name, Source = source })
	self.List:set(sorted(list))
	return nil
end

--- Yields. Returns an error message if it failed.
function Scripts:Rename(name: string, newName: string): string?
	local problem = failure(Server.invoke("RenameScript", name, newName))
	if problem then
		return problem
	end
	local list = {}
	for _, entry in self.List:get() do
		table.insert(list, if entry.Name == name then { Name = newName, Source = entry.Source } else entry)
	end
	self.List:set(sorted(list))
	return nil
end

--- Yields. Returns an error message if it failed.
function Scripts:Delete(name: string): string?
	local problem = failure(Server.invoke("DeleteScript", name))
	if problem then
		return problem
	end
	local list = {}
	for _, entry in self.List:get() do
		if entry.Name ~= name then
			table.insert(list, entry)
		end
	end
	self.List:set(list)
	return nil
end

return Scripts
