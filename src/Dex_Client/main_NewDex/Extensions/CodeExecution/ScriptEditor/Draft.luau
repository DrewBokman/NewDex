--[[
	Unsaved code in the Script Editor that a copy of Dex hands to the copy that replaces it, such as when
	the player is given Dex again. It's kept in attributes of the new copy's Dex_Client ScreenGui, which
	only this client sees, until the new copy's editor takes it.
]]

local Draft = {}

--- The attribute that holds the code. Its change signal tells a running editor that a draft arrived.
Draft.ATTRIBUTE = "NewDex_DraftCode"
local NAME = "NewDex_DraftName" -- The name the script was saved under, if it was
local SAVED = "NewDex_DraftSaved" -- The code as it was last saved, if it was

export type Draft = { Code: string, Name: string?, Saved: string? }

--- The copy of Dex replacing the one in gui: another Dex_Client next to it that still has its script, or nil
function Draft.findReplacement(gui: Instance): Instance?
	local container = gui.Parent
	if not container then
		return nil
	end
	for _, child in container:GetChildren() do
		if child ~= gui and child.Name == "Dex_Client" and child:FindFirstChild("main_NewDex") then
			return child
		end
	end
	return nil
end

--- Stores a draft in gui, the code last. Returns whether it could.
function Draft.put(gui: Instance, draft: Draft): boolean
	return (pcall(function()
		gui:SetAttribute(NAME, draft.Name)
		gui:SetAttribute(SAVED, draft.Saved)
		gui:SetAttribute(Draft.ATTRIBUTE, draft.Code)
	end))
end

--- Removes the draft stored in gui and returns it, or nil if there's none
function Draft.take(gui: Instance): Draft?
	local code, name, saved = gui:GetAttribute(Draft.ATTRIBUTE), gui:GetAttribute(NAME), gui:GetAttribute(SAVED)
	if type(code) ~= "string" then
		return nil
	end
	gui:SetAttribute(NAME, nil)
	gui:SetAttribute(SAVED, nil)
	gui:SetAttribute(Draft.ATTRIBUTE, nil)
	return {
		Code = code,
		Name = if type(name) == "string" then name else nil,
		Saved = if type(saved) == "string" then saved else nil,
	}
end

return Draft
