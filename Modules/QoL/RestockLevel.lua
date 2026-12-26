-- Restock by level (wave 6, docs/mockups/wave6.html section 5 and its Spec "5. Restock by level"): the rules that pick
-- what a smart row of the restock list keeps (0.98.3, below) - reagents by the highest rank of a spell it knows, ammo
-- for its ranged weapon up to a target, food and drink of its level band - and the "Restock N items" row of the alert
-- stack while it rests (it counts the list's fixed rows too: a vendor tops both up). The rules' data: Data/Restock.lua.
-- The row's setting is the Merchant page's restockReminder; it goes through Reminders.Put (Reminders > its stack and
-- switch).
-- Buying stays Merchant.lua's: it plans a vendor's rows from RL.Targets() (a fixed row of the same item wins) and the
-- restock drawer (RestockDrawer.lua) shows them before anything is bought.
-- 0.97.0 (docs/specs/2026-10-21-restock-drawer-decisions.md, "System" and "Money"): an entry is due (RL.Due) at a
-- vendor below its target, for the reminder row below 80 % of it (0.97.1), and then fills to the target; the plan's order inside the
-- budget of half the gold is RL.PRIORITY (RL.Allocate). The counts of the player's own are the list's (a fixed row's
-- count, a smart row's typed count; 0.97.0's kept targets, merchant.restockTargets, are only read by the lists of before
-- 0.98.3). Each BuyMerchantItem call at most GetMerchantItemMaxStack (RestockLevel.Chunks). Food: a hunter with a pet out buys
-- the band's item the pet eats when the vendor has one (RestockLevel.VendorCandidates), else the vendor's first of the
-- band. The tooltip names food and drink by band ("Food (level 25)"), at an open vendor by the item bought there.
-- 0.77.2: ammo of the other kind than the ranged weapon shoots (arrows with a gun) is never bought, the player's own
-- list included (RL.WrongAmmo; Merchant.lua skips it, the Restock list notes it), and an own-list ammo row counts only
-- when it is the right kind. Clicking the row sends the arrow on a detour (Nav.Detour) to the vendor that sells most of
-- what is short (RL.Vendor: Data/POI.lua innkeepers for food and drink, food vendors for food, ammunition vendors of the
-- worn weapon's kind; nearest by the route planner's travel time), back to the target before once the vendor's window
-- closes. 2026-10-09 (the Undercity loop): food goes only to vendors that stock the item, and a vendor the arrow led to
-- that lacks the item on its list is learned (merchant.notSold, per client build) and the arrow goes on to the next
-- one; none left: "No vendor known for ..." (RL.CheckRoutedVendor).
-- 0.98.3 (docs/specs/2026-10-21-restock-v2.md): the rules are no longer switches of the Merchant page but the SMART
-- ROWS of the active restock list (RestockLists.lua L.Smart: ammo, drink, food, reagents = true for the rule's count,
-- or the player's count): RL.Entries builds an entry for each smart row on the list, entry.smart its key. The
-- levelReagents / levelAmmoOn / levelFood switches went into the lists (Merchant.lua, split restockRulesInList).
-- Facts: IsPlayerSpell (live functions.txt) for a known rank; C_Item.GetItemCount; IsResting; INVSLOT_RANGED 18 and
-- Enum.ItemWeaponSubclass Bows 2, Guns 3, Crossbow 18 (rulebook 13, AmmoUpgrade.lua).

local _, ns = ...

local RL = {}
ns.RestockLevel = RL

local Guard = ns.Guard("restock by level")
local DATA = ns.Data and ns.Data.Restock or {}

local WEAPON = Enum and Enum.ItemClass and Enum.ItemClass.Weapon or 2
local PROJECTILE = Enum and Enum.ItemClass and Enum.ItemClass.Projectile or 6
local SUB = Enum and Enum.ItemWeaponSubclass or {}
local KIND_OF_WEAPON = { [SUB.Bows or 2] = "arrow", [SUB.Crossbow or 18] = "arrow", [SUB.Guns or 3] = "bullet" }
local WEAPON_WORD = { [SUB.Bows or 2] = "bow", [SUB.Crossbow or 18] = "crossbow", [SUB.Guns or 3] = "gun" }

local Plain = ns.Plain

local function DB() return ns.GetDB and ns.GetDB("merchant") end

local function Level()
	return Plain(UnitLevel("player"), "number") or 1
end

local function Class()
	local _, class = UnitClass("player")
	return Plain(class, "string")
end

local function Count(itemID)
	local ok, count = pcall(C_Item.GetItemCount, itemID)
	return ok and Plain(count, "number") or 0
end

local function Known(spellID)
	if IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, spellID)
		if ok and Plain(known, "boolean") then return true end
	end
	if IsSpellKnown then
		local ok, known = pcall(IsSpellKnown, spellID)
		if ok and Plain(known, "boolean") then return true end
	end
	return false
end

-- This character's table of a per-character field, read only: a look (a row, a plan, Test mode's stand-in vendor visit,
-- plan 2026-10-19 Task 12) never lays an empty record in the settings. A new empty table when there is none.
local function Mine(db, field)
	local all = db and db[field]
	local mine = type(all) == "table" and all[ns.CharacterKey()]
	return type(mine) == "table" and mine or {}
end

-- The player's own restock list (RestockLists.lua, which writes it): itemID -> count. 0.98.0: the ACTIVE one of the
-- character's named lists (RestockLists.lua keeps the others and refills this table on a switch).
local function OwnList()
	return Mine(DB(), "restockLists")
end

--------------------------------------------------------------------------------
-- The rules: one entry per thing to keep, { ids = { itemID, ... }, item = the one shown, target, reason, kind }
--------------------------------------------------------------------------------

-- The highest band at or below the level (55 has none of its own: 45 serves it).
function RL.Band(level)
	local band
	for _, at in ipairs(DATA.bands or {}) do
		if at <= level then band = at end
	end
	return band
end

-- A smart row's count: a whole number of the player's own, else nil (true: the rule's).
local function OwnCount(value)
	if type(value) == "number" and value == value and value >= 1 then return math.floor(value) end
	return nil
end

-- The Legacy perk Reagent Economy (no vendor reagent costs: spells need no reagents) leaves nothing to buy
-- (Modules/Character/Legacy.lua; off until /spookie legacyprobe confirmed the readings).
-- 0.98.3: the Reagents smart row - count: true (each family's own count) or the player's count for every reagent;
-- items: per-reagent counts carried from the lists of before 0.98.3 (they win for their item).
-- 0.98.8 (audit): one entry per ITEM - two spells on one reagent (a priest's Prayer of Fortitude rank 2 and Prayer of
-- Spirit both burn Sacred Candles) are one row with the higher count and both reasons; two rows bought it twice.
local function Reagents(out, class, count, items)
	if ns.Legacy and ns.Legacy.Has("Reagent Economy") then return end
	local own = OwnCount(count)
	local byItem = {}
	for _, family in ipairs((DATA.reagents or {})[class or ""] or {}) do
		local best, rankIndex
		for index, rank in ipairs(family.ranks) do
			if Known(rank[1]) then best, rankIndex = rank, index end
		end
		if best then
			local reason = family.name
			if #family.ranks > 1 and not family.noRank then reason = ("%s rank %d"):format(family.name, rankIndex) end
			local item = OwnCount(type(items) == "table" and items[best[2]] or nil)
			local target = item or own or family.count
			local entry = byItem[best[2]]
			if entry then
				entry.target = math.max(entry.target, target)
				entry.reason = entry.reason .. ", " .. reason
			else
				entry = { ids = { best[2] }, item = best[2], target = target, own = (item or own) and true or nil,
					reason = reason, kind = "reagent", smart = "reagents", made = family.made }
				byItem[best[2]] = entry
				out[#out + 1] = entry
			end
		end
	end
end
-- Whether a class has reagents to keep at all (the Reagents smart row fits it).
function RL.HasReagents(class)
	local families = (DATA.reagents or {})[class or ""]
	return type(families) == "table" and #families > 0
end
function RL.Drinks(class) return (DATA.drinkers or {})[class or ""] == true end

-- "arrow" / "bullet" and the weapon's word for the ranged weapon worn, or nil.
function RL.RangedKind()
	local itemID = GetInventoryItemID("player", INVSLOT_RANGED or 18)
	if not Plain(itemID, "number") then return nil end
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	if classID ~= WEAPON then return nil end
	return KIND_OF_WEAPON[subclassID], WEAPON_WORD[subclassID]
end

-- 0.78.1 (the user, a gun and a quiver of arrows: "..." - 1,600 shot into ordinary bags): the
-- ammo target fits the ammo bag. With a matching bag in a bag slot (a quiver for arrows, an ammo pouch for shot) the
-- target is what fills it (its slots x the stack size); without one, "Without an ammo bag" stacks (default 2), and
-- never more than the ordinary bags hold while 2 slots stay free. The slider stays the upper limit ("Keep at most").
-- entry.limit is that bag limit (a multiple of the stack size, so a full-stacks target never passes it).
-- 0.80.x (in game at Kaja: "Restock 1 item", 1,451 Solid Shot of an 8-slot pouch's 1,600, and nothing bought): the
-- old RL.AmmoLots rounded the lots DOWN to what fit (limit - have) / 200 = 149 / 200 = 0, so the row stayed short
-- while every visit bought nothing. Gone: Merchant.lua buys the exact shortfall (149) like any full-stacks row.
-- Facts: Enum.ItemClass.Quiver 11, ItemQuiverSubclass Quiver 2, Ammopouch 3 (live enums, AmmoUpgrade.lua);
-- C_Container.GetContainerNumSlots / GetContainerNumFreeSlots (free, bagFamily: 0 = takes anything) /
-- GetContainerItemInfo / ContainerIDToInventoryID and C_Item.GetItemMaxStackSizeByID (live namespaces).
local QUIVER_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Quiver or 11
local BAG_FOR = { arrow = 2, bullet = 3 }
local BAG_WORD = { arrow = "quiver", bullet = "ammo pouch" }
local KEEP_FREE = 2 -- ordinary bag slots ammo never takes

local Call = ns.Call

-- Slots of a bag holding the item, from the shared snapshot (UI/Bags.lua, audit 2026-10-08 H3).
local function SlotsHolding(bag, itemID) return ns.Bags.SlotsWith(bag, itemID) end

-- The slot scan is cached (review 0.78.1: it ran on every BAG_UPDATE_DELAYED, looting included): kept until the bags
-- change (BAG_UPDATE_DELAYED, a bag swapped: BAG_CONTAINER_UPDATE / PLAYER_EQUIPMENT_CHANGED) and only while each bag's
-- size, free slots, family and item are what they were - a cheap look per bag instead of every slot.
-- The events are listened to only while the cache holds something (plan 2026-10-12 Task 28): nothing with restock and
-- ammo off.
local spaceCache = {} -- "kind:itemID" -> { sig, out }
local spaceEvents = CreateFrame("Frame")
local function ForgetSpace()
	wipe(spaceCache)
	spaceEvents:UnregisterAllEvents()
end
spaceEvents:SetScript("OnEvent", ForgetSpace)
local function KeepSpace(key, entry)
	if next(spaceCache) == nil then
		for _, event in ipairs({ "BAG_UPDATE_DELAYED", "BAG_CONTAINER_UPDATE", "PLAYER_EQUIPMENT_CHANGED" }) do
			pcall(spaceEvents.RegisterEvent, spaceEvents, event)
		end
	end
	spaceCache[key] = entry
end

-- Where ammo of `kind` (item `itemID`) can go: { bag = the matching ammo bag's itemID, bagSlots, bagRoom = the ammo
-- bag's slots free or holding `itemID` (review 0.78.1: a quiver half full of other arrows has no room for them),
-- bagFree = its free slots, free = free slots of the ordinary bags, used = ordinary bag slots holding `itemID` }.
-- also: other items that count as this ammo (0.97.0: the usable lower tiers, RL.Entries' alts) - their slots are room.
function RL.AmmoSpace(kind, itemID, also)
	local out = { free = 0, used = 0 }
	local C = C_Container
	if not C then return out end
	local ids = { itemID }
	for _, id in ipairs(also or {}) do ids[#ids + 1] = id end
	local function Holding(bag)
		local n = 0
		for _, id in ipairs(ids) do n = n + SlotsHolding(bag, id) end
		return n
	end
	local bags, sig = {}, { tostring(kind), table.concat(ids, ",") }
	for bag = 0, NUM_BAG_SLOTS or 4 do
		local slots = ns.Bags.NumSlots(bag)
		if slots > 0 then
			local classID, subclassID, bagItem
			if bag > 0 then
				local slot = Plain(Call(C.ContainerIDToInventoryID, bag), "number")
				bagItem = slot and Plain(Call(GetInventoryItemID, "player", slot), "number")
				if bagItem then
					local ok, _, _, _, _, _, c, s = pcall(C_Item.GetItemInfoInstant, bagItem)
					if ok then classID, subclassID = Plain(c, "number"), Plain(s, "number") end
				end
			end
			local free, family = ns.Bags.Free(bag)
			bags[#bags + 1] = { bag, slots, free, family, bagItem, classID, subclassID }
			sig[#sig + 1] = ("%d/%d/%d/%d/%s"):format(bag, slots, free, family, tostring(bagItem))
		end
	end
	local key, signature = tostring(kind) .. ":" .. table.concat(ids, ","), table.concat(sig, ";")
	local cached = spaceCache[key]
	if cached and cached.sig == signature then
		for k, v in pairs(cached.out) do out[k] = v end
		return out
	end
	for _, b in ipairs(bags) do
		local bag, slots, free, family, bagItem, classID, subclassID = b[1], b[2], b[3], b[4], b[5], b[6], b[7]
		if classID == QUIVER_CLASS then
			if subclassID == BAG_FOR[kind] and not out.bag then
				out.bag, out.bagSlots, out.bagFree = bagItem, slots, free
				out.bagRoom = math.min(slots, free + Holding(bag))
			end
		elseif family == 0 then
			out.free = out.free + free
			out.used = out.used + Holding(bag)
		end
	end
	local copy = {}
	for k, v in pairs(out) do copy[k] = v end
	KeepSpace(key, { sig = signature, out = copy })
	return out
end

local function StackSize(itemID)
	local size = Plain(Call(C_Item.GetItemMaxStackSizeByID, itemID), "number")
	-- vendor ammo stacks to 200 (Data/Restock.lua: lots of 200); nil before the item is cached
	return (size and size > 1) and size or 200
end

-- Full stacks: an item's stack size (C_Item.GetItemMaxStackSizeByID, else GetItemInfo's 8th value); `fallback` (ammo:
-- 200) or 1 while the item is not cached - 1 rounds nothing.
function RL.MaxStack(itemID, fallback)
	local size = Plain(Call(C_Item.GetItemMaxStackSizeByID, itemID), "number")
	if not (size and size >= 1) and C_Item.GetItemInfo then
		local ok, _, _, _, _, _, _, _, stack = pcall(C_Item.GetItemInfo, itemID)
		if ok then size = Plain(stack, "number") end
	end
	return (size and size >= 1) and size or fallback or 1
end

local function Thousands(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end

-- 0.97.0 (decisions "System"): the ammo target is the matching ammo bag filled to capacity, or without one NO_BAG
-- stacks that leave KEEP_FREE ordinary bag slots free (the "Ammo to keep" and "Without an ammo bag" sliders are gone;
-- a count of the player's own is the Ammo smart row's typed count). Returns the target, the bag limit
-- and the note that says why.
local NO_BAG = 2
function RL.AmmoTarget(kind, best, alts)
	local stack = StackSize(best)
	local space = RL.AmmoSpace(kind, best, alts)
	if space.bag then
		-- Only its free slots and the ones already holding this ammo: other ammo in it (Rough Arrows in the quiver when
		-- Sharp Arrows are the target) takes room.
		local room = space.bagRoom or space.bagSlots
		local limit = room * stack
		local name = RL.ItemName and RL.ItemName(space.bag) or BAG_WORD[kind]
		local note = room < space.bagSlots and ("room in your %s: %s"):format(name, Thousands(limit))
			or ("fits your %s: %s"):format(name, Thousands(limit))
		return limit, limit, note
	end
	local byStacks = NO_BAG * stack
	local byRoom = math.max(0, space.used + space.free - KEEP_FREE) * stack
	local limit = math.min(byStacks, byRoom)
	local note
	if byRoom < byStacks then
		note = limit > 0 and ("no %s, room for %s"):format(BAG_WORD[kind], Thousands(limit)) or ("no %s, bags full"):format(BAG_WORD[kind])
	else
		note = ("no %s: %s"):format(BAG_WORD[kind], Thousands(limit))
	end
	return limit, limit, note
end

-- Hunters only (the ammo row and its purchase): another class with a bow keeps its arrows on its own list. The best
-- vendor tier for the level of the kind the weapon fires; alts: the usable tiers below it, best first (a vendor without
-- the best one sells one of those instead: decisions "Not sold here").
-- 0.98.3: the Ammo smart row; count true fills the bag (RL.AmmoTarget), a number is the player's own target.
local function Ammo(out, level, count, class)
	if count == nil or count == false or class ~= "HUNTER" then return end
	local kind, word = RL.RangedKind()
	local ladder = kind and (DATA.ammo or {})[kind]
	if not ladder then return end
	local best, alts = nil, {}
	for _, tier in ipairs(ladder) do
		if tier[2] <= level then
			if best then table.insert(alts, 1, best) end
			best = tier[1]
		end
	end
	if not best then return end
	local target, limit, note = RL.AmmoTarget(kind, best, alts)
	-- What counts as having it: the best tier and the usable ones below (a vendor without the best sells one of those;
	-- review 0.97.0: counted by the best alone, the same 400 Sharp Arrows were suggested again at every visit).
	local counted = { best }
	for _, id in ipairs(alts) do counted[#counted + 1] = id end
	local own = OwnCount(count)
	out[#out + 1] = { ids = { best }, alts = alts, counted = counted, item = best, target = own or target, limit = limit, note = note,
		fill = target, own = own and true or nil, reason = ("ammo for your %s · %s"):format(word or "weapon", note), kind = "ammo", smart = "ammo" }
end

-- The item of a group the player has most of (the row's name and icon), else the group's first.
local function Shown(ids)
	local best, most = ids[1], 0
	for _, id in ipairs(ids) do
		local count = Count(id)
		if count > most then best, most = id, count end
	end
	return best
end

-- 0.78.1 (the user: "..."): a food
-- or drink row keeps ONE item of its band (entry.keep). The one bought last (RL.Keeps(), per character) while it is of
-- the band, else the band's item carried most (for a hunter with a pet out, what the pet eats first), else none yet:
-- then the next vendor's best item of the band (RL.Candidates) becomes the kept one. 0.97.0 (decisions "System": the
-- kept food no longer blocks): what counts as having it is every item of the band and the food of the bands below (the
-- old food counts until it is gone); a vendor that does not sell the kept item sells its own item of the band instead,
-- which becomes the kept one once bought ("Buy something else below" is gone).
-- Read only unless create (RL.SetKept writes it).
function RL.Keeps(create)
	local db = DB()
	if create then return db and ns.PerCharacter(db, "restockKeep") or {} end
	return Mine(db, "restockKeep")
end

local function Below(lists, band)
	local out = {}
	for _, at in ipairs(DATA.bands or {}) do
		if at < band then for _, id in ipairs(lists[at] or {}) do out[#out + 1] = id end end
	end
	return out
end

local function OneItem(kind, lists, band, target, reason, class)
	local ids = lists[band]
	local member = {}
	for _, id in ipairs(ids) do member[id] = true end
	local keep = RL.Keeps()[kind]
	if not member[keep] then
		keep = nil
		local eats = kind == "food" and RL.PetEats and RL.PetEats(class) or nil
		local bestEats, most = false, 0
		for _, id in ipairs(ids) do
			local count, fed = Count(id), eats and eats(id) or false
			if count > 0 and ((fed and not bestEats) or (fed == bestEats and count > most)) then keep, bestEats, most = id, fed, count end
		end
	end
	local counted = Below(lists, band)
	for index = #ids, 1, -1 do table.insert(counted, 1, ids[index]) end
	return { ids = ids, keep = keep, counted = counted, item = keep or Shown(ids), target = target,
		reason = reason, kind = kind, band = band }
end

-- ids: what a vendor sells for the band (bought); keep: the one item kept; counted: what counts as having it.
-- 0.92.2 (report 20261017-040242, the user at level 4: "..."): nothing below FOOD_FROM; up to SMALL_UNTIL the
-- low count, then a whole stack of 20 (Data/Restock.lua foodCount, drinkCount).
local FOOD_FROM, SMALL_UNTIL, SMALL_COUNT = 8, 19, 10
RL.FOOD_FROM = FOOD_FROM
-- 0.98.3: the Food and Drink smart rows (food, drink: true or the player's count). A count of the player's own buys at
-- any level (the rule's none below FOOD_FROM is the rule's alone).
function RL.FoodRule(kind, level)
	if level < FOOD_FROM then return nil end
	if level <= SMALL_UNTIL then return SMALL_COUNT end
	return kind == "drink" and (DATA.drinkCount or 20) or (DATA.foodCount or 20)
end
local function FoodAndDrink(out, level, class, food, drink)
	local band = RL.Band(level)
	if not band then return end
	local function Add(kind, lists, value)
		if value == nil or value == false or not (lists and lists[band]) then return end
		local own = OwnCount(value)
		local target = own or RL.FoodRule(kind, level)
		if not target then return end
		local entry = OneItem(kind, lists, band, target, ("%s, level %d band"):format(kind, band), class)
		entry.own, entry.smart = own and true or nil, kind
		out[#out + 1] = entry
	end
	Add("food", DATA.food, food)
	if RL.Drinks(class) then Add("drink", DATA.drink, drink) end
end

local function IsAmmo(itemID)
	local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, itemID)
	return ok and Plain(classID, "number") == PROJECTILE
end
RL.IsAmmo = IsAmmo

-- "arrow" / "bullet" for an ammo item (Projectile subclass 2 Arrow, 3 Bullet: rulebook 13, /probe vendor), else nil.
local AMMO_KIND = { [2] = "arrow", [3] = "bullet" }
function RL.AmmoKind(itemID)
	local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemID)
	if not ok or Plain(classID, "number") ~= PROJECTILE then return nil end
	return AMMO_KIND[Plain(subclassID, "number") or -1]
end

-- Ammo the worn ranged weapon cannot shoot (arrows with a gun, shot with a bow or crossbow): the kind it is and the
-- weapon's word. Nil for anything else, and while no bow, crossbow or gun is worn.
function RL.WrongAmmo(itemID)
	local kind = RL.AmmoKind(itemID)
	if not kind then return nil end
	local worn, word = RL.RangedKind()
	if worn and worn ~= kind then return kind, word end
	return nil
end

-- 0.97.0's "Keep this amount" targets (merchant.restockTargets[character], a record): by kind for ammo, food and drink,
-- by item for a reagent. 0.98.3: read only, by the lists of before (RestockLists.lua derives their smart rows' counts
-- from it). (Keep this amount and its RL.SetTarget went in 0.98.8: the drawer's menu was gone since 0.97.2; a count is
-- typed in the restock list window.)
function RL.KeepTargets()
	return Mine(DB(), "restockTargets")
end

-- The active list's smart rows (RestockLists.lua: stored or derived), or none.
local function ActiveSmart()
	local L = ns.RestockLists
	return L and L.Smart and L.Smart() or {}
end

-- Every smart-row entry for this character now, the ones on the player's own list left out (theirs wins).
-- opts (the harness, the restock window): { level, class, smart = a list's smart rows, own = its fixed items } instead
-- of the live ones; keepCovered: the ones a fixed row covers too, marked entry.covered (the window says so).
function RL.Entries(opts)
	opts = opts or {}
	local out = {}
	if not (opts.smart or DB()) then return out end
	local smart = opts.smart or ActiveSmart()
	local level, class = opts.level or Level(), opts.class or Class()
	if smart.reagents ~= nil then Reagents(out, class, smart.reagents, smart.reagentItems) end
	Ammo(out, level, smart.ammo, class)
	FoodAndDrink(out, level, class, smart.food, smart.drink)
	local own = opts.own or OwnList()
	-- Ammo of the worn weapon's kind on the player's own list: the list keeps the quiver, no automatic ammo row beside it.
	-- Ammo of the other kind does not count (0.77.2: Razor Arrow on the list kept a gun's hunter without shot).
	local ownAmmo = false
	for id in pairs(own) do
		if type(id) == "number" and IsAmmo(id) and not RL.WrongAmmo(id) then ownAmmo = true break end
	end
	local kept = {}
	for _, entry in ipairs(out) do
		local mine = entry.kind == "ammo" and ownAmmo
		for _, id in ipairs(entry.ids) do if own[id] then mine = true end end
		if not mine then
			kept[#kept + 1] = entry
		elseif opts.keepCovered then
			entry.covered = true
			kept[#kept + 1] = entry
		end
	end
	return kept
end

-- How many of an entry the bags hold (a food or drink group counts every item of its band and the bands below).
function RL.Have(entry)
	local have = 0
	for _, id in ipairs(entry.counted or entry.ids) do have = have + Count(id) end
	return have
end

-- The vendor ammo tiers below a vendor ammo item, best first (Data/Restock.lua ammo), or nil for anything else.
local function LowerTiers(itemID)
	for _, ladder in pairs(DATA.ammo or {}) do
		for rank, tier in ipairs(ladder) do
			if tier[1] == itemID then
				local out = {}
				for below = rank - 1, 1, -1 do out[#out + 1] = ladder[below][1] end
				return out
			end
		end
	end
	return nil
end

-- What the row counts: the automatic entries and the rows of the player's own list (bought the same way).
function RL.Targets()
	local out = RL.Entries()
	local db = DB()
	if db and db.restock then
		for id, target in pairs(OwnList()) do
			if type(target) == "number" and target > 0 and not RL.WrongAmmo(id) then
				local entry = { ids = { id }, item = id, target = target, reason = "your list", kind = "own" }
				-- Vendor ammo on the list: the vendor tiers below it are its alternatives too (decisions "Not sold here").
				local alts = LowerTiers(id)
				if alts then
					entry.alts, entry.counted = alts, { id }
					for _, alt in ipairs(alts) do entry.counted[#entry.counted + 1] = alt end
				end
				out[#out + 1] = entry
			end
		end
	end
	return out
end

-- How many an entry's purchase would bring (entry.have known): the shortfall to the target.
function RL.ToBuy(entry)
	local need = (entry.target or 0) - (entry.have or RL.Have(entry))
	return need > 0 and need or 0
end

-- 0.97.1 (the user at Kaja with 999 of 1,600 Solid Shot and no drawer: "...", but no reminder for a small shortfall): at an open vendor (atVendor) anything below its
-- target is due and fills to the target (RL.ToBuy); the reminder row, the guide to a vendor and a vendor's "not sold
-- here" rows wait until an entry is below REMIND of its target. 0.97.0 had half for both.
RL.REMIND = 0.8
function RL.Due(entry, have, atVendor)
	local target = tonumber(entry.target) or 0
	have = have or entry.have or RL.Have(entry)
	if target <= 0 then return false end
	if atVendor then return have < target end
	return have < target * RL.REMIND
end

function RL.Short(entries, atVendor)
	local out = {}
	for _, entry in ipairs(entries or RL.Targets()) do
		local have = RL.Have(entry)
		entry.have = have
		if RL.Due(entry, have, atVendor) then out[#out + 1] = entry end
	end
	return out
end

--------------------------------------------------------------------------------
-- The plan's money (decisions "Money"): what restock suggests stays inside half the gold, in this order; what the
-- player adds with + or Fill is limited only by the gold.
--------------------------------------------------------------------------------

-- Ammo is the entry's kind, or an own-list row of ammo the worn weapon fires.
function RL.IsAmmoEntry(entry)
	if entry.kind == "ammo" then return true end
	return entry.kind == "own" and RL.AmmoKind(entry.item) ~= nil
end

-- The order inside the budget: ammo to one stack (1), drink for mana users (2), food (3), the rest of the ammo (4),
-- reagents (5), the player's own list (6). The drawer shows its rows in the same order.
RL.PRIORITY = { drink = 2, food = 3, ammo = 4, reagent = 5, own = 6 }
function RL.Priority(entry)
	if RL.IsAmmoEntry(entry) then return RL.PRIORITY.ammo end
	return RL.PRIORITY[entry.kind] or RL.PRIORITY.own
end

-- A plan row (Merchant.lua): { lot = the vendor's stackCount, price = one lot's, exact = an exact count of a lot item,
-- available = lots in stock (-1: no limit), maxStack, have, want, quantity, cost }.
-- One click of the drawer's arrows: the vendor's lot (200 arrows), else 5 for a stack of 20 or more, else 1.
function RL.Step(row)
	local lot = math.max(1, row.lot or 1)
	if lot > 1 then return lot end
	return (row.maxStack or 1) >= 20 and 5 or 1
end

-- What `quantity` costs: an exact count pays the lot's price shared out, whole lots pay per lot.
function RL.Cost(row, quantity)
	local lot, price = math.max(1, row.lot or 1), row.price or 0
	if quantity <= 0 then return 0 end
	if row.exact then return math.ceil(quantity * price / lot) end
	return math.ceil(quantity / lot) * price
end

-- The most of a row `money` buys, within the vendor's stock: exact counts by the item, else whole lots.
function RL.Affordable(row, money)
	local lot, price = math.max(1, row.lot or 1), row.price or 0
	local most = math.huge
	if price > 0 then
		most = row.exact and math.floor(math.max(0, money) * lot / price) or math.floor(math.max(0, money) / price) * lot
	end
	if type(row.available) == "number" and row.available >= 0 then most = math.min(most, row.available * lot) end
	return most
end

-- The most a row may hold while the other rows stay as they are: the player's gold less theirs (no budget, no floor).
function RL.Most(row, rows, money)
	local others = 0
	for _, other in ipairs(rows) do
		if other ~= row then others = others + (other.cost or 0) end
	end
	return RL.Affordable(row, money - others)
end

-- The plan inside the budget: each row's quantity and cost from its want, by RL.PRIORITY, the first stack of ammo
-- first; a row the budget cut is marked (row.cut: the drawer's red tint). A hunter below one stack of usable ammo may
-- always get that stack, however much it costs of the gold. Returns the budget.
function RL.Allocate(rows, money)
	money = math.max(0, math.floor(tonumber(money) or 0))
	local budget = math.floor(money / 2)
	local left, gold = budget, money
	local function Give(row, amount, free)
		if amount <= 0 then return end
		local wanted = row.quantity + amount
		local most = RL.Affordable(row, row.cost + (free and gold or math.min(left, gold)))
		local quantity = math.min(wanted, most)
		-- why: "budget" (half the gold) or "gold" (all of it, or the stock)
		if quantity < wanted then row.cut = (free or gold <= left) and "gold" or "budget" end
		if quantity <= row.quantity then return end
		local cost = RL.Cost(row, quantity)
		local added = cost - row.cost
		row.quantity, row.cost = quantity, cost
		left, gold = math.max(0, left - added), gold - added
	end
	local first, rest = {}, {}
	for _, row in ipairs(rows) do
		row.quantity, row.cost, row.cut = 0, 0, nil
		local want = math.max(0, row.want or 0)
		if RL.IsAmmoEntry(row.entry) then
			local stack = RL.MaxStack(row.itemID, 200)
			local firstStack = math.min(want, math.max(0, stack - (row.have or 0)))
			first[#first + 1] = { row = row, amount = firstStack, free = (row.have or 0) < stack }
			rest[#rest + 1] = { row = row, amount = want - firstStack, prio = RL.PRIORITY.ammo, n = #rest }
		else
			rest[#rest + 1] = { row = row, amount = want, prio = RL.Priority(row.entry), n = #rest }
		end
	end
	for _, piece in ipairs(first) do Give(piece.row, piece.amount, piece.free) end
	table.sort(rest, function(a, b) if a.prio ~= b.prio then return a.prio < b.prio end return a.n < b.n end)
	for _, piece in ipairs(rest) do Give(piece.row, piece.amount, false) end
	return budget
end

--------------------------------------------------------------------------------
-- Buying (called by Merchant.lua)
--------------------------------------------------------------------------------

-- One BuyMerchantItem per chunk: at most maxStack items a call, in whole lots.
function RL.Chunks(quantity, lot, maxStack)
	lot = math.max(1, math.floor(tonumber(lot) or 1))
	local perCall = math.max(1, math.floor(tonumber(maxStack) or quantity or 1))
	perCall = math.max(lot, perCall - perCall % lot)
	local out, left = {}, quantity or 0
	while left > 0 do
		local chunk = math.min(left, perCall)
		out[#out + 1] = chunk
		left = left - chunk
	end
	return out
end

-- itemID -> the English diet name of a food item (Data/Restock.lua foodDiets, by column).
local DIET = {}
for _, ids in pairs(DATA.food or {}) do
	for column, id in ipairs(ids) do DIET[id] = (DATA.foodDiets or {})[column] end
end

-- A hunter with a pet out: a test of whether the pet eats an item, else nil. C_PetInfo.CanPetEatItem (live dump,
-- Blizzard's own bag filter uses it) is locale-safe; GetPetFoodTypes' names (localized strings) are compared with the
-- English diet names only as a fallback.
local function PetEats(class)
	if (class or Class()) ~= "HUNTER" then return nil end
	local ok, exists = pcall(UnitExists, "pet")
	if not (ok and Plain(exists, "boolean")) then return nil end
	local info = C_PetInfo
	if not info then return nil end
	local names
	if info.GetPetFoodTypes then
		local okTypes, list = pcall(info.GetPetFoodTypes)
		if okTypes and Plain(list, "table") then
			names = {}
			for _, name in ipairs(list) do
				if Plain(name, "string") then names[name] = true end
			end
		end
	end
	return function(itemID)
		if info.CanPetEatItem then
			local okEat, can = pcall(info.CanPetEatItem, itemID)
			if okEat and Plain(can, "boolean") then return true end
		end
		return names ~= nil and DIET[itemID] ~= nil and names[DIET[itemID]] == true
	end
end
RL.PetEats = PetEats

-- The open vendor's indexes that sell an item of the entry, in the order to try: for food, what a hunter's pet out
-- eats first, then the rest in the vendor's order.
function RL.VendorCandidates(entry)
	local member = {}
	for _, id in ipairs(entry.ids or {}) do member[id] = true end
	local eats = entry.kind == "food" and PetEats() or nil
	local first, later = {}, {}
	for index = 1, GetMerchantNumItems() or 0 do
		local id = Plain(GetMerchantItemID(index), "number")
		if id and member[id] then
			if eats and eats(id) then first[#first + 1] = index else later[#later + 1] = index end
		end
	end
	for _, index in ipairs(later) do first[#first + 1] = index end
	return first
end

-- The open vendor's indexes to buy an entry from, and a note when it sells nothing for the entry here. 0.97.0
-- (decisions "Not sold here"): a food or drink row buys its kept item where it is sold, else this vendor's item of
-- the band (RL.VendorCandidates' order: what a hunter's pet eats first); an ammo row its best tier, else the best
-- usable tier of the same kind sold here (entry.alts). Nothing reasonable here: none, and the note.
function RL.Candidates(entry)
	local all = RL.VendorCandidates(entry)
	if entry.keep then
		for _, index in ipairs(all) do
			if Plain(GetMerchantItemID(index), "number") == entry.keep then return { index } end
		end
	end
	if #all > 0 then return all end
	if entry.alts and #entry.alts > 0 then
		for _, alt in ipairs(entry.alts) do
			local found = RL.VendorCandidates({ ids = { alt } })
			if #found > 0 then return found end
		end
	end
	return {}, ("doesn't sell your %s"):format(RL.ShortName(entry))
end

-- A food or drink item bought for a row is the one it keeps from then on.
function RL.SetKept(entry, itemID)
	if (entry.kind == "food" or entry.kind == "drink") and type(itemID) == "number" then RL.Keeps(true)[entry.kind] = itemID end
end

-- Whether a vendor's window is open (the tooltip names the exact item it buys there). Listened to only while the
-- restock list is on or a restock detour is held (plan 2026-10-12 Task 28; RL.VendorListen below).
local vendorOpen = false
local vendorEvents = CreateFrame("Frame")
vendorEvents:SetScript("OnEvent", Guard(function(_, event)
	vendorOpen = event == "MERCHANT_SHOW"
	-- The vendor the arrow led to: does it sell what it was chosen for (RL.CheckRoutedVendor)?
	if vendorOpen then RL.MerchantOpened() else RL.MerchantClosed() end
	-- The restock detour ends with THAT vendor's window (within 40 yards of its place; review 0.77.3: another vendor on
	-- the way must not end it), or any vendor's once nothing is short any more - a moment later: the purchases land first.
	if event == "MERCHANT_CLOSED" and ns.Nav then
		ns.Nav.EndDetourNear("restock", function() return #RL.Short() == 0 end)
	end
	if event == "MERCHANT_CLOSED" then RL.VendorListen() end
end))
local vendorListening = false
function RL.VendorListen()
	local db = DB()
	local opts = ns.Nav and ns.Nav.InDetour and ns.Nav.InDetour()
	local want = (db and db.restock) or (type(opts) == "table" and opts.kind == "restock") or false
	if want == vendorListening then return end
	vendorListening = want and true or false
	vendorEvents:UnregisterAllEvents()
	vendorOpen = false -- turned on at an open vendor: its notes from the next window on
	if not want then return end
	vendorEvents:RegisterEvent("MERCHANT_SHOW")
	vendorEvents:RegisterEvent("MERCHANT_CLOSED")
end

--------------------------------------------------------------------------------
-- Where to buy it: the vendor for the restock detour (Data/POI.lua)
--------------------------------------------------------------------------------

-- What a short entry needs from a vendor: "food", "drink", "arrow" or "bullet" (ammo of that kind); nil when no kind of
-- vendor on the map is known to sell it (reagents, anything else on the player's own list).
local FOOD_CLASS, FOOD_SUBCLASS = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0, 5
function RL.NeedOf(entry)
	if entry.made then return nil end -- made by the character, sold by nobody (Data/Restock.lua made; RL.Made)
	if entry.need then return entry.need end -- "quiver" / "pouch": an ammo bag (AmmoUpgrade.lua)
	if entry.kind == "food" or entry.kind == "drink" then return entry.kind end
	if entry.kind == "reagent" then return "reagent" end -- 0.77.4: reagent vendors (Data/POI.lua reagents)
	local id = entry.item
	local ammo = id and RL.AmmoKind(id)
	if ammo then return ammo end
	if id then
		local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, id)
		if ok and Plain(classID, "number") == FOOD_CLASS and Plain(subclassID, "number") == FOOD_SUBCLASS then return "food" end
	end
	return nil
end

-- What a vendor of the map data covers: innkeepers food and drink, food vendors (the pet food layer: they sell food of
-- the kinds in their note) food, ammunition vendors the kinds in their note ("arrows · bullets · quiver ...").
-- 0.77.4 (the alert rows' guide, RowGuide.lua): "repair" at a repair NPC, "sell" at any vendor of these kinds, "reagent"
-- at a reagent vendor that stocks the entry's item (extra: its item ids).
-- 2026-10-09 (in game, Undercity: "restock Wild Hog Shank" led to Tawny Grisette, a mushroom vendor, again after every
-- visit; her "fungus" note was right, the food layer covered any food): food goes only to a vendor that sells the item
-- - the kept one, else any of the band (RL.Wanted) - by the petfood row's extra, the Data/Restock.lua band food it sells
-- ("4604,4605,...": Wowhead Forever's Sold by, data-sources/build-poi.js); an innkeeper by its own petfood row
-- (innkeepers carry no items on their layer). A diet is not enough: Mirvyna Jinglepocket's "meat" is Roasted Quail only.
local innFood -- innkeeper name -> its petfood row's item ids (built on first use)
local function InnFood(name)
	if not innFood then
		innFood = {}
		for _, row in ipairs(ns.Data and ns.Data.POI and ns.Data.POI.petfood or {}) do innFood[row[1]] = row[8] end
	end
	return innFood[name]
end
local function Stocks(list, ids)
	if type(list) ~= "string" then return false end
	list = "," .. list .. ","
	for _, id in ipairs(ids) do if list:find("," .. tostring(id) .. ",", 1, true) then return true end end
	return false
end

local SELLS_TO = { innkeeper = true, petfood = true, ammo = true, repair = true, general = true, reagents = true }
-- foods: the item ids a food need is for (RL.Wanted); name: the row's NPC (an innkeeper's food).
local function Covers(category, note, need, extra, item, foods, name)
	if need == "sell" then return SELLS_TO[category] == true end
	if need == "repair" then return category == "repair" end
	if need == "reagent" then
		if category ~= "reagents" or type(extra) ~= "string" then return false end
		return item == nil or ("," .. extra .. ","):find("," .. tostring(item) .. ",", 1, true) ~= nil
	end
	if need == "food" and foods and (category == "innkeeper" or category == "petfood") then
		return Stocks(category == "innkeeper" and InnFood(name) or extra, foods)
	end
	if category == "innkeeper" then return need == "food" or need == "drink" end
	if category == "petfood" then return need == "food" end
	if category == "ammo" then
		note = type(note) == "string" and note or ""
		return (need == "arrow" and note:find("arrows", 1, true) ~= nil) or (need == "bullet" and note:find("bullets", 1, true) ~= nil)
			or (need == "quiver" and note:find("quiver", 1, true) ~= nil) or (need == "pouch" and note:find("shot pouch", 1, true) ~= nil)
	end
	return false
end

local VENDOR_KINDS = { "innkeeper", "petfood", "ammo", "repair", "general", "reagents" }
local ROLE = { innkeeper = "Innkeeper", petfood = "Food vendor", ammo = "Ammunition vendor", repair = "Repair",
	general = "General goods", reagents = "Reagent vendor" }
local NEAREST = 8 -- vendors timed by the route planner (the nearest by the straight line first)

--------------------------------------------------------------------------------
-- Learned in the game: "this vendor does not sell item X" (2026-10-09, the Undercity loop). The arrow led to a vendor
-- for an item, its window opened and the item was not on its list at all: the vendor is left out for that item from
-- then on and the arrow goes on to the next one. Account-wide (merchant.notSold, a ns.RECORDS key: vendor name ->
-- itemID -> the client build it was seen on); a new build forgets it (a patch may stock it). A limited item sold out
-- right now stays on the list (numAvailable 0) and is never marked: only an item missing from the list counts.
--------------------------------------------------------------------------------

local function Build()
	local ok, _, build = pcall(GetBuildInfo)
	return ok and type(build) == "string" and build or "?"
end

-- vendor name -> { [itemID] = build }, pruned of other builds (create: made when missing).
local function NotSoldOf(name, create)
	local db = DB()
	if not (db and type(name) == "string") then return nil end
	if type(db.notSold) ~= "table" then
		if not create then return nil end
		db.notSold = {}
	end
	local items = db.notSold[name]
	if type(items) == "table" then
		local build = Build()
		for id, seen in pairs(items) do if seen ~= build then items[id] = nil end end
		if not create and next(items) == nil then db.notSold[name] = nil return nil end
	elseif create then
		items = {}
		db.notSold[name] = items
	else
		return nil
	end
	return items
end
RL.NotSoldOf = NotSoldOf

-- The items a route to a vendor is for: the kept food or drink, else the band's items (any of them serves); ammo,
-- reagents and the own list their item. Nil for what has no item (an ammo bag, repair, selling).
function RL.Wanted(entry)
	if entry.need then return nil end
	if (entry.kind == "food" or entry.kind == "drink") and entry.keep then return { entry.keep } end
	if entry.ids and #entry.ids > 0 then return entry.ids end
	return entry.item and { entry.item } or nil
end

-- Whether the vendor is known not to sell anything the entry is wanted for.
function RL.KnownNotSold(name, entry)
	local wanted = RL.Wanted(entry)
	if not wanted then return false end
	local items = NotSoldOf(name)
	if not items then return false end
	for _, id in ipairs(wanted) do if not items[id] then return false end end
	return true
end

-- The POI rows that could serve the entries, with what each covers: { row, category, covered } (the player's side or
-- neutral, a place, food it stocks, nothing learned against it). best: the most entries one row covers.
local function Rows(entries, needs, side)
	local poi = ns.Data and ns.Data.POI or {}
	local foods = {}
	for i, entry in ipairs(entries) do foods[i] = needs[i] == "food" and RL.Wanted(entry) or nil end
	local best, candidates = 0, {}
	for _, category in ipairs(VENDOR_KINDS) do
		for _, row in ipairs(poi[category] or {}) do
			-- The player's side or neutral only, and only NPCs with a place (review 0.77.4: never the other faction's).
			if (row[2] == "N" or row[2] == side) and type(row[3]) == "number" and type(row[4]) == "number" and type(row[5]) == "number" then
				local covered = {}
				for i, need in ipairs(needs) do
					local entry = entries[i]
					if Covers(category, row[7], need, row[8], entry.item, foods[i], row[1]) and not RL.KnownNotSold(row[1], entry) then
						covered[#covered + 1] = entry
					end
				end
				if #covered > 0 and #covered >= best then
					if #covered > best then best, candidates = #covered, {} end
					candidates[#candidates + 1] = { row = row, category = category, covered = covered }
				end
			end
		end
	end
	return candidates
end

local function Needs(short)
	local needs, entries = {}, {}
	for _, entry in ipairs(short or {}) do
		local need = RL.NeedOf(entry)
		if need then needs[#needs + 1] = need entries[#entries + 1] = entry end
	end
	return needs, entries
end

-- The short entries no vendor on the map is (still) known to sell: "No vendor known for ..." instead of an arrow.
function RL.NoVendor(short, opts)
	local side = opts and opts.side or (ns.MySide and ns.MySide()) or "H"
	local out = {}
	for _, entry in ipairs(short or {}) do
		local needs, entries = Needs({ entry })
		if #needs > 0 and #Rows(entries, needs, side) == 0 then out[#out + 1] = entry end
	end
	return out
end

-- The vendor for these short entries: the one that covers the most of them, nearest by travel time from where you stand;
-- the other faction's never. Returns { name, place, covered = { entry, ... }, seconds } or nil. The time is the route
-- planner's quick estimate (Route.Quick: no search; the tooltip asks on every hover), or with opts.exact its searches
-- for the NEAREST closest by the straight line (the click). opts (the harness): { from = place, side = "H" | "A", exact }.
function RL.Vendor(short, opts)
	opts = opts or {}
	local needs, entries = Needs(short)
	if #needs == 0 then return nil end
	local from = opts.from
	if not from and ns.Nav and ns.Nav.PlayerWorldPosition then
		local c, x, y = ns.Nav.PlayerWorldPosition()
		if c then from = { c = c, wx = x, wy = y } end
	end
	if not from then return nil end
	local side = opts.side or (ns.MySide and ns.MySide()) or "H"
	local candidates = Rows(entries, needs, side)
	if #candidates == 0 or not (ns.Nav and ns.Nav.Nearest) then return nil end
	local nearest = ns.Nav.Nearest(candidates, { from = from, exact = opts.exact, count = NEAREST,
		place = function(cand) local row = cand.row return { c = row[3], wx = row[4], wy = row[5], wz = row[6], title = row[1] } end })[1]
	local chosen = nearest.item
	local chosenTime = nearest.seconds or (nearest.straight < 1e8 and nearest.straight / 7) or math.huge
	local row = chosen.row
	local role = ROLE[chosen.category]
	-- The arrow's pin and tooltip line (Navigation.lua target.note): the restock detour names what it buys there
	-- ("Restock Solid Shot x149 · Ammunition vendor", 0.80.x); the rows' guide keeps "Guide: Repair".
	local note = opts.note and (opts.note .. ": " .. role) or (RL.RowText(chosen.covered) .. " · " .. role)
	return { name = row[1], role = role, covered = chosen.covered, bags = row[8], seconds = chosenTime, category = chosen.category,
		place = { c = row[3], wx = row[4], wy = row[5], wz = row[6], title = row[1], note = note,
			npc = { name = row[1], role = role } } }
end

-- The items a vendor covers, by name, for the tooltip and chat ("Razor Arrow, Food (level 25)").
local function CoveredText(vendor)
	local names = {}
	for _, entry in ipairs(vendor.covered) do names[#names + 1] = (RL.EntryLabel(entry)) end
	return table.concat(names, ", ")
end

-- "Wild Hog Shank, Razor Arrow": the entries' items by name.
local function Names(entries)
	local names = {}
	for _, entry in ipairs(entries) do names[#names + 1] = RL.ShortName(entry) end
	return table.concat(names, ", ")
end

-- The vendor the restock arrow leads to now and the entries it was chosen for (the window check below).
local routed

-- The row's click: the arrow on a detour to that vendor.
function RL.Detour(short, opts)
	opts = opts or {}
	opts.exact = true -- the click: the route planner's own searches
	local vendor = RL.Vendor(short, opts)
	if not vendor then
		local none = RL.NoVendor(short, opts)
		-- (0.99.624: what is made, not bought - "Blinding Powder: Poisons, Fadeleaf 0/2")
		local made = {}
		for _, entry in ipairs(short or {}) do
			local m = RL.Made(entry)
			if m then made[#made + 1] = ("%s: %s%s"):format(RL.ShortName(entry), m.by and (m.by .. ", ") or "", RL.MadeText(entry)) end
		end
		if #made > 0 then ns.Print("restock: " .. table.concat(made, "; ") .. ".") end
		if #none > 0 then
			ns.Print(("restock: No vendor known for %s."):format(Names(none)))
		elseif #made == 0 then
			ns.Print("restock: no vendor on the map is known to sell what is short.")
		end
		return nil
	end
	if not (ns.Nav and ns.Nav.GuideTo(vendor.place, { who = "restock", kind = "restock", name = vendor.name, why = CoveredText(vendor) })) then
		return nil
	end
	routed = { name = vendor.name, place = vendor.place, covered = vendor.covered }
	RL.VendorListen()
	-- However the detour ends (its vendor's window, walking away, the hold's timeout, another target), the vendor
	-- events follow: the arrow's every change asks again (once hooked; RL.VendorListen returns at once when unchanged).
	if not RL.routeHooked and ns.Nav and ns.Nav.OnRouteChange then
		RL.routeHooked = true
		ns.Nav.OnRouteChange(Guard(function() RL.VendorListen() end))
	end
	return vendor
end

-- The window of the vendor the arrow led to: the entries it was chosen for whose items are not on its list at all are
-- learned (NotSoldOf) and the arrow goes on to the next vendor for them; with none left the guide stops with "No vendor
-- known for ...". Run once the list is there (GetMerchantNumItems > 0 and every index has its item: MERCHANT_SHOW, then
-- MERCHANT_UPDATE). Only this vendor: its name (UnitName "npc", plain out of combat: rulebook 13) is the arrow's, or on
-- a client in another language (the map data's names are English) it stands within 15 yards of the arrow's place.
-- Only with the vendor filter on All or the class (GetMerchantFilter; food, drink, ammo and reagents have no class):
-- another filter hides items. Returns true when the list was read (the harness).
local ENGLISH = { enUS = true, enGB = true }
function RL.CheckRoutedVendor()
	local Nav = ns.Nav
	if not (Nav and Nav.InDetour) then return false end
	local opts, place = Nav.InDetour()
	if not (routed and opts and opts.kind == "restock" and place == routed.place) then return false end
	local count = Plain(GetMerchantNumItems(), "number") or 0
	if count == 0 then return false end
	local listed = {}
	for index = 1, count do
		local id = Plain(GetMerchantItemID(index), "number")
		if not id then return false end -- not all there yet
		listed[id] = true
	end
	local npc = Plain(UnitName("npc"), "string")
	local locale = GetLocale and GetLocale() or "enUS"
	local here = npc == routed.name
	if not here and not ENGLISH[locale] and Nav.Measure then
		local yards = Nav.Measure(place)
		here = yards ~= nil and yards <= 15
	end
	if not here then return true end
	local filter = GetMerchantFilter and Plain(GetMerchantFilter(), "number")
	if filter and filter ~= (LE_LOOT_FILTER_ALL or 1) and filter ~= LE_LOOT_FILTER_CLASS then return true end
	local missing = {}
	for _, entry in ipairs(routed.covered or {}) do
		local wanted = RL.Wanted(entry)
		local sells = false
		for _, id in ipairs(wanted or {}) do if listed[id] then sells = true end end
		if wanted and not sells then
			local items = NotSoldOf(routed.name, true)
			local build = Build()
			for _, id in ipairs(wanted) do items[id] = build end
			missing[#missing + 1] = entry
		end
	end
	if #missing == 0 then return true end
	local name = routed.name
	ns.Print(("restock: %s does not sell %s - left out from now on."):format(name, Names(missing)))
	-- What is still short of those: the next vendor, or the end of the guide.
	local still = {}
	for _, entry in ipairs(RL.Short()) do
		if RL.KnownNotSold(name, entry) then still[#still + 1] = entry end
	end
	if #still == 0 then return true end
	routed = nil
	local vendor = RL.Vendor(still, { exact = true })
	if vendor and Nav.GuideTo(vendor.place, { who = "restock", kind = "restock", name = vendor.name, why = CoveredText(vendor) }) then
		routed = { name = vendor.name, place = vendor.place, covered = vendor.covered }
	else
		-- No other vendor (or the arrow is off: GuideTo said so): the guide for them ends here, never back to this one.
		local none = not vendor and RL.NoVendor(still) or {}
		if #none > 0 then ns.Print(("restock: No vendor known for %s."):format(Names(none))) end
		Nav.EndDetour(true)
	end
	return true
end

-- The check waits for the list: MERCHANT_UPDATE while pending, and a last look a moment later.
local pending = false
local listEvents = CreateFrame("Frame")
local function TryCheck()
	if not pending then return end
	if RL.CheckRoutedVendor() then
		pending = false
		listEvents:UnregisterAllEvents()
	end
end
listEvents:SetScript("OnEvent", Guard(TryCheck))
function RL.MerchantOpened()
	pending = routed ~= nil
	if not pending then return end
	listEvents:RegisterEvent("MERCHANT_UPDATE") -- Blizzard's own MerchantFrame (forever branch) listens to it
	TryCheck()
	if pending then C_Timer.After(1, Guard(TryCheck)) C_Timer.After(3, Guard(TryCheck)) end
end
function RL.MerchantClosed()
	pending = false
	listEvents:UnregisterAllEvents()
end

-- At an open vendor: "doesn't sell your Wild Hog Shank" for a due row it has nothing for, else nil (review 0.78.1: never
-- at 20 / 20).
function RL.VendorNote(entry)
	if not (vendorOpen and entry.ids) or entry.made then return nil end -- (made: no vendor is expected to sell it)
	if not RL.Due(entry) then return nil end
	local _, note = RL.Candidates(entry)
	return note
end

-- The item an open vendor buys for a food or drink entry, else nil.
function RL.VendorItem(entry)
	if not vendorOpen or not entry.ids then return nil end
	local index = RL.VendorCandidates(entry)[1]
	return index and Plain(GetMerchantItemID(index), "number") or nil
end

--------------------------------------------------------------------------------
-- The alert row: "Restock N items" while resting (or always), out of combat
--------------------------------------------------------------------------------

local Reminders = ns.Reminders
local hit -- the mouse area over the row's icon: the tooltip

local function Icon(itemID)
	local ok, icon = pcall(C_Item.GetItemIconByID, itemID)
	if ok and (type(icon) == "number" or type(icon) == "string") then return icon end
	return "Interface\\Icons\\INV_Misc_Bag_07"
end

local function ItemName(itemID)
	local ok, name = pcall(C_Item.GetItemNameByID, itemID)
	if ok and Plain(name, "string") then return name end
	if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
	return "item " .. itemID
end
RL.ItemName = ItemName

-- An entry's name in the tooltip and the item of its icon: food and drink by their band ("Food (level 25)": any item
-- of the band counts), the exact item at an open vendor that sells one; anything else by its item.
function RL.EntryLabel(entry)
	if entry.label then return entry.label, entry.item end
	if entry.kind == "food" or entry.kind == "drink" then
		local word = entry.kind == "drink" and "Drink" or (select(2, UnitClass("player")) == "HUNTER" and "Pet food" or "Food")
		if entry.keep then return ("%s: %s"):format(word, ItemName(entry.keep)), entry.keep end
		local id = RL.VendorItem(entry)
		if id then return ItemName(id), id end
		return ("%s (level %d)"):format(word, entry.band or 1), entry.item
	end
	return ItemName(entry.item), entry.item
end

-- 0.80.x (in game: "Restock 1 item" over Kaja said nothing of what): the row, the arrow's pin and its tooltip name the
-- item. One entry: "Restock Solid Shot x149" (RL.ToBuy); several: the first and how many more, "Restock Solid Shot +2
-- more". A food or drink row by its kept item, else by band ("Food (level 25)").
function RL.ShortName(entry)
	if (entry.kind == "food" or entry.kind == "drink") and entry.keep then return ItemName(entry.keep) end
	return (RL.EntryLabel(entry))
end

-- What filling a made entry takes (Data/Restock.lua made: no vendor sells it, the character makes it): { by, item,
-- need, have, casts } - the skill's name, the reagent, how many of it the casts take and the bags hold. Else nil.
function RL.Made(entry)
	local made = entry and entry.made
	if type(made) ~= "table" then return nil end
	local casts = math.ceil(RL.ToBuy(entry) / math.max(1, made.yield or 1))
	return { by = made.by, item = made.item, need = casts * (made.count or 1), have = Count(made.item), casts = casts }
end
-- "Fadeleaf 0/2": a made entry's reagent, held and needed.
function RL.MadeText(entry)
	local made = RL.Made(entry)
	if not made then return nil end
	return ("%s %s/%s"):format(ItemName(made.item), Thousands(made.have), Thousands(made.need))
end

-- 0.99.624: the row names the item alone - "Flash Powder x10", not "Restock Flash Powder x10" (the user, 2026-11-15:
-- "too wordy"; the row's icon and its place in the alert stack say restock). A made entry names what it is made of
-- and how much of that is there: "Blinding Powder x5 · Fadeleaf 0/2" (reports 20261224-014037 / 014051: "...", "you need to correctly suggest this").
function RL.RowText(short)
	local first = short and short[1]
	if not first then return "Restock" end
	local name = RL.ShortName(first)
	if #short > 1 then return ("%s +%d more"):format(name, #short - 1) end
	local n = first.have and RL.ToBuy(first) or 0
	local text = n > 0 and ("%s x%s"):format(name, Thousands(n)) or name
	local made = n > 0 and RL.MadeText(first)
	if made then text = text .. " \194\183 " .. made end
	return text
end

local lastShort = {}

local function ShowTooltip(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText("Restock", NORMAL_FONT_COLOR:GetRGB()) -- (0.99.624: not "at a vendor" - some of it is made)
	local short = Reminders.Forced("restock") and {
		{ item = 3030, have = 312, target = 1000 }, { item = 1708, have = 4, target = 20, kind = "drink", band = 25 },
		{ item = 3771, have = 0, target = 20, kind = "food", band = 25 }, { item = 5140, have = 2, target = 20 },
	} or lastShort
	for _, entry in ipairs(short) do
		local label, iconItem = RL.EntryLabel(entry)
		-- 0.80.x: what a vendor buys for it, as on the row ("x149").
		local toBuy = RL.ToBuy(entry)
		local name = ("|T%s:14:14:0:0|t %s"):format(tostring(Icon(iconItem)), label)
			.. (toBuy > 0 and ("  |cff8a8d91x%s|r"):format(Thousands(toBuy)) or "")
		GameTooltip:AddDoubleLine(name, ("%s / %s"):format(BreakUpLargeNumbers and BreakUpLargeNumbers(entry.have) or entry.have,
			BreakUpLargeNumbers and BreakUpLargeNumbers(entry.target) or entry.target), 1, 1, 1, 1, 1, 1)
		-- 0.78.1: why the ammo target is what it is, and a vendor that does not sell the kept food.
		local note = entry.note or RL.VendorNote(entry)
		if note then GameTooltip:AddLine("    " .. note, DISABLED_FONT_COLOR:GetRGB()) end
		-- 0.99.624: a made entry - the skill that makes it, and its reagent held of needed (white once there is enough)
		local made = RL.Made(entry)
		if made then
			local enough = made.have >= made.need
			local c = enough and HIGHLIGHT_FONT_COLOR or DISABLED_FONT_COLOR
			GameTooltip:AddDoubleLine(("    |T%s:14:14:0:0|t %s"):format(tostring(Icon(made.item)), ItemName(made.item)),
				("%s / %s"):format(Thousands(made.have), Thousands(made.need)), c.r, c.g, c.b, c.r, c.g, c.b)
			if made.by then GameTooltip:AddLine("    " .. made.by, DISABLED_FONT_COLOR:GetRGB()) end
		end
	end
	local listName = ns.RestockLists and ns.RestockLists.Active() or "Default"
	GameTooltip:AddLine(("From your restock list %s (/restock)"):format(listName), DISABLED_FONT_COLOR:GetRGB())
	-- 0.77.2: where to buy it, and the click that guides there.
	local vendor = RL.Vendor(short) -- the sample too: the vendor for its items from where you stand
	local detour = ns.Nav and ns.Nav.InDetour and ns.Nav.InDetour()
	if detour and detour.kind == "restock" then
		GameTooltip:AddLine("The arrow leads to the vendor; right-click it to go back.", GREEN_FONT_COLOR:GetRGB())
	elseif vendor then
		GameTooltip:AddLine(("Click: guide me to %s (%s)"):format(vendor.name, CoveredText(vendor)), GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
	end
	-- 2026-10-09: what no vendor is known to sell (the map data, less what vendors were seen not to sell) - no arrow.
	local none = not Reminders.Forced("restock") and RL.NoVendor(short) or {}
	if #none > 0 then GameTooltip:AddLine(("No vendor known for %s"):format(Names(none)), DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true) end
	GameTooltip:Show()
end
RL.CoveredText = CoveredText

-- The row's mouse area: the icon and the text (the row is a plain frame, nothing protected); click = the detour.
local function EnsureHit()
	local row = ns.AlertStack.Row("restock")
	if not row or hit then return end
	hit = CreateFrame("Button", nil, row)
	hit:SetAllPoints(row)
	hit:RegisterForClicks("LeftButtonUp")
	hit:SetScript("OnEnter", Guard(ShowTooltip))
	hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	-- After the scripts: a SetScript after the hook dropped it (0.77.4, in game: the box stuck beside the row).
	ns.AlertStack.WatchHover(hit, "restock") -- the row's "Hide for now" box shows while the row is pointed at
	hit:SetScript("OnClick", Guard(function(self)
		if Reminders.Forced("restock") then return end -- a sample: nothing to buy
		GameTooltip:Hide()
		RL.Detour(lastShort)
	end))
end

-- On: Always (any time out of combat), or In town (the value "resting") while you rest.
local function ReminderOn()
	local db = DB()
	local mode = db and db.restockReminder
	if not (db and db.restock) or (mode ~= "resting" and mode ~= "always") then return false end
	if mode == "resting" and not IsResting() then return false end
	return true
end

local function UpdateRow()
	if not (ReminderOn() and Reminders.Calm()) then
		wipe(lastShort)
		Reminders.Put("restock", nil)
	else
		lastShort = RL.Short()
		-- Low ammunition and Restock are two things: while the Low ammunition row is on for this character (a hunter
		-- with Quality of life's ammoWarning, Reminders.lua AmmoOwn) it warns for the ammo, and this row leaves ammo
		-- out so the same ammo is not shown twice; else ammo is listed as any other entry.
		if Reminders.AmmoOwn and Reminders.AmmoOwn() then
			for index = #lastShort, 1, -1 do
				if RL.IsAmmoEntry(lastShort[index]) then table.remove(lastShort, index) end
			end
		end
		if #lastShort == 0 then
			Reminders.Put("restock", nil)
		else
			local _, iconItem = RL.EntryLabel(lastShort[1])
			Reminders.Put("restock", { text = RL.RowText(lastShort), color = Reminders.Colors.GOLD, icon = Icon(iconItem or lastShort[1].item) })
		end
	end
	if ns.AlertStack.Get("restock") then EnsureHit() end
end
RL.UpdateRow = UpdateRow

-- Many events in a burst (looting fires several): one pass a moment after the first.
local Queue = ns.Debounce(0.3, Guard(function() UpdateRow() end))

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function() Queue() end))
local EVENTS = { "PLAYER_UPDATE_RESTING", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "SPELLS_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }

-- The row's setting on (0.89.3: Reminders has no module switch any more; the row is switched here alone).
local function RowOn()
	local db = DB()
	return db and db.restock and (db.restockReminder == "resting" or db.restockReminder == "always") and true or false
end

local function Refresh()
	events:UnregisterAllEvents()
	if RowOn() then
		for _, event in ipairs(EVENTS) do events:RegisterEvent(event) end
	end
	RL.VendorListen()
	-- The stack's combat events (Reminders.lua) follow this row and the ammo bag's (AmmoUpgrade.lua) too.
	if Reminders and Reminders.Listen then Reminders.Listen() end
end
RL.Refresh = Refresh

if Reminders and Reminders.Register then
	Reminders.Register({ keys = { "restock" }, update = UpdateRow, refresh = Refresh, on = RowOn })
end

-- For the harness and the self-test.
RL.Hit = function() return hit end
RL.ShowTooltip = ShowTooltip
