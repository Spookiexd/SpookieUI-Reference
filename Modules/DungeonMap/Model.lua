-- Dungeon map window, the pure half (docs/mockups/dungeon-map-v1, approved 2026-12-17: src.html is the look and the
-- rules, spec.md the grid, art and motion; the live mock-up wins where they differ). No frames, no events: the data of
-- one instance (Data/DungeonRooms.lua, decoded once when first asked), its bosses in kill order with their places, the
-- floor a room name means, the fit of a floor, and where every pin, mark and name goes (Layout, a port of the mock-up's
-- layout()). Window.lua draws what this returns; docs/harness/dungeonmap.lua checks it on every floor of every instance.
--
-- The user's rule (2026-12-17, "..."): nothing ever leaves its true spot. Pins
-- closer than 46 units on screen become one pin with a "+N" badge; a mark that has no room at its spot folds into the
-- nearest pin or mark as "+N"; only names move. Layout reports moved / air (on no room of the floor) so the harness can
-- keep both at 0, as the mock-up's shoot.js does.
local _, ns = ...

local M = {}
ns.DungeonMapModel = M

M.W, M.H = 1246, 702         -- the window (the map, the side column, the header)
M.HEAD = 32                  -- the header; the gold line below it is 2 high
M.VW, M.VH = 1002, 668       -- the map (as wide as the world map's, the user 2026-12-17: "...")
M.SIDE = 244                 -- the side column
M.PIN = 30                   -- a pin's ring
M.CROWD = 46                 -- pins closer than this on screen are one pin with "+N"
M.ZMAX = 3                   -- units a yard at most
M.NOTCH = 1.25               -- a wheel notch
M.STAIRS_ZOOM = 1.25         -- stairs marks from this zoom (always those leaving the lit room)
M.HOLD = 0.4                 -- a new room name holds this long before the light moves (no flicker on a doorway)
M.ROW_FLOOR, M.ROW_BOSS = 24, 25

-- The motion table (spec.md "Motion"; Reduce motion = the end state at once). Seconds.
M.T = {
	zoom = 0.18, coast = 0.3, glide = 0.32, floorFade = 0.35, card = 0.16, cardOut = 0.12, lightOut = 0.2, lightIn = 0.28,
	nameGlide = 0.28, follow = 0.32, bar = 0.15, hover = 0.12, breathe = 2.4, menu = 0.16, open = 0.2, close = 0.14,
	settle = 0.15, fadeIn = 0.12,
}

--------------------------------------------------------------------------------
-- Data of one instance
--------------------------------------------------------------------------------

local cache = {}

function M.Keys()
	local out = {}
	for key in pairs(ns.Data and ns.Data.DungeonRooms or {}) do out[#out + 1] = key end
	table.sort(out)
	return out
end

-- The instance's data, decoded once: { key, map, name, art, floors = { { name, z } }, rooms = { { i, name, floor, x0, y0,
-- x1, y1, cx, cy, area, z, lava, pieces } }, under = { pieces of room 0 }, byName[name][floor] = { rooms }, bosses =
-- { by npc and by name }, marks = { { t, floor, x, y, n, name, f, rooms } } }, or nil.
-- Rooms of an instance's files that are the open world outside it, never drawn (report 20261217-203948, Ragefire
-- Chasm: "..." - the instance's model holds Orgrimmar's Cleft of Shadow above it).
-- By the room's place in Data/DungeonRooms.lua; their pictures go with them.
M.OUTSIDE = { rfc = { [7] = true, [8] = true, [9] = true, [10] = true, [11] = true, [12] = true } }

function M.Data(key)
	if cache[key] ~= nil then return cache[key] or nil end
	local raw = ns.Data and ns.Data.DungeonRooms and ns.Data.DungeonRooms[key]
	if type(raw) ~= "table" then cache[key] = false return nil end
	local d = { key = key, map = raw.map, name = raw.name, art = raw.art or "rooms", floors = {}, rooms = {}, under = {}, byName = {},
		place = {}, marks = {} }
	for i, f in ipairs(raw.floors or {}) do d.floors[i] = { name = f.name, z = f.z or 0 } end
	local outside, newIndex = M.OUTSIDE[key] or {}, {}
	for n, r in ipairs(raw.rooms or {}) do
	if not outside[n] then
		local i = #d.rooms + 1
		newIndex[n] = i
		local room = { i = i, name = r[1], floor = r[2], x0 = r[3], y0 = r[4], x1 = r[5], y1 = r[6], cx = r[7], cy = r[8], area = r[9],
			z = r[10] or 0, lava = r[11] == true, pieces = {} }
		d.rooms[i] = room
		if room.name ~= "" then
			local byFloor = d.byName[room.name] or {}
			d.byName[room.name] = byFloor
			byFloor[room.floor] = byFloor[room.floor] or {}
			table.insert(byFloor[room.floor], room)
		end
	end
	end
	local p = raw.pieces or {}
	for k = 1, #p, 7 do
		local piece = { file = p[k], room = newIndex[p[k + 1]] or p[k + 1], x = p[k + 2], y = p[k + 3], w = p[k + 4], h = p[k + 5], rot = p[k + 6] }
		local room = newIndex[p[k + 1]] and d.rooms[piece.room]
		if outside[p[k + 1]] then
			-- (an outside room's picture: left out with it)
		elseif room then
			piece.floor = room.floor
			room.pieces[#room.pieces + 1] = piece
		else
			d.under[#d.under + 1] = piece
		end
	end
	for _, b in ipairs(raw.bosses or {}) do
		if b.npc then d.place[b.npc] = b end
		if b.name then d.place[b.name] = d.place[b.name] or b end
	end
	for _, m in ipairs(raw.marks or {}) do
		if m[1] == "chest" then d.marks[#d.marks + 1] = { t = "chest", floor = m[2], x = m[3], y = m[4], n = m[5], name = m[6] }
		elseif m[1] == "in" then d.marks[#d.marks + 1] = { t = "in", floor = m[2], x = m[3], y = m[4] }
		elseif m[1] == "pass" and not (outside[m[7]] or outside[m[8]]) then
			d.marks[#d.marks + 1] = { t = "pass", x = m[3], y = m[4], f = { m[5], m[6] }, rooms = { newIndex[m[7]] or m[7], newIndex[m[8]] or m[8] } }
		end
	end
	cache[key] = d
	return d
end

function M.ForgetForTest() cache = {} end

-- The instance key of an instance map id, or nil.
function M.KeyOfMap(mapID)
	for key, raw in pairs(ns.Data and ns.Data.DungeonRooms or {}) do
		if raw.map == mapID then return key end
	end
	return nil
end

-- The bosses in kill order, then the rares: { id, name, display, rare, members, items, place } where place is the
-- data's { floor, x, y, room, roomOnly, none, alts } (none = "Spot unknown").
function M.Bosses(key)
	local d = M.Data(key)
	local D = ns.Data or {}
	local src = (D.Loot and D.Loot[key]) or (D.RaidBosses and D.RaidBosses[key]) or (D.RaidLoot and D.RaidLoot[key])
	local out = {}
	if not src then return out end
	local rareBoss = ns.DungeonWindowModel and ns.DungeonWindowModel.RARE_BOSS or {}
	local function Add(b, rare)
		if type(b) ~= "table" then return end
		local place = d and ((b.id and d.place[b.id]) or d.place[b.name]) or nil
		if not place and d then
			for _, member in ipairs(b.members or {}) do if d.place[member] then place = d.place[member] break end end
		end
		out[#out + 1] = { id = b.id, name = type(b.name) == "string" and b.name or "?", display = b.display, members = b.members,
			items = b.items, rare = rare or (b.id and rareBoss[b.id]) or false, place = place or { none = true } }
	end
	for _, b in ipairs(src.bosses or {}) do Add(b, false) end
	for _, b in ipairs(src.rares or {}) do Add(b, true) end
	return out
end

-- The floor a room name means: its only floor, or nil when the name is on several floors or on none ("Last known").
function M.FloorOfName(d, name)
	local byFloor = d and type(name) == "string" and d.byName[name]
	if not byFloor then return nil end
	local only
	for floor in pairs(byFloor) do
		if only then return nil end
		only = floor
	end
	return only
end

function M.Box(list)
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	for _, r in ipairs(list) do
		x0, y0 = math.min(x0, r.x0), math.min(y0, r.y0)
		x1, y1 = math.max(x1, r.x1), math.max(y1, r.y1)
	end
	return x0, y0, x1, y1
end

-- The middle of rooms, weighted by their drawn area.
function M.Centre(list)
	local x, y, a = 0, 0, 0
	for _, r in ipairs(list) do
		local w = r.area > 0 and r.area or 1
		x, y, a = x + r.cx * w, y + r.cy * w, a + w
	end
	if a == 0 then return 0, 0 end
	return x / a, y / a
end

function M.RoomsOn(d, floor)
	local out = {}
	for _, r in ipairs(d.rooms) do if r.floor == floor then out[#out + 1] = r end end
	return out
end

-- The lit rooms: the room name's rooms on that floor.
function M.HereRooms(d, name, floor)
	local byFloor = d and type(name) == "string" and d.byName[name]
	return byFloor and byFloor[floor] or {}
end

-- The rooms to light for a name: its rooms on that floor, unless they are most of the floor (over 40 %: Ahn'Qiraj's
-- "Ahn'Qiraj", Shadowfang's "Shadowfang Keep" - a name like that says nothing about where you are, as for a boss).
M.LIGHT_SHARE = 0.4
local litCache = setmetatable({}, { __mode = "k" })
function M.LitRooms(d, name, floor)
	local list = M.HereRooms(d, name, floor)
	if #list == 0 then return list end
	litCache[d] = litCache[d] or {}
	local key = name .. "\0" .. floor
	local ok = litCache[d][key]
	if ok == nil then
		local mine, all = 0, 0
		for _, r in ipairs(list) do mine = mine + r.area end
		for _, r in ipairs(d.rooms) do if r.floor == floor then all = all + r.area end end
		ok = all > 0 and mine / all <= M.LIGHT_SHARE
		litCache[d][key] = ok
	end
	return ok and list or {}
end

-- A floor's box: its rooms; on terrain and drawn art, its points too (60 yards round), so the fit shows them.
local boxCache = setmetatable({}, { __mode = "k" })
function M.FloorBox(d, floor)
	boxCache[d] = boxCache[d] or {}
	local b = boxCache[d][floor]
	if b then return b[1], b[2], b[3], b[4] end
	local rooms = M.RoomsOn(d, floor)
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	if #rooms > 0 then x0, y0, x1, y1 = M.Box(rooms) end
	if d.art ~= "rooms" or #rooms == 0 then
		local function Grow(x, y) x0, y0, x1, y1 = math.min(x0, x - 60), math.min(y0, y - 60), math.max(x1, x + 60), math.max(y1, y + 60) end
		for _, p in pairs(d.place) do if p.x and (p.floor or 1) == floor then Grow(p.x, p.y) end end
		for _, m in ipairs(d.marks) do if m.floor == floor and m.x then Grow(m.x, m.y) end end
		if x0 == math.huge then
			for _, p in ipairs(d.under) do x0, y0, x1, y1 = math.min(x0, p.x - p.w / 2), math.min(y0, p.y - p.h / 2), math.max(x1, p.x + p.w / 2), math.max(y1, p.y + p.h / 2) end
		end
	end
	if x0 == math.huge then x0, y0, x1, y1 = -100, -100, 100, 100 end
	boxCache[d][floor] = { x0, y0, x1, y1 }
	return x0, y0, x1, y1
end

-- The whole floor in the map: the zoom that fits it (170 / 110 units kept for names), the least zoom (fit x .9), its middle.
function M.Fit(d, floor)
	local x0, y0, x1, y1 = M.FloorBox(d, floor)
	local fit = math.min((M.VW - 170) / math.max(1, x1 - x0), (M.VH - 110) / math.max(1, y1 - y0))
	fit = math.min(fit, M.ZMAX)
	return fit, fit * 0.9, (x0 + x1) / 2, (y0 + y1) / 2
end

function M.Clamp(z, minZ) return math.max(minZ, math.min(M.ZMAX, z)) end

-- A world point on the map (units from the map's top left) for a view { z, cx, cy }.
function M.ToScreen(view, x, y)
	return (x - view.cx) * view.z + M.VW / 2, (y - view.cy) * view.z + M.VH / 2
end
function M.ToWorld(view, sx, sy)
	return (sx - M.VW / 2) / view.z + view.cx, (sy - M.VH / 2) / view.z + view.cy
end

-- Zoom by f keeping the world point under (sx, sy) where it is.
function M.ZoomAt(view, f, sx, sy, minZ)
	local z1 = M.Clamp(view.z * f, minZ or 0.05)
	local wx, wy = M.ToWorld(view, sx, sy)
	return z1, wx - (sx - M.VW / 2) / z1, wy - (sy - M.VH / 2) / z1
end

-- Is a world point on a room of the floor (2 yards of slack)? Terrain and drawn art are a floor everywhere.
function M.OnFloor(d, floor, x, y)
	if d.art ~= "rooms" then return true end
	for _, r in ipairs(d.rooms) do
		if r.floor == floor and x >= r.x0 - 2 and x <= r.x1 + 2 and y >= r.y0 - 2 and y <= r.y1 + 2 then return true end
	end
	return false
end

-- The floor of a world point inside (a quest's target): the rooms whose box holds it, nearest in height when z is known.
function M.FloorOfPoint(d, x, y, z)
	local best, bestD
	for _, r in ipairs(d.rooms) do
		if x >= r.x0 - 2 and x <= r.x1 + 2 and y >= r.y0 - 2 and y <= r.y1 + 2 then
			local dz = type(z) == "number" and math.abs(r.z - z) or 0
			if not bestD or dz < bestD then best, bestD = r.floor, dz end
		end
	end
	if not best and d.art ~= "rooms" then return 1 end
	return best
end

-- The floor of the last boss killed (a room without a name, Shadowfang Keep, Dire Maul: the room name cannot tell).
function M.FloorOfLastKill(bosses, killedAt)
	local best, at
	for _, b in ipairs(bosses) do
		local t = killedAt(b)
		if t and b.place.floor and (not at or t > at) then best, at = b.place.floor, t end
	end
	return best
end

--------------------------------------------------------------------------------
-- Where am I: the room name, held 0.4 s at a doorway
--------------------------------------------------------------------------------

-- t = { here, floor, lastKnown, pending, pendingAt, hand }: here = the lit room's name, floor = the floor the name
-- says (nil: unknown), lastKnown = the name now is none or on several floors (the last room stays, edge only).
function M.NewTracker() return { here = nil, floor = nil, lastKnown = false } end

-- Feed a room name read now. Returns "wait" (a new name is holding: ask again at pendingAt + HOLD), "changed" (the
-- light moved, or turned to "Last known") or nil. name may be nil or "" (no name).
function M.Feed(t, d, name, now, hold)
	if type(name) ~= "string" then name = "" end
	hold = hold == nil and M.HOLD or hold
	local known = name ~= "" and d and d.byName[name] ~= nil
	local want = known and name or ""
	-- no name (or one the map does not know) while it already says "Last known", or before any room: nothing to do
	if want == "" and (t.lastKnown or not t.here) then t.pending = nil return nil end
	if want ~= "" and want == t.here then
		t.pending = nil
		-- back in the room "Last known" named: lit again (where the name lights it on the floor shown)
		if t.lastKnown and (M.FloorOfName(d, want) or (t.floor and d.byName[want][t.floor])) then
			t.lastKnown = false
			if M.FloorOfName(d, want) then t.floor = M.FloorOfName(d, want) end
			return "changed"
		end
		return nil
	end
	if t.pending ~= want then t.pending, t.pendingAt = want, now end
	if now - t.pendingAt < hold then return "wait" end
	t.pending = nil
	if want == "" then
		if t.here and not t.lastKnown then t.lastKnown = true return "changed" end
		return nil
	end
	local floor = M.FloorOfName(d, want)
	if floor then
		t.here, t.floor, t.lastKnown = want, floor, false
		return "changed"
	end
	-- a name on several floors: the last floor stays; light it there if it has rooms there, else "Last known"
	if t.floor and d.byName[want][t.floor] then
		t.here, t.lastKnown = want, false
	elseif t.here then
		t.lastKnown = true
	else
		t.here = want
		local first
		for f in pairs(d.byName[want]) do if not first or f < first then first = f end end
		t.floor, t.lastKnown = first, false
	end
	return "changed"
end

--------------------------------------------------------------------------------
-- What stands on the map, and where its words go (the mock-up's items() and layout())
--------------------------------------------------------------------------------

-- st = { key, floor, here, lastKnown, view = { z, cx, cy }, alts (a boss name: its other places), dead(b) -> bool }
-- extra = { quests = { boss = { [npc] = q }, spots = { { x, y, floor, what, have, need, kind } } } }
function M.Items(d, bosses, st, extra)
	local out = {}
	local quests = extra and extra.quests or {}
	for _, b in ipairs(bosses) do
		local p = b.place
		if p.floor == st.floor and not p.none then
			local q = quests.boss and b.id and quests.boss[b.id]
			if p.roomOnly and not p.x then
				local list = M.HereRooms(d, p.room, st.floor)
				if #list > 0 then
					local sorted = {}
					for i, r in ipairs(list) do sorted[i] = r end
					table.sort(sorted, function(a, c) return a.area > c.area end)
					local spots = {}
					for i, r in ipairs(sorted) do spots[i] = { r.cx, r.cy } end
					out[#out + 1] = { t = "boss", b = b, x = spots[1][1], y = spots[1][2], spots = spots, room = true, q = q }
				end
			elseif p.x then
				out[#out + 1] = { t = "boss", b = b, x = p.x, y = p.y, room = p.roomOnly == true, q = q }
			end
		end
	end
	for _, m in ipairs(d.marks) do
		if m.t == "pass" then
			local a, c = m.f[1], m.f[2]
			if a == st.floor or c == st.floor then
				local other = a == st.floor and c or a
				local up = (d.floors[other] and d.floors[other].z or 0) > (d.floors[st.floor] and d.floors[st.floor].z or 0)
				out[#out + 1] = { t = "pass", m = m, x = m.x, y = m.y, other = other, up = up }
			end
		elseif m.floor == st.floor then
			out[#out + 1] = { t = m.t, m = m, x = m.x, y = m.y }
		end
	end
	for _, s in ipairs(quests.spots or {}) do
		if s.floor == st.floor then out[#out + 1] = { t = "quest", qq = s, x = s.x, y = s.y } end
	end
	return out
end

local function Hit(rects, r)
	for _, o in ipairs(rects) do
		if r[1] < o[3] and r[3] > o[1] and r[2] < o[4] and r[4] > o[2] then return true end
	end
	return false
end

local function Inside(r)
	local VW, VH = M.VW, M.VH
	return r[1] >= 4 and r[2] >= 4 and r[3] <= VW - 4 and r[4] <= VH - 4 and not (r[3] > VW - 34 and r[4] > VH - 60)
end
M.Inside = Inside

-- Candidates in the order of the last pick first (a name that can stay where it was stays: no swapping sides).
local function Order(prev, key, list)
	local i = prev[key]
	local out = {}
	if i and list[i] then out[1] = { list[i], i } end
	for k, c in ipairs(list) do if k ~= i then out[#out + 1] = { c, k } end end
	return out
end

local SOMEWHERE = "somewhere in this room"

-- measure(text, size) -> width. Returns { pins, marks, labels, moved = { }, air = { }, dropped = { }, picks }.
-- pins = { { b, x, y (world), px, py (screen), more = { names }, extra = n, room, q, r } }; marks = { { t, m, qq, x, y, px,
-- py, ct (count text), extra, other, up } }; labels = { { kind = "room" | "boss", text, sub, x, y (screen top left), w, h,
-- pin, cls = "rare" | "dead" | nil, wx, wy } }.
function M.Layout(d, bosses, st, extra, measure, prev)
	prev = prev or {}
	local picks = {}
	local VW, VH = M.VW, M.VH
	local view = st.view
	local function S(x, y) return M.ToScreen(view, x, y) end
	local rects = {}
	local all = {}
	for _, it in ipairs(M.Items(d, bosses, st, extra)) do
		it.sx, it.sy = S(it.x, it.y)
		if it.sx > 16 and it.sy > 16 and it.sx < VW - 16 and it.sy < VH - 16 then all[#all + 1] = it end
	end
	-- 1. bosses. A boss known only by its room may stand anywhere in it: the first part of the room with no exact pin close.
	local bossesIn = {}
	for _, it in ipairs(all) do if it.t == "boss" then bossesIn[#bossesIn + 1] = it end end
	for _, b in ipairs(bossesIn) do
		if b.room and b.spots then
			for _, sp in ipairs(b.spots) do
				local x, y = S(sp[1], sp[2])
				if x >= 30 and y >= 30 and x <= VW - 30 and y <= VH - 30 then
					local close = false
					for _, o in ipairs(bossesIn) do
						if not o.room and math.sqrt((o.sx - x) ^ 2 + (o.sy - y) ^ 2) < 52 then close = true break end
					end
					if not close then b.x, b.y, b.sx, b.sy, b.free = sp[1], sp[2], x, y, true break end
				end
			end
		end
	end
	-- (too far out for the room to hold it beside the exact pins: it waits for a closer zoom; it stays in the list)
	for i = #bossesIn, 1, -1 do if bossesIn[i].spots and not bossesIn[i].free then table.remove(bossesIn, i) end end
	local order = {}
	for i, b in ipairs(bosses) do order[b] = i end
	local groups = {}
	for _, b in ipairs(bossesIn) do
		local into
		for _, g in ipairs(groups) do
			for _, o in ipairs(g) do
				if math.sqrt((o.sx - b.sx) ^ 2 + (o.sy - b.sy) ^ 2) < M.CROWD then into = g break end
			end
			if into then break end
		end
		if into then into[#into + 1] = b else groups[#groups + 1] = { b } end
	end
	local merged = true
	while merged do
		merged = false
		for i = 1, #groups do
			for j = i + 1, #groups do
				local touch = false
				for _, a in ipairs(groups[i]) do
					for _, c in ipairs(groups[j]) do
						if math.sqrt((a.sx - c.sx) ^ 2 + (a.sy - c.sy) ^ 2) < M.CROWD then touch = true break end
					end
					if touch then break end
				end
				if touch then
					for _, c in ipairs(groups[j]) do groups[i][#groups[i] + 1] = c end
					table.remove(groups, j)
					merged = true
					break
				end
			end
			if merged then break end
		end
	end
	local pins = {}
	for _, g in ipairs(groups) do
		table.sort(g, function(a, c)
			if a.sy ~= c.sy then return a.sy < c.sy end
			return (order[a.b] or 0) < (order[c.b] or 0)
		end)
		local b = g[1]
		local pin = { b = b.b, x = b.x, y = b.y, sx = b.sx, sy = b.sy, px = b.sx, py = b.sy, room = b.room, q = b.q, extra = 0,
			r = { b.sx - 15, b.sy - 15, b.sx + 15, b.sy + 15 } }
		if #g > 1 then
			pin.more = {}
			for k = 2, #g do pin.more[#pin.more + 1] = g[k].b.name end
		end
		pins[#pins + 1] = pin
		rects[#rects + 1] = pin.r
	end
	-- 2. marks, at their true spot, before any name: a name moves, a mark never does. Zoomed out, chests of one kind
	-- closer than 30 units fold into the first one's mark with their count ("x12"; the spec's merged chests).
	for i = 1, #all do
		local a = all[i]
		if a and a.t == "chest" and not a.gone then
			for j = i + 1, #all do
				local c = all[j]
				if c.t == "chest" and not c.gone and c.m.name == a.m.name and math.sqrt((a.sx - c.sx) ^ 2 + (a.sy - c.sy) ^ 2) < 30 then
					if not a.folded then a.m = { t = "chest", name = a.m.name, n = a.m.n or 1, floor = a.m.floor, x = a.m.x, y = a.m.y } a.folded = true end
					a.m.n = a.m.n + (c.m.n or 1)
					c.gone = true
				end
			end
		end
	end
	for i = #all, 1, -1 do if all[i].gone then table.remove(all, i) end end
	local marks, dropped = {}, {}
	local function NearPin(r)
		for _, p in ipairs(pins) do
			if r[1] < p.r[3] + 7 and r[3] > p.r[1] - 7 and r[2] < p.r[4] + 7 and r[4] > p.r[2] - 7 then return true end
		end
		return false
	end
	local function Dist(o, it) return math.sqrt((o.px - it.sx) ^ 2 + (o.py - it.sy) ^ 2) end
	for _, it in ipairs(all) do
		local show = it.t ~= "boss" and (it.t ~= "pass" or view.z >= M.STAIRS_ZOOM
			or (st.here and (it.m.rooms[1] == st.here or it.m.rooms[2] == st.here)))
		if show then
			local full
			if it.t == "chest" and (it.m.n or 1) > 1 then full = "\195\151" .. it.m.n
			elseif it.t == "quest" then full = ("%s %d/%d"):format(it.qq.what or "", it.qq.have or 0, it.qq.need or 1) end
			local options = it.t == "quest" and { full or false, ("%d/%d"):format(it.qq.have or 0, it.qq.need or 1), false } or { full or false, false }
			local put = false
			for _, ct in ipairs(options) do
				local cw = ct and (measure(ct, 11) + 4) or 0
				local r = { it.sx - 11, it.sy - 11, it.sx + 11 + cw, it.sy + 11 }
				if Inside(r) and not Hit(rects, r) and not (ct and NearPin(r)) then
					rects[#rects + 1] = r
					marks[#marks + 1] = { t = it.t, m = it.m, qq = it.qq, x = it.x, y = it.y, sx = it.sx, sy = it.sy, px = it.sx, py = it.sy,
						ct = ct or nil, extra = 0, other = it.other, up = it.up, r = r }
					put = true
					break
				end
			end
			if not put then
				-- no room at its spot: the nearest pin (40) or mark (30) counts it as "+N"
				local host, hd
				for _, p in ipairs(pins) do local dd = Dist(p, it) if dd < 40 and (not hd or dd < hd) then host, hd = p, dd end end
				if not host then
					-- (a chest of the same kind reaches further: its "x11" count may cover the next one)
					for _, mk in ipairs(marks) do
						local reach = (it.t == "chest" and mk.t == "chest" and mk.m.name == it.m.name) and 60 or 30
						local dd = Dist(mk, it)
						if dd < reach and (not hd or dd < hd) then host, hd = mk, dd end
					end
				end
				if host then host.extra = host.extra + 1 put = true end
			end
			-- (at the map's edge or under the zoom buttons it is simply not in view)
			if not put and not Inside({ it.sx - 11, it.sy - 11, it.sx + 11, it.sy + 11 }) then put = true end
			if not put then dropped[#dropped + 1] = it.t .. ":" .. tostring(it.m and (it.m.name or it.t) or (it.qq and it.qq.what) or "") end
		end
	end
	-- 3. the lit room's name first (it is how you know where you are): above the room, its middle, below, right, left
	local labels = {}
	local lit = M.LitRooms(d, st.here, st.floor)
	if #lit > 0 then
		local x0, y0, x1, y1 = M.Box(lit)
		local cx, cy = M.Centre(lit)
		local ax, ay = S(x0, y0)
		local zx, zy = S(x1, y1)
		local ccx, ccy = S(cx, cy)
		local text = st.lastKnown and ("Last known: " .. st.here) or st.here
		local size = st.lastKnown and 12 or 13
		local w, h = measure(text, size) + 2, 15
		local cands = { { (ax + zx) / 2 - w / 2, ay - h - 3 }, { ccx - w / 2, ccy - h / 2 }, { (ax + zx) / 2 - w / 2, zy + 3 },
			{ zx + 4, ccy - h / 2 }, { ax - w - 4, ccy - h / 2 }, { ccx - w / 2, ay - h - 22 } }
		for _, c in ipairs(Order(prev, "room", cands)) do
			local x, y = c[1][1], c[1][2]
			local r = { x, y, x + w, y + h }
			if Inside(r) and not Hit(rects, r) then
				picks.room = c[2]
				rects[#rects + 1] = r
				labels[#labels + 1] = { kind = "room", text = text, size = size, x = x, y = y, w = w, h = h, r = r, wx = cx, wy = cy, sx = ccx, sy = ccy }
				break
			end
		end
	end
	-- 4. boss names: below, right, left, above, further below; nothing may cover a pin or a name
	for _, p in ipairs(pins) do
		local dead = st.dead and st.dead(p.b) or false
		local text = p.b.name
		local sub = p.room and SOMEWHERE or nil
		local w = math.max(measure(text, 11), sub and measure(sub, 10) or 0) + 2
		local h = sub and 25 or 13
		local done = false
		for pass = 1, sub and 2 or 1 do
			if done then break end
			local short = pass == 2
			local lw, lh, ls = w, h, sub
			if short then lw, lh, ls = measure(text, 11) + 2, 13, nil end
			local px, py = p.px, p.py
			local cands = { { px - lw / 2, py + 17 }, { px + 19, py - lh / 2 }, { px - 19 - lw, py - lh / 2 }, { px - lw / 2, py - 17 - lh },
				{ px - lw / 2, py + 30 }, { px + 19, py - lh / 2 + 14 }, { px + 19, py - lh / 2 - 14 }, { px - 19 - lw, py - lh / 2 + 14 },
				{ px - 19 - lw, py - lh / 2 - 14 }, { px - lw / 2, py - 30 - lh }, { px + 15, py + 15 }, { px - 15 - lw, py + 15 } }
			-- by a map edge: below or above, slid along the edge into the map (the name stays by its pin)
			local function Slide(x) return math.max(5, math.min(M.VW - 5 - lw, x)) end
			cands[#cands + 1] = { Slide(px - lw / 2), py + 17 }
			cands[#cands + 1] = { Slide(px - lw / 2), py - 17 - lh }
			local key = text .. (short and "~" or "")
			for _, c in ipairs(Order(prev, key, cands)) do
				local x, y = c[1][1], c[1][2]
				local r = { x, y, x + lw, y + lh }
				if Inside(r) and not Hit(rects, r) then
					picks[key] = c[2]
					rects[#rects + 1] = r
					labels[#labels + 1] = { kind = "boss", text = text, sub = ls, x = x, y = y, w = lw, h = lh, r = r, pin = p,
						cls = dead and "dead" or (p.b.rare and "rare" or nil) }
					done = true
					break
				end
			end
		end
		p.named = done
		if not done then dropped[#dropped + 1] = "name:" .. text end
	end
	-- the checks (shoot.js): nothing off its true spot; nothing but a room-only boss off the floor's rooms
	local moved, air = {}, {}
	local function Check(list, what)
		for _, o in ipairs(list) do
			local name = o.b and o.b.name or (o.m and (o.m.name or o.t)) or (o.qq and o.qq.what) or what
			if math.abs(o.px - o.sx) > 0.5 or math.abs(o.py - o.sy) > 0.5 then moved[#moved + 1] = (o.t or "boss") .. ":" .. tostring(name) end
			if not (o.b and o.room) and o.t ~= "pass" and not M.OnFloor(d, st.floor, o.x, o.y) then air[#air + 1] = (o.t or "boss") .. ":" .. tostring(name) end
		end
	end
	Check(pins, "boss")
	Check(marks, "mark")
	return { pins = pins, marks = marks, labels = labels, moved = moved, air = air, dropped = dropped, picks = picks, rects = rects }
end

--------------------------------------------------------------------------------
-- The dungeon menu: "You are here", Dungeons, Raids
--------------------------------------------------------------------------------

local RAIDS = { mc = true, ony = true, bwl = true, zg = true, aq20 = true, aq40 = true, hyjal = true, barrow = true }

-- The name players know: the dungeon guide's ("The Deadmines"), the raids' list, else the client's file name.
function M.NameOf(key)
	for _, g in ipairs(ns.DungeonGuide and ns.DungeonGuide.All and ns.DungeonGuide.All() or {}) do
		if type(g) == "table" and g.key == key and type(g.name) == "string" then return g.name end
	end
	for _, r in ipairs(ns.Data and ns.Data.Raids or {}) do if r.key == key and r.name then return r.name end end
	local raw = ns.Data and ns.Data.DungeonRooms and ns.Data.DungeonRooms[key]
	return raw and raw.name or key
end

-- { { head = "You are here" | "Dungeons" | "Raids" }, { key, name, here } ... } in the order of Data/Dungeons.lua (by
-- level), every instance we have a map of.
function M.Menu(hereKey)
	local out = {}
	local seen = {}
	local dungeons, raids = {}, {}
	local function Add(key, name)
		if seen[key] or not (ns.Data and ns.Data.DungeonRooms and ns.Data.DungeonRooms[key]) then return end
		seen[key] = true
		local row = { key = key, name = name or ns.Data.DungeonRooms[key].name }
		if RAIDS[key] then raids[#raids + 1] = row else dungeons[#dungeons + 1] = row end
	end
	local guide = ns.DungeonGuide and ns.DungeonGuide.All and ns.DungeonGuide.All() or {}
	for _, g in ipairs(guide) do if type(g) == "table" and g.key then Add(g.key, M.NameOf(g.key)) end end
	for _, r in ipairs(ns.Data and ns.Data.Raids or {}) do if r.key then Add(r.key, M.NameOf(r.key)) end end
	for _, key in ipairs(M.Keys()) do Add(key, M.NameOf(key)) end
	if hereKey and ns.Data.DungeonRooms[hereKey] then
		out[#out + 1] = { head = "You are here" }
		out[#out + 1] = { key = hereKey, name = M.NameOf(hereKey), here = true }
	end
	out[#out + 1] = { head = "Dungeons" }
	for _, r in ipairs(dungeons) do out[#out + 1] = r end
	out[#out + 1] = { head = "Raids" }
	for _, r in ipairs(raids) do out[#out + 1] = r end
	return out
end

-- "3/8": killed of the bosses (rares not counted).
function M.KilledText(bosses, dead)
	local killed, total = 0, 0
	for _, b in ipairs(bosses) do
		if not b.rare then
			total = total + 1
			if dead(b) then killed = killed + 1 end
		end
	end
	return ("%d/%d"):format(killed, total), killed, total
end
