# Server API

```lua
local NewDex = require(game:GetService("ServerScriptService").NewDex.Api)
```

The module can be required before the NewDex script has started it. Call these functions on the
server only.

## Access

### `NewDex.Give(player): boolean`

Gives the player Dex, or restarts it if they already have it. Returns `false` if their rank
doesn't allow the `Dex` feature. They only get the windows their rank allows.

### `NewDex.Revoke(player)`

Tells the player's client to close Dex, removes its GUI a few seconds later, and refuses their
requests until they're given it again.

### `NewDex.SetRank(player, rank: number?)`

Replaces the rank the config gives the player, until they leave. `nil` goes back to the config's
rank. If the new rank is lower than the rank they had when they were given Dex, or no longer
allows Dex, Dex is revoked. If it no longer allows the Remote Spy, they stop getting calls.

```lua
-- From your own admin system
YourAdmin.RankChanged:Connect(function(player, adminLevel)
	NewDex.SetRank(player, if adminLevel >= 300 then 3 elseif adminLevel >= 100 then 1 else nil)
end)
```

### `NewDex.GetRank(player): number?` and `NewDex.Allows(player, feature): boolean`

These read a player's rank, and check whether it allows `"Dex"`, `"RemoteSpy"` or `"CodeExecution"`.

## Remote Spy

### `NewDex.RemoteSpy:WrapInvoke(remoteFunction, handler)`

Sets `remoteFunction.OnServerInvoke` to `handler` and records each invoke, with its arguments and
what it returned. Roblox doesn't let the spy see RemoteFunction invokes any other way.

```lua
NewDex.RemoteSpy:WrapInvoke(ReplicatedStorage.GetInventory, function(player, category)
	return Inventory.get(player, category)
end)
```

### `NewDex.RemoteSpy:Log(remote, direction, method, player, args, result?)`

Records a call yourself, for example events the server fires:

```lua
local args = table.pack(damage, position)
NewDex.RemoteSpy:Log(HitEvent, "ToClient", "FireClient", player, args)
HitEvent:FireClient(player, damage, position)
```

`direction` is `"ToServer"` or `"ToClient"`. `args` and `result` are `table.pack` results.
Nothing is recorded, and almost no work is done, while nobody has the Remote Spy open.

## Custom actions

`NewDex.Actions` holds what the client can ask the server to do. Each action is called as
`action(session, args, player)`, and only for players who have been given Dex and still have
the rank for it. Names are lowercase. Your actions must check any other permission themselves:

```lua
NewDex.Actions.resetdata = function(_session, args, player)
	assert(NewDex.Allows(player, "CodeExecution"), "Not allowed.")
	assert(typeof(args[1]) == "Instance" and args[1]:IsA("Player"), "Pick a player.")
	PlayerData.reset(args[1])
	return true
end
```

On the client, a Dex extension calls it with `Server.invoke("ResetData", player)`. See
[Architecture.md](Architecture.md#extensions).
