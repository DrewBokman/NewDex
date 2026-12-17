--[[
	Turns docs/Changelog.md into the data Dex's What's New window shows, src/.../Data/Changelog.lua.

	  lune run scripts/changelog       writes it, to see a change in Studio before pushing
	  CI                               writes and commits it on main when the changelog changed

	Each release is { Version, Date, Sections = { { Title?, Blocks = { { Title?, Text, Bullet } } } } }.
	A bullet's "**Title.**" becomes its Title. Text before the first ### heading goes in a section with no
	Title. Markdown marks are taken out, as Dex shows plain text.
]]

local Changelog = {}

Changelog.SOURCE = "docs/Changelog.md"
Changelog.OUTPUT = "src/Dex_Client/main_NewDex/Data/Changelog.lua"

local function plain(text: string): string
	text = string.gsub(text, "%[([^%]]+)%]%([^%)]+%)", "%1") -- [text](link)
	text = string.gsub(text, "%*%*", "")
	text = string.gsub(text, "`", "")
	text = string.gsub(text, "^%*(.-)%*$", "%1")
	text = string.gsub(text, "%s+", " ")
	return (string.match(text, "^%s*(.-)%s*$"))
end

function Changelog.parse(markdown: string)
	local releases = {}
	local release, section, block = nil, nil, nil
	local function newSection(title: string?)
		section = { Title = title, Blocks = {} }
		table.insert(release.Sections, section)
	end
	for line in string.gmatch(markdown .. "\n", "([^\n]*)\n") do
		local version = string.match(line, "^## (.+)$")
		local heading = string.match(line, "^### (.+)$")
		if version then
			block = nil
			release = { Version = plain(version), Sections = {} }
			section = nil
			table.insert(releases, release)
		elseif not release then
			continue -- The page's own introduction
		elseif heading then
			block = nil
			newSection(plain(heading))
		elseif string.match(line, "^%s*$") then
			block = nil
		elseif not release.Date and string.match(line, "^%*[^%*]") then
			release.Date = plain(string.match(line, "^%*([^%*]+)%*") or "")
		elseif string.match(line, "^%- ") then
			if not section then
				newSection(nil)
			end
			block = { Text = string.sub(line, 3), Bullet = true }
			table.insert(section.Blocks, block)
		elseif block then
			block.Text ..= " " .. line
		else
			if not section then
				newSection(nil)
			end
			block = { Text = line, Bullet = false }
			table.insert(section.Blocks, block)
		end
	end
	for _, each in releases do
		for _, eachSection in each.Sections do
			for _, eachBlock in eachSection.Blocks do
				local title, rest = string.match(eachBlock.Text, "^%*%*(.-)%*%*%s*(.*)$")
				-- "**Title.** Text" has a title. "**Words** more words" is a sentence that starts in bold.
				if title and string.match(title, "%.$") then
					eachBlock.Title = plain((string.gsub(title, "%.$", "")))
					eachBlock.Text = plain(rest)
				else
					eachBlock.Text = plain(eachBlock.Text)
				end
			end
		end
	end
	return releases
end

local function quote(text: string): string
	return string.format("%q", text)
end

--- The Lua module for the releases in markdown
function Changelog.render(markdown: string): string
	local out = {
		"-- Made from docs/Changelog.md by scripts/ChangelogData.luau: edit the changelog, not this. CI updates it",
		"-- on main, or run `lune run scripts/changelog`. What's New shows it, newest release first.",
		"",
		"return {",
	}
	local function add(depth: number, text: string)
		table.insert(out, string.rep("\t", depth) .. text)
	end
	for _, release in Changelog.parse(markdown) do
		add(1, "{")
		add(2, `Version = {quote(release.Version)},`)
		if release.Date then
			add(2, `Date = {quote(release.Date)},`)
		end
		add(2, "Sections = {")
		for _, section in release.Sections do
			add(3, "{")
			if section.Title then
				add(4, `Title = {quote(section.Title)},`)
			end
			add(4, "Blocks = {")
			for _, block in section.Blocks do
				local parts = {}
				if block.Title then
					table.insert(parts, `Title = {quote(block.Title)}`)
				end
				table.insert(parts, `Text = {quote(block.Text)}`)
				table.insert(parts, `Bullet = {block.Bullet}`)
				add(5, `\{ {table.concat(parts, ", ")} },`)
			end
			add(4, "},")
			add(3, "},")
		end
		add(2, "},")
		add(1, "},")
	end
	add(0, "}")
	return table.concat(out, "\n") .. "\n"
end

return Changelog
