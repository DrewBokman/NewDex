# Portable Dex

Portable Dex is NewDex without its server part. It's one ScreenGui, `NewDexPortable.rbxm`, built
from the same interface. It has no ranks, no remotes and no setup: put it in **StarterGui** and
every player gets Dex.

```bash
rojo build -o NewDexPortable.rbxm portable.project.json
```

`portable-place.project.json` builds a test place with it in StarterGui.

## What it does and doesn't do

Everything happens on the player's own client. Nothing it changes replicates to the server or to
other players, so it can't be used to change your game for anyone else.

| | Portable | NewDex |
|---|---|---|
| Explorer, Properties, Model Viewer, Settings | Yes, for what the client can see | Yes |
| Edits | On this client only | On the server, replicated to everyone |
| Server view | No | Yes |
| Console | Client output | Client and server output |
| Remote Spy | Calls the server sends to this client | Calls in both directions |
| Code execution | On this client, compiled by Lumen on the client | On the server or the client |
| Saved scripts | Until Dex is unloaded | Until the player leaves |
| Who gets it | Every player | Players with a rank |

Requests that need the server, like running code on the server or the server view, are refused
with a message saying they need the NewDex server.

## Options

Set these attributes on the `Dex_Client` ScreenGui:

| Attribute | Default | Meaning |
|---|---|---|
| `Portable` | `true` | Runs without the server. Leave it on. |
| `OnlyInStudio` | `false` | When on, Dex removes itself outside Studio play tests. |
| `Sounds` | `true` | `false` mutes Dex's sounds. |
| `SoundVolume` | `1` | Scales every sound's volume. |
| `Sound<Name>` | | A sound to play in place of one of Dex's, such as `SoundClick` set to `rbxassetid://123`, or empty to mute it. The names are the same as `Config.Sounds.Custom`'s in [Setup](Setup.md). |

## Things to know

- Players get everything the client can already see. That's the same as what an exploiter
  sees, but it makes your client-side structure and client code execution available to anyone.
  Turn on `OnlyInStudio`, or use it only in test places, if you don't want that.
- **Unload Dex** removes it until the player rejoins, because the ScreenGui doesn't reset on spawn.
- If the full NewDex gives a player Dex, the portable copy unloads itself, and the reverse also
  happens.
