-- Menu v3's tree (docs/specs/2026-10-18-menu-v3-design.md section 2): the pages in menu order, where every tile sits
-- (page and tab), which pages show a module, the sections each tab shows (composed from the modules' own schemas), and
-- old ids (the 49 pages of 0.94.x, the model's older keys, a module's row or section) resolved to the page and tab that
-- hold them now. The data is Data/Menu.lua; no frames here. Read by UI/Panel.lua, the side menu, the overview, the
-- search (indexed by these pages) and What's new (its wheres resolved here).
local _, ns = ...

ns.Menu = ns.Menu or {}
-- M, never a local named Menu: a bare "Menu." reads as Blizzard's menu system, which crashes the client (build
-- 70338), and docs/harness/lint.lua fails every such line.
local M, D = ns.Menu, ns.MenuData

--------------------------------------------------------------------------------
-- The pages: static data, indexed once.
--------------------------------------------------------------------------------

local pageKeys, pageOf, catOf
local composed = {} -- page key -> its composed tabs (M.Compose); dropped by M.Invalidate

local function Build()
	if pageKeys then return end
	pageKeys, pageOf, catOf = {}, {}, {}
	local function Add(key, kind, cat)
		local data = D.PAGES[key]
		pageKeys[#pageKeys + 1] = key
		catOf[key] = cat
		pageOf[key] = { key = key, title = data.title, menu = data.menu or data.title, kind = kind, cat = cat, tabs = data.tabs,
			forceTabs = data.forceTabs, button = data.button, preview = data.preview, test = D.TEST[key] }
	end
	Add("overview", "overview", nil)
	for _, c in ipairs(D.CATEGORIES) do
		for _, key in ipairs(c.pages) do Add(key, "category", c.key) end
	end
	for _, key in ipairs(D.GUIDES) do Add(key, "guide", nil) end
	for _, key in ipairs(D.SPOOKIE.pages) do Add(key, "spookie", D.SPOOKIE.key) end
end

-- Every page key in menu order: the overview, the category pages, the guides, SpookieUI's pages. A shared list: read it.
function M.PageKeys()
	Build()
	return pageKeys
end

-- { key, title, menu, kind = "overview" | "category" | "guide" | "spookie", cat, tabs, forceTabs, button, preview, test },
-- or nil. Shared tables: read them.
function M.Page(key)
	Build()
	return pageOf[key]
end

function M.Categories() return D.CATEGORIES end
function M.Guides() return D.GUIDES end
function M.Spookie() return D.SPOOKIE end

-- The category of a page (SpookieUI's pages answer "spookie"; the overview and the guides nil).
function M.CategoryOf(pageKey)
	Build()
	return catOf[pageKey]
end

local GUIDES_TITLE = "Guides & tools"

-- What a page sits under, as the side menu names it: its category's title ("Nameplates"), "Guides & tools" for a guide,
-- "SpookieUI" for SpookieUI's pages; nil for the overview or no page. The first part of a place (What's new's crumbs)
-- and a search group's prefix.
function M.GroupTitle(pageKey)
	local page = M.Page(pageKey)
	if not page then return nil end
	if page.kind == "guide" then return GUIDES_TITLE end
	if page.kind == "spookie" then return D.SPOOKIE.title end
	for _, c in ipairs(D.CATEGORIES) do
		if c.key == page.cat then return c.title end
	end
	return nil
end

-- Whether a tab names the module as its src (own) or in one of its extras.
local function OwnsSource(tab, module)
	return tab.src == module
end

local function HasExtra(tab, module)
	for _, extra in ipairs(tab.extra or {}) do
		if extra.src == module then return true end
	end
	return false
end

-- A module's home: the first tab, in menu order, whose src it is; else the first tab holding an extra from it.
local function ModuleHome(module)
	Build()
	for _, test in ipairs({ OwnsSource, HasExtra }) do
		for _, key in ipairs(pageKeys) do
			for index, tab in ipairs(pageOf[key].tabs) do
				if test(tab, module) then return key, index end
			end
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Tiles: each on one page and tab. Indexed once from ns.Features.LIST; F.Register / F.Unregister drop the index
-- through ns.Menu.Invalidate.
--------------------------------------------------------------------------------

-- The page and tab of one registry row (a tile or not): its page by id, else by its registry page; its tab by the
-- page's TILE_TAB, else the first tab showing its module, else tab 1.
local function Place(f)
	local key = D.TILE_PAGE_BY_ID[f.id] or D.TILE_PAGE_BY_REGISTRY[f.page or ""]
	local page = key and M.Page(key)
	if not page then return nil end
	local byTitle = D.TILE_TAB[key]
	if byTitle then
		for index, tab in ipairs(page.tabs) do
			for _, id in ipairs(tab.title and byTitle[tab.title] or {}) do
				if id == f.id then return key, index end
			end
		end
	end
	if f.module then
		for index, tab in ipairs(page.tabs) do
			if OwnsSource(tab, f.module) or HasExtra(tab, f.module) then return key, index end
		end
	end
	return key, 1
end

local placeOf, tilesOf -- tile row -> { key, tab }; page key -> tab index -> tiles in registry order

local function IndexTiles()
	if placeOf then return end
	placeOf, tilesOf = {}, {}
	for _, f in ipairs(ns.Features.Tiles()) do
		local key, tab = Place(f)
		if key then
			placeOf[f] = { key, tab }
			tilesOf[key] = tilesOf[key] or {}
			tilesOf[key][tab] = tilesOf[key][tab] or {}
			local list = tilesOf[key][tab]
			list[#list + 1] = f
		end
	end
end

-- The index is stale: a registry row was added or taken away (Features.lua F.Register / F.Unregister call this). The
-- composed pages go with it (built again on the next M.Compose).
function M.Invalidate()
	placeOf, tilesOf = nil, nil
	composed = {}
end

-- pageKey, tabIndex of a registry row, or nil when it has no page.
function M.TileTab(f)
	if not f then return nil end
	IndexTiles()
	local place = placeOf[f]
	if place then return place[1], place[2] end
	return Place(f)
end

-- The tiles (F.LIST rows with tile = true) of a page, of one tab when given, in registry order. A new list.
function M.Tiles(pageKey, tabIndex)
	IndexTiles()
	local out, byTab = {}, tilesOf[pageKey]
	if not byTab then return out end
	if tabIndex then
		for _, f in ipairs(byTab[tabIndex] or {}) do out[#out + 1] = f end
		return out
	end
	for _, f in ipairs(ns.Features.Tiles()) do
		local place = placeOf[f]
		if place and place[1] == pageKey then out[#out + 1] = f end
	end
	return out
end

--------------------------------------------------------------------------------
-- Composed pages: the sections each tab shows, taken from the modules' own schemas (ns.modules[id].page) as the tab
-- spec says (model-build.js "composing"). The schemas stay as they are: a composed section is a new table that reads
-- through to its schema section (setmetatable __index), and its options are the schema's own option tables, so a
-- row's identity (search hits, What's new targets, the locator) holds on every page. Built per page on first use.
--------------------------------------------------------------------------------

-- A module's sections through all of its tabs, in schema order (castTimer's three tabs read as one list):
-- { section, group } each, group = the module tab holding it (nil on a schema without tabs).
local function Flat(module)
	local def = ns.modules[module]
	local spec = def and def.page
	local out = {}
	if not spec then return out end
	if spec.tabs then
		for _, group in ipairs(spec.tabs) do
			for _, section in ipairs(group.sections or {}) do out[#out + 1] = { section = section, group = group } end
		end
	else
		for _, section in ipairs(spec.sections or {}) do out[#out + 1] = { section = section } end
	end
	return out
end

local function FindSection(module, title)
	for _, entry in ipairs(Flat(module)) do
		if entry.section.title == title then return entry end
	end
end

-- An item moved out of its section into one of its own (MOVES, by key or label; only the module's own).
local function IsMoved(module, option)
	for _, move in pairs(D.MOVES) do
		if move.src == module then
			for _, key in ipairs(move.keys or {}) do if option.key == key then return true end end
			for _, label in ipairs(move.labels or {}) do if option.label == label then return true end end
		end
	end
	return false
end

-- The module's option a ref names: by key, else by label (Panel's OptionRef reads a hand row the same way).
local function OptionOf(module, ref)
	local byLabel
	for _, entry in ipairs(Flat(module)) do
		for _, option in ipairs(entry.section.options or {}) do
			if option.key == ref then return option end
			if option.label == ref then byLabel = byLabel or option end
		end
	end
	return byLabel
end

-- Whether a hand row's ref names only removed options: its key's option, else every option with that label.
local function RefGone(options, removed, ref)
	for _, option in ipairs(options) do
		if option.key == ref then return removed[option] == true end
	end
	local any = false
	for _, option in ipairs(options) do
		if option.label == ref then
			if not removed[option] then return false end
			any = true
		end
	end
	return any
end

-- A copy of a ref list (a hand row, or a part of a block) without the refs to removed options; its named fields
-- (label, heading, sub, block) kept.
local function KeepRefs(list, options, removed)
	local out = {}
	for k, v in pairs(list) do
		if type(k) ~= "number" then out[k] = v end
	end
	for _, ref in ipairs(list) do
		if not RefGone(options, removed, ref) then out[#out + 1] = ref end
	end
	return out
end

-- A section's hand rows without the refs to removed options. A row left with no ref goes; a heading-only row stays.
local function FilterRows(rows, options, removed)
	local out = {}
	for _, refs in ipairs(rows) do
		local row = KeepRefs(refs, options, removed)
		local had, has = #refs > 0, #row > 0
		if refs.block then
			local block = {}
			for _, part in ipairs(refs.block) do
				local kept = KeepRefs(part, options, removed)
				if #kept > 0 then block[#block + 1] = kept end
			end
			had = true
			if #block > 0 then has, row.block = true, block else row.block = nil end
		end
		if has or not had or refs.heading then out[#out + 1] = row end
	end
	return out
end

local switchRows = {} -- module id -> its switch row, or false: kept for the session (a located row keeps its identity)

-- A module's On switch as a row of a section (an extra with switchRow: two switches cannot share a title row), or nil
-- when no tab of the tree asks for one. Made once per module: { key = "enabled", label, type = "check", tip }, the label
-- the tree's (extra.label), else the schema's own "enabled" option's, else the module's title.
function M.SwitchRow(id)
	if switchRows[id] ~= nil then return switchRows[id] or nil end
	Build()
	local wanted, label = false, nil
	for _, key in ipairs(pageKeys) do
		for _, tab in ipairs(pageOf[key].tabs) do
			for _, extra in ipairs(tab.extra or {}) do
				if extra.src == id and extra.switchRow then wanted, label = true, label or extra.label end
			end
		end
	end
	local def = ns.modules[id]
	if not (wanted and def) then
		switchRows[id] = false
		return nil
	end
	local own
	for _, entry in ipairs(Flat(id)) do
		for _, option in ipairs(entry.section.options or {}) do
			if option.key == "enabled" then own = own or option end
		end
	end
	local row = { key = "enabled", label = label or (own and own.label) or def.title, type = "check", tip = own and own.tip }
	switchRows[id] = row
	return row
end

-- A composed section of one schema section: its options less those drop() takes (the tab's hand rows follow), first
-- (a switch row) on top, renamed `as`. nil when every option it had went.
local function Take(module, entry, as, drop, first)
	local source = entry.section
	local all = source.options or {}
	local options, removed, any = {}, {}, false
	if first then options[1] = first end
	for _, option in ipairs(all) do
		if drop(option) then
			removed[option], any = true, true
		else
			options[#options + 1] = option
		end
	end
	if #all > 0 and #options == 0 then return nil end
	local rows = source.rows
	if rows and any then rows = FilterRows(rows, all, removed) end
	if rows and first then
		local withSwitch = { { "enabled" } }
		for _, row in ipairs(rows) do withSwitch[#withSwitch + 1] = row end
		rows = withSwitch
	end
	-- classOnly: a module tab's class (qol's Hunter tab holds Growl) goes with its sections when they move.
	return setmetatable({ title = as or source.title, options = options, rows = rows, module = module, source = source,
		classOnly = entry.group and entry.group.classOnly or nil }, { __index = source })
end

-- Sections made of items moved out of their own (MOVES): new tables with no source; the options the schema's own.
local SYNTH = {
	bagBar = function()
		local move, options, row = D.MOVES.bagBar, {}, {}
		for _, key in ipairs(move.keys) do
			local option = OptionOf(move.src, key)
			if option then options[#options + 1], row[#row + 1] = option, key end
		end
		return { title = "Bag bar and micro menu", options = options, rows = { row }, module = move.src }
	end,
	ammo = function()
		local module, options, rows = D.MOVES.ammo.src, {}, {}
		for _, refs in ipairs({ { "ammoTidy" } }) do
			local row = {}
			for _, ref in ipairs(refs) do
				local option = OptionOf(module, ref)
				if option then options[#options + 1], row[#row + 1] = option, ref end
			end
			if #row > 0 then rows[#rows + 1] = row end
		end
		return { title = "Ammo", options = options, rows = rows, module = module }
	end,
}

-- Regroupings of a tab's composed sections (tab.regroup): sections -> new sections, every option of the ones given placed
-- exactly once. A missing, doubled or unplaced option is a Lua error naming it (the harness and the first open of the
-- page say so at once, instead of a row quietly gone). A regrouped section mixes schema sections, so it has no `source`
-- (Locate finds its options, not its old sections), and its hand rows name the option tables themselves (Panel's
-- OptionRef takes a table): the Debuffs and Buffs rows share their labels.
local REGROUP = {}

-- Rows drawn as one pair wherever both halves are in the same source section (the old hand rows' pairs).
local AURA_PAIRS = {
	["X offset"] = "Y offset", ["Gap between icons"] = "Gap between rows", ["Per row"] = "At most",
	["Darkening sweep"] = "Sweep darkness", ["Edge light"] = "Edge style", ["Color"] = "Different color near the end",
	["Below seconds"] = "Color near the end",
}

-- Unit frames > Auras by frame (spec 4c; model-build.js REGROUP.aurasByFrame): Player, Target and focus (one set for
-- both frames), Target of target, Every frame. Each frame's rows in one order: what shows, where and how it grows, its
-- size, its offset, which auras stand out, the timer. Options are picked by (source section title, label).
function REGROUP.aurasByFrame(sections)
	local by, used, module = {}, {}, nil
	for _, section in ipairs(sections) do
		by[section.title] = section
		module = module or section.module
	end
	local function Use(option, title)
		if used[option] then error(("aurasByFrame: '%s' of '%s' placed twice"):format(tostring(option.label), title), 0) end
		used[option] = true
		return option
	end
	local function Find(title, label)
		local section = by[title]
		if not section then error(("aurasByFrame: no section '%s'"):format(title), 0) end
		local again
		for _, option in ipairs(section.options) do
			if option.label == label then
				if not used[option] then return option end
				again = option
			end
		end
		if again then return Use(again, title) end -- raises: every option of that label is placed already
		error(("aurasByFrame: no option '%s' in '%s'"):format(label, title), 0)
	end
	-- A row of one option, or of the option and its pair partner (AURA_PAIRS) from the same source section.
	local function Row(title, option, out)
		local row = { Use(option, title) }
		out.options[#out.options + 1] = option
		local partner = AURA_PAIRS[option.label]
		if partner then
			local other = Find(title, partner)
			row[2] = Use(other, title)
			out.options[#out.options + 1] = other
		end
		out.rows[#out.rows + 1] = row
	end
	-- A heading, then the rows of these labels of a source section (a pair's first label brings its partner), or of all
	-- of its options in schema order (labels nil).
	local function Group(out, heading, title, labels)
		out.rows[#out.rows + 1] = { heading = heading }
		if labels then
			for _, label in ipairs(labels) do Row(title, Find(title, label), out) end
			return
		end
		local section = by[title]
		if not section then error(("aurasByFrame: no section '%s'"):format(title), 0) end
		for _, option in ipairs(section.options) do
			if not used[option] then Row(title, option, out) end
		end
	end
	local function New(title, meta, metaColor)
		return { title = title, meta = meta, metaColor = metaColor, options = {}, rows = {}, module = module }
	end
	local D, B, T = "Debuffs on target and focus", "Buffs on target and focus", "Debuffs on Target of Target"
	local player = New("Player")
	Group(player, "Your own buffs", "Your own buffs")
	local targetFocus = New("Target and focus", "one set for both frames")
	Group(targetFocus, "Debuffs", D, { "Show", "Where", "Grow", "Icon size", "Your own size", "Smaller icons sit", "X offset",
		"Your own border", "Debuff type border", "Others grayed out", "Time left position" })
	Group(targetFocus, "Buffs", B, { "Show", "Where", "Grow", "Icon size", "Your own size", "Smaller icons sit", "X offset",
		"Your own border", "Others' border", "Others grayed out", "Time left position" })
	local tot = New("Target of target")
	Group(tot, "Debuffs", T, { "Show", "Where", "Grow", "Icon size", "X offset", "Time left position" })
	local every = New("Every frame", "icons, sweep and timers of all the rows above", "muted")
	Group(every, "Icons", "Icons")
	Group(every, "Clock sweep", "Clock sweep")
	Group(every, "Time left", "Time left")
	local left = {}
	for _, section in ipairs(sections) do
		for _, option in ipairs(section.options) do
			if not used[option] then left[#left + 1] = tostring(section.title) .. " > " .. tostring(option.label) end
		end
	end
	if #left > 0 then error("aurasByFrame: not placed: " .. table.concat(left, ", "), 0) end
	return { player, targetFocus, tot, every }
end

local function ComposeTab(page, spec)
	local src, def = spec.src, ns.modules[spec.src]
	-- Guides, SpookieUI's pages and the overview have no tab switch (a guide has its page's); a category tab takes its
	-- source module's switch where it has one, else a switch of its own.
	local switch
	if page.kind == "category" then
		if not spec.noSwitch and def and def.defaults and def.defaults.enabled ~= nil then switch = { module = src } else switch = { own = true } end
	end
	local switchModule = switch and switch.module
	-- Moved items go; a module's "enabled" goes where the tab's switch (or a switch row) is that module's.
	local function Drop(module, switchRow)
		return function(option)
			if IsMoved(module, option) then return true end
			return option.key == "enabled" and (module == switchModule or switchRow == true)
		end
	end
	local sections = {}
	local function Add(section) if section then sections[#sections + 1] = section end end
	-- 1. src's sections: every one ("*"), or the ones named, by title through all of its module tabs
	if spec.secs == "*" then
		for _, entry in ipairs(Flat(src)) do Add(Take(src, entry, nil, Drop(src))) end
	else
		for _, title in ipairs(spec.secs or {}) do
			local entry = FindSection(src, title)
			if entry then Add(Take(src, entry, nil, Drop(src))) end
		end
	end
	-- 2. the extras: a section of another module, a switch alone, or a section of moved items
	for _, extra in ipairs(spec.extra or {}) do
		if extra.synth then
			if SYNTH[extra.synth] then Add(SYNTH[extra.synth]()) end
		elseif not extra.sec then
			local row = M.SwitchRow(extra.src)
			if row then Add({ title = extra.as or (ns.modules[extra.src] and ns.modules[extra.src].title), options = { row }, module = extra.src }) end
		else
			local entry = FindSection(extra.src, extra.sec)
			if entry then
				Add(Take(extra.src, entry, extra.as, Drop(extra.src, extra.switchRow), extra.switchRow and M.SwitchRow(extra.src) or nil))
			end
		end
	end
	-- 3. renames by the section's title, then a regrouping
	for _, section in ipairs(sections) do
		local new = spec.rename and spec.rename[section.title]
		if new then section.title = new end
	end
	if spec.regroup and REGROUP[spec.regroup] then sections = REGROUP[spec.regroup](sections, spec) end
	local modules, seen = { src }, { [src] = true }
	for _, section in ipairs(sections) do
		if not seen[section.module] then
			seen[section.module] = true
			modules[#modules + 1] = section.module
		end
	end
	return { title = spec.title, src = src, sections = sections, modules = modules, switch = switch, custom = spec.custom,
		customHeight = spec.customHeight, scene = spec.scene, footer = spec.footer }
end

-- The tabs of a page as drawn: { title, src, sections, modules, switch = { module = id } | { own = true } | nil, custom,
-- customHeight, scene, footer } each; a section { title, options, rows, module, source, classOnly } reading through to
-- its schema section (source; nil for a made one). nil for no page. Cached until M.Invalidate: read it, never change it.
function M.Compose(pageKey)
	Build()
	local page = pageOf[pageKey]
	if not page then return nil end
	local tabs = composed[pageKey]
	if not tabs then
		tabs = {}
		for index, spec in ipairs(page.tabs) do tabs[index] = ComposeTab(page, spec) end
		composed[pageKey] = tabs
	end
	return tabs
end

-- The class a whole page is for when none of it is this character's ("HUNTER": Hunter pets for a mage), else nil. A
-- module of a tab counts as that class's when the module is (ns.WrongClass), or when every section it brings to the tab
-- is (qol's Growl, from qol's Hunter tab: section.classOnly). The one rule of the page's "For hunters only" (Panel's
-- static page, the side menu's row) and of its Test mode (M.TestOf). Final review 2026-10-19: the modules alone left
-- Hunter pets open to a mage through qol.
function M.WrongClassOf(pageKey)
	local tabs = M.Compose(pageKey)
	if not tabs or #tabs == 0 then return nil end
	local _, player = UnitClass("player")
	local classOnly
	for _, tab in ipairs(tabs) do
		for _, id in ipairs(tab.modules or {}) do
			local def = ns.modules[id]
			if not def then return nil end
			local class = def.classOnly
			if not class then
				for _, section in ipairs(tab.sections) do
					if section.module == id then
						if not section.classOnly or section.classOnly == player then return nil end
						class = class or section.classOnly
					end
				end
			end
			if not class or class == player then return nil end
			classOnly = classOnly or class
		end
	end
	return classOnly
end

--------------------------------------------------------------------------------
-- Old ids and module ids -> the page and tab that hold them.
--------------------------------------------------------------------------------

-- Whether a composed section shows a target: { section = schema section } by its source, { option = schema option } by
-- its options (and their `with` parts).
local function Holds(section, target)
	if target.section then return section.source == target.section end
	if not target.option then return false end
	for _, option in ipairs(section.options) do
		if option == target.option then return true end
		for _, part in ipairs(option.with or {}) do
			if part == target.option then return true end
		end
	end
	return false
end

-- pageKey, tabIndex of the first composed tab of these pages that holds a section test() accepts.
local function FindIn(keys, test)
	for _, key in ipairs(keys) do
		for index, tab in ipairs(M.Compose(key) or {}) do
			for _, section in ipairs(tab.sections) do
				if test(section) then return key, index end
			end
		end
	end
end

-- pageKey, tabIndex, target - or nil: where a module's row, section, module tab or switch is now.
--   target { option = o } / { section = s } (the schema's own tables): the tab, among the module's hosts (HostsOf),
--     whose composed sections hold it; the module's own "enabled" option, which no section shows, reads as "switch";
--   target "switch": the tab holding the module's switch row ({ option = row } is returned), else its home ("switch");
--   moduleTab (the module's own tab, 1-based) with no target found: the tab holding that module tab's first section;
--   else the module's home (the first tab whose src it is, else the first holding an extra from it).
function M.Locate(moduleId, moduleTab, target)
	if type(moduleId) ~= "string" then return nil end
	Build()
	if target == "switch" then
		local row = M.SwitchRow(moduleId)
		if row then
			local key, index = FindIn(M.HostsOf(moduleId), function(section)
				for _, option in ipairs(section.options) do if option == row then return true end end
				return false
			end)
			if key then return key, index, { option = row } end
		end
		local key, index = ModuleHome(moduleId)
		if key then return key, index, "switch" end
		return nil
	end
	if type(target) == "table" and (target.section or target.option) then
		local key, index = FindIn(M.HostsOf(moduleId), function(section) return Holds(section, target) end)
		if key then return key, index, target end
		-- The module's own "enabled" row is on no page (its tab's switch or a switch row stands for it): its switch.
		if target.option and target.option.key == "enabled" and OptionOf(moduleId, "enabled") == target.option then
			return M.Locate(moduleId, moduleTab, "switch")
		end
	end
	if type(moduleTab) == "number" then
		local def = ns.modules[moduleId]
		local spec = def and def.page
		local group = spec and (spec.tabs and spec.tabs[moduleTab] or (not spec.tabs and moduleTab == 1 and spec)) or nil
		for _, first in ipairs(group and group.sections or {}) do
			local key, index = FindIn(M.HostsOf(moduleId), function(section) return section.source == first end)
			if key then return key, index, target end
		end
	end
	local key, index = ModuleHome(moduleId)
	if key then return key, index, target end
	return nil
end

-- The target an id's suffix names in its module's schema: a section by title, else an option by key, else by label.
local function SchemaTarget(module, suffix)
	local flat = Flat(module)
	for _, entry in ipairs(flat) do
		if entry.section.title == suffix then return { section = entry.section } end
	end
	local option = OptionOf(module, suffix)
	if option then return { option = option } end
	for _, entry in ipairs(flat) do
		for _, parent in ipairs(entry.section.options or {}) do
			for _, part in ipairs(parent.with or {}) do
				if part.key == suffix then return { option = part } end
			end
		end
	end
end

-- pageKey, tabIndex, target - or nil. The first rule that matches (rulings of 2026-10-19, Ruling 3):
--   0. an id with a suffix ("navigation.Rare mobs", "qol.cameraZoom"): its module first, located (M.Locate) by the
--      section or option the suffix names in its schema (or the target given), also when the base is a page key too
--      ("characterPanel.Bags" opens Bags and tooltips); else the rules below for the bare id;
--   1. an alias (ALIASES) when the id is no page, or its tab is past the page's tabs: (alias[tab] or alias[1] or id), 1;
--   2. a page key: the page, the tab clamped to its tabs (nil stays nil) - but a target (a schema option or section)
--      opens the tab holding it: on this page, or, when the page key is a module id too, on that module's hosts;
--   3. a module id: located (M.Locate; tab is then the module's own tab, as old callers pass it), else its home;
--   4. nil.
-- The tab returned is always the host page's tab. A tab that is no number reads as 1.
function M.Resolve(id, tab, target)
	if type(id) ~= "string" then return nil end
	if tab ~= nil and type(tab) ~= "number" then tab = 1 end
	Build()
	local base, suffix = id:match("^([^%.]+)%.(.+)$")
	if base then
		local key, index, found = M.Locate(base, tab, target or SchemaTarget(base, suffix))
		if key then return key, index, found end
		id = base
	end
	local page, alias = pageOf[id], D.ALIASES[id]
	if alias and (not page or (tab and tab > #page.tabs)) then
		return (tab and alias[tab]) or alias[1] or id, 1, target
	end
	if page then
		if type(target) == "table" and (target.section or target.option) then
			local function Test(section) return Holds(section, target) end
			local key, index = FindIn({ id }, Test)
			if not key and ns.modules[id] then key, index = FindIn(M.HostsOf(id), Test) end
			if key then return key, index, target end
		end
		if tab then tab = math.max(1, math.min(tab, #page.tabs)) end
		return id, tab, target
	end
	return M.Locate(id, tab, target)
end

-- The pages, in menu order, whose tabs name the module as src or in an extra, or that show items moved out of it
-- (MOVES: the bag bar on Action bars, the ammo rows on Vendors and mail). A new list.
function M.HostsOf(module)
	Build()
	local synth = {}
	for name, move in pairs(D.MOVES) do
		if move.src == module then synth[name] = true end
	end
	local out = {}
	for _, key in ipairs(pageKeys) do
		local hosts = false
		for _, tab in ipairs(pageOf[key].tabs) do
			if OwnsSource(tab, module) or HasExtra(tab, module) then hosts = true end
			for _, extra in ipairs(tab.extra or {}) do
				if extra.synth and synth[extra.synth] then hosts = true end
			end
		end
		if hosts then out[#out + 1] = key end
	end
	return out
end

--------------------------------------------------------------------------------
-- Test mode (spec 4c; plan 2026-10-19 Task 7): which stand-ins a page's tab shows.
--------------------------------------------------------------------------------

-- The test contract: test = { Start = function() end, Stop = function(stillWanted) end, Shown = function() return
-- boolean end }; a module with several stand-ins keeps them as tests = { [name] = test }. A test whose file this plan
-- does not touch gets its Shown from outside: the swing timer's (SwingTimer.lua is off-limits, Ruling 7) is its own
-- Start / Stop seen through a flag, and its bars' container (the one move mode's frame, read only) shown.
local OUTSIDE = {
	swingTimer = function(test)
		local start, stop, on = test.Start, test.Stop, false
		test.Start = function(...)
			on = true
			return start(...)
		end
		test.Stop = function(...)
			on = false
			return stop(...)
		end
		test.Shown = function()
			local frame = on and ns.MoveMode and ns.MoveMode.Frame("swingTimer")
			return (frame and frame:IsShown()) and true or false
		end
	end,
}

-- A ref ("moduleId" or "moduleId:name") -> its test table, or nil.
local function TestRef(ref)
	local id, name = ref:match("^([^:]+):(.+)$")
	local def = ns.modules[id or ref]
	if not def then return nil end
	local test
	if name then test = def.tests and def.tests[name] else test = def.test end
	if test and not test.Shown and OUTSIDE[ref] then OUTSIDE[ref](test) end
	return test
end
M.TestRef = TestRef -- Panel's testOnly = "moduleId:name" strips (plan 2026-10-19 Task 12)

-- { tests = test[], text } of a page's tab (TEST: the whole page's entry, or the tab's by its title), or nil: no entry,
-- or none of its tests is there. A table shared by several refs (TestMode.lua's T.test) comes once. A new table.
-- Another class's stand-ins are left out (final review 2026-10-19): none on a page wholly another class's
-- (M.WrongClassOf), and no test of another class's module or with another class's own classOnly (qol's growl).
function M.TestOf(pageKey, tabIndex)
	Build()
	local entry, page = D.TEST[pageKey], pageOf[pageKey]
	if not (entry and page) then return nil end
	if M.WrongClassOf(pageKey) then return nil end
	local _, player = UnitClass("player")
	if entry.tabs then
		local tab = page.tabs[tonumber(tabIndex) or 1]
		entry = tab and entry.tabs[tab.title or page.title]
		if not entry then return nil end
	end
	local tests, seen = {}, {}
	for _, ref in ipairs(entry.tests or {}) do
		local test = TestRef(ref)
		local def = ns.modules[ref:match("^([^:]+)") or ref]
		if test and ((def and ns.WrongClass(def)) or (test.classOnly and test.classOnly ~= player)) then test = nil end
		if test and not seen[test] then
			seen[test] = true
			tests[#tests + 1] = test
		end
	end
	if #tests == 0 then return nil end
	return { tests = tests, text = entry.text }
end
