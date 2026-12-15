-- Previews a sound without touching the instance

local New = require(script.Parent.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Parent.Core.State)

local SoundPreview = {}
SoundPreview.__index = SoundPreview

--- Stops when the sound is deselected
function SoundPreview.new(scope, parent: Instance, properties, selection)
	local self = setmetatable({
		Playing = State.value(nil),
		_properties = properties,
		_loaded = nil,
		_sound = New(scope, "Sound", { Name = "Dex_SoundPreview", Parent = parent }),
	}, SoundPreview)

	scope:Connect(self._sound.Ended, function()
		self._sound.TimePosition = 0
		self.Playing:set(nil)
	end)
	scope:Add(selection.Items:onChange(function(items)
		if self._loaded and not table.find(items, self._loaded) then
			self._loaded = nil
			self._sound:Stop()
			self.Playing:set(nil)
		end
	end))
	return self
end

-- Keeps the position if it's the same sound
function SoundPreview:_load(instance)
	local sound, properties = self._sound, self._properties
	local isSound = instance:IsA("Sound")
	local id = properties:Get(instance, if isSound then "SoundId" else "Asset") or ""
	if self._loaded ~= instance or sound.SoundId ~= id then
		sound:Stop()
		sound.SoundId = id
		sound.TimePosition = 0
		self._loaded = instance
	end
	sound.PlaybackSpeed = properties:Get(instance, "PlaybackSpeed") or 1
	sound.Volume = properties:Get(instance, "Volume") or 0.5

	-- Copy effects too
	for _, effect in sound:GetChildren() do
		effect:Destroy()
	end
	local localInstance = if typeof(instance) == "Instance" then instance else instance.Instance
	if localInstance then
		for _, effect in localInstance:GetChildren() do
			local copy = effect:IsA("SoundEffect") and effect:Clone()
			if copy then
				copy.Parent = sound
			end
		end
	end
end

function SoundPreview:Toggle(instance)
	if self.Playing:get() == instance then
		self._sound:Pause()
		self.Playing:set(nil)
		return
	end
	self:_load(instance)
	self._sound:Resume()
	self.Playing:set(instance)
end

--- position is 0 to 1
function SoundPreview:Seek(instance, position: number)
	self:_load(instance)
	self._sound.TimePosition = math.clamp(position, 0, 1) * self._sound.TimeLength
end

--- Returns position (0 to 1) and length in seconds
function SoundPreview:GetProgress(instance): (number, number)
	local length = self._sound.TimeLength
	if self._loaded ~= instance or length <= 0 then
		return 0, 0
	end
	return math.clamp(self._sound.TimePosition / length, 0, 1), length
end

return SoundPreview
