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

--[[
	Turns a position in AbsolutePosition's space, such as Input.pointer(), InputObject.Position or
	another object's AbsolutePosition, into an offset inside parent. Dex's ScreenGuis ignore the GUI
	inset, so their offsets start above the space AbsolutePosition is measured in.
]]
function Input.toOffset(parent: GuiBase2d, position: Vector2): Vector2
	return Vector2.new(position.X, position.Y) - parent.AbsolutePosition
end

-- Keys that work as Ctrl in Dex's shortcuts: Ctrl, and on a Mac ⌘, which Roblox calls Super
local CTRL_KEYS = {
	Enum.KeyCode.LeftControl,
	Enum.KeyCode.RightControl,
	Enum.KeyCode.LeftSuper,
	Enum.KeyCode.RightSuper,
	Enum.KeyCode.LeftMeta,
	Enum.KeyCode.RightMeta,
}

--- Whether Ctrl, or ⌘ on a Mac, is held: Dex's shortcuts take either, so ⌘Z undoes and ⌘A selects all
function Input.isCtrlDown(): boolean
	for _, key in CTRL_KEYS do
		if UserInputService:IsKeyDown(key) then
			return true
		end
	end
	return false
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
