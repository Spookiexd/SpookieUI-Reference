-- Guide > Map and arrow > Route line (docs/mockups/route-line.html; style A since 2026-11-15,
-- docs/mockups/polish-1115/SPEC.md "Route line", the user: "..."): a line from you to the
-- arrow's target along the way the arrow plans, on the world map and on the minimap.
--
-- Legs: walking as ONE solid Line per leg (core in the route colour with a dark rim, RouteLine.tga) over a soft glow
-- Line (RouteHalo.tga, ADD); flights as a thin pale arc from flight master to flight master (a quadratic curve bulging
-- to the north, cut into ARC_PIECES Lines between world points; a flight with stops one arc per hop; on board, the hop
-- you fly is a curve of its own from you to its end, drawn again as you move); boats and zeppelins thin, pale and
-- straight; elevators, transporters, portals and the Hearthstone no line (their step pin stays and the line starts
-- again where they put you). Legs done stay at 30 %. Thickness is screen units: the same at every zoom. The line stops
-- KEEP_YOU_MAP (the minimap: KEEP_YOU) short of you, KEEP_STEP short of a step pin and KEEP_TARGET outside the guided
-- pin's ring. No line on Blizzard's Azeroth map. The minimap shows the leg you are on, from you to the rim, a little
-- thinner, clipped to its round edge and fading over its last 14 units; it never moves on its own. While RestedXP
-- Guides' arrow shows, no line at all (it steps aside with our arrow, GuideShown).
--
-- Nothing of Blizzard's is written: the world map's Lines are on a frame of ours on the surface's holder (at
-- Nav.MapLevel("line")), their two ends hanging from world anchors (MapSurface.lua); the minimap's on an unnamed frame
-- of ours on the minimap (rulebook 8). A texture filter only on our own Media files (never on Blizzard's art: the
-- 0.99.123 crash).
--
-- When it runs: the world map's line is laid with the pins (map change, a new target, a refresh) and looked at every
-- REDRAW_EVERY seconds while the map is open - laid again only when you moved or the route went on. A zoom or a pan
-- moves nothing in Lua: the engine moves the anchors and every Line with them; per frame only the pieces at each leg's
-- two ends are fitted to its gaps - hidden inside one, cut where one starts (a few multiplications; a Line's end hung
-- again only when its cut changed, zoomed out on an arc). The minimap's the
-- same, while the arrow has a target.
--
-- Motion (DESIGN.md 3, "Ambient"): the passing light. A soft glow runs from you to the target at a constant speed on
-- screen (about LIGHT_SPEED units a second, the pass between LIGHT_MIN and LIGHT_MAX seconds), then the ring takes it
-- in (360 ms) and everything rests LIGHT_REST seconds with nothing running. A new target's line fades in. In combat and
-- with Reduce motion: the still line, no light, no fade. Nothing on the minimap animates.

local _, ns = ...

local Nav = ns.Nav
local RL = {}
ns.RouteLine = RL

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("route line")

local MAP_MEDIA = ns.Style.MEDIA .. "Map\\"
local LINE_FILE = MAP_MEDIA .. "RouteLine.tga"   -- a white core with a dark rim (docs/make-route-line.js)
local HALO_FILE = MAP_MEDIA .. "RouteHalo.tga"   -- the soft glow under a walking leg
local GLOW_FILE = MAP_MEDIA .. "RouteGlow.tga"   -- the light's head
local CORE_FILL = 3.5 / 2                        -- RouteLine.tga drawn 3.5 thick for a core of 2 (its rim ~0.75 a side)

-- The core's thickness by the Thickness setting (screen units; the Size setting scales it). Flights, boats and
-- zeppelins: FLY_CORE of it, FLY_TINT toward white, FLY_ALPHA of the walk's alpha. The glow: GLOW_WIDTH x the core.
local THICK = { thin = 1.5, normal = 2, thick = 3 }
local FLY_CORE, FLY_TINT, FLY_ALPHA = 0.75, 0.45, 0.8 / 0.9
local GLOW_WIDTH, GLOW_ALPHA = 4, 0.18
local ARC_PIECES, ARC_BULGE = 16, 0.18            -- a flight's arc: Lines per hop; the control point off the chord's middle
local SOLID_LEN = 6                               -- the minimap: pieces this long, end to end (the rim fade over them)
local MINIMAP_CAP = 40
local RIM_FADE, NEAR_FADE = 14, 12
local KEEP_TARGET, KEEP_STEP, KEEP_YOU = 3, 7, 9  -- clear of the ring, a step pin, you (the minimap's arrow)
-- The world map's arrow is bigger: Blizzard's player pin is 27 units (GroupMembersDataProvider.lua unitPinSizes.player),
-- OpenMap's own 28 (SpookieUI_Map/Map/Stitch.lua); at 9 the line ran under its tail (report 20261117-141454).
local KEEP_YOU_MAP = 14
local DONE_ALPHA = 0.3
local restAlpha = 0.8 -- the core's alpha (routeOpacity), from RL.Refresh
local MINIMAP_SIZE = 0.85
local REDRAW_EVERY = 0.2

RL.MOTION = "light"
local LIGHT_SPEED, LIGHT_MIN, LIGHT_MAX = 110, 1.2, 4.0 -- units a second along the line; the pass's shortest and longest
local LIGHT_FIRST, LIGHT_REST, BREATH = 0.6, 3.5, 0.36  -- after the map opens / between passes / the ring taking it in
local LIGHT_GLOW, GLOW_SIZE = 0.35, 26
local FADE_IN = 0.28 -- a new target's line fading in

RL.stats = { mapDraws = 0, miniDraws = 0, moved = 0, made = 0, lightFrames = 0, lines = 0 }
local stats = RL.stats

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end

local function Where()
	local db = Settings()
	-- The arrow on and its route planner (Route.lua) on: the line follows the route the arrow plans (0.89.3).
	local route = ns.GetDB("route")
	if not (db and db.arrow and route and route.enabled ~= false) then return "off" end
	return db.routeLine or "off"
end
local function MapOn() local w = Where() return w == "map" or w == "both" end
local function MiniOn() local w = Where() return w == "minimap" or w == "both" end

-- RestedXP Guides' arrow shows (Navigation.lua's RXP.Shown): the line steps aside with our arrow, on the map and the
-- minimap, and comes back as it goes (report 20261117-144506: our arrow had stepped aside for RestedXP's, but the line
-- still led to our own target - two ways shown, "..."). Only the line: the guided pin is the map's.
local function GuideShown() return Nav.GuideArrowShown ~= nil and Nav.GuideArrowShown() == true end
-- A line to draw: a target, and no other guide's arrow up.
local function HasLine() return Nav.GetTarget() ~= nil and not GuideShown() end

local function Color() return Nav.RouteColor and Nav.RouteColor() or { 1, 0.82, 0 } end

-- A leg's colour: the route colour for walking, FLY_TINT of the way to white for a ride.
local pale = {}
local function KindColor(kind)
	local c = Color()
	if kind == "walk" then return c end
	pale[1], pale[2], pale[3] = c[1] + (1 - c[1]) * FLY_TINT, c[2] + (1 - c[2]) * FLY_TINT, c[3] + (1 - c[3]) * FLY_TINT
	return pale
end

local function Clamp(v) if v < 0 then return 0 elseif v > 1 then return 1 end return v end
local function EaseOut(t) return 1 - (1 - t) ^ 3 end

local function Still()
	return InCombatLockdown() or (ns.Motion and ns.Motion.reduced) or false
end

local Plain = ns.Plain

-- The core's thickness in screen units for a kind (the settings' Thickness and Size), before the minimap's factor.
local function Core(kind, db)
	local core = (THICK[db and db.routeThickness] or THICK.normal) * ((tonumber(db and db.routeSize) or 100) / 100)
	if kind ~= "walk" then core = core * FLY_CORE end
	return core
end

--------------------------------------------------------------------------------
-- The minimap's layout: segments -> pieces
--
-- A segment: { ax, ay (your end), bx, by (the far end), kind, done, current, keepB, key } in draw units, y down. view:
-- { k = screen units per draw unit, rect = { x0, y0, x1, y1 } or circle = { cx, cy, r }, edge = the fade where the view
-- cuts the line (screen units), size = a factor on the thickness, cap, inside = an optional test (x, y) -> whether a
-- piece there may show: a minimap's square corners }. A piece: { key, x, y, x2, y2, size, alpha, along, done }: a
-- solid piece SOLID_LEN long, end to end with the next (each its own alpha: the rim's fade).
--------------------------------------------------------------------------------

local scratch = {}

-- Pieces are kept by a number (no string made per piece and redraw): the segment's key (its leg and where it ends) times
-- KEY_SPAN plus the piece's count from that end.
local KEY_SPAN, KEY_PRIME = 2 ^ 20, 1000003
local function SegKey(index, north, west)
	return index * KEY_PRIME + (math.floor(north) * 7919 + math.floor(west)) % KEY_PRIME
end

-- One side of the clip (Liang-Barsky): p the direction's part across it, q the room to it. false: wholly outside.
local function ClipSide(p, q, d0, d1)
	if math.abs(p) < 1e-9 then
		if q < 0 then return false end
		return d0, d1
	end
	local r = q / p
	if p < 0 then return math.max(d0, r), d1 end
	return d0, math.min(d1, r)
end

-- The part of a segment from (bx, by) along (ux, uy) for L that lies in rect: distances d0, d1 from b, nil when none.
local function ClipRect(bx, by, ux, uy, L, rect)
	local d0, d1 = ClipSide(-ux, bx - rect[1], 0, L)
	if d0 then d0, d1 = ClipSide(ux, rect[3] - bx, d0, d1) end
	if d0 then d0, d1 = ClipSide(-uy, by - rect[2], d0, d1) end
	if d0 then d0, d1 = ClipSide(uy, rect[4] - by, d0, d1) end
	if not d0 or d1 <= d0 then return nil end
	return d0, d1
end

local function ClipCircle(bx, by, ux, uy, L, circle)
	local fx, fy = bx - circle[1], by - circle[2]
	local b2 = 2 * (fx * ux + fy * uy)
	local c = fx * fx + fy * fy - circle[3] * circle[3]
	local disc = b2 * b2 - 4 * c
	if disc <= 0 then return nil end
	local s = math.sqrt(disc)
	local d0, d1 = math.max(0, (-b2 - s) / 2), math.min(L, (-b2 + s) / 2)
	if d1 <= d0 then return nil end
	return d0, d1
end

-- Fills out (a list of piece tables, reused) and returns the count and the line's length from your end (draw units).
local function Layout(out, segs, view)
	local k = view.k
	local cap = view.cap or MINIMAP_CAP
	-- Pass 1: each segment clipped to the view and to what it keeps clear of; how many pieces that makes.
	local total, along0 = 0, 0
	local period = SOLID_LEN * (view.size or 1) / k
	for i, seg in ipairs(segs) do
		local s = scratch[i] or {}
		scratch[i] = s
		s.skip = true
		local dx, dy = seg.ax - seg.bx, seg.ay - seg.by
		local L = math.sqrt(dx * dx + dy * dy)
		if L >= 1 / k then
			local ux, uy = dx / L, dy / L -- from b toward a
			local d0, d1
			if view.circle then d0, d1 = ClipCircle(seg.bx, seg.by, ux, uy, L, view.circle)
			else d0, d1 = ClipRect(seg.bx, seg.by, ux, uy, L, view.rect) end
			if d0 then
				local from = math.max(d0, seg.keepB or 0)
				local to = math.min(d1, L - (seg.current and KEEP_YOU or KEEP_STEP) / k)
				s.skip, s.L, s.ux, s.uy, s.d0, s.d1, s.from, s.to = false, L, ux, uy, d0, d1, from, to
				s.size = Core(seg.kind, view.db) * (view.size or 1) / k
				s.along0 = along0
				if to > from then total = total + (to - from) / period end
			end
			if not seg.done then along0 = along0 + L end
		end
	end
	local mult = math.max(1, math.ceil(total / cap))
	-- Pass 2: the pieces, counted from each segment's far end, end to end.
	local n = 0
	local edge = (view.edge or RIM_FADE) / k
	for i, seg in ipairs(segs) do
		local s = scratch[i]
		if s and not s.skip and s.to > s.from then
			local clippedB, clippedA = s.d0 > 0.01 / k, s.d1 < s.L - 0.01 / k
			local keepA = (seg.current and KEEP_YOU or KEEP_STEP) / k
			local near = NEAR_FADE / k
			local step = period * mult
			local kk = math.floor(s.from / step)
			while kk * step <= s.to and n < cap do
				local a0 = math.max(s.from, kk * step)
				local a1 = math.min(s.to, (kk + 1) * step)
				local x1, y1, x2, y2 = seg.bx + s.ux * a1, seg.by + s.uy * a1, seg.bx + s.ux * a0, seg.by + s.uy * a0
				if a1 - a0 >= 1.2 / k and (not view.inside or (view.inside(x1, y1) and view.inside(x2, y2))) then
					local mid = (a0 + a1) / 2
					local a = 1
					if clippedB then a = a * Clamp((mid - s.d0) / edge) end
					if clippedA then a = a * Clamp((s.d1 - mid) / edge) end
					if seg.current and not clippedA then a = a * Clamp((s.L - mid - keepA) / near) end
					if seg.done then a = a * DONE_ALPHA end
					n = n + 1
					local p = out[n] or {}
					out[n] = p
					p.key, p.done = seg.key * KEY_SPAN + kk, seg.done and true or false
					p.x, p.y, p.x2, p.y2 = x1, y1, x2, y2
					p.size, p.alpha, p.along = s.size, a, s.along0 + (s.L - mid)
				end
				kk = kk + 1
			end
		end
	end
	return n, along0
end
RL.Layout = Layout -- docs/harness/routeline.lua

--------------------------------------------------------------------------------
-- A pool of minimap pieces on a frame, kept by key
--------------------------------------------------------------------------------

local function NewCanvas(frame, point)
	return { frame = frame, point = point, active = {}, spare = {}, seen = {}, count = 0 }
end

local function Acquire(cv)
	local obj = table.remove(cv.spare)
	if not obj then
		obj = cv.frame:CreateLine(nil, "ARTWORK")
		obj:SetTexture(LINE_FILE, "CLAMP", "CLAMP", "TRILINEAR") -- (our own Media file: a filter is allowed)
		stats.made = stats.made + 1
	end
	obj.x, obj.y, obj.x2, obj.y2, obj.base, obj.color, obj.shownAlpha = nil, nil, nil, nil, nil, nil, nil
	return obj
end

local function Release(cv, key, obj)
	obj:Hide()
	obj.shown = false
	cv.active[key] = nil
	cv.spare[#cv.spare + 1] = obj
end

local function Clear(cv)
	if not cv then return end
	for key, obj in pairs(cv.active) do Release(cv, key, obj) end
	cv.count = 0
end

local function Near(a, b)
	if a == nil or b == nil then return a == b end
	return math.abs(a - b) < 0.01
end

local function Apply(cv, pieces, n, color, alphaScale)
	local seen = cv.seen
	wipe(seen)
	local colorKey = color[1] * 100 + color[2] * 10 + color[3]
	for i = 1, n do
		local p = pieces[i]
		local obj = cv.active[p.key]
		if not obj then
			obj = Acquire(cv)
			cv.active[p.key] = obj
		end
		seen[p.key] = true
		if not (obj.x and Near(obj.x, p.x) and Near(obj.y, p.y) and Near(obj.x2, p.x2) and Near(obj.y2, p.y2)) then
			if obj.x then stats.moved = stats.moved + 1 end
			obj.x, obj.y, obj.x2, obj.y2 = p.x, p.y, p.x2, p.y2
			obj:SetStartPoint(cv.point, cv.frame, p.x, -p.y)
			obj:SetEndPoint(cv.point, cv.frame, p.x2, -p.y2)
		end
		if not Near(obj.base, p.size) then
			obj.base = p.size
			obj:SetThickness(p.size * CORE_FILL)
		end
		if obj.color ~= colorKey then
			obj.color = colorKey
			obj:SetVertexColor(color[1], color[2], color[3], 1)
		end
		obj.alpha0, obj.along, obj.done = p.alpha, p.along, p.done
		local alpha = p.alpha * (alphaScale or 1)
		if alpha ~= obj.shownAlpha then obj.shownAlpha = alpha obj:SetAlpha(alpha) end
		if not obj.shown then obj.shown = true obj:Show() end
	end
	for key, obj in pairs(cv.active) do
		if not seen[key] then Release(cv, key, obj) end
	end
	cv.count = n
end

--------------------------------------------------------------------------------
-- The route as world paths
--------------------------------------------------------------------------------

-- How a leg is drawn, nil for no line: elevators, transporters, portals and the Hearthstone are not a way across the
-- ground.
local function LegKind(leg)
	if leg.kind == "walk" then return "walk" end
	if leg.kind ~= "ride" then return nil end
	if leg.to and leg.to.kind == "flight" then return "fly" end
	local from = leg.from and leg.from.kind
	if from == "zeppelin" or from == "boat" then return "boat" end
	return nil
end

-- A path: the world points (continent, north, west) of one drawn part of the route, from your end to its far end,
-- drawn as one Line per pair. A walking leg, a boat or a zeppelin: two points. A flight's hop: its arc, ARC_PIECES + 1
-- points (while you fly it: a curve of its own from you to the hop's end, ArcInto). { kind, index, done, current, toTarget, fromYou, n, pts = { { c, n, w } } }.
-- paths and its records are reused (a redraw makes no table once the route has been drawn).
local paths, pathRecords = {}, {}
local function PathRecord(kind, index, done, current, toTarget, fromYou)
	local n = #paths + 1
	local p = pathRecords[n] or { pts = {} }
	pathRecords[n] = p
	p.kind, p.index, p.done, p.current, p.toTarget, p.fromYou, p.n = kind, index, done, current, toTarget, fromYou, 0
	paths[n] = p
	return p
end
local function AddPoint(p, c, north, west)
	p.n = p.n + 1
	local pt = p.pts[p.n] or {}
	p.pts[p.n] = pt
	pt.c, pt.n, pt.w = c, north, west
end

-- A chord's bulge side: a unit perpendicular, on the north (a north-south chord: the west) side, or the side of sideN,
-- sideW when given (the hop's own side, so a curve from you never flips to the other side as you fly). 0, 0 for none.
local function BulgeSide(dn, dw, len, sideN, sideW)
	if len <= 1e-9 then return 0, 0 end
	local pn, pw = -dw / len, dn / len -- a perpendicular
	if sideN then
		if pn * sideN + pw * sideW < 0 then pn, pw = -pn, -pw end
	elseif pn < 0 or (pn == 0 and pw < 0) then
		pn, pw = -pn, -pw
	end
	return pn, pw
end

-- A flight's arc in world units: the quadratic curve from a to b whose control point is ARC_BULGE of the chord off its
-- middle, to the north (a north-south chord: to the west), or to sideN, sideW's side. Into arcN / arcW, pieces + 1
-- points (ARC_PIECES when not given); bulge: the control point's share of the chord (ARC_BULGE when not given).
local arcN, arcW = {}, {}
local function Arc(an, aw, bn, bw, pieces, sideN, sideW, bulge)
	pieces, bulge = pieces or ARC_PIECES, bulge or ARC_BULGE
	local dn, dw = bn - an, bw - aw
	local len = math.sqrt(dn * dn + dw * dw)
	local pn, pw = BulgeSide(dn, dw, len, sideN, sideW)
	local cn, cw = (an + bn) / 2 + pn * len * bulge, (aw + bw) / 2 + pw * len * bulge
	for i = 0, pieces do
		local t = i / pieces
		local u = 1 - t
		arcN[i + 1] = u * u * an + 2 * u * t * cn + t * t * bn
		arcW[i + 1] = u * u * aw + 2 * u * t * cw + t * t * bw
	end
	return pieces
end

-- The arc's points into a path. Under way (youN given): a curve of its own from you to the hop's end, bulging to the
-- hop's side, with pieces as long as the whole arc's (reports 20261117-150202 / -165453: the real flight path is not
-- the drawn arc, and until 0.99.151 the line ran from you straight to the nearest point of the hop's arc - a sharp
-- corner, a right angle at worst, that slid along the arc as you flew). Each redraw draws it again from where you are,
-- so the line follows the flight.
local function ArcInto(p, c, an, aw, bn, bw, youN, youW)
	if not youN then
		local pieces = Arc(an, aw, bn, bw)
		for k = 1, pieces + 1 do AddPoint(p, c, arcN[k], arcW[k]) end
		return
	end
	local dn, dw = bn - an, bw - aw
	local len = math.sqrt(dn * dn + dw * dw)
	local sideN, sideW = BulgeSide(dn, dw, len)
	local rn, rw = bn - youN, bw - youW
	local rest = math.sqrt(rn * rn + rw * rw)
	local pieces = math.max(2, math.min(ARC_PIECES, math.ceil(ARC_PIECES * rest / math.max(1e-9, len))))
	-- The bulge as the way left still runs along the hop: none where it runs across it (come at the stop from the side)
	-- or back, so the curve goes flat before its side could swap - never a jump from one side to the other.
	local along = (len > 1e-9 and rest > 1e-9) and (rn * dn + rw * dw) / (rest * len) or 0
	pieces = Arc(youN, youW, bn, bw, pieces, sideN, sideW, ARC_BULGE * math.max(0, along))
	for k = 1, pieces + 1 do AddPoint(p, c, arcN[k], arcW[k]) end
end

local function WorldPaths()
	wipe(paths)
	local target = Nav.GetTarget()
	if not target then return paths end
	local pc, pn, pw = Nav.PlayerWorldPosition()
	local legs, index, riding = Nav.RouteState()
	if not legs then
		local tc, tn, tw = Nav.PlaceWorldPosition(target)
		if tc and pc == tc then
			local p = PathRecord("walk", 1, false, true, true, true)
			AddPoint(p, tc, pn, pw)
			AddPoint(p, tc, tn, tw)
		end
		return paths
	end
	for i, leg in ipairs(legs) do
		local kind = LegKind(leg)
		local from, to = leg.from, leg.to
		if kind and from and to and from.c == to.c then
			local c, current = to.c, i == index
			-- A flight with stops (Route.lua leg.hops, 2026-11-15: one step "Fly to Gadgetzan" flies by Crossroads and
			-- Freewind Post): one arc per hop, along the real way. Under way, the line starts where you are, on the hop
			-- you are nearest to; the hops behind you are not drawn.
			local hops = kind == "fly" and leg.hops and #leg.hops > 2 and leg.hops or nil
			local count = hops and #hops or 2
			local first = 1
			local onBoard = current and riding and pc == c
			if hops and onBoard then
				local bestD
				for k = 1, count - 1 do
					local a, b = hops[k], hops[k + 1]
					local dx, dy = b.x - a.x, b.y - a.y
					local t = ((pn - a.x) * dx + (pw - a.y) * dy) / math.max(1, dx * dx + dy * dy)
					t = math.max(0, math.min(1, t))
					local d = (a.x + t * dx - pn) ^ 2 + (a.y + t * dy - pw) ^ 2
					if not bestD or d < bestD then first, bestD = k, d end
				end
			end
			for k = first, count - 1 do
				local an, aw, bn, bw
				if hops then an, aw, bn, bw = hops[k].x, hops[k].y, hops[k + 1].x, hops[k + 1].y
				else an, aw, bn, bw = from.x, from.y, to.x, to.y end
				local here = current and k == first
				-- The leg you are on starts where you are (a ride only once it is under way).
				local fromYou = here and pc == c and (leg.kind == "walk" or riding) or false
				local p = PathRecord(kind, i, i < index, here, i == #legs and k == count - 1, fromYou)
				if kind == "fly" then
					ArcInto(p, c, an, aw, bn, bw, fromYou and pn or nil, fromYou and pw or nil)
				else
					AddPoint(p, c, fromYou and pn or an, fromYou and pw or aw)
					AddPoint(p, c, bn, bw)
				end
			end
		end
	end
	return paths
end

-- A world point on a map, not held to it (a point off the map gives fractions past 0..1). nil on another continent.
local vector
local function MapPoint(c, north, west, mapID)
	if not (C_Map.GetMapPosFromWorldPos and Nav.MapContinent(mapID) == c) then return nil end
	vector = vector or CreateVector2D(0, 0)
	vector.x, vector.y = north, west
	local ok, _, position = pcall(C_Map.GetMapPosFromWorldPos, c, vector, mapID)
	if not ok or not position then return nil end
	local x, y = position:GetXY()
	if not (Plain(x, "number") and Plain(y, "number")) then return nil end
	return x, y
end

--------------------------------------------------------------------------------
-- The world map (style A, 2026-11-15)
--
-- The user (2026-11-14 and 15): the dots changed spacing and size across zooms, slid over the ground on every zoom
-- frame ("the chain") and were cut off. Now every piece of the line is a Line whose two ends hang from the leg's two
-- world points (MapSurface.lua: world anchors on SpookieUI Map's stitched world, canvas anchors on Blizzard's map). A
-- zoom or a pan moves the anchors and the Lines with them: nothing is laid again. The gaps (you, a step pin, the ring)
-- are offsets in screen units along the piece from its anchor: the holder is unscaled and the canvas scales evenly, so
-- a piece's direction on screen never changes with the zoom and its offsets stay right. Per frame the pieces at a
-- path's two ends are fitted to its gaps: a piece wholly inside a gap is hidden, the piece that reaches into one is
-- cut where the gap starts (its end hung again only when that cut changed: zoomed out, where an arc's pieces are
-- shorter than the gap). Through 0.99.155 the piece reaching into the gap was hidden whole, so the line stopped up to
-- a piece short of the ring - report 20261118-151131, the world map zoomed out on a flight to Gadgetzan: "...". Thickness: whole pixels.
-- The light: its head moves in screen units along the line from your end at a constant speed on screen (through
-- zooms); the glow sits on the head's exact point (one SetPoint a frame from the piece's far anchor).
--------------------------------------------------------------------------------

local Surface = ns.MapSurface

-- map.paths[i] = { pts = { { wa, ca, u, v, x, y } }, segs = { seg }, nsegs, kind, done, current, ... }; a seg =
-- { line, glow, aA, aB, Lc, ux, uy (from B toward you, screen = canvas direction), keepA, keepB (the path's gaps, on
-- its first / last piece), cutA, cutB (what is cut off its two ends now), L, along0, shown }; the path's gapA, gapB.
local map = { paths = {}, npaths = 0, segs = {}, nsegs = 0, sig = {}, total = 0, count = 0, canvas = { count = 0 } }
local settingsVersion = 0
local LightStart, LightStop -- below

-- No line on Blizzard's Azeroth map (or anything wider than a continent); OpenMap's stitched map draws it everywhere.
local function LineMap(mapID)
	if Surface.stitched then return true end
	local info = mapID and C_Map.GetMapInfo(mapID)
	local continent = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
	return info ~= nil and type(info.mapType) == "number" and info.mapType >= continent
end

-- A world point on the map underneath, in canvas units (not held to the map: the holder clips at the view).
local function LinePoint(c, north, west)
	if Surface.stitched then return Surface.Project(c, north, west) end
	local x, y = MapPoint(c, north, west, map.mapID)
	if Surface.Finite(x) and Surface.Finite(y) then return x * map.width, y * map.height end
end

local function Px() return Surface.Px() end
local function SnapPx(v, least)
	local P = ns.Pixel
	if not P then return v end
	return P.Snap(v, Px(), least)
end

local function MapFrame()
	if map.frame then return map.frame end
	local frame = CreateFrame("Frame", nil, Surface.holder)
	frame:SetAllPoints()
	frame:SetFrameLevel(Nav.MapLevel("line"))
	map.frame = frame
	map.spare = { core = {}, glow = {} }
	local glow = frame:CreateTexture(nil, "OVERLAY")
	glow:SetTexture(GLOW_FILE, nil, nil, "TRILINEAR") -- (our own Media file)
	glow:SetBlendMode("ADD")
	glow:Hide()
	map.glow = glow
	frame:SetScript("OnHide", Guard(function() RL.MapHidden() end))
	return frame
end

-- A Line from the pool: "core" (RouteLine.tga, over) or "glow" (RouteHalo.tga, ADD, under).
local function AcquireLine(kind)
	local obj = table.remove(map.spare[kind])
	if not obj then
		if kind == "core" then
			obj = map.frame:CreateLine(nil, "ARTWORK", nil, 2)
			obj:SetTexture(LINE_FILE, "CLAMP", "CLAMP", "TRILINEAR") -- (our own Media files: a filter is allowed)
		else
			obj = map.frame:CreateLine(nil, "ARTWORK", nil, 1)
			obj:SetTexture(HALO_FILE, "CLAMP", "CLAMP", "TRILINEAR")
			obj:SetBlendMode("ADD")
		end
		obj.kind = kind
		stats.made = stats.made + 1
	end
	obj.sA, obj.sx, obj.sy, obj.eA, obj.ex, obj.ey, obj.thick, obj.color, obj.shownAlpha, obj.shown = nil, nil, nil, nil, nil, nil, nil, nil, nil, false
	obj:Hide()
	return obj
end

local function ReleaseLine(obj)
	if not obj then return end
	obj:Hide()
	obj.shown = false
	local list = map.spare[obj.kind]
	list[#list + 1] = obj
end

local function ReleaseSeg(seg)
	ReleaseLine(seg.line)
	ReleaseLine(seg.glow)
	seg.line, seg.glow, seg.shown = nil, nil, nil
end

-- A point's anchor: a world anchor on SpookieUI Map's world (moved only when the point moved), else a canvas anchor
-- on our overlay. A point keeps both for good (pooled with its path slot).
local function PointAnchor(pt, c, north, west, x, y)
	if Surface.mode == "world" then
		local u, v = Surface.WorldUV(c, north, west)
		if not u then return nil end
		if pt.wa and pt.u == u and pt.v == v then return pt.wa end
		pt.wa = Surface.WorldAnchor(pt.wa, u, v)
		pt.u, pt.v = u, v
		return pt.wa
	end
	pt.ca = pt.ca or Surface.Anchor()
	if pt.cx ~= x or pt.cy ~= y then
		if not Surface.PlaceAnchor(pt.ca, x, y) then pt.cx = nil return nil end
		pt.cx, pt.cy = x, y
	end
	return pt.ca
end

-- Hangs a Line between two anchors with offsets (screen units), only what changed.
local function HangLine(obj, aA, sx, sy, aB, ex, ey)
	if obj.sA ~= aA or not Near(obj.sx, sx) or not Near(obj.sy, sy) then
		obj.sA, obj.sx, obj.sy = aA, sx, sy
		obj:SetStartPoint("TOPLEFT", aA, sx, sy)
	end
	if obj.eA ~= aB or not Near(obj.ex, ex) or not Near(obj.ey, ey) then
		if obj.eA then stats.moved = stats.moved + 1 end
		obj.eA, obj.ex, obj.ey = aB, ex, ey
		obj:SetEndPoint("TOPLEFT", aB, ex, ey)
	end
end

local function Look(obj, thick, color, colorKey)
	if obj.thick ~= thick then obj.thick = thick obj:SetThickness(thick) end
	if obj.color ~= colorKey then
		obj.color = colorKey
		obj:SetVertexColor(color[1], color[2], color[3], 1)
	end
end

-- A path's alpha now: its kind's, 30 % done, the new target's fade-in.
local function PathAlpha(path, glow)
	local a = glow and GLOW_ALPHA or (path.kind == "walk" and restAlpha or restAlpha * FLY_ALPHA)
	if path.done then a = a * DONE_ALPHA end
	if map.fade then a = a * map.fade end
	return a
end

local function Paint(path)
	local core, glow = PathAlpha(path, false), PathAlpha(path, true)
	for j = 1, path.nsegs do
		local seg = path.segs[j]
		if seg.line and core ~= seg.line.shownAlpha then seg.line.shownAlpha = core seg.line:SetAlpha(core) end
		if seg.glow and glow ~= seg.glow.shownAlpha then seg.glow.shownAlpha = glow seg.glow:SetAlpha(glow) end
	end
end

local function RepaintAll()
	for i = 1, map.npaths do Paint(map.paths[i]) end
end

-- A piece's two ends hung again with what is cut off them (screen units along the piece), only when that changed.
local function Cut(seg, cutA, cutB)
	if Near(seg.cutA, cutA) and Near(seg.cutB, cutB) then return end
	seg.cutA, seg.cutB = cutA, cutB
	local ex, ey = -seg.ux, -seg.uy -- from you toward the far end, y down
	local sx, sy, fx, fy = ex * cutA, -ey * cutA, -ex * cutB, ey * cutB
	if seg.line then HangLine(seg.line, seg.aA, sx, sy, seg.aB, fx, fy) end
	if seg.glow then HangLine(seg.glow, seg.aA, sx, sy, seg.aB, fx, fy) end
end

-- Every frame the view moves (a zoom or a pan) and after a drawing: the pieces' lengths on screen for the light, and
-- each path fitted to its gaps: the line shows from gapA after its start to gapB before its end, measured along it. A
-- piece wholly inside a gap is hidden (an arc zoomed far out never runs into the pin or the ring, review 2026-11-15);
-- the piece that reaches into a gap is cut where the gap starts, so the line runs right up to it (report
-- 20261118-151131: hiding that piece whole left a piece-long gap before the ring). Returns the shown count.
local function ApplyView(scale)
	local along, count = 0, 0
	for i = 1, map.npaths do
		local path = map.paths[i]
		local n = path.nsegs
		local gapA, gapB = path.gapA or 0, path.gapB or 0
		local total = 0
		for j = 1, n do
			local seg = path.segs[j]
			seg.L = seg.Lc * scale
			total = total + seg.L
		end
		local fromStart, stop = 0, total - gapB
		for j = 1, n do
			local seg = path.segs[j]
			seg.along0 = along
			if not path.done then along = along + seg.L end
			local farEnd = fromStart + seg.L
			local cutA = fromStart < gapA and gapA - fromStart or 0
			local cutB = farEnd > stop and farEnd - stop or 0
			local want = seg.L - cutA - cutB > 1 -- more than a unit of it shows
			if want then Cut(seg, cutA, cutB) end
			fromStart = farEnd
			if want ~= seg.shown then
				seg.shown = want
				if seg.line then seg.line:SetShown(want) end
				if seg.glow then seg.glow:SetShown(want) end
			end
			if want then count = count + 1 end
		end
	end
	map.total, map.count, map.canvas.count = along, count, count
	map.scale = scale
	stats.lines = count
	return count
end

local function HideMap()
	for i = 1, map.npaths do
		local path = map.paths[i]
		for j = 1, path.nsegs do ReleaseSeg(path.segs[j]) end
		path.nsegs = 0
	end
	map.npaths, map.nsegs, map.count, map.canvas.count, map.total = 0, 0, 0, 0, 0
	if map.glow then map.glow:Hide() end
	if not Nav.GetTarget() then map.drawnTarget = nil end -- a new target later fades in; the same one does not
	if LightStop then LightStop() end
end

local FadeIn -- below

-- Lays one path: its points' anchors, a Line per pair (and the glow under a walk), the gaps at its two ends. false when
-- a point is not on this map.
local function LayPath(slot, w, db, ringX, ringY, ringR, scale)
	local np = 0
	-- the points on the canvas; a point on top of the one before is left out
	for k = 1, w.n do
		local pt = w.pts[k]
		local x, y = LinePoint(pt.c, pt.n, pt.w)
		if not (Surface.Finite(x) and Surface.Finite(y)) then return false end
		local prev = slot.pts[np]
		if np == 0 or (x - prev.x) ^ 2 + (y - prev.y) ^ 2 > 1e-8 then
			np = np + 1
			local sp = slot.pts[np] or {}
			slot.pts[np] = sp
			sp.x, sp.y, sp.c, sp.n, sp.w = x, y, pt.c, pt.n, pt.w
		elseif k == w.n then
			prev.x, prev.y, prev.c, prev.n, prev.w = x, y, pt.c, pt.n, pt.w -- (the far end wins)
		end
	end
	if np < 2 then return false end
	for k = 1, np do
		local sp = slot.pts[k]
		sp.anchor = PointAnchor(sp, sp.c, sp.n, sp.w, sp.x, sp.y)
		if not sp.anchor then return false end
	end
	slot.kind, slot.done, slot.current, slot.index = w.kind, w.done, w.current, w.index
	local color = KindColor(w.kind)
	local colorKey = color[1] * 100 + color[2] * 10 + color[3]
	local core = Core(w.kind, db)
	local thick = SnapPx(core * CORE_FILL, 2)
	local glowThick = w.kind == "walk" and SnapPx(core * GLOW_WIDTH, 2) or nil
	-- the gaps: you or a step pin at the near end; the ring (its radius on screen and KEEP_TARGET) or a step pin at the far
	local keepA = w.fromYou and KEEP_YOU_MAP or KEEP_STEP
	local last = slot.pts[np]
	local keepB = KEEP_STEP
	if w.toTarget and ringX and math.sqrt((last.x - ringX) ^ 2 + (last.y - ringY) ^ 2) <= (ringR or 0) / scale * 1.5 then
		keepB = (ringR or 0) + KEEP_TARGET
	end
	slot.gapA, slot.gapB = keepA, keepB
	local nsegs = np - 1
	for j = 1, nsegs do
		local a, b = slot.pts[j], slot.pts[j + 1]
		local seg = slot.segs[j] or {}
		slot.segs[j] = seg
		local dx, dy = b.x - a.x, b.y - a.y
		local Lc = math.sqrt(dx * dx + dy * dy)
		local ex, ey = dx / Lc, dy / Lc -- from you toward the far end, y down (on screen too)
		seg.Lc, seg.ux, seg.uy, seg.aA, seg.aB = Lc, -ex, -ey, a.anchor, b.anchor
		seg.keepA = j == 1 and keepA or 0
		seg.keepB = j == nsegs and keepB or 0
		seg.cutA, seg.cutB = seg.keepA, seg.keepB -- hung so now; ApplyView fits them to the zoom
		if not seg.line then seg.line = AcquireLine("core") seg.shown = nil end
		local sx, sy, fx, fy = ex * seg.keepA, -ey * seg.keepA, -ex * seg.keepB, ey * seg.keepB
		HangLine(seg.line, a.anchor, sx, sy, b.anchor, fx, fy)
		Look(seg.line, thick, color, colorKey)
		if glowThick then
			if not seg.glow then seg.glow = AcquireLine("glow") seg.shown = nil end
			HangLine(seg.glow, a.anchor, sx, sy, b.anchor, fx, fy)
			Look(seg.glow, glowThick, color, colorKey)
		elseif seg.glow then
			ReleaseLine(seg.glow) seg.glow = nil
		end
	end
	for j = nsegs + 1, slot.nsegs or 0 do ReleaseSeg(slot.segs[j]) end
	slot.nsegs = nsegs
	return true
end

-- Lays the world map's line now: the paths read again, their anchors and Lines, then the view. Returns the count.
local function MapDraw()
	if not (map.frame and map.mapID and MapOn() and HasLine() and LineMap(map.mapID) and map.frame:IsVisible())
		or Surface.Off("route") then -- (map safe mode, MapSurface.lua)
		HideMap()
		return 0
	end
	local t0 = debugprofilestop and debugprofilestop()
	stats.mapDraws = stats.mapDraws + 1
	map.width, map.height = Surface.width or 0, Surface.height or 0
	local scale = Surface.Scale() or 1
	local db = Settings()
	local rx, ry, _, rScreen = Nav.GuidedRing()
	local n = 0
	for _, w in ipairs(WorldPaths()) do
		local slot = map.paths[n + 1] or { pts = {}, segs = {}, nsegs = 0 }
		map.paths[n + 1] = slot
		if LayPath(slot, w, db, rx, ry, rScreen, scale) then
			n = n + 1
		else
			for j = 1, slot.nsegs or 0 do ReleaseSeg(slot.segs[j]) end
			slot.nsegs = 0
		end
	end
	for i = n + 1, map.npaths do
		local slot = map.paths[i]
		for j = 1, slot.nsegs do ReleaseSeg(slot.segs[j]) end
		slot.nsegs = 0
	end
	map.npaths = n
	local count = ApplyView(scale)
	RepaintAll()
	Nav.MapStats.routeLayouts = (Nav.MapStats.routeLayouts or 0) + 1
	if Nav.tracing and t0 then Nav.Trace("route", { what = "layout", ms = debugprofilestop() - t0, legs = n, lines = count }) end
	-- A new target while the map is open: the line fades in and the light comes after it. Opening the map replays
	-- nothing: the line is there (the light's first pass comes LIGHT_FIRST later, MapShown).
	local target = Nav.GetTarget()
	if map.drawnTarget ~= target then
		local animate = map.session
		map.drawnTarget = target
		if animate then
			FadeIn()
			LightStart(LIGHT_FIRST + FADE_IN)
		end
	end
	map.session = true
	if count > 0 and RL.EnsureLight then RL.EnsureLight() end
	return count
end
RL.MapDraw = MapDraw

-- What a redraw depends on, compared as numbers in one reused list: the target, where you are (to a tenth of a yard),
-- the route, the map, the guided ring and the settings. The view is not in it: a zoom or a pan is ApplyView's.
local function MapChanged()
	local pc, pn, pw = Nav.PlayerWorldPosition()
	local legs, index, riding = Nav.RouteState()
	local rx, ry, _, rr = Nav.GuidedRing()
	local s = map.sig
	local a3, a4 = math.floor((pn or 0) * 10 + 0.5), math.floor((pw or 0) * 10 + 0.5)
	local a10, a11, a12 = math.floor((rx or 0) * 10 + 0.5), math.floor((ry or 0) * 10 + 0.5), math.floor((rr or 0) * 10 + 0.5)
	local target, stitched, guide = Nav.GetTarget(), Surface.stitched and true or false, GuideShown()
	if s.set and s[1] == target and s[2] == pc and s[3] == a3 and s[4] == a4 and s[5] == legs and s[6] == index and s[7] == riding
		and s[8] == map.mapID and s[9] == stitched and s[10] == a10 and s[11] == a11 and s[12] == a12 and s[13] == settingsVersion
		and s[14] == guide then
		return false
	end
	s[1], s[2], s[3], s[4], s[5], s[6], s[7] = target, pc, a3, a4, legs, index, riding
	s[8], s[9], s[10], s[11], s[12], s[13], s[14], s.set = map.mapID, stitched, a10, a11, a12, settingsVersion, guide, true
	return true
end

-- Every frame the view moves (a zoom or a pan, Nav.OnMapMove): the lengths on screen. Makes no table.
local function OnMove(scale)
	if not (map.frame and map.npaths > 0 and map.frame:IsVisible()) then return end
	ApplyView(scale)
end
Nav.OnMapMove(Guard(OnMove))

-- Nav.AddSurfaceDrawing: the map opened or changed, a new target or a refresh.
local function OnSurface(mapID)
	if not Surface.holder then return end
	Surface.Crumb("route line")
	MapFrame()
	map.mapID = mapID
	map.sig.set = nil
	MapDraw()
	MapChanged()
end
Nav.AddSurfaceDrawing(Guard(OnSurface))

-- Every REDRAW_EVERY seconds while the map is open and the line on it: a redraw only when something it depends on
-- changed. The line turned off: the ticker ends (RL.Refresh starts it again when it comes back with the map open).
local function MapTick()
	local visible = map.frame and map.frame:IsVisible()
	if not (visible and MapOn()) then
		if map.ticker then map.ticker:Cancel() map.ticker = nil end
		if visible and map.npaths > 0 then HideMap() end
		return
	end
	if not (MapOn() and HasLine()) then
		if map.npaths > 0 then HideMap() end
		return
	end
	if MapChanged() then MapDraw() end
end
RL.MapTick = MapTick

local function MapShown()
	if map.ticker or not MapOn() then return end -- the line off (or the arrow, or the planner): nothing runs
	map.ticker = C_Timer.NewTicker(REDRAW_EVERY, Guard(MapTick))
	LightStart(LIGHT_FIRST)
end
Nav.OnMapShow(MapShown)
RL.MapShown = MapShown

function RL.MapHidden()
	map.session = false
	if map.ticker then map.ticker:Cancel() map.ticker = nil end
	if LightStop then LightStop() end
end

--------------------------------------------------------------------------------
-- Motion: the fade-in, the passing light, the ring's breath
--------------------------------------------------------------------------------

function FadeIn()
	if Still() or map.count == 0 then return end
	map.fade = 0
	RepaintAll()
	ns.Motion.Run(RL, "fadein", FADE_IN, 0, function(p)
		map.fade = p
		RepaintAll()
	end, function()
		map.fade = nil
		RepaintAll()
	end, EaseOut)
end

local driver = CreateFrame("Frame") -- file scope: its CPU is billed to SpookieUI (rulebook 10.3)
local light = { token = 0 }

local function LightAllowed()
	local db = Settings()
	return db and db.routeLight and MapOn() and not Still() and map.frame and map.frame:IsVisible()
		and map.count > 0 and HasLine() or false
end

local function Breath(p)
	if not Nav.RingPulse then return end
	if not p or p <= 0 or p >= 1 then Nav.RingPulse(nil, nil) return end
	local b = math.sin(math.pi * EaseOut(p))
	Nav.RingPulse(1 + 0.06 * b, 0.9 + 0.1 * b)
end

-- The light at head (screen units along the line from your end), nil for rest: the glow on the head's exact point.
local function SetLight(head, env)
	local glow = map.glow
	if head == nil then
		if glow then glow:Hide() end
		return
	end
	stats.lightFrames = stats.lightFrames + 1
	local placed = false
	for i = 1, map.npaths do
		local path = map.paths[i]
		if not path.done then
			for j = 1, path.nsegs do
				local seg = path.segs[j]
				local d = seg.along0 + seg.L - head -- the head's distance from this piece's far end
				-- (only on a piece that shows, and never inside its gaps: not on your arrow, not in the ring)
				if not placed and seg.shown and d >= 0 and d <= seg.L and glow and seg.aB then
					d = math.max(seg.cutB or 0, math.min(seg.L - (seg.cutA or 0), d))
					placed = true
					glow:ClearAllPoints()
					glow:SetPoint("CENTER", seg.aB, "TOPLEFT", seg.ux * d, -seg.uy * d)
				end
			end
		end
		if placed then break end
	end
	if glow then
		if placed then
			local size = SnapPx(GLOW_SIZE, 2)
			if map.glowSize ~= size then map.glowSize = size glow:SetSize(size, size) end
			local color = Color()
			glow:SetVertexColor(color[1], color[2], color[3], 1)
			glow:SetAlpha(LIGHT_GLOW * env)
			glow:Show()
		else
			glow:Hide()
		end
	end
end

local function LightStep(_, elapsed)
	if not LightAllowed() then LightStop() return end
	elapsed = elapsed * ((ns.Motion and ns.Motion.speed) or 1)
	light.t = light.t + elapsed
	local T = light.T
	if light.t < T then
		local p = light.t / T
		local env = Clamp(p / 0.12) * Clamp((1 - p) / 0.16)
		-- (constant speed on screen: the head is speed x time along the line as it is now)
		local head = math.min(map.total, light.speed * light.t)
		SetLight(head, env)
		if head >= map.total then light.t = T end
	elseif light.t < T + BREATH then
		SetLight(nil)
		Breath((light.t - T) / BREATH)
	else
		SetLight(nil)
		Breath(nil)
		driver:SetScript("OnUpdate", nil) -- resting: nothing runs until the next pass
		light.running, light.scheduled = false, true
		local token = light.token
		C_Timer.After(LIGHT_REST, Guard(function()
			if token ~= light.token then return end
			light.scheduled = false
			RL.BeginPass()
		end))
	end
end
local GuardedStep = Guard(LightStep)

function RL.BeginPass()
	light.scheduled = false
	if not LightAllowed() then return false end
	light.t, light.mode, light.running = 0, RL.MOTION, true
	light.T = math.max(LIGHT_MIN, math.min(LIGHT_MAX, map.total / LIGHT_SPEED))
	light.speed = math.max(1, map.total) / light.T
	driver:SetScript("OnUpdate", GuardedStep)
	return true
end

-- The next pass after delay seconds (a newer call wins).
function LightStart(delay)
	light.token = light.token + 1
	local token = light.token
	if light.running then return end
	light.scheduled = true
	C_Timer.After(delay or LIGHT_FIRST, Guard(function()
		if token ~= light.token then return end
		light.scheduled = false
		if not light.running then RL.BeginPass() end
	end))
end

-- From a redraw: the chain going again when nothing runs or is planned, only while it may run.
function RL.EnsureLight()
	if light.running or light.scheduled or not LightAllowed() then return end
	LightStart(LIGHT_FIRST)
end

-- The end state: the still line, no glow, the ring at rest; any pass planned is called off.
function LightStop()
	light.token = light.token + 1
	light.running, light.scheduled = false, false
	if driver:GetScript("OnUpdate") then driver:SetScript("OnUpdate", nil) end
	SetLight(nil)
	Breath(nil)
end
RL.LightStop = LightStop

-- docs/harness/routeline.lua and mapunify.lua: each drawn path with its pieces - the core and glow Lines, their anchors
-- and offsets (screen units), thickness, alpha and whether shown.
function RL.MapLinesForTest()
	local out = {}
	for i = 1, map.npaths do
		local path = map.paths[i]
		local segs = {}
		for j = 1, path.nsegs do
			local seg = path.segs[j]
			local line, glow = seg.line, seg.glow
			segs[j] = { line = line, glow = glow, aA = line and line.sA, aB = seg.aB, start = line and { line.sx, line.sy },
				finish = line and { line.ex, line.ey }, thick = line and line.thick, glowThick = glow and glow.thick,
				alpha = line and line.shownAlpha, shown = seg.shown, Lc = seg.Lc, L = seg.L, keepA = seg.keepA, keepB = seg.keepB, cutA = seg.cutA, cutB = seg.cutB,
				ux = seg.ux, uy = seg.uy }
		end
		out[i] = { kind = path.kind, done = path.done, current = path.current, index = path.index, segs = segs,
			gapA = path.gapA, gapB = path.gapB }
	end
	return out
end

--------------------------------------------------------------------------------
-- The minimap: the leg you are on, from you to the rim, never animated
--------------------------------------------------------------------------------

local mini = { segs = { {} }, pieces = {} }

local function MiniFrame()
	if mini.frame then return mini.frame end
	local frame = CreateFrame("Frame", nil, Minimap) -- unnamed (rulebook 8)
	frame:SetAllPoints(Minimap)
	frame:SetFrameLevel(Minimap:GetFrameLevel() + 4) -- under the rares' minimap pins (+5)
	mini.frame = frame
	mini.canvas = NewCanvas(frame, "CENTER")
	return frame
end

local function HideMini()
	if mini.canvas then Clear(mini.canvas) end
	mini.sig = nil
end

local function InInstance()
	local inside = IsInInstance()
	if issecretvalue(inside) then return true end
	return inside and true or false
end

-- The leg you are on: its kind (nil: no line) and the point it leads to.
local function MiniLeg()
	local target = Nav.GetTarget()
	if not target then return nil end
	local legs, index, riding = Nav.RouteState()
	local point = Nav.CurrentPoint and Nav.CurrentPoint() or target
	if not legs then return "walk", point end
	local leg = legs[index]
	if not leg then return nil end
	if leg.kind == "ride" and not riding then return "walk", point end -- walking to the dock or the flight master
	return LegKind(leg), point
end

-- shared: from the tick, the view the other minimap layers read in this frame (RaresMinimap.lua FrameView; audit
-- 2026-10-08 M12).
local function MiniDraw(shared)
	local MM = ns.RaresMinimap
	if not (MiniOn() and HasLine() and MM and MM.View) or InInstance() then HideMini() return 0 end
	local kind, point = MiniLeg()
	local v = kind and point and ((shared == true and MM.FrameView) and MM.FrameView() or MM.View())
	local c, n, w
	if v then c, n, w = Nav.PlaceWorldPosition(point) end
	if not (v and c == v.continent) then HideMini() return 0 end
	MiniFrame()
	stats.miniDraws = stats.miniDraws + 1
	local bx, by = MM.Project(v, n, w) -- x right, y up
	if not (Surface.Finite(bx) and Surface.Finite(by)) then HideMini() return 0 end
	local seg = mini.segs[1]
	seg.ax, seg.ay, seg.bx, seg.by = 0, 0, bx, -by
	seg.kind, seg.done, seg.current, seg.keepB = kind, false, true, 0
	seg.key = SegKey(0, n, w)
	local db = Settings()
	local view = mini.view or {}
	mini.view = view
	-- Round: the circle (the fade at the rim). Any square quarter (GetMinimapShape, an addon's): the bounding square, and
	-- the shape test leaves out what lies past a round quarter's edge.
	local round = true
	for i = 1, 4 do if v.shape and v.shape[i] == false then round = false end end
	if round then
		view.rect, view.circle, view.inside = nil, mini.circle or {}, nil
		view.circle[1], view.circle[2], view.circle[3] = 0, 0, v.r
		mini.circle = view.circle
	else
		view.circle, view.rect = nil, { -v.r, -v.r, v.r, v.r }
		view.inside = function(x, y) return MM.Inside(v, x, -y) end
	end
	view.k, view.edge, view.size, view.cap, view.db = 1, RIM_FADE, MINIMAP_SIZE, MINIMAP_CAP, db
	local count = Layout(mini.pieces, mini.segs, view)
	Apply(mini.canvas, mini.pieces, count, KindColor(kind), kind == "walk" and restAlpha or restAlpha * FLY_ALPHA)
	return count
end

-- What the minimap line depends on, compared as numbers in one reused list (until 0.80.0 a 12-field string was
-- formatted every look): the target, where you are and your facing (rounded as the line can show them), the zoom, the
-- route and the settings. mini.sig = nil (a zone change, a setting) forces the next look to draw.
local miniLast = {}
local floor = math.floor
local function MiniChanged(shared)
	local MM = ns.RaresMinimap
	local v = MM and MM.View and ((shared == true and MM.FrameView) and MM.FrameView() or MM.View())
	if not v then
		local changed = mini.sig ~= "none"
		mini.sig = "none"
		return changed
	end
	local legs, index, riding = Nav.RouteState()
	local L, rotate = miniLast, v.rotate and true or false
	local a1, a2, a3 = Nav.GetTarget(), floor(v.north * 10 + 0.5), floor(v.west * 10 + 0.5)
	local a5, a6 = rotate and floor(v.cos * 1000 + 0.5) or 0, rotate and floor(v.sin * 1000 + 0.5) or 0
	local a7, a8 = floor(v.yards * 10 + 0.5), floor(v.r * 10 + 0.5)
	if mini.sig == true and L[1] == a1 and L[2] == a2 and L[3] == a3 and L[4] == rotate and L[5] == a5 and L[6] == a6
		and L[7] == a7 and L[8] == a8 and L[9] == legs and L[10] == index and L[11] == riding and L[12] == settingsVersion then
		return false
	end
	L[1], L[2], L[3], L[4], L[5], L[6], L[7], L[8] = a1, a2, a3, rotate, a5, a6, a7, a8
	L[9], L[10], L[11], L[12] = legs, index, riding, settingsVersion
	mini.sig = true
	return true
end

local function MiniWanted() return MiniOn() and HasLine() and not InInstance() end

-- One look: a redraw only when where you are, your facing (a turning minimap), the zoom or the route changed.
local function MiniLook(shared)
	if not MiniWanted() then HideMini() return end
	if MiniChanged(shared) then MiniDraw(shared) end
end
RL.MiniTick = MiniLook

-- When it runs (as the mailbox and book pins on the minimap, through the shared driver of every minimap layer,
-- Modules/Guide/MinimapTick.lua; plan 2026-10-12 Task 26): looks every REDRAW_EVERY seconds only while you move or
-- turn with a turning minimap; five times a second on a flight path, a boat or a zeppelin (0.80.2, until then once a
-- second on a flight only); one look where you stop or land, on a zoom, a zone change, a loading screen and every
-- change of the route (Nav.OnRouteChange); nothing at rest, nothing without a target or in instances, and its events
-- only while the line is on the minimap.
local Ticks = ns.MinimapTick
local tickLayer
local miniEvents = CreateFrame("Frame")
local MINI_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "MINIMAP_UPDATE_ZOOM" }
miniEvents:SetScript("OnEvent", Guard(function() MiniLook() end))

-- A new target, the route on, the arrow cleared, a setting: the events on while there is something to draw, one look.
local function MiniStart()
	miniEvents:UnregisterAllEvents()
	if MiniOn() and Nav.GetTarget() then
		for _, event in ipairs(MINI_EVENTS) do
			if C_EventUtils.IsEventValid(event) then miniEvents:RegisterEvent(event) end
		end
	end
	mini.sig = nil
	MiniLook()
	if Ticks then Ticks.Refresh() end
end
Nav.OnRouteChange(function() Guard(MiniStart)() end)

-- RestedXP's arrow shown or gone (Navigation.lua's RXP.Yield, from its OnShow / OnHide and the arrow's tick): the map's
-- line laid again (or taken away) now, the minimap's too - it does not look at rest.
RL.GuideChanged = Guard(function()
	map.sig.set = nil
	if map.frame and map.frame:IsVisible() then MapDraw() MapChanged() end
	MiniStart()
	if Nav.RefreshGuidedRing then Nav.RefreshGuidedRing() end
end)

-- The shared driver's call: a tick looks with the frame's view; where the walk or the ride ends, one look.
if Ticks then
	tickLayer = Ticks.Listen(function(shared, ended)
		if not MiniWanted() then return end
		MiniLook(shared and not ended)
	end, { on = MiniOn, walk = MiniWanted, every = REDRAW_EVERY })
end

--------------------------------------------------------------------------------
-- Settings, combat
--------------------------------------------------------------------------------

-- From Map and arrow's Refresh: every setting of the line may have changed.
function RL.Refresh()
	settingsVersion = settingsVersion + 1
	restAlpha = math.max(0.2, math.min(1, (tonumber((Settings() or {}).routeOpacity) or 80) / 100))
	if map.frame and map.frame:IsVisible() then MapDraw() else HideMap() end
	if not (Settings() or {}).routeLight then LightStop() end
	if not MapOn() then -- off on the map: its ticker and the passing light end now
		if map.ticker then map.ticker:Cancel() map.ticker = nil end
		LightStop()
	elseif map.frame and map.frame:IsVisible() then
		MapShown() -- turned on with the map open: its redraws start now
	end
	MiniStart()
	RL.ArmEvents()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		LightStop()
		if ns.Motion then ns.Motion.Stop(RL, "fadein") end
		if map.fade then map.fade = nil RepaintAll() end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if map.frame and map.frame:IsVisible() then LightStart(LIGHT_FIRST) end
	elseif event == "PLAYER_ENTERING_WORLD" then
		MiniStart()
	end
end))
-- Only while the line is on somewhere (plan 2026-10-12 Task 26): off, nothing listens. From RL.Refresh.
function RL.ArmEvents()
	events:UnregisterAllEvents()
	if Where() == "off" then return end
	for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
end

-- docs/harness/routeline.lua and Tests/RouteLine.lua
function RL.StateForTest()
	return {
		map = map, mini = mini, light = light, driver = driver, events = events,
		mapPieces = map.canvas and map.canvas.count or 0, miniPieces = mini.canvas and mini.canvas.count or 0,
		mapFrame = map.frame, miniFrame = mini.frame, glow = map.glow, miniDriver = Ticks and Ticks.StateForTest().driver, miniEvents = miniEvents,
		miniWalking = Ticks ~= nil and Ticks.Walking(tickLayer), tickEvents = Ticks and Ticks.StateForTest().events,
		THICK = THICK, MINIMAP_CAP = MINIMAP_CAP, LIGHT_REST = LIGHT_REST, LIGHT_SPEED = LIGHT_SPEED,
		ARC_PIECES = ARC_PIECES, KEEP_YOU = KEEP_YOU, KEEP_YOU_MAP = KEEP_YOU_MAP, KEEP_STEP = KEEP_STEP, KEEP_TARGET = KEEP_TARGET, DONE_ALPHA = DONE_ALPHA,
	}
end
