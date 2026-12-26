-- Guide > Route: the fastest way to a place, not the straight line. When something asks the arrow to point at a
-- place, this plans the way there over walking, your own flight paths, zeppelins, elevators and your hearthstone,
-- and hands the arrow a list of legs; the arrow then shows one leg at a time and moves on as you reach each.
--
-- What it knows:
--   * flight paths: the ones this character has, recorded whenever a flight master's map is open
--     (TAXIMAP_OPENED, C_TaxiMap.GetAllTaxiNodes: nodes marked Reachable). Nothing is assumed before that.
--   * hearthstone: where it goes, recorded when you bind (HEARTHSTONE_BOUND) or arrive after using it; whether it
--     is ready (C_Container.GetItemCooldown). Suggested only when it beats the best plan WITHOUT it by the minutes set
--     on the Map and arrow page (hearthMinutes, default 5: it has a 1 hour cooldown), never with "no hearthstone" on
--     (0.77.2: Thunder Bluff -> Crossroads offered it to save 40 seconds). The walk from where it lands counts the
--     mount-up and the town's turns (HEARTH_WALK).
--   * flights as the game flies them (2026-11-15): Data/TaxiNetwork.lua, the client's direct legs. You pick the
--     destination once and the taxi flies the shortest chain of legs through nodes you know, so a flight is one leg
--     "Fly to X" with its stops (R.TaxiRoute). Times: your own flights, Forever's, InFlight's Classic table
--     (Modules/Guide/NavigationFlight.lua Nav.FlightPair), else the chain's legs; the straight line at FLY only for a
--     node the network does not place.
--   * zone exits (0.80.3): Data/ZoneExits.lua. Walking to another zone goes exit by exit (roads, tunnels, passes,
--     Blackrock Mountain), a locked gate only when this character can open it; with no way known the arrow says so.
--   * zeppelins, boats and elevators: Data/Transport.lua. The Undercity and Thunder Bluff's mesas are regions of their
--     own; only an elevator connects them to the world, so a route out of the Undercity starts at an elevator.
--   * inside an instance (no position there): the plan starts at its entrance, "Leave <instance>" first.
-- Speeds: walking 7 yd/s (14 when mounted or from level 40: R.TravelSpeed), flying about 30 yd/s. The plan is the
-- cheapest path in seconds (Dijkstra over a few dozen nodes), and when plain walking is cheapest the arrow simply
-- points straight.

local _, ns = ...

local R = {}
ns.Route = R

local MODULE_ID = "route"
local db

local issecretvalue = issecretvalue or function() return false end
local WALK, MOUNTED, FLY = 7, 14, 30
local HEARTH_ITEM, HEARTH_SPELL = 6948, 8690
local HEARTH_CAST, PLAN_SAVES = 12, 120 -- a plan only when it beats the straight walk by two minutes
local HEARTH_MOUNT, HEARTH_WALK = 3, 1.4 -- after the hearth: mounting up, and a town's paths against the straight line
local TAKEOFF = 8
local Distance -- below (Positions and regions)

-- The minutes the Hearthstone must save (Map and arrow > Hearthstone if it saves), in seconds.
function R.HearthThreshold()
	local nav = ns.GetDB and ns.GetDB("navigation")
	local minutes = nav and tonumber(nav.hearthMinutes) or 5
	return math.max(1, minutes) * 60
end

-- A flight between two of this character's flight nodes, as the game flies it (2026-11-15): you pick the destination
-- once and the taxi flies the shortest chain of direct legs through nodes you know (Data/TaxiNetwork.lua, R.TaxiRoute
-- below). No such chain: no flight (math.huge). Its time: a time flown and measured for that pair (yours, Forever's),
-- else InFlight's Classic time for the pair when the chain is the one it was timed on (every node of your side known
-- on the way), else the sum of the chain's legs. A node the network does not place (none within 300 yards) keeps the
-- old guess: the pair's known time, else the distance. Kept per pair of node names (no string made per question) until
-- Navigation's flight times or this character's flight nodes change.
-- The Legacy perk Frequent Flier (flight mount 20% faster; Modules/Character/Legacy.lua, off until /spookie legacyprobe
-- confirmed the readings) scales the estimates by 0.8: InFlight's Classic times, Forever's new-route estimates, the legs'
-- times and the distance guess. A time flown and measured (yours, Forever's) already has the perk in it and stays as it is.
local FLIER = 0.8
local costMemo, costGeneration, costFlier, costNodes = {}, nil, nil, nil
local function FlightCost(u, v)
	local generation = ns.Nav.flightGeneration
	local flier = ns.Legacy and ns.Legacy.Has("Frequent Flier") and FLIER or 1
	local nodes = R.TaxiKnown()
	if generation ~= costGeneration or flier ~= costFlier or nodes ~= costNodes then costMemo, costGeneration, costFlier, costNodes = {}, generation, flier, nodes end
	local row = costMemo[u.label]
	if not row then row = {} costMemo[u.label] = row end
	local cost = row[v.label]
	if cost then return cost end
	local known, estimate = nil, false
	if ns.Nav.FlightPair then known, estimate = ns.Nav.FlightPair(u.label, v.label) end
	local chain, whole = R.TaxiRoute(u.label, v.label)
	if chain == false then
		cost = math.huge
	elseif chain then
		if known and not (estimate and not whole) then cost = known * (estimate and flier or 1) + TAKEOFF
		else cost = chain.seconds * flier + TAKEOFF end
	else
		cost = known and (known * (estimate and flier or 1) + TAKEOFF) or (Distance(u, v) * 1.3 / FLY * flier + TAKEOFF)
	end
	row[v.label] = cost
	return cost
end
R.FlightCost = FlightCost -- docs/harness/audit1008.lua (Frequent Flier)

local Guard = ns.Guard("route")

local CharacterKey = ns.CharacterKey

-- This character's table of a per-character field: read only unless create, so a look (a plan, a count) never lays an
-- empty record in the settings (Test mode's route stand-in writes nothing, plan 2026-10-19 Task 12). The empty answer
-- is one table, never written: the flight node cache knows it again (FlightNodes).
local NONE = {}
local function Mine(field, create)
	if create then return ns.PerCharacter(db, field) end
	local all = db[field]
	local mine = type(all) == "table" and all[CharacterKey()]
	return type(mine) == "table" and mine or NONE
end

--------------------------------------------------------------------------------
-- Positions and regions
--------------------------------------------------------------------------------

local Plain = ns.Plain

-- The player's world position with height: continent, north, west, up (up may be nil).
local UNDERCITY_MAP, THUNDER_BLUFF_MAP = 1458, 1456
-- The Ruins of Lordaeron above the city answer as the Undercity's map too (in game 2026-10-13, report 125934: zone
-- "Undercity", subzone "Ruins of Lordaeron", 249 yards north of the elevators - the arrow sent the player to the
-- city's elevator foot "below you" and up again). There the subzone tells the surface: area 153 (AreaTable 70205),
-- named by the client in its own language.
local RUINS_AREA = 153

-- On the Undercity's map but up in the Ruins (the subzone is area 153's name).
local function InRuins()
	local ok, subzone = pcall(GetSubZoneText)
	subzone = ok and Plain(subzone, "string") or nil
	if not subzone or subzone == "" then return false end
	local name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(RUINS_AREA)
	return subzone == (name or "Ruins of Lordaeron")
end

-- The zone (uiMapID) the player walks in: the map's zone, but Tirisfal Glades up in the Ruins (area 153's parent is
-- Tirisfal; report 20261013-143953 on 0.90.7: taken to be in the Undercity's zone, the plan still began with the zone
-- exit "To Tirisfal Glades (the elevators up to the Ruins of Lordaeron)").
local TIRISFAL_MAP = 1420
function R.PlayerZone()
	local mapID = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	if mapID == UNDERCITY_MAP and InRuins() then return TIRISFAL_MAP end
	return R.ZoneOfMap(mapID)
end

local function PlayerPosition()
	local c, x, y = ns.Nav.PlayerWorldPosition()
	if not c then return end
	local z
	if UnitPosition then
		local ok, _, _, up = pcall(UnitPosition, "player")
		if ok then z = Plain(up, "number") end
	end
	-- No usable height (none, or the 0 a restricted answer gives - always on Forever, rulebook): the map the player is
	-- on decides instead - the Undercity's own map is below ground unless the subzone is the Ruins above it, Thunder
	-- Bluff's is on the mesas, anything else is the world outside.
	if not z or z == 0 then
		local mapID = C_Map.GetBestMapForUnit("player")
		if mapID == UNDERCITY_MAP and not InRuins() then z = -50 elseif mapID == THUNDER_BLUFF_MAP then z = 130 else z = nil end
	end
	return c, x, y, z
end

-- A place's height for the regions: its own, else -50 for a place on the Undercity's map (the whole map is the city
-- underground; the Ruins above it are on Tirisfal's map) and 130 on Thunder Bluff's (the city is the mesas), else nil.
-- 0.77.3: the arrow to Owen Thadd from the Trade Quarter went up the elevator and down again.
function R.PlaceHeight(place)
	if type(place) ~= "table" then return nil end
	if place.wz then return place.wz end
	if place.mapID == UNDERCITY_MAP then return -50 end
	if place.mapID == THUNDER_BLUFF_MAP then return 130 end
	return nil
end

R.PlayerPosition = function() return PlayerPosition() end -- continent, north, west, height (Navigation.lua's progress)

function R.RegionOf(c, x, y, z)
	for _, region in ipairs(ns.Data.Regions or {}) do
		if region.c == c and x >= region.x1 and x <= region.x2 and y >= region.y1 and y <= region.y2 then
			if (not region.zMax or (z and z <= region.zMax)) and (not region.zMin or (z and z >= region.zMin)) then return region.key end
		end
	end
	return "world"
end

-- A flight node's height: the flight master's within 80 yards of it (Data/Transport.lua FlightMasters), nil when none is
-- listed. A node recorded from the taxi map carries no height of its own.
function R.FlightHeight(c, x, y)
	for _, fm in ipairs(ns.Data.FlightMasters or {}) do
		if fm.c == c and (fm.x - x) ^ 2 + (fm.y - y) ^ 2 <= 80 * 80 then return fm.z end
	end
	return nil
end

function Distance(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

--------------------------------------------------------------------------------
-- What this character has: flight paths and the hearthstone
--------------------------------------------------------------------------------

local function RecordFlights()
	if not (GetTaxiMapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and Enum.FlightPathState) then return end
	local mapID = GetTaxiMapID()
	if not mapID then return end
	local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
	if not ok or type(nodes) ~= "table" then return end
	local flights = Mine("flights", true) -- written: the one place that creates this character's list
	local added = 0
	for _, node in ipairs(nodes) do
		if (node.state == Enum.FlightPathState.Reachable or node.state == Enum.FlightPathState.Current) and node.position and type(node.name) == "string" then
			local continent, position = C_Map.GetWorldPosFromMapPos(mapID, node.position)
			if continent and position then
				local name = node.name:gsub(",.*$", "") -- "Crossroads, The Barrens" -> "Crossroads"
				if not flights[name] then added = added + 1 end
				flights[name] = { c = continent, x = math.floor(position.x), y = math.floor(position.y) }
			end
		end
	end
	if added > 0 then
		ns.Print(("route: %d flight path%s learned from this flight master."):format(added, added == 1 and "" or "s"))
	end
end

local function RecordHearth()
	local c, x, y, z = PlayerPosition()
	if not c then return end
	local name = GetBindLocation and GetBindLocation() or "your inn"
	if issecretvalue(name) then name = "your inn" end
	db.hearth = db.hearth or {}
	db.hearth[CharacterKey()] = { c = c, x = math.floor(x), y = math.floor(y), z = z and math.floor(z) or nil, name = name }
end

local function Hearth()
	return db.hearth and db.hearth[CharacterKey()]
end

local function HearthReady()
	if not (C_Item and C_Item.GetItemCount) then return false end
	local okCount, count = pcall(C_Item.GetItemCount, HEARTH_ITEM)
	if not okCount or not Plain(count, "number") or count < 1 then return false end
	if not (C_Container and C_Container.GetItemCooldown) then return true end
	local ok, start, duration = pcall(C_Container.GetItemCooldown, HEARTH_ITEM)
	if not ok then return false end
	start, duration = Plain(start, "number"), Plain(duration, "number")
	if not start or not duration or start == 0 then return true end
	return start + duration - GetTime() <= 0
end

--------------------------------------------------------------------------------
-- Zones and the ways between them (0.80.3)
--------------------------------------------------------------------------------
-- 2026-10-08, the user in game at Kargath with the arrow on a Library Book in the Cauldron: "..." - the arrow pointed straight across the Badlands' mountain wall. Walking now stays inside a zone; from
-- one zone to the next it goes only through the zone exits (Data/ZoneExits.lua: both sides of every road, tunnel, lift
-- and pass), so a plan to another zone runs exit by exit, and the route line shows each one. A crossing behind a gate
-- (GATES) is walked only when this character can open it. A node off the zone graph (a region under or above the
-- world: the Undercity, Thunder Bluff's rises; a zone with no exits; a point no zone answers for) walks as before
-- (Search: wild).
local ZONE_TYPE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
local openGates = false -- RideBetween: every quest-bound link and gate drawn as open

-- The zone a map belongs to: the map itself when it is a zone, else the first zone among its parents; nil when the map
-- is a continent or above (or unknown).
function R.ZoneOfMap(mapID)
	for _ = 1, 8 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if not (info and info.mapType) then return nil end
		if info.mapType == ZONE_TYPE then return mapID end
		if info.mapType < ZONE_TYPE then return nil end
		mapID = info.parentMapID
	end
	return nil
end

-- The zone under a world point (Navigation.lua's Nav.PlaceZone: the continent map's own answer), kept per 25 yards.
local zoneMemo = {}
function R.ZoneAt(c, x, y)
	local key = ("%d:%d:%d"):format(c, math.floor(x / 25), math.floor(y / 25))
	local known = zoneMemo[key]
	if known ~= nil then return known or nil end
	local mapID = ns.Nav.PlaceZone and ns.Nav.PlaceZone({ c = c, wx = x, wy = y })
	local zone = mapID and R.ZoneOfMap(mapID) or nil
	zoneMemo[key] = zone or false
	return zone
end

-- Passages that need something (Data/ZoneExits.lua field 10). The Stonewrought Pass tunnel between Loch Modan and
-- Searing Gorge is shut at both ends by a locked door (CMaNGOS classic-db gameobjects 150137/150138, lock 84; the Forever
-- client's Lock.db2 84: the Key to Searing Gorge, item 5396, or Lockpicking at 225). Each door's lever is on the tunnel
-- side, so neither end opens from outside without one of the two.
local LOCKPICKING = 633 -- the Lockpicking skill line
local GATES = {
	searingGorgeGate = { item = 5396, quest = 3201, lockpicking = 225,
		text = "Locked gate: opens with the Key to Searing Gorge (Alliance quest At Last!) or Lockpicking 225. Its levers are inside the tunnel." },
}
R.GATES = GATES

-- Lockpicking's rank, when the client tells it (C_SkillInfo.GetSkillLineInfoByID, the way Modules/Bars/SmartMacros.lua
-- reads First Aid); 0 when it does not.
local function LockpickingRank()
	if not (C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID) then return 0 end
	local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, LOCKPICKING)
	return ok and type(info) == "table" and Plain(info.rank, "number") or 0
end

-- Can this character open the gate? The key in the bags (C_Item.GetItemCount), or Lockpicking at the gate's rank. The
-- quest that gives the key counts too: the key goes on the key ring in the 1.12 world, which an item count may not see
-- (not confirmed on Forever), and the quest is only done once the key was handed over.
function R.GateOpen(key)
	local gate = key and GATES[key]
	if not gate then return true end
	if openGates then return true end
	if gate.item and C_Item and C_Item.GetItemCount then
		local ok, count = pcall(C_Item.GetItemCount, gate.item)
		count = ok and Plain(count, "number") or nil
		if count and count > 0 then return true end
	end
	if gate.lockpicking and LockpickingRank() >= gate.lockpicking then return true end
	if gate.quest and C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, gate.quest)
		if ok and Plain(done, "boolean") then return true end
	end
	return false
end

-- The zone graph, built once from the static data (review 0.80.3: a search must not rebuild it): every exit as a node
-- with its other end (across: the exit back from the zone it leads into, nearest first; a one-way exit lands at the
-- nearest exit of that zone), the exits per zone, and the zones on the graph. Rebuilt only when ns.Data.ZoneExits is
-- another table (the harness swaps it). R.graphBuilds counts the builds (docs/harness/zoneexits1008.lua).
local CROSS_RANGE = 1200
local CROSS_LEG = 80 -- yards: a crossing at least this long is a leg of its own (R.Plan)
local TINY_WALK = 15 -- yards: a walk shorter than this is no leg of its own (R.Plan)
R.AT_EXIT = 40 -- yards: a target this close to a zone exit is in the exit's zone (R.Plan; a field: the file's locals)
local graphData, graphSource
local nodeZoneMemo = {} -- "c:x:y" (25 yd) -> the zone a connector or flight node walks in, or false
-- The same per data table (a Transport side, a recorded flight node, the hearth): no key string made per search.
local sourceZone = setmetatable({}, { __mode = "k" })
R.graphBuilds, R.zoneLookups = 0, 0

-- The verb for a crossing's leg: through a tunnel, pass, gate or mountain; take a lift; cross a bridge; else follow.
local function CrossText(way)
	if way:find("^through ") then return (way:gsub("^%l", string.upper)) end
	local lower = way:lower()
	if lower:find("lift") or lower:find("elevator") then return "Take " .. way end
	if lower:find("tunnel") or lower:find("pass") or lower:find("gate") or lower:find("ramp") or lower:find("hold") or lower:find("mountain") then return "Through " .. way end
	if lower:find("bridge") or lower:find("span") then return "Cross " .. way end
	return "Follow " .. way
end
R.CrossText = CrossText

local function Graph()
	local data = ns.Data.ZoneExits
	if graphData and graphSource == data then return graphData end
	R.graphBuilds = R.graphBuilds + 1
	graphSource = data
	wipe(nodeZoneMemo)
	wipe(sourceZone)
	local g = { zones = {}, byZone = {}, byContinent = {} }
	for _, e in ipairs(data or {}) do
		local node = { c = e[3], x = e[4], y = e[5], region = "world", kind = "exit", zone = e[1], toZone = e[2],
			toName = e[6], way = e[9] or ("the way into " .. e[6]), gate = e[10] or nil,
			label = "To " .. e[6] .. " (" .. (e[9] or "the way in") .. ")" }
		node.crossText = CrossText(node.way)
		g.zones[e[1]] = true
		g.byZone[e[1]] = g.byZone[e[1]] or {}
		table.insert(g.byZone[e[1]], node)
		g.byContinent[e[3]] = g.byContinent[e[3]] or {}
		table.insert(g.byContinent[e[3]], node)
	end
	for _, list in pairs(g.byContinent) do
		for _, a in ipairs(list) do
			local back, landing, backD, landD
			for _, b in ipairs(g.byZone[a.toZone] or {}) do
				if b.c == a.c then
					local d = Distance(a, b)
					if d <= CROSS_RANGE then
						if b.toZone == a.zone and (not backD or d < backD) then back, backD = b, d end
						if not landD or d < landD then landing, landD = b, d end
					end
				end
			end
			a.across = back or landing
		end
	end
	graphData = g
	return g
end

-- The zone a connector, flight node or hearth landing walks in (kept per 25 yards until the graph changes): its own
-- zone when that is on the graph, else the zone of the nearest exit on its continent (review 0.80.3: a node no zone
-- answered for walked to every zone, a shortcut over the mountains), nil when the continent has no exits.
local function NodeZone(g, c, x, y)
	local key = ("%d:%d:%d"):format(c, math.floor(x / 25), math.floor(y / 25))
	local known = nodeZoneMemo[key]
	if known ~= nil then return known or nil end
	R.zoneLookups = R.zoneLookups + 1
	local zone = R.ZoneAt(c, x, y)
	if not (zone and g.zones[zone]) then
		zone = nil
		local bestD
		for _, e in ipairs(g.byContinent[c] or {}) do
			local d = (e.x - x) ^ 2 + (e.y - y) ^ 2
			if not bestD or d < bestD then zone, bestD = e.zone, d end
		end
	end
	nodeZoneMemo[key] = zone or false
	return zone
end

-- Do two zones meet at an open border: a crossing between them that is a road or a bridge, not a way the map art does
-- not show (MapExtras.lua Extras.Hidden: tunnels, lifts, passes, paths, ramps, gates)? Kept per graph.
local openMemo, openGraph = {}, nil
function R.OpenBorder(a, b)
	local g = Graph()
	if g ~= openGraph then openMemo, openGraph = {}, g end
	local key = a < b and (a .. ":" .. b) or (b .. ":" .. a)
	local known = openMemo[key]
	if known ~= nil then return known end
	local open = false
	local Hidden = ns.MapExtras and ns.MapExtras.Hidden
	for _, e in ipairs(g.byZone[a] or {}) do
		if e.toZone == b and not e.gate and not (Hidden and Hidden(e.way)) then open = true break end
	end
	openMemo[key] = open
	return open
end

-- Is zone a smaller on the ground than zone b (C_Map.GetMapWorldSize, yards)? false when either size is unknown.
function R.SmallerZone(a, b)
	if not (C_Map and C_Map.GetMapWorldSize) then return false end
	local okA, wa, ha = pcall(C_Map.GetMapWorldSize, a)
	local okB, wb, hb = pcall(C_Map.GetMapWorldSize, b)
	wa, ha, wb, hb = okA and Plain(wa, "number"), okA and Plain(ha, "number"), okB and Plain(wb, "number"), okB and Plain(hb, "number")
	if not (wa and ha and wb and hb) or wa * ha <= 0 then return false end
	return wa * ha < wb * hb
end

-- Every zone answer forgotten (a new map data load; the harness between its stubbed worlds).
function R.ForgetZones() wipe(zoneMemo) wipe(nodeZoneMemo) wipe(sourceZone) end

--------------------------------------------------------------------------------
-- The plan
--------------------------------------------------------------------------------

-- The cheapest way in seconds from a world point to another over walking, the character's flight paths, zeppelins,
-- elevators and (useHearth) the hearthstone: Dijkstra over a few dozen nodes. Returns the seconds (math.huge when
-- there is no way), the path's nodes start to goal, how each was reached, and the start, goal and hearth nodes.
-- A connector that needs a quest done (Scooty's transporter) or a faction: usable now? openGates: drawn as if it
-- were (the dungeon quests' path, where the quest is one of the stops before the ride). openGates is declared above
-- (Zones and the ways between them): a gated zone exit is drawn as open the same way.
local function LinkUsable(link)
	if link.side then
		local faction = UnitFactionGroup and UnitFactionGroup("player")
		if faction ~= link.side then return false end
	end
	if link.quest and not openGates then
		local done = C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(link.quest)
		if not done then return false end
	end
	return true
end

R.searches = 0 -- how many searches ran (docs/harness/requests0772.lua: a tooltip hover runs none)

-- A small binary heap of (cost, index) pairs for the search (lazy: a stale entry is skipped when popped). Two parallel
-- number arrays kept between searches (plan 2026-10-12 Task 34: a { cost, index } table per push was most of a
-- search's garbage); a search never runs inside another, so HeapNew empties the one heap. It pops in the same order as
-- the table heap before it (docs/harness/routeheap.lua).
local heap = { n = 0, cost = {}, index = {} }
local function HeapNew()
	heap.n = 0
	return heap
end
local function HeapPush(h, cost, index)
	local costs, indexes = h.cost, h.index
	local n = h.n + 1
	h.n = n
	while n > 1 do
		local parent = math.floor(n / 2)
		if costs[parent] <= cost then break end
		costs[n], indexes[n] = costs[parent], indexes[parent]
		n = parent
	end
	costs[n], indexes[n] = cost, index
end
local function HeapPop(h)
	local size = h.n
	if size == 0 then return nil end
	local costs, indexes = h.cost, h.index
	local topCost, topIndex = costs[1], indexes[1]
	local lastCost, lastIndex = costs[size], indexes[size]
	size = size - 1
	h.n = size
	if size > 0 then
		local n = 1
		while true do
			local l, r, small, smallCost = n * 2, n * 2 + 1, n, lastCost
			if l <= size and costs[l] < smallCost then small, smallCost = l, costs[l] end
			if r <= size and costs[r] < smallCost then small, smallCost = r, costs[r] end
			if small == n then break end
			costs[n], indexes[n] = costs[small], indexes[small]
			n = small
		end
		costs[n], indexes[n] = lastCost, lastIndex
	end
	return topCost, topIndex
end

-- The connector and flight nodes (Task 34): made once, not per search. A link's two ends are kept per link table (a
-- swapped Data/Transport.lua makes new ones); whether a link is usable (faction, quest) is still asked per search.
-- The flight nodes are kept while this character's flight table, the regions and the flight masters are the same
-- tables and every recorded node is the one they were made from (a taxi map read replaces an entry; the harness writes
-- the table directly): one pass over the flights per search, nothing made. Like the exits (Graph), a kept node's
-- per-search fields (index, zone, bucket) are set again by each search.
local linkNodes = setmetatable({}, { __mode = "k" })
local function LinkNodes(link)
	local pair = linkNodes[link]
	if not pair then
		local a = { c = link.a.c, x = link.a.x, y = link.a.y, z = link.a.z, region = link.a.region or "world", kind = link.kind, label = link.a.label, place = link.a.place, src = link.a }
		local b = { c = link.b.c, x = link.b.x, y = link.b.y, z = link.b.z, region = link.b.region or "world", kind = link.kind, label = link.b.label, place = link.b.place, src = link.b }
		a.partner, a.link, b.link = b, link, link
		if not link.oneWay then b.partner = a end -- a one-way ride (a transporter) only goes from a to b
		pair = { a, b }
		linkNodes[link] = pair
	end
	return pair[1], pair[2]
end
-- The taxi network (2026-11-15, the user in game: from Orgrimmar to Gadgetzan the route said "..." - three picks on the flight map for what the game flies as one, and through
-- Ashenvale, which no Horde taxi does: every pair of known nodes was taken for a direct flight and a pair no source
-- timed got the straight line). Data/TaxiNetwork.lua holds the client's direct legs; a flight goes the shortest chain of
-- them (in yards, as the server picks it) through nodes this character knows. A recorded node is the network's node of
-- this character's side standing nearest it on its continent, within NET_MATCH yards (the taxi map gives the names in
-- the client's language, so the position decides). Built with the flight nodes (FlightNodes) and kept with them.
local NET_MATCH = 300
local EMPTY_LIST = {}
local SIDE = { Horde = "H", Alliance = "A" }
local network = {}
local function Network()
	local data = ns.Data.TaxiNetwork
	local faction = UnitFactionGroup and Plain(UnitFactionGroup("player"), "string")
	local side = SIDE[faction or ""]
	if network.data == data and network.side == side then return network end
	network = { data = data, side = side, out = {} }
	if not (type(data) == "table" and side) then return network end
	local function Ours(id) local n = data.nodes[id] return n and (n[6] == side or n[6] == "B") end
	for _, leg in ipairs(data.legs or EMPTY_LIST) do
		if Ours(leg[1]) and Ours(leg[2]) then
			network.out[leg[1]] = network.out[leg[1]] or {}
			table.insert(network.out[leg[1]], leg)
		end
	end
	network.Ours = Ours
	return network
end

-- The shortest chains from one node, in yards, through the nodes in known (every node of the side when nil): per node
-- id { yards, seconds, previous id }. A few dozen nodes: the plain O(n^2) search.
local function Chains(net, from, known)
	local best, done = { [from] = { 0, 0, nil } }, {}
	while true do
		local u, uYards
		for id, row in pairs(best) do
			if not done[id] and (not uYards or row[1] < uYards) then u, uYards = id, row[1] end
		end
		if not u then break end
		done[u] = true
		local row = best[u]
		for _, leg in ipairs(net.out[u] or EMPTY_LIST) do
			local v = leg[2]
			if not done[v] and (not known or known[v]) then
				local yards = row[1] + leg[3]
				local seen = best[v]
				if not seen or yards < seen[1] then best[v] = { yards, row[2] + leg[4], u } end
			end
		end
	end
	return best
end

local function NetNode(net, c, x, y)
	local bestId, bestD
	for id, n in pairs(net.data and net.data.nodes or EMPTY_LIST) do
		if n[2] == c and net.Ours(id) then
			local d = (n[3] - x) ^ 2 + (n[4] - y) ^ 2
			if d <= NET_MATCH * NET_MATCH and (not bestD or d < bestD) then bestId, bestD = id, d end
		end
	end
	return bestId
end

-- This character's known nodes on the network: { net, ids = label -> node id, names = node id -> label, known = id set,
-- chains = per from id (Chains), whole = the same through every node, paths = per pair }. Made by FlightNodes.
local function TaxiKnown(flights)
	local net = Network()
	local taxi = { net = net, ids = {}, names = {}, known = {}, chains = {}, whole = {}, paths = {} }
	if not net.Ours then return taxi end
	for name, node in pairs(flights) do
		if type(node) == "table" and node.c then
			local id = NetNode(net, node.c, node.x, node.y)
			if id then taxi.ids[name], taxi.names[id], taxi.known[id] = id, name, true end
		end
	end
	return taxi
end

-- The flight from one known node to another (by label) as the game flies it: { seconds, ids = { from, stops..., to } },
-- and whether it is the chain every node of the side known would give (InFlight's Classic times were flown so). false
-- when no chain of known nodes leads there; nil when either node is off the network (Route keeps its old guess).
function R.TaxiRoute(fromLabel, toLabel)
	local taxi = R.TaxiKnown()
	local a, b = taxi and taxi.ids[fromLabel], taxi and taxi.ids[toLabel]
	if not (a and b) or a == b then return nil end
	local key = a .. ">" .. b
	local memo = taxi.paths[key]
	if memo == nil then
		taxi.chains[a] = taxi.chains[a] or Chains(taxi.net, a, taxi.known)
		local row = taxi.chains[a][b]
		if not row then
			memo = false
		else
			local ids, cursor = {}, b
			while cursor do table.insert(ids, 1, cursor) cursor = taxi.chains[a][cursor][3] end
			taxi.whole[a] = taxi.whole[a] or Chains(taxi.net, a, nil)
			local same, cursor2, i = true, b, #ids
			while cursor2 do
				if ids[i] ~= cursor2 then same = false break end
				cursor2, i = taxi.whole[a][cursor2] and taxi.whole[a][cursor2][3], i - 1
			end
			memo = { seconds = row[2], ids = ids, whole = same and i == 0 }
		end
		taxi.paths[key] = memo
	end
	if not memo then return false end
	return memo, memo.whole
end

-- The stops a flight passes between two known nodes (by label), in order: { { name, c, x, y }, ... } (the names as
-- this character's taxi map gave them); empty for a direct leg or a node off the network.
function R.FlightStops(fromLabel, toLabel)
	local chain = R.TaxiRoute(fromLabel, toLabel)
	local stops = {}
	if not chain then return stops end
	local taxi = R.TaxiKnown()
	for i = 2, #chain.ids - 1 do
		local id = chain.ids[i]
		local n = taxi.net.data.nodes[id]
		stops[#stops + 1] = { name = taxi.names[id] or (n[1]:gsub(",.*$", "")), c = n[2], x = n[3], y = n[4] }
	end
	return stops
end

local flightCache = { list = {}, byName = {} }
-- The known nodes on the network as the last flight node build made them (FlightCost keys its memo on it).
function R.TaxiKnown() return flightCache.taxi end
R.flightNodeBuilds = 0 -- docs/harness/routeheap.lua
local function FlightNodes()
	local flights = Mine("flights")
	local cache = flightCache
	local fresh = cache.flights == flights and cache.regions == ns.Data.Regions and cache.masters == ns.Data.FlightMasters
		and cache.taxi ~= nil and cache.taxi.net == Network()
	if fresh then
		local count = 0
		for name, node in pairs(flights) do
			count = count + 1
			local f = cache.byName[name]
			if not (f and f.src == node) then fresh = false break end
		end
		fresh = fresh and count == #cache.list
	end
	if not fresh then
		R.flightNodeBuilds = R.flightNodeBuilds + 1
		local list, byName = {}, {}
		for name, node in pairs(flights) do
			-- Its height and region from the flight master standing there (the Undercity's is underground, Thunder Bluff's
			-- on the mesas: Data/Transport.lua FlightMasters); "world" for every other.
			local fz = R.FlightHeight(node.c, node.x, node.y)
			local f = { c = node.c, x = node.x, y = node.y, z = fz, region = R.RegionOf(node.c, node.x, node.y, fz), kind = "flight", label = name, src = node }
			list[#list + 1] = f
			byName[name] = f
		end
		cache.list, cache.byName, cache.flights, cache.regions, cache.masters = list, byName, flights, ns.Data.Regions, ns.Data.FlightMasters
		cache.taxi = TaxiKnown(flights)
	end
	return cache.list
end
R.FlightNodes = FlightNodes

-- The search's working tables, kept between searches and emptied at the start of each (Task 34: a search made a
-- dozen tables of a hundred and more entries each; a search never runs inside another). What a search returns is
-- its own: the path, and how each node on it was reached.
local scratch = { nodes = {}, best = {}, previous = {}, how = {}, done = {}, buckets = {}, wild = {}, gates = {} }
local EMPTY = {}

-- startZone, goalZone: the zones (uiMapIDs) of the start and the goal when the caller knows them (the player's map,
-- the target's map); else looked up. Walking is held to zones (Zones and the ways between them) when the two differ.
-- extra: more goals ({ c, x, y, z } world points) for R.TravelSecondsMany - the search then runs until every goal is
-- settled and returns their costs as a ninth answer.
local function Search(c, x, y, z, tc, tx, ty, tz, label, useHearth, speed, startZone, goalZone, extra)
	R.searches = R.searches + 1
	-- On foot as you will travel: mounted when riding now or from level 40 (R.TravelSpeed; 2026-11-15: a level 54 standing
	-- still was planned at walking pace, so every walk leg cost twice its time against the flights and the Hearthstone).
	speed = speed or R.TravelSpeed()
	local nodes = scratch.nodes
	wipe(nodes)
	local function Add(node) nodes[#nodes + 1] = node node.index = #nodes return node end
	local start = Add({ c = c, x = x, y = y, z = z, region = R.RegionOf(c, x, y, z), kind = "start" })
	local goal = Add({ c = tc, x = tx, y = ty, z = tz, region = R.RegionOf(tc, tx, ty, tz), kind = "goal", label = label })
	local goals = { goal }
	for _, p in ipairs(extra or EMPTY) do
		goals[#goals + 1] = Add({ c = p.c, x = p.x, y = p.y, z = p.z, region = R.RegionOf(p.c, p.x, p.y, p.z), kind = "goal" })
	end
	local g = Graph()
	-- The start's and the goals' zones: the known one or the point's, when on the graph; nil walks anywhere (wild).
	local function EndZone(node, known)
		if node.region ~= "world" then return nil end
		local zone = known or R.ZoneAt(node.c, node.x, node.y)
		-- On the surface inside the Undercity's rectangle is the Ruins of Lordaeron, which is Tirisfal Glades (the city
		-- itself is its own region, below). Report 20261207-045914: the Ruins of Lordaeron dungeon's door was taken to
		-- be in the Undercity's zone, so the way there went by "...".
		if zone == UNDERCITY_MAP then zone = TIRISFAL_MAP end
		return zone and g.zones[zone] and zone or nil
	end
	start.zone, goal.zone = EndZone(start, startZone), EndZone(goal, goalZone)
	local zoned = (start.zone or goal.zone) and start.zone ~= goal.zone and true or false
	for i = 2, #goals do
		goals[i].zone = EndZone(goals[i])
		if goals[i].zone ~= start.zone then zoned = true end
	end
	-- Walking with zones: only within one zone, from zone to zone only along an exit. The start or a goal off the graph
	-- (no zone answers, a zone without exits) walks to anything (wild); every other node in the world outside walks in
	-- its zone or the zone of the exit nearest it (NodeZone); a node under or above the world (the Undercity, Thunder
	-- Bluff's rises) walks in its region only.
	start.wild = zoned and start.region == "world" and start.zone == nil
	for _, node in ipairs(goals) do node.wild = zoned and node.region == "world" and node.zone == nil end
	local first = #nodes + 1

	-- Connectors: both ends of every zeppelin and elevator (kept: LinkNodes).
	for _, link in ipairs(ns.Data.Transport or {}) do
		if LinkUsable(link) then
			local a, b = LinkNodes(link)
			Add(a)
			Add(b)
		end
	end
	-- Flight paths this character has (kept: FlightNodes).
	local flightNodes = FlightNodes()
	for _, f in ipairs(flightNodes) do Add(f) end

	-- With zones: the exits join (static nodes, built once: Graph), every other node gets its zone (kept: NodeZone), and
	-- the walkers are sorted into buckets - a zone's, a region's - so a node only looks at its own bucket and the wild.
	local buckets, wild, gates = scratch.buckets, scratch.wild, scratch.gates
	for _, list in pairs(buckets) do wipe(list) end
	wipe(wild)
	wipe(gates)
	local function Bucket(key, node)
		local list = buckets[key]
		if not list then list = {} buckets[key] = list end
		list[#list + 1] = node
		node.bucket = key
	end
	if zoned then
		for _, list in pairs(g.byContinent) do
			for _, e in ipairs(list) do Add(e) Bucket(e.zone, e) end
		end
	end
	-- The hearthstone, when it goes somewhere known, is ready, and is wanted. Added last (Task 34): every kept node (a
	-- connector, a flight node, an exit) then has the same index in R.Plan's two searches, with and without the stone,
	-- so the first search's answers still read right after the second (before, the exits' moved up by one).
	local hearth = Hearth()
	local hearthNode
	if useHearth and hearth and not db.noHearth and HearthReady() then
		hearthNode = Add({ c = hearth.c, x = hearth.x, y = hearth.y, z = hearth.z, region = R.RegionOf(hearth.c, hearth.x, hearth.y, hearth.z), kind = "hearth", label = hearth.name, src = hearth })
	end
	if zoned then
		for i, node in ipairs(nodes) do
			if node.kind ~= "exit" then
				if node.wild then
					wild[#wild + 1] = node
					node.bucket = nil
				elseif node.region ~= "world" then
					Bucket(node.c .. ":" .. node.region, node)
				else
					local zone
					if i < first then zone = node.zone
					else
						local src = node.src
						local known = src and sourceZone[src]
						if known ~= nil then zone = known or nil
						else
							zone = NodeZone(g, node.c, node.x, node.y)
							if src then sourceZone[src] = zone or false end
						end
					end
					node.zone = zone
					Bucket(zone or ("c" .. node.c), node)
				end
			end
		end
	end
	local function GateOpen(key)
		if not key then return true end
		local open = gates[key]
		if open == nil then open = R.GateOpen(key) gates[key] = open end
		return open
	end

	-- Dijkstra over a heap. Edges: walking (without zones: between nodes of the same continent and region; with zones:
	-- within a bucket, and to and from the wild); an exit to its other end; a connector to its other end; a flight node
	-- to every other flight node on its continent; the start to the hearth.
	local best, previous, how, done = scratch.best, scratch.previous, scratch.how, scratch.done
	wipe(previous)
	wipe(how)
	wipe(done)
	for i = 1, #nodes do best[i] = math.huge end
	best[start.index] = 0
	local heap = HeapNew()
	HeapPush(heap, 0, start.index)
	local function Relax(u, v, cost, kind)
		local candidate = best[u.index] + cost
		if candidate < best[v.index] then
			best[v.index], previous[v.index], how[v.index] = candidate, u, kind
			HeapPush(heap, candidate, v.index)
		end
	end
	local function Walk(u, v)
		if v ~= u and v.c == u.c and v.region == u.region then
			-- From the hearth's landing: mount up, and the town's paths are longer than the straight line.
			local cost = u == hearthNode and (HEARTH_MOUNT + Distance(u, v) * HEARTH_WALK / speed) or Distance(u, v) / speed
			Relax(u, v, cost, "walk")
		end
	end
	local open = #goals
	while true do
		local cost, i = HeapPop(heap)
		if not cost then break end
		local u = nodes[i]
		if not done[i] and cost <= best[i] then
			done[i] = true
			if u.kind == "goal" then
				open = open - 1
				if open == 0 then break end
			end
			if not zoned or u.wild then
				for _, v in ipairs(nodes) do Walk(u, v) end
			else
				for _, v in ipairs(buckets[u.bucket] or EMPTY) do Walk(u, v) end
				for _, v in ipairs(wild) do Walk(u, v) end
			end
			-- A zone exit to its other end: the road over the border, the tunnel, the pass - when its gate (if any) opens.
			if zoned and u.across and GateOpen(u.gate) and GateOpen(u.across.gate) then Relax(u, u.across, Distance(u, u.across) / speed, "cross") end
			if u.partner then Relax(u, u.partner, u.link.time + u.link.wait, "ride") end
			if u.kind == "flight" then
				for _, v in ipairs(flightNodes) do
					if v ~= u and v.c == u.c then Relax(u, v, FlightCost(u, v), "ride") end
				end
			end
			if u == start and hearthNode then Relax(u, hearthNode, HEARTH_CAST, "hearth") end
		end
	end
	local path, pathHow = {}, {}
	if best[goal.index] < math.huge then
		local cursor = goal
		while cursor do
			table.insert(path, 1, cursor)
			pathHow[cursor.index] = how[cursor.index]
			cursor = previous[cursor.index]
		end
	end
	local costs
	if extra then
		costs = {}
		for k = 2, #goals do costs[k - 1] = best[goals[k].index] end
	end
	-- how: per node index, for the path's nodes only (its own table: R.Plan reads the first search's after a second).
	return best[goal.index], path, pathHow, start, goal, hearthNode, speed, zoned, costs
end

-- Seconds from one place to another the way the arrow would plan it (no hearthstone: it is used once, from where
-- the character stands), for ordering stops (Modules/Guide/Dungeons.lua's prep plan). Places: { c, wx, wy[, wz] } or
-- { mapID, x, y }. nil when either place is unknown; the straight walk when there is no better way.
-- speed: yards a second on foot (default mounted; the Library Books' planner passes R.TravelSpeed()).
function R.TravelSeconds(from, to, speed)
	local c, x, y = ns.Nav.PlaceWorldPosition(from)
	local tc, tx, ty = ns.Nav.PlaceWorldPosition(to)
	if not (c and tc) then return nil end
	speed = speed or MOUNTED
	if db and db.enabled then
		local seconds = Search(c, x, y, R.PlaceHeight(from), tc, tx, ty, R.PlaceHeight(to), to.title, false, speed)
		if seconds < math.huge then return seconds end
	end
	if c ~= tc then return 3600 end -- another continent, and nothing known that crosses: last
	local dx, dy = x - tx, y - ty
	return math.sqrt(dx * dx + dy * dy) / speed
end

-- TravelSeconds from one place to many in one search (review 0.80.3: Modules/Guide/Dungeons.lua's prep plan asked for
-- every stop left from where it stands, one search each): a list of seconds in the order of places, each as
-- TravelSeconds would answer (nil for a place that cannot be placed, or false given in its stead).
function R.TravelSecondsMany(from, places, speed)
	local c, x, y = ns.Nav.PlaceWorldPosition(from)
	if not c then return nil end
	speed = speed or MOUNTED
	local out, points, order = {}, {}, {}
	for i, place in ipairs(places) do
		local pc, px, py
		if type(place) == "table" then pc, px, py = ns.Nav.PlaceWorldPosition(place) end
		if pc then
			points[#points + 1] = { c = pc, x = px, y = py, z = R.PlaceHeight(place) }
			order[#points] = i
		end
	end
	if #points == 0 then return out end
	if db and db.enabled then
		local first = table.remove(points, 1)
		local cost, _, _, _, _, _, _, _, costs = Search(c, x, y, R.PlaceHeight(from), first.c, first.x, first.y, first.z, nil, false, speed, nil, nil, points)
		table.insert(points, 1, first)
		out[order[1]] = cost < math.huge and cost or nil
		for k, v in ipairs(costs or {}) do out[order[k + 1]] = v < math.huge and v or nil end
	end
	for k, p in ipairs(points) do
		local i = order[k]
		if not out[i] then
			if p.c ~= c then out[i] = 3600 else out[i] = math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) / speed end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- The quick estimate (review 0.77.3: a search costs a few ms; the Library Books' plan and the restock row's tooltip
-- want hundreds of answers). Walking straight, or walking to the flight master nearest the start, the flight (its real
-- time) and walking from the one nearest the goal; across the sea the cheapest boat or zeppelin between the two
-- continents with the same estimate on each side. No elevators, no hearthstone: a ranking, not the arrow's plan.
--   local q = R.QuickPrepare(speed)    once, then  R.Quick(q, R.QuickAnchor(q, c, x, y), R.QuickAnchor(q, c2, x2, y2))
--------------------------------------------------------------------------------

function R.QuickPrepare(speed)
	if db then FlightNodes() end -- the known nodes on the taxi network (FlightCost)
	local q = { speed = speed or WALK, fm = {}, links = {} }
	for name, node in pairs(db and Mine("flights") or {}) do
		if type(node) == "table" and node.c then
			q.fm[node.c] = q.fm[node.c] or {}
			table.insert(q.fm[node.c], { c = node.c, x = node.x, y = node.y, label = name })
		end
	end
	return q
end

function R.QuickAnchor(q, c, x, y)
	local anchor = { c = c, x = x, y = y }
	local bestD
	for _, f in ipairs(q.fm[c] or {}) do
		local d = Distance(anchor, f)
		if not bestD or d < bestD then anchor.fm, anchor.fmD, bestD = f, d, d end
	end
	return anchor
end

local function QuickSame(q, a, b)
	local walk = Distance(a, b) / q.speed
	if a.fm and b.fm and a.fm ~= b.fm then
		local fly = a.fmD / q.speed + FlightCost(a.fm, b.fm) + b.fmD / q.speed
		if fly < walk then return fly end
	end
	return walk
end

function R.Quick(q, a, b)
	if a.c == b.c then return QuickSame(q, a, b) end
	if not q.crossings then
		q.crossings = {}
		for _, link in ipairs(ns.Data.Transport or {}) do
			if link.a.c ~= link.b.c and LinkUsable(link) then
				local ea, eb = R.QuickAnchor(q, link.a.c, link.a.x, link.a.y), R.QuickAnchor(q, link.b.c, link.b.x, link.b.y)
				q.crossings[#q.crossings + 1] = { ea, eb, link.time + link.wait }
				if not link.oneWay then q.crossings[#q.crossings + 1] = { eb, ea, link.time + link.wait } end
			end
		end
	end
	local best = math.huge
	for _, crossing in ipairs(q.crossings) do
		local from, to, ride = crossing[1], crossing[2], crossing[3]
		if from.c == a.c and to.c == b.c then
			local total = QuickSame(q, a, from) + ride + QuickSame(q, to, b)
			if total < best then best = total end
		end
	end
	return best < math.huge and best or 3600
end

-- How fast this character gets about on foot for planning ahead: mounted when riding now or at level 40 and up
-- (riding is learned at 40 in the 1.12 world), else walking.
function R.TravelSpeed()
	if IsMounted and IsMounted() then return MOUNTED end
	local level = UnitLevel and UnitLevel("player")
	if type(level) == "number" and not issecretvalue(level) and level >= 40 then return MOUNTED end
	return WALK
end

-- The ride between two places, as the route would take it: the first zeppelin, elevator or flight of the cheapest way
-- ("Zeppelin to Grom'gol", "Fly to Booty Bay") and its kind ("zeppelin", "flight", "elevator"), or nil when the way
-- is on foot (or unknown). For the dungeon quests'
-- path (Modules/Guide/DungeonsFinder.lua), which shows a ride as a small stop between two towns.
function R.RideBetween(from, to)
	if not (db and db.enabled) then return nil end
	local c, x, y = ns.Nav.PlaceWorldPosition(from)
	local tc, tx, ty = ns.Nav.PlaceWorldPosition(to)
	if not (c and tc) then return nil end
	openGates = true
	local ok, cost, path, how = pcall(Search, c, x, y, R.PlaceHeight(from), tc, tx, ty, R.PlaceHeight(to), to.title, false, MOUNTED)
	openGates = false
	if not ok or cost == math.huge then return nil end
	for i = 2, #path do
		local a, b = path[i - 1], path[i]
		if how[b.index] == "ride" then
			if a.kind == "transporter" then return a.link and a.link.name or "Transporter", "transporter" end
			if b.kind == "flight" then return "Fly to " .. (b.label or "?"), "flight" end
			if a.kind == "zeppelin" then return "Zeppelin to " .. (b.place or "?"), "zeppelin" end
			if a.kind == "boat" then return ((a.link and a.link.name) or "Boat") .. " to " .. (b.place or "?"), "boat" end
			return "Elevator " .. ((b.z or 0) > (a.z or 0) and "up" or "down"), "elevator"
		end
	end
	return nil
end

-- The town a place is in, by name, when one is near (within 250 yards): a connector's town (Booty Bay at Scooty's
-- transporter, Grom'gol at its tower) or one of the character's flight masters ("Booty Bay, Stranglethorn" ->
-- "Booty Bay"). nil when none is near (the zone's name is the caller's fallback).
function R.TownNear(place)
	local c, x, y = ns.Nav.PlaceWorldPosition(place)
	if not c then return nil end
	local best, bestD = nil, 250
	local function Try(name, nc, nx, ny)
		if type(name) ~= "string" or nc ~= c or not nx then return end
		local d = math.sqrt((nx - x) ^ 2 + (ny - y) ^ 2)
		if d < bestD then best, bestD = name, d end
	end
	for _, link in ipairs(ns.Data.Transport or {}) do
		for _, side in ipairs({ link.a, link.b }) do
			if side.place and not side.place:find("^the ") then Try(side.place, side.c, side.x, side.y) end
		end
	end
	if db then
		for name, node in pairs(Mine("flights") or {}) do
			if type(node) == "table" then Try((tostring(name):match("^([^,]+)")), node.c, node.x, node.y) end
		end
	end
	return best
end

-- Inside an instance the client gives no world position (Navigation.lua: "no position here"), so before 2026-11-15
-- nothing was planned until you came out. Now the plan starts at the instance's entrance (Data/Dungeons.lua: dungeons,
-- raids and Forever's own, by GetInstanceInfo's instance id or name) with a leg "Leave <instance>" first - unless the
-- Hearthstone is the way, which works from inside. Leaving is a zone change, and the arrow plans again from there.
local function InstanceEntrance()
	if not GetInstanceInfo then return nil end
	local ok, name, kind, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if not ok or Plain(kind, "string") == "none" then return nil end
	instanceID, name = Plain(instanceID, "number"), Plain(name, "string")
	if not (instanceID or name) then return nil end
	for _, list in ipairs({ ns.Data.Dungeons, ns.Data.Raids }) do
		for _, d in ipairs(list or EMPTY_LIST) do
			if d.entrance and ((instanceID and d.map == instanceID) or (name and d.name == name)) then return d, instanceID end
		end
	end
	for _, d in pairs(ns.Data.ForeverInstances or EMPTY_LIST) do
		if type(d) == "table" and d.entrance and name and d.name == name then return d, instanceID end
	end
	return nil
end

R.InstanceEntrance = InstanceEntrance -- Navigation.lua: the way back to a corpse inside

-- A flight leg's stops and its whole line (2026-11-15): the taxi flies on through the stops by itself, so consecutive
-- flights are one leg, "Fly to Gadgetzan" - its stops (the names, for the arrow's tooltip) and its points from the
-- flight master through each stop to the landing (leg.hops, for a line along the real way) from the network.
local function FlightLeg(leg)
	local stops = R.FlightStops(leg.from.label, leg.to.label)
	local names, hops = {}, { { c = leg.from.c, x = leg.from.x, y = leg.from.y } }
	for _, stop in ipairs(stops) do
		names[#names + 1] = stop.name
		hops[#hops + 1] = { c = stop.c, x = stop.x, y = stop.y }
	end
	hops[#hops + 1] = { c = leg.to.c, x = leg.to.x, y = leg.to.y }
	leg.stops, leg.hops = names, hops
	leg.tip = #names > 0 and (leg.text .. " (via " .. table.concat(names, ", ") .. ")") or nil
end

-- target: a place ({ c, wx, wy, wz } or { mapID, x, y }). Returns a list of legs, or nil when plain walking is
-- the way (or nothing is known); then whether the Hearthstone is in it, the seconds it saves, and (with no legs)
-- true when the target lies in another zone and no way there is known (no straight line is offered: Navigation.lua).
-- A leg: { kind = "walk" | "ride" | "hearth", to = node, from = node, text, after }; a flight leg also has stops (the
-- names flown through), hops (its points, from the flight master to the landing) and tip (its text with the stops);
-- the leg out of an instance has leave = true.
-- R.lastCost / R.lastStraight: the plan's seconds and the straight walk's (math.huge when none), for the harness.
function R.Plan(target)
	if not (db and db.enabled) then return end
	local c, x, y, z = PlayerPosition()
	local instance, instanceID
	if not c then
		instance, instanceID = InstanceEntrance()
		if not instance then return end
		c, x, y, z = instance.entrance.c, instance.entrance.x, instance.entrance.y, nil
	end
	local tc, tx, ty, tz = ns.Nav.PlaceWorldPosition(target)
	if not tc then return end
	tz = R.PlaceHeight(target) or tz
	-- The zones: the player's map's and the target's own map's (or looked up from the point when it has none).
	local startZone = not instance and R.PlayerZone() or nil
	local goalZone = target.mapID and R.ZoneOfMap(target.mapID) or nil
	-- A point given on one zone's map can lie in a smaller zone inside that map's rectangle (Tanaris' covers the south of
	-- Un'Goro's crater): the zone the point is in wins when it is the smaller of the two (C_Map.GetMapWorldSize; 2026-11-15,
	-- the user in Un'Goro: a quest pin 160 yards away, given on Tanaris' map, was routed up the ramp into Tanaris and
	-- back down, a U a thousand yards long). Never the bigger one: a city's own map (Stormwind on Elwynn's) stays.
	if goalZone then
		local at = R.ZoneAt(tc, tx, ty)
		if at and at ~= goalZone and Graph().zones[at] and R.SmallerZone(at, goalZone) then goalZone = at end
	end
	goalZone = ns.Nav.GroundZone(tc, tx, ty) or goalZone -- (whatever map the point was given on)
	-- A point right at a zone exit's mouth is in that exit's zone (the exit stands on its own zone's side of the border),
	-- whatever map it was given on or the continent answers there - zone maps overlap at borders. Report
	-- 20261117-184624: Salfa stands at Winterspring's end of the Timbermaw Hold tunnel, where the continent map says
	-- Felwood (the map's readout over her: "Felwood 68.3, 6.3"); her turn-in was routed into the tunnel, out at Felwood's
	-- end and back. Not a gated exit or a lift (their two sides are not one walk).
	do
		local nearest, best = nil, R.AT_EXIT * R.AT_EXIT
		for _, e in ipairs(Graph().byContinent[tc] or EMPTY) do
			local d = (e.x - tx) ^ 2 + (e.y - ty) ^ 2
			if d <= best and not e.gate and not e.crossText:find("^Take ") then nearest, best = e, d end
		end
		if nearest then goalZone = nearest.zone end
	end
	-- The best way without the Hearthstone, and with it: the stone only when it saves the minutes set (0.77.2).
	local cost, path, how, start, goal, hearthNode, speed, zoned = Search(c, x, y, z, tc, tx, ty, tz, target.title, false, nil, startZone, goalZone)
	local saves, usedHearth
	local hCost, hPath, hHow, hStart, hGoal, hNode, hSpeed = math.huge, nil, nil, nil, nil, nil, nil
	-- The second search only when the stone could be used (known, ready, not refused) and was not walked away from for
	-- this target (target.hearthDeclined, Navigation.lua's re-plan off a hearth leg).
	if Hearth() and not db.noHearth and not target.hearthDeclined and HearthReady() then
		hCost, hPath, hHow, hStart, hGoal, hNode, hSpeed = Search(c, x, y, z, tc, tx, ty, tz, target.title, true, nil, startZone, goalZone)
	end
	if hNode and hCost < math.huge and cost - hCost >= R.HearthThreshold() then
		local used = false
		for _, node in ipairs(hPath) do if node == hNode then used = true end end
		if used then
			usedHearth = true
			saves = cost < math.huge and (cost - hCost) or nil
			cost, path, how, start, goal, hearthNode, speed = hCost, hPath, hHow, hStart, hGoal, hNode, hSpeed
		end
	end
	R.lastCost, R.lastStraight = cost, math.huge
	-- No way at all. Between two zones that is said (the fifth answer: Navigation.lua shows "No known way in"), never
	-- a silent straight line through a mountain (0.80.3).
	if cost == math.huge then return nil, false, nil, zoned end

	-- Plain walking is the straight arrow; a plan only when something else is faster by two minutes (or walking
	-- is not possible at all: another region, or another zone on the zone graph). Never from inside an instance.
	local walkable = not instance and start.c == goal.c and start.region == goal.region and not (zoned and start.zone and goal.zone)
	local straight = walkable and Distance(start, goal) / speed or math.huge
	R.lastStraight = straight
	if straight < math.huge and cost > straight - PLAN_SAVES then return end
	-- Across an open border (the two zones meet at a road, not only at a tunnel, pass, ramp, lift or gate: R.OpenBorder),
	-- a plan that takes more than twice the straight walk is a detour round a border you can simply cross: the arrow
	-- points straight (2026-11-15). A walled border (Searing Gorge, Un'Goro's crater) keeps its way through the exits.
	if not walkable and not instance and zoned and start.zone and goal.zone and start.zone ~= goal.zone and start.c == goal.c
		and start.region == goal.region and R.OpenBorder(start.zone, goal.zone) then
		local direct = Distance(start, goal) / speed
		if cost > 2 * direct then R.lastStraight = direct return end
	end

	-- The path, start to goal, turned into legs. A crossing (exit to its other end) is a leg of its own only when it is
	-- long - a tunnel, a pass, Blackrock Mountain; over a road border the arrow goes on to the next point.
	local legs = {}
	-- An elevator ride comes right after the crossing that ends at path[i] (the walk to the lift's door at most between).
	local function RideAhead(i)
		local j = i + 1
		if path[j] and how[path[j].index] == "walk" and path[j].kind == "elevator" then j = j + 1 end
		return path[j] ~= nil and how[path[j].index] == "ride" and path[j - 1].kind == "elevator"
	end
	local carry -- where a dropped walk began: the next walk starts there
	for i = 2, #path do
		local from, to, kind = path[i - 1], path[i], how[path[i].index]
		local last = legs[#legs]
		if kind == "cross" then
			-- A lift is a step of its own however short (2026-11-15: "To Thousand Needles (the Great Lift)" was followed by
			-- the walk on below, and the ride down was never said).
			local text = from.crossText or CrossText(from.way or "the way in")
			local rodeUp = last and last.kind == "ride" and last.from.kind == "elevator"
			-- The ride itself comes next: the lift is said once, by its door and its ride (report 20261207-061714, up in
			-- the Ruins of Lordaeron: "...", "Take the elevators up
			-- to the Ruins of Lordaeron", "Undercity elevator", "Elevator down"). The walk to the exit is then the walk to
			-- the lift's door.
			local rideNext = RideAhead(i)
			if Distance(from, to) >= CROSS_LEG or (text:find("^Take ") and not rodeUp and not rideNext) then
				legs[#legs + 1] = { kind = "walk", from = from, to = to, cross = true, text = text }
			elseif rideNext and last and last.kind == "walk" and last.to == from and not last.cross then
				legs[#legs] = nil
				carry = last.from
			end
		elseif kind == "walk" and to ~= goal and Distance(from, to) < TINY_WALK and not carry then
			-- A step of a few yards is no step (2026-11-15: off the Undercity's elevator the plan said "To Tirisfal
			-- Glades (the elevators up to the Ruins of Lordaeron)", the zone exit standing a yard from the lift's door).
		elseif kind == "walk" then
			from, carry = carry or from, nil
			legs[#legs + 1] = { kind = "walk", from = from, to = to,
				text = to == goal and (target.title or "your target") or (to.kind == "flight" and ("Flight master: " .. (to.label or "")) or (to.label or "")) }
		elseif kind == "ride" and to.kind == "flight" and last and last.kind == "ride" and last.to == from and from.kind == "flight" then
			-- Flown on without landing: one pick on the flight map (the taxi takes the stops by itself).
			last.to, last.text = to, "Fly to " .. (to.label or "?")
		elseif kind == "ride" then
			local what = to.kind == "flight" and ("Fly to " .. (to.label or "?")) or (from.kind == "zeppelin" and ("Zeppelin to " .. (to.place or "?")))
				or (from.kind == "boat" and (((from.link and from.link.name) or "Boat") .. " to " .. (to.place or "?")))
				or (from.kind == "transporter" and ((from.link and from.link.name or "Transporter") .. " to " .. (to.place or "?")))
				or ("Elevator " .. ((to.z or 0) > (from.z or 0) and "up" or "down"))
			legs[#legs + 1] = { kind = "ride", from = from, to = to, text = what }
		elseif kind == "hearth" then
			legs[#legs + 1] = { kind = "hearth", from = from, to = to, text = "Use your Hearthstone (" .. (to.label or "inn") .. ")", saves = saves }
		end
	end
	for i, leg in ipairs(legs) do
		if leg.kind == "ride" and leg.to.kind == "flight" and leg.from.kind == "flight" then FlightLeg(leg) end
		-- The walk to a ride's start says where, not the ride again (2026-11-15: "Skyborne Portal to Dalaran" twice in a
		-- row - the portal's own name is its label): "Skyborne Portal (Stormwind)".
		-- An elevator's door by the lift's name: "Undercity elevator", then "Elevator up" (not "elevator (city)").
		local nextLeg = legs[i + 1]
		if leg.kind == "walk" and nextLeg and nextLeg.kind == "ride" and leg.to.link and nextLeg.from == leg.to then
			if nextLeg.text == leg.text then
				leg.text = (leg.to.link.name or leg.text) .. (leg.to.place and (" (" .. leg.to.place .. ")") or "")
			elseif leg.to.kind == "elevator" and leg.to.link.name then
				leg.text = leg.to.link.name
			end
		end
	end
	-- Out of the instance first (not when the Hearthstone takes you out).
	if instance and not (legs[1] and legs[1].kind == "hearth") then
		local inside = { c = instanceID or -1, x = 0, y = 0, region = "instance", kind = "start" }
		table.insert(legs, 1, { kind = "walk", leave = true, from = inside, to = start, text = "Leave " .. (instance.name or "the instance") })
	end
	-- Each leg knows what comes after it, for the line under the arrow.
	for i, leg in ipairs(legs) do leg.after = legs[i + 1] and legs[i + 1].text or nil end
	-- legs, whether the stone is used, the seconds it saves against the best way without it (nil without it).
	return legs, usedHearth == true, saves
end

-- How many flight paths this character has (Modules/Guide/LibraryBooks.lua keeps travel times until it changes).
function R.FlightCount()
	if not db then return 0 end
	local count = 0
	for _ in pairs(Mine("flights")) do count = count + 1 end
	return count
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local hearthPending = false
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, unit, _, spellID)
	if event == "TAXIMAP_OPENED" then
		RecordFlights()
	elseif event == "HEARTHSTONE_BOUND" then
		RecordHearth()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if unit == "player" and Plain(spellID, "number") == HEARTH_SPELL then hearthPending = true end
	elseif event == "PLAYER_ENTERING_WORLD" and hearthPending then
		hearthPending = false
		C_Timer.After(3, Guard(RecordHearth))
	end
end))

local function Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	if db.enabled then
		for _, event in ipairs({ "TAXIMAP_OPENED", "HEARTHSTONE_BOUND", "PLAYER_ENTERING_WORLD" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		if C_EventUtils.IsEventValid("UNIT_SPELLCAST_SUCCEEDED") then events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player") end
	end
	-- The route line follows the arrow and this planner (RouteLine.lua Where, 0.89.3): drawn again or taken away.
	if ns.RouteLine and ns.RouteLine.Refresh then ns.RouteLine.Refresh() end
end

local function Summary()
	local flights, count = Mine("flights"), 0
	for _ in pairs(flights) do count = count + 1 end
	local hearth = Hearth()
	return ("%d flight path%s known  ·  Hearthstone: %s"):format(count, count == 1 and "" or "s", hearth and hearth.name or "not recorded yet")
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Route",
	defaults = { enabled = true, noHearth = false, flights = {}, hearth = {} },
	neutral = { enabled = false }, -- 0.88.8: the setup's Off is every feature off
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.88.8: a fresh install's (the setup's Off) switch went from on to off. A difference from it written before (a profile
-- string, a package, the preset's Quality of life) that leaves the switch out still means on.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)

-- Test mode (menu v3, plan 2026-10-19 Task 12): a stand-in trip to your faction's capital - the arrow pointed at its
-- flight master (Data/Transport.lua FlightMasters: Orgrimmar's Doras or Ironforge's Gryth Thurden), so this planner
-- draws the real way there: walking, your flights, a boat or a zeppelin, the Hearthstone where it saves the minutes set.
-- The player's own target comes back after it (Navigation.lua Nav.TestTarget). Nothing is written: the plan only reads
-- (Mine). Shown: the arrow up and pointing at it.
local ROUTE_TEST = "Route test target"
local CAPITAL = { Horde = "Orgrimmar", Alliance = "Ironforge" }
ns.modules[MODULE_ID].test = (function()
	local on = false
	return {
		Start = function()
			on = true
			local faction = UnitFactionGroup("player")
			local city = CAPITAL[Plain(faction, "string") or ""] or "Orgrimmar"
			for _, fm in ipairs(ns.Data.FlightMasters or {}) do
				if fm.place == city then
					ns.Nav.TestTarget({ c = fm.c, wx = fm.x, wy = fm.y, wz = fm.z, title = ROUTE_TEST,
						note = ("%s, the flight master of %s (Test mode)"):format(fm.name, city) })
					return
				end
			end
		end,
		Stop = function()
			on = false
			ns.Nav.EndTestTarget(ROUTE_TEST)
		end,
		Shown = function()
			local arrow = on and ns.NavKit.Arrow()
			local target = ns.Nav.GetTarget()
			return (arrow and arrow:IsShown() and target ~= nil and target.title == ROUTE_TEST) and true or false
		end,
	}
end)()

-- The route line's rows keep their values in Map and arrow's settings and need its arrow on.
local NAV = "navigation"
local function NavSettings() return ns.GetDB(NAV) or {} end
local function ArrowOn() return NavSettings().arrow and true or false end
local function LineOn() local nav = NavSettings() return nav.arrow and nav.routeLine ~= "off" end
local function LightOn() local nav = NavSettings() return nav.arrow and (nav.routeLine == "map" or nav.routeLine == "both") end

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Route", options = {
			{ key = "enabled", label = "Fastest way, step by step", type = "check",
				tip = "The arrow plans over your flight paths (learned when you open a flight master), zeppelins, elevators and your Hearthstone, and shows one leg at a time. Off: it points straight." },
		} },
		-- The route line (RouteLine.lua, docs/mockups/route-line.html): the whole look in one section, here since 0.91.16
		-- (the user: "..."); the values stay in Map and arrow's settings (option.module). It
		-- draws with the arrow and this planner on (RouteLine.lua Where). Colour is also the guided pin's ring, which shows
		-- with the line off and the planner off, so it asks only for the arrow.
		{ title = "Route line", search = "route line path solid arc flight thickness size opacity alpha visible bigger colour color gold white cyan moving light ring tracked guided minimap world map", rows = {
			{ "routeLine" }, { "routeThickness" }, { "routeSize", "routeOpacity" }, { "routeColor" }, { "routeLight" },
		}, options = {
			{ key = "routeLine", label = "Route line", type = "choice", module = NAV, dependsOn = "enabled", enabledIf = ArrowOn,
				tip = "A line from you to the arrow's target, along the way the arrow plans: walking, flights, boats.",
				choices = { { value = "off", label = "Off" }, { value = "map", label = "World map" }, { value = "minimap", label = "Minimap" }, { value = "both", label = "Both" } } },
			{ key = "routeThickness", label = "Thickness", type = "choice", module = NAV, dependsOn = "enabled", enabledIf = LineOn,
				choices = { { value = "thin", label = "Thin" }, { value = "normal", label = "Normal" }, { value = "thick", label = "Thick" } } },
			{ key = "routeSize", label = "Size", type = "slider", min = 50, max = 250, step = 10, unit = "%", module = NAV, dependsOn = "enabled", enabledIf = LineOn,
				tip = "The whole line thicker or thinner, on the world map and the minimap. 100 is the thickness's own size." },
			{ key = "routeOpacity", label = "Opacity", type = "slider", min = 20, max = 100, step = 5, unit = "%", module = NAV, dependsOn = "enabled", enabledIf = LineOn,
				tip = "How solid the line is. 100 is fully solid; the moving light still brightens the part it passes." },
			{ key = "routeColor", label = "Color", type = "choice", module = NAV, enabledIf = ArrowOn, note = "Also the ring and flight map",
				tip = "The line's color, the ring round the pin the arrow points at, and the glow on the flight master's map.",
				choices = { { value = "gold", label = "Gold" }, { value = "white", label = "White" }, { value = "cyan", label = "Cyan" } } },
			{ key = "routeLight", label = "Moving light", type = "check", module = NAV, dependsOn = "enabled", enabledIf = LightOn, note = "Not in combat",
				tip = "A soft light runs slowly along the line toward the target every few seconds while the world map is open. Never in combat or with Reduce motion." },
		} },
		{ title = "Hearthstone", rows = {
			{ "noHearth", "Where it goes" },
		}, options = {
			{ key = "noHearth", label = "Never suggest it", type = "check", dependsOn = "enabled" },
			{ label = "Where it goes", type = "button", text = "Record",
				note = function() local hearth = db and Hearth() return hearth and hearth.name or "not recorded yet" end,
				tip = function() return "Learned when you bind or use it. Standing at your innkeeper, this records it now.  " .. Summary() end,
				onClick = Guard(function() RecordHearth() ns.Print("route: Hearthstone recorded at " .. (Hearth() and Hearth().name or "?") .. ".") end) },
		} },
	},
}
