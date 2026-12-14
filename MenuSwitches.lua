-- Menu v3's switches (docs/specs/2026-10-18-menu-v3-design.md sections 4b, 4d, 4e; plan 2026-10-19 Task 4): the On / Off
-- of every tab, page, category, guide and section, worked out from the settings themselves (no switch keeps a state of
-- its own); turning one off or on writes only through F.Set and F.Write, as a click on the page rows does; what Off
-- turned off is remembered (menuMemory, a record of the launchers module) so On brings back the player's own values;
-- the counts the side menu and the overview show; the quick picks (Everything / Quality of life only / Off) with a
-- session Undo; the combat refusals. No frames here. Read by UI/Panel.lua, the side menu and the overview.
--
-- Off means nothing on it runs: a tab off writes its source module's switch off, then turns off each of its tiles that
-- still reads on (free ones such as the range readout, and tiles of other modules such as the center dot), keeping
-- their values first. A page, category or section off remembers which of its children were on and turns those off;
-- On brings back exactly those, or, with nothing remembered, turns every child on. A guide works as a tab with no
-- module switch over all of its tiles. A memory entry is used once (On drops it).
local _, ns = ...

-- M, never a local named Menu (Ruling 19): a bare "Menu." reads as Blizzard's menu system (docs/harness/lint.lua).
local M, D, F = ns.Menu, ns.MenuData, ns.Features

local STAGGER = 0.04 -- a quick pick: the items changing group move 40 ms apart (spec section 5, "Quick pick")
local PICKS = { "everything", "qol", "off" }

-- The fight as the options window hears it (Panel's one combat listener, only while the window shows: M.SetFight):
-- PLAYER_REGEN_DISABLED comes before InCombatLockdown() turns true, so the switches die from the event (final review
-- 2026-10-19). With the window hidden the flag is false and the lockdown alone answers.
local fight = false
local function InCombat() return (fight or InCombatLockdown()) and true or false end
function M.SetFight(on) fight = on and true or false end
function M.InCombat() return InCombat() end

-- A tile a switch can turn: it has a switch of its own and is not another class's.
local function Switchable(f) return F.HasSwitch(f) and not F.WrongClass(f) end

local function AnyOn(tiles)
	for _, f in ipairs(tiles) do
		if Switchable(f) and F.IsOn(f) then return true end
	end
	return false
end

local function TabCount(pageKey)
	local tabs = M.Compose(pageKey)
	return tabs and #tabs or 0
end

-- The module whose "enabled" is the tab's title switch, or nil (a switch of its own, or no switch: guides).
local function SwitchModule(pageKey, tab)
	local tabs = M.Compose(pageKey)
	local spec = tabs and tabs[tab]
	return spec and spec.switch and spec.switch.module or nil
end

local function PagesOf(catKey)
	for _, c in ipairs(D.CATEGORIES) do
		if c.key == catKey then return c.pages end
	end
	return {}
end

local function CategoryKeys()
	local out = {}
	for index, c in ipairs(D.CATEGORIES) do out[index] = c.key end
	return out
end

local function IsGuide(key)
	for _, g in ipairs(D.GUIDES) do
		if g == key then return true end
	end
	return false
end

-- "swing.1" or ("swing", 1) -> "swing", 1
local function TabArgs(key, tab)
	if type(tab) ~= "number" and type(key) == "string" then
		local page, index = key:match("^(.+)%.(%d+)$")
		if page then return page, tonumber(index) end
	end
	return key, tab
end

local function Refresh()
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
end

--------------------------------------------------------------------------------
-- The memory: ns.GetDB("launchers").menuMemory = { tab = { ["page.tab"] = { module = wasEnabled, tiles = { [id] =
-- values } } }, page = { [page] = { tab indices on } }, category = { [cat] = { page keys on } }, guide = { [key] =
-- { tiles = { [id] = values } } }, section = { [section] = { category or guide keys on } } }. A tile's values: its
-- keys' values ({ [key] = value }); a boolean left by a custom switch (gone in 0.99.86) is ignored.
-- The memory is stamped with the profile the live settings were then (memory.profile = SpookieUIDB.liveProfile) and
-- read as empty under any other: the launchers table is account-wide and a record, so it stays through every profile
-- Apply - also the one at login (Profiles.Resolve applies the character's profile without OnChange firing). Another
-- profile's values must never come back with an On (review of Task 4, 2026-10-19).
--------------------------------------------------------------------------------

local undo -- the last quick pick's snapshot (session only), stamped with the live profile as the memory is

local function LiveProfile()
	local saved = rawget(_G, "SpookieUIDB")
	return type(saved) == "table" and saved.liveProfile or nil
end

local function LaunchersDB()
	local saved = rawget(_G, "SpookieUIDB")
	if not (type(saved) == "table" and type(saved.modules) == "table") then return nil end
	return ns.GetDB("launchers")
end

local function Memory(create)
	local db = LaunchersDB()
	if not db then return nil end
	local memory, live = db.menuMemory, LiveProfile()
	if type(memory) == "table" and memory.profile ~= live then
		memory = nil -- another profile's: gone
		db.menuMemory = nil
	end
	if type(memory) ~= "table" then
		if not create then return nil end
		memory = { profile = live }
		db.menuMemory = memory
	end
	return memory
end

-- The whole memory replaced (Undo puts back what a pick cleared), stamped with the live profile; nil clears it.
local function SetMemory(memory)
	local db = LaunchersDB()
	if not db then return end
	if type(memory) == "table" then memory.profile = LiveProfile() else memory = nil end
	db.menuMemory = memory
end

local function Recall(scope, key)
	local memory = Memory(false)
	local list = memory and memory[scope]
	return type(list) == "table" and list[key] or nil
end

local function Keep(scope, key, value)
	local memory = Memory(true)
	if not memory then return end
	memory[scope] = memory[scope] or {}
	memory[scope][key] = value
end

local function Drop(scope, key)
	local memory = Memory(false)
	if memory and type(memory[scope]) == "table" then memory[scope][key] = nil end
end

local function ValuesOf(f)
	local db, values = ns.GetDB(f.module), {}
	for _, key in ipairs(f.keys) do values[key] = db and ns.Copy(db[key]) end
	return values
end

-- A tile's values written back (F.Write); a key already at its value is not written again.
local function WriteValues(f, values)
	local db = ns.GetDB(f.module)
	if not (db and type(values) == "table") then return end
	for _, key in ipairs(f.keys) do
		local value = values[key]
		if value ~= nil and not ns.Same(db[key], value) then F.Write(f.module, key, ns.Copy(value)) end
	end
end

-- A module's switch written when it differs.
local function SetEnabled(module, on)
	if F.ModuleOn(module) ~= on then F.Write(module, "enabled", on) end
end

--------------------------------------------------------------------------------
-- What lies under a switch: its tiles (any class) and the modules it may write (tab switches, the tiles' modules and
-- the modules of what they need).
--------------------------------------------------------------------------------

local function AddTile(acc, f, seen)
	seen = seen or {}
	if seen[f] then return end
	seen[f] = true
	if f.module then acc.modules[f.module] = true end
	for _, id in ipairs(f.needs or {}) do
		local need = F.Get(id)
		if need then AddTile(acc, need, seen) end
	end
end

local function CollectTab(acc, pageKey, tab)
	local module = SwitchModule(pageKey, tab)
	if module then acc.modules[module], acc.switch = true, true end
	for _, f in ipairs(M.Tiles(pageKey, tab)) do
		acc.tiles[#acc.tiles + 1] = f
		AddTile(acc, f)
	end
end

local function CollectPage(acc, pageKey)
	for tab = 1, TabCount(pageKey) do CollectTab(acc, pageKey, tab) end
end

local function CollectSection(acc, sectionKey)
	if sectionKey == "interface" then
		for _, c in ipairs(D.CATEGORIES) do
			for _, pageKey in ipairs(c.pages) do CollectPage(acc, pageKey) end
		end
	elseif sectionKey == "guides" then
		for _, key in ipairs(D.GUIDES) do CollectPage(acc, key) end
	end
end

local function Collect(kind, key, tab)
	local acc = { tiles = {}, modules = {}, switch = false }
	if kind == "tab" then
		CollectTab(acc, TabArgs(key, tab))
	elseif kind == "page" or kind == "guide" then
		CollectPage(acc, key)
	elseif kind == "category" then
		for _, pageKey in ipairs(PagesOf(key)) do CollectPage(acc, pageKey) end
	elseif kind == "section" then
		CollectSection(acc, key)
	elseif kind == "pick" then
		CollectSection(acc, "interface")
		CollectSection(acc, "guides")
	end
	return acc
end

-- Why a switch cannot be used now, or nil. kind: "pick" | "section" | "category" | "page" | "tab" | "guide"; a tab is
-- ("page.N") or (page, N).
--   "combat": in combat, a quick pick and a section switch always; anything else when it would write a module that
--             waits for the end of combat (MenuData.AFTER_COMBAT: action buttons, secure frames). Nothing is written.
--   "class":  every tile under it is another class's.
--   "none":   no tile under it has a switch of its own, and no module switch either.
function M.Blocked(kind, key, tab)
	if InCombat() then
		if kind == "pick" or kind == "section" then return "combat" end
		for module in pairs(Collect(kind, key, tab).modules) do
			if D.AFTER_COMBAT[module] then return "combat" end
		end
	end
	if kind == "pick" or kind == "section" then return nil end
	local acc = Collect(kind, key, tab)
	if #acc.tiles > 0 then
		local all = true
		for _, f in ipairs(acc.tiles) do
			if not F.WrongClass(f) then all = false break end
		end
		if all then return "class" end
	end
	if acc.switch then return nil end
	for _, f in ipairs(acc.tiles) do
		if Switchable(f) then return nil end
	end
	return "none"
end

--------------------------------------------------------------------------------
-- States, from the settings.
--------------------------------------------------------------------------------

function M.TabOn(pageKey, tab)
	pageKey, tab = TabArgs(pageKey, tab)
	local module = SwitchModule(pageKey, tab)
	if module and F.ModuleOn(module) then return true end
	return AnyOn(M.Tiles(pageKey, tab))
end

function M.PageOn(pageKey)
	for tab = 1, TabCount(pageKey) do
		if M.TabOn(pageKey, tab) then return true end
	end
	return false
end

function M.CategoryOn(catKey)
	for _, pageKey in ipairs(PagesOf(catKey)) do
		if M.PageOn(pageKey) then return true end
	end
	return false
end

function M.GuideOn(key)
	return AnyOn(M.Tiles(key))
end

function M.SectionOn(sectionKey)
	if sectionKey == "interface" then
		for _, c in ipairs(D.CATEGORIES) do
			if M.CategoryOn(c.key) then return true end
		end
	elseif sectionKey == "guides" then
		for _, key in ipairs(D.GUIDES) do
			if M.GuideOn(key) then return true end
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Off and On, one level at a time. Nothing is written when the item already reads as asked.
--------------------------------------------------------------------------------

-- The tiles of a list that still run, turned off with their values kept: { [id] = values }.
local function TilesOff(tiles)
	local kept, still = {}, {}
	for _, f in ipairs(tiles) do
		if Switchable(f) and F.IsOn(f) then
			kept[f.id] = ValuesOf(f)
			still[#still + 1] = f
		end
	end
	for _, f in ipairs(still) do F.Set(f, false) end
	return kept
end

-- The remembered tiles' values back, in the list's order.
local function TilesBack(tiles, kept)
	for _, f in ipairs(tiles) do
		local values = kept[f.id]
		if values ~= nil and Switchable(f) then WriteValues(f, values) end
	end
end

-- Every switchable tile of a list on (F.Set: what it needs comes on too).
local function TilesOn(tiles)
	for _, f in ipairs(tiles) do
		if Switchable(f) and not F.IsOn(f) then F.Set(f, true) end
	end
end

local function TabOff(pageKey, tab)
	if not M.TabOn(pageKey, tab) then return end
	local entry = {}
	local module = SwitchModule(pageKey, tab)
	if module then
		entry.module = F.ModuleOn(module)
		if entry.module then F.Write(module, "enabled", false) end
	end
	entry.tiles = TilesOff(M.Tiles(pageKey, tab))
	Keep("tab", pageKey .. "." .. tab, entry)
end

local function TabUp(pageKey, tab)
	if M.TabOn(pageKey, tab) then return end
	local key = pageKey .. "." .. tab
	local entry = Recall("tab", key)
	local module = SwitchModule(pageKey, tab)
	local tiles = M.Tiles(pageKey, tab)
	if type(entry) == "table" then
		Drop("tab", key)
		if module and entry.module ~= false then SetEnabled(module, true) end
		TilesBack(tiles, type(entry.tiles) == "table" and entry.tiles or {})
		if M.TabOn(pageKey, tab) then return end -- else what was remembered is gone: as with nothing remembered
	end
	if module then SetEnabled(module, true) end
	TilesOn(tiles)
end

local function GuideOff(key)
	if not M.GuideOn(key) then return end
	Keep("guide", key, { tiles = TilesOff(M.Tiles(key)) })
end

local function GuideUp(key)
	if M.GuideOn(key) then return end
	local entry = Recall("guide", key)
	local tiles = M.Tiles(key)
	if type(entry) == "table" then
		Drop("guide", key)
		TilesBack(tiles, type(entry.tiles) == "table" and entry.tiles or {})
		if M.GuideOn(key) then return end
	end
	TilesOn(tiles)
end

-- One level up (page, category, section): the children that were on are remembered and turned off; On brings back the
-- remembered ones (each with its own memory), or every child when nothing is remembered (or none of it comes back).
local function GroupOff(scope, key, children, isOn, off)
	local on = {}
	for _, child in ipairs(children) do
		if isOn(child) then on[#on + 1] = child end
	end
	if #on == 0 then return end
	for _, child in ipairs(on) do off(child) end
	Keep(scope, key, on)
end

local function GroupUp(scope, key, children, isOn, up)
	for _, child in ipairs(children) do
		if isOn(child) then return end
	end
	local remembered = Recall(scope, key)
	if type(remembered) == "table" then
		Drop(scope, key)
		local valid = {}
		for _, child in ipairs(children) do valid[child] = true end
		for _, child in ipairs(remembered) do
			if valid[child] then up(child) end
		end
		for _, child in ipairs(children) do
			if isOn(child) then return end
		end
	end
	for _, child in ipairs(children) do up(child) end
end

local function TabsOf(pageKey)
	local out = {}
	for tab = 1, TabCount(pageKey) do out[tab] = tab end
	return out
end

local function PageOff(pageKey)
	GroupOff("page", pageKey, TabsOf(pageKey), function(tab) return M.TabOn(pageKey, tab) end, function(tab) TabOff(pageKey, tab) end)
end

local function PageUp(pageKey)
	GroupUp("page", pageKey, TabsOf(pageKey), function(tab) return M.TabOn(pageKey, tab) end, function(tab) TabUp(pageKey, tab) end)
end

local function CategoryOff(catKey) GroupOff("category", catKey, PagesOf(catKey), M.PageOn, PageOff) end
local function CategoryUp(catKey) GroupUp("category", catKey, PagesOf(catKey), M.PageOn, PageUp) end

local function SectionSet(sectionKey, on)
	if sectionKey == "interface" then
		local cats = CategoryKeys()
		if on then GroupUp("section", sectionKey, cats, M.CategoryOn, CategoryUp) else GroupOff("section", sectionKey, cats, M.CategoryOn, CategoryOff) end
	elseif sectionKey == "guides" then
		if on then GroupUp("section", sectionKey, D.GUIDES, M.GuideOn, GuideUp) else GroupOff("section", sectionKey, D.GUIDES, M.GuideOn, GuideOff) end
	end
end

-- Which Interface categories are on: before a switch, so the game settings follow only the ones it changed
-- (Setup.SyncCategoryCVars: a category off puts the game settings Spookie's setup wrote for it back to the player's own).
local function CategoryStates()
	local out = {}
	for _, key in ipairs(CategoryKeys()) do out[key] = M.CategoryOn(key) and true or false end
	return out
end
local function FollowCVars(before)
	if ns.Setup and ns.Setup.SyncCategoryCVars then ns.Setup.SyncCategoryCVars(before, CategoryStates()) end
end

-- A switch used: refused (false, why) when Blocked says so, else done, the window repainted, true.
local function Use(kind, key, tab, fn)
	local why = M.Blocked(kind, key, tab)
	if why then return false, why end
	local before = CategoryStates()
	fn()
	FollowCVars(before)
	Refresh()
	return true
end

function M.SetTab(pageKey, tab, on)
	pageKey, tab = TabArgs(pageKey, tab)
	return Use("tab", pageKey, tab, function() if on then TabUp(pageKey, tab) else TabOff(pageKey, tab) end end)
end

function M.SetPage(pageKey, on)
	return Use("page", pageKey, nil, function() if on then PageUp(pageKey) else PageOff(pageKey) end end)
end

function M.SetCategory(catKey, on)
	return Use("category", catKey, nil, function() if on then CategoryUp(catKey) else CategoryOff(catKey) end end)
end

function M.SetGuide(key, on)
	return Use("guide", key, nil, function() if on then GuideUp(key) else GuideOff(key) end end)
end

function M.SetSection(sectionKey, on)
	return Use("section", sectionKey, nil, function() SectionSet(sectionKey, on) end)
end

--------------------------------------------------------------------------------
-- Memory: asked, forgotten.
--------------------------------------------------------------------------------

-- Whether something is remembered for an item. scope: "tab" ("page.N" or page, N) | "page" | "category" | "guide" |
-- "section".
function M.Remembered(scope, key, tab)
	if scope == "tab" then
		local page, index = TabArgs(key, tab)
		key = page .. "." .. tostring(index)
	end
	return Recall(scope, key) ~= nil
end

-- All of it, and the quick pick's Undo: a profile change, the setup's apply and a quick pick (another profile's or
-- setup's values must never come back with an On).
function M.ForgetMemory()
	undo = nil
	SetMemory(nil)
end

-- What touches one module, after its page's Reset (Core.lua ns.ResetModule): every remembered item whose tiles or tab
-- switches write it, and the Undo.
function M.ForgetModule(id)
	undo = nil
	local memory = Memory(false)
	if not memory then return end
	local function Touches(kind, key, tab) return Collect(kind, key, tab).modules[id] == true end
	for scope, kind in pairs({ tab = "tab", page = "page", category = "category", guide = "guide", section = "section" }) do
		local list = memory[scope]
		if type(list) == "table" then
			for key in pairs(list) do
				if type(key) ~= "string" or Touches(kind, key) then list[key] = nil end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Counts (the side menu's "3/4", the overview's "18 of 19" and "5 of 6 on").
--------------------------------------------------------------------------------

local function TileCount(tiles)
	local on, total = 0, 0
	for _, f in ipairs(tiles) do
		if Switchable(f) then
			total = total + 1
			if F.IsOn(f) then on = on + 1 end
		end
	end
	return on, total
end

-- { tilesOn, tilesTotal, cats = { [cat] = { on, total } } (tiles), pagesOf = { [cat] = { on, total } } (pages),
-- guides = { [key] = { on, total } } (tiles), sections = { interface = { on, total } (categories), guides = { on, total } } }
function M.Counts()
	local out = { cats = {}, pagesOf = {}, guides = {}, sections = {} }
	out.tilesOn, out.tilesTotal = TileCount(F.Tiles())
	local catsOn = 0
	for _, c in ipairs(D.CATEGORIES) do
		local tiles, pagesOn = {}, 0
		for _, pageKey in ipairs(c.pages) do
			for _, f in ipairs(M.Tiles(pageKey)) do tiles[#tiles + 1] = f end
			if M.PageOn(pageKey) then pagesOn = pagesOn + 1 end
		end
		local on, total = TileCount(tiles)
		out.cats[c.key] = { on = on, total = total }
		out.pagesOf[c.key] = { on = pagesOn, total = #c.pages }
		if pagesOn > 0 then catsOn = catsOn + 1 end
	end
	local guidesOn = 0
	for _, key in ipairs(D.GUIDES) do
		local on, total = TileCount(M.Tiles(key))
		out.guides[key] = { on = on, total = total }
		if on > 0 then guidesOn = guidesOn + 1 end
	end
	out.sections.interface = { on = catsOn, total = #D.CATEGORIES }
	out.sections.guides = { on = guidesOn, total = #D.GUIDES }
	return out
end

--------------------------------------------------------------------------------
-- Quick picks: Everything (Spookie's defaults), Quality of life only (that category and every guide, at Spookie's
-- defaults, with what those need; everything else off), Off. A session Undo puts back every tile's values, every module switch and the
-- memory the pick cleared.
--------------------------------------------------------------------------------

-- Whether a pick names the tile itself: Everything, Spookie's default; Quality of life only, that in the qol category and
-- every guide; Off, none.
local function PickNames(name, f)
	if name == "off" then return false end
	if name == "qol" then
		local pageKey = M.TileTab(f)
		if not (pageKey and (M.CategoryOf(pageKey) == "qol" or IsGuide(pageKey))) then return false end
	end
	return F.DefaultOn(f, "spookie") and true or false
end

-- The tiles a pick has on: those it names, and what they need, all the way down (controller Ruling 24: Quality of life
-- only keeps the Arrow that the Recipes window, Waylaid Crates, Next rank alert and the Level-up toast need - a tile
-- the pick turns on never says "Needs Arrow"). { [tile] = true }.
local function PickSet(name)
	local set = {}
	local function Add(f)
		if set[f] or not Switchable(f) then return end
		set[f] = true
		for _, id in ipairs(f.needs or {}) do
			local need = F.Get(id)
			if need then Add(need) end
		end
	end
	for _, f in ipairs(F.Tiles()) do
		if Switchable(f) and PickNames(name, f) then Add(f) end
	end
	return set
end

-- Whether a pick keeps a category on (the guides are on in every pick but Off; they have no module switch).
local function PickKeeps(name, catKey)
	if name == "off" then return false end
	return name == "everything" or catKey == "qol"
end

-- The categories' and guides' On, by key.
local function ItemStates()
	local states = {}
	for _, c in ipairs(D.CATEGORIES) do states[c.key] = M.CategoryOn(c.key) end
	for _, key in ipairs(D.GUIDES) do states[key] = M.GuideOn(key) end
	return states
end

-- { [category or guide key] = seconds }: the items whose group changed (On <-> Off), 40 ms apart in their new order
-- (on ones first, then off ones, in menu order), per section. The side menu and the overview both read it (Ruling 16).
local function Delays(before)
	local after, delays = ItemStates(), {}
	for _, keys in ipairs({ CategoryKeys(), D.GUIDES }) do
		local step = 0
		for _, group in ipairs({ true, false }) do
			for _, key in ipairs(keys) do
				if after[key] == group and before[key] ~= group then
					delays[key] = step * STAGGER
					step = step + 1
				end
			end
		end
	end
	return delays
end

local function TakeUndo()
	local snap = { modules = {}, tiles = {}, memory = ns.Copy(Memory(false)), profile = LiveProfile() }
	for _, id in ipairs(ns.moduleOrder) do
		local def, db = ns.modules[id], ns.GetDB(id)
		if db and def.defaults and def.defaults.enabled ~= nil then snap.modules[id] = db.enabled ~= false end
	end
	for _, f in ipairs(F.Tiles()) do
		if Switchable(f) then snap.tiles[#snap.tiles + 1] = { f = f, values = ValuesOf(f) } end
	end
	return snap
end

-- ok, why, delays. In combat: false, "combat" and nothing written.
function M.Pick(name)
	if name ~= "everything" and name ~= "qol" and name ~= "off" then return false end
	local why = M.Blocked("pick")
	if why then return false, why end
	local before, snap = ItemStates(), TakeUndo()
	local categoriesBefore = CategoryStates()
	M.ForgetMemory()
	-- the module switches first, then the tiles the pick has on (their needs are in the set), then the ones still on
	-- that it has off
	for _, c in ipairs(D.CATEGORIES) do
		for _, pageKey in ipairs(c.pages) do
			for tab = 1, TabCount(pageKey) do
				local module = SwitchModule(pageKey, tab)
				local def = module and ns.modules[module]
				if def and def.defaults then SetEnabled(module, PickKeeps(name, c.key) and def.defaults.enabled ~= false) end
			end
		end
	end
	local tiles, set = F.Tiles(), PickSet(name)
	for _, f in ipairs(tiles) do
		if set[f] and not F.IsOn(f) then F.Set(f, true) end
	end
	for _, f in ipairs(tiles) do
		if Switchable(f) and not set[f] and F.IsOn(f) then F.Set(f, false) end
	end
	undo = snap
	FollowCVars(categoriesBefore)
	Refresh()
	return true, nil, Delays(before)
end

-- The pick the settings match now (every switchable tile reads as that pick sets it), or nil ("Your own mix").
function M.PickMatching()
	local tiles = F.Tiles()
	for _, name in ipairs(PICKS) do
		local match, set = true, PickSet(name)
		for _, f in ipairs(tiles) do
			if Switchable(f) and F.IsOn(f) ~= (set[f] == true) then
				match = false
				break
			end
		end
		if match then return name end
	end
	return nil
end

function M.CanUndo()
	if undo and undo.profile ~= LiveProfile() then undo = nil end -- taken under another profile (see Memory)
	return undo ~= nil
end

-- The last quick pick undone: the module switches, then every tile's values, then the memory it cleared. False with
-- nothing to undo (or a snapshot of another profile's settings), or in combat.
function M.Undo()
	if not M.CanUndo() or M.Blocked("pick") then return false end
	local snap = undo
	undo = nil
	local before = CategoryStates()
	for id, on in pairs(snap.modules) do
		if ns.GetDB(id) then SetEnabled(id, on) end
	end
	for _, entry in ipairs(snap.tiles) do WriteValues(entry.f, entry.values) end
	SetMemory(ns.Copy(snap.memory))
	FollowCVars(before) -- the game settings follow the categories back too (review 0.99.18)
	Refresh()
	return true
end

-- The profiles changed in any way (a switch, Original UI restored into the profile in use under the same name, an
-- import...): what was remembered may not be the live settings' any more. The profile stamp (Memory) covers every
-- Apply, OnChange or not; this stays for the ones that keep the name.
if ns.Profiles and ns.Profiles.OnChange then ns.Profiles.OnChange(function() M.ForgetMemory() end) end
