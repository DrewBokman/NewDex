# Setup and configuration

## Installing

Put the `NewDex` script in **ServerScriptService**. It holds:

| Child | What it is |
|---|---|
| `Config` | The settings below. |
| `Api` | The server module. Other scripts can require it, see [Api.md](Api.md). |
| `Server` | Permissions, actions, the server view, the Remote Spy and code execution. |
| `Dex_Client` | The interface. A copy is put in a player's PlayerGui when they open Dex. |

On start, NewDex creates three remotes in ReplicatedStorage: `NewDex_Event`, `NewDex_LogEvent` and
`NewDex_SpyEvent`. Every request is checked on the server. A player who wasn't given Dex is
refused, and optionally kicked.

## Opening Dex

- Type `/dex` or `;dex` in chat (`ChatCommands`). Only players who can use Dex get it.
- Set `GiveOnJoin = true` to give it to them when they join.
- Call `Api.Give(player)` from your own scripts.

Opening Dex again restarts it. To close it, use **Unload Dex** in its launcher. When the server
revokes Dex, it tells the client to close it, and the player is shown why.

## Ranks

A player's rank is the highest rank any rule gives them. Players without a rank can't use Dex.

| Option | Default | Meaning |
|---|---|---|
| `Users` | `{}` | `[userId] = rank`. |
| `Groups` | `{}` | `{ GroupId = id, MinRank = roleRank, Rank = rank }`. Members whose role rank is at least `MinRank` (default 1) get `Rank`. `MinRank` must be at least 1: a lower value is treated as 1 (members only) with a warning, and a `MinRank` that isn't a number matches nobody. |
| `OwnerRank` | `3` | The game's owner: the user who owns it, or the owner role (255) of the group that owns it. `nil` for none. |
| `StudioRank` | `3` | Everyone in a Studio play test, Team Test included. `nil` for none. |
| `GetRank` | `nil` | `function(player): number?`, for game passes, your own admin system and so on. It runs when the player joins. Errors are warned and ignored. |

Ranks are worked out when a player joins. To change them while the game runs, use
`Api.SetRank`.

## Features

`Features` sets the minimum rank for each feature. Use `false` to turn a feature off for everyone.

| Feature | Default | Gives |
|---|---|---|
| `Dex` | `1` | Explorer, Properties, Console, Model Viewer, Settings and the server view, including editing. |
| `RemoteSpy` | `2` | The Remote Spy window. |
| `CodeExecution` | `3` | The command bar, the script editor and saved scripts. |

Players only receive the windows they can use. The Remote Spy and code execution modules are
removed from their copy of Dex, and the server checks the rank again on every request.

> Anyone with `Dex` can change and delete anything in the game, on the server too. Players are
> protected: their `Name`, `UserId` and `Parent` can't be changed, and only players of a lower
> rank can be removed. NewDex's own instances (the script, the remotes and the copies of Dex given
> to players) can't be changed, copied or removed through Dex. Give `Dex` only to people you trust
> with your game.

Server output reaches Dex users in batches. A message longer than 4,000 characters is cut, and at
most 200 messages and 100,000 characters are sent each second. The Console counts the messages
that were left out.

## Other options

| Option | Default | Meaning |
|---|---|---|
| `ChatCommands` | `{ "/dex", ";dex" }` | Chat messages that open Dex. Commands starting with `/` are also registered as TextChatCommands, so they don't show in chat. |
| `GiveOnJoin` | `false` | Give Dex to players who can use it when they join. |
| `KickUnauthorized` | `false` | Kick players who use the remotes without being given Dex. They're always refused, and a warning is printed at most every 30 seconds per player. |
| `CodeExecution.ServerCompiler` | `"Auto"` | `"Auto"` uses Roblox's `loadstring` if `LoadStringEnabled` is on, and Lumen otherwise. `"Native"` or `"Bundled"` forces one. |
| `CodeExecution.LogToOutput` | `true` | Print the name and user id of the player, where the code ran and how long it is to the server output for every run. Everyone with Dex sees the server output in the Console. |
| `CodeExecution.LogSource` | `false` | Also print the code itself. Everyone with Dex can read it, including ranks that can't run code. |
| `RemoteSpy.IgnoredNames` | `{}` | Remote names that are never recorded. |
| `RemoteSpy.MaxCallsPerSecond` | `120` | Calls sent to each watcher per second. Calls over the limit are counted and shown as dropped. |
| `RemoteSpy.MaxDepth`, `MaxEntries` | `3`, `40` | How much of a table argument is shown. |

## Checking it works

1. Build the test place with `rojo build -o NewDex.rbxl place.project.json` and open it in Studio.
2. Press Play and type `/dex`. The Explorer and Properties windows should open.
3. Switch the Explorer to **Server**. ServerScriptService should show `NewDex` and its children.
4. Open **Remote Spy**, fire a RemoteEvent from a LocalScript, and check that the call appears.
5. Open **Console**, switch it to **Server**, run `print(owner)` in its command bar, and check
   that your name is printed.
