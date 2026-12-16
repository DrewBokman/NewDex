# Remote Spy

The Remote Spy lists the remote calls in your game while you play. Each call shows its time,
direction, remote, player and arguments. Selecting a call shows its arguments as Luau and the code
that makes the same call again, which you can select and copy. It needs the `RemoteSpy` feature.

![The Remote Spy window: the call list, with the selected call's arguments and code below](assets/screenshots/remote-spy.png){ .nd-shot }

<small>A mockup drawn from the window's layout; the calls are example data.</small>

## What it records

| Call | Recorded? |
|---|---|
| `RemoteEvent:FireServer` and `UnreliableRemoteEvent:FireServer`, from **any** player | Yes. The server records these and sends them to you. |
| `FireClient` and `FireAllClients` that reach **your** client | Yes. Your client records these. |
| Events the server sends to **other** players | Only if the game reports them with [`RemoteSpy:Log`](Api.md#newdexremotespylogremote-direction-method-player-args-result). |
| `RemoteFunction:InvokeServer` | Only for functions set up with [`RemoteSpy:WrapInvoke`](Api.md#newdexremotespywrapinvokeremotefunction-handler). |
| `InvokeClient`, BindableEvents | No. |

Roblox lets the server see what clients send, and a client see what it receives. It doesn't let
anyone see another script's RemoteFunction callback or events sent to other players. That's
why the spy records what it can by itself and lets the game report the rest.

## Using it

- **Record** turns recording on and off. Recording only runs while the window is open.
- **All / To server / To client** filters calls by direction. **Mine** hides calls other players
  sent, and calls the server sent to other players.
- **Filter by remote** matches the remote's path, written as code or as the Explorer shows it
  (`ReplicatedStorage.Remotes.Hit`), and the remote's name.
- Right-click or touch and hold a call to **show only this remote**, to **ignore this remote**, or
  to stop ignoring remotes. **Show only this remote** shows that remote exactly, until you edit the
  filter text.
- Ignoring a remote and **Mine** also stop the server from sending you those calls, so they don't
  use up your share of `MaxCallsPerSecond`.
- While the pointer is on the list, new calls wait so the list doesn't move under it, and the
  bottom line counts them.
- The bottom line counts the calls shown, the calls the server dropped because of
  `MaxCallsPerSecond`, and the remotes you ignored.
- Times are the server's time, with milliseconds, so calls recorded on the server and on your
  client are in order.
- The detail pane shows each argument's type. Arguments are written as Luau: instances as paths
  such as `game:GetService("ReplicatedStorage").Remote`, and values such as Vector3, CFrame and
  Color3 as constructors. Large tables are shortened (`MaxDepth`, `MaxEntries`), long strings are
  cut at 400 characters, and cycles are marked.
- The code for a call sent to a client says to run it on the server, and passes the player to
  `FireClient`.

## Costs and caveats

- Nothing listens to remotes while nobody watches. When the first watcher starts, the server
  connects to every RemoteEvent in the game, and to new ones as they appear. When the last
  watcher stops, it disconnects again.
- **Queued events.** Roblox queues the calls to a RemoteEvent that nothing listens to, and hands
  them to the first connection. If a script connects to a remote late, the spy can take that
  remote's queue: on the server for calls from clients, and on your client for calls to you. This
  only happens with the spy open, and only to remotes no script listened to yet.
- Arguments are written as text on the server before they're sent, so instances that only
  exist on the server still show as paths. At most 50 arguments and 8,000 characters of them are
  kept for each call, and the code says how many were left out. An argument longer than 2,000
  characters is replaced by a note. Your client makes the code that repeats a call, so it isn't
  sent twice.
- Text from a call, such as an instance's name, is never placed so that it could end a comment
  in the code shown. Copying the code doesn't run anything hidden in an argument.
- A watcher whose rank no longer allows the Remote Spy stops getting calls, and the window says so.
- Each watcher gets at most `MaxCallsPerSecond` calls and 100,000 characters of calls per second,
  sent every 0.1 seconds. The rest are counted as dropped. Calls are only written out while a
  watcher has room for them this second.
- Events the game reports with `Log` aren't shown twice to the player who got them: their client
  already records them.
- The window keeps the last 1000 calls.

## Compared with the old Adonis Remote Spy

An earlier Remote Spy was written for the Adonis Dex
([Epix-Incorporated/Adonis#2023](https://github.com/Epix-Incorporated/Adonis/pull/2023)). This one
keeps its ideas: server and client recording, a block list, and a detail view with each
argument's type. It changes these:

| Old | NewDex |
|---|---|
| Listened to every RemoteEvent from the moment the server started, so it could take queued events while nobody was watching. | Listens only while someone has the window open. |
| Sent the raw arguments to watchers, so server-only instances arrived as `nil`, and payloads had no size limit. | Writes arguments as Luau on the server, with depth, entry and length limits. |
| Sent one RemoteEvent per call per watcher. | Sends batches every 0.1 s, with a per-watcher rate limit and a dropped-call count. |
| Marked RemoteFunctions as seen but couldn't record them. | `WrapInvoke` records invokes and their results, and `Log` records anything else. |
| RemoteEvents only. | RemoteEvents and UnreliableRemoteEvents. |
| Only showed the call. | Shows code that makes the same call again. |
