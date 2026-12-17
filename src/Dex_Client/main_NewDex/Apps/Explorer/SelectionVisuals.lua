local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")

local Motion = require(script.Parent.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Parent.Core.New)
local Theme = require(script.Parent.Parent.Parent.Theme)

local LIMIT = 200
local FILL = 0.82 -- How much of a selected GUI object shows through its highlight
local FLASH = 0.45 -- How strong the highlight is as it appears
local HIDDEN_STROKE = 0.55 -- A selected GUI object that isn't drawn gets only a faint outline where it would be
-- Above every other ScreenGui, as games can put theirs very high
local DISPLAY_ORDER = 2_000_000_000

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

-- What's on the screen for something in StarterGui: the copy of it in the PlayerGui, found by its path, or nil.
-- Anything else is itself.
local function shown(instance: Instance, playerGui: Instance): Instance?
	if not instance:IsDescendantOf(StarterGui) then
		return instance
	end
	local path = {}
	local current = instance
	while current and current ~= StarterGui do
		table.insert(path, 1, current.Name)
		current = current.Parent
	end
	local found = playerGui
	for _, name in path do
		found = found:FindFirstChild(name)
		if not found then
			return nil
		end
	end
	return found
end

-- The box a ScreenGui's UI covers, from the GUI objects directly in it, as its top left and size, or nil if it
-- has none
local function contentBox(screen: Instance): (Vector2?, Vector2?)
	local low, high = nil, nil
	for _, child in screen:GetChildren() do
		if child:IsA("GuiObject") then
			local from, to = child.AbsolutePosition, child.AbsolutePosition + child.AbsoluteSize
			low = if low then Vector2.new(math.min(low.X, from.X), math.min(low.Y, from.Y)) else from
			high = if high then Vector2.new(math.max(high.X, to.X), math.max(high.Y, to.Y)) else to
		end
	end
	if not low or not high then
		return nil, nil
	end
	return low, high - low
end

--[[
	Outlines the selected parts and GUI objects, and the UI in selected ScreenGuis: a ScreenGui with no UI in it
	isn't outlined. parent is the PlayerGui.
	A GUI object that isn't drawn (hidden, or in a ScreenGui that's off) gets a faint outline where it would be.
	UI selected in StarterGui is outlined where the player's copy of it is shown.
	GUI in a SurfaceGui or BillboardGui outlines the part it's shown on, as its position isn't on the screen.
]]
return function(scope, parent: Instance, selection, settings)
	-- Not named like Dex's own UI, so an outline over the Explorer doesn't take its keys and drops
	-- It covers the whole screen; outlines are placed relative to its corner (see highlight)
	local gui = New(scope, "ScreenGui", {
		Name = "NewDex_SelectionVisuals",
		DisplayOrder = DISPLAY_ORDER,
		IgnoreGuiInset = true,
		Parent = parent,
	})
	local visuals = scope:Child()

	local function box(adornee: PVInstance)
		New(visuals, "SelectionBox", {
			Name = "PartOutline",
			Adornee = adornee,
			Color3 = Theme.color("Accent"),
			LineThickness = 0.03,
			Parent = gui,
		})
	end

	--[[
		Tinted boxes with an outline, each over a GUI object or a whole ScreenGui (its target), in its ScreenGui
		(its layer). They're kept and reused: when the selection changes, each one slides quickly to its new
		target. One that appears flashes, and each follows its target as it moves.
	]]
	local slots = {}
	local used = 0

	-- Where a slot's target is on the screen, as position and size, or nil when there's nothing to outline
	local function place(slot): (UDim2?, UDim2?)
		local target = slot.Target
		local at, size = target.AbsolutePosition, target.AbsoluteSize
		if target:IsA("ScreenGui") then
			at, size = contentBox(target)
			if not at or not size then
				return nil, nil
			end
		end
		-- AbsolutePosition is in one space for every ScreenGui, whatever its insets, so the outline goes where
		-- the object is relative to this ScreenGui's own corner
		at -= gui.AbsolutePosition
		return UDim2.fromOffset(at.X, at.Y), UDim2.fromOffset(math.max(size.X, 2), math.max(size.Y, 2))
	end

	local function follow(slot)
		local outline = slot.Outline
		local drawn = if slot.Target:IsA("GuiObject") then isDrawn(slot.Target, slot.Layer) else slot.Layer.Enabled
		if drawn ~= slot.Drawn then
			if drawn then
				-- Flashes when it appears
				Motion.set(outline, { BackgroundTransparency = FLASH })
				Motion.to(outline, Motion.Slow, { BackgroundTransparency = FILL })
			else
				Motion.stop(outline)
				outline.BackgroundTransparency = 1
			end
			slot.Stroke.Transparency = if drawn then 0 else HIDDEN_STROKE
			slot.Drawn = drawn
		end
		local position, size = place(slot)
		-- A ScreenGui's UI may come and go
		outline.Visible = position ~= nil
		if position and not slot.Moving then
			outline.Position = position
			outline.Size = size
		end
	end

	local function highlight(target: GuiBase2d, layer: ScreenGui)
		used += 1
		local slot = slots[used]
		if not slot then
			local stroke = New(scope, "UIStroke", { Color = Theme.color("Accent"), Thickness = 2 })
			local corner = New(scope, "UICorner", { CornerRadius = UDim.new(0, 0) })
			slot = {
				Stroke = stroke,
				Corner = corner,
				Outline = New(scope, "Frame", {
					Name = "Outline",
					BackgroundColor3 = Theme.color("Accent"),
					BackgroundTransparency = 1,
					Visible = false,
					Parent = gui,
				}, { stroke, corner }),
			}
			slots[used] = slot
		end
		local shownBefore = slot.Target ~= nil and slot.Outline.Visible
		slot.Target, slot.Layer = target, layer
		local corner = target:FindFirstChildOfClass("UICorner")
		local radius = if corner then corner.CornerRadius else UDim.new(0, 0)
		local position, size = place(slot)
		if shownBefore and position then
			-- Slides from where it was to its new target, its corners rounding to match
			slot.Moving = true
			Motion.to(slot.Outline, Motion.Fast, { Position = position, Size = size }, function()
				slot.Moving = false
			end, "Move")
			Motion.to(slot.Corner, Motion.Fast, { CornerRadius = radius }, nil, "Move")
		else
			slot.Moving = false
			Motion.stop(slot.Outline, "Move")
			Motion.set(slot.Corner, { CornerRadius = radius }, "Move")
			slot.Drawn = nil -- Flashes as it appears
		end
		follow(slot)
	end

	scope:Connect(RunService.RenderStepped, function()
		for index = 1, used do
			follow(slots[index])
		end
	end)

	scope:Add(selection.Items:onChange(function(items)
		visuals:Clear()
		used = 0
		local boxed = {}
		for index = 1, math.min(#items, LIMIT) do
			local instance = items[index]
			if typeof(instance) ~= "Instance" then
				instance = instance.Instance
			end
			if instance and (instance:IsA("GuiBase2d")) then
				instance = shown(instance, parent) -- UI in StarterGui is outlined where its copy is shown
			end
			if not instance then
				continue
			elseif instance:IsA("ScreenGui") and settings.Explorer.GuiSelectionBox then
				if instance:IsDescendantOf(parent) and contentBox(instance) then
					highlight(instance, instance)
				end
			elseif instance:IsA("GuiObject") and settings.Explorer.GuiSelectionBox then
				local layer = instance:FindFirstAncestorWhichIsA("LayerCollector")
				if layer and layer:IsA("ScreenGui") and layer:IsDescendantOf(parent) then
					highlight(instance, layer)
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
		-- The ones not needed now
		for index = used + 1, #slots do
			local slot = slots[index]
			slot.Target, slot.Layer, slot.Moving = nil, nil, false
			Motion.stop(slot.Outline, "Move")
			slot.Outline.Visible = false
		end
	end))
end
