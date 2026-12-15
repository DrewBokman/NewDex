-- Reads and writes instances for Properties

local ClientAccess = {}

--- Nothing to load on the client
function ClientAccess.prepare(_items, callback)
	callback()
end

--- Returns success and the value
function ClientAccess.read(object, name: string): (boolean, any)
	return pcall(function()
		return object[name]
	end)
end

function ClientAccess.attribute(object, name: string)
	return object:GetAttribute(name)
end

function ClientAccess.attributes(object)
	return object:GetAttributes()
end

function ClientAccess.tags(object)
	return object:GetTags()
end

function ClientAccess.observe(scope, object, name: string, isAttribute: boolean, callback)
	local ok, event = pcall(function()
		if isAttribute then
			return object:GetAttributeChangedSignal(name)
		end
		return object:GetPropertyChangedSignal(name)
	end)
	if ok then
		scope:Connect(event, callback)
	end
end

function ClientAccess.observeAttributes(scope, object, callback)
	scope:Connect(object.AttributeChanged, callback)
end

--- Can fail if only the server is allowed to change it
function ClientAccess.change(callback)
	pcall(callback)
end

return ClientAccess
