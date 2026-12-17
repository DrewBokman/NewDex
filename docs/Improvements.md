# Improvements over the old Dex

"Old Dex" means the Dex that Adonis shipped as `ServerNewDex.rbxmx`: a 30,937-line model with
`main_NewDex` and modules Explorer, Properties, Lib, SettingsEditor, AboutMenu, API and RMD.
NewDex is the rebuilt Dex, taken out of Adonis.

## At a glance

| | Old Dex | NewDex |
|---|---|---|
| Needs | Adonis | Nothing; drop it into ServerScriptService |
| Source | One model file; a 5,783-line `Lib` module | About 110 small modules in layers, with tests |
| Server | Write-only actions | Server view: browse, search and inspect instances that don't replicate |
| Console | None | Client and server output, filters, search |
| Model viewer | Moved the camera to the object | Rotatable viewport |
| Remote Spy | None | Built in |
| Code execution | None | Command bar and script editor, using Lumen |
| Reflection data | 1.8 MB API dump and 422 KB metadata embedded, plus HTTP polling | Read from `ReflectionService` when Dex opens |
| Permissions | One Adonis admin level | Ranks per feature; works with any admin system |

## Architecture

- **Old:** a few very large modules build the interface imperatively, with about 140
  `Connect` calls in `Lib` alone and no central cleanup. Code left over from the exploit
  version of Dex (`readfile`, `setclipboard`, `getnilinstances`, `makefolder`) never runs in a
  normal client.
- **New:** layers (`Core`, `Theme`, `Components`, `Data`, `Stores`, `Actions`, `Shell`, `Apps`)
  whose dependencies are checked by a test. Reactive `State` keeps the interface up to date.
  `Scope` cleans up connections, threads and instances, and unloading Dex removes everything it
  made. If a second Dex opens, the first one unloads itself.
- **Extensions**: optional windows plug in without changing Dex. Code execution and the Remote
  Spy are both extensions.

## Explorer

- The tree only listens to instances you expanded. The old one connected to every instance in
  the game, plus `DescendantAdded`, `DescendantRemoving` and the deprecated `ItemChanged`.
- Updates are batched every 0.1 s. Search runs in chunks, can be cancelled, and can update
  itself as instances are added.
- Keyboard shortcuts: Up and Down move the selection, Left and Right collapse and expand, Enter
  toggles, Escape cancels picking an instance or clears the selection, Ctrl+A selects every row,
  F2 renames, Delete or Backspace deletes, and Ctrl+X/C/D/G/U and Ctrl+Shift+V. The old explorer
  showed shortcut labels (Cut was labelled "Ctrl+Z") but didn't handle the keys.
- Drag to reparent has a threshold, a ghost label and supports several instances.
- Context menu: Group, Ungroup (done on the server, so unstreamed children aren't lost), Select
  Children, Jump to Parent, Expand/Collapse All, Show Path, Teleport To, View Model, Select
  Character, and a searchable Insert Object menu. The path Show Path gives, and what Call Function
  returned, can be selected and copied. The **…** button by the search box opens the menu too,
  and on touch screens, touching and holding a row adds **Add to Selection** and **Remove from
  Selection**.
- Deleting asks first when it includes players, more than 10 instances, or anything in the
  server view.
- Click-to-select also works in the server view, on the game's own UI, and by tapping a part on
  touch screens.
- Box selection: drag from empty space, or from the blank part of a row, to select the rows it
  covers.
- A + on the hovered row inserts an object into it. Insert Object groups classes by kind, with the
  ones you use most at the top.
- Services Studio's Explorer hides, and internal objects, fold under a Hidden services row.
  Searches still find them.

## Properties

- CollectionService tags can be shown, added and removed.
- Properties and attributes can be cleared to `nil`. The old server ignored `nil`.
- Compound values (Vector3, CFrame, UDim2, Rect, PhysicalProperties, Ray, Faces, Axes, ...)
  expand into their components.
- Entering only a number for an asset property becomes `rbxassetid://<number>`.
- Rewritten color, BrickColor and sequence editors, with tests for the sequence logic.

## Server view

The old Dex could only see what replicated to your client. Its server remote could only change
things. NewDex's Explorer and Properties switch between **Client** and **Server**. In the server
view you can browse, search, inspect and edit ServerStorage, ServerScriptService and anything
else only the server has, with limits so one request can't stall the server.

## Security

- The old `callfunction` action ran any method on any instance (for example `Player:Kick`, which
  got around the rank check for removing players). `callremote` fired any remote from the
  server. Both are gone.
- Players' `Parent`, `UserId` and `Name` can't be changed or cleared, and only players of a
  lower rank can be removed.
- Access is checked on every request. The old Dex authorized a player forever. NewDex revokes
  Dex when a player's rank goes down and forgets players who leave.
- Actions check their argument types, and `instancenew` only creates classes Roblox can create.
- Remote Spy and code execution are only sent to players whose rank allows them, and the
  server checks the rank on every request.

## New tools

- **Console** with client and server output.
- **Model Viewer**.
- **Remote Spy**: see [RemoteSpy.md](RemoteSpy.md).
- **Code execution**: see [CodeExecution.md](CodeExecution.md).
- **Launcher** listing every window, with Unload Dex.
- **Windows** dock left or right, float, snap to the screen and each other, and resize from any
  edge.
- **Sounds** from Roblox's own UI sounds, which games can change or turn off.
- **What's New** shows the changelog inside Dex.
- **Glass theme:** the dark colors on see-through windows, menus and dialogs, with Roblox's
  `UIBlur` blurring the game behind them. Switch with Settings → Theme or the Dex menu. On a
  client without `UIBlur`, the panels stay almost opaque so text is still readable.
- **Classic theme** with the exact colors of Moon's original Dex and square corners.

## Taken out of Adonis

- No Adonis dependency: permissions, chat commands, remotes and logging are part of NewDex.
- Ranks per feature, from user ids, group roles, game ownership, Studio or your own function.
  `Api.SetRank` connects it to any admin system.
- Code execution uses Lumen instead of Yueliang and FiOne. It accepts modern Luau, works with
  `LoadStringEnabled` off, and drops the GPL-3.0 dependency.

## Removed or not carried over

- Per-color theme editing. NewDex has Dark, Light, Glass and Classic themes.
- "View Description" (class summaries from the embedded metadata).
- "Call Function" in the server view, and the server's `callfunction` and `callremote`. This is
  deliberate, see [Security](#security).
- Settings `AutoUpdateMode`, `ClickToRename`, `ClearOnFocus` and `ScaleType`.
- Windows can't be minimized, only closed.
- Settings and saved scripts last until Dex closes or you leave. They aren't stored between
  sessions, and the old Dex didn't store them either.
