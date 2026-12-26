-- Quality of life > Merchant: what happens by itself when a vendor's window opens (ideas round 1, 2026-09-28).
--   * sell junk: every gray (Poor) item with a sell price, with a chat line of what it fetched
--   * repair: everything, from your own gold (moved here from Quality of life 0.22; its saved switch comes along once)
--   * restock: the active one of the character's restock lists (RestockLists.lua) - items and counts (reagents, ammo,
--     food, poisons) and the smart rows that pick their item by class and level (RestockLevel.lua). Alt-click an item
--     in the vendor's window for Add to restock (how many to keep; on the list already: change or remove it).
--   * 0.80.x: Ammo into the pouch (AmmoTidy.lua, option ammoTidy on this page) and scrap (Scrap.lua: sold after the
--     junk; its list is the overlay's second frame)
-- 0.97.0, the restock drawer (docs/specs/2026-10-21-restock-drawer-decisions.md; RestockDrawer.lua): nothing is ever
-- bought before the player presses Buy. A visit goes: sell junk (and scrap) -> wait for the money (PLAYER_MONEY, or
-- about a second without it) -> repair -> plan with the real gold (Plan: the rows due at this vendor, a reasonable
-- alternative in place of an item it does not sell, a greyed row where it has none; RestockLevel.Allocate keeps the
-- plan inside half the gold, by priority) -> the drawer slides out when there is something to buy. Not now closes it
-- until the next MERCHANT_SHOW. Never in combat: the drawer waits for the fight to end while the window stays open,
-- and Buy refuses in a fight.
-- Holding Shift as the window opens (or within a second before) leaves that visit to the player, as the quest
-- automation does.
-- 0.98.0, restock lists (RestockLists.lua): the restock list is the active one of the character's named lists, chosen
-- in the Restock lists window (its button at the top of the vendor's window) or on the list page here.
-- 0.98.3, restock v2 (docs/specs/2026-10-21-restock-v2.md): everything restock buys is a row of the active list - the
-- Restock by level switches became its smart rows (split restockRulesInList below); the list window is a window of its
-- own (the Merchant page's Open, /restock), and the page's own restock list overlay is gone (the scrap list stays). A
-- row the drawer's X left out this visit stays out of the plan (RestockDrawer.Dropped) until the vendor window closes.
--
-- Facts from Blizzard's source for this client (Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua, .xml) and the live
-- dump (references/live/idle):
--   * C_MerchantFrame.SellAllJunkItems, GetNumJunkItems and IsSellAllJunkEnabled exist (namespaces.txt). Blizzard's
--     own "Sell All Junk Items" button calls SellAllJunkItems() after a popup; the API itself takes no arguments and
--     has no restriction flags in MerchantFrameDocumentation.lua. Whether this server sells through it is checked
--     a second later: whatever junk is still in the bags then is sold one slot at a time (C_Container.UseContainerItem).
--   * The item buttons' OnClick (MerchantFrame.xml:46) calls the global MerchantItemButton_OnModifiedClick(self, button)
--     for any modified click, so hooksecurefunc on that global sees an Alt-click without touching the button. Alt
--     has no binding there by default (CHATLINK and SPLITSTACK are Shift, DRESSUP is Ctrl).
--   * Buying: MerchantItemButton_BuyMultipleStacks counts in items, not lots: GetMerchantItemMaxStack(i) is the most
--     one BuyMerchantItem(i, quantity) takes, C_MerchantFrame.GetItemInfo(i).price is the price of one lot of
--     stackCount items. numAvailable -1 is unlimited. Items with an extended cost (tokens, items) are left alone.
--   * MERCHANT_ITEMS_PER_PAGE is 10, but GetMerchantNumItems() and the index functions cover every page.
--   * UnitName("npc") answers while a merchant window is open, plain out of combat (rulebook 13): the vendor a
--     "lot only" record is kept for.

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "merchant"
local db

local Guard = ns.Guard("merchant")
local Plain = ns.Plain

local STEP = 0.2 -- seconds between two sales or purchases: the server drops a burst
local POOR = Enum and Enum.ItemQuality and Enum.ItemQuality.Poor or 0
local LAST_BAG = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
-- The wait for the sales' money: looked at every SETTLE_POLL s; done SETTLE_QUIET s after the last sale without a
-- PLAYER_MONEY, at once with one; never longer than SETTLE_MOST s.
local SETTLE_POLL, SETTLE_QUIET, SETTLE_MOST = 0.25, 1, 10

local merchantOpen = false
local visit = 0 -- counts vendor windows: a queued step from an earlier visit does nothing
local lastShift = 0

-- This character's restock list: itemID -> the count to keep. Read only (0.98.8, audit: a look - an item's tooltip at
-- a vendor - laid an empty record); it is written through RestockLists.lua (L.Add, L.SetCount, L.Remove).
local function List()
	return ns.RestockLists and ns.RestockLists.Items() or {}
end

-- 0.98.0: the list above is the active one of the character's named restock lists (RestockLists.lua): its name.
local function ActiveName() return ns.RestockLists and ns.RestockLists.Active() or "Default" end

local function StackSize(itemID)
	local size = C_Item.GetItemMaxStackSizeByID and C_Item.GetItemMaxStackSizeByID(itemID)
	if type(size) ~= "number" or size < 1 then size = select(8, C_Item.GetItemInfo(itemID)) end
	return (type(size) == "number" and size >= 1) and size or 1
end

local function ItemName(itemID)
	local name = C_Item.GetItemNameByID(itemID)
	if not name then
		C_Item.RequestLoadItemDataByID(itemID)
		return "item " .. itemID
	end
	return name
end

local function RefreshPanel()
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
end

local function GoldNow() return Plain(GetMoney(), "number") or 0 end
local function Count(itemID) return Plain(C_Item.GetItemCount(itemID), "number") or 0 end
local function InCombat() return InCombatLockdown() or Plain(UnitAffectingCombat("player"), "boolean") == true end

--------------------------------------------------------------------------------
-- One step at a time
--------------------------------------------------------------------------------

local queue = {}
local running = false

local function RunNext()
	local step = table.remove(queue, 1)
	if not step then running = false return end
	if step.visit == visit and merchantOpen then step.fn() end
	C_Timer.After(STEP, Guard(RunNext))
end

local function Queue(fn)
	queue[#queue + 1] = { visit = visit, fn = fn }
	if not running then
		running = true
		C_Timer.After(0, Guard(RunNext))
	end
end

-- Scrap.lua waits while this queue runs (junk sold one by one, purchases): never two sales in one step.
function ns.MerchantBusy() return running end

--------------------------------------------------------------------------------
-- Sell junk
--------------------------------------------------------------------------------

-- Every gray item in the bags that sells for something: { bag, slot, itemID, value }, their total, and how many grays
-- were held back because a quest in your log wants them (2026-11-06, the user: "..." - then the
-- game's sell-all, which would take them too, is not used).
local function JunkInBags()
	local items, total, held = {}, 0, 0
	local QI = ns.QuestItems
	local wanted = QI and QI.Wanted and QI.Wanted() or nil
	for bag = 0, LAST_BAG do
		local slots = C_Container.GetContainerNumSlots(bag)
		for slot = 1, type(slots) == "number" and slots or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.quality == POOR and not info.hasNoValue then
				local name, _, _, _, _, _, _, _, _, _, sellPrice = C_Item.GetItemInfo(info.itemID)
				local price = sellPrice or 0
				if wanted and QI.WantedItem(wanted, info.itemID, Plain(name, "string")) then
					held = held + 1
				elseif price > 0 then
					local value = price * (info.stackCount or 1)
					items[#items + 1] = { bag = bag, slot = slot, itemID = info.itemID, value = value }
					total = total + value
				end
			end
		end
	end
	return items, total, held
end

local function SoldReceipt(count, value)
	if count <= 0 then return end
	ns.Print(("sold %d junk item%s for %s."):format(count, count == 1 and "" or "s", GetMoneyString(value)))
end

-- The slow way: one slot per step, each checked again first (the bags may have moved since the scan).
local function SellEach(items, count, value)
	for index, item in ipairs(items) do
		Queue(function()
			local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
			if info and info.itemID == item.itemID and info.quality == POOR and not info.hasNoValue and not info.isLocked then
				C_Container.UseContainerItem(item.bag, item.slot)
				count, value = count + 1, value + item.value
			end
			if index == #items then SoldReceipt(count, value) end
		end)
	end
end

local junkPending = false -- the second look at the junk, a second after SellAllJunkItems, is still to come

-- Returns what the junk should fetch (0: nothing to sell).
local function SellJunk()
	local items, total, held = JunkInBags()
	if #items == 0 then return 0 end
	if held > 0 then SellEach(items, 0, 0) return total end -- the game's sell-all would take the quest's grays too
	local api = C_MerchantFrame and C_MerchantFrame.SellAllJunkItems
	local enabled = not (C_MerchantFrame and C_MerchantFrame.IsSellAllJunkEnabled) or C_MerchantFrame.IsSellAllJunkEnabled()
	if not (api and enabled and pcall(api)) then SellEach(items, 0, 0) return total end
	local thisVisit = visit
	junkPending = true
	C_Timer.After(1, Guard(function()
		junkPending = false
		local left, leftValue = JunkInBags()
		local count, value = #items - #left, total - leftValue
		if #left == 0 or thisVisit ~= visit or not merchantOpen then SoldReceipt(count, value) return end
		SellEach(left, math.max(0, count), math.max(0, value)) -- what the game kept, sold one by one
	end))
	return total
end

--------------------------------------------------------------------------------
-- Repair
--------------------------------------------------------------------------------

-- The repair's cost until the gold shows it (RepairAllItems is answered later): { last = the gold seen, cost, at }. A
-- PLAYER_MONEY that lowers the gold is the repair landing; after REPAIR_WAIT s it counts as landed anyway.
local repairWait
local REPAIR_WAIT = 3
local events -- below

-- Returns what the repair cost (0 when nothing was done; nil when `early` and the gold does not cover it yet: it waits
-- for the sales' money).
local function Repair(early)
	if not CanMerchantRepair() then return 0 end
	local cost, canRepair = GetRepairAllCost()
	if not canRepair or not cost or cost <= 0 then return 0 end
	local money = GoldNow()
	if money < cost and early then return nil end
	if money < cost then
		ns.Print("not enough gold to repair everything (" .. GetMoneyString(cost) .. ").")
		return 0
	end
	RepairAllItems()
	repairWait = { last = money, cost = cost, at = GetTime() }
	if C_EventUtils.IsEventValid("PLAYER_MONEY") then events:RegisterEvent("PLAYER_MONEY") end
	ns.Print("repaired for " .. GetMoneyString(cost) .. ".")
	return cost
end

-- The gold the plan may use: what you have, less a repair the gold does not show yet.
local function Spendable()
	local money = GoldNow()
	if repairWait and GetTime() - repairWait.at > REPAIR_WAIT then repairWait = nil end
	if repairWait then return math.max(0, money - repairWait.cost) end
	return money
end

--------------------------------------------------------------------------------
-- Restock: buying
--------------------------------------------------------------------------------

-- Items sold by the lot (arrows and shot: 200 a lot). Blizzard's own window only offers whole lots
-- (StackSplitFrame minSplit = stackCount, MerchantFrame.lua:737), but BuyMerchantItem counts in items and the price
-- per item is price / stackCount (MerchantItemButton_BuyMultipleStacks). So the exact count is asked first (the
-- user, 2026-10-04: "it buys up to 199 arrows extra - buy just what fills the last stack").
-- "Lot only" (0.97.0, decisions "System"): a vendor that sells an item in whole lots only is learned per vendor and
-- item after two empty attempts at an exact count with room in the bags, kept account-wide in
-- merchant.lotOnly[vendor name][itemID] = the client build (a record; a new build forgets it, like RestockLevel's
-- notSold). Before 0.97.0 one empty attempt marked the item for every vendor: those marks are dropped.
local LOT_CHECK = 1.5 -- seconds before an exact count that never arrived is an empty attempt

local function Build()
	local ok, _, build = pcall(GetBuildInfo)
	return ok and type(build) == "string" and build or "?"
end

local function VendorName() return Plain(UnitName("npc"), "string") end

-- This vendor's lot-only items, { [itemID] = build }, the other builds' left out (create: made when missing).
local function LotOnlyItems(create)
	local name = VendorName()
	if not (db and name) then return nil end
	if type(db.lotOnly) ~= "table" then
		if not create then return nil end
		db.lotOnly = {}
	end
	for key, value in pairs(db.lotOnly) do
		if type(value) ~= "table" then db.lotOnly[key] = nil end -- a mark from before 0.97.0
	end
	local items = db.lotOnly[name]
	if type(items) ~= "table" then
		if not create then return nil end
		items = {}
		db.lotOnly[name] = items
	end
	local build = Build()
	for id, seen in pairs(items) do
		if seen ~= build then items[id] = nil end
	end
	return items
end

local function IsLotOnly(itemID)
	local items = LotOnlyItems(false)
	return items ~= nil and items[itemID] ~= nil
end

-- Room for more of an item: a free slot of an ordinary bag, or for ammo of the matching quiver or pouch.
local function HasRoom(itemID)
	local rl = ns.RestockLevel
	local kind = rl and rl.AmmoKind(itemID)
	if kind then
		local space = rl.AmmoSpace(kind, itemID)
		return (space.free or 0) > 0 or (space.bagFree or 0) > 0
	end
	return (ns.Bags.FreeTotal() or 0) > 0
end

-- Whole lots: one BuyMerchantItem per chunk (RestockLevel.Chunks), each at most GetMerchantItemMaxStack.
local function BuyLots(index, itemID, quantity, lot)
	local chunks = ns.RestockLevel.Chunks(quantity, lot, GetMerchantItemMaxStack(index) or quantity)
	for _, chunk in ipairs(chunks) do
		Queue(function()
			-- Never in a fight; the page may have changed under us (a vendor with limited stock): same item or nothing.
			if InCombat() or GetMerchantItemID(index) ~= itemID then return end
			BuyMerchantItem(index, chunk)
		end)
	end
end

-- An exact count of a lot item: its whole lots are whole lots at any vendor; only the part past them (1,149 arrows:
-- 149) is at stake. That part is bought first and watched: nothing arrived LOT_CHECK s later, with room in the bags,
-- is an empty attempt. The first empty attempt tries once more; the second marks the vendor lot-only for the item and
-- that part becomes one whole lot - part of the purchase the player confirmed. The whole lots follow the answer, so
-- their arrival never reads as the part's (each call at most GetMerchantItemMaxStack: review 0.66.1). origin: the count
-- before the first attempt (the first one landing late after all ends the second).
local function BuyExact(index, itemID, quantity, link, lot, attempt, origin)
	local part = quantity % lot
	local whole = quantity - part
	if part == 0 then BuyLots(index, itemID, whole, lot) return end
	attempt = attempt or 1
	local thisVisit = visit
	local function Rest(extraLots)
		if whole + extraLots * lot > 0 then BuyLots(index, itemID, whole + extraLots * lot, lot) end
	end
	Queue(function()
		if InCombat() or GetMerchantItemID(index) ~= itemID then return end
		local before = Count(itemID)
		origin = origin or before
		if before > origin then Rest(0) return end
		BuyMerchantItem(index, part)
		C_Timer.After(LOT_CHECK, Guard(function()
			if not merchantOpen or thisVisit ~= visit then return end
			if Count(itemID) > before then Rest(0) return end
			if not HasRoom(itemID) then
				ns.Print(("restock: no room in your bags for %s."):format(link))
				return
			end
			if attempt == 1 then BuyExact(index, itemID, quantity, link, lot, 2, origin) return end
			local items = LotOnlyItems(true)
			if items then items[itemID] = Build() end
			ns.Print(("%s is sold by the lot only here: buying whole stacks instead."):format(link))
			Rest(1)
		end))
	end)
end

--------------------------------------------------------------------------------
-- Restock: the plan
--------------------------------------------------------------------------------

-- The drawer's order: ammo first, then RestockLevel.PRIORITY; a greyed row (not sold here) after every row to buy.
local MAX_ROWS = 6 -- the drawer beside the vendor's window (the spec: more would scroll)
local function SortKey(row)
	local rl = ns.RestockLevel
	return (row.notHere and 10 or 0) + (rl.IsAmmoEntry(row.entry) and 1 or rl.Priority(row.entry))
end

-- One row of the plan for `entry`, bought from merchant item `index`; nil when gold cannot buy that item.
-- want: what fills the entry to its target (whole lots, rounded up, where the vendor sells whole lots only).
local function PlanRow(entry, index)
	local info = C_MerchantFrame.GetItemInfo(index)
	if not info or info.hasExtendedCost or info.isPurchasable == false then return nil end
	local itemID = GetMerchantItemID(index)
	if not itemID then return nil end
	local lot = math.max(1, info.stackCount or 1)
	local limited = type(info.numAvailable) == "number" and info.numAvailable >= 0
	-- An exact count of a lot item, unless the vendor is known to sell it by the lot or has limited stock of it.
	local exact = lot > 1 and not limited and not IsLotOnly(itemID)
	local need = math.max(0, (entry.target or 0) - (entry.have or 0))
	local want = (lot > 1 and not exact) and math.ceil(need / lot) * lot or need
	if limited then want = math.min(want, info.numAvailable * lot) end
	return { entry = entry, index = index, itemID = itemID, link = GetMerchantItemLink(index) or ItemName(itemID),
		name = Plain(info.name, "string") or ItemName(itemID),
		icon = info.texture, lot = lot, price = info.price or 0, exact = exact, maxStack = GetMerchantItemMaxStack(index),
		available = info.numAvailable, have = entry.have or 0, target = entry.target or 0, want = want, quantity = 0, cost = 0 }
end

-- The plan at this vendor for `money`: { rows, money, budget, buyable }. A row is due (RestockLevel.Due at a vendor:
-- below its target), sold here or by a reasonable alternative (RestockLevel.Candidates), else greyed (notHere) once it
-- is below the reminder's line. force: an item just put on the list (Alt-click), planned whatever it holds.
local function Plan(money, force)
	local rl = ns.RestockLevel
	local RD = ns.RestockDrawer
	local plan = { rows = {}, money = money }
	if not rl then return plan end
	for _, entry in ipairs(rl.Targets()) do
		entry.have = rl.Have(entry)
		local forced = force ~= nil and entry.kind == "own" and entry.item == force and entry.have < (entry.target or 0)
		if rl.Due(entry, entry.have, true) or forced then
			local row
			for _, index in ipairs((rl.Candidates(entry))) do
				row = PlanRow(entry, index)
				if row then break end
			end
			-- left out of this visit by the drawer's X (0.98.3); an item just put on the list comes back
			if row and not forced and RD and RD.Dropped and RD.Dropped(row.itemID) then row = false end
			-- Not sold here: a greyed Guide me row only once it is really short (the reminder's line), not for 19 of 20.
			-- (0.99.624: never for what the character makes - Blinding Powder at a reagent vendor: no vendor has it,
			-- and its Guide me led to "No vendor known"; Data/Restock.lua made)
			if row == nil and not entry.made and (forced or rl.Due(entry, entry.have)) then
				local item = entry.keep or entry.item
				row = { entry = entry, notHere = true, itemID = item, link = ItemName(item), name = ItemName(item), icon = C_Item.GetItemIconByID(item),
					have = entry.have, target = entry.target or 0, want = 0, quantity = 0, cost = 0 }
			end
			if row and not (row.notHere and RD and RD.Dropped and RD.Dropped(row.itemID)) then plan.rows[#plan.rows + 1] = row end
		end
	end
	for index, row in ipairs(plan.rows) do row.order = index end
	table.sort(plan.rows, function(a, b)
		local ka, kb = SortKey(a), SortKey(b)
		if ka ~= kb then return ka < kb end
		return a.order < b.order
	end)
	-- More rows than fit beside the vendor's window (MAX_ROWS): the greyed ones go first, then the last (the player's
	-- own list comes last) - before the budget, so none of it goes to a row that is not shown.
	while #plan.rows > MAX_ROWS do
		local drop = #plan.rows
		for index = #plan.rows, 1, -1 do
			if plan.rows[index].notHere then drop = index break end
		end
		table.remove(plan.rows, drop)
	end
	local buy = {}
	for _, row in ipairs(plan.rows) do
		if not row.notHere then buy[#buy + 1] = row end
	end
	plan.budget = rl.Allocate(buy, money)
	-- Something to buy: a row the gold can pay at least one item of.
	for _, row in ipairs(buy) do
		if row.want > 0 and rl.Affordable(row, money) > 0 then plan.buyable = true end
	end
	return plan
end

--------------------------------------------------------------------------------
-- Restock: the drawer's actions (RestockDrawer.lua calls them)
--------------------------------------------------------------------------------

events = CreateFrame("Frame")
local pendingPlan -- the drawer waits for the fight to end (never opened in combat)
local sales = { junk = 0, repair = 0 } -- this visit's, for the Total's tooltip
local Actions = {}

-- Plans with the gold there is and shows it; force: the item an Alt-click just put on the list. The drawer hangs on
-- Blizzard's MerchantFrame, which the player interaction manager shows (Blizzard_UIPanels_Game/Mainline/
-- MerchantFrame.lua RegisterPlayerInteraction, not MERCHANT_SHOW): not shown yet, the drawer is asked again a little
-- later, a few times (tries).
local SHOW_RETRY, SHOW_TRIES = 0.1, 10
local function OpenRestock(force, tries)
	local RD = ns.RestockDrawer
	if not (RD and db and db.restock and merchantOpen) then return end
	local plan = Plan(Spendable(), force)
	plan.junk, plan.repair = sales.junk, sales.repair
	if not plan.buyable then
		if RD.Shown() or (RD.Parked and RD.Parked()) then RD.Close() end
		return
	end
	if InCombat() then
		pendingPlan = true
		if C_EventUtils.IsEventValid("PLAYER_REGEN_ENABLED") then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
		return
	end
	if RD.Show(plan, Actions) or (tries or 0) >= SHOW_TRIES then return end
	local thisVisit = visit
	C_Timer.After(SHOW_RETRY, Guard(function()
		if thisVisit == visit then OpenRestock(force, (tries or 0) + 1) end
	end))
end

-- Buy: the rows as the drawer shows them (each one's count after the arrows and the menu). A row whose vendor place no
-- longer holds its item is skipped. False when nothing may be bought now (a fight).
function Actions.Buy(plan)
	if not merchantOpen then return false end
	if InCombat() then
		ns.Print("restock: not in a fight - press Buy again after it.")
		return false
	end
	local rl = ns.RestockLevel
	local bought, spent = {}, 0
	for _, row in ipairs(plan.rows) do
		if not row.notHere and (row.quantity or 0) > 0 and GetMerchantItemID(row.index) == row.itemID then
			if row.exact then BuyExact(row.index, row.itemID, row.quantity, row.link, row.lot)
			else BuyLots(row.index, row.itemID, row.quantity, row.lot) end
			-- the food or drink bought is the one the row keeps from now on
			if row.entry and rl and rl.SetKept then rl.SetKept(row.entry, row.itemID) end
			bought[#bought + 1] = row.quantity .. " " .. row.link
			spent = spent + (row.cost or 0)
		end
	end
	if #bought > 0 then
		local receipt = ("bought %s for %s."):format(table.concat(bought, ", "), GetMoneyString(spent))
		Queue(function() ns.Print(receipt) end)
	end
	return true
end

-- Guide me (a greyed row): the arrow to the nearest vendor that sells it.
function Actions.Guide(row)
	if ns.RestockLevel and ns.RestockLevel.Detour then ns.RestockLevel.Detour({ row.entry }) end
end

-- The gold a row's + and Fill may use.
function Actions.Gold() return Spendable() end

--------------------------------------------------------------------------------
-- The vendor's window
--------------------------------------------------------------------------------

-- Every ammo this vendor sells: the price of one purchase (its lot), kept in ammoPrices by item (account-wide, a record
-- like the restock list), so the low ammo reminder knows whether you can buy more (Modules/QoL/Reminders.lua AmmoDue).
local function RememberAmmoPrices()
	local rl = ns.RestockLevel
	if not (rl and rl.IsAmmo) then return end
	for index = 1, GetMerchantNumItems() or 0 do
		local itemID = GetMerchantItemID(index)
		if itemID and rl.IsAmmo(itemID) then
			local info = C_MerchantFrame.GetItemInfo(index)
			if info and type(info.price) == "number" and info.price > 0 then
				db.ammoPrices = db.ammoPrices or {}
				db.ammoPrices[itemID] = info.price
			end
		end
	end
end

-- The price of one purchase of an ammo item seen at a vendor, or nil.
function ns.AmmoPrice(itemID)
	return db and db.ammoPrices and itemID and db.ammoPrices[itemID] or nil
end

-- After the sales: repair, then the plan with the real gold.
local function AfterSales(thisVisit, startMoney)
	if thisVisit ~= visit or not merchantOpen then return end
	-- what the sales brought: the gold the plan may use, a repair already paid added back
	sales.junk = math.max(0, Spendable() + (sales.repaired and sales.repair or 0) - startMoney)
	if db.autoRepair and not sales.repaired then sales.repair = Guard(Repair)() or 0 end
	if db.restock then Guard(OpenRestock)() end
end

-- The wait for the sales' money (decisions "System": the plan never runs on the gold from before the junk was sold).
local settle -- { visit, start, startMoney, quiet = since nothing sells, money = a PLAYER_MONEY since then }
local function Settle()
	local s = settle
	if not s or s.visit ~= visit or not merchantOpen then settle = nil return end
	local now = GetTime()
	-- Selling one by one (the queue, the scrap) brings more money: a PLAYER_MONEY before it ends is not the last. The
	-- junk's own check a second after SellAllJunkItems waits too, but keeps the money already seen.
	local oneByOne = running or (s.scrap and ns.Scrap and ns.Scrap.Busy and ns.Scrap.Busy()) or false
	local selling = oneByOne or junkPending
	if oneByOne then s.money = false end
	if selling then s.quiet = nil else s.quiet = s.quiet or now end
	local done = not selling and (s.money or now - s.quiet >= SETTLE_QUIET)
	if not done and now - s.start < SETTLE_MOST then
		C_Timer.After(SETTLE_POLL, Guard(Settle))
		return
	end
	settle = nil
	if not repairWait then events:UnregisterEvent("PLAYER_MONEY") end
	AfterSales(s.visit, s.startMoney)
end

local function OnMerchantShow()
	merchantOpen = true
	visit = visit + 1
	pendingPlan, settle, repairWait, junkPending = nil, nil, nil, false
	sales.junk, sales.repair, sales.repaired = 0, 0, false
	-- The Restock lists button at the top of the vendor's window (RestockLists.lua), also on a visit Shift leaves to you.
	if db.restock and ns.RestockLists then Guard(ns.RestockLists.Attach)() end
	Guard(RememberAmmoPrices)()
	-- The list's ammo follows the worn weapon and the level (AmmoUpgrade.lua) before anything is planned.
	if ns.AmmoUpgrade and ns.AmmoUpgrade.AutoSwap then Guard(ns.AmmoUpgrade.AutoSwap)() end
	if IsShiftKeyDown() or GetTime() - lastShift < 1 then return end -- this visit is the player's
	local startMoney = GoldNow()
	-- Each part on its own: one that fails (reported once) does not keep the others from running.
	local junk = db.sellJunk and Guard(SellJunk)() or 0
	local scrap = db.sellScrap and ns.Scrap and ns.Scrap.InBags and #(Guard(ns.Scrap.InBags)() or {}) > 0 or false
	-- Scrap after the junk (its own pass a second later checks what the junk sale left), six a second (Scrap.lua).
	if db.sellScrap and ns.Scrap then Guard(ns.Scrap.Sell)(junk > 0 and 1.5 or 0.2) end
	-- The repair at once when the gold already covers it (review 0.97.0: a short visit closed during the wait got none);
	-- else after the sales' money.
	if db.autoRepair then
		local cost = Guard(Repair)(true)
		if cost then sales.repair, sales.repaired = cost, true end
	end
	if junk <= 0 and not scrap then
		AfterSales(visit, startMoney)
		return
	end
	settle = { visit = visit, start = GetTime(), startMoney = startMoney, money = false, scrap = scrap }
	if C_EventUtils.IsEventValid("PLAYER_MONEY") then events:RegisterEvent("PLAYER_MONEY") end
	C_Timer.After(SETTLE_POLL, Guard(Settle))
end

local function OnMerchantClosed()
	merchantOpen = false
	visit = visit + 1
	pendingPlan, settle = nil, nil
	events:UnregisterEvent("PLAYER_MONEY")
	events:UnregisterEvent("PLAYER_REGEN_ENABLED")
	-- 0.98.3: the restock list window is a window of its own (the drawer goes back to the vendor's edge); 0.98.4: one
	-- opened at this vendor closes with it, as walking away closes Blizzard's vendor windows
	if ns.RestockDrawer then ns.RestockDrawer.Close(true) end
	if ns.RestockLists then
		Guard(ns.RestockLists.MerchantClosed)()
		Guard(ns.RestockLists.Dock)()
	end
	if ns.Scrap then ns.Scrap.Stop() end
end

-- The restock list changed: its page, the vendor's list, the ammo rows and the drawer follow. added: that item.
local function ListChanged(added)
	RefreshPanel()
	if ns.MerchantList then ns.MerchantList.Render() end
	if ns.AmmoUpgrade and ns.AmmoUpgrade.UpdateKindRows then Guard(ns.AmmoUpgrade.UpdateKindRows)() end
	local RD = ns.RestockDrawer
	if added then
		OpenRestock(added)
	elseif RD and (RD.Shown() or (RD.Parked and RD.Parked())) then
		OpenRestock() -- 0.98.3: also for the drawer the Add to restock panel slid in (it comes back planned again)
	end
end

-- Restock lists (RestockLists.lua, 0.98.0): a count or a removal in its window is a change of the list; another list
-- made active (a pick in its dropdown, New, Delete of the active one, an import) or a count raised plans the drawer
-- again at an open vendor - the list's ammo follows the weapon first, as at MERCHANT_SHOW. Nothing is bought: the
-- drawer waits for Buy.
local altAdded -- the item an Alt-click is putting on the list or re-counting (OnModifiedClick): the plan is made for it
if ns.RestockLists then
	ns.RestockLists.OnChange(Guard(function(kind)
		if kind == "switch" and merchantOpen and db and db.restock and ns.AmmoUpgrade and ns.AmmoUpgrade.AutoSwap then
			Guard(ns.AmmoUpgrade.AutoSwap)()
		end
		if ns.RestockLevel and ns.RestockLevel.UpdateRow then Guard(ns.RestockLevel.UpdateRow)() end
		if altAdded then
			ListChanged(altAdded)
			return
		end
		ListChanged(nil)
		-- a count raised in the window may want buying now, as an item an Alt-click put on the list does
		if (kind == "switch" or kind == "raise") and not (ns.RestockDrawer and ns.RestockDrawer.Shown()) then OpenRestock() end
	end))
end

-- Alt-click on an item in the vendor's window: the Add to restock box (RestockDrawer.lua RD.AskAdd) - how many to keep,
-- Add to list or Cancel; an item on the list opens with its count, Save and Remove (0.97.3, the user: an Alt-click
-- must not put it on the list by itself). Never bought here: an item put on the list opens the drawer with it.
local function OnModifiedClick(button)
	if not (db and db.restock and merchantOpen) then return end
	if not IsAltKeyDown() or IsShiftKeyDown() or IsControlKeyDown() then return end
	if MerchantFrame and MerchantFrame.selectedTab ~= 1 then return end -- the buyback tab
	local index = button and button.GetID and button:GetID()
	local itemID = index and GetMerchantItemID(index)
	if not itemID or not (ns.RestockDrawer and ns.RestockDrawer.AskAdd) then return end
	local L = ns.RestockLists
	if not L then return end
	local link = GetMerchantItemLink(index) or ItemName(itemID)
	local onList = List()[itemID]
	-- 0.98.8 (audit): through the lists' own API - L.Add's 200-item cap, and its change (the window, the reminder row and
	-- the drawer follow, OnChange above); the item is the one the drawer is planned for (altAdded).
	ns.RestockDrawer.AskAdd(button, { name = ItemName(itemID), icon = C_Item.GetItemIconByID(itemID), count = onList or StackSize(itemID), onList = onList ~= nil },
		function(n)
			n = math.floor(n)
			if ns.RestockDrawer.Undrop then ns.RestockDrawer.Undrop(itemID) end -- left out by the X: back
			-- (cleared whatever happens: a stale item would be forced into every later plan)
			altAdded = itemID
			local ok, done, err = pcall(function()
				if List()[itemID] ~= nil then return L.SetCount(itemID, n) end
				return L.Add(itemID, n)
			end)
			altAdded = nil
			if not ok then error(done, 0) end
			if done ~= true and done ~= "added" then
				ns.Print("restock: " .. (L.ERRORS[err or ""] or ("%s was not changed."):format(link)))
				return
			end
			local on = #L.Names() > 1 and (" on " .. ActiveName()) or ""
			ns.Print(("restock: %s kept at %d%s; buy it in the Restock drawer."):format(link, n, on))
		end,
		function()
			if L.Remove(itemID) then ns.Print(("restock: %s removed."):format(link)) end
		end)
end

-- The item's tooltip in the vendor's window says it is on the list (Blizzard's tooltip, one line of ours).
local function OnItemEnter(button)
	if not (db and db.restock) or (MerchantFrame and MerchantFrame.selectedTab ~= 1) then return end
	local itemID = button and button.GetID and GetMerchantItemID(button:GetID())
	local target = itemID and List()[itemID]
	if not target or GameTooltip:GetOwner() ~= button then return end
	GameTooltip:AddLine(("Restock: %d  (Alt-click to change or remove)"):format(target), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	GameTooltip:Show()
end

events:SetScript("OnEvent", Guard(function(_, event, key, down)
	if event == "MODIFIER_STATE_CHANGED" then
		if (key == "LSHIFT" or key == "RSHIFT") and down == 1 then lastShift = GetTime() end
	elseif event == "MERCHANT_SHOW" then
		OnMerchantShow()
	elseif event == "MERCHANT_CLOSED" then
		OnMerchantClosed()
	elseif event == "PLAYER_MONEY" then
		if settle then settle.money = true end
		if repairWait then
			local money = GoldNow()
			if money < repairWait.last then repairWait = nil else repairWait.last = money end
		end
		if not (settle or repairWait) then events:UnregisterEvent("PLAYER_MONEY") end
	elseif event == "PLAYER_REGEN_ENABLED" then
		events:UnregisterEvent("PLAYER_REGEN_ENABLED")
		if pendingPlan and merchantOpen then
			pendingPlan = nil
			OpenRestock()
		end
	end
end))

local hooked = false
local function Hook()
	if hooked then return end
	hooked = true
	if MerchantItemButton_OnModifiedClick then hooksecurefunc("MerchantItemButton_OnModifiedClick", Guard(OnModifiedClick)) end
	if MerchantItemButton_OnEnter then hooksecurefunc("MerchantItemButton_OnEnter", Guard(OnItemEnter)) end
	ns.Features.Hooked({ "restockList" }, function() return db and db.restock and true or false end)
end

-- The repair switch lived in Quality of life until 0.22: its saved value comes here once.
local function Migrate(settings)
	if (settings.migrated or 0) >= 1 then return end
	settings.migrated = 1
	local qol = ns.GetDB("qol")
	if qol and qol.autoRepair ~= nil then
		settings.autoRepair = qol.autoRepair and true or false
		qol.autoRepair = nil
	end
end

local function Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	-- MODIFIER_STATE_CHANGED stays: "Shift as the vendor opens" also counts a Shift let go up to a second before
	-- MERCHANT_SHOW arrives (the server's answer), which IsShiftKeyDown at that moment would miss. It fires only on a
	-- modifier key. Item info for the restock list is listened to while the list is shown (below). PLAYER_MONEY and
	-- PLAYER_REGEN_ENABLED only while a visit waits for them (OnMerchantShow, OpenRestock).
	if db.sellJunk or db.autoRepair or db.restock or db.sellScrap then
		for _, event in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "MODIFIER_STATE_CHANGED" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
	-- A setting changed at an open vendor keeps the visit's wait for its sales (the repair and the drawer come after it).
	if not merchantOpen then settle, pendingPlan = nil, nil elseif not db.restock then pendingPlan = nil end
	if not db.restock and ns.RestockDrawer then ns.RestockDrawer.Close(true) end
	if ns.RestockLists and ns.RestockLists.HookBags then Guard(ns.RestockLists.HookBags)() end -- the bags' list button (0.98.4)
	if not db.restock and ns.RestockLists then Guard(ns.RestockLists.Detach)()
	elseif merchantOpen and ns.RestockLists then Guard(ns.RestockLists.Attach)() end -- Restock turned on at an open vendor
	-- the restock list's hooks: installed the first time it is on, they stay until /reload and do nothing while it is off
	if db.restock then Hook() end
	-- Wave 6: the scrap coins and the restock row follow these settings.
	if ns.Scrap then Guard(ns.Scrap.Refresh)() end
	if ns.RestockLevel then
		Guard(ns.RestockLevel.Refresh)()
		Guard(ns.RestockLevel.UpdateRow)()
	end
	if ns.AmmoTidy then Guard(ns.AmmoTidy.Refresh)() end -- 0.80.x: Ammo into the pouch (AmmoTidy.lua)
	if ns.AmmoUpgrade and ns.AmmoUpgrade.Refresh then Guard(ns.AmmoUpgrade.Refresh)() end -- its events follow these settings
	if ns.MerchantList then ns.MerchantList.Render() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Merchant",
	neutral = { sellJunk = false, autoRepair = false, restock = false,
		sellScrap = false, restockReminder = "off",
		scrapUnwearable = false, scrapOldCommons = false, ammoTidy = false },
	-- The setup's Quality of life: Spookie's QoL profile (Data/SpookiePreset.lua qol), restock included.
	qolLine = "Sell junk, repair",
	defaults = { sellJunk = true, autoRepair = true, restock = true,
		-- Wave 6 (docs/mockups/wave6.html sections 5, 6): restock by level, scrap. 0.98.3: the by-level rules are smart rows
		-- of the restock list (RestockLists.lua), not settings.
		sellScrap = true,
		restockReminder = "resting",
		scrapScope = "account", scrapUnwearable = true, scrapOldCommons = true, scrapLevelsBelow = 8,
		-- 0.80.x (AmmoTidy.lua): ammo in ordinary bags moves into the quiver or ammo pouch.
		ammoTidy = true },
	OnEnable = function(settings)
		Migrate(settings)
		Refresh(settings)
	end,
	Refresh = Refresh,
})

-- 0.97.0 (the restock drawer, docs/specs/2026-10-21-restock-drawer-decisions.md "System"): Ammo to keep (a count, 0 =
-- none) becomes Ammo on or off (levelAmmoOn); Ask first, Full stacks, Buy something else below, Without an ammo bag and
-- Ammo follows your weapon are gone - the drawer always asks, the rules are fixed and the ammo kind follows the weapon
-- by itself. Their saved values go.
ns.Migrations.Split({ id = "restockDrawerRetired", ver = "0.97.0", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "levelAmmo" }, to = { MODULE_ID, "levelAmmoOn" }, map = function(value) return (tonumber(value) or 0) > 0 end } },
	reset = { "levelAmmo", "restockConfirm", "wholeLots", "levelFoodOther", "levelAmmoNoBag", "ammoKindAlert" } })

-- 0.98.3 (docs/specs/2026-10-21-restock-v2.md "Migration"): Reagents, Ammo and Food and drink are smart rows of the
-- restock list now. The three switches as they are at the update go into the account record restockOldRules (Core.lua
-- ns.RECORDS: never part of a profile, so an old profile string's copy is dropped on import), which every list without
-- smart rows of its own reads (RestockLists.lua Derived); then the keys go - no option reads them, old strings stay valid.
ns.Migrations.Split({ id = "restockRulesInList", ver = "0.98.3", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "levelAmmoOn" }, to = { MODULE_ID, "restockOldRules" }, map = function(value, t)
		local rules = { ammo = value and true or false }
		if type(t.levelFood) == "string" then rules.food = t.levelFood end
		-- (review: "x and false or nil" is nil - a Reagents switched off must stay false)
		if t.levelReagents ~= nil then rules.reagents = t.levelReagents == true end
		return rules
	end } },
	reset = { "levelReagents", "levelAmmoOn", "levelFood" } })

--------------------------------------------------------------------------------
-- The Merchant page's overlay: the Scrap list (Scrap.lua). 0.98.3: the restock list page that shared it (its sliders and
-- "By level" group) is gone - the restock list window (RestockLists.lua) is the one place for the list, opened by the
-- Restock section's Open.
--------------------------------------------------------------------------------

ns.MerchantList = {}

-- The restock list changed: the window shows it (AmmoUpgrade.lua and Scrap's callers call this).
function ns.MerchantList.Render()
	if ns.RestockLists then Guard(ns.RestockLists.Redraw)() end
end

local scrapFrame

local function BuildOverlay(frame)
	scrapFrame = CreateFrame("Frame", nil, frame)
	scrapFrame:SetAllPoints()
	if ns.Scrap then ns.Scrap.BuildList(scrapFrame, function() ns.Panel.CloseOverlay(MODULE_ID) end) end
end

-- "scrap": the overlay; "restock": the restock list window.
local function OpenList(mode)
	if mode == "restock" then
		if ns.RestockLists then Guard(ns.RestockLists.Open)() end
		return
	end
	ns.Panel.OpenOverlay(MODULE_ID)
end
ns.MerchantList.Open = OpenList
ns.MerchantList.Frames = function() return nil, scrapFrame end

--------------------------------------------------------------------------------
-- Options page
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Test mode (menu v3, plan 2026-10-19 Task 12). A vendor's window is Blizzard's: opened by the player, never from addon
-- code (rulebook). Vendors and mail > Vendor's stand-in is a vendor visit as it would go now, in the page's strip (drawn
-- only while that test runs: the Ammo tab shares this module's strip): up to six gray items of your bags with what they
-- fetch and the total (JunkInBags, what Sell junk sells), then what the restock would buy next (RestockLevel.lua's
-- targets short now, your list's and the rows by level, as the restock row counts them). It reads only: nothing is sold
-- or bought, nothing written. Redrawn in place as the rows change. The Ammo tab shows the same visit (0.97.0: the ammo
-- upgrade prompt it showed is gone). The restock drawer itself hangs on Blizzard's vendor window: its stand-in is
-- RestockDrawer.Sample, for the self-test at an open vendor.
--------------------------------------------------------------------------------

local VISIT_LINES, VISIT_STEP = 6, 13
local visitHolders = setmetatable({}, { __mode = "k" }) -- every frame the scene was built on
local visitTesting = false

local function VisitText(frame, x, y, color)
	local fs = Style.Text(frame, 11, color or "text")
	fs:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetWidth(300)
	return fs
end

local function BuildVisit(frame)
	visitHolders[frame] = true
	frame.sellHead = VisitText(frame, 16, -8, "muted")
	frame.buyHead = VisitText(frame, 350, -8, "muted")
	frame.sell, frame.buy = {}, {}
	for i = 1, VISIT_LINES + 1 do
		frame.sell[i] = VisitText(frame, 16, -10 - i * VISIT_STEP)
		frame.buy[i] = VisitText(frame, 350, -10 - i * VISIT_STEP)
	end
end

local function DrawVisit(frame)
	if not frame.sell then return end
	local settings = db or ns.GetDB(MODULE_ID) or {}
	local sell, buy = {}, {}
	if settings.sellJunk then
		local items, total = JunkInBags()
		-- up to six, or five and "... and N more" (the total under them either way: seven rows)
		local listed = #items <= VISIT_LINES and #items or VISIT_LINES - 1
		for i = 1, listed do
			local item = items[i]
			local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
			local count = info and info.stackCount or 1
			sell[#sell + 1] = ("%s%s  %s"):format(ItemName(item.itemID), count > 1 and (" x" .. count) or "", GetMoneyString(item.value))
		end
		if listed < #items then sell[#sell + 1] = ("... and %d more"):format(#items - listed) end
		sell[#sell + 1] = #items > 0 and ("Total  " .. GetMoneyString(total)) or "No gray items in your bags"
	else
		sell[1] = "Sell junk is off"
	end
	local RL = ns.RestockLevel
	if settings.restock and RL then
		local short = RL.Short(RL.Targets(), true) -- a visit: anything below its target
		for i = 1, math.min(VISIT_LINES, #short) do
			local entry = short[i]
			buy[#buy + 1] = ("%d %s  (%s)"):format(RL.ToBuy(entry), ItemName(entry.item), entry.reason or "your list")
		end
		if #short > VISIT_LINES then buy[#buy + 1] = ("... and %d more"):format(#short - VISIT_LINES) end
		if #short == 0 then buy[1] = "Nothing is short" end
	else
		buy[1] = "Restock is off"
	end
	frame.sellHead:SetText("Sells")
	frame.buyHead:SetText("Then buys")
	for i = 1, VISIT_LINES + 1 do
		frame.sell[i]:SetText(sell[i] or "")
		frame.buy[i]:SetText(buy[i] or "")
	end
	frame.lines = { sell = sell, buy = buy }
end

ns.modules[MODULE_ID].tests = {
	vendor = {
		Start = function() visitTesting = true end,
		Stop = function() visitTesting = false end,
		Shown = function()
			if not visitTesting then return false end
			for frame in pairs(visitHolders) do if frame:IsVisible() then return true end end
			return false
		end,
	},
}
-- Read only, for the harness: the visit's lines as last drawn on a visible strip, { sell = { ... }, buy = { ... } }.
ns.MerchantList.StandInVisit = function()
	for frame in pairs(visitHolders) do if frame:IsVisible() then return frame.lines end end
end

ns.modules[MODULE_ID].page = {
	footer = "Hold Shift when opening a vendor to do it yourself  ·  Alt-click an item at a vendor to restock it",
	preview = { testOnly = "merchant:vendor", height = 120, default = "visit",
		scenes = { visit = { Build = Guard(BuildVisit), Update = Guard(DrawVisit) } } },
	sections = {
		{ title = "At a vendor", options = {
			{ key = "sellJunk", label = "Sell junk", type = "check", tip = "Sells your gray items at any vendor. What they fetched goes to the chat." },
			{ key = "autoRepair", label = "Repair automatically", type = "check", tip = "At any vendor who can repair, from your own gold. The cost goes to the chat." },
			{ key = "sellScrap", label = "Sell scrap", type = "check", tip = "Sells what you marked as scrap (Alt-click in the bags) and what the scrap rules pick, six a second after the junk. Marked items carry Blizzard's junk coin. Food, potions, flasks and other consumables are never sold." },
		} },
		-- 0.98.3 (docs/specs/2026-10-21-restock-v2.md 2): Restock, its Reminder and the list. Reagents, Ammo and Food and
		-- drink are smart rows of the list now (RestockLists.lua), not rows here.
		{ title = "Restock", search = "drawer buy not now list smart rows reagents ammo arrows shot quiver pouch food drink level reminder resting inn alt click export import", options = {
			{ key = "restock", label = "Restock", type = "check", tip = "At any vendor that sells what your restock list keeps - its smart rows (ammo, food, drink and reagents for your level, weapon and spells) and the items you added - a drawer beside its window shows what to buy and what it costs. Nothing is bought until you press Buy. Each character has its own lists." },
			{ key = "restockReminder", label = "Reminder", type = "choice", dependsOn = "restock",
				choices = { { value = "resting", label = "In town" }, { value = "always", label = "Always" }, { value = "off", label = "Off" } },
				tip = "\"Solid Shot x1,200\" (several: \"+2 more\") in the alert stack once something on your restock list is below 80 % of what you keep (at a vendor the drawer offers to fill anything below it). In town: while you rest in an inn or a city (zzz at your portrait). Always: any time out of combat. Ammo is left out while Reminders > Low ammunition is on: that row warns for it. Its tooltip lists what is short; a click guides you to a vendor." },
			{ label = "Restock list", type = "button", text = "Open", dependsOn = "restock", hint = "Restock is off",
				-- the active list and its rows (RestockLists.lua): "Default: 3 rows"
				note = function()
					local RLS = ns.RestockLists
					if not RLS then return "" end
					local n = RLS.RowCount()
					return ("%s: %d row%s"):format(RLS.Active(), n, n == 1 and "" or "s")
				end,
				tip = function()
					local RLS = ns.RestockLists
					local lines = {}
					if RLS then
						for _, view in ipairs(RLS.SmartRows()) do lines[#lines + 1] = (view.name or RLS.SMART_TITLE[view.key]) .. "  (auto)" end
						local fixed = {}
						for itemID, target in pairs(RLS.Items()) do
							if type(itemID) == "number" and type(target) == "number" then fixed[#fixed + 1] = ("%s: %d"):format(ItemName(itemID), target) end
						end
						table.sort(fixed)
						for _, line in ipairs(fixed) do lines[#lines + 1] = line end
					end
					local list = #lines > 0 and table.concat(lines, "\n") or "Nothing on it yet. Alt-click an item in a vendor's window to add it."
					return ("Restock buys from %s.\n%s\n\nOpen: the restock list window (also /restock) - its rows, other lists, export and import."):format(ActiveName(), list)
				end,
				-- the window is a panel of the game's (MEDIUM): the options window (FULLSCREEN_DIALOG) closes so it shows
				onClick = function()
					local window = ns.Panel and ns.Panel.Window and ns.Panel.Window()
					if window and window:IsShown() and not InCombatLockdown() then ns.Panel.Toggle() end
					OpenList("restock")
				end },
			-- 0.80.x: AmmoTidy.lua. Not tied to Restock: ammo looted or bought by hand moves too. Shown on the Ammo tab
			-- (Data/Menu.lua MOVES.ammo).
			{ key = "ammoTidy", label = "Ammo into the pouch", type = "check",
				tip = "Arrows (bow, crossbow) or shot (gun) in your ordinary bags move into your quiver or ammo pouch while it has room: after looting or buying, at login and after combat - never in combat, never while you hold something on the cursor. Only the ammo your ranged weapon fires." },
		} },
		{ title = "Scrap", side = true, search = "junk sell vendor mark coin alt click export import", options = {
			{ key = "scrapScope", label = "New marks", type = "choice", dependsOn = "sellScrap",
				choices = { { value = "account", label = "Account" }, { value = "character", label = "Character" } },
				tip = "Alt-click in the bags marks an item for every character on the account, or for this one only." },
			{ key = "scrapUnwearable", label = "Gear you can't wear", type = "check", dependsOn = "sellScrap",
				tip = "Armour and weapons your class never learns to use (commons, and soulbound uncommons). Alt-click one to keep it." },
			{ key = "scrapOldCommons", label = "Old commons", type = "check", dependsOn = "sellScrap",
				tip = "White armour and weapons whose required level is this far below yours. Not shirts, tabards or fishing poles." },
			-- report 20261017-074919 on "..." alone: "what does this option do??"
			{ key = "scrapLevelsBelow", label = "Old at", type = "slider", min = 2, max = 20, step = 1, unit = " levels under you", dependsOn = "scrapOldCommons",
				enabledIf = function(settings) return settings.sellScrap and settings.scrapOldCommons end,
				tip = "When a white piece of armour or a weapon counts as old: its required level this many under yours. At 8 a level 20 hunter sells white gear for level 12 and lower at the next vendor; level 13 and up stays." },
			{ label = "Scrap list", type = "button", text = "Edit", dependsOn = "sellScrap", hint = "Sell scrap is off",
				note = function() local n = ns.Scrap and #ns.Scrap.Ids("both") or 0 return n > 0 and (n .. (n == 1 and " item" or " items")) or "empty" end,
				tip = "Both lists, account and this character: remove, export, import.",
				onClick = function() OpenList("scrap") end },
		} },
	},
	overlay = {
		ShouldShow = function() return false end, -- opened by the Scrap list's Edit only
		Build = BuildOverlay,
		OnShow = Guard(function()
			scrapFrame:Show()
			if ns.Scrap then ns.Scrap.ShowList(scrapFrame) end
		end),
		OnHide = function() GameTooltip:Hide() end,
	},
}
