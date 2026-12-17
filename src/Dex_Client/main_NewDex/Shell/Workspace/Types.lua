--!strict
-- Types the Workspace's modules share

local State = require(script.Parent.Parent.Parent.Core.State)

export type Window = {
	-- What AddWindow returns is for apps: these four
	Open: State.State<boolean>,
	Docked: State.State<string?>, -- "Left" or "Right", or nil while it floats
	Show: () -> (),
	IsShown: () -> boolean,

	-- The rest is the Workspace's own
	Frame: any,
	Scale: any, -- A UIScale, for fading
	FloatSize: Vector2, -- The size it wants while it floats
	FloatPosition: Vector2?, -- Where it floats, or floated last
	LastPosition: Vector2?, -- Where it was when it closed
	WasFloating: boolean?, -- Whether it floated when it closed
	Home: string?, -- The side it docks on
	DockIndex: number?, -- Its place on that side when it closed
	Weight: number, -- Its share of the side's height
	Area: { Y: number, Height: number }?, -- Where it is on its side
	Fading: (() -> ())?, -- Finishes the fade that's running
}

-- One side of the screen that windows dock on
export type Side = {
	Windows: { Window }, -- From the top
	Width: number,
	Hidden: State.State<boolean>,
	MadeRoom: boolean?, -- Hidden only to make room for the other side
	Grips: any, -- The Scope of Edge and Splits
	GripCount: number?,
	Edge: any, -- The grip that changes the width
	Splits: { any }, -- The grips between the windows
	Tab: any, -- Hides and shows the side
	TabStroke: any,
	TabChevron: any,
}

-- Where a dragged window would dock
export type Zone = { Side: string, Index: number, Position: UDim2, Size: UDim2 }

export type Options = {
	Title: string,
	Size: Vector2?,
	Dock: string?, -- "Left" or "Right"
	Translucent: boolean?,
	Build: (scope: any, content: Frame) -> (),
}

return {}
