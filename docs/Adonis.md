# Adonis

`Server-NewDex` is an Adonis plugin that replaces Adonis's Dex with NewDex. Adonis keeps
deciding who can use Dex, and NewDex keeps itself up to date.

## Install

1. Get `Server-NewDex.rbxm` from the
   [latest release](https://github.com/DrewBokman/NewDex/releases/latest), or build it with
   `rojo build -o Server-NewDex.rbxm adonis.project.json`.
2. Put it in **Adonis_Loader > Config > Plugins**. Keep its name: Adonis runs plugins whose
   names start with `Server-` on the server.
3. Open the `Server-NewDex` module and check `SETTINGS` at the top.
4. Play, then type `:dex`.

Don't also put the `NewDex` script in ServerScriptService: the plugin loads its own. If it's
there, the plugin uses it as it is, with its own Config, and warns.

## What it changes

| | Adonis's Dex | With Server-NewDex |
|---|---|---|
| `:dex` | Gives Adonis's Dex | Gives NewDex. Same command, aliases and admin level, so a change to it in Adonis's `Permissions` setting still applies. |
| What you get | Everything, at one level | By admin level: Dex, then the Remote Spy, then running code (see below) |
| Level changes | Kept until Dex is closed | Followed: a lower level closes Dex, a higher one offers the new tools |
| Removing players | Only players with a lower admin level | The same |
| `:clearguis` | Removes the Dex GUI on the client | Closes NewDex for the player |
| Closing someone's Dex | | `:undex <player>`, for players with a lower admin level |
| Unauthorized remote use | Kicked | Kicked |
| Code run with Dex | | Written to Adonis's command logs, with the code |
| `Variables.NewDex` | Adonis's Dex | NewDex, with the same `Actions`, `GiveDexToPlayer` and `Authorized` |

Adonis's other explorer, `:explorer`, isn't changed.

## Ranks from admin levels

NewDex gives features by rank. The plugin turns Adonis admin levels into ranks with `Ranks`:

```lua
Ranks = {
	{ Level = 300, Rank = 2 }, -- Head admins: Dex and the Remote Spy, like Adonis's own Dex
	{ Level = 900, Rank = 3 }, -- Creators: also running code
},
```

A player gets the highest rank whose `Level` they reach. With NewDex's default `Features`, rank 1
opens Dex, rank 2 adds the Remote Spy, and rank 3 adds running code. Anyone Adonis lets use `:dex`
gets at least the rank that opens Dex, even below every `Level` in `Ranks`.

NewDex's own ways to give ranks (`Users`, `Groups`, the owner, Studio play tests and its chat
commands) are off. To change any other NewDex setting, add it to `NewDex` in `SETTINGS`; it's
passed to NewDex's [Config](Setup.md):

```lua
NewDex = {
	Features = { Dex = 1, RemoteSpy = 2, CodeExecution = false }, -- Nobody runs code
	RemoteSpy = { IgnoredNames = { "MouseMoved" } },
},
```

## Staying up to date

Each new server loads NewDex when Adonis starts:

- **With `ModuleId` set**, it loads the newest version of that published MainModule. When a
  NewDex release is published, the
  [publish-module workflow](https://github.com/DrewBokman/NewDex/blob/main/.github/workflows/publish-module.yml)
  uploads it to that asset, and new servers get it without anyone touching the game.
- **With `ModuleId = 0`**, or if the published module can't be loaded, it uses the copy bundled
  inside the plugin. That copy changes when you update the plugin.

With `CheckForUpdates` on and HTTP requests allowed, the plugin also writes a line to Adonis's
script logs when a newer NewDex release is out than the server runs.

### Publishing the module

To load NewDex by asset id, publish it once:

1. Build it with `rojo build -o NewDexModule.rbxm module.project.json`, or take
   `NewDexModule.rbxm` from a release.
2. In Studio, insert it, right-click `MainModule` and choose **Save to Roblox**. Distribute it
   on the Creator Store if games you don't own will load it.
3. Put its asset id in `ModuleId`.

For the workflow to update the asset with each release, add an Open Cloud API key with the
`assets:write` permission as the `ROBLOX_API_KEY` secret, and the asset id as the
`NEWDEX_MODULE_ASSET_ID` variable, in the repository's settings.

## For config plugins

Adonis's Dex let config plugins add server actions. They still work:

```lua
-- Adonis_Loader > Config > Plugins > Server-MyDexActions
return function(Vargs)
	local NewDex = Vargs.Server.Variables.NewDex
	NewDex.Actions.resetdata = function(session, args, player)
		return MyData.reset(args[1])
	end
end
```

Actions are called as `action(session, args, player)`, and `session.Clipboard` is kept as it was.
`Variables.NewDex.Api` is NewDex's [server API](Api.md). Plugins can load in any order, so a
config plugin that may run first should wait for it:

```lua
local Variables = Vargs.Server.Variables
while not (Variables.NewDex and Variables.NewDex.Api) do
	task.wait()
end
```

## Using NewDex from another admin system

The MainModule isn't only for Adonis. It returns a function that loads NewDex with changes to its
Config, and returns the server API:

```lua
local loadNewDex = require(assetId) -- or require(path.to.MainModule)
local NewDex = loadNewDex({
	ChatCommands = {},
	OwnerRank = false, -- false turns an option off
	GetRank = function(player)
		return MyAdmin.getDexRank(player)
	end,
})
```

`Features`, `CodeExecution` and `RemoteSpy` are merged into the Config's own tables; other keys
replace the Config's values. NewDex loads once per server; later calls return the same API.
