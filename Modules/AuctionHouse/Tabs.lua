-- Our tabs on the Auction House (Prices, Deals), after Blizzard's Buy / Sell / Auctions and looking like them
-- (docs/mockups/ah-sell-history-deals.html). Blizzard's AH state is never written:
--   * the tabs sit on a row frame of our own, never in AuctionHouseFrame.Tabs, and PanelTemplates_SetNumTabs is
--     never called on the AH frame (github.com/Auctionator/LibAHTab/wiki/The-Issue);
--   * AuctionHouseFrame:SetDisplayMode is never called and .displayMode never written. 0.30.0 did (LibAHTab's
--     SetDisplayMode({}) trick) and the review found it taints displayMode, which ContainerFrame reads on every bag
--     click while the AH is open: right-click use of a bag item could be blocked until /reload (2026-09-30).
--     Instead our page is laid over Blizzard's content (opaque, above it, taking the mouse) while Blizzard's page
--     stays as it was underneath.
--   * PanelTemplates_SelectTab / DeselectTab only show, hide and enable the tab's own widgets (SharedUIPanelTemplates
--     :598-638), so they are used on Blizzard's tabs for the look.
-- Going back: any SetDisplayMode (a Blizzard tab, a bag click that picks an item to sell) hides our page; the tab
-- of the mode now showing is drawn selected again, since Blizzard skips that when the mode did not change.
-- SetDisplayMode itself is never hooked (rulebook, build 70291): T.OnDisplayMode follows what it shows and its callers.
local _, ns = ...

local T = { pages = {}, order = {} }
ns.AuctionTabs = T

local Guard = ns.Guard("auction")
local row -- the frame our tabs hang on
local RANK = { prices = 1, deals = 2, trader = 3 } -- left to right after Blizzard's Auctions tab
local PAGE_LEVEL = 100-- above Blizzard's pages (their frames sit a few levels over the window), below its border (500+)
-- Some of Blizzard's AH widgets have a fixed frameLevel: the Auctions page's top tab (300, AuctionsFrame.xml:56), the
-- sell pages' item slot, Post button and Buyout Mode box (350, SellFrame.xml:210/259, ItemSellFrame.xml:6). They
-- showed through our page and took clicks (a Post press from our Prices page). The page's rim goes above the highest
-- of them, still under the portrait (400): the page and its children sit up to about 7 levels over it.
local FIXED_LEVEL_WIDGETS = {
	{ "AuctionsFrame", "AuctionsTab" },
	{ "ItemSellFrame", "ItemDisplay" }, { "ItemSellFrame", "PostButton" }, { "ItemSellFrame", "BuyoutModeCheckButton" },
	{ "CommoditiesSellFrame", "ItemDisplay" }, { "CommoditiesSellFrame", "PostButton" },
	{ "WoWTokenSellFrame", "ItemDisplay" },
}
local ABOVE_FIXED = 10
local MAX_LEVEL = 380
-- Two more of Blizzard's widgets cannot be covered by frame level at all: the favourite stars in its lists are HIGH
-- strata (AuctionHouseFavoriteButtonBaseTemplate, Blizzard_AuctionHouseSharedTemplates.xml:165) and the item sell
-- page's DisabledOverlay during a multisell is level 1500 (Blizzard_AuctionHouseItemSellFrame.xml:27); both showed
-- through our page and took its clicks. So each page is two frames:
--   * the rim, MEDIUM like the AH, at PageLevel(): the dark backdrop over all of Blizzard's content and the foot strip.
--     It stays under the AH's border (500+) and portrait (400), as before;
--   * the page (what build() fills), HIGH while shown, over the stars and the overlay. It paints its own backdrop only
--     from COVER_TOP down - the lists' area, below the portrait (it reaches 55 under the AH's top) - and the content
--     of our pages keeps clear of the portrait and the border. Our pages follow the window's grid (0.99.111,
--     docs/mockups/ah-overhaul.html): the header band centred on y 50 with its first item at x 66 (the portrait's
--     ring ends near x 50 there), a 140-wide button at x 614, the i at x 759-791, the lists from y 73-74, the foot's
--     main button 158 x 22 at x 639.
-- A bag window overlapping the page would be drawn under a HIGH page (bags are MEDIUM, ContainerFrame.xml:231/308),
-- so while one does, the page goes back to MEDIUM: the bag stays usable, the stars may show again.
local COVER_TOP = 36 -- page units from its top (24 under the AH's top): the cover starts 60 under the AH's top
local BAG_CHECK = 0.25 -- seconds between bag overlap checks while a page is open
-- A page added with opts.window (Deals, 0.99.111, docs/mockups/ah-overhaul.html "no black plate"): the rim, the cover
-- and the foot show the window's own background instead of the dark fill - copies of Blizzard's own Bg and
-- TopTileStreaks textures, laid exactly over the originals (same anchors, so the tiling lines up) and clipped to our
-- rectangles, so Blizzard's page underneath stays covered and the money box and tabs outside stay Blizzard's.
-- The help "i" of every page sits where Blizzard keeps its square icon button (the refresh button): x 759-791,
-- centred on y 50, scaled to its 32 units (HELP_SCALE of Blizzard's 46-unit help-plate i).
local HELP_X, HELP_Y, HELP_SCALE = 775, 50, 0.68

local function PageLevel()
	local level = AuctionHouseFrame:GetFrameLevel() + PAGE_LEVEL
	for _, path in ipairs(FIXED_LEVEL_WIDGETS) do
		local parent = AuctionHouseFrame[path[1]]
		local widget = type(parent) == "table" and parent[path[2]]
		if type(widget) == "table" and widget.GetFrameLevel then
			level = math.max(level, widget:GetFrameLevel() + ABOVE_FIXED)
		end
	end
	return math.min(level, MAX_LEVEL)
end

-- Two frames overlap on screen (both rectangles in screen pixels: bags and the AH may have different scales).
local function Overlap(a, b)
	local al, ab, aw, ah = a:GetRect()
	local bl, bb, bw, bh = b:GetRect()
	if not (al and ab and aw and ah and bl and bb and bw and bh) then return false end
	local as, bs = a:GetEffectiveScale(), b:GetEffectiveScale()
	al, ab, aw, ah = al * as, ab * as, aw * as, ah * as
	bl, bb, bw, bh = bl * bs, bb * bs, bw * bs, bh * bs
	return al < bl + bw and bl < al + aw and ab < bb + bh and bb < ab + ah
end

-- A shown bag window over the page's area: Blizzard's combined bags or one of its single bag frames.
local function BagOver(rim)
	local bags = { ContainerFrameCombinedBags }
	for i = 1, NUM_CONTAINER_FRAMES or 13 do bags[#bags + 1] = _G["ContainerFrame" .. i] end
	for _, bag in ipairs(bags) do
		if type(bag) == "table" and bag.IsVisible and bag:IsVisible() and Overlap(rim, bag) then return true end
	end
	return false
end

-- A copy of one of Blizzard's window textures (read only: its file or atlas and tiling), laid over the original.
local function CopyRegion(holder, region, layer)
	if type(region) ~= "table" or type(region.GetTexture) ~= "function" then return nil end
	local tex = holder:CreateTexture(nil, layer)
	local atlas = region.GetAtlas and region:GetAtlas()
	if type(atlas) == "string" and atlas ~= "" then
		tex:SetAtlas(atlas)
	else
		local file = region:GetTexture()
		if not file then return nil end
		tex:SetTexture(file, "REPEAT", "REPEAT")
	end
	if region.GetHorizTile and tex.SetHorizTile then tex:SetHorizTile(region:GetHorizTile() and true or false) end
	if region.GetVertTile and tex.SetVertTile then tex:SetVertTile(region:GetVertTile() and true or false) end
	tex:SetAllPoints(region)
	return tex
end

-- The window's background, clipped to `area` (a frame of ours): a clipping frame over the area, holding copies of
-- Blizzard's Bg and TopTileStreaks at their own places. Without Blizzard's Bg (another client): the dark fill.
local function WindowPlate(parent, area)
	local clip = CreateFrame("Frame", nil, parent)
	clip:SetAllPoints(area)
	clip:SetClipsChildren(true)
	local holder = CreateFrame("Frame", nil, clip)
	holder:SetAllPoints(AuctionHouseFrame)
	local bg = CopyRegion(holder, AuctionHouseFrame.Bg, "BACKGROUND")
	CopyRegion(holder, AuctionHouseFrame.TopTileStreaks, "BORDER")
	if not bg then
		local fill = holder:CreateTexture(nil, "BACKGROUND", nil, -8)
		fill:SetAllPoints(clip)
		fill:SetColorTexture(0.07, 0.07, 0.07, 1)
	end
	clip.holder, clip.bg = holder, bg
	return clip
end
T.WindowPlate = WindowPlate -- docs/harness/ahlook.lua

-- The plates sit at their owner's own level; text never sits on an owner that has a plate (frames at one level draw in
-- no set order, review 0.99.111): a window page's own text goes on its text layers (frame.textLayer,
-- frame.foot.textLayer), two levels over the plate. Set each time the levels change.
local function LevelPlates(page)
	for _, plate in ipairs(page.plates or {}) do
		local level = plate.owner:GetFrameLevel()
		plate.clip:SetFrameLevel(level)
		plate.clip.holder:SetFrameLevel(level)
		if plate.owner.textLayer then plate.owner.textLayer:SetFrameLevel(level + 2) end
	end
end

-- HIGH unless a bag window overlaps; always a level over the rim. page.strata says which (docs/harness/run.lua).
function T.Raise(page)
	local strata = BagOver(page.rim) and "MEDIUM" or "HIGH"
	if page.strata ~= strata then
		page.strata = strata
		page.frame:SetFrameStrata(strata)
	end
	page.frame:SetFrameLevel(page.rim:GetFrameLevel() + 1)
	if page.frame.foot then page.frame.foot:SetFrameLevel(page.rim:GetFrameLevel() + 2) end
	LevelPlates(page)
end

local function BlizzardTabs()
	local frame = AuctionHouseFrame
	return { frame.BuyTab, frame.SellTab, frame.AuctionsTab }
end

local function HidePages()
	for _, id in ipairs(T.order) do
		local page = T.pages[id]
		PanelTemplates_DeselectTab(page.tab)
		page.frame:Hide()
		page.rim:Hide()
	end
	T.current = nil
end

-- Blizzard's tab for the mode on show, drawn selected; the title back to Blizzard's.
local function RestoreBlizzardTab()
	local frame = AuctionHouseFrame
	local index = frame.tabsForDisplayMode and frame.displayMode and frame.tabsForDisplayMode[frame.displayMode]
	local tab = index and frame.Tabs and frame.Tabs[index]
	if type(tab) == "table" then PanelTemplates_SelectTab(tab) end
	-- taint: allowed - sets the title text only (SetTitle -> the title FontString's SetText); no field is written
	if frame.UpdateTitle then frame:UpdateTitle() end
end

function T.Select(id)
	local page = T.pages[id]
	if not page or not page.shown or not AuctionHouseFrame then return end
	if T.current == id then return end -- a second click would refill the page and cancel a purchase in flight
	HidePages()
	for _, tab in ipairs(BlizzardTabs()) do
		if type(tab) == "table" then PanelTemplates_DeselectTab(tab) end
	end
	PanelTemplates_SelectTab(page.tab)
	AuctionHouseFrame:SetTitle(page.title) -- taint: allowed - the title FontString's SetText only, as UpdateTitle above
	T.current = id
	page.rim:SetFrameLevel(PageLevel())
	page.rim:Show()
	T.Raise(page)
	page.frame:Show()
	if page.OnShow then Guard(page.OnShow)(page.frame) end
	-- The page's first-run introduction (UI/Hook.lua; nil when seen or in combat).
	if page.hook and ns.Hook then ns.Hook.Show(page.frame, page.hook(page.frame)) end
end

-- Back to Blizzard's own tab with none of ours selected (the self-test putting the AH back as it found it).
function T.Leave()
	if not (T.current and AuctionHouseFrame) then return end
	HidePages()
	RestoreBlizzardTab()
end

-- Only the shown tabs, in order: the first one shown sits right after Blizzard's Auctions tab.
local function Place()
	local previous = AuctionHouseFrame.AuctionsTab
	for _, id in ipairs(T.order) do
		local page = T.pages[id]
		if page.shown then
			page.tab:ClearAllPoints()
			page.tab:SetPoint("TOPLEFT", previous, "TOPRIGHT", 3, 0) -- Blizzard's own gap (PanelTemplates_AnchorTabs)
			previous = page.tab
		end
	end
end

-- A tab of ours follows its switch (pricesTab, dealsTab; 0.88.9, plan 2026-10-12 Task 17): the row draws only the
-- shown ones. Hiding the tab whose page is up hands the window back to Blizzard's own tab.
function T.SetShown(id, shown)
	local page = T.pages[id]
	if not page then return end
	shown = shown and true or false
	if page.shown == shown then return end
	page.shown = shown
	page.tab:SetShown(shown)
	if not shown and T.current == id then T.Leave() end
	Place()
end

function T.Shown(id)
	local page = T.pages[id]
	return page ~= nil and page.shown
end

-- id, the tab's label, the window title while it is open, build(frame) fills the page once, onShow(frame) on each
-- open. The page covers the AH's content area: under the title bar, above the money row. hook(frame) (optional) gives
-- the page's first-run introduction (UI/Hook.lua, Blizzard's look), shown after onShow; its "i" sits where Blizzard
-- keeps its square icon button (x 759-791, centred on y 50; 0.99.111: it sat on the portrait's ring before) while the
-- page is up. opts.window: the window's own background instead of the dark fill (above).
function T.Add(id, label, title, build, onShow, hook, opts)
	if T.pages[id] or not AuctionHouseFrame then return T.pages[id] and T.pages[id].frame end
	if not row then
		row = CreateFrame("Frame", nil, AuctionHouseFrame)
		row:SetAllPoints()
	end
	local tab = CreateFrame("Button", nil, row, "AuctionHouseFrameTabTemplate")
	tab:SetText(label)
	tab:SetScript("OnClick", Guard(function()
		PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
		T.Select(id)
	end))
	PanelTemplates_DeselectTab(tab)
	local rim = CreateFrame("Frame", nil, AuctionHouseFrame)
	rim:SetPoint("TOPLEFT", 4, -24)
	rim:SetPoint("BOTTOMRIGHT", -4, 29)
	rim:EnableMouse(true) -- Blizzard's page underneath gets no clicks
	rim:EnableMouseWheel(true)
	rim:SetScript("OnMouseWheel", function() end)
	local window = opts and opts.window and true or false
	local plates = {}
	if window then
		plates[#plates + 1] = { owner = rim, clip = WindowPlate(rim, rim) }
	else
		local backdrop = rim:CreateTexture(nil, "BACKGROUND", nil, -8)
		backdrop:SetAllPoints()
		backdrop:SetColorTexture(0.07, 0.07, 0.07, 1)
	end
	local frame = CreateFrame("Frame", nil, rim)
	frame:SetAllPoints()
	frame:EnableMouse(true) -- the stars underneath get no clicks
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function() end)
	if window then
		local area = CreateFrame("Frame", nil, frame)
		area:SetPoint("TOPLEFT", 0, -COVER_TOP)
		area:SetPoint("BOTTOMRIGHT")
		plates[#plates + 1] = { owner = frame, clip = WindowPlate(frame, area) }
	else
		local cover = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
		cover:SetPoint("TOPLEFT", 0, -COVER_TOP)
		cover:SetPoint("BOTTOMRIGHT")
		cover:SetColorTexture(0.07, 0.07, 0.07, 1)
	end
	-- The bottom strip right of the money box: Blizzard's Cancel Auction / Bid / Buyout bars live there and showed
	-- under our page. Covered, never hidden (hiding Blizzard's frames from here would taint them). On the rim: it
	-- sits on the AH's bottom border.
	local foot = CreateFrame("Frame", nil, rim)
	foot:SetPoint("TOPLEFT", AuctionHouseFrame, "BOTTOMLEFT", 173, 29) -- clear of the money border's right cap
	foot:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -4, 3)
	foot:EnableMouse(true)
	if window then
		plates[#plates + 1] = { owner = foot, clip = WindowPlate(foot, foot) }
	else
		local footBackdrop = foot:CreateTexture(nil, "BACKGROUND", nil, -8)
		footBackdrop:SetAllPoints()
		footBackdrop:SetColorTexture(0.07, 0.07, 0.07, 1)
	end
	frame.foot = foot
	if window then
		-- The page's and the foot's own text (Deals: the summary, the scan's time, the foot's lines) on a layer of its
		-- own over the plates.
		for _, owner in ipairs({ frame, foot }) do
			owner.textLayer = CreateFrame("Frame", nil, owner)
			owner.textLayer:SetAllPoints()
		end
	end
	frame:Hide()
	rim:Hide()
	local page = { tab = tab, frame = frame, rim = rim, title = title, OnShow = onShow, hook = hook, shown = true, window = window, plates = plates }
	if hook and ns.Hook then
		frame.help = ns.Hook.HelpButton(frame, nil, function() return hook(frame) end)
		frame.help:SetScale(HELP_SCALE)
		frame.help:SetPoint("CENTER", AuctionHouseFrame, "TOPLEFT", HELP_X / HELP_SCALE, -HELP_Y / HELP_SCALE)
	end
	-- A bag window moved over the page or away from it while it is open.
	local waited = 0
	rim:SetScript("OnUpdate", Guard(function(_, elapsed)
		waited = waited + elapsed
		if waited < BAG_CHECK then return end
		waited = 0
		T.Raise(page)
	end))
	T.pages[id] = page
	-- In RANK order, not the order the tabs were added: a tab whose switch went on later (lazy start) still sits in
	-- its own place.
	T.order[#T.order + 1] = id
	table.sort(T.order, function(a, b) return (RANK[a] or 99) < (RANK[b] or 99) end)
	Place()
	Guard(build)(frame)
	return frame
end

-- Blizzard's display mode set, fn(AuctionHouseFrame) right after. Not hooksecurefunc(AuctionHouseFrame,
-- "SetDisplayMode"): on build 70291 a hook on a Blizzard frame's Lua method made Blizzard's own later calls of it fail
-- (docs/FOREVER-RULEBOOK.md "hooksecurefunc on a Blizzard manager frame broke its own event handler"). Followed instead,
-- each with no frame of delay:
--   * OnShow of the pages SetDisplayMode shows (AuctionHouseFrameDisplayMode: BrowseResultsFrame, ItemSellFrame,
--     AuctionsFrame...; .displayMode is written before they show): every change of mode - its tabs, a category or a
--     search, a browse result, a bag item put up for sale (SetPostItem), the favourites query and Buy on open;
--   * OnClick of Blizzard's tabs (AuctionHouseFrameDisplayModeTabMixin:OnClick): a tab clicked with its mode unchanged;
--   * ContainerFrameItemButton_OnClick (a global), when the clicked item is now in a sell slot: a bag item put up for
--     sale with the sell mode unchanged (SetPostItem's SetDisplayMode returns early then).
-- A change may reach a listener twice (a tab click shows a page and is a click): listeners must not mind.
local modeListeners, modeWatched = {}, false
local SELL_FRAMES = { "ItemSellFrame", "CommoditiesSellFrame", "WoWTokenSellFrame" }

local function ModeChanged()
	for _, fn in ipairs(modeListeners) do fn(AuctionHouseFrame) end
end

-- The clicked bag slot is the item in one of Blizzard's sell slots: SetPostItem took it.
local function PostedFrom(button)
	local frame = AuctionHouseFrame
	if type(button) ~= "table" or not (button.GetBagID and button.GetID) then return false end
	local bag, slot = button:GetBagID(), button:GetID()
	for _, key in ipairs(SELL_FRAMES) do
		local sell = frame[key]
		local location = type(sell) == "table" and type(sell.GetItem) == "function" and sell:GetItem()
		if type(location) == "table" and location.GetBagAndSlot then
			local itemBag, itemSlot = location:GetBagAndSlot()
			if itemBag == bag and itemSlot == slot then return true end
		end
	end
	return false
end

local function WatchDisplayMode()
	if modeWatched or not AuctionHouseFrame then return end
	modeWatched = true
	local frame = AuctionHouseFrame
	local pages = {}
	if type(AuctionHouseFrameDisplayMode) == "table" then
		for _, mode in pairs(AuctionHouseFrameDisplayMode) do
			if type(mode) == "table" then
				for _, key in ipairs(mode) do pages[key] = true end
			end
		end
	end
	for key in pairs(pages) do
		local page = frame[key]
		if type(page) == "table" and type(page.HookScript) == "function" then page:HookScript("OnShow", Guard(ModeChanged)) end
	end
	if type(frame.Tabs) == "table" then
		for _, tab in ipairs(frame.Tabs) do
			if type(tab) == "table" and type(tab.HookScript) == "function" then tab:HookScript("OnClick", Guard(ModeChanged)) end
		end
	end
	if type(ContainerFrameItemButton_OnClick) == "function" then
		hooksecurefunc("ContainerFrameItemButton_OnClick", Guard(function(button)
			if frame:IsShown() and PostedFrom(button) then ModeChanged() end
		end))
	end
end

function T.OnDisplayMode(fn)
	if not AuctionHouseFrame then return end
	WatchDisplayMode()
	modeListeners[#modeListeners + 1] = fn
end

local hooked
function T.Hook()
	if hooked or not AuctionHouseFrame then return end
	hooked = true
	-- Rulebook "hooksecurefunc on a Blizzard manager frame..." (build 70291): no hook on SetDisplayMode.
	T.OnDisplayMode(Guard(function()
		if not T.current then return end
		HidePages()
		RestoreBlizzardTab()
	end))
	-- Closing with one of ours open: the next open is Blizzard's own, with no tab of ours selected.
	-- Blizzard's tab is drawn selected again here: on reopen its SetDisplayMode may see the same mode and skip that.
	AuctionHouseFrame:HookScript("OnHide", Guard(function()
		if not T.current then return end
		HidePages()
		RestoreBlizzardTab()
	end))
end
