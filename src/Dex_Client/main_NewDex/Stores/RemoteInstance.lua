-- Stands in for an instance on the server, which might not exist on this client

local RemoteInstance = {}
RemoteInstance.__index = RemoteInstance

-- [id] = RemoteInstance. Weak, so instances the trees, selection and properties no longer hold can be
-- collected, with the client instances they point to. Those that are shown are always held.
local function newRegistry()
	return setmetatable({}, { __mode = "v" })
end

local registry = newRegistry()
local classes = {}

RemoteInstance.__tostring = function(self)
	return self.Name
end

function RemoteInstance.setClasses(apiClasses)
	classes = apiClasses
end

--- Called when the server drops our ids
function RemoteInstance.reset()
	registry = newRegistry()
end

--- The RemoteInstance with an id, or nil if there's none or nothing uses it anymore
function RemoteInstance.byId(id: number)
	return registry[id]
end

--- Creates the game itself, which contains everything else.
function RemoteInstance.root(id: number)
	local root = setmetatable({ Id = id, Name = "game", ClassName = "DataModel", HasChildren = true }, RemoteInstance)
	registry[id] = root
	return root
end

--- description comes from ServerContext's describe
function RemoteInstance.from(description)
	local id = description[1]
	local self = registry[id]
	if not self then
		self = setmetatable({ Id = id }, RemoteInstance)
		registry[id] = self
	end
	self.Name = description[2]
	self.ClassName = description[3]
	self.HasChildren = description[4]
	self.Parent = registry[description[5]]
	self.Enabled = description[6]
	self.Instance = description[7] -- nil unless it's replicated to this client
	return self
end

--- Returns the last instance of the chain
function RemoteInstance.fromChain(chain)
	local last
	for _, description in chain do
		last = RemoteInstance.from(description)
	end
	return last
end

function RemoteInstance.is(value): boolean
	return type(value) == "table" and getmetatable(value) == RemoteInstance
end

--- Returns whether the instance is of a class or one that inherits from it.
function RemoteInstance:IsA(className: string): boolean
	local class = classes[self.ClassName]
	while class do
		if class.Name == className then
			return true
		end
		class = class.Superclass
	end
	return false
end

function RemoteInstance:GetFullName(): string
	local names, current = {}, self
	while current and current.ClassName ~= "DataModel" do
		table.insert(names, 1, current.Name)
		current = current.Parent
	end
	return table.concat(names, ".")
end

return RemoteInstance
