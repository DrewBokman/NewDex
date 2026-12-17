--!strict
-- Like a Maid: cleans up instances, connections, threads and other scopes

local Scope = {}
Scope.__index = Scope

type Data = {
	_objects: { [any]: true },
	_destroyed: boolean,
	_parent: any, -- The scope this one is a child of, or nil
}
type Self = typeof(setmetatable({} :: Data, Scope))

-- What a scope offers. A plain table type, so a scope can be given where a module asks only for some of these.
export type Scope = {
	Add: <T>(self: Scope, object: T) -> T,
	Connect: (self: Scope, event: any, handler: (...any) -> ...any) -> RBXScriptConnection,
	Child: (self: Scope) -> Scope,
	IsDestroyed: (self: Scope) -> boolean,
	Clear: (self: Scope) -> (),
	Destroy: (self: Scope) -> (),
}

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
	return setmetatable({ _objects = {}, _destroyed = false, _parent = nil } :: Data, Scope) :: any
end

--- Cleans object up with the scope, and returns it. Cleans up immediately if the scope is already destroyed
function Scope.Add<T>(self: Self, object: T): T
	if self._destroyed then
		cleanup(object)
	else
		self._objects[object :: any] = true
	end
	return object
end

function Scope.Connect(self: Self, event: any, handler: (...any) -> ...any): RBXScriptConnection
	return self:Add(event:Connect(handler))
end

--- Destroyed with its parent, if not earlier
function Scope.Child(self: Self): Scope
	local child: Self = Scope.new() :: any
	child._parent = self
	return self:Add(child) :: any
end

function Scope.IsDestroyed(self: Self): boolean
	return self._destroyed
end

--- Like Destroy, but the scope can be used again
function Scope.Clear(self: Self)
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
function Scope.Destroy(self: Self)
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
