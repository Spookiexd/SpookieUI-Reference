-- Farming's side panel (wave 3 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md v4
-- "A click on a row opens the place panel" and "History", stills farming-2026-11-20-{fish-detail,preview-mob,
-- preview-herb,history-detail,history-delete}.png, the mockup's placeDetail / sessionDetail in
-- docs/mockups/farming-2026-11-20/app.js). A Blizzard panel of 380 x 540 (ButtonFrameTemplate without its portrait) on
-- the Farming window's right edge, a child of the window (it goes with it). It opens on a CLICK only - a row of a place
-- tab, of All or of a search (Window.lua's onRowClick hook), or a History row (History.lua) - never on a hover.
-- Two contents, one shown:
--   place    the place as the title. A creature place: its 3D model on the rare card's stage (RareCard.lua's art and
--            its PlayerModel framed by UI/ModelFit.lua, three-quarter view, a drag turns it) with the creature's name;
--            a creature the client has not met gives no model: the kind's icon stands on the stage instead, never an
--            empty box. Facts in two columns (label left, value right). The WHOLE zone map - the zone's own art tiles
--            (C_Map.GetMapArtLayers / GetMapArtLayerTextures, as Modules/Guide/DungeonsFinderPath.lua draws them, with
--            its exploration overlays) on plain textures in our own clipped box, all of the zone at its own aspect
--            (1.5 : 1), as wide as the panel allows - with the points on it: the pack's spawn points (Data.lua
--            FD.Points), one colour per node kind for herbs and ores (the same colour as a dot beside its item below),
--            and the player's own loot spots (Recorder.lua keeps a few per source and record) as white rings. A legend
--            line ("Spawn points 24", "Pools 18", "Yours 6"). "From here": one line per thing that comes from there -
--            icon + name (its dot for herbs and ores), Chance (per kill or skin) or Share (of catches or nodes), Each
--            (AH - 5%, the biggest coin only), [gold]/hr it gives, Listed now (a warning under 5); mobs add Money (the
--            corpses' coin) and Grey items (only the player's own loot knows greys: "-" until then). Lines that do not
--            fit above the bar fold into one "N more items" line (its tooltip lists them); the map keeps MAP_MIN at
--            least. An item row (By item, a search's source) opens its best place with that item marked. The bar:
--            Show on map (P.ShowOnMap: off for good once its check found taint). A dungeon has no zone map: the map and its legend are left out.
--   session  History.lua draws it (H.DrawDetail): facts, loot, Count and Delete in the bar.
-- Show on map (here and the window's own foot button): C_Map.OpenWorldMap(uiMapID) - the client opens its map on the
-- zone and Blizzard's own WORLD_MAP_OPEN handler switches it; never WorldMapFrame:SetMapID or OpenWorldMap from our
-- code (rulebook "WorldMapFrame:SetMapID from addon code: confirmed taint"). Only on the player's click, never in
-- combat. Unproven in game (the user 2026-11-20: "testa nu"), so it checks itself: should the client fire
-- WORLD_MAP_OPEN inside that call, Blizzard's handler (Blizzard_WorldMap.lua OnEvent -> OpenWorldMap -> SetMapID)
-- runs with our taint - the same taint as the confirmed SetMapID case. After each click whose map really changed,
-- issecurevariable(WorldMapFrame, "mapID") says which (MapCanvasMixin:SetMapID writes it): tainted -> the verdict
-- "taint" is saved, both buttons go for good and one chat line asks for a /reload (it clears the taint); clean, at
-- once and again 0.3 s later (an event fired after the call) -> "safe". The verdict: farming settings, mapCheck.
-- Window and side panel as one panel: the window's PanelSlots width counts the side panel while it shows
-- (Window.lua's width function); the layout is asked again (PanelSlots.Place) when the panel opens or closes.
-- Every number comes from Lists.lua's place row (worked out again on a recorder change), never a number of our own.
-- Readability (spec "First rule"): icon + name, numbers right-aligned beside their heads, nothing cut: every column is
-- measured and placed from the right (10 apart); a name that still does not fit drops Listed (the line's tooltip has it),
-- then goes on two lines - the numbers stay.
-- Motion (spec "Motion"): open - alpha and 12 units out of the window's edge, 200 ms ease-out; a new content cross-fades
-- 120 ms; close - back 140 ms ease-in (Hook.Animate: Reduce motion and combat give the end state).
-- Cost: nothing at login (this file only sets Window.lua's hook); the frame at the first click; while shown, a names
-- listener (GET_ITEM_INFO_RECEIVED) only when a name is still missing, gone when it hides; the recorder's change
-- callback redraws it only while it shows.
local _, ns = ...

local P = {}
ns.FarmPanel = P

local Guard = ns.Guard("farming")
local Plain, Call = ns.Plain, ns.Call
local L, T = ns.FarmLists, ns.FarmTip

local W, H, GAP = 380, 540, 2
local TOP, BAR_H = 30, 30           -- the content's first line under the title; the bar at the foot
local PAD = 12                       -- the content's side margin
local STAGE_H = 104
local LINE = 18                      -- facts
local ROW = 20                       -- From here
local NUM_GAP = 10                   -- between number columns
local MAP_MIN = 150                  -- the map's least height before From here lines fold
local MAX_POINTS, MAX_OWN = 400, 120
local OPEN, CHANGE, CLOSE, SLIDE = 0.2, 0.12, 0.14, 12
local MAX_REFILLS, REFILL_DELAY = 10, 0.3
P.W, P.H, P.GAP, P.MAP_MIN = W, H, GAP, MAP_MIN
-- The self-check's verdict (module comment): "taint", "safe" or nil (not known yet).
local function MapCheck()
	local db = ns.GetDB and ns.GetDB("farming")
	return type(db) == "table" and db.mapCheck or nil
end
function P.ShowOnMap() return MapCheck() ~= "taint" end

local FONT = { fact = "GameFontHighlightMedium", row = "GameFontHighlight", head = "GameFontDisableSmall", section = "GameFontNormal", caption = "GameFontHighlight" }
P.FONT = FONT
local DOT_FILE = ns.Style.MEDIA .. "Map\\Dot.png"
-- One colour per node kind (herbs, ores) or for every spawn point; the player's own spots are white rings.
local COLORS = { { 1, 0.82, 0 }, { 0.49, 1, 0.35 }, { 0.35, 0.78, 1 }, { 1, 0.49, 0.35 }, { 0.85, 0.5, 1 }, { 1, 0.65, 0.85 } }
P.COLORS = COLORS
local GREY_ICON = "Interface\\Icons\\INV_Misc_Bag_10"

--------------------------------------------------------------------------------
-- Small pieces
--------------------------------------------------------------------------------

local frame -- the panel
local measurers = {}
local function Measure(text, font)
	local fs = measurers[font]
	if not fs then
		fs = frame:CreateFontString(nil, "OVERLAY", font)
		fs:Hide()
		measurers[font] = fs
	end
	fs:SetText(text or "")
	return math.ceil(Plain(fs:GetUnboundedStringWidth(), "number") or 0)
end
P.Measure = function(text, font) if frame then return Measure(text, font) end return 0 end

local function Text(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font)
	fs:SetWordWrap(false)
	fs:SetJustifyH(justify or "LEFT")
	return fs
end
P.Text = Text

-- A font string at x (left edge) or with its right edge at x (justify "RIGHT"), as wide as its text: never cut.
local function Put(fs, parent, text, x, y, right)
	fs:SetText(text or "")
	local w = Measure(text, fs.fontName or FONT.row) + 2
	fs:SetWidth(w)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", parent, "TOPLEFT", right and (x - w) or x, -y)
	fs:Show()
	return w
end
P.Put = Put

-- Font strings from a pool, made on first use (pool.used counts this draw's).
local function Pooled(pool, parent, font, color)
	pool.used = (pool.used or 0) + 1
	local fs = pool[pool.used]
	if not fs then
		fs = Text(parent, font)
		fs.fontName = font
		pool[pool.used] = fs
	end
	fs:SetFontObject(font)
	fs:SetWordWrap(false)
	fs.fontName, fs.isName = font, nil
	local c = color or T.WHITE
	fs:SetTextColor(c[1], c[2], c[3])
	fs:SetAlpha(1)
	return fs
end
local function Release(pool)
	for i = 1, #pool do pool[i]:Hide() end
	pool.used = 0
end
P.Pooled, P.Release = Pooled, Release

local function Look(texture, atlas, file)
	local Hook = ns.Hook
	if Hook and Hook.Look then return Hook.Look(texture, atlas, file) end
	if file then texture:SetTexture(file) return true end
	return false
end

-- The gold an hour as the window writes it: worked out from the data, "~" before it ("-" when not known).
local function GoldText(row)
	if not row.gold then return T.Grey("-") end
	return "~" .. T.MoneyWhole(row.gold)
end

local function Labelled(icon, word) return T.Icon(icon, 16) .. " " .. word end

--------------------------------------------------------------------------------
-- Show on map
--------------------------------------------------------------------------------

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
		local part = P.Part and P.Part("place")
		if part and part.bar and part.bar.map then part.bar.map:Hide() end
		local win = ns.FarmWindow and ns.FarmWindow.Frame()
		if win and win.mapButton then win.mapButton:Hide() end
		ns.Print("Show on map is off for good: it is not safe on this client. Type /reload once to clear it.")
	end
	return "taint"
end

--------------------------------------------------------------------------------
-- A place's content, worked out (no frames: docs/harness/farmingpanel.lua reads it)
--------------------------------------------------------------------------------

-- The player's own loot spots for a place, from every record ("map:x:y" per source, Recorder.lua): { { x, y } } on the
-- place's own map.
local function OwnPoints(place)
	local R = ns.FarmRecorder
	local zone = place.zone and tostring(place.zone)
	if not zone then return {} end
	local subs
	if place.kind == "f" and place.subzones and place.subzones ~= "" then
		subs = {}
		for s in place.subzones:gmatch("[^,]+") do subs[strtrim(s)] = true end
	end
	local nodeIDs = {}
	for _, node in ipairs(place.nodes or {}) do nodeIDs[node.id] = true end
	local function Mine(srcKey)
		local kind, id, extra = R.ParseSource(srcKey)
		if place.kind == "f" then return kind == "f" and id == zone and (not subs or subs[extra or ""]) end
		if place.kind == "h" or place.kind == "m" then return kind == place.kind and not extra and nodeIDs[id] == true end
		return kind == place.kind and id == place.id
	end
	local out, seen = {}, {}
	-- (counted records only: an entry the player left out changes no number, its rings included)
	do
		for _, rec in ipairs(R.Counted()) do
			for srcKey, s in pairs(rec.src or {}) do
				if type(s.p) == "table" and Mine(srcKey) then
					for _, point in ipairs(s.p) do
						local map, x, y = tostring(point):match("^(%d+):([%d%.]+):([%d%.]+)$")
						if map == zone and not seen[point] and #out < MAX_OWN then
							seen[point] = true
							out[#out + 1] = { x = tonumber(x), y = tonumber(y) }
						end
					end
				end
			end
		end
	end
	return out
end

-- An item's quality: the data pack's, else the client's (nil while it has not loaded the item).
local function Quality(itemID)
	local _, quality = ns.FarmData.Item(itemID)
	if quality then return quality end
	local info = ns.FarmModel.Deps().info
	return (info(itemID))
end

-- Everything the place content shows, from a Lists.lua place row: { tab, title, npc, npcName, zone, zoneName, facts =
-- { { label, value } }, groups = { { color, points, label, count } }, own = { { x, y } }, legend = { { color or "own",
-- text } }, head ("Chance" / "Share"), rows = { { item, icon, name, color, amount, each, perh, listed, kind } }, mark }.
-- A row's kind: "item", "money", "grey"; amount is a share (0-1), or for an own value of more than one a count a try.
function P.PlaceData(prow, mark)
	local FD = ns.FarmData
	local place = prow.place
	local tab = prow.tab
	local deps = L.Deps()
	local creature = tab == "mobs" or tab == "skin"
	-- (a herb or ore place is named by its zone: Lists.lua gives it no zoneName)
	local zoneName = prow.zoneName or ((tab == "herb" or tab == "mine") and prow.name) or nil
	local d = { tab = tab, zone = prow.zone, zoneName = zoneName, mark = mark, rows = {}, groups = {}, legend = {}, facts = {} }
	if creature then
		d.title = prow.zoneName or prow.name
		d.npc, d.npcName = place.id, prow.name
	else
		d.title = prow.name
	end
	if prow.instance then d.zone = nil end
	-- Facts.
	local try = L.TRY[tab]
	local player = deps.player()
	local function Skill()
		if not prow.skill then return T.Grey("-") end
		local me = player.skills[tab]
		if me and prow.skill > me then return T.Color(tostring(prow.skill), { 1, 0.45, 0.4 }) end
		return tostring(prow.skill)
	end
	if creature then d.facts[#d.facts + 1] = { "Level", prow.level and T.Levels(prow.level[1], prow.level[2]) or T.Grey("-") } end
	if tab == "fish" then d.facts[#d.facts + 1] = { "Water", prow.water or "-" } end
	if tab ~= "mobs" then d.facts[#d.facts + 1] = { "Skill", Skill() } end
	d.facts[#d.facts + 1] = { Labelled(try.icon, try.perHour), prow.perHour and ("~" .. T.Whole(prow.perHour)) or T.Grey("-") }
	d.facts[#d.facts + 1] = { Labelled(L.ICON.gold, "Gold/hr"), GoldText(prow) }
	-- Points: the pack's, then the player's own.
	local nodeColor = {}
	if d.zone then
		if place.kind == "h" or place.kind == "m" then
			local nodes = {}
			for _, node in ipairs(place.nodes or {}) do nodes[#nodes + 1] = node end
			table.sort(nodes, function(a, b) if a.points ~= b.points then return a.points > b.points end return a.id < b.id end)
			for i, node in ipairs(nodes) do
				local color = COLORS[(i - 1) % #COLORS + 1]
				nodeColor[node.id] = color
				local pts = FD.Points({ kind = place.kind, id = node.id, zone = place.zone })
				if #pts > 0 then d.groups[#d.groups + 1] = { color = color, points = pts, node = node.id } end
			end
		elseif place.kind ~= "f" then
			local pts = FD.Points({ kind = place.kind, id = place.id, zone = place.zone })
			if #pts > 0 then
				local word = place.kind == "p" and "Pools" or "Spawn points"
				d.groups[1] = { color = COLORS[1], points = pts }
				d.legend[#d.legend + 1] = { color = COLORS[1], text = word, count = #pts }
			end
		end
		d.own = OwnPoints(place)
		if #d.own > 0 then d.legend[#d.legend + 1] = { color = "own", text = "Yours", count = #d.own } end
	else
		d.own = {}
	end
	-- The node an item comes from (herbs, ores): the one that gives it with the most points.
	local function NodeOf(it)
		if it.node then return it.node end
		local best, most
		for _, node in ipairs(place.nodes or {}) do
			for _, ni in ipairs(node.items) do
				if ni.item == it.item and (not most or node.points > most) then best, most = node.id, node.points end
			end
		end
		return best
	end
	-- From here.
	local herbs = tab == "herb" or tab == "mine"
	d.head = creature and "Chance" or "Share"
	local greyEach, greyKnown, greyAny = 0, false, false
	for _, it in ipairs(prow.items or {}) do
		local amount = (it.perTry or 0) * (it.share or 1)
		if Quality(it.item) == 0 then
			greyAny = true
			if it.each then greyEach, greyKnown = greyEach + amount * it.each, true end
		else
			local name, icon = deps.item(it.item)
			local market = T.Market(it.item)
			d.rows[#d.rows + 1] = { kind = "item", item = it.item, icon = icon, name = name or ("Item " .. it.item), amount = amount,
				each = it.each, perh = it.each and prow.perHour and prow.perHour * amount * it.each or nil, listed = market and market.listed or nil,
				color = herbs and nodeColor[NodeOf(it) or 0] or nil, own = it.own, estimate = it.estimate }
		end
	end
	local pace = prow.perHour
	if creature then
		local coin = prow.coin
		d.rows[#d.rows + 1] = { kind = "money", icon = L.ICON.gold, name = "Money", each = coin, perh = coin and pace and coin * pace or nil }
	end
	if tab == "mobs" or greyAny then
		d.rows[#d.rows + 1] = { kind = "grey", icon = GREY_ICON, name = "Grey items", each = greyKnown and greyEach or nil,
			perh = greyKnown and pace and greyEach * pace or nil }
	end
	-- (the loot under the listed lines, at vendor prices: Lists.lua row.other)
	if prow.other then
		d.rows[#d.rows + 1] = { kind = "other", icon = L.ICON.loot, name = "Other items", each = prow.other, perh = pace and prow.other * pace or nil }
	end
	return d
end

-- A From here row's cells: amount, each, per hour, listed.
local function Cells(d, r)
	local amount
	if r.kind == "item" then
		if r.amount > 1 then amount = ("%.1f"):format(r.amount) else amount = T.Percent(r.amount) end
		-- ("~" before classic-db's equal split of a group's rest: an estimate)
		if r.estimate then amount = "~" .. amount end
	end
	local each = r.each and T.MoneyWhole(r.each) or T.Grey("-")
	-- ("~": worked out from the data's pace, as the Gold/hr fact above)
	local perh = r.perh and ("~" .. T.MoneyWhole(r.perh)) or T.Grey("-")
	local listed = r.kind == "item" and (r.listed and T.Listed(r.listed) or T.Grey("-")) or nil
	return amount, each, perh, listed
end

-- A From here line's name (its icon and dot are textures before it: NameX).
local function RowName(r) return r.kind == "item" and r.name or T.Grey(r.name) end
P.RowName = RowName
local ICON, ICON_GAP, DOT_W = 16, 5, 12
local function NameX(r) return PAD + ICON + ICON_GAP + (r.color and DOT_W or 0) end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local parts = {}     -- mode -> { body, bar }
local mode, key      -- what shows
local redraw         -- fn() drawing the shown content again (a recorder change, a name that arrived)
local closing = false
local refills = 0
local names          -- GET_ITEM_INFO_RECEIVED while a name is missing and the panel shows
local RefillSoon

local function Win() return ns.FarmWindow end

local function Part(m)
	local p = parts[m]
	if p then return p end
	p = {}
	p.body = CreateFrame("Frame", nil, frame.content)
	p.body:SetAllPoints(frame.content)
	p.body:Hide()
	p.bar = CreateFrame("Frame", nil, frame.content)
	p.bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 4, 2)
	p.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, 2)
	p.bar:SetHeight(26)
	p.bar:Hide()
	parts[m] = p
	return p
end
P.Part = function(m) if frame then return Part(m) end return nil end

local function Unlisten()
	if names then names:UnregisterAllEvents() end
end

-- After a draw: listen for names still missing while shown (the window's own way: Window.lua itemEvents).
local function WatchNames(missing)
	if missing and frame and frame:IsShown() and refills < MAX_REFILLS then names:RegisterEvent("GET_ITEM_INFO_RECEIVED") else Unlisten() end
end

-- The window's place again for its width with or without the panel (PanelSlots: a managed window only; never for a
-- window that is closing - a hidden one would count as opening).
local function Relayout()
	local win = Win().Frame()
	local Slots = ns.PanelSlots
	if win and win:IsShown() and Slots and Slots.Place then Slots.Place(win) end
end

local function Hidden()
	Unlisten()
	mode, key, redraw, closing = nil, nil, nil, false
	if GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
	for _, p in pairs(parts) do
		p.body:Hide() p.bar:Hide()
		-- (the next open sets its creature and art afresh)
		local st = p.body.stage
		if st then st.hasModel, st.artKey = nil, nil end
	end
	if P.onClose then P.onClose() end
	Relayout()
end

local function Build()
	if frame then return frame end
	local win = Win().Frame()
	if not win then return nil end
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIFarmingPanel", win, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then
		f = CreateFrame("Frame", "SpookieUIFarmingPanel", win)
		f.bg = f:CreateTexture(nil, "BACKGROUND")
		f.bg:SetAllPoints()
		f.bg:SetColorTexture(0.06, 0.05, 0.04, 0.97)
	elseif ButtonFrameTemplate_HidePortrait then
		pcall(ButtonFrameTemplate_HidePortrait, f)
	end
	frame = f
	f:SetSize(W, H)
	f:SetPoint("TOPLEFT", win, "TOPRIGHT", GAP, 0)
	f:EnableMouse(true)
	f:Hide()
	if f.CloseButton then f.CloseButton:SetScript("OnClick", Guard(function() P.Close(true) end)) end
	if f.Inset then
		f.Inset:ClearAllPoints()
		f.Inset:SetPoint("TOPLEFT", 4, -24)
		f.Inset:SetPoint("BOTTOMRIGHT", -6, 26)
	end
	local content = CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	content:SetFrameLevel(f:GetFrameLevel() + 5)
	f.content = content
	if ns.Style and ns.Style.SinkBorder then ns.Style.SinkBorder(f) end
	f:SetScript("OnShow", Guard(function() if ns.Style and ns.Style.SinkBorder then ns.Style.SinkBorder(f) end end))
	f:SetScript("OnHide", Guard(Hidden))
	-- The window: closed with it (and shut, not shown again by itself at the next open); the strip's checks coming
	-- back means another tab than History (Window.lua's Fill shows them on every tab but History) - see P.Sync.
	win:HookScript("OnHide", Guard(function() if f:IsShown() then f:Hide() end end))
	-- Names that load while shown.
	names = CreateFrame("Frame")
	RefillSoon = ns.Debounce(REFILL_DELAY, Guard(function()
		if not (f:IsShown() and redraw) or refills >= MAX_REFILLS then return end
		refills = refills + 1
		redraw(true)
	end))
	names:SetScript("OnEvent", Guard(function(_, _, itemID)
		L.Arrived(Plain(itemID, "number"))
		RefillSoon()
	end))
	-- The recorder's change (Count, Delete, new loot): the shown content again.
	ns.FarmRecorder.OnChange(function() if f:IsShown() and redraw and not closing then Guard(redraw)(true) end end)
	return f
end
P.Frame = function() return frame end

-- Shows a content (m: "place" / "session"; k: what it shows, for "the same again"); draw(body, bar, again) fills it and
-- is kept for redraws. The first show slides out of the window's edge, a new content cross-fades.
function P.Present(m, k, title, draw)
	local f = Build()
	if not f then return nil end
	local wasOpen = f:IsShown() and not closing
	local same = wasOpen and mode == m and key == k
	if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(f, "panel") end
	closing = false
	mode, key, redraw = m, k, nil
	refills = 0
	for other, p in pairs(parts) do
		if other ~= m then p.body:Hide() p.bar:Hide() end
	end
	local p = Part(m)
	if f.SetTitle then pcall(f.SetTitle, f, title or "") end
	f.title = title
	p.body:Show()
	p.bar:Show()
	local function Draw(again)
		local was = L.missing
		L.missing = false
		draw(p.body, p.bar, again)
		local missing = L.missing
		L.missing = was or missing
		WatchNames(missing)
	end
	redraw = Draw
	f:SetAlpha(1)
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", Win().Frame(), "TOPRIGHT", GAP, 0)
	f:Show()
	Draw(false)
	if not wasOpen then Relayout() end
	local Hook = ns.Hook
	if not (Hook and Hook.Animate) then return f end
	if not wasOpen then
		Hook.Animate(f, "panel", OPEN, 0, function(t)
			f:SetAlpha(t)
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", Win().Frame(), "TOPRIGHT", GAP - SLIDE * (1 - t), 0)
		end)
	elseif not same then
		Hook.Animate(p.body, "change", CHANGE, 0, function(t) p.body:SetAlpha(t) end)
	end
	return f
end

-- Closes the panel (animate: the player's close, 140 ms back into the window's edge).
function P.Close(animate)
	if not (frame and frame:IsShown()) then return end
	local Hook = ns.Hook
	if animate and Hook and Hook.Animate and not closing then
		closing = true
		Hook.Animate(frame, "panel", CLOSE, 0, function(t)
			frame:SetAlpha(1 - t)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", Win().Frame(), "TOPRIGHT", GAP - SLIDE * t, 0)
		end, function()
			frame:Hide()
			frame:SetAlpha(1)
		end, Hook.EaseIn)
		return
	end
	frame:Hide()
end

function P.Mode() if frame and frame:IsShown() and not closing then return mode, key end return nil end
function P.Redraw() if frame and frame:IsShown() and redraw then redraw(true) end end

-- After the window changed what it shows (a tab, the By switch): a place panel whose row is no longer chosen, or a
-- session panel off History, closes.
function P.Sync()
	-- (the window's own Show on map: off while no row is chosen)
	local win = Win().Frame()
	if win and win.mapButton and not Win().State().selected then win.mapButton:SetEnabled(false) end
	if not (frame and frame:IsShown()) then return end
	local view = Win().View()
	if mode == "session" then
		if view.tab ~= "history" then P.Close(false) end
	elseif mode == "place" then
		local st = Win().State()
		if view.tab == "history" or not st.selected or st.selected ~= P.rowKey then P.Close(false) end
	end
end

--------------------------------------------------------------------------------
-- The place content
--------------------------------------------------------------------------------

local function Stage(body)
	local s = body.stage
	if s then return s end
	s = CreateFrame("Frame", nil, body)
	s:SetHeight(STAGE_H)
	body.stage = s
	local back = s:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.02, 0.02, 0.02, 1)
	s.art = s:CreateTexture(nil, "BACKGROUND", nil, 1)
	s.art:SetAllPoints()
	-- (the name's ground: a dark fade at the foot)
	s.fade = s:CreateTexture(nil, "BORDER")
	s.fade:SetPoint("BOTTOMLEFT")
	s.fade:SetPoint("BOTTOMRIGHT")
	s.fade:SetHeight(34)
	s.fade:SetColorTexture(1, 1, 1, 1)
	if s.fade.SetGradient and CreateColor then
		s.fade:SetGradient("VERTICAL", CreateColor(0.03, 0.03, 0.04, 0.85), CreateColor(0.03, 0.03, 0.04, 0))
	else
		s.fade:SetColorTexture(0.03, 0.03, 0.04, 0.5)
	end
	s.fallback = s:CreateTexture(nil, "ARTWORK")
	s.fallback:SetSize(48, 48)
	s.fallback:SetPoint("CENTER", s, "CENTER", 40, 6)
	s.fallback:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, s)
	if ok and type(model) == "table" and model.SetCreature then
		model:SetPoint("TOPLEFT", s, "TOPLEFT", 96, -2)
		model:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -60, 2)
		model.facing = 0.6
		local function Turn(m, radians)
			if m.SetRotation then m:SetRotation(radians, false) elseif m.SetFacing then m:SetFacing(radians) end
		end
		-- A creature that loads after the panel: the model takes the fallback's place.
		if model.HasScript and model:HasScript("OnModelLoaded") then
			model:SetScript("OnModelLoaded", Guard(function(self)
				if self.npc and ns.TooltipModel.HasModel(self) then
					self:SetAlpha(1)
					s.fallback:Hide()
					s.hasModel = true
				end
			end))
		end
		if ns.ModelFit and ns.ModelFit.Attach then ns.ModelFit.Attach(model, function(self) Turn(self, self.facing or 0.6) end) end
		-- A drag turns it (as Blizzard's model frames); nothing runs between drags.
		model:EnableMouse(true)
		model:SetScript("OnMouseDown", Guard(function(self)
			self.dragX = Plain(GetCursorPosition(), "number")
			self:SetScript("OnUpdate", Guard(function(m)
				local x = Plain(GetCursorPosition(), "number")
				if x and m.dragX then
					m.facing = (m.facing or 0.6) + (x - m.dragX) * 0.02
					m.dragX = x
					Turn(m, m.facing)
				end
			end))
		end))
		local function Stop(self) self:SetScript("OnUpdate", nil) self.dragX = nil end
		model:SetScript("OnMouseUp", Guard(Stop))
		model:SetScript("OnHide", Guard(Stop))
		s.model = model
	end
	s.name = Text(s, FONT.caption)
	s.name.fontName = FONT.caption
	local over = CreateFrame("Frame", nil, s)
	over:SetAllPoints()
	over:SetFrameLevel(s:GetFrameLevel() + 3)
	local edge = ns.Style.Border(over, "line", "OVERLAY")
	edge:SetRGBA(0, 0, 0, 1)
	return s
end

-- The creature on the stage: its model when the client knows it, else the kind's icon (never an empty stage).
local function SetCreature(s, npc, fallbackIcon)
	local m = s.model
	-- (the same creature again - a redraw on new loot or a name that arrived: left as it is, never reloaded or turned
	-- back, so it does not blink and keeps the player's own turn)
	if m and m.npc == npc and s.fallbackIcon == fallbackIcon and s.hasModel ~= nil then return s.hasModel end
	s.fallbackIcon = fallbackIcon
	s.fallback:SetTexture(fallbackIcon)
	local has = false
	if m then
		pcall(m.ClearModel, m)
		m.npc = npc
		m.facing = 0.6
		has = npc and pcall(m.SetCreature, m, npc) and ns.TooltipModel.HasModel(m) or false
		-- (kept shown but unseen without a model: the client may still fetch the creature, OnModelLoaded then shows it)
		m:Show()
		m:SetAlpha(has and 1 or 0)
	end
	s.fallback:SetShown(not has)
	s.hasModel = has
	return has
end

local sheetLoads = {} -- file id -> whether SetTexture took it
local function StageArt(s, zoneName, npc, w)
	local Card = ns.RareCard
	local stage = Card and Card.StageOf and Card.StageOf({ id = npc, zone = zoneName }) or "collections"
	local artKey = stage .. ":" .. tostring(w)
	if s.artKey == artKey and s.artDrawn then return s.artDrawn end -- (drawn already: a redraw changes nothing)
	s.artKey = artKey
	-- RareCard's ladder (SetStageArt): the zone's biome, else the collections art, else plain dark; a sheet whose
	-- SetTexture says no is not tried again this session.
	for _, name in ipairs({ stage, "collections" }) do
		local file = Card and Card.StageFile and Card.StageFile(name)
		local coords = file and sheetLoads[file] ~= false and Card.StageCoords(name, w, STAGE_H, 0.86)
		if coords then
			local ok, success = pcall(s.art.SetTexture, s.art, file)
			sheetLoads[file] = ok and success ~= false
			if sheetLoads[file] then
				s.art:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
				s.art:Show()
				s.artDrawn = name
				return name
			end
		end
	end
	s.art:Hide()
	s.artDrawn = "dark"
	return "dark"
end

local function MapBox(body)
	local box = body.map
	if box then return box end
	box = CreateFrame("Frame", nil, body)
	box:SetClipsChildren(true)
	body.map = box
	local back = box:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 1)
	box.canvas = CreateFrame("Frame", nil, box)
	box.canvas:SetPoint("TOPLEFT")
	box.canvas.tiles, box.canvas.overlays = {}, {}
	box.dots = CreateFrame("Frame", nil, box)
	box.dots:SetAllPoints()
	box.dots:SetFrameLevel(box:GetFrameLevel() + 4)
	box.dots.pool = {}
	box.zone = Text(box.dots, FONT.section)
	box.zone.fontName = FONT.section
	local over = CreateFrame("Frame", nil, box)
	over:SetAllPoints()
	over:SetFrameLevel(box:GetFrameLevel() + 6)
	local edge = ns.Style.Border(over, "line", "OVERLAY")
	edge:SetRGBA(0, 0, 0, 1)
	return box
end

-- A zone's first art layer and its tiles, when the client has art for it.
local function MapArt(mapID)
	if not (C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayerTextures) then return nil end
	local layers = Call(C_Map.GetMapArtLayers, mapID)
	local layer = type(layers) == "table" and layers[1]
	local files = layer and Call(C_Map.GetMapArtLayerTextures, mapID, 1)
	if type(layer) == "table" and type(files) == "table" and #files > 0 and Plain(layer.layerWidth, "number") and Plain(layer.layerHeight, "number")
		and layer.layerWidth > 0 and layer.layerHeight > 0 then
		return layer, files
	end
	return nil
end

-- The whole zone in a box at most maxW x maxH at its own aspect; returns the box's width and height (nil: no art).
local function DrawZone(box, mapID, maxW, maxH)
	local layer, files = MapArt(mapID)
	if not layer then return nil end
	local lw, lh = layer.layerWidth, layer.layerHeight
	local ratio = lw / lh
	local w = math.floor(math.min(maxW, maxH * ratio))
	local h = math.floor(w / ratio)
	box:SetSize(w, h)
	local scale = w / lw
	local tw, th = Plain(layer.tileWidth, "number") or 256, Plain(layer.tileHeight, "number") or 256
	local cols = math.max(1, math.ceil(lw / tw))
	local canvas = box.canvas
	canvas:SetSize(lw * scale, lh * scale)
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
	box.tilesShown = #files
	local Path = ns.DungeonFinderPath
	if Path and Path.DrawOverlays then pcall(Path.DrawOverlays, canvas, mapID, scale, tw, th) end
	return w, h
end

local function DotTex(pool, parent, i)
	local d = pool[i]
	if not d then
		d = { ring = parent:CreateTexture(nil, "ARTWORK", nil, 1), fill = parent:CreateTexture(nil, "ARTWORK", nil, 2) }
		d.ring:SetTexture(DOT_FILE)
		d.fill:SetTexture(DOT_FILE)
		pool[i] = d
	end
	return d
end

-- The points on the map: each group's dots (colour, a dark ring), then the player's own as white rings.
-- Points closer than a ring's width are drawn once (the user 2026-11-22: close spawns melted into one pixelated yellow
-- mass - every ring sits under every fill, so overlapping dots fused); each dot on whole screen pixels. The count
-- line under the map keeps the data's own number.
local MIN_APART = 9
local function DrawPoints(box, d, w, h)
	local pool = box.dots.pool
	local used = 0
	local scale = box.dots:GetEffectiveScale() or 1
	if scale <= 0 then scale = 1 end
	local function Snap(v) return math.floor(v * scale + 0.5) / scale end
	local placed = {}
	local function Taken(px, py)
		for _, p in ipairs(placed) do
			local dx, dy = p[1] - px, p[2] - py
			if dx * dx + dy * dy < MIN_APART * MIN_APART then return true end
		end
		return false
	end
	local function Put1(x, y, ringColor, ringSize, fillColor, fillSize)
		if used >= MAX_POINTS then return end
		local px, py = Snap(x / 100 * w), Snap(y / 100 * h)
		if Taken(px, py) then return end
		placed[#placed + 1] = { px, py }
		used = used + 1
		local dot = DotTex(pool, box.dots, used)
		dot.ring:SetSize(ringSize, ringSize)
		dot.ring:SetVertexColor(ringColor[1], ringColor[2], ringColor[3], 1)
		dot.ring:ClearAllPoints()
		dot.ring:SetPoint("CENTER", box.dots, "TOPLEFT", px, -py)
		dot.fill:SetSize(fillSize, fillSize)
		dot.fill:SetVertexColor(fillColor[1], fillColor[2], fillColor[3], 1)
		dot.fill:ClearAllPoints()
		dot.fill:SetPoint("CENTER", box.dots, "TOPLEFT", px, -py)
		dot.ring:Show()
		dot.fill:Show()
		dot.x, dot.y, dot.color = px, py, fillColor
	end
	local black = { 0, 0, 0 }
	for _, g in ipairs(d.groups) do
		placed = {} -- (per group: another node kind's colour beside it still shows)
		for _, pt in ipairs(g.points) do Put1(pt.x, pt.y, black, 9, g.color, 6) end
	end
	box.packDots = used
	placed = {} -- (the player's own rings may sit on a data dot: they mark where you were)
	for _, pt in ipairs(d.own or {}) do Put1(pt.x, pt.y, T.WHITE, 9, { 0.05, 0.05, 0.05 }, 4) end
	for i = used + 1, #pool do pool[i].ring:Hide() pool[i].fill:Hide() end
	box.dotsShown = used
end

-- The From here table's columns, fitted from the right (module comment); nil names = no Listed column.
local function FitColumns(d, rows, right)
	local heads = { d.head, "Each", T.COIN.gold .. "/hr", "Listed" }
	local need = {}
	for c = 1, 4 do need[c] = Measure(heads[c], FONT.head) + 2 end
	local nameNeed = 0
	for _, r in ipairs(rows) do
		local cells = { Cells(d, r) }
		for c = 1, 4 do if cells[c] then need[c] = math.max(need[c], Measure(cells[c], FONT.row) + 2) end end
		nameNeed = math.max(nameNeed, NameX(r) - PAD + Measure(RowName(r), FONT.row) + 2)
	end
	local function Place(cols)
		local x = right
		local out = {}
		for i = #cols, 1, -1 do
			local c = cols[i]
			out[c] = { r = x, w = need[c] }
			x = x - need[c] - NUM_GAP
		end
		return out, x
	end
	-- A name too long for the room drops Listed (in the line's tooltip), then goes on two lines (DrawPlace); one too long
	-- for two lines drops Each, then the chance (the tooltip has them too). The gold an hour stays.
	local nameWidest = 0
	for _, r in ipairs(rows) do nameWidest = math.max(nameWidest, Measure(RowName(r), FONT.row) + 2) end
	local nameLead = NameX({ color = d.tab == "herb" or d.tab == "mine" or nil }) -- (the widest start: icon and dot)
	local cols, left
	for i, set in ipairs({ { 1, 2, 3, 4 }, { 1, 2, 3 }, { 1, 3 }, { 3 } }) do
		cols, left = Place(set)
		if PAD + nameNeed <= left then break end
		-- (two lines hold a little less than twice the room: a word that does not fit moves down whole)
		if i >= 2 and nameWidest <= (left - nameLead) * 1.7 then break end
	end
	return cols, heads, left
end

local function DrawPlace(body, bar, d)
	body.texts = body.texts or {}
	Release(body.texts)
	-- Icons and dots as textures (a dot the same art and colour as its points on the map).
	body.icons, body.dotTex = body.icons or {}, body.dotTex or {}
	for _, t in ipairs(body.icons) do t:Hide() end
	for _, dd in ipairs(body.dotTex) do dd.ring:Hide() dd.fill:Hide() end
	local icons, dots = 0, 0
	local function IconAt(file, x, y)
		icons = icons + 1
		local t = body.icons[icons]
		if not t then
			t = body:CreateTexture(nil, "ARTWORK")
			t:SetSize(ICON, ICON)
			t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
			body.icons[icons] = t
		end
		t:SetTexture(file)
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
		t:Show()
	end
	local function DotAt(color, x, y) -- (its centre)
		dots = dots + 1
		local dd = DotTex(body.dotTex, body, dots)
		local own = color == "own"
		local ring, fill, size = own and T.WHITE or { 0, 0, 0 }, own and { 0.05, 0.05, 0.05 } or color, own and 4 or 6
		dd.ring:SetSize(9, 9)
		dd.ring:SetVertexColor(ring[1], ring[2], ring[3], 1)
		dd.fill:SetSize(size, size)
		dd.fill:SetVertexColor(fill[1], fill[2], fill[3], 1)
		for _, t in ipairs({ dd.ring, dd.fill }) do
			t:ClearAllPoints()
			t:SetPoint("CENTER", body, "TOPLEFT", x, -y)
			t:Show()
		end
		dd.color = color
	end
	d.dotsDrawn = function() return dots end
	local y = TOP
	local wide = W - 16
	-- The creature.
	local creature = d.npc ~= nil
	local s = body.stage
	if creature then
		s = Stage(body)
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -y)
		s:SetWidth(wide)
		StageArt(s, d.zoneName, d.npc, wide)
		SetCreature(s, d.npc, (L.TRY[d.tab] or L.TRY.mobs).icon)
		local name = d.npcName or ""
		s.name:SetText(name)
		s.name:SetWidth(Measure(name, FONT.caption) + 2)
		s.name:ClearAllPoints()
		s.name:SetPoint("BOTTOMLEFT", s, "BOTTOMLEFT", 8, 6)
		s:Show()
		y = y + STAGE_H + 6
	elseif s then
		s:Hide()
	end
	-- Facts: two columns, label left, value right.
	local colW = (W - 2 * PAD - 16) / 2
	for i, fact in ipairs(d.facts) do
		local x = PAD + ((i - 1) % 2) * (colW + 16)
		local yy = y + math.floor((i - 1) / 2) * LINE
		local label = Pooled(body.texts, body, FONT.fact, T.GREY)
		Put(label, body, fact[1], x, yy)
		local value = Pooled(body.texts, body, FONT.fact)
		Put(value, body, fact[2], x + colW, yy, true)
	end
	y = y + math.ceil(#d.facts / 2) * LINE + 6
	-- Lay out the rest from what From here needs: the map takes what is left, at least MAP_MIN; lines that do not fit
	-- fold into one "N more items" line.
	local bottom = H - BAR_H
	local all = {}
	for _, r in ipairs(d.rows) do all[#all + 1] = r end
	local hasMap = d.zone and MapArt(d.zone) ~= nil
	local legendH = (hasMap and #d.legend > 0) and 20 or 0
	local maxMapH = math.floor(wide / 1.5)
	-- The columns over every line and the line a fold could make (its gold an hour at most all of theirs).
	local sumPerh = 0
	for _, r in ipairs(all) do if r.kind == "item" then sumPerh = sumPerh + (r.perh or 0) end end
	local measured = {}
	for _, r in ipairs(all) do measured[#measured + 1] = r end
	measured[#measured + 1] = { kind = "more", icon = L.ICON.loot, name = ("%d more items"):format(#all), perh = sumPerh > 0 and sumPerh or nil }
	local cols, heads, nameRight = FitColumns(d, measured, W - PAD)
	d.cols, d.nameRight = cols, nameRight
	-- A name still too long for its room goes on two lines (never cut): a taller line.
	local function Height(r)
		r.wrap = NameX(r) + Measure(RowName(r), FONT.row) + 2 > nameRight
		return r.wrap and (ROW + 14) or ROW
	end
	local function TableH(list)
		local h = 20 + 16
		for _, r in ipairs(list) do h = h + Height(r) end
		return h
	end
	local function Fits(list)
		if hasMap then return bottom - y - legendH - 6 - TableH(list) - 6 >= MAP_MIN end
		return y + TableH(list) <= bottom
	end
	-- Every line when they fit; else the items that do (the marked one first) and one "N more items" line after them,
	-- before Money and Grey items.
	local rows, folded = all, {}
	if not Fits(all) then
		local items, extras, order = {}, {}, {}
		for _, r in ipairs(all) do if r.kind == "item" then items[#items + 1] = r else extras[#extras + 1] = r end end
		for _, r in ipairs(items) do if r.item == d.mark then order[#order + 1] = r end end
		for _, r in ipairs(items) do if r.item ~= d.mark then order[#order + 1] = r end end
		local function Fold(n)
			local keep = {}
			for i = 1, n do keep[order[i]] = true end
			local out, fold, perh = {}, {}, 0
			for _, r in ipairs(items) do
				if keep[r] then out[#out + 1] = r else fold[#fold + 1] = r perh = perh + (r.perh or 0) end
			end
			out[#out + 1] = { kind = "more", icon = L.ICON.loot, name = ("%d more item%s"):format(#fold, #fold == 1 and "" or "s"), perh = perh > 0 and perh or nil, folded = fold }
			for _, r in ipairs(extras) do out[#out + 1] = r end
			return out, fold
		end
		-- (never a single folded line: "1 more item" saves no room, so the first try folds two)
		local n = math.max(#order - 2, 0)
		rows, folded = Fold(n)
		while n > 0 and not Fits(rows) do
			n = n - 1
			rows, folded = Fold(n)
		end
	end
	d.shownRows, d.folded = rows, folded
	d.tableH = TableH(rows) -- (every shown line's wrap known)
	-- The map.
	local box = body.map
	if hasMap then
		box = MapBox(body)
		local mapH = math.min(maxMapH, bottom - y - legendH - 6 - TableH(rows) - 6)
		local w, h = DrawZone(box, d.zone, wide, mapH)
		box:ClearAllPoints()
		box:SetPoint("TOPLEFT", body, "TOPLEFT", math.floor((W - w) / 2), -y)
		box:Show()
		DrawPoints(box, d, w, h)
		local zoneName = d.zoneName or ""
		box.zone:SetText(zoneName)
		box.zone:SetWidth(math.min(Measure(zoneName, FONT.section) + 2, w - 12))
		box.zone:ClearAllPoints()
		box.zone:SetPoint("TOPLEFT", box.dots, "TOPLEFT", 6, -5)
		box.zone:Show()
		d.mapW, d.mapH = w, h
		y = y + h + 4
		-- The legend.
		body.legend = body.legend or {}
		if #d.legend > 0 then
			local x = PAD
			for _, item in ipairs(d.legend) do
				DotAt(item.color, x + 4, y + 9)
				local text = item.text .. " " .. T.Grey(tostring(item.count))
				local fs = Pooled(body.texts, body, FONT.row)
				x = x + DOT_W + Put(fs, body, text, x + DOT_W, y + 3) + 16
			end
			y = y + legendH
		end
	elseif box then
		box:Hide()
	end
	-- From here.
	local head = Pooled(body.texts, body, FONT.section, T.GOLD)
	local hw = Put(head, body, "From here", PAD, y + 2)
	body.rule = body.rule or body:CreateTexture(nil, "ARTWORK")
	body.rule:SetColorTexture(1, 1, 1, 1)
	if body.rule.SetGradient and CreateColor then
		body.rule:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.35), CreateColor(1, 0.82, 0, 0.05))
	end
	body.rule:SetHeight(1)
	body.rule:ClearAllPoints()
	body.rule:SetPoint("TOPLEFT", body, "TOPLEFT", PAD + hw + 6, -(y + 9))
	body.rule:SetPoint("RIGHT", body, "RIGHT", -PAD, 0)
	body.rule:Show()
	y = y + 20
	for c = 1, 4 do
		if cols[c] then Put(Pooled(body.texts, body, FONT.head, T.GREY), body, heads[c], cols[c].r, y, true) end
	end
	y = y + 16
	-- The rows (a highlight behind the marked item).
	body.rowFrames = body.rowFrames or {}
	for _, rf in ipairs(body.rowFrames) do rf:Hide() end
	d.markedRow = nil
	for i, r in ipairs(rows) do
		local rf = body.rowFrames[i]
		if not rf then
			rf = CreateFrame("Button", nil, body)
			rf:SetHeight(ROW)
			rf.mark = rf:CreateTexture(nil, "BACKGROUND")
			rf.mark:SetAllPoints()
			if not Look(rf.mark, "auctionhouse-ui-row-select") then rf.mark:SetColorTexture(0.2, 0.4, 1, 0.3) end
			rf.mark:SetBlendMode("ADD")
			rf.mark:SetAlpha(0.6)
			rf.hl = rf:CreateTexture(nil, "HIGHLIGHT")
			rf.hl:SetAllPoints()
			if not Look(rf.hl, "auctionhouse-ui-row-highlight") then rf.hl:SetColorTexture(1, 1, 1, 0.08) end
			rf.hl:SetBlendMode("ADD")
			rf:SetScript("OnEnter", Guard(function(self) P.RowTip(self, self.data) end))
			rf:SetScript("OnLeave", function(self) T.Hide(self) end)
			body.rowFrames[i] = rf
		end
		rf.data = r
		rf:ClearAllPoints()
		rf:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -(y - 2))
		rf:SetPoint("RIGHT", body, "RIGHT", -8, 0)
		local marked = r.kind == "item" and d.mark ~= nil and r.item == d.mark
		rf.mark:SetShown(marked)
		if marked then d.markedRow = i end
		rf:Show()
		IconAt(r.icon, PAD, y)
		if r.color then DotAt(r.color, PAD + ICON + ICON_GAP + 4, y + 8) end
		local nameFs = Pooled(body.texts, body, FONT.row)
		if r.wrap then
			nameFs:SetWordWrap(true)
			nameFs:SetMaxLines(2)
			nameFs:SetText(RowName(r))
			nameFs:SetWidth(nameRight - NameX(r))
			nameFs:ClearAllPoints()
			nameFs:SetPoint("TOPLEFT", body, "TOPLEFT", NameX(r), -(y + 2))
			nameFs:Show()
		else
			Put(nameFs, body, RowName(r), NameX(r), y + 2)
		end
		nameFs.isName = true
		local cells = { Cells(d, r) }
		for c = 1, 4 do
			if cols[c] and cells[c] then Put(Pooled(body.texts, body, FONT.row), body, cells[c], cols[c].r, y + 2, true) end
		end
		local h = r.wrap and (ROW + 14) or ROW
		rf:SetHeight(h)
		y = y + h
	end
	d.bottom = y
	-- The bar.
	local map = bar.map
	if not map then
		map = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
		map:SetSize(128, 22)
		map:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -2, 2)
		map:SetText("Show on map")
		map:SetScript("OnClick", Guard(function() P.OpenMap(P.mapZone) end))
		bar.map = map
	end
	P.mapZone = d.zone
	map:SetShown(P.ShowOnMap())
	map:SetEnabled(d.zone ~= nil)
	P.data = d
end

-- A From here line's tooltip: the item (its market), the folded items, what Money and Grey items are.
function P.RowTip(owner, r)
	if not r then return end
	if r.kind == "more" then
		local rows = {}
		for _, f in ipairs(r.folded or {}) do
			local amount, each = Cells(P.data or {}, f)
			rows[#rows + 1] = { T.Icon(f.icon, 16) .. " " .. f.name, amount or "", each }
		end
		return T.Show(owner, "ANCHOR_RIGHT", { title = r.name, sections = { { head = "From here", cols = { (P.data or {}).head or "", "Each" }, rows = rows } } })
	end
	if r.kind == "money" then
		return T.Show(owner, "ANCHOR_RIGHT", { title = T.Icon(r.icon, 16) .. " Money", sub = T.Grey("Coin from the corpses, each kill"),
			sections = { { head = "Per kill", rows = { { "Each", r.each and T.Coins(r.each) or T.Grey("-") }, { "Gold/hr", r.perh and ("~" .. T.Coins(r.perh)) or T.Grey("-") } } } } })
	end
	if r.kind == "grey" then
		return T.Show(owner, "ANCHOR_RIGHT", { title = T.Icon(r.icon, 16) .. " Grey items", sub = T.Grey(r.each and "At the vendor's price" or "Farm here to learn them") })
	end
	if r.kind == "other" then
		return T.Show(owner, "ANCHOR_RIGHT", { title = T.Icon(r.icon, 16) .. " Other items", sub = T.Grey("Rare drops under 1% each, at the vendor's price"),
			sections = { { head = "Per try", rows = { { "Each", T.Coins(r.each) }, { "Gold/hr", r.perh and ("~" .. T.Coins(r.perh)) or T.Grey("-") } } } } })
	end
	local market = T.Market(r.item)
	local d = P.data or {}
	local amount, _, perh = Cells(d, r)
	return T.Show(owner, "ANCHOR_RIGHT", { title = T.Icon(r.icon, 16) .. " " .. r.name, sections = {
		{ head = "Here", rows = { { d.head or "Chance", amount or T.Grey("-") }, { T.Icon(L.ICON.gold, 16) .. " Gold/hr", perh } } },
		{ head = "Market", rows = {
			{ "Each (AH - 5%)", r.each and T.Coins(r.each) or T.Grey("no price") },
			{ "Listed now", market and T.Listed(market.listed) or T.Grey("-") },
			{ "7 days", market and market.spark and { spark = market.spark } or T.Grey("-") },
		} } }, foot = T.ScanLine(market and market.at) or T.Grey("No AH scan yet") })
end

-- The place row again with the recorder's numbers of now (a Count, a delete, new loot): Lists.lua's own sum.
local function Fresh(prow)
	local Win = ns.FarmWindow
	local opts = Win.Options()
	local deps = L.Deps()
	opts.player = deps.player()
	local ok, row = pcall(L.PlaceRow, prow.place, opts.player, opts, deps, {})
	if ok and type(row) == "table" then return row end
	return prow
end

-- Opens the place of a window row: a place row, an item row (its best place, the item marked) or a search's source.
function P.ShowPlace(row, rowKey)
	local prow, mark = row, nil
	if row.at and row.item then prow, mark = row.at, row.item end
	if not (prow and prow.place) then return false end
	P.rowKey = rowKey or row.key
	local d0 = P.PlaceData(prow, mark)
	P.Present("place", (prow.key or "?") .. ":" .. tostring(mark), d0.title, function(body, bar, again)
		local d = again and P.PlaceData(Fresh(prow), mark) or d0
		DrawPlace(body, bar, d)
	end)
	return true
end

--------------------------------------------------------------------------------
-- The window's hooks
--------------------------------------------------------------------------------

local hooked = false
local function HookWindow()
	if hooked then return end
	local win = ns.FarmWindow.Frame()
	if not win then return end
	hooked = true
	-- The window's own Show on map (its foot): the chosen row's zone.
	if win.mapButton then
		win.mapButton:SetScript("OnClick", Guard(function() P.OpenMap(P.windowZone) end))
	end
end
P.HookWindow = HookWindow

-- Window.lua's hook: a row was chosen (layout: its layout key).
local function OnRowClick(row, layout)
	if type(row) ~= "table" then return end
	HookWindow()
	local win = ns.FarmWindow.Frame()
	local prow = (row.at and row.item) and row.at or row
	P.windowZone = prow and not prow.instance and prow.zone or nil
	if win and win.mapButton then win.mapButton:SetEnabled(P.windowZone ~= nil) end
	-- (a search's source with no place of its own - a chest, no zone known: nothing to show, an older panel goes)
	if not P.ShowPlace(row, row.key) then P.Close(false) end
end

-- Window.lua's hook at the start of every fill: History's list goes on another tab, the panel follows the choice.
local function OnFill(tab)
	if tab ~= "history" and ns.FarmHistory then ns.FarmHistory.Hide() end
	P.Sync()
end

if ns.FarmWindow then
	ns.FarmWindow.onRowClick = function(row, layout) Guard(OnRowClick)(row, layout) end
	ns.FarmWindow.onFill = function(tab) Guard(OnFill)(tab) end
end
