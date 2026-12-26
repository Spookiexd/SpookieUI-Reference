-- Patrols on the world map (0.99.513; the user 2026-12-13, on what the map lacked: patrol paths for quest mobs - "..."; until now only a rare's patrol was drawn, Rares.lua). The path a creature walks, as a soft line
-- on the map:
--   * under the mouse: the marker of a quest's mob (Quest objectives, QuestObjectives.lua) or of a creature you found
--     (Find anything, FindWorld.lua) shows the paths that pass by that very marker;
--   * while the arrow leads to such a marker (a click on it): its paths stay, fainter, until the arrow goes elsewhere.
-- Data: Data/World.lua's paths (data-sources/build-world.js: the database's waypoints of every creature that walks 60
-- yards or more, thinned; FindWorld.lua W.Paths). A creature is named by its marker's own words: an objective's mob,
-- a found thing's name.
-- The line: the quest gold over a wider dark one, both the rare patrol's own soft line (Rares.SOFT_LINE: one look for
-- every patrol on the map), its corners rounded (each stretch between two waypoints drawn as STEPS short pieces of a
-- curve through them). It fades in over FADE_IN seconds and out over FADE_OUT; with Reduce motion, at once.
-- Only on a zone's own map, where those markers are. Nothing is made until a marker with a path is first pointed at;
-- no event, no ticker, no OnUpdate of its own (the fades are Motion's). Off = free.

local _, ns = ...

local Nav = ns.Nav
local Guard = ns.Guard("map patrols")
local Motion = ns.Motion

local Patrols = {}
ns.Patrols = Patrols

local NONE = {}
local STEPS = 4                -- pieces of curve between two waypoints
local NEAR = 0.035             -- of the map: a path passes "by" a marker when a waypoint lies this close
local LINE, EDGE, EDGE_ALPHA = 4, 9, 0.55
local HOVER_ALPHA, KEPT_ALPHA = 1, 0.6
local FADE_IN, FADE_OUT = 0.15, 0.2
local GOLD = { 1, 0.82, 0 }
Patrols.STEPS, Patrols.NEAR = STEPS, NEAR

local view            -- what the last drawing pass gave: { overlay, mapID, scale, width, height }
local pools = {}      -- "hover" / "kept" -> { frame, lines, used, key }
local hovered         -- { name, x, y } of the marker under the mouse

--------------------------------------------------------------------------------
-- Which paths
--------------------------------------------------------------------------------

-- The creature a marker or the arrow's target is of: a quest objective's mob (its marker's title; its place's note),
-- a found creature (the thing's own name).
local function NameOf(data)
	if type(data) ~= "table" then return nil end
	if data.objective or data.found then return data.title end
	-- 0.99.624 (report 20261224-045055, the Centaur Pariah's "!" at 50.4, 86.7 and the Pariah himself beside the player
	-- at 43.6, 84.9: "..." - the database has him on a walk of 52 points along that stretch): a quest
	-- giver's marker shows the path he walks too (AvailableQuests.lua: its title is the giver's name).
	if data.kind == "availableQuest" then return data.title end
	return nil
end
Patrols.NameOf = NameOf
local function TargetName(target)
	if type(target) ~= "table" then return nil end
	-- (an objective's place: title the quest's, note the mob's; a found thing's: title the thing's)
	if target.logQuest then return target.note end
	return target.title
end

-- The paths of a creature that pass by a point of the shown zone map: { { linear, { x, y } ... } ... }.
function Patrols.Near(name, mapID, x, y)
	local W = ns.FindWorld
	if not (W and W.CreaturePaths and name and mapID and x and y) then return NONE end
	local out = {}
	for _, path in ipairs(W.CreaturePaths(name, mapID)) do
		for _, p in ipairs(path) do
			if math.abs(p[1] - x) <= NEAR and math.abs(p[2] - y) <= NEAR then
				out[#out + 1] = path
				break
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- The line
--------------------------------------------------------------------------------

-- A path's points with its corners rounded: a Catmull-Rom curve through the waypoints, STEPS pieces a stretch. A path
-- that goes round is closed; one walked there and back ends where it ends.
function Patrols.Curve(path)
	local n = #path
	if n < 2 then return {} end
	local closed = not path.linear and n > 2
	local function At(i)
		if closed then return path[(i - 1) % n + 1] end
		return path[math.max(1, math.min(n, i))]
	end
	local out = {}
	local last = closed and n or (n - 1)
	for i = 1, last do
		local p0, p1, p2, p3 = At(i - 1), At(i), At(i + 1), At(i + 2)
		for step = 0, STEPS - 1 do
			local t = step / STEPS
			local t2, t3 = t * t, t * t * t
			out[#out + 1] = {
				0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3),
				0.5 * ((2 * p1[2]) + (-p0[2] + p2[2]) * t + (2 * p0[2] - 5 * p1[2] + 4 * p2[2] - p3[2]) * t2 + (-p0[2] + 3 * p1[2] - 3 * p2[2] + p3[2]) * t3),
			}
		end
	end
	local finish = At(last + 1)
	out[#out + 1] = { finish[1], finish[2] }
	return out
end

local function Pool(slot)
	local pool = pools[slot]
	if pool or not view then return pool end
	local frame = CreateFrame("Frame", nil, view.overlay)
	frame:SetAllPoints()
	frame:SetFrameLevel(Nav.MapLevel("line")) -- under the pins, with the route line and a rare's patrol
	frame:Hide()
	pool = { frame = frame, lines = {}, used = 0 }
	pools[slot] = pool
	return pool
end

local function PoolLine(pool, x1, y1, x2, y2, thickness, r, g, b, a, sub)
	pool.used = pool.used + 1
	local line = pool.lines[pool.used]
	if not line then
		line = pool.frame:CreateLine(nil, "ARTWORK")
		pool.lines[pool.used] = line
	end
	line:SetDrawLayer("ARTWORK", sub)
	local soft = ns.Rares and ns.Rares.SOFT_LINE
	if soft then
		-- (our own Media file: the only art a filter is ever passed for, NavigationMap.lua's header)
		line:SetTexture(soft, "CLAMP", "CLAMP", "TRILINEAR")
		line:SetVertexColor(r, g, b, a)
	else
		line:SetVertexColor(1, 1, 1, 1)
		line:SetColorTexture(r, g, b, a)
	end
	line:SetThickness(thickness)
	line:SetStartPoint("TOPLEFT", pool.frame, x1, -y1)
	line:SetEndPoint("TOPLEFT", pool.frame, x2, -y2)
	line:Show()
end

local function Fade(pool, to, seconds, done)
	local from = pool.frame:GetAlpha()
	if Motion and Motion.Run and not Motion.reduced then
		Motion.Run(pool, "fade", seconds, 0, function(p) pool.frame:SetAlpha(from + (to - from) * p) end, done)
	else
		if Motion and Motion.Stop then Motion.Stop(pool, "fade") end
		pool.frame:SetAlpha(to)
		if done then done() end
	end
end

-- A slot's paths drawn (or taken away when there are none): the same paths again only keep their line.
local function Show(slot, key, paths, alpha)
	local pool = pools[slot]
	if #paths == 0 or not view then
		if pool and pool.key then
			pool.key = nil
			Fade(pool, 0, FADE_OUT, function() if not pool.key then pool.frame:Hide() end end)
		end
		return
	end
	pool = Pool(slot)
	if not pool then return end
	if pool.key == key and pool.scale == view.scale then return end
	local fresh = pool.key ~= key
	pool.key, pool.scale = key, view.scale
	for i = 1, pool.used do pool.lines[i]:Hide() end
	pool.used = 0
	local width, height, scale = view.width, view.height, view.scale
	for _, path in ipairs(paths) do
		local curve = Patrols.Curve(path)
		for i = 2, #curve do
			local x1, y1, x2, y2 = curve[i - 1][1] * width, curve[i - 1][2] * height, curve[i][1] * width, curve[i][2] * height
			if (x2 - x1) ^ 2 + (y2 - y1) ^ 2 > 1e-8 then
				PoolLine(pool, x1, y1, x2, y2, EDGE / scale, 0, 0, 0, EDGE_ALPHA, 0)
				PoolLine(pool, x1, y1, x2, y2, LINE / scale, GOLD[1], GOLD[2], GOLD[3], 1, 1)
			end
		end
	end
	pool.frame:Show()
	if fresh then
		pool.frame:SetAlpha(0)
		Fade(pool, alpha, FADE_IN)
	else
		if Motion and Motion.Stop then Motion.Stop(pool, "fade") end
		pool.frame:SetAlpha(alpha)
	end
end

local function ZoneMap(mapID)
	local info = mapID and ns.Call(C_Map.GetMapInfo, mapID)
	local zone = Enum and Enum.UIMapType and ns.Plain(Enum.UIMapType.Zone, "number") or 3
	return type(info) == "table" and ns.Plain(info.mapType, "number") == zone
end

-- Both slots for the view as it is now.
local function Refresh()
	if not view then return end
	local mapID = view.mapID
	local zone = ZoneMap(mapID)
	local hover = zone and hovered and Patrols.Near(hovered.name, mapID, hovered.x, hovered.y) or NONE
	Show("hover", hovered and (hovered.name .. "|" .. hovered.x .. "|" .. hovered.y .. "|" .. tostring(mapID)) or nil, hover, HOVER_ALPHA)
	local target = Nav.GetTarget and Nav.GetTarget()
	local name = TargetName(target)
	local kept = NONE
	-- (where the arrow's target lies on the shown map: a marker's place is a point of this map, a row's a world point)
	local tx, ty
	if zone and name and Nav.PlaceOnMap then tx, ty = Nav.PlaceOnMap(target, mapID) end
	if tx and ty then
		-- (the marker under the mouse is drawn by the other slot already)
		if not (hovered and hovered.name == name and math.abs(hovered.x - tx) < 1e-6 and math.abs(hovered.y - ty) < 1e-6) then
			kept = Patrols.Near(name, mapID, tx, ty)
		end
	end
	Show("kept", (name and tx) and (name .. "|" .. tostring(tx) .. "|" .. tostring(ty) .. "|" .. tostring(mapID)) or nil, kept, KEPT_ALPHA)
end

-- Nav.AddDrawing: with the pins (a map change, a zoom step, a refresh).
local function Draw(overlay, mapID, scale, width, height)
	view = { overlay = overlay, mapID = mapID, scale = scale, width = width, height = height }
	-- (nothing of ours yet and nobody pointed at or led to: nothing to do)
	if not (hovered or pools.hover or pools.kept or (Nav.GetTarget and Nav.GetTarget())) then return end
	Refresh()
end
Nav.AddDrawing(Guard(Draw))

-- The marker under the mouse (NavigationMap.lua Nav.OnPinHover: a pin, or nil when the mouse left one).
local function Hover(pin)
	local data = pin and pin.data
	local name = NameOf(data)
	local now = name and data.x and data.y and { name = name, x = data.x, y = data.y } or nil
	if (now and now.name) == (hovered and hovered.name) and (now and now.x) == (hovered and hovered.x) and (now and now.y) == (hovered and hovered.y) then return end
	hovered = now
	Refresh()
end
if Nav.OnPinHover then Nav.OnPinHover(Guard(Hover)) end

-- docs/harness/patrols.lua
function Patrols.StateForTest() return { view = view, pools = pools, hovered = hovered } end
Patrols.DrawForTest, Patrols.HoverForTest = Draw, Hover
function Patrols.Forget()
	for _, pool in pairs(pools) do
		if Motion and Motion.Stop then Motion.Stop(pool, "fade") end
		pool.frame:Hide()
	end
	pools, view, hovered = {}, nil, nil
end
