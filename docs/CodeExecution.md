# Code execution

Players with the `CodeExecution` feature get a command bar at the bottom of the Console and a
**Script Editor** window. The Console's Client/Server switch decides where code runs.

## Where code runs

| | Server | Your client |
|---|---|---|
| Compiled by | Roblox's `loadstring` when `LoadStringEnabled` is on, otherwise [Lumen](https://github.com/DrewBokman/Lumen) | Lumen, on the server |
| Runs on | The server, in a new thread | Your client, in a new thread |
| Syntax | Luau | Luau |
| Extra globals | `owner`, the player who ran it | — |
| Output | Server console | Client console |

Client code is compiled on the server into Lumen bytecode, after the permission check, and your
client runs it. Your client never compiles code, so only players with the feature get anything
they can run.

`CodeExecution.ServerCompiler` can force `"Native"` or `"Bundled"` (Lumen). You don't need to
turn on `LoadStringEnabled`: Lumen understands modern Luau, including compound assignment,
`continue`, if-expressions, string interpolation and type annotations. Its errors name the line,
like `[string "NewDex"]:3: attempt to index nil with 'Parent'`.

Each run gets its own globals: assigning a global doesn't change NewDex or other runs. `script` is
`nil`.

## Safety

- The server checks the `CodeExecution` rank on every run, syntax check and script save.
- Before your first run, Dex asks you to confirm. The prompt shows the code line by line as it
  will run, with invisible and control characters written as escapes, and says how many lines it
  has.
- With `LogToOutput` on, the server prints the player's name, user id, where the code ran and how
  long it is for every run. The code itself is only printed with `LogSource` on: everyone with Dex
  can read the server output, including ranks that can't run code.
- Code is limited to 100,000 characters. Syntax checks are limited to 30,000 characters, once
  every 0.2 seconds per player.

## Editor

- Highlighting, a linter for unknown and deprecated globals, unused locals and unbalanced
  blocks, and autocomplete for globals, instance members and enums.
- Syntax errors from the compiler show as you type.
- Inline suggestions: the selected suggestion shows faded after the caret, and Tab or Enter fills
  it in. Suggestions you pick often come first.
- Auto close: `(`, `[`, `{` and quotes close themselves, and Enter after `then`, `do`,
  `function()` or `repeat` adds the `end` or `until`. Enter in a `for`, `while` or `if` line that's
  missing its `do` or `then` adds it. Picking a function adds its `()`.
- **Beautify** lays code out again, a statement per line with even spacing. **Minify** takes out
  comments and spaces and shortens local names. Both understand Luau's types and if-expressions,
  and Ctrl+Z undoes them.
- Indent guides, and Backspace that erases a whole indent and speeds up when held.
- Code of any length is colored: past 20,000 characters, the lines in view as you scroll.
- Each of these can be turned off in Settings → Script editor.
- The Script Editor has undo and redo (Ctrl+Z, and Ctrl+Y or Ctrl+Shift+Z, or ⌘ on a Mac). Tab and
  Shift+Tab indent and outdent the selected lines.
- The command bar shows whether code runs on the client or the server. Pasting several lines into
  it opens them in the Script Editor.
- The command bar keeps a history of 50 commands, browsed with Up and Down. What you were typing
  is kept while you browse.
- What you run, and why a run failed, are written to the Console log of where the code ran. An
  instance your code prints shows as its path, which selects it in the Explorer when clicked.
- Saved scripts: up to 100 scripts of 100,000 characters each, 1,000,000 characters in all. They
  are kept on the server until you leave and aren't saved between sessions. Unsaved code in the
  Script Editor is carried over when Dex is given again, and **Unload Dex** warns about it. The list
  of saved scripts can be hidden with ‹ and resized from its edge.

## Why Lumen

The Adonis Dex used Yueliang to compile and FiOne to run code. That combination only accepts Lua
5.1 syntax, and FiOne is GPL-3.0 licensed. Lumen is one MIT-licensed module. Its README reports
that it compiles about 3× faster than Yueliang, runs about 4–7× faster than FiOne, and accepts
modern Luau. Its errors and tracebacks look like native Luau's.
