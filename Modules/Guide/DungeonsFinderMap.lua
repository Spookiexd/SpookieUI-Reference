-- Dungeon loot's Map view (wave 5, docs/mockups/wave5.html section 5, wave5/spec.html "Map view" and Motion): the
-- dungeon's old WorldMap art the client still ships (Data/DungeonMaps.lua: per floor 4 x 3 tiles of 256, the visible
-- 1002 x 668) fitted whole in a 572 x 381 canvas (Map.Fit: both axes, aspect kept, centred - 0.5704 for the classic
-- floors) at 8, 80 of the right inset, on a black 3-unit mat in InsetFrameTemplate's edges. Caves a floor's art leaves
-- out (floor.undrawn: Wailing Caverns' east, where Pythas, Skum and the Faerie Dragon stand) get a note in the
-- parchment's ink there, and their pins say it in the tooltip. On it the bosses and rares as round portraits (30, SetPortraitTextureFromCreatureDisplayID in a circle mask)
-- in the Adventure Guide's ring (42; a rare's desaturated), the kill order on the quest POI number at the lower left, a
-- boss killed this run grey (desaturated, 0.6) with the tracker's tick; the chosen one with its ring added again at
-- 0.55; the entrance as the Dungeon atlas (30) with "Entrance" left under it (right when a pin is there). The wing tabs
-- are the floors; a dungeon with floors but no wings gets a floor menu at the map's top-left.
-- Forever's own dungeons (no WorldMap art) draw a minimap floor instead (Data/DungeonTileMaps.lua, 2026-11-09): the
-- client's minimap tiles cut to the dungeon's crop, its empty tiles a flat fill, fitted like any floor; on it the
-- world map's player arrow while the player is in that instance (UnitPosition through the floor's world bounds).
--
-- Pins from the data: x / y are fractions of the visible art; a pin keeps its whole 42 (and its badge and tick) inside
-- the canvas, and pins that would meet are pushed apart (Scarlet Monastery's three rares share one spawn point) - one
-- layout, Map.Layout, which docs/harness/wave5a.lua checks. place = true (no position known yet: Forever's own npcs,
-- a boss a script summons) is not drawn: such bosses are named under the map ("Not on the map yet"); guess = true (the
-- floor is not certain) says so in its tooltip; proxy (the spawn of the npc that summons it) says it appears there.
-- A click on a pin chooses that boss and brings the Loot view back (DungeonLootPane.lua's FromPin).
--
-- Also here, because this file loads after Guide > Dungeon runs' own files: the two ways in for the world map
-- companion (ns.DungeonMapOverlay.SetHandlers: open Dungeon loot on a boss, or on its Map), and the redraws when a run,
-- a kill, a drop or the share queue changes (ns.DungeonRuns.OnChange, ns.DungeonShare.OnChange).
-- Motion: the tab's own cross-fade (DungeonLootPane.lua); a floor switch: the new floor fades in (160 ms) in place.

local _, ns = ...

local Map = {}
ns.DungeonFinderMap = Map

local K = ns.DungeonFinderKit
local A = K.A
local Font = A.Font
local Guard = ns.Guard("dungeon map view")

local M = {
	X = 8, Y = 64, W = 714, H = 476, MAT = 3,
	ART_W = 1002, ART_H = 668, TILE = 256,
	PIN = 42, PORTRAIT = 30, POI = 20, TICK_W = 22, TICK_H = 19, GAP = 2,
	EDGE = 26, -- a pin's centre keeps this far from the canvas's edges: its 42 and the badge (5 out) and tick (4 out)
	ENTRANCE = 30, MENU_W = 136, MENU_MAX = 226, MENU_RIGHT = 820, MENU_Y = 30, MENU_H = 24, UNDRAWN_W = 150,
	PLAYER = 28, -- you are here on a minimap floor (Forever's dungeons)
}
Map.M = M

local function Loot() return ns.DungeonLoot end
local function V() return ns.DungeonLoot.State() end

--------------------------------------------------------------------------------
-- Data (read defensively: a dungeon, a floor or a field may be missing)
--------------------------------------------------------------------------------

-- The dungeon's map data, or nil when it has no floor with art in the client (the Map tab is disabled then). One reader
-- with the world map companion: Data/DungeonMaps.lua, or for Forever's own dungeons their minimap floors
-- (Data/DungeonTileMaps.lua) joined with DungeonMaps' pins (DungeonMapOverlay.lua Overlay.MapData).
function Map.Data(key)
	return ns.DungeonMapOverlay.MapData(key)
end

local function Usable(floor)
	return type(floor) == "table" and type(floor.tiles) == "table" and #floor.tiles > 0 and floor.inClient ~= false
end

-- The floors with art, in order: { { index, floor } }.
function Map.Floors(data)
	local out = {}
	for index, floor in ipairs(data and data.floors or {}) do
		if Usable(floor) then out[#out + 1] = { index = index, floor = floor } end
	end
	return out
end

-- A floor named like the wing (Scarlet Monastery: the wing tabs are its floors), or nil.
local function NamedFloor(data, wing)
	if not wing then return nil end
	for index, floor in ipairs(data.floors) do if floor.name == wing and Usable(floor) then return index end end
	return nil
end
Map.NamedFloor = NamedFloor

-- The floor to show: the one named like the wing; else the one chosen in the floor menu; else the floor holding most
-- of the wing's bosses (Dire Maul's East / West / North, Blackrock Spire's Lower / Upper, Stratholme's Live / Undead
-- name no floor); else the first with art.
function Map.FloorFor(key, data, wing)
	local named = NamedFloor(data, wing)
	if named then return named end
	local chosen = ns.DungeonLoot and V().floor[key]
	if chosen and Usable(data.floors[chosen]) then return chosen end
	if wing and ns.DungeonRuns then
		local count, best = {}, nil
		local list = type(data.pins) == "table" and data.pins or {}
		for _, pin in ipairs(list) do
			local boss = type(pin) == "table" and type(pin.npc) == "number" and ns.DungeonRuns.Boss(pin.npc)
			local f = pin.floor or 1
			if boss and boss.wing == wing and not pin.place and Usable(data.floors[f]) then
				count[f] = (count[f] or 0) + 1
				if not best or count[f] > count[best] then best = f end
			end
		end
		if best then return best end
	end
	local first = Map.Floors(data)[1]
	return first and first.index or 1
end

-- A floor's art in its own units (the classic 1002 x 668 for 4 x 3 tiles, else whole tiles) and its tile grid.
function Map.FloorSize(floor)
	local cols = tonumber(floor.cols) or 4
	local rows = tonumber(floor.rows) or math.ceil(#floor.tiles / cols)
	local w, h = tonumber(floor.width), tonumber(floor.height)
	if not (w and h) then
		if cols == 4 and rows == 3 then w, h = M.ART_W, M.ART_H else w, h = cols * M.TILE, rows * M.TILE end
	end
	return w, h, cols, rows
end

-- The art in the canvas: the scale that fits it whole on both axes, aspect kept (0.7126 for the classic 1002 x 668
-- floors), centred on the axis with room left. Returns k, the offsets, the art's size.
-- (2026-10-11, report 045037: the canvas never cropped Wailing Caverns' art - the whole parchment shows - but nothing
-- may: a floor of another size, or a canvas of another shape, fits whole too; docs/harness/wave5a.lua checks every
-- floor's drawn rect against the canvas.)
function Map.Fit(floor)
	local w, h = Map.FloorSize(floor)
	local k = math.min(M.W / w, M.H / h)
	return k, (M.W - w * k) / 2, (M.H - h * k) / 2, w, h
end

-- The tiles of a floor, stitched row-major from its file IDs: { { index, file, x, y, size, w, h, l, r, t, b } } in
-- canvas units (size = w; l..b its texture coords). A minimap floor (Forever's dungeons): only the crop, each tile cut to
-- it, empty tiles left out (DungeonMapOverlay.lua Overlay.TilePieces, the one cut both views draw).
function Map.TilePlaces(floor)
	local k, ox, oy = Map.Fit(floor)
	local out = ns.DungeonMapOverlay.TilePieces(floor, k)
	for _, piece in ipairs(out) do
		piece.x, piece.y, piece.size = ox + piece.x, oy + piece.y, piece.w
	end
	return out
end

-- The kill order of a boss (its place among the bosses of its wing, or of the dungeon), nil for a rare: Dungeon runs'
-- Runs.OrderOf, the one numbering the world map companion shows too.
local function OrderOf(key, npc)
	local Runs = ns.DungeonRuns
	return Runs and Runs.OrderOf(key, npc) or nil
end
Map.OrderOf = OrderOf

-- The pins of a floor: { npc, x, y (fractions of the art), rare, guess, proxy, rec, order }; and the npcs with no place
-- yet (place = true; by name, also a pin with no npc id) as the second value.
function Map.Pins(key, data, floorIndex)
	local Runs = ns.DungeonRuns
	local pins, unplaced, seen = {}, {}, {}
	local list = type(data.pins) == "table" and data.pins or (type(data.bosses) == "table" and data.bosses or {})
	for _, pin in ipairs(list) do
		if type(pin) == "table" and pin.place and pin.npc == nil and type(pin.name) == "string" then
			-- A boss with no npc id yet (The Drowned City's, 2026-11-09): named under the map by its Data/Loot.lua name.
			unplaced[#unplaced + 1] = pin.name
		elseif type(pin) == "table" and type(pin.npc) == "number" and not seen[pin.npc] then
			local rec, _, rare = nil, nil, nil
			if Runs then rec, _, rare = Runs.Boss(pin.npc) end
			rec = rec or { id = pin.npc, name = pin.name }
			rare = (rare or pin.rare) and true or false
			if pin.place or type(pin.x) ~= "number" or type(pin.y) ~= "number" then
				if pin.place then unplaced[#unplaced + 1] = rec.name or pin.name or "?" end
			elseif (pin.floor or 1) == floorIndex then
				seen[pin.npc] = true
				pins[#pins + 1] = { npc = pin.npc, x = pin.x, y = pin.y, rare = rare, guess = pin.guess and true or false,
					proxy = pin.proxy, undrawn = pin.undrawn and true or false, rec = rec, order = not rare and OrderOf(key, pin.npc) or nil }
			end
		end
	end
	return pins, unplaced
end

-- Places pins in the canvas (w x h): each centre from its fraction of the art, kept EDGE from the canvas's edges, and
-- pins that would meet pushed apart along the axis that needs less (identical points: sideways, in data order) until
-- no two 42 boxes are closer than GAP - a few rounds of relaxation (ns.DungeonMapOverlay.Spread: the one placement,
-- shared with the world map companion). Sets pin.cx, pin.cy (from the top left).
function Map.Layout(pins, floor)
	local k, ox, oy, w, h = Map.Fit(floor)
	for _, pin in ipairs(pins) do
		pin.cx, pin.cy = ox + pin.x * w * k, oy + pin.y * h * k
		pin.dataX, pin.dataY = pin.cx, pin.cy
	end
	return ns.DungeonMapOverlay.Spread(pins, M.W, M.H, M.EDGE, M.PIN + M.GAP)
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function PinTooltip(pin)
	local rec, killedAt = pin.rec or {}, pin.killedAt
	GameTooltip:SetOwner(pin, "ANCHOR_TOPLEFT")
	GameTooltip:SetText(rec.name or "?", 1, 1, 1)
	local Loot = Loot()
	local levelText = Loot and Loot.LevelText(rec)
	if levelText then
		local r, g, b = A.Difficulty(rec.level)
		if levelText == "??" then r, g, b = A.LIGHT_RED[1], A.LIGHT_RED[2], A.LIGHT_RED[3] end
		GameTooltip:AddLine(("Level %s %s"):format(levelText, pin.rare and "Rare Elite" or (rec.elite and "Elite" or "")), r, g, b)
	end
	local Runs = ns.DungeonRuns
	if pin.rare then
		GameTooltip:AddLine("May spawn here", 0.62, 0.62, 0.62)
	elseif killedAt then
		GameTooltip:AddLine("Killed this run at " .. date("%H:%M", killedAt), A.GREEN[1], A.GREEN[2], A.GREEN[3])
	else
		local kills = Runs and K.RunsOpt("killLog") and Runs.Kills(pin.npc)
		if kills and kills.count > 0 then
			GameTooltip:AddLine(("Killed %d %s  ·  best %s"):format(kills.count, kills.count == 1 and "time" or "times", Runs.FightText(kills.best)), 1, 1, 1, 0.88)
		end
	end
	if pin.proxy then GameTooltip:AddLine("Appears here during its event", 0.62, 0.62, 0.62, true) end
	if pin.undrawn then GameTooltip:AddLine("Its cave is not drawn on the game's map: the pin shows where it stands", 0.62, 0.62, 0.62, true) end
	if pin.guess then GameTooltip:AddLine("Its floor is not certain", 0.62, 0.62, 0.62) end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Click for its loot", A.GREEN[1], A.GREEN[2], A.GREEN[3])
	GameTooltip:Show()
end

local function NewPin(map, panel)
	local pin = CreateFrame("Button", nil, map.pinLayer)
	pin:SetSize(M.PIN, M.PIN)
	pin:RegisterForClicks("LeftButtonUp")
	-- The lift (centred, no offset) scales for the press without moving.
	local lift = CreateFrame("Frame", nil, pin)
	lift:SetSize(M.PIN, M.PIN)
	lift:SetPoint("CENTER", pin, "CENTER", 0, 0)
	pin.lift = lift
	pin.shade = lift:CreateTexture(nil, "BACKGROUND")
	A.Set(pin.shade, "softDisc")
	pin.shade:SetVertexColor(0, 0, 0, 0.55)
	pin.shade:SetSize(M.PIN + 6, M.PIN + 6)
	pin.shade:SetPoint("CENTER", 0, -1)
	pin.disc = A.Solid(lift, "BORDER", 0.05, 0.04, 0.03, 1)
	pin.disc:SetSize(M.PORTRAIT, M.PORTRAIT)
	pin.disc:SetPoint("CENTER")
	pin.portrait = lift:CreateTexture(nil, "ARTWORK")
	pin.portrait:SetSize(M.PORTRAIT, M.PORTRAIT)
	pin.portrait:SetPoint("CENTER")
	pin.mask = lift:CreateMaskTexture()
	pin.mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	pin.mask:SetAllPoints(pin.portrait)
	pin.portrait:AddMaskTexture(pin.mask)
	pin.disc:AddMaskTexture(pin.mask)
	pin.ring = A.Texture(lift, "OVERLAY", "guideRing")
	pin.ring:SetAllPoints(lift)
	pin.glow = A.Texture(lift, "OVERLAY", "guideRing", 1)
	pin.glow:SetAllPoints(lift)
	pin.glow:SetBlendMode("ADD")
	pin.glow:SetAlpha(0.55)
	pin.glow:Hide()
	pin.poi = A.Texture(lift, "OVERLAY", "poi", 2)
	pin.poi:SetSize(M.POI, M.POI)
	pin.poi:SetPoint("BOTTOMLEFT", lift, "BOTTOMLEFT", -5, -3)
	pin.number = Font(lift, "OVERLAY", "GameFontHighlightSmall", 11)
	pin.number:SetJustifyH("CENTER")
	pin.number:SetPoint("CENTER", pin.poi, "CENTER", 0, 0)
	pin.number:SetDrawLayer("OVERLAY", 3)
	pin.tick = A.Texture(lift, "OVERLAY", "check", 3)
	pin.tick:SetSize(M.TICK_W, M.TICK_H)
	pin.tick:SetPoint("TOPLEFT", lift, "TOPLEFT", M.PIN - 18, 4)
	pin.tick:Hide()
	-- Under the pointer: a warm light added round it.
	pin.hover = pin:CreateTexture(nil, "HIGHLIGHT")
	A.Set(pin.hover, "softDisc")
	pin.hover:SetBlendMode("ADD")
	pin.hover:SetVertexColor(1, 0.86, 0.6, 0.35)
	pin.hover:SetSize(M.PIN + 8, M.PIN + 8)
	pin.hover:SetPoint("CENTER")
	pin:SetScript("OnEnter", Guard(PinTooltip))
	pin:SetScript("OnLeave", A.HideTip)
	pin:SetScript("OnClick", Guard(function(self)
		-- The press (0.97, 80 ms) is the click's own feedback.
		local l = self.lift
		A.Animate(l, "press", 0.16, 0, function(t)
			local k = t < 0.5 and (1 - 0.03 * t / 0.5) or (0.97 + 0.03 * (t - 0.5) / 0.5)
			l:SetScale(k)
		end, function() l:SetScale(1) end, A.Linear, true)
		A.HideTip(self)
		if ns.DungeonLoot then ns.DungeonLoot.FromPin(panel, self.npc) end
	end))
	return pin
end

function Map.Build(panel, lp)
	-- The mat (black, 3 out of the canvas) in the inset's edges, the canvas clipping the art and the pins.
	local map = CreateFrame("Frame", nil, lp.content) -- (it fades with the pane's other pages)
	map:SetPoint("TOPLEFT", M.X - M.MAT, -(M.Y - M.MAT))
	map:SetSize(M.W + 2 * M.MAT, M.H + 2 * M.MAT)
	A.Solid(map, "BACKGROUND", 0, 0, 0, 1):SetAllPoints()
	local canvas = CreateFrame("Frame", nil, map)
	canvas:SetPoint("TOPLEFT", M.MAT, -M.MAT)
	canvas:SetSize(M.W, M.H)
	canvas:SetClipsChildren(true)
	map.canvas = canvas
	map.tiles = {}
	-- Above the tiles: the entrance, then the pins (levels counted from the canvas: rulebook "Frame levels").
	local marks = CreateFrame("Frame", nil, canvas)
	marks:SetAllPoints()
	marks:SetSize(M.W, M.H)
	marks:SetFrameLevel(canvas:GetFrameLevel() + 2)
	map.marks = marks
	map.entrance = A.Texture(marks, "ARTWORK", "dungeon")
	map.entrance:SetSize(M.ENTRANCE, M.ENTRANCE)
	map.entrance:Hide()
	map.entranceText = Font(marks, "ARTWORK", "GameFontHighlightSmall", 11)
	map.entranceText:SetText("Entrance")
	map.entranceText:Hide()
	-- Caves the art leaves out (floor.undrawn, Wailing Caverns' east): a note in the parchment's own ink where they are.
	map.undrawn = Font(marks, "ARTWORK", "GameFontNormal", 12)
	map.undrawn:SetWidth(M.UNDRAWN_W)
	map.undrawn:SetWordWrap(true)
	map.undrawn:SetJustifyH("CENTER")
	map.undrawn:SetTextColor(A.INK[1], A.INK[2], A.INK[3], 0.9)
	map.undrawn:Hide()
	local pinLayer = CreateFrame("Frame", nil, canvas)
	pinLayer:SetAllPoints()
	pinLayer:SetSize(M.W, M.H)
	pinLayer:SetFrameLevel(canvas:GetFrameLevel() + 6)
	map.pinLayer = pinLayer
	map.pins = {}
	-- "Not on the map yet": bosses with no known place, on a dark band at the canvas's bottom.
	local note = CreateFrame("Frame", nil, canvas)
	note:SetPoint("BOTTOMLEFT", 0, 0)
	note:SetSize(M.W, 20)
	note:SetFrameLevel(canvas:GetFrameLevel() + 3)
	note.shade = note:CreateTexture(nil, "BACKGROUND")
	note.shade:SetAllPoints()
	A.Gradient(note.shade, "VERTICAL", 0, 0, 0, 0.7, 0)
	note.text = Font(note, "ARTWORK", "GameFontHighlightSmall", 11)
	note.text:SetPoint("BOTTOMLEFT", 8, 5)
	note.text:SetWidth(M.W - 16)
	A.Color(note.text, A.HI)
	note:Hide()
	map.note = note
	-- The floor menu: a dungeon with floors but no wings (the wings are the floors otherwise).
	-- (on the window's tab line, where the filter stands on Loot)
	local menu = CreateFrame("Button", nil, panel)
	K.Lift(menu, 15)
	menu:SetPoint("TOPRIGHT", panel, "TOPLEFT", M.MENU_RIGHT, -M.MENU_Y)
	menu:SetSize(M.MENU_W, M.MENU_H)
	menu.art = A.Texture(menu, "BACKGROUND", "dropdown")
	menu.art:SetAllPoints()
	menu.text = Font(menu, "ARTWORK", "GameFontHighlight", 12)
	menu.text:SetPoint("LEFT", 10, 0)
	menu.text:SetWidth(M.MENU_W - 34)
	menu:SetScript("OnClick", Guard(function(self) Map.FloorMenu(self, panel) end))
	menu:Hide()
	map.menu = menu
	-- The edges over the art and the entrance (two above the marks), under the pins and the menu.
	map.edges = A.InsetEdges(map, marks)
	map:Hide()
	lp.map = map
end

function Map.Frame(panel) return panel and panel.loot and panel.loot.map or nil end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function PlacePin(pin, rise)
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", pin:GetParent(), "TOPLEFT", pin.cx, -(pin.cy + (rise or 0)))
end

-- how: "wing" (a floor switch: the new floor fades in, 160 ms), anything else in place.
function Map.Draw(panel, dungeon, list, wing, how)
	local lp = panel.loot
	local map = lp and lp.map
	local data = map and Map.Data(dungeon.key)
	if not data then
		if map then Map.Hide(panel) end
		return
	end
	local floorIndex = Map.FloorFor(dungeon.key, data, wing)
	local floor = data.floors[floorIndex]
	local changed = map.floorKey ~= (dungeon.key .. ":" .. floorIndex)
	map.floorKey = dungeon.key .. ":" .. floorIndex
	map.floorIndex = floorIndex
	map:Show()
	-- The tiles, stitched.
	local used = 0
	for _, place in ipairs(Map.TilePlaces(floor)) do
		used = used + 1
		local tile = map.tiles[used]
		if not tile then
			tile = map.canvas:CreateTexture(nil, "BACKGROUND", nil, 1)
			map.tiles[used] = tile
		end
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", map.canvas, "TOPLEFT", place.x, -place.y)
		tile:SetSize(place.w, place.h)
		tile:SetTexture(place.file)
		tile:SetTexCoord(place.l, place.r, place.t, place.b)
		tile.file = place.file
		tile:Show()
	end
	for i = used + 1, #map.tiles do map.tiles[i]:Hide() end
	map.tileCount = used
	-- A minimap floor's empty tiles: its flat fill colour under the art (no seam where a tile is left out).
	local fit, fitX, fitY, fitW, fitH = Map.Fit(floor)
	local fill = ns.DungeonMapOverlay.Fill(floor)
	if fill and not map.fill then map.fill = map.canvas:CreateTexture(nil, "BACKGROUND", nil, 0) end
	if map.fill then
		map.fill:SetShown(fill ~= nil)
		if fill then
			map.fill:ClearAllPoints()
			map.fill:SetPoint("TOPLEFT", map.canvas, "TOPLEFT", fitX, -fitY)
			map.fill:SetSize(fitW * fit, fitH * fit)
			map.fill:SetColorTexture(fill[1], fill[2], fill[3], 1)
		end
	end
	-- The pins.
	local pins, unplaced = Map.Pins(dungeon.key, data, floorIndex)
	Map.Layout(pins, floor)
	local Runs = ns.DungeonRuns
	local thisRun = Runs and K.RunsOpt("thisRun")
	local chosenEntry = list and ns.DungeonLoot and list[V().chosen[dungeon.key] or 0]
	local chosenNpc = chosenEntry and chosenEntry.kind ~= "drops" and chosenEntry.rec.id or nil
	map.shownPins = {}
	for index, place in ipairs(pins) do
		local pin = map.pins[index] or NewPin(map, panel)
		map.pins[index] = pin
		pin.npc, pin.rec, pin.rare, pin.guess, pin.proxy, pin.undrawn = place.npc, place.rec, place.rare, place.guess, place.proxy, place.undrawn
		pin.cx, pin.cy, pin.dataX, pin.dataY = place.cx, place.cy, place.dataX, place.dataY
		PlacePin(pin)
		local display = place.rec.display
		if pin.display ~= display then
			pin.display = display
			pin.portrait:SetTexture(nil)
			if not (display and SetPortraitTextureFromCreatureDisplayID and pcall(SetPortraitTextureFromCreatureDisplayID, pin.portrait, display)) then
				pin.portrait:SetTexture(A.UNKNOWN_ICON)
			end
		end
		local killedAt = not place.rare and thisRun and Runs.KilledThisRun(place.npc) or nil
		pin.killedAt = killedAt
		pin.portrait:SetDesaturated(killedAt ~= nil)
		pin.portrait:SetAlpha(killedAt and 0.6 or 1)
		pin.disc:SetAlpha(killedAt and 0.6 or 1)
		pin.ring:SetDesaturated(place.rare)
		pin.tick:SetShown(killedAt ~= nil)
		pin.order = place.order
		pin.poi:SetShown(place.order ~= nil)
		pin.number:SetShown(place.order ~= nil)
		pin.number:SetText(place.order and tostring(place.order) or "")
		pin.chosen = chosenNpc == place.npc
		pin.glow:SetShown(pin.chosen)
		pin:SetAlpha(1)
		pin.lift:SetScale(1)
		pin:Show()
		map.shownPins[#map.shownPins + 1] = pin
	end
	for i = #pins + 1, #map.pins do map.pins[i]:Hide() end
	-- The entrance on this floor; its word left under it, or right when a pin is there.
	local entrance
	for _, e in ipairs(type(data.entrances) == "table" and data.entrances or {}) do
		if type(e) == "table" and (e.floor or 1) == floorIndex and type(e.x) == "number" and type(e.y) == "number" then entrance = e break end
	end
	map.entrance:SetShown(entrance ~= nil)
	map.entranceText:SetShown(entrance ~= nil)
	if entrance then
		local k, ox, oy, w, h = Map.Fit(floor)
		local ex = math.max(M.ENTRANCE / 2, math.min(M.W - M.ENTRANCE / 2, ox + entrance.x * w * k))
		local ey = math.max(M.ENTRANCE / 2, math.min(M.H - M.ENTRANCE / 2 - 14, oy + entrance.y * h * k))
		map.entrance:ClearAllPoints()
		map.entrance:SetPoint("CENTER", map.marks, "TOPLEFT", ex, -ey)
		local left = ex > 70
		for _, pin in ipairs(map.shownPins) do
			local dx, dy = pin.cx - ex, pin.cy - ey
			if dx < 0 and dx > -(M.PIN + 60) and dy > -10 and dy < M.PIN then left = false end
		end
		map.entranceText:ClearAllPoints()
		if left then
			map.entranceText:SetPoint("TOPRIGHT", map.entrance, "BOTTOMLEFT", 6, 2)
		else
			map.entranceText:SetPoint("TOPLEFT", map.entrance, "BOTTOMRIGHT", -6, 2)
		end
		map.entranceLeft = left
	end
	-- Caves the art leaves out: their note, centred where they are.
	local undrawn = type(floor.undrawn) == "table" and type(floor.undrawn.x) == "number" and type(floor.undrawn.y) == "number"
		and type(floor.undrawn.text) == "string" and floor.undrawn or nil
	map.undrawn:SetShown(undrawn ~= nil)
	if undrawn then
		local k, ox, oy, w, h = Map.Fit(floor)
		map.undrawn:SetText(undrawn.text)
		map.undrawn:ClearAllPoints()
		map.undrawn:SetPoint("CENTER", map.marks, "TOPLEFT", ox + undrawn.x * w * k, -(oy + undrawn.y * h * k))
	end
	-- Not on the map yet.
	map.note:SetShown(#unplaced > 0)
	map.note.text:SetText(#unplaced > 0 and ("Not on the map yet: " .. table.concat(unplaced, ", ")) or "")
	map.unplaced = unplaced
	-- You are here: the world map's player arrow (28, over the pins, under the floor menu) on a minimap floor of the
	-- instance the player is in, read ten times a second while shown (DungeonMapOverlay.lua Overlay.ShowPlayer).
	if floor.kind == "minimap" and not map.player then
		map.player = ns.DungeonMapOverlay.NewPlayerArrow(map.canvas, M.PLAYER)
		map.player:SetFrameLevel(map.canvas:GetFrameLevel() + 7)
	end
	if map.player then
		ns.DungeonMapOverlay.ShowPlayer(map.player, floor, function(x, y) return fitX + x * fitW * fit, fitY + y * fitH * fit end)
	end
	-- The floor menu: floors without wings.
	local floors = Map.Floors(data)
	-- Shown unless the wing tabs are the floors themselves (a floor named like the wing).
	map.menu:SetShown(#floors > 1 and not NamedFloor(data, wing))
	map.menu.text:SetText(floor.name or ("Floor " .. floorIndex))
	-- As wide as the floor's name (2026-10-07 self-test: "The Shrine of Eldretharr" needed 143 of the fixed 116), at
	-- least MENU_W, at most the room right of the tabs; a longer name is cut, the menu lists it whole.
	local menuW = math.min(M.MENU_MAX, math.max(M.MENU_W, A.TextWidth(map.menu.text) + 34))
	map.menu:SetWidth(menuW)
	map.menu.text:SetWidth(menuW - 34)
	map.menu.text.cutWithTip = true
	map.menu.key = dungeon.key
	-- A floor switch fades the new floor in, in place.
	if changed and how == "wing" and not A.Quiet() then
		map.canvas:SetAlpha(0)
		A.Animate(map.canvas, "floor", 0.16, 0, function(p) map.canvas:SetAlpha(p) end)
	else
		A.Stop(map.canvas, "floor")
		map.canvas:SetAlpha(1)
	end
	return map.shownPins
end

-- The floor menu (UI/ContextMenu.lua): the floors with art; the choice is kept for the session. Under its dropdown in
-- the blizzard look, "Floor" in the title band, as every menu of the dungeon panels (2026-10-12 report).
function Map.FloorMenu(owner, panel)
	local key = owner.key
	local data = Map.Data(key)
	if not data then return end
	ns.DropdownMenu(owner, function(_, root)
		root:CreateTitle("Floor")
		for _, entry in ipairs(Map.Floors(data)) do
			local index = entry.index
			root:CreateRadio(entry.floor.name or ("Floor " .. index), function() return panel.loot.map.floorIndex == index end, function()
				Map.ChooseFloor(panel, key, index)
			end)
		end
	end, { style = "blizzard" })
end

function Map.ChooseFloor(panel, key, index)
	V().floor[key] = index
	local dungeon = Loot().Current()
	if dungeon and dungeon.key == key then ns.DungeonLoot.Redraw(panel, "wing") end
end

function Map.Hide(panel)
	local map = Map.Frame(panel)
	if not map then return end
	map:Hide()
	map.menu:Hide()
end

--------------------------------------------------------------------------------
-- Ways in from outside (the world map companion) and the redraws
--------------------------------------------------------------------------------

-- Dungeon loot on a dungeon, on its Loot (a boss chosen) or its Map. Not in combat (the window cannot grow then).
-- The window is the player's to open (0.80.0, DF.OpenDungeon): closed, the loot step waits for that open. Returns
-- true when it showed now.
local function LootStep(key, view, npc)
	local Loot = ns.DungeonLoot
	if not (Loot and K.LootOn()) then return end -- the quests are up; the loot tab is off
	Loot.OpenOn(_G.LFGParentFrame, key, npc, view)
end

local function OpenOn(key, view, npc)
	if InCombatLockdown() then
		ns.Print("the Looking For Group window opens after combat.")
		return false
	end
	local DF = ns.DungeonFinder
	if not DF then return false end
	for _, d in ipairs(K.G.All()) do
		if d.key == key then return DF.OpenDungeon(key, function() LootStep(key, view, npc) end) and true or false end
	end
	-- A raid: no dungeon of the guide's, only Dungeon loot knows it.
	local raid = ns.DungeonLoot and ns.DungeonLoot.Raid(key)
	if not (raid and K.LootOn()) then return false end
	return DF.WhenOpen(function()
		DF.Show(_G.LFGParentFrame, true)
		LootStep(key, view, npc)
	end, raid.name) and true or false
end

-- A right-click on a dungeon's entrance pin on the world map (Dungeons.lua, 0.99.116, the user's decision 6 of
-- 2026-11-15: "..."): that dungeon in the Looking For Group window on its Map view
-- (its Loot when it has no map; its quests while Dungeon loot is off).
-- In combat DF.OpenDungeon keeps the request until the fight ends (OpenAfterCombat), as a plain right-click did.
if ns.DungeonFinder then
	ns.DungeonFinder.OpenMap = function(key)
		local DF = ns.DungeonFinder
		for _, d in ipairs(K.G.All()) do
			if d.key == key then return DF.OpenDungeon(key, function() LootStep(key, "map") end) and true or false end
		end
		return false
	end
end

if ns.DungeonMapOverlay and ns.DungeonMapOverlay.SetHandlers then
	ns.DungeonMapOverlay.SetHandlers({
		openLoot = function(key, npc) return OpenOn(key, "loot", npc) end,
		openMap = function(key) return OpenOn(key, "map") end,
	})
end

-- A run, a kill, a drop: Dungeon loot and the banner redraw in place (DungeonLoot.lua's OnRunsChange).
if ns.DungeonRuns and ns.DungeonRuns.OnChange then
	ns.DungeonRuns.OnChange(Guard(function(what)
		if ns.DungeonLoot and ns.DungeonLoot.OnRunsChange then ns.DungeonLoot.OnRunsChange(what) end
	end))
end

-- The share queue or the party changed: the quests' strip and party cells redraw in place, once per 0.1 s at most.
local sharePending = false
local function ShareRedraw()
	sharePending = false
	local panel = K.OpenPanel()
	if panel and panel:IsVisible() and K.S.mode == "quests" and not K.S.special then K.Render(panel.finder) end
end
if ns.DungeonShare and ns.DungeonShare.OnChange then
	ns.DungeonShare.OnChange(function()
		if sharePending then return end
		-- The finder closed: nothing to redraw, no timer (QUEST_LOG_UPDATE fires this all the time). It draws whole on open.
		local panel = K.OpenPanel()
		if not (panel and panel:IsVisible()) then return end
		sharePending = true
		C_Timer.After(0.1, Guard(ShareRedraw))
	end)
end
