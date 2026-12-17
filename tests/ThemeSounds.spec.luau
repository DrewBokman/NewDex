-- Theme/Sounds: built-in sounds by default, custom ones from the Dex_Client folder's attributes, and muting
local Helpers = require("./Helpers")

local State = Helpers.load("src/Dex_Client/main_NewDex/Core/State.lua")

-- Sounds that were made, and played
local made = {}
local function sound()
	local object = { Ended = { Once = function() end } }
	function object:Play()
		object.Played = true
	end
	function object:Destroy() end
	table.insert(made, object)
	return object
end
local services = {
	SoundService = {},
	Debris = { AddItem = function() end },
}
local Sounds = Helpers.load("src/Dex_Client/main_NewDex/Theme/Sounds.lua", {
	game = {
		GetService = function(_, name)
			return services[name]
		end,
	},
	Instance = {
		new = function(className)
			assert(className == "Sound", className)
			return sound()
		end,
	},
	os = { clock = os.clock },
	math = math,
	string = string,
	table = table,
	type = type,
	script = { Parent = { Parent = { Core = { State = "State" } } } },
	require = function(target)
		assert(target == "State", "only State")
		return State
	end,
})

local function holder(attributes)
	return {
		GetAttribute = function(_, name)
			return attributes[name]
		end,
	}
end

-- By default, one of Roblox's UI sounds
Sounds.configure(holder({}))
Sounds.play("Click")
local click = made[#made]
assert(click and click.Played, "it plays")
assert(string.find(click.SoundId, "^rbxassetid://%d+$"), `a Roblox sound ({click.SoundId})`)
assert(click.PlaybackSpeed == Sounds.Defaults.Click.Speed and click.Parent == services.SoundService, "pitched, in SoundService")

-- Custom ids replace them at their own pitch, numbers become asset ids, "" mutes one, volume scales
Sounds.configure(holder({ SoundOpen = 123, SoundClose = "rbxassetid://456", SoundSnap = "", SoundVolume = 0.5 }))
local before = #made
Sounds.play("Open")
assert(made[#made].SoundId == "rbxassetid://123" and made[#made].PlaybackSpeed == 1, "a number is an asset id")
assert(made[#made].Volume == Sounds.Defaults.Open.Volume * 0.5, "volume scales")
Sounds.play("Close")
assert(made[#made].SoundId == "rbxassetid://456", "a string is used as it is")
local count = #made
Sounds.play("Snap")
assert(#made == count, "an empty id mutes that sound")
assert(#made == before + 2, "two made")

-- Off in Settings, or for everyone in Config, nothing plays
Sounds.Enabled:set(false)
Sounds.play("Toggle")
assert(#made == count, "off in Settings")
Sounds.Enabled:set(true)
Sounds.configure(holder({ Sounds = false }))
Sounds.play("Toggle")
assert(#made == count, "muted in Config")
Sounds.configure(holder({}))
Sounds.play("Toggle")
assert(#made == count + 1, "and back")

-- Unknown names do nothing
Sounds.play("NoSuchSound")
assert(#made == count + 1, "unknown names are ignored")

print("ThemeSounds: ok")
