--!strict
-- List that only creates the rows you can see, and reuses them when scrolling

local Batch = require(script.Parent.Parent.Core.Batch)
local New = require(script.Parent.Parent.Core.New)
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)
local Window = require(script.Parent.Parent.Core.Window)

local function isSame(a: any, b: any): boolean
	return a == b
end

--[[
	Items: State of an array
	RowHeight
	CreateRow(scope, item, container): item is a State, nil when the row isn't used
	Equal(a, b): optional, whether a row showing a can show b without being told
	MinWidth: State, scrolls sideways below this width
	Follow: stay at the bottom, for logs
	Props: set on the ScrollingFrame
]]
export type Options = {
	Items: State.State<{ any }>,
	RowHeight: number,
	CreateRow: (scope: Scope.Scope, item: State.State<any>, container: Frame) -> (),
	Equal: ((a: any, b: any) -> boolean)?,
	MinWidth: State.State<number>?,
	Follow: boolean?,
	Name: string?,
	Props: New.Props?,
}

--- What it returns
export type VirtualList = {
	Frame: ScrollingFrame,
	ScrollTo: (self: VirtualList, index: number, centered: boolean?) -> (),
	IndexAt: (self: VirtualList, position: Vector2 | Vector3) -> number?,
}

-- A row that's made: its frame, the State of the item it shows, and the index of that item, if it shows one
type Row = { Container: Frame, Item: State.State<any>, Index: number? }

return function(scope: Scope.Scope, options: Options): VirtualList
	local items, rowHeight = options.Items, options.RowHeight
	local equal = options.Equal or isSame
	local minWidth = options.MinWidth or State.value(0)
	local pool: { Row } = {}
	local following = options.Follow == true
	local laidOutCount, laidOutWidth, laidOutView = -1, -1, Vector2.new(-1, -1)

	local frame: ScrollingFrame = New(scope, "ScrollingFrame", {
		Name = options.Name or "VirtualList",
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 6,
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
	})
	for property, value in (options.Props or {}) :: New.Props do
		(frame :: any)[property] = value
	end

	local function setWidth(container: Frame)
		local scrolls = minWidth:get() > frame.AbsoluteWindowSize.X
		container.Size = scrolls and UDim2.fromOffset(minWidth:get(), rowHeight) or UDim2.new(1, 0, 0, rowHeight)
	end

	local function layout()
		local count, width, view = #items:get(), minWidth:get(), frame.AbsoluteWindowSize
		if count == laidOutCount and width == laidOutWidth and view == laidOutView then
			return
		end
		local widthChanged = width ~= laidOutWidth or view.X ~= laidOutView.X
		laidOutCount, laidOutWidth, laidOutView = count, width, view

		frame.CanvasSize = UDim2.fromOffset(width > view.X and width or 0, count * rowHeight)
		if widthChanged then
			for _, row in pool do
				setWidth(row.Container)
			end
		end

		-- Roblox doesn't clamp this until later
		local bottom = math.max(0, count * rowHeight - view.Y)
		local position = frame.CanvasPosition
		if position.Y > bottom or following then
			frame.CanvasPosition = Vector2.new(position.X, bottom)
		end
	end

	local function grow(capacity: number)
		while #pool < capacity do
			local item = State.value(nil :: any)
			local container = New(scope, "Frame", { Name = "Row", Visible = false, Parent = frame })
			setWidth(container)
			table.insert(pool, { Container = container, Item = item, Index = nil })
			options.CreateRow(scope, item, container)
		end
	end

	local function draw()
		layout()
		local list, view = items:get(), frame.AbsoluteWindowSize.Y
		local first, last = Window.range(#list, rowHeight, frame.CanvasPosition.Y, view)
		grow(math.min(Window.capacity(rowHeight, view), #list))

		-- Reuse rows that scrolled out of view
		local placed: { [number]: Row }, free: { Row } = {}, {}
		for _, row in pool do
			if row.Index and row.Index >= first and row.Index <= last then
				placed[row.Index] = row
			else
				table.insert(free, row)
			end
		end
		for index = first, last do
			-- Free rows never have an index that's shown, so one taken from them is moved into place
			local row: Row? = placed[index] or table.remove(free)
			assert(row, "the pool has a row for every index shown")
			if row.Index ~= index then
				row.Index = index
				row.Container.Position = UDim2.fromOffset(0, (index - 1) * rowHeight)
				row.Container.Visible = true
			end
			local current, item = row.Item:get(), list[index]
			if current == nil or not equal(current, item) then
				row.Item:set(item)
			end
		end
		for _, row in free do
			if row.Index then
				row.Index = nil
				row.Container.Visible = false
				row.Item:set(nil)
			end
		end
	end

	local request = Batch(scope, 0, draw)
	scope:Add(items:onChange(request))
	scope:Add(minWidth:onChange(request))
	scope:Connect(frame:GetPropertyChangedSignal("AbsoluteWindowSize"), request)
	scope:Connect(frame:GetPropertyChangedSignal("CanvasPosition"), function()
		if options.Follow then
			local bottom = laidOutCount * rowHeight - frame.AbsoluteWindowSize.Y
			following = frame.CanvasPosition.Y >= bottom - rowHeight
		end
		draw() -- Not deferred, fast scrolling would flicker
	end)
	request()

	local controller = { Frame = frame } :: VirtualList

	--- Scrolls just enough to show a row, or puts it in the middle of the view if centered is true
	function controller.ScrollTo(_self: VirtualList, index: number, centered: boolean?)
		layout()
		local position, view = frame.CanvasPosition, frame.AbsoluteWindowSize.Y
		local y = Window.reveal(index, rowHeight, position.Y, view)
		if centered then
			local bottom = math.max(0, #items:get() * rowHeight - view)
			y = math.clamp((index - 1) * rowHeight - (view - rowHeight) / 2, 0, bottom)
		end
		frame.CanvasPosition = Vector2.new(position.X, y)
	end

	--- Returns the index of the row at a screen position, or nil.
	function controller.IndexAt(_self: VirtualList, position: Vector2 | Vector3): number?
		local x, y = position.X - frame.AbsolutePosition.X, position.Y - frame.AbsolutePosition.Y
		local view = frame.AbsoluteWindowSize
		if x < 0 or y < 0 or x >= view.X or y >= view.Y then
			return nil
		end
		local index = math.floor((y + frame.CanvasPosition.Y) / rowHeight) + 1
		return if index <= #items:get() then index else nil
	end

	return controller
end
