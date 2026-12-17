--!strict
-- Like a Maid: cleans up instances, connections, threads and other scopes

local Scope = {}
Scope.__index = Scope

type Data = {
	_objects: { [any]: true },
	_destroyed: boolean,
	_parent: any, -- The scope this one is a child of, or nil
}
export type Scope = typeof(setmetatable({} :: Data, Scope))

-- An instance, a connection, a thread, a function to call, or anything with a Destroy method
local function cleanup(object: any)
	local kind = typeof(object)
	if kind == "function" then
		object()
	elseif kind == "RBXScriptConnection" then
		object:Disconnect()
	elseif kind == "thread" then
		pcall(task.cancel, object)
	else
		object:Destroy()
	end
end

function Scope.new(): Scope
	return setmetatable({ _objects = {}, _destroyed = false, _parent = nil } :: Data, Scope)
end

--- Cleans object up with the scope, and returns it. Cleans up immediately if the scope is already destroyed
function Scope.Add<T>(self: Scope, object: T): T
	if self._destroyed then
		cleanup(object)
	else
		self._objects[object :: any] = true
	end
	return object
end

function Scope.Connect(self: Scope, event: any, handler: (...any) -> ...any): RBXScriptConnection
	return self:Add(event:Connect(handler))
end

--- Destroyed with its parent, if not earlier
function Scope.Child(self: Scope): Scope
	local child = Scope.new()
	child._parent = self
	return self:Add(child)
end

function Scope.IsDestroyed(self: Scope): boolean
	return self._destroyed
end

--- Like Destroy, but the scope can be used again
function Scope.Clear(self: Scope)
	local objects = self._objects
	self._objects = {}
	for object in objects do
		if typeof(object) == "table" then
			object._parent = nil
		end
		cleanup(object)
	end
end

--- Cleans up everything added to the scope
function Scope.Destroy(self: Scope)
	if self._destroyed then
		return
	end
	self._destroyed = true
	local parent = self._parent
	if parent then
		parent._objects[self] = nil
	end
	self:Clear()
end

return Scope
