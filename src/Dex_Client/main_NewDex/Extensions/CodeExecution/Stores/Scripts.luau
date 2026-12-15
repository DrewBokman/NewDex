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
		Loaded = State.value(false),
		_loading = false,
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

--- Yields. Only loads once.
function Scripts:Load()
	if self._loading or self.Loaded:get() then
		return
	end
	self._loading = true
	local ok, result = Server.invoke("ListScripts")
	self._loading = false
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
		warn(`Dex couldn't load your saved scripts: {failure(ok, result)}`)
	end
end

function Scripts:Get(name: string)
	for _, entry in self.List:get() do
		if entry.Name == name then
			return entry
		end
	end
	return nil
end

--- Yields. Returns an error message if it failed.
function Scripts:Save(name: string, source: string): string?
	local problem = failure(Server.invoke("SaveScript", name, source))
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
