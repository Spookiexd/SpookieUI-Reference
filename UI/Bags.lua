-- One shared snapshot of the character's bags (audit 2026-10-08 H3). Before it, five modules read every slot of every
-- bag after each loot (LootFeed, Owned, SmartMacros, Consumables, RestockLevel's ammo space), each with its own
-- C_Container.GetContainerItemInfo per slot: about 400-500 info tables per BAG_UPDATE_DELAYED while farming.
--
-- Now: BAG_UPDATE (its bag id) marks that bag dirty; the next read of the snapshot - by any module, at any time -
-- re-reads only the dirty bags, once. BAG_UPDATE_DELAYED with no BAG_UPDATE before it, BAG_CONTAINER_UPDATE (a bag
-- swapped) and PLAYER_ENTERING_WORLD mark every bag dirty. ITEM_LOCK_CHANGED marks the slot's bag (info.isLocked).
-- The bags are the backpack (0), the four bag slots (1-4) and the reagent bag (5, rulebook "Bags: ... the reagent bag
-- is bag 5"); every reader says whether the reagent bag counts for it ({ reagent = false } leaves it out).
--
-- The info tables are the game's own answers (C_Container.GetContainerItemInfo), kept as they came: readers must not
-- change them. Values may be secret: readers check, as before. A bank bag (6 and up) is read live by Bags.Info.
--
-- API:
--   Bags.Each(fn, opts)       fn(bag, slot, info) for every filled slot, bag 0 first; fn returning true stops the walk
--   Bags.Info(bag, slot)      the slot's info table, or nil
--   Bags.NumSlots(bag)        the bag's size (0 when empty or unreadable)
--   Bags.Count(itemID, opts)  how many of the item the bags hold (plain stack counts)
--   Bags.Counts(opts)         itemID -> count for every item (read only)
--   Bags.Free(bag)            free slots, bag family (0 = takes anything)
--   Bags.FreeTotal(opts)      free slots of the bags that take anything (family 0)
--   Bags.SlotsWith(bag, id)   how many slots of the bag hold the item
--   Bags.MarkAll()            every bag read again on the next look (self-tests and the harness after a stub swap)
--   Bags.OnDelayed(fn)        fn() after each BAG_UPDATE_DELAYED, once the snapshot knows which bags changed (a reader
--                             that reacts at once - LootFeed - listens here, so it never reads before the marks)
--   Bags.alwaysRead           harness only: every look reads every bag again (tests that swap the C_Container stubs
--                             and change their bag tables with no BAG_UPDATE)
--   Bags.version              goes up every time a bag was read again
--   Bags.reads                GetContainerItemInfo calls made so far (the probe and the harness)
-- opts: { reagent = false } leaves the reagent bag out; anything else (nil too) takes it in.

local _, ns = ...

local Bags = {}
ns.Bags = Bags

local issecret = issecretvalue or function() return false end

local REAGENT = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5
local LAST_MAIN = NUM_BAG_SLOTS or 4
Bags.REAGENT, Bags.LAST_MAIN = REAGENT, LAST_MAIN

local Plain = ns.Plain

local slotsOf = {}   -- bag -> number of slots read
local infoOf = {}    -- bag -> { [slot] = info table or false (empty) }
local countsOf = {}  -- bag -> { [itemID] = count }
local freeOf, familyOf = {}, {}
local total, totalMain = {}, {} -- itemID -> count: every bag / bags 0-4
local dirty = {}
local anyDirty = true
local sawUpdate = false -- a BAG_UPDATE since the last BAG_UPDATE_DELAYED

Bags.version = 0
Bags.reads = 0

for bag = 0, REAGENT do
	dirty[bag] = true
	infoOf[bag] = {}
	countsOf[bag] = {}
	slotsOf[bag] = 0
end

local function Tracked(bag) return type(bag) == "number" and not issecret(bag) and bag >= 0 and bag <= REAGENT and infoOf[bag] ~= nil end

local function Add(into, id, n)
	local now = (into[id] or 0) + n
	if now <= 0 then into[id] = nil else into[id] = now end
end

local function ReadBag(bag)
	local counts = countsOf[bag]
	local main = bag <= LAST_MAIN
	for id, n in pairs(counts) do
		Add(total, id, -n)
		if main then Add(totalMain, id, -n) end
		counts[id] = nil
	end
	local C = C_Container
	local ok, slots = pcall(C.GetContainerNumSlots, bag)
	slots = ok and Plain(slots, "number") or 0
	local infos = infoOf[bag]
	for slot = 1, slots do
		Bags.reads = Bags.reads + 1
		local okInfo, info = pcall(C.GetContainerItemInfo, bag, slot)
		if okInfo and type(info) == "table" then
			infos[slot] = info
			local id = Plain(info.itemID, "number")
			if id then counts[id] = (counts[id] or 0) + (Plain(info.stackCount, "number") or 1) end
		else
			infos[slot] = false
		end
	end
	for slot = slots + 1, slotsOf[bag] do infos[slot] = nil end
	slotsOf[bag] = slots
	local okFree, free, family = pcall(C.GetContainerNumFreeSlots, bag)
	freeOf[bag] = okFree and Plain(free, "number") or 0
	familyOf[bag] = okFree and Plain(family, "number") or 0
	for id, n in pairs(counts) do
		Add(total, id, n)
		if main then Add(totalMain, id, n) end
	end
end

function Bags.MarkAll()
	for bag = 0, REAGENT do dirty[bag] = true end
	anyDirty = true
end

-- The dirty bags read again (every reader calls this first: a cheap flag check when nothing changed).
local function Sync()
	if Bags.alwaysRead then Bags.MarkAll() end
	if not anyDirty then return end
	anyDirty = false
	for bag = 0, REAGENT do
		if dirty[bag] then
			dirty[bag] = nil
			ReadBag(bag)
		end
	end
	Bags.version = Bags.version + 1
end
Bags.Sync = Sync



local function Last(opts) return (opts and opts.reagent == false) and LAST_MAIN or REAGENT end

function Bags.Each(fn, opts)
	Sync()
	for bag = 0, Last(opts) do
		local infos = infoOf[bag]
		for slot = 1, slotsOf[bag] do
			local info = infos[slot]
			if info and fn(bag, slot, info) == true then return end
		end
	end
end

function Bags.Info(bag, slot)
	if not Tracked(bag) or type(slot) ~= "number" or issecret(slot) then
		local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
		return ok and type(info) == "table" and info or nil
	end
	Sync()
	return infoOf[bag][slot] or nil
end

function Bags.NumSlots(bag)
	if not Tracked(bag) then return 0 end
	Sync()
	return slotsOf[bag]
end

function Bags.Count(itemID, opts)
	Sync()
	return ((opts and opts.reagent == false) and totalMain or total)[itemID] or 0
end

function Bags.Counts(opts)
	Sync()
	return (opts and opts.reagent == false) and totalMain or total
end

function Bags.Free(bag)
	if not Tracked(bag) then return 0, 0 end
	Sync()
	return freeOf[bag] or 0, familyOf[bag] or 0
end

function Bags.FreeTotal(opts)
	Sync()
	local free = 0
	for bag = 0, Last(opts) do
		if (familyOf[bag] or 0) == 0 then free = free + (freeOf[bag] or 0) end
	end
	return free
end

function Bags.SlotsWith(bag, itemID)
	if not Tracked(bag) then return 0 end
	Sync()
	local n, infos = 0, infoOf[bag]
	for slot = 1, slotsOf[bag] do
		local info = infos[slot]
		if info and Plain(info.itemID, "number") == itemID then n = n + 1 end
	end
	return n
end

local listeners = {}
function Bags.OnDelayed(fn) listeners[#listeners + 1] = fn end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", ns.Guard("bag snapshot")(function(_, event, bag, slot)
	if event == "BAG_UPDATE" then
		sawUpdate = true
		if type(bag) ~= "number" or issecret(bag) then Bags.MarkAll()
		elseif Tracked(bag) then dirty[bag] = true anyDirty = true end
	elseif event == "BAG_UPDATE_DELAYED" then
		-- A batch nobody named a bag for (it happens, and the harness fires it alone after changing the bags): all.
		if not sawUpdate then Bags.MarkAll() end
		sawUpdate = false
		for i = 1, #listeners do listeners[i]() end
	elseif event == "ITEM_LOCK_CHANGED" then
		if slot ~= nil and Tracked(bag) then dirty[bag] = true anyDirty = true end
	else -- BAG_CONTAINER_UPDATE, PLAYER_ENTERING_WORLD
		Bags.MarkAll()
	end
end))
for _, event in ipairs({ "BAG_UPDATE", "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "BAG_CONTAINER_UPDATE", "PLAYER_ENTERING_WORLD" }) do
	pcall(events.RegisterEvent, events, event)
end
