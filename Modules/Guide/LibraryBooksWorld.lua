-- The Library Books out in the world (split out of LibraryBooks.lua 2026-10-19, behaviour unchanged: that chunk was at
-- Lua's 200 locals): the nearby alert, the world hook and a book's item tooltip lines. Loaded after
-- LibraryBooksTracker.lua; what it shares with LibraryBooks.lua comes through ns.LibraryBooksKit (the picked book through
-- Kit.Picked/SetPicked).

local _, ns = ...

local Books = ns.LibraryBooks
local Kit = ns.LibraryBooksKit
local Guard = ns.Guard("library books")
local Nav = ns.Nav
local Hook = ns.Hook
local C_GOLD, C_YELLOW, DB, Data, Combat, Side = Kit.C_GOLD, Kit.C_YELLOW, Kit.DB, Kit.Data, Kit.Combat, Kit.Side
local Mine, Trainer, Banked, State, BookByQuest = Kit.Mine, Kit.Trainer, Kit.Banked, Kit.State, Kit.BookByQuest
local Counts, GoalBooks, PlayerZone, Place, Taker = Kit.Counts, Kit.GoalBooks, Kit.PlayerZone, Kit.Place, Kit.Taker
local GuideTo, Refresh, ShowBoard = Kit.GuideTo, Kit.Refresh, Kit.ShowBoard

--------------------------------------------------------------------------------
-- Books nearby (wave 1): a sound and one chat line when a book this character still needs is within the chosen range
-- (Map and arrow > Library Books > Within, 40 yards), in the zone you are in. Once per book: it is armed again only
-- after you have been 1.5 times the range away, or after you left its zone (a zone change arms every book again). A
-- 1-second check runs only while you move (PLAYER_STARTED_MOVING .. PLAYER_STOPPED_MOVING), plus once when you stop
-- and once a second after a zone change; on a flight it tells nothing. The chat line names the book (its item link
-- when the client has it), how far and which way, and carries [Guide me] (an addon link: the arrow to the book).
--------------------------------------------------------------------------------

Books.SOUNDS = {
	{ value = 3175, label = "Map ping" },
	{ value = 878, label = "Quest complete" },
	{ value = 8960, label = "Ready check" },
	{ value = 12889, label = "Alarm clock" },
	{ value = 5274, label = "Auction house" },
	{ value = 18019, label = "Battle.net toast" },
}

function Books.PlayNearbySound()
	local sound = DB().booksNearbySound or 3175
	if type(sound) == "string" then pcall(PlaySoundFile, sound, "Master") else pcall(PlaySound, sound, "Master") end
end

local COMPASS = { "north", "north-west", "west", "south-west", "south", "south-east", "east", "north-east" }
-- bearing: radians counter-clockwise from north (Nav.Measure).
function Books.Compass(bearing)
	local step = math.floor((bearing % (2 * math.pi)) / (math.pi / 4) + 0.5) % 8
	return COMPASS[step + 1]
end

local alerted = {} -- book -> true: told about, not armed again until 1.5 x the range away
Books.NearbyState = function() return alerted end

-- The books' alert, or the Sleeping Bag's "step nearby" (Modules/Guide/SleepingBag.lua), which rides this check and its
-- ticker: one alert sound and one ticker for hidden things (wave 10). Each on its own switch (0.89.4): the books'
-- (navigation.books), the Sleeping Bag's (navigation.sleepingBag, in its NearbyOn).
local function NearbyOn()
	local db = DB()
	local bag = ns.SleepingBag and ns.SleepingBag.NearbyOn and ns.SleepingBag.NearbyOn()
	return (db.books ~= false and db.booksNearby == true and Data() ~= nil) or bag == true
end

-- The nearest spot of a book in this zone: yards, bearing, the spot.
-- The book itself, then its other spots, by index (no list built per book per look).
local function Nearest(book, zone)
	if not (Nav and Nav.Measure) then return nil end
	local best, bearing, where
	local alt = book.alt
	for i = 0, alt and #alt or 0 do
		local spot = i == 0 and book or alt[i]
		if spot.uiMap == zone then
			-- A cave book: how far its cave's mouth is (0.77.2: "10 yd south" pointed at a book deep inside).
			local at = (spot == book and book.entrance) or spot
			local yards, angle = Nav.Measure({ mapID = spot.uiMap, x = at.x / 100, y = at.y / 100 })
			if yards and (not best or yards < best) then best, bearing, where = yards, angle, spot end
		end
	end
	return best, bearing, where
end

local function BookLink(book)
	local link = book.item and select(2, C_Item.GetItemInfo(book.item))
	if type(link) == "string" then return link end
	return C_YELLOW .. "[" .. book.name .. "]|r"
end

-- sample: Test mode's stand-in line (final review 2026-10-19): marked "(Test mode)" and without [Guide me], so it never
-- reads as a real find with a working link.
local function Announce(book, yards, bearing, spot, sample)
	Books.PlayNearbySound()
	local guide = sample and "" or (" " .. ("|Haddon:SpookieUIBook:%d|h|cff4fc3f7[Guide me]|r|h"):format(book.quest or 0))
	local mark = sample and "(Test mode) " or ""
	if book.entrance and (spot == nil or spot == book) then
		ns.Print(("%sCave entrance to %s %d yd %s - the book is inside.%s"):format(mark, BookLink(book), math.floor(yards + 0.5), Books.Compass(bearing or 0), guide))
		return
	end
	ns.Print(("%sLibrary book nearby - %s, %d yd %s.%s"):format(mark, BookLink(book), math.floor(yards + 0.5), Books.Compass(bearing or 0), guide))
end

-- One look: returns how many books were announced.
function Books.NearbyCheck()
	if not NearbyOn() then return 0 end
	-- On a flight nothing is told (you cannot get off for it); a book still near where you land is told then.
	local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
	if not (issecretvalue and issecretvalue(onTaxi)) and onTaxi == true then return 0 end
	local zone = PlayerZone()
	if not zone then return 0 end
	-- The Sleeping Bag's current step (its own count: the return value stays the books').
	if ns.SleepingBag and ns.SleepingBag.NearbyCheck then ns.SleepingBag.NearbyCheck(zone) end
	if DB().books == false or DB().booksNearby ~= true or not Data() then return 0 end
	local range = tonumber(DB().booksNearbyRange) or 40
	local told = 0
	for _, book in ipairs(Data().books) do
		-- A book handed in (or not to do) is never told: not measured either, unless it is still armed down.
		if Mine(book) and (alerted[book] or State(book) == "todo") then
			local yards, bearing, spot = Nearest(book, zone)
			if not yards then
				alerted[book] = nil -- not in this zone: armed again for when you come back
			elseif alerted[book] then
				if yards > range * 1.5 then alerted[book] = nil end
			elseif State(book) == "todo" and yards <= range then
				alerted[book] = true
				told = told + 1
				Announce(book, yards, bearing, spot)
			end
		end
	end
	return told
end

local nearbyTicker
local nearbyToken = 0 -- the look after a zone change: only the latest one runs
local nearbyEvents = CreateFrame("Frame")
local function StopNearby()
	if nearbyTicker then nearbyTicker:Cancel() nearbyTicker = nil end
end
Books.NearbyRunning = function() return nearbyTicker ~= nil end
nearbyEvents:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_STARTED_MOVING" then
		if not nearbyTicker and NearbyOn() then nearbyTicker = C_Timer.NewTicker(1, Guard(Books.NearbyCheck)) end
		return
	end
	if event == "PLAYER_STOPPED_MOVING" then
		StopNearby()
		Books.NearbyCheck()
		return
	end
	-- A zone change or a loading screen: every book armed again; one look a second later, once the position and the
	-- zone have settled (the ticker looks anyway while you move on).
	for book in pairs(alerted) do alerted[book] = nil end
	nearbyToken = nearbyToken + 1
	local token = nearbyToken
	C_Timer.After(1, Guard(function() if token == nearbyToken then Books.NearbyCheck() end end))
end))

-- From Books.Refresh: listen while the alert is on, else nothing runs.
local function ArmNearby()
	nearbyEvents:UnregisterAllEvents()
	if not NearbyOn() then StopNearby() return end
	for _, event in ipairs({ "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
		if C_EventUtils.IsEventValid(event) then nearbyEvents:RegisterEvent(event) end
	end
end
Books.ArmNearby = ArmNearby -- the Sleeping Bag's Refresh (its Step nearby setting)

-- [Guide me] in the chat line: the arrow to the book (Blizzard's addon link handler raises "SetItemRef").
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("SetItemRef", Guard(function(_, link)
		if type(link) ~= "string" or issecretvalue and issecretvalue(link) then return end
		local quest = tonumber(link:match("^addon:SpookieUIBook:(%d+)"))
		local book = quest and BookByQuest(quest)
		if book then
			Kit.SetPicked(book)
			local zone = PlayerZone()
			local _, _, spot = Nearest(book, zone)
			GuideTo(Place(book, spot))
			Refresh(true, true)
		end
	end), Books)
end

--------------------------------------------------------------------------------
-- The world hook: the first book looted while the board was never opened
--------------------------------------------------------------------------------

local worldTip
function Books.CloseWorldTip()
	if worldTip and worldTip.showing then Hook.CloseTip(worldTip) end
end

local function MinimapButton()
	local button = ns.Launchers and ns.Launchers.MinimapButton and ns.Launchers.MinimapButton()
	if button and button:IsVisible() then return button end
	return nil
end

local function NoticeText(book)
	local who = Taker(book)
	return ("You found a library book. Bring it to %s%s|r in %s - rewards at 10, 20 and 25 books."):format(C_GOLD, who.name, Side() == "H" and "Undercity" or "Stormwind")
end

-- The tip at the minimap button, or (the button hidden) a toast in SpookieUI's one toast area (UI/Toasts.lua).
function Books.WorldHook(book)
	if Combat() or DB().books == false or Hook.Seen("libraryBooksWorld") or DB().booksOpened then return nil end
	local button = MinimapButton()
	worldTip = Hook.Tip({
		frame = worldTip,
		text = NoticeText(book),
		target = button, side = "left", button = "Open Library Books", buttonWidth = 150,
		onButton = function(tip)
			Hook.MarkSeen("libraryBooksWorld")
			Hook.CloseTip(tip)
			ShowBoard()
		end,
		onClose = function(_, how) if how ~= "combat" then Hook.MarkSeen("libraryBooksWorld") end end,
	})
	return worldTip
end

-- A stand-in of the notice, one frame per user: "test" (Test mode: as the real one would show now - at the minimap
-- button, or with none a toast) and "move" (the toast area's move mode: always a toast). Nothing is marked seen; its
-- button only closes it.
local sampleTips = {}
local function Sample(on, who)
	who = who == "move" and "move" or "test"
	local tip = sampleTips[who]
	if not on then
		if tip and tip.showing then Hook.CloseTip(tip, "combat") end
		return nil
	end
	if Combat() then return nil end
	sampleTips[who] = Hook.Tip({
		frame = tip,
		text = NoticeText(nil),
		target = who == "test" and MinimapButton() or nil, side = "left", button = "Open Library Books", buttonWidth = 150,
		onButton = function(self) Hook.CloseTip(self) end,
	}) or tip
	return sampleTips[who]
end
Books.NoticeSample = Sample

-- The one toast area (UI/Toasts.lua): the notice is a toast there while it can still come (the board never opened,
-- not seen yet) and the minimap button is hidden.
if ns.Toasts then
	ns.Toasts.Kind("booksNotice", {
		label = "Library Books notice", order = 10,
		on = function()
			local db = DB()
			return db.books ~= false and not db.booksOpened and not Hook.Seen("libraryBooksWorld") and MinimapButton() == nil
		end,
		sample = function(on) Sample(on, "move") end,
	})
end

-- (next range)

--------------------------------------------------------------------------------
-- A book's item tooltip (0.78.0; the user's screenshots 2026-10-07: one book had no line, another "...", which misleads - the librarian offers the hand-in only while you carry the book). Every book of
-- Data/LibraryBooks.lua, by item ID, gets our two lines instead of the generic quest-item line (Modules/Tooltips/
-- QuestItems.lua asks here first and adds nothing else for a book: one source of truth):
--   Library book · hand in to Owen Thadd (Undercity)      gold (NORMAL_FONT_COLOR); the level-60 set: the mage trainer
--   Handed in | In your bags - hand in | In your bank - take it out first | 7 of 25 books
--                                                          grey | green | green | white (Blizzard's tooltip colours)
-- A book this character cannot hand in reads "Library book · <Faction> only" or "· not handed in on Forever".
--------------------------------------------------------------------------------

local byItem
local BOOK_GOLD, BOOK_GREY, BOOK_GREEN, BOOK_WHITE = { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }, { 0.1, 1, 0.1 }, { 1, 1, 1 }

-- { { text, r, g, b }, ... } for a library book's item ID, else nil.
function Books.TooltipLines(itemID)
	local data = Data()
	if not data or type(itemID) ~= "number" then return nil end
	if not byItem then
		byItem = {}
		for _, book in ipairs(data.books) do if book.item then byItem[book.item] = book end end
	end
	local book = byItem[itemID]
	if not book then return nil end
	local function Line(text, c) return { text, c[1], c[2], c[3] } end
	if not book.quest then return { Line("Library book \194\183 not handed in on Forever", BOOK_GREY) } end
	if not Mine(book) then
		return { Line("Library book \194\183 " .. (book.side == "A" and "Alliance" or "Horde") .. " only", BOOK_GREY) }
	end
	local side = Side()
	local who = Trainer(book) and data.trainer[side] or data.turnIn[side]
	local lines = { Line(("Library book \194\183 hand in to %s (%s)"):format(who and who.name or "your librarian",
		side == "H" and "Undercity" or "Stormwind"), BOOK_GOLD) }
	local state = State(book)
	if state == "done" then
		lines[2] = Line("Handed in", BOOK_GREY)
	elseif state == "bags" then
		lines[2] = Banked(book) and Line("In your bank - take it out first", BOOK_GREEN) or Line("In your bags - hand in", BOOK_GREEN)
	else
		local handed = Counts()
		lines[2] = Line(("%d of %d books"):format(handed, GoalBooks()), BOOK_WHITE)
	end
	return lines
end

Books.WorldTip = function() return worldTip end
Kit.ArmNearby = ArmNearby -- LibraryBooks.lua's Books.Refresh

-- Test mode (Library Books; menu v3, plan 2026-10-19 Task 12, Navigation.lua tests.books): the tracker's move-mode
-- sample (LibraryBooksTracker.lua: Arcanic Systems Manual, The Barrens) and that book's nearby alert once, as a find
-- tells it (Announce: the sound and the chat line, 34 yards north, marked "(Test mode)" and without [Guide me]).
-- Stop takes the sample away; a tracker that was up already stays as it was.
local booksTesting = false
local SAMPLE_BOOK = "Arcanic Systems Manual"
ns.NavTests = ns.NavTests or {}
ns.NavTests.BooksStart = function()
	booksTesting = true
	local entry = ns.MoveMode.Entry("libraryBooks")
	if entry then entry.sample(true) end
	Sample(true) -- the found-a-book notice as it would show now (0.97.6), at every start
	-- the alert (its sound and line) once a Test mode session, not after every fight; the tracker at every start
	if ns.Panel and ns.Panel.TestOnce and not ns.Panel.TestOnce("books") then return end
	local data = Data()
	local book
	for _, each in ipairs(data and data.books or {}) do
		if each.name == SAMPLE_BOOK then book = each break end
	end
	if book then
		Announce(book, 34, 0, nil, true)
	else
		Books.PlayNearbySound()
		ns.Print(("(Test mode) Library book nearby - %s[%s]|r, 34 yd north."):format(C_YELLOW, SAMPLE_BOOK))
	end
end
ns.NavTests.BooksStop = function()
	booksTesting = false
	local entry = ns.MoveMode.Entry("libraryBooks")
	if entry then entry.sample(false) end
	Sample(false)
end
-- Shown: the tracker on screen (the sample, or the real one already up).
ns.NavTests.BooksShown = function()
	local tracker = booksTesting and ns.MoveMode.Frame("libraryBooks")
	return (tracker and tracker:IsShown()) and true or false
end
