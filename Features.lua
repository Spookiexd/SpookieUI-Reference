-- The feature registry's logic (docs/specs/2026-10-11-modules-and-menus-design.md sections 2-4, phase 1). The rows
-- are Data/Features.lua. Phase 1 changes no feature: a tile switches today's settings as their page rows do (ns.SetOption,
-- or the row's own setter) - a module's On switch ("enabled") or rows of it - so profiles, the setup, export and the
-- preset keep working untouched. Two tiles with the same module and keys share one switch; a tile says so
-- (F.SharedWith, F.Note), though no rows do that today (2026-10-18: Scrap marks and Sell scrap became one tile). Read by
-- UI/Overview.lua, UI/Panel.lua (menu, reload bar), UI/Search.lua and UI/WhatsNew.lua.
local _, ns = ...

ns.Features = ns.Features or {}
local F = ns.Features

local byId
local function Index()
	if byId then return end
	byId = {}
	for _, f in ipairs(F.LIST) do byId[f.id] = f end
end

function F.Get(id)
	Index()
	return byId[id]
end

-- The tiles in registry order, of one group when given.
function F.Tiles(group)
	local out = {}
	for _, f in ipairs(F.LIST) do
		if f.tile and (not group or f.group == group) then out[#out + 1] = f end
	end
	return out
end

-- Tiles whose rows go off together through one call of their module's own instead of row by row (a row's setter may
-- ask something once per row). Smart macros: one popup offers to delete all of the tile's macros and reloads once;
-- one popup per row reused Blizzard's one dialog, so only the last macro was offered. Returns true when it wrote them.
F.OFF_ROWS = {
	smartMacros = function(keys)
		if not (ns.SmartMacros and ns.SmartMacros.SetRows) then return false end
		ns.SmartMacros.SetRows(keys, false)
		return true
	end,
}

-- A tile with a switch of its own (a key); the cast bar look has none yet (class quests got one in 0.95.0).
function F.HasSwitch(f)
	return f.keys ~= nil
end

-- Another class's feature: its module is one class's, or the row itself is (classOnly: a hunter's row in a module every
-- class has).
function F.WrongClass(f)
	if f.classOnly and ns.WrongClass(f) then return true end
	local def = ns.modules[f.module]
	return def ~= nil and ns.WrongClass(def)
end

-- The class a wrong-class feature belongs to (the row's own, else its module's).
local function ClassOf(f)
	local def = ns.modules[f.module]
	return f.classOnly or (def and def.classOnly) or "?"
end

-- The value that means off for one key: a table `off` names it per key (a key it does not name is off at false), any other
-- `off` is the value for every key, and no `off` means false.
local function OffOf(f, key)
	if type(f.off) == "table" then
		local value = f.off[key]
		if value == nil then return false end
		return value
	end
	if f.off ~= nil then return f.off end
	return false
end

local function KeyOn(f, db, key)
	local value = db[key]
	if value == nil then return false end
	return value ~= OffOf(f, key)
end

-- The module's own On switch is on (a module without one counts as on).
function F.ModuleOn(id)
	local def, db = ns.modules[id], ns.GetDB(id)
	if not (def and db) then return false end
	if not (def.defaults and def.defaults.enabled ~= nil) then return true end
	return db.enabled ~= false
end

-- Whether the feature runs by today's settings: one of its keys on, and its module's switch on unless the feature's key
-- is that switch or it works without it (free). A tile with no switch of its own counts as on (it is set on its page).
function F.IsOn(f)
	if F.WrongClass(f) then return false end
	if not f.keys then return true end
	local db = ns.GetDB(f.module)
	if not db then return false end
	local any = false
	for _, key in ipairs(f.keys) do
		if KeyOn(f, db, key) then any = true break end
	end
	if not any then return false end
	if f.keys[1] == "enabled" or f.free then return true end
	return F.ModuleOn(f.module)
end

-- Whether any feature of a module is on (Core.lua ns.ModuleActive's rule for a lazily started module without Active):
-- one of its registry rows with a switch is on, or it has a row with no switch of its own (set on its page, so always
-- counted on). Another class's rows count for nothing. A module without registry rows: its On switch.
function F.ModuleAnyOn(id)
	local hasRows = false
	for _, f in ipairs(F.LIST) do
		if f.module == id then
			hasRows = true
			if not F.WrongClass(f) and (not F.HasSwitch(f) or F.IsOn(f)) then return true end
		end
	end
	if hasRows then return false end
	local db = ns.GetDB(id)
	return db ~= nil and db.enabled ~= false
end

-- Hooks a module installs the first time a feature needs them, outside a lazy Start (plan Task 25): feature id -> the
-- tests that say whether the settings now would install them again after a /reload. A hook stays until /reload, so
-- its body checks its feature's own key; F.Hooked runs once, where the hook goes in.
local hookedBy = {}
function F.Hooked(ids, needed)
	for _, id in ipairs(ids) do
		local list = hookedBy[id] or {}
		hookedBy[id] = list
		list[#list + 1] = needed
	end
end

-- For the harness (featureapi, reloadbar, lazystart): the records set aside and given back after, so a check that
-- counts reload changes starts from none whatever earlier checks switched. Returns the records it replaced.
function F.SwapHooked(records)
	local kept = hookedBy
	hookedBy = records or {}
	return kept
end

-- A feature whose hooks stay until /reload (the row says it installs hooks: hook = true), turned off, when either
-- - hooks of its, installed by its module's code (F.Hooked), would not go in again after a /reload; or
-- - its module started in this session (D4) and nothing of the module is active any more, so the next /reload
--   leaves it unstarted.
function F.HookStays(f)
	if not f.hook or F.IsOn(f) then return false end
	for _, needed in ipairs(hookedBy[f.id] or {}) do
		local ok, yes = pcall(needed)
		if ok and not yes then return true end
	end
	if not (ns.Started and ns.Started(f.module)) then return false end
	return not (ns.ModuleActive and ns.ModuleActive(f.module))
end

-- The value that turns a key on: the row's own `on`, else the chosen setup's default, else Spookie's, else true.
local function OnValue(f, key)
	if f.on and f.on[key] ~= nil then return f.on[key] end
	local off = OffOf(f, key)
	local def = ns.modules[f.module]
	local chosen = ns.ChosenDefaults(def)[key]
	if chosen ~= nil and chosen ~= off then return ns.Copy(chosen) end
	local own = def.defaults and def.defaults[key]
	if own ~= nil and own ~= off then return ns.Copy(own) end
	if type(off) == "boolean" then return true end
	return nil
end

-- The page row that writes one key of a module: on the module's own page, else on another page that shows it
-- (option.module, as Reminders shows Quality of life's low ammo switch), or a row's `with` part. Indexed once, the rows
-- are static; the row (not its setter) is kept, so a setter swapped later is the one called.
local rowOf
local function IndexRows()
	rowOf = {}
	local function Add(option, pageId)
		if not option.key then return end
		local id = (option.module or pageId) .. "|" .. option.key
		if option.module == nil or rowOf[id] == nil then rowOf[id] = option end -- the module's own page wins
	end
	for _, pageId in ipairs(ns.moduleOrder) do
		local spec = ns.modules[pageId].page
		for _, tab in ipairs(spec and (spec.tabs or { { sections = spec.sections or {} } }) or {}) do
			for _, section in ipairs(tab.sections or {}) do
				for _, option in ipairs(section.options or {}) do
					Add(option, pageId)
					for _, extra in ipairs(option.with or {}) do Add(extra, pageId) end
				end
			end
		end
	end
end

function F.PageRow(module, key)
	if not rowOf then IndexRows() end
	return rowOf[module .. "|" .. key]
end

-- One key written the way its page row writes it (plan rule: a tile works exactly as a click on its page): through
-- the row's own setter when it has one (Smart macros' SM.SetRow offers to delete the macro and tells Macro check; the
-- low ammo row refreshes Reminders too), else ns.SetOption as the page does.
local function Write(module, key, value)
	local row = F.PageRow(module, key)
	if row and row.set then row.set(value) else ns.SetOption(module, key, value) end
end
-- Public for menu v3's switches (MenuSwitches.lua): a module's switch and a tile's remembered values go back the way
-- their page rows write them.
F.Write = Write

-- `chain` collects the features switched on because something needs them (nested needs included, in order).
local function Apply(f, on, seen, chain)
	if seen[f.id] then return end
	seen[f.id] = true
	if on then
		for _, need in ipairs(f.needs or {}) do
			local other = F.Get(need)
			if other and not F.IsOn(other) and not F.WrongClass(other) then
				chain[#chain + 1] = other
				Apply(other, true, seen, chain)
			end
		end
	end
	local db = f.keys and ns.GetDB(f.module)
	if not db then return end
	if on then
		if f.keys[1] ~= "enabled" and not f.free and not F.ModuleOn(f.module) then Write(f.module, "enabled", true) end
		for _, key in ipairs(f.keys) do
			if not KeyOn(f, db, key) then
				local value = OnValue(f, key)
				if value ~= nil then Write(f.module, key, value) end
			end
		end
	else
		-- a key already at its off value is not written again (a row's setter may ask something, as SM.SetRow does)
		local keys = {}
		for _, key in ipairs(f.keys) do
			if db[key] ~= OffOf(f, key) then keys[#keys + 1] = key end
		end
		local together = F.OFF_ROWS[f.id]
		if #keys > 0 and together and together(keys) then return end
		for _, key in ipairs(keys) do Write(f.module, key, OffOf(f, key)) end
	end
end

-- A tile switched on or off through today's settings, each key written as its page row writes it (Write: the row's own
-- setter, else ns.SetOption and its module's Refresh). On: what it needs goes on first, then its module's switch when
-- the feature needs it, then its keys (with the setup's values). Off: its keys only - what it needs and its module's
-- switch stay as they are (spec section 4: turning off asks nothing; dependants say "Needs X"). Returns two lists of
-- features: first the ones switched on because the tile needs them (the spec's "also turns on the arrow"), then the
-- tiles that only woke up (they were set already and wait on the module switch or a shared key the call turned on).
-- The Modules overview names both (final review 2026-10-11: a click must not turn on siblings silently).
function F.Set(f, on)
	if F.WrongClass(f) or not F.HasSwitch(f) then return {}, {} end
	local before = {}
	if on then
		for _, other in ipairs(F.LIST) do if other.tile then before[other.id] = F.IsOn(other) end end
	end
	local chain = {}
	Apply(f, on and true or false, {}, chain)
	local woken = {}
	if on then
		local named = {}
		for _, other in ipairs(chain) do named[other] = true end
		for _, other in ipairs(F.LIST) do
			if other.tile and other ~= f and not named[other] and not before[other.id] and F.IsOn(other) then woken[#woken + 1] = other end
		end
	end
	return chain, woken
end

-- A switch's signature (module and keys) and each row's sharers, worked out once: the rows are static data, and the
-- Modules overview asks for every tile's note on every repaint. F.Register / F.Unregister drop the cache.
local function Signature(f)
	if not f.keys then return nil end
	return f.module .. "|" .. table.concat(f.keys, ",")
end

local sharedOf

-- The other tiles with exactly this switch (same module, same keys). The list is shared: read it, do not change it.
function F.SharedWith(f)
	if not sharedOf then
		sharedOf = {}
		local bySignature, signatureOf = {}, {}
		for _, row in ipairs(F.LIST) do
			local signature = row.tile and Signature(row)
			if signature then
				signatureOf[row] = signature
				bySignature[signature] = bySignature[signature] or {}
				local list = bySignature[signature]
				list[#list + 1] = row
			end
		end
		for row, signature in pairs(signatureOf) do
			local out = {}
			for _, other in ipairs(bySignature[signature]) do
				if other ~= row then out[#out + 1] = other end
			end
			sharedOf[row] = out
		end
	end
	if sharedOf[f] then return sharedOf[f] end
	-- a row that is not a tile: the tiles with its switch
	local mine = Signature(f)
	if not mine then return {} end
	local out = {}
	for _, other in ipairs(F.LIST) do
		if other.tile and other ~= f and Signature(other) == mine then out[#out + 1] = other end
	end
	return out
end

-- What keeps an on-switched feature from running: the title of a needed feature that is off, or of its module's switch.
function F.Blocker(f)
	for _, need in ipairs(f.needs or {}) do
		local other = F.Get(need)
		if other and not F.IsOn(other) then return other.title end
	end
	if f.keys and f.keys[1] ~= "enabled" and not f.free and not F.ModuleOn(f.module) then
		for _, other in ipairs(F.LIST) do
			if other.tile and other.module == f.module and other.keys and other.keys[1] == "enabled" then return other.title end
		end
		return F.TitleOf(f.module)
	end
	return nil
end

-- The tile's own switch is set on (its keys), whatever its needs and its module's switch say.
local function OwnOn(f)
	local db = ns.GetDB(f.module)
	if not (f.keys and db) then return false end
	for _, key in ipairs(f.keys) do
		if KeyOn(f, db, key) then return true end
	end
	return false
end

-- The short word at a tile's foot and its colour token, or nil: another class's feature, one with no switch of its own
-- yet, one that is set on but misses what it needs (a tile that is simply off says nothing of it), one turned off whose
-- hooks stay until a reload, one that waits for a reload, one that shares its switch.
function F.Note(f)
	if F.WrongClass(f) then
		local class = ClassOf(f)
		return class:sub(1, 1) .. class:sub(2):lower() .. "s only", "faint"
	end
	if not F.HasSwitch(f) then return "Set on its page", "faint" end
	local blocker = OwnOn(f) and F.Blocker(f)
	if blocker then return "Needs " .. blocker, "attention" end
	if F.HookStays(f) then return "Fully off after /reload", "muted" end
	if f.reload then return "Takes effect after /reload", "muted" end
	local shared = F.SharedWith(f)
	if #shared > 0 then return ("Same switch as %d other%s"):format(#shared, #shared == 1 and "" or "s"), "muted" end
	return nil
end

-- A setting of the feature differs from the chosen setup's default. A tile with its own keys compares those; a tile that
-- is its module's switch (or has no switch) compares the whole module, records aside (phase 2 gives every feature its
-- own list of settings).
function F.Changed(f)
	local def, db = ns.modules[f.module], ns.GetDB(f.module)
	if not (def and db and def.defaults) then return false end
	local defaults = ns.ResetDefaults(def)
	if f.keys and f.keys[1] ~= "enabled" then
		for _, key in ipairs(f.keys) do
			if defaults[key] ~= nil and not ns.Same(db[key], defaults[key]) then return true end
		end
		return false
	end
	for key, default in pairs(defaults) do
		if not ns.RECORDS[key] and not ns.Same(db[key], default) then return true end
	end
	return false
end

-- Whether a setup base ("spookie" | "qol" | "neutral", ns.BaseDefaults) has the feature on - the registry's "default per
-- setup" (spec section 4), worked out from the modules' own defaults rather than written twice.
function F.DefaultOn(f, base)
	if not f.keys then return true end
	local def = ns.modules[f.module]
	if not def then return false end -- a row whose module is not registered (the Setup window lists these)
	local defaults = ns.BaseDefaults(def, base)
	local any = false
	for _, key in ipairs(f.keys) do
		local value = defaults[key]
		if value ~= nil and value ~= OffOf(f, key) then any = true end
	end
	if not any then return false end
	if f.keys[1] == "enabled" or f.free or not (def.defaults and def.defaults.enabled ~= nil) then return true end
	return defaults.enabled ~= false
end

-- Where a tile's name leads (Panel.ShowPage's opts): the page, the tab, and the row - "switch" for a page's own switch,
-- { option = } or { section = } of the page schema.
function F.Target(f)
	local pageId = f.open and f.open.page or f.module
	local def = ns.modules[pageId]
	if not (def and def.page) then return pageId end
	local key = f.keys and f.keys[1]
	local label = f.open and f.open.label
	if key == "enabled" and not label and pageId == f.module and def.defaults and def.defaults.enabled ~= nil then return pageId, nil, "switch" end
	if not key and not label then return pageId end
	local tabs = def.page.tabs or { { sections = def.page.sections or {} } }
	for tabIndex, tab in ipairs(tabs) do
		for _, section in ipairs(tab.sections or {}) do
			for _, option in ipairs(section.options or {}) do
				if (label and option.label == label) or (not label and option.key == key) then
					return pageId, def.page.tabs and tabIndex or nil, { option = option }
				end
			end
			if label and section.title == label then return pageId, def.page.tabs and tabIndex or nil, { section = section } end
		end
	end
	return pageId
end

-- A module's title (its def.title): the tiles' "Needs X" and the Panel's messages name a module by it. Menu v3 (plan
-- 2026-10-19 Task 17) took the menu (F.MENU and its groups and titles) to Data/Menu.lua: a page's title is Menu.Page's.
function F.TitleOf(id)
	local def = ns.modules[id]
	return (def and def.title) or tostring(id)
end

--------------------------------------------------------------------------------
-- Reload (spec section 2): the switches that take effect only after a /reload (reload = true; none in phase 1), as they
-- were when the UI loaded (Core.lua calls F.Snapshot after the modules started) against now; plus the features turned
-- off whose hooks stay until a reload (F.HookStays).
--------------------------------------------------------------------------------

local loaded
function F.Snapshot()
	loaded = {}
	for _, f in ipairs(F.LIST) do
		if f.reload then loaded[f.id] = F.IsOn(f) end
	end
end

function F.SnapshotTaken() return loaded ~= nil end

-- A profile applied late (the character's name unknown at login: Profiles.Resolve switches once it comes) is what this
-- session loaded, not a change waiting for a reload: the snapshot is taken again after that switch - after combat's end
-- when the switch had to wait for it. Before the login snapshot (Resolve at PLAYER_LOGIN) there is nothing to retake.
if ns.Profiles and ns.Profiles.OnResolved then
	local retake = false
	ns.Profiles.OnResolved(function()
		if not loaded then return end
		if ns.Profiles.Queued() then retake = true return end
		retake = false
		F.Snapshot()
	end)
	ns.Profiles.OnChange(function()
		if retake and not ns.Profiles.Queued() then
			retake = false
			F.Snapshot()
		end
	end)
end

function F.PendingReload()
	if not loaded then return 0 end
	local count = 0
	for _, f in ipairs(F.LIST) do
		if (f.reload and loaded[f.id] ~= nil and F.IsOn(f) ~= loaded[f.id]) or F.HookStays(f) then count = count + 1 end
	end
	return count
end

-- A row added or taken away at run time (docs/harness/featureapi.lua, reloadbar.lua). Menu.lua's tile index goes too
-- (looked up late: Menu.lua loads after this file).
local function MenuChanged()
	if ns.Menu and ns.Menu.Invalidate then ns.Menu.Invalidate() end
end

function F.Register(row)
	F.LIST[#F.LIST + 1] = row
	byId, sharedOf = nil, nil
	MenuChanged()
end

function F.Unregister(id)
	for index = #F.LIST, 1, -1 do
		if F.LIST[index].id == id then table.remove(F.LIST, index) end
	end
	byId, sharedOf = nil, nil
	if loaded then loaded[id] = nil end
	MenuChanged()
end

--------------------------------------------------------------------------------
-- Search (UI/Search.lua): a page's or a row's tiles, so typing a tile's name finds where it is set.
--------------------------------------------------------------------------------

local function PageOf(f) return f.open and f.open.page or f.module end
-- A tile a page as a whole stands for: its On switch, or one with no switch of its own (UI/Search.lua's page words
-- over Menu.Tiles; F.PageTiles, by the old pages, went in menu v3 Task 18).
local function IsPageTile(f) return not f.keys or f.keys[1] == "enabled" end
F.IsPageTile = IsPageTile

-- The tiles one row of a page switches: by the row's label when the tile names one, else by its first key.
function F.RowTiles(pageId, key, label)
	local out = {}
	for _, f in ipairs(F.LIST) do
		if f.tile and PageOf(f) == pageId and not IsPageTile(f) then
			local byLabel = f.open and f.open.label
			if (byLabel and byLabel == label) or (not byLabel and key ~= nil and f.keys and f.keys[1] == key) then out[#out + 1] = f end
		end
	end
	return out
end

-- Their titles and their lines, each joined, or nil.
function F.Words(list)
	if #list == 0 then return nil, nil end
	local titles, lines = {}, {}
	for index, f in ipairs(list) do
		titles[index] = f.title
		lines[index] = f.line
	end
	return table.concat(titles, " "), table.concat(lines, " ")
end
