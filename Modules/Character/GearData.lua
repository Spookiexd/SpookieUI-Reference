-- Gear data for wave 4 part B (docs/mockups/wave4.html): one adapter the drop alerts, bag marks, Character frame marks
-- and the spec stat pane read, so none of them depends on how For me (Modules/Guide/DungeonsFinderForMe.lua, wave 4
-- part A) keeps its lists and scores. No UI, no frames.
--
--   Gear.Spec()            tab, tree name, guessed, chosen: For me's tree (ns.ForMe.Spec when part A has it, else the
--                          talents through ns.EnchantRank.Spec); chosen = an override picked in For me's Weights menu.
--   Gear.Weights()         the sim's PvE weights for the class and tree (Data/EnchantRanks.lua), and its role.
--   Gear.MainStat(w, role) the primary attribute with the largest weight: key, weight (a TANK tree: Stamina).
--   Gear.RankOf(id, link)  what the lists say of an item: nil, or { rank = 1 (BiS) / 2.. (backup n), wish = true (the
--                          Dungeon loot wishlist), slot = slotKey, list = the list's name (escaped for display) }. The
--                          best of the active list and the wishlist; a list entry with a suffix matches only that suffix
--                          (bonus ID in the link). A backup that is also on the wishlist comes with wish = true: gold,
--                          as BiS.Mark says (decision 2026-10-07: the wishlist is explicitly wanted and wins).
--   Gear.Star(entry)       "gold" (BiS or wishlist) / "silver" (a backup) / nil.
--   Gear.Wanted(entry, f)  the drop alerts' "Alert for": "bis" (gold: BiS and wishlist items) / "backups" / "wanted".
--   Gear.Describe(entry)   "BiS for Hands (Dungeon set)" / "backup 2 for Hands (Dungeon set)" / "on your wishlist".
--   Gear.Gain(link)        For me's upgrade for the item: pct (the whole character's gain, nil = no upgrade), state
--                          ("loading" / "later" = needs a higher level / "ok"). ns.ForMe.ScoreLink when part A has it
--                          (one cache for For me, bags, tooltips and the roll badge); else scored here with the same
--                          sim weights and the same whole-character rule.
--   Gear.HasLists()        true when a BiS list of this class or a wishlist entry exists (alerts fire at all).
--   Gear.ForeverNew(id)    true for an item Forever added (Data/Loot.lua tag "new", ids 270000+).
--   Gear.Invalidate()      lists or the wishlist changed (part A calls it; a 1 s signature check covers the rest).
--   Gear.OnChange(fn)      fn() after the lookup or the weights changed: marks redraw.
--
-- BiS list data: For me's (Modules/Guide/DungeonsFinderBiS.lua) - ns.ForMe.ActiveList() when it is loaded (nil = no list
-- chosen for this tree: no stars, no alerts but the wishlist's), else read here from SpookieUIDB.bisLists[CLASS] =
-- { lists = { { id, name, spec, slots = { [slotKey] = { {id, suffix?}, ... } } } }, active = { [Name-Realm] = { [tab] = id } } }
-- (or the spec's first draft, SpookieUIDB.bis = { lists, active }).

local _, ns = ...

local Gear = {}
ns.Gear = Gear

local Guard = ns.Guard("gear data")
local issecret = issecretvalue or function() return false end

local Plain = ns.Plain

--------------------------------------------------------------------------------
-- The gear engine's users (plan 2026-10-12 Task 18): For me and Dungeon loot (ns.ForMe, ns.DungeonLoot) stay loaded
-- whatever their tabs, because Gear's stars, arrows and drop alerts weigh items through them; their events run only
-- while one of the features that weighs gear is on.
--   ns.GearEngineWanted()    true while For me, Dungeon loot, BiS stars (Character frame or bags), upgrade arrows in
--                            bags or drop alerts are on (the feature registry's rules, Features.lua F.IsOn; since
--                            0.89.5 the Gear rows have no page switch over them, so each reads its own keys)
--   ns.GearEngineListen(fn)  fn(on) at each change of that answer (the first call: the first answer)
--   ns.GearEngineRefresh()   asks again; the Dungeons and Gear modules call it after each settings change
--------------------------------------------------------------------------------

-- the spec stat pane and best enchants follow the talent tree through Gear.OnChange (review 0.89.8)
local ENGINE_USERS = { "forMe", "dungeonLoot", "charBisStars", "bagBisStars", "bagUpgradeArrows", "dropAlerts", "charSpecStats", "charBestEnchants" }
function ns.GearEngineWanted()
	local F = ns.Features
	if not (F and F.Get and F.IsOn) then return true end
	for _, id in ipairs(ENGINE_USERS) do
		local f = F.Get(id)
		if f and F.IsOn(f) then return true end
	end
	return false
end

local engine = { listeners = {}, on = nil }
function ns.GearEngineListen(fn) engine.listeners[#engine.listeners + 1] = fn end
function ns.GearEngineRefresh()
	local on = ns.GearEngineWanted()
	if on == engine.on then return end
	engine.on = on
	for _, fn in ipairs(engine.listeners) do Guard(fn)(on) end
end

--------------------------------------------------------------------------------
-- Slots
--------------------------------------------------------------------------------

Gear.INV = { head = 1, neck = 2, shoulder = 3, shirt = 4, chest = 5, waist = 6, legs = 7, feet = 8, wrist = 9, hands = 10,
	finger1 = 11, finger2 = 12, trinket1 = 13, trinket2 = 14, back = 15, main = 16, off = 17, ranged = 18, tabard = 19 }
local SLOT_WORD = { head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", wrist = "Wrist",
	hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger1 = "Finger", finger2 = "Finger", trinket1 = "Trinket",
	trinket2 = "Trinket", main = "Main Hand", off = "Off Hand", ranged = "Ranged", shirt = "Shirt", tabard = "Tabard" }
function Gear.SlotWord(slot) return SLOT_WORD[slot] or tostring(slot) end

-- Equip location -> the kind of place it goes (For me's KIND).
local KIND = {
	INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
	INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands",
	INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger",
	INVTYPE_TRINKET = "trinket", INVTYPE_WEAPON = "onehand", INVTYPE_2HWEAPON = "twohand",
	INVTYPE_WEAPONMAINHAND = "mainhand", INVTYPE_WEAPONOFFHAND = "offweapon", INVTYPE_SHIELD = "shield",
	INVTYPE_HOLDABLE = "holdable", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged", INVTYPE_THROWN = "ranged",
	INVTYPE_RELIC = "ranged",
}

-- Gear the marks describe: armour and weapons that go in a scored slot (not shirts, tabards, bags, ammo).
function Gear.IsGear(equipLoc) return KIND[equipLoc or ""] ~= nil end

--------------------------------------------------------------------------------
-- Change listeners
--------------------------------------------------------------------------------

local listeners = {}
function Gear.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then ns.HandleError(err) end
	end
end

--------------------------------------------------------------------------------
-- Spec and weights
--------------------------------------------------------------------------------

local function ClassFile() return select(2, UnitClass("player")) end

local function Data() return ns.Data and ns.Data.EnchantRanks end

-- tab, name, guessed, chosen
function Gear.Spec()
	local forMe = ns.ForMe
	if forMe and type(forMe.Spec) == "function" then
		local ok, tab, name, guessed, chosen = pcall(forMe.Spec)
		if ok and type(tab) == "number" then return tab, name or "", guessed, chosen end
	end
	-- For me's override (forMeSpec[Name-Realm] in the Dungeons settings, part A's key), else the talents.
	local dungeons = ns.GetDB and ns.GetDB("dungeons")
	local chosen = dungeons and type(dungeons.forMeSpec) == "table" and dungeons.forMeSpec[ns.CharacterKey()]
	local data = Data()
	local specs = data and data.weights[ClassFile() or ""]
	if type(chosen) == "number" and specs and specs[chosen] then return chosen, specs[chosen].name or "", false, true end
	if ns.EnchantRank and ns.EnchantRank.Spec then
		local ok, tab, name, guessed, points, tie = pcall(ns.EnchantRank.Spec)
		if ok and type(tab) == "number" then
			return tab, name or "", guessed or tie or (points or 0) < 5, false
		end
	end
	local tab = data and data.defaultSpec[ClassFile() or ""] or 1
	return tab, specs and specs[tab] and specs[tab].name or "", true, false
end

-- weights (PvE, per point / per 1 %), role ("MELEE" ...), the weights key ("HUNTER:2:pve")
function Gear.Weights()
	local data = Data()
	local class = ClassFile() or ""
	local tab = Gear.Spec()
	local specs = data and data.weights[class]
	local entry = specs and (specs[tab] or specs[data.defaultSpec[class] or 1])
	if not entry then return nil end
	return entry.pve, entry.role, class .. ":" .. tostring(tab) .. ":pve"
end

local PRIMARY = { "Strength", "Agility", "Intellect", "Spirit", "Stamina" }
function Gear.MainStat(weights, role)
	-- The tank trees are scaled on Stamina = 1 (Data/EnchantRanks.lua): Stamina is their main stat.
	if role == "TANK" and weights and (weights.Stamina or 0) > 0 then return "Stamina", weights.Stamina end
	local best, value = nil, 0
	for _, key in ipairs(PRIMARY) do
		local w = weights and weights[key] or 0
		if w > value then best, value = key, w end
	end
	return best, value
end

--------------------------------------------------------------------------------
-- BiS lists and the wishlist
--------------------------------------------------------------------------------

-- lists (key -> list), active (Name-Realm -> { [tab] = list id }) of this class, from whichever shape is saved.
local function Store()
	if type(SpookieUIDB) ~= "table" then return nil, nil end
	local perClass = type(SpookieUIDB.bisLists) == "table" and SpookieUIDB.bisLists[ClassFile() or ""]
	local store = type(perClass) == "table" and type(perClass.lists) == "table" and perClass or nil
	if not store and type(SpookieUIDB.bis) == "table" and type(SpookieUIDB.bis.lists) == "table" then store = SpookieUIDB.bis end
	if not store then return nil, nil end
	return store.lists, type(store.active) == "table" and store.active or nil
end

-- A list by the id the active table holds: a key of the lists, or a list's own id field.
local function ListById(lists, id)
	if id == nil then return nil end
	if type(lists[id]) == "table" then return lists[id] end
	for _, list in pairs(lists) do if type(list) == "table" and list.id == id then return list end end
	return nil
end

-- The active list for this character and tree: the chosen one, else this tree's first list of the class, else the
-- class's first list (by id, so the pick is stable).
function Gear.ActiveList()
	local forMe = ns.ForMe
	if forMe and type(forMe.ActiveList) == "function" then
		local ok, list, id = pcall(forMe.ActiveList)
		if ok then
			if type(list) == "table" then return list, id end
			return nil -- For me's answer: no list chosen for this tree
		end
	end
	local lists, active = Store()
	if not lists then return nil end
	local class, tab = ClassFile(), Gear.Spec()
	local mine = active and active[ns.CharacterKey()]
	local chosen = ListById(lists, type(mine) == "table" and mine[tab] or nil)
	if chosen then return chosen, chosen.id or mine[tab] end
	local ids = {}
	for key, list in pairs(lists) do
		if type(list) == "table" and (list.class == nil or list.class == class) then ids[#ids + 1] = key end
	end
	table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
	for _, key in ipairs(ids) do if lists[key].spec == tab then return lists[key], key end end
	if ids[1] ~= nil then return lists[ids[1]], ids[1] end
	return nil
end

local function Wishes()
	local loot = ns.DungeonLoot
	if loot and type(loot.Wishes) == "function" then
		local ok, wishes = pcall(loot.Wishes)
		if ok and type(wishes) == "table" then return wishes end
	end
	local dungeons = ns.GetDB and ns.GetDB("dungeons")
	local all = dungeons and type(dungeons.lootWish) == "table" and dungeons.lootWish
	return all and type(all[ns.CharacterKey()]) == "table" and all[ns.CharacterKey()] or {}
end

local function EntryID(entry)
	if type(entry) == "number" then return entry, nil end
	if type(entry) == "table" then return tonumber(entry.id or entry[1]), tonumber(entry.suffix or entry[2]) end
	return nil, nil
end

-- A list name as text to show: "|" doubled, so an imported name never reads as an escape code (toast, tooltip, chat).
local function SafeName(name)
	if type(name) ~= "string" then return nil end
	return (name:gsub("|", "||"))
end
Gear.SafeName = SafeName

-- itemID -> { { rank, slot, list, suffix }, ... } for the active list; wishlist ids in their own set.
local lookup, wishSet, lookupList, signature, checkedAt = nil, nil, nil, nil, -10
local version = 0
function Gear.Version() return version end

local function Hidden(id) return ns.BiS ~= nil and ns.BiS.Hidden ~= nil and ns.BiS.Hidden(id) end

local function Signature()
	local parts, count, sum = 0, 0, 0
	local list = Gear.ActiveList()
	if list and type(list.slots) == "table" then
		for slot, entries in pairs(list.slots) do
			if type(entries) == "table" then
				for rank, entry in ipairs(entries) do
					local id, suffix = EntryID(entry)
					if id then count = count + 1 sum = (sum + id * rank + (suffix or 0) + #tostring(slot)) % 2147483647 end
					-- an item not found yet that comes into (or leaves) your bags or gear changes the ranks (BiS.Hidden)
					if id and ns.BiS and ns.BiS.Unfound and ns.BiS.Unfound(id) and not Hidden(id) then sum = (sum + id * 7) % 2147483647 end
				end
			end
		end
		parts = #tostring(list.name or "")
	end
	local wishes = 0
	for id, on in pairs(Wishes()) do if on then wishes = wishes + 1 sum = (sum + (tonumber(id) or 0)) % 2147483647 end end
	local _, id = Gear.ActiveList()
	local unfound = ns.BiS and ns.BiS.ShowUnfound and ns.BiS.ShowUnfound() and "u" or ""
	return ("%d:%d:%d:%d:%s%s"):format(count, wishes, sum, parts, tostring(id), unfound)
end

local function Build()
	lookup, wishSet = {}, {}
	local list = Gear.ActiveList()
	lookupList = list
	if list and type(list.slots) == "table" then
		for slot, entries in pairs(list.slots) do
			if type(entries) == "table" then
				-- The ranks are the ones For me shows: an item hidden as not found yet (BiS.Unfound, the list menu's tick
				-- off) is not counted. It still has an entry - its place among the shown ones - so the day one drops, its
				-- alert and star still come.
				local rank = 0
				for _, entry in ipairs(entries) do
					local id, suffix = EntryID(entry)
					if id then
						local hidden = Hidden(id)
						if not hidden then rank = rank + 1 end
						lookup[id] = lookup[id] or {}
						table.insert(lookup[id], { rank = hidden and rank + 1 or rank, slot = slot, list = SafeName(list.name), suffix = suffix })
					end
				end
			end
		end
	end
	for id, on in pairs(Wishes()) do
		local n = tonumber(id)
		if on and n then wishSet[n] = true end
	end
end

local function Fresh(force)
	local now = GetTime()
	if not force and lookup and now - checkedAt < 1 then return end
	checkedAt = now
	local sig = Signature()
	if force or not lookup or sig ~= signature then
		signature = sig
		Build()
		version = version + 1
		if not force then Changed() end
	end
end

function Gear.Invalidate()
	Fresh(true)
	Changed()
end

-- The bonus IDs in a link ("item:id:enchant:g1:g2:g3:g4:suffix:unique:level:spec:mod:context:numBonus:b1:b2...").
local function BonusIDs(link)
	if type(link) ~= "string" then return nil end
	local body = link:match("item:([%-%d:]*)")
	if not body then return nil end
	local fields = {}
	for field in (body .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = field end
	local count = tonumber(fields[13] or "")
	if not count or count <= 0 then return nil end
	local out = {}
	for i = 14, 13 + count do
		local n = tonumber(fields[i] or "")
		if n then out[n] = true end
	end
	return out
end

function Gear.RankOf(itemID, link)
	itemID = tonumber(Plain(itemID))
	if not itemID then return nil end
	Fresh()
	local best
	local entries = lookup and lookup[itemID]
	if entries then
		local bonus
		for _, entry in ipairs(entries) do
			local fits = true
			if entry.suffix then
				bonus = bonus or BonusIDs(Plain(link)) or {}
				-- No link (a wishlist check from an ID): any version counts; with a link, only the chosen suffix.
				if Plain(link) then fits = bonus[entry.suffix] == true end
			end
			if fits and (not best or entry.rank < best.rank) then best = entry end
		end
	end
	local wished = wishSet and wishSet[itemID]
	if best then
		-- A backup on the wishlist: gold (BiS.Mark's rule), its list place kept for the words.
		if wished and best.rank > 1 then
			return { rank = best.rank, slot = best.slot, list = best.list, suffix = best.suffix, wish = true }
		end
		return best
	end
	if wished then return { rank = 1, wish = true } end
	return nil
end

function Gear.Star(entry)
	if not entry then return nil end
	if entry.wish or entry.rank == 1 then return "gold" end
	return "silver"
end

-- "bis": the gold items (BiS picks and the wishlist - decision 2026-10-07); "backups": also the silver ones;
-- "wanted": everything on the active list and the wishlist (since the decision the same set as "backups").
function Gear.Wanted(entry, alertFor)
	if not entry then return false end
	if alertFor == "bis" then return entry.wish == true or entry.rank == 1 end
	return true
end

function Gear.Describe(entry)
	if not entry then return nil end
	local list = entry.list and (" (" .. entry.list .. ")") or ""
	local slot = entry.slot and Gear.SlotWord(entry.slot)
	if entry.wish then
		if slot and entry.rank and entry.rank > 1 then return "on your wishlist, backup " .. (entry.rank - 1) .. " for " .. slot .. list end
		return "on your wishlist"
	end
	if entry.rank == 1 then return "BiS for " .. slot .. list end
	return "backup " .. (entry.rank - 1) .. " for " .. slot .. list
end

-- The kind of label the toast and chat line use: "BiS" / "Backup" / "Wishlist item".
function Gear.Kind(entry)
	if not entry then return nil end
	if entry.wish then return "Wishlist item" end
	return entry.rank == 1 and "BiS" or "Backup"
end

function Gear.HasLists()
	Fresh()
	return (lookup and next(lookup) ~= nil) or (wishSet and next(wishSet) ~= nil) or false
end

-- The first BiS item (the options' Test buttons), else any list or wishlist item, else nil.
function Gear.FirstItem()
	Fresh()
	local pick
	for id, entries in pairs(lookup or {}) do
		for _, entry in ipairs(entries) do
			if not pick or entry.rank < pick.rank or (entry.rank == pick.rank and id < pick.id) then pick = { id = id, rank = entry.rank } end
		end
	end
	if pick then return pick.id end
	for id in pairs(wishSet or {}) do if not pick or id < pick then pick = id end end
	return pick
end

-- Forever's own items (Data/Loot.lua tag "new"; ids 270000+ are Forever's range).
local newSet
function Gear.ForeverNew(itemID)
	itemID = tonumber(itemID)
	if not itemID then return false end
	if itemID >= 270000 then return true end
	if not newSet then
		newSet = {}
		local loot = ns.Data and ns.Data.Loot
		for _, dungeon in pairs(type(loot) == "table" and loot or {}) do
			for _, group in pairs({ dungeon.bosses or {}, dungeon.rares or {}, dungeon.trash or {} }) do
				for _, holder in ipairs(group) do
					for _, item in ipairs(type(holder) == "table" and holder.items or { holder }) do
						if type(item) == "table" and item.tag == "new" and item.id then newSet[item.id] = true end
					end
				end
			end
		end
	end
	return newSet[itemID] == true
end

--------------------------------------------------------------------------------
-- Upgrade gain (For me's rule: equippable, usable, +3 % or more for its own slot against what you wear)
--------------------------------------------------------------------------------

-- GetItemStats keys (ITEM_MOD_ and _SHORT stripped) -> the sim's weight names. Ratings go through Percent first.
local STAT_WEIGHT = {
	STRENGTH = "Strength", AGILITY = "Agility", STAMINA = "Stamina", INTELLECT = "Intellect", SPIRIT = "Spirit",
	ATTACK_POWER = "AttackPower", RANGED_ATTACK_POWER = "RangedAttackPower", FERAL_ATTACK_POWER = "FeralAttackPower",
	SPELL_DAMAGE_DONE = "SpellPower", SPELL_POWER = "SpellPower", MANA_REGENERATION = "MP5", POWER_REGEN0 = "MP5",
	RESISTANCE0_NAME = "Armor", DEFENSE_SKILL_RATING = "Defense", BLOCK_VALUE = "BlockValue",
	RESISTANCE2_NAME = "FireResistance", RESISTANCE3_NAME = "NatureResistance", RESISTANCE4_NAME = "FrostResistance",
	RESISTANCE5_NAME = "ShadowResistance", RESISTANCE6_NAME = "ArcaneResistance",
	CRIT_RATING = "MeleeCrit", CRIT_MELEE_RATING = "MeleeCrit", CRIT_RANGED_RATING = "MeleeCrit", CRIT_SPELL_RATING = "SpellCrit",
	HIT_RATING = "MeleeHit", HIT_MELEE_RATING = "MeleeHit", HIT_RANGED_RATING = "MeleeHit", HIT_SPELL_RATING = "SpellHit",
	DODGE_RATING = "Dodge", PARRY_RATING = "Parry", BLOCK_RATING = "Block",
	-- Haste, as crit and hit: the rating turned into percent, weighed per 1 % (the sim's unit).
	HASTE_MELEE_RATING = "MeleeSpeedMultiplier", HASTE_RANGED_RATING = "RangedSpeedMultiplier", HASTE_SPELL_RATING = "SpellHaste",
}
local PERCENT_OF = { CRIT_RATING = "CR_CRIT_MELEE", CRIT_MELEE_RATING = "CR_CRIT_MELEE", CRIT_RANGED_RATING = "CR_CRIT_RANGED",
	CRIT_SPELL_RATING = "CR_CRIT_SPELL", HIT_RATING = "CR_HIT_MELEE", HIT_MELEE_RATING = "CR_HIT_MELEE",
	HIT_RANGED_RATING = "CR_HIT_RANGED", HIT_SPELL_RATING = "CR_HIT_SPELL", DODGE_RATING = "CR_DODGE", PARRY_RATING = "CR_PARRY",
	BLOCK_RATING = "CR_BLOCK", HASTE_RATING = "CR_HASTE_MELEE", HASTE_MELEE_RATING = "CR_HASTE_MELEE",
	HASTE_RANGED_RATING = "CR_HASTE_RANGED", HASTE_SPELL_RATING = "CR_HASTE_SPELL" }
local RATING_PER_PERCENT = 14

-- The general haste rating as the role uses it: its weight name and its combat rating.
local function HasteFor(role)
	if role == "RANGED" then return "RangedSpeedMultiplier", "CR_HASTE_RANGED" end
	if role == "CASTER" or role == "HEALER" then return "SpellHaste", "CR_HASTE_SPELL" end
	return "MeleeSpeedMultiplier", "CR_HASTE_MELEE"
end

-- A rating as the percent it gives at this level (For me's conversion, ns.ForMe.Percent when loaded).
function Gear.Percent(key, value, role)
	local forMe = ns.ForMe
	if forMe and type(forMe.Percent) == "function" and PERCENT_OF[key] then
		local ok, pct = pcall(forMe.Percent, key, value, role)
		if ok and type(pct) == "number" then return pct end
	end
	local rating = PERCENT_OF[key]
	if key == "HASTE_RATING" then rating = select(2, HasteFor(role)) end
	local index = _G[rating or ""]
	if type(index) == "number" and GetCombatRatingBonusForCombatRatingValue then
		local ok, pct = pcall(GetCombatRatingBonusForCombatRatingValue, index, value)
		if ok and type(pct) == "number" and not issecret(pct) then return pct end
	end
	return value / RATING_PER_PERCENT
end

local HAND_DPS = { main = "MainHandDps", off = "OffHandDps", ranged = "RangedDps" }

local function Normalize(raw)
	local out = {}
	if type(raw) ~= "table" then return out end
	for key, value in pairs(raw) do
		if type(key) == "string" and type(value) == "number" and not issecret(value) then
			local short = key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", "")
			out[short] = (out[short] or 0) + value
		end
	end
	if out.ARMOR then out.RESISTANCE0_NAME = out.RESISTANCE0_NAME or out.ARMOR out.ARMOR = nil end
	return out
end

local function Score(stats, weights, role, hand)
	local total = 0
	for key, value in pairs(stats or {}) do
		local name = STAT_WEIGHT[key]
		-- A healer's spell power is healing; a caster's healing-only stat is worth nothing.
		if key == "SPELL_HEALING_DONE" then name = role == "HEALER" and "SpellPower" or nil end
		if key == "SPELL_DAMAGE_DONE" and role == "HEALER" then name = nil end
		if key == "HASTE_RATING" then name = HasteFor(role) end
		-- A ranged tree weighs no melee haste or melee weapon (For me's MELEE_ONLY rule).
		if role == "RANGED" and name == "MeleeSpeedMultiplier" then name = nil end
		local weight = name and weights[name] or 0
		if weight ~= 0 then
			if PERCENT_OF[key] then value = Gear.Percent(key, value, role) end
			total = total + weight * value
		end
	end
	local dps = stats and stats.DAMAGE_PER_SECOND
	if dps and hand then total = total + dps * (weights[HAND_DPS[hand]] or 0) end
	return total
end
Gear.Score = Score

local linkCache = {}   -- weights key -> link -> { stats, equipLoc, req, id } (stats of a loaded item)
local wornCache = {}   -- weights key -> slot -> score
local function Stats(link)
	local name, _, _, _, req, _, _, _, equipLoc = C_Item.GetItemInfo(link)
	if not Plain(name) then return nil end
	local ok, raw = pcall(C_Item.GetItemStats, link)
	return { stats = Normalize(ok and raw or nil), equipLoc = Plain(equipLoc), req = tonumber(Plain(req)) or 0 }
end

local function WornScore(slot, weights, role, key)
	wornCache[key] = wornCache[key] or {}
	local hit = wornCache[key][slot]
	if hit ~= nil then return hit or nil end
	local link = Plain((GetInventoryItemLink("player", Gear.INV[slot])))
	if not link then wornCache[key][slot] = 0 return 0 end
	local facts = Stats(link)
	if not facts then return nil end -- not loaded: no comparison yet
	local hand = HAND_DPS[slot] and slot or nil
	local score = Score(facts.stats, weights, role, hand)
	wornCache[key][slot] = score
	return score
end

local function Worn(slot) return Plain((GetInventoryItemLink("player", Gear.INV[slot]))) ~= nil end

local function DualWield()
	if CanDualWield then
		local ok, yes = pcall(CanDualWield)
		if ok and type(yes) == "boolean" then return yes end
	end
	return false
end

local function TwoHandWorn()
	local link = Plain((GetInventoryItemLink("player", 16)))
	if not link then return false end
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
	return Plain(equipLoc) == "INVTYPE_2HWEAPON"
end

-- base score where the item would go, the hand it is weighed in, whether the slot is empty; false when the item has no
-- place (an off hand under a two-hand, a second weapon without dual wield), nil while a worn item is not loaded.
local function Place(kind, weights, role, key)
	local function S(slot) return WornScore(slot, weights, role, key) end
	if kind == "finger" or kind == "trinket" then
		local a, b = kind .. "1", kind .. "2"
		if not Worn(a) or not Worn(b) then return 0, nil, true end
		local sa, sb = S(a), S(b)
		if not (sa and sb) then return nil end
		return math.min(sa, sb), nil
	end
	if kind == "twohand" then
		local m, o = S("main"), TwoHandWorn() and 0 or S("off")
		if not (m and o) then return nil end
		return m + o, "main", not Worn("main") and not Worn("off")
	end
	if kind == "mainhand" then local m = S("main") return m, "main", not Worn("main") end
	if kind == "onehand" then
		if DualWield() and not TwoHandWorn() then
			local m, o = S("main"), S("off")
			if not (m and o) then return nil end
			if not Worn("main") then return 0, "main", true end
			if not Worn("off") then return 0, "off", true end
			if o < m then return o, "off" end
		end
		return S("main"), "main", not Worn("main")
	end
	if kind == "offweapon" or kind == "shield" or kind == "holdable" then
		if TwoHandWorn() then return false end
		if kind == "offweapon" and not DualWield() then return false end
		return S("off"), "off", not Worn("off")
	end
	if kind == "ranged" then return S("ranged"), "ranged", not Worn("ranged") end
	if Gear.INV[kind] then return S(kind), nil, not Worn(kind) end
	return false
end

-- The whole character's worth (For me's Total): its own base attributes and everything worn but shirt and tabard,
-- never under 10. nil while a worn item is not loaded.
local NO_SCORE = { shirt = true, tabard = true }
local BASE_STATS = { "STRENGTH", "AGILITY", "STAMINA", "INTELLECT", "SPIRIT" }
local function Total(weights, role, key)
	local own = {}
	for i, stat in ipairs(BASE_STATS) do
		local ok, base = pcall(UnitStat, "player", i)
		if ok and type(base) == "number" and not issecret(base) then own[stat] = base end
	end
	local total = Score(own, weights, role)
	for slot in pairs(Gear.INV) do
		if not NO_SCORE[slot] then
			local s = WornScore(slot, weights, role, key)
			if s == nil then return nil end
			total = total + s
		end
	end
	return math.max(10, total)
end

local function Usable(id)
	local loot = ns.DungeonLoot
	if loot and type(loot.Usable) == "function" then
		local ok, yes = pcall(loot.Usable, id)
		if ok and yes == false then return false end
	end
	return true
end

-- pct, state. state: "loading" (not loaded yet; the caller waits for Item:ContinueOnItemLoad), "later" (an upgrade that
-- needs a higher level: the grey arrow), "ok".
function Gear.Gain(link)
	link = Plain(link)
	if type(link) ~= "string" then return nil, "ok" end
	local forMe = ns.ForMe
	if forMe and type(forMe.ScoreLink) == "function" then
		local ok, a, b = pcall(forMe.ScoreLink, link)
		if ok then
			if type(a) == "table" then
				-- For me's answer: pct only when it is an upgrade (+3 % for its slot); gain is given either way.
				-- Loading: the item or a worn item it is weighed against has not loaded (never cached).
				if a.loading then return nil, "loading" end
				return tonumber(a.pct), a.later and "later" or "ok"
			end
			if a == nil or type(a) == "number" then return a, b or "ok" end
		end
	end
	local weights, role, key = Gear.Weights()
	if not weights then return nil, "ok" end
	local id = tonumber(link:match("item:(%d+)"))
	if not id then return nil, "ok" end
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
	local kind = KIND[Plain(equipLoc) or ""]
	if not kind or not Usable(id) then return nil, "ok" end
	-- No gear feature on: the equipment, level and talent events are not heard, so nothing kept can be trusted.
	if not engine.listening then Gear.ForgetScores() end
	linkCache[key] = linkCache[key] or {}
	local facts = linkCache[key][link]
	if not facts then
		facts = Stats(link)
		if not facts then return nil, "loading" end
		linkCache[key][link] = facts
	end
	local base, hand, isNew = Place(kind, weights, role, key)
	if base == false then return nil, "ok" end
	if base == nil then return nil, "loading" end
	local total = Total(weights, role, key)
	if not total then return nil, "loading" end
	local score = Score(facts.stats, weights, role, hand)
	-- For me's rule: an upgrade is +3 % for its own slot (or anything worth something in an empty one); the number
	-- given is the whole character's gain, as ns.ForMe.ScoreLink gives it.
	local upgrade
	if isNew then
		upgrade = score > 0
	else
		upgrade = math.floor((score - base) / math.max(base, 5) * 100 + 0.5) >= 3
	end
	local pct = upgrade and (score - base) / total * 100 or nil
	if pct and facts.req > (tonumber(UnitLevel("player")) or 1) then return pct, "later" end
	return pct, "ok"
end

function Gear.ForgetWorn() wipe(wornCache) end
function Gear.ForgetScores() wipe(linkCache) wipe(wornCache) end

--------------------------------------------------------------------------------
-- Events: equipment changes clear the worn scores; talents and level the scores (the weights may differ). Only while
-- a feature that weighs gear is on (ns.GearEngineWanted; plan 2026-10-12 Task 27): with none on, Gear.Gain keeps
-- nothing between calls instead.
--------------------------------------------------------------------------------

-- Talents: whichever of these the client fires (For me listens to the same three).
local EVENTS = { "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED" }
local events = CreateFrame("Frame")
-- One redraw per burst (audit B7: a set swap fires the equipment event per slot, a talent build several times): the
-- caches go at once, the listeners hear Changed once, 0.5 s after the first event. Talents forget the scores then,
-- once the client has the new tree.
local talentsChanged = false
local ChangedSoon = ns.Debounce(0.5, Guard(function()
	if talentsChanged then
		talentsChanged = false
		Gear.ForgetScores()
		Fresh(true)
	end
	Changed()
end))
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_EQUIPMENT_CHANGED" then
		Gear.ForgetWorn()
	elseif event == "PLAYER_LEVEL_UP" then
		Gear.ForgetScores()
	else
		talentsChanged = true
	end
	ChangedSoon()
end))
ns.GearEngineListen(function(on)
	engine.listening = on
	for _, event in ipairs(EVENTS) do
		if not on then
			events:UnregisterEvent(event)
		elseif not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
			events:RegisterEvent(event)
		end
	end
	-- Turned on: what changed while nothing listened is not known, so the scores go and the marks redraw once.
	if on then
		Gear.ForgetScores()
		ChangedSoon()
	end
end)
-- For the harness (docs/harness/dungeonidle.lua).
function Gear.Listening() return engine.listening == true end
