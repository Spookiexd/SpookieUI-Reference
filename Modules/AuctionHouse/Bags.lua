-- What in the bags can go on the AH, by category (part 2). Category() is pure and tested in LuaJIT
-- (docs/tests/auction-prices.lua); Read() walks the bags. Class numbers are the retail ones Forever uses
-- (rulebook "Auction House: commodities and item classes", /probe ah 2026-09-30).
local _, ns = ...

local B = {}
ns.AuctionBags = B

local WEAPON, ARMOR, CONSUMABLE, TRADE_GOODS, RECIPE = 2, 4, 0, 7, 9
-- Trade goods by subclass (Enum.ItemTradeGoodsSubclass, retail numbering): 5 Cloth, 6 Leather, 7 Metal & Stone,
-- 8 Cooking, 9 Herb, 12 Enchanting; every other one (1 Parts, 10 Elemental, 11 Other - gems, fangs, flame sacs, wood)
-- is "Trade goods". 0.99.116 (the user 2026-11-15: "..." held 29 things that do not belong together): cooking
-- meat and fish have their own group, and only what is not a trade good at all (quest items, miscellaneous) stays
-- under Other goods. The Forever client's own classes (foreverdb.net, datamined from build 70938): Zesty Clam Meat,
-- Red Wolf Meat, Raw Spotted Yellowtail, Raw Rockscale Cod, Strider Meat, Buzzard Wing, Giant Egg, Tender Wolf Meat,
-- White Spider Meat "cooking ingredient"; Star Ruby, Aquamarine, Black Pearl, Lesser Moonstone, Iridescent Pearl,
-- Moss Agate, Tigerseye, Malachite, Small Lustrous Pearl, Wicked Claw, Small Flame Sac, Simple Wood "trade good"
-- (one subclass with Large Fang, so gems cannot be told apart by class); Heart of the Wild "elemental"; Undamaged
-- Hippogryph Feather, Vibrant Plume, Kravel's Scheme "quest item" (class 12). Copper Tube, Rough Blasting Powder
-- "engineering part".
local TRADE = { [5] = "cloth", [7] = "mining", [9] = "herbs", [6] = "leather", [12] = "enchanting", [8] = "cooking" }
local UNCOMMON = 2

-- The strip's order, labels and icons (docs/mockups/ah-sell.png).
B.CATEGORIES = {
	{ id = "gear", label = "Gear (BoE)", icon = "Interface\\Icons\\INV_Sword_04" },
	{ id = "cloth", label = "Cloth", icon = "Interface\\Icons\\INV_Fabric_Linen_01" },
	{ id = "mining", label = "Mining", icon = "Interface\\Icons\\INV_Ore_Copper_01" },
	{ id = "herbs", label = "Herbs", icon = "Interface\\Icons\\INV_Misc_Herb_07" },
	{ id = "leather", label = "Leather", icon = "Interface\\Icons\\INV_Misc_LeatherScrap_03" },
	{ id = "enchanting", label = "Enchanting", icon = "Interface\\Icons\\INV_Enchant_DustStrange" },
	-- 0.99.116: Cooking (7/8) and Trade goods (the other trade goods); their icons are the game's own items' (Red Wolf
	-- Meat, Star Ruby: B.Icon), with a file icon until the item is known
	{ id = "cooking", label = "Cooking", iconItem = 12203, icon = "Interface\\Icons\\INV_Misc_Food_14" },
	{ id = "trade", label = "Trade goods", iconItem = 7910, icon = "Interface\\Icons\\INV_Misc_Gem_02" },
	{ id = "consumables", label = "Consumables", icon = "Interface\\Icons\\INV_Potion_51" },
	{ id = "recipes", label = "Recipes", icon = "Interface\\Icons\\INV_Scroll_03" },
	{ id = "other", label = "Other goods", icon = "Interface\\Icons\\INV_Misc_Gear_01" },
}

function B.Category(classID, subClassID, quality, bound)
	if bound then return nil end
	if classID == WEAPON or classID == ARMOR then return (quality or 0) >= UNCOMMON and "gear" or nil end
	if classID == TRADE_GOODS then return TRADE[subClassID] or "trade" end
	if classID == CONSUMABLE then return "consumables" end
	if classID == RECIPE then return "recipes" end
	-- Every other class (quest items such as Shredder Operating Manual pages, reagents, containers, miscellaneous)
	-- goes under Other goods - the AH's own IsSellItemValid still decides what is listed (2026-10-04: the manual
	-- pages fell in no category). Grey junk stays out.
	return (quality or 0) >= 1 and "other" or nil
end

-- A category's icon: its item's (C_Item.GetItemIconByID: the game's file ID, known without the item cached), else its
-- file icon.
function B.Icon(category)
	local id = category and category.iconItem
	local icon = id and C_Item and C_Item.GetItemIconByID and ns.Plain(ns.Call(C_Item.GetItemIconByID, id))
	if icon and icon ~= 0 then return icon end
	return category and category.icon
end

-- The bag slot Blizzard's own Sell page holds (its item slot: CommoditiesSellFrame / ItemSellFrame), read only - never
-- written. Blizzard locks the item it holds there (C_Item.LockItem, Blizzard_AuctionHouseSharedTemplates.lua:554).
function B.InBlizzardSlot(bag, slot)
	local frame = AuctionHouseFrame
	if type(frame) ~= "table" then return false end
	for _, name in ipairs({ "CommoditiesSellFrame", "ItemSellFrame" }) do
		local sell = frame[name]
		local location = type(sell) == "table" and type(sell.GetItem) == "function" and sell:GetItem()
		if type(location) == "table" and type(location.GetBagAndSlot) == "function" then
			local b, s = location:GetBagAndSlot()
			if b == bag and s == slot then return true end
		end
	end
	return false
end

-- Item IDs the AH said yes to (IsSellItemValid). A stack locked in Blizzard's sell slot is the same item; if the AH
-- answers no for it while it is held there (not verified in game), the earlier yes for the item stands.
local valid = {}

-- Enum.ItemCommodityStatus: 0 unknown (the item is not loaded yet), 1 item, 2 commodity. Unknown: by the stack size
-- (every stackable vanilla item is a commodity on Forever, rulebook 2026-09-30), and Sell settles it from the live
-- search's answer.
local COMMODITY, ITEM = 2, 1
local function IsCommodity(location, itemID)
	local status = C_AuctionHouse.GetItemCommodityStatus(location)
	if status == COMMODITY then return true end
	if status == ITEM then return false end
	return ns.AuctionScan.IsStackable(itemID) or false
end

-- { [categoryID] = { item, ... } }, one entry per item (stacks merged - the user's pick): { key, itemID, link, icon,
-- quality, count, locations = { ItemLocation, ... }, commodity, locked (stacks locked), inBlizzardSlot }. The Keep
-- list and items the AH refuses are left out. A locked stack is listed: Blizzard's own Sell page locks the item in
-- its slot, and Blizzard posts from that very location itself (2026-10-03 in game: Light Leather in Blizzard's slot
-- vanished from our Leather category).
local ALL_BAGS = { reagent = true }
function B.Read(keep)
	local out = {}
	local byKey = {}
	-- Every bag, the reagent bag too (audit 2026-10-08: bags 0-4 alone left reagent-bag trade goods out of the Sell
	-- list), from the shared snapshot (UI/Bags.lua).
	ns.Bags.Each(function(bag, slot, info)
		if info.itemID and not (keep and keep[info.itemID]) then
			local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(info.itemID)
			local category = B.Category(classID, subClassID, info.quality, info.isBound)
			local location = category and ItemLocation:CreateFromBagAndSlot(bag, slot)
			-- The snapshot can be a moment behind the bags: a stack just posted leaves its slot empty, and
			-- IsSellItemValid errors on an empty slot (2026-11-07 report, Bags.lua "bad argument #1").
			if location and not C_Item.DoesItemExist(location) then location = nil end
			local sellable = location and C_AuctionHouse.IsSellItemValid(location, false)
			if sellable then
				valid[info.itemID] = true
			elseif location and info.isLocked and valid[info.itemID] then
				sellable = true
			end
			if sellable then
				local key = ns.AuctionPrices.KeyFromLink(info.hyperlink) or tostring(info.itemID)
				local item = byKey[key]
				if not item then
					item = { key = key, itemID = info.itemID, link = info.hyperlink, icon = info.iconFileID, quality = info.quality,
						count = 0, locations = {}, commodity = IsCommodity(location, info.itemID) }
					byKey[key] = item
					out[category] = out[category] or {}
					table.insert(out[category], item)
				end
				item.count = item.count + (info.stackCount or 1)
				table.insert(item.locations, location)
				if info.isLocked then
					item.locked = (item.locked or 0) + 1
					if B.InBlizzardSlot(bag, slot) then item.inBlizzardSlot = true end
				end
			end
		end
	end, ALL_BAGS)
	return out
end
