-- The Library Books tracker (split out of LibraryBooks.lua 2026-10-19, behaviour unchanged: that chunk was at Lua's
-- 200 locals): the tracker block, its place and move mode, and "This zone". Loaded after LibraryBooksPlan.lua; what it
-- shares with LibraryBooks.lua comes through ns.LibraryBooksKit (the picked book through Kit.Picked/SetPicked).

local _, ns = ...

local Books = ns.LibraryBooks
local Kit = ns.LibraryBooksKit
local Guard = ns.Guard("library books")
local Animate, Look, BOOK_ATLAS, BOOK_FILE = Kit.Animate, Kit.Look, Kit.BOOK_ATLAS, Kit.BOOK_FILE
local TURNIN_ATLAS, TURNIN_FILE, TICK_ATLAS = Kit.TURNIN_ATLAS, Kit.TURNIN_FILE, Kit.TICK_ATLAS
local TICK_FILE, HEADER_ATLAS, COLLAPSE_ATLAS = Kit.TICK_FILE, Kit.HEADER_ATLAS, Kit.COLLAPSE_ATLAS
local EXPAND_ATLAS, COLLAPSE_FILE, EXPAND_FILE, GOLD = Kit.EXPAND_ATLAS, Kit.COLLAPSE_FILE, Kit.EXPAND_FILE, Kit.GOLD
local TRACK_HEAD, TRACK_LINE, C_YELLOW, C_GREY, DB = Kit.TRACK_HEAD, Kit.TRACK_LINE, Kit.C_YELLOW, Kit.C_GREY, Kit.DB
local TrackerMode, Data, Combat, Font, Side = Kit.TrackerMode, Kit.Data, Kit.Combat, Kit.Font, Kit.Side
local Banked, State, Pool, Counts, GoalBooks = Kit.Banked, Kit.State, Kit.Pool, Kit.Counts, Kit.GoalBooks
local PlayerZone, NextBook, Place, City = Kit.PlayerZone, Kit.NextBook, Kit.Place, Kit.City
local TurnInPlace, GuideTo, Refresh = Kit.TurnInPlace, Kit.GuideTo, Kit.Refresh

--------------------------------------------------------------------------------
-- The tracker block (off until ticked on the board)
--------------------------------------------------------------------------------

local tracker
local trackerCollapsed = false

-- Shift-click on the header: the tracker off (the board's "Show the tracker" unticked), and how to bring it back.
function Books.Untrack()
	ns.SetOption("navigation", "booksTracker", "off")
	if tracker then ns.Tip:Hide(tracker.head) end
	ns.Print('Library Books tracker hidden. To bring it back, tick "Show the tracker" on the Library Books board (/spookie books).')
end

-- The first block's top under the header line: 33, as the Cozy Sleeping Bag's (SleepingBag.lua BLOCK_Y); 30 sat the
-- book icon and title against the line (report 2026-10-11).
local BLOCK_Y = 33

local function TrackerBlock(i)
	local block = tracker.blocks[i]
	if block then return block end
	block = CreateFrame("Button", nil, tracker)
	block:SetSize(250, 46)
	block.icon = block:CreateTexture(nil, "ARTWORK")
	block.title = Font(block, "ObjectiveTrackerLineFont", TRACK_HEAD)
	block.title:SetPoint("TOPLEFT", 26, 0)
	block.title:SetWidth(224)
	block.title:SetWordWrap(false)
	block.title.cutWithTip = true -- a long book name ends in "...": the whole name shows on hover
	block.lines = {}
	for l = 1, 2 do
		local line = Font(block, "ObjectiveTrackerLineFont", TRACK_LINE)
		line:SetPoint("TOPLEFT", 26, -(15 * l + 1))
		line:SetWidth(224)
		line:SetWordWrap(false)
		block.lines[l] = line
	end
	block:SetScript("OnEnter", function(self)
		self.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
		if self.title:IsTruncated() then ns.Tip:Show(self, "ANCHOR_LEFT", { title = self.title:GetText() or "" }) end
	end)
	block:SetScript("OnLeave", function(self)
		self.title:SetTextColor(TRACK_HEAD[1], TRACK_HEAD[2], TRACK_HEAD[3])
		ns.Tip:Hide(self)
	end)
	block:SetScript("OnClick", Guard(function(self) if self.act then self.act() end end))
	tracker.blocks[i] = block
	return block
end

local SavedPointNow -- below (PlaceTracker's)

local function BuildTracker()
	local frame = CreateFrame("Frame", "SpookieUILibraryBooksTracker", UIParent)
	frame:SetSize(250, 100)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame.head = CreateFrame("Button", nil, frame)
	frame.head:SetPoint("TOPLEFT")
	frame.head:SetSize(250, 26)
	frame.head:RegisterForDrag("LeftButton")
	frame.head:SetScript("OnDragStart", function(self) ns.Tip:Hide(self) if not Combat() then frame.dragging = true frame:StartMoving() end end) -- the tip does not ride along
	-- A drag undocks it (0.78.0): the place becomes Free at the point it landed; Place on the page docks it again.
	frame.head:SetScript("OnDragStop", Guard(function()
		frame:StopMovingOrSizing()
		if not frame.dragging then return end -- a drag combat refused: nothing moved
		frame.dragging = nil
		DB().booksTrackerPoint = SavedPointNow()
		ns.SetOption("navigation", "booksTrackerPlace", "free")
	end))
	-- Shift-click untracks it, as Blizzard's quest headers do (2026-10-11): the board's "Show the tracker" turned off,
	-- and a chat line says where it comes back.
	frame.head:SetScript("OnClick", Guard(function()
		if IsShiftKeyDown and IsShiftKeyDown() then Books.Untrack() return end
		Books.Toggle()
	end))
	frame.head:SetScript("OnEnter", function(self)
		ns.Tip:Show(self, "ANCHOR_LEFT", { title = "Library Books", hints = { "Click: open the board · Drag: move", "Shift-click: untrack" } })
	end)
	frame.head:SetScript("OnLeave", function(self) ns.Tip:Hide(self) end)
	frame.headBg = frame.head:CreateTexture(nil, "BACKGROUND")
	frame.headBg:SetSize(300, 30)
	frame.headBg:SetPoint("TOPLEFT", -20, 2)
	if not Look(frame.headBg, HEADER_ATLAS) then frame.headBg:SetColorTexture(0, 0, 0, 0.3) end
	frame.title = Font(frame.head, "ObjectiveTrackerHeaderFont", GOLD)
	frame.title:SetPoint("TOPLEFT", 7, -6)
	frame.title:SetText("Library Books")
	frame.minus = CreateFrame("Button", nil, frame.head)
	frame.minus:SetSize(16, 16)
	frame.minus:SetPoint("TOPRIGHT", -2, -5)
	frame.minus.art = frame.minus:CreateTexture(nil, "ARTWORK")
	frame.minus.art:SetAllPoints()
	frame.minus:SetScript("OnClick", Guard(function()
		trackerCollapsed = not trackerCollapsed
		Books.DrawTracker(false)
	end))
	-- This zone (wave 1): an x in the minus's place hides the tracker until the next zone.
	frame.close = CreateFrame("Button", nil, frame.head)
	frame.close:SetSize(14, 14)
	frame.close:SetPoint("TOPRIGHT", -3, -6)
	frame.close.art = frame.close:CreateTexture(nil, "ARTWORK")
	frame.close.art:SetAllPoints()
	if not Look(frame.close.art, "uitools-icon-close") then frame.close.art:SetTexture("Interface\\Buttons\\UI-StopButton") end
	frame.close:SetScript("OnEnter", function(self) self.art:SetVertexColor(1, 1, 1) end)
	frame.close:SetScript("OnLeave", function(self) self.art:SetVertexColor(0.8, 0.8, 0.8) end)
	frame.close.art:SetVertexColor(0.8, 0.8, 0.8)
	frame.close:SetScript("OnClick", Guard(function()
		Books.dismissedZone = Books.TrackerZone and Books.TrackerZone() or nil
		Books.DrawTracker(false)
	end))
	frame.close:Hide()
	frame.blocks = {}
	tracker = frame
	return frame
end

-- Where the tracker stands (0.78.0): docked under the last line of Blizzard's objective tracker (booksTrackerPlace
-- "dock", Modules/Guide/TrackerDock.lua, first of the docked blocks), or Free: where it was dragged ({ point,
-- relPoint, x, y }), else - nothing saved, anything a SetPoint cannot take, or no Blizzard tracker to dock under -
-- under the minimap's side, left of Blizzard's quest tracker (not on it).
local function TrackerDocked() return DB().booksTrackerPlace ~= "free" end

local function TrackerPoint()
	local p = DB().booksTrackerPoint
	if type(p) == "table" and ns.POINT_NAMES[p[1]] and ns.POINT_NAMES[p[2]] and ns.PlaceNumber(p[3]) and ns.PlaceNumber(p[4]) then
		return p[1], p[2], p[3], p[4]
	end
	return "TOPRIGHT", "TOPRIGHT", -330, -220
end

local function TrackerWidth(width)
	if not tracker then return end
	width = width or 250
	tracker:SetWidth(width)
	tracker.head:SetWidth(width)
	for _, block in ipairs(tracker.blocks) do
		block:SetWidth(width)
		block.title:SetWidth(width - 26)
		for _, line in ipairs(block.lines) do line:SetWidth(width - 26) end
	end
end

-- Its size (0.99.112, booksTrackerScale: 50-200 %) only while Free: docked it lines up with the game's quest tracker
-- (TrackerDock reads its scale for the place and the width), so it is 1 there.
local function TrackerScale()
	if TrackerDocked() then return 1 end
	local percent = tonumber(DB().booksTrackerScale)
	if not percent or percent ~= percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- The point's offsets are UIParent's (as saved at the size 100 % always had them): divided by the size here, so the
-- tracker grows and shrinks around its anchor and stays put.
local function PlaceTracker()
	local k = TrackerScale()
	if math.abs((tonumber(tracker:GetScale()) or 1) - k) > 0.001 then tracker:SetScale(k) end -- a float scale: never exact
	if ns.TrackerDock and ns.TrackerDock.Place("libraryBooks") then return end
	tracker:ClearAllPoints()
	local point, relPoint, x, y = TrackerPoint()
	tracker:SetPoint(point, UIParent, relPoint, x / k, y / k)
end

-- The tracker's first point with its offsets in UIParent's units (its own times its scale), rounded, as saved.
function SavedPointNow()
	local point, _, relPoint, x, y = tracker:GetPoint(1)
	local k = tracker:GetScale() or 1
	return { point, relPoint, math.floor((tonumber(x) or 0) * k + 0.5), math.floor((tonumber(y) or 0) * k + 0.5) }
end

-- Arrive (alpha in, 6 up, 200 ms) at its resting place, wherever that is.
local function ArriveTracker(clicked)
	PlaceTracker()
	local point, rel, relPoint, x, y = tracker:GetPoint(1)
	-- TrackerDock leaves it alone while it rises (a time, not a flag: a stopped motion never leaves it stuck).
	tracker.arriveUntil = (tonumber(GetTime and GetTime()) or 0) + 0.25
	Animate(tracker, "arrive", 0.2, 0, function(p)
		tracker:SetAlpha(p)
		tracker:ClearAllPoints()
		tracker:SetPoint(point, rel, relPoint, x, y - 6 * (1 - p))
	end, function()
		tracker.arriveUntil = nil
		if ns.TrackerDock then ns.TrackerDock.Request() end -- a tracker change during the rise lands now
	end, nil, clicked)
end

if ns.TrackerDock then
	ns.TrackerDock.Register("libraryBooks", {
		order = 1,
		frame = function() return tracker end,
		docked = function() return DB().books ~= false and TrackerDocked() end,
		refresh = function() if Books.DrawTracker then Books.DrawTracker(false) end end,
		width = TrackerWidth,
	})
end

-- The one move mode (UI/MoveMode.lua): the tracker - a sample block when it is not up now. A drop makes it Free
-- (booksTrackerPlace) at its first anchor (booksTrackerPoint, a record: it stays with the account, not a profile).
-- Reset To Default and the dialog's Dock under quests: docked again.
local moveSample = false
ns.MoveMode.Register("libraryBooks", {
	label = "Library Books", module = "navigation", keys = { "booksTrackerPlace", "booksTrackerPoint" }, default = { 512 - 330 - 125, 384 - 220 - 50 },
	-- a generic Size (0.99.112), only while Free (greyed while docked: it lines up with the quest tracker then)
	quick = { { key = "booksTrackerScale", label = "Size" } }, size = "booksTrackerScale",
	dock = {
		docked = function() return TrackerDocked() end,
		set = function() ns.SetOption("navigation", "booksTrackerPlace", "dock") end,
	},
	enabled = function() return DB().books ~= false and TrackerMode() ~= "off" and Data() ~= nil end,
	frame = function()
		if not tracker then BuildTracker() PlaceTracker() end
		return tracker
	end,
	sample = function(on)
		if not tracker then BuildTracker() PlaceTracker() end
		if on and not tracker:IsShown() then
			moveSample = true
			tracker.title:SetText("Library Books")
			tracker.close:Hide()
			tracker.minus:Show()
			local block = TrackerBlock(1)
			Look(block.icon, BOOK_ATLAS, BOOK_FILE)
			block.icon:SetSize(20, 18)
			block.icon:ClearAllPoints()
			block.icon:SetPoint("TOPLEFT", 0, 1)
			block.act = nil
			block.title:SetText("Arcanic Systems Manual")
			block.lines[1]:SetText("- The Barrens")
			block.lines[2]:SetText("")
			block:ClearAllPoints()
			block:SetPoint("TOPLEFT", 0, -30)
			block:Show()
			for i = 2, #tracker.blocks do tracker.blocks[i]:Hide() end
			tracker:SetHeight(80)
			tracker:SetAlpha(1)
			tracker:Show()
		elseif not on and moveSample then
			moveSample = false
			tracker:Hide()
			Books.DrawTracker(false)
		end
	end,
	save = function()
		DB().booksTrackerPoint = SavedPointNow()
		DB().booksTrackerPlace = "free"
		PlaceTracker()
		if ns.TrackerDock then ns.TrackerDock.Request() end -- a docked block under it moves up
	end,
	apply = function() if tracker then PlaceTracker() end end,
})

function Books.DrawTracker(animate)
	local db = DB()
	local data = Data()
	local mode = TrackerMode()
	-- Docked while Blizzard's tracker is collapsed (its minimize button): folded away with it (TrackerDock.lua).
	if db.books == false or mode == "off" or not data or (moveSample == false and ns.TrackerDock and ns.TrackerDock.Hidden("libraryBooks")) then
		if tracker then tracker:Hide() end
		return
	end
	if mode == "zone" then return Books.DrawZoneTracker(animate) end
	if tracker then
		tracker.title:SetText("Library Books")
		tracker.close:Hide()
		tracker.minus:Show()
	end
	local handed, carried, forTrainer = Counts()
	local n = GoalBooks()
	local book = NextBook()
	if handed >= n and carried + forTrainer == 0 and not book then
		if tracker then tracker:Hide() end
		return
	end
	local fresh = not tracker
	if fresh then BuildTracker() PlaceTracker() end
	local was = tracker:IsShown() and not fresh
	Look(tracker.minus.art, trackerCollapsed and EXPAND_ATLAS or COLLAPSE_ATLAS, trackerCollapsed and EXPAND_FILE or COLLAPSE_FILE)
	local blocks = {}
	local who, trainer = data.turnIn[Side()], data.trainer[Side()]
	if carried > 0 then
		blocks[#blocks + 1] = { icon = "turnin", title = who.name, lines = { C_YELLOW .. ("- Books to hand in: %d"):format(carried) .. "|r", "- " .. City() },
			act = function() GuideTo(TurnInPlace(who)) end }
	end
	if forTrainer > 0 then
		blocks[#blocks + 1] = { icon = "turnin", title = trainer.name, lines = { C_YELLOW .. ("- Books for the mage trainer: %d"):format(forTrainer) .. "|r", "- Beside " .. who.name },
			act = function() GuideTo(TurnInPlace(trainer)) end }
	end
	if book then
		blocks[#blocks + 1] = { icon = "book", title = book.name, lines = { "- " .. book.zone .. (book.place and (", " .. book.place) or ""), ("- %d of %d books"):format(handed, n) },
			act = function() Kit.SetPicked(book) GuideTo(Place(book)) Refresh(true, true) end }
	end
	local y = BLOCK_Y
	for i, info in ipairs(blocks) do
		local block = TrackerBlock(i)
		block.act = info.act
		block.icon:ClearAllPoints()
		if info.icon == "book" then
			Look(block.icon, BOOK_ATLAS, BOOK_FILE)
			block.icon:SetSize(20, 18)
			block.icon:SetPoint("TOPLEFT", 0, 1)
		else
			Look(block.icon, TURNIN_ATLAS, TURNIN_FILE)
			block.icon:SetSize(18, 18)
			block.icon:SetPoint("TOPLEFT", 1, 1)
		end
		block.title:SetText(info.title)
		for l, line in ipairs(block.lines) do line:SetText(info.lines[l] or "") end
		block:ClearAllPoints()
		block:SetPoint("TOPLEFT", 0, -y)
		block:SetShown(not trackerCollapsed)
		if not trackerCollapsed then y = y + 50 end
	end
	for i = #blocks + 1, #tracker.blocks do tracker.blocks[i]:Hide() end
	-- Ends just under the last line (a block's text is 44 of its 50): the next tracker below then sits as far from it as
	-- Blizzard's quests sit from this one (report 2026-10-10, the gap under Library Books).
	tracker:SetHeight(y > BLOCK_Y and y - 6 or y)
	tracker:Show()
	if not was and (animate or Books.trackerArrives) then
		-- Turned on: fades in rising 6 (the check box was clicked).
		local clicked = Books.trackerArrives
		Books.trackerArrives = false
		ArriveTracker(clicked)
	elseif not was then
		PlaceTracker()
	end
	if ns.TrackerDock then ns.TrackerDock.Request() end -- its height changed: a docked block under it follows
end

--------------------------------------------------------------------------------
-- The tracker, "This zone" (wave 1, docs/mockups/wave1.html): every book of the zone you are in that this character
-- can hand in, while one is left - books still out there first (arrow, the place), then found ones, then handed-in
-- ones greyed with a tick. The header reads "Library Books · Zone done/all"; its x hides it until the next zone.
--------------------------------------------------------------------------------

local function ZoneBooks(zone)
	local list = {}
	if not zone then return list end
	for _, book in ipairs(Pool()) do
		local here = book.uiMap == zone
		for _, spot in ipairs(book.alt or {}) do if spot.uiMap == zone then here = true end end
		if here then list[#list + 1] = book end
	end
	local rank = { todo = 1, bags = 2, done = 3 }
	table.sort(list, function(a, b)
		local ra, rb = rank[State(a)] or 4, rank[State(b)] or 4
		if ra ~= rb then return ra < rb end
		return a.name < b.name
	end)
	return list
end
Books.ZoneBooks = ZoneBooks
Books.TrackerZone = function() return PlayerZone() end

function Books.DrawZoneTracker(animate)
	local zone = PlayerZone()
	if Books.dismissedZone and Books.dismissedZone ~= zone then Books.dismissedZone = nil end
	local books = ZoneBooks(zone)
	local done, left = 0, 0
	for _, book in ipairs(books) do if State(book) == "done" then done = done + 1 else left = left + 1 end end
	if left == 0 or (zone and Books.dismissedZone == zone) then
		if tracker then tracker:Hide() end
		return
	end
	local fresh = not tracker
	if fresh then BuildTracker() PlaceTracker() end
	local was = tracker:IsShown() and not fresh
	local info = C_Map.GetMapInfo(zone)
	tracker.title:SetText(("Library Books %s\194\183|r |cffffffff%s %d/%d|r"):format(C_GREY, info and info.name or "", done, #books))
	tracker.minus:Hide()
	tracker.close:Show()
	local y = BLOCK_Y
	for i, book in ipairs(books) do
		local state = State(book)
		local block = TrackerBlock(i)
		block.icon:ClearAllPoints()
		if state == "done" then
			Look(block.icon, TICK_ATLAS, TICK_FILE)
			block.icon:SetSize(14, 12)
			block.icon:SetPoint("TOPLEFT", 3, -1)
			block.act = nil
		else
			Look(block.icon, BOOK_ATLAS, BOOK_FILE)
			block.icon:SetSize(20, 18)
			block.icon:SetPoint("TOPLEFT", 0, 1)
			block.act = function() Kit.SetPicked(book) GuideTo(Place(book)) Refresh(true, true) end
		end
		block.title:SetText(state == "done" and (C_GREY .. book.name .. "|r") or book.name)
		local where = book.place or book.zone
		block.lines[1]:SetText(state == "bags" and (C_YELLOW .. "- " .. (Banked(book) and "In your bank" or "In your bags") .. "|r")
			or state == "done" and "" or ("- " .. where))
		block.lines[2]:SetText("")
		block:ClearAllPoints()
		block:SetPoint("TOPLEFT", 0, -y)
		block:Show()
		y = y + (state == "done" and 18 or 34)
	end
	for i = #books + 1, #tracker.blocks do tracker.blocks[i]:Hide() end
	tracker:SetHeight(y)
	tracker:Show()
	if not was and animate then
		ArriveTracker()
	elseif not was then
		PlaceTracker()
	end
	if ns.TrackerDock then ns.TrackerDock.Request() end
end

Books.Tracker = function() return tracker end
Kit.PlaceTracker = PlaceTracker -- LibraryBooks.lua's Books.Refresh
