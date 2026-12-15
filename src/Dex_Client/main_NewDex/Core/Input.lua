local UserInputService = game:GetService("UserInputService")

local Input = {}

function Input.isPrimary(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

function Input.isMove(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

function Input.isWithin(object: GuiObject, position: Vector2 | Vector3): boolean
	local offset = Vector2.new(position.X, position.Y) - object.AbsolutePosition
	local size = object.AbsoluteSize
	return offset.X >= 0 and offset.Y >= 0 and offset.X < size.X and offset.Y < size.Y
end

--- True if nothing else from Dex covers the object at that position
function Input.isTopmost(object: GuiObject, position: Vector2 | Vector3): boolean
	local screen = object:FindFirstAncestorOfClass("ScreenGui")
	local root = screen and screen.Parent
	if not root or not root:IsA("BasePlayerGui") then
		return false
	end
	for _, found in root:GetGuiObjectsAtPosition(position.X, position.Y) do
		local owner = found:FindFirstAncestorOfClass("ScreenGui")
		if owner and string.find(owner.Name, "^Dex_") then
			return found == object or found:IsDescendantOf(object)
		end
	end
	return false
end

--- Returns the pointer position in the space of GuiObject.AbsolutePosition.
function Input.pointer(): Vector2
	return UserInputService:GetMouseLocation() - game:GetService("GuiService"):GetGuiInset()
end

function Input.isCtrlDown(): boolean
	return UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
		or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
		or UserInputService:IsKeyDown(Enum.KeyCode.LeftMeta)
		or UserInputService:IsKeyDown(Enum.KeyCode.RightMeta)
end

function Input.isShiftDown(): boolean
	return UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
end

--- Calls onMove(position, delta) until released, then onEnd(position)
function Input.drag(scope, start: InputObject, onMove, onEnd)
	local dragScope = scope:Child()
	local origin = start.Position

	dragScope:Connect(UserInputService.InputChanged, function(input)
		local isTouch = start.UserInputType == Enum.UserInputType.Touch
		if Input.isMove(input) and (not isTouch or input == start) then
			onMove(input.Position, input.Position - origin)
		end
	end)
	dragScope:Connect(UserInputService.InputEnded, function(input)
		-- Other fingers don't end a touch
		local isMouse = start.UserInputType ~= Enum.UserInputType.Touch
		if input == start or (isMouse and input.UserInputType == start.UserInputType) then
			dragScope:Destroy()
			if onEnd then
				onEnd(input.Position)
			end
		end
	end)
end

return Input
