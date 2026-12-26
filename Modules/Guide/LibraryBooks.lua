-- Guide > Library Books v2: WoW Forever's library books (docs/research/library-books.md, Data/LibraryBooks.lua) as a
-- board of their own - docs/mockups/library-books-v2.html, approved 2026-10-06 (src.html beside it carries layout,
-- states and motion; the screenshots library-books-v2-*.png). Blizzard's look throughout:
--   * the board: a PortraitFrameTemplate window (640 x 528) with Books and Route tabs at its foot. Opened by /books,
--     /spookie books, a key binding (Bindings.xml), the map button's menu and the tracker's header; Esc closes it. The
--     header: the goal (one tier reward, picked from a list unfolding under it), the count, a bar with the tiers and
--     their rewards. Under it one sentence: what to do next, with Guide me. Books tab: the books as a Toy Box grid
--     (3 x 6 a page), route order, then Spares (every other book you can hand in); a search box and a Show filter.
--     Route tab: the trips in order, the next one marked, hand-in stops where a tier is reached, finished trips folded.
--   * a tracker block, docked under the last line of Blizzard's objective tracker (TrackerDock.lua) or free where it
--     was dragged (off until "Show in the objective tracker" is ticked on the board);
--   * map pins (the map button's menu: Off / On my way / All books, off by default).
--   * the first-run hook (UI/Hook.lua): the plate on the first opening of the board on this account, its button
--     "Choose my goal" opens the goal list, then two help tips (the first book, the Route tab). The "i" by the portrait
--     shows it again. In the world: the first book looted while the board was never opened -> one help tip at the
--     SpookieUI minimap button (a toast at the top of the screen when that button is hidden).
-- Tracking (per character; the server's own count is not in the client): a book's turn-in quest done = handed in;
-- the book in the bags = carried. The level-60 books go to the mage trainer and are counted apart: whether they count
-- toward the tiers is unconfirmed, so the bar leaves them out.
-- Settings live in the "navigation" module's DB (Modules/Guide/Navigation.lua defaults): booksPins, booksTracker,
-- booksTrackerPlace ("dock" / "free"), booksTrackerPoint, booksBoardPoint, booksOpened; per character under booksChars[Name-Realm]: goal (a reward itemID)
-- and skip ({ [quest] = true }: "Leave out of my way") - an alt must not inherit a main's goal. The hooks' seen state is per account (SpookieUIDB.hooksSeen, UI/Hook.lua).
-- Motion (the mockup's spec; Hook.Animate: Reduce motion = the end state, nothing in combat the player did not click):
-- the board opens without motion. Goal list: unfolds from the goal (height, 200), rows fade in 40 apart; the hover bar
-- slides between rows (140); folds back (140, ease-in). A goal picked: the goal icon fades and settles 0.95 -> 1 (200),
-- the track's nodes slide to their new places (280), new ones fade in (200, +80), the fill follows (280), the goal's
-- border glows once (400, +200); the grid lays out again in place (books that stay slide 200, leaving ones fade out
-- 140 where they stood, new ones fade in 200 +80). A book clicked: the guide glow slides to it (140). The next-step
-- line changes in place (old out 120, new in 200 +60 rising 4). A book looted: its icon colours in (200), the "?"
-- pops 0.8 -> 1 (160, +80), the bags part of the bar grows (280). A book handed in: the tick pops (160), the name greys
-- (120), the fill grows with the spark on its edge (280). Leave out of my way: like a goal change. Tracker turned on:
-- fades in rising 6 (200).
local _, ns = ...

local Books = {}
ns.LibraryBooks = Books
-- 2026-10-19: the route planner (LibraryBooksPlan.lua), the tracker (LibraryBooksTracker.lua) and the books out in the
-- world - the nearby alert, the world hook, the item tooltip lines (LibraryBooksWorld.lua) - live in files of their own,
-- loaded right after this one (this chunk was at Lua's 200 locals). They take what they share from this table, filled
-- at the end of this file; the picked book changes while playing, so it is read and set through Kit.Picked/SetPicked.
local Kit = {}
ns.LibraryBooksKit = Kit

local Guard = ns.Guard("library books")
local Nav = ns.Nav
local Hook = ns.Hook
local Animate = Hook.Animate
local Look = Hook.Look
local A = ns.LFGArt -- DungeonsFinderArt.lua (loaded before this file): Hex, QualityColor

local BOARD_W, BOARD_H = 640, 528
local BOOK_ATLAS, BOOK_FILE = "campaign-questlog-lorebook", "Interface\\Icons\\INV_Misc_Book_09"
local TURNIN_ATLAS, TURNIN_FILE = "QuestTurnin", "Interface\\GossipFrame\\ActiveQuestIcon"
local TICK_ATLAS, TICK_FILE = "questlog-icon-checkmark-yellow", "Interface\\RaidFrame\\ReadyCheck-Ready"
local CHECK_ATLAS, CHECK_FILE = "common-icon-checkmark", "Interface\\Buttons\\UI-CheckBox-Check"
local COLLECTED_ATLAS, UNCOLLECTED_ATLAS = "collections-itemborder-collected", "collections-itemborder-uncollected"
local ICON_FRAME_FILE = "Interface\\Common\\WhiteIconFrame"
local GUIDE_GLOW_ATLAS, GUIDE_GLOW_FILE = "questlog-quest-glow-yellow", "Interface\\QuestFrame\\UI-QuestLogTitleHighlight"
local PIN_ATLAS, PIN_FILE = "waypoint-mappin-tracked", "Interface\\Common\\Indicator-Yellow"
local GOLD_BORDER_ATLAS, GOLD_GLOW_ATLAS = "loottoast-itemborder-gold", "loottoast-itemborder-glow"
local GLOW_FILE = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"
local SPARK_ATLAS, SPARK_FILE = "bonusobjectives-bar-spark", "Interface\\CastingBar\\UI-CastingBar-Spark"
local TILE_ATLAS = "collections-background-tile"
local DROPDOWN_ATLAS, DROPDOWN_FILE = "common-dropdown-a-button", "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up"
local HEADER_ATLAS = "ui-questtracker-secondary-objective-header"
local COLLAPSE_ATLAS, EXPAND_ATLAS = "ui-questtrackerbutton-secondary-collapse", "ui-questtrackerbutton-secondary-expand"
local COLLAPSE_FILE, EXPAND_FILE = "Interface\\Buttons\\UI-MinusButton-Up", "Interface\\Buttons\\UI-PlusButton-Up"
local BAR_FILE = "Interface\\TargetingFrame\\UI-StatusBar"
local PAGE_FILES = { prev = "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-", next = "Interface\\Buttons\\UI-SpellbookIcon-NextPage-" }

-- Colours: Blizzard's font colour globals; the tooltip's light grey line (Hook's) and the tracker's header ink as the mockup.
local function RGB(color, r, g, b) if type(color) == "table" and color.r then return color.r, color.g, color.b end return r, g, b end
local Hex = A.Hex
local GOLD = { RGB(NORMAL_FONT_COLOR, 1, 0.82, 0) }
local GREY = { RGB(DISABLED_FONT_COLOR, 0.5, 0.5, 0.5) }
local YELLOW = { RGB(YELLOW_FONT_COLOR, 1, 1, 0) }
local RED = { RGB(RED_FONT_COLOR, 1, 0.13, 0.13) }
local GREEN = { RGB(GREEN_FONT_COLOR, 0.1, 1, 0.1) }
local ORANGE = { RGB(ORANGE_FONT_COLOR, 1, 0.5, 0.25) }
local LINE = Hook.TIP_LINE
local TRACK_HEAD = { 0.75, 0.61, 0 }
local TRACK_LINE = { 0.8, 0.8, 0.8 }
local C_GOLD, C_LINE, C_YELLOW, C_GREY = Hex(unpack(GOLD)), Hex(unpack(LINE)), Hex(unpack(YELLOW)), Hex(unpack(GREY))

local function DB() return ns.GetDB and ns.GetDB("navigation") or {} end
-- The tracker: "off", "next" (the next book and the hand-ins) or "zone" (every book of the zone you are in, wave 1);
-- true and false of the builds before read as "next" and "off".
local function TrackerMode()
	local mode = DB().booksTracker
	if mode == true or mode == "next" then return "next" end
	if mode == "zone" then return "zone" end
	return "off"
end
-- This character's goal and books left out: booksChars[Name-Realm] = { goal = itemID or false, skip = { [quest] = true } }
-- (ns.PerCharacter; the cut-name key migration in Core.lua moves these too). An account-wide booksGoal / booksSkip of
-- an earlier build moves to the first character that looks, once.
local function CharDB()
	local db = DB()
	local char = ns.PerCharacter and ns.PerCharacter(db, "booksChars") or db
	if type(char.skip) ~= "table" then
		char.goal = char.goal or db.booksGoal or false
		char.skip = type(db.booksSkip) == "table" and db.booksSkip or {}
		db.booksGoal, db.booksSkip = nil, nil
	end
	return char
end
local function Data() return ns.Data and ns.Data.LibraryBooks end
local function MyLevel() return tonumber(UnitLevel("player")) or 1 end
local function Combat() return InCombatLockdown() and true or false end
local function Font(parent, template, color)
	local text = parent:CreateFontString(nil, "OVERLAY", template)
	if color then text:SetTextColor(color[1], color[2], color[3]) end
	return text
end
local function Sound(kit) if SOUNDKIT and SOUNDKIT[kit] and PlaySound then PlaySound(SOUNDKIT[kit]) end end

--------------------------------------------------------------------------------
-- State read from the game
--------------------------------------------------------------------------------

local Side = ns.MySide

-- Books this character can hand in.
local function Mine(book)
	return book.quest ~= nil and (book.side == "both" or book.side == Side())
end
local function Trainer(book) return book.turnIn == "trainer" end

local function Handed(book) return book.quest ~= nil and C_QuestLog.IsQuestFlaggedCompleted(book.quest) and true or false end
local function ItemCount(book, withBank)
	local count = book.item and C_Item.GetItemCount and C_Item.GetItemCount(book.item, withBank)
	return type(count) == "number" and count or 0
end
-- Found and not handed in: in the bags or in the bank (2026-10-06: a book put in the bank read "Not found yet").
local function Carried(book)
	return ItemCount(book, true) > 0 and not Handed(book)
end
-- A found book that is only in the bank: it reads "In your bank" (take it out before the hand-in).
local function Banked(book)
	return Carried(book) and ItemCount(book, false) == 0
end

-- "done", "bags", "todo" for a book this character can hand in; "off" for the others. "bags" is any found book, in
-- the bags or the bank (Banked tells which).
local function State(book)
	if not Mine(book) then return "off" end
	if Handed(book) then return "done" end
	if Carried(book) then return "bags" end
	return "todo"
end

local byQuest
local function BookByQuest(quest)
	if not byQuest then
		byQuest = {}
		for _, book in ipairs(Data().books) do if book.quest then byQuest[book.quest] = book end end
	end
	return byQuest[quest]
end

-- The route legs for this faction: { { name, from, spare, books = { book, ... } }, ... } (books this character can
-- hand in only). "Alterac Mountains (from Tarren Mill)" -> name "Alterac Mountains", from "from Tarren Mill".
local function Legs()
	local out = {}
	for _, leg in ipairs(Data().route[Side()] or {}) do
		local spare = leg.leg:find("^Spare") ~= nil
		local name, from = leg.leg:match("^(.-) %((.+)%)$")
		local books = {}
		for _, quest in ipairs(leg.quests) do
			local book = BookByQuest(quest)
			if book and Mine(book) then books[#books + 1] = book end
		end
		out[#out + 1] = { name = spare and "Spares" or (name or leg.leg), from = not spare and from or nil, spare = spare, books = books }
	end
	return out
end

-- Every book this character can hand in, in route order (the trips, then the spare leg, then the rest as the data
-- lists them).
-- How this faction makes up a count from the book sets (librarian books it can hand in, by their set: 20, 35, 45):
-- "10 of the 14 in the 20 set", "21 + 4 of the 45 set", "all 28" (0.77.2: goal 25 for Horde needs every book of the
-- 20 and 35 sets and 4 of the 45 set). Also the counts per set, lowest first.
function Books.SetsText(n)
	local count, sets = {}, {}
	for _, book in ipairs(Data().books) do
		if book.quest and (book.side == "both" or book.side == Side()) and book.turnIn ~= "trainer" then
			if not count[book.set] then count[book.set] = 0 sets[#sets + 1] = book.set end
			count[book.set] = count[book.set] + 1
		end
	end
	table.sort(sets)
	local below = 0
	for i, set in ipairs(sets) do
		if below + count[set] >= n then
			if i == 1 then return ("%d of the %d in the %d set"):format(n, count[set], set), count, sets end
			return ("%d + %d of the %d set"):format(below, n - below, set), count, sets
		end
		below = below + count[set]
	end
	return ("all %d"):format(below), count, sets
end

local function Pool()
	local out, seen = {}, {}
	for _, leg in ipairs(Legs()) do
		for _, book in ipairs(leg.books) do
			if not seen[book] then seen[book] = true out[#out + 1] = book end
		end
	end
	for _, book in ipairs(Data().books) do
		if Mine(book) and not seen[book] then seen[book] = true out[#out + 1] = book end
	end
	return out
end

-- handed: librarian books handed in (what the tiers count); carried: librarian books found (bags or bank); forTrainer:
-- level-60 books found (handed to the mage trainer, apart from the tiers); trainerHanded: those handed in; banked: the
-- carried librarian books that are only in the bank.
local function Counts()
	local handed, carried, forTrainer, trainerHanded, banked = 0, 0, 0, 0, 0
	for _, book in ipairs(Data().books) do
		if Mine(book) then
			local trainer = Trainer(book)
			if Handed(book) then
				if trainer then trainerHanded = trainerHanded + 1 else handed = handed + 1 end
			elseif Carried(book) then
				if trainer then forTrainer = forTrainer + 1 else carried = carried + 1 end
				if not trainer and Banked(book) then banked = banked + 1 end
			end
		end
	end
	return handed, carried, forTrainer, trainerHanded, banked
end

-- The tier holding the goal reward (nil without a goal), and how many books the board works toward: the goal's tier,
-- or the last tier with no goal.
local function GoalTier()
	local goal = CharDB().goal
	if not goal then return nil end
	for _, tier in ipairs(Data().tiers) do
		for _, id in ipairs(tier.rewards) do if id == goal then return tier end end
	end
	return nil
end
local function GoalBooks()
	local tier = GoalTier()
	if tier then return tier.books end
	local tiers = Data().tiers
	return tiers[#tiers].books
end
local function TierOf(itemID)
	for _, tier in ipairs(Data().tiers) do
		for _, id in ipairs(tier.rewards) do if id == itemID then return tier end end
	end
end

local function Skipped(book) local skip = CharDB().skip return type(skip) == "table" and book.quest ~= nil and skip[book.quest] == true end

--------------------------------------------------------------------------------
-- The route from where you are (0.77.2, docs/selftest/2026-10-07-user-requests-0.77.1.md item 4)
--
-- The fixed list (Data/LibraryBooks.lua route, Undercity first) sent a level-30 Tauren in Thunder Bluff to the Eastern
-- Kingdoms first and to zones far above him. Now the books still needed are picked and ordered from where you stand:
-- every open book in one tour (the nearest next), then the book costing most - its danger and faction cost plus the trip
-- it adds to the tour - dropped, again, until the goal's count is left; the stops go in the tour's order.
-- cost = travel seconds (the route planner's quick estimate, Modules/Guide/Route.lua Route.Quick: your flight paths with
-- their real times, boats, zeppelins; on foot below level 40; the chosen legs timed with real searches afterwards, one a
-- frame) + danger + faction:
--   danger  P.DANGER_K x d^2 seconds, d = the zone's highest mob level above yours (0 at or below): 5 above ~7 min,
--           10 ~28 min, 15 ~1 h, 25 ~3 h. So a longer trip to a low zone beats a short one to a zone far above you.
--   faction a guarded town of the other faction (book.guarded: Sentinel Hill, Thelsamar for Horde) costs like a zone
--           P.GUARDED_D levels above; the other faction's land P.ENEMY_LAND seconds more; contested and neutral land
--           P.CONTESTED (a tie-break), your own land nothing. Faction-only books of the other side never count (Mine).
-- Recomputed when the board opens, and when the zone, the level, the goal, a book left out or a book's state (found, handed
-- in) changes - not on every bag update (review 0.77.3: the order flip-flopped with each loot). The
-- fixed route stays the fallback: no position (an instance), the planner off (Map and arrow > Library Books > Route
-- from where you are), or no route planner. Each stop keeps why it was chosen (the tooltip), and the books left out why.
--------------------------------------------------------------------------------

-- The planner's numbers and helpers in one table (written when the file was near Lua's 200 locals); its functions are
-- in LibraryBooksPlan.lua.
local P = { DANGER_K = 17, GUARDED_D = 25, ENEMY_LAND = 900, CONTESTED = 60, MOUTH = 15 }
Books.PLAN = P

-- The books on your way: every librarian book handed in, the ones in the bags or bank, then the plan's stops in order
-- (the fixed route's list when there is no plan).
local function MainList()
	local p = P.Plan()
	if not p then return P.FixedList() end
	local list = {}
	for _, book in ipairs(Pool()) do
		if not Trainer(book) then
			local state = State(book)
			if state == "done" or state == "bags" then list[#list + 1] = book end
		end
	end
	for _, book in ipairs(p.order) do list[#list + 1] = book end
	return list
end

-- Spares: every other book this character can still hand in (the trainer's included), route order.
local function Spares(main)
	main = main or MainList()
	local on = {}
	for _, book in ipairs(main) do on[book] = true end
	local list = {}
	for _, book in ipairs(Pool()) do
		if not on[book] and State(book) ~= "done" then list[#list + 1] = book end
	end
	return list
end

-- Books this character cannot hand in: the other faction's and the ones with no quest on Forever.
local function OffList()
	local list = {}
	for _, book in ipairs(Data().books) do if not Mine(book) then list[#list + 1] = book end end
	return list
end

-- The zone map the player is in (a zone, not a cave or a city part).
local function PlayerZone()
	local mapID = C_Map.GetBestMapForUnit("player")
	for _ = 1, 6 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if not info then return nil end
		if info.mapType == (Enum.UIMapType and Enum.UIMapType.Zone or 3) then return mapID end
		mapID = info.parentMapID
	end
end

local picked -- a book the player chose (board, route, map): the next one until it is picked up
function Kit.Picked() return picked end
function Kit.SetPicked(book) picked = book end
-- The next book: a picked one while it is still out there, else the first open one on your way in the zone you are
-- in, else the first open one in route order.
local function NextBook()
	if picked and State(picked) == "todo" then return picked end
	picked = nil
	local zone = PlayerZone()
	local first
	for _, book in ipairs(MainList()) do
		if State(book) == "todo" then
			if zone and book.uiMap == zone then return book end
			first = first or book
		end
	end
	return first
end

-- Cave books (0.77.2, item 7): the arrow goes to the cave's mouth first ("Cavern of Mists - entrance", "the book is
-- inside"), then on to the book (place.next: Nav's arrival hands over). Already inside - the client's map is the cave's
-- (book.inside.caveMap; Forever has no cave maps, so this is for a client that does) or within P.MOUTH yards of the mouth -
-- the arrow points at the book at once. The book's spot is book.inside (world coordinates) when x, y is the mouth.
function P.InnerPlace(book, note)
	local inside = book.inside
	if inside then
		return { c = inside.c, wx = inside.wx, wy = inside.wy, title = book.name, note = ("inside %s, %.1f, %.1f on the cave map"):format(book.cave or "the cave", inside.cx, inside.cy), where = note }
	end
	return { mapID = book.uiMap, x = book.x / 100, y = book.y / 100, title = book.name, note = note, where = note }
end

function P.MouthPlace(book, note)
	return { mapID = book.uiMap, x = book.entrance.x / 100, y = book.entrance.y / 100, title = (book.cave or book.place or "Cave") .. " - entrance",
		note = "the book is inside", where = note }
end

function P.InCave(book)
	local mapID = C_Map.GetBestMapForUnit("player")
	if book.inside and mapID ~= nil and mapID == book.inside.caveMap then return true end
	local yards = Nav and Nav.Measure and Nav.Measure(P.MouthPlace(book, ""))
	return yards ~= nil and yards <= P.MOUTH
end
Books.InCave = P.InCave

local function Place(book, spot)
	spot = spot or book
	local note = book.zone .. (book.place and (", " .. book.place) or "") .. (book.cave and " (underground)" or "")
	if spot == book and book.entrance then
		local inner = P.InnerPlace(book, note)
		if P.InCave(book) then return inner end
		local mouth = P.MouthPlace(book, note)
		mouth.next = inner
		return mouth
	end
	return { mapID = spot.uiMap, x = spot.x / 100, y = spot.y / 100, title = book.name, note = note, where = note }
end
Books.Place = Place

local function City()
	return Side() == "H" and "Undercity, Magic Quarter" or "Stormwind, Mage Quarter"
end

local function TurnInPlace(who)
	who = who or Data().turnIn[Side()]
	-- npc: the target button near the librarian / the mage trainer (Modules/Guide/Rares.lua, 0.78.0).
	return { mapID = who.uiMap, x = who.x / 100, y = who.y / 100, title = who.name, note = City(), where = Side() == "H" and "Undercity" or "Stormwind",
		npc = { name = who.name, id = who.npc, role = "Library Books" } }
end

-- Who takes this book: the librarian, or the mage trainer for the level-60 books.
local function Taker(book)
	local data = Data()
	return (book and Trainer(book)) and data.trainer[Side()] or data.turnIn[Side()]
end

local function GuideTo(place)
	if Nav and Nav.SetTarget and place then Nav.SetTarget(place) end
end

-- The mob level range of the book's zone, plain: "40-50" (0.77.2: no quest-difficulty colour - red read as "you
-- can't", and every book can be fetched at any level). DangerWords says how it stands against your level, as a fact.
local function LevelText(book)
	local lo, hi = P.Range(book)
	if not hi then return nil end
	return lo == hi and tostring(hi) or (lo .. "-" .. hi)
end

function P.Words(book)
	local _, hi = P.Range(book)
	if not hi then return nil end
	local d = hi - MyLevel()
	if d <= 0 then return "at or below your level" end
	return ("up to %d level%s above you"):format(d, d == 1 and "" or "s")
end
Books.LevelText, Books.DangerWords = LevelText, P.Words

-- Reward items: name, icon, quality colour, the kind of item, its main stats (the client's item cache; asked for when
-- missing and waited for: itemWatch redraws the board when one arrives).
local itemWatch -- below (A.WatchItems)
local function ItemName(id)
	local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if type(name) ~= "string" then
		if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
		itemWatch:Wait(id)
		return "Loading..."
	end
	return name
end
local function ItemIcon(id)
	local icon = C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
	return icon or BOOK_FILE
end
local function ItemColor(id)
	local _, _, quality = C_Item.GetItemInfo(id)
	if quality == nil then itemWatch:Wait(id) end
	return A.QualityColor(quality)
end
local KIND = { INVTYPE_NECK = "Neck", INVTYPE_FINGER = "Ring", INVTYPE_SHIELD = "Shield", INVTYPE_HOLDABLE = "Off-hand", INVTYPE_RANGED = "Bow", INVTYPE_RANGEDRIGHT = "Ranged" }
local WORD = { INVTYPE_NECK = "necklace", INVTYPE_FINGER = "ring" }
local function EquipLoc(id)
	if not C_Item.GetItemInfoInstant then return nil end
	local _, _, _, loc = C_Item.GetItemInfoInstant(id)
	return type(loc) == "string" and loc or nil
end
local STAT_SHORT = { ITEM_MOD_STAMINA_SHORT = "Sta", ITEM_MOD_AGILITY_SHORT = "Agi", ITEM_MOD_INTELLECT_SHORT = "Int",
	ITEM_MOD_SPIRIT_SHORT = "Spi", ITEM_MOD_STRENGTH_SHORT = "Str" }
local function ItemLine(id)
	local parts = { KIND[EquipLoc(id) or ""] or "Reward" }
	local _, link = C_Item.GetItemInfo(id)
	if link == nil then itemWatch:Wait(id) end
	local stats = type(link) == "string" and C_Item.GetItemStats and C_Item.GetItemStats(link)
	if type(stats) == "table" then
		local list = {}
		for key, short in pairs(STAT_SHORT) do
			local value = stats[key]
			if type(value) == "number" and value > 0 then list[#list + 1] = ("+%d %s"):format(value, short) end
		end
		table.sort(list)
		if #list > 0 then parts[#parts + 1] = table.concat(list, " ") end
	end
	return table.concat(parts, " · ")
end
local function ItemMinLevel(id)
	local _, _, _, _, minLevel = C_Item.GetItemInfo(id)
	if minLevel == nil then itemWatch:Wait(id) end
	return tonumber(minLevel) or 0
end

--------------------------------------------------------------------------------
-- The next step: one sentence and what its button does
--------------------------------------------------------------------------------

-- { kind, text (with colour codes), button (label or nil), act = function } in this order: choose a goal; the goal's
-- tier reached (claimed / come back at level N / ready); books to hand in; the next book; level-60 books for the
-- trainer; nothing left.
local OpenPicker -- below
local function NextStep()
	local data = Data()
	local handed, carried, forTrainer = Counts()
	local who = data.turnIn[Side()]
	local tier = GoalTier()
	if not tier then
		return { kind = "goal", text = C_GOLD .. "Choose a goal|r " .. C_LINE .. "and SpookieUI plans which books to fetch, in flight-path order.|r",
			button = "Choose goal", act = function() OpenPicker(true) end }
	end
	local goal = CharDB().goal
	if handed >= tier.books then
		if C_QuestLog.IsQuestFlaggedCompleted(tier.quest) then
			return { kind = "claimed", text = C_GOLD .. "Goal reached.|r " .. C_LINE .. "Choose another goal to keep going.|r",
				button = "Change goal", act = function() OpenPicker(true) end }
		end
		if MyLevel() < (tier.minLevel or 1) then
			return { kind = "level", text = ("%sAll %d books handed in.|r %sBack to %s at level %d - you are %d.|r"):format(C_GOLD, tier.books, C_LINE, who.name, tier.minLevel, MyLevel()) }
		end
		return { kind = "ready", text = ("%s%s is ready.|r %sTalk to %s, %s.|r"):format(C_GOLD, ItemName(goal), C_LINE, who.name, City()),
			button = "Guide me", act = function() GuideTo(TurnInPlace(who)) end }
	end
	if carried > 0 then
		return { kind = "handin", text = ("%s%d book%s to hand in|r %s· %s, %s|r"):format(C_GOLD, carried, carried == 1 and "" or "s", C_LINE, who.name, City()),
			button = "Guide me", act = function() GuideTo(TurnInPlace(who)) end }
	end
	local book = NextBook()
	if book then
		return { kind = "book", book = book, text = ("%sNext: %s|r %s· %s%s|r"):format(C_GOLD, book.name, C_LINE, book.zone, book.place and (", " .. book.place) or ""),
			button = "Guide me", act = function() picked = book GuideTo(Place(book)) end }
	end
	if forTrainer > 0 then
		local trainer = data.trainer[Side()]
		return { kind = "trainer", text = ("%s%d book%s for the mage trainer|r %s· %s, beside %s|r"):format(C_GOLD, forTrainer, forTrainer == 1 and "" or "s", C_LINE, trainer.name, who.name),
			button = "Guide me", act = function() GuideTo(TurnInPlace(trainer)) end }
	end
	return { kind = "none", text = C_GOLD .. "No more books on your way.|r " .. C_LINE .. "Put a left-out book back: right-click it under Spares.|r" }
end

--------------------------------------------------------------------------------
-- Map pins (a Map and arrow layer: the map button's menu)
--------------------------------------------------------------------------------

local Refresh -- below
local function PinMode()
	local mode = DB().booksPins
	if mode == "open" then return "way" end -- 0.66: "Books to hand in"
	if mode == "way" or mode == "all" then return mode end
	return "off"
end

local function BookPin(book, spot, guided)
	local state = State(book)
	local lines = { book.zone .. (book.place and (", " .. book.place) or "") .. (book.cave and " (underground)" or "") }
	local level = LevelText(book)
	if level then lines[#lines + 1] = "Mobs " .. level .. ", " .. P.Words(book) end
	if book.entrance and spot == book then
		lines[#lines + 1] = ("Cave entrance %.1f, %.1f - the book is inside"):format(book.entrance.x, book.entrance.y)
	end
	if state == "done" then lines[#lines + 1] = C_GREY .. "Handed in|r"
	elseif state == "bags" then
		lines[#lines + 1] = C_GREY .. (Banked(book) and "In your bank - hand in at " or "In your bags - hand in at ") .. Taker(book).name .. "|r"
	end
	if book.note then lines[#lines + 1] = book.note end
	if spot ~= book then lines[#lines + 1] = "One of two spots: take it at either" end
	-- A book already picked up (bags or bank, 0.77.3): a small tick (the board's) at 0.8 with a dark outline (it reads on
	-- bright map art; 0.55 of the whole pin was too faint, the user), the hand-in "?" in its corner at full strength; under
	-- the live pins and never a stack's first (Nav: behind); the change fades over 200 ms (fadeKey).
	if state == "bags" then
		return {
			x = spot.x / 100, y = spot.y / 100, atlas = TICK_ATLAS, icon = TICK_FILE, keepAspect = true, scale = 0.6, iconAlpha = 0.8,
			shadow = true, badge = TURNIN_ATLAS, badgeIcon = TURNIN_FILE,
			behind = true, fadeKey = book.item, titleColor = GREY,
			title = book.name, lines = lines, place = TurnInPlace(Taker(book)), clusterHint = "guide me",
			onClick = function() GuideTo(TurnInPlace(Taker(book))) end,
		}
	end
	return {
		x = spot.x / 100, y = spot.y / 100, atlas = BOOK_ATLAS, icon = BOOK_FILE, keepAspect = true,
		scale = guided and 1.25 or 1, alpha = state == "done" and 0.45 or 1, desaturate = state == "done", fadeKey = book.item,
		tracked = guided or nil, -- the next book: above the ordinary pins and first in its stack (Navigation.lua, Nav.Z)
		title = book.name, lines = lines, place = Place(book, spot), clusterHint = "guide me",
		onClick = function() picked = book GuideTo(Place(book, spot)) Refresh(true) end,
	}
end

local function Provider(mapID)
	local data = Data()
	local mode = PinMode()
	if not data or mode == "off" then return end
	local books
	if mode == "way" then
		books = {}
		for _, book in ipairs(MainList()) do if State(book) ~= "done" then books[#books + 1] = book end end
	else
		books = Pool()
	end
	local list, guided = {}, NextBook()
	for _, book in ipairs(books) do
		if book.uiMap == mapID then list[#list + 1] = BookPin(book, book, book == guided) end
		for _, spot in ipairs(book.alt or {}) do
			if spot.uiMap == mapID then list[#list + 1] = BookPin(book, spot, book == guided) end
		end
	end
	local _, carried, forTrainer = Counts()
	for _, hand in ipairs({ { who = data.turnIn[Side()], count = carried, role = "Librarian" }, { who = data.trainer[Side()], count = forTrainer, role = "Mage trainer" } }) do
		local who = hand.who
		if hand.count > 0 and who.uiMap == mapID then
			list[#list + 1] = { x = who.x / 100, y = who.y / 100, atlas = TURNIN_ATLAS, icon = TURNIN_FILE, title = who.name,
				lines = { ("Books to hand in: %d"):format(hand.count), hand.role }, place = TurnInPlace(who) }
		end
	end
	return list
end

local function SetPinMode(mode) ns.SetOption("navigation", "booksPins", mode) end

local ShowBoard -- below
local function Menu(sub)
	sub:CreateButton("Open Library Books", function() ShowBoard() end)
	sub:CreateDivider()
	sub:CreateTitle("Pins")
	local function Is(mode) return PinMode() == mode end
	sub:CreateRadio("Off", Is, SetPinMode, "off")
	sub:CreateRadio("On my way", Is, SetPinMode, "way")
	sub:CreateRadio("All books", Is, SetPinMode, "all")
end

--------------------------------------------------------------------------------
-- The board
--------------------------------------------------------------------------------

local board -- the frame
-- The board's own state, kept here, not as fields on the templated frame: the goal list, the book states last drawn (a
-- change between two drawings animates), the filter button.
local picker, shownStates, filterButton
local FILTERS = { { "goal", "For my goal" }, { "all", "All books" }, { "todo", "Not found yet" }, { "bags", "In your bags" }, { "done", "Handed in" } }
local SLOT_W, SLOT_H, COL_X, ROW_Y, HEAD_H, GRID_W, GRID_H = 196, 48, 206, 52, 22, 608, 318
local TRACK_W = 316

local function FilterName(key) for _, f in ipairs(FILTERS) do if f[1] == key then return f[2] end end return key end

-- The grid's items for the filter and search: { book = b } or { head, sub }.
local function GridItems(filter, query)
	local items = {}
	local q = query and query:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
	local function Match(book)
		if q == "" then return true end
		local hay = (book.name .. " " .. book.zone .. " " .. (book.place or "")):lower()
		return hay:find(q, 1, true) ~= nil
	end
	local main = MainList()
	local spares = Spares(main)
	if filter == "goal" then
		for _, book in ipairs(main) do if Match(book) then items[#items + 1] = { book = book } end end
		local list = {}
		for _, book in ipairs(spares) do if Match(book) then list[#list + 1] = { book = book, spare = true } end end
		if #list > 0 then
			items[#items + 1] = { head = "Spares", sub = "if a book on your way is too hard" }
			for _, item in ipairs(list) do items[#items + 1] = item end
		end
		return items
	end
	local mine, seen = {}, {}
	for _, book in ipairs(main) do seen[book] = true mine[#mine + 1] = book end
	for _, book in ipairs(spares) do seen[book] = true mine[#mine + 1] = book end
	for _, book in ipairs(Pool()) do if not seen[book] then mine[#mine + 1] = book end end -- handed-in trainer books
	for _, book in ipairs(mine) do
		local state = State(book)
		if Match(book) and (filter == "all" or state == filter) then items[#items + 1] = { book = book } end
	end
	if filter == "all" then
		local list = {}
		for _, book in ipairs(OffList()) do if Match(book) then list[#list + 1] = { book = book, off = true } end end
		if #list > 0 then
			items[#items + 1] = { head = "Not for you", sub = "other faction, or not in Forever" }
			for _, item in ipairs(list) do items[#items + 1] = item end
		end
	end
	return items
end

-- Pages of { item, x, y }: three columns 206 apart, rows 52 apart, a header 22 high on a row of its own.
local function LayoutPages(items)
	local pages, y, col = { {} }, 0, 0
	for _, item in ipairs(items) do
		if item.head then
			if col > 0 then y = y + ROW_Y col = 0 end
			if y + HEAD_H + ROW_Y > GRID_H then pages[#pages + 1] = {} y = 0 end
			table.insert(pages[#pages], { item = item, x = 0, y = y })
			y = y + HEAD_H
		else
			if y + SLOT_H > GRID_H then pages[#pages + 1] = {} y, col = 0, 0 end
			table.insert(pages[#pages], { item = item, x = col * COL_X, y = y })
			col = col + 1
			if col == 3 then col = 0 y = y + ROW_Y end
		end
	end
	return pages
end

local function BookTooltip(owner, book)
	local state = State(book)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(book.name, 1, 1, 1)
	GameTooltip:AddLine("Library book", GOLD[1], GOLD[2], GOLD[3])
	GameTooltip:AddLine(book.zone .. (book.place and (" · " .. book.place) or "") .. (book.cave and " (underground)" or ""), LINE[1], LINE[2], LINE[3])
	if state == "off" then
		local why = book.unavailable or ((book.side == "A" and "Alliance" or "Horde") .. " only: the other faction's librarian takes it.")
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(why, GREY[1], GREY[2], GREY[3], true)
		GameTooltip:Show()
		return
	end
	local level = LevelText(book)
	if level then GameTooltip:AddLine(("Mobs %s, %s"):format(level, P.Words(book)), LINE[1], LINE[2], LINE[3]) end
	if book.entrance then GameTooltip:AddLine(("Cave: the arrow goes to the entrance (%.1f, %.1f) first, then inside"):format(book.entrance.x, book.entrance.y), LINE[1], LINE[2], LINE[3], true) end
	-- Why it is on your way, or not (the plan from where you are).
	local p = state == "todo" and P.Plan() or nil
	local info = p and p.info[book]
	if info then
		GameTooltip:AddLine(("On your way: about %d min from the stop before"):format(math.max(1, math.floor(info.seconds / 60 + 0.5))), GREEN[1], GREEN[2], GREEN[3], true)
		if info.over then
			local other = info.over
			GameTooltip:AddLine(("Chosen over %s: %s"):format(other.zone, p.left[other] or "farther"), LINE[1], LINE[2], LINE[3], true)
		end
	elseif p and p.left[book] then
		GameTooltip:AddLine("Not on your way now: " .. p.left[book], LINE[1], LINE[2], LINE[3], true)
	end
	if book.note then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(book.note, LINE[1], LINE[2], LINE[3], true)
	end
	GameTooltip:AddLine(" ")
	local who = Taker(book)
	local data = Data()
	GameTooltip:AddLine("Hand in: " .. who.name .. (Trainer(book) and (", beside " .. data.turnIn[Side()].name) or (", " .. City())), LINE[1], LINE[2], LINE[3], true)
	if state == "done" then GameTooltip:AddLine("Handed in on this character", GREY[1], GREY[2], GREY[3])
	elseif state == "bags" then GameTooltip:AddLine(Banked(book) and "In your bank: take it out to hand it in" or "In your bags", YELLOW[1], YELLOW[2], YELLOW[3]) end
	if Trainer(book) then GameTooltip:AddLine("Unconfirmed whether it counts toward the rewards", ORANGE[1], ORANGE[2], ORANGE[3], true) end
	if Skipped(book) and state == "todo" then GameTooltip:AddLine("Left out of your way", GREY[1], GREY[2], GREY[3]) end
	if state == "todo" then GameTooltip:AddLine("Click: guide me", GREEN[1], GREEN[2], GREEN[3]) end
	if state == "bags" then GameTooltip:AddLine("Click: guide me to " .. who.name, GREEN[1], GREEN[2], GREEN[3]) end
	GameTooltip:AddLine("<Right-click for more>", GREEN[1], GREEN[2], GREEN[3])
	GameTooltip:Show()
end

local function RewardTooltip(owner, id)
	local tier = TierOf(id)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(id)
	if tier then GameTooltip:AddLine(("Reward for %d books (choose one)"):format(tier.books), GOLD[1], GOLD[2], GOLD[3]) end
	if CharDB().goal == id then GameTooltip:AddLine("Your goal", GREEN[1], GREEN[2], GREEN[3])
	else GameTooltip:AddLine("<Click to make it your goal>", GREEN[1], GREEN[2], GREEN[3]) end
	GameTooltip:Show()
end

local function LinkBook(book)
	local _, link = C_Item.GetItemInfo(book.item)
	if type(link) == "string" then
		-- Into the chat box being typed in; with none open, a new one opens with the link (Blizzard's HandleModifiedItemClick).
		if not (ChatEdit_InsertLink and ChatEdit_InsertLink(link)) and ChatFrame_OpenChat then ChatFrame_OpenChat(link) end
	elseif C_Item.RequestLoadItemDataByID then
		C_Item.RequestLoadItemDataByID(book.item) -- not in the item cache yet: the next shift-click links it
	end
end

local DrawBoard, SetGoal, ToggleSkip, ShowTabs -- below

local function BookMenu(owner, book)
	ns.ContextMenu(owner, function(_, root)
		root:CreateTitle(book.name)
		local state = State(book)
		if state == "todo" then
			root:CreateButton("Guide me", function() picked = book GuideTo(Place(book)) Refresh(true, true) end)
			-- Only a librarian book on your way can be left out of it (or one left out put back).
			local onWay = false
			for _, b in ipairs(MainList()) do if b == book then onWay = true end end
			if Skipped(book) then
				root:CreateButton("Put back on my way", function() ToggleSkip(book) end)
			elseif onWay then
				root:CreateButton("Leave out of my way", function() ToggleSkip(book) end)
			end
		elseif state == "bags" then
			root:CreateButton("Guide me to " .. Taker(book).name, function() GuideTo(TurnInPlace(Taker(book))) end)
		end
		root:CreateButton("Link in chat", function() LinkBook(book) end)
	end)
end

-- A book slot (196 x 48, the Toy Box's look): the icon in its collection border, the name, a second line, a badge.
local function NewSlot(parent, book)
	local slot = CreateFrame("Button", nil, parent)
	slot:SetSize(SLOT_W, SLOT_H)
	slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	slot.book = book
	slot.box = CreateFrame("Frame", nil, slot)
	slot.box:SetSize(38, 38)
	slot.box:SetPoint("TOPLEFT", 4, -5)
	local black = slot.box:CreateTexture(nil, "BACKGROUND")
	black:SetAllPoints()
	black:SetColorTexture(0, 0, 0, 1)
	slot.icon = slot.box:CreateTexture(nil, "ARTWORK")
	slot.icon:SetAllPoints()
	slot.icon:SetTexture(ItemIcon(book.item))
	slot.border = slot.box:CreateTexture(nil, "OVERLAY")
	slot.border:SetPoint("TOPLEFT", -6, 6)
	slot.border:SetPoint("BOTTOMRIGHT", 6, -6)
	slot.hover = slot.box:CreateTexture(nil, "HIGHLIGHT")
	slot.hover:SetAllPoints()
	slot.hover:SetColorTexture(1, 1, 1, 0.18)
	slot.hover:SetBlendMode("ADD")
	slot.badge = slot.box:CreateTexture(nil, "OVERLAY", nil, 2)
	slot.name = Font(slot, "GameFontNormalSmall2")
	slot.name:SetPoint("TOPLEFT", 50, -7)
	slot.name:SetWidth(146)
	slot.name:SetJustifyH("LEFT")
	slot.name:SetJustifyV("TOP")
	slot.name:SetMaxLines(2)
	slot.name.cutWithTip = true -- a name longer than two lines ("A Web of Lies: Debunking Myths and Legends") is cut, whole in the tooltip
	slot.line = Font(slot, "GameFontHighlightSmall", LINE)
	slot.line:SetPoint("TOPLEFT", 50, -32)
	slot.line:SetWidth(146)
	slot.line:SetJustifyH("LEFT")
	slot.line:SetWordWrap(false)
	slot.line.cutWithTip = true -- "Stranglethorn Vale 30-45" may not fit: the tooltip has the zone and the levels whole
	slot:SetScript("OnEnter", function(self) BookTooltip(self, self.book) end)
	slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
	slot:SetScript("OnClick", Guard(function(self, button)
		local b = self.book
		GameTooltip:Hide()
		if IsModifiedClick and IsModifiedClick("CHATLINK") then LinkBook(b) return end
		if button == "RightButton" then BookMenu(self, b) return end
		local state = State(b)
		if state == "todo" then
			picked = b
			GuideTo(Place(b))
			Refresh(true, true)
		elseif state == "bags" then
			GuideTo(TurnInPlace(Taker(b)))
		end
	end))
	return slot
end

-- The slot's look for its book's state; fx: "loot" / "handin" animate the change (a game event, not a click).
local function PaintSlot(slot, state, item, fx)
	local book = slot.book
	local done, bags, off = state == "done", state == "bags", state == "off"
	slot.icon:SetDesaturated(state == "todo" or off)
	if slot.icon.SetDesaturation then slot.icon:SetDesaturation((state == "todo" or off) and 1 or 0) end
	local shade = off and 0.45 or (state == "todo" and 0.7 or 1)
	slot.icon:SetVertexColor(shade, shade, shade)
	local borderAtlas = (bags or done) and COLLECTED_ATLAS or UNCOLLECTED_ATLAS
	Look(slot.border, borderAtlas, ICON_FRAME_FILE)
	if Hook.HasAtlas(borderAtlas) then
		slot.border:SetVertexColor(1, 1, 1)
	else
		-- The plain icon frame: gold for a book you have had, grey for one still out there.
		local lit = bags or done
		slot.border:SetVertexColor(lit and 1 or 0.5, lit and 0.82 or 0.5, lit and 0 or 0.5)
	end
	slot.name:SetText(book.name)
	if done or off then slot.name:SetTextColor(GREY[1], GREY[2], GREY[3])
	elseif bags then slot.name:SetTextColor(1, 1, 1)
	else slot.name:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) end
	local line
	if off then line = book.quest and ((book.side == "A" and "Alliance" or "Horde") .. " only") or "Not in Forever"
	elseif done then line = "Handed in"
	elseif bags then
		local where = Banked(book) and "In your bank" or "In your bags"
		line = where .. (Trainer(book) and " · mage trainer" or " · hand in")
	else line = book.zone .. (LevelText(book) and (" " .. LevelText(book)) or "") end
	slot.line:SetText(line)
	if done or off then slot.line:SetTextColor(GREY[1], GREY[2], GREY[3])
	elseif bags then slot.line:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])
	else slot.line:SetTextColor(LINE[1], LINE[2], LINE[3]) end
	slot.badge:ClearAllPoints()
	if done then
		Look(slot.badge, TICK_ATLAS, TICK_FILE)
		slot.badge:SetSize(17, 14)
		slot.badge:SetPoint("TOPLEFT", 28, -30)
		slot.badge:Show()
	elseif bags then
		Look(slot.badge, TURNIN_ATLAS, TURNIN_FILE)
		slot.badge:SetSize(18, 18)
		slot.badge:SetPoint("TOPLEFT", -4, 4)
		slot.badge:Show()
	else
		slot.badge:Hide()
	end
	slot.badge:SetAlpha(1)
	slot.badge:SetScale(1)
	local badge = slot.badge
	if fx == "loot" and bags then
		-- Looted: the icon colours in, the "?" pops in.
		local icon = slot.icon
		icon:SetDesaturated(false)
		Animate(icon, "loot", 0.2, 0, function(p)
			if icon.SetDesaturation then icon:SetDesaturation(1 - p) end
			local s = 0.7 + 0.3 * p
			icon:SetVertexColor(s, s, s)
		end)
		Animate(badge, "pop", 0.16, 0.08, function(p) badge:SetAlpha(p) badge:SetScale(0.8 + 0.2 * p) end)
	elseif fx == "handin" and done then
		-- Handed in: the tick pops, the name greys.
		Animate(badge, "pop", 0.16, 0, function(p) badge:SetAlpha(p) badge:SetScale(0.8 + 0.2 * p) end)
		local name = slot.name
		Animate(name, "grey", 0.12, 0, function(p)
			name:SetTextColor(1 + (GREY[1] - 1) * p, 1 + (GREY[2] - 1) * p, 1 + (GREY[3] - 1) * p)
		end)
	end
	slot.state = state
	slot.off = off
	slot.spare = item and item.spare
end

local function Header(parent)
	local head = CreateFrame("Frame", nil, parent)
	head:SetSize(GRID_W, 20)
	head.title = Font(head, "GameFontNormal")
	head.title:SetPoint("LEFT", 4, 0)
	head.sub = Font(head, "GameFontHighlightSmall", LINE)
	head.sub:SetPoint("LEFT", head.title, "RIGHT", 10, -1)
	head.line = head:CreateTexture(nil, "ARTWORK")
	head.line:SetHeight(1)
	head.line:SetPoint("LEFT", head.sub, "RIGHT", 10, 0)
	head.line:SetPoint("RIGHT")
	head.line:SetColorTexture(1, 1, 1, 1)
	if head.line.SetGradient and CreateColor then head.line:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.35), CreateColor(1, 0.82, 0, 0)) end
	return head
end

local function PanelButton(parent, text, width)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(text)
	local label = button.GetFontString and button:GetFontString()
	if label then label:SetWordWrap(false) end
	return button
end

-- The goal block: "Goal", the reward in its gold loot border, its name, "N books · claim at level L", the dropdown
-- arrow with "Change goal".
local function BuildGoal(content)
	local goal = CreateFrame("Button", nil, content)
	goal:SetSize(236, 76)
	goal:SetPoint("TOPLEFT", 60, -4)
	goal.label = Font(goal, "GameFontNormalSmall")
	goal.label:SetPoint("TOPLEFT", 50, -2)
	goal.label:SetText("Goal")
	goal.iconBox = CreateFrame("Frame", nil, goal)
	goal.iconBox:SetSize(40, 40)
	goal.iconBox:SetPoint("TOPLEFT", 0, -22)
	local black = goal.iconBox:CreateTexture(nil, "BACKGROUND")
	black:SetAllPoints()
	black:SetColorTexture(0, 0, 0, 1)
	goal.icon = goal.iconBox:CreateTexture(nil, "ARTWORK")
	goal.icon:SetPoint("CENTER")
	goal.icon:SetSize(40, 40)
	goal.border = goal.iconBox:CreateTexture(nil, "OVERLAY")
	goal.border:SetSize(58, 58)
	goal.border:SetPoint("CENTER")
	goal.empty = goal.iconBox:CreateTexture(nil, "OVERLAY")
	goal.empty:SetPoint("TOPLEFT", -5, 5)
	goal.empty:SetPoint("BOTTOMRIGHT", 5, -5)
	if not Look(goal.empty, UNCOLLECTED_ATLAS, ICON_FRAME_FILE) then goal.empty:Hide() end
	goal.name = Font(goal, "GameFontHighlightMed2")
	goal.name:SetPoint("TOPLEFT", 50, -16)
	goal.name:SetWidth(186)
	goal.name:SetJustifyH("LEFT")
	goal.name:SetWordWrap(false)
	goal.sub = Font(goal, "GameFontHighlightSmall")
	goal.sub:SetPoint("TOPLEFT", 50, -36)
	goal.sub:SetWidth(186)
	goal.sub:SetJustifyH("LEFT")
	goal.sub:SetWordWrap(false)
	goal.arrow = goal:CreateTexture(nil, "ARTWORK")
	goal.arrow:SetSize(20, 20)
	goal.arrow:SetPoint("TOPLEFT", 48, -52)
	Look(goal.arrow, DROPDOWN_ATLAS, DROPDOWN_FILE)
	goal.change = Font(goal, "GameFontNormalSmall")
	goal.change:SetPoint("LEFT", goal.arrow, "RIGHT", 3, 0)
	goal:SetScript("OnEnter", function(self)
		self.name:SetAlpha(0.85)
		local tier = GoalTier()
		if not tier then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(("%d different books"):format(tier.books), 1, 1, 1)
		local _, count, sets = Books.SetsText(tier.books)
		local parts = {}
		for _, set in ipairs(sets or {}) do parts[#parts + 1] = ("%d in the %d set"):format(count[set], set) end
		GameTooltip:AddLine(((Side() == "H" and "Horde" or "Alliance") .. " can hand in " .. table.concat(parts, ", ") .. "."), LINE[1], LINE[2], LINE[3], true)
		GameTooltip:AddLine("Any book can be fetched at any level; only the reward asks for a level" .. ((tier.minLevel or 1) > 1 and (" (" .. tier.minLevel .. ")") or "") .. ".", LINE[1], LINE[2], LINE[3], true)
		GameTooltip:AddLine("<Click to change the goal>", GREEN[1], GREEN[2], GREEN[3])
		GameTooltip:Show()
	end)
	goal:SetScript("OnLeave", function(self) self.name:SetAlpha(1) GameTooltip:Hide() end)
	goal:SetScript("OnClick", Guard(function() OpenPicker(true) end))
	return goal
end

-- The track: the count, "N to go", the bar with the books in the bags in a fainter part, a node per tier (its reward
-- icons over it, a tick and the number under it).
local function BuildTrack(content)
	local track = CreateFrame("Frame", nil, content)
	track:SetSize(326, 76)
	track:SetPoint("TOPLEFT", 300, -6)
	track.count = Font(track, "GameFontHighlightMed2")
	track.count:SetPoint("TOPLEFT", 0, 0)
	track.bags = Font(track, "GameFontNormalSmall2", YELLOW)
	track.bags:SetPoint("BOTTOMLEFT", track.count, "BOTTOMRIGHT", 6, 1)
	track.togo = Font(track, "GameFontHighlightSmall2", LINE)
	track.togo:SetPoint("TOPRIGHT", -10, -2)
	local bar = CreateFrame("Frame", nil, track)
	bar:SetSize(TRACK_W, 12)
	bar:SetPoint("TOPLEFT", 0, -50)
	local edge = bar:CreateTexture(nil, "BACKGROUND")
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	edge:SetColorTexture(0, 0, 0, 1)
	local bg = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
	bg:SetAllPoints()
	bg:SetColorTexture(0.06, 0.06, 0.06, 0.9)
	bar.ghost = bar:CreateTexture(nil, "BORDER")
	bar.ghost:SetPoint("TOPLEFT", 1, -1)
	bar.ghost:SetPoint("BOTTOMLEFT", 1, 1)
	bar.ghost:SetColorTexture(1, 1, 0, 0.28)
	bar.fill = bar:CreateTexture(nil, "ARTWORK")
	bar.fill:SetPoint("TOPLEFT", 1, -1)
	bar.fill:SetPoint("BOTTOMLEFT", 1, 1)
	bar.fill:SetTexture(BAR_FILE)
	bar.fill:SetVertexColor(0.1, 0.45, 0.91)
	bar.spark = bar:CreateTexture(nil, "OVERLAY")
	bar.spark:SetSize(10, 28)
	if not Look(bar.spark, SPARK_ATLAS, SPARK_FILE) then bar.spark:SetColorTexture(1, 1, 1, 1) end
	bar.spark:SetBlendMode("ADD")
	bar.spark:SetAlpha(0)
	track.bar = bar
	track.nodes = {}
	return track
end

local function NewNode(track)
	local node = CreateFrame("Frame", nil, track)
	node:SetSize(1, 76)
	node.tick = node:CreateTexture(nil, "OVERLAY")
	node.tick:SetSize(4, 18)
	node.tick:SetPoint("TOP", node, "TOPLEFT", 0, -48)
	node.tick:SetColorTexture(1, 0.82, 0, 0.45)
	node.tickInner = node:CreateTexture(nil, "OVERLAY", nil, 1)
	node.tickInner:SetSize(2, 16)
	node.tickInner:SetPoint("CENTER", node.tick)
	node.tickInner:SetColorTexture(0, 0, 0, 1)
	node.num = Font(node, "GameFontNormalSmall")
	node.num:SetPoint("TOP", node, "TOPLEFT", 0, -68)
	node.icons = {}
	return node
end

local function NodeIcon(node, i)
	local icon = node.icons[i]
	if icon then return icon end
	icon = CreateFrame("Button", nil, node)
	icon:SetSize(20, 20)
	local black = icon:CreateTexture(nil, "BACKGROUND")
	black:SetPoint("TOPLEFT", -1, 1)
	black:SetPoint("BOTTOMRIGHT", 1, -1)
	black:SetColorTexture(0, 0, 0, 1)
	icon.art = icon:CreateTexture(nil, "ARTWORK")
	icon.art:SetAllPoints()
	icon.border = icon:CreateTexture(nil, "OVERLAY")
	icon.border:SetSize(30, 30)
	icon.border:SetPoint("CENTER")
	icon.glow = icon:CreateTexture(nil, "OVERLAY", nil, 1)
	icon.glow:SetSize(38, 38)
	icon.glow:SetPoint("CENTER")
	if not Look(icon.glow, GOLD_GLOW_ATLAS, GLOW_FILE) then icon.glow:SetColorTexture(1, 0.82, 0, 0.5) end
	icon.glow:SetBlendMode("ADD")
	icon.glow:SetAlpha(0)
	icon:SetScript("OnEnter", function(self) RewardTooltip(self, self.itemID) end)
	icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
	icon:SetScript("OnClick", Guard(function(self) if CharDB().goal ~= self.itemID then SetGoal(self.itemID, true) end end))
	node.icons[i] = icon
	return icon
end

-- The next-step line: two copies, so a change cross-fades in place.
local function NewLine(parent)
	local line = CreateFrame("Frame", nil, parent)
	line:SetAllPoints()
	line.icon = line:CreateTexture(nil, "ARTWORK")
	line.icon:SetSize(22, 20)
	line.icon:SetPoint("LEFT", 8, 0)
	line.text = Font(line, "GameFontHighlight")
	line.text:SetPoint("LEFT", 36, 0)
	line.text:SetPoint("RIGHT", -120, 0)
	line.text:SetJustifyH("LEFT")
	line.text:SetWordWrap(false)
	line.button = PanelButton(line, "Guide me", 104)
	line.button:SetPoint("RIGHT", -2, 0)
	line.button:SetScript("OnClick", Guard(function(self) local step = self:GetParent().step if step and step.act then step.act() Refresh(true, true) end end))
	return line
end

-- The goal list: a Blizzard-menu-like panel unfolding under the goal. A header per tier (its books, the level to claim
-- it), a row per reward (icon, name in its quality colour, kind and stats, its own level requirement in red).
local function BuildPicker()
	picker = CreateFrame("Frame", nil, board)
	picker:SetWidth(316)
	-- A strata above the board (0.70.2, in game: the book grid showed through it - the board is a top-level frame, so a
	-- raise moved its children above a level set once): under the goal, its left edge with the goal icon.
	picker:SetFrameStrata("DIALOG")
	picker:SetFrameLevel(20)
	picker:SetPoint("TOPLEFT", board.goal, "BOTTOMLEFT", 0, -4)
	picker:EnableMouse(true)
	picker:SetClipsChildren(true)
	picker:Hide()
	local bg = picker:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.04, 0.04, 0.05, 0.97)
	local function Edge(a, b, w, h)
		local t = picker:CreateTexture(nil, "BORDER")
		t:SetColorTexture(0.35, 0.35, 0.39, 1)
		t:SetPoint(a) t:SetPoint(b)
		if w then t:SetWidth(w) else t:SetHeight(h) end
	end
	Edge("TOPLEFT", "TOPRIGHT", nil, 1)
	Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
	Edge("TOPLEFT", "BOTTOMLEFT", 1)
	Edge("TOPRIGHT", "BOTTOMRIGHT", 1)
	picker.hover = picker:CreateTexture(nil, "BACKGROUND", nil, 1)
	picker.hover:SetColorTexture(1, 1, 1, 0.08)
	picker.hover:SetHeight(34)
	picker.hover:Hide()
	picker.rows = {}
	-- A click anywhere else on the board closes it.
	picker.catcher = CreateFrame("Button", nil, board)
	picker.catcher:SetAllPoints(board)
	picker.catcher:SetFrameStrata("DIALOG")
	picker.catcher:SetFrameLevel(10)
	picker.catcher:Hide()
	picker.catcher:SetScript("OnClick", Guard(function() Books.ClosePicker(true) end))
	local y = 0
	for ti, tier in ipairs(Data().tiers) do
		if ti > 1 then
			local sep = picker:CreateTexture(nil, "ARTWORK")
			sep:SetColorTexture(0.17, 0.17, 0.2, 1)
			sep:SetHeight(1)
			sep:SetPoint("TOPLEFT", 8, -(y + 3))
			sep:SetPoint("TOPRIGHT", -8, -(y + 3))
			y = y + 7
		end
		local head = CreateFrame("Frame", nil, picker)
		head:SetSize(316, 22)
		head:SetPoint("TOPLEFT", 0, -y)
		head.books = Font(head, "GameFontNormalSmall2")
		head.books:SetPoint("TOPLEFT", 10, -6)
		head.books:SetText(("%d books"):format(tier.books))
		head.claim = Font(head, "GameFontHighlightSmall", LINE)
		head.claim:SetPoint("TOPRIGHT", -10, -7)
		head.tier = tier
		picker.rows[#picker.rows + 1] = head
		y = y + 22
		for _, id in ipairs(tier.rewards) do
			local row = CreateFrame("Button", nil, picker)
			row:SetSize(316, 34)
			row:SetPoint("TOPLEFT", 0, -y)
			row.y = y
			row.itemID = id
			row.check = row:CreateTexture(nil, "ARTWORK")
			row.check:SetSize(14, 14)
			row.check:SetPoint("TOPLEFT", 8, -10)
			Look(row.check, CHECK_ATLAS, CHECK_FILE)
			row.icon = row:CreateTexture(nil, "ARTWORK")
			row.icon:SetSize(28, 28)
			row.icon:SetPoint("TOPLEFT", 28, -3)
			row.name = Font(row, "GameFontHighlight")
			row.name:SetPoint("TOPLEFT", 64, -4)
			row.name:SetWidth(170)
			row.name:SetJustifyH("LEFT")
			row.name:SetWordWrap(false)
			row.line = Font(row, "GameFontHighlightSmall", LINE)
			row.line:SetPoint("TOPLEFT", 64, -19)
			row.line:SetWidth(240)
			row.line:SetJustifyH("LEFT")
			row.line:SetWordWrap(false)
			row.req = Font(row, "GameFontHighlightSmall", RED)
			row.req:SetPoint("TOPRIGHT", -10, -5)
			row:SetScript("OnEnter", function(self)
				Books.HoverPicker(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetItemByID(self.itemID)
				GameTooltip:Show()
			end)
			row:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row:SetScript("OnClick", Guard(function(self) GameTooltip:Hide() SetGoal(self.itemID, true) end))
			picker.rows[#picker.rows + 1] = row
			y = y + 34
		end
	end
	picker.fullHeight = y + 6
	picker:SetHeight(picker.fullHeight)
	return picker
end

local function FillPicker()
	local goal = CharDB().goal
	local level = MyLevel()
	for _, row in ipairs(picker.rows) do
		if row.tier then
			local tier = row.tier
			row.claim:SetText((tier.minLevel or 1) > 1 and ("claim at level %d"):format(tier.minLevel) or "claim at any level")
			if level < (tier.minLevel or 1) then row.claim:SetTextColor(RED[1], RED[2], RED[3]) else row.claim:SetTextColor(LINE[1], LINE[2], LINE[3]) end
		else
			local id = row.itemID
			row.check:SetShown(goal == id)
			row.icon:SetTexture(ItemIcon(id))
			row.name:SetText(ItemName(id))
			row.name:SetTextColor(ItemColor(id))
			row.line:SetText(ItemLine(id))
			local need = ItemMinLevel(id)
			row.req:SetText(need > level and ("Requires level %d"):format(need) or "")
		end
	end
end

-- The hover bar slides from the row it was on to this one (140).
function Books.HoverPicker(row)
	if not picker then return end
	local hover = picker.hover
	local to = row.y
	local from = hover:IsShown() and hover.y or nil
	hover.y = to
	hover:Show()
	local function At(y)
		hover:ClearAllPoints()
		hover:SetPoint("TOPLEFT", 2, -y)
		hover:SetPoint("TOPRIGHT", -2, -y)
	end
	if from and from ~= to then
		Animate(hover, "slide", 0.14, 0, function(p) At(from + (to - from) * p) end, nil, nil, true)
	else
		At(to)
		hover:SetAlpha(1)
		if not from then Animate(hover, "fade", 0.12, 0, function(p) hover:SetAlpha(p) end, nil, nil, true) end
	end
end

local fromHook = false -- the goal list was opened by the hook's button: the help tips follow the pick

function OpenPicker(clicked, hook)
	if not (board and board:IsShown()) then return end
	if not picker then BuildPicker() end
	if picker:IsShown() and picker.open then Books.ClosePicker(true) return end
	fromHook = hook and true or false
	FillPicker()
	picker.open = true
	picker.catcher:Show()
	picker:Show()
	picker.hover:Hide()
	local goal = CharDB().goal
	for _, row in ipairs(picker.rows) do
		if row.itemID and row.itemID == goal then Books.HoverPicker(row) end
	end
	local full = picker.fullHeight
	Animate(picker, "unfold", 0.2, 0, function(p)
		picker:SetHeight(math.max(0.1, full * p))
		picker:SetAlpha(0.6 + 0.4 * p)
	end, nil, nil, clicked)
	for i, row in ipairs(picker.rows) do
		row:SetAlpha(1)
		if i <= 8 then Animate(row, "fade", 0.16, 0.06 + (i - 1) * 0.04, function(p) row:SetAlpha(p) end, nil, nil, clicked) end
	end
end

function Books.ClosePicker(clicked, done)
	fromHook = false -- closed without a pick: no tips later (SetGoal read it first)
	if not (picker and picker.open) then
		if done then done() end
		return
	end
	picker.open = false
	picker.catcher:Hide()
	local start = picker:GetHeight()
	Animate(picker, "unfold", 0.14, 0, function(p)
		picker:SetHeight(math.max(0.1, (tonumber(start) or picker.fullHeight) * (1 - p)))
		picker:SetAlpha(1 - p)
	end, function()
		picker:Hide()
		picker:SetHeight(picker.fullHeight)
		picker:SetAlpha(1)
		if done then done() end
	end, Hook.EaseIn, clicked)
end

-- The route tab's rows: the hand-in now, each trip of the books on your way (the next one marked, a trip with every
-- book handed in folded), a stop where a tier is reached.
local expandedLegs = {}
local function RouteRows()
	local rows = {}
	local main = MainList()
	local _, carried = Counts()
	local who = Data().turnIn[Side()]
	if carried > 0 then rows[#rows + 1] = { kind = "handin", count = carried, who = who } end
	local onWay = {}
	for _, book in ipairs(main) do onWay[book] = true end
	local groups, order = {}, {}
	local p = P.Plan()
	if p then
		-- The plan from where you are (0.77.2): the books already found or handed in under their zone first, then the
		-- stops in the plan's order, one trip per run of stops in the same zone ("about 12 min" to its first stop).
		local function Trip(book, from)
			local last = order[#order]
			if last and last.name == book.zone and (from == nil) == (last.planned == nil) then return last end
			local trip = { name = book.zone, from = from, books = {}, planned = from and true or nil }
			order[#order + 1] = trip
			return trip
		end
		local planned = {}
		for _, book in ipairs(p.order) do planned[book] = true end
		for _, book in ipairs(main) do
			if not planned[book] and onWay[book] then table.insert(Trip(book, nil).books, book) onWay[book] = nil end
		end
		for _, book in ipairs(p.order) do
			local info = p.info[book]
			local trip = Trip(book, ("about %d min"):format(math.max(1, math.floor((info and info.seconds or 0) / 60 + 0.5))))
			table.insert(trip.books, book)
			onWay[book] = nil
		end
	end
	for _, leg in ipairs(p and {} or Legs()) do
		for _, book in ipairs(leg.books) do
			if onWay[book] then
				local key = leg.name .. (leg.from or "")
				if not groups[key] then groups[key] = { name = leg.name, from = leg.from, books = {} } order[#order + 1] = groups[key] end
				table.insert(groups[key].books, book)
				onWay[book] = nil
			end
		end
	end
	local rest = {}
	for _, book in ipairs(main) do if onWay[book] then rest[#rest + 1] = book end end
	if #rest > 0 then order[#order + 1] = { name = "Elsewhere", books = rest } end
	local tiers = {}
	for _, tier in ipairs(Data().tiers) do if tier.books <= GoalBooks() then tiers[tier.books] = tier end end
	local count, nextMarked = 0, false
	for _, group in ipairs(order) do
		local done, open = 0, 0
		for _, book in ipairs(group.books) do
			local state = State(book)
			if state == "done" then done = done + 1 elseif state == "todo" then open = open + 1 end
		end
		local isNext = not nextMarked and open > 0
		if isNext then nextMarked = true end
		local key = group.name .. (group.from or "")
		local folded = done == #group.books and not expandedLegs[key]
		rows[#rows + 1] = { kind = "leg", name = group.name, from = group.from, done = done, total = #group.books, next = isNext, folded = folded, key = key, books = group.books }
		for _, book in ipairs(group.books) do
			if not folded then rows[#rows + 1] = { kind = "book", book = book, state = State(book) } end
			count = count + 1
			local tier = tiers[count]
			if tier then
				local word = WORD[EquipLoc(tier.rewards[1]) or ""] or "reward"
				rows[#rows + 1] = { kind = "stop", tier = tier, word = word, who = who, reached = Counts() >= tier.books }
			end
		end
	end
	return rows
end

local function BuildRoute(content)
	local route = CreateFrame("Frame", nil, content)
	route:SetPoint("TOPLEFT", 8, -124)
	route:SetPoint("BOTTOMRIGHT", -8, 36)
	route:SetClipsChildren(true)
	local scroll = CreateFrame("ScrollFrame", nil, route)
	scroll:SetPoint("TOPLEFT")
	scroll:SetPoint("BOTTOMRIGHT", -14, 0)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(602, 1)
	scroll:SetScrollChild(child)
	scroll:EnableMouseWheel(true)
	local okBar, bar = pcall(CreateFrame, "EventFrame", nil, route, "MinimalScrollBar")
	if okBar and bar and ScrollUtil and ScrollUtil.InitScrollFrameWithScrollBar then
		bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
		bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
		ScrollUtil.InitScrollFrameWithScrollBar(scroll, bar)
		if scroll.SetPanExtent then scroll:SetPanExtent(3 * 20) end
	else
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = tonumber(self:GetVerticalScrollRange()) or 0
			self:SetVerticalScroll(math.max(0, math.min(range, (tonumber(self:GetVerticalScroll()) or 0) - delta * 60)))
		end)
	end
	route.scroll, route.child = scroll, child
	route.pool = { leg = {}, book = {}, stop = {}, handin = {} }
	route:Hide()
	return route
end

local function RouteRow(route, kind, index)
	local list = route.pool[kind]
	local row = list[index]
	if row then return row end
	local child = route.child
	row = CreateFrame("Button", nil, child)
	row:SetWidth(602)
	if kind == "leg" then
		row:SetHeight(24)
		row.glow = row:CreateTexture(nil, "BACKGROUND", nil, -1)
		row.glow:SetPoint("TOPLEFT", -4, 12)
		row.glow:SetPoint("BOTTOMRIGHT", 4, -12)
		if not Look(row.glow, GUIDE_GLOW_ATLAS, GUIDE_GLOW_FILE) then row.glow:SetColorTexture(1, 0.82, 0, 0.15) end
		row.glow:SetBlendMode("ADD")
		row.glow:SetAlpha(0.8)
		row.bg = row:CreateTexture(nil, "BACKGROUND")
		row.bg:SetAllPoints()
		row.bg:SetColorTexture(1, 1, 1, 1)
		if row.bg.SetGradient and CreateColor then row.bg:SetGradient("HORIZONTAL", CreateColor(0.23, 0.17, 0.08, 1), CreateColor(0.1, 0.07, 0.04, 1)) end
		row.edge = row:CreateTexture(nil, "BORDER")
		row.edge:SetPoint("BOTTOMLEFT")
		row.edge:SetPoint("BOTTOMRIGHT")
		row.edge:SetHeight(1)
		row.edge:SetColorTexture(1, 0.82, 0, 0.18)
		row.name = Font(row, "GameFontNormal")
		row.name:SetPoint("LEFT", 8, 0)
		row.from = Font(row, "GameFontHighlightSmall", LINE)
		row.from:SetPoint("LEFT", row.name, "RIGHT", 6, -1)
		row.count = Font(row, "GameFontHighlightSmall2")
		row.count:SetPoint("RIGHT", -10, 0)
		row.guide = PanelButton(row, "Guide me", 88)
		row.guide:SetPoint("RIGHT", -46, 0)
		row.guide:SetScript("OnClick", Guard(function(self)
			local leg = self:GetParent().row
			for _, book in ipairs(leg and leg.books or {}) do
				if State(book) == "todo" then picked = book GuideTo(Place(book)) Refresh(true, true) return end
			end
		end))
		row:SetScript("OnClick", Guard(function(self)
			local leg = self.row
			if not leg or leg.done ~= leg.total then return end
			expandedLegs[leg.key] = not expandedLegs[leg.key] or nil
			DrawBoard()
		end))
	elseif kind == "book" then
		row:SetHeight(20)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row.hover = row:CreateTexture(nil, "HIGHLIGHT")
		row.hover:SetAllPoints()
		row.hover:SetColorTexture(1, 1, 1, 0.06)
		row.mark = row:CreateTexture(nil, "ARTWORK")
		row.dot = row:CreateTexture(nil, "ARTWORK")
		row.dot:SetSize(6, 6)
		row.dot:SetPoint("LEFT", 18, 0)
		row.dot:SetColorTexture(0.4, 0.4, 0.4, 1)
		row.name = Font(row, "GameFontNormal")
		row.name:SetPoint("LEFT", 34, 0)
		row.level = Font(row, "GameFontHighlightSmall2")
		row.level:SetPoint("RIGHT", -12, 0)
		row:SetScript("OnEnter", function(self) if self.book then BookTooltip(self, self.book) end end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", Guard(function(self, button)
			local book = self.book
			if not book then return end
			if IsModifiedClick and IsModifiedClick("CHATLINK") then LinkBook(book) return end
			if button == "RightButton" then BookMenu(self, book) return end
			local state = State(book)
			if state == "todo" then picked = book GuideTo(Place(book)) Refresh(true, true)
			elseif state == "bags" then GuideTo(TurnInPlace(Taker(book))) end
		end))
	else
		row:SetHeight(24)
		row.mark = row:CreateTexture(nil, "ARTWORK")
		row.mark:SetSize(18, 18)
		row.mark:SetPoint("LEFT", 10, 0)
		Look(row.mark, TURNIN_ATLAS, TURNIN_FILE)
		row.name = Font(row, "GameFontNormal", YELLOW)
		row.name:SetPoint("LEFT", 34, 0)
		row.sub = Font(row, "GameFontHighlightSmall", LINE)
		row.sub:SetPoint("LEFT", row.name, "RIGHT", 6, -1)
		row:SetScript("OnClick", Guard(function(self) if self.who then GuideTo(TurnInPlace(self.who)) end end))
	end
	list[index] = row
	return row
end

local function DrawRoute()
	local route = board.route
	local used = { leg = 0, book = 0, stop = 0, handin = 0 }
	local y = 0
	for _, info in ipairs(RouteRows()) do
		local kind = info.kind
		used[kind] = used[kind] + 1
		local row = RouteRow(route, kind, used[kind])
		row.row = info
		row:ClearAllPoints()
		if info.kind == "leg" then
			y = y + 2
			row.name:SetText(info.name)
			row.from:SetText(info.from or "")
			row.count:SetText(("%d/%d"):format(info.done, info.total))
			row.glow:SetShown(info.next)
			row.guide:SetShown(info.next)
			row:SetPoint("TOPLEFT", 0, -y)
			y = y + 24
		elseif info.kind == "book" then
			local book, state = info.book, info.state
			row.book = book
			row.name:SetText(book.name)
			if state == "done" then row.name:SetTextColor(GREY[1], GREY[2], GREY[3])
			elseif state == "bags" then row.name:SetTextColor(1, 1, 1)
			else row.name:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) end
			row.mark:ClearAllPoints()
			row.mark:SetShown(state ~= "todo")
			row.dot:SetShown(state == "todo")
			if state == "done" then
				Look(row.mark, TICK_ATLAS, TICK_FILE)
				row.mark:SetSize(15, 12)
				row.mark:SetPoint("LEFT", 14, 0)
			elseif state == "bags" then
				Look(row.mark, TURNIN_ATLAS, TURNIN_FILE)
				row.mark:SetSize(18, 18)
				row.mark:SetPoint("LEFT", 12, 0)
			end
			local level = LevelText(book)
			row.level:SetText((state == "done" or not level) and "" or ("mobs " .. level))
			row:SetPoint("TOPLEFT", 0, -y)
			y = y + 20
		elseif info.kind == "stop" then
			row.who = info.who
			row.name:SetText(("Book %d: hand in, choose your %s"):format(info.tier.books, info.word))
			row.sub:SetText(info.who.name .. ", " .. (Side() == "H" and "Undercity" or "Stormwind") .. ((info.tier.minLevel or 1) > 1 and (" · level " .. info.tier.minLevel) or ""))
			row:SetAlpha(info.reached and 0.6 or 1)
			row:SetPoint("TOPLEFT", 0, -(y + 2))
			y = y + 28
		else
			row.who = info.who
			row.name:SetText(("Hand in %d book%s now"):format(info.count, info.count == 1 and "" or "s"))
			row.sub:SetText(info.who.name .. ", " .. City())
			row:SetAlpha(1)
			row:SetPoint("TOPLEFT", 0, -(y + 2))
			y = y + 28
		end
		row:Show()
	end
	for kind, list in pairs(route.pool) do
		for index, row in ipairs(list) do if index > used[kind] then row:Hide() end end
	end
	route.child:SetHeight(math.max(1, y + 4))
end

local function BuildBoard()
	local okFrame, frame = pcall(CreateFrame, "Frame", "SpookieUILibraryBooks", UIParent, "PortraitFrameTemplate")
	if not okFrame then frame = CreateFrame("Frame", "SpookieUILibraryBooks", UIParent, "BackdropTemplate") end
	board = frame
	frame:SetSize(BOARD_W, BOARD_H)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:Hide()
	frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		DB().booksBoardPoint = { point, relPoint, math.floor((tonumber(x) or 0) + 0.5), math.floor((tonumber(y) or 0) + 0.5) }
	end)
	if frame.SetTitle then frame:SetTitle("Library Books") end
	-- Its X hides it itself: Blizzard's UIPanelCloseButton_OnClick goes through HideUIPanel, which does nothing in combat
	-- (CheckProtectedFunctionsAllowed), and the board has no secure parts to protect.
	if frame.CloseButton then frame.CloseButton:SetScript("OnClick", Guard(function() frame:Hide() end)) end
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset(BOOK_FILE) end
	tinsert(UISpecialFrames, "SpookieUILibraryBooks") -- Esc closes it
	-- 0.97.8: a panel beside Blizzard's (UI/PanelSlots.lua) until it is dragged; the Sleeping Bag's Rest in it button
	-- (placed by the card's screen rectangle) follows a move.
	ns.PanelSlots.Add(frame, {
		key = "libraryBooks",
		managed = function() local point = DB().booksBoardPoint return not (type(point) == "table" and point[1]) end,
		forget = function() DB().booksBoardPoint = false end,
		moved = function() if ns.SleepingBag and ns.SleepingBag.PlaceRest then ns.SleepingBag.PlaceRest() end end,
	})
	local content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", 4, -22)
	content:SetPoint("BOTTOMRIGHT", -4, 4)
	frame.content = content
	local tile = content:CreateTexture(nil, "BACKGROUND")
	tile:SetAllPoints()
	if Hook.HasAtlas(TILE_ATLAS) then
		tile:SetAtlas(TILE_ATLAS, false)
		tile:SetHorizTile(true)
		tile:SetVertTile(true)
		tile:SetAlpha(0.9)
	else
		tile:SetColorTexture(0.06, 0.05, 0.04, 1)
	end
	-- The header band.
	local head = content:CreateTexture(nil, "BACKGROUND", nil, 1)
	head:SetPoint("TOPLEFT")
	head:SetPoint("TOPRIGHT")
	head:SetHeight(86)
	head:SetColorTexture(1, 1, 1, 1)
	if head.SetGradient and CreateColor then head:SetGradient("VERTICAL", CreateColor(0.067, 0.059, 0.047, 1), CreateColor(0.11, 0.098, 0.078, 1)) end
	local headEdge = content:CreateTexture(nil, "BORDER")
	headEdge:SetPoint("TOPLEFT", 0, -86)
	headEdge:SetPoint("TOPRIGHT", 0, -86)
	headEdge:SetHeight(1)
	headEdge:SetColorTexture(1, 0.82, 0, 0.12)
	frame.goal = BuildGoal(content)
	frame.track = BuildTrack(content)
	-- The next-step line.
	local stepLine = CreateFrame("Frame", nil, content)
	stepLine:SetPoint("TOPLEFT", 8, -90)
	stepLine:SetPoint("TOPRIGHT", -8, -90)
	stepLine:SetHeight(28)
	local band = stepLine:CreateTexture(nil, "BACKGROUND")
	band:SetAllPoints()
	band:SetColorTexture(1, 1, 1, 1)
	if band.SetGradient and CreateColor then band:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.10), CreateColor(1, 0.82, 0, 0)) end
	stepLine:SetClipsChildren(true)
	stepLine.lines = { NewLine(stepLine), NewLine(stepLine) }
	stepLine.lines[2]:Hide()
	stepLine.current = 1
	frame.stepLine = stepLine
	-- Tools: search, the Show filter, the hint.
	local tools = CreateFrame("Frame", nil, content)
	tools:SetPoint("TOPLEFT", 12, -124)
	tools:SetPoint("TOPRIGHT", -12, -124)
	tools:SetHeight(22)
	local okSearch, search = pcall(CreateFrame, "EditBox", nil, tools, "SearchBoxTemplate")
	if not okSearch then search = CreateFrame("EditBox", nil, tools, "InputBoxTemplate") end
	search:SetSize(164, 20)
	search:SetPoint("TOPLEFT", 6, 0)
	search:SetAutoFocus(false)
	if search.Instructions then search.Instructions:SetText("Search") end
	search:HookScript("OnTextChanged", Guard(function(self)
		local text = self:GetText() or ""
		if text == (frame.query or "") then return end
		frame.query = text
		frame.page = 1
		DrawBoard()
	end))
	search:HookScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
	frame.search = search
	local showLabel = Font(tools, "GameFontNormalSmall2")
	showLabel:SetText("Show")
	local function SetFilter(key)
		frame.filter = key
		frame.page = 1
		DrawBoard()
	end
	local function IsFilter(key) return (frame.filter or "goal") == key end
	-- A panel button with our menu under it (Blizzard's DropdownButton opens its menu system, which crashes the client
	-- from addon code: UI/ContextMenu.lua). DrawBoard writes the chosen filter on it.
	local dropdown = PanelButton(tools, "For my goal", 160)
	dropdown:SetPoint("TOPLEFT", 262, 0)
	dropdown:SetScript("OnClick", Guard(function(self)
		ns.DropdownMenu(self, function(_, root)
			for _, f in ipairs(FILTERS) do root:CreateRadio(f[2], IsFilter, SetFilter, f[1]) end
		end)
	end))
	filterButton = dropdown
	showLabel:SetPoint("RIGHT", dropdown, "LEFT", -8, 0)
	frame.dropdown = dropdown
	local hint = Font(tools, "GameFontHighlightSmall", LINE)
	hint:SetPoint("TOPRIGHT", 0, -5)
	hint:SetText("Click: guide me · Right-click: more")
	frame.tools = tools
	-- The grid, its guide glow (under the slots), its headers and its empty state.
	local grid = CreateFrame("Frame", nil, content)
	grid:SetPoint("TOPLEFT", 12, -154)
	grid:SetSize(GRID_W, GRID_H)
	grid:SetClipsChildren(true)
	grid.slots, grid.heads = {}, {}
	local marker = CreateFrame("Frame", nil, grid)
	marker:SetSize(208, 50)
	marker.glow = marker:CreateTexture(nil, "BACKGROUND")
	marker.glow:SetAllPoints()
	if not Look(marker.glow, GUIDE_GLOW_ATLAS, GUIDE_GLOW_FILE) then marker.glow:SetColorTexture(1, 0.82, 0, 0.15) end
	marker.glow:SetBlendMode("ADD")
	marker.pin = marker:CreateTexture(nil, "ARTWORK")
	marker.pin:SetSize(16, 16)
	marker.pin:SetPoint("TOPLEFT", 186, -31)
	Look(marker.pin, PIN_ATLAS, PIN_FILE)
	marker:Hide()
	grid.marker = marker
	local empty = CreateFrame("Frame", nil, grid)
	empty:SetPoint("TOPLEFT", 0, -96)
	empty:SetPoint("TOPRIGHT", 0, -96)
	empty:SetHeight(100)
	empty.a = Font(empty, "GameFontNormalMed2")
	empty.a:SetPoint("TOP")
	empty.b = Font(empty, "GameFontHighlightSmall2", LINE)
	empty.b:SetPoint("TOP", empty.a, "BOTTOM", 0, -8)
	empty.b:SetWidth(560)
	empty.button = PanelButton(empty, "Guide me", 104)
	empty.button:SetPoint("TOP", empty.b, "BOTTOM", 0, -12)
	empty.button:SetScript("OnClick", Guard(function(self) if self.book then picked = self.book GuideTo(Place(self.book)) Refresh(true, true) end end))
	empty:Hide()
	grid.empty = empty
	frame.grid = grid
	frame.route = BuildRoute(content)
	-- The foot: the tracker check box, the pager.
	local check = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
	check:SetSize(24, 24) -- Blizzard's own small size for this template (Calendar, Channels)
	check:SetPoint("BOTTOMLEFT", 10, 7)
	local label = check.Text or Font(check, "GameFontNormalSmall2")
	if label.SetFontObject then label:SetFontObject("GameFontNormalSmall2") end
	label:ClearAllPoints()
	label:SetPoint("LEFT", check, "RIGHT", 4, 0)
	label:SetText("Show the tracker")
	check:SetScript("OnClick", Guard(function(self)
		Sound(self:GetChecked() and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
		Books.trackerArrives = self:GetChecked() and true or false
		-- Ticked: the tracker as it was chosen on Map and arrow, else Next; unticked: off.
		ns.SetOption("navigation", "booksTracker", self:GetChecked() and (TrackerMode() ~= "off" and TrackerMode() or "next") or "off")
	end))
	frame.trackCheck = check
	local pager = CreateFrame("Frame", nil, content)
	pager:SetSize(200, 26)
	pager:SetPoint("BOTTOMRIGHT", -12, 6)
	local function PageButton(kind)
		local button = CreateFrame("Button", nil, pager)
		button:SetSize(26, 26)
		button:SetNormalTexture(PAGE_FILES[kind] .. "Up")
		button:SetPushedTexture(PAGE_FILES[kind] .. "Down")
		button:SetDisabledTexture(PAGE_FILES[kind] .. "Disabled")
		button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
		button:SetScript("OnClick", Guard(function()
			Sound("IG_ABILITY_PAGE_TURN")
			frame.page = (frame.page or 1) + (kind == "next" and 1 or -1)
			DrawBoard()
		end))
		return button
	end
	pager.next = PageButton("next")
	pager.next:SetPoint("RIGHT")
	pager.prev = PageButton("prev")
	pager.prev:SetPoint("RIGHT", pager.next, "LEFT", -4, 0)
	pager.text = Font(pager, "GameFontHighlightSmall2")
	pager.text:SetPoint("RIGHT", pager.prev, "LEFT", -8, 0)
	grid:EnableMouseWheel(true)
	grid:SetScript("OnMouseWheel", Guard(function(_, delta)
		local before = frame.page or 1
		frame.page = before - delta
		DrawBoard()
	end))
	frame.pager = pager
	-- Tabs at the foot (Blizzard's PanelTabButtonTemplate on our own frame). The third, Sleeping Bag (wave 10), is drawn
	-- by Modules/Guide/SleepingBag.lua inside this board (ShowTabs / DrawBoard hand it over).
	frame.tabButtons = {}
	for i, label2 in ipairs({ "Books", "Route", "Sleeping Bag" }) do
		local tab = CreateFrame("Button", "SpookieUILibraryBooksTab" .. i, frame, "PanelTabButtonTemplate")
		tab:SetID(i)
		tab:SetText(label2)
		if i == 1 then tab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 11, 2) end
		tab:SetScript("OnClick", Guard(function(self)
			Sound("IG_CHARACTER_INFO_TAB")
			frame.tab = ({ "books", "route", "bag" })[self:GetID()] or "books"
			ShowTabs()
			DrawBoard()
		end))
		frame.tabButtons[i] = tab
		if PanelTemplates_TabResize then PanelTemplates_TabResize(tab, 0, nil, 70) end
	end
	frame.tabButtons[2]:SetPoint("TOPLEFT", frame.tabButtons[1], "TOPRIGHT", 3, 0)
	frame.tabButtons[3]:SetPoint("TOPLEFT", frame.tabButtons[2], "TOPRIGHT", 3, 0)
	frame.numTabs = 3
	frame.Tabs = frame.tabButtons
	-- The "i": the introduction again.
	frame.help = Hook.HelpButton(frame, "libraryBooks", function() return Books.HookDef() end)
	frame.help:SetPoint("TOPLEFT", frame, "TOPLEFT", 39, 20)
	frame.filter, frame.page, frame.tab, frame.query = "goal", 1, "books", ""
	-- Levels (2026-10-07 self-test: books #16-18 sat at level 6 under PortraitFrameTemplate's NineSlice at 500, whose
	-- bottom edge spans the corners' height): the border goes just above the content's own painting and under the
	-- grid; the grid and its slots above it, all counted from the content's level now (rulebook: frame levels, never
	-- trust a level set once). The introduction plate (owner + 40) stays over all of it.
	-- The portrait stays under the border as in Blizzard's own order (PortraitContainer 400 < NineSlice 500): the
	-- metal corner's ring frames the round portrait. With the border lowered alone, the portrait sat over the ring and
	-- the icon's square edge showed inside a thin line (report 2026-10-11, WoWScrnShot_101126_040213).
	function frame.Layer()
		local base = content:GetFrameLevel()
		local pc = frame.PortraitContainer
		if type(pc) == "table" and pc.SetFrameLevel then pc:SetFrameLevel(base + 1) end
		if type(frame.NineSlice) == "table" and frame.NineSlice.SetFrameLevel then frame.NineSlice:SetFrameLevel(base + 2) end
		-- Every part of the content above the border too (the goal, the tools, the route, the foot), not level with it.
		local parts = { content:GetChildren() }
		for _, part in ipairs({ frame.goal, frame.track, frame.tools, frame.route, frame.pager, frame.trackCheck }) do parts[#parts + 1] = part end
		for _, part in ipairs(parts) do
			if type(part) == "table" and part.GetFrameLevel and part.SetFrameLevel and part ~= grid and part:GetFrameLevel() < base + 3 then
				part:SetFrameLevel(base + 3)
			end
		end
		grid:SetFrameLevel(base + 3)
		grid.marker:SetFrameLevel(base + 4)
		for _, slot in pairs(grid.slots) do slot:SetFrameLevel(base + 6) end
	end
	frame.Layer()
	frame:HookScript("OnShow", Guard(function(self)
		self.Layer()
		local db = DB()
		db.booksOpened = true
		Books.CloseWorldTip()
		shownStates = nil
		DrawBoard()
		-- The books' introduction belongs to the books: not over the Sleeping Bag tab (opened directly by /books bag).
		if self.tab ~= "bag" then Hook.Show(self, Books.HookDef()) end
	end))
	frame:HookScript("OnHide", Guard(function()
		Books.ClosePicker(true)
	end))
	-- After the board's own OnShow (which draws), so a show only counts items still missing after that draw.
	itemWatch:Attach(frame)
	return frame
end

function ShowTabs()
	-- 0.89.4 (Task 20): only the tabs whose feature is on (Books and Route: Library Books; Sleeping Bag: its guide), the
	-- board moved to the first of them when its tab went off (Modules/Guide/SleepingBag.lua Bag.FitTabs).
	if ns.SleepingBag and ns.SleepingBag.FitTabs then ns.SleepingBag.FitTabs(board) end
	local tab = board.tab or "books"
	local books, bag = tab == "books", tab == "bag"
	board.tools:SetShown(books)
	board.grid:SetShown(books)
	board.pager:SetShown(books)
	board.route:SetShown(tab == "route")
	-- The Sleeping Bag tab has its own banner, list, card and foot (Modules/Guide/SleepingBag.lua); the title stays
	-- "Library Books" on every tab (docs/mockups/sleeping-bag-v2.html: the banner names the bag).
	for _, part in ipairs({ board.goal, board.track, board.stepLine, board.trackCheck }) do part:SetShown(not bag) end
	if bag and picker and picker.open then Books.ClosePicker(true) end
	if ns.SleepingBag and ns.SleepingBag.SetShown then ns.SleepingBag.SetShown(board, bag) end
	if board.SetTitle then board:SetTitle("Library Books") end
	if PanelTemplates_SetTab then PanelTemplates_SetTab(board, bag and 3 or books and 1 or 2) end
end

local function PlaceBoard()
	if ns.PanelSlots.Place(board) then return end -- in its panel slot (never dragged)
	local point = DB().booksBoardPoint
	board:ClearAllPoints()
	if type(point) == "table" and point[1] then
		board:SetPoint(point[1], UIParent, point[2], point[3], point[4])
	else
		board:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116) -- where Blizzard's left-hand panels open
	end
end

--------------------------------------------------------------------------------
-- Drawing the board (opts: animate = a change happened, clicked = the player did it, flip = the grid re-lays out)
--------------------------------------------------------------------------------

local function DrawGoal(opts)
	local goal = board.goal
	local id = CharDB().goal
	local tier = GoalTier()
	if tier then
		goal.icon:SetTexture(ItemIcon(id))
		goal.icon:Show()
		goal.empty:Hide()
		if not Look(goal.border, GOLD_BORDER_ATLAS, ICON_FRAME_FILE) then goal.border:Hide() else goal.border:Show() end
		goal.name:SetText(ItemName(id))
		goal.name:SetTextColor(ItemColor(id))
		-- 0.77.2: the level is the reward's only ("Goal · reward at level 30"); the books line says which sets make up the
		-- count for this faction ("21 + 4 of the 45 set"), no red.
		local need = tier.minLevel or 1
		goal.label:SetText(need > 1 and ("Goal · reward at level %d"):format(need) or "Goal")
		goal.sub:SetText(Books.SetsText(tier.books))
		goal.change:SetText("Change goal")
	else
		goal.label:SetText("Goal")
		goal.icon:Hide()
		goal.border:Hide()
		goal.empty:Show()
		goal.name:SetText("No goal yet")
		goal.name:SetTextColor(GREY[1], GREY[2], GREY[3])
		goal.sub:SetText(C_LINE .. "Any tier reward|r")
		goal.change:SetText("Choose a goal")
	end
	if opts.goalChanged then
		local icon, name = goal.iconBox, goal.name
		Animate(icon, "swap", 0.2, 0, function(p) icon:SetAlpha(p) icon:SetScale(0.95 + 0.05 * p) end, nil, nil, opts.clicked)
		Animate(name, "swap", 0.2, 0, function(p) name:SetAlpha(p) end, nil, nil, opts.clicked)
	end
end

local function DrawTrack(opts)
	local track = board.track
	local handed, carried, _, _, banked = Counts()
	local n = GoalBooks()
	track.count:SetText(("%d of %d handed in"):format(handed, n))
	track.bags:SetText(carried > 0 and (banked > 0 and "%d in your bags or bank" or "%d in your bags"):format(carried) or "")
	local togo = math.max(0, n - handed)
	track.togo:SetText(togo > 0 and ("%d to go"):format(togo) or "Done")
	local bar = track.bar
	local width = TRACK_W - 2
	local fillTo = math.max(0.1, width * math.min(1, handed / n))
	local ghostTo = math.max(0.1, width * math.min(1, (handed + carried) / n))
	local fillFrom, ghostFrom = bar.fillW or fillTo, bar.ghostW or ghostTo
	bar.fillW, bar.ghostW = fillTo, ghostTo
	bar.spark:ClearAllPoints()
	if opts.animate and fillFrom ~= fillTo then
		local spark = opts.goalChanged ~= true and fillTo > fillFrom
		Animate(bar, "fill", 0.28, 0, function(p)
			local w = fillFrom + (fillTo - fillFrom) * p
			bar.fill:SetWidth(w)
			if spark then
				bar.spark:ClearAllPoints()
				bar.spark:SetPoint("CENTER", bar, "LEFT", w + 1, 0)
				bar.spark:SetAlpha(p < 0.8 and 1 or (1 - p) / 0.2)
			end
		end, function() bar.spark:SetAlpha(0) end, nil, opts.clicked)
	else
		bar.fill:SetWidth(fillTo)
		bar.spark:SetAlpha(0)
	end
	if opts.animate and ghostFrom ~= ghostTo then
		Animate(bar.ghost, "grow", 0.28, 0, function(p) bar.ghost:SetWidth(ghostFrom + (ghostTo - ghostFrom) * p) end, nil, nil, opts.clicked)
	else
		bar.ghost:SetWidth(ghostTo)
	end
	-- The tiers up to the goal: a node each, the goal's tier showing the goal alone.
	local goal = CharDB().goal
	local used = 0
	for _, tier in ipairs(Data().tiers) do
		if tier.books <= n then
			used = used + 1
			local node = track.nodes[used] or NewNode(track)
			track.nodes[used] = node
			local x = math.floor(TRACK_W * tier.books / n + 0.5)
			local was = node:IsShown() and node.books == tier.books and node.x or nil
			local wasShown = node:IsShown() and node.books ~= nil
			node.books, node.x = tier.books, x
			local reached = handed >= tier.books
			node.num:SetText((reached and (Hook.Markup(TICK_ATLAS, TICK_FILE, 11, 9) .. " ") or "") .. tier.books)
			if reached then node.num:SetTextColor(GREEN[1], GREEN[2], GREEN[3]) else node.num:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) end
			node.num:ClearAllPoints()
			node.num:SetPoint(tier.books == n and "TOPRIGHT" or "TOP", node, "TOPLEFT", tier.books == n and 6 or 0, -68)
			local show = {}
			local inTier = false
			for _, id in ipairs(tier.rewards) do if id == goal then inTier = true end end
			if inTier then show = { goal } else show = tier.rewards end
			local iconsWidth = #show * 23 - 3
			local ix = math.min(math.max(-iconsWidth / 2, -x), TRACK_W - x - iconsWidth + 4)
			for i, id in ipairs(show) do
				local icon = NodeIcon(node, i)
				icon.itemID = id
				icon.art:SetTexture(ItemIcon(id))
				icon:ClearAllPoints()
				icon:SetPoint("TOPLEFT", node, "TOPLEFT", ix + (i - 1) * 23, -24)
				local isGoal = id == goal
				if isGoal and Look(icon.border, GOLD_BORDER_ATLAS, ICON_FRAME_FILE) then icon.border:Show() else icon.border:Hide() end
				icon.glow:SetAlpha(0)
				icon:Show()
				if isGoal and opts.goalChanged then
					local glow = icon.glow
					Animate(glow, "pulse", 0.4, 0.2, function(p) glow:SetAlpha(Hook.Pulse(p)) end, function() glow:SetAlpha(0) end, ns.Motion and ns.Motion.EaseOut, opts.clicked)
				end
			end
			for i = #show + 1, #node.icons do node.icons[i]:Hide() end
			node:ClearAllPoints()
			if opts.animate and was and was ~= x then
				Animate(node, "slide", 0.28, 0, function(p)
					node:ClearAllPoints()
					node:SetPoint("TOPLEFT", track, "TOPLEFT", was + (x - was) * p, 0)
				end, nil, nil, opts.clicked)
			else
				node:SetPoint("TOPLEFT", track, "TOPLEFT", x, 0)
			end
			node:SetAlpha(1)
			node:Show()
			if opts.animate and not wasShown then
				Animate(node, "fade", 0.2, 0.08, function(p) node:SetAlpha(p) end, nil, nil, opts.clicked)
			end
		end
	end
	for i = used + 1, #track.nodes do track.nodes[i]:Hide() track.nodes[i].books = nil end
end

local function FillLine(line, step)
	line.step = step
	line.text:SetText(step.text)
	local book = step.kind == "book" or step.kind == "goal" or step.kind == "none"
	line.icon:ClearAllPoints()
	if book then
		Look(line.icon, BOOK_ATLAS, BOOK_FILE)
		line.icon:SetSize(22, 19)
		line.icon:SetPoint("LEFT", 8, 0)
	else
		Look(line.icon, TURNIN_ATLAS, TURNIN_FILE)
		line.icon:SetSize(20, 20)
		line.icon:SetPoint("LEFT", 9, 0)
	end
	line.button:SetShown(step.button ~= nil)
	if step.button then line.button:SetText(step.button) end
	-- (no button: the text has its room - the self-test of 2026-12-18 found "Choose a goal and SpookieUI plans..." cut
	-- 5 short beside the empty button's place)
	line.text:ClearAllPoints()
	line.text:SetPoint("LEFT", 36, 0)
	line.text:SetPoint("RIGHT", step.button and -120 or -10, 0)
end

local function DrawNextLine(opts)
	local stepLine = board.stepLine
	local step = NextStep()
	local current = stepLine.lines[stepLine.current]
	if current.step and current.step.text == step.text then
		FillLine(current, step) -- the same sentence: its action may be a new closure
		return
	end
	if not (opts.animate and current.step) then
		FillLine(current, step)
		current:SetAlpha(1)
		current:ClearAllPoints()
		current:SetAllPoints()
		current:Show()
		return
	end
	-- In place: the old line fades out (120), the new one rises 4 into place (200, +60).
	local old = current
	stepLine.current = stepLine.current == 1 and 2 or 1
	local new = stepLine.lines[stepLine.current]
	FillLine(new, step)
	new:Show()
	Animate(old, "swap", 0.12, 0, function(p) old:SetAlpha(1 - p) end, function() old:Hide() old:SetAlpha(1) end, Hook.EaseIn, opts.clicked)
	Animate(new, "swap", 0.2, 0.06, function(p)
		new:SetAlpha(p)
		new:ClearAllPoints()
		new:SetPoint("TOPLEFT", 0, -4 * (1 - p))
		new:SetPoint("BOTTOMRIGHT", 0, -4 * (1 - p))
	end, nil, nil, opts.clicked)
end

local function SlotFor(book)
	local grid = board.grid
	local slot = grid.slots[book]
	if not slot then
		slot = NewSlot(grid, book)
		slot:SetFrameLevel(grid:GetFrameLevel() + 3)
		grid.slots[book] = slot
	end
	return slot
end

local function DrawGrid(opts)
	local grid = board.grid
	local items = GridItems(board.filter or "goal", board.query)
	local pages = LayoutPages(items)
	local page = math.max(1, math.min(board.page or 1, #pages))
	board.page = page
	board.pages = #pages
	local before = {}
	for book, slot in pairs(grid.slots) do
		if slot:IsShown() and slot.placed then before[book] = { slot.x, slot.y } end
	end
	local states = shownStates or {}
	local shown, headsUsed = {}, 0
	for _, entry in ipairs(pages[page] or {}) do
		local item = entry.item
		if item.head then
			headsUsed = headsUsed + 1
			local head = grid.heads[headsUsed] or Header(grid)
			grid.heads[headsUsed] = head
			head.title:SetText(item.head)
			head.sub:SetText(item.sub or "")
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", 0, -entry.y)
			head:SetAlpha(1)
			head:Show()
		else
			local book = item.book
			local slot = SlotFor(book)
			local state = State(book)
			local fx
			local last = states[book]
			if opts.animate and last and last ~= state then
				if state == "bags" and last == "todo" then fx = "loot" elseif state == "done" then fx = "handin" end
			end
			PaintSlot(slot, state, item, fx)
			slot.x, slot.y, slot.placed = entry.x, entry.y, true
			shown[book] = true
			slot:SetAlpha(1)
			slot:Show()
			local from = before[book]
			if opts.flip and from and (from[1] ~= entry.x or from[2] ~= entry.y) then
				local x0, y0, x1, y1 = from[1], from[2], entry.x, entry.y
				Animate(slot, "flip", 0.2, 0, function(p)
					slot:ClearAllPoints()
					slot:SetPoint("TOPLEFT", grid, "TOPLEFT", x0 + (x1 - x0) * p, -(y0 + (y1 - y0) * p))
				end, nil, nil, opts.clicked)
			else
				if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(slot, "flip") ns.Motion.Stop(slot, "fade") end
				slot:ClearAllPoints()
				slot:SetPoint("TOPLEFT", grid, "TOPLEFT", entry.x, -entry.y)
				if opts.flip and not from then
					Animate(slot, "fade", 0.2, 0.08, function(p) slot:SetAlpha(p) end, nil, nil, opts.clicked)
				end
			end
		end
	end
	for i = headsUsed + 1, #grid.heads do grid.heads[i]:Hide() end
	-- Books that left the page: gone at once, or faded out where they stood (a goal change, a book left out).
	for book, slot in pairs(grid.slots) do
		if not shown[book] and slot:IsShown() then
			slot.placed = false
			if opts.flip then
				Animate(slot, "fade", 0.14, 0, function(p) slot:SetAlpha(1 - p) end, function() if not slot.placed then slot:Hide() slot:SetAlpha(1) end end, Hook.EaseIn, opts.clicked)
			else
				slot:Hide()
			end
		end
	end
	local newStates = {}
	for _, book in ipairs(Data().books) do newStates[book] = State(book) end
	shownStates = newStates
	-- Empty: one line why, then the next useful step.
	local empty = grid.empty
	local count = 0
	for _ in pairs(shown) do count = count + 1 end
	if count == 0 then
		local query = board.query or ""
		local why = query ~= "" and ('No book matches "%s".'):format(query)
			or ({ bags = "No books in your bags.", done = "No books handed in yet.", todo = "Every book is found." })[board.filter or "goal"]
			or "No books here."
		empty.a:SetText(why)
		local book = NextBook()
		empty.b:SetText(book and ("The next one on your way: %s, %s."):format(book.name, book.zone) or "")
		empty.button.book = book
		empty.button:SetShown(book ~= nil)
		empty:Show()
	else
		empty:Hide()
	end
	-- The guide glow behind the next book (it slides there from the last one, 140).
	local marker = grid.marker
	local guided = NextBook()
	local target = guided and shown[guided] and grid.slots[guided] or nil
	if target then
		local x, y = target.x - 6, target.y - 1
		local fromX, fromY = marker:IsShown() and marker.x or nil, marker.y
		marker.x, marker.y = x, y
		marker:SetFrameLevel(grid:GetFrameLevel() + 1)
		marker:Show()
		if opts.guideMoved and fromX and (fromX ~= x or fromY ~= y) then
			marker:SetAlpha(1)
			Animate(marker, "slide", 0.14, 0, function(p)
				marker:ClearAllPoints()
				marker:SetPoint("TOPLEFT", grid, "TOPLEFT", fromX + (x - fromX) * p, -(fromY + (y - fromY) * p))
			end, nil, nil, true)
		else
			marker:ClearAllPoints()
			marker:SetPoint("TOPLEFT", grid, "TOPLEFT", x, -y)
			if opts.guideMoved and not fromX then
				Animate(marker, "fade", 0.16, 0, function(p) marker:SetAlpha(p) end, nil, nil, true)
			else
				marker:SetAlpha(1)
			end
		end
	else
		marker:Hide()
	end
	-- The pager.
	local pager = board.pager
	pager.text:SetText(("Page %d / %d"):format(page, math.max(1, #pages)))
	pager.prev:SetEnabled(page > 1)
	pager.next:SetEnabled(page < #pages)
end

function DrawBoard(opts)
	if not (board and board:IsShown()) then return end
	opts = opts or {}
	if board.tab == "bag" then
		if ns.SleepingBag and ns.SleepingBag.Draw then ns.SleepingBag.Draw(opts) end
		return
	end
	itemWatch:Clear() -- what this draw finds still loading is waited for again (ids drawn loaded are not)
	DrawGoal(opts)
	DrawTrack(opts)
	DrawNextLine(opts)
	if (board.tab or "books") == "books" then DrawGrid(opts) else DrawRoute() end
	board.trackCheck:SetChecked(TrackerMode() ~= "off")
	if filterButton then filterButton:SetText(FilterName(board.filter or "goal")) end
	if picker and picker.open then FillPicker() end
end

--------------------------------------------------------------------------------
-- Goal, leave out, the hook's tips
--------------------------------------------------------------------------------

local function FirstTips()
	if not (board and board:IsShown()) or Combat() then return end
	local who = Data().turnIn[Side()]
	local tips = {}
	local book = NextBook()
	local slot = book and board.grid.slots[book]
	if (board.tab or "books") == "books" and slot and slot:IsShown() then
		tips[#tips + 1] = { text = ("Your first book: %s%s|r, in %s. Click any book for an arrow to it."):format(C_GOLD, book.name, book.place or book.zone),
			target = slot, side = (slot.x or 0) >= 2 * COL_X and "left" or "right", button = "Next" }
	end
	tips[#tips + 1] = { text = ("Route lists the books by flight path, and says when to visit %s on the way."):format(who.name),
		target = board.tabButtons[2], side = "top", button = "Got it" }
	Hook.ShowTips(board, tips)
end

function SetGoal(itemID, clicked)
	local char = CharDB()
	local same = char.goal == itemID
	local hook = fromHook
	fromHook = false
	-- Saved at once (a second click while the list folds must not lose it); drawn once the list has folded.
	char.goal = itemID
	Books.ClosePicker(clicked, function()
		if not same then
			if board and board:IsShown() then DrawBoard({ animate = true, clicked = clicked, goalChanged = true, flip = true }) end
			if Books.DrawTracker then Books.DrawTracker(true) end
			if Nav and Nav.RefreshPins then Nav.RefreshPins("libraryBooks") end
		end
		if hook then
			if Combat() or (ns.Motion and ns.Motion.reduced) then FirstTips() else C_Timer.After(0.52, Guard(FirstTips)) end
		end
	end)
end

function ToggleSkip(book)
	if not book.quest then return end
	local skip = CharDB().skip
	skip[book.quest] = not skip[book.quest] or nil
	if picked == book then picked = nil end
	if board and board:IsShown() then DrawBoard({ animate = true, clicked = true, flip = true, guideMoved = true }) end
	if Books.DrawTracker then Books.DrawTracker(true) end
	if Nav and Nav.RefreshPins then Nav.RefreshPins("libraryBooks") end
end

function Books.HookDef()
	local data = Data()
	if not data then return nil end
	local who = data.turnIn[Side()]
	local count = 0
	for _, book in ipairs(data.books) do if Mine(book) then count = count + 1 end end
	local first = MainList()[1]
	local tiers = data.tiers
	local last = tiers[#tiers]
	local stops = {}
	for _, tier in ipairs(tiers) do stops[#stops + 1] = tostring(tier.books) end
	local at = #stops > 1 and (table.concat(stops, ", ", 1, #stops - 1) .. " and " .. stops[#stops]) or stops[1]
	return {
		key = "libraryBooks", title = "Library Books", icon = BOOK_FILE,
		what = ("%d old books lie around Azeroth. Any class can pick them up."):format(count),
		steps = {
			{ icon = first and ItemIcon(first.item) or BOOK_FILE, a = "Find a book", b = "out in the world" },
			{ atlas = TURNIN_ATLAS, icon = TURNIN_FILE, a = "Hand it in", b = who.name .. ", " .. (Side() == "H" and "Undercity" or "Stormwind") },
			{ icon = ItemIcon(last.rewards[1]), a = "Get a reward", b = "at " .. at .. " books" },
		},
		why = "A necklace, a ring, then Truthseeker's Bow or a caster off-hand. Pick the one you want; SpookieUI plans the way.",
		button = "Choose my goal", buttonWidth = 150,
		onButton = function() OpenPicker(true, true) end,
		dim = board and board.content, top = 182,
	}
end



--------------------------------------------------------------------------------
-- Refresh and events
--------------------------------------------------------------------------------

local lastOwned -- book -> true for each book owned (bags and bank) at the last look (nil before the first)
-- The world hook waits 5 s after each loading screen (none before the first): the bags may still be filling in, and a
-- book already owned must not read as just looted. Owned counts the bank, so taking a book out of it is no find.
local armedAt = math.huge
local function Owned(book)
	local count = book.item and C_Item.GetItemCount and C_Item.GetItemCount(book.item, true)
	return type(count) == "number" and count > 0 and not Handed(book)
end

-- animate: a change to show (a game event or a click); clicked: the player did it (moves even in combat).
function Refresh(animate, clicked)
	local data = Data()
	if not data then return end
	-- The plan from where you are is made again on next use when what it rests on changed: the level, the goal, the books
	-- left out, a book found or handed in (a bag update that changes none of these keeps it). Not the zone (plan 2026-10-12
	-- Task 26, audit #9: a tour of about 1 ms and 75 KB on every zone change): opening the board plans from where you
	-- stand (ShowBoard), travel plans again only while the board, the tracker or the pins show (the events below), and
	-- the plan is made only when something shown asks for it.
	local sig = { tostring((MyLevel())), tostring(CharDB().goal) }
	for _, book in ipairs(data.books) do
		if Mine(book) then sig[#sig + 1] = State(book):sub(1, 1) .. (Skipped(book) and "s" or "") end
	end
	sig = table.concat(sig, ":")
	if sig ~= P.sig then P.sig, P.plan = sig, nil end
	-- A book newly in the bags: the world hook's moment.
	local now = tonumber(GetTime and GetTime())
	local armed = now ~= nil and now >= armedAt
	local ownedNow = {}
	local newBook
	for _, book in ipairs(data.books) do
		if Mine(book) and Owned(book) then
			ownedNow[book] = true
			if lastOwned and armed and not lastOwned[book] then newBook = book end
		end
	end
	lastOwned = ownedNow
	if newBook then Books.WorldHook(newBook) end
	if board and board:IsShown() then DrawBoard({ animate = animate, clicked = clicked, guideMoved = clicked }) end
	Books.DrawTracker(animate)
	if Nav and Nav.RefreshPins then Nav.RefreshPins("libraryBooks") end
	if Books.MinimapChanged then Books.MinimapChanged() end -- the minimap's books (below)
end

-- From Map and arrow's Refresh (a setting changed, the module started).
Books.Refresh = function()
	local db = DB()
	-- 0.66.1: off unless chosen (the user, 2026-10-06: "..."); 0.66.0 had switched the
	-- pins, list and tracker on for everyone, so they are switched off once.
	if db.booksOffOnce == nil and next(db) then
		db.booksOffOnce = true
		db.booksPins, db.booksTracker = "off", false
	end
	db.booksList, db.booksSpares, db.booksFold, db.booksHowSeen = nil, nil, nil, nil -- the 0.66 list by the world map is gone
	if db.booksPins == "open" then db.booksPins = "way" end
	-- The tracker's true / false of the builds before wave 1 become its choice.
	if db.booksTracker == true then db.booksTracker = "next" elseif db.booksTracker ~= "next" and db.booksTracker ~= "zone" then db.booksTracker = "off" end
	-- 0.78.0: Place is "dock" (under the quest tracker) or "free"; the earlier builds' dragged point stays saved for Free,
	-- and every tracker starts docked (a new key: its default is the dock for everyone, nothing to migrate).
	if db.booksTrackerPlace ~= "free" then db.booksTrackerPlace = "dock" end
	-- 0.89.4: a tab switched off while the board is up: the board moves to a tab still on, or closes with none left.
	if board and board:IsShown() then
		local sb = ns.SleepingBag
		if sb and sb.AnyTabOn and not sb.AnyTabOn() then board:Hide() else ShowTabs() end
	end
	-- The books' tooltip lines (Modules/Tooltips/QuestItems.lua, through the Tooltips item post-call) follow the books'
	-- switch: told when it changes. (The Turn in all books button, Modules/QoL/Quests.lua, keeps its own row only: no
	-- player's UI changes on update - coordinator ruling, plan 2026-10-12 Task 20.)
	local on = db.books ~= false
	if Books.wasOn ~= nil and Books.wasOn ~= on and ns.GetDB("tooltips") then ns.RefreshModule("tooltips") end
	Books.wasOn = on
	Books.ArmEvents()
	Kit.ArmNearby()
	CharDB() -- this character's goal (an account-wide one of an earlier build moves here once)
	Refresh(false)
	if Books.Tracker() then Kit.PlaceTracker() end -- Place changed while it shows
end

function ShowBoard()
	if not Data() then return end
	-- Neither Library Books nor the Sleeping Bag guide on (0.89.4): no board, and where to turn one on.
	local sb = ns.SleepingBag
	if sb and sb.AnyTabOn and not sb.AnyTabOn() then
		ns.Print("Library Books and the Sleeping Bag guide are off - turn one on in Map & guide > Library Books and Sleeping Bag.")
		return
	end
	P.plan = nil -- opened: planned from where you stand now
	if not board then BuildBoard() end
	PlaceBoard()
	ShowTabs()
	board:Show()
end

function Books.Toggle()
	if board and board:IsShown() then board:Hide() else ShowBoard() end
end

-- Reward names and stats arriving (the ones a draw waited for, loaded): the board redrawn in place, without motion,
-- once per 0.2 s at most; listened to only while the board is up (BuildBoard attaches it).
itemWatch = A.WatchItems(nil, function()
	if board and board:IsShown() then DrawBoard({}) end
end, nil, nil, Guard)

-- A bag update matters only when a book's count (bank included, as Owned) changed: the counts as last seen, compared
-- in place (audit 2026-10-08 M13: every loot ran the whole Refresh - two loops over the books, a signature, the
-- tracker, the map pins and the minimap list). As SleepingBag.lua does.
-- (No file-scope locals here: the main chunk is at Lua's 200.)
do
local lastCounts = {}
function Books.BookCountsChanged()
	local data = Data()
	if not (data and C_Item.GetItemCount) then return true end
	local changed = false
	for i, book in ipairs(data.books) do
		local n = book.item and C_Item.GetItemCount(book.item, true) or 0
		if type(n) ~= "number" or (issecretvalue and issecretvalue(n)) then n = -1 end
		if lastCounts[i] ~= n then lastCounts[i], changed = n, true end
	end
	return changed
end
end

-- In a block: the file is at the 200-locals limit of the main chunk.
do
	local events = CreateFrame("Frame")
	local pendingAnimate = false
	local RefreshSoon = ns.Debounce(0.25, Guard(function()
		local animate = pendingAnimate
		pendingAnimate = false
		Refresh(animate, false)
	end))
	events:SetScript("OnEvent", Guard(function(_, event)
		if event == "BAG_UPDATE_DELAYED" and not Books.BookCountsChanged() then return end
		if event == "PLAYER_ENTERING_WORLD" then armedAt = (tonumber(GetTime and GetTime()) or 0) + 5 end
		-- Travel (a new zone, a loading screen): the tour from where you are now, but only while something shows it -
		-- the board, the books' tracker or their map pins (the zone is not in the plan's signature: Refresh).
		if (event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD")
			and ((board and board:IsShown()) or TrackerMode() ~= "off" or PinMode() ~= "off") then
			P.plan = nil
		end
		-- Coalesced: a hand-in fires several events in a row.
		pendingAnimate = pendingAnimate or event == "QUEST_TURNED_IN" or event == "BAG_UPDATE_DELAYED"
		RefreshSoon()
	end))
	-- Only while Library Books is on (plan 2026-10-12 Task 26): off, nothing listens and nothing is planned. From
	-- Books.Refresh. Turned on with no loading screen heard yet (off at login): the world hook arms 5 s later, as after one.
	function Books.ArmEvents()
		local on = DB().books ~= false and Data() ~= nil
		if on == (events.armed == true) then return end
		events.armed = on
		events:UnregisterAllEvents()
		if not on then return end
		if armedAt == math.huge then armedAt = (tonumber(GetTime and GetTime()) or 0) + 5 end
		for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "QUEST_TURNED_IN", "BAG_UPDATE_DELAYED", "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
end

Nav.AddLayer("libraryBooks", "Library Books", Provider, { -- Nav runs and reports a layer itself
	group = "Library Books",
	feature = "books", -- the books' own switch (0.89.4; the arrow's in 0.89.3)
	isShown = function() return PinMode() ~= "off" end,
	setShown = function(on) if not on then SetPinMode("off") elseif PinMode() == "off" then SetPinMode("way") end end,
	menu = Menu,
})

-- /books, /spookie books, the key binding (Bindings.xml).
SLASH_SPOOKIEBOOKS1 = "/books"
SlashCmdList["SPOOKIEBOOKS"] = Guard(function(msg)
	if (msg or ""):lower():match("^%s*bag") then Books.ShowTab("bag") return end -- /books bag: the Sleeping Bag tab
	Books.Toggle()
end)

-- The board open on one tab ("books" / "route" / "bag"): /books bag, /spookie bag, the Sleeping Bag's tracker header,
-- map menu and discovery tip.
function Books.ShowTab(tab)
	if not Data() then return end
	if not board then BuildBoard() end
	board.tab = tab
	if board:IsShown() then
		ShowTabs()
		DrawBoard({})
	else
		ShowBoard()
	end
end
BINDING_NAME_SPOOKIEUI_LIBRARYBOOKS = "Toggle Library Books"
function SpookieUI_ToggleLibraryBooks()
	Guard(Books.Toggle)()
end

-- The board redrawn in place when it is up (the plan's legs timed with real searches, P.Refine).
Books.Redraw = function() if board and board:IsShown() then DrawBoard({}) end end

-- docs/harness/books.lua: the state and the frames.
Books.Next = NextBook
Books.Counts = Counts
Books.Pins = Provider
Books.Pick = function(book) picked = book end
Books.MainList = MainList
Books.Spares = Spares
Books.NextStep = NextStep
Books.GridItems = GridItems
Books.RouteRows = RouteRows
Books.State = State
Books.Banked = Banked
Books.SetGoal = SetGoal
Books.ToggleSkip = ToggleSkip
Books.Show = function() ShowBoard() end
Books.Board = function() return board end
Books.CharDB = CharDB
Books.Arm = function(at) armedAt = at end
Books.Picker = function() return picker end
Books.ForgetStates = function() shownStates = nil end
Books.TurnInPlace = function(trainer) local d = Data() return TurnInPlace(trainer and d.trainer[Side()] or nil) end
Books.FirstTips = FirstTips
Books.OpenPicker = function(hook) OpenPicker(true, hook) end


--------------------------------------------------------------------------------
-- The minimap (0.77.4, the user: "..."): the books on your way near you, the map
-- pins' icons at minimap size - the next book (tracked) larger, the one the arrow points at (guided) with the ring in the
-- route line's colour, a book already picked up as the small tick. Inside the round edge; a book still out there
-- within two view radii is held at the rim, smaller, pointing the way (as the rares, Modules/Guide/RaresMinimap.lua,
-- whose math this uses); the guided book, and the next book while you follow the books (their tracker on), are held
-- at the rim from any distance. With the tracker off the next book is one of the rest (0.88.7, the user: a book in
-- Tanaris sat on the rim in the Barrens while nothing was tracked). Hover: the map pin's
-- lines; click: guide me (as on the map). Option: Map and arrow > Minimap > Library Books (minimapBooks).
-- Nothing of Blizzard's is written: an unnamed frame of ours on the minimap (rulebook 8). When it runs: redrawn while
-- you move or turn (with Rotate Minimap), five times a second on a flight path, a boat or a zeppelin (the shared tick,
-- Modules/Guide/MinimapTick.lua), on a zone change, a zoom, a book found or handed in, a new target - nothing
-- at rest; hidden in instances. The list (books, spots, world points, states) is made once per change, not per redraw.
--------------------------------------------------------------------------------

-- In a function of its own: the file's main chunk is at Lua's 200-locals limit (a do block still counts there).
;(function()
local MINI_PIN, MINI_TICK, MINI_TRACKED, MINI_RIM = 12, 0.65, 1.25, 0.75
local MINI_FAST = 0.1
local MINI_RING_FILE = ns.Style.MEDIA .. "Map\\SelectRing.png"
local mini = { pins = {}, used = 0, list = nil, version = 0, built = -1, worlds = {}, draws = 0 }

-- The books, or the Sleeping Bag's current step (wave 10, bagMinimap: Modules/Guide/SleepingBag.lua Bag.MiniEntries),
-- which rides this layer, its rim math and its move ticker.
local function BooksOn()
	local db = DB()
	return db.books ~= false and db.minimapBooks ~= false and Data() ~= nil and Nav ~= nil or false
end
local function MiniOn()
	local bag = ns.SleepingBag and ns.SleepingBag.MiniOn and ns.SleepingBag.MiniOn()
	return BooksOn() or (bag == true and Nav ~= nil and DB().sleepingBag ~= false)
end

local function MiniInInstance()
	local inside = IsInInstance()
	if issecretvalue and issecretvalue(inside) then return true end
	return inside and true or false
end

-- A spot's world point, read once (nil from a map the client has not loaded yet is asked again).
local function SpotWorld(spot)
	local known = mini.worlds[spot]
	if known then return known end
	local c, north, west = Nav.PlaceWorldPosition({ mapID = spot.uiMap, x = spot.x / 100, y = spot.y / 100 })
	if not c then return nil end
	known = { c = c, north = north, west = west }
	mini.worlds[spot] = known
	return known
end

-- What can show, made again after a change: { book, spot, world, state, tracked, data = the map pin's data }.
local function MiniList()
	if mini.list and mini.built == mini.version then return mini.list end
	local list = {}
	local extra = ns.SleepingBag and ns.SleepingBag.MiniEntries and ns.SleepingBag.MiniEntries()
	for _, entry in ipairs(extra or {}) do
		local world = SpotWorld(entry.spot)
		if world then entry.world = world list[#list + 1] = entry end
	end
	local nextBook = BooksOn() and DB().booksTracker ~= "off" and NextBook()
	for _, book in ipairs(BooksOn() and MainList() or {}) do
		local state = State(book)
		if state == "todo" or state == "bags" then
			local spots = { book }
			for _, spot in ipairs(book.alt or {}) do spots[#spots + 1] = spot end
			for _, spot in ipairs(spots) do
				local world = SpotWorld(spot)
				if world then
					list[#list + 1] = { book = book, spot = spot, world = world, state = state, tracked = book == nextBook and state == "todo",
						data = BookPin(book, spot, book == nextBook) }
				end
			end
		end
	end
	mini.list, mini.built, mini.guidedFor = list, mini.version, false
	return list
end

-- The entry the arrow points at (its place, or the place after a cave's mouth), worked out once per target.
local function MiniGuided(list)
	local target = Nav.GetTarget()
	if mini.guidedFor == target then return mini.guided end
	mini.guidedFor, mini.guided = target, nil
	if target and Nav.SamePlace then
		for _, entry in ipairs(list) do
			if entry.state == "todo" and not entry.look then
				local place = entry.data.place
				if place and (Nav.SamePlace(place, target) or (place.next and Nav.SamePlace(place.next, target))) then mini.guided = entry break end
			end
		end
	end
	return mini.guided
end

local function MiniEnter(self)
	local data = self.entry and self.entry.data
	if not data then return end
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip:AddLine(data.title or "", 1, 1, 1)
	for _, line in ipairs(data.lines or {}) do GameTooltip:AddLine(line, 0.86, 0.87, 0.88, true) end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Click: guide me", 0.52, 0.54, 0.57)
	GameTooltip:Show()
end

local function MiniClick(self)
	local data = self.entry and self.entry.data
	if data and data.onClick then data.onClick(data) end
end

local function MiniLayer()
	if mini.layer then return mini.layer end
	local layer = CreateFrame("Frame", nil, Minimap) -- unnamed (rulebook 8)
	layer:SetAllPoints(Minimap)
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 5) -- with the rares' minimap pins, over the route line (+4)
	layer:Hide()
	mini.layer = layer
	local ring = CreateFrame("Frame", nil, layer)
	ring:SetAllPoints()
	ring:SetFrameLevel(layer:GetFrameLevel() + 3) -- under the guided pin (+4), over the others
	ring.texture = ring:CreateTexture(nil, "OVERLAY")
	ring.texture:SetTexture(MINI_RING_FILE, nil, nil, "TRILINEAR")
	ring:Hide()
	mini.ring = ring
	return layer
end

local function MiniPin(entry, x, y, edge, guided)
	mini.used = mini.used + 1
	local pin = mini.pins[mini.used]
	if not pin then
		pin = CreateFrame("Button", nil, mini.layer)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		pin:RegisterForClicks("LeftButtonUp")
		pin:SetScript("OnEnter", Guard(MiniEnter))
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		pin:SetScript("OnClick", Guard(MiniClick))
		mini.pins[mini.used] = pin
	end
	local tick = entry.state == "bags"
	local big = entry.tracked or guided
	local own = entry.look -- a look of its own (the Sleeping Bag's numbered disc): its atlas, size and digit
	local look = own and ("own:" .. own.atlas .. ":" .. (own.number or "") .. (edge and ":edge" or ""))
		or (tick and "tick" or "book") .. (edge and ":edge" or "") .. (big and ":big" or "")
	if own then
		if pin.look ~= look then
			pin.look = look
			if C_Texture.GetAtlasInfo(own.atlas) then pin.icon:SetAtlas(own.atlas) else pin.icon:SetColorTexture(1, 0.82, 0, 0.9) end
			local h = own.size * (edge and MINI_RIM or 1)
			pin:SetSize(h, h)
			pin.icon:SetAlpha(1)
			if not pin.digit then
				pin.digit = pin:CreateFontString(nil, "OVERLAY", "GameFontBlackSmall")
				pin.digit:SetPoint("CENTER", 0.5, 0)
			end
			pin.digit:SetText(own.number or "")
		end
		pin.digit:Show()
	elseif pin.digit then
		pin.digit:Hide()
	end
	if not own and pin.look ~= look then
		pin.look = look
		local atlas, file = tick and TICK_ATLAS or BOOK_ATLAS, tick and TICK_FILE or BOOK_FILE
		local info = C_Texture.GetAtlasInfo(atlas)
		if info then pin.icon:SetAtlas(atlas) else pin.icon:SetTexture(file) end
		local aspect = 1
		if info and type(info.width) == "number" and type(info.height) == "number" and info.height > 0 then aspect = info.width / info.height end
		local h = MINI_PIN * (tick and MINI_TICK or 1) * (big and MINI_TRACKED or 1) * (edge and MINI_RIM or 1)
		pin:SetSize(h * aspect, h)
		pin.icon:SetAlpha(tick and 0.8 or 1)
	end
	-- Guided above tracked above the rest, as on the world map (Nav.Z).
	pin:SetFrameLevel(mini.layer:GetFrameLevel() + (guided and 4 or entry.tracked and 2 or 1))
	pin.entry, pin.x, pin.y, pin.edge, pin.guided = entry, x, y, edge, guided
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", mini.layer, "CENTER", x, y)
	pin:Show()
	return pin
end

local function MiniHide()
	mini.used = 0
	for _, pin in ipairs(mini.pins) do pin:Hide() end
	if mini.layer then mini.layer:Hide() end
end

-- One redraw. Returns the pins shown. shared: from the 10-a-second tick, the view the other minimap layers read in
-- this frame (RaresMinimap.lua FrameView; audit 2026-10-08 M12).
local function MiniDraw(shared)
	local MM = ns.RaresMinimap
	if not (MiniOn() and MM and MM.View and MM.ToEdge) or MiniInInstance() then MiniHide() return 0 end
	local v = (shared == true and MM.FrameView) and MM.FrameView() or MM.View()
	if not v then MiniHide() return 0 end
	mini.draws = mini.draws + 1
	MiniLayer()
	local Tk = ns.MinimapTick if Tk and Tk.Anchor then Tk.Anchor(mini.layer, v, mini.pins) end -- (where these pins are drawn from: the glide, MinimapTick.lua)
	mini.used = 0
	local list = MiniList()
	local guided = MiniGuided(list)
	local rimReach = v.yards * 2
	local ringPin
	for _, entry in ipairs(list) do
		local w = entry.world
		if w.c == v.continent then
			local dn, dw = w.north - v.north, w.west - v.west
			local near = dn * dn + dw * dw <= rimReach * rimReach
			local always = entry.tracked or entry == guided
			-- (0.99.411, report 20261206-023535: "...": the game's "?" is drawn in the minimap itself, under every pin; a book at a turn-in of yours
			-- leaves the spot to it until the quest is handed in, as the givers' bangs do since 0.99.380. A tracked or
			-- guided book stays.)
			local AQ = ns.AvailableQuests
			if near and not always and AQ and AQ.TurnInNear and AQ.TurnInNear(w.c, w.north, w.west) then near = false end
			if always or near then
				local x, y = MM.Project(v, w.north, w.west)
				local inside = MM.Inside(v, x, y)
				-- Outside: a book still out there at the rim; a picked-up tick only inside.
				if inside or entry.state == "todo" then
					if not inside then x, y = MM.ToEdge(v, x, y) end
					local pin = MiniPin(entry, x, y, not inside, entry == guided)
					if entry == guided then ringPin = pin end
				end
			end
		end
	end
	for i = mini.used + 1, #mini.pins do mini.pins[i]:Hide() end
	local ring = mini.ring
	if ringPin then
		local color = Nav.RouteColor and Nav.RouteColor() or { 1, 0.82, 0 }
		local size = (math.max(ringPin:GetWidth(), ringPin:GetHeight()) / 2 + 3) * 2 * 64 / 56
		ring.texture:SetVertexColor(color[1], color[2], color[3], 1)
		ring.texture:ClearAllPoints()
		ring.texture:SetPoint("CENTER", ringPin, "CENTER")
		ring.texture:SetSize(size, size)
		ring:SetAlpha(0.9)
		ring:Show()
	else
		ring:Hide()
	end
	mini.ringPin = ringPin
	mini.layer:SetShown(mini.used > 0)
	return mini.used
end

-- When it runs: the shared minimap driver (Modules/Guide/MinimapTick.lua; plan 2026-10-12 Task 26: one driver for
-- every minimap layer) redraws ten times a second while you walk or turn a rotating minimap, five times a second on a
-- flight, a boat or a zeppelin, once where you stop or land. Its own events (a zoom, a zone, a loading screen) only
-- while the layer is on.
local Ticks = ns.MinimapTick
local tickLayer
local miniEvents = CreateFrame("Frame")
local MINI_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "MINIMAP_UPDATE_ZOOM" }
miniEvents:SetScript("OnEvent", Guard(function() MiniDraw() end))

-- The shared driver's call (the Sleeping Bag's pin too): a tick redraws with the frame's view; where the walk or the
-- ride ends, one redraw.
if Ticks then
	tickLayer = Ticks.Listen(function(shared, ended)
		if not MiniOn() or MiniInInstance() then return end
		MiniDraw(shared and not ended)
	end, { on = MiniOn, walk = function() return MiniOn() and not MiniInInstance() end, every = MINI_FAST })
end

-- A book found or handed in, the plan or a setting changed (Refresh above): the list again, the events on or off, one
-- redraw. A change of the route: the guided book again (Nav.OnRouteChange, below).
function Books.MinimapChanged()
	mini.version = mini.version + 1
	miniEvents:UnregisterAllEvents()
	if MiniOn() then
		for _, event in ipairs(MINI_EVENTS) do
			if C_EventUtils.IsEventValid(event) then miniEvents:RegisterEvent(event) end
		end
	end
	if Ticks then Ticks.Refresh() end
	MiniDraw()
end
-- A new target, a leg, the arrow stopped, arrived or cleared (Nav.OnRouteChange): the guided book again - no ring left on
-- a book the arrow no longer points at.
-- The list itself too: the Sleeping Bag's disc shows only while the arrow is on its step or it is tracked (Bag.MiniOn).
if Nav and Nav.OnRouteChange then Nav.OnRouteChange(function() Guard(Books.MinimapChanged)() end) end

-- docs/harness/books.lua and Tests/RouteLine.lua: the layer, the shared driver's frame, this layer's own events and
-- whether its walking redraws run.
Books.MinimapDraw = MiniDraw
Books.MinimapList = function() return MiniList() end
Books.MinimapState =function() return mini, Ticks and Ticks.StateForTest().driver, miniEvents, Ticks ~= nil and Ticks.Walking(tickLayer) end
end)()

-- What LibraryBooksPlan.lua, LibraryBooksTracker.lua and LibraryBooksWorld.lua share from this file (see Kit above).
Kit.DB, Kit.MyLevel, Kit.Side, Kit.Trainer, Kit.State, Kit.Pool = DB, MyLevel, Side, Trainer, State, Pool
Kit.Counts, Kit.GoalBooks, Kit.Skipped, Kit.Animate, Kit.Look = Counts, GoalBooks, Skipped, Animate, Look
Kit.BOOK_ATLAS, Kit.BOOK_FILE, Kit.TURNIN_ATLAS, Kit.TURNIN_FILE = BOOK_ATLAS, BOOK_FILE, TURNIN_ATLAS, TURNIN_FILE
Kit.TICK_ATLAS, Kit.TICK_FILE, Kit.HEADER_ATLAS = TICK_ATLAS, TICK_FILE, HEADER_ATLAS
Kit.COLLAPSE_ATLAS, Kit.EXPAND_ATLAS, Kit.COLLAPSE_FILE = COLLAPSE_ATLAS, EXPAND_ATLAS, COLLAPSE_FILE
Kit.EXPAND_FILE, Kit.GOLD, Kit.TRACK_HEAD, Kit.TRACK_LINE = EXPAND_FILE, GOLD, TRACK_HEAD, TRACK_LINE
Kit.C_YELLOW, Kit.C_GREY, Kit.TrackerMode, Kit.Data, Kit.Combat = C_YELLOW, C_GREY, TrackerMode, Data, Combat
Kit.Font, Kit.Banked, Kit.PlayerZone, Kit.NextBook, Kit.Place = Font, Banked, PlayerZone, NextBook, Place
Kit.City, Kit.TurnInPlace, Kit.GuideTo, Kit.Refresh, Kit.C_GOLD = City, TurnInPlace, GuideTo, Refresh, C_GOLD
Kit.Mine, Kit.BookByQuest, Kit.Taker, Kit.ShowBoard = Mine, BookByQuest, Taker, ShowBoard
