--[[
	Dex's sounds. The defaults are from Roblox's own UI sound set, which Roblox publishes for every game
	to use, so they play anywhere without uploading anything.

	Each can be replaced or muted with attributes on the Dex_Client folder, which the server sets from
	Config.Sounds:
	- Sounds (boolean): false mutes them all
	- SoundVolume (number): scales every volume, 1 as they are
	- Sound<Name> (string or number), such as SoundClick: a sound id ("rbxassetid://123" or 123) to play
	  instead, or "" to mute that one
]]

local State = require(script.Parent.Parent.Core.State)

-- Roblox's UI sounds
local function roblox(id: number): string
	return `rbxassetid://{id}`
end
local REPEAT_GAP = 0.05 -- The same sound doesn't play again sooner than this

local Sounds = {
	--- Whether Dex plays sounds, from Settings
	Enabled = State.value(true),
	--- What each sound is: { Id, Speed, Volume }
	Defaults = {
		Click = { Id = roblox(15675032796), Speed = 1, Volume = 0.4 }, -- Buttons: Roblox_UI_Small_Click
		Toggle = { Id = roblox(15675059323), Speed = 1, Volume = 0.3 }, -- Checkboxes: Roblox_UI_Bright_Click
		Select = { Id = roblox(15675032796), Speed = 1.3, Volume = 0.2 }, -- Rows in the Explorer: Roblox_UI_Small_Click
		Open = { Id = roblox(15675059323), Speed = 1.15, Volume = 0.12 }, -- Windows and the Dex menu: Roblox_UI_Bright_Click
		Close = { Id = roblox(15675059323), Speed = 0.85, Volume = 0.1 }, -- The same, lower
		Snap = { Id = roblox(15675055424), Speed = 1, Volume = 0.3 }, -- A window docking: Roblox_UI_Cute_Pop
		Success = { Id = roblox(15675059323), Speed = 1.25, Volume = 0.3 }, -- Code that ran: Roblox_UI_Bright_Click
		Error = { Id = roblox(15675075163), Speed = 1, Volume = 0.35 }, -- Code that failed: Roblox_UI_Delete
		Ready = { Id = roblox(15675016548), Speed = 1, Volume = 0.3 }, -- Dex finished loading: Roblox_UI_Piano_Hello
		GoodbyeOpen = { Id = roblox(15675037413), Speed = 1, Volume = 0.35 }, -- The goodbye opens: Roblox_UI_Paper_Swipe
		GoodbyeType = { Id = roblox(15675032796), Speed = 1.6, Volume = 0.12 }, -- Each letter of its thanks: Roblox_UI_Small_Click
		GoodbyeBye = { Id = roblox(15675081158), Speed = 1, Volume = 0.3 }, -- Its wink: Roblox_UI_Cute_Goodbye
		GoodbyeClose = { Id = roblox(15675059323), Speed = 0.8, Volume = 0.15 }, -- It closes: Roblox_UI_Bright_Click, low
	},
}

local custom = {} -- [name] = id, or "" for muted
local volume = 1
local muted = false
local lastPlayed = {}
-- One Sound for each name, kept and played again: a new one would have to load first, which delays it
local made: { [string]: Sound } = {}

-- A sound id from an attribute: numbers become rbxassetid
local function idOf(value: any): string?
	if type(value) == "number" then
		return `rbxassetid://{value}`
	elseif type(value) == "string" then
		if string.match(value, "^%d+$") then
			return `rbxassetid://{value}`
		end
		return value
	end
	return nil
end

--- Removes the Sounds made so far. Dex does this when it unloads.
function Sounds.clear()
	for _, object in made do
		object:Destroy()
	end
	table.clear(made)
end

-- The Sound for name, made the first time
local function soundFor(name: string): Sound
	local object = made[name]
	if not object then
		local sound = Sounds.Defaults[name]
		object = Instance.new("Sound")
		object.Name = `Dex_{name}Sound`
		object.SoundId = custom[name] or sound.Id
		object.PlaybackSpeed = if custom[name] then 1 else sound.Speed
		object.Volume = sound.Volume * volume
		object.Parent = game:GetService("SoundService")
		made[name] = object
	end
	return object
end

--- Reads the custom sounds from the attributes of holder, the Dex_Client folder
function Sounds.configure(holder: Instance?)
	table.clear(custom)
	Sounds.clear()
	if not holder then
		return
	end
	muted = holder:GetAttribute("Sounds") == false
	local scale = holder:GetAttribute("SoundVolume")
	volume = if type(scale) == "number" then math.max(0, scale) else 1
	for name in Sounds.Defaults do
		local id = idOf(holder:GetAttribute(`Sound{name}`))
		if id then
			custom[name] = id
		end
	end
end

--- Makes the sounds and loads them in the background, so they play at once the first time
function Sounds.preload()
	if muted then
		return
	end
	local objects = {}
	for name in Sounds.Defaults do
		if custom[name] ~= "" then
			table.insert(objects, soundFor(name))
		end
	end
	task.spawn(function()
		pcall(function()
			game:GetService("ContentProvider"):PreloadAsync(objects)
		end)
	end)
end

--- Plays the sound called name, after delay seconds if given, unless sounds are off
function Sounds.play(name: string, delay: number?)
	if not Sounds.Defaults[name] or muted or not Sounds.Enabled:get() or custom[name] == "" then
		return
	end
	local now = os.clock() + (delay or 0)
	if lastPlayed[name] and math.abs(now - lastPlayed[name]) < REPEAT_GAP then
		return
	end
	lastPlayed[name] = now
	local function play()
		local object = soundFor(name)
		object.TimePosition = 0
		object:Play()
	end
	if delay and delay > 0 then
		task.delay(delay, play)
	else
		play()
	end
end

return Sounds
