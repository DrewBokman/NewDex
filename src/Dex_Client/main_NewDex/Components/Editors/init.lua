local BrickColorEditor = require(script.BrickColorEditor)
local ColorEditor = require(script.ColorEditor)
local SequenceEditor = require(script.SequenceEditor)

return function(scope, overlay: ScreenGui, typeName: string, value, onApply)
	if typeName == "Color3" then
		ColorEditor(scope, overlay, value, onApply)
	elseif typeName == "BrickColor" then
		BrickColorEditor(scope, overlay, value, onApply)
	else
		SequenceEditor(scope, overlay, typeName == "ColorSequence", value, onApply)
	end
end
