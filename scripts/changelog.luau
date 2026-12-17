-- Writes Dex's What's New data from docs/Changelog.md. Run from the repository: lune run scripts/changelog

local fs = require("@lune/fs")
local Changelog = require("./ChangelogData")

fs.writeFile(Changelog.OUTPUT, Changelog.render(fs.readFile(Changelog.SOURCE)))
print(`Wrote {Changelog.OUTPUT}`)
