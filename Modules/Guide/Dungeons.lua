-- Guide > Dungeons: every dungeon's quests with what stands between you and them - finished, in your log, done
-- on another character, a prerequisite still open (and which one), too low a level - and an arrow to the next step.
--
-- Data: Data/Dungeons.lua (generated from the CMaNGOS classic database, see that file's header) and
-- Data/Forever.lua (the nine dungeons WoW: Forever adds, hand-curated from published guides with sources), whose
-- names, level ranges and entrances come from Data/Dungeons.lua's ForeverInstances (FOREVER in build-dungeons.js).
-- Forever has added and removed quests, so nothing is taken on faith: every quest's title is asked of the client
-- (C_QuestLog.GetTitleForQuestID after RequestLoadQuestByID), a quest the client does not know is shown as such,
-- and a title that differs from the database's is shown with the client's wording. A Forever quest whose id is
-- not known yet is information only: giver, place and arrow, but no done/open state.
-- Measured live (rulebook section 13): quest ids are the vanilla ids; IsQuestFlaggedCompleted and
-- IsQuestFlaggedCompletedOnAccount return real data; the client has no quest giver data of its own.
--
-- The page is drawn by this file (the options panel only hosts it, through its overlay slot): a scrolling list of
-- dungeons on the left, coloured by how they fit the character's level; the chosen dungeon's quests on the right;
-- under them the chosen quest's chain as a checklist, and the one button that points the arrow, saying where.

local _, ns = ...

local Style, Widgets = ns.Style, ns.Widgets
local MODULE_ID = "dungeons"
local db
local C = {} -- plain constants (C.NAME), one table so the main chunk stays well under Lua's 200 locals

-- The Looking For Group window's three tabs (DungeonsFinder.lua), each its own switch since 0.89.2: Dungeon quests
-- (groupFinderButton), Dungeon loot (lootTab) and For me (forMeTab). The quest data's events run while any is on.
local function AnyTabOn(settings)
	return settings ~= nil and (settings.groupFinderButton ~= false or settings.lootTab ~= false or settings.forMeTab ~= false)
end

-- Layout (docs/mockups/dungeons-page-v2.html, 2026-10-05, after "the text overlaps on the side - see Excavation
-- Site"). A dungeon row is three columns that never meet: the name from NAME_X, its New / Soon chip right after it,
-- and the level range in a fixed column at the right edge, aligned on its dash. The name is as wide as its text but
-- never wider than the room left before the chip and the range; past that it ends in "..." and the tooltip has it.
C.LIST_WIDTH, C.ROW, C.QUEST_ROW = 254, 24, 28 -- 254: "Excavation Site: Wetlands" whole in game (143 at 12, 2026-10-07)
C.NAME_X, C.COLUMN_GAP = 12, 8 -- name start; the least space between the name (or its chip) and the range
C.CHIP_W, C.CHIP_H, C.CHIP_GAP = 32, 14, 6 -- 32: "Soon" with 2 each side at the game's real widths (30 was tight)
C.RANGE_LOW, C.RANGE_DASH, C.RANGE_HIGH, C.RANGE_RIGHT = 15, 7, 15, 8 -- low | dash or "+" | high, then the edge
C.RANGE_W = C.RANGE_LOW + C.RANGE_DASH + C.RANGE_HIGH
C.QUEST_PAD, C.STATE_GAP, C.STATE_MAX, C.PART_GAP = 10, 10, 200, 6 -- quest rows: edges, title-to-state, state, part label
C.PLAN_HERE = 5 -- seconds: a plan stop this near is where the player stands (its ready pick-ups are taken now)
C.PLAN_AT = 15 -- yards: a plan stop this near the player is where the player stands
C.QUEST_W = ns.Panel.CONTENT - C.LIST_WIDTH - 12 -- the quest block, 1-unit border included
local page, dungeonRows, questRows, stepRows = nil, {}, {}, {}
local selected, selectedQuest = 1, nil
local clientTitle, unknownOnClient = {}, {} -- quest key -> title from the client / true when the client has no such quest
-- Quest key -> how many times the client has answered "no" (see NO_ANSWERS_TO_BELIEVE by the event handler).
local noAnswers = {}
local scan = { running = false, wanted = {}, pending = {} } -- the Forever quest id scan, see below; wanted: lower-case title -> quest key

local Guard = ns.Guard("dungeon guide")

--------------------------------------------------------------------------------
-- Data: the classic list and Forever's additions as one list, sorted by level
--------------------------------------------------------------------------------

local dungeons -- built once, on first use

local MySide = ns.MySide

local function AllDungeons()
	if dungeons then return dungeons end
	dungeons = {}
	for _, dungeon in ipairs(ns.Data.Dungeons or {}) do dungeons[#dungeons + 1] = dungeon end
	local instances = ns.Data.ForeverInstances or {}
	for _, dungeon in ipairs(ns.Data.ForeverDungeons or {}) do
		-- Name, level range and entrance (a world point, like the classic ones) from Data/Dungeons.lua's ForeverInstances.
		local instance = instances[dungeon.key]
		if instance then
			dungeon.name, dungeon.min, dungeon.max, dungeon.entrance = instance.name, instance.min, instance.max, instance.entrance
		end
		dungeon.min, dungeon.max = dungeon.min or 0, dungeon.max or 0
		-- Forever quests get a key of their own in ns.Data.Quests, so the rest of the file treats them like the others.
		local keys = {}
		for index, quest in ipairs(dungeon.quests or {}) do
			local key = dungeon.key .. ":" .. index
			quest.forever = true
			quest.done, quest.active = quest.done or {}, quest.active or {}
			ns.Data.Quests[key] = quest
			keys[index] = key
		end
		dungeon.quests = keys
		-- The quest before each one, from the available-quests data (Wowhead Forever's series): one of this dungeon
		-- becomes a chain link (its "before" note goes, the chain shows it); one elsewhere stays a note and blocks the
		-- quest until done (quest.needs). Earthen Echo said "Available" while Elder Knowledge, which drops inside, was
		-- not turned in (2026-11-08).
		-- A quest with no row there (the later dungeons) names its own in Data/Forever.lua (needs): seen in game, the same
		-- way (2026-11-12: Eye of Mugg said "Available" from 40; Krom'rosh gave it after It Is Time, Brother...).
		local AQ = ns.AvailableQuests
		for _, key in ipairs(keys) do
			local quest = ns.Data.Quests[key]
			local prev, listed = {}, {}
			for _, p in ipairs((AQ and AQ.Prev and quest.id and AQ.Prev(quest.id)) or {}) do
				if not listed[p] then listed[p] = true prev[#prev + 1] = p end
			end
			-- (2026-12-16: only where that data has no rule of its own - prev is "any one", so a second quest the data asks
			-- for as well would have counted as a choice)
			local also = AQ and AQ.Also and quest.id and AQ.Also(quest.id) or {}
			for _, p in ipairs(#prev == 0 and #also == 0 and quest.needs or {}) do
				if not listed[p] then listed[p] = true prev[#prev + 1] = p end
			end
			quest.needs = nil
			for _, p in ipairs(prev) do
				local linked
				for _, other in ipairs(keys) do
					local oq = ns.Data.Quests[other]
					if p > 0 and other ~= key and oq.id == p then
						table.insert(quest.done, other)
						for i = #(quest.before or {}), 1, -1 do
							if quest.before[i].title == oq.title then table.remove(quest.before, i) end
						end
						linked = true
					end
				end
				if not linked then
					quest.needs = quest.needs or {}
					table.insert(quest.needs, p)
				end
			end
			for _, p in ipairs(also) do
				local linked
				for _, other in ipairs(keys) do
					if other ~= key and ns.Data.Quests[other].id == p then table.insert(quest.done, other) linked = true end
				end
				if not linked then
					quest.needs = quest.needs or {}
					quest.needs.also = quest.needs.also or {}
					table.insert(quest.needs.also, p)
				end
			end
		end
		dungeons[#dungeons + 1] = dungeon
	end
	table.sort(dungeons, function(a, b)
		if a.min ~= b.min then return a.min < b.min end
		return a.name < b.name
	end)
	return dungeons
end

--------------------------------------------------------------------------------
-- Quest state
--------------------------------------------------------------------------------


-- The available-quests data's race and class answer for a quest id (AQ.Fits: true, false, nil = unknown), kept per
-- quest for this race and class: one answer is a plain find through the whole packed quest list.
local fitsFor, fitsOf = nil, {}
local function Fits(id)
	local AQ = ns.AvailableQuests
	if not (AQ and AQ.Fits) then return nil end
	local who = tostring((select(3, UnitRace("player")))) .. ":" .. tostring((select(3, UnitClass("player"))))
	if who ~= fitsFor then fitsFor, fitsOf = who, {} end
	local known = fitsOf[id]
	if known == nil then
		known = AQ.Fits(id)
		if known == nil then known = "unknown" end
		fitsOf[id] = known
	end
	if known == "unknown" then return nil end
	return known
end

-- key: the quest's key in ns.Data.Quests - a classic quest's id is its key (the record has no id field; until 0.99.95
-- only quest.id was read, so the race and two-class rules below never reached a classic quest).
local function ForMe(quest, key)
	if quest.class and quest.class ~= select(2, UnitClass("player")) then return false end
	-- Races and multi-class quests: this data has no races and one class at most; the available-quests data has both
	-- (report 2026-11-07: Compendium of the Fallen was listed for an Undead, who can never take it; the dungeon audit
	-- the same day: 12 race-limited and 8 two-class quests). Unknown quest there: not held against it. The side stays
	-- this data's (Wowhead lists The Royal Rescue for both sides; the Alliance has its own version).
	local id = quest.id or (type(key) == "number" and key) or nil
	if id and Fits(id) == false then return false end
	return quest.side == "B" or quest.side == MySide()
end

local function ClassName(token)
	return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token]) or (token:sub(1, 1) .. token:sub(2):lower())
end

-- Forever's own id of a classic quest, learned at its giver (data key -> id; DungeonPickup.lua learns it): an account
-- record outside profiles, SpookieUIDB.questAliases (the quest is the same on every character and profile; until the
-- review of 0.99.158 it sat in the module's settings and travelled with a profile - Aliases() moves such ones over).
local aliases

-- One walk's answers (Walk below; nil outside a walk). 0.99.158: one draw of the dungeon tree asks every dungeon's
-- quests three times (its section, its count, its mark), and each answer walked the chains again: the harness's group
-- finder tab ran past its 5 s watchdog. Anything these read that our own code changes - a client answer, a Forever id
-- found or learned, the id scan - forgets them (Unmemo); the quest log cannot change inside one walk (one Lua call).
local memo
local function Unmemo()
	if memo then for _, answers in pairs(memo) do wipe(answers) end end
end

-- The number the client knows the quest by: the vanilla id, or a Forever quest's id once found; nil until then.
-- 0.99.158: a classic quest Forever gives under an id of its own (report 20261118-184526: Mokvar, npc 230317, offers
-- the hunter's "..." as 84156, not 8914) answers with the id learned at its giver (aliases, by data
-- key: the eight class versions share one title).
local function QuestID(key)
	local alias = aliases and aliases[key]
	if type(alias) == "number" then return alias end
	if type(key) == "number" then return key end
	local quest = ns.Data.Quests[key]
	return quest and quest.id
end

local function Completed(key)
	local answers = memo and key ~= nil and memo.done
	if answers and answers[key] ~= nil then return answers[key] end
	local id = QuestID(key)
	local done = id ~= nil and C_QuestLog.IsQuestFlaggedCompleted(id) and true or false
	if answers then answers[key] = done end
	return done
end

local function OnQuest(key)
	local answers = memo and key ~= nil and memo.on
	if answers and answers[key] ~= nil then return answers[key] end
	local id = QuestID(key)
	local on = id ~= nil and C_QuestLog.IsOnQuest(id) and true or false
	if answers then answers[key] = on end
	return on
end

-- True when the quest in the log has at least one objective. Forever reports a quest without objectives (go there,
-- deliver this) complete the moment it is accepted (docs/research/dungeonjournal.md, "0-objective rule"), so only a
-- quest with objectives counts as finished by C_QuestLog.IsComplete. Unknown or secret: treated as having some.
local function HasObjectives(id)
	if not (C_QuestLog.GetQuestObjectives and id) then return true end
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
	if not ok or type(objectives) ~= "table" or issecretvalue(objectives) then return true end
	return #objectives > 0
end

-- A quest of the other faction, taken out of the data at login (ns.Data.PruneSide, Core.lua). A "done" or "active"
-- link to one is the other side's version of an alternative (Dead Man's Plea lists both In Search of Anthion quests):
-- never this character's to do, so it neither blocks nor stands in a chain.
local function OtherSide(key)
	local other = ns.Data.OtherSide
	return other ~= nil and other[key] == true
end

-- A Forever quest's quests before it that are not in its dungeon (AllDungeons): any one done (+id) or in the log
-- (-id) is enough.
-- also (2026-12-16): quests that must be turned in beside it, all of them.
local function NeedsMet(needs)
	if needs.also then
		for _, p in ipairs(needs.also) do if not C_QuestLog.IsQuestFlaggedCompleted(p) then return false end end
		if #needs == 0 then return true end
	end
	for _, p in ipairs(needs) do
		if p > 0 and C_QuestLog.IsQuestFlaggedCompleted(p) then return true end
		if p < 0 and C_QuestLog.IsOnQuest(-p) then return true end
	end
	return false
end

-- The quest before this one in its chain: the first "done" link of this character's side, or nil. Alternatives
-- (quest.any, Data/Dungeons.lua): the one this character has done, else the one in its log, else the first it can
-- take (the dungeon-set chain lists every class's version), else the first of its side.
local Previous
-- An alternative is this character's when it and what leads to it are (the dungeon-set chain: The Left Piece's own
-- step before is one class pair's, so a hunter's way in is another alternative).
-- 0.99.131: the depth goes along the whole walk (Previous used to start it again at 0 on every step, so chains of
-- alternatives branched without end: the harness's group finder tab timed out, and the client could hitch), and each
-- quest is judged once per walk (wayMemo, set by the outermost Previous; one being judged reads as fitting).
local wayMemo
local function WayFits(key, depth)
	if wayMemo and wayMemo[key] ~= nil then return wayMemo[key] end
	local record = ns.Data.Quests[key]
	local fits
	if not record or Completed(key) then fits = true
	elseif not ForMe(record, key) then fits = false
	elseif depth >= 12 then fits = true
	else
		-- (a quest met again on its own way - a loop in the data - counts as fitting, so the walk never goes round it)
		if wayMemo then wayMemo[key] = true end
		local before = Previous(record, depth + 1)
		fits = before == nil or WayFits(before, depth + 1)
	end
	if wayMemo then wayMemo[key] = fits end
	return fits
end
local function PreviousOf(quest, depth)
	local first, held, fits
	for _, previous in ipairs(quest and quest.done or {}) do
		if not OtherSide(previous) then
			if not quest.any or Completed(previous) then return previous end
			first = first or previous
			if not held and OnQuest(previous) then held = previous end
			if not fits and WayFits(previous, depth) then fits = previous end
		end
	end
	-- the one in the log before another that could be taken: its group lets only one be had (A Taste of Flame)
	return held or fits or first
end
function Previous(quest, depth)
	if wayMemo then return PreviousOf(quest, depth or 0) end
	wayMemo = {}
	local ok, result = pcall(PreviousOf, quest, depth or 0)
	wayMemo = nil
	if not ok then error(result, 0) end
	return result
end

-- One walk shares wayMemo (0.99.131): every Previous inside it judges each quest once; since 0.99.158 also the walk's
-- memo (above QuestID): each quest's state, done, in the log and superseded answers once per walk.
local function Walk(fn, ...)
	if wayMemo then return fn(...) end
	wayMemo, memo = {}, { state = {}, done = {}, on = {}, sup = {}, way = {} }
	local ok, a, b, c = pcall(fn, ...)
	wayMemo, memo = nil, nil
	if not ok then error(a, 0) end
	return a, b, c
end

-- The first thing still to do before quest `key` can be picked up: an open quest further up its chain, or nil.
local OpenPrerequisite
local function OpenPrerequisiteOf(key, seen)
	seen = seen or {}
	if seen[key] then return end
	seen[key] = true
	local quest = ns.Data.Quests[key]
	if quest and quest.any then
		-- alternatives: one done is enough (0.99.95: A Taste of Flame asked for both of two quests that exclude each other)
		local previous = Previous(quest)
		if previous and not Completed(previous) then return OpenPrerequisiteOf(previous, seen) or previous end
	else
		for _, previous in ipairs(quest and quest.done or {}) do
			if not OtherSide(previous) and not Completed(previous) then
				return OpenPrerequisiteOf(previous, seen) or previous
			end
		end
	end
	for _, needed in ipairs(quest and quest.active or {}) do
		if not OtherSide(needed) and not OnQuest(needed) and not Completed(needed) then
			return OpenPrerequisiteOf(needed, seen) or needed
		end
	end
end

function OpenPrerequisite(key) return Walk(OpenPrerequisiteOf, key) end

-- The chain that leads to a quest, oldest first, the quest itself last. Only the first "done" link of this
-- character's side is followed at each step (the database lists alternatives for a few quests; the chain shown is
-- the usual one).
local function ChainOf(key)
	local chain, seen, cursor = { key }, { [key] = true }, key
	while true do
		local quest = ns.Data.Quests[cursor]
		local previous = Previous(quest)
		if not previous or seen[previous] then break end
		seen[previous] = true
		table.insert(chain, 1, previous)
		cursor = previous
	end
	return chain
end
local function Chain(key) return Walk(ChainOf, key) end

local function Title(key)
	local quest = ns.Data.Quests[key]
	if clientTitle[key] or quest then return clientTitle[key] or quest.title or ("quest " .. tostring(key)) end
	-- A quest outside the dungeon data (a pre-quest the plan walks, 2026-12-07): the locked quests' title (the client's,
	-- else Data/QuestTitles.lua).
	local LQ = ns.LockedQuests
	if type(key) == "number" and LQ and LQ.Title then return LQ.Title(key) end
	return "quest " .. tostring(key)
end

-- state, short label, colour key

-- The quests that need this one (its key in their done or active list), built once.
local followups
local function Followups(key)
	if not followups then
		followups = {}
		for other, quest in pairs(ns.Data.Quests) do
			-- crumb: the breadcrumb that leads to it (no prerequisite since 0.99.95, still what comes before it)
			for _, list in ipairs({ quest.done or {}, quest.active or {}, quest.crumb and { quest.crumb } or {} }) do
				for _, before in ipairs(list) do
					followups[before] = followups[before] or {}
					table.insert(followups[before], other)
				end
			end
		end
	end
	return followups[key] or {}
end

-- A later part already taken or done: this one can no longer be picked up (2026-10-05: "Trouble in the Deeps
-- available, pick it up from Tsunaman - but he has no quest". It is a breadcrumb to The Essence of Aku'Mai, which
-- the game closes once that quest is taken or done; Wowhead Forever says so).
-- (A walk keeps each answer: true holds from any depth; false only for a call as deep or deeper than the one that
-- found it, which looked as far or farther.)
local function Superseded(key, depth)
	depth = depth or 0
	if depth > 6 then return false end
	local known = memo and memo.sup[key]
	if known == true then return true end
	if type(known) == "number" and depth >= known then return false end
	local found = false
	for _, later in ipairs(Followups(key)) do
		if Completed(later) or OnQuest(later) or Superseded(later, depth + 1) then found = true break end
	end
	if memo then
		if found then memo.sup[key] = true elseif type(known) ~= "number" or depth < known then memo.sup[key] = depth end
	end
	return found
end

-- The highest level the game still offers quest key at (the available-quests data, field 3), or nil when it has none.
-- No dungeon quest has one since 0.99.95: the cap on Forever's own was inferred from The New Plague's refusals at 33
-- and 40, which its prerequisite (A Recipe For Death) explains. Kept for a quest whose source states one.
local function MaxLevel(key)
	local AQ = ns.AvailableQuests
	local id = QuestID(key)
	return AQ and AQ.MaxLevel and type(id) == "number" and AQ.MaxLevel(id) or nil
end

-- The way to a quest that waits on quests outside its dungeon (quest.needs), as the map's locked quests walk it
-- (Modules/Guide/LockedQuests.lua LQ.Way: AvailableQuests' prev and condition, fewest steps left, then nearest) - the
-- same truth, not a copy. -> state ("locked" / "level" / "available" / nil: never for this character, or not known),
-- way. A walk keeps the answer (memo.way).
local function OutsideWay(key)
	local LQ = ns.LockedQuests
	local id = QuestID(key)
	if not (LQ and LQ.Way and type(id) == "number") then return nil end
	local answers = memo and memo.way
	local known = answers and answers[key]
	if known then return known[1], known[2] end
	local ok, state, way = pcall(LQ.Way, id)
	if not ok then state, way = nil, nil end
	-- A quest before it that Data/Forever.lua names (needs) and the available-quests data does not: the way to that one,
	-- then that one (any one of them will do).
	local quest = ns.Data.Quests[key]
	if state ~= "locked" and quest and quest.needs and not NeedsMet(quest.needs) then
		for _, p in ipairs(quest.needs) do
			local pid = math.abs(p)
			local okP, pState, pWay = pcall(LQ.Way, pid)
			if OnQuest(pid) or (okP and (pState == "locked" or pState == "available" or pState == "level")) then
				local steps = {}
				for _, s in ipairs(pState == "locked" and pWay and pWay.steps or {}) do steps[#steps + 1] = s end
				steps[#steps + 1] = { ids = { pid }, take = p < 0 or nil }
				state, way = "locked", { steps = steps }
				break
			end
		end
	end
	if answers then answers[key] = { state, way } end
	return state, way
end

-- A step of such a way is done: every quest of it handed in (a "take" step: in the log will do). The client's own
-- answers (Completed / OnQuest), fresher than the available-quests data's character read.
local function WayStepDone(step)
	for _, id in ipairs(step.ids) do
		if not (Completed(id) or (step.take and OnQuest(id))) then return false end
	end
	return true
end

-- The first quest to do before a quest that waits on one outside its dungeon: { id, title, giver (name or nil),
-- giverPlace, inLog } - or, with no way known, { title } from Data/Forever.lua's before note; nil when nothing is open.
-- (The user, 2026-12-07: the rows name the quest and who gives it - "..." -
-- never only "Needs an earlier quest".)
-- 0.99.611 (report 20261223-051212, at Woodwyrd on the Razorfen Downs plan with Rot and Regret in the log: "..."): a quest on the way that is itself a dungeon's
-- quest (Data/Dungeons.lua lists it under Maraudon) is done inside that dungeon. C.HomeDungeon(id) -> that dungeon.
-- The rows say so ("First: Rot and Regret - inside Maraudon"), and the plan picks the quest up but makes no "Do ...
-- here" stop at its giver (WalkOutside).
function C.HomeDungeon(id)
	for _, dungeon in ipairs(AllDungeons()) do
		for _, quest in ipairs(dungeon.quests or {}) do
			if quest == id then return dungeon end
		end
	end
end
local function OutsideFirst(key)
	local quest = ns.Data.Quests[key]
	if not (quest and quest.needs and not NeedsMet(quest.needs)) then return nil end
	local _, way = OutsideWay(key)
	for _, step in ipairs(way and way.steps or {}) do
		if not WayStepDone(step) then
			for _, id in ipairs(step.ids) do
				if not (Completed(id) or (step.take and OnQuest(id))) then
					local first = { id = id, title = Title(id), inLog = OnQuest(id) }
					local home = C.HomeDungeon(id)
					first.dungeon = home and home.name or nil
					if not first.inLog then
						local LQ = ns.LockedQuests
						local giver = LQ and LQ.Giver and LQ.Giver(id)
						if giver then first.giver, first.giverPlace, first.inside = giver.name, giver.place, giver.inside end
					end
					return first
				end
			end
		end
	end
	local note = quest and quest.before and quest.before[1]
	if note and note.title then return { title = note.title } end
	return nil
end

local function StateOf(key)
	local quest = ns.Data.Quests[key] -- nil for the other faction's quests (taken out at login)
	if quest and quest.forever and not quest.id then
		if scan.running then return "info", "Looking it up in the client...", "muted" end
		if scan.done then return "info", "Not found in this client", "muted" end
		return "info", "New in Forever", "warn"
	end
	if unknownOnClient[key] then return "unknown", "Not in this client", "muted" end
	if Completed(key) then return "done", "Done", "muted" end
	if OnQuest(key) then
		local id = QuestID(key)
		if HasObjectives(id) and C_QuestLog.IsComplete(id) then return "turnin", "Ready for turn-in", "accent" end
		return "active", "In your log", "accent"
	end
	if Superseded(key) then return "done", "Skipped: you have the next part", "muted" end
	-- The quest it leads to (its next part, or the quest it is a breadcrumb for) taken or done: the giver no longer
	-- has it (2026-11-08 "lots of dungeon quests I cannot take"; Tabetha's Task once Tiara of the Deep is taken).
	local AQ = ns.AvailableQuests
	local closedBy = AQ and AQ.ClosedBy and QuestID(key) and AQ.ClosedBy(QuestID(key))
	for _, later in ipairs(closedBy or {}) do
		if C_QuestLog.IsQuestFlaggedCompleted(later) or C_QuestLog.IsOnQuest(later) then
			return "done", "Skipped: you have the next part", "muted"
		end
	end
	-- Past the last level the game offers it at: never again for this character, whatever comes before it.
	local cap = MaxLevel(key)
	if cap and UnitLevel("player") > cap then return "closed", ("No longer offered above level %d"):format(cap), "muted" end
	local open = OpenPrerequisite(key)
	if open then
		-- The quests before this one in its chain (the chain ends with the quest itself, which is not counted: 0.56.0
		-- said "0 of 2 done" for An Unholy Alliance part 2, which needs only part 1).
		local chain, finished = Chain(key), 0
		for index = 1, #chain - 1 do if Completed(chain[index]) then finished = finished + 1 end end
		local before = math.max(1, #chain - 1)
		return "blocked", ("Needs %s (%d of %d done)"):format(before == 1 and "an earlier quest" or "earlier quests", finished, before), "warn"
	end
	if quest and quest.needs and not NeedsMet(quest.needs) then
		-- 2026-12-07: the quest to do first and who gives it (the page's row fits it to its column: FitState)
		local first = OutsideFirst(key)
		if first and first.dungeon then return "blocked", "First: " .. first.title .. " - inside " .. first.dungeon, "warn" end
		if first and first.inLog then return "blocked", "Finish first: " .. first.title, "warn" end
		if first then return "blocked", "First: " .. first.title .. (first.giver and (" · " .. first.giver) or ""), "warn" end
		return "blocked", "Needs an earlier quest", "warn"
	end
	if quest and UnitLevel("player") < (quest.min or 0) then return "level", ("Level %d+"):format(quest.min), "muted" end
	-- A quest well above the character's level is Available all the same: whatever the game lets you take, you take
	-- before the run - the group that clears the dungeon clears its hard quests too (the user, 2026-10-06: "...". 0.59-0.63.1 had a "Too high for now" state, 3 levels up).
	if C_QuestLog.IsQuestFlaggedCompletedOnAccount and C_QuestLog.IsQuestFlaggedCompletedOnAccount(QuestID(key)) then
		return "available", "Available (done on another character)", "text"
	end
	return "available", "Available", "text"
end
local function State(key)
	if not (memo and key ~= nil) then return StateOf(key) end
	local known = memo.state[key]
	if not known then
		known = { StateOf(key) }
		memo.state[key] = known
	end
	return known[1], known[2], known[3]
end

-- A place the arrow can take, from a quest giver or hand-in record: world coordinates from the database, or map
-- coordinates from a guide. nil for something inside the dungeon or without a place.
-- The arrow's title is the NPC (2026-10-05: "nothing says exactly where the quest giver is - I want it to say Dalar
-- Dawnweaver and then the location"), the quest and the zone with coordinates go in its note.
local function PlaceOf(who, title, note)
	if not who or who.inside then return end
	local place
	-- The height too: the route tells the Undercity (below ground) from the ruins above it by it (Varimathras lost
	-- it in 0.53.6 and was routed "Elevator up" from the courtyard, 2026-10-05).
	if who.c and who.x then place = { c = who.c, wx = who.x, wy = who.y, wz = who.z }
	elseif who.map and who.x then place = { mapID = who.map, x = who.x, y = who.y } end
	if not place then return end
	place.title = who.name or title
	local where = ns.Nav.PlaceText and ns.Nav.PlaceText(place)
	local lines = {}
	for _, part in ipairs({ title, note, where }) do
		if type(part) == "string" and part ~= "" then lines[#lines + 1] = part end
	end
	place.note = table.concat(lines, "\n")
	place.where = where
	-- An NPC (not an object, not a mob that drops it): the target button near it (Modules/Guide/Rares.lua).
	if who.kind == "npc" and not who.drop and type(who.name) == "string" then place.npc = { name = who.name, id = who.id, role = title } end
	return place
end

local function Where(who)
	if not who then return "an item or an event" end
	if who.kind == "item" then return "the item " .. (who.name or "?") end -- Data/Dungeons.lua: start.kind "item"
	local text = (who.drop and "drops from " or "") .. (who.name or "?")
	if who.inside then text = text .. " (inside the dungeon" .. (who.near and (": " .. who.near) or "") .. ")"
	elseif who.near then text = text .. " (" .. who.near .. ")" end
	return text
end

-- NPCs of a quest's "via" step (talk to them before the hand-in, e.g. Sputtervalve for The Glowing Shard) this
-- character has talked to, by NPC id. Set on GOSSIP_SHOW from the NPC's GUID.
local function ViaSeen(via)
	local key = ns.CharacterKey()
	db.viaSeen = db.viaSeen or {}
	db.viaSeen[key] = db.viaSeen[key] or {}
	if via == nil then return db.viaSeen[key] end
	return db.viaSeen[key][via.id] == true
end

-- The via step is still ahead while the quest is in the log (to hand in or not) and its NPC has not been talked to.
local function ViaOpen(quest, state)
	return quest.via ~= nil and (state == "turnin" or state == "active") and not ViaSeen(quest.via)
end

-- The dungeon whose instance map is c (a quest giver or drop "inside" carries the instance's map as its c).
local function DungeonOfMap(c)
	if c == nil then return nil end
	for _, dungeon in ipairs(AllDungeons()) do
		if dungeon.map == c then return dungeon end
	end
end

-- How a quest starts, short, for chain lists: "drops from Charlga Razorflank (inside)", "Varimathras", "an item or an
-- event".
local function StartWords(quest)
	local start = quest and quest.start
	if not start then return "an item or an event" end
	if start.kind == "item" then return "the item " .. (start.name or "?") end
	local text = (start.drop and "drops from " or "") .. (start.name or "?")
	if start.inside then text = text .. " (inside)" end
	return text
end

local EntranceOf -- below (the dungeon entrance, for a chain that starts inside a dungeon)

-- What to do first for a quest that waits on an earlier one, in plain words, and where the arrow goes for it
-- (2026-10-05: the user ran to Varimathras for An Unholy Alliance part 2 and he had nothing - part 1 drops from
-- Charlga Razorflank inside Razorfen Kraul). { title = "...", how = "it starts from an item that drops from
-- Charlga Razorflank inside Razorfen Kraul", place = the dungeon's entrance or the first giver, open = quest key };
-- nil when nothing is open before it.
local function FirstStep(key)
	local open = OpenPrerequisite(key)
	if not open then
		-- Waiting on a quest outside its dungeon (quest.needs, 2026-12-07): the locked quests' first step, by name and giver.
		local quest = ns.Data.Quests[key]
		if not (quest and quest.needs and not NeedsMet(quest.needs)) then return nil end
		local first = OutsideFirst(key)
		if not first then return nil end
		local what = ("\"%s\""):format(first.title)
		local step = { title = ("Do %s first"):format(what), outside = first.id }
		if first.inLog then
			step.how, step.text = "it is in your log: finish it", ("Finish %s (in your log)"):format(what)
		elseif first.giver and first.inside then
			step.how, step.text = ("pick it up from %s inside %s"):format(first.giver, first.inside), ("Pick up %s from %s inside %s"):format(what, first.giver, first.inside)
		elseif first.giver then
			step.how, step.text = "pick it up from " .. first.giver, ("Pick up %s from %s"):format(what, first.giver)
			if first.giverPlace then
				local place = {}
				for k, v in pairs(first.giverPlace) do place[k] = v end
				place.title = first.giver
				place.note = ("%s\nStart of the chain: %s"):format(first.title, first.giver)
				step.place = place
			end
		else
			step.how, step.text = "an earlier quest", ("Do %s first"):format(what)
		end
		return step
	end
	local first = ns.Data.Quests[open]
	local title, chain = Title(open), Chain(key)
	local step = { open = open }
	-- what: "part 1" (same title as the quest) or the earlier quest's own name, in quotes.
	local what
	if title == Title(key) then
		-- Counted among the chain's quests of this title only, as the rows' "part N of M" are.
		local part, count = 1, 0
		for _, chainKey in ipairs(chain) do
			if Title(chainKey) == title then count = count + 1 end
			if chainKey == open then part = math.max(1, count) end
		end
		what = ("part %d"):format(part)
	else
		what = ("\"%s\""):format(title)
	end
	step.title = ("Do %s first"):format(what)
	-- step.text: the one plain sentence the LFG panel shows ("Kill Charlga Razorflank inside Razorfen Kraul for the
	-- item that starts part 1"); step.how: the same, as a clause after step.title (the options page).
	if OnQuest(open) then
		step.how = "it is in your log: finish it"
		step.text = ("Finish %s (in your log)"):format(what)
		return step
	end
	local start = first and first.start
	if not start then
		step.how = "it starts from an item or an event"
		step.text = ("%s starts from an item or an event"):format((what:gsub("^%l", string.upper)))
		return step
	end
	if start.kind == "item" then
		step.how = "it starts from the item " .. (start.name or "?")
		step.text = ("%s starts from the item %s"):format((what:gsub("^%l", string.upper)), start.name or "?")
		return step
	end
	local name = start.name or "?"
	if start.inside then
		local dungeon = DungeonOfMap(start.c)
		local inside = dungeon and (" inside " .. dungeon.name) or " inside a dungeon"
		step.how = (start.drop and "it starts from an item that drops from " or "it starts at ") .. name .. inside
		step.text = start.drop and ("Kill %s%s for the item that starts %s"):format(name, inside, what)
			or ("Pick up %s from %s%s"):format(what, name, inside)
		step.place = dungeon and EntranceOf(dungeon) or nil
		return step
	end
	step.place = PlaceOf(start, title, "Start of the chain: " .. Where(start))
	step.how = (start.drop and "it starts from an item that drops from " or "pick it up from ") .. name
	step.text = start.drop and ("Kill %s for the item that starts %s"):format(name, what) or ("Pick up %s from %s"):format(what, name)
	return step
end

-- What the quest asks you to kill or loot first (Data/Dungeons.lua targets) and where: the target record, a place
-- for the map and the arrow (its own spot outside; the entrance of the dungeon it is in), that dungeon (nil outside).
-- 2026-10-06: An Unholy Alliance part 2 in the log showed Varimathras and the Undercity, the work being Ambassador
-- Malcin by Razorfen Downs.
local function Target(key)
	local quest = ns.Data.Quests[key]
	local target = quest and quest.targets and quest.targets[1]
	if not target then return nil end
	if target.inside then
		local dungeon = DungeonOfMap(target.c)
		return target, dungeon and EntranceOf(dungeon) or nil, dungeon
	end
	local what = target.item and ("Loot " .. target.item .. " from " .. (target.name or "?")) or ("Kill " .. (target.name or "?"))
	return target, PlaceOf(target, Title(key), what), nil
end

-- Where the arrow should send you for this quest right now: a place, or nil and the reason in words.
local function NextStep(key)
	local quest = ns.Data.Quests[key]
	if not quest then return nil, "Nothing to point at." end -- the other faction's (taken out at login)
	local state = State(key)
	if ViaOpen(quest, state) then
		return PlaceOf(quest.via, Title(key), "Talk to " .. Where(quest.via) .. " first, then turn in to " .. Where(quest.finish)), nil
	end
	if state == "turnin" then return PlaceOf(quest.finish, Title(key), "Turn in to " .. Where(quest.finish)), nil end
	if state == "blocked" then
		-- Never the giver of a quest that cannot be had yet: the first step of its chain (the dungeon's entrance when
		-- that step starts inside one).
		local first = FirstStep(key)
		if first and first.place then return first.place end
		return nil, first and (first.title .. ": " .. first.how .. ".") or "Earlier quests first."
	end
	if state == "available" or state == "level" or state == "info" then
		if quest.start and quest.start.inside then return nil, Where(quest.start) .. "." end
		if not quest.start then return nil, "Started by an item or an event, not by an NPC." end
		if quest.start.kind == "item" then return nil, "Starts from the item " .. (quest.start.name or "?") .. ", not from an NPC." end
		local place = PlaceOf(quest.start, Title(key), "Quest giver: " .. Where(quest.start))
		if place then return place end
		return nil, "The quest giver's place is not known."
	end
	if state == "active" then
		-- Nothing to do but hand it in (a delivery): the arrow goes to whoever takes it.
		if not HasObjectives(QuestID(key)) and quest.finish and not quest.finish.inside then
			local place = PlaceOf(quest.finish, Title(key), "Turn in to " .. Where(quest.finish))
			if place then return place end
		end
		-- Its target: where it stands, or the entrance of the dungeon it is in.
		local _, place = Target(key)
		if place then return place end
		return nil, "In your log: the objectives are inside the dungeon."
	end
	if state == "done" then return nil, "Already done on this character." end
	if state == "closed" then return nil, (select(2, State(key))) .. "." end
	return nil, "Nothing to point at."
end

-- Asks the client about every quest of a dungeon; answers arrive as QUEST_DATA_LOAD_RESULT.
local function VerifyWithClient(dungeon)
	for _, key in ipairs(dungeon.quests) do
		local id = QuestID(key)
		if id and not OtherSide(key) and not clientTitle[key] and not unknownOnClient[key] then
			local title = C_QuestLog.GetTitleForQuestID(id)
			if title then clientTitle[key] = title elseif C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(id) end
		end
	end
end

--------------------------------------------------------------------------------
-- Forever quest ids
--
-- No database has them, but the client does: it answers RequestLoadQuestByID for every id it knows. All of Forever's
-- new quests sit in 90000-99999 (rulebook section 13), so the first time the page opens the whole range is asked
-- for, 50 ids per tick, about a minute in all; a title that equals one of Data/Forever.lua's quest titles gives
-- that quest its id. Found ids are kept in the settings, so later sessions skip this.
--------------------------------------------------------------------------------

-- 50 ids per 0.3 s, about a minute: at 250 per 0.15 s the launch server (2026-11-05) left most requests unanswered and
-- said "no" to quests it knows (SpookieProbe 0.16.0 questscan).
C.SCAN_FROM, C.SCAN_TO, C.SCAN_BATCH, C.SCAN_PAUSE = 90000, 99999, 50, 0.3

-- The event handler's lookups (see Lookups below): a quest given its id makes them again.
local keysByID, viaNPCs

local function RememberID(key, id)
	local quest = ns.Data.Quests[key]
	quest.id = id
	keysByID = nil
	Unmemo()
	db.foreverIDs = db.foreverIDs or {}
	db.foreverIDs[quest.title] = id
end

local function ApplySavedIDs()
	Unmemo()
	for _, dungeon in ipairs(AllDungeons()) do
		for _, key in ipairs(dungeon.quests or {}) do
			local quest = ns.Data.Quests[key]
			if quest and quest.forever and not quest.id and db.foreverIDs and db.foreverIDs[quest.title] then quest.id = db.foreverIDs[quest.title] keysByID = nil end
		end
	end
end

local function TitleMatches(questID, title)
	local key = scan.wanted[title:lower()]
	if key and not ns.Data.Quests[key].id then RememberID(key, questID) end
end

local scanEvents = CreateFrame("Frame")
scanEvents:SetScript("OnEvent", function(_, _, questID, success)
	if not scan.pending[questID] then return end
	scan.pending[questID] = nil
	if success then
		local title = C_QuestLog.GetTitleForQuestID(questID)
		if title then TitleMatches(questID, title) end
	end
end)

local RefreshQuests -- below

-- A scan that ran to its end is not run again on the same game build (performance audit 2026-10-11 item 14: one quest
-- in the data has no id on Forever, so every session asked the client for about 10,000 ids). The build it ran on is a
-- record (ns.RECORDS.foreverScanBuild): a new build may bring the missing quest, so it scans again then.
local function ClientBuild()
	local _, build = GetBuildInfo()
	return build
end

local function ScanForeverIDs()
	if scan.running or scan.done then return end
	Unmemo()
	local build = ClientBuild()
	if db and build and db.foreverScanBuild == build then
		scan.done = true
		return
	end
	scan.wanted = {}
	local missing = 0
	for _, dungeon in ipairs(AllDungeons()) do
		for _, key in ipairs(dungeon.quests or {}) do
			local quest = ns.Data.Quests[key]
			if quest and quest.forever and not quest.id then
				scan.wanted[quest.title:lower()] = key
				missing = missing + 1
			end
		end
	end
	if missing == 0 or not (C_QuestLog.RequestLoadQuestByID and C_QuestLog.GetTitleForQuestID) then
		scan.done = true
		return
	end
	scan.running = true
	scanEvents:RegisterEvent("QUEST_DATA_LOAD_RESULT")
	local nextID = C.SCAN_FROM
	local function Step()
		local last = math.min(C.SCAN_TO, nextID + C.SCAN_BATCH - 1)
		for id = nextID, last do
			local title = C_QuestLog.GetTitleForQuestID(id)
			if title and title ~= "" then
				TitleMatches(id, title)
			else
				scan.pending[id] = true
				C_QuestLog.RequestLoadQuestByID(id)
			end
		end
		nextID = last + 1
		if nextID <= C.SCAN_TO then
			C_Timer.After(C.SCAN_PAUSE, Step)
		else
			C_Timer.After(2, function()
				scanEvents:UnregisterAllEvents()
				scan.running, scan.done, scan.pending = false, true, {}
				Unmemo()
				if db and build then db.foreverScanBuild = build end
				RefreshQuests()
			end)
		end
	end
	Step()
end

--------------------------------------------------------------------------------
-- How a dungeon fits the character: "now" (in its range), "soon" (below it), "past" (outgrown), "locked"
--------------------------------------------------------------------------------

local function Fit(dungeon)
	if dungeon.forever and not dungeon.open then return "locked" end
	local level = UnitLevel("player")
	if dungeon.max > 0 and level > dungeon.max then return "past" end
	if level >= dungeon.min then return "now" end
	return "soon"
end

-- The level text takes the game's own quest-difficulty colour for the dungeon's first level (grey when outgrown).
local function LevelColor(dungeon)
	local fit = Fit(dungeon)
	if fit == "past" or fit == "locked" then return Style.Color("muted") end
	if GetQuestDifficultyColor then
		local ok, color = pcall(GetQuestDifficultyColor, dungeon.min)
		if ok and type(color) == "table" and color.r then return color.r, color.g, color.b end
	end
	return Style.Color("text")
end

-- "Level 17-26", "Level 50+", "Level 60".
local function LevelRange(dungeon)
	if dungeon.max > 0 and dungeon.max ~= dungeon.min then return ("Level %d-%d"):format(dungeon.min, dungeon.max) end
	if dungeon.max > 0 then return "Level " .. dungeon.min end
	return ("Level %d+"):format(dungeon.min)
end

--------------------------------------------------------------------------------
-- Dungeon maps: only if this client ships them (found by name, never by a hard-coded id)
--------------------------------------------------------------------------------

local dungeonMapIDs, mapWindow

local function FindDungeonMaps()
	if dungeonMapIDs then return end
	dungeonMapIDs = {}
	local byName = {}
	for _, root in ipairs({ 946, 947 }) do
		local ok, children = pcall(C_Map.GetMapChildrenInfo, root, Enum.UIMapType.Dungeon, true)
		for _, info in ipairs(ok and children or {}) do
			byName[info.name] = byName[info.name] or info.mapID
		end
	end
	for index, dungeon in ipairs(AllDungeons()) do
		local mapID = byName[dungeon.name] or byName[(dungeon.name:gsub("^The ", ""))]
		if mapID then
			local ok, textures = pcall(C_Map.GetMapArtLayerTextures, mapID, 1)
			if ok and textures and #textures > 0 then dungeonMapIDs[index] = mapID end
		end
	end
end

local function ShowDungeonMap(index)
	local mapID = dungeonMapIDs[index]
	if not mapID then return end
	if not mapWindow then
		mapWindow = CreateFrame("Frame", "SpookieUIDungeonMap", UIParent)
		mapWindow:SetFrameStrata("FULLSCREEN_DIALOG")
		mapWindow:SetFrameLevel(400)
		mapWindow:SetPoint("CENTER")
		mapWindow:EnableMouse(true)
		mapWindow:SetMovable(true)
		mapWindow:RegisterForDrag("LeftButton")
		mapWindow:SetScript("OnDragStart", mapWindow.StartMoving)
		-- 0.97.8: a panel beside Blizzard's (UI/PanelSlots.lua) until it is dragged; then it keeps that place for the
		-- session (it has no saved place).
		mapWindow:SetScript("OnDragStop", function(self)
			self:StopMovingOrSizing()
			self.dragged = true
		end)
		ns.PanelSlots.Add(mapWindow, { managed = function() return not mapWindow.dragged end })
		tinsert(UISpecialFrames, "SpookieUIDungeonMap")
		Style.Solid(mapWindow, "BACKGROUND", "bg"):SetAllPoints()
		Style.Border(mapWindow, "line")
		mapWindow.title = Style.Text(mapWindow, 13, "text")
		mapWindow.title:SetPoint("TOPLEFT", 12, -10)
		mapWindow.close = Widgets.Button(mapWindow, "Close", function() mapWindow:Hide() end)
		mapWindow.close:SetPoint("TOPRIGHT", -8, -6)
		mapWindow.floor = Widgets.Button(mapWindow, "Next floor", function() mapWindow.ShowFloor(mapWindow.floorIndex % #mapWindow.floors + 1) end)
		mapWindow.floor:SetPoint("RIGHT", mapWindow.close, "LEFT", -6, 0)
		mapWindow.canvas = CreateFrame("Frame", nil, mapWindow)
		mapWindow.canvas:SetPoint("TOPLEFT", 10, -36)
		mapWindow.tiles = {}
		function mapWindow.ShowFloor(floorIndex)
			mapWindow.floorIndex = floorIndex
			local floorMap = mapWindow.floors[floorIndex]
			local layer = C_Map.GetMapArtLayers(floorMap)[1]
			local textures = C_Map.GetMapArtLayerTextures(floorMap, 1)
			local columns = math.ceil(layer.layerWidth / layer.tileWidth)
			local scale = 720 / layer.layerWidth
			mapWindow.canvas:SetSize(layer.layerWidth * scale, layer.layerHeight * scale)
			mapWindow:SetSize(layer.layerWidth * scale + 20, layer.layerHeight * scale + 46)
			for i, fileID in ipairs(textures) do
				local tile = mapWindow.tiles[i] or mapWindow.canvas:CreateTexture(nil, "ARTWORK")
				mapWindow.tiles[i] = tile
				local column, row = (i - 1) % columns, math.floor((i - 1) / columns)
				tile:SetTexture(fileID)
				tile:SetSize(layer.tileWidth * scale, layer.tileHeight * scale)
				tile:ClearAllPoints()
				tile:SetPoint("TOPLEFT", column * layer.tileWidth * scale, -row * layer.tileHeight * scale)
				tile:Show()
			end
			for i = #textures + 1, #mapWindow.tiles do mapWindow.tiles[i]:Hide() end
			local info = C_Map.GetMapInfo(floorMap)
			mapWindow.title:SetText(("%s  (%d/%d)"):format(info and info.name or "", floorIndex, #mapWindow.floors))
			mapWindow.floor:SetShown(#mapWindow.floors > 1)
		end
	end
	-- A dungeon with several floors is a map group; its members are the floors.
	local floors = { mapID }
	local groupID = C_Map.GetMapGroupID(mapID)
	local members = groupID and C_Map.GetMapGroupMembersInfo(groupID)
	if members and #members > 0 then
		floors = {}
		for _, member in ipairs(members) do floors[#floors + 1] = member.mapID end
	end
	mapWindow.floors = floors
	mapWindow.ShowFloor(1)
	ns.PanelSlots.Place(mapWindow) -- its slot for this map's size (another dungeon's map can be wider)
	mapWindow:Show()
end

-- Dungeon entrances as the client knows them (C_EncounterJournal.GetDungeonEntrancesForMap on every map under
-- Azeroth), read-only, as a fallback for an instance whose data has no entrance yet (Forever's unplaced dungeons in
-- Data/Dungeons.lua's ForeverInstances). Measured empty on Forever's zone maps so far (rulebook section 13).
local clientEntrances -- lower-case dungeon name -> { mapID, x, y, name }

local function ClientEntrances()
	if clientEntrances then return clientEntrances end
	clientEntrances = {}
	if not (C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap and C_Map.GetMapChildrenInfo) then return clientEntrances end
	local ok, maps = pcall(C_Map.GetMapChildrenInfo, 947, nil, true)
	for _, info in ipairs(ok and maps or {}) do
		local okList, list = pcall(C_EncounterJournal.GetDungeonEntrancesForMap, info.mapID)
		for _, entrance in ipairs(okList and list or {}) do
			if type(entrance.name) == "string" and entrance.position then
				local x, y = entrance.position:GetXY()
				local name = entrance.name:lower()
				if not clientEntrances[name] then clientEntrances[name] = { mapID = info.mapID, x = x, y = y, name = entrance.name, atlas = entrance.atlasName } end
			end
		end
	end
	return clientEntrances
end

-- The portal as a place: the client's, else the data file's.
local function PortalOf(dungeon)
	-- The data file's position first: it is a world point, so it lands on Forever's own zone maps (Westfall is
	-- 1436 here). The client's entrance list is keyed to the retail maps (Westfall 52), which Forever never shows
	-- (/spookie map, 2026-09-29: the dungeons layer gave 0 pins on 1436), so it is only the fallback.
	local fromData = PlaceOf(dungeon.entrance, dungeon.name, "Dungeon entrance")
	if fromData then return fromData end
	local known = ClientEntrances()[dungeon.name:lower()] or ClientEntrances()[(dungeon.name:gsub("^The ", "")):lower()]
	if known then
		-- Kept as a world point too: a point of one map only shows on that exact map (the user, 2026-09-29: no
		-- Deadmines pin), while the world point lands on the zone, the continent and any other map that covers it.
		local place = { mapID = known.mapID, x = known.x, y = known.y, title = dungeon.name, note = "Dungeon entrance" }
		local ok, c, wx, wy = pcall(ns.Nav.PlaceWorldPosition, place)
		if ok and c and wx then place.c, place.wx, place.wy = c, wx, wy end
		return place
	end
end

-- Cave dungeons (Data/Dungeons.lua's mouth): the portal lies deep inside a cave, so the pin and the arrow go to the
-- cave's mouth, and to the portal only once the player is in the cave - indoors and within INSIDE_YARDS of the portal
-- (the user, 2026-10-03: the Deadmines pin at the mine mouth in Moonbrook, "..."). The mouth is a point of a zone map, turned into a world point by the game, so it lands on the zone
-- and the continent map like the portal does.
local INSIDE_YARDS = 250
local mouthWorld = {} -- dungeon -> { c, wx, wy }; a lookup that gives nothing is asked again next time

local function MouthWorld(dungeon)
	local mouth = dungeon.mouth
	if not mouth then return end
	local known = mouthWorld[dungeon]
	if known then return known end
	local ok, c, wx, wy = pcall(ns.Nav.PlaceWorldPosition, { mapID = mouth.uiMap, x = mouth.x, y = mouth.y })
	if ok and c and wx then
		known = { c = c, wx = wx, wy = wy }
		mouthWorld[dungeon] = known
		return known
	end
end

-- True when the player is in the cave in front of this portal: indoors, on its continent, close to it.
local function InCave(portal)
	if not IsIndoors then return false end
	local ok, indoors = pcall(IsIndoors)
	if not ok or indoors ~= true then return false end
	local distance = ns.Nav.Measure(portal)
	return type(distance) == "number" and distance <= INSIDE_YARDS
end

-- The entrance as a place: the portal, or a cave dungeon's mouth while the player is not in the cave. cave = the
-- dungeon's key on both, so the arrow can be moved when the player goes in or comes out (see CheckCaves).
function EntranceOf(dungeon)
	local portal = PortalOf(dungeon)
	if not (portal and dungeon.mouth) then return portal end
	local mouth = MouthWorld(dungeon)
	if not mouth then return portal end
	portal.cave, portal.note = dungeon.key or dungeon.name, "Portal"
	if InCave(portal) then
		portal.inCave = true
		return portal
	end
	-- Reaching the mouth hands the arrow on to the portal (next), so it leads all the way in.
	-- (the mouth's own zone map rides along: a world point where two zone maps overlap was drawn on the wrong one -
	-- Blackfathom Deeps on Darkshore, report 20261129-031308)
	return { c = mouth.c, wx = mouth.wx, wy = mouth.wy, mapID = dungeon.mouth.uiMap, x = dungeon.mouth.x, y = dungeon.mouth.y,
		title = dungeon.name, cave = portal.cave, mouth = true, next = portal,
		note = (dungeon.mouth.kind or "Cave") .. " entrance - the portal is inside" }
end

-- Going in or coming out moves the pin and, when it points at that dungeon, the arrow. Checked on the zone events and,
-- while the world map is open or the arrow points at a cave dungeon, once a second; nothing runs otherwise.
local caveInside = {} -- dungeon -> true while the player is in its cave
local caveTicker

-- Built once per dungeon list (the data does not change in a session; a new list - a harness stand-in - builds again).
local caveList, caveFrom, caveRaids
local function CaveDungeons()
	local all, raids = AllDungeons(), ns.Data.Raids
	if caveList and caveFrom == all and caveRaids == raids then return caveList end
	local list = {}
	for _, dungeon in ipairs(all) do if dungeon.mouth then list[#list + 1] = dungeon end end
	for _, raid in ipairs(raids or {}) do if raid.mouth then list[#list + 1] = raid end end
	caveList, caveFrom, caveRaids = list, all, raids
	return list
end

local function ArrowCave()
	local target = ns.Nav.GetTarget()
	return target and target.cave
end

local function CheckCaves()
	local flipped = false
	local arrowCave = ArrowCave()
	for _, dungeon in ipairs(CaveDungeons()) do
		local place = EntranceOf(dungeon)
		local inside = place and place.inCave or false
		if inside ~= (caveInside[dungeon] or false) then
			caveInside[dungeon] = inside or nil
			flipped = true
			if place and arrowCave and arrowCave == place.cave then ns.Nav.SetTarget(place) end
		end
	end
	if flipped then ns.Nav.RefreshPins("dungeons") end
end

local function CaveWatchWanted()
	if not AnyTabOn(db) or #CaveDungeons() == 0 then return false end
	local map = WorldMapFrame
	return (map and map:IsShown()) or ArrowCave() ~= nil
end

local function WatchCaves()
	if caveTicker or not CaveWatchWanted() then return end
	caveTicker = C_Timer.NewTicker(1, Guard(function()
		CheckCaves()
		if caveTicker and not CaveWatchWanted() then
			caveTicker:Cancel()
			caveTicker = nil
		end
	end))
end

local function StopWatchingCaves()
	if caveTicker then caveTicker:Cancel() end
	caveTicker = nil
end

--------------------------------------------------------------------------------
-- Page
--
-- Right side: one line per quest (title, short state). The chosen quest unfolds in place: its requirement and
-- giver on one line, the chain as ticked steps, and the one button that points the arrow, saying where.
--------------------------------------------------------------------------------

local STEP = 18
local unfold -- the one unfolding frame, moved under the chosen quest row

local function SetStepMark(row, state)
	-- A small square: filled for done, ringed for still to do, cyan for "in your log".
	row.markFill:SetShown(state == "done" or state == "active" or state == "turnin")
	if state == "done" then row.markFill:SetColorTexture(Style.Color("muted"))
	elseif state == "active" or state == "turnin" then row.markFill:SetColorTexture(Style.Color("accent")) end
	row.markRing:SetColor(state == "done" and "muted" or (state == "active" or state == "turnin") and "accent" or "line")
end

-- One line of the unfold: a short label, who, where (short; the rest in the tooltip), and an Arrow button that
-- points at the place (hidden when there is none). lit: the line that matters right now.
local function SetGoLine(line, label, who, place, y, lit, tip)
	line.label:SetText(label)
	line.who:SetText(who and who.name or "")
	line.who:SetTextColor(Style.Color(lit and "text" or "muted"))
	local where = who and (who.inside and "inside the dungeon" or who.near) or nil
	-- The zone and coordinates after the name, so a faster way than the arrow's can be found.
	local spot = place and place.where
	if spot then where = where and (where .. ", " .. spot) or spot end
	line.where:SetText(where and ("  ·  " .. where) or "")
	line.tip = tip
	line.go.place = place
	line.go:SetShown(place ~= nil)
	line:ClearAllPoints()
	line:SetPoint("TOPLEFT", 0, -y)
	line:Show()
	return y + 24
end

-- Fills the unfold for the quest and returns its height.
local function FillUnfold(key)
	local quest = ns.Data.Quests[key]
	local state = State(key)
	local y = 6
	local parts = {}
	if quest.min and quest.min > 0 then parts[#parts + 1] = ("Requires level %d"):format(quest.min) end
	if quest.class then parts[#parts + 1] = ClassName(quest.class) .. " only" end
	if state == "available" and C_QuestLog.IsQuestFlaggedCompletedOnAccount and QuestID(key) and C_QuestLog.IsQuestFlaggedCompletedOnAccount(QuestID(key)) then
		parts[#parts + 1] = "Done on another of your characters"
	end
	if clientTitle[key] and clientTitle[key] ~= quest.title then parts[#parts + 1] = ("Called \"%s\" in the Classic database"):format(quest.title) end
	unfold.info:SetShown(#parts > 0)
	if #parts > 0 then
		unfold.info:SetText(table.concat(parts, "  ·  "))
		unfold.info:ClearAllPoints()
		unfold.info:SetPoint("TOPLEFT", 12, -y - 4)
		y = y + 20
	end
	-- Waiting on an earlier quest: what to do now leads, with the arrow (the dungeon's entrance when it starts inside
	-- one); the giver below is greyed, without an arrow - it has nothing for you yet.
	local firstStep = state == "blocked" and FirstStep(key) or nil
	if firstStep then
		y = SetGoLine(unfold.next, "First", { name = firstStep.title, near = firstStep.how }, firstStep.place, y, true,
			firstStep.title .. ": " .. firstStep.how .. ".")
	else
		unfold.next:Hide()
	end
	-- Who gives it and who takes it back. The same NPC (the usual case) is one line; two NPCs are two.
	local start, finish = quest.start, quest.finish
	-- (One name, two npc ids is two NPCs: Alba Fairmoon gives Destruction in Deadmines in Westfall's hills and takes it
	-- back at the Deadmines exit. Forever's hand-written places carry no id: the name decides.)
	local sameNPC = not finish or (start and finish.name == start.name and (not (start.id and finish.id) or start.id == finish.id))
	local startPlace = not firstStep and PlaceOf(start, Title(key), "Quest giver: " .. Where(start)) or nil
	if sameNPC then
		local who = start or finish
		y = SetGoLine(unfold.pick, firstStep and "Then" or (state == "turnin" and "Turn in" or "Quest giver"), who, startPlace, y, not firstStep,
			who and (Where(who) .. (finish and "" or "  -  turned in to the same NPC (assumed)")) or nil)
		unfold.hand:Hide()
		unfold.via:Hide()
	else
		y = SetGoLine(unfold.pick, firstStep and "Then" or ((start and start.kind == "item") and "Starts from" or "Pick up"), start, startPlace, y, not firstStep and state ~= "turnin" and state ~= "active", Where(start))
		if quest.via and not firstStep then
			y = SetGoLine(unfold.via, "Talk to", quest.via, PlaceOf(quest.via, Title(key), "Talk to " .. Where(quest.via)), y, ViaOpen(quest, state), Where(quest.via))
		else
			unfold.via:Hide()
		end
		y = SetGoLine(unfold.hand, "Turn in", finish, not firstStep and PlaceOf(finish, Title(key), "Turn in to " .. Where(finish)) or nil, y,
			state == "turnin" or state == "active", Where(finish))
	end

	local chain = Chain(key)
	local shown, number = 0, 0
	local nextOpen = OpenPrerequisite(key)
	local function Step(title, where, stepState, status, statusColor)
		shown = shown + 1
		number = number + 1
		local row = stepRows[shown] or (function()
			local r = CreateFrame("Frame", nil, unfold)
			r:SetSize(unfold:GetWidth(), STEP)
			r.mark = CreateFrame("Frame", nil, r)
			r.mark:SetSize(9, 9)
			r.mark:SetPoint("LEFT", 12, 0)
			r.markFill = r.mark:CreateTexture(nil, "ARTWORK")
			r.markFill:SetPoint("TOPLEFT", 2, -2)
			r.markFill:SetPoint("BOTTOMRIGHT", -2, 2)
			r.markRing = Style.Border(r.mark, "line")
			r.status = Style.Text(r, 11, "muted")
			r.status:SetPoint("RIGHT", -12, 0)
			r.status:SetJustifyH("RIGHT")
			r.title = Style.Text(r, 11, "text")
			r.title:SetPoint("LEFT", r.mark, "RIGHT", 8, 0)
			r.title:SetPoint("RIGHT", r.status, "LEFT", -8, 0)
			r.title:SetJustifyH("LEFT")
			r.title:SetWordWrap(false)
			stepRows[shown] = r
			return r
		end)()
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -(y + (shown - 1) * STEP))
		row.title:SetText(("%d.  %s"):format(number, title) .. (where and ("  -  " .. where) or ""))
		row.title:SetTextColor(Style.Color(stepState == "done" and "muted" or "text"))
		row.status:SetText(status)
		row.status:SetTextColor(Style.Color(statusColor))
		SetStepMark(row, stepState)
		row:Show()
	end
	if #chain > 1 or (quest.before and #quest.before > 0) then
		y = y + 6
		-- (done once the quest it waits on is: quest.needs; a note with no quest to look at stays "not tracked")
		local beforeDone = quest.needs and NeedsMet(quest.needs)
		for _, step in ipairs(quest.before or {}) do
			if beforeDone then Step(step.title, step.note, "done", "done", "muted") else Step(step.title, step.note, "open", "not tracked", "muted") end
		end
		for _, step in ipairs(chain) do
			local stepState = State(step)
			local stepQuest = ns.Data.Quests[step]
			local where = StartWords(stepQuest)
			local status, color
			if stepState == "done" then status, color = "done", "muted"
			elseif stepState == "turnin" then status, color = "turn in", "accent"
			elseif stepState == "active" then status, color = "in your log", "accent"
			elseif step == nextOpen then status, color = "start here", "warn"
			elseif step == key then status, color = "", "text"
			else status, color = "later", "muted" end
			Step(Title(step), where, stepState, status, color)
		end
		y = y + shown * STEP + 4
	end
	for i = shown + 1, #stepRows do stepRows[i]:Hide() end

	return y + 6
end

-- A text's own width, unbounded by the width set on it (what the columns are measured with).
local function TextWidth(fontString)
	local ok, width = pcall(fontString.GetUnboundedStringWidth, fontString)
	if not ok or type(width) ~= "number" then width = fontString:GetStringWidth() end
	return math.ceil(width or 0)
end

-- One dungeon row: the name as wide as its text, but never into the chip or the range column (then it ends in
-- "..." and the tooltip has it), the chip right after the name, the range aligned on its dash. row.layout is what
-- docs/harness/run.lua checks: every right edge stays left of the next column's left edge.
local function LayoutDungeonRow(row, dungeon)
	local rowW = C.LIST_WIDTH - 2
	local rangeX = rowW - C.RANGE_RIGHT - C.RANGE_W
	local tagged = dungeon.forever and true or false
	row.name:SetText(dungeon.name)
	local room = rangeX - C.COLUMN_GAP - C.NAME_X - (tagged and (C.CHIP_GAP + C.CHIP_W) or 0)
	local full = TextWidth(row.name)
	local nameW = math.max(1, math.min(full, room))
	row.name:SetWidth(nameW)
	row.truncated = full > room
	row.chip:ClearAllPoints()
	row.chip:SetPoint("LEFT", row, "LEFT", C.NAME_X + nameW + C.CHIP_GAP, 0)
	row.chip:SetShown(tagged)
	if tagged then
		-- New: open now (info blue); Soon: announced, not open (muted). Status colours, never cyan.
		local colorKey = dungeon.open and "info" or "muted"
		local r, g, b = Style.Color(colorKey)
		row.chip.text:SetText(dungeon.open and "New" or "Soon")
		row.chip.text:SetTextColor(r, g, b)
		row.chip.fill:SetColorTexture(r, g, b, dungeon.open and 0.14 or 0.12)
	end
	row.low:SetText(dungeon.min)
	row.dash:SetText(dungeon.max > 0 and "-" or "+")
	row.high:SetText(dungeon.max > 0 and dungeon.max or "")
	row.layout = { rowW = rowW, nameX = C.NAME_X, nameW = nameW, nameFull = full, chipX = tagged and (C.NAME_X + nameW + C.CHIP_GAP) or nil,
		chipW = tagged and C.CHIP_W or nil, rangeX = rangeX, rangeW = C.RANGE_W }
end

local function RefreshList()
	for index, dungeon in ipairs(AllDungeons()) do
		local row = dungeonRows[index]
		local fit = Fit(dungeon)
		LayoutDungeonRow(row, dungeon)
		row.name:SetTextColor(Style.Color((fit == "now" or index == selected) and "text" or "muted"))
		local r, g, b = LevelColor(dungeon)
		for _, part in ipairs({ row.low, row.dash, row.high }) do part:SetTextColor(r, g, b) end
		row.fill:SetShown(index == selected)
		row.marker:SetShown(index == selected)
		if index == selected then row.hover:Hide() end
	end
end

-- Short state words for the list; the unfold (and the row's tooltip) has the long form.
local SHORT = { ["Ready for turn-in"] = "Turn in", ["Available (done on another character)"] = "Available" }

-- Quests that come before key, by every done and active link (not only the chain's first), as a set.
local function Before(key, set, seen)
	set, seen = set or {}, seen or {}
	if seen[key] then return set end
	seen[key] = true
	local quest = ns.Data.Quests[key]
	for _, list in ipairs({ quest and quest.done or {}, quest and quest.active or {} }) do
		for _, previous in ipairs(list) do
			set[previous] = true
			Before(previous, set, seen)
		end
	end
	return set
end

-- Which of two alternatives the merged row stands for: the one that matters most right now.
local RANK = { turnin = 1, active = 2, available = 3, blocked = 4, high = 5, level = 6, closed = 6, info = 7, unknown = 8, done = 9 }

-- The quest rows of a dungeon, in the data's order, as { key, part }. Quests of one title (the screenshot of
-- 2026-10-05 showed "An Unholy Alliance" twice) are told apart: steps of one chain read "part 1 of 2", "part 2 of 2"
-- and come in chain order (6522 drops from Charlga Razorflank inside Razorfen Kraul, 6521 is Varimathras' follow-up);
-- two at the same step from different givers add "from <giver>"; same step, same giver and neither needing the other
-- (Gnomeregan's Sparklematic machines) are alternatives and share one row.
local function ShownQuests(dungeon)
	local groups, byTitle = {}, {}
	for _, key in ipairs(dungeon.quests or {}) do
		local quest = ns.Data.Quests[key]
		if quest and ForMe(quest, key) then
			local title = Title(key)
			if not byTitle[title] then
				byTitle[title] = {}
				groups[#groups + 1] = byTitle[title]
			end
			table.insert(byTitle[title], key)
		end
	end
	local list = {}
	for _, group in ipairs(groups) do
		if #group == 1 then
			list[#list + 1] = { key = group[1] }
		else
			local before, depth, position = {}, {}, {}
			for index, key in ipairs(group) do before[key], position[key] = Before(key), index end
			for _, key in ipairs(group) do
				depth[key] = 0
				for _, other in ipairs(group) do
					if other ~= key and before[key][other] then depth[key] = depth[key] + 1 end
				end
			end
			local kept, slot = {}, {}
			for _, key in ipairs(group) do
				local quest = ns.Data.Quests[key]
				local id = depth[key] .. ":" .. (quest.start and quest.start.name or "")
				local held = slot[id]
				if held then
					-- Same step, same giver: never one needing the other (that would be a deeper step).
					if (RANK[(State(key))] or 9) < (RANK[(State(kept[held]))] or 9) then kept[held] = key end
				else
					kept[#kept + 1] = key
					slot[id] = #kept
				end
			end
			table.sort(kept, function(a, b)
				if depth[a] ~= depth[b] then return depth[a] < depth[b] end
				return position[a] < position[b]
			end)
			local steps, stepOf, atStep = {}, {}, {}
			for _, key in ipairs(kept) do
				local d = depth[key]
				if not stepOf[d] then
					steps[#steps + 1] = d
					stepOf[d] = #steps
				end
				atStep[d] = (atStep[d] or 0) + 1
			end
			for _, key in ipairs(kept) do
				local words = {}
				if #steps > 1 then words[#words + 1] = ("part %d of %d"):format(stepOf[depth[key]], #steps) end
				if atStep[depth[key]] > 1 then
					local start = ns.Data.Quests[key].start
					words[#words + 1] = "from " .. (start and start.name or "an item")
				end
				list[#list + 1] = { key = key, part = #words > 0 and table.concat(words, ", ") or nil }
			end
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Which dungeon to open on, and how far along each one is
--------------------------------------------------------------------------------

-- Done / total of the quests this character sees for a dungeon (the rows ShownQuests gives), Forever quests whose id
-- is not known yet left out of both (they have no done state).
-- Progress counts instance quests only: a talk-only chain step out in the world (Hamuul Runetotem, Nara Wildmane for
-- Wailing Caverns; Tinkmaster Overspark for Gnomeregan) is not counted (2026-11-28: "2/10" before ever setting foot in
-- WC). Talk steps whose giver or hand-in is inside (The Platinum Discs, What Is Going On?) still count. The `inside`
-- marks on targets are too sparse to decide by, so the rule is: no targets and a goal that only sends you somewhere
-- (Speak to/with, Talk to/with, Find, Seek out, Visit, Wait for, Answer) without naming the dungeon (2026-11-29: Trouble
-- in the Deeps, "Speak to Je'neu Sancrea in Ashenvale", counted for Blackfathom Deeps; "Find Hammertoe Grez in Uldaman"
-- still counts).
local ERRAND = { "^Speak to ", "^Speak with ", "^Talk to ", "^Talk with ", "^Find ", "^Seek out ", "^Visit ", "^Wait for ", "^Answer " }
local function InstanceQuest(key, dungeon)
	local quest = ns.Data.Quests[key]
	if not quest then return false end
	if quest.targets and #quest.targets > 0 then return true end
	if (quest.start and quest.start.inside) or (quest.finish and quest.finish.inside) then return true end
	-- given by a drop or a boss event inside (Seed of Life: Zaetar's Spirit after Theradras; The Glowing Shard)
	if quest.start and (quest.start.drop or quest.start.event) then return true end
	local goal = quest.goal
	if type(goal) ~= "string" then return true end
	local name = dungeon and dungeon.name
	if name and (goal:find(name, 1, true) or goal:find((name:gsub("^The ", "")), 1, true)) then return true end
	for _, pattern in ipairs(ERRAND) do
		if goal:match(pattern) then return false end
	end
	return true
end

local function Progress(dungeon)
	local done, total = 0, 0
	for _, entry in ipairs(ShownQuests(dungeon)) do
		local state = State(entry.key)
		if state ~= "info" and state ~= "unknown" and InstanceQuest(entry.key, dungeon) then
			total = total + 1
			if state == "done" then done = done + 1 end
		end
	end
	return done, total
end

local function IndexOfKey(key)
	if key == nil then return nil end
	for index, dungeon in ipairs(AllDungeons()) do
		if dungeon.key == key then return index end
	end
end

-- The dungeon the player is standing in (GetInstanceInfo: a 5-player instance whose instance id or name is one of ours).
local function CurrentDungeon()
	if not GetInstanceInfo then return nil end
	local ok, name, kind, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if not ok or issecretvalue(kind) or kind ~= "party" then return nil end
	if issecretvalue(instanceID) then instanceID = nil end
	if issecretvalue(name) then name = nil end
	for index, dungeon in ipairs(AllDungeons()) do
		if (instanceID and dungeon.map == instanceID) or (type(name) == "string" and dungeon.name == name) then return index end
	end
end

-- The last dungeon this character chose (in either view), by key: db.lastDungeon[character] = key.
local function RememberDungeon(index)
	local dungeon = AllDungeons()[index]
	if not (db and dungeon and dungeon.key) then return end
	db.lastDungeon = db.lastDungeon or {}
	db.lastDungeon[ns.CharacterKey()] = dungeon.key
end

-- Where a view opens (the user, 2026-10-05: "..."): the dungeon the
-- player is in; else the one last chosen on this character, unless it lies ahead of its level with none of its quests in
-- the log (report 20261214-040214, a level 1: "..."); else a dungeon with one of its quests in the log
-- (in-range first); else the first in-range dungeon with a quest to pick up; else the first in-range one with quests
-- for this faction, else any in-range one; else the last one outgrown; else the nearest one ahead with quests for this
-- faction (2026-10-22: a new level 1 Horde character opened on Hall of Thanes, an Alliance dungeon: no quests, nothing
-- to do), else the nearest one ahead; else the first.
local function BestDungeon()
	local all = AllDungeons()
	local here = CurrentDungeon()
	if here then return here end
	local last = IndexOfKey(db and db.lastDungeon and db.lastDungeon[ns.CharacterKey()])
	if last then
		if Fit(all[last]) ~= "soon" then return last end
		for _, entry in ipairs(ShownQuests(all[last])) do
			local state = State(entry.key)
			if state == "active" or state == "turnin" then return last end
		end
	end
	local logged, loggedNow, available, now, nowOwn, past, soon, soonOwn
	for index, dungeon in ipairs(all) do
		local fit = Fit(dungeon)
		local hasLog, hasAvailable = false, false
		local shown = ShownQuests(dungeon)
		for _, entry in ipairs(shown) do
			local state = State(entry.key)
			if state == "active" or state == "turnin" then hasLog = true end
			if state == "available" then hasAvailable = true end
		end
		if hasLog then
			logged = logged or index
			if fit == "now" then loggedNow = loggedNow or index end
		end
		if fit == "now" then
			now = now or index
			if #shown > 0 then nowOwn = nowOwn or index end
			if hasAvailable then available = available or index end
		end
		if fit == "past" then past = index end
		if fit == "soon" then
			if not soon or dungeon.min < all[soon].min then soon = index end
			if #shown > 0 and (not soonOwn or dungeon.min < all[soonOwn].min) then soonOwn = index end
		end
	end
	return loggedNow or logged or available or nowOwn or now or past or soonOwn or soon or 1
end

--------------------------------------------------------------------------------
-- Prep plan: what to do, in order, before running a dungeon so every quest you can get is in your log
--
-- The user, 2026-10-05: "...". Deterministic and explainable:
--   * the dungeon's quests for this character (ShownQuests), not done and not in the log;
--   * skipped, with the reason, only when the quest asks a higher level than the character has (a quest far above
--     the character is planned like any other: 2026-10-06);
--   * a quest waiting on earlier ones plans its chain: each earlier step picked up and handed in (outside), then
--     the quest itself; a stop is only visited once what it waits on is done;
--   * started inside the dungeon, by a drop or by an item: an "Inside" note, not a stop;
--   * stops at one NPC are one step ("Pick up A and B from X"), ordered by the shortest way from where the
--     character stands to each next stop (Route.TravelSeconds: flights, zeppelins, elevators), and the last step
--     is the dungeon's entrance.
-- Following the plan (Start): the arrow points at the current step and moves on by itself when the quest log
-- changes (a quest accepted or turned in drops its step); entering the dungeon ends it. Per character.
--------------------------------------------------------------------------------


-- The prep plan for a dungeon: { steps = { { kind, text, where, place, titles } }, inside = { text }, later = { text },
-- skipped = { text } } (later: earlier quests with something to do in between, which the plan cannot order).
-- kind: "stop" (an NPC: pick up and / or turn in) or "entrance".
--
-- 0.99.158 (reports 20261118-182118, -184526, -184535): a stop only ever asks for a quest the character can take now.
-- Before a pick-up goes in the plan, Gate says why it cannot, and the reason goes to the plan's skipped / later list
-- (/spookie probe plan shows them):
--   * notOffered: its giver was talked to this session and listed no such quest (DungeonPickup.lua reads the gossip /
--     greeting list) - the next stop follows at once;
--   * AQ: the available-quests data's answer for what can never change by doing the quests before it (race, class,
--     highest level, an exclusive group, its next part or the quest it leads to taken, a skill or reputation; the
--     required level is the plan's own check). The quests before it are this file's
--     own chain (AQ's "prev" would refuse 8923 after Forever's 84156, which AQ cannot know);
--   * Open: every quest it waits on, not only the one its chain follows (Ramstein, 6163, needs Duskwing AND The
--     Corpulent One; until 0.99.158 only Duskwing was planned, and Ramstein was "picked up" once Duskwing was done).
--     An open one that can be taken now is planned at its own giver, so both are picked up together.
local Gate = { notOffered = {}, REASON = {
	["max level"] = "no longer offered at your level", side = "the other faction's", race = "not for your race",
	class = "not for your class", exclusive = "you took a quest that excludes it", ["next taken"] = "you have its next part",
	["breadcrumb target taken"] = "you have the quest it leads to", skill = "needs a profession skill",
	reputation = "needs more reputation", closed = "not open on Forever yet", holiday = "only during its holiday" } }
-- (the level is the plan's own check, from UnitLevel now: AQ's character is read again only after events. An error in
-- AQ is reported - BugSack and one chat line, Guard - and holds nothing back.)
local AQWhy = Guard(function(id) return ns.AvailableQuests.Why(id, nil, { chain = true, anyLevel = true }) end)
function Gate.AQ(key)
	local AQ = ns.AvailableQuests
	local id = QuestID(key)
	if not (AQ and AQ.Why and type(id) == "number") then return nil end
	return Gate.REASON[AQWhy(id)]
end
-- The quests key waits on outside its own chain (inChain: a set of the chain's keys, planned or done there): the done
-- list's not done yet (all of them, unless the quest takes any one), and the active list's not in the log - those only
-- have to be taken first (Chief Engineer Scooty wants Rig Wars in the log: both picked up, Rig Wars first).
function Gate.Open(key, inChain)
	local quest = ns.Data.Quests[key]
	local open, held = {}, {}
	if not quest then return open, held end
	if not quest.any then
		for _, p in ipairs(quest.done or {}) do
			if not inChain[p] and not OtherSide(p) and not Completed(p) then open[#open + 1] = p end
		end
	end
	for _, p in ipairs(quest.active or {}) do
		if not inChain[p] and not OtherSide(p) and not Completed(p) and not OnQuest(p) then held[#held + 1] = p end
	end
	return open, held
end

-- only: one quest key (the chain page's button, 2026-12-07: "Pick up quest" / "Do pre-quests") - the plan holds the
-- dungeon quest whose chain has it, its pre-quests walked as for all; nil: every quest.
local function Plan(dungeon, only)
	local level = UnitLevel("player")
	local plan = { steps = {}, inside = {}, later = {}, skipped = {} }
	if not dungeon then return plan end
	-- Actions: pick up or hand in one quest at one NPC; after = the actions that must come first.
	local actions, byKey = {}, {}
	local function Act(kind, key, who, place, after)
		local id = kind .. ":" .. tostring(key)
		if byKey[id] then return byKey[id] end
		local action = { kind = kind, key = key, who = who, place = place, title = Title(key), after = after, id = id, order = #actions + 1 }
		actions[#actions + 1] = action
		byKey[id] = action
		return action
	end
	local noted = {}
	local function Note(list, text)
		if not noted[text] then noted[text] = true list[#list + 1] = text end
	end
	-- Why a quest is not planned (Gate: its giver did not offer it, or AQ's answer), asked once per quest and plan, and
	-- only for a step that got past the plan's own checks (review of 0.99.158: twice per step, and again per chain).
	local skipKnown = {}
	local function Skip(key)
		local known = skipKnown[key]
		if known == nil then
			known = Gate.notOffered[key] or Gate.AQ(key) or false
			skipKnown[key] = known
		end
		return known or nil
	end
	-- A quest that can be handed in now: in the log and finished, or in the log without objectives (a delivery).
	local function Deliverable(key)
		local state = State(key)
		return state == "turnin" or (state == "active" and not HasObjectives(QuestID(key)))
	end
	-- A quest another one wants in the log beside its chain (Gate.Open's held: Rig Wars for Chief Engineer Scooty):
	-- picked up at its own giver when it can be taken now. The pick-up action, or nil. (The quests it waits on to be done
	-- are walked whole: WalkOpen below.)
	local function PickOpen(p, forTitle)
		local pq = ns.Data.Quests[p]
		if not (pq and ForMe(pq, p)) then return end
		local pTitle = Title(p)
		if OnQuest(p) then Note(plan.later, ("Finish %s (in your log) - %s needs it"):format(pTitle, forTitle)) return end
		local why = Skip(p)
		if why then Note(plan.skipped, ("%s (%s)"):format(pTitle, why)) return end
		local start = pq.start
		if State(p) ~= "available" or not start or start.kind == "item" or start.inside or start.drop then return end
		local place = PlaceOf(start, pTitle, "Pick up " .. pTitle)
		if not place then return end
		return Act("pick", p, start, place, nil)
	end
	-- A place of the locked quests' (a map point: an NPC's nearest spawn, a quest's waypoint) as the plan's places are.
	local function MapPlace(from, name, title, note, npcID)
		if type(from) ~= "table" then return nil end
		local place = {}
		for k, v in pairs(from) do if k ~= "questFollow" and k ~= "npc" then place[k] = v end end
		place.title = name or from.title
		place.where = ns.Nav.PlaceText and ns.Nav.PlaceText(place) or nil
		local lines = {}
		for _, part in ipairs({ title, note, place.where }) do
			if type(part) == "string" and part ~= "" then lines[#lines + 1] = part end
		end
		place.note = table.concat(lines, "\n")
		if npcID and name then place.npc = { name = name, id = npcID, role = title } end
		return place
	end
	-- Who takes quest id back: the client's waypoint once it is ready in the log (QuestFollow), else Data/QuestTargets.lua's
	-- hand-in NPC at its nearest spawn, else its giver (assumed: Forever's own quests are in no hand-in data).
	-- -> who ({ name, id, kind = "npc" }), place.
	local function OutsideEnder(id, sTitle, giver)
		local note = "Turn in " .. sTitle
		local QF = ns.QuestFollow
		if OnQuest(id) and Deliverable(id) and QF and QF.PlaceFor then
			local place = QF.PlaceFor(id)
			if place and place.npc and place.npc.name then
				return { name = place.npc.name, id = place.npc.id, kind = "npc" }, MapPlace(place, place.npc.name, sTitle, note, place.npc.id)
			end
		end
		local QT, LQ = ns.QuestTargets, ns.LockedQuests
		local data = QT and QT.Data and QT.Data(id)
		for _, npc in ipairs(data and data.enders or {}) do
			local place, inside = LQ.KeyPlace("n" .. npc)
			local AQ = ns.AvailableQuests
			local name = QT.NpcName(npc) or (AQ and AQ.GiverName("n" .. npc))
			if place and not inside and name then return { name = name, id = npc, kind = "npc" }, MapPlace(place, name, sTitle, note, npc) end
		end
		if giver and giver.place and not giver.inside then
			local npc = giver.key and not giver.object and tonumber(giver.key:match("^n(%d+)$")) or nil
			return { name = giver.name, id = npc, kind = "npc" }, MapPlace(giver.place, giver.name, sTitle, note, npc)
		end
		if OnQuest(id) and QF and QF.PlaceFor then
			local place = QF.PlaceFor(id)
			-- (0.99.612: nobody known by name - the stop reads "Turn in X", never "Turn in X to X")
			if place then return { name = (place.npc and place.npc.name) or sTitle, kind = "npc", unknown = not (place.npc and place.npc.name) or nil }, MapPlace(place, place.npc and place.npc.name, sTitle, note) end
		end
		-- In the log, no hand-in data and no place from the client: its giver (assumed), rather than no way at all.
		local at = OnQuest(id) and LQ and LQ.Giver and LQ.Giver(id)
		if at and at.place and not at.inside then
			local npc = at.key and not at.object and tonumber(at.key:match("^n(%d+)$")) or nil
			return { name = at.name, id = npc, kind = "npc" }, MapPlace(at.place, at.name, sTitle, note, npc)
		end
		return nil
	end
	-- Something to do between picking quest id up and handing it in: in the log, not ready yet; not taken, a quest whose
	-- hand-in data names items to bring, one handed back to its own giver, or one the data knows nothing of. A quest
	-- handed to someone else with nothing to bring is a delivery (it is checked again once it is in the log).
	local function HasWork(id, giver)
		if OnQuest(id) then return not Deliverable(id) end
		local QT = ns.QuestTargets
		local data = QT and QT.Data and QT.Data(id)
		if not data then return true end
		if next(data.items) then return true end
		local giverNpc = giver and giver.key and tonumber(giver.key:match("^n(%d+)$"))
		for _, npc in ipairs(data.enders) do if npc == giverNpc then return true end end
		return #data.enders == 0
	end
	-- A quest that waits on quests outside its dungeon (quest.needs; the user, 2026-12-07: "..."):
	-- the way the map's locked quests show (OutsideWay), every step not done planned in order - picked up at its giver,
	-- its work done ("do", an own stop: the quest's waypoint once it is in the log), handed in - each step after the one
	-- before. -> the actions the quest's own pick-up waits on, or nil when it cannot be walked (a note says why: a level
	-- too low - "<title> - from level N" - a step started by an item or inside a dungeon, or no way known).
	local function WalkOutside(key, title)
		local quest = ns.Data.Quests[key]
		local state, way = OutsideWay(key)
		local function Fallback()
			local first = OutsideFirst(key)
			Note(plan.later, first and ("%s - first %s%s"):format(title, first.title, first.giver and (" (" .. first.giver .. ")") or "")
				or ("%s - an earlier quest first"):format(title))
		end
		if state ~= "locked" or not way then Fallback() return nil end
		local AQ, LQ = ns.AvailableQuests, ns.LockedQuests
		-- the level: the quest's own and every step still to do
		local need = quest and quest.min or 0
		for _, step in ipairs(way.steps) do
			if not WayStepDone(step) then
				for _, id in ipairs(step.ids) do
					local q = AQ.Quest(id)
					if q and not Completed(id) and not OnQuest(id) and q.min > need then need = q.min end
				end
			end
		end
		if need > level then Note(plan.later, ("%s - from level %d"):format(title, need)) return nil end
		local after
		for _, step in ipairs(way.steps) do
			if not WayStepDone(step) then
				local nextAfter = {}
				for _, id in ipairs(step.ids) do
					if not (Completed(id) or (step.take and OnQuest(id))) then
						local sTitle = Title(id)
						local giver = not OnQuest(id) and LQ.Giver(id) or nil
						local pick
						if not OnQuest(id) then
							if not (giver and giver.place) then
								Note(plan.later, ("%s - first %s (it starts from an item or an event)"):format(title, sTitle))
								return nil
							end
							if giver.inside then
								Note(plan.later, ("%s - first %s from %s inside %s"):format(title, sTitle, giver.name, giver.inside))
								return nil
							end
							local npc = not giver.object and tonumber(giver.key:match("^n(%d+)$")) or nil
							local who = { name = giver.name, id = npc, kind = giver.object and "object" or "npc" }
							pick = Act("pick", id, who, MapPlace(giver.place, giver.name, sTitle, "Pick up " .. sTitle, npc), after)
						end
						if step.take then
							nextAfter[#nextAfter + 1] = pick
						else
							local last = pick and { pick } or after
							-- (its work is inside another dungeon: taken at its giver, done on a run there - no stop to walk to)
							local home = HasWork(id, giver) and C.HomeDungeon(id)
							if home and home ~= dungeon then
								Note(plan.later, ("%s - first %s inside %s (%s)"):format(title, sTitle, home.name, LevelRange(home)))
								return nil
							end
							if HasWork(id, giver) then
								local QF = ns.QuestFollow
								local workPlace = OnQuest(id) and QF and QF.PlaceFor and QF.PlaceFor(id) or nil
								if not workPlace and not pick then
									local at = LQ.Giver(id)
									workPlace = at and not at.inside and at.place or nil
								end
								local live = workPlace ~= nil -- (the client's own place for the quest: it moves with its objectives)
								workPlace = MapPlace(workPlace or (pick and pick.place), sTitle, sTitle, "Do " .. sTitle)
								if workPlace and live then workPlace.live = true end
								if workPlace then last = { Act("do", id, { name = sTitle, task = true }, workPlace, last) } end
							end
							local who, handPlace = OutsideEnder(id, sTitle, giver)
							if not handPlace then
								Note(plan.later, ("Do %s and turn it in - %s needs it"):format(sTitle, title))
								return nil
							end
							nextAfter[#nextAfter + 1] = Act("hand", id, who, handPlace, last)
						end
					end
				end
				if #nextAfter > 0 then after = nextAfter end
			end
		end
		return after or {}
	end
	-- A chain step's work and its hand-in (2026-12-07: the walk goes on through every step, classic chains too - until
	-- then a step handed back to its giver ended the plan with a note): its work a "do" stop (in the log: the quest's
	-- waypoint; else its target's spot, else its giver), then the hand-in, after `after`. A delivery (handed to someone
	-- else, nothing to kill or bring) has no work stop. -> the hand-in action, or nil when it cannot be walked (a note:
	-- the work or the hand-in is inside a dungeon, or no place is known).
	local function WorkAndHand(step, forTitle, after)
		local q = ns.Data.Quests[step]
		local sTitle = Title(step)
		local start, finish = q and q.start, q and q.finish
		if not finish or finish.inside then
			Note(plan.later, ("Do %s and turn it in to %s - %s needs it"):format(sTitle, finish and (finish.name .. " inside") or "?", forTitle))
			return nil
		end
		local handPlace = PlaceOf(finish, sTitle, "Turn in " .. sTitle)
		if not handPlace then
			Note(plan.later, ("Do %s and turn it in to %s - %s needs it"):format(sTitle, finish.name or "?", forTitle))
			return nil
		end
		local work
		if OnQuest(step) then work = not Deliverable(step)
		else work = (q.targets and #q.targets > 0) or not start or start.name == finish.name end
		local last = after
		-- (0.99.612, the plan walk of 2026-12-23: its work is another dungeon's - Blackrock Spire's way had "Do The
		-- God Hakkar", Stratholme's "Do Kirtonos the Herald": done on a run there, no stop to walk to)
		local home = work and C.HomeDungeon(QuestID(step)) or nil
		if home and home ~= dungeon then
			Note(plan.later, ("Do %s inside %s and turn it in to %s - %s needs it"):format(sTitle, home.name, finish.name or "?", forTitle))
			return nil
		end
		if work then
			local QF = ns.QuestFollow
			local place = OnQuest(step) and QF and QF.PlaceFor and QF.PlaceFor(QuestID(step)) or nil
			local live = place ~= nil
			if not place then
				local target, targetPlace, inDungeon = Target(step)
				if target and inDungeon then
					-- its work is inside a dungeon: done on a run, not walked to before this one
					Note(plan.later, ("Do %s inside %s and turn it in to %s - %s needs it"):format(sTitle, inDungeon.name, finish.name or "?", forTitle))
					return nil
				end
				place = targetPlace or (start and not start.inside and PlaceOf(start, sTitle, "Do " .. sTitle)) or handPlace
			end
			place = MapPlace(place, sTitle, sTitle, "Do " .. sTitle)
			if place and live then place.live = true end
			if place then last = { Act("do", step, { name = sTitle, task = true }, place, after) } end
		end
		return Act("hand", step, finish, handPlace, last)
	end
	-- A quest another one waits on beside its chain (Gate.Open: Ramstein needs The Corpulent One beside Duskwing): walked
	-- whole - the quests it waits on first (the same way, all of them; one of them for alternatives, quest.any; those
	-- outside its dungeon: WalkOutside), then picked up at its giver (unless in the log), its work, its hand-in.
	-- -> the hand-in action; true when nothing is left to wait for (done, or closed by a later part); nil when it cannot
	-- be walked (a note says why: a level too low, a start inside a dungeon or from an item, never for this character).
	local walking = {}
	local WalkOpen
	local function WalkOpenOf(p, forTitle)
		local pq = ns.Data.Quests[p]
		if not pq or OtherSide(p) or Completed(p) then return true end
		if not ForMe(pq, p) then return nil end
		local pTitle = Title(p)
		if OnQuest(p) then return WorkAndHand(p, forTitle, nil) end
		local pState = State(p)
		if pState == "done" then return true end -- skipped: its next part is taken
		local why = Skip(p)
		if why then Note(plan.skipped, ("%s (%s)"):format(pTitle, why)) return nil end
		if (pq.min or 0) > level then Note(plan.later, ("%s - from level %d"):format(forTitle, pq.min)) return nil end
		if pState == "closed" then Note(plan.skipped, ("%s (%s)"):format(pTitle, (select(2, State(p))))) return nil end
		local start = pq.start
		if not start or start.kind == "item" or start.inside or start.drop then
			Note(plan.later, ("%s - first %s (%s)"):format(forTitle, pTitle, StartWords(pq)))
			return nil
		end
		local place = PlaceOf(start, pTitle, "Pick up " .. pTitle)
		if not place then return nil end
		local after
		local function Wait(hand)
			if type(hand) == "table" then after = after or {} after[#after + 1] = hand end
			return hand ~= nil
		end
		local before = pq.any and { Previous(pq) } or (pq.done or {})
		for _, q in ipairs(before) do
			if not Wait(WalkOpen(q, forTitle)) then return nil end
		end
		for _, q in ipairs(pq.active or {}) do
			if not OtherSide(q) and not Completed(q) and not OnQuest(q) then
				local first = PickOpen(q, pTitle)
				if not first then return nil end
				Wait(first)
			end
		end
		if pq.needs and not NeedsMet(pq.needs) then
			local outside = WalkOutside(p, pTitle)
			if not outside then return nil end
			for _, hand in ipairs(outside) do Wait(hand) end
		end
		return WorkAndHand(p, forTitle, { Act("pick", p, start, place, after) })
	end
	function WalkOpen(p, forTitle)
		if walking[p] then return nil end -- (a loop in the data)
		walking[p] = true
		local ok, result = pcall(WalkOpenOf, p, forTitle)
		walking[p] = nil
		if not ok then error(result, 0) end
		return result
	end
	local entries = ShownQuests(dungeon)
	if only then
		local kept = {}
		for _, entry in ipairs(entries) do
			local wanted = entry.key == only
			if not wanted then for _, step in ipairs(Chain(entry.key)) do if step == only then wanted = true break end end end
			if wanted then kept[#kept + 1] = entry end
		end
		entries = kept
	end
	for _, entry in ipairs(entries) do
		local key = entry.key
		local quest = ns.Data.Quests[key]
		local state = State(key)
		local title = Title(key)
		if state == "done" or state == "unknown" or state == "active" or state == "turnin" then
			-- nothing to do before the run
		elseif state == "level" then
			Note(plan.later, ("%s - from level %d"):format(title, quest.min or 0))
		elseif state == "closed" then
			plan.skipped[#plan.skipped + 1] = ("%s (no longer offered above level %d)"):format(title, MaxLevel(key) or 0)
		else
			-- The chain from its first open step to this quest: each step picked up (unless in the log) and handed in
			-- (outside, before the next can be had), the quest itself picked up last. A step started inside the
			-- dungeon, by a drop or an item, or needing a higher level, ends what can be planned: a note says why.
			-- Waiting on quests outside its dungeon (quest.needs): their way walked first (WalkOutside).
			local chain, from = Chain(key), 1
			-- A breadcrumb to it (quest.crumb, Data/Dungeons.lua): not needed, but it ends at this quest's giver and the
			-- game closes it once this quest is taken - so it is taken and handed in first, like a step before it.
			local crumb = quest and quest.crumb
			if crumb and ns.Data.Quests[crumb] and not OtherSide(crumb) and not Completed(crumb) and ForMe(ns.Data.Quests[crumb], crumb) then
				local crumbState = State(crumb)
				if crumbState == "available" or crumbState == "active" or crumbState == "turnin" then table.insert(chain, #chain, crumb) end
			end
			for index, step in ipairs(chain) do
				if not Completed(step) then from = index break end
			end
			local inChain = {}
			for _, step in ipairs(chain) do inChain[step] = true end
			-- Gate.Open once per quest of this chain (review of 0.99.158: asked twice per step, and again for each later step)
			local openKnown = {}
			local function OpenOf(key)
				local known = openKnown[key]
				if not known then
					known = { Gate.Open(key, inChain) }
					openKnown[key] = known
				end
				return known[1], known[2]
			end
			local previous
			for index = from, #chain do
				local step = chain[index]
				local stepQuest = ns.Data.Quests[step]
				local stepTitle = Title(step)
				local start = stepQuest and stepQuest.start
				local last = step == key
				local stopHere = false
				-- Waiting on quests outside its dungeon (quest.needs): those first, walked as the map's locked quests show
				-- them (WalkOutside, 2026-12-07); this step's pick-up waits on their hand-ins. Not walkable: a note, and the
				-- chain is planned no further.
				local outsideAfter
				if not Completed(step) and not OnQuest(step) and stepQuest and stepQuest.needs and not NeedsMet(stepQuest.needs) then
					outsideAfter = WalkOutside(step, stepTitle)
					if not outsideAfter then break end
				end
				if Completed(step) then
					previous = nil
				elseif OnQuest(step) then
					if last then break end
					-- (2026-12-07: its work, then its hand-in - until then "Finish X (in your log)" ended the plan)
					previous = WorkAndHand(step, title, nil)
					if not previous then stopHere = true end
				elseif stepQuest and (stepQuest.min or 0) > level then
					-- (2026-12-07: a level too low is the one thing that leaves a quest out of the walk - "<title> - from level N")
					Note(plan.later, ("%s - from level %d"):format(title, stepQuest.min))
					stopHere = true
				elseif MaxLevel(step) and level > MaxLevel(step) then
					Note(plan.skipped, ("%s (%s is no longer offered above level %d)"):format(title, stepTitle, MaxLevel(step)))
					stopHere = true
				elseif not start then
					Note(plan.inside, ("%s starts from an item or an event"):format(stepTitle))
					stopHere = true
				elseif start.kind == "item" then
					Note(plan.inside, ("%s starts from the item %s"):format(stepTitle, start.name or "?"))
					stopHere = true
				elseif start.inside or start.drop then
					Note(plan.inside, start.drop and ("Kill %s for the item that starts %s"):format(start.name or "?", stepTitle)
						or ("Pick up %s from %s inside"):format(stepTitle, start.name or "?"))
					stopHere = true
				elseif Skip(step) then
					-- 0.99.158: its giver listed no such quest this session, or it can never be taken by this character
					Note(plan.skipped, ("%s (%s)"):format(stepTitle, Skip(step)))
					stopHere = true
				else
					local after = previous and { previous } or nil
					for _, before in ipairs(outsideAfter or {}) do
						after = after or {}
						after[#after + 1] = before
					end
					-- 0.99.158: it waits on more than its chain (Ramstein: Duskwing and The Corpulent One): each of those
					-- first - since 2026-12-07 walked whole (WalkOpen), then this step; one that cannot be: a note, no further.
					local open, held = OpenOf(step)
					local names = {}
					for _, p in ipairs(open) do
						local hand = WalkOpen(p, stepTitle)
						if type(hand) == "table" then
							after = after or {}
							after[#after + 1] = hand
						elseif not hand then
							names[#names + 1] = Title(p)
						end
					end
					if #names > 0 then
						Note(plan.later, ("%s - first %s"):format(stepTitle, table.concat(names, " and ")))
						stopHere = true
					end
					-- 0.99.158: a quest it wants in the log (its active list) is picked up first, where that can be done now
					for _, p in ipairs(held) do
						local first = PickOpen(p, stepTitle)
						if first then
							after = after or {}
							after[#after + 1] = first
						else
							Note(plan.later, ("%s - first %s in your log"):format(stepTitle, Title(p)))
							stopHere = true
						end
					end
					local place = not stopHere and PlaceOf(start, stepTitle, "Pick up " .. stepTitle)
					if not place then stopHere = true
					else
						local pick = Act("pick", step, start, place, after)
						previous = pick
						if not last then
							-- Its work and its hand-in, then the next step (2026-12-07, the user: "..."; until then a step handed back to its giver ended the plan with a
							-- note). A delivery to someone else is handed in at once. Inside a dungeon: a note, no further.
							previous = WorkAndHand(step, title, { pick })
							if not previous then stopHere = true end
						end
					end
				end
				if stopHere then break end
			end
			-- The quests further up the chain wait on others too (Ramstein, while Duskwing is the step): those that can
			-- be taken now are picked up on the same trip (0.99.158).
			for index = from + 1, #chain do
				local open, held = OpenOf(chain[index])
				for _, p in ipairs(open) do WalkOpen(p, Title(chain[index])) end
				for _, p in ipairs(held) do PickOpen(p, Title(chain[index])) end
			end
		end
	end

	-- Stops: the route, one visit at a time (2026-12-07: chains come back to one NPC - A Recipe For Death: Renferrel,
	-- Faranell, Renferrel, Faranell - so a stop is a visit, not the NPC). Each action has its spot (the NPC and its
	-- place; a quest's work, "do", is a spot of its own) and can be done once every action it waits on is. A visit does
	-- everything ready at its spot, and what that makes ready there too (hand-ins before pick-ups: turn in A, pick up
	-- B). The next visit: the nearest spot worth going to now (Route.TravelSeconds) - one where something waits on what
	-- is done there, or nothing there waits on another place, or the player stands at it (Nathanos gives The Corpulent
	-- One while Duskwing is still to do: taken now). A spot whose ready pick-ups lead nowhere yet while a hand-in there
	-- still waits on a trip elsewhere comes later, in one visit (Je'neu Sancrea: Tsunaman's Trouble in the Deeps first).
	local spots, spotOrder, dependents = {}, {}, {}  -- dependents[action] = { actions that wait on it }
	for _, action in ipairs(actions) do
		local spot = action.kind == "do" and ("do:" .. tostring(action.key))
			or (action.who.name or "?") .. ":" .. math.floor((action.place.wx or action.place.x or 0) + 0.5) .. ":" .. math.floor((action.place.wy or action.place.y or 0) + 0.5)
		action.spot = spot
		if not spots[spot] then
			spots[spot] = { id = spot, who = action.who, place = action.place, actions = {}, visits = 0, work = action.kind == "do" }
			spotOrder[#spotOrder + 1] = spots[spot]
		end
		local list = spots[spot].actions
		list[#list + 1] = action
		for _, before in ipairs(action.after or {}) do
			dependents[before] = dependents[before] or {}
			table.insert(dependents[before], action)
		end
	end
	-- Something at another spot waits on it, now or through what follows it at its own spot (Faranell's hand-in of 447
	-- opens 450 there, which goes to Renferrel): worth doing now. Not so a hand-in whose only follow-up is a pick-up at
	-- the same NPC (Duskwing's, then Ramstein: one visit with The Corpulent One's).
	local urgent = {}
	local function Urgent(action)
		if urgent[action] ~= nil then return urgent[action] end
		urgent[action] = false
		for _, d in ipairs(dependents[action] or {}) do
			if d.spot ~= action.spot or Urgent(d) then urgent[action] = true break end
		end
		return urgent[action]
	end
	local done = {}
	local function Ready(action)
		if done[action] then return false end
		for _, before in ipairs(action.after or {}) do if not done[before] then return false end end
		return true
	end
	local function Worth(spot, seconds)
		if seconds and seconds <= C.PLAN_HERE then return true end
		local waiting = false
		for _, action in ipairs(spot.actions) do
			if Ready(action) then
				if Urgent(action) or action.kind == "do" then return true end
			elseif not done[action] then
				waiting = true
			end
		end
		return not waiting
	end
	local textSeen = {}
	local Travel = ns.Route and ns.Route.TravelSeconds
	local c, x, y = ns.Nav.PlayerWorldPosition()
	local here = c and { c = c, wx = x, wy = y } or nil
	local Many = ns.Route and ns.Route.TravelSecondsMany
	local left = #actions
	while left > 0 do
		-- The times from here to every spot with something ready in one search (review 0.80.3: one search per stop per
		-- pick was hundreds in one frame once the route walks zone by zone).
		local ready, places = {}, {}
		for _, spot in ipairs(spotOrder) do
			for _, action in ipairs(spot.actions) do
				if Ready(action) then ready[#ready + 1] = spot places[#places + 1] = spot.place break end
			end
		end
		local times = here and Many and #places > 0 and Many(here, places) or nil
		local best, bestTime, bestWorth
		for k, spot in ipairs(ready) do
			local seconds = (times and times[k]) or (not Many and here and Travel and Travel(here, spot.place)) or 0
			-- (standing at it: before anything else, whatever the route says - a place it cannot time reads 0 too)
			local pc, pn, pw
			if here and ns.Nav.PlaceWorldPosition then pc, pn, pw = ns.Nav.PlaceWorldPosition(spot.place) end
			if pc and pn and pw and pc == here.c and here.wx and here.wy and (pn - here.wx) ^ 2 + (pw - here.wy) ^ 2 <= C.PLAN_AT * C.PLAN_AT then seconds = -1 end
			local worth = Worth(spot, seconds)
			-- (as near: an NPC before a quest's work - what he gives is taken before the work starts)
			if not best or (worth and not bestWorth) or (worth == bestWorth and (seconds < bestTime or (seconds == bestTime and best.work and not spot.work))) then
				best, bestTime, bestWorth = spot, seconds, worth
			end
		end
		local forced
		if not best then
			-- nothing ready (a loop in the data): the next action as it comes
			for _, action in ipairs(actions) do if not done[action] then forced = action break end end
			best = spots[forced.spot]
		end
		-- the visit: everything ready here, again while that makes more ready here; hand-ins first
		local did = {}
		repeat
			local more = false
			for _, action in ipairs(best.actions) do
				if action == forced or Ready(action) then
					forced = nil
					done[action] = true
					did[#did + 1] = action
					left = left - 1
					more = true
				end
			end
		until not more
		table.sort(did, function(a, b)
			local ka, kb = a.kind == "hand" and 0 or 1, b.kind == "hand" and 0 or 1
			if ka ~= kb then return ka < kb end
			return a.order < b.order
		end)
		best.visits = best.visits + 1
		local stopID = best.visits == 1 and best.id or (best.id .. "#" .. best.visits)
		local hand, pick, work, titles = {}, {}, {}, {}
		for _, action in ipairs(did) do
			table.insert(action.kind == "hand" and hand or action.kind == "do" and work or pick, action.title)
			titles[#titles + 1] = action.title
		end
		local parts = {}
		if #hand > 0 then parts[#parts + 1] = "Turn in " .. table.concat(hand, " and ") end
		if #pick > 0 then parts[#parts + 1] = (#parts > 0 and "pick up " or "Pick up ") .. table.concat(pick, " and ") end
		local text
		if #work > 0 then
			-- a quest's work between its pick-up and its hand-in: "Do Rear Guard Patrol" (its objective once in the log)
			text = "Do " .. table.concat(work, " and ")
		else
			text = table.concat(parts, ", ") .. (best.who.unknown and "" or (((#hand > 0 and #pick == 0) and " to " or " from ") .. (best.who.name or "?")))
		end
		-- (two steps can read the same - Rear Guard Patrol is two quests of one title: the id stays one per step)
		local stepID = textSeen[text] and (text .. "#" .. stopID) or text
		textSeen[text] = true
		-- marks: what is done at the stop, one per quest (the path view draws them as the game's quest marks).
		local marks = {}
		for _, action in ipairs(did) do marks[#marks + 1] = { kind = action.kind, title = action.title, key = action.key } end
		-- stopKey: the NPC and its spot, the same while its pick-ups are taken one by one (FollowPlan: no new arrow then)
		plan.steps[#plan.steps + 1] = { kind = "stop", text = text, where = best.place.where, place = best.place, titles = titles, id = stepID,
			who = best.who, marks = marks, stopKey = best.id }
		here = best.place
	end
	local entrance = EntranceOf(dungeon)
	if entrance then
		plan.steps[#plan.steps + 1] = { kind = "entrance", text = "Go to the entrance of " .. dungeon.name, where = entrance.where or entrance.note,
			place = entrance, titles = {}, id = "entrance:" .. (dungeon.key or dungeon.name) }
	end
	return plan
end

-- Following a plan: db.planActive[character] = dungeon key; the step the arrow points at now (its id), its place and its
-- stop (the NPC: one of two pick-ups there taken, the step's text changes but you are still standing there).
local planPointed, planPlace, planStop

-- 0.99.610 (reports 20261223-043415 / -044302: "...", "its not updating to the new objectives place"): a quest's work stop reads the client's own place for the quest
-- (place.live), and that place moves on with each objective. The arrow followed it only when the step changed; now a
-- step whose live place moved more than Gate.MOVED yards is pointed at again. What the plan did is kept for the F7
-- report (planTrace: the last 60 lines).
Gate.MOVED = 40
if ns.RECORDS then ns.RECORDS.planTrace = true end
function Gate.Trace(what, step, place)
	if not db then return end
	local t = type(db.planTrace) == "table" and db.planTrace or {}
	db.planTrace = t
	local where = "-"
	if type(place) == "table" then
		where = ("map %s %.1f %.1f"):format(tostring(place.mapID or place.c), (place.x or 0) * 100, (place.y or 0) * 100)
		if place.wx and place.wy then where = ("c %s %.0f %.0f"):format(tostring(place.c), place.wx, place.wy) end
	end
	t[#t + 1] = ("%s | %s | %s | %s"):format(date("%H:%M:%S"), tostring(what), tostring(type(step) == "table" and step.id or step or "-"), where)
	while #t > 60 do table.remove(t, 1) end
end
-- Yards between two places; nil when either has no world position, math.huge across continents.
function Gate.PlaceGap(a, b)
	local World = ns.Nav.PlaceWorldPosition
	if not World then return nil end
	local ac, an, aw = World(a)
	local bc, bn, bw = World(b)
	if not (ac and an and aw and bc and bn and bw) then return nil end
	if ac ~= bc then return math.huge end
	return math.sqrt((an - bn) ^ 2 + (aw - bw) ^ 2)
end

-- The learned quest ids' account record (see aliases above QuestID): SpookieUIDB.questAliases, made on first use. Ids
-- saved by a 0.99.158 build in the module's settings - the live ones, each stored profile's, each character's kept UI
-- (Profiles.lua, Original.lua) - move into it once and leave the settings (the key no longer has a default).
local function Aliases()
	if type(SpookieUIDB) ~= "table" then return nil end
	local store = type(SpookieUIDB.questAliases) == "table" and SpookieUIDB.questAliases or {}
	SpookieUIDB.questAliases = store
	local function Take(modules)
		local settings = type(modules) == "table" and modules[MODULE_ID]
		if type(settings) ~= "table" or settings.questAliases == nil then return end
		if type(settings.questAliases) == "table" then
			for key, id in pairs(settings.questAliases) do
				if store[key] == nil and type(id) == "number" then store[key] = id end
			end
		end
		settings.questAliases = nil
	end
	Take(SpookieUIDB.modules)
	for _, profile in pairs(type(SpookieUIDB.profiles) == "table" and SpookieUIDB.profiles or {}) do
		if type(profile) == "table" then Take(profile.modules) end
	end
	for _, kept in pairs(type(SpookieUIDB.characterUI) == "table" and SpookieUIDB.characterUI or {}) do
		local pkg = type(kept) == "table" and kept.pkg
		local settings = type(pkg) == "table" and pkg.settings
		if type(settings) == "table" then Take(settings.modules) end
	end
	return store
end

local function ActivePlanKey()
	return db and db.planActive and db.planActive[ns.CharacterKey()] or nil
end
-- The one quest the running plan is for (the chain page's button), or nil: every quest of the dungeon.
local function ActiveOnly()
	return ActivePlanKey() and db.planOnly and db.planOnly[ns.CharacterKey()] or nil
end

local function DungeonByKey(key)
	for _, dungeon in ipairs(AllDungeons()) do if dungeon.key == key then return dungeon end end
end

-- Points the arrow at the active plan's current step when that step changed; ends the plan inside the dungeon.
-- 0.99.158: the step pointed at is told to Modules/Guide/DungeonPickup.lua (its arrival line, the giver's list read for
-- it, the quests accepted for you, "Picked up X - next: Y"); nil when no plan runs.
local function FollowPlan()
	local key = ActivePlanKey()
	-- Review of 0.99.158: a plan left running while the Dungeon quests tab is off (Guide me's tab, whose option row then
	-- greys; with every tab off too) is not followed: no step for the arrow, DungeonPickup.lua told nothing (its events
	-- go). The plan stays saved, so the tab back on follows it again.
	if key and not (AnyTabOn(db) and db.groupFinderButton ~= false) then key = nil end
	local Pickup = ns.DungeonPickup
	if not key then
		planPointed, planStop = nil, nil
		if Pickup then Pickup.Step(nil) end
		return
	end
	local dungeon = DungeonByKey(key)
	local here = CurrentDungeon()
	if not dungeon or (here and AllDungeons()[here] == dungeon) then
		db.planActive[ns.CharacterKey()] = nil
		planPointed, planStop = nil, nil
		if Pickup then Pickup.Step(nil) end
		if dungeon then ns.Print(("prep plan for %s done - have a good run."):format(dungeon.name)) end
		return
	end
	local only = ActiveOnly()
	local step = Plan(dungeon, only).steps[1]
	-- One quest's plan ends once nothing is left to walk: it is picked up (or in the log, or done).
	if only and not step then
		db.planActive[ns.CharacterKey()] = nil
		if db.planOnly then db.planOnly[ns.CharacterKey()] = nil end
		planPointed, planPlace, planStop = nil, nil, nil
		if Pickup then Pickup.Step(nil) end
		local state = State(only)
		if state == "active" or state == "turnin" or state == "done" then ns.Print(("%s picked up."):format(Title(only))) end
		return
	end
	if step and step.id ~= planPointed and step.place then
		-- The same NPC with a pick-up left, and the arrow already arrived there: no new arrow (it would arrive again
		-- where you stand, sound and all - report 20261118-182118 heard "arrived" twice).
		local sameStop = step.stopKey ~= nil and step.stopKey == planStop and ns.Nav.GetTarget() == nil
		planPointed, planStop = step.id, step.stopKey
		planPlace = step.place
		Gate.Trace(sameStop and "step (same stop, no new arrow)" or "step", step, step.place)
		if Pickup then Pickup.Step(step, dungeon) end
		if not sameStop then ns.Nav.SetTarget(step.place) end
	elseif step and step.place and step.place.live and planPlace then
		-- The same step, its quest's place moved on (the next objective): the arrow follows. Standing at the new place
		-- with the arrow stopped: nothing new to walk to, only the place is noted.
		-- Only an arrow that is the plan's (on its place, or stopped): a detour's (restock, repair) or the corpse run's
		-- stays theirs, and the move is looked at again on the next quest log change.
		local gap = Gate.PlaceGap(planPlace, step.place)
		local target = ns.Nav.GetTarget()
		local mine, p, guard = target == nil, planPlace, 0
		while not mine and type(p) == "table" and guard < 20 do mine, p, guard = p == target, p.next, guard + 1 end
		if gap and gap > Gate.MOVED and mine then
			planPlace = step.place
			local near = ns.Nav.GetTarget() == nil and ns.Nav.Measure(step.place) or nil
			local stay = type(near) == "number" and near <= Gate.MOVED
			Gate.Trace(stay and "moved (you stand there)" or "moved", step, step.place)
			if Pickup then Pickup.Step(step, dungeon, not stay) end
			if not stay then ns.Nav.SetTarget(step.place) end
		end
	elseif not step and Pickup then
		Pickup.Step(nil)
	end
end

-- The player choosing another target ends the plan (2026-10-07 in game: a Blackfathom Deeps plan started some time
-- before took the arrow back after every /reload, over the Library book the player was following). The plan's own
-- steps, the places they chain to, a detour (restock, repair) and the corpse run do not end it.
local function PartOfPlan(place)
	local p, guard = planPlace, 0
	while type(p) == "table" and guard < 20 do
		if p == place then return true end
		p, guard = p.next, guard + 1
	end
	return false
end
if ns.Nav and ns.Nav.OnTarget then
	ns.Nav.OnTarget(function(place)
		local key = ActivePlanKey()
		-- a sample (Test mode's stand-in target, Nav.TestTarget) ends nothing: the player's target comes back after it
		if not key or type(place) ~= "table" or place.detour or place.corpse or place.sample or PartOfPlan(place) then return end
		local dungeon = DungeonByKey(key)
		db.planActive[ns.CharacterKey()] = nil
		if db.planOnly then db.planOnly[ns.CharacterKey()] = nil end
		planPointed, planPlace, planStop = nil, nil, nil
		if ns.DungeonPickup then ns.DungeonPickup.Step(nil) end
		Gate.Trace("stopped by target: " .. tostring(place.title) .. (place.questFollow and (" (quest " .. tostring(place.questFollow) .. ")") or ""), nil, place)
		ns.Print(("prep plan for %s stopped - you chose another target."):format(dungeon and dungeon.name or "the dungeon"))
	end)
end

local function StartPlan(dungeon, only)
	if not (db and dungeon and dungeon.key) then return end
	db.planActive = db.planActive or {}
	db.planActive[ns.CharacterKey()] = dungeon.key
	db.planOnly = db.planOnly or {}
	db.planOnly[ns.CharacterKey()] = only
	planPointed, planStop = nil, nil
	FollowPlan()
end

local function StopPlan()
	if db and db.planActive then db.planActive[ns.CharacterKey()] = nil end
	if db and db.planOnly then db.planOnly[ns.CharacterKey()] = nil end
	planPointed, planPlace, planStop = nil, nil, nil
	if ns.DungeonPickup then ns.DungeonPickup.Step(nil) end
end

-- Views that show these quests outside this file (Modules/Guide/DungeonsFinder.lua) are told when the quest log,
-- the level or the client's answers change, after the same short pause the page waits.
local listeners = {}

-- A state wider than its column (STATE_MAX): "First: <quest> · <giver>" keeps the quest whole and shortens the giver
-- to its last word, then leaves it out (2026-12-07; the row's tooltip has the whole line: row.longState).
local function FitState(row, state)
	row.state:SetText(state)
	if TextWidth(row.state) <= C.STATE_MAX then return state end
	local head, giver = state:match("^(.-) · (.+)$")
	if not head then return state end
	local last = giver:match("(%S+)$")
	if last and last ~= giver then
		row.state:SetText(head .. " · " .. last)
		if TextWidth(row.state) <= C.STATE_MAX then return head .. " · " .. last end
	end
	return head
end

-- One quest row: the state right-aligned in a column as wide as its text (at most STATE_MAX), the part label after
-- the title, the title in the rest, ending in "..." when it does not fit (the tooltip has it). row.layout: as above.
local function LayoutQuestRow(row, title, part, state)
	local rowW = C.QUEST_W - 2
	row.state:SetText(state)
	local stateW = math.max(1, math.min(TextWidth(row.state), C.STATE_MAX))
	row.state:SetWidth(stateW)
	row.part:SetText(part or "")
	row.part:SetShown(part ~= nil)
	local partW = part and TextWidth(row.part) or 0
	local room = rowW - C.QUEST_PAD * 2 - C.STATE_GAP - stateW - (part and (C.PART_GAP + partW) or 0)
	row.title:SetText(title)
	local full = TextWidth(row.title)
	local titleW = math.max(1, math.min(full, room))
	row.title:SetWidth(titleW)
	row.truncated = full > room
	row.part:ClearAllPoints()
	row.part:SetPoint("LEFT", row, "LEFT", C.QUEST_PAD + titleW + C.PART_GAP, 0)
	row.part:SetWidth(math.max(1, partW))
	row.layout = { rowW = rowW, titleX = C.QUEST_PAD, titleW = titleW, titleFull = full, partX = part and (C.QUEST_PAD + titleW + C.PART_GAP) or nil,
		partW = part and partW or nil, stateX = rowW - C.QUEST_PAD - stateW, stateW = stateW }
end

function RefreshQuests()
	FollowPlan()
	for _, fn in ipairs(listeners) do fn() end
	if not page or not page:IsShown() then
		-- (pin engine stage 1: the chosen dungeon's quest givers on the map follow the quest log with the page closed too -
		-- only when a quest came, went or got done, or the level changed: not on every kill or loot tick)
		if ns.Nav.LayerShown and ns.Nav.LayerShown("dungeonQuests") then
			local n, done = ns.Plain(C_QuestLog.GetNumQuestLogEntries(), "number") or 0, 0
			for i = 1, n do
				local info = C_QuestLog.GetInfo(i)
				if info and not info.isHeader and info.questID and C_QuestLog.IsComplete(info.questID) then done = done + 1 end
			end
			local sig = n * 1000 + done + (ns.Plain(UnitLevel("player"), "number") or 0) * 1000000
			if sig ~= Gate.pinSig then Gate.pinSig = sig ns.Nav.RefreshPins("dungeonQuests") end
		end
		return
	end
	local dungeon = AllDungeons()[selected]
	RefreshList()
	FindDungeonMaps()
	page.mapButton:SetShown(dungeonMapIDs[selected] ~= nil)
	page.entrance:SetShown(EntranceOf(dungeon) ~= nil)
	-- The name alone on its line, never under the buttons (the map button hangs off the entrance button's left).
	local reserved = page.mapButton:IsShown() and (page.entrance:GetWidth() + 6 + page.mapButton:GetWidth())
		or page.entrance:IsShown() and page.entrance:GetWidth() or 0
	page.name:SetText(dungeon.name)
	local nameRoom = C.QUEST_W - reserved - 12
	local nameFull = TextWidth(page.name)
	page.name:SetWidth(math.max(1, math.min(nameFull, nameRoom)))
	page.header = { nameW = math.min(nameFull, nameRoom), nameFull = nameFull, room = nameRoom } -- docs/harness/run.lua
	local notes = { LevelRange(dungeon) }
	if dungeon.forever then notes[#notes + 1] = dungeon.open and "New in Forever" or "New in Forever, not yet open" end
	if dungeon.entry and dungeon.entry > 0 then
		local short = UnitLevel("player") < dungeon.entry
		notes[#notes + 1] = short and ("|cffe2a63aEnter from level " .. dungeon.entry .. "|r") or ("Enter from level " .. dungeon.entry)
	end
	if dungeon.side and dungeon.side ~= "B" then notes[#notes + 1] = (dungeon.side == "A" and "Alliance" or "Horde") .. " quests" end
	if dungeon.hint then notes[#notes + 1] = dungeon.hint elseif dungeon.zone then notes[#notes + 1] = dungeon.zone end
	page.notes:SetText(table.concat(notes, "  ·  "))
	-- The line wraps rather than ends in "..."; the list starts under it.
	local notesHeight = math.ceil(page.notes:GetStringHeight())
	page.notes:SetHeight(math.max(1, notesHeight))
	page.questScroll:SetPoint("TOPLEFT", C.LIST_WIDTH + 12, -(60 + notesHeight + 8))

	local shown, y, stillThere = 0, 1, false
	unfold:Hide()
	for _, entry in ipairs(ShownQuests(dungeon)) do
		local key = entry.key
		shown = shown + 1
		local row = questRows[shown]
		row.key = key
		local _, label, colorKey = State(key)
		local short = FitState(row, SHORT[label] or label)
		LayoutQuestRow(row, Title(key), entry.part, short)
		row.longState = short ~= label and label or nil
		row.title:SetTextColor(Style.Color((colorKey == "muted") and "muted" or "text"))
		row.state:SetTextColor(Style.Color(colorKey))
		row.fill:SetShown(key == selectedQuest)
		row.marker:SetShown(key == selectedQuest)
		if key == selectedQuest then row.hover:Hide() end
		row.hair:SetShown(shown > 1)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 1, -y)
		row:Show()
		y = y + C.QUEST_ROW
		if key == selectedQuest then
			stillThere = true
			local height = FillUnfold(key)
			unfold:ClearAllPoints()
			unfold:SetPoint("TOPLEFT", 1, -y)
			unfold:SetHeight(height)
			unfold:Show()
			y = y + height
		end
	end
	for i = shown + 1, #questRows do questRows[i]:Hide() end
	if not stillThere then selectedQuest = nil unfold:Hide() end
	page.questChild:SetHeight(math.max(1, y + 1))
	page.questChild:SetShown(shown > 0)
	page.questsShown = shown -- docs/harness/run.lua
	if shown == 0 then
		page.empty:SetText(dungeon.forever and not dungeon.open and "Not open yet: its quests are unknown." or "No quests for your faction in the database.")
	end
	page.empty:SetShown(shown == 0)
	VerifyWithClient(dungeon)
	ns.Nav.RefreshPins("dungeonQuests")
end

-- Test mode's stand-in dungeon (below): while it is held, the choice before it is kept to put back.
local standIn = { on = false, held = false, prev = nil, prevQuest = nil }

-- auto: the page chose it on opening (BestDungeon), not the player, so it is not remembered. The player's own choice
-- ends a stand-in's hold: Stop then leaves it.
local function SelectDungeon(index, auto)
	selected = index
	selectedQuest = nil
	if not auto then
		standIn.held = false
		RememberDungeon(index)
	end
	page.questScroll:SetVerticalScroll(0)
	RefreshQuests()
end

local function SelectQuest(key)
	selectedQuest = (selectedQuest ~= key) and key or nil -- a second click folds it up again
	RefreshQuests()
end

-- Rows of both lists share one look: panelHi under the pointer, the darker field fill and a 2-wide cyan edge when
-- chosen (the only cyan on the page).
local function RowStates(row)
	row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.fill = Style.Solid(row, "BACKGROUND", "field")
	row.fill:SetAllPoints()
	row.fill:Hide()
	row.marker = Style.Solid(row, "ARTWORK", "accent")
	row.marker:SetPoint("TOPLEFT")
	row.marker:SetPoint("BOTTOMLEFT")
	row.marker:SetWidth(2)
	row.marker:Hide()
end

local function BuildQuestRow(parent, index)
	local row = CreateFrame("Button", nil, parent)
	row:SetSize(C.QUEST_W - 2, C.QUEST_ROW)
	row:SetPoint("TOPLEFT", 1, -1 - (index - 1) * C.QUEST_ROW)
	RowStates(row)
	row.hair = Style.Solid(row, "BORDER", "hair")
	row.hair:SetPoint("TOPLEFT")
	row.hair:SetPoint("TOPRIGHT")
	row.hair:SetHeight(1)
	row.state = Style.Text(row, 11, "muted")
	row.state:SetPoint("RIGHT", -C.QUEST_PAD, 0)
	row.state:SetJustifyH("RIGHT")
	row.state:SetWordWrap(false)
	row.title = Style.Text(row, 12, "text")
	row.title.cutWithTip = true -- the room left by the state and the part label; the row's tooltip has the whole title
	row.title:SetPoint("LEFT", C.QUEST_PAD, 0)
	row.title:SetJustifyH("LEFT")
	row.title:SetWordWrap(false)
	row.part = Style.Text(row, 11, "muted")
	row.part:SetJustifyH("LEFT")
	row.part:SetWordWrap(false)
	row:SetScript("OnEnter", function(self)
		self.hover:SetShown(self.key ~= selectedQuest)
		if not (self.truncated or self.longState) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.title:GetText(), Style.Color("text"))
		if self.part:IsShown() then GameTooltip:AddLine(self.part:GetText(), Style.Color("muted")) end
		local r, g, b = self.state:GetTextColor()
		GameTooltip:AddLine(self.longState or self.state:GetText(), r, g, b)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		GameTooltip:Hide()
	end)
	row:SetScript("OnClick", Guard(function(self) SelectQuest(self.key) end))
	return row
end

local function GoLine(parent)
	local line = CreateFrame("Frame", nil, parent)
	line:SetSize(parent:GetWidth(), 24)
	line.go = Widgets.Button(line, "Arrow", Guard(function(self)
		if self.place then ns.Nav.Lead(self.place, "dungeons") end
	end))
	line.go:SetPoint("RIGHT", -10, 0)
	line.go:SetSize(52, 20)
	line.label = Style.Text(line, 11, "muted")
	line.label:SetPoint("LEFT", 12, 0)
	line.label:SetWidth(64)
	line.label:SetJustifyH("LEFT")
	line.who = Style.Text(line, 12, "text")
	line.who:SetPoint("LEFT", line.label, "RIGHT", 4, 0)
	line.who:SetWordWrap(false)
	line.where = Style.Text(line, 11, "muted")
	line.where:SetPoint("LEFT", line.who, "RIGHT", 0, 0)
	line.where:SetPoint("RIGHT", line.go, "LEFT", -10, 0)
	line.where:SetJustifyH("LEFT")
	line.where:SetWordWrap(false)
	line:SetScript("OnEnter", function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(self.tip, 0.86, 0.87, 0.88, true)
		GameTooltip:Show()
	end)
	line:SetScript("OnLeave", function() GameTooltip:Hide() end)
	line:Hide()
	return line
end

local function BuildUnfold(parent)
	unfold = CreateFrame("Frame", nil, parent)
	unfold:SetWidth(C.QUEST_W - 2)
	-- The chosen row's field fill carries on under it, so row and unfold read as one.
	Style.Solid(unfold, "BACKGROUND", "field"):SetAllPoints()
	unfold.info = Style.Text(unfold, 11, "muted")
	unfold.info:SetPoint("TOPLEFT", 12, -10)
	unfold.info:SetWidth(C.QUEST_W - 2 - 24)
	unfold.info:SetJustifyH("LEFT")
	unfold.info:SetWordWrap(false)
	unfold.pick = GoLine(unfold)
	unfold.via = GoLine(unfold)
	unfold.hand = GoLine(unfold)
	unfold.next = GoLine(unfold)
	unfold:Hide()
end

local function BuildDungeonRow(list, index)
	local row = CreateFrame("Button", nil, list)
	row:SetSize(C.LIST_WIDTH - 2, C.ROW)
	row:SetPoint("TOPLEFT", 1, -1 - (index - 1) * C.ROW)
	RowStates(row)
	row.name = Style.Text(row, 12, "text")
	row.name:SetPoint("LEFT", C.NAME_X, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.name.cutWithTip = true -- cut only when it cannot fit; the tooltip has the whole name
	row.chip = CreateFrame("Frame", nil, row)
	row.chip:SetSize(C.CHIP_W, C.CHIP_H)
	row.chip.fill = row.chip:CreateTexture(nil, "ARTWORK")
	row.chip.fill:SetAllPoints()
	row.chip.text = Style.Text(row.chip, 11, "muted")
	row.chip.text:SetPoint("CENTER", 0, 0)
	row.chip:Hide()
	-- The range, aligned on its dash: Expressway's digits are proportional ("1" is half a "0"), so one right-aligned
	-- string would leave the dashes of "13-18" and "24-29" out of line.
	local rangeX = C.LIST_WIDTH - 2 - C.RANGE_RIGHT - C.RANGE_W
	row.low = Style.Text(row, 11, "muted")
	row.low:SetPoint("RIGHT", row, "LEFT", rangeX + C.RANGE_LOW, 0)
	row.low:SetWidth(C.RANGE_LOW)
	row.low:SetJustifyH("RIGHT")
	row.dash = Style.Text(row, 11, "muted")
	row.dash:SetPoint("LEFT", row, "LEFT", rangeX + C.RANGE_LOW, 0)
	row.dash:SetWidth(C.RANGE_DASH)
	row.dash:SetJustifyH("CENTER")
	row.high = Style.Text(row, 11, "muted")
	row.high:SetPoint("LEFT", row, "LEFT", rangeX + C.RANGE_LOW + C.RANGE_DASH, 0)
	row.high:SetWidth(C.RANGE_HIGH)
	row.high:SetJustifyH("LEFT")
	row:SetScript("OnEnter", function(self)
		self.hover:SetShown(index ~= selected)
		-- The full name when it was cut, and what the chip means.
		local dungeon = AllDungeons()[index]
		if not (self.truncated or dungeon.forever) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(dungeon.name, Style.Color("text"))
		GameTooltip:AddLine(LevelRange(dungeon), Style.Color("muted"))
		if dungeon.forever then
			GameTooltip:AddLine(dungeon.open and "New in Forever" or "New in Forever, not open yet", Style.Color(dungeon.open and "info" or "muted"))
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		GameTooltip:Hide()
	end)
	row:SetScript("OnClick", Guard(function() SelectDungeon(index) end))
	return row
end

-- opts.embedded (menu v3: the Group Finder tab's area under the Dungeons page's title row, UI/Panel.lua): no title of its
-- own, the list from y 0 (the right column 10 higher than under a title). No introduction or "?" on an options page
-- (user, 2026-11-09: how-to plates do not belong in SpookieUI's options).
local function Build(frame, opts)
	page = frame
	opts = opts or {}
	local embedded = opts.embedded and opts.titleAnchor ~= nil
	local top, lift = 36, 0 -- the list's top; how much higher the right column sits
	if embedded then
		top, lift = 0, 10
	else
		local title = Style.Text(frame, 18, "text")
		title:SetPoint("TOPLEFT", 0, 0)
		title:SetText("Dungeons")
	end

	-- Dungeon list: scrolls with the wheel, since the classic list and Forever's nine are more than a page.
	local listScroll = CreateFrame("ScrollFrame", nil, frame)
	listScroll:SetPoint("TOPLEFT", 0, -top)
	listScroll:SetPoint("BOTTOMLEFT", 0, 0)
	listScroll:SetWidth(C.LIST_WIDTH)
	page.listScroll = listScroll
	listScroll:EnableMouseWheel(true)
	listScroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * C.ROW * 3)))
	end)
	local list = CreateFrame("Frame", nil, listScroll)
	list:SetSize(C.LIST_WIDTH, #AllDungeons() * C.ROW + 2)
	listScroll:SetScrollChild(list)
	Style.Solid(list, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(list, "line")
	for index in ipairs(AllDungeons()) do dungeonRows[index] = BuildDungeonRow(list, index) end

	local left = C.LIST_WIDTH + 12
	page.name = Style.Text(frame, 15, "text")
	page.name.cutWithTip = true -- never under the buttons; the list row on the left names it whole
	page.name:SetPoint("TOPLEFT", left, -38 + lift)
	page.name:SetJustifyH("LEFT")
	page.name:SetWordWrap(false)
	page.notes = Style.Text(frame, 11, "muted")
	page.notes:SetPoint("TOPLEFT", left, -60 + lift)
	page.notes:SetPoint("RIGHT", frame, "LEFT", ns.Panel.CONTENT, 0)
	page.notes:SetJustifyH("LEFT")
	page.notes:SetJustifyV("TOP")
	page.notes:SetWordWrap(true)
	page.entrance = Widgets.Button(frame, "Arrow to the entrance", Guard(function()
		local dungeon = AllDungeons()[selected]
		local place = EntranceOf(dungeon)
		if place then ns.Nav.Lead(place, "dungeons") end
		WatchCaves()
	end))
	page.entrance:SetPoint("TOPRIGHT", frame, "TOPLEFT", ns.Panel.CONTENT, -34 + lift)
	page.mapButton = Widgets.Button(frame, "Map", Guard(function() ShowDungeonMap(selected) end))
	page.mapButton:SetPoint("RIGHT", page.entrance, "LEFT", -6, 0)

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", left, -82 + lift)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", ns.Panel.CONTENT, 0)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * C.QUEST_ROW * 2)))
	end)
	-- The quests are one block (panel fill, line border) with hairlines between the rows, like the dungeon list.
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(C.QUEST_W, 1)
	scroll:SetScrollChild(child)
	Style.Solid(child, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(child, "line")
	page.questScroll, page.questChild = scroll, child
	local most = 0
	for _, dungeon in ipairs(AllDungeons()) do most = math.max(most, #(dungeon.quests or {})) end
	for index = 1, most do questRows[index] = BuildQuestRow(child, index) end
	BuildUnfold(child)
	page.empty = Style.Text(frame, 12, "muted")
	page.empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -6)
	page.empty:SetText("No quests for your faction in the database.")

	-- The Looking For Group window's three side tabs (DungeonsFinder.lua), each its own switch since 0.89.2, in the tabs'
	-- own order: right-aligned in the top row (the title row of its own window; embedded, the area's top right).
	local function TabCheck(key, label, width, tip, rightOf)
		local labelButton = CreateFrame("Button", nil, frame)
		if rightOf then
			labelButton:SetPoint("RIGHT", rightOf, "LEFT", -18, 0)
		else
			labelButton:SetPoint("TOPRIGHT", frame, "TOPLEFT", ns.Panel.CONTENT, embedded and 0 or -2)
		end
		labelButton:SetSize(width, 16)
		labelButton.text = Style.Text(labelButton, 12, "text")
		labelButton.text:SetPoint("RIGHT", 0, 0)
		labelButton.text:SetText(label)
		local check = Widgets.Checkbox(frame, { onChange = Guard(function(value)
			ns.SetOption(MODULE_ID, key, value and true or false)
		end) })
		check:SetPoint("RIGHT", labelButton.text, "LEFT", -8, 0)
		labelButton:SetScript("OnClick", function() check:Click() end)
		labelButton:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
			GameTooltip:SetText(label, 1, 1, 1)
			GameTooltip:AddLine(tip, nil, nil, nil, true)
			GameTooltip:Show()
		end)
		labelButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
		check:SetValue(db and db[key] ~= false)
		return check
	end
	page.formeCheck = TabCheck("forMeTab", "For me tab", 70, "A For me tab on the side of the Looking For Group window: every upgrade you can get, ranked for you.")
	page.lootCheck = TabCheck("lootTab", "Loot tab", 56, "A Dungeon loot tab on the side of the Looking For Group window: what each boss drops, a wishlist and a search over every dungeon.", page.formeCheck)
	page.finderCheck = TabCheck("groupFinderButton", "Quests tab", 70, "A Dungeon quests tab on the side of the Looking For Group window shows these quests inside it.", page.lootCheck)
end

-- docs/harness/run.lua: the page's parts, to check the columns and the same-title rows.
function ns.DungeonPageParts()
	return { page = page, dungeonRows = dungeonRows, questRows = questRows, dungeons = AllDungeons(), Select = SelectDungeon,
		SelectQuest = SelectQuest, ShownQuests = ShownQuests, LayoutDungeonRow = LayoutDungeonRow, LayoutQuestRow = LayoutQuestRow }
end

--------------------------------------------------------------------------------
-- Map layers
--------------------------------------------------------------------------------

-- The way out, on the instance's own map: where the entrance portal drops you (the data file's exit), which is
-- next to the exit portal. Converted by the game like every other world position, so it lands on the right map.
local function ExitOf(dungeon)
	local exit = dungeon.exit
	if not exit then return end
	return { c = exit.c, wx = exit.x, wy = exit.y, title = dungeon.name, note = "Dungeon exit" }
end

-- The entrance pin's look: Blizzard's own world map entrance swirls, the "Dungeon" atlas (a blue-teal swirling
-- vortex with a dark rim and a soft gold halo) and the "Raid" atlas (the same vortex in green) - the user, 2026-10-03:
-- "...". Both sit in ObjectIconsAtlas (file 1121272) in Forever's
-- atlas table (UiTextureAtlasMember, build 1.60.1.69893) unflagged, 50 x 50 drawn at 32 x 32 (the size Blizzard's
-- DungeonEntrancePin and the map legend use); the swirl fills about two thirds of that, the rest is halo, hence
-- ENTRANCE_SCALE. Navigation shows the atlas when C_Texture.GetAtlasInfo has it and our files otherwise: Portal.png /
-- RaidPortal.png, drawn in the same manner by docs/make-portal-icons.ps1. (The grey tombstone near Moonbrook in the
-- Westfall screenshot of 2026-10-03 was the graveyard pin, poi-graveyard-neutral, not the "Dungeon" atlas.)
-- PortalBlue / PortalPurple (stone arches) carry flag 8 like VignetteKill, the one atlas seen missing in game.
C.MAP_MEDIA = Style.MEDIA .. "Map\\"
C.PORTAL, C.RAID_PORTAL = C.MAP_MEDIA .. "Portal.png", C.MAP_MEDIA .. "RaidPortal.png"
C.PORTAL_ATLAS, C.RAID_ATLAS = "Dungeon", "Raid"
C.ENTRANCE_SCALE = 1.6

-- Dungeons and raids, for the entrance pins: raids have an entrance and a level, no quests (Data/Dungeons.lua).
local function AllEntrances()
	local list = {}
	for _, dungeon in ipairs(AllDungeons()) do list[#list + 1] = dungeon end
	for _, raid in ipairs(ns.Data.Raids or {}) do list[#list + 1] = raid end
	return list
end

-- /spookie map: where each dungeon entrance comes from and whether it lands on the open map.
function ns.DungeonEntranceReport(mapID)
	local known = 0
	for _ in pairs(ClientEntrances()) do known = known + 1 end
	local function Look(atlas, file) return C_Texture.GetAtlasInfo(atlas) and ("atlas " .. atlas) or ("file " .. file) end
	ns.Print(("  dungeon entrances the client knows: %d | pin look: %s, %s"):format(known, Look(C.PORTAL_ATLAS, C.PORTAL), Look(C.RAID_ATLAS, C.RAID_PORTAL)))
	for _, dungeon in ipairs(AllEntrances()) do
		local ok, place = pcall(EntranceOf, dungeon)
		local x, y
		if ok and place then x, y = ns.Nav.PlaceOnMap(place, mapID) end
		ns.Print(("  %s: %s, map %s, world %s %s %s -> %s"):format(dungeon.name,
			not ok and ("ERROR " .. tostring(place)) or not place and "no place" or place.mouth and "mouth" or place.inCave and "data, in the cave" or place.mapID and "client" or "data",
			tostring(ok and place and place.mapID), tostring(ok and place and place.c), tostring(ok and place and place.wx and math.floor(place.wx)),
			tostring(ok and place and place.wy and math.floor(place.wy)), x and ("%.3f, %.3f"):format(x, y) or "not on this map"))
	end
end

local function EntrancePins(mapID)
	WatchCaves()
	local list = {}
	for _, dungeon in ipairs(AllEntrances()) do
		local exit = ExitOf(dungeon)
		-- Not "exit and Nav.PlaceOnMap(...)": an and-expression keeps only the first of the two values, so y was always
		-- nil and every entrance and exit pin was dropped (0.27.1-0.43.0, "no instance entrance at all").
		local ex, ey
		if exit then ex, ey = ns.Nav.PlaceOnMap(exit, mapID) end
		if ex then
			list[#list + 1] = { x = ex, y = ey, atlas = "poi-door-up", icon = Style.MEDIA .. "Arrow.png", color = { 0.35, 0.9, 0.35 }, title = "Exit: " .. dungeon.name, lines = { "The way out" }, place = exit, kind = "exit", alone = true }
		end
		-- `more`: other ways in (Data/Dungeons.lua: The Barrow Deeps from Winterspring too), a pin each
		for way = 0, dungeon.more and #dungeon.more or 0 do
		local place
		if way == 0 then place = EntranceOf(dungeon) else place = PlaceOf(dungeon.more[way], dungeon.name, "Dungeon entrance") end
		local x, y
		if place then x, y = ns.Nav.PlaceOnMap(place, mapID) end
		if x then
			local lines = { LevelRange(dungeon) .. (dungeon.raid and ", raid" or "") }
			if dungeon.entry and dungeon.entry > 0 then lines[#lines + 1] = "Enter from level " .. dungeon.entry end
			if dungeon.forever then lines[#lines + 1] = "New in Forever" end
			if dungeon.hint then lines[#lines + 1] = dungeon.hint end
			if place.mouth or place.inCave then lines[#lines + 1] = place.note end
			-- (0.99.522, report 20261214-193502: "...")
			local closed = dungeon.raid and ns.FindWorld and ns.FindWorld.ClosedRaid(dungeon.map) ~= nil or false
			if closed then table.insert(lines, 1, "|cffff8040Not open yet|r") end
			local pin = { desaturate = closed or nil, badgeIcon = closed and "Interface\\Common\\mini-hourglass" or nil, badgeBox = closed and { 15, 14, 12, 12 } or nil,
				x = x, y = y, atlas = dungeon.raid and C.RAID_ATLAS or C.PORTAL_ATLAS, icon = dungeon.raid and C.RAID_PORTAL or C.PORTAL,
				scale = C.ENTRANCE_SCALE, title = dungeon.name, lines = lines, place = place, kind = dungeon.raid and "raid" or "dungeon" }
			-- Right-click: this dungeon's quests in the Looking For Group window (Modules/Guide/DungeonsFinder.lua).
			-- Raids are not in that list: no right-click for them; nor while Dungeon quests and Dungeon loot are both off
			-- (For me shows no dungeon). The hint names the tab it opens on.
			local kit = ns.DungeonFinderKit
			-- 0.99.558 (the user 2026-12-18: "..."): the dungeon map window
			-- (Modules/DungeonMap) when it is on and has this place's rooms - raids too; else the Looking For Group map as before
			local MW, MM = ns.DungeonMapWindow, ns.DungeonMapModel
			local mapSettings = ns.GetDB and ns.GetDB("dungeonMapWindow")
			local mapOn = MW and MW.Open and MM and MM.Data and mapSettings and mapSettings.enabled ~= false
			if mapOn and dungeon.key and MM.Data(dungeon.key) then
				local key = dungeon.key
				pin.rightClickHint = "its map"
				pin.onRightClick = Guard(function() MW.Open(key) end)
			elseif not dungeon.raid and dungeon.key and kit and kit.ShowsDungeons and kit.ShowsDungeons() then
				local key = dungeon.key
				-- 0.99.116 (the user's decision 6): its map in the window's Dungeon loot (DungeonsFinderMap.lua OpenMap).
				local loot = ns.DungeonLoot ~= nil and kit.LootOn and kit.LootOn()
				pin.rightClickHint = loot and "its map in Looking For Group" or (kit.QuestsOn() and "dungeon quests" or "dungeon loot")
				pin.onRightClick = Guard(function()
					local DF = ns.DungeonFinder
					if loot and DF and DF.OpenMap then DF.OpenMap(key)
					elseif DF and DF.OpenDungeon then DF.OpenDungeon(key) end
				end)
			end
			list[#list + 1] = pin
		end
		end
	end
	return list
end

local function QuestGiverPins(mapID)
	local list = {}
	local dungeon = AllDungeons()[selected]
	for _, key in ipairs(dungeon and dungeon.quests or {}) do
		local quest = ns.Data.Quests[key]
		local state = quest and ForMe(quest, key) and State(key)
		if state == "available" or state == "blocked" or state == "turnin" or state == "info" then
			local place = NextStep(key)
			local x, y
			if place then x, y = ns.Nav.PlaceOnMap(place, mapID) end
			if x then
				list[#list + 1] = { x = x, y = y, atlas = state == "turnin" and "QuestTurnin" or "QuestNormal",
					icon = state == "turnin" and "Interface\\GossipFrame\\ActiveQuestIcon" or "Interface\\GossipFrame\\AvailableQuestIcon", title = place.title,
					lines = { place.note, "For: " .. Title(key) .. " (" .. dungeon.name .. ")" }, place = place, kind = "quest" }
			end
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- What other views use: the Dungeon quests tab in the Looking For Group window (Modules/Guide/DungeonsFinder.lua)
-- draws the same dungeons and quests with the same rules, so the rules stay here, once.
--------------------------------------------------------------------------------

-- The quests of the dungeon with this instance map (or this name) as SpookieUI judges them, for SpookieUI Map's dungeon
-- view (its Quests tab, the bridge's Spookie.SetDungeonQuests; report 2026-11-18 in Stratholme: the tab asked for
-- Questie, Dungeon Journal or NeedRoll and stayed empty). The rows this character sees (ShownQuests: side and class),
-- each { id, key, title, level, min, group, state, kind = State's key, tone, lines }: group "In your log" (to turn in first), "Available",
-- "Not yet" (an earlier quest open, a level short, a Forever quest the client has not named yet), "Done" (done,
-- skipped, no longer offered, not in this client); in that order, then by level and title. state and tone are State's
-- label and colour key; lines what the tooltip says (where it starts and ends, the side of the dungeon its targets are
-- on, the goal). nil for a dungeon SpookieUI does not know (the map then shows what it shows without us).
local GROUP_OF = { turnin = 1, active = 1, available = 2, blocked = 3, level = 3, info = 3, done = 4, closed = 4, unknown = 4 }
local GROUP_NAMES = { "In your log", "Available", "Not yet", "Done" }
-- The row's right-hand word (State's label is the tooltip's): kept short so the title keeps its room.
local SHORT = { turnin = "Turn in", active = "In log", available = "", blocked = "Needs earlier", info = "New",
	done = "Done", closed = "Closed", unknown = "Not in client" }
local function ForMap(instanceMapID, name)
	local dungeon
	for _, d in ipairs(AllDungeons()) do
		if (instanceMapID and instanceMapID ~= 0 and d.map == instanceMapID) or (name and d.name == name) then dungeon = d break end
	end
	if not dungeon then return nil end
	ApplySavedIDs()
	VerifyWithClient(dungeon)
	local QuestWing = ns.DungeonTracker and ns.DungeonTracker.QuestWing
	local out = {}
	for _, entry in ipairs(ShownQuests(dungeon)) do
		local key = entry.key
		local quest = ns.Data.Quests[key] or {}
		local state, label, tone = State(key)
		local group = GROUP_OF[state] or 3
		local lines = {}
		if entry.part then lines[#lines + 1] = entry.part end
		local level = tonumber(quest.level) or 0
		if level > 0 then
			lines[#lines + 1] = ("Level %d%s"):format(level, (tonumber(quest.min) or 0) > 0 and (" (from %d)"):format(quest.min) or "")
		end
		lines[#lines + 1] = "Starts: " .. Where(quest.start)
		if quest.finish then lines[#lines + 1] = "Turn in: " .. Where(quest.finish) end
		local wing = QuestWing and QuestWing(key)
		if wing then lines[#lines + 1] = "Inside: the " .. wing .. " side" end
		if type(quest.goal) == "string" and quest.goal ~= "" then lines[#lines + 1] = quest.goal end
		out[#out + 1] = { id = QuestID(key), key = key, title = Title(key), level = level, min = tonumber(quest.min) or 0,
			group = GROUP_NAMES[group], rank = group, state = label, kind = state, tone = tone, lines = lines,
			short = state == "level" and label or SHORT[state] or label }
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.level ~= b.level then return a.level < b.level end
		return a.title < b.title
	end)
	return out
end

-- SpookieUI Map's Quests tab takes its list from ForMap while the Looking For Group window's quest data runs (any of its
-- tabs on, as the events above); off, the tab is the map's own again. Called by each settings change (Refresh): the
-- map's folder loads at SpookieUI's ADDON_LOADED, before the modules start at PLAYER_LOGIN.
local GuardedForMap = Guard(ForMap) -- (one function: the bridge redraws the tab only when the provider changes)
local function ToMap()
	local api = rawget(_G, "OpenMapAPI")
	local bridge = type(api) == "table" and type(api.Spookie) == "table" and api.Spookie or nil
	if not (bridge and type(bridge.SetDungeonQuests) == "function") then return false end
	local ok = pcall(bridge.SetDungeonQuests, AnyTabOn(db) and GuardedForMap or nil)
	return ok
end

ns.DungeonGuide = {
	ForMap = ForMap,
	-- The quest data runs (any of the Looking For Group window's tabs on): ForMap's answers are kept fresh then (the
	-- client's answers come in through this file's events). The world map's dungeon panel lists quests only then.
	QuestsOn = function() return AnyTabOn(db) end,
	Walk = Walk, -- (0.99.131: one draw of the dungeon panel judges each quest's way once)
	All = AllDungeons, Quests = ShownQuests, State = State, NextStep = NextStep, PlaceOf = PlaceOf, Where = Where,
	Title = Title, Chain = Chain, Previous = Previous, OpenPrerequisite = OpenPrerequisite, OutsideFirst = function(key) return Walk(OutsideFirst, key) end, Fit = Fit, LevelRange = LevelRange,
	EntranceOf = EntranceOf, QuestID = QuestID, ClassName = ClassName, ViaOpen = ViaOpen, Progress = Progress,
	Best = BestDungeon, Remember = RememberDungeon, ShowMap = ShowDungeonMap, WatchCaves = WatchCaves,
	ClientTitle = function(key) return clientTitle[key] end,
	-- Read only (docs/harness/guidestandins.lua): the page's chosen dungeon, its name and key.
	Selected = function()
		local dungeon = AllDungeons()[selected]
		if dungeon then return dungeon.name, dungeon.key end
	end,
	EntrancePins = function(mapID) return EntrancePins(mapID) end, -- docs/harness/dungeons.lua
	FirstStep = FirstStep, StartWords = StartWords, Target = Target, Followups = function(key) return Followups(key) end,
	Plan = Plan, StartPlan = StartPlan, StopPlan = StopPlan, ActivePlan = ActivePlanKey, ActiveOnly = ActiveOnly,
	-- 0.99.158, for Modules/Guide/DungeonPickup.lua: the plan's place now, the client's id for a quest key (a learned
	-- Forever id included), a quest the giver did not list this session (why), and Forever's id for a quest learned at
	-- its giver. The quest state is drawn again after either.
	PlanPlace = function() return planPlace end,
	-- 0.99.610: a plan is followed now (QuestFollow.lua leaves an empty arrow to it); a line for the plan's record.
	PlanFollowed = function() return planPointed ~= nil end, PlanShow = function() if planPointed and planPlace then ns.Nav.SetTarget(planPlace) end end, Trace = function(what) Gate.Trace(what) end,
	QuestID = QuestID, NotOffered = function(key) return Gate.notOffered[key] end,
	SetNotOffered = function(key, why)
		Gate.notOffered[key] = why
		RefreshQuests()
	end,
	LearnID = function(key, id)
		aliases = aliases or Aliases()
		if not (aliases and ns.Data.Quests[key] and type(id) == "number") then return end
		aliases[key] = id
		keysByID = nil
		Unmemo()
		RefreshQuests()
	end,
	ForgetGate = function() wipe(Gate.notOffered) end, -- docs/harness/guidepickup.lua
	-- The learned ids (data key -> Forever's id; /spookie probe plan lists them), the account record itself.
	Aliases = function() return aliases or Aliases() or {} end,
	HasMap = function(index)
		FindDungeonMaps()
		return dungeonMapIDs[index] ~= nil
	end,
	-- As the page does when it opens: saved Forever ids applied, the client asked about the dungeon's quests, the
	-- Forever id scan started once.
	Prepare = function(dungeon)
		if not db then return end
		ApplySavedIDs()
		if dungeon then VerifyWithClient(dungeon) end
		ScanForeverIDs()
	end,
	-- fn() runs after every settings change and, a moment after them, quest log / level / client answers.
	OnChange = function(fn) listeners[#listeners + 1] = fn end,
	Settings = function() return db end,
	-- docs/harness/questscan.lua: the session's scan state as before any scan.
	ResetScan = function() scan.running, scan.done, scan.pending = false, nil, {} end,
}

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- Two lookups built on first use (audit 2026-10-08 M16: every QUEST_DATA_LOAD_RESULT - anyone's quest load - and every
-- GOSSIP_SHOW walked all of ns.Data.Quests): quest ID -> the data's keys for it, and the "via" NPCs.
local function Lookups()
	if keysByID then return keysByID, viaNPCs end
	keysByID, viaNPCs = {}, {}
	for key, quest in pairs(ns.Data.Quests) do
		local id = QuestID(key)
		if id then
			local list = keysByID[id]
			if not list then list = {} keysByID[id] = list end
			list[#list + 1] = key
		end
		if quest.via and quest.via.id then viaNPCs[quest.via.id] = true end
	end
	return keysByID, viaNPCs
end
-- An id the data already has a quest for (DungeonPickup.lua learns a Forever id only when it is no other quest's);
-- except: that quest's own key does not count (an id learned for it before), nor a quest that is not this character's
-- (another class's version learned on an alt: Forever may give all eight Earnest Propositions one id).
ns.DungeonGuide.KnownID = function(id, except)
	for _, key in ipairs(Lookups()[id] or {}) do
		local quest = ns.Data.Quests[key]
		if key ~= except and QuestID(key) == id and quest and ForMe(quest, key) then return true end
	end
	return false
end

-- A quest reads "Not in this client" after this many "no" answers, asked again 5 s, then 10 s after the last.
local NO_ANSWERS_TO_BELIEVE, NO_RETRY_PAUSE = 3, 5

-- One quest refresh 0.3 s after the first of a burst of events.
local RefreshSoon = ns.Debounce(0.3, Guard(function() RefreshQuests() end))
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, questID, success)
	Unmemo()
	if event == "GOSSIP_SHOW" then
		local guid = UnitGUID("npc")
		if type(guid) ~= "string" or issecretvalue(guid) then return end
		local npcID = tonumber((select(6, strsplit("-", guid))))
		if not npcID then return end
		local _, via = Lookups()
		if via[npcID] then ViaSeen()[npcID] = true end
	end
	if event == "QUEST_DATA_LOAD_RESULT" then
		local keys = Lookups()[questID]
		if not keys then return end -- another addon's or the game's quest: nothing of ours to refresh
		for _, key in ipairs(keys) do
			if success then
				clientTitle[key], noAnswers[key] = C_QuestLog.GetTitleForQuestID(questID), nil
			elseif not clientTitle[key] then
				-- A busy server says "no" to quests it knows (launch day 2026-11-05: every Ruins of Lordaeron quest read
				-- "Not in this client", yet a slow probe scan got all their titles). Ask again before believing it.
				local tries = (noAnswers[key] or 0) + 1
				noAnswers[key] = tries
				if tries >= NO_ANSWERS_TO_BELIEVE then
					unknownOnClient[key] = true
				else
					C_Timer.After(NO_RETRY_PAUSE * tries, Guard(function()
						if not clientTitle[key] and not unknownOnClient[key] then C_QuestLog.RequestLoadQuestByID(questID) end
					end))
				end
			end
		end
	end
	-- The plan asks the available-quests data about this character (Gate.AQ): read afresh after a quest is taken, given
	-- up or handed in, or a level is gained, when that file's own events (its map pins) are not listening.
	if event == "QUEST_ACCEPTED" or event == "QUEST_TURNED_IN" or event == "QUEST_REMOVED" or event == "PLAYER_LEVEL_UP" then
		local AQ = ns.AvailableQuests
		if AQ and AQ.ReadAgain and not (AQ.Listening and AQ.Listening()) then AQ.ReadAgain() end
	end
	RefreshSoon()
end))

-- Zone changes: the moments the player can have gone into a cave or come out (see CheckCaves).
local caveEvents = CreateFrame("Frame")
caveEvents:SetScript("OnEvent", Guard(function()
	CheckCaves()
	WatchCaves()
end))

local function Refresh(settings)
	db = settings
	aliases = Aliases()
	events:UnregisterAllEvents()
	caveEvents:UnregisterAllEvents()
	StopWatchingCaves()
	if AnyTabOn(db) then
		for _, event in ipairs({ "QUEST_DATA_LOAD_RESULT", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "GOSSIP_SHOW", "ZONE_CHANGED_NEW_AREA" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		if #CaveDungeons() > 0 then
			for _, event in ipairs({ "ZONE_CHANGED_INDOORS", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA" }) do
				if C_EventUtils.IsEventValid(event) then caveEvents:RegisterEvent(event) end
			end
		end
	end
	RefreshQuests()
	ns.Nav.RefreshPins("dungeons") -- (the entrances' right-click and hint follow the Dungeon loot tab)
	if page and page.finderCheck then page.finderCheck:SetValue(db.groupFinderButton ~= false) end
	if page and page.lootCheck then page.lootCheck:SetValue(db.lootTab ~= false) end
	if page and page.formeCheck then page.formeCheck:SetValue(db.forMeTab ~= false) end
	-- For me and Dungeon loot are two of the gear engine's users (Modules/Character/GearData.lua).
	if ns.GearEngineRefresh then ns.GearEngineRefresh() end
	-- Share all and Who is on it live on the Dungeon quests tab: they listen only while it is on (Task 27).
	if ns.DungeonRuns and ns.DungeonRuns.Listen then ns.DungeonRuns.Listen() end
	if ns.DungeonShare and ns.DungeonShare.Listen then ns.DungeonShare.Listen() end
	ToMap()
end

ns.Nav.AddLayer("dungeons", "Dungeon and raid entrances and exits", Guard(EntrancePins), { icon = C.PORTAL, group = "Places", feature = "places" })
-- The quest givers follow the Dungeon quests tab's switch (0.89.3: no longer Map and arrow's module switch).
ns.Nav.AddLayer("dungeonQuests", "Quest givers for the chosen dungeon", Guard(QuestGiverPins), { group = "Quests", -- 0.99.61: beside Available quests
	feature = function() local F = ns.Features return F and F.IsOn(F.Get("dungeonQuests")) end })

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Dungeons",
	-- The Looking For Group window's side tabs, one switch each (0.89.2; the module's own switch retired): Dungeon quests,
	-- Dungeon loot (DungeonLoot.lua), For me (DungeonsFinderForMe.lua).
	defaults = { groupFinderButton = true, lootTab = true, forMeTab = true, foreverIDs = {}, viaSeen = {}, lastDungeon = {}, planActive = {}, planOnly = {},
		-- The Looking For Group window (DungeonsFinder.lua): the side tab it reopens on ("quests", "loot", "forme") and
		-- whether ours was up when it closed (true; false or nil: Blizzard's). The Quests / Path view is not saved: a login
		-- or /reload starts on Quests (finderView, written before 0.87.31, is no longer read).
		finderMode = "quests", finderOnOurs = false,
		-- Dungeon loot's wishlist, per character: lootWish[Name-Realm][itemID] = true (DungeonLoot.lua).
		lootWish = {},
		-- For me (DungeonsFinderForMe.lua): the role per character (forMeRole[Name-Realm]; none saved: the class's first)
		-- and how far ahead it looks ("now", "soon", "any"); Upgrades grouped "slot" (a group per slot, its top 5 first)
		-- or "source" (a card per place, crafted last).
		forMeRole = {}, forMeShow = "soon", forMeGroup = "slot", forMeRaids = true,
		-- 0.99.158 (Modules/Guide/DungeonPickup.lua): Guide me accepts the quests its stop is for when you talk to the giver
		-- (Shift held: not). (Forever's own ids of classic quests, learned at their givers: SpookieUIDB.questAliases.)
		guideAccept = true,
	},
	neutral = { groupFinderButton = false, lootTab = false, forMeTab = false, guideAccept = false }, -- 0.88.8: the setup's Off is every feature off
	-- 0.99.158: a key after Spookie's Quality of life profile was frozen (0.99.41): on there too
	qolDefaults = { guideAccept = true },
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.2 (plan 2026-10-12 Task 18, B11): the module's switch retires. Each tab takes it over: For me is new (on where
-- the switch was on), Dungeon quests and Dungeon loot showed nothing while it was off, so they go off with it. Off's
-- two tabs were on under the switch (the switch kept them dark there): a difference that has the switch on and leaves
-- them out still means on.
ns.Migrations.Split({ id = "dungeonTabsSplit", ver = "0.89.2", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	new = { forMeTab = { on = true, off = false } },
	gated = { groupFinderButton = false, lootTab = false },
	oldDefaults = { spookie = { groupFinderButton = true, lootTab = true }, neutral = { groupFinderButton = true, lootTab = true },
		qol = { groupFinderButton = true, lootTab = true } } })
-- Until 0.89.2 the Dungeon quests tab's own switch ("Button in the group finder") took the other two tabs away with it:
-- where it was off, they go off too. It stays the quests tab's switch, so this runs once on saved settings.
ns.Migrations.Split({ id = "dungeonQuestsTabSplit", ver = "0.89.2", module = MODULE_ID, master = "groupFinderButton", retire = false,
	masterDefaults = { spookie = true, neutral = true, qol = true },
	gated = { lootTab = false, forMeTab = false } })

-- 0.88.8: a fresh install's (the setup's Off) switch went from on to off. A difference from it written before (a profile
-- string, a package, the preset's Quality of life) that leaves the switch out still means on: the three tabs that took
-- it over in 0.89.2 (the history runs after the splits, so the retired "enabled" would come back as a key this version
-- does not know).
for _, key in ipairs({ "groupFinderButton", "lootTab", "forMeTab" }) do
	ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, key, true)
end
-- The switch itself too (Task 37): a difference that leaves it out goes through the split with the value it meant
-- when it was written (Migrations MasterAt); the history never brings the retired key back.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)

-- Test mode (Dungeons > Group Finder; menu v3, plan 2026-10-19 Task 13): the embedded guide shows Shadowfang Keep with
-- its quests, chosen as the page chooses on opening (auto: not remembered, nothing written). The choice before it is
-- kept and put back at Stop - unless the player chose a dungeon meanwhile (that choice stays). The guide opening while
-- the test runs (a tab change, the window again) opens on the stand-in too, keeping what it would have opened on.
local STAND_IN_KEY = "sfk"

local function HoldStandIn()
	local index = IndexOfKey(STAND_IN_KEY)
	if not (index and page) then return end
	if not standIn.held then
		standIn.prev, standIn.prevQuest = selected, selectedQuest
		standIn.held = true
	end
	if selected ~= index then SelectDungeon(index, true) end
end

ns.modules[MODULE_ID].test = {
	Start = function()
		standIn.on = true
		HoldStandIn()
	end,
	Stop = function()
		standIn.on = false
		if not standIn.held then return end
		standIn.held = false
		if standIn.prev and AllDungeons()[standIn.prev] then
			selected, selectedQuest = standIn.prev, standIn.prevQuest
			if page then
				page.questScroll:SetVerticalScroll(0)
				RefreshQuests()
			end
		end
		standIn.prev, standIn.prevQuest = nil, nil
	end,
	Shown = function()
		local dungeon = AllDungeons()[selected]
		return (standIn.on and standIn.held and page ~= nil and page:IsVisible() and dungeon ~= nil and dungeon.key == STAND_IN_KEY) and true or false
	end,
}

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	overlay = {
		ShouldShow = function() return true end,
		Build = Build,
		OnShow = Guard(function()
			ApplySavedIDs()
			standIn.held = false -- the page's own choice below is what the stand-in keeps to put back
			SelectDungeon(BestDungeon(), true)
			if standIn.on then HoldStandIn() end
			ScanForeverIDs()
		end),
		OnHide = function() GameTooltip:Hide() end,
	},
}
