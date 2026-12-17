--!strict
-- Sizes the Workspace's modules share

local UserInputService = game:GetService("UserInputService")

-- Fingers need bigger targets: on touch screens grips, buttons and tabs are larger, their visible parts stay thin
local TOUCH = UserInputService.TouchEnabled
local BUTTON = if TOUCH then 30 else 22

return {
	TOUCH = TOUCH,
	TITLE_HEIGHT = 30,
	BUTTON = BUTTON, -- The title bar's buttons
	BUTTONS_WIDTH = 2 * BUTTON + 7, -- From the right of the title bar to the left of its buttons
	SNAP_EDGES = 24, -- How close a dragged window's edge gets to the screen's or another window's to line up
}
