-- Training: the page inside Blizzard's spellbook. Based on What's Training's Forever/SpellBook.lua (fusionpit, MIT,
-- LICENSES/WhatsTraining.txt); the data is theirs (Vendor/WhatsTraining), the page is ours (Page.lua).
-- What differs from theirs:
--   * two tabs of our own right of Blizzard's category tabs - Training (a sealed scroll) and Weapon skills (a plain
--     sword) - in place of their "?" tab and the bookmark banner that switched between the two
--   * nothing Blizzard owns is shown, hidden or enabled in combat: a tab asked for in combat opens when it ends
--   * the header names the nearest trainer (or weapon master) with a pin: a click points SpookieUI's arrow there
--   * built only while Guide > Training is on; switched off, both tabs go and Blizzard's page comes back

local _, ns = ...
local wt = ns.WT
local Page = ns.TrainingPage
local Guard = ns.Guard("training")

local Tab = {}
ns.TrainingTab = Tab

local INK = Page.INK.ink
local TABS = {
	{ key = "spells", icon = "Interface\\Icons\\INV_Scroll_03", tip = "Training" },
	{ key = "weapons", icon = "Interface\\Icons\\INV_Sword_27", tip = "Weapon skills" },
}

local book, mainFrame, buttons
local current -- "spells", "weapons" or nil (Blizzard's own page)
local blizzardTabAtOpen -- Blizzard's own active tab when ours was shown (read with book:GetTab, never written)
local wanted -- asked for in combat: a key, false for Blizzard's page, nil for nothing waiting
local enabled = false
-- The search box's width: Blizzard's own (read after its ResizeSearchBox, never called by us - 0.80.0 taint audit: a
-- Blizzard mixin method run from addon code writes its fields tainted), or ours while our tabs show.
local theirSearchWidth
local ourSearchWidth -- the width we set last (nil while Blizzard's stands), so its OnSizeChanged can tell them apart
-- A fit skipped in combat waits for its end (2026-11-05 launch: Blizzard's ResizeSearchBox ran in a fight - new spell
-- data rebuilds its tabs - and left its own 240 under our two tabs until the next resize).
local fitPending = false
-- Our two tabs, hidden while a fit waits for the fight's end and Blizzard's search box reaches under them (2026-11-17
-- report "bugged.. overlapping": the spellbook opened in a fight showed "Weapon skills" over the search box). Only our
-- own buttons are hidden; nothing of Blizzard's is touched in combat.
local tabsHiddenForFit = false
-- The list under the search box (its suggestions and answers) hangs from the box's width, 20 in from its left and 3 from
-- its right (Blizzard_SpellBookFrame.xml): beside our tabs that left "Missi..." and "Assist..." (report
-- 20261215-045820). It is widened to the tabs on the left and under the settings arrow on the right, out of combat only.
local LIST_ROOM = 162 -- "Missing from action bar" with its icon
local listWide = false
local function FitList(box, width)
	local list = book.SearchPreviewContainer
	if not list then return end
	local wide = width ~= nil and width - 23 < LIST_ROOM
	if wide == listWide then return end
	listWide = wide
	list:SetPoint("TOPLEFT", box, "BOTTOMLEFT", wide and -10 or 20, 4)
	list:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", wide and 26 or -3, 4)
end
local function FitSearchBox()
	if not book then return end
	if InCombatLockdown() then
		fitPending = true
		if Tab.WaitCombat then Tab.WaitCombat() end
		local box = book.SearchBox
		local tabRight, boxLeft = buttons and buttons.weapons:GetRight(), box and box:GetLeft()
		if enabled and buttons and current == nil and box and box:IsShown() and tabRight and boxLeft and boxLeft < tabRight then
			for _, button in pairs(buttons) do button:Hide() end
			tabsHiddenForFit = true
		end
		return
	end
	fitPending = false
	if tabsHiddenForFit then
		tabsHiddenForFit = false
		if buttons then for _, button in pairs(buttons) do button:SetShown(enabled) end end
	end
	local box = book.SearchBox
	if not box then return end
	if enabled and buttons then
		local left, right = buttons.weapons:GetRight(), box:GetRight()
		if left and right then
			ourSearchWidth = math.max(1, math.min(300, right - left - 10))
			box:SetWidth(ourSearchWidth)
			FitList(box, ourSearchWidth)
		end
	elseif theirSearchWidth then
		ourSearchWidth = nil
		box:SetWidth(theirSearchWidth)
		FitList(box, nil)
	end
end

local function hideTooltip(self)
	if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end

-- The Training module's saved table: Learn now order and "show hidden spells".
Page.GetSettings = function() return ns.GetDB("training") end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- The room the trainer line has between the page title and the page's right edge, or nil before the page is laid out.
-- Build 70755's narrower spellbook (574) put "Weapon master  Hanashi, Orgrimmar" over "Weapon skills".
local TITLE_GAP, PIN_W = 16, 26
local function TrainerRoom(line)
	local frame = line:GetParent()
	local title = frame and frame.title
	local right, titleLeft = frame and frame:GetRight(), title and title:GetLeft()
	if not (right and titleLeft) then return nil end
	return (right - 24) - (titleLeft + title:GetStringWidth()) - TITLE_GAP - PIN_W
end

-- "Trainer  Ormak Grimshot, Orgrimmar" and the pin; the name turns ink-hi under the pointer. Too long for the room
-- beside the title: without the "Trainer" / "Weapon master" label, then cut with "..." (the tooltip has it all).
local function PaintTrainerLine(line, hover)
	local place = line.place
	local city = Page.PlaceCity(place)
	local rest = Page.Paint(hover and "hi" or "ink", place.title) .. (city and Page.Paint("muted", ", " .. city) or "")
	local room = TrainerRoom(line)
	line.text:SetWidth(0)
	line.text:SetText(Page.Paint("muted", line.label) .. "  " .. rest)
	if room and line.text:GetStringWidth() > room then
		line.text:SetText(rest)
		if line.text:GetStringWidth() > room then
			line.text:SetWordWrap(false)
			line.text:SetWidth(math.max(40, room))
		end
	end
	local width = line.text:GetWidth()
	line:SetWidth((width > 0 and math.min(width, line.text:GetStringWidth()) or line.text:GetStringWidth()) + PIN_W)
	line.pin:SetAtlas(Page.Tracked(place) and "Waypoint-MapPin-Tracked" or "Waypoint-MapPin-Untracked")
end

local function UpdateTrainerLine(frame)
	local line, place = frame.trainerLine, Page.header
	line.place = place
	if not place then line:Hide() return end
	line.label = current == "weapons" and "Weapon master" or "Trainer"
	PaintTrainerLine(line, line:IsMouseOver())
	line:Show()
	-- not laid out yet (the book's first show): painted again once it is, so the line fits beside the title
	if not TrainerRoom(line) then
		C_Timer.After(0, Guard(function() if line:IsShown() and line.place then PaintTrainerLine(line, line:IsMouseOver()) end end))
	end
end

local function SetTitle(page, text)
	page.title:SetText(text)
	page.titleBackplate:SetWidth(math.min(page.header:GetWidth() + 85, math.max(416, page.title:GetStringWidth() * 2.5)))
end

local RefreshBody
local refreshing = false
local function Refresh(frame)
	if refreshing then return end
	refreshing = true
	local ok, err = pcall(RefreshBody, frame)
	refreshing = false
	if not ok then error(err, 0) end
end

function RefreshBody(frame)
	local rightPage = frame.rightPage
	local title = current == "weapons" and "Weapon skills" or "Training"
	SetTitle(frame, title)
	SetTitle(rightPage, title)
	local count = Page.Build(current == "weapons" and "weapons" or "spells")
	UpdateTrainerLine(frame)
	Page.UpdateFooter(frame)
	-- Expanded book: the model runs across both pages, two page-high halves at a time.
	local dual = frame.expanded
	rightPage:SetShown(dual)
	if not dual then
		Page.Draw(frame, 1, count, false)
		return
	end
	local starts = Page.Paginate(Page.Height(frame))
	local controls = frame.pagingControls
	controls:SetMaxPages(math.max(1, math.ceil(#starts / 2)))
	local page = controls:GetCurrentPage()
	local left, right, after = starts[page * 2 - 1], starts[page * 2], starts[page * 2 + 1]
	Page.Draw(frame, left, right and right - 1 or count, true)
	Page.Draw(rightPage, right, after and after - 1 or count, true)
end

-- Blizzard's category tabs look unselected while ours is; their own state is not touched (see ShowTab).
local function ShowBlizzardTabsSelected(show)
	for _, tab in ipairs(book.CategoryTabSystem.tabs) do
		local active = show and tab:IsSelected()
		tab.SquareBackground:SetShown(not active)
		tab.SquareBackgroundActive:SetShown(active)
		tab.SquareBackgroundActiveGlow:SetShown(active)
		tab:SetEnabled(not active and not tab:IsForceDisabled())
	end
end

-- The first-run introduction of the Training page (UI/Hook.lua, Blizzard's look: the page is in Blizzard's spellbook).
-- Its button takes the first step: the arrow to the trainer the header names.
local function TrainerPlace()
	local line = mainFrame and mainFrame.trainerLine
	return line and line:IsShown() and line.place or nil
end

local function HookDef()
	if not mainFrame then return nil end
	local _, classFile = UnitClass("player")
	local hasPlace = TrainerPlace() ~= nil
	return {
		key = "trainingTab", title = "Training", icon = TABS[1].icon,
		what = "What your class trainer has for you and what it costs, before you go.",
		steps = {
			{ icon = TABS[1].icon, a = "See what is new", b = "Learn now, with costs" },
			{ icon = ns.Style.MEDIA .. "Arrow.png", a = "Click the trainer", b = "the arrow points there" },
			{ icon = classFile and ("Interface\\Icons\\ClassIcon_" .. classFile:sub(1, 1) .. classFile:sub(2):lower()) or TABS[1].icon, a = "Train", b = "at your class trainer" },
		},
		why = "A line marks where your gold runs out; Later shows what each level brings.",
		button = hasPlace and "Arrow to my trainer" or "Got it", buttonWidth = hasPlace and 160 or 120,
		onButton = function()
			local place = TrainerPlace()
			if place then Page.PointAt(place) end
		end,
		tips = {
			{ text = "The nearest trainer of yours; click it any time for the arrow.", target = function() return TrainerPlace() and mainFrame.trainerLine end, side = "bottom" },
			{ text = "Weapon skills lists the weapon masters, nearest city first.", target = function() return buttons and buttons.weapons end, side = "top", button = "Got it" },
		},
		dims = { mainFrame.scrollFrame, mainFrame.rightPage },
		-- Blocked as far as it is dimmed: both pages when the book is open wide, the left one when it is not.
		block = mainFrame, blockTo = mainFrame.rightPage:IsShown() and mainFrame.rightPage or mainFrame,
	}
end

-- key: "spells", "weapons" or nil for Blizzard's page. Out of combat only (RequestTab sees to that).
local function ShowTab(key)
	if key and not enabled then key = nil end
	local switched = key ~= current
	current = key
	if key then blizzardTabAtOpen = book:GetTab() end
	local expanded = not book.isMinimized
	if mainFrame.expanded ~= expanded or switched then
		mainFrame.expanded = expanded
		mainFrame.scrollFrame:SetVerticalScroll(0)
		mainFrame.rightPage.scrollFrame:SetVerticalScroll(0)
		mainFrame.pagingControls:SetCurrentPage(1)
	end
	mainFrame:SetShown(key ~= nil)
	book.PagedSpellsFrame:SetShown(key == nil)
	book.SearchBox:SetShown(key == nil)
	book.SettingsDropdown:SetShown(key == nil)
	book.SearchPreviewContainer:Hide()
	for tabKey, button in pairs(buttons) do button:SetTabSelected(tabKey == key) end
	-- SetTabVisuallySelected would write isSelected, which Blizzard reads when reusing tabs in SetSquareMode;
	-- the textures are switched directly so that state stays untainted for combat (as What's Training does).
	ShowBlizzardTabsSelected(key == nil)
	if key then wt.RefreshUI() end
	if key and mainFrame:IsVisible() then ns.Hook.Show(mainFrame, HookDef()) end
end

-- clicked: the player's own tab click. Blizzard's hooks re-ask for the open tab on every spell update, in combat
-- too: those never print, and never replace a choice the player made in combat (review 2026-09-28).
local function RequestTab(key, clicked)
	if not book then return end
	if InCombatLockdown() then
		if clicked or wanted == nil then wanted = key or false end
		if clicked and key then ns.Print("the Training page opens when combat ends.") end
		Tab.WaitCombat()
		return
	end
	wanted = nil
	ShowTab(key)
end

-- The book's events that end in its UpdateAllSpellData (SpellBookFrameMixin:OnEvent, HandleSpellsChanged).
local SPELL_DATA_EVENTS = {
	SPELLS_CHANGED = true, TRANSMOG_OUTFITS_CHANGED = true, PLAYER_SPECIALIZATION_CHANGED = true, LEARNED_SPELL_IN_SKILL_LINE = true,
}

-- Blizzard's category tab buttons come from a pool (CreateCategoryMixins re-acquires them): each one is hooked once,
-- its click after Blizzard's own OnClick (TabSystemButtonMixin:OnClick -> CategoryTabSystem:SetTab).
local hookedTabs = setmetatable({}, { __mode = "k" })
local function HookBlizzardTabs()
	local tabs = book and book.CategoryTabSystem and book.CategoryTabSystem.tabs
	if type(tabs) ~= "table" then return end
	for _, tab in ipairs(tabs) do
		if not hookedTabs[tab] and tab.HookScript then
			hookedTabs[tab] = true
			tab:HookScript("OnClick", function() if current then RequestTab(nil) end end)
		end
	end
end

--------------------------------------------------------------------------------
-- Building (once, when the spellbook has loaded and the module is on)
--------------------------------------------------------------------------------

local function BuildTabs()
	buttons = {}
	-- kept outside Blizzard's tab pool: CreateCategoryMixins releases its own tabs
	local previous = book.CategoryTabSystem
	for index, def in ipairs(TABS) do
		local button = CreateFrame("Button", "SpookieTrainingTab" .. index, book.CategoryTabSystem, "SpellBookCategoryTabTemplate")
		button:Init(0, nil, def.icon)
		-- A gap after Blizzard's own tabs, so ours read as a separate group (the user's marked spot, 2026-09-28). It was 36:
		-- with five tabs of the class's own the search box beside them had no room for its text (report 20261215-045738).
		button:SetPoint("LEFT", previous, "RIGHT", index == 1 and 12 or 4, 0)
		button:SetScript("OnClick", function()
			PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
			RequestTab(def.key, true)
		end)
		-- the title only, like Blizzard's tabs
		button:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(def.tip)
			GameTooltip:Show()
		end)
		button:SetScript("OnLeave", hideTooltip)
		button:SetScript("OnHide", hideTooltip)
		buttons[def.key], previous = button, button
	end
end

-- The header's trainer line: one button, on the title's baseline at the page's right edge.
local function BuildTrainerLine(frame)
	local line = CreateFrame("Button", nil, frame)
	line:SetHeight(24)
	line:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -24, -40)
	line.text = line:CreateFontString(nil, "OVERLAY", "SystemFont_Med3")
	line.text:SetPoint("BOTTOMRIGHT", line, "BOTTOMRIGHT", -24, 4)
	line.text:SetTextColor(INK[1], INK[2], INK[3])
	line.pin = line:CreateTexture(nil, "ARTWORK")
	line.pin:SetSize(20, 24)
	line.pin:SetPoint("BOTTOMRIGHT")
	line:SetScript("OnEnter", Guard(function(self)
		if not self.place then return end
		PaintTrainerLine(self, true)
		Page.TrainerTooltip(self, self.place)
	end))
	line:SetScript("OnLeave", function(self)
		if self.place then PaintTrainerLine(self, false) end
		hideTooltip(self)
	end)
	line:SetScript("OnHide", hideTooltip)
	line:SetScript("OnClick", Guard(function(self) Page.PointAt(self.place) end))
	line:Hide()
	frame.trainerLine = line
end

local function BuildSearchAndSettings(frame)
	local controls = frame.pagingControls
	local search = CreateFrame("EditBox", "$parentSearchBox", frame, "SearchBoxTemplate")
	frame.searchBox = search
	search:SetAllPoints(book.SearchBox)
	search:SetText(wt.filter)
	search:HookScript("OnHide", function(self) self:ClearFocus() end)
	search:HookScript("OnTextChanged", function(self)
		local filter = strlower(self:GetText())
		frame.scrollFrame:SetVerticalScroll(0)
		frame.rightPage.scrollFrame:SetVerticalScroll(0)
		controls:SetCurrentPage(1)
		if filter == wt.filter then return end
		wt.filter = filter
		wt:ApplyFilter()
	end)

	-- The spellbook's settings arrow, drawn as its template draws it (UIPanelArrowDropdownButtonTemplate: the
	-- common-dropdown-a-button atlas, the same added at 0.4 under the pointer) on a plain button that opens our menu
	-- (UI/ContextMenu.lua): Blizzard's DropdownButton opens its menu system, which crashes the client from addon code.
	local dropdown = CreateFrame("Button", nil, frame)
	dropdown:ClearAllPoints()
	dropdown:SetAllPoints(book.SettingsDropdown)
	dropdown.Icon = dropdown:CreateTexture(nil, "ARTWORK")
	dropdown.Icon:SetAtlas("common-dropdown-a-button", true)
	dropdown.Icon:SetPoint("CENTER")
	local glow = dropdown:CreateTexture(nil, "HIGHLIGHT")
	glow:SetAtlas("common-dropdown-a-button", true)
	glow:SetPoint("CENTER", dropdown.Icon)
	glow:SetBlendMode("ADD")
	glow:SetAlpha(0.4)
	dropdown:SetScript("OnMouseDown", function(self) self.Icon:SetPoint("CENTER", 1, -1) end)
	dropdown:SetScript("OnMouseUp", function(self) self.Icon:SetPoint("CENTER") end)
	local function rescroll()
		frame.scrollFrame:SetVerticalScroll(0)
		controls:SetCurrentPage(1)
	end
	local function settings() return ns.GetDB("training") or {} end
	local function isOrder(order) return (settings().learnOrder or "level") == order end
	local function setOrder(order)
		settings().learnOrder = order
		wt.RefreshUI()
	end
	local function showsHidden() return settings().showHidden == true end
	local function toggleHidden()
		settings().showHidden = not settings().showHidden
		rescroll()
		wt.RefreshUI()
	end
	local function isGrouping(mode)
		if mode == "zone" then return SpookieWT_WeaponGrouping ~= "weaponskill" end
		return SpookieWT_WeaponGrouping == mode
	end
	local function setGrouping(mode)
		SpookieWT_WeaponGrouping = mode
		rescroll()
		wt:ApplyFilter()
	end
	local function showsKnown() return SpookieWT_ShowKnownWeaponSkills end
	local function toggleKnown()
		SpookieWT_ShowKnownWeaponSkills = not SpookieWT_ShowKnownWeaponSkills
		rescroll()
		wt:ApplyFilter()
	end
	dropdown:SetScript("OnClick", Guard(function(self) ns.DropdownMenu(self, function(_, rootDescription)
		if current == "weapons" then
			rootDescription:CreateTitle("Group by")
			rootDescription:CreateRadio("City", isGrouping, setGrouping, "zone")
			rootDescription:CreateRadio("Skill", isGrouping, setGrouping, "weaponskill")
			rootDescription:CreateCheckbox("Show known skills", showsKnown, toggleKnown)
		else
			rootDescription:CreateTitle("Learn now order")
			rootDescription:CreateRadio("Level", isOrder, setOrder, "level")
			rootDescription:CreateRadio("Cost", isOrder, setOrder, "cost")
			rootDescription:CreateCheckbox("Show hidden spells", showsHidden, toggleHidden)
		end
	end) end))
end

local function Build()
	book = PlayerSpellsFrame.SpellBookFrame
	mainFrame = CreateFrame("Frame", "SpookieTrainingFrame", book)
	wt.MainFrame = mainFrame
	mainFrame:Hide()
	mainFrame:SetPoint("TOPLEFT", book, "TOPLEFT", 65, -90)
	mainFrame:SetPoint("BOTTOMLEFT", book, "BOTTOMLEFT", 65, 15)
	mainFrame:SetWidth(book.minimizedWidth - 110)
	Page.Create(mainFrame, book.PagedSpellsFrame.ViewFrames[1], true)
	mainFrame.Refresh = Refresh

	local rightPage = CreateFrame("Frame", "$parentRightPage", mainFrame)
	mainFrame.rightPage = rightPage
	rightPage:SetPoint("TOPRIGHT", book, "TOPRIGHT", -45, -90)
	rightPage:SetPoint("BOTTOMRIGHT", book, "BOTTOMRIGHT", -45, 15)
	rightPage:SetWidth(mainFrame:GetWidth())
	Page.Create(rightPage, book.PagedSpellsFrame.ViewFrames[2])
	rightPage:Hide()

	local controls = CreateFrame("Frame", nil, rightPage, "PagingControlsHorizontalTemplate")
	mainFrame.pagingControls = controls
	controls:ClearAllPoints()
	controls:SetPoint("BOTTOMRIGHT", book.PagedSpellsFrame.PagingControls, "BOTTOMRIGHT")
	controls.PageText:SetFontObject("SystemFont_Med3")
	controls.PageText:SetTextColor(INK[1], INK[2], INK[3])
	controls.spacing = 8
	controls.prevPageSound, controls.nextPageSound = SOUNDKIT.IG_ABILITY_PAGE_TURN, SOUNDKIT.IG_ABILITY_PAGE_TURN
	function rightPage:OnPageChanged() mainFrame:Refresh() end
	book:EnableMouseWheel(true)
	book:HookScript("OnMouseWheel", function(_, delta)
		if mainFrame:IsShown() and mainFrame.expanded then controls:OnMouseWheel(delta) end
	end)

	-- A Later line unfolded, a pin clicked, hidden spells shown: drawn again at once.
	Page.OnChange = function() if mainFrame:IsVisible() then mainFrame:Refresh() end end
	-- The money line and the red costs follow the purse.
	mainFrame:RegisterEvent("PLAYER_MONEY")
	mainFrame:SetScript("OnEvent", Guard(function(self) if self:IsVisible() then self:Refresh() end end))

	BuildTrainerLine(mainFrame)
	BuildSearchAndSettings(mainFrame)
	BuildTabs()

	-- Rulebook "hooksecurefunc on a Blizzard manager frame broke its own event handler (build 70291)": no hook on the
	-- book's or its tab system's methods; the scripts and callbacks around each caller instead.
	-- Blizzard's calculation only reserves room for its own category tabs.
	-- Blizzard's width is kept each time it sets one; ours goes over it while our tabs show. ResizeSearchBox runs from
	-- the tab system's OnSizeChanged, SetMinimized and UpdateAttic (OnShow): each one that changes the width ends in
	-- the search box's OnSizeChanged, and a width that is not the one we set is Blizzard's.
	theirSearchWidth = book.SearchBox and book.SearchBox:GetWidth() or nil
	book.SearchBox:HookScript("OnSizeChanged", function(box)
		local width = box:GetWidth()
		if not width or (ourSearchWidth and math.abs(width - ourSearchWidth) < 0.5) then return end
		theirSearchWidth = width
		FitSearchBox()
	end)
	book.CategoryTabSystem:HookScript("OnSizeChanged", function() FitSearchBox() end)
	-- A Blizzard tab chosen: back to Blizzard's page (was CategoryTabSystem:SetTab, which only a tab's click calls).
	HookBlizzardTabs()
	-- The gamepad's shoulder buttons (SelectNextTab): the displayed spells change to another category.
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("PlayerSpellsFrame.SpellBookFrame.DisplayedSpellsChanged", function()
			if current and book:GetTab() ~= blizzardTabAtOpen then RequestTab(nil) end
		end, Tab)
		-- MarkSpellDataDirty -> UpdateAllSpellData from these (one frame later: callback order is not fixed).
		for _, name in ipairs({ "AssistedCombatManager.OnSetCanHighlightSpellbookSpells", "AssistedCombatManager.OnSetUseAssistedHighlight" }) do
			EventRegistry:RegisterCallback(name, function()
				C_Timer.After(0, function() if current then RequestTab(current) end end)
			end, Tab)
		end
	end
	-- The book changing size (SetMinimized sets its width) or data (UpdateAllSpellData from its OnEvent; this script
	-- runs right after Blizzard's handler): ours drawn again.
	-- Its width moves the search box's right edge without always changing Blizzard's width: fitted again too.
	book:HookScript("OnSizeChanged", function()
		FitSearchBox()
		if current then RequestTab(current) end
	end)
	book:HookScript("OnEvent", function(_, event)
		if not SPELL_DATA_EVENTS[event] then return end
		HookBlizzardTabs()
		if current then RequestTab(current) end
	end)
	book:HookScript("OnShow", function()
		HookBlizzardTabs()
		FitSearchBox()
		-- the tab row is a layout frame: it may settle one frame later
		C_Timer.After(0, Guard(FitSearchBox))
		if current then RequestTab(current) end
		if Tab.openPending and Tab.OpenIfPending then C_Timer.After(0, Guard(Tab.OpenIfPending)) end
	end)
	FitSearchBox()
	-- Their core only rebuilds on arriving spell data once a page exists (rebuildIfNotCached checks MainFrame);
	-- ours comes later than theirs did, so what arrived meanwhile is taken in now (review 2026-09-28).
	wt:RebuildData()
end

--------------------------------------------------------------------------------
-- Switching on and off
--------------------------------------------------------------------------------

local function Apply()
	if not (PlayerSpellsFrame and PlayerSpellsFrame.SpellBookFrame) then return end
	if not book then
		if not enabled then return end
		-- A build that fails halfway is undone, so the next Apply (a /reload, the switch) can try again cleanly
		-- instead of erroring on half-made state.
		local ok, err = pcall(Build)
		if not ok then
			book, mainFrame, buttons, wt.MainFrame = nil, nil, nil, nil
			ns.Print("the Training page could not be built: " .. tostring(err))
			return
		end
	end
	for _, button in pairs(buttons) do button:SetShown(enabled) end
	if not enabled and current then ShowTab(nil) end
	FitSearchBox()
end

-- The end of combat, listened to only while something waits for it (plan 2026-10-12 Task 28): a switch or build asked
-- for in combat, a page asked for in combat, the toast's page.
local combatWatch = CreateFrame("Frame")
function Tab.WaitCombat() combatWatch:RegisterEvent("PLAYER_REGEN_ENABLED") end
combatWatch:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	if fitPending then FitSearchBox() end
	if Tab.applyPending then
		Tab.applyPending = false
		Apply()
	end
	if Tab.openPending and PlayerSpellsFrame and PlayerSpellsFrame:IsShown() then Tab.OpenIfPending() end
	if wanted == nil or not book then return end
	local key = wanted
	wanted = nil
	if key == false then ShowTab(nil) elseif book:IsShown() then ShowTab(key) end
end)

function Tab.SetEnabled(on)
	enabled = on and true or false
	if InCombatLockdown() then Tab.applyPending = true Tab.WaitCombat() return end
	Apply()
end

-- Wave 3: the level-up toast's click: the spellbook on the Training page. The spellbook is never opened from addon
-- code (0.80.0, rulebook "Blizzard windows: opened by the player, never from addon code": PlayerSpellsUtil's openers
-- ran the frame's OnShow under our taint, which reaches the action bars). The toast's click opens it through our
-- secure layer on the Spellbook micro button (Toast.lua) and then calls this. With the book open the Training page is
-- chosen now (asked for in combat: when the fight ends); closed, one line says how to open it and the page is chosen
-- when the player does (Tab.openPending, OPEN_FOR seconds; the book's OnShow hook). Returns true when it chose it now.
local OPEN_FOR = 120
function Tab.Open()
	local shown = PlayerSpellsFrame and PlayerSpellsFrame:IsShown()
	if not shown then
		Tab.openPending = GetTime()
		if InCombatLockdown() then Tab.WaitCombat() end
		local hint = ns.Widgets and ns.Widgets.OpenHint and ns.Widgets.OpenHint("spellbook") or "open the spellbook"
		ns.Print("Training: " .. hint .. " for the Training page.")
		return false
	end
	if InCombatLockdown() then
		Tab.openPending = GetTime()
		Tab.WaitCombat()
		ns.Print("the Training page opens when combat ends.")
		return false
	end
	Tab.openPending = false
	if enabled then RequestTab("spells", true) end
	return true
end

-- The book shows (the player opened it): a Training page asked for meanwhile is chosen.
local function OpenIfPending()
	local at = Tab.openPending
	if not at then return end
	if type(at) ~= "number" or GetTime() - at > OPEN_FOR then Tab.openPending = false return end
	Tab.Open()
end
Tab.OpenIfPending = OpenIfPending

-- Drawn again when something it shows changed elsewhere (a rank gain's text arrived, a bar slot changed).
function Tab.Redraw()
	if mainFrame and current and mainFrame:IsVisible() and not InCombatLockdown() then mainFrame:Refresh() end
end

-- Their core calls this at login; the spellbook is load-on-demand, so building waits for it.
function wt.CreateFrame()
	EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
		if InCombatLockdown() then Tab.applyPending = true Tab.WaitCombat() return end
		Apply()
	end)
end
