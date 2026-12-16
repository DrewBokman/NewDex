local RunService = game:GetService("RunService")

local New = require(script.Parent.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Parent.Theme)

local LIMIT = 200

-- Whether a GUI object is drawn: it's still in its ScreenGui, which is on, and it and its ancestors in it are visible
local function isDrawn(object: GuiObject, layer: LayerCollector): boolean
	if not layer.Enabled then
		return false
	end
	local current: Instance? = object
	while current and current ~= layer do
		if current:IsA("GuiObject") and not current.Visible then
			return false
		end
		current = current.Parent
	end
	return current == layer
end

--[[
	Outlines the selected parts and GUI objects. parent is the PlayerGui.
	GUI in a SurfaceGui or BillboardGui outlines the part it's shown on, as its position isn't on the screen.
]]
return function(scope, parent: Instance, selection, settings)
	-- Not named like Dex's own UI, so an outline over the Explorer doesn't take its keys and drops
	local gui = New(scope, "ScreenGui", { Name = "NewDex_SelectionVisuals", DisplayOrder = 101000, Parent = parent })
	local visuals = scope:Child()

	local function box(adornee: PVInstance)
		New(visuals, "SelectionBox", {
			Adornee = adornee,
			Color3 = Theme.color("Accent"),
			LineThickness = 0.03,
			Parent = gui,
		})
	end

	scope:Add(selection.Items:onChange(function(items)
		visuals:Clear()
		local boxed = {}
		for index = 1, math.min(#items, LIMIT) do
			local instance = items[index]
			if typeof(instance) ~= "Instance" then
				instance = instance.Instance
			end
			if not instance then
				continue
			elseif instance:IsA("GuiObject") and settings.Explorer.GuiSelectionBox then
				local layer = instance:FindFirstAncestorWhichIsA("LayerCollector")
				if layer and layer:IsA("ScreenGui") and layer:IsDescendantOf(parent) then
					local outline = New(visuals, "Frame", { Parent = gui }, {
						New(visuals, "UIStroke", { Color = Theme.color("Accent"), Thickness = 1 }),
					})
					visuals:Connect(RunService.RenderStepped, function()
						outline.Visible = isDrawn(instance, layer)
						outline.Position = UDim2.fromOffset(instance.AbsolutePosition.X, instance.AbsolutePosition.Y)
						outline.Size = UDim2.fromOffset(instance.AbsoluteSize.X, instance.AbsoluteSize.Y)
					end)
				elseif layer and (layer:IsA("SurfaceGui") or layer:IsA("BillboardGui")) then
					local adornee = (layer :: any).Adornee or layer.Parent
					if adornee and adornee:IsA("Attachment") then
						adornee = adornee.Parent
					end
					if adornee and adornee:IsA("BasePart") and not boxed[adornee] then
						boxed[adornee] = true
						box(adornee)
					end
				end
			elseif
				instance:IsA("PVInstance")
				and not instance:IsA("WorldRoot")
				and not instance:IsA("Terrain")
				and settings.Explorer.PartSelectionBox
				and not boxed[instance]
			then
				boxed[instance] = true
				box(instance)
			end
		end
	end))
end
