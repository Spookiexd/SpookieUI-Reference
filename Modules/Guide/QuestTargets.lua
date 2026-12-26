-- Guide > Map and arrow: what the target button targets for your quests (2026-11-19; the user: "..."). Modules/Guide/Rares.lua shows the list ("The target button
-- for quest targets"); before this it knew only the followed quest's "slain" kills, so a quest of item drops (a report
-- 2026-11-19: Notation, Notation, Notation - Fel Ash Experimentation Notes from Ashen Acolytes) closed it.
--
-- Three sources, in the button's order (the followed quest first within each):
--   1. In sight: nameplates (nameplate1-40), the target and the mouseover the game ties to one of your active quests
--      (C_QuestLog.UnitIsRelatedToActiveQuest, in the live dump's namespaces), alive and not player-controlled. Read
--      out of combat only: the button's macro can only change then.
--   2. Learned: such a unit's tooltip (C_TooltipInfo.GetUnit) names the quest (a QuestTitle line) and the objective it
--      serves (a QuestObjective line in your own block: in a group each member's block starts with a QuestPlayer line
--      - the report's tooltip: "My Character / 3/12 ...", "Amo Jetski / 5/12 ..."). Kept account-wide in
--      SpookieUIDB.questMobs[questID][name] = { k = objective, id = npc id, t = time } until the quest leaves the log
--      (QUEST_REMOVED), so a mob seen once is targetable anywhere in the quest's zone after that - Forever's own quests
--      are in no data of ours.
--   3. The log's quests of the zone you are in (the header over the quest is the zone's name, or the instance's; or the
--      quest's point is on the zone's map): QuestFollow's QF.KillTargets - unfinished kills by the name in the text, an
--      item's droppers from Data/QuestTargets.lua, our dungeon data and what was learned - and, for a complete quest
--      whose point (the hand-in) is on this zone's map, its hand-in NPCs (Data/QuestTargets.lua).
-- Each entry: { name, id (npc), quest, have, need, item, near (in sight), turnin }.
-- Nothing here runs unless Rares asks (QT.Enable from the button's own switch): off = free.
local _, ns = ...

local QT = {}
ns.QuestTargets = QT

local Guard = ns.Guard("quest targets")
local Plain, Call = ns.Plain, ns.Call

local LINE = Enum and Enum.TooltipDataLineType or {}
local LINE_TITLE, LINE_OBJECTIVE, LINE_PLAYER = LINE.QuestTitle or 17, LINE.QuestObjective or 8, LINE.QuestPlayer or 18
local KEEP_QUESTS = 200 -- learned quests kept at most (the oldest go)
local KEEP_GUIDS = 600  -- units whose tooltip was read this session

local TOKENS = {}
for i = 1, 40 do TOKENS[i] = "nameplate" .. i end
TOKENS[#TOKENS + 1] = "target"
TOKENS[#TOKENS + 1] = "mouseover"

--------------------------------------------------------------------------------
-- Data/QuestTargets.lua
--------------------------------------------------------------------------------

local function Line(text, id)
	if type(text) ~= "string" then return nil end
	local key = "\n" .. id .. ":"
	local at = text:find(key, 1, true)
	if not at then return nil end
	local stop = text:find("\n", at + #key, true)
	return (text:sub(at + #key, (stop or #text + 1) - 1):gsub("\r$", ""))
end

local function Ids(text)
	local out = {}
	for id in (text or ""):gmatch("%d+") do out[#out + 1] = tonumber(id) end
	return out
end

local dataCache = {}
-- { enders = { npc ids }, items = { [item name] = { npc ids } } } for a quest, or false when the data has none.
function QT.Data(questID)
	if type(questID) ~= "number" then return nil end
	local cached = dataCache[questID]
	if cached ~= nil then return cached or nil end
	local data = ns.Data and ns.Data.QuestTargets
	local line = data and Line(data.quests, questID)
	if not line then dataCache[questID] = false return nil end
	local out = { enders = {}, items = {} }
	local first = true
	for field in (line .. ";"):gmatch("([^;]*);") do
		if first then
			out.enders = Ids(field)
			first = false
		else
			local item, ids = field:match("^(.-)=(.*)$")
			if item and item ~= "" then out.items[item] = Ids(ids) end
		end
	end
	dataCache[questID] = out
	return out
end

local names = {}
function QT.NpcName(id)
	if type(id) ~= "number" then return nil end
	local cached = names[id]
	if cached ~= nil then return cached or nil end
	local data = ns.Data and ns.Data.QuestTargets
	local name = data and Line(data.npcs, id)
	names[id] = name or false
	return name
end

--------------------------------------------------------------------------------
-- Where quest mobs live (Data/MobSpawns.lua; 2026-11-20, the user: "..."): by name, per zone, points in % of the zone map - Classic's spawns of
-- quest mobs and the places SpookieProbe's world recorder saw Forever's - plus the places this account saw a quest
-- mob itself (SpookieUIDB.mobPlaces, learned in sight: where you stood, within a nameplate's reach of it). A quest
-- whose unfinished mobs live in the zone you are in is that zone's quest (QT.Collect), so the button is up before
-- any of them is in sight.
--------------------------------------------------------------------------------

local function Packed(text, key)
	if type(text) ~= "string" then return nil end
	local at = text:find("\n" .. key .. "\t", 1, true)
	if not at then return nil end
	local from = at + #key + 2
	local stop = text:find("\n", from, true)
	return (text:sub(from, (stop or #text + 1) - 1):gsub("\r$", ""))
end

local PLACE_CELL, PLACE_MAX, PLACE_NAMES = 2.5, 12, 400
-- Counts every change of what was learned (a mob's objective, a place seen): the map's quest objectives draw again
-- on it (QuestObjectives.lua's signature).
local learnVersion = 0
function QT.LearnVersion() return learnVersion end

local function Places(create)
	if type(SpookieUIDB) ~= "table" then return nil end
	local store = SpookieUIDB.mobPlaces
	if type(store) ~= "table" then
		if not create then return nil end
		store = {}
		SpookieUIDB.mobPlaces = store
	end
	return store
end

local spawnCache = {}
-- { [zone] = { { x, y }, ... } } for a name (the data's and the learned places), or nil.
function QT.Spawns(name)
	if type(name) ~= "string" or name == "" then return nil end
	local cached = spawnCache[name]
	if cached ~= nil then return cached or nil end
	local out, any = {}, false
	local data = ns.Data and ns.Data.MobSpawns
	for zone, points in (Packed(data and data.spawns, name) or ""):gmatch("(%d+):([^;]*)") do
		local list = {}
		for x, y in points:gmatch("([%d%.]+),([%d%.]+)") do list[#list + 1] = { x = tonumber(x), y = tonumber(y) } end
		if #list > 0 then out[tonumber(zone)], any = list, true end
	end
	local mine = Places(false)
	for zone, points in pairs(mine and type(mine[name]) == "table" and mine[name] or {}) do
		if type(zone) == "number" and type(points) == "table" then
			local list = out[zone] or {}
			for _, p in ipairs(points) do
				local x, y = tostring(p):match("^([%d%.]+),([%d%.]+)$")
				if x then list[#list + 1] = { x = tonumber(x), y = tonumber(y), mine = true } end
			end
			if #list > 0 then out[zone], any = list, true end
		end
	end
	spawnCache[name] = any and out or false
	return any and out or nil
end

-- The points of a name in a zone, or nil.
function QT.SpawnsIn(name, zone)
	local all = zone and QT.Spawns(name)
	return all and all[zone] or nil
end

-- The NPCs seen dropping a quest item (Data/MobSpawns.lua drops: the world recorder's loot), by item name.
local dropCache = {}
function QT.RecordedDroppers(item)
	if type(item) ~= "string" or item == "" then return {} end
	local cached = dropCache[item]
	if cached then return cached end
	local out = {}
	local data = ns.Data and ns.Data.MobSpawns
	for name in (Packed(data and data.drops, item) or ""):gmatch("[^/]+") do out[#out + 1] = name end
	dropCache[item] = out
	return out
end

-- Objects (chests, plants, things to click; Data/MobSpawns.lua objects / objectDrops): for the map's quest objectives
-- only (Modules/Guide/QuestObjectives.lua), never the button's macro (an object is no /targetexact name).
local objectCache, objectDropCache = {}, {}
function QT.ObjectSpawnsIn(name, zone)
	if type(name) ~= "string" or name == "" or not zone then return nil end
	local all = objectCache[name]
	if all == nil then
		all = false
		local data = ns.Data and ns.Data.MobSpawns
		for z, points in (Packed(data and data.objects, name) or ""):gmatch("(%d+):([^;]*)") do
			local list = {}
			for x, y in points:gmatch("([%d%.]+),([%d%.]+)") do list[#list + 1] = { x = tonumber(x), y = tonumber(y) } end
			if #list > 0 then all = all or {} all[tonumber(z)] = list end
		end
		objectCache[name] = all
	end
	return all and all[zone] or nil
end
function QT.ObjectDroppers(item)
	if type(item) ~= "string" or item == "" then return {} end
	local cached = objectDropCache[item]
	if cached then return cached end
	local out = {}
	local data = ns.Data and ns.Data.MobSpawns
	for name in (Packed(data and data.objectDrops, item) or ""):gmatch("[^/]+") do out[#out + 1] = name end
	objectDropCache[item] = out
	return out
end

-- A quest mob in sight: where you stand is kept as one of its places in this zone (one per PLACE_CELL % cell).
local function RememberPlace(name, zone, x, y)
	if not (zone and x and y) then return end
	local store = Places(true)
	if not store then return end
	local mine = store[name]
	if type(mine) ~= "table" then
		local count, oldest, oldestAt = 0, nil, math.huge
		for n, m in pairs(store) do
			count = count + 1
			local at = type(m) == "table" and tonumber(m.at) or 0
			if at < oldestAt then oldest, oldestAt = n, at end
		end
		if count >= PLACE_NAMES and oldest then store[oldest] = nil spawnCache[oldest] = nil end
		mine = {}
		store[name] = mine
	end
	mine.at = time and time() or 0
	local points = type(mine[zone]) == "table" and mine[zone] or {}
	mine[zone] = points
	local cx, cy = math.floor(x / PLACE_CELL), math.floor(y / PLACE_CELL)
	for _, p in ipairs(points) do
		local px, py = tostring(p):match("^([%d%.]+),([%d%.]+)$")
		if px and math.floor(tonumber(px) / PLACE_CELL) == cx and math.floor(tonumber(py) / PLACE_CELL) == cy then return end
	end
	if #points >= PLACE_MAX then table.remove(points, 1) end
	points[#points + 1] = ("%.1f,%.1f"):format(x, y)
	spawnCache[name] = nil
	learnVersion = learnVersion + 1
end
QT.RememberPlace = RememberPlace -- docs/harness/killbutton.lua

--------------------------------------------------------------------------------
-- Objective keys: what an objective is about, the same from the log's text and the tooltip's line
--   "3/12 Fel Ash Experimentation Notes" -> "Fel Ash Experimentation Notes"; "0/6 Highborne Apparition slain" and the
--   older "Highborne Apparition slain: 0/6" -> "Highborne Apparition"; a tooltip's leading "- " goes.
--------------------------------------------------------------------------------

function QT.Key(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("^%s*%-%s*", ""):gsub("%s+$", "")
	local name = text:match("^(.-)%s+slain:%s*%d+%s*/%s*%d+$")
	if not name then
		text = text:gsub("^%d+%s*/%s*%d+%s+", "")
		name = text:match("^(.-)%s+slain$") or text
	end
	return name ~= "" and name or nil
end

--------------------------------------------------------------------------------
-- Learned quest mobs (SpookieUIDB.questMobs)
--------------------------------------------------------------------------------

local function Store(create)
	if type(SpookieUIDB) ~= "table" then return nil end
	local store = SpookieUIDB.questMobs
	if type(store) ~= "table" then
		if not create then return nil end
		store = {}
		SpookieUIDB.questMobs = store
	end
	return store
end

-- { [name] = { k, id } } for a quest, or nil.
function QT.Learned(questID)
	local store = Store(false)
	local mobs = store and store[questID]
	return type(mobs) == "table" and mobs or nil
end

local dirty = true -- the log or the zone changed: the per-quest lists are read again
local perQuest = {} -- questID -> its list (KillTargets / hand-ins), until dirty
local lastKills = {} -- questID -> its last readable kill list (an unreadable read keeps it)

local function Remember(questID, name, key, id)
	local store = Store(true)
	if not store then return end
	local mobs = store[questID]
	if type(mobs) ~= "table" then
		-- room for one more quest: the one learned longest ago goes
		local count, oldest, oldestAt = 0, nil, math.huge
		for q, m in pairs(store) do
			count = count + 1
			local at = type(m) == "table" and tonumber(m.at) or 0
			if at < oldestAt then oldest, oldestAt = q, at end
		end
		if count >= KEEP_QUESTS and oldest then store[oldest] = nil end
		mobs = {}
		store[questID] = mobs
	end
	local had = mobs[name]
	if type(had) == "table" and had.k == key and had.id == id then return end
	mobs[name] = { k = key, id = id }
	learnVersion = learnVersion + 1
	mobs.at = time and time() or 0
	perQuest[questID] = nil
end

local questOf = {}    -- name -> the quest its tooltip named (this session)
local readGuids, readCount = {}, 0

function QT.Forget(questID)
	if type(questID) ~= "number" then return end
	local store = Store(false)
	if store then store[questID] = nil end
	perQuest[questID], lastKills[questID] = nil, nil
	for name, q in pairs(questOf) do if q == questID then questOf[name] = nil end end
	readGuids, readCount = {}, 0 -- (a quest taken again: its mobs are learned again)
	learnVersion = learnVersion + 1
end

--------------------------------------------------------------------------------
-- The log: its quests with the header each sits under, and titles to ids (rebuilt when dirty)
--------------------------------------------------------------------------------

local log, byTitle = {}, {}

local function ReadLog()
	log, byTitle = {}, {}
	local count = Plain(Call(C_QuestLog.GetNumQuestLogEntries), "number") or 0
	local header
	for i = 1, math.min(count, 200) do
		local info = Call(C_QuestLog.GetInfo, i)
		if type(info) == "table" then
			local title = Plain(info.title, "string")
			if Plain(info.isHeader, "boolean") then
				header = title
			else
				local id = Plain(info.questID, "number")
				if id and id > 0 and not Plain(info.isHidden, "boolean") then
					log[#log + 1] = { id = id, title = title, header = header }
					if title and byTitle[title] == nil then byTitle[title] = id end
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- In sight
--------------------------------------------------------------------------------

local sight = {}      -- { { name, id, quest, friendly } } in the order first seen
local sightSig = ""

local function NpcID(guid)
	if type(guid) ~= "string" then return nil end
	local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
	return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end

-- The unit's tooltip: the quest whose objective (in your own block) it serves, and that objective learned.
local function Learn(unit, name, id, guid)
	if guid and readGuids[guid] then return questOf[name] end
	local data = C_TooltipInfo and Call(C_TooltipInfo.GetUnit, unit)
	local lines = type(data) == "table" and Plain(data.lines, "table")
	if not lines then return questOf[name] end
	local me = Plain(Call(UnitName, "player"), "string")
	local quest, own, found, titled
	for _, line in ipairs(lines) do
		local kind = type(line) == "table" and Plain(line.type, "number")
		local text = kind and Plain(line.leftText, "string")
		if kind == LINE_TITLE then
			titled = true
			quest, own = text and byTitle[text], true
		elseif kind == LINE_PLAYER then
			own = text ~= nil and me ~= nil and text == me
		elseif kind == LINE_OBJECTIVE and quest and own and text then
			local have, need = text:match("(%d+)%s*/%s*(%d+)")
			have, need = tonumber(have), tonumber(need)
			if not (have and need and have >= need) then
				local key = QT.Key(text)
				if key then
					Remember(quest, name, key, id)
					found = found or quest
				end
			end
		end
	end
	if found then questOf[name] = found end
	-- Read once per spawn - only once its quest lines were there (a first read can come before they are).
	if guid and titled then
		if readCount >= KEEP_GUIDS then readGuids, readCount = {}, 0 end
		readGuids[guid], readCount = true, readCount + 1
	end
	return questOf[name]
end

-- Reads the units in sight again (out of combat). True when the names in sight changed.
function QT.Scan()
	if InCombatLockdown() then return false end
	local related = C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest
	if not related then return false end
	if dirty then ReadLog() end -- titles to ids for Learn
	local now, found = {}, {}
	for _, unit in ipairs(TOKENS) do
		if Plain(Call(UnitExists, unit), "boolean") and Plain(Call(UnitPlayerControlled, unit), "boolean") == false
			and Plain(Call(UnitIsDead, unit), "boolean") == false and Plain(Call(related, unit), "boolean") == true then
			local name = Plain(Call(UnitName, unit), "string")
			if name and name ~= "" and not found[name] then
				local guid = Plain(Call(UnitGUID, unit), "string")
				local id = NpcID(guid)
				-- (a talk-to NPC of a quest: not a mob - white on the button)
				local friendly = Plain(Call(UnitCanAttack, "player", unit), "boolean") == false
				found[name] = { name = name, id = id, quest = Learn(unit, name, id, guid), friendly = friendly or nil }
			end
		end
	end
	-- Where you stand is a place of each hostile quest mob in sight (within a nameplate's reach of it).
	if next(found) then
		local zone = QT.ZoneOf(Call(C_Map.GetBestMapForUnit, "player"))
		local pos = zone and C_Map.GetPlayerMapPosition and Call(C_Map.GetPlayerMapPosition, zone, "player")
		local x, y
		if type(pos) == "table" and pos.GetXY then x, y = pos:GetXY() end
		x, y = Plain(x, "number"), Plain(y, "number")
		if x and y and x > 0 and y > 0 then
			for name, f in pairs(found) do
				if not f.friendly then RememberPlace(name, zone, x * 100, y * 100) end
			end
		end
	end
	-- Names still in sight keep their place; new ones after them.
	for _, s in ipairs(sight) do
		local f = found[s.name]
		if f then
			now[#now + 1] = f
			found[s.name] = nil
		end
	end
	local fresh = {}
	for _, f in pairs(found) do fresh[#fresh + 1] = f end
	table.sort(fresh, function(a, b) return a.name < b.name end)
	for _, f in ipairs(fresh) do now[#now + 1] = f end
	sight = now
	local parts = {}
	for i, s in ipairs(now) do parts[i] = s.name .. "@" .. tostring(s.quest) end
	local sig = table.concat(parts, "\n")
	local changed = sig ~= sightSig
	sightSig = sig
	return changed
end

--------------------------------------------------------------------------------
-- Where you are
--------------------------------------------------------------------------------

local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

-- The zone a map lies in (itself, or the zone above a sub-zone or a micro map), and its name; nil above zones.
function QT.ZoneOf(map)
	for _ = 1, 6 do
		map = Plain(map, "number")
		if not map or map <= 0 then return nil end
		local info = Call(C_Map.GetMapInfo, map)
		local kind = type(info) == "table" and Plain(info.mapType, "number")
		if not kind or kind < ZONE then return nil end
		if kind == ZONE then return map, Plain(info.name, "string") end
		map = info.parentMapID
	end
	return nil
end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local function Complete(questID) return Plain(Call(C_QuestLog.IsComplete, questID), "boolean") == true end

-- A quest's own part of the list (read once per change of the log or the zone): its kills and drops (handIn false),
-- or once complete its hand-in NPCs (handIn true) - our quest data's finish first (as QuestFollow's arrow names it),
-- then every hand-in of Data/QuestTargets.lua.
local function QuestList(questID, handIn)
	local key = handIn and "h" or "k"
	local cached = perQuest[questID]
	if cached and cached[key] then return cached[key] end
	local out
	local complete = Complete(questID)
	if handIn then
		out = {}
		if complete then
			local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questID]
			local who = quest and quest.finish
			if who and who.kind == "npc" and not who.drop and type(who.name) == "string" and who.name ~= "" then
				out[1] = { name = who.name, id = tonumber(who.id), display = tonumber(who.display), turnin = true }
			end
			local data = QT.Data(questID)
			for _, id in ipairs(data and data.enders or {}) do
				local name = QT.NpcName(id)
				if name then out[#out + 1] = { name = name, id = id, turnin = true } end
			end
		end
	elseif complete then
		out = {}
	else
		local qf = ns.QuestFollow
		out = qf and qf.KillTargets and qf.KillTargets(questID)
		-- nothing readable from the client: what was read before stays (kept over a dirty read, see Collect)
		if out == nil then out = lastKills[questID] or {} end
		lastKills[questID] = out
	end
	perQuest[questID] = perQuest[questID] or {}
	perQuest[questID][key] = out
	return out
end

-- Whether a name (a quest log header) is a dungeon's or a raid's: Data/Dungeons.lua's classic dungeons and raids and
-- Forever's own instances. Built on first use.
local instanceNames
function QT.IsInstanceName(name)
	if type(name) ~= "string" then return false end
	if not instanceNames then
		instanceNames = {}
		local data = ns.Data or {}
		for _, list in ipairs({ data.Dungeons, data.Raids }) do
			for _, d in ipairs(list or {}) do if type(d.name) == "string" then instanceNames[d.name] = true end end
		end
		for _, d in pairs(data.ForeverInstances or {}) do
			if type(d) == "table" and type(d.name) == "string" then instanceNames[d.name] = true end
		end
	end
	return instanceNames[name] == true
end

-- Whether a quest can be worked on where you are (0.99.524, report 20261214-211319: "..."): outside always; inside an instance the ones the log files under it and the ones our
-- data gives that dungeon (by its map).
function QT.BelongsHere(questID)
	if Plain(Call(IsInInstance), "boolean") ~= true or not GetInstanceInfo then return true end
	local name, map = Plain((GetInstanceInfo()), "string"), Plain(select(8, GetInstanceInfo()), "number")
	for _, q in ipairs(log) do
		if q.id == questID and name and q.header == name then return true end
	end
	for _, d in ipairs(ns.Data and ns.Data.Dungeons or {}) do
		if map and d.map == map then
			for _, id in ipairs(d.quests or {}) do if id == questID then return true end end
		end
	end
	for _, d in ipairs(ns.Data and ns.Data.ForeverDungeons or {}) do -- (Forever's own: their quests are records)
		if name and d.name == name then
			for _, q in ipairs(d.quests or {}) do if type(q) == "table" and q.id == questID then return true end end
		end
	end
	return false
end

local lastWhy -- the last Collect's reasons (QT.Trace)
local NEAR_HAND_IN = 150 -- yards: a complete quest's hand-in point (its quest point) this close comes right after what is in sight

-- The button's list. followed: the quest Follow the tracked quest follows (or nil); followedHere: it counts as this
-- zone's (Rares' InQuestZone, which also knows our data's places). The order is what the macro keeps when its 255
-- characters run out: in sight, a hand-in close by, the followed quest's targets, the zone's other quests', the
-- other hand-ins. A name met again only adds what it lacked (an objective's count, the quest).
function QT.Collect(followed, followedHere)
	if dirty then
		dirty = false
		perQuest = {}
		ReadLog()
	end
	local zone, zoneName = QT.ZoneOf(Call(C_Map.GetBestMapForUnit, "player"))
	local instanceName
	if Plain(Call(IsInInstance), "boolean") and GetInstanceInfo then instanceName = Plain((GetInstanceInfo()), "string") end
	local onMap = {}
	if zone then
		local rows = Call(C_QuestLog.GetQuestsOnMap, zone)
		if type(rows) == "table" and Plain(rows, "table") then
			for _, row in ipairs(rows) do
				local q = type(row) == "table" and Plain(row.questID, "number")
				local map = q and Plain(row.mapID, "number")
				if q and (not map or map == zone or QT.ZoneOf(map) == zone) then
					onMap[q] = { x = Plain(row.x, "number"), y = Plain(row.y, "number") }
				end
			end
		end
	end
	local list, at = {}, {}
	-- What a name is worth: the unfinished objectives it serves, each quest and objective once (2026-11-24, the user:
	-- "...").
	local serves = {}
	local function Serve(entry, t, quest)
		if t.turnin then return end
		if t.have and t.need and t.have >= t.need then return end
		local key = tostring(t.quest or quest) .. "|" .. tostring(t.item or t.k or "kill")
		serves[entry] = serves[entry] or {}
		if not serves[entry][key] then
			serves[entry][key] = true
			entry.worth = (entry.worth or 0) + 1
		end
	end
	local function Add(t, quest)
		if not (t and type(t.name) == "string" and t.name ~= "") then return end
		local had = at[t.name]
		if had then
			if had.have == nil and t.have ~= nil then had.have, had.need, had.item = t.have, t.need, t.item end
			had.quest = had.quest or t.quest or quest
			if not t.near then Serve(had, t, quest) end
			return
		end
		local entry = { name = t.name, id = t.id, display = t.display, have = t.have, need = t.need, item = t.item,
			near = t.near, turnin = t.turnin, friendly = t.friendly or t.turnin, quest = t.quest or quest }
		at[t.name] = entry
		list[#list + 1] = entry
		if not t.near then Serve(entry, t, quest) end
	end
	-- A quest is this zone's when its point is on the zone's map, its log header is the zone's (or the instance's) name,
	-- or one of its unfinished mobs lives here (QT.SpawnsIn: the data's spawns, the recorder's and your own places) -
	-- Forever's zones answer neither of the first two for many quests (2026-11-20: the button came only with a nameplate).
	local function MobsHere(q)
		if not zone then return false end
		for _, t in ipairs(QuestList(q, false)) do
			if QT.SpawnsIn(t.name, zone) then return true end
		end
		return false
	end
	local quests, why = {}, {}
	if followed and (followedHere or MobsHere(followed)) then
		quests[1] = followed
		why[followed] = followedHere and "followed" or "mobs"
	end
	for _, q in ipairs(log) do
		if q.id ~= followed then
			-- (2026-11-20, the user in Eastern Plaguelands: "..." - Forever puts a dungeon
			-- quest's point on the zone that holds the entrance, so Stratholme's Ramstein counted as the zone's. A quest
			-- under another dungeon's or raid's header is never the zone's by its point; inside, its header matches.)
			local elsewhere = q.header and q.header ~= zoneName and q.header ~= instanceName and QT.IsInstanceName(q.header)
			local reason = (onMap[q.id] and not elsewhere and "map") or ((q.header and (q.header == zoneName or q.header == instanceName)) and "header")
				or (MobsHere(q.id) and "mobs") or nil
			if reason then quests[#quests + 1] = q.id end
			why[q.id] = reason or false
		end
	end
	lastWhy = { zone = zone, zoneName = zoneName, followed = followed, followedHere = followedHere, quests = why }
	local function HandIns(near)
		for _, q in ipairs(quests) do
			local point = onMap[q]
			if point or q == followed then
				local close = false
				if point and point.x and point.y and ns.Nav and ns.Nav.Measure then
					local distance = ns.Nav.Measure({ mapID = zone, x = point.x, y = point.y })
					close = type(distance) == "number" and distance <= NEAR_HAND_IN
				end
				if close == near then
					for _, t in ipairs(QuestList(q, true)) do Add(t, q) end
				end
			end
		end
	end
	-- 1. In sight (the followed quest's first).
	for pass = 1, 2 do
		for _, s in ipairs(sight) do
			if (pass == 1) == (followed ~= nil and s.quest == followed) then Add({ name = s.name, id = s.id, near = true, quest = s.quest, friendly = s.friendly }) end
		end
	end
	-- 2. A hand-in close by. 3. The zone's quests' kills and drops (the followed quest's first). 4. Other hand-ins.
	HandIns(true)
	for _, q in ipairs(quests) do
		-- (a quest here only through its mobs: only its names that live here - its others would fill the macro with
		-- names out of reach, the review of 0.99.165)
		local onlyHere = why[q] == "mobs"
		for _, t in ipairs(QuestList(q, false)) do
			if not onlyHere or QT.SpawnsIn(t.name, zone) then Add(t, q) end
		end
	end
	HandIns(false)
	-- A mob that serves more objectives comes first (in sight or not); the order otherwise stays (stable: the index).
	-- Hand-ins keep their places.
	local index = {}
	for i, t in ipairs(list) do index[t] = i end
	local mobs = {}
	for _, t in ipairs(list) do if not t.turnin then mobs[#mobs + 1] = t end end
	table.sort(mobs, function(a, b)
		-- a mob in sight serves at least one quest (the game says so), even when no list names it
		local wa, wb = math.max(a.worth or 0, a.near and 1 or 0), math.max(b.worth or 0, b.near and 1 or 0)
		if wa ~= wb then return wa > wb end
		return index[a] < index[b]
	end)
	local m = 0
	for i, t in ipairs(list) do
		if not t.turnin then m = m + 1 list[i] = mobs[m] end
	end
	lastWhy.names = {}
	for i, t in ipairs(list) do if i <= 30 then lastWhy.names[i] = t.name end end
	QT.Trace()
	return list
end

-- For SpookieProbe's reports (a plain global, read by its Report.lua): why each log quest counts as this zone's
-- ("map" / "header" / "mobs" / false), its title and header, the button's names, what was in sight, and the last
-- click (Rares.lua). Facts for the next report instead of a guess (2026-11-20: the button came only with a nameplate).
function QT.Trace(click)
	local trace = type(rawget(_G, "SpookieUITargetTrace")) == "table" and rawget(_G, "SpookieUITargetTrace") or {}
	rawset(_G, "SpookieUITargetTrace", trace)
	if click then trace.click = click return end
	local why = lastWhy or {}
	local quests = {}
	for _, q in ipairs(log) do
		local reason = why.quests and why.quests[q.id]
		if q.id == why.followed then reason = why.followedHere and "followed" or (reason or false) end
		local names = {}
		for _, t in ipairs((perQuest[q.id] and perQuest[q.id].k) or {}) do names[#names + 1] = t.name end
		quests[#quests + 1] = { id = q.id, title = q.title, header = q.header, zone = reason or false, mobs = names }
	end
	local inSight = {}
	for i, s in ipairs(sight) do inSight[i] = s.name end
	trace.zone, trace.zoneName, trace.quests, trace.names, trace.sight = why.zone, why.zoneName, quests, why.names, inSight
	trace.at = date and date("%H:%M:%S") or nil
end

function QT.SetDirty() dirty = true end
function QT.IsDirty() return dirty end -- (the log, a zone or a loading screen: Rares reads the list again)

--------------------------------------------------------------------------------
-- Events (only while the button's quest targets are on)
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, questID)
	if event == "QUEST_REMOVED" then
		questID = Plain(questID, "number")
		if questID then QT.Forget(questID) end
	end
	dirty = true
end))

local EVENTS = { "QUEST_LOG_UPDATE", "QUEST_REMOVED", "QUEST_ACCEPTED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }
local enabled = false

function QT.Enable(on)
	on = on and true or false
	if on == enabled then return end
	enabled = on
	events:UnregisterAllEvents()
	if on then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	else
		sight, sightSig, questOf = {}, "", {}
	end
	dirty = true
end

function QT.Enabled() return enabled end

-- docs/harness
function QT.StateForTest() return { sight = sight, log = log, dirty = dirty, enabled = enabled, events = events } end
function QT.ResetForTest()
	sight, sightSig, readGuids, readCount, questOf, dataCache, names, perQuest, lastKills = {}, "", {}, 0, {}, {}, {}, {}, {}
	spawnCache, dropCache, lastWhy, objectCache, objectDropCache = {}, {}, nil, {}, {}
	dirty = true
end
