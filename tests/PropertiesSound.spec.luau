--!nocheck
-- Checks the Properties sound preview (Apps/Properties/SoundPreview) with a fake Sound: seeking before
-- the sound has loaded, effects while seeking, and stopping it.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")

local ROOT = "src/Dex_Client/main_NewDex"

local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(handler)
		local key = {}
		handlers[key] = handler
		local connection = {}
		function connection.Disconnect()
			handlers[key] = nil
		end
		connection.Destroy = connection.Disconnect
		return connection
	end
	function signal:Fire(...)
		for _, handler in table.clone(handlers) do
			handler(...)
		end
	end
	return signal
end

-- The preview's own Sound. Its children are the effects copied to it.
local preview
local function newPreviewSound()
	local children = {}
	local sound = {
		SoundId = "",
		TimePosition = 0,
		TimeLength = 0,
		Volume = 0.5,
		PlaybackSpeed = 1,
		IsPlaying = false,
		Ended = newSignal(),
		Loaded = newSignal(),
	}
	function sound:Stop()
		self.IsPlaying = false
		self.TimePosition = 0
	end
	function sound:Pause()
		self.IsPlaying = false
	end
	function sound:Resume()
		self.IsPlaying = true
	end
	function sound:GetChildren()
		return table.clone(children)
	end
	function sound:Destroy() end
	sound.Children = children
	return sound
end

local clones = 0
-- An effect of the previewed instance. Its copies add themselves to the preview's children.
local function newEffect()
	local effect = {}
	function effect:IsA(className)
		return className == "SoundEffect"
	end
	function effect:Clone()
		clones += 1
		local copy = { Destroyed = false }
		function copy:Destroy()
			self.Destroyed = true
			table.remove(preview.Children, table.find(preview.Children, self))
		end
		return setmetatable(copy, {
			__newindex = function(self, key, value)
				if key == "Parent" then
					table.insert(value.Children, self)
				else
					rawset(self, key, value)
				end
			end,
		})
	end
	return effect
end

-- A Sound being previewed, as Properties reads it
local function newInstance(id: string)
	local effects = { newEffect() }
	local instance = { SoundId = id, Volume = 1, PlaybackSpeed = 1 }
	instance.Instance = {
		GetChildren = function()
			return effects
		end,
	}
	function instance:IsA(className)
		return className == "Sound"
	end
	return instance
end

local function loader(overrides)
	local cache = {}
	local function scriptAt(parts)
		return setmetatable({ Parts = parts }, {
			__index = function(_, key)
				local next = table.clone(parts)
				if key == "Parent" then
					table.remove(next)
				else
					table.insert(next, key)
				end
				return scriptAt(next)
			end,
		})
	end
	local function load(target)
		local name = table.concat(rawget(target, "Parts"), "/")
		if overrides[name] ~= nil then
			return overrides[name]
		elseif cache[name] == nil then
			local path = if fs.isFile(`{ROOT}/{name}.lua`) then `{ROOT}/{name}.lua` else `{ROOT}/{name}/init.lua`
			cache[name] = luau.load(fs.readFile(path), {
				debugName = path,
				environment = { script = scriptAt(string.split(name, "/")), require = load, task = task },
			})()
		end
		return cache[name]
	end
	return function(name)
		return load(scriptAt(string.split(name, "/")))
	end
end

local load = loader({
	["Core/New"] = function(_scope, className)
		assert(className == "Sound", "the preview only makes a Sound")
		preview = newPreviewSound()
		return preview
	end,
})
local Scope, State, SoundPreview = load("Core/Scope"), load("Core/State"), load("Apps/Properties/SoundPreview")
local properties = {
	Get = function(_, instance, name)
		return instance[name]
	end,
}

local function newPreview(items)
	local selection = { Items = State.value(items) }
	return SoundPreview.new(Scope.new(), {}, properties, selection), selection
end

---------------------------------------------------------------------------------------------------
-- Seeking before the sound has loaded goes there once its length is known

do
	local instance = newInstance("rbxassetid://1")
	local sound = newPreview({ instance })
	sound:Seek(instance, 0.5)
	assert(preview.SoundId == "rbxassetid://1", "seeking loads the sound")
	local position, length = sound:GetProgress(instance)
	assert(position == 0.5 and length == 0, "the timeline shows where it was asked to go while it loads")
	preview.TimeLength = 10
	preview.Loaded:Fire()
	assert(preview.TimePosition == 5, `then it goes there ({preview.TimePosition})`)
	position, length = sound:GetProgress(instance)
	assert(position == 0.5 and length == 10, "and the length shows")

	sound:Seek(instance, 0.25)
	assert(preview.TimePosition == 2.5, "seeking a loaded sound goes there at once")
	sound:Seek(instance, 2)
	assert(preview.TimePosition == 10, "past the end is the end")
end

---------------------------------------------------------------------------------------------------
-- Dragging along the timeline doesn't copy the effects again; playing does

do
	local instance = newInstance("rbxassetid://2")
	local sound = newPreview({ instance })
	clones = 0
	sound:Toggle(instance)
	assert(clones == 1 and #preview.Children == 1, "playing copies the effects")
	preview.TimeLength = 20
	for step = 1, 5 do
		sound:Seek(instance, step / 10)
	end
	assert(clones == 1 and #preview.Children == 1, "seeking keeps them")
	assert(preview.TimePosition == 10, "and moves along")

	instance.SoundId = "rbxassetid://3"
	sound:Seek(instance, 0)
	assert(preview.SoundId == "rbxassetid://3" and clones == 2, "a new id loads it again, with its effects")
	assert(sound.Playing:get() == nil and not preview.IsPlaying, "which stops it, and it shows as stopped")
end

---------------------------------------------------------------------------------------------------
-- The length shows before it plays, and Stop stops only a sound that plays

do
	local instance = newInstance("rbxassetid://4")
	local sound = newPreview({ instance })
	local _, length = sound:GetProgress(instance)
	assert(preview.SoundId == "rbxassetid://4" and length == 0, "showing the preview loads the sound")
	preview.TimeLength = 3
	_, length = sound:GetProgress(instance)
	assert(length == 3, "so the length shows before it's played")
	local other = newInstance("rbxassetid://5")
	sound:GetProgress(other)
	assert(preview.SoundId == "rbxassetid://4", "another preview row doesn't take it over")

	sound:Toggle(instance)
	assert(sound.Playing:get() == instance and preview.IsPlaying, "it plays")
	sound:Stop()
	assert(sound.Playing:get() == nil and not preview.IsPlaying, "Stop stops it")
	sound:Toggle(instance)
	preview.TimePosition = 1
	sound:Toggle(instance)
	sound:Stop()
	assert(preview.TimePosition == 1, "a paused sound stays where it is")
end

print("Properties sound checks passed")
