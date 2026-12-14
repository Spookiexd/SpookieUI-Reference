-- Quality of life > Reminders (wave 1, docs/mockups/wave1.html): every alert of SpookieUI in one stack above the
-- character (UI/AlertStack.lua), in a fixed order: durability, talents, ammo, restock, bags, food, flask, elixir,
-- scroll, group buffs, camp, sleeping bag (wave 10), gather, pet, pet health (wave 6 added restock to the buffs; the rows of
-- RestockLevel.lua, Consumables.lua and GroupBuffs.lua come through Reminders.Register / Put).
-- In combat only what matters there stays (ammo, pet health), placed at once.
-- Low ammunition and Restock are two rows with their own switches: while Low ammunition is on for this character
-- (AmmoOwn), the Restock row (RestockLevel.lua) leaves ammo out, so the same ammo is not shown twice.
--
-- Facts (Blizzard's source and API docs for client 1.60.1, the live dump references/live/idle, the client's DB2 tables
-- in the forever-sim cache, build 1.60.1.69893):
--   * Talents: C_ClassTalents.HasUnspentTalentPoints() -> hasUnspentPoints, numClassPoints, numSpecPoints (in the
--     live dump; Camelot's micro button reads the same, Blizzard_MicroMenu). The classic GetUnspentTalentPoints is not a
--     global on this client. Events PLAYER_TALENT_UPDATE, TRAIT_CONFIG_UPDATED, PLAYER_LEVEL_UP.
--   * Camp: "Camp Benefits" 1229741 (a 60 min aura, SpellMisc duration 42 = 3600000 ms; also EllesmereUI's
--     EABR.CAMP_BENEFITS), "Campfire Nearby" 1283391 (an area aura, no duration). Found at run time by name too
--     (C_UnitAuras.GetAuraDataBySpellName), in case the ID differs on a later build.
--   * Gathering: Find Herbs 2383, Find Minerals 2580 (aura type 45, "only one type of thing can be tracked at a time");
--     the minimap's tracking list says which is on (C_Minimap.GetTrackingInfo: spellID, active).
--   * Stealth: the row was removed in 0.99.69 (the user, 2026-11-08: "..." - it stood between every pull
--     while questing). Saved stealth / stealthResting values are reset (split stealthRowRetired).
--   * Pet: GetPetActionInfo -> name "PET_MODE_PASSIVE" with isToken and isActive (Blizzard_ActionBar PetActionBar.lua).
--     Low health: UnitHealthPercent("pet", true, curve) evaluates a step curve C-side (secret in, secret out) and the
--     result goes straight into SetAlpha (SecretArguments AllowedWhenTainted): Lua never compares pet health
--     (rulebook section 6). The curve's input is the 0..1 fraction (EllesmereUI's nameplate curves).
--   * Ammo: the keys stayed in the Quality of life module's settings (ammoWarning, ammoThreshold: what Setup and
--     earlier versions wrote); this page reads and writes them through get / set, so nothing is migrated or lost.

local _, ns = ...

local MODULE_ID = "reminders"
local Stack = ns.AlertStack
local Guard = ns.Guard("reminders")
local issecret = issecretvalue or function() return false end

local db
local class
local fight = false        -- PLAYER_REGEN_DISABLED .. ENABLED (comes before the lockdown)
local testAll = false      -- every row as a sample: test mode or Move
local testMode, moveSamples = false, false -- the reasons for testAll (and the one move mode's, sharedSamples)
local sharedSamples = false
local forced = {}          -- key -> true: one row forced to its sample (self-tests)
local SetSamples           -- below (the samples of test mode and the Moves)

local CAMP_BENEFITS, CAMP_NEARBY = 1229741, 1283391
local CAMP_NAMES = { [CAMP_BENEFITS] = "Camp Benefits", [CAMP_NEARBY] = "Campfire Nearby" }
local FIND_HERBS, FIND_MINERALS = 2383, 2580
local GATHER = { FIND_HERBS, FIND_MINERALS }
local CALL_PET, MEND_PET, REVIVE_PET = 883, 136, 982
local SUMMON_IMP, HEALTH_FUNNEL = 688, 755
local DEMONS = { [688] = true, [697] = true, [712] = true, [691] = true } -- Summon Imp, Voidwalker, Succubus, Felhunter
local TALENT_ATLAS = "UI-HUD-MicroMenu-SpecTalents-Up"
local REPAIR_ATLAS = "Repair" -- the minimap's Repair tracking icon (rulebook 13: probed present)
local AMMO_SLOT = INVSLOT_AMMO or 0

-- Blizzard's colours (docs/DESIGN.md: the globals), and the one re-typed light red for the worst level.
local function RGB(color, r, g, b)
	if type(color) == "table" and color.GetRGB then return { color:GetRGB() } end
	return { r, g, b }
end
local GOLD = RGB(NORMAL_FONT_COLOR, 1, 0.82, 0)
local WHITE = RGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1)
local YELLOW = RGB(YELLOW_FONT_COLOR, 1, 1, 0)
local ORANGE = RGB(ORANGE_FONT_COLOR, 1, 0.5, 0.25)
local GREEN = RGB(GREEN_FONT_COLOR, 0.1, 1, 0.1)
local LIGHT_RED = { 1, 0.45, 0.40 }

local function SpellIcon(id, fallback)
	local ok, icon = pcall(C_Spell.GetSpellTexture, id)
	if ok and (type(icon) == "number" or type(icon) == "string") then return icon end
	return fallback or 134400
end

local function SpellName(id, fallback)
	local ok, name = pcall(C_Spell.GetSpellName, id)
	if ok and type(name) == "string" and not issecret(name) and name ~= "" then return name end
	return fallback
end

local Plain = ns.Plain

local function Calm() return not (fight or InCombatLockdown()) end

-- Where a row may show (the user, 2026-11-08: "..."): in an instance (a dungeon, raid or battleground), in town (resting: a city or an inn), or out in the world.
-- Town only: the profession rank, the ammo bag (RankAlert.lua, AmmoUpgrade.lua) and the restock row (its own setting).
-- Not in an instance: talents. Out in the world only: gathering tracking. In an instance only: group buffs
-- (GroupBuffs.lua) and the consumables (their own Where setting). Everywhere: durability, ammo, bags, pet, camp and the
-- sleeping bag (the game's own rules place those). PLAYER_UPDATE_RESTING is a base event, so entering and leaving town
-- updates every row; an instance is always entered through a loading screen (PLAYER_ENTERING_WORLD).
local function InInstance() return Plain((IsInInstance()), "boolean") == true end
local function InTown() return Plain(IsResting(), "boolean") == true end

-- Not a moment for "call your pet": dead, on a flight, in a vehicle, mounted.
local function Busy()
	if Plain(UnitIsDeadOrGhost("player"), "boolean") then return true end
	if Plain(UnitOnTaxi("player"), "boolean") then return true end
	if UnitInVehicle and Plain(UnitInVehicle("player"), "boolean") then return true end
	return IsMounted() and true or false
end

local function QoL() return ns.GetDB("qol") end

--------------------------------------------------------------------------------
-- Samples: what test mode, Move and the self-tests show
--------------------------------------------------------------------------------

local function Samples()
	return {
		durability = { fmt = "Low durability %d%%", value = 16, color = ORANGE, atlas = REPAIR_ATLAS, atlasSquare = true, icon = "Interface\\Icons\\Trade_BlackSmithing" },
		talents = { text = "2 talent points to spend", color = GOLD, atlas = TALENT_ATLAS, icon = "Interface\\Icons\\Ability_Marksmanship" },
		-- Wave 9 (Modules/Professions/RankAlert.lua): the next profession rank can be trained.
		profRank = { text = "Train Expert Tailoring", color = GOLD, icon = "Interface\\Icons\\Trade_Tailoring" },
		ammo = { fmt = "Low ammunition %d", value = 143, color = YELLOW, icon = GetInventoryItemTexture("player", AMMO_SLOT) or "Interface\\Icons\\INV_Ammo_Arrow_02" },
		camp = { text = "Camp 42 min", color = GREEN, icon = SpellIcon(CAMP_BENEFITS, "Interface\\Icons\\Spell_Fire_Fire"), cooldown = { GetTime() - 1080, 3600 } },
		bag = { text = "Sleeping Bag ready", color = WHITE, icon = C_Item.GetItemIconByID(211527) or "Interface\\Icons\\INV_Misc_Bag_10" }, -- wave 10
		gather = { text = (SpellName(FIND_HERBS, "Find Herbs")) .. " is off", color = GOLD, icon = SpellIcon(FIND_HERBS) },
		pet = { text = "Pet missing", color = YELLOW, icon = SpellIcon(class == "WARLOCK" and SUMMON_IMP or CALL_PET) },
		petHealth = { text = "Pet health low", color = LIGHT_RED, icon = SpellIcon(class == "WARLOCK" and HEALTH_FUNNEL or MEND_PET) },
		-- Wave 6 (docs/mockups/wave6.html sections 5, 7, 8): restock, bags, consumables, group buffs.
		restock = { text = "Restock Razor Arrow +3 more", color = GOLD, icon = "Interface\\Icons\\INV_Ammo_Arrow_02" },
		-- 0.77.2 (AmmoUpgrade.lua): the ammo bag no longer fits.
		ammoBag = { text = "Quiver holds no shot", color = YELLOW, icon = "Interface\\Icons\\INV_Misc_Quiver_01" },
		bags = { text = "3 bag slots free", color = YELLOW, icon = "Interface\\Icons\\INV_Misc_Bag_07" },
		food = { text = "No food buff", color = YELLOW, icon = "Interface\\Icons\\INV_Misc_Food_15" },
		flask = { text = "No flask", color = YELLOW, icon = "Interface\\Icons\\INV_Potion_61" },
		elixir = { text = "Elixir 3 min", color = ORANGE, icon = "Interface\\Icons\\INV_Potion_93" },
		scroll = { text = "No scroll", color = YELLOW, icon = "Interface\\Icons\\INV_Scroll_02" },
		["buff:fort"] = { text = "Fortitude missing on 3", color = YELLOW, icon = "Interface\\Icons\\Spell_Holy_WordFortitude" },
		["buff:spirit"] = { text = "Divine Spirit missing on 1", color = YELLOW, icon = "Interface\\Icons\\Spell_Holy_DivineSpirit" },
		["buff:int"] = { text = "Arcane Intellect missing", color = YELLOW, icon = "Interface\\Icons\\Spell_Holy_MagicalSentry" },
		["buff:mark"] = { text = "Mark of the Wild missing on 2", color = YELLOW, icon = "Interface\\Icons\\Spell_Nature_Regeneration" },
		["buff:bless"] = { text = "Blessing missing on 2", color = YELLOW, icon = "Interface\\Icons\\Spell_Holy_FistOfJustice" },
	}
end

-- The ammo row follows Quality of life's own switch (ammoWarning), whether Reminders is on or not: hunters who had the
-- warning before the stack (or from Setup's "basics") keep it.
local function AmmoOwn()
	local qol = ns.GetDB("qol")
	return class == "HUNTER" and qol and qol.ammoWarning and true or false
end

-- 0.89.3 (plan 2026-10-12 Task 23): no module switch; each row is its own. A row key -> the settings that switch it.
-- Not listed: the rows of other pages (restock, ammo bag, profession rank), switched by their own pages' settings.
local ROW_KEYS = {
	durability = { "durability" }, talents = { "talents" }, camp = { "campTime", "campNearby" }, gather = { "gather" },
	pet = { "petMissing", "petPassive" }, petHealth = { "petLow" }, bags = { "bagsFull" },
	food = { "consumFood" }, flask = { "consumFlask" }, elixir = { "consumElixir" }, scroll = { "consumScroll" },
}
local function BagReminderOn(settings) return settings.bagReminder == "in" or settings.bagReminder == "ready" end
local function RowOn(key)
	if not db then return false end
	if key == "ammo" then return AmmoOwn() end
	if key == "bag" then return BagReminderOn(db) end
	if key:sub(1, 5) == "buff:" then return db.buffsMissing and true or false end
	local keys = ROW_KEYS[key]
	if not keys then return true end
	for _, name in ipairs(keys) do if db[name] then return true end end
	return false
end
-- Any row of this page on (the ammo row is Quality of life's, the other pages' rows are theirs); bag false: any but
-- the Sleeping Bag's.
local function RowsOn(settings, bag)
	if not settings then return false end
	if (bag and BagReminderOn(settings)) or settings.buffsMissing then return true end
	for _, keys in pairs(ROW_KEYS) do
		for _, name in ipairs(keys) do if settings[name] then return true end end
	end
	return false
end
local function OwnRowsOn(settings) return RowsOn(settings, true) end

-- Every row goes through here: a forced sample wins over the real answer.
local pass, written = 0, {} -- UpdateAll's pass and the pass each key was last written in (the providers' keys)
local function Put(key, entry)
	written[key] = pass
	if testAll or forced[key] then
		entry = Samples()[key]
		if entry then entry.sample = true end -- a sample: never hidden by the row's box (UI/AlertStack.lua "Hide for now")
	end
	if not RowOn(key) and not (testAll or forced[key]) then entry = nil end
	Stack.Set(key, entry)
end

--------------------------------------------------------------------------------
-- Durability: the lowest item, coloured by how far under the threshold it is
--------------------------------------------------------------------------------

local function LowestDurability()
	local lowest
	for slot = 1, 19 do
		local current, maximum = GetInventoryItemDurability(slot)
		current, maximum = Plain(current, "number"), Plain(maximum, "number")
		if current and maximum and maximum > 0 then
			local percent = current / maximum * 100
			if not lowest or percent < lowest then lowest = percent end
		end
	end
	return lowest
end

-- Thirds of the threshold: yellow in the top third, orange in the middle one, light red at the bottom.
local function DurabilityColor(percent, threshold)
	if percent >= threshold * 2 / 3 then return YELLOW end
	if percent >= threshold / 3 then return ORANGE end
	return LIGHT_RED
end

local function UpdateDurability()
	if not (db.durability and Calm()) then Put("durability", nil) return end
	local percent = LowestDurability()
	if not percent or percent >= db.durabilityBelow then Put("durability", nil) return end
	local entry = { color = DurabilityColor(percent, db.durabilityBelow), atlas = REPAIR_ATLAS, atlasSquare = true, icon = "Interface\\Icons\\Trade_BlackSmithing" }
	if percent <= 0 then
		entry.text, entry.color = "Broken gear", LIGHT_RED
	else
		entry.fmt, entry.value = "Low durability %d%%", math.floor(percent)
	end
	Put("durability", entry)
end

--------------------------------------------------------------------------------
-- Talents
--------------------------------------------------------------------------------

local function UpdateTalents()
	if not (db.talents and Calm() and C_ClassTalents and C_ClassTalents.HasUnspentTalentPoints) or InInstance() then Put("talents", nil) return end
	local ok, has, classPoints, specPoints = pcall(C_ClassTalents.HasUnspentTalentPoints)
	if not ok or Plain(has, "boolean") ~= true then Put("talents", nil) return end
	local count = (Plain(classPoints, "number") or 0) + (Plain(specPoints, "number") or 0)
	local entry = { color = GOLD, atlas = TALENT_ATLAS, icon = "Interface\\Icons\\Ability_Marksmanship" }
	if count == 1 then entry.text = "1 talent point to spend"
	elseif count > 1 then entry.fmt, entry.value = "%d talent points to spend", count
	else entry.text = "Talent points to spend" end
	Put("talents", entry)
end

--------------------------------------------------------------------------------
-- Ammunition (hunters; the settings live in the Quality of life module)
--------------------------------------------------------------------------------

local ammoLow = false -- the last answer, kept while the count reads secret

-- When the reminder is due (report 20261017-035019, a level 3 hunter at 187 arrows of 200: "..."): below the setting, which grows in at 20 a level from 50 (a level 1 hunter starts with
-- 200 and shoots little; level 10 reaches 200), and not while your gold cannot buy one more purchase of the ammo you
-- wear (its price from the last vendor that sold it, Merchant.lua; unknown: due as before).
local function AmmoDue(qol, count)
	local threshold = tonumber(qol.ammoThreshold) or 200
	local level = Plain(UnitLevel("player"), "number")
	if level then threshold = math.min(threshold, math.max(50, level * 20)) end
	if count >= threshold then return false end
	local price = ns.AmmoPrice and ns.AmmoPrice(GetInventoryItemID("player", AMMO_SLOT))
	local money = Plain(GetMoney(), "number")
	if price and money and money < price then return false end
	return true
end

local function UpdateAmmo()
	local qol = QoL()
	if class ~= "HUNTER" or not (qol and qol.ammoWarning) or not GetInventoryItemID("player", AMMO_SLOT) then
		ammoLow = false
		Put("ammo", nil)
		return
	end
	local count = GetInventoryItemCount("player", AMMO_SLOT)
	if not issecret(count) then ammoLow = type(count) == "number" and AmmoDue(qol, count) end
	if not ammoLow then Put("ammo", nil) return end
	-- The count goes to the text through the engine: a secret count still reads.
	Put("ammo", { fmt = "Low ammunition %d", value = count, color = YELLOW, icon = GetInventoryItemTexture("player", AMMO_SLOT) or "Interface\\Icons\\INV_Ammo_Arrow_02" })
end

--------------------------------------------------------------------------------
-- Camp
--------------------------------------------------------------------------------

local campIDs = {}             -- known id -> the id the aura really had (found by name)
local campExpires, campSoundFor, campTimerFor -- the running aura's end; the end its sound played for; its timer
local campToken = 0

local function FindAura(knownID)
	local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, campIDs[knownID] or knownID)
	if ok and type(aura) == "table" then return aura end
	local name = SpellName(knownID, CAMP_NAMES[knownID])
	local okName, byName = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
	if okName and type(byName) == "table" then
		local id = Plain(byName.spellId, "number")
		if id then campIDs[knownID] = id end
		return byName
	end
end

local function PlayCampSound(expires)
	if campSoundFor == expires then return end
	campSoundFor = expires
	if db and db.campTime then Stack.PlaySound(db.campSound) end
end

local UpdateCamp

-- One timer at a time: the next minute boundary (text and colour change there: 30 and 5 min are whole minutes).
local function ScheduleCamp(delay)
	campToken = campToken + 1
	local token = campToken
	C_Timer.After(math.max(0.05, delay), Guard(function()
		if token ~= campToken then return end
		UpdateCamp()
	end))
end

function UpdateCamp()
	-- No aura reads in combat (addon code may not read auras in a fight on Forever - rulebook): the row goes, as every
	-- alert row does in a fight, and PLAYER_REGEN_ENABLED's UpdateAll reads again (the end-of-camp sound then too).
	if not Calm() then Put("camp", nil) return end
	if not (db.campTime or db.campNearby) then Put("camp", nil) return end -- the aura is read only for its rows
	local aura = FindAura(CAMP_BENEFITS)
	local now = GetTime()
	if aura then
		local expires, duration = Plain(aura.expirationTime, "number"), Plain(aura.duration, "number")
		if expires and expires > 0 then
			campExpires = expires
		end
		if expires and expires > 0 and campTimerFor ~= expires then
			campTimerFor = expires
			-- The sound comes from a timer too: the aura may run out in combat, where it cannot be read.
			C_Timer.After(math.max(0.05, expires - now + 0.3), Guard(function()
				if campExpires == expires and Calm() and not FindAura(CAMP_BENEFITS) then
					PlayCampSound(expires)
					campExpires = nil
					UpdateCamp()
				end
			end))
		end
		if not (db.campTime and Calm()) then Put("camp", nil) return end
		local entry = { color = GREEN, icon = Plain(aura.icon, "number") or SpellIcon(CAMP_BENEFITS) }
		if expires and duration and duration > 0 then
			local remaining = math.max(0, expires - now)
			-- Shown only in its last minutes (0.77.4: the whole hour on screen was noise); the row comes when they start.
			local last = tonumber(db.campWhen) -- nil = "always"
			if last and remaining > last * 60 then
				Put("camp", nil)
				ScheduleCamp(remaining - last * 60 + 0.05)
				return
			end
			local minutes = math.max(1, math.ceil(remaining / 60))
			entry.fmt, entry.value = "Camp %d min", minutes
			entry.color = remaining > 1800 and GREEN or remaining > 300 and YELLOW or LIGHT_RED
			entry.cooldown = { expires - duration, duration }
			ScheduleCamp(remaining - (minutes - 1) * 60 + 0.05)
		else
			entry.text = "Camp"
		end
		Put("camp", entry)
		return
	end
	-- Gone: at its end (not clicked off early) the sound plays once. In combat a missing answer may only be unreadable.
	if Calm() then
		if campExpires and now >= campExpires - 2 then PlayCampSound(campExpires) end
		campExpires = nil
	end
	if db.campNearby and Calm() then
		local nearby = FindAura(CAMP_NEARBY)
		if nearby then
			Put("camp", { text = "Camp nearby", color = WHITE, icon = Plain(nearby.icon, "number") or SpellIcon(CAMP_NEARBY, "Interface\\Icons\\Spell_Fire_Fire") })
			return
		end
	end
	Put("camp", nil)
end

--------------------------------------------------------------------------------
-- Sleeping Bag (wave 10, docs/mockups/wave10.html Spec "4. Reminders"): the Cozy Sleeping Bag (Data/SleepingBag.lua,
-- Modules/Guide/SleepingBag.lua) once its chain is done (quest 79976). bagReminder "off" / "in" (In the bag) / "ready"
-- (Also when ready); one row, key "bag", right after camp.
-- In the bag: while Well-Rested's tracking aura (429960) is on you [/spookie bagprobe confirms it marks lying in the
-- bag], "Well-Rested S of 3 · m:ss" with the aura's own icon - the time to the next stack is the tracking aura's
-- expiry when it has one, else 60 s from the last change of Well-Rested's stacks. One C_Timer ticker a second while it
-- shows, the text through SetFormattedText, no motion. At 3 of 3: green, the bagSound once, held 5 s, then the row
-- leaves (and stays away while you lie on); getting up earlier: it leaves at once, no sound.
-- Also when ready: out of combat, not mounted (nor dead, on a flight, in a vehicle), not in an instance, below the
-- level cap with XP on; at a camp (Camp Benefits or Campfire Nearby, read as the camp row reads them) or resting (an
-- inn, a city); the bag in the bags and off cooldown; Well-Rested missing, under 3 stacks or under 10 min left. Row:
-- the bag's icon, "Sleeping Bag ready". The icon is a secure item button (SpookieUISleepingBagButton, type "item"),
-- placed by screen position over the row's slot out of combat (AlertStack.Cover), never anchored to the row, hidden at
-- PLAYER_REGEN_DISABLED (rulebook 2026-10-03 clicks up and down, 2026-10-07 protected anchoring).
-- Its own events (BAG.events) are registered only while bagReminder is not off and the chain is done. Aura reads go
-- through C_UnitAuras.GetPlayerAuraBySpellID in pcall with the camp row's name fallback, out of combat only; a secret
-- field skips the row. Reminders.TestAura (the self-test's seam) puts a fake aura table in the game's place.
--------------------------------------------------------------------------------

local BAG = { item = 211527, aura = 429959, tracking = 429960, chain = 79976, stacks = 3, readyLeft = 600, sounds = 0,
	EVENTS = { "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED", "PLAYER_UPDATE_RESTING", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
		"PLAYER_LEVEL_UP", "PLAYER_MOUNT_DISPLAY_CHANGED", "ZONE_CHANGED_NEW_AREA" } }
CAMP_NAMES[BAG.aura], CAMP_NAMES[BAG.tracking] = "Well-Rested", "Well-Rested Tracking Aura"
BAG.events = CreateFrame("Frame")

function BAG.Sync()
	local data = ns.Data and ns.Data.SleepingBag
	if not data then return end
	BAG.item, BAG.aura, BAG.tracking = data.item, data.aura, data.tracking
	CAMP_NAMES[BAG.aura], CAMP_NAMES[BAG.tracking] = "Well-Rested", "Well-Rested Tracking Aura"
end

function BAG.ChainDone()
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, BAG.chain)
	return ok and not issecret(done) and done == true
end

-- An aura of the player (or the seam's fake): the table, or nil. Never in combat.
function BAG.Aura(id)
	if BAG.test then return BAG.test[id == BAG.aura and "rested" or "tracking"] or nil end
	if not Calm() then return nil end
	return FindAura(id)
end

function BAG.Secret(aura)
	if not aura then return false end
	for _, field in ipairs({ "applications", "expirationTime", "duration", "icon" }) do
		if issecret(aura[field]) then return true end
	end
	return false
end

local function BagIcon() return C_Item.GetItemIconByID(BAG.item) or "Interface\\Icons\\INV_Misc_Bag_10" end

function BAG.Stop()
	if BAG.timer then BAG.timer:Cancel() BAG.timer = nil end
end

-- "Also when ready": every condition, the seam's ready answer first.
function BAG.Ready(rested)
	if BAG.test and BAG.test.ready ~= nil then return BAG.test.ready and true or false end
	if not Calm() or Busy() then return false end
	local inside = IsInInstance()
	if issecret(inside) or inside then return false end
	local level = Plain(UnitLevel("player"), "number")
	local cap = GetMaxLevelForPlayerExpansion and Plain(GetMaxLevelForPlayerExpansion(), "number")
	if not level or (cap and level >= cap) then return false end
	if IsXPUserDisabled and IsXPUserDisabled() == true then return false end
	if not (FindAura(CAMP_BENEFITS) or FindAura(CAMP_NEARBY) or Plain(IsResting(), "boolean")) then return false end
	local count = Plain(C_Item.GetItemCount(BAG.item), "number")
	if not count or count < 1 then return false end
	local ok, start, duration = pcall(C_Container.GetItemCooldown, BAG.item)
	start, duration = ok and Plain(start, "number"), ok and Plain(duration, "number")
	if start and start > 0 and duration and start + duration > GetTime() then return false end
	if rested then
		local stacks = Plain(rested.applications, "number") or 1
		local expires = Plain(rested.expirationTime, "number")
		local left = expires and expires > 0 and expires - GetTime() or nil
		if stacks >= BAG.stacks and (left == nil or left >= BAG.readyLeft) then
			-- Full and long: asked again when it drops under 10 min (no event says so). One timer per expiry: every
			-- UNIT_AURA / BAG_UPDATE_DELAYED asks again, and the same target keeps the timer already waiting.
			local at = expires and expires - BAG.readyLeft
			if left and at ~= BAG.readyAt then
				BAG.readyAt = at
				BAG.readyToken = (BAG.readyToken or 0) + 1
				local token = BAG.readyToken
				BAG.readyTimers = (BAG.readyTimers or 0) + 1 -- counted for the harness
				C_Timer.After(math.max(0.1, left - BAG.readyLeft + 0.1), Guard(function()
					if token ~= BAG.readyToken then return end
					BAG.readyAt = nil
					if db then BAG.Update() end
				end))
			end
			return false
		end
	end
	return true
end

function BAG.Update()
	if not db then return end
	local mode = db.bagReminder
	if (mode ~= "in" and mode ~= "ready") or not (BAG.test or BAG.ChainDone()) then
		BAG.Stop()
		BAG.last, BAG.fullUntil, BAG.fullHeld = nil, nil, false
		Put("bag", nil)
		BAG.Place()
		return
	end
	-- Combat: the row goes (the alert rows hide in a fight); the auras are read again at PLAYER_REGEN_ENABLED.
	if not Calm() then BAG.Stop() Put("bag", nil) BAG.Place() return end
	local tracking, rested = BAG.Aura(BAG.tracking), BAG.Aura(BAG.aura)
	if BAG.Secret(tracking) or BAG.Secret(rested) then BAG.Stop() Put("bag", nil) BAG.Place() return end
	local now = BAG.test and BAG.test.now or GetTime()
	if tracking then
		local stacks = rested and math.max(1, Plain(rested.applications, "number") or 1) or 0
		if stacks ~= BAG.last then BAG.last, BAG.changedAt = stacks, now end
		local icon = rested and Plain(rested.icon, "number") or SpellIcon(BAG.aura, "Interface\\Icons\\INV_Drink_15")
		if stacks >= BAG.stacks then
			BAG.Stop()
			if BAG.fullHeld then Put("bag", nil) BAG.Place() return end
			if not BAG.fullUntil then
				BAG.fullUntil = now + 5
				BAG.sounds = BAG.sounds + 1
				Stack.PlaySound(db.bagSound)
				C_Timer.After(5.05, Guard(function() if db then BAG.Update() end end))
			end
			if now >= BAG.fullUntil then
				BAG.fullUntil, BAG.fullHeld = nil, true
				Put("bag", nil)
			else
				Put("bag", { fmt = "Well-Rested %s", value = ("%d of %d"):format(BAG.stacks, BAG.stacks), color = GREEN, icon = icon, dismissKey = "bag:in" })
			end
			BAG.Place()
			return
		end
		local expires = Plain(tracking.expirationTime, "number")
		local nextAt = (expires and expires > 0) and expires or ((BAG.changedAt or now) + 60)
		local left = math.max(0, math.ceil(nextAt - now))
		Put("bag", { fmt = "Well-Rested %s", value = ("%d of %d \194\183 %d:%02d"):format(stacks, BAG.stacks, math.floor(left / 60), left % 60),
			color = WHITE, icon = icon, dismissKey = "bag:in" })
		if not BAG.timer and not BAG.test then BAG.timer = C_Timer.NewTicker(1, Guard(function() if db then BAG.Update() end end)) end
		BAG.Place()
		return
	end
	-- Not in the bag (or got up): the count goes at once, no sound.
	BAG.Stop()
	BAG.last, BAG.changedAt, BAG.fullUntil, BAG.fullHeld = nil, nil, nil, false
	if mode == "ready" and BAG.Ready(rested) then
		Put("bag", { text = "Sleeping Bag ready", color = WHITE, icon = BagIcon(), ready = true })
	else
		Put("bag", nil)
	end
	BAG.Place()
end

-- The secure item button: made the first time it is needed, out of combat; marked as our own frame.
function BAG.Button()
	if BAG.button or InCombatLockdown() then return BAG.button end
	local button = CreateFrame("Button", "SpookieUISleepingBagButton", UIParent, "SecureActionButtonTemplate") -- own frame
	-- Both: SecureActionButton_OnClick acts on the press or the release by ActionButtonUseKeyDown (rulebook 2026-10-03).
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetFrameStrata("MEDIUM")
	button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	button:SetAttribute("type", "item")
	button:SetAttribute("item", "item:" .. BAG.item)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(BAG.item)
		GameTooltip:AddLine("Click: unroll it", GREEN[1], GREEN[2], GREEN[3])
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:Hide()
	BAG.button = button
	return button
end

-- Over the row's icon square, by screen position (never anchored to the row), out of combat only.
function BAG.Place()
	if InCombatLockdown() then return end
	local entry, row = Stack.Get("bag"), Stack.Row("bag")
	-- Stack.InCombat: the stack's own flag, set first in its PLAYER_REGEN_DISABLED (its layout calls here then, maybe
	-- before this file has heard the event).
	if entry and entry.ready and not entry.sample and row and row:IsShown() and Calm() and not Stack.InCombat() then
		local button = BAG.Button()
		if not button then return end
		button:SetAttribute("item", "item:" .. BAG.item)
		button:Show()
		if not Stack.Cover(button, "bag") then button:Hide() end
	elseif BAG.button then
		Stack.Release(BAG.button)
		BAG.button:Hide()
		BAG.button:ClearAllPoints()
	end
end

-- The setting on and the chain not done yet: the chain's last quest handed in arms the row at once (0.89.7: the
-- Sleeping Bag guide no longer tells us while it is off, so the row listens for it itself; only then).
BAG.chainWatch = CreateFrame("Frame")
BAG.chainWatch:SetScript("OnEvent", Guard(function(self, _, questID)
	local id = Plain(questID, "number")
	if id ~= BAG.chain and not BAG.ChainDone() then return end
	self:UnregisterAllEvents()
	-- A moment later (the completion flag may follow the event), and once more if it still lagged.
	local function Later() if db and not BAG.events:IsEventRegistered("UNIT_AURA") then BAG.Arm() BAG.Update() end end
	C_Timer.After(0.5, Guard(Later))
	C_Timer.After(3, Guard(function()
		Later()
		-- The flag still reads false: the quest log's next updates ask again until it reads true (this handler, which
		-- then ends the watch). Only in this rare case is the busy QUEST_LOG_UPDATE listened to.
		if db and BagReminderOn(db) and not BAG.test and not BAG.ChainDone() then self:RegisterEvent("QUEST_LOG_UPDATE") end
	end))
end))

-- Its own events: only while the row can show (the setting on, the chain done).
function BAG.Arm()
	BAG.events:UnregisterAllEvents()
	BAG.chainWatch:UnregisterAllEvents()
	if db and BagReminderOn(db) and not BAG.test and not BAG.ChainDone() then BAG.chainWatch:RegisterEvent("QUEST_TURNED_IN") end
	if not (db and BagReminderOn(db) and (BAG.test or BAG.ChainDone())) then
		BAG.Stop()
		return false
	end
	for _, event in ipairs(BAG.EVENTS) do
		if C_EventUtils.IsEventValid(event) then BAG.events:RegisterEvent(event) end
	end
	BAG.events:RegisterUnitEvent("UNIT_AURA", "player")
	return true
end

BAG.events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		-- The secure button first: hiding it is allowed only until the lockdown.
		if BAG.button and not InCombatLockdown() then pcall(function() BAG.button:Hide() BAG.button:ClearAllPoints() end) end
		BAG.Stop()
		return
	end
	if event == "UNIT_AURA" and not Calm() then return end -- auras error in combat; read again after it
	if event == "PLAYER_REGEN_ENABLED" then
		-- Next frame: every frame (the stack's own, this module's) has heard the fight end first.
		C_Timer.After(0, Guard(function() if db then BAG.Update() end end))
		return
	end
	BAG.Update()
end))

--------------------------------------------------------------------------------
-- Gathering: the tracking is off; the row's icon casts it (a secure button)
--------------------------------------------------------------------------------

local gatherButton, gatherSpell

-- Which of Find Herbs / Find Minerals this character has, and whether one of them is on.
local function GatherState()
	local known, active = {}, nil
	local okCount, count = pcall(C_Minimap.GetNumTrackingTypes)
	count = okCount and Plain(count, "number") or 0
	for index = 1, count do
		local ok, info = pcall(C_Minimap.GetTrackingInfo, index)
		if ok and type(info) == "table" then
			local id = Plain(info.spellID, "number")
			if id == FIND_HERBS or id == FIND_MINERALS then
				known[id] = true
				if Plain(info.active, "boolean") then active = id end
			end
		end
	end
	for _, id in ipairs(GATHER) do
		if not known[id] and IsPlayerSpell(id) then
			known[id] = true
			local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
			if ok and type(aura) == "table" then active = active or id end
		end
	end
	return known, active
end

local function PlaceGatherButton()
	if not gatherButton or InCombatLockdown() then return end
	local row = Stack.Row("gather")
	local entry = Stack.Get("gather")
	if row and entry and row:IsShown() and gatherSpell and Calm() then
		gatherButton:SetAttribute("type", "spell")
		gatherButton:SetAttribute("spell", gatherSpell)
		-- Placed over the icon, not anchored to the row: the stack stays free in combat (UI/AlertStack.lua header).
		gatherButton:Show()
		if not Stack.Cover(gatherButton, "gather") then gatherButton:Hide() end
	else
		Stack.Release(gatherButton)
		gatherButton:Hide()
		gatherButton:ClearAllPoints()
	end
end

local function BuildGatherButton()
	if gatherButton or InCombatLockdown() then return end
	gatherButton = CreateFrame("Button", "SpookieUIGatherButton", UIParent, "SecureActionButtonTemplate")
	-- Both: SecureActionButton_OnClick acts on the press or the release by ActionButtonUseKeyDown (rulebook,
	-- "Secure action buttons must register for clicks up AND down").
	gatherButton:RegisterForClicks("AnyUp", "AnyDown")
	gatherButton:SetFrameStrata("MEDIUM")
	gatherButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	gatherButton:SetScript("OnEnter", function(self)
		if not gatherSpell then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetSpellByID(gatherSpell)
		GameTooltip:Show()
	end)
	gatherButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
	gatherButton:Hide()
end

local function UpdateGather()
	local known, active = GatherState()
	if active then db.lastGather = active end
	gatherSpell = nil
	if known[db.lastGather or 0] then gatherSpell = db.lastGather
	elseif known[FIND_HERBS] then gatherSpell = FIND_HERBS
	elseif known[FIND_MINERALS] then gatherSpell = FIND_MINERALS end
	if (testAll or forced.gather) and not gatherSpell then gatherSpell = FIND_HERBS end
	if not (db.gather and Calm() and gatherSpell and not active) or Plain(UnitIsDeadOrGhost("player"), "boolean")
		or InInstance() or InTown() then
		Put("gather", nil)
	else
		Put("gather", { text = SpellName(gatherSpell, "Tracking") .. " is off", color = GOLD, icon = SpellIcon(gatherSpell) })
	end
	if Stack.Get("gather") then BuildGatherButton() end -- made the first time it is needed, out of combat
	PlaceGatherButton()
end

--------------------------------------------------------------------------------
-- Pet (hunters, warlocks): missing or passive out of combat; low health in combat
--------------------------------------------------------------------------------

local petCurve, petCurveAt

local function PetSpell()
	if class == "HUNTER" then return CALL_PET end
	if class == "WARLOCK" then return SUMMON_IMP end
end

local function PetOnPassive()
	for slot = 1, NUM_PET_ACTION_SLOTS or 10 do
		local name, texture, isToken, isActive = GetPetActionInfo(slot)
		if Plain(name, "string") == "PET_MODE_PASSIVE" and Plain(isToken, "boolean") then
			local tex = type(texture) == "string" and _G[texture] or texture
			return Plain(isActive, "boolean") == true, tex
		end
	end
	return false
end

-- A step curve: 1 below the threshold, 0 from it on (input: health as a 0..1 fraction).
local function PetCurve()
	if not (C_CurveUtil and C_CurveUtil.CreateCurve and Enum.LuaCurveType) then return nil end
	local at = db.petLowBelow / 100
	if petCurve and petCurveAt == at then return petCurve end
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(Enum.LuaCurveType.Step)
	-- 0 % is a dead pet: hidden (0.77.3, in game: the row stayed up over a dead pet). The low band starts just above it.
	curve:AddPoint(0, 0)
	curve:AddPoint(0.005, 1)
	curve:AddPoint(at, 0)
	curve:AddPoint(1, 0)
	petCurve, petCurveAt = curve, at
	return curve
end

local function UpdatePetHealth()
	local spell = PetSpell()
	-- A dead pet is not "low" (UnitIsDead answers a plain boolean for the pet; the curve hides 0 % too when it does not).
	if not (spell and db.petLow and not Calm() and UnitExists("pet") and UnitHealthPercent) or Plain(UnitIsDead("pet"), "boolean") then
		Put("petHealth", nil)
		return
	end
	local curve = PetCurve()
	if not curve then Put("petHealth", nil) return end
	local ok, alpha = pcall(UnitHealthPercent, "pet", true, curve)
	if not ok or type(alpha) == "nil" then Put("petHealth", nil) return end
	Put("petHealth", { text = "Pet health low", color = LIGHT_RED, icon = SpellIcon(class == "WARLOCK" and HEALTH_FUNNEL or MEND_PET), alpha = alpha })
end

local function UpdatePet()
	local spell = PetSpell()
	if not spell or not Calm() or not IsPlayerSpell(spell) or Busy() then
		Put("pet", nil)
	else
		local dead = UnitExists("pet") and Plain(UnitIsDead("pet"), "boolean") or false
		local exists = UnitExists("pet") and not dead
		if not exists and db.petMissing then
			local icon = SpellIcon(spell)
			if class == "WARLOCK" and db.lastDemon then icon = SpellIcon(db.lastDemon, icon) end
			-- A hunter's dead pet: Revive Pet (982), not Call Pet.
			if dead and class == "HUNTER" then
				Put("pet", { text = "Pet dead", color = LIGHT_RED, icon = SpellIcon(REVIVE_PET, icon) })
			else
				Put("pet", { text = "Pet missing", color = YELLOW, icon = icon })
			end
		else
			local passive, texture = false, nil
			if exists and db.petPassive then passive, texture = PetOnPassive() end
			if passive then
				Put("pet", { text = "Pet on passive", color = YELLOW, icon = texture or "Interface\\Icons\\Ability_Seal" })
			else
				Put("pet", nil)
			end
		end
	end
	UpdatePetHealth()
end

--------------------------------------------------------------------------------
-- Bags nearly full (wave 6, Reminders > Bags): free slots in the ordinary bags, out of combat
--------------------------------------------------------------------------------

local LAST_BAG = NUM_BAG_SLOTS or 4

-- Free slots in the backpack and the four bags (a profession bag's free slots hold only its own kind: not counted).
local function FreeSlots()
	local free = 0
	for bag = 0, LAST_BAG do
		local ok, count, bagType = pcall(C_Container.GetContainerNumFreeSlots, bag)
		count, bagType = ok and Plain(count, "number"), ok and Plain(bagType, "number")
		if count and (bagType == nil or bagType == 0) then free = free + count end
	end
	return free
end

local function BagsColor(free)
	if free <= 0 then return LIGHT_RED end
	if free == 1 then return ORANGE end
	return YELLOW
end

-- 0.77.4 (the user: "..." was unclear): "1 bag slot free", "N bag slots free".
local function BagsText(free)
	return free == 1 and "1 bag slot free" or ("%d bag slots free"):format(free)
end

-- Free slots in a bag kept out of the count (a quiver, an ammo pouch, a profession bag): { { name, free, ammo }, ... }
-- for the row's tooltip, so empty slots that do not count are explained.
local QUIVER_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Quiver or 11
local function UncountedFree()
	local out = {}
	for bag = 1, LAST_BAG do
		local ok, count, bagType = pcall(C_Container.GetContainerNumFreeSlots, bag)
		count, bagType = ok and Plain(count, "number"), ok and Plain(bagType, "number")
		if count and count > 0 and bagType and bagType ~= 0 then
			local okSlot, slot = pcall(C_Container.ContainerIDToInventoryID, bag)
			local id = okSlot and Plain(slot, "number") and Plain(GetInventoryItemID("player", slot), "number") or nil
			local name, ammo = "a profession bag", false
			if id then
				local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(id)
				if classID == QUIVER_CLASS then ammo, name = true, subclassID == 3 and "your ammo pouch" or "your quiver" end
				local okName, itemName = pcall(C_Item.GetItemNameByID, id)
				if not ammo and okName and Plain(itemName, "string") then name = itemName end
			end
			out[#out + 1] = { name = name, free = count, ammo = ammo }
		end
	end
	return out
end

-- 0.77.6 (the user: the row "..."): Show "After a loot" - the row comes for BAGS_WINDOW seconds when
-- the free count goes down (a loot, a purchase) while it is at or under the threshold, then leaves calmly (a slower
-- fade); another loot that lowers it again starts the seconds over. Full bags (0 free) stay up until a slot frees.
-- Taking items out or selling (the count going up) never brings it. While the row is pointed at (its "Hide for now"
-- box, its guide click) it waits for the pointer. "Always": the row whenever the count is at or under the threshold.
local BAGS_WINDOW, BAGS_RECHECK = 5, 0.5
local lastFree    -- the free count at the last look (nil: none yet - a login or a reload shows nothing)
local bagsUntil   -- GetTime() until which the row stays after a loot

local function UpdateBags()
	local free = FreeSlots()
	local before = lastFree
	lastFree = free
	if not (db.bagsFull and Calm()) then bagsUntil = nil Put("bags", nil) return end
	if free > (db.bagsFree or 3) then bagsUntil = nil Put("bags", nil) return end
	local entry = { text = BagsText(free), color = BagsColor(free), icon = "Interface\\Icons\\INV_Misc_Bag_07" }
	if db.bagsShow == "always" or free <= 0 then Put("bags", entry) return end
	local now = GetTime()
	if before and free < before then
		bagsUntil = now + BAGS_WINDOW
		C_Timer.After(BAGS_WINDOW + 0.05, Guard(function() if db then UpdateBags() end end))
	end
	if bagsUntil and now >= bagsUntil then
		local row = Stack.Row("bags")
		if row and Stack.Pointed and Stack.Pointed(row) then
			-- Pointed at: stays, asked again in a moment.
			C_Timer.After(BAGS_RECHECK, Guard(function() if db then UpdateBags() end end))
		else
			bagsUntil = nil
		end
	end
	if bagsUntil then
		entry.calmLeave = true -- UI/AlertStack.lua: the slower fade when it goes
		Put("bags", entry)
	else
		Put("bags", nil)
	end
end

--------------------------------------------------------------------------------
-- Rows of other files (wave 6): restock (RestockLevel.lua), consumables (Consumables.lua), group buffs (GroupBuffs.lua).
-- Each registers { keys = {...}, update = fn(), refresh = fn(db), combat = fn(on) } and writes its rows through
-- Reminders.Put, so a forced sample, test mode and the module's switch apply to them as to every other row.
--------------------------------------------------------------------------------

local providers = {}

-- Each provider function wrapped in Guard once, not on every call (audit 2026-10-08 M6: two closures per provider per pass).
local guarded = setmetatable({}, { __mode = "k" })
local function EachProvider(method, ...)
	for _, provider in ipairs(providers) do
		local fn = provider[method]
		if fn then
			local safe = guarded[fn]
			if not safe then safe = Guard(fn) guarded[fn] = safe end
			safe(...)
		end
	end
end

-- The bags changed: the rows of other pages that follow them (provider.bags: the ammo bag's quiver or pouch).
local function BagProviders()
	for _, provider in ipairs(providers) do
		local fn = provider.bags and provider.update
		local okOn, on = true, true
		if fn and provider.on then okOn, on = pcall(provider.on) end
		if fn and okOn and on then
			local safe = guarded[fn]
			if not safe then safe = Guard(fn) guarded[fn] = safe end
			safe()
		end
	end
end

--------------------------------------------------------------------------------
-- All of it
--------------------------------------------------------------------------------

local function UpdateAll()
	if not db then return end
	UpdateDurability()
	UpdateTalents()
	UpdateAmmo()
	UpdateBags()
	UpdateCamp()
	BAG.Update()
	UpdateGather()
	UpdatePet()
	pass = pass + 1
	EachProvider("update")
	-- A key its provider did not write this pass (off, another class) is cleared - or shows its sample in test mode and
	-- when forced.
	for _, provider in ipairs(providers) do
		for _, key in ipairs(provider.keys or {}) do
			if written[key] ~= pass then Put(key, nil) end
		end
	end
end

local QueueUpdateAll = ns.Debounce(0.1, Guard(function() UpdateAll() end))

local events = CreateFrame("Frame")
-- The stack's own events (a loading screen; rows hide in a fight), while anything can show in it.
local BASE_EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_UPDATE_RESTING" }
-- What each row listens to beyond those, only while it is on ("unit:EVENT" is a unit event). SPELLS_CHANGED, a mount,
-- a zone and a level only ask for one pass of every row (OnEvent's last branch). Until 0.93 any one row registered all
-- of them (options audit 2026-10-18: "Unspent talent points" alone heard every aura change and bag update).
local ROW_EVENTS = {
	durability = { "UPDATE_INVENTORY_DURABILITY", "player:UNIT_INVENTORY_CHANGED" },
	talents = { "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_LEVEL_UP" },
	ammo = { "PLAYER_LEVEL_UP", "PLAYER_MONEY", "player:UNIT_INVENTORY_CHANGED" }, -- PLAYER_MONEY: the gold for more ammo (AmmoDue)
	camp = { "player:UNIT_AURA" },
	gather = { "MINIMAP_UPDATE_TRACKING", "SPELLS_CHANGED", "player:UNIT_AURA" },
	pet = { "UNIT_PET", "PET_BAR_UPDATE", "PLAYER_MOUNT_DISPLAY_CHANGED", "ZONE_CHANGED_NEW_AREA", "SPELLS_CHANGED" },
	petHealth = { "UNIT_PET", "pet:UNIT_HEALTH", "pet:UNIT_MAXHEALTH" },
	bags = { "BAG_UPDATE_DELAYED" },
}
-- Rows only some classes can get.
local ROW_CLASSES = { pet ={ HUNTER = true, WARLOCK = true }, petHealth = { HUNTER = true, WARLOCK = true } }

-- UNIT_AURA's updateInfo (audit 2026-10-08 C2): only an aura that came or went can change the gathering tracking; an aura's own update (a tick, a stack, a refresh) cannot. Without it, or with a secret in it: everything.
local function AuraCameOrWent(info)
	if type(info) ~= "table" or issecret(info) then return true end
	local full, added, removed = info.isFullUpdate, info.addedAuras, info.removedAuraInstanceIDs
	if issecret(full) or issecret(added) or issecret(removed) then return true end
	return full == true or added ~= nil or removed ~= nil
end

events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, unit, auraInfo, spellID)
	if event == "PLAYER_REGEN_DISABLED" then
		-- The secure gather button first: hiding it is allowed only until the lockdown. Each step on its own (pcall), so
		-- one that fails never keeps the move box and its samples on the screen (0.77.3, in game).
		if gatherButton and not InCombatLockdown() then pcall(function() gatherButton:Hide() gatherButton:ClearAllPoints() end) end
		if BAG.button and not InCombatLockdown() then pcall(function() BAG.button:Hide() BAG.button:ClearAllPoints() end) end
		-- The same for the other files' secure buttons (the consumables' flyout, the group buff button).
		pcall(EachProvider, "combat", true)
		fight = true
		Stack.SetCombat(true)
		-- Move ends with the fight (the mover closes); its samples go with it - both Moves (this page's and the one move
		-- mode's, which ends itself on the same event) and the short preview.
		if moveSamples or sharedSamples then
			moveSamples, sharedSamples = false, false
			Stack.SetMoving(false)
			SetSamples()
		end
		Stack.Snap()
		UpdateAll()
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end -- Gathering's note: after combat
	elseif event == "PLAYER_REGEN_ENABLED" then
		fight = false
		Stack.SetCombat(false)
		-- Anything a fight left of a Move (a sample, the preview, the box) cleared now unless a Move is open again.
		local moveOpen = (ns.MoveMode and ns.MoveMode.IsActive and ns.MoveMode.IsActive()) or Stack.Moving()
		if not moveOpen and (moveSamples or sharedSamples) then moveSamples, sharedSamples = false, false end
		if not moveOpen then Stack.SetMoving(false) end
		SetSamples()
		EachProvider("combat", false)
		Stack.Reanchor()
		UpdateAll()
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
	elseif event == "UNIT_AURA" then
		-- In combat camp and gathering show nothing (the camp's sound has its own timer): nothing to look at.
		if not Calm() then return end
		UpdateCamp()
		if not AuraCameOrWent(auraInfo) then return end
		UpdateGather()
	elseif event == "UNIT_INVENTORY_CHANGED" then
		UpdateAmmo()
		UpdateDurability()
	elseif event == "PLAYER_MONEY" then
		UpdateAmmo() -- the gold for more ammo came (or went)
	elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
		-- The row up already: only its alpha follows the health (the curve, C-side); else the whole row.
		-- Dead: the row goes (and "Pet dead" comes after combat), whatever the curve says.
		if Plain(UnitIsDead("pet"), "boolean") then UpdatePetHealth() return end
		local curve = Stack.Get("petHealth") and not (testAll or forced.petHealth) and UnitHealthPercent and PetCurve()
		local ok, alpha
		if curve then ok, alpha = pcall(UnitHealthPercent, "pet", true, curve) end
		if not (ok and type(alpha) ~= "nil" and Stack.SetAlpha("petHealth", alpha)) then UpdatePetHealth() end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local id = Plain(spellID, "number")
		if id and DEMONS[id] then db.lastDemon = id end
	elseif event == "UPDATE_INVENTORY_DURABILITY" then
		UpdateDurability()
	elseif event == "BAG_UPDATE_DELAYED" then
		UpdateBags()
		BagProviders()
	elseif event == "PLAYER_TALENT_UPDATE" or event == "TRAIT_CONFIG_UPDATED" then
		UpdateTalents()
	elseif event == "MINIMAP_UPDATE_TRACKING" then
		UpdateGather()
	elseif event == "UNIT_PET" or event == "PET_BAR_UPDATE" then
		UpdatePet()
	else
		-- SPELLS_CHANGED, a mount, a new zone, a loading screen, a level: one pass for a burst of them, a tenth of a
		-- second later (audit 2026-10-08 M6: each ran every row and provider at once). Combat start and end stay direct.
		QueueUpdateAll()
	end
end)))

-- No saved place (the user 2026-11-23): the rows' left edges on the screen's left edge, the first row a little above the
-- Battle.net toast (BNetToast.lua, itself above the chat tabs), read each time so it sits there on any screen; growing
-- as Grows says (up by default). Docked, the rows line up on the left edge whatever Align says.
local REMINDERS_GAP = 6
local function DockedPoint()
	-- (not "ns.BNetToastTop and ns.BNetToastTop()": an "and" keeps only the call's first value, the top was always nil)
	if not ns.BNetToastTop then return nil end
	local _, top = ns.BNetToastTop()
	local w = UIParent:GetWidth()
	if not (top and type(w) == "number") then return nil end
	return -w / 2, top + REMINDERS_GAP, "LEFT"
end

local ApplyStack
-- The docked place reads the chat tab's place, which a login may not have laid out yet (the user 2026-11-25: "..."): asked again a moment later until it has one, and when the screen or Edit Mode changes.
local dockTries = 0
local dockOn = false
local function DockAgain()
	if not dockOn or not db or type(db.point) == "table" then return end
	if DockedPoint() then dockTries = 0 ApplyStack() return end
	dockTries = dockTries + 1
	if dockTries <= 10 and C_Timer and C_Timer.After then C_Timer.After(1, Guard(DockAgain)) end
end
local dockEvents = CreateFrame("Frame")
-- Only while the stack can show and has no saved place (off = free: docs/harness/offfree.lua).
local function DockEvents(on)
	dockEvents:UnregisterAllEvents()
	dockOn = on and true or false
	if not on then return end
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "EDIT_MODE_LAYOUTS_UPDATED" }) do
		if C_EventUtils.IsEventValid(event) then dockEvents:RegisterEvent(event) end
	end
end
dockEvents:SetScript("OnEvent", Guard(function()
	dockTries = 0
	if C_Timer and C_Timer.After then C_Timer.After(0.5, Guard(DockAgain)) end
end))
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("EditMode.Exit", Guard(function()
		if dockOn then DockAgain() end
	end), dockEvents)
end

function ApplyStack()
	local docked = type(db.point) ~= "table" and DockedPoint() ~= nil
	if dockOn and type(db.point) ~= "table" and not docked and dockTries == 0 and C_Timer and C_Timer.After then
		dockTries = 1
		C_Timer.After(1, Guard(DockAgain))
	end
	Stack.Configure({
		grows = db.grows, align = docked and "left" or db.align, scale = (db.size or 100) / 100, point = db.point, shown = true,
		defaultPoint = DockedPoint,
		onMoved = function(point) db.point = point end,
		onLayout = Guard(function() PlaceGatherButton() BAG.Place() end),
	})
end

-- A row of another page can show (its provider's on()): the restock list, the ammo bag, the profession rank.
-- bags: only the providers that follow the bags (provider.bags: the ammo bag's row).
local function OthersOn(bags)
	for _, provider in ipairs(providers) do
		if provider.on and (not bags or provider.bags) then
			local ok, on = pcall(provider.on)
			if ok and on then return true end
		end
	end
	return false
end

-- Anything in the stack can show: a row of this page, the ammo row or another page's row (the Move button, the stack's
-- look). The 0.89.3 stand-in for the module switch that is gone.
local function StackOn(settings) return OwnRowsOn(settings) or AmmoOwn() or OthersOn() end

-- Each row's events while it is on (ROW_EVENTS), and the stack's own while anything can show; else none.
-- The Sleeping Bag's row, the consumables and the group buffs listen with their own events (BAG.Arm, their files):
-- they need only the stack's ones here (plan 2026-10-12 Task 28).
local function Listen()
	events:UnregisterAllEvents()
	if not db then return end
	local wanted, any = {}, false
	for row, list in pairs(ROW_EVENTS) do
		local classes = ROW_CLASSES[row]
		if RowOn(row) and (not classes or classes[class]) then
			any = true
			for _, event in ipairs(list) do wanted[event] = true end
		end
	end
	if any or OwnRowsOn(db) or OthersOn() then
		for _, event in ipairs(BASE_EVENTS) do wanted[event] = true end
	end
	if OthersOn(true) then wanted.BAG_UPDATE_DELAYED = true end -- a quiver or pouch swapped
	if class == "WARLOCK" and RowOn("pet") then wanted["player:UNIT_SPELLCAST_SUCCEEDED"] = true end -- the last demon's icon
	for event in pairs(wanted) do
		local unit, name = event:match("^(%a+):(.+)$")
		if unit then
			events:RegisterUnitEvent(name, unit)
		elseif C_EventUtils.IsEventValid(event) then
			events:RegisterEvent(event)
		end
	end
end

local function Refresh(settings)
	db = settings
	class = select(2, UnitClass("player"))
	Listen()
	fight = InCombatLockdown() and true or false
	if not StackOn(db) and moveSamples then moveSamples, testAll = false, testMode Stack.SetMoving(false) end
	BAG.Sync()
	BAG.Arm()
	DockEvents(StackOn(db) and type(db.point) ~= "table")
	ApplyStack()
	EachProvider("refresh", db)
	UpdateAll()
	-- Settings changed: every row as it should be now, without replaying arrivals.
	Stack.Snap()
end

-- Test mode (the options window's box), Move, the self-tests: every row as a sample.
function SetSamples()
	testAll = testMode or moveSamples or sharedSamples
	-- Moving (its own Move or the one move mode): a short preview from the anchor, not every sample (0.77.3, the user:
	-- the box of ~18 rows ran into the screen's top and the anchor could not be placed there).
	Stack.SetPreview((moveSamples or sharedSamples) and 4 or nil)
	if db then UpdateAll() end
end
local function SetTestAll(on)
	testMode = on and true or false
	SetSamples()
end

-- The one move mode (UI/MoveMode.lua): the stack with every row as a sample (as Move shows it), saved as its anchor -
-- the first row's bottom left, middle or right by Align (db.point, through the stack's onMoved).
ns.MoveMode.Register("reminders", {
	quick = { "size", "grows", "align" }, size = "size",
	label = "Reminders", module = MODULE_ID, keys = { "point" }, default = { -100 + 100, 100 + 11 },
	-- 0.89.3: no module switch; on while anything in the stack can show.
	enabled = function() return db ~= nil and StackOn(db) end,
	frame = function() return Stack.Holder() end,
	sample = function(on)
		sharedSamples = on and true or false
		SetSamples()
	end,
	save = function() Stack.SaveDrag() end,
})

ns.Reminders = {
	UpdateAll = UpdateAll,
	Samples = Samples,
	-- One row forced to its sample (self-tests), or back to the real answer.
	Force = function(key, on)
		forced[key] = on and true or nil
		if db then UpdateAll() end
	end,
	TestAll = SetTestAll,
	GatherButton = function() return gatherButton end,
	PetCurve = function() return db and PetCurve() end,
	AmmoDue = function(count) return AmmoDue(QoL() or {}, count) end, -- (count): the low ammo row due at that count (harness)
	-- The Low ammunition row on for this character: the Restock row leaves ammo out then (RestockLevel.lua UpdateRow).
	AmmoOwn = function() return AmmoOwn() end,
	Colors = { GOLD = GOLD, WHITE = WHITE, YELLOW = YELLOW, ORANGE = ORANGE, GREEN = GREEN, LIGHT_RED = LIGHT_RED,
		GREY = RGB(DISABLED_FONT_COLOR, 0.5, 0.5, 0.5) },
	CAMP_BENEFITS = CAMP_BENEFITS, CAMP_NEARBY = CAMP_NEARBY,
	-- Wave 6: rows of other files (see "Rows of other files").
	-- provider: { keys, update, refresh, combat, on, bags }; on() - its rows can show (another page's switch), which
	-- keeps the stack's combat events with this page's rows off (and the bags' event for a provider with bags = true,
	-- whose update then runs on every BAG_UPDATE_DELAYED). Its page calls Listen() when that changes.
	Register = function(provider) providers[#providers + 1] = provider end,
	Listen = function() if db then Listen() end end,
	OwnRowsOn = OwnRowsOn,
	Put = function(key, entry) Put(key, entry) end,
	Calm = function() return Calm() end,
	InInstance = function() return InInstance() end,
	InTown = function() return InTown() end,
	Forced = function(key) return (testAll or forced[key]) and true or false end,
	DB = function() return db end,
	UncountedFree = UncountedFree,
	UpdateBags = function() if db then UpdateBags() end end,
	-- Wave 10: the sleeping bag row. TestAura(fake) - { rested = aura table or nil, tracking = aura table or nil,
	-- ready = true / false (the "Also when ready" answer), now = a time } - stands in for the game's auras and
	-- conditions until TestAura(nil); the self-test's seam (Tests/Wave10.lua).
	Bag = BAG,
	BagChainDone = function() return BAG.ChainDone() end,
	ArmBag = function() if db then BAG.Sync() BAG.Arm() BAG.Update() end end,
	TestAura = function(fake)
		BAG.test = fake
		BAG.Stop()
		BAG.last, BAG.changedAt, BAG.fullUntil, BAG.fullHeld = nil, nil, nil, false
		if db then BAG.Arm() BAG.Update() end
	end,
}

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Reminders",
	-- Spookie's setup: everything on. A fresh install: off (nothing appears that the player did not turn on).
	neutral = { durability = false, talents = false, petMissing = false, petPassive = false, petLow = false,
		campTime = false, campNearby = false, gather = false,
		consumFood = false, consumFlask = false, consumElixir = false, consumScroll = false, consumPopup = false,
		buffsMissing = false, buffsClick = false, bagsFull = false,
		align = "left", bagsShow = "always", -- a fresh install keeps the look the stack always had
		bagReminder = "off", bagSound = 0 },
	-- The setup's Quality of life: none (0.99.6, Data/SetupGroups.lua: the stack is a Screen extra that shows unasked).
	qolLine = "Full bags reminder",
	defaults = {
		-- Wave 6 (docs/mockups/wave6.html sections 7, 8, 5): consumables, group buffs, bags nearly full.
		consumFood = true, consumFlask = true, consumElixir = true, consumScroll = true,
		consumWarn = 3, consumWhere = "instances", consumPopup = true,
		buffsMissing = true, buffsClick = true,
		bagsFull = true, bagsFree = 3, bagsShow = "loot", -- 0.77.6: "loot" (5 s after a loot) or "always"
		durability = true, durabilityBelow = 30,
		talents = true,
		petMissing = true, petPassive = true, petLow = true, petLowBelow = 35,
		campTime = true, campWhen = "10", campNearby = true, campSound = 567458,
		-- Wave 10: the Cozy Sleeping Bag row ("off" / "in" = In the bag / "ready" = Also when ready) and its sound at 3 of 3.
		bagReminder = "ready", bagSound = 567458,
		gather = true,
		grows = "up", size = 100,
		align = "center", -- 0.77.6: each row centred on the stack's anchor (UI/AlertStack.lua "Align")
		-- false: the first row's bottom at the screen's centre +100 up, its left edge 100 left of the centre line (Left),
		-- centred on it (Center) or ending 100 right of it (Right); else { x, y, "LEFT" | "CENTER" | "RIGHT" } of the anchor from there
		point = false,
		lastDemon = false, lastGather = false, -- the warlock's last demon (its icon), the last gathering tracking used
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].test = {
	Start = function() SetTestAll(true) end,
	Stop = function() SetTestAll(false) end,
	-- The test contract (plan 2026-10-19 Task 7): the sample rows on screen (the stack's rows not fading out).
	Shown = function() return (testMode and #Stack.Shown() > 0) and true or false end,
}

-- 0.89.3 (plan 2026-10-12 Task 23): the module's switch retires; each row is its own switch. A row that did nothing
-- while the switch was off goes off (the Sleeping Bag's to "off"). Before, a fresh install (Off) had the gear, talent,
-- pet, camp, stealth and gathering rows on under the switch that was off. The stealth row (gone in 0.99.69) stays
-- here as it was then: the history needs it, and the split stealthRowRetired resets its keys afterwards.
local GATED = { durability = false, talents = false, petMissing = false, petPassive = false, petLow = false,
	campTime = false, campNearby = false, stealth = false, gather = false, bagReminder = "off",
	consumFood = false, consumFlask = false, consumElixir = false, consumScroll = false, buffsMissing = false, bagsFull = false }
local OLD_SPOOKIE = { durability = true, talents = true, petMissing = true, petPassive = true, petLow = true,
	campTime = true, campNearby = true, stealth = true, gather = true, bagReminder = "ready",
	consumFood = true, consumFlask = true, consumElixir = true, consumScroll = true, buffsMissing = true, bagsFull = true }
local OLD_NEUTRAL = { durability = true, talents = true, petMissing = true, petPassive = true, petLow = true,
	campTime = true, campNearby = true, stealth = true, gather = true, bagReminder = "off",
	consumFood = false, consumFlask = false, consumElixir = false, consumScroll = false, buffsMissing = false, bagsFull = false }
-- Two other pages' rows were hidden by this switch too: the restock list's and the rank alert's. They follow their own
-- settings now, so where the switch was off they go off. Registered before remindersRowsSplit (the same version: the
-- order they are registered in), so reminders.enabled is still there: the copy lays it into a key of the other module
-- for the moment of the split, which gates on it and takes it away again (retire). The ammo bag's row is left as it
-- is: its setting (ammoKindAlert) also swaps the ammo kind, which the Reminders switch never stopped.
ns.Migrations.Split({ id = "restockRowGate", ver = "0.89.3", module = "merchant", master = "remindersWas", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true }, -- Reminders' switch's defaults
	copy = { { from = { MODULE_ID, "enabled" }, to = { "merchant", "remindersWas" } } }, gated = { restockReminder = "off" } })
ns.Migrations.Split({ id = "rankRowGate", ver = "0.89.3", module = "professions", master = "remindersWas", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true }, -- Reminders' switch's defaults
	copy = { { from = { MODULE_ID, "enabled" }, to = { "professions", "remindersWas" } } }, gated = { rankAlert = "off" } })
-- Quality of life's (the 0.89.2 preset over Off's) had every row on, the Sleeping Bag's "Also when ready".
ns.Migrations.Split({ id = "remindersRowsSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = GATED, oldDefaults = { spookie = OLD_SPOOKIE, neutral = OLD_NEUTRAL, qol = OLD_SPOOKIE } })

-- 0.99.69 (the user, 2026-11-08: "..."): the Stealth reminder is gone - its row and its two settings.
ns.Migrations.Split({ id = "stealthRowRetired", ver = "0.99.69", module = MODULE_ID, reset = { "stealth", "stealthResting" } })

local function StackShown(settings) return StackOn(settings or db) end
local function IsClass(...)
	local wanted = { ... }
	return function()
		for _, name in ipairs(wanted) do if class == name then return true end end
		return false
	end
end
local IsHunter, PetClass = IsClass("HUNTER"), IsClass("HUNTER", "WARLOCK")
-- The consumables' shared rows: only while one kind is ticked.
local function ConsumOn(settings)
	return settings.consumFood or settings.consumFlask or settings.consumElixir or settings.consumScroll or false
end

local function QoLValue(key) local qol = QoL() return qol and qol[key] end
-- Refresh, not only the row: the ammo warning decides which events this module hears while Reminders is off.
local function SetQoL(key, value)
	if QoL() then ns.SetOption("qol", key, value) end
	if db then Refresh(db) end
end
local function ResetQoL(key)
	if QoL() and ns.ResetOption then ns.ResetOption("qol", key) end
	if db then Refresh(db) end
end

ns.modules[MODULE_ID].page = {
	search = "alerts warnings durability repair talents ammo ammunition arrows camp campfire pet gathering herbs minerals sleeping bag cozy well rested hidden chain secret",
	titleButtons = {
		{ label = function() return Stack.Moving() and "Lock" or "Move" end,
			get = function() return Stack.Moving() end,
			enabledIf = StackShown,
			tip = "Drag the alerts where you want them; samples show while you do. Lock keeps them there.", moveMode = true,
			onClick = function()
				Stack.SetMoving(not Stack.Moving())
				moveSamples = Stack.Moving()
				SetSamples()
			end },
	},
	footer = "Move places the alerts above your character  \194\183  Right-click a row or click its dot for the default",
	sections = {
		{ title = "Gear", options = {
			{ key = "durability", label = "Low durability", type = "check", tip = "Your most worn item, out of combat. Yellow, orange, then light red as it gets closer to breaking." },
			{ key = "durabilityBelow", label = "Warn below", type = "slider", min = 10, max = 60, step = 5, unit = "%", dependsOn = "durability" },
		} },
		{ title = "Talents", side = true, options = {
			{ key = "talents", label = "Unspent talent points", type = "check", tip = "Not in a dungeon or raid: it shows when you come out." },
		} },
		-- The ammo rows keep Quality of life's keys (module = "qol": their changed dots and the section's count use its
		-- defaults) and work with Reminders off too.
		{ title = "Ammunition", meta = "Hunters", options = {
			{ key = "ammoWarning", module = "qol", get = function() return QoLValue("ammoWarning") end, label = "Low ammunition", type = "check", enabledIf = IsHunter, hint = "Hunters",
				set = function(value) SetQoL("ammoWarning", value) end, reset = function() ResetQoL("ammoWarning") end,
				tip = "Your ammo count when it drops below the number. Stays in combat." },
			{ key = "ammoThreshold", module = "qol", get = function() return QoLValue("ammoThreshold") end, label = "Warn below", type = "slider", min = 50, max = 1000, step = 50,
				tip = "At low levels it warns lower: at most 20 a level, from 50. No alert while your gold cannot buy more of the ammo you use.",
				enabledIf = function() return IsHunter() and QoLValue("ammoWarning") and true or false end,
				set = function(value) SetQoL("ammoThreshold", value) end, reset = function() ResetQoL("ammoThreshold") end },
		} },
		{ title = "Pet", side = true, meta = "Hunters, warlocks", options = {
			{ key = "petMissing", label = "Pet missing", type = "check", enabledIf = PetClass, hint = "Hunters, warlocks" },
			{ key = "petPassive", label = "Pet on passive", type = "check", enabledIf = PetClass, hint = "Hunters, warlocks" },
			{ key = "petLow", label = "Low pet health", type = "check", enabledIf = PetClass, hint = "Hunters, warlocks", tip = "In combat only." },
			{ key = "petLowBelow", label = "Below", type = "slider", min = 10, max = 60, step = 5, unit = "%", dependsOn = "petLow", enabledIf = PetClass },
		} },
		{ title = "Camp", options = {
			{ key = "campTime", label = "Time left", type = "check", tip = "Camp Benefits: green over 30 minutes, yellow over 5, then light red." },
			{ key = "campWhen", label = "Show", type = "choice", dependsOn = "campTime", tip = "When the time left shows: the whole hour, or only near the end.",
				choices = { { value = "always", label = "Always" }, { value = "10", label = "Last 10 min" }, { value = "5", label = "Last 5 min" } } },
			{ key = "campNearby", label = "Camp nearby", type = "check", tip = "A campfire's smoke is in the air and you have no Camp Benefits yet." },
			{ key = "campSound", label = "Sound at the end", type = "select", width = 150, choices = function() return Stack.SoundChoices(true) end, dependsOn = "campTime",
				preview = function() Stack.PlaySound(db and db.campSound) end },
			-- Wave 10 (docs/mockups/wave10.html "5. Options"): the Cozy Sleeping Bag, one choice; off until its chain is done.
			{ key = "bagReminder", label = "Sleeping Bag", type = "choice",
				choices = { { value = "off", label = "Off" }, { value = "in", label = "In the bag" }, { value = "ready", label = "Also when ready" } },
				enabledIf = function() return BAG.ChainDone() end,
				note = function() return not BAG.ChainDone() and "After the Sleeping Bag quests" or nil end,
				tip = "In the bag: Well-Rested's count and the time to the next stack while you lie in it. Also when ready: at a campfire, an inn or a city, out of combat, when the bag is ready and Well-Rested is gone or ending - click the row to unroll it." },
			{ key = "bagSound", label = "When rested", type = "select", width = 120, choices = function() return Stack.SoundChoices(true) end, dependsOn = "bagReminder", dependsOff = "off",
				enabledIf = function(settings) return settings.bagReminder ~= "off" and BAG.ChainDone() end,
				tip = "The sound at 3 of 3.", preview = function() Stack.PlaySound(db and db.bagSound) end },
		} },
		{ title = "Gathering", options = {
			-- In combat the row (and its secure button) waits: the note says so while the options are open.
			{ key = "gather", label = "Tracking reminder", type = "check",
				enabledIf = function() return IsPlayerSpell(FIND_HERBS) or IsPlayerSpell(FIND_MINERALS) end, note = function() return Calm() and "Herbalism, Mining" or "after combat" end,
				tip = "Find Herbs or Find Minerals is off. Click the icon to turn it on. Out in the world only, out of combat." },
		} },
		{ title = "Stack", side = true, options = {
			{ key = "grows", label = "Grows", type = "choice", enabledIf = StackShown, choices = { { value = "up", label = "Up" }, { value = "down", label = "Down" } } },
			{ key = "align", label = "Align", type = "choice", enabledIf = StackShown,
				tip = "Where each row sits on the stack's position: its left edge, its middle or its right edge there. The position itself never moves.",
				choices = { { value = "left", label = "Left" }, { value = "center", label = "Center" }, { value = "right", label = "Right" } } },
			{ key = "size", label = "Size", type = "slider", min = 80, max = 150, step = 5, unit = "%", enabledIf = StackShown },
		} },
		-- Wave 6 (docs/mockups/wave6.html "Options", Reminders): Consumables.lua, GroupBuffs.lua, the bags row above.
		{ title = "Consumables", search = "food well fed flask elixir scroll buff food drink potion", rows = {
			-- Two checks a line: four slots in this half section left 17 units per label ("Food", "Flask", "Elixirs"
			-- cut short in game, self-test 0.77.0). The second line's lead is blank, so the four sit as one 2 x 2 grid.
			{ label = "Remind", "consumFood", "consumFlask" }, { label = " ", "consumElixir", "consumScroll" }, { "consumWarn" }, { "consumWhere" }, { "consumPopup" },
		}, options = {
			{ key = "consumFood", label = "Food", type = "check", tip = "No Well Fed while you carry food that gives it." },
			{ key = "consumFlask", label = "Flask", type = "check", tip = "No flask up while you carry one." },
			{ key = "consumElixir", label = "Elixirs", type = "check", tip = "No elixir up while you carry one." },
			{ key = "consumScroll", label = "Scrolls", type = "check", tip = "No scroll buff up while you carry a scroll." },
			{ key = "consumWarn", label = "Warn before", type = "slider", min = 0, max = 10, step = 1, unit = " min", enabledIf = ConsumOn,
				tip = "A buff with this little time left already shows its row, in orange: \"Elixir 3 min\"." },
			{ key = "consumWhere", label = "Where", type = "choice", enabledIf = ConsumOn,
				choices = { { value = "instances", label = "Instances" }, { value = "everywhere", label = "Everywhere" } },
				tip = "Instances: in dungeons and raids only. Out of combat; the rows leave when a fight starts." },
			{ key = "consumPopup", label = "Item popup", type = "check", enabledIf = ConsumOn,
				tip = "Point at a row's icon: your matching bag items open beside it; a click uses one. Out of combat." },
		} },
		{ title = "Group buffs", side = true, meta = "Priests, mages, druids, paladins", options = {
			{ key = "buffsMissing", label = "Missing buffs", type = "check", enabledIf = IsClass("PRIEST", "MAGE", "DRUID", "PALADIN"),
				hint = "Priests, mages, druids, paladins",
				tip = "One row per buff you can cast: how many group members in range lack it. Point at it for their names. In dungeons, raids and battlegrounds." },
			{ key = "buffsClick", label = "Click to buff", type = "check", dependsOn = "buffsMissing",
				enabledIf = function(settings) return settings.buffsMissing and IsClass("PRIEST", "MAGE", "DRUID", "PALADIN")() end,
				hint = "Priests, mages, druids, paladins",
				tip = "A click on the row's icon buffs the next one in range. Set up out of combat; in combat the row is gone." },
		} },
		{ title = "Bags", search = "bag space full free slots", options = {
			{ key = "bagsFull", label = "Bags nearly full", type = "check", tip = "Your bags' free slots, out of combat: yellow, orange at 1, light red when full." },
			{ key = "bagsFree", label = "Free slots", type = "slider", min = 0, max = 10, step = 1, dependsOn = "bagsFull" },
			{ key = "bagsShow", label = "Show", type = "choice", dependsOn = "bagsFull",
				tip = "After a loot: for 5 seconds when a loot takes a slot, then it fades. Full bags stay until a slot frees. Always: whenever you are at or under the count.",
				choices = { { value = "loot", label = "After a loot" }, { value = "always", label = "Always" } } },
		} },
	},
}
