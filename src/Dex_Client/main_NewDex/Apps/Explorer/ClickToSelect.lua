local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local RANGE = 5000 -- Studs a tap looks into the world

local OUTLINES = "NewDex_SelectionVisuals" -- Where Dex highlights what's selected, which clicks go through

local function screenName(object: Instance): string
	local layer = object:FindFirstAncestorWhichIsA("LayerCollector")
	return if layer then layer.Name else ""
end

-- Dex's own ScreenGuis, which clicks never select from
local function isDex(object: Instance): boolean
	local name = screenName(object)
	return string.sub(name, 1, 4) == "Dex_" or string.sub(name, 1, 7) == "NewDex_"
end

-- Whether a GUI object can be seen where it was clicked, so an invisible frame over the screen doesn't take
-- every click from the world
local function isSeen(object: GuiObject): boolean
	if object:IsA("GuiButton") or object:IsA("TextBox") then
		return true
	elseif object.BackgroundTransparency < 1 then
		return true
	elseif object:IsA("TextLabel") and object.Text ~= "" and object.TextTransparency < 1 then
		return true
	elseif (object:IsA("ImageLabel") or object:IsA("ViewportFrame")) and (object :: any).ImageTransparency ~= 1 then
		return true
	end
	return false
end

--[[
	The game's own GUI object at a screen position: the frontmost one that can be seen. Returns nil, false if
	there's none, and nil, true if Dex's own UI is in front, so the click was on Dex.
]]
local function guiAt(position: Vector2 | Vector3): (GuiObject?, boolean)
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return nil, false
	end
	local ok, objects = pcall(function()
		return playerGui:GetGuiObjectsAtPosition(position.X, position.Y)
	end)
	if not ok then
		return nil, false
	end
	for _, object in objects do
		if screenName(object) == OUTLINES then
			continue -- A highlight over something selected: what's under it is clicked
		elseif isDex(object) then
			return nil, true
		elseif isSeen(object) then
			return object, false
		end
	end
	return nil, false
end

--[[
	When the setting is on, selects what's clicked or tapped: the game's own UI if it's there, otherwise the
	part in the world. Clicks on Dex itself select nothing.
]]
return function(scope, contexts, settings)
	local mouse = Players.LocalPlayer:GetMouse()

	-- Returns true if the click was on UI, Dex's or the game's
	local function selectGui(position): boolean
		local object, onDex = guiAt(position)
		if object then
			contexts:Select(object)
		end
		return object ~= nil or onDex
	end

	scope:Connect(UserInputService.InputBegan, function(input, processed)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 or not settings.Explorer.ClickToSelect then
			return
		end
		if selectGui(input.Position) or processed then
			return
		end
		local target = mouse.Target
		if target then
			contexts:Select(target)
		end
	end)
	-- Taps come as touches rather than MouseButton1. processed is true for taps on buttons and other UI.
	scope:Connect(UserInputService.TouchTap, function(positions, processed)
		local camera = Workspace.CurrentCamera
		local position = positions[1]
		if not settings.Explorer.ClickToSelect or not camera or not position then
			return
		end
		if selectGui(position) or processed then
			return
		end
		local ray = camera:ScreenPointToRay(position.X, position.Y)
		local result = Workspace:Raycast(ray.Origin, ray.Direction * RANGE)
		if result then
			contexts:Select(result.Instance)
		end
	end)
end
