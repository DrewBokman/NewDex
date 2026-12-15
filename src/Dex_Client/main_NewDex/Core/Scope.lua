-- Like a Maid: cleans up instances, connections, threads and other scopes

local Scope = {}
Scope.__index = Scope

local function cleanup(object)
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

function Scope.new()
	return setmetatable({ _objects = {}, _destroyed = false }, Scope)
end

--- Cleans up immediately if the scope is already destroyed
function Scope:Add(object)
	if self._destroyed then
		cleanup(object)
	else
		self._objects[object] = true
	end
	return object
end

function Scope:Connect(event, handler)
	return self:Add(event:Connect(handler))
end

--- Destroyed with its parent, if not earlier
function Scope:Child()
	local child = Scope.new()
	child._parent = self
	return self:Add(child)
end

function Scope:IsDestroyed(): boolean
	return self._destroyed
end

--- Like Destroy, but the scope can be used again
function Scope:Clear()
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
function Scope:Destroy()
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
