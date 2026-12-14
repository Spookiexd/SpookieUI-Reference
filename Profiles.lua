-- Profiles (wave 7, docs/mockups/wave7.html "1. Profiles" and "2. Export / import string"): one set of settings per
-- character, a profile new characters get, copies, and the string that carries a profile to someone else.
--
-- Data (account-wide):
--   SpookieUIDB.profiles[name] = { base = "spookie" | "qol" | "neutral", modules = { [id] = settings }, ver, made, changed }
--     modules is what differs from the base's defaults (SettingsText.Diff, settings this version knows), written by SpookieUI
--     ver; read in full through Expand: the base's defaults, the difference on top after Migrations.ApplyDiff carried it
--     from ver (a default changed later keeps the value it had then). A profile without ver is a full copy from before
--     (plan 2026-10-12 Task 37): StoreAsDiffs turns it into a difference at ADDON_LOADED.
--   "Original UI" is never a profile (Original.lua keeps it in SpookieUIDB.originalUI): the name is reserved, so no
--   profile path can make, rename or import one under it (UniqueName gives " 2").
--   SpookieUIDB.profileOf[Name-Realm] = name        which profile each character uses
--   SpookieUIDB.newCharProfile = name               what a character gets at its first login
--   SpookieUIDB.liveProfile = name                  the profile SpookieUIDB.modules holds right now
--   SpookieUIDB.charClass[Name-Realm] = "HUNTER"    for the class colours in the list
--   profile.ui = { editMode, showBars, chatSizes, bindings, macros, cvars, bars = { [CLASS] = slots }, at }    (0.82) the rest of
--     the UI, in Package.lua's format: kept from the game at every logout and reload and before a Load leaves the
--     profile (Profiles.SaveUI), put back by Profiles.Load with one reload. Bar slots per class: classes share a profile.
--     macros = { account = list } and charMacros = { [Name-Realm] = list } (0.99.84): a character's own macros per
--     character, so a Load never writes one character's macros onto another.
--     cdm = { [CLASS] = part } (0.98.2): Blizzard's Cooldown Manager per class the same way (CooldownManager.lua).
--   SpookieUIDB.follows[Name-Realm] = { profile, from, name, base, own }   (0.83) a character that took another's UI
--     (Copy a character) follows it: it shares that profile, never writes its UI, and is offered the main's later
--     changes to the per-character parts (Update, one click and a reload). Its own first change (an option set by a
--     click in the options window or move mode - Profiles.ByPlayer -, a move done in move mode, or at logout its
--     layout / bars shown / chat size / own keys changed during the session against what it last took) gives it a
--     profile of its own named after it (Profiles.Fork, profile.fork says why), said once per account, to it alone.
--     Automatic writes (migrations, default changes, setup code, CVar backups, cards) never fork (0.99.124).
--     base: the main's parts (Own) it last took; the profile's UI differing from it is offered. profile.uiStamp moves
--     when the shared parts of profile.ui change (written only by characters that do not follow); SaveUI compares
--     profile.uiSharedHash, their hash (until Task 37 a whole second copy of them, uiShared).
--   profile.pristine = true      (0.82) made by restoring Original UI and unchanged since (a row of its own since 0.99.18,
--                                 from "Original UI"); formerly listed as Original UI, not by
--     its name (the character's); the first change, to settings or to the UI, makes it an ordinary profile.
-- SpookieUIDB.modules stays the live table every module reads (no module knows profiles exist). A profile holds
-- settings only: ns.RECORDS keys (learned data, lists, window places, per-character records) never go into a profile
-- and never leave the live table on a switch. The other SavedVariables (SpookieUIAuctionDB, What's Training's
-- SpookieWT_*) and SpookieUIDB's own top-level keys (bisLists, owned, cvarBackup, hooksSeen, xp / loot sessions,
-- migrations, /spookie tune's notes) stay account-wide too.
-- The setup choice is per profile: the profile's base. SpookieUIDB.setupChoice stays the live copy of the active
-- profile's base (as SpookieUIDB.modules is of its settings), so ns.SetupChoice / ChosenDefaults / Reset / a row's
-- right-click / FillMissingSettings keep working unchanged.
--
-- Switching (out of combat only; queued for PLAYER_REGEN_ENABLED otherwise): the live settings are written back into
-- the old profile, cleared, the new profile's written in their place, the missing ones filled from its base, every
-- module's Refresh runs and the options window redraws. Settings land at once (no motion). Options marked reload = true
-- in their page schema cannot re-apply live: a switch that changes one of them is said on the Profiles page.
-- The live settings are also written back at PLAYER_LOGOUT. At PLAYER_LOGIN, before any module's OnEnable, the
-- character's profile is put in place (Core.lua); a name the client does not know yet (UNKNOWNOBJECT early in loading,
-- docs/research/naowh/core.md) is tried again each second for 15 s, then at every UNIT_NAME_UPDATE of the player and
-- PLAYER_ENTERING_WORLD until it comes, and then switched live. Until then nothing is written back (a switch, the
-- logout): the live settings are the last character's profile, not this one's.
-- Only keys with a default travel (Travels): a key a module keeps without one stays with the character, like a record.
--
-- The string: "!SUI-PROF1!" .. EncodeBase64(CompressString(SerializeCBOR({ v, ver, name, base, modules = diff, points })))
-- with C_EncodingUtil (references/live/idle/namespaces.txt; the BiS share's chain). diff = SettingsText.Diff against the
-- profile's own base, keys with a default only, so it is short. Positions are ordinary settings and travel inside.
-- A pasted string is someone else's data: refused over 64 KB before decoding, every field's type and size checked,
-- every value checked against its default's type (and a slider's range, a choice's values); unknown modules and keys
-- dropped and counted. An import is always a new profile and never overwrites; Profiles.Import never switches (the
-- Profiles page's Import puts this character on it, 0.99.198).

local _, ns = ...

local Profiles = {}
ns.Profiles = Profiles

local PREFIX = "!SUI-PROF1!"
local FORMAT = 1
local NAME_MAX = 40
local MAX_PROFILES = 50
local MAX_TEXT = 65536        -- characters pasted (a full profile with every setting changed is far under it)
local MAX_RAW = 49152         -- bytes after Base64 decoding (64 KB of Base64 is 48 KB), checked before decompressing
local MAX_INFLATED = 524288   -- bytes after decompression: a small string must not unpack into megabytes
local MAX_FIELDS = 12         -- top-level fields (v, ver, name, base, modules, points today; room for later ones)
local MAX_MODULES = 200
local MAX_KEYS = 400          -- per module
local MAX_TABLE = 64          -- entries in a table value (a colour, a point, a small list)
local MAX_DEPTH = 4
local MAX_STRING = 512
local BIG = 1e9               -- numbers past this (and NaN, infinities) are never taken
Profiles.PREFIX, Profiles.FORMAT, Profiles.NAME_MAX, Profiles.MAX_TEXT, Profiles.MAX_PROFILES = PREFIX, FORMAT, NAME_MAX, MAX_TEXT, MAX_PROFILES

local DEFAULT_NAME = "Default"

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local Copy, Same = ns.Copy, ns.Same
Profiles.Copy, Profiles.Same = Copy, Same

local function IsRecord(key) return ns.RECORDS[key] == true end

-- The number of keys of a table, counting no further than limit + 1 (a huge table costs no more than that).
local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

-- A number SpookieUI may keep: never NaN (fails both comparisons), never an infinity, never huge.
local function Finite(x)
	return type(x) == "number" and x > -BIG and x < BIG
end
Profiles.Finite = Finite

local function DB() return SpookieUIDB end

local function Base(value) return (value == "spookie" or value == "qol") and value or "neutral" end
Profiles.Base = Base

-- The live setup choice as a base ("off" and anything unknown: neutral).
local function LiveBase() return Base(ns.BaseOfChoice(ns.SetupChoice())) end

-- The defaults of a module for a base ("spookie": Spookie's own; "qol": Quality of life's; "neutral": a fresh install's).
local function DefaultsFor(def, base)
	return ns.BaseDefaults(def, base)
end

-- A key some setup gives a default: a setting this version knows.
local function Known(def, key)
	return (def.defaults ~= nil and def.defaults[key] ~= nil) or (def.neutral ~= nil and def.neutral[key] ~= nil)
end

-- A name cut to NAME_MAX bytes without leaving half a UTF-8 character at its end.
local function Cut(text, max)
	if #text <= max then return text end
	text = text:sub(1, max)
	local i = #text
	while i > 0 and text:byte(i) >= 128 and text:byte(i) < 192 do i = i - 1 end
	if i > 0 and text:byte(i) >= 192 then
		local lead = text:byte(i)
		local need = lead >= 240 and 4 or lead >= 224 and 3 or 2
		if #text - i + 1 < need then text = text:sub(1, i - 1) end
	end
	return text
end

Profiles.Cut = Cut

-- A name as the player typed it, made safe to keep: no control characters, trimmed, at most NAME_MAX bytes; nil when
-- nothing is left. Names are plain table keys: never used as a pattern, so "%a" or "!" survive as they are.
function Profiles.CleanName(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
	text = Cut(text, NAME_MAX):gsub("%s+$", "")
	if text == "" then return nil end
	return text
end

-- A name as text to show: "|" doubled so a name never reads as an escape code.
function Profiles.SafeName(name)
	if type(name) ~= "string" then return "" end
	return (name:gsub("|", "||"))
end

-- "a.b.c" as three numbers; nil for anything else.
local function VersionParts(text)
	if type(text) ~= "string" then return nil end
	local a, b, c = text:match("^(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	return tonumber(a), tonumber(b), tonumber(c)
end

-- -1, 0, 1 as version a is older, the same, newer than b.
function Profiles.CompareVersions(a, b)
	local a1, a2, a3 = VersionParts(a)
	local b1, b2, b3 = VersionParts(b)
	if not (a1 and b1) then return 0 end
	if a1 ~= b1 then return a1 < b1 and -1 or 1 end
	if a2 ~= b2 then return a2 < b2 and -1 or 1 end
	if a3 ~= b3 then return a3 < b3 and -1 or 1 end
	return 0
end

-- A position: a dragged element's place is kept under "point" or "...Point" (Threat, Reminders, the arrow...).
local function IsPosition(key)
	return type(key) == "string" and (key == "point" or key:match("Point$") ~= nil)
end

-- The name and the realm both known (ns.CharacterKeyKnown): a realm the client names "" (2026-11-21) gave the main the
-- key "My Character-" and with it the new characters' profile.
local function PlayerKnown()
	local name = ns.PlayerName and ns.PlayerName()
	if not (type(name) == "string" and name ~= "?" and name ~= UNKNOWNOBJECT and name ~= UNKNOWN and name ~= "") then return false end
	return not ns.CharacterKeyKnown or ns.CharacterKeyKnown()
end

local listeners = {}
-- fn() runs after anything about the profiles changed (the Profiles page redraws in place).
function Profiles.OnChange(fn) listeners[#listeners + 1] = fn end
local function Notify()
	for _, fn in ipairs(listeners) do pcall(fn) end
end
Profiles.Notify = Notify
-- The harness's seam (docs/harness/menuswitch.lua): the OnChange listeners run as after a switch.
Profiles.FireChange = Notify

--------------------------------------------------------------------------------
-- Settings sets
--------------------------------------------------------------------------------

-- A key that travels with a profile: a setting this version knows (it has a default) and not a record. Anything else
-- a module keeps (learned data, per-character state without a default) stays in the live table with the character.
local function Travels(def, key)
	return def ~= nil and type(key) == "string" and not IsRecord(key) and Known(def, key)
end
Profiles.Travels = Travels

-- The live settings (records and keys without a default left out), copied.
local function Snapshot()
	local out = {}
	for id, settings in pairs(DB().modules or {}) do
		local def = type(id) == "string" and ns.modules[id] or nil
		if def and type(settings) == "table" then
			local copy = {}
			for key, value in pairs(settings) do
				if Travels(def, key) then copy[key] = Copy(value) end
			end
			out[id] = copy
		end
	end
	return out
end
Profiles.Snapshot = Snapshot

-- Every module's defaults of a base, records left out.
local function BaseSettings(base)
	local out = {}
	for id, def in pairs(ns.modules) do
		local copy = {}
		for key, value in pairs(DefaultsFor(def, base)) do
			if not IsRecord(key) then copy[key] = Copy(value) end
		end
		out[id] = copy
	end
	return out
end
Profiles.BaseSettings = BaseSettings

-- Full settings as a profile stores them: what differs from the base's defaults, copied (SettingsText.Diff keeps references).
local function DiffOf(settings, base)
	return Copy(ns.SettingsText.Diff(settings or {}, Base(base), true))
end
Profiles.DiffOf = DiffOf

-- A stored profile's settings in full: its base's defaults with its own settings on top, travelling keys only. A
-- difference (ver set) is carried from the version that wrote it first; a full copy from before (no ver) is laid on
-- as it is, the way Apply and FillMissingSettings always did. A new table each time.
local function Expand(profile)
	local base = Base(profile.base)
	local out = BaseSettings(base)
	local modules = type(profile.modules) == "table" and profile.modules or {}
	if profile.ver ~= nil and ns.Migrations then modules = ns.Migrations.ApplyDiff(modules, base, profile.ver) end
	for id, settings in pairs(modules) do
		local def = type(id) == "string" and ns.modules[id] or nil
		if def and type(settings) == "table" then
			local t = out[id] or {}
			out[id] = t
			for key, value in pairs(settings) do
				if Travels(def, key) then t[key] = Copy(value) end
			end
		end
	end
	return out
end

-- The settings a profile has stored, in full (the active one's too: what its last write-back kept).
function Profiles.Expand(name)
	local profile = type(name) == "table" and name or Profiles.Get(name)
	return profile and Expand(profile) or {}
end

-- The order a hash walks a table's keys in: by type, then value.
local function KeyOrder(a, b)
	local ta, tb = type(a), type(b)
	if ta ~= tb then return ta < tb end
	if ta == "number" or ta == "string" then return a < b end
	return tostring(a) < tostring(b)
end

-- 32-bit FNV-1a over text, continuing from h. 16777619 = 2^24 + 403: both products stay exact in a double.
local function Fnv(h, text)
	local bxor = bit and bit.bxor
	for i = 1, #text do
		local byte = text:byte(i)
		if bxor then h = bxor(h, byte) % 4294967296 else h = (h + byte) % 4294967296 end
		h = ((h * 16777216) % 4294967296 + h * 403) % 4294967296
	end
	return h
end

local function HashValue(h, value, depth)
	local kind = type(value)
	if kind ~= "table" then return Fnv(h, kind:sub(1, 1) .. tostring(value) .. ";") end
	if depth > 8 then return Fnv(h, "{...}") end
	local keys = {}
	for k in pairs(value) do keys[#keys + 1] = k end
	table.sort(keys, KeyOrder)
	h = Fnv(h, "{")
	for _, k in ipairs(keys) do
		h = HashValue(h, k, depth + 1)
		h = HashValue(h, value[k], depth + 1)
	end
	return Fnv(h, "}")
end

-- A value's hash as eight hex digits. Keys are walked sorted, so two equal tables hash the same however they were
-- built (a serializer's bytes follow the table's own order, which equal tables need not share).
function Profiles.Hash(value)
	return ("%08x"):format(HashValue(2166136261, value, 0))
end

function Profiles.Active()
	local db = DB()
	return db and db.liveProfile
end

function Profiles.Get(name)
	local db = DB()
	local profiles = db and db.profiles
	local profile = type(name) == "string" and profiles and profiles[name]
	return type(profile) == "table" and profile or nil
end

function Profiles.Exists(name) return Profiles.Get(name) ~= nil end

-- The profile's base; for the active one the live setup choice.
function Profiles.BaseOf(name)
	if name ~= nil and name == Profiles.Active() then return LiveBase() end
	local profile = Profiles.Get(name)
	return profile and Base(profile.base) or "neutral"
end

-- A profile's settings in full: the live ones for the active profile (its stored difference is written back only on a
-- switch and at logout), the stored ones expanded otherwise. A new table: read only all the same.
function Profiles.Settings(name)
	if name ~= nil and name == Profiles.Active() then return Snapshot() end
	local profile = Profiles.Get(name)
	return profile and Expand(profile) or {}
end

-- Names in the order they were made (then by name).
function Profiles.Names()
	local out = {}
	for name, profile in pairs(DB() and DB().profiles or {}) do
		if type(name) == "string" and type(profile) == "table" then out[#out + 1] = name end -- a restore's too (0.99.18: a row of its own)
	end
	table.sort(out, function(a, b)
		local ma, mb = tonumber(DB().profiles[a].made) or 0, tonumber(DB().profiles[b].made) or 0
		if ma ~= mb then return ma < mb end
		return a < b
	end)
	return out
end

function Profiles.Count()
	return #Profiles.Names()
end

-- The characters on a profile (Name-Realm keys), sorted.
function Profiles.CharactersOf(name)
	local out = {}
	for key, profile in pairs(DB() and DB().profileOf or {}) do
		if profile == name and type(key) == "string" then out[#out + 1] = key end
	end
	table.sort(out)
	return out
end

-- A character key as it is shown: the realm left out when it is this character's own.
function Profiles.CharacterLabel(key)
	if type(key) ~= "string" then return "" end
	local realm = ns.RealmName()
	if type(realm) == "string" and realm ~= "" and #key > #realm + 1 and key:sub(-(#realm + 1)) == "-" .. realm then
		return key:sub(1, #key - #realm - 1)
	end
	local name, other = key:match("^(.-)%-([^%-]+)$")
	if name and other then return ("%s (%s)"):format(name, other) end
	return key
end

function Profiles.ClassOf(key)
	local classes = DB() and DB().charClass
	local class = type(classes) == "table" and classes[key] or nil
	return type(class) == "string" and class or nil
end

-- This character's profile (the one in use) and the profile new characters get.
function Profiles.Mine()
	return Profiles.Active()
end
function Profiles.NewCharacters()
	return DB() and DB().newCharProfile
end

-- A name not in use: the name itself, else "Name 2", "Name 3"... (cut so the number fits).
-- Names no profile may take: what the Profiles list shows apart from the profiles (Original.lua).
Profiles.RESERVED = { ["Original UI"] = true }

function Profiles.UniqueName(name, except)
	name = Profiles.CleanName(name) or "Profile"
	local function Free(candidate) return not Profiles.RESERVED[candidate] and (candidate == except or not Profiles.Exists(candidate)) end
	if Free(name) then return name end
	for i = 2, 999 do
		local suffix = " " .. i
		local candidate = Cut(name, NAME_MAX - #suffix):gsub("%s+$", "") .. suffix
		if Free(candidate) then return candidate end
	end
	return Cut(name, NAME_MAX - 12) .. " " .. tostring(time and time() or 0)
end

--------------------------------------------------------------------------------
-- Storage upkeep, migration, login
--------------------------------------------------------------------------------

-- settings: in full (a snapshot, a base's defaults, a copy); stored as their difference from the base.
local function NewProfile(base, settings)
	local now = time and time() or 0
	base = Base(base)
	return { base = base, modules = DiffOf(settings, base), ver = ns.VERSION, made = now, changed = now }
end

-- The stored structure made whole after whatever a SavedVariables file holds: bad entries dropped, every pointer at
-- a profile that exists. The live settings always belong to some profile, so nothing the player set is lost.
function Profiles.Repair()
	local db = DB()
	if type(db.profiles) ~= "table" then db.profiles = {} end
	for name, profile in pairs(db.profiles) do
		if type(name) ~= "string" or type(profile) ~= "table" then
			db.profiles[name] = nil
		else
			if type(profile.modules) ~= "table" then profile.modules = {} end
			if profile.ver ~= nil and not VersionParts(profile.ver) then profile.ver = nil end -- read as a full copy
			profile.base = Base(profile.base)
			if type(profile.made) ~= "number" then profile.made = 0 end
			if type(profile.changed) ~= "number" then profile.changed = profile.made end
		end
	end
	-- A profile made under a name that is reserved now (0.80: "Original UI") moves to a free one, pointers with it.
	for reserved in pairs(Profiles.RESERVED) do
		if db.profiles[reserved] then
			local free = Profiles.UniqueName(reserved)
			db.profiles[free], db.profiles[reserved] = db.profiles[reserved], nil
			for key, name in pairs(type(db.profileOf) == "table" and db.profileOf or {}) do if name == reserved then db.profileOf[key] = free end end
			if db.newCharProfile == reserved then db.newCharProfile = free end
			if db.liveProfile == reserved then db.liveProfile = free end
		end
	end
	if not Profiles.Exists(db.liveProfile) then
		local name = Profiles.UniqueName(DEFAULT_NAME)
		db.profiles[name] = NewProfile(LiveBase(), Snapshot())
		db.liveProfile = name
	end
	if not Profiles.Exists(db.newCharProfile) then db.newCharProfile = db.liveProfile end
	if type(db.profileOf) ~= "table" then db.profileOf = {} end
	for key, name in pairs(db.profileOf) do
		if type(key) ~= "string" or not Profiles.Exists(name) then db.profileOf[key] = nil end
	end
	if type(db.charClass) ~= "table" then db.charClass = {} end
	-- The live copy of the base: never nil once profiles exist (a nil would let the pre-0.74 guess flip it). A value that
	-- is there is the live truth (the setup may have run after the last write-back).
	local base = Base(db.profiles[db.liveProfile].base)
	if db.setupChoice == nil then db.setupChoice = ns.ChoiceOfBase(base) end
	-- "The basics" (before 0.80) is Quality of life now.
	if db.setupChoice == "basics" then db.setupChoice = "qol" end
end

-- Once (ADDON_LOADED, Core.lua, after the settings are filled): profile "Default" = today's settings with the setup
-- choice as its base (nil = neutral); every character known (set up before) uses it, and so do new ones.
function Profiles.Migrate()
	local db = DB()
	if type(db) ~= "table" or type(db.modules) ~= "table" then return end
	if type(db.profiles) ~= "table" then
		local base = LiveBase()
		db.profiles = { [DEFAULT_NAME] = NewProfile(base, Snapshot()) }
		db.liveProfile = DEFAULT_NAME
		db.newCharProfile = DEFAULT_NAME
		db.profileOf = db.profileOf or {}
		local launchers = db.modules.launchers
		for key in pairs(type(launchers) == "table" and type(launchers.setupDone) == "table" and launchers.setupDone or {}) do
			if type(key) == "string" then db.profileOf[key] = DEFAULT_NAME end
		end
	end
	Profiles.Repair()
	-- 0.87.24: a ready "QoL" profile, Quality of life's settings, once per account (deleted, it stays deleted). It carries
	-- no layout or bars: loading it changes SpookieUI's settings only.
	if not db.qolProfileMade and Profiles.Count() < MAX_PROFILES then
		db.profiles[Profiles.UniqueName("QoL")] = NewProfile("qol", BaseSettings("qol"))
		db.qolProfileMade = true
	end
end

-- A full copy (no ver) as its difference from its base, written by this version; its kept shared UI as a hash.
function Profiles.ToDiff(profile)
	if type(profile) ~= "table" then return end
	if type(profile.modules) ~= "table" then profile.modules = {} end
	profile.base = Base(profile.base)
	profile.modules, profile.ver = DiffOf(Expand(profile), profile.base), ns.VERSION
	if profile.uiShared ~= nil then
		if profile.uiSharedHash == nil then profile.uiSharedHash = Profiles.Hash(profile.uiShared) end
		profile.uiShared = nil
	end
end

-- ADDON_LOADED (Core.lua), after Migrations.RunAtLoad brought the full copies up to date: every profile still a full
-- copy becomes its difference. Returns the number converted. The full copies the first run (0.90.0) kept under
-- SpookieUIDB.profilesBackup090 for 14 days or until 0.91.0 are dropped: that time is up (workarounds audit
-- 2026-10-18).
function Profiles.StoreAsDiffs()
	local db = DB()
	if type(db) ~= "table" or type(db.profiles) ~= "table" then return 0 end
	db.migrations = db.migrations or {}
	db.migrations.profileDiffs = true
	db.profilesBackup090 = nil
	local count = 0
	for name, profile in pairs(db.profiles) do
		if type(name) == "string" and type(profile) == "table" and profile.ver == nil then
			Profiles.ToDiff(profile)
			count = count + 1
		end
	end
	return count
end

-- The live settings back into the active profile (its base from the live setup choice), stored as their difference
-- from that base. changed moves only when something did change.
function Profiles.WriteBack()
	local db = DB()
	local profile = db and Profiles.Get(db.liveProfile)
	if not profile then return end
	local snapshot = Snapshot()
	if not Same(snapshot, Expand(profile)) then
		profile.changed = time and time() or profile.changed
		profile.pristine = nil
	end
	local base = LiveBase()
	if profile.base ~= base then
		profile.base = base
		profile.changed = time and time() or profile.changed
	end
	profile.modules, profile.ver = DiffOf(snapshot, base), ns.VERSION
end

-- The live table becomes this profile: its non-record keys cleared and the profile's written in place (the same
-- tables: modules keep their references), the setup choice follows its base, missing keys from that base.
local function Apply(name)
	local db = DB()
	local profile = Profiles.Get(name)
	if not profile then return false end
	local expanded = Expand(profile) -- its base's defaults and its own settings, every value a copy
	for id, settings in pairs(db.modules) do
		local def = type(id) == "string" and ns.modules[id] or nil
		if def and type(settings) == "table" then
			for key in pairs(settings) do
				if Travels(def, key) then settings[key] = nil end
			end
		end
	end
	for id, settings in pairs(expanded) do
		if type(db.modules[id]) ~= "table" then db.modules[id] = {} end
		local live = db.modules[id]
		for key, value in pairs(settings) do live[key] = value end -- Expand copied every value
	end
	db.setupChoice = ns.ChoiceOfBase(Base(profile.base))
	db.liveProfile = name
	ns.FillMissingSettings()
	return true
end

-- Options that cannot re-apply live: marked reload = true in their page schema (until 0.80.0 this searched the tip
-- for "reload", which also caught tips that only mention a reload - Training's "Updating reloads the interface").
-- docs/check-options.js fails an option whose tip says it takes a reload without the mark.
local reloadOptions
local function ReloadOptions()
	if reloadOptions then return reloadOptions end
	reloadOptions = {}
	for _, id in ipairs(ns.moduleOrder) do
		local def = ns.modules[id]
		local spec = def.page
		if spec then
			for _, tab in ipairs(spec.tabs or { { sections = spec.sections or {} } }) do
				for _, section in ipairs(tab.sections or {}) do
					for _, option in ipairs(section.options or {}) do
						for _, member in ipairs({ option, unpack(option.with or {}) }) do
							if member.key and member.reload == true then
								reloadOptions[#reloadOptions + 1] = { id = member.module or id, key = member.key, label = member.label, page = def.title }
							end
						end
					end
				end
			end
		end
	end
	return reloadOptions
end
Profiles.ReloadOptions = ReloadOptions

local function ReloadValues()
	local out = {}
	for index, option in ipairs(ReloadOptions()) do
		local settings = DB().modules[option.id]
		out[index] = type(settings) == "table" and Copy(settings[option.key]) or nil
	end
	return out
end

-- After the last switch: the options it changed that take effect after a reload ({ "At most (Buffs and debuffs)" }).
Profiles.reloadNeeded = {}

local queued -- the profile a switch in combat waits to put in place
local owned = false   -- the live settings are this character's profile (resolved at login, or picked by the player)
local pickedUnknown   -- a profile the player switched to before the client knew this character's name
local regen = CreateFrame("Frame")
regen:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	local name = queued
	queued = nil
	if name and Profiles.Exists(name) then Profiles.Switch(name) else Notify() end
end)

function Profiles.Queued() return queued end

-- This character to that profile, the settings in place at once. In combat it waits for the fight's end.
-- Returns true (switched), "queued", or false and why.
function Profiles.Switch(name)
	if not Profiles.Exists(name) then return false, "unknown" end
	if InCombatLockdown() then
		queued = name
		regen:RegisterEvent("PLAYER_REGEN_ENABLED")
		Notify()
		return "queued"
	end
	-- The shared move mode first: its session's places belong to the profile being left (Revert must not reach into
	-- the next one) and its boxes would stand where the old places were.
	if ns.MoveMode and ns.MoveMode.IsActive and ns.MoveMode.IsActive() then ns.MoveMode.End("done") end
	local before = ReloadValues()
	-- Written back only when the live settings are this character's profile's: while its name is not known yet they
	-- are the last character's, and what is changed meanwhile must not land in someone else's profile.
	if owned then Profiles.WriteBack() end
	if PlayerKnown() then
		DB().profileOf[ns.CharacterKey()] = name
	else
		pickedUnknown = name -- the player's own choice before the name came: it wins when it does
	end
	Apply(name)
	owned = true
	for _, id in ipairs(ns.moduleOrder) do ns.RefreshModule(id) end
	local after, needed = ReloadValues(), {}
	for index, option in ipairs(ReloadOptions()) do
		if not Same(before[index], after[index]) then needed[#needed + 1] = ("%s (%s)"):format(option.label or option.key, option.page or option.id) end
	end
	Profiles.reloadNeeded = needed
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	-- Audit 2026-11-29: only the Profiles page drew `needed`; a switch from the setup's Import, a late character name or
	-- the end of a fight left reload-only options on their old values with no word. Now the options window's Reload
	-- lights when it is open, else the one-click reload notice asks.
	if #needed > 0 and not InCombatLockdown() then
		local text = "Profile loaded. Takes a reload: " .. table.concat(needed, ", ")
		local win = ns.Panel and ns.Panel.Window and ns.Panel.Window()
		if win and win:IsShown() and ns.Panel.AskReload then
			ns.Panel.AskReload(text)
		elseif ns.Setup and ns.Setup.Notice and ns.Setup.AskReload then
			ns.Setup.AskReload(text)
		end
	end
	Notify()
	return true
end
Profiles.Use = Profiles.Switch

function Profiles.IsPristine(name)
	local profile = Profiles.Get(name)
	return profile ~= nil and profile.pristine == true
end

-- The rest of the UI into the profile (default: the one in use), read from the game. Only while the live settings are
-- this character's profile. A pristine profile whose layout, bars shown or keys changed is an ordinary one from now.
local function Current()
	local ok, pkg = pcall(ns.Package.Snapshot, "all")
	if not ok or type(pkg) ~= "table" then return nil end
	-- The layout as Edit Mode had it: at PLAYER_LOGOUT it reads as the Modern preset (UI/Setup.lua).
	if ns.Setup and ns.Setup.liveEditMode then pkg.editMode = ns.Setup.liveEditMode end
	return pkg
end

-- What a follower takes from its main: the per-character parts and the game settings.
local function Shared(ui)
	if type(ui) ~= "table" then return nil end
	return { editMode = ui.editMode, showBars = ui.showBars, chatSizes = ui.chatSizes, bindings = ui.bindings, cvars = ui.cvars }
end

-- What a follower can be seen to change itself: the layout it uses (by name: account layouts are shared, an edit to
-- one reaches every character), the bars shown, the chat sizes and per-character keys (account-wide keys are shared).
local function Own(ui)
	if type(ui) ~= "table" then return nil end
	local em = ui.editMode
	return { layout = type(em) == "table" and (em.preset or em.name) or nil, showBars = ui.showBars, chatSizes = ui.chatSizes,
		keys = type(ui.bindings) == "table" and ui.bindings.set == 2 and ui.bindings.keys or nil }
end

local function Follows()
	local db = DB()
	if type(db.follows) ~= "table" then db.follows = {} end
	return db.follows
end

-- The character's follow record while it uses the profile it follows, else nil.
function Profiles.Following()
	local db = DB()
	local f = db and type(db.follows) == "table" and db.follows[ns.CharacterKey()]
	if type(f) == "table" and f.profile == Profiles.Active() then return f end
	return nil
end

-- The follower's parts as this session found them (read 8 s after the world loaded, Profiles.TakeSessionOwn). Only a
-- part that changed during the session is the player's: one that came in before it (a client crash lost the layout
-- the copy set, 2026-11-15 My Character) or a read that cannot be trusted is not.
local sessionOwn
local OWN_PARTS = { "layout", "showBars", "chatSizes", "keys" }
function Profiles.TakeSessionOwn()
	sessionOwn = nil
	if not (owned and Profiles.Following()) then return end
	local pkg = Current()
	if pkg then sessionOwn = Copy(Own(pkg)) end
end
function Profiles.NeedsSessionOwn() return sessionOwn == nil end

-- The follower's own changes at a logout or reload: the parts (OWN_PARTS names) that differ from what it last took
-- AND from what this session started with, or nil for none. No session read: nothing is known to be the player's. The
-- layout at PLAYER_LOGOUT reads as the Modern preset unless Edit Mode said it this session (UI/Setup.lua
-- liveEditMode): without that it is the session's.
function Profiles.OwnChanges(now)
	local f = Profiles.Following()
	if not (f and type(f.own) == "table" and type(sessionOwn) == "table" and type(now) == "table") then return nil end
	-- a session read before Edit Mode had its layouts (PLAYER_LOGIN) says no layout: then the layout is unknown too
	if not (ns.Setup and ns.Setup.liveEditMode) or sessionOwn.layout == nil then now.layout = sessionOwn.layout end
	local parts = {}
	for _, part in ipairs(OWN_PARTS) do
		if not Same(now[part], f.own[part]) and not Same(now[part], sessionOwn[part]) then parts[#parts + 1] = part end
	end
	return #parts > 0 and parts or nil
end

function Profiles.SaveUI(name)
	local db = DB()
	local profile = Profiles.Get(name or (db and db.liveProfile))
	if not (profile and owned and ns.Package) then return end
	local pkg = Current()
	if not pkg then return end
	local following = not name and Profiles.Following()
	if following then
		-- A follower never writes its main's UI. A change of its own (against what it last took) is its own profile.
		local parts = Profiles.OwnChanges(Own(pkg))
		if not parts then return end
		Profiles.Fork(true, "logout", parts)
		profile = Profiles.Get(db.liveProfile)
		if not profile or Profiles.Following() then return end
	end
	local ui = type(profile.ui) == "table" and profile.ui or {}
	if profile.pristine and not (Same(ui.editMode, pkg.editMode) and Same(ui.showBars, pkg.showBars) and Same(ui.bindings, pkg.bindings)) then
		profile.pristine = nil
		profile.changed = time and time() or profile.changed
	end
	ui.editMode, ui.showBars, ui.bindings, ui.cvars = pkg.editMode, pkg.showBars, pkg.bindings, pkg.cvars
	-- Macros: the account's are the profile's; a character's own are kept under that character (charMacros), as bar
	-- slots are per class. Until 0.99.83 one list held whoever logged out last, and a Load on another character of
	-- the profile wrote those bodies over its own same-named macros (audit 2026-11-11).
	local macros = type(pkg.macros) == "table" and pkg.macros or nil
	ui.macros = macros and { account = macros.account } or nil
	ui.charMacros = type(ui.charMacros) == "table" and ui.charMacros or {}
	if macros and macros.char then ui.charMacros[ns.CharacterKey()] = macros.char end
	ui.chatSizes = pkg.chatSizes
	ui.bars = type(ui.bars) == "table" and ui.bars or {}
	-- An empty read never replaces kept slots (2026-10-21: a save at 18:25 wrote Spookie's 57 Hunter slots over with 0,
	-- the bars not readable at that moment): an empty set only goes in where nothing was kept.
	local function Slots(set)
		local n = 0
		for _ in pairs(type(set) == "table" and (type(set.slots) == "table" and set.slots or set) or {}) do n = n + 1 end
		return n
	end
	if pkg.class and pkg.bars and (Slots(pkg.bars) > 0 or Slots(ui.bars[pkg.class]) == 0) then ui.bars[pkg.class] = pkg.bars end
	-- The Cooldown Manager per class; an unreadable one (no part) keeps what the profile had.
	ui.cdm = type(ui.cdm) == "table" and ui.cdm or {}
	if pkg.class and pkg.cdm then ui.cdm[pkg.class] = pkg.cdm end
	ui.at = time and time() or 0
	profile.ui = ui
	-- The shared parts' hash, not a second copy of them (Task 37): the stamp moves when it changes.
	local hash = Profiles.Hash(Shared(ui))
	if hash ~= profile.uiSharedHash then
		profile.uiSharedHash = hash
		profile.uiStamp = time and time() or 0
	end
	profile.uiShared = nil
end

-- The profile's UI as a package for this character (checked like any package), or nil when it keeps none yet.
function Profiles.UIPackage(name)
	local profile = Profiles.Get(name)
	local ui = profile and profile.ui
	if type(ui) ~= "table" or not ns.Package then return nil end
	local class = ns.BarSets and ns.BarSets.PlayerClass and ns.BarSets.PlayerClass()
	-- This character's own macros only (charMacros, 0.99.84). A "char" list in ui.macros is from before that: whoever
	-- logged out last, so it is left out - a character the profile has no macros of gets none written.
	local account = type(ui.macros) == "table" and ui.macros.account or nil
	local mine = type(ui.charMacros) == "table" and ui.charMacros[ns.CharacterKey()] or nil
	local macros = (account or mine) and { account = account, char = mine } or nil
	local pkg = ns.Package.Validate({ v = ns.Package.FORMAT, ver = ns.VERSION, class = class, editMode = ui.editMode,
		showBars = ui.showBars, chatSizes = ui.chatSizes, bindings = ui.bindings, macros = macros, cvars = ui.cvars,
		bars = class and type(ui.bars) == "table" and ui.bars[class] or nil,
		cdm = class and type(ui.cdm) == "table" and ui.cdm[class] or nil })
	-- A profile's layout is this account's own: the layout of that name is it, reused and made active even when it was
	-- changed since the profile last kept it. Matching the text exactly (until 0.87.25) made "test 2" on every Load of
	-- a profile whose layout had been touched (report 2026-10-11).
	return pkg
end

-- Load (0.82, the Use button and the Profile select): this character to that profile with the whole UI, inside the
-- player's click. The profile being left keeps its UI first; the settings land live (Switch), then the layout, bars
-- shown, keys, macros, game settings and this class's bar slots are written and the interface reloads once. In combat
-- the settings wait for the fight's end as before and the rest is left as it is. Returns Switch's answer.
function Profiles.Load(name)
	if not Profiles.Exists(name) then return false, "unknown" end
	if InCombatLockdown() then return Profiles.Switch(name) end
	local Package = ns.Package
	if owned and DB().liveProfile ~= name then Profiles.SaveUI() end
	Follows()[ns.CharacterKey()] = nil -- a profile picked by hand is this character's own choice
	local switched = name == Profiles.Active() or Profiles.Switch(name)
	local pkg = switched == true and Profiles.UIPackage(name) or nil
	if pkg and Package and not Package.Blocked() then
		local parts = { editMode = true, bindings = true, macros = true, cvars = true, bars = pkg.bars ~= nil, cdm = pkg.cdm ~= nil }
		Package.ApplyAndReload(pkg, parts, "restore", Profiles.IsPristine(name) and "Original UI" or Profiles.SafeName(name))
	end
	return switched
end

-- Restoring Original UI (Original.lua): its settings and UI as this character's profile, put in place. Not a copy until
-- it changes: named after the character but listed as Original UI while pristine, and the pristine one there is
-- reused, so restoring again makes no second profile. Returns the name, or nil and why.
-- mixed: a restore with parts left as they are (Original.RestoreGroups): a profile of its own, never "pristine".
function Profiles.FromOriginal(settings, pkg, mixed)
	local db = DB()
	local reuse
	-- an unchanged restore's profile only this character uses (review 0.99.18: an alt's restore wrote over its main's)
	for name, profile in pairs(db.profiles) do
		if not mixed and type(profile) == "table" and profile.pristine and #Profiles.SharedWith(name) == 0 then reuse = name break end
	end
	if not reuse and Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	local name = reuse or Profiles.UIName(true) -- "<Character>'s old UI"
	local modules = BaseSettings(settings.base)
	for id, changed in pairs(type(settings.modules) == "table" and settings.modules or {}) do
		if ns.modules[id] and type(changed) == "table" then
			modules[id] = modules[id] or {}
			for key, value in pairs(changed) do
				if not IsRecord(key) then modules[id][key] = Copy(value) end
			end
		end
	end
	local profile = NewProfile(settings.base, modules)
	if reuse then profile.made = db.profiles[reuse].made end
	profile.pristine, profile.origin = not mixed or nil, mixed and "Original UI, in part" or "Original UI"
	-- the restored character's own macros under its key (Original.lua keeps them per character), see Profiles.SaveUI
	local macros = type(pkg.macros) == "table" and pkg.macros or nil
	profile.ui = { editMode = pkg.editMode, showBars = pkg.showBars, chatSizes = pkg.chatSizes, bindings = pkg.bindings,
		macros = macros and { account = macros.account } or nil,
		charMacros = macros and macros.char and { [ns.CharacterKey()] = macros.char } or {},
		cvars = pkg.cvars, bars = pkg.class and pkg.bars and { [pkg.class] = pkg.bars } or {},
		cdm = pkg.class and pkg.cdm and { [pkg.class] = pkg.cdm } or {}, at = time and time() or 0 }
	db.profiles[name] = profile
	if reuse and reuse == Profiles.Active() then
		-- In use already: a switch would write the live settings over the restored ones first.
		Apply(name)
		for _, id in ipairs(ns.moduleOrder) do ns.RefreshModule(id) end
		if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	elseif Profiles.Switch(name) ~= true then
		return name
	end
	-- The live settings as written back from now on (filled defaults included): only a real change ends pristine.
	profile.modules, profile.ver = DiffOf(Snapshot(), profile.base), ns.VERSION
	Notify()
	return name
end

-- Copy a character (UI/Setup.lua): this character to the source character's profile, following it. Returns true when
-- it switched.
function Profiles.Follow(fromKey, fromName, pkg)
	local db = DB()
	local name = type(db.profileOf) == "table" and db.profileOf[fromKey]
	if not Profiles.Exists(name) then return false end
	if name ~= Profiles.Active() and Profiles.Switch(name) ~= true then return false end
	local profile = Profiles.Get(name)
	-- base: the main's profile UI as it is now, not the copied package. The package (read at the main's logout) and
	-- the profile's UI are captured at different moments, so basing on the package offered an update right after the
	-- copy (report 2026-10-10). own: read at the next login, once the layout the copy wrote is in place.
	Follows()[ns.CharacterKey()] = { profile = name, from = fromKey, name = fromName, base = Copy(Own(profile.ui or pkg)), own = nil }
	Notify()
	return true
end

-- A profile the addon makes for this character (the user, 2026-10-23: no bare "Spookie 2"): "<Character>'s UI" (old:
-- "<Character>'s old UI", a restore's), taken: with the day ("Tobi's UI, 23 Oct"), then the time; never a bare number
-- unless all of those are taken.
function Profiles.UIName(old)
	local who = ns.PlayerName and ns.PlayerName() or "Your"
	local name = Profiles.CleanName(Cut(who, 24) .. (old and "'s old UI" or "'s UI")) or "Profile"
	local function Free(candidate) return not Profiles.RESERVED[candidate] and not Profiles.Exists(candidate) end
	if Free(name) then return name end
	local day = date and tostring(date("%d %b")):gsub("^0", "") or nil
	local function Named(suffix) return Profiles.CleanName(Cut(name, NAME_MAX - #suffix) .. suffix) end
	if day and Free(Named(", " .. day)) then return Named(", " .. day) end
	local at = date and date("%H:%M") or nil
	if day and at and Free(Named(", " .. day .. " " .. at)) then return Named(", " .. day .. " " .. at) end
	return Profiles.UniqueName(name)
end

-- Where a profile came from, for the list (UI/ProfilesPage.lua): profile.origin, a short phrase ("Setup, from
-- Default", "Imported", "Copy of Raid night", "Original UI"); older profiles have none.
function Profiles.Origin(name)
	local profile = Profiles.Get(name)
	return profile and type(profile.origin) == "string" and profile.origin or nil
end

-- This character on a profile of its own named after it: a copy of the profile in use (the live settings, its UI).
-- The profile it leaves is not written. origin: the list's "from" phrase. Returns the name, or nil when there is no room.
local function OwnCopy(origin)
	local db, me = DB(), ns.CharacterKey()
	local from = db.liveProfile
	if Profiles.Count() >= MAX_PROFILES then return nil end
	local name = Profiles.UIName()
	local copy = NewProfile(Profiles.BaseOf(from), Snapshot())
	copy.ui = Copy(Profiles.Get(from).ui)
	-- Only this character's own macros come along (charMacros, 0.99.84): the other characters' entries would be
	-- frozen as they were today and written back over their macros if they ever loaded this copy.
	if type(copy.ui) == "table" and type(copy.ui.charMacros) == "table" then
		copy.ui.charMacros = { [me] = copy.ui.charMacros[me] }
	end
	copy.origin = origin or ("Copy of " .. Profiles.SafeName(from))
	db.profiles[name] = copy
	db.profileOf[me] = name
	db.liveProfile = name -- the live settings already are this profile's
	Notify()
	return name
end

-- The other characters on a profile (Name-Realm keys, sorted): followers too, they are on it in profileOf.
function Profiles.SharedWith(name)
	local out, me = {}, ns.CharacterKey()
	for _, key in ipairs(Profiles.CharactersOf(name)) do
		if key ~= me then out[#out + 1] = key end
	end
	return out
end

-- The setup (UI/Setup.lua) is about to reset this character's settings. On a profile another character uses too
-- (2026-10-21: an alt's re-run on the shared "Default" reset its main's class colours) this character first gets a
-- copy of its own, so the reset lands there and the shared profile keeps exactly what it had (the live settings
-- written back first, as a logout would). Returns the new profile's name and the shared one's, or nil (not shared, the
-- live settings not this character's yet, or no room).
function Profiles.OwnIfShared()
	local db = DB()
	local from = db and db.liveProfile
	if not (owned and Profiles.Exists(from)) or #Profiles.SharedWith(from) == 0 then return nil end
	return Profiles.OwnForSetup()
end

-- A setup run on a profile that holds the player's work (a re-run, or a profile other characters use): the settings
-- land in a new profile of this character's own ("<Character>'s UI", from "Setup, from <the profile>") and the profile
-- in use stays exactly as it was (the live settings written back first, as a logout would) - no "Before setup" copy
-- since 0.99.18. A profile a setup run made less than SETUP_REUSE ago and still in use is the run's own: written
-- over, not one more (a few tries in a row). Returns the new name and the one left, or nil (nothing to keep apart,
-- or no room).
local SETUP_REUSE = 10 * 60
Profiles.SETUP_REUSE = SETUP_REUSE
function Profiles.OwnForSetup()
	local db = DB()
	local from = db and db.liveProfile
	if not (owned and Profiles.Exists(from)) then return nil end
	local profile = Profiles.Get(from)
	local now = time and time() or 0
	if profile.setupMade and now - profile.setupMade < SETUP_REUSE and #Profiles.SharedWith(from) == 0 then return nil end
	Profiles.WriteBack()
	-- its UI as it is now too, so the profile left is the way back (review 0.99.18: layout and keys from the last logout)
	-- guarded: a failure goes on to the copy as before, but is reported with its stack (audit 2026-11-20 H4)
	if Profiles.SaveUI then ns.GuardCall("profiles", Profiles.SaveUI) end
	local name = OwnCopy("Setup, from " .. Profiles.SafeName(from))
	if not name then return nil end
	Profiles.Get(name).setupMade = now
	Follows()[ns.CharacterKey()] = nil -- its own profile now: it no longer follows anyone
	return name, from
end

-- The follower's first change of its own: a profile named after it, from the live settings (the change included; the
-- main's profile never got it) and the main's UI. Said once per account: now, or at this character's next login when
-- it came at logout (0.99.124: the notice keeps the character's key; until then the next login of any character said
-- it, on the main too). Only the player's own changes call it: an option set by a click in the options window or move
-- mode ("option"), a move done in move mode ("move"), its own parts changed during the session ("logout",
-- Profiles.OwnChanges). The new profile keeps why (profile.fork: cause, parts, when, the follow record it left), so a
-- wrong fork can be judged and undone (Profiles.RevertAutoForks).
function Profiles.Fork(atLogout, cause, parts)
	local f = Profiles.Following()
	if not f then return nil end
	local db, me = DB(), ns.CharacterKey()
	local from = f.profile
	Follows()[me] = nil
	local name = OwnCopy("From " .. Profiles.SafeName(from))
	if not name then return nil end -- no room: it stays on the shared profile, no longer following
	Profiles.Get(name).fork = { cause = cause or (atLogout and "logout" or "option"), parts = Copy(parts), at = time and time() or 0,
		ver = ns.VERSION, char = me, follow = Copy(f) }
	if not db.forkNoticeSeen then
		db.forkNoticeSeen = true
		local text = ("Copied from %s. Changes here no longer reach %s."):format(Profiles.SafeName(from), tostring(f.name or "the other character"))
		if atLogout then db.forkNotice = { name = name, text = text, char = me } else Profiles.Say(name, text) end
	end
	return name
end

-- A fork said at logout belongs to the character it was made on: its key (0.99.124), or for an older notice the
-- character whose profile it names.
local function NoticeIsMine(notice)
	local me = ns.CharacterKey()
	if notice.char ~= nil then return notice.char == me end
	local db = DB()
	return type(db.profileOf) == "table" and db.profileOf[me] == notice.name
end
Profiles.NoticeIsMine = NoticeIsMine

-- 0.99.124, once per account (ADDON_LOADED, Core.lua, before this character's profile is put in place): a follower
-- forked by a logout's own read alone, not by the player, follows its main again. 2026-11-15: My Character (Copy a
-- character of My Character at 14:02) logged out at 14:23 after a client crash, 56 s in game with no click but the
-- logout; its Edit Mode layout read as the Modern preset against Dog's saved "SpookieUI" layout, and that one
-- difference made "My Character's UI" (the notice then showed on Dog). A fork is undone only when all of these hold:
-- made by a version before this one (no profile.fork) since 0.99.118 shipped (AUTO_FORK_SINCE), never changed since
-- (changed = made), named "From <a profile that exists>", used by exactly one character that follows no one and
-- still under the name Fork gave it (ForkName: not renamed), not the new characters' profile, made at a logout (its UI kept the same second it was made) or its settings still exactly the main's, and its
-- kept UI differs from the main's in the layout alone, read as one of Blizzard's presets where the main has a saved
-- layout. The main: the character another follower of that profile follows, else the one of its characters whose UI
-- was kept last. The character goes back on the main's profile with a follow record whose base is that read layout, so its
-- next login offers the main's layout again (one click, one reload). Returns the number undone.
Profiles.AUTO_FORK_SINCE = 1794719589 -- 0.99.118's commit, 2026-11-15 06:13 CET

-- A name Fork (OwnCopy, Profiles.UIName) gives the character key's player: "<Name>'s UI", with ", <day>",
-- ", <day> <hh:mm>" or " <n>" after it.
local function ForkName(name, key)
	local who = type(key) == "string" and key:match("^(.-)%-") or nil
	local base = who and Profiles.CleanName(Cut(who, 24) .. "'s UI")
	if not (base and type(name) == "string") then return false end
	if name == base then return true end
	if name:sub(1, #base) ~= base then return false end
	local rest = name:sub(#base + 1)
	return rest:match("^, %d+ %a+$") ~= nil or rest:match("^, %d+ %a+ %d%d:%d%d$") ~= nil or rest:match("^ %d+$") ~= nil
end
function Profiles.RevertAutoForks()
	local db = DB()
	if type(db) ~= "table" or type(db.profiles) ~= "table" or type(db.profileOf) ~= "table" then return 0 end
	db.migrations = db.migrations or {}
	if db.migrations.autoForks124 then return 0 end
	db.migrations.autoForks124 = true
	local found = {}
	for name, profile in pairs(db.profiles) do
		local from = type(profile) == "table" and type(profile.origin) == "string" and profile.origin:match("^From (.+)$")
		local source = from and from ~= name and Profiles.Get(from)
		if source and profile.fork == nil and type(profile.made) == "number" and profile.made >= Profiles.AUTO_FORK_SINCE
			and profile.changed == profile.made and db.newCharProfile ~= name and type(profile.ui) == "table" and type(source.ui) == "table" then
			found[#found + 1] = { name = name, from = from, profile = profile, source = source }
		end
	end
	table.sort(found, function(a, b) return a.name < b.name end)
	local undone = {}
	for _, c in ipairs(found) do
		local users, mains = {}, {}
		for key, used in pairs(db.profileOf) do
			if used == c.name then users[#users + 1] = key end
			if used == c.from and not (type(db.follows) == "table" and db.follows[key]) then mains[#mains + 1] = key end
		end
		table.sort(mains)
		local mine, theirs = Own(c.profile.ui), Own(c.source.ui)
		local layoutOnly = mine and theirs and type(mine.layout) == "number" and type(theirs.layout) == "string"
			and Same(mine.showBars, theirs.showBars) and Same(mine.chatSizes, theirs.chatSizes) and Same(mine.keys, theirs.keys)
		local atLogout = c.profile.ui.at == c.profile.made or Same(Expand(c.profile), Expand(c.source))
		-- the one character on it: not following anyone, and the profile still under the name Fork gave it (a profile
		-- the player renamed is theirs; a rename leaves changed alone)
		local key = #users == 1 and users[1] or nil
		local claimed = not key or (type(db.follows) == "table" and db.follows[key] ~= nil) or not ForkName(c.name, key)
		if not claimed and #mains >= 1 and layoutOnly and atLogout then
			-- the main: the one another follower of the profile follows; else the one whose UI was kept last (Copy a
			-- character copies a kept UI)
			local main, mainName
			local followers = type(db.follows) == "table" and db.follows or {}
			local byFollower = {}
			for other, f in pairs(followers) do
				if type(f) == "table" and f.profile == c.from and db.profileOf[other] == c.from and type(f.from) == "string" and db.profileOf[f.from] == c.from then
					byFollower[#byFollower + 1] = f
				end
			end
			table.sort(byFollower, function(a, b) return a.from < b.from end)
			if byFollower[1] then main, mainName = byFollower[1].from, byFollower[1].name end
			local kept = type(db.characterUI) == "table" and db.characterUI or {}
			if not main then
				main = mains[1]
				for _, other in ipairs(mains) do
					local a, b = type(kept[other]) == "table" and tonumber(kept[other].at) or 0, type(kept[main]) == "table" and tonumber(kept[main].at) or 0
					if a > b then main = other end
				end
			end
			if type(mainName) ~= "string" then
				mainName = type(kept[main]) == "table" and type(kept[main].name) == "string" and kept[main].name or main:match("^(.-)%-") or main
			end
			if db.liveProfile == c.name then Apply(c.from) end -- the live settings were the fork's: the main's in their place
			db.profileOf[key] = c.from
			Follows()[key] = { profile = c.from, from = main, name = mainName, base = Copy(mine), own = nil }
			db.profiles[c.name] = nil
			-- its notice never shown: the once-per-account notice is still to come for a real fork
			if type(db.forkNotice) == "table" and db.forkNotice.name == c.name then db.forkNotice, db.forkNoticeSeen = nil, nil end
			undone[#undone + 1] = { char = key, profile = c.name, from = c.from, at = time and time() or 0 }
		end
	end
	if #undone > 0 then db.migrations.autoForks124 = undone end
	return #undone
end

function Profiles.Say(name, text)
	if ns.Setup and ns.Setup.Notice then ns.Setup.Notice({ title = ("%s has its own profile"):format(Profiles.SafeName(name)), text = text }) end
end

-- After login: the follow record's own state read once, the main's later changes offered (one click, one reload), a
-- fork said at logout said now.
function Profiles.CheckFollowing()
	local db = DB()
	if not owned or InCombatLockdown() then return end
	if type(db.forkNotice) == "table" then
		local notice = db.forkNotice
		if not Profiles.Exists(notice.name) then
			db.forkNotice = nil -- its profile is gone (deleted, or the fork undone): nothing to say
		elseif NoticeIsMine(notice) then
			db.forkNotice = nil
			Profiles.Say(notice.name, notice.text)
			return
		end
	end
	local f = Profiles.Following()
	if not f then return end
	local profile = Profiles.Get(f.profile)
	if f.own == nil then
		local pkg = Current()
		if pkg then f.own = Copy(Own(pkg)) end
	end
	local target = profile and Own(profile.ui)
	if not target then return end
	if f.base == nil then f.base = Copy(target) return end
	if Same(target, f.base) then return end
	if not (ns.Setup and ns.Setup.Notice) then return end
	ns.Setup.Notice({
		title = ("%s changed their UI"):format(tostring(f.name or "Your main")),
		text = "Copy the changes here too? Reloads once.",
		button = "Copy", other = "Not now",
		onButton = function()
			local now = Profiles.Following()
			local pkg = now and Profiles.UIPackage(now.profile)
			if not pkg or (ns.Package and ns.Package.Blocked()) then return end
			now.base, now.own = Copy(Own(Profiles.Get(now.profile).ui)), nil
			ns.Package.ApplyAndReload(pkg, { editMode = true, bindings = true, cvars = true }, "restore", tostring(now.name or "Main") .. "'s UI")
		end,
	})
end

-- The player's own edits while following: a click in the options window or move mode (the click's handler runs inside
-- Profiles.ByPlayer: an option's control, a reset, a tab's Reset, Class colours' Apply), a move done in move mode.
-- Every other write - migrations, a default change, setup and split code, a CVar backup, the New for you card, map
-- settings - runs outside it and never forks (until 0.99.124 any write with the options window open did, and a move
-- mode Done compared the whole settings). The outermost ByPlayer of a follower takes the settings before the handler
-- and forks when they differ after it, whichever way it wrote them (ns.SetOption, ns.ResetOption, ns.ResetModule, an
-- option's setter writing its table). An error in the handler goes to ns.HandleError with its stack (BugSack keeps
-- the traceback) and the call returns nothing.
local playerEdit = 0
local function Traced(err)
	local stack = debugstack and debugstack(2) or debug.traceback("", 2)
	ns.HandleError(tostring(err) .. "\n" .. tostring(stack))
	return err
end
local function SettingsChanged(before, after)
	local parts = {}
	for id, keys in pairs(after) do
		local old = before[id] or {}
		for key, value in pairs(keys) do if not Same(value, old[key]) then parts[#parts + 1] = id .. "." .. tostring(key) end end
		for key in pairs(old) do if keys[key] == nil then parts[#parts + 1] = id .. "." .. tostring(key) end end
	end
	for id, keys in pairs(before) do
		if after[id] == nil then for key in pairs(keys) do parts[#parts + 1] = id .. "." .. tostring(key) end end
	end
	table.sort(parts)
	return parts
end
local function Finish(before, ok, ...)
	playerEdit = playerEdit - 1
	if before and owned and Profiles.Following() then
		local parts = SettingsChanged(before, Snapshot())
		if #parts > 0 then Profiles.Fork(false, "option", parts) end
	end
	if not ok then return end
	return ...
end
function Profiles.ByPlayer(fn, ...)
	playerEdit = playerEdit + 1
	local before = playerEdit == 1 and owned and Profiles.Following() and Snapshot() or nil
	return Finish(before, xpcall(fn, Traced, ...))
end
function Profiles.PlayerEditing() return playerEdit > 0 end
ns.ByPlayer = Profiles.ByPlayer

-- The positions in a settings snapshot (module.key = value), for a move mode session's own moves.
local function Positions(settings)
	local out = {}
	for id, keys in pairs(settings) do
		for key, value in pairs(keys) do
			if IsPosition(key) then out[id .. "." .. key] = value end
		end
	end
	return out
end

local hooks = CreateFrame("Frame")
hooks:RegisterEvent("PLAYER_LOGIN")
hooks:RegisterEvent("PLAYER_ENTERING_WORLD")
hooks:SetScript("OnEvent", function(self, event)
	if event == "PLAYER_ENTERING_WORLD" then
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		-- Each guarded on its own (one failing never stops the other) and reported, not swallowed (audit 2026-11-20 H4).
		C_Timer.After(8, function()
			ns.GuardCall("profiles", Profiles.TakeSessionOwn)
			ns.GuardCall("profiles", Profiles.CheckFollowing)
		end)
		return
	end
	local MoveMode = ns.MoveMode
	if MoveMode and MoveMode.End and MoveMode.Enter then
		local enterMove, endMove = MoveMode.Enter, MoveMode.End
		local atEnter
		MoveMode.Enter = function(...)
			local result = enterMove(...)
			if result ~= false and MoveMode.IsActive and MoveMode.IsActive() and atEnter == nil then atEnter = Positions(Snapshot()) end
			return result
		end
		MoveMode.End = function(reason, ...)
			local result = endMove(reason, ...)
			local before = atEnter
			atEnter = nil
			if owned and reason == "done" and before and Profiles.Following() then
				local now, moved = Positions(Snapshot()), {}
				for key, value in pairs(now) do if not Same(value, before[key]) then moved[#moved + 1] = key end end
				for key in pairs(before) do if now[key] == nil then moved[#moved + 1] = key end end
				if #moved > 0 then table.sort(moved) Profiles.Fork(false, "move", moved) end
			end
			return result
		end
	end
end)

-- fn() runs once this character's profile is in place (PLAYER_LOGIN, or later when the name came late): the combat
-- font (Modules/QoL/GameFont.lua) is written again from it before the world loads.
local resolvedListeners = {}
function Profiles.OnResolved(fn) resolvedListeners[#resolvedListeners + 1] = fn end
-- The follower's session read as soon as the profile is this character's: a name that came after the 8 s read
-- (PLAYER_ENTERING_WORLD's timer, which reads again when it can) still gets one.
Profiles.OnResolved(function() if Profiles.NeedsSessionOwn() then Profiles.TakeSessionOwn() end end)

-- A name the client did not know at PLAYER_LOGIN: tried each second for 15 s, then on every UNIT_NAME_UPDATE of the
-- player and PLAYER_ENTERING_WORLD until it comes (registered only while it has not).
local nameTries, retryQueued = 0, false
local nameWatch = CreateFrame("Frame")
nameWatch:SetScript("OnEvent", function(self, event, unit)
	if event == "UNIT_NAME_UPDATE" and unit ~= "player" then return end
	Profiles.Resolve(false)
end)

function Profiles.Resolved() return owned end

-- PLAYER_LOGIN, before any module's OnEnable (Core.lua): the character's profile, or the new characters' one for a
-- character seen the first time, put in place without a Refresh (nothing runs yet). beforeEnable = false: later, the
-- name known only now - a full switch.
function Profiles.Resolve(beforeEnable)
	local db = DB()
	if type(db) ~= "table" or type(db.profiles) ~= "table" then return false end
	if not PlayerKnown() then
		-- The live settings are someone else's until the name comes (unless the player picks a profile meanwhile).
		if not pickedUnknown then owned = false end
		if nameTries < 15 and not retryQueued then
			nameTries = nameTries + 1
			retryQueued = true
			C_Timer.After(1, function()
				retryQueued = false
				Profiles.Resolve(false)
			end)
		end
		nameWatch:RegisterEvent("UNIT_NAME_UPDATE")
		nameWatch:RegisterEvent("PLAYER_ENTERING_WORLD")
		return false
	end
	nameWatch:UnregisterAllEvents()
	nameTries = 0
	local key = ns.CharacterKey()
	local _, class = UnitClass("player")
	if type(class) == "string" then db.charClass[key] = class end
	if pickedUnknown then
		-- The player chose a profile before the name was known: that choice is this character's.
		if Profiles.Exists(pickedUnknown) then db.profileOf[key] = pickedUnknown end
		pickedUnknown = nil
	end
	local target = db.profileOf[key]
	if not Profiles.Exists(target) then
		target = Profiles.Exists(db.newCharProfile) and db.newCharProfile or db.liveProfile
		db.profileOf[key] = target
	end
	if target ~= db.liveProfile then
		if beforeEnable then
			-- Nothing has run yet: the live settings are still exactly what the last session wrote back.
			Profiles.WriteBack()
			Apply(target)
			owned = true
		else
			-- Owned once the switch has run (in combat it is queued: until then the live settings stay someone else's).
			Profiles.Switch(target)
		end
	else
		owned = true
	end
	for _, fn in ipairs(resolvedListeners) do pcall(fn) end
	return true
end

local logout = CreateFrame("Frame")
logout:RegisterEvent("PLAYER_LOGOUT")
logout:SetScript("OnEvent", function()
	-- Never while the name is unknown: the live settings would land in the last character's profile.
	-- A failed write-back is reported (BugSack keeps it with its stack), not swallowed: lost settings leave a trace
	-- (audit 2026-11-20 H4).
	if owned and DB() and DB().profiles then ns.GuardCall("profiles", Profiles.WriteBack) end
end)

--------------------------------------------------------------------------------
-- Managing profiles (none of these switch)
--------------------------------------------------------------------------------

-- The setup choice of a profile: what Reset, a row's right-click and options added later use in it.
function Profiles.SetBase(name, base)
	local profile = Profiles.Get(name)
	if not profile then return false end
	base = Base(base)
	if profile.base ~= base then
		-- Not in use: its settings stay what they are, stored as their difference from the new base (the active one's
		-- are the live ones: its next write-back diffs them against the live base).
		if name ~= Profiles.Active() then
			local settings = Expand(profile)
			profile.modules, profile.ver = DiffOf(settings, base), ns.VERSION
		end
		profile.base = base
		profile.changed = time and time() or profile.changed
	end
	if name == Profiles.Active() then DB().setupChoice = ns.ChoiceOfBase(base) end
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	Notify()
	return true
end

-- The setup was run (UI/Setup.lua): the active profile's base follows the choice.
function Profiles.BaseChanged()
	local profile = Profiles.Get(Profiles.Active())
	if profile then profile.base = LiveBase() end
	Notify()
end

function Profiles.SetNewCharacters(name)
	if not Profiles.Exists(name) then return false end
	DB().newCharProfile = name
	Notify()
	return true
end

-- The values that name a setup's defaults, never a profile's name (a profile may be called "spookie").
Profiles.FROM_SPOOKIE, Profiles.FROM_NEUTRAL, Profiles.FROM_QOL = "@spookie", "@neutral", "@qol"
local FROM_BASE = { ["@spookie"] = "spookie", ["@neutral"] = "neutral", ["@qol"] = "qol" }

-- origin: the list's "from" phrase (Profiles.Origin).
local function Store(name, profile, origin)
	if Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	name = Profiles.UniqueName(name)
	profile.origin = origin
	DB().profiles[name] = profile
	Notify()
	return name
end

-- A copy of profile from, whatever its name. Returns the name it got, or nil and why.
function Profiles.CreateCopy(name, from)
	if not Profiles.Exists(from) then return nil, "unknown" end
	if Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	return Store(name, NewProfile(Profiles.BaseOf(from), Profiles.Settings(from)), "Copy of " .. Profiles.SafeName(from)) -- Settings is a new table; stored as a difference
end

-- from: "@spookie" / "@neutral" or "spookie" / "neutral" (that setup's defaults), else a profile's name (a copy of
-- it). A profile that is itself called "spookie" is copied with CreateCopy (the New popup does). Returns the name.
function Profiles.Create(name, from)
	if Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	local base = FROM_BASE[from] or ((from == "spookie" or from == "neutral" or from == "qol") and from) or nil
	if base then return Store(name, NewProfile(base, BaseSettings(base)), "New") end
	return Profiles.CreateCopy(name, from)
end

-- The New popup's "Spookie's setup": Spookie's own settings, not his base's defaults (Create's "@spookie", which a
-- Reset goes back to). Returns the name, or nil and why.
function Profiles.CreateFromSpookie(name)
	if Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	return Store(name, NewProfile("spookie", Profiles.StartSettings("spookie")), "Spookie's setup")
end

-- A new profile's settings from a setup: its defaults, and for "spookie" Spookie's package (Data/SpookiePreset.lua)
-- on top, as the setup's Start writes them (UI/Setup.lua ResetEvery). Before 0.97.0 New gave def.defaults alone,
-- so a friend's "..." profile had none of Spookie's own settings (2026-10-21).
function Profiles.StartSettings(base)
	local settings = BaseSettings(base)
	if base ~= "spookie" then return settings end
	local ok, pkg = pcall(function() return ns.Package and ns.Package.Spookie and ns.Package.Spookie() end)
	local modules = ok and pkg and pkg.settings and pkg.settings.modules
	if type(modules) ~= "table" then return settings end
	for id, changed in pairs(modules) do
		local def, into = ns.modules[id], settings[id]
		if def and into and type(changed) == "table" then
			for key, value in pairs(changed) do
				if Travels(def, key) then into[key] = Copy(value) end
			end
		end
	end
	return settings
end

-- Returns the name it has now (a taken name gets " 2"), or nil and why.
function Profiles.Rename(old, new)
	if not Profiles.Exists(old) then return nil, "unknown" end
	new = Profiles.CleanName(new)
	if not new then return nil, "empty" end
	if new == old then return old end
	new = Profiles.UniqueName(new, old)
	local db = DB()
	db.profiles[new], db.profiles[old] = db.profiles[old], nil
	for key, name in pairs(db.profileOf) do if name == old then db.profileOf[key] = new end end
	if db.newCharProfile == old then db.newCharProfile = new end
	if db.liveProfile == old then db.liveProfile = new end
	if queued == old then queued = new end
	Notify()
	return new
end

-- Never the profile in use, never the last one.
function Profiles.CanDelete(name)
	if not Profiles.Exists(name) then return false, "unknown" end
	if name == Profiles.Active() then return false, "in use" end
	if Profiles.Count() <= 1 then return false, "last" end
	return true
end

-- Where a deleted profile's characters go: the new characters' profile (or the one in use when that is the one
-- deleted).
function Profiles.DeleteTarget(name)
	local target = Profiles.NewCharacters()
	if target == name or not Profiles.Exists(target) then target = Profiles.Active() end
	return target
end

-- Returns the number of characters moved and where they went, or false and why.
function Profiles.Delete(name)
	local ok, why = Profiles.CanDelete(name)
	if not ok then return false, why end
	local db = DB()
	local target = Profiles.DeleteTarget(name)
	local moved = 0
	for key, profile in pairs(db.profileOf) do
		if profile == name then
			db.profileOf[key] = target
			moved = moved + 1
		end
	end
	if db.newCharProfile == name then db.newCharProfile = target end
	if queued == name then queued = nil end
	db.profiles[name] = nil
	Notify()
	return moved, target
end

--------------------------------------------------------------------------------
-- The string
--------------------------------------------------------------------------------

-- What a difference holds: settings, the pages they are on (titles, menu order), positions.
function Profiles.Describe(diff)
	local count, points, pages = 0, 0, {}
	for _, id in ipairs(ns.moduleOrder) do
		local changed = diff[id]
		if type(changed) == "table" and next(changed) then
			local def = ns.modules[id]
			if def.page then pages[#pages + 1] = def.title end
			for key in pairs(changed) do
				count = count + 1
				if IsPosition(key) then points = points + 1 end
			end
		end
	end
	return { settings = count, points = points, pages = pages }
end

-- A profile's difference from its base, settings this version knows only.
function Profiles.Diff(name)
	return ns.SettingsText.Diff(Profiles.Settings(name), Profiles.BaseOf(name), true)
end

-- The profile as a string to copy, and what it holds; nil and an error key when the client cannot.
function Profiles.Export(name)
	if not Profiles.Exists(name) then return nil, "unknown" end
	if not ns.SettingsText.Codec() then return nil, "client" end
	local diff = Profiles.Diff(name)
	local info = Profiles.Describe(diff)
	local data = { v = FORMAT, ver = ns.VERSION, name = name, base = Profiles.BaseOf(name), modules = diff, points = info.points }
	local text = ns.SettingsText.Encode(PREFIX, data)
	if not text then return nil, "client" end
	info.version = ns.VERSION
	return text, info
end

-- The options of every page by module and key (a slider's range, a choice's values), built once.
local optionIndex
local function OptionFor(id, key)
	if not optionIndex then
		optionIndex = {}
		for _, moduleId in ipairs(ns.moduleOrder) do
			local spec = ns.modules[moduleId].page
			if spec then
				for _, tab in ipairs(spec.tabs or { { sections = spec.sections or {} } }) do
					for _, section in ipairs(tab.sections or {}) do
						for _, option in ipairs(section.options or {}) do
							for _, member in ipairs({ option, unpack(option.with or {}) }) do
								if member.key then
									local owner = member.module or moduleId
									optionIndex[owner] = optionIndex[owner] or {}
									optionIndex[owner][member.key] = optionIndex[owner][member.key] or member
								end
							end
						end
					end
				end
			end
		end
	end
	return optionIndex[id] and optionIndex[id][key]
end

-- A table value from a string: bounded in size and depth, plain keys, every leaf a boolean, a finite number or a short
-- string; where the default has a leaf, the same type.
local function ValidTable(value, default, depth)
	if depth > MAX_DEPTH or CountTo(value, MAX_TABLE) > MAX_TABLE then return false end
	for k, v in pairs(value) do
		local keyOk = (type(k) == "string" and #k <= 64) or (type(k) == "number" and k % 1 == 0 and k >= 1 and k <= MAX_TABLE)
		if not keyOk then return false end
		local kind = type(v)
		if kind == "number" then
			if not Finite(v) then return false end
		elseif kind == "string" then
			if #v > MAX_STRING then return false end
		elseif kind == "table" then
			local sub = type(default) == "table" and default[k] or nil
			if not ValidTable(v, type(sub) == "table" and sub or nil, depth + 1) then return false end
		elseif kind ~= "boolean" then
			return false
		end
		local expected = type(default) == "table" and default[k] or nil
		if expected ~= nil and type(expected) ~= kind then return false end
	end
	return true
end

local function InChoices(option, value)
	local choices = option and option.choices
	if type(choices) ~= "table" then return true end -- a list built at run time (fonts, sounds): not checked
	for _, choice in ipairs(choices) do
		if type(choice) == "table" and choice.value == value then return true end
	end
	return false
end

-- A value whose type is not its default's that its own option still offers. A sound list holds game sound ids
-- (numbers) and sound files (strings: SpookieUI's Whisper.ogg, every LibSharedMedia sound) side by side, so a picked
-- file has another type than the default id (the 0.77 self-test: the profile's own string left a picked sound out).
-- A fixed list: the value must be one of its choices. A list built at run time (it differs between clients, as the
-- addons that register sounds do): one of its choices must have the value's type; the value itself is not looked up,
-- as for any value of such a list.
local function Offered(option, value)
	if not (option and (option.type == "choice" or option.type == "select")) then return false end
	local choices = option.choices
	if type(choices) == "table" then return InChoices(option, value) end
	if type(choices) ~= "function" then return false end
	local ok, list = pcall(choices)
	if not ok or type(list) ~= "table" then return false end
	for _, choice in ipairs(list) do
		if type(choice) == "table" and type(choice.value) == type(value) then return true end
	end
	return false
end

-- A value from a string, checked against the default of its key (the type, or another type its option offers) and its
-- option (range, choices).
local function ValidValue(id, key, value, default)
	-- A place the player set: most modules' default is false ("not moved yet: the module's own spot") and the value a
	-- table ({ x, y }, { "TOPLEFT", x, y }, { point = ... }). Checked like any table value (wave 7 B: a moved element's
	-- place came back missing after an import).
	-- Only the place's own shape is taken (ns.ValidPlace: anchor names, finite numbers on a screen, nothing nested):
	-- every module hands it to SetPoint.
	if IsPosition(key) and (default == false or type(default) == "table") then
		if value == false then return default == false end
		return ns.ValidPlace(value)
	end
	local option = OptionFor(id, key)
	local kind = type(value)
	if kind ~= type(default) and not ((kind == "number" or kind == "string") and Offered(option, value)) then return false end
	-- A key with no option of its own can carry its module's own check (def.valid[key], given a value of the default's
	-- type): the unit frames' class colours, "" or "rrggbb", and their numbers in range.
	local def = ns.modules[id]
	local own = def and type(def.valid) == "table" and def.valid[key]
	if type(own) == "function" and not (kind == "number" and not Finite(value)) and not own(value) then return false end
	if kind == "number" then
		if not Finite(value) then return false end
		if option and option.type == "slider" and Finite(option.min) and Finite(option.max) and Finite(default) and default >= option.min and default <= option.max then
			if value < option.min - 1e-6 or value > option.max + 1e-6 then return false end
		end
		if option and (option.type == "choice" or option.type == "select") and InChoices(option, default) and not InChoices(option, value) then return false end
		return true
	elseif kind == "string" then
		if #value > MAX_STRING then return false end
		if option and (option.type == "choice" or option.type == "select") and InChoices(option, default) and not InChoices(option, value) then return false end
		return true
	elseif kind == "boolean" then
		return true
	elseif kind == "table" then
		return ValidTable(value, default, 1)
	end
	return false
end

local ERRORS = {
	long = { "Too long to be a profile.", "danger" },
	foreign = { "This is not a SpookieUI profile.", "danger" },
	bis = { "This is a BiS list: import it on the For me page.", "attention" },
	other = { "This is another SpookieUI string, not a profile.", "attention" },
	format = { "Made by a newer SpookieUI - update to import it.", "danger" },
	client = { "This client cannot read profile strings.", "danger" },
	full = { "There are 50 profiles already: delete one first.", "danger" },
}
Profiles.ERRORS = ERRORS

-- A pasted string to { name, base, ver, modules = checked difference, settings, points, pages, unknown, invalid,
-- leftOut = the first 8 "module.key" left out, newer } - or nil and an error key (ERRORS; "empty" for nothing at all). Never changes anything.
-- The compressed bytes are capped before they are inflated (Base64 of 64 KB is at most 48 KB). A BiS list string is
-- told apart ("bis"), a later "!SUI-PROF2!" is "format", any other "!SUI-..." string "other" (SettingsText.Decode).
local CAPS = { text = MAX_TEXT, raw = MAX_RAW, inflated = MAX_INFLATED, kinds = { BIS = "bis" }, other = "other" }
function Profiles.Decode(text)
	local data, err = ns.SettingsText.Decode(text, PREFIX, CAPS)
	if not data then return nil, err end
	-- Every top-level field's type and size before anything is read from it.
	-- A shape refused from a later SpookieUI (its ver newer than ours) is "format", not "foreign".
	local newer = type(data.ver) == "string" and #data.ver <= 16 and Profiles.CompareVersions(data.ver, ns.VERSION) > 0
	if CountTo(data, MAX_FIELDS) > MAX_FIELDS then return nil, newer and "format" or "foreign" end
	if not Finite(data.v) or data.v % 1 ~= 0 or data.v < 1 then return nil, "foreign" end
	if data.v > FORMAT then return nil, "format" end
	if type(data.ver) ~= "string" or #data.ver > 16 or not VersionParts(data.ver) then return nil, "foreign" end
	if data.name ~= nil and (type(data.name) ~= "string" or #data.name > 200) then return nil, "foreign" end
	if data.base ~= "spookie" and data.base ~= "neutral" and data.base ~= "qol" then return nil, newer and "format" or "foreign" end
	if type(data.modules) ~= "table" or CountTo(data.modules, MAX_MODULES) > MAX_MODULES then return nil, "foreign" end
	local out = Profiles.CheckModules(data.modules, data.base, data.ver)
	if not out then return nil, "foreign" end
	out.ver, out.name = data.ver, Profiles.CleanName(data.name) or "Imported"
	out.newer = Profiles.CompareVersions(data.ver, ns.VERSION) > 0
	return out
end

-- A settings difference from someone else's data (a profile string, a UI package, Original UI read back), checked:
-- { base, modules = what can be used, unknown, invalid, leftOut, settings, points, pages }, or nil when the data is not
-- a difference at all (a module with more than MAX_KEYS keys, more than MAX_MODULES modules). Never changes anything.
-- ver: the SpookieUI that wrote it (nil: 0.88.3). Split switches and changed defaults since then are carried over first
-- (Migrations.lua), so a retired key is not counted as unknown and a left-out key means what it meant then.
function Profiles.CheckModules(modules, base, ver)
	base = Base(base)
	if type(modules) ~= "table" or CountTo(modules, MAX_MODULES) > MAX_MODULES then return nil end
	-- the size limit on the data as it came, before the migrations add their keys
	for _, settings in pairs(modules) do
		if type(settings) == "table" and CountTo(settings, MAX_KEYS) > MAX_KEYS then return nil end
	end
	if ns.Migrations then modules = ns.Migrations.ApplyDiff(modules, base, ver) end
	local out = { base = base, modules = {}, unknown = 0, invalid = 0, leftOut = {} }
	-- The first few keys left out, "module.key" (the self-test names them; a string's own names cut short).
	local function LeftOut(id, key)
		if #out.leftOut < 8 then out.leftOut[#out.leftOut + 1] = Cut(tostring(id), 32) .. "." .. Cut(tostring(key), 32) end
	end
	for id, settings in pairs(modules) do
		if type(settings) ~= "table" then
			LeftOut(id, "*")
			if type(id) == "string" and ns.modules[id] then out.invalid = out.invalid + 1 else out.unknown = out.unknown + 1 end
		elseif CountTo(settings, MAX_KEYS) > MAX_KEYS then
			return nil
		else
			local def = type(id) == "string" and ns.modules[id] or nil
			for key, value in pairs(settings) do
				if not def or type(key) ~= "string" or IsRecord(key) or not Known(def, key) then
					LeftOut(id, key)
					out.unknown = out.unknown + 1
				else
					local default = DefaultsFor(def, base)[key]
					if default == nil then default = DefaultsFor(def, base == "spookie" and "neutral" or "spookie")[key] end
					if ValidValue(id, key, value, default) then
						out.modules[id] = out.modules[id] or {}
						out.modules[id][key] = Copy(value)
					else
						LeftOut(id, key)
						out.invalid = out.invalid + 1
					end
				end
			end
		end
	end
	local info = Profiles.Describe(out.modules)
	out.settings, out.points, out.pages = info.settings, info.points, info.pages
	return out
end

-- The note a decoded string carries (what was left out), or nil.
function Profiles.ImportNote(result)
	if type(result) ~= "table" then return nil end
	local parts = {}
	if result.unknown > 0 then
		parts[#parts + 1] = ("%d setting%s this version does not know %s left out"):format(result.unknown, result.unknown == 1 and "" or "s", result.unknown == 1 and "is" or "are")
	end
	if result.invalid > 0 then
		parts[#parts + 1] = ("%d value%s this version cannot use %s left out"):format(result.invalid, result.invalid == 1 and "" or "s", result.invalid == 1 and "is" or "are")
	end
	if #parts == 0 then return nil end
	local text = table.concat(parts, "; ") .. "."
	if result.newer then text = "Made with a newer SpookieUI: " .. text end
	return text
end

-- A decoded string as a new profile (its base's defaults with the string's difference on top). Never switches, never
-- overwrites: a taken name gets " 2". Returns the name.
function Profiles.Import(result, name)
	if type(result) ~= "table" or type(result.modules) ~= "table" then return nil, "foreign" end
	if Profiles.Count() >= MAX_PROFILES then return nil, "full" end
	name = Profiles.UniqueName(Profiles.CleanName(name) or result.name or "Imported")
	local modules = BaseSettings(result.base)
	for id, changed in pairs(result.modules) do
		if ns.modules[id] then
			modules[id] = modules[id] or {}
			for key, value in pairs(changed) do
				if not IsRecord(key) then modules[id][key] = Copy(value) end
			end
		end
	end
	local made = NewProfile(result.base, modules)
	made.origin = "Imported"
	DB().profiles[name] = made
	Notify()
	return name
end

-- /spookie forget others (2026-10-11, the user: "..."): every character but
-- this one out of the profile lists - which profile it uses, its class colour, whom it follows and the UI it left for
-- Copy a character. Their profiles stay; a character that logs in again is listed again.
-- 2026-10-19 (cleanup before the menu): their per-character records go too - every module table keyed by character
-- (the walk of ns.MigrateCharacterKeys, ns.EachModuleTable), the bar sets' undo and pending spells, and their level
-- history (SpookieUIDB.levels, keyed by GUID: every GUID but this character's; with no GUID to read, every record
-- under another name). A table counts as keyed by character when it holds this character or one of the listed ones;
-- in it every "Name-Realm" key of a realm seen here goes. This character is never touched. Kept: per-character state
-- that is no record and would bring a first-login step back (KEEP: setupDone - a forgotten alt would see the Setup
-- window again). Refused while this character's name is not known (no "?-Realm" key to compare against).
-- 2026-11-20 (audit H3): the per-character stores outside the module settings too (ns.EachCharacterStore: the Auction
-- House's Deals purchases and search history); those are keyed by character by definition, so every other "Name-Realm"
-- key of a realm seen here goes even when this character has none there yet.
local CHARACTER_LISTS = { "profileOf", "charClass", "follows", "characterUI" }
local KEEP = { setupDone = true } -- launchers.setupDone[Name-Realm]: this character went through the setup (UI/Setup.lua)
function Profiles.ForgetOthers()
	local db = DB()
	if type(db) ~= "table" then return 0 end
	local name = ns.PlayerName()
	if type(name) ~= "string" or name == "" or name == "?" then return nil, "unknown" end
	local me = ns.CharacterKey()
	local others, realms = {}, { [ns.RealmName() or "?"] = true }
	for _, field in ipairs(CHARACTER_LISTS) do
		for key in pairs(type(db[field]) == "table" and db[field] or {}) do
			if key ~= me and type(key) == "string" then
				others[key] = true
				local realm = key:match("^[^%-]+%-(.+)$")
				if realm then realms[realm] = true end
			end
		end
	end
	local function Other(key)
		if key == me or type(key) ~= "string" then return false end
		if others[key] then return true end
		local realm = key:match("^[^%-]+%-(.+)$")
		return realm ~= nil and realms[realm] == true
	end
	local function Clear(t)
		local keyed = t[me] ~= nil
		if not keyed then for key in pairs(others) do if t[key] ~= nil then keyed = true break end end end
		if not keyed then return end
		for key in pairs(t) do if Other(key) then t[key] = nil end end -- clearing a field during pairs is allowed
	end
	local gone = 0
	for _, field in ipairs(CHARACTER_LISTS) do
		local t = db[field]
		if type(t) == "table" then
			for key in pairs(t) do
				if key ~= me then
					t[key] = nil
					if field == "profileOf" then gone = gone + 1 end
				end
			end
		end
	end
	ns.EachModuleTable(function(t, _, _, key) if not KEEP[key] then Clear(t) end end)
	-- (this character's own record under the retired first-name key stays: a key move that found data under both keys
	-- left it there, ns.MigrateCharacterKeys)
	local oldMe = (ns.PlayerFirstName and ns.PlayerFirstName() or "?") .. "-" .. (ns.RealmName() or "?")
	ns.EachCharacterStore(function(t)
		for key in pairs(t) do if key ~= oldMe and Other(key) then t[key] = nil end end -- clearing a field during pairs is allowed
	end)
	local barSets = type(db.barSets) == "table" and db.barSets or nil
	if barSets and type(barSets.undo) == "table" then Clear(barSets.undo) end
	if barSets and type(barSets.pending) == "table" then Clear(barSets.pending) end
	-- the other characters' own macros the profiles keep (profile.ui.charMacros, 0.99.84): keyed by character only
	for _, profile in pairs(type(db.profiles) == "table" and db.profiles or {}) do
		local kept = type(profile) == "table" and type(profile.ui) == "table" and profile.ui.charMacros
		if type(kept) == "table" then
			for key in pairs(kept) do if key ~= me then kept[key] = nil end end
		end
	end
	local levels = type(db.levels) == "table" and db.levels or nil
	if levels then
		local guid = UnitGUID("player")
		if issecretvalue and issecretvalue(guid) or type(guid) ~= "string" then guid = nil end
		for key, rec in pairs(levels) do
			if guid then
				if key ~= guid then levels[key] = nil end
			elseif type(rec) == "table" and rec.name ~= nil and rec.name ~= name then
				levels[key] = nil
			end
		end
	end
	Notify()
	return gone
end

ns.Slash.Register("forget", function(arg)
	if (arg or ""):lower() ~= "others" then
		ns.Print("/spookie forget others - takes every character but this one off the Profiles page and clears their per-character records")
		return
	end
	local gone = Profiles.ForgetOthers()
	if not gone then
		ns.Print("forget others: this character's name is not known yet - try again in a moment.")
		return
	end
	ns.Print(("%d other character%s taken off the Profiles page; their per-character records are cleared."):format(gone, gone == 1 and "" or "s"))
end, "forget others - take your other characters off the Profiles page and clear their records", "others")
