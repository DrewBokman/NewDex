--!strict
-- Reads and writes instances for Properties

local Scope = require(script.Parent.Parent.Core.Scope)

local ClientAccess = {}

--- Nothing to load on the client
function ClientAccess.prepare(_items: { Instance }, callback: () -> ())
	callback()
end

--- Returns success and the value
function ClientAccess.read(object: Instance, name: string): (boolean, any)
	return pcall(function(): any
		return (object :: any)[name]
	end)
end

function ClientAccess.attribute(object: Instance, name: string): any
	return object:GetAttribute(name)
end

function ClientAccess.attributes(object: Instance): { [string]: any }
	return object:GetAttributes()
end

function ClientAccess.tags(object: Instance): { string }
	return object:GetTags()
end

function ClientAccess.observe(
	scope: Scope.Scope,
	object: Instance,
	name: string,
	isAttribute: boolean,
	callback: () -> ()
)
	local ok, event = pcall(function(): RBXScriptSignal
		if isAttribute then
			return object:GetAttributeChangedSignal(name)
		end
		return object:GetPropertyChangedSignal(name)
	end)
	if ok then
		scope:Connect(event, callback)
	end
end

function ClientAccess.observeAttributes(scope: Scope.Scope, object: Instance, callback: (name: string) -> ())
	scope:Connect(object.AttributeChanged, callback)
end

--- Can fail if only the server is allowed to change it
function ClientAccess.change(callback: () -> ())
	pcall(callback :: any)
end

return ClientAccess
