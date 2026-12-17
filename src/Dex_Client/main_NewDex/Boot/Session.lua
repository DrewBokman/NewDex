-- Closes this copy of Dex when it should: when the player unloads it, another copy opens, or the server says so

local Menu = require(script.Parent.Parent.Components.Menu)
local Server = require(script.Parent.Parent.Stores.Server)
local Sounds = require(script.Parent.Parent.Theme.Sounds)

-- Shows a Roblox notification. SetCore fails until Roblox's own scripts are ready.
local function notify(title: string, text: string)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", { Title = title, Text = text, Duration = 6 })
	end)
end

--- dex is Dex's LocalScript. Returns unload(linger).
return function(scope, dex: LuaSourceContainer, playerGui: PlayerGui, isPortable: boolean): (linger: number?) -> ()
	-- Closes Dex. linger keeps its script running that long after, for the goodbye's sounds.
	local function unload(linger: number?)
		if not scope:IsDestroyed() then
			Menu.close()
			scope:Destroy()
			if linger and linger > 0 then
				task.delay(linger, function()
					Sounds.clear()
					dex:Destroy()
				end)
			else
				Sounds.clear()
				dex:Destroy()
			end
		end
	end

	-- Two Dexes would get each other's updates
	scope:Connect(playerGui.ChildAdded, function(child)
		if child.Name == "Dex_Client" and child ~= dex.Parent then
			unload()
		end
	end)

	-- The server closes Dex when it's taken away, and says why. It can also tell the player something, which
	-- Stores/Logs also writes to the Server log. Portable Dex has no server to wait for.
	if not isPortable then
		scope:Add(task.spawn(function()
			local event = game:GetService("ReplicatedStorage"):WaitForChild("NewDex_LogEvent") :: RemoteEvent
			if not scope:IsDestroyed() then
				scope:Connect(event.OnClientEvent, function(message)
					-- Messages for an older copy of Dex wait until this copy listens
					if type(message) ~= "table" or not Server.isForThisCopy(message) then
						return
					elseif message.Close == true then
						-- Unloading destroys every Dex gui, so the reason is shown by Roblox
						local reason = if type(message.Reason) == "string"
							then message.Reason
							else "You no longer have access to Dex."
						notify("Dex closed", reason)
						warn(`Dex closed: {reason}`)
						unload()
					elseif type(message.Notice) == "string" then
						notify("Dex", message.Notice)
					end
				end)
			end
		end))
	end

	return unload
end
