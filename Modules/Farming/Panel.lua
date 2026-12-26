-- The chosen farm, on the right side of the Farming window (docs/superpowers/specs/2026-12-22-farming-design.md, part 1;
-- look docs/mockups/farming-v5): its zone's map with its spots, "Timed by players" or "Estimate" (once, here: the user
-- 2026-12-22, never on the rows), the quest it needs, each kind's gold and the tries an hour, what it gives (the lines add
-- up to the total, what has no room is Other), an item left out for an odd price, the perk that matters, Start and Show on map.
-- The map: the zone's own art tiles (C_Map.GetMapArtLayers / GetMapArtLayerTextures, as Modules/Guide/DungeonsFinderPath.lua
-- draws them) on plain textures in a clipped box, moved up or down so the spots are in view.
-- Show on map: C_Map.OpenWorldMap(uiMapID) - the client opens its map on the zone and Blizzard's own WORLD_MAP_OPEN handler
-- switches it; never WorldMapFrame:SetMapID or OpenWorldMap from our code (rulebook "WorldMapFrame:SetMapID from addon code:
-- confirmed taint"). Only on the player's click, never in combat. It checks itself (P.CheckMapTaint): after a click whose
-- map really changed, issecurevariable(WorldMapFrame, "mapID") says whether it took our taint - tainted: the verdict is
-- saved (farming settings, mapCheck), the button goes for good and one chat line asks for a /reload.
local _, ns = ...

local P = {}
ns.FarmPanel = P

local Guard = ns.Guard("farming")
local Plain, Call = ns.Plain, ns.Call
local L, T, F, D = ns.FarmLists, ns.FarmTip, ns.Farms, ns.DarkPanel
local C = D.C

local SIDE_W, MAP_W, MAP_H, PAD = 340, 338, 196, 12
local QUEST_H, NUMS_H, LINE_H, BUTTON_H, PERK_H = 28, 50, 22, 28, 18
local HEIGHT = 556 - 78
local DOT, DOT_APART, MAX_DOTS = 7, 9, 90
local ODD_SHARE = 0.1 -- an item left out is named when its price would have made this much of the farm
local GREEN, EST = D.Rgb("#6fdc78"), D.Rgb("#d8cfbd")
local DOT_FILE = "Interface\\AddOns\\SpookieUI\\Media\\Map\\Dot.png"

local side, shown

--------------------------------------------------------------------------------
-- Show on map
--------------------------------------------------------------------------------

local function MapCheck()
	local db = ns.GetDB and ns.GetDB("farming")
	return type(db) == "table" and db.mapCheck or nil
end
function P.ShowOnMap() return MapCheck() ~= "taint" end

-- The client's own map on the zone (module comment): the player's click, out of combat. true when asked.
function P.OpenMap(mapID)
	mapID = Plain(mapID, "number")
	if not P.ShowOnMap() or not mapID or InCombatLockdown() then return false end
	local open = C_Map and C_Map.OpenWorldMap
	if type(open) ~= "function" then return false end
	local wm = rawget(_G, "WorldMapFrame")
	local before = type(wm) == "table" and rawget(wm, "mapID") or nil
	local ok = pcall(open, mapID)
	if ok and before ~= mapID then
		P.CheckMapTaint(before)
		if C_Timer and C_Timer.After then C_Timer.After(0.3, function() P.CheckMapTaint(before) end) end
	end
	return ok
end

-- After a Show on map click: whether Blizzard's map took the new zone with our taint (module comment). Only a map
-- whose mapID changed says anything; the first answer counts, a later "taint" still wins over "safe".
function P.CheckMapTaint(before)
	local wm = rawget(_G, "WorldMapFrame")
	local check = rawget(_G, "issecurevariable")
	if type(wm) ~= "table" or type(check) ~= "function" then return nil end
	local now = rawget(wm, "mapID")
	if now == nil or now == before then return nil end
	local ok, secure = pcall(check, wm, "mapID")
	if not ok then return nil end
	local db = ns.GetDB and ns.GetDB("farming")
	if type(db) ~= "table" then return nil end
	if secure then
		if db.mapCheck == nil then db.mapCheck = "safe" end
		return "safe"
	end
	if db.mapCheck ~= "taint" then
		db.mapCheck = "taint"
		P.DrawButtons()
		ns.Print("Show on map is off for good: it is not safe on this client. Type /reload once to clear it.")
	end
	return "taint"
end

--------------------------------------------------------------------------------
-- The map
--------------------------------------------------------------------------------

local function MapBox(parent)
	local box = CreateFrame("Frame", nil, parent)
	box:SetPoint("TOPLEFT", 1, 0)
	box:SetSize(MAP_W + 1, MAP_H)
	box:SetClipsChildren(true)
	D.Tex(box, "BACKGROUND", 0, D.Rgb("#1b1610")):SetAllPoints()
	box.canvas = CreateFrame("Frame", nil, box)
	box.canvas.tiles, box.canvas.overlays = {}, {}
	box.dots = {}
	box.front = CreateFrame("Frame", nil, box)
	box.front:SetAllPoints()
	box.front:SetFrameLevel(box:GetFrameLevel() + 6)
	local fade = D.Tex(box.front, "BACKGROUND")
	fade:SetPoint("BOTTOMLEFT") fade:SetPoint("BOTTOMRIGHT") fade:SetHeight(58)
	D.Gradient(fade, "VERTICAL", { 10 / 255, 8 / 255, 6 / 255, 0.92 }, { 10 / 255, 8 / 255, 6 / 255, 0 })
	local line = D.Tex(box.front, "BORDER", 0, D.Rgb("#4a3b24"))
	line:SetPoint("BOTTOMLEFT") line:SetPoint("BOTTOMRIGHT") line:SetHeight(1)
	box.place = D.Shadowed(D.Font(box.front, 11, C.white))
	box.place:SetPoint("BOTTOMLEFT", PAD - 1, 8)
	box.place:SetJustifyH("LEFT")
	box.name = D.Shadowed(D.Font(box.front, 16, C.gold))
	box.name:SetPoint("BOTTOMLEFT", PAD - 1, 22)
	box.name:SetJustifyH("LEFT")
	box.timed = D.Shadowed(D.Font(box.front, 11, EST))
	box.timed:SetPoint("BOTTOMRIGHT", -PAD, 8)
	return box
end

-- A zone's first art layer and its tiles, when the client has art for it.
local function MapArt(mapID)
	if not (mapID and C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayerTextures) then return nil end
	local layers = Call(C_Map.GetMapArtLayers, mapID)
	local layer = type(layers) == "table" and layers[1]
	local files = layer and Call(C_Map.GetMapArtLayerTextures, mapID, 1)
	if type(layer) == "table" and type(files) == "table" and #files > 0 and Plain(layer.layerWidth, "number") and Plain(layer.layerHeight, "number")
		and layer.layerWidth > 0 and layer.layerHeight > 0 then
		return layer, files
	end
	return nil
end

-- The zone as wide as the box; returns the picture's height (nil: no art).
local function DrawZone(box, mapID)
	local canvas = box.canvas
	if canvas.mapID == mapID and mapID then return canvas.height end
	canvas.mapID = mapID
	local layer, files = MapArt(mapID)
	canvas:SetShown(layer ~= nil)
	canvas.height = nil
	if not layer then return nil end
	local scale = MAP_W / layer.layerWidth
	local tw, th = Plain(layer.tileWidth, "number") or 256, Plain(layer.tileHeight, "number") or 256
	local cols = math.max(1, math.ceil(layer.layerWidth / tw))
	canvas.height = layer.layerHeight * scale
	canvas:SetSize(MAP_W, canvas.height)
	for i, file in ipairs(files) do
		local tile = canvas.tiles[i]
		if not tile then
			tile = canvas:CreateTexture(nil, "BACKGROUND", nil, 1)
			canvas.tiles[i] = tile
		end
		tile:SetTexture(file)
		tile:SetSize(tw * scale, th * scale)
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", ((i - 1) % cols) * tw * scale, -math.floor((i - 1) / cols) * th * scale)
		tile:Show()
	end
	for i = #files + 1, #canvas.tiles do canvas.tiles[i]:Hide() end
	local Path = ns.DungeonFinderPath
	if Path and Path.DrawOverlays then pcall(Path.DrawOverlays, canvas, mapID, scale, tw, th) end
	return canvas.height
end

-- The spots: those closer than a dot are drawn once; the picture is moved so their middle is in view.
local function DrawMap(farm)
	local box = side.map
	local height = DrawZone(box, farm.zone)
	local points = height and F.Points(farm) or {}
	local top = 0
	if height then
		local sum = 0
		for _, p in ipairs(points) do sum = sum + p.y end
		local middle = #points > 0 and sum / #points / 100 * height or height / 2
		top = math.max(0, math.min(math.max(0, height - MAP_H), middle - (MAP_H - 40) / 2))
		box.canvas:ClearAllPoints()
		box.canvas:SetPoint("TOPLEFT", 0, top)
	end
	local placed = {}
	local step = math.max(1, #points / 2000) -- (a whole zone's herbs: every spot is not needed to show where)
	local at = 1
	while at <= #points and #placed < MAX_DOTS do
		local p = points[math.floor(at)]
		at = at + step
		local x, y = p.x / 100 * MAP_W, p.y / 100 * height - top
		local free = x > 4 and x < MAP_W - 4 and y > 4 and y < MAP_H - 42
		for i = 1, free and #placed or 0 do
			local dx, dy = placed[i][1] - x, placed[i][2] - y
			if dx * dx + dy * dy < DOT_APART * DOT_APART then free = false break end
		end
		if free then placed[#placed + 1] = { x, y } end
	end
	for i, p in ipairs(placed) do
		local d = box.dots[i]
		if not d then
			d = { ring = box.front:CreateTexture(nil, "ARTWORK", nil, 1), fill = box.front:CreateTexture(nil, "ARTWORK", nil, 2) }
			d.ring:SetTexture(DOT_FILE) d.ring:SetSize(DOT + 2, DOT + 2) d.ring:SetVertexColor(0, 0, 0)
			d.fill:SetTexture(DOT_FILE) d.fill:SetSize(DOT, DOT) d.fill:SetVertexColor(1, 90 / 255, 60 / 255)
			box.dots[i] = d
		end
		for _, t in ipairs({ d.ring, d.fill }) do
			t:ClearAllPoints()
			t:SetPoint("CENTER", box, "TOPLEFT", p[1], -p[2])
			t:Show()
		end
	end
	for i = #placed + 1, #box.dots do box.dots[i].ring:Hide() box.dots[i].fill:Hide() end
	box.dotsShown = #placed
	box.timed:SetText(not farm.perHour and "" or farm.timed and "Timed by players" or "Estimate")
	local color = farm.timed and GREEN or EST
	box.timed:SetTextColor(color[1], color[2], color[3])
	D.FitText(box.name, farm.name, MAP_W - 2 * PAD, 16)
	D.FitText(box.place, F.PlaceText(farm), MAP_W - 2 * PAD - 100, 11)
end

--------------------------------------------------------------------------------
-- The items
--------------------------------------------------------------------------------

-- The lines for so many places: { { item, name = nil, gold, perHour, state ... } or { label, icon, gold } }, the last one
-- Other when not all fit; and the item left out for its price, or nil. The lines' gold adds up to the farm's.
function P.Lines(farm, on, total, room)
	local items = F.Items(farm, on)
	local odd
	for _, it in ipairs(items) do
		if it.item and (it.state == "odd" or it.state == "unchecked") and it.price and it.perHour and not it.rare then
			local would = it.price * it.perHour
			if would > (total or 0) * ODD_SHARE and (it.gold or 0) < would / 2 and (not odd or would > odd.would) then odd = it odd.would = would end
		end
	end
	if odd then room = room - 1 end
	local out, other = {}, 0
	for _, it in ipairs(items) do
		if it.flat and it.kind == "loot" then it.label, it.icon = "Money and small loot", "Interface\\Icons\\INV_Misc_Coin_01" end
		if it == odd or (it.flat and not it.label) then other = other + (it.gold or 0)
		elseif (it.gold or it.worth or 0) > 0 or not farm.perHour then out[#out + 1] = it end
	end
	if #out > room or other >= 50 then
		for i = #out, room, -1 do
			other = other + (out[i].gold or 0)
			out[i] = nil
		end
		if other >= 50 then out[#out + 1] = { label = "Other", icon = F.KIND_ICON.loot, gold = other } end
	end
	return out, odd
end

local STATE_WORD = { ah = "Auction House", usual = "Usual price (it has risen)", odd = "Vendor price", unchecked = "Vendor price", vendor = "Vendor price" }

local function LineTip(self)
	local it = self.it
	if not (it and it.item) then return end
	local name, icon = L.Deps().item(it.item)
	local market = T.Market(it.item)
	local verdict = ns.FarmPrice.Item(it.item, select(2, ns.FarmData.Item(it.item)), (ns.FarmData.Item(it.item)))
	local rows = {}
	if it.price then rows[#rows + 1] = { "Auction House", T.Coins(it.price) } end
	if market then rows[#rows + 1] = { "Listed now", T.Listed(market.listed) } end
	if verdict.perDay then rows[#rows + 1] = { "Sold a day", T.Whole(verdict.perDay) } end
	if market and market.spark then rows[#rows + 1] = { "7 days", { spark = market.spark } } end
	rows[#rows + 1] = { "Counted as", STATE_WORD[it.rare and "vendor" or it.state] or "Vendor price" }
	local each = it.vendor
	if not it.rare then each = it.each end
	rows[#rows + 1] = { "Each", each and T.Coins(each) or T.Grey("no price") }
	local why
	if it.rare then why = "A lucky drop: less than one in two hours."
	elseif it.state == "odd" then why = "Hardly any for sale and none sold near this price."
	elseif it.state == "unchecked" then why = "Not enough known about this price yet." end
	T.Show(self, "ANCHOR_LEFT", { title = T.Icon(icon, 16) .. " " .. (name or ("Item " .. it.item)),
		sub = it.perHour and ("%s an hour"):format(it.perHour >= 10 and T.Whole(it.perHour) or ("%.1f"):format(it.perHour)) or nil,
		sections = { { head = "Price", rows = rows } }, foot = why and T.Grey(why) or nil })
end

local function ItemLine(i)
	local r = side.lines[i]
	if r then return r end
	r = CreateFrame("Frame", nil, side)
	r:SetHeight(LINE_H)
	r:EnableMouse(true)
	r.hl = D.Tex(r, "BACKGROUND", 1, C.rowHover) r.hl:SetAllPoints() r.hl:Hide()
	r.icon = D.Icon(r, 18)
	r.icon:SetPoint("LEFT", PAD, 0)
	r.name = D.Font(r, 12, C.white)
	r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
	r.name:SetJustifyH("LEFT")
	r.name.cutWithTip = true
	r.count = D.Font(r, 11, C.place)
	r.gold = D.Font(r, 12, C.white)
	r.gold:SetPoint("RIGHT", -PAD, 0)
	r:SetScript("OnEnter", Guard(function(self) self.hl:Show() LineTip(self) end))
	r:SetScript("OnLeave", function(self) self.hl:Hide() T.Hide(self) end)
	side.lines[i] = r
	return r
end

local function DrawLine(r, it, searched, oddLine)
	local name, icon = it.label, it.icon
	if it.item then
		name, icon = L.Deps().item(it.item)
		name = name or ("Item " .. it.item)
	end
	r.it = it
	r.icon:SetTexture(icon)
	local count = oddLine and (it.state == "odd" and "odd price" or "price not checked")
		or it.perHour and it.perHour > 0 and (it.perHour >= 1 and T.Whole(it.perHour) or ("%.1f"):format(it.perHour)) .. "/hr" or ""
	local gold = oddLine and "Vendor price" or it.gold and D.CoinText(it.gold, true) or ""
	r.gold:SetText(gold)
	local goldW = oddLine and D.Measure(12, "Vendor price") or 44
	local room = SIDE_W - 2 * PAD - 26 - goldW - 8 - (count ~= "" and D.Measure(11, count) + 7 or 0)
	local need = D.Measure(12, name) + 1
	D.FitText(r.name, name, math.min(room, need), 12)
	r.count:ClearAllPoints()
	r.count:SetPoint("LEFT", r.name, "RIGHT", 7, 0)
	r.count:SetText(count)
	local color = oddLine and C.place or (searched and it.item == searched) and C.gold or C.white
	r.name:SetTextColor(color[1], color[2], color[3])
	r.gold:SetTextColor(color[1], color[2], color[3])
end

--------------------------------------------------------------------------------
-- The side
--------------------------------------------------------------------------------

function P.Build(parent)
	side = CreateFrame("Frame", nil, parent)
	side:SetAllPoints()
	side:Hide()
	side.map = MapBox(side)
	-- what quest it needs
	side.quest = CreateFrame("Frame", nil, side)
	side.quest:SetPoint("TOPLEFT", 1, -MAP_H)
	side.quest:SetPoint("TOPRIGHT", 0, -MAP_H)
	side.quest:SetHeight(QUEST_H)
	D.Tex(side.quest, "BACKGROUND", 1, D.Rgb("#1f180d")):SetAllPoints()
	local ql = D.Tex(side.quest, "BORDER", 0, C.line)
	ql:SetPoint("BOTTOMLEFT") ql:SetPoint("BOTTOMRIGHT") ql:SetHeight(1)
	side.quest.mark = D.Font(side.quest, 18, C.gold)
	side.quest.mark:SetPoint("CENTER", side.quest, "LEFT", PAD + 4, 0)
	side.quest.mark:SetText("!")
	side.quest.text = D.Font(side.quest, 12, C.white)
	side.quest.text:SetPoint("LEFT", PAD + 16, 0)
	side.quest.text:SetJustifyH("LEFT")
	-- the numbers
	side.nums = CreateFrame("Frame", nil, side)
	side.nums:SetSize(SIDE_W, NUMS_H)
	local nl = D.Tex(side.nums, "BORDER", 0, C.line2)
	nl:SetPoint("BOTTOMLEFT") nl:SetPoint("BOTTOMRIGHT") nl:SetHeight(1)
	side.nums.cells = {}
	side.head = CreateFrame("Frame", nil, side)
	side.head:SetSize(SIDE_W, LINE_H)
	local a, b = D.Font(side.head, 11, C.soft), D.Font(side.head, 11, C.soft)
	a:SetPoint("LEFT", PAD, 0) a:SetText("You get")
	b:SetPoint("RIGHT", -PAD, 0) b:SetText("Gold/hr")
	side.lines = {}
	side.perk = D.Font(side, 11, GREEN)
	side.perk:SetPoint("BOTTOMLEFT", PAD, PAD + BUTTON_H + 6)
	local w = (SIDE_W - 2 * PAD - 8) / 2
	side.start = D.RedButton(side, "Start farming", w)
	side.start:SetPoint("BOTTOMLEFT", PAD, PAD)
	side.start:SetScript("OnClick", Guard(function()
		if not shown then return end
		if P.Farming(shown.farm) then ns.FarmTracker.Stop() else ns.FarmTracker.Start(shown.farm) end
		P.DrawButtons()
	end))
	side.toMap = D.RedButton(side, "Show on map", w)
	side.toMap:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	side.toMap:SetScript("OnClick", Guard(function() if shown then P.OpenMap(shown.farm.zone) end end))
	P.side = side
	return side
end

-- Whether the run under way was started at this farm.
function P.Farming(farm)
	local rec = ns.FarmRecorder.Running()
	return rec ~= nil and rec.farm ~= nil and rec.farm.key == farm.key
end

function P.DrawButtons()
	if not (side and shown) then return end
	side.start:SetText(P.Farming(shown.farm) and "Stop farming" or "Start farming")
	side.toMap:SetShown(P.ShowOnMap())
	side.toMap:SetEnabled(shown.farm.zone ~= nil)
end

local function QuestDone(id)
	local done = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
	return done and Plain(Call(done, id), "boolean") == true
end

local function DrawNumbers(farm, row, on, y)
	local cells = {}
	for _, kind in ipairs(F.KINDS) do
		if on[kind] then
			local copper = row.kinds[kind]
			cells[#cells + 1] = { F.KIND_NAME[kind], copper and copper > 0 and D.CoinText(copper, true) or "-" }
		end
	end
	cells[#cells + 1] = { F.WORD[farm.word] .. "/hr", farm.perHour and T.Whole(farm.perHour) or "-" }
	side.nums:ClearAllPoints()
	side.nums:SetPoint("TOPLEFT", 0, -y)
	local w = (SIDE_W - 2 * PAD) / #cells
	for i, def in ipairs(cells) do
		local c = side.nums.cells[i]
		if not c then
			c = { line = D.Tex(side.nums, "BORDER", 0, C.line), label = D.Font(side.nums, 10, C.soft), value = D.Font(side.nums, 15, C.white) }
			c.line:SetWidth(1)
			side.nums.cells[i] = c
		end
		local x = PAD + (i - 1) * w
		c.line:ClearAllPoints()
		c.line:SetPoint("TOPLEFT", x, -8)
		c.line:SetHeight(33)
		c.line:SetShown(i > 1)
		local at = x + (i > 1 and 8 or 0)
		c.label:ClearAllPoints()
		c.label:SetPoint("TOPLEFT", at, -9)
		c.label:SetText(def[1])
		c.value:ClearAllPoints()
		c.value:SetPoint("TOPLEFT", at, -23)
		c.value:SetText(def[2])
		c.label:Show() c.value:Show()
	end
	for i = #cells + 1, #side.nums.cells do
		local c = side.nums.cells[i]
		c.line:Hide() c.label:Hide() c.value:Hide()
	end
end

-- Shows a row of the list ({ farm, gold, kinds }; nil: nothing chosen). searched: the item to mark.
function P.Show(row, on, searched)
	if not side then return end
	shown = row
	side:SetShown(row ~= nil)
	if not row then return end
	local farm = row.farm
	DrawMap(farm)
	local y = MAP_H
	local quest = farm.quest
	local needs = quest and not QuestDone(quest[1])
	side.quest:SetShown(needs and true or false)
	if needs then
		D.FitText(side.quest.text, ("Needs quest |cffffd100%s|r for %s"):format(quest[2], quest[3]), SIDE_W - 2 * PAD - 16, 12)
		y = y + QUEST_H
	end
	DrawNumbers(farm, row, on, y)
	y = y + NUMS_H
	side.head:ClearAllPoints()
	side.head:SetPoint("TOPLEFT", 0, -y)
	y = y + LINE_H
	local perk = F.PerkText(farm, row.gold)
	side.perk:SetText(perk or "")
	side.perk:SetShown(perk ~= nil)
	local room = math.floor((HEIGHT - y - PAD - BUTTON_H - 6 - (perk and PERK_H or 0)) / LINE_H)
	local lines, odd = P.Lines(farm, on, row.gold, room)
	local n = 0
	local function Put(it, oddLine)
		n = n + 1
		local r = ItemLine(n)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", 1, -y)
		r:SetPoint("RIGHT")
		DrawLine(r, it, searched, oddLine)
		r:Show()
		y = y + LINE_H
	end
	for _, it in ipairs(lines) do Put(it) end
	if odd then Put(odd, true) end
	for i = n + 1, #side.lines do side.lines[i]:Hide() end
	P.DrawButtons()
end
function P.State() return { row = shown, side = side } end
