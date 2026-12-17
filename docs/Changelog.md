# Changelog

Each release's files are on [GitHub](https://github.com/DrewBokman/NewDex/releases). NewDex
reports its version as `NewDex.Version`.

## 1.5.2

*December 17, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.5.2)

### For developers

- **More of Dex is typed.** The stores, the shared components, the server, `Api` and how Dex
  makes its windows are now `--!strict` and checked in CI. Each store exports its type, each
  component its options, and each app the context it's given.
- **Plain types for States, scopes and permissions.** `State.State`, `Scope.Scope` and the
  server's `Permissions` are plain table types, so modules can describe the part of one they use.

## 1.5.1

*December 17, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.5.1)

### Changed

- **Changing the theme is one step.** Every color changes to the new mode together, so nothing is
  drawn for a moment with some of the old mode's colors.
- **Several changes at once show once.** Opening a script, bringing back a draft, Remote Spy's
  "Show only this remote" and the sequence editor's add, delete and reset each update the window
  once, instead of showing a moment with half of the change. Opening a saved script no longer
  flashes it as unsaved.

### For developers

- **Working on the interface.** [Working on the interface](UI.md) explains how Dex's interface is
  built: States, scopes, components, the theme and adding a window.
- **`State.batch`.** Sets several States as one change, so their observers are told once.
- **Types are checked.** Files that start with `--!strict` are checked with luau-lsp in CI, with
  `lune run scripts/types`.
- **Smaller pieces.** The window manager is split into its parts in `Shell/Workspace`, and `Boot`
  holds how Dex starts, its windows and its extensions.

## 1.5.0

*December 16, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.5.0)

### Added

- **What's New.** The Dex menu opens this changelog inside Dex, newest release first. Each release
  folds open from its header.
- **Insert from a row.** A + shows on the Explorer row under the pointer. It opens the list of objects to insert into that instance.
- **Insert Object is grouped.** It groups its classes by kind (Scripts, Parts and Models, GUI, Lights and Effects, and more), with the ones you insert most, or common ones, in Frequently Used at the top.
- **Beautify and Minify in the script editor.** Beautify lays the code out again: a statement per
  line, indented by its blocks, with even spacing, and long tables with an entry per line. Comments and
  blank lines between code stay. Minify takes out comments and spaces and gives local variables short
  names, so the code is much smaller and runs the same. Both understand Luau's types and
  if-expressions. Ctrl+Z undoes either. In a narrow editor they're in the … menu.
- **Sounds.** Soft sounds for buttons, checkboxes, selecting in the Explorer, windows opening, closing and docking, code that
  runs or fails, and Dex finishing loading. They're Roblox's own UI sounds, so they play in any game.
  Turn them off in Settings. Games can change or mute each one, or all of them, in `Config.Sounds`,
  and portable Dex reads the same as attributes on its folder.
- **A goodbye.** Unloading Dex shows a text bubble in the bottom left corner that types "Thanks for
  using NewDex!" with a caret like the script editor's, a soft tick a letter, then winks.
- **Hidden services are folded away.** The Explorer lists the services Studio's Explorer shows, with
  the rest of the game's services, and internal objects such as FilteredSelection, under a "Hidden
  services" row at the bottom that opens with its caret. Searches still find everything.
- **Resize windows from any side.** A floating window resizes from each of its edges and corners, not
  just the bottom right. Resting the pointer on one lights up the edges it moves.
- **Held Backspace speeds up.** Holding Backspace in the script editor erases faster the longer it's
  held, then a word at a time. Ctrl+Z puts it all back in one step.
- **Names for Dex's own UI.** Dex's windows, rows and buttons have names, so they read clearly in an
  Explorer.
- **Settings explain themselves.** Rest the pointer on a setting to see what it does.
- **The saved scripts list can be hidden and resized.** It starts hidden, and shows by itself once there
  are saved scripts. Beside the code, ‹ hides it and the Scripts button brings it back. Drag its right
  edge to make it wider or narrower.
- **Usernames in Config.** `Users` takes usernames as well as user ids, such as
  `{ [123456789] = 3, ["Builderman"] = 2 }`. Usernames ignore case, so
  `["builderman"] = 2` works too.
- **Instances in the console link to the Explorer.** Code run with Dex prints an instance as its
  path, such as `Workspace.Baseplate`, instead of all its properties. Click the path to select the
  instance in the Explorer, on the client or the server.
- **Inline suggestions.** The script editor shows the selected suggestion faded after the caret,
  like VS Code, and Tab or Enter fills it in. Suggestions you pick often come first.
- **Auto close.** The script editor closes `(`, `[`, `{` and quotes as you type them, and Enter
  after `then`, `do`, `function()` or `repeat` adds the `end` or `until`. Picking a function from
  the suggestions adds its `()`, with the cursor between them.
- **Enter finishes block lines.** Enter anywhere in a `for`, `while` or `if` line that's missing its
  `do` or `then`, such as before the last `)` of `for i, v in pairs(workspace:GetChildren())`,
  keeps the line as it is, adds `do` or `then` and `end`, and puts the cursor inside the block.
- **Indent guides.** Faint lines in the script editor show each level of indentation.
- **Script editor settings.** Settings has a Script editor section to turn each of these off.

### Changed

- **Smoother windows.** Floating windows fade in as they grow from their middle and drift into place,
  and fade out as they shrink, instead of popping in from a corner and vanishing. Their frosted blur
  stays through the fade, so nothing jumps when it ends.
- **Long scripts are colored.** The script editor colors code of any length: past 20,000 characters it
  colors the lines in view as you scroll, and shows the whole script instead of cutting it off.
- **Beautify handles if-expressions.** Code with `if a then b else c` as a value, including inside
  `` `{...}` `` strings, keeps its indentation, where before everything after it moved further in.
- **A cleaner Dex menu.** The menu at the top fades in and out without a jump at the end, is split into Apps and Dex sections,
  marks open apps with a dot and an Open pill, and shows settings like Theme and Animations as plain
  values.
- **Attributes show by default** at the bottom of Properties.
- **Backspace erases a whole indent.** In the spaces at the start of a line, Backspace in the script
  editor goes back to the previous indent level, as Tab added a whole one. Delete still erases one space.
- **The Dex menu gets out of the way.** Opening an app from the menu at the top, or bringing one into
  view, closes the menu. Closing an app leaves it open, so you can close several.
- **Selection grows from the click.** Clicking a row in the Explorer grows its highlight out in a
  circle from where you clicked. Keyboard selection and Animations off show it at once.
- **Settings and the Dex menu look better.** Settings are grouped in cards. The Dex button has an
  arrow that turns when it opens, the menu is frosted, and open apps are marked with a dot.
- **Credits.** The loading screen, About window, README and docs now credit DrewBokman for
  remaking Dex, and the original Dex to Moon.
- **Faster loading screen.** It comes in and steps through loading a little quicker.
- **Selected rows join up.** Next to another selected row, a selected Explorer row's corners on that
  side are square, so a run of selected rows reads as one block.
- **Smaller Client/Server switcher.** It's a small control at the top left instead of a bar across
  the window.
- **Windows snap.** A dragged window lines up with the screen's edges and middle, the line below
  Roblox's buttons, and the edges of other windows near it. Resizing lines up the same way. Short guide
  lines fade in along the edges that lined up.
- **Dock zones are clearer.** Drag a window with the pointer near the left or right side of the screen,
  corners included, and a ghost grows out of the window to show where it will dock. The ghost slides
  between places and fades when you pull away.
- **Box selection in the Explorer.** Drag from empty space below the rows, or from the blank part of
  a row right of its name, to select every row the box covers. Ctrl or Shift adds to the selection,
  and a click on the empty space below the rows clears it. Dragging a name still moves it.
- **Windows stay clear of Roblox's buttons.** Docked sides and floating windows move below Roblox's top
  bar buttons when they'd be under them, and follow as those buttons come and go.
- **Classic theme.** A fourth theme that looks like the Dex in old Adonis, with the exact colors of
  Moon's original Dex and square corners.
- **A new About window.** Cards with the version, who remade Dex, the original author and everyone who
  worked on it before. The credits live in `Data/Credits.lua`, so they can be edited without touching
  the window's code.
- **Better hide tabs.** The tabs that hide a docked side are larger handles with a border and a chevron
  that turns when the side hides or shows. As Dex starts, they slide out once the windows are in.
- **See-through Explorer.** The Explorer's list is slightly see-through, with the game heavily blurred
  behind it, in every theme. Its title bar, Client/Server switcher and search bar stay solid.
- **Click your own UI to select it.** With Click to select on, clicking or tapping the game's own UI
  selects it in the Explorer, ahead of the world behind it. Invisible frames don't get in the way, and
  clicks on Dex select nothing.
- **Selected UI is easier to see.** Frames and other UI get a tinted box that flashes as it appears,
  drawn above all of the game's UI and lined up with UI that doesn't ignore the top bar. A ScreenGui
  gets a box around its UI (none if it has no UI), a hidden object gets a faint outline where it would
  be, and UI selected in StarterGui is highlighted where the player's copy of it is shown. Selecting
  something else slides the highlight there quickly, its corners rounding to match, instead of
  remaking it.
- **Clearer menus.** Right-click menus let more of the blurred game through, in every theme.

- **Full screen.** Dex's windows, menus and overlays ignore the GUI inset, so they cover the area
  under Roblox's top bar too. Menus, suggestions and dragged windows still line up with the pointer.
- **Remote Spy code is highlighted.** A selected call's code is colored like the script editor's,
  and it can still be selected and copied.

### Removed

- **Adonis update check.** The Adonis plugin no longer asks GitHub for the latest release or
  writes to Adonis's logs when one is out. With `ModuleId` set, servers still load the newest
  published NewDex.

### Fixed

- **Enter in the command bar.** Enter picks a suggestion without leaving a space after it, also where Enter types a line break before Dex sees the key.
- **The text cursor is back.** The script editor and the command bar show the text cursor and the selected text again.
- **Arrow keys stay in the Explorer.** They move through the Explorer without moving your character while the pointer is
  over it, in games with Server Authority too.
- **⌘ works on a Mac.** Dex's Ctrl shortcuts also take ⌘, so ⌘Z undoes and ⌘Y or ⇧⌘Z redoes in
  the script editor, ⌘A selects all, and ⌘C, ⌘X and ⌘V work in the Explorer.
- **Escape clears the Explorer's selection.** Roblox opens its menu on Escape, which games can't
  stop, but Dex no longer ignores the key: with the pointer over the Explorer, the selection clears too.
- **Undo and redo in the script editor.** Roblox's text box could undo on its own before Dex did,
  which left Ctrl+Z and Ctrl+Y doing nothing. Dex now puts that change back and uses its own history.
- **Teleport To works with Server Authority.** In those games the server moves your character, as a
  move made on the client would be undone. Parts only the server has can be teleported to as well.

## 1.1.1

*December 16, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.1.1)

### Added

- **Adonis plugin.** `Server-NewDex.rbxm` replaces Adonis's Dex with NewDex. `:dex` keeps its
  admin level, admin levels decide what players get, and Adonis's server rules for Dex are kept.
  See [Adonis](Adonis.md).
- **NewDex as a MainModule.** `NewDexModule.rbxm` loads NewDex with changes to its Config, for
  admin systems that load NewDex themselves. Published by asset id, it keeps servers on the newest
  release.
- **Publishing workflow.** Releases get the MainModule and the Adonis plugin attached, and the
  MainModule can be uploaded to Roblox with each release.

### Changed

- **The loading screen is a short sequence.** The game dims, the panel settles in, then its
  title, credits and progress bar follow. A shine runs along the bar, each step's text slides in,
  and each step stays up long enough to read.
- **Explorer and Properties come in as Dex starts.** They slide in from the right one after the
  other, and the Dex button drops in from the top.
- **Menus are frosted in Dark and Light.** Right-click and dropdown menus blur the game behind
  them, as they already did in Glass.

With animations off, or Roblox's Reduce Motion on, Dex opens without any of the waiting.

## 1.1.0

*December 16, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.1.0)

A large quality release: every part of Dex was reviewed for UI, UX and bugs, and well over a
hundred problems were fixed.

### Highlights

- **Phones and touch screens.** Windows, popovers and the launcher fit small screens, grips and
  buttons are touch-sized, and touching and holding opens menus.
- **Explorer keyboard navigation.** Arrow keys, Enter, Escape, Ctrl+A and Backspace over the list.
  Shortcuts no longer fire while you type in the chat or the developer console.
- **Fewer silent failures.** Refused actions, failed edits, failed runs and revoked access say
  why. Call Function shows what it returned.
- **Safer server.** NewDex's own script, remotes and players' copies of Dex are protected.
  Server output is batched and capped. Code you run is only printed with `LogSource` on.
- **A Remote Spy that holds up under load.** Size limits for calls with many arguments, a
  per-watcher budget, and ignored remotes are filtered on the server.
- **A better script editor.** Undo and redo, Tab and Shift+Tab on selections, clickable
  completions, and drafts that survive Dex being given again.
- **Readable themes.** Faint text in Light and text on Glass reach 4.5:1 contrast.
- **Test places** have a baseplate and a spawn.

### Upgrading from 1.0.0

Install the whole model: the client and server parts changed together.

- Group rules with `MinRank = 0` no longer give their rank to every player.
- `CodeExecution.LogToOutput` no longer prints the code; set `LogSource = true` for that.
- Requests that would change, copy or remove NewDex's own instances are refused.
- Server output is cut at 4,000 bytes a message, and 200 messages and 100,000 characters a second
  for each Dex user.
- `close` is a built-in action; don't replace it in `NewDex.Actions`.
- `NewDex.Version` is `"1.1.0"`. 1.0.0 reported `"2.0.0"`.

The [release notes](https://github.com/DrewBokman/NewDex/releases/tag/v1.1.0) list every fix.

## 1.0.0

*December 16, 2026* · [Release](https://github.com/DrewBokman/NewDex/releases/tag/v1.0.0)

The first release: Dex rebuilt as a standalone tool for your own games.

- Explorer, Properties, Console, Model Viewer and Settings, with a server view of instances that
  don't replicate.
- Remote Spy and code execution, each with its own minimum rank.
- Ranks from user ids, groups, the owner, Studio play tests or your own function.
- Portable Dex: a single ScreenGui for StarterGui, with no setup.
- Dark, Light and Glass themes. Glass blurs the game behind Dex with UIBlur.
- A server API for admin systems, and a documentation site.
