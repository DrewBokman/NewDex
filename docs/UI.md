# Working on the interface

Dex's interface is plain Luau on a small reactive core: no Roact, React or Fusion. This page is for
changing it. [How it works](Architecture.md) describes the rest of NewDex.

All paths are in `src/Dex_Client/main_NewDex`.

## Three things to know

| | |
|---|---|
| `State` | A value that tells its observers when it changes. |
| `New` | Makes an instance. A property given a `State` follows it. |
| `Scope` | Owns what you make, and cleans it up. |

```lua
local count = State.value(0)

New(scope, "TextButton", {
	Size = UDim2.fromOffset(120, 24),
	Text = State.computed(scope, { count }, function(value)
		return `Clicked {value} times`
	end),
	Parent = content,
	On = {
		Activated = function()
			count:set(count:get() + 1)
		end,
	},
})
```

Nothing is redrawn: `count:set` works the text out again and sets that one property.

### If you know Fusion

| Fusion | Here |
|---|---|
| `scope:Value(x)` | `State.value(x)` |
| `scope:Computed(function(use) … end)` | `State.computed(scope, { a, b }, function(a, b) … end)`. You list what it uses. |
| `scope:New "Frame" { … }` | `New(scope, "Frame", { … }, children)` |
| `[OnEvent "Activated"] = f` | `On = { Activated = f }` |
| `scope:Observer(x):onChange(f)` | `scope:Add(x:onChange(f))` |
| `peek(x)` | `x:get()` |
| `scope:Tween(…)` | `Motion.to(instance, Motion.Fast, { … })` |

## State

```lua
local name = State.value("Part")
name:get()
name:set("Wall") -- Nothing happens if it's the same value

scope:Add(name:onChange(function(value) end)) -- On each change
scope:Add(name:observe(function(value) end)) -- Now, and on each change
```

**Always give `onChange` and `observe` to a scope.** They return a function that stops them. A row that
forgets this keeps being updated after it's gone.

**Replace tables, don't change them.** `set` compares with `==`, so the same table isn't a change:

```lua
-- Wrong: nobody is told
table.insert(items:get(), item)
items:set(items:get())

-- Right
local new = table.clone(items:get())
table.insert(new, item)
items:set(new)
```

**List everything a computed State reads.** It's worked out again only when something in its list changes.
The one exception is theme colors, see [Theme](#theme).

**Changing a State from its own observer is fine.** Observers later in the line get only the newest value.

### Setting several States at once

Each `set` tells its observers right away. When two States change together, use `State.batch`, so
nothing sees one new value with one old one:

```lua
State.batch(function()
	current:set({ Name = name, Saved = source })
	code:set(source)
end)
```

Without the batch, "unsaved changes" would be worked out in between, from the new script and the old code.

- Observers are told once, after the function returns. A computed State that uses both is worked out once.
- In the function, `get` returns what you just set, but computed States haven't caught up yet.
- It can't yield. Do the request first, then batch what it changes.

`State.batch` is for States that change together *now*. To run something slow once for many requests
over *time*, such as redrawing a list, use `Core/Batch`:

```lua
local request = Batch(scope, 0.1, redraw) -- At most every 0.1 seconds
scope:Add(items:onChange(request))
```

## Scope

Everything belongs to a scope: instances, connections, threads, functions to call, other scopes.

```lua
scope:Add(instance)
scope:Connect(button.Activated, handler)
scope:Add(task.delay(1, hide))
scope:Add(function() end) -- Runs when the scope is destroyed

local child = scope:Child() -- Destroyed with its parent, or earlier
child:Clear() -- Empties it, to use again
child:Destroy()
```

- A function that builds interface takes `scope` first, and puts everything it makes in it.
- For something that comes and goes, such as a popup or a list's rows, make a `Child`.
- After yielding, check `scope:IsDestroyed()` before touching anything.
- Don't rely on the order things are cleaned up in.

## Where things go

| Folder | What it has | It may use |
|---|---|---|
| `Core` | `State`, `Scope`, `New`, `Batch`, input | Nothing else |
| `Theme` | Colors, fonts, motion, sounds | Core |
| `Data` | Reflection, icons, credits | Nothing else |
| `Components` | Buttons, fields, menus, lists: no knowledge of Dex | Core, Theme, Data |
| `Stores` | Data and server requests. Never makes interface. | Core |
| `Actions` | What the Explorer's menu and shortcuts do | Core, Stores |
| `Shell` | Windows, docking, launcher, loading screen | Core, Theme, Components |
| `Apps` | What's in each window. Never uses another app. | Core, Theme, Components, Stores |
| `Boot` | Puts the others together as Dex starts | All of them |
| `Extensions` | Optional windows | What Dex gives them, and any module |

`tests/DexLayers.spec.luau` fails if a file requires something it may not. `Extensions` aren't checked.

If an app needs something from another app, don't require it. Take a function in `context`, and connect the
two in `Boot/Windows.lua`, as the Explorer's `ViewModel` does.

## Components

Every component is a function that takes `scope` and `options`. `Props` sets any other property.

| Component | Main options |
|---|---|
| `Button` | `Variant` (`"Primary"` or `"Secondary"`), `OnActivated`, `Props` |
| `IconButton` | `Active`, `OnActivated`, `Props` |
| `Checkbox` | `Value`, `Disabled`, `OnToggled(value)`, `Props` |
| `TextField` | `Text`, `Placeholder`, `Clearable`, `Editable`, `OnSubmit(text, enterPressed)`, `Props` |
| `NumberField` | `Label`, `Value`, `Decimals`, `Editable`, `OnChanged(number)`, `Props` |
| `SegmentedControl` | `Choices`, `Value`, `OnSelected(choice)`, `Props` |
| `VirtualList` | `Items`, `RowHeight`, `CreateRow(scope, item, container)`, `Props` |
| `Label` | Takes properties directly: `Label(scope, { Text = … })` |

These open over everything else, so they also take the overlay ScreenGui:

| Component | Use |
|---|---|
| `Dialog(scope, overlay, options)` | A question or a short form |
| `Popover(scope, overlay, options)` | An editor with Apply and Cancel |
| `Menu.open(scope, overlay, options)` | A context menu |

The comment at the top of each file has all its options.

**Components ask, they don't decide.** A `Checkbox` calls `OnToggled` and shows whatever `Value` says. It's
up to you to set `Value`.

### Lists

Use `VirtualList` for any list that can get long. It makes only the rows you can see and reuses them, so a
row's `item` is a State that changes as the list scrolls, and is `nil` while the row isn't used:

```lua
VirtualList(scope, {
	Items = names, -- State of an array
	RowHeight = 24,
	CreateRow = function(rowScope, item, container)
		Label(rowScope, {
			Size = UDim2.fromScale(1, 1),
			Text = State.computed(rowScope, { item }, function(name)
				return name or ""
			end),
			Parent = container,
		})
	end,
	Props = { Size = UDim2.fromScale(1, 1), Parent = content },
})
```

Never read `item:get()` once and keep it: the row will show something else later.

## Theme

Never write a color, font or text size. `Theme.color` returns a State, so it follows the mode:

```lua
BackgroundColor3 = Theme.color("Surface"),
Font = Theme.Font,
TextSize = Theme.Text.Body,
```

To choose a color by a value, list `Theme.Mode` too:

```lua
TextColor3 = State.computed(scope, { failed, Theme.Mode }, function(isFailed)
	return Theme.color(if isFailed then "Danger" else "Text"):get()
end),
```

Round corners with `Components/Corner`, which is square in Classic. Animate with `Motion.to`, never with
TweenService, so Reduce Motion and Dex's own setting work. A new color needs a value in all four modes in
`Theme/init.lua`. Check your change in each mode.

## Windows

`Shell/Workspace` decides where windows are. Its parts:

| File | What it does |
|---|---|
| `init` | Opening, closing, docking, floating, bringing to the front |
| `Sides` | The docked sides: widths, layout, tabs and grips |
| `Frame` | A window's background and title bar |
| `Drag` | Moving a window by its title bar |
| `Resizer` | Resizing a floating window |
| `Hints` | The dock preview and snap lines |
| `Animate` | Moving and fading |
| `Screen`, `Metrics`, `Types` | Space on the screen, sizes and types they share |

The math is in `Shell/Geometry.lua`: numbers in, numbers out, so it's easy to test. Put new math there.

## Adding a window

1. Make the app. It gets a scope, the Frame to fill, and a `context` with all it needs:

    ```lua
    -- Apps/Notes.lua
    local New = require(script.Parent.Parent.Core.New)
    local Theme = require(script.Parent.Parent.Theme)

    --- context: Text (State)
    return function(scope, content: Frame, context)
    	New(scope, "TextLabel", {
    		Name = "Text",
    		Font = Theme.Font,
    		Size = UDim2.fromScale(1, 1),
    		Text = context.Text,
    		TextColor3 = Theme.color("Text"),
    		TextSize = Theme.Text.Body,
    		Parent = content,
    	})
    end
    ```

2. Make its window in `Windows.create`, in `Boot/Windows.lua`:

    ```lua
    local notesWindow = windows:AddWindow({
    	Title = "Notes",
    	Size = Vector2.new(320, 240),
    	Build = function(windowScope, content)
    		NotesApp(windowScope, content, { Text = State.value("Hello") })
    	end,
    })
    ```

3. Add `Windows.toApp("Notes", notesWindow)` to `Apps` there, for the launcher.

Add `Dock = "Left"` or `"Right"` for one that starts docked. `Build` runs once, when Dex starts, not each
time the window opens. Use the window's `Open` State to do work only while it's open.

If it's optional, or some ranks shouldn't have it, make it an [extension](Architecture.md#extensions)
instead.

## Types

Files that start with `--!strict` are checked in CI: the core, the stores, the shared components, the
Workspace's parts, `Boot/Windows`, the server and `Api`, and any you add it to. `Core/State`, `Core/Scope`
and `Core/Signal` export their types:

```lua
local Scope = require(script.Parent.Parent.Core.Scope)
local State = require(script.Parent.Parent.Core.State)

return function(scope: Scope.Scope, name: State.State<string>)
```

Each store exports its own type, like `Selection.Selection`, and each component its `Options`. Each app
exports the `Context` it's given, so `Boot/Windows` is checked against it.

Luau's checker doesn't treat a class made with `setmetatable` as a plain table type, so a module can't
describe only the part of a class it uses. That's why `State`, `Scope` and the server's `Permissions` export
plain table types. Do the same for a new class when other modules use only part of it.

Start new modules strict. If you make an old one strict, fix what that finds in the same change. Tests that
load a module on its own have to fake each module it requires, also one it uses only for a type.

## Checking your change

With the tools from `aftman install`:

```sh
for test in tests/*.spec.luau; do lune run "$test"; done
selene generate-roblox-std && selene src module adonis scripts
curl -fLo globalTypes.d.luau https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/1.55.0/scripts/globalTypes.d.luau
lune run scripts/types globalTypes.d.luau
```

The tests run on fake instances, so also play: `rojo serve place.project.json`, then look at

- [ ] Dark, Light, Glass and Classic
- [ ] A phone in Studio's device emulator: there's no hover, and fingers need bigger targets
- [ ] The window docked, floating, and as small as it goes
- [ ] Reduce Motion on
- [ ] Unloading Dex while your window is open: no errors, nothing left in PlayerGui

## Common mistakes

| What you see | Likely why |
|---|---|
| The interface doesn't update | A table was changed instead of replaced, or a computed State doesn't list what it reads |
| Errors after a window or row is gone | An `onChange` that wasn't given to a scope, or no `IsDestroyed` check after a yield |
| A list row shows the wrong item | `item:get()` was read once and kept |
| A color is wrong after changing mode | The computed State doesn't list `Theme.Mode` |
| Something flickers when two States change | They should be in a `State.batch` |
| `State.batch's function can't yield` | A request or `task.wait` inside the batch |
