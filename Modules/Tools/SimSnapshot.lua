-- Personal stat weights (2026-11-18): the in-game half. Per character, SpookieUI keeps what a local sim run needs in
-- SpookieUIDB.simSnapshot["Name-Realm"] (account-wide, outside profiles - a record, like rareSightings); the bridge
-- (SpookieProbe/bridge/SpookieBridge.ps1) uploads the whole SpookieUI.lua as context/<stamp>-<account>-SpookieUI.lua,
-- docs/sim/weights/personal.js runs the sim on it and writes Data/PersonalWeights.lua, which For me then weighs with
-- (Snap.Personal below, called from DungeonsFinderForMe.lua Spec()).
--
-- A snapshot: { at, version, class, level, tab (the talent tree with most points, For me's talentTab), tree, talents
-- (the sim's talent string), gear (Export.GearSignature), sig (talents | gear | level | pet), export (the sim import
-- JSON, /spookie export's text), pet = { family, id } (the last pet seen out; kept while none is), sheet (the Character
-- frame's numbers as Blizzard's Camelot PaperDollFrameStats.lua computes them: UnitRangedAttackPower base / pos / neg,
-- ranged hit = GetCombatRatingBonus(CR_HIT_RANGED) + GetRangedHitModifier(), ranged crit = GetRangedCritChance(), the
-- melee ones the same way, Agility and Intellect, and the helpful auras up then), ratingPct (percent per rating point
-- of hit and crit at this level, the client's own conversion), items[1..17] in the sim's slot order = { id, link (the
-- item string), name, random (the tooltip's "<Random enchantment>"), stats (C_Item.GetItemStats of the worn link,
-- ITEM_MOD_ stripped - its random suffix included, which the sim's database lacks on Forever) } }.
--
-- When: on a gear, talent, level or pet change, 2 s after the last of a burst, and once when the gear engine turns on
-- (login). Written only when the signature changed. Never in combat (it waits for PLAYER_REGEN_ENABLED). Off = free:
-- the events are registered only while a feature that weighs gear is on (ns.GearEngineListen, the gate For me's own
-- events use), and a pass does nothing while For me itself is off.
--
-- Who it is for (review of 0.99.158): the export is the whole sim import per character, wanted only where the local sim
-- runs - never every For me user's, friends' included. Off by default; written while (a) the account said so:
-- SpookieUIDB.simSnapshotOn (account-wide, outside profiles; /spookie simsnapshot on | off - the first time on is
-- typed), or, unsaid, (b) Data/PersonalWeights.lua has an entry for a character of this realm (the user's own build
-- after the first local run; docs/tools/release.py ships the file empty). "off" typed stops it even then. Nothing
-- listens while it is not wanted.

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("sim snapshot")

local Snap = {}
ns.SimSnapshot = Snap

local TRIES = 5 -- passes while worn items are still loading, 3 s apart

local function ForMeOn()
	local F = ns.Features
	local f = F and F.Get and F.Get("forMe")
	return f ~= nil and F.IsOn(f) and true or false
end

local function Num(value)
	value = Plain(value, "number")
	return value
end

local function Global(name, fallback)
	local value = rawget(_G, name)
	return type(value) == "number" and value or fallback
end

-- The Character frame's numbers (Camelot PaperDollFrameStats.lua PaperDollFrame_SetAttackPower / SetHitChance /
-- SetCritChance).
local function Sheet()
	local s = {}
	s.rapBase, s.rapPos, s.rapNeg = Call(rawget(_G, "UnitRangedAttackPower"), "player")
	s.apBase, s.apPos, s.apNeg = Call(rawget(_G, "UnitAttackPower"), "player")
	for _, key in ipairs({ "rapBase", "rapPos", "rapNeg", "apBase", "apPos", "apNeg" }) do s[key] = Num(s[key]) end
	if s.rapBase then s.rap = s.rapBase + (s.rapPos or 0) + (s.rapNeg or 0) end
	if s.apBase then s.ap = s.apBase + (s.apPos or 0) + (s.apNeg or 0) end
	local bonus = rawget(_G, "GetCombatRatingBonus")
	local rangedRating, meleeRating = Num(Call(bonus, Global("CR_HIT_RANGED", 7))), Num(Call(bonus, Global("CR_HIT_MELEE", 6)))
	local rangedMod, meleeMod = Num(Call(rawget(_G, "GetRangedHitModifier"))), Num(Call(rawget(_G, "GetHitModifier")))
	if rangedRating then s.rangedHit = rangedRating + (rangedMod or 0) end
	if meleeRating then s.meleeHit = meleeRating + (meleeMod or 0) end
	s.rangedCrit = Num(Call(rawget(_G, "GetRangedCritChance")))
	s.meleeCrit = Num(Call(rawget(_G, "GetCritChance")))
	s.agility = Num(select(2, Call(rawget(_G, "UnitStat"), "player", 2)))
	s.intellect = Num(select(2, Call(rawget(_G, "UnitStat"), "player", 4)))
	-- The auras up then, so a reader knows what the sheet includes (Aspect of the Hawk, food, a party buff...).
	local buffs = {}
	local auras = rawget(_G, "C_UnitAuras")
	if auras and auras.GetAuraDataByIndex then
		for i = 1, 40 do
			local aura = Call(auras.GetAuraDataByIndex, "player", i, "HELPFUL")
			if type(aura) ~= "table" then break end
			local name, id = Plain(aura.name, "string"), Plain(aura.spellId, "number")
			if name or id then buffs[#buffs + 1] = { name = name, id = id } end
		end
	end
	s.buffs = buffs
	return s
end

local function RatingPct(key)
	local ForMe = ns.ForMe
	if not (ForMe and ForMe.Percent) then return nil end
	local pct = Num(Call(ForMe.Percent, key, 100, "RANGED"))
	return pct and pct / 100 or nil
end

-- The worn items; complete = false while one is still loading (GetItemInfo has no name for it yet - an item with no
-- stats at all, a plain trinket, is loaded all the same).
local function Items(Export)
	local ForMe = ns.ForMe
	local items, complete = {}, true
	for i, slot in ipairs(Export.SLOTS) do
		local link = Plain(Call(rawget(_G, "GetInventoryItemLink"), "player", slot), "string")
		local fields = link and Export.LinkFields(link)
		local id = fields and fields[1] or 0
		if id > 0 then
			local raw = C_Item and C_Item.GetItemStats and Call(C_Item.GetItemStats, link)
			local stats = ForMe and ForMe.Normalize and ForMe.Normalize(raw) or {}
			if not Plain(Call(C_Item.GetItemInfo, id), "string") then complete = false end
			local tip = ForMe and ForMe.TipFacts and ForMe.TipFacts(id)
			items[i] = { id = id, link = link:match("item:[%-%d:]*"), name = link:match("%[(.-)%]"), random = tip and tip.random or false, stats = stats }
		end
	end
	return items, complete
end

local function Pet(old)
	local _, classFile = UnitClass("player")
	if classFile ~= "HUNTER" then return nil end
	if Call(rawget(_G, "UnitExists"), "pet") then
		local family, id = Call(rawget(_G, "UnitCreatureFamily"), "pet")
		family, id = Plain(family, "string"), Plain(id, "number")
		if family then return { family = family, id = id } end
	end
	return old -- the last pet seen out, while none is
end

-- Is a snapshot wanted on this account (see the header)?
local function WeightsHere()
	local data = ns.Data and ns.Data.PersonalWeights
	local realm = ns.RealmName()
	if type(data) ~= "table" or type(realm) ~= "string" or realm == "" then return false end
	local tail = "-" .. realm
	for key, entry in pairs(data) do
		if type(key) == "string" and type(entry) == "table" and key:sub(-#tail) == tail then return true end
	end
	return false
end
function Snap.Wanted()
	local said = type(SpookieUIDB) == "table" and SpookieUIDB.simSnapshotOn
	if said == true or said == false then return said end
	return WeightsHere()
end

-- One snapshot of this character now; returns the record (written) or nil and why not.
local tries = 0
function Snap.Take(force)
	if not force and not ForMeOn() then return nil, "off" end
	if not force and not Snap.Wanted() then return nil, "not asked" end
	local Export, ForMe = ns.SimExport, ns.ForMe
	if not (Export and Export.Build and ForMe and ForMe.SpecInfo and type(SpookieUIDB) == "table") then return nil, "not ready" end
	local key = ns.CharacterKey()
	if not key then return nil, "no name" end
	local items, complete = Items(Export)
	local talents = Export.Talents()
	-- Talents not readable yet (traits load after login): never saved as "no talents"; the talent events (and
	-- TRAIT_CONFIG_LIST_UPDATED when the configs arrive) ask again. Items still loading: a few tries, then saved as they are.
	if talents == nil then return nil, "no talents" end
	if not complete and tries < TRIES then
		tries = tries + 1
		C_Timer.After(3, Snap.Schedule)
		return nil, "loading"
	end
	tries = 0
	local db = type(SpookieUIDB.simSnapshot) == "table" and SpookieUIDB.simSnapshot or {}
	SpookieUIDB.simSnapshot = db
	local old = type(db[key]) == "table" and db[key] or nil
	local spec = ForMe.SpecInfo()
	local _, classFile = UnitClass("player")
	local gear, level = Export.GearSignature(), tonumber(UnitLevel("player")) or 0
	local pet = Pet(old and old.pet)
	local sig = table.concat({ talents, gear, level, pet and pet.family or "" }, "|")
	if old and old.sig == sig and not force then return old, "same" end
	local json = Export.Build()
	local trees = ForMe.Trees(classFile)
	local tab = spec and not spec.legacy and spec.talentTab or nil
	local tree = trees and tab and trees[tab]
	local record = {
		at = time(), version = tostring(ns.VERSION), class = classFile, level = level, tab = tab, tree = tree and tree.name or nil,
		talents = talents, gear = gear, sig = sig, export = json, pet = pet, sheet = Sheet(),
		ratingPct = { hit = RatingPct("HIT_RATING"), crit = RatingPct("CRIT_RATING") }, items = items,
	}
	db[key] = record
	return record, "written"
end

local waitCombat = false
local events = CreateFrame("Frame")
local Pass = ns.Debounce(2, Guard(function()
	if InCombatLockdown() then
		if not waitCombat then
			waitCombat = true
			events:RegisterEvent("PLAYER_REGEN_ENABLED")
		end
		return
	end
	Snap.Take()
end), true)
function Snap.Schedule() Pass() end

-- UNIT_PET goes through ns.PetEventsLater (Core.lua): never worked on in the pet bar's own dispatch.
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, unit)
	if event == "PLAYER_REGEN_ENABLED" then
		waitCombat = false
		events:UnregisterEvent("PLAYER_REGEN_ENABLED")
	elseif event == "UNIT_PET" and unit ~= "player" then
		return
	end
	if ForMeOn() then Pass() end
end)))

local EVENTS = { "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_LIST_UPDATED", "PLAYER_TALENT_UPDATE",
	"CHARACTER_POINTS_CHANGED", "UNIT_PET" }
local engineOn = false
-- The events while the gear engine runs and a snapshot is wanted (Snap.Wanted).
local function Listen()
	local on = engineOn and Snap.Wanted()
	for _, event in ipairs(EVENTS) do
		if C_EventUtils.IsEventValid(event) then
			if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
		end
	end
	if not on and waitCombat then
		waitCombat = false
		events:UnregisterEvent("PLAYER_REGEN_ENABLED")
	end
	if on and ForMeOn() then Pass() end
end
ns.GearEngineListen(function(on)
	engineOn = on and true or false
	Listen()
end)

-- /spookie simsnapshot on | off: the account's say (SpookieUIDB.simSnapshotOn), saving a sim snapshot of each character
-- for personal stat weights; alone: what it does now.
ns.Slash.Register("simsnapshot", function(rest)
	local word = tostring(rest or ""):lower():match("^(%S*)")
	if word == "on" or word == "off" then
		if type(SpookieUIDB) ~= "table" then return end
		SpookieUIDB.simSnapshotOn = word == "on"
		Listen()
	end
	local said = type(SpookieUIDB) == "table" and SpookieUIDB.simSnapshotOn
	local why = said == true and "on (you turned it on)" or said == false and "off (you turned it off)"
		or WeightsHere() and "on (Data/PersonalWeights.lua has a character of this realm)" or "off (the default)"
	ns.Print(("sim snapshot for personal stat weights: %s%s"):format(why, Snap.Wanted() and not ForMeOn() and " - written while For me is on" or ""))
end) -- (unlisted in /spookie help: the user's own local sim needs it, friends' builds do not)

--------------------------------------------------------------------------------
-- The weights For me uses (DungeonsFinderForMe.lua Spec())
--------------------------------------------------------------------------------

-- This character's personal weights for the tree in use, merged over that tree's table (the sim weighs only the
-- stats its template lists; the rest - attack speed, mana, spell power - stay the tree's), or nil and why not. Used
-- when Data/PersonalWeights.lua (generated, never in friends' builds) has an entry for this Name-Realm whose class and
-- tree are the ones in use and whose talents are the character's talents now. Gear may have changed since: the weights
-- stay valid as an estimate (Snap.GearSame tells the tooltip to say so).
function Snap.Personal(class, tab, treeWeights)
	local data = ns.Data and ns.Data.PersonalWeights
	local key = ns.CharacterKey()
	local entry = type(data) == "table" and key and data[key]
	if type(entry) ~= "table" or type(entry.weights) ~= "table" then return nil, "none" end
	if entry.class ~= class then return nil, "class" end
	if entry.tab ~= tab then return nil, "tree" end
	local Export = ns.SimExport
	local talents = Export and Export.Talents and Export.Talents()
	if type(talents) ~= "string" or talents ~= entry.talents then return nil, "talents" end
	local merged = {}
	for k, v in pairs(treeWeights or {}) do merged[k] = v end
	for k, v in pairs(entry.weights) do
		if type(v) == "number" then merged[k] = v end
	end
	return entry, merged
end

-- Whether the gear worn now is the gear the personal weights were simmed with.
function Snap.GearSame(entry)
	local Export = ns.SimExport
	return type(entry) == "table" and Export and Export.GearSignature and entry.gear == Export.GearSignature() or false
end
