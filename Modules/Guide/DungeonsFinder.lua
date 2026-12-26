-- Guide > Dungeons, in Blizzard's "Looking For Group" window: a fourth side tab under Create Listing, Group Browser
-- and Who List that switches the window to our own Dungeon quests panel (a fifth, Dungeon loot, DungeonLoot.lua, and a
-- sixth, For me, DungeonsFinderForMe.lua), built of the art Blizzard's own Forever frames draw - v3, docs/mockups/lfg-dungeon-v3.html (its Spec section is the
-- source of every number here), after the user's verdict on 0.64 ("..."): the window made about as wide as Legacy Challenges while ours is up; the dungeons as Legacy's category
-- tree on the left; on the right the chosen dungeon's banner (the Who list's stone header with the dungeon's Encounter
-- Journal painting, a progress ring in Legacy's level circle), two views - Quests (a readiness strip and the quests as
-- Who-list buttons, grouped by what to do for a run now) and Path (DungeonsFinderPath.lua) - and a quest zoomed into
-- fixed, clipped regions (DungeonsFinderZoom.lua). The rules (which quests, their state, the prep plan) are
-- Dungeons.lua's, through ns.DungeonGuide; the art kit is DungeonsFinderArt.lua (ns.LFGArt).
--
-- Facts from Blizzard's source for client 1.60.1 and the live dump (references/live/idle):
--   * The window is LFGParentFrame from Blizzard_GroupFinder_VanillaStyle (toc: AllowLoadGameType classic, camelot;
--     LoadOnDemand), Mainline family: LFGVANILLA_SETTING_MODERN_STYLE = true (live constants), so its side tabs
--     ListingTab, BrowsingTab, WhoListingTab show (Mainline/Blizzard_LFGVanilla_ParentFrame.xml), each
--     LargeSideTabButtonTemplate stacked TOPLEFT on the one above's BOTTOMLEFT, y -2. A side tab's release runs the
--     window's local LFGParentFrame_SetActiveTab, which shows one of LFGListingFrame / LFGBrowseFrame /
--     LFGWhoListFrame and calls UpdateTabs (SetChecked on the three). LFGVanilla_ShowFrame(tab) (key binding, micro
--     button) shows the window and calls the global LFGParentFrameTabN_OnClick of the remembered tab.
--   * Each of Blizzard's panels is a PortraitFrameTemplateNoCloseButton set to all the window's points
--     (Mainline/Blizzard_LFGVanilla_Browse.xml); their templates on the live client differ from the exported source
--     (0.56.0), so every piece of ours is our own frame.
--   * LargeSideTabButtonTemplate (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml:1008) is a plain,
--     non-secure virtual frame: our tab is our own frame made from it.
--   * ScrollFrameTemplate (SecureUIPanelTemplates.xml) adds a MinimalScrollBar (its small thumb) and wires the wheel
--     to it (ScrollUtil.InitScrollFrameWithScrollBar).
--   * CooldownFrame_SetDisplayAsPercentage (Blizzard_FrameXMLUtil/Cooldown.lua) draws a Cooldown's swipe as a fixed
--     share, as Blizzard's Journeys renown ring does (Blizzard_Journeys.xml: reverse, hideCountdownNumbers).
-- What is touched of Blizzard's, all read-only or by their own methods: the window and its side tabs are
-- HookScript'ed (OnShow, OnHide, OnMouseUp); hooksecurefunc follows LFGParentFrameTabN_OnClick and LFGVanilla_ShowFrame;
-- the window's UpdateTabs is followed one frame later (OnShow, LFG_LIST_ACTIVE_ENTRY_UPDATE); while our panel is up, Blizzard's tabs are unchecked by their own SetChecked (no field
-- set) and get their look back the same way (by the window's selectedTab) when it goes. Our panel and tab are
-- children of the window, so they close with it (Esc included). Everything of ours that draws content is in the HIGH
-- strata over one opaque backdrop, so nothing of Blizzard's panels shows through.
--
-- Motion (the spec's Motion table; ns.LFGArt.Animate: none in combat but a press, Reduce motion = the end state):
-- opening the tab moves nothing; the tree folds as DESIGN's Unfold; choosing a dungeon slides the tree's selected art
-- (140 ms), cross-fades the banner's words (80 out / 160 in from 60) and painting (200), sweeps the ring (240), and the
-- content goes (100 ms) and comes back with a 4-unit rise, 30 ms apart (8 at most). Every region that moves content
-- clips it (SetClipsChildren): the right column, the tree, the lists, the zoom's model and chain, the banner.

local _, ns = ...

local G = ns.DungeonGuide
local Guard = ns.Guard("dungeon quests tab")
local A = ns.LFGArt

local FINDER_ADDON = "Blizzard_GroupFinder_VanillaStyle"
local TAB_ART = "common-sidetab"
-- Classic-era icons only (rulebook: recent retail icon files are not shipped); the first one the client draws wins
-- (SetTexture answers false for a file the client lacks). Achievement_Dungeon_ClassicDungeonMaster (file 255343) is in
-- Forever's build 1.60.1.69893 on wago.tools.
local TAB_ICONS = { "Interface\\Icons\\Achievement_Dungeon_ClassicDungeonMaster", "Interface\\Icons\\INV_Misc_Book_09" }

local PANEL_LEVEL = 40 -- above Blizzard's panels (their level is the window's + 1, their content a few more)

-- Layout in window units at the wide size (1022 x 618: docs/mockups/dungeon-loot-v4, A), right-inset parts in the inset's own units (the spec's tables).
local L = {
	TITLE_X = 66, TITLE_Y = 30, -- "Dungeon quests", right of the portrait, on the backdrop
	PORTRAIT_R = 57, -- the portrait ring ends here: the backdrop leaves the corner left of it to Blizzard's eye
	TOP_Y = 58, -- both insets start here
	TREE_X = 8, TREE_W = 270, TREE_H = 552,
	RIGHT_X = 284, RIGHT_W = 730, RIGHT_H = 524,
	-- The tree: its scroll frame 6 in (headers at 0, rows at ROW_X), its bar right of it.
	LIST_X = 6, LIST_Y = 6, LIST_W = 252, SCROLLBAR_W = 8,
	HEAD_W = 250, HEAD_H = 25, HEAD_STEP = 27,
	ROW_X = 6, ROW_W = 244, ROW_H = 28, ROW_STEP = 29, SECTION_GAP = 2,
	NAME_X = 10, NAME_W = 134, RANGE_X = 146, RANGE_W = 40, MARK_X = 186, COUNT_X = 192, COUNT_W = 46, -- 46: "15/29" whole (report 20261124-200423)
	-- The banner and the rule under it.
	BANNER_X = 4, BANNER_Y = 4, BANNER_W = 722, BANNER_H = 68, RULE_Y = 69,
	ART_X = 254, ART_W = 468, ART_FADE = 190,
	RING = 56, RING_INNER = 46,
	-- The Quests view.
	STRIP_Y = 80, STRIP_H = 44,
	QUEST_X = 4, QUEST_Y = 130, QUEST_W = 700, QUEST_H = 390,
	CARD_W = 698, CARD_H = 42, CARD_STEP = 46, GROUP_H = 25, FADE_H = 24,
	-- The window's tab line and footer.
	TAB_X = 292, TAB_H = 26, TAB_WIDTHS = { quests = 84, tips = 60 },
	FOOT_Y = 586, BUTTON_H = 22, BACK_X = 288, BACK_W = 90, WOWHEAD_X = 382, GUIDE_X = 862, GUIDE_W = 150,
	-- Wave 5 (docs/mockups/wave5/spec.html): the tree's Recent runs row (250 wide, above Too low, 4 apart); the banner's
	-- run block (right-aligned to 722 - 64 - 12, its shade 152 x 46); the strip's Share all button (102 x 22 at the
	-- strip's right - 10, y 11); the cards' party cell at 470 (the rewards move left of it, from 462).
	RECENT_W = 250, RECENT_GAP = 4,
	RUN_RIGHT = 646, RUN_W = 116, RUN_Y = 16, RUN_SHADE_W = 152, RUN_SHADE_H = 46,
	SHARE_W = 102, SHARE_H = 22, SHARE_RIGHT = 10, SHARE_Y = 11,
	PARTY_X = 612, PARTY_REWARDS_X = 604,
}

-- The dungeon's Encounter Journal painting (Interface\EncounterJournal\UI-EJ-BACKGROUND-<name>, 512 x 512, files
-- 522336 / 522342 / 608156-608191 on wago.tools, build 1.60.1.70205) and the row of it the banner shows (ejY: the
-- band's top in the file; the spec measured Scarlet Monastery 214 and Gnomeregan 196, the rest take 200).
local EJ_BG = { rfc = "RagefireChasm", wc = "WailingCaverns", dm = "Deadmines", sfk = "ShadowfangKeep", bfd = "BlackfathomDeeps",
	stocks = "TheStockade", gnomer = "Gnomeregan", rfk = "RazorfenKraul", sm = "ScarletMonastery", rfd = "RazorfenDowns",
	ulda = "Uldaman", zf = "ZulFarrak", mara = "Maraudon", st = "SunkenTemple", brd = "BlackrockDepths", brs = "BlackrockSpire",
	dire = "DireMaul", scholo = "Scholomance", strat = "Stratholme",
	mc = "MoltenCore", bwl = "BlackwingLair", aq20 = "RuinsofAhnQiraj", aq40 = "TempleofAhnQiraj" } -- (a raid without one: the stone)
local EJ_Y = { sm = 214, gnomer = 196 }
local function EJFile(dungeon)
	local name = dungeon and EJ_BG[dungeon.key]
	return name and ("Interface\\EncounterJournal\\UI-EJ-BACKGROUND-" .. name) or nil
end
local bannerUsed = {} -- dungeon key -> the painting file it drew, or "stone"

local finderTabs, finderHooked, panels, tabHooked = {}, {}, {}, {}
local finderLoader = CreateFrame("Frame")
-- The panel's state: dungeon index, view ("quests" / "tips", this session's only: a login or /reload starts on Quests),
-- zoomed quest key and the chain step shown, our tab up; the tree's (all folded but For your level) and the card
-- groups' fold states for this session; the chosen path stop; stops done this session per dungeon.
-- mode: "quests" (Dungeon quests), "loot" (Dungeon loot) or "forme" (For me): the three side tabs share this panel -
-- the window; quests and loot also the tree and the banner (only the right column differs), For me draws its own left
-- inset, banner and right column.
-- special: a tree row that is not a dungeon (wave 5): "recent" (Recent runs) or "raid:<key>" (a raid of
-- Data/RaidPlans.lua); nil while a dungeon is chosen. S.selected keeps the dungeon for when one is chosen again.
local S = { selected = nil, view = "quests", zoom = nil, ours = false, mode = "quests", special = nil,
	sections = { low = false, now = true, high = false, raids = false },
	groups = { chains = true, single = true, done = false }, -- the list's groups open (DrawCards)
	doneStops = {} }
local Low = { covers = {} } -- the locked window (below the game's level for it): see Low.Locked

local function Settings()
	return G.Settings()
end

-- The three side tabs, one switch each since 0.89.2 (the dungeons module's own switch retired, plan 2026-10-12 Task 18):
-- Dungeon quests (groupFinderButton), Dungeon loot (lootTab, only with the loot view's file loaded) and For me
-- (forMeTab, only with DungeonsFinderForMe.lua loaded). Each is on unless turned off.
local function QuestsOn()
	local db = Settings()
	return db ~= nil and db.groupFinderButton ~= false
end

local function LootOn()
	local db = Settings()
	return db ~= nil and db.lootTab ~= false and ns.DungeonLoot ~= nil
end

local function ForMeOn()
	local db = Settings()
	return db ~= nil and db.forMeTab ~= false and ns.ForMe ~= nil
end

-- Any of the three: the window is hooked and the panel shell built.
local function TabOn()
	return QuestsOn() or LootOn() or ForMeOn()
end

local MODE_NAMES = { quests = "Dungeon quests", loot = "Dungeon loot", forme = "For me" }
local MODE_ORDER = { "quests", "loot", "forme" } -- the side tabs' order, top to bottom

local function ModeOn(mode)
	if mode == "loot" then return LootOn() end
	if mode == "forme" then return ForMeOn() end
	return mode == "quests" and QuestsOn()
end

-- The tab a dungeon is shown in from outside the window (a map entrance's right-click, a boss on the map): Dungeon
-- quests, else Dungeon loot; nil while both are off (For me shows no dungeon).
local function DungeonMode()
	if QuestsOn() then return "quests" end
	if LootOn() then return "loot" end
	return nil
end

-- The mode the panel opens on when the one asked for is off: the first tab that is on.
local function FirstMode()
	for _, mode in ipairs(MODE_ORDER) do
		if ModeOn(mode) then return mode end
	end
	return "quests"
end

-- Guide > Dungeon runs' switches (DungeonRunsOptions.lua; the module loads after this file, so asked at draw time).
local function RunsOpt(key)
	return ns.DungeonRuns ~= nil and ns.DungeonRuns.Option(key) and true or false
end
-- The tree's Recent runs row: with Kills and loot on.
local function RecentOn() return RunsOpt("killLog") end
-- The tree's Raids group and the closed dungeons' pages: with Not open yet on and the raid data loaded.
local function RaidsOn() return RunsOpt("lootClosed") and type(ns.Data.RaidPlans) == "table" and #ns.Data.RaidPlans > 0 end
-- One of Forever's own dungeons that is not open yet. Data/Forever.lua's `open` flag is the only source of open state
-- (every `dungeon.forever and not dungeon.open` read in the Guide reads that same flag, joined in Dungeons.lua).
local function Closed(dungeon)
	return type(dungeon) == "table" and dungeon.forever and not dungeon.open or false
end

local HasAtlas, Font, HideTip, Difficulty = A.HasAtlas, A.Font, A.HideTip, A.Difficulty

--------------------------------------------------------------------------------
-- The side tab and the switch between Blizzard's panels and ours
--------------------------------------------------------------------------------

local Render, OpenDungeon, ScrollToRow, HookDef, ShowHook, CloseHooks, SectionOf, OpeningOn, PlaceTreeSel, RunArmed -- below

-- Blizzard's side tabs that are there, in order, each with its tab index (selectedTab: 1 Listing, 2 Browse, 3 Who).
local function BlizzardTabs(finder)
	local list = {}
	for index, key in ipairs({ "ListingTab", "BrowsingTab", "WhoListingTab" }) do
		local tab = finder[key]
		if type(tab) == "table" and tab.GetObjectType then list[#list + 1] = { tab = tab, index = index } end
	end
	return list
end

-- Their checked look while ours is up: none of theirs (their own SetChecked, no field set).
local function UncheckTheirs(finder)
	for _, entry in ipairs(BlizzardTabs(finder)) do
		if entry.tab.SetChecked then entry.tab:SetChecked(false) end
	end
end

-- Their checked look back, as their UpdateTabs draws it (the window's selectedTab), without running their code.
local function RecheckTheirs(finder)
	local selected = finder.selectedTab or 1
	for _, entry in ipairs(BlizzardTabs(finder)) do
		if entry.tab.SetChecked then entry.tab:SetChecked(entry.index == selected) end
	end
end

local lootTabs = {} -- finder -> the Dungeon loot side tab (false: could not be made)
local formeTabs = {} -- finder -> the For me side tab (false: could not be made)
local function SetOurChecked(finder, checked)
	for mode, tab in pairs({ quests = finderTabs[finder], loot = lootTabs[finder], forme = formeTabs[finder] }) do
		if tab then
			local on = checked and S.mode == mode
			tab.spookieChecked = on
			if tab.SetChecked then tab:SetChecked(on) end
		end
	end
end

local EnsurePanel -- below

-- The dark band at the top of each of Blizzard's panels (PortraitFrameTexturedBaseTemplate's TopTileStreaks): our
-- backdrop leaves the portrait's corner to Blizzard so the eye stays theirs; there their band showed as a dark square
-- around the eye (2026-10-06). While ours is up it is hidden by its own Hide, and shown again when ours goes.
local STREAK_PANELS = { "LFGListingFrame", "LFGBrowseFrame", "LFGWhoListFrame" }
-- The Who list's search box is in HIGH strata, so it drew over ours when Who was the tab underneath (report
-- 2026-10-10): hidden and shown back the same way.
local function ShowTheirStreaks(shown)
	for _, name in ipairs(STREAK_PANELS) do
		local frame = _G[name]
		local streaks = type(frame) == "table" and frame.TopTileStreaks
		if type(streaks) == "table" and streaks.SetShown then streaks:SetShown(shown) end
	end
	local who = _G.LFGWhoListFrame
	local search = type(who) == "table" and who.EditBox
	if type(search) == "table" and search.SetShown then search:SetShown(shown) end
end

-- The window's size while our tab is up: about Blizzard's Legacy Challenges window. LFGParentFrame is a plain UI panel
-- (UIPanelWindows: area "left", no width of its own, so the panel manager reads its size), not protected: SetSize only.
-- 0.80.0 taint audit: UpdateUIPanelPositions is no longer called from here - it ran Blizzard's panel manager (its
-- shared panel table, every open panel's SetPoint) under our taint. The manager reads the new width itself the next
-- time a panel opens or closes; until then a panel beside the window may overlap it. Never in combat; the exact size
-- it had comes back on Blizzard's tabs and when the window hides.
local WIDE_W, WIDE_H = 1022, 618
local wideFrom -- { w, h } the window had before ours made it wide; nil while it is not wide
local regen = CreateFrame("Frame")

-- Asked in a fight (our tab, or a right-click on an entrance): one note per fight, and it opens once the fight is
-- over (S.pending: { finder } for the tab, { key } for a dungeon). A click on one of Blizzard's tabs or the window
-- closing in between drops it.
local function OpenAfterCombat(pending)
	S.pending = pending
	regen:RegisterEvent("PLAYER_REGEN_ENABLED")
	if not S.combatNoted then
		S.combatNoted = true
		ns.Print((MODE_NAMES[S.mode] or MODE_NAMES.quests):lower() .. " opens after combat.")
	end
end

regen:SetScript("OnEvent", Guard(function(self)
	self:UnregisterAllEvents()
	S.combatNoted = nil
	local pending = S.pending
	S.pending = nil
	if not pending then return end
	if pending.key then
		OpenDungeon(pending.key, pending.after, true) -- after the fight: never opens the window by itself
	elseif pending.finder and pending.finder:IsShown() and TabOn() and ns.DungeonFinder then
		ns.DungeonFinder.Show(pending.finder, true)
	end
end))

local function MakeWide(finder)
	if wideFrom then return true end
	if InCombatLockdown() then return false end
	local w, h = finder:GetSize()
	wideFrom = { w, h }
	finder:SetSize(WIDE_W, WIDE_H)
	return true
end

local function MakeNarrow(finder)
	if not wideFrom then return end
	finder:SetSize(wideFrom[1], wideFrom[2])
	wideFrom = nil
end

-- Our panel up (on) or away. remember: the player chose it (our tab, or one of Blizzard's), so the window reopens on
-- the same side next time; a switch made by Blizzard's own code (LFGParentFrameTabN_OnClick) is not remembered.
local function ShowOurs(finder, on, remember)
	local db = Settings()
	if remember and db then db.finderOnOurs = on and true or nil end
	local panel = on and EnsurePanel(finder) or panels[finder]
	if on and not panel then on = false end
	if on and not MakeWide(finder) then
		-- In a fight the window cannot grow (see MakeWide): ours opens once the fight is over.
		OpenAfterCombat({ finder = finder })
		on = false
		if remember and db then db.finderOnOurs = nil end
		if not S.ours then return end
	end
	local was = S.ours
	S.ours = on
	SetOurChecked(finder, on)
	ShowTheirStreaks(not on)
	if on then
		UncheckTheirs(finder)
		if not panel:IsShown() then
			-- The dungeon left last time (the dungeon the player stands in wins, G.Best's first rule), no quest
			-- zoomed, the tree scrolled to the dungeon. Nothing moves: Blizzard switches its panels instantly.
			-- Every open starts on Quests (the user 2026-10-22: Path is something you click to see, never the main tab
			-- you come back to), and the tree's folds are the player's own: the dungeon it opens on does not unfold its section (only For your level is open by
			-- default; a folded chosen row is handled by PlaceTreeSel).
			if db and MODE_NAMES[db.finderMode] and ModeOn(db.finderMode) then S.mode = db.finderMode end
			if not ModeOn(S.mode) then S.mode = FirstMode() end
			S.selected = OpeningOn()
			S.special = nil
			S.view = "quests"
			S.zoom, S.zoomStep, S.stop = nil, nil, nil
			-- Dungeon loot (report 20261223-170722: "..." - G.Best's dungeon is chosen by your quests, which says nothing about loot): the instance you
			-- stand in; else what you looked at last this session (S.lootLast, kept when the window closes: its OnShow
			-- forgets the dungeon chosen); else Recent runs.
			if S.mode == "loot" then
				local hereKey = ns.DungeonRuns and ns.DungeonRuns.Here and ns.DungeonRuns.Here() or nil
				if hereKey then
					if ns.DungeonLoot and ns.DungeonLoot.Raid(hereKey) then S.special = "raid:" .. hereKey end
				elseif S.lootLast and (S.lootLast.special or (S.lootLast.selected and G.All()[S.lootLast.selected])) then
					S.selected, S.special = S.lootLast.selected or S.selected, S.lootLast.special
				elseif RecentOn() then
					S.special = "recent"
				end
			end
			panel:Show()
			Render(finder)
			PlaceTreeSel(panel)
			ScrollToRow(panel, S.selected)
		else
			Render(finder)
		end
		ShowHook(panel)
	else
		if panel then panel:Hide() end
		MakeNarrow(finder)
		if was then RecheckTheirs(finder) end
	end
end

-- The tab's tooltip; the map's right-click hint lives here. In a fight the tab does not open the panel (the window
-- cannot grow then), and the tooltip says so.
local function TabEnter(tab)
	GameTooltip:SetOwner(tab, "ANCHOR_RIGHT", -4, -4)
	GameTooltip:SetText(MODE_NAMES[tab.mode] or MODE_NAMES.quests, 1, 1, 1)
	if InCombatLockdown() and not S.ours then
		GameTooltip:AddLine("Opens after combat", 0.5, 0.5, 0.5)
	elseif tab.mode == "forme" then
		GameTooltip:AddLine("Every upgrade you can get - dungeon drops, quest rewards, Library Books - against what you wear.", nil, nil, nil, true)
	elseif tab.mode == "loot" then
		GameTooltip:AddLine("What each boss drops, rares and the dungeon's own drops; a wishlist.", nil, nil, nil, true)
	else
		GameTooltip:AddLine("Quests for each dungeon, where to get them and an arrow.", nil, nil, nil, true)
		GameTooltip:AddLine("Right-click a dungeon entrance on the map to open it here.", 0.5, 0.5, 0.5, true)
	end
	GameTooltip:Show()
end

local function TabLeave(tab)
	if GameTooltip:IsOwned(tab) then GameTooltip:Hide() end
end

-- Blizzard's template already nudges the icon and plays the tab sound on release; this runs after it.
-- A click on either of our tabs: that mode, remembered; the panel opens, or (already up) switches in place.
local function OurTabUp(tab, button, upInside)
	if button ~= "LeftButton" or upInside == false then return end
	local finder = tab:GetParent()
	local db = Settings()
	local switched = S.mode ~= tab.mode
	S.mode = tab.mode
	if db then db.finderMode = tab.mode end
	local panel = panels[finder]
	if S.ours and panel and panel:IsShown() then
		if switched then
			S.zoom, S.zoomStep = nil, nil
			SetOurChecked(finder, true)
			CloseHooks(panel) -- the other mode's plate, unseen
			Render(finder)
			ShowHook(panel)
		end
		return
	end
	ShowOurs(finder, true, true)
end

-- The Dungeon loot tab's icon: a chest, the first one the client draws.
local LOOT_ICONS = { "Interface\\Icons\\INV_Box_01", "Interface\\Icons\\INV_Misc_Bag_10" }
-- The For me tab's icon: the player's portrait (SetPortraitTexture), cut square as the micro menu's Character button
-- draws it (MicroButtonPortrait's texcoords); a chest piece when the client gives no portrait.
local FORME_ICON = "Interface\\Icons\\INV_Chest_Chain_05"
local function SetPortrait(tab)
	local icon = type(tab) == "table" and tab.Icon
	if type(icon) ~= "table" then return end
	local ok = SetPortraitTexture and pcall(SetPortraitTexture, icon, "player")
	if ok then
		icon:SetTexCoord(0.2, 0.8, 0.0666, 0.9)
		tab.iconFile = "portrait"
	else
		icon:SetTexCoord(0, 1, 0, 1)
		icon:SetTexture(FORME_ICON)
		tab.iconFile = FORME_ICON
	end
end

local function NewTab(finder, mode, under)
	local list = BlizzardTabs(finder)
	local anchor = under or (list[#list] and list[#list].tab)
	if not anchor or not HasAtlas(TAB_ART) then return nil end -- the template sizes itself from this atlas
	local ok, tab = pcall(CreateFrame, "Frame", nil, finder, "LargeSideTabButtonTemplate")
	if not ok or type(tab) ~= "table" then return nil end
	tab:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
	tab:EnableMouse(true)
	tab.mode = mode or "quests"
	if tab.mode == "forme" then
		SetPortrait(tab)
	elseif type(tab.Icon) == "table" then
		for _, file in ipairs(tab.mode == "loot" and LOOT_ICONS or TAB_ICONS) do
			if tab.Icon:SetTexture(file) ~= false then
				tab.iconFile = file
				break
			end
		end
	end
	if tab.SetFillToInterior then tab:SetFillToInterior(true) end -- as Blizzard's three: the icon fills the tab
	tab:SetScript("OnEnter", Guard(TabEnter))
	tab:SetScript("OnLeave", Guard(TabLeave))
	tab:HookScript("OnMouseUp", Guard(OurTabUp))
	return tab
end

-- A click on one of Blizzard's side tabs puts their panel back (their own handler ran first and checked their tab).
local function HookBlizzardTabs(finder)
	for _, entry in ipairs(BlizzardTabs(finder)) do
		local tab = entry.tab
		if not tabHooked[tab] then
			tabHooked[tab] = true
			tab:HookScript("OnMouseUp", Guard(function(_, button, upInside)
				if button == "LeftButton" and upInside ~= false then S.pending = nil end
				if button == "LeftButton" and upInside ~= false and S.ours then ShowOurs(finder, false, true) end
			end))
		end
	end
end

-- Our tabs of a window, by mode (the tab, false: could not be made, nil: not made yet).
local TAB_LISTS = { quests = finderTabs, loot = lootTabs, forme = formeTabs }

-- Any tab of ours on this window.
local function AnyTab(finder)
	return finderTabs[finder] or lootTabs[finder] or formeTabs[finder] or nil
end

-- Each tab is made the first time the window shows with it on, and shown or hidden by its switch after. The shown ones
-- stay one column under Blizzard's last side tab, in MODE_ORDER: a tab that is off leaves no gap.
local function EnsureTab(finder)
	local list = BlizzardTabs(finder)
	local anchor = list[#list] and list[#list].tab
	for _, mode in ipairs(MODE_ORDER) do
		local made, on = TAB_LISTS[mode], ModeOn(mode)
		if made[finder] == nil and on then
			made[finder] = NewTab(finder, mode, anchor) or false
			if made[finder] then HookBlizzardTabs(finder) end
		end
		local tab = made[finder]
		if tab then
			tab:SetShown(on)
			if on and anchor then
				tab:ClearAllPoints()
				tab:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
				anchor = tab
			end
			if mode == "forme" then SetPortrait(tab) end -- the portrait follows the character's look
		end
	end
	if not ModeOn(S.mode) then S.mode = FirstMode() end
	if not TabOn() and S.ours then ShowOurs(finder, false) end
	SetOurChecked(finder, S.ours)
end

-- The window shows: the tab (first time). Our panel comes back only through LFGVanilla_ShowFrame (below): a window
-- opened on a given tab - /who results show it on the Who list - stays on that tab.
local function OnFinderShow(finder)
	EnsureTab(finder)
	Low.Cover(finder)
	S.selected, S.zoom = nil, nil -- opens on BestDungeon again: the dungeon the player is in, else the last one chosen
end

-- The window closes: our panel goes with it (still remembered), so a reopen on one of Blizzard's tabs shows theirs.
local function OnFinderHide(finder)
	-- LFGVanilla_ToggleFrame's post-hook (HookGlobals) tells a key press that closed the window from one that was refused.
	Low.closed = true
	C_Timer.After(0, function() Low.closed = nil end)
	-- (what Dungeon loot showed, for the next open this session: ShowOurs)
	if S.ours and S.mode == "loot" then S.lootLast = { selected = S.selected, special = S.special } end
	if S.pending and S.pending.finder then S.pending = nil end
	local panel = panels[finder]
	if panel then
		panel:Hide()
		panel.drawnKey = nil -- drawn fresh on the next open
		panel.listAsked = nil -- every dungeon's quests asked of the client again on the next open (DrawList)
	end
	MakeNarrow(finder)
	S.ours = false
	SetOurChecked(finder, false)
	ShowTheirStreaks(true)
end

-- Their UpdateTabs (the window's OnShow, a listing changing: LFG_LIST_ACTIVE_ENTRY_UPDATE) checks their selected tab
-- again; while ours is up, ours stays the checked one. Followed one frame after those two, not hooked: with
-- hooksecurefunc(LFGParentFrame, "UpdateTabs") on build 70291 their own self:UpdateTabs() found nil
-- (Blizzard_LFGVanilla_ParentFrame.lua:52, 316x, report 2026-10-10; rulebook "hooksecurefunc on a Blizzard manager").
local function AfterUpdateTabs(finder)
	if S.ours and panels[finder] and panels[finder]:IsVisible() then
		UncheckTheirs(finder)
		SetOurChecked(finder, true)
	end
end

-- Below the game's level for the group finder (C_LFGInfo.CanPlayerUsePremadeGroup false: "This feature becomes
-- available at level 10.") Blizzard's key and micro button refuse the window (LFGVanilla_ToggleFrame hides it), so a
-- low character could never reach our tabs (the user, 2026-10-19: plan the RFC quests at level 5). Measured the same
-- day (SpookieProbe /probe lfgopen, level 4, build 70450): ShowUIPanel(LFGParentFrame) from addon code opened it with
-- no tainted global, no tainted field of Blizzard's frames and no blocked action for the rest of the session - the
-- rulebook's exception to "Blizzard windows: opened by the player". So while it is locked we open it ourselves, on our
-- panel, and Create Listing and Group Browser are covered (greyed, their clicks caught, the game's reason as tooltip);
-- the Who list works at any level and stays. From the game's level on, nothing here runs.
-- Low is declared with S (OnFinderShow uses it).

function Low.Locked()
	local api = C_LFGInfo and C_LFGInfo.CanPlayerUsePremadeGroup
	if type(api) ~= "function" then return false end
	local ok, can, reason = pcall(api)
	if not ok or can ~= false then return false end
	return true, type(reason) == "string" and reason or nil
end

-- Their Create Listing and Group Browser tabs greyed and covered while locked (and a tab of ours on: the window's
-- OnShow hook stays after all three are turned off); back as they were once it is not.
function Low.Cover(finder)
	local locked, reason = Low.Locked()
	locked = locked and TabOn()
	for _, entry in ipairs(BlizzardTabs(finder)) do
		if entry.index ~= 3 then
			local tab, cover = entry.tab, Low.covers[entry.tab]
			if locked and not cover then
				cover = CreateFrame("Frame", nil, finder)
				cover:SetAllPoints(tab)
				cover:SetFrameLevel(tab:GetFrameLevel() + 10)
				cover:EnableMouse(true)
				cover:SetScript("OnEnter", Guard(function(self)
					-- Reached the game's level with the window open: their tabs back now, no tooltip.
					if not Low.Locked() then Low.Cover(finder) return end
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT", -4, -4)
					-- Blizzard's own name (LFG_LIST_TAB_1 / 2: Edit Listing while there is a listing).
					local name = tab.tooltipText or (tab.GetText and tab:GetText())
					if type(name) ~= "string" or name == "" then name = entry.index == 1 and "Create Listing" or "Group Browser" end
					GameTooltip:SetText(name, 1, 1, 1)
					GameTooltip:AddLine(Low.reason or "Not available at your level yet.", 1, 0.82, 0, true)
					GameTooltip:Show()
				end))
				cover:SetScript("OnLeave", HideTip)
				Low.covers[tab] = cover
			end
			if cover then
				cover:SetShown(locked)
				tab:SetAlpha(locked and 0.45 or 1)
				if tab.Icon and tab.Icon.SetDesaturated then tab.Icon:SetDesaturated(locked) end
			end
		end
	end
	Low.reason = reason
end

-- Opens the window while it is locked (out of combat, a tab of ours on, its addon loaded). Returns the window when it
-- is up. ours: our panel too, on Dungeon quests first (the user: "...").
function Low.Open(ours)
	if InCombatLockdown() or not TabOn() or not Low.Locked() then return nil end
	local finder = _G.LFGParentFrame
	if type(finder) ~= "table" then return nil end
	-- taint: allowed (only while the game locks the window; measured clean 2026-10-19, SpookieProbe lfgopen - see Low above)
	if not finder:IsShown() then ShowUIPanel(finder) end
	if not finder:IsShown() then return nil end
	if ours then
		EnsureTab(finder)
		-- ShowOurs opens on the remembered mode: Dungeon quests remembered, as a click on its tab would.
		local db = Settings()
		if ModeOn("quests") and db then db.finderMode = "quests" end
		ShowOurs(finder, true)
	end
	return finder
end

-- Hooked the first time a side tab is on and the window exists (HookFinder; plan 2026-10-12 Task 25), not with the
-- window: the hooks stay until /reload, so each body checks that a tab is still on.
local hookedGlobals = false
local function HookGlobals()
	if hookedGlobals or not hooksecurefunc then return end
	hookedGlobals = true
	-- Blizzard's code switching to one of its panels through these hides ours, unremembered. A new listing switches to
	-- Browse through the window's local LFGParentFrame_SetActiveTab, which cannot be followed: ours then stays up
	-- until a tab is clicked.
	for _, name in ipairs({ "LFGParentFrameTab1_OnClick", "LFGParentFrameTab2_OnClick", "LFGParentFrameTab3_OnClick" }) do
		if type(_G[name]) == "function" then
			hooksecurefunc(name, Guard(function()
				local finder = _G.LFGParentFrame
				if S.ours and TabOn() and type(finder) == "table" then ShowOurs(finder, false) end
			end))
		end
	end
	-- Opening the window on its remembered tab (key binding, micro button: no tab asked for) comes back to ours when
	-- the player left it there.
	if type(_G.LFGVanilla_ShowFrame) == "function" then
		hooksecurefunc("LFGVanilla_ShowFrame", Guard(function(tab)
			if not TabOn() then return end
			local finder, db = _G.LFGParentFrame, Settings()
			-- A dungeon asked for from outside while the window was closed (OpenDungeon): shown now that the player opened it.
			if S.armed and type(finder) == "table" and finder:IsShown() then
				if RunArmed() then return end
			end
			if tab == nil and type(finder) == "table" and db and db.finderOnOurs and AnyTab(finder) and TabOn() then
				ShowOurs(finder, true)
			end
		end))
	end
	-- The player's group finder key while the window is locked: Blizzard's toggle refused (hid) it; ours opens it on our
	-- panel. A press that closed an open window (OnFinderHide in the same frame) stays a close; the Who key (tab 3,
	-- TOGGLEWHOTAB) is left alone - switching to the Who list ourselves would write their selectedTab. A dungeon or item
	-- asked for from outside and kept (Low.Open failed then) is shown instead of the plain panel.
	if type(_G.LFGVanilla_ToggleFrame) == "function" then
		hooksecurefunc("LFGVanilla_ToggleFrame", Guard(function(tab)
			if tab == 3 or Low.closed or not TabOn() then return end
			if S.armed and Low.Open() and RunArmed() then return end
			Low.Open(true)
		end))
	end
	ns.Features.Hooked({ "dungeonQuests", "dungeonLoot", "forMe" }, TabOn)
end

local function HookFinder()
	local finder = _G.LFGParentFrame
	if type(finder) ~= "table" or not finder.HookScript then
		-- The window's addon is waited for only while a tab of ours is on; one turned on later hooks it then (G.OnChange).
		if TabOn() and C_EventUtils.IsEventValid("ADDON_LOADED") then finderLoader:RegisterEvent("ADDON_LOADED") else finderLoader:UnregisterEvent("ADDON_LOADED") end
		return
	end
	finderLoader:UnregisterEvent("ADDON_LOADED")
	-- The window's own scripts too only once a tab of ours is on (offfree, 2026-10-18: they went in at an Off login).
	if TabOn() and not finderHooked[finder] then
		finderHooked[finder] = true
		finder:HookScript("OnShow", Guard(OnFinderShow))
		finder:HookScript("OnHide", Guard(OnFinderHide))
		finder:HookScript("OnShow", function() C_Timer.After(0, Guard(function() AfterUpdateTabs(finder) end)) end)
		S.listing = S.listing or CreateFrame("Frame")
		S.listing:SetScript("OnEvent", function() C_Timer.After(0, Guard(function() AfterUpdateTabs(finder) end)) end)
	end
	-- A listing that changes moves Blizzard's tabs: ours follow, only while one of ours is on (Task 27).
	if S.listing and C_EventUtils.IsEventValid("LFG_LIST_ACTIVE_ENTRY_UPDATE") then
		if TabOn() then S.listing:RegisterEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE") else S.listing:UnregisterEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE") end
	end
	if TabOn() then HookGlobals() end
	if AnyTab(finder) or finder:IsShown() then EnsureTab(finder) end
end

finderLoader:SetScript("OnEvent", Guard(function(_, _, addon)
	if addon == FINDER_ADDON then HookFinder() end
end))

--------------------------------------------------------------------------------
-- A quest as the panel tells it
--------------------------------------------------------------------------------

-- A short name for a card line: the last word of a long title ("Chief Engineer Scooty" -> "Scooty"), a short one whole.
local function ShortName(name)
	if type(name) ~= "string" then return "?" end
	local words = {}
	for word in name:gmatch("%S+") do words[#words + 1] = word end
	if #words >= 3 then return words[#words] end
	return name
end

-- The zone a quest giver or hand-in stands in, by name, and its place for the arrow (G.PlaceOf); cached per record.
local zoneCache = setmetatable({}, { __mode = "k" })
local function ZoneOf(who)
	if type(who) ~= "table" or who.inside then return nil end
	local cached = zoneCache[who]
	if cached ~= nil then return cached or nil end
	local place = G.PlaceOf(who, who.name or "")
	local name = place and ns.Nav.PlaceZone and select(4, ns.Nav.PlaceZone(place))
	zoneCache[who] = name or false
	return name
end

-- Started inside the dungeon: by an NPC or object there, a drop, an item, or nothing known.
local function StartsInside(quest)
	local start = quest and quest.start
	return not start or start.inside or start.drop or start.kind == "item"
end

-- Words in a card line, the dots left out (the spec's limit is about six).
local function Words(text)
	local count = 0
	for _ in (text or ""):gsub("·", ""):gmatch("%S+") do count = count + 1 end
	return count
end

-- The first objective still open of a quest in the log, as the log words it ("0/6 Blueleaf Tuber"), or nil.
local function OpenObjective(key)
	local id = G.QuestID(key)
	if type(id) ~= "number" or not C_QuestLog.GetQuestObjectives then return nil end
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
	if not ok or type(objectives) ~= "table" or issecretvalue(objectives) then return nil end
	for _, objective in ipairs(objectives) do
		if not objective.finished and type(objective.text) == "string" and not issecretvalue(objective.text) and objective.text ~= "" then
			return objective.text
		end
	end
end

-- The card's one line, at most about six words, saying what to do about the quest for a run now (its group, Sort):
-- "Pick up · Mizzyrix · The Barrens", "0/6 Blueleaf Tuber", "Drops from Charlga Razorflank", "From level 30 · you
-- are 29". The tooltip has the longer form.
local function CardLine(key, state, kind)
	local quest = ns.Data.Quests[key]
	if state == "done" then return "Done" end
	-- "closed": past the last level the game offers it at ("No longer offered above level 28").
	if state == "info" or state == "unknown" or state == "closed" then return (select(2, G.State(key))) end
	local function At(who)
		if not who then return "Item or event" end
		if who.kind == "item" then return "Drops inside" end
		if who.drop then return "Drops from " .. ShortName(who.name) end
		if who.inside then return ShortName(who.name) .. " · inside" end
		local zone = ZoneOf(who)
		return ShortName(who.name) .. (zone and (" · " .. zone) or "")
	end
	local function Short(text, fallback)
		return Words(text) <= 6 and text or fallback
	end
	if G.ViaOpen(quest, state) then return "Talk to " .. At(quest.via) end
	if state == "turnin" then return "Hand in · " .. At(quest.finish) end
	if state == "active" then
		local finish = quest.finish
		local back = "Do it inside · then " .. (finish and ShortName(finish.name) or "?")
		if kind == "before" then return "Hand in · " .. At(finish) end
		local open = OpenObjective(key)
		return open and Short(open, back) or back
	end
	-- Waiting on an earlier quest: that one, by name - "Finish first: X" when it is in the log, else "First: X · its
	-- giver" (2026-10-06).
	if state == "blocked" then
		local open = G.OpenPrerequisite(key)
		if not open then
			-- A Forever quest whose quests before are outside this dungeon (Dungeons.lua quest.needs): the first one to do
			-- and who gives it, as the map's locked quests walk it (2026-12-07: "First: Rear Guard Patrol · Deathguard
			-- Linnea"; the note's title when no way is known).
			local first = G.OutsideFirst and G.OutsideFirst(key)
			if first and first.dungeon then return Short("First: " .. first.title .. " - inside " .. first.dungeon, Short("First: " .. first.title, "Finish an earlier quest first")) end
			if first and first.inLog then return Short("Finish first: " .. first.title, "Finish an earlier quest first") end
			if first then
				local giver = first.giver and ShortName(first.giver)
				return Short("First: " .. first.title .. (giver and (" · " .. giver) or ""), Short("First: " .. first.title, "Needs an earlier quest first"))
			end
			return "Needs an earlier quest first"
		end
		local title, openState = G.Title(open), G.State(open)
		if openState == "active" or openState == "turnin" then return Short("Finish first: " .. title, "Finish an earlier quest first") end
		local first = ns.Data.Quests[open]
		local giver = first and first.start and first.start.name and not first.start.drop and ShortName(first.start.name)
		return Short("First: " .. title .. (giver and (" · " .. giver) or ""), Short("First: " .. title, "Needs an earlier quest first"))
	end
	if kind == "later" then
		local me = UnitLevel("player")
		if state == "level" then return ("From level %d · you are %d"):format(quest.min or 0, me) end
	end
	if kind == "before" then return "Pick up · " .. At(quest.start) end
	return At(quest.start)
end

local function ObjectiveLine(key, state)
	local quest = ns.Data.Quests[key]
	if state == "done" then return "Done on this character." end
	if state == "blocked" then
		local first = G.FirstStep(key)
		if first then return (first.text or first.title) .. "." end
	end
	local start = quest.start
	local text
	if not start then text = "Starts from an item or an event."
	elseif start.kind == "item" then text = "Starts from the item " .. (start.name or "?") .. "."
	elseif start.drop then text = "Kill " .. (start.name or "?") .. " inside for the item that starts it."
	elseif start.inside then text = "Pick it up from " .. (start.name or "?") .. " inside."
	else text = "Pick it up from " .. (start.name or "?") .. "." end
	if state == "level" then text = text .. (" From level %d."):format(quest.min or 0) end
	if state == "closed" then text = text .. " " .. (select(2, G.State(key))) .. "." end
	return text
end

-- What the quest asks, as one text for the zoom's objective region: the log's objectives while it is in the log
-- (done ones in grey), else its task line from the data and how to start it.
local function Objectives(key, state)
	local quest = ns.Data.Quests[key]
	local id = G.QuestID(key)
	if (state == "active" or state == "turnin") and type(id) == "number" and C_QuestLog.GetQuestObjectives then
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
		if ok and type(objectives) == "table" and not issecretvalue(objectives) and #objectives > 0 then
			local lines = {}
			for _, objective in ipairs(objectives) do
				if type(objective.text) == "string" and not issecretvalue(objective.text) then
					lines[#lines + 1] = { text = objective.text, done = objective.finished == true }
				end
			end
			if #lines > 0 then return lines end
		end
		return { { text = "Hand it in to " .. (quest.finish and quest.finish.name or "?") .. "." } }
	end
	local lines = {}
	if quest and quest.goal then lines[1] = { text = quest.goal } end
	lines[#lines + 1] = { text = ObjectiveLine(key, state) }
	return lines
end

-- Who the zoomed quest is about right now, and where:
--   in the log with work left   its target (G.Target), no role: the model's plate names the NPC alone (report
--                               2026-10-11 045339: "Loot: Ambassador Malcin's Head" there was the objective, which
--                               the zoom's text already says);
--   ready to hand in / delivery  who takes it back: "Hand in";
--   otherwise                    the quest giver: "Quest giver" (an item or object start: who takes it back).
-- { who (a place record: kind, id, name), role, place }.
local function Focus(key, dungeon, state)
	local quest = ns.Data.Quests[key]
	if state == "active" then
		local target, place, inside = G.Target(key)
		if target then
			return { who = target, role = nil, place = place or G.EntranceOf(dungeon),
				caption = inside and ("Inside " .. inside.name) or nil }
		end
	end
	if (state == "turnin" or state == "active") and quest.finish then
		return { who = quest.finish, role = "Hand in", place = G.NextStep(key) or G.PlaceOf(quest.finish, G.Title(key)) or G.EntranceOf(dungeon) }
	end
	local who = quest.start
	if not (who and who.kind == "npc" and not who.drop) and quest.finish and quest.finish.kind == "npc" then
		-- Started by an item, an object or a drop: the drop's NPC when it drops, else who takes it back.
		who = (who and who.drop) and who or quest.finish
	end
	local role = (who == quest.finish and who ~= quest.start) and "Hand in"
		or (who and who.kind == "item" and "Starts from the item") or (who and who.drop and "Drops it") or "Quest giver"
	return { who = who, role = role, place = G.NextStep(key) or (who and G.PlaceOf(who, G.Title(key))) or G.EntranceOf(dungeon) }
end

-- The whole chain a quest is part of, oldest first: the steps before it (G.Chain) and the parts after it, each the
-- quest that needs the one before (its "done" link), at most 12 (2026-10-06: "I want to click every quest in the
-- chain and see each one, rewards and all"). 40 since the chain pages (2026-11-24): Mea Culpa is 26 steps.
local function FullChain(key, known, max)
	local chain = {}
	for _, step in ipairs(known or G.Chain(key)) do chain[#chain + 1] = step end
	local seen = {}
	for _, step in ipairs(chain) do seen[step] = true end
	while #chain < (max or 40) do
		local last, nextStep = chain[#chain], nil
		for _, later in ipairs(G.Followups and G.Followups(last) or {}) do
			local quest = ns.Data.Quests[later]
			if not seen[later] and quest and G.Previous(quest) == last and quest.side ~= nil then
				local mine = quest.side == "B" or not (UnitFactionGroup and UnitFactionGroup("player")) or quest.side == (UnitFactionGroup("player") == "Horde" and "H" or "A")
				if mine then nextStep = nextStep or later end
			end
		end
		if not nextStep then break end
		seen[nextStep] = true
		chain[#chain + 1] = nextStep
	end
	return chain
end

-- Shift-click: the quest's link into the chat box (the client's link, else one made the way the client makes them).
local function LinkQuest(key)
	local id = G.QuestID(key)
	if type(id) ~= "number" or not ChatEdit_InsertLink then return false end
	local link = GetQuestLink and GetQuestLink(id)
	if type(link) ~= "string" or issecretvalue(link) then
		local quest = ns.Data.Quests[key]
		link = ("|cffffff00|Hquest:%d:%d|h[%s]|h|r"):format(id, quest and quest.level or -1, G.Title(key))
	end
	return ChatEdit_InsertLink(link) and true or false
end

--------------------------------------------------------------------------------
-- Rewards: Forever's own from the data (Data/Dungeons.lua reward, Wowhead Forever's quest pages; ForeverQuestRewards for
-- Forever's own quests), else the client's for a quest in the log or with its reward data loaded
--------------------------------------------------------------------------------

local asked = {}
local function ClientRewards(id)
	local out = { items = {} }
	if type(id) ~= "number" then return out end
	local known = (C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(id)) or (HaveQuestRewardData and HaveQuestRewardData(id))
	if not known then
		if not asked[id] and C_TaskQuest and C_TaskQuest.RequestPreloadRewardData then
			asked[id] = true
			pcall(C_TaskQuest.RequestPreloadRewardData, id)
		end
		return out
	end
	local function Add(fn, count, choice)
		for i = 1, count do
			local ok, name, texture, amount, quality, _, itemID = pcall(fn, i, id)
			if ok and not issecretvalue(texture) and texture then
				out.items[#out.items + 1] = { id = itemID, name = name, icon = texture, n = amount,
					quality = type(quality) == "number" and quality or nil, choice = choice }
			end
		end
	end
	if GetNumQuestLogChoices and GetQuestLogChoiceInfo then
		local ok, count = pcall(GetNumQuestLogChoices, id)
		if ok and type(count) == "number" then
			out.choose = count > 1
			Add(GetQuestLogChoiceInfo, count, true)
		end
	end
	if GetNumQuestLogRewards and GetQuestLogRewardInfo then
		local ok, count = pcall(GetNumQuestLogRewards, id)
		if ok and type(count) == "number" then Add(GetQuestLogRewardInfo, count) end
	end
	if GetQuestLogRewardXP then
		local ok, xp = pcall(GetQuestLogRewardXP, id)
		if ok and type(xp) == "number" and xp > 0 then out.xp = xp end
	end
	return out
end

-- A quest's rewards: { xp, money, cost, choose, items = { { id, n, choice, name, icon, quality, loading } } } - the items
-- always given first, then the choices; each item as far as the client knows it now (loading until it answers).
-- Ids in reward.missing (the Forever client and Wowhead Forever do not know them: they would load for ever) are left
-- out; reward.missing = true leaves out every item.
local function MissingSet(reward)
	local set = {}
	local missing = reward.missing
	if missing == true then return true end
	if type(missing) == "table" then
		for k, v in pairs(missing) do
			if type(v) == "number" then set[v] = true elseif type(k) == "number" and v then set[k] = true end
		end
	end
	return set
end

local function QuestRewards(key)
	local quest = ns.Data.Quests[key]
	local id = G.QuestID(key)
	local reward = quest and quest.reward
	if not reward and type(id) == "number" and ns.Data.ForeverQuestRewards then reward = ns.Data.ForeverQuestRewards[id] end
	if type(reward) ~= "table" then return ClientRewards(id) end
	local out = { items = {}, xp = reward.xp, money = reward.money, cost = reward.cost }
	local missing = MissingSet(reward)
	local choices = 0
	local function Add(list, choice)
		for _, entry in ipairs(list or {}) do
			local itemID = type(entry) == "table" and entry.id or entry
			if type(itemID) == "number" and missing ~= true and not missing[itemID] and not (type(entry) == "table" and entry.missing) then
				if choice then choices = choices + 1 end
				local facts = A.ItemFacts(itemID) or {}
				out.items[#out.items + 1] = { id = itemID, n = type(entry) == "table" and entry.n or 1, choice = choice,
					name = facts.name, icon = facts.icon, quality = facts.quality, loading = not facts.loaded }
			end
		end
	end
	Add(reward.items, false)
	Add(reward.choices, true)
	out.choose = choices > 1
	return out
end


--------------------------------------------------------------------------------
-- The path's stops (data; DungeonsFinderPath.lua draws them)
--------------------------------------------------------------------------------

-- A small ride stop between two places when the way between them takes one (Route.RideBetween).
-- Each answer is a route search. A drawing asks them inline until RIDE_BUDGET ms have gone since it began (S.rides.start,
-- set by PathStops); the rest go to one batch (plan 2026-10-12 Task 34: a long path stalled the frame) - a coroutine
-- resumed from C_Timer only, RIDE_BUDGET ms of searches a frame. Its answers go into rideCache as the inline ones do,
-- and when it ends the panel is drawn again (rides.Redraw) with every ride in place. Until then a ride not yet known
-- is no stop.
local rideCache = {}
local RideBetween
do
	local RIDE_BUDGET = 4
	-- queue: { id, from, to } in order; pending: id -> true while queued; co: the batch's coroutine; rounds: the timer
	-- rounds it took (docs/harness/routeheap.lua); start, round: when the drawing and the batch's round began (ms).
	local rides = { queue = {}, pending = {}, co = nil, rounds = 0, start = 0, round = 0 }
	S.rides = rides
	local function Answer(id, from, to)
		local ok, text, kind = pcall(ns.Route.RideBetween, from, to)
		local cached = (ok and text) and { text = text, kind = kind } or false
		rideCache[id] = cached
		return cached
	end
	local function Batch()
		while true do
			local item = table.remove(rides.queue, 1)
			if not item then return end
			rides.pending[item[1]] = nil
			if rideCache[item[1]] == nil and ns.Route and ns.Route.RideBetween then Answer(item[1], item[2], item[3]) end
			if debugprofilestop() - rides.round >= RIDE_BUDGET then coroutine.yield() end
		end
	end
	-- The whole panel again (its rides from the cache now): every finder's, only while shown (Render).
	rides.Redraw = function()
		for finder in pairs(panels) do Render(finder) end
	end
	local Step
	Step = Guard(function()
		local co = rides.co
		if not co then return end
		rides.rounds = rides.rounds + 1
		rides.round = debugprofilestop()
		local ok, err = coroutine.resume(co)
		if not ok then
			rides.co = nil
			wipe(rides.queue)
			wipe(rides.pending)
			error(err, 0)
		end
		if coroutine.status(co) == "dead" then
			rides.co = nil
			rides.Redraw()
		else
			C_Timer.After(0, Step)
		end
	end)
	-- Every ride not asked yet dropped (the tabs went off): the batch, if any, ends at its next round.
	rides.Drop = function()
		wipe(rides.queue)
		wipe(rides.pending)
	end
	function RideBetween(from, to)
		if not (ns.Route and ns.Route.RideBetween and from and to) then return nil end
		local id = tostring(from.wx or from.x) .. ":" .. tostring(from.wy or from.y) .. ">" .. tostring(to.wx or to.x) .. ":" .. tostring(to.wy or to.y)
		local cached = rideCache[id]
		if cached == nil then
			if rides.co or debugprofilestop() - rides.start >= RIDE_BUDGET then
				-- Over this drawing's time (or a batch already runs): asked by the batch, drawn when it ends.
				if not rides.pending[id] then
					rides.pending[id] = true
					rides.queue[#rides.queue + 1] = { id, from, to }
				end
				if not rides.co then
					rides.co = coroutine.create(Batch)
					rides.rounds = 0
					C_Timer.After(0, Step)
				end
				return nil
			end
			cached = Answer(id, from, to)
		end
		return cached or nil
	end
end

-- What a ride costs or takes changes with the flight paths known and the level: the cache goes. Listened to only while a
-- tab of ours is on (G.OnChange below; Task 27); turned on again, the cache starts empty.
local rideEvents = CreateFrame("Frame")
rideEvents:SetScript("OnEvent", function() rideCache = {} end)
S.ListenRides = function()
	local on = TabOn()
	if on and not rideEvents:IsEventRegistered("PLAYER_LEVEL_UP") then rideCache = {} end
	if not on then S.rides.Drop() end
	for _, event in ipairs({ "TAXIMAP_OPENED", "TAXIMAP_CLOSED", "PLAYER_LEVEL_UP" }) do
		if not on then rideEvents:UnregisterEvent(event) elseif C_EventUtils.IsEventValid(event) then rideEvents:RegisterEvent(event) end
	end
end

local function PlaceZoneName(place)
	return place and ns.Nav.PlaceZone and select(4, ns.Nav.PlaceZone(place)) or nil
end

-- A stop's name and where it is in words (nil where the name says it):
--   by the dungeon's entrance (NEAR_ENTRANCE yards)  the NPC, "Outside <dungeon>, <zone>" - "<entrance's zone>/<NPC's
--                                                    zone> border" when the two differ - and the entrance zone's map
--                                                    with the NPC's pin (report 2026-10-11 045225: Myriam Moonsinger,
--                                                    240 yards from Razorfen Downs, was the stop "Thousand Needles"
--                                                    with the whole Thousand Needles map);
--   in a town (Route.TownNear)                       the town;
--   elsewhere                                        the NPC, its zone as the where (a zone named the stop before).
-- Returns the name, the where, and the place the map draws (nil: the stop's own).
local NEAR_ENTRANCE = 300
local function StopName(step, dungeon)
	local place, who = step.place, step.who
	local npc = who and type(who.name) == "string" and who.name or nil
	local door = dungeon and dungeon.entrance
	if npc and place and place.wx and door and door.x and place.c == door.c
		and (place.wx - door.x) ^ 2 + (place.wy - door.y) ^ 2 <= NEAR_ENTRANCE * NEAR_ENTRANCE then
		local entrance = G.EntranceOf(dungeon)
		local doorZone, npcZone = PlaceZoneName(entrance), PlaceZoneName(place)
		local zones = (doorZone and npcZone and doorZone ~= npcZone) and (doorZone .. "/" .. npcZone .. " border") or doorZone or npcZone
		local mapPlace
		local mapID = entrance and ns.Nav.PlaceZone and ns.Nav.PlaceZone(entrance)
		local x, y
		if mapID and ns.Nav.PlaceOnMap then x, y = ns.Nav.PlaceOnMap(place, mapID) end
		if x and y then
			mapPlace = {}
			for k, v in pairs(place) do mapPlace[k] = v end
			mapPlace.mapID, mapPlace.x, mapPlace.y = mapID, x, y
		end
		return npc, "Outside " .. dungeon.name .. (zones and (", " .. zones) or ""), mapPlace
	end
	local town = place and ns.Route and ns.Route.TownNear and ns.Route.TownNear(place)
	if town then return town end
	local zone = PlaceZoneName(place)
	if npc then return npc, zone end
	return zone or "?"
end

-- Steps the last drawing had and this one has not are done (a quest accepted or handed in): kept for this session
-- with the marks that went, ticked, at the start of the path. A mark counts as done only when the quest's state says
-- so: a step can also vanish because the client's answers changed, and that is not progress.
local function MarkDone(mark)
	local state = G.State(mark.key)
	if mark.kind == "pick" then return state == "active" or state == "turnin" or state == "done" end
	if mark.kind == "do" then return state == "turnin" or state == "done" end -- (a pre-quest's work, 2026-12-07)
	return state == "done"
end

local function NoteDoneStops(dungeon, plan)
	local key = dungeon.key or dungeon.name
	S.doneStops[key] = S.doneStops[key] or {}
	local last = S.lastPlan and S.lastPlan.key == key and S.lastPlan.steps or nil
	if last then
		local now = {}
		for _, step in ipairs(plan.steps) do
			for _, mark in ipairs(step.marks or {}) do now[mark.kind .. ":" .. tostring(mark.key)] = true end
		end
		local seen = {}
		for _, step in ipairs(plan.steps) do seen[step.id] = true end
		for _, step in ipairs(last) do
			if step.kind == "stop" and not seen[step.id] then
				local gone = {}
				for _, mark in ipairs(step.marks or {}) do
					if not now[mark.kind .. ":" .. tostring(mark.key)] and MarkDone(mark) then gone[#gone + 1] = mark end
				end
				if #gone > 0 then
					local list = S.doneStops[key]
					list[#list + 1] = { kind = "stop", id = step.id, place = step.place, who = step.who, marks = gone }
				end
			end
		end
	end
	S.lastPlan = { key = key, steps = plan.steps }
	return S.doneStops[key]
end

-- The stops of a dungeon's path, in order: the ones done this session, the plan's (Dungeons.lua's Plan) with a ride
-- stop between two places when the way takes one, the entrance last. Each: { kind ("town" / "travel" / "entrance"),
-- state ("done" / "next" / "later"), title, where (StopName; nil when the title says it), mark, marks, place,
-- mapPlace (the place the map draws, when not the stop's own), step, who }.
local function PathStops(dungeon, plan)
	S.rides.start = debugprofilestop() -- the rides' time for this drawing (RideBetween)
	local stops, previous = {}, nil
	local function Town(step, state)
		local hand = false
		for _, mark in ipairs(step.marks or {}) do if mark.kind == "hand" then hand = true end end
		local name, where, mapPlace = StopName(step, dungeon)
		return { kind = "town", state = state, label = name, title = name, where = where, mapPlace = mapPlace, mark = hand and "hand" or "pick",
			marks = step.marks or {}, place = step.place, step = step, who = step.who }
	end
	local function Ride(from, to, state)
		local ride = RideBetween(from, to)
		if ride then stops[#stops + 1] = { kind = "travel", state = state, label = ride.text, title = ride.text, rideKind = ride.kind, marks = {} } end
	end
	for _, step in ipairs(NoteDoneStops(dungeon, plan)) do
		if previous and step.place then Ride(previous, step.place, "done") end
		stops[#stops + 1] = Town(step, "done")
		previous = step.place or previous
	end
	local nextShown = false
	for _, step in ipairs(plan.steps) do
		local state = nextShown and "later" or "next"
		if previous and step.place then
			Ride(previous, step.place, state)
			if not nextShown then
				-- A ride before the next town is the next thing to do itself.
				nextShown = stops[#stops].kind == "travel" and stops[#stops].state == "next"
				if nextShown then state = "later" end
			end
		end
		if step.kind == "entrance" then
			stops[#stops + 1] = { kind = "entrance", state = state, label = dungeon.name, title = dungeon.name, marks = {}, place = step.place, step = step }
		else
			stops[#stops + 1] = Town(step, state)
		end
		nextShown = true
		previous = step.place or previous
	end
	return stops
end

--------------------------------------------------------------------------------
-- Which group each quest falls in, for a run now
--------------------------------------------------------------------------------

-- The groups answer "can I go in now, and what for?" (the user, 2026-10-06):
--   before  something to do outside first: a quest to pick up (the prep plan's pick-ups, or one it could not place),
--           a quest ready to hand in, a delivery in the log to hand on (it opens the next part);
--   bags    in the log, its work inside;
--   inside  picked up inside on this run: a drop, an item or an NPC in there, the character's level high enough to
--           take it (a quest well above the character still is: loot it now, finish it later);
--   later   not on this run, each with its reason (a level to reach, an earlier quest that cannot be had now, not known
--           to the client, past the last level the game offers it at - "closed");
--   done.
local function Kind(key, state, quest, picked, handed, dungeon)
	if state == "done" then return "done" end
	-- Finished: with the bags (the hand-in is after the run, the path's tail) - never a reason not to go in.
	if state == "turnin" then return "bags" end
	-- In the log: a delivery the prep plan hands in on the way (it opens the next part) is before the run.
	if state == "active" then return handed[key] and "before" or "bags" end
	if picked[key] then return "before" end
	if state == "available" then return StartsInside(quest) and "inside" or "before" end
	if state == "blocked" then
		-- Its first open step decides: one the plan picks up outside, or one picked up inside on this run.
		local open = G.OpenPrerequisite(key)
		if open and picked[open] then return "before" end
		local first = open and ns.Data.Quests[open]
		local openState = open and G.State(open)
		-- Picked up inside THIS dungeon (An Unholy Alliance part 2 on Razorfen Downs waits on part 1, which drops in
		-- Razorfen Kraul: not "Pick up inside" here).
		local here = first and first.start and (not first.start.c or first.start.c == dungeon.map)
		if first and here and openState ~= "active" and openState ~= "turnin" and StartsInside(first) and UnitLevel("player") >= (first.min or 0)
			and not G.OpenPrerequisite(open) then return "inside" end
	end
	return "later"
end

-- { groups = { before, bags, inside, later, done } of card entries, chains (card key -> its chain), counts, inLog
-- (quests in the log, for the ring) }. One card per chain: quests joined by their chain links are one group; its card
-- is the first step not done of its longest chain (else the last).
local function Sort(dungeon, plan)
	local picked, handed = {}, {}
	for _, step in ipairs(plan.steps) do
		for _, mark in ipairs(step.marks or {}) do
			if mark.kind == "pick" then picked[mark.key] = true elseif mark.kind == "hand" then handed[mark.key] = true end
		end
	end
	local out = { groups = {}, counts = { before = 0, bags = 0, inside = 0, later = 0, done = 0, waits = 0 }, inLog = 0 }
	local list, byKey = G.Quests(dungeon), {}
	for _, entry in ipairs(list) do
		local key = entry.key
		local state = G.State(key)
		local quest = ns.Data.Quests[key]
		entry.state, entry.kind = state, Kind(key, state, quest, picked, handed, dungeon)
		if state == "active" or state == "turnin" then out.inLog = out.inLog + 1 end
	end
	for _, entry in ipairs(list) do byKey[entry.key] = entry end
	local root = {}
	local function Find(key)
		while root[key] and root[key] ~= key do key = root[key] end
		return key
	end
	for _, entry in ipairs(list) do root[entry.key] = root[entry.key] or entry.key end
	for _, entry in ipairs(list) do
		local quest = ns.Data.Quests[entry.key]
		local links = {}
		for _, step in ipairs(G.Chain(entry.key)) do links[#links + 1] = step end
		for _, previous in ipairs(quest and quest.done or {}) do links[#links + 1] = previous end
		for _, other in ipairs(links) do
			if byKey[other] and other ~= entry.key then root[Find(other)] = Find(entry.key) end
		end
	end
	local members, order = {}, {}
	for _, entry in ipairs(list) do
		local r = Find(entry.key)
		if not members[r] then members[r] = {} order[#order + 1] = r end
		table.insert(members[r], entry)
	end
	out.chains, out.cards = {}, {}
	for _, group in ipairs({ "before", "bags", "inside", "later", "done" }) do out.groups[group] = {} end
	for _, r in ipairs(order) do
		local group = members[r]
		local longest
		for _, entry in ipairs(group) do
			local chain = G.Chain(entry.key)
			if not longest or #chain > #longest then longest = chain end
		end
		local card
		for _, step in ipairs(longest) do
			if byKey[step] and byKey[step].state ~= "done" and not card then card = byKey[step] end
		end
		if not card then
			for _, entry in ipairs(group) do if entry.state ~= "done" then card = card or entry end end
		end
		card = card or byKey[longest[#longest]] or group[#group]
		out.chains[card.key] = longest
		-- A card not counted (a Forever quest the client does not know yet) still shows, with the quests not this run.
		local where = (card.state == "info" or card.state == "unknown") and "later" or card.kind
		table.insert(out.groups[where], card)
		out.cards[#out.cards + 1] = card
		if where == "later" and card.state == "level" then out.counts.waits = out.counts.waits + 1 end
	end
	-- The counts are cards (one per chain), as the group headers and the readiness strip count them.
	for group, cards in pairs(out.groups) do out.counts[group] = #cards end
	return out
end

--------------------------------------------------------------------------------
-- Building the panel
--------------------------------------------------------------------------------

-- Our parts sit in the HIGH strata at a level counted from the panel's own (liftBase, set when the panel is made).
-- 0.70.2, in game (/fstack): the window sat at level 41, so the right inset (a direct child, asked for 10) was pushed up
-- to 41 - a child is never under its parent - while the column, cards and tree rows inside it kept 12-16: the inset's
-- painting covered every one of them and the panel looked empty. The harness has no frame levels, so it never showed.
local liftBase = 0
local function Lift(frame, level)
	frame:SetFrameStrata("HIGH")
	frame:SetFrameLevel(liftBase + level)
end

-- The window's material (2026-10-06 review, next to Blizzard's Legacy windows on Forever: "theirs is warm and
-- beautiful, ours is grey"): Legacy Challenges' own background (LegacyChallengesPageTemplate's Background,
-- Legacy-Challenge-BG) - its header band with the bronze ledge over the title line (window rows 21..TOP_Y), its warm
-- dark-brown body under it; each piece cut from one mapping of the atlas over the content area, so they meet without
-- a seam. Without the atlas: Blizzard's rock, tiled from one origin (2, 21), as before.
local LEGACY_BAND_V = 60 / 510 -- the band and its ledge: the atlas's top 60 rows of 510
local function BackPiece(frame, x1, y1, x2, y2)
	local piece = frame:CreateTexture(nil, "BACKGROUND")
	piece:SetPoint("TOPLEFT", x1, -y1)
	piece:SetSize(x2 - x1, y2 - y1)
	local u1, u2 = (x1 - 2) / (WIDE_W - 4), (x2 - 2) / (WIDE_W - 4)
	local function V(y)
		if y <= L.TOP_Y then return LEGACY_BAND_V * (y - 21) / (L.TOP_Y - 21) end
		return LEGACY_BAND_V + (1 - LEGACY_BAND_V) * (y - L.TOP_Y) / (WIDE_H - 2 - L.TOP_Y)
	end
	piece.source = A.Set(piece, "legacyBack", nil, { u1, u2, V(y1), V(y2) })
	if piece.source == "none" or piece.source == "colour" then
		piece:SetTexture(A.ROCK, "REPEAT", "REPEAT")
		piece:SetVertexColor(1, 1, 1, 1)
		piece:SetTexCoord((x1 - 2) / 256, (x2 - 2) / 256, (y1 - 21) / 256, (y2 - 21) / 256)
		piece.source = A.ROCK
	end
	return piece
end

-- An inset (InsetFrameTemplate's edges) with the Group Browser's dark painting inside, cut to its aspect.
-- InsetFrameTemplate is useParentLevel="true" (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml): the frame keeps
-- its parent's level whatever SetFrameLevel asks. 0.70.2 (in game): the inset sat at the panel's 41 over content at
-- 12-16; 0.70.3: at the panel's 41 under the backdrop's 42 - the rock covered both insets' painting and edges. So the
-- template's parent level is turned off before the lift (A.UseOwnLevel).
-- Inside: the Legacy Tree's framed content area (A.LegacyFrame: its bronze line and corner filigree, nine-sliced from
-- Legacy-Tree-Frame-background) - both insets alike, so the left tree and the right column have the same edges; the
-- template's own edges give way to it. Without that atlas: the Group Browser's painting in the template's edges.
local function Inset(panel, x, y, width, height)
	local inset = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	A.UseOwnLevel(inset)
	Lift(inset, 10)
	inset:SetPoint("TOPLEFT", x, -y)
	inset:SetSize(width, height)
	if type(inset.Bg) == "table" and inset.Bg.Hide then inset.Bg:Hide() end
	inset.painting = A.LegacyFrame(inset, width, height) or A.InsetBackground(inset, width, height)
	if inset.painting.legacy and type(inset.NineSlice) == "table" and inset.NineSlice.Hide then inset.NineSlice:Hide() end
	return inset
end

-- A clipping scroll frame with Blizzard's minimal bar right of it (2 apart), hidden when there is nothing to scroll.
local function Scroll(parent, x, y, width, height, level, fadeH)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	Lift(scroll, level or 12)
	scroll:SetClipsChildren(true)
	scroll:SetPoint("TOPLEFT", x, -y)
	scroll:SetSize(width, height)
	if type(scroll.ScrollBar) == "table" and scroll.ScrollBar.ClearAllPoints then
		local bar = scroll.ScrollBar
		-- On a frame of its own beside the scroll frame, shown with it: a scroll frame draws only inside its own rect, so
		-- its bar, which stands outside it, was there and invisible (uisim 2026-12-14; For me's list, 2026-11-18).
		local host = CreateFrame("Frame", nil, parent)
		host:SetAllPoints(scroll)
		bar:SetParent(host)
		scroll.barHost = host
		-- Counted from the scroll frame's own level (rulebook: frame levels, a child is never below its parent).
		local barLevel = scroll:GetFrameLevel() + 4
		bar:SetFrameStrata("HIGH")
		bar:SetFrameLevel(barLevel)
		-- Its parts were made by the template before the lift: each one above the bar (0.62.0 in game: only the two
		-- arrows showed, the thumb sat under the cards).
		local function Raise(frame, at)
			if at > barLevel + 4 then return end -- the bar's parts are two or three deep
			for _, child in ipairs({ frame:GetChildren() }) do
				if type(child) == "table" and child.SetFrameLevel then
					child:SetFrameStrata("HIGH")
					child:SetFrameLevel(at + 1)
					Raise(child, at + 1)
				end
			end
		end
		Raise(bar, barLevel)
		if bar.SetHideIfUnscrollable then bar:SetHideIfUnscrollable(true) end
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 2, -2)
		bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 2, 2)
	end
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(width, 1)
	scroll:SetScrollChild(child)
	-- The edges that have more: a dark fade over each (on a frame above the scroll child).
	local cover = CreateFrame("Frame", nil, parent)
	Lift(cover, (level or 12) + 3)
	cover:SetAllPoints(scroll)
	cover:SetSize(width, height)
	scroll.fadeTop = A.EdgeFade(cover, true, fadeH or L.FADE_H)
	-- (2 past the edge: the scroll frame's cut rounds to a pixel of its own, and the row of pixels the fade missed stood
	-- as a bright line along the top, report 20261214-040214)
	scroll.fadeTop:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 2)
	scroll.fadeTop:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 2)
	scroll.fadeBottom = A.EdgeFade(cover, false, fadeH or L.FADE_H)
	scroll.fadeBottom:SetPoint("BOTTOMLEFT", scroll, "BOTTOMLEFT", 0, -2)
	scroll.fadeBottom:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 0, -2)
	-- The bar and the fades stand beside the scroll frame, not in it: they come and go with it.
	local function Beside(on)
		cover:SetShown(on)
		if scroll.barHost then scroll.barHost:SetShown(on) end
	end
	hooksecurefunc(scroll, "Show", function() Beside(true) end)
	hooksecurefunc(scroll, "Hide", function() Beside(false) end)
	hooksecurefunc(scroll, "SetShown", function(_, on) Beside(on and true or false) end)
	scroll.viewH = height
	scroll:HookScript("OnVerticalScroll", function(self, offset) self:UpdateFades(offset) end)
	function scroll:UpdateFades(offset)
		offset = type(offset) == "number" and offset or (self:GetVerticalScroll() or 0)
		local most = math.max(0, (self.contentH or 0) - self.viewH)
		self.fadeTop:SetShown(offset > 0.5)
		self.fadeBottom:SetShown(offset < most - 0.5)
	end
	-- The content's height, as we laid it out (the frame's own range is not updated yet right after a layout).
	function scroll:SetContentHeight(h)
		self.contentH = h
		child:SetHeight(math.max(1, h))
		local most = math.max(0, h - self.viewH)
		if (self:GetVerticalScroll() or 0) > most then self:SetVerticalScroll(most) end
		self:UpdateFades()
	end
	return scroll, child
end

-- A view tab at the top of the right column (Quests / Tips).
local SetView -- below
local function NewViewTab(panel, view, text, x)
	local tab = A.TopTab(panel, L.TAB_H)
	-- Over the card list and its bar (14..~22): a chain card scrolled up under the tab took the Path click (report
	-- 20261124-063647: mouse-down at the Path tab landed on DungeonsFinder.lua:2306, the view went back to Quests).
	Lift(tab, 30)
	tab.view = view
	tab:SetWidth(L.TAB_WIDTHS[view])
	tab:SetSize(L.TAB_WIDTHS[view], L.TAB_H)
	tab:SetPoint("TOPLEFT", x, -(L.TOP_Y - L.TAB_H))
	tab.text:SetText(text)
	tab:SetScript("OnClick", Guard(function(self) SetView(panel, self.view, true) end))
	return tab
end

--------------------------------------------------------------------------------
-- The tree: Too low (folded) / For your level (open) / Later (folded); the fold states for this session
--------------------------------------------------------------------------------

-- "Later", not "Too high": a dungeon is never judged out of reach (the user's rule: never discourage a quest the game
-- lets you take).
-- Wave 5: "Raids" last (Forever's first raids, their opening date in the count column), its rows from
-- Data/RaidPlans.lua (panel.raidRows), only with Guide > Dungeon runs' Not open yet on.
local SECTIONS = { { key = "low", title = "Too low" }, { key = "now", title = "For your level" }, { key = "high", title = "Later" },
	{ key = "raids", title = "Raids" } }
local LayoutList, SelectDungeon, SelectSpecial -- below
local function Searching() return ns.DungeonLoot ~= nil and #ns.DungeonLoot.State().query >= 2 end -- (Dungeon loot's search)

-- The fold (2026-10-06 review: "smoother, catchier"), as accordions are animated now (Material 3's expand, Radix /
-- Framer accordions): the height change and the content are two layers of one motion. Unfolding (320 ms): what is
-- below glides down on ease-out-quint, the rows drop in from 8 units up with a fade, 28 ms apart (8 at most), each
-- shown only while the header below has made room for it (nothing overlaps; the tree clips). Folding (300 ms): the
-- rows lift away 6 units and fade, the last one first, then what is below glides up after them; a row the header
-- below has reached is gone. The +/- cross-fade (120 ms). ns.Motion.Run underneath (A.Timeline); Reduce motion and
-- combat: the end state at once.
local FOLD = {
	OPEN_TOTAL = 0.32, CLOSE_TOTAL = 0.30,
	OPEN_MOVE = 0.30, ROW_FROM = 0.05, ROW_GAP = 0.028, ROW_IN = 0.2, ROW_DROP = 8, STAGGER_MAX = 8,
	CLOSE_ROWS = 0.04, ROW_OUT = 0.12, ROW_LIFT = 6, CLOSE_MOVE_FROM = 0.06, CLOSE_MOVE = 0.24,
	ICON = 0.12, INSTANCE = 0.24,
}
local EaseQuint = A.Bezier(0.22, 1, 0.36, 1) -- ease-out-quint
local function EaseCubic(t) return 1 - (1 - t) ^ 3 end

do
-- (Until 0.99.623 a quest to take or in the log put a dungeon under For your level whatever its range: the 2026-10-06
-- review's rule for Uldaman, narrowed 2026-12-04 and 2026-12-08 to a quest in the log for an outgrown one.)
-- 0.99.518 (report 20261214-040214, a level 1: "..."): below every
-- dungeon the next one ahead with quests for your faction is For your level - the one the window opens on (G.Best).
-- 0.99.624 (report 20261224-011546, a level 41 with twelve dungeons under For your level, Wailing Caverns 15-24 to
-- Sunken Temple 50-60: "..."): the
-- level range alone files a dungeon, as the row's own "37-46" says - a quest to take or in the log no longer moves it.
local function OwnSection(dungeon)
	local level = UnitLevel("player") or 1
	if level < (dungeon.min or 0) then return "high" end
	if (dungeon.max or 0) > 0 and level > dungeon.max then return "low" end
	return "now" -- (also one not open yet, Forever's "Soon": in the character's range)
end
local nextAt, nextUp -- worked out once a frame: a draw files every dungeon
local function NextUp()
	local now = GetTime()
	if nextAt == now then return nextUp end
	nextAt, nextUp = now, nil
	local any
	for _, dungeon in ipairs(G.All()) do
		if OwnSection(dungeon) == "now" then nextUp = nil return nil end
		if G.Fit(dungeon) == "soon" then
			if not any or dungeon.min < any.min then any = dungeon end
			if #G.Quests(dungeon) > 0 and (not nextUp or dungeon.min < nextUp.min) then nextUp = dungeon end
		end
	end
	nextUp = nextUp or any
	return nextUp
end
-- Dungeon loot files a dungeon by its level range alone: a quest in the log says nothing about its loot (report
-- 20261223-170805, a level 60: Ruins of Lordaeron, 15-22, stood under For your level - The New Plague was in the log).
-- Below every dungeon the nearest one ahead is For your level, as in Dungeon quests (0.99.518, a level 1: "make the for
-- your level work properly for all levels"); worked out once a frame.
local lootNextAt, lootNext
local function LootNext()
	local now = GetTime()
	if lootNextAt == now then return lootNext end
	lootNextAt, lootNext = now, nil
	local level = UnitLevel("player") or 1
	local ahead
	for _, dungeon in ipairs(G.All()) do
		local min, max = dungeon.min or 0, dungeon.max or 0
		if level >= min and not (max > 0 and level > max) then return nil end
		if level < min and (not ahead or min < (ahead.min or 0)) then ahead = dungeon end
	end
	lootNext = ahead
	return ahead
end
local function LootSection(dungeon)
	local level = UnitLevel("player") or 1
	if level < (dungeon.min or 0) then return LootNext() == dungeon and "now" or "high" end
	if (dungeon.max or 0) > 0 and level > dungeon.max then return "low" end
	return "now"
end
function SectionOf(dungeon)
	if S.mode == "loot" then return LootSection(dungeon) end
	local section = OwnSection(dungeon)
	if section == "high" and NextUp() == dungeon then return "now" end
	return section
end

-- The dungeon the window opens on: G.Best's; one that would stand folded under Later gives way to the first that is For
-- your level - unless one of its quests can be taken or is in the log (0.99.624: the sections go by the level range
-- alone, what the window opens on is as before: until then such a quest filed the dungeon under For your level, so a
-- level 42 with a Maraudon quest in the log opened on Maraudon, 46-55, and still does).
-- TakeableNow: a quest of the dungeon the character can take or has now. One that starts inside the dungeon does not
-- count while it is only available (2026-10-06 review: Blackrock Depths' level-1 Rocknot's Ale, quest 4295, starts in
-- the Grim Guzzler: being able to take it in there says nothing about the run).
local function TakeableNow(dungeon)
	for _, entry in ipairs(G.Quests(dungeon)) do
		local state = G.State(entry.key)
		if state == "active" or state == "turnin" then return true end
		if state == "available" and not StartsInside(ns.Data.Quests[entry.key]) then return true end
	end
	return false
end
function OpeningOn()
	local best = G.Best()
	local dungeon = G.All()[best]
	if SectionOf(dungeon) ~= "high" or TakeableNow(dungeon) then return best end
	for index, dungeon in ipairs(G.All()) do if SectionOf(dungeon) == "now" then return index end end
	return best
end
end

local function DungeonRowEnter(row)
	A.HoverFade(row, row.hover, true, 0.35)
	local dungeon = G.All()[row.index]
	if not dungeon then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(dungeon.name, 1, 0.82, 0)
	GameTooltip:AddLine(G.LevelRange(dungeon), 1, 1, 1)
	if dungeon.forever then
		GameTooltip:AddLine(dungeon.open and "New in Forever" or "New in Forever, not open yet", 0.5, 0.5, 0.5)
	end
	if S.mode == "loot" and ns.DungeonLoot then
		if dungeon.zone then GameTooltip:AddLine(dungeon.zone, 0.8, 0.8, 0.8) end
		local Runs = ns.DungeonRuns
		local run = Runs and RunsOpt("thisRun") and Runs.Here() == dungeon.key and Runs.ProgressText(dungeon.key)
		if run then GameTooltip:AddLine("This run: " .. run, A.GREEN[1], A.GREEN[2], A.GREEN[3]) end
		ns.DungeonLoot.TipLines(dungeon)
		GameTooltip:Show()
		return
	end
	local done, total = G.Progress(dungeon)
	if total > 0 then GameTooltip:AddLine(("%d of %d quests done"):format(done, total), 0.5, 0.5, 0.5) end
	GameTooltip:Show()
end

local function DungeonRowLeave(row)
	A.HoverFade(row, row.hover, false)
	HideTip(row)
end

-- A dungeon in the tree: Legacy's left sub-tab, the name, the level range in its difficulty colour, the quest mark and
-- the done count; under the pointer the selected art at 0.35. The chosen row's art is one texture that slides
-- (PlaceTreeSel), between the rows' art and their words (frame levels: row, selection, words).
local function NewDungeonRow(panel, index)
	local row = CreateFrame("Button", nil, panel.listChild)
	row:SetSize(L.ROW_W, L.ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row:SetFrameLevel(panel.treeBase)
	row.index = index
	row.base = A.Texture(row, "BACKGROUND", "treeRow")
	row.base:SetAllPoints()
	row.hover = A.Texture(row, "BACKGROUND", "treeSel", 1)
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	local top = CreateFrame("Frame", nil, row)
	top:SetAllPoints()
	top:SetSize(L.ROW_W, L.ROW_H)
	top:SetFrameLevel(panel.treeBase + 2)
	row.top = top
	row.name = Font(top, "OVERLAY", "GameFontHighlight", 13)
	row.range = Font(top, "OVERLAY", "GameFontHighlightSmall", 11)
	row.range:SetJustifyH("RIGHT")
	row.progress = Font(top, "OVERLAY", "GameFontHighlightSmall", 11)
	row.progress:SetJustifyH("RIGHT")
	-- "soon" (a Forever dungeon not open yet): just before the range, which keeps its column (LayoutSoon).
	row.soon = Font(top, "OVERLAY", "GameFontHighlightSmall", 11)
	row.soon:SetJustifyH("RIGHT")
	row.soon:Hide()
	-- Something to do there now: the quest map's "!" (a quest to pick up outside) or "?" (one ready to hand in).
	row.mark = top:CreateTexture(nil, "OVERLAY")
	row.mark:Hide()
	row.tick = A.Texture(top, "OVERLAY", "check")
	row.tick:SetSize(16, 14)
	row.tick:SetPoint("RIGHT", row, "LEFT", L.COUNT_X + L.COUNT_W - 4, 0)
	row.tick:SetDesaturated(true)
	row.tick:Hide()
	-- You are in this dungeon (wave 5): a 5-unit GREEN dot in a dark edge after the name.
	row.hereEdge = A.Solid(top, "OVERLAY", 0, 0, 0, 1)
	row.hereEdge:SetSize(7, 7)
	row.hereEdge:Hide()
	row.here = A.Solid(top, "OVERLAY", A.GREEN[1], A.GREEN[2], A.GREEN[3], 1, 1)
	row.here:SetSize(5, 5)
	row.here:SetPoint("CENTER", row.hereEdge, "CENTER", 0, 0)
	row.here:Hide()
	row:SetScript("OnEnter", Guard(DungeonRowEnter))
	row:SetScript("OnLeave", Guard(DungeonRowLeave))
	row:SetScript("OnClick", Guard(function(self)
		if ns.DungeonLootTree and ns.DungeonLootTree.Toggle(panel, self) then return end -- (the open one: its bosses fold)
		SelectDungeon(panel.finder, self.index)
	end))
	return row
end

-- A raid's opening date (Data/RaidPlans.lua date, ISO): "9 Dec" for the tree's count column and "9 December 2026" for
-- its page; nil, nil when no date is announced.
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
local function RaidDate(plan)
	local y, m, d = tostring(type(plan) == "table" and plan.date or ""):match("^(%d+)-(%d+)-(%d+)$")
	m = tonumber(m)
	if not (y and m and MONTHS[m]) then return nil, nil end
	return ("%d %s"):format(tonumber(d), MONTHS[m]:sub(1, 3)), ("%d %s %s"):format(tonumber(d), MONTHS[m], y)
end

-- True from a raid's opening day on, by your own calendar (0.99.460: the user, 2026-12-09, on Onyxia's Lair still
-- reading "..." that afternoon: "open here"). The hour differs per region and is not in the data.
local function RaidOpened(plan)
	local day = type(plan) == "table" and plan.date
	if type(day) ~= "string" or not day:match("^%d+-%d+-%d+$") then return false end
	return date("%Y-%m-%d") >= day
end

-- A calendar date as the panel writes it: "6 Oct" (and "21:33" as the second value).
local function DayText(seconds)
	if type(seconds) ~= "number" then return "-", "" end
	return ("%d %s"):format(tonumber(date("%d", seconds)), date("%b", seconds)), date("%H:%M", seconds)
end

local function RaidPlan(key)
	for _, plan in ipairs(ns.Data.RaidPlans or {}) do if plan.key == key then return plan end end
end

-- Recent runs (wave 5): the first row of the tree, as wide as a section header, the last run's date at its right.
local function NewRecentRow(panel)
	local row = NewDungeonRow(panel, 0)
	row.index = nil
	row.special = "recent"
	row.rowX, row.rowW = 0, L.RECENT_W
	row:SetSize(L.RECENT_W, L.ROW_H)
	row.top:SetSize(L.RECENT_W, L.ROW_H)
	row:SetScript("OnEnter", Guard(function(self)
		A.HoverFade(self, self.hover, true, 0.35)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Recent runs", 1, 0.82, 0)
		GameTooltip:AddLine("Your last kills and drops in every dungeon, with the group and the rolls.", 1, 1, 1, true)
		GameTooltip:Show()
	end))
	row:SetScript("OnClick", Guard(function() SelectSpecial(panel.finder, "recent") end))
	return row
end

-- A raid of Data/RaidPlans.lua in the Raids group: its name, its level where the classic data has it, the opening date.
local function NewRaidRow(panel, plan)
	local row = NewDungeonRow(panel, 0)
	row.index = nil
	row.special = "raid:" .. plan.key
	row.raidKey = plan.key
	row.section = "raids"
	row.rowX, row.rowW = L.ROW_X, L.ROW_W
	row:SetScript("OnEnter", Guard(function(self)
		A.HoverFade(self, self.hover, true, 0.35)
		local p = RaidPlan(self.raidKey)
		local raid = ns.DungeonLoot and ns.DungeonLoot.Raid and ns.DungeonLoot.Raid(self.raidKey)
		if not (p or raid) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText((p or raid).name, 1, 0.82, 0)
		if S.mode == "loot" and raid then
			if not raid.world then GameTooltip:AddLine(("Raid, %d players"):format(raid.size), 1, 1, 1) end
			if not raid.open then GameTooltip:AddLine("Not open on Forever yet. This is its loot in Classic.", 0.62, 0.62, 0.62, true) end
			ns.DungeonLoot.TipLines(raid)
			GameTooltip:Show()
			return
		end
		if p.size then GameTooltip:AddLine(("Raid, %d players"):format(p.size), 1, 1, 1) end
		local _, long = RaidDate(p)
		GameTooltip:AddLine(long and ((RaidOpened(p) and "Open since " or "Opens ") .. long) or "Opening date not announced", 0.62, 0.62, 0.62)
		GameTooltip:Show()
	end))
	row:SetScript("OnClick", Guard(function(self)
		if ns.DungeonLootTree and ns.DungeonLootTree.Toggle(panel, self) then return end
		SelectSpecial(panel.finder, self.special)
	end))
	return row
end

-- A tree row's columns: the name (cut with "..." when long, the tooltip has it), the range right-aligned on its column,
-- the count right-aligned at the end. row.line2 = { nameX, nameW, rangeX, rangeW, countX, countW, right } is what
-- docs/harness/dungeons.lua checks: nothing overlaps.
-- The name whole in its room (2026-11-24, the user: "..."): a
-- longer name is drawn smaller.
-- Returns whether it fits now.
local Fit = ns.Widgets.FitText
local function FitName(row) Fit(row.name) end

local function LayoutListLine(row)
	row.name:ClearAllPoints()
	row.name:SetPoint("TOPLEFT", row, "TOPLEFT", L.NAME_X, -8)
	row.name:SetWidth(L.NAME_W)
	row.name.cutWithTip = true -- the row's tooltip names the dungeon whole
	row.range:ClearAllPoints()
	row.range:SetPoint("TOPLEFT", row, "TOPLEFT", L.RANGE_X, -9)
	row.range:SetWidth(L.RANGE_W)
	row.progress:ClearAllPoints()
	row.progress:SetPoint("TOPLEFT", row, "TOPLEFT", L.COUNT_X, -9)
	row.progress:SetWidth(L.COUNT_W)
	row.line2 = { nameX = L.NAME_X, nameW = L.NAME_W, rangeX = L.RANGE_X, rangeW = L.RANGE_W, countX = L.COUNT_X, countW = L.COUNT_W,
		right = L.COUNT_X + L.COUNT_W }
end

-- Nothing in the count column (Dungeon loot without a wishlist count or a search hit; report 2026-10-11 044350: the
-- range sat right after a name cut to "Excavation Site: W..."): the range right-aligned at the row's end, the name the
-- rest up to 8 before its column (cut only when still too long, the row's tooltip has it whole). countW 0: no count
-- column.
local function LayoutRangeAtEnd(row)
	local right = L.COUNT_X + L.COUNT_W
	local rangeW = L.RANGE_W -- right-justified in it: "26-31" at the row's end
	local rangeX = right - rangeW
	row.range:ClearAllPoints()
	row.range:SetPoint("TOPLEFT", row, "TOPLEFT", rangeX, -9)
	row.range:SetWidth(rangeW)
	local nameW = rangeX - 8 - L.NAME_X
	row.name:SetWidth(nameW)
	row.line2 = { nameX = L.NAME_X, nameW = nameW, rangeX = rangeX, rangeW = rangeW, countX = right, countW = 0, right = right }
end

-- Dungeon loot: one text at the row's end ("12 items", "2 / 9", "40 players"), the name whatever is left.
local END_W = 70
local function LayoutEnd(row)
	local right = L.COUNT_X + L.COUNT_W
	row.progress:ClearAllPoints()
	row.progress:SetPoint("TOPLEFT", row, "TOPLEFT", right - END_W, -9)
	row.progress:SetWidth(END_W)
	local nameW = right - END_W - 8 - L.NAME_X
	row.name:SetWidth(nameW)
	row.line2 = { nameX = L.NAME_X, nameW = nameW, rangeX = right - END_W, rangeW = 0, countX = right - END_W, countW = END_W, right = right }
end

-- "soon" just before the range (report 20261013-184849: "..." - the word had the count column and pushed the range out of its place). The range stays where the
-- row's layout put it (right-justified: its text ends at rangeX + rangeW); the name gives way.
local SOON_GAP = 5
local function LayoutSoon(row)
	local R = row.line2
	local rangeLeft = R.rangeX + R.rangeW - A.TextWidth(row.range)
	row.soon:SetWidth(0) -- measured unbounded, then given its width
	local soonW = math.ceil(row.soon:GetUnboundedStringWidth() or A.TextWidth(row.soon))
	local soonX = rangeLeft - SOON_GAP - (soonW + 4)
	row.soon:ClearAllPoints()
	row.soon:SetPoint("TOPLEFT", row, "TOPLEFT", soonX, -9)
	row.soon:SetWidth(soonW + 4)
	local nameW = math.min(R.nameW, soonX - 8 - R.nameX)
	row.name:SetWidth(nameW)
	R.nameW, R.soonX, R.soonW = nameW, soonX, soonW + 4
end

-- A category header as Legacy Challenges' (common-button-list-collapseexpand, three-sliced; the gold name, the count
-- in grey, Legacy's plus / minus at the right).
local function NewSectionHead(panel, section)
	local head = CreateFrame("Button", nil, panel.listChild)
	head:SetSize(L.HEAD_W, L.HEAD_H)
	head:SetFrameLevel(panel.treeBase + 2)
	head.key = section.key
	head.art = A.Sliced(head, "BACKGROUND", 0, "head")
	head.hover = A.Sliced(head, "HIGHLIGHT", 0, "head")
	head.hover:SetBlendMode("ADD")
	head.hover:SetAlpha(0.35)
	head.label = Font(head, "ARTWORK", "GameFontNormal", 13)
	head.label:SetPoint("TOPLEFT", 10, -7)
	head.label:SetText(section.title)
	head.count = Font(head, "ARTWORK", "GameFontDisableSmall", 11)
	head.count:SetPoint("LEFT", head.label, "RIGHT", 6, -1)
	head.ExpandIcon = A.Texture(head, "ARTWORK", "plus")
	head.ExpandIcon:SetSize(13, 13)
	head.ExpandIcon:SetPoint("TOPLEFT", 226, -6)
	head.CollapseIcon = A.Texture(head, "ARTWORK", "minus")
	head.CollapseIcon:SetSize(13, 4)
	head.CollapseIcon:SetPoint("TOPLEFT", 226, -11)
	-- Every section folds (2026-10-06 review: "For your level" with a ! in it could not be folded - the old rule that
	-- kept such a section open is gone). A fold started while one runs takes over from where things are.
	head:SetScript("OnClick", Guard(function(self)
		local key = self.key
		local open = not S.sections[key]
		local before = panel.listPlaces or LayoutList(panel, nil, true)
		S.sections[key] = open
		A.Timeline(panel.listChild, "section", open and FOLD.OPEN_TOTAL or FOLD.CLOSE_TOTAL, function(seconds)
			LayoutList(panel, { key = key, opening = open, seconds = seconds, before = before })
		end, function()
			LayoutList(panel)
		end)
	end))
	return head
end

-- Places the section headers and the rows under them; returns the places { [frame] = y } without placing anything
-- when measure is set. anim = { key, opening, seconds, before } while a section folds or unfolds (FOLD above).
-- row.listY / head.listY are the offsets from the list's top (docs/harness/dungeons.lua checks them); panel.listPlaces
-- is where everything is right now (a fold started mid-fold starts from there).
function LayoutList(panel, anim, measure)
	-- At the level cap the Raids group starts open (report 2026-12-04: "show the raids maximized when you are 60");
	-- decided once, at the first layout, and the player's own folds after that.
	if not S.raidsDecided then
		S.raidsDecided = true
		if (UnitLevel("player") or 0) >= 60 then S.sections.raids = true end
	end
	local bySection = {}
	for _, section in ipairs(SECTIONS) do bySection[section.key] = {} end
	for index, dungeon in ipairs(G.All()) do
		local row = panel.dungeonRows[index]
		-- DrawList files each row (SectionOf asks every quest's state; not once per frame of a fold).
		row.section = row.section or SectionOf(dungeon)
		table.insert(bySection[row.section], row)
	end
	-- The Raids group (wave 5): its rows only with the option on; off, they are gone.
	-- (Dungeon loot lists every raid whose loot is known, whatever that switch says.)
	local raidsOn = RaidsOn()
	for _, row in ipairs(panel.raidRows or {}) do
		local on
		if S.mode == "loot" then on = row.hasLoot else on = raidsOn and row.hasPlan end
		if on then
			table.insert(bySection.raids, row)
		else
			row:Hide()
			row.listY = nil
		end
	end
	for _, section in ipairs(SECTIONS) do panel.sectionHeads[section.key].locked = nil end
	-- Dungeon loot: the open instance's bosses under its row (DungeonLootTree.lua). Drawn by DrawList; only placed here.
	local Tree = ns.DungeonLootTree
	local openRow, block = panel.openRow, panel.openBlock
	if not (Tree and openRow and block and S.mode == "loot") then openRow, block = nil, nil end
	-- Where everything ends up (the fold states as they are now). Recent runs first, never folding or moving.
	local places, y = {}, 0
	local recent = panel.recentRow
	if recent then
		local on = RecentOn()
		recent:SetShown(on)
		recent.listY = on and 0 or nil
		if on and not measure then
			recent:ClearAllPoints()
			recent:SetPoint("TOPLEFT", 0, 0)
			recent:SetAlpha(1)
		end
		if on then y = L.ROW_STEP + L.RECENT_GAP end
	end
	for _, section in ipairs(SECTIONS) do
		local rows = bySection[section.key]
		if #rows > 0 then
			places[panel.sectionHeads[section.key]] = y
			y = y + L.HEAD_STEP
			if S.sections[section.key] then
				for _, row in ipairs(rows) do
					places[row] = y
					y = y + L.ROW_STEP
					if row == openRow then y = y + block.height end
				end
			end
			y = y + L.SECTION_GAP
		end
	end
	if measure then return places end
	local height = Tree and Tree.EndHeight(places, openRow, block, y) or y
	local moving = anim and bySection[anim.key] or nil
	local before = anim and anim.before or {}
	local s = anim and anim.seconds or 0
	local move = 1
	if anim and anim.instance then
		move = EaseQuint(A.Part(s, 0, FOLD.INSTANCE)) -- another instance opened: every row glides to its new place
	elseif anim then
		move = anim.opening and EaseQuint(A.Part(s, 0, FOLD.OPEN_MOVE)) or EaseQuint(A.Part(s, FOLD.CLOSE_MOVE_FROM, FOLD.CLOSE_MOVE))
	end
	-- The first thing below the moving section, where it is now: a row of the moving section shows only above it.
	local belowY
	if anim then
		local after = false
		for _, section in ipairs(SECTIONS) do
			if section.key == anim.key then after = true
			elseif after and #bySection[section.key] > 0 and not belowY then
				local head = panel.sectionHeads[section.key]
				belowY = A.Lerp(before[head] or places[head], places[head], move)
			end
		end
	end
	local now = {}
	for _, section in ipairs(SECTIONS) do
		local head, rows = panel.sectionHeads[section.key], bySection[section.key]
		head:SetShown(#rows > 0)
		head.rows = #rows
		local open = S.sections[section.key] and true or false
		-- The +/- cross-fade on the header that was clicked.
		local iconP = (anim and anim.key == section.key) and A.Part(s, 0, FOLD.ICON) or 1
		head.CollapseIcon:SetShown(open or iconP < 1)
		head.ExpandIcon:SetShown(not open or iconP < 1)
		head.CollapseIcon:SetAlpha(open and iconP or (1 - iconP))
		head.ExpandIcon:SetAlpha(open and (1 - iconP) or iconP)
		head.count:SetText(("(%d)"):format(#rows))
		if #rows > 0 then
			local hy = places[head]
			if anim then hy = A.Lerp(before[head] or hy, hy, move) end
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", 0, -hy)
			head.listY = hy
			now[head] = hy
		end
		local n = #rows
		for i, row in ipairs(rows) do
			local ry = places[row]
			local rest = row.restAlpha or 1
			if anim and rows == moving then
				if anim.opening then
					-- In from 8 units up, fading, staggered; only once the header below has made room.
					local p = A.Part(s, FOLD.ROW_FROM + FOLD.ROW_GAP * math.min(i - 1, FOLD.STAGGER_MAX), FOLD.ROW_IN)
					ry = places[row] - FOLD.ROW_DROP * (1 - EaseQuint(p))
					local room = (belowY or math.huge) - (ry + L.ROW_H)
					row:SetShown(true)
					row:SetAlpha(room >= -0.5 and rest * EaseCubic(p) or 0)
				else
					-- Away up and out, the last row first; gone once the header below reaches it.
					local from = before[row]
					local j = n - i
					local p = A.Part(s, FOLD.CLOSE_ROWS * (n > 1 and j / (n - 1) or 0), FOLD.ROW_OUT)
					ry = from and (from - FOLD.ROW_LIFT * EaseCubic(p)) or nil
					local alpha = 1 - p * p
					local room = ry and ((belowY or math.huge) - (ry + L.ROW_H)) or -1
					row:SetShown(ry ~= nil and alpha > 0 and room >= -0.5)
					row:SetAlpha(rest * alpha)
				end
			elseif ry and anim then
				ry = A.Lerp(before[row] or ry, ry, move)
				row:SetShown(true)
				row:SetAlpha(rest)
			else
				row:SetShown(ry ~= nil)
				row:SetAlpha(rest)
			end
			if ry then
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", L.ROW_X, -ry)
				if row:IsShown() then now[row] = ry end
			end
			row.listY = (ry and (not anim or rows ~= moving or anim.opening)) and ry or nil
			if row == openRow then
				-- Its block hangs under it; in a fold it shows only while the header below leaves it room.
				local shown = row:IsShown() and ry ~= nil
				if shown and rows == moving then shown = ((belowY or math.huge) - (ry + L.ROW_STEP + block.height)) >= -0.5 end
				if shown then Tree.Place(block, ry + L.ROW_STEP, anim and anim.instance and move or 1, row:GetAlpha()) else block:Hide() end
			end
		end
	end
	panel.listPlaces = now
	panel.listHeight = height
	panel.listScroll:SetContentHeight(height)
	PlaceTreeSel(panel)
	if Tree then
		if not anim then Tree.Settle(panel) end
		Tree.Snap(panel)
		Tree.Pin(panel)
	end
end

-- What change does to the list, seen as one motion: every row glides from where it was to where it goes (240 ms), the
-- opened block unfolds under its row. At once in combat and with Reduce motion.
local function GlideList(panel, change)
	local before, at = panel.listPlaces, panel.listScroll:GetVerticalScroll() or 0
	A.Stop(panel.listChild, "section")
	change()
	if A.Quiet() or not before then return end
	local moved = (panel.listScroll:GetVerticalScroll() or 0) - at
	local from = {}
	for frame, y in pairs(before) do from[frame] = y + moved end
	A.Timeline(panel.listChild, "section", FOLD.INSTANCE, function(seconds)
		LayoutList(panel, { instance = true, seconds = seconds, before = from })
	end, function() LayoutList(panel) end)
end

-- The chosen row's art (Legacy's selected sub-tab): on the chosen row; from fromY it slides there in 140 ms. Hidden
-- while the chosen row is folded away.
-- The tree row of the chosen special page (Recent runs, a raid), or nil.
local function SpecialRow(panel)
	if S.special == "recent" then return panel.recentRow end
	local key = type(S.special) == "string" and S.special:match("^raid:(.+)$")
	return key and panel.raidRowsByKey and panel.raidRowsByKey[key] or nil
end

function PlaceTreeSel(panel, fromY)
	local sel = panel.treeSel
	local row
	if S.special then row = SpecialRow(panel) else row = S.selected and panel.dungeonRows[S.selected] end
	if S.mode == "loot" and ((row and row == panel.openRow) or Searching()) then row = nil end -- (open: its name is gold, the bar is on the boss)
	if not (row and row.listY and row:IsShown()) then
		sel:Hide()
		sel.y = nil
		return
	end
	local toY = row.listY
	-- Recent runs is as wide as a header (at 0); every other row 244 at 6.
	local x, w = row.rowX or L.ROW_X, row.rowW or L.ROW_W
	sel:SetSize(w, L.ROW_H)
	sel:Show()
	local function At(y)
		sel.y = y
		sel:ClearAllPoints()
		sel:SetPoint("TOPLEFT", x, -y) -- sub-unit places are fine: the glide stays smooth
	end
	-- A redraw while it glides to this same row (the dungeon's draw redraws the tree): it glides on, never snaps.
	if not fromY and sel.sliding and sel.toY == toY then return end
	-- 2026-10-11 report ("choppy, too fast and ugly"): 140 ms linear lost half its frames to the redraw that starts with
	-- it. Now 260 ms, a cubic ease in and out, and never more than 1/30 s a frame (Motion's maxStep): a heavy first
	-- frame slows it for a frame instead of making it jump. A glide turned around half way starts from where it is.
	-- Reduce motion: there at once (Motion.Tween does it); a click in combat still glides (it is the click's answer).
	local Motion = ns.Motion
	if sel.sliding and sel.y then fromY = sel.y end
	if fromY and fromY ~= toY and Motion and Motion.Run and not Motion.reduced then
		sel.toY = toY
		sel.sliding = true
		Motion.Run(sel, "slide", 0.26, 0, function(t) At(A.Lerp(fromY, toY, t)) end, function()
			sel.sliding = nil
			At(toY)
		end, A.EaseInOut, 1 / 30)
	else
		if Motion and Motion.Stop then Motion.Stop(sel, "slide") end
		sel.sliding, sel.toY = nil, toY
		At(toY)
	end
end

-- The list scrolled so a row is in sight, when its section is open (a folded section stays folded).
function ScrollToRow(panel, index)
	if not ns.DungeonLootTree then return end
	if S.mode == "loot" and panel.openRow then ns.DungeonLootTree.Reveal(panel) return end
	local row = panel.dungeonRows[index]
	if not (row and row.listY and row:IsShown()) then return end
	ns.DungeonLootTree.ScrollTo(panel, math.max(0, row.listY - L.ROW_STEP)) -- (a place where no row is cut)
end

--------------------------------------------------------------------------------
-- The banner: the Who list's stone header, the dungeon's Encounter Journal painting fading in from the right at 1:1,
-- the name and its line, the progress ring in Legacy's level circle
--------------------------------------------------------------------------------

-- One of the banner's two painting layers (cross-fading): the painting's left 140 units fading in (a second texture
-- with SetGradient), the rest whole.
local function NewPaintingLayer(header)
	local layer = CreateFrame("Frame", nil, header)
	layer:SetPoint("TOPLEFT", L.ART_X, 0)
	layer:SetSize(L.ART_W, L.BANNER_H)
	layer.fade = layer:CreateTexture(nil, "ARTWORK")
	layer.fade:SetPoint("TOPLEFT", 0, 0)
	layer.fade:SetSize(L.ART_FADE, L.BANNER_H)
	layer.whole = layer:CreateTexture(nil, "ARTWORK")
	layer.whole:SetPoint("TOPLEFT", L.ART_FADE, 0)
	layer.whole:SetSize(L.ART_W - L.ART_FADE, L.BANNER_H)
	layer:SetAlpha(0)
	return layer
end

-- Paints a layer with the dungeon's art; false when the client has none (Forever's own dungeons): stone only.
local function PaintLayer(layer, dungeon)
	local file = EJFile(dungeon)
	if not file or layer.whole:SetTexture(file) == false then
		layer.file = nil
		return false
	end
	layer.fade:SetTexture(file)
	local y = EJ_Y[dungeon.key] or 200
	-- (the picture is 378 wide in its 512 file, from 4: 350 of it drawn as wide as the place, 1.34 times its size)
	local k = L.ART_W / 350
	local x0, x1, x2 = 16, 16 + L.ART_FADE / k, 366
	local top = y + L.BANNER_H * (1 - 1 / k) / 2
	local bottom = top + L.BANNER_H / k
	layer.fade:SetTexCoord(x0 / 512, x1 / 512, top / 512, bottom / 512)
	layer.whole:SetTexCoord(x1 / 512, x2 / 512, top / 512, bottom / 512)
	if layer.fade.SetGradient and CreateColor then
		pcall(layer.fade.SetGradient, layer.fade, "HORIZONTAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 1))
	end
	layer.file = file
	return true
end

local function NewWords(header)
	local words = CreateFrame("Frame", nil, header)
	words:SetAllPoints()
	words:SetSize(L.BANNER_W, L.BANNER_H)
	words.name = Font(words, "OVERLAY", "GameFontNormalLarge", 18)
	words.name:SetPoint("TOPLEFT", 14, -12)
	words.name:SetWidth(L.BANNER_W - 14 - 80)
	words.line = Font(words, "OVERLAY", "GameFontHighlightSmall", 11)
	words.line:SetPoint("TOPLEFT", 14, -38)
	words.line:SetWidth(L.BANNER_W - 14 - 80)
	A.Color(words.line, A.HI)
	words:SetAlpha(0)
	return words
end

-- The progress ring (option A): 56 x 56 in Legacy's level circle; inside, 46 across, the track (RingFill at white
-- 0.16) and one Cooldown per state on RingFill (CooldownFrame_SetDisplayAsPercentage, no edge, no bling): in your
-- log gold, done GREEN over it. The count in NumberFontNormal: done, and "/total" smaller in grey.
local function NewCooldown(ring, r, g, b)
	local ok, cd = pcall(CreateFrame, "Cooldown", nil, ring)
	if not ok or type(cd) ~= "table" then return nil end
	cd:SetSize(L.RING_INNER, L.RING_INNER)
	cd:SetPoint("CENTER")
	if cd.SetSwipeTexture then cd:SetSwipeTexture(A.FILE.ringFill) end
	if cd.SetSwipeColor then cd:SetSwipeColor(r, g, b, 1) end
	if cd.SetDrawEdge then cd:SetDrawEdge(false) end
	if cd.SetDrawBling then cd:SetDrawBling(false) end
	if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end
	if cd.SetReverse then cd:SetReverse(true) end -- the swept share filled, clockwise from the top
	if cd.EnableMouse then cd:EnableMouse(false) end
	return cd
end

local function SetShare(cd, share)
	if not cd then return end
	cd.share = share
	if CooldownFrame_SetDisplayAsPercentage then pcall(CooldownFrame_SetDisplayAsPercentage, cd, A.Clamp01(share)) end
end

local function NewRing(header)
	local ring = CreateFrame("Frame", nil, header)
	ring:SetSize(L.RING, L.RING)
	ring:SetPoint("TOPRIGHT", -8, -6)
	ring:SetFrameLevel(header:GetFrameLevel() + 4) -- before its parts are made: they stack above it
	ring.circle = A.Texture(ring, "BACKGROUND", "levelCircle")
	ring.circle:SetAllPoints()
	ring.track = A.Texture(ring, "BORDER", "ringFill")
	ring.track:SetSize(L.RING_INNER, L.RING_INNER)
	ring.track:SetPoint("CENTER")
	ring.track:SetVertexColor(1, 1, 1, 0.16)
	ring.have = NewCooldown(ring, 1, 0.82, 0)
	ring.done = NewCooldown(ring, A.GREEN[1], A.GREEN[2], A.GREEN[3])
	local words = CreateFrame("Frame", nil, ring)
	words:SetAllPoints()
	words:SetFrameLevel(ring:GetFrameLevel() + 5)
	ring.count = Font(words, "OVERLAY", "NumberFontNormal", 14)
	ring.count:SetJustifyH("RIGHT")
	ring.total = Font(words, "OVERLAY", "GameFontDisableSmall", 11)
	ring.total:SetPoint("BOTTOMLEFT", ring.count, "BOTTOMRIGHT", 0, 0)
	ring.text = ring.count
	ring.shares = { have = 0, done = 0 }
	return ring
end

-- The ring's shares sweep from the old ones (240 ms ease-out).
local function DrawRing(ring, done, inLog, total, animate)
	local have = total > 0 and (done + inLog) / total or 0
	local doneShare = total > 0 and done / total or 0
	local from = ring.shares
	ring.shares = { have = have, done = doneShare }
	A.Animate(ring, "sweep", animate and 0.24 or 0, 0, function(p)
		SetShare(ring.have, A.Lerp(from.have, have, p))
		SetShare(ring.done, A.Lerp(from.done, doneShare, p))
	end)
	ring.count:SetText(done)
	ring.total:SetText("/" .. total)
	-- The pair centred: the count's width plus the total's.
	local w1, w2 = A.TextWidth(ring.count), A.TextWidth(ring.total)
	ring.count:ClearAllPoints()
	ring.count:SetPoint("LEFT", ring, "CENTER", -(w1 + w2) / 2, 0)
	ring.values = { done = done, inLog = inLog, total = total }
end

local function BuildBanner(panel)
	local header = CreateFrame("Button", nil, panel.col)
	header:SetPoint("TOPLEFT", L.BANNER_X, -L.BANNER_Y)
	header:SetSize(L.BANNER_W, L.BANNER_H)
	header:SetClipsChildren(true)
	panel.header = header
	-- The stone (ART.stone: the atlas, our cut of Create Listing's header strip, a dark fill).
	panel.stone = header:CreateTexture(nil, "BACKGROUND")
	panel.stone:SetAllPoints()
	panel.stoneSource = A.Set(panel.stone, "stone")
	panel.paint = { NewPaintingLayer(header), NewPaintingLayer(header) }
	panel.paintAt = 1
	-- A 1-unit dark edge round it, as the Who list's header sits in its frame.
	local edgeFrame = CreateFrame("Frame", nil, header)
	edgeFrame:SetAllPoints()
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = A.Solid(edgeFrame, "OVERLAY", 0, 0, 0, 0.9)
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[3] then line:SetHeight(1) else line:SetWidth(1) end
	end
	panel.words = { NewWords(header), NewWords(header) }
	panel.wordsAt = 1
	panel.words[1]:SetAlpha(1)
	panel.name, panel.info = panel.words[1].name, panel.words[1].line
	panel.bannerRing = NewRing(header)
	-- This run (wave 5): "This run" over "1 of 2 · 18 min" right-aligned left of the ring, on a soft dark shade so it
	-- reads over the painting; only inside that dungeon (DrawRunBlock).
	local run = CreateFrame("Frame", nil, header)
	run:SetPoint("TOPLEFT", L.RUN_RIGHT - L.RUN_W, -L.RUN_Y)
	run:SetSize(L.RUN_W, 32)
	run.shade = run:CreateTexture(nil, "BACKGROUND")
	run.shade:SetPoint("TOPRIGHT", run, "TOPRIGHT", 6, 6)
	run.shade:SetSize(L.RUN_SHADE_W, L.RUN_SHADE_H)
	A.Gradient(run.shade, "HORIZONTAL", 0, 0, 0, 0, 0.6)
	run.label = Font(run, "OVERLAY", "GameFontDisableSmall", 11)
	run.label:SetPoint("TOPLEFT", 0, 0)
	run.label:SetWidth(L.RUN_W)
	run.label:SetJustifyH("RIGHT")
	run.label:SetText("This run")
	run.value = Font(run, "OVERLAY", "GameFontHighlight", 12)
	run.value:SetPoint("TOPLEFT", 0, -16)
	run.value:SetWidth(L.RUN_W)
	run.value:SetJustifyH("RIGHT")
	A.Color(run.value, A.GREEN)
	run:Hide()
	panel.runBlock = run
	-- Painting, its edge, the words, the run block, the ring: in that order whatever the client makes of siblings.
	local base = header:GetFrameLevel()
	for _, layer in ipairs(panel.paint) do layer:SetFrameLevel(base + 1) end
	edgeFrame:SetFrameLevel(base + 2)
	for _, words in ipairs(panel.words) do words:SetFrameLevel(base + 3) end
	run:SetFrameLevel(base + 3)
	panel.bannerRing:SetFrameLevel(base + 4)
	panel.bannerRule = A.Rule(panel.col, "ARTWORK", 8)
	panel.bannerRule:SetPoint("TOPLEFT", 0, -L.RULE_Y)
	panel.bannerRule:SetWidth(L.RIGHT_W)
	-- The dungeon's own map, when the client ships it: a click on the banner (the tooltip says so).
	header:RegisterForClicks("LeftButtonUp")
	header:SetScript("OnClick", Guard(function() if S.selected and G.HasMap(S.selected) then G.ShowMap(S.selected) end end))
	header:SetScript("OnEnter", Guard(function(self)
		local dungeon = S.selected and G.All()[S.selected]
		if not dungeon then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP") -- above, as the window's other tooltips (not over the roster below)
		GameTooltip:SetText(dungeon.name, 1, 0.82, 0)
		local v = panel.bannerRing.values
		if v and v.total > 0 then
			GameTooltip:AddDoubleLine("Done", v.done, 1, 1, 1, A.GREEN[1], A.GREEN[2], A.GREEN[3])
			GameTooltip:AddDoubleLine("In your log", v.inLog, 1, 1, 1, 1, 0.82, 0)
			GameTooltip:AddDoubleLine("In all", v.total, 1, 1, 1, 1, 1, 1)
		end
		if dungeon.hint then GameTooltip:AddLine(dungeon.hint, 0.6, 0.6, 0.6, true) end
		if G.HasMap(S.selected) then GameTooltip:AddLine("Click: the dungeon's map", 0.5, 0.5, 0.5) end
		GameTooltip:Show()
	end))
	header:SetScript("OnLeave", HideTip)
end

-- The banner, the same in both modes: painting, words and ring. Another dungeon: the words cross-fade (old out 80 ms,
-- new in 160 ms from 60), the painting cross-fades (200 ms), the ring sweeps (240 ms); the same one: in place.
-- The wing the run is in: the wing of its last kill; before a kill, the wing Dungeon loot shows (nil: the whole dungeon).
local function RunWing(key)
	local Runs = ns.DungeonRuns
	local run = Runs and Runs.RunFor(key)
	local last = run and run.order and run.order[#run.order]
	local boss = last and Runs.Boss(last)
	if boss and boss.wing then return boss.wing end
	if S.mode == "loot" and ns.DungeonLoot and ns.DungeonLoot.State then return ns.DungeonLoot.State().wing[key] end
	return nil
end

-- The banner's run block (wave 5): "1 of 2 · 18 min" / "Cleared · 31 min", only while the player is inside that
-- dungeon and This run is on; the value cross-fades in place when it changes (120 out / 160 in), at once in combat or
-- with Reduce motion. The words' width gives way to it (nothing overlaps). Returns whether it is shown.
local function DrawRunBlock(panel, dungeon, animate)
	local run = panel.runBlock
	if not run then return false end
	local Runs = ns.DungeonRuns
	local key = type(dungeon) == "table" and dungeon.key or nil
	local text
	if key and Runs and RunsOpt("thisRun") and Runs.Here() == key then text = Runs.ProgressText(key, RunWing(key)) end
	local was = run:IsShown() and run.text or nil
	run.text = text
	run:SetShown(text ~= nil)
	if text then
		if was and was ~= text and animate ~= false and not A.Quiet() then
			local value = run.value
			A.Timeline(run, "value", 0.28, function(seconds, last)
				if last then seconds = 1 end
				if seconds < 0.12 then
					value:SetAlpha(1 - A.EaseIn(A.Part(seconds, 0, 0.12)))
				else
					value:SetText(text)
					value:SetAlpha(A.EaseOut(A.Part(seconds, 0.12, 0.16)))
				end
			end, function() value:SetText(text) value:SetAlpha(1) end)
		else
			A.Stop(run, "value")
			run.value:SetText(text)
			run.value:SetAlpha(1)
		end
	end
	-- The name and the line end before the block (the ring's room otherwise, as before).
	local wordsW = text and (L.RUN_RIGHT - L.RUN_W - 14 - 8) or (L.BANNER_W - 14 - 80)
	for _, words in ipairs(panel.words or {}) do
		words.name:SetWidth(wordsW)
		words.line:SetWidth(wordsW)
	end
	panel.wordsW = wordsW
	panel.runShown = text ~= nil
	return text ~= nil
end

-- page: a banner that is not a dungeon's (Recent runs, a raid): { key, name, line } - the stone only, no ring, no run.
local function DrawBanner(panel, dungeon, animate, page)
	local key = page and page.key or dungeon.key or dungeon.name
	local changed = panel.bannerKey ~= key
	panel.bannerKey = key
	local line
	if page then
		line = page.line or ""
	else
		local info = { "Level " .. (dungeon.max > 0 and (dungeon.min .. "-" .. dungeon.max) or (dungeon.min .. "+")) }
		if dungeon.zone then info[#info + 1] = dungeon.zone end
		if dungeon.entry and dungeon.entry > 0 and UnitLevel("player") < dungeon.entry then
			info[#info + 1] = "|cffff8040Enter from level " .. dungeon.entry .. "|r"
		end
		if dungeon.forever and not dungeon.open then info[#info + 1] = "not open yet" end
		line = table.concat(info, "  ·  ")
	end
	local motion = animate and changed
	if changed then
		local old, new = panel.words[panel.wordsAt], panel.words[3 - panel.wordsAt]
		local oldPaint, newPaint = panel.paint[panel.paintAt], panel.paint[3 - panel.paintAt]
		panel.wordsAt, panel.paintAt = 3 - panel.wordsAt, 3 - panel.paintAt
		new.name:SetText(page and page.name or dungeon.name)
		new.line:SetText(line)
		local painted = not page and PaintLayer(newPaint, dungeon) or false
		if page then newPaint.file = nil end
		bannerUsed[key] = painted and newPaint.file or "stone"
		panel.name, panel.info = new.name, new.line
		local oldWordsA, oldPaintA = old:GetAlpha(), oldPaint:GetAlpha()
		A.Timeline(panel.header, "swap", motion and 0.22 or 0, function(seconds, last)
			if last then seconds = 1 end
			old:SetAlpha(oldWordsA * (1 - A.EaseIn(A.Part(seconds, 0, 0.08))))
			new:SetAlpha(A.EaseOut(A.Part(seconds, 0.06, 0.16)))
			local p = A.EaseOut(A.Part(seconds, 0, 0.2))
			oldPaint:SetAlpha(oldPaintA * (1 - p))
			newPaint:SetAlpha(painted and p or 0)
		end)
	else
		panel.words[panel.wordsAt].name:SetText(page and page.name or dungeon.name)
		panel.words[panel.wordsAt].line:SetText(line)
	end
	panel.bannerSource = bannerUsed[key]
	if page then
		panel.bannerRing:Hide()
		DrawRunBlock(panel, nil)
		return
	end
	DrawRunBlock(panel, dungeon, animate)
	-- The ring: done and in your log of all its quests (the count says done / total, as the tree's count column).
	local done, total = G.Progress(dungeon)
	local inLog = panel.sorted and panel.sortedKey == key and panel.sorted.inLog or 0
	if not (panel.sorted and panel.sortedKey == key) then
		inLog = 0
		for _, entry in ipairs(G.Quests(dungeon)) do
			local state = G.State(entry.key)
			if state == "active" or state == "turnin" then inLog = inLog + 1 end
		end
	end
	DrawRing(panel.bannerRing, done, inLog, total, motion)
	panel.bannerRing:SetShown(total > 0)
end

--------------------------------------------------------------------------------
-- The Quests view: the readiness strip, the quests grouped as Who-list buttons
--------------------------------------------------------------------------------

-- The list (2026-11-24, docs/mockups/dungeon-quests-v7 Option A): Quest chains (a chain of two steps or more, one card
-- each: its mark, name and Step n / N; the next step with who and its state; the step row), Single quests (one row
-- each), Done (closed by default). A click opens the chain's page (DungeonsFinderZoom.lua). One grid: the icon slot
-- (x 8, 32 wide), the text at 48, the right edge 12 in.
local GROUPS = { { key = "chains", title = "Quest chains" }, { key = "single", title = "Single quests" }, { key = "done", title = "Done" } }
local CHAIN_H, SINGLE_H, TX = 70, 28, 48
-- In your log first, then what you can pick up, then what waits.
local ORDER_OF = { turnin = 1, active = 2, available = 3, locked = 4, done = 5 }

local function CardEnter(card)
	A.HoverFade(card, card.hover, true)
	if card.mode == "single" and card.steps then
		local Chains = ns.DungeonFinderChains
		Chains.StepTip(card, card.steps[1], card.steps, G.Title(card.key), "Click to open the quest")
	end
end

local function CardLeave(card)
	A.HoverFade(card, card.hover, false)
	HideTip(card)
end

-- A click opens the chain's page; shift-click links the quest in chat.
local function CardClick(panel, card, step)
	if IsModifiedClick and IsModifiedClick("CHATLINK") and LinkQuest(card.key) then return end
	card.openStep = step
	if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Open(panel, card) end
end

-- The state chip: the word on a 0.13 tint of its colour, 16 high, right-aligned at right.
local function SetChip(chip, word, color, right, y)
	chip.text:SetText(word)
	chip.text:SetTextColor(color[1], color[2], color[3])
	chip.bg:SetColorTexture(color[1], color[2], color[3], 0.13)
	local w = A.TextWidth(chip.text) + 10
	chip:SetWidth(w)
	chip:ClearAllPoints()
	chip:SetPoint("TOPLEFT", right - w, -y)
	chip:Show()
	return w
end

local function NewCard(panel)
	local Chains = ns.DungeonFinderChains
	local card = CreateFrame("Button", nil, panel.questChild)
	card:SetSize(L.CARD_W, CHAIN_H)
	card:RegisterForClicks("LeftButtonUp")
	card.art = A.Sliced(card, "BACKGROUND", 0, "card")
	card.hover = A.Sliced(card, "BACKGROUND", 1, "cardHover")
	card.hover:SetAlpha(0)
	-- Back from the chain page: the card brightens once (ADD 0.3 -> 0).
	card.flash = A.Sliced(card, "BORDER", 0, "cardHover")
	card.flash:SetBlendMode("ADD")
	card.flash:SetAlpha(0)
	card.icon = card:CreateTexture(nil, "ARTWORK")
	card.title = Font(card, "ARTWORK", "GameFontNormal", 13)
	card.title:SetPoint("TOPLEFT", TX, -9)
	card.counter = Font(card, "ARTWORK", "GameFontHighlight", 12)
	card.counter:SetJustifyH("RIGHT")
	card.counter:SetWidth(120)
	card.line = Font(card, "ARTWORK", "GameFontHighlight", 12)
	card.line:SetWordWrap(false)
	card.chip = CreateFrame("Frame", nil, card)
	card.chip:SetHeight(16)
	card.chip.bg = card.chip:CreateTexture(nil, "BACKGROUND")
	card.chip.bg:SetAllPoints()
	card.chip.text = Font(card.chip, "ARTWORK", "GameFontHighlightSmall", 11)
	card.chip.text:SetPoint("CENTER", 0, 0)
	card.bar = Chains.NewBar(card)
	card.bar:SetPoint("TOPLEFT", TX, -47)
	card.bar.onClick = function(step) CardClick(panel, card, step.key) end
	card.bar.onTip = function(block, step) Chains.StepTip(block, step, card.steps, G.Title(card.chainKey or card.key), "Click to open the chain") end
	-- Who in the group has it (wave 5): the group icon and "2/4" left of the right column (2026-11-24: on the name's row); while it is being shared, Blizzard's wait dot
	-- blinking and "Sent". Its own frame for the tooltip; a click on it is the card's.
	local party = CreateFrame("Frame", nil, card)
	party:SetPoint("TOPLEFT", L.CARD_W - 12 - 120 - 52, -9)
	party:SetSize(46, 18)
	party:EnableMouse(true)
	party.icon = A.Texture(party, "ARTWORK", "groupIcon")
	party.icon:SetSize(15, 13)
	party.icon:SetPoint("TOPLEFT", 0, -2)
	party.dot = A.Texture(party, "ARTWORK", "waitDot")
	party.dot:SetSize(12, 12)
	party.dot:SetPoint("TOPLEFT", 2, -3)
	party.dot:Hide()
	local blink = party.dot.CreateAnimationGroup and party.dot:CreateAnimationGroup()
	if blink then
		local fade = blink:CreateAnimation("Alpha")
		if fade then
			fade:SetFromAlpha(1)
			fade:SetToAlpha(0.25)
			fade:SetDuration(0.5)
		end
		blink:SetLooping("BOUNCE")
		party.blink = blink
	end
	party.text = Font(party, "ARTWORK", "GameFontHighlightSmall", 11)
	party.text:SetPoint("TOPLEFT", 18, -3)
	party.text:SetWidth(28)
	party:SetScript("OnEnter", Guard(function(self)
		local quest = self.questID
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(G.Title(card.key), 1, 0.82, 0)
		local on, off = {}, {}
		for _, who in ipairs(ns.DungeonShare and ns.DungeonShare.WhoIsOn(quest) or {}) do
			if who.on then on[#on + 1] = who else off[#off + 1] = who end
		end
		local function Add(list, right)
			for _, who in ipairs(list) do
				local r, g, b = ns.ClassColor(who.class, 1, 1, 1)
				GameTooltip:AddDoubleLine(who.name, right, r, g, b, 0.62, 0.62, 0.62)
			end
		end
		if #on > 0 then GameTooltip:AddLine("On this quest:", 1, 1, 1) Add(on, "in log") end
		if #off > 0 then GameTooltip:AddLine("Without it:", 1, 1, 1) Add(off, "not in log") end
		GameTooltip:Show()
	end))
	party:SetScript("OnLeave", HideTip)
	party:SetScript("OnMouseUp", Guard(function(_, button) if button == "LeftButton" then CardClick(panel, card) end end))
	party:Hide()
	card.party = party
	card:SetScript("OnEnter", Guard(CardEnter))
	card:SetScript("OnLeave", Guard(CardLeave))
	card:SetScript("OnClick", Guard(function(self) CardClick(panel, self) end))
	return card
end

-- The card's mark in the icon slot (32 wide at x 8): the map's ! (QuestNormal 32), the ? (QuestTurnin 28; grey in
-- your log), the tick when done, the lock when it waits - centred on the card.
local function SetCardMark(card, step)
	local Chains = ns.DungeonFinderChains
	local icon = card.icon
	local _, _, piece, grey = Chains.Word(step, card.steps)
	Chains.SetIcon(icon, piece, grey)
	local size = (piece == "questNormal" and 32) or (piece == "questTurnin" and 28) or (piece == "check" and 22) or 20
	if card.mode == "single" then size = math.min(size, 20) end
	icon:SetSize(size, size)
	icon:ClearAllPoints()
	icon:SetPoint("CENTER", card, "TOPLEFT", 24, -(card:GetHeight() / 2))
	icon:SetAlpha(piece == "lock" and 0.6 or 1)
	card.iconKind = piece
end


local function SetGroupHead(panel, index, group, count, y)
	local head = panel.groupHeads[index]
	if not head then
		head = CreateFrame("Button", nil, panel.questChild)
		head:SetSize(L.CARD_W, L.GROUP_H)
		head.art = A.Sliced(head, "BACKGROUND", 0, "head")
		head.hover = A.Sliced(head, "HIGHLIGHT", 0, "head")
		head.hover:SetBlendMode("ADD")
		head.hover:SetAlpha(0.35)
		head.label = Font(head, "ARTWORK", "GameFontNormal", 13)
		head.label:SetPoint("TOPLEFT", 10, -7)
		head.count = Font(head, "ARTWORK", "GameFontDisableSmall", 11)
		head.count:SetPoint("LEFT", head.label, "RIGHT", 6, -1)
		head.expand = A.Texture(head, "ARTWORK", "plus")
		head.expand:SetSize(13, 13)
		head.expand:SetPoint("TOPLEFT", L.CARD_W - 24, -6)
		head.collapse = A.Texture(head, "ARTWORK", "minus")
		head.collapse:SetSize(13, 4)
		head.collapse:SetPoint("TOPLEFT", L.CARD_W - 24, -11)
		head:SetScript("OnClick", Guard(function(self)
			S.groups[self.key] = not S.groups[self.key]
			Render(panel.finder)
		end))
		panel.groupHeads[index] = head
	end
	head.key = group.key
	local open = S.groups[group.key] and true or false
	head.label:SetText(group.title)
	head.count:SetText(("(%d)"):format(count))
	head.expand:SetShown(not open)
	head.collapse:SetShown(open)
	head:ClearAllPoints()
	head:SetPoint("TOPLEFT", 0, -y)
	head.y = y
	head:SetAlpha(1)
	head:Show()
	return head
end

-- Reward items a card shows before the client has answered for them (their icons are there, their names and
-- qualities not yet): one of them arriving redraws the cards in place, once per 0.2 s at most; an item that fails to
-- load does not redraw (A.WatchItems, listening while the panel is up: EnsurePanel attaches it).
local cardWatch = A.WatchItems(nil, function()
	for finder, panel in pairs(panels) do
		if panel and panel:IsVisible() and S.mode == "quests" then Render(finder) end
	end
end, nil, nil, Guard)

-- A card's party cell (wave 5): how many of the group have the quest ("2/4": white, GREEN when all, grey at none, the
-- icon dimmer at none); while it is being shared, the wait dot blinking and "Sent". Solo or Who is on it off: none.
-- A count that changed cross-fades in place (160 ms). Returns whether it is shown.
local function DrawParty(card, state)
	local party = card.party
	local Share = ns.DungeonShare
	local id = state ~= "done" and G.QuestID(card.key) or nil
	local on, members
	if Share and type(id) == "number" then on, members = Share.PartyCount(id) end
	if not on then
		party:Hide()
		if party.blink then party.blink:Stop() end
		party.shownText = nil
		return false
	end
	party.questID = id
	party:Show()
	local sending = Share.Sharing(id)
	party.icon:SetShown(not sending)
	party.dot:SetShown(sending)
	local text
	if sending then
		text = "Sent"
		A.Color(party.text, A.GREY)
		if party.blink then
			if A.Quiet() then party.blink:Stop() elseif not party.blink:IsPlaying() then party.blink:Play() end
		end
	else
		if party.blink then party.blink:Stop() end
		text = ("%d/%d"):format(on, members)
		if on >= members then A.Color(party.text, A.GREEN)
		elseif on > 0 then A.Color(party.text, A.WHITE_INK)
		else A.Color(party.text, A.GREY) end
		party.icon:SetAlpha(on > 0 and 0.95 or 0.45)
	end
	local changed = party.shownText ~= nil and party.shownText ~= text and party.shownFor == card.key
	party.shownText, party.shownFor = text, card.key
	party.text:SetText(text)
	if changed then
		party.text:SetAlpha(0)
		A.Animate(party, "count", 0.16, 0, function(p) party.text:SetAlpha(p) end)
	else
		party.text:SetAlpha(1)
	end
	party.on, party.members, party.sending = on, members, sending
	return true
end

local function DrawCards(panel, dungeon, sorted)
	local Chains = ns.DungeonFinderChains
	-- the cards in their display groups
	local lists = { chains = {}, single = {}, done = {} }
	for _, entry in ipairs(sorted.cards or {}) do
		local steps = Chains.Steps(entry.key, sorted.chains[entry.key])
		local cur = Chains.Current(steps)
		local group = cur.state == "done" and "done" or (#steps > 1 and "chains" or "single")
		table.insert(lists[group], { key = entry.key, steps = steps, cur = cur })
	end
	for _, list in pairs(lists) do
		table.sort(list, function(a, b)
			local oa, ob = ORDER_OF[a.cur.state] or 9, ORDER_OF[b.cur.state] or 9
			if oa ~= ob then return oa < ob end
			return G.Title(a.steps[1].key) < G.Title(b.steps[1].key)
		end)
	end
	panel.lists = lists
	local y, shown, heads = 0, 0, 0
	panel.cardOrder = {}
	for _, group in ipairs(GROUPS) do
		local entries = lists[group.key]
		if #entries > 0 then
			heads = heads + 1
			local head = SetGroupHead(panel, heads, group, #entries, y)
			panel.cardOrder[#panel.cardOrder + 1] = head
			y = y + L.GROUP_H + 4
			if S.groups[group.key] ~= false and (group.key ~= "done" or S.groups.done) then
				for _, entry in ipairs(entries) do
					shown = shown + 1
					local card = panel.questRows[shown] or NewCard(panel)
					panel.questRows[shown] = card
					local steps, cur = entry.steps, entry.cur
					local chain = #steps > 1
					card.mode = chain and "chain" or "single"
					card.key, card.group, card.stateKey = cur.key, group.key, cur.raw
					card.chainKey, card.steps = steps[1].key, steps
					local h = chain and CHAIN_H or SINGLE_H
					card:SetHeight(h)
					SetCardMark(card, cur)
					local quest = cur.quest or {}
					local word, color = Chains.Word(cur, steps)
					local right = L.CARD_W - 12
					local partyShown = DrawParty(card, cur.state == "done" and "done" or cur.raw)
					local who = Chains.Actions(cur, steps, dungeon).acts[1]
					local whoText = who and who.who and who.who.name and ("  |cff9d9d9d· " .. who.who.name .. "|r") or ""
					if chain then
						card.title:SetText(G.Title(steps[1].key))
						card.title:SetTextColor(Difficulty(quest.level or quest.min))
						card.title:SetWidth(right - 130 - TX - (partyShown and 56 or 0))
						card.party:ClearAllPoints()
						card.party:SetPoint("TOPLEFT", right - 120 - 52, -9)
						card.title:Show()
						card.counter:SetText(cur.state == "done" and "Done" or ("|cff9d9d9dStep|r %d / %d"):format(cur.n, #steps))
						card.counter:ClearAllPoints()
						card.counter:SetPoint("TOPRIGHT", card, "TOPLEFT", right, -10)
						card.counter:Show()
						local cw = SetChip(card.chip, word, color, right, 27)
						card.line:SetText(G.Title(cur.key) .. whoText)
						card.line:ClearAllPoints()
						card.line:SetPoint("TOPLEFT", TX, -29)
						card.line:SetWidth(right - cw - 12 - TX)
						A.Color(card.line, A.HI)
						if not Fit(card.line) then card.line:SetText(G.Title(cur.key)) Fit(card.line) end
						Fit(card.title)
						card.bar:Show()
						Chains.DrawBar(card.bar, steps, right - TX)
					else
						card.title:Hide()
						card.counter:Hide()
						card.bar:Hide()
						local cw = SetChip(card.chip, word, color, right, 6)
						card.line:SetText(G.Title(cur.key) .. whoText)
						card.line:ClearAllPoints()
						card.line:SetPoint("TOPLEFT", TX, -8)
						card.line:SetWidth(right - cw - 12 - TX - (partyShown and 56 or 0))
						if not Fit(card.line) then card.line:SetText(G.Title(cur.key)) Fit(card.line) end
						card.party:ClearAllPoints()
						card.party:SetPoint("TOPLEFT", right - cw - 12 - 50, -6)
						card.line:SetTextColor(Difficulty(quest.level or quest.min))
					end
					-- done: grey, a step back (0.72)
					if group.key == "done" then A.Color(card.line, A.GREY) if chain then A.Color(card.title, A.GREY) end end
					card:ClearAllPoints()
					card:SetPoint("TOPLEFT", 0, -y)
					card.y = y
					card.dim = group.key == "done"
					card:SetAlpha(card.dim and 0.72 or 1)
					card:Show()
					panel.cardOrder[#panel.cardOrder + 1] = card
					y = y + h + 4
				end
			end
			y = y + 4
		end
	end
	for i = shown + 1, #panel.questRows do panel.questRows[i]:Hide() end
	for i = heads + 1, #panel.groupHeads do panel.groupHeads[i]:Hide() end
	panel.questsShown, panel.groupsShown = shown, heads
	local total = #G.Quests(dungeon)
	panel.empty:SetShown(total == 0)
	if total == 0 then
		local side = ns.MySide and ns.MySide()
		side = side == "A" and "Alliance" or side == "H" and "Horde" or nil
		panel.empty:SetText(dungeon.forever and not dungeon.open and "Not open yet: its quests are unknown."
			or (side and ("No quests for your faction (" .. side .. ").") or "No quests for your faction."))
		y = y + 60
	end
	panel.questScroll:SetContentHeight(y)
end

-- New content arrives: alpha with a 4-unit rise, 180 ms, 30 ms apart (8 at most, the rest with the 8th). The place is
-- read on every step, not kept from the start: a quiet redraw while it rises (a spell's text loaded, three lines where
-- "Loading" was one) moves the rows below, and a kept place drew Flame Shock's last line over the next ability
-- (2026-10-20 self-test, Bloodmage Thalnos).
local function ContentIn(frames, delay)
	for i, frame in ipairs(frames) do
		frame:SetAlpha(0)
		local target = frame.dim and 0.72 or 1
		A.Animate(frame, "arrive", 0.18, (delay or 0) + 0.03 * math.min(i - 1, 7), function(p)
			frame:SetAlpha(target * p)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", frame.x or 0, -((frame.y or 0) + 4 * (1 - p)))
		end)
	end
end

-- The readiness strip: one verdict and one line under it.
--   can't enter yet (the dungeon's entry level)    not-ready cross, "You can enter from level 30"
--   not open yet                                   no mark,         "Not open yet"
--   something to do outside first                  gold !,          "2 things to do before you go in" / "Next: <stop>"
--   nothing left outside                           ready tick,      "Ready to go in" / "2 in your log · 1 to pick up inside"
local Plural = A.Plural

local function DrawReady(panel, dungeon, sorted, plan)
	local strip = panel.strip
	local groups, waits = sorted.groups, sorted.counts.waits or 0
	local before, bags, inside = #groups.before, #groups.bags, #groups.inside
	local level = UnitLevel("player")
	local verdict, head, ink, mark
	local sub = {}
	if dungeon.forever and not dungeon.open then
		verdict, head, ink, mark = "closed", "Not open yet", A.GREY, nil
		sub[1] = "Its quests are not known before it opens."
	elseif dungeon.entry and dungeon.entry > 0 and level < dungeon.entry then
		verdict, head, ink, mark = "low", ("You can enter from level %d"):format(dungeon.entry), A.LIGHT_RED, "notready"
		if before > 0 then sub[1] = Plural(before, "thing", "things") .. " to do before then" end
	elseif before > 0 then
		verdict, head, ink, mark = "todo", Plural(before, "thing", "things") .. " to do before you go in", A.GOLD, "quest"
		local first = plan.steps[1]
		if first and first.kind == "stop" then
			local zone = ZoneOf(first.who)
			sub[1] = "Next: " .. first.text .. (zone and (" · " .. zone) or "")
		else
			local card = groups.before[1]
			sub[1] = "Next: " .. G.Title(card.key) .. " · " .. CardLine(card.key, card.state, "before")
		end
	elseif bags + inside == 0 then
		verdict, head, ink, mark = "nothing", "Nothing to do here now", A.GREY, nil
	else
		verdict, head, ink, mark = "ready", "Ready to go in", A.GREEN, "ready"
	end
	if verdict ~= "todo" and verdict ~= "closed" then
		if bags > 0 then sub[#sub + 1] = Plural(bags, "quest", "quests") .. " in your log" end
		if inside > 0 then sub[#sub + 1] = inside .. " to pick up inside" end
	end
	if waits > 0 and verdict ~= "closed" then sub[#sub + 1] = waits .. (waits == 1 and " waits" or " wait") .. " for a higher level" end
	strip.verdict = verdict
	strip.head:SetText(head)
	A.Color(strip.head, ink)
	strip.sub:SetText(table.concat(sub, "  ·  "))
	strip.mark:SetShown(mark ~= nil)
	strip.mark:SetDesaturated(false)
	strip.mark:ClearAllPoints()
	if mark == "quest" then
		A.Set(strip.mark, "questNormal")
		strip.mark:SetSize(32, 32)
		strip.mark:SetPoint("TOPLEFT", 6, -6)
	elseif mark then
		strip.mark:SetTexCoord(0, 1, 0, 1)
		strip.mark:SetTexture(mark == "ready" and A.TICK or A.NOT_READY)
		strip.mark:SetSize(24, 24)
		strip.mark:SetPoint("TOPLEFT", 10, -10)
	end
	-- The right note: what is in the log or waits inside, when the verdict line does not already say it.
	local note = ""
	if verdict == "todo" then
		if bags > 0 then note = "In your log: " .. bags elseif inside > 0 then note = "Inside: " .. inside end
	end
	-- Share all (wave 5): ns.DungeonShare's state; in its room the right note and the words give way.
	local share = strip.share
	local state = ns.DungeonShare and ns.DungeonShare.ButtonState(dungeon) or nil
	local shareShown = state ~= nil and state.shown and true or false
	share:SetShown(shareShown)
	share:GetParent():SetShown(shareShown)
	if shareShown then
		share:SetText(state.text or "Share all")
		share:SetEnabled(state.enabled and true or false)
		share.tip = state.tip
		note = ""
	end
	strip.shareState = state
	strip.head:SetWidth(shareShown and (L.BANNER_W - L.SHARE_RIGHT - L.SHARE_W - 8 - 42) or 420)
	strip.sub:SetWidth(shareShown and (L.BANNER_W - L.SHARE_RIGHT - L.SHARE_W - 8 - 42) or 430)
	strip.note:SetText(note)
	local x = mark and 42 or 14
	strip.head:ClearAllPoints()
	strip.head:SetPoint("TOPLEFT", x, #sub > 0 and -8 or -15)
	strip.sub:ClearAllPoints()
	strip.sub:SetPoint("TOPLEFT", x, -26)
	strip.sub:SetShown(#sub > 0)
end

local function BuildQuestsView(panel)
	local view = CreateFrame("Frame", nil, panel.body)
	view:SetAllPoints(panel.body)
	view:SetSize(L.RIGHT_W, L.RIGHT_H)
	panel.questsView = view
	-- The readiness strip (Legacy's cards bar): the answer to "can I go in now?" (Path, which a click opened, is gone:
	-- Tips took its tab, 2026-11-24; the strip only explains itself on hover).
	local strip = CreateFrame("Button", nil, view)
	strip:SetPoint("TOPLEFT", 4, -L.STRIP_Y)
	strip:SetSize(L.BANNER_W, L.STRIP_H)
	strip.art = A.Sliced(strip, "BACKGROUND", 0, "strip")
	strip.hover = A.Sliced(strip, "BACKGROUND", 1, "stripHover")
	strip.hover:SetAlpha(0)
	strip.mark = strip:CreateTexture(nil, "ARTWORK")
	strip.head = Font(strip, "ARTWORK", "GameFontNormal", 13)
	strip.head:SetWidth(420)
	strip.sub = Font(strip, "ARTWORK", "GameFontHighlightSmall", 11)
	strip.sub:SetWidth(430)
	strip.sub.cutWithTip = true -- the strip's tooltip has it whole when cut (A.Truncated)
	A.Color(strip.sub, A.HI)
	strip.note = Font(strip, "ARTWORK", "GameFontDisableSmall", 11)
	strip.note:SetPoint("TOPLEFT", L.BANNER_W - 104, -17)
	strip.note:SetWidth(90)
	strip.note:SetJustifyH("RIGHT")
	-- No click and no hover light since Path went (2026-11-24): the tooltip only (the cut line whole).
	strip:SetScript("OnEnter", function(self)
		-- Above the strip (report 2026-10-11 045417: under it, it covered the list the strip sums up).
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self.head:GetText() or "", 1, 0.82, 0)
		if A.Truncated(self.sub) then GameTooltip:AddLine(self.sub:GetText(), 1, 1, 1, true) end
		GameTooltip:Show()
	end)
	strip:SetScript("OnLeave", function(self)
		A.HoverFade(self, self.hover, false)
		HideTip(self)
	end)
	-- Share all (wave 5): Blizzard's panel button at the strip's right; this OnClick starts the queue
	-- (ns.DungeonShare.Press) with the first push inside the click, the rest go from timers (QuestLogPushQuest is not
	-- protected, measured 2026-10-19; whether a timer push reaches the party is counted in Share.Facts). Shown in a group
	-- with the option on.
	-- On a holder of its size, centred with no offset, so the press scales it in place.
	local holder = CreateFrame("Frame", nil, strip)
	holder:SetSize(L.SHARE_W, L.SHARE_H)
	holder:SetPoint("TOPLEFT", L.BANNER_W - L.SHARE_RIGHT - L.SHARE_W, -L.SHARE_Y)
	holder:SetFrameLevel(strip:GetFrameLevel() + 2)
	local share = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
	share:SetSize(L.SHARE_W, L.SHARE_H)
	share:SetPoint("CENTER", holder, "CENTER", 0, 0)
	share:SetFrameLevel(holder:GetFrameLevel() + 1)
	share:SetMotionScriptsWhileDisabled(true)
	share:SetText("Share all")
	share:Hide()
	share:SetScript("OnClick", Guard(function(self)
		-- The press (0.97, 80 ms) is the click's own feedback: it plays in combat too, not with Reduce motion.
		A.Animate(self, "press", 0.16, 0, function(t)
			local k = t < 0.5 and (1 - 0.03 * t / 0.5) or (0.97 + 0.03 * (t - 0.5) / 0.5)
			self:SetScale(k)
		end, function() self:SetScale(1) end, A.Linear, true)
		local dungeon = S.selected and G.All()[S.selected]
		if dungeon and ns.DungeonShare then ns.DungeonShare.Press(dungeon) end
		Render(panel.finder)
	end))
	share:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self:GetText() or "Share all", 1, 1, 1)
		if self.tip then GameTooltip:AddLine(self.tip, nil, nil, nil, true) end
		GameTooltip:Show()
	end)
	share:SetScript("OnLeave", HideTip)
	strip.share = share
	panel.strip = strip
	panel.questScroll, panel.questChild = Scroll(view, L.QUEST_X, L.QUEST_Y, L.QUEST_W, L.QUEST_H, 14)
	panel.empty = Font(panel.questChild, "ARTWORK", "GameFontDisable")
	panel.empty:SetPoint("TOP", panel.questChild, "TOP", 0, -28)
	panel.empty:SetWidth(L.QUEST_W - 40)
	panel.empty:SetJustifyH("CENTER")
	panel.empty:SetWordWrap(true)
	panel.questRows, panel.groupHeads = {}, {}
end

-- The first-run introduction of each mode (UI/Hook.lua: shown the first time the mode opens on this account, then from
-- the "i"): what it is, its loop in three steps, why, one button that starts the loop.
-- The frame the introduction stands on: the pane that shows (Dungeon loot has its own).
local function HookOwner(panel)
	return S.mode == "loot" and panel.loot and panel.lootInset and panel.lootInset:IsShown() and panel.loot or panel.col
end
function HookDef(panel)
	if S.mode == "forme" and ns.ForMe and ns.ForMe.HookDef then return ns.ForMe.HookDef(panel) end
	if S.mode == "loot" then
		return {
			key = "lfgDungeonLoot", title = "Dungeon loot", icon = LOOT_ICONS[1],
			what = "What every boss, rare and mob drops, in dungeons and raids.",
			steps = {
				{ icon = A.FILE.dragon, a = "Pick a boss", b = "in the list" },
				{ atlas = "auctionhouse-icon-favorite", icon = "Interface\\Common\\FavoritesIcon", a = "Star an item", b = "on your wishlist" },
				{ atlas = "Dungeon", icon = TAB_ICONS[1], a = "Go and get it", b = "the star marks the boss" },
			},
			why = "A star shows on its boss and in the dungeon list, so you know where to go.",
			button = "Got it", buttonWidth = 120, dim = panel.loot and panel.loot.content or panel.body, level = 80,
			owner = HookOwner(panel),
		}
	end
	return {
		key = "lfgDungeonQuests", title = "Dungeon quests", icon = TAB_ICONS[1],
		what = "Every quest chain of a dungeon: where you are in it, and what to do next.",
		steps = {
			{ atlas = "QuestNormal", icon = A.QUEST_AVAILABLE, a = "Pick them up", b = "before you go in" },
			{ atlas = "Dungeon", icon = TAB_ICONS[1], a = "Run it", b = "Guide me points the way" },
			{ atlas = "QuestTurnin", icon = A.QUEST_ACTIVE, a = "Hand them in", b = "after the run" },
		},
		why = "Click a chain for its steps. Tips: what to know when you are stuck.",
		button = "Show tips", buttonWidth = 150, dim = panel.body,
		onButton = function() SetView(panel, "tips", true) end,
	}
end

function CloseHooks(panel)
	if not (ns.Hook and ns.Hook.Close) then return end
	ns.Hook.Close(panel.col, "combat")
	if panel.loot then ns.Hook.Close(panel.loot, "combat") end
end

-- The introduction for the mode now shown, the first time only (Hook.Show answers nil when it was seen, in combat).
function ShowHook(panel)
	if not (ns.Hook and ns.Hook.Show and panel and panel:IsVisible()) then return end
	ns.Hook.Show(HookOwner(panel), HookDef(panel))
end

local function BuildPanel(finder)
	-- A plain frame over the window (made wide while ours is up, MakeWide): Blizzard's active panel keeps drawing the
	-- border, the eye and the title bar, and the window's close button stays on top.
	local panel = CreateFrame("Frame", nil, finder)
	panel.finder = finder
	panel:SetAllPoints(finder)
	panel:SetFrameLevel(finder:GetFrameLevel() + PANEL_LEVEL)
	liftBase = panel:GetFrameLevel()
	-- No mouse on the panel itself (it covers the window's close button): the catcher below takes it.
	panel:EnableMouse(false)
	panel:Hide()

	-- One opaque backdrop under everything of ours, over all of Blizzard's panel pieces: the content area (2, -21 to
	-- -2, 2) less the portrait's corner (the eye stays Blizzard's) and the close button's. It stays in the window's own
	-- strata, one above the panel (over Blizzard's panels, which sit a few above the window), while everything else of
	-- ours is in HIGH: the strata order keeps the material under the insets whatever level the game gives anything
	-- (0.70.3 /fstack: the backdrop at 42 over the insets at 41 - plain rock).
	local strata = panel:GetFrameStrata()
	local backdrop = CreateFrame("Frame", nil, panel)
	backdrop:SetFrameStrata(strata)
	backdrop:SetFrameLevel(panel:GetFrameLevel() + 1)
	backdrop:SetAllPoints(panel)
	panel.backdrop = backdrop
	-- It takes the mouse below the title bar only, so nothing of Blizzard's under it is clicked and the window's close
	-- button (top right, 24 high) stays theirs. The wheel stops here too. Under every frame of ours (HIGH), so it never
	-- takes the mouse from them.
	local catcher = CreateFrame("Frame", nil, panel)
	catcher:SetFrameStrata(strata)
	catcher:SetFrameLevel(panel:GetFrameLevel() + 1)
	catcher:SetPoint("TOPLEFT", 2, -25)
	catcher:SetPoint("BOTTOMRIGHT", -2, 2)
	catcher:EnableMouse(true)
	catcher:EnableMouseWheel(true)
	catcher:SetScript("OnMouseWheel", function() end)
	panel.catcher = catcher
	backdrop.pieces = {
		BackPiece(backdrop, 2, 21, L.PORTRAIT_R, L.TOP_Y),
		BackPiece(backdrop, L.PORTRAIT_R, 21, WIDE_W - 28, L.TOP_Y),
		BackPiece(backdrop, WIDE_W - 28, 25, WIDE_W - 2, L.TOP_Y),
		BackPiece(backdrop, 2, L.TOP_Y, WIDE_W - 2, WIDE_H - 2),
	}
	-- Our own eye over the corner: the panel underneath decided its look before, so it changed with the tab that
	-- was open last (report 2026-10-10). Blizzard's portrait spot and mask (PortraitFrameBaseTemplate: 62 at -5, 7).
	local eye = CreateFrame("Frame", nil, panel)
	eye:SetPoint("TOPLEFT", panel, "TOPLEFT", -5, 7)
	eye:SetSize(62, 62)
	Lift(eye, 505)
	eye.art = eye:CreateTexture(nil, "OVERLAY")
	eye.art:SetAllPoints()
	eye.art:SetAtlas("groupfinder-eye-frame")
	local mask = eye:CreateMaskTexture()
	mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetPoint("TOPLEFT", eye, "TOPLEFT", 2, 0)
	mask:SetPoint("BOTTOMRIGHT", eye, "BOTTOMRIGHT", -2, 4)
	eye.art:AddMaskTexture(mask)
	panel.eye = eye
	panel.title = Font(backdrop, "ARTWORK", "GameFontNormalLarge", 18)
	panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", L.TITLE_X, -L.TITLE_Y)
	panel.title:SetText("Dungeon quests")

	-- Left: the dungeon tree in its inset, clipped by its scroll frame.
	panel.treeInset = Inset(panel, L.TREE_X, L.TOP_Y, L.TREE_W, L.TREE_H)
	panel.inset = panel.treeInset
	panel.listScroll, panel.listChild = Scroll(panel.treeInset, L.LIST_X, L.LIST_Y, L.LIST_W, L.TREE_H - 2 * L.LIST_Y, 12)
	panel.listScroll:SetScript("OnMouseWheel", Guard(function(self, delta)
		if ns.DungeonLootTree then ns.DungeonLootTree.Wheel(panel, delta) end
	end))
	panel.listScroll:HookScript("OnVerticalScroll", Guard(function()
		if ns.DungeonLootTree then
			ns.DungeonLootTree.Snap(panel)
			ns.DungeonLootTree.Pin(panel)
		end
	end))
	-- (the bar keeps its place while the list ends on a whole row)
	if type(panel.listScroll.ScrollBar) == "table" and panel.listScroll.ScrollBar.ClearAllPoints then
		panel.listScroll.ScrollBar:ClearAllPoints()
		panel.listScroll.ScrollBar:SetPoint("TOPLEFT", panel.treeInset, "TOPLEFT", L.LIST_X + L.LIST_W + 2, -(L.LIST_Y + 2))
		panel.listScroll.ScrollBar:SetPoint("BOTTOMLEFT", panel.treeInset, "BOTTOMLEFT", L.LIST_X + L.LIST_W + 2, L.LIST_Y + 2)
	end
	panel.treeBase = math.max(panel.listChild:GetFrameLevel(), panel.listScroll:GetFrameLevel() + 1) + 1 -- above the scroll frame, whatever level the game gave its child
	panel.treeSel = CreateFrame("Frame", nil, panel.listChild)
	panel.treeSel:SetSize(L.ROW_W, L.ROW_H)
	panel.treeSel:SetFrameLevel(panel.treeBase + 1)
	panel.treeSel.art = A.Texture(panel.treeSel, "BACKGROUND", "treeSel")
	panel.treeSel.art:SetAllPoints()
	panel.treeSel:Hide()
	panel.dungeonRows = {}
	for index in ipairs(G.All()) do panel.dungeonRows[index] = NewDungeonRow(panel, index) end
	-- Wave 5: Recent runs above the sections, the raids in their own group at the end.
	panel.recentRow = NewRecentRow(panel)
	panel.recentRow:Hide()
	panel.raidRows, panel.raidRowsByKey = {}, {}
	local function RaidRow(plan, field)
		local row = panel.raidRowsByKey[plan.key]
		if not row then
			row = NewRaidRow(panel, plan)
			row:Hide()
			panel.raidRows[#panel.raidRows + 1] = row
			panel.raidRowsByKey[plan.key] = row
		end
		row[field] = true
	end
	for _, plan in ipairs(ns.Data.RaidPlans or {}) do if type(plan) == "table" and plan.key then RaidRow(plan, "hasPlan") end end
	-- (Dungeon loot's raids, Data/RaidLoot.lua: the ones not open yet have no plan)
	for _, raid in ipairs(ns.DungeonLoot and ns.DungeonLoot.Raids() or {}) do RaidRow(raid, "hasLoot") end
	panel.sectionHeads = {}
	for _, section in ipairs(SECTIONS) do panel.sectionHeads[section.key] = NewSectionHead(panel, section) end

	-- Right: the view tabs on the window's tab line; the inset with the Group Browser's painting; one clipping column
	-- over the whole inset that holds the banner and the views (nothing of ours draws outside it).
	panel.rightInset = Inset(panel, L.RIGHT_X, L.TOP_Y, L.RIGHT_W, L.RIGHT_H)
	local col = CreateFrame("Frame", nil, panel.rightInset)
	Lift(col, 12)
	col:SetPoint("TOPLEFT", 0, 0)
	col:SetSize(L.RIGHT_W, L.RIGHT_H)
	col:SetClipsChildren(true)
	panel.col = col
	panel.tabs = { quests = NewViewTab(panel, "quests", "Quests", L.TAB_X) }
	panel.tabs.tips = NewViewTab(panel, "tips", "Tips", L.TAB_X + L.TAB_WIDTHS.quests + 2)
	BuildBanner(panel)
	local body = CreateFrame("Frame", nil, col)
	body:SetAllPoints(col)
	body:SetSize(L.RIGHT_W, L.RIGHT_H)
	panel.body = body
	BuildQuestsView(panel)
	if ns.DungeonFinderTips then ns.DungeonFinderTips.Build(panel) end
	if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Build(panel) end

	-- The footer: the one action at the right (Blizzard's red button); the zoom adds Back and Wowhead.
	panel.guide = A.RedButton(panel, "Guide all quests", L.GUIDE_W)
	Lift(panel.guide, 10)
	panel.guide:SetPoint("TOPLEFT", L.GUIDE_X, -L.FOOT_Y)
	panel.guide:SetMotionScriptsWhileDisabled(true)
	panel.guide:SetScript("OnClick", Guard(function()
		local dungeon = S.selected and G.All()[S.selected]
		if not dungeon and not S.attune then return end
		if S.zoom and ns.DungeonFinderZoom then
			if not ns.DungeonFinderZoom.Guide(panel) then ns.Print("No place known for this step yet.") end
			return
		end
		if G.ActivePlan() == dungeon.key and not (G.ActiveOnly and G.ActiveOnly()) then
			G.StopPlan()
			if ns.Nav.Clear then ns.Nav.Clear() end
		else
			G.StartPlan(dungeon)
			G.WatchCaves()
		end
		Render(finder)
	end))
	panel.guide:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		if not self:IsEnabled() then
			GameTooltip:SetText("Nothing to guide to: no stops and no known entrance", 1, 1, 1, 1, true)
		elseif self.guiding then
			GameTooltip:SetText("Stop guiding", 1, 1, 1)
			GameTooltip:AddLine("The arrow stops following the path.", nil, nil, nil, true)
		else
			GameTooltip:SetText(self:GetText() or "Guide all quests", 1, 1, 1)
			GameTooltip:AddLine(S.zoom and (ns.DungeonFinderZoom and ns.DungeonFinderZoom.GuideTip and ns.DungeonFinderZoom.GuideTip(panel) or "The arrow points at what you do next in this chain.") or "The arrow points at the next stop and moves on by itself; the entrance is the last stop.", nil, nil, nil, true)
		end
		GameTooltip:Show()
	end)
	panel.guide:SetScript("OnLeave", HideTip)
	-- The first-run introduction's "i" (UI/Hook.lua), on the portrait's corner where Blizzard's help plates put it
	-- (MainHelpPlateButton, TOPLEFT 39, 20); the plate itself shows in the right column.
	if ns.Hook and ns.Hook.HelpButton then
		local help = ns.Hook.HelpButton(panel.col, nil, function() return HookDef(panel) end)
		help:SetParent(panel)
		Lift(help, 510)
		help:ClearAllPoints()
		help:SetPoint("TOPLEFT", panel, "TOPLEFT", 39, 20)
		help.cornerButton = true -- docs/harness/dungeons.lua: Blizzard's place for it is over the window's corner
		panel.help = help
	end
	-- On every show the insets are put back above the backdrop, counted from the panel's level now (rulebook: frame
	-- levels; never trust a level set once).
	panel:SetScript("OnShow", function(self)
		local base = self:GetFrameLevel()
		self.backdrop:SetFrameLevel(base + 1)
		self.catcher:SetFrameLevel(base + 1)
		for _, inset in ipairs({ self.treeInset, self.rightInset }) do
			A.UseOwnLevel(inset)
			inset:SetFrameStrata("HIGH")
			if inset:GetFrameLevel() < base + 10 then inset:SetFrameLevel(base + 10) end
		end
	end)
	panel:SetScript("OnHide", function(self)
		local owner = GameTooltip:GetOwner()
		for _ = 1, 30 do -- our frames are a few levels deep; never follows a chain for ever
			if type(owner) ~= "table" then break end
			if owner == self then GameTooltip:Hide() break end
			owner = owner.GetParent and owner:GetParent() or nil
		end
		if ns.DungeonLoot and ns.DungeonLoot.Paused then ns.DungeonLoot.Paused(self) end
	end)
	return panel
end

function EnsurePanel(finder)
	local panel = panels[finder]
	if panel == nil then
		panel = BuildPanel(finder) or false
		panels[finder] = panel
		if panel then cardWatch:Attach(panel) end
	end
	return panel or nil
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- What a dungeon holds for you right now: "turnin" when a quest of it is ready to hand in, "pick" when one can be
-- picked up outside, else nil.
local function Todo(dungeon)
	local todo
	for _, entry in ipairs(G.Quests(dungeon)) do
		local state = G.State(entry.key)
		if state == "turnin" then return "turnin" end
		if state == "available" and not StartsInside(ns.Data.Quests[entry.key]) then todo = "pick" end
	end
	return todo
end

local function DrawList(panel)
	if ns.DungeonLootTree then ns.DungeonLootTree.Draw(panel) end
	-- Every dungeon's quests asked of the client once per opening, not only the chosen one's (report 2026-10-11 044626:
	-- a row said 0/5 until clicked, then 0/3 - its count leaves out quests the client does not know and groups by the
	-- client's titles, and only G.Prepare asks). The answers come back through G.OnChange and redraw the counts.
	if not panel.listAsked then
		panel.listAsked = true
		for _, dungeon in ipairs(G.All()) do G.Prepare(dungeon) end
	end
	local searching = S.mode == "loot" and Searching()
	for index, dungeon in ipairs(G.All()) do
		local row = panel.dungeonRows[index]
		local soon = dungeon.forever and not dungeon.open
		row.section = SectionOf(dungeon)
		local chosen = index == S.selected and not S.special and not searching
		row.name:SetText(dungeon.name)
		if chosen then A.Color(row.name, A.GOLD)
		elseif soon then A.Color(row.name, A.GREY)
		else A.Color(row.name, A.WHITE_INK) end
		row.range:SetText(dungeon.max > 0 and (dungeon.min .. "-" .. dungeon.max) or (dungeon.min .. "+"))
		if soon then A.Color(row.range, A.GREY) else row.range:SetTextColor(Difficulty(dungeon.min)) end
		local done, total = G.Progress(dungeon)
		row.allDone = total > 0 and done == total
		row.tick:SetShown(false) -- the count says it in green (2026-11-24)
		local soonWord = soon -- "soon" before the range (LayoutSoon), never in the count column
		if S.mode == "loot" and ns.DungeonLoot then
			-- Dungeon loot: the wishlist count, the search hits, or "soon" where nothing is known (DungeonLoot.lua).
			local text, r, g, b = ns.DungeonLoot.Count(dungeon)
			if text == "soon" then soonWord, text = true, nil end
			row.progress:SetText(text or "")
			row.progress:SetTextColor(r or 0.62, g or 0.62, b or 0.62)
			if (text or "") ~= "" then row.range:SetText("") end -- (one thing at the row's end)
		elseif soon then
			row.progress:SetText("")
		elseif total > 0 then
			-- x / y (2026-11-24, the user): x red, orange, yellow or green by the share done; all done, the whole count green.
			local share = done / total
			local x = share >= 1 and "40c040" or share >= 0.75 and "80d040" or share >= 0.5 and "ffd100" or share >= 0.25 and "ff8040" or "ff4c40"
			row.progress:SetText(share >= 1 and ("|cff40c040%d/%d|r"):format(done, total) or ("|cff%s%d|r/%d"):format(x, done, total))
			A.Color(row.progress, A.WHITE_INK)
		else
			row.progress:SetText("-") -- no quests for this faction; the tooltip and the empty quest area say so
			A.Color(row.progress, A.GREY)
		end
		row.done, row.total = done, total
		LayoutListLine(row)
		if S.mode == "loot" and (row.progress:GetText() or "") ~= "" then LayoutEnd(row) end
		Fit(row.progress) -- never "15/...": a count too wide for its column is drawn smaller (report 20261124-200423)
		-- The range at the row's end when nothing has the count column - in quests mode a row not open yet keeps the
		-- range in its column like its neighbours, which have their counts.
		if (row.progress:GetText() or "") == "" and not row.tick:IsShown() and not (soon and S.mode ~= "loot") then LayoutRangeAtEnd(row) end
		row.soon:SetShown(soonWord and true or false)
		if soonWord then
			row.soon:SetText("soon")
			A.Color(row.soon, A.GREY)
			LayoutSoon(row)
		end
		-- The dungeon you are in: the dot after its name (the name gives it room).
		local here = ns.DungeonRuns ~= nil and ns.DungeonRuns.Here() == dungeon.key
		if here then row.name:SetWidth(row.line2.nameW - 12) end
		FitName(row) -- (last: now its room is known)
		row.hereEdge:SetShown(here)
		row.here:SetShown(here)
		if here then
			local nameW = math.min(math.ceil(A.TextWidth(row.name)) + 1, row.line2.nameW - 12)
			row.name:SetWidth(nameW)
			row.hereEdge:ClearAllPoints()
			row.hereEdge:SetPoint("CENTER", row, "TOPLEFT", L.NAME_X + nameW + 7, -14)
		end
		-- All done: the row steps back (0.55) with a grey tick. The mark before the count: ! to pick up, ? to hand in.
		local todo = S.mode ~= "loot" and not soon and not row.allDone and Todo(dungeon) or nil
		-- (LayoutList applies it: the fold's fades are a share of it.)
		row.restAlpha = ((not chosen) and S.mode ~= "loot" and row.allDone) and 0.55 or 1
		row:SetAlpha(row.restAlpha)
		row.todo = todo
		-- No mark on the rows (2026-11-24: "remove all the quest icons from these rows"): the count says it.
		row.mark:SetShown(false)
		if false then
			A.Set(row.mark, todo == "turnin" and "questTurnin" or "questNormal")
			local textW = A.TextWidth(row.progress)
			row.mark:ClearAllPoints()
			if todo == "turnin" then
				row.mark:SetSize(14, 14)
				row.mark:SetPoint("RIGHT", row, "LEFT", L.COUNT_X + L.COUNT_W - textW - 2, 0)
			else
				row.mark:SetSize(20, 20)
				row.mark:SetPoint("RIGHT", row, "LEFT", L.COUNT_X + L.COUNT_W - textW + 2, 0)
			end
		end
	end
	-- Recent runs: the date of the last kill or drop in grey.
	local recent = panel.recentRow
	if recent then
		recent.name:SetText("Recent runs")
		A.Color(recent.name, S.special == "recent" and A.GOLD or A.WHITE_INK)
		recent.range:SetText("")
		local last = ns.DungeonRuns and RecentOn() and ns.DungeonRuns.Recent().last
		recent.progress:SetText(last and (DayText(last)) or "")
		A.Color(recent.progress, A.GREY)
		LayoutListLine(recent)
		-- The date takes the count's column and the room left of it (no range here): "18 Mar" needs more than a
		-- count's 34; the name ends 6 before it.
		local dateW = 60
		local dateX = L.COUNT_X + L.COUNT_W - dateW
		recent.progress:ClearAllPoints()
		recent.progress:SetPoint("TOPLEFT", recent, "TOPLEFT", dateX, -9)
		recent.progress:SetWidth(dateW)
		recent.name:SetWidth(dateX - 6 - L.NAME_X)
		recent.line2 = { nameX = L.NAME_X, nameW = dateX - 6 - L.NAME_X, rangeX = dateX - 6, rangeW = 0, countX = dateX, countW = dateW,
			right = L.COUNT_X + L.COUNT_W }
		recent.restAlpha = 1
	end
	-- The raids: the level where the classic data has one, the opening date.
	for _, row in ipairs(panel.raidRows or {}) do
		local plan = RaidPlan(row.raidKey)
		local raid = S.mode == "loot" and ns.DungeonLoot and ns.DungeonLoot.Raid(row.raidKey)
		if raid then
			row.name:SetText(raid.name)
			A.Color(row.name, S.special == row.special and not searching and A.GOLD or raid.open and A.WHITE_INK or A.GREY)
			row.range:SetText("")
			local text, r, g, b = ns.DungeonLoot.Count(raid)
			if text == "" then text, r, g, b = raid.world and "" or raid.size .. " players", A.GREY[1], A.GREY[2], A.GREY[3] end
			row.progress:SetText(text)
			row.progress:SetTextColor(r, g, b)
			row.mark:Hide()
			row.restAlpha = 1
			LayoutListLine(row)
			LayoutEnd(row)
			Fit(row.progress)
			FitName(row)
		elseif plan then
			row.name:SetText(plan.name)
			A.Color(row.name, S.special == row.special and A.GOLD or A.WHITE_INK)
			local level
			for _, raid in ipairs(ns.Data.Raids or {}) do if raid.key == plan.key then level = raid.min end end
			row.range:SetText(level and tostring(level) or "")
			A.Color(row.range, A.GREY)
			row.progress:SetText((RaidDate(plan)) or "-")
			A.Color(row.progress, A.GREY)
			row.mark:Hide()
			row.restAlpha = 1
			LayoutListLine(row)
			FitName(row)
		end
	end
	LayoutList(panel)
end

local function DrawGuide(panel, dungeon, plan)
	local guiding = G.ActivePlan() == dungeon.key and not (G.ActiveOnly and G.ActiveOnly()) -- (one quest's plan: the chain page's button)
	panel.guide.guiding = guiding
	-- The list: "Guide all quests" (the prep plan for every quest here); a chain page: "Guide this chain" (the arrow to
	-- the action you are on there, DungeonsFinderZoom.lua). The user's words, 2026-11-24.
	panel.guide.listText = guiding and "Stop guiding" or "Guide all quests"
	panel.guide:SetText(panel.guide.listText)
	panel.guide:SetEnabled(guiding or plan.steps[1] ~= nil)
	if S.zoom and ns.DungeonFinderZoom then ns.DungeonFinderZoom.GuideText(panel) end
end

local function DrawRight(panel, dungeon)
	local plan = G.Plan(dungeon)
	panel.plan = plan
	local sorted = Sort(dungeon, plan)
	panel.sorted, panel.counts, panel.sortedKey = sorted, sorted.counts, dungeon.key or dungeon.name
	local stops = PathStops(dungeon, plan)
	panel.stops = stops
	panel.drawnKey = dungeon.key or dungeon.name
	A.SetTabLook(panel.tabs.quests, S.view == "quests")
	A.SetTabLook(panel.tabs.tips, S.view == "tips")
	DrawReady(panel, dungeon, sorted, plan)
	DrawCards(panel, dungeon, sorted)
	DrawGuide(panel, dungeon, plan)
	-- The zoomed quest redrawn in place (nothing replays); gone when its quest is not this dungeon's. It stays open
	-- under Tips (the user 2026-11-24: Tips is about the open quest, and Quests comes back to it), hidden there; in
	-- the middle of a switch the switch fades it.
	local Zoom = ns.DungeonFinderZoom
	if S.zoom and Zoom then
		local present = false
		for _, entry in ipairs(G.Quests(dungeon)) do if entry.key == S.zoom then present = true end end
		-- A card opens its chain's current step (card.key = cur.key), often a pre-quest not in G.Quests: any step of
		-- this dungeon's chains counts (report 20261124-234856: the open quest closed again on the next redraw).
		for _, list in pairs(panel.lists or {}) do
			for _, entry in ipairs(list) do
				for _, step in ipairs(entry.steps or {}) do if step.key == S.zoom then present = true end end
			end
		end
		if not present then
			S.zoom, S.zoomStep = nil, nil
		elseif S.view == "quests" then
			Zoom.Redraw(panel, dungeon)
		elseif not panel.switching then
			panel.detail:Hide()
		end
	end
	if not S.zoom and Zoom then Zoom.Away(panel) end
	-- The tips only while they are the view: the open quest's, else the dungeon's.
	if ns.DungeonFinderTips and S.view == "tips" then ns.DungeonFinderTips.Draw(panel, dungeon) end
	-- A redraw in the middle of a switch leaves the switch's own fades alone.
	if not panel.switching then
		panel.questsView:SetShown(S.view == "quests" and not S.zoom)
		if panel.tipsView then panel.tipsView:SetShown(S.view == "tips") end
		panel.questsView:SetAlpha(1)
		if panel.tipsView then panel.tipsView:SetAlpha(1) end
	end
end

-- Guarded drawing: an error in one part never takes the rest with it, and still reaches BugSack. A part is one walk of
-- the guide (0.99.131, DungeonGuide.Walk): every quest's way is judged once per part, not once per row.
local function Draw(fn, ...)
	local guide = ns.DungeonGuide
	local ok, err
	if guide and guide.Walk then ok, err = pcall(guide.Walk, fn, ...) else ok, err = pcall(fn, ...) end
	if not ok then
		S.lastError = tostring(err)
		-- Said in chat once (0.70.2: the panel came up empty in game and nothing said why - the error only went to the
		-- error handler, which shows nothing without BugSack or "Display Lua errors").
		if not S.errorSaid then
			S.errorSaid = true
			ns.Print("dungeon panel drawing error (shown once, /spookie probe lfg repeats it): " .. tostring(err))
		end
		local handler = geterrorhandler and geterrorhandler()
		if type(handler) == "function" then handler(err) end
	end
end

-- opts.bannerMotion: the banner swaps with its motion (a dungeon chosen).
function Render(finder, opts)
	local panel = panels[finder]
	if not (panel and panel:IsVisible()) then return end -- not while the window is closed
	-- (0.99.383: a raid's attunement guide lives on its raid's page in Dungeon quests only, DungeonsFinderAttune.lua)
	if ns.DungeonFinderAttune then ns.DungeonFinderAttune.Settle() end
	local all = G.All()
	if not (S.selected and all[S.selected]) then S.selected = OpeningOn() end
	local dungeon = all[S.selected]
	G.Prepare(dungeon)
	-- For me: its own left inset (the sources), banner and right column (DungeonsFinderForMe.lua); the dungeon tree,
	-- the banner and every view of the other two modes away.
	local forme = S.mode == "forme" and ns.ForMe ~= nil
	panel.header:SetShown(not forme)
	panel.listScroll:SetShown(not forme)
	if forme then
		panel.rightInset:Show()
		panel.listScroll.fadeTop:Hide()
		panel.listScroll.fadeBottom:Hide()
		panel.title:SetText(MODE_NAMES.forme)
		for _, frame in ipairs({ panel.tabs.quests, panel.tabs.tips, panel.guide }) do frame:Hide() end
		panel.questsView:Hide()
		if panel.tipsView then panel.tipsView:Hide() end
		if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panel) end
		if ns.DungeonLoot then Draw(ns.DungeonLoot.Hide, panel) end
		if ns.DungeonFinderRecent then Draw(ns.DungeonFinderRecent.Hide, panel) end
		Draw(ns.ForMe.Draw, panel)
		return
	end
	if ns.ForMe then Draw(ns.ForMe.Hide, panel) end
	local Pages = ns.DungeonFinderRecent
	local loot = S.mode == "loot" and ns.DungeonLoot ~= nil
	-- Dungeon loot on a dungeon or a raid: its own pane in place of the banner and the views (DungeonLootPane.lua).
	-- (a raid only one of the two knows - Dungeon loot has the Classic ones too: the other goes back to its dungeon)
	if S.special and S.special ~= "recent" then
		local known
		if loot then known = ns.DungeonLoot.ChosenRaid() else known = RaidPlan(S.special:match("^raid:(.+)$")) end
		if not known then S.special = nil end
	end
	local pane = loot and (S.special == nil or ns.DungeonLoot.ChosenRaid() ~= nil)
	panel.rightInset:SetShown(not pane)
	if pane then
		panel.title:SetText(MODE_NAMES.loot)
		for _, frame in ipairs({ panel.tabs.quests, panel.tabs.tips, panel.guide }) do frame:Hide() end
		panel.questsView:Hide()
		if panel.tipsView then panel.tipsView:Hide() end
		if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panel) end
		if Pages then Draw(Pages.Hide, panel) end
		if ns.DungeonFinderAttune then Draw(ns.DungeonFinderAttune.Hide, panel) end
		-- Another instance than before: its section opened, as its bosses hang under its row (folded again, it stays so).
		local shown = S.special or dungeon.key
		if panel.lootShown ~= shown then
			panel.lootShown = shown
			ns.DungeonLoot.State().folded = nil
			S.sections[S.special and "raids" or SectionOf(dungeon)] = true
		end
		Draw(DrawList, panel)
		Draw(ns.DungeonLoot.Draw, panel)
		return
	end
	-- A special page (wave 5: Recent runs, a raid) in either mode: its banner, its page; the views, their tabs and
	-- the footer's actions away (Dungeon loot keeps its search).
	if S.special and not (Pages and (S.special ~= "recent" or RecentOn()) and (S.special == "recent" or RaidsOn())) then S.special = nil end
	if S.special then
		panel.title:SetText(loot and MODE_NAMES.loot or MODE_NAMES.quests)
		Draw(DrawBanner, panel, dungeon, opts and opts.bannerMotion, Pages.Banner(S.special))
		Draw(DrawList, panel)
		for _, frame in ipairs({ panel.tabs.quests, panel.tabs.tips, panel.guide }) do frame:Hide() end
		panel.questsView:Hide()
		if panel.tipsView then panel.tipsView:Hide() end
		if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panel) end
		if ns.DungeonLoot then
			Draw(ns.DungeonLoot.Hide, panel)
			if loot and ns.DungeonLoot.ShowFooter then Draw(ns.DungeonLoot.ShowFooter, panel) end
		end
		-- A raid that asks for an attunement: its button on the banner, and its guide in the page's place while open.
		local Attune = ns.DungeonFinderAttune
		if Attune then
			Draw(Attune.Draw, panel, S.special)
			if panel.attuneShown then
				Draw(Pages.Hide, panel)
				return
			end
		end
		Draw(Pages.Draw, panel, S.special)
		return
	end
	if Pages then Draw(Pages.Hide, panel) end
	if ns.DungeonFinderAttune then
		ns.DungeonFinderAttune.Settle() -- (the special page may have been dropped just above)
		Draw(ns.DungeonFinderAttune.Hide, panel)
	end
	-- The banner first (drawn before the lists, so an error there cannot leave it empty).
	Draw(DrawBanner, panel, dungeon, opts and opts.bannerMotion)
	Draw(DrawList, panel)
	panel.title:SetText(MODE_NAMES.quests)
	-- What only the quests mode has: its view tabs, both views, the zoom and its footer.
	for _, frame in ipairs({ panel.tabs.quests, panel.tabs.tips, panel.guide }) do frame:Show() end
	if ns.DungeonLoot then Draw(ns.DungeonLoot.Hide, panel) end
	Draw(DrawRight, panel, dungeon)
end

-- The cards or the tips come in (a dungeon chosen, back from the zoom).
local function BodyIn(panel, delay)
	if S.mode ~= "quests" or S.zoom then return end
	if S.view == "tips" then
		if ns.DungeonFinderTips then ns.DungeonFinderTips.In(panel, delay) end
	else
		local frames = { panel.strip }
		panel.strip.y, panel.strip.x = L.STRIP_Y, 4
		for _, frame in ipairs(panel.cardOrder or {}) do frames[#frames + 1] = frame end
		ContentIn(frames, delay)
	end
end

-- A dungeon chosen in the tree: the tree's selected art slides (140 ms), the banner swaps, the old content goes (100 ms)
-- and the new comes in with a rise. In loot mode the loot view does its own (DungeonLoot.lua).
function SelectDungeon(finder, index)
	local panel = panels[finder]
	local fromY = panel and panel.treeSel and panel.treeSel:IsShown() and panel.treeSel.y or nil
	local was = S.selected
	local fromSpecial = S.special ~= nil
	if fromSpecial then was = nil end -- back from a special page: the dungeon comes in as a new one
	S.special = nil
	S.selected = index
	S.zoom, S.zoomStep, S.stop = nil, nil, nil
	G.Remember(index)
	if not panel then return end
	panel.questScroll:SetVerticalScroll(0)
	if panel.tipsScroll then panel.tipsScroll:SetVerticalScroll(0) end
	if S.mode == "loot" then
		if ns.DungeonLoot then ns.DungeonLoot.ClearSearch(panel) end
		GlideList(panel, function()
			Render(finder)
			if ns.DungeonLootTree then ns.DungeonLootTree.Reveal(panel) end
		end)
		return
	end
	if S.mode ~= "quests" or was == index or A.Quiet() then
		Render(finder, { bannerMotion = was ~= index })
		PlaceTreeSel(panel, fromY)
		return
	end
	-- The banner and the tree at once; the body after its old content went.
	local dungeon = G.All()[index]
	Draw(DrawBanner, panel, dungeon, true)
	Draw(DrawList, panel)
	PlaceTreeSel(panel, fromY)
	if ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panel) end
	local body = panel.body
	A.Animate(body, "swap", 0.1, 0, function(p) body:SetAlpha(1 - p) end, function()
		body:SetAlpha(1)
		Render(finder)
		BodyIn(panel, 0)
	end, A.EaseIn)
end

-- A special tree row chosen (wave 5: "recent", "raid:<key>"): the tree's selected art slides (140 ms) as for a
-- dungeon, the banner's words cross-fade, the page's content comes in with a 4-unit rise (DungeonsFinderRecent.lua).
function SelectSpecial(finder, special)
	local panel = panels[finder]
	local fromY = panel and panel.treeSel and panel.treeSel:IsShown() and panel.treeSel.y or nil
	local same = S.special == special
	S.special = special
	S.attune = nil -- (a raid's row clicked again: its own page, not its attunement guide)
	S.zoom, S.zoomStep, S.stop = nil, nil, nil
	if not panel then return end
	if ns.DungeonLoot and ns.DungeonLoot.ClearSearch then ns.DungeonLoot.ClearSearch(panel) end
	if S.mode == "loot" and special ~= "recent" then
		S.sections.raids = true
		GlideList(panel, function()
			Render(finder)
			if ns.DungeonLootTree then ns.DungeonLootTree.Reveal(panel) end
		end)
		return
	end
	Render(finder, { bannerMotion = not same })
	PlaceTreeSel(panel, fromY)
	if not same and ns.DungeonFinderRecent and ns.DungeonFinderRecent.In then ns.DungeonFinderRecent.In(panel) end
end

-- Quests <-> Tips: the old view out (100 ms), the new one in (200 ms from 60), in place.
function SetView(panel, view, animate)
	if view ~= "quests" and view ~= "tips" then view = "quests" end
	local was = S.view
	S.view = view -- until the window closes (never saved: every open starts on Quests)
	-- An open quest stays open (the user 2026-11-24): Tips shows its tips, Quests comes back to it, same step.
	if not (animate and was ~= view) or not panel.tipsView then
		A.Stop(panel.body, "view")
		panel.switching = nil
		Render(panel.finder)
		return
	end
	-- The quests side is the open quest's page when one is open, else the list.
	local quests = S.zoom and panel.detail or panel.questsView
	local old = was == "tips" and panel.tipsView or quests
	local new = view == "tips" and panel.tipsView or quests
	panel.switching = true
	Render(panel.finder)
	old:Show()
	new:Show()
	new:SetAlpha(0)
	A.Timeline(panel.body, "view", 0.26, function(seconds, last)
		if last then seconds = 1 end
		old:SetAlpha(1 - A.EaseIn(A.Part(seconds, 0, 0.1)))
		new:SetAlpha(A.EaseOut(A.Part(seconds, 0.06, 0.2)))
	end, function()
		panel.switching = nil
		old:Hide()
		old:SetAlpha(1)
		new:SetAlpha(1)
		new:Show()
	end)
end

-- Settings changed (or the quest log, the level, the client's answers): hook the window when it is there, show or
-- hide the tab, redraw the panel when it is up (in place: nothing replays).
G.OnChange(Guard(function()
	HookFinder()
	S.ListenRides()
	for finder in pairs(finderHooked) do
		if AnyTab(finder) then EnsureTab(finder) end
	end
	for finder in pairs(panels) do Render(finder) end
end))

-- A dungeon's quests from outside the window (right-click on its entrance pin on the map, a boss's loot on the map):
-- the window is never opened from addon code (0.80.0, rulebook "Blizzard windows: opened by the player, never from
-- addon code": LFGVanilla_ShowFrame / GroupFinderVanillaStyle_LoadUI from here ran ShowUIPanel and the window's OnShow
-- under our taint). Open (the player opened it): our tab, that dungeon shown and remembered, then after() - the
-- caller's own step (Dungeon loot's boss). Closed: the request is kept (S.armed, ARMED_FOR seconds) and done when the
-- player opens the window (key or micro button: LFGVanilla_ShowFrame's post-hook, HookGlobals); one chat line says
-- how. Not in combat. Returns true when it showed now. Below the window's level (Low) it opens the window itself, unless
-- kept (the request held through a fight: nothing opens by itself after it).
local ARMED_FOR = 300
function OpenDungeon(key, after, kept)
	local index
	for i, dungeon in ipairs(G.All()) do if dungeon.key == key then index = i end end
	if not index then return false end -- not in the list (a raid)
	local mode = DungeonMode()
	if not mode then return false end -- Dungeon quests and Dungeon loot both off: nothing to show it in
	if InCombatLockdown() then
		OpenAfterCombat({ key = key, after = after })
		return false
	end
	local style = C_LFGList.GetPremadeGroupFinderStyle and C_LFGList.GetPremadeGroupFinderStyle()
	if Enum.PremadeGroupFinderStyle and style ~= nil and style ~= Enum.PremadeGroupFinderStyle.Vanilla then return false end
	local finder = _G.LFGParentFrame
	HookFinder() -- hooks the window, or waits for its addon to load
	if not kept and (type(finder) ~= "table" or not finder:IsShown()) then finder = Low.Open() or finder end -- below its level: we open it
	if type(finder) ~= "table" or not finder:IsShown() then
		S.armed = { key = key, after = after, at = GetTime() }
		local hint = ns.Widgets and ns.Widgets.OpenHint and ns.Widgets.OpenHint("groupfinder") or "open the Looking For Group window"
		ns.Print(("%s: %s to see it in %s."):format(G.All()[index].name or key, hint, MODE_NAMES[mode]))
		return false
	end
	EnsureTab(finder)
	if not (AnyTab(finder) and TabOn()) then return false end
	S.sections[SectionOf(G.All()[index])] = true -- a right-click on a Later entrance shows its row
	-- On a tab that shows the dungeon (never For me), remembered like a tab click.
	if S.mode ~= mode and S.zoom and panels[finder] and ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panels[finder]) end
	S.mode = mode
	local db = Settings()
	if db then db.finderMode = mode end
	ShowOurs(finder, true, true)
	S.selected = index
	S.special = nil
	S.zoom, S.zoomStep, S.stop = nil, nil, nil
	G.Remember(index)
	Render(finder)
	local panel = panels[finder]
	if panel then
		PlaceTreeSel(panel)
		ScrollToRow(panel, index)
	end
	if after then after() end
	return true
end

-- The player opened the window: a request kept by OpenDungeon (or by DF.WhenOpen) is done now. Called from
-- LFGVanilla_ShowFrame's post-hook. Returns true when there was one.
function RunArmed()
	local armed = S.armed
	S.armed = nil
	if not armed or GetTime() - (armed.at or 0) > ARMED_FOR then return false end
	if armed.key then OpenDungeon(armed.key, armed.after)
	elseif armed.fn then armed.fn() end
	return true
end

-- fn() now when the window is open; else kept until the player opens it (one chat line: how). why: the line's start.
local function WhenOpen(fn, why)
	local finder = _G.LFGParentFrame
	if type(finder) ~= "table" or not finder:IsShown() then finder = Low.Open() or finder end -- below its level: we open it
	if type(finder) == "table" and finder:IsShown() then fn() return true end
	S.armed = { fn = fn, at = GetTime() }
	local hint = ns.Widgets and ns.Widgets.OpenHint and ns.Widgets.OpenHint("groupfinder") or "open the Looking For Group window"
	ns.Print(("%s: %s."):format(why or "Looking For Group", hint))
	return false
end

-- Another mode of the open panel, from inside it (For me's rows: "go there"): the switch is instant, as a side tab's;
-- index: the dungeon chosen there, its tree section unfolded and in sight. Remembered like a tab click.
local function GoTo(finder, mode, index)
	local panel = panels[finder]
	if not (panel and panel:IsShown()) then return false end
	local db = Settings()
	if not ModeOn(mode) then return false end
	S.mode = mode
	if db then db.finderMode = mode end
	if S.zoom and ns.DungeonFinderZoom then ns.DungeonFinderZoom.Away(panel) end
	S.zoom, S.zoomStep = nil, nil
	if mode == "quests" then
		S.view = "quests"
	end
	SetOurChecked(finder, true)
	CloseHooks(panel) -- the mode left: its plate, unseen
	if index and G.All()[index] then
		if S.selected ~= index then
			panel.questScroll:SetVerticalScroll(0)
			if panel.tipsScroll then panel.tipsScroll:SetVerticalScroll(0) end
		end
		S.selected = index
		S.special = nil
		G.Remember(index)
		S.sections[SectionOf(G.All()[index])] = true
	end
	Render(finder)
	if mode ~= "forme" then
		PlaceTreeSel(panel)
		if index then ScrollToRow(panel, index) end
	end
	return true
end

-- The pieces DungeonsFinderZoom.lua, DungeonsFinderPath.lua and DungeonLoot.lua build with: the same look, words and
-- motion as this file.
ns.DungeonFinderKit = {
	NewRing = NewRing, DrawRing = DrawRing, LootOn = function() return LootOn() end,
	QuestsOn = function() return QuestsOn() end, ForMeOn = function() return ForMeOn() end,
	-- A dungeon can be shown from outside the window (Dungeon quests or Dungeon loot on): the map pin's right-click.
	ShowsDungeons = function() return DungeonMode() ~= nil end,
	GoTo = function(finder, mode, index) return GoTo(finder, mode, index) end,
	Inset = Inset, GlideList = GlideList,
	L = L, S = S, G = G, A = A, Guard = Guard, Settings = Settings, Lift = Lift, Scroll = Scroll,
	-- The panel of Blizzard's window (nil before it is built); shown or not is the caller's to check.
	OpenPanel = function()
		local finder = _G.LFGParentFrame
		return type(finder) == "table" and panels[finder] or nil
	end,
	Render = function(finder, opts) Render(finder, opts) end,
	DrawList = function(panel) DrawList(panel) end,
	SelectDungeon = function(finder, index) SelectDungeon(finder, index) end,
	ScrollToRow = function(panel, index) ScrollToRow(panel, index) end,
	ContentIn = ContentIn, Objectives = Objectives, Focus = Focus, FullChain = FullChain, QuestRewards = QuestRewards,
	ZoneOf = ZoneOf, EJFile = EJFile,
	StopName = StopName, -- docs/harness/fixes0801.lua
	PathStops = PathStops, -- docs/harness/routeheap.lua
	Sort = Sort, CardLine = CardLine, -- docs/harness/questmaxlevel.lua
	-- Wave 5 (DungeonsFinderMap.lua, DungeonsFinderBoss.lua, DungeonsFinderRecent.lua, DungeonLoot.lua).
	RunsOpt = RunsOpt, Closed = Closed, RaidDate = RaidDate, RaidOpened = RaidOpened, RaidPlan = RaidPlan,
	DayText = DayText,
	DrawRunBlock = function(panel, dungeon, animate) return DrawRunBlock(panel, dungeon, animate) end,
	SelectSpecial = function(finder, special) SelectSpecial(finder, special) end,
	DrawParty = function(card, state) return DrawParty(card, state) end,
	PlaceTreeSel = function(panel, fromY) PlaceTreeSel(panel, fromY) end,
}

ns.DungeonFinder = {
	LootTab = function(finder) return lootTabs[finder] or nil end,
	ForMeTab = function(finder) return formeTabs[finder] or nil end,
	Tab = function(finder) return finderTabs[finder] or nil end,
	Panel = function(finder) return panels[finder] or nil end,
	State = function() return S end,
	-- Our panel up or away; refused while every side tab is off.
	Show = function(finder, on)
		if on and not TabOn() then return end
		ShowOurs(finder, on, true)
	end,
	BannerUsed = function() return bannerUsed end,
	OpenDungeon = function(key, after) return OpenDungeon(key, after) end,
	WhenOpen = function(fn, why) return WhenOpen(fn, why) end,
	Armed = function() return S.armed end,
	Layout = L,
}

--------------------------------------------------------------------------------
-- /spookie lfgprobe: what the panel drew with, for a bug report, in one paste
--------------------------------------------------------------------------------

local function Size(frame)
	if type(frame) ~= "table" or not frame.GetSize then return "-" end
	local w, h = frame:GetSize()
	return ("%s x %s"):format(w and math.floor(w + 0.5) or "?", h and math.floor(h + 0.5) or "?")
end

local PROBE_FILES = { A.MASK, A.QUEST_BG, A.DICE, A.FILE.ringFill, A.FILE.dragon, A.FILE.dragonRare, A.FILE.spark, A.FILE.softDisc,
	A.FILE.spinner, A.FILE.line, A.FILE.dash }
local PROBE_NPC = 3412 -- Nogg (Orgrimmar), the mockup's quest giver

function ns.DungeonFinder.Probe()
	local finder = _G.LFGParentFrame
	ns.Print(("lfgprobe: window %s, loaded %s, shown %s"):format(type(finder) == "table" and "yes" or "no",
		tostring(C_AddOns.IsAddOnLoaded(FINDER_ADDON)), tostring(type(finder) == "table" and finder:IsShown())))
	-- Atlases the v3 panel draws with (known yes / no; each has a fallback in its chain).
	local missing = {}
	for _, name in ipairs(A.PROBE_ATLASES) do if not HasAtlas(name) then missing[#missing + 1] = name end end
	ns.Print(("  atlases: %d of %d known%s"):format(#A.PROBE_ATLASES - #missing, #A.PROBE_ATLASES,
		#missing > 0 and ("; missing: " .. table.concat(missing, ", ")) or ""))
	local test = UIParent:CreateTexture(nil, "BACKGROUND")
	local files = {}
	for _, file in ipairs(PROBE_FILES) do files[#files + 1] = (file:match("[^\\]+$") or file) .. " " .. (test:SetTexture(file) ~= false and "yes" or "no") end
	ns.Print("  files: " .. table.concat(files, ", "))
	-- Per dungeon: its Encounter Journal painting (found yes/no).
	local found, absent = 0, {}
	for _, dungeon in ipairs(G.All()) do
		local file = EJFile(dungeon)
		if file then
			if test:SetTexture(file) ~= false then found = found + 1 else absent[#absent + 1] = file:match("[^\\]+$") end
		end
	end
	test:Hide()
	ns.Print(("  banner paintings: %d found, %d missing%s"):format(found, #absent, #absent > 0 and (": " .. table.concat(absent, ", ")) or ""))
	-- What each piece drew with (only the ones not drawn with their first choice).
	local fallen = {}
	for piece, source in pairs(A.used) do
		local chain = A.ART[piece]
		local first = chain and chain[1] and (chain[1].atlas or chain[1].file)
		if first and source ~= first then fallen[#fallen + 1] = piece .. " " .. (tostring(source):match("[^\\]+$") or tostring(source)) end
	end
	table.sort(fallen)
	ns.Print("  drawn with a fallback: " .. (#fallen > 0 and table.concat(fallen, ", ") or "none"))
	-- The model: SetCreature and SetDisplayInfo on a PlayerModel, the model file at once and a second later.
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, UIParent)
	if ok and type(model) == "table" then
		model:SetSize(1, 1)
		model:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10)
		local okCreature, errCreature = pcall(model.SetCreature, model, PROBE_NPC)
		local fileCreature = model.GetModelFileID and model:GetModelFileID()
		local okDisplay, errDisplay = pcall(model.SetDisplayInfo, model, 4602)
		local fileDisplay = model.GetModelFileID and model:GetModelFileID()
		ns.Print(("  model: SetCreature(%d) %s, file %s; SetDisplayInfo(4602) %s, file %s"):format(PROBE_NPC,
			okCreature and "ok" or ("error " .. tostring(errCreature)), tostring(fileCreature),
			okDisplay and "ok" or ("error " .. tostring(errDisplay)), tostring(fileDisplay)))
		-- The whole-body fit (UI/ModelFit.lua) on a box the size of the quest zoom's, unseen: how it framed display 4602
		-- (bounds from the ModelScene probe, or the fallback), two seconds on when the bounds have had time to come.
		model:SetAlpha(0)
		model:SetSize(162, 176)
		ns.ModelFit.Attach(model)
		ns.ModelFit.Fit(model)
		C_Timer.After(2, function()
			ns.ModelFit.Fit(model)
			ns.Print("  model fit: " .. ns.ModelFit.Describe(model))
			model:Hide()
			-- The last map pin / hunter pet tooltip model, as it was framed (hover one before the probe to fill it).
			local area = ns.TooltipModel and ns.TooltipModel.Area and ns.TooltipModel.Area()
			if area and area.model then ns.Print("  tooltip model fit: " .. ns.ModelFit.Describe(area.model)) end
		end)
	end
	ns.Print(("  side tab art common-sidetab: %s; tab icon %s; Cooldown ring %s"):format(HasAtlas(TAB_ART) and "yes" or "no",
		tostring(type(finder) == "table" and finderTabs[finder] and finderTabs[finder].iconFile or "-"),
		tostring(type(CooldownFrame_SetDisplayAsPercentage) == "function")))
	local panel = type(finder) == "table" and panels[finder] or nil
	ns.Print(("  sizes: window %s, panel %s, tree %s, right %s, banner %s, UI scale %s"):format(Size(finder), Size(panel),
		Size(panel and panel.treeInset), Size(panel and panel.rightInset), Size(panel and panel.header), tostring(UIParent:GetEffectiveScale())))
	if panel then
		ns.Print(("  mode %s, view %s, zoomed %s, stops %d, cards %d, banner %s, stone %s, inset %s"):format(tostring(S.mode), tostring(S.view),
			tostring(S.zoom), panel.stops and #panel.stops or 0, panel.questsShown or 0, tostring(panel.bannerSource),
			tostring(panel.stoneSource), tostring(panel.rightInset.painting.source)))
	end
	ns.Print("  last drawing problem: " .. tostring(S.lastError or "none"))
	-- What can be seen (0.70.2: the panel came up empty in game): each part shown / visible / its alpha.
	if panel then
		local function V(frame)
			if type(frame) ~= "table" or not frame.IsShown then return "-" end
			local alpha = frame.GetEffectiveAlpha and frame:GetEffectiveAlpha() or frame:GetAlpha()
			return ("%s/%s/%.2f"):format(frame:IsShown() and "s" or "h", frame:IsVisible() and "v" or "i", tonumber(alpha) or -1)
		end
		local rows = 0
		for _, child in ipairs({ panel.listScroll and panel.listScroll:GetScrollChild() and panel.listScroll:GetScrollChild():GetChildren() or nil }) do
			if type(child) == "table" and child.IsShown and child:IsShown() then rows = rows + 1 end
		end
		ns.Print(("  seen (shown/visible/alpha): panel %s, col %s, body %s, header %s, tree %s (%d rows shown), quests %s, intro %s"):format(
			V(panel), V(panel.col), V(panel.body), V(panel.header), V(panel.listScroll), rows, V(panel.questsView),
			tostring(ns.Hook and ns.Hook.IsShown and ns.Hook.IsShown(panel.col))))
		ns.Print(("  motion: reduced %s, speed %s, in combat %s"):format(tostring(ns.Motion and ns.Motion.reduced),
			tostring(ns.Motion and ns.Motion.speed), tostring(InCombatLockdown())))
	end
	local fonts = {}
	for object, size in pairs(A.fontsUsed) do
		local font = _G[object]
		fonts[#fonts + 1] = object .. (type(font) == "table" and "" or " (missing)") .. " " .. tostring(size)
	end
	table.sort(fonts)
	ns.Print("  fonts: " .. table.concat(fonts, ", "))
	if ns.DungeonLoot and ns.DungeonLoot.Probe then ns.DungeonLoot.Probe() end
	if ns.ForMe and ns.ForMe.Probe then ns.ForMe.Probe() end
	if not panel then ns.Print("  (open the window and the Dungeon quests tab once for the panel's sizes)") end
end
