-- Find anything ("Find nearest" until 0.99.513; 0.99.116, map unify round 2: docs/mockups/map-unify/SPEC.md section 3, the mockup map-search.html; the
-- user's decision 8 of 2026-11-15): the nearest repair, flight master, trainer, inn ... without hovering over the map.
-- One panel, three ways in:
--   * the map's rail (Modules/Guide/MapRail.lua): its first button; the panel hangs beside it;
--   * a round button at the minimap's edge (the same spyglass), built only while the arrow is on (Map and arrow), the
--     panel left of the minimap at the top of the screen (0.99.117) - the map is not needed;
--   * the key binding "Find nearest" (Bindings.xml SPOOKIEUI_FINDNEAREST) and /spookie find [word] (also /find [word]:
--     no Blizzard or SpookieUI command uses /find - the live client's SLASH_ list, references/live/launch/constants.txt).
--
-- The panel (276 wide): Blizzard's SearchBoxTemplate field ("Find nearest"), eight chips (tiles 28: Blizzard's tracking
-- icons; Ammunition and Stable master for hunters, Bankers and Auction houses in their places for every other class),
-- then the rows, 30 high: the kind's icon 22, the name 12 white, the place 10 grey, the yards 11 at the right ("here"
-- under 30 yards, MapFindData.lua D.HERE; a zone you stand in is "here" too). What answers comes from MapFindData.lua.
-- A chip lists the nearest three of its kind and points the arrow at the nearest (the mockup's chip: one click to the
-- nearest repair); a typed word lists the same nearest three when it names a kind, then the places by name - nothing is
-- picked while typing; Enter picks the first row. 0.99.119 (docs/mockups/locked-quests/SPEC.md section 4): a word of 3
-- letters or more also lists quests by name under a gold Quests heading (Modules/Guide/LockedQuests.lua LQ.Search): the
-- grey pin with its lock (the yellow bang for a quest you can take now), the name, its pips where a place row has its
-- place, the yards to the next step; hover: the quest's card (LockedCard.lua) left of the panel; one click: the arrow to
-- the next step, moving on by itself (LQ.Guide). No answer: "Nothing by that name".
-- One click on a row: the arrow (and the route) lead there (Nav.SetTarget; with the arrow off one chat line says how
-- to turn it on, as a map pin's click does), and with SpookieUI Map's stitched map open the map glides there
-- (OpenMapAPI.ShowWorld at zone zoom, OpenMap's own glide). The name turns gold and the mark slides to the row. The
-- panel beside the rail stays open for another pick; Esc or its button closes it. The minimap's panel closes on a pick,
-- Esc, its door, a click elsewhere, and by itself once the pointer has left it (F.AWAY s) or never came (F.GRACE s).
--
-- Motion (SPEC section 6): rows update in place - kept rows stay, new ones fade in (120 ms), gone ones fade out (100),
-- moved ones glide (140); the mark slides 140 ms; the panel arrives from its button (MapRail.lua Rail.Arrive). Reduce
-- motion and combat: end states only (Rail.Animate).
-- Off = free: nothing is made when the file loads; the door at the first refresh with the arrow on, a panel when first
-- opened. The minimap's panel watches the pointer with an OnUpdate and GLOBAL_MOUSE_DOWN only while it is open.
--
-- 0.99.513, Find anything (the user 2026-12-13: "..." and
-- "search for items, monsters, NPCs, objects, anything"): a word of 3 letters or more also lists the world by name
-- (Modules/Guide/FindWorld.lua, Data/World.lua; under a gold "In the world" heading after the quests and the places a
-- word also names) - creatures, objects, herbs, veins, items by where they come from - five rows at most, each with the yards to its nearest place and, where it
-- has more than one in that zone, "55 places" under the yards. One click: every place of it is marked on the map (it
-- stays until taken off), the arrow leads to the nearest and the map glides there. Right-click on its row or on one
-- of its markers: off the map. The field empty: what is on the map now, under "On the map". The binding's and the
-- rail key's own names are the old ones (a saved key binding would be lost with them).

local _, ns = ...

local Nav = ns.Nav
local Kit = ns.NavKit
local Rail = ns.MapRail
local D = ns.MapFindData
local Guard = ns.Guard("find nearest")

local F = {}
ns.MapFind = F

local WIDTH, ROW_H, HEAD_H, LIST_TOP = 276, 30, 18, 80
local CHIP, CHIP_STEP = 28, 32
local SPYGLASS = "Interface\\Icons\\INV_Misc_Spyglass_03"
F.WIDTH, F.ROW_H, F.HEAD_H, F.LIST_TOP = WIDTH, ROW_H, HEAD_H, LIST_TOP
-- A chip points the arrow at the nearest at once (the approved mockup's chip); false: it only lists them.
F.CHIP_PICKS = true

local panels = {} -- "map" / "minimap" -> the panel object
local door -- the minimap's round button

--------------------------------------------------------------------------------
-- The map's glide (SpookieUI Map): to a place at zone zoom, or closer when the view is closer already
--------------------------------------------------------------------------------

local ZONE_ZOOM = 9 -- OpenMap's zoom of a zone (MapSurface.lua HOST_ZOOM)

-- The zoom at which a zone's map just fills the view (OpenMap's FitZoom, from its bridge's view and the zone's corners
-- on the stitched world); nil when it cannot be told. From there on OpenMap makes that zone the map underneath.
local function ZoneFit(api, bridge, zone)
	if type(zone) ~= "number" or type(api.WorldFromMap) ~= "function" or type(bridge.View) ~= "function" then return nil end
	local okView, u0, v0, u1, v1, zoom = pcall(bridge.View)
	local okA, au, av = pcall(api.WorldFromMap, zone, 0, 0)
	local okB, bu, bv = pcall(api.WorldFromMap, zone, 1, 1)
	if not (okView and okA and okB) then return nil end
	local function Num(...)
		for i = 1, select("#", ...) do if type((select(i, ...))) ~= "number" then return false end end
		return true
	end
	if not Num(u0, v0, u1, v1, zoom, au, av, bu, bv) then return nil end
	if not (bu > au and bv > av and u1 > u0 and v1 > v0 and zoom > 0) then return nil end
	-- (the view's size at zoom 1 is its size now times the zoom)
	return math.min((u1 - u0) * zoom / (bu - au), (v1 - v0) * zoom / (bv - av))
end

-- zone (optional, 2026-11-19): a zone the glide must end in as the map underneath - a quest in your log, so that
-- Blizzard's own pin for it lies under ours afterwards (NavigationMap.lua PassUpdate): at least as close as it fits.
-- cover (optional, 0.99.522): how much of the map's right side panels hide, in its units: the place ends in the middle
-- of what is left.
function F.Glide(place, zone, cover)
	if not (place and WorldMapFrame and WorldMapFrame:IsShown()) then return false end
	local surface = ns.MapSurface
	local bridge = surface and surface.Bridge and surface.Bridge()
	local api = rawget(_G, "OpenMapAPI")
	if not (bridge and type(api) == "table" and type(api.ShowWorld) == "function") then return false end
	-- (2026-11-20, plan F1: the bridge's own ShowWorld / GetView answer for SpookieUI Map's own view too; OpenMapAPI's
	-- answer for its usual map only)
	local show = type(bridge.ShowWorld) == "function" and bridge.ShowWorld or api.ShowWorld
	local getView = type(bridge.GetView) == "function" and bridge.GetView or api.GetView
	local c, north, west = Nav.PlaceWorldPosition(place)
	if not c then return false end
	local ok, u, v = pcall(bridge.FromYards, c, north, west)
	if not (ok and type(u) == "number" and type(v) == "number") then return false end
	local zoom = ZONE_ZOOM
	local fit = ZoneFit(api, bridge, zone)
	if fit and fit > zoom then zoom = fit end
	if type(getView) == "function" then
		local okView, _, _, now = pcall(getView)
		if okView and type(now) == "number" and now > zoom then zoom = now end
	end
	if cover and cover > 0 and type(bridge.View) == "function" then
		local okSpan, u0, _, u1, _, now = pcall(bridge.View)
		local canvas = WorldMapFrame.ScrollContainer or WorldMapFrame
		local width = ns.Plain(canvas:GetWidth(), "number") or 0
		if okSpan and type(u0) == "number" and type(u1) == "number" and type(now) == "number" and width > cover then
			u = u + (u1 - u0) * now / zoom * (cover / width) / 2
		end
	end
	local okGlide, glided = pcall(show, u, v, zoom)
	return okGlide and glided and true or false
end

-- A quest opened from the objective tracker (0.99.382; reports 20261204-054226 / 054244 / 054339: "..." - the map opened on
-- the whole zone with you and the quest a finger apart). When a quest's details open within OPENED seconds of the map
-- itself opening (the tracker's click does both), the view glides so that you and the quest's place both lie in it:
-- their middle, as close as holds the two with FIT_ROOM of the view between them and its edge, never closer than
-- FIT_MAX nor farther out than the whole zone; too far apart for that: the quest's place in the middle. Only with SpookieUI Map's own view (the glide is its ShowWorld); on
-- another continent than yours, or without a place for the quest, nothing happens. A quest picked in the list with
-- the map already open moves nothing: there you are looking at something.
local OPENED, FIT_ROOM, FIT_MAX = 0.6, 2.2, 60
local mapShownAt, showHooked
function F.WatchMapOpen()
	if showHooked or not WorldMapFrame then return end
	showHooked = true
	if WorldMapFrame:IsShown() then mapShownAt = GetTime() end -- (hooked as the map opens for the first time)
	WorldMapFrame:HookScript("OnShow", function() mapShownAt = GetTime() end)
end
-- The zoom and middle that hold two world points (pure: the view's size at zoom 1 and the two points).
function F.FitTwo(viewU, viewV, au, av, bu, bv)
	local spanU, spanV = math.abs(au - bu) * FIT_ROOM, math.abs(av - bv) * FIT_ROOM
	local zoom = FIT_MAX
	if spanU > 0 then zoom = math.min(zoom, viewU / spanU) end
	if spanV > 0 then zoom = math.min(zoom, viewV / spanV) end
	return (au + bu) / 2, (av + bv) / 2, zoom
end
function F.FitQuest(questID)
	if not (mapShownAt and GetTime() - mapShownAt <= OPENED) then return false end
	if not (WorldMapFrame and WorldMapFrame:IsShown()) then return false end
	local QF = ns.QuestFollow
	local place = QF and QF.PlaceFor and QF.PlaceFor(questID)
	local surface = ns.MapSurface
	local bridge = surface and surface.Bridge and surface.Bridge()
	local api = rawget(_G, "OpenMapAPI")
	if not (place and bridge and type(api) == "table" and type(api.ShowWorld) == "function" and type(bridge.View) == "function") then return false end
	local show = type(bridge.ShowWorld) == "function" and bridge.ShowWorld or api.ShowWorld
	local c, north, west = Nav.PlaceWorldPosition(place)
	local pc, pnorth, pwest = Nav.PlayerWorldPosition()
	if not (c and pc and c == pc) then return false end
	local okA, au, av = pcall(bridge.FromYards, c, north, west)
	local okB, bu, bv = pcall(bridge.FromYards, pc, pnorth, pwest)
	local okView, u0, v0, u1, v1, now = pcall(bridge.View)
	if not (okA and okB and okView) then return false end
	for _, v in ipairs({ au, av, bu, bv, u0, v0, u1, v1, now }) do if type(v) ~= "number" then return false end end
	if not (u1 > u0 and v1 > v0 and now > 0) then return false end
	local u, v, zoom = F.FitTwo((u1 - u0) * now, (v1 - v0) * now, au, av, bu, bv)
	-- (never farther out than the map already stands: the zone's own view holds both. 0.99.514, report 20261213-204144:
	-- from Orgrimmar a quest in Tanaris - the two do not fit, and their middle was shown: Dustwallow Marsh, where neither
	-- is. Then the quest's own place is the middle.)
	if zoom < now then u, v, zoom = au, av, now end
	local okGlide, glided = pcall(show, u, v, zoom)
	return okGlide and glided and true or false
end

--------------------------------------------------------------------------------
-- The panel
--------------------------------------------------------------------------------

local function Font(parent, object, size) return Rail.Font(parent, object, size) end

-- A row's icon: the kind's atlas or file; a square item icon trimmed at 20 (the mockup's .fi.sq).
local function RowIcon(icon, row)
	if Rail.SetLook(icon, row.atlas, row.file, 22) or not row.square then return end
	Rail.PixelSize(icon, 20, 20)
	icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
end

-- A world row's tooltip (0.99.513): the thing and what it is, where an item comes from (four lines at most), the zone
-- of its nearest place and what the map draws there, and what the clicks do.
local function WorldTip(row, e, frame)
	local W, hit, reach = ns.FindWorld, e.world, e.reach or {}
	GameTooltip:SetOwner(row, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -Rail.PANEL_GAP, -(LIST_TOP + (row.y or 0)))
	GameTooltip:AddLine(e.name, Rail.White())
	if e.farm then
		-- (0.99.522: the list and the prices are in its panel - here the best farm alone)
		local farm = e.farm
		GameTooltip:AddLine(W.SourceLine(farm.src, farm.name), Rail.White())
		if hit.kind == "i" then W.NeedLine(GameTooltip, hit.id) end
		if farm.where then GameTooltip:AddLine(farm.where, Rail.Grey()) end
		if farm.kind == "closed" then GameTooltip:AddLine("Not open yet", 1, 0.5, 0.25) end
		GameTooltip:AddLine("Click: price and farms", Rail.Green())
		if W.IsFound(hit.key) then GameTooltip:AddLine("Right-click: take it off the map", Rail.Grey()) end
		GameTooltip:Show()
		return
	end
	GameTooltip:AddLine(hit.title or W.KindWord(hit), Rail.Grey())
	if hit.kind == "i" then
		W.NeedLine(GameTooltip, hit.id)
		local shown = 0
		for _, src in ipairs(W.Sources(hit.id)) do
			local source = W.SourceHit(src)
			if source then
				shown = shown + 1
				if shown > 4 then GameTooltip:AddLine("and more", Rail.Grey()) break end
				GameTooltip:AddLine(W.SourceLine(src, source.name), Rail.White())
			end
		end
	end
	local where = D.Where(e)
	if where ~= "" then GameTooltip:AddLine(where, Rail.White()) end
	W.CountLines(GameTooltip, reach.count, reach.up, reach.minutes, nil)
	if reach.zones and reach.zones > 1 then GameTooltip:AddLine(("In %d zones"):format(reach.zones), Rail.Grey()) end
	GameTooltip:AddLine(hit.kind == "i" and "Click: price and places" or "Click: on the map, and guide me to the nearest", Rail.Green())
	if W.IsFound(hit.key) then GameTooltip:AddLine("Right-click: take it off the map", Rail.Grey()) end
	GameTooltip:Show()
end

local function Build(kind, parent, onEscape)
	local frame = CreateFrame("Frame", nil, parent)
	if kind == "map" then
		frame:SetFrameLevel(parent:GetFrameLevel() + 10)
	else
		frame:SetFrameStrata("HIGH")
	end
	frame:SetWidth(WIDTH)
	frame:SetHeight(LIST_TOP - 4)
	frame:EnableMouse(true)
	frame:SetClampedToScreen(true)
	frame:Hide()
	Rail.PanelArt(frame)
	local p = { frame = frame, kind = kind, rows = {}, pool = {}, query = nil, onEscape = onEscape }
	-- Esc: an item's panel first (MaterialPanel.lua), then this one
	local function Escape()
		if p.material and p.material.Shown() then p.material.Close() return end
		if p.onEscape then p.onEscape() end
	end
	-- the pointer is on this panel or an item's beside it
	function p.Over() return frame:IsMouseOver() or (p.material ~= nil and p.material.Shown() and p.material.frame:IsMouseOver()) or false end

	-- The field (Blizzard's SearchBoxTemplate; its left cap hangs 4 out: RestockLists.lua / Recipes.lua)
	local okBox, box = pcall(CreateFrame, "EditBox", nil, frame, "SearchBoxTemplate")
	if not okBox then box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate") end
	box:SetSize(WIDTH - 36 - 18, 20) -- (the panel's X at its right)
	box:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -12)
	box:SetAutoFocus(false)
	if box.Instructions then box.Instructions:SetText("Find anything") end
	box:HookScript("OnTextChanged", Guard(function(self, userInput)
		local text = ns.Plain(self:GetText(), "string") or ""
		-- (the field's own X empties it without the player's typing: the old word's answers stayed, report 20261214-042516;
		-- a chip empties it too, after setting its own query)
		if not userInput and not (text == "" and p.query and p.query.word) then return end
		p.Search(text, true)
	end))
	box:SetScript("OnEnterPressed", Guard(function(self)
		self:ClearFocus()
		for _, row in ipairs(p.order or {}) do
			if not row.head and not row.note then
				if p.Pick(row.key) ~= "panel" and p.onRowPick then p.onRowPick() end -- (as a row's click: the minimap's panel closes)
				break
			end
		end
	end))
	box:SetScript("OnEscapePressed", Guard(function(self)
		self:ClearFocus()
		Escape()
	end))
	p.box = box
	local x = Rail.CloseX(frame, function() if p.onEscape then p.onEscape() end end)
	x:ClearAllPoints()
	x:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -12) -- (level with the field)

	-- The chips
	p.chips = {}
	local function ChipTip(chip)
		Rail.TipLeft(chip, frame, Rail.PANEL_GAP)
		GameTooltip:AddLine("Nearest " .. chip.kind.label:lower(), Rail.White())
		GameTooltip:AddLine("Click: show the nearest", Rail.Green())
		GameTooltip:Show()
	end
	for i = 1, 8 do
		local chip = CreateFrame("Button", nil, frame)
		chip:SetSize(CHIP, CHIP)
		chip:SetPoint("TOPLEFT", frame, "TOPLEFT", 12 + (i - 1) * CHIP_STEP, -42)
		chip:RegisterForClicks("LeftButtonUp")
		local slot = chip:CreateTexture(nil, "BACKGROUND", nil, 1)
		slot:SetAllPoints()
		slot:SetColorTexture(0, 0, 0, 0.55)
		chip.edge = Rail.Edge(chip)
		chip.icon = chip:CreateTexture(nil, "ARTWORK")
		chip.icon:SetPoint("CENTER")
		local hl = chip:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
		hl:SetBlendMode("ADD")
		chip:SetScript("OnEnter", Guard(ChipTip))
		chip:SetScript("OnLeave", function() GameTooltip:Hide() end)
		chip:SetScript("OnClick", Guard(function(self) p.Chip(self.kind.key) end))
		p.chips[i] = chip
	end

	-- The list: rows, the Places heading, the mark under the picked row, a line when nothing answers
	local list = CreateFrame("Frame", nil, frame)
	list:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -LIST_TOP)
	list:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -LIST_TOP)
	list:SetHeight(1)
	p.list = list
	local mark = list:CreateTexture(nil, "BACKGROUND")
	mark:SetHeight(ROW_H)
	mark:SetPoint("LEFT", list, "LEFT", 0, 0)
	mark:SetPoint("RIGHT", list, "RIGHT", 0, 0)
	mark:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
	mark:SetBlendMode("ADD")
	mark:SetAlpha(0)
	mark:Hide()
	p.mark = mark
	-- the headings, one per text ("Quests", "Places": 0.99.119), each a gold word and a hairline to the right
	p.heads = {}
	local function Head(text)
		local h = p.heads[text]
		if h then return h end
		local fs = Font(list, "GameFontNormalSmall")
		fs:SetText(text)
		fs:Hide()
		local line = list:CreateTexture(nil, "ARTWORK")
		line:SetHeight(1)
		line:SetColorTexture(Rail.Gold())
		line:SetAlpha(0.25)
		line:Hide()
		h = { fs = fs, line = line }
		p.heads[text] = h
		return h
	end
	local placesHead = Head("Places")
	p.head, p.headLine = placesHead.fs, placesHead.line
	local empty = Font(list, "GameFontDisableSmall")
	empty:SetPoint("TOPLEFT", list, "TOPLEFT", 6, -4)
	empty:Hide()
	p.empty = empty
	-- a grey line in the list (Questie loaded: "Questie shows quests", MapFindData.lua)
	local note = Font(list, "GameFontDisableSmall")
	note:Hide()
	p.note = note
	p.notes = { note } -- (0.99.513: one per grey line of a list - "24 more: type more of the name" beside the quests' line)

	-- Rows
	local function RowTip(row)
		local e = row.entry
		if not e then return end
		if e.quest then
			-- a quest: its card, left of the panel and level with the row (Modules/Guide/LockedCard.lua)
			if ns.LockedCard then ns.LockedCard.ShowFor(row, e.quest, "find", frame) end
			return
		end
		if e.world then WorldTip(row, e, frame) return end
		GameTooltip:SetOwner(row, "ANCHOR_NONE")
		GameTooltip:ClearAllPoints()
		GameTooltip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -Rail.PANEL_GAP, -(LIST_TOP + (row.y or 0)))
		GameTooltip:AddLine(e.name, Rail.White())
		local where = D.Where(e)
		if where ~= "" then GameTooltip:AddLine(where, Rail.White()) end
		if e.place and e.place.note and e.place.note ~= e.name then GameTooltip:AddLine(e.place.note, Rail.Grey()) end
		GameTooltip:AddLine("Click: guide me", Rail.Green())
		GameTooltip:Show()
	end
	local function NewRow()
		local row = table.remove(p.pool)
		if row then return row end
		row = CreateFrame("Button", nil, list)
		row:SetHeight(ROW_H)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
		hl:SetBlendMode("ADD")
		hl:SetAlpha(0.6)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
		row.name = Font(row, "GameFontHighlight")
		row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 32, -3)
		row.name:SetWidth(WIDTH - 16 - 32 - 64)
		row.name:SetJustifyH("LEFT")
		row.name.cutWithTip = true -- "..." with the whole name in the row's tooltip (DESIGN.md "Columns in a list row")
		row.where = Font(row, "GameFontHighlightSmall")
		row.where:SetPoint("TOPLEFT", row, "TOPLEFT", 32, -17)
		row.where:SetWidth(WIDTH - 16 - 32 - 64)
		row.where:SetJustifyH("LEFT")
		row.where:SetTextColor(Rail.Grey())
		row.where.cutWithTip = true
		row.yards = Font(row, "GameFontHighlightSmall", 11)
		row.yards:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		row.yards:SetJustifyH("RIGHT")
		-- (0.99.513: a world row's markers in that zone, under its yards: "55 places")
		row.count = Font(row, "GameFontDisableSmall")
		row.count:SetPoint("RIGHT", row, "RIGHT", -6, -7)
		row.count:SetJustifyH("RIGHT")
		row:SetScript("OnEnter", Guard(RowTip))
		row:SetScript("OnLeave", function(self)
			GameTooltip:Hide()
			if ns.LockedCard then ns.LockedCard.Hide(self) end
		end)
		row:SetScript("OnClick", Guard(function(self, button)
			if not self.entry then return end
			if button == "RightButton" then
				-- (a thing on the map: off it; the list follows by itself, FindWorld.lua's OnChange)
				local world = self.entry.world
				if world and ns.FindWorld and ns.FindWorld.Unfind(world.key) then GameTooltip:Hide() end
				return
			end
			if p.Pick(self.entry.key) ~= "panel" and p.onRowPick then p.onRowPick() end
		end))
		return row
	end
	local function PlaceRow(row, y)
		row.y = y
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
		row:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -y)
	end
	-- A quest row (0.99.119, locked-quests SPEC section 4): the grey pin with its lock (the yellow bang for a quest you can
	-- take now), and its pips (7 x 7, 2 apart) where a place row has its place.
	local LQ = ns.LockedQuests
	local function QuestLook(row, e)
		row.icon:SetDesaturated(e.locked and true or false)
		local g = e.locked and (LQ and LQ.GREY or 0.82) or 1
		row.icon:SetVertexColor(g, g, g)
		if e.locked then
			if not row.lock then
				row.lock = row:CreateTexture(nil, "ARTWORK", nil, 2)
				row.lock:SetPoint("TOPLEFT", row.icon, "TOPLEFT", 17 * 22 / 30, -15 * 22 / 30)
			end
			Rail.SetLook(row.lock, LQ and LQ.LOCK or "worldquest-tracker-lock", LQ and LQ.LOCK_FILE)
			row.lock:SetSize(7, 9)
			row.lock:Show()
		elseif row.lock then
			row.lock:Hide()
		end
		local pips = LQ and LQ.Pips(e.n, e.d) or {}
		row.pips = row.pips or {}
		for i, done in ipairs(pips) do
			local t = row.pips[i]
			if not t then
				t = row:CreateTexture(nil, "ARTWORK")
				t:SetSize(7, 7)
				t:SetPoint("TOPLEFT", row, "TOPLEFT", 32 + (i - 1) * 9, -18)
				row.pips[i] = t
			end
			if ns.LockedCard then ns.LockedCard.Pip(t, done) end
			t:Show()
		end
		for i = #pips + 1, #row.pips do row.pips[i]:Hide() end
	end
	local function Fill(row, e)
		row.entry = e
		RowIcon(row.icon, e)
		row.name:SetText(e.name)
		if e.quest then
			row.where:SetText("")
			QuestLook(row, e)
		else
			row.icon:SetDesaturated(false)
			row.icon:SetVertexColor(1, 1, 1)
			if row.lock then row.lock:Hide() end
			for _, t in ipairs(row.pips or {}) do t:Hide() end
			row.where:SetText(D.Where(e))
		end
		local item = e.world and e.world.kind == "i"
		local copper = item and ns.MaterialPanel and ns.MaterialPanel.Price(e.world.item) or nil
		-- (0.99.522: an item's price where the others have their yards; its places only while they are on the map)
		row.yards:SetText(copper and ns.MaterialPanel.Short(copper) or not item and D.YardsText(e.yards) or "")
		local count = e.world and e.count and e.count > 1 and (not item or ns.FindWorld.IsFound(e.world.key)) and ("%d places"):format(e.count) or nil
		-- (0.99.514: on the map, its dots' colour before the number)
		local color = count and ns.FindWorld and ns.FindWorld.Color(e.world)
		row.count:SetText(count or "")
		if color and not row.dot then
			row.dot = row:CreateTexture(nil, "ARTWORK")
			row.dot:SetTexture(ns.Style.MEDIA .. "Map\\DotEdge.png")
			row.dot:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
			Rail.PixelSize(row.dot, 9, 9)
		end
		if row.dot then
			row.dot:SetShown(color ~= nil)
			if color then row.dot:SetVertexColor(color[1], color[2], color[3]) end
		end
		row.yards:ClearAllPoints()
		row.yards:SetPoint("RIGHT", row, "RIGHT", -6, count and 6 or 0)
	end
	local function Release(row)
		row:Hide()
		row:SetAlpha(1)
		row.entry, row.leaving = nil, nil
		p.pool[#p.pool + 1] = row
	end

	-- The picked row (the arrow's target among the rows, or the one just clicked): gold name, the mark under it.
	local function Paint()
		for _, row in pairs(p.rows) do
			if row.entry and row.entry.key == p.picked then row.name:SetTextColor(Rail.Gold()) else row.name:SetTextColor(Rail.White()) end
		end
	end
	local function MarkTo(animate)
		local row = p.picked and p.rows[p.picked]
		if not row then
			mark:Hide()
			mark:SetAlpha(0)
			p.markY = nil
			return
		end
		local to, from = row.y, p.markY
		p.markY = to
		mark:Show()
		if from == nil or not animate then
			mark:ClearAllPoints()
			mark:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -to)
			mark:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -to)
			mark:SetAlpha(0.55) -- (the first pick: the mark is there at once, never a fade from nowhere)
			return
		end
		mark:SetAlpha(0.55)
		Rail.Animate(mark, "y", 0.14, function(t)
			local y = from + (to - from) * t
			mark:ClearAllPoints()
			mark:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
			mark:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -y)
		end)
	end

	-- Lays the answers out in place: kept rows stay (or glide to their new place), new ones fade in, gone ones fade out.
	-- instant: everything at its end at once (the panel itself is arriving).
	local function Layout(entries, instant)
		p.order = entries
		local y, used, headsShown = 0, {}, {}
		local function Animate(owner, slot, duration, step, done, ease)
			if not instant then return Rail.Animate(owner, slot, duration, step, done, ease) end
			if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(owner, slot) end
			step(1)
			if done then done() end
		end
		local notesShown = 0
		for _, e in ipairs(entries) do
			if e.note then
				notesShown = notesShown + 1
				local line = p.notes[notesShown]
				if not line then
					line = Font(list, "GameFontDisableSmall")
					p.notes[notesShown] = line
				end
				line:SetText(e.note)
				line:ClearAllPoints()
				line:SetPoint("TOPLEFT", list, "TOPLEFT", 6, -(y + 4))
				line:Show()
				y = y + HEAD_H
			elseif e.head then
				local h = Head(e.head)
				local head, headLine = h.fs, h.line
				head:ClearAllPoints()
				head:SetPoint("TOPLEFT", list, "TOPLEFT", 6, -(y + 4))
				headLine:ClearAllPoints()
				-- (after the word, however long: "In the world", 0.99.513; never nearer than the 50 "Quests" and "Places" had)
				local wordWidth = ns.Plain(head:GetStringWidth(), "number") or 0
				headLine:SetPoint("TOPLEFT", list, "TOPLEFT", math.max(50, math.ceil(wordWidth) + 14), -(y + 10))
				headLine:SetPoint("TOPRIGHT", list, "TOPRIGHT", -6, -(y + 10))
				if not head:IsShown() then
					head:Show() headLine:Show()
					Animate(head, "alpha", 0.12, function(t) head:SetAlpha(t) headLine:SetAlpha(0.25 * t) end)
				end
				headsShown[e.head] = true
				y = y + HEAD_H
			else
				local row = p.rows[e.key]
				if row and row.leaving then row = nil end
				if not row then
					row = NewRow()
					p.rows[e.key] = row
					Fill(row, e)
					PlaceRow(row, y)
					row:SetAlpha(0)
					row:Show()
					Animate(row, "alpha", 0.12, function(t) row:SetAlpha(t) end)
				else
					Fill(row, e)
					local from = row.y
					if from ~= y then
						row.y = y
						local to = y
						Animate(row, "y", 0.14, function(t)
							local at = from + (to - from) * t
							row:ClearAllPoints()
							row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -at)
							row:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -at)
						end)
					end
				end
				used[e.key] = true
				y = y + ROW_H
			end
		end
		for i = notesShown + 1, #p.notes do p.notes[i]:Hide() end
		for text, h in pairs(p.heads) do
			if not headsShown[text] then h.fs:Hide() h.line:Hide() end
		end
		for key, row in pairs(p.rows) do
			if not used[key] then
				p.rows[key] = nil
				row.leaving = true
				if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(row, "y") end
				Animate(row, "alpha", 0.10, function(t) row:SetAlpha(1 - t) end, function() Release(row) end, Rail.EaseIn)
			end
		end
		-- an item's panel stays while its row does
		local open = p.material and p.material.Key()
		if open and not used[open] then p.material.Close() open = nil end
		-- the picked row: the arrow's target when it is among them
		local target = Nav.GetTarget and Nav.GetTarget()
		p.picked = nil
		if target and Nav.SamePlace then
			for _, e in ipairs(entries) do
				if not e.head and e.place and Nav.SamePlace(e.place, target) then p.picked = e.key break end
			end
		end
		p.picked = open or p.picked
		Paint()
		MarkTo(not instant)
		local textEmpty
		if #entries == 0 and p.query then textEmpty = p.noPosition and "No position here" or "Nothing by that name" end
		empty:SetText(textEmpty or "")
		empty:SetShown(textEmpty ~= nil)
		if textEmpty then y = 20 end
		list:SetHeight(math.max(1, y))
		frame:SetHeight(y > 0 and (LIST_TOP + y + 10) or (LIST_TOP - 4))
		p.height = frame:GetHeight()
	end

	-- The answers for the query now, laid out.
	function p.Update(instant)
		local from = D.From()
		p.noPosition = from == nil
		local entries
		if p.query then entries = from and D.Query(p.query, from) or {}
		else entries = D.FoundRows(from) end -- (0.99.513: the field empty - what is on the map)
		Layout(entries, instant)
		return entries
	end

	local function PaintChips()
		local keys = D.Chips()
		for i, chip in ipairs(p.chips) do
			local kindKey = keys[i]
			local kind = D.KINDS[kindKey]
			if chip.kind ~= kind then
				chip.kind = kind
				Rail.SetLook(chip.icon, kind.atlas, kind.file, 22)
			end
			local on = p.query and p.query.chip == kindKey
			local c = on and Rail.EDGE_ON or Rail.EDGE_OFF
			Rail.EdgeColor(chip.edge, c[1], c[2], c[3])
			chip.icon:SetAlpha(on and 1 or 0.9)
		end
	end

	-- A chip: the nearest three of its kind (and the arrow at the nearest, F.CHIP_PICKS); the field shows what is listed.
	function p.Chip(key)
		local kind = D.KINDS[key]
		if not kind then return end
		p.query = { chip = key }
		box:SetText("")
		box:ClearFocus()
		if box.Instructions then box.Instructions:SetText("Nearest " .. kind.label:lower()) end
		PaintChips()
		local entries = p.Update(false)
		if F.CHIP_PICKS and entries[1] and not entries[1].head then p.Pick(entries[1].key) end
	end

	-- A typed word (typed: from the field itself; else the field is set to it too).
	function p.Search(text, typed)
		if not typed then box:SetText(text or "") end
		local word = D.Clean(text)
		p.query = word ~= "" and { word = word } or nil
		if box.Instructions then box.Instructions:SetText("Find anything") end
		PaintChips()
		p.Update(false)
	end

	-- One click on a row: the arrow there (or how to turn it on), the stitched map glides there, the mark slides to it.
	function p.Pick(key)
		local row = p.rows[key]
		local e = row and row.entry
		if not (e and e.place) then return end
		local db = Kit.DB()
		if e.world and e.world.kind == "i" and ns.MaterialPanel then
			-- an item: its price and its farms in a panel beside this one (0.99.522); the same row again closes it
			GameTooltip:Hide()
			ns.MaterialPanel.For(p).Open(e)
			p.picked = p.material.Key()
			Paint()
			MarkTo(true)
			p.lastPick = e
			return "panel"
		end
		if p.material and p.material.Shown() then p.material.Close() end
		if e.world and ns.FindWorld then
			-- a thing of the world: every place of it on the map, then the arrow to the nearest as any row's (one chat
			-- line says how many when the map is not open to show them)
			local isNew = ns.FindWorld.Find(e.world.key)
			local total = e.reach and e.reach.total or 0
			if isNew and total > 1 and not (WorldMapFrame and WorldMapFrame:IsShown()) then
				ns.Print(("%s: %d places on the map."):format(e.name, total))
			end
		end
		if e.quest and ns.LockedQuests then
			-- a quest: the arrow to its next step, and on by itself after each step (LockedQuests.lua LQ.Guide)
			ns.LockedQuests.Guide(e.quest)
		elseif db and db.arrow then
			Nav.SetTarget(e.place)
		else
			ns.Print(Nav.ArrowOffText(e.place.title or e.name))
		end
		F.Glide(e.place)
		p.picked = key
		Paint()
		MarkTo(true)
		p.lastPick = e
	end

	-- The arrow to a place of an item's panel (or how to turn the arrow on).
	function p.GuideTo(place, title)
		local db = Kit.DB()
		if db and db.arrow then Nav.SetTarget(place) else ns.Print(Nav.ArrowOffText(place.title or title)) end
	end

	-- Opened: the chips for this character, the answers from where you stand now, in place and without motion.
	function p.OnOpen()
		-- the quests by name answer from a fresh read of your quests (LockedQuests.lua LQ.Fresh)
		if ns.LockedQuests and ns.LockedQuests.Fresh then ns.LockedQuests.Fresh() end
		PaintChips()
		p.Update(true)
		if not InCombatLockdown() then Rail.Keys(frame, Escape) end
	end
	function p.OnClose()
		box:ClearFocus()
		GameTooltip:Hide()
		if ns.LockedCard then ns.LockedCard.Hide() end
	end
	function p.Focus() box:SetFocus() end
	function p.HasFocus() return box:HasFocus() and true or false end
	function p.Rows() return p.rows end
	return p
end

-- The panel of a host: "map" (beside the rail's button, MapRail.lua builds it through here) or "minimap" (under the
-- minimap). onEscape: how its host closes it.
function F.Panel(kind, parent, onEscape)
	if panels[kind] then return panels[kind] end
	if not parent then return nil end
	local p = Build(kind, parent, onEscape)
	panels[kind] = p
	return p
end

--------------------------------------------------------------------------------
-- The minimap's door: one round button at the minimap's edge, the panel under the minimap
--------------------------------------------------------------------------------

-- At the minimap's lower left; never on SpookieUI's own minimap button (UI/Launchers.lua, dragged round the edge from
-- 215 degrees): 34 degrees past it, on the side away from it.
local DOOR_ANGLE, DOOR_GAP = 240, 34
function F.DoorAngle()
	local angle = DOOR_ANGLE
	local launchers = ns.GetDB and ns.GetDB("launchers")
	local theirs = launchers and launchers.minimapShown ~= false and tonumber(launchers.minimapAngle)
	if theirs then
		local diff = ((angle - theirs + 180) % 360) - 180
		if math.abs(diff) < DOOR_GAP then angle = theirs + (diff >= 0 and DOOR_GAP or -DOOR_GAP) end
	end
	return angle
end

local function PlaceDoor()
	if not (door and Minimap) then return end
	local angle = math.rad(F.DoorAngle())
	local w, h = ns.Plain(Minimap:GetWidth(), "number") or 140, ns.Plain(Minimap:GetHeight(), "number") or 140
	local radius = math.max(w, h) / 2 + 8
	door:ClearAllPoints()
	door:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

-- 0.99.117 (the user's screenshot 2026-11-15: under the minimap it covered the quest tracker and reached the action
-- bars): left of the minimap, its top at the minimap's top - where your buffs and debuffs sit, clear of the tracker and
-- the bars - held on the screen. It slides in from the minimap's side (8 units, with its alpha, Rail.Arrive: at once
-- with Reduce motion). It closes by itself, fading out: AWAY seconds after the pointer left it, or GRACE seconds after
-- it opened when the pointer never came; never while the pointer is on it or you type in it. A pick on a row, Esc, the
-- door and a click elsewhere close it at once.
local minimapOpen = false
local MINIMAP_GAP, ARRIVE_DX = 14, 8
F.AWAY, F.GRACE = 4, 8
local function MinimapPlace(dx, dy)
	local p = panels.minimap
	if not p then return end
	p.frame:ClearAllPoints()
	p.frame:SetPoint("TOPRIGHT", Minimap, "TOPLEFT", -MINIMAP_GAP + (dx or 0), dy or 0)
end

-- The panel's watch while it is open (its own OnUpdate, only then): the pointer, the field's focus and the times.
local function Watch(frame, elapsed)
	local p = panels.minimap
	if not (p and minimapOpen) then frame:SetScript("OnUpdate", nil) return end
	local over = p.Over() or (door and door:IsMouseOver()) or (p.HasFocus and p.HasFocus())
	p.openFor = (p.openFor or 0) + elapsed
	if over then
		p.entered, p.awayFor = true, 0
		return
	end
	p.awayFor = (p.awayFor or 0) + elapsed
	if (p.entered and p.awayFor >= F.AWAY) or (not p.entered and p.openFor >= F.GRACE) then F.CloseMinimap() end
end
local GuardedWatch = Guard(Watch)

-- A click anywhere else closes it (GLOBAL_MOUSE_DOWN: registered only while it is open; its frame made at the first open).
local clicks
local function Clicks()
	if clicks then return clicks end
	clicks = CreateFrame("Frame")
	clicks:SetScript("OnEvent", Guard(function()
		local p = panels.minimap
		if not (p and minimapOpen) then clicks:UnregisterAllEvents() return end
		-- (the press that opened it - Find nearest bound to a mouse button - comes in the frame it opened: not a click elsewhere)
		if clicks.openFrame then return end
		if p.Over() or (door and door:IsMouseOver()) then return end
		F.CloseMinimap()
	end))
	return clicks
end

function F.CloseMinimap(instant)
	local p = panels.minimap
	if not (p and minimapOpen) then return end
	minimapOpen = false
	if clicks then clicks:UnregisterAllEvents() end
	p.frame:SetScript("OnUpdate", nil)
	if door then Rail.Glow(door, false) end
	p.OnClose()
	if instant then Rail.Snap(p.frame, MinimapPlace) else Rail.Leave(p.frame, MinimapPlace, ARRIVE_DX / 2, 0) end
end

-- The panel beside the minimap, from the door's side. Works without the door too (the key binding).
function F.OpenMinimap()
	if not Minimap then return nil end
	local p = F.Panel("minimap", UIParent, function() F.CloseMinimap() end)
	if minimapOpen then return p end
	minimapOpen = true
	p.frame:SetClampedToScreen(true)
	p.onRowPick = function() F.CloseMinimap() end
	p.openFor, p.awayFor, p.entered = 0, 0, false
	if door then Rail.Glow(door, true) end
	if door and GameTooltip:IsOwned(door) then GameTooltip:Hide() end
	p.OnOpen()
	Rail.Arrive(p.frame, MinimapPlace, ARRIVE_DX, 0)
	p.frame:SetScript("OnUpdate", GuardedWatch)
	if C_EventUtils.IsEventValid("GLOBAL_MOUSE_DOWN") then
		local c = Clicks()
		c.openFrame = true
		C_Timer.After(0, function() c.openFrame = nil end)
		c:RegisterEvent("GLOBAL_MOUSE_DOWN")
	end
	return p
end

function F.ToggleMinimap()
	if minimapOpen then F.CloseMinimap() else F.OpenMinimap() end
end

local function BuildDoor()
	if door or not Minimap then return end
	-- Unnamed: some UIs sweep named minimap children into a flyout (rulebook section 8).
	door = Rail.RoundButton(Minimap, { file = SPYGLASS })
	door:SetFrameStrata("MEDIUM")
	door:SetFrameLevel(8)
	door:SetScript("OnEnter", Guard(function(self)
		Rail.Glow(self, true)
		if minimapOpen then return end
		GameTooltip:SetOwner(self, "ANCHOR_NONE")
		GameTooltip:SetPoint("TOPRIGHT", self, "BOTTOMLEFT", 0, 0)
		GameTooltip:AddLine("Find anything", Rail.White())
		GameTooltip:AddLine("Places, creatures, objects, items and quests by name. The nearest first.", Rail.White())
		GameTooltip:AddLine("Click: find", Rail.Green())
		GameTooltip:Show()
	end))
	door:SetScript("OnLeave", function(self)
		if not minimapOpen then Rail.Glow(self, false) end
		GameTooltip:Hide()
	end)
	door:SetScript("OnClick", Guard(function() GameTooltip:Hide() F.ToggleMinimap() end))
	PlaceDoor()
end

-- Map and arrow's refresh (Navigation.lua) and the rail's build: the door while the arrow is on, gone with it.
function F.Refresh(db)
	local want = type(db) == "table" and db.arrow == true
	if want and not door then BuildDoor() end
	if door then
		door:SetShown(want)
		if want then PlaceDoor() end
	end
	if not want then F.CloseMinimap(true) end
end

--------------------------------------------------------------------------------
-- The key binding and the slash commands
--------------------------------------------------------------------------------

-- The panel where it fits: beside the rail while the world map is open, else under the minimap.
local function OpenWhere()
	local rail = ns.MapRail
	local b = Nav.RailButton and Nav.RailButton("find")
	if WorldMapFrame and WorldMapFrame:IsShown() and b and b:IsVisible() and rail then
		return rail.Open("find")
	end
	return F.OpenMinimap()
end

-- The binding: open (the field ready for a word) or close again.
function F.Toggle()
	local rail = ns.MapRail
	if rail and rail.OpenKey and rail.OpenKey() == "find" then rail.Close() return end
	if minimapOpen then F.CloseMinimap() return end
	local p = OpenWhere()
	if p then p.Focus() end
end

-- /spookie find [word], /find [word]: the panel open, searching the word when one is given.
function F.Command(rest)
	local word = D.Clean(rest)
	local p = OpenWhere()
	if not p then return end
	if word ~= "" then
		local kinds = D.KINDS[word] and { D.KINDS[word] } or nil
		if kinds then p.Chip(word) else p.Search(word) end
	else
		p.Focus()
	end
end

BINDING_NAME_SPOOKIEUI_FINDNEAREST = "Find anything" -- (the binding's own name stays: a saved key would be lost with it)
function SpookieUI_FindNearest()
	Guard(F.Toggle)()
end

ns.Slash.Register("find", function(rest) Guard(F.Command)(rest) end, "Find anything: the nearest repair, trainer, inn ..., or a creature, object or item by name", "[word]")

-- What is on the map changed (a row's click, a marker's right-click): an open panel lists it again.
if ns.FindWorld and ns.FindWorld.OnChange then
	ns.FindWorld.OnChange(Guard(function()
		for _, p in pairs(panels) do
			if p.frame:IsShown() then p.Update(false) end
		end
	end))
end

-- /spookie mapsafe [part on|off]: the map safe mode's switches (MapSurface.lua). Without words: what is off now.
local function MapSafe(rest)
	local Surface = ns.MapSurface
	local safe = Surface.Safe()
	local part, value = (rest or ""):lower():match("^%s*(%S*)%s*(%S*)")
	local known = { all = true, city = true, trace = true }
	for _, p in ipairs(Surface.SAFE_PARTS) do known[p] = true end
	known.ownframe = true -- (not a part: SpookieUI Map's own view, off until chosen; MapSurface.lua OwnFrameOn, read at the map's start)
	if part ~= "" and known[part] then
		local on = value ~= "off" and value ~= "0"
		if part == "ownframe" then Surface.SetOwnFrame(on) elseif part == "city" then safe[part] = on else safe[part] = on or nil end
		if part == "trace" and on then ns.Print("map safe mode: trace on. Type /chatlog, open the map; after a crash the last 'map ...' line in Logs\\WoWChatLog.txt names the step.") end
	elseif part ~= "" then
		ns.Print("map safe mode: parts are " .. table.concat(Surface.SAFE_PARTS, ", ") .. ", all, city, trace; ownframe on|off")
		return
	end
	local off = {}
	for _, p in ipairs(Surface.SAFE_PARTS) do if safe.all or safe[p] then off[#off + 1] = p end end
	ns.Print(("map safe mode: off everywhere: %s; all new parts off inside cities: %s; trace %s; own frame %s. /reload after a change."):format(
		#off > 0 and table.concat(off, ", ") or "none", safe.city == true and "yes" or "no", safe.trace and "on" or "off",
		Surface.OwnFrameOn() and "on" or "off"))
end
ns.Slash.Register("mapsafe", function(rest) Guard(MapSafe)(rest) end, "Map safe mode: switch parts of the map off", "[part on|off]")
SLASH_SPOOKIEUIFIND1 = "/find"
SlashCmdList["SPOOKIEUIFIND"] = function(msg) Guard(F.Command)(msg) end

--------------------------------------------------------------------------------
-- For docs/harness/maprail.lua
--------------------------------------------------------------------------------

function F.StateForTest() return { door = door, panels = panels, minimapOpen = minimapOpen } end
function F.ForgetPanelForTest(kind)
	local p = panels[kind]
	if p then p.frame:Hide() end
	panels[kind] = nil
	if kind == "minimap" then minimapOpen = false end
end
function F.ForgetDoorForTest()
	if door then door:Hide() end
	door = nil
	F.ForgetPanelForTest("minimap")
end
