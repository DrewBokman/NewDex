# NewDex

NewDex is an in-game explorer for Roblox games you develop. It gives an Explorer, Properties
editor, Console, Model Viewer, **Remote Spy** and **code execution** to the people you choose,
while the game is running. Its server view also shows what only the server can see.

NewDex is a complete remake of Dex by [DrewBokman](https://github.com/DrewBokman), built on the
Dex from the [Adonis](https://github.com/Epix-Incorporated/Adonis) admin system and taken out so
that it works on its own. It does not need Adonis or any other admin system.

> NewDex is a tool for your own games. It is installed by the game's developer and permission
> checks run on the server. It is not an exploit, and it can't be injected into games you don't
> own.

![NewDex Explorer and Properties in a running game](docs/assets/screenshots/explorer-properties.png)

## Features

| | |
|---|---|
| **Explorer** | Virtualized tree that stays fast on very large games. Search runs in chunks you can cancel. Has drag-to-reparent, box selection, click-to-select in the world and in your UI, keyboard shortcuts, and group, ungroup and duplicate. A + on the hovered row inserts objects from a list grouped by kind, with the ones you use most at the top. Services Studio hides are folded away. |
| **Server view** | Switch between Client and Server. The server view browses, searches and edits instances that never replicate, such as ServerStorage and ServerScriptService. |
| **Properties** | Edits every property type, with color, BrickColor and sequence editors, attributes and CollectionService tags. Edits apply to the whole selection. |
| **Console** | Client and server output, with type filters and search. Instances your code prints link to the Explorer. |
| **Remote Spy** | Every RemoteEvent call clients send to the server, and every call the server sends to you. Arguments are shown as Luau, with code that makes the same call again. |
| **Code execution** | Command bar and script editor with highlighting, linting, autocomplete with inline suggestions, auto close, Beautify and Minify, and saved scripts. Runs code on the server or on your client, compiled by [Lumen](https://github.com/DrewBokman/Lumen), so modern Luau works even with `LoadStringEnabled` off. |
| **Model Viewer** | Shows any model in a viewport you can rotate. |
| **Themes** | Dark, Light, Glass (see-through panels that blur the game behind them with Roblox's `UIBlur`) and Classic, with the colors of Moon's original Dex. Switch in Settings or the Dex menu. |
| **Windows** | Dock to either side, float, snap to the screen and to each other, and resize from any edge. Soft Roblox UI sounds, which games can change or turn off. What's New shows the changelog inside Dex. |
| **Ranks** | Decide who gets Dex, the Remote Spy and code execution: by user id, group role, game ownership, Studio, or your own function. |

## Screenshots

<table>
<tr><td width="50%"><img src="docs/assets/screenshots/server-explorer.png" alt="Server view"><br><b>Server view</b>: The Server tab browses instances that never replicate, such as ServerStorage.</td><td width="50%"><img src="docs/assets/screenshots/console.png" alt="Console"><br><b>Console</b>: Client and server output with type filters, search and a command bar with Luau highlighting.</td></tr>
<tr><td width="50%"><img src="docs/assets/screenshots/remote-spy.png" alt="Remote Spy"><br><b>Remote Spy</b>: Calls to and from the server, with each call's arguments and code that makes it again. (Mockup drawn from the window's layout; the calls are example data.)</td><td width="50%"><img src="docs/assets/screenshots/model-viewer.png" alt="Model Viewer"><br><b>Model Viewer</b>: Any model in a viewport you can rotate and zoom.</td></tr>
<tr><td width="50%"><img src="docs/assets/screenshots/color-picker.png" alt="Color editor"><br><b>Color editor</b>: HSV, RGB and hex input, with swatches and a before/after preview.</td><td width="50%"><img src="docs/assets/screenshots/brickcolor-picker.png" alt="BrickColor picker"><br><b>BrickColor picker</b>: Every BrickColor, searchable by name.</td></tr>
<tr><td width="50%"><img src="docs/assets/screenshots/colorsequence-editor.png" alt="ColorSequence editor"><br><b>ColorSequence editor</b>: Drag keypoints along the gradient and change their colors.</td><td width="50%"><img src="docs/assets/screenshots/numbersequence-editor.png" alt="NumberSequence editor"><br><b>NumberSequence editor</b>: Keypoints on a graph, with time, value and envelope.</td></tr>
<tr><td width="50%"><img src="docs/assets/screenshots/menu.png" alt="Dex menu"><br><b>Dex menu</b>: Open any window, switch theme and animations, or unload Dex.</td></tr>
</table>

## Install

1. Get `NewDex.rbxm`: download it from the
   [latest release](https://github.com/DrewBokman/NewDex/releases/latest), or build it yourself
   (see [Development](#development)).
2. Put it in **ServerScriptService**.
3. Open `NewDex > Config` and choose who may use it. With the default config, the game's owner
   and everyone in Studio play tests can use everything.
4. Play, then type `/dex` in chat.

See [docs/Setup.md](docs/Setup.md) for every option.

```lua
-- NewDex > Config (excerpt)
Users = { [123456789] = 3, ["Builderman"] = 2 },
Groups = { { GroupId = 1234567, MinRank = 250, Rank = 2 } },
Features = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 },
ChatCommands = { "/dex", ";dex" },
```

Other server scripts can control it, for example to connect it to your own admin system:

```lua
local NewDex = require(game:GetService("ServerScriptService").NewDex.Api)
NewDex.SetRank(player, 3)
NewDex.Give(player)
```

See [docs/Api.md](docs/Api.md).

### Portable Dex

Need it without any setup? `NewDexPortable.rbxm` (also in the
[latest release](https://github.com/DrewBokman/NewDex/releases/latest)) is a single ScreenGui for
**StarterGui**, with no ranks and no server part. It's for testing: everything runs on the
player's own client, and edits don't replicate. See [docs/Portable.md](docs/Portable.md).

### Adonis

Using Adonis? `Server-NewDex.rbxm` (in the
[latest release](https://github.com/DrewBokman/NewDex/releases/latest)) replaces Adonis's Dex with
NewDex: `:dex` keeps its admin level, and admin levels decide what players get. Put it in
**Adonis_Loader > Config > Plugins**. See [docs/Adonis.md](docs/Adonis.md).

## Documentation

The documentation is published at **https://drewbokman.github.io/NewDex/**. Its sources are in
[`docs/`](docs).

- [Setup and configuration](docs/Setup.md)
- [Server API](docs/Api.md)
- [Portable Dex](docs/Portable.md)
- [Adonis](docs/Adonis.md)
- [Remote Spy](docs/RemoteSpy.md)
- [Code execution](docs/CodeExecution.md)
- [Improvements over the old Dex](docs/Improvements.md)
- [How it works](docs/Architecture.md)
- [Changelog](docs/Changelog.md)

## Development

Tools are pinned in `aftman.toml`: Rojo, Selene, Lune and luau-lsp. To change
the interface, start with [docs/UI.md](docs/UI.md).

```bash
aftman install
```

```bash
rojo build -o NewDex.rbxm default.project.json
```

```bash
rojo build -o NewDex.rbxl place.project.json
```

```bash
rojo build -o NewDexPortable.rbxm portable.project.json
```

```bash
rojo build -o NewDexModule.rbxm module.project.json
```

```bash
rojo build -o Server-NewDex.rbxm adonis.project.json
```

```bash
selene generate-roblox-std
```

```bash
selene src module adonis scripts
```

```bash
for test in tests/*.spec.luau; do lune run "$test"; done
```

```bash
lune run scripts/changelog
```

`default.project.json` builds the model you install. `module.project.json` builds NewDex as a
MainModule that other scripts load, and `adonis.project.json` builds the Adonis plugin with that
module bundled. `place.project.json` builds a test place
with NewDex in ServerScriptService, which you can also serve with `rojo serve place.project.json`.
The Lune tests check modules that run outside Roblox, some of them on fake instances: permissions,
the server's actions, sessions and server view, the Remote Spy formatter and queue, code execution
with Lumen, Dex's layers, its stores and actions, windows, components and list windowing, and the
script editor's lexer, linter, completion and formatter, sounds, and the changelog. They don't replace a play test
in Studio.

What's New in Dex is made from [docs/Changelog.md](docs/Changelog.md). Edit the changelog only: CI
updates `Data/Changelog.lua` on main, and `lune run scripts/changelog` updates it locally to see a
change in Studio first.

## Credits and license

- **NewDex was remade from the ground up by [DrewBokman](https://github.com/DrewBokman)**: the
  interface and themes, the server view, the Remote Spy, the script editor and code execution, the
  standalone release and the Adonis plugin.
- The original Dex was made by Moon (LorekeeperZinnia). This version keeps the original credits.
- Earlier work on Dex inside Adonis: SnowyShiro, karl-police, EasternBloxxer, xs4u and
  GuestDaProtogen.
- [Lumen](https://github.com/DrewBokman/Lumen), also made by DrewBokman, compiles and runs code for
  code execution.

MIT, see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
