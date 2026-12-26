-- Quality of life > Bank view: what was in the bank at the last visit, away from a banker. The real bank only opens at
-- a banker (the server decides), so every visit is saved and a button in Blizzard's bag window (or /spookie bank, or
-- a key the player binds) shows that copy: a grid per bank tab, a search that dims what does not match, other
-- characters on the realm in their class colours. The same copies give Item counts (Owned.lua) its bank part.
-- Two switches since 0.88.9 (plan 2026-10-12 Task 16): the window with its bag button (bankWindow) and Item counts
-- (ownedCounts); a visit is saved while either needs it.
--
-- Facts from Blizzard's source for client 1.60.1 and the live dump (references/live/idle):
--   * Forever's bank is retail's tab bank, not vanilla's: Blizzard_UIPanels_Game.toc loads Camelot/BankFrame.lua
--     ("[Game]\BankFrame.lua [AllowLoadGameType camelot]") on top of Mainline/BankFrameTemplates.lua. There is no bank
--     container -1 (Enum.BagIndex.Keyring = -1 on this client) and no reagent bank: the character bank is
--     Enum.BagIndex.CharacterBankTab_1..9 = 6..14, the account bank AccountBankTab_1..9 = 15..23 (live enums).
--   * The purchased tabs: C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character) -> { { ID = bag index, name,
--     icon, ... } } (BankDocumentation.lua BankTabData). C_Bank.ShouldUsePlayerBagsInBank: on Camelot a tab is a bag
--     put into a bank bag slot, so its size is that bag's (C_Container.GetContainerNumSlots(tab.ID)). The first tab
--     costs nothing and Blizzard buys it as the bank opens (BankFrameMixin:PurchaseFirstSlot): tab 1 is "Bank", the
--     others "Bag 1".. as the bank frame's bag buttons count them.
--   * C_Container.GetContainerItemInfo(bag, slot) -> { itemID, hyperlink, stackCount, quality, iconFileID, itemName,
--     ... } (ContainerDocumentation.lua ContainerItemInfo); Blizzard's bank panel reads the tabs exactly so
--     (BankFrameTemplates.lua:564).
--   * Events: BANKFRAME_OPENED, BANKFRAME_CLOSED, PLAYERBANKSLOTS_CHANGED(slot), BANK_TABS_CHANGED(bankType),
--     PLAYER_ACCOUNT_BANK_TAB_SLOTS_CHANGED(slot) (BankDocumentation.lua), BAG_UPDATE(bagID), BAG_CONTAINER_UPDATE
--     (ContainerDocumentation.lua).
--   * Key bindings: the client loads Bindings.xml by itself (rulebook 3: not listed in the toc). category="ADDONS"
--     puts it under Key Bindings > AddOns (Keybindings.lua resolves the category through GetBindingCategoryName,
--     ADDONS = "AddOns" in the live constants). No key is set by SpookieUI (0.48.1 tried Shift+B; it did not work for
--     the user, 2026-10-04): the player binds one there if they want.
--   * Names: a copy is kept under the character's full name ("...", ns.PlayerName in Core.lua); copies the
--     cut name ("Spookie") was given up to 0.48.1 move to it. Each copy has the class file (UnitClass's second return)
--     for the class colour.
--   * The bag window button (see "The button in the bag window"): Mainline/ContainerFrame.lua, which Camelot runs
--     (rulebook "Bags"). The combined window ContainerFrameCombinedBags and the separate backpack ContainerFrame1 are
--     PortraitFrameFlatTemplate frames with a CloseButton (SharedUIPanelTemplates.xml:672). Their search row has no
--     free room: the combined search box is 330 wide from x 62 (ContainerFrameCombinedBagsMixin:SetSearchBoxPoint),
--     the backpack's 96 from x 42, and the cleanup button BagItemAutoSortButton (28x26) sits at TOPRIGHT -9, -34
--     (UpdateSearchBox) - so the button goes in the title bar, left of the close button.
-- Nothing of Blizzard's is written: the window is ours, the bank frame is only listened to, the bag window button is
-- our own frame parented and anchored to Blizzard's bag frame (HookScript OnShow, no field set on it).

local _, ns = ...

local Style, Motion, Widgets = ns.Style, ns.Motion, ns.Widgets
local MODULE_ID = "bank"
local db

local Guard = ns.Guard("bank view")
local issecretvalue = issecretvalue or function() return false end

local CHARACTER = (Enum.BankType and Enum.BankType.Character) or 0
local ACCOUNT = (Enum.BankType and Enum.BankType.Account) or 2
local FIRST_BANK_BAG = (Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1) or 6
local LAST_BANK_BAG = (Enum.BagIndex and Enum.BagIndex.AccountBankTab_9) or 23

BINDING_HEADER_SPOOKIEUI = "SpookieUI"
BINDING_NAME_SPOOKIEUI_BANKVIEW = "Toggle bank view"

local EMPTY_TEXT = "Visit a banker once to see your bank here."

-- A value the game may hand out secret: nil then, so it is never compared or stored.
local function Clear(value)
	if issecretvalue(value) then return nil end
	return value
end

-- The window and its bag button are on.
local function WindowOn(settings)
	return settings ~= nil and settings.bankWindow == true
end

-- Item counts in tooltips are on (Owned.lua; its own switch since 0.88.9, no longer behind the window's).
local function CountsOn(settings)
	return settings ~= nil and settings.ownedCounts ~= nil and settings.ownedCounts ~= "off"
end

-- A bank visit is saved: the window shows the copy, and the counts' bank part (ownedBank) reads it.
local function Records(settings)
	return WindowOn(settings) or (CountsOn(settings) and settings.ownedBank ~= false)
end

local function Realm()
	return ns.RealmName() or "?"
end

-- The full name, surname included ("My Character"): the key of this character's copy.
local function PlayerName()
	return ns.PlayerName()
end

local function PlayerClass()
	local _, classFile = UnitClass("player")
	if issecretvalue(classFile) or type(classFile) ~= "string" or classFile == "" then return nil end
	return classFile
end

-- { r, g, b } of a class file ("HUNTER"), or nil (ns.ClassColor).
local function ClassColorTable(classFile)
	local r, g, b = ns.ClassColor(classFile)
	if r then return { r, g, b } end
	return nil
end

--------------------------------------------------------------------------------
-- Reading the bank
--------------------------------------------------------------------------------

-- The bag indexes of a bank type's purchased tabs, in order.
local function TabBags(bankType)
	local bags = {}
	local ok, data = pcall(C_Bank.FetchPurchasedBankTabData, bankType)
	if ok and type(data) == "table" then
		for _, tab in ipairs(data) do
			local id = type(tab) == "table" and Clear(tab.ID)
			if type(id) == "number" then bags[#bags + 1] = id end
		end
	end
	if #bags == 0 then
		local okIDs, ids = pcall(C_Bank.FetchPurchasedBankTabIDs, bankType)
		if okIDs and type(ids) == "table" then
			for _, id in ipairs(ids) do
				id = Clear(id)
				if type(id) == "number" then bags[#bags + 1] = id end
			end
		end
	end
	return bags
end

local function NameFromLink(link)
	return type(link) == "string" and link:match("|h%[(.-)%]|h") or nil
end

-- One slot as it is saved, or nil when it is empty or any part the view needs is secret.
local function ReadSlot(bag, slot)
	local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
	if not ok or type(info) ~= "table" then return nil end
	local id, link = Clear(info.itemID), Clear(info.hyperlink)
	if type(id) ~= "number" then return nil end
	if type(link) ~= "string" then link = nil end
	local count, quality, icon, name = Clear(info.stackCount), Clear(info.quality), Clear(info.iconFileID), Clear(info.itemName)
	return {
		id = id, link = link,
		count = type(count) == "number" and count or 1,
		quality = type(quality) == "number" and quality or nil,
		icon = (type(icon) == "number" or type(icon) == "string") and icon or nil,
		name = (type(name) == "string" and name ~= "") and name or NameFromLink(link),
	}
end

-- A bank type's tabs: { { bag, size, bagName, items = { [slot] = item } } }; nil when the API is not there.
local function ReadBank(bankType)
	if not (C_Bank and C_Container and C_Container.GetContainerNumSlots) then return nil end
	local tabs = {}
	for _, bag in ipairs(TabBags(bankType)) do
		local ok, size = pcall(C_Container.GetContainerNumSlots, bag)
		size = ok and Clear(size) or nil
		if type(size) == "number" and size > 0 then
			local items = {}
			for slot = 1, size do items[slot] = ReadSlot(bag, slot) end
			local okName, bagName = pcall(C_Container.GetBagName, bag)
			bagName = okName and Clear(bagName) or nil
			tabs[#tabs + 1] = { bag = bag, size = size, bagName = type(bagName) == "string" and bagName ~= "" and bagName or nil, items = items }
		end
	end
	return tabs
end

local function Slots(tabs)
	local total = 0
	for _, tab in ipairs(tabs or {}) do total = total + (tab.size or 0) end
	return total
end

--------------------------------------------------------------------------------
-- Snapshots: db.snapshots[realm][name] = { time, class, tabs }; db.account = { time, tabs } (the account bank is
-- the account's, not a character's). Records (Core.lua ns.RECORDS): a reset never wipes them.
--------------------------------------------------------------------------------

local bankOpen = false
local S = { viewing = nil, query = "", scroll = 0, maxScroll = 0, closing = false } -- the window's state
local totalsCache = setmetatable({}, { __mode = "k" }) -- snapshot -> { [itemID] = count }
local OnSnapshot -- set by the window below: redraws it when it shows this character

local function RealmSnapshots(create)
	if not db then return nil end
	if create then
		db.snapshots = db.snapshots or {}
		db.snapshots[Realm()] = db.snapshots[Realm()] or {}
	end
	return db.snapshots and db.snapshots[Realm()]
end

local function SnapshotOf(name)
	local list = RealmSnapshots(false)
	local snap = list and list[name]
	return type(snap) == "table" and type(snap.tabs) == "table" and snap or nil
end

-- This character's copy saved under the cut name (up to 0.48.1: "Spookie" for "My Character") moves to the full name,
-- unless the full name has one already; a copy without the class file gets this character's.
local function MigrateSnapshots()
	local list = RealmSnapshots(false)
	if type(list) ~= "table" then return end
	local first, full = ns.PlayerFirstName(), PlayerName()
	if first and first ~= full and list[first] ~= nil then
		if list[full] == nil then list[full] = list[first] end
		list[first] = nil
		if S and S.viewing == first then S.viewing = full end
	end
	local mine = list[full]
	if type(mine) == "table" and mine.class == nil then mine.class = PlayerClass() end
end

-- final: the read at BANKFRAME_CLOSED. The client may already have let go of the bank's contents then, so an empty
-- read there keeps the copy taken while it was open instead of wiping it.
local function Snapshot(final)
	if not Records(db) then return end
	if not (bankOpen or final) then return end
	local tabs = ReadBank(CHARACTER)
	if not tabs then return end
	if final and Slots(tabs) == 0 then return end
	RealmSnapshots(true)[PlayerName()] = { time = GetServerTime(), class = PlayerClass(), tabs = tabs }
	local okView, canView = pcall(C_Bank.CanViewBank, ACCOUNT)
	if okView and Clear(canView) == true then
		local accountTabs = ReadBank(ACCOUNT)
		if accountTabs and Slots(accountTabs) > 0 then db.account = { time = GetServerTime(), tabs = accountTabs } end
	end
	if ns.Owned then ns.Owned.ClearCache() end -- the tooltip's counts (Owned.lua) read this copy
	if OnSnapshot then OnSnapshot() end
end

-- Many events come in a burst (a stack moved fires several): one read a moment after the last.
local Queue = ns.Debounce(0.3, Guard(function() Snapshot(false) end))

-- { [itemID] = count } over a snapshot's tabs, built once per snapshot.
local function Totals(snap)
	if not snap then return {} end
	local totals = totalsCache[snap]
	if totals then return totals end
	totals = {}
	for _, tab in ipairs(snap.tabs or {}) do
		for slot = 1, tab.size or 0 do
			local item = tab.items and tab.items[slot]
			if type(item) == "table" and item.id then totals[item.id] = (totals[item.id] or 0) + (item.count or 1) end
		end
	end
	totalsCache[snap] = totals
	return totals
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

-- The grid as Blizzard's bank on Forever draws it (2026-10-05: "match the standard bank's dimensions"): 8 columns
-- of 37 px item buttons, 13 apart across and 10 down (Blizzard_UIPanels_Game Camelot/BankFrame.xml, a 480 x 460
-- panel, and Mainline/BankFrameTemplates.lua GenerateAndPlaceOnePageOfItemButtons: uniform 13, row -10).
local BTN, GAP, ROW_GAP, COLS = 37, 13, 10, 8
local PAD, BAR = 16, 6
local HEADER, TOOLBAR, FOOTER, GROUP_HEAD, GROUP_GAP = 32, 36, 26, 24, 12
local WIDTH = PAD * 2 + COLS * BTN + (COLS - 1) * GAP + BAR + 4
local HEIGHT = 560
local DIM = 0.22 -- a slot the search does not match
local SCROLL_STEP = 2 * (BTN + ROW_GAP)

local window, viewport, content, track, thumb, searchBox
local buttons, heads = {}, {}

local function NoMotion()
	return Motion.reduced or InCombatLockdown()
end

local function Ago(time)
	local seconds = math.max(0, GetServerTime() - (tonumber(time) or 0))
	if seconds < 60 then return "just now" end
	if seconds < 3600 then return ("%d min ago"):format(math.floor(seconds / 60)) end
	if seconds < 86400 then return ("%d h ago"):format(math.floor(seconds / 3600)) end
	local days = math.floor(seconds / 86400)
	return days == 1 and "1 day ago" or ("%d days ago"):format(days)
end

-- Characters on this realm with a copy: this one first, the rest by name.
local function Characters()
	local out, list = {}, RealmSnapshots(false) or {}
	local me = PlayerName()
	for name, snap in pairs(list) do
		if type(snap) == "table" and type(snap.tabs) == "table" and name ~= me then out[#out + 1] = name end
	end
	table.sort(out)
	if SnapshotOf(me) then table.insert(out, 1, me) end
	return out
end

local function CharacterChoices()
	local choices = {}
	for _, name in ipairs(Characters()) do
		local snap = SnapshotOf(name)
		choices[#choices + 1] = { value = name, label = name, color = ClassColorTable(snap and snap.class) }
	end
	return choices
end

-- The groups the grid shows: the viewed character's tabs, then the account bank's when one was ever seen.
local function Groups(snap)
	local groups = {}
	if not snap then return groups end
	for index, tab in ipairs(snap.tabs) do
		local label = index == 1 and "Bank" or ("Bag " .. (index - 1))
		groups[#groups + 1] = { label = label, detail = index > 1 and tab.bagName or nil, tab = tab }
	end
	local account = db and db.account
	if type(account) == "table" and type(account.tabs) == "table" then
		for index, tab in ipairs(account.tabs) do
			groups[#groups + 1] = { label = index == 1 and "Account bank" or ("Account bank " .. index), tab = tab }
		end
	end
	return groups
end

local function SetScroll(y)
	S.scroll = math.max(0, math.min(S.maxScroll, y or 0))
	viewport:SetVerticalScroll(S.scroll)
	local viewHeight = viewport:GetHeight() or 1
	local total = viewHeight + S.maxScroll
	track:SetShown(S.maxScroll > 0)
	if S.maxScroll > 0 and total > 0 then
		local trackHeight = track:GetHeight() or viewHeight
		local thumbHeight = math.max(24, trackHeight * viewHeight / total)
		thumb:SetHeight(thumbHeight)
		thumb:ClearAllPoints()
		thumb:SetPoint("TOP", track, "TOP", 0, -(trackHeight - thumbHeight) * (S.scroll / S.maxScroll))
	end
end

local function Matches(item, query)
	if query == "" then return true end
	local name = item and (item.name or NameFromLink(item.link))
	if not name and item and item.id then name = C_Item.GetItemInfo(item.id) end
	return type(name) == "string" and name:lower():find(query, 1, true) ~= nil
end

-- Dims what the search does not match, in place (no entrance replays while typing), and says how many match.
local function ApplySearch()
	local query = S.query
	local found, used, slots = 0, 0, 0
	for _, button in ipairs(buttons) do
		if button:IsShown() then
			slots = slots + 1
			local item = button.item
			if item then used = used + 1 end
			local match = item and Matches(item, query)
			if match and query ~= "" then found = found + 1 end
			button:SetAlpha((query == "" or match) and 1 or DIM)
		end
	end
	if not S.viewing then
		window.count:SetText("")
	elseif query == "" then
		window.count:SetText(("%d of %d slots used"):format(used, slots))
	else
		window.count:SetText(found == 0 and "No match" or (found == 1 and "1 found" or ("%d found"):format(found)))
	end
end

local function QualityColor(quality)
	if type(quality) ~= "number" or quality < 2 then return nil end
	local r, g, b = C_Item.GetItemQualityColor(quality)
	if type(r) ~= "number" then return nil end
	return r, g, b
end

local function PaintButton(button, item)
	button.item = item
	if item then
		button.icon:SetTexture(item.icon or 134400) -- INV_Misc_QuestionMark when the icon was not known
		button.icon:Show()
		button.count:SetText((item.count or 1) > 1 and tostring(item.count) or "")
		local r, g, b = QualityColor(item.quality)
		if r then button.border:SetRGBA(r, g, b, 1) else button.border:SetColor("line") end
	else
		button.icon:Hide()
		button.count:SetText("")
		button.border:SetColor("hair")
	end
end

local function ButtonEnter(button)
	button.hover:Show()
	local item = button.item
	if not item then return end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	local shown = item.link and pcall(GameTooltip.SetHyperlink, GameTooltip, item.link)
	if not shown then pcall(GameTooltip.SetItemByID, GameTooltip, item.id) end
	GameTooltip:Show()
end

local function ButtonLeave(button)
	button.hover:Hide()
	if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

-- Shift-click: the item's link into the chat box, the way a bag slot does it.
local function ButtonClick(button)
	local item = button.item
	if not (item and item.link) then return end
	if HandleModifiedItemClick then
		HandleModifiedItemClick(item.link)
	elseif IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
		ChatEdit_InsertLink(item.link)
	end
end

local function NewButton()
	local button = CreateFrame("Button", nil, content)
	button:SetSize(BTN, BTN)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	Style.Solid(button, "BACKGROUND", "field"):SetAllPoints()
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetPoint("TOPLEFT", 1, -1)
	button.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- trims the icon art's own bevel, so the square edge is clean
	button.border = Style.Border(button, "line", "OVERLAY")
	button.hover = Style.Solid(button, "OVERLAY", "text", 0.10)
	button.hover:SetAllPoints()
	button.hover:Hide()
	button.count = button:CreateFontString(nil, "OVERLAY")
	Style.SetFont(button.count, Style.UI_FONT, 11, "OUTLINE")
	button.count:SetTextColor(Style.Color("text"))
	button.count:SetPoint("BOTTOMRIGHT", -2, 2)
	button.spookieBank = true -- the tooltip line reads the viewed character's copy for our own slots
	button:SetScript("OnEnter", Guard(ButtonEnter))
	button:SetScript("OnLeave", Guard(ButtonLeave))
	button:SetScript("OnClick", Guard(ButtonClick))
	return button
end

local function NewHead()
	local head = CreateFrame("Frame", nil, content)
	head:SetHeight(GROUP_HEAD)
	head.title = Style.Text(head, 12, "heading")
	head.title:SetPoint("LEFT", 0, 0)
	head.detail = Style.Text(head, 11, "muted")
	head.detail:SetPoint("LEFT", head.title, "RIGHT", 6, 0)
	head.used = Style.Text(head, 11, "muted")
	head.used:SetPoint("RIGHT", 0, 0)
	head.rule = Style.Solid(head, "BORDER", "hair")
	head.rule:SetHeight(1)
	head.rule:SetPoint("LEFT", head.detail, "RIGHT", 8, 0)
	head.rule:SetPoint("RIGHT", head.used, "LEFT", -8, 0)
	return head
end

local function UpdateHeader(snap)
	if not snap then
		window.who:Hide()
		window.updated:SetText("")
		return
	end
	window.who:Show()
	window.who:SetValue(S.viewing)
	local live = bankOpen and S.viewing == PlayerName()
	window.updated:SetText(live and "bank open now" or ("updated " .. Ago(snap.time)))
end

-- Draws the viewed character's copy: a heading per tab, its slots in rows of COLS, empty slots too.
local function Render()
	if not window then return end
	local snap = S.viewing and SnapshotOf(S.viewing)
	if not snap then
		local others = Characters()
		S.viewing = others[1]
		snap = S.viewing and SnapshotOf(S.viewing)
	end
	UpdateHeader(snap)
	window.empty:SetShown(snap == nil)
	window.toolbar:SetShown(snap ~= nil)
	local width = WIDTH - PAD * 2 - BAR - 4
	local used, y, index = 0, 0, 0
	for groupIndex, group in ipairs(Groups(snap)) do
		local head = heads[groupIndex] or NewHead()
		heads[groupIndex] = head
		head:ClearAllPoints()
		head:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
		head:SetWidth(width)
		head.title:SetText(group.label)
		head.detail:SetText(group.detail or "")
		local filled = 0
		for slot = 1, group.tab.size or 0 do
			if group.tab.items and group.tab.items[slot] then filled = filled + 1 end
		end
		head.used:SetText(("%d/%d"):format(filled, group.tab.size or 0))
		head:Show()
		used = groupIndex
		y = y + GROUP_HEAD
		local size = group.tab.size or 0
		for slot = 1, size do
			index = index + 1
			local button = buttons[index] or NewButton()
			buttons[index] = button
			local column, row = (slot - 1) % COLS, math.floor((slot - 1) / COLS)
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", content, "TOPLEFT", column * (BTN + GAP), -(y + row * (BTN + ROW_GAP)))
			PaintButton(button, group.tab.items and group.tab.items[slot] or nil)
			button.viewing = S.viewing
			button:Show()
		end
		y = y + math.ceil(size / COLS) * (BTN + ROW_GAP) - ROW_GAP + GROUP_GAP
	end
	for i = used + 1, #heads do heads[i]:Hide() end
	for i = index + 1, #buttons do
		buttons[i]:Hide()
		buttons[i].item = nil
	end
	content:SetHeight(math.max(1, y))
	S.maxScroll = math.max(0, y - (viewport:GetHeight() or 0))
	SetScroll(S.scroll)
	ApplySearch()
end

local function SetQuery(text)
	text = type(text) == "string" and text or ""
	window.searchHint:SetShown(text == "")
	window.clear:SetShown(text ~= "")
	S.query = strtrim(text):lower()
	ApplySearch()
end

local function ClearSearch()
	searchBox:SetText("")
	SetQuery("")
end

local function Select(name)
	if not SnapshotOf(name) then return end
	S.viewing = name
	S.scroll = 0
	Render()
end

-- Where the window is: its panel slot beside Blizzard's open panels (0.97.8, UI/PanelSlots.lua) until it is dragged,
-- then its saved place (a record); the middle of the screen when neither can be had. dy for the open and close motion.
local function Saved()
	local saved = db and db.window
	return type(saved) == "table" and type(saved.left) == "number" and type(saved.top) == "number"
end

local function Place(dy)
	local saved = db and db.window
	local x, y = ns.PanelSlots.Point(window)
	window:ClearAllPoints()
	if x then
		window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y + dy)
	elseif Saved() then
		window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", saved.left, saved.top + dy)
	else
		window:SetPoint("CENTER", UIParent, "CENTER", 0, dy)
	end
end

local function SaveWindow()
	local left, top = window:GetLeft(), window:GetTop()
	if not (db and left and top) then return end
	db.window = { left = left, top = top - UIParent:GetHeight() }
end

local function Close()
	if not (window and window:IsShown()) then return end
	searchBox:ClearFocus()
	if NoMotion() then
		window:Hide()
		return
	end
	S.closing = true
	Motion.Run(window, "show", 0.15, 0, function(p)
		window:SetAlpha(1 - p)
		Place(-6 * p)
	end, function()
		S.closing = false
		window:Hide()
	end, function(t) return t * t end) -- ease-in: leaving, a little faster than it came
end

-- Esc in the search: the search first, then the window.
local function Escape()
	if searchBox:GetText() ~= "" or S.query ~= "" then ClearSearch() else Close() end
end

-- The first-run introduction (UI/Hook.lua, own-window skin: the bank view is one of SpookieUI's own windows).
local function HookDef()
	if not window then return nil end
	local _, classFile = UnitClass("player")
	return {
		key = "bankView", skin = "own", title = "Bank view", iconAtlas = "Banker", icon = "Interface\\Minimap\\Tracking\\Banker",
		what = "Your bank as it was at your last banker visit, for each character on this realm.",
		steps = {
			{ atlas = "Banker", icon = "Interface\\Minimap\\Tracking\\Banker", a = "Visit a banker", b = "the copy saves itself" },
			{ icon = "Interface\\Icons\\INV_Misc_Bag_10", a = "Open it anywhere", b = "the button in your bags" },
			{ icon = classFile and ("Interface\\Icons\\ClassIcon_" .. classFile:sub(1, 1) .. classFile:sub(2):lower()) or "Interface\\Icons\\INV_Misc_Bag_10", a = "Pick a character", b = "your alts' banks too" },
		},
		why = "Item tooltips say how many your bank holds, so you know before you travel back.",
		button = "Got it",
		tips = {
			{ text = "Switch to another character's bank here.", target = function() return window.who end, side = "bottom" },
			{ text = "Search dims every slot that does not match.", target = function() return window.toolbar end, side = "bottom", button = "Got it" },
		},
		dims = ns.Hook.Frames(window.toolbar, viewport, window.empty, window.footer),
	}
end

local function BuildHeader()
	local header = CreateFrame("Frame", nil, window)
	header:SetPoint("TOPLEFT")
	header:SetPoint("TOPRIGHT")
	header:SetHeight(HEADER)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	local line = Style.Solid(header, "BORDER", "hair")
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	header:SetScript("OnDragStart", function() window:StartMoving() end)
	header:SetScript("OnDragStop", function()
		window:StopMovingOrSizing()
		SaveWindow()
	end)

	local title = Style.Text(header, 14, "text")
	title:SetPoint("LEFT", 12, 0)
	title:SetText("Bank")

	-- "Bank  [Spookie v]  updated 2 h ago": the character is the switcher (the chat text window's "From [tab]").
	local who = Widgets.Dropdown(header, { width = 120, choices = CharacterChoices, onChange = Guard(Select) })
	who:SetPoint("LEFT", title, "RIGHT", 12, 0)
	window.who = who

	window.updated = Style.Text(header, 11, "muted")
	window.updated:SetPoint("LEFT", who, "RIGHT", 10, 0)

	local close = CreateFrame("Button", nil, header)
	close:SetSize(22, 22)
	close:SetPoint("RIGHT", -6, 0)
	close.text = Style.Text(close, 16, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", Guard(Close))
	-- The "?" left of the close button: the introduction again.
	window.help = ns.Hook.HelpButton(window, "bankView", HookDef, "own")
	window.help:SetFrameLevel(header:GetFrameLevel() + 2)
	window.help:SetPoint("RIGHT", close, "LEFT", -6, 0)
end

local function BuildToolbar()
	local toolbar = CreateFrame("Frame", nil, window)
	toolbar:SetPoint("TOPLEFT", 0, -HEADER)
	toolbar:SetPoint("TOPRIGHT", 0, -HEADER)
	toolbar:SetHeight(TOOLBAR)
	window.toolbar = toolbar

	local field = CreateFrame("Frame", nil, toolbar)
	field:SetSize(200, 22)
	field:SetPoint("LEFT", PAD, 0)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	local border = Style.Border(field, "line")
	local box = CreateFrame("EditBox", nil, field)
	box:SetAllPoints()
	box:SetAutoFocus(false)
	box:SetTextInsets(7, 22, 0, 0)
	box:SetMaxLetters(60)
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	local function Paint() border:SetColor(box:HasFocus() and "accent" or (field.over and "lineHi" or "line")) end
	box:SetScript("OnEnter", function() field.over = true Paint() end)
	box:SetScript("OnLeave", function() field.over = false Paint() end)
	box:SetScript("OnEditFocusGained", Paint)
	box:SetScript("OnEditFocusLost", Paint)
	box:SetScript("OnTextChanged", Guard(function(self) SetQuery(self:GetText()) end))
	box:SetScript("OnEscapePressed", Guard(Escape))
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	searchBox = box

	window.searchHint = Style.Text(field, 12, "muted")
	window.searchHint:SetPoint("LEFT", 7, 0)
	window.searchHint:SetText("Search")

	local clear = CreateFrame("Button", nil, field)
	clear:SetSize(18, 20)
	clear:SetPoint("RIGHT", -2, 0)
	clear:SetFrameLevel(box:GetFrameLevel() + 2)
	clear.text = Style.Text(clear, 12, "muted")
	clear.text:SetPoint("CENTER", 0, 1)
	clear.text:SetText("x")
	clear:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	clear:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	clear:SetScript("OnClick", Guard(ClearSearch))
	clear:Hide()
	window.clear = clear

	window.count = Style.Text(toolbar, 11, "muted")
	window.count:SetPoint("RIGHT", -PAD, 0)
end

local function BuildGrid()
	viewport = CreateFrame("ScrollFrame", nil, window)
	viewport:SetPoint("TOPLEFT", PAD, -(HEADER + TOOLBAR))
	viewport:SetPoint("BOTTOMRIGHT", -(PAD + BAR + 4), FOOTER + 6)
	viewport:EnableMouseWheel(true)
	content = CreateFrame("Frame", nil, viewport)
	content:SetSize(WIDTH - PAD * 2 - BAR - 4, 1)
	viewport:SetScrollChild(content)
	viewport:SetScript("OnMouseWheel", Guard(function(_, delta) SetScroll(S.scroll - delta * SCROLL_STEP) end))

	-- A thin bar: where the view is in the list (the wheel scrolls; a click on the bar jumps there).
	track = CreateFrame("Button", nil, window)
	track:SetWidth(BAR)
	track:SetPoint("TOPRIGHT", -PAD, -(HEADER + TOOLBAR))
	track:SetPoint("BOTTOMRIGHT", -PAD, FOOTER + 6)
	Style.Solid(track, "BACKGROUND", "field"):SetAllPoints()
	thumb = Style.Solid(track, "ARTWORK", "line")
	thumb:SetWidth(BAR)
	track:SetScript("OnClick", Guard(function(self)
		local top, height = self:GetTop(), self:GetHeight()
		local _, cursorY = GetCursorPosition()
		local scale = self:GetEffectiveScale()
		if not (top and height and height > 0 and scale) then return end
		SetScroll(S.maxScroll * math.max(0, math.min(1, (top - cursorY / scale) / height)))
	end))
	track:Hide()

	window.empty = Style.Text(window, 12, "muted")
	window.empty:SetPoint("CENTER", 0, -(HEADER / 2))
	window.empty:SetText(EMPTY_TEXT)
	window.empty:Hide()

	local footer = CreateFrame("Frame", nil, window)
	window.footer = footer
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	local rule = Style.Solid(footer, "BORDER", "hair")
	rule:SetPoint("TOPLEFT")
	rule:SetPoint("TOPRIGHT")
	rule:SetHeight(1)
	local hint = Style.Text(footer, 11, "muted")
	hint:SetPoint("LEFT", PAD, 0)
	hint:SetText("Shift-click an item to link it  ·  Saved each time you visit a banker")
end

local function Build()
	window = CreateFrame("Frame", "SpookieUIBankView", UIParent)
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("CENTER")
	window:SetFrameStrata("DIALOG")
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:SetDontSavePosition(true) -- its place is our record (window), not the client's layout cache
	window:Hide()
	tinsert(UISpecialFrames, "SpookieUIBankView") -- Esc with no box focused closes it, as the chat text window does
	Style.Solid(window, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(window, "line")
	BuildHeader()
	BuildToolbar()
	BuildGrid()
	window:SetScript("OnHide", function()
		S.closing = false
		-- 0.97.8: closed by the panel layout (UI/PanelSlots.lua) mid-motion: the motion stops, so it never asks for a
		-- slot for a hidden window.
		Motion.Stop(window, "show")
		searchBox:ClearFocus()
		local owner = GameTooltip:GetOwner()
		if type(owner) == "table" and rawget(owner, "spookieBank") then GameTooltip:Hide() end
	end)
	-- 0.97.8: a panel beside Blizzard's (UI/PanelSlots.lua) until it is dragged (after the OnHide script above: its
	-- hooks would go with a later SetScript).
	ns.PanelSlots.Add(window, {
		key = "bank",
		managed = function() return not Saved() end,
		forget = function()
			if not db then return false end
			db.window = nil
		end,
	})
end

local function Open()
	if not window then Build() end
	S.closing = false
	Motion.Stop(window, "show") -- a close still running must not hide the window it reopened
	window:SetAlpha(1)
	Place(0)
	window:Show()
	-- Opens on this character's copy; with none, Render falls back to another character's on the realm.
	S.viewing = SnapshotOf(PlayerName()) and PlayerName() or nil
	searchBox:SetText("")
	SetQuery("")
	S.scroll = 0
	Render()
	-- The viewport has its size a frame later: the scroll range then.
	C_Timer.After(0, Guard(function() if window:IsShown() then Render() end end))
	ns.Hook.Show(window, HookDef())
	if not NoMotion() then
		Motion.Run(window, "show", 0.2, 0, function(p)
			window:SetAlpha(p)
			Place(-6 * (1 - p))
		end)
	end
end

local function Toggle()
	if not WindowOn(db) then
		ns.Print("the bank view is off (Bars & bags > Bank view).")
		return
	end
	if window and window:IsShown() and not S.closing then Close() else Open() end
end

OnSnapshot = function()
	if window and window:IsShown() and (S.viewing == nil or S.viewing == PlayerName()) then
		S.viewing = PlayerName()
		Render()
	end
end

local GuardedToggle = Guard(Toggle)

-- The key binding (Bindings.xml) and /spookie bank.
function SpookieUI_ToggleBankView()
	GuardedToggle()
end

--------------------------------------------------------------------------------
-- A character's bank count of an item: the tooltip's "Owned" block reads it (Owned.lua, which since wave 6 replaced
-- this file's own "Bank N" line; that line's post-call, dead since, went in 0.88.9)
--------------------------------------------------------------------------------

local function TooltipCount(itemID, name)
	local snap = SnapshotOf(name or PlayerName())
	return Totals(snap)[itemID]
end

--------------------------------------------------------------------------------
-- The button in the bag window: Blizzard's combined bags, or the backpack when the bags open one by one
--------------------------------------------------------------------------------

local BAG_BUTTON = 20 -- the title bar is 20 tall (PortraitFrameFlatBaseTemplate's Bg starts at y -20)
local BANKER_ATLAS = "Banker" -- the minimap's banker icon, seen on Forever's client (rulebook "Pin art")
local BANKER_FILE = "Interface\\Minimap\\Tracking\\Banker" -- the same art as a file, when the atlas is not there
local bagButtons = {} -- [Blizzard bag frame] = our button
local bagHooked = {} -- [Blizzard bag frame] = true once its OnShow is hooked

local function BagButtonOn()
	return WindowOn(db) and db.bagButton ~= false
end

local function SetBankerArt(texture)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(BANKER_ATLAS)
	if type(info) == "table" then
		texture:SetAtlas(BANKER_ATLAS)
		return BANKER_ATLAS
	end
	texture:SetTexture(BANKER_FILE)
	return BANKER_FILE
end

local function BagButtonEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_LEFT")
	GameTooltip:SetText("Bank view", 1, 1, 1)
	GameTooltip:AddLine("What your bank held at your last visit.", 1, 0.82, 0, true)
	GameTooltip:Show()
end

local function BagButtonLeave(button)
	if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

-- Our own buttons, children of the bag frame. On the combined bags: the left of its title bar past the portrait (user,
-- 2026-10-10: the bank button there, not by the close button). The single backpack is too narrow for that beside its
-- centred title: there by the close button (read, never changed), as before. Nothing is set on Blizzard's frames.
local function NewBagButton(bagFrame)
	local button = CreateFrame("Button", nil, bagFrame)
	button:SetSize(BAG_BUTTON, BAG_BUTTON)
	local close = bagFrame.CloseButton
	local leftSide = bagFrame == ContainerFrameCombinedBags
	if type(close) == "table" and close.GetFrameLevel then button:SetFrameLevel(close:GetFrameLevel()) end
	if leftSide then
		-- Right of the backpack portrait, centred on the title bar the way the close button is (report 2026-10-10: at
		-- the frame's top edge it stuck up out of the bar). Placed again on each show: the close button is read, never set.
		local function Place()
			local y = -10
			local closeY
			if type(close) == "table" and type(close.GetCenter) == "function" then closeY = select(2, close:GetCenter()) end
			local top = bagFrame:GetTop()
			if type(closeY) == "number" and type(top) == "number" and not issecretvalue(closeY) and not issecretvalue(top) then y = closeY - top end
			button:ClearAllPoints()
			button:SetPoint("LEFT", bagFrame, "TOPLEFT", 48, y)
		end
		Place()
		bagFrame:HookScript("OnShow", function() pcall(Place) end)
	elseif type(close) == "table" and close.GetFrameLevel then
		button:SetPoint("RIGHT", close, "LEFT", 0, 0)
	else
		button:SetPoint("TOPRIGHT", bagFrame, "TOPRIGHT", -24, 0)
	end
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetAllPoints()
	button.art = SetBankerArt(button.icon)
	-- Blizzard's square highlight, as the cleanup button next to the search box has; a press sinks the art a unit.
	button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	button:SetScript("OnMouseDown", function(self) self.icon:SetPoint("TOPLEFT", 1, -1) self.icon:SetPoint("BOTTOMRIGHT", 1, -1) end)
	button:SetScript("OnMouseUp", function(self) self.icon:ClearAllPoints() self.icon:SetAllPoints() end)
	button:SetScript("OnEnter", Guard(BagButtonEnter))
	button:SetScript("OnLeave", Guard(BagButtonLeave))
	button:SetScript("OnClick", function() GuardedToggle() end)
	-- (Its bag cleanup neighbour went in 0.93: Blizzard's own BagItemAutoSortButton takes clicks again - user 2026-10-17,
	-- reports on build 70450; workarounds audit 2026-10-18.)
	return button
end

-- Created the first time the bag frame shows (and only while the option is on); shown or hidden by the option after.
local function EnsureBagButton(bagFrame)
	local button = bagButtons[bagFrame]
	if not button then
		if not BagButtonOn() then return end
		button = NewBagButton(bagFrame)
		bagButtons[bagFrame] = button
	end
	button:SetShown(BagButtonOn())
end

local function BagFrames()
	return { ContainerFrameCombinedBags, ContainerFrame1 }
end

local function HookBagFrames()
	for _, bagFrame in ipairs(BagFrames()) do
		if type(bagFrame) == "table" and bagFrame.HookScript and not bagHooked[bagFrame] then
			bagHooked[bagFrame] = true
			bagFrame:HookScript("OnShow", Guard(EnsureBagButton))
		end
		if bagHooked[bagFrame] and (bagButtons[bagFrame] or bagFrame:IsShown()) then EnsureBagButton(bagFrame) end
	end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local function IsBankBag(bag)
	if issecretvalue(bag) or type(bag) ~= "number" then return false end
	return (bag >= FIRST_BANK_BAG and bag <= LAST_BANK_BAG) or bag < -1 -- -2/-3: the bank's own bag slots
end

local events = CreateFrame("Frame")

-- Bag and bank slot events matter only while the bank is open: registered on BANKFRAME_OPENED, gone on CLOSED (they
-- fire on every loot and sale otherwise; Naowh study 2026-10-06, finding 8).
local BANK_EVENTS = { "PLAYERBANKSLOTS_CHANGED", "BAG_UPDATE", "BANK_TABS_CHANGED", "BAG_CONTAINER_UPDATE",
	"PLAYER_ACCOUNT_BANK_TAB_SLOTS_CHANGED" }
local function BankEvents(on)
	for _, event in ipairs(BANK_EVENTS) do
		if not on then
			events:UnregisterEvent(event)
		elseif not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
			events:RegisterEvent(event)
		end
	end
end

-- Who last wrote the bank panel's bank type, read once as the bank opens (report 20261220-022156: right-click on bag
-- items was blocked for the rest of the session because that field was ours, cause unknown). Kept only when it is
-- not the game's own: db.bankTaint, the last 9, for the next report.
local function WatchTaint(when)
	local panel = BankFrame and BankFrame.BankPanel
	if not (panel and issecurevariable and db) then return end
	local secure, by = issecurevariable(panel, "bankType")
	if secure then return end
	local list = type(db.bankTaint) == "table" and db.bankTaint or {}
	db.bankTaint = list
	list[#list + 1] = { at = time(), when = when, by = tostring(by), combat = InCombatLockdown() and true or false,
		stack = when == "open" and debugstack and debugstack(2, 12, 0) or nil }
	while #list > 9 do table.remove(list, 1) end
end

-- 0.99.607: the block itself, undone. Blizzard's use of a bag item reads that field with the bank closed too
-- (ContainerFrame.lua: UseContainerItem(..., BankFrame:GetActiveBankType())), and a value an addon wrote makes the game
-- refuse the use (report 20261220-022156, again 2026-12-23) until a /reload. With the bank closed the field says nothing:
-- the bank sets it anew each time it opens (BankFrameBaseMixin:OnShow). So it is taken away while closed. A key an addon
-- set to nil stays marked until Lua rebuilds the table, so harmless empty keys are added until it has, then the game's
-- own word on it (issecurevariable) is read. true when the field is clean.
local function CleanBankType()
	local panel = BankFrame and BankFrame.BankPanel
	if not (panel and issecurevariable) or BankFrame:IsShown() or InCombatLockdown() then return false end
	if issecurevariable(panel, "bankType") then return true end
	WatchTaint("closed")
	panel.bankType = nil
	for i = 1, 4096 do
		if issecurevariable(panel, "bankType") then break end
		if rawget(panel, -i) == nil then panel[-i] = nil end
	end
	local clean = issecurevariable(panel, "bankType") and true or false
	local list = db and db.bankTaint
	if type(list) == "table" and list[#list] then list[#list].cleaned = clean end
	return clean
end

events:SetScript("OnEvent", Guard(function(_, event, arg1)
	if event == "BANKFRAME_OPENED" then
		WatchTaint("open")
		C_Timer.After(1, Guard(function() WatchTaint("after") end))
		bankOpen = true
		BankEvents(true)
		Snapshot(false)
		Queue() -- the tabs Blizzard buys or fills as its frame shows
	elseif event == "BANKFRAME_CLOSED" then
		if bankOpen then Snapshot(true) end
		bankOpen = false
		C_Timer.After(1, Guard(CleanBankType)) -- the bank's window has gone by then
		BankEvents(false)
		if window and window:IsShown() then Render() end
	elseif event == "PLAYER_REGEN_DISABLED" then
		if searchBox then searchBox:ClearFocus() end -- the movement keys reach the character
	elseif bankOpen then
		if event ~= "BAG_UPDATE" or IsBankBag(arg1) then Queue() end
	end
end))

local EVENTS = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_REGEN_DISABLED" }

local function Refresh(settings)
	db = settings
	db.bindingDone = nil -- 0.48.1's "Shift+B was tried" mark: no key is set any more
	-- Wave 6: the "Bank count in item tooltips" switch grew into Item counts (Owned.lua); off stays off, once.
	if db.tooltipCount ~= nil then
		if db.tooltipCount == false then db.ownedCounts = "off" end
		-- On before (a neutral install gets "off" for the new row): at least this character's counts, as it had.
		if db.tooltipCount == true and db.ownedCounts == "off" then db.ownedCounts = "this" end
		db.tooltipCount = nil
	end
	if ns.Owned then Guard(ns.Owned.Refresh)(db) end
	if ns.ItemSpells then Guard(ns.ItemSpells.Refresh)(db) end -- Unlock and read with a right-click (ItemSpells.lua)
	events:UnregisterAllEvents()
	MigrateSnapshots()
	-- The bag frames are hooked only once the window is on (options audit 2026-10-18: HookScript at login with it off);
	-- the buttons already made hide with it.
	if WindowOn(db) then HookBagFrames() else for _, button in pairs(bagButtons) do button:Hide() end end
	if not WindowOn(db) and window and window:IsShown() then window:Hide() end
	if not Records(db) then
		bankOpen = false
		return
	end
	C_Timer.After(2, Guard(CleanBankType)) -- a field marked before or at the login
	for _, event in ipairs(EVENTS) do
		-- (combat clears the window's search focus: with the window only)
		if (event ~= "PLAYER_REGEN_DISABLED" or WindowOn(db)) and (not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event)) then
			events:RegisterEvent(event)
		end
	end
	if bankOpen then BankEvents(true) end
	if window and window:IsShown() then Render() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Bank view",
	-- Off for a fresh install since 0.88.8 (the setup's Off is every feature off; on there from 2026-10-04 to 0.88.7).
	-- No module switch since 0.88.9: the window (bankWindow) and Item counts (ownedCounts) each have their own.
	defaults = {
		bankWindow = true, -- the window, its bag button and its key binding
		bagButton = true,
		snapshots = {}, -- realm -> name -> { time, class, tabs }
		-- Wave 6 (docs/mockups/wave6.html section 4, Owned.lua): item counts across characters in item tooltips.
		ownedCounts = "all", -- "all" / "this" / "off"
		ownedBags = true, ownedBank = true, ownedMail = true, ownedWorn = true,
		itemSpells = true, -- 0.99.554: Comprehension and Pick Lock on a right-click in the bags (Modules/QoL/ItemSpells.lua)
	},
	neutral = { bankWindow = false, ownedCounts = "off", itemSpells = false },
	-- (a new row: on under Quality of life too, whose frozen preset would give it Off's value - the 2026-12-09 rule)
	qolDefaults = { itemSpells = true },
	OnEnable = function(settings)
		-- The Characters rows: one per character known as the session begins (the page is built later).
		if ns.Owned then Guard(ns.Owned.FillRows)(ns.modules[MODULE_ID].page.characters) end
		Refresh(settings)
	end,
	Refresh = Refresh,
})

-- 0.88.9 (plan 2026-10-12 Task 16): the module's switch retires. The window takes it over (bankWindow); Item counts
-- no longer need it, so counts that showed nothing while it was off go off. The counts' defaults did not change in any
-- base (Spookie's and Quality of life's "all", Off's "off").
ns.Migrations.Split({ id = "bankWindowSplit", ver = "0.88.9", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	new = { bankWindow = { on = true, off = false } }, gated = { ownedCounts = "off" },
	oldDefaults = { spookie = { ownedCounts = "all" }, neutral = { ownedCounts = "off" }, qol = { ownedCounts = "all" } } })

-- 0.88.8: a fresh install's (the setup's Off) switch went from on to off. A difference from it written before (a profile
-- string, a package, the preset's Quality of life) that leaves the switch out still means on. The history names the
-- window's key: it runs after the splits, so the retired "enabled" would come back as a key this version does not know.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "bankWindow", true)
-- The switch itself too (Task 37): a difference that leaves it out goes through the split with the value it meant
-- when it was written (Migrations MasterAt); the history never brings the retired key back.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)

local characterRows = {} -- filled at login (Owned.FillRows): one Forget row per character

ns.modules[MODULE_ID].page = {
	characters = characterRows,
	footer = "Counts come from each character's last login, bank and mailbox visit",
	-- Bags and tooltips > Bags (this module is its tab's source): a stand-in backpack with the bag marks
	-- (Modules/Character/GearOptions.lua, plan 2026-10-19 Task 12); drawn without Test mode since 0.97.9.
	preview = ns.GearStandIns and ns.GearStandIns.BagsPreview,
	titleButtons = { { label = "Open", onClick = function() GuardedToggle() end, enabledIf = WindowOn } },
	sections = {
		{ title = "Bank view", search = "bank banker bags button offline items alts", options = {
			{ key = "bankWindow", label = "Bank view", type = "check", tip = "Your bank as it was at your last banker visit, for each character on this realm, in a window you open anywhere." },
			{ key = "bagButton", label = "Button in the bags", type = "check", dependsOn = "bankWindow", tip = "A small bank button in the bag window's title bar opens the bank view. Open at the top of this page does too, and so does a key you bind in Key Bindings, AddOns." },
		} },
		{ title = "Item counts", side = true, search = "tooltip owned count alts characters bank mail worn bags", rows = {
			{ "ownedCounts" }, { label = "From", "ownedBags", "ownedBank" }, { label = "", "ownedMail", "ownedWorn" },
		}, options = {
			{ key = "ownedCounts", label = "Counts", type = "choice",
				choices = { { value = "all", label = "All" }, { value = "this", label = "This character" }, { value = "off", label = "Off" } },
				tip = "Item tooltips: \"Owned\" with the total, then one line per character - where the items are. This character: yours only." },
			{ key = "ownedBags", label = "Bags", type = "check", dependsOn = "ownedCounts", dependsOff = "off", enabledIf = CountsOn },
			{ key = "ownedBank", label = "Bank", type = "check", dependsOn = "ownedCounts", dependsOff = "off", enabledIf = CountsOn, tip = "From the bank view's copy of each visit." },
			{ key = "ownedMail", label = "Mail", type = "check", dependsOn = "ownedCounts", dependsOff = "off", enabledIf = CountsOn, tip = "Attachments, as the mailbox showed them at the last visit." },
			{ key = "ownedWorn", label = "Worn", type = "check", dependsOn = "ownedCounts", dependsOff = "off", enabledIf = CountsOn },
		} },
		{ title = "Characters", meta = function() return ns.RealmName() end, metaColor = "muted", options = characterRows },
		{ title = "Right-click spells", search = "comprehension scroll pick lock lockpick lockbox rogue mage right-click cursor", options = {
			{ key = "itemSpells", label = "Unlock and read with a right-click", type = "check",
				tip = "A mage pointing at a scroll that needs Comprehension, or a rogue at a locked box, gets the game's pointer for it. A right-click casts Comprehension or Pick Lock on that item. Not in combat." },
		} },
	},
}

ns.BankView = {
	Toggle = GuardedToggle,
	Open = Open,
	Close = Close,
	Escape = function() Escape() end,
	IsShown = function() return window ~= nil and window:IsShown() end,
	Select = Select,
	Search = function(text) searchBox:SetText(text) SetQuery(text) end,
	Migrate = MigrateSnapshots,
	BagButton = function(bagFrame) return bagButtons[bagFrame] end,
	Choices = function() return CharacterChoices() end,
	TooltipCount = TooltipCount,
	Snapshot = function(name) return SnapshotOf(name or PlayerName()) end,
	-- For docs/harness/run.lua: what the window shows.
	State = function()
		local out = { buttons = {}, heads = {} }
		if not window then return out end
		out.empty = window.empty:IsShown() and window.empty:GetText() or nil
		out.viewing = S.viewing
		out.whoText = window.who.text:GetText()
		out.whoColor = window.who.textColor
		out.updated = window.updated:GetText()
		out.count = window.count:GetText()
		for _, button in ipairs(buttons) do
			if button:IsShown() then out.buttons[#out.buttons + 1] = { item = button.item, alpha = button:GetAlpha() } end
		end
		for _, head in ipairs(heads) do
			if head:IsShown() then out.heads[#out.heads + 1] = head.title:GetText() end
		end
		return out
	end,
}
