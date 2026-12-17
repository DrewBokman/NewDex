--!strict
-- Stands in for an instance on the server, which might not exist on this client

local Signal = require(script.Parent.Parent.Core.Signal)

local RemoteInstance = {}
RemoteInstance.__index = RemoteInstance

-- What IsA reads of the API's classes
type Class = { Name: string, Superclass: Class? }

type Data = {
	Id: number,
	Name: string,
	ClassName: string,
	HasChildren: boolean,
	Parent: RemoteInstance?,
	Enabled: boolean?, -- For scripts: whether they're enabled
	Instance: Instance?, -- The instance on this client, if it's replicated
	Data: Fetched?, -- What ServerAccess last fetched of it
	Changed: Signal.Signal?, -- ServerAccess fires it with (name, isAttribute) when a fetched value changes
}

-- What ServerAccess fetched of an instance: its property values, the properties that couldn't be read,
-- and its attributes and tags
export type Fetched = {
	Values: { [string]: any },
	Failed: { [string]: boolean },
	Attributes: { [string]: any },
	Tags: { string },
}
export type RemoteInstance = typeof(setmetatable({} :: Data, RemoteInstance))

--[[
	How ServerContext's describe sends an instance: { Id, Name, ClassName, HasChildren, ParentId, Enabled,
	Instance }
]]
export type Description = { any }

-- [id] = RemoteInstance. Weak, so instances the trees, selection and properties no longer hold can be
-- collected, with the client instances they point to. Those that are shown are always held.
local function newRegistry(): { [number]: RemoteInstance }
	return setmetatable({}, { __mode = "v" }) :: any
end

local registry = newRegistry()
local classes: { [string]: Class } = {}

RemoteInstance.__tostring = function(self: RemoteInstance): string
	return self.Name
end

function RemoteInstance.setClasses(apiClasses: { [string]: Class })
	classes = apiClasses
end

--- Called when the server drops our ids
function RemoteInstance.reset()
	registry = newRegistry()
end

--- The RemoteInstance with an id, or nil if there's none or nothing uses it anymore
function RemoteInstance.byId(id: number): RemoteInstance?
	return registry[id]
end

--- Creates the game itself, which contains everything else.
function RemoteInstance.root(id: number): RemoteInstance
	local root: RemoteInstance = setmetatable({ Id = id, Name = "game", ClassName = "DataModel", HasChildren = true } :: Data, RemoteInstance)
	registry[id] = root
	return root
end

--- description comes from ServerContext's describe
function RemoteInstance.from(description: Description): RemoteInstance
	local id = description[1]
	local self: RemoteInstance? = registry[id]
	if not self then
		local new: RemoteInstance = setmetatable({ Id = id } :: any, RemoteInstance)
		registry[id] = new
		self = new
	end
	assert(self)
	self.Name = description[2]
	self.ClassName = description[3]
	self.HasChildren = description[4]
	self.Parent = registry[description[5]]
	self.Enabled = description[6]
	self.Instance = description[7] -- nil unless it's replicated to this client
	return self
end

--- Returns the last instance of the chain
function RemoteInstance.fromChain(chain: { Description }): RemoteInstance?
	local last: RemoteInstance? = nil
	for _, description in chain do
		last = RemoteInstance.from(description)
	end
	return last
end

function RemoteInstance.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == RemoteInstance
end

--- Returns whether the instance is of a class or one that inherits from it.
function RemoteInstance.IsA(self: RemoteInstance, className: string): boolean
	local class: Class? = classes[self.ClassName]
	while class do
		if class.Name == className then
			return true
		end
		class = class.Superclass
	end
	return false
end

function RemoteInstance.GetFullName(self: RemoteInstance): string
	local names: { string }, current: RemoteInstance? = {}, self
	while current and current.ClassName ~= "DataModel" do
		table.insert(names, 1, current.Name)
		current = current.Parent
	end
	return table.concat(names, ".")
end

return RemoteInstance
