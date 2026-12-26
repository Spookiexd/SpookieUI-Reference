-- Guide > Map and arrow > Rare mobs: the rares on the minimap too (2026-10-05, the user: "..."). Every rare pin near the player (the map's star, 12 px), and for the rare selected on the map
-- (Modules/Guide/Rares.lua) its other spawn points as small markers and its patrol as soft dashes, clipped to the
-- minimap. Hover: the rare card (Modules/Guide/RareCard.lua, as the map pin); click: selects it as on the map (arrow, target button, tracking).
--
-- Nothing of Blizzard's is written: one frame of our own (unnamed, rulebook 8: EllesmereUI sweeps named minimap
-- buttons) parented to Minimap and as large, with our own pins, markers and lines in it. The math is our own
-- (HereBeDragons-style, no library): world position -> offset from the player in yards (Nav.PlayerWorldPosition,
-- the same system as the data: world x north, world y west) -> minimap units through the view radius, turned with
-- the player's facing when "Rotate Minimap" is on, then held to the edge or hidden beyond it.
--   View radius: C_Minimap.GetViewRadius() (in the live dump, references/live/idle/namespaces.txt; Blizzard's own
--   HybridMinimap maps it to half the minimap's width). Without it: Minimap:GetZoom() into the yards-per-radius
--   tables below, indoors by IsIndoors() - never the SetZoom trick HereBeDragons uses to tell indoors (a write).
--   Shape: GetMinimapShape() when an addon defines it (the client has none: rulebook 13), else round.
--   Rotation: cvar rotateMinimap, unless C_Minimap.IsRotateMinimapIgnored(); GetPlayerFacing() radians from north,
--   counter-clockwise. A secret or missing facing while rotating hides the layer (nothing can be placed right).
-- Cost: nothing of its own runs (plan 2026-10-12 Task 26: the shared driver of every minimap layer,
-- Modules/Guide/MinimapTick.lua). While you move, or turn with Rotate Minimap on, its walking tick redraws 10 times a
-- second while a rare (or the selected rare's spawn points or patrol) is within reach of the minimap, else looks every
-- 2 seconds of walking and redraws only when your place or facing changed (audit 2026-10-08 H8: it ran standing
-- still too); standing still nothing runs; no rare on the continent, nothing is drawn (ZONE_CHANGED_NEW_AREA /
-- PLAYER_ENTERING_WORLD look again). On a flight path, a boat or a zeppelin (no moving event) its 5-a-second tick
-- redraws (0.80.2: the pins lay still in the air). Zoom: one redraw. Hidden in instances.
-- Options (Map and arrow > Rare mobs): rareMinimap, rareMinimapOpacity (20-100 %, 60), rareMinimapEdge (rim / hide).

local _, ns = ...

local Nav, Rares = ns.Nav, ns.Rares
local MM = {}
ns.RaresMinimap = MM

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("rare mobs on the minimap")

local PIN_SIZE = 12          -- a rare's pin, high, in minimap units
local EDGE_FACTOR = 0.75     -- a pin held to the rim is this much smaller (as HandyNotes)
local SPAWN_SIZE = 7         -- the selected rare's other spawn points
local DASH, GAP, DASH_WIDTH = 4, 3, 2.5 -- the selected rare's patrol: soft dashes
local MAX_DASHES = 240
local FAST, SLOW = 0.1, 2    -- seconds between redraws while something is near / between looks while nothing is
local RIM_RANGE = 2          -- with the edge pins at the rim: rares out to this many view radii are held to it
local WAKE_MARGIN = 120      -- yards past what can show: the slow look wakes the redraws before a pin appears

-- Yards from the centre to the edge at each zoom level (0 = farthest out), outdoors and indoors: HereBeDragons-Pins'
-- measured minimap sizes halved. Only used when C_Minimap.GetViewRadius is missing.
local RADIUS = {
	outdoor = { [0] = 233 + 1 / 3, [1] = 200, [2] = 166 + 2 / 3, [3] = 133 + 1 / 3, [4] = 100, [5] = 66 + 2 / 3 },
	indoor = { [0] = 150, [1] = 120, [2] = 90, [3] = 60, [4] = 40, [5] = 25 },
}

-- Which quarters of the minimap are round (true) or square, by GetMinimapShape()'s answer: upper left, upper right,
-- lower left, lower right (the names the minimap addons agree on; "CORNER-TOPLEFT" has its top left corner on the
-- screen's corner, so only the lower right quarter is round).
local SHAPES = {
	ROUND = { true, true, true, true },
	SQUARE = { false, false, false, false },
	["CORNER-TOPLEFT"] = { false, false, false, true },
	["CORNER-TOPRIGHT"] = { false, false, true, false },
	["CORNER-BOTTOMLEFT"] = { false, true, false, false },
	["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
	["SIDE-LEFT"] = { false, true, false, true },
	["SIDE-RIGHT"] = { true, false, true, false },
	["SIDE-TOP"] = { false, false, true, true },
	["SIDE-BOTTOM"] = { true, true, false, false },
	["TRICORNER-TOPLEFT"] = { false, true, true, true },
	["TRICORNER-TOPRIGHT"] = { true, false, true, true },
	["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
	["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end

-- db: the settings when the caller has them already (one read per redraw).
local function On(db)
	db = db or Settings()
	return db and db.rareMinimap ~= false and Rares.Mode() ~= "off" or false
end

local function Opacity(db)
	db = db or Settings()
	local percent = db and tonumber(db.rareMinimapOpacity) or 60
	return math.max(0.2, math.min(1, percent / 100))
end

local function AtRim(db)
	db = db or Settings()
	return not (db and db.rareMinimapEdge == "hide")
end

local function InInstance()
	local inside = IsInInstance()
	if issecretvalue(inside) then return true end
	return inside and true or false
end

--------------------------------------------------------------------------------
-- The math
--------------------------------------------------------------------------------

local function ViewRadius()
	local api = C_Minimap and C_Minimap.GetViewRadius
	if api then
		local ok, yards = pcall(api)
		if ok and not issecretvalue(yards) and type(yards) == "number" and yards > 0 then return yards end
	end
	local zoom = Minimap.GetZoom and Minimap:GetZoom()
	if issecretvalue(zoom) or type(zoom) ~= "number" then zoom = 0 end
	local indoors = IsIndoors and IsIndoors()
	local list = (not issecretvalue(indoors) and indoors) and RADIUS.indoor or RADIUS.outdoor
	return list[zoom] or list[0]
end

local function Shape()
	local fn = rawget(_G, "GetMinimapShape")
	if type(fn) == "function" then
		local ok, shape = pcall(fn)
		if ok and not issecretvalue(shape) and type(shape) == "string" and SHAPES[shape] then return SHAPES[shape] end
	end
	return SHAPES.ROUND
end

local function Rotating()
	local on = GetCVar("rotateMinimap")
	if issecretvalue(on) or tostring(on) ~= "1" then return false end
	local api = C_Minimap and C_Minimap.IsRotateMinimapIgnored
	if api then
		local ok, ignored = pcall(api)
		if ok and not issecretvalue(ignored) and ignored == true then return false end
	end
	return true
end

-- upper left 1, upper right 2, lower left 3, lower right 4 (x to the right, y up)
local function Quarter(x, y) return (x >= 0 and 2 or 1) + (y < 0 and 2 or 0) end

local function Inside(v, x, y)
	local r = v.r
	if v.shape[Quarter(x, y)] then return x * x + y * y <= r * r + 0.01 end
	return math.abs(x) <= r + 0.01 and math.abs(y) <= r + 0.01
end

-- Pulled in along its own direction until it lies on the edge.
local function ToEdge(v, x, y)
	local r, f = v.r, nil
	if v.shape[Quarter(x, y)] then f = r / math.sqrt(x * x + y * y) else f = r / math.max(math.abs(x), math.abs(y)) end
	return x * f, y * f
end

-- One table, filled each redraw: the player's place, the minimap's radius (units) and view radius (yards), the
-- shape, and the rotation. nil, why: nothing can be placed now.
local view = {}
local function View()
	view.stamp = nil -- FrameView's: this read is fresh, not one to share
	local continent, north, west = Nav.PlayerWorldPosition()
	if not continent then return nil, "no position" end
	local width = Minimap:GetWidth()
	if issecretvalue(width) or type(width) ~= "number" or width <= 0 then return nil, "no minimap" end
	view.continent, view.north, view.west = continent, north, west
	view.r = width / 2
	view.yards = ViewRadius()
	view.unitsPerYard = view.r / view.yards
	view.shape = Shape()
	view.rotate = false
	if Rotating() then
		local facing = GetPlayerFacing and GetPlayerFacing()
		if issecretvalue(facing) or type(facing) ~= "number" then return nil, "no facing" end
		view.rotate, view.cos, view.sin = true, math.cos(facing), math.sin(facing)
	end
	return view
end

-- The same view, read once per frame for every minimap layer that redraws in it (audit 2026-10-08 M12: the rares,
-- the library books and the route line each read the player's place 10 times a second while you move). GetTime()
-- is the frame's time in the game; only the layers' ticks use this, a redraw on an event reads afresh.
local function FrameView()
	local now = GetTime()
	if view.stamp and view.stamp == now then return view end
	local v, why = View()
	if v then view.stamp = now end
	return v, why
end

-- A world point to minimap units from the centre (x to the right, y up). Unrotated, north is up and west is left;
-- rotated, the world turns by -facing so that where the player faces is up.
local function Project(v, north, west)
	local x, y = v.west - west, north - v.north -- yards east, yards north
	if v.rotate then x, y = x * v.cos + y * v.sin, y * v.cos - x * v.sin end
	return x * v.unitsPerYard, y * v.unitsPerYard
end

-- Yards from the player (0, 0) to the segment a-b, the points as yards north and west of the player.
local function SegmentDistance(n1, w1, n2, w2)
	local dn, dw = n2 - n1, w2 - w1
	local len2 = dn * dn + dw * dw
	local t = len2 > 0 and math.max(0, math.min(1, -(n1 * dn + w1 * dw) / len2)) or 0
	local n, w = n1 + dn * t, w1 + dw * t
	return math.sqrt(n * n + w * w)
end

-- The part of the segment inside the square of half side r (Liang-Barsky): t0, t1 along it, or nil. One edge test
-- per call, in locals (no table per segment: audit 2026-10-08 H8).
local function ClipEdge(p, q, t0, t1)
	if p == 0 then
		if q < 0 then return nil end
		return t0, t1
	end
	local t = q / p
	if p < 0 then
		if t > t1 then return nil end
		if t > t0 then t0 = t end
	else
		if t < t0 then return nil end
		if t < t1 then t1 = t end
	end
	return t0, t1
end

local function ClipToBox(x1, y1, x2, y2, r)
	local dx, dy = x2 - x1, y2 - y1
	local t0, t1 = ClipEdge(-dx, x1 + r, 0, 1)
	if t0 then t0, t1 = ClipEdge(dx, r - x1, t0, t1) end
	if t0 then t0, t1 = ClipEdge(-dy, y1 + r, t0, t1) end
	if t0 then t0, t1 = ClipEdge(dy, r - y1, t0, t1) end
	return t0, t1
end

--------------------------------------------------------------------------------
-- What there is to show
--------------------------------------------------------------------------------

-- The point a rare's pin stands on, on this continent: its first spawn point, else the first point of a patrol (as
-- the map's pin, Rares.lua Placed).
local function PinPoint(rare, continent)
	if not Rares.OnContinent(rare, continent) then return end -- not decoded (plan 2026-10-12 Task 32)
	for _, point in ipairs(Rares.Spawns(rare)) do
		if point[1] == continent then return point end
	end
	for _, path in ipairs(Rares.Paths(rare)) do
		for _, point in ipairs(path) do
			if point[1] == continent then return point end
		end
	end
end

-- The rares the layer may show on a continent (the Rare mobs choice: all, or tameable beasts), kept per continent
-- and choice until the settings change.
local candidates = {}
local lastMode, lastContinent, lastList -- the list asked for last: no key string per redraw
local function Candidates(continent)
	local mode = Rares.Mode()
	if lastList and mode == lastMode and continent == lastContinent then return lastList end
	local key = mode .. ":" .. tostring(continent)
	local list = candidates[key]
	lastMode, lastContinent, lastList = mode, continent, list
	if list then return list end
	list = {}
	for _, rare in ipairs(ns.Data and ns.Data.Rares or {}) do
		if not rare.unplaced and (mode == "all" or rare.tame) then
			local point = PinPoint(rare, continent)
			if point then list[#list + 1] = { rare = rare, point = point } end
		end
	end
	candidates[key] = list
	lastList = list
	return list
end

-- The selected rare, when it has anything on this continent (its cont: nothing decoded).
local function SelectedHere(continent)
	local rare = Rares.Selected()
	if rare and Rares.OnContinent(rare, continent) then return rare end
end

--------------------------------------------------------------------------------
-- The layer: pins, spawn markers, patrol dashes
--------------------------------------------------------------------------------

local layer, lineFrame
local pins, marks, lines = {}, {}, {}
local usedPins, usedMarks, usedLines = 0, 0, 0
local look = 0 -- counts settings changes: a pin sets its picture again after one

local function PinEnter(self)
	if not self.rare then return end
	Rares.ShowCard(self, self.rare)
end

local function TooltipLeave(self)
	Rares.HideCard(self)
	GameTooltip:Hide()
end

local function PinClick(self)
	if self.rare then Rares.Select(self.rare) end
end

local function MarkEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	Rares.SpawnMarkEnter(self)
	GameTooltip:Show()
end

local function Layer()
	if layer then return layer end
	layer = CreateFrame("Frame", nil, Minimap)
	layer:SetAllPoints(Minimap)
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
	lineFrame = CreateFrame("Frame", nil, layer)
	lineFrame:SetAllPoints()
	lineFrame:SetFrameLevel(layer:GetFrameLevel())
	layer:Hide()
	return layer
end

local function PlacePin(rare, x, y, edge)
	usedPins = usedPins + 1
	local pin = pins[usedPins]
	if not pin then
		pin = CreateFrame("Button", nil, layer)
		pin:SetFrameLevel(layer:GetFrameLevel() + 3)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetPoint("CENTER")
		pin:RegisterForClicks("LeftButtonUp")
		pin:SetScript("OnEnter", Guard(PinEnter))
		pin:SetScript("OnLeave", TooltipLeave)
		pin:SetScript("OnClick", Guard(PinClick))
		pins[usedPins] = pin
	end
	if pin.rare ~= rare or pin.edge ~= edge or pin.look ~= look then
		local height = PIN_SIZE * (edge and EDGE_FACTOR or 1)
		Rares.SetPinIcon(pin.icon, rare, height)
		pin:SetSize(height, height)
		pin.rare, pin.edge, pin.look = rare, edge, look
	end
	if pin.x ~= x or pin.y ~= y then -- standing still or a pin far off: the same place, no re-anchor
		pin.x, pin.y = x, y
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", layer, "CENTER", x, y)
	end
	pin:Show()
end

local function PlaceMark(rare, index, point, x, y)
	usedMarks = usedMarks + 1
	local mark = marks[usedMarks]
	if not mark then
		mark = CreateFrame("Button", nil, layer)
		mark:SetFrameLevel(layer:GetFrameLevel() + 2)
		mark:SetSize(SPAWN_SIZE, SPAWN_SIZE)
		mark.icon = mark:CreateTexture(nil, "ARTWORK")
		mark.icon:SetAllPoints()
		mark:SetScript("OnEnter", Guard(MarkEnter))
		mark:SetScript("OnLeave", TooltipLeave)
		mark:SetScript("OnClick", Guard(Rares.SpawnMarkClick))
		marks[usedMarks] = mark
	end
	if mark.rare ~= rare then mark.icon:SetTexture(Rares.SpawnFile(rare), nil, nil, "TRILINEAR") end
	mark.rare, mark.index, mark.total, mark.point = rare, index, Rares.SpawnCount(rare), point
	if mark.x ~= x or mark.y ~= y then
		mark.x, mark.y = x, y
		mark:ClearAllPoints()
		mark:SetPoint("CENTER", layer, "CENTER", x, y)
	end
	mark:Show()
end

local function PlaceLine(x1, y1, x2, y2, color)
	if usedLines >= MAX_DASHES then return end
	usedLines = usedLines + 1
	local line = lines[usedLines]
	if not line then
		line = lineFrame:CreateLine(nil, "ARTWORK")
		line:SetTexture(Rares.SOFT_LINE, "CLAMP", "CLAMP", "TRILINEAR")
		line:SetThickness(DASH_WIDTH)
		lines[usedLines] = line
	end
	line:SetVertexColor(color[1], color[2], color[3], 1)
	line:SetStartPoint("CENTER", layer, x1, y1)
	line:SetEndPoint("CENTER", layer, x2, y2)
	line.x1, line.y1, line.x2, line.y2 = x1, y1, x2, y2 -- read by docs/harness/run.lua
	line:Show()
end

-- One patrol segment as dashes: clipped to the minimap's square first, then each dash kept only when both its ends
-- are inside the minimap's shape. The dashes are counted from the segment's own start, so they stay put on the
-- ground while the player moves.
local function DrawSegment(v, x1, y1, x2, y2, color)
	local t0, t1 = ClipToBox(x1, y1, x2, y2, v.r)
	if not t0 or t1 <= t0 then return end
	local dx, dy = x2 - x1, y2 - y1
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1e-6 then return end
	local ux, uy = dx / length, dy / length
	local from, to = t0 * length, t1 * length
	local period = DASH + GAP
	local at = math.floor(from / period) * period
	while at < to and usedLines < MAX_DASHES do
		local a, b = math.max(at, from), math.min(at + DASH, to)
		if b > a then
			local ax, ay, bx, by = x1 + ux * a, y1 + uy * a, x1 + ux * b, y1 + uy * b
			if Inside(v, ax, ay) and Inside(v, bx, by) then PlaceLine(ax, ay, bx, by, color) end
		end
		at = at + period
	end
end

-- The selected rare's other spawn points (not the one its pin stands on) inside the minimap, and its patrols as
-- dashes. Returns whether any of it is within wake yards of the player. All of it farther than that (its box): nothing
-- of it can show, and nothing is decoded.
local function DrawSelected(v, rare, wake)
	if not Rares.Within(rare, v.north, v.west, wake) then return false end
	local near = false
	local spawns = Rares.Spawns(rare) -- held first: PinPoint's point is one of these (compared below)
	local pinPoint = PinPoint(rare, v.continent)
	if #spawns > 1 then
		for index, point in ipairs(spawns) do
			if point[1] == v.continent then
				local dn, dw = point[2] - v.north, point[3] - v.west
				if dn * dn + dw * dw <= wake * wake then near = true end
				if point ~= pinPoint then
					local x, y = Project(v, point[2], point[3])
					if Inside(v, x, y) then PlaceMark(rare, index, point, x, y) end
				end
			end
		end
	end
	local color = Rares.PatrolColor(rare)
	for _, path in ipairs(Rares.Paths(rare)) do
		-- Walked by index; a loop is closed (as on the map) by one more segment back to the first point.
		local count = #path
		local last = (not path.linear and count > 2) and count + 1 or count
		for i = 2, last do
			local a, b = path[i - 1], path[i] or path[1]
			if a[1] == v.continent and b[1] == v.continent then
				local n1, w1, n2, w2 = a[2] - v.north, a[3] - v.west, b[2] - v.north, b[3] - v.west
				if SegmentDistance(n1, w1, n2, w2) <= wake then
					near = true
					local x1, y1 = Project(v, a[2], a[3])
					local x2, y2 = Project(v, b[2], b[3])
					DrawSegment(v, x1, y1, x2, y2, color)
				end
			end
		end
	end
	return near
end

local function HideFrom(list, from)
	for i = from + 1, #list do list[i]:Hide() end
end

local function HideAll()
	usedPins, usedMarks, usedLines = 0, 0, 0
	HideFrom(pins, 0)
	HideFrom(marks, 0)
	HideFrom(lines, 0)
	if layer then layer:Hide() end
end

-- Where the last redraw stood: the slow look redraws only when the place or the facing changed since.
local drawn = {}

-- One redraw. Returns whether anything is within reach (else the redraws stop until the slow look finds something).
-- v: a view the caller read already (the tick's FrameView, the look's View).
local function Draw(v)
	local db = Settings()
	if not On(db) or InInstance() then HideAll() return false end
	v = v or View()
	if not v then HideAll() return false end
	drawn.continent, drawn.north, drawn.west, drawn.rotate, drawn.cos = v.continent, v.north, v.west, v.rotate, v.cos
	Layer()
	local Tk = ns.MinimapTick if Tk and Tk.Anchor then Tk.Anchor(layer, v, pins) end -- (where these pins are drawn from: the glide, MinimapTick.lua)
	usedPins, usedMarks, usedLines = 0, 0, 0
	local rim = AtRim(db)
	local show = v.yards * (rim and RIM_RANGE or 1.42) -- 1.42: a square minimap's corners reach that far
	local wake = show + WAKE_MARGIN
	local near = false
	for _, entry in ipairs(Candidates(v.continent)) do
		local point = entry.point
		local dn, dw = point[2] - v.north, point[3] - v.west
		local d2 = dn * dn + dw * dw
		if d2 <= wake * wake then near = true end
		if d2 <= show * show then
			local x, y = Project(v, point[2], point[3])
			local inside = Inside(v, x, y)
			if inside or rim then
				if not inside then x, y = ToEdge(v, x, y) end
				PlacePin(entry.rare, x, y, not inside)
			end
		end
	end
	local selected = SelectedHere(v.continent)
	if selected and DrawSelected(v, selected, wake) then near = true end
	HideFrom(pins, usedPins)
	HideFrom(marks, usedMarks)
	HideFrom(lines, usedLines)
	layer:SetAlpha(Opacity(db))
	layer:SetShown(usedPins + usedMarks + usedLines > 0)
	return near
end

--------------------------------------------------------------------------------
-- When it runs: through the shared minimap driver (Modules/Guide/MinimapTick.lua; plan 2026-10-12 Task 26, audit I2):
-- while you walk (or turn a rotating minimap) 10 redraws a second while something is near, else a look every SLOW
-- seconds of walking, which redraws only when your place or facing changed; 5 a second on a flight, a boat or a
-- zeppelin; once where you stop or land. Nothing of its own runs: no ticker, no OnUpdate (until 0.89: a 2-second look
-- standing still too).
--------------------------------------------------------------------------------

local Ticks = ns.MinimapTick
local tickLayer -- this layer on the shared driver
local near = false
local active = false -- MM.Refresh found something to show on this continent
local idle = 0 -- seconds walked since the last look while nothing was near

local function Look()
	local v = View()
	if v and drawn.continent == v.continent and drawn.north == v.north and drawn.west == v.west
		and drawn.rotate == v.rotate and (not v.rotate or drawn.cos == v.cos) then
		return -- not moved: the pins are where they were
	end
	near = Draw(v)
end

-- The shared driver's call: where you stopped or landed (ended), a ride's tick, a walking tick.
local function OnTick(shared, ended, carriedTick)
	if not active then return end
	if ended or carriedTick or near then
		idle = 0
		near = Draw((shared and not ended) and FrameView() or nil)
		return
	end
	idle = idle + FAST
	if idle >= SLOW then
		idle = 0
		Look()
	end
end

local function Stop()
	near, active, idle = false, false, 0
	HideAll()
end

local events = CreateFrame("Frame")
local EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "MINIMAP_UPDATE_ZOOM" }

-- Settings changed (settingsChanged: the candidates and the pictures again), a new selection, a new zone: start,
-- go on or stop. No rare at all on this continent: nothing to draw.
function MM.Refresh(settingsChanged)
	if settingsChanged then
		candidates, lastList = {}, nil
		look = look + 1
	end
	events:UnregisterAllEvents()
	if not On() then
		Stop()
	else
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		local continent = not InInstance() and Nav.PlayerWorldPosition()
		if InInstance() or (continent and #Candidates(continent) == 0 and not SelectedHere(continent)) then
			Stop()
		else
			active = true
			near = Draw()
		end
	end
	if Ticks then Ticks.Refresh() end
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "MINIMAP_UPDATE_ZOOM" then
		if active then near = Draw() end -- once, at the new zoom
		return
	end
	MM.Refresh() -- a loading screen or a new zone
end))

if Ticks then
	tickLayer = Ticks.Listen(OnTick, { on = function() return On() end, walk = function() return active end, every = FAST })
end

-- The minimap math, shared with the mailbox and spirit healer pins (Modules/Guide/MapExtras.lua): View() fills and
-- returns the view (or nil, why), Project(view, north, west) gives minimap units, Inside(view, x, y) the shape test.
MM.View, MM.Project, MM.Inside = View, Project, Inside

-- (0.99.592-593 hid our quest givers and mailboxes where the game draws its own, measured at the Bloodhoof Wanted Poster:
-- out to 0.78 of the view radius. Undercity showed the game draws an NPC's icon only once it has the NPC, much closer
-- there: no icon at all in between - reports 20261222-013206 and 013323. Ours show always again, as large as the game's.)
MM.FrameView = FrameView -- the same, read once per frame: for a layer's 10-a-second tick (LibraryBooks.lua, RouteLine.lua)
MM.ToEdge = ToEdge -- the Library Books on the minimap hold a book past the edge at the rim (LibraryBooks.lua)

-- docs/harness/run.lua
function MM.StateForTest()
	return {
		layer = layer, pins = pins, marks = marks, lines = lines, usedPins = usedPins, usedMarks = usedMarks, usedLines = usedLines,
		fast = Ticks ~= nil and Ticks.Walking(tickLayer) and near or false, ticker = nil,
		driver = Ticks and Ticks.StateForTest().driver, events = events, near = near, active = active,
	}
end
MM.DrawForTest = Draw
MM.LookForTest = Look
