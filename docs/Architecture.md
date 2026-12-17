# How it works

## Layout

```
src/                              NewDex (Script), starts Api
  Config.luau                     settings
  Api.luau                        remotes, sessions, chat commands, the public API
  Server/
    Permissions.luau              ranks from the config, feature checks
    Actions.luau                  edits the client can ask for
    ServerContext.luau            the server view: ids for instances clients can't see
    RemoteSpy.luau                records remote calls and sends them to watchers
    CodeExecution.luau            runs code, checks syntax, keeps saved scripts
  Dex_Client/                     ScreenGui copied into a player's PlayerGui
    main_NewDex/                  LocalScript: the interface
      Core/                       State, Scope, Batch, Signal, Window, New, Highlighter, ...
      Theme/                      colors, fonts, motion, sounds
      Components/                 buttons, fields, menus, dialogs, virtual lists, editors
      Data/                       reflection from ReflectionService, icons, class order, credits,
                                  and What's New's changelog (made from docs/Changelog.md)
      Stores/                     instance trees, selection, properties, logs, server access
      Actions/                    explorer actions for the client and server views
      Shell/                      windows, docking, snapping, launcher, loading screen, goodbye
      Apps/                       Explorer, Properties, Console, Model Viewer, Settings, About,
                                  What's New
      Boot/                       how Dex starts: its windows, extensions, and closing it
      Extensions/
        CodeExecution/            command bar, script editor, Lumen
        RemoteSpy/                Remote Spy window, store, Format (shared with the server)
scripts/                          lune run scripts/changelog: What's New's data from the changelog
                                  lune run scripts/types: checks the types of --!strict files
tests/                            Lune tests
```

`tests/DexLayers.spec.luau` checks which folders may require which. Core uses nothing else,
Stores never create UI, and apps don't use each other. `init.client.lua` makes the stores and the launcher,
and `Boot` connects the apps to them.

## Reactive interface

Interface code builds instances with `New(scope, className, props)`. A prop can be a `State`,
and the instance then follows it. Each window, row and popup owns a `Scope`, which disconnects,
destroys and cancels everything it created when it's cleared. Unloading Dex destroys the root
scope. `State.batch` changes several States as one. Long lists use `VirtualList`, which only creates rows for the visible part of a list.
[Working on the interface](UI.md) explains how to change it.

## Requests

The client calls `NewDex_Event` (a RemoteFunction) as `(action, ...)`. The server:

1. Refuses players it never gave Dex to, and kicks them if `KickUnauthorized` is on.
   Unknown actions are refused without a kick.
2. Revokes Dex if the player's rank went down since they got it.
3. Looks up the action in `Api.Actions`, by its lowercase name.
4. Turns `{ DexRef = id }` arguments into the server instances they name, and turns instances
   in the result back into ids (`ServerContext.decode` and `encode`).
5. Refuses arguments that are NewDex's own instances, except for `servercontext`. Actions also
   refuse to move, copy or remove anything that contains them.

Each copy of Dex has a `DexSession` attribute, the id of the session the server gave it.
`NewDex_LogEvent` carries:

- `{ Logs, Dropped }`: a batch of server output, sent to every open copy every 0.1 seconds.
  `Dropped` counts the messages left out to stay within the limits. The console also fetches the
  last 500 lines when it opens.
- `{ Close, Session, Reason }`: Dex was revoked. The copy for that session closes and shows the
  reason.
- `{ Notice, Session }`: something to tell the player, such as that their new rank allows more.

A copy that the player unloads sends the `close` action with its session id, so the server stops
sending it output. `NewDex_SpyEvent` carries Remote Spy batches.

## Server view

Clients can't receive instances that don't replicate, so `ServerContext` gives each player a
session that maps instances to numeric ids. Ids are never reused. The client asks for:

| Request | Answer |
|---|---|
| `children(id, watch)` | The children's descriptions: id, name, class, whether it has children, parent id, enabled. Optionally watches the instance for changes. |
| `changes()` | The children of watched instances that changed since the last call, as differences: `{ Id, Added, Removed, Count }`, after the first full list. |
| `inspect(ids, properties)` | Property values, attributes and tags for up to 50 instances. |
| `search(query)` | `{ Results, Truncated }`: up to 500 matches, and whether there were more. Searched in chunks; a newer search cancels the older one. |
| `locate(instance)`, `describe(id)` | The chain from `game` to an instance. |

Sessions that make no request for 15 seconds are dropped. The client starts a new one if it's
still open. Removed instances are swept so they can be garbage collected.

## Extensions

After it makes its windows, Dex requires every ModuleScript in `main_NewDex/Extensions` and
calls it with:

| Field | |
|---|---|
| `Scope` | Dex's root scope. |
| `API` | Reflection data. |
| `Overlay` | A ScreenGui for menus and dialogs. |
| `Portable` | Whether Dex runs without the NewDex server. |
| `Console` | `{ Window, Content, View, Footer, AddButton, Log }` of the Console. `Log(context, message, messageType)` adds a line to the `"Client"` or `"Server"` log. |
| `AddWindow(options)` | Adds a window and a launcher entry. `options` has `Title`, `Size`, `Dock` and `Build(scope, content)`. Returns the window: `Open` (a State), `Show()`, which opens it or brings it into view, and `IsShown()`. `Console.Window` has the same fields. |
| `AddUnloadCheck(check)` | `check()` is asked before the player unloads Dex, and returns what would be lost, such as unsaved work, or `nil`. The Unload Dex dialog shows it. |

Code execution and the Remote Spy are both extensions. The server removes an extension from a
player's copy when their rank doesn't allow its feature. A failing extension is warned about and
skipped.

To add your own, put a ModuleScript in `Extensions` that returns `function(dex)`. Add server
actions for it to `Api.Actions` (see [Api.md](Api.md#custom-actions)), and call them with
`require(Dex.Stores.Server).invoke(name, ...)`.
