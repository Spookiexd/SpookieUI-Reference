-- Guide > Map and arrow: an arrow of our own that points at a place, and plain pins of our own on the world map.
-- Everything in the Guide group (dungeon quests, best-in-slot sources, pets to tame) sends places here.
--
-- Why not Blizzard's waypoint: setting a user waypoint or super-tracking from addon code taints the world map on
-- this engine (docs/research/03, section 5). So nothing of Blizzard's is touched: the arrow is a frame of ours, and
-- the pins are plain frames parented to the map's canvas - no data provider, no pin pool, no hooks. A small
-- OnUpdate runs only while the arrow has a target, another only while the world map is open.
--
-- Measured live on this client (rulebook section 13): C_Map.GetPlayerMapPosition gives full precision outdoors and
-- nothing inside instances; C_Map.GetWorldPosFromMapPos works; C_TaxiMap.GetTaxiNodesForMap(uiMapID) works anywhere
-- without a flight master and returns the whole continent (filter on 0..1, on faction, and on "zzOLD" names).
-- Both ends of the arrow go through GetWorldPosFromMapPos, so the two points are in the same coordinate system
-- whatever its axes are called: world x grows to the north, world y to the west.

local _, ns = ...

local Style = ns.Style
local Nav = {}
ns.Nav = Nav

local issecretvalue = issecretvalue or function() return false end

local MODULE_ID = "navigation"
local ARRIVE_YARDS = 8
local db
local target -- a place, see Nav.SetTarget
local route -- { legs, index, riding }, when the Route module planned the way to the target (see Modules/Guide/Route.lua)
-- 0.80.3: the target lies in another zone and the Route module knows no way there (no zone exit leads in, or only a
-- locked gate): the arrow still points, but says so instead of sending you straight at a mountain wall.
local noWay = false
local NO_WAY_TEXT = "No known way in  \194\183  see the map"
-- Detours (0.77.2, the restock row's vendor): a stack of { saved = the target before, place, opts, arrived }. A detour
-- points the arrow somewhere for a moment; Nav.EndDetour puts the target before it back (re-planned from where you
-- are). Anything else that sets a target, stops or clears the arrow drops the whole stack.
local detours = {}
local keepDetours = false -- set while the detour code itself sets or clears the target
-- A held detour (arrived, the errand under way) watches once a second: HOLD_LEAVE yards from its place or HOLD_TIMEOUT
-- seconds end it (review 0.77.3: it waited for a window that might never close).
local HOLD_LEAVE, HOLD_TIMEOUT = 40, 300
local function StopHold(top) if top and top.ticker then top.ticker:Cancel() top.ticker = nil end end
local function DropDetours()
	for _, top in ipairs(detours) do StopHold(top) end
	wipe(detours)
end

local Guard = ns.Guard("navigation")

-- 2026-10-19: the world map's pins, button and overlay (NavigationMap.lua) and the flight bar (NavigationFlight.lua)
-- live in files of their own, loaded right after this one (this chunk was at Lua's 200 locals). They reach this
-- file's state through ns.NavKit: the settings, the target, the route and the arrow change while playing, so they are
-- read through these every time, never kept.
local Kit = {}
ns.NavKit = Kit
function Kit.DB() return db end
function Kit.Target() return target end
function Kit.Route() return route end

--------------------------------------------------------------------------------
-- Positions
--------------------------------------------------------------------------------

-- One input vector, filled per call: the arrow asks ten times a second (Naowh study 2026-10-06, finding 3).
local scratchVector
local function WorldPosition(mapID, x, y)
	scratchVector = scratchVector or CreateVector2D(0, 0)
	scratchVector.x, scratchVector.y = x, y
	local continent, position = C_Map.GetWorldPosFromMapPos(mapID, scratchVector)
	if continent and position then return continent, position.x, position.y end
end

-- Audit #8's helpers live in this block (written when the file was near Lua's limit of 200 locals in one chunk); PlayerWorldPosition
-- is its one way out.
local PlayerWorldPosition
do
	-- The map path: the player's point on the zone map, turned into a world point. Two new vectors per read
	-- (GetPlayerMapPosition's answer and GetWorldPosFromMapPos's).
	local function MapPathPosition(mapID)
		local position = C_Map.GetPlayerMapPosition(mapID, "player")
		if not position then return end
		local x, y = position:GetXY()
		if x == 0 and y == 0 then return end -- what instances report
		return WorldPosition(mapID, x, y)
	end

	-- UnitPosition's world point: instance id (the continent outdoors), north, west - no vectors at all. Its first two
	-- values are world y, x (rulebook section 13): the first is the axis GetWorldPosFromMapPos calls x (north). nil plus
	-- why ("nil", "secret") when any value is missing, secret or not a number; every value is checked with issecretvalue
	-- before it is compared (rulebook section 6).
	local function UnitWorldPosition()
		if not UnitPosition then return nil, "nil" end
		local ok, north, west, _, instance = pcall(UnitPosition, "player")
		if not ok then return nil, "error" end
		if issecretvalue(north) or issecretvalue(west) or issecretvalue(instance) then return nil, "secret" end
		if type(north) ~= "number" or type(west) ~= "number" or type(instance) ~= "number" then return nil, "nil" end
		return instance, north, west
	end

	-- Audit #8: the arrow, every minimap layer, Route, MinimapTick, Rares, the route line, the books and the dungeon guide
	-- each ask for the player's position, ten times a second or more, and each answer made two new vectors.
	-- 1. A per-frame memo: calls within one GetTime() (and on one map) get the same answer.
	-- 2. A UnitPosition fast path, proved per zone: the first FAST_CHECKS reads in a zone (by GetBestMapForUnit, in
	--    different frames) take both paths; when UnitPosition's instance is the map path's continent and both coordinates
	--    agree within FAST_YARDS every time, the zone turns "fast" and later reads there use UnitPosition alone. A nil,
	--    secret or disagreeing value turns the zone "slow" (the map path) for the session. /spookie probe position shows
	--    the verdicts. Confirmed in game 2026-10-13 (0.90.4): Orgrimmar, Durotar, Kalimdor, Tirisfal Glades and the Eastern
	--    Kingdoms all fast, the two paths 0.02-0.05 yd apart (rulebook). Nav.FAST_POSITION = false still turns it off.
	Nav.FAST_POSITION = true
	local FAST_YARDS, FAST_CHECKS = 0.5, 3
	local zonePaths = {} -- [uiMapID] = { state = "checking" | "fast" | "slow", checks, maxDiff, swapDiff, instance, continent, why }
	local lastAt, lastMap, lastC, lastX, lastY

	-- One read of the player's world point on mapID, by the zone's verdict.
	local function ReadPosition(mapID)
		local zone = zonePaths[mapID]
		if not zone and Nav.FAST_POSITION then
			zone = { state = "checking", checks = 0, maxDiff = 0 }
			zonePaths[mapID] = zone
		end
		if not Nav.FAST_POSITION or (zone and zone.state == "slow") then return MapPathPosition(mapID) end
		if zone.state == "fast" then
			local instance, north, west = UnitWorldPosition()
			if instance and instance == zone.instance then return instance, north, west end
			zone.state, zone.why = "slow", instance and ("instance %d, was %d"):format(instance, zone.instance) or ("UnitPosition " .. tostring(north))
			return MapPathPosition(mapID)
		end
		-- Checking: both paths; the map path's answer is the one returned.
		local c, north, west = MapPathPosition(mapID)
		if not c then
			-- No map point (an instance, or a map not loaded yet): proves nothing unless UnitPosition gives nothing either.
			local instance, why = UnitWorldPosition()
			if not instance then zone.state, zone.why = "slow", "UnitPosition " .. tostring(why) end
			return
		end
		local instance, uNorth, uWest = UnitWorldPosition()
		if not instance then
			zone.state, zone.why = "slow", "UnitPosition " .. tostring(uNorth)
			return c, north, west
		end
		zone.instance, zone.continent = instance, c
		if instance ~= c then
			zone.state, zone.why = "slow", ("instance %d, continent %d"):format(instance, c)
			return c, north, west
		end
		local diff = math.max(math.abs(uNorth - north), math.abs(uWest - west))
		local swapped = math.max(math.abs(uNorth - west), math.abs(uWest - north))
		zone.maxDiff = math.max(zone.maxDiff, diff)
		zone.swapDiff = math.min(zone.swapDiff or swapped, swapped)
		if diff > FAST_YARDS then
			zone.state, zone.why = "slow", ("disagrees by %.2f yd"):format(diff)
		else
			zone.checks = zone.checks + 1
			if zone.checks >= FAST_CHECKS then zone.state = "fast" end
		end
		return c, north, west
	end

	PlayerWorldPosition = function()
		local now = GetTime()
		local mapID = C_Map.GetBestMapForUnit("player")
		if now == lastAt and mapID == lastMap then return lastC, lastX, lastY end
		local c, x, y
		if mapID then c, x, y = ReadPosition(mapID) end
		lastAt, lastMap, lastC, lastX, lastY = now, mapID, c, x, y
		return c, x, y
	end

	-- Forget the memo and every zone's verdict (the probe's "reset"; the harness between stubs).
	function Nav.ForgetPosition()
		wipe(zonePaths)
		lastAt, lastMap, lastC, lastX, lastY = nil, nil, nil, nil, nil
	end

	-- For /spookie probe position and docs/harness/navposition.lua: the verdict per zone tried (read only).
	function Nav.PositionZones() return zonePaths end

	local function MapName(mapID)
		local info = mapID and C_Map.GetMapInfo(mapID)
		return info and info.name or "?"
	end

	-- /spookie probe position [reset]: both paths read now on the current map, then the verdict per zone tried this
	-- session (fast or slow, the largest disagreement, the instance id). "reset" forgets the verdicts first.
	local function PositionProbe(rest)
		if rest and rest:lower():match("^reset") then Nav.ForgetPosition() ns.Print("position: verdicts forgotten.") end
		ns.Print(("position: fast path %s (Nav.FAST_POSITION), %.1f yd, %d agreeing reads per zone"):format(Nav.FAST_POSITION and "on" or "off", FAST_YARDS, FAST_CHECKS))
		local mapID = C_Map.GetBestMapForUnit("player")
		local c, north, west
		if mapID then c, north, west = MapPathPosition(mapID) end
		local instance, uNorth, uWest = UnitWorldPosition()
		local mapText = c and ("continent %d, %.2f, %.2f"):format(c, north, west) or "none"
		local unitText = instance and ("instance %d, %.2f, %.2f"):format(instance, uNorth, uWest) or ("none (" .. tostring(uNorth) .. ")")
		ns.Print(("  now: map %s (%s) | map path %s | UnitPosition %s"):format(tostring(mapID), MapName(mapID), mapText, unitText))
		if c and instance then
			ns.Print(("  now: disagreement %.2f yd (axes swapped: %.2f yd)"):format(math.max(math.abs(uNorth - north), math.abs(uWest - west)),
				math.max(math.abs(uNorth - west), math.abs(uWest - north))))
		end
		local any = false
		for id, zone in pairs(zonePaths) do
			any = true
			ns.Print(("  zone %d (%s): %s | max disagreement %.2f yd (swapped %s) | instance %s, continent %s | %d checks%s"):format(id, MapName(id),
				zone.state, zone.maxDiff, zone.swapDiff and ("%.2f"):format(zone.swapDiff) or "-", tostring(zone.instance), tostring(zone.continent),
				zone.checks, zone.why and (" | " .. zone.why) or ""))
		end
		if not any then ns.Print("  no zone tried yet (the arrow, a minimap layer or the route reads the position).") end
	end
	ns.Slash.Probe("position", PositionProbe, "the player position paths per zone: UnitPosition fast or map slow [reset]")
end

-- A place is either a map point { mapID, x, y } or a world point { c = continent, wx = north, wy = west }, which is
-- what the generated data files hold (database positions, converted by the game itself, never by a table of ours).
local function PlaceWorldPosition(place)
	if place.wx then return place.c, place.wx, place.wy, place.wz end
	return WorldPosition(place.mapID, place.x, place.y)
end
Kit.PlaceWorldPosition = PlaceWorldPosition
Nav.PlayerWorldPosition, Nav.PlaceWorldPosition = PlayerWorldPosition, PlaceWorldPosition

-- The continent a map lies on, read once per map (the middle of the map through GetWorldPosFromMapPos). A lookup
-- that gives nothing is not kept: asked again next time (a map the client has not loaded yet answers nil once).
local mapContinent = {}
local function MapContinent(mapID)
	local known = mapContinent[mapID]
	if known then return known end
	local ok, continent = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.5, 0.5))
	if ok and continent then mapContinent[mapID] = continent end
	return ok and continent or nil
end
Nav.MapContinent = MapContinent

-- Where a place is in words: "Silverpine Forest 43.4, 41.1" - the zone under it on its continent map
-- (C_Map.GetMapInfoAtPosition) and its coordinates on that zone's map; nil when it cannot be placed. Read only.
local CONTINENT_MAP = { [0] = 1415, [1] = 1414 } -- Eastern Kingdoms, Kalimdor
-- The continent's own lookup found no zone under a point (2026-10-06: Dorn Plainstalker in Thousand Needles read
-- "No map for this place" in the Dungeon quests tab): each zone of the continent in turn, the point on its map, and
-- the zone's own GetMapInfoAtPosition confirming the point is inside it (a zone map's rectangle reaches past its
-- borders). mapID, x, y or nil; answers kept per rounded point.
local zoneByPoint = {}
function Nav.ZoneByChildren(place, continent)
	local id = ("%d:%d:%d"):format(place.c or -1, math.floor((place.wx or 0) / 20), math.floor((place.wy or 0) / 20))
	local known = zoneByPoint[id]
	if known ~= nil then
		if not known then return nil end
		return known, Nav.PlaceOnMap(place, known)
	end
	local children = C_Map.GetMapChildrenInfo and Enum and Enum.UIMapType and C_Map.GetMapChildrenInfo(continent, Enum.UIMapType.Zone)
	-- No zone confirming the point (2026-10-08: Dorn Plainstalker on his mesa in Thousand Needles still drew a black
	-- map: no zone answered for that spot): the zone whose map holds the point nearest its middle, as the data
	-- generators place a point (data-sources/zone-rects.js zoneOf).
	local best, bestX, bestY, bestScore
	for _, child in ipairs(type(children) == "table" and children or {}) do
		local x, y = Nav.PlaceOnMap(place, child.mapID)
		if x then
			local at = C_Map.GetMapInfoAtPosition and C_Map.GetMapInfoAtPosition(child.mapID, x, y)
			-- Inside: the zone answers with itself or one of its own subzones (a parent of the answer is this zone).
			if at and (at.mapID == child.mapID or at.parentMapID == child.mapID) then
				zoneByPoint[id] = child.mapID
				return child.mapID, x, y
			end
			local score = math.max(math.abs(x - 0.5), math.abs(y - 0.5))
			if not bestScore or score < bestScore then best, bestX, bestY, bestScore = child.mapID, x, y, score end
		end
	end
	zoneByPoint[id] = best or false
	return best, bestX, bestY
end

-- Both lookups forgotten (docs/harness/fixes0801.lua puts the client's real zone maps in and checks every Path stop).
function Nav.ForgetZones()
	wipe(zoneByPoint)
	wipe(mapContinent)
end

-- Ground the continent map gives to the neighbouring zone: { continent, north, west, yards, the zone it is }.
--   The shelf outside Razorfen Downs is the Barrens (the player on it reads The Barrens 48.6, 93.8), but the map answers
--   Thousand Needles, the ground far below it. Report 20261223-041128: Myriam Moonsinger, some 80 yards from the player,
--   was routed down the Great Lift. The circle holds the dungeon's door and her, and ends before the cliff.
local GROUND = { { 1, -4722, -2440, 145, 1413 } }
function Nav.GroundZone(c, north, west)
	for _, g in ipairs(GROUND) do
		if g[1] == c and (north - g[2]) ^ 2 + (west - g[3]) ^ 2 <= g[4] * g[4] then return g[5] end
	end
	return nil
end

-- The zone map a place lies on and where on it: mapID, x, y (0..1), the zone's name; nil when it cannot be placed.
function Nav.PlaceZone(place)
	if not place then return nil end
	local mapID, x, y = place.mapID, place.x, place.y
	if not mapID and place.wx then
		mapID = Nav.GroundZone(place.c, place.wx, place.wy)
		if mapID then x, y = Nav.PlaceOnMap(place, mapID) end
		if not x then mapID = nil end
	end
	if not mapID and place.wx and CONTINENT_MAP[place.c] then
		local continent = CONTINENT_MAP[place.c]
		local cx, cy = Nav.PlaceOnMap(place, continent)
		local info = cx and C_Map.GetMapInfoAtPosition and C_Map.GetMapInfoAtPosition(continent, cx, cy)
		if info and info.mapID and info.mapID ~= continent then
			mapID = info.mapID
			x, y = Nav.PlaceOnMap(place, mapID)
		end
		-- No zone under the point, or one the point cannot be placed on: the continent's zones one by one.
		if cx and not (mapID and x) then
			local zone, zx, zy = Nav.ZoneByChildren(place, continent)
			if zone then mapID, x, y = zone, zx, zy end
		end
	end
	local info = mapID and C_Map.GetMapInfo(mapID)
	if not (info and info.name) then return nil end
	return mapID, x, y, info.name
end

function Nav.PlaceText(place)
	local mapID, x, y, name = Nav.PlaceZone(place)
	if not mapID then return nil end
	if not (x and y) then return name end
	return ("%s %.1f, %.1f"):format(name, x * 100, y * 100)
end

-- Where a place falls on a given map: x, y in 0..1, or nil when it is not on that map. The continent is checked
-- here because GetMapPosFromWorldPos ignores it (seen live 2026-09-22: Kalimdor mailboxes all over Tirisfal).
-- One input vector, filled per call (audit #8), as WorldPosition does; its own, so the two never share one.
do
	local placeVector
	function Nav.PlaceOnMap(place, mapID)
		if place.mapID == mapID then return place.x, place.y end
		if not place.wx or not C_Map.GetMapPosFromWorldPos then return end
		if place.c ~= MapContinent(mapID) then return end
		placeVector = placeVector or CreateVector2D(0, 0)
		placeVector.x, placeVector.y = place.wx, place.wy
		local ok, _, position = pcall(C_Map.GetMapPosFromWorldPos, place.c, placeVector, mapID)
		if not ok or not position then return end
		local x, y = position:GetXY()
		if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
	end
end

-- The player's height, when the client gives it as a plain number (UnitPosition's third value).
-- The player's height, or nil: Forever's UnitPosition answers 0 for it everywhere (rulebook), which is no height.
local function PlayerHeight()
	if not UnitPosition then return end
	local ok, _, _, z = pcall(UnitPosition, "player")
	if ok and type(z) == "number" and not issecretvalue(z) and z ~= 0 then return z end
end

-- Without a height of the player's own, "above you" / "below you" comes from the levels of the two regions
-- (Data/Transport.lua Regions): the Undercity is under the world, Thunder Bluff's mesas above it. Before 0.90.7 the
-- place's height was compared with UnitPosition's 0: every point in the Undercity (about -41) read "below you", even
-- on the same floor (the user, 2026-10-13: "...").
Nav.REGION_LEVEL = { uc = -1, tb = 1 }
-- Inside a region's box on the map, whatever the height.
function Nav.InRegionBox(c, x, y)
	for _, region in ipairs(ns.Data.Regions or {}) do
		if region.c == c and x >= region.x1 and x <= region.x2 and y >= region.y1 and y <= region.y2 then return true end
	end
	return false
end

-- Distance in yards, bearing (radians, counter-clockwise from north) and, for a place on another level than the
-- player, how far above (+) or below (-) the player it is (nil on the same level or when unknown).
function Nav.Measure(place, x, y)
	if type(place) ~= "table" then place = { mapID = place, x = x, y = y } end
	local continent, north, west = PlayerWorldPosition()
	local targetContinent, targetNorth, targetWest = PlaceWorldPosition(place)
	if not continent or not targetContinent then return nil, "no position" end
	if continent ~= targetContinent then return nil, "other continent" end
	local dNorth, dWest = targetNorth - north, targetWest - west
	local dz
	local R = ns.Route
	local tz = place.wz or (R and R.PlaceHeight and R.PlaceHeight(place))
	local mine = PlayerHeight()
	if tz and mine then
		dz = tz - mine
	elseif R and R.RegionOf and R.PlayerPosition and (Nav.InRegionBox(continent, north, west) or Nav.InRegionBox(targetContinent, targetNorth, targetWest)) then
		-- (only near the Undercity or Thunder Bluff: elsewhere both are on the world's level and nothing is read)
		local _, _, _, z = R.PlayerPosition()
		local level = Nav.REGION_LEVEL
		local diff = (level[R.RegionOf(targetContinent, targetNorth, targetWest, tz)] or 0) - (level[R.RegionOf(continent, north, west, z)] or 0)
		if diff ~= 0 then dz = diff * 50 end
	end
	return math.sqrt(dNorth * dNorth + dWest * dWest), math.atan2(dWest, dNorth), dz
end

--------------------------------------------------------------------------------
-- Arrow
--------------------------------------------------------------------------------

local arrow
function Kit.Arrow() return arrow end

local TWO_PI = 2 * math.pi

-- One place per route node, made once (the arrow asks for it ten times a second).
local nodePlaces = setmetatable({}, { __mode = "k" })
local function NodePlace(node)
	local place = nodePlaces[node]
	if not place then
		place = { c = node.c, wx = node.x, wy = node.y, wz = node.z, title = node.label }
		nodePlaces[node] = place
	end
	return place
end
Kit.NodePlace = NodePlace

-- The place the arrow points at right now: the target, or the current leg's next point.
local function CurrentPoint()
	if not route then return target end
	local leg = route.legs[route.index]
	if not leg then return target end
	if leg.kind == "walk" then return leg.to == route.goal and target or NodePlace(leg.to) end
	if leg.kind == "ride" then return NodePlace(route.riding and leg.to or leg.from) end
	return NodePlace(leg.to) -- hearth: where it lands
end
-- The target itself only on its last leg (or with no route): Modules/Guide/Rares.lua offers an NPC's target button
-- only then, not while a route still leads to a flight master or a zeppelin first.
Nav.CurrentPoint = CurrentPoint
-- The route's leg shown now and the one after it, nil without a route (Modules/Guide/TaxiHighlight.lua). Read only.
function Nav.CurrentLeg()
	if not route then return nil end
	return route.legs[route.index], route.legs[route.index + 1]
end
-- The whole plan (Modules/Guide/RouteLine.lua draws it): legs, the leg shown now and whether its ride is under way; nil
-- without a route (a straight arrow). Read only.
function Nav.RouteState()
	if not route then return nil end
	return route.legs, route.index, route.riding
end

-- Told whenever the route shown changes: a new target, the next leg, a skip ahead, a ride under way, the arrow cleared
-- (Modules/Guide/RouteLine.lua's minimap leg, LibraryBooks.lua's guided book on the minimap). Defined ahead of ShowLeg.
local routeListeners = {}
function Nav.OnRouteChange(fn) routeListeners[#routeListeners + 1] = fn end
local function RouteChanged()
	for _, fn in ipairs(routeListeners) do pcall(fn) end
end

local function ShowLeg()
	RouteChanged()
	if not route then
		-- a flight's own target has no title line: the flight bar names it (NavigationFlight.lua)
		arrow.title:SetText(target and not target.flight and target.title or "")
		arrow.step:SetText(target and noWay and NO_WAY_TEXT or "")
		return
	end
	local leg = route.legs[route.index]
	if not leg then return end
	local text = leg.text
	if leg.kind == "ride" and route.riding then text = leg.text:gsub("^Fly", "Flying"):gsub("^Zeppelin", "Riding the zeppelin"):gsub("^Elevator", "Riding the elevator") end
	arrow.title:SetText(text)
	local rest = #route.legs - route.index
	-- Short (2026-10-05: four lines under the arrow were too much): "1/6 · then Orgrimmar zeppelin tower".
	arrow.step:SetText(("%d/%d"):format(route.index, #route.legs) .. (leg.after and ("  ·  then " .. leg.after) or ""))
end

-- The arrow reached its target: done, unless the place names where to go on from there (place.next: a cave
-- dungeon's mouth hands over to the portal inside, Modules/Guide/Dungeons.lua).
local HoldDetour -- below: the arrow hidden while a detour's errand is done (a vendor's window)
local function Arrive()
	if not (target and target.hereSaid) then PlaySound(SOUNDKIT.MAP_PING or 3175, "Master") end -- (once a place: Nav.HereEnter)
	local top = detours[#detours]
	if top and target == top.place then
		ns.Print("arrived: " .. (target.title or "target"))
		if top.opts.hold then HoldDetour(top) else Nav.EndDetour() end
		return
	end
	local onward = target and target.next
	if onward then
		ns.Print("arrived: " .. (target.title or "target") .. (target.note and (" (" .. target.note .. ")") or "") .. ", on to: " .. (onward.note or onward.title or "the next point"))
		Nav.SetTarget(onward)
		return
	end
	-- 0.99.158: a place can say what arriving there means (place.arrived: a function giving the chat line, or nil for
	-- none; Modules/Guide/DungeonPickup.lua: "Nathanos Blightcaller: talk to them to pick up ..." once per stop). An error
	-- in it is reported (Guard: BugSack and one chat line) and the arrow still ends.
	if target and type(target.arrived) == "function" then
		local text = Guard(target.arrived)(target)
		if type(text) == "string" then ns.Print(text) end
	elseif Nav.HereEnter() then
		return -- (a quest's place: the arrow stays, pointing down at it)
	else
		ns.Print("arrived: " .. (target and target.title or "target"))
	end
	Nav.Clear()
end

local function NextLeg()
	route.index, route.riding = route.index + 1, false
	arrow.angle, arrow.measureClock, arrow.shownYards, arrow.legBest, arrow.offFor = nil, nil, nil, nil, nil
	if route.index > #route.legs then
		Arrive()
		return
	end
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856, "Master")
	ShowLeg()
end

-- The distance line, set only when it changed (a FontString lays its text out again on every SetText).
local function ShowDistance(self, text)
	if target and target.flight then text = "" end -- a flight's own target: the flight bar counts the time instead
	if self.shownText ~= text then
		self.shownText = text
		self.distance:SetText(text)
	end
end

-- Runs every 0.1 s while there is a target (from UpdateArrow): where the point is, the leg advancing as each point is
-- reached, and the text - how far and, when the place knows its height, whether it is above or below. The text is
-- built only when what it says changed. Returns false when the arrow has nothing to point with.
local MEASURE_EVERY = 0.1

-- Route progress (0.77.2, the user in game: standing at the Crossroads the arrow still said "...").
-- Once a second: a later leg's starting point (a flight master, a dock, the hearth's landing) within SKIP_YARDS moves
-- the route on to that leg; the hearth leg goes once you are HEARTH_LEFT yards from where it was planned (a new plan
-- from where you are) unless you stand at its landing; walking on OFF_SECONDS with the point OFF_YARDS farther than the
-- nearest you came to it plans again. A landing after a flight and a zone change plan again too (Nav.Replan, below), but
-- not on a flight, a boat or a zeppelin. A node is skipped to only in your region (the Undercity, Thunder Bluff's mesas:
-- Route.RegionOf) and, when both heights are known, at its height: elevator ends stand above each other (review 0.77.3:
-- the Thunder Bluff elevator's foot must not skip "Elevator up").
local SKIP_YARDS, HEARTH_LEFT, OFF_YARDS, OFF_SECONDS, REPLAN_GAP = 40, 60, 150, 20, 5
local lastReplan = -math.huge
function Nav.Replan()
	-- Any target the planner may route (0.80.3, review: a straight target set inside one zone never re-planned after you
	-- walked into the next zone, and the bee line came back).
	if not target or target.direct then return false end
	local now = GetTime()
	if now - lastReplan < REPLAN_GAP and now >= lastReplan then return false end -- a clock that went back (a test's) never blocks
	lastReplan = now
	keepDetours = true
	local ok = pcall(Nav.SetTarget, target)
	keepDetours = false
	return ok
end

local function NearNode(node, c, x, y, z, region)
	if not node or node.c ~= c or node.kind == "start" then return false end
	local dx, dy = node.x - x, node.y - y
	if dx * dx + dy * dy > SKIP_YARDS * SKIP_YARDS then return false end
	if node.region and region and node.region ~= region then return false end
	if node.kind == "elevator" then return z ~= nil and node.z ~= nil and math.abs(node.z - z) < 15 end
	if z ~= nil and node.z ~= nil and math.abs(node.z - z) >= 15 then return false end
	return true
end

local function WatchRoute(self, elapsed, distance)
	self.routeClock = (self.routeClock or 0) + elapsed
	if self.routeClock < 1 then return false end
	local clock = self.routeClock
	self.routeClock = 0
	local c, x, y, z
	if ns.Route and ns.Route.PlayerPosition then c, x, y, z = ns.Route.PlayerPosition() else c, x, y = PlayerWorldPosition() z = PlayerHeight() end
	if not c then return false end
	local region = ns.Route and ns.Route.RegionOf and ns.Route.RegionOf(c, x, y, z) or nil
	local leg = route.legs[route.index]
	for i = #route.legs, route.index + 1, -1 do
		if NearNode(route.legs[i].from, c, x, y, z, region) then
			route.index, route.riding = i, false
			self.angle, self.measureClock, self.shownYards, self.legBest, self.offFor = nil, nil, nil, nil, nil
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856, "Master")
			ShowLeg()
			return true
		end
	end
	-- Back out through a zone exit (2026-10-13, the user: the arrow on a point in Orgrimmar, running out of its gate, the
	-- plan from the gate reached "..." at once and then pointed through the city wall). On a walk leg after an
	-- exit, standing in another zone than the leg walks to and over SKIP_YARDS from both ends of the exit: that leg's
	-- exit again. Beyond both ends, so the skip ahead above never moves it on in the same breath.
	local before = route.legs[route.index - 1]
	local exit = before and before.to
	if leg and leg.kind == "walk" and not leg.cross and exit and exit.kind == "exit" and exit.c == c and leg.to and leg.to.zone
		and leg.from and leg.from.c == c then
		local zone = ns.Route and ns.Route.PlayerZone and ns.Route.PlayerZone()
		local ex, ey, fx, fy = exit.x - x, exit.y - y, leg.from.x - x, leg.from.y - y
		local far = SKIP_YARDS * SKIP_YARDS
		if zone and zone ~= leg.to.zone and ex * ex + ey * ey > far and fx * fx + fy * fy > far then
			route.index, route.riding = route.index - 1, false
			self.angle, self.measureClock, self.shownYards, self.legBest, self.offFor = nil, nil, nil, nil, nil
			ShowLeg()
			return true
		end
	end
	if leg and leg.kind == "hearth" and leg.from and leg.from.c == c then
		local dx, dy = leg.from.x - x, leg.from.y - y
		local landed = leg.to and leg.to.c == c and (leg.to.x - x) ^ 2 + (leg.to.y - y) ^ 2 <= 100 * 100
		-- Walked away instead: the stone is not offered again for this target (review 0.77.3).
		if not landed and dx * dx + dy * dy > HEARTH_LEFT * HEARTH_LEFT then target.hearthDeclined = true return Nav.Replan() end
	end
	-- Off the route: walking away from the point for a while (not while riding or waiting on the hearth).
	if leg and leg.kind == "walk" and distance then
		if not self.legBest or distance < self.legBest then self.legBest, self.offFor = distance, 0
		elseif distance > self.legBest + OFF_YARDS then
			self.offFor = (self.offFor or 0) + clock
			if self.offFor >= OFF_SECONDS then self.legBest, self.offFor = nil, nil return Nav.Replan() end
		end
	end
	return false
end

-- (Nav.LostSet: below, with the arrow's stepping aside; a field, this file is at Lua's 200 locals)
local function MeasureArrow(self, elapsed)
	local point = CurrentPoint()
	if not point then Nav.Clear() return false end
	local leg = route and route.legs[route.index]
	local distance, bearing, dz = Nav.Measure(point)
	if route and not (leg and leg.kind == "ride" and route.riding) and WatchRoute(self, elapsed, distance) then return false end
	if not distance then
		Nav.HereStop()
		self.bearing, self.shownYards = nil, nil
		self.texture:SetAlpha(0.25)
		if leg and leg.kind == "ride" and route.riding then
			ShowDistance(self, "on the way")
		elseif leg and leg.kind == "hearth" then
			ShowDistance(self, "")
		else
			ShowDistance(self, bearing == "other continent" and "on another continent" or "no position here")
			local inside = IsInInstance()
			Nav.LostSet(self, bearing ~= "other continent" and not issecretvalue(inside) and inside and true or false, elapsed)
		end
		return false
	end
	Nav.LostSet(self, false)
	-- At the place (Nav.HereEnter): the arrow points down at it until you are Nav.HERE_LEAVE yards away, then leads back.
	if self.here then
		if distance <= Nav.HERE_LEAVE then return false end
		Nav.HereStop()
		Nav.Replan()
		return false
	end
	if leg then
		if leg.kind == "walk" and distance <= ARRIVE_YARDS then NextLeg() return false end
		if leg.kind == "ride" and not route.riding and distance <= 15 then
			route.riding = true
			ShowLeg()
			return false
		end
		if leg.kind == "ride" and route.riding and distance <= 60 then NextLeg() return false end
		if leg.kind == "hearth" and distance <= 80 then NextLeg() return false end
	elseif distance <= ARRIVE_YARDS then
		Arrive()
		return false
	end
	local resting = leg and (leg.kind == "hearth" or (leg.kind == "ride" and route.riding)) and true or false
	self.bearing, self.resting = bearing, resting
	-- Time to get there, from how fast the distance is closing (sampled every half second, smoothed over the last
	-- few). Only while closing in: standing still or walking away shows nothing extra.
	self.etaClock = (self.etaClock or 0) + elapsed
	if self.etaClock >= 0.5 then
		if self.etaDistance and not resting then
			local rate = (self.etaDistance - distance) / self.etaClock -- yards per second towards the point
			self.etaRate = self.etaRate and (self.etaRate * 0.6 + rate * 0.4) or rate
		else
			self.etaRate = nil
		end
		self.etaDistance, self.etaClock = distance, 0
	end
	-- What the line says, as numbers; the string is built only when one of them changed.
	local far = distance >= 1000
	local shown = far and math.floor(distance / 100) or math.floor(distance)
	local height = (dz and math.abs(dz) >= 12 and not resting) and (dz > 0 and 1 or -1) or 0
	local seconds = -1
	-- Not on a flight path: the flight bar has the route's own time, and a taxi's closing rate says little.
	if self.etaRate and self.etaRate > 1 and not resting and not (UnitOnTaxi and UnitOnTaxi("player")) then
		local eta = distance / self.etaRate
		if eta < 3600 then seconds = math.floor(eta) end
	end
	local restKind = resting and leg.kind or nil
	if self.shownYards == shown and self.shownFar == far and self.shownHeight == height and self.shownSeconds == seconds
		and self.shownRest == restKind and self.shownText then
		return true
	end
	self.shownYards, self.shownFar, self.shownHeight, self.shownSeconds, self.shownRest = shown, far, height, seconds, restKind
	local text = far and ("%.1fk yd"):format(distance / 1000) or ("%d yd"):format(distance)
	if resting then text = leg.kind == "hearth" and "" or "on the way" end
	if height ~= 0 then text = text .. (height > 0 and "  ·  above you" or "  ·  below you") end
	if seconds >= 0 then text = text .. ("  ·  %d:%02d"):format(math.floor(seconds / 60), seconds % 60) end
	ShowDistance(self, text)
	return true
end

-- Runs every frame while there is a target: the arrow turns towards the bearing with a short ease instead of
-- snapping, the colour follows (green ahead, amber to the side, red behind). Position, distance and text are
-- measured at 10 Hz (MeasureArrow); per frame there is only the turn, with no table or string made.
-- RestedXP Guides' arrow (its global frame RXPG_ARROW, the name EXAMPLE ADDONS/NaowhForever's RXPThemes styles it
-- by) points at the quest you are on as well: two arrows, two ways (report 20261017-035917). While it shows, ours steps
-- aside whatever it points at - faded out in 200 ms, the mouse passing through - and comes back as it goes. Once only
-- a followed quest and the corpse stepped aside; the user, 2026-11-06: "..." (a flight master, a route leg, a place picked by hand: one arrow, RestedXP's). Its OnShow and OnHide
-- are followed once it exists (an addon's frame: HookScript), and the measure tick looks while it does not yet.
-- (one table: written when the file was at Lua's 200 locals)
-- 0.99.116 (a friend's screenshot 2026-11-15: "..." in the middle of the screen
-- through a whole Sunken Temple run): inside an instance where the game gives no position the arrow steps aside the
-- same way after LOST_AFTER seconds (lost), and comes back as soon as a position exists again; the dungeon tracker
-- (DungeonTracker.lua) marks the quest it was going to with a small arrow instead.
local RXP = { yielded = false, watched = false, lost = false, LOST_AFTER = 2.5 }

-- 2026-12-22 (the user: "..."): Zygor Guides' arrow as
-- well - ZGV.Pointer.ArrowFrame, a frame with no name, made when Zygor first points and made again when its skin
-- changes (its Pointer.lua and Arrows/Arrows.lua, 1.6.37871 Forever).
function RXP.Frames()
	local zgv = rawget(_G, "ZGV")
	local pointer = type(zgv) == "table" and rawget(zgv, "Pointer") or nil
	return rawget(_G, "RXPG_ARROW"), type(pointer) == "table" and rawget(pointer, "ArrowFrame") or nil
end
local function Visible(frame)
	return type(frame) == "table" and type(frame.IsVisible) == "function" and frame:IsVisible() and true or false
end
function RXP.Shown()
	local rxp, zygor = RXP.Frames()
	return Visible(rxp) or Visible(zygor)
end

function RXP.Yield()
	if not arrow then return end
	-- RestedXP's arrow came or went: the route line steps aside with ours (RouteLine.lua GuideChanged, report
	-- 20261117-144506: the line kept leading to our target while RestedXP's arrow led elsewhere).
	local shown = RXP.Shown()
	if shown ~= RXP.guiding then
		RXP.guiding = shown
		if ns.RouteLine and ns.RouteLine.GuideChanged then pcall(ns.RouteLine.GuideChanged) end
	end
	local want = target ~= nil and (shown or RXP.lost)
	if want == RXP.yielded then return end
	RXP.yielded = want
	arrow:EnableMouse(not want)
	local from = arrow:GetAlpha()
	ns.Motion.Run(arrow, "yield", 0.2, 0, function(p) arrow:SetAlpha(from + ((want and 0 or 1) - from) * p) end)
end

-- (each guide arrow hooked once, a new Zygor frame too; watched once RestedXP's is - the tick looks meanwhile)
local hooked = setmetatable({}, { __mode = "k" })
function RXP.Watch()
	local rxp, zygor = RXP.Frames()
	for _, frame in ipairs({ rxp or false, zygor or false }) do
		if frame and not hooked[frame] and type(frame.HookScript) == "function" then
			hooked[frame] = true
			frame:HookScript("OnShow", Guard(RXP.Yield))
			frame:HookScript("OnHide", Guard(RXP.Yield))
		end
	end
	RXP.watched = rxp ~= nil and hooked[rxp] == true and zygor ~= nil
end

-- Back to the whole arrow at once (stopped, cleared).
function RXP.Unyield()
	RXP.yielded, RXP.lost = false, false
	if not arrow then return end
	ns.Motion.Stop(arrow, "yield")
	arrow:SetAlpha(1)
	arrow:EnableMouse(true)
end

-- docs/harness/rxparrow1017.lua
function Nav.Yielded() return RXP.yielded end
-- RestedXP's arrow shows (only that, not "lost"): RouteLine.lua draws no line meanwhile.
function Nav.GuideArrowShown() return RXP.Shown() end
-- The arrow stepped aside for having no position here (in an instance): the dungeon tracker shows its target.
function Nav.Lost() return RXP.lost end
function Nav.LostSet(self, lost, elapsed)
	if lost then
		self.lostFor = (self.lostFor or 0) + (elapsed or 0)
		lost = self.lostFor >= RXP.LOST_AFTER
	else
		self.lostFor = 0
	end
	if lost == RXP.lost then return end
	RXP.lost = lost
	if ns.DungeonTracker and ns.DungeonTracker.Redraw then pcall(ns.DungeonTracker.Redraw, true) end
end

local function UpdateArrow(self, elapsed)
	local clock = self.measureClock
	if not clock or clock + elapsed >= MEASURE_EVERY then
		self.measureClock = 0
		if not RXP.watched then RXP.Watch() end
		RXP.Yield()
		if not MeasureArrow(self, (clock or 0) + elapsed) then return end
	else
		self.measureClock = clock + elapsed
	end
	local bearing = self.bearing
	if not bearing then return end
	local facing = GetPlayerFacing()
	if facing and not self.resting then
		local wanted = (bearing - facing) % TWO_PI
		local current = self.angle
		if not current then
			current = wanted
		else
			local delta = (wanted - current + math.pi) % TWO_PI - math.pi -- the short way round
			current = (current + delta * math.min(1, elapsed * 12)) % TWO_PI
		end
		self.angle = current
		self.texture:SetAlpha(1)
		self.texture:SetRotation(current)
		local off = math.abs(((current + math.pi) % TWO_PI) - math.pi) / math.pi
		self.texture:SetVertexColor(math.min(1, off * 2), math.min(1, (1 - off) * 2), 0.15)
	elseif self.resting then
		self.texture:SetAlpha(0.25)
	end
end

local function BuildArrow()
	arrow = CreateFrame("Button", nil, UIParent)
	arrow:SetFrameStrata("MEDIUM")
	arrow:SetMovable(true)
	arrow:SetClampedToScreen(true)
	arrow:RegisterForDrag("LeftButton")
	arrow:RegisterForClicks("RightButtonUp")
	arrow:SetScript("OnDragStart", function(self) if not db.arrowLocked then self:StartMoving() end end)
	arrow:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local column, x = ns.ScreenColumn(self:GetLeft(), self:GetWidth())
		db.arrowPoint = { x, self:GetTop() - UIParent:GetHeight(), column }
	end)
	-- Right-click stops; Shift-right-click turns "never suggest the Hearthstone" on or off (it was a checkbox under the
	-- arrow - one line too many, 2026-10-05).
	arrow:SetScript("OnClick", function()
		local routeDB = ns.GetDB("route")
		if IsShiftKeyDown() and routeDB then
			routeDB.noHearth = not routeDB.noHearth
			ns.Print(routeDB.noHearth and "route: the Hearthstone is left out of plans." or "route: the Hearthstone is suggested again.")
			if target then keepDetours = true Nav.SetTarget(target) keepDetours = false end
			return
		end
		-- During a detour only the detour ends: the target before it comes back.
		if #detours > 0 then Nav.EndDetour() return end
		Nav.Stop()
	end)
	-- Its tip is SpookieUI's light one (UI/Tip.lua, 2026-10-11): the target, the route's legs as numbered steps, what
	-- the clicks do at the foot.
	arrow:SetScript("OnEnter", function(self)
		local spec = { title = target and target.title or "Navigation", lines = {}, after = {}, hints = {} }
		if target and target.note then spec.lines[#spec.lines + 1] = { text = target.note, color = "line" } end
		if target and noWay then
			spec.lines[#spec.lines + 1] = { text = "No zone exit this character can use leads there from here (a locked gate counts only with its key). The arrow points straight; open the map for the zone exits.", color = "warn" }
		end
		if route then
			spec.steps = {}
			for i, leg in ipairs(route.legs) do
				-- A flight's stops after its text (Route.lua leg.tip): "Fly to Gadgetzan (via Crossroads, Freewind Post)".
				spec.steps[i] = { text = leg.tip or leg.text, state = (i == route.index and "current") or (i < route.index and "done") or nil }
			end
			if route.saves then
				spec.after[1] = { text = ("Hearthstone saves %d min (1 h cooldown)"):format(math.floor(route.saves / 60 + 0.5)), color = "muted" }
			end
		end
		local top = detours[#detours]
		if top then
			spec.hints[1] = "Right-click: end this detour" .. (top.saved and (", back to " .. (top.saved.title or "your target")) or "")
			spec.hints[2] = "Drag: move"
		else
			spec.hints[1] = "Right-click: stop · Drag: move"
		end
		local routeDB = ns.GetDB("route")
		if routeDB and routeDB.enabled then
			spec.hints[#spec.hints + 1] = routeDB.noHearth and "Shift-right-click: suggest the Hearthstone again"
				or "Shift-right-click: never suggest the Hearthstone"
		end
		ns.Tip:Show(self, "ANCHOR_BOTTOM", spec)
	end)
	arrow:SetScript("OnLeave", function(self) ns.Tip:Hide(self) end)

	arrow.texture = arrow:CreateTexture(nil, "ARTWORK")
	arrow.texture:SetTexture(Style.MEDIA .. "Arrow.png")
	arrow.texture:SetPoint("TOP")
	arrow.title = arrow:CreateFontString(nil, "OVERLAY")
	arrow.title:SetPoint("TOP", arrow.texture, "BOTTOM", 0, -2)
	arrow.distance = arrow:CreateFontString(nil, "OVERLAY")
	arrow.distance:SetPoint("TOP", arrow.title, "BOTTOM", 0, -1)
	arrow.step = arrow:CreateFontString(nil, "OVERLAY")
	arrow.step:SetPoint("TOP", arrow.distance, "BOTTOM", 0, -1)
	-- "No hearthstone": shown when a hearthstone is known, so a plan can be asked to leave it alone.
	arrow.noHearth = ns.Widgets.Checkbox(arrow, { onChange = function(value)
		local routeDB = ns.GetDB("route")
		if routeDB then routeDB.noHearth = value and true or false end
		if target then Nav.SetTarget(target) end
	end })
	arrow.noHearth:SetPoint("TOP", arrow.step, "BOTTOM", -34, -3)
	arrow.noHearthLabel = arrow:CreateFontString(nil, "OVERLAY")
	arrow.noHearthLabel:SetPoint("LEFT", arrow.noHearth, "RIGHT", 4, 0)
	arrow:Hide()
	-- The arrow going (stopped, arrived) mid-flight: the flight bar stays, alone where the arrow was (FlightBar).
	arrow:HookScript("OnHide", function(self)
		local bar = self.flight
		if bar and bar:IsShown() and bar.place and not self:IsShown() then bar.place() end
	end)
end

-- The arrow's top centre from the screen's top left: where it was dragged, else (false, the old { 0, 0 }, anything a
-- SetPoint cannot take) the default - the top centre of the screen, 150 down. Worked out here, not at OnEnable only:
-- a profile switch or an import puts the default back while the module runs. Rares.lua places its button by it.
-- Since 0.99.1 a dragged place is { x, y, column }: the arrow's point of that name (ns.ScreenColumn) from the same
-- point of the screen; { x, y } before it is its top centre from the left edge.
local function ArrowWidth(settings) return math.max(220, tonumber(settings and settings.arrowSize) or 48) end
function ns.ArrowPoint(settings)
	local p = settings and settings.arrowPoint
	if type(p) == "table" and ns.PlaceNumber(p[1]) and ns.PlaceNumber(p[2]) and not (p[1] == 0 and p[2] == 0 and p[3] == nil) then
		if ns.POINT_NAMES[p[3]] then
			local width = ArrowWidth(settings)
			return ns.ColumnLeft(p[3], p[1], width) + width / 2, p[2]
		end
		return p[1], p[2]
	end
	return UIParent:GetWidth() / 2, -150
end

local function LayoutArrow()
	arrow:SetSize(math.max(220, db.arrowSize), db.arrowSize + 62 + math.max(0, db.arrowFontSize - 11) * 3) -- the three lines grow with the font
	arrow.texture:SetSize(db.arrowSize, db.arrowSize)
	-- One font for the arrow's lines: the size is the title's, the lines under it one and two points smaller.
	local size = db.arrowFontSize
	for fontString, smaller in pairs({ [arrow.title] = 0, [arrow.distance] = 1, [arrow.step] = 2, [arrow.noHearthLabel] = 2 }) do
		if db.arrowOutline == "default" then
			Style.ApplyDefaultOutline(fontString, SystemFont_NamePlate, size - smaller, db.arrowFont)
		else
			Style.SetFont(fontString, db.arrowFont, size - smaller, Style.Flags(db.arrowOutline))
			fontString:SetShadowColor(0, 0, 0, db.arrowOutline == "none" and 1 or 0)
			fontString:SetShadowOffset(1, -1)
		end
	end
	-- The lines keep to the arrow's width (UI check in report 20261013-140632: "..." ran 410 px wide in a 220 px arrow): the title and the "then" line wrap, two lines each.
	local width = arrow:GetWidth()
	arrow.title:SetWidth(width)
	arrow.title:SetWordWrap(true)
	arrow.title:SetMaxLines(2)
	arrow.step:SetWidth(width)
	arrow.step:SetWordWrap(true)
	arrow.step:SetMaxLines(2)
	arrow.noHearthLabel:SetText("no Hearthstone") -- after the font: a FontString without one refuses text
	arrow.distance:SetTextColor(0.86, 0.87, 0.88)
	arrow.step:SetTextColor(0.7, 0.72, 0.75)
	arrow.noHearthLabel:SetTextColor(0.7, 0.72, 0.75)
	arrow:ClearAllPoints()
	local x, y = ns.ArrowPoint(db)
	arrow:SetPoint("TOP", UIParent, "TOPLEFT", x, y)
	if arrow.flight then arrow.flight.below = nil end -- placed again on its next frame (FlightBar): it may stand alone here
end

-- Told about every new target, with the place (Modules/Guide/Rares.lua: another target ends a creature's tracking).
-- Defined ahead of SetTarget, which calls them.
local targetListeners = {}
function Nav.OnTarget(fn)
	targetListeners[#targetListeners + 1] = fn
end

-- place = { mapID = uiMapID, x = 0..1, y = 0..1, title = "...", note = "..." }
--      or { c = continent, wx = north, wy = west, title = "...", note = "..." }
-- Optional: next = the place to point at on arrival instead of stopping (see Arrive).
-- direct = true: pointed at straight, no route planned; sample = true: Test mode's stand-in (no first-run tip: a test
-- leaves nothing behind, plan 2026-10-19 Task 7).
-- The arrow's first-run tip (UI/Hook.lua, once per account): what it is and its two mouse actions. Half a second
-- later, and only when no other introduction is up (a page's first step may be what set the target).
local function ArrowTip()
	C_Timer.After(0.5, Guard(function()
		if not (arrow and arrow:IsShown()) or ns.Hook.Busy() then return end
		ns.Hook.TipOnce("arrow", {
			text = "SpookieUI's arrow turns toward your target and counts the yards; green is straight ahead. Right-click stops it, drag moves it.",
			target = arrow, side = "bottom", width = 250,
		})
	end))
end

function Nav.SetTarget(place)
	if not (db and db.arrow and arrow) then return end
	-- (a new pick - not a re-plan - offers the hearthstone again: a layer's kept place table carries the refusal over,
	-- pin engine stage 1)
	if not keepDetours then DropDetours() place.hearthDeclined = nil end
	target = place
	route, noWay = nil, false
	if ns.Route and ns.Route.Plan and not place.direct then
		local ok, legs, _, saves, none = pcall(ns.Route.Plan, place)
		noWay = ok and not legs and none and true or false
		if ok and legs and #legs > 0 then
			route = { legs = legs, index = 1, riding = false, goal = legs[#legs].to, saves = saves }
		elseif not ok and not ns.routePlanErrorShown then
			ns.routePlanErrorShown = true
			ns.HandleError(legs) -- to BugGrabber once (Core.lua), as Guard's errors go
			ns.Print("route: planning failed (shown once), pointing straight instead: " .. tostring(legs))
		end
	end
	ShowLeg()
	-- The "no hearthstone" box belongs to a plan that asks for the stone: shown with such a plan, or right after
	-- the box was ticked (so it can be unticked again), never on a plain arrow.
	local routeDB = ns.GetDB("route")
	local usesHearth = false
	if route then for _, leg in ipairs(route.legs) do if leg.kind == "hearth" then usesHearth = true end end end
	local showBox = false -- the box is gone from under the arrow: Shift-right-click toggles it (see OnClick)
	arrow.noHearth:SetShown(showBox and true or false)
	arrow.noHearthLabel:SetShown(showBox and true or false)
	if showBox then arrow.noHearth:SetValue(routeDB.noHearth and true or false) end
	Nav.HereStop()
	arrow.angle, arrow.measureClock, arrow.bearing, arrow.routeClock, arrow.legBest, arrow.offFor = nil, nil, nil, nil, nil, nil
	arrow:SetScript("OnUpdate", Guard(UpdateArrow))
	arrow:Show()
	RXP.Watch()
	RXP.Yield()
	Nav.RefreshPins(false)
	for _, fn in ipairs(targetListeners) do pcall(fn, place) end
	if not place.sample and not ns.Hook.Seen("arrow") then ArrowTip() end
	-- The arrow going (stopped, arrived): its tip goes too, unseen.
	if not arrow.tipWatch then
		arrow.tipWatch = true
		arrow:HookScript("OnHide", Guard(function() ns.Hook.CloseOnce("arrow") end))
	end
end

-- At a quest's place the arrow stays (0.99.377; the user, 2026-12-04, with a picture of an arrow over "...": "when you are near, the objective does not disappear, it hovers - it points down and moves up and down").
-- Before, reaching any target stopped the arrow. Now a quest's place (the followed quest's: place.questFollow; a quest
-- pin's: place.logQuest) keeps it: the arrow turns to point straight down, green, and bobs, the distance line reads
-- "here". HERE_LEAVE yards away it leads back to the place. The sound and the chat line come once a place. Every other
-- target (an NPC, a flight master, a dungeon's door) stops the arrow on arrival as before: there the errand is the
-- arrival. (Fields: this file is at Lua's 200 locals.)
Nav.HERE_LEAVE = 15
function Nav.HereEnter()
	if not (arrow and target and (target.questFollow or target.logQuest) and not target.flight) then return false end
	if not target.hereSaid then
		target.hereSaid = true
		ns.Print("arrived: " .. (target.title or "target"))
	end
	route = nil
	RouteChanged()
	arrow.here = true
	arrow.bearing, arrow.angle, arrow.shownYards, arrow.resting = nil, nil, nil, nil
	local texture = arrow.texture
	texture:SetRotation(math.pi)
	texture:SetVertexColor(0, 1, 0.15)
	texture:SetAlpha(1)
	if not arrow.bob then
		arrow.bob = texture:CreateAnimationGroup()
		arrow.bob:SetLooping("BOUNCE")
		arrow.bobMove = arrow.bob:CreateAnimation("Translation")
		arrow.bobMove:SetDuration(0.55)
		arrow.bobMove:SetSmoothing("IN_OUT")
	end
	arrow.bobMove:SetOffset(0, -math.max(4, math.floor((db and db.arrowSize or 48) * 0.14 + 0.5)))
	arrow.bob:Play()
	ShowDistance(arrow, "here")
	return true
end
function Nav.HereStop()
	if not (arrow and arrow.here) then return end
	arrow.here = nil
	if arrow.bob then arrow.bob:Stop() end
	arrow.shownText, arrow.shownYards = nil, nil
end

function Nav.Clear()
	Nav.HereStop()
	if not keepDetours then DropDetours() end
	if arrow then
		arrow.etaDistance, arrow.etaRate, arrow.etaClock = nil, nil, nil
		arrow.measureClock, arrow.bearing, arrow.shownText, arrow.shownYards = nil, nil, nil, nil
	end
	target, route, noWay = nil, nil, false
	if arrow then
		arrow:SetScript("OnUpdate", nil)
		arrow:Hide()
		RXP.Unyield()
	end
	Nav.RefreshPins(false)
	RouteChanged()
end

function Nav.GetTarget()
	return target
end

-- True while the target lies in another zone with no known way there (docs/harness/zoneexits1008.lua). Read only.
function Nav.NoWay() return noWay end

-- The player stopping the arrow (right-click on it, "Stop the arrow", /sway alone): the arrow goes, and whoever
-- drew something for that target (the rare's path, Modules/Guide/Rares.lua) is told to take it away too. An arrow
-- that arrives or is replaced by code goes through Nav.Clear alone.
local stopListeners = {}
function Nav.OnStop(fn)
	stopListeners[#stopListeners + 1] = fn
end

function Nav.Stop()
	Nav.Clear()
	for _, fn in ipairs(stopListeners) do pcall(fn) end
end

-- A detour: the arrow to place for an errand, the target before it kept. opts: { kind = "restock" (who asked: Nav.Detour
-- returns false and does nothing while the arrow is off), hold = true (on arrival the arrow hides and the detour waits
-- for Nav.EndDetour - the restock row ends it when the vendor's window closes); without hold, arriving ends it }. A
-- second detour while one runs replaces it (the target before the first is kept).
function Nav.Detour(place, opts)
	if not (db and db.arrow and arrow and type(place) == "table") then return false end
	opts = opts or {}
	local top = detours[#detours]
	local saved = target
	if top then saved = top.saved StopHold(top) table.remove(detours) end
	place.detour = true
	detours[#detours + 1] = { saved = saved, place = place, opts = opts }
	keepDetours = true
	Nav.SetTarget(place)
	keepDetours = false
	return target == place
end

-- The detour running ({ kind, hold, ... } as given, plus arrived = true once there), or nil.
function Nav.InDetour()
	local top = detours[#detours]
	if not top then return nil end
	top.opts.arrived = top.arrived and true or nil
	return top.opts, top.place, top.saved
end

-- The detour ends: the target before it comes back (planned again from where you are) with "back to: ..." in chat, or
-- the arrow goes when there was none. False when no detour runs.
function Nav.EndDetour(quiet)
	local top = table.remove(detours)
	if not top then return false end
	StopHold(top)
	local saved = top.saved
	keepDetours = true
	if saved then
		Nav.SetTarget(saved)
		if not quiet then ns.Print("back to: " .. (saved.title or "your target")) end
	else
		Nav.Clear()
	end
	keepDetours = false
	return true
end

--------------------------------------------------------------------------------
-- Guiding to an NPC (quality audit 2026-10-08: the alert stack's rows (RowGuide.lua), restock (RestockLevel.lua) and the
-- professions (Professions/Sources.lua) each had their own "nearest", their own "arrow is off" line and their own end
-- of the detour). One ranking, one set of chat lines, one end.
--------------------------------------------------------------------------------

local GUESS_SPEED = 7 -- yards a second: the time of a place past the ones timed, from the straight line

-- The line when the arrow cannot lead anywhere because it is switched off (Nav.Detour refuses then): a "Guide me" press
-- with the arrow off (0.89.3: the arrow has its own switch, on the Modules overview under Map & guide).
function Nav.ArrowOffText(name)
	return ("the arrow is off - turn on the arrow (Map & guide) to be guided to %s."):format(name or "it")
end

-- things, nearest first by travel time from where you stand: a list of { item, place, seconds, straight }.
-- how: { place = function(item) -> { c, wx, wy[, wz, title] } (default: the item is the place), from = a place instead
-- of where you stand, count = how many of the closest by the straight line are timed (8), exact = the route planner's
-- own searches (a click) instead of its quick estimate (Route.Quick: no search, fit for a tooltip), tie = function(a, b)
-- for items of the same time and distance, continentFirst = places on your continent before any other (the professions'
-- rule) }. The timed ones come first by their time, the rest after them by the straight line; an item without a place
-- last. Another continent counts as far (timed when among the closest).
function Nav.Nearest(things, how)
	how = how or {}
	local from = how.from
	if not from then
		local c, x, y = PlayerWorldPosition()
		if c then from = { c = c, wx = x, wy = y } end
	end
	local list = {}
	for i, item in ipairs(things or {}) do
		local place = item
		if how.place then place = how.place(item) end
		local entry = { item = item, place = place, order = i, straight = math.huge }
		if type(place) == "table" and place.c and place.wx and place.wy then
			if not from then
				entry.straight = 1e8
			elseif place.c ~= from.c then
				entry.straight = 1e9
			else
				local dx, dy = place.wx - from.wx, place.wy - from.wy
				entry.straight = math.sqrt(dx * dx + dy * dy)
			end
		end
		list[#list + 1] = entry
	end
	local tie, continentFirst = how.tie, how.continentFirst
	local function Rest(a, b)
		if a.straight ~= b.straight then return a.straight < b.straight end
		if tie and tie(a.item, b.item) ~= tie(b.item, a.item) then return tie(a.item, b.item) end
		return a.order < b.order
	end
	table.sort(list, Rest)
	local route = ns.Route
	if from and route then
		local speed = route.TravelSpeed and route.TravelSpeed()
		local q = not how.exact and route.QuickPrepare and route.QuickPrepare(speed) or nil
		local start = q and route.QuickAnchor(q, from.c, from.wx, from.wy)
		-- Exact: the first few in one search (Route.TravelSecondsMany; review 0.80.3: it was one search each).
		local exact
		if not q and route.TravelSecondsMany then
			local places = {}
			for i = 1, math.min(how.count or 8, #list) do places[i] = list[i].straight < math.huge and list[i].place or false end
			exact = route.TravelSecondsMany(from, places, speed)
		end
		for i = 1, math.min(how.count or 8, #list) do
			local entry, place = list[i], list[i].place
			if entry.straight < math.huge then
				local seconds
				if q then
					seconds = route.Quick(q, start, route.QuickAnchor(q, place.c, place.wx, place.wy))
				elseif exact then
					seconds = exact[i]
				elseif route.TravelSeconds then
					seconds = route.TravelSeconds(from, place, speed)
				end
				entry.seconds = seconds or (entry.straight < 1e8 and entry.straight / GUESS_SPEED) or math.huge
			end
		end
		table.sort(list, function(a, b)
			if continentFirst and (a.straight < 1e9) ~= (b.straight < 1e9) then return a.straight < 1e9 end
			if a.seconds and b.seconds then
				if a.seconds ~= b.seconds then return a.seconds < b.seconds end
			elseif a.seconds or b.seconds then
				return a.seconds ~= nil
			end
			return Rest(a, b)
		end)
	end
	return list
end

-- The arrow on a detour to place (held there: the target before it comes back after the NPC's window closes, see
-- Nav.EndDetourNear). opts: { who = "guide" (the chat line's first word), name = what the lines call it, why = a short
-- reason in brackets ("sell"), kind / key = the detour's }. One chat line either way; false when there is no place or
-- the arrow is off.
function Nav.GuideTo(place, opts)
	opts = opts or {}
	local who, name = opts.who or "guide", opts.name or (type(place) == "table" and place.title) or "it"
	if type(place) ~= "table" then
		ns.Print(("%s: no place on the map is known for %s."):format(who, name))
		return false
	end
	if not Nav.Detour(place, { kind = opts.kind or who, key = opts.key, hold = true }) then
		ns.Print(who .. ": " .. Nav.ArrowOffText(name))
		return false
	end
	local why = opts.why and opts.why ~= "" and (" (" .. opts.why .. ")") or ""
	ns.Print(("%s: arrow to %s%s; right-click the arrow to go back to where you were going."):format(who, name, why))
	return true
end

-- The arrow to place from a guide's own Arrow / Go button (Dungeons, Class quests, Hunter pets): Nav.SetTarget, and
-- with the arrow off one chat line that says how to turn it on (options audit 2026-10-18: those buttons did nothing
-- then). Not a detour: the place becomes the target. True when the arrow points there.
function Nav.Lead(place, who)
	if type(place) ~= "table" then return false end
	Nav.SetTarget(place)
	if target == place then return true end
	ns.Print(("%s: %s"):format(who or "guide", Nav.ArrowOffText(place.title)))
	return false
end

-- After an NPC's window closed (MERCHANT_CLOSED, TRAINER_CLOSED): a detour of this kind ends half a second later (the
-- purchases land first) when you stand within 40 yards of its place - another NPC on the way never ends it (review
-- 0.77.3) - or when done() says the errand is over anyway.
function Nav.EndDetourNear(kind, done)
	local opts = Nav.InDetour()
	if not (opts and opts.kind == kind) then return end
	C_Timer.After(0.5, Guard(function()
		local still, place = Nav.InDetour()
		if not (still and still.kind == kind) then return end
		local yards = place and Nav.Measure(place)
		if (yards and yards <= 40) or (done and done()) then Nav.EndDetour() end
	end))
end

-- Arrived where the detour's errand is done: the arrow hides, the detour waits for Nav.EndDetour.
function HoldDetour(top)
	top.arrived = true
	keepDetours = true
	Nav.Clear()
	keepDetours = false
	StopHold(top)
	local started = GetTime()
	top.ticker = C_Timer.NewTicker(1, Guard(function()
		if detours[#detours] ~= top then StopHold(top) return end
		local yards = Nav.Measure(top.place)
		if (yards and yards > HOLD_LEAVE) or GetTime() - started > HOLD_TIMEOUT then Nav.EndDetour() end
	end))
end

-- Blizzard's map pin: a Ctrl-click on the world map sets a user waypoint; the arrow follows it (and lets go when
-- the pin is removed). Nothing of Blizzard's is written, only read.
local waypointEvents = CreateFrame("Frame")
waypointEvents:SetScript("OnEvent", Guard(function()
	if not (db and db.arrow and db.followWaypoint and C_Map.GetUserWaypoint) then return end
	local point = C_Map.GetUserWaypoint()
	if point and point.uiMapID and point.position then
		-- The position is a plain { x, y } table here (Blizzard reads waypoint.position.x itself); a Vector2D elsewhere.
		local position = point.position
		local x, y = position.x, position.y
		if (not x or not y) and position.GetXY then x, y = position:GetXY() end
		if not (x and y) then return end
		Nav.SetTarget({ mapID = point.uiMapID, x = x, y = y, title = "Map pin", note = "Your pin on the map (Ctrl-click). Remove it on the map, or right-click the arrow.", waypoint = true })
	elseif target and target.waypoint then
		Nav.Clear()
	end
end))

--------------------------------------------------------------------------------
-- The way back to your corpse
--
-- Once released, the arrow points at the corpse (C_DeathInfo.GetCorpseMapPosition, a plain map position) and goes
-- away on resurrection. The first death asks - a small window, "Always" or "Never" - and the answer is a setting
-- (corpseArrow: "ask", "always", "never") that Map and arrow can change later. No route planning: a ghost walks.
-- The corpse is looked up on the map you stand on, then its parents up to the continent (a graveyard in another zone
-- or a subzone map has no corpse on it), and retried every second for a while (right after the release you may still
-- be on the old spot, 2026-10-05: "the arrow to my corpse does not work"). The arrow you had before dying comes back
-- once you are alive again (place.corpse: Rares keeps its tracking through it).
--------------------------------------------------------------------------------

local CORPSE_TITLE = "Your corpse"
local corpseAsk

local CORPSE_TRIES = 15 -- seconds of retrying after the release
local corpseTries, corpseClock = 0, 0
local beforeDeath -- the arrow's target when you died, set again once you are alive
local corpseRetry = CreateFrame("Frame")

local function CorpseOn(mapID)
	local ok, position = pcall(C_DeathInfo.GetCorpseMapPosition, mapID)
	if not ok or not position then return end
	local x, y = position:GetXY()
	if not x or issecretvalue(x) or issecretvalue(y) then return end
	return { mapID = mapID, x = x, y = y, title = CORPSE_TITLE, note = "Where you died", direct = true, corpse = true }
end

local function CorpsePlace()
	if not (C_DeathInfo and C_DeathInfo.GetCorpseMapPosition) then return end
	local mapID = C_Map.GetBestMapForUnit("player")
	local seen = 0
	while mapID and mapID ~= 0 and seen < 6 do
		local place = CorpseOn(mapID)
		if place then return place end
		local info = C_Map.GetMapInfo(mapID)
		if not info or info.mapType == Enum.UIMapType.World or info.mapType == Enum.UIMapType.Cosmic then return end
		mapID, seen = info.parentMapID, seen + 1
	end
end

-- Died inside a dungeon or raid: no map outside has the corpse (report 20261222-231943, The Barrow Deeps from
-- Winterspring), so after the retries the arrow goes to the nearest way in of the instance you were last inside.
local lastInstance
local function EntrancePlace()
	if not lastInstance then return end
	local best, bestAt
	local function Try(e)
		local place = { c = e.c, wx = e.x, wy = e.y, title = CORPSE_TITLE, note = "Inside " .. lastInstance.name, direct = true, corpse = true }
		local yards = Nav.Measure(place)
		yards = type(yards) == "number" and yards or math.huge -- no position of yours yet: the first way in
		if not best or yards < bestAt then best, bestAt = place, yards end
	end
	Try(lastInstance.entrance)
	for _, e in ipairs(lastInstance.more or {}) do Try(e) end
	return best
end

local function ArrowToCorpse()
	if not (target and target.corpse) then beforeDeath = target end
	local place = CorpsePlace()
	if place then
		corpseRetry:SetScript("OnUpdate", nil)
		Nav.SetTarget(place)
		return
	end
	corpseTries, corpseClock = CORPSE_TRIES, 0
	corpseRetry:SetScript("OnUpdate", Guard(function(self, elapsed)
		corpseClock = corpseClock + elapsed
		if corpseClock < 1 then return end
		corpseClock, corpseTries = 0, corpseTries - 1
		if not UnitIsGhost("player") then self:SetScript("OnUpdate", nil) return end
		local found = CorpsePlace()
		if found then
			self:SetScript("OnUpdate", nil)
			Nav.SetTarget(found)
		elseif corpseTries <= 0 then
			self:SetScript("OnUpdate", nil)
			local door = EntrancePlace()
			if door then Nav.SetTarget(door) return end
			ns.Print("No corpse position on this map: the arrow to your corpse could not be set.")
		end
	end))
end

local function BuildCorpseAsk()
	local Style, Widgets = ns.Style, ns.Widgets
	corpseAsk = CreateFrame("Frame", "SpookieUICorpseAsk", UIParent)
	corpseAsk:SetSize(300, 96)
	corpseAsk:SetPoint("CENTER", 0, 120)
	corpseAsk:SetFrameStrata("DIALOG")
	corpseAsk:EnableMouse(true)
	tinsert(UISpecialFrames, "SpookieUICorpseAsk")
	Style.Solid(corpseAsk, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(corpseAsk, "line")
	local title = Style.Text(corpseAsk, 14, "text")
	title:SetPoint("TOPLEFT", 16, -14)
	title:SetText("Arrow to your corpse?")
	local lead = Style.Text(corpseAsk, 11, "muted")
	lead:SetPoint("TOPLEFT", 16, -36)
	lead:SetText("Each time you release your spirit, until you are alive again.")
	local function Choose(choice)
		return function()
			db.corpseArrow = choice
			corpseAsk:Hide()
			if choice == "always" then ArrowToCorpse() end
		end
	end
	-- The answers (docs/DESIGN.md 4 "Answers"): Always first, on the left, as the main button; Never after it.
	corpseAsk.answers = Widgets.Answers(corpseAsk, { main = "Always", onMain = Choose("always"), other = "Never",
		onOther = Choose("never"), width = 120, height = 24 })
	corpseAsk.answers:SetPoint("BOTTOMRIGHT", -16, 14)
end

-- A click on Blizzard's own corpse marker on the world map points the arrow at your corpse again, whatever it showed
-- (0.99.182, report 20261121-032819: "..."). Read only: the click is the game's GLOBAL_MOUSE_UP event, the marker found
-- with the map's own Enumerate (CorpsePinTemplate, DeathMapDataProvider), IsVisible and IsMouseOver; nothing of
-- Blizzard's is hooked or written. Listened to only while you are a ghost (off = free).
local corpseClick = CreateFrame("Frame")
corpseClick:SetScript("OnEvent", Guard(function(_, _, button)
	if button ~= "LeftButton" or not UnitIsGhost("player") or not (db and db.arrow) then return end
	local map = WorldMapFrame
	if not (map and map:IsVisible() and map.EnumeratePinsByTemplate) then return end
	for pin in map:EnumeratePinsByTemplate("CorpsePinTemplate") do
		if pin:IsVisible() and pin:IsMouseOver() then
			ArrowToCorpse()
			return
		end
	end
end))
function Nav.CorpseClickFrame() return corpseClick end -- for docs/harness/corpse.lua

local function OnGhost()
	if C_EventUtils.IsEventValid("GLOBAL_MOUSE_UP") then corpseClick:RegisterEvent("GLOBAL_MOUSE_UP") end
	if not (db and db.arrow) then return end
	if db.corpseArrow == "always" then
		ArrowToCorpse()
	elseif db.corpseArrow ~= "never" then
		if not corpseAsk then BuildCorpseAsk() end
		corpseAsk:Show()
	end
end

function Nav.CorpseRetryFrame() return corpseRetry end -- for docs/harness/corpse.lua

local function OnAlive()
	corpseClick:UnregisterAllEvents()
	if corpseAsk then corpseAsk:Hide() end
	corpseRetry:SetScript("OnUpdate", nil)
	local resume = beforeDeath
	beforeDeath = nil
	if target and target.corpse then Nav.Clear() end
	-- The arrow you had before dying, unless something else took the arrow meanwhile.
	if resume and (target == nil or target == resume) then Nav.SetTarget(resume) end
end

local deathEvents = CreateFrame("Frame")
deathEvents:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_ENTERING_WORLD" then
		local inside = ns.Route and ns.Route.InstanceEntrance and ns.Route.InstanceEntrance()
		if inside then lastInstance = inside elseif not UnitIsGhost("player") then lastInstance = nil end
	end
	if UnitIsGhost("player") then
		if event ~= "PLAYER_UNGHOST" then OnGhost() end
	elseif event ~= "PLAYER_DEAD" then
		OnAlive()
	end
end))


-- A zone change on the way: the route planned again from here (0.77.2).
local routeEvents = CreateFrame("Frame")
routeEvents:SetScript("OnEvent", Guard(function()
	if not target then return end -- nothing to plan (plan 2026-10-12 Task 26, audit I8: a timer per zone change)
	-- Not on a flight, a boat or a zeppelin: the landing plans again (EndFlight) or the ride's leg ends at its dock.
	local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
	if (onTaxi == true and not issecretvalue(onTaxi)) or (route and route.riding) then return end
	C_Timer.After(1, Guard(function()
		local still = UnitOnTaxi and UnitOnTaxi("player")
		if (still == true and not issecretvalue(still)) or (route and route.riding) then return end
		Nav.Replan()
	end))
end))

-- One slider step on this page (plan 2026-10-12 Task 26, audit I3: 9 sub-refreshes and about 15 events registered
-- again per step, 0.5 ms and 28 KB): Nav.LookChange(settings) compares the plain settings with the last refresh's. When
-- every key that changed only changes a look (the same settings table), only the parts that draw it run and nothing
-- is registered again; anything else (no change seen, a table, a switch, a profile) runs the whole refresh. In a
-- function of its own (written when the main chunk was at Lua's 200-locals limit).
;(function()
	local seen, seenFor -- the plain values at the last refresh, and of which settings table
	-- The look keys, by the part (or parts) that draw them; "live" ones are read where they are used (nothing to run).
	-- The arrow's size also places the rares' target button window under it (Rares.lua Reanchor).
	local LOOK = {
		arrowSize = { "arrow", "button" }, arrowFont = "arrow", arrowFontSize = "arrow", arrowOutline = "arrow",
		flightText = "arrow", flightFont = "arrow", flightFontSize = "arrow", flightOutline = "arrow",
		flightTextPlace = "arrow", flightWidth = "arrow",
		pinSize = "pins", mapRevealDarkness = "reveal",
		rarePinSize = "rares", rareOpacity = "rares", rareMinimapOpacity = "rares",
		booksNearbyRange = "live", npcDistance = "live",
	}
	local function Snapshot(settings)
		local copy = {}
		for key, value in pairs(settings) do copy[key] = value end
		return copy
	end
	-- The parts to run ({ arrow = true, ... }), or nil: the whole refresh. The snapshot is taken either way.
	function Nav.LookChange(settings)
		local before, sameTable = seen, seenFor == settings
		seen, seenFor = Snapshot(settings), settings
		if not (before and sameTable) then return nil end
		local parts, any = {}, false
		for key, value in pairs(seen) do
			if before[key] ~= value then
				local part = LOOK[key]
				if not part then return nil end
				if type(part) == "table" then for _, p in ipairs(part) do parts[p] = true end else parts[part] = true end
				any = true
			end
		end
		for key in pairs(before) do if seen[key] == nil then return nil end end
		return any and parts or nil
	end
	function Nav.ForgetLook() seen, seenFor = nil, nil end
end)()

local function Refresh(settings)
	local parts = Nav.LookChange(settings)
	if parts and db == settings then
		if parts.arrow and arrow then
			LayoutArrow()
			if arrow.flight then Kit.StyleFlightBar(arrow.flight) end
		end
		if parts.button and ns.Rares and ns.Rares.Reanchor then ns.Rares.Reanchor(db) end
		if parts.reveal and ns.MapReveal and ns.MapReveal.Refresh then ns.MapReveal.Refresh(db) end
		if parts.rares and ns.Rares and ns.Rares.Refresh then ns.Rares.Refresh(db) end
		if parts.pins or parts.rares then Nav.RefreshPins() end
		return
	end
	db = settings
	Nav.ForgetFlightTimes() -- a profile switch or a reset may bring other flight times
	-- Built the first time the arrow or the flight bar (which hangs on it) is on: with both off, nothing is made.
	if not arrow and (db.arrow or db.flightBar) then BuildArrow() end
	routeEvents:UnregisterAllEvents()
	-- No module switch since 0.89.3 (docs/plans/2026-10-12-modules-menus-rest.md Task 19): each part asks for its own.
	if db.arrow and C_EventUtils.IsEventValid("ZONE_CHANGED_NEW_AREA") then routeEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA") end
	Kit.FlightRefresh(db) -- NavigationFlight.lua: its events, the taxi hook, a flight ended when the bar went off
	deathEvents:UnregisterAllEvents()
	if db.arrow and db.corpseArrow ~= "never" then
		for _, event in ipairs({ "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_ENTERING_WORLD" }) do
			if C_EventUtils.IsEventValid(event) then deathEvents:RegisterEvent(event) end
		end
	else
		-- "To your corpse" went to Never (or the arrow off) while dead: nothing would take the prompt or the arrow to the
		-- corpse away on resurrection now. Both go at once and the target from before dying comes back (OnAlive).
		OnAlive()
	end
	waypointEvents:UnregisterAllEvents()
	if db.arrow and db.followWaypoint and C_EventUtils.IsEventValid("USER_WAYPOINT_UPDATED") then
		waypointEvents:RegisterEvent("USER_WAYPOINT_UPDATED")
	end
	if arrow then
		LayoutArrow()
		if arrow.flight then Kit.StyleFlightBar(arrow.flight) end
	end
	if not db.arrow then Nav.Clear() end
	Nav.EnsureOverlay()
	Nav.RefreshPins()
	if ns.Rares and ns.Rares.Refresh then ns.Rares.Refresh(db) end -- its settings live on this page (Modules/Guide/Rares.lua)
	if ns.MapReveal and ns.MapReveal.Refresh then ns.MapReveal.Refresh(db) end -- so do these (Modules/Guide/MapReveal.lua)
	if ns.ZoneLevels and ns.ZoneLevels.Refresh then ns.ZoneLevels.Refresh(db) end -- and this one (Modules/Guide/ZoneLevels.lua)
	if ns.LibraryBooks and ns.LibraryBooks.Refresh then ns.LibraryBooks.Refresh(db) end -- and the Library Books (Modules/Guide/LibraryBooks.lua)
	if ns.SleepingBag and ns.SleepingBag.Refresh then ns.SleepingBag.Refresh(db) end -- and its Sleeping Bag tab (Modules/Guide/SleepingBag.lua)
	if ns.MapExtras and ns.MapExtras.Refresh then ns.MapExtras.Refresh(db) end -- the minimap pins and the wave 1 layers (Modules/Guide/MapExtras.lua)
	if ns.RouteLine and ns.RouteLine.Refresh then ns.RouteLine.Refresh(db) end -- the route line (Modules/Guide/RouteLine.lua)
	if ns.QuestFollow and ns.QuestFollow.Refresh then ns.QuestFollow.Refresh(db) end -- the tracked quest (Modules/Guide/QuestFollow.lua)
	if ns.TaxiHighlight and ns.TaxiHighlight.Refresh then ns.TaxiHighlight.Refresh(db) end -- the flight map's glow (Modules/Guide/TaxiHighlight.lua)
	if ns.Places and ns.Places.Refresh then ns.Places.Refresh(db) end -- the map's places (Modules/Guide/Places.lua)
	if ns.AvailableQuests and ns.AvailableQuests.Refresh then ns.AvailableQuests.Refresh(db) end -- quest givers (Modules/Guide/AvailableQuests.lua)
	if ns.LockedQuests and ns.LockedQuests.Refresh then ns.LockedQuests.Refresh(db) end -- locked quests (Modules/Guide/LockedQuests.lua)
	if ns.LogQuests and ns.LogQuests.Refresh then ns.LogQuests.Refresh(db) end -- quests in your log (Modules/Guide/LogQuests.lua)
	if ns.QuestObjectives and ns.QuestObjectives.Refresh then ns.QuestObjectives.Refresh() end -- quest objectives (Modules/Guide/QuestObjectives.lua)
	if ns.MapFind and ns.MapFind.Refresh then ns.MapFind.Refresh(db) end -- the minimap's Find nearest door (Modules/Guide/MapFind.lua)
end

SLASH_SPOOKIEUIWAY1 = "/sway"
SlashCmdList["SPOOKIEUIWAY"] = Guard(function(message)
	local x, y = (message or ""):match("([%d%.]+)[%s,]+([%d%.]+)")
	if not x then
		Nav.Stop()
		ns.Print("/sway 45.2 33.1 points the arrow at those coordinates on your current map; /sway alone stops it.")
		return
	end
	local mapID = C_Map.GetBestMapForUnit("player")
	Nav.SetTarget({ mapID = mapID, x = tonumber(x) / 100, y = tonumber(y) / 100, title = ("%s, %s"):format(x, y) })
end)

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Map and arrow",
	defaults = {
		-- 0.89.3: no module switch (Task 19 of docs/plans/2026-10-12-modules-menus-rest.md): the arrow, the map's places
		-- (Places.lua, flight masters, zone exits, boats, dungeon entrances) and the spirit healers each have their own;
		-- rares (rareMode), the flight bar and the rest below had theirs already. 0.89.4 (Task 20): Library Books (the
		-- board, its tracker, pins, minimap, nearby alert and book tooltip lines) and the Sleeping Bag guide (its tab,
		-- tracker, pins, minimap, step nearby) have their own too, without the arrow. The Turn in all books button
		-- (Quests) and the bag's rested reminder (Reminders) keep only their own rows, as before.
		arrow = true, places = true, healers = true, books = true, sleepingBag = true,
		arrowSize = 48, arrowLocked = false, followWaypoint = true,
		followQuest = true, -- 0.78.0: the arrow follows the quest you super-track in the game's tracker or map (QuestFollow.lua)
		flightBar = true, flights = {}, -- flights: "from > to" -> seconds, learned as routes are flown
		flightText = "full", flightFont = Style.GAME_FONT, flightFontSize = 10, flightOutline = "thin",
		flightTextPlace = "under", flightWidth = 150,
		taxiHighlight = true, -- the route's flight destination glows on the flight master's map (TaxiHighlight.lua)
		arrowFont = Style.GAME_FONT, arrowFontSize = 11, arrowOutline = "thin",
		arrowPoint = false, -- false: the top centre of the screen, 150 down (ns.ArrowPoint); else { x, y } of its top centre
		-- Library Books (Modules/Guide/LibraryBooks.lua): map pins "off" / "way" (the books on your way) / "all"; the tracker
		-- block (off until ticked on the board) and where it was dragged; per character (Name-Realm -> { goal = a tier
		-- reward's itemID or false, skip = { [questID] = true } for books left out of the way }); where the board was
		-- dragged; whether the board was ever opened on this account (the world hook waits for a first book only until then).
		-- booksTracker: "off" / "next" (the next book and the hand-ins) / "zone" (every book of the zone you are in; true and
		-- false of earlier builds read as "next" and "off"). Books nearby (wave 1): an alert within booksNearbyRange yards, with
		-- a sound (a sound kit id or a file).
		booksPins = "off", booksTracker = "off", booksTrackerPoint = false,
		booksTrackerPlace = "dock", -- 0.78.0: "dock" under the last line of the game's quest tracker (TrackerDock.lua) / "free" (booksTrackerPoint)
		booksNearby = true, booksNearbyRange = 40, booksNearbySound = 3175,
		booksChars = {}, booksBoardPoint = false, booksOpened = false,
		booksSmartRoute = true, -- 0.77.2: the board's route planned from where you are (LibraryBooks.lua Plan); off = the fixed route
		-- The Cozy Sleeping Bag (wave 10, Modules/Guide/SleepingBag.lua): its tracker block (docked under the books' block, or
		-- free where dragged), map pins "off" / "next" / "all", the step-nearby alert (the books' range and sound), the
		-- minimap pin, and whether the tab was ever opened on this account (the discovery tip waits only until then).
		bagTracker = true, bagTrackerPlace = "dock", bagTrackerPoint = false, bagPins = "next", bagNearby = true, bagMinimap = true, bagOpened = false,
		pinSize = 18, corpseArrow = "ask",
		hearthMinutes = 5, -- the route suggests the Hearthstone only when it saves at least this many minutes (Route.lua)
		layers = {}, -- layer key -> shown; a layer not listed uses its own default (see Nav.AddLayer)
		rareMode = "all", rareButton = "click", -- Rare mobs (Modules/Guide/Rares.lua): "off" / "all" / "tameable"; "click" / "never"
		-- 0.99.112: sizes in percent (SetScale), 100 in every setup: the rare target button (out of combat), the Library
		-- Books and Sleeping Bag trackers (only while Free: docked they keep the quest tracker's size)
		rareButtonScale = 100, booksTrackerScale = 100, bagTrackerScale = 100,
		npcButton = true, npcDistance = 125, npcMarker = 6, -- the same target button when the arrow leads to an NPC and you are near it on foot (Rares.lua)
		rarePinSize = 100, -- the rare pins' size in percent (the star: 16 px high at marker size 18)
		rareOpacity = 100, -- percent, one alpha for every rare pin and the selected rare's spawn markers, patrol and ring
		-- The rares on the minimap too (Modules/Guide/RaresMinimap.lua): faded (percent), pins beyond the edge "rim" / "hide".
		rareMinimap = true, rareMinimapOpacity = 60, rareMinimapEdge = "rim",
		-- When the rare clicked on the map is found: the alert and its three parts, the skull, enemy nameplates meanwhile.
		rareAlert = true, rareSound = true, rareFlash = true, rareToast = true, rareMark = true, rareNameplates = true,
		mapReveal = true, mapRevealDarkness = 45, -- unexplored areas on zone maps, darker (Modules/Guide/MapReveal.lua)
		zoneLevels = true, -- level ranges after zone names in the map label (Modules/Guide/ZoneLevels.lua)
		minimapMail = true, minimapHealers = true, -- mailboxes and spirit healers on the minimap (Modules/Guide/MapExtras.lua)
		-- Spirit healer pins (Modules/Guide/MapExtras.lua, 0.80.3): on "zone" maps only or also on "continent" maps; the
		-- other side's graveyards "hide" / "show" (map and minimap).
		healerMaps = "zone", healerOtherFaction = "hide",
		-- 0.99.158: class and profession trainers on the map, each group "off", "mine" (your class, your professions) or
		-- "all" (Modules/Guide/Places.lua; its Show tile turns it off and on, the tile's right-click and the Map page pick
		-- Mine or All). They replace 0.99.116's one trainersAll and the four trainer layers (the split below).
		classTrainers = "mine", professionTrainers = "mine",
		mapMoreOpen = false, -- the Map page's More map settings unfolded
		-- 0.99.127: a map icon type's own size in percent, by its Show on the map tile (right-click the tile); none: 100
		typeSizes = {},
		-- 0.99.160 (the user 2026-11-19: "..."): from which zoom a map icon type shows, by its Show on the map tile (right-click):
		-- "always", "zone" (a zone or two in view) or "close" (zoomed in close; MapSurface.lua's bands); none: its own
		typeBands = {},
		minimapBooks = true, -- the Library Books on your way on the minimap (Modules/Guide/LibraryBooks.lua, 0.77.4)
		-- 0.99.61: a "!" at every quest giver with a quest you can take now, on zone maps and near you on the minimap
		-- (Modules/Guide/AvailableQuests.lua); off in a fresh install's setup like every map feature
		availableQuests = true, availableQuestsMinimap = true,
		holidayQuests = true, -- 2026-12-16: the holidays' quests among them while a holiday runs (Winter Veil first)
		-- 0.99.119: givers of quests you could take but for other quests first (Modules/Guide/LockedQuests.lua): the map's
		-- Show tile and the minimap's own check, both off (docs/mockups/locked-quests/SPEC.md section 6)
		lockedQuests = false, lockedQuestsMinimap = false,
		-- The route line (Modules/Guide/RouteLine.lua, docs/mockups/route-line.html): where ("off" / "map" / "minimap" /
		-- "both"), "thin" / "normal" / "thick", the colour (also the guided pin's ring: "gold" / "white" / "cyan"; cyan, the
		-- accent, since 0.91.14: the user found the gold dots extremely hard to see on the yellow map art) and the passing
		-- light. routeStyle has no row since route style A (2026-11-15: every leg one solid line); kept so a saved value
		-- and the in-game tests (SpookieUI_Tests Tests/RouteLine.lua) still read it.
		routeLine = "both", routeStyle = "dots", routeThickness = "normal", routeColor = "cyan", routeLight = true,
		-- 0.91.15 (the user: "..."): the whole line's size in percent (pieces and spacing alike, on the
		-- map and the minimap) and its opacity at rest in percent (the passing light lifts it to full).
		routeSize = 100, routeOpacity = 80,
	},
	-- A fresh install: every feature off (0.88.8: the setup's Off is every feature off; 0.89.3: the module switch's parts,
	-- each off on its own - the arrow, places, spirit healers, rares and their minimap and alert, the flight bar and the
	-- flight map's highlight, the corpse arrow, the NPC button; 0.89.4: Library Books and the Sleeping Bag guide),
	-- Unexplored areas and Zone levels too. Under it the wave 1
	-- additions off (Spookie's setup turns them on), the three wave 1 world map layers too (Modules/Guide/MapExtras.lua;
	-- a layer not listed in `layers` uses its own default, on) - what turning one on later starts from.
	neutral = { arrow = false, places = false, healers = false, books = false, sleepingBag = false, rareMode = "off", rareMinimap = false, rareAlert = false,
		flightBar = false, corpseArrow = "never", taxiHighlight = false, npcButton = false,
		mapReveal = false, zoneLevels = false, followQuest = false, minimapMail = false, minimapHealers = false, minimapBooks = false, booksNearby = false, booksSmartRoute = false, routeLine = "off",
		bagTracker = false, bagPins = "off", bagNearby = false, bagMinimap = false,
		availableQuests = false, availableQuestsMinimap = false, lockedQuests = false, lockedQuestsMinimap = false,
		layers = { spiritHealers = false, zoneExits = false, rides = false } },
	-- The setup's Quality of life: the map pins and the minimap's mail, no arrow route line.
	qolLine = "Map pins",
	OnEnable = function(settings)
		-- Before 0.77.0 the default was { 0, 0 }, replaced here: that one is the default place now.
		local p = settings.arrowPoint
		if type(p) == "table" and p[1] == 0 and p[2] == 0 and p[3] == nil then settings.arrowPoint = false end
		Refresh(settings)
	end,
	Refresh = Refresh,
})

-- 0.89.3 (Task 19, B1): the module switch retires. The arrow, places and spirit healers take it over as their own keys;
-- the parts that had a key of their own already go off where the switch was off (with it off they did nothing). The
-- old defaults of those parts (before 0.89.3; Off's and Quality of life's had them on, kept dark by the switch): a
-- difference with the switch on that leaves one out still means it on. In a function of its own (written when the main chunk was
-- at Lua's 200-locals limit, where a do block's locals count against it).
;(function()
	local OLD_SPOOKIE = { followQuest = true, minimapMail = true, minimapHealers = true, routeLine = "both", rareMode = "all",
		rareMinimap = true, rareAlert = true, flightBar = true, corpseArrow = "ask", taxiHighlight = true, npcButton = true }
	local OLD_NEUTRAL = { followQuest = false, minimapMail = false, minimapHealers = false, routeLine = "off", rareMode = "all",
		rareMinimap = true, rareAlert = true, flightBar = true, corpseArrow = "ask", taxiHighlight = true, npcButton = true }
	-- Quality of life's (the shipped preset's difference over neutral, 0.89.2): the wave 1 parts on, the corpse arrow always.
	local OLD_QOL = { followQuest = true, minimapMail = true, minimapHealers = true, routeLine = "both", rareMode = "all",
		rareMinimap = true, rareAlert = true, flightBar = true, corpseArrow = "always", taxiHighlight = true, npcButton = true }
	ns.Migrations.Split({ id = "navigationSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
		masterDefaults = { spookie = true, neutral = false, qol = true },
		new = { arrow = { on = true, off = false }, places = { on = true, off = false }, healers = { on = true, off = false } },
		gated = { rareMode = "off", rareMinimap = false, rareAlert = false, minimapMail = false, minimapHealers = false, flightBar = false,
			followQuest = false, corpseArrow = "never", routeLine = "off", taxiHighlight = false, npcButton = false },
		oldDefaults = { spookie = OLD_SPOOKIE, neutral = OLD_NEUTRAL, qol = OLD_QOL } })
	-- 0.89.4 (Task 20): Library Books and the Sleeping Bag guide leave the arrow's switch, each a copy of it (what they
	-- followed in 0.89.3). A difference from before 0.89.3 takes both steps in version order: enabled -> arrow -> these.
	ns.Migrations.Split({ id = "booksBagSplit", ver = "0.89.4", module = MODULE_ID,
		copy = { { from = { MODULE_ID, "arrow" }, to = { MODULE_ID, "books" } }, { from = { MODULE_ID, "arrow" }, to = { MODULE_ID, "sleepingBag" } } } })

	-- 0.88.8: a fresh install's (the setup's Off) module switch, Unexplored areas and Zone levels went from on to off. A
	-- difference from it written before (a profile string, a package, the preset's Quality of life) that leaves them out
	-- still means on. The history names the switch's heirs (0.89.4: the books and the Sleeping Bag too) and the parts
	-- that went off with it in 0.89.3: it runs after the splits, so the retired "enabled" would come back as a key this
	-- version does not know (as Tasks 16-18 did).
	for _, key in ipairs({ "arrow", "places", "healers", "books", "sleepingBag", "mapReveal", "zoneLevels" }) do
		ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, key, true)
	end
	-- The switch itself too (Task 37): a difference that leaves it out goes through the split with the value it meant
	-- when it was written (Migrations MasterAt); the history never brings the retired key back.
	ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)
	-- 0.91.14: the route line's colour (and the guided ring's) went from gold to the accent cyan.
	ns.Migrations.DefaultChanged("0.91.14", "all", MODULE_ID, "routeColor", "gold")
	for key, old in pairs(OLD_NEUTRAL) do
		if not ns.Same(old, ns.modules[MODULE_ID].neutral[key]) then ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, key, old) end
	end
	-- 0.99.90: the four dragon ring styles of the rare pins went (the Rare pin style choice and its Level color tick):
	-- Silver star is the only look. A saved dragon style, and the tick, go with their keys.
	ns.Migrations.Split({ id = "rarePinStylesRetired", ver = "0.99.90", module = MODULE_ID, reset = { "rarePinStyle", "rareLevelColor" } })
	-- 0.99.158 (the user 2026-11-18: "..."): the four trainer layers (class / classAll,
	-- profession / professionAll in layers) and the one trainersAll become a scope per group, classTrainers and
	-- professionTrainers ("off" / "mine" / "all"), read from what the map showed: the All layer on -> "all", else the
	-- yours layer turned off -> "off", else "mine" (its layer's default was on). trainersAll only steered which layer a
	-- tile click switched: it goes. Spookie's frozen preset (0.99.41: class on, professionAll on) reads as class Mine,
	-- professions All; its Quality of life (classAll off) as Mine and Mine. The dead layer entries are dropped from the
	-- live settings at login (Places.lua); a difference keeps them, unread.
	local function Scope(mine, all)
		return function(layers)
			if type(layers) ~= "table" then return nil end
			if layers[all] == true then return "all" end
			-- the All layer turned off (a difference from Spookie's preset, whose professionAll was on) and yours left
			-- unsaid: yours showed (its default was on) - never left to a default that may be All (review of 0.99.158)
			if layers[all] == false then return layers[mine] == false and "off" or "mine" end
			if layers[mine] == false then return "off" end
			if layers[mine] == true then return "mine" end
			return nil -- (nothing said: the default, "mine", as the layer's default was on)
		end
	end
	ns.Migrations.Split({ id = "trainerScopes", ver = "0.99.158", module = MODULE_ID,
		copy = { { from = { MODULE_ID, "layers" }, to = { MODULE_ID, "classTrainers" }, map = Scope("class", "classAll") },
			{ from = { MODULE_ID, "layers" }, to = { MODULE_ID, "professionTrainers" }, map = Scope("profession", "professionAll") } },
		reset = { "trainersAll" } })
end)()

-- Test mode: the arrow points at a spot 80 yards north of where you stand, with a sample flight bar under it.
local TEST_TITLE = "Test target"
-- Shown (the test contract, plan 2026-10-19 Task 7): the arrow on screen pointing at the test target, or the sample
-- flight's bar on screen. (In a function of its own: the main chunk is at Lua's 200-locals limit.)
ns.modules[MODULE_ID].test = (function()
	local on = false
	-- A stand-in target (Test mode, plan 2026-10-19 Task 12; Task 7's note): it takes the arrow from the player's own
	-- target for the test's length. When the test ends with its target still up, the player's own comes back (planned
	-- again from where you are), or the arrow goes when there was none; a target set meanwhile is left alone. One slot:
	-- a second stand-in (the Arrow tab, then Route) keeps the player's target the first one saved. Nothing of the
	-- player's is ended by it (fix round 1 of Task 12's review): the detour stack is kept (keepDetours, so a detour comes
	-- back as the detour it was), and the target listeners leave a sample place alone (Dungeons.lua's prep plan,
	-- Rares.lua's tracked rare and NPC button).
	local saved
	function Nav.TestTarget(place)
		if not (target and target.sample) then saved = target end
		place.sample = true
		keepDetours = true
		Nav.SetTarget(place)
		keepDetours = false
		return target == place
	end
	function Nav.EndTestTarget(title)
		local own = saved
		saved = nil
		if not (target and target.sample and target.title == title) then return end
		keepDetours = true
		if own then Nav.SetTarget(own) else Nav.Clear() end
		keepDetours = false
	end
	-- Map > Map, Map > Rares and Library Books (Task 12): their stand-ins live with what they stand in for -
	-- Places.lua (the pins: the world map's layer and the minimap's, MapExtras.lua), Rares.lua (a rare on the map, its
	-- alert and the target button's sample), LibraryBooksWorld.lua (the tracker's sample and the nearby alert); they fill
	-- ns.NavTests and load after this file.
	local function Part(field) return function(...) local fn = ns.NavTests and ns.NavTests[field] if fn then return fn(...) end end end
	ns.modules[MODULE_ID].tests = {
		map = { Start = Part("MapStart"), Stop = Part("MapStop"), Shown = function() return Part("MapShown")() and true or false end },
		rares = { Start = Part("RaresStart"), Stop = Part("RaresStop"), Shown = function() return Part("RaresShown")() and true or false end },
		books = { Start = Part("BooksStart"), Stop = Part("BooksStop"), Shown = function() return Part("BooksShown")() and true or false end },
	}
	return {
		Start = function()
			on = true
			-- The sample flight first: it needs no position (Arrow and route > Flights showed nothing in an instance).
			Nav.SampleFlight(true)
			local continent, north, west = PlayerWorldPosition()
			if not continent then ns.Print("test mode: no position here (inside an instance?).") return end
			Nav.TestTarget({ c = continent, wx = north + 80, wy = west, title = TEST_TITLE, note = "80 yards north of where you stood",
				direct = true })
		end,
		Stop = function()
			on = false
			Nav.SampleFlight(false)
			Nav.EndTestTarget(TEST_TITLE)
		end,
		Shown = function()
			if not (on and arrow) then return false end
			local pointing = arrow:IsShown() and target ~= nil and target.title == TEST_TITLE
			local flying = arrow.flight ~= nil and arrow.flight:IsShown()
			return (pointing or flying) and true or false
		end,
	}
end)()

-- The one move mode (UI/MoveMode.lua): the arrow, with a resting sample when it points nowhere now, saved from the
-- nearest of the screen's left edge, middle or right edge (db.arrowPoint, 0.99.1). The default is worked out from the screen as at the first login.
local arrowSample = false
ns.MoveMode.Register("arrow", {
	quick = { "arrowSize", { key = "arrowFontSize", label = "Text size" }, "arrowLocked" }, size = "arrowSize",
	label = "Arrow", module = MODULE_ID, keys = { "arrowPoint" }, column = true, default = { 0, 384 - 150 - 50 },
	-- The arrow's place, also the flight bar's while the arrow is off (FlightBar; no module switch since 0.89.3).
	enabled = function() return db ~= nil and (db.arrow == true or db.flightBar == true) end,
	frame = function() return arrow end,
	sample = function(on)
		if not arrow then return end
		if on and not arrow:IsShown() then
			arrowSample = true
			arrow.title:SetText("Arrow")
			arrow.distance:SetText("")
			arrow.step:SetText("")
			arrow.texture:SetRotation(0)
			arrow.texture:SetVertexColor(0.85, 0.85, 0.6)
			arrow.texture:SetAlpha(1)
			arrow:Show()
		elseif not on and arrowSample then
			arrowSample = false
			if not target then arrow:Hide() end
		end
	end,
	save = function()
		if not (db and arrow) then return end
		local left, top, width = arrow:GetLeft(), arrow:GetTop(), arrow:GetWidth()
		if not (left and top and width) then return end
		local column, x = ns.ScreenColumn(left, width)
		db.arrowPoint = { x, top - UIParent:GetHeight(), column }
		LayoutArrow()
	end,
	reset = function()
		if not db then return end
		db.arrowPoint = false
		if arrow then LayoutArrow() end
	end,
	apply = function() if db and arrow then LayoutArrow() end end,
})

local function FlightOptionOn(settings) return settings.flightBar end
local function RareOn(settings) return settings.rareMode ~= "off" end -- Rare mobs' rows (0.89.3: no module switch)
-- The target button, the alert, the skull and the nameplates serve a rare picked on the map and a Hunter pets beast
-- (its click sets the arrow): on with Rare mobs or the arrow (Rares.lua ButtonOn / Tracker.Track). A field, not a local
-- (written when the main chunk was at Lua's 200-locals limit).
function Nav.TrackOn(settings) return settings.rareMode ~= "off" or settings.arrow == true end
-- The nearby alert's range and sound serve Books nearby and the Sleeping Bag's Step nearby (LibraryBooks.lua NearbyCheck,
-- SleepingBag.lua): on while either alert is (audit 2026-10-18: they were locked for a bag player with books off).
function Nav.NearbyOn(settings)
	return (settings.books ~= false and settings.booksNearby == true) or (settings.sleepingBag ~= false and settings.bagNearby == true)
end

ns.modules[MODULE_ID].page = {
	footer = "Click a rare on the map for its path, the arrow and a target button  ·  Shift-drag the button to move it",
	sections = {
		-- The arrow and its markers in one section, packed (options v3). Since 0.89.3 the arrow's own switch leads it (the
		-- page has no module switch).
		{ title = "Arrow and markers", rows = {
			{ "arrow" },
			{ "arrowSize", "pinSize" },
			{ "arrowLocked", "followWaypoint" },
			{ "followQuest" },
			{ "corpseArrow", "hearthMinutes" },
			{ "Nearest flight master" },
		}, options = {
			{ key = "arrow", label = "Arrow", type = "check", tip = "A waypoint arrow that leads you anywhere: click a pin on the map, a book, a quest, a trainer. Right-click it to stop." },
			{ key = "arrowSize", label = "Arrow size", type = "slider", min = 24, max = 96, step = 4, dependsOn = "arrow" },
			{ key = "pinSize", label = "Icon size", type = "slider", min = 10, max = 32, step = 1, tip = "The icons on the map, at their size close in: zoomed out they are smaller. What the map shows is chosen with the SpookieUI button on the map itself." },
			{ key = "arrowLocked", label = "Locked in place", type = "check", dependsOn = "arrow", tip = "Otherwise it can be dragged. Right-click stops it." },
			{ key = "followWaypoint", label = "Follow map pins", type = "check", dependsOn = "arrow", tip = "A Ctrl-click on the world map sets the game's own pin; the arrow points at it." },
			{ key = "followQuest", label = "Follow the tracked quest", type = "check", dependsOn = "arrow",
				tip = "The arrow follows the quest you track: its next place, then the hand-in. Something you pick later keeps the arrow until you track a quest again." },
			{ key = "corpseArrow", label = "To your corpse", type = "choice", dependsOn = "arrow", tip = "When you are dead: the arrow to your corpse.", choices = {
				{ value = "ask", label = "Ask" }, { value = "always", label = "Always" }, { value = "never", label = "Never" } } },
			{ key = "hearthMinutes", label = "Hearthstone if it saves", type = "slider", min = 1, max = 30, step = 1, unit = " min", dependsOn = "arrow",
				tip = "The arrow's route suggests your Hearthstone only when it is at least this many minutes faster than the best way without it (it has a 1 hour cooldown)." },
			{ label = "Nearest flight master", type = "button", text = "Go", dependsOn = "arrow", onClick = Guard(function() Kit.NearestFlightMaster() end) },
		} },
		-- The route line's look is on the Route page (Route.lua, 0.91.16: the user asked for it there).
		-- 0.99.116, map unify (docs/mockups/map-unify/SPEC.md section 4, the user 2026-11-15: "..."): the map's own rows in four short sections - Map, Look, Markers, Minimap - and one folded "More map
		-- settings" list. What the map shows is chosen with the Show on the map button on the map itself (MapRail.lua).
		-- A merged row (Unexplored, Zone levels, Marker size, the on / off switch) is a SpookieUI setting that is also
		-- written to SpookieUI Map's settings through its bridge (OpenMapAPI.Spookie, Nav.MapSettings below); OpenMap's
		-- own rows write OpenMap's settings, out of combat only. Cut (SPEC "Every setting's home"): Places on the map and
		-- Spirit healers (their switches stay on the Modules page), Spirit healers on zone / continent maps, the
		-- "Opens at" choice (the map opens centred on you: the user's decision 5).
		{ title = "Map", search = "openmap open map seamless stitched zoom caves friends companion folder spookieui_map map size window scale move movable safe interface action failed", rows = {
			{ "SpookieUI Map" },
			{ "With OpenMap installed" },
			{ "Map window" },
			{ "Map size" },
		}, options = {
			{ label = "SpookieUI Map", type = "choice",
				choices = { { value = "on", label = "On" }, { value = "off", label = "Off" } },
				get = function() return (ns.MapCompanion and ns.MapCompanion.On()) and "on" or "off" end,
				set = function(value) if ns.MapCompanion then ns.MapCompanion.SetOn(value == "on") end end,
				enabledIf = function() return ns.MapCompanion and ns.MapCompanion.Installed() or false end,
				note = function() return ns.MapCompanion and ns.MapCompanion.Status() end, noteColor = "faint",
				tip = "OpenMap's seamless world map, in the SpookieUI_Map folder beside SpookieUI: every zone stitched together, smooth zoom, caves, friends on the map. Off keeps the game's own map with SpookieUI's markers. A change asks for one click to reload the interface." },
			{ label = "With OpenMap installed", type = "choice",
				choices = { { value = "ask", label = "Ask" }, { value = "ours", label = "SpookieUI Map" }, { value = "openmap", label = "OpenMap" } },
				get = function() return ns.MapCompanion and ns.MapCompanion.Choice() or "ask" end,
				set = function(value) if ns.MapCompanion then ns.MapCompanion.SetChoice(value) end end,
				enabledIf = function() return ns.MapCompanion and ns.MapCompanion.Installed() or false end,
				rowShownIf = function() return ns.MapCompanion and ns.MapCompanion.Exists(ns.MapCompanion.OPENMAP) or false end,
				tip = "Which map is used while the OpenMap addon is installed too; only one of the two can run. Ask: you are asked when both are on." },
			-- (2026-12-16, MapSurface.lua's one switch: the own view, or the old way)
			{ label = "Map window", type = "choice",
				choices = { { value = "safe", label = "Safe" }, { value = "movable", label = "Movable" } },
				get = function() return (ns.MapCompanion and ns.MapCompanion.Movable()) and "movable" or "safe" end,
				set = function(value) if ns.MapCompanion then ns.MapCompanion.SetMovable(value == "movable") end end,
				enabledIf = function() return Nav.MapSettings.Ready() end, hint = "With SpookieUI Map",
				tip = "Safe: the window stays where the game puts it. Movable: drag and size the window yourself, but the game can say \"Interface action failed\" when the map opens in battlegrounds and dungeons. A change asks for one click to reload the interface." },
			{ label = "Map size", type = "slider", min = 50, max = 160, step = 5, unit = "%",
				get = function() return Nav.MapSettings.Percent("windowScale", 100) end,
				set = function(value) Nav.MapSettings.SetPercent("windowScale", value) end,
				enabledIf = function() return Nav.MapSettings.Ready() and not Nav.MapSettings.OwnView() end, hint = "With Map window: Movable",
				tip = "The size of the world map window with SpookieUI Map." },
		} },
		{ title = "Look", search = "reveal map fog explored unexplored areas darkness brightness zone level range levels recommended coordinates coords", rows = {
			{ "Unexplored", "mapRevealDarkness" },
			{ "Brightness" },
			{ "zoneLevels", "Coordinates" },
		}, options = {
			{ label = "Unexplored", type = "choice",
				choices = { { value = "show", label = "Show" }, { value = "darken", label = "Darken" }, { value = "hide", label = "Hide" } },
				get = function(settings) return Nav.MapSettings.Unexplored(settings) end,
				set = function(value) Nav.MapSettings.SetUnexplored(value) end,
				tip = "The parts of a zone you have not explored yet: shown, shown darker (on the game's map), or hidden as the game does." },
			{ key = "mapRevealDarkness", label = "Darkness", type = "slider", min = 5, max = 100, step = 5, unit = "%",
				enabledIf = function(settings) settings = settings or db or {} return settings.mapReveal == true and (tonumber(settings.mapRevealDarkness) or 0) > 0 end,
				set = function(value) ns.SetOption(MODULE_ID, "mapRevealDarkness", value) Nav.MapSettings.Push() end,
				tip = "How much darker the unexplored parts are." },
			{ label = "Brightness", type = "slider", min = 25, max = 100, step = 5, unit = "%",
				get = function() return Nav.MapSettings.Percent("brightness", 100) end,
				set = function(value) Nav.MapSettings.SetPercent("brightness", value) end,
				enabledIf = function() return Nav.MapSettings.Ready() end, hint = "With SpookieUI Map",
				tip = "The map art's brightness on SpookieUI Map." },
			{ key = "zoneLevels", label = "Zone levels", type = "check", tip = "The level range after a zone name when you hover it on the map, colored like quests: red is too high for you, yellow is your level, green is below you. ~ marks an estimate." },
			{ label = "Coordinates", type = "check",
				get = function() return Nav.MapSettings.Get("coords") == true end,
				set = function(value) Nav.MapSettings.Set("coords", value and true or false) end,
				enabledIf = function() return Nav.MapSettings.Ready() end, hint = "With SpookieUI Map",
				tip = "The pointer's and your coordinates on SpookieUI Map." },
		} },
		{ title = "Markers", search = "icon size marker size pins icons trainers mine all yours off class profession share where you are friends location", rows = {
			{ "pinSize" },
			{ "classTrainers" },
			{ "professionTrainers" },
			{ "Share where you are" },
		}, options = {
			{ key = "pinSize", label = "Icon size", type = "slider", min = 10, max = 32, step = 1,
				set = function(value) ns.SetOption(MODULE_ID, "pinSize", value) Nav.MapSettings.Push() Nav.RefreshLooks() end,
				tip = "Every icon on the map, SpookieUI's and SpookieUI Map's, at its size close in: zoomed out they are smaller. What the map shows is chosen with the Show on the map button on the map itself." },
			-- 0.99.158: one choice per group (Places.lua's scopes); the map's Show tile switches the same key
			{ key = "classTrainers", label = "Class trainers", type = "choice",
				choices = { { value = "off", label = "Off" }, { value = "mine", label = "Mine" }, { value = "all", label = "All" } },
				tip = "Class trainers on the map: off, your class's only, or every class's. The Show on the map tile turns them off and on; right-click it for Mine or All." },
			{ key = "professionTrainers", label = "Profession trainers", type = "choice",
				choices = { { value = "off", label = "Off" }, { value = "mine", label = "Mine" }, { value = "all", label = "All" } },
				tip = "Profession trainers on the map: off, only those of your professions, or every one. The Show on the map tile turns them off and on; right-click it for Mine or All." },
			{ label = "Share where you are", type = "check",
				get = function() return Nav.MapSettings.Get("friendsShare") == true end,
				set = function(value) Nav.MapSettings.Set("friendsShare", value and true or false) end,
				enabledIf = function() return Nav.MapSettings.Ready() end, hint = "With SpookieUI Map",
				tip = "Friends and guild members with SpookieUI Map or OpenMap see you on their map, and you see them. Off: nobody sees where you are." },
		} },
		{ title = "Minimap", search = "minimap mailbox mail spirit healer graveyard pins library books sleeping bag quest givers locked quests", rows = {
			{ "minimapMail", "minimapHealers" }, { "availableQuestsMinimap", "lockedQuestsMinimap" }, { "minimapBooks", "bagMinimap" } }, options = {
			{ key = "minimapMail", label = "Mailboxes", type = "check", tip = "Mailboxes near you on the minimap. Redrawn only while you move." },
			{ key = "minimapHealers", label = "Spirit healers", type = "check", dependsOn = "healers", tip = "Graveyards near you on the minimap. Redrawn only while you move." },
			{ key = "availableQuestsMinimap", label = "Quest givers", type = "check", dependsOn = "availableQuests",
				enabledIf = function(settings) return (settings or db or {}).availableQuests == true and not (ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded()) end,
				tip = "Quest givers with a quest you can take now, near you on the minimap. Hidden past its edge and in instances." },
			-- 0.99.119 (Modules/Guide/LockedQuests.lua; SPEC section 6): its own check, beside Quest givers; the map's switch
			-- is the Show on the map tile. Questie loaded: greyed, as Quest givers.
			{ key = "lockedQuestsMinimap", label = "Locked quests", type = "check",
				enabledIf = function() return not (ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded()) end,
				tip = "Givers of quests you can take after other quests. Hover one for the way." },
			{ key = "minimapBooks", label = "Library Books", type = "check", dependsOn = "books", tip = "The library books on your way near you on the minimap; the next one larger, the one the arrow points at with its ring, a book you picked up as a small tick. Held at the rim when just past it. Click: guide me. Redrawn only while you move." },
			{ key = "bagMinimap", label = "Sleeping Bag", type = "check", dependsOn = "sleepingBag", tip = "The step you are on, on the minimap while you follow the chain (in the objective tracker, or with the arrow on it). Held at the rim when far." },
		} },
		-- More map settings (SPEC section 4): one folded line with its count; opened, SpookieUI Map's version line, SpookieUI's
		-- three leftovers and OpenMap's own rows, generated from its settings table (Nav.MapSettings.AddMore at login).
		{ title = "More map settings", search = "more map settings openmap options advanced riding trainers weapon masters graveyards other faction", rows = {
			{ "More map settings" },
			{ "Map version", "Credits" },
			{ "places", "healers" },
			{ "Riding trainers", "Weapon masters" },
			{ "healerOtherFaction" },
		}, options = {
			{ label = "More map settings", type = "choice", choices = { { value = "hide", label = "Hide" }, { value = "show", label = "Show" } },
				get = function(settings) return (settings or db or {}).mapMoreOpen and "show" or "hide" end,
				set = function(value) ns.SetOption(MODULE_ID, "mapMoreOpen", value == "show") end,
				note = function() return Nav.MapSettings.MoreCount() end, noteColor = "faint" },
			{ label = "Map version", type = "button", text = "What's new", note = function() return Nav.MapSettings.VersionLine() end, noteColor = "faint",
				rowShownIf = function(settings) return (settings or db or {}).mapMoreOpen == true and Nav.MapSettings.Ready() end,
				onClick = Guard(function() Nav.MapSettings.Run("news") end) },
			{ label = "Credits", type = "button", text = "Credits", onClick = Guard(function() Nav.MapSettings.Run("credits") end) },
			{ key = "places", label = "Places on the map", type = "check", rowShownIf = function(settings) return (settings or db or {}).mapMoreOpen == true end, tip = "Innkeepers, vendors, trainers, flight masters, zone exits, boats and dungeon entrances on the world map. Which kinds is chosen with the Show on the map button on the map itself; with the arrow on, a click leads you there.",
				-- Turned on (here or by its tile): the zone exits' and the boats' layers with it, as Spirit healers does below -
				-- a fresh install (neutral) keeps those two layers off, so the switch alone would not show what the tip lists.
				set = function(value)
					local layersShown = db and db.layers
					if value and type(layersShown) == "table" then
						if layersShown.zoneExits == false then layersShown.zoneExits = true end
						if layersShown.rides == false then layersShown.rides = true end
					end
					ns.SetOption(MODULE_ID, "places", value and true or false)
				end },
			{ key = "healers", label = "Spirit healers", type = "check", rowShownIf = function(settings) return (settings or db or {}).mapMoreOpen == true end, tip = "Graveyards on the world map, and on the minimap when it is ticked under Minimap.",
				-- Turned on (here or by its tile, Features.lua writes through this row): the map's own graveyard layer with it -
				-- a fresh install (neutral) keeps that layer off, so the switch alone would show nothing on the map.
				set = function(value)
					local layersShown = db and db.layers
					if value and type(layersShown) == "table" and layersShown.spiritHealers == false then layersShown.spiritHealers = true end
					ns.SetOption(MODULE_ID, "healers", value and true or false)
				end },
			{ label = "Riding trainers", type = "check", rowShownIf = function(settings) return (settings or db or {}).mapMoreOpen == true end, get = function() return Nav.LayerShown("riding") end, set = function(value) Nav.SetLayerShown("riding", value) end,
				tip = "Riding trainers on the map." },
			{ label = "Weapon masters", type = "check", get = function() return Nav.LayerShown("weaponmaster") end, set = function(value) Nav.SetLayerShown("weaponmaster", value) end,
				tip = "Weapon masters on the map." },
			{ key = "healerOtherFaction", label = "Other faction's graveyards", type = "choice", dependsOn = "healers",
				rowShownIf = function(settings) return (settings or db or {}).mapMoreOpen == true end,
				tip = "Graveyards only the other faction is sent to, on the world map and the minimap alike. Graveyards both sides use always show.",
				choices = { { value = "hide", label = "Hide" }, { value = "show", label = "Show" } } },
		} },
		-- 0.99.61 (Modules/Guide/AvailableQuests.lua, docs/mockups/available-quests.html). With Questie loaded SpookieUI
		-- steps aside: the row greyed, the note says why. (0.99.116: its minimap row is in the Minimap section.)
		{ title = "Available quests", search = "available quests quest givers exclamation mark pickup questie npc map", rows = { { "availableQuests" }, { "holidayQuests" } }, options = {
			{ key = "availableQuests", label = "Available quests", type = "check",
				enabledIf = function() return not (ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded()) end,
				note = function() if ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded() then return "Another quest addon is on" end end, noteColor = "attention",
				tip = "A \"!\" at every quest giver whose quest you can take now, on zone and city maps: yellow, gray when far below your level, blue for daily and repeatable quests. Click a giver: guide me." },
			{ key = "holidayQuests", label = "Holiday quests", type = "check", dependsOn = "availableQuests",
				enabledIf = function(settings) return (settings or db or {}).availableQuests == true and not (ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded()) end,
				tip = "Quests of a holiday while it runs, with its small picture at the \"!\". Point at a giver: the holiday and its last day." },
		} },
		-- Library Books and, beside it, the Sleeping Bag (wave 10, docs/mockups/wave10.html "5. Options"), after the Minimap
		-- section (wave 1: the minimap pins, Modules/Guide/MapExtras.lua, the books' and the bag's pins).
		{ title = "Library Books", search = "library books nearby alert sound tracker zone next route plan order", rows = {
			{ "books" }, { "booksNearby" }, { "booksNearbyRange" }, { "booksNearbySound" }, { "booksTracker" }, { "booksTrackerPlace" },
			{ "booksTrackerScale" }, { "booksSmartRoute" },
		}, options = {
			-- 0.89.4 (Task 20): the books' own switch leads the section (they no longer follow the arrow).
			{ key = "books", label = "Library Books board", type = "check", tip = "Find WoW Forever's library books: the board (/books), its route and tier rewards, the map pins, the tracker, the minimap, the nearby alert and the books' tooltip lines. Guide me needs the arrow." },
			{ key = "booksNearby", label = "Books nearby", type = "check", dependsOn = "books", tip = "A sound and one chat line when a library book you still need is close, in the zone you are in. Once per book until you have been half as far again away." },
			{ key = "booksNearbyRange", label = "Within", type = "slider", min = 20, max = 100, step = 5, unit = " yd", enabledIf = Nav.NearbyOn,
				tip = "How near a book, or the Sleeping Bag's next step, must be for its alert, in yards." },
			{ key = "booksNearbySound", label = "Sound", type = "select", width = 120, enabledIf = Nav.NearbyOn, tip = "For books nearby and the Sleeping Bag's step nearby.",
				choices = function() return ns.LibraryBooks and ns.LibraryBooks.SOUNDS or {} end,
				preview = function() if ns.LibraryBooks and ns.LibraryBooks.PlayNearbySound then ns.LibraryBooks.PlayNearbySound() end end },
			{ key = "booksTracker", label = "Tracker", type = "choice", dependsOn = "books", tip = "Next: the next book and the books to hand in. This zone: every book of the zone you are in, while one is left; its x hides it until the next zone.",
				choices = { { value = "off", label = "Off" }, { value = "next", label = "Next" }, { value = "zone", label = "This zone" } } },
			{ key = "booksTrackerPlace", label = "Position", type = "choice", dependsOn = "booksTracker", dependsOff = "off", enabledIf = function(db) return db.books ~= false and db.booksTracker ~= "off" end,
				choices = { { value = "dock", label = "Under the quest tracker" }, { value = "free", label = "Free" } },
				tip = "Under the quest tracker: right under the last quest of the game's tracker, in line with it, hidden while you fold that tracker. Free: where you drag its header to; a drag away from the quests makes it Free." },
			-- 0.99.112 (LibraryBooksTracker.lua PlaceTracker): only while Free - docked it lines up with the game's quests
			{ key = "booksTrackerScale", label = "Tracker size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				enabledIf = function(db) return db.books ~= false and db.booksTracker ~= "off" and db.booksTrackerPlace == "free" end,
				tip = "How big the tracker is while it is Free; it grows and shrinks from its own corner. Under the quest tracker it keeps the quests' size and width." },
			{ key = "booksSmartRoute", label = "Route from where you are", type = "check", dependsOn = "books",
				tip = "The board picks the books still needed by travel time from where you stand and by how far their zone's mobs are above your level (other-faction towns count as far above), and orders them. Off: the fixed route, Undercity or Stormwind first." },
		} },
		{ title = "Sleeping Bag", side = true, search = "sleeping bag cozy well rested camp campfire hidden chain secret quest tracker pins nearby", rows = {
			{ "sleepingBag" }, { "bagTracker" }, { "bagTrackerPlace" }, { "bagTrackerScale" }, { "bagPins" }, { "bagNearby" },
		}, options = {
			-- 0.89.4 (Task 20): the guide's own switch (it no longer follows the arrow, nor needs the books).
			{ key = "sleepingBag", label = "Sleeping Bag guide", type = "check", tip = "A guide to the hidden Cozy Sleeping Bag chain: its tab on the Library Books board (/books bag), the tracker, the map pins, the minimap and the step-nearby alert. Guide me needs the arrow." },
			{ key = "bagTracker", label = "Quest tracker", type = "check", dependsOn = "sleepingBag",
				tip = "While the chain is under way: the step to click next, where, and step N of 7, under the game's quests. Click it for the arrow." },
			{ key = "bagTrackerPlace", label = "Position", type = "choice", dependsOn = "bagTracker", enabledIf = function(db) return db.sleepingBag ~= false and db.bagTracker == true end,
				choices = { { value = "dock", label = "Under the books" }, { value = "free", label = "Free" } },
				tip = "Under the books: right under the Library Books block, or under the quests when that is off. Free: where you drag its header." },
			-- 0.99.112 (SleepingBag.lua PlaceTracker): only while Free, as the books' tracker size
			{ key = "bagTrackerScale", label = "Tracker size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				enabledIf = function(db) return db.sleepingBag ~= false and db.bagTracker == true and db.bagTrackerPlace == "free" end,
				tip = "How big the tracker is while it is Free; it grows and shrinks from its own corner. Under the books it keeps the quests' size and width." },
			{ key = "bagPins", label = "Pins", type = "choice", dependsOn = "sleepingBag", tip = "Numbered pins on the world map. Same as the map button's menu.",
				choices = { { value = "off", label = "Off" }, { value = "next", label = "Next step" }, { value = "all", label = "All steps" } } },
			{ key = "bagNearby", label = "Step nearby", type = "check", dependsOn = "sleepingBag",
				tip = "A sound and one chat line when the next step is close. Uses Library Books' range and sound." },
		} },
		-- Rare mobs (docs/mockups/rare-map.html): the same choice as the map button's menu. "Tameable" for hunters only.
		{ title = "Rare mobs", search = "rare elite silver star tameable beasts target button respawn alert found sound flash taskbar skull mark raid target nameplates pin size opacity transparent alpha spawn points patrol ring npc quest giver trainer vendor innkeeper minimap edge rim faded", rows = {
			{ "rareMode" },
			{ "rarePinSize", "rareOpacity" },
			{ "rareMinimap", "rareMinimapOpacity" },
			{ "rareMinimapEdge" },
			{ "rareButton" },
			{ "rareButtonScale" },
			{ "npcButton", "npcDistance" },
			{ "npcMarker" },
			{ "rareAlert", "rareSound", "rareFlash", "rareToast" },
			{ "rareMark", "rareNameplates" },
		}, options = {
			{ key = "rareMode", label = "Rare mobs", type = "choice", tip = "Rare and rare elite mobs on the world map, with level, type and respawn time.",
				choices = select(2, UnitClass("player")) == "HUNTER"
					and { { value = "off", label = "Off" }, { value = "all", label = "All" }, { value = "tameable", label = "Tameable" } }
					or { { value = "off", label = "Off" }, { value = "all", label = "All" } } },
			{ key = "rarePinSize", label = "Rare pin size", type = "slider", min = 70, max = 150, step = 5, enabledIf = RareOn,
				tip = "The rare pins, in percent of their own size (which follows the marker size). The clicked rare's spawn point markers follow it." },
			{ key = "rareOpacity", label = "Rare marker opacity", type = "slider", min = 20, max = 100, step = 5, unit = "%", enabledIf = RareOn,
				tip = "How solid the rare markers are, in percent: every rare pin, and the clicked rare's spawn points, patrol and ring, all alike. 100 is fully solid." },
			{ key = "rareMinimap", label = "On the minimap", type = "check", enabledIf = RareOn,
				tip = "The rares near you on the minimap too, small and faded. The rare you clicked on the map also shows its other spawn points and its patrol there. Hover for its details, click to pick it as on the map. Hidden in instances." },
			{ key = "rareMinimapOpacity", label = "Minimap opacity", type = "slider", min = 20, max = 100, step = 5, unit = "%", dependsOn = "rareMinimap", enabledIf = RareOn,
				tip = "How solid the rares on the minimap are, in percent. 100 is fully solid." },
			{ key = "rareMinimapEdge", label = "Edge pins", type = "choice", dependsOn = "rareMinimap", enabledIf = RareOn,
				tip = "Rares just beyond the minimap's edge: held at the rim (smaller), pointing the way, or hidden until they are on the minimap.",
				choices = { { value = "rim", label = "Show at rim" }, { value = "hide", label = "Hide" } } },
			{ key = "rareButton", label = "Target button", type = "choice", enabledIf = Nav.TrackOn, tip = "A button that targets the rare you clicked on the map, or the beast you clicked on the Hunter pets page. Click it again and again until it is in range.",
				choices = { { value = "click", label = "On click" }, { value = "never", label = "Never" } },
				with = {
					{ label = "", type = "button", text = "Reset position", tip = "Back under the arrow. Shift-drag the button to move it.",
						onClick = Guard(function() if ns.Rares then ns.Rares.ResetPlace() end end) },
				} },
			-- 0.99.112 (Rares.lua Anchor; the move mode's element dialog shows the same setting)
			{ key = "rareButtonScale", label = "Target button size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				enabledIf = function(settings) return Nav.TrackOn(settings) and settings.rareButton ~= "never" end,
				tip = "How big the target button is. It grows and shrinks from its top left corner. Set out of combat: a change in a fight shows after it." },
			{ key = "npcButton", label = "Target button for quests and NPCs", type = "check", dependsOn = "arrow",
				tip = "When the arrow leads to an NPC (a quest giver, a trainer, a vendor, an innkeeper) the same button targets it once you are within the distance below, on foot. Hidden while flying or on a flight path, and gone when you arrive, walk away or the arrow changes. When the way leads to a flight path first, it targets the flight master there. No alert and no skull. While you follow a quest (the tracked quest the arrow points at), it targets that quest's mobs, the mobs that drop its items, and the NPC it goes back to once finished." },
			{ key = "npcMarker", label = "Mark the NPC", type = "select", width = 120, dependsOn = "npcButton",
				tip = "The target button also puts this marker on the arrow's NPC when you click it. If it is not in reach you are left with no target. In a raid only as leader or assistant.",
				choices = { { value = 0, label = "None" }, { value = 1, label = "Star" }, { value = 2, label = "Circle" },
					{ value = 3, label = "Diamond" }, { value = 4, label = "Triangle" }, { value = 5, label = "Moon" },
					{ value = 6, label = "Square" }, { value = 7, label = "Cross" }, { value = 8, label = "Skull" } } },
			{ key = "npcDistance", label = "NPC button distance", type = "slider", min = 40, max = 150, step = 5, dependsOn = "npcButton",
				tip = "How near (yards) an NPC on the arrow must be for its target button. The game only targets NPCs it has loaded: about 100 yards out in the world, less in towns, so beyond that the button can show before it works." },
			{ key = "rareAlert", label = "Alert when found", type = "check", enabledIf = Nav.TrackOn,
				tip = "When the rare you clicked on the map, or a beast you clicked on the Hunter pets page, comes into sight (its nameplate, your target, the mouse, your group's targets): once per spawn." },
			{ key = "rareSound", label = "Sound", type = "check", dependsOn = "rareAlert", enabledIf = Nav.TrackOn, tip = "The raid warning sound, on the master channel." },
			{ key = "rareFlash", label = "Flash taskbar", type = "check", dependsOn = "rareAlert", enabledIf = Nav.TrackOn, tip = "The game's taskbar icon flashes while the game is in the background." },
			{ key = "rareToast", label = "Name on screen", type = "check", dependsOn = "rareAlert", enabledIf = Nav.TrackOn, tip = "Its name and level at the top of the screen for a few seconds." },
			{ key = "rareMark", label = "Mark with skull", type = "check",
				-- Only a click may mark on Forever (Rares.lua MacroFor): with the target button at Never there is nothing to mark with.
				enabledIf = function(settings) return Nav.TrackOn(settings) and settings.rareButton ~= "never" end,
				tip = "A click on the target button also puts a skull on the rare (or the Hunter pets beast). Only through the button: the game lets an addon mark only on a click. If it is not in reach you are left with no target. In a raid only as leader or assistant." },
			{ key = "rareNameplates", label = "Turn on enemy nameplates while tracking", type = "check", enabledIf = Nav.TrackOn,
				tip = "Nameplates are how the rare is found from afar. Turned on while a rare or a Hunter pets beast is tracked (out of combat), your own setting comes back after." },
		} },
		{ title = "Arrow text", search = "arrow font title distance", rows = {
			{ "arrowFont" },
		}, options = {
			{ key = "arrowFont", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "arrow",
				tip = "For the place, the distance and the step under the arrow; the size is the place's, the lines under it are one and two points smaller. None draws a soft shadow instead of an outline.",
				with = {
					{ key = "arrowFontSize", label = "Size", type = "slider", min = 8, max = 20, step = 0.5, dependsOn = "arrow" },
					{ key = "arrowOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "arrow" },
				} },
		} },
		-- The flight master's map (Modules/Guide/TaxiHighlight.lua).
		{ title = "Flight map", search = "flight master taxi map destination highlight glow route fly", rows = {
			{ "taxiHighlight" },
		}, options = {
			{ key = "taxiHighlight", label = "Highlight the flight destination", type = "check",
				-- The destination comes from the arrow's planned route (TaxiHighlight.lua Destination): the arrow and Route's switch.
				enabledIf = function(settings) local route = ns.GetDB("route") return settings.arrow == true and route ~= nil and route.enabled ~= false end,
				tip = "When the arrow's route says to fly, the flight master's map marks where to with a soft glow and a faint line along the way." },
		} },
		-- The flight bar's look, whole (show / what / font / size / outline / placement), in one section.
		{ title = "Flight bar", search = "flight path taxi timer arrival duration", rows = {
			{ "flightBar", "flightText" },
			{ "flightFont" },
			{ "flightTextPlace", "flightWidth" },
		}, options = {
			{ key = "flightBar", label = "Time to arrival on flights", type = "check", tip = "A bar under the arrow while you are on a flight path; with the arrow off, where the arrow would be. Times come from your own flights first, then from times measured on Forever, then from Classic and the game's own flight paths (marked ~). A long name widens the bar. Test mode shows a sample flight. Without a target of your own the arrow points at the landing flight master meanwhile." },
			{ key = "flightText", label = "Text", type = "choice", enabledIf = FlightOptionOn, choices = {
				{ value = "full", label = "X  0:44" }, { value = "time", label = "0:44" } } },
			{ key = "flightFont", label = "Font", type = "select", width = 120, choices = Style.GetFonts, enabledIf = FlightOptionOn,
				tip = "The engine draws two outline widths and nothing in between. None draws a soft shadow instead.",
				with = {
					{ key = "flightFontSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, enabledIf = FlightOptionOn },
					{ key = "flightOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, enabledIf = FlightOptionOn },
				} },
			{ key = "flightTextPlace", label = "Text position", type = "choice", enabledIf = FlightOptionOn, choices = {
				-- the saved values keep their old names (0.99.371: "under" is the line over the bar, "inside" the plate)
				{ value = "under", label = "Over the bar" }, { value = "inside", label = "On a plate" } } },
			{ key = "flightWidth", label = "Bar width", type = "slider", min = 80, max = 320, step = 10, enabledIf = FlightOptionOn },
		} },
	},
}
Nav.ArrowForTest = function() return arrow end -- docs/harness/run.lua

-- A place kept as its top centre from the left edge (before 0.99.1) to its column (Core.lua ns.FitOldPlaces).
table.insert(ns.PlaceFits, { module = MODULE_ID, key = "arrowPoint", fit = function(value, settings, screen)
	if not (type(value) == "table" and value[3] == nil and ns.PlaceNumber(value[1]) and ns.PlaceNumber(value[2])) then return nil end
	if value[1] == 0 and value[2] == 0 then return nil end -- the old default mark (OnEnable)
	local width = ArrowWidth(settings)
	local column, x = ns.ScreenColumn(value[1] - width / 2, width, screen)
	return { x, value[2], column }
end })
