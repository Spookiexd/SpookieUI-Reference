-- Locked quests (the user 2026-11-15, design docs/mockups/locked-quests/SPEC.md v2, approved "1. ja"): quests this
-- character could take but for other quests first, and what to do now to get them.
--
-- Which quests: every rule of Modules/Guide/AvailableQuests.lua holds (level, side, race, class, profession,
-- reputation, the exclusive group, next / breadcrumbs ...) but the quests before it (prev) and the condition's
-- r / t parts - AQ.Why(id, c, { chain = true }). Not repeatables (world events are not in the data). At least one way
-- must still be walkable: a way through a quest this character can never take (the other side's, an exclusive one it
-- passed, AQ.Why's soft rules) is dropped. The data is AvailableQuests' own (Data/AvailableQuests.lua), read through
-- ns.AvailableQuests: nothing of its rules is copied here.
--
-- Ways (the chains): prev is "any one"; a rewarded prev whose exclusive group is negative needs the whole group ("all
-- of": one step, "A and B"); the condition's |( ) is "any one", &( ) "all of" (its quests one step), its other atoms
-- (n, i, l, !) are read as they are now. A way is the ordered list of its steps, each step one quest or an all-of group,
-- the quests before each step first; done steps stay in the way (they are the gold pips). At most WAYS ways are kept per
-- quest, fewest steps left first. The way shown: the fewest steps left; on a tie the one with more done, then the
-- nearer next step - worked out again on every look, so SpookieUI switches ways by itself as the player gets on.
--
-- The action (the card's one line): the first quest not done of the first step not done -
--   ready in your log: "Turn in to <who>" (the game's waypoint text names who; QuestFollow.PlaceFor is the place);
--   in your log: "Finish <quest>" (its objective, QuestFollow.PlaceFor);
--   an object gives it: "Click the <object>"; otherwise "Talk to <giver>" (its nearest spawn; a giver inside a dungeon:
--   the dungeon's entrance, "Inside Blackrock Depths");
--   all steps done: the locked quest's own giver.
--
-- Shown where (each its own switch, both off by default, both greyed with Questie loaded):
--   * the map: a layer in Show on the map (lockedQuests): Blizzard's QuestNormal desaturated (vertex 0.82) with
--     worldquest-tracker-lock (9 x 12) at the bang's foot, one pin per quest (a giver with two gets two, the map's ring
--     spread puts them 22 apart), the zone band and a priority after quest givers (NavigationMap.lua PRIO.locked). A
--     giver who also has a quest you can take now keeps the yellow bang (while those are shown) and lists the locked
--     ones greyed with the lock in its tooltip (AQ.Tooltip -> LQ.TooltipLines).
--   * the minimap (lockedQuestsMinimap): the same pins, 24 drawn (16 seen), never animated, hidden past the rim and in
--     instances, the card left of the minimap.
--   * Find nearest (MapFind.lua): a typed word of 3 letters or more also matches quest titles (Data/QuestTitles.lua,
--     loaded with the addon as one string; its index is built at the first typed word): a gold Quests heading, at most 4 rows, fewest steps first; quests you can take now with the
--     yellow bang; not done ones, ones in your log or ones you can never take.
-- Hover any of them: the card (Modules/Guide/LockedCard.lua). Click: the arrow to the next step, and on by itself as
-- steps are done while the arrow is still ours (LQ.Guide below).
--
-- Off = free: nothing is read, listened to or made while both switches are off (Find reads the title index only when a
-- word is typed). Refresh: AvailableQuests' own character reads (AQ.OnReset); its events are wanted while one of ours
-- is on or the arrow follows a chain (AQ.AlsoWanted).

local _, ns = ...

local Nav = ns.Nav
local AQ = ns.AvailableQuests
local Guard = ns.Guard("locked quests")
local Plain, Call = ns.Plain, ns.Call

local LQ = {}
ns.LockedQuests = LQ

LQ.WAYS = 6        -- ways kept per quest
LQ.PIPS = 12       -- pips at most on the card
LQ.FIND = 4        -- quest rows in Find nearest
LQ.TOWN = 300      -- yards: a flight master this near names the town
LQ.LOCK = "worldquest-tracker-lock"
LQ.LOCK_FILE = "Interface\\PetBattles\\PetBattle-LockIcon"
LQ.BANG, LQ.BANG_FILE = "QuestNormal", "Interface\\GossipFrame\\AvailableQuestIcon"
LQ.GREY = 0.82     -- the locked bang's vertex colour
LQ.AT = 10         -- yards: a quest log point this near a giver stands at that giver (0.99.127)
local MINI_DRAW = 24

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end
local function Questie() return AQ.QuestieLoaded() end
local function MapOn(db)
	db = db or Settings()
	return db ~= nil and db.lockedQuests == true and not Questie()
end
local function MinimapOn(db)
	db = db or Settings()
	return db ~= nil and db.lockedQuestsMinimap == true and not Questie()
end
LQ.MapOn, LQ.MinimapOn = MapOn, MinimapOn

--------------------------------------------------------------------------------
-- Ways (one character read: AQ.Character; worked out again after each read)
--------------------------------------------------------------------------------

local memo, takeMemo, visiting = {}, {}, {}
local lockedAt = {} -- starter key -> { questID, ... } (locked, level met)
local stateOf = {}  -- questID (negative: any level) -> state ("available" / "level" / "locked" / false)
local targetWays = {} -- the same key -> the locked quest's ways
local C           -- the character of the current memo
local EMPTY = { steps = {} }

local function Forget()
	memo, takeMemo, visiting, lockedAt, stateOf, targetWays, C = {}, {}, {}, {}, {}, {}, nil
end
LQ.Forget = Forget

local function Char()
	local c = AQ.Character()
	if c ~= C then
		memo, takeMemo, visiting, lockedAt, stateOf, targetWays = {}, {}, {}, {}, {}, {}
		C = c
	end
	return c
end

local function StepDone(step, c)
	for _, id in ipairs(step.ids) do
		if step.take then
			if not (c.log[id] or c.done[id]) then return false end
		elseif not c.done[id] then
			return false
		end
	end
	return true
end

-- n steps, d of them done (kept on the way: ways live as long as this character read).
local function Measure(way, c)
	if way.n then return way.n, way.d end
	local d = 0
	for _, step in ipairs(way.steps) do if StepDone(step, c) then d = d + 1 end end
	way.n, way.d = #way.steps, d
	return way.n, way.d
end

local function Better(a, b)
	local an, ad = Measure(a, C)
	local bn, bd = Measure(b, C)
	if an - ad ~= bn - bd then return an - ad < bn - bd end
	if ad ~= bd then return ad > bd end
	return an < bn
end

local function Best(list)
	if #list <= 1 then return list end
	table.sort(list, Better)
	local out = {}
	for i = 1, math.min(LQ.WAYS, #list) do out[i] = list[i] end
	return out
end

-- One way after another; a quest already on the way is not added again (a step losing all of them goes).
local function Join(parts, finals)
	local steps, seen = {}, {}
	local function Add(step)
		local ids = {}
		for _, id in ipairs(step.ids) do if not seen[id] then seen[id] = true ids[#ids + 1] = id end end
		if #ids == #step.ids then steps[#steps + 1] = step
		elseif #ids > 0 then steps[#steps + 1] = { ids = ids, take = step.take } end
	end
	for _, way in ipairs(parts) do for _, step in ipairs(way.steps) do Add(step) end end
	if finals then
		-- the all-of step: the last steps of the parts as one ("A and B"), after everything before them
		local ids = {}
		for _, step in ipairs(finals) do for _, id in ipairs(step.ids) do if not seen[id] then seen[id] = true ids[#ids + 1] = id end end end
		if #ids > 0 then steps[#steps + 1] = { ids = ids } end
	end
	return { steps = steps }
end

local MAX_COMBOS = 64
-- Every pick of one way from each list, joined. merge: the parts' last steps become one all-of step.
local function And(lists, merge)
	if #lists == 0 then return { EMPTY } end
	if #lists == 1 and not merge then return lists[1] end
	local combos = { {} }
	for _, list in ipairs(lists) do
		if #list == 0 then return {} end
		local nextCombos = {}
		for _, combo in ipairs(combos) do
			for _, way in ipairs(list) do
				if #nextCombos >= MAX_COMBOS then break end
				local copy = {}
				for i, w in ipairs(combo) do copy[i] = w end
				copy[#copy + 1] = way
				nextCombos[#nextCombos + 1] = copy
			end
		end
		combos = nextCombos
	end
	local out = {}
	for _, combo in ipairs(combos) do
		if merge then
			local parts, finals = {}, {}
			for _, way in ipairs(combo) do
				local n = #way.steps
				local last = way.steps[n]
				if last and not last.take then
					local before = {}
					for i = 1, n - 1 do before[i] = way.steps[i] end
					parts[#parts + 1] = { steps = before }
					finals[#finals + 1] = last
				else
					parts[#parts + 1] = way
				end
			end
			out[#out + 1] = Join(parts, finals)
		else
			out[#out + 1] = Join(combo)
		end
	end
	return Best(out)
end

local function Or(lists)
	local all = {}
	for _, list in ipairs(lists) do for _, way in ipairs(list) do all[#all + 1] = way end end
	return Best(all)
end

-- A quest on a way: only what can never change for this character holds it back (AQ.Why's soft rules).
local function Walkable(q, c)
	if AQ.Unreal(q) then return false end
	return AQ.Why(q.id, c, { chain = true, anyLevel = true, soft = true }) == "ok"
end

local ReqWays -- below

-- The ways to have quest id rewarded (its own step last).
local function WaysTo(id)
	local known = memo[id]
	if known then return known end
	if visiting[id] then return {} end
	local c = C
	local q = AQ.Quest(id)
	local out = {}
	if q then
		local had = c.done[id] or c.log[id]
		if had or Walkable(q, c) then
			visiting[id] = true
			local req = ReqWays(q)
			visiting[id] = nil
			if #req == 0 and had then req = { EMPTY } end
			for _, way in ipairs(req) do out[#out + 1] = Join({ way, { steps = { { ids = { id } } } } }) end
		end
	end
	out = Best(out)
	memo[id] = out
	return out
end

-- The ways to have quest id in the log (a "-id" prev, a t<id> condition): its step is taking it.
local function TakeWays(id)
	local known = takeMemo[id]
	if known then return known end
	local c = C
	local q = AQ.Quest(id)
	local out = {}
	local step = { ids = { id }, take = true }
	if q and c.log[id] then
		out = { { steps = { step } } }
	elseif q and not (c.done[id] and q.flags % 2 ~= 1) and not visiting[id] and Walkable(q, c) then
		visiting[id] = true
		for _, way in ipairs(ReqWays(q)) do out[#out + 1] = Join({ way, { steps = { step } } }) end
		visiting[id] = nil
		out = Best(out)
	end
	takeMemo[id] = out
	return out
end

local function PrevWays(q)
	local lists = {}
	for _, p in ipairs(q.prev) do
		local id = math.abs(p)
		if p < 0 then
			lists[#lists + 1] = TakeWays(id)
		else
			local pq = AQ.Quest(id)
			local group = pq and pq.excl < 0 and AQ.Group(pq.excl)
			if group then
				local members = {}
				for _, g in ipairs(group) do members[#members + 1] = WaysTo(g) end
				lists[#lists + 1] = And(members, true)
			else
				lists[#lists + 1] = WaysTo(id)
			end
		end
	end
	return Or(lists)
end

local function CondWays(node)
	local c = C
	if node.op == "and" then
		local lists = {}
		for _, kid in ipairs(node) do lists[#lists + 1] = CondWays(kid) end
		return And(lists, true)
	end
	if node.op == "or" then
		local lists = {}
		for _, kid in ipairs(node) do lists[#lists + 1] = CondWays(kid) end
		return Or(lists)
	end
	if node.atom == "r" then return WaysTo(node.id) end
	if node.atom == "t" then return TakeWays(node.id) end
	-- "not", n, i, l, ?: as they are now (nothing a way can change)
	return AQ.Eval(node, c) and { EMPTY } or {}
end

function ReqWays(q)
	local lists = {}
	if #q.prev > 0 then lists[#lists + 1] = PrevWays(q) end
	if q.cond then lists[#lists + 1] = CondWays(AQ.CondTree(q.cond)) end
	return And(lists, false)
end

-- What quest id is for this character now: "available" (take it now), "level" (only its level holds it back),
-- "locked" (quests first; ways), or nil (done, in the log, repeatable, or never for this character).
-- anyLevel: its required level may be above yours (Find).
function LQ.State(id, anyLevel)
	if not AQ.Load() then return nil end
	local c = Char()
	local key = anyLevel and -id or id
	local known = stateOf[key]
	if known ~= nil then return known or nil, targetWays[key] end
	local q = AQ.Quest(id)
	local state, ways = false, nil
	if q and not AQ.Unreal(q) and q.flags % 4 == 0 and AQ.Why(id, c, { chain = true, anyLevel = anyLevel }) == "ok" then
		if AQ.Why(id, c, { anyLevel = true }) == "ok" then
			state = c.level >= q.min and "available" or "level"
		else
			local list = {}
			for _, way in ipairs(ReqWays(q)) do
				local n, d = Measure(way, c)
				if n - d > 0 then list[#list + 1] = way end
			end
			if #list > 0 then state, ways = "locked", list end
		end
	end
	stateOf[key] = state
	targetWays[key] = ways
	return state or nil, ways
end

-- The quests at a starter that are locked for you now (level met), in the data's order.
function LQ.LockedAt(key)
	if not AQ.Load() then return {} end
	Char()
	local known = lockedAt[key]
	if known then return known end
	local list = {}
	for _, id in ipairs(AQ.QuestsOf(key)) do
		if LQ.State(id, false) == "locked" then list[#list + 1] = id end
	end
	lockedAt[key] = list
	return list
end

--------------------------------------------------------------------------------
-- Places and words
--------------------------------------------------------------------------------

local function TitleIndex(id)
	local titles = ns.Data and ns.Data.QuestTitles
	if type(titles) ~= "string" then return nil end
	local _, e = titles:find("\n" .. id .. ":", 1, true)
	return e and titles:match("^([^\n]*)", e + 1) or nil
end
function LQ.Title(id) return AQ.TitleKnown(id) or TitleIndex(id) or ("Quest " .. id) end

local function PlayerPoint()
	local c, north, west = Nav.PlayerWorldPosition()
	if c and north and west then return { c = c, wx = north, wy = west } end
end

local function Yards(place, from)
	if not (place and from) then return nil end
	local c, north, west = Nav.PlaceWorldPosition(place)
	if not (c and north) or c ~= from.c then return nil end
	local dn, dw = north - from.wx, west - from.wy
	return math.sqrt(dn * dn + dw * dw)
end
LQ.Yards = Yards

-- The nearest spawn of a starter: a place on its map (title: its name), or its dungeon's entrance; inside: the
-- instance's name when it stands inside one.
local function StarterPlace(key, from)
	local name = AQ.GiverName(key)
	local best, bestYards
	for _, s in ipairs(AQ.SpawnsOf(key)) do
		local place = { mapID = s.mapID, x = s.x, y = s.y, title = name or "Quest giver" }
		local yards = Yards(place, from)
		if not best or (yards and (not bestYards or yards < bestYards)) then best, bestYards = place, yards end
	end
	if best then return best, nil end
	local map = AQ.Inside(key)
	local instance = map and AQ.Instance(map)
	if instance then
		local door
		-- the dungeon guide's entrance first (Data/Dungeons.lua, curated), else the data's (instance_template's)
		local guide = ns.DungeonGuide
		for _, d in ipairs(ns.Data and ns.Data.Dungeons or {}) do
			if d.map == map and d.entrance then
				door = { c = d.entrance.c, wx = d.entrance.x, wy = d.entrance.y }
				if guide and guide.EntranceOf then
					local ok, p = pcall(guide.EntranceOf, d)
					if ok and type(p) == "table" then door = p end
				end
				break
			end
		end
		if not door and instance.c then door = { c = instance.c, wx = instance.wx, wy = instance.wy } end
		local place
		if door then
			place = {}
			for k, v in pairs(door) do place[k] = v end
			place.title, place.note = name or instance.name, "Inside " .. instance.name
		end
		return place, instance.name
	end
	return nil, nil
end

-- The flight masters of a continent with their world points (C_TaxiMap through the flight layer), kept per session.
local CONTINENT_MAP = { [0] = 1415, [1] = 1414 }
local masters = {}
local function Masters(c)
	local known = masters[c]
	if known then return known end
	local list = {}
	local nodes = CONTINENT_MAP[c] and Nav.FlightPoints and Nav.FlightPoints(CONTINENT_MAP[c])
	for _, node in ipairs(type(nodes) == "table" and nodes or {}) do
		if node.place and node.x and node.x >= 0 and node.x <= 1 and node.y >= 0 and node.y <= 1 then
			local nc, north, west = Nav.PlaceWorldPosition(node.place)
			if nc == c then list[#list + 1] = { wx = north, wy = west, title = tostring(node.title or "") } end
		end
	end
	if #list > 0 then masters[c] = list end
	return list
end

-- "Gadgetzan, Tanaris", "Orgrimmar", "Feralas": the town of the nearest flight master within LQ.TOWN yards, the zone.
function LQ.PlaceText(place)
	if not place then return "" end
	if place.inside then return "Inside " .. place.inside end
	local ok, _, _, _, zone = pcall(Nav.PlaceZone, place)
	zone = ok and zone or nil
	local c, north, west = Nav.PlaceWorldPosition(place)
	local town
	if c and north then
		local best
		for _, m in ipairs(Masters(c)) do
			local d = math.sqrt((m.wx - north) ^ 2 + (m.wy - west) ^ 2)
			if d <= LQ.TOWN and (not best or d < best) then best, town = d, (m.title:match("^(.-),") or m.title) end
		end
	end
	if town and zone and town ~= zone then return town .. ", " .. zone end
	return town or zone or ""
end

-- Who to turn in to, from the game's waypoint text ("Return to Zilzibin Drumlore in Orgrimmar." -> "Zilzibin
-- Drumlore"), else our dungeon data's hand-in, else nil.
local function TurnInWho(id)
	local text = Plain(Call(C_QuestLog.GetNextWaypointText, id), "string")
	if text and text ~= "" then
		local who = text:gsub("^%a+ to ", ""):gsub("^%a+ with ", ""):gsub(" in [%u].*$", ""):gsub("[%.!]+$", "")
		if who ~= "" and #who <= 40 then return who end
	end
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[id]
	local finish = quest and quest.finish
	return finish and type(finish.name) == "string" and finish.name or nil
end

-- A place handed to the arrow: our own copy (QuestFollow's marker left out: its progress must not take our arrow).
local function OwnPlace(place, id, note)
	if not place then return nil end
	local copy = {}
	for k, v in pairs(place) do if k ~= "questFollow" then copy[k] = v end end
	copy.lockedQuest, copy.note = id, note or copy.note
	return copy
end

-- The action for quest id on a way (take: only taking it is needed) -> { kind, verb, who, place, inside }.
local function Action(id, take, from, target)
	local c = C
	if c.log[id] and not take then
		local complete = Plain(Call(C_QuestLog.IsComplete, id), "boolean") == true
		local QF = ns.QuestFollow
		local place = QF and QF.PlaceFor and QF.PlaceFor(id)
		if complete then
			local who = TurnInWho(id)
			return { kind = "turnin", verb = "Turn in to", who = who or LQ.Title(id), place = place }
		end
		return { kind = "finish", verb = "Finish", who = LQ.Title(id), place = place }
	end
	local q = AQ.Quest(id)
	local bestPlace, bestKey, bestInside, bestYards
	for _, key in ipairs(q and q.starters or {}) do
		if key:find("^[no]") then
			local place, inside = StarterPlace(key, from)
			local yards = Yards(place, from)
			if not bestKey or (yards and (not bestYards or yards < bestYards)) then bestPlace, bestKey, bestInside, bestYards = place, key, inside, yards end
		end
	end
	if not bestKey then
		-- An item starts it (The Corrupter: a Flayed Demon Skin; report 20261204-053313, the card said only "..."): the item is named, and what it starts. Its name comes from the client (asked for when not loaded).
		for _, key in ipairs(q and q.starters or {}) do
			local item = tonumber(key:match("^i(%d+)$"))
			local name = item and C_Item and C_Item.GetItemNameByID and Plain(Call(C_Item.GetItemNameByID, item), "string")
			if item and not name and C_Item and C_Item.RequestLoadItemDataByID then Call(C_Item.RequestLoadItemDataByID, item) end
			if name and name ~= "" then return { kind = "start", verb = "Loot", who = name, note = "It starts " .. LQ.Title(id) } end
		end
		return { kind = "start", verb = "Start", who = LQ.Title(id) }
	end
	local who = AQ.GiverName(bestKey) or (bestKey:sub(1, 1) == "o" and "object" or "quest giver")
	local object = bestKey:sub(1, 1) == "o"
	return { kind = object and "click" or "talk", verb = object and "Click the" or "Talk to", who = who, place = bestPlace, inside = bestInside }
end

local function NextOf(way, c)
	for i, step in ipairs(way.steps) do
		if not StepDone(step, c) then
			for _, id in ipairs(step.ids) do
				local ok
				if step.take then ok = c.log[id] or c.done[id] else ok = c.done[id] end
				if not ok then return i, step, id end
			end
		end
	end
end

-- The way shown of several: the fewest left, more done, then the nearer next step.
local function BestWay(ways, c, from)
	local best, bestN, bestD, bestYards
	for _, w in ipairs(ways or {}) do
		local n, d = Measure(w, c)
		local better = not best or (n - d < bestN - bestD) or (n - d == bestN - bestD and d > bestD)
		local tie = best and n - d == bestN - bestD and d == bestD
		local yards
		if tie or better then
			local _, step, sid = NextOf(w, c)
			local a = sid and Action(sid, step.take, from)
			yards = a and Yards(a.place, from)
			if tie then better = yards ~= nil and (bestYards == nil or yards < bestYards) end
		end
		if better then best, bestN, bestD, bestYards = w, n, d, yards end
	end
	return best
end

-- For the dungeon guide's prep plan and its rows (Modules/Guide/Dungeons.lua, the user 2026-12-07: "..."
-- walks every pre-quest): quest id's state at any level and, when locked, the way the card shows (BestWay) - the same
-- truth as the map's locked quests. -> state, way ({ steps = { { ids, take } } }) or nil.
function LQ.Way(id)
	local state, ways = LQ.State(id, true)
	if state ~= "locked" then return state, nil end
	return state, BestWay(ways, C, PlayerPoint())
end

-- The giver of quest id nearest the player, for the same plan: { key, name, place, inside (an instance's name),
-- object } or nil (an item or nothing known starts it).
function LQ.Giver(id)
	if not AQ.Load() then return nil end
	local q = AQ.Quest(id)
	local from = PlayerPoint()
	local best, bestYards
	for _, key in ipairs(q and q.starters or {}) do
		if key:find("^[no]") then
			local place, inside = StarterPlace(key, from)
			local yards = Yards(place, from)
			if not best or (yards and (not bestYards or yards < bestYards)) then
				best, bestYards = { key = key, place = place, inside = inside, object = key:sub(1, 1) == "o" }, yards
			end
		end
	end
	if best then best.name = AQ.GiverName(best.key) or (best.object and "object" or "quest giver") end
	return best
end

-- An NPC's or object's place nearest the player by its starter key ("n1495"), or nil when the data has no spawn of it.
function LQ.KeyPlace(key)
	if not AQ.Load() then return nil end
	local place, inside = StarterPlace(key, PlayerPoint())
	return place, inside
end

-- Everything the card, a row and the arrow need about quest id, or nil (nothing to do for it).
-- { id, title, state, n, d (the pips' steps: all, done), action, place, where, yards, need (red line), steps =
-- { { text, state = "done" / "next" / "left" } } }
function LQ.Info(id, anyLevel)
	local state, ways = LQ.State(id, anyLevel)
	if not state then return nil end
	local c = C
	local q = AQ.Quest(id)
	local from = PlayerPoint()
	local info = { id = id, title = LQ.Title(id), state = state, n = 0, d = 0, steps = {} }
	if c.level < q.min then info.need = "Needs level " .. q.min end
	local way
	if ways then way = BestWay(ways, c, from) end
	if way then
		info.way, info.n, info.d = way, Measure(way, c)
		local nextIndex, step, sid = NextOf(way, c)
		for i, s in ipairs(way.steps) do
			local names = {}
			for _, sidN in ipairs(s.ids) do names[#names + 1] = LQ.Title(sidN) end
			info.steps[i] = { text = table.concat(names, " and "), state = StepDone(s, c) and "done" or (i == nextIndex and "next" or "left") }
		end
		if sid then info.action = Action(sid, step.take, from) end
	end
	if not info.action then
		-- nothing left before it (or only its level): its own giver
		info.action = Action(id, true, from)
	end
	local a = info.action
	a.where = a.inside and ("Inside " .. a.inside) or a.note or LQ.PlaceText(a.place)
	-- Who gives the quest itself (the card names it under the title: report 20261204-053313, "..."); nil when the next action is at that giver already.
	for _, key in ipairs(q and q.starters or {}) do
		if key:find("^[no]") then
			local giver = AQ.GiverName(key)
			if giver and giver ~= a.who then info.giver = giver end
			break
		end
	end
	a.yards = Yards(a.place, from)
	info.place = OwnPlace(a.place, id, a.verb .. " " .. a.who)
	info.yards = a.yards
	return info
end

-- The pips: { true (done), false (left) ... }, at most LQ.PIPS (a longer way in that many equal parts).
function LQ.Pips(n, d)
	local out = {}
	if not n or n <= 0 then return out end
	local count = math.min(n, LQ.PIPS)
	local done = n <= LQ.PIPS and d or math.floor(d * LQ.PIPS / n)
	for i = 1, count do out[i] = i <= done end
	return out
end

--------------------------------------------------------------------------------
-- The arrow: to the next step, and on by itself while it is ours
--------------------------------------------------------------------------------

local following, lastPlace
local follow = CreateFrame("Frame")
local pending = false

local function Ours()
	local target = Nav.GetTarget and Nav.GetTarget()
	return target ~= nil and following ~= nil and target.lockedQuest == following
end

local function StopFollowing()
	following, lastPlace = nil, nil
	follow:UnregisterAllEvents()
	AQ.Refresh()
end

-- Where the arrow goes for quest id now (nil: nowhere).
function LQ.NextPlace(id)
	local info = LQ.Info(id, true)
	return info and info.place or nil
end

local function SamePlace(a, b) return Nav.SamePlace and Nav.SamePlace(a, b) or a == b end

local function Repoint()
	pending = false
	if not following then return end
	local target = Nav.GetTarget()
	if target ~= nil and not Ours() then StopFollowing() return end
	local state = LQ.State(following, true)
	if not state then
		-- taken (or never again): the arrow's work is done
		if Ours() then Nav.Clear() end
		StopFollowing()
		return
	end
	local place = LQ.NextPlace(following)
	if not place then
		-- nowhere to point now (a step started from an item): our arrow goes, the chain stays followed
		if Ours() then Nav.Clear() end
		lastPlace = nil
		return
	end
	if SamePlace(place, target) then return end
	if target == nil and SamePlace(place, lastPlace) then return end -- arrived there and nothing changed yet
	lastPlace = place
	Nav.SetTarget(place)
end
local GuardedRepoint = Guard(Repoint)
local function Soon()
	if pending then return end
	pending = true
	C_Timer.After(0.5, GuardedRepoint)
end

follow:SetScript("OnEvent", Guard(function() Soon() end))

-- One click: the arrow to quest id's next step (a pin, a card's Guide me, a Find row). Returns the place.
function LQ.Guide(id)
	local place = LQ.NextPlace(id)
	if not place then return nil end
	local db = Settings()
	if not (db and db.arrow) then ns.Print(Nav.ArrowOffText(place.title or LQ.Title(id))) return place end
	following, lastPlace = id, place
	follow:UnregisterAllEvents()
	for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do
		if C_EventUtils.IsEventValid(event) then follow:RegisterEvent(event) end
	end
	AQ.Refresh() -- its character reads are wanted while we follow
	Nav.SetTarget(place)
	return place
end
function LQ.Following() return following end

-- Another target than ours, or the player stopping the arrow: we let go.
if Nav.OnTarget then
	Nav.OnTarget(function(place)
		if following and not (type(place) == "table" and place.lockedQuest == following) then StopFollowing() end
	end)
end
if Nav.OnStop then Nav.OnStop(function() if following then StopFollowing() end end) end

--------------------------------------------------------------------------------
-- The map layer
--------------------------------------------------------------------------------

local function CardShow(owner, data) if ns.LockedCard then ns.LockedCard.ShowFor(owner, data.locked, "map") end end
local function CardHide(owner) if ns.LockedCard then ns.LockedCard.Hide(owner) end end
local function PinClick(data) LQ.Guide(data.locked) end

-- One pin's data: the giver's place, the quest's look (atlas sizes NavigationMap.lua ATLAS_SIZE: QuestNormal 24 since 0.99.124).
function LQ.PinData(id, s)
	local giver = AQ.GiverName(s.key) or "Quest giver"
	return {
		x = s.x, y = s.y, title = LQ.Title(id), alone = true, atlas = LQ.BANG, icon = LQ.BANG_FILE, desaturate = true,
		color = { LQ.GREY, LQ.GREY, LQ.GREY }, badge = LQ.LOCK, badgeIcon = LQ.LOCK_FILE, badgeBox = { 17, 15, 9, 12 },
		scale = 20 / 18, kind = "lockedQuest", locked = id, lines = { giver },
		-- (a stack's tooltip row, NavigationMap.lua: the lock and grey, as on a giver's own tooltip - never a yellow bang)
		rowMarkup = ("|A:%s:12:9|a "):format(LQ.LOCK), titleColor = { 0.5, 0.5, 0.5 },
		place = { mapID = s.mapID, x = s.sx or s.x, y = s.sy or s.y, title = giver },
		card = CardShow, cardHide = CardHide, onClick = PinClick,
	}
end

local function YellowShown(minimap)
	if minimap then return AQ.MinimapOn() end
	return AQ.MapOn() and Nav.LayerShown("availableQuests")
end

local function Provider(mapID)
	if not MapOn() or not AQ.Load() then return nil end
	if ns.MapSurface and ns.MapSurface.Off("locked") then return nil end -- (map safe mode, MapSurface.lua)
	if not AQ.QuestMap(mapID) then return nil end
	local yellow = YellowShown(false)
	local out = {}
	-- 0.99.127 (the user, 2026-11-15, the Drag in Orgrimmar: the grey locked "!" lay on top of a giver's green "?"): a
	-- giver where a quest in your log is turned in or worked on keeps that quest's pin (Blizzard's on the map underneath,
	-- ours elsewhere); its locked quests are only listed, greyed, in our quest pin's tooltip (LQ.TooltipNear), as with a
	-- giver who has a yellow "!". By the quest log's own points (C_QuestLog.GetQuestsOnMap), within LQ.AT yards.
	local logPoints = ns.LogQuests and ns.LogQuests.WorldPoints and ns.LogQuests.WorldPoints(mapID) or {}
	for _, s in ipairs(AQ.SpawnsOn(mapID)) do
		local c, north, west
		if #logPoints > 0 then c, north, west = ns.MapSurface.WorldOf(mapID, s.x, s.y) end
		local logHere = c and ns.LogQuests.NearPoint(logPoints, c, north, west, LQ.AT)
		if not (yellow and #AQ.Offers(s.key) > 0) and not logHere then
			for _, id in ipairs(LQ.LockedAt(s.key)) do
				AQ.TitleKnown(id) -- asked ahead of the hover
				out[#out + 1] = LQ.PinData(id, s)
			end
		end
	end
	return out
end
LQ.Provider = Provider

-- Its switch is the Show on the map tile alone: the feature stays on (so the tile can turn it on; Questie loaded: off,
-- the tile greyed), and the map is wanted for it only while it is on (Nav.MapWanted: off = free).
Nav.AddLayer("lockedQuests", "Locked quests", Guard(Provider), { group = "Quests",
	feature = function() return not Questie() end, wanted = function() return MapOn() end,
	isShown = function() local db = Settings() return db ~= nil and db.lockedQuests == true end,
	setShown = function(on) ns.SetOption("navigation", "lockedQuests", on and true or false) end,
})

-- A quest pin's tooltip (LogQuests.lua): the locked quests of a giver within LQ.AT yards of its point, greyed.
function LQ.TooltipNear(tooltip, mapID, x, y)
	if not (MapOn() and Nav.LayerShown("lockedQuests") and AQ.Load()) then return end
	local c, north, west = ns.MapSurface.WorldOf(mapID, x, y)
	if not c then return end
	local lock = ("|A:%s:12:9|a "):format(LQ.LOCK)
	for _, s in ipairs(AQ.SpawnsOn(mapID)) do
		local sc, sn, sw = ns.MapSurface.WorldOf(mapID, s.x, s.y)
		if sc == c and math.abs(sn - north) <= LQ.AT and math.abs(sw - west) <= LQ.AT then
			for _, id in ipairs(LQ.LockedAt(s.key)) do tooltip:AddLine(lock .. LQ.Title(id), 0.5, 0.5, 0.5) end
		end
	end
end

-- A giver's tooltip (AQ.Tooltip) with a yellow bang: its locked quests greyed with the lock, no count.
function LQ.TooltipLines(tooltip, data)
	if data.minimap then
		if not MinimapOn() then return end
	elseif not (MapOn() and Nav.LayerShown("lockedQuests")) then
		return
	end
	local lock = ("|A:%s:12:9|a "):format(LQ.LOCK)
	for _, id in ipairs(LQ.LockedAt(data.key)) do
		tooltip:AddLine(lock .. LQ.Title(id), 0.5, 0.5, 0.5)
	end
end

--------------------------------------------------------------------------------
-- The minimap (MinimapTick.lua drives it, RaresMinimap.lua's math, AvailableQuests' places)
--------------------------------------------------------------------------------

local MM = ns.RaresMinimap
local EDGE_FADE = 8
local layer, pins, used = nil, {}, 0

local function Layer()
	if layer then return layer end
	layer = CreateFrame("Frame", nil, Minimap) -- unnamed (rulebook 8: minimap button sweepers)
	layer:SetAllPoints(Minimap)
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 4)
	layer:Hide()
	return layer
end

local function InsideBy(v, x, y)
	local round = v.shape[(x >= 0 and 2 or 1) + (y < 0 and 2 or 0)]
	if round then return v.r - math.sqrt(x * x + y * y) end
	return v.r - math.max(math.abs(x), math.abs(y))
end

local function MiniEnter(self)
	if ns.LockedCard and self.quest then ns.LockedCard.ShowFor(self, self.quest, "minimap") end
end
local function MiniLeave(self) if ns.LockedCard then ns.LockedCard.Hide(self) end end
local function MiniClick(self) if self.quest then LQ.Guide(self.quest) end end

local function PlacePin(id, x, y, alpha)
	used = used + 1
	local pin = pins[used]
	if not pin then
		pin = CreateFrame("Button", nil, layer)
		pin:SetFrameLevel(layer:GetFrameLevel() + 2)
		pin:SetSize(MINI_DRAW, MINI_DRAW)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		if not pin.icon:SetAtlas(LQ.BANG) then pin.icon:SetTexture(LQ.BANG_FILE) end
		pin.icon:SetDesaturated(true)
		pin.icon:SetVertexColor(LQ.GREY, LQ.GREY, LQ.GREY)
		pin.lock = pin:CreateTexture(nil, "OVERLAY")
		pin.lock:SetSize(7, 9)
		pin.lock:SetPoint("TOPLEFT", pin, "TOPLEFT", 13, -12)
		if not pin.lock:SetAtlas(LQ.LOCK) then pin.lock:SetTexture(LQ.LOCK_FILE) end
		pin:RegisterForClicks("LeftButtonUp")
		pin:SetScript("OnEnter", Guard(MiniEnter))
		pin:SetScript("OnLeave", MiniLeave)
		pin:SetScript("OnClick", Guard(MiniClick))
		pins[used] = pin
	end
	pin.quest = id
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

local function DrawMinimap(shared)
	if not (MM and MM.View) or not MinimapOn() or AQ.InInstance() or not AQ.Load() then HideAll() return false end
	local v = (shared == true and MM.FrameView) and MM.FrameView() or MM.View()
	if not v then HideAll() return false end
	Layer()
	local Tk = ns.MinimapTick if Tk and Tk.Anchor then Tk.Anchor(layer, v, pins) end -- (where these pins are drawn from: the glide, MinimapTick.lua)
	used = 0
	local reach = v.yards * 1.42
	local yellow = YellowShown(true)
	for _, spot in ipairs(AQ.Spots(v.continent)) do
		local dn, dw = spot.north - v.north, spot.west - v.west
		if dn * dn + dw * dw <= reach * reach and not (yellow and #AQ.Offers(spot.key) > 0) then
			local list = LQ.LockedAt(spot.key)
			if #list > 0 then
				local x, y = MM.Project(v, spot.north, spot.west)
				for i, id in ipairs(list) do
					local px = x + (i - 1) * 12 -- a giver's second locked quest beside the first
					local inside = InsideBy(v, px, y)
					if inside >= 0 then PlacePin(id, px, y, math.min(1, inside / EDGE_FADE)) end
				end
			end
		end
	end
	for i = used + 1, #pins do pins[i]:Hide() end
	layer:SetShown(used > 0)
	return true
end
LQ.DrawMinimap = DrawMinimap

local Ticks = ns.MinimapTick
if Ticks then
	Ticks.Listen(function(shared, ended)
		if not MinimapOn() or AQ.InInstance() then return end
		DrawMinimap(shared and not ended)
	end, { on = function() return MinimapOn() end, walk = function() return MinimapOn() and not AQ.InInstance() end, every = 0.1 })
end

--------------------------------------------------------------------------------
-- Find nearest: quests by name (Data/QuestTitles.lua, one string loaded with the addon; its index is made at the first
-- typed word). Each Find opened reads the character again (AQ.ReadAgain): with both quest switches off no event keeps
-- that read fresh. Questie loaded: one grey line instead ("Questie shows quests", MapFindData.lua).
--------------------------------------------------------------------------------

local index -- { { id, lower title }, ... }
local function Index()
	if index then return index end
	local titles = ns.Data and ns.Data.QuestTitles
	if type(titles) ~= "string" then return {} end
	index = {}
	for id, title in titles:gmatch("\n(%d+):([^\n]*)") do index[#index + 1] = { tonumber(id), title:lower() } end
	return index
end
function LQ.IndexLoaded() return index ~= nil end -- docs/harness (off = free)

-- Find opened (MapFind.lua): the character read again, the ways worked out again.
function LQ.Fresh()
	AQ.ReadAgain()
	Forget()
end

-- Rows for a typed word: at most LQ.FIND, fewest steps first. { key, quest, name, place, yards, n, d, locked }.
function LQ.Search(word, from)
	if type(word) ~= "string" or #word < 3 or Questie() or not AQ.Load() then return {} end
	-- ranked by what they are (take it now first) and the steps left, from the states alone; the full answer (places,
	-- yards) only for the rows shown
	local RANK = { available = 0, level = 1, locked = 2 }
	local found = {}
	for _, entry in ipairs(Index()) do
		if entry[2]:find(word, 1, true) then
			local state, ways = LQ.State(entry[1], true)
			if state then
				local left = 0
				if ways and ways[1] then
					local n, d = Measure(ways[1], C)
					left = n - d
				end
				found[#found + 1] = { id = entry[1], rank = RANK[state] or 3, left = left, lower = entry[2] }
			end
		end
	end
	table.sort(found, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.left ~= b.left then return a.left < b.left end
		return a.lower < b.lower
	end)
	local rows = {}
	for i = 1, math.min(LQ.FIND, #found) do
		local info = LQ.Info(found[i].id, true)
		if info then
			local locked = info.state ~= "available"
			rows[#rows + 1] = { key = "quest:" .. info.id, quest = info.id, name = info.title, place = info.place,
				yards = from and Yards(info.place, from) or info.yards, n = info.n, d = info.d, locked = locked,
				atlas = LQ.BANG, file = LQ.BANG_FILE }
		end
	end
	return rows
end

--------------------------------------------------------------------------------
-- Refresh (Navigation.lua's, and AvailableQuests' character reads)
--------------------------------------------------------------------------------

AQ.AlsoWanted(function() return MapOn() or MinimapOn() or following ~= nil end)
AQ.OnReset(function(reset, titleOf)
	if reset then
		Forget()
		if following then Soon() end
		if MinimapOn() then DrawMinimap() end
	elseif titleOf then
		if ns.LockedCard and ns.LockedCard.Redraw then ns.LockedCard.Redraw() end
		if ns.Nav and ns.Nav.RefreshPins then ns.Nav.RefreshPins("lockedQuests") end -- (a title arrived: the kept pins' text)
	end
end)

function LQ.Refresh()
	Forget()
	AQ.Refresh()
	DrawMinimap()
	if Ticks then Ticks.Refresh() end
	if not (MapOn() or MinimapOn()) and ns.LockedCard and ns.LockedCard.Hide then ns.LockedCard.Hide() end
end

function LQ.Listening() return follow:IsEventRegistered("QUEST_LOG_UPDATE") end -- docs/harness
function LQ.ResetForTest() following, lastPlace, index = nil, nil, nil follow:UnregisterAllEvents() Forget() end
