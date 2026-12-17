---
hide:
  - navigation
  - toc
---

<div class="nd-hero" markdown>

<img src="assets/logo.svg" class="nd-hero__logo" alt="">

# NewDex

<p class="nd-hero__tagline">An in-game explorer for Roblox games you develop. Browse and edit the
client <em>and</em> the server, watch remote traffic, and run code while you play.</p>

[Get started](Setup.md){ .md-button .md-button--primary }
[Portable Dex](Portable.md){ .md-button }
[GitHub](https://github.com/DrewBokman/NewDex){ .md-button }

</div>

![NewDex Explorer and Properties in a running game](assets/screenshots/explorer-properties.png){ .nd-shot }

[More screenshots :octicons-arrow-right-24:](Screenshots.md)

<div class="grid cards nd-cards" markdown>

-   :material-file-tree:{ .lg } **Explorer**

    ---

    A virtualized tree that stays fast on very large games. It has cancellable search,
    drag to reparent, box selection, click to select in the world and your UI, keyboard
    shortcuts, and a + on each row to insert objects.

-   :material-server:{ .lg } **Server view**

    ---

    Switch the explorer to **Server** to browse, search and edit ServerStorage,
    ServerScriptService and anything else that never replicates.

-   :material-tune-variant:{ .lg } **Properties**

    ---

    Edits every property type, with color, BrickColor and sequence editors, attributes and
    CollectionService tags. Edits apply to the whole selection.

-   :material-access-point-network:{ .lg } **Remote Spy**

    ---

    Shows remote calls in both directions, with arguments written as Luau and code that makes
    the same call again. Rate-limited, and it only listens while you watch.

    [:octicons-arrow-right-24: Remote Spy](RemoteSpy.md)

-   :material-code-braces:{ .lg } **Code execution**

    ---

    A command bar and script editor with highlighting, linting, inline suggestions, auto close,
    Beautify and Minify. Code runs on the server or your client, compiled by Lumen, so modern Luau
    works without `LoadStringEnabled`.

    [:octicons-arrow-right-24: Code execution](CodeExecution.md)

-   :material-shield-account:{ .lg } **Ranks**

    ---

    Choose who gets Dex, the Remote Spy and code execution: by user id, group role, game
    ownership, Studio, or your own admin system through the API.

    [:octicons-arrow-right-24: Configuration](Setup.md#ranks)

</div>

## Install in a minute

=== "NewDex"

    1. Download `NewDex.rbxm` from the
       [latest release](https://github.com/DrewBokman/NewDex/releases/latest), or build it with
       `rojo build -o NewDex.rbxm default.project.json`.
    2. Put it in **ServerScriptService**.
    3. Open `NewDex > Config` and choose who may use it. With the default config, the game's
       owner and everyone in Studio play tests can use everything.
    4. Play and type `/dex` in chat.

    ```lua title="NewDex > Config"
    Users = { [123456789] = 3, ["Builderman"] = 2 },
    Groups = { { GroupId = 1234567, MinRank = 250, Rank = 2 } },
    Features = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 },
    ```

=== "Portable"

    1. Download `NewDexPortable.rbxm` from the same release, or build it with
       `rojo build -o NewDexPortable.rbxm portable.project.json`.
    2. Put it in **StarterGui**. There's nothing to configure.
    3. Play. Dex opens for every player, and everything stays on their own client.

    !!! tip
        Set the `OnlyInStudio` attribute on the ScreenGui if it should never run in live servers.

=== "From your admin system"

    ```lua
    local NewDex = require(game:GetService("ServerScriptService").NewDex.Api)

    YourAdmin.RankChanged:Connect(function(player, level)
    	NewDex.SetRank(player, if level >= 300 then 3 elseif level >= 100 then 1 else nil)
    end)

    NewDex.Give(player)
    ```

## NewDex or Portable?

| | NewDex | Portable |
|---|---|---|
| Goes in | ServerScriptService | StarterGui |
| Who gets it | Players with a rank | Every player |
| Edits | On the server, replicated to everyone | On the player's own client |
| Server view and server console | :material-check: | :material-close: |
| Remote Spy | Both directions | Calls to this client |
| Code execution | Server or client | Client |

!!! note "A tool for your own games"
    NewDex is installed by a game's developer, and its permission checks run on the server.
    It is not an exploit, and it can't be injected into games you don't own.

## Credits

NewDex was **remade from the ground up by [DrewBokman](https://github.com/DrewBokman)**: the
interface and themes, the server view, the Remote Spy, the script editor and code execution, the
standalone release and the Adonis plugin.

The original Dex was made by **Moon (LorekeeperZinnia)**. Earlier work on Dex inside
[Adonis](https://github.com/Epix-Incorporated/Adonis) was done by SnowyShiro, karl-police,
EasternBloxxer, xs4u and GuestDaProtogen. Code execution uses
[Lumen](https://github.com/DrewBokman/Lumen), also made by DrewBokman. MIT licensed.
