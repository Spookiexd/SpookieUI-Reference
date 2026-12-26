-- The setup (docs/specs/2026-10-07-installer-and-original-ui.md, mockup docs/mockups/installer.html and installer-*.png):
-- SpookieUI's own window, shown once per account the first time SpookieUI runs, and again from Profiles > Your UI > Setup.
-- Three choices, left to right, nothing chosen in advance:
--   Spookie's setup  - every module as Spookie plays it; with Spookie's UI package (Data/SpookiePreset.lua) also his
--                      Edit Mode layout, keybinds, action bars and Blizzard's Cooldown Manager (same class only), the
--                      macros they use and game settings, written in the Start click with one reload. Without the package: Spookie's defaults
--                      and Data/Preset.lua's game settings, no reload ("Layout, keys, bars: later").
--                      (setup parts, docs/mockups/setup-parts/spec.md; by what the player sees since 0.99.6,
--                      docs/specs/2026-10-22-setup-groups-design.md) Chosen, its details are the parts to copy: the
--                      setup groups (Action bars with Bar slots and macros, Unit frames, Nameplates, Combat with
--                      Cooldown Manager, Chat, Minimap and tracker, Screen extras, Fonts, Quality of life, Camera and
--                      controls), each with its settings, Edit Mode places and game settings; Keybinds and System
--                      settings off at first; Start writes only those (Setup.PartsSelection).
--   Quality of life  - only conveniences: Spookie's QoL profile for the "qol" setup group's settings over neutral
--                      (ns.QolDefaults, Data/SetupGroups.lua); nothing that restyles Blizzard's frames or adds a frame
--                      that is always on screen, and no Edit Mode layout. No reload.
--   Off              - every module at its neutral defaults: Blizzard's UI as it is. No reload.
--   Copy a character - (0.81, only when another character kept its UI at logout: Setup.KeepMine) that character's UI,
--                      the ticked parts, in the package's "restore" mode with one reload. A new character on a set-up
--                      account gets the window with this chosen; without a kept UI it takes the account's settings.
--                      (0.99) Chosen, the details are a list of the saved characters to copy from (name in class
--                      colour, Main, level, profile, when saved) beside the parts; see Setup.DefaultCopy for the row
--                      picked on open.
-- Before anything is applied, the player's own UI is saved silently as Original UI (Original.lua) the first time the
-- window opens. A re-run, and a run on a profile another character uses too, puts the settings in a new profile of this
-- character's own (Profiles.OwnForSetup): the one in use is left as it is. Closing the window with its x is Off.
--
-- Layout (UI units, DESIGN.md tokens): window 600 x 380 (608 with the details, 320 done) on `bg` with a 1-unit `line`
-- edge; header 40 on `rail`; the question 18 at 24,-62; three tiles 176 x 184 at x 24 / 212 / 400, y -100, each with a
-- small map of the game screen (filled = SpookieUI changes it, outlined = left alone); one cyan highlight frame that
-- slides between tiles; the reassurance line; a 52 footer (details link, note, Start). The details unfold 228 under the
-- tiles (DETAIL_ROWS). Done: the chosen tile at 24,-64 with the result beside it.
-- Motion (the mockup's table): arrive 200 ms (alpha + 6 up), tiles 60 / 100 / 140 ms after; a re-run comes from the Run
-- button (24 % of the way, scale 0.96-1, 200 ms) and drifts back half that on close (140 ms ease-in); hover 120 ms; the
-- highlight slides 160 ms (fades in on the first pick, 120 ms); details 280 ms unfold / 200 ms fold, lists after 60 ms;
-- Start: the rest leaves in 120 ms, the chosen tile glides to the done place with the window's height (280 ms after
-- 60 ms), the done text arrives after 180 ms. Spookie's package reloads inside the click (ReloadUI needs the click), and
-- the done page arrives at rest after the reload. Nothing moves for combat; Reduce motion = end states.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("setup")
local Setup = {}
ns.Setup = Setup

-- The details' columns hold DETAIL_ROWS lines: 4 down, 18 each, then 10 to the rule, 11 to the Original UI line and 23
-- under it. One number gives the height, the rule's place and how many lines a list may have (until 0.99.94 the lines
-- were counted from the whole height, 11 for a place of 9, and Quality of life's tenth line sat on the rule).
local DETAIL_ROWS = 10
local WIDTH, H_CHOOSE, H_DETAILS, H_DONE = 600, 380, 4 + DETAIL_ROWS * 18 + 44, 320
local DETAILS_RULE_Y = H_DETAILS - 34
local TOP_Y = 80 + H_CHOOSE / 2 -- the first run's place: centred 80 above the screen's middle
local TILE_W, TILE_H, TILE_Y = 176, 184, 100
local DONE_X, DONE_Y = 24, 64
local DETAILS_Y = TILE_Y + TILE_H + 12
local ALPHA_REST, ALPHA_HOVER, ALPHA_CHOSEN = 0.50, 0.62, 0.80
local function TileX(index) return 24 + (index - 1) * 188 end
local function EaseIn(t) return t * t end

local CharacterKey = ns.CharacterKey
local window

--------------------------------------------------------------------------------
-- The choices
--------------------------------------------------------------------------------

-- The preview: a small map of the game screen (144 x 80). x, y, w, h; "round" for the minimap.
local function BarRow(y)
	local out = {}
	for k = 0, 11 do out[#out + 1] = { 44 + k * 5, y, 4, 4 } end
	return out
end
local PIECES = {
	player = { { 6, 6, 8, 8 }, { 15, 6, 20, 4 }, { 15, 11, 20, 3 } },
	target = { { 40, 6, 20, 4 }, { 40, 11, 20, 3 }, { 61, 6, 8, 8 } },
	minimap = { { 121, 5, 18, 18, "round" } },
	tracker = { { 116, 28, 23, 2 }, { 116, 32, 17, 2 }, { 116, 36, 20, 2 }, { 116, 40, 14, 2 } },
	plates = { { 55, 25, 18, 3 }, { 55, 29, 12, 2 }, { 80, 35, 18, 3 } },
	chat = { { 5, 50, 34, 22 } },
	bars = {},
	xp = { { 44, 74, 59, 2 } },
	tooltip = { { 106, 49, 33, 16 } },
	bags = { { 124, 70, 4, 4 }, { 129, 70, 4, 4 }, { 134, 70, 4, 4 } },
}
for _, piece in ipairs(BarRow(61)) do PIECES.bars[#PIECES.bars + 1] = piece end
for _, piece in ipairs(BarRow(67)) do PIECES.bars[#PIECES.bars + 1] = piece end
local PIECE_ORDER = { "player", "target", "minimap", "tracker", "plates", "chat", "bars", "xp", "tooltip", "bags" }

local CHOICES = {
	{ key = "spookie", title = "Spookie's setup", line = "Spookie's UI. You pick the parts.", lit = "all" },
	{ key = "qol", title = "Quality of life", line = "Spookie's conveniences. Frames stay put.",
		lit = { minimap = true, tracker = true, chat = true, tooltip = true, bags = true } },
	{ key = "off", title = "Off", line = "Nothing changes. Turn on what you want later.", lit = {} },
}
Setup.CHOICES = CHOICES
local INDEX = {}
for index, choice in ipairs(CHOICES) do INDEX[choice.key] = index end

-- The Quality of life list: the main modules of ns.QOL_MODULES, each by its qolLine or its title.
local QOL_ORDER = { "qol", "unitFrames", "merchant", "mail", "quests", "tooltips", "navigation", "dungeons", "auction", "damageMeter", "training", "reminders" }

-- The fourth choice, only when another character of this account left its UI (Setup.Copies): that character's UI, the
-- parts the player ticks, exactly as it was (the package's "restore" mode). Added at Build: the window is a tile wider.
local COPY = { key = "copy", title = "Copy a character", line = "", lit = "all" }
local COPY_PARTS = {
	{ key = "settings", label = "SpookieUI settings" },
	{ key = "editMode", label = "Layout, bars and chat" },
	{ key = "bindings", label = "Keybinds" },
	{ key = "macros", label = "Macros" },
	{ key = "bars", label = "Action bars" },
	{ key = "cdm", label = "Cooldown Manager" },
	{ key = "cvars", label = "Game settings" },
}
Setup.COPY_PARTS = COPY_PARTS
local MAX_COPIES = 8

local DONE = {
	copy = { "Your UI is copied", "Copied from your other character.", "Change anything in the options." },
	spookie = { "Spookie's setup is on", "Every feature as Spookie plays it.", "Change anything in the options." },
	qol = { "Quality of life is on", "Your frames and plates stay as they are.", "Change anything in the options." },
	off = { "Everything is off", "Blizzard's UI, as it was.", "Turn things on in the options." },
}

local MUTED_HEX = "858a91"
local MAX_DETAILS = DETAIL_ROWS -- the details rows that fit above the rule (FillDetails: 4 + 3 down, 18 each)
local function Count(label, n) return ("%s |cff%s%d|r"):format(label, MUTED_HEX, n) end

--------------------------------------------------------------------------------
-- Spookie's setup: the parts to copy (docs/mockups/setup-parts/spec.md, approved 2026-10-21; grouped by what the
-- player sees since 0.99.6, docs/specs/2026-10-22-setup-groups-design.md)
--------------------------------------------------------------------------------
-- Picking Spookie's setup opens its details as a list of parts: big parts with a tri-state box, the parts with
-- children fold open one at a time (the menu's accordion), a child one step in. The leaves are what is ticked and
-- counted ("17 of 29 parts"); a part only lists what Spookie's package holds; a class-locked leaf (his bar slots and
-- Cooldown Manager are a Hunter's) is dead with the reason in place and is not counted. Keybinds and System settings
-- are off at first (they replace the player's own: a ticked one says so in `danger`); Raid & battleground and
-- Fine-tuning stay off when their heading is ticked. All settings is the state "every leaf ticked"; unticking it
-- brings back the leaves ticked before.
-- A leaf with a group (Data/SetupGroups.lua) carries everything of that group: Spookie's SpookieUI settings, his Edit
-- Mode places and his game settings for it. Unticked, the group's settings are Off's (Quality of life's, which are the
-- same outside its own group) and its Edit Mode systems take Blizzard's default places (Package.DefaultSystems).

local SYSTEM = ns.Data and ns.Data.SystemSettings
local function SystemGroups()
	local out = {}
	for _, g in ipairs(SYSTEM and SYSTEM.GROUPS or {}) do
		local kids = {}
		for _, row in ipairs(g.rows) do
			local def = SYSTEM.ROWS[row]
			kids[#kids + 1] = { key = row, label = def.label, optIn = def.optIn, note = def.note,
				tip = { def.label, def.tip, def.tip2 } }
		end
		out[#out + 1] = { key = g.key, label = g.label, kids = kids }
	end
	return out
end

local PARTS = {
	{ key = "bars", label = "Action bars", kids = {
		{ key = "barsLook", group = "bars", label = "Settings and places",
			tip = { "Action bars", "Spookie's action bar settings, the bars he shows and where his bars, XP bar, micro menu and bags sit.", "Unticked: Blizzard's places, and your bars shown stay yours." } },
		{ key = "slots", label = "Bar slots", locked = "bars", tip = { "Bar slots", "The spells on Spookie's action bars." } },
		{ key = "macros", label = "Macros", tip = { "Macros", "The macros Spookie's bars use. None of yours is deleted." } } },
		tip = { "Action bars", "Spookie's bars: their settings and places, the spells on them and their macros." } },
	{ key = "units", group = "units", label = "Unit frames",
		tip = { "Unit frames", "Spookie's unit frames and auras, where the player, target, party and raid frames sit, and their status text.", "Unticked: Blizzard's frames and places." } },
	{ key = "nameplates", group = "nameplates", label = "Nameplates",
		tip = { "Nameplates", "Spookie's nameplates and Blizzard's nameplate options he set.", "Unticked: Blizzard's nameplates." } },
	{ key = "combat", label = "Combat", kids = {
		{ key = "combatLook", group = "combat", label = "Windows and places",
			tip = { "Combat", "The swing timer, cast bars and GCD, threat and the damage meter as Spookie has them, with their places." } },
		{ key = "cdm", group = "cdm", label = "Cooldown Manager", locked = "cdm", tip = { "Cooldown Manager", "Blizzard's Cooldown Manager as Spookie set it up, with its place." } } },
		tip = { "Combat", "Spookie's combat windows and Blizzard's Cooldown Manager." } },
	{ key = "chat", group = "chat", label = "Chat",
		tip = { "Chat", "Where the chat sits, each window's text size, whispers and timestamps." } },
	{ key = "map", group = "map", label = "Minimap and tracker",
		tip = { "Minimap and tracker", "Where the minimap, the quest tracker and the Group Finder eye sit, and the trackers under it: Dungeon Runs, books and the Sleeping Bag." } },
	{ key = "extras", group = "extras", label = "Screen extras",
		tip = { "Screen extras", "The frame rate, cursor dot and ring, combat timer, reminders, gear checks, loot feed and toasts, the classic spellbook, the tooltip's colours and place, and muted error text." } },
	{ key = "fonts", group = "fonts", label = "Fonts", tip = { "Fonts", "The game's fonts as Spookie set them." } },
	{ key = "qol", group = "qol", label = "Quality of life",
		tip = { "Quality of life", "Spookie's conveniences: vendors, mail, bank, Auction House, quests, training, the map and the guides.", "The same as the Quality of life choice, with Spookie's own settings." } },
	{ key = "camera", group = "camera", label = "Camera and controls",
		tip = { "Camera and controls", "How far the camera zooms out, its speed, spell queue and click to deselect." } },
	-- (the leveling guide addon's settings; never another addon's name to the player, 2026-11-19)
	{ key = "rxp", label = "Leveling guide",
		tip = { "Leveling guide", "Spookie's leveling guide settings: the guide window's size, scale and place, the arrow and every option.", "The guide you are on and your progress stay yours." } },
	{ key = "bindings", label = "Keybinds", optIn = true, off = "Off: yours stay", warn = "Replaces your keybinds",
		tip = { "Keybinds", "Spookie's keys.", "Yours are kept in Original UI." } },
	{ key = "system", label = "System settings", pc = true, off = "Off: depends on your PC", warn = "Replaces your PC's settings", groups = SystemGroups(),
		tip = { "System settings", "Graphics, sound, frame rate and UI scale. They depend on the PC and screen, so they are off until you tick them." } },
}
Setup.PARTS = PARTS

local function LeavesOf(part)
	if part.kids then return part.kids end
	if part.groups then
		local out = {}
		for _, g in ipairs(part.groups) do for _, leaf in ipairs(g.kids) do out[#out + 1] = leaf end end
		return out
	end
	return { part }
end
local ALL_LEAVES = {}
for _, part in ipairs(PARTS) do for _, leaf in ipairs(LeavesOf(part)) do ALL_LEAVES[#ALL_LEAVES + 1] = leaf end end
-- The leaves that carry a setup group: { leaf, ... }.
local GROUP_LEAVES = {}
for _, leaf in ipairs(ALL_LEAVES) do if leaf.group then GROUP_LEAVES[#GROUP_LEAVES + 1] = leaf end end
Setup.GROUP_LEAVES = GROUP_LEAVES

-- "Hunter only" for a part Spookie's package keeps per class (barsByClass, cdmByClass) when this class has none.
local function ClassLock(byClass)
	if type(byClass) ~= "table" then return nil end
	local classes = {}
	for class in pairs(byClass) do if type(class) == "string" then classes[#classes + 1] = class end end
	if #classes == 0 then return nil end
	table.sort(classes)
	local names = {}
	for i, class in ipairs(classes) do names[i] = ns.BarSets and ns.BarSets.ClassName(class) or class end
	return { reason = table.concat(names, " / ") .. " only", first = names[1] }
end

-- The macros Spookie's bars use (Package.lua BarMacros: by name and body, each once).
local function BarMacroCount(pkg)
	local n, seen = 0, {}
	for _, entry in pairs(pkg and pkg.bars or {}) do
		if type(entry) == "table" and entry.k == "macro" then
			local key = tostring(entry.n) .. "\0" .. tostring(entry.b)
			if not seen[key] then seen[key] = true n = n + 1 end
		end
	end
	return n
end

-- What the parts can copy here: { pkg, leaves = { [leaf] = { count, dead, tip3 } } }. A leaf the package does not hold
-- is not in leaves (not listed); a dead one is listed but cannot be ticked.
function Setup.PartsInfo()
	local pkg = ns.Package and ns.Package.Spookie() or nil
	local preset = ns.Data and ns.Data.SpookiePreset or {}
	local leaves = {}
	-- Every group has SpookieUI settings of its own (Data/SetupGroups.lua): always listed.
	for _, leaf in ipairs(GROUP_LEAVES) do if not leaf.locked then leaves[leaf.key] = {} end end
	if pkg then
		local s = ns.Package.Summary(pkg)
		if s.keys > 0 then leaves.bindings = { count = s.keys } end
		local mine = ns.BarSets and ns.BarSets.ClassName(ns.BarSets.PlayerClass()) or "character"
		local function Locked(byClass, what)
			local lock = ClassLock(byClass)
			return lock and { dead = lock.reason, tip3 = ("Spookie plays a %s: a %s keeps its own %s."):format(lock.first, mine, what) } or nil
		end
		leaves.slots = pkg.bars and {} or Locked(preset.barsByClass, "bars")
		local macros = BarMacroCount(pkg)
		if macros > 0 then leaves.macros = { count = macros } end
		if pkg.cdm then leaves.cdm = { count = s.cdm > 0 and s.cdm or nil } else leaves.cdm = Locked(preset.cdmByClass, "Cooldown Manager") end
		for name in pairs(pkg.system or {}) do
			local entry = SYSTEM and SYSTEM.CVARS[name]
			if entry then leaves[entry.row] = leaves[entry.row] or {} end
		end
	end
	-- RestedXP Guides: listed while RXP is loaded and Spookie's settings for it ship (Data/SpookieRXP.lua)
	if Setup.RXPProfile() and ns.Data and type(ns.Data.SpookieRXP) == "table" then leaves.rxp = {} end
	return { pkg = pkg, leaves = leaves }
end

-- RestedXP Guides' live settings profile for this character (an AceDB profile, RXP's Settings module), or nil; its
-- Settings module second.
function Setup.RXPProfile()
	local ok, rxp = pcall(function()
		local stub = rawget(_G, "LibStub")
		return stub and stub("AceAddon-3.0", true) and stub("AceAddon-3.0"):GetAddon("RXPGuides", true)
	end)
	local profile = ok and type(rxp) == "table" and type(rxp.settings) == "table" and rxp.settings.profile
	if type(profile) ~= "table" then return nil end
	return profile, rxp.settings
end

-- Spookie's RestedXP Guides settings into this character's RXP profile (the user, 2026-10-23: "..."): a setting Spookie has, his value; one he left at RXP's default, the
-- default (nil). RXP saves its profile at the reload that follows; the guide and the progress (RXPCData) stay.
-- Returns how many settings were written (0: no RXP, no data). given: other settings to write (Original UI's).
function Setup.ApplyRXP(given)
	local data = given or (ns.Data and ns.Data.SpookieRXP)
	local profile, module = Setup.RXPProfile()
	if type(data) ~= "table" or not profile then return 0 end
	local drop = {}
	for key in pairs(profile) do if data[key] == nil then drop[#drop + 1] = key end end
	for _, key in ipairs(drop) do profile[key] = nil end
	local n = 0
	for key, value in pairs(data) do
		profile[key] = ns.Copy(value)
		n = n + 1
	end
	-- RXP saves its frames' places, sizes and scales from the frames themselves at the reload (its PLAYER_LOGOUT:
	-- SaveFramePositions), so the frames take the new settings first (its own LoadFramePositions: places and scales),
	-- and its per-character copy (SaveLocalProfile, used as the defaults on Forever) follows (the user, 2026-10-23:
	-- the first try kept RXP's default places and size).
	if type(module) == "table" then
		if type(module.LoadFramePositions) == "function" then pcall(module.LoadFramePositions, module) end
		if type(module.SaveLocalProfile) == "function" then pcall(module.SaveLocalProfile, module) end
	end
	return n
end

-- A leaf can be ticked: listed and not dead.
local function Usable(info, leaf) local l = info.leaves[leaf.key] return l ~= nil and not l.dead end
local function Listed(info, leaf) return info.leaves[leaf.key] ~= nil end

-- A set of leaves as one box: "all", "some", "none", or "dead" (none of them can be ticked here).
function Setup.TriState(info, leaves, on)
	local usable, ticked = 0, 0
	for _, leaf in ipairs(leaves) do
		if Usable(info, leaf) then
			usable = usable + 1
			if on[leaf.key] then ticked = ticked + 1 end
		end
	end
	if usable == 0 then return "dead", 0, 0 end
	return ticked == 0 and "none" or ticked == usable and "all" or "some", ticked, usable
end

-- A parent's box clicked: none -> what Spookie uses (the opt-ins stay off), some -> all, all -> none.
function Setup.ClickSet(info, leaves, on)
	local usable, rec, ticked = {}, {}, 0
	for _, leaf in ipairs(leaves) do
		if Usable(info, leaf) then
			usable[#usable + 1] = leaf
			if not leaf.optIn then rec[#rec + 1] = leaf end
			if on[leaf.key] then ticked = ticked + 1 end
		end
	end
	if ticked == 0 then
		for _, leaf in ipairs(#rec > 0 and rec or usable) do on[leaf.key] = true end
	elseif ticked == #usable then
		for _, leaf in ipairs(usable) do on[leaf.key] = nil end
	else
		for _, leaf in ipairs(usable) do on[leaf.key] = true end
	end
end

-- What is ticked at first: every part but Keybinds and System settings.
function Setup.DefaultParts(info)
	local on = {}
	for _, part in ipairs(PARTS) do
		if not (part.pc or part.optIn) then
			for _, leaf in ipairs(LeavesOf(part)) do if Usable(info, leaf) then on[leaf.key] = true end end
		end
	end
	return on
end

-- "n of total parts": the leaves that can be ticked here.
function Setup.PartsCount(info, on)
	local _, n, total = Setup.TriState(info, ALL_LEAVES, on)
	return n, total
end

function Setup.AllTicked(info, on) return (Setup.TriState(info, ALL_LEAVES, on)) == "all" end

-- All settings: every usable leaf; ticked again, the leaves ticked before it come back (the defaults when there is no
-- memory). parts: { on, allMem }.
function Setup.ToggleAll(info, parts)
	if Setup.AllTicked(info, parts.on) then
		parts.on = parts.allMem or Setup.DefaultParts(info)
		parts.allMem = nil
	else
		local mem = {}
		for key, v in pairs(parts.on) do mem[key] = v end
		for _, leaf in ipairs(ALL_LEAVES) do if Usable(info, leaf) then parts.on[leaf.key] = true end end
		parts.allMem = mem
	end
end

-- What Start writes for the ticked leaves: { groups = { [group] = true } (the ticked setup groups), settings = any
-- group ticked, parts = Package.ApplyAndReload's parts, pkg = the package with only the ticked pieces, presetCVars =
-- the ticked groups' Data/Preset.lua game settings (no package), placesKept = the labels of the unticked groups whose
-- Blizzard default places could not be read (Spookie's come along), outside = anything outside SpookieUI's settings
-- ticked }.
-- An unticked group's Edit Mode systems, for the chat line when Blizzard's default layout cannot be read.
local PLACES_WORDS = { bars = "the action bars, XP bar, micro menu and bags", units = "the unit frames",
	nameplates = "the personal resource bar", combat = "the cast bar and damage meter", cdm = "the Cooldown Manager", chat = "the chat",
	map = "the minimap and quest tracker", extras = "the tooltip" }

-- A game setting's value now, or nil (a secret or an unknown name).
local function CVarNow(name)
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	local ok, value = pcall(get, name)
	if not ok or value == nil or (issecretvalue and issecretvalue(value)) then return nil end
	return tostring(value)
end

-- Overview's switches and the game settings (the user, 2026-10-23: "..."): an
-- Interface category a switch turned off puts the game settings Spookie's setup wrote for its setup group - still at
-- Spookie's value - back to the player's own (Original UI); turned on again, Spookie's go back where the player's own
-- still are. A value the player changed since is theirs and stays. Only after Spookie's setup and with Original UI
-- kept; in combat it waits for the end of it. before / after: { [category key] = on } (MenuSwitches.lua FollowCVars).
local CATEGORY_GROUP = { units = "units", bars = "bars", nameplates = "nameplates", combat = "combat", map = "map", qol = "qol" }
local cvarsWaiting -- { [group] = on } kept in combat
local cvarWatch
local function WriteGroupCVars(wanted)
	local pkg = ns.Package and ns.Package.Spookie and ns.Package.Spookie()
	local O = ns.Original
	local mine = O and O.Exists and O.Exists() and O.Package and O.Package()
	if not (pkg and type(pkg.cvars) == "table" and type(mine) == "table" and type(mine.cvars) == "table") then return 0 end
	local G = ns.Data.SetupGroups
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local count = 0
	for name, spookie in pairs(pkg.cvars) do
		local on = wanted[G.CVarGroup(name)]
		local own = mine.cvars[name]
		if on ~= nil and own ~= nil and own ~= spookie then
			local now = CVarNow(name)
			local from, to = (on and own or spookie), (on and spookie or own)
			if now == tostring(from) and pcall(set, name, to) then count = count + 1 end
		end
	end
	return count
end
function Setup.SyncCategoryCVars(before, after)
	if ns.SetupChoice() ~= "spookie" or type(before) ~= "table" or type(after) ~= "table" then return 0 end
	local wanted
	for key, group in pairs(CATEGORY_GROUP) do
		if before[key] ~= nil and after[key] ~= nil and before[key] ~= after[key] then
			wanted = wanted or {}
			wanted[group] = after[key]
		end
	end
	if not wanted then return 0 end
	if InCombatLockdown() then
		cvarsWaiting = cvarsWaiting or {}
		for group, on in pairs(wanted) do cvarsWaiting[group] = on end
		if not cvarWatch then
			cvarWatch = CreateFrame("Frame")
			cvarWatch:SetScript("OnEvent", Guard(function(self)
				self:UnregisterAllEvents()
				local waiting = cvarsWaiting
				cvarsWaiting = nil
				if waiting then WriteGroupCVars(waiting) end
			end))
		end
		cvarWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
		return 0
	end
	return WriteGroupCVars(wanted)
end

function Setup.PartsSelection(info, on)
	local sel = { parts = {}, groups = {} }
	local function Ticked(key) return on[key] and info.leaves[key] ~= nil and not info.leaves[key].dead end
	local G = ns.Data.SetupGroups
	for _, leaf in ipairs(GROUP_LEAVES) do
		if Ticked(leaf.key) then
			sel.groups[leaf.group] = true
			if leaf.group ~= "cdm" then sel.settings = true end -- the Cooldown Manager has places, no SpookieUI settings
		end
	end
	local groups = sel.groups
	-- Game settings: only the ticked groups' (a name in no group is not written; uiScale is a System setting).
	local function CVarsOf(from)
		local out
		for name, value in pairs(from or {}) do
			if groups[G.CVarGroup(name)] then
				out = out or {}
				out[name] = value
			end
		end
		return out
	end
	local pkg = info.pkg
	if not pkg then
		sel.presetCVars = CVarsOf(ns.Data.Preset and ns.Data.Preset.cvars)
		return sel
	end
	local copy = ns.Package.Copy(pkg)
	-- One layout: the ticked groups' places from Spookie's, the unticked groups' Edit Mode systems at Blizzard's default
	-- places (0.99.5's bar cluster, for every group since 0.99.6). No group with places ticked: no layout at all.
	if copy.editMode then
		local anyTicked, names, labels = false, {}, {}
		for _, leaf in ipairs(GROUP_LEAVES) do
			local systems = G.editMode[leaf.group]
			if systems then
				if groups[leaf.group] then
					anyTicked = true
				else
					for _, name in ipairs(systems) do names[#names + 1] = name end
					labels[#labels + 1] = PLACES_WORDS[leaf.group] or leaf.label:lower()
				end
			end
		end
		if not anyTicked then
			copy.editMode = nil
		elseif #names > 0 then
			local default, why = ns.Package.DefaultSystems(copy.editMode, names)
			-- Blizzard's default layout not readable: Spookie's places come along for those, and Start says so.
			if default then copy.editMode = default elseif why ~= "same" then sel.placesKept = labels end
		end
		-- An earlier run's layout is written over, not added to (Package.EditModeAction).
		if copy.editMode then copy.editMode.reuse = true end
	end
	if not groups.chat then copy.chatSizes = nil end
	if not groups.bars then copy.showBars = nil end -- which bars show stays the player's
	copy.cvars = CVarsOf(pkg.cvars)
	-- The UI scale goes with the layout: Spookie's places are set at his scale.
	if copy.editMode then
		for name in pairs(G.layoutCVars) do
			if pkg.cvars and pkg.cvars[name] ~= nil then
				copy.cvars = copy.cvars or {}
				copy.cvars[name] = pkg.cvars[name]
			end
		end
	end
	-- A re-run: an unticked group's game settings an earlier run wrote (still Spookie's) go back to the player's own, as
	-- Original UI kept them before the first run.
	local O = ns.Original
	local mine = O and O.Exists and O.Exists() and O.Package and O.Package()
	mine = type(mine) == "table" and type(mine.cvars) == "table" and mine.cvars or nil
	for name, value in pairs(mine and pkg.cvars or {}) do
		local group = G.CVarGroup(name)
		if group and not groups[group] and mine[name] ~= nil and mine[name] ~= value and CVarNow(name) == value then
			copy.cvars = copy.cvars or {}
			copy.cvars[name] = mine[name]
		end
	end
	local rows = {}
	for _, part in ipairs(PARTS) do
		if part.groups then for _, leaf in ipairs(LeavesOf(part)) do if Ticked(leaf.key) then rows[leaf.key] = true end end end
	end
	local system
	for name, value in pairs(pkg.system or {}) do
		if SYSTEM.Ticked(name, rows) then
			system = system or {}
			system[name] = value
		end
	end
	copy.system = system
	local parts = sel.parts
	parts.editMode = (copy.editMode or copy.chatSizes or copy.showBars) and true or nil
	parts.bars = Ticked("slots") or nil
	parts.macros = Ticked("macros") or nil
	parts.bindings = Ticked("bindings") or nil
	parts.cdm = Ticked("cdm") or nil
	parts.rxp = Ticked("rxp") or nil
	parts.cvars = copy.cvars and true or nil
	parts.system = system and true or nil
	sel.pkg = copy
	sel.outside = next(parts) ~= nil
	return sel
end

-- How many features a choice turns on (spec 2026-10-11 section 6): the registry's tiles with a switch of their own that
-- the choice's base has on (Features.lua F.DefaultOn), not counting another class's. A tile with no switch yet (set on
-- its page) is left out: no choice turns it on or off. Off reads 0 (docs/harness/installer.lua holds it there).
function Setup.FeatureCount(key)
	local F = ns.Features
	if not (F and F.LIST) then return nil end
	local base = ns.BaseOfChoice(key)
	local n = 0
	for _, f in ipairs(F.Tiles()) do
		if F.HasSwitch(f) and not F.WrongClass(f) and F.DefaultOn(f, base) then n = n + 1 end
	end
	return n
end
local function FeatureLine(key, fallback)
	local n = Setup.FeatureCount(key)
	if not n then return { fallback } end
	return { ("%d feature%s"):format(n, n == 1 and "" or "s") }
end

-- The details list of a choice: { text, dim }. The first line of the three setups is how many features it turns on.
function Setup.DetailsList(key)
	if key == "copy" then
		local out = {}
		for _, part in ipairs(COPY_PARTS) do out[#out + 1] = { part.label } end
		return out
	end
	if key == "off" then return { FeatureLine(key, "Nothing"), { "Blizzard's UI as it is", true } } end
	if key == "qol" then
		local out = { FeatureLine(key, "Spookie's conveniences") }
		for _, id in ipairs(QOL_ORDER) do
			local def = ns.modules[id]
			if def and not ns.Same(ns.QolDefaults(def), ns.Defaults(def)) then out[#out + 1] = { type(def.qolLine) == "string" and def.qolLine or def.title } end
		end
		-- What fits the details' height (FillDetails: one row each 18): a longer list ends in "and n more".
		if #out > MAX_DETAILS then
			local more = #out - (MAX_DETAILS - 1)
			for i = #out, MAX_DETAILS, -1 do out[i] = nil end
			out[#out + 1] = { ("and %d more"):format(more), true }
		end
		return out
	end
	local out = { FeatureLine(key, "Every SpookieUI feature") }
	local pkg = ns.Package and ns.Package.Spookie()
	local preset = ns.Data.Preset and ns.Data.Preset.cvars or {}
	if pkg then
		local s = ns.Package.Summary(pkg)
		if s.has.editMode then out[#out + 1] = { "Edit Mode layout" } end
		if s.has.bindings then out[#out + 1] = { "Keybinds" } end
		if s.has.bars then out[#out + 1] = { "Action bars" } end
		-- Blizzard's Cooldown Manager: only in the package of this character's class (Package.Spookie).
		if s.cdmLayouts > 0 then out[#out + 1] = { s.cdm > 0 and Count("Cooldown Manager", s.cdm) or "Cooldown Manager" } end
		local macros, seen = 0, {}
		for _, entry in pairs(pkg.bars or {}) do
			if type(entry) == "table" and entry.k == "macro" then
				local key2 = tostring(entry.n) .. "\0" .. tostring(entry.b)
				if not seen[key2] then seen[key2] = true macros = macros + 1 end
			end
		end
		if macros > 0 then out[#out + 1] = { Count("Macros", macros) } end
		if s.cvars > 0 then out[#out + 1] = { Count("Game settings", s.cvars) } end
	else
		local n = 0
		for _ in pairs(preset) do n = n + 1 end
		if n > 0 then out[#out + 1] = { Count("Game settings", n) } end
		out[#out + 1] = { "Layout, keys, bars: later", true }
	end
	return out
end

--------------------------------------------------------------------------------
-- Marks: the account was set up
--------------------------------------------------------------------------------

local function Mark()
	local launchers = ns.GetDB("launchers")
	if not launchers then return end
	launchers.setupDone = launchers.setupDone or {}
	launchers.setupDone[CharacterKey()] = true
end

-- This character's Blizzard UI was written by a setup run (Spookie's package or another character's copy): only then do
-- Off brings Original UI's layout, keys, bars and game settings back, once (review 0.99.25: a
-- character that only ever chose Off would have had its own later keys and settings written over by an old copy).
-- SpookieUIDB.setupWrote[character] (account-wide: a reset of the launchers' settings keeps it).
local function WroteBlizzard() return type(SpookieUIDB.setupWrote) == "table" and SpookieUIDB.setupWrote[CharacterKey()] == true end
local function SetWroteBlizzard(on)
	SpookieUIDB.setupWrote = type(SpookieUIDB.setupWrote) == "table" and SpookieUIDB.setupWrote or {}
	SpookieUIDB.setupWrote[CharacterKey()] = on and true or nil
end

function Setup.IsDone()
	local launchers = ns.GetDB("launchers")
	return launchers and launchers.setupDone and launchers.setupDone[CharacterKey()] or false
end

local function AnyDone()
	local launchers = ns.GetDB("launchers")
	return launchers and type(launchers.setupDone) == "table" and next(launchers.setupDone) ~= nil or false
end

--------------------------------------------------------------------------------
-- The characters' UIs (the Copy a character choice)
--------------------------------------------------------------------------------

-- This character's whole UI, kept for the account's other characters: at every logout and reload, read only. Only a
-- character that has been set up (a new one's Blizzard defaults are nothing to copy); the newest MAX_COPIES are kept.
function Setup.KeepMine()
	if not (SpookieUIDB and ns.Package and Setup.IsDone()) then return end
	local ok, pkg = pcall(ns.Package.Snapshot, "all")
	if not ok or type(pkg) ~= "table" then return end
	if Setup.liveEditMode then pkg.editMode = Setup.liveEditMode end
	local store = type(SpookieUIDB.characterUI) == "table" and SpookieUIDB.characterUI or {}
	SpookieUIDB.characterUI = store
	store[CharacterKey()] = { name = ns.PlayerName(), class = pkg.class, level = tonumber(UnitLevel("player")), at = time(), pkg = pkg }
	local keys = {}
	for key, entry in pairs(store) do
		if type(entry) == "table" then keys[#keys + 1] = key else store[key] = nil end
	end
	if #keys > MAX_COPIES then
		table.sort(keys, function(a, b) return (tonumber(store[a].at) or 0) > (tonumber(store[b].at) or 0) end)
		for i = MAX_COPIES + 1, #keys do store[keys[i]] = nil end
	end
end

local keeper = CreateFrame("Frame")
keeper:RegisterEvent("PLAYER_LOGOUT")
keeper:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
-- The layout is read when Blizzard's Edit Mode has it (at login and after every change): at PLAYER_LOGOUT it reads as
-- the Modern preset (2026-10-09: a custom layout was kept as Modern).
keeper:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGOUT" then
		-- Both read the UI through Package.Snapshot: the first reads it, the second reuses that read (same frame, same
		-- scope). Nothing taken earlier in this frame (a Load before the reload) counts.
		if ns.Package then pcall(ns.Package.ForgetSnapshot) end
		pcall(Setup.KeepMine)
		if ns.Profiles and ns.Profiles.SaveUI then pcall(ns.Profiles.SaveUI) end -- the profile in use keeps the whole UI
		return
	end
	C_Timer.After(0, function()
		local ok, em = pcall(ns.Package.ReadEditMode)
		if ok and type(em) == "table" then Setup.liveEditMode = em end
	end)
end)

-- The other characters' kept UIs, newest first: { key, name, class, level, at, pkg, profile, main } (pkg unchecked:
-- Package.Validate before use). profile: the profile that character uses (SpookieUIDB.profileOf); main: that is the
-- profile new characters get (Profiles.NewCharacters, what Profiles.Resolve gives a first login).
function Setup.Copies()
	local out = {}
	local store = SpookieUIDB and SpookieUIDB.characterUI
	if type(store) ~= "table" then return out end
	local me = CharacterKey()
	local profileOf = type(SpookieUIDB.profileOf) == "table" and SpookieUIDB.profileOf or {}
	local newChars = ns.Profiles and ns.Profiles.NewCharacters and ns.Profiles.NewCharacters() or nil
	for key, entry in pairs(store) do
		if key ~= me and type(entry) == "table" and type(entry.pkg) == "table" then
			local profile = type(profileOf[key]) == "string" and profileOf[key] or nil
			out[#out + 1] = { key = key, name = type(entry.name) == "string" and entry.name or key, class = entry.class,
				level = tonumber(entry.level), at = tonumber(entry.at) or 0, pkg = entry.pkg,
				profile = profile, main = profile ~= nil and profile == newChars }
		end
	end
	table.sort(out, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.key < b.key end)
	return out
end

-- The character the picker starts on (copies: Setup.Copies, newest first): the one this character follows (Copy a
-- character's Profiles.Follow wrote follows[me].from), else the main (on the new characters' profile; the newest save
-- of those), else the newest save. Returns its key, or nil when there is none.
function Setup.DefaultCopy(copies)
	copies = copies or Setup.Copies()
	local follows = SpookieUIDB and type(SpookieUIDB.follows) == "table" and SpookieUIDB.follows or {}
	local mine = follows[CharacterKey()]
	local followed = type(mine) == "table" and mine.from or nil
	for _, c in ipairs(copies) do if followed ~= nil and c.key == followed then return c.key end end
	for _, c in ipairs(copies) do if c.main then return c.key end end
	return copies[1] and copies[1].key or nil
end

-- "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago".
local function Ago(at)
	local now = time and time() or 0
	local seconds = math.max(0, now - (tonumber(at) or now))
	if seconds < 60 then return "just now" end
	if seconds < 3600 then return math.floor(seconds / 60) .. " min ago" end
	if seconds < 86400 then return math.floor(seconds / 3600) .. " h ago" end
	local days = math.floor(seconds / 86400)
	return days == 1 and "yesterday" or (days .. " days ago")
end
Setup.Ago = Ago

-- The choice in use: "spookie", "qol" or "off".
function Setup.InUse()
	local base = ns.BaseOfChoice(ns.SetupChoice())
	return ns.ChoiceOfBase(base)
end

--------------------------------------------------------------------------------
-- Applying a choice
--------------------------------------------------------------------------------

-- Every module's settings to a base's defaults (records kept), the package's difference on top. groups: { [group] =
-- true }, the setup groups ticked in Spookie's setup (nil: all of them).
local function ResetEvery(base, modules, groups)
	for id, def in pairs(ns.modules) do
		if not ns.WrongClass(def) then
			local db = ns.GetDB(id)
			-- Per-character records (learned pet ranks, flight paths, found quest ids) are kept through a reset.
			local keep = {}
			for key in pairs(ns.RECORDS) do keep[key] = db[key] end
			for key in pairs(db) do db[key] = nil end
			ns.MergeDefaults(db, ns.BaseDefaults(def, base))
			for key, value in pairs(keep) do if value ~= nil then db[key] = value end end
			local changed = modules and modules[id]
			if type(changed) == "table" then
				for key, value in pairs(changed) do
					if ns.Profiles and ns.Profiles.Travels(def, key) then db[key] = ns.Package.Copy(value) end
				end
			end
			-- Spookie's setup with groups unticked (0.99.6): their settings are Off's (Quality of life's outside its own
			-- group, Data/SetupGroups.lua), the ticked groups' Spookie's.
			if groups then
				local off = ns.Defaults(def)
				for key in pairs(db) do
					if not ns.RECORDS[key] then
						local group = ns.SetupGroup(id, key)
						if not (group and groups[group]) then db[key] = ns.Copy(off[key]) end
					end
				end
			end
		end
	end
end

-- Data/Preset.lua's game settings (Spookie's setup without its package; cvars: the ticked ones): written out of combat,
-- no reload needed.
local function ApplyPresetCVars(cvars)
	if not cvars or InCombatLockdown() then return 0 end
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local count = 0
	for name, value in pairs(cvars) do
		if pcall(set, name, value) then count = count + 1 end
	end
	return count
end

-- SpookieUI's settings for a choice (pkg: Spookie's package, its settings over Spookie's defaults; groups: the
-- ticked setup groups, nil for all). Live, no reload.
local function ApplySettings(key, pkg, groups)
	SpookieUIDB.setupChoice = key -- settings added later follow this choice (Core.lua)
	if ns.Profiles and ns.Profiles.BaseChanged then ns.Profiles.BaseChanged() end -- the profile in use takes it as its base
	ResetEvery(ns.BaseOfChoice(key), pkg and pkg.settings and pkg.settings.modules or nil, groups)
	-- New features (Data/NewForYou.lua setup = { spookie = v, qol = v }): a setup made now has them as listed, also
	-- where Spookie's package (frozen, written before the feature) reads the old value (the user, 2026-11-29: "..."). A group left unticked keeps Off's value.
	local base = ns.BaseOfChoice(key)
	local NFYData = ns.Data and ns.Data.NewForYou
	for _, entry in ipairs(NFYData and NFYData.LIST or {}) do
		for _, f in ipairs(entry.features or {}) do
			local want = nil
			if type(f.setup) == "table" then want = f.setup[base] end
			local db = want ~= nil and ns.GetDB(f.module)
			local group = ns.SetupGroup(f.module, f.key)
			if db and (not groups or (group and groups[group])) then db[f.key] = ns.Copy(want) end
		end
	end
	if ns.NewForYou and ns.NewForYou.AnswerAll then ns.NewForYou.AnswerAll() end
	-- The target button's own place (a record, kept by ResetEvery) goes: after a setup it docks by All Objectives again
	-- (the user, 2026-11-25: a second account's old place stayed). One moved after the setup is kept as before.
	local nav = ns.GetDB("navigation")
	if nav then nav.rareButtonPoint = nil end
	if ns.Rares and ns.Rares.ResetPlace then ns.Rares.ResetPlace() end
	-- Spookie's swing timers and range readout are a hunter's (the user, 2026-10-23): any other class gets them off.
	local _, class = UnitClass("player")
	if key == "spookie" and class ~= "HUNTER" then
		local swing = ns.GetDB("swingTimer")
		if swing then swing.enabled, swing.rangeReadout = false, false end
	end
	for _, id in ipairs(ns.moduleOrder) do ns.RefreshModule(id) end -- in module order: lazy modules start in it
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	-- The menu's switch memory is a record (kept by ResetEvery): an On after the setup must not bring back what the
	-- settings were before it (menu v3, MenuSwitches.lua).
	if ns.Menu and ns.Menu.ForgetMemory then ns.Menu.ForgetMemory() end
end
Setup.ApplySettings = ApplySettings

-- Quality of life outside SpookieUI (the user, 2026-11-06: "..."): Spookie's game
-- settings of the "qol" setup group (combined bags, auto loot, quest tracking, ...) and his chat windows' font sizes,
-- as a package of those two only (no layout, keys or bars: frames stay put). nil when there is nothing.
function Setup.QolOutside()
	local G = ns.Data and ns.Data.SetupGroups
	if not G then return nil end
	local spookie = ns.Package and ns.Package.Spookie and ns.Package.Spookie()
	local from = type(spookie) == "table" and spookie.cvars or (ns.Data.Preset and ns.Data.Preset.cvars)
	local out = {}
	for name, value in pairs(type(from) == "table" and from or {}) do
		local picks = ns.Data.QolPicks and ns.Data.QolPicks.cvars
		if G.CVarGroup(name) == "qol" or (picks and picks[name]) then
			out.cvars = out.cvars or {}
			out.cvars[name] = value
		end
	end
	-- Quality of life's own values (Data/QolPicks.lua cvarValues), over Spookie's
	local own = ns.Data.QolPicks and ns.Data.QolPicks.cvarValues
	for name, value in pairs(type(own) == "table" and own or {}) do
		out.cvars = out.cvars or {}
		out.cvars[name] = value
	end
	if type(spookie) == "table" and type(spookie.chatSizes) == "table" and next(spookie.chatSizes) then
		out.chatSizes = ns.Copy(spookie.chatSizes)
	end
	-- Action bars 2-5 shown (the user, 2026-11-24: "..."); 6-8 stay as they are.
	-- GetActionBarToggles' first four are bars 2-5 (bottom left, bottom right, right, right 2).
	local now = ns.Package and ns.Package.ReadBarToggles and ns.Package.ReadBarToggles()
	if now then
		out.showBars = { true, true, true, true, now[5], now[6], now[7] }
	end
	out.emSettings = Setup.QolDamageMeter()
	if not (out.cvars or out.chatSizes or out.showBars or out.emSettings) then return nil end
	return out
end

-- Blizzard's damage meter for Quality of life (the user, 2026-11-25): in the bottom right corner, on any screen, a
-- quarter of the way from its narrowest to its widest (Edit Mode's Frame Width slider: 200-600, stored as the width
-- above 200, Blizzard_EditMode Shared/EditModeSettingDisplayInfo.lua ConvertValueDiffFromMin). Only this frame's place
-- and width, onto the player's own active layout (Package.WriteEmSettings). nil when Edit Mode cannot be read.
Setup.QOL_METER = { width = 300, min = 200, x = -4, y = 4 }
function Setup.QolDamageMeter()
	local EM = C_EditMode
	local sys = Enum and Enum.EditModeSystem and Enum.EditModeSystem.DamageMeter
	local widthSetting = Enum and Enum.EditModeDamageMeterSetting and Enum.EditModeDamageMeterSetting.FrameWidth
	if not (sys and widthSetting and type(EM) == "table" and EM.ConvertLayoutInfoToString) then return nil end
	local m = Setup.QOL_METER
	local layout = { layoutName = "QoL", layoutType = 0, systems = { {
		system = sys, systemIndex = 0, isInDefaultPosition = false,
		anchorInfo = { point = "BOTTOMRIGHT", relativeTo = "UIParent", relativePoint = "BOTTOMRIGHT", offsetX = m.x, offsetY = m.y },
		settings = { { setting = widthSetting, value = m.width - m.min } },
	} } }
	local systems = { { s = sys, p = true } }
	-- The player's buffs and debuffs at Spookie's icon size (the user 2026-11-25): only Edit Mode's Icon Size of the
	-- two aura frames (EditModeSystem.AuraFrame 6, index 0 buffs and 1 debuffs; EditModeAuraFrameSetting.IconSize 5),
	-- read from his layout; their places and every other setting stay the player's.
	local auraSys = Enum.EditModeSystem.AuraFrame
	local sizeSetting = Enum.EditModeAuraFrameSetting and Enum.EditModeAuraFrameSetting.IconSize
	local spookie = ns.Package and ns.Package.Spookie and ns.Package.Spookie()
	local emText = type(spookie) == "table" and type(spookie.editMode) == "table" and spookie.editMode.text
	if auraSys and sizeSetting and type(emText) == "string" and EM.ConvertStringToLayoutInfo then
		local okHis, his = pcall(EM.ConvertStringToLayoutInfo, emText)
		for _, s in ipairs(okHis and type(his) == "table" and type(his.systems) == "table" and his.systems or {}) do
			if type(s) == "table" and s.system == auraSys and (s.systemIndex == 0 or s.systemIndex == 1) and type(s.settings) == "table" then
				for _, entry in ipairs(s.settings) do
					if type(entry) == "table" and entry.setting == sizeSetting and type(entry.value) == "number" then
						layout.systems[#layout.systems + 1] = { system = auraSys, systemIndex = s.systemIndex, isInDefaultPosition = s.isInDefaultPosition,
							anchorInfo = s.anchorInfo, settings = { { setting = sizeSetting, value = entry.value } } }
						systems[#systems + 1] = { s = auraSys, i = s.systemIndex }
					end
				end
			end
		end
	end
	-- The table itself, no text round trip (report 20261129-201349: its values came back empty on the live client).
	return { info = layout, systems = systems }
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local state = { phase = "choose", details = false, lift = 0 }
Setup.state = state

local function Point(frame, x, y) frame:ClearAllPoints() frame:SetPoint("TOPLEFT", window, "TOPLEFT", x, -y) end

-- The window's place: TOP at (x, y) from the screen's centre, written for its scale (a scale tween keeps it there),
-- raised by state.lift while a tall parts list would leave the screen (Lift).
local function Place(dx, dy, scale)
	scale = scale or 1
	window:SetScale(scale)
	window:ClearAllPoints()
	-- (moveX/moveY: where the player dragged it by the header, 0.99.194; kept for the session)
	window:SetPoint("TOP", UIParent, "CENTER", ((dx or 0) + (state.moveX or 0)) / scale,
		(TOP_Y + (dy or 0) + (state.lift or 0) + (state.moveY or 0)) / scale)
end

-- The header drags the window (the user, 2026-11-23: "..."). Dropped, its place is read
-- back as an offset from where Place puts it, so the height changes and the open/close motion keep working from there.
local function MakeDraggable(head)
	window:SetMovable(true)
	if window.SetDontSavePosition then window:SetDontSavePosition(true) end
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", function() window:StartMoving() end)
	head:SetScript("OnDragStop", function()
		window:StopMovingOrSizing()
		local x, top = window:GetCenter(), window:GetTop()
		local cx, cy = UIParent:GetCenter()
		local scale = window:GetScale() or 1
		if x and top and cx and cy then
			state.moveX = x * scale - cx
			state.moveY = top * scale - cy - TOP_Y - (state.lift or 0)
		end
		Place(0, 0, scale)
	end)
end

-- How far the window's top rises for a height: its bottom kept 8 above the screen's bottom, its top at most 8 under
-- the screen's top (spec: the parts list at UI scale 1).
local function Lift(height)
	local screen = UIParent and UIParent.GetHeight and tonumber(UIParent:GetHeight()) or nil
	if not screen or screen <= 0 then return 0 end
	local half = screen / 2
	local need = (height or 0) - TOP_Y - half + 8
	return math.max(0, math.min(need, half - 8 - TOP_Y))
end

local function Fill(tile, colorKey)
	tile.fill:SetColorTexture(Style.Color(colorKey))
end

-- A tile's look for its state (rest, hover, chosen); the filled preview pieces tween their alpha (120 ms).
local function TileLook(tile, animate)
	local chosen = state.chosen == tile.index
	local hover = tile.hovered and state.phase == "choose"
	Fill(tile, chosen and "field" or hover and "panelHi" or "panel")
	tile.edge:SetColor(hover and not chosen and "lineHi" or "line")
	tile.mini.bg:SetColorTexture(Style.Color(chosen and "rail" or "field"))
	local target = chosen and ALPHA_CHOSEN or hover and ALPHA_HOVER or ALPHA_REST
	local from = tile.litAlpha or ALPHA_REST
	local function Set(a)
		tile.litAlpha = a
		for _, tex in ipairs(tile.lit) do tex:SetAlpha(a) end
	end
	if animate and math.abs(from - target) > 0.001 then
		Motion.Run(tile, "lit", 0.12, 0, function(p) Set(from + (target - from) * p) end, nil, Motion.EaseOut)
	else
		Motion.Stop(tile, "lit")
		Set(target)
	end
end

-- The preview's pieces: filled (SpookieUI changes it) at the text colour, outlined (left alone) in `line`.
local function BuildMini(tile, choice)
	local mini = CreateFrame("Frame", nil, tile)
	mini:SetSize(144, 80)
	mini:SetPoint("TOPLEFT", 16, -16)
	mini.bg = Style.Solid(mini, "BACKGROUND", "field")
	mini.bg:SetAllPoints()
	mini.edge = Style.Border(mini, "hair")
	tile.mini, tile.lit = mini, {}
	local mask = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
	for _, group in ipairs(PIECE_ORDER) do
		local lit = choice.lit == "all" or choice.lit[group] == true
		for _, p in ipairs(PIECES[group]) do
			local x, y, w, h, round = p[1], p[2], p[3], p[4], p[5]
			if lit then
				local tex = mini:CreateTexture(nil, "ARTWORK")
				tex:SetPoint("TOPLEFT", x, -y)
				tex:SetSize(w, h)
				tex:SetColorTexture(Style.Color("text"))
				tex:SetAlpha(ALPHA_REST)
				if round then
					local m = mini:CreateMaskTexture()
					m:SetTexture(mask, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
					m:SetAllPoints(tex)
					tex:AddMaskTexture(m)
				end
				tile.lit[#tile.lit + 1] = tex
			elseif round then
				-- An outlined circle: a ring of `line` round the field colour.
				for i, colorKey in ipairs({ "line", "field" }) do
					local tex = mini:CreateTexture(nil, i == 1 and "BORDER" or "ARTWORK")
					tex:SetPoint("TOPLEFT", x + (i - 1), -(y + (i - 1)))
					tex:SetSize(w - (i - 1) * 2, h - (i - 1) * 2)
					tex:SetColorTexture(Style.Color(colorKey))
					local m = mini:CreateMaskTexture()
					m:SetTexture(mask, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
					m:SetAllPoints(tex)
					tex:AddMaskTexture(m)
				end
			else
				local holder = CreateFrame("Frame", nil, mini)
				holder:SetPoint("TOPLEFT", x, -y)
				holder:SetSize(w, h)
				Style.Border(holder, "line")
			end
		end
	end
end

local Pick, ToggleDetails, Start, Close

local function BuildTile(index, choice)
	local tile = CreateFrame("Button", nil, window)
	tile.index, tile.key = index, choice.key
	tile:SetSize(TILE_W, TILE_H)
	Point(tile, TileX(index), TILE_Y)
	tile.fill = tile:CreateTexture(nil, "BACKGROUND")
	tile.fill:SetAllPoints()
	tile.edge = Style.Border(tile, "line")
	BuildMini(tile, choice)
	tile.title = Style.Text(tile, 14, "text")
	tile.title:SetPoint("TOPLEFT", 16, -112)
	tile.title:SetText(choice.title)
	tile.line = Style.Text(tile, 11, "muted")
	tile.line:SetPoint("TOPLEFT", 16, -132)
	tile.line:SetWidth(144)
	tile.line:SetJustifyH("LEFT")
	tile.line:SetJustifyV("TOP")
	tile.line:SetWordWrap(true)
	if tile.line.SetMaxLines then tile.line:SetMaxLines(2) end
	tile.line:SetSpacing(3)
	tile.line:SetText(choice.line)
	-- "In use" on a re-run: the choice the profile in use has.
	tile.chip = CreateFrame("Frame", nil, tile)
	tile.chip:SetSize(38, 14)
	tile.chip:SetFrameLevel(tile:GetFrameLevel() + 3)
	-- Beside the title (the mockup); a title too long for both: the corner (the spec table, -8,-8).
	local roomy = (tile.title:GetStringWidth() or 0) <= TILE_W - 16 - 8 - 38 - 16
	if roomy then tile.chip:SetPoint("TOPRIGHT", -16, -112) else tile.chip:SetPoint("TOPRIGHT", -8, -8) end
	local r, g, b = Style.Color("info")
	local chipFill = tile.chip:CreateTexture(nil, "ARTWORK")
	chipFill:SetAllPoints()
	chipFill:SetColorTexture(r, g, b, 0.14)
	tile.chip.text = Style.Text(tile.chip, 11, "info")
	tile.chip.text:SetPoint("CENTER", 0, 0)
	tile.chip.text:SetText("In use")
	tile.chip:Hide()
	tile:SetScript("OnEnter", function(self) self.hovered = true TileLook(self, true) end)
	tile:SetScript("OnLeave", function(self) self.hovered = false TileLook(self, true) end)
	tile:SetScript("OnClick", Guard(function(self) Pick(self.key) end))
	TileLook(tile, false)
	return tile
end

-- Copy a character's details: with the choice chosen, the saved characters to copy from over the first three columns
-- (one 18-unit row each, as the details lists: class icon, name in class colour, a Main tag, level, profile, when it
-- was saved; the picked row on `field` with the cyan edge, as the Profiles list), and under the fourth tile a tick per
-- part (the picked character named over them while another choice is chosen). A part the source does not have, or
-- action bars and the Cooldown Manager from another class, cannot be ticked; another class is said in one line under
-- the lists (where Original UI's line is otherwise).
local LIST_HEAD_Y, LIST_ROW_Y, LIST_ROW_H = 7, 22, 18
local LIST_LEVEL_X, LIST_PROFILE_X, LIST_PROFILE_W = 230, 300, 170
local SAVED_TEXT = "Original UI keeps your settings, layout, keybinds, bars, macros and game settings."

local function CopySource()
	local copies = window and window.copies
	if not copies then return nil end
	for _, c in ipairs(copies) do if c.key == state.copyKey then return c end end
	return copies[1]
end

local function CopyChosen() return INDEX.copy ~= nil and state.chosen == INDEX.copy end

-- The class icon of a list row: Blizzard's class atlas ("classicon-hunter", as the damage meter and threat list use),
-- nothing when the client has no such atlas.
local function ClassIcon(texture, class)
	local atlas = type(class) == "string" and ("classicon-" .. class:lower()) or nil
	local ok, info = false, nil
	if atlas and C_Texture and C_Texture.GetAtlasInfo then ok, info = pcall(C_Texture.GetAtlasInfo, atlas) end
	if ok and info then
		texture:SetAtlas(atlas)
		texture:SetTexCoord(0.06, 0.94, 0.06, 0.94)
		texture:Show()
	else
		texture:Hide()
	end
end

-- A profile as the list says it: Original UI while it is the restored, unchanged one (as the Profiles list).
local function ProfileLabel(name)
	local P = ns.Profiles
	if not name then return "-" end
	if P and P.IsPristine and P.IsPristine(name) then return ns.Original and ns.Original.NAME or "Original UI" end
	return P and P.SafeName and P.SafeName(name) or tostring(name)
end

local function CopyUsable(src, key)
	if not (src and src.pkg[key] ~= nil) then return false end
	if key == "bars" then
		local _, class = UnitClass("player")
		return src.class ~= nil and src.class == class
	end
	-- The Cooldown Manager is a class's own spells, like the bars.
	if key == "cdm" then return ns.CDM ~= nil and ns.CDM.SameClass(src.pkg.cdm) end
	return true
end

-- The ticked parts of the source: { settings, editMode, bindings, macros, bars, cvars }.
local function CopyParts(src)
	local parts = {}
	for _, part in ipairs(COPY_PARTS) do
		if CopyUsable(src, part.key) and state.copyParts[part.key] ~= false then parts[part.key] = true end
	end
	return parts
end

-- Another class than this character's: its action bars and Cooldown Manager are not copied (CopyUsable).
local function OtherClass(src)
	local _, class = UnitClass("player")
	return src ~= nil and src.class ~= nil and src.class ~= class
end

local function RefreshCopy()
	local box = window and window.copyBox
	if not box then return end
	local src = CopySource()
	local chosen = CopyChosen()
	if src then window.tiles[INDEX.copy].line:SetText(("Your UI from %s, as you left it."):format(src.name)) end
	-- The characters to copy from: only with the choice chosen (the other choices' lists are there otherwise).
	local list = box.list
	list:SetShown(chosen)
	for i, row in ipairs(list.rows) do
		local c = window.copies[i]
		row.copy = c
		row:SetShown(c ~= nil)
		if c then
			local picked = src ~= nil and c.key == src.key
			row.fill:SetShown(picked)
			row.edge:SetShown(picked)
			row.hover:SetShown(row.hovered and not picked or false)
			ClassIcon(row.icon, c.class)
			row.name:SetText(c.name)
			row.name:SetTextColor(ns.ClassColor(c.class, Style.Color("text")))
			row.main:SetShown(c.main and true or false)
			row.level:SetText(c.level and tostring(c.level) or "-")
			row.profile:SetText(ProfileLabel(c.profile))
			row.age:SetText(c.at > 0 and Ago(c.at) or "-")
		end
	end
	-- The parts: named after the source while another choice is chosen (the list says it otherwise).
	box.head:SetText(chosen and "What to copy" or (src and ("From " .. src.name) or ""))
	for _, row in ipairs(box.rows) do
		local key = row.part.key
		local usable = CopyUsable(src, key)
		row.check:SetEnabled(usable)
		row.check:SetValue(usable and state.copyParts[key] ~= false)
		local label = row.part.label
		if src and (key == "bars" or key == "cdm") and src.pkg[key] ~= nil and not usable then label = label .. (" |cff%sother class|r"):format(MUTED_HEX) end
		row.label:SetText(label)
		row.label:SetTextColor(Style.Color(usable and "text" or "faint"))
	end
	-- Another class, in one line under the lists (Original UI's line there otherwise: the reassurance line says it too).
	local saved = window.detailsInner.saved
	if chosen and OtherClass(src) then
		saved:SetText(("%s is another class: action bars and Cooldown Manager are not copied."):format(src.name))
		saved:SetTextColor(Style.Color("attention"))
	else
		saved:SetText(SAVED_TEXT)
		saved:SetTextColor(Style.Color("muted"))
	end
end

-- Picking a character in the list: kept while the window stays open.
local function ChooseCopy(key)
	if not (window and window.copies and state.phase == "choose") then return end
	for _, c in ipairs(window.copies) do
		if c.key == key then
			state.copyKey = key
			RefreshCopy()
			return true
		end
	end
	return false
end
Setup.ChooseCopy = function(key) return ChooseCopy(key) end

local function BuildCopyList(inner)
	local list = CreateFrame("Frame", nil, inner)
	local width = TileX(INDEX.copy) - 12 - 24 -- the first three columns, edge to edge
	list:SetPoint("TOPLEFT", 24, 0)
	list:SetSize(width, LIST_ROW_Y + MAX_COPIES * LIST_ROW_H)
	list:Hide()
	local function Head(text, x, right)
		local fs = Style.Text(list, 11, "muted")
		if right then fs:SetPoint("TOPRIGHT", -12, -LIST_HEAD_Y) else fs:SetPoint("TOPLEFT", x, -LIST_HEAD_Y) end
		fs:SetText(text)
		return fs
	end
	Head("Copy from", 16)
	Head("Level", LIST_LEVEL_X)
	Head("Profile", LIST_PROFILE_X)
	Head("Saved", nil, true)
	list.rows = {}
	for i = 1, MAX_COPIES do
		local row = CreateFrame("Button", nil, list)
		row:SetSize(width, LIST_ROW_H)
		row:SetPoint("TOPLEFT", 0, -(LIST_ROW_Y + (i - 1) * LIST_ROW_H))
		row:RegisterForClicks("LeftButtonUp")
		row.fill = Style.Solid(row, "BACKGROUND", "field")
		row.fill:SetAllPoints()
		row.fill:Hide()
		row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
		row.hover:SetAllPoints()
		row.hover:Hide()
		row.edge = Style.Border(row, "accent", "OVERLAY")
		row.edge:SetShown(false)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(14, 14)
		row.icon:SetPoint("LEFT", 16, 0)
		row.name = Style.Text(row, 12, "text")
		row.name:SetPoint("LEFT", 36, 0)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		-- Main: the character on the profile new characters get (DESIGN.md's locked tag: a 1-unit outline at 0.28 white,
		-- muted 11).
		row.main = CreateFrame("Frame", nil, row)
		row.main:SetSize(34, 14)
		row.main:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
		Style.Border(row.main, "line"):SetRGBA(1, 1, 1, 0.28)
		row.main.text = Style.Text(row.main, 11, "muted")
		row.main.text:SetPoint("CENTER", 0, 0)
		row.main.text:SetText("Main")
		row.main:Hide()
		row.level = Style.Text(row, 12, "muted")
		row.level:SetPoint("LEFT", LIST_LEVEL_X, 0)
		row.profile = Style.Text(row, 12, "text")
		row.profile:SetPoint("LEFT", LIST_PROFILE_X, 0)
		row.profile:SetWidth(LIST_PROFILE_W)
		row.profile:SetJustifyH("LEFT")
		row.profile:SetWordWrap(false)
		row.age = Style.Text(row, 12, "muted")
		row.age:SetPoint("RIGHT", -12, 0)
		row.age:SetJustifyH("RIGHT")
		row:SetScript("OnEnter", function(self)
			self.hovered = true
			self.hover:SetShown(not self.fill:IsShown())
		end)
		row:SetScript("OnLeave", function(self)
			self.hovered = false
			self.hover:Hide()
		end)
		row:SetScript("OnClick", Guard(function(self) if self.copy then ChooseCopy(self.copy.key) end end))
		row:Hide()
		list.rows[i] = row
	end
	return list
end

local function BuildCopyColumn(inner)
	local box = CreateFrame("Frame", nil, inner)
	box:SetPoint("TOPLEFT", TileX(INDEX.copy) + 16, 0)
	box:SetSize(TILE_W - 16, LIST_ROW_Y + #COPY_PARTS * LIST_ROW_H)
	window.copyBox = box
	box.head = Style.Text(box, 11, "muted")
	box.head:SetPoint("TOPLEFT", 0, -LIST_HEAD_Y)
	box.head:SetWidth(TILE_W - 16)
	box.head:SetJustifyH("LEFT")
	box.head:SetWordWrap(false)
	box.rows = {}
	for k, part in ipairs(COPY_PARTS) do
		local row = { part = part }
		row.check = Widgets.Checkbox(box, { onChange = function(value) state.copyParts[part.key] = value end })
		row.check:SetPoint("TOPLEFT", 0, -(LIST_ROW_Y + (k - 1) * LIST_ROW_H + 2))
		row.label = Style.Text(box, 12, "text")
		row.label:SetPoint("LEFT", row.check, "RIGHT", 6, 0)
		row.label:SetWordWrap(false)
		box.rows[k] = row
	end
	box.list = BuildCopyList(inner)
end

-- The details: one column under each tile, the list of what that choice changes; the saved parts last. With Copy a
-- character chosen its list of characters takes the first three columns instead (RefreshCopy).
local function FillDetails()
	local inner = window.detailsInner
	for _, fs in ipairs(inner.rows or {}) do fs:Hide() end
	inner.rows = inner.rows or {}
	local used = 0
	local copying = CopyChosen()
	for index, choice in ipairs(CHOICES) do
		for k, item in ipairs((choice.key == "copy" or copying) and {} or Setup.DetailsList(choice.key)) do
			used = used + 1
			local fs = inner.rows[used]
			if not fs then
				fs = Style.Text(inner, 12, "text")
				fs:SetJustifyH("LEFT")
				fs:SetWordWrap(false)
				inner.rows[used] = fs
			end
			Style.SetFont(fs, Style.UI_FONT, item[2] and 11 or 12, "")
			fs:SetTextColor(Style.Color(item[2] and "faint" or "text"))
			fs:ClearAllPoints()
			fs:SetPoint("TOPLEFT", TileX(index) + 16, -(4 + (k - 1) * 18 + 3))
			fs:SetWidth(TILE_W - 16)
			fs:SetText(item[1])
			fs:Show()
		end
	end
	RefreshCopy()
end

--------------------------------------------------------------------------------
-- Spookie's setup's details: the parts list (spec "Geometry", UI units; the details start at DETAILS_Y)
--------------------------------------------------------------------------------
-- Header "What to copy" (11 muted at 24,-7); the parts in a clipped viewport at 24,-22, V high (the content clamped to
-- 168..236, scrolled beyond, a 3-wide `lineHi` thumb at its right edge); All settings pinned 8 under it with a `line`
-- rule 5 above. Details height 66 + V. A part row 24 high: `hair` rule on top (not the first), box at 8, name at 30,
-- note ending 32 from the right, chevron (ChatFrameExpandArrow, desaturated `muted` at 0.6, 1 under the pointer) 22
-- from the right. Children one step in, three columns at 30 / 204 / 378, rows 20, block 2 + rows x 20 + 6; System
-- settings: Graphics at 30, Sound at 292 with Performance 8 under it, the footnote under the longest column.
-- Motion: open a part 280 ms ease-out (the rows below, V, the window and the scroll glide in one tween; the children
-- fade in 200 ms after 60; the chevron turns in 220), fold only 200 ms (children out 100 ms ease-in); ticks, counts and
-- the summary at once; the All row's band 120 ms; hover 120 ms.
local ROW_H, KID_H, V_MIN, V_MAX, LIST_Y = 24, 20, 168, 236, 22
local COL_X = { 30, 204, 378 }
local SYS_LEFT, SYS_RIGHT = 30, 292
local CHEVRON_ART = "Interface\\ChatFrame\\ChatFrameExpandArrow"

local function PartsMode() return state.chosen ~= nil and CHOICES[state.chosen] ~= nil and CHOICES[state.chosen].key == "spookie" end
Setup.PartsMode = function() return PartsMode() end
local function ListW() return WIDTH - 48 end
local function HexOf(colorKey) return ns.Hex(Style.Color(colorKey)) end

-- GameTooltip beside the window (its right edge + 8, level with the row): never over the list it explains. Where the
-- screen has no room on the right for it, beside the left edge; with room on neither side (the window wide on a small
-- screen), over the window's top edge in the row's column, or under its bottom edge. A window that leaves no room
-- around it at all (Spookie's parts open on a 1024 x 768 screen) gets the tip under the row, or over it, inside the
-- window: over the list then, never over the row (0.99.115, the layout lint: on a 1024-wide screen the tip went off the
-- right and was clamped back over the row it explains). Placed once it is shown, from its own size.
local TIP_GAP = 8
local function Edge(frame, name)
	local ok, value = pcall(frame[name], frame)
	if not ok or type(value) ~= "number" or (issecretvalue and issecretvalue(value)) then return nil end
	return value
end
local function ShowTip(owner, lines)
	if not (GameTooltip and type(lines) == "table" and lines[1]) then return end
	GameTooltip:SetOwner(window, "ANCHOR_NONE")
	GameTooltip:SetText(lines[1], 1, 1, 1)
	for i, colorKey in ipairs({ "text", "muted" }) do
		local line = lines[i + 1]
		if line then
			local r, g, b = Style.Color(colorKey)
			GameTooltip:AddLine(line, r, g, b, true)
		end
	end
	GameTooltip:Show()
	GameTooltip:ClearAllPoints()
	local right, left, top, bottom = Edge(window, "GetRight"), Edge(window, "GetLeft"), Edge(window, "GetTop"), Edge(window, "GetBottom")
	local ownerLeft, ownerBottom = Edge(owner, "GetLeft"), Edge(owner, "GetBottom")
	local scale, uiScale = Edge(window, "GetEffectiveScale"), Edge(UIParent, "GetEffectiveScale")
	local screenR, screenT = Edge(UIParent, "GetRight"), Edge(UIParent, "GetTop")
	local tipW, tipH = Edge(GameTooltip, "GetWidth"), Edge(GameTooltip, "GetHeight")
	-- (owner.tipAvoid: what the tip keeps off - the window, or only the row when nothing around the window has room;
	-- docs/harness/layoutlint.lua checks it)
	owner.tipAvoid = { window }
	if not (right and left and top and bottom and ownerLeft and ownerBottom and scale and uiScale and uiScale > 0 and screenR and screenT and tipW and tipH) then
		GameTooltip:SetPoint("TOPLEFT", owner, "TOPRIGHT", WIDTH - (owner.rightX or WIDTH - 24) + TIP_GAP, 4)
		return
	end
	local k = scale / uiScale -- the window's units in UIParent's (the tip's)
	if right * k + TIP_GAP + tipW <= screenR then
		GameTooltip:SetPoint("TOPLEFT", owner, "TOPRIGHT", WIDTH - (owner.rightX or WIDTH - 24) + TIP_GAP, 4)
	elseif left * k - TIP_GAP - tipW >= 0 then
		GameTooltip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -(ownerLeft - left + TIP_GAP), 4)
	elseif top * k + TIP_GAP + tipH <= screenT then
		GameTooltip:SetPoint("BOTTOMLEFT", window, "TOPLEFT", ownerLeft - left, TIP_GAP)
	elseif bottom * k - TIP_GAP - tipH >= 0 then
		GameTooltip:SetPoint("TOPLEFT", window, "BOTTOMLEFT", ownerLeft - left, -TIP_GAP)
	else
		owner.tipAvoid = nil
		if ownerBottom * k - 2 - tipH >= 0 then
			GameTooltip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
		else
			GameTooltip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 2)
		end
	end
end
local function HideTip()
	if GameTooltip and GameTooltip.GetOwner and GameTooltip:GetOwner() == window then GameTooltip:Hide() end
end

-- A row's hover band (`panelHi`, 120 ms); the chevron at 1 under the pointer.
local function Hover(frame, on)
	frame.hovered = on
	local band, to = frame.band, (on and not frame.lit) and 1 or 0
	local from = band:GetAlpha() or 0
	Motion.Run(band, "hover", 0.12, 0, function(p) band:SetAlpha(from + (to - from) * p) end, nil, Motion.EaseOut)
	if frame.chevron then frame.chevron:SetAlpha(on and 1 or 0.6) end
end

local RefreshParts, OpenPart, ToggleAllParts

-- A tick on one leaf (a child's box or row, a part without children).
local function TickLeaf(leaf)
	local info, parts = state.partsInfo, state.parts
	if not (info and parts) or not Usable(info, leaf) then return end
	parts.on[leaf.key] = not parts.on[leaf.key] or nil
	parts.allMem = nil
	RefreshParts()
end

local function TickSet(leaves)
	local info, parts = state.partsInfo, state.parts
	if not (info and parts) then return end
	Setup.ClickSet(info, leaves, parts.on)
	parts.allMem = nil
	RefreshParts()
end

local function Band(frame)
	frame.band = Style.Solid(frame, "BACKGROUND", "panelHi")
	frame.band:SetAllPoints()
	frame.band:SetAlpha(0)
end

-- A child's cell (or a System heading's: group set): box at 4, name at 26, an inline note (11 muted) after the name.
local function BuildCell(inner, leaf, group)
	local cell = CreateFrame("Button", nil, inner)
	cell:SetHeight(KID_H)
	cell:RegisterForClicks("LeftButtonUp")
	cell.leaf, cell.group = leaf, group
	Band(cell)
	local function Enter() Hover(cell, true) if leaf then ShowTip(cell, cell.tip or leaf.tip or { leaf.label }) end end
	local function Leave() Hover(cell, false) HideTip() end
	local function Click() if group then TickSet(group.kids) else TickLeaf(leaf) end end
	cell.check = Widgets.TriCheck(cell, { onClick = Click, onEnter = Enter, onLeave = Leave })
	cell.check:SetPoint("TOPLEFT", 4, -3)
	cell.label = Style.Text(cell, 12, "text")
	cell.label:SetPoint("LEFT", 26, 0)
	cell.label:SetWordWrap(false)
	cell.label:SetText((leaf or group).label)
	cell.inline = Style.Text(cell, 11, "muted")
	cell.inline:SetPoint("LEFT", cell.label, "RIGHT", 6, 0)
	cell.inline:SetWordWrap(false)
	cell:SetScript("OnEnter", Enter)
	cell:SetScript("OnLeave", Leave)
	cell:SetScript("OnClick", Guard(Click))
	return cell
end

local function BuildPartRow(content, part, index)
	local row = CreateFrame("Button", nil, content)
	row:SetHeight(ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row.part, row.index = part, index
	Band(row)
	row.rule = Style.Solid(row, "BORDER", "hair")
	row.rule:SetPoint("TOPLEFT")
	row.rule:SetPoint("TOPRIGHT")
	row.rule:SetHeight(1)
	local folds = part.kids ~= nil or part.groups ~= nil
	local function Enter() Hover(row, true) ShowTip(row, row.tip or part.tip) end
	local function Leave() Hover(row, false) HideTip() end
	row.check = Widgets.TriCheck(row, { onClick = function() TickSet(LeavesOf(part)) end, onEnter = Enter, onLeave = Leave })
	row.check:SetPoint("TOPLEFT", 8, -5)
	row.label = Style.Text(row, 12, "text")
	row.label:SetPoint("LEFT", 30, 0)
	row.label:SetWordWrap(false)
	row.note = Style.Text(row, 11, "muted")
	row.note:SetPoint("RIGHT", -32, 0)
	row.note:SetJustifyH("RIGHT")
	row.note:SetWordWrap(false)
	if folds then
		row.chevron = row:CreateTexture(nil, "ARTWORK")
		row.chevron:SetSize(10, 10)
		row.chevron:SetPoint("RIGHT", -12, 0)
		row.chevron:SetTexture(CHEVRON_ART)
		row.chevron:SetDesaturated(true)
		row.chevron:SetVertexColor(Style.Color("muted"))
		row.chevron:SetAlpha(0.6)
		row.chevron.angle = 0
		-- The children: a clip under the row; its height is the unfold.
		local block = CreateFrame("Frame", nil, content)
		block:SetHeight(0.001)
		block:SetClipsChildren(true)
		block:Hide()
		block.inner = CreateFrame("Frame", nil, block)
		block.inner:SetPoint("TOPLEFT")
		block.inner:SetAlpha(0)
		block.cells = {}
		if part.groups then
			for _, g in ipairs(part.groups) do
				block.cells[#block.cells + 1] = BuildCell(block.inner, nil, g)
				for _, leaf in ipairs(g.kids) do block.cells[#block.cells + 1] = BuildCell(block.inner, leaf) end
			end
			block.foot = Style.Text(block.inner, 11, "muted")
			block.foot:SetWordWrap(false)
			block.foot:SetText("Screen, graphics card and account values are never copied.")
		else
			for _, leaf in ipairs(part.kids) do block.cells[#block.cells + 1] = BuildCell(block.inner, leaf) end
		end
		row.block = block
	end
	row:SetScript("OnEnter", Enter)
	row:SetScript("OnLeave", Leave)
	-- The name area folds and unfolds a part with children; a part without ticks its box.
	row:SetScript("OnClick", Guard(function()
		if folds then OpenPart(part.key) else TickLeaf(part) end
	end))
	return row
end

local function BuildParts()
	local layer = CreateFrame("Frame", nil, window.details)
	layer:SetPoint("TOPLEFT")
	layer:SetSize(WIDTH, 66 + V_MAX)
	layer:SetAlpha(0)
	layer:Hide()
	window.partsLayer = layer
	layer.head = Style.Text(layer, 11, "muted")
	layer.head:SetPoint("TOPLEFT", 24, -7)
	layer.head:SetText("What to copy")
	local view = CreateFrame("Frame", nil, layer)
	view:SetPoint("TOPLEFT", 24, -LIST_Y)
	view:SetSize(ListW(), V_MIN)
	view:SetClipsChildren(true)
	view:EnableMouseWheel(true)
	view:SetScript("OnMouseWheel", Guard(function(_, delta)
		if not state.parts then return end
		state.parts.scroll = (state.parts.scroll or 0) - (delta or 0) * ROW_H
		Setup.Relayout(0)
	end))
	layer.view = view
	local content = CreateFrame("Frame", nil, view)
	content:SetPoint("TOPLEFT")
	content:SetSize(ListW(), 1)
	layer.content = content
	layer.thumb = Style.Solid(layer, "ARTWORK", "lineHi")
	layer.thumb:SetWidth(3)
	layer.thumb:Hide()
	layer.rows = {}
	for index, part in ipairs(PARTS) do layer.rows[part.key] = BuildPartRow(content, part, index) end
	-- All settings: pinned under the list, a `danger` band (0.10) with a 2-unit edge while ticked.
	local all = CreateFrame("Button", nil, layer)
	all:SetSize(ListW(), 28)
	all:RegisterForClicks("LeftButtonUp")
	Band(all)
	all.rule = Style.Solid(layer, "BORDER", "line")
	all.rule:SetHeight(1)
	local r, g, b = Style.Color("danger")
	all.lit = false
	all.litBand = all:CreateTexture(nil, "BACKGROUND", nil, 1)
	all.litBand:SetAllPoints()
	all.litBand:SetColorTexture(r, g, b, 0.10)
	all.litBand:SetAlpha(0)
	all.edge = all:CreateTexture(nil, "ARTWORK")
	all.edge:SetPoint("TOPLEFT")
	all.edge:SetSize(2, 28)
	all.edge:SetColorTexture(r, g, b, 1)
	all.edge:SetAlpha(0)
	local tip = { "All settings", "Every part above, keybinds and system settings too.", "Your own UI stays in Original UI." }
	local function Enter() Hover(all, true) ShowTip(all, tip) end
	local function Leave() Hover(all, false) HideTip() end
	all.check = Widgets.TriCheck(all, { onClick = function() ToggleAllParts() end, onEnter = Enter, onLeave = Leave })
	all.check:SetPoint("TOPLEFT", 8, -7)
	all.label = Style.Text(all, 12, "text")
	all.label:SetPoint("LEFT", 30, 0)
	all.label:SetText("All settings")
	all.note = Style.Text(all, 11, "muted")
	all.note:SetPoint("RIGHT", -32, 0)
	all.note:SetJustifyH("RIGHT")
	all.note:SetWordWrap(false)
	all:SetScript("OnEnter", Enter)
	all:SetScript("OnLeave", Leave)
	all:SetScript("OnClick", Guard(function() ToggleAllParts() end))
	layer.all = all
end

-- A block's height and its cells' places for what is listed (a leaf the package does not hold leaves no gap).
local function ArrangeBlock(row, info)
	local block = row.block
	local listed = {}
	for _, cell in ipairs(block.cells) do
		local shown
		if cell.group then
			shown = false
			for _, leaf in ipairs(cell.group.kids) do if Listed(info, leaf) then shown = true end end
		else
			shown = Listed(info, cell.leaf)
		end
		cell:SetShown(shown)
		listed[cell] = shown
	end
	local function Put(cell, x, y, w)
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", x - 4, -y)
		cell:SetWidth(w)
		cell.rightX = 24 + x - 4 + w
	end
	if row.part.groups then
		-- Graphics at the left; Sound and Performance at the right, Performance 8 under Sound.
		local columns = { gfx = { x = SYS_LEFT, y = 2, w = 250 }, snd = { x = SYS_RIGHT, y = 2, w = 240 }, perf = { x = SYS_RIGHT, y = 2, w = 240 } }
		local bottom, rightY = 0, 2
		local index = 1
		for _, g in ipairs(row.part.groups) do
			local head = block.cells[index]
			local col = columns[g.key] or columns.perf
			local y = g.key == "gfx" and 2 or rightY
			local x = col.x
			index = index + 1
			if listed[head] then
				Put(head, x, y, col.w)
				y = y + KID_H
			end
			for _ = 1, #g.kids do
				local cell = block.cells[index]
				index = index + 1
				if listed[cell] then
					Put(cell, x + 22, y, col.w - 22)
					y = y + KID_H
				end
			end
			if g.key ~= "gfx" and listed[head] then rightY = y + 8 end
			bottom = math.max(bottom, y)
		end
		block.foot:ClearAllPoints()
		block.foot:SetPoint("TOPLEFT", SYS_LEFT, -(bottom + 4))
		row.blockH = bottom + 4 + 14 + 8
	else
		local k = 0
		for _, cell in ipairs(block.cells) do
			if listed[cell] then
				Put(cell, COL_X[k % 3 + 1], 2 + math.floor(k / 3) * KID_H, 170)
				k = k + 1
			end
		end
		row.blockH = 2 + math.ceil(k / 3) * KID_H + 6
	end
	block.inner:SetSize(ListW(), row.blockH)
end

-- Where everything of the list goes now: { rows = { [part] = y }, blocks = { [part] = { top, h } }, content, V,
-- maxScroll } (only listed parts take room; the open part's block its full height).
local function PartsGeo()
	local g = { rows = {}, blocks = {} }
	local layer = window.partsLayer
	local y = 0
	for _, part in ipairs(PARTS) do
		local row = layer.rows[part.key]
		g.rows[part.key] = y
		if row.listed then y = y + ROW_H end
		local h = (row.listed and row.block and state.parts and state.parts.open == part.key) and row.blockH or 0
		g.blocks[part.key] = { top = y, h = h }
		y = y + h
	end
	g.content = y
	g.V = math.max(V_MIN, math.min(V_MAX, y))
	g.maxScroll = math.max(0, y - g.V)
	return g
end

-- The details' height for the page in use: the parts list's, the columns', or none while folded.
local function DetailsHeight(g)
	if not state.details then return 0 end
	if PartsMode() then return 66 + (g or PartsGeo()).V end
	return H_DETAILS
end

-- One frame of the list's geometry (a tween's step or at rest): rows, blocks, viewport, scroll, All row, thumb, the
-- window's and the details' height and the window's lift.
local function ApplyGeo(now)
	window.partsNow = now
	local layer = window.partsLayer
	for _, part in ipairs(PARTS) do
		local row = layer.rows[part.key]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", layer.content, "TOPLEFT", 0, -now.rows[part.key])
		row:SetWidth(ListW())
		row.rightX = WIDTH - 24
		if row.block then
			local b = now.blocks[part.key]
			row.block:ClearAllPoints()
			row.block:SetPoint("TOPLEFT", layer.content, "TOPLEFT", 0, -b.top)
			row.block:SetSize(ListW(), math.max(0.001, b.h))
			row.block:SetShown(b.h > 0.01)
		end
	end
	layer.view:SetSize(ListW(), now.V)
	layer.content:ClearAllPoints()
	layer.content:SetPoint("TOPLEFT", 0, now.scroll)
	layer.content:SetSize(ListW(), math.max(1, now.content))
	layer:SetSize(WIDTH, 66 + V_MAX)
	layer.all:ClearAllPoints()
	layer.all:SetPoint("TOPLEFT", 24, -(LIST_Y + now.V + 8))
	layer.all:SetWidth(ListW())
	layer.all.rule:ClearAllPoints()
	layer.all.rule:SetPoint("TOPLEFT", 24, -(LIST_Y + now.V + 3))
	layer.all.rule:SetWidth(ListW())
	if now.maxScroll > 0.5 then
		local thumbH = math.floor(now.V * now.V / math.max(now.content, now.V) + 0.5)
		local thumbY = LIST_Y + math.floor((now.V - thumbH) * math.min(1, now.scroll / now.maxScroll) + 0.5)
		layer.thumb:ClearAllPoints()
		layer.thumb:SetPoint("TOPLEFT", 24 + ListW() - 3, -thumbY)
		layer.thumb:SetHeight(thumbH)
		layer.thumb:Show()
	else
		layer.thumb:Hide()
	end
	if now.H then
		window:SetSize(WIDTH, now.H)
		window.details:SetSize(WIDTH, math.max(0.001, now.D))
		if math.abs((state.lift or 0) - now.lift) > 0.01 then
			state.lift = now.lift
			Place(0, 0, window:GetScale() or 1)
		end
	end
end

local function Mix(from, to, p)
	local out = { rows = {}, blocks = {} }
	for key, y in pairs(to.rows) do out.rows[key] = (from.rows[key] or y) + (y - (from.rows[key] or y)) * p end
	for key, b in pairs(to.blocks) do
		local f = from.blocks[key] or b
		out.blocks[key] = { top = f.top + (b.top - f.top) * p, h = f.h + (b.h - f.h) * p }
	end
	for _, k in ipairs({ "content", "V", "maxScroll", "scroll", "H", "D", "lift" }) do
		if to[k] then out[k] = (from[k] or to[k]) + (to[k] - (from[k] or to[k])) * p end
	end
	return out
end

-- The list, the details and the window to where they belong now: at once (duration 0 / nil), or in one tween (an
-- unfold, a fold, the details opening or closing, a tile change); a tween under way goes on from where it is.
-- opened: a part was opened - the scroll brings it into view (its whole block if it fits, its row never above the top).
function Setup.Relayout(duration, opened)
	if not (window and window.partsLayer) then return end
	local g = PartsGeo()
	local scroll = math.max(0, math.min((state.parts and state.parts.scroll) or 0, g.maxScroll))
	if opened and g.blocks[opened] then
		local top, bottom = g.rows[opened], g.blocks[opened].top + g.blocks[opened].h
		if bottom > scroll + g.V then scroll = math.min(top, bottom - g.V) end
		if top < scroll then scroll = top end
		scroll = math.max(0, math.min(scroll, g.maxScroll))
	end
	if state.parts then state.parts.scroll = scroll end
	g.scroll = scroll
	local D = DetailsHeight(g)
	if state.phase == "choose" then g.H, g.D, g.lift = H_CHOOSE + D, D, Lift(H_CHOOSE + D) end
	local from = window.partsNow
	if not (duration and duration > 0) or not from then
		Motion.Stop(window, "height")
		ApplyGeo(g)
		return
	end
	if not from.H then from.H, from.D, from.lift = window:GetHeight() or g.H, window.details:GetHeight() or g.D, state.lift or 0 end
	Motion.Run(window, "height", duration, 0, function(p) ApplyGeo(Mix(from, g, p)) end, nil, Motion.EaseOut)
end

-- A block's children in (200 ms after 60) or out (100 ms ease-in); the chevron turns (220 ms).
local function FadeBlock(row, open, animate)
	local inner, chevron = row.block.inner, row.chevron
	local from = inner:GetAlpha() or 0
	local want = open and -math.pi / 2 or 0
	if not animate then
		Motion.Stop(inner, "fade")
		inner:SetAlpha(open and 1 or 0)
		Motion.Stop(chevron, "turn")
		chevron.angle = want
		chevron:SetRotation(want)
		return
	end
	if open then
		Motion.Run(inner, "fade", 0.2, 0.06, function(p) inner:SetAlpha(from + (1 - from) * p) end, nil, Motion.EaseOut)
	else
		Motion.Run(inner, "fade", 0.1, 0, function(p) inner:SetAlpha(from * (1 - p)) end, nil, EaseIn)
	end
	if chevron.angle ~= want then
		local start = chevron.angle
		Motion.Run(chevron, "turn", 0.22, 0, function(p)
			chevron.angle = start + (want - start) * p
			chevron:SetRotation(chevron.angle)
		end, nil, Motion.EaseOut)
	end
end

-- Open a part (another one folds in the same tween: the menu's accordion), or fold the open one.
function OpenPart(key)
	local parts = state.parts
	if not (parts and window and window.partsLayer) then return end
	local was = parts.open
	if was == key then parts.open = nil else parts.open = key end
	local rows = window.partsLayer.rows
	if was and rows[was] and rows[was].block then FadeBlock(rows[was], false, true) end
	if parts.open and rows[parts.open].block then FadeBlock(rows[parts.open], true, true) end
	Setup.Relayout(parts.open and 0.28 or 0.2, parts.open)
end
Setup.OpenPart = function(key) OpenPart(key) end

function ToggleAllParts()
	local info, parts = state.partsInfo, state.parts
	if not (info and parts) then return end
	Setup.ToggleAll(info, parts)
	RefreshParts()
end
Setup.ToggleAllParts = function() ToggleAllParts() end

-- Something outside SpookieUI's settings is ticked (Start reloads once for it).
local function OutsideTicked(info, on)
	if not info.pkg then return false end
	for _, part in ipairs(PARTS) do
		if part.key ~= "settings" then
			for _, leaf in ipairs(LeavesOf(part)) do if on[leaf.key] and Usable(info, leaf) then return true end end
		end
	end
	return false
end

-- The look of every row from the ticks (at once: no entrance replays, no cascade), then the list's places.
local UpdateFoot
function RefreshParts(animate)
	local layer = window and window.partsLayer
	local info, parts = state.partsInfo, state.parts
	if not (layer and info and parts) then return end
	local on = parts.on
	local first = true
	for _, part in ipairs(PARTS) do
		local row = layer.rows[part.key]
		local leaves = LeavesOf(part)
		local listed = false
		for _, leaf in ipairs(leaves) do if Listed(info, leaf) then listed = true end end
		row.listed = listed
		row:SetShown(listed)
		if listed then
			row.rule:SetShown(not first)
			first = false
			local tri, ticked, usable = Setup.TriState(info, leaves, on)
			row.check:SetState(tri)
			local dead = tri == "dead"
			row.label:SetTextColor(Style.Color(dead and "faint" or "text"))
			local own = not (part.kids or part.groups) and info.leaves[part.key] or nil
			row.label:SetText((own and own.count and not dead) and Count(part.label, own.count) or part.label)
			row.tip = part.tip
			if part.locked == "cdm" and info.pkg and info.pkg.cdm then
				local class = ns.BarSets and ns.BarSets.ClassName(ns.BarSets.PlayerClass())
				row.tip = { part.tip[1], ("Blizzard's Cooldown Manager as Spookie set it up for his %s."):format(class or "class") }
			end
			local note, color = "", "muted"
			if dead then
				-- The reason of its (first) dead leaf: "Hunter only".
				local why = own
				if not why then for _, leaf in ipairs(leaves) do why = why or (info.leaves[leaf.key] and info.leaves[leaf.key].dead and info.leaves[leaf.key]) end end
				note = (why and why.dead) or "not for this class"
				if why and why.tip3 then row.tip = { part.tip[1], part.tip[2], why.tip3 } end
			elseif part.pc or part.optIn then
				-- Keybinds and System settings replace the player's own: off at first, a ticked one says so in danger.
				if tri == "none" then note = part.off or "" else note, color = part.warn or "", "danger" end
			elseif (part.kids or part.groups) and tri == "some" then
				note = ("%d of %d"):format(ticked, usable)
			end
			row.note:SetText(note)
			row.note:SetTextColor(Style.Color(color))
			if row.block then
				ArrangeBlock(row, info)
				for _, cell in ipairs(row.block.cells) do
					if cell.group then
						cell.check:SetState((Setup.TriState(info, cell.group.kids, on)))
					elseif cell:IsShown() then
						local l = info.leaves[cell.leaf.key]
						local cellDead = l.dead ~= nil
						cell.check:SetState(cellDead and "dead" or on[cell.leaf.key] and "all" or "none")
						cell.label:SetTextColor(Style.Color(cellDead and "faint" or "text"))
						cell.label:SetText((l.count and not cellDead) and Count(cell.leaf.label, l.count) or cell.leaf.label)
						cell.inline:SetText(cellDead and l.dead or (cell.leaf.note or ""))
						cell.tip = cellDead and l.tip3 and { cell.leaf.tip and cell.leaf.tip[1] or cell.leaf.label, cell.leaf.tip and cell.leaf.tip[2], l.tip3 } or nil
					end
				end
				if animate == false then FadeBlock(row, parts.open == part.key, false) end
			end
		elseif parts.open == part.key then
			parts.open = nil
		end
	end
	-- All settings: lit while every part is ticked (ticking the last part lights it too); its band and colour 120 ms.
	local all = layer.all
	local lit = Setup.AllTicked(info, on)
	all.check:SetColor(lit and "danger" or "accent")
	all.check:SetState(lit and "all" or "none")
	all.note:SetText(lit and "This copies every setting, including keybinds, graphics and sound, over yours." or "Every part, keybinds, graphics and sound too")
	if lit ~= all.lit then
		all.lit = lit
		local from = all.edge:GetAlpha() or 0
		local to = lit and 1 or 0
		local function Step(p)
			local a = from + (to - from) * p
			all.edge:SetAlpha(a)
			all.litBand:SetAlpha(a)
		end
		if animate == false then Motion.Stop(all, "lit") Step(1) else Motion.Run(all, "lit", 0.12, 0, Step, nil, Motion.EaseOut) end
		if lit then Motion.Stop(all.band, "hover") all.band:SetAlpha(0) end
	end
	all.label:SetTextColor(Style.Color(lit and "danger" or "text"))
	all.note:SetTextColor(Style.Color(lit and "danger" or "muted"))
	-- At rest (a show, a tile change): the places too. A tick never moves anything (a fold under way goes on).
	if animate == false then Setup.Relayout(0) end
	if UpdateFoot and state.phase == "choose" then UpdateFoot(false) end
end
Setup.RefreshParts = function() RefreshParts(false) end

-- The footer's summary for the parts: "17 of 29 parts" (`text`), "All settings" (`danger`) or "Nothing to copy"; and
-- whether anything is ticked and whether Start reloads.
local function PartsSummary()
	local info, parts = state.partsInfo, state.parts
	if not (info and parts) then return nil end
	local n, total = Setup.PartsCount(info, parts.on)
	if n == 0 then return "Nothing to copy", 0, false end
	local text
	if Setup.AllTicked(info, parts.on) then text = HexOf("danger") .. "All settings|r"
	else text = ("%s%d of %d parts|r"):format(HexOf("text"), n, total) end
	return text, n, OutsideTicked(info, parts.on)
end

-- The cross-fade between the parts list and the columns, in place (out 100 ms ease-in, in 200 ms after 60 ms); a
-- layer faded out is hidden (nothing in it takes a click).
local function FadeLayer(frame, on, animate)
	if not frame then return end
	Motion.Stop(frame, "fade")
	if not animate then
		frame:SetAlpha(on and 1 or 0)
		frame:SetShown(on)
		return
	end
	local from = frame:IsShown() and (frame:GetAlpha() or 0) or 0
	if on then
		frame:Show()
		Motion.Run(frame, "fade", 0.2, 0.06, function(p) frame:SetAlpha(from + (1 - from) * p) end, nil, Motion.EaseOut)
	else
		Motion.Run(frame, "fade", 0.1, 0, function(p) frame:SetAlpha(from * (1 - p)) end, function() frame:Hide() end, EaseIn)
	end
end
local function FadeLayers(animate)
	local open = state.details and state.phase == "choose"
	FadeLayer(window.partsLayer, open and PartsMode(), animate)
	FadeLayer(window.detailsInner, open and not PartsMode(), animate)
end

-- The details link: the parts' words while Spookie's setup is chosen.
local function LinkText()
	if PartsMode() then return state.details and "Hide parts" or "Choose parts" end
	return state.details and "Hide details" or "What does this change?"
end

local function SureText()
	local Original = ns.Original
	if state.rerun then
		local made = Original and Original.Exists() and Original.Made()
		if made and made > 0 and date then
			local ok, text = pcall(date, "%d %b", made)
			if ok and type(text) == "string" then
				return ("Original UI from %s is kept. You can always go back."):format((text:gsub("^0", ""))), "ok"
			end
		end
		if Original and Original.Exists() then return "Original UI is kept. You can always go back.", "ok" end
		return "Your UI is not saved as Original UI. Profiles can save it.", "attention"
	end
	return "Your own UI is saved as Original UI first. You can always go back.", "ok"
end

function UpdateFoot(animate)
	local fight = InCombatLockdown()
	local key = state.chosen and CHOICES[state.chosen].key
	local pkg = key == "copy" or (key == "spookie" and ns.Package and ns.Package.Spookie()) or nil
	local Original = ns.Original
	-- Original UI first: Start waits until it is saved (macros may still be arriving after login).
	local saving = not state.preview and Original ~= nil and not Original.Exists() and not Original.Deleted()
	-- Spookie's setup: what its ticked parts come to; nothing ticked, nothing to start.
	local summary, ticked, reloads
	if key == "spookie" then summary, ticked, reloads = PartsSummary() end
	local ready = state.chosen ~= nil and not fight and not state.preview and not state.reloading and not saving and ticked ~= 0
	local start = window.start
	local was = start.ready
	start.ready = ready
	start.text:SetText(state.reloading and "Reloading" or "Start")
	if animate and ready and not was then
		local fr, fg, fb = Style.Color("faint")
		local tr, tg, tb = Style.Color("text")
		Motion.Run(start.text, "color", 0.12, 0, function(p) start.text:SetTextColor(fr + (tr - fr) * p, fg + (tg - fg) * p, fb + (tb - fb) * p) end, nil, Motion.EaseOut)
	else
		Motion.Stop(start.text, "color")
		start.text:SetTextColor(Style.Color(ready and "text" or "faint"))
	end
	local note, color = "", "muted"
	if summary then
		-- "17 of 29 parts · Reloads the interface once"; in combat "17 of 29 parts · After combat" (the list stays usable).
		if fight then note = summary .. " · " .. HexOf("attention") .. "After combat|r"
		elseif state.preview then note = summary .. " · Preview"
		elseif saving then note = "Saving your UI..."
		elseif ticked > 0 and reloads then note = summary .. " · Reloads the interface once"
		else note = summary end
	elseif fight then note, color = "After combat", "attention"
	elseif state.preview then note = "Preview"
	elseif saving then note = "Saving your UI..."
	elseif pkg then note = "Reloads the interface once" end
	window.note:SetText(note)
	window.note:SetTextColor(Style.Color(color))
	local text, sureColor = SureText()
	window.sure.text:SetText(text)
	window.sure.square:SetColorTexture(Style.Color(sureColor))
end

-- The done page's text for a choice (summary: what Spookie's package did, kept over its reload).
local function DoneText(key, summary)
	local lines = DONE[key] or DONE.off
	local result = lines[2]
	if (key == "spookie" or key == "copy") and type(summary) == "table" then
		local parts = {}
		if summary.layout == "added" or summary.layout == "replaced" or summary.layout == "activated" or summary.layout == "same" then parts[#parts + 1] = "Layout" end
		if summary.showBars then parts[#parts + 1] = #parts == 0 and "Bars shown" or "bars shown" end
		if summary.chatSizes then parts[#parts + 1] = #parts == 0 and "Chat text size" or "chat text size" end
		if (summary.keys or 0) > 0 then parts[#parts + 1] = #parts == 0 and "Keybinds" or "keybinds" end
		if (summary.slots or 0) > 0 then parts[#parts + 1] = #parts == 0 and "Bars" or "bars" end
		if summary.cdm == "written" or summary.cdm == "same" then parts[#parts + 1] = "Cooldown Manager" end
		if (summary.macros or 0) > 0 then parts[#parts + 1] = ("%d macro%s"):format(summary.macros, summary.macros == 1 and "" or "s") end
		if (summary.system or 0) > 0 then parts[#parts + 1] = #parts == 0 and "System settings" or "system settings" end
		if #parts == 1 then result = parts[1] .. " in place."
		elseif #parts > 1 then result = table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts] .. " are in place." end
	end
	-- Triple buffering is the one copied value the reload does not apply: Blizzard's panel restarts the graphics for it
	-- (Graphics.lua, Settings.CommitFlag.GxRestart); the game's next start does.
	if type(summary) == "table" and summary.gxRestart then return lines[1], result, "Triple buffering changes the next time the game starts." end
	return lines[1], result, lines[3]
end
Setup.DoneText = DoneText

-- own: { name, from } when the setup gave this character its own profile (its profile was shared, Start).
local function SetDone(key, summary, own)
	local title, result, where = DoneText(key, summary)
	window.doneTitle:SetText(title)
	window.doneResult:SetText(result)
	window.doneWhere:SetText(where)
	local P = ns.Profiles
	if type(own) == "table" and type(own.name) == "string" and type(own.from) == "string" and P and P.SafeName then
		window.doneOwn:SetText(("Own profile now: %s. %s is unchanged."):format(P.SafeName(own.name), P.SafeName(own.from)))
		window.doneOwn:Show()
	else
		window.doneOwn:Hide()
	end
	-- The Original UI line under the own-profile line, however many lines that took.
	local below = window.doneOwn:IsShown() and (80 + math.ceil(window.doneOwn:GetStringHeight() or 14) + 8) or 99
	window.doneSure:ClearAllPoints()
	window.doneSure:SetPoint("TOPLEFT", 12, -math.max(99, below))
	window.doneSquare:ClearAllPoints()
	window.doneSquare:SetPoint("TOPLEFT", 0, -math.max(99, below) - 3)
	local kept = ns.Original and ns.Original.Exists()
	window.doneSure:SetShown(kept and true or false)
	window.doneSquare:SetShown(kept and true or false)
end

local function Build()
	window = CreateFrame("Frame", "SpookieUISetup", UIParent)
	window:SetSize(WIDTH, H_CHOOSE)
	window:SetFrameStrata("FULLSCREEN_DIALOG")
	window:SetToplevel(true)
	window:EnableMouse(true)
	window:SetClampedToScreen(true)
	window:Hide()
	tinsert(UISpecialFrames, "SpookieUISetup") -- Escape closes it
	Place(0, 0, 1)
	Style.Solid(window, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(window, "line", "OVERLAY")

	-- Header: 40 on rail, the logo, the title, x.
	local head = CreateFrame("Frame", nil, window)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(39)
	Style.Solid(head, "BACKGROUND", "rail"):SetAllPoints()
	MakeDraggable(head)
	local logo = head:CreateTexture(nil, "ARTWORK")
	logo:SetSize(20, 20)
	logo:SetPoint("TOPLEFT", 15, -9)
	logo:SetTexture(Style.MEDIA .. "Logo.png")
	window.title = Style.Text(head, 14, "text")
	window.title:SetPoint("LEFT", 43, 0)
	window.title:SetText("SpookieUI setup")
	local close = CreateFrame("Button", nil, head)
	close:SetSize(24, 24)
	close:SetPoint("TOPRIGHT", -7, -7)
	close.text = Style.Text(close, 16, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", Guard(function() Close() end))
	window.close = close
	-- Import (the user, 2026-10-23: "..."): the Profiles page's
	-- import window over this one. What it imports becomes this character's profile and the setup counts as done.
	local import = CreateFrame("Button", nil, head)
	import.text = Style.Text(import, 13, "muted")
	import.text:SetPoint("CENTER")
	import.text:SetText("Import")
	import:SetSize(math.ceil(import.text:GetStringWidth() or 40) + 16, 24)
	import:SetPoint("RIGHT", close, "LEFT", -6, 0)
	import:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	import:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	import:SetScript("OnClick", Guard(function(self)
		local Popups = ns.ProfilePopups
		if not (Popups and Popups.OpenImport) then return end
		Popups.OpenImport(self, { onDone = function(name)
			if name and ns.Profiles and ns.Profiles.Switch then ns.Profiles.Switch(name) end
			Mark()
			Close(true)
		end })
	end))
	window.import = import

	window.question = Style.Text(window, 18, "text")
	Point(window.question, 24, 62)
	window.question:SetText("How do you want to start?")

	window.tiles = {}
	for index, choice in ipairs(CHOICES) do window.tiles[index] = BuildTile(index, choice) end
	-- The one highlight frame, above the tiles: it slides from tile to tile.
	local sel = CreateFrame("Frame", nil, window)
	sel:SetSize(TILE_W, TILE_H)
	sel:SetFrameLevel(window:GetFrameLevel() + 10)
	Style.Border(sel, "accent", "OVERLAY")
	sel:EnableMouse(false)
	sel:SetAlpha(0)
	window.sel = sel

	-- Details: unfold under the tiles.
	local details = CreateFrame("Frame", nil, window)
	details:SetPoint("TOPLEFT", 0, -DETAILS_Y)
	details:SetSize(WIDTH, 0.001)
	details:SetClipsChildren(true)
	window.details = details
	local inner = CreateFrame("Frame", nil, details)
	inner:SetPoint("TOPLEFT")
	inner:SetSize(WIDTH, H_DETAILS)
	window.detailsInner = inner
	local hair = Style.Solid(inner, "BORDER", "hair")
	hair:SetPoint("TOPLEFT", 24, -DETAILS_RULE_Y)
	hair:SetPoint("TOPRIGHT", -24, -DETAILS_RULE_Y)
	hair:SetHeight(1)
	inner.rule = hair
	inner.saved = Style.Text(inner, 11, "muted")
	inner.saved:SetPoint("TOPLEFT", 24, -(DETAILS_RULE_Y + 11))
	inner.saved:SetWordWrap(false)
	inner.saved:SetText(SAVED_TEXT)
	BuildParts() -- Spookie's setup's details: the parts list, in the same place

	-- Reassurance: one line above the footer.
	local sure = CreateFrame("Frame", nil, window)
	sure:SetPoint("BOTTOMLEFT", 0, 62)
	sure:SetSize(WIDTH, 14)
	sure.square = sure:CreateTexture(nil, "ARTWORK")
	sure.square:SetSize(5, 5)
	sure.square:SetPoint("LEFT", 24, 0)
	sure.square:SetColorTexture(Style.Color("ok"))
	sure.text = Style.Text(sure, 11, "muted")
	sure.text:SetPoint("LEFT", 36, 0)
	sure.text:SetWordWrap(false)
	window.sure = sure

	-- Footer: the details link, the note, Start.
	local foot = CreateFrame("Frame", nil, window)
	foot:SetPoint("BOTTOMLEFT")
	foot:SetPoint("BOTTOMRIGHT")
	foot:SetHeight(52)
	local footLine = Style.Solid(foot, "BORDER", "hair")
	footLine:SetPoint("TOPLEFT", 1, 0)
	footLine:SetPoint("TOPRIGHT", -1, 0)
	footLine:SetHeight(1)
	window.foot = foot
	local link = CreateFrame("Button", nil, foot)
	link.text = Style.Text(link, 12, "muted")
	link.text:SetPoint("LEFT")
	link:SetPoint("LEFT", 24, 0)
	link:SetSize(160, 20)
	link:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	link:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	link:SetScript("OnClick", Guard(function() ToggleDetails() end))
	window.link = link
	window.note = Style.Text(foot, 11, "muted")
	window.note:SetPoint("RIGHT", -132, 0)
	window.note:SetJustifyH("RIGHT")
	window.note:SetWordWrap(false)
	local start = Widgets.DefaultButton(foot, "Start", Guard(function() Start() end))
	start:SetSize(96, 26)
	start:SetPoint("RIGHT", -24, 0)
	window.start = start

	-- Done: text beside the chosen tile, Options and Done.
	local done = CreateFrame("Frame", nil, window)
	done:SetPoint("TOPLEFT", 224, -DONE_Y)
	done:SetSize(352, 184)
	done:Hide()
	window.done = done
	window.doneTitle = Style.Text(done, 18, "text")
	window.doneTitle:SetPoint("TOPLEFT", 0, -12)
	window.doneResult = Style.Text(done, 12, "text")
	window.doneResult:SetPoint("TOPLEFT", 0, -42)
	window.doneWhere = Style.Text(done, 12, "muted")
	window.doneWhere:SetPoint("TOPLEFT", 0, -62)
	window.doneOwn = Style.Text(done, 12, "muted") -- the setup gave this character its own profile (SetDone)
	window.doneOwn:SetPoint("TOPLEFT", 0, -80)
	window.doneOwn:Hide()
	window.doneSquare = done:CreateTexture(nil, "ARTWORK")
	window.doneSquare:SetSize(5, 5)
	window.doneSquare:SetPoint("TOPLEFT", 0, -102)
	window.doneSquare:SetColorTexture(Style.Color("ok"))
	window.doneSure = Style.Text(done, 11, "muted")
	window.doneSure:SetPoint("TOPLEFT", 12, -99)
	window.doneSure:SetText("Original UI saved. Go back any time in Profiles.")
	-- Every line held to the done area's width (report 20261129-203914: "..." ran out of the window).
	-- The own-profile line wraps to two lines and the Original UI line moves under it (SetDone).
	for _, fs in ipairs({ window.doneTitle, window.doneResult, window.doneWhere, window.doneOwn, window.doneSure }) do
		fs:SetJustifyH("LEFT")
		fs:SetWidth(fs == window.doneSure and 340 or 352)
		fs:SetWordWrap(fs == window.doneOwn)
	end
	if window.doneOwn.SetMaxLines then window.doneOwn:SetMaxLines(2) end
	local doneFoot = CreateFrame("Frame", nil, window)
	doneFoot:SetPoint("BOTTOMLEFT")
	doneFoot:SetPoint("BOTTOMRIGHT")
	doneFoot:SetHeight(52)
	doneFoot:Hide()
	window.doneFoot = doneFoot
	-- The answers (docs/DESIGN.md 4 "Answers"): Done first as the main button, Options after it.
	window.doneAnswers = Widgets.Answers(doneFoot, { main = "Done", onMain = Guard(function() Close() end), other = "Options",
		onOther = Guard(function()
			Close(true)
			if ns.Panel and ns.Panel.ShowPage then ns.Panel.ShowPage("profiles") end
		end), width = 96, height = 26, gap = 12 })
	window.doneAnswers:SetPoint("RIGHT", -24, 0)
	window.doneButton, window.options = window.doneAnswers.main, window.doneAnswers.other

	-- Combat turns Start off and back on, at rest (nothing moves for combat).
	window.events = CreateFrame("Frame", nil, window)
	window.events:SetScript("OnEvent", Guard(function() if window:IsShown() and state.phase == "choose" then UpdateFoot(false) end end))
	window:SetScript("OnShow", function() window.events:RegisterEvent("PLAYER_REGEN_DISABLED") window.events:RegisterEvent("PLAYER_REGEN_ENABLED") end)
	window:SetScript("OnHide", Guard(function()
		window.events:UnregisterAllEvents()
		HideTip()
		-- A hide alone is no choice (0.99.7): Esc on the way to the game menu's AddOns list, then a reload, had marked a
		-- new character as set up and the window never came back. Only Start or the close button decides (Close).
	end))
end

-- Copy a character: the other characters' UIs read on every show; the fourth tile (the window a tile wider) and its
-- column the first time there is one.
local function AddCopy()
	window.copies = Setup.Copies()
	if #window.copies == 0 or INDEX.copy then return end
	CHOICES[#CHOICES + 1] = COPY
	INDEX.copy = #CHOICES
	WIDTH = TileX(#CHOICES) + TILE_W + 24
	window.tiles[INDEX.copy] = BuildTile(INDEX.copy, COPY)
	window.detailsInner:SetSize(WIDTH, H_DETAILS)
	window.sure:SetSize(WIDTH, 14)
	BuildCopyColumn(window.detailsInner)
end

-- Everything at rest for the choose page (or the done page when state.phase == "done").
local function Layout()
	local doneShown = state.phase == "done"
	Motion.Stop(window, "height")
	state.lift = 0
	window.question:SetAlpha(doneShown and 0 or 1)
	window.sure:SetAlpha(doneShown and 0 or 1)
	window.foot:SetAlpha(1)
	window.foot:SetShown(not doneShown)
	window.import:SetShown(not doneShown and not state.preview)
	window.done:SetShown(doneShown)
	window.done:SetAlpha(1)
	window.done:SetPoint("TOPLEFT", 224, -DONE_Y)
	window.doneFoot:SetShown(doneShown)
	window.doneFoot:SetAlpha(1)
	-- The list's rows and places first (the details' height follows its V), then the window's height and the layers.
	RefreshParts(false)
	Setup.Relayout(0)
	if doneShown then
		window:SetSize(WIDTH, H_DONE)
		window.details:SetSize(WIDTH, 0.001)
	end
	FadeLayers(false)
	window.link.text:SetText(LinkText())
	for index, tile in ipairs(window.tiles) do
		Motion.Stop(tile, "move")
		Motion.Stop(tile, "fade")
		if doneShown then
			tile:SetShown(index == state.chosen)
			Point(tile, DONE_X, DONE_Y)
		else
			tile:Show()
			tile:SetAlpha(1)
			Point(tile, TileX(index), TILE_Y)
		end
		tile:SetAlpha(1)
		tile.chip:SetShown(state.rerun and state.inUse == index and not doneShown)
		tile:EnableMouse(not doneShown)
		TileLook(tile, false)
	end
	Motion.Stop(window.sel, "move")
	Motion.Stop(window.sel, "fade")
	if state.chosen then
		window.sel:SetAlpha(1)
		if doneShown then Point(window.sel, DONE_X, DONE_Y) else Point(window.sel, TileX(state.chosen), TILE_Y) end
	else
		window.sel:SetAlpha(0)
		Point(window.sel, TileX(1), TILE_Y)
	end
	FillDetails()
	RefreshCopy()
	UpdateFoot(false)
end

--------------------------------------------------------------------------------
-- What the player does
--------------------------------------------------------------------------------

-- Picking a tile: the highlight slides from the last tile (160 ms); the first pick fades it in on the clicked tile.
function Pick(key)
	local index = INDEX[key]
	if not (window and index and state.phase == "choose") or state.chosen == index then return end
	local prev = state.chosen
	state.chosen = index
	for _, tile in ipairs(window.tiles) do TileLook(tile, true) end
	local sel = window.sel
	if prev == nil then
		Point(sel, TileX(index), TILE_Y)
		Motion.Run(sel, "fade", 0.12, 0, function(p) sel:SetAlpha(p) end, nil, Motion.EaseOut)
	else
		local from, to = TileX(prev), TileX(index)
		sel:SetAlpha(1)
		Motion.Run(sel, "move", 0.16, 0, function(p) Point(sel, from + (to - from) * p, TILE_Y) end, nil, Motion.EaseOutStrong)
	end
	UpdateFoot(true)
	local wasParts = prev ~= nil and CHOICES[prev].key == "spookie"
	if (key == "copy" or key == "spookie") and not state.details then
		ToggleDetails() -- the characters, or the parts to tick, are in the details
	elseif state.details and (key == "spookie" or wasParts) then
		-- Parts list <-> columns with the details open: a cross-fade in place, the height follows (280 ms).
		if not PartsMode() then FillDetails() end
		FadeLayers(true)
		Setup.Relayout(0.28)
	elseif state.details and (key == "copy" or prev == INDEX.copy) then FillDetails() end -- the list in or out, at rest
	if not state.details then RefreshCopy() end
	window.link.text:SetText(LinkText())
end
Setup.Pick = function(key) Pick(key) end

-- The details unfold under the tiles (280 ms, the lists after 60 ms) and fold (200 ms, lists out in 100 ms). With
-- Spookie's setup chosen they are its parts list (66 + V high).
function ToggleDetails()
	if not (window and state.phase == "choose") then return end
	state.details = not state.details
	local open = state.details
	if open and not PartsMode() then FillDetails() end
	FadeLayers(true)
	Setup.Relayout(open and 0.28 or 0.2)
	window.link.text:SetText(LinkText())
end
Setup.ToggleDetails = function() ToggleDetails() end

-- The done page arriving in one gesture from the choose page: the rest leaves (120 ms), the chosen tile and its highlight
-- glide to the done place with the window's height (280 ms after 60 ms), the done text arrives (200 ms after 180 ms).
local function ToDone(key, summary)
	local index = state.chosen
	state.phase = "done"
	SetDone(key, summary, state.ownProfile)
	local fromH = window:GetHeight() or H_CHOOSE
	local fromD = window.details:GetHeight() or 0
	HideTip()
	if fromD > 0.01 then
		for _, inner in ipairs({ window.detailsInner, window.partsLayer }) do
			if inner:IsShown() then
				local fromA = inner:GetAlpha() or 1
				Motion.Run(inner, "fade", 0.1, 0, function(p) inner:SetAlpha(fromA * (1 - p)) end, function() inner:Hide() end, EaseIn)
			end
		end
	end
	state.details = false
	for i, tile in ipairs(window.tiles) do
		tile:EnableMouse(false)
		tile.chip:Hide()
		if i ~= index then
			Motion.Run(tile, "fade", 0.12, 0, function(p) tile:SetAlpha(1 - p) end, function() tile:Hide() end, Motion.EaseOut)
		end
	end
	for _, part in ipairs({ window.question, window.sure }) do
		Motion.Run(part, "fade", 0.12, 0, function(p) part:SetAlpha(1 - p) end, nil, Motion.EaseOut)
	end
	Motion.Run(window.foot, "fade", 0.12, 0, function(p) window.foot:SetAlpha(1 - p) end, function() window.foot:Hide() end, Motion.EaseOut)
	local tile, sel = window.tiles[index], window.sel
	local fromX = TileX(index)
	Motion.Run(window, "height", 0.28, 0.06, function(p)
		local x, y = fromX + (DONE_X - fromX) * p, TILE_Y + (DONE_Y - TILE_Y) * p
		Point(tile, x, y)
		Point(sel, x, y)
		window:SetSize(WIDTH, fromH + (H_DONE - fromH) * p)
		window.details:SetSize(WIDTH, math.max(0.001, fromD * (1 - p)))
	end, nil, Motion.EaseOut)
	local done, doneFoot = window.done, window.doneFoot
	done:Show()
	doneFoot:Show()
	done:SetAlpha(0)
	doneFoot:SetAlpha(0)
	Motion.Run(done, "fade", 0.2, 0.18, function(p)
		done:SetAlpha(p)
		done:SetPoint("TOPLEFT", 224, -(DONE_Y + 6 * (1 - p)))
	end, nil, Motion.EaseOut)
	Motion.Run(doneFoot, "fade", 0.2, 0.18, function(p) doneFoot:SetAlpha(p) end, nil, Motion.EaseOut)
end

-- Spookie's own places (threat meter, GCD strip, loot feed...) were set on his screen (0.99.5: on a friend's 21:9 the
-- threat meter stayed by the middle while the damage meter went to the edge, over it). The elements whose place the
-- written settings hold (modules: the settings by module; only: function(module, key) true for a setting written, nil =
-- all), to fit to this screen
-- (MoveMode.FitPlaces) once they are built. nil when none, or without the screen size of Spookie's layout.
local function PlacesToFit(modules, only)
	local spookie = ns.Package and ns.Package.Spookie()
	local em = spookie and spookie.editMode
	local M = ns.MoveMode
	if not (M and M.Entries and type(em) == "table" and em.width and em.height and type(modules) == "table") then return nil end
	local keys, any = {}, false
	for key, entry in pairs(M.Entries()) do
		local set = modules[entry.module]
		if type(set) == "table" then
			for _, k in ipairs(entry.keys) do
				if set[k] ~= nil and (not only or only(entry.module, k)) then keys[key], any = true, true end
			end
		end
	end
	return any and { w = em.width, h = em.height, keys = keys } or nil
end

-- Returns how many places were fitted, or nil in combat (not done yet).
local function FitPlaces(fit)
	if type(fit) == "table" and ns.MoveMode and ns.MoveMode.FitPlaces then
		local ok, fitted = pcall(ns.MoveMode.FitPlaces, fit.w, fit.h, fit.keys)
		if not ok then return 0 end
		return fitted
	end
	return 0
end

-- Start (one click): Original UI is there, a re-run's settings land in a profile of its own (OwnForSetup); with
-- Spookie's package its layout, keys, bars, macros and game settings are written and the interface reloads in this click.
function Start()
	if not (window and state.phase == "choose" and state.chosen) or state.preview or state.reloading then return end
	if InCombatLockdown() then UpdateFoot(false) return end
	local key = CHOICES[state.chosen].key
	local Package = ns.Package
	local pkg, parts, what, info, sel
	-- Off brings Original UI's Blizzard parts back where a setup run wrote them (WroteBlizzard). Quality of life never
	-- does (the user, 2026-11-26: a friend's QoL run brought an old Original UI back - bars, layout, UI scale): it only
	-- adds its own settings over the UI the player has now.
	local bringBack = key == "off" and WroteBlizzard() and ns.Original and ns.Original.Exists() and true or false
	if key == "spookie" then
		-- The ticked parts: only those pieces of Spookie's package (Setup.PartsSelection); nothing ticked, nothing starts.
		info = state.partsInfo or Setup.PartsInfo()
		if not state.parts then state.parts = { on = Setup.DefaultParts(info), scroll = 0 } end
		if (Setup.PartsCount(info, state.parts.on)) == 0 then UpdateFoot(false) return end
		sel = Setup.PartsSelection(info, state.parts.on)
		pkg = sel.outside and sel.pkg or nil
		parts, what = sel.parts, "Spookie's setup"
	elseif key == "copy" then
		-- Another character's UI: checked like any package from outside, only the ticked parts.
		local src = CopySource()
		pkg = src and Package and Package.Validate(src.pkg) or nil
		if not pkg then return end
		parts, what = CopyParts(src), src.name .. "'s UI"
		if pkg.editMode then pkg.editMode.exact = true end -- this character's same-named layout is not that one
	end
	-- Quality of life's game settings and chat font sizes (Setup.QolOutside): written after the settings, with Original
	-- UI when that comes back, else on their own.
	local qolOutside = key == "qol" and Setup.QolOutside() or nil
	if pkg or bringBack or qolOutside then -- (Off bringing Original UI back and Quality of life write outside SpookieUI too)
		local why = Package.Blocked()
		if why then
			window.note:SetText(Package.REASONS[why] or "")
			window.note:SetTextColor(Style.Color("attention"))
			return
		end
	end
	-- Quality of life: Target Icons shown in the General chat (the user 2026-11-25; Chat config > Other > Target Icons,
	-- Blizzard_ChatFrameBase ChatFrameMixin:AddMessageGroup, saved by the server through AddChatWindowMessages).
	if key == "qol" then
		-- (the server's own call only: ChatFrame1:AddMessageGroup would write our taint into its messageTypeList; the
		-- chat frame reads the group back from the server at the next reload)
		local add = rawget(_G, "AddChatWindowMessages")
		if type(add) == "function" then pcall(add, 1, "TARGETICONS") end
		-- The Library Books and Sleeping Bag trackers back on the objective tracker (the user 2026-11-25): their dragged
		-- places are records (Core.lua ns.RECORDS), kept by every profile change, so forgotten here; off by the
		-- profile (Data/QolPicks.lua values).
		local nav = ns.GetDB and ns.GetDB("navigation")
		if type(nav) == "table" then nav.booksTrackerPoint, nav.bagTrackerPoint = false, false end
	end
	-- Press feedback.
	local start = window.start
	Motion.Run(start, "press", 0.08, 0, function(p) start:SetScale(0.97 + 0.03 * p) end, nil, Motion.EaseOut)
	-- 1. Original UI: taken when the window opened; once more now if that did not get through yet.
	local Original = ns.Original
	-- Never applied before it exists: a later take would save the already-changed UI as Original UI.
	if Original and not Original.Exists() and not Original.Deleted() then
		Original.Take()
		if not Original.Exists() then UpdateFoot(false) return end
	end
	-- 2. A re-run never overwrites the player's work, and a profile other characters use too is never reset: the
	-- settings land in a new profile of this character's own ("<Character>'s UI", Profiles.OwnForSetup), made just
	-- before they change, and the profile in use stays as it was (0.99.18, the user 2026-10-23: the profile is the
	-- way back; no "..." copy any more). A first run on this character's own profile writes into it.
	local P = ns.Profiles
	local shared = P and P.SharedWith and P.Active() and #P.SharedWith(P.Active()) > 0 or false
	local function Settings(choice, from, only)
		if (shared or state.rerun) and P and P.OwnForSetup then
			local own, was = P.OwnForSetup()
			if own then state.ownProfile = { name = own, from = was } end
		end
		ApplySettings(choice, from, only)
	end
	-- 3. SpookieUI's settings (a copy: the source's, over the base it was set up with; unticked: left as they are;
	-- Spookie's: the ticked groups' modules, none when no group is ticked).
	if key == "spookie" then
		if sel.settings then Settings(key, info.pkg, sel.groups) end
	elseif key ~= "copy" then
		Settings(key, pkg)
	elseif parts.settings and pkg.settings then
		-- 0.83: the source character's own profile, followed (Profiles.Follow); its kept settings when that is gone.
		local src = CopySource()
		if not (P and P.Follow and src and P.Follow(src.key, src.name, pkg)) then
			Settings(ns.ChoiceOfBase(pkg.settings.base) or "spookie", pkg)
		end
	end
	Mark()
	-- Spookie's places fitted to this screen: after the reload when one follows, else once the modules have them.
	local fit
	if key == "spookie" and sel.settings and info.pkg and type(info.pkg.settings) == "table" then
		fit = PlacesToFit(info.pkg.settings.modules, function(id, k) return sel.groups[ns.SetupGroup(id, k)] == true end)
	elseif key == "qol" then
		fit = PlacesToFit(ns.Package and ns.Package.SpookieQol and ns.Package.SpookieQol())
	end
	local function FitSoon()
		if not fit then return end
		local function Try() if FitPlaces(fit) == nil then C_Timer.After(10, Guard(Try)) end end -- in combat: again later
		C_Timer.After(0.5, Guard(Try))
	end
	if sel and sel.placesKept then
		ns.Print(("Blizzard's default layout could not be read, so these keep Spookie's places: %s."):format(table.concat(sel.placesKept, ", ")))
	end
	if key == "spookie" and not info.pkg then ApplyPresetCVars(sel.presetCVars) end
	if key == "spookie" and ns.SmartMacros and not info.pkg and sel.settings then
		ns.Print("smart macros are ready to make: press Create on /spookie > Action bars > Macros (the interface reloads once).")
	end
	-- Off on a character whose setup ran before (0.99.25, the user 2026-10-23: "..."; Quality of
	-- life no longer does, 2026-11-26): Original UI's layout, keys, bars, macros,
	-- Cooldown Manager and game settings come back after the settings above, and the interface reloads in this click.
	-- A first run's Blizzard UI is the player's own already: nothing to bring back.
	if bringBack and not pkg and Original and Original.RestoreAndReload then
		state.reloading = true
		UpdateFoot(false)
		SpookieUIDB.pendingDone = { choice = key, who = CharacterKey(), at = time and time() or 0, own = state.ownProfile, fit = fit }
		-- and this character's own RestedXP Guides settings, when Original UI kept them (Original.KeepRXP)
		if Original.RXP and Original.RXP() then Setup.ApplyRXP(Original.RXP()) end
		local result = Original.RestoreAndReload({ editMode = true, emSettings = true, bindings = true, bars = true, cdm = true, macros = true, cvars = true }, "original")
		if result and result.reloaded then
			SetWroteBlizzard(false) -- the player's own again: a later Off changes only the settings
			SpookieUIDB.pendingDone.summary = result.summary
			return
		end
		SpookieUIDB.pendingDone = nil
		state.reloading = false
	end
	-- Quality of life (any run): only its game settings, chat font sizes, bars 2-5 and meter place over the UI as it is, at
	-- once and with no reload. Not counted as a setup writing Blizzard's UI: a later Off or Quality of life leaves the
	-- player's layout, keys and bars alone.
	if qolOutside and not pkg and ns.Package and ns.Package.ApplyNow then
		local meterWas = C_CVar and C_CVar.GetCVar and C_CVar.GetCVar("damageMeterEnabled")
		local done = ns.Package.ApplyNow(qolOutside)
		-- Report 20261129-190617 (0.99.271): the meter off, Quality of life run again - the cvar turned it on, the layout
		-- was already right ("same"), no reload, and the meter came up in Blizzard's own spot. Turned on now = a reload too.
		local meterOn = meterWas ~= nil and tostring(meterWas) ~= "1" and C_CVar.GetCVar("damageMeterEnabled") == "1"
		if done and done.cvars > 0 then ns.Print(("Quality of life: %d game setting%s set."):format(done.cvars, done.cvars == 1 and "" or "s")) end
		if done and done.showBars then ns.Print("Quality of life: action bars 2-5 shown.") end
		-- The meter's place not written: said once in chat, so a report shows why.
		local em = done and done.emSettings
		if em and em ~= "edited" and em ~= "added" then
			ns.Print(("Quality of life: damage meter not placed (%s)."):format(tostring(em)))
		end
		-- 0.99.268 (friends' QoL runs, 2026-11-29; uisim qolsetup proved it): the meter's place and width are saved into
		-- the layout but Edit Mode only applies a saved layout at a reload - with none, the meter stayed where it was. So
		-- a run that wrote Edit Mode or the bars ends with the same one-click reload as Spookie's setup.
		if done and (done.emSettings == "edited" or done.emSettings == "added" or done.showBars or meterOn) then
			state.reloading = true
			UpdateFoot(false)
			SpookieUIDB.pendingDone = { choice = key, who = CharacterKey(), at = time and time() or 0, own = state.ownProfile, fit = fit }
			ns.Package.Reload()
			return
		end
	end
	-- 4-8. Spookie's package outside SpookieUI, then the reload in this click.
	if pkg then
		state.reloading = true
		UpdateFoot(false)
		-- The player's own system settings about to change go into Original UI first (each name once: the first value).
		if parts.system and pkg.system and Original and Original.KeepSystem then Original.KeepSystem(pkg.system) end
		SpookieUIDB.pendingDone = { choice = key, who = CharacterKey(), at = time and time() or 0, own = state.ownProfile, fit = fit }
		-- RestedXP Guides' settings, written before the reload that saves them (ApplyRXP)
		-- (the player's own kept first in Original UI, once: Restore brings them back)
		if parts.rxp and key == "spookie" and Original and Original.KeepRXP then Original.KeepRXP() end
		local rxp = parts.rxp and key == "spookie" and Setup.ApplyRXP() or 0
		-- The damage meter as Quality of life places it (bottom right, 300 wide): Spookie's layout is frozen from launch
		-- day and leaves the meter at Blizzard's spot (the user, 2026-11-29: "..."). Written
		-- after the layout (Package WriteOutside: editMode, then emSettings), so onto the layout just made active.
		if key == "spookie" and parts.editMode and pkg.editMode and not pkg.emSettings then
			pkg.emSettings = Setup.QolDamageMeter()
			parts.emSettings = pkg.emSettings ~= nil
		end
		local result = Package.ApplyAndReload(pkg, parts, key == "copy" and "restore" or "spookie", what, rxp > 0 and { rxp = rxp } or nil)
		if result and (result.reloaded or result.layout or (result.slots or 0) > 0 or (result.keys or 0) > 0 or (result.cvars or 0) > 0) then SetWroteBlizzard(true) end
		if result and result.reloaded then
			SpookieUIDB.pendingDone.summary = result.summary
			return
		end
		-- Nothing outside needed writing: no reload, the done page as for any choice.
		SpookieUIDB.pendingDone = nil
		state.reloading = false
		FitSoon()
		ToDone(key, result and result.summary)
		return
	end
	FitSoon()
	ToDone(key)
end
Setup.Start = function() Start() end

-- Closing: the first run counts as Off (nothing changed); a re-run drifts back toward its Run button (140 ms ease-in).
function Close(now)
	if not (window and window:IsShown()) then return end
	-- a character not set up yet: its x is Off, whether or not another character was set up (review 0.99.25)
	if not state.preview and state.phase == "choose" and (state.offer or not state.rerun or not Setup.IsDone()) then Mark() end
	if now or Motion.reduced then
		HideTip()
		window:Hide()
		state.lift = 0
		Place(0, 0, 1)
		window:SetAlpha(1)
		return
	end
	local back = state.back
	Motion.Run(window, "show", 0.14, 0, function(p)
		window:SetAlpha(1 - p)
		if back then Place(back.x * 0.5 * p, back.y * 0.5 * p, 1 - 0.02 * p) end
	end, function()
		HideTip()
		window:Hide()
		state.lift = 0
		Place(0, 0, 1)
		window:SetAlpha(1)
	end, EaseIn)
end
Setup.Close = function(now) Close(now) end

-- Where the Run button is from the window's place, 24 % of the way (the re-run's origin).
local function TowardButton(button)
	if not (button and button.GetCenter) then return nil end
	local bx, by = button:GetCenter()
	local ux, uy = UIParent:GetCenter()
	local bs = button.GetEffectiveScale and button:GetEffectiveScale() or 1
	local us = UIParent:GetEffectiveScale() or 1
	if type(bx) ~= "number" or type(by) ~= "number" or type(ux) ~= "number" or type(uy) ~= "number" or us == 0 then return nil end
	bx, by = bx * bs / us - ux, by * bs / us - uy
	local wx, wy = 0, TOP_Y - (window:GetHeight() or H_CHOOSE) / 2
	return { x = math.floor((bx - wx) * 0.24 + 0.5), y = math.floor((by - wy) * 0.24 + 0.5) }
end

-- opts: { from = the Run button (a re-run comes from it), preview = true (Start does nothing: the self-test), done = a
-- choice key (the done page at rest: after the reload Spookie's package asked for), summary }.
function Setup.Show(opts)
	opts = opts or {}
	if not window then Build() end
	AddCopy()
	local Original = ns.Original
	state.preview = opts.preview and true or false
	state.rerun = AnyDone()
	state.reloading = false
	state.details = false
	state.back = nil
	-- "In use" only once this character was set up (report 20261017-032717, a new character: "..." - the settings are the account's, but its layout, bars, macros and game settings never got it).
	state.inUse = state.rerun and Setup.IsDone() and INDEX[Setup.InUse()] or nil
	state.chosen = state.inUse
	-- Spookie's setup (or Copy) in use: its parts (or characters) open at once, as a click on it opens them (the user,
	-- 2026-10-23: "...")
	local inUseKey = state.chosen and CHOICES[state.chosen] and CHOICES[state.chosen].key
	if inUseKey == "spookie" or inUseKey == "copy" then state.details = true end
	state.phase = "choose"
	-- The character to copy from: picked anew on every open (Setup.DefaultCopy), kept while the window stays open.
	state.copyKey, state.copyParts = Setup.DefaultCopy(window.copies), {}
	state.ownProfile = nil
	-- Spookie's parts: read anew on every open (the package of this class), the first ticks Spookie's own.
	state.partsInfo = Setup.PartsInfo()
	state.parts = { on = Setup.DefaultParts(state.partsInfo), open = nil, allMem = nil, scroll = 0 }
	-- A new character on a set-up account (MaybeShow): Copy a character chosen, its parts showing; closing counts as done.
	state.offer = opts.copy and INDEX.copy ~= nil or false
	if state.offer then state.chosen, state.details = INDEX.copy, true end
	if opts.done and INDEX[opts.done] then
		state.phase, state.chosen = "done", INDEX[opts.done]
		SetDone(opts.done, opts.summary, opts.own)
	end
	-- Original UI, silently, before anything is applied: the first time the window opens on an install that has none.
	if not state.preview and Original and not Original.Exists() and not Original.Deleted() then
		local function Saved()
			if not (window:IsShown() and state.phase == "choose") then return end
			UpdateFoot(false)
			-- Still blocked after a minute (combat, the cursor): keep trying while the window is up.
			if not Original.Exists() and not Original.Deleted() then C_Timer.After(2, Guard(function() Original.TakeWhenReady(false, Saved) end)) end
		end
		Original.TakeWhenReady(false, Saved)
	end
	-- Above the options window when that is open.
	local panel = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	window:SetFrameLevel(math.max(60, (panel and panel:GetFrameLevel() or 20) + 40))
	Motion.Stop(window, "show")
	Motion.Stop(window, "height")
	Layout()
	window:SetAlpha(1)
	Place(0, 0, 1)
	window:Show()
	if state.phase == "done" then
		-- After the reload: the window arrives; nothing inside replays.
		Motion.Run(window, "show", 0.2, 0, function(p) window:SetAlpha(p) Place(0, -6 * (1 - p), 1) end, nil, Motion.EaseOut)
		return window
	end
	local back = state.rerun and TowardButton(opts.from) or nil
	if back then
		-- From the Run button: 24 % of the way, scale 0.96 -> 1; the choice in use is shown at rest.
		state.back = back
		Motion.Run(window, "show", 0.2, 0, function(p)
			window:SetAlpha(p)
			Place(back.x * (1 - p), back.y * (1 - p), 0.96 + 0.04 * p)
		end, nil, Motion.EaseOut)
	else
		Motion.Run(window, "show", 0.2, 0, function(p) window:SetAlpha(p) Place(0, -6 * (1 - p), 1) end, nil, Motion.EaseOut)
		if not state.rerun then
			-- First run: the tiles rise after the window, 40 ms apart.
			for index, tile in ipairs(window.tiles) do
				tile:SetAlpha(0)
				local x = TileX(index)
				Motion.Run(tile, "fade", 0.2, 0.06 + (index - 1) * 0.04, function(p)
					tile:SetAlpha(p)
					Point(tile, x, TILE_Y + 6 * (1 - p))
				end, nil, Motion.EaseOut)
			end
		end
	end
	return window
end

function Setup.Window() return window end

-- The game blocks an addon's own ReloadUI even from a fresh click (2026-11-06 BugSack: ADDON_ACTION_BLOCKED Reload()
-- from the Update bars notice's Reload button), but runs /reload from a secure macro button (rulebook: EllesmereUI and
-- EXAMPLE ADDONS/NaowhForever do so on Forever). One such button on UIParent, laid by screen position over the button
-- that should reload (never anchored to it: a protected frame in our windows would lock them in combat), shown only
-- out of combat, hidden as combat starts or the button it covers goes. (The options window lays its own over its
-- header Reload, Panel.LayReload: that one is laid on hover and needs the window.)
local reloader
function Setup.CoverWithReload(button)
	if InCombatLockdown() or not (button and button:IsVisible()) then return end
	if not reloader then
		reloader = CreateFrame("Button", "SpookieUINoticeReload", UIParent, "SecureActionButtonTemplate")
		reloader:SetFrameStrata("TOOLTIP")
		reloader:RegisterForClicks("AnyUp", "AnyDown")
		reloader:SetAttribute("type", "macro")
		reloader:SetAttribute("macrotext", "/reload")
		local glow = reloader:CreateTexture(nil, "HIGHLIGHT")
		glow:SetAllPoints()
		glow:SetColorTexture(1, 1, 1, 0.08)
		-- PLAYER_REGEN_DISABLED comes just before the lockdown: the last moment it can still be hidden
		reloader:SetScript("OnEvent", function(self) if not InCombatLockdown() then self:Hide() end end)
		reloader:SetScript("OnHide", function(self) self:UnregisterAllEvents() end)
	end
	local scale = button:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local left, bottom, width, height = button:GetRect()
	if not left then return end
	reloader:ClearAllPoints()
	reloader:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
	reloader:SetSize(width * scale, height * scale)
	reloader.covers = button
	reloader:RegisterEvent("PLAYER_REGEN_DISABLED") -- only while it shows
	reloader:Show()
end
function Setup.Uncover(button)
	if reloader and (button == nil or reloader.covers == button) and not InCombatLockdown() then reloader:Hide() end
end
function Setup.Reloader() return reloader end

-- After writes in a click that must be followed by a reload (action slots, macros): the game blocks the addon's own
-- ReloadUI there, so a notice whose one button is the secure /reload. Without the notice (very early): ReloadUI.
function Setup.AskReload(text)
	if not Setup.Notice then ReloadUI() return end
	Setup.Notice({
		title = "One click to finish",
		text = text or "Done. Reload to finish.",
		button = "Reload", reload = true,
		onButton = function() ReloadUI() end, -- under the secure /reload button; only reached where it is missing
	})
end

-- A small notice at the top of the screen (Profiles: a follower's own profile, its main's changes): a title, a line or
-- two, OK or one action first and Later after it (docs/DESIGN.md 4 "Answers"). opts: { title, text, button, onButton,
-- other, onOther, reload, danger }; onOther runs after the second button hid the notice (Esc runs nothing); danger: the action's label in `danger` (a delete); reload = true puts the secure
-- /reload button over the action button (Setup.CoverWithReload). With the options window open it comes
-- up in the middle of that window, over a dim layer that holds the window's clicks until it is answered (report
-- 2026-10-10: it opened behind the window, which is in FULLSCREEN_DIALOG).
-- A notice that only reloads (reload = true and no other button: after action slots or macros were written) is owed
-- until the reload (audit 2026-11-11: Esc closed "One click to finish" after a bar set was loaded; the slot writes
-- then stayed tainted and the bar's buttons were blocked in the next fight - rulebook "Action slots"). Esc does not
-- close it, its button does not put it away, a fight hides it and its end brings it back with the secure /reload
-- button, and a notice shown over it gives the place back when it goes. Only a Hide from outside ends it.
-- A frame's OnHide also runs when a parent hides (a movie and the fullscreen panels hide UIParent) while its own shown
-- flag stays set: that is no answer and no dismissal, so the hooks below leave everything as it is then, and OnShow
-- lays the secure button again when the screen is back (review 0.99.84).
local notice, dim, noticeEsc, noticeFights
local owed -- the opts of the reload notice still owed, or nil
local WATCHED = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }
-- The fights (and the screen's size: the secure button is laid by screen position) are listened for only while a
-- reload is owed (off = free: nothing of this is registered otherwise).
local function WatchFights(on)
	if not noticeFights then
		if not on then return end
		noticeFights = CreateFrame("Frame")
		noticeFights:SetScript("OnEvent", Guard(function(_, event)
			if not owed then return end
			if event == "PLAYER_REGEN_DISABLED" then
				-- out of the way for the fight (the secure button over it has to go now anyway); still owed
				if notice:IsShown() and notice.mustReload then
					notice.forFight = true
					notice:Hide()
					notice.forFight = nil
				end
			elseif event == "PLAYER_REGEN_ENABLED" then
				-- back, or its secure button back if it was up through the fight; an ordinary notice showing now keeps
				-- its turn (its OnHide gives the place back)
				if not notice:IsShown() or notice.mustReload then Setup.Notice(owed) end
			elseif notice:IsShown() and notice.mustReload and not InCombatLockdown() then
				Setup.CoverWithReload(notice.ok) -- the screen changed size: the button is somewhere else now
			end
		end))
	end
	if on then
		for _, event in ipairs(WATCHED) do noticeFights:RegisterEvent(event) end
	else
		noticeFights:UnregisterAllEvents()
	end
end
function Setup.ReloadOwed() return owed ~= nil end
function Setup.Notice(opts)
	if not notice then
		notice = CreateFrame("Frame", "SpookieUINotice", UIParent)
		notice:SetSize(440, 116)
		notice:SetPoint("TOP", UIParent, "TOP", 0, -150)
		notice:SetFrameStrata("DIALOG")
		notice:EnableMouse(true)
		notice:SetClampedToScreen(true)
		Style.Solid(notice, "BACKGROUND", "bg"):SetAllPoints()
		Style.Border(notice, "line", "OVERLAY")
		notice.title = Style.Text(notice, 14, "text")
		notice.title:SetPoint("TOPLEFT", 16, -14)
		notice.text = Style.Text(notice, 12, "muted")
		notice.text:SetPoint("TOPLEFT", 16, -38)
		notice.text:SetWidth(408)
		notice.text:SetJustifyH("LEFT")
		notice.text:SetWordWrap(true)
		-- The answers (docs/DESIGN.md 4 "Answers", 2026-11-15): the action first on the left as the main button, Later
		-- after it; alone, the action keeps the right edge.
		local pair = Widgets.Answers(notice, { main = "OK", other = "Later", width = 96, height = 24, onMain = Guard(function()
			local run = notice.onButton
			-- An owed reload stays up: this click only lands here where the secure /reload button is not over it.
			-- The game may refuse the addon's own reload (2026-11-06), so the secure button is laid again: the next
			-- click is the reload.
			if notice.mustReload then
				if run then run() end
				if notice:IsShown() and not InCombatLockdown() then Setup.CoverWithReload(notice.ok) end
				return
			end
			notice:Hide()
			if run then run() end
		end), onOther = Guard(function()
			-- opts.onOther: the second button is an answer of its own (UI/AddonProfiles.lua's No), not only Later
			local run = notice.onOther
			notice:Hide()
			if run then run() end
		end) })
		pair:SetPoint("BOTTOMRIGHT", -12, 12)
		notice.answers, notice.ok, notice.later = pair, pair.main, pair.other
		notice:HookScript("OnHide", function() Setup.Uncover(notice.ok) end)
		-- Shown again after a parent was hidden (its own Show lays the button itself, below): the secure button back,
		-- a frame later so the button's place is known.
		notice:HookScript("OnShow", function()
			C_Timer.After(0, Guard(function()
				if notice.wantsReload and notice:IsVisible() and not InCombatLockdown() then Setup.CoverWithReload(notice.ok) end
			end))
		end)
		-- Esc closes a notice through a stand-in: the frame Esc hides (UISpecialFrames) is shown only beside a notice
		-- Esc may close. Beside an owed reload it stays hidden, so Esc goes on to the game menu and the notice stays.
		noticeEsc = CreateFrame("Frame", "SpookieUINoticeEsc", UIParent)
		noticeEsc:Hide()
		noticeEsc:SetScript("OnHide", Guard(function()
			if noticeEsc:IsShown() then return end -- a parent hid, not Esc
			if notice:IsShown() and not notice.mustReload then notice:Hide() end
		end))
		tinsert(UISpecialFrames, "SpookieUINoticeEsc")
		notice:HookScript("OnHide", Guard(function()
			if notice:IsShown() then return end -- a parent hid: nothing was answered
			noticeEsc:Hide()
			if notice.mustReload then
				-- hidden for a fight: still owed. Hidden by anything else: that was meant, the ask ends.
				if not notice.forFight then
					owed = nil
					WatchFights(false)
				end
			elseif owed then
				-- another notice had taken the owed reload's place: back to it once this one is gone (in a fight: at
				-- its end, WatchFights)
				C_Timer.After(0, Guard(function()
					if owed and not notice:IsShown() and not InCombatLockdown() then Setup.Notice(owed) end
				end))
			end
		end))
	end
	local must = opts.reload == true and opts.other == nil
	if must then
		owed = opts
		WatchFights(true)
		-- In a fight the secure button cannot be laid: it comes at the fight's end (WatchFights).
		if InCombatLockdown() then return notice end
	end
	notice.mustReload = must or nil
	notice.wantsReload = opts.reload == true or nil
	notice.title:SetText(opts.title or "SpookieUI")
	notice.text:SetText(opts.text or "")
	notice.answers:Set(opts.button or "OK", opts.other)
	notice.answers:SetDanger(opts.danger)
	notice.onButton = opts.onButton
	notice.onOther = opts.onOther
	local panel = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	notice:ClearAllPoints()
	if panel and panel:IsShown() then
		if not dim then
			dim = CreateFrame("Frame", nil, panel)
			dim:SetAllPoints(panel)
			dim:EnableMouse(true)
			local shade = dim:CreateTexture(nil, "BACKGROUND")
			shade:SetAllPoints()
			shade:SetColorTexture(0, 0, 0, 0.6)
			notice:HookScript("OnHide", function() if not notice:IsShown() then dim:Hide() end end)
		end
		dim:SetFrameStrata(panel:GetFrameStrata())
		dim:SetFrameLevel(math.min(9990, panel:GetFrameLevel() + 900)) -- over every lifted part of the window
		dim:Show()
		notice:SetFrameStrata(panel:GetFrameStrata())
		notice:SetFrameLevel(math.min(9999, panel:GetFrameLevel() + 910))
		notice:SetPoint("CENTER", panel, "CENTER")
	else
		if dim then dim:Hide() end
		notice:SetFrameStrata("DIALOG")
		notice:SetPoint("TOP", UIParent, "TOP", 0, -150)
	end
	notice:Show()
	noticeEsc:SetShown(not notice.mustReload)
	Setup.Uncover(notice.ok)
	if opts.reload then
		Setup.CoverWithReload(notice.ok)
		-- The action moves when Later comes or goes: laid again a frame later, when its new place is surely drawn.
		C_Timer.After(0, Guard(function()
			if notice.wantsReload and notice:IsVisible() and not InCombatLockdown() then Setup.CoverWithReload(notice.ok) end
		end))
	end
	return notice
end

-- First run on this account: a few seconds after login. After the reload Spookie's package asked for, the done page
-- instead.
-- Settled once the login's check knows: the window shown, or not needed this session (0.99.194). Until then, and while
-- the window is up, Setup.Busy() - the other first-login asks (the map, LayerSwap) wait for it (the user, 2026-11-23:
-- one ask at a time, ours after Blizzard's).
local settled = false
function Setup.Busy() return not settled or (window and window:IsShown()) or false end

-- fn now, or once setup is out of the way (checked every 2 s).
function Setup.AfterSetup(fn)
	local function Try() if Setup.Busy() then C_Timer.After(2, Guard(Try)) else fn() end end
	Try()
end

function Setup.MaybeShow()
	local tries = 0
	local function Check()
		settled = true -- (a retry below sets it back)
		local pending = SpookieUIDB and SpookieUIDB.pendingDone
		if type(pending) == "table" then
			if InCombatLockdown() then settled = false C_Timer.After(10, Guard(Check)) return end
			SpookieUIDB.pendingDone = nil
			local fresh = pending.who == CharacterKey() and ((time and time() or 0) - (tonumber(pending.at) or 0)) < 600
			if fresh then FitPlaces(pending.fit) end
			if fresh then Setup.Show({ done = pending.choice, summary = pending.summary, own = pending.own }) end
			return
		end
		-- Never on a key that is not this character's real one (name or realm not known yet): until 0.99.184 a realm
		-- the client named "" made a set-up main look new (report 20261121-161455). Asked again every 10 s; if it
		-- never comes, no window this session.
		if ns.CharacterKeyKnown and not ns.CharacterKeyKnown() then
			tries = tries + 1
			if tries <= 30 then settled = false C_Timer.After(10, Guard(Check)) end
			return
		end
		if Setup.IsDone() then return end
		-- Every new character gets the window (0.99.25, the user 2026-10-23: "...").
		-- Until 0.99.24 a new character on an account already set up took the shared settings as they were (2026-09-24:
		-- the wizard's reset had landed in the profile every character shared); since 0.99.18 a run on a shared profile
		-- lands in a profile of the character's own (Profiles.OwnForSetup), so the others keep theirs. Copy a character
		-- stays one of the choices when another character left its UI.
		if InCombatLockdown() then settled = false C_Timer.After(10, Guard(Check)) return end
		-- Blizzard's own first ask goes first (the user, 2026-11-23): while its "..." box
		-- (TutorialKeyboardMouseFrame_Frame, references/live/launch/frames.txt) is up, the window waits for it.
		local tutorial = _G.TutorialKeyboardMouseFrame_Frame
		if tutorial and tutorial.IsShown and tutorial:IsShown() then settled = false C_Timer.After(1, Guard(Check)) return end
		Setup.Show()
	end
	C_Timer.After(5, Guard(Check))
end
