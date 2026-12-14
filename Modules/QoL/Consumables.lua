-- Food, flask, elixir and scroll reminders (wave 6, docs/mockups/wave6.html section 7 and its Spec "7. Food, flask,
-- elixir"; Reminders > Consumables). Alert-stack rows "food", "flask", "elixir", "scroll" (through Reminders.Put): a
-- row only for a kind you carry and do not have up ("No flask", yellow) or that runs out within Warn before ("Elixir
-- 3 min", orange). Where: instances (party / raid) or everywhere; out of combat only - the rows leave at
-- PLAYER_REGEN_DISABLED.
-- Auras are read only when C_Secrets.ShouldAurasBeSecret() is false and out of combat (C_UnitAuras.GetAuraDataByIndex
-- player HELPFUL); otherwise the rows keep their last state with grey text and the icon's tooltip says "Auras are
-- hidden here right now. Last seen N min ago". One wake C_Timer at the earliest crossing (a generation counter drops an
-- older one); UNIT_AURA player and bag changes coalesced to 0.3 s.
-- What counts: bag items of item class Consumable by subclass (Enum.ItemConsumableSubclass: Fooddrink 5 whose
-- tooltip promises Well Fed, Flasksphials 3, Elixir 2, Scroll 4 - live enums.txt); a flask, elixir or scroll is up when
-- an aura carries the spell its item casts (C_Item.GetItemSpell); food when an aura is named Well Fed.
-- Item popup: resting 0.15 s on the row's icon opens our flyout leftwards (Blizzard's flyout art:
-- ui-hud-actionbar-iconframe-flyoutbuttonleft, _ui-hud-actionbar-iconframe-flyoutmidleft,
-- ui-hud-actionbar-iconframe-flyoutbottomleft; 38 high, ends 9, buttons 30 spaced 4 with
-- ui-hud-actionbar-iconframe 32 x 31 and its mouseover frame, the count 12). Buttons are SecureActionButtonTemplate
-- type "item", item "item:ID", their attributes set only out of combat; the flyout is hidden at PLAYER_REGEN_DISABLED
-- (before the lockdown) and closes 0.3 s after the pointer leaves both it and the icon. Motion: alpha + 6 units from
-- the icon side in 160 ms ease-out; back toward the icon, alpha + 4, 120 ms ease-in.

local _, ns = ...

local C = {}
ns.Consumables = C

local Reminders, Stack, Motion = ns.Reminders, ns.AlertStack, ns.Motion
local Guard = ns.Guard("consumables")
local issecret = issecretvalue or function() return false end

local KINDS = { "food", "flask", "elixir", "scroll" }
local OPTION = { food = "consumFood", flask = "consumFlask", elixir = "consumElixir", scroll = "consumScroll" }
local WORD = { food = "food buff", flask = "flask", elixir = "elixir", scroll = "scroll" }
local TITLE = { food = "Food", flask = "Flask", elixir = "Elixir", scroll = "Scroll" }
local CONSUMABLE = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0
local SUB = Enum and Enum.ItemConsumableSubclass or {}
local KIND_OF_SUB = { [SUB.Fooddrink or 5] = "food", [SUB.Flasksphials or 3] = "flask", [SUB.Elixir or 2] = "elixir", [SUB.Scroll or 4] = "scroll" }
local WELL_FED = "Well Fed"

-- The scrolls that count: the six stat buffs, ranks I-IV (Agility, Intellect, Protection, Spirit, Stamina, Strength).
-- Forever files ~40 more items under Consumable > Scroll that are no buff of that kind: the mage's Comprehension
-- scrolls ("Scroll: THAW WORDS", AllowableClass 128 + a required skill), Imbue / Familiar / Cryoblast scrolls - each
-- with a use spell, so the use-spell test alone called them "No scroll" for every class (the user, 2026-11-09, a
-- hunter carrying Thaw Words). Ids: Item + ItemSparse build 1.60.1.70862, ClassID 0 SubclassID 4.
local BUFF_SCROLLS = {}
for _, id in ipairs({ 3012, 1477, 4425, 10309, 955, 2290, 4419, 10308, 3013, 1478, 4421, 10305,
	1181, 1712, 4424, 10306, 1180, 1711, 4422, 10307, 954, 2289, 4426, 10310 }) do BUFF_SCROLLS[id] = true end
C.BUFF_SCROLLS = BUFF_SCROLLS

local Plain = ns.Plain

local function DB() return Reminders and Reminders.DB() end

-- One of the four rows on (0.89.3: Reminders has no module switch any more).
function C.AnyOn(db)
	if not db then return false end
	for _, key in pairs(OPTION) do if db[key] then return true end end
	return false
end

--------------------------------------------------------------------------------
-- What the bags carry: kind -> { { id, bag, slot, count, level, spell } } (the highest required level first)
--------------------------------------------------------------------------------

local itemFacts = {} -- itemID -> { kind, spell } or false (nothing of ours); filled once per item
local carried = { food = {}, flask = {}, elixir = {}, scroll = {} }

local function PromisesWellFed(itemID)
	if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return false end
	-- Not cached yet: the tooltip would say "Retrieving item information" - asked again when the data arrives.
	if C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(itemID) then
		if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
		C.waitingForItems = true
		return nil
	end
	local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
	if not ok or type(data) ~= "table" then return nil end
	for _, line in ipairs(data.lines or {}) do
		local text = Plain(line.leftText, "string")
		if text and text:lower():find("well fed", 1, true) then return true end
	end
	return false
end

local function Classify(itemID)
	local hit = itemFacts[itemID]
	if hit ~= nil then return hit end
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	local kind = classID == CONSUMABLE and KIND_OF_SUB[subclassID] or nil
	if kind == "scroll" and not BUFF_SCROLLS[itemID] then kind = nil end
	if not kind then itemFacts[itemID] = false return false end
	if kind == "food" then
		local promises = PromisesWellFed(itemID)
		if promises == nil then return false end -- not loaded yet: asked again next scan
		if not promises then itemFacts[itemID] = false return false end
	end
	local _, spell = C_Item.GetItemSpell(itemID)
	hit = { kind = kind, spell = Plain(spell, "number") }
	itemFacts[itemID] = hit
	if hit.spell and kind ~= "food" then C.Remember(hit.spell, kind) end
	return hit
end

-- Every flask, elixir and scroll spell a bag scan ever met: spell -> kind, kept in SpookieUIDB.consumSpells (facts about
-- items, not settings). Its buff counts as up after the last one was used (report 20261122-012857 "...": Elixir
-- of the Mongoose up, the last one drunk, another elixir carried - "No elixir").
local function KnownSpells()
	if type(SpookieUIDB) ~= "table" then return nil end
	if type(SpookieUIDB.consumSpells) ~= "table" then SpookieUIDB.consumSpells = {} end
	return SpookieUIDB.consumSpells
end
function C.Remember(spell, kind)
	local known = KnownSpells()
	if known and known[spell] ~= kind then known[spell] = kind end
end
-- For docs/harness/wave6spec.lua: a new session (the item facts gone, SpookieUIDB kept).
function C.ForgetSessionForTest() wipe(itemFacts) end

-- From the shared snapshot (UI/Bags.lua, audit 2026-10-08 H3); bags 0-4 (food and potions never sit in the reagent bag).
local seen = {}
local function ScanSlot(bag, slot, info)
	local id = Plain(info.itemID, "number")
	if not id then return end
	local facts = Classify(id)
	if not facts then return end
	local count = Plain(info.stackCount, "number") or 1
	local entry = seen[id]
	if entry then
		entry.count = entry.count + count
	else
		local _, _, _, _, minLevel = C_Item.GetItemInfo(id)
		entry = { id = id, bag = bag, slot = slot, count = count, level = Plain(minLevel, "number") or 0, spell = facts.spell }
		seen[id] = entry
		local list = carried[facts.kind]
		list[#list + 1] = entry
	end
end
local MAIN_BAGS = { reagent = false }
local function ByLevel(a, b) if a.level ~= b.level then return a.level > b.level end return a.id < b.id end

local function Scan()
	for _, kind in ipairs(KINDS) do wipe(carried[kind]) end
	wipe(seen)
	ns.Bags.Each(ScanSlot, MAIN_BAGS)
	for _, kind in ipairs(KINDS) do table.sort(carried[kind], ByLevel) end
	if C.waitingForItems and C.WatchItems then C.WatchItems() end
end
C.Scan = Scan

--------------------------------------------------------------------------------
-- What is up: kind -> { expires, duration, name } or false; kept while auras cannot be read
--------------------------------------------------------------------------------

local up = {}          -- kind -> aura facts / false
local frozen = false  -- the last read could not happen (secret auras): rows grey, last state kept
local lastRead = nil  -- GetTime() of the last real read

function C.AurasSecret()
	if not (C_Secrets and C_Secrets.ShouldAurasBeSecret) then return false end
	local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
	if not ok then return true end
	if issecret(secret) then return true end
	return secret == true
end

-- Reads the player's buffs once; false when they cannot be read now (secret or combat): nothing is called then.
local function ReadAuras()
	if C.AurasSecret() or InCombatLockdown() or not Reminders.Calm() then return false end
	local spells = {}
	local known = KnownSpells()
	if known then
		for spell, kind in pairs(known) do if type(spell) == "number" and carried[kind] then spells[spell] = kind end end
	end
	for _, kind in ipairs(KINDS) do
		for _, entry in ipairs(carried[kind]) do if entry.spell then spells[entry.spell] = kind end end
		up[kind] = false
	end
	for index = 1, 40 do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
		if not ok or type(aura) ~= "table" then break end
		local spellId, name = Plain(aura.spellId, "number"), Plain(aura.name, "string")
		local kind = spellId and spells[spellId] or (name == WELL_FED and "food") or nil
		if kind then
			local facts = { expires = Plain(aura.expirationTime, "number"), duration = Plain(aura.duration, "number"), name = name }
			local old = up[kind]
			if not old or ((facts.expires or 0) > (old.expires or 0)) then up[kind] = facts end
		end
	end
	lastRead = GetTime()
	return true
end
C.Up = function() return up end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local wakeGeneration = 0
local Update

local function Where(db)
	if db.consumWhere == "everywhere" then return true end
	local inInstance, kind = IsInInstance()
	return Plain(inInstance, "boolean") == true and (kind == "party" or kind == "raid")
end

-- One wake at the earliest crossing (warn line or expiry) of what is up.
local function ScheduleWake(warn)
	wakeGeneration = wakeGeneration + 1
	local generation, now, earliest = wakeGeneration, GetTime(), nil
	for _, kind in ipairs(KINDS) do
		local facts = up[kind]
		if facts and facts.expires and facts.expires > 0 then
			for _, at in ipairs({ facts.expires - warn, facts.expires }) do
				if at > now and (not earliest or at < earliest) then earliest = at end
			end
		end
	end
	C.nextWake = earliest
	if not earliest then return end
	C_Timer.After(math.max(0.05, earliest - now + 0.05), Guard(function()
		if generation == wakeGeneration then Update() end
	end))
end

local function Icon(kind)
	local entry = carried[kind][1]
	if entry then
		local ok, icon = pcall(C_Item.GetItemIconByID, entry.id)
		if ok and (type(icon) == "number" or type(icon) == "string") then return icon end
	end
	return Reminders.Samples()[kind].icon
end

local function EntryFor(kind, warn)
	local db = DB()
	if not db[OPTION[kind]] or #carried[kind] == 0 then return nil end
	local facts = up[kind]
	local colors = Reminders.Colors
	local entry
	if not facts then
		entry = { text = "No " .. WORD[kind], color = colors.YELLOW, icon = Icon(kind) }
	elseif facts.expires and facts.expires > 0 then
		local left = facts.expires - GetTime()
		if left > warn then return nil end
		if left <= 0 then
			entry = { text = "No " .. WORD[kind], color = colors.YELLOW, icon = Icon(kind) }
		else
			entry = { text = ("%s %d min"):format(TITLE[kind], math.max(1, math.ceil(left / 60))), color = colors.ORANGE, icon = Icon(kind) }
		end
	else
		return nil -- up with no end
	end
	if frozen then entry.color = colors.GREY end
	return entry
end

local hits = {} -- kind -> the mouse area over the row's icon
local EnsureHit

function Update()
	local db = DB()
	if not db then return end
	if not (C.AnyOn(db) and Reminders.Calm() and Where(db)) then
		for _, kind in ipairs(KINDS) do Reminders.Put(kind, nil) end
		return
	end
	frozen = not ReadAuras()
	local warn = (tonumber(db.consumWarn) or 0) * 60
	for _, kind in ipairs(KINDS) do
		Reminders.Put(kind, EntryFor(kind, warn))
		if Stack.Get(kind) then EnsureHit(kind) end
	end
	if not frozen then ScheduleWake(warn) end
end
C.Update = function() Guard(Update)() end

--------------------------------------------------------------------------------
-- The item popup
--------------------------------------------------------------------------------

local BUTTON, SPACING, ENDS, HEIGHT = 30, 4, 9, 38
local OPEN_DELAY, CLOSE_DELAY = 0.15, 0.3
local flyout, buttons = nil, {}
local openKind, sampleItems
local openTimer, closeTimer = 0, 0

local function Atlas(texture, name)
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) then
		texture:SetAtlas(name)
		return true
	end
	return false
end

local function BuildFlyout()
	if flyout or InCombatLockdown() then return flyout end
	flyout = CreateFrame("Frame", "SpookieUIConsumablesFlyout", UIParent)
	flyout:SetFrameStrata("MEDIUM")
	flyout:SetSize(ENDS * 2 + BUTTON, HEIGHT)
	flyout:EnableMouse(true)
	flyout:Hide()
	-- Blizzard's horizontal flyout art: the cap at the icon's side, a tiled middle, the far end.
	flyout.cap = flyout:CreateTexture(nil, "BACKGROUND")
	flyout.cap:SetPoint("TOPRIGHT")
	flyout.cap:SetPoint("BOTTOMRIGHT")
	flyout.cap:SetWidth(ENDS + 4)
	flyout.far = flyout:CreateTexture(nil, "BACKGROUND")
	flyout.far:SetPoint("TOPLEFT")
	flyout.far:SetPoint("BOTTOMLEFT")
	flyout.far:SetWidth(ENDS + 4)
	flyout.mid = flyout:CreateTexture(nil, "BACKGROUND")
	flyout.mid:SetPoint("TOPLEFT", flyout.far, "TOPRIGHT")
	flyout.mid:SetPoint("BOTTOMRIGHT", flyout.cap, "BOTTOMLEFT")
	local art = Atlas(flyout.cap, "ui-hud-actionbar-iconframe-flyoutbuttonleft")
	art = Atlas(flyout.far, "ui-hud-actionbar-iconframe-flyoutbottomleft") and art
	art = Atlas(flyout.mid, "_ui-hud-actionbar-iconframe-flyoutmidleft") and art
	if not art then
		for _, t in ipairs({ flyout.cap, flyout.far, flyout.mid }) do t:SetColorTexture(0, 0, 0, 0.6) end
	end
	flyout:SetScript("OnLeave", function() C.CloseSoon() end)
	return flyout
end

local function NewButton(index)
	local button = CreateFrame("Button", "SpookieUIConsumablesFlyoutButton" .. index, flyout, "SecureActionButtonTemplate")
	-- Both: SecureActionButton_OnClick acts on the press or the release by ActionButtonUseKeyDown (rulebook).
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetSize(BUTTON, BUTTON)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetAllPoints()
	button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	button.frame = button:CreateTexture(nil, "OVERLAY")
	button.frame:SetSize(32, 31)
	button.frame:SetPoint("CENTER")
	if not Atlas(button.frame, "ui-hud-actionbar-iconframe") then button.frame:Hide() end
	local hover = button:CreateTexture(nil, "HIGHLIGHT")
	hover:SetSize(32, 31)
	hover:SetPoint("CENTER")
	if not Atlas(hover, "ui-hud-actionbar-iconframe-mouseover") then hover:SetColorTexture(1, 1, 1, 0.15) end
	button.count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	button.count:SetPoint("BOTTOMRIGHT", -2, 2)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		if self.bag and self.slot then GameTooltip:SetBagItem(self.bag, self.slot) elseif self.itemID then GameTooltip:SetItemByID(self.itemID) end
		GameTooltip:AddLine(openKind == "food" and "Click to eat" or "Click to use", DISABLED_FONT_COLOR:GetRGB())
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function(self)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		C.CloseSoon()
	end)
	buttons[index] = button
	return button
end

local function Items(kind)
	if sampleItems and Reminders.Forced(kind) then return sampleItems end
	return carried[kind]
end

local function Place(row, dx)
	-- Placed beside the icon on the screen, never anchored to the row: the stack stays free in combat (UI/AlertStack.lua).
	Stack.Beside(flyout, row.key, "RIGHT", "LEFT", -4 + dx, 0)
end

-- Opens the popup of a kind beside its row (out of combat only: its buttons are secure).
function C.Open(kind)
	if InCombatLockdown() or not Reminders.Calm() then return false end
	local db = DB()
	if not (db and db.consumPopup) then return false end
	local row = Stack.Row(kind)
	if not (row and row:IsShown()) then return false end
	local items = Items(kind)
	if #items == 0 or not BuildFlyout() then return false end
	openKind = kind
	local n = math.min(#items, 8)
	for index = 1, n do
		local item = items[index]
		local button = buttons[index] or NewButton(index)
		button:SetAttribute("type", "item")
		button:SetAttribute("item", "item:" .. item.id)
		button.itemID, button.bag, button.slot = item.id, item.bag, item.slot
		local ok, icon = pcall(C_Item.GetItemIconByID, item.id)
		button.icon:SetTexture(ok and icon or 134400)
		button.count:SetText((item.count or 0) > 1 and tostring(item.count) or "")
		button:ClearAllPoints()
		button:SetPoint("RIGHT", flyout, "RIGHT", -(ENDS + (index - 1) * (BUTTON + SPACING)), 0)
		button:Show()
	end
	for index = n + 1, #buttons do buttons[index]:Hide() end
	flyout:SetSize(ENDS * 2 + n * BUTTON + (n - 1) * SPACING, HEIGHT)
	flyout:SetFrameLevel(row:GetFrameLevel() + 5)
	local was = flyout:IsShown()
	Motion.Stop(flyout, "fly")
	flyout:Show()
	if was or Motion.reduced then
		Place(row, 0)
		flyout:SetAlpha(1)
	else
		Place(row, 6)
		flyout:SetAlpha(0)
		Motion.Run(flyout, "fly", 0.16, 0, function(p)
			if InCombatLockdown() then return end
			flyout:SetAlpha(p)
			Place(row, 6 * (1 - p))
		end)
	end
	return true
end

function C.Close(instant)
	if not flyout or not flyout:IsShown() then return end
	if InCombatLockdown() then return end
	openKind = nil
	Motion.Stop(flyout, "fly")
	if instant or Motion.reduced then
		flyout:Hide()
		return
	end
	local point, relativeTo, relativePoint, x = flyout:GetPoint(1)
	Motion.Run(flyout, "fly", 0.12, 0, function(p)
		if InCombatLockdown() then return end
		flyout:SetAlpha(1 - p)
		if point and type(x) == "number" then
			flyout:ClearAllPoints()
			flyout:SetPoint(point, relativeTo, relativePoint, x + 4 * p, 0)
		end
	end, function() if not InCombatLockdown() then flyout:Hide() flyout:SetAlpha(1) end end, function(t) return t * t end)
end

local function PointerOver()
	if flyout and flyout:IsShown() and flyout:IsMouseOver() then return true end
	for _, hit in pairs(hits) do if hit:IsVisible() and hit:IsMouseOver() then return true end end
	return false
end

function C.CloseSoon()
	closeTimer = closeTimer + 1
	local token = closeTimer
	C_Timer.After(CLOSE_DELAY, Guard(function()
		if token ~= closeTimer or PointerOver() then return end
		C.Close()
	end))
end

-- The icon's tooltip while auras are hidden (the frozen state).
local function FrozenTooltip(owner, kind)
	local entry = carried[kind][1]
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local name = entry and C_Item.GetItemNameByID(entry.id) or TITLE[kind]
	GameTooltip:SetText(name or TITLE[kind], HIGHLIGHT_FONT_COLOR:GetRGB())
	GameTooltip:AddLine("Auras are hidden here right now.", DISABLED_FONT_COLOR:GetRGB())
	if lastRead then
		local minutes = math.floor((GetTime() - lastRead) / 60)
		local facts = up[kind]
		local left = facts and facts.expires and facts.expires > 0 and math.max(0, math.ceil((facts.expires - lastRead) / 60))
		GameTooltip:AddLine(("Last seen %d min ago%s."):format(minutes, left and (": " .. left .. " min left") or ""), DISABLED_FONT_COLOR:GetRGB())
	end
	GameTooltip:Show()
end

function EnsureHit(kind)
	local row = Stack.Row(kind)
	if not row or hits[kind] then return end
	local hit = CreateFrame("Frame", nil, row)
	hit:SetAllPoints(row.edge)
	hit:EnableMouse(true)
	hit:SetScript("OnEnter", Guard(function(self)
		if frozen then FrozenTooltip(self, kind) return end
		openTimer = openTimer + 1
		closeTimer = closeTimer + 1
		local token = openTimer
		C_Timer.After(OPEN_DELAY, Guard(function()
			if token == openTimer and self:IsVisible() and self:IsMouseOver() then C.Open(kind) end
		end))
	end))
	hit:SetScript("OnLeave", function(self)
		openTimer = openTimer + 1
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		C.CloseSoon()
	end)
	hits[kind] = hit
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local QueueUpdate = ns.Debounce(0.3, Guard(function()
	-- Outside where the rows show (consumWhere "instances": the open world) the bags are not read; the change
	-- waits, marked, for the next zone change into an instance (audit 2026-10-08 H3).
	local db = DB()
	if C.dirty and db and Where(db) then C.dirty = false Scan() end
	Update()
end))
local function Queue(rescan)
	if rescan then C.dirty = true end
	QueueUpdate()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		C.Combat(true)
	elseif event == "BAG_UPDATE_DELAYED" then
		Queue(true)
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		-- Registered only while an item of ours waits for its data (the event floods while the item cache is cold:
		-- the Auction House, loot lists; audit 2026-10-08 Low).
		if C.waitingForItems then C.waitingForItems = false Queue(true) end
		events:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
	else
		Queue(false)
	end
end))

function C.WatchItems()
	local db = DB()
	if C.AnyOn(db) then events:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
end

-- Combat: the popup and its secure buttons go first, before the lockdown (Reminders calls this at
-- PLAYER_REGEN_DISABLED too, whichever frame hears it first).
function C.Combat(on)
	if on then
		openTimer, closeTimer = openTimer + 1, closeTimer + 1
		if flyout and not InCombatLockdown() then
			Motion.Stop(flyout, "fly")
			flyout:Hide()
			flyout:ClearAllPoints()
		end
	end
end

local function Refresh(db)
	events:UnregisterAllEvents()
	if not C.AnyOn(db) then
		C.Close(true)
		return
	end
	events:RegisterEvent("BAG_UPDATE_DELAYED")
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:RegisterUnitEvent("UNIT_AURA", "player")
	Scan()
end

if Reminders and Reminders.Register then
	Reminders.Register({ keys = KINDS, update = Update, refresh = Refresh, combat = C.Combat })
end

-- The self-test and the harness: the food row forced with three sample items (Roasted Quail, Wild Hog Shank,
-- Cured Ham Steak unless the bags hold real ones); C.Test(false) puts it back.
function C.Test(on)
	if on then
		sampleItems = {}
		for _, id in ipairs({ 8952, 3771, 4599 }) do sampleItems[#sampleItems + 1] = { id = id, count = 6 } end
		if #carried.food > 0 then sampleItems = carried.food end
		Reminders.Force("food", true)
		local row = Stack.Row("food")
		if row then EnsureHit("food") end
	else
		C.Close(true)
		sampleItems = nil
		Reminders.Force("food", false)
	end
end

C.Flyout = function() return flyout end
C.Buttons = function() return buttons end
C.Hit = function(kind) return hits[kind] end
C.Frozen = function() return frozen end
C.SetFrozenForTest = function(value) frozen = value end
