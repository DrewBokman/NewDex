local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local RANGE = 5000 -- Studs a tap looks into the world

--- When the setting is on, selects the part that's clicked or tapped in the world.
return function(scope, contexts, settings)
	local mouse = Players.LocalPlayer:GetMouse()
	scope:Connect(UserInputService.InputBegan, function(input, processed)
		if
			processed
			or input.UserInputType ~= Enum.UserInputType.MouseButton1
			or not settings.Explorer.ClickToSelect
		then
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
		if processed or not settings.Explorer.ClickToSelect or not camera or not position then
			return
		end
		local ray = camera:ScreenPointToRay(position.X, position.Y)
		local result = Workspace:Raycast(ray.Origin, ray.Direction * RANGE)
		if result then
			contexts:Select(result.Instance)
		end
	end)
end
