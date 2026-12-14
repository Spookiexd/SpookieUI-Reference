-- Scrap marker (wave 6, docs/mockups/wave6.html section 6 and its Spec "6. Scrap marker"; Merchant > Scrap).
--   * Mark: Alt-click an item in the bags marks it scrap (for the account by default, or this character: the Merchant
--     page's New marks); Alt-click again unmarks it. An item a rule calls scrap is kept with an Alt-click instead
--     (and un-kept with the next). Never in the bank (bags 0-5 only) and never at the vendor's buyback.
--   * Look: Blizzard's junk coin (atlas bags-junkcoin, ContainerFrame.xml's JunkIcon: OVERLAY sublevel 5, TOPLEFT 1, 0,
--     its atlas size 20 x 18) as our own texture on our own overlay frame (a child of the item button two levels above
--     it, kept in a weak-keyed table) - Blizzard's JunkIcon is never touched. Wave 4's upgrade arrow (BagMarks.lua)
--     hides on a scrap slot. The coin arrives with alpha 0 -> 1 and scale 0.85 -> 1 in 120 ms, leaves in 100 ms.
--   * Rules (each a Merchant page option): gear you can't wear - C_PlayerInfo.CanUseItem false and an armour or weapon
--     type the class never learns (commons, and uncommons once soulbound: a bind-on-equip green is worth more at the
--     Auction House); old commons - quality 1 armour or weapons whose required level is N or more below yours (not
--     shirts, tabards, fishing poles). Never by a rule: a profession's tool (Data/Tools.lua). Never: quest items, items
--     a quest in your log wants (an objective names them, or Data/QuestItems.lua ties them to it:
--     ns.QuestItems.Wanted), the Hearthstone, items without a sell price, items of an equipment set, consumables (0.99.520:
--     a friend's flasks were sold; one stray Alt-click, the self-cast key, is enough to mark) - marked or not.
--   * Sell: at a vendor, after Merchant's own junk sale, one C_Container.UseContainerItem every 1/6 s - six a second,
--     spaced, never a burst (the call has no restriction flag and Merchant.lua already sells junk from timers -
--     rulebook "Auction House: Deals v2"); it waits while Merchant's own queue (junk, restock) is running; a sale is
--     counted when the bag slot no longer holds the item; the run ends when a scan finds nothing left (an item the
--     vendor refuses three times is passed over) or at MERCHANT_CLOSED; one chat line that names what went (the first
--     five, the rest counted). Blizzard's buyback keeps the last 12.
--   * The Scrap list (own window, an overlay of the Merchant page like the Restock list): Both / Account / This
--     character, Remove on hover, Export ("SUI-SCRAP1:id,id,...") and Import (a live "N items found, M new"; Add never
--     removes).
-- Saved (records, Core.lua ns.RECORDS): merchant.scrapAccount { [itemID] = true }, merchant.scrapLists[character]
-- { [itemID] = true }, merchant.scrapKeep { [itemID] = true }.

local _, ns = ...

local Scrap = {}
ns.Scrap = Scrap

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("scrap")

local COIN = "bags-junkcoin"
local STEP = 1 / 6 -- seconds between two sales: six a second
local TRIES = 3 -- sales of one slot the vendor may refuse before it is passed over this visit
local MAX_ID = 9999999
local HEARTHSTONE = 6948
local LAST_BAG = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5
local PREFIX = "SUI-SCRAP1:"
local ARMOR, WEAPON, QUEST = 4, 2, 12
local CONSUMABLE = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0 -- food, potions, elixirs, flasks (ammo is not)
if Enum and Enum.ItemClass then ARMOR, WEAPON, QUEST = Enum.ItemClass.Armor or 4, Enum.ItemClass.Weapon or 2, Enum.ItemClass.Questitem or 12 end

local Plain = ns.Plain
-- Profession tools (Data/Tools.lua: the client's own list, data-sources/build-tools.js): no rule calls one scrap.
local TOOLS = ns.Data and ns.Data.Tools or {}
local NAMED = 5 -- sold items the chat line names; the rest are counted

local function DB() return ns.GetDB and ns.GetDB("merchant") end

--------------------------------------------------------------------------------
-- Lists
--------------------------------------------------------------------------------

local function AccountList()
	local db = DB()
	if not db then return {} end
	db.scrapAccount = type(db.scrapAccount) == "table" and db.scrapAccount or {}
	return db.scrapAccount
end

local function CharacterList()
	local db = DB()
	if not db then return {} end
	return ns.PerCharacter(db, "scrapLists")
end

local function KeepList()
	local db = DB()
	if not db then return {} end
	db.scrapKeep = type(db.scrapKeep) == "table" and db.scrapKeep or {}
	return db.scrapKeep
end

Scrap.AccountList, Scrap.CharacterList, Scrap.KeepList = AccountList, CharacterList, KeepList

-- "account" / "character" for a marked item (the account's mark wins), else nil.
function Scrap.Marked(itemID)
	if AccountList()[itemID] then return "account" end
	if CharacterList()[itemID] then return "character" end
	return nil
end

--------------------------------------------------------------------------------
-- Rules
--------------------------------------------------------------------------------

local A = Enum and Enum.ItemArmorSubclass or {}
local CLOTH, LEATHER, MAIL, PLATE = A.Cloth or 1, A.Leather or 2, A.Mail or 3, A.Plate or 4
local SHIELD, LIBRAM, IDOL, TOTEM = A.Shield or 6, A.Libram or 7, A.Idol or 8, A.Totem or 9
local ARMOR_MISC, COSMETIC = A.Generic or 0, A.Cosmetic or 5

-- What each class can ever wear (vanilla): its heaviest armour (hunters and shamans learn mail at 40, warriors and
-- paladins plate at 40: those are not "never"), shields, relics.
local HEAVIEST = { WARRIOR = PLATE, PALADIN = PLATE, HUNTER = MAIL, SHAMAN = MAIL, ROGUE = LEATHER, DRUID = LEATHER,
	MAGE = CLOTH, PRIEST = CLOTH, WARLOCK = CLOTH }
local SHIELDS = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local RELIC = { [LIBRAM] = "PALADIN", [IDOL] = "DRUID", [TOTEM] = "SHAMAN" }

local W = Enum and Enum.ItemWeaponSubclass or {}
local function Set(...) local s = {} for _, v in ipairs({ ... }) do if v then s[v] = true end end return s end
local AXE1, AXE2, BOW, GUN = W.Axe1H or 0, W.Axe2H or 1, W.Bows or 2, W.Guns or 3
local MACE1, MACE2, POLE, SWORD1, SWORD2 = W.Mace1H or 4, W.Mace2H or 5, W.Polearm or 6, W.Sword1H or 7, W.Sword2H or 8
local STAFF, FIST, GENERIC, DAGGER, THROWN = W.Staff or 10, W.Unarmed or 13, W.Generic or 14, W.Dagger or 15, W.Thrown or 16
local XBOW, WAND, FISHING = W.Crossbow or 18, W.Wand or 19, W.Fishingpole or 20
-- The weapon skills each class can ever learn (vanilla trainers).
local WEAPONS = {
	WARRIOR = Set(AXE1, AXE2, BOW, GUN, MACE1, MACE2, POLE, SWORD1, SWORD2, STAFF, FIST, DAGGER, THROWN, XBOW),
	PALADIN = Set(AXE1, AXE2, MACE1, MACE2, POLE, SWORD1, SWORD2),
	HUNTER = Set(AXE1, AXE2, BOW, GUN, POLE, SWORD1, SWORD2, STAFF, FIST, DAGGER, THROWN, XBOW),
	ROGUE = Set(BOW, GUN, MACE1, SWORD1, FIST, DAGGER, THROWN, XBOW),
	PRIEST = Set(MACE1, STAFF, DAGGER, WAND),
	SHAMAN = Set(AXE1, AXE2, MACE1, MACE2, STAFF, FIST, DAGGER),
	MAGE = Set(SWORD1, STAFF, DAGGER, WAND),
	WARLOCK = Set(SWORD1, STAFF, DAGGER, WAND),
	DRUID = Set(MACE1, MACE2, STAFF, FIST, DAGGER),
}
Scrap.WEAPONS, Scrap.HEAVIEST = WEAPONS, HEAVIEST

-- True when the class can never use this armour or weapon type.
function Scrap.NeverLearns(class, classID, subclassID)
	if classID == ARMOR then
		if subclassID == ARMOR_MISC or subclassID == COSMETIC then return false end
		if subclassID == SHIELD then return not SHIELDS[class] end
		if RELIC[subclassID] then return RELIC[subclassID] ~= class end
		local heaviest = HEAVIEST[class]
		return heaviest ~= nil and subclassID >= CLOTH and subclassID <= PLATE and subclassID > heaviest
	elseif classID == WEAPON then
		if subclassID == GENERIC or subclassID == FISHING then return false end
		local set = WEAPONS[class]
		return set ~= nil and not set[subclassID]
	end
	return false
end

-- An enchant on the item (the second field of its link; empty without one).
local function Enchanted(link)
	local enchant = type(link) == "string" and link:match("|Hitem:%d+:(%d+)") or nil
	return enchant ~= nil and enchant ~= "0"
end

-- facts = { id, quality, classID, subclassID, equipLoc, reqLevel, sellPrice, bound, questItem, inSet, link }
-- settings = { unwearable, oldCommons, levelsBelow, level, class, canUse = fn(id) }
-- Returns the rule's reason ("Gear you can't wear" / "Old common") or nil.
function Scrap.Rule(facts, settings)
	if not facts or not settings then return nil end
	if facts.id == HEARTHSTONE or facts.questItem or facts.inSet or facts.classID == QUEST then return nil end
	if not facts.sellPrice or facts.sellPrice <= 0 then return nil end
	-- A profession's tool is never scrap by a rule (audit 2026-11-11, the launch client's item table): Rock Chipper is
	-- a two-handed axe with a level of 12 ("Old common" from level 20), Keen Skinning Knife a soulbound dagger and
	-- Mithril Blacksmith Hammer a soulbound thrown weapon ("Gear you can't wear" for a class without that skill). The
	-- player's own mark (Alt-click) still sells one.
	if TOOLS[facts.id] then return nil end
	-- Somebody enchanted it: never scrap by a rule (report 20261205-054413: white boots with a speed enchant, handed
	-- from alt to alt, were an Old common the moment they left the mailbox). The player's own mark still sells one.
	if Enchanted(facts.link) then return nil end
	if facts.classID ~= ARMOR and facts.classID ~= WEAPON then return nil end
	if facts.equipLoc == "INVTYPE_BODY" or facts.equipLoc == "INVTYPE_TABARD" then return nil end
	local quality = facts.quality or 1
	if settings.unwearable and (quality <= 1 or (quality == 2 and facts.bound)) then
		local canUse = settings.canUse and settings.canUse(facts.id)
		if canUse == false and Scrap.NeverLearns(settings.class, facts.classID, facts.subclassID) then return "Gear you can't wear" end
	end
	if settings.oldCommons and quality == 1 and facts.classID ~= nil then
		if facts.classID == WEAPON and (facts.subclassID == FISHING or facts.subclassID == GENERIC) then return nil end
		if facts.classID == ARMOR and (facts.subclassID == ARMOR_MISC or facts.subclassID == COSMETIC) then return nil end
		local req = facts.reqLevel or 0
		if req <= (settings.level or 1) - (settings.levelsBelow or 8) then return "Old common" end
	end
	return nil
end

local function CanUse(id)
	if not (C_PlayerInfo and C_PlayerInfo.CanUseItem) then return nil end
	local ok, usable = pcall(C_PlayerInfo.CanUseItem, id)
	if ok then return Plain(usable, "boolean") end
	return nil
end

-- The slots' answers, shared by the coin pass, BagMarks' arrows, the tooltip and the sale (audit 2026-10-08 M7: every
-- slot's facts, item info and a new settings table, twice per bag update; performance audit 2026-10-11 item 10: then
-- still wiped on every new frame). A slot's answer is kept while its bag has not been read again: the shared snapshot
-- (UI/Bags.lua) replaces a bag's info tables only when that bag changed (BAG_UPDATE, ITEM_LOCK_CHANGED, a bag swapped),
-- so an answer holds the info table it was made from and is made again once that table is gone - only the changed
-- bag's slots. Its link must match too. A change of lists or rules (Scrap.RedrawAll: marks, options, a level up) and
-- each vendor visit (Scrap.Sell) bump the version: every answer and the settings go.
local memoVersion, memoSettings = 0, nil
local levelUp -- the level PLAYER_LEVEL_UP named (UnitLevel may still read the old one at that event)
local memo = {} -- bag * 1000 + slot -> { info, link, reason, facts, kept }
local function Memo()
	if memo.version ~= memoVersion then
		wipe(memo)
		memo.version, memoSettings = memoVersion, nil
	end
	return memo
end

local function Settings()
	Memo()
	if memoSettings then return memoSettings end
	local db = DB() or {}
	local _, class = UnitClass("player")
	local level = Plain(UnitLevel("player"), "number") or 1
	if levelUp and levelUp > level then level = levelUp end
	memoSettings = { unwearable = db.scrapUnwearable, oldCommons = db.scrapOldCommons, levelsBelow = tonumber(db.scrapLevelsBelow) or 8,
		level = level, class = Plain(class, "string"), canUse = CanUse,
		-- what the quest log wants, read once per answer version (a quest taken or dropped redraws: Scrap.Refresh's events)
		wanted = ns.QuestItems and ns.QuestItems.Wanted and ns.QuestItems.Wanted() or nil }
	return memoSettings
end

-- What the game says of a bag slot, or nil (empty, secret).
-- The slot's info from the shared snapshot (UI/Bags.lua, audit 2026-10-08 H3: no info table of our own per slot).
local function Facts(bag, slot)
	local info = ns.Bags.Info(bag, slot)
	if type(info) ~= "table" then return nil end
	local id = Plain(info.itemID, "number")
	if not id then return nil end
	local facts = { id = id, quality = Plain(info.quality, "number"), bound = Plain(info.isBound, "boolean"),
		count = Plain(info.stackCount, "number") or 1, locked = Plain(info.isLocked, "boolean"), link = Plain(info.hyperlink, "string") }
	if Plain(info.hasNoValue, "boolean") then facts.sellPrice = 0 end
	local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(id)
	facts.equipLoc, facts.classID, facts.subclassID = Plain(equipLoc, "string"), Plain(classID, "number"), Plain(subclassID, "number")
	local okInfo, name, _, _, _, reqLevel, _, _, _, _, _, sellPrice = pcall(C_Item.GetItemInfo, facts.link or id)
	if okInfo and Plain(name, "string") then
		facts.reqLevel = Plain(reqLevel, "number")
		facts.name = Plain(name, "string")
		if facts.sellPrice == nil then facts.sellPrice = Plain(sellPrice, "number") end
	end
	if C_Container.GetContainerItemQuestInfo then
		local okQ, quest = pcall(C_Container.GetContainerItemQuestInfo, bag, slot)
		if okQ and type(quest) == "table" and (Plain(quest.isQuestItem, "boolean") or Plain(quest.questID, "number")) then facts.questItem = true end
	end
	if C_Container.GetContainerItemEquipmentSetInfo then
		local okS, inSet = pcall(C_Container.GetContainerItemEquipmentSetInfo, bag, slot)
		if okS and Plain(inSet, "boolean") then facts.inSet = true end
	end
	return facts
end
Scrap.Facts = Facts

-- Never scrap, marked or not: the Hearthstone, quest items, equipment-set items, items without a sell price, consumables.
local function Never(facts)
	return facts.id == HEARTHSTONE or facts.questItem or facts.inSet or facts.classID == QUEST or facts.classID == CONSUMABLE or facts.sellPrice == 0
end
Scrap.Never = Never

-- Why a bag slot is scrap - "account" / "character" (marked), a rule's reason - or nil (not scrap, kept, never).
local function Compute(bag, slot, facts)
	facts = facts or Facts(bag, slot)
	if not facts then return nil end
	if Never(facts) then return nil, facts end
	-- A quest in your log wants it (an objective names it, or the data ties it to that quest): never scrap, not even
	-- marked (2026-11-06: Weapons of Choice's weapons, which the game does not flag as quest items, were sold).
	local wanted = Settings().wanted
	if wanted and ns.QuestItems.WantedItem(wanted, facts.id, facts.name) then return nil, facts end
	local mark = Scrap.Marked(facts.id)
	if mark then return mark, facts end
	if KeepList()[facts.id] then return nil, facts, true end
	local reason = Scrap.Rule(facts, Settings())
	return reason, facts
end

function Scrap.State(bag, slot, facts)
	if facts or type(bag) ~= "number" or type(slot) ~= "number" then
		return Compute(bag, slot, facts)
	end
	local info = ns.Bags.Info(bag, slot)
	local link = info and Plain(info.hyperlink, "string") or nil
	if not link then return Compute(bag, slot) end
	local m = Memo()
	local key = bag * 1000 + slot
	local hit = m[key]
	if hit and hit.info == info and hit.link == link then return hit.reason, hit.facts, hit.kept end
	local reason, found, kept = Compute(bag, slot)
	-- Item info not loaded yet (no level read): not kept, the next pass asks again.
	if found and found.reqLevel ~= nil then
		m[key] = { info = info, link = link, reason = reason, facts = found, kept = kept }
	else
		m[key] = nil
	end
	return reason, found, kept
end

function Scrap.IsScrap(bag, slot)
	local db = DB()
	if not (db and db.sellScrap) or type(bag) ~= "number" or bag < 0 or bag > LAST_BAG then return false end
	return Scrap.State(bag, slot) ~= nil
end

--------------------------------------------------------------------------------
-- The coin on Blizzard's bag buttons (our own overlay frame and texture)
--------------------------------------------------------------------------------

local overlays = setmetatable({}, { __mode = "k" }) -- item button -> our overlay
local clickHooked = setmetatable({}, { __mode = "k" })
local frameHooked = setmetatable({}, { __mode = "k" })
local dirty = setmetatable({}, { __mode = "k" })
local scheduled = false

local function Where(button)
	if ns.BagMarks and ns.BagMarks.Where then return ns.BagMarks.Where(button) end
	if type(button.GetBagID) == "function" then return Plain(button:GetBagID(), "number"), Plain(button:GetID(), "number") end
end

local function Overlay(button)
	local o = overlays[button]
	if o then return o end
	o = CreateFrame("Frame", nil, button)
	o:SetAllPoints(button)
	o:SetFrameLevel(button:GetFrameLevel() + 2)
	o:EnableMouse(false)
	o.coin = o:CreateTexture(nil, "OVERLAY", nil, 5)
	o.coin:SetAtlas(COIN)
	o.coin:SetSize(20, 18)
	o.coin:SetPoint("TOPLEFT", 1, 0)
	o.coin:Hide()
	overlays[button] = o
	return o
end

local function NoMotion() return Motion.reduced or InCombatLockdown() end

-- animate: the player's own Alt-click (anything else lands at once).
local function DrawCoin(button, bag, slot, animate)
	local db = DB()
	local on = db and db.sellScrap
	local scrap = on and bag and slot and bag >= 0 and bag <= LAST_BAG and Scrap.State(bag, slot) ~= nil
	local o = overlays[button]
	if not scrap then
		if not (o and o.coin:IsShown()) then return end
		Motion.Stop(o.coin, "coin")
		if animate and not NoMotion() then
			Motion.Run(o.coin, "coin", 0.1, 0, function(p) o.coin:SetAlpha(1 - p) end, function() o.coin:Hide() o.coin:SetAlpha(1) end, function(t) return t * t end)
		else
			o.coin:Hide()
		end
		return
	end
	o = Overlay(button)
	local was = o.coin:IsShown()
	o.coin:Show()
	if animate and not was and not NoMotion() then
		o.coin:SetAlpha(0)
		o.coin:SetScale(0.85)
		Motion.Run(o.coin, "coin", 0.12, 0, function(p)
			o.coin:SetAlpha(p)
			o.coin:SetScale(0.85 + 0.15 * p)
		end)
	elseif not was then
		Motion.Stop(o.coin, "coin")
		o.coin:SetAlpha(1)
		o.coin:SetScale(1)
	end
end

local Toggle

-- Alt alone on a bag item (Blizzard's own OnClick ran first: an Alt-click does nothing of its own there).
local function OnItemClick(button, mouseButton)
	if mouseButton ~= "LeftButton" or not IsAltKeyDown() or IsShiftKeyDown() or IsControlKeyDown() then return end
	local db = DB()
	if not (db and db.sellScrap) then return end
	local bag, slot = Where(button)
	if not (bag and slot) then return end
	Toggle(bag, slot, button)
end

local function HookButton(button)
	if clickHooked[button] or type(button.HookScript) ~= "function" then return end
	clickHooked[button] = true
	button:HookScript("OnClick", Guard(OnItemClick))
end

local function ContainerFrames()
	if ns.BagMarks and ns.BagMarks.ContainerFrames then return ns.BagMarks.ContainerFrames() end
	return {}
end

local function EachButton(frame, fn)
	if ns.BagMarks and ns.BagMarks.EachButton then ns.BagMarks.EachButton(frame, fn) end
end

local function Pass()
	scheduled = false
	for frame in pairs(dirty) do
		dirty[frame] = nil
		if frame:IsShown() then
			EachButton(frame, function(button)
				HookButton(button)
				local bag, slot = Where(button)
				DrawCoin(button, bag, slot, false)
			end)
		end
	end
end
Scrap.Pass = Guard(Pass)

local function MarkDirty(frame)
	dirty[frame] = true
	if scheduled then return end
	scheduled = true
	C_Timer.After(0.05, Scrap.Pass)
end

local function HookFrame(frame)
	if frameHooked[frame] or type(frame) ~= "table" then return end
	frameHooked[frame] = true
	-- The frame's items redrawn (its OnEvent, OnShow, ContainerFrame_UpdateAll, the items loaded: BagMarks.lua). Not a
	-- hooksecurefunc on its UpdateItems: rulebook "hooksecurefunc on a Blizzard manager frame broke its own event
	-- handler" (build 70291).
	if ns.BagMarks and ns.BagMarks.WatchContainer then
		ns.BagMarks.WatchContainer(frame, MarkDirty)
	else
		frame:HookScript("OnShow", function() MarkDirty(frame) end)
	end
end

function Scrap.RedrawAll()
	memoVersion = memoVersion + 1 -- a list, a rule or the level changed: no answer is kept, the settings are read again
	for _, frame in ipairs(ContainerFrames()) do
		HookFrame(frame)
		if frame:IsShown() then MarkDirty(frame) end
	end
	if ns.BagMarks and ns.BagMarks.MarkAll then ns.BagMarks.MarkAll() end -- the upgrade arrow of a slot that changed
end

-- The overlay of the button showing bag, slot (for the self-test), or nil.
function Scrap.ButtonFor(bag, slot)
	local found
	for _, frame in ipairs(ContainerFrames()) do
		if frame:IsShown() then
			EachButton(frame, function(button)
				local b, s = Where(button)
				if b == bag and s == slot then found = button end
			end)
		end
	end
	return found
end
function Scrap.Overlay(button) return overlays[button] end

--------------------------------------------------------------------------------
-- Marking
--------------------------------------------------------------------------------

local function ItemLinkOf(facts)
	if facts and facts.link then return facts.link end
	local name = facts and C_Item.GetItemNameByID(facts.id)
	return name and ("[" .. name .. "]") or ("item " .. tostring(facts and facts.id))
end

-- Alt-click: unmark a marked item; keep (or un-keep) a rule item; mark anything else for the New marks scope.
-- Returns what it did: "unmarked", "kept", "unkept", "marked", or nil (nothing to do: never-scrap items).
function Toggle(bag, slot, button)
	if type(bag) ~= "number" or bag < 0 or bag > LAST_BAG then return nil end
	local facts = Facts(bag, slot)
	if not facts then return nil end
	local db = DB()
	if not db then return nil end
	local did
	if Scrap.Marked(facts.id) then
		AccountList()[facts.id] = nil
		CharacterList()[facts.id] = nil
		did = "unmarked"
	elseif KeepList()[facts.id] then
		KeepList()[facts.id] = nil
		did = "unkept"
	elseif Scrap.Rule(facts, Settings()) then
		KeepList()[facts.id] = true
		did = "kept"
	else
		if Never(facts) then
			if facts.classID == CONSUMABLE then
				ns.Print(("%s: food, potions, flasks and other consumables are never sold as scrap."):format(ItemLinkOf(facts)))
			else
				local why = facts.inSet and "it is in an equipment set" or "it can't be sold"
				ns.Print(("%s: %s - not marked as scrap."):format(ItemLinkOf(facts), why))
			end
			return nil
		end
		if db.scrapScope == "character" then CharacterList()[facts.id] = true else AccountList()[facts.id] = true end
		did = "marked"
		ns.Print(("%s marked as scrap: sold at the next vendor. Alt-click it again to undo."):format(ItemLinkOf(facts)))
	end
	memoVersion = memoVersion + 1 -- the clicked slot's coin below reads the new lists, not a kept answer
	if button then DrawCoin(button, bag, slot, true) end
	Scrap.RedrawAll()
	if Scrap.RenderList then Scrap.RenderList() end
	if GameTooltip:IsShown() and button and GameTooltip:IsOwned(button) and GameTooltip.RefreshData then GameTooltip:RefreshData() end
	return did
end
Scrap.Toggle = function(bag, slot, button) return Guard(Toggle)(bag, slot, button) end

--------------------------------------------------------------------------------
-- Tooltip: "Scrap" orange + why; the Alt-click hint
--------------------------------------------------------------------------------

local SCOPE_WORD = { account = "Account", character = "This character" }

local function OnItemTooltip(tooltip)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() then return end
	local db = DB()
	if not (db and db.sellScrap) then return end
	local owner = tooltip:GetOwner()
	if type(owner) ~= "table" or not overlays[owner] and not clickHooked[owner] then return end
	local bag, slot = Where(owner)
	if not (bag and slot) or bag < 0 or bag > LAST_BAG then return end
	local state, _, kept = Scrap.State(bag, slot)
	local grey = DISABLED_FONT_COLOR
	if state then
		local orange = ORANGE_FONT_COLOR
		tooltip:AddDoubleLine("Scrap", SCOPE_WORD[state] or state, orange.r, orange.g, orange.b, grey.r, grey.g, grey.b)
		tooltip:AddLine(SCOPE_WORD[state] and "Alt-click: unmark" or "Alt-click: keep", grey.r, grey.g, grey.b)
	elseif kept then
		tooltip:AddLine("Kept from scrap  (Alt-click: scrap again)", grey.r, grey.g, grey.b)
	end
end

--------------------------------------------------------------------------------
-- Selling: six a second at a vendor, after the junk
--------------------------------------------------------------------------------

local selling = { on = false, visit = 0, sold = 0, value = 0 }

-- Every scrap item in the bags now: { bag, slot, id, value, link, name }.
function Scrap.InBags()
	local out = {}
	for bag = 0, LAST_BAG do
		for slot = 1, ns.Bags.NumSlots(bag) do
			local state, facts = Scrap.State(bag, slot)
			if state and facts and not facts.locked and (facts.sellPrice or 0) > 0 then
				out[#out + 1] = { bag = bag, slot = slot, id = facts.id, value = (facts.sellPrice or 0) * (facts.count or 1),
					link = facts.link, name = facts.name }
			end
		end
	end
	return out
end

-- The slot as the game has it now still holds the item, unlocked (the snapshot hears of a move only with BAG_UPDATE).
local function StillThere(item)
	local ok, info = pcall(C_Container.GetContainerItemInfo, item.bag, item.slot)
	if not ok or type(info) ~= "table" then return false end
	return Plain(info.itemID, "number") == item.id and not Plain(info.isLocked, "boolean")
end

local function SlotKey(item) return item.bag .. ":" .. item.slot .. ":" .. item.id end

-- What was sold, from the bags (not from the calls): every slot offered whose item is gone from it now. The chat
-- line names them (2026-11-11: "sold 3 scrap items" did not say which, so a sale by a rule could go unseen): the
-- first NAMED by link in the order they were offered (item.seq), the rest counted.
local function Count(offered)
	local sold, value, gone = 0, 0, {}
	for _, item in pairs(offered) do
		local ok, info = pcall(C_Container.GetContainerItemInfo, item.bag, item.slot)
		local id = ok and type(info) == "table" and Plain(info.itemID, "number") or nil
		if id ~= item.id then
			sold, value = sold + 1, value + item.value
			gone[#gone + 1] = item
		end
	end
	selling.sold, selling.value = sold, value
	if sold > 0 then
		table.sort(gone, function(a, b) return (a.seq or 0) < (b.seq or 0) end)
		local names = {}
		for index = 1, math.min(NAMED, #gone) do
			local item = gone[index]
			names[index] = item.link or item.name or ("item " .. item.id)
		end
		local list = table.concat(names, ", ")
		if sold > #names then list = ("%s and %d more"):format(list, sold - #names) end
		ns.Print(("sold %d scrap item%s for %s: %s."):format(sold, sold == 1 and "" or "s", ns.Money(value), list))
	end
end

-- The chat line half a second after the run ends: the last sale has left the bags by then.
local function Receipt()
	local offered = selling.offered or {}
	selling.offered = {}
	C_Timer.After(0.5, Guard(function() Count(offered) end))
end

-- One sale a step, the bags scanned again each time (they may have moved); the run ends when a scan finds nothing.
local function SellStep(visit)
	if not selling.on or visit ~= selling.visit then return end
	-- Merchant's own queue (junk sold one by one, restock purchases) goes first: never two sales in one step.
	if ns.MerchantBusy and ns.MerchantBusy() then
		C_Timer.After(STEP, Guard(function() SellStep(visit) end))
		return
	end
	local item
	for _, candidate in ipairs(Scrap.InBags()) do
		if (selling.tries[SlotKey(candidate)] or 0) < TRIES then item = candidate break end
	end
	if not item then
		selling.on = false
		Receipt()
		return
	end
	local key = SlotKey(item)
	selling.tries[key] = (selling.tries[key] or 0) + 1
	if not StillThere(item) then -- something else lies there now: nothing is sold, the bags are read again
		ns.Bags.MarkAll()
		C_Timer.After(STEP, Guard(function() SellStep(visit) end))
		return
	end
	-- its place in the order of the sale (the chat line names the first ones): kept when a slot is offered again
	local before = selling.offered[key]
	if before then
		item.seq = before.seq
	else
		selling.seq = (selling.seq or 0) + 1
		item.seq = selling.seq
	end
	selling.offered[key] = item
	C_Container.UseContainerItem(item.bag, item.slot)
	C_Timer.After(STEP, Guard(function() SellStep(visit) end))
end

-- Called by Merchant.lua at MERCHANT_SHOW (delay: after its junk sale).
function Scrap.Sell(delay)
	local db = DB()
	if not (db and db.sellScrap) then return end
	-- Fresh answers for the sale: an item put into an equipment set (or anything else no bag read shows) since the
	-- last answer is never sold from a kept one.
	memoVersion = memoVersion + 1
	selling.visit = selling.visit + 1
	selling.on, selling.sold, selling.value, selling.offered, selling.tries = true, 0, 0, {}, {}
	local visit = selling.visit
	C_Timer.After(delay or 0, Guard(function() SellStep(visit) end))
end

-- Whether a sale runs (Merchant.lua waits for its money before the restock plan, 0.97.0).
function Scrap.Busy() return selling.on == true end

function Scrap.Stop()
	if selling.on then
		selling.on = false
		Receipt()
	end
	selling.visit = selling.visit + 1
end

--------------------------------------------------------------------------------
-- Export and import: "SUI-SCRAP1:id,id,..."
--------------------------------------------------------------------------------

function Scrap.Encode(ids)
	local sorted = {}
	-- Only whole IDs 1..MAX_ID: NaN, infinities, fractions and anything else are left out.
	for _, id in ipairs(ids or {}) do
		if type(id) == "number" and id == id and id >= 1 and id <= MAX_ID and id % 1 == 0 then sorted[#sorted + 1] = id end
	end
	table.sort(sorted)
	return PREFIX .. table.concat(sorted, ",")
end

-- The item IDs of a string, or nil and why: it must be ours, IDs only, at most 2000 of them.
function Scrap.Decode(text)
	if type(text) ~= "string" then return nil, "nothing to read" end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text:sub(1, #PREFIX) ~= PREFIX then return nil, "not a scrap list" end
	local body = text:sub(#PREFIX + 1)
	if body == "" then return nil, "the list is empty" end
	local ids, seen = {}, {}
	for part in (body .. ","):gmatch("([^,]*),") do
		part = part:match("^%s*(.-)%s*$") -- spaces around an ID are fine, inside one ("1 2") they are not
		if not part:match("^%d+$") or #part > 7 then return nil, "not a scrap list" end
		local id = tonumber(part)
		if id <= 0 or id > MAX_ID then return nil, "not a scrap list" end
		if not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
		if #ids > 2000 then return nil, "too long" end
	end
	return ids
end

-- Adds ids to a scope's list (never removes); returns how many were new.
function Scrap.Import(ids, scope)
	local list = scope == "character" and CharacterList() or AccountList()
	local added = 0
	for _, id in ipairs(ids or {}) do
		if not list[id] then
			list[id] = true
			added = added + 1
		end
	end
	Scrap.RedrawAll()
	return added
end

-- found, new for a string against a scope's list (the import box's live line).
function Scrap.Preview(text, scope)
	local ids = Scrap.Decode(text)
	if not ids then return 0, 0 end
	local list = scope == "character" and CharacterList() or AccountList()
	local new = 0
	for _, id in ipairs(ids) do if not list[id] then new = new + 1 end end
	return #ids, new
end

-- The ids a view shows: "both", "account" or "character".
function Scrap.Ids(view)
	local ids, seen = {}, {}
	local function Add(list) for id in pairs(list) do if not seen[id] then seen[id] = true ids[#ids + 1] = id end end end
	if view ~= "character" then Add(AccountList()) end
	if view ~= "account" then Add(CharacterList()) end
	table.sort(ids)
	return ids
end

function Scrap.Remove(id)
	AccountList()[id] = nil
	CharacterList()[id] = nil
	Scrap.RedrawAll()
	if Scrap.RenderList then Scrap.RenderList() end
end

--------------------------------------------------------------------------------
-- The Scrap list (the Merchant page's overlay shows it; Merchant.lua builds the frame and calls Scrap.BuildList)
--------------------------------------------------------------------------------

local LIST_ROW, NAME_X, FOR_X = 30, 38, 300
local L = { view = "both", box = nil, importScope = "account", rows = {} }

local function QualityRGB(id)
	local _, _, quality = C_Item.GetItemInfo(id)
	quality = Plain(quality, "number")
	if quality and C_Item.GetItemQualityColor then
		local r, g, b = C_Item.GetItemQualityColor(quality)
		if type(r) == "number" then return r, g, b end
	end
	return Style.Color("text")
end

local function NewRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(ns.Panel.CONTENT, LIST_ROW)
	row.hair = Style.Solid(row, "BORDER", "hair")
	row.hair:SetPoint("TOPLEFT", 12, 0)
	row.hair:SetPoint("TOPRIGHT", 0, 0)
	row.hair:SetHeight(1)
	row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(18, 18)
	row.icon:SetPoint("LEFT", 12, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = Style.Text(row, 12, "text")
	row.name:SetPoint("LEFT", NAME_X, 0)
	row.name:SetWidth(FOR_X - NAME_X - 12)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.scope = Style.Text(row, 12, "muted")
	row.scope:SetPoint("LEFT", FOR_X, 0)
	row.remove = Widgets.Button(row, "Remove", function() if row.id then Scrap.Remove(row.id) end end)
	row.remove:SetHeight(22)
	row.remove:SetPoint("RIGHT", -6, 0)
	row.remove:Hide()
	local function Enter()
		row.hover:Show()
		row.remove:Show()
	end
	local function Leave()
		if row:IsMouseOver() then return end
		row.hover:Hide()
		row.remove:Hide()
		GameTooltip:Hide()
	end
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self)
		Enter()
		if self.id then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(self.id)
			GameTooltip:Show()
		end
	end)
	row:SetScript("OnLeave", Leave)
	row.remove:HookScript("OnEnter", Enter)
	row.remove:HookScript("OnLeave", Leave)
	return row
end

local function ScopeWord(id)
	local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(id)
	if Plain(classID, "number") == CONSUMABLE then return "Never sold" end -- marked before 0.99.520, or imported
	if AccountList()[id] then return "Account" end
	return "This character"
end

function Scrap.RenderList()
	local frame = L.frame
	if not (frame and frame:IsShown()) then return end
	local ids = Scrap.Ids(L.view)
	for index, id in ipairs(ids) do
		local row = L.rows[index] or NewRow(frame.child)
		L.rows[index] = row
		row.id = id
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -(index - 1) * LIST_ROW)
		row.hair:SetShown(index > 1)
		row.icon:SetTexture(C_Item.GetItemIconByID(id) or 134400)
		local name = C_Item.GetItemNameByID(id)
		if not Plain(name, "string") then
			if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
			name = "item " .. id
		end
		row.name:SetText(name)
		row.name:SetTextColor(QualityRGB(id))
		row.scope:SetText(ScopeWord(id))
		row:Show()
	end
	for index = #ids + 1, #L.rows do L.rows[index]:Hide() L.rows[index].id = nil end
	frame.child:SetHeight(math.max(1, #ids * LIST_ROW))
	frame.empty:SetShown(#ids == 0)
	local all = #Scrap.Ids("both")
	frame.meta:SetText(all == 1 and "1 item" or (all .. " items"))
	if L.box and L.box:IsShown() and L.mode == "import" then Scrap.ImportPreview() end
end

function Scrap.ImportPreview()
	local frame = L.frame
	if not frame then return end
	local text = frame.edit:GetText()
	if L.mode ~= "import" then frame.found:SetText("") return end
	if text == "" then
		frame.found:SetText("")
		frame.add:SetAlpha(0.35) frame.add:EnableMouse(false)
		return
	end
	local ids, why = Scrap.Decode(text)
	if not ids then
		frame.found:SetText(why == "too long" and "Too long for one list" or "Not a scrap list")
		frame.found:SetTextColor(Style.Color("danger"))
		frame.add:SetAlpha(0.35) frame.add:EnableMouse(false)
		return
	end
	local found, new = Scrap.Preview(text, L.importScope)
	frame.found:SetText(("%d item%s found, %d new"):format(found, found == 1 and "" or "s", new))
	frame.found:SetTextColor(Style.Color("ok"))
	frame.add:SetAlpha(new > 0 and 1 or 0.35)
	frame.add:EnableMouse(new > 0)
end

local function LayoutBox()
	local frame = L.frame
	local open = L.box:IsShown()
	frame.scroll:ClearAllPoints()
	frame.scroll:SetPoint("TOPLEFT", 0, -92)
	frame.scroll:SetPoint("BOTTOMRIGHT", 0, (open and 150 or 0) + 30)
end

local function OpenBox(mode)
	local frame = L.frame
	L.mode = mode
	L.box:Show()
	frame.boxTitle:SetText(mode == "export" and "Export" or "Import")
	frame.boxMeta:SetText(mode == "export" and "select it with Ctrl-A, copy with Ctrl-C" or "adds to the list, never removes")
	frame.add:SetShown(mode == "import")
	frame.importScope:SetShown(mode == "import")
	frame.found:SetText("")
	if mode == "export" then
		frame.edit:SetText(Scrap.Encode(Scrap.Ids(L.view)))
		frame.edit:SetFocus()
		frame.edit:HighlightText()
	else
		frame.edit:SetText("")
		frame.edit:SetFocus()
		Scrap.ImportPreview()
	end
	LayoutBox()
end

local function CloseBox()
	L.mode = nil
	L.box:Hide()
	L.frame.edit:ClearFocus()
	LayoutBox()
end
Scrap.OpenBox, Scrap.CloseBox = OpenBox, CloseBox

function Scrap.BuildList(frame, onDone)
	L.frame = frame
	local title = Style.Text(frame, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("Scrap list")
	frame.meta = Style.Text(frame, 11, "muted")
	frame.meta:SetPoint("LEFT", title, "RIGHT", 12, -1)
	local done = Widgets.Button(frame, "Done", function() CloseBox() onDone() end)
	done:SetSize(54, 22)
	done:SetPoint("TOPRIGHT", 0, 2)
	frame.done = done
	local import = Widgets.Button(frame, "Import", function() if L.box:IsShown() and L.mode == "import" then CloseBox() else OpenBox("import") end end)
	import:SetHeight(22)
	import:SetPoint("RIGHT", done, "LEFT", -8, 0)
	local export = Widgets.Button(frame, "Export", function() if L.box:IsShown() and L.mode == "export" then CloseBox() else OpenBox("export") end end)
	export:SetHeight(22)
	export:SetPoint("RIGHT", import, "LEFT", -8, 0)
	frame.export, frame.import = export, import

	frame.view = Widgets.Segmented(frame, { choices = { { value = "both", label = "Both" }, { value = "account", label = "Account" },
		{ value = "character", label = "This character" } }, onChange = function(value) L.view = value Scrap.RenderList() end })
	frame.view:SetPoint("TOPLEFT", 0, -34)
	frame.view:SetValue(L.view)

	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", 0, -68)
	head:SetSize(ns.Panel.CONTENT, 20)
	frame.head = head
	local itemHead = Style.Text(head, 11, "muted")
	itemHead:SetPoint("LEFT", NAME_X, 0)
	itemHead:SetText("Item")
	local forHead = Style.Text(head, 11, "muted")
	forHead:SetPoint("LEFT", FOR_X, 0)
	forHead:SetText("For")
	local rule = Style.Solid(head, "BORDER", "line")
	rule:SetPoint("BOTTOMLEFT")
	rule:SetPoint("BOTTOMRIGHT")
	rule:SetHeight(1)

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	frame.scroll = scroll
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * LIST_ROW * 2)))
	end)
	frame.child = CreateFrame("Frame", nil, scroll)
	frame.child:SetWidth(ns.Panel.CONTENT)
	frame.child:SetHeight(1)
	scroll:SetScrollChild(frame.child)

	frame.empty = Style.Text(frame, 12, "muted")
	frame.empty:SetPoint("TOPLEFT", 12, -104)
	frame.empty:SetText("Nothing marked yet. Alt-click an item in your bags to mark it.")
	frame.empty:Hide()

	-- The foot: one hint line, as a page footer.
	local foot = CreateFrame("Frame", nil, frame)
	foot:SetPoint("BOTTOMLEFT")
	foot:SetPoint("BOTTOMRIGHT")
	foot:SetHeight(26)
	local footLine = Style.Solid(foot, "BORDER", "line")
	footLine:SetPoint("TOPLEFT")
	footLine:SetPoint("TOPRIGHT")
	footLine:SetHeight(1)
	frame.hint = Style.Text(foot, 11, "muted")
	frame.hint:SetPoint("LEFT", 0, -1)
	frame.hint:SetText("Alt-click an item in your bags to mark or keep it  \194\183  Rules are on the Merchant page")

	-- The import / export box: a section of its own above the foot.
	local box = CreateFrame("Frame", nil, frame)
	box:SetPoint("BOTTOMLEFT", 0, 34)
	box:SetPoint("BOTTOMRIGHT", 0, 34)
	box:SetHeight(140)
	Style.Solid(box, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(box, "line")
	box:Hide()
	L.box = box
	frame.boxTitle = Style.Text(box, 16, "text")
	frame.boxTitle:SetPoint("TOPLEFT", 16, -14)
	frame.boxMeta = Style.Text(box, 11, "muted")
	frame.boxMeta:SetPoint("LEFT", frame.boxTitle, "RIGHT", 10, -1)
	-- The answers (docs/DESIGN.md 4 "Answers"): Add first, on the left, as the main button; Cancel after it.
	local answers = Widgets.Answers(box, { main = "Add", other = "Cancel", onOther = CloseBox, height = 22, onMain = Guard(function()
		local ids = Scrap.Decode(frame.edit:GetText())
		if not ids then return end
		local added = Scrap.Import(ids, L.importScope)
		ns.Print(("scrap list: %d item%s added."):format(added, added == 1 and "" or "s"))
		CloseBox()
		Scrap.RenderList()
	end) })
	answers:SetPoint("TOPRIGHT", -16, -10)
	frame.add = answers.main
	frame.importScope = Widgets.Segmented(box, { choices = { { value = "account", label = "Account" }, { value = "character", label = "This character" } },
		onChange = function(value) L.importScope = value Scrap.ImportPreview() end })
	frame.importScope:SetPoint("RIGHT", answers, "LEFT", -12, 0)
	frame.importScope:SetValue(L.importScope)
	local field = CreateFrame("Frame", nil, box)
	field:SetPoint("TOPLEFT", 16, -46)
	field:SetPoint("TOPRIGHT", -16, -46)
	field:SetHeight(44)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	local fieldBorder = Style.Border(field, "line")
	local edit = CreateFrame("EditBox", nil, field)
	edit:SetPoint("TOPLEFT", 8, -6)
	edit:SetPoint("BOTTOMRIGHT", -8, 6)
	edit:SetAutoFocus(false)
	edit:SetMultiLine(true)
	edit:SetMaxLetters(20000)
	Style.SetFont(edit, Style.UI_FONT, 12, "")
	edit:SetTextColor(Style.Color("text"))
	edit:SetScript("OnEditFocusGained", function() fieldBorder:SetColor("accent") end)
	edit:SetScript("OnEditFocusLost", function() fieldBorder:SetColor("line") end)
	edit:SetScript("OnEscapePressed", function() CloseBox() end)
	edit:SetScript("OnTextChanged", Guard(function() Scrap.ImportPreview() end))
	frame.edit = edit
	frame.found = Style.Text(box, 11, "ok")
	frame.found:SetPoint("TOPLEFT", field, "BOTTOMLEFT", 0, -10)
	LayoutBox()
end

function Scrap.ShowList(frame)
	if frame then L.frame = frame end
	if L.box then CloseBox() end
	Scrap.RenderList()
end

--------------------------------------------------------------------------------
-- Start
--------------------------------------------------------------------------------

local started = false
local events = CreateFrame("Frame")
-- A level-up moves the old-commons line (the settings are rebuilt with the level the event names); bag changes redraw
-- through the bag frames' own events (BagMarks.WatchContainer). An equipment set or a quest changing what an item is
-- for shows in no bag read: those drop the kept answers too (review 0.88.6).
events:SetScript("OnEvent", Guard(function(_, event, level)
	if event == "PLAYER_LEVEL_UP" then levelUp = Plain(level, "number") end
	Scrap.RedrawAll()
end))

local function Start()
	if started then return end
	started = true
	for _, frame in ipairs(ContainerFrames()) do HookFrame(frame) end
	if ContainerFrame_GenerateFrame then
		hooksecurefunc("ContainerFrame_GenerateFrame", function(frame) if type(frame) == "table" then HookFrame(frame) MarkDirty(frame) end end)
	end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(OnItemTooltip))
	end
	ns.Features.Hooked({ "scrapMarks" }, function() local db = DB() return db and db.sellScrap and true or false end)
end

-- Merchant.lua's Refresh: the coins follow the switch and the rules.
function Scrap.Refresh()
	local db = DB()
	events:UnregisterAllEvents()
	if db and db.sellScrap then
		Start()
		events:RegisterEvent("PLAYER_LEVEL_UP")
		for _, event in ipairs({ "EQUIPMENT_SETS_CHANGED", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
	if started then Scrap.RedrawAll() end
end
