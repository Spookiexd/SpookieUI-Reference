-- Original UI (docs/specs/2026-10-07-installer-and-original-ui.md 4): the player's own UI as it was before SpookieUI's
-- setup changed anything - SpookieUI settings, Edit Mode layout, key bindings, action bars, macros, game settings - as a
-- locked UI package (Package.lua). It is taken silently the first time the setup window opens (account part + this
-- character's), and for each later character at its first login. It is never retaken while it exists and nothing
-- writes it but Original.Take / Original.TakeCharacter (absent parts only), Original.FillCDM (a Cooldown Manager part
-- taken before the game's data came, once), Original.KeepSystem (the player's own system settings, each name the first
-- time the setup is about to change it) and Original.Delete (asked first): it can
-- only be restored, exported or deleted. It is not a profile: no Profiles path (WriteBack, Switch, Import, Rename,
-- Delete, Create, the setup) can reach SpookieUIDB.originalUI.
--
-- SpookieUIDB.originalUI = { made, ver, account = part, chars = { ["Name-Realm"] = part } }   or { deleted = time }
--   account part: settings, account macros, Edit Mode layout, account-wide key bindings, CVars, system settings (only
--   the ones the setup changed: Original.KeepSystem)
--   character part: action bars, the Cooldown Manager (0.98.2), this character's macros, per-character key bindings,
--   class
-- Parts are stored decoded and checked again (Package.Validate) every time they are read. At most 60 characters.
--
-- Restore (a click, out of combat, nothing on the cursor; Profiles > Your UI or Overview's "Back to your old UI"): the
-- parts as the setup groups them, all ticked (Original.RestoreGroups, 0.99.18). What is there now is kept silently in
-- SpookieUIDB.beforeRestore (no button reaches it since 0.99.18); the settings land in a profile of this character's
-- own ("<Character>'s old UI", Profiles.FromOriginal) it switches to, the one in use staying in the list; then game
-- settings, macros (none deleted), bars, keys and the Edit Mode layout are written and the interface reloads in the
-- same click (Package.ApplyAndReload).

local _, ns = ...

local Original = {}
ns.Original = Original

local Guard = ns.Guard("original ui")
local MAX_CHARS = 60
Original.NAME, Original.MAX_CHARS = "Original UI", MAX_CHARS
Original.COPY_NAME, Original.BEFORE_NAME = "Original UI copy", "Before restore"

local function Now()
	local t = type(time) == "function" and time() or nil
	return type(t) == "number" and t or 0
end

local function Raw()
	local db = SpookieUIDB
	local store = type(db) == "table" and db.originalUI or nil
	return type(store) == "table" and store or nil
end

-- Original UI is there: an account part that is not deleted.
function Original.Exists()
	local store = Raw()
	return store ~= nil and not store.deleted and type(store.account) == "table"
end

function Original.Deleted()
	local store = Raw()
	return store ~= nil and store.deleted ~= nil
end

function Original.Made()
	local store = Raw()
	return store and tonumber(store.made) or nil
end

function Original.HasCharacter(key)
	local store = Raw()
	key = key or ns.CharacterKey()
	return Original.Exists() and type(store.chars) == "table" and type(store.chars[key]) == "table"
end

function Original.CharacterCount()
	local store = Raw()
	local n = 0
	for _, part in pairs(store and type(store.chars) == "table" and store.chars or {}) do if type(part) == "table" then n = n + 1 end end
	return n
end

-- Macros arrive from the server a moment after login (seen live 2026-09-22): Original UI waits for the first
-- UPDATE_MACROS, or 15 s after entering the world.
local macrosReady, worldReady = false, false

-- Why taking it cannot run now: "combat", "cursor", "waiting" (macros not there yet), nil.
function Original.Blocked()
	if InCombatLockdown() then return "combat" end
	if GetCursorInfo() then return "cursor" end
	if not macrosReady then
		local account, character = GetNumMacros()
		if (tonumber(account) or 0) + (tonumber(character) or 0) == 0 then return "waiting" end
	end
	return nil
end

-- The Cooldown Manager's string reads "" until the game's data arrives (CooldownManager.lua: "waiting"), so a part
-- taken before that has no cdm: it is marked (cdmWait) and Original.FillCDM fills it once the data can be read, before
-- anything of ours writes the string (CDM.Write asks it first). Without it, Restore could never bring back Blizzard's
-- defaults after Spookie's setup wrote its layouts.
local function MarkCDM(part)
	if type(part) == "table" and part.cdm == nil and ns.CDM then
		local ok, whole, why = pcall(ns.CDM.ReadAll)
		if ok and whole == nil and why == "waiting" then part.cdmWait = true end
	end
	return part
end

-- Fills this character's part's Cooldown Manager when it was taken before the data came (MarkCDM). true when the part
-- holds what it should (filled now, or never waiting), false while the data still cannot be read. Called when the data
-- arrives (COOLDOWN_VIEWER_DATA_LOADED, or 20 s into the world), by Original.Package and first thing in CDM.Write. Left:
-- the event came before we listened and the player edits Blizzard's own Cooldown Manager settings before any of
-- those - then the edited layouts are what it keeps (narrow; never anything SpookieUI wrote).
function Original.FillCDM()
	local store = Raw()
	local part = store and not store.deleted and type(store.chars) == "table" and store.chars[ns.CharacterKey()] or nil
	if type(part) ~= "table" or not part.cdmWait then return true end
	local ok, read = pcall(ns.CDM.Read)
	if not (ok and type(read) == "table") then return false end
	part.cdm, part.cdmWait = read, nil
	return true
end

-- Takes Original UI: only when there is none (force: also after a Delete - Profiles' Your UI: "Save my UI as Original
-- UI", the only way to take it again). Read only outside SpookieUIDB.originalUI. Returns true, or false and why
-- ("exists", "deleted", or Original.Blocked's reason).
function Original.Take(force)
	if Original.Exists() then return false, "exists" end
	if Original.Deleted() and not force then return false, "deleted" end
	local why = Original.Blocked()
	if why then return false, why end
	local Package = ns.Package
	local account = Package.Snapshot("account")
	local char = MarkCDM(Package.Snapshot("char"))
	SpookieUIDB.originalUI = { made = Now(), ver = ns.VERSION, account = account, chars = { [ns.CharacterKey()] = char } }
	if ns.Profiles and ns.Profiles.Notify then ns.Profiles.Notify() end
	return true
end

-- This character's part, the first time it logs in after Original UI was taken. Returns true, or false and why
-- ("none", "has", "full", or Original.Blocked's reason).
function Original.TakeCharacter()
	if not Original.Exists() then return false, "none" end
	local key = ns.CharacterKey()
	if Original.HasCharacter(key) then return false, "has" end
	local store = Raw()
	if type(store.chars) ~= "table" then store.chars = {} end
	if Original.CharacterCount() >= MAX_CHARS then
		store.full = true
		return false, "full"
	end
	local why = Original.Blocked()
	if why then return false, why end
	store.chars[key] = MarkCDM(ns.Package.Snapshot("char"))
	if ns.Profiles and ns.Profiles.Notify then ns.Profiles.Notify() end
	return true
end

-- The player's own system settings (graphics, sound, frame rate) are not in a snapshot: the setup hands the names it is
-- about to write (Setup's Start, before Package.ApplyAndReload) and each one Original UI does not hold yet is kept as
-- it is now - an earlier setup's change of it never replaces the first value. Returns how many were added; 0 when there
-- is no Original UI (deleted: nothing is kept anywhere).
function Original.KeepSystem(names)
	if not (Original.Exists() and ns.Package and ns.Package.ReadSystem) then return 0 end
	local account = Raw().account
	if type(account.system) ~= "table" then account.system = {} end
	local added = 0
	for name, value in pairs(ns.Package.ReadSystem(names)) do
		if account.system[name] == nil then
			account.system[name] = value
			added = added + 1
		end
	end
	return added
end

-- This character's own RestedXP Guides settings, kept the first time Spookie's setup is about to write Spookie's (the
-- user, 2026-10-23: Restore brings them back too). SpookieUIDB.originalUI.rxp[character] = a copy of its RXP profile.
-- Returns true when kept now.
function Original.KeepRXP()
	if not (Original.Exists() and ns.Setup and ns.Setup.RXPProfile) then return false end
	local profile = ns.Setup.RXPProfile()
	if not profile then return false end
	local store = Raw()
	store.rxp = type(store.rxp) == "table" and store.rxp or {}
	local key = ns.CharacterKey()
	if store.rxp[key] ~= nil then return false end
	local copy = {}
	for k, v in pairs(profile) do copy[k] = ns.Copy(v) end
	store.rxp[key] = copy
	return true
end
-- This character's kept RestedXP Guides settings, or nil.
function Original.RXP()
	if not Original.Exists() then return nil end
	local store = Raw()
	local kept = type(store.rxp) == "table" and store.rxp[ns.CharacterKey()] or nil
	return type(kept) == "table" and kept or nil
end

-- Takes Original UI (or this character's part) as soon as nothing blocks it: tried again each 2 s for a minute.
-- done(ok, why) runs once at the end.
function Original.TakeWhenReady(force, done)
	local tries = 0
	local function Try()
		tries = tries + 1
		local ok, why
		if Original.Exists() then ok, why = Original.TakeCharacter() else ok, why = Original.Take(force) end
		if ok or why == "exists" or why == "has" or why == "deleted" or why == "full" or why == "none" or tries >= 30 then
			if done then done(ok, why) end
			return
		end
		C_Timer.After(2, Guard(Try))
	end
	Try()
end

-- The package to restore: the account part and this character's, checked again. nil when there is none. Second
-- return: what the check left out (Package.Validate's report, both parts added up).
function Original.Package(key)
	if not Original.Exists() then return nil end
	if key == nil or key == ns.CharacterKey() then Original.FillCDM() end
	local store = Raw()
	local Package = ns.Package
	local account, accountReport = Package.Validate(store.account)
	if not account then return nil end
	local part = type(store.chars) == "table" and store.chars[key or ns.CharacterKey()] or nil
	local char, charReport = nil, nil
	if part then char, charReport = Package.Validate(part) end
	local pkg = { v = account.v, ver = account.ver, made = tonumber(store.made) or account.made, settings = account.settings,
		editMode = account.editMode, cvars = account.cvars, bindings = account.bindings, system = account.system }
	if char then
		pkg.class = char.class
		pkg.bars = char.bars
		pkg.cdm = char.cdm
		if char.bindings then pkg.bindings = char.bindings end
	end
	local macros = {}
	if account.macros and account.macros.account then macros.account = account.macros.account end
	if char and char.macros and char.macros.char then macros.char = char.macros.char end
	if next(macros) then pkg.macros = macros end
	local report = accountReport or {}
	for k, v in pairs(charReport or {}) do report[k] = (report[k] or 0) + v end
	return pkg, report
end

-- Original UI as a string (Profiles' Export, Your UI's Export).
function Original.Export()
	local pkg = Original.Package()
	if not pkg then return nil, "none" end
	return ns.Package.Encode(pkg)
end

-- Deletes Original UI (the page asks first: "Delete Original UI? It cannot be taken back."). Afterwards no character
-- takes it by itself; Profiles offers to save it again.
function Original.Delete()
	if not Raw() or Original.Deleted() then return false end
	SpookieUIDB.originalUI = { deleted = Now() }
	if ns.Profiles and ns.Profiles.Notify then ns.Profiles.Notify() end
	return true
end

-- The safety copy the last restore left: a whole package, or nil.
function Original.BeforeRestore()
	local data = SpookieUIDB and SpookieUIDB.beforeRestore
	if type(data) ~= "table" then return nil end
	return ns.Package.Validate(data)
end

-- The restore popup's seven parts in order, with their notes.
Original.PARTS = { "settings", "editMode", "bindings", "bars", "cdm", "macros", "cvars" }
Original.PART_LABELS = { settings = "SpookieUI settings", editMode = "Edit Mode layout", bindings = "Keybinds", bars = "Action bars",
	cdm = "Cooldown Manager", macros = "Macros", cvars = "Game settings" }

-- Each part's note for the popup: what it holds, or why it is greyed out ({ text, usable }).
function Original.PartNotes(pkg)
	local out = {}
	local summary = ns.Package.Summary(pkg)
	local has = summary.has or {}
	out.settings = { has.settings and "as a new profile" or "not saved", has.settings }
	out.editMode = { has.editMode and tostring(summary.layout) or "not saved", has.editMode }
	local set = pkg and pkg.bindings and pkg.bindings.set
	out.bindings = { has.bindings and (set == 2 and "this character" or "account-wide") or "not saved", has.bindings }
	local otherClass = pkg and pkg.class and ns.BarSets and pkg.class ~= ns.BarSets.PlayerClass()
	out.bars = { not has.bars and "not saved for you" or otherClass and "another class" or "this character", has.bars and not otherClass }
	-- The Cooldown Manager: this class's only (its part names the class it was read on).
	local cdmOther = has.cdm and not (ns.CDM and ns.CDM.SameClass(pkg.cdm))
	out.cdm = { not has.cdm and "not saved for you" or cdmOther and "another class" or "this character", has.cdm and not cdmOther }
	out.macros = { has.macros and "none deleted" or "none saved", has.macros }
	-- The system settings the setup changed come back with the game settings (RestoreAndReload).
	local cvars = summary.cvars + summary.system
	out.cvars = { cvars > 0 and tostring(cvars) or "none saved", cvars > 0 }
	return out
end

-- Restores (which = "original", or "before": the Before restore copy) the ticked parts, inside the player's click: the
-- Before restore copy first, the settings as a new profile this character switches to, then everything outside
-- SpookieUI and the reload. Returns the result, or nil and a reason ("none", "combat", "cursor").
-- given: a package to restore instead of the saved one (RestoreGroups' mix of Original UI and what is there now).
function Original.RestoreAndReload(parts, which, given)
	which = which or "original"
	local Package = ns.Package
	local pkg = given
	if not pkg then
		if which == "before" then pkg = Original.BeforeRestore() else pkg = Original.Package() end
	end
	if not pkg then return nil, "none" end
	pkg = Package.Copy(pkg) -- read before Before restore is replaced
	local why = Package.Blocked()
	if why then return nil, why end
	parts = Package.Copy(parts or {})
	-- The system settings the setup changed go back with the game settings (no part of their own in the popup), or as
	-- the restore's own System settings part (RestoreGroups).
	if (parts.cvars or parts.system) and pkg.system then parts.system = true end
	-- What is there now, kept (replaced each time); the system settings about to go back, too.
	SpookieUIDB.beforeRestore = Package.Snapshot("all")
	if parts.system then SpookieUIDB.beforeRestore.system = Package.ReadSystem(pkg.system) end
	local P = ns.Profiles
	local profile, skipped
	if parts.settings and pkg.settings and P then
		local err
		if which == "before" then
			local name = Original.BEFORE_NAME .. " copy"
			profile, err = P.Import({ base = pkg.settings.base, modules = pkg.settings.modules, name = name }, name)
			if profile then P.Switch(profile) end
		else
			-- No copy (0.82): the profile restoring makes shows as Original UI until something in it changes.
			profile, err = P.FromOriginal(pkg.settings, pkg, given ~= nil)
		end
		if not profile then skipped = err or "failed" end
	end
	local result = Package.ApplyAndReload(pkg, parts, "restore", which == "before" and "Before restore" or Original.NAME, { settingsSkipped = skipped })
	if result then
		result.profile, result.settingsSkipped = profile, skipped
		-- No reload follows: the line is said now (after a reload Package.Report says it).
		if skipped and not result.reloaded then
			local line = Package.ReportLine(result.summary)
			if line then ns.Print(line) end
		end
	end
	return result
end

--------------------------------------------------------------------------------
-- Restore by what you see (0.99.18, the user 2026-10-23: "...")
--------------------------------------------------------------------------------
-- The restore's parts are the setup's groups (Data/SetupGroups.lua) plus Keybinds and System settings. A ticked part
-- brings back all of Original UI's for it: its SpookieUI settings, its Edit Mode places, its game settings, and for
-- Action bars the bars shown, the spells on them and the macros, for Combat the Cooldown Manager, for Chat each window's
-- text size. An unticked part stays as it is now. Everything ticked is the whole restore (RestoreAndReload's parts).
Original.GROUPS = {
	{ key = "bars", label = "Action bars" },
	{ key = "units", label = "Unit frames" },
	{ key = "nameplates", label = "Nameplates" },
	{ key = "combat", label = "Combat" },
	{ key = "chat", label = "Chat" },
	{ key = "map", label = "Minimap and tracker" },
	{ key = "extras", label = "Screen extras" },
	{ key = "fonts", label = "Fonts" },
	{ key = "qol", label = "Quality of life" },
	{ key = "camera", label = "Camera and controls" },
	{ key = "bindings", label = "Keybinds" },
	{ key = "system", label = "System settings" },
	{ key = "rxp", label = "Leveling guide" }, -- this character's own RXP settings (Original.KeepRXP), RXP loaded
}

-- A ticked restore part's setup groups (Combat brings the Cooldown Manager's along).
local function SetupGroupsOf(ticked)
	local out = {}
	for key, on in pairs(ticked) do
		if on then
			out[key] = true
			if key == "combat" then out.cdm = true end
		end
	end
	return out
end

-- The SpookieUI settings: Original UI's for every setting of a ticked group, the live ones for the rest. A setting in
-- no group follows "all ticked". { base, modules } in full.
local function MixedSettings(saved, groups, all)
	local modules = {}
	local savedModules = type(saved.modules) == "table" and saved.modules or {}
	for id, def in pairs(ns.modules) do
		local theirs = ns.BaseDefaults(def, saved.base)
		local mine = ns.GetDB(id) or {}
		local out = {}
		for key, value in pairs(ns.Copy(mine)) do out[key] = value end
		local changed = type(savedModules[id]) == "table" and savedModules[id] or {}
		local keys = {}
		for key in pairs(theirs) do keys[key] = true end
		for key in pairs(changed) do keys[key] = true end
		for key in pairs(keys) do
			if not ns.RECORDS[key] then
				local group = ns.SetupGroup(id, key)
				if (group and groups[group]) or (not group and all) then
					local value = changed[key]
					if value == nil then value = theirs[key] end
					out[key] = ns.Copy(value)
				end
			end
		end
		modules[id] = out
	end
	return { base = all and saved.base or ns.BaseOfChoice(ns.SetupChoice()), modules = modules }
end

-- Restores the ticked parts ({ [part key] = true }, Original.GROUPS' keys), inside the player's click. Returns
-- RestoreAndReload's result, or nil and a reason.
function Original.RestoreGroups(ticked)
	local saved = Original.Package()
	if not saved then return nil, "none" end
	local Package = ns.Package
	local blocked = Package.Blocked and Package.Blocked()
	if blocked then return nil, blocked end -- nothing written, RXP's settings either (review 0.99.25)
	local G = ns.Data.SetupGroups
	-- A part Original UI holds nothing of (Keybinds not saved, no system setting changed: the popup greys it) counts
	-- as ticked for "everything" (review 0.99.18: an untickable row turned every full restore into a partial one).
	local function Holds(key)
		if key == "bindings" then return saved.bindings ~= nil end
		if key == "system" then return type(saved.system) == "table" and next(saved.system) ~= nil end
		if key == "rxp" then return Original.RXP() ~= nil and ns.Setup ~= nil and ns.Setup.RXPProfile() ~= nil end
		return true
	end
	local all, any = true, false
	for _, g in ipairs(Original.GROUPS) do
		if ticked[g.key] then any = true elseif Holds(g.key) then all = false end
	end
	if not any then return nil, "nothing" end
	-- RestedXP Guides: this character's own settings back into RXP's profile before the reload that saves them
	local rxp = ticked.rxp and Original.RXP() and ns.Setup and ns.Setup.ApplyRXP and ns.Setup.ApplyRXP(Original.RXP()) or 0
	if all then
		local parts = {}
		for _, part in ipairs(Original.PARTS) do parts[part] = true end
		return Original.RestoreAndReload(parts, "original")
	end
	local pkg = Package.Copy(saved)
	local groups = SetupGroupsOf(ticked)
	local parts = {}
	-- SpookieUI settings: when any group with settings is ticked
	local settingsGroups = false
	for key in pairs(groups) do if key ~= "bindings" and key ~= "system" and key ~= "cdm" and key ~= "rxp" then settingsGroups = true end end
	if settingsGroups and pkg.settings then
		pkg.settings = MixedSettings(pkg.settings, groups, false)
		parts.settings = true
	end
	-- Edit Mode: Original UI's layout, the unticked groups' systems as they are now
	if pkg.editMode then
		local keep, anyPlaces = {}, false
		for group, systems in pairs(G.editMode) do
			if groups[group] then anyPlaces = true else for _, name in ipairs(systems) do keep[#keep + 1] = name end end
		end
		if anyPlaces then
			local now = Package.ReadEditMode and Package.ReadEditMode()
			if #keep > 0 and now then
				local mixed = Package.SystemsFrom(pkg.editMode, now, keep)
				if mixed then pkg.editMode = mixed end
			end
			parts.editMode = true
		else
			pkg.editMode = nil
		end
	end
	if not groups.bars then pkg.showBars = nil end
	if not groups.chat then pkg.chatSizes = nil end
	-- game settings: the ticked groups' only
	if type(pkg.cvars) == "table" then
		local cvars
		for name, value in pairs(pkg.cvars) do
			local group = G.CVarGroup(name)
			if group and groups[group] then
				cvars = cvars or {}
				cvars[name] = value
			end
		end
		-- the UI scale goes with the places (Data/SetupGroups.lua layoutCVars): Original UI's places at its own scale
		if parts.editMode then
			for name in pairs(G.layoutCVars or {}) do
				if saved.cvars and saved.cvars[name] ~= nil then
					cvars = cvars or {}
					cvars[name] = saved.cvars[name]
				end
			end
		end
		pkg.cvars = cvars
		parts.cvars = cvars and true or nil
	end
	parts.bars = groups.bars and pkg.bars and true or nil
	parts.macros = groups.bars and pkg.macros and true or nil
	parts.cdm = groups.cdm and pkg.cdm and true or nil
	parts.bindings = groups.bindings and pkg.bindings and true or nil
	if not groups.system then pkg.system = nil end
	parts.system = groups.system and pkg.system and true or nil
	if not next(parts) then
		if rxp > 0 and ns.Package and ns.Package.Reload then ns.Package.Reload() return { reloaded = true, summary = { rxp = rxp } } end
		return nil, "nothing"
	end
	return Original.RestoreAndReload(parts, "original", pkg)
end

--------------------------------------------------------------------------------
-- Each later character's part at its first login
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UPDATE_MACROS")
local scheduled = false
local function MaybeTakeCharacter()
	if scheduled or not (worldReady and macrosReady) then return end
	if not Original.Exists() or Original.HasCharacter() then
		events:UnregisterAllEvents()
		return
	end
	scheduled = true
	-- A moment for the bars to settle after the loading screen.
	C_Timer.After(3, Guard(function()
		Original.TakeWhenReady(false, function(ok, why)
			scheduled = false
			if why == "combat" then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
			if ok then events:UnregisterAllEvents() end
		end)
	end))
end
events:SetScript("OnEvent", Guard(function(self, event)
	if event == "PLAYER_ENTERING_WORLD" then
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		worldReady = true
		C_Timer.After(15, Guard(function()
			macrosReady = true
			MaybeTakeCharacter()
		end))
	elseif event == "UPDATE_MACROS" then
		macrosReady = true
	elseif event == "PLAYER_REGEN_ENABLED" then
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	end
	MaybeTakeCharacter()
end))

-- For the harness: macros and the world as arrived.
function Original.SetReady(ready) macrosReady, worldReady = ready and true or false, ready and true or false end
