-- The Path view of the Dungeon quests panel (v3, docs/mockups/lfg-dungeon-v3.html, "Path - a journey in three
-- chapters"): the stops top to bottom in "Before you go in", "Inside <dungeon>" and "After the run" (0.64's five
-- near-identical yellows and their legend are gone). Each stop's state is a shape you know from the map, on the quest
-- map's own round marker at its native 2x size: gold ! to pick up, gold ? to hand in, the flight wing for travel, a
-- tick when done, the dungeon portal for the entrance; the next stop is the super-tracked marker with its glow. The
-- line is solid (green between done stops, gold ahead) and dashed after the run. The list shows that it scrolls:
-- Blizzard's small scroll bar and a dark fade at the edge that has more. Right: the chosen stop's map, its place and
-- what to do there.
-- Motion (spec): a stop clicked: the yellow bar slides (140 ms); the detail cross-fades (90 / 160); on the same map the
-- map pans (240 ms), else it cross-fades (200 ms); the pin drops 6 units (160 ms).

local _, ns = ...

local K = ns.DungeonFinderKit
local A, L, S, G, Guard = K.A, K.L, K.S, K.G, K.Guard
local Font = A.Font

local Path = {}
ns.DungeonFinderPath = Path

-- In the right inset's units (the spec's Path table).
local P = {
	LIST_X = 4, LIST_Y = 80, LIST_W = 292, LIST_H = 382,
	ROW = 42, CHAPTER = 26, NODE_X = 26, TEXT_X = 50, ROW_W = 278,
	MAP_X = 316, MAP_Y = 80, MAP_W = 264, MAP_H = 196,
	DETAIL_Y = 282,
}
Path.P = P

--------------------------------------------------------------------------------
-- The map snippet: the zone's own map art (C_Map.GetMapArtLayerTextures tiles, as the world map draws them) and its
-- exploration overlays on a small clipped canvas, centred on the place, with the super-tracked pin. Exported as
-- Path.NewMapSnippet / Path.DrawMap / Path.SetPin for the Sleeping Bag card (Modules/Guide/SleepingBag.lua).
--------------------------------------------------------------------------------

-- The pin, two looks. The Path view's (pinKind nil): the chosen stop's own mark as its list row draws it - the yellow
-- ! or ?, the flight wing, the tick on the quest map's dark disc 22, the entrance the Dungeon portal alone - its foot on
-- the spot (the super-tracked yellow disc with a dark-ink ! read as a black mark, 2026-10-11). The Sleeping Bag card's (docs/mockups/sleeping-bag-v2.html Spec "Step card", readable on any map):
-- a soft shadow (SoftDisc black 0.6, 30, +1 / +4) under the outer glow (50, ADD 0.7) and the gold super-tracked marker 22
-- with the step's number in GameFontBlackSmall (pinKind "number", the digit in snip.pinDigit) - or the quest map's own
-- yellow ! 30 as it is, no marker (pinKind "quest") - its centre 10 above the spot, and a 4-unit gold dot with a 1-unit
-- black edge on the spot itself, so a map label there stays readable. Gold art at vertex colour 1, 1, 1: never a dark
-- mark on a dark disc. Path.SetPin(snip, kind, text) picks the look for the next DrawMap.
local PIN_LIFT = 10
local function NewMapSnippet(parent, width, height)
	local snip = CreateFrame("Button", nil, parent)
	snip:SetSize(width, height)
	local clip = CreateFrame("Frame", nil, snip)
	clip:SetPoint("TOPLEFT", 3, -3)
	clip:SetPoint("BOTTOMRIGHT", -3, 3)
	clip:SetSize(width - 6, height - 6)
	clip:SetClipsChildren(true)
	snip.clip = clip
	A.Solid(clip, "BACKGROUND", 0, 0, 0, 1):SetAllPoints()
	local level = clip:GetFrameLevel()
	-- Two canvases: the old map cross-fades out while the new one comes in (another zone).
	snip.canvases = {}
	for i = 1, 2 do
		local canvas = CreateFrame("Frame", nil, clip)
		canvas:SetSize(1, 1)
		canvas:SetFrameLevel(level + 1)
		canvas.tiles, canvas.overlays = {}, {}
		canvas:SetAlpha(0)
		snip.canvases[i] = canvas
	end
	snip.canvasAt = 1
	snip.canvas = snip.canvases[1]
	snip.tiles = snip.canvas.tiles
	snip.pinFrame = CreateFrame("Frame", nil, clip)
	snip.pinFrame:SetSize(20, 20)
	snip.pinFrame:SetFrameLevel(level + 3)
	snip.pinShadow = snip.pinFrame:CreateTexture(nil, "BACKGROUND")
	A.Set(snip.pinShadow, "softDisc")
	snip.pinShadow:SetVertexColor(0, 0, 0, 0.6)
	snip.pinShadow:SetSize(30, 30)
	snip.pinShadow:SetPoint("CENTER", 1, -4)
	snip.pinShadow:Hide()
	snip.pinGlow = A.Texture(snip.pinFrame, "BORDER", "poiGlow")
	snip.pinGlow:SetBlendMode("ADD")
	snip.pinGlow:SetAlpha(0.7)
	snip.pinGlow:SetSize(50, 50)
	snip.pinGlow:SetPoint("CENTER")
	snip.pinGlow:Hide()
	snip.pin = A.Texture(snip.pinFrame, "ARTWORK", "poi")
	snip.pin:SetAllPoints()
	snip.pinMark = A.Texture(snip.pinFrame, "OVERLAY", "questNormal")
	snip.pinMark:SetPoint("CENTER", 0, 0)
	snip.pinDigit = Font(snip.pinFrame, "OVERLAY", "GameFontBlackSmall")
	snip.pinDigit:SetPoint("CENTER", 0.5, 0)
	snip.pinDigit:SetJustifyH("CENTER")
	snip.pinDigit:Hide()
	-- The spot under a lifted pin: above the pin's shadow.
	snip.spotFrame = CreateFrame("Frame", nil, clip)
	snip.spotFrame:SetSize(6, 6)
	snip.spotFrame:SetFrameLevel(level + 4)
	snip.spotEdge = snip.spotFrame:CreateTexture(nil, "ARTWORK")
	snip.spotEdge:SetTexture(A.MASK)
	snip.spotEdge:SetVertexColor(0, 0, 0, 0.85)
	snip.spotEdge:SetAllPoints()
	snip.spot = snip.spotFrame:CreateTexture(nil, "OVERLAY")
	snip.spot:SetTexture(A.MASK)
	snip.spot:SetVertexColor(A.GOLD[1], A.GOLD[2], A.GOLD[3], 1)
	snip.spot:SetSize(4, 4)
	snip.spot:SetPoint("CENTER")
	snip.spotFrame:Hide()
	local edges = A.InsetEdges(snip)
	if edges then edges:SetFrameLevel(level + 5) end
	-- The note on a frame of its own over the clip: on the snippet itself it lay under the clip's black fill.
	local noteFrame = CreateFrame("Frame", nil, snip)
	noteFrame:SetAllPoints()
	noteFrame:SetFrameLevel(level + 6)
	snip.none = Font(noteFrame, "OVERLAY", "GameFontDisableSmall", 11)
	snip.none:SetPoint("CENTER")
	snip.none:SetText("No map for this spot")
	snip:RegisterForClicks("LeftButtonUp")
	snip:SetScript("OnClick", Guard(function(self)
		if self.place then
			ns.Nav.Lead(self.place, "dungeons") -- with the arrow off, a chat line says how to turn it on
			G.WatchCaves()
		end
	end))
	snip:SetScript("OnEnter", function(self)
		if not self.place then return end
		ns.Tip:Show(self, "ANCHOR_RIGHT", { title = self.place.title or "",
			lines = { self.place.where and { text = self.place.where, color = "line" } or nil }, hints = { "Click: guide me" } })
	end)
	snip:SetScript("OnLeave", A.HideTip)
	Path.SetPin(snip, nil, "questNormal")
	return snip
end
Path.NewMapSnippet = NewMapSnippet

-- A stop's mark at the size its list row draws it (on the 26 marker), times scale; the ? keeps its atlas's shape
-- (square it read as a dark blot, 2026-10-08).
local MARK_SIZE = { questNormal = { 20, 20 }, taxi = { 18, 18 }, check = { 18, 15 }, dungeon = { 36, 36 } }
local function SizeMark(texture, piece, scale)
	scale = scale or 1
	if piece == "questTurnin" then
		local w, h = texture.atlasW, texture.atlasH
		local high = 18 * scale
		texture:SetSize((w and h and h > 0) and math.floor(high * w / h + 0.5) or math.floor(high + 0.5), math.floor(high + 0.5))
		return
	end
	local size = MARK_SIZE[piece] or MARK_SIZE.questNormal
	texture:SetSize(math.floor(size[1] * scale + 0.5), math.floor(size[2] * scale + 0.5))
end

-- The pin's look for the next DrawMap: kind nil (the Path view's; text: the stop's mark piece - questNormal,
-- questTurnin, taxi, check or dungeon), "number" (text: the step's number) or "quest".
function Path.SetPin(snip, kind, text)
	snip.pinKind, snip.pinText = kind, text
	local lifted = kind == "number" or kind == "quest"
	snip.pinShadow:SetShown(lifted)
	snip.pinGlow:SetShown(lifted)
	snip.pinDigit:SetShown(kind == "number")
	snip.pinDigit:SetText(kind == "number" and tostring(text or "") or "")
	if kind == "quest" then
		snip.pinFrame:SetSize(30, 30)
		snip.pin:Hide()
		A.Set(snip.pinMark, "questNormal") -- as it is: its own black outline, never tinted
		snip.pinMark:SetSize(30, 30)
		snip.pinMark:Show()
	elseif kind == "number" then
		snip.pinFrame:SetSize(22, 22)
		A.Set(snip.pin, "poiSuper")
		snip.pin:Show()
		snip.pinMark:Hide()
	else
		-- Gold art at vertex colour 1, 1, 1 (A.Set resets it) on the dark disc: never a tinted mark.
		local piece = MARK_SIZE[text] and text or (text == "questTurnin" and text) or "questNormal"
		local scale = 22 / 26
		if piece == "dungeon" then
			snip.pinFrame:SetSize(28, 28)
			snip.pin:Hide()
		else
			snip.pinFrame:SetSize(22, 22)
			A.Set(snip.pin, "poi")
			snip.pin:Show()
		end
		A.Set(snip.pinMark, piece)
		SizeMark(snip.pinMark, piece, piece == "dungeon" and 28 / 36 or scale)
		snip.pinMark:Show()
	end
end

-- The zone's exploration overlays on a canvas (ns.Data.MapOverlays, laid out as Modules/Guide/MapReveal.lua lays them
-- on the world map: map-art pixels from the top left, tiles of the layer's tile size, the last column / row cut from a
-- power-of-two file), so towns and roads show on the snippet as on an explored map. Textures are kept per canvas.
local function FileSize(pixels)
	local size = 16
	while size < pixels do size = size * 2 end
	return size
end
local function DrawOverlays(canvas, mapID, scale, tileW, tileH)
	local used = 0
	local list = ns.Data and ns.Data.MapOverlays and ns.Data.MapOverlays[mapID]
	for _, o in ipairs(list or {}) do
		local width, height, offsetX, offsetY = o[1], o[2], o[3], o[4]
		local wide, tall = math.ceil(width / tileW), math.ceil(height / tileH)
		for row = 1, tall do
			local pixelH, fileH = tileH, tileH
			if row == tall then
				pixelH = height % tileH
				if pixelH == 0 then pixelH = tileH end
				fileH = FileSize(pixelH)
			end
			for col = 1, wide do
				local file = o[4 + (row - 1) * wide + col]
				if file then
					local pixelW, fileW = tileW, tileW
					if col == wide then
						pixelW = width % tileW
						if pixelW == 0 then pixelW = tileW end
						fileW = FileSize(pixelW)
					end
					used = used + 1
					local texture = canvas.overlays[used]
					if not texture then
						texture = canvas:CreateTexture(nil, "BACKGROUND", nil, 2)
						canvas.overlays[used] = texture
					end
					texture:SetTexture(file)
					texture:SetTexCoord(0, pixelW / fileW, 0, pixelH / fileH)
					texture:SetSize(pixelW * scale, pixelH * scale)
					texture:ClearAllPoints()
					texture:SetPoint("TOPLEFT", (offsetX + tileW * (col - 1)) * scale, -(offsetY + tileH * (row - 1)) * scale)
					texture:Show()
				end
			end
		end
	end
	for i = used + 1, #canvas.overlays do canvas.overlays[i]:Hide() end
	canvas.overlaysShown = used
end
-- (also the Farming side panel's whole-zone map: Modules/Farming/Panel.lua; canvas.overlays = {} before the first call)
Path.DrawOverlays = DrawOverlays

-- A map's first art layer and its tile files, when the client has art for it.
local function MapArt(mapID)
	local layers = mapID and C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(mapID)
	local layer = type(layers) == "table" and layers[1]
	local files = layer and C_Map.GetMapArtLayerTextures and C_Map.GetMapArtLayerTextures(mapID, 1)
	if layer and type(files) == "table" and #files > 0 and type(layer.layerWidth) == "number" and type(layer.layerHeight) == "number" then
		return layer, files
	end
end

-- The map the snippet draws for a place: its zone, or, when that has no art or the place cannot be put on it (a
-- subzone, a cave map), the maps above it up to the continent. mapID, x, y, layer, files, the zone's name; nothing
-- when no map with art holds the place.
function Path.MapFor(place)
	local Nav = ns.Nav
	if not (place and Nav.PlaceZone) then return end
	local mapID, x, y, zone = Nav.PlaceZone(place)
	local world = place
	if not place.wx and Nav.PlaceWorldPosition and place.mapID then
		local c, wx, wy = Nav.PlaceWorldPosition(place)
		if c then world = { c = c, wx = wx, wy = wy } end
	end
	for _ = 1, 4 do
		if not mapID then return nil, nil, nil, nil, nil, zone end
		local layer, files = MapArt(mapID)
		if layer and x and y then return mapID, x, y, layer, files, zone end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
		local parent = info and info.parentMapID
		local parentInfo = parent and parent ~= 0 and C_Map.GetMapInfo(parent)
		-- up to the continent, never the world map (Enum.UIMapType: 0 cosmic, 1 world, 2 continent)
		if not (parentInfo and (parentInfo.mapType == nil or parentInfo.mapType >= 2)) then break end
		mapID = parent
		x, y = Nav.PlaceOnMap(world, parent)
	end
	return nil, nil, nil, nil, nil, zone
end

-- Draws the place's zone around it; returns the zone's name and the coordinates text (nil when it has no map).
-- animate: the same map pans (240 ms), another cross-fades (200 ms); the pin drops 6 units (160 ms).
local function DrawMap(snip, place, animate)
	snip.place = place
	local mapID, x, y, layer, files, zone = Path.MapFor(place)
	snip.drawn = true
	if not layer then
		for _, canvas in ipairs(snip.canvases) do canvas:SetAlpha(0) end
		snip.none:Show()
		snip.pinFrame:Hide()
		snip.spotFrame:Hide()
		snip.mapID, snip.tilesShown = nil, 0
		return zone, nil
	end
	snip.none:Hide()
	local width, height = snip.clip:GetSize()
	local same = snip.mapID == mapID
	local old = snip.canvases[snip.canvasAt]
	local canvas = old
	if not same then
		snip.canvasAt = 3 - snip.canvasAt
		canvas = snip.canvases[snip.canvasAt]
	end
	local scale = width / (layer.layerWidth * 0.45) -- the snippet shows about half the zone's width
	local tileW, tileH = (layer.tileWidth or 256) * scale, (layer.tileHeight or 256) * scale
	local cols = math.max(1, math.ceil(layer.layerWidth / (layer.tileWidth or 256)))
	local canvasW, canvasH = layer.layerWidth * scale, layer.layerHeight * scale
	canvas:SetSize(canvasW, canvasH)
	if not same or not canvas.mapID then
		for _, tile in ipairs(canvas.tiles) do tile:Hide() end
		for i, file in ipairs(files) do
			local tile = canvas.tiles[i]
			if not tile then
				tile = canvas:CreateTexture(nil, "BACKGROUND", nil, 1)
				canvas.tiles[i] = tile
			end
			tile:SetTexture(file)
			tile:SetSize(tileW, tileH)
			tile:ClearAllPoints()
			tile:SetPoint("TOPLEFT", ((i - 1) % cols) * tileW, -math.floor((i - 1) / cols) * tileH)
			tile:Show()
		end
		DrawOverlays(canvas, mapID, scale, layer.tileWidth or 256, layer.tileHeight or 256)
	end
	canvas.mapID = mapID
	snip.canvas, snip.tiles, snip.tilesShown = canvas, canvas.tiles, #files
	local ox = math.max(width - canvasW, math.min(0, width / 2 - x * canvasW))
	local oy = math.max(height - canvasH, math.min(0, height / 2 - y * canvasH))
	local fromX, fromY = canvas.ox or ox, canvas.oy or oy
	canvas.ox, canvas.oy = ox, oy
	local px, py = ox + x * canvasW, oy + y * canvasH
	local lifted = snip.pinKind == "number" or snip.pinKind == "quest"
	snip.pinFrame:Show()
	snip.spotFrame:SetShown(lifted)
	snip.mapID = mapID
	local pan = animate and same
	local fade = animate and not same
	local oldAlpha = old:GetAlpha()
	A.Timeline(snip, "map", animate and 0.24 or 0, function(seconds, last)
		if last then seconds = 1 end
		local move = pan and A.EaseOut(A.Part(seconds, 0, 0.24)) or 1
		canvas:ClearAllPoints()
		canvas:SetPoint("TOPLEFT", A.Lerp(fromX, ox, move), -A.Lerp(fromY, oy, move))
		if fade then
			local p = A.EaseOut(A.Part(seconds, 0, 0.2))
			canvas:SetAlpha(p)
			old:SetAlpha(oldAlpha * (1 - p))
		else
			canvas:SetAlpha(1)
			if old ~= canvas then old:SetAlpha(0) end
		end
		local drop = animate and A.EaseOut(A.Part(seconds, pan and 0.08 or 0.04, 0.16)) or 1
		snip.pinFrame:SetAlpha(drop)
		snip.pinFrame:ClearAllPoints()
		local cx, cy = px + A.Lerp(fromX, ox, move) - ox, py + A.Lerp(fromY, oy, move) - oy
		if lifted then
			snip.pinFrame:SetPoint("CENTER", snip.clip, "TOPLEFT", cx, -cy + PIN_LIFT + 6 * (1 - drop))
			snip.spotFrame:ClearAllPoints()
			snip.spotFrame:SetPoint("CENTER", snip.clip, "TOPLEFT", cx, -cy)
		else
			snip.pinFrame:SetPoint("BOTTOM", snip.clip, "TOPLEFT", cx, -cy + 6 * (1 - drop) + 2)
		end
	end)
	return zone, ("%.1f, %.1f"):format(x * 100, y * 100)
end
Path.DrawMap = DrawMap

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function StopEnter(row)
	if row.hover then A.HoverFade(row, row.hover, true, row.hoverMax) end
	local data = row.data
	if not data then return end
	-- SpookieUI's light tip (UI/Tip.lua): the stop, its place, what to do there; the click at the foot.
	local lines = {}
	if data.sub then lines[#lines + 1] = { text = data.sub, color = "line" } end
	if data.task and data.task ~= "" and not data.marks then lines[#lines + 1] = data.task end
	for _, mark in ipairs(data.marks or {}) do
		lines[#lines + 1] = (mark.kind == "hand" and "Hand in " or mark.kind == "do" and "Do " or "Pick up ") .. (mark.title or "?")
	end
	ns.Tip:Show(row, "ANCHOR_RIGHT", { title = data.title or "", lines = lines,
		hints = { data.place and "Click: guide me, and this stop on the map" or nil } })
end

local function StopLeave(row)
	if row.hover then A.HoverFade(row, row.hover, false) end
	A.HideTip(row)
end

-- A stop: 42 high, the quest map's round marker at x 26 with its mark, the place and the task.
local function NewStop(panel)
	local child = panel.journeyChild
	local row = CreateFrame("Button", nil, child)
	row:SetSize(P.ROW_W, P.ROW)
	row:RegisterForClicks("LeftButtonUp")
	row.hover = A.Texture(row, "BACKGROUND", "barBlue")
	row.hover:SetBlendMode("ADD")
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.hoverMax = 0.35
	row.glow = A.Texture(row, "BORDER", "poiGlow")
	row.glow:SetBlendMode("ADD")
	row.glow:SetSize(64, 64)
	row.glow:SetPoint("CENTER", row, "TOPLEFT", P.NODE_X, -P.ROW / 2)
	row.glow:SetAlpha(0.85)
	row.node = row:CreateTexture(nil, "ARTWORK")
	row.node:SetSize(26, 26)
	row.node:SetPoint("CENTER", row, "TOPLEFT", P.NODE_X, -P.ROW / 2)
	row.mark = row:CreateTexture(nil, "OVERLAY")
	row.mark:SetPoint("CENTER", row, "TOPLEFT", P.NODE_X, -P.ROW / 2)
	row.place = Font(row, "ARTWORK", "GameFontHighlight", 13)
	row.place:SetPoint("TOPLEFT", P.TEXT_X, -6)
	row.place:SetWidth(P.ROW_W - P.TEXT_X - 6)
	row.task = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.task:SetPoint("TOPLEFT", P.TEXT_X, -24)
	row.task:SetWidth(P.ROW_W - P.TEXT_X - 6)
	row:SetScript("OnEnter", Guard(StopEnter))
	row:SetScript("OnLeave", Guard(StopLeave))
	row:SetScript("OnClick", Guard(function(self) Path.ChooseStop(panel, self.index) end))
	return row
end

local function NewChapter(panel)
	local chapter = CreateFrame("Frame", nil, panel.journeyChild)
	chapter:SetSize(P.ROW_W, P.CHAPTER)
	chapter.text = Font(chapter, "ARTWORK", "GameFontNormal", 12)
	chapter.text:SetPoint("TOPLEFT", 8, -8)
	chapter.rule = A.Rule(chapter, "ARTWORK", 7)
	chapter.rule:SetAlpha(0.7)
	return chapter
end

function Path.Build(panel)
	local view = CreateFrame("Frame", nil, panel.body)
	view:SetAllPoints(panel.body)
	view:SetSize(L.RIGHT_W, L.RIGHT_H)
	view:Hide()
	panel.pathView = view
	panel.journey, panel.journeyChild = K.Scroll(view, P.LIST_X, P.LIST_Y, P.LIST_W, P.LIST_H, 14, 26)
	local child = panel.journeyChild
	-- The lines under the stops, on their own layer (they come in with the stops).
	child.lineLayer = CreateFrame("Frame", nil, child)
	child.lineLayer:SetPoint("TOPLEFT", 0, 0)
	child.lineLayer:SetSize(P.LIST_W, 1)
	child.lines, child.stops, child.chapters = {}, {}, {}
	-- The chosen stop's yellow bar (Blizzard's highlight bar, added), sliding between stops.
	panel.stopSel = child:CreateTexture(nil, "BACKGROUND")
	A.Set(panel.stopSel, "barYellow")
	panel.stopSel:SetBlendMode("ADD")
	panel.stopSel:SetAlpha(0.5)
	panel.stopSel:Hide()
	-- Right: the map and the chosen stop's detail.
	local right = CreateFrame("Frame", nil, view)
	right:SetAllPoints(view)
	right:SetSize(L.RIGHT_W, L.RIGHT_H)
	panel.pathRight = right
	panel.pathMap = NewMapSnippet(right, P.MAP_W, P.MAP_H)
	panel.pathMap:SetPoint("TOPLEFT", P.MAP_X, -P.MAP_Y)
	local detail = CreateFrame("Frame", nil, right)
	detail:SetPoint("TOPLEFT", P.MAP_X, -P.DETAIL_Y)
	detail:SetSize(P.MAP_W, 180)
	panel.stopDetail = detail
	panel.pathMapName = Font(detail, "ARTWORK", "GameFontNormal", 15)
	panel.pathMapName:SetPoint("TOPLEFT", 2, -4)
	panel.pathMapName:SetWidth(P.MAP_W - 72)
	panel.pathMapXY = Font(detail, "ARTWORK", "GameFontDisableSmall", 11)
	panel.pathMapXY:SetPoint("TOPLEFT", P.MAP_W - 70, -7)
	panel.pathMapXY:SetWidth(68)
	panel.pathMapXY:SetJustifyH("RIGHT")
	local rule = A.Rule(detail, "ARTWORK", 7)
	rule:SetPoint("TOPLEFT", 0, -24)
	rule:SetWidth(P.MAP_W)
	panel.todo = {}
	for i = 1, 4 do
		local line = {}
		line.mark = detail:CreateTexture(nil, "ARTWORK")
		line.verb = Font(detail, "ARTWORK", "GameFontNormal", 12)
		line.verb:SetPoint("TOPLEFT", 22, -(36 + (i - 1) * 22))
		line.verb:SetWidth(60)
		line.object = Font(detail, "ARTWORK", "GameFontHighlight", 12)
		line.object:SetPoint("TOPLEFT", 82, -(36 + (i - 1) * 22))
		line.object:SetWidth(P.MAP_W - 84)
		panel.todo[i] = line
	end
	panel.pathHint = Font(detail, "ARTWORK", "GameFontDisableSmall", 11)
	panel.pathHint:SetPoint("TOPLEFT", 2, -126)
	panel.pathHint:SetWidth(P.MAP_W)
	panel.pathHint:SetWordWrap(true)
	if panel.pathHint.SetMaxLines then panel.pathHint:SetMaxLines(2) end
	panel.pathNone = Font(right, "ARTWORK", "GameFontDisable")
	panel.pathNone:SetPoint("TOPLEFT", P.LIST_X + 10, -(P.LIST_Y + 12))
	panel.pathNone:SetWidth(P.LIST_W - 20)
	panel.pathNone:SetWordWrap(true)
	panel.pathNone:Hide()
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- The rows of the journey: chapters and stops, each { chapter = text } or a stop record with its task.
local function Journey(panel, dungeon, stops, sorted)
	local rows = {}
	local before, entrance = {}, nil
	for _, stop in ipairs(stops) do
		if stop.kind == "entrance" then entrance = stop else before[#before + 1] = stop end
	end
	local function Task(stop)
		if stop.kind == "travel" then return "On the way", nil end
		local first = stop.marks and stop.marks[1]
		if not first then return "", nil end
		local verb = stop.state == "done" and (first.kind == "hand" and "Handed in " or "Picked up ") or (first.kind == "hand" and "Hand in " or "Pick up ")
		local more = #stop.marks > 1 and ("  +" .. (#stop.marks - 1)) or ""
		-- After the task: the NPC, or where the stop is when the NPC names it (StopName).
		local npc = stop.who and stop.who.name
		return verb .. (first.title or "?") .. more, (npc == stop.title) and stop.where or npc
	end
	if #before > 0 then
		rows[#rows + 1] = { chapter = "Before you go in" }
		for _, stop in ipairs(before) do
			stop.task, stop.sub = Task(stop)
			rows[#rows + 1] = stop
		end
	end
	if entrance then
		rows[#rows + 1] = { chapter = "Inside " .. dungeon.name }
		local inside, bags = #sorted.groups.inside, #sorted.groups.bags
		local parts = {}
		if inside > 0 then parts[#parts + 1] = inside .. " to pick up" end
		if bags > 0 then parts[#parts + 1] = bags .. " to finish inside" end
		entrance.task = #parts > 0 and table.concat(parts, ", ") or "The entrance"
		entrance.sub = nil
		rows[#rows + 1] = entrance
	end
	-- After the run: who takes the quests back, outside (at most four).
	local tail, seen = {}, {}
	for _, kind in ipairs({ "bags", "before", "inside" }) do
		for _, entry in ipairs(sorted.groups[kind]) do
			local quest = ns.Data.Quests[entry.key]
			local finish = quest and quest.finish
			-- Hand-ins planned before the run (a finished quest, a delivery) are stops of the path, not its tail.
			local handedBefore = kind == "before" and entry.state == "active"
			if finish and not handedBefore and not finish.inside and finish.name and not seen[finish.name] and #tail < 4 then
				seen[finish.name] = true
				local zone = K.ZoneOf(finish)
				tail[#tail + 1] = { kind = "after", state = "later", title = finish.name, task = "Hand in " .. G.Title(entry.key), sub = zone,
					place = G.PlaceOf(finish, G.Title(entry.key)), marks = { { kind = "hand", title = G.Title(entry.key), key = entry.key } }, who = finish }
			end
		end
	end
	panel.afterRun = tail
	if #tail > 0 then
		rows[#rows + 1] = { chapter = "After the run" }
		for _, stop in ipairs(tail) do rows[#rows + 1] = stop end
	end
	return rows
end

-- A stop's marker: the quest map's round marker (2x) with its yellow mark; the next one with its glow; the entrance the
-- Dungeon portal.
local function SetMarker(row, stop)
	local next, done = stop.state == "next", stop.state == "done"
	row.glow:SetShown(next and stop.kind ~= "entrance")
	row.mark:SetVertexColor(1, 1, 1, 1)
	row.mark:SetDesaturated(false)
	if stop.kind == "entrance" then
		row.node:Hide()
		A.Set(row.mark, "dungeon")
		row.mark:SetSize(36, 36)
		row.markKind = "entrance"
		return
	end
	row.node:Show()
	-- Every marker on the dark disc with its mark in yellow; the next stop is shown by its glow alone (user, 2026-10-10:
	-- the super-tracked yellow disc with a dark ink ! read as a black icon, twice reported).
	A.Set(row.node, "poi")
	row.node:SetAlpha(stop.kind == "after" and 0.8 or 1)
	if done then
		A.Set(row.mark, "check")
		row.mark:SetSize(18, 15)
		row.markKind = "done"
	elseif stop.kind == "travel" then
		A.Set(row.mark, "taxi")
		row.mark:SetSize(18, 18)
		row.markKind = "travel"
	elseif stop.mark == "hand" or stop.kind == "after" then
		A.Set(row.mark, "questTurnin")
		-- 18 high in its atlas's shape (14 square read as a dark blot on the marker, 2026-10-08)
		local w, h = row.mark.atlasW, row.mark.atlasH
		row.mark:SetSize((w and h and h > 0) and math.floor(18 * w / h + 0.5) or 18, 18)
		row.markKind = "hand"
	else
		A.Set(row.mark, "questNormal")
		row.mark:SetSize(20, 20)
		row.markKind = "pick"
	end
end

-- The map pin wears the chosen stop's mark (SetMarker's row.markKind -> the art piece).
local PIN_PIECE = { entrance = "dungeon", done = "check", travel = "taxi", hand = "questTurnin", pick = "questNormal" }

-- The chosen stop: its bar, its map and what to do there (default: the next one, or the first place after it).
local function DrawChosen(panel, animate)
	local rows = panel.journeyRows or {}
	local index = S.stop
	if not (index and rows[index] and rows[index].place) then
		index = nil
		local from
		for i, data in ipairs(rows) do if data.state == "next" then from = from or i end end
		for i = from or 1, #rows do if not index and rows[i].place and not rows[i].chapter then index = i end end
		for i, data in ipairs(rows) do if not index and data.place and not data.chapter then index = i end end
	end
	panel.chosenStop = index
	local row = index and panel.pathNodes[index]
	if not row then
		panel.stopSel:Hide()
		DrawMap(panel.pathMap, nil)
		panel.pathMapName:SetText("")
		panel.pathMapXY:SetText("")
		for _, line in ipairs(panel.todo) do line.mark:Hide() line.verb:SetText("") line.object:SetText("") end
		panel.pathHint:SetText("")
		return
	end
	local fromY = panel.stopSelY
	panel.stopSelY = row.y
	panel.stopSel:SetSize(P.ROW_W, P.ROW)
	panel.stopSel:Show()
	A.Animate(panel.stopSel, "slide", (animate and fromY and fromY ~= row.y) and 0.14 or 0, 0, function(p)
		panel.stopSel:ClearAllPoints()
		panel.stopSel:SetPoint("TOPLEFT", 0, -A.Lerp(fromY or row.y, row.y, p))
	end)
	local data = rows[index]
	local key = (data.step and data.step.id) or (data.title or "") .. tostring(index)
	local changed = panel.mapFor ~= key
	panel.mapFor = key
	-- The detail: old out (90 ms), new in (160 ms) when another stop was chosen.
	local detail = panel.stopDetail
	local function Fill()
		Path.SetPin(panel.pathMap, nil, PIN_PIECE[row.markKind])
		-- A stop by the entrance: the entrance zone's map with the NPC's pin (data.mapPlace); a click still guides to it.
		local zone, xy = DrawMap(panel.pathMap, data.mapPlace or data.place, animate and changed)
		panel.pathMap.place = data.place
		panel.pathMapName:SetText(data.title or zone or "")
		panel.pathMapXY:SetText(xy or "")
		local todo = {}
		for _, mark in ipairs(data.marks or {}) do
			todo[#todo + 1] = { mark.kind == "hand" and "questTurnin" or "questNormal", data.state == "done" and "Done" or (mark.kind == "hand" and "Hand in" or mark.kind == "do" and "Do" or "Pick up"), mark.title or "?" }
		end
		if data.kind == "entrance" then
			for _, text in ipairs(panel.plan and panel.plan.inside or {}) do todo[#todo + 1] = { "dungeon", "Inside", text } end
		end
		if data.kind == "travel" then todo[#todo + 1] = { "taxi", "Take", data.title or "?" } end
		-- What comes next, when it is a ride.
		local after = rows[index + 1]
		if after and after.kind == "travel" and #todo < 4 then todo[#todo + 1] = { "taxi", "Then", after.title or "?" } end
		for i, line in ipairs(panel.todo) do
			local entry = todo[i]
			if entry then
				A.Set(line.mark, entry[1])
				line.mark:ClearAllPoints()
				if entry[1] == "questNormal" then
					line.mark:SetSize(24, 24)
					line.mark:SetPoint("TOPLEFT", -4, -(30 + (i - 1) * 22))
				else
					if entry[1] == "questTurnin" then SizeMark(line.mark, "questTurnin", 14 / 18) else line.mark:SetSize(14, 14) end
					line.mark:SetPoint("TOPLEFT", 2, -(35 + (i - 1) * 22))
				end
				line.mark:Show()
				line.verb:SetText(entry[2])
				line.object:SetText(entry[3])
			else
				line.mark:Hide()
				line.verb:SetText("")
				line.object:SetText("")
			end
		end
		panel.pathTodo = #todo
		-- Under the map only what the name and the coordinates above do not say (report 2026-10-11 044817: "The Barrens
		-- 42.3, 89.9" there repeated them): where an NPC-named stop is ("Outside Razorfen Downs, ..."), the dungeon's
		-- own hint at its entrance.
		local hint = data.kind == "entrance" and panel.dungeonHint or data.where
		panel.pathHint:SetText(hint or "")
	end
	if not (animate and changed) then
		Fill()
		detail:SetAlpha(1)
		return
	end
	local filled = false
	A.Timeline(detail, "swap", 0.25, function(seconds, last)
		if last then seconds = 1 end
		if (seconds >= 0.09 or last) and not filled then
			filled = true
			Fill()
		end
		detail:SetAlpha(filled and A.EaseOut(A.Part(seconds, 0.09, 0.16)) or (1 - A.EaseIn(A.Part(seconds, 0, 0.09))))
	end)
end

-- The journey drawn: chapters, stops, the lines between the stops of a chapter.
function Path.Draw(panel, dungeon, stops, sorted, again)
	local child = panel.journeyChild
	local rows = Journey(panel, dungeon, stops, sorted)
	panel.journeyRows = rows
	panel.dungeonHint = dungeon.hint
	panel.pathNodes = {}
	local y, stopUsed, chapterUsed, lineUsed = 4, 0, 0, 0
	local prevCentre, prevStop = nil, nil
	local order = { child.lineLayer }
	child.lineLayer.y = 0
	for i, data in ipairs(rows) do
		if data.chapter then
			chapterUsed = chapterUsed + 1
			local chapter = child.chapters[chapterUsed] or NewChapter(panel)
			child.chapters[chapterUsed] = chapter
			chapter.text:SetText(data.chapter)
			local textW = math.min(A.TextWidth(chapter.text), P.ROW_W - 40)
			chapter.rule:ClearAllPoints()
			chapter.rule:SetPoint("TOPLEFT", 8 + textW + 8, -10)
			chapter.rule:SetWidth(math.max(1, P.ROW_W - textW - 24))
			chapter:ClearAllPoints()
			chapter:SetPoint("TOPLEFT", 0, -y)
			chapter.y, chapter.x = y, 0
			chapter:SetAlpha(1)
			chapter:Show()
			order[#order + 1] = chapter
			y = y + P.CHAPTER
			prevCentre, prevStop = nil, nil
		else
			stopUsed = stopUsed + 1
			local row = child.stops[stopUsed] or NewStop(panel)
			child.stops[stopUsed] = row
			row.data, row.index = data, i
			SetMarker(row, data)
			row.place:SetText(data.title or "")
			if data.state == "done" then A.Color(row.place, A.GREY) elseif data.kind == "after" then A.Color(row.place, A.HI) else A.Color(row.place, A.WHITE_INK) end
			-- The task with its NPC after it; the NPC gives way when both do not fit on the line (2026-10-07 self-test:
			-- "Hand in Chief Engineer Scooty  +1  ·  Stran..." was cut in game) and stays in the tooltip. A task too
			-- long on its own is cut, the whole of it in the tooltip too.
			row.task:SetText((data.task or "") .. (data.sub and ("  |cff9d9d9d·  " .. data.sub .. "|r") or ""))
			if data.sub and A.TextWidth(row.task) > P.ROW_W - P.TEXT_X - 6 then row.task:SetText(data.task or "") end
			row.task.cutWithTip = true
			if data.state == "done" then A.Color(row.task, A.GREY) else A.Color(row.task, A.HI) end
			row:EnableMouse(data.place ~= nil)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -y)
			row.y, row.x = y, 0
			row:SetAlpha(1)
			row:Show()
			panel.pathNodes[i] = row
			order[#order + 1] = row
			local centre = y + P.ROW / 2
			-- The line from the stop before (same chapter): green between done stops, gold ahead, dashed after the run.
			if prevCentre then
				lineUsed = lineUsed + 1
				local line = child.lines[lineUsed]
				if not line then
					line = child.lineLayer:CreateTexture(nil, "ARTWORK")
					child.lines[lineUsed] = line
				end
				local top, bottom = prevCentre + 14, centre - 14
				local after = data.kind == "after"
				local done = data.state == "done" or (prevStop and prevStop.state == "done" and data.state ~= "later")
				if after then A.Line(line, true, true, bottom - top, 0.78, 0.75, 0.67, 0.5)
				elseif done then A.Line(line, false, true, bottom - top, 0.25, 0.75, 0.25, 0.8)
				else A.Line(line, false, true, bottom - top, 1, 0.82, 0, 0.85) end
				line.kind = after and "after" or (done and "done" or "ahead")
				line:ClearAllPoints()
				line:SetPoint("TOPLEFT", P.NODE_X - line.thick / 2, -top)
				line:SetSize(line.thick, math.max(1, bottom - top))
				line:Show()
			end
			prevCentre, prevStop = centre, data
			y = y + P.ROW
		end
	end
	for i = stopUsed + 1, #child.stops do child.stops[i]:Hide() end
	for i = chapterUsed + 1, #child.chapters do child.chapters[i]:Hide() end
	for i = lineUsed + 1, #child.lines do child.lines[i]:Hide() end
	panel.journeyCount = #stops
	panel.pathLines = {}
	for i = 1, lineUsed do panel.pathLines[i] = child.lines[i] end
	panel.pathOrder = order
	child.lineLayer:SetHeight(math.max(1, y))
	panel.journey:SetContentHeight(y + 6)
	local none = #stops == 0
	panel.pathNone:SetShown(none and #rows == 0)
	panel.pathNone:SetText(dungeon.forever and not dungeon.open and "Opens in a later phase." or "No quests here yet.")
	DrawChosen(panel, again)
end

-- A stop clicked: chosen, the arrow points there, the bar slides, the detail and the map follow.
function Path.ChooseStop(panel, index)
	local rows = panel.journeyRows or {}
	local data = rows[index]
	if not (data and data.place) then return end
	S.stop = index
	ns.Nav.SetTarget(data.place)
	G.WatchCaves()
	DrawChosen(panel, true)
end

-- The journey comes in (a dungeon chosen): its rows rise, 30 ms apart.
function Path.In(panel, delay)
	K.ContentIn(panel.pathOrder or {}, delay)
end
