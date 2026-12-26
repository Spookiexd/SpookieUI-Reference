-- Guide > Dungeon runs: the world map's dungeon map and its panel (wave 5, docs/mockups/wave5.html section 8; the one
-- dungeon view since 2026-11-19, docs/mockups/dungeon-panel-v2.html and its spec, with the user's answers).
-- When the world map (M) opens inside a dungeon we have a picture of, our map is laid over the map canvas: the game's
-- own art of the dungeon (Terrain: the client's old WorldMap art per floor, Data/DungeonMaps.lua, or its minimap tiles,
-- Data/DungeonTileMaps.lua) or the hand-drawn map SpookieUI Map carries for WoW Forever's own dungeons (Drawn: the
-- bridge's Spookie.DungeonDrawn), with the bosses, the entrance and the quests inside where the Terrain places them.
-- Beside the map stands the one panel (Blizzard's ButtonFrameTemplate): the floor box, Bosses | Quests, Drawn |
-- Terrain where both exist; the bosses in kill order with the chosen one's loot below, or the dungeon's quests
-- (SpookieUI's own, Modules/Guide/Dungeons.lua ForMap); "Right-Click the map to zoom out" and "Dungeon loot" in its
-- button bar. A right-click on our map takes the world map to the dungeon's entrance (SpookieUI Map's glide, the
-- bridge's Spookie.ShowEntrance) and ours steps aside; a choice in the panel (a floor, a picture, a boss) brings it
-- back. SpookieUI Map's own dungeon view is pinned off (the bridge's PINNED dungeonMaps): one dungeon map.
--
-- Taint (rulebook "Map, quests, minimap", "Two map taint vectors", "World map: Blizzard's pins sit at frame level 2000+"):
-- HOOKS ONLY. WorldMapFrame:HookScript("OnShow" / "OnHide" / "OnSizeChanged") and the EventRegistry callback
-- "MapCanvas.MapSet" for a map change (no method hook: rulebook "hooksecurefunc on a Blizzard manager frame");
-- reads of GetCanvasContainer, GetMapID, GetFrameStrata, sizes and scales. Never SetMapID, never a field written on
-- WorldMapFrame or any of its tables, the quest log untouched, no reparenting. The overlay is our own frame on the
-- canvas container (all points) in its own strata, one above the map's (HIGH over the usual MEDIUM; read again each
-- time the map shows, the game rule sets it there) - no level arithmetic on Blizzard's pins; the panel is our own frame
-- on UIParent anchored to the map, placed again when the map changes size. The right-click's glide is SpookieUI Map's
-- own (OpenMap's code through the bridge), never in combat. If the client blocks a protected map call of SpookieUI
-- while our map is up (ADDON_ACTION_BLOCKED / FORBIDDEN naming a world map / canvas function, Owned below), the map
-- turns itself off for the session and says so: the fallback is the panel's Map view in Dungeon loot (the tracker
-- header opens it too).
--
-- The panel builder hands over its two ways in: Overlay.SetHandlers({ openLoot = fn(key, npc), openMap = fn(key) }).

local _, ns = ...

local Overlay = {}
ns.DungeonMapOverlay = Overlay

local Guard = ns.Guard("dungeon map")

local ART_W, ART_H = 1002, 668  -- the classic WorldMap art: 4 x 3 tiles of 256, the visible 1002 x 668
local TILE = 256
local PANEL_SCALE = 0.571       -- the panel's Map view draws the art at this scale with 42-unit pins
local PIN = 42
-- The panel (spec "Layout", units): 340 wide and as high as the map, TOPLEFT on the map's TOPRIGHT + 6.
local JOURNAL_W = 340
local GAP = 6
local INSET_TOP, INSET_TOP_FLOORS = 60, 90 -- the inset's top: under the tabs (the floor box above them: 90)
local BAR_H = 26                          -- the button bar under the inset
local LX = 8                              -- the header column inside the inset (window x 12)
local ROW_W, ROW_H, ROW_STEP = 300, 38, 41
local NX = 40                             -- the text column inside a row (icon column 5..33)
local LIST_TOP = 28                       -- the boss list under the run line
local LOOT_H, LOOT_STEP, LOOT_ROWS = 34, 36, 4
local LOOT_HEAD = 24                      -- "Loot", the boss and "Chance" over the loot rows
local TAB_H, TAB_MIN_W = 26, 72
local FLOOR_BOX_W, FLOOR_BOX_H = 210, 24
local BUTTON_W, BUTTON_H = 112, 22
local HEAD_H = 26                         -- a quest group's header
local QROW_H, QDONE_H = 38, 26            -- a quest row; a completed one (one line)
-- Motion (spec "Motion", DESIGN.md 3): the chosen-row mark slides, new loot fades in, the list glides to a floor's
-- first boss, a new picture cross-fades; nothing in combat, all instant with Reduce motion (ns.LFGArt.Animate).
local MARK_SLIDE, LOOT_FADE, LIST_GLIDE, PICTURE_FADE, PIN_PULSE = 0.14, 0.12, 0.28, 0.2, 0.28
local GREEN = { 0.25, 0.75, 0.25 }
local DEFEATED = { 0.1, 1, 0.1 }          -- GREEN_FONT_COLOR (read live below when the client has it)
local GREY = { 0.62, 0.62, 0.62 }
local SILVER = { 0.75, 0.75, 0.75 }
local GOLD = { 1, 0.82, 0 }
local HI = { 1, 1, 1, 0.88 }
local WHITE = { 1, 1, 1 }

local db
local built = false
local overlay, journal
local pins = {}
local chosenFloor, chosenBoss = {}, {} -- this session: chosenFloor["key:picture"], chosenBoss[key]
local chosenPicture = {}               -- key -> "drawn" | "terrain" (this session; Drawn first where both exist)
local bossByUser = {}                  -- key -> true while the chosen boss is the player's own pick
local chosenTab = "bosses"
local userOff = false   -- our map stepped aside (a right-click, the map browsed away): until the map opens again
local unsafe = false    -- the client blocked us while our map was up: off for the session
local shownMapID        -- the map ID Blizzard showed when ours went up
local handlers = {}
local blockedCount = 0

local function A() return ns.LFGArt end
local IsPlain = ns.IsPlain
local function On(option) return ns.DungeonRuns and ns.DungeonRuns.Option(option) or false end
local function Color(fs, c, alpha) fs:SetTextColor(c[1], c[2], c[3], alpha or c[4] or 1) end

local function Animate(owner, slot, duration, delay, step, done)
	if A() then return A().Animate(owner, slot, duration, delay, step, done) end
	step(1)
	if done then done() end
end

local function Font(parent, layer, object, size)
	if A() then return A().Font(parent, layer, object, size) end
	local fs = parent:CreateFontString(nil, layer, object)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function SetPiece(texture, piece, fallbackAtlas)
	if A() then return A().Set(texture, piece) end
	if fallbackAtlas then texture:SetAtlas(fallbackAtlas) end
end

-- A Blizzard colour global ({ r, g, b } of a ColorMixin) or the stand-in given.
local function GlobalColor(name, fallback)
	local c = rawget(_G, name)
	if type(c) == "table" and type(c.r) == "number" then return { c.r, c.g, c.b } end
	return fallback
end

-- The bridge to SpookieUI Map (OpenMapAPI.Spookie), or nil when the map folder is not loaded.
local function Bridge()
	local api = rawget(_G, "OpenMapAPI")
	local bridge = type(api) == "table" and api.Spookie
	return type(bridge) == "table" and bridge or nil
end

--------------------------------------------------------------------------------
-- Data (read defensively: Data/DungeonMaps.lua may lack a dungeon, a floor or a field)
--------------------------------------------------------------------------------

-- DungeonMaps[key] = { floors = { { name, tiles = { fileIDs }, cols, rows, [width, height], inClient } }, pins (or
-- bosses) = { { npc, floor, x, y, rare, place } }, entrances = { { floor, x, y, name } } (or entrance = { floor, x, y }) }
-- -> the table, or nil when it has no floor with art in the client. A pin with place = true has no position yet.
-- Forever's own dungeons have no WorldMap art: their floors come from Data/DungeonTileMaps.lua (the client's minimap
-- tiles, kind = "minimap", crop, world bounds), joined here with DungeonMaps' pins and entrances into one view (made on
-- the first read, kept while both source tables stay the same). Only for a dungeon DungeonMaps gives its instance map
-- (map =, the open ones Dungeon runs knows): the four not open yet keep no Map view until build-dungeonmaps.js lists
-- them, then their tile floor shows by itself.
local function HasArt(floors)
	if type(floors) ~= "table" then return false end
	for _, floor in ipairs(floors) do
		if type(floor) == "table" and type(floor.tiles) == "table" and #floor.tiles > 0 and floor.inClient ~= false then return true end
	end
	return false
end
local joined = setmetatable({}, { __mode = "k" })
local function MapData(key)
	local all = ns.Data and ns.Data.DungeonMaps
	local data = type(all) == "table" and key and all[key]
	if type(data) ~= "table" then return nil end
	if HasArt(data.floors) then return data end
	if not data.map then return nil end
	local tileMaps = ns.Data and ns.Data.DungeonTileMaps
	local floors = type(tileMaps) == "table" and key and tileMaps[key]
	if not HasArt(floors) then return nil end
	local view = joined[floors]
	if not (view and view.source == data) then
		view = { source = data, view = { map = data.map, pins = data.pins, bosses = data.bosses, entrances = data.entrances, entrance = data.entrance, floors = floors } }
		joined[floors] = view
	end
	return view.view
end
Overlay.MapData = MapData

-- The pieces of a floor's art in its own units times k: { index, file, x, y, w, h, l, r, t, b } (texture coords).
-- The classic floors: whole 256 tiles row-major from the art's corner. A minimap floor (kind = "minimap"): its tiles
-- shifted by the crop (crop.x / crop.y tiles), each cut to the crop's rect with its texture coords cut to match, an
-- empty tile (0) left out.
function Overlay.TilePieces(floor, k)
	local w, h, cols = Overlay.FloorSize(floor)
	local crop = floor.kind == "minimap" and type(floor.crop) == "table" and floor.crop or nil
	local cx, cy = crop and (tonumber(crop.x) or 0) * TILE or 0, crop and (tonumber(crop.y) or 0) * TILE or 0
	local out = {}
	for index, file in ipairs(floor.tiles) do
		local col, row = (index - 1) % cols, math.floor((index - 1) / cols)
		local x0, y0 = col * TILE - cx, row * TILE - cy
		if not crop then
			out[#out + 1] = { index = index, file = file, x = x0 * k, y = y0 * k, w = TILE * k, h = TILE * k, l = 0, r = 1, t = 0, b = 1 }
		elseif type(file) == "number" and file > 0 then
			local ax, ay = math.max(x0, 0), math.max(y0, 0)
			local bx, by = math.min(x0 + TILE, w), math.min(y0 + TILE, h)
			if bx - ax > 0.01 and by - ay > 0.01 then
				out[#out + 1] = { index = index, file = file, x = ax * k, y = ay * k, w = (bx - ax) * k, h = (by - ay) * k,
					l = (ax - x0) / TILE, r = (bx - x0) / TILE, t = (ay - y0) / TILE, b = (by - y0) / TILE }
			end
		end
	end
	return out
end

-- A minimap floor's empty tiles are its flat fill colour { r, g, b } (drawn under the art), or nil.
function Overlay.Fill(floor)
	local fill = floor.kind == "minimap" and type(floor.fill) == "table" and floor.fill or nil
	if fill and type(fill[1]) == "number" and type(fill[2]) == "number" and type(fill[3]) == "number" then return fill end
	return nil
end

--------------------------------------------------------------------------------
-- You are here (minimap floors: world bounds known)
--------------------------------------------------------------------------------

-- The instance the player is in (GetInstanceInfo's instanceID = the instance map ID), or nil.
local function InstanceHere()
	if not GetInstanceInfo then return nil end
	local ok, _, _, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if ok and IsPlain(instanceID) and type(instanceID) == "number" then return instanceID end
	return nil
end

-- The player on a minimap floor: x, y (fractions of the crop) and the facing (radians, or nil); nil when the player is
-- not in that floor's instance, the client gives no plain position there (UnitPosition: nil, (0, 0) or a secret), or
-- the point lies off the crop. UnitPosition's first two values are world north and west (rulebook, 2026-10-13).
function Overlay.PlayerSpot(floor)
	local world = type(floor) == "table" and floor.kind == "minimap" and floor.world
	if type(world) ~= "table" or not floor.instance or not UnitPosition then return nil end
	if InstanceHere() ~= floor.instance then return nil end
	local ok, north, west, _, instance = pcall(UnitPosition, "player")
	if not ok or not IsPlain(north) or not IsPlain(west) or type(north) ~= "number" or type(west) ~= "number" then return nil end
	if north == 0 and west == 0 then return nil end
	if IsPlain(instance) and type(instance) == "number" and instance ~= floor.instance then return nil end
	local n, s, wy, e = tonumber(world.north), tonumber(world.south), tonumber(world.west), tonumber(world.east)
	if not (n and s and wy and e) or n == s or wy == e then return nil end
	local x, y = (wy - west) / (wy - e), (n - north) / (n - s)
	if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
	local facing
	if GetPlayerFacing then
		local okF, value = pcall(GetPlayerFacing)
		if okF and IsPlain(value) and type(value) == "number" then facing = value end
	end
	return x, y, facing
end

-- The arrow (Blizzard's world map player pin, UI-WorldMapArrow) on a frame of the view; it reads the position ten
-- times a second while shown. Shown only while a minimap floor of the instance the player is in is up (ShowPlayer),
-- so nothing runs anywhere else.
local function PlayerUpdate(self, elapsed)
	self.elapsed = (self.elapsed or 0) + elapsed
	if self.elapsed < 0.1 then return end
	self.elapsed = 0
	local x, y, facing = Overlay.PlayerSpot(self.floor)
	if not x then
		self.arrow:Hide()
		self.spot = nil
		return
	end
	local px, py = self.place(x, y)
	self:ClearAllPoints()
	self:SetPoint("CENTER", self:GetParent(), "TOPLEFT", px, -py)
	self.arrow:SetRotation(facing or 0)
	self.arrow:Show()
	self.spot = { x = x, y = y }
end
local GuardedPlayerUpdate = Guard(PlayerUpdate)

function Overlay.NewPlayerArrow(parent, size)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetSize(size, size)
	frame.arrow = frame:CreateTexture(nil, "OVERLAY", nil, 7)
	frame.arrow:SetAllPoints()
	SetPiece(frame.arrow, "player", "UI-WorldMapArrow")
	frame.arrow:Hide()
	frame:Hide()
	return frame
end

-- floor: the floor drawn; place(x, y): the parent's offsets (from its top left, y down) of a point of the art.
function Overlay.ShowPlayer(frame, floor, place)
	if not frame then return end
	local on = type(floor) == "table" and floor.kind == "minimap" and type(floor.world) == "table" and floor.instance ~= nil
		and InstanceHere() == floor.instance
	if not on then
		frame:SetScript("OnUpdate", nil)
		frame:Hide()
		frame.floor, frame.place, frame.spot = nil, nil, nil
		return
	end
	frame.floor, frame.place, frame.elapsed = floor, place, 1
	frame:SetScript("OnUpdate", GuardedPlayerUpdate)
	frame:Show()
	GuardedPlayerUpdate(frame, 0)
end

-- A floor's art size in its own units: given, else the classic 1002 x 668 for 4 x 3 tiles, else whole tiles.
-- The pins of a dungeon (the data file calls them pins; an older shape bosses).
local function PinsOf(data)
	if type(data.pins) == "table" then return data.pins end
	return type(data.bosses) == "table" and data.bosses or {}
end
Overlay.PinsOf = PinsOf

-- The entrance on a floor: entrances[] (the data file) or entrance (an older shape).
local function EntranceOn(data, floorIndex)
	for _, e in ipairs(type(data.entrances) == "table" and data.entrances or { data.entrance }) do
		if type(e) == "table" and (e.floor or 1) == floorIndex and type(e.x) == "number" and type(e.y) == "number" then return e end
	end
end

local function FloorSize(floor)
	local cols = tonumber(floor.cols) or 4
	local rows = tonumber(floor.rows) or math.ceil(#floor.tiles / cols)
	local w, h = tonumber(floor.width), tonumber(floor.height)
	if not (w and h) then
		if cols == 4 and rows == 3 then w, h = ART_W, ART_H else w, h = cols * TILE, rows * TILE end
	end
	return w, h, cols, rows
end
Overlay.FloorSize = FloorSize

local function Here()
	if not ns.DungeonRuns then return nil end
	return (ns.DungeonRuns.Here())
end

--------------------------------------------------------------------------------
-- Floors and wings (report 2026-11-18 17:50, Stratholme: "This run 0 of 1" with The Unforgiven killed, Live and
-- Undead bosses in one list). Data/Loot.lua names the wings ("Live", "Undead"; Dire Maul's East / West / North,
-- Blackrock Spire's Lower / Upper); Data/DungeonMaps.lua names the floors after the client's map ("Crusader's Square",
-- "The Gauntlet"). Only Scarlet Monastery's floors carry their wing's name. Until 0.99.157 the journal took the floor's
-- name for the wing: Stratholme's count read only its one wingless boss (Ezra Grimm, "0 of 1"), the floor shown never
-- followed the wing of the last kill, and every boss without a place (place = true: Ramstein of the Undead side, four
-- of the Live side, Ezra) was listed on floor 1. The panel's Map view (DungeonsFinderMap.lua Map.FloorFor) already
-- found a wing's floor by its bosses; the journal now does the same, both ways.
--------------------------------------------------------------------------------

-- A pin with a place on the art (not place = true, numbers for x and y).
local function Placed(pin)
	return type(pin) == "table" and type(pin.npc) == "number" and not pin.place and type(pin.x) == "number" and type(pin.y) == "number"
end
Overlay.Placed = Placed

-- The wings of a dungeon (Data/Loot.lua), as a set; nil when it has none.
local function Wings(key)
	local wings
	for _, boss in ipairs(ns.DungeonRuns.Bosses(key)) do
		if boss.wing then
			wings = wings or {}
			wings[boss.wing] = true
		end
	end
	return wings
end

-- The wing of a floor: the floor's own wing field, its name when that is a wing (Scarlet Monastery), else the one wing
-- of all the bosses placed on it (Stratholme's Crusader's Square: Live). nil: the dungeon has no wings, the floor has
-- no placed boss, or bosses of two wings (then it belongs to neither).
function Overlay.FloorWing(key, data, floorIndex)
	local floor = data and data.floors and data.floors[floorIndex]
	if type(floor) ~= "table" then return nil end
	if floor.wing then return floor.wing end
	local wings = Wings(key)
	if not wings then return nil end
	if floor.name and wings[floor.name] then return floor.name end
	local found
	for _, pin in ipairs(PinsOf(data)) do
		if Placed(pin) and (pin.floor or 1) == floorIndex then
			local boss, _, rare = ns.DungeonRuns.Boss(pin.npc)
			local wing = boss and not rare and not pin.rare and boss.wing
			if wing then
				if found and found ~= wing then return nil end
				found = wing
			end
		end
	end
	return found
end

-- The floor a wing is on: the floor named like it, else the floor holding most of its placed bosses (the first of a
-- tie), as Map.FloorFor; nil when none holds one.
function Overlay.FloorOfWing(key, data, wing)
	if not (wing and data and data.floors) then return nil end
	for index, floor in ipairs(data.floors) do
		if floor.wing == wing or floor.name == wing then return index end
	end
	local count, best = {}, nil
	for _, pin in ipairs(PinsOf(data)) do
		local f = Placed(pin) and (pin.floor or 1)
		local boss = f and data.floors[f] and ns.DungeonRuns.Boss(pin.npc)
		if boss and boss.wing == wing then
			count[f] = (count[f] or 0) + 1
			if not best or count[f] > count[best] then best = f end
		end
	end
	return best
end

-- The floor the client says the player stands on (C_Map.GetBestMapForUnit = a floor's uiMap), or nil. Forever has no
-- dungeon UiMaps (Data/DungeonMaps.lua's header; rulebook "No player position inside Forever's dungeons": nil in The
-- Drowned City), so this is mostly nil and the wing of the last kill decides; a client that answers is believed.
local function FloorUnderPlayer(data)
	if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
	local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
	if not ok or not IsPlain(mapID) or type(mapID) ~= "number" then return nil end
	for index, floor in ipairs(data.floors) do
		if floor.uiMap == mapID then return index end
	end
	return nil
end

-- The wing the player is in, for the dungeon key (the one the tracker counts too, DungeonTracker.lua CurrentWing): the
-- wing of the floor the client places the player on, else the wing of the last boss killed this run; nil without one.
function Overlay.WingHere(key)
	local data = MapData(key)
	local floorIndex = data and FloorUnderPlayer(data)
	local wing = floorIndex and Overlay.FloorWing(key, data, floorIndex)
	if wing then return wing end
	local run = ns.DungeonRuns and ns.DungeonRuns.RunFor(key)
	local last = run and run.order and run.order[#run.order]
	local boss = last and ns.DungeonRuns.Boss(last)
	return boss and boss.wing or nil
end

-- The Terrain floor to show: chosen this session; else the floor the client places the player on; else the floor of
-- the wing of the last kill this run; else the floor of the first boss not killed yet; else the first.
local function FloorIndex(key, data)
	local floors = data.floors
	local chosen = chosenFloor[key .. ":terrain"]
	if chosen and floors[chosen] then return chosen end
	local under = FloorUnderPlayer(data)
	if under then return under end
	local wingFloor = Overlay.FloorOfWing(key, data, Overlay.WingHere(key))
	if wingFloor then return wingFloor end
	local run = ns.DungeonRuns and ns.DungeonRuns.RunFor(key)
	for _, pin in ipairs(PinsOf(data)) do
		if Placed(pin) and not (run and run.killed[pin.npc]) and floors[pin.floor or 1] then
			local _, _, rare = ns.DungeonRuns.Boss(pin.npc)
			if not rare and not pin.rare then return pin.floor or 1 end
		end
	end
	return 1
end
Overlay.FloorIndex = FloorIndex

-- The kill order number of a boss (rares: nil): Dungeon runs' one numbering, per wing, the same as the panel's Map view.
local function OrderOf(key, npc)
	return ns.DungeonRuns.OrderOf(key, npc)
end

-- Places pins in a w x h area: each { cx, cy } (from the top left) kept edge from the area's edges, and pins that would
-- meet pushed apart along the axis that needs less (identical points: sideways, in list order) until no two centres
-- are closer than spacing on both axes - a few rounds of relaxation. The one placement of the panel's Map view
-- (DungeonsFinderMap.lua's Map.Layout) and of the world map companion. Returns pins.
function Overlay.Spread(list, w, h, edge, spacing)
	local function Clamp(pin)
		pin.cx = math.max(edge, math.min(w - edge, pin.cx))
		pin.cy = math.max(edge, math.min(h - edge, pin.cy))
	end
	for _, pin in ipairs(list) do Clamp(pin) end
	for _ = 1, 80 do
		local moved = false
		for i = 1, #list do
			for j = i + 1, #list do
				local a, b = list[i], list[j]
				local dx, dy = b.cx - a.cx, b.cy - a.cy
				if math.abs(dx) < spacing - 0.01 and math.abs(dy) < spacing - 0.01 then
					local needX, needY = spacing - math.abs(dx), spacing - math.abs(dy)
					if needX <= needY then
						local sign = dx > 0 and 1 or (dx < 0 and -1 or 1)
						-- Half each; a pin held by an edge stays, and the other goes on moving in the next rounds.
						local half = needX / 2
						a.cx, b.cx = a.cx - sign * half, b.cx + sign * half
					else
						local sign = dy > 0 and 1 or (dy < 0 and -1 or 1)
						local half = needY / 2
						a.cy, b.cy = a.cy - sign * half, b.cy + sign * half
					end
					Clamp(a)
					Clamp(b)
					moved = true
				end
			end
		end
		if not moved then break end
	end
	return list
end

-- The npcs on a floor. A dungeon with wings: the bosses of the floor's wing in kill order (Data/Loot.lua's order, the
-- tracker's count: Runs.Progress counts a wingless boss in every wing, so Ezra Grimm is on both Stratholme sides), the
-- bosses without a place on the wing's own floor only (Overlay.FloorOfWing: Blackrock Spire's Lower side spans five
-- floors), then the floor's other placed pins (its rares). Without wings, or a floor of none: the floor's pins (a pin
-- without a place on floor 1, as before), else every boss of the dungeon.
local function FloorNpcs(key, data, floorIndex)
	local out, seen = {}, {}
	local function Add(npc)
		if type(npc) == "number" and not seen[npc] then
			seen[npc] = true
			out[#out + 1] = npc
		end
	end
	local wing = Overlay.FloorWing(key, data, floorIndex)
	if wing then
		local home = Overlay.FloorOfWing(key, data, wing) == floorIndex
		local placedOn = {}
		for _, pin in ipairs(PinsOf(data)) do
			if Placed(pin) then placedOn[pin.npc] = pin.floor or 1 end
		end
		for _, boss in ipairs(ns.DungeonRuns.Bosses(key, wing)) do
			local on = placedOn[boss.id]
			if on == floorIndex or (on == nil and home) then Add(boss.id) end
		end
		for _, pin in ipairs(PinsOf(data)) do
			if Placed(pin) and (pin.floor or 1) == floorIndex then
				local boss, _, rare = ns.DungeonRuns.Boss(pin.npc)
				if rare or pin.rare or not boss or boss.wing == nil or boss.wing == wing then Add(pin.npc) end
			end
		end
		return out
	end
	for _, pin in ipairs(PinsOf(data)) do
		if type(pin) == "table" and type(pin.npc) == "number" and (pin.floor or 1) == floorIndex then Add(pin.npc) end
	end
	if #out > 0 then return out end
	for _, boss in ipairs(ns.DungeonRuns.Bosses(key)) do Add(boss.id) end
	return out
end
Overlay.FloorNpcs = FloorNpcs

--------------------------------------------------------------------------------
-- The pictures: Terrain (the game's art, MapData) and Drawn (SpookieUI Map's hand-drawn map of WoW Forever's own
-- dungeons, by its instance map). Each has its own floors; the floor box shows the floors of the picture shown and a
-- picture keeps the floor last shown in it. Pins, quest marks, the entrance and the arrow are placed on the Terrain only:
-- the drawn pictures have no positions (their bosses are listed in the panel, "Not marked on the map").
--------------------------------------------------------------------------------

local drawnViews = {} -- key -> the drawn view, or false: none (kept once the bridge has answered)

-- A dungeon's instance map: Data/DungeonMaps.lua's map, else the one Data/DungeonEncounters.lua names it by (Blackmaw
-- Hold has no Terrain floors yet, only its drawn map).
local function InstanceMapOf(key)
	local all = ns.Data and ns.Data.DungeonMaps
	local entry = type(all) == "table" and all[key]
	if type(entry) == "table" and type(entry.map) == "number" then return entry.map end
	local maps = ns.Data and ns.Data.DungeonEncounters and ns.Data.DungeonEncounters.maps
	for mapID, k in pairs(type(maps) == "table" and maps or {}) do
		if k == key and type(mapID) == "number" then return mapID end
	end
	return nil
end

-- The drawn picture of a dungeon: { drawn = true, floors = { { name, tiles = 12 texture paths, cols 4, rows 3, credit,
-- subzones } } } (Blizzard's dungeon map layout: FloorSize gives 1002 x 668, TilePieces whole tiles), or nil.
function Overlay.Drawn(key)
	if not key then return nil end
	local known = drawnViews[key]
	if known ~= nil then return known or nil end
	local mapID = InstanceMapOf(key)
	local bridge = Bridge()
	if not mapID then
		drawnViews[key] = false
		return nil
	end
	if not (bridge and type(bridge.DungeonDrawn) == "function") then return nil end
	local ok, list = pcall(bridge.DungeonDrawn, mapID)
	local view = false
	if ok and type(list) == "table" and #list > 0 then
		local floors = {}
		for index, f in ipairs(list) do
			floors[index] = { name = f.name, tiles = f.tiles, cols = 4, rows = 3, credit = f.credit, subzones = f.subzones, drawn = true }
		end
		view = { drawn = true, floors = floors }
	end
	drawnViews[key] = view
	return view or nil
end

-- The picture shown for a dungeon: its kind ("drawn" | "terrain"), its view (floors, and pins for the Terrain) and
-- whether the dungeon has both; nil when it has neither. The player's choice this session, else Drawn where it exists.
local function Picture(key)
	local terrain, drawn = Overlay.MapData(key), Overlay.Drawn(key)
	local both = terrain ~= nil and drawn ~= nil
	local pick = chosenPicture[key]
	if pick == "terrain" and terrain then return "terrain", terrain, both end
	if drawn then return "drawn", drawn, both end
	if terrain then return "terrain", terrain, both end
	return nil
end
Overlay.Picture = Picture

-- The floor shown in a picture: chosen this session; the Terrain's own pick (FloorIndex: the client's floor, the wing
-- of the last kill, the first boss alive); a drawn floor named like the sub-zone you stand in; else the first.
local function ShownFloor(key, pic, view)
	local chosen = chosenFloor[key .. ":" .. pic]
	if chosen and view.floors[chosen] then return chosen end
	if pic == "terrain" then return Overlay.FloorIndex(key, view) end
	local okSub, sub = pcall(GetSubZoneText)
	if okSub and IsPlain(sub) and type(sub) == "string" and sub ~= "" then
		for index, floor in ipairs(view.floors) do
			if floor.name == sub then return index end
			for _, name in ipairs(floor.subzones or {}) do
				if name == sub then return index end
			end
		end
	end
	return 1
end
Overlay.ShownFloor = ShownFloor

-- The side of the dungeon the panel lists: the run's (the tracker's own, Overlay.WingHere), else the wing of the
-- Terrain floor shown; nil for a dungeon without wings.
local function ListWing(key)
	local wing = Overlay.WingHere(key)
	if wing then return wing end
	local terrain = Overlay.MapData(key)
	if not terrain then return nil end
	local pick = chosenFloor[key .. ":terrain"]
	return Overlay.FloorWing(key, terrain, pick and terrain.floors[pick] and pick or Overlay.FloorIndex(key, terrain))
end

-- The panel's bosses (spec "Bosses: list", the user 2026-11-19: kill order, no floor groups): the bosses of the run's
-- side in kill order (Data/Loot.lua; a wingless boss on every side, as the tracker counts it), then the rares of that
-- side (a rare without a wing: where its pin's floor belongs, or anywhere without a pin). Never changes with the
-- picture or the floor shown.
function Overlay.BossList(key, wing)
	local out, seen = {}, {}
	local function Add(npc)
		if type(npc) == "number" and not seen[npc] then
			seen[npc] = true
			out[#out + 1] = npc
		end
	end
	for _, boss in ipairs(ns.DungeonRuns.Bosses(key, wing)) do Add(boss.id) end
	local terrain = Overlay.MapData(key)
	local function SideOf(npc)
		for _, pin in ipairs(terrain and Overlay.PinsOf(terrain) or {}) do
			if pin.npc == npc and Overlay.Placed(pin) then return Overlay.FloorWing(key, terrain, pin.floor or 1), true end
		end
		return nil, false
	end
	local loot = ns.Data and ns.Data.Loot and ns.Data.Loot[key]
	local rares = {}
	for _, rare in ipairs(loot and loot.rares or {}) do rares[#rares + 1] = rare.id end
	for _, pin in ipairs(terrain and Overlay.PinsOf(terrain) or {}) do
		if type(pin) == "table" and pin.rare then rares[#rares + 1] = pin.npc end
	end
	for _, npc in ipairs(rares) do
		local rare = ns.DungeonRuns.Boss(npc)
		local ok = not wing or (rare and rare.wing == wing)
		if wing and not (rare and rare.wing) then
			local side, placed = SideOf(npc)
			ok = not placed or side == nil or side == wing
		end
		if ok then Add(npc) end
	end
	return out
end

-- Placed on the picture shown: a Terrain pin with a position on that picture's floors (the drawn pictures place none).
local function PinOf(pic, view, npc)
	if pic ~= "terrain" then return nil end
	for _, pin in ipairs(Overlay.PinsOf(view)) do
		if pin.npc == npc and Overlay.Placed(pin) and view.floors[pin.floor or 1] then return pin end
	end
	return nil
end
Overlay.PinOf = PinOf

--------------------------------------------------------------------------------
-- Ways into the panel (the panel builder's; a plain fallback until then)
--------------------------------------------------------------------------------

function Overlay.SetHandlers(list)
	if type(list) ~= "table" then return end
	handlers.openLoot = list.openLoot or handlers.openLoot
	handlers.openMap = list.openMap or handlers.openMap
end

local function OpenPanel(key)
	if InCombatLockdown() then ns.Print("the Looking For Group window opens after combat.") return end
	if ns.DungeonFinder and ns.DungeonFinder.OpenDungeon then ns.DungeonFinder.OpenDungeon(key) end
end

-- Dungeon loot on a boss.
function Overlay.OpenLoot(key, npc)
	if handlers.openLoot then return handlers.openLoot(key, npc) end
	OpenPanel(key)
end

-- Dungeon loot's Map view (the fallback when the companion is off or unsafe).
function Overlay.OpenMap(key)
	if handlers.openMap then return handlers.openMap(key) end
	OpenPanel(key)
end

--------------------------------------------------------------------------------
-- The overlay on the canvas
--------------------------------------------------------------------------------

local function Container()
	local map = rawget(_G, "WorldMapFrame")
	if type(map) ~= "table" or type(map.GetCanvasContainer) ~= "function" then return nil end
	local ok, container = pcall(map.GetCanvasContainer, map)
	return ok and type(container) == "table" and container or nil
end

-- GameTooltip beside a thing of the panel (spec "Tooltips"): on its right where the tooltip fits between the panel and
-- the screen's right edge, else on its left (over the map; PlaceJournal measures the room); never inside the panel.
local TIP_ROOM = 300
local function TipOwner(owner)
	GameTooltip:SetOwner(owner, (journal and journal.tipLeft) and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
end

local CLICK_LOOT = "<Click to view the loot list for this boss.>"

-- A boss's lines in GameTooltip (the map's pin and the panel's row): name, level, kills this run and in all, where it
-- is not marked on the picture shown, the click.
local function BossTip(npc, marked)
	local boss, _, rare = ns.DungeonRuns.Boss(npc)
	GameTooltip:AddLine(boss and boss.name or "?", 1, 1, 1)
	local level = boss and boss.level
	local kind = rare and (boss and boss.elite and "Rare Elite" or "Rare") or (boss and boss.elite and "Elite" or nil)
	local line = level and ("Level " .. tostring(level) .. (kind and (" " .. kind) or "")) or kind
	if line then GameTooltip:AddLine(line, 1, 1, 1) end
	local killedAt = not rare and ns.DungeonRuns.KilledThisRun(npc)
	if killedAt then GameTooltip:AddLine("Defeated " .. date("%H:%M", killedAt), DEFEATED[1], DEFEATED[2], DEFEATED[3]) end
	local kills = ns.DungeonRuns.Kills(npc)
	if kills and kills.count > 0 then
		GameTooltip:AddLine(kills.count == 1 and "Killed once" or ("Killed %d times"):format(kills.count), 1, 1, 1)
	end
	if not marked then GameTooltip:AddLine("Not marked on the map", GREY[1], GREY[2], GREY[3]) end
	if boss and boss.items then GameTooltip:AddLine(CLICK_LOOT, GREEN[1], GREEN[2], GREEN[3]) end -- (the raids have no loot data)
end

local function PinTooltip(pin)
	GameTooltip:SetOwner(pin, "ANCHOR_TOPLEFT")
	BossTip(pin.npc, true)
	GameTooltip:Show()
end

local Redraw, ChooseBoss, ToEntrance -- below

local function NewPin()
	local pin = CreateFrame("Button", nil, overlay.art)
	pin:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	pin.portrait = pin:CreateTexture(nil, "ARTWORK")
	pin.mask = pin:CreateMaskTexture()
	if A() then pin.mask:SetTexture(A().MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE") end
	pin.portrait:AddMaskTexture(pin.mask)
	pin.ring = pin:CreateTexture(nil, "OVERLAY")
	SetPiece(pin.ring, "guideRing", "adventureguide-ring")
	-- Chosen (its loot is in the panel): the ring again, added at 0.55.
	pin.glow = pin:CreateTexture(nil, "OVERLAY", nil, 1)
	SetPiece(pin.glow, "guideRing", "adventureguide-ring")
	pin.glow:SetBlendMode("ADD")
	pin.glow:SetAlpha(0.55)
	pin.glow:Hide()
	pin.poi = pin:CreateTexture(nil, "OVERLAY", nil, 2)
	SetPiece(pin.poi, "poi", "UI-QuestPoi-QuestNumber")
	pin.number = Font(pin, "OVERLAY", "GameFontHighlightSmall", 11)
	pin.number:SetJustifyH("CENTER")
	pin.number:SetPoint("CENTER", pin.poi, "CENTER", 0, 0)
	pin.tick = pin:CreateTexture(nil, "OVERLAY", nil, 3)
	SetPiece(pin.tick, "check", "worldquest-tracker-checkmark")
	pin:SetScript("OnEnter", Guard(PinTooltip))
	pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
	pin:SetScript("OnClick", Guard(function(self, button)
		if button == "RightButton" then ToEntrance() return end
		ChooseBoss(self.key, self.npc, "pin")
	end))
	return pin
end

local function LayoutPin(pin, size)
	pin:SetSize(size, size)
	pin.portrait:ClearAllPoints()
	pin.portrait:SetPoint("CENTER")
	pin.portrait:SetSize(size * 30 / 42, size * 30 / 42)
	pin.mask:ClearAllPoints()
	pin.mask:SetAllPoints(pin.portrait)
	pin.ring:ClearAllPoints()
	pin.ring:SetAllPoints()
	pin.glow:ClearAllPoints()
	pin.glow:SetAllPoints()
	pin.poi:ClearAllPoints()
	pin.poi:SetSize(size * 20 / 42, size * 20 / 42)
	pin.poi:SetPoint("BOTTOMLEFT", 0, 0)
	pin.tick:ClearAllPoints()
	pin.tick:SetSize(size * 22 / 42, size * 19 / 42)
	pin.tick:SetPoint("TOPRIGHT", size * 4 / 42, size * 4 / 42)
end

-- One strata above the map's own (MEDIUM -> HIGH; the game rule WorldMapFrameStrata may set the map higher on show, a
-- maximized map may sit in FULLSCREEN), HIGH at least: ours over the map's content and pins without level arithmetic.
local STRATA = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
local function AboveMap()
	local map = rawget(_G, "WorldMapFrame")
	local ok, strata = pcall(function() return map:GetFrameStrata() end)
	local index = 3
	for i, name in ipairs(STRATA) do if ok and strata == name then index = i end end
	return STRATA[math.max(4, math.min(#STRATA, index + 1))]
end

-- A picture layer: the floor's tiles and its flat fill, on a frame of its own under the pins (two of them, so a new
-- floor or picture cross-fades over the old one).
local function NewPictureLayer()
	local layer = CreateFrame("Frame", nil, overlay)
	layer:SetFrameLevel(overlay:GetFrameLevel() + 1)
	layer:SetClipsChildren(true) -- (whole 256 tiles: the art's visible 1002 x 668 of them)
	layer.tiles = {}
	layer:Hide()
	return layer
end

local function BuildOverlay(container)
	overlay = CreateFrame("Frame", nil, container)
	overlay:SetAllPoints(container)
	overlay:SetFrameStrata(AboveMap())
	overlay:EnableMouse(true) -- the game's map underneath takes no clicks while ours is up
	overlay:SetClipsChildren(true)
	overlay:Hide()
	overlay.black = overlay:CreateTexture(nil, "BACKGROUND")
	overlay.black:SetAllPoints()
	overlay.black:SetColorTexture(0, 0, 0, 1)
	overlay.layers = { NewPictureLayer(), NewPictureLayer() }
	overlay.front = 1
	-- The pins, the quest marks, the entrance and the arrow: above the pictures.
	overlay.art = CreateFrame("Frame", nil, overlay)
	overlay.art:SetFrameLevel(overlay:GetFrameLevel() + 5)
	overlay.art:SetClipsChildren(true)
	overlay.entrance = overlay.art:CreateTexture(nil, "OVERLAY")
	SetPiece(overlay.entrance, "dungeon", "Dungeon")
	overlay.entranceText = Font(overlay.art, "OVERLAY", "GameFontHighlightSmall", 11)
	overlay.entranceText:SetText("Entrance")
	-- The artist's credit under a drawn picture where the panel has no Drawn choice to carry it (a dungeon with the
	-- drawn map only): the licence keeps the credit in sight.
	overlay.credit = Font(overlay.art, "OVERLAY", "GameFontHighlightSmall", 11)
	overlay.credit:SetPoint("BOTTOM", overlay.art, "BOTTOM", 0, 8)
	overlay.credit:SetJustifyH("CENTER")
	overlay.credit:SetTextColor(0.8, 0.7, 0.5)
	overlay.credit:Hide()
	-- A new size (the map maximized or back): the art and pins redraw, the panel finds its place again.
	overlay:SetScript("OnSizeChanged", Guard(function()
		Redraw()
		Overlay.Replace()
	end))
	-- Right-click: the world map at the dungeon's entrance (spec "Button bar": "Right-Click the map to zoom out").
	overlay:SetScript("OnMouseUp", Guard(function(_, button)
		if button == "RightButton" then ToEntrance() end
	end))
end

--------------------------------------------------------------------------------
-- Quests inside (report 2026-11-18 in Stratholme, "you can't see quests in instances"). Forever has no dungeon UiMaps
-- (Data/DungeonMaps.lua's header), so the game gives no quest positions there and SpookieUI's map layer (LogQuests.lua,
-- C_QuestLog.GetQuestsOnMap) has nothing to draw; our dungeon map drew bosses and the entrance only. The quests of this
-- dungeon in your log now draw on it from SpookieUI's own data (Data/Dungeons.lua: a target or turn-in "inside" has
-- instance-map world coordinates), placed with each floor's world bounds (regions, build-dungeonmaps.js --bounds-only):
-- a quest in progress at its targets inside (Blizzard's in-progress quest icon), a quest ready to turn in at its
-- turn-in when that is inside (the turn-in "?"), as LogQuests.lua draws them outside.
--------------------------------------------------------------------------------

local QUEST_PROGRESS_FILE = "Interface\\GossipFrame\\IncompleteQuestIcon"
local QUEST_TURNIN_FILE = "Interface\\GossipFrame\\ActiveQuestIcon"
local questPins = {}

-- A world point of the instance (x north, y west, z; Data/Dungeons.lua's c / x / y / z) on a floor's art, 0..1, or nil
-- when no region of the floor holds it. As build-dungeonmaps.js place(): the region holding x, y (and z when given)
-- with the highest minZ; then ui = uiMin + (maxY - y) / (maxY - minY) * (uiMax - uiMin), y likewise from x.
function Overlay.FloorPoint(floor, wx, wy, wz)
	if type(floor) ~= "table" or type(floor.regions) ~= "table" or type(wx) ~= "number" or type(wy) ~= "number" then return nil end
	local best
	for _, r in ipairs(floor.regions) do
		if type(r) == "table" and #r >= 10 and wx >= r[1] and wx <= r[2] and wy >= r[3] and wy <= r[4]
			and (type(wz) ~= "number" or (wz >= r[5] and wz <= r[6])) and (not best or r[5] > best[5]) then
			best = r
		end
	end
	if not best or best[4] == best[3] or best[2] == best[1] then return nil end
	local u = (best[4] - wy) / (best[4] - best[3])
	local v = (best[2] - wx) / (best[2] - best[1])
	return best[7] + u * (best[8] - best[7]), best[9] + v * (best[10] - best[9]), best[5] -- (third: that region's minZ)
end

-- The one floor a target or turn-in inside belongs to (review of 0.99.158: several floors share one bounds row -
-- Blackrock Spire's seven, Gnomeregan's four - and a quest mark drew on each of them). In order:
--   1. an npc with a boss or rare pin: the pin's floor, where its art holds the point (build-dungeonmaps.js placed
--      it: its spawn, a skull medallion on the art, a wing or a hand fix);
--   2. of the floors whose art holds the point, the one whose region has the highest minZ (as place() there);
--   3. still more than one: the floor of the nearest placed pin among them (a chest, a tablet or a mob stands along the
--      same run as the bosses near it);
--   4. else the first of them. nil: no floor holds it. Kept per target (the data never changes in a session).
local floorOfWho = setmetatable({}, { __mode = "k" })
function Overlay.FloorOf(data, who)
	if type(data) ~= "table" or type(data.floors) ~= "table" or type(who) ~= "table" or type(who.x) ~= "number" then return nil end
	local known = floorOfWho[who]
	if known ~= nil then return known or nil end
	local floor
	if who.kind == "npc" and who.id then
		for _, pin in ipairs(data.pins or {}) do
			if pin.npc == who.id and type(pin.floor) == "number" and data.floors[pin.floor] then
				-- (only where that floor's art holds the point: else the rules below)
				local x, y = Overlay.FloorPoint(data.floors[pin.floor], who.x, who.y, who.z)
				if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then floor = pin.floor end
				break
			end
		end
	end
	if not floor then
		local hits, top = {}, nil
		for index, f in ipairs(data.floors) do
			local x, y, minZ = Overlay.FloorPoint(f, who.x, who.y, who.z)
			if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
				hits[#hits + 1] = { index = index, x = x, y = y, z = minZ }
				if not top or minZ > top then top = minZ end
			end
		end
		local level = {}
		for _, hit in ipairs(hits) do if hit.z == top then level[#level + 1] = hit end end
		if #level == 1 then floor = level[1].index
		elseif #level > 1 then
			local nearest
			for _, hit in ipairs(level) do
				for _, pin in ipairs(data.pins or {}) do
					if pin.floor == hit.index and type(pin.x) == "number" and type(pin.y) == "number" and not pin.place then
						local d = (pin.x - hit.x) ^ 2 + (pin.y - hit.y) ^ 2
						if not nearest or d < nearest then nearest, floor = d, hit.index end
					end
				end
			end
			floor = floor or level[1].index
		end
	end
	floorOfWho[who] = floor or false
	return floor
end

-- The quest marks of a dungeon on one floor: { x, y, poi = "progress" | "turnin", questID, title, what } for the
-- dungeon's quests in the log (DungeonGuide.State "active": its targets inside; "turnin": its turn-in inside).
function Overlay.QuestMarks(key, data, floorIndex)
	local out = {}
	local Guide = ns.DungeonGuide
	local floor = data and data.floors and data.floors[floorIndex]
	if not (Guide and Guide.All and Guide.State and floor and type(floor.regions) == "table") then return out end
	local dungeon
	for _, d in ipairs(Guide.All()) do if d.key == key then dungeon = d break end end
	if not dungeon then return out end
	local map = data.map or dungeon.map
	local function Add(who, poi, questKey, title)
		if type(who) ~= "table" or not who.inside or (map and who.c ~= map) then return end
		if Overlay.FloorOf(data, who) ~= floorIndex then return end -- its own floor only (FloorOf)
		local x, y = Overlay.FloorPoint(floor, who.x, who.y, who.z)
		if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
			out[#out + 1] = { x = x, y = y, poi = poi, questID = Guide.QuestID and Guide.QuestID(questKey), title = title, what = who.name or who.item }
		end
	end
	for _, questKey in ipairs(dungeon.quests or {}) do
		local quest = ns.Data.Quests[questKey]
		if quest then
			local state = Guide.State(questKey)
			local title = Guide.Title and Guide.Title(questKey) or quest.title
			if state == "active" then
				for _, target in ipairs(quest.targets or {}) do Add(target, "progress", questKey, title) end
			elseif state == "turnin" then
				Add(quest.finish, "turnin", questKey, title)
			end
		end
	end
	return out
end

local function QuestPinTooltip(self)
	local mark = self.mark
	if not mark then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(mark.title or "?", GOLD[1], GOLD[2], GOLD[3])
	if mark.poi == "turnin" then
		GameTooltip:AddLine(("%s: %s"):format(_G.QUEST_WATCH_QUEST_READY or "Ready to turn in", mark.what or "?"), GREEN[1], GREEN[2], GREEN[3])
	else
		if mark.what then GameTooltip:AddLine(mark.what, 1, 1, 1) end
		local objectives = mark.questID and C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(mark.questID)
		for _, o in ipairs(type(objectives) == "table" and objectives or {}) do
			local text, finished = o.text, o.finished
			if IsPlain(text) and type(text) == "string" and not (IsPlain(finished) and finished == true) then
				GameTooltip:AddLine((_G.QUEST_DASH or "- ") .. text, 1, 1, 1, true)
			end
		end
	end
	GameTooltip:Show()
end

-- Draws the floor's quest marks on the art (size: the boss pins' size; place(x, y): offsets on the art).
local function DrawQuestPins(key, data, floorIndex, size, place)
	local marks = Overlay.QuestMarks(key, data, floorIndex)
	for index, mark in ipairs(marks) do
		local pin = questPins[index]
		if not pin then
			pin = CreateFrame("Button", nil, overlay.art)
			pin.icon = pin:CreateTexture(nil, "OVERLAY")
			pin.icon:SetAllPoints()
			pin:SetScript("OnEnter", Guard(QuestPinTooltip))
			pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
			pin:SetScript("OnMouseUp", Guard(function(_, button) if button == "RightButton" then ToEntrance() end end))
			questPins[index] = pin
		end
		pin:SetFrameLevel(overlay.art:GetFrameLevel() + 20)
		pin.mark = mark
		pin:SetSize(size, size)
		pin.icon:SetTexture(mark.poi == "turnin" and QUEST_TURNIN_FILE or QUEST_PROGRESS_FILE)
		local px, py = place(mark.x, mark.y)
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", overlay.art, "TOPLEFT", px, -py)
		pin:Show()
	end
	for index = #marks + 1, #questPins do questPins[index]:Hide() end
end

-- A picture layer shows a floor's tiles at the given scale, centred on the overlay (in place: no motion here).
local function DrawLayer(layer, floor, scale, w, h)
	layer:ClearAllPoints()
	layer:SetPoint("CENTER", overlay, "CENTER", 0, 0)
	layer:SetSize(w * scale, h * scale)
	local pieces = Overlay.TilePieces(floor, scale)
	for index, piece in ipairs(pieces) do
		local tile = layer.tiles[index]
		if not tile then
			tile = layer:CreateTexture(nil, "BACKGROUND", nil, 1)
			layer.tiles[index] = tile
		end
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", layer, "TOPLEFT", piece.x, -piece.y)
		tile:SetSize(piece.w, piece.h)
		tile:SetTexture(piece.file)
		tile:SetTexCoord(piece.l, piece.r, piece.t, piece.b)
		tile:Show()
	end
	for index = #pieces + 1, #layer.tiles do layer.tiles[index]:Hide() end
	-- A minimap floor's empty tiles: its flat fill under the art (no seam where a tile is left out).
	local fill = Overlay.Fill(floor)
	if fill and not layer.fill then layer.fill = layer:CreateTexture(nil, "BACKGROUND", nil, 0) end
	if layer.fill then
		layer.fill:SetShown(fill ~= nil)
		if fill then
			layer.fill:SetAllPoints(layer)
			layer.fill:SetColorTexture(fill[1], fill[2], fill[3], 1)
		end
	end
	layer.floor = floor
end

-- The floor's picture on the front layer; a new floor or picture (how "floor", "picture", "bossFloor") is drawn on the
-- other layer and cross-fades in (200 ms, the old one out under it), at once in combat or with Reduce motion.
local function ShowPicture(floor, scale, w, h, how)
	if A() and A().Stop then A().Stop(overlay, "picture") end
	local front = overlay.layers[overlay.front]
	local back = overlay.layers[3 - overlay.front]
	back:Hide()
	back:SetAlpha(1)
	front:SetAlpha(1)
	local fade = (how == "floor" or how == "picture" or how == "bossFloor") and front:IsShown() and front.floor ~= nil
		and front.floor ~= floor
	if not fade then
		DrawLayer(front, floor, scale, w, h)
		front:Show()
		return
	end
	DrawLayer(back, floor, scale, w, h)
	back:SetAlpha(0)
	back:Show()
	overlay.front = 3 - overlay.front
	Animate(overlay, "picture", PICTURE_FADE, 0, function(t)
		back:SetAlpha(t)
		front:SetAlpha(1 - t)
	end, function()
		front:Hide()
		front:SetAlpha(1)
		back:SetAlpha(1)
	end)
end

-- Lays the floor's picture and (on the Terrain) the pins out at the container's size (in place: no motion on map
-- updates; how: what the player just did, for the picture's cross-fade).
local function DrawOverlay(key, pic, data, floorIndex, how)
	local floor = data.floors[floorIndex]
	if not floor then return end
	local w, h = FloorSize(floor)
	local cw, ch = overlay:GetSize()
	cw, ch = tonumber(cw) or 0, tonumber(ch) or 0
	if cw <= 0 or ch <= 0 then return end
	local scale = math.min(cw / w, ch / h)
	overlay.art:ClearAllPoints()
	overlay.art:SetPoint("CENTER", overlay, "CENTER", 0, 0)
	overlay.art:SetSize(w * scale, h * scale)
	ShowPicture(floor, scale, w, h, how)
	local _, _, both = Picture(key)
	local credit = pic == "drawn" and not both and floor.credit
	overlay.credit:SetText(credit and ("Map by %s"):format(credit) or "")
	overlay.credit:SetShown(credit and true or false)
	if pic ~= "terrain" then
		-- A drawn picture places nothing: its bosses are in the panel ("Not marked on the map").
		for _, pin in ipairs(pins) do pin:Hide() end
		for _, pin in ipairs(questPins) do pin:Hide() end
		overlay.entrance:Hide()
		overlay.entranceText:Hide()
		if overlay.player then Overlay.ShowPlayer(overlay.player, nil) end
		return
	end
	-- Pins: 42 at the panel's scale, grown with the art (0.8 - 1.6 of that).
	local k = math.max(0.8, math.min(1.6, scale / PANEL_SCALE))
	local size = PIN * k
	local run = ns.DungeonRuns.RunFor(key)
	-- Where they go: the panel's placement (Overlay.Spread) at this size - kept inside the art with the badge and the
	-- tick (the panel's 26 of 42 from an edge) and pushed apart (Scarlet Monastery's three rares share one point).
	local places, seen = {}, {}
	for _, entry in ipairs(PinsOf(data)) do
		if type(entry) == "table" and type(entry.npc) == "number" and (entry.floor or 1) == floorIndex and not seen[entry.npc]
			and not entry.place and type(entry.x) == "number" and type(entry.y) == "number" then
			seen[entry.npc] = true
			places[#places + 1] = { entry = entry, cx = entry.x * w * scale, cy = entry.y * h * scale }
		end
	end
	Overlay.Spread(places, w * scale, h * scale, size * 26 / PIN, size + 2 * k)
	local used = 0
	for _, place in ipairs(places) do
		local entry = place.entry
		local boss, _, rare = ns.DungeonRuns.Boss(entry.npc)
		rare = rare or entry.rare
		used = used + 1
		local pin = pins[used] or NewPin()
		pins[used] = pin
		LayoutPin(pin, size)
		pin.key, pin.npc = key, entry.npc
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", overlay.art, "TOPLEFT", place.cx, -place.cy)
		if boss and boss.display and SetPortraitTextureFromCreatureDisplayID then
			pcall(SetPortraitTextureFromCreatureDisplayID, pin.portrait, boss.display)
		else
			pin.portrait:SetTexture(A() and A().UNKNOWN_ICON or nil)
		end
		local killed = not rare and run and run.killed[entry.npc]
		pin.portrait:SetDesaturated(killed and true or false)
		pin.portrait:SetAlpha(killed and 0.6 or 1)
		pin.ring:SetDesaturated(rare and true or false)
		pin.tick:SetShown(killed and true or false)
		local order = not rare and OrderOf(key, entry.npc)
		pin.poi:SetShown(order ~= nil)
		pin.number:SetText(order and tostring(order) or "")
		pin.number:SetShown(order ~= nil)
		pin.chosen = chosenBoss[key] == entry.npc
		if A() and A().Stop then A().Stop(pin, "pulse") end
		pin.glow:SetAlpha(0.55)
		pin.glow:SetShown(pin.chosen)
		pin:Show()
	end
	for index = used + 1, #pins do pins[index]:Hide() end
	-- The quests of the log inside (above the bosses: a target often stands by one).
	local artW, artH = w * scale, h * scale
	DrawQuestPins(key, data, floorIndex, math.floor(26 * k + 0.5), function(x, y) return x * artW, y * artH end)
	-- The entrance: the Dungeon atlas on the art's swirl, "Entrance" left under it (right when a pin is there).
	local entrance = EntranceOn(data, floorIndex)
	if entrance then
		local ex, ey = entrance.x * w * scale, -entrance.y * h * scale
		overlay.entrance:ClearAllPoints()
		overlay.entrance:SetSize(30 * k, 30 * k)
		overlay.entrance:SetPoint("CENTER", overlay.art, "TOPLEFT", ex, ey)
		overlay.entrance:Show()
		local left = true
		for _, other in ipairs(PinsOf(data)) do
			if type(other) == "table" and (other.floor or 1) == floorIndex and type(other.x) == "number" and type(other.y) == "number" then
				local dx, dy = other.x * w * scale - ex, -other.y * h * scale - ey
				if dx < 0 and dx > -(size + 60) and math.abs(dy) < size then left = false end
			end
		end
		overlay.entranceText:ClearAllPoints()
		if left then
			overlay.entranceText:SetPoint("TOPRIGHT", overlay.entrance, "BOTTOMLEFT", 6, 2)
		else
			overlay.entranceText:SetPoint("TOPLEFT", overlay.entrance, "BOTTOMRIGHT", -6, 2)
		end
		overlay.entranceText:Show()
	else
		overlay.entrance:Hide()
		overlay.entranceText:Hide()
	end
	-- You are here: a minimap floor of the instance the player is in (none is built anywhere else).
	if floor.kind == "minimap" and not overlay.player then
		overlay.player = Overlay.NewPlayerArrow(overlay.art, 28)
		overlay.player:SetFrameLevel(overlay.art:GetFrameLevel() + 30)
	end
	if overlay.player then
		overlay.player:SetSize(28 * k, 28 * k)
		Overlay.ShowPlayer(overlay.player, floor, function(x, y) return x * artW, y * artH end)
	end
end

-- The chosen boss's pin pulses once (its ring from full back to its rest), where it shows on the map.
local function Pulse(npc)
	for _, pin in ipairs(pins) do
		if pin:IsShown() and pin.npc == npc and pin.chosen then
			pin.glow:Show()
			Animate(pin, "pulse", PIN_PULSE, 0, function(t) pin.glow:SetAlpha(1 - 0.45 * t) end)
		end
	end
end

--------------------------------------------------------------------------------
-- The panel beside the map (docs/mockups/dungeon-panel-v2.html, spec "Layout"): Blizzard's ButtonFrameTemplate,
-- portrait hidden; the floor box and the tabs (and Drawn | Terrain) over the inset, the tab's page in it, the hint and
-- "Dungeon loot" in the button bar. One left edge per column: headers, the run line, "Loot" and the hint at window x 12;
-- names, titles, item names and their second lines at the rows' text column (window x 52).
--------------------------------------------------------------------------------

local function HideTip() GameTooltip:Hide() end

-- The dungeon of a key in the guide's list (name, instance map, quests), or nil.
local function DungeonOf(key)
	local G = ns.DungeonGuide
	if not (key and G and G.All) then return nil end
	for _, dungeon in ipairs(G.All()) do
		if dungeon.key == key then return dungeon end
	end
	return nil
end

local function DungeonName(key)
	local dungeon = DungeonOf(key)
	if dungeon and dungeon.name then return dungeon.name end
	local _, name = ns.DungeonRuns.Here()
	return name or "Dungeon"
end

local function FloorName(key, floor, index)
	if type(floor) == "table" and type(floor.name) == "string" and floor.name ~= "" then return floor.name end
	if index == 1 then return DungeonName(key) end
	return "Floor " .. tostring(index)
end

-- "9/21 Bosses Defeated" (Blizzard's BOSSES_KILLED where the client has it) and the run's time.
local function RunText(killed, total)
	local fmt = rawget(_G, "BOSSES_KILLED")
	if type(fmt) == "string" then
		local ok, text = pcall(string.format, fmt, killed, total)
		if ok and type(text) == "string" and text:find(tostring(total), 1, true) then return text end
	end
	return ("%d/%d Bosses Defeated"):format(killed, total)
end

local function MinutesText(minutes)
	if minutes < 60 then return ("%d min"):format(minutes) end
	return ("%d h %d min"):format(math.floor(minutes / 60), minutes % 60)
end

-- A boss row (spec "Bosses: list"): Blizzard's list button art (on the list's art frame, under the one chosen-row mark
-- that slides between rows), the portrait 28 round and never desaturated, the tick on a defeated boss's portrait, the
-- name and its second line at the text column.
local function BossRow(f, index)
	local row = CreateFrame("Button", nil, f.listChild)
	row:SetSize(ROW_W, ROW_H)
	row:SetFrameLevel(f.listChild:GetFrameLevel() + 3)
	row.bg = f.listArt:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints(row)
	SetPiece(row.bg, "row")
	-- Under the text, shown by hand: the hover art is opaque, and in the HIGHLIGHT layer it covered the name and the
	-- portrait (report 2026-10-10, "they turn invisible when hovered"). As the Dungeon quests rows do.
	row.hover = row:CreateTexture(nil, "BACKGROUND")
	row.hover:SetAllPoints()
	SetPiece(row.hover, "rowHover")
	row.hover:Hide()
	row.portrait = row:CreateTexture(nil, "ARTWORK")
	row.portrait:SetSize(28, 28)
	row.portrait:SetPoint("TOPLEFT", 5, -5)
	row.mask = row:CreateMaskTexture()
	if A() then row.mask:SetTexture(A().MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE") end
	row.mask:SetAllPoints(row.portrait)
	row.portrait:AddMaskTexture(row.mask)
	row.tick = row:CreateTexture(nil, "OVERLAY")
	row.tick:SetSize(15, 13)
	row.tick:SetPoint("TOPLEFT", 23, -2)
	SetPiece(row.tick, "check", "worldquest-tracker-checkmark")
	row.name = Font(row, "OVERLAY", "GameFontHighlight", 12)
	row.name:SetPoint("TOPLEFT", NX, -6)
	row.name:SetWidth(ROW_W - NX - 8)
	row.status = Font(row, "OVERLAY", "GameFontHighlightSmall", 11)
	row.status:SetPoint("TOPLEFT", NX, -22)
	row.status:SetWidth(ROW_W - NX - 8)
	row:SetScript("OnEnter", function(self)
		self.hover:Show()
		TipOwner(self)
		BossTip(self.npc, self.marked)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		HideTip()
	end)
	row:SetScript("OnClick", Guard(function(self) ChooseBoss(self.key, self.npc, "row") end))
	row.index = index
	return row
end

-- A loot row of the foot (spec "Loot foot"): the item's icon with its quality border at the icon column, its name in
-- its quality colour and "Slot, Type" at the text column, the chance at the right ("24%"; "-" under 30 kills known).
local function LootRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(ROW_W, LOOT_H)
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	SetPiece(row.bg, "row")
	row.hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.hover:SetAllPoints()
	SetPiece(row.hover, "rowHover")
	row.hover:Hide()
	if A() then
		row.slot = A().ItemSlot(row, 28)
	else
		row.slot = CreateFrame("Button", nil, row)
		row.slot:SetSize(28, 28)
		row.slot.icon = row.slot:CreateTexture(nil, "ARTWORK")
		row.slot.icon:SetAllPoints()
	end
	row.slot:SetPoint("TOPLEFT", 5, -3)
	row.name = Font(row, "OVERLAY", "GameFontHighlight", 12)
	row.name:SetPoint("TOPLEFT", NX, -3)
	row.name:SetWidth(ROW_W - NX - 8)
	-- (nine recipe and book names are wider than any row: "Bottom Half of Advanced Armorsmithing: Volume II"; whole in
	-- the item's own tooltip on the row, docs/DESIGN.md "Columns in a list row")
	row.name.cutWithTip = true
	row.kind = Font(row, "OVERLAY", "GameFontHighlightSmall", 11)
	row.kind:SetPoint("TOPLEFT", NX, -18)
	row.kind:SetWidth(ROW_W - NX - 50)
	Color(row.kind, GREY)
	row.chance = Font(row, "OVERLAY", "GameFontHighlightSmall", 11)
	row.chance:SetPoint("TOPRIGHT", -8, -18)
	row.chance:SetWidth(40)
	row.chance:SetJustifyH("RIGHT")
	-- The whole row answers as its icon does (user, 2026-11-09: hovering the item's name should give the tooltip too):
	-- hover and clicks go to the slot's own scripts, read when they happen (the slot gets them when it is filled); the
	-- drop chance is the slot's extra line under the item's own tooltip.
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self)
		self.hover:Show()
		local enter = self.slot and self.slot:GetScript("OnEnter")
		if enter then enter(self.slot) end
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		local leave = self.slot and self.slot:GetScript("OnLeave")
		if leave then leave(self.slot) else HideTip() end
	end)
	row:SetScript("OnMouseUp", function(self, button)
		local click = self.slot and self.slot:GetScript("OnClick")
		if click and self:IsMouseOver() then click(self.slot, button) end
	end)
	return row
end

-- The chance of an item per kill: Data/LootChances.lua (Wowhead Forever's own kills, percent, kept only from 30 kills),
-- else Data/Loot.lua's drop = { dropped, kills seen } from 30 kills; 0..1 and the kills seen (when known), or nil.
local function Chance(item, npc)
	local chances = ns.Data and ns.Data.LootChances
	local byNpc = type(chances) == "table" and npc and chances[npc]
	local percent = type(byNpc) == "table" and item and tonumber(byNpc[item.id])
	if percent then return percent / 100 end
	local drop = item and item.drop
	if type(drop) ~= "table" then return nil end
	local got, seen = tonumber(drop[1] or drop.count), tonumber(drop[2] or drop.outof)
	if not (got and seen) or seen < 30 then return nil end
	return got / seen, seen
end
Overlay.Chance = Chance

-- Our dropdown in Blizzard's look (DESIGN.md 5: never Blizzard's Menu system): common-dropdown-b-button, the value in
-- GameFontHighlightSmall; its menu is ns.DropdownMenu's blizzard look under it.
local function FloorBox(parent)
	local box = CreateFrame("Button", nil, parent)
	box:SetSize(FLOOR_BOX_W, FLOOR_BOX_H)
	box.art = box:CreateTexture(nil, "BACKGROUND")
	box.art:SetAllPoints()
	SetPiece(box.art, "dropdown")
	box.hover = box:CreateTexture(nil, "HIGHLIGHT")
	box.hover:SetPoint("TOPLEFT", 2, -2)
	box.hover:SetPoint("BOTTOMRIGHT", -2, 2)
	box.hover:SetColorTexture(1, 1, 1, 0.06)
	box.text = Font(box, "OVERLAY", "GameFontHighlightSmall", 11)
	box.text:SetPoint("LEFT", 10, 0)
	box.text:SetWidth(FLOOR_BOX_W - 34)
	return box
end

-- Blizzard's top tab (PanelTopTabButtonTemplate, PanelTemplates_TabResize / SelectTab / DeselectTab), as For me's tab
-- line has it; ns.LFGArt's drawing of that tab where the template is missing.
local function NewTab(parent, text)
	local ok, tab = pcall(CreateFrame, "Button", nil, parent, "PanelTopTabButtonTemplate")
	if ok and type(tab) == "table" then
		tab.template = true
		tab:SetText(text)
		if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, tab, 0, nil, TAB_MIN_W) end
		return tab
	end
	tab = A() and A().TopTab(parent, TAB_H) or CreateFrame("Button", nil, parent)
	if not tab.text then
		tab.text = Font(tab, "ARTWORK", "GameFontNormalSmall", 10)
		tab.text:SetPoint("CENTER", 0, -1)
	end
	tab.text:SetText(text)
	tab:SetSize(math.max(TAB_MIN_W, math.ceil(tonumber(tab.text:GetStringWidth()) or 40) + 20), TAB_H)
	return tab
end

local function SetTab(tab, on)
	tab.on = on and true or false
	if tab.template then
		local fn = rawget(_G, on and "PanelTemplates_SelectTab" or "PanelTemplates_DeselectTab")
		if fn and pcall(fn, tab) then return end
	end
	if A() and A().SetTabLook and tab.pieces then A().SetTabLook(tab, on) return end
	if tab.text then Color(tab.text, on and WHITE or GOLD) end
end

-- Blizzard's radio button (UIRadioButtonTemplate: Interface\Buttons\UI-RadioButton, its text in GameFontNormalSmall 5
-- to its right), the label taking the click too; the same art by hand where the template is missing.
local RADIO = "Interface\\Buttons\\UI-RadioButton"
local function Radio(parent, label)
	local ok, b = pcall(CreateFrame, "CheckButton", nil, parent, "UIRadioButtonTemplate")
	if ok and type(b) == "table" then
		b.template = true
		b:SetSize(16, 16)
		local text = rawget(b, "text")
		if type(text) ~= "table" then
			text = Font(b, "OVERLAY", "GameFontNormalSmall", 10)
			text:SetPoint("LEFT", b, "RIGHT", 5, 0)
		end
		b.label = text
	else
		b = CreateFrame("Button", nil, parent)
		b:SetHeight(16)
		b.box = b:CreateTexture(nil, "ARTWORK")
		b.box:SetSize(16, 16)
		b.box:SetPoint("LEFT", 0, 0)
		b.box:SetTexture(RADIO)
		b.box:SetTexCoord(0, 0.25, 0, 1)
		b.glow = b:CreateTexture(nil, "HIGHLIGHT")
		b.glow:SetAllPoints(b.box)
		b.glow:SetTexture(RADIO)
		b.glow:SetTexCoord(0.5, 0.75, 0, 1)
		b.glow:SetBlendMode("ADD")
		b.label = Font(b, "OVERLAY", "GameFontNormalSmall", 10)
		b.label:SetPoint("LEFT", b.box, "RIGHT", 5, 0)
	end
	b.label:SetText(label)
	local textW = math.ceil(tonumber(b.label:GetStringWidth()) or 40)
	b.fullWidth = 21 + textW
	if b.template then
		b:SetHitRectInsets(0, -(5 + textW), 0, 0)
	else
		b:SetWidth(b.fullWidth)
	end
	b:SetScript("OnLeave", HideTip)
	return b
end

local function SetRadio(b, on)
	b.on = on and true or false
	if b.template then b:SetChecked(b.on) return end
	b.box:SetTexCoord(on and 0.25 or 0, on and 0.5 or 0.25, 0, 1)
end

local function BuildJournal()
	local ok, f = pcall(CreateFrame, "Frame", nil, UIParent, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then
		f = CreateFrame("Frame", nil, UIParent)
		f.bg = f:CreateTexture(nil, "BACKGROUND")
		f.bg:SetAllPoints()
		f.bg:SetColorTexture(0.06, 0.05, 0.04, 0.97)
	elseif ButtonFrameTemplate_HidePortrait then
		pcall(ButtonFrameTemplate_HidePortrait, f)
	end
	journal = f
	if A() then A().UseOwnLevel(f) end
	f:SetFrameStrata("HIGH")
	f:SetSize(JOURNAL_W, 500)
	f:EnableMouse(true)
	f:Hide()
	-- The template's X: this map opening only (it comes back the next time the map opens).
	f.onCloseCallback = function()
		Overlay.HideJournal(true)
		return false
	end
	-- The dungeon's name on the template's title bar (TitleContainer, frameLevel 510 in SharedUIPanelTemplates.xml):
	-- drawn on the window itself it lay under its NineSlice border (report 2026-11-18: no title).
	local top = type(f.TitleContainer) == "table" and f.TitleContainer or f
	f.ownTitle = Font(top, "OVERLAY", "GameFontNormal", 12)
	f.ownTitle:SetPoint("TOP", f, "TOP", 0, -6)
	f.ownTitle:SetWidth(JOURNAL_W - 80)
	f.ownTitle:SetJustifyH("CENTER")
	-- The template's own inset steps aside for ours (its top moves with the floor box; ours is measured by the harness).
	pcall(function() f.Inset:Hide() end)
	local okInset, inset = pcall(CreateFrame, "Frame", nil, f, "InsetFrameTemplate")
	if not (okInset and type(inset) == "table") then inset = CreateFrame("Frame", nil, f) end
	f.inset = inset
	-- Everything of ours above the template's inset (InsetFrameTemplate keeps its parent's level: rulebook "Frame
	-- levels"), the template's NineSlice down to the window's own level so nothing of ours lies under its edges
	-- (Style.SinkBorder; the harness's window border sweep).
	local content = CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	content:SetFrameLevel(f:GetFrameLevel() + 5)
	if ns.Style and ns.Style.SinkBorder then ns.Style.SinkBorder(f) end
	f.content = content

	-- The floor box (only with two floors or more in the picture shown).
	f.floorBox = FloorBox(content)
	f.floorBox:SetPoint("TOPLEFT", content, "TOPLEFT", 12, -30)
	f.floorBox:SetScript("OnClick", Guard(function(self) HideTip() Overlay.FloorMenu(self) end))
	f.floorBox:Hide()
	-- The tabs (PanelTopTabButtonTemplate's look, ns.LFGArt.TopTab: Forever has no -c60 tabs), standing on the inset.
	f.tabs = {}
	for _, def in ipairs({ { "bosses", "Bosses" }, { "quests", "Quests" } }) do
		local tab = NewTab(content, def[2])
		tab.tab = def[1]
		tab:SetScript("OnClick", Guard(function(self) Overlay.ChooseTab(self.tab) end))
		f.tabs[def[1]] = tab
	end
	f.tabs.quests:SetPoint("BOTTOMLEFT", f.tabs.bosses, "BOTTOMRIGHT", 0, 0)
	-- The picture choice (only where both exist), right of the tabs on the inactive tabs' text line.
	f.radios = { drawn = Radio(content, "Drawn"), terrain = Radio(content, "Terrain") }
	f.radios.drawn.pic, f.radios.terrain.pic = "drawn", "terrain"
	for _, b in pairs(f.radios) do
		b:SetScript("OnClick", Guard(function(self) Overlay.ChoosePicture(self.pic) end))
		b:SetScript("OnEnter", function(self)
			TipOwner(self)
			if self.pic == "drawn" then
				GameTooltip:AddLine("Drawn", 1, 1, 1)
				GameTooltip:AddLine(self.credit and ("The hand-drawn map, by %s."):format(self.credit) or "The hand-drawn map.", GOLD[1], GOLD[2], GOLD[3], true)
			else
				GameTooltip:AddLine("Terrain", 1, 1, 1)
				GameTooltip:AddLine("The game's own minimap art of the dungeon.", GOLD[1], GOLD[2], GOLD[3], true)
			end
			GameTooltip:Show()
		end)
		b:Hide()
	end

	-- The Bosses page, inside the inset.
	local bossPage = CreateFrame("Frame", nil, content)
	f.bossPage = bossPage
	f.run = Font(bossPage, "OVERLAY", "GameFontNormal", 12)
	f.run:SetPoint("TOPLEFT", bossPage, "TOPLEFT", LX, -9)
	f.time = Font(bossPage, "OVERLAY", "GameFontHighlightSmall", 11)
	f.time:SetPoint("TOPRIGHT", bossPage, "TOPLEFT", LX + ROW_W, -10)
	f.time:SetJustifyH("RIGHT")
	Color(f.time, GREY)
	f.rows = {}
	-- The bosses: a list that scrolls between the run line and the foot (Blizzard's ScrollFrameTemplate, its minimal bar
	-- in the lane right of the rows, hidden while everything fits; the wheel scrolls it), clipped to its own rect.
	local okScroll, list = pcall(CreateFrame, "ScrollFrame", nil, bossPage, "ScrollFrameTemplate")
	if not (okScroll and type(list) == "table") then
		list = CreateFrame("ScrollFrame", nil, bossPage)
		list:EnableMouseWheel(true)
		list:SetScript("OnMouseWheel", function(self, delta)
			local range = tonumber(self:GetVerticalScrollRange()) or 0
			local at = (tonumber(self:GetVerticalScroll()) or 0) - delta * ROW_STEP
			self:SetVerticalScroll(math.max(0, math.min(range, at)))
		end)
	end
	list:SetClipsChildren(true)
	list:SetSize(ROW_W, ROW_STEP * 4)
	local bar = type(list.ScrollBar) == "table" and list.ScrollBar or nil
	if bar and bar.ClearAllPoints then
		if bar.SetHideIfUnscrollable then bar:SetHideIfUnscrollable(true) end
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
		bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 6, 0)
	end
	f.list = list
	f.listChild = CreateFrame("Frame", nil, list)
	f.listChild:SetSize(ROW_W, ROW_STEP)
	list:SetScrollChild(f.listChild)
	-- The rows' art, the chosen-row mark over it, the rows' own parts over both.
	f.listArt = CreateFrame("Frame", nil, f.listChild)
	f.listArt:SetAllPoints(f.listChild)
	f.listArt:SetFrameLevel(f.listChild:GetFrameLevel() + 1)
	f.markHolder = CreateFrame("Frame", nil, f.listChild)
	f.markHolder:SetAllPoints(f.listChild)
	f.markHolder:SetFrameLevel(f.listChild:GetFrameLevel() + 2)
	f.mark = f.markHolder:CreateTexture(nil, "ARTWORK")
	f.mark:SetSize(ROW_W, ROW_H)
	SetPiece(f.mark, "rowSelected")
	f.mark:Hide()
	-- The foot: the chosen boss's loot at fixed places from the inset's bottom.
	local foot = CreateFrame("Frame", nil, bossPage)
	f.foot = foot
	f.lootHead = Font(foot, "OVERLAY", "GameFontNormal", 12)
	f.lootHead:SetText("Loot")
	f.lootHead:SetPoint("TOPLEFT", foot, "TOPLEFT", 0, -5)
	local headW = math.ceil(tonumber(f.lootHead:GetStringWidth()) or 30)
	f.lootBoss = Font(foot, "OVERLAY", "GameFontHighlightSmall", 11)
	Color(f.lootBoss, GREY)
	f.lootBoss:SetPoint("TOPLEFT", foot, "TOPLEFT", headW + 8, -6)
	f.lootBoss:SetWidth(ROW_W - headW - 8 - 64)
	f.chanceHead = Font(foot, "OVERLAY", "GameFontHighlightSmall", 11)
	f.chanceHead:SetText("Chance")
	f.chanceHead:SetJustifyH("RIGHT")
	f.chanceHead:SetWidth(52)
	f.chanceHead:SetPoint("TOPRIGHT", foot, "TOPLEFT", ROW_W - 8, -6)
	Color(f.chanceHead, GREY)
	f.lootRows = CreateFrame("Frame", nil, foot)
	f.lootRows:SetPoint("TOPLEFT", foot, "TOPLEFT", 0, -LOOT_HEAD)
	f.lootRows:SetSize(ROW_W, (LOOT_ROWS - 1) * LOOT_STEP + LOOT_H)
	f.loot = {}
	for index = 1, LOOT_ROWS do
		local row = LootRow(f.lootRows)
		row:SetPoint("TOPLEFT", f.lootRows, "TOPLEFT", 0, -(index - 1) * LOOT_STEP)
		f.loot[index] = row
	end
	f.noLoot = Font(f.lootRows, "OVERLAY", "GameFontDisable", 12)
	f.noLoot:SetText("No loot known")
	f.noLoot:SetJustifyH("CENTER")
	f.noLoot:SetWidth(ROW_W)
	f.noLoot:SetPoint("TOP", f.lootRows, "TOP", 0, -62)
	f.noLoot:Hide()

	-- The Quests page: one list for the whole tab.
	local questPage = CreateFrame("Frame", nil, content)
	f.questPage = questPage
	questPage:Hide()
	local okQ, qlist = pcall(CreateFrame, "ScrollFrame", nil, questPage, "ScrollFrameTemplate")
	if not (okQ and type(qlist) == "table") then
		qlist = CreateFrame("ScrollFrame", nil, questPage)
		qlist:EnableMouseWheel(true)
		qlist:SetScript("OnMouseWheel", function(self, delta)
			local range = tonumber(self:GetVerticalScrollRange()) or 0
			local at = (tonumber(self:GetVerticalScroll()) or 0) - delta * ROW_STEP
			self:SetVerticalScroll(math.max(0, math.min(range, at)))
		end)
	end
	qlist:SetClipsChildren(true)
	qlist:SetSize(ROW_W, ROW_STEP * 4)
	local qbar = type(qlist.ScrollBar) == "table" and qlist.ScrollBar or nil
	if qbar and qbar.ClearAllPoints then
		if qbar.SetHideIfUnscrollable then qbar:SetHideIfUnscrollable(true) end
		qbar:ClearAllPoints()
		qbar:SetPoint("TOPLEFT", qlist, "TOPRIGHT", 6, 0)
		qbar:SetPoint("BOTTOMLEFT", qlist, "BOTTOMRIGHT", 6, 0)
	end
	f.qlist = qlist
	f.qChild = CreateFrame("Frame", nil, qlist)
	f.qChild:SetSize(ROW_W, ROW_STEP)
	qlist:SetScrollChild(f.qChild)
	f.qheads, f.qrows = {}, {}
	f.noQuests = Font(questPage, "OVERLAY", "GameFontDisable", 12)
	f.noQuests:SetText("No quests for this dungeon")
	f.noQuests:SetJustifyH("CENTER")
	f.noQuests:SetPoint("CENTER", questPage, "CENTER", 0, 0)
	f.noQuests:SetWidth(JOURNAL_W - 10)
	f.noQuests:Hide()

	-- The button bar: the hint at the header column, "Dungeon loot" at the right (Bosses only).
	-- (the user's words, 2026-11-19; Blizzard's flight map says "...", FLIGHT_MAP_CLICK_TO_ZOOM_OUT_HINT)
	f.hint = Font(content, "OVERLAY", "GameFontDisableSmall", 10)
	f.hint:SetText("Right-Click the map to zoom out")
	f.hint:SetPoint("LEFT", content, "BOTTOMLEFT", 12, BAR_H / 2)
	f.hint:SetWidth(JOURNAL_W - 12 - 6 - BUTTON_W - 8)
	f.open = A() and A().RedButton(content, "Dungeon loot", BUTTON_W) or CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	if not A() then f.open:SetSize(BUTTON_W, BUTTON_H) f.open:SetText("Dungeon loot") end
	f.open:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -6, 4)
	f.open:SetScript("OnClick", Guard(function()
		local key = Here()
		Overlay.OpenLoot(key, key and chosenBoss[key])
	end))
	-- The Looking For Group window is closed: the click is the player's own on the Group Finder micro button, through
	-- our secure layer (Widgets.MicroLayer, rulebook "Blizzard windows: opened by the player"), then Dungeon loot on this
	-- dungeon. In combat (no layer) the OnClick above keeps the request and says which key opens the window.
	if ns.Widgets and ns.Widgets.MicroLayer then
		ns.Widgets.MicroLayer(f.open, "groupfinder", {
			ready = function()
				local finder = _G.LFGParentFrame
				return Here() ~= nil and not (type(finder) == "table" and finder:IsShown())
			end,
			after = Guard(function()
				local key = Here()
				Overlay.OpenLoot(key, key and chosenBoss[key])
			end),
		})
	end
	return f
end

-- The panel's parts for its height and whether the floor box shows: the inset's top (90 under the box, else 60), each
-- page on the inset, the loot foot from the inset's bottom (four rows; fewer when the list would hold under two), the
-- list between the run line and the foot.
local function Layout(f, hasBox)
	local height = tonumber(f:GetHeight()) or 500
	local top = hasBox and INSET_TOP_FLOORS or INSET_TOP
	local stamp = height .. ":" .. top
	if f.laidOut == stamp then return end
	f.laidOut = stamp
	local insetH = height - top - BAR_H
	f.insetTop, f.insetH = top, insetH
	for _, part in ipairs({ f.inset, f.bossPage, f.questPage }) do
		part:ClearAllPoints()
		part:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -top)
		part:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, BAR_H)
	end
	f.tabs.bosses:ClearAllPoints()
	f.tabs.bosses:SetPoint("BOTTOMLEFT", f.content, "TOPLEFT", 12, -top)
	local x = JOURNAL_W - 14
	for _, b in ipairs({ f.radios.terrain, f.radios.drawn }) do
		x = x - (b.fullWidth or 60)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", f.content, "TOPLEFT", x, -(top - 21))
		x = x - 14
	end
	local function ListH(rows) return insetH - 8 - LOOT_HEAD - (rows - 1) * LOOT_STEP - LOOT_H - 8 - LIST_TOP end
	local rows = LOOT_ROWS
	while rows > 1 and ListH(rows) < 2 * ROW_STEP do rows = rows - 1 end
	f.lootCount = rows
	local footH = LOOT_HEAD + (rows - 1) * LOOT_STEP + LOOT_H
	local footTop = insetH - 8 - footH
	f.foot:ClearAllPoints()
	f.foot:SetPoint("TOPLEFT", f.bossPage, "TOPLEFT", LX, -footTop)
	f.foot:SetSize(ROW_W, footH)
	f.listH = math.max(ROW_H, footTop - 8 - LIST_TOP)
	f.list:ClearAllPoints()
	f.list:SetPoint("TOPLEFT", f.bossPage, "TOPLEFT", LX, -LIST_TOP)
	f.list:SetSize(ROW_W, f.listH)
	f.qlistH = math.max(ROW_H, insetH - 16)
	f.qlist:ClearAllPoints()
	f.qlist:SetPoint("TOPLEFT", f.questPage, "TOPLEFT", LX, -8)
	f.qlist:SetSize(ROW_W, f.qlistH)
end

-- The chosen-row mark at a row (nil: hidden); slide: from where it was, 140 ms (the player's click), else at once.
local function PlaceMark(f, index, slide)
	if not index then
		if A() and A().Stop then A().Stop(f, "mark") end
		f.mark:Hide()
		f.markY = nil
		return
	end
	local to = -(index - 1) * ROW_STEP
	local from = f.markY
	f.markY = to
	f.mark:Show()
	if slide and from and from ~= to then
		Animate(f, "mark", MARK_SLIDE, 0, function(t)
			f.mark:ClearAllPoints()
			f.mark:SetPoint("TOPLEFT", f.listChild, "TOPLEFT", 0, from + (to - from) * t)
		end)
	else
		if A() and A().Stop then A().Stop(f, "mark") end
		f.mark:ClearAllPoints()
		f.mark:SetPoint("TOPLEFT", f.listChild, "TOPLEFT", 0, to)
	end
end

-- The list's scroll to a value: gliding 280 ms (a floor chosen), else at once.
local function ScrollTo(scroller, maxRange, value, glide)
	value = math.max(0, math.min(maxRange, value))
	local from = tonumber(scroller:GetVerticalScroll()) or 0
	if glide and math.abs(from - value) > 0.5 then
		Animate(scroller, "glide", LIST_GLIDE, 0, function(t) scroller:SetVerticalScroll(from + (value - from) * t) end)
	else
		if A() and A().Stop then A().Stop(scroller, "glide") end
		scroller:SetVerticalScroll(value)
	end
end

-- The chosen boss's loot in the foot: its first drops that are not quest items; fade: the new content fades in where
-- it stands (120 ms; a boss the player chose).
local function DrawLoot(f, chosen, fade)
	local boss = chosen and ns.DungeonRuns.Boss(chosen)
	f.lootBoss:SetText(boss and boss.name or "")
	local items = {}
	for _, item in ipairs(boss and boss.items or {}) do
		if not item.quest and #items < f.lootCount then items[#items + 1] = item end
	end
	-- Dungeon runs > Drop chance covers this column too (options audit 2026-10-18: it showed with the row off).
	local chances = On("lootChance")
	for index, row in ipairs(f.loot) do
		local item = index <= f.lootCount and items[index]
		if item then
			local facts = A() and A().ItemFacts(item.id)
			if A() then A().SetSlotItem(row.slot, item.id, facts and facts.icon, facts and facts.quality, 1, not (facts and facts.loaded)) end
			row.name:SetText((facts and facts.name) or item.name or "?")
			if A() then row.name:SetTextColor(A().QualityColor(facts and facts.quality)) end
			-- "Slot, Type": GetItemInfoInstant's equip slot (its global name) and sub-type, answered at once.
			local okInfo, _, _, subType, equipLoc = pcall(C_Item.GetItemInfoInstant, item.id)
			local parts = {}
			if okInfo then
				local slotName = IsPlain(equipLoc) and type(equipLoc) == "string" and equipLoc ~= "" and _G[equipLoc] or nil
				if type(slotName) == "string" then parts[#parts + 1] = slotName end
				if IsPlain(subType) and type(subType) == "string" and subType ~= "" then parts[#parts + 1] = subType end
			end
			row.kind:SetText(table.concat(parts, ", "))
			local p, seen = Chance(item, chosen)
			row.chanceLine = nil
			if not chances then
				row.chance:SetText("")
			elseif p then
				local percent = math.floor(p * 100 + 0.5)
				row.chance:SetText(("%d%%"):format(percent))
				Color(row.chance, WHITE)
				row.chanceLine = seen and ("Drop chance %d%% (%d kills)"):format(percent, seen) or ("Drop chance %d%%"):format(percent)
			else
				row.chance:SetText("-")
				Color(row.chance, GREY)
			end
			-- (under the item's own tooltip: the slot's extra line)
			row.slot.extraTip = row.chanceLine
			row:Show()
		else
			row:Hide()
		end
	end
	f.lootHead:SetShown(boss ~= nil)
	f.noLoot:SetShown(boss ~= nil and #items == 0)
	f.chanceHead:SetShown(chances and #items > 0)
	if fade then
		Animate(f.lootRows, "fade", LOOT_FADE, 0, function(t)
			f.lootRows:SetAlpha(t)
			f.lootBoss:SetAlpha(t)
		end)
	else
		if A() and A().Stop then A().Stop(f.lootRows, "fade") end
		f.lootRows:SetAlpha(1)
		f.lootBoss:SetAlpha(1)
	end
end

-- The Bosses page (spec "Bosses: run line", "Bosses: list", "Loot foot"). how: what the player just did ("row", "pin",
-- "bossFloor": a boss chosen; "floor": a floor chosen), nil for a redraw (a kill, the map's size, an opening).
local function DrawBosses(f, key, pic, view, floorIndex, how)
	local wing = ListWing(key)
	f.wing = wing
	local npcs = Overlay.BossList(key, wing)
	local run = ns.DungeonRuns.RunFor(key)
	local killed, total, minutes = ns.DungeonRuns.Progress(key, wing)
	if not killed then killed, total = 0, #ns.DungeonRuns.Bosses(key, wing) end
	f.run:SetText(RunText(killed, total))
	f.time:SetText(minutes and MinutesText(minutes) or "")
	-- The chosen boss: the player's pick stays; an automatic one moves on to the first boss alive once it is killed
	-- (as before), without any motion.
	local chosen = chosenBoss[key]
	local listed = false
	for _, npc in ipairs(npcs) do if npc == chosen then listed = true end end
	if listed and not bossByUser[key] and run and run.killed[chosen] then listed = false end
	if not listed then
		chosen = nil
		for _, npc in ipairs(npcs) do
			local _, _, rare = ns.DungeonRuns.Boss(npc)
			if not rare and not (run and run.killed[npc]) then chosen = npc break end
		end
		chosen = chosen or npcs[1]
		chosenBoss[key], bossByUser[key] = chosen, nil
	end
	local defeated = GlobalColor("GREEN_FONT_COLOR", DEFEATED)
	local chosenIndex
	for index, npc in ipairs(npcs) do
		local row = f.rows[index] or BossRow(f, index)
		f.rows[index] = row
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", f.listChild, "TOPLEFT", 0, -(index - 1) * ROW_STEP)
		if npc == chosen then chosenIndex = index end
		row.key, row.npc = key, npc
		row.marked = PinOf(pic, view, npc) ~= nil
		local boss, _, rare = ns.DungeonRuns.Boss(npc)
		if boss and boss.display and SetPortraitTextureFromCreatureDisplayID then
			pcall(SetPortraitTextureFromCreatureDisplayID, row.portrait, boss.display)
		else
			row.portrait:SetTexture(A() and A().UNKNOWN_ICON or nil)
		end
		row.name:SetText(boss and boss.name or ("npc " .. npc))
		local killedAt = not rare and run and run.killed[npc]
		row.tick:SetShown(killedAt and true or false)
		Color(row.name, npc == chosen and GOLD or (killedAt and GREY or WHITE))
		if killedAt then
			row.status:SetText("Defeated " .. date("%H:%M", killedAt))
			Color(row.status, defeated)
		else
			local level = boss and boss.level
			local kind = rare and (boss and boss.elite and "Rare Elite" or "Rare") or (boss and boss.elite and "Elite" or nil)
			row.status:SetText(level and ("Level " .. tostring(level) .. (kind and (" " .. kind) or "")) or kind or "")
			Color(row.status, rare and SILVER or HI)
		end
		row:Show()
		row.bg:Show()
	end
	for index = #npcs + 1, #f.rows do
		f.rows[index]:Hide()
		f.rows[index].bg:Hide()
	end
	local listLength = math.max(ROW_STEP, #npcs * ROW_STEP - (ROW_STEP - ROW_H))
	f.listChild:SetHeight(listLength)
	local range = math.max(0, listLength - (f.listH or 0))
	local listKey = key .. ":" .. tostring(wing)
	if f.shownList ~= listKey then
		f.shownList, f.shownChosen, f.markY = listKey, nil, nil
		ScrollTo(f.list, range, 0, false)
	end
	PlaceMark(f, chosenIndex, how == "row" or how == "pin" or how == "bossFloor")
	-- A newly chosen boss (a kill moved it on, a pin clicked) is scrolled into view; a floor chosen glides the list to
	-- its first boss (only where the picture places bosses).
	local at = tonumber(f.list:GetVerticalScroll()) or 0
	if how == "floor" then
		for index, npc in ipairs(npcs) do
			local pin = PinOf(pic, view, npc)
			if pin and (pin.floor or 1) == floorIndex then
				ScrollTo(f.list, range, (index - 1) * ROW_STEP, true)
				break
			end
		end
	elseif chosenIndex and f.shownChosen ~= chosen then
		local rowTop, rowBottom = (chosenIndex - 1) * ROW_STEP, (chosenIndex - 1) * ROW_STEP + ROW_H
		if rowTop < at or rowBottom > at + (f.listH or 0) then ScrollTo(f.list, range, rowBottom - (f.listH or 0), false) end
	end
	local fade = f.shownChosen ~= nil and f.shownChosen ~= chosen and (how == "row" or how == "pin" or how == "bossFloor")
	f.shownChosen = chosen
	DrawLoot(f, chosen, fade)
	f.open:SetEnabled(key ~= nil)
end

--------------------------------------------------------------------------------
-- The Quests page (spec "Quests: groups", "Quest row"): SpookieUI's own list of the dungeon's quests (Dungeons.lua
-- ForMap: this character's side and class, sorted by group, level, title) under Blizzard's words for its groups; a
-- click points the arrow the way (the guide's next step) and the row stays marked while it is the arrow's target.
--------------------------------------------------------------------------------

local QUEST_FILES = { turnin = "Interface\\GossipFrame\\ActiveQuestIcon", active = "Interface\\GossipFrame\\IncompleteQuestIcon",
	available = "Interface\\GossipFrame\\AvailableQuestIcon", blocked = "Interface\\GossipFrame\\AvailableQuestIcon",
	level = "Interface\\GossipFrame\\AvailableQuestIcon", info = "Interface\\GossipFrame\\AvailableQuestIcon" }
local DIM_KINDS = { blocked = true, level = true, info = true, closed = true, unknown = true }
local CHECK_CHAIN = { { atlas = "common-icon-checkmark" }, { atlas = "worldquest-tracker-checkmark" }, { file = "Interface\\RaidFrame\\ReadyCheck-Ready" } }

local function GroupName(rank)
	if rank == 1 then return rawget(_G, "CURRENT_QUESTS") or "Current Quests" end
	if rank == 2 then return rawget(_G, "AVAILABLE_QUESTS") or "Available Quests" end
	if rank == 3 then return "Unavailable" end
	return "Completed"
end

-- Who and where, short: "Oran Snakewrithe, Undercity" (the zone the client names under the place, as the Looking For
-- Group window's quest rows: Dungeons.lua PlaceOf, Nav.PlaceZone; the data's "near" is a sentence, not a zone).
local whoWhere = setmetatable({}, { __mode = "k" })
local function WhoWhere(who)
	if type(who) ~= "table" then return "?" end
	local known = whoWhere[who]
	if known then return known end
	local name = who.name or "?"
	local text = name
	if who.inside then
		text = name .. ", inside"
	else
		local G = ns.DungeonGuide
		local okP, place = pcall(function() return G and G.PlaceOf and G.PlaceOf(who, name) end)
		if okP and type(place) == "table" and ns.Nav and ns.Nav.PlaceZone then
			local okZ, _, _, _, zone = pcall(ns.Nav.PlaceZone, place)
			if okZ and IsPlain(zone) and type(zone) == "string" and zone ~= "" then text = name .. ", " .. zone end
		end
	end
	whoWhere[who] = text
	return text
end

-- The first objective of a quest in the log that is not done yet ("12/25 Intact Limb"), or nil.
local function OpenObjective(questID)
	if not (questID and C_QuestLog and C_QuestLog.GetQuestObjectives) then return nil end
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, questID)
	for _, o in ipairs(ok and type(objectives) == "table" and objectives or {}) do
		local text, finished = o.text, o.finished
		if IsPlain(text) and type(text) == "string" and text ~= "" and not (IsPlain(finished) and finished == true) then return text end
	end
	return nil
end

-- A quest row's second line (none for a completed one).
local function QuestLine(q)
	local G = ns.DungeonGuide
	local quest = ns.Data.Quests[q.key] or {}
	local kind = q.kind
	if kind == "turnin" then return "Turn in: " .. WhoWhere(quest.finish) end
	if kind == "active" then return OpenObjective(q.id) or quest.goal or q.state end
	if kind == "available" then
		local start = quest.start
		if type(start) ~= "table" then return "Starts from an item or an event" end
		if start.drop then return "Drops from " .. (start.name or "?") end
		return "Starts: " .. WhoWhere(start)
	end
	if kind == "blocked" then
		local open = G and G.OpenPrerequisite and G.OpenPrerequisite(q.key)
		if open and G.Title then return "Needs: " .. G.Title(open) end
		return q.state
	end
	if kind == "level" then return ("Requires Level %d"):format(tonumber(q.min) or tonumber(quest.min) or 0) end
	if kind == "closed" then return "Closed" end
	if kind == "unknown" then return "Not in this client" end
	if kind == "done" then return nil end
	return q.state
end

-- Whether the Quests tab has a list: the guide's quest data runs (Dungeons.lua QuestsOn: the Looking For Group
-- window's tabs, whose events keep the client's answers coming; off, ForMap is never asked).
local function QuestsOn()
	local G = ns.DungeonGuide
	return G ~= nil and G.ForMap ~= nil and G.QuestsOn ~= nil and G.QuestsOn() and true or false
end

-- The quests of a dungeon as ForMap gives them, each with its kind (State's key), or an empty list.
local function QuestList(key)
	local G = ns.DungeonGuide
	local dungeon = DungeonOf(key)
	if not (dungeon and QuestsOn()) then return {} end
	local ok, list = pcall(G.ForMap, dungeon.map, dungeon.name)
	if not ok then geterrorhandler()(list) return {} end
	return type(list) == "table" and list or {}
end
Overlay.QuestList = QuestList

-- The arrow's target is this quest's way (set from this panel).
local function Guided(questKey)
	local target = ns.Nav and ns.Nav.GetTarget and ns.Nav.GetTarget()
	return type(target) == "table" and target.spookieQuest ~= nil and target.spookieQuest == questKey
end

local function QuestTip(row)
	local q = row.quest
	if not q then return end
	local quest = ns.Data.Quests[q.key] or {}
	TipOwner(row)
	GameTooltip:AddLine(q.title or "?", 1, 1, 1)
	if (q.level or 0) > 0 then
		local c = GetQuestDifficultyColor and GetQuestDifficultyColor(q.level)
		local r, g, b = 1, 0.82, 0
		if type(c) == "table" and type(c.r) == "number" then r, g, b = c.r, c.g, c.b end
		GameTooltip:AddLine(("Level %d"):format(q.level), r, g, b)
	end
	if type(quest.goal) == "string" and quest.goal ~= "" then GameTooltip:AddLine(quest.goal, GOLD[1], GOLD[2], GOLD[3], true) end
	if q.kind == "active" or q.kind == "turnin" then
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, q.id)
		for _, o in ipairs(ok and type(objectives) == "table" and objectives or {}) do
			if IsPlain(o.text) and type(o.text) == "string" and o.text ~= "" then
				GameTooltip:AddLine((_G.QUEST_DASH or "- ") .. o.text, 1, 1, 1, true)
			end
		end
	end
	if q.kind ~= "done" and q.kind ~= "closed" and q.kind ~= "unknown" then
		if quest.finish then GameTooltip:AddLine("|cffffd100Turn in:|r " .. WhoWhere(quest.finish), 1, 1, 1, true) end
		local line = QuestLine(q)
		if line and q.kind ~= "turnin" and q.kind ~= "active" then GameTooltip:AddLine(line, 1, 1, 1, true) end
		GameTooltip:AddLine("<Click to show the way>", GREEN[1], GREEN[2], GREEN[3])
	end
	GameTooltip:Show()
end

-- The quest's way on the arrow (Dungeons.lua NextStep: the giver, the hand-in, the first step of an open chain, a
-- target's dungeon entrance); a quest with no way to point at says why in the chat.
local function GuideTo(q)
	local G = ns.DungeonGuide
	if not (G and G.NextStep and ns.Nav and ns.Nav.SetTarget) then return end
	local ok, place, why = pcall(G.NextStep, q.key)
	if ok and type(place) == "table" then
		place.spookieQuest = q.key
		ns.Nav.SetTarget(place)
		Redraw()
	else
		ns.Print(("%s: %s"):format(q.title or "?", ok and why or "nothing to point at."))
	end
end

local function QuestHeader(f, index)
	local head = f.qheads[index]
	if head then return head end
	head = CreateFrame("Frame", nil, f.qChild)
	head:SetSize(ROW_W, HEAD_H)
	head.text = Font(head, "OVERLAY", "GameFontNormal", 12)
	head.text:SetPoint("TOPLEFT", 0, -7)
	head.rule = head:CreateTexture(nil, "ARTWORK")
	SetPiece(head.rule, "rule")
	head.rule:SetHeight(8)
	head.rule:SetAlpha(0.85)
	f.qheads[index] = head
	return head
end

local function QuestRow(f, index)
	local row = f.qrows[index]
	if row then return row end
	row = CreateFrame("Button", nil, f.qChild)
	row:SetSize(ROW_W, QROW_H)
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	SetPiece(row.bg, "row")
	row.selected = row:CreateTexture(nil, "BORDER")
	row.selected:SetAllPoints()
	SetPiece(row.selected, "rowSelected")
	row.selected:Hide()
	row.hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.hover:SetAllPoints()
	SetPiece(row.hover, "rowHover")
	row.hover:Hide()
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(16, 16)
	row.title = Font(row, "OVERLAY", "GameFontNormal", 12)
	row.title:SetWidth(ROW_W - NX - 8)
	-- (14 of the dungeon quests' titles are wider than a row - "[60] The Left Piece of Lord Valthalak's Amulet": whole
	-- in the row's tooltip, docs/DESIGN.md "Columns in a list row")
	row.title.cutWithTip = true
	row.line = Font(row, "OVERLAY", "GameFontHighlightSmall", 11)
	row.line:SetPoint("TOPLEFT", NX, -22)
	row.line:SetWidth(ROW_W - NX - 8)
	row.line.cutWithTip = true -- (a long "Turn in: who, zone": whole in the tooltip)
	Color(row.line, HI)
	row:SetScript("OnEnter", function(self)
		self.hover:Show()
		QuestTip(self)
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		HideTip()
	end)
	row:SetScript("OnClick", Guard(function(self) if self.quest then GuideTo(self.quest) end end))
	f.qrows[index] = row
	return row
end

local function DifficultyCode(level, grey)
	if grey then return "|cff808080" end
	local c = level and level > 0 and GetQuestDifficultyColor and GetQuestDifficultyColor(level)
	if type(c) == "table" and type(c.r) == "number" then return ("|cff%02x%02x%02x"):format(c.r * 255, c.g * 255, c.b * 255) end
	return "|cffffd100"
end

local function DrawQuests(f, key)
	local list = QuestList(key)
	local y, heads, rows, rank = 0, 0, 0, nil
	for _, q in ipairs(list) do
		if q.rank ~= rank then
			if rank then y = y + 4 end
			rank = q.rank
			heads = heads + 1
			local head = QuestHeader(f, heads)
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", f.qChild, "TOPLEFT", 0, -y)
			head.text:SetText(GroupName(rank))
			local w = math.ceil(tonumber(head.text:GetStringWidth()) or 60) + 8
			head.rule:ClearAllPoints()
			head.rule:SetPoint("TOPLEFT", head, "TOPLEFT", w, -9)
			head.rule:SetWidth(math.max(1, ROW_W - w))
			head:Show()
			y = y + HEAD_H
		end
		rows = rows + 1
		local row = QuestRow(f, rows)
		local done = q.kind == "done"
		local grey = done or q.kind == "closed" or q.kind == "unknown"
		local h = done and QDONE_H or QROW_H
		row:SetHeight(h)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", f.qChild, "TOPLEFT", 0, -y)
		row.quest = q
		if q.kind == "done" or q.kind == "closed" or q.kind == "unknown" then
			if A() then A().Set(row.icon, "questDone", CHECK_CHAIN) else row.icon:SetAtlas("common-icon-checkmark") end
		else
			row.icon:SetTexture(QUEST_FILES[q.kind] or QUEST_FILES.available)
			row.icon:SetTexCoord(0, 1, 0, 1)
		end
		row.icon:SetDesaturated(DIM_KINDS[q.kind] and true or false)
		row.icon:ClearAllPoints()
		row.icon:SetPoint("TOPLEFT", 11, -math.floor((h - 16) / 2))
		local guided = Guided(q.key)
		local code = DifficultyCode(q.level, grey)
		local level = (q.level or 0) > 0 and (code .. "[" .. q.level .. "]|r ") or ""
		row.title:SetText(level .. (guided and "|cffffd100" or code) .. (q.title or "?") .. "|r")
		row.title:ClearAllPoints()
		row.title:SetPoint("TOPLEFT", NX, done and -7 or -6)
		local line = not done and QuestLine(q) or nil
		row.line:SetText(line or "")
		row.line:SetShown(line ~= nil)
		row.selected:SetShown(guided)
		row:Show()
		y = y + h + 3
	end
	for index = heads + 1, #f.qheads do f.qheads[index]:Hide() end
	for index = rows + 1, #f.qrows do f.qrows[index]:Hide() end
	f.qChild:SetHeight(math.max(ROW_STEP, y))
	f.noQuests:SetShown(rows == 0)
	if f.shownQuests ~= key then
		f.shownQuests = key
		f.qlist:SetVerticalScroll(0)
	end
	f.questCount = rows
end

-- The panel for the picture and floor shown. how: what the player just did (see DrawBosses), nil for a redraw.
local function DrawJournal(key, pic, view, floorIndex, how, both)
	local f = journal
	if f.SetTitle then pcall(f.SetTitle, f, "") end
	f.ownTitle:SetText(DungeonName(key))
	local hasBox = #view.floors > 1
	Layout(f, hasBox)
	f.floorBox:SetShown(hasBox)
	f.floorBox.key = key
	if hasBox then f.floorBox.text:SetText(FloorName(key, view.floors[floorIndex], floorIndex)) end
	for kind, b in pairs(f.radios) do
		b:SetShown(both and true or false)
		SetRadio(b, kind == pic)
	end
	local drawn = Overlay.Drawn(key)
	local first = drawn and drawn.floors[1]
	f.radios.drawn.credit = first and first.credit or nil
	-- Quests only while the guide's quest data runs and for a dungeon it lists (a raid has none); without it the panel
	-- is the Bosses page alone. "Dungeon loot" only where Dungeon loot has the dungeon (Data/Loot.lua; raids: Data/RaidLoot.lua).
	local quests = QuestsOn() and DungeonOf(key) ~= nil
	if not quests then chosenTab = "bosses" end
	f.tabs.quests:SetShown(quests)
	for name, tab in pairs(f.tabs) do SetTab(tab, name == chosenTab) end
	f.bossPage:SetShown(chosenTab == "bosses")
	f.questPage:SetShown(chosenTab == "quests")
	f.open:SetShown(chosenTab == "bosses" and ((ns.Data.Loot and ns.Data.Loot[key]) or (ns.Data.RaidLoot and ns.Data.RaidLoot[key])) ~= nil)
	f.picture, f.floorIndex = pic, floorIndex
	if chosenTab == "quests" then
		DrawQuests(f, key)
	else
		DrawBosses(f, key, pic, view, floorIndex, how)
	end
end

-- Where the panel goes: beside the map's right edge (TOPLEFT on its TOPRIGHT + 6), left of it when the screen has
-- no room there, over the canvas's right 340 when the map is full-screen or neither side has room.
local function PlaceJournal()
	local map = rawget(_G, "WorldMapFrame")
	if not (journal and map) then return end
	local mapScale = tonumber(map:GetEffectiveScale()) or 1
	local uiScale = tonumber(UIParent:GetEffectiveScale()) or 1
	journal:SetScale(mapScale / uiScale)
	local height = tonumber(map:GetHeight()) or 500
	journal:SetHeight(height)
	journal:ClearAllPoints()
	journal:SetFrameStrata(AboveMap())
	local left, right = tonumber(map:GetLeft()), tonumber(map:GetRight())
	local screen = (tonumber(UIParent:GetRight()) or 0) * uiScale
	local need = (JOURNAL_W + GAP) * mapScale
	local maximized = map.IsMaximized and select(2, pcall(map.IsMaximized, map)) == true
	local panelRight
	if not maximized and right and right * mapScale + need <= screen then
		journal:SetPoint("TOPLEFT", map, "TOPRIGHT", GAP, 0)
		journal.side = "right"
		panelRight = right * mapScale + need
	elseif not maximized and left and left * mapScale - need >= 0 then
		journal:SetPoint("TOPRIGHT", map, "TOPLEFT", -GAP, 0)
		journal.side = "left"
		panelRight = left * mapScale - GAP * mapScale
	else
		local container = Container() or map
		journal:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, 0)
		journal:SetHeight(tonumber(container:GetHeight()) or height)
		journal.side = "over"
		panelRight = (right or 0) * mapScale
	end
	-- The room for a tooltip on the panel's right (the user's screen of 2026-11-18 leaves about 140 there: left then).
	journal.tipLeft = screen - panelRight < TIP_ROOM * mapScale
	journal.restPoint = { journal:GetPoint(1) }
end

--------------------------------------------------------------------------------
-- Showing and hiding
--------------------------------------------------------------------------------

-- The dungeon whose map can show now, or nil: a dungeon we have a picture of (Terrain or Drawn).
local function Wanted()
	if unsafe or not built or not On("mapOverlay") then return nil end
	-- (2026-12-17: M opens the dungeon map window here, Modules/DungeonMap: the world map shows the world, no second
	-- dungeon map laid over it)
	if ns.DungeonMap and ns.DungeonMap.HoldsKey and ns.DungeonMap.HoldsKey() then return nil end
	local map = rawget(_G, "WorldMapFrame")
	if not (map and map:IsShown()) then return nil end
	local key = Here()
	if not (key and Picture(key)) then return nil end
	return key
end
Overlay.Wanted = Wanted

local function StopMotion(frame)
	if A() and A().Stop then A().Stop(frame, "show") end
end

-- Shown again while it was still fading out (the map closed and opened fast): the fade-out stops where it is (a newer
-- tween in the same slot takes over, its Hide never runs) and it comes back from there.
local function ShowJournal(on)
	if not journal then return end
	if on and (not journal:IsShown() or journal.hiding) then
		local from = 0
		if journal:IsShown() then from = tonumber(journal:GetAlpha()) or 0 end
		journal.hiding = false
		StopMotion(journal)
		PlaceJournal()
		journal:SetAlpha(from)
		journal:Show()
		local p = journal.restPoint
		local dx = journal.side == "left" and 12 or -12
		Animate(journal, "show", 0.2, from > 0 and 0 or 0.06, function(t)
			journal:SetAlpha(from + (1 - from) * t)
			if p and p[1] then journal:SetPoint(p[1], p[2], p[3], (p[4] or 0) + dx * (1 - from) * (1 - t), p[5] or 0) end
		end)
	elseif not on and journal:IsShown() and not journal.hiding then
		journal.hiding = true
		local p = journal.restPoint
		local dx = journal.side == "left" and 8 or -8
		local from = tonumber(journal:GetAlpha()) or 1
		Animate(journal, "show", 0.14, 0, function(t)
			journal:SetAlpha(from * (1 - t))
			if p and p[1] then journal:SetPoint(p[1], p[2], p[3], (p[4] or 0) + dx * t, p[5] or 0) end
		end, function()
			journal.hiding = false
			journal:Hide()
		end)
	end
end

function Overlay.HideJournal(byUser)
	if byUser then Overlay.journalClosed = true end
	ShowJournal(false)
end

local function ShowOverlay(on, duration)
	if not overlay then return end
	if on and (not overlay:IsShown() or overlay.hiding) then
		local from = overlay:IsShown() and (tonumber(overlay:GetAlpha()) or 0) or 0
		overlay.hiding = false
		StopMotion(overlay)
		overlay:SetAlpha(from)
		overlay:Show()
		Animate(overlay, "show", 0.2, 0, function(t) overlay:SetAlpha(from + (1 - from) * t) end)
	elseif not on and overlay:IsShown() and not overlay.hiding then
		overlay.hiding = true
		local from = tonumber(overlay:GetAlpha()) or 1
		Animate(overlay, "show", duration or 0.14, 0, function(t) overlay:SetAlpha(from * (1 - t)) end, function()
			overlay.hiding = false
			overlay:Hide()
		end)
	end
end

function Redraw(how)
	local key = Wanted()
	if not key then return end
	local pic, view, both = Picture(key)
	local floorIndex = ShownFloor(key, pic, view)
	-- The panel first: it settles the chosen boss the pins light up.
	if journal and journal:IsShown() then DrawJournal(key, pic, view, floorIndex, how, both) end
	if overlay and overlay:IsShown() and not overlay.hiding then DrawOverlay(key, pic, view, floorIndex, how) end
end
Overlay.Redraw = Redraw

-- The map changed size (maximized, back to a window): the panel's place again, at rest (no motion), laid out anew.
function Overlay.Replace()
	if not (journal and journal:IsShown() and not journal.hiding) then return end
	StopMotion(journal)
	PlaceJournal()
	journal:SetAlpha(1)
	Redraw()
end

-- Shows or hides ours for the map as it is now. again: a redraw of what shows (no map-open state is reset).
function Overlay.Update(again)
	local key = Wanted()
	if overlay and key then
		-- The map's strata is the game rule's (set in its OnShow) or a maximized map's: ours one above it, each time.
		overlay:SetFrameStrata(AboveMap())
	end
	if not key then
		ShowOverlay(false)
		ShowJournal(false)
		return
	end
	local pic, view, both = Picture(key)
	local floorIndex = ShownFloor(key, pic, view)
	-- The panel first: it settles the chosen boss the pins light up.
	if On("mapJournal") and not Overlay.journalClosed then
		if not journal then BuildJournal() end
		ShowJournal(true)
		DrawJournal(key, pic, view, floorIndex, nil, both)
	else
		ShowJournal(false)
	end
	if userOff then
		ShowOverlay(false)
	else
		ShowOverlay(true)
		DrawOverlay(key, pic, view, floorIndex, nil)
	end
	if not again then
		local map = rawget(_G, "WorldMapFrame")
		local okID, mapID = pcall(map.GetMapID, map)
		shownMapID = okID and IsPlain(mapID) and mapID or nil
	end
end

-- Our map, stepped aside (a right-click, the map browsed away), comes back for a choice in the panel.
local function ComeBack()
	if not userOff then return end
	userOff = false
	Overlay.Update(true)
end

-- The panel's choices (its clicks, the floor menu, a pin).
function Overlay.ChooseTab(tab)
	if tab ~= "bosses" and tab ~= "quests" then return end
	chosenTab = tab
	HideTip()
	Redraw("tab")
end

function Overlay.ChoosePicture(pic)
	local key = Wanted()
	if not key then return end
	local _, _, both = Picture(key)
	if not both or (pic ~= "drawn" and pic ~= "terrain") then return end
	chosenPicture[key] = pic
	ComeBack()
	Redraw("picture")
end

function Overlay.ChooseFloor(index)
	local key = Wanted()
	if not key then return end
	local pic, view = Picture(key)
	if not view.floors[index] then return end
	chosenFloor[key .. ":" .. pic] = index
	ComeBack()
	Redraw("floor")
end

-- A boss chosen (a row, a pin; from: "row" | "pin"): marked and its loot shown; a boss placed on another floor of the
-- picture shown turns the map and the floor box to it; its pin pulses once.
function ChooseBoss(key, npc, from)
	if not (key and npc) then return end
	chosenBoss[key], bossByUser[key] = npc, true
	local how = from == "pin" and "pin" or "row"
	local pic, view = Picture(key)
	local pin = view and PinOf(pic, view, npc)
	if pin and (pin.floor or 1) ~= ShownFloor(key, pic, view) then
		chosenFloor[key .. ":" .. pic] = pin.floor or 1
		how = "bossFloor"
	end
	if pin then ComeBack() end
	Redraw(how)
	if pin then Pulse(npc) end
end

-- The floor box's menu (UI/ContextMenu.lua's blizzard look under the box, the dungeon's name in its band; never
-- Blizzard's Menu system): the floors of the picture shown.
function Overlay.FloorMenu(owner)
	local key = Wanted()
	if not (key and ns.DropdownMenu) then return end
	local pic, view = Picture(key)
	ns.DropdownMenu(owner, function(_, root)
		root:CreateTitle(DungeonName(key))
		for index, floor in ipairs(view.floors) do
			root:CreateRadio(FloorName(key, floor, index), function() return ShownFloor(key, pic, view) == index end, function()
				Overlay.ChooseFloor(index)
			end)
		end
	end, { style = "blizzard" })
end

-- Right-click on our map (spec "Button bar"): ours steps aside and the world map glides to the dungeon's entrance
-- (SpookieUI's entrance, Dungeons.lua EntranceOf, else SpookieUI Map's own of the instance). In combat only the step
-- aside: the glide is SpookieUI Map's code moving Blizzard's map, never from ours in combat.
function ToEntrance()
	userOff = true
	ShowOverlay(false, 0.12)
	if InCombatLockdown() then return false end
	local bridge = Bridge()
	if not (bridge and type(bridge.ShowEntrance) == "function") then return false end
	local c, north, west
	local G, dungeon = ns.DungeonGuide, DungeonOf(Here())
	if not dungeon then -- a raid: its entrance in Data/Dungeons.lua's ns.Data.Raids (EntranceOf takes those too)
		for _, raid in ipairs(ns.Data.Raids or {}) do if raid.key == Here() then dungeon = raid end end
	end
	if dungeon and G.EntranceOf and ns.Nav and ns.Nav.PlaceWorldPosition then
		local ok, place = pcall(G.EntranceOf, dungeon)
		if ok and type(place) == "table" then
			local okW, pc, px, py = pcall(ns.Nav.PlaceWorldPosition, place)
			if okW and IsPlain(pc) and IsPlain(px) and IsPlain(py) then c, north, west = pc, px, py end
		end
	end
	local ok, moved = pcall(bridge.ShowEntrance, c, north, west)
	return ok and moved == true
end
-- (the dungeon map window's world map button: the world map the player just opened glides to the way in, 2026-12-17)
Overlay.ToEntrance = function() return ToEntrance() end

-- The map's open settles for this long: a map change in it is part of the open, not the player browsing away (report
-- 20261121-022040, Stratholme: the map shown at 02:20:13 and in the same second SpookieUI Map set another map under
-- its view - map.mapID written by SpookieUI_Map, no click on the map - so ours stepped aside at once and the panel
-- stood beside the plain map: "why is there no Strat map?"). A tracker click opening the map on a quest's zone is
-- the same: the open, then Blizzard's own map change.
Overlay.SETTLE = 1
local settling = false
local settleGeneration = 0

local function CurrentMapID()
	local map = rawget(_G, "WorldMapFrame")
	local okID, mapID = pcall(map.GetMapID, map)
	return okID and IsPlain(mapID) and mapID or nil
end

local function OnMapShow()
	userOff, Overlay.journalClosed = false, false
	settling = true
	settleGeneration = settleGeneration + 1
	local generation = settleGeneration
	C_Timer.After(Overlay.SETTLE, Guard(function()
		if generation ~= settleGeneration then return end
		settling = false
		if overlay and overlay:IsShown() and not userOff then shownMapID = CurrentMapID() or shownMapID end
	end))
	Overlay.Update(false)
end

local function OnMapHide()
	ShowJournal(false)
	if overlay then
		StopMotion(overlay)
		overlay.hiding = false
		overlay:Hide()
	end
end

-- Blizzard changed the map (the player browsed away, the right-click's glide): ours steps aside in 120 ms; a choice
-- in the panel brings it back, as does opening the map again.
local function OnMapChanged()
	if not (overlay and overlay:IsShown()) then return end
	local mapID = CurrentMapID()
	if mapID ~= nil and shownMapID ~= nil and mapID == shownMapID then return end
	-- (in the open's first SETTLE seconds: the open's own map change, ours stays on that map)
	if settling then shownMapID = mapID or shownMapID return end
	userOff = true
	ShowOverlay(false, 0.12)
end

local function Build()
	if built then return end
	local map = rawget(_G, "WorldMapFrame")
	local container = Container()
	if not (map and container and map.HookScript) then return end
	built = true
	BuildOverlay(container)
	map:HookScript("OnShow", Guard(OnMapShow))
	map:HookScript("OnHide", Guard(OnMapHide))
	map:HookScript("OnSizeChanged", Guard(function() Overlay.Replace() end))
	-- A map change: Blizzard's own "MapCanvas.MapSet" (MapCanvasMixin:SetMapID, the only caller of OnMapChanged, fires
	-- it with the new map ID already set), not a hooksecurefunc on OnMapChanged (rulebook "hooksecurefunc on a Blizzard
	-- manager frame broke its own event handler"). Every canvas fires it: only the world map's own map counts.
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("MapCanvas.MapSet", Guard(function(_, mapID)
			local okID, current = pcall(map.GetMapID, map)
			-- a frame later, when Blizzard has finished the change (OnMapChanged), as the old post-hook ran (2026-10-10)
			if okID and IsPlain(current) and IsPlain(mapID) and current == mapID then C_Timer.After(0, Guard(OnMapChanged)) end
		end), Overlay)
	end
	if map:IsShown() then OnMapShow() end
end
Overlay.Build = Build

-- The blocks the companion answers for: protected calls of the world map and its canvas that our taint could reach
-- (rulebook "Two map taint vectors": Blizzard's map pins call SetPropagateMouseClicks / SetPassThroughButtons). A block
-- of anything else (a quest share, a target, "UNKNOWN()") is not ours and leaves the map alone.
local OWNED = { "WorldMap", "QuestMap", "MapCanvas", "SetPropagateMouseClicks", "SetPropagateMouseMotion", "SetPassThroughButtons" }
local function Owned(fn)
	if not IsPlain(fn) or type(fn) ~= "string" then return false end
	for _, name in ipairs(OWNED) do
		if fn:find(name, 1, true) then return true end
	end
	return false
end
Overlay.Owned = Owned

local loader = CreateFrame("Frame")
loader:SetScript("OnEvent", Guard(function(self, event, a, b)
	if event == "ADDON_LOADED" then
		if a == "Blizzard_WorldMap" then
			self:UnregisterEvent("ADDON_LOADED")
			Build()
		end
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		if IsPlain(a) and a == "SpookieUI" and Owned(b) and ((overlay and overlay:IsShown()) or (journal and journal:IsShown())) then
			blockedCount = blockedCount + 1
			if not unsafe then
				unsafe = true
				ns.Print(("the dungeon map on the world map turned itself off for this session (the game blocked %s). Dungeon loot's Map view shows the same."):format(IsPlain(b) and tostring(b) or "an action"))
			end
			ShowOverlay(false)
			ShowJournal(false)
		end
	else
		-- Kills and runs: redraw in place while ours is up.
		Redraw()
	end
end))

-- SpookieUI Map's dungeon view opens on the floor this journal shows (report 2026-11-18: it opened on Crusader's
-- Square in Slaughter Square). Only inside that dungeon (outside, an entrance's wing picks the floor, as OpenMap does):
-- { tile = the floor's first art tile, name } of FloorIndex (chosen here this session, the client's floor, the wing
-- of the last kill, the first boss alive), or nil. The bridge's Spookie.SetDungeonFloor (patch dungeon-floor-spookie).
-- (Since 2026-11-19 that view is pinned off - one dungeon map, ours - so this answers only if a player turns it on
-- in SpookieUI Map's own menu for a session.)
function Overlay.FloorForMap(instanceMapID)
	local key = Here()
	local data = key and MapData(key)
	if not (data and data.floors and instanceMapID and (data.map == instanceMapID or InstanceHere() == instanceMapID)) then return nil end
	local floor = data.floors[FloorIndex(key, data)]
	if type(floor) ~= "table" then return nil end
	return { tile = type(floor.tiles) == "table" and floor.tiles[1] or nil, name = floor.name }
end
local GuardedFloorForMap = Guard(Overlay.FloorForMap)

-- Registers it with SpookieUI Map while the companion's map or This run is on (nil otherwise: OpenMap's own pick).
local function FloorToMap(settings)
	local bridge = Bridge()
	if not (bridge and type(bridge.SetDungeonFloor) == "function") then return false end
	local on = type(settings) == "table" and (settings.mapOverlay or settings.thisRun) and true or false
	return pcall(bridge.SetDungeonFloor, on and GuardedFloorForMap or nil) and true or false
end

-- DungeonRunsOptions.lua's Refresh.
function Overlay.Refresh(settings)
	db = settings
	FloorToMap(settings)
	loader:UnregisterAllEvents()
	if db.mapOverlay then
		if not built then
			if C_AddOns.IsAddOnLoaded("Blizzard_WorldMap") or (rawget(_G, "WorldMapFrame") and Container()) then Build() end
			if not built then loader:RegisterEvent("ADDON_LOADED") end
		end
		for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
			if C_EventUtils.IsEventValid(event) then loader:RegisterEvent(event) end
		end
	end
	Overlay.Update(true)
end

if ns.DungeonRuns then
	ns.DungeonRuns.OnChange(function(what)
		if what == "run" or what == "kill" then Redraw() end
	end)
end
-- The quest log changed (Dungeons.lua's listeners: a moment after quest log, level and client answers): the quest
-- marks inside and the Quests tab follow while ours is up (Redraw does nothing while it is not; no event of its own).
if ns.DungeonGuide and ns.DungeonGuide.OnChange then
	ns.DungeonGuide.OnChange(Guard(function() Redraw() end))
end

-- The self-test and the harness: our frames, whether the companion turned itself off, the blocks counted.
function Overlay.Frames() return overlay, journal end
function Overlay.Pins() return pins end
function Overlay.Unsafe() return unsafe, blockedCount end
function Overlay.QuestPins() return questPins end
function Overlay.SteppedAside() return userOff end
function Overlay.ResetForTest()
	built, overlay, journal, pins = false, nil, nil, {}
	questPins = {}
	unsafe, userOff, blockedCount, shownMapID = false, false, 0, nil
	settling, settleGeneration = false, settleGeneration + 1
	chosenTab = "bosses"
	Overlay.journalClosed = false
	for _, t in ipairs({ chosenFloor, chosenBoss, chosenPicture, bossByUser, drawnViews }) do
		for k in pairs(t) do t[k] = nil end
	end
end
