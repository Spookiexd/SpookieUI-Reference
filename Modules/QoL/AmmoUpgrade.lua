-- Quality of life > Merchant > Restock: the restock list's ammo follows the weapon and the level, by itself while
-- Restock is on. 0.97.0 (docs/specs/2026-10-21-restock-drawer-decisions.md "System": "Ammo kind follows the weapon
-- automatically"): the ammo upgrade prompt of 2026-10-03 (docs/mockups/ammo-upgrade.html) with its Ask / Automatic /
-- Off choice, and the "Ammo follows your weapon" switch, are gone - what Automatic did is what happens:
--   * a vendor ammo on this character's restock list below the best vendor tier for the level is swapped for the best
--     tier (skipping the ones in between), keeping its count, with one chat line - at a vendor's window before the plan,
--     after a level-up and when the rows are updated (Restock by level's own ammo row picks the best tier by itself);
--   * the other kind than the worn weapon shoots (0.77.2 / 0.77.4, below): swapped with [Undo], the ammoBag alert row
--     for a quiver or pouch that no longer fits, [Mark as scrap] for the old ammo.
--
-- Facts (rulebook section 13, /probe vendor 2026-09-21; references/live/idle): ammo is Enum.ItemClass.Projectile 6,
-- subclass 2 Arrow, 3 Bullet; the ranged slot is INVSLOT_RANGED 18 and Enum.ItemWeaponSubclass has Bows 2, Guns 3,
-- Crossbow 18. Vendor tiers (item_template: RequiredLevel, dmg_min1 = the ammo's damage per second).

local _, ns = ...

local Guard = ns.Guard("ammo upgrade")

local LADDERS = {
	arrow = {
		{ id = 2512, name = "Rough Arrow", level = 1, dps = 1.5 },
		{ id = 2515, name = "Sharp Arrow", level = 10, dps = 3.5 },
		{ id = 3030, name = "Razor Arrow", level = 25, dps = 7.5 },
		{ id = 11285, name = "Jagged Arrow", level = 40, dps = 13 },
	},
	bullet = {
		{ id = 2516, name = "Light Shot", level = 1, dps = 1.5 },
		{ id = 2519, name = "Heavy Shot", level = 10, dps = 3.5 },
		{ id = 3033, name = "Solid Shot", level = 25, dps = 7.5 },
		{ id = 11284, name = "Accurate Slugs", level = 40, dps = 13 },
	},
}
local TIER = {} -- itemID -> its tier, with kind and rank filled in
for kind, ladder in pairs(LADDERS) do
	for rank, tier in ipairs(ladder) do
		tier.kind, tier.rank = kind, rank
		TIER[tier.id] = tier
	end
end

local WEAPON = Enum and Enum.ItemClass and Enum.ItemClass.Weapon or 2
local SUB = Enum and Enum.ItemWeaponSubclass or {}
local KIND_OF_WEAPON = {
	[SUB.Bows or 2] = "arrow", [SUB.Crossbow or 18] = "arrow", [SUB.Guns or 3] = "bullet",
}

--------------------------------------------------------------------------------
-- Settings and data
--------------------------------------------------------------------------------

local function DB()
	return ns.GetDB("merchant")
end

-- The active restock list (itemID -> count). Read only unless create, for a swap's write (0.98.8, audit: looking at
-- it - every update of the alert rows - laid an empty record in the settings).
local function RestockList(create)
	local db = DB()
	if create then return ns.PerCharacter(db, "restockLists") end
	local all = db and db.restockLists
	local mine = type(all) == "table" and all[ns.CharacterKey()]
	return type(mine) == "table" and mine or {}
end

local function ItemName(tier)
	return C_Item.GetItemNameByID(tier.id) or tier.name
end

local function ItemLink(tier)
	local _, link = C_Item.GetItemInfo(tier.id)
	return type(link) == "string" and link or ("[" .. ItemName(tier) .. "]")
end

local levelSeen = 0 -- PLAYER_LEVEL_UP's level: UnitLevel may still say the old one for a moment
local function PlayerLevel()
	return math.max(UnitLevel("player") or 1, levelSeen)
end

-- "arrow" or "bullet" for the equipped bow, crossbow or gun; nil for anything else.
local function RangedKind()
	local itemID = GetInventoryItemID("player", INVSLOT_RANGED or 18)
	if not itemID then return nil end
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	if classID ~= WEAPON then return nil end
	return KIND_OF_WEAPON[subclassID]
end

-- The swap to make, or nil: a vendor ammo on the list below the best tier for the level, whose best tier is not on
-- the list already. Never the kind the worn weapon cannot shoot (0.77.2: that row gets the kind swap below instead);
-- several: the higher tier on the list.
local function FindOffer()
	local list = RestockList()
	local level, prefer = PlayerLevel(), RangedKind()
	local offer
	for itemID, count in pairs(list) do
		local tier = TIER[itemID]
		if tier and type(count) == "number" and not (prefer and tier.kind ~= prefer) then
			local best
			for _, step in ipairs(LADDERS[tier.kind]) do
				if step.level <= level then best = step end
			end
			if best and best.rank > tier.rank and not list[best.id] then
				local better = not offer or tier.rank > offer.from.rank or (tier.rank == offer.from.rank and tier.id < offer.from.id)
				if better then offer = { from = tier, to = best, kind = tier.kind, count = count } end
			end
		end
	end
	return offer
end

local function RefreshPanel()
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	if ns.MerchantList then ns.MerchantList.Render() end
end

-- The list entry changes item and keeps its count. False when the list changed under the offer.
local function Swap(offer)
	local list = RestockList(true)
	if list[offer.from.id] == nil or list[offer.to.id] ~= nil then return false end
	local count = list[offer.from.id]
	list[offer.from.id] = nil
	list[offer.to.id] = count
	ns.Print(("restock: %s replaced by %s, kept at %d."):format(ItemLink(offer.from), ItemLink(offer.to), count))
	RefreshPanel()
	return true
end

-- Every tier swap the level allows (one per kind at most).
local function Upgrade()
	for _ = 1, 2 do
		local offer = FindOffer()
		if not (offer and Swap(offer)) then return end
	end
end

--------------------------------------------------------------------------------
-- The weapon shoots the other kind now (0.77.2, docs/selftest/2026-10-07-user-requests-0.77.1.md item 8)
--
-- The user swapped a bow for a gun: nothing said so, and Razor Arrow on the restock list kept being bought. Now:
--   * the list's ammo the worn weapon cannot shoot is swapped for the same tier of the right kind, keeping the count
--     (0.77.4: by itself - at the weapon change, any update of the rows, a vendor's window - with one chat line
--     "Restock list: Razor Arrow -> Solid Shot (your gun) [Undo]"; the 0.77.2 alert row "Gun: swap ..." stayed up and
--     was not understood). [Undo] puts it back and leaves that entry alone until the weapon changes kind. Restock never
--     buys the wrong kind meanwhile (RestockLevel.WrongAmmo, Merchant.lua).
--   * ammoBag row while the quiver (arrows only) or ammo pouch (shot only) in a bag slot does not fit the weapon:
--     click sends the arrow on a detour to the nearest vendor of the matching bag (Data/POI.lua ammo vendors name
--     them); the tooltip names the vendor and its bags, and the crafted ones (Leatherworking or the Auction House).
--   * the old ammo still in the bags: a chat line with [Mark as scrap] (Scrap.lua's character list; sold at a vendor).
-- Facts: Enum.ItemClass.Quiver 11, ItemQuiverSubclass Quiver 2, Ammopouch 3 (live enums); bag slots 1..NUM_BAG_SLOTS
-- (4) through C_Container.ContainerIDToInventoryID (live namespaces); PLAYER_EQUIPMENT_CHANGED for the weapon and bags.
--------------------------------------------------------------------------------

local QUIVER_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Quiver or 11
local BAG_KIND = { [2] = "quiver", [3] = "pouch" }
local KIND_WORDS = { arrow = "arrows", bullet = "shot" }
local CRAFTED = {
	pouch = "Crafted (Leatherworking, or the Auction House): Small Leather Ammo Pouch, Heavy Leather Ammo Pouch (level 30), Thick Leather Ammo Pouch (level 40).",
	quiver = "Crafted (Leatherworking, or the Auction House): Light Leather Quiver, Quickdraw Quiver (level 40).",
}
local Reminders = ns.Reminders
local UpdateKindRows -- below

-- On with Restock (0.97.0: the "Ammo follows your weapon" switch is gone, decisions "System").
local function KindAlertOn()
	local db = DB()
	return db and db.restock and true or false
end

-- 0.77.4 (the user did not understand why "..." stayed after the shot had been bought):
-- the list's ammo of the other kind is swapped by itself, same tier, same count, with one chat line and [Undo]. Undo
-- puts it back and holds that entry until the weapon changes kind again (Holds(): itemID -> the kind worn then).
-- Read only unless create (0.98.8, audit: a look laid an empty record).
local function Holds(create)
	local db = DB()
	if not db then return {} end
	if create then return ns.PerCharacter(db, "ammoKindHold") end
	local mine = type(db.ammoKindHold) == "table" and db.ammoKindHold[ns.CharacterKey()]
	return type(mine) == "table" and mine or {}
end

-- The swap the worn weapon asks for: the list's ammo of the other kind -> the same tier of the worn kind (the highest
-- such row when there are several), or nil.
local function FindKindSwap()
	local rl = ns.RestockLevel
	local kind, word
	if rl then kind, word = rl.RangedKind() end
	if not kind then return nil end
	local list = RestockList()
	local holds = Holds()
	local swap
	for itemID, count in pairs(list) do
		local tier = TIER[itemID]
		-- An entry kept by [Undo] while this kind is worn is left alone (0.77.4).
		if tier and tier.kind ~= kind and type(count) == "number" and holds[itemID] ~= kind then
			local to = LADDERS[kind][tier.rank]
			if to and (not swap or tier.rank > swap.from.rank) then swap = { from = tier, to = to, count = count, kind = kind, word = word } end
		end
	end
	return swap
end

-- [Mark as scrap] for ammo of a tier still in the bags (and not marked yet): one chat line.
local function OfferScrap(tier)
	local ok, count = pcall(C_Item.GetItemCount, tier.id)
	if not ok or type(count) ~= "number" or issecretvalue and issecretvalue(count) or count <= 0 then return false end
	if ns.Scrap and ns.Scrap.Marked and ns.Scrap.Marked(tier.id) then return false end
	ns.Print(("%d %s left in your bags. |Haddon:SpookieUIAmmoScrap:%d|h|cff4fc3f7[Mark as scrap]|r|h"):format(count, ItemLink(tier), tier.id))
	return true
end

local lastSwap -- { from, to, count, toBefore, list } for [Undo]
-- 0.98.0: list = the restock list it changed (RestockLists.lua): [Undo] after a switch to another list does nothing.
local function ActiveList() return ns.RestockLists and ns.RestockLists.Active() or nil end

-- The kind the weapon fires, then the best tier for the level (0.97.0: the upgrade prompt's Automatic, always).
local function AutoSwap(noScrap)
	if not KindAlertOn() then return false end
	local swap = FindKindSwap()
	if not swap then
		Upgrade()
		return false
	end
	local list = RestockList(true)
	local count = list[swap.from.id]
	if count == nil then return false end
	local toBefore = list[swap.to.id]
	list[swap.from.id] = nil
	list[swap.to.id] = math.max(tonumber(toBefore) or 0, count)
	lastSwap = { from = swap.from.id, to = swap.to.id, count = count, toBefore = toBefore, kind = swap.kind, list = ActiveList() }
	ns.Print(("Restock list: %s -> %s (your %s) |Haddon:SpookieUIAmmoUndo:%d|h|cff4fc3f7[Undo]|r|h"):format(ItemLink(swap.from),
		ItemLink(swap.to), swap.word or "weapon", swap.from.id))
	if not noScrap then OfferScrap(swap.from) end
	RefreshPanel()
	Upgrade()
	return true
end

-- [Undo]: the list as it was, and this entry left alone until the weapon changes kind.
local function UndoSwap(fromID)
	local s = lastSwap
	if not (s and s.from == fromID) then ns.Print("restock: nothing to undo.") return false end
	if s.list ~= ActiveList() then
		lastSwap = nil
		ns.Print("restock: nothing to undo - another restock list is active now.")
		return false
	end
	lastSwap = nil
	local list = RestockList(true)
	list[s.from] = s.count
	list[s.to] = s.toBefore
	Holds(true)[s.from] = s.kind
	local tier = TIER[s.from]
	ns.Print(("Restock list: %s kept; not bought while your weapon shoots the other kind."):format(tier and ItemLink(tier) or tostring(s.from)))
	RefreshPanel()
	return true
end

-- The quiver or ammo pouch in a bag slot: "quiver" / "pouch", its itemID; nil without one.
local function AmmoBag()
	if not (C_Container and C_Container.ContainerIDToInventoryID) then return nil end
	for bag = 1, NUM_BAG_SLOTS or 4 do
		local okSlot, slot = pcall(C_Container.ContainerIDToInventoryID, bag)
		local id = okSlot and type(slot) == "number" and GetInventoryItemID("player", slot) or nil
		if type(id) == "number" and not (issecretvalue and issecretvalue(id)) then
			local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(id)
			if classID == QUIVER_CLASS and BAG_KIND[subclassID] then return BAG_KIND[subclassID], id end
		end
	end
	return nil
end

-- The worn weapon and the ammo bag disagree: { have = "quiver" | "pouch", need = the other, word = "gun" ... }.
local function BagMismatch()
	local rl = ns.RestockLevel
	local kind, word
	if rl then kind, word = rl.RangedKind() end
	local have, bagID = AmmoBag()
	if not (kind and have) then return nil end
	if kind == "bullet" and have == "quiver" then return { have = have, need = "pouch", word = word, bag = bagID, kind = kind } end
	if kind == "arrow" and have == "pouch" then return { have = have, need = "quiver", word = word, bag = bagID, kind = kind } end
	return nil
end

local BAG_WORD = { quiver = "a quiver", pouch = "an ammo pouch" }
local function BagEntry(mismatch) return { need = mismatch.need, label = BAG_WORD[mismatch.need] } end

local bagHit
local function BagTooltip(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local mismatch = not Reminders.Forced("ammoBag") and BagMismatch() or { have = "quiver", need = "pouch", word = "gun", kind = "bullet" }
	local holds = mismatch.have == "quiver" and "A quiver holds arrows only" or "An ammo pouch holds shot only"
	GameTooltip:SetText(holds, NORMAL_FONT_COLOR:GetRGB())
	GameTooltip:AddLine(("Your %s shoots %s: %s fits it."):format(mismatch.word or "weapon", KIND_WORDS[mismatch.kind] or "ammo", BAG_WORD[mismatch.need]), 1, 1, 1, true)
	local vendor = not Reminders.Forced("ammoBag") and ns.RestockLevel and ns.RestockLevel.Vendor({ BagEntry(mismatch) }) or nil
	if vendor then
		GameTooltip:AddLine(("Nearest: %s%s"):format(vendor.name, vendor.bags and (" - " .. vendor.bags) or ""), 1, 1, 1, true)
	end
	GameTooltip:AddLine(CRAFTED[mismatch.need], 0.52, 0.54, 0.57, true)
	if vendor then
		GameTooltip:AddLine("Click: guide me to " .. vendor.name, GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
	end
	GameTooltip:Show()
end

-- A row's mouse area (a plain button over the whole row; the stack holds nothing protected).
local function Hit(key, tooltip, click)
	local row = ns.AlertStack.Row(key)
	if not row then return nil end
	local hit = CreateFrame("Button", nil, row)
	hit:SetAllPoints(row)
	hit:RegisterForClicks("LeftButtonUp")
	hit:SetScript("OnEnter", Guard(tooltip))
	hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	hit:SetScript("OnClick", Guard(function()
		GameTooltip:Hide()
		if not Reminders.Forced(key) then click() end
	end))
	ns.AlertStack.WatchHover(hit, key) -- the row's "Hide for now" box shows while the row is pointed at
	return hit
end

function UpdateKindRows()
	if not (Reminders and Reminders.Put) then return end
	-- The list's ammo of the other kind: swapped by itself (0.77.4; no alert row any more).
	AutoSwap()
	-- In town only (Reminders.InTown): where new ammo or a bag is bought (the user, 2026-11-08).
	if not (KindAlertOn() and Reminders.Calm() and Reminders.InTown and Reminders.InTown()) then
		Reminders.Put("ammoBag", nil)
	else
		local mismatch = BagMismatch()
		Reminders.Put("ammoBag", mismatch and { text = mismatch.have == "quiver" and "Quiver holds no shot" or "Ammo pouch holds no arrows",
			color = Reminders.Colors.YELLOW, icon = C_Item.GetItemIconByID(mismatch.bag) or "Interface\\Icons\\INV_Misc_Quiver_01" } or nil)
	end
	if ns.AlertStack.Get("ammoBag") and not bagHit then
		bagHit = Hit("ammoBag", BagTooltip, function()
			local mismatch = BagMismatch()
			if mismatch and ns.RestockLevel then ns.RestockLevel.Detour({ BagEntry(mismatch) }) end
		end)
	end
end

-- The weapon changed kind: the list's ammo swapped (one line with [Undo]), and [Mark as scrap] for the old kind's ammo
-- in the bags.
local function OnWeaponChanged()
	local rl = ns.RestockLevel
	local db = DB()
	if not (rl and db) then return end
	local kind, word = rl.RangedKind()
	local seen = ns.PerCharacter(db, "ammoWorn")
	local old = seen.kind
	if kind then seen.kind = kind end
	if not (kind and old and old ~= kind and KindAlertOn()) then return end
	-- Another kind: the entries kept by [Undo] are free again, and the list follows the weapon (one line, [Undo]).
	wipe(Holds())
	AutoSwap(true)
	for _, tier in ipairs(LADDERS[old] or {}) do OfferScrap(tier) end
	-- Back to a weapon whose ammo was marked as scrap before: offer to unmark it.
	for _, tier in ipairs(LADDERS[kind] or {}) do
		if ns.Scrap and ns.Scrap.Marked and ns.Scrap.Marked(tier.id) then
			ns.Print(("%s is marked as scrap but fits your %s. |Haddon:SpookieUIAmmoKeep:%d|h|cff4fc3f7[Unmark]|r|h"):format(ItemLink(tier), word or "weapon", tier.id))
		end
	end
	local mismatch = BagMismatch()
	if mismatch then
		ns.Print(("Your %s is for %s: %s fits your %s (the alert row guides you to a vendor)."):format(mismatch.have == "quiver" and "quiver" or "ammo pouch",
			KIND_WORDS[old] or "the old ammo", BAG_WORD[mismatch.need], word or "weapon"))
	end
end

local kindEvents = CreateFrame("Frame")
kindEvents:SetScript("OnEvent", Guard(function(_, event, slot)
	-- A level-up: the list's ammo to the best tier the level allows (UnitLevel may still say the old level: its arg).
	if event == "PLAYER_LEVEL_UP" then
		if type(slot) == "number" then levelSeen = slot end
		Upgrade()
		return
	end
	-- The ranged slot changed, or a loading screen (the kind worn is recorded; a change while logged out tells too).
	if event == "PLAYER_ENTERING_WORLD" or slot == (INVSLOT_RANGED or 18) then OnWeaponChanged() end
	UpdateKindRows()
end))
-- Listened to only while Restock is on (plan 2026-10-12 Task 28). Turned on after the login, the kind worn now is
-- recorded quietly: a weapon changed while it was off is not a change it missed.
local kindListening = false
local function KindListen()
	local on = KindAlertOn()
	if on == kindListening then return end
	kindListening = on
	kindEvents:UnregisterAllEvents()
	if not on then return end
	for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP" }) do
		if C_EventUtils.IsEventValid(event) then kindEvents:RegisterEvent(event) end
	end
	local rl, db = ns.RestockLevel, DB()
	if rl and db and ns.Features and ns.Features.SnapshotTaken and ns.Features.SnapshotTaken() then
		local kind = rl.RangedKind()
		if kind then ns.PerCharacter(db, "ammoWorn").kind = kind end
	end
end
if Reminders and Reminders.Register then
	-- bags: a quiver or pouch put in or taken out changes the row (Reminders hears BAG_UPDATE_DELAYED while it is on).
	Reminders.Register({ keys = { "ammoBag" }, update = function() UpdateKindRows() end, on = KindAlertOn, bags = true })
end

-- [Undo], [Unmark] and [Mark as scrap] in the chat lines (Blizzard's addon link handler raises "SetItemRef").
local function OnLink(_, link)
	if type(link) ~= "string" or issecretvalue and issecretvalue(link) then return end
	local undo = tonumber(link:match("^addon:SpookieUIAmmoUndo:(%d+)"))
	if undo then UndoSwap(undo) UpdateKindRows() return end
	local unmark = tonumber(link:match("^addon:SpookieUIAmmoKeep:(%d+)"))
	if unmark and TIER[unmark] and ns.Scrap and ns.Scrap.CharacterList then
		ns.Scrap.CharacterList()[unmark] = nil
		if ns.Scrap.AccountList then ns.Scrap.AccountList()[unmark] = nil end
		if ns.Scrap.RedrawAll then ns.Scrap.RedrawAll() end
		ns.Print(("%s is no longer marked as scrap."):format(ItemLink(TIER[unmark])))
		return
	end
	local id = tonumber(link:match("^addon:SpookieUIAmmoScrap:(%d+)"))
	if id and TIER[id] and ns.Scrap and ns.Scrap.CharacterList then
		-- An old line clicked after the weapon changed back: this ammo fits again (review 0.77.3).
		local rl = ns.RestockLevel
		local worn
		if rl then worn = rl.RangedKind() end
		if worn == TIER[id].kind then
			ns.Print(("%s fits the weapon you wear now: not marked as scrap."):format(ItemLink(TIER[id])))
			return
		end
		ns.Scrap.CharacterList()[id] = true
		if ns.Scrap.RedrawAll then ns.Scrap.RedrawAll() end
		ns.Print(("%s marked as scrap: sold at the next vendor (Sell scrap). Alt-click it in the bags to unmark."):format(ItemLink(TIER[id])))
	end
end
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("SetItemRef", Guard(OnLink), LADDERS)
end

--------------------------------------------------------------------------------
-- For the Merchant page (its Restock section has the row) and the harness
--------------------------------------------------------------------------------

ns.AmmoUpgrade = {
	-- Merchant.lua's Refresh: the kind and level events follow Restock.
	Refresh = function() KindListen() end,
	FindKindSwap = FindKindSwap,
	BagMismatch = BagMismatch,
	UpdateKindRows = function() UpdateKindRows() end,
	-- At a vendor's window (Merchant.lua) and for the harness: the kind, then the tier.
	AutoSwap = function() return AutoSwap() end,
	Holds = function() return Holds(true) end, -- the harness writes into it
	BagTooltip = BagTooltip,
	Hits = function() return nil, bagHit end, -- (the ammo kind row went in 0.77.4)
	OnLink = function(link) Guard(OnLink)(nil, link) end, -- the chat links, for the harness
	FindOffer = FindOffer,
	Upgrade = Upgrade,
}
