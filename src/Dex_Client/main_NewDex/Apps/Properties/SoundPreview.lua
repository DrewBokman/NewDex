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
		_pendingSeek = nil, -- Where a seek asked to go (0 to 1) before the length was known
		_sound = New(scope, "Sound", { Name = "Dex_SoundPreview", Parent = parent }),
	}, SoundPreview)

	scope:Connect(self._sound.Ended, function()
		self._sound.TimePosition = 0
		self.Playing:set(nil)
	end)
	scope:Connect(self._sound.Loaded, function()
		self:_applySeek()
	end)
	scope:Add(selection.Items:onChange(function(items)
		if self._loaded and not table.find(items, self._loaded) then
			self._loaded = nil
			self._pendingSeek = nil
			self._sound:Stop()
			self.Playing:set(nil)
		end
	end))
	return self
end

--[[
	Loads the instance's sound, keeping the position if it's the same sound. A different sound stops what
	was playing. Its effects are copied when the sound changes, or when refreshEffects is true, so seeking
	doesn't rebuild them.
]]
function SoundPreview:_load(instance, refreshEffects: boolean?)
	local sound, properties = self._sound, self._properties
	local isSound = instance:IsA("Sound")
	local id = properties:Get(instance, if isSound then "SoundId" else "Asset") or ""
	local changed = self._loaded ~= instance or sound.SoundId ~= id
	if changed then
		sound:Stop()
		self.Playing:set(nil)
		sound.SoundId = id
		sound.TimePosition = 0
		self._loaded = instance
		self._pendingSeek = nil
	end
	sound.PlaybackSpeed = properties:Get(instance, "PlaybackSpeed") or 1
	sound.Volume = properties:Get(instance, "Volume") or 0.5
	if not changed and not refreshEffects then
		return
	end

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

--- Goes to the position a seek asked for, once the sound's length is known
function SoundPreview:_applySeek()
	local pending, length = self._pendingSeek, self._sound.TimeLength
	if pending and length > 0 then
		self._pendingSeek = nil
		self._sound.TimePosition = pending * length
	end
end

--- Plays the instance's sound, or pauses it if it's playing
function SoundPreview:Toggle(instance)
	if self.Playing:get() == instance then
		self._sound:Pause()
		self.Playing:set(nil)
		return
	end
	self:_load(instance, true)
	self._sound:Resume()
	self.Playing:set(instance)
end

--- Stops the preview if it's playing, for when it can't be seen anymore
function SoundPreview:Stop()
	if self.Playing:get() ~= nil then
		self._sound:Stop()
		self.Playing:set(nil)
	end
end

--- position is 0 to 1. Before the sound has loaded, it's remembered until the length is known.
function SoundPreview:Seek(instance, position: number)
	self:_load(instance)
	self._pendingSeek = math.clamp(position, 0, 1)
	self:_applySeek()
end

--- Returns position (0 to 1) and length in seconds. While nothing plays, the instance's sound is loaded if no
--- other is, so its length shows before it's played and follows changes to its id.
function SoundPreview:GetProgress(instance): (number, number)
	if self.Playing:get() == nil and (self._loaded == nil or self._loaded == instance) then
		self:_load(instance)
	end
	self:_applySeek()
	local length = self._sound.TimeLength
	if self._loaded ~= instance then
		return 0, 0
	elseif length <= 0 then
		return self._pendingSeek or 0, 0
	end
	return math.clamp(self._sound.TimePosition / length, 0, 1), length
end

return SoundPreview
