# Changelog

Each release's files are on [GitHub](https://github.com/DrewBokman/NewDex/releases). NewDex
reports its version as `NewDex.Version`.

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
