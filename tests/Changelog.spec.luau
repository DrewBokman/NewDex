-- What's New reads the changelog right. CI keeps Data/Changelog.lua up to date with docs/Changelog.md.

local fs = require("@lune/fs")
local Changelog = require("../scripts/ChangelogData")

-- The real changelog turns into a module that loads, with the newest release first
local rendered = Changelog.render(fs.readFile(Changelog.SOURCE))
local loaded = assert((loadstring or load)(rendered), "the module compiles")()
assert(#loaded > 0 and loaded[1].Version ~= nil, "it has releases")

local releases = Changelog.parse([[
# Changelog

Intro that isn't shown.

## 1.2.0

*May 1, 2026* · [Release](https://example.com)

A **short** summary
on two lines.

### Added

- **Thing.** It does `stuff`, see [docs](Docs.md).
- No title
  wrapped.
- **Bold words** start a sentence.

## 1.0.0

- First.
]])
assert(#releases == 2, "two releases")
local first = releases[1]
assert(first.Version == "1.2.0" and first.Date == "May 1, 2026", "version and date")
assert(first.Sections[1].Title == nil, "the summary has no heading")
assert(first.Sections[1].Blocks[1].Text == "A short summary on two lines.", first.Sections[1].Blocks[1].Text)
assert(first.Sections[1].Blocks[1].Bullet == false, "the summary isn't a bullet")
local added = first.Sections[2]
assert(added.Title == "Added", "the heading")
assert(added.Blocks[1].Title == "Thing", "a bold start is the title, without its full stop")
assert(added.Blocks[1].Text == "It does stuff, see docs.", added.Blocks[1].Text)
assert(added.Blocks[2].Title == nil and added.Blocks[2].Text == "No title wrapped.", "a wrapped bullet")
assert(added.Blocks[3].Title == nil and added.Blocks[3].Text == "Bold words start a sentence.", "bold without a full stop is no title")
assert(releases[2].Date == nil and releases[2].Sections[1].Blocks[1].Text == "First.", "a release with no date")
