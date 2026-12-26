-- Guide > Map and arrow > Available quests (0.99.61; the user 2026-11-07: "...", like Questie; design docs/mockups/available-quests.html, without its right-click: the user dropped hiding).
-- A "!" at every quest giver whose quest THIS character can take now, on zone and city maps and near you on the minimap.
-- Quests already in the log are the game's own markers; ours are only the ones not taken yet.
--
-- Data: Data/AvailableQuests.lua (data-sources/build-availablequests.js: CMaNGOS classic-db, GPL-3.0, with Wowhead
-- Forever's changes; since 2026-12-16 also data from ForeverDB.net; a fact only QuestieDB has is not used). The client has no quest database (rulebook 8), but it
-- answers what this character did: C_QuestLog.GetAllCompletedQuestIDs (works on Forever, rulebook), the quest log,
-- level, race, class, faction, professions and reputation. The rules (the data file's header; the reference is
-- data-sources/check-availablequests.js `available`): level >= min (and <= max), side, race and class masks, one of
-- prev rewarded (+) or in the log (-) (a rewarded prev whose exclusive group is negative needs the whole group), the
-- exclusive group, next / chain / breadcrumbs, profession skill, reputation, the condition. Rewarded and not
-- repeatable, or in the log: not available.
--
-- Three flags close a quest whatever its rules say (Why): 512 content that is not open on Forever yet (Data .closed names
-- it), 128 a holiday's outside its days, 256 held back: something this data cannot name stands before it (the giver did
-- not list it, or only an unlicensed source says why) - no pin, but a step on another quest's way all the same.
-- Holidays (2026-12-16): Data .events holds each one's days in realm time (C_DateAndTime.GetCurrentCalendarTime, never the
-- PC's clock), its icon and its quests. While it runs its givers have the ordinary yellow "!" with a small round picture
-- in the lower right corner (Widgets.RingIcon), and the tooltip names the holiday and its last day. Holiday quests
-- (holidayQuests) turns them off. The Darkmoon Faire's people show only where the Faire stands that week (OffersAt).
--
-- Pins (Nav.AddLayer, Modules/Guide/NavigationMap.lua: stacks, sizes, Click: guide me): one per giver spawn, the
-- giver's best kind: yellow "!" (QuestNormal) > blue (QuestDaily: repeatable / daily) > grey (TrivialQuests: the quest
-- far below your level, Blizzard's trivial rule GetQuestDifficultyColor / UnitQuestTrivialLevelRange) > a low repeatable
-- (QuestDaily darkened). Every atlas has a fallback (a texture file, or QuestNormal darkened to 0.5 as Blizzard's own
-- gossip shows trivial quests): QuestNormal carries flag 8 in Forever's atlas table, TrivialQuests and QuestDaily were
-- never seen drawn (/spookie probe quests). Zone, city and micro maps only (Blizzard's MapUtil rule: no quest pins on
-- continent and world maps); a spawn kept on another map (a city NPC on its zone, a zone NPC inside a city map) is
-- placed through world positions (Nav.PlaceOnMap). Sizes against the Marker size (18): 20 / 16 for trivial.
-- Tooltip: the giver's name (names in the data; a Forever-only giver "Quest giver"), one line per quest - its icon,
-- "[level] title" in its difficulty colour, Daily / Repeatable on the right - at most 10, then "Click: guide me".
-- A pin that became available since the map was last drawn fades in once (200 ms; never in combat or with Reduce
-- motion; zoom, pan and redraws replay nothing).
--
-- Minimap (Modules/Guide/MinimapTick.lua drives it, RaresMinimap.lua's math): givers near you, 16 / 13 high, hidden past
-- the rim and faded over the last 8 units inside it, hidden in instances, never animated. Hover: the same tooltip;
-- click: guide me.
--
-- Refresh: the character's state is read again one frame after QUEST_ACCEPTED, QUEST_REMOVED, QUEST_TURNED_IN (its id
-- counts as done at once), PLAYER_LEVEL_UP (its level: UnitLevel may lag), SKILL_LINES_CHANGED, UPDATE_FACTION (only
-- once a quest with reputation rules was weighed) and PLAYER_ENTERING_WORLD (rulebook: never act inside the event). Questie loaded: SpookieUI steps aside - no layer, no
-- minimap pins, the rows greyed with "Questie is loaded". Off = free: nothing listens and nothing of the data is read
-- while both switches are off (or Questie is loaded).
-- Settings (Map and arrow): availableQuests (the map layer, also the map button's Quests > Available quests),
-- availableQuestsMinimap, holidayQuests.

local _, ns = ...

local Nav = ns.Nav
local Guard = ns.Guard("available quests")
local issecret = issecretvalue or function() return false end
local Plain = ns.Plain

local AQ = {}
ns.AvailableQuests = AQ

local MAP_SIZE, MAP_SIZE_LOW = 20, 16 -- on screen at the default Marker size (18)
-- (16: the game's own minimap "!" is as high as ours at 16 - measured beside each other in Rog'mar, 2026-12-22: the
-- game's 15.5 px, ours at 20 a full 20 px, "too big" the user said; the 0.99.594 measure of 12 for ours was wrong)
local MINI_SIZE, MINI_SIZE_LOW = 16, 13
local EDGE_FADE = 8 -- minimap units inside the rim over which a pin fades out
local MAX_LINES = 10
local GIVER = "Quest giver"
local FLAG_HOLIDAY, FLAG_HELD, FLAG_CLOSED = 128, 256, 512 -- Data/AvailableQuests.lua's header, field 7

-- The kinds, best first (a giver shows its best): normal, repeatable, trivial, trivial repeatable.
local KIND_NORMAL, KIND_REPEAT, KIND_TRIVIAL, KIND_TRIVIAL_REPEAT = 1, 2, 3, 4
local LOOKS = {
	[KIND_NORMAL] = { atlases = { "QuestNormal" }, file = "Interface\\GossipFrame\\AvailableQuestIcon" },
	[KIND_REPEAT] = { atlases = { "QuestDaily", "questdaily-mainmap", "UI-QuestPoiRecurring-QuestBang" }, file = "Interface\\GossipFrame\\DailyQuestIcon" },
	[KIND_TRIVIAL] = { atlases = { "TrivialQuests" }, fallback = KIND_NORMAL, dim = true },
	[KIND_TRIVIAL_REPEAT] = { atlases = {}, fallback = KIND_REPEAT, dim = true },
}
local DIM = { 0.5, 0.5, 0.5 }
local WHITE = { 1, 1, 1 }

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end

local questie -- nil: not asked yet this session (an addon cannot load later than PLAYER_LOGIN unless on demand)
local function QuestieLoaded()
	if questie ~= nil then return questie end
	local found = rawget(_G, "Questie") ~= nil or rawget(_G, "QuestieLoader") ~= nil
	local api = C_AddOns
	if not found and api and api.GetNumAddOns and api.GetAddOnInfo and api.IsAddOnLoaded then
		local count = Plain(ns.Call(api.GetNumAddOns), "number") or 0
		for i = 1, count do
			local name = Plain(ns.Call(api.GetAddOnInfo, i), "string")
			if name and name:lower():find("^questie") and ns.Call(api.IsAddOnLoaded, name) then found = true break end
		end
	end
	-- Kept only once the game is up: a look before PLAYER_LOGIN may come before Questie's own load.
	if IsLoggedIn and IsLoggedIn() then questie = found end
	return found
end
AQ.QuestieLoaded = QuestieLoaded
function AQ.ForgetQuestie() questie = nil end -- docs/harness

local function MapOn(db)
	db = db or Settings()
	return db ~= nil and db.availableQuests == true and not QuestieLoaded()
end
local function MinimapOn(db)
	db = db or Settings()
	return MapOn(db) and db.availableQuestsMinimap == true
end
AQ.MapOn, AQ.MinimapOn = MapOn, MinimapOn

--------------------------------------------------------------------------------
-- The data (read on first use)
--------------------------------------------------------------------------------

local Data -- ns.Data.AvailableQuests
local questLine -- questID -> its packed line (fields)
local starterQuests -- "n123" -> { questID, ... }
local parsed = {} -- questID -> the parsed quest
local groupMembers = {} -- exclusive group -> { questIDs } (false: none)
local names = {} -- starter key -> name (false: none known)

local function Load()
	if questLine then return true end
	Data = ns.Data and ns.Data.AvailableQuests
	if type(Data) ~= "table" or type(Data.quests) ~= "string" then return false end
	questLine, starterQuests = {}, {}
	for id, rest in Data.quests:gmatch("\n(%d+):([^\n]*)") do
		id = tonumber(id)
		questLine[id] = rest
		local starters = rest:match("([^,]*)$") or ""
		for key in starters:gmatch("[no]%d+") do
			local list = starterQuests[key]
			if not list then list = {} starterQuests[key] = list end
			list[#list + 1] = id
		end
	end
	return true
end

local function Split(text, sep)
	local out = {}
	if text and text ~= "" then
		for part in (text .. sep):gmatch("(.-)" .. sep) do if part ~= "" then out[#out + 1] = part end end
	end
	return out
end

local function Numbers(text)
	local out = {}
	for _, part in ipairs(Split(text, "/")) do out[#out + 1] = tonumber(part) end
	return out
end

-- Where quest id's line starts in the packed string (after "\n<id>:"), found once by a plain find (lineAt: the string
-- never changes), and the string; nil when the data does not know the quest. 0.99.131: the dungeon guide asks every
-- quest's fields on each draw (Field below), and a find through the whole string per field made the group finder's
-- dungeon tab hitch.
local lineAt, lineOf = {}, nil
local function LineStart(id)
	local data = ns.Data and ns.Data.AvailableQuests
	if type(id) ~= "number" or type(data) ~= "table" or type(data.quests) ~= "string" then return nil end
	if lineOf ~= data.quests then lineAt, lineOf = {}, data.quests end
	local e = lineAt[id]
	if e == nil then
		local _, found = data.quests:find("\n" .. id .. ":", 1, true)
		e = found or false
		lineAt[id] = e
	end
	if not e then return nil end
	return e, data.quests
end

-- Quest id's packed line: from the index once Load() has run (the pins), else read alone at its place. The 0.99.158
-- review: the dungeon guide's plan (AQ.Why, Dungeons.lua Gate.AQ) asks about a few quests and never parses the whole
-- list (about 4,500 lines, 12 ms) for them while the map's quest pins are off.
local function Line(id)
	if questLine then return questLine[id] end
	local e, quests = LineStart(id)
	return e and quests:match("^([^\n]*)", e + 1) or nil
end

-- The 17 fields of a quest (Data/AvailableQuests.lua header), parsed once.
local function Quest(id)
	local q = parsed[id]
	if q ~= nil then return q or nil end
	local rest = Line(id)
	if not rest then parsed[id] = false return nil end
	local f = {}
	for value in (rest .. ","):gmatch("([^,]*),") do f[#f + 1] = value end
	q = {
		id = id, min = tonumber(f[1]) or 0, level = tonumber(f[2]) or 0, max = tonumber(f[3]) or 0, side = tonumber(f[4]) or 0,
		races = tonumber(f[5]) or 0, classes = tonumber(f[6]) or 0, flags = tonumber(f[7]) or 0, prev = Numbers(f[8]),
		excl = tonumber(f[9]) or 0, next = tonumber(f[10]) or 0, chainPrev = Numbers(f[11]), bc = tonumber(f[12]) or 0,
		bcOf = Numbers(f[13]), skill = f[14] ~= "" and f[14] or nil, rep = Split(f[15], "/"), cond = f[16] ~= "" and f[16] or nil,
		starters = Split(f[17], "/"),
	}
	parsed[id] = q
	return q
end
AQ.Quest = function(id) Load() return Quest(id) end

-- Can this character's race and class take quest id? true / false, and "race" or "class" when not; nil when the data
-- does not know the quest. For the dungeon guide (Modules/Guide/Dungeons.lua ForMe): its data has no races and only one
-- class per quest - Compendium of the Fallen (1049) is Orc / Tauren / Troll, never Undead (report 2026-11-07);
-- Components of Importance (8962) is Mage / Warrior (dungeon audit 2026-11-07). One plain find in the packed string:
-- nothing is expanded, so it costs nothing while the pins are off.
local RACE_BIT_OF = { [95] = 32, [96] = 33 } -- Skyborne race ids (Data/AvailableQuests.lua header)
local function InMask(mask, bit) return math.floor(mask / 2 ^ bit) % 2 == 1 end
-- Also false, "closed" for a quest of content that is not open on Forever yet: nobody can take it.
function AQ.Fits(id)
	local data = ns.Data and ns.Data.AvailableQuests
	if type(id) ~= "number" or type(data) ~= "table" or type(data.quests) ~= "string" then return nil end
	local _, e = data.quests:find("\n" .. id .. ":", 1, true)
	if not e then return nil end
	local races, classes, flags = data.quests:match("^[^,\n]*,[^,\n]*,[^,\n]*,[^,\n]*,([^,\n]*),([^,\n]*),([^,\n]*)", e + 1)
	races, classes = tonumber(races) or 0, tonumber(classes) or 0
	if math.floor((tonumber(flags) or 0) / FLAG_CLOSED) % 2 == 1 then return false, "closed" end
	if races ~= 0 then
		local race = Plain((select(3, UnitRace("player"))), "number")
		if race and not InMask(races, RACE_BIT_OF[race] or (race - 1)) then return false, "race" end -- unknown race: not held against it
	end
	if classes ~= 0 then
		local cls = Plain((select(3, UnitClass("player"))), "number")
		if cls and not InMask(classes, cls - 1) then return false, "class" end
	end
	return true
end

-- The flags of a quest, one at a time.
local function Flagged(q, bit) return math.floor(q.flags / bit) % 2 == 1 end

-- One field of quest id's packed line (1-based, the header's numbers) as text, read at the line's place (LineStart):
-- nothing is expanded, so it costs nothing while the pins are off. nil when the data does not know the quest.
local function Field(id, n)
	local e, quests = LineStart(id)
	if not e then return nil end
	return quests:match("^" .. ("[^,\n]*,"):rep(n - 1) .. "([^,\n]*)", e + 1)
end

-- The quests before quest id (field 8: ANY ONE satisfies, +id rewarded, -id in the log), or nil when there are none
-- or the data does not know it. For the dungeon guide's Forever quests (Data/Forever.lua): their giver is outside but
-- the quest before can drop inside - Earthen Echo waits on Elder Knowledge from the Relic Guardian (2026-11-08: the
-- guide said "Available, pick up from Bashana", she had nothing).
function AQ.Prev(id)
	local list = {}
	for n in (Field(id, 8) or ""):gmatch("%-?%d+") do list[#list + 1] = tonumber(n) end
	return #list > 0 and list or nil
end

-- The quests that must be turned in beside one of AQ.Prev's, all of them (field 16's "r<id>" parts where they stand
-- alone or in an "all of"), or nil. For the dungeon guide, like AQ.Prev (2026-12-16: Blood in the Streets needs Key to
-- the City and Dalaran Patrols; the guide asked for the first alone).
function AQ.Also(id)
	local cond = Field(id, 16) or ""
	if cond:sub(1, 1) ~= "r" and cond:sub(1, 1) ~= "&" then return nil end
	if cond:find("|", 1, true) then return nil end -- (a choice is no "all of")
	local list = {}
	for before, n in cond:gmatch("(.?)r(%d+)") do if before ~= "!" then list[#list + 1] = tonumber(n) end end
	return #list > 0 and list or nil
end

-- The quests that close quest id once taken or done: its NextQuestInChain (field 10) and the quest it is a breadcrumb
-- for (field 12). For the dungeon guide: Tabetha's Task (2861) is gone from Tabetha once Tiara of the Deep is taken.
function AQ.ClosedBy(id)
	local list = {}
	for _, n in ipairs({ 10, 12 }) do
		local v = tonumber(Field(id, n) or "")
		if v and v > 0 then list[#list + 1] = v end
	end
	return #list > 0 and list or nil
end

-- The highest level at which quest id is still offered (field 3), or nil when it has none or the data does not know it.
-- Battleground bracket quests have one. Forever's own dungeon quests had an inferred one until 0.99.95 (The New Plague's
-- refusals at 33 and 40, which its prerequisite explains).
function AQ.MaxLevel(id)
	local max = tonumber(Field(id, 3) or "")
	return max and max > 0 and max or nil
end

local function Group(g)
	local known = groupMembers[g]
	if known ~= nil then return known or nil end
	-- a plain find: in a pattern the minus of a negative group ("\n-2:") is a pattern symbol and matched "2:" anywhere
	local line
	-- (the data itself, not Load()'s copy: AQ.Why reads quests without Load since the 0.99.158 review)
	local data = ns.Data and ns.Data.AvailableQuests
	local groups = type(data) == "table" and data.groups
	if groups then
		local head = "\n" .. g .. ":"
		local s, e = groups:find(head, 1, true)
		if s then line = groups:match("^([^\n]*)", e + 1) end
	end
	known = line and Numbers(line) or false
	groupMembers[g] = known
	return known or nil
end

local function GiverName(key)
	local known = names[key]
	if known ~= nil then return known or nil end
	local name = Data and Data.names and Data.names:match("\n" .. key .. ":([^\n]*)")
	names[key] = name or false
	return name
end

--------------------------------------------------------------------------------
-- Holidays (Data .events: "<key>:<icon>:<windows>:<name>:<quests>")
--
-- A window, realm time: "YYYYMMDDhhmm-YYYYMMDDhhmm" (one year's), "MMDDhhmm-MMDDhhmm" (every year, also over New Year) or
-- "w<day>.hhmm-hhmm" (every week, 1 = Sunday); "@<map>" behind it: the event stands on that map then (the Darkmoon
-- Faire). Which ones run is looked at again at most twice a minute, by whoever draws: no ticker of its own.
--------------------------------------------------------------------------------

local holidayOf -- quest id -> its holiday { key, icon, name, windows, maps }
local holidays = {} -- the list
local running, runningAt, runningKey = {}, nil, nil -- holiday -> its window that runs now; when that was read; which ones
local MONTH_NAMES = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }

local function HolidayIndex()
	if holidayOf then return holidayOf end
	holidayOf = {}
	local data = ns.Data and ns.Data.AvailableQuests
	local text = type(data) == "table" and data.events
	for key, icon, windows, name, ids in (type(text) == "string" and text or ""):gmatch("\n(%w+):(%d+):([^:\n]*):([^:\n]*):([^\n]*)") do
		local holiday = { key = key, icon = tonumber(icon), name = name, windows = {} }
		for part in windows:gmatch("[^;]+") do
			local day, from, to = part:match("^w(%d)%.(%d+)%-(%d+)")
			if not day then from, to = part:match("^(%d+)%-(%d+)") end
			local map = tonumber(part:match("@(%d+)$"))
			if map then holiday.maps = holiday.maps or {} holiday.maps[map] = true end
			if from then
				holiday.windows[#holiday.windows + 1] = { from = tonumber(from), to = tonumber(to), weekday = tonumber(day), yearly = not day and #from == 8, month = tonumber(to:sub(-8, -7)),
					day = tonumber(to:sub(-6, -5)), map = map }
			end
		end
		holidays[#holidays + 1] = holiday
		for id in ids:gmatch("%d+") do holidayOf[tonumber(id)] = holiday end
	end
	return holidayOf
end

-- Realm time now as numbers: YYYYMMDDhhmm, MMDDhhmm, the weekday (1 = Sunday), hhmm; nil when the client does not say.
local function RealmTime()
	local t = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and ns.Call(C_DateAndTime.GetCurrentCalendarTime)
	if type(t) ~= "table" then return nil end
	local year, month, day, hour, minute = Plain(t.year, "number"), Plain(t.month, "number"), Plain(t.monthDay, "number"), Plain(t.hour, "number"), Plain(t.minute, "number")
	if not (year and month and day and hour and minute) then return nil end
	local short = month * 1000000 + day * 10000 + hour * 100 + minute
	return year * 100000000 + short, short, Plain(t.weekday, "number"), hour * 100 + minute
end

local function Runs(w, full, short, weekday, clock)
	if w.weekday then return weekday == w.weekday and clock >= w.from and clock < w.to end
	local now = w.yearly and short or full
	if w.from <= w.to then return now >= w.from and now < w.to end
	return now >= w.from or now < w.to -- over New Year
end

-- Which holidays run, read again after 30 s. A change (one begins or ends while you play) makes everything read again.
local function Running()
	local at = GetTime()
	if runningAt and at >= runningAt and at - runningAt < 30 then return running end
	HolidayIndex()
	local full, short, weekday, clock = RealmTime()
	local now, names = {}, {}
	for _, holiday in ipairs(full and holidays or {}) do
		for i, w in ipairs(holiday.windows) do
			if Runs(w, full, short, weekday, clock) then now[holiday] = w names[#names + 1] = holiday.key .. i break end
		end
	end
	local key = table.concat(names, " ")
	local changed = runningKey ~= nil and key ~= runningKey
	running, runningAt, runningKey = now, at, key
	if changed and AQ.Soon and AQ.Listening() then AQ.Soon() end
	return running
end
function AQ.ForgetHolidays() runningAt, runningKey = nil, nil end -- docs/harness: as at login

-- The holiday of quest id while it runs and Holiday quests is on: the holiday, its window; else nil.
local function HolidayNow(id)
	local holiday = HolidayIndex()[id]
	local w = holiday and Running()[holiday]
	if not w then return nil end
	local db = Settings()
	if db and db.holidayQuests == false then return nil end
	return holiday, w
end
AQ.HolidayNow = HolidayNow

-- "Winter Veil, until 2 January" (a weekly one, the fishing contest: until its hour).
local function HolidayText(holiday, w)
	if w.weekday then return ("%s, until %02d:%02d"):format(holiday.name, math.floor(w.to / 100), w.to % 100) end
	return ("%s, until %d %s"):format(holiday.name, w.day or 0, MONTH_NAMES[w.month] or "?")
end

--------------------------------------------------------------------------------
-- This character (read again after the refresh events)
--------------------------------------------------------------------------------

local char -- { level, race, cls, side, done = set, log = set, skills = { [line] = value } } or nil: read on next use
local levelOverride -- PLAYER_LEVEL_UP's level until UnitLevel catches up
local availCache = {} -- starter key -> { { id, kind }, ... } (the kinds; empty table: nothing now)
local turnedIn = {} -- quest id -> true: QUEST_TURNED_IN this session
local gone = {} -- quest id -> true: the server answered QUEST_DATA_LOAD_RESULT with false (no such quest)
local asked = {} -- quest id -> true: its title was asked for (C_QuestLog.RequestLoadQuestByID), once a session
local repSeen = false -- a quest with reputation rules was weighed since the last read (UPDATE_FACTION matters then)

local RACE_BIT = { [95] = 32, [96] = 33 }
local function HasBit(mask, bit) return math.floor(mask / 2 ^ bit) % 2 == 1 end

local function ReadSkills()
	local skills = {}
	local list = { ns.Call(GetProfessions) }
	for i = 1, 7 do -- Forever's GetProfessions: prim1, prim2, sec1-sec5 (Blizzard_ProfessionsFrame.lua; Professions.lua)
		local index = Plain(list[i], "number")
		if index then
			local _, _, rank, _, _, _, line = ns.Call(GetProfessionInfo, index)
			rank, line = Plain(rank, "number"), Plain(line, "number")
			if line then skills[line] = rank or 0 end
		end
	end
	return skills
end

local function ReadCharacter()
	local c = { done = {}, log = {} }
	local level = Plain(UnitLevel("player"), "number") or 1
	if levelOverride and levelOverride > level then level = levelOverride else levelOverride = nil end
	c.level = level
	c.race = Plain((select(3, UnitRace("player"))), "number") or 0
	c.cls = Plain((select(3, UnitClass("player"))), "number") or 0
	c.side = UnitFactionGroup("player") == "Alliance" and 1 or 2
	local completed = ns.Call(C_QuestLog.GetAllCompletedQuestIDs)
	if type(completed) == "table" then
		for _, id in ipairs(completed) do if Plain(id, "number") then c.done[id] = true end end
	end
	-- turned in this session (QUEST_TURNED_IN's id): done even if the completed list lags a frame behind
	for id in pairs(turnedIn) do c.done[id] = true end
	local entries = Plain(ns.Call(C_QuestLog.GetNumQuestLogEntries), "number") or 0
	for i = 1, entries do
		local info = ns.Call(C_QuestLog.GetInfo, i)
		local id = type(info) == "table" and not info.isHeader and Plain(info.questID, "number")
		if id and id > 0 then c.log[id] = true end
	end
	c.skills = ReadSkills()
	-- Blizzard's trivial range; without it Classic's grey level (level - 5 to 5, - 5 - level/10 to 39, - 1 - level/5)
	local range = Plain(ns.Call(UnitQuestTrivialLevelRange, "player"), "number")
	c.trivialRange = range or (level <= 5 and 5 or level <= 39 and 5 + math.floor(level / 10) or 1 + math.floor(level / 5))
	return c
end

local function Character()
	if not char then char = ReadCharacter() end
	return char
end

-- docs/harness: a character of the test's own (nil: read the client again).
function AQ.SetCharacterForTest(c) char = c availCache = {} end

-- The character read again at the next use, whether our events listen or not (Find nearest's quests by name, opened
-- with both quest switches off: nothing kept the read fresh then).
function AQ.ReadAgain() char, availCache, repSeen = nil, {}, false end

-- Reputation: the raw standing (neutral 0, friendly 3000, ...), or nil when the client does not say.
local function Standing(faction)
	local api = C_Reputation and C_Reputation.GetFactionDataByID
	local data = api and ns.Call(api, faction)
	if type(data) == "table" then return Plain(data.currentStanding, "number") end
	local _, _, _, _, _, value = ns.Call(rawget(_G, "GetFactionInfoByID"), faction)
	return Plain(value, "number")
end

local function ItemCount(item)
	local count = C_Item and C_Item.GetItemCount and ns.Call(C_Item.GetItemCount, item, true)
	return Plain(count, "number") or 0
end

-- The character knows spell id (riding, for the first-mount quests); unknown: not held against the quest.
local function KnowsSpell(id)
	local known
	if C_SpellBook and C_SpellBook.IsSpellKnown then known = ns.Call(C_SpellBook.IsSpellKnown, id)
	elseif IsPlayerSpell then known = ns.Call(IsPlayerSpell, id) end
	if type(known) ~= "boolean" or issecret(known) then return true end
	return known
end

-- RequiredCondition: r<q> rewarded, t<q> in the log, n<q> neither, i<item>x<n> items, l<lvl> level, s<spell> knows the
-- spell, ? true, &(a;b) all, |(a;b) any, !a not. Parsed once per text into a tree (the locked quests, LockedQuests.lua, walk the same
-- tree for the quests it asks for): { op = "and" | "or" | "not", ... } or { atom = "r" | "t" | "n" | "i" | "l" | "s" | "?", id, n }.
local condTrees = {}
local function CondTree(expr)
	local known = condTrees[expr]
	if known then return known end
	local i = 1
	local function Parse()
		local ch = expr:sub(i, i)
		if ch == "!" then i = i + 1 return { op = "not", Parse() } end
		if ch == "&" or ch == "|" then
			i = i + 2
			local node = { op = ch == "&" and "and" or "or" }
			while i <= #expr and expr:sub(i, i) ~= ")" do
				node[#node + 1] = Parse()
				if expr:sub(i, i) == ";" then i = i + 1 end
			end
			i = i + 1
			return node
		end
		if ch == "?" then i = i + 1 return { atom = "?" } end
		local kind, id, n = expr:match("^([rtnils])(%d+)x?(%d*)", i)
		if not kind then i = #expr + 1 return { atom = "?" } end
		i = i + #kind + #id + (n ~= "" and (#n + 1) or 0)
		return { atom = kind, id = tonumber(id), n = tonumber(n) }
	end
	known = Parse()
	condTrees[expr] = known
	return known
end

local function Eval(node, c)
	if node.op == "not" then return not Eval(node[1], c) end
	if node.op == "and" then
		local all = true
		for _, kid in ipairs(node) do if not Eval(kid, c) then all = false end end
		return all
	end
	if node.op == "or" then
		local any = false
		for _, kid in ipairs(node) do if Eval(kid, c) then any = true end end
		return any
	end
	local kind, id = node.atom, node.id
	if kind == "r" then return c.done[id] == true end
	if kind == "t" then return c.log[id] == true end
	if kind == "n" then return not c.done[id] and not c.log[id] end
	if kind == "i" then return ItemCount(id) >= (node.n or 1) end
	if kind == "l" then return c.level >= id end
	if kind == "s" then return KnowsSpell(id) end
	return true
end
local function Cond(expr, c) return Eval(CondTree(expr), c) end
AQ.CondTree, AQ.Eval = CondTree, Eval

-- "ok" or why not (the same answers as data-sources/check-availablequests.js `available`).
-- opts (the locked quests, LockedQuests.lua): chain = the quests before it left out (prev and the condition: what the
-- locked quests walk themselves, so also a quest before it or a breadcrumb to it in the log: taking a step must not
-- hide the quest it leads to); anyLevel = the required level left out; soft = only what can never change for this
-- character (side, race, class, the highest level, an exclusive group or the next quest taken): the quests on a way.
local function Why(q, c, opts)
	if c.done[q.id] and q.flags % 2 ~= 1 then return "done" end
	if c.log[q.id] then return "in log" end
	if q.flags >= FLAG_HOLIDAY then
		if Flagged(q, FLAG_CLOSED) then return "closed" end
		if Flagged(q, FLAG_HOLIDAY) and not HolidayNow(q.id) then return "holiday" end
		if Flagged(q, FLAG_HELD) and not (opts and opts.soft) then return "held" end
	end
	if c.level < q.min and not (opts and opts.anyLevel) then return "level" end
	if q.max > 0 and c.level > q.max then return "max level" end
	if q.side ~= 0 and q.side ~= c.side then return "side" end
	if q.races ~= 0 then
		local bit = c.race >= 1 and c.race <= 8 and c.race - 1 or RACE_BIT[c.race]
		if not bit or not HasBit(q.races, bit) then return "race" end
	end
	if q.classes ~= 0 and not (c.cls >= 1 and HasBit(q.classes, c.cls - 1)) then return "class" end
	local chain, soft = opts and opts.chain, opts and opts.soft
	if #q.prev > 0 and not chain then
		local ok = false
		for _, p in ipairs(q.prev) do
			local id = math.abs(p)
			if p > 0 and c.done[id] then
				local pq = Quest(id)
				if pq and pq.excl < 0 then
					local whole = true
					for _, g in ipairs(Group(pq.excl) or {}) do if g ~= id and not c.done[g] then whole = false break end end
					if whole then ok = true end
				else
					ok = true
				end
			elseif p < 0 and c.log[id] then
				ok = true
			end
			if ok then break end
		end
		if not ok then return "prev" end
	end
	if q.excl > 0 then
		for _, g in ipairs(Group(q.excl) or {}) do
			if g ~= q.id and (c.done[g] or c.log[g]) then return "exclusive" end
		end
	end
	if q.next > 0 and (c.done[q.next] or c.log[q.next]) then return "next taken" end
	if not (soft or chain) then for _, p in ipairs(q.chainPrev) do if c.log[p] then return "chain prev in log" end end end
	if q.bc > 0 and (c.done[q.bc] or c.log[q.bc]) then return "breadcrumb target taken" end
	if soft then return "ok" end
	if not chain then for _, b in ipairs(q.bcOf) do if c.log[b] then return "breadcrumb in log" end end end
	if q.skill then
		local line, value = q.skill:match("^(%d+):(%d+)$")
		local have = c.skills and c.skills[tonumber(line)]
		if not have or have < (tonumber(value) or 0) then return "skill" end
	end
	if #q.rep > 0 then repSeen = true end
	for _, rule in ipairs(q.rep) do
		local kind, faction, value = rule:match("^([mx])(%d+):(%-?%d+)$")
		local standing = faction and Standing(tonumber(faction))
		if standing then -- unknown: not held against the quest
			if kind == "m" and standing < tonumber(value) then return "reputation" end
			if kind == "x" and standing > tonumber(value) then return "reputation" end
		end
	end
	if q.cond and not chain and not Cond(q.cond, c) then return "cond" end
	return "ok"
end
AQ.Why = function(id, c, opts) local q = Quest(id) return q and Why(q, c or Character(), opts) or "unknown" end

local function Trivial(q, c)
	return q.level > 0 and q.level - c.level < -(c.trivialRange or 5)
end

-- The quests a starter offers this character now, each with its kind; cached until the next refresh.
local function Offers(key)
	local known = availCache[key]
	if known then return known end
	local list = {}
	local c = Character()
	for _, id in ipairs(starterQuests and starterQuests[key] or {}) do
		local q = Quest(id)
		-- A quest the server says does not exist (QUEST_DATA_LOAD_RESULT false) is left out. (Until 2026-12-16 also one
		-- without a completion bit in the client's table: that was no sign of a gone quest - those are repeatable.)
		if q and not gone[id] and Why(q, c) == "ok" then
			local repeatable = q.flags % 4 >= 1 -- 1 repeatable, 2 daily
			local trivial = Trivial(q, c)
			local kind = trivial and (repeatable and KIND_TRIVIAL_REPEAT or KIND_TRIVIAL) or (repeatable and KIND_REPEAT or KIND_NORMAL)
			local offer = { id = id, kind = kind, level = q.level, daily = q.flags % 4 >= 2, repeatable = repeatable }
			if Flagged(q, FLAG_HOLIDAY) then
				offer.holiday, offer.window = HolidayNow(id)
				if offer.holiday and offer.holiday.maps then list.moves = true end
			end
			list[#list + 1] = offer
		end
	end
	table.sort(list, function(a, b) if a.kind ~= b.kind then return a.kind < b.kind end return a.level > b.level end)
	availCache[key] = list
	return list
end
AQ.Offers = function(key) if not Load() then return {} end return Offers(key) end

-- A starter's offers where it stands on data map mapID: without those of a holiday that moves and is somewhere else this
-- time (the Darkmoon Faire's people have a place in Elwynn and one in Mulgore; its heralds in the cities always stand).
local function OffersAt(key, mapID)
	local list = Offers(key)
	if not list.moves then return list end
	local here = {}
	for _, offer in ipairs(list) do
		local maps = offer.holiday and offer.holiday.maps
		if not (maps and maps[mapID]) or offer.window.map == mapID then here[#here + 1] = offer end
	end
	return here
end

-- The picture of the holiday a list of offers has, and how much of its texture it fills (Blizzard's calendar pictures,
-- files 235443 to 235485: 0.7109 of it); nil without one.
local function HolidayIcon(offers)
	for _, offer in ipairs(offers) do
		local icon = offer.holiday and offer.holiday.icon
		if icon then return icon, icon >= 235443 and icon <= 235485 and 0.7109 or nil end
	end
	return nil
end

-- For the locked quests (Modules/Guide/LockedQuests.lua): the same data and the same character, never a copy.
AQ.Load = Load
AQ.Character = function() return Character() end
AQ.Group = function(g) if not Load() then return nil end return Group(g) end
AQ.QuestsOf = function(key) if not Load() then return {} end return starterQuests[key] or {} end
AQ.GiverName = function(key) if not Load() then return nil end return GiverName(key) end
-- The server said there is no such quest (Offers' rule).
AQ.Unreal = function(q) return gone[q.id] == true end

-- Starters that stand only inside an instance (Data/AvailableQuests.lua .inside) and the instances (.instances):
-- AQ.Inside(key) -> the instance's map id or nil; AQ.Instance(map) -> { name, c, wx, wy } (no c without an entrance).
local insideOf, instanceOf = nil, {}
function AQ.Inside(key)
	if not Load() then return nil end
	if not insideOf then
		insideOf = {}
		for k, map in (Data.inside or ""):gmatch("\n([no]%d+):(%d+)") do insideOf[k] = tonumber(map) end
	end
	return insideOf[key]
end
function AQ.Instance(map)
	if not (map and Load()) then return nil end
	local known = instanceOf[map]
	if known ~= nil then return known or nil end
	local c, north, west, name = (Data.instances or ""):match("\n" .. map .. ":([^,\n]*),([^,\n]*),([^,\n]*),([^\n]*)")
	known = name and { name = name, c = tonumber(c), wx = tonumber(north), wy = tonumber(west) } or false
	instanceOf[map] = known
	return known or nil
end

-- Every pinned spawn of a starter, on any map: { { mapID, x, y }, ... } (an index of the pins made at the first ask).
local spawnsByKey
local Spawns -- below
function AQ.SpawnsOf(key)
	if not Load() then return {} end
	if not spawnsByKey then
		spawnsByKey = {}
		for uiMap in pairs(Data.pins or {}) do
			for _, s in ipairs(Spawns(uiMap)) do
				local list = spawnsByKey[s.key]
				if not list then list = {} spawnsByKey[s.key] = list end
				list[#list + 1] = { mapID = uiMap, x = s.x, y = s.y }
			end
		end
	end
	return spawnsByKey[key] or {}
end

local function BestKind(list)
	local best
	for _, offer in ipairs(list) do if not best or offer.kind < best then best = offer.kind end end
	return best
end

--------------------------------------------------------------------------------
-- Looks
--------------------------------------------------------------------------------

local atlasOK = {}
local function HasAtlas(name)
	local known = atlasOK[name]
	if known == nil then
		local info = C_Texture and C_Texture.GetAtlasInfo and ns.Call(C_Texture.GetAtlasInfo, name)
		known = type(info) == "table"
		atlasOK[name] = known
	end
	return known
end

-- A kind's look: atlas (or nil), file, colour (dimmed when the kind fell back to a brighter one).
local looks = {}
local function Look(kind)
	if looks[kind] then return looks[kind] end
	local spec, look = LOOKS[kind], nil
	for _, name in ipairs(spec.atlases) do
		if HasAtlas(name) then look = { atlas = name, file = LOOKS[spec.fallback or kind].file or LOOKS[KIND_NORMAL].file, color = WHITE } break end
	end
	if not look and spec.fallback then
		local base = Look(spec.fallback)
		look = { atlas = base.atlas, file = base.file, color = spec.dim and DIM or base.color }
	end
	if not look then look = { file = spec.file, color = WHITE } end
	looks[kind] = look
	return look
end
AQ.Look = Look

local function IconMarkup(kind)
	local look = Look(kind)
	local c = look.color
	if look.atlas then
		if c == DIM then return ("|A:%s:14:14:0:0:128:128:128|a "):format(look.atlas) end
		return ("|A:%s:14:14|a "):format(look.atlas)
	end
	local r = math.floor(c[1] * 255)
	return ("|T%s:14:14:0:0:64:64:0:64:0:64:%d:%d:%d|t "):format(look.file, r, r, r)
end

-- The client gives a title only once it has the quest's data; asked for once (report 2026-11-07: "lots of quests show
-- only a number" - they were asked for on hover only, too late for that tooltip).
local function TitleKnown(id)
	local title = Plain(ns.Call(C_QuestLog.GetTitleForQuestID, id), "string")
	if title and title ~= "" then return title end
	if not asked[id] and C_QuestLog.RequestLoadQuestByID then
		asked[id] = true
		ns.Call(C_QuestLog.RequestLoadQuestByID, id)
	end
	return nil
end
local function Title(id) return TitleKnown(id) or ("Quest " .. id) end
AQ.TitleKnown, AQ.Title = TitleKnown, Title
-- Every offer's title asked for ahead of the hover (the map's draw, the minimap's pins).
local function AskTitles(offers) for _, offer in ipairs(offers) do TitleKnown(offer.id) end end

local LOW_LEVEL, WALKS = "Low level", "Walks a path"
AQ.LOW_LEVEL, AQ.WALKS = LOW_LEVEL, WALKS
local function LevelColor(level)
	local color = level and level > 0 and ns.Call(GetQuestDifficultyColor, level)
	if type(color) == "table" and color.r then return color.r, color.g, color.b end
	return 1, 0.82, 0
end

-- The tooltip of a giver (map and minimap).
local function Tooltip(tooltip, data)
	tooltip:AddLine(data.title or GIVER, 1, 1, 1)
	local list = data.offers or {}
	for i, offer in ipairs(list) do
		if i > MAX_LINES then
			tooltip:AddLine(("and %d more"):format(#list - MAX_LINES), 0.52, 0.54, 0.57)
			break
		end
		local r, g, b = LevelColor(offer.level)
		-- ("Low level": the game's own word for a quest far under the character, Blizzard's trivial rule - report
		-- 20261224-051234: "...")
		local tag = offer.holiday and HolidayText(offer.holiday, offer.window) or offer.daily and "Daily" or offer.repeatable and "Repeatable"
			or offer.kind == KIND_TRIVIAL and LOW_LEVEL or ""
		local level = offer.level > 0 and ("[" .. offer.level .. "] ") or ""
		tooltip:AddDoubleLine(IconMarkup(offer.kind) .. level .. Title(offer.id), tag, r, g, b, 0.52, 0.54, 0.57)
	end
	-- the giver's locked quests, greyed with the lock (Modules/Guide/LockedQuests.lua; only while they are shown)
	local LQ = ns.LockedQuests
	if LQ and LQ.TooltipLines and data.key then LQ.TooltipLines(tooltip, data) end
	-- (a giver who walks: the path is drawn while his marker is pointed at, Patrols.lua; asked for here, at the hover,
	-- so no map draw reads the world data for it)
	local place, Patrols = data.place, ns.Patrols
	if place and Patrols and Patrols.Near and #Patrols.Near(data.title, place.mapID, place.x, place.y) > 0 then
		tooltip:AddLine(WALKS, 0.52, 0.54, 0.57)
	end
	tooltip:AddLine(" ")
	tooltip:AddLine("Click: guide me", 0.52, 0.54, 0.57)
end
AQ.Tooltip = Tooltip

-- A giver's row in a stack's tooltip (NavigationMap.lua Member; 0.99.624, the same report over Cork and Rigger
-- Gizelton's stack: "..." - the row named the quest in grey, without its
-- level): the giver, and his best quest as in his own tooltip - "[38] Gizelton Caravan" in the quest's difficulty
-- colour. tag (the stack's tracked face, "Tracked"): the giver under it, then every quest on a line of its own.
local function StackLines(tooltip, data, tag)
	local offers = data.offers or {}
	local first = offers[1]
	local icon = IconMarkup(first and first.kind or KIND_NORMAL)
	if tag or not first then
		tooltip:AddDoubleLine(icon .. (data.title or GIVER), tag or "", 1, 1, 1, 1, 0.82, 0)
		for i, offer in ipairs(offers) do
			if i > MAX_LINES then break end
			local r, g, b = LevelColor(offer.level)
			tooltip:AddLine("    " .. (offer.level > 0 and ("[" .. offer.level .. "] ") or "") .. Title(offer.id), r, g, b)
		end
		return
	end
	local r, g, b = LevelColor(first.level)
	local text = (first.level > 0 and ("[" .. first.level .. "] ") or "") .. Title(first.id)
	-- (the words too, as Blizzard's own quest lists write a quest far under the character: "... (low level)")
	if first.kind == KIND_TRIVIAL or first.kind == KIND_TRIVIAL_REPEAT then text = text .. " (low level)" end
	if #offers > 1 then text = text .. " +" .. (#offers - 1) end
	tooltip:AddDoubleLine(icon .. (data.title or GIVER), text, 1, 1, 1, r, g, b)
end
AQ.StackLines = StackLines

--------------------------------------------------------------------------------
-- The world map layer
--------------------------------------------------------------------------------

-- Map types with quest pins (Enum.UIMapType: Zone 3, Micro 5, Orphan 6; Blizzard's MapUtil.ShouldMapTypeShowQuests
-- leaves out the continent, world and cosmic maps). Dungeon maps: none of ours are inside.
local QUEST_MAP_TYPES = { [3] = true, [5] = true, [6] = true }
local function QuestMap(mapID)
	local info = mapID and ns.Call(C_Map.GetMapInfo, mapID)
	local mapType = type(info) == "table" and Plain(info.mapType, "number")
	return mapType ~= nil and QUEST_MAP_TYPES[mapType] == true, info
end

-- The spawns of one data map: { { key, x, y }, ... } (cached).
local spawnsOf = {}
function Spawns(uiMap)
	local known = spawnsOf[uiMap]
	if known then return known end
	local list = {}
	local text = Data and Data.pins and Data.pins[uiMap]
	if type(text) == "string" then
		for key, coords in text:gmatch("([no]%d+)=(%S+)") do
			-- (x and y in ten-thousandths of the map: Data/AvailableQuests.lua)
			for x, y in coords:gmatch("(%d+),(%d+)") do list[#list + 1] = { key = key, x = tonumber(x) / 10000, y = tonumber(y) / 10000 } end
		end
	end
	spawnsOf[uiMap] = list
	return list
end

-- Every spawn that falls on mapID: its own data map's, and the parent's and children's placed through world positions
-- (a spawn kept on a parent or child map shows here too). The six capitals are no children of their zones - their
-- parent is the continent - so a capital's givers show on the city's map and not on the zone's around it: the data
-- holds each on the map it stands in (build-availablequests.js, placeSpawn). Positions only; cached per map.
local placedOn, placedTries = {}, {} -- placedTries: incomplete builds per map (3 draws, then kept as it is)
local function SpawnsOn(mapID)
	local known = placedOn[mapID]
	if known then return known end
	local list = {}
	for _, s in ipairs(Spawns(mapID)) do list[#list + 1] = { key = s.key, x = s.x, y = s.y, mapID = mapID, sx = s.x, sy = s.y } end
	local others = {}
	local info = ns.Call(C_Map.GetMapInfo, mapID)
	local parent = type(info) == "table" and Plain(info.parentMapID, "number")
	if parent and parent > 0 and Data.pins[parent] then others[#others + 1] = parent end
	local children = ns.Call(C_Map.GetMapChildrenInfo, mapID)
	if type(children) == "table" then
		for _, child in ipairs(children) do
			local id = Plain(child.mapID, "number")
			if id and Data.pins[id] then others[#others + 1] = id end
		end
	end
	local complete = true
	for _, other in ipairs(others) do
		for _, s in ipairs(Spawns(other)) do
			local c, wx, wy = Nav.PlaceWorldPosition({ mapID = other, x = s.x, y = s.y })
			if c then
				local x, y = Nav.PlaceOnMap({ c = c, wx = wx, wy = wy }, mapID)
				if x then list[#list + 1] = { key = s.key, x = x, y = y, mapID = other, sx = s.x, sy = s.y } end
			else
				complete = false -- a map the client has not loaded yet (Navigation.lua): asked again next time
			end
		end
	end
	placedTries[mapID] = (placedTries[mapID] or 0) + 1
	if complete or placedTries[mapID] >= 3 then placedOn[mapID] = list end
	return list
end

-- One line for a giver's offers: the first quest's name (+N for the rest); the count only while no name is loaded yet.
local function OffersLine(offers)
	local first = offers[1] and TitleKnown(offers[1].id)
	if not first then return #offers == 1 and "1 quest" or (#offers .. " quests") end
	return #offers > 1 and (first .. " +" .. (#offers - 1)) or first
end

local seenOn = {} -- mapID -> { [spawn id] = true }: what was drawn the last time this map was (the fade-in's memory)
local function SpawnID(s) return s.key .. "@" .. s.mapID .. ":" .. s.sx .. ":" .. s.sy end

local function Provider(mapID)
	if not MapOn() or not Load() then return nil end
	local questMap = QuestMap(mapID)
	if not questMap then return nil end
	Running() -- (a holiday that began or ended since the last draw)
	local out = {}
	local before, now = seenOn[mapID], {}
	for _, s in ipairs(SpawnsOn(mapID)) do
		local offers = OffersAt(s.key, s.mapID)
		local picture, used = HolidayIcon(offers)
		local kind = BestKind(offers)
		if kind then
			AskTitles(offers)
			local look = Look(kind)
			local id = SpawnID(s)
			now[id] = true
			local title = GiverName(s.key) or GIVER
			out[#out + 1] = {
				x = s.x, y = s.y, title = title, atlas = look.atlas, icon = look.file, color = look.color,
				scale = (kind >= KIND_TRIVIAL and MAP_SIZE_LOW or MAP_SIZE) / 18,
				-- the quest's name, not its count (the user 2026-12-06, report 060221: "..."): a stack's row and the header show it; more than one: the first and +N
				lines = { OffersLine(offers) },
				ringIcon = picture, ringUsed = used, -- the holiday's small round picture at the "!"'s foot (NavigationMap.lua)
				offers = offers, tooltip = Tooltip, kind = "availableQuest", key = s.key,
				-- (0.99.624) a stack's row with the quest's level and colour; a giver with only low-level quests after the
				-- others in a stack (NavigationMap.lua ByPrio)
				stackLines = StackLines, low = kind >= KIND_TRIVIAL or nil,
				place = { mapID = s.mapID, x = s.sx, y = s.sy, title = title },
				-- became available since this map was last drawn (not the first draw of the map: everything is new then)
				arrive = before ~= nil and not before[id] or nil,
			}
		end
	end
	seenOn[mapID] = now
	return out
end
AQ.Provider = Provider

--------------------------------------------------------------------------------
-- The minimap
--------------------------------------------------------------------------------

AQ.QuestMap, AQ.SpawnsOn = QuestMap, SpawnsOn

local MM = ns.RaresMinimap
local spotsOf = {} -- continent -> { { key, north, west, place }, ... } (positions only)
local spotsTries, SPOTS_TRIES = {}, 20 -- incomplete builds per continent (about 2 s of minimap ticks) before one is kept
local function Spots(continent)
	local known = spotsOf[continent]
	if known then return known end
	local list = {}
	local complete = true
	for uiMap in pairs(Data.pins) do
		local mc = Nav.MapContinent(uiMap)
		if mc == nil then complete = false end -- not loaded yet (Navigation.lua): this list is asked again next time
		if mc == continent then
			for _, s in ipairs(Spawns(uiMap)) do
				local c, north, west = Nav.PlaceWorldPosition({ mapID = uiMap, x = s.x, y = s.y })
				if c == nil then complete = false end
				if c == continent then list[#list + 1] = { key = s.key, north = north, west = west, place = { mapID = uiMap, x = s.x, y = s.y } } end
			end
		end
	end
	-- kept once complete, or after a few tries (a map that never answers must not rebuild this every minimap tick)
	spotsTries[continent] = (spotsTries[continent] or 0) + 1
	if complete or spotsTries[continent] >= SPOTS_TRIES then spotsOf[continent] = list end
	return list
end

AQ.Spots = Spots

local layer, pins, used = nil, {}, 0

local function InInstance()
	local inside = IsInInstance()
	if issecret(inside) then return true end
	return inside and true or false
end

AQ.InInstance = InInstance

local function PinEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	Tooltip(GameTooltip, self.data)
	GameTooltip:Show()
end

local function PinClick(self)
	if self.data and Nav.PickData then Nav.PickData(self.data) end
end

local function Layer()
	if layer then return layer end
	layer = CreateFrame("Frame", nil, Minimap) -- unnamed (rulebook 8: minimap button sweepers)
	layer:SetAllPoints(Minimap)
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 4)
	layer:Hide()
	return layer
end

-- How far inside the rim (minimap units; negative: past it), by the shape of the quarter the point is in.
local function InsideBy(v, x, y)
	local round = v.shape[(x >= 0 and 2 or 1) + (y < 0 and 2 or 0)]
	if round then return v.r - math.sqrt(x * x + y * y) end
	return v.r - math.max(math.abs(x), math.abs(y))
end

local function PlacePin(spot, offers, kind, x, y, alpha)
	used = used + 1
	local pin = pins[used]
	if not pin then
		pin = CreateFrame("Button", nil, layer)
		pin:SetFrameLevel(layer:GetFrameLevel() + 2)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		pin:RegisterForClicks("LeftButtonUp")
		pin:SetScript("OnEnter", Guard(PinEnter))
		pin.aqTooltip = Guard(PinEnter) -- QUEST_DATA_LOAD_RESULT draws an open tooltip again
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		pin:SetScript("OnClick", Guard(PinClick))
		pins[used] = pin
	end
	if pin.kind ~= kind then
		pin.kind = kind
		local look = Look(kind)
		if look.atlas then pin.icon:SetAtlas(look.atlas) else pin.icon:SetTexture(look.file) end
		pin.icon:SetVertexColor(look.color[1], look.color[2], look.color[3])
		pin.size = kind >= KIND_TRIVIAL and MINI_SIZE_LOW or MINI_SIZE
	end
	local size = pin.size or MINI_SIZE
	if pin.drawnSize ~= size then pin.drawnSize = size pin:SetSize(size, size) end
	local ring, filled = HolidayIcon(offers)
	if pin.ringIcon ~= ring then
		pin.ringIcon = ring
		if ring then
			if not pin.ring then
				pin.ring = ns.Widgets.RingIcon(pin, 10, pin:GetFrameLevel() + 1)
				pin.ring:SetPoint("CENTER", pin, "BOTTOMRIGHT", 0, 3)
			end
			pin.ring:SetIcon(ring, filled)
		end
		if pin.ring then pin.ring:SetShown(ring ~= nil) end
	end
	AskTitles(offers)
	local title = GiverName(spot.key) or GIVER
	pin.data = { title = title, offers = offers, key = spot.key, minimap = true, place = { mapID = spot.place.mapID, x = spot.place.x, y = spot.place.y, title = title } }
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", layer, "CENTER", x, y)
	pin:SetAlpha(alpha)
	pin:Show()
end

local function HideAll()
	used = 0
	for _, pin in ipairs(pins) do pin:Hide() end
	if layer then layer:Hide() end
end

-- A quest of yours ready to turn in at a giver (0.99.380; report 20261204-053656: "..."): the game draws its own "?" on the minimap there and our bang lay on it. Such a giver's bang
-- is left off the minimap, so the turn-in shows; the world map still says what the giver offers. The turn-in places
-- are the client's (LogQuests.lua WorldPoints), read again at most every 2 s while the minimap pins are on.
local turnIns, turnInsAt = nil, 0
local TURNIN_NEAR = 10 -- yards
local function TurnInPoints()
	local now = GetTime()
	if turnIns and now - turnInsAt < 2 and now >= turnInsAt then return turnIns end
	turnInsAt = now
	turnIns = {}
	local LQ = ns.LogQuests
	local mapID = C_Map and C_Map.GetBestMapForUnit and ns.Plain(ns.Call(C_Map.GetBestMapForUnit, "player"), "number")
	if LQ and LQ.WorldPoints and mapID then
		for _, point in ipairs(LQ.WorldPoints(mapID)) do
			if point.poi == "turnin" then turnIns[#turnIns + 1] = point end
		end
	end
	return turnIns
end

local function DrawMinimap(shared)
	if not (MM and MM.View) or not MinimapOn() or InInstance() or not Load() then HideAll() return false end
	local v = (shared == true and MM.FrameView) and MM.FrameView() or MM.View()
	if not v then HideAll() return false end
	Layer()
	local Tk = ns.MinimapTick if Tk and Tk.Anchor then Tk.Anchor(layer, v, pins) end -- (where these pins are drawn from: the glide, MinimapTick.lua)
	Running() -- (a holiday that began or ended since the last draw)
	used = 0
	local reach = v.yards * 1.42
	for _, spot in ipairs(Spots(v.continent)) do
		local dn, dw = spot.north - v.north, spot.west - v.west
		if dn * dn + dw * dw <= reach * reach then
			local offers = OffersAt(spot.key, spot.place.mapID)
			local kind = BestKind(offers)
			if kind and ns.LogQuests and ns.LogQuests.NearPoint and ns.LogQuests.NearPoint(TurnInPoints(), v.continent, spot.north, spot.west, TURNIN_NEAR) then
				kind = nil -- (a turn-in of yours stands here: the game's own "?" keeps the spot)
			end
			if kind then
				local x, y = MM.Project(v, spot.north, spot.west)
				local inside = InsideBy(v, x, y)
				if inside >= 0 then PlacePin(spot, offers, kind, x, y, math.min(1, inside / EDGE_FADE)) end
			end
		end
	end
	for i = used + 1, #pins do pins[i]:Hide() end
	layer:SetShown(used > 0)
	return true
end
AQ.DrawMinimap = DrawMinimap
-- A turn-in of yours stands within TURNIN_NEAR yards of this world point (the game's own "?" is there on the minimap):
-- other minimap pins give it the spot too (Library Books, 0.99.411).
function AQ.TurnInNear(c, north, west)
	local LQ = ns.LogQuests
	return LQ and LQ.NearPoint and LQ.NearPoint(TurnInPoints(), c, north, west, TURNIN_NEAR) ~= nil or false
end

local Ticks = ns.MinimapTick
if Ticks then
	Ticks.Listen(function(shared, ended)
		if not MinimapOn() or InInstance() then return end
		DrawMinimap(shared and not ended)
	end, { on = function() return MinimapOn() end, walk = function() return MinimapOn() and not InInstance() end, every = 0.1 })
end

--------------------------------------------------------------------------------
-- Refresh
--------------------------------------------------------------------------------

-- Not QUEST_LOG_UPDATE: it fires on every objective tick and loot, and accepting, abandoning and turning in already have
-- their own events (review 0.99.61: each one re-read the character and closed a spread map stack while killing).
-- UPDATE_FACTION (every reputation gain from a kill) counts only once a quest with reputation rules was weighed.
-- QUEST_DATA_LOAD_RESULT: an asked-for title arrived (an open tooltip of ours is drawn again) or the server has no such
-- quest (its pins go).
local EVENTS = { "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "PLAYER_LEVEL_UP",
	"SKILL_LINES_CHANGED", "UPDATE_FACTION", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "MINIMAP_UPDATE_ZOOM",
	"QUEST_DATA_LOAD_RESULT", "LOADING_SCREEN_DISABLED" }
local events = CreateFrame("Frame")
local queued = false

-- One frame later (rulebook: never act inside the event): the character read again, the pins drawn again.
-- Others who read the same character (the locked quests): told after each new read is due, and when an asked-for
-- title arrives (fn(nil, questID)).
local listeners, alsoWanted = {}, {}
function AQ.OnReset(fn) listeners[#listeners + 1] = fn end
-- fn() -> true while another feature needs these events (the locked quests on the map or the minimap).
function AQ.AlsoWanted(fn) alsoWanted[#alsoWanted + 1] = fn end
local function Wanted()
	if MapOn() then return true end
	if QuestieLoaded() then return false end
	for _, fn in ipairs(alsoWanted) do
		local ok, yes = pcall(fn)
		if ok and yes then return true end
	end
	return false
end
AQ.Wanted = Wanted

local function Again()
	queued = false
	char, availCache, repSeen = nil, {}, false
	for _, fn in ipairs(listeners) do pcall(fn, true) end
	if Wanted() and Nav.RefreshPins then Nav.RefreshPins("availableQuests") end
	DrawMinimap()
end
local function Soon()
	if queued then return end
	queued = true
	C_Timer.After(0, Guard(Again))
end
AQ.Soon = Soon

events:SetScript("OnEvent", Guard(function(_, event, arg1, arg2)
	if event == "QUEST_DATA_LOAD_RESULT" then
		local id, ok = Plain(arg1, "number"), arg2
		if not (id and asked[id]) then return end -- not one of ours
		if ok == false then
			gone[id] = true
			Soon()
		else
			-- the title is here: a tooltip of ours open now is drawn again (its owner is a pin of ours)
			local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
			if owner and owner.aqTooltip then owner.aqTooltip(owner) end
			for _, fn in ipairs(listeners) do pcall(fn, nil, id) end
		end
		return
	end
	if event == "PLAYER_LEVEL_UP" then levelOverride = Plain(arg1, "number") end
	if event == "QUEST_TURNED_IN" then
		local id = Plain(arg1, "number")
		if id then turnedIn[id] = true end
	end
	if event == "UPDATE_FACTION" and not repSeen then return end
	if event == "ZONE_CHANGED_NEW_AREA" or event == "MINIMAP_UPDATE_ZOOM" then DrawMinimap() return end
	-- (0.99.134: when the loading screen lifts, for the map's warm-up: NavigationMap.lua Nav.LoadingScreen)
	if event == "LOADING_SCREEN_DISABLED" then
		if Nav.LoadingScreen then Nav.LoadingScreen(false) end
		return
	end
	Soon()
	-- (0.99.133: a loading screen: the map's layers read for the zone you are in and its neighbours while it still shows,
	-- after this layer's own read of the character, NavigationMap.lua Nav.Warm; no event of the map's own for it)
	if event == "PLAYER_ENTERING_WORLD" then
		if Nav.LoadingScreen then Nav.LoadingScreen(true) end
		if Nav.Warm then C_Timer.After(0.1, Guard(Nav.Warm)) end
	end
end))

function AQ.Refresh()
	events:UnregisterAllEvents()
	local on = Wanted()
	if on then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		char, availCache, repSeen = nil, {}, false
		for _, fn in ipairs(listeners) do pcall(fn, true) end
	end
	DrawMinimap()
	if Ticks then Ticks.Refresh() end
end
function AQ.Listening() return events:IsEventRegistered("QUEST_TURNED_IN") end -- docs/harness

-- The layer: in the map button's Quests group; its switch is the page's Available quests (one setting): unticked in the
-- menu, it leaves the menu as every layer whose feature is off does (the page turns it on again) - so with it off
-- nothing of ours is wanted on the map (Nav.MapWanted: off = free). Questie loaded: no layer and no menu entry.
Nav.AddLayer("availableQuests", "Available quests", Guard(Provider), { group = "Quests",
	feature = function() return MapOn() end,
	-- 0.99.142: the Show on the map tile hides the map's pins only (layers.availableQuests), never the feature itself:
	-- turning the tile off used to switch Available quests off on the page, minimap marks and all. The tile turned on
	-- while the feature is off turns the feature on too, so the tile always does what it shows.
	isShown = function()
		local db = Settings()
		return db ~= nil and db.availableQuests == true and not (type(db.layers) == "table" and db.layers.availableQuests == false)
	end,
	setShown = function(on)
		local db = Settings()
		if not db then return end
		if type(db.layers) ~= "table" then db.layers = {} end
		db.layers.availableQuests = on and true or false
		if on and db.availableQuests ~= true then ns.SetOption("navigation", "availableQuests", true) end
	end,
})

--------------------------------------------------------------------------------
-- /spookie probe quests
--------------------------------------------------------------------------------

local function Probe()
	local P = ns.Print
	P(("available quests probe: map layer %s, minimap %s, Questie %s, data %s"):format(tostring(MapOn()), tostring(MinimapOn()),
		tostring(QuestieLoaded()), Load() and (Data.build or "?") or "missing"))
	for _, name in ipairs({ "QuestNormal", "TrivialQuests", "QuestDaily", "questdaily-mainmap", "UI-QuestPoiRecurring-QuestBang" }) do
		P(("  atlas %s: %s  |A:%s:16:16|a"):format(name, HasAtlas(name) and "in the client" or "MISSING", name))
	end
	P(("  looks: normal %s, repeatable %s, trivial %s"):format(Look(KIND_NORMAL).atlas or Look(KIND_NORMAL).file,
		Look(KIND_REPEAT).atlas or Look(KIND_REPEAT).file, (Look(KIND_TRIVIAL).atlas or Look(KIND_TRIVIAL).file) .. (Look(KIND_TRIVIAL).color == DIM and " (dimmed)" or "")))
	-- Forever's own minimap tracking: does it draw quest givers ("!") near you already?
	local api = C_Minimap
	local count = api and Plain(ns.Call(api.GetNumTrackingTypes), "number") or 0
	local tracked = {}
	for i = 1, count do
		local info = ns.Call(api.GetTrackingInfo, i)
		if type(info) == "table" and info.name then
			local name = Plain(info.name, "string") or "?"
			if name:lower():find("quest") then tracked[#tracked + 1] = name .. (info.active and " (on)" or " (off)") end
		end
	end
	do
		local on = {}
		for holiday, w in pairs(Running()) do on[#on + 1] = HolidayText(holiday, w) end
		P(("  realm time %s, holidays on: %s"):format(tostring((RealmTime())), #on > 0 and table.concat(on, "; ") or "none"))
	end
	P("  minimap tracking with 'quest': " .. (#tracked > 0 and table.concat(tracked, ", ") or "none"))
	local c = Character()
	P(("  you: level %d, race %d, class %d, side %d, %d quests rewarded, %d in the log, trivial range %s"):format(c.level, c.race, c.cls, c.side,
		(function() local n = 0 for _ in pairs(c.done) do n = n + 1 end return n end)(), (function() local n = 0 for _ in pairs(c.log) do n = n + 1 end return n end)(),
		tostring(c.trivialRange)))
	local mapID = Plain(ns.Call(C_Map.GetBestMapForUnit, "player"), "number")
	if not mapID then P("  no map for you here") return end
	local questMap, info = QuestMap(mapID)
	local shown, givers = 0, 0
	local sample = {}
	if questMap and Load() then
		for _, s in ipairs(SpawnsOn(mapID)) do
			givers = givers + 1
			local offers = OffersAt(s.key, s.mapID)
			if #offers > 0 then
				shown = shown + 1
				if #sample < 5 then sample[#sample + 1] = (GiverName(s.key) or s.key) .. ": " .. Title(offers[1].id) .. (#offers > 1 and (" +" .. (#offers - 1)) or "") end
			end
		end
	end
	P(("  map %d %s (type %s): %d giver spawns, %d with a quest for you"):format(mapID, type(info) == "table" and tostring(info.name) or "?",
		type(info) == "table" and tostring(info.mapType) or "?", givers, shown))
	for _, line in ipairs(sample) do P("    " .. line) end
end
if ns.Slash and ns.Slash.Probe then
	ns.Slash.Probe("quests", Guard(Probe), "available quests: atlases, Forever's minimap tracking, what is pinned here", "questprobe")
end
