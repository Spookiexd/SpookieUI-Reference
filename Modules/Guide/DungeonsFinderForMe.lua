-- Guide > For me: the third side tab of the Looking For Group window, under Dungeon quests and Dungeon loot - the
-- character's gear slot by slot against a BiS list (Modules/Guide/DungeonsFinderBiS.lua: several named lists per class,
-- the ready-made Pre-BiS ones) or against every upgrade it can get (dungeon drops, dungeon quest rewards, class quest
-- rewards, Library Books tiers, crafted gear).
-- Layout: For me v3, concept A "Character sheet" (docs/specs/2026-11-18-forme-v3-build.md, the user's decisions and
-- acceptance checklist; docs/mockups/forme-v3/A-character-sheet.html). One inset over the whole window (8, 58, 864 x
-- 494): the paper doll on the left (Blizzard's slot frames round a big model standing on a floor shadow in front of the
-- race's whole dressing-room art, the hover panel under it), the slot rows on the right - one per slot, weapons first,
-- never grouped by place. This file is the engine (weights, scoring, the candidates and where they come from, the full
-- pass, Go there); DungeonsFinderForMeModel.lua turns a pass into rows; DungeonsFinderForMeView.lua draws them.
--
-- Scoring (the user's decisions of 2026-10-07):
--   * weights from the talent tree with most points: ns.Data.EnchantRanks.weights[class][tab].pve (the Forever sim's
--     EP per point, fixed per tree in data-sources/build-enchant-ranks.js where classic sources disagreed), through
--     EnchantRank.Spec(); under 5 points or a tie: the class's default tree ("no talents yet"); the tree dropdown
--     overrides it per character (forMeSpec[Name-Realm]); the character's own weights from the local sim run instead
--     when Data/PersonalWeights.lua has them for this tree and these talents (Modules/Tools/SimSnapshot.lua);
--   * crit / hit / haste / dodge / parry / block come back as RATINGS on Forever (/spookie critprobe 2026-10-07): each
--     is turned into percent at your level (GetCombatRatingBonusForCombatRatingValue) before the per-percent weight;
--   * a weapon's DPS by the hand it is weighed in (MainHandDps / OffHandDps / RangedDps); a ranged tree never counts
--     melee weapon DPS, whatever the data says;
--   * the gain is for the whole character: (item - worn) / (the character's own weighted stats + all it wears) - so
--     +4.0 %, not +148 %; an item under +3 % for its own slot is still not an upgrade;
--   * gates, cheap first: equippable (GetItemInfoInstant), Usable (DungeonLoot.lua), the source's level; then the item
--     loaded (RequestLoadItemDataByID for those left only, 20 a frame). Answers merged every 0.5 s, never one by one.
-- Nothing is scored per frame: a full pass runs on PLAYER_EQUIPMENT_CHANGED, PLAYER_LEVEL_UP, QUEST_TURNED_IN, a
-- talent change (debounced 0.5 s), a weights / Show / list change and on opening; the merge of loaded items re-scores
-- only the items that arrived, and the candidate list (Sources) is kept while nothing it reads has changed (Task 12).
--
-- Motion (docs/DESIGN.md section 3, through ns.LFGArt.Animate = ns.Motion.Run: nothing in combat but a press, Reduce
-- motion = the end state, no idle loop): opening moves nothing; a slot opened - CheckButtonHilight slides 140 ms (220
-- with the drawer curve past 120 units), the slot's rows fade in where they stand (180 ms, 25 ms apart); weights, Show,
-- list and equipment changes redraw in place (new rows fade in); hover changes only alphas and the hover panel's text;
-- the reward moment (a list's #1 put on) stays under 400 ms per part (DungeonsFinderForMeView.lua).

local _, ns = ...

local ForMe = {}
ns.ForMe = ForMe

local K = ns.DungeonFinderKit
-- 2026-10-19: building and drawing the window live in DungeonsFinderForMeView.lua (and its rows in DungeonsFinderForMeModel.lua),
-- loaded right after this file (this chunk was at Lua's 200 locals). They take what they share from this table (Kit; K stays
-- the Dungeons finder's kit), filled at the end of this file; dirty changes while playing, so the view marks it through Kit.MarkDirty.
local Kit = {}
ns.ForMeKit = Kit
local A = K.A
local G = K.G
local Guard = K.Guard

--------------------------------------------------------------------------------
-- Layout
--------------------------------------------------------------------------------

-- For me v4 (2026-11-18, Blizzard's Character frame: memory blizzard-standard-panels). Inset-local numbers unless named.
local FM = {
	INSET_X = 8, INSET_Y = 58, INSET_W = 1006, INSET_H = 552,
	-- The left pane: the Camelot Character frame's LeftPaneHost (398 wide), its 36-high rock strip, slots 37 on their
	-- gear-slot frames 6 apart (head TOPLEFT 24,-60; hands TOPRIGHT -20,-60), the main hand's bottom centre at the pane's
	-- bottom centre (-40, 30) or (-60, 30) with an ammo slot (27, 19 right of the ranged slot): PaperDollFrame.xml / .lua.
	DOLL_X = 0, DOLL_Y = 0, DOLL_W = 398, DOLL_H = 552, STRIP_H = 36,
	SLOT = 37, GEAR = 55, LX = 24, RX = 341, Y0 = 60, STEP = 43, WY = 485, MAIN_DX = -40, MAIN_DX_AMMO = -60, AMMO = 27, AMMO_GAP = 19,
	-- The right pane: the stats pane's material; the head (the set bar), the heading, the rows (a whole number in view,
	-- the wheel one row a step), the scroll bar in its own lane (BAR_LANE right of the rows).
	RIGHT_X = 398, RIGHT_Y = 0, RIGHT_W = 608, RIGHT_H = 552, TEXT_L = 14,
	HEAD_H = 44, BAR_X = 116, BAR_W = 180, BAR_H = 29, BACK_W = 100, HEADING_Y = 44, HEADING_H = 20,
	LIST_X = 10, LIST_Y = 66, ROW_W = 572, ROW_H = 46, ROWS = 10, BAR_LANE = 8,
	-- A row's fixed columns (row-local): the icon, the name over its source line (one left edge, TEXT_X), the right column.
	ICON = 37, ICON_X = 4, ICON_Y = 4, TEXT_X = 50, NAME_Y = 6, SRC_Y = 22, COL_X = 464, COL_W = 100, COL_GAP = 8,
	-- The tab line (window units): Blizzard's top tabs standing on the panes, the tree and the list dropdowns at the right.
	TAB_X = 146, TAB_GAP = 3, TREE_X = 642, TREE_W = 190, LISTDD_X = 842, LISTDD_W = 168, DD_Y = 31, DD_H = 25,
}
ForMe.Layout = FM

-- The paper doll in the Character frame's order: left column, right column, the weapons.
local LEFT = { "head", "neck", "shoulder", "back", "chest", "shirt", "tabard", "wrist" }
local RIGHT = { "hands", "waist", "legs", "feet", "finger1", "finger2", "trinket1", "trinket2" }
local WEAPONS = { "main", "off", "ranged" }
local ORDER = {}
for _, list in ipairs({ LEFT, RIGHT, WEAPONS }) do for _, key in ipairs(list) do ORDER[#ORDER + 1] = key end end
local UNSCORED = { shirt = true, tabard = true }
local SCORED = {}
for _, key in ipairs(ORDER) do if not UNSCORED[key] then SCORED[#SCORED + 1] = key end end

local INV = { head = 1, neck = 2, shoulder = 3, shirt = 4, chest = 5, waist = 6, legs = 7, feet = 8, wrist = 9, hands = 10,
	finger1 = 11, finger2 = 12, trinket1 = 13, trinket2 = 14, back = 15, main = 16, off = 17, ranged = 18, tabard = 19 }
local SLOT_NAME = { head = "HeadSlot", neck = "NeckSlot", shoulder = "ShoulderSlot", back = "BackSlot", chest = "ChestSlot",
	shirt = "ShirtSlot", tabard = "TabardSlot", wrist = "WristSlot", hands = "HandsSlot", waist = "WaistSlot", legs = "LegsSlot",
	feet = "FeetSlot", finger1 = "Finger0Slot", finger2 = "Finger1Slot", trinket1 = "Trinket0Slot", trinket2 = "Trinket1Slot",
	main = "MainHandSlot", off = "SecondaryHandSlot", ranged = "RangedSlot" }
-- The empty slot's art when GetInventorySlotInfo gives none (Interface\Paperdoll\UI-PaperDoll-Slot-*).
local SLOT_ART = { head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Chest", chest = "Chest", shirt = "Shirt",
	tabard = "Tabard", wrist = "Wrists", hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger1 = "Finger",
	finger2 = "Finger", trinket1 = "Trinket", trinket2 = "Trinket", main = "MainHand", off = "SecondaryHand", ranged = "Ranged" }
local LABEL = { head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", shirt = "Shirt",
	tabard = "Tabard", wrist = "Wrist", hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger1 = "Finger",
	finger2 = "Finger", trinket1 = "Trinket", trinket2 = "Trinket", main = "Main hand", off = "Off hand", ranged = "Ranged" }
-- Rings and trinkets are one family each: a click on either ring slot shows every ring.
local FAMILY = { finger1 = "finger", finger2 = "finger", trinket1 = "trinket", trinket2 = "trinket" }
local function Family(slot) return FAMILY[slot] or slot end

-- What an item's equip location fills.
local KIND = {
	INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
	INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands",
	INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger",
	INVTYPE_TRINKET = "trinket", INVTYPE_WEAPON = "onehand", INVTYPE_2HWEAPON = "twohand",
	INVTYPE_WEAPONMAINHAND = "mainhand", INVTYPE_WEAPONOFFHAND = "offweapon", INVTYPE_SHIELD = "shield",
	INVTYPE_HOLDABLE = "holdable", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged", INVTYPE_THROWN = "ranged",
	INVTYPE_RELIC = "ranged",
}
-- The doll slots an item kind can go in.
local KIND_SLOTS = { finger = { "finger1", "finger2" }, trinket = { "trinket1", "trinket2" }, onehand = { "main", "off" },
	twohand = { "main" }, mainhand = { "main" }, offweapon = { "off" }, shield = { "off" }, holdable = { "off" } }
local function SlotsOfKind(kind) return KIND_SLOTS[kind] or (INV[kind or ""] and { kind }) or {} end

ForMe.Slots = { ORDER = ORDER, SCORED = SCORED, LEFT = LEFT, RIGHT = RIGHT, WEAPONS = WEAPONS, INV = INV, LABEL = LABEL,
	UNSCORED = UNSCORED, Family = Family, OfKind = SlotsOfKind }

local SHOW = { { key = "now", label = "Usable now", words = "you can use now" }, { key = "soon", label = "Within 5 levels", words = "within 5 levels" },
	{ key = "any", label = "Any level", words = "at any level" } }
local SHOW_BY = {}
for _, show in ipairs(SHOW) do SHOW_BY[show.key] = show end

-- Three greens for a gain (the v3 spec's value column): >= 3 % GREEN_FONT_COLOR, 1-3 % mid, under 1 % pale.
local GAIN_INK = { { 3, { 0.12, 1, 0 } }, { 1, { 0.25, 0.75, 0.25 } }, { -math.huge, { 0.44, 0.63, 0.44 } } }
local function GainInk(pct)
	for _, step in ipairs(GAIN_INK) do if pct >= step[1] then return step[2] end end
	return GAIN_INK[3][2]
end
ForMe.GainInk = GainInk
local BOOK_ICON = "Interface\\Icons\\INV_Misc_Book_09"
local FORME_ICON = "Interface\\Icons\\INV_Chest_Chain_05"

-- The art this view adds to the kit's chains (each with a fallback: rulebook, an atlas in wago's table is no proof).
A.ART.upArrow = { { atlas = "bags-greenarrow" }, { file = "Interface\\Buttons\\JumpUpArrow", color = { 0.12, 1, 0, 1 } }, { solid = { 0.12, 1, 0, 0.8 } } }
A.ART.scrollLine = { { atlas = "ui-character-info-scrollline-long" }, { solid = { 0.6, 0.48, 0.25, 0.35 } } }
A.ART.loreBook = { { atlas = "campaign-questlog-lorebook" }, { file = BOOK_ICON, coords = { 0.08, 0.92, 0.08, 0.92 } } }
-- One star everywhere: Blizzard's favourite (the Dungeon loot wishlist's); silver = the same texture desaturated.
A.ART.star = { { atlas = "auctionhouse-icon-favorite" }, { file = "Interface\\Common\\FavoritesIcon" } }
for _, name in ipairs({ "bags-greenarrow", "ui-character-info-general-bg", "ui-character-info-racebg-overlay", "ui-character-info-gearslot",
	"ui-character-info-line-bounce", "ui-character-info-scrollline-long", "campaign-questlog-lorebook", "legacy-progressbar-bg", "legacy-progressbar-fill",
	"legacy-progressbar-frame" }) do
	A.PROBE_ATLASES[#A.PROBE_ATLASES + 1] = name
end

-- A star in its two looks: gold (BiS, wishlist) or silver (a backup: desaturated, brighter - the atlas's own -off
-- state is too faint on dark art).
local function SetStar(tex, kind)
	A.Set(tex, "star")
	if kind == "silver" then
		tex:SetDesaturated(true)
		tex:SetVertexColor(1.25, 1.25, 1.25, 1)
	else
		tex:SetDesaturated(false)
		tex:SetVertexColor(1, 1, 1, 1)
	end
end
ForMe.SetStar = SetStar

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

-- slot: the doll slot chosen (nil = all); row: the item of the row clicked last; open: the slot groups shown whole
-- (By slot's "+N more", for the session).
local FS = { slot = nil, row = nil, open = {} }
ForMe.State = function() return FS end

local function DB() return K.Settings() end
local function ClassFile() return select(2, UnitClass("player")) end
local function Level() return tonumber(UnitLevel("player")) or 1 end

local function ShowKey()
	local db = DB()
	local key = db and db.forMeShow
	return SHOW_BY[key or ""] and key or "soon"
end

local function Limit(show)
	if show == "now" then return Level() end
	if show == "soon" then return Level() + 5 end
	return math.huge
end

-- The view: "bis" when a BiS list is shown (DungeonsFinderBiS.lua keeps it per character and tree), else "up".
local function View()
	local BiS = ns.BiS
	if BiS and BiS.Shown and BiS.Shown() then return "bis" end
	return "up"
end

--------------------------------------------------------------------------------
-- Weights per talent tree
--------------------------------------------------------------------------------

-- The old fixed role weights: only for a class the sim has no weights for (the spec's "No data" state).
local function With(base, extra)
	local out = {}
	for k, v in pairs(base) do out[k] = v end
	for k, v in pairs(extra or {}) do out[k] = v end
	return out
end
local PHYSICAL_CRIT = { CRIT_RATING = 10, HIT_RATING = 10, CRIT_MELEE_RATING = 10, HIT_MELEE_RATING = 10, CRIT_RANGED_RATING = 10, HIT_RANGED_RATING = 10 }
local LEGACY = {
	Ranged = With({ AGILITY = 1, ATTACK_POWER = 0.5, RANGED_ATTACK_POWER = 0.6, STAMINA = 0.4, INTELLECT = 0.2, RESISTANCE0_NAME = 0.01 }, PHYSICAL_CRIT),
	Melee = With({ STRENGTH = 1, AGILITY = 0.9, ATTACK_POWER = 0.5, STAMINA = 0.5, RESISTANCE0_NAME = 0.02 }, PHYSICAL_CRIT),
}
local LEGACY_DPS = { Ranged = { main = 0, off = 0, ranged = 2.5 }, Melee = { main = 3, off = 1.5, ranged = 0 } }

-- Classic's talent tree icons (classic files; a missing one falls back to the question mark).
local TREE_ICON = {
	WARRIOR = { "Ability_Rogue_Eviscerate", "Ability_Warrior_InnerRage", "INV_Shield_06" },
	PALADIN = { "Spell_Holy_HolyBolt", "Spell_Holy_DevotionAura", "Spell_Holy_AuraOfLight" },
	HUNTER = { "Ability_Hunter_BeastTaming", "Ability_Marksmanship", "Ability_Hunter_SwiftStrike" },
	ROGUE = { "Ability_Rogue_Eviscerate", "Ability_BackStab", "Ability_Stealth" },
	PRIEST = { "Spell_Holy_WordFortitude", "Spell_Holy_HolyBolt", "Spell_Shadow_ShadowWordPain" },
	SHAMAN = { "Spell_Nature_Lightning", "Spell_Nature_LightningShield", "Spell_Nature_MagicImmunity" },
	MAGE = { "Spell_Holy_MagicalSentry", "Spell_Fire_FireBolt02", "Spell_Frost_FrostBolt02" },
	WARLOCK = { "Spell_Shadow_DeathCoil", "Spell_Shadow_Metamorphosis", "Spell_Shadow_RainOfFire" },
	DRUID = { "Spell_Nature_StarFall", "Ability_Racial_BearForm", "Spell_Nature_HealingTouch", "Ability_Racial_BearForm" },
}
local function TreeIcon(class, tab)
	local name = TREE_ICON[class or ""] and TREE_ICON[class][tab or 0]
	return name and ("Interface\\Icons\\" .. name) or nil
end

local function SimData() return ns.Data and ns.Data.EnchantRanks end
local function Trees(class)
	local data = SimData()
	return data and data.weights and data.weights[class or ""] or nil
end
ForMe.Trees = Trees

-- The tree a talent reading gives: the tab with most points; under 5 points or a tie: the class's default tree
-- ("none": no talents yet). Pure (docs/harness/wave4a.lua).
local MIN_POINTS = 5
local function PickTree(tab, points, tie, defaultTab)
	if type(tab) ~= "number" or (tonumber(points) or 0) < MIN_POINTS or tie then return defaultTab or 1, "none" end
	return tab, "talents"
end
ForMe.PickTree = PickTree

-- The saved override: forMeSpec[Name-Realm] = tab (nil = from talents). The old forMeRole is read once: Tank picks the
-- class's TANK tree, Healer its HEALER tree, then it is gone.
local function Chosen(class)
	local db = DB()
	if not db then return nil end
	local key = ns.CharacterKey()
	db.forMeSpec = type(db.forMeSpec) == "table" and db.forMeSpec or {}
	local trees = Trees(class)
	local role = type(db.forMeRole) == "table" and db.forMeRole[key]
	if role ~= nil then
		db.forMeRole[key] = nil
		local want = role == "Tank" and "TANK" or (role == "Healer" and "HEALER") or nil
		if want and trees and db.forMeSpec[key] == nil then
			for tab, entry in ipairs(trees) do
				if entry.role == want then db.forMeSpec[key] = tab break end
			end
		end
	end
	local tab = db.forMeSpec[key]
	if type(tab) == "number" and trees and trees[tab] then return tab end
	return nil
end

local specCache
-- The weights in use: { class, tab, name, role, weights, state ("talents" / "chosen" / "none"), points, talentTab, key,
-- icon } - or, for a class the sim has no weights for, { legacy = true, role, name } (the old role weights).
local function Spec()
	-- Talent changes drop it (the events at the end of this file) while they are heard; while no feature that weighs gear
	-- is on they are not (ns.GearEngineWanted), so the tree is read again a second later.
	if specCache and (ForMe.listening ~= false or GetTime() - (ForMe.specAt or 0) < 1) then return specCache end
	ForMe.specAt = GetTime()
	local class = ClassFile()
	local trees = Trees(class)
	if not trees then
		local ranged = class == "HUNTER"
		specCache = { legacy = true, class = class, role = ranged and "RANGED" or "MELEE", name = ranged and "Ranged" or "Melee",
			legacyRole = ranged and "Ranged" or "Melee", state = "none", key = tostring(class) .. ":legacy" }
		return specCache
	end
	local data = SimData()
	local default = data.defaultSpec and data.defaultSpec[class] or 1
	local tab, points, tie, guessed
	local ER = ns.EnchantRank
	if ER and ER.Spec then
		local ok, t, _, g, p, ti = pcall(ER.Spec, class)
		if ok then tab, guessed, points, tie = t, g, p, ti end
	end
	local talentTab, state = PickTree(not guessed and tab or nil, points, tie, default)
	local chosen = Chosen(class)
	local use = chosen or talentTab
	local entry = trees[use] or trees[default] or trees[1]
	-- The character's own weights from the local sim run (Modules/Tools/SimSnapshot.lua Snap.Personal: same class, the
	-- tree in use, the same talents now; gear may differ) over the tree's table, else the tree's table. The key changes
	-- with them, so every cache that weighs with it is dropped.
	local SS = ns.SimSnapshot
	local personal, weights
	if SS and SS.Personal then personal, weights = SS.Personal(class, use, entry.pve) end
	if not personal then weights = entry.pve or {} end
	specCache = { class = class, tab = use, name = entry.name, role = entry.role, weights = weights, state = chosen and "chosen" or state,
		points = tonumber(points) or 0, talentTab = talentTab, icon = TreeIcon(class, use), personal = personal,
		key = class .. ":" .. use .. (personal and (":personal:" .. tostring(personal.date) .. ":" .. tostring(personal.talents)) or ":pve") }
	return specCache
end
ForMe.SpecInfo = Spec
-- For other modules (Modules/Character/GearData.lua): tab, tree name, guessed (no talents yet), chosen (the override),
-- and the table; nothing for a class the sim has no weights for.
function ForMe.Spec()
	local s = Spec()
	if s.legacy then return nil end
	return s.tab, s.name, s.state == "none", s.state == "chosen", s
end

-- A spec table for the given tree (the harness's fixed weights; the picker's other trees).
function ForMe.SpecFor(class, tab)
	local trees = Trees(class)
	local entry = trees and trees[tab]
	if not entry then return nil end
	return { class = class, tab = tab, name = entry.name, role = entry.role, weights = entry.pve or {}, state = "chosen", key = class .. ":" .. tab .. ":pve" }
end

--------------------------------------------------------------------------------
-- Items as the client tells them (cached)
--------------------------------------------------------------------------------

-- C_Item.GetItemStats keys, ITEM_MOD_ and _SHORT stripped (RESISTANCE0_NAME stays: armour).
local function Normalize(raw)
	local out = {}
	if type(raw) ~= "table" then return out end
	for key, value in pairs(raw) do
		if type(key) == "string" and type(value) == "number" then
			local short = key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", "")
			out[short] = (out[short] or 0) + value
		end
	end
	-- ITEM_MOD_ARMOR_SHORT is armour too: counted once (RESISTANCE0_NAME wins when both come).
	if out.ARMOR then
		out.RESISTANCE0_NAME = out.RESISTANCE0_NAME or out.ARMOR
		out.ARMOR = nil
	end
	return out
end
ForMe.Normalize = Normalize

local instantCache, factCache, wornCache, tipCache, linkCache = {}, {}, {}, {}, {}
local Request -- below

-- A pattern from a format global ("Classes: %s" -> "^Classes: (.+)$").
local function FormatPattern(global, fallback)
	local text = rawget(_G, global)
	if type(text) ~= "string" then text = fallback end
	local escaped = text:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)")
	return "^" .. escaped .. "$"
end
local CLASSES_PATTERN = FormatPattern("ITEM_CLASSES_ALLOWED", "Classes: %s")
local RACES_PATTERN = FormatPattern("ITEM_RACES_ALLOWED", "Races: %s")

local function Listed(list, name)
	if type(name) ~= "string" or name == "" then return true end
	for part in list:gmatch("[^,]+") do
		if part:gsub("^%s+", ""):gsub("%s+$", "") == name then return true end
	end
	return false
end

-- What the item's tooltip says that GetItemInfo does not: { allowed (this class and race may use it), random (its
-- stats come with a random suffix: "<Random additional stats>") }, cached per id once read.
local function TipFacts(id)
	local hit = tipCache[id]
	if hit then return hit end
	hit = { allowed = true, random = false }
	local api = C_TooltipInfo and C_TooltipInfo.GetItemByID
	local ok, data = false, nil
	if api then ok, data = pcall(api, id) end
	if ok and type(data) == "table" and not issecretvalue(data) and type(data.lines) == "table" then
		local className = UnitClass("player")
		local raceName = UnitRace("player")
		local randomText = rawget(_G, "ITEM_RANDOM_ENCHANT")
		for _, line in ipairs(data.lines) do
			local text = type(line) == "table" and line.leftText
			if type(text) == "string" and not issecretvalue(text) then
				-- without colour codes: a class name written in its class colour is still that class
				text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", "")
				local classes = text:match(CLASSES_PATTERN)
				if classes and not Listed(classes, className) then hit.allowed = false end
				local races = text:match(RACES_PATTERN)
				if races and not Listed(races, raceName) then hit.allowed = false end
				if (type(randomText) == "string" and text == randomText) or text == "<Random additional stats>" or text == "<Random enchantment>" then hit.random = true end
			end
		end
		tipCache[id] = hit
	end
	return hit
end
ForMe.TipFacts = TipFacts

local function Instant(id)
	if type(id) ~= "number" then return nil end
	local hit = instantCache[id]
	if hit ~= nil then return hit or nil end
	local _, _, _, equipLoc, icon, classID, subclassID = C_Item.GetItemInfoInstant(id)
	hit = equipLoc and { equipLoc = equipLoc, icon = icon, classID = classID, subclassID = subclassID, kind = KIND[equipLoc] } or false
	instantCache[id] = hit
	return hit or nil
end
ForMe.Instant = Instant

-- A loaded item: name, link, quality, item level, required level, icon, stats; nil while the client has not answered.
local function Facts(id)
	local hit = factCache[id]
	if hit then return hit end
	local name, link, quality, ilvl, req, _, _, _, _, icon = C_Item.GetItemInfo(id)
	if not name or type(link) ~= "string" then return nil end
	local ok, raw = pcall(C_Item.GetItemStats, link)
	local tip = TipFacts(id)
	hit = { name = name, link = link, quality = quality, ilvl = ilvl, req = req, icon = icon, stats = Normalize(ok and raw or nil),
		allowed = tip.allowed, random = tip.random }
	factCache[id] = hit
	return hit
end
ForMe.Facts = Facts

-- A random-suffix item with its suffix (a bonus ID on Forever, rulebook "Item links: random suffixes are bonus IDs"):
-- the stats of that version, read from a link made the way the client makes them. nil until the client has it.
local function SuffixStats(id, suffix)
	local key = id .. ":" .. tostring(suffix)
	local hit = linkCache[key]
	if hit then return hit end
	local link = ("item:%d::::::::%d:::1:1:%d"):format(id, Level(), suffix)
	local ok, raw = pcall(C_Item.GetItemStats, link)
	if not ok or type(raw) ~= "table" or next(raw) == nil then return nil end
	hit = Normalize(raw)
	linkCache[key] = hit
	return hit
end

--------------------------------------------------------------------------------
-- Scoring
--------------------------------------------------------------------------------

-- A rating stat's combat rating (Blizzard's CR_* index); its value is weighed as the percent it gives at your level.
local PERCENT_OF = { CRIT_RATING = "CR_CRIT_MELEE", CRIT_MELEE_RATING = "CR_CRIT_MELEE", CRIT_RANGED_RATING = "CR_CRIT_RANGED",
	CRIT_SPELL_RATING = "CR_CRIT_SPELL", HIT_RATING = "CR_HIT_MELEE", HIT_MELEE_RATING = "CR_HIT_MELEE",
	HIT_RANGED_RATING = "CR_HIT_RANGED", HIT_SPELL_RATING = "CR_HIT_SPELL", DODGE_RATING = "CR_DODGE", PARRY_RATING = "CR_PARRY",
	BLOCK_RATING = "CR_BLOCK", DEFENSE_SKILL_RATING = "CR_DEFENSE_SKILL", HASTE_RATING = "CR_HASTE_MELEE",
	HASTE_MELEE_RATING = "CR_HASTE_MELEE", HASTE_RANGED_RATING = "CR_HASTE_RANGED", HASTE_SPELL_RATING = "CR_HASTE_SPELL" }
-- Without the API: level 58's rating per 1 % (critprobe) - per skill point for defense.
local RATING_PER = { DEFENSE_SKILL_RATING = 1.5 }
local RATING_PER_PERCENT = 14
local function Percent(key, value, role)
	local name = PERCENT_OF[key]
	if key == "HASTE_RATING" then
		name = role == "RANGED" and "CR_HASTE_RANGED" or ((role == "CASTER" or role == "HEALER") and "CR_HASTE_SPELL" or "CR_HASTE_MELEE")
	end
	local index = name and rawget(_G, name)
	if type(index) == "number" and GetCombatRatingBonusForCombatRatingValue then
		local ok, percent = pcall(GetCombatRatingBonusForCombatRatingValue, index, value)
		if ok and type(percent) == "number" and not issecretvalue(percent) then return percent end
	end
	return value / (RATING_PER[key] or RATING_PER_PERCENT)
end
ForMe.Percent = Percent

-- The item stat keys and the sim's weight names (EnchantRank.lua reads the same table); crit, hit and haste per 1 %.
local STAT_WEIGHT = {
	AGILITY = "Agility", STRENGTH = "Strength", STAMINA = "Stamina", INTELLECT = "Intellect", SPIRIT = "Spirit",
	FERAL_ATTACK_POWER = "FeralAttackPower", RESISTANCE0_NAME = "Armor", BLOCK_VALUE = "BlockValue",
	POWER_REGEN0 = "MP5", MANA_REGENERATION = "MP5",
	SHADOW_DAMAGE_DONE = "ShadowPower", FIRE_DAMAGE_DONE = "FirePower", FROST_DAMAGE_DONE = "FrostPower",
	ARCANE_DAMAGE_DONE = "ArcanePower", NATURE_DAMAGE_DONE = "NaturePower", HOLY_DAMAGE_DONE = "HolyPower",
	DEFENSE_SKILL_RATING = "Defense", DODGE_RATING = "Dodge", PARRY_RATING = "Parry", BLOCK_RATING = "Block",
	CRIT_RATING = "MeleeCrit", CRIT_MELEE_RATING = "MeleeCrit", CRIT_RANGED_RATING = "MeleeCrit",
	HIT_RATING = "MeleeHit", HIT_MELEE_RATING = "MeleeHit", HIT_RANGED_RATING = "MeleeHit",
	CRIT_SPELL_RATING = "SpellCrit", HIT_SPELL_RATING = "SpellHit", HASTE_SPELL_RATING = "SpellHaste",
	HASTE_MELEE_RATING = "MeleeSpeedMultiplier", HASTE_RANGED_RATING = "RangedSpeedMultiplier",
}
-- Melee-only weights a ranged tree never counts (the user's rule: a hunter's melee weapon is worth nothing to it).
local MELEE_ONLY = { MainHandDps = true, OffHandDps = true, MeleeSpeedMultiplier = true }

-- The weight of one item stat key for a spec (0 when it does not count).
local function StatWeight(key, spec)
	local w, role = spec.weights or {}, spec.role
	local ranged = role == "RANGED"
	local name
	if key == "ATTACK_POWER" then
		-- "+X Attack Power" counts for melee and ranged alike: a ranged tree weighs it as ranged attack power.
		return (ranged and (w.RangedAttackPower or w.AttackPower) or w.AttackPower) or 0
	elseif key == "RANGED_ATTACK_POWER" then
		return w.RangedAttackPower or (ranged and w.AttackPower) or 0
	elseif key == "SPELL_POWER" then
		return w.SpellPower or 0
	elseif key == "SPELL_DAMAGE_DONE" then
		return role ~= "HEALER" and (w.SpellPower or 0) or 0
	elseif key == "SPELL_HEALING_DONE" then
		return role == "HEALER" and (w.SpellPower or 0) or 0
	elseif key == "HASTE_RATING" then
		name = ranged and "RangedSpeedMultiplier" or ((role == "CASTER" or role == "HEALER") and "SpellHaste" or "MeleeSpeedMultiplier")
	else
		name = STAT_WEIGHT[key]
	end
	if not name or (ranged and MELEE_ONLY[name]) then return 0 end
	return w[name] or 0
end

local DPS_KEY = { main = "MainHandDps", off = "OffHandDps", ranged = "RangedDps" }

-- The hit cap (2026-11-18, the user: "..."): hit past the cap against a level-63
-- boss is worth nothing, so an item's hit counts only up to the room the character has left under the cap without
-- what is worn in the slot it would take (plain classic caps: 9 % melee and ranged, 16 % spells). The character's hit
-- is read as the Character frame reads it (Camelot PaperDollFrameStats.lua: GetCombatRatingBonus(CR_HIT_*) plus
-- Get*HitModifier). An estimate: the weights stay one table per tree.
local HIT_CAP = { RANGED = 9, MELEE = 9, TANK = 9, CASTER = 16, HEALER = 16 }
ForMe.HIT_CAP = HIT_CAP
local HIT_KEYS = { HIT_RATING = true, HIT_MELEE_RATING = true, HIT_RANGED_RATING = true, HIT_SPELL_RATING = true }
local function Num(fn, ...)
	if type(fn) ~= "function" then return 0 end
	local ok, value = pcall(fn, ...)
	if ok and type(value) == "number" and not issecretvalue(value) then return value end
	return 0
end
-- The character's hit in percent now (gear and talents), for the tree's role.
local function HitNow(role)
	if role == "RANGED" then
		return Num(rawget(_G, "GetCombatRatingBonus"), rawget(_G, "CR_HIT_RANGED") or 7) + Num(rawget(_G, "GetRangedHitModifier"))
	elseif role == "CASTER" or role == "HEALER" then
		return Num(rawget(_G, "GetCombatRatingBonus"), rawget(_G, "CR_HIT_SPELL") or 8) + Num(rawget(_G, "GetSpellHitModifier"))
	end
	return Num(rawget(_G, "GetCombatRatingBonus"), rawget(_G, "CR_HIT_MELEE") or 6) + Num(rawget(_G, "GetHitModifier"))
end

-- The hit in an item's stats, in percent.
local function HitOf(stats, role)
	local hit = 0
	for key, value in pairs(stats or {}) do
		if HIT_KEYS[key] and type(value) == "number" then hit = hit + Percent(key, value, role) end
	end
	return hit
end
-- The room under the cap for an item going into slot (and also, for a two-hand weapon, the off hand it empties): the
-- cap minus the hit the character has without what is worn there. nil: no cap for this spec (the old role weights).
local function HitRoom(worn, spec, slot, also)
	if type(spec) ~= "table" or spec.legacy then return nil end
	local cap = HIT_CAP[spec.role]
	if not cap then return nil end
	local other = HitNow(spec.role)
	for _, s in ipairs({ slot, also }) do
		local w = s and worn and worn[s]
		if w and w.stats then other = other - HitOf(w.stats, spec.role) end
	end
	return math.max(0, cap - math.max(0, other))
end
ForMe.HitRoom = HitRoom

-- The score of stats for a spec, weighed in a hand (main / off / ranged; nil for armour). spec: a Spec() table, or a
-- role name of the old weights ("Ranged" / "Melee"). room: the hit that still counts (HitRoom; nil = all of it).
local function Score(stats, spec, hand, room)
	if type(spec) ~= "table" then spec = { legacy = true, legacyRole = spec == "Ranged" and "Ranged" or "Melee" } end
	local total = 0
	if spec.legacy then
		local weights = LEGACY[spec.legacyRole] or LEGACY.Melee
		for key, value in pairs(stats or {}) do
			local weight = key ~= "DAMAGE_PER_SECOND" and weights[key] or 0
			if weight ~= 0 then
				if PERCENT_OF[key] then value = Percent(key, value) end
				total = total + weight * value
			end
		end
		local dps = stats and stats.DAMAGE_PER_SECOND
		if dps and hand then total = total + dps * ((LEGACY_DPS[spec.legacyRole] or LEGACY_DPS.Melee)[hand] or 0) end
		return total
	end
	local hitLeft = room
	for key, value in pairs(stats or {}) do
		if key ~= "DAMAGE_PER_SECOND" then
			local weight = StatWeight(key, spec)
			if weight ~= 0 then
				if PERCENT_OF[key] then value = Percent(key, value, spec.role) end
				if hitLeft and HIT_KEYS[key] then
					local counted = math.min(value, hitLeft)
					hitLeft = hitLeft - counted
					value = counted
				end
				total = total + weight * value
			end
		end
	end
	local dps = stats and stats.DAMAGE_PER_SECOND
	local dpsKey = hand and DPS_KEY[hand]
	if dps and dpsKey and not (spec.role == "RANGED" and MELEE_ONLY[dpsKey]) then
		total = total + dps * ((spec.weights or {})[dpsKey] or 0)
	end
	return total
end
ForMe.Score = Score

local function HandOf(slot)
	if slot == "main" or slot == "off" or slot == "ranged" then return slot end
	return nil
end

-- Who can wear a second weapon (CanDualWield; Classic's warriors and hunters from 20, rogues from 10 without it).
local function DualWield()
	if CanDualWield then
		local ok, yes = pcall(CanDualWield)
		if ok and type(yes) == "boolean" then return yes end
	end
	local class, level = ClassFile(), Level()
	return class == "ROGUE" and level >= 10 or ((class == "WARRIOR" or class == "HUNTER") and level >= 20)
end

-- atLevel: the level to answer for (Show's limit: mail and plate come at 40); nil = now.
local function Usable(id, kind, atLevel)
	if kind == "offweapon" and not DualWield() then return false end
	local loot = ns.DungeonLoot
	if loot and loot.Usable then return loot.Usable(id, atLevel) == true end
	return true
end
ForMe.Usable = Usable

-- What is worn: per slot { id, link, name, quality, icon, ilvl, stats, twoHand }. quiet: no load request for a worn
-- item not loaded yet (the bag path asks for nothing but the item it scores).
local function Worn(quiet)
	local out = {}
	for _, slot in ipairs(ORDER) do
		local link = GetInventoryItemLink("player", INV[slot])
		if type(link) == "string" and not issecretvalue(link) then
			local w = wornCache[link]
			if not w then
				local name, _, quality, ilvl, _, _, _, _, equipLoc, icon = C_Item.GetItemInfo(link)
				local ok, raw = pcall(C_Item.GetItemStats, link)
				w = { link = link, name = name, quality = quality, ilvl = ilvl, icon = icon, equipLoc = equipLoc,
					stats = Normalize(ok and raw or nil), twoHand = equipLoc == "INVTYPE_2HWEAPON", loaded = name ~= nil }
				if w.loaded then wornCache[link] = w end
			end
			local copy = {}
			for k, v in pairs(w) do copy[k] = v end
			copy.id = GetInventoryItemID and GetInventoryItemID("player", INV[slot]) or nil
			if not w.loaded then
				copy.loading = true
				if copy.id and not quiet then Request(copy.id) end
			end
			copy.icon = copy.icon or (GetInventoryItemTexture and GetInventoryItemTexture("player", INV[slot])) or nil
			out[slot] = copy
		end
	end
	return out
end

-- The worn score of a slot, in its hand.
local function WornScore(worn, slot, spec)
	local w = worn[slot]
	return w and Score(w.stats, spec, HandOf(slot), HitRoom(worn, spec, slot)) or 0
end

-- Where an item would go and what it is weighed against: slot, the worn score there, New (nothing worn there), the
-- item's own score in that hand. nil: no place for it (an off-hand under a two-hand, a second weapon without dual wield).
local function Target(kind, stats, worn, spec)
	local function Pick(slot, base, isNew)
		return slot, base, isNew, Score(stats, spec, HandOf(slot), HitRoom(worn, spec, slot, kind == "twohand" and "off" or nil))
	end
	if kind == "finger" or kind == "trinket" then
		local a, b = kind .. "1", kind .. "2"
		if not worn[a] then return Pick(a, 0, true) end
		if not worn[b] then return Pick(b, 0, true) end
		local sa, sb = WornScore(worn, a, spec), WornScore(worn, b, spec)
		if sa <= sb then return Pick(a, sa, false) end
		return Pick(b, sb, false)
	end
	local mainTwo = worn.main and worn.main.twoHand
	if kind == "twohand" then
		local base = WornScore(worn, "main", spec) + (mainTwo and 0 or WornScore(worn, "off", spec))
		return Pick("main", base, not worn.main and not worn.off)
	end
	if kind == "mainhand" then return Pick("main", WornScore(worn, "main", spec), not worn.main) end
	if kind == "onehand" then
		if DualWield() and not mainTwo then
			local sm, so = WornScore(worn, "main", spec), WornScore(worn, "off", spec)
			if not worn.main then return Pick("main", 0, true) end
			if not worn.off then return Pick("off", 0, true) end
			-- Only against a second weapon: a shield or a held item there is not what a sword replaces (0.99.96: an Arms
			-- warrior with sword and shield saw every one-hand weapon as a huge off-hand upgrade over the shield's 0).
			local loc = worn.off.equipLoc
			local offWeapon = loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND" or loc == "INVTYPE_WEAPONMAINHAND"
			if offWeapon and so < sm then return Pick("off", so, false) end
		end
		return Pick("main", WornScore(worn, "main", spec), not worn.main)
	end
	if kind == "offweapon" or kind == "shield" or kind == "holdable" then
		if mainTwo then
			-- Under a two-hand only a tank's shield is offered (as a new slot): anything else would take the two-hand off.
			local role = type(spec) == "table" and spec.role or spec
			if not (kind == "shield" and (role == "TANK" or role == "Tank")) then return nil end
			return Pick("off", 0, true)
		end
		return Pick("off", WornScore(worn, "off", spec), not worn.off)
	end
	if worn[kind] ~= nil or INV[kind] then return Pick(kind, WornScore(worn, kind, spec), not worn[kind]) end
	return nil
end
ForMe.Target = Target

-- The base against a given doll slot (a BiS pick weighed where its list puts it): a two-hand weapon against main + off.
local function BaseAt(slot, kind, worn, spec)
	if kind == "twohand" and slot == "main" then
		local mainTwo = worn.main and worn.main.twoHand
		return WornScore(worn, "main", spec) + (mainTwo and 0 or WornScore(worn, "off", spec))
	end
	return WornScore(worn, slot, spec)
end

-- Is it an upgrade for its own slot: +3 % over what is worn there (against max(worn, 5)), or anything worth something in
-- an empty slot. Returns the slot percent (100 for New) and New, or nil.
local function Amount(score, base, isNew)
	if isNew then
		if score <= 0 then return nil end
		return 100, true
	end
	local pct = math.floor((score - base) / math.max(base, 5) * 100 + 0.5)
	if pct < 3 then return nil end
	return pct, false
end
ForMe.Amount = Amount

-- The character's own weighted stats: its base attributes (UnitStat's first return, without gear).
local STAT_INDEX = { "STRENGTH", "AGILITY", "STAMINA", "INTELLECT", "SPIRIT" }
local function BaseScore(spec)
	local stats = {}
	for i, key in ipairs(STAT_INDEX) do
		local ok, base = pcall(UnitStat, "player", i)
		if ok and type(base) == "number" and not issecretvalue(base) then stats[key] = base end
	end
	return Score(stats, spec)
end
ForMe.BaseScore = BaseScore

-- The whole character's worth: its own stats and everything it wears (never under 10, so a naked level 1 is not +900 %).
local function Total(worn, spec, base)
	local total = base or BaseScore(spec)
	for slot in pairs(worn) do
		if not UNSCORED[slot] then total = total + WornScore(worn, slot, spec) end
	end
	return math.max(10, total)
end
ForMe.Total = Total

-- The gain for the whole character, in percent (one decimal kept by the caller's format).
local function Gain(score, base, total)
	return (score - base) / math.max(10, total or 10) * 100
end
ForMe.Gain = Gain

--------------------------------------------------------------------------------
-- Sources: the candidates and where each comes from (rebuilt on a full pass; static data, cheap)
--------------------------------------------------------------------------------

-- A reward table (Data/Dungeons.lua's shape): items always given, choices (one of); ids flagged missing left out
-- (reward.missing = true: the whole reward; a list or set of ids: those).
local function RewardIds(reward, add)
	if type(reward) ~= "table" or reward.missing == true then return end
	local missing = {}
	if type(reward.missing) == "table" then
		for k, v in pairs(reward.missing) do
			if type(v) == "number" then missing[v] = true elseif type(k) == "number" and v then missing[k] = true end
		end
	end
	local choices = type(reward.choices) == "table" and reward.choices or {}
	-- An id the data lists as given and as a choice (Deviate Hides, Serpentbloom) is the choice.
	local chosen = {}
	for _, entry in ipairs(choices) do
		local id = type(entry) == "table" and entry.id or entry
		if type(id) == "number" and not missing[id] and not (type(entry) == "table" and entry.missing) then chosen[id] = true end
	end
	for _, list in ipairs({ reward.items or {}, choices }) do
		for _, entry in ipairs(list) do
			local id = type(entry) == "table" and entry.id or entry
			if type(id) == "number" and not missing[id] and not (type(entry) == "table" and entry.missing) and not (list ~= choices and chosen[id]) then
				add(id, list == choices and #choices > 1, #choices)
			end
		end
	end
end
ForMe.RewardIds = RewardIds

local function QuestDone(id)
	if type(id) ~= "number" then return false end
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, id)
	return ok and done == true
end

-- The class quest chains of this character: ns.ClassQuests.Chains (Modules/Guide/ClassQuests.lua: class, faction, race
-- bit), one of each set of alternatives kept; none while Class quests is off. Each race's capital (world coordinates,
-- as the quest data's: continent, x north, y west), for its trainer's chain.
local CAPITAL = { Human = { 0, -8900, 560 }, Dwarf = { 0, -4980, -880 }, Gnome = { 0, -4980, -880 }, NightElf = { 1, 9950, 2280 },
	Orc = { 1, 1600, -4400 }, Troll = { 1, 1600, -4400 }, Tauren = { 1, -1200, 40 }, Scourge = { 0, 1600, 240 } }

local function MyChains()
	local CQ = ns.ClassQuests
	if not CQ then return {} end
	-- Class quests' own switch (0.95.0): off, no class rows (and so no link to its page).
	local F = ns.Features
	if not (F and F.IsOn(F.Get("classQuests"))) then return {} end
	local _, raceFile = UnitRace("player")
	local mine = CQ.Chains()
	-- Alternatives: chains teaching the same spell at the same level to the same races - a character does one of them.
	-- Kept: the one under way (a quest done or in the log), else the one whose first giver stands nearest this race's
	-- capital (its own trainer's chain).
	local function Started(chain)
		for _, id in ipairs(chain.quests) do
			if QuestDone(id) then return true end
			local ok, on = pcall(C_QuestLog.IsOnQuest, id)
			if ok and on == true then return true end
		end
		return false
	end
	local home = CAPITAL[raceFile or ""]
	local function Distance(chain)
		local first = ns.Data.Quests[chain.quests[1]]
		local who = first and first.start
		if not (home and who and who.c and who.x and who.y) then return math.huge end
		if who.c ~= home[1] then return 1e12 end
		return (who.x - home[2]) ^ 2 + (who.y - home[3]) ^ 2
	end
	local picked, out = {}, {}
	for _, chain in ipairs(mine) do
		local id = tostring(chain.spell or chain.name) .. ":" .. tostring(chain.min) .. ":" .. tostring(chain.races) .. ":" .. tostring(chain.side)
		local held = picked[id]
		if not held then
			picked[id] = chain
			out[#out + 1] = chain
		else
			local better = (Started(chain) and not Started(held)) or (Started(chain) == Started(held) and Distance(chain) < Distance(held))
			if better then
				for k, c in ipairs(out) do if c == held then out[k] = chain end end
				picked[id] = chain
			end
		end
	end
	return out
end
ForMe.MyChains = MyChains

local function ChainDone(chain)
	if chain.spell and chain.spell > 0 and IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, chain.spell)
		if ok and known then return true end
	end
	return QuestDone(chain.quests[#chain.quests])
end

-- The books handed in (the tiers count them), from the Library Books module, else from the data.
local function BooksHanded()
	local books = ns.LibraryBooks
	if books and books.Counts then
		local ok, handed = pcall(books.Counts)
		if ok and type(handed) == "number" then return handed end
	end
	local data = ns.Data.LibraryBooks
	local count = 0
	for _, book in ipairs(data and data.books or {}) do
		if book.quest and book.turnIn ~= "trainer" and QuestDone(book.quest) then count = count + 1 end
	end
	return count
end

-- { cands = { { id, src, who, whoKind, display, chance, choice, choices, gate, level, ... } }, srcs = { key -> source } }.
-- A source: kind ("dungeon" / "quest" / "class" / "books"), name, sub (a wing), short, range, level, need / have,
-- choose, index (the dungeon), quest, chain, tier, into (a quest's dungeon source), quests (a dungeon's quests).
local function Sources()
	local cands, srcs = {}, {}
	local added = {} -- one item once per source: a row's key is the two (two recipes for one item left a blank row)
	local function Add(id, key, who, choice, gate, level, extra)
		local once = tostring(id) .. ":" .. tostring(key)
		local kept = added[once]
		if kept then
			-- two recipes for one item: the one already learned stands for it (Greater Mystic Wand)
			if extra and extra.learned and kept.notYet then for k, v in pairs(extra) do kept[k] = v end end
			return
		end
		local c = { id = id, src = key, who = who, choice = choice, gate = gate or 0, level = level }
		if extra then for k, v in pairs(extra) do c[k] = v end end
		added[once] = c
		cands[#cands + 1] = c
	end
	local loot = ns.DungeonLoot
	local wingRange = loot and loot.WingRange or {}
	local seenQuest = {}
	-- The open raids (0.99.525, the user's yes of 2026-12-15; Data/RaidLoot.lua: open): their drops count as a dungeon's do,
	-- unless the tree menu's "..." is off. Tokens carry no stats: the set pieces they buy are not weighed.
	local db = DB()
	for _, raid in ipairs(loot and loot.Raids and (not db or db.forMeRaids ~= false) and loot.Raids() or {}) do
		local data = raid.open and loot.Roster and ns.Data.RaidLoot and ns.Data.RaidLoot[raid.key]
		for _, entry in ipairs(data and loot.Roster(data) or {}) do
			local key = "d:" .. raid.key
			if not srcs[key] then
				srcs[key] = { key = key, kind = "dungeon", name = raid.name, dungeon = raid, range = { raid.min, raid.max }, quests = {}, short = raid.name }
			end
			for _, item in ipairs(entry.items or {}) do
				if type(item.id) == "number" and not item.quest and not item.token then
					local mob = entry.kind == "drops" and not entry.shared and type(item.mobs) == "table" and item.mobs[1] or nil
					local who = entry.kind ~= "drops" and entry.rec and entry.rec.name or entry.shared and "Several bosses" or mob and mob.name or "Any mob inside"
					Add(item.id, key, who, false, math.max(0, raid.min - 5), nil,
						{ entryIndex = entry.index, dungeonKey = raid.key, raid = true, whoKind = entry.kind ~= "drops" and entry.kind or entry.shared and "boss" or "mob",
							display = entry.rec and entry.rec.display, chance = entry.kind ~= "drops" and item.chance or nil, dataName = item.name })
				end
			end
		end
	end
	for index, dungeon in ipairs(G.All()) do
		-- A dungeon not open yet (Forever's "Soon", Data/Forever.lua open = false) offers nothing: its known drops
		-- stay on its Loot tab only.
		local closed = K.Closed(dungeon)
		local data = not closed and ns.Data.Loot and dungeon.key and ns.Data.Loot[dungeon.key]
		local wingOf = {} -- npc id -> its wing, for the dungeon's quests
		local firstSource
		if data and loot and loot.Roster then
			for _, entry in ipairs(loot.Roster(data)) do
				local wing = entry.wing
				if entry.kind == "drops" then wing = nil end
				if entry.rec and entry.rec.id and wing then wingOf[entry.rec.id] = wing end
				for _, item in ipairs(entry.items or {}) do
					local itemWing = wing
					local who = entry.rec and entry.rec.name or "?"
					local whoKind, display, chance = entry.kind, entry.rec and entry.rec.display, nil
					if entry.kind == "drops" then
						local mob = type(item.mobs) == "table" and item.mobs[1]
						itemWing = mob and mob.wing or nil
						who = (mob and mob.name) or (item.container and ("From " .. item.container)) or "Any mob inside"
						whoKind, display, chance = "mob", nil, mob and mob.chance
					end
					local key = "d:" .. dungeon.key .. (itemWing and (":" .. itemWing) or "")
					if not srcs[key] then
						local range = itemWing and wingRange[itemWing] or { dungeon.min or 0, (dungeon.max or 0) > 0 and dungeon.max or nil }
						srcs[key] = { key = key, kind = "dungeon", name = dungeon.name, sub = itemWing, index = dungeon.key and index,
							dungeon = dungeon, range = range, quests = {},
							short = itemWing and ((dungeon.key == "sm" and "SM" or dungeon.name) .. " " .. itemWing) or dungeon.name }
					end
					firstSource = firstSource or key
					if type(item.id) == "number" and not item.quest then
						Add(item.id, key, who, false, math.max(0, (srcs[key].range[1] or 0) - 5), nil,
							{ entryIndex = entry.index, wing = entry.wing, dungeonKey = dungeon.key, dungeonIndex = index, whoKind = whoKind,
								display = display, chance = chance, dataName = item.name })
					end
				end
			end
		end
		-- The dungeon's quests on this side, not done and still offered (not "closed": past the last level the game offers
		-- it at): their reward items (Data/Dungeons.lua, ForeverQuestRewards).
		for _, entry in ipairs(closed and {} or G.Quests(dungeon)) do
			local qkey = entry.key
			local quest = ns.Data.Quests[qkey]
			if quest and not seenQuest[qkey] then
				seenQuest[qkey] = true
				local state = G.State(qkey)
				local id = G.QuestID(qkey)
				local reward = quest.reward
				if not reward and type(id) == "number" and ns.Data.ForeverQuestRewards then reward = ns.Data.ForeverQuestRewards[id] end
				if state ~= "done" and state ~= "unknown" and state ~= "closed" and type(reward) == "table" then
					local key = "q:" .. tostring(qkey)
					local choose = type(reward.choices) == "table" and #reward.choices > 1
					local any = false
					RewardIds(reward, function(itemID, choice, choices)
						any = true
						Add(itemID, key, nil, choice, quest.min or 0, quest.min, { questKey = qkey, dungeonIndex = index, choices = choices })
					end)
					if any then
						-- Its dungeon's source: the wing of the NPC it sends you to, else the dungeon's first.
						local into
						for _, target in ipairs(quest.targets or {}) do
							if target.kind == "npc" and wingOf[target.id] then into = into or ("d:" .. dungeon.key .. ":" .. wingOf[target.id]) end
						end
						into = (into and srcs[into]) and into or firstSource
						local start = quest.start
						srcs[key] = { key = key, kind = "quest", name = G.Title(qkey), level = quest.level or quest.min, quest = qkey,
							index = index, dungeon = dungeon, where = dungeon.name, choose = choose, choices = choose and #reward.choices or 0,
							into = into, short = G.Title(qkey), inside = type(start) == "table" and start.inside and true or false }
						if into and srcs[into] then table.insert(srcs[into].quests, key) end
					end
				end
			end
		end
	end
	-- Class quests: reward ids in the chain's own reward, its quests' rewards or its item list (a chain with none is
	-- left out).
	for i, chain in ipairs(MyChains()) do
		if not ChainDone(chain) then
			local key = "c:" .. i .. ":" .. tostring(chain.name)
			local seen, any, choose = {}, false, false
			local function Take(itemID, choice)
				if seen[itemID] then return end
				seen[itemID] = true
				any = true
				choose = choose or choice
				Add(itemID, key, nil, choice, chain.min or 0, chain.min, { chain = chain })
			end
			-- Ids a quest of the chain already handed out (turned in) are not offered again from the chain's own list.
			for _, q in ipairs(chain.quests) do
				local quest = ns.Data.Quests[q]
				if quest and QuestDone(q) then RewardIds(quest.reward, function(itemID) seen[itemID] = true end) end
			end
			for _, q in ipairs(chain.quests) do
				local quest = ns.Data.Quests[q]
				if quest and not QuestDone(q) then RewardIds(quest.reward, Take) end
			end
			RewardIds(chain.reward, Take)
			RewardIds(chain.rewards, Take)
			for _, item in ipairs(type(chain.items) == "table" and chain.items or {}) do
				local itemID = type(item) == "table" and item.id or item
				if type(itemID) == "number" and not (type(item) == "table" and item.missing) then Take(itemID, false) end
			end
			if any then
				srcs[key] = { key = key, kind = "class", name = chain.name, level = chain.min, chain = chain, choose = choose, short = chain.name }
			end
		end
	end
	-- Library Books: the tiers not handed in; a tier's rewards are one to choose (the board's goal).
	local books = ns.Data.LibraryBooks
	if books and type(books.tiers) == "table" then
		local have = BooksHanded()
		for i, tier in ipairs(books.tiers) do
			if not QuestDone(tier.quest) and type(tier.rewards) == "table" and #tier.rewards > 0 then
				local key = "b:" .. i
				srcs[key] = { key = key, kind = "books", name = ("%d books"):format(tier.books or 0), need = tier.books or 0, have = have,
					tier = tier, choose = #tier.rewards > 1, short = "Library Books" }
				for _, itemID in ipairs(tier.rewards) do
					if type(itemID) == "number" then Add(itemID, key, nil, #tier.rewards > 1, tier.minLevel or 0, tier.minLevel) end
				end
			end
		end
	end
	-- Crafted (2026-10-09; the user's Brawler's Leather Helm, a Forever Leatherworking recipe): one place per profession,
	-- its recipes' gear outputs (Data/Professions.lua P.gear: output -> required level, the level gate before any load).
	-- Your own professions: every piece, learned or not (cand.notYet = not learned: the place counts half, like a level
	-- still to come). Another profession: only what does not bind on pickup (bought from a crafter or the Auction House).
	local Prof, PS = ns.Professions, ns.ProfessionSources
	local data = Prof and Prof.Data and Prof.Data()
	if data and type(data.gear) == "table" and type(data.recipes) == "table" then
		local mine = {}
		for _, p in ipairs(Prof.MyProfessions()) do mine[p.line] = p end
		for line in pairs(data.recipes) do
			local info = Prof.LineInfo(line)
			if info and not info.gathering then
				local key = "p:" .. line
				local any = false
				for _, recipe in ipairs(Prof.Recipes(line)) do
					local level = recipe.item and data.gear[recipe.item]
					local item = level and Prof.Item(recipe.item)
					-- a recipe that takes its own output (the Goblin Mortar remade from a Goblin Mortar) is no way to get one
					local remake = false
					for _, reagent in ipairs(recipe.reagents or {}) do if reagent.id == recipe.item then remake = true end end
					if level and not remake and (mine[line] or not (item and item.bop)) then
						local learned = mine[line] ~= nil and Prof.IsLearned(recipe)
						local need = PS and PS.Required and PS.Required(recipe) or recipe.req or 1
						Add(recipe.item, key, nil, false, level, level > 1 and level or nil,
							{ recipe = recipe, craftLine = line, learned = learned, need = need, notYet = not learned, dataName = item and item.name })
						any = true
					end
				end
				if any then
					srcs[key] = { key = key, kind = "craft", name = info.name, line = line, icon = info.icon, prof = mine[line], short = info.name }
				end
			end
		end
	end
	return cands, srcs
end
ForMe.Sources = Sources

-- The candidate list kept between passes (Task 12, audit #9): Sources() walks every dungeon's loot, quests and recipes,
-- so a pass reuses its last answer while nothing it reads has changed - the level, the faction, the professions (skill
-- lines, and how many recipes each has read as learned), Show, the quests turned in (questGen) and the quest log (a
-- quest taken or dropped can supersede another, or pick which class chain counts). PLAYER_LEVEL_UP, QUEST_TURNED_IN and
-- SKILL_LINES_CHANGED (the events below) drop it outright; so do Invalidate and ForgetItems.
-- Kept also holds the pass's own state: arrived (the ids answered since the last pass), full (the next pass weighs every
-- candidate again), stats (docs/harness/formecache.lua). One local: the main chunk is at Lua's 200-locals limit.
local Kept = { sig = nil, cands = nil, defs = nil, questGen = 0, arrived = {}, full = true, stats = { sources = 0, full = 0, merge = 0 } }
do
	-- The quests in the log: how many and the sum of their ids (a quest taken or dropped changes it).
	local function QuestLogSig()
		local QL = C_QuestLog
		if not (QL and QL.GetNumQuestLogEntries) then return "" end
		local ok, num = pcall(QL.GetNumQuestLogEntries)
		if not ok or type(num) ~= "number" or issecretvalue(num) then return "" end
		local count, sum = 0, 0
		for index = 1, num do
			local id
			local okInfo, info = false, nil
			if QL.GetInfo then okInfo, info = pcall(QL.GetInfo, index) end
			if okInfo and type(info) == "table" then
				if not info.isHeader then id = info.questID end
			elseif QL.GetQuestIDForLogIndex then
				local okID, questID = pcall(QL.GetQuestIDForLogIndex, index)
				if okID then id = questID end
			end
			if type(id) == "number" and not issecretvalue(id) and id > 0 then count, sum = count + 1, sum + id end
		end
		return count .. "+" .. sum
	end

	local function SourcesSig()
		local parts = { tostring(Level()), tostring((UnitFactionGroup("player"))), ShowKey(), tostring(Kept.questGen), QuestLogSig() }
		local Prof = ns.Professions
		if Prof and Prof.MyProfessions then
			for _, p in ipairs(Prof.MyProfessions()) do
				local learned = 0
				if Prof.LearnedSet then for _ in pairs(Prof.LearnedSet(p.line)) do learned = learned + 1 end end
				parts[#parts + 1] = tostring(p.line) .. "/" .. learned
			end
		end
		return table.concat(parts, ":")
	end

	function Kept.Sources()
		local sig = SourcesSig()
		if Kept.cands and Kept.sig == sig then return Kept.cands, Kept.defs end
		Kept.stats.sources = Kept.stats.sources + 1
		local cands, defs = Sources()
		Kept.sig, Kept.cands, Kept.defs = sig, cands, defs
		return cands, defs
	end

	function Kept.Drop() Kept.sig, Kept.cands, Kept.defs = nil, nil, nil end
end

--------------------------------------------------------------------------------
-- Loading: the candidates left after the cheap gates, 20 a frame; answers merged every 0.5 s
--------------------------------------------------------------------------------

local Merge -- below
-- The items the last pass waits for (A.WatchItems, listening while the view is up): an answer, loaded or failed, merges;
-- a failed one is remembered (watch.failed) and never asked for again. Kept.arrived: the ids answered since the last
-- pass, the only candidates the merge weighs again.
local watch = A.WatchItems(nil, function(batch)
	for id in pairs(batch) do Kept.arrived[id] = true end
	Merge()
end, 0, true, Guard)
local waiting, failed = watch.waiting, watch.failed
local queue, queued, requested = {}, {}, {}
local RETRY = 10 -- seconds before an item still unanswered is asked for again
local pumping = false

local function Pump()
	pumping = false
	local n = 0
	while #queue > 0 and n < 20 do
		local id = table.remove(queue, 1)
		queued[id] = nil
		if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
		n = n + 1
	end
	if #queue > 0 and not pumping then
		pumping = true
		C_Timer.After(0, Guard(Pump))
	end
end

function Request(id)
	if failed[id] then return end
	waiting[id] = true
	if queued[id] then return end
	local now = GetTime and GetTime() or 0
	if requested[id] and now - requested[id] < RETRY then return end
	requested[id] = now
	queued[id] = true
	queue[#queue + 1] = id
	if not pumping then
		pumping = true
		C_Timer.After(0, Guard(Pump))
	end
end
ForMe.Request = function(id) Request(id) end

--------------------------------------------------------------------------------
-- The full pass
--------------------------------------------------------------------------------

local cache -- the last pass
local dirty = true
function Kit.MarkDirty() dirty = true end

-- One candidate's rows in a pass: { { bucket ("up" / "loading" / "vary"), slot, row }, ... }; NONE when it gives none.
-- X: the pass's context (worn, wornIds, spec, limit, level, total, defs).
do
	local NONE = {}
	local IN_ORDER = {}
	for _, slot in ipairs(ORDER) do IN_ORDER[slot] = true end
	function Kept.CandRows(c, X)
		if X.wornIds[c.id] or (c.gate or 0) > X.limit then return NONE end
		local info = Instant(c.id)
		local kind = info and info.kind
		-- Usable within Show's limit: mail for a hunter of 37 is a "Level 40" row, like any item of a later level
		-- (until 0.99.96 it was hidden until 40, whatever Show said).
		if not (kind and Usable(c.id, kind, math.max(X.limit, X.level))) then return NONE end
		local facts = Facts(c.id)
		-- The client could not load it: left out for good.
		if not facts and failed[c.id] then return NONE end
		if not facts then
			Request(c.id)
			local out = {}
			for _, slot in ipairs(SlotsOfKind(kind)) do
				if IN_ORDER[slot] then out[#out + 1] = { "loading", slot, { key = "l" .. c.id .. ":" .. c.src, id = c.id, src = c.src, icon = info.icon, slot = slot, cand = c, loading = true } } end
			end
			return out
		end
		-- The higher of the item's own requirement and its source's (a quest's level): Drakefire Amulet asks for 50, its
		-- quest for 55. And the armour step at 40 when it is what keeps the item from being worn now.
		local req = math.max(type(facts.req) == "number" and facts.req or 1, c.level or 1)
		if X.level < 40 and not Usable(c.id, kind) then req = math.max(req, 40) end
		-- Class- or race-only items (Dungeon Set pieces, class rewards): only for those listed.
		if req > X.limit or facts.allowed == false then return NONE end
		local worn, level = X.worn, X.level
		local slot, base, isNew, score = Target(kind, facts.stats, worn, X.spec)
		-- What is worn there not answered yet: no amount until it is (it was requested; the merge re-scores).
		local wornWaits = slot and ((worn[slot] and worn[slot].loading) or ((kind == "twohand" or kind == "onehand") and worn.off and worn.off.loading))
		if not slot or wornWaits then return NONE end
		local S = X.defs[c.src]
		local books = S and S.kind == "books" and math.max(0, (S.need or 0) - (S.have or 0)) or 0
		if facts.random then
			-- A random suffix: the base item's stats are not what drops (rulebook "Item links: random suffixes are bonus
			-- IDs"); "stats vary", never weighed, never a place's reason.
			return { { "vary", slot, { key = "v" .. c.id .. ":" .. c.src, id = c.id, slot = slot, src = c.src, who = c.who,
				choice = c.choice, req = req, later = req > level, books = books, vary = true, pct = -1, facts = facts, cand = c, kind = kind } } }
		end
		local slotPct, new = Amount(score, base, isNew)
		if not slotPct then return NONE end
		return { { "up", slot, { key = "u" .. c.id .. ":" .. c.src, id = c.id, slot = slot, src = c.src, who = c.who,
			choice = c.choice, req = req, later = req > level, books = books, pct = Gain(score, base, X.total), slotPct = slotPct, isNew = new,
			score = score, base = base, facts = facts, cand = c, kind = kind } } }
	end

	-- What every row of a pass depends on besides its own item: the weights, Show, the level, the whole character's worth,
	-- dual wield and each worn link (and whether it is loaded yet). The same signature and the same candidate list: the
	-- last pass's rows stand, and only the items that arrived are weighed again.
	function Kept.RowSig(spec, show, level, worn, total)
		local parts = { tostring(spec.key), tostring(spec.weights), tostring(spec.role), tostring(show), tostring(level),
			("%.6f"):format(total), tostring(DualWield()) }
		for _, slot in ipairs(ORDER) do
			local w = worn[slot]
			parts[#parts + 1] = w and (tostring(w.link) .. (w.loading and "*" or "")) or "-"
		end
		return table.concat(parts, "\001")
	end
end

local function Compute()
	specCache = nil
	local spec, show = Spec(), ShowKey()
	local level = Level()
	local limit = Limit(show)
	local worn = Worn()
	local total = Total(worn, spec)
	local cands, defs = Kept.Sources()
	local rowSig = Kept.RowSig(spec, show, level, worn, total)
	local prev = cache
	local merge = not Kept.full and prev ~= nil and prev.rowsOf ~= nil and prev.cands == cands and prev.rowSig == rowSig
	local redo = Kept.arrived
	Kept.arrived, Kept.full = {}, false
	if not merge then
		-- What the pass waits for is decided afresh (an item that loaded while the view was away is not waited for);
		-- the worn items still loading are asked for again (Worn asked before the slate was wiped).
		watch:Clear()
		for _, w in pairs(worn) do if w.loading and w.id then Request(w.id) end end
	end
	local wornIds, byId = {}, {}
	for _, w in pairs(worn) do if w.id then wornIds[w.id] = true end end
	if merge then
		byId = prev.byId
	else
		for _, c in ipairs(cands) do
			byId[c.id] = byId[c.id] or {}
			table.insert(byId[c.id], c)
		end
	end
	local X = { worn = worn, wornIds = wornIds, spec = spec, limit = limit, level = level, total = total, defs = defs }
	local rowsOf = {}
	if merge then
		Kept.stats.merge = Kept.stats.merge + 1
		local before = prev.rowsOf
		for i, c in ipairs(cands) do rowsOf[i] = redo[c.id] and Kept.CandRows(c, X) or before[i] end
	else
		Kept.stats.full = Kept.stats.full + 1
		for i, c in ipairs(cands) do rowsOf[i] = Kept.CandRows(c, X) end
	end
	local ups, loading, vary = {}, {}, {}
	for _, slot in ipairs(ORDER) do loading[slot], vary[slot] = {}, {} end
	for i = 1, #cands do
		for _, entry in ipairs(rowsOf[i]) do
			local bucket, slot, row = entry[1], entry[2], entry[3]
			if bucket == "up" then ups[#ups + 1] = row
			elseif bucket == "loading" then table.insert(loading[slot], row)
			else table.insert(vary[slot], row) end
		end
	end
	table.sort(ups, function(a, b)
		if a.pct ~= b.pct then return a.pct > b.pct end
		if a.req ~= b.req then return a.req < b.req end
		return a.key < b.key
	end)
	local bySlot = {}
	for _, slot in ipairs(ORDER) do bySlot[slot] = {} end
	for _, u in ipairs(ups) do table.insert(bySlot[u.slot], u) end
	-- Places: per slot the place's best gain (a choice counts once, its best), summed; half when it needs more levels
	-- or books.
	local srcs = {}
	for _, u in ipairs(ups) do
		local s = srcs[u.src]
		if not s then
			s = { key = u.src, S = defs[u.src], ups = {}, slots = {} }
			srcs[u.src] = s
		end
		s.ups[#s.ups + 1] = u
		s.slots[u.slot] = math.max(s.slots[u.slot] or 0, u.pct)
	end
	for _, s in pairs(srcs) do
		local best, sum = 0, 0
		for _, v in pairs(s.slots) do best = math.max(best, v) sum = sum + v end
		local choose = s.S and s.S.choose
		s.value = choose and best or sum
		s.count = choose and 1 or #s.ups
		s.now = false
		-- A recipe not learned yet counts like a level still to come (crafted places).
		for _, u in ipairs(s.ups) do if not u.later and u.books == 0 and not (u.cand and u.cand.notYet) then s.now = true end end
		if not s.now then s.value = s.value * 0.5 end
	end
	-- A dungeon takes in the quests picked up for it (their count, value and slots).
	for _, s in pairs(srcs) do
		s.own, s.inside = s.count, {}
		if s.S and s.S.kind == "dungeon" then
			for _, q in ipairs(s.S.quests or {}) do
				local Q = srcs[q]
				if Q then
					s.inside[#s.inside + 1] = q
					s.count = s.count + Q.count
					s.value = s.value + Q.value
					for slot, v in pairs(Q.slots) do s.slots[slot] = math.max(s.slots[slot] or 0, v) end
				end
			end
		end
	end
	local ranked = {}
	for _, s in pairs(srcs) do ranked[#ranked + 1] = s end
	table.sort(ranked, function(a, b)
		if a.value ~= b.value then return a.value > b.value end
		return a.key < b.key
	end)
	-- With the best of each slot: the best gain per slot (rings and trinkets each slot apart), summed.
	local bestSum, bestByFamily, counted = 0, {}, {}
	for _, slot in ipairs(SCORED) do
		local best = bySlot[slot][1]
		if best then
			counted[slot] = best.pct
			local fam = Family(slot)
			bestByFamily[fam] = math.max(bestByFamily[fam] or 0, best.pct)
		end
	end
	-- A two-hand weapon and an off-hand piece are not worn together: the better of the two-hand alone and the best
	-- one-hand with the best off-hand (0.99.96: both were added).
	do
		local two, off = bySlot.main and bySlot.main[1], bySlot.off and bySlot.off[1]
		if two and two.kind == "twohand" and off then
			local one
			for _, row in ipairs(bySlot.main) do if row.kind ~= "twohand" then one = row break end end
			-- (no one-hand to go with the off-hand piece: the two-hand stands alone - a tank's shield is offered under a
			-- worn two-hand, and the two are not worn together either)
			if not one or two.pct >= one.pct + off.pct then counted.off = nil else counted.main = one.pct end
		end
	end
	for _, slot in ipairs(SCORED) do bestSum = bestSum + (counted[slot] or 0) end
	local waitingAny = false
	for _ in pairs(waiting) do waitingAny = true break end
	local wornLoading = {}
	for slot, w in pairs(worn) do if w.loading then wornLoading[slot] = true end end
	return { ups = ups, bySlot = bySlot, loading = loading, vary = vary, wornLoading = wornLoading, srcs = srcs, defs = defs, ranked = ranked,
		next = ranked[1], worn = worn, wornIds = wornIds, byId = byId, total = total, bestSum = bestSum, bestByFamily = bestByFamily,
		spec = spec, show = show, level = level, waiting = waitingAny, cands = cands, rowsOf = rowsOf, rowSig = rowSig, merged = merge }
end
ForMe.Compute = Compute

local function Current()
	if dirty or not cache then
		cache = Compute()
		dirty = false
	end
	return cache
end
ForMe.Current = Current

-- What an item would bring this character (the picker's values, the BiS view, other modules): { pct, slotPct, vary,
-- facts, later, req, loading } against the given doll slot (or where For me would put it), nil when it cannot go there.
function ForMe.Value(id, slot, suffix, C)
	C = C or Current()
	local info = Instant(id)
	local kind = info and info.kind
	if not kind then return nil end
	local facts = Facts(id)
	if not facts then
		Request(id)
		return { loading = true, kind = kind, icon = info.icon }
	end
	local req = (type(facts.req) == "number" and facts.req > 1) and facts.req or 1
	local out = { facts = facts, kind = kind, req = req, later = req > C.level }
	local stats = facts.stats
	if facts.random then
		stats = suffix and SuffixStats(id, suffix) or nil
		if not stats then out.vary = true return out end
	end
	local score, base
	if slot then
		score = Score(stats, C.spec, HandOf(slot), HitRoom(C.worn, C.spec, slot, kind == "twohand" and "off" or nil))
		base = BaseAt(slot, kind, C.worn, C.spec)
	else
		local isNew
		slot, base, isNew, score = Target(kind, stats, C.worn, C.spec)
		if not slot then return nil end
		out.isNew = isNew
	end
	out.slot, out.score, out.base = slot, score, base
	out.pct = Gain(score, base, C.total)
	out.slotPct = Amount(score, base, not C.worn[slot])
	return out
end

-- The bag path's own context (bags, tooltips, the roll badge): { spec, worn, total, level, sig } - never the panel's
-- full pass (Compute stays the panel's). Cached per equipment and weights: sig = the weights key, the level and every
-- worn link, so any equipment change (even one worth nothing) gives a new context. A worn item not loaded yet:
-- loading = true and nothing cached (no load request for it here).
local light = { sig = nil, C = nil }
local function LightSignature(spec)
	local parts = { spec.key or "?", tostring(Level()) }
	for _, slot in ipairs(ORDER) do
		local link = GetInventoryItemLink("player", INV[slot])
		parts[#parts + 1] = (type(link) == "string" and not issecretvalue(link)) and link or "-"
	end
	return table.concat(parts, "\001")
end
local function LightContext()
	local spec = Spec()
	local sig = LightSignature(spec)
	if light.C and light.sig == sig then return light.C end
	local worn = Worn(true)
	local loading = false
	for slot, w in pairs(worn) do if w.loading and not UNSCORED[slot] then loading = true end end
	local C = { spec = spec, worn = worn, level = Level(), sig = sig, loading = loading }
	if loading then return C end
	C.total = Total(worn, spec)
	light.sig, light.C = sig, C
	return C
end

-- Bags, tooltips, the roll badge (wave 4 part B, Modules/Character/GearData.lua's Gear.Gain): an item link scored with
-- the active weights against its own slot (its own suffix: the link carries it), cached per link in the context it
-- was weighed in (a new context, a new cache). Asks the client for nothing but this item.
-- { pct = the whole character's gain when it is an upgrade (+3 % for its slot), else nil; gain = the gain either way;
-- slotPct, slot, later (needs a higher level), stats, kind } - { loading = true } (never cached) - or nil (no place).
local scoreCache = { key = nil, byLink = {} }
function ForMe.ScoreLink(link)
	if type(link) ~= "string" or issecretvalue(link) then return nil end
	local C = LightContext()
	-- What it would be weighed against is not loaded: no answer yet (no false arrow), none cached.
	if C.loading then return { loading = true } end
	if scoreCache.key ~= C.sig then scoreCache.key, scoreCache.byLink = C.sig, {} end
	local hit = scoreCache.byLink[link]
	if hit ~= nil then return hit or nil end
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
	local kind = KIND[equipLoc or ""]
	if not kind then return nil end
	local name, _, _, _, req = C_Item.GetItemInfo(link)
	if not name then return { loading = true } end -- not cached: asked again when the item has loaded
	local id = tonumber(link:match("item:(%d+)"))
	if id and not Usable(id, kind) then scoreCache.byLink[link] = false return nil end
	-- "Classes:" / "Races:" on its tooltip: not this character's (the pass has the same rule, CandRows)
	if id and TipFacts(id).allowed == false then scoreCache.byLink[link] = false return nil end
	local ok, raw = pcall(C_Item.GetItemStats, link)
	if not ok or type(raw) ~= "table" then return nil end
	local stats = Normalize(raw)
	local slot, base, isNew, score = Target(kind, stats, C.worn, C.spec)
	if not slot then scoreCache.byLink[link] = false return nil end
	local slotPct = Amount(score, base, isNew)
	local gain = Gain(score, base, C.total)
	hit = { pct = slotPct and gain or nil, gain = gain, slotPct = slotPct, upgrade = slotPct ~= nil, slot = slot, isNew = isNew,
		later = (tonumber(req) or 0) > C.level, state = (tonumber(req) or 0) > C.level and "later" or "ok", stats = stats, kind = kind }
	scoreCache.byLink[link] = hit
	return hit
end

local Delta -- below (Tooltips)
-- The bag tooltip's Shift view: "+3 Agility, +5 Stamina" against what is worn in the item's slot, "" when none.
function ForMe.LinkDelta(link)
	local hit = ForMe.ScoreLink(link)
	if type(hit) ~= "table" or hit.loading or not hit.slot then return "" end
	return Delta({ slot = hit.slot, kind = hit.kind, facts = { stats = hit.stats } }, LightContext())
end

-- Gear data (Modules/Character/GearData.lua) reads the active BiS list through here: list, its id.
function ForMe.ActiveList()
	local list = ns.BiS and ns.BiS.ActiveList and ns.BiS.ActiveList()
	return list, list and list.id
end

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

local Plural = A.Plural

local function PctText(pct)
	if pct >= 0 then return ("+%.1f%%"):format(pct) end
	return ("%.1f%%"):format(pct)
end
ForMe.PctText = PctText

-- What 1 of a weight is worth in the main stat (the primary attribute with the largest weight), for the spec line's
-- tooltip: { label, worth } sorted by worth, the main stat itself left out.
local WORTH_LABEL = { RangedDps = "Ranged DPS", MainHandDps = "Main hand DPS", OffHandDps = "Off hand DPS", MeleeCrit = "% Critical Strike",
	MeleeHit = "% Hit Chance", SpellCrit = "% Spell Critical Strike", SpellHit = "% Spell Hit", SpellHaste = "% Spell Haste",
	MeleeSpeedMultiplier = "% Attack Speed", RangedSpeedMultiplier = "% Attack Speed", AttackPower = "Attack Power",
	RangedAttackPower = "Ranged Attack Power", FeralAttackPower = "Feral Attack Power", SpellPower = "Spell Power", MP5 = "Mana per 5 sec.",
	Defense = "Defense", Dodge = "% Dodge", Parry = "% Parry", Block = "% Block", BlockValue = "Block Value", Armor = "Armor",
	Strength = "Strength", Agility = "Agility", Stamina = "Stamina", Intellect = "Intellect", Spirit = "Spirit",
	ShadowPower = "Shadow Damage", FirePower = "Fire Damage", FrostPower = "Frost Damage", ArcanePower = "Arcane Damage", NaturePower = "Nature Damage" }
local function Worths(spec)
	local w = spec and spec.weights or {}
	local main, mainW = nil, 0
	for _, stat in ipairs({ "Strength", "Agility", "Intellect" }) do
		if (w[stat] or 0) > mainW then main, mainW = stat, w[stat] end
	end
	local out = {}
	if not main then return out, nil end
	for name, weight in pairs(w) do
		local label = WORTH_LABEL[name]
		if label and name ~= main and weight > 0 and not (spec.role == "RANGED" and MELEE_ONLY[name]) then
			if name == "SpellPower" and spec.role == "HEALER" then label = "Healing" end
			out[#out + 1] = { label = label, worth = weight / mainW, name = name }
		end
	end
	table.sort(out, function(a, b) if a.worth ~= b.worth then return a.worth > b.worth end return a.label < b.label end)
	return out, main
end
ForMe.Worths = Worths

local function WorthText(entry, main)
	local label = entry.label
	local one = label:sub(1, 1) == "%" and ("1" .. label) or ("1 " .. label)
	return ("%s = %.1f %s"):format(one, entry.worth, main)
end
ForMe.WorthText = WorthText

local SPEC_NOTE = { talents = "from your talents", chosen = "chosen", none = "no talents yet" }

--------------------------------------------------------------------------------
-- Where an item comes from (the rows' source lines: DungeonsFinderForMeModel.lua)
--------------------------------------------------------------------------------

-- The best place an item comes from (its first source in the pass's own order: dungeons before quests, books, class).
local function PlaceOf(C, id)
	local list = C.byId[id]
	if not list then return nil end
	local best
	for _, c in ipairs(list) do
		local S = C.defs[c.src]
		if S then
			local key = c.src
			-- A quest picked up inside a dungeon rides in that dungeon's card.
			if S.kind == "quest" and S.into and C.defs[S.into] then key = S.into end
			if not best or (S.kind == "dungeon" and C.defs[best.place].kind ~= "dungeon") then best = { place = key, cand = c } end
		end
	end
	return best
end
ForMe.PlaceOf = PlaceOf

local ChooseSlot, GoThere, SetShow, SetSpec -- below

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local function StatName(key)
	if key == "RESISTANCE0_NAME" then return rawget(_G, "RESISTANCE0_NAME") or "Armor" end
	local text = rawget(_G, "ITEM_MOD_" .. key .. "_SHORT")
	if type(text) == "string" then return text end
	return key:lower():gsub("_", " ")
end

-- "+3 Agility, +5 Stamina, +21 Armor": the four stats that change most for the weights.
function Delta(r, C)
	local worn = C.worn[r.slot]
	local old = worn and worn.stats or {}
	if r.kind == "twohand" and C.worn.off and not (C.worn.main and C.worn.main.twoHand) then
		local merged = {}
		for k, v in pairs(old) do merged[k] = v end
		for k, v in pairs(C.worn.off.stats or {}) do merged[k] = (merged[k] or 0) + v end
		old = merged
	end
	local new = r.facts and r.facts.stats or {}
	local keys, list = {}, {}
	for k in pairs(new) do keys[k] = true end
	for k in pairs(old) do keys[k] = true end
	for k in pairs(keys) do
		local d = (new[k] or 0) - (old[k] or 0)
		if math.abs(d) > 0.001 then
			local weight = k == "DAMAGE_PER_SECOND" and 2 or StatWeight(k, C.spec)
			list[#list + 1] = { k = k, d = d, w = math.abs(d * weight) }
		end
	end
	table.sort(list, function(a, b) if a.w ~= b.w then return a.w > b.w end return a.k < b.k end)
	local parts = {}
	for i = 1, math.min(4, #list) do
		local e = list[i]
		local value = e.k == "DAMAGE_PER_SECOND" and ("%.1f"):format(e.d) or tostring(math.floor(e.d + (e.d > 0 and 0.5 or -0.5)))
		parts[#parts + 1] = (e.d > 0 and "+" or "") .. value .. " " .. StatName(e.k)
	end
	return table.concat(parts, ", ")
end
ForMe.Delta = Delta

-- Where the recipe of a crafted row drops (ns.DungeonLootRecipes.DropOf: { dungeon, index, item, text }), or nil: only
-- for the character's own profession while the recipe is not learned - a known recipe needs no drop, and another
-- profession's recipe is nothing the character can learn.
function ForMe.RecipeDrop(S, c)
	local Recipes = ns.DungeonLootRecipes
	if not (S and S.kind == "craft" and S.prof and c and c.recipe and not c.learned and Recipes) then return nil end
	return Recipes.DropOf(c.recipe)
end

--------------------------------------------------------------------------------
-- Choices
--------------------------------------------------------------------------------

-- A slot opened (a doll slot or an overview row clicked; the same slot again, or "All slots", closes it): the view
-- starts its list at the top on a page change.
function ChooseSlot(panel, slot)
	if FS.slot == slot then FS.slot = nil else FS.slot = slot end
	Kit.Draw(panel, "slot")
end

function SetShow(panel, key)
	local db = DB()
	if db then db.forMeShow = key end
	dirty = true
	Kit.Draw(panel, "filter")
end

-- "Raid drops" (0.99.525): the open raids' loot among the upgrades.
function Kit.RaidsOn() local db = DB() return not db or db.forMeRaids ~= false end
function Kit.SetRaids(panel, on)
	local db = DB()
	if db then db.forMeRaids = on and true or false end
	ForMe.Invalidate()
	Kit.Draw(panel, "filter")
end

-- The weights override (nil = from talents); the line's text changes at once, the rows in place.
function SetSpec(panel, tab)
	local db = DB()
	if db then
		db.forMeSpec = type(db.forMeSpec) == "table" and db.forMeSpec or {}
		db.forMeSpec[ns.CharacterKey()] = tab
	end
	specCache = nil
	dirty = true
	-- Everything else that weighs with these weights hears of it: bag arrows (their cached answers dropped), the
	-- Character frame's enchant dots and the spec stat pane (Modules/Character/GearData.lua's OnChange listeners).
	if ns.Gear and ns.Gear.Invalidate then ns.Gear.Invalidate() end
	Kit.Draw(panel, "filter")
end

--------------------------------------------------------------------------------
-- Go there: the row's place in the window (or the Library board, Guide > Class, Wowhead)
--------------------------------------------------------------------------------

-- A class quest's Go (Modules/Guide/ClassQuests.lua's NextQuest and Go): the arrow at the hand-in of the chain's quest
-- in your log, else at the next quest's giver; why is printed when it cannot go.
local function ClassGo(chain)
	local CQ = ns.ClassQuests
	if not (chain and CQ and ns.Nav and ns.Nav.SetTarget) then return false end
	local id = CQ.NextQuest(chain)
	if not id then
		ns.Print(("%s: every quest of it is done."):format(chain.name or "?"))
		return false
	end
	return CQ.Go(chain, id)
end

-- The card of a quest in the Dungeon quests list (the quest's own, or the chain card holding it).
local function FindCard(panel, questKey)
	for _, card in ipairs(panel.questRows or {}) do
		if card:IsShown() and card.key == questKey then return card end
	end
	for _, card in ipairs(panel.questRows or {}) do
		local chain = card:IsShown() and panel.sorted and panel.sorted.chains and panel.sorted.chains[card.key]
		for _, step in ipairs(chain or {}) do if step == questKey then return card end end
	end
	return nil
end

-- Where a row's click went last (docs/harness/dungeons.lua): { kind, ... }.
ForMe.lastGo = nil

function GoThere(panel, u)
	FS.row = u.id
	local S = Current().defs[u.src]
	if not S then return end
	local finder = panel.finder
	if S.kind == "dungeon" then
		local c = u.cand
		local loot = ns.DungeonLoot
		-- The Dungeon loot tab turned off: nowhere to go (the row's tooltip says how to turn it on); nothing changed.
		local raid = c and c.raid and loot and loot.OpenOn
		if not (c and (c.dungeonIndex or raid) and loot and loot.Reveal) or not (K.LootOn and K.LootOn()) then
			ForMe.lastGo = { kind = "none" }
			return
		end
		loot.Reveal(S.dungeon, c.entryIndex, c.wing, u.id)
		if raid then loot.OpenOn(finder, S.dungeon.key) else K.GoTo(finder, "loot", c.dungeonIndex) end
		local row = loot.MarkItem and loot.MarkItem(panel, u.id)
		ForMe.lastGo = { kind = "loot", dungeon = S.dungeon.key, item = u.id, row = row ~= nil }
	elseif S.kind == "quest" then
		-- The Dungeon quests tab turned off: nowhere to go (the row's tooltip says how to turn it on); nothing changed.
		if not (K.QuestsOn and K.QuestsOn()) then
			ForMe.lastGo = { kind = "none" }
			return
		end
		K.GoTo(finder, "quests", S.index)
		local card = FindCard(panel, S.quest)
		if not card and panel.sorted then
			-- Its group folded: that group (only) unfolded for this.
			for group, entries in pairs(panel.sorted.groups or {}) do
				for _, entry in ipairs(entries) do
					local holds = entry.key == S.quest
					for _, step in ipairs(panel.sorted.chains and panel.sorted.chains[entry.key] or {}) do if step == S.quest then holds = true end end
					if holds then K.S.groups[group] = true end
				end
			end
			K.Render(finder)
			card = FindCard(panel, S.quest)
		end
		local Zoom = ns.DungeonFinderZoom
		if card and Zoom then
			Zoom.Open(panel, card)
			if card.key ~= S.quest and Zoom.ChooseStep then Zoom.ChooseStep(panel, S.quest) end
		end
		ForMe.lastGo = { kind = "quest", quest = S.quest, card = card and card.key, zoom = K.S.zoom }
	elseif S.kind == "books" then
		local books = ns.LibraryBooks
		if books and books.Show then
			books.Show()
			if books.SetGoal then books.SetGoal(u.id, true) end
		end
		ForMe.lastGo = { kind = "books", goal = u.id }
		Kit.Draw(panel, "quiet")
	elseif S.kind == "craft" then
		-- The Recipes window on that recipe (Modules/Professions/Recipes.lua): beside nothing, over Blizzard's Professions
		-- window when it is open; the recipe's own tab (Not learned / Profit) and its row selected.
		local c = u.cand or {}
		-- A recipe not learned that a dungeon drops: that dungeon's Recipes list on the recipe's profession, its row
		-- marked (0.99.106; the Dungeon loot tab on - else the Recipes window, as before).
		local drop = ForMe.RecipeDrop(S, c)
		local loot = ns.DungeonLoot
		if drop and loot and loot.RevealRecipe and K.LootOn and K.LootOn() and loot.RevealRecipe(drop.dungeon, drop.item) then
			K.GoTo(finder, "loot", drop.index)
			local row = loot.MarkItem and loot.MarkItem(panel, drop.item)
			ForMe.lastGo = { kind = "recipes", dungeon = drop.dungeon.key, item = drop.item, row = row ~= nil }
			return
		end
		local R = ns.Recipes
		local opened = c.recipe and R and R.OpenRecipe and R.OpenRecipe(c.recipe.spell) or false
		ForMe.lastGo = { kind = "recipe", spell = c.recipe and c.recipe.spell, opened = opened and true or false }
	elseif S.kind == "class" then
		-- (A class row exists only while Class quests is on: MyChains.)
		if ns.Panel and ns.Panel.ShowPage then ns.Panel.ShowPage("classQuests") end
		local went = ClassGo(S.chain)
		ForMe.lastGo = { kind = "class", chain = S.chain and S.chain.name, arrow = went }
		Kit.Draw(panel, "quiet")
	end
end

-- From a Dungeon loot row's right-click: For me, on that item's slot (Upgrades).
function ForMe.OpenItem(panel, itemID)
	local info = itemID and Instant(itemID)
	local slots = info and info.kind and SlotsOfKind(info.kind)
	FS.slot = slots and slots[1] or nil
	if ns.BiS and ns.BiS.ShowUpgrades then ns.BiS.ShowUpgrades() end
	K.GoTo(panel.finder, "forme")
end

--------------------------------------------------------------------------------
-- Showing and hiding with the mode; the first-run introduction
--------------------------------------------------------------------------------

function ForMe.Draw(panel)
	local fm = panel.fm
	local first = not (fm and fm.root:IsShown())
	-- Opening: a fresh pass (quests taken or gear bought while the window was closed count; the candidate list is kept
	-- when its signature says nothing it reads changed).
	if first then dirty, Kept.full = true, true end
	Kit.Draw(panel, first and nil or "quiet")
end

function ForMe.Hide(panel)
	local fm = panel.fm
	if not fm then return end
	fm.inset:Hide()
	for _, frame in ipairs(fm.tabLine) do frame:Hide() end
	if panel.bannerRule then panel.bannerRule:Show() end
	if ns.BiS and ns.BiS.ClosePopups then ns.BiS.ClosePopups(true) end
	if Kit.Away then Kit.Away(fm) end -- the hover, the try-on and the reward banner (DungeonsFinderForMeView.lua)
	fm.drawn = nil -- the next opening moves nothing
end

-- The plate's level over its owner (Hook.Show def.level): past every frame of For me's inset, at least Hook's 40.
local function TopLevel(frame, top)
	top = math.max(top, frame:GetFrameLevel() or 0)
	for _, child in ipairs({ frame:GetChildren() }) do top = TopLevel(child, top) end
	return top
end
local function PlateLevel(panel)
	local fm, col = panel.fm, panel.col
	if not (fm and fm.inset and col) then return nil end
	return math.max(40, TopLevel(fm.inset, 0) - (col:GetFrameLevel() or 0) + 10)
end

function ForMe.HookDef(panel)
	return {
		key = "lfgForMe", title = "For me", icon = FORME_ICON,
		what = "Your gear slot by slot: the best in slot list you follow, or every upgrade you can get, weighed for your talent tree.",
		steps = {
			{ atlas = "worldquest-tracker-checkmark", icon = "Interface\\RaidFrame\\ReadyCheck-Ready", a = "Read the doll", b = "a check is your best in slot" },
			{ atlas = "Dungeon", icon = "Interface\\Icons\\Achievement_Dungeon_ClassicDungeonMaster", a = "Open a slot", b = "its picks and where they drop" },
			{ atlas = "auctionhouse-icon-favorite", icon = "Interface\\Common\\FavoritesIcon", a = "Edit a list", b = "right-click a slot on the doll" },
		},
		why = "Weighed for the tree with most talent points; the tree dropdown (top right) changes the weights and how far ahead Upgrades looks.",
		button = "Got it", buttonWidth = 120, dims = { panel.forme },
		-- For me draws in its own inset beside the column that owns the plate, its rows above the plate's usual level
		-- (2026-11-05, in game: the slot list painted through the plate and took its X's and button's clicks). The plate
		-- goes just over For me's topmost frame, in the same strata, so it never rises over other windows.
		level = function() return PlateLevel(panel) end,
	}
end

--------------------------------------------------------------------------------
-- Events: debounced full passes, answers merged every 0.5 s
--------------------------------------------------------------------------------

local function VisiblePanel()
	local panel = K.OpenPanel()
	if panel and panel.fm and panel.fm.root:IsVisible() then return panel end
	return nil
end
ForMe.VisiblePanel = VisiblePanel

local pass = { pending = false, how = nil, equip = nil }
local function Refresh(how, equipSlots, delay)
	dirty = true
	pass.how = pass.how == "equip" and "equip" or how
	if equipSlots then
		pass.equip = pass.equip or {}
		for slot in pairs(equipSlots) do pass.equip[slot] = true end
	end
	if pass.pending then return end
	pass.pending = true
	C_Timer.After(delay or 0.25, Guard(function()
		pass.pending = false
		local h = pass.how
		pass.how, pass.equip = nil, nil
		local panel = VisiblePanel()
		if not panel then return end
		if h == "equip" and Kit.Redress then Kit.Redress(panel.fm) end
		Kit.Draw(panel, h or "filter")
	end))
end
ForMe.Refresh = Refresh

Merge = ns.Debounce(0.5, Guard(function()
	dirty = true
	local panel = VisiblePanel()
	if not panel then return end
	panel.fm.merged = true
	Kit.Draw(panel, "merge")
end))

local SLOT_OF_INV = {}
for slot, inv in pairs(INV) do SLOT_OF_INV[inv] = slot end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, a)
	if event == "PLAYER_EQUIPMENT_CHANGED" then
		Kit.equipSeen = true -- the view's reward moment (DungeonsFinderForMeView.lua RewardSlot)
		local slot = SLOT_OF_INV[a or 0]
		Refresh("equip", slot and { [slot] = true } or nil)
	elseif event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_TALENT_UPDATE" or event == "CHARACTER_POINTS_CHANGED" then
		-- The tree with most points may have changed: one pass, 0.5 s after the last of a burst.
		specCache = nil
		Refresh("filter", nil, 0.5)
	else
		-- PLAYER_LEVEL_UP, QUEST_TURNED_IN, SKILL_LINES_CHANGED: the candidate list rebuilt, every candidate weighed again.
		if event == "QUEST_TURNED_IN" then Kept.questGen = Kept.questGen + 1 end
		Kept.Drop()
		Kept.full = true
		Refresh("filter")
	end
end))
-- The events of a list the client knows, registered or dropped (a function: the main chunk is at Lua's 200-locals limit).
function Kept.Listen(list, on)
	for _, event in ipairs(list) do
		if C_EventUtils.IsEventValid(event) then
			if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
		end
	end
end
-- Only while a feature that weighs gear is on (ns.GearEngineWanted, Modules/Character/GearData.lua: For me, Dungeon
-- loot, BiS stars, upgrade arrows, drop alerts). Heard again, every cache is dropped: the gear, the level, the talents or
-- the quests may have changed unheard.
ns.GearEngineListen(function(on)
	ForMe.listening = on
	Kept.Listen({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE",
		"CHARACTER_POINTS_CHANGED" }, on)
	if on then ForMe.Invalidate() end
end)
-- A weapon or armour skill (Usable) or a profession learned: only while the view is up (Build switches it).
function Kept.SkillEvents(on) Kept.Listen({ "SKILL_LINES_CHANGED" }, on) end

-- /spookie lfgprobe's For me lines.
function ForMe.Probe()
	local C = cache
	local spec = C and C.spec or Spec()
	ns.Print(("  for me: weights %s (%s, %s), show %s, %s upgrades, %d places, %d items still loading; arrow %s"):format(tostring(spec.name),
		tostring(spec.key), tostring(spec.state), ShowKey(), C and #C.ups or "?", C and #C.ranked or 0, watch:Count(), tostring(A.used.upArrow)))
end

-- docs/harness/guidepages.lua: the class chains For me offers rows for (none while Class quests is off).
ForMe.ClassChains = function() return MyChains() end
-- docs/harness: the pass forced, the caches dropped.
ForMe.Invalidate = function() dirty, Kept.full = true, true specCache = nil light.sig, light.C = nil, nil Kept.Drop() end
ForMe.ForgetItems = function()
	instantCache, factCache, wornCache, tipCache, linkCache = {}, {}, {}, {}, {}
	wipe(waiting) wipe(requested) wipe(failed) wipe(queued) wipe(queue)
	scoreCache.key = nil
	light.sig, light.C = nil, nil
	dirty, Kept.full = true, true
	specCache = nil
	Kept.Drop()
	wipe(Kept.arrived)
end
-- docs/harness/formecache.lua: how many times Sources ran, and the full and merge passes.
ForMe.PassStats = function() return Kept.stats end
ForMe.Failed = function() return failed end
ForMe.Waiting = function() return waiting end
ForMe.Choose = { Slot = function(panel, slot) ChooseSlot(panel, slot) end, Show = function(panel, key) SetShow(panel, key) end,
	Spec = function(panel, tab) SetSpec(panel, tab) end, Go = function(panel, u) GoThere(panel, u) end }

-- What DungeonsFinderForMeModel.lua and DungeonsFinderForMeView.lua share from this file (see Kit above).
Kit.FM, Kit.LEFT, Kit.RIGHT, Kit.WEAPONS, Kit.ORDER, Kit.UNSCORED = FM, LEFT, RIGHT, WEAPONS, ORDER, UNSCORED
Kit.SLOT_NAME, Kit.SLOT_ART, Kit.LABEL, Kit.SHOW, Kit.SHOW_BY, Kit.INV = SLOT_NAME, SLOT_ART, LABEL, SHOW, SHOW_BY, INV
Kit.GainInk, Kit.SetStar, Kit.FS, Kit.ClassFile, Kit.ShowKey = GainInk, SetStar, FS, ClassFile, ShowKey
Kit.View, Kit.Trees, Kit.MIN_POINTS, Kit.Spec, Kit.Family = View, Trees, MIN_POINTS, Spec, Family
Kit.Kept, Kit.watch, Kit.requested, Kit.Current, Kit.Plural = Kept, watch, requested, Current, Plural
Kit.PctText, Kit.Worths, Kit.WorthText, Kit.SPEC_NOTE = PctText, Worths, WorthText, SPEC_NOTE
Kit.ChooseSlot, Kit.GoThere, Kit.SetShow, Kit.SetSpec = ChooseSlot, GoThere, SetShow, SetSpec
