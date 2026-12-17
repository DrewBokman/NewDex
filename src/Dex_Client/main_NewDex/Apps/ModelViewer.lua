local RunService = game:GetService("RunService")

local IconButton = require(script.Parent.Parent.Components.IconButton)
local Input = require(script.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Components.Label)
local Menu = require(script.Parent.Parent.Components.Menu)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local FIELD_OF_VIEW = 50
local ROTATION_SPEED = 0.6
local REFRESH_INTERVAL = 0.5
local PART_LIMIT = 20000

-- Characters aren't archivable, so clone their children instead
local function cloneModel(instance: Instance): Model?
	local clone
	if instance.Archivable then
		clone = instance:Clone()
	elseif instance:IsA("Model") then
		clone = Instance.new("Model")
		clone.Name = instance.Name
		for _, child in instance:GetChildren() do
			local copy = child:Clone()
			if copy then
				copy.Parent = clone
			end
		end
	end
	if not clone then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = "ViewedModel"
	for _, descendant in clone:GetDescendants() do
		if descendant:IsA("LuaSourceContainer") then
			descendant:Destroy()
		end
	end
	clone.Parent = model
	return model
end

--[[
	What the app is given: the instance to show, the ScreenGui for its menu, a way to get an instance's path
	for its menu, and a way to close its window
]]
export type Context = {
	Viewed: State.State<Instance?>,
	Overlay: ScreenGui,
	GetPath: (instance: Instance) -> string,
	Close: () -> (),
}

return function(scope, content: Frame, context: Context)
	local viewed = context.Viewed
	local autoRotate, autoRefresh, locked = State.value(true), State.value(false), State.value(false)
	local rotationX, rotationY, zoom = -0.3, 0.6, 1
	local center, radius = Vector3.zero, 1
	local drags = 0 -- Pointers held down on the viewer

	local camera = New(scope, "Camera", { Name = "ViewerCamera", FieldOfView = FIELD_OF_VIEW })
	local viewport = New(scope, "ViewportFrame", {
		Name = "Viewport",
		Ambient = Color3.fromRGB(170, 170, 170),
		BackgroundTransparency = 1,
		CurrentCamera = camera,
		LightColor = Color3.fromRGB(220, 220, 220),
		LightDirection = Vector3.new(-1, -1.5, -1),
		Size = UDim2.fromScale(1, 1),
		Parent = content,
	})
	local message = State.value("")
	local shown, watching = scope:Child(), scope:Child()

	local function show()
		shown:Clear()
		local instance = viewed:get()
		message:set(if instance then "" else "View a part or model from Explorer's menu")
		if not instance then
			return
		elseif #instance:GetDescendants() > PART_LIMIT then
			message:set("This model is too large to view")
			return
		end
		local model = cloneModel(instance)
		if not model or not model:FindFirstChildWhichIsA("BasePart", true) then
			if model then
				model:Destroy()
			end
			message:set("Nothing to display")
			return
		end
		shown:Add(model)
		model.Parent = viewport
		local pivot, size = model:GetBoundingBox()
		center, radius = pivot.Position, math.max(size.Magnitude / 2, 0.1)
	end
	scope:Add(viewed:observe(function(instance)
		zoom = 1
		watching:Clear()
		show()
		if instance then
			watching:Connect(instance.Destroying, function()
				task.defer(function()
					if viewed:get() == instance then
						viewed:set(nil)
					end
				end)
			end)
		end
	end))

	local sinceRefresh = 0
	scope:Connect(RunService.RenderStepped, function(delta)
		if not viewed:get() or not viewport.Parent then
			return
		end
		sinceRefresh += delta
		if autoRefresh:get() and sinceRefresh > REFRESH_INTERVAL then
			sinceRefresh = 0
			show()
		end
		if autoRotate:get() and (drags == 0 or locked:get()) then
			rotationY += ROTATION_SPEED * delta
		end
		-- The field of view is vertical, so a viewer taller than it's wide has to fit the model's width instead
		local size = viewport.AbsoluteSize
		local aspect = if size.X > 0 and size.Y > 0 then math.min(1, size.X / size.Y) else 1
		local halfAngle = math.atan(math.tan(math.rad(FIELD_OF_VIEW / 2)) * aspect)
		local distance = radius / math.sin(halfAngle) * 1.1 * zoom
		local rotation = CFrame.Angles(0, rotationY, 0) * CFrame.Angles(rotationX, 0, 0)
		camera.CFrame = CFrame.new(center) * rotation * CFrame.new(0, 0, distance)
		camera.Focus = CFrame.new(center)
	end)

	-- Zooms in by steps, or out for negative steps. Does nothing while the camera is locked.
	local function changeZoom(steps)
		if not locked:get() then
			zoom = math.clamp(zoom * 0.88 ^ steps, 0.02, 20)
		end
	end
	local function toggle(text, state)
		return {
			Text = if state:get() then `Disable {text}` else `Enable {text}`,
			OnActivated = function()
				state:set(not state:get())
			end,
		}
	end
	local function openMenu(position)
		local isViewing = viewed:get() ~= nil
		Menu.open(scope, context.Overlay, {
			Position = position,
			Items = {
				{ Text = "Refresh", Disabled = not isViewing, OnActivated = show },
				toggle("Auto Rotate", autoRotate),
				toggle("Auto Refresh", autoRefresh),
				{
					Text = if locked:get() then "Unlock Camera" else "Lock Camera",
					OnActivated = function()
						locked:set(not locked:get())
					end,
				},
				{ Divider = true },
				{
					Text = "Stop Viewing",
					Disabled = not isViewing,
					OnActivated = function()
						viewed:set(nil)
					end,
				},
				{ Text = "Close", OnActivated = context.Close },
			},
		})
	end

	local surface = New(scope, "TextButton", { Name = "DragSurface", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = content })
	-- Each pointer rotates by how far it moved since its last move, and only while it's the only one down,
	-- so two fingers pinching to zoom don't also turn the model
	scope:Connect(surface.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			openMenu(Input.pointer())
		elseif Input.isPrimary(input) then
			local last = input.Position
			drags += 1
			Input.drag(scope, input, function(position)
				local moved = position - last
				last = position
				if drags == 1 and not locked:get() then
					rotationY -= moved.X * 0.01
					rotationX = math.clamp(rotationX - moved.Y * 0.01, -math.pi / 2 + 0.05, math.pi / 2 - 0.05)
				end
			end, function()
				drags -= 1
			end)
		end
	end)
	scope:Connect(surface.InputChanged, function(input)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			changeZoom(input.Position.Z * (if Input.isShiftDown() then 4 else 1))
		end
	end)
	scope:Connect(surface.TouchPinch, function(_, scale, velocity)
		if scale then
			changeZoom(velocity * 0.1)
		end
	end)

	local function button(name, text, offset, onActivated)
		IconButton(scope, {
			OnActivated = onActivated,
			Props = { Name = name, Position = UDim2.new(1, offset, 0, 4), Text = text, ZIndex = 3, Parent = content },
		})
	end
	button("ZoomOutButton", "-", -84, function()
		changeZoom(-2)
	end)
	button("ZoomInButton", "+", -58, function()
		changeZoom(2)
	end)
	button("MenuButton", "…", -32, function()
		openMenu(Input.pointer())
	end)

	Label(scope, {
		Name = "Message",
		Size = UDim2.fromScale(1, 1),
		Text = message,
		TextColor3 = Theme.color("TextMuted"),
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = content,
	})
	Label(scope, {
		Name = "Path",
		Position = UDim2.new(0, 8, 1, -22),
		Size = UDim2.new(1, -30, 0, 18),
		Text = State.computed(scope, { viewed }, function(instance)
			return if instance then context.GetPath(instance) else ""
		end),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		ZIndex = 3,
		Parent = content,
	})
end
