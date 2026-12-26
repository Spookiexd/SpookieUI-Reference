-- The map surface (0.99.108; v2 0.99.116): where SpookieUI's markers and its route line are drawn on the world map.
--
-- Why: until 0.99.107 everything of ours was a child of Blizzard's canvas (WorldMapFrame.ScrollContainer.Child). The
-- canvas is rescaled on every frame of a zoom (Blizzard's own smooth zoom, and OpenMap's on every frame), so every pin
-- had to be counter-sized in Lua, drawn again on every 12 % of zoom and on every map change.
--
-- How (the method OpenMap uses for its own icons, Map/Stitch.lua "Pin sets", MIT; no code of it is taken here):
--   * a holder of ours on the scroll container (the map's view), never scaled: a pin or a line piece on it is in
--     screen units, so it keeps its size on screen by construction and nothing is resized in Lua while the canvas zooms;
--   * each pin or piece hangs from an anchor; the engine moves the anchor with the map and the pin with the anchor: a
--     zoom or a pan costs no Lua per pin;
--   * the holder clips its children to the view, as the scroll frame clips the canvas.
-- Nothing of Blizzard's is written, hooked or re-anchored: the holder is a frame of ours created with the scroll
-- container as its parent, at our overlay's frame level (Blizzard's dig-site band, read once, as before).
--
-- The anchors (v2, data-sources/out/map-unify-2026-11-15.md section 9 A1). Three modes, set with each host:
--   "world"    SpookieUI Map's stitched map shows (OpenMapAPI.IsStitched and its bridge OpenMapAPI.Spookie, our own file
--              in that folder): every anchor is a hidden texture on OpenMap's world root, placed once in world units.
--              OpenMap scales that root to the map underneath (the host), so a host change or an open moves nothing of
--              ours and blanks nothing: the user's "...";
--   "stitched" the real OpenMap (no bridge of ours): anchors on our canvas overlay in the host's canvas units, placed
--              again on every host change (blank for that frame), points past the host's rectangle through
--              OpenMapAPI.CanvasFromWorldPos;
--   "canvas"   Blizzard's map alone: the host's own map fractions (C_Map), as before.
-- Every OpenMap call is guarded: the addon may be missing, older or broken.
--
-- Bands (v2, the user's decision 2 of 2026-11-15; three since 0.99.124): child frames of the holder. "always" holds
-- flight masters, dungeon entrances, boats and zeppelins, quests ready to turn in, what you track and the arrow's
-- target; "zone" holds quests in progress, quest givers, locked quests, rares, books, bag steps and beasts; "close"
-- holds the services (innkeepers, vendors, trainers, mail, bank, auction house), spirit healers and the hidden ways
-- between zones. A band's alpha follows the zoom only (OpenMap's view zoom: smoothstep over its fade; on Blizzard's map
-- a zoom for the host's type with a 200 ms tween), every frame, also in combat: it is the zoom, not an animation.
-- Hidden under 0.02 (a shown frame at alpha 0 still costs layout and takes the mouse); its pins take no mouse under 0.5.
-- 0.99.124 (the user's second video, 2026-11-15, safe mode off, 0:22 and 0:50): with one zone band from zoom 3 to
-- 4.5, a view of three or four zones at once (Ashenvale, the Barrens and Winterspring; Wetlands and Dun Morogh) carried
-- every service and trainer of all of them - a carpet of icons. A zone fits the view at about OpenMap zoom 9 (a large
-- one 6, a small one 12): quests now come in from 5 to 7 (one or two zones in view), services from 9 to 13 (one zone,
-- or a city's quarter).
--
-- Nothing is registered with OpenMap: the map's own OnUpdate (NavigationMap.lua) reads the view each frame it is open,
-- so with every map feature off nothing here runs or listens.
--
-- The own view (2026-11-20, plan F1: docs/plans/2026-11-20-map-own-frame.md). SpookieUI Map draws its map on a frame of
-- its own over Blizzard's (its Map/PadView.lua, for a player who chose it: OwnFrameOn below): Blizzard's canvas
-- stays where Blizzard put it, see-through and unmoved, so its scale and scroll say nothing of what is seen. While the
-- bridge says the own frame is wanted (OpenMapAPI.Spookie.OwnFrameWanted) the "canvas" this file answers for is the
-- stitched world itself, in world units (W x H): Scale is the own view's px per world unit, Scroll its top left, a
-- world point lands at u * W, v * H, and the zones in view are read off the world directly. Every caller
-- (NavigationMap.lua, RouteLine.lua, LogQuests.lua) works on that virtual canvas unchanged; pins hang from world
-- anchors (mode "world") on the own view's world root. The canvas alpha (0 under the own view) is not followed.

local _, ns = ...

local Surface = { stats = { anchors = 0, worldAnchors = 0, reach = 0, openMapErrors = 0 } }
ns.MapSurface = Surface

-- (2026-11-20, plan F1) SpookieUI's capability, read by SpookieUI Map's bridge (version 4, ns.SpookieDecideOwnFrame) as its
-- map module starts: this SpookieUI draws its markers on the map's own view (the virtual canvas below). An older
-- SpookieUI has no such global, and the map then keeps its old setup, SpookieUI's pins on Blizzard's map.
-- Core.lua calls this at ADDON_LOADED (saved variables loaded), before the map module starts and its bridge reads the global.
--
-- THE SWITCH (2026-12-17, SpookieUI Map 1.3.0): one setting, SpookieUIDB.mapSafe.ownframe. true: the own view. Unset or
-- false, the default: OpenMap's usual map, which drives Blizzard's own canvas; its window can be moved and sized, but the
-- game can block the map's opening in battlegrounds and dungeons ("Interface action failed"). Set on the Map page (Map
-- window) or with "/spookie mapsafe ownframe on|off"; read once at login. To make the own view everyone's default, once it
-- has been seen to cure that in the game: `== true` below to `~= false`, nothing else.
function Surface.OwnFrameOn()
	local safe = type(SpookieUIDB) == "table" and type(SpookieUIDB.mapSafe) == "table" and SpookieUIDB.mapSafe or nil
	if safe and safe.all then return false end
	return (safe and safe.ownframe) == true
end
-- (chosen while map safe mode's "all" is typed, which holds it back: "all" becomes its parts, each still off, and the
-- choice stands - before, the Map page took the choice, offered a reload and fell back)
function Surface.SetOwnFrame(on)
	local safe = Surface.Safe()
	safe.ownframe = on and true or false
	if on and safe.all then
		for _, part in ipairs(Surface.SAFE_PARTS) do safe[part] = true end
		safe.all = nil
	end
end
function Surface.AnnounceOwnFrame()
	SpookieUI_MapOwnFrame = Surface.OwnFrameOn() and 1 or nil
end

local holder, overlay

Surface.ZONE_FADE = { 5, 7 }    -- the zone band comes in (one or two zones in view)
Surface.CLOSE_FADE = { 9, 13 }  -- the close band comes in (one zone in view, or less)
Surface.FADES = { zone = Surface.ZONE_FADE, close = Surface.CLOSE_FADE }
Surface.BANDS = { "always", "zone", "close" }
Surface.REACH_MARGIN = 0.5 -- (pin engine stage 2: half a view on each side is asked ahead, so a pan lands on pins already there; 0.25 before)
Surface.ZONE_ASK = 4.2          -- from this zoom the zones in view are asked too (a little before the zone band shows)
Surface.SPREAD_FROM = 5         -- under this zoom pins that lie on each other stack (still); from it on nothing merges
local HOST_ZOOM = { [0] = 1, [1] = 1, [2] = 2.2, [3] = 14 } -- Blizzard's map: a zoom for the host's type (4+: 30; a zone shows every band)
local BAND_TWEEN = 0.2

-- The own view (header): SpookieUI Map's bridge when it has one (version 4), and whether the own frame is wanted. Read on
-- every call (rawget and one pcall, no table): the map module may load or fail to build its view at any time.
local function OwnBridge()
	local api = rawget(_G, "OpenMapAPI")
	local spookie = type(api) == "table" and rawget(api, "Spookie")
	if type(spookie) ~= "table" or type(spookie.OwnFrameWanted) ~= "function" or type(spookie.ViewState) ~= "function" then return nil end
	return spookie
end
function Surface.OwnWanted()
	local spookie = OwnBridge()
	if not spookie then return false end
	local ok, wanted = pcall(spookie.OwnFrameWanted)
	return ok and wanted == true
end

-- The holder on the map's view: built with the overlay (Nav's BuildOverlay), never before something of ours is wanted.
function Surface.Build(over)
	if holder then return holder end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	if not (over and sc) then return nil end
	overlay = over
	holder = CreateFrame("Frame", nil, sc)
	holder:SetAllPoints(sc)
	holder:SetFrameLevel(over:GetFrameLevel())
	holder:SetClipsChildren(true)
	Surface.holder = holder
	-- The bands: the pins' parents (their own frame levels are set absolutely, Nav.MapLevel).
	Surface.band = {}
	for _, name in ipairs(Surface.BANDS) do
		local band = CreateFrame("Frame", nil, holder)
		band:SetAllPoints()
		band:SetFrameLevel(over:GetFrameLevel())
		band.alpha, band.mouse = 1, true
		Surface.band[name] = band
	end
	return holder
end

-- The holder's alpha: 0 while blank (a map change in the canvas modes, until the next drawing places the anchors on the
-- new canvas), else the canvas's own alpha. OpenMap's controller view (Map/PadView.lua) sets the canvas to alpha 0 and
-- draws a map of its own under it; the holder beside the canvas follows it here. Only our frame is written, and only
-- when the value changes.
Surface.blank, Surface.mapAlpha = false, 1
local function ApplyAlpha()
	local a = Surface.blank and 0 or Surface.mapAlpha
	if holder and a ~= Surface.shownAlpha then
		Surface.shownAlpha = a
		holder:SetAlpha(a)
	end
end
function Surface.Blank(on)
	Surface.blank = on and true or false
	ApplyAlpha()
end
-- The canvas's alpha now (a plain read each frame the map is open); true when the surface went from seen to unseen or
-- back (its pins then take the mouse or not).
local levelStamp = 0
function Surface.FollowCanvas(alpha)
	-- (the own view: the canvas is see-through under it by design, and our pins are on top of the own view)
	if Surface.OwnWanted() then
		alpha = 1
		-- (it went up over pin levels another addon put in: drawn again as for a new host, our markers over its art)
		local spookie = OwnBridge()
		local ok, stamp = pcall(spookie.OwnViewLevels or function() return 0 end)
		if ok and stamp ~= levelStamp then
			levelStamp = stamp
			if Surface.own then Surface.ownWanted = false end
		end
	end
	if type(alpha) ~= "number" or alpha == Surface.mapAlpha then return false end
	local was = Surface.mapAlpha > 0
	Surface.mapAlpha = alpha
	ApplyAlpha()
	return (alpha > 0) ~= was
end
-- The pins take no mouse while the canvas is see-through: nothing of ours is there to point at.
function Surface.MouseOff() return Surface.mapAlpha <= 0 end

-- A canvas anchor: a hidden texture on the overlay (hidden: laid out when something hangs from it, never drawn). A pin
-- or a line piece keeps its own for good, pooled with it.
function Surface.Anchor()
	local a = overlay:CreateTexture(nil, "BACKGROUND")
	a:SetSize(0.01, 0.01)
	a:Hide()
	Surface.stats.anchors = Surface.stats.anchors + 1
	return a
end

-- Puts a canvas anchor at a canvas point (canvas units from the canvas's top left, y down).
local function Finite(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end
Surface.Finite = Finite

-- The own view now: u, v (its centre, world normalized), zoom, px (screen units per world unit), w, h (its size), W, H
-- (the world's size, world units); nil while the own frame is not wanted or its view has not opened yet.
function Surface.OwnState()
	local spookie = OwnBridge()
	if not spookie then return nil end
	local okW, wanted = pcall(spookie.OwnFrameWanted)
	if not (okW and wanted == true) then return nil end
	local ok, u, v, zoom, px, w, h, W, H = pcall(spookie.ViewState)
	if not ok then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
	if not (Finite(u) and Finite(v) and Finite(zoom) and Finite(px) and px > 0 and Finite(w) and Finite(h)
		and Finite(W) and W > 0 and Finite(H) and H > 0) then return nil end
	return u, v, zoom, px, w, h, W, H
end
function Surface.PlaceAnchor(a, x, y)
	if not (Finite(x) and Finite(y)) then return false end
	a:ClearAllPoints()
	a:SetPoint("TOPLEFT", overlay, "TOPLEFT", x, -y)
	return true
end

--------------------------------------------------------------------------------
-- Map safe mode (0.99.121 hotfix, a debug tool since 0.99.124): the Orgrimmar crash was proven to be a texture filter
-- on Blizzard's own art (fixed 0.99.123: never filter Blizzard's files). Every part new since 0.99.116 can still be
-- switched off on its own for a hunt; all are on by default, also inside the cities. 0.99.124 clears every saved switch
-- once (SpookieUIDB.migrations.mapSafeCleared124): the city default and the crash hunt's "all" made the cities draw the old way, so the
-- set of pins changed as the map underneath switched between a city and its zone (the user's video, 2026-11-15).
--   anchors   the world anchors on SpookieUI Map's world (the 0.99.113 canvas anchors instead)
--   logquests SpookieUI's own pins for the quests in your log
--   locked    the locked quests' grey pins
--   route     the route line on the world map
--   rail      the round buttons on the map's edge
--   push      SpookieUI's settings written to SpookieUI Map at login
--   pins      the values SpookieUI Map's bridge holds OpenMap's settings at (its own icons off, the map on you ...)
--   filter    the mipmap filter (TRILINEAR) on SpookieUI's own map art (0.99.122: never on Blizzard's files)
--   pixel     whole-pixel sizes of the pins (the 0.99.115 sizes instead)
--   bands     the zone band's fade by zoom (every pin shown at every zoom, as before)
--   fades     the pins' fade in and out (at once instead)
-- Not a part: ownframe (2026-11-20, plan F1) - SpookieUI Map's own view, off until chosen (Surface.OwnFrameOn above, the one
-- place that decides): Map window Safe, or "/spookie mapsafe ownframe on". Takes a /reload.
--   all       every one of them, everywhere
-- SpookieUIDB.mapSafe = { city = true (all off inside the cities, only when typed), <part> = true (off everywhere),
-- trace = true (each step of a map drawing printed to chat, for /chatlog: the last line before a crash names it) }.
-- /spookie mapsafe <part> on|off, /spookie mapsafe city off, /spookie mapsafe trace on.
--------------------------------------------------------------------------------

local CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true } -- Stormwind,
-- Orgrimmar, Ironforge, Thunder Bluff, Darnassus, Undercity (UiMap ids of this client: the six capitals)
Surface.SAFE_PARTS = { "anchors", "logquests", "questobjectives", "locked", "route", "rail", "push", "pins", "filter", "pixel", "bands", "fades" } -- (pins: SpookieUI Map's
-- bridge leaves OpenMap's own settings as they are at login, data-sources/openmap/files/SpookieUI_Bridge.lua)

local NONE = {}
-- Once (0.99.124): every switch the crash hunt saved goes. Core.lua runs it at ADDON_LOADED, before SpookieUI Map's
-- bridge reads "pins" (its files/SpookieUI_Bridge.lua); Safe() runs it too, for a call before that.
function Surface.ClearSafeOnce()
	if type(SpookieUIDB) ~= "table" then return end
	SpookieUIDB.migrations = SpookieUIDB.migrations or {}
	if SpookieUIDB.migrations.mapSafeCleared124 then return end
	SpookieUIDB.migrations.mapSafeCleared124 = true
	SpookieUIDB.mapSafe = nil
end
function Surface.Safe()
	if type(SpookieUIDB) ~= "table" then return NONE end
	Surface.ClearSafeOnce()
	local safe = SpookieUIDB.mapSafe
	if type(safe) ~= "table" then safe = {} SpookieUIDB.mapSafe = safe end
	return safe
end

-- A city's map: one of the six capitals, or a map whose parent is a zone (a city's own map inside its zone).
local cityOf = {} -- mapID -> whether it is a city's map (read once: asked every frame of a zoom, GetMapInfo makes a table)
function Surface.InCity(mapID)
	mapID = mapID or (WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID())
	if not mapID then return false end
	local known = cityOf[mapID]
	if known ~= nil then return known end
	known = Surface.CityRead(mapID)
	cityOf[mapID] = known
	return known
end
function Surface.CityRead(mapID)
	if CITIES[mapID] then return true end
	local info = C_Map.GetMapInfo(mapID)
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	if type(info) ~= "table" or info.mapType ~= zone or not info.parentMapID then return false end
	local parent = C_Map.GetMapInfo(info.parentMapID)
	return type(parent) == "table" and parent.mapType == zone
end

-- Whether a part is switched off now (everywhere, or inside a city by the city default).
function Surface.Off(part)
	local safe = Surface.Safe()
	if safe.all or safe[part] then return true end
	if safe.city == true and part ~= "push" and part ~= "pins" and Surface.InCity() then return true end
	return false
end

-- The breadcrumb: with trace on, each step of a map drawing in chat (the chat log file keeps what the crash loses).
function Surface.Crumb(step)
	local safe = type(SpookieUIDB) == "table" and SpookieUIDB.mapSafe
	if not (safe and safe.trace) then return end
	local map = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
	DEFAULT_CHAT_FRAME:AddMessage(("|cff888888map %s (map %s)|r"):format(step, tostring(map)))
end

--------------------------------------------------------------------------------
-- World anchors (mode "world": SpookieUI Map's bridge, its files/SpookieUI_Bridge.lua)
--------------------------------------------------------------------------------

-- The bridge when SpookieUI Map is loaded, its stitched map built and showing now; nil otherwise.
function Surface.Bridge()
	local api = rawget(_G, "OpenMapAPI")
	local spookie = type(api) == "table" and rawget(api, "Spookie")
	if type(spookie) ~= "table" or type(spookie.WorldAnchor) ~= "function" or type(spookie.FromYards) ~= "function" then return nil end
	if not (Surface.OpenMap() and spookie.Built and spookie.Built()) then return nil end
	return spookie
end

-- A world point (continent, north, west) on the stitched world (u, v normalized), nil off it.
function Surface.WorldUV(c, north, west)
	local spookie = Surface.spookie
	if not (spookie and c and north and west) then return nil end
	local ok, u, v = pcall(spookie.FromYards, c, north, west)
	if not ok then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
	if not (Finite(u) and Finite(v)) then return nil end
	return u, v
end

-- A world anchor at (u, v), or the same one moved there; nil when the bridge gives none.
function Surface.WorldAnchor(a, u, v)
	local spookie = Surface.spookie
	if not (spookie and Finite(u) and Finite(v)) then return nil end
	if a then
		-- (the bridge answers false, without an error, when it could not move it: not built yet, no world size)
		local ok, moved = pcall(spookie.MoveAnchor, a, u, v)
		if ok and moved ~= false then return a end
		Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1
		return nil
	end
	local ok, made = pcall(spookie.WorldAnchor, u, v)
	if not ok or type(made) ~= "table" then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
	Surface.stats.worldAnchors = Surface.stats.worldAnchors + 1
	return made
end

function Surface.DropWorldAnchor(a)
	local spookie = Surface.spookie
	if a and spookie and spookie.DropAnchor then pcall(spookie.DropAnchor, a) end
end

--------------------------------------------------------------------------------
-- The view
--------------------------------------------------------------------------------

-- The canvas scale now (nil when the canvas has none to read). The own view: its px per world unit (nil until it opened).
function Surface.Scale()
	if Surface.OwnWanted() then
		local _, _, _, px = Surface.OwnState()
		return px
	end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	local scale = sc and sc.GetCanvasScale and sc:GetCanvasScale()
	if type(scale) ~= "number" or scale <= 0 then return nil end
	return math.max(0.05, scale)
end

-- The scroll offsets now (canvas units), 0 where the scroll frame gives none.
function Surface.Scroll()
	if Surface.OwnWanted() then
		local u, v, _, px, w, h, W, H = Surface.OwnState()
		if not u then return 0, 0 end
		return u * W - w / 2 / px, v * H - h / 2 / px
	end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	if not (sc and sc.GetHorizontalScroll and sc.GetVerticalScroll) then return 0, 0 end
	local h, v = ns.Plain(sc:GetHorizontalScroll(), "number"), ns.Plain(sc:GetVerticalScroll(), "number")
	return h or 0, v or 0
end

-- The part of the canvas the view shows (canvas units). Held to the canvas on Blizzard's map (it never shows past its
-- map); not held while OpenMap's stitched view shows, which reaches past the map underneath.
function Surface.ViewRect(width, height, scale)
	local x0, y0, x1, y1 = 0, 0, width, height
	if Surface.OwnWanted() then
		local u, v, _, px, w, h, W, H = Surface.OwnState()
		if u then
			x0, y0 = u * W - w / 2 / px, v * H - h / 2 / px
			x1, y1 = x0 + w / px, y0 + h / px
		end
		if x1 <= x0 or y1 <= y0 then x0, y0, x1, y1 = 0, 0, width, height end
		return x0, y0, x1, y1
	end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	if sc and sc.GetHorizontalScroll and sc.GetVerticalScroll then
		local Plain = ns.Plain
		local h, v, w, hh = sc:GetHorizontalScroll(), sc:GetVerticalScroll(), sc:GetWidth(), sc:GetHeight()
		if Plain(h, "number") and Plain(v, "number") and Plain(w, "number") and Plain(hh, "number") and w > 0 and hh > 0 then
			if Surface.stitched then
				x0, y0, x1, y1 = h, v, h + w / scale, v + hh / scale
			else
				x0, y0 = math.max(0, h), math.max(0, v)
				x1, y1 = math.min(width, h + w / scale), math.min(height, v + hh / scale)
			end
		end
	end
	if x1 <= x0 or y1 <= y0 then x0, y0, x1, y1 = 0, 0, width, height end
	return x0, y0, x1, y1
end

-- A canvas point on the view (screen units from the holder's top left, y down), for the layout once the view is still.
function Surface.ScreenOf(cx, cy)
	if not (Finite(cx) and Finite(cy)) then return nil end
	local scale = Surface.Scale() or 1
	local h, v = Surface.Scroll()
	return (cx - h) * scale, (cy - v) * scale
end

-- The view's size (screen units).
function Surface.ViewSize()
	if not holder then return 0, 0 end
	-- (the holder is the scroll container's size, SetAllPoints: read from the container, laid out before it)
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	local w, h = sc and ns.Plain(sc:GetWidth(), "number"), sc and ns.Plain(sc:GetHeight(), "number")
	if not (w and w > 0 and h and h > 0) then w, h = ns.Plain(holder:GetWidth(), "number"), ns.Plain(holder:GetHeight(), "number") end
	return w or 0, h or 0
end

-- The zoom now, on OpenMap's scale (1: the whole world fits the view; ~2.2 a continent, ~9 a zone, ~30 close): the
-- stitched view's own zoom, else a zoom for the host's map type.
function Surface.Zoom()
	if Surface.OwnWanted() then
		local _, _, zoom = Surface.OwnState()
		if zoom and zoom > 0 then return zoom end
	end
	if Surface.stitched then
		local api = rawget(_G, "OpenMapAPI")
		if type(api) == "table" and type(api.GetView) == "function" then
			local ok, _, _, zoom = pcall(api.GetView)
			if ok and type(zoom) == "number" and zoom > 0 then return zoom end
		end
	end
	local kind = Surface.mapType
	if type(kind) ~= "number" then return HOST_ZOOM[3] end
	return HOST_ZOOM[kind] or 30
end

local function Smooth(from, to, x)
	local t = (x - from) / (to - from)
	if t < 0 then t = 0 elseif t > 1 then t = 1 end
	return t * t * (3 - 2 * t)
end

-- Size by zoom (0.99.124, the user's calm map: "..."): every band frame's scale, so all pins of a kind are always one size and only one SetScale per band
-- runs per zoom frame. 60 % up to zoom 2.2 (a continent), 85 % at 9 (a zone fills the view), 100 % from 20, smooth in
-- the log of the zoom between. A pin's own size stays Marker size x its atlas size (whole pixels at 100 %); the
-- player's Icon size (Marker size, the Map page) scales them all.
Surface.SIZE_STEPS = { { 2.2, 0.6 }, { 9, 0.85 }, { 20, 1 } }
function Surface.SizeAt(zoom)
	local steps = Surface.SIZE_STEPS
	if type(zoom) ~= "number" or zoom ~= zoom or zoom <= steps[1][1] then return steps[1][2] end
	for i = 2, #steps do
		local a, b = steps[i - 1], steps[i]
		if zoom <= b[1] then
			local t = (math.log(zoom) - math.log(a[1])) / (math.log(b[1]) - math.log(a[1]))
			return a[2] + (b[2] - a[2]) * t
		end
	end
	return steps[#steps][2]
end

-- A band's alpha for a zoom ("always": 1).
function Surface.BandAlpha(name, zoom)
	local fade = Surface.FADES[name]
	if not fade then return 1 end
	return Smooth(fade[1], fade[2], zoom)
end

-- Whether a band is seen at this zoom (its pins then take part in stacks and the spread).
function Surface.BandSeen(name, zoom)
	if Surface.Off("bands") then return true end
	return Surface.BandAlpha(name, zoom or Surface.Zoom()) >= 0.02
end

local function ApplyBand(band, want, elapsed)
	local a = want
	if not Surface.stitched then
		local now = band.alpha
		local step = (elapsed or 0) / BAND_TWEEN
		if step <= 0 or (ns.Motion and ns.Motion.reduced) then a = want
		elseif now < want then a = math.min(want, now + step)
		else a = math.max(want, now - step) end
	end
	if a == band.alpha then return false end
	band.alpha = a
	band:SetAlpha(a)
	local shown = a >= 0.02
	if band:IsShown() ~= shown then band:SetShown(shown) end
	local mouse = a >= 0.5
	if mouse ~= band.mouse then
		band.mouse = mouse
		return true
	end
	return false
end

-- Every frame the map is open: the zone and close bands' alpha for the zoom now - the zoom alone, never the map
-- underneath while the stitched map shows. On Blizzard's map (a host's type is a step) it moves to the new value over
-- BAND_TWEEN; with the stitched map it is the zoom's own. Returns true when a band's pins took or lost the mouse (alpha
-- past 0.5) and the zone band's alpha. No table is made here.
function Surface.ApplyBands(elapsed)
	local bands = Surface.band
	if not (bands and bands.zone) then return false, 1 end
	local off = Surface.Off("bands")
	local zoom = Surface.Zoom()
	local size = Surface.SizeAt(zoom)
	if math.abs(size - (Surface.bandScale or 0)) > 0.002 then
		Surface.bandScale = size
		for _, name in ipairs(Surface.BANDS) do
			local band = bands[name]
			if band then band:SetScale(size) end
		end
		if ns.Nav and ns.Nav.CountScale then ns.Nav.CountScale(size) end -- the counts stay unscaled (NavigationMap.lua)
	end
	local mouse = ApplyBand(bands.zone, off and 1 or Surface.BandAlpha("zone", zoom), elapsed)
	if bands.close and ApplyBand(bands.close, off and 1 or Surface.BandAlpha("close", zoom), elapsed) then mouse = true end
	return mouse, bands.zone.alpha
end

-- The band's mouse: its pins take clicks only while it is half seen or more.
function Surface.BandMouse(name)
	local band = Surface.band and Surface.band[name]
	return band == nil or band.mouse ~= false
end

-- One physical pixel on the holder (UI/Pixel.lua), read again on each drawing (the map window may have a new scale).
function Surface.Px()
	return Surface.px or 1
end

--------------------------------------------------------------------------------
-- OpenMap
--------------------------------------------------------------------------------

-- OpenMap's API when it is loaded, new enough (CanvasFromWorldPos: its API version 2) and its stitched map shows now.
function Surface.OpenMap()
	local api = rawget(_G, "OpenMapAPI")
	if type(api) ~= "table" or type(api.IsStitched) ~= "function" or type(api.CanvasFromWorldPos) ~= "function" then return nil end
	-- (the own view: stitched while it is up; OpenMapAPI.IsStitched answers for OpenMap's usual map only)
	if Surface.OwnWanted() then return Surface.OwnState() and api or nil end
	local ok, on = pcall(api.IsStitched)
	if not ok then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
	return on == true and api or nil
end

--------------------------------------------------------------------------------
-- The host: the map underneath and how a world point lands on its canvas
--------------------------------------------------------------------------------

-- Per map: continent and the world box of its fractions 0..1 (two C_Map reads per map and drawing): enough to name a point
-- in yards (pin identity across maps) and to turn yards back into the map's fractions.
local boxes = {}
local corner
local function Box(mapID)
	local box = boxes[mapID]
	if box ~= nil then return box or nil end
	box = false
	if mapID and C_Map.GetWorldPosFromMapPos then
		corner = corner or CreateVector2D(0, 0)
		corner.x, corner.y = 0, 0
		local ok, c0, p0 = pcall(C_Map.GetWorldPosFromMapPos, mapID, corner)
		local n0, w0 = ok and p0 and p0.x, ok and p0 and p0.y
		corner.x, corner.y = 1, 1
		local ok1, c1, p1 = pcall(C_Map.GetWorldPosFromMapPos, mapID, corner)
		local n1, w1 = ok1 and p1 and p1.x, ok1 and p1 and p1.y
		if c0 and c0 == c1 and Finite(n0) and Finite(n1) and Finite(w0) and Finite(w1)
			and math.abs(n1 - n0) > 1e-6 and math.abs(w1 - w0) > 1e-6 then
			box = { c = c0, n0 = n0, w0 = w0, dn = n1 - n0, dw = w1 - w0 }
		end
	end
	-- A map the client has not loaded yet answers nothing once: not kept, asked again next time.
	if box then boxes[mapID] = box end
	return box or nil
end

-- A map point as a world point: continent, north, west (nil when the map has no world box).
function Surface.WorldOf(mapID, x, y)
	local box = Box(mapID)
	if not box then return nil end
	return box.c, box.n0 + y * box.dn, box.w0 + x * box.dw
end

-- (2026-11-20, plan F1; review: Blizzard's pins stay mouse-enabled at alpha 0, frame levels from 2000 up) Under the own
-- view a layer of ours - the catcher - lies above Blizzard's highest pin level (its pin level manager's maxLevel, read)
-- and takes the mouse there: Blizzard's unseen pins under it get no tooltip, click or map change; the wheel, a drag and a
-- click go on to the own view (its frame's own scripts, SpookieUI Map's bridge OwnViewFrame). Our holder and pins are
-- above the catcher (Surface.pinBase: NavigationMap.lua's Nav.MapLevel counts from it). Nothing of Blizzard's is written.
-- Off the own view the catcher is hidden and the levels are the overlay's, as before.
-- (2026-12-16: SpookieUI Map 1.3.0's view lies over Blizzard's levels by itself, so there is no catcher - it lay over
-- OpenMap's own icons too, and your pins, your party's and friends' dots got no tooltip or click. It stays for a client
-- whose highest pin level cannot be read.)
local catcher
local function Forward(script)
	return function(_, ...)
		local spookie = OwnBridge()
		local okView, view = pcall(spookie and spookie.OwnViewFrame or function() end)
		local fn = okView and type(view) == "table" and view.GetScript and view:GetScript(script)
		if fn then pcall(fn, view, ...) end
	end
end
function Surface.Levels()
	if not holder then return end
	if not Surface.own then
		if catcher then catcher:Hide() end
		Surface.pinBase = nil
		local base = overlay and overlay:GetFrameLevel()
		if base and holder:GetFrameLevel() ~= base then
			holder:SetFrameLevel(base)
			for _, name in ipairs(Surface.BANDS) do if Surface.band[name] then Surface.band[name]:SetFrameLevel(base) end end
		end
		return
	end
	local top = 0
	local spookie = OwnBridge()
	local okTop, art = pcall(spookie and spookie.OwnViewArtTop or function() end)
	if okTop and type(art) == "number" then top = art end
	local levels = WorldMapFrame and WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
	local blizzard = type(levels) == "table" and ns.Plain(rawget(levels, "maxLevel"), "number") or nil
	if blizzard and blizzard > top then top = blizzard end
	if overlay and overlay:GetFrameLevel() > top then top = overlay:GetFrameLevel() end
	local okView, view = pcall(spookie and spookie.OwnViewFrame or function() end)
	local at = okView and type(view) == "table" and view.GetFrameLevel and ns.Plain(view:GetFrameLevel(), "number") or nil
	local covered = at and blizzard and at > blizzard
	if covered and catcher then catcher:Hide() end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	if not catcher and sc and not covered then
		catcher = CreateFrame("Frame", nil, sc)
		catcher:SetAllPoints(sc)
		catcher:EnableMouse(true)
		catcher:EnableMouseWheel(true)
		catcher:SetScript("OnMouseWheel", Forward("OnMouseWheel"))
		catcher:SetScript("OnMouseDown", Forward("OnMouseDown"))
		catcher:SetScript("OnMouseUp", Forward("OnMouseUp"))
		catcher.spookiePassesMouse = true -- (read by the own view: the mouse on this frame is on the map)
		Surface.catcher = catcher
	end
	if catcher and not covered then
		if catcher:GetFrameLevel() ~= top + 1 then catcher:SetFrameLevel(top + 1) end
		catcher:Show()
	end
	Surface.pinBase = top + 2
	if holder:GetFrameLevel() ~= top + 2 then
		holder:SetFrameLevel(top + 2)
		for _, name in ipairs(Surface.BANDS) do if Surface.band[name] then Surface.band[name]:SetFrameLevel(top + 2) end end
	end
end

-- Set when the map underneath changed, or something drawn on it asked to be drawn again.
function Surface.SetHost(mapID, width, height)
	wipe(boxes) -- read again for each drawing: two C_Map reads a map, and never a stale box
	-- (a canvas not laid out yet answers 0 or nothing: 1 stands in, so no place is divided by 0)
	if not (Finite(width) and width > 0) then width = 1 end
	if not (Finite(height) and height > 0) then height = 1 end
	Surface.mapID, Surface.width, Surface.height = mapID, width, height
	Surface.api = Surface.OpenMap()
	Surface.stitched = Surface.api ~= nil
	-- (the own view: the canvas is the world, in world units; world anchors always - a canvas anchor would hang from
	-- Blizzard's unseen, unmoved canvas)
	local _, _, _, _, _, _, W, H = Surface.OwnState()
	Surface.own = W ~= nil
	Surface.ownWanted = Surface.OwnWanted() -- (NavigationMap.lua draws again when this changes: a dungeon's map and back)
	if Surface.own then Surface.width, Surface.height = W, H end
	Surface.spookie = Surface.stitched and (Surface.own or not Surface.Off("anchors")) and Surface.Bridge() or nil
	Surface.Levels()
	Surface.mode = Surface.spookie and "world" or (Surface.stitched and "stitched" or "canvas")
	local info = mapID and C_Map.GetMapInfo(mapID)
	Surface.mapType = type(info) == "table" and type(info.mapType) == "number" and info.mapType or nil
	Surface.px = holder and ns.Pixel and ns.Pixel.Size(holder) or 1
	Surface.rectStamp = (Surface.rectStamp or 0) + 1 -- (ZoneRect: a zone's rectangle on this drawing's canvas)
end

-- The zones under a map (a continent's, or the whole world's), kept per map: the map tree never changes.
local zonesUnder, NO_ZONES = {}, {}
local function ZonesUnder(root)
	local list = zonesUnder[root]
	if list then return list end
	list = {}
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	local ok, children = pcall(C_Map.GetMapChildrenInfo, root, zone, true)
	if ok and type(children) == "table" then
		for _, info in ipairs(children) do
			if type(info) == "table" and type(info.mapID) == "number" and info.mapType == zone then list[#list + 1] = info.mapID end
		end
	end
	if #list == 0 then return NO_ZONES end -- (not kept: asked before the client had its maps)
	zonesUnder[root] = list
	return list
end

-- A zone's own rectangle on the canvas (left, top, right, bottom; its corners projected), nil when it is not on this
-- canvas. Kept until the next drawing (SetHost): the view moves over the canvas, the canvas does not change under it.
local zoneRects = {}
local function ZoneRect(id)
	local rect = zoneRects[id]
	if not rect then rect = {} zoneRects[id] = rect end
	if rect.stamp ~= Surface.rectStamp then
		rect.stamp = Surface.rectStamp
		local c0, n0, w0 = Surface.WorldOf(id, 0, 0)
		local c1, n1, w1 = Surface.WorldOf(id, 1, 1)
		local ax, ay = Surface.Project(c0, n0, w0)
		local bx, by = Surface.Project(c1, n1, w1)
		rect.on = (ax and ay and bx and by) and true or false
		if rect.on then rect[1], rect[2], rect[3], rect[4] = math.min(ax, bx), math.min(ay, by), math.max(ax, bx), math.max(ay, by) end
	end
	return rect.on and rect or nil
end

-- Zoomed out, where Reached asks no zones (under ZONE_ASK): the zones under the host - a continent's, or the whole
-- world's - whose own rectangle meets the view and its margin. For the kinds set to show Always (0.99.373; reports
-- 20261204-022538 / 022612: "Quests in your log: Always" showed nothing zoomed out - only the continent answered, and
-- it lists turn-ins alone): NavigationMap.lua asks these zones for those kinds. Sorted; a reused list.
local farZones = {}
function Surface.FarZones(x0, y0, x1, y1)
	wipe(farZones)
	local host = Surface.mapID
	if Surface.zonesAsked or not (Surface.api and host) then return farZones end
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	if Surface.mapType and Surface.mapType >= zone then return farZones end
	local mx, my = (x1 - x0) * Surface.REACH_MARGIN, (y1 - y0) * Surface.REACH_MARGIN
	for _, id in ipairs(ZonesUnder(host)) do
		local rect = ZoneRect(id)
		if rect and rect[1] <= x1 + mx and rect[3] >= x0 - mx and rect[2] <= y1 + my and rect[4] >= y0 - my then
			farZones[#farZones + 1] = id
		end
	end
	table.sort(farZones)
	return farZones
end

-- A world point on the host's canvas (canvas units, y down; past the canvas where the stitched view shows more). nil:
-- not on this map (another continent, or no way to place it).
function Surface.Project(c, north, west)
	if not (c and north and west) then return nil end
	if Surface.own then -- (the world is the canvas: world units)
		local spookie = OwnBridge()
		if not spookie then return nil end
		local ok, u, v = pcall(spookie.FromYards, c, north, west)
		if not ok then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
		if not (Finite(u) and Finite(v)) then return nil end
		return u * Surface.width, v * Surface.height
	end
	local api = Surface.api
	if api then
		local ok, x, y = pcall(api.CanvasFromWorldPos, c, north, west)
		if not ok then Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1 return nil end
		if not (Finite(x) and Finite(y)) then return nil end
		return x * Surface.width, y * Surface.height
	end
	local box = Box(Surface.mapID)
	if not box or box.c ~= c then return nil end
	return (west - box.w0) / box.dw * Surface.width, (north - box.n0) / box.dn * Surface.height
end

--------------------------------------------------------------------------------
-- The stitched view's reach: the other maps in view, whatever the host is (v2: on a continent too, so zone markers
-- come in as the view closes in on a zone, without waiting for OpenMap's switch of the host, and in combat)
--------------------------------------------------------------------------------

local reached, reachSeen, lastReached = {}, {}, {}
local REACH_GRID = 4 -- (REACH_GRID + 1)^2 points over the view and a quarter of it round every side

-- The map of a kind a map belongs to (a city answers for its zone), kept per map and kind (the map tree never changes).
local kindOf = {}
local function KindOfRead(mapID, kind)
	for _ = 1, 6 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if type(info) ~= "table" or type(info.mapType) ~= "number" then return nil end
		if info.mapType == kind then return mapID end
		if info.mapType < kind then return nil end
		mapID = info.parentMapID
	end
end
local function KindOf(mapID, kind)
	local byKind = kindOf[kind]
	if not byKind then byKind = {} kindOf[kind] = byKind end
	local found = byKind[mapID]
	if found == nil then
		found = KindOfRead(mapID, kind) or false
		byKind[mapID] = found
	end
	return found or nil
end

-- The other maps the stitched view reaches, sorted (a reused list: read it before the next call): from ZONE_ASK on the
-- zones in view, under it the continents in view while the world is underneath. Empty on Blizzard's own map: its host
-- answers for all of it, as before.
function Surface.Reached(x0, y0, x1, y1)
	wipe(reached)
	wipe(reachSeen)
	local api, host, kind = Surface.api, Surface.mapID, Surface.mapType
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	local continent = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
	if not (api and host and kind and type(api.WorldFromMap) == "function" and type(api.MapAt) == "function") then return reached end
	-- (0.99.127, hysteresis: once the zones are asked they stay asked down to 80 % of ZONE_ASK, so resting near it
	-- never swaps the zones' things for the continent's and back - the "click back and forth" of the user's zoom out)
	local want
	local ask = Surface.ZONE_ASK * (Surface.zonesAsked and 0.8 or 1)
	-- (the own view: by its zoom alone - the map underneath stays where Blizzard opened it while the view moves)
	if Surface.own then want = Surface.Zoom() >= ask and zone or continent
	elseif Surface.Zoom() >= ask or kind >= zone then want = zone
	elseif kind < continent then want = continent
	else Surface.zonesAsked = false return reached end
	Surface.zonesAsked = want == zone
	local w, h = Surface.width, Surface.height
	if not (w and h and w > 0 and h > 0) then return reached end
	local mx, my = (x1 - x0) * Surface.REACH_MARGIN, (y1 - y0) * Surface.REACH_MARGIN
	local fx0, fy0, fx1, fy1 = (x0 - mx) / w, (y0 - my) / h, (x1 + mx) / w, (y1 + my) / h
	for i = 0, REACH_GRID do
		for j = 0, REACH_GRID do
			local gx, gy = fx0 + (fx1 - fx0) * i / REACH_GRID, fy0 + (fy1 - fy0) * j / REACH_GRID
			local ok, u, v
			if Surface.own then ok, u, v = true, gx, gy -- (the own view: the canvas is the world: fractions are world points)
			else ok, u, v = pcall(api.WorldFromMap, host, gx, gy) end
			if ok and type(u) == "number" and type(v) == "number" then
				local okAt, at = pcall(api.MapAt, u, v)
				local id = okAt and type(at) == "number" and KindOf(at, want) or nil
				if id and id ~= host and not reachSeen[id] then
					reachSeen[id] = true
					reached[#reached + 1] = id
				end
			elseif not ok then
				Surface.stats.openMapErrors = Surface.stats.openMapErrors + 1
				return reached
			end
		end
	end
	-- 0.99.375 (reports 20261204-035730 / 035754: on the continent the quest objectives of the Badlands and the Searing
	-- Gorge were missing, and came after a zoom in and out at the same zoom): the grid's points stand half a view
	-- apart, so a zone smaller than that can lie between them in plain view and was never asked - until a closer view
	-- put a point on it and the rule below kept it. Every zone whose own rectangle meets the view is asked; the grid
	-- adds the zones around the view, for a pan.
	if want == zone then
		local root
		if Surface.own or kind < continent then root = KindOf(host, Enum and Enum.UIMapType and Enum.UIMapType.World or 1) or host
		else root = KindOf(host, continent) end
		for _, id in ipairs(root and ZonesUnder(root) or NO_ZONES) do
			if id ~= host and not reachSeen[id] then
				local rect = ZoneRect(id)
				if rect and rect[1] <= x1 and rect[3] >= x0 and rect[2] <= y1 and rect[4] >= y0 then
					reachSeen[id] = true
					reached[#reached + 1] = id
				end
			end
		end
	end
	-- 0.99.133 (the user, Un'Goro: zooming in, quest pins "..."): the grid of points can
	-- miss a zone that is still in view (a narrow strip of it at the view's edge, between two points), and its pins then
	-- went although they were on screen. A zone asked last time stays asked while its own rectangle (its corners
	-- projected) still meets the view and its margin.
	for _, id in ipairs(lastReached) do
		if not reachSeen[id] and id ~= host and KindOf(id, want) == id then
			local c0, n0, w0 = Surface.WorldOf(id, 0, 0)
			local c1, n1, w1 = Surface.WorldOf(id, 1, 1)
			local ax, ay = Surface.Project(c0, n0, w0)
			local bx, by = Surface.Project(c1, n1, w1)
			if ax and bx and math.min(ax, bx) <= x1 + mx and math.max(ax, bx) >= x0 - mx
				and math.min(ay, by) <= y1 + my and math.max(ay, by) >= y0 - my then
				reachSeen[id] = true
				reached[#reached + 1] = id
			end
		end
	end
	table.sort(reached)
	wipe(lastReached)
	for i, id in ipairs(reached) do lastReached[i] = id end
	Surface.stats.reach = #reached
	return reached
end
