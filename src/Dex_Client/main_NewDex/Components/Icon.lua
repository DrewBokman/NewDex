--!strict
local ClassIcons = require(script.Parent.Parent.Data.InstanceIcons)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local Theme = require(script.Parent.Parent.Theme)

local CLASS_SHEET = "rbxassetid://117023139832275" -- IF this ever gets deleted, the image is in contributors and in a comment in my PR. - krampuszc
local MISC_SHEET = "rbxassetid://6511490623"
local MISC_COLUMNS = 16

-- Positions within the misc sheet, counted from the top left
local MISC = {
	Cut = 1,
	Copy = 3,
	Paste = 5,
	Delete = 7,
	Group = 9,
	Ungroup = 11,
	TeleportTo = 13,
	Rename = 14,
	JumpToParent = 15,
	CallFunction = 18,
	SelectChildren = 28,
	InsertObject = 30,
	Script_Disabled = 34,
	LocalScript_Disabled = 35,
	Play = 36,
	Pause = 37,
}

local Icon = { Size = 16 }

function Icon.setClass(image: ImageLabel, className: string, disabled: boolean?)
	if disabled and MISC[`{className}_Disabled`] then
		Icon.setMisc(image, `{className}_Disabled`)
		return
	end
	local position = ClassIcons(className)
	image.Image = CLASS_SHEET
	image.ImageRectOffset = Vector2.new(position[1], position[2])
end

function Icon.setMisc(image: ImageLabel, name: string)
	local index = MISC[name]
	image.Image = index and MISC_SHEET or ""
	if index then
		image.ImageRectOffset =
			Vector2.new(index % MISC_COLUMNS, index // MISC_COLUMNS) * Icon.Size
	end
end

--- Creates an empty icon. Props are applied to its ImageLabel.
function Icon.new(scope: Scope.Scope, props: New.Props): ImageLabel
	local merged: New.Props = {
		Name = "Icon",
		ImageColor3 = Theme.color("IconTint"),
		ImageRectSize = Vector2.new(Icon.Size, Icon.Size),
		Size = UDim2.fromOffset(Icon.Size, Icon.Size),
	}
	for property, value in props do
		merged[property] = value
	end
	return New(scope, "ImageLabel", merged)
end

return Icon
