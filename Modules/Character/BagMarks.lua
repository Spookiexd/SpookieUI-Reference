-- Bag marks (wave 4, docs/mockups/wave4.html section 5): on each item button of Blizzard's bags (Forever runs retail's
-- ContainerFrame: ContainerFrame1..N and ContainerFrameCombinedBags) and of the bank (BankFrame.BankPanel's pooled
-- item buttons), our own overlay frame (a child of the button, mouse off, two levels above it, kept in a weak-keyed
-- table) with:
--   item level   NumberFontNormal, BOTTOMRIGHT -2, 2, quality colour, gear only (armour and weapons that go in a
--                scored slot; not shirts, tabards, bags). Stacks keep Blizzard's count there (gear does not stack).
--   BiS star     14 x 13, TOPRIGHT +2, +3 (gold BiS / wishlist, silver backup): from the item ID at once.
--   upgrade      bags-greenarrow 20 x 22 TOPLEFT (Blizzard's UpgradeIcon place; ours hides while Blizzard shows its
--                own), desaturated at 0.7 when the item needs a higher level. From ns.Gear.Gain (For me's rule).
--   Forever-new  communities-icon-notification 12, BOTTOMLEFT (option, off by default).
-- Nothing is written to, hidden on or moved on Blizzard's frames (rulebook section 6, rule 8). No method of the
-- container frames or the bank panel is hooked (a hooksecurefunc on a Blizzard frame's Lua method broke Blizzard's own
-- calls on build 70291): their OnEvent / OnShow scripts, the bank's callbacks and Blizzard's global functions are
-- followed instead (Bags.WatchContainer, WatchBank).
-- Updates: one of those or BAG_UPDATE_DELAYED marks a frame dirty; one pass per 0.05 s burst over its shown buttons only (a
-- closed bag costs nothing). Per link cache { ilvl, colour, gear }; arrows ({ pct, state }) cleared on
-- PLAYER_EQUIPMENT_CHANGED and when the lists or weights change (ns.Gear.OnChange, also Gear.Invalidate). An item not
-- loaded yet: the star at once, the level and arrow when Item:ContinueOnItemLoad answers, for that button alone (once
-- per link). Blizzard's UpgradeIcon shown or hidden later: that button redrawn (its OnShow / OnHide, hooked). Every
-- mark off: no pass at all. Never animated.
-- Tooltip (bag and bank items): "Upgrade for Marksmanship: +3.2%" in green, "BiS for Hands - Dungeon set" in gold;
-- with Shift the stat changes against the worn item ("+3 Agility, +5 Stamina", For me's Delta).

local _, ns = ...

local Bags = {}
ns.BagMarks = Bags

local Guard = ns.Guard("bag marks")
local STAR, ARROW, NEW = "auctionhouse-icon-favorite", "bags-greenarrow", "communities-icon-notification"
local BURST = 0.05

local Plain = ns.Plain

local db
local overlays = setmetatable({}, { __mode = "k" }) -- item button -> our overlay frame
local dirty = setmetatable({}, { __mode = "k" })    -- container frame -> true
local hooked = setmetatable({}, { __mode = "k" })   -- container frame -> true (hooks set once)
local levelCache, gainCache = {}, {}
local tipCache = ns.TooltipLines.New() -- the tooltip's finished lines (OnItemTooltip), cleared with gainCache
local scheduled = false
Bags.passes = 0 -- passes run (the harness and the self-test count them)

-- Darkmoon cards (0.99.491, report 20261212-020027: "..." - a bag of thirty card icons, all alike): the card's number on its
-- icon, large, in its deck's colour - A for the ace, 2 to 8. No switch of its own: it shows wherever the bags' marks
-- are drawn (any mark on). The cards by item ID (Data/Loot.lua and Wowhead's Forever pages name them): each deck's
-- ace, then its two to its eight in a row. (0.99.509: on the mailbox's icons too - "The mailbox", further down.)
local DECKS = {
	{ ace = 19227, two = 19230, color = { 0.45, 0.9, 0.35 } }, -- Beasts: green
	{ ace = 19258, two = 19259, color = { 1, 0.4, 0.34 } },    -- Warlords: red
	{ ace = 19268, two = 19269, color = { 0.4, 0.8, 1 } },     -- Elementals: blue
	{ ace = 19276, two = 19278, color = { 0.82, 0.6, 1 } },    -- Portals: purple
}
local cards = {}
for _, deck in ipairs(DECKS) do
	cards[deck.ace] = { text = "A", color = deck.color }
	for n = 2, 8 do cards[deck.two + n - 2] = { text = tostring(n), color = deck.color } end
end
-- A Darkmoon card's mark: its number ("A", "2" to "8") and its deck's colour (r, g, b); nil for anything else.
function Bags.Card(itemID)
	local card = itemID and cards[itemID]
	if not card then return nil end
	return card.text, card.color[1], card.color[2], card.color[3]
end
-- The look (the user's pick of 2026-12-15, number 4 of the sketch "..."): a dark badge with a rim in the deck's
-- colour in the icon's lower left corner, the number in it - the card's picture stays in sight. One look everywhere:
-- bags, bank, mailbox and the Trader (Bags.NewCard). The sizes are the sketch's, for an icon of 37; they follow the icon.
local DISC = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
-- A badge over an icon (a region or frame) of `size`: badge:SetCard(itemID) shows it for a card and hides it for
-- anything else. The frame itself may be shown or hidden with the icon's other parts.
function Bags.NewCard(parent, icon, size)
	local k = size / 37
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints(icon)
	f:EnableMouse(false)
	local body = CreateFrame("Frame", nil, f)
	body:SetAllPoints(f)
	body:EnableMouse(false)
	body:Hide()
	f.ring = body:CreateTexture(nil, "OVERLAY", nil, 0)
	f.ring:SetTexture(DISC)
	f.disc = body:CreateTexture(nil, "OVERLAY", nil, 1)
	f.disc:SetTexture(DISC)
	f.disc:SetVertexColor(0, 0, 0, 0.9)
	f.disc:SetSize(19 * k, 19 * k)
	f.disc:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", -1, -1)
	f.ring:SetSize(21 * k, 21 * k)
	f.ring:SetPoint("CENTER", f.disc, "CENTER")
	f.text = body:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	f.text:SetDrawLayer("OVERLAY", 2) -- (over the disc: CreateFontString takes no sublevel)
	f.text:SetFont("Fonts\\FRIZQT__.TTF", math.max(8, math.floor(13 * k + 0.5)), "OUTLINE")
	f.text:SetPoint("CENTER", f.disc, "CENTER", 0.5, 0)
	f.text:SetWordWrap(false)
	function f:SetCard(itemID)
		local text, r, g, b = Bags.Card(itemID)
		self.text:SetText(text or "")
		if text then
			self.text:SetTextColor(r, g, b)
			self.ring:SetVertexColor(r, g, b, 1)
		end
		body:SetShown(text ~= nil)
		return text ~= nil
	end
	function f:GetText() return self.text:GetText() end
	function f:GetTextColor() return self.text:GetTextColor() end
	return f
end

-- A Darkmoon card's number on an icon of ours (the loot feed, the drop toast, the Sell list): the badge is made for the
-- first card the icon shows, kept in holder.number; nothing for anything else. holder: the icon's frame.
function Bags.PaintNumber(holder, icon, size, itemID)
	if not holder.number then
		if not Bags.Card(itemID) then return end
		holder.number = Bags.NewCard(holder, icon, size)
	end
	holder.number:SetCard(itemID)
end

-- Each mark is its own switch (0.89.5: the Gear page's switch retired, GearOptions.lua).
local function On(key) return db and db[key] end
local function AnyOn() return db and (db.bagItemLevel or db.bagUpgrade or db.bagStars or db.bagForeverNew) end
Bags.AnyOn = function() return AnyOn() and true or false end

--------------------------------------------------------------------------------
-- Overlay
--------------------------------------------------------------------------------

local function Overlay(button)
	local o = overlays[button]
	if o then return o end
	o = CreateFrame("Frame", nil, button)
	o:SetAllPoints(button)
	o:SetFrameLevel(button:GetFrameLevel() + 2)
	o:EnableMouse(false)
	o.level = o:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	o.level:SetPoint("BOTTOMRIGHT", -2, 2)
	o.level:SetJustifyH("RIGHT")
	o.level:SetWordWrap(false)
	o.star = o:CreateTexture(nil, "OVERLAY", nil, 6)
	o.star:SetSize(14, 13)
	o.star:SetPoint("TOPRIGHT", 2, 3)
	o.arrow = o:CreateTexture(nil, "OVERLAY", nil, 5)
	o.arrow:SetAtlas(ARROW)
	o.arrow:SetSize(20, 22)
	o.arrow:SetPoint("TOPLEFT", 0, 0)
	o.new = o:CreateTexture(nil, "OVERLAY", nil, 5)
	o.new:SetAtlas(NEW)
	o.new:SetSize(12, 12)
	o.new:SetPoint("BOTTOMLEFT", 1, 1)
	o.card = Bags.NewCard(o, o, 37)
	o.level:Hide() o.star:Hide() o.arrow:Hide() o.new:Hide() o.card:Hide()
	overlays[button] = o
	return o
end

local function Clear(o)
	if not o then return end
	o.link = nil
	o.level:Hide() o.star:Hide() o.arrow:Hide() o.new:Hide() o.card:Hide()
end

--------------------------------------------------------------------------------
-- One button
--------------------------------------------------------------------------------

-- bag, slot of a container or bank item button (nil for anything else).
local function Where(button)
	if type(button.GetBankTabID) == "function" and type(button.GetContainerSlotID) == "function" then
		return Plain((button:GetBankTabID())), Plain((button:GetContainerSlotID()))
	end
	if type(button.GetBagID) == "function" then return Plain((button:GetBagID())), Plain((button:GetID())) end
end
Bags.Where = Where

-- { level, r, g, b, gear } for a loaded item; nil while the client has not answered.
local function LevelFacts(link)
	local hit = levelCache[link]
	if hit then return hit end
	local name, _, quality, _, _, _, _, _, equipLoc = C_Item.GetItemInfo(link)
	if not Plain(name) then return nil end
	local level = tonumber(Plain((C_Item.GetDetailedItemLevelInfo and C_Item.GetDetailedItemLevelInfo(link))))
	local r, g, b = 1, 1, 1
	quality = tonumber(Plain(quality))
	if quality and C_Item.GetItemQualityColor then
		local qr, qg, qb = C_Item.GetItemQualityColor(quality)
		if type(qr) == "number" then r, g, b = qr, qg, qb end
	end
	hit = { level = level, r = r, g = g, b = b, gear = ns.Gear and ns.Gear.IsGear(Plain(equipLoc)) or false }
	levelCache[link] = hit
	return hit
end

local function GainFacts(link)
	local hit = gainCache[link]
	if hit then return hit end
	if not ns.Gear then return { } end
	local pct, state = ns.Gear.Gain(link)
	if state == "loading" then return nil end -- not cached: asked again on the next draw
	hit = { pct = pct, state = state }
	gainCache[link] = hit
	return hit
end

local waiting = setmetatable({}, { __mode = "k" }) -- button -> link waited for
local waited = setmetatable({}, { __mode = "k" })  -- button -> link already waited for once (no second wait)
local Draw
local function WaitFor(button, link)
	-- Once per link and button: when the item has loaded and the answer still waits (a worn item it is weighed
	-- against has not), the next pass (bags, equipment, lists or weights changed) asks again - never a loop.
	if waiting[button] == link or waited[button] == link or not (Item and Item.CreateFromItemLink) then return end
	waiting[button] = link
	local ok, item = pcall(Item.CreateFromItemLink, Item, link)
	if not ok or not item or item:IsItemEmpty() then return end
	item:ContinueOnItemLoad(Guard(function()
		if waiting[button] ~= link then return end
		waiting[button] = nil
		waited[button] = link
		local bag, slot = Where(button)
		if bag and slot then Draw(button, bag, slot) end
	end))
end

-- Blizzard's own upgrade arrow (button.UpgradeIcon, read only) shown or hidden after our draw: that button again.
local watchedIcons = setmetatable({}, { __mode = "k" }) -- UpgradeIcon -> true (hooked once)
local function WatchUpgradeIcon(button)
	local icon = button.UpgradeIcon
	if type(icon) ~= "table" or watchedIcons[icon] or type(icon.HookScript) ~= "function" then return end
	watchedIcons[icon] = true
	local function Again()
		if not AnyOn() then return end
		local bag, slot = Where(button)
		if bag and slot then Draw(button, bag, slot) end
	end
	pcall(icon.HookScript, icon, "OnShow", Guard(Again))
	pcall(icon.HookScript, icon, "OnHide", Guard(Again))
end

function Draw(button, bag, slot)
	-- The stack count (Blizzard's button.Count: ammo, water, reagents) takes the bags' number font too.
	-- An ItemButton (a C widget type) hands Count out through its intrinsic, not as a raw field: read it plainly.
	-- Only while a mark is on (as with the page's switch on: no pass runs with every mark off).
	local okCount, count = pcall(function() return button.Count end)
	if not (okCount and AnyOn()) then count = nil end
	if type(count) == "table" and count.SetFont and ns.GearTextFont then ns.GearTextFont(count, db, "bagFont", "bagFontSize", "bagFontOutline") end
	if not AnyOn() then Clear(overlays[button]) return end
	local info = ns.Bags.Info(bag, slot) -- the shared snapshot (UI/Bags.lua); a bank bag is read live there
	local link = info and Plain(info.hyperlink)
	local id = info and tonumber(Plain(info.itemID))
	if type(link) ~= "string" or not id then Clear(overlays[button]) return end
	local o = Overlay(button)
	if o.link ~= link then waited[button] = nil end
	o.link = link
	WatchUpgradeIcon(button)
	-- Star: from the ID, at once.
	local kind = On("bagStars") and ns.Gear and ns.Gear.Star(ns.Gear.RankOf(id, link)) or nil
	if kind then
		o.star:SetAtlas(STAR)
		o.star:SetDesaturated(kind == "silver")
		o.star:Show()
	else
		o.star:Hide()
	end
	o.new:SetShown(On("bagForeverNew") and ns.Gear and ns.Gear.ForeverNew(id) or false)
	-- a Darkmoon card: its number, in its deck's colour
	o.card:SetShown(o.card:SetCard(id))
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
	local gear = ns.Gear and ns.Gear.IsGear(Plain(equipLoc))
	if not gear then o.level:Hide() o.arrow:Hide() return end
	local facts = LevelFacts(link)
	local loading = facts == nil
	if facts and On("bagItemLevel") and facts.level and facts.level > 1 then
		local x, y = tonumber(db.bagLevelX) or 0, tonumber(db.bagLevelY) or 0
		if o.levelX ~= x or o.levelY ~= y then
			o.levelX, o.levelY = x, y
			o.level:ClearAllPoints()
			o.level:SetPoint("BOTTOMRIGHT", -2 + x, 2 + y)
		end
		if ns.GearTextFont then ns.GearTextFont(o.level, db, "bagFont", "bagFontSize", "bagFontOutline") end
		o.level:SetText(facts.level)
		o.level:SetTextColor(facts.r, facts.g, facts.b)
		o.level:Show()
	else
		o.level:Hide()
	end
	local gain = On("bagUpgrade") and not loading and GainFacts(link) or nil
	if On("bagUpgrade") and not loading and gain == nil then loading = true end
	-- Blizzard's own arrow (button.UpgradeIcon, read only) wins: ours stays hidden while it shows.
	local blizzard = button.UpgradeIcon
	local theirs = type(blizzard) == "table" and blizzard.IsShown and Plain((blizzard:IsShown())) or false
	-- A scrap item (wave 6, Scrap.lua) carries the junk coin in the same corner: no arrow there.
	local scrap = ns.Scrap and ns.Scrap.IsScrap(bag, slot)
	if gain and gain.pct and not theirs and not scrap then
		local later = gain.state == "later"
		o.arrow:SetDesaturated(later)
		o.arrow:SetAlpha(later and 0.7 or 1)
		o.arrow:Show()
	else
		o.arrow:Hide()
	end
	if loading then WaitFor(button, link) end
end

--------------------------------------------------------------------------------
-- Frames and passes
--------------------------------------------------------------------------------

-- The container frames, listed once and again only when one of them is another frame (audit 2026-10-08 Low: a new
-- table and 13 string joins on every bag event). Blizzard makes them all at load (ContainerFrame1-13, the combined frame).
local frameList, seenFrames, seenCombined = {}, {}, false
local CONTAINER_NAMES = {}
for i = 1, (tonumber(NUM_CONTAINER_FRAMES) or 13) do CONTAINER_NAMES[i] = "ContainerFrame" .. i end
local function ContainerFrames()
	local same = seenCombined == ContainerFrameCombinedBags
	for i = 1, #CONTAINER_NAMES do
		if not same then break end
		if seenFrames[i] ~= _G[CONTAINER_NAMES[i]] then same = false end
	end
	if same and seenCombined ~= false then return frameList end
	seenCombined = ContainerFrameCombinedBags
	frameList = {}
	if ContainerFrameCombinedBags then frameList[#frameList + 1] = ContainerFrameCombinedBags end
	for i = 1, #CONTAINER_NAMES do
		local frame = _G[CONTAINER_NAMES[i]]
		seenFrames[i] = frame
		if type(frame) == "table" then frameList[#frameList + 1] = frame end
	end
	return frameList
end

local function BankPanelFrame()
	local panel = BankFrame and BankFrame.BankPanel
	if type(panel) ~= "table" then panel = _G.BankPanel end
	return type(panel) == "table" and panel or nil
end

-- The shown item buttons of a frame: a container's EnumerateValidItems (index, button) or the bank pool's (button).
local function EachButton(frame, fn)
	if type(frame.EnumerateValidItems) ~= "function" then return end
	local ok, iter, state, start = pcall(frame.EnumerateValidItems, frame)
	if not ok or type(iter) ~= "function" then return end
	for a, b in iter, state, start do
		local button = type(b) == "table" and b or (type(a) == "table" and a or nil)
		if button and button:IsShown() then fn(button) end
	end
end

local function Pass()
	scheduled = false
	Bags.passes = Bags.passes + 1
	for frame in pairs(dirty) do
		dirty[frame] = nil
		if frame:IsShown() then
			EachButton(frame, function(button)
				local bag, slot = Where(button)
				if bag and slot then Draw(button, bag, slot) else Clear(overlays[button]) end
			end)
		end
	end
end
Bags.Pass = Guard(Pass)

local function MarkDirty(frame)
	if not frame then return end
	dirty[frame] = true
	if scheduled then return end
	scheduled = true
	C_Timer.After(BURST, Bags.Pass)
end
Bags.MarkDirty = MarkDirty

local function MarkAll()
	if not AnyOn() then return end -- every mark off: nothing to draw, no pass
	for _, frame in ipairs(ContainerFrames()) do if frame:IsShown() then MarkDirty(frame) end end
	local bank = BankPanelFrame()
	if bank and bank:IsShown() then MarkDirty(bank) end
end
Bags.MarkAll = MarkAll

-- A container frame's items redrawn by Blizzard, followed without hooking its UpdateItems (Scrap.lua uses it too).
-- Rulebook "hooksecurefunc on a Blizzard manager frame broke its own event handler" (build 70291): a hooksecurefunc on
-- a Blizzard frame's Lua method made Blizzard's own later calls of it fail. UpdateItems runs only at the end of
-- ContainerFrameMixin:Update, once the frame's items have loaded (AddItemsForRefresh). Update comes from the frame's
-- OnEvent (BAG_UPDATE through BagUpdaterFrame, BAG_NEW_ITEMS_UPDATED, QUEST_ACCEPTED, UNIT_QUEST_LOG_CHANGED), from
-- ContainerFrame_UpdateAll (a global: OpenAllBags, the bag toggle) and from ContainerFrame_GenerateFrame (a global the
-- callers hook themselves). fn(frame) runs right after each, after OnShow, and once more when the frame's items not
-- cached yet have loaded (UpdateItems' own moment).
local UPDATE_EVENTS = { BAG_UPDATE = true, BAG_NEW_ITEMS_UPDATED = true, QUEST_ACCEPTED = true, UNIT_QUEST_LOG_CHANGED = true }
local watchers = setmetatable({}, { __mode = "k" })     -- container frame -> { fn, ... }
local loadPending = setmetatable({}, { __mode = "k" })  -- container frame -> true while a load check is due
local loading = setmetatable({}, { __mode = "k" })      -- container frame -> the ContinuableContainer waited on
local updateAllHooked

local function Notify(frame)
	for _, fn in ipairs(watchers[frame] or {}) do fn(frame) end
end

-- The frame's items the client has not loaded: Notify again when they have (one check per frame per burst).
-- Each slot's item id comes from the shared snapshot (UI/Bags.lua); an Item object (and the wait list) is made only for
-- an id whose data is not cached yet, once per id per check (performance audit 2026-10-11 item 10: an Item object per
-- shown button on every bag event before). Empty slots make nothing.
local checkSeen = {} -- item id -> true, this check only
local function CheckLoaded(frame)
	loadPending[frame] = nil
	if loading[frame] then loading[frame]:Cancel() loading[frame] = nil end
	if not frame:IsShown() then return end
	if not (type(ContinuableContainer) == "table" and type(ContinuableContainer.Create) == "function") then return end
	if not (type(Item) == "table" and type(Item.CreateFromItemID) == "function") then return end
	if not (C_Item and type(C_Item.IsItemDataCachedByID) == "function") then return end
	local wait
	wipe(checkSeen)
	EachButton(frame, function(button)
		local bag, slot = Where(button)
		if not (bag and slot) then return end
		local info = ns.Bags.Info(bag, slot)
		local id = info and Plain(info.itemID, "number")
		if not id or checkSeen[id] then return end
		checkSeen[id] = true
		if C_Item.IsItemDataCachedByID(id) then return end
		wait = wait or ContinuableContainer:Create()
		wait:AddContinuable(Item:CreateFromItemID(id))
	end)
	wipe(checkSeen)
	if not wait then return end
	loading[frame] = wait
	wait:ContinueOnLoad(Guard(function()
		if loading[frame] == wait then loading[frame] = nil end
		Notify(frame)
	end))
end

local function Updated(frame)
	Notify(frame)
	if loadPending[frame] then return end
	loadPending[frame] = true
	C_Timer.After(0, Guard(function() CheckLoaded(frame) end))
end

function Bags.WatchContainer(frame, fn)
	if type(frame) ~= "table" or type(frame.HookScript) ~= "function" then return end
	local list = watchers[frame]
	if not list then
		list = {}
		watchers[frame] = list
		frame:HookScript("OnEvent", Guard(function(self, event, unit)
			if not UPDATE_EVENTS[event] or (event == "UNIT_QUEST_LOG_CHANGED" and unit ~= "player") then return end
			-- A closed bag is redrawn by its OnShow (below): Blizzard keeps the quest events registered on all 13
			-- container frames while hidden, and every quest-progress tick ran this pass on each (performance audit
			-- 2026-10-11 item 10).
			if not self:IsShown() then return end
			Updated(self)
		end))
		frame:HookScript("OnShow", Guard(Updated))
	end
	list[#list + 1] = fn
	if not updateAllHooked and type(ContainerFrame_UpdateAll) == "function" then
		updateAllHooked = true
		hooksecurefunc("ContainerFrame_UpdateAll", Guard(function()
			for watched in pairs(watchers) do
				if watched:IsShown() then Updated(watched) end
			end
		end))
	end
end

-- The bank panel's item slots made or refreshed, followed without hooking GenerateItemSlotsForSelectedTab or
-- RefreshAllItemsForSelectedTab (same rulebook section). Their callers: Reset (the panel's OnShow, BANK_TABS_CHANGED,
-- SetBankType from the bank's Bank / Warband tabs), RefreshBankPanel (the panel's NewBankTabSelected callback: a tab
-- clicked, Reset), the page callbacks on EventRegistry (BankPanelMixin.PageSwitched / PageSelected) and Clean (its
-- OnUpdate one frame after BAG_UPDATE). Each marks the panel dirty; the pass waits BURST, after Blizzard's slots.
local function WatchBank(frame)
	local function Mark() if AnyOn() then MarkDirty(frame) end end
	frame:HookScript("OnShow", Mark)
	frame:HookScript("OnEvent", function(_, event)
		-- Clean runs on the panel's next OnUpdate: one frame later, then the burst.
		if event == "BAG_UPDATE" or event == "BANK_TABS_CHANGED" then C_Timer.After(0, Mark) end
	end)
	if type(frame.RegisterCallback) == "function" and BankPanelMixin and BankPanelMixin.Event and BankPanelMixin.Event.NewBankTabSelected then
		frame:RegisterCallback(BankPanelMixin.Event.NewBankTabSelected, Mark, Bags)
	end
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("BankPanelMixin.PageSwitched", Mark, Bags)
		EventRegistry:RegisterCallback("BankPanelMixin.PageSelected", Mark, Bags)
	end
end

local function Hook(frame)
	if hooked[frame] then return end
	hooked[frame] = true
	Bags.WatchContainer(frame, function() if AnyOn() then MarkDirty(frame) end end)
end

local function HookAll()
	for _, frame in ipairs(ContainerFrames()) do Hook(frame) end
	local bank = BankPanelFrame()
	if bank and not hooked[bank] then
		hooked[bank] = true
		WatchBank(bank)
	end
end

-- Every overlay as it should be now (a setting changed, the lists changed): caches of arrows cleared, every open
-- frame redrawn; with everything off, every overlay cleared.
function Bags.Redraw()
	wipe(gainCache) tipCache:Clear()
	if not AnyOn() then
		for _, o in pairs(overlays) do Clear(o) end
		return
	end
	MarkAll()
end

--------------------------------------------------------------------------------
-- Tooltip lines (bag and bank items)
--------------------------------------------------------------------------------

local function TreeName()
	local _, name = ns.Gear.Spec()
	if type(name) == "string" and name ~= "" then return name end
	return "you"
end

-- The finished lines per link and Shift state (audit 2026-10-08 H4: rebuilt on every 0.2 s tooltip refresh before).
-- Cleared with the arrows' cache (equipment, lists, weights, settings); lines built while the item still loads are
-- not kept. (tipCache is declared with the arrows' cache, above.)

local function OnItemTooltip(tooltip)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() or not ns.Gear then return end
	if not (db and (db.bagUpgrade or db.bagStars)) then return end
	local owner = tooltip:GetOwner()
	if not (type(owner) == "table" and overlays[owner]) then return end
	local _, link = tooltip:GetItem()
	link = Plain(link)
	if type(link) ~= "string" then return end
	-- Shift: the stat changes against what is worn in its slot (the spec's "Shift shows the stat delta"); Shift down or
	-- up rebuilds the shown tooltip (RefreshData), so the line comes and goes in place.
	if db.bagUpgrade then Bags.WatchShift(true) end
	local shift = db.bagUpgrade and IsShiftKeyDown() and true or false
	local record = tipCache:Get(link, shift)
	if not record then
		local gain = db.bagUpgrade and GainFacts(link) or nil
		record = tipCache:Start((not db.bagUpgrade or gain ~= nil) and link or nil, shift)
		local id = tonumber(link:match("item:(%d+)"))
		if gain and gain.pct then
			local amount = (("%.1f"):format(gain.pct):gsub("%.0$", ""))
			local text = ("Upgrade for %s: +%s%%"):format(TreeName(), amount)
			if gain.state == "later" then
				record:AddLine(text .. " (a later level)", DISABLED_FONT_COLOR:GetRGB())
			else
				record:AddLine(text, GREEN_FONT_COLOR:GetRGB())
			end
		end
		if db.bagStars then
			local entry = ns.Gear.RankOf(id, link)
			if entry and not entry.wish then
				local slot = ns.Gear.SlotWord(entry.slot)
				local rank = entry.rank == 1 and ("BiS for " .. slot) or ("Backup " .. (entry.rank - 1) .. " for " .. slot)
				record:AddLine(rank .. (entry.list and (" - " .. entry.list) or ""), NORMAL_FONT_COLOR:GetRGB())
			elseif entry then
				record:AddLine("On your wishlist", NORMAL_FONT_COLOR:GetRGB())
			end
		end
		local forMe = ns.ForMe
		if shift and forMe and type(forMe.LinkDelta) == "function" then
			local ok, delta = pcall(forMe.LinkDelta, link)
			if ok and type(delta) == "string" and delta ~= "" then record:AddLine(delta, HIGHLIGHT_FONT_COLOR:GetRGB()) end
		end
	end
	ns.TooltipLines.Show(tooltip, record)
end

-- MODIFIER_STATE_CHANGED only while a bag item's tooltip with our lines is up.
local shiftWatch = CreateFrame("Frame")
shiftWatch:SetScript("OnEvent", Guard(function(_, _, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
	local owner = GameTooltip:IsShown() and GameTooltip:GetOwner() or nil
	if not (type(owner) == "table" and overlays[owner]) then Bags.WatchShift(false) return end
	if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end))
local hookedTooltipHide
function Bags.WatchShift(on)
	if on then
		if not hookedTooltipHide then
			hookedTooltipHide = true
			GameTooltip:HookScript("OnHide", function() shiftWatch:UnregisterEvent("MODIFIER_STATE_CHANGED") end)
		end
		shiftWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
	else
		shiftWatch:UnregisterEvent("MODIFIER_STATE_CHANGED")
	end
end

--------------------------------------------------------------------------------
-- The mailbox
--------------------------------------------------------------------------------

-- 0.99.509 (report 20261213-071621: "..." - the pointer on MailItem3Button, a mail
-- "Auction expired: Eight of Warlords" whose icon is the card's): a Darkmoon card's number on the mailbox's icons too -
-- the inbox's rows, an open mail's items and the items of a mail being written. The bags' rule: while any mark is on.
-- Blizzard_MailFrame/MailFrame.lua on Forever:
--   a row's button (MailItem1Button .. 7) holds `index` (the mail) and `itemCount`; its icon is the mail's FIRST
--     item's (GetInboxHeaderInfo's packageIcon) - so only a mail of one item gets a number, the first item's on a mail
--     of several would read as the whole mail's;
--   an open mail: OpenMailFrame.OpenMailAttachments[n] shows GetInboxItem(InboxFrame.openMailID, n);
--   a mail being written: SendMailFrame.SendMailAttachments[n] shows GetSendMailItem(n).
-- Blizzard draws the three from frame METHODS (InboxMixin:Update, OpenMailMixin:Update), which are not hooked (this
-- file's head), and the pages turn without an event. So a frame of our own on each of the three - shown and hidden
-- with it, made at the first MAIL_SHOW with a mark on - looks each frame at what its buttons stand for (the mail a row
-- holds and its item count; the open mail: a few plain reads, nothing made) and draws anew when that changed, a mail
-- event came, the frame was shown, or MAIL_AGAIN s went by (what no event tells). A number therefore never stands on
-- another mail's icon for longer than the frame the page turned in. Nothing is written to, hidden on or moved on
-- Blizzard's frames; with every mark off our frames have no OnUpdate.
local cardMarks = setmetatable({}, { __mode = "k" }) -- a button that is no bag's -> our frame with the number
local function CardOn(button, itemID)
	local mark = cardMarks[button]
	if not (Bags.Card(itemID) and AnyOn()) then
		if mark then mark:Hide() end
		return nil
	end
	if not mark then
		mark = CreateFrame("Frame", nil, button)
		mark:SetAllPoints(button)
		mark:SetFrameLevel(button:GetFrameLevel() + 2)
		mark:EnableMouse(false)
		mark.card = Bags.NewCard(mark, mark, 37)
		cardMarks[button] = mark
	end
	mark.card:SetCard(itemID)
	mark:Show()
	return mark
end
Bags.CardOn = CardOn -- (button, itemID): the card's number on any icon button of 37 or so; nil or no card - none
function Bags.CardMark(button) return cardMarks[button] end

local MAIL_EVENTS = { MAIL_SHOW = true, MAIL_INBOX_UPDATE = true, MAIL_SEND_INFO_UPDATE = true, MAIL_SEND_SUCCESS = true, CLOSE_INBOX_ITEM = true }
local MAIL_AGAIN = 0.5
local mailWatch, mailReady = {}, false -- our frames on the inbox, the open mail and the mail being written

-- The item ID of GetInboxItem(mail, n) / GetSendMailItem(n): their second value.
local function MailItem(fn, a, b)
	if type(fn) ~= "function" then return nil end
	local ok, _, id = pcall(fn, a, b)
	return ok and tonumber(Plain(id)) or nil
end
local function Number(value) return tonumber(Plain(value)) or 0 end

local function DrawInbox(w)
	local read = rawget(_G, "GetInboxItem")
	for i, button in ipairs(w.buttons) do
		local index, count = Number(button.index), Number(button.itemCount)
		w.index[i], w.count[i] = index, count
		CardOn(button, index > 0 and count == 1 and MailItem(read, index, 1) or nil)
	end
end
local function InboxMoved(w)
	for i, button in ipairs(w.buttons) do
		if Number(button.index) ~= w.index[i] or Number(button.itemCount) ~= w.count[i] then return true end
	end
	return false
end
local function OpenMail()
	local inbox = rawget(_G, "InboxFrame")
	return type(inbox) == "table" and Number(inbox.openMailID) or 0
end
local function DrawOpen(w)
	local read, mail = rawget(_G, "GetInboxItem"), OpenMail()
	w.mail = mail
	for n, button in ipairs(w.buttons) do CardOn(button, mail > 0 and MailItem(read, mail, n) or nil) end
end
local function OpenMoved(w) return OpenMail() ~= w.mail end
local function DrawSend(w)
	local read = rawget(_G, "GetSendMailItem")
	for n, button in ipairs(w.buttons) do CardOn(button, MailItem(read, n)) end
end

local function MailWatcher(parent, buttons, draw, moved)
	local w = CreateFrame("Frame", nil, parent)
	w.buttons, w.index, w.count, w.mail, w.dirty, w.waited = buttons, {}, {}, 0, true, 0
	w.tick = Guard(function(self, elapsed)
		self.waited = self.waited + (tonumber(elapsed) or 0)
		if self.waited >= MAIL_AGAIN then self.dirty = true end
		if not (self.dirty or (moved and moved(self))) then return end
		self.dirty, self.waited = nil, 0
		draw(self)
	end)
	w:SetScript("OnShow", function(self) self.dirty = true end)
	w:SetScript("OnUpdate", w.tick)
	return w
end
local function Listed(list)
	local out = {}
	if type(list) == "table" then
		for n, button in ipairs(list) do out[n] = button end
	end
	return out
end
local function MailSetup()
	if mailReady or not AnyOn() then return end
	local inbox, open, send = rawget(_G, "InboxFrame"), rawget(_G, "OpenMailFrame"), rawget(_G, "SendMailFrame")
	if type(inbox) ~= "table" then return end
	mailReady = true
	local rows = {}
	for i = 1, tonumber(rawget(_G, "INBOXITEMS_TO_DISPLAY")) or 7 do
		local button = rawget(_G, "MailItem" .. i .. "Button")
		if type(button) == "table" then rows[#rows + 1] = button end
	end
	mailWatch.inbox = MailWatcher(inbox, rows, DrawInbox, InboxMoved)
	if type(open) == "table" then mailWatch.open = MailWatcher(open, Listed(open.OpenMailAttachments), DrawOpen, OpenMoved) end
	if type(send) == "table" then mailWatch.send = MailWatcher(send, Listed(send.SendMailAttachments), DrawSend) end
end
local function MailEvent(event)
	if event == "MAIL_SHOW" then MailSetup() end
	for _, w in pairs(mailWatch) do w.dirty = true end
end
-- The marks went on or off, or their font changed: our frames look (or stop looking), every number is drawn anew.
local function MailRefresh(on)
	local frame = rawget(_G, "MailFrame")
	if on and not mailReady and type(frame) == "table" and frame:IsShown() then MailSetup() end
	for _, w in pairs(mailWatch) do
		w:SetScript("OnUpdate", on and w.tick or nil)
		w.dirty = true
		if not on then
			for _, button in ipairs(w.buttons) do CardOn(button, nil) end
		end
	end
end
-- (the harness: the mailbox as an event tells it, our three frames, and all of it forgotten again)
Bags.MailEvent = function(event) return MailEvent(event) end
Bags.MailWatch = function() return mailWatch end
Bags.MailForget = function()
	for _, w in pairs(mailWatch) do w:SetScript("OnUpdate", nil) w:Hide() end
	wipe(mailWatch)
	mailReady = false
end

--------------------------------------------------------------------------------
-- The roll window, the loot window and a trade
--------------------------------------------------------------------------------

-- 0.99.526 (report 20261215-024735, a Five of Elementals up for a roll: "..."): the number on the roll window's icon, the loot window's and a trade's. The bags' rule: while any mark is
-- on. Read from the game's own links (GetLootRollItemLink, GetLootSlotLink, GetTradePlayerItemLink /
-- GetTradeTargetItemLink); the loot feed, the drop toast and the Sell list draw their own (Bags.PaintNumber).
local function LinkID(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, link = pcall(fn, ...)
	link = ok and Plain(link) or nil
	return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

local rollHooked = setmetatable({}, { __mode = "k" })
local function DrawRoll(frame)
	local icon, rollID = frame.IconFrame, Plain(frame.rollID)
	if type(icon) == "table" then CardOn(icon, type(rollID) == "number" and LinkID(rawget(_G, "GetLootRollItemLink"), rollID) or nil) end
end
local function DrawRolls()
	for i = 1, 4 do
		local frame = rawget(_G, "GroupLootFrame" .. i)
		if type(frame) == "table" then
			if not rollHooked[frame] then
				rollHooked[frame] = true
				frame:HookScript("OnShow", Guard(DrawRoll)) -- (a roll that waited for a free window comes without an event)
			end
			if frame:IsShown() then DrawRoll(frame) end
		end
	end
end

local function DrawLoot()
	local frame = rawget(_G, "LootFrame")
	local box = type(frame) == "table" and frame:IsShown() and frame.ScrollBox
	if type(box) ~= "table" or type(box.ForEachFrame) ~= "function" then return end
	box:ForEachFrame(function(row)
		local slot = type(row.GetSlotIndex) == "function" and Plain(row:GetSlotIndex())
		if type(row.Item) == "table" then CardOn(row.Item, type(slot) == "number" and LinkID(rawget(_G, "GetLootSlotLink"), slot) or nil) end
	end)
end

local function DrawTrade()
	for i = 1, 7 do
		local mine, theirs = rawget(_G, "TradePlayerItem" .. i .. "ItemButton"), rawget(_G, "TradeRecipientItem" .. i .. "ItemButton")
		if type(mine) == "table" then CardOn(mine, LinkID(rawget(_G, "GetTradePlayerItemLink"), i)) end
		if type(theirs) == "table" then CardOn(theirs, LinkID(rawget(_G, "GetTradeTargetItemLink"), i)) end
	end
end

-- Drawn on the next frame: Blizzard's own handler of the same event fills the window first or after ours.
local WINDOW_EVENTS = { START_LOOT_ROLL = DrawRolls, LOOT_OPENED = DrawLoot, LOOT_SLOT_CHANGED = DrawLoot, LOOT_SLOT_CLEARED = DrawLoot,
	TRADE_SHOW = DrawTrade, TRADE_PLAYER_ITEM_CHANGED = DrawTrade, TRADE_TARGET_ITEM_CHANGED = DrawTrade }
for event, draw in pairs(WINDOW_EVENTS) do WINDOW_EVENTS[event] = Guard(draw) end
Bags.DrawWindows = function() DrawRolls() DrawLoot() DrawTrade() end -- (the harness)

--------------------------------------------------------------------------------
-- Start
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if MAIL_EVENTS[event] then MailEvent(event) return end
	if WINDOW_EVENTS[event] then C_Timer.After(0, WINDOW_EVENTS[event]) return end
	if event == "PLAYER_EQUIPMENT_CHANGED" then wipe(gainCache) tipCache:Clear() end
	HookAll() -- frames generated later (a bag bought, the combined frame switched)
	MarkAll()
end))

local started
local function Start()
	if started then return end
	started = true
	HookAll()
	if ContainerFrame_GenerateFrame then hooksecurefunc("ContainerFrame_GenerateFrame", function(frame) if AnyOn() and type(frame) == "table" then Hook(frame) MarkDirty(frame) end end) end
	-- Lists or weights changed (Gear.Invalidate, the Weights menu, talents): every cached arrow goes, open bags redraw.
	if ns.Gear then ns.Gear.OnChange(function() wipe(gainCache) tipCache:Clear() MarkAll() end) end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(OnItemTooltip))
	end
	-- The hooks above stay until /reload: the registry says so on the bag mark tiles while every mark is off.
	if ns.Features and ns.Features.Hooked then
		ns.Features.Hooked({ "bagItemLevels", "bagUpgradeArrows", "bagBisStars", "bagForeverNew" }, function() return AnyOn() and true or false end)
	end
end

function Bags.Refresh(settings)
	db = settings
	if AnyOn() then Start() end
	-- The bag events only while a mark is on (plan 2026-10-12 Task 27); Redraw forgets the arrows, so what changed while
	-- nothing listened is read again.
	local on = AnyOn() and true or false
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "BANKFRAME_OPENED" }) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	-- (0.99.509) the mailbox's card numbers follow the same switch
	for event in pairs(MAIL_EVENTS) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	for event in pairs(WINDOW_EVENTS) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	MailRefresh(on)
	if started then Bags.Redraw() end
end

-- For the self-test and the harness.
-- Test mode's stand-in items (GearOptions.lua tests.bags, menu v3 plan 2026-10-19 Task 12): one of our own item buttons
-- drawn with this file's marks as the rows say, from the stand-in's own facts: item = { level, quality, star ("gold" /
-- "silver" / nil), upgrade ("now" / "later" / nil), new (Forever-new) }. Returns the overlay.
function Bags.DrawStandIn(button, item)
	local o = Overlay(button)
	o.link = nil
	o.card:Hide()
	if not AnyOn() then Clear(o) return o end
	if On("bagStars") and item.star then
		o.star:SetAtlas(STAR)
		o.star:SetDesaturated(item.star == "silver")
		o.star:Show()
	else
		o.star:Hide()
	end
	o.new:SetShown(On("bagForeverNew") and item.new and true or false)
	if On("bagItemLevel") and item.level then
		local x, y = tonumber(db.bagLevelX) or 0, tonumber(db.bagLevelY) or 0
		if o.levelX ~= x or o.levelY ~= y then
			o.levelX, o.levelY = x, y
			o.level:ClearAllPoints()
			o.level:SetPoint("BOTTOMRIGHT", -2 + x, 2 + y)
		end
		if ns.GearTextFont then ns.GearTextFont(o.level, db, "bagFont", "bagFontSize", "bagFontOutline") end
		local r, g, b = 1, 1, 1
		if item.quality and C_Item.GetItemQualityColor then
			local qr, qg, qb = C_Item.GetItemQualityColor(item.quality)
			if type(qr) == "number" then r, g, b = qr, qg, qb end
		end
		o.level:SetText(item.level)
		o.level:SetTextColor(r, g, b)
		o.level:Show()
	else
		o.level:Hide()
	end
	if On("bagUpgrade") and item.upgrade then
		local later = item.upgrade == "later"
		o.arrow:SetDesaturated(later)
		o.arrow:SetAlpha(later and 0.7 or 1)
		o.arrow:Show()
	else
		o.arrow:Hide()
	end
	return o
end

function Bags.Overlay(button) return overlays[button] end
function Bags.Overlays() return overlays end
function Bags.Forget() wipe(levelCache) wipe(gainCache) tipCache:Clear() end
function Bags.Cached(link) return levelCache[link], gainCache[link] end
Bags.Draw = function(button, bag, slot) return Draw(button, bag, slot) end
Bags.ContainerFrames = ContainerFrames
Bags.EachButton = EachButton
Bags.CheckLoaded = function(frame) return CheckLoaded(frame) end
