-- The world map side of Map and arrow (split out of Navigation.lua 2026-10-19): the layers and their pins, the guided
-- ring, the overlay, the flight masters' layer and the nearest flight master. Loaded right after Navigation.lua: every
-- other Guide file adds its layers with Nav.AddLayer while it loads, and the flight masters stay the first layer.
-- Navigation.lua's state comes from ns.NavKit: Kit.DB(), Kit.Target() and Kit.Route() are read each time (they change
-- while playing). The map's controls (the round buttons on its right edge) are Modules/Guide/MapRail.lua (0.99.116).
--
-- A layer is a function(mapID, hostMapID) -> list of { x, y, title, lines = {...}, place = {...}, and a look: atlas and/or
-- icon (a texture path; the atlas is used when the client has it, the texture otherwise), or dot = true for a small
-- round marker, plus an optional color }. Other Guide modules add theirs with
-- Nav.AddLayer(key, label, provider, { group = "Places", default = true, icon = ..., feature = "places" }): default
-- whether it starts switched on, feature the Map and arrow key of the feature that owns it ("places", "healers",
-- "rareMode", ...): off (false, nil or "off") hides the layer whatever its own switch says; or a function for a feature of
-- another module (Nav.LayerOwnerOn). A layer with more than on and off brings isShown() and setShown(on).
-- A pin's data may also carry: behind = true (drawn under the live pins: a book already in your bags), fadeKey (the same
-- thing across draws: a change of its alpha fades over 200 ms), iconAlpha, shadow, tooltip = function(tooltip, data),
-- card / cardHide (its own frame instead of GameTooltip, a rare's card), titleColor, onClick = function(data) (instead of
-- the arrow to data.place), onRightClick + rightClickHint, scale (its size against the marker size), keepAspect,
-- rotation, aspect and texCoord, badge / badgeIcon, ringIcon (a small round picture in a gold ring in the lower right
-- corner, a holiday's: Widgets.RingIcon; ringUsed: its SetIcon's used), alpha, desaturate, hoverGlow, number / numberDark (a digit on it),
-- outerGlow, square, foundDot (a dot of a found thing, FindWorld.lua), alone (never merged or stacked), kind (what it is, for its priority: "exit", "dungeon", "raid", ...), poi = "progress" | "turnin"
-- (0.99.116: a quest in your log, drawn as Blizzard's own quest pin) and tracked.
-- Atlases: only ones seen on Forever's client (/spookie atlas <name> checks one); every pin that asks for an atlas
-- also names a texture file.
-- Nav.AddDrawing(fn) draws something of its own on the canvas with the pins (the rare's patrol); Nav.AddSurfaceDrawing
-- (fn(mapID, canvasScale)) draws on the map surface (the route line); Nav.OnMapMove(fn(canvasScale)) on each frame of a zoom or a pan.
--
-- 0.99.116, map unify (docs/mockups/map-unify/SPEC.md section 5, data-sources/out/map-unify-2026-11-15.md section 9):
--   * one pin per thing, kept by its world point and title across zooms, map changes, refreshes and opens; with SpookieUI
--     Map's stitched map every pin hangs from a world anchor (MapSurface.lua), so a change of the map underneath moves
--     and blanks nothing; on Blizzard's map they hang from canvas anchors as before;
--   * bands: travel, turn-ins, what you track and the arrow's target always; the rest fades in at zone zoom (the band
--     frames of MapSurface.lua);
--   * priority (PRIO): the arrow's target, flight master, dungeon entrance, boat or zeppelin, quest to turn in, quest in
--     progress, quest giver, guides (books, bag, beasts), rare, services, spirit healer, zone exits;
--   * 0.99.124, the calm map (the user, 2026-11-15; docs/mockups/map-calm/): pins never move by themselves. Zoomed out
--     (under the zone band's zoom) pins that lie on each other form a still stack with a count, inside one group
--     (travel, quests, the rest); zoomed in nothing merges: the higher priority is drawn on top and its tooltip lists
--     the whole spot (Nav.SpotMembers). 0.99.116's spread rings and glides are gone. Sizes follow the zoom
--     (MapSurface.SizeAt: the band frames' scale), three bands (always, zone, close);
--   * what comes or goes fades (100 ms), on the overlay's own OnUpdate: never in combat, with Reduce motion or as the
--     map opens (end states then);
--   * a refresh (Nav.RefreshPins: a quest's data arriving, a bag change ...) collects again at most every
--     REFRESH_GAP seconds and diffs: nothing is skinned again unless its look changed (Nav.RefreshLooks for settings);
--   * the map opening collects nothing when no layer's data changed (Nav.RefreshPins counts a data version);
--   * the zones in view are asked on any host (MapSurface.Reached): zone markers come without waiting for OpenMap's
--     switch of the map underneath, and in combat;
--   * sizes in whole physical pixels (UI/Pixel.lua), even counts so a pin's middle is on a pixel edge; map art drawn
--     smaller than its file is mipmapped (TRILINEAR) - our own Media files only (0.99.122: never a filter argument on
--     Blizzard's files or atlases again; the map safe part "filter" drops it from ours too).

local _, ns = ...

local Style = ns.Style
local Nav = ns.Nav
local Kit = ns.NavKit
local Guard = ns.Guard("navigation")
local C = {} -- plain constants (C.NAME), one table so the main chunk stays well under Lua's 200 locals
C.SAME_THING = 30 -- yards: another map's thing of the same name this close is the same thing (CollectItems)
local PlaceWorldPosition, NodePlace = Kit.PlaceWorldPosition, Kit.NodePlace
local clock = debugprofilestop or function() return 0 end

local Surface = ns.MapSurface
local layers, layerOrder = {}, {}
local overlay, pins, shownMap = nil, {}, nil

local drawings, surfaceDrawings, moveListeners = {}, {}, {}
-- Counts for docs/harness/mapsurface.lua, /spookie map and SpookieProbe's map recorder (SpookieUI_MapTraceState).
local stats = { looks = 0, placed = 0, regroups = 0, spreads = 0, made = 0, collects = 0, released = 0, fadesIn = 0,
	fadesOut = 0, routeLayouts = 0, routeDots = 0, refreshAsked = 0, refreshRun = 0, skippedOpens = 0, kept = 0, asked = 0 }
Nav.MapStats = stats

-- The z-order of everything of ours on the world map, relative to our overlay's level (Blizzard's dig-site band, flight
-- points about 3 above it): the route line +0, a pin already picked up +1, ordinary pins +5 (above the flight points),
-- tracked pins +9, the guided pin's ring +12 and the guided pin (the arrow's target) +13 - each pin with its corner and
-- count frames two above it, so the bands never meet.
-- 0.99.124: the ordinary pins in three levels by priority (services 2, quests 5, travel 8), so where pins lie on each
-- other the flight master is on top of a quest and a quest on top of a service (the user's calm map).
-- 0.99.126 (review 0.99.125): Library Books, beasts and rares a level of their own between quests and services (guide 5):
-- travel > quests > guide and rares > services, three apart so a pin's corner and count frames never meet the next.
-- 0.99.380 (reports 20261204-053656 and 061758: "...", "we are
-- hiding these turn-ins behind stupid stuff like inkeepers and '!'s"): a quest ready to turn in has a level of its own
-- over the other quests (a turn-in and a giver's bang shared "ordinary", and which of two frames of one level is drawn
-- on top is not fixed).
-- 0.99.405 (reports 20261206-001542 and 001601, Crossroads: "..."): a turn-in over the travel pins too - Echeyakee's turn-in lay under the Crossroads flight master's stack.
-- 0.99.407 (report 20261206-004400: "..."): a turn-in over every pin of ours, the
-- tracked and the guided one too; only the open stack fan is higher.
local Z = { line = 0, behind = 1, service = 2, guide = 5, ordinary = 8, travel = 11, tracked = 14, guidedRing = 17, guided = 18, turnin = 21, fan = 24 }
Nav.Z = Z
-- 0.99.158: yards within which a pin of the arrow's target's own title is that target (the collect below)
Nav.GUIDE_NEAR = 15
function Nav.MapLevel(kind)
	-- (plan F1: under SpookieUI Map's own view the pins count from above the catcher, MapSurface.lua Surface.Levels)
	local base = Surface.own and Surface.pinBase or (overlay and overlay:GetFrameLevel() or 0)
	return base + (Z[kind] or Z.ordinary)
end

-- A pin's level and its child frames' (a child keeps the level it was given when its parent moves later).
local function SetPinLevel(pin, level)
	pin:SetFrameLevel(level)
	if pin.top then pin.top:SetFrameLevel(level + 2) end
	if pin.countBadge then pin.countBadge:SetFrameLevel(level + 2) end
	if pin.digitFrame then pin.digitFrame:SetFrameLevel(level + 2) end
end

-- Priority, highest first (the user's decision 9 of 2026-11-15). The higher one keeps its true spot, is drawn on top
-- and is a stack's face. RANK is the older five-step order other files still read (guided, tracked, ...).
-- locked (0.99.119, Modules/Guide/LockedQuests.lua): a locked quest's giver, after the quest givers (its SPEC section 1).
local PRIO = { guided = 0, step = 0.5, flight = 1, dungeon = 2, ride = 3, turnin = 4, progress = 5, giver = 6, locked = 6.5, guide = 7,
	rare = 8, service = 9, healer = 10, exit = 11, behind = 12 }
local RANK = { guided = 0, tracked = 1, books = 2, rares = 3, services = 4, behind = 5 }
local LAYER_PRIO = { flight = PRIO.flight, dungeons = PRIO.dungeon, rides = PRIO.ride, availableQuests = PRIO.giver,
	dungeonQuests = PRIO.giver, lockedQuests = PRIO.locked, questObjectives = PRIO.guide, found = PRIO.guide, libraryBooks = PRIO.guide, sleepingBag = PRIO.guide, beasts = PRIO.guide, rares = PRIO.rare,
	spiritHealers = PRIO.healer, zoneExits = PRIO.exit }
-- The groups stacks form in when zoomed out: a turn-in sits beside a flight master's stack, never under it.
local TRAVEL, QUESTS, REST = 1, 2, 3
local trackedTests = {}
function Nav.AddTracked(fn) trackedTests[#trackedTests + 1] = fn end

-- The same place: one table, or the same title at the same point (a layer makes a new place table on each click).
local function SamePlace(a, b)
	if not (a and b) then return false end
	if a == b then return true end
	if a.title ~= b.title then return false end
	if a.mapID and a.mapID == b.mapID and a.x and b.x then
		return math.abs(a.x - b.x) < 1e-4 and math.abs(a.y - b.y) < 1e-4
	end
	local c1, x1, y1 = PlaceWorldPosition(a)
	local c2, x2, y2 = PlaceWorldPosition(b)
	return c1 ~= nil and c1 == c2 and math.abs(x1 - x2) < 1 and math.abs(y1 - y2) < 1
end
Nav.SamePlace = SamePlace

-- The arrow's target on a layer: the pin whose click set it (its place, or the place after its first stop: a cave
-- book's mouth hands over to the book inside), or a rare whose spawn point it is. A pin already picked up never is.
local function GuidedBy(data)
	if not Kit.Target() or data.behind then return false end
	if data.rare ~= nil and Kit.Target().rare == data.rare then return true end
	local place = data.place
	if not place then return false end
	return SamePlace(place, Kit.Target()) or (place.next ~= nil and SamePlace(place.next, Kit.Target()))
end
-- A white disc in a black ring, coloured with SetVertexColor.
C.DOT = Style.MEDIA .. "Map\\DotEdge.png"
C.DISC = Style.MEDIA .. "Map\\Dot.png" -- a plain white disc: the count badge's round ends
local WHITE = "Interface\\Buttons\\WHITE8x8"

-- The Rare pin size option as a factor (70-150 %).
local function RarePinFactor()
	local percent = Kit.DB() and tonumber(Kit.DB().rarePinSize) or 100
	return math.max(0.5, math.min(2, percent / 100))
end

-- The Rare pin size and the marker size together, as a factor of the sizes at marker size 18 and 100 %.
function Nav.RareSizeFactor()
	return RarePinFactor() * ((Kit.DB() and Kit.DB().pinSize or 18) / 18)
end

-- The box the selected rare's ring goes round (w, h in px on screen) at the current marker size and Rare pin size.
C.SELECT_UNIT = 0.32
C.SELECT_BOX = { rare = { 100, 100 }, elite = { 110, 90 } }
function Nav.RingPinSize(kind)
	local box = C.SELECT_BOX[kind] or C.SELECT_BOX.rare
	local px = C.SELECT_UNIT * RarePinFactor() * ((Kit.DB() and Kit.DB().pinSize or 18) / 18)
	return box[1] * px, box[2] * px
end

function Nav.AddLayer(key, label, provider, options)
	if not layers[key] then layerOrder[#layerOrder + 1] = key end
	options = options or {}
	layers[key] = { label = label, provider = provider, group = options.group or "Places", default = options.default ~= false, icon = options.icon,
		isShown = options.isShown, setShown = options.setShown, menu = options.menu, feature = options.feature, wanted = options.wanted }
end
function Nav.LayerInfo(key) return layers[key] end

function Nav.AddDrawing(fn) drawings[#drawings + 1] = fn end
-- Told of the pin under the mouse (0.99.513, Patrols.lua): fn(pin), or fn(nil) when the mouse leaves one or is on a
-- stack. Beside Nav.PinHover (LogQuests.lua's own, one function).
C.hover = {}
function Nav.OnPinHover(fn) C.hover[#C.hover + 1] = fn end
function Nav.TellPinHover(pin)
	for _, fn in ipairs(C.hover) do pcall(fn, pin) end
end
function Nav.AddSurfaceDrawing(fn) surfaceDrawings[#surfaceDrawings + 1] = fn end
function Nav.OnMapMove(fn) moveListeners[#moveListeners + 1] = fn end -- every frame of a zoom or a pan (the route line)

-- C_Texture.GetAtlasInfo makes a new table per call: its answers are kept for one collect.
local atlasKnown = {}
local function AtlasInfo(atlas)
	if not atlas then return nil end
	local known = atlasKnown[atlas]
	if known == nil then
		known = C_Texture.GetAtlasInfo(atlas) or false
		atlasKnown[atlas] = known
	end
	return known or nil
end

-- The layer's owner feature is on: a Map and arrow key (not false, nil or "off"), or a function of another module's.
function Nav.LayerOwnerOn(key)
	local layer = layers[key]
	local owner = layer and layer.feature
	if owner == nil then return layer ~= nil end
	local on
	if type(owner) == "function" then
		local ok, value = pcall(owner)
		on = ok and value
	else
		on = Kit.DB() and Kit.DB()[owner]
	end
	return on ~= nil and on ~= false and on ~= "off"
end

function Nav.LayerShown(key)
	local layer = layers[key]
	if not layer then return false end
	if not Nav.LayerOwnerOn(key) then return false end
	if layer.isShown then return layer.isShown() and true or false end
	local saved = Kit.DB() and Kit.DB().layers and Kit.DB().layers[key]
	if saved == nil then return layer.default end
	return saved
end

function Nav.SetLayerShown(key, shown)
	local layer = layers[key]
	if layer and layer.setShown then
		layer.setShown(shown and true or false)
		Nav.RefreshPins(key)
	elseif Kit.DB() and Kit.DB().layers then
		Kit.DB().layers[key] = shown and true or false
		Nav.RefreshPins(key)
	else
		return
	end
	if Nav.MapSettings and Nav.MapSettings.LayerChanged then Nav.MapSettings.LayerChanged(key) end
end

-- Markup for an icon inside tooltip text.
local function IconMarkup(data)
	-- (a row icon of its own: a locked quest's lock, LockedQuests.lua - its pin's bang is desaturated on the map, and a
	-- tooltip row cannot desaturate, so the yellow bang made a locked quest read as one you can take; report
	-- 20261204-053238, "why do we make it look like there is 3 quests available")
	if data.rowMarkup then return data.rowMarkup end
	local info = AtlasInfo(data.atlas)
	if data.poi then
		return ("|A:%s:14:14|a "):format(data.poi == "turnin" and "UI-QuestIcon-TurnIn-Normal" or "Quest-In-Progress-Icon-yellow")
	end
	-- (a trainer: its tooltip row the profession's or the class's own icon, square-cut; on the map it is round, Places.lua)
	if data.roleIcon then return "|T" .. data.roleIcon .. ":14:14:0:0:64:64:4:60:4:60|t " end
	if info then
		local width = 14
		if data.keepAspect and type(info.width) == "number" and type(info.height) == "number" and info.height > 0 then
			width = math.max(1, math.floor(14 * info.width / info.height + 0.5))
		end
		return ("|A:%s:14:%d|a "):format(data.atlas, width)
	end
	if data.icon and data.texCoord then
		local c = data.texCoord
		return ("|T%s:14:%d:0:0:64:64:%d:%d:%d:%d|t "):format(data.icon, math.floor(14 * (data.aspect or 1) + 0.5),
			math.floor(c[1] * 64 + 0.5), math.floor(c[2] * 64 + 0.5), math.floor(c[3] * 64 + 0.5), math.floor(c[4] * 64 + 0.5))
	end
	if data.icon then return "|T" .. data.icon .. ":14:14" .. (data.square and ":0:0:64:64:4:60:4:60" or "") .. "|t " end
	return ""
end

-- A pin's left-click: its own action (a rare: select and track it) or the arrow to its place.
-- 2026-11-19 (the user: the view moves there smoothly, never a jump): with SpookieUI Map's stitched map open the map
-- glides to the place too (MapFind.lua F.Glide, OpenMap's own glide). A quest in your log glides at least as close as
-- its zone just fits, so the map underneath becomes that zone and Blizzard's own ring for it takes over (0.99.181: ours
-- unseen under it, LogQuests.lua LQ.UnderRing): the next click there is Blizzard's and selects the quest.
local function PickData(data)
	if not data then return end
	if data.onClick then
		data.onClick(data)
	elseif data.place then
		local find = ns.MapFind
		if find and find.Glide then find.Glide(data.place, data.logQuest and data.zone or nil) end
		if not (Kit.DB() and Kit.DB().arrow) then ns.Print(Nav.ArrowOffText(data.place.title or data.title)) return end
		Nav.SetTarget(data.place)
	end
end
Nav.PickData = PickData

local StackMenu -- below
local PinMouse, PassUpdate, WatchPass, PassQuests -- below

local function CreatePin(parent)
	local pin = ns.TooltipModel.Own(CreateFrame("Button", nil, parent)) -- ours: a rare pin's tooltip is redrawn when its model loads
	pin.icon = pin:CreateTexture(nil, "ARTWORK")
	pin.icon:SetPoint("CENTER")
	pin:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	pin:SetScript("OnEnter", function(self)
		-- (0.99.124: zoomed in, pins that lie on this one are listed with it, the top one first: Nav.SpotMembers)
		local spot = not self.members and not (self.data and self.data.card) and Nav.SpotMembers(self) or nil
		self.spotMembers = spot
		-- (2026-11-19: a quest in your log whose Blizzard pin lies under the pointer: the click is Blizzard's, the hover
		-- ours; watched while the pointer is on the pin, PassUpdate below. 0.99.179: also when the quest lies under
		-- another pin of ours - the guided quest giver on it took the click, report 20261121-014138)
		-- (0.99.372: a stack whose face is a quest in your log is looked at too - its click is handed to Blizzard's quest
		-- button in the list, QuestClick.lua)
		if not self.members or (self.data and self.data.logQuest and not self.data.objective) then
			PassUpdate(self)
			self.passWait = 0
			if not self:GetScript("OnUpdate") then self:SetScript("OnUpdate", WatchPass) end
		end
		-- (0.99.143: a quest in your log shows its area while its pin is hovered (or the one a pin on it passes its click to), LogQuests.lua; a stack zoomed out does not)
		if Nav.PinHover then Nav.PinHover(not self.members and self or nil) end
		Nav.TellPinHover(not self.members and self or nil)
		local list = self.members or spot
		if not list and self.data and self.data.card then
			self.data.card(self, self.data)
			return
		end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if list then
			-- A stack (zoomed out), its face first: a tracked or guided face whole under a gold "Tracked", then "Also here".
			local first = self.data
			local tracked = self.tracked
			local function Member(member)
				-- (a member with lines of its own - a quest in your log: its title and objectives, LogQuests.lua)
				-- (short: a quest objective's row without its source, QuestObjectives.lua Lines)
				if member.stackLines then member.stackLines(GameTooltip, member, nil, true) return end
				local role = member.roles and member.roles[1] or { text = member.lines and member.lines[1] or "", icon = IconMarkup(member) }
				local r, g, b = 1, 1, 1
				if member.titleColor then r, g, b = unpack(member.titleColor) end
				GameTooltip:AddDoubleLine(role.icon .. (member.title or ""), role.text, r, g, b, 0.52, 0.54, 0.57)
			end
			local from = 1
			if tracked and first.stackLines then
				first.stackLines(GameTooltip, first, "Tracked")
			end
			if tracked then
				if not first.stackLines then
					local r, g, b = 1, 1, 1
					if first.titleColor then r, g, b = unpack(first.titleColor) end
					GameTooltip:AddDoubleLine(IconMarkup(first) .. (first.title or ""), "Tracked", r, g, b, 1, 0.82, 0)
					for _, line in ipairs(first.lines or {}) do
						if line then GameTooltip:AddLine(line, 0.86, 0.87, 0.88, true) end
					end
				end
				from = 2
			end
			-- (2026-11-20, report 211221: a quest's objective icon on its own quest pin said the objective again, one
			-- copy per spawn point - four times "Head of Weldon Barov". A quest shown here already is not repeated.)
			local hidden = Nav.SpotHidden(list)
			if tracked then
				-- (0.99.513: "Also here" only over something - two markers of one found thing on each other said it over nothing)
				local more = false
				for i = 2, #list do
					if not hidden[list[i]] or (list[i].objective and list[i].objLines) then more = true break end
				end
				if more then
					GameTooltip:AddLine(" ")
					GameTooltip:AddLine("Also here", 0.52, 0.54, 0.57)
				end
			end
			local shown = 0
			-- (0.99.384, report 20261204-053859: "Clam Bait" stood twice - one row per mob that drops the same thing. The
			-- quest objective icons of a list are written as one: per quest, each thing once, who drops it under it with
			-- its level; QuestObjectives.lua QO.GroupLines. A quest whose own pin is in the list is left out, as before.)
			local QO = ns.QuestObjectives
			local group, listed, grouped, gap
			if QO and QO.GroupLines then
				group, listed = {}, {}
				for i, m in ipairs(list) do
					if m.objective and m.objLines then
						if i >= from then group[#group + 1] = m end
					elseif m.logQuest then
						listed[m.logQuest] = true
					end
				end
				if #group == 0 then group = nil end
			end
			local function Grouped(m) return group ~= nil and m.objective and m.objLines ~= nil end
			for i = from, #list do
				local m = list[i]
				if Grouped(m) then
					if not grouped then
						grouped = true
						if shown > 0 then GameTooltip:AddLine(" ") end
						if QO.GroupLines(GameTooltip, group, listed) then shown, gap = shown + 1, true end
					end
				elseif not hidden[m] then
					if shown >= 12 then
						local left = 0
						for j = i, #list do if not hidden[list[j]] and not Grouped(list[j]) then left = left + 1 end end
						GameTooltip:AddLine("and " .. left .. " more", 0.52, 0.54, 0.57)
						break
					end
					if gap then GameTooltip:AddLine(" ") gap = nil end
					Member(m)
					shown = shown + 1
				end
			end
			GameTooltip:AddLine(" ")
			if self.members then GameTooltip:AddLine("Zoom in to see them one by one", 0.52, 0.54, 0.57) end
			if self.toBlizzard then
				-- (the click goes to Blizzard's quest pin under this one: both buttons are Blizzard's there)
				local passed = self.passData or first
				GameTooltip:AddLine(Nav.QuestClickText(passed.logQuest, passed ~= first and passed.title or nil), 0.52, 0.54, 0.57, true)
			elseif self.toList then
				-- (the click is Blizzard's own, handed on by QuestClick.lua: it selects the quest as its ring does)
				GameTooltip:AddLine("Right-click: pick from a list", 0.52, 0.54, 0.57, true)
			elseif not self.passClicks then
				-- (a quest objective's marker in front: its click leads to its spot, QuestObjectives.lua)
				if first.objective and first.place then
					GameTooltip:AddDoubleLine("Click: guide me here", "Right-click: list", 0.52, 0.54, 0.57, 0.52, 0.54, 0.57)
				else
					GameTooltip:AddLine("Click: " .. (first.title or "the first") .. "  ·  right-click: pick from a list", 0.52, 0.54, 0.57, true)
				end
			end
		elseif self.data.tooltip then
			-- (the pin too: a quest in your log names what its click does, LogQuests.lua)
			self.data.tooltip(GameTooltip, self.data, self)
		else
			local data = self.data
			GameTooltip:AddLine(data.title or "", 1, 1, 1)
			if data.roles then
				for _, role in ipairs(data.roles) do GameTooltip:AddLine(role.icon .. role.text, 0.86, 0.87, 0.88, true) end
			else
				for _, line in ipairs(data.lines or {}) do
					if line then GameTooltip:AddLine(line, 0.86, 0.87, 0.88, true) end
				end
			end
			if self.toBlizzard and self.passData then
				-- (0.99.181: a pin of ours on Blizzard's ring: the click is the ring's)
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine(Nav.QuestClickText(self.passData.logQuest, self.passData.title), 0.52, 0.54, 0.57)
			elseif not self.passClicks and not self.toList then
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine("Click: guide me", 0.52, 0.54, 0.57)
				if data.onRightClick and data.rightClickHint then GameTooltip:AddLine("Right-click: " .. data.rightClickHint, 0.52, 0.54, 0.57) end
			end
		end
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", function(self)
		if self:GetScript("OnUpdate") then self:SetScript("OnUpdate", nil) end
		self.passData = nil
		self.toList = nil
		if ns.QuestClick then ns.QuestClick.Leave(self) end
		if self.toBlizzard then self.toBlizzard = nil PinMouse(self) Nav.MarkPassBy(self, false) end
		if Nav.PinHover then Nav.PinHover(nil) end
		Nav.TellPinHover(nil)
		if self.data and self.data.cardHide then self.data.cardHide(self, self.data) end
		GameTooltip:Hide()
	end)
	pin:SetScript("OnClick", Guard(function(self, button)
		if button == "RightButton" then
			if self.members or self.spotMembers then StackMenu(self) return end
			if self.data.onRightClick then self.data.onRightClick(self.data) end
			return
		end
		-- (a left click that reaches this pin while its click was handed to Blizzard's quest button: noted, with where
		-- both frames stood - the hand-over has only ever been seen armed, never clicked; QuestClick.lua)
		if ns.QuestClick and ns.QuestClick.PinTookClick then ns.QuestClick.PinTookClick(self) end
		PickData(self.data)
	end))
	return pin
end

-- hoverGlow: the same picture added on top while the pointer is on it; nil without one.
local function PinGlow(pin, data)
	if not data.hoverGlow then return nil end
	if not pin.glow then
		pin.glow = pin:CreateTexture(nil, "HIGHLIGHT")
		pin.glow:SetAllPoints(pin.icon)
		pin.glow:SetBlendMode("ADD")
		pin.glow:SetAlpha(0.35)
	end
	pin.glow:SetTexCoord(0, 1, 0, 1)
	pin.glow:Show()
	return pin.glow
end

C.WHITE_RGB = { 1, 1, 1 }

-- 0.99.122 (the Orgrimmar crash: 0.99.116 put the filter argument "TRILINEAR" on every map pin's texture, Blizzard's
-- tracking, icon and quest files and atlases included; none had one before): a filter only on SpookieUI's own Media
-- files (as the route dots and the ring had since 0.99.108), and none at all with the map safe part "filter" off.
local function MediaFilter() return not Surface.Off("filter") and "TRILINEAR" or nil end

-- Draw sizes per atlas at marker size 18 (SPEC section 5 "One size"). The atlases carry different padding, so each size
-- is its art's visible box (alpha over 0.3, measured on Forever's own sheets, build 1.60.1.70245: docs/mockups/map-unify
-- assets) brought to the same seen size: about 20 units for round marks, 22 tall for the slim quest bangs and question
-- marks, even counts on whole pixels. 0.99.124 (the user, 2026-11-15: "..." next to small marks): until
-- then QuestNormal (a 64 art, the bang 91 % of it) and QuestDaily (32, 94 %) were both drawn 30 - bangs 27-28 tall
-- beside tracking icons 18-20 and a trivial bang 21; the zeppelin (128, 99 %) drew 26 against the boat's 21. Visible:
-- QuestNormal 0.39 x 0.91, QuestDaily and TrivialQuests 0.41 x 0.94, QuestTurnin 0.53 x 0.88, Innkeeper 0.81,
-- Mailbox 1.00 x 0.94, Banker / Repair / StableMaster / Ammunition / Food 0.91, Auctioneer 0.88, Class 0.94,
-- Profession 0.84, Dungeon 0.62, Raid 0.68, Ships_CargoShip-Map 0.79, the airship 0.99, TaxiNode 0.88-0.91,
-- poi-door-up 0.92 (the largest side). A pin with one of these atlases takes this size; the rest keep their layer's scale.
C.ATLAS_SIZE = { Dungeon = 32, Raid = 30, ["Ships_CargoShip-Map"] = 26, ["dragonriding-barbershop-icon-delvesairshipgoblin"] = 20,
	QuestNormal = 24, QuestTurnin = 24, QuestDaily = 24, TrivialQuests = 24, Innkeeper = 24, Mailbox = 20, Banker = 22,
	Auctioneer = 22, Repair = 22, Class = 22, Profession = 24, Ammunition = 22, Food = 22, StableMaster = 22,
	["poi-door-up"] = 22 }
Nav.ATLAS_SIZE = C.ATLAS_SIZE -- (docs/harness/mappolish.lua)
local function AtlasSize(atlas)
	if not atlas then return nil end
	local size = C.ATLAS_SIZE[atlas]
	if size then return size end
	if atlas:lower():find("^taxinode") then return 24 end
end
Nav.AtlasDrawSize = AtlasSize
-- The same sizes for a tracking file drawn where the client lacks the atlas (Interface\Minimap\Tracking\<name>).
C.TRACKING_ATLAS = { Innkeeper = "Innkeeper", Mailbox = "Mailbox", Banker = "Banker", Auctioneer = "Auctioneer", Repair = "Repair",
	Class = "Class", Profession = "Profession", Ammunition = "Ammunition", Food = "Food", StableMaster = "StableMaster" }
-- Blizzard's quest pin (Blizzard_POIButton/POIButton.xml: a 20 button, its disc and mark at their atlas sizes, 32).
C.POI_DISC, C.POI_BUTTON = "UI-QuestPoi-QuestNumber", 20
C.POI_DISC_SELECTED, C.POI_GLOW, C.POI_GLOW_SIZE = "UI-QuestPoi-QuestNumber-SuperTracked", "UI-QuestPoi-InnerGlow", 32
C.POI_MARK = { turnin = "UI-QuestIcon-TurnIn-Normal", progress = "Quest-In-Progress-Icon-yellow" }
-- The round marker (data.round: a trainer's own icon): Blizzard's round map button parts and the portrait circle mask.
-- ROUND_BOX: its ring's outer circle at marker size 18, the seen size of the round tracking marks beside it (Innkeeper
-- 24 x 0.81, Class 22 x 0.94: about 20) plus the ring's own edge.
C.ROUND_BOX = 22
C.ROUND_DISC = "Interface\\Minimap\\UI-Minimap-Background"
C.ROUND_RING = "Interface\\Minimap\\MiniMap-TrackingBorder"
C.ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
Nav.ROUND_BOX = C.ROUND_BOX -- (docs/harness/maptrainers.lua)

-- Whether this is the quest you track (Blizzard's yellow ring).
function Nav.QuestSelected(data)
	return data.logQuest ~= nil and data.logQuest == ns.Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
end

-- The pin's picture: the atlas when this client has it, else the texture path, else a dot.
local function SetPinLook(pin, data)
	if pin.cover then ns.LogQuests.Uncover(pin) end -- (a quest pin's art on Blizzard's ring: its own again, LQ.CoverRings)
	local icon = pin.icon
	icon:SetTexCoord(0, 1, 0, 1)
	icon:SetRotation(data.rotation or 0)
	icon:SetDesaturated(data.desaturate and true or false)
	icon:SetAlpha(data.iconAlpha or 1)
	icon:SetVertexColor(unpack(data.color or C.WHITE_RGB))
	if pin.glow then pin.glow:Hide() end
	if pin.disc then pin.disc:Hide() end
	if pin.poiGlow then pin.poiGlow:Hide() end
	-- (a pooled pin that was round: its mask off the icon, its disc and ring hidden; set again below for a round one)
	if pin.round then
		if pin.masked then icon:RemoveMaskTexture(pin.roundMask) pin.masked = nil end
		pin.roundDisc:Hide() pin.roundRing:Hide()
		pin.round = nil
	end
	-- chip (0.99.116, the zone exits): a round dark backing with a coloured rim under the picture, the rim lit while
	-- pointed at - the minimap buttons' disc (UI-Minimap-Background) and our rim, so a small mark reads on any map art.
	pin.chip = data.chip
	if data.chip then
		if not pin.back then
			pin.back = pin:CreateTexture(nil, "BACKGROUND", nil, 2)
			pin.back:SetPoint("CENTER")
			pin.back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
			pin.rim = pin:CreateTexture(nil, "BORDER", nil, 1)
			pin.rim:SetAllPoints(pin.back)
			pin.rim:SetTexture(Style.MEDIA .. "Map\\DiscRim.png", nil, nil, MediaFilter())
			pin.rimLit = pin:CreateTexture(nil, "HIGHLIGHT")
			pin.rimLit:SetAllPoints(pin.back)
			pin.rimLit:SetTexture(Style.MEDIA .. "Map\\DiscRim.png", nil, nil, MediaFilter())
			pin.rimLit:SetBlendMode("ADD")
		end
		local back, rim = data.chip.back or { 0.03, 0.06, 0.09, 0.85 }, data.chip.rim or { 1, 1, 1, 0.9 }
		pin.back:SetVertexColor(back[1], back[2], back[3], back[4] or 1)
		pin.rim:SetVertexColor(rim[1], rim[2], rim[3], rim[4] or 1)
		pin.rimLit:SetVertexColor(rim[1], rim[2], rim[3], 0.6)
		pin.back:Show() pin.rim:Show() pin.rimLit:Show()
	elseif pin.back then
		pin.back:Hide() pin.rim:Hide() pin.rimLit:Hide()
	end
	if pin.shade then pin.shade:Hide() end
	if data.shadow then
		if not pin.shade then
			pin.shade = pin:CreateTexture(nil, "BORDER")
			pin.shade:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
			pin.shade:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
		end
		local shade = pin.shade
		if data.atlas and AtlasInfo(data.atlas) then shade:SetAtlas(data.atlas) else shade:SetTexture(data.icon) end
		shade:SetDesaturated(true)
		shade:SetRotation(data.rotation or 0)
		shade:SetVertexColor(0, 0, 0, 1)
		shade:SetAlpha((data.iconAlpha or 1) * 0.9)
		shade:Show()
	end
	pin.sizeScale, pin.aspect, pin.drawSize, pin.poi = data.scale or 1, data.aspect or 1, nil, nil
	pin.badgeBox = data.badgeBox
	if data.keepAspect and data.atlas then
		local info = AtlasInfo(data.atlas)
		if info and info.width and info.height and info.height > 0 then pin.aspect = info.width / info.height end
	end
	if data.badge or data.badgeIcon then
		if not pin.top then
			pin.top = CreateFrame("Frame", nil, pin)
			pin.top:SetAllPoints()
			pin.top:SetFrameLevel(pin:GetFrameLevel() + 2)
		end
		if not pin.badge then pin.badge = pin.top:CreateTexture(nil, "OVERLAY", nil, 3) end
		if data.badge and AtlasInfo(data.badge) then pin.badge:SetAtlas(data.badge) else pin.badge:SetTexture(data.badgeIcon) end
		pin.badge:Show()
	elseif pin.badge then
		pin.badge:Hide()
	end
	-- ringIcon (2026-12-16, the holiday quests): made once at 24 and scaled by SizePin; hidden on a pooled pin without one
	if data.ringIcon then
		if not pin.ring then pin.ring = ns.Widgets.RingIcon(pin, 24, pin:GetFrameLevel() + 1) end
		pin.ring:SetIcon(data.ringIcon, data.ringUsed)
		pin.ring:Show()
	elseif pin.ring then
		pin.ring:Hide()
	end
	-- number: a digit on the picture (the Sleeping Bag's numbered quest discs), its font sized in whole steps by SizePin
	-- (never SetScale: that resamples the glyphs).
	if data.number then
		if not pin.digitFrame then
			pin.digitFrame = CreateFrame("Frame", nil, pin)
			pin.digitFrame:SetAllPoints()
			pin.digitFrame:SetFrameLevel(pin:GetFrameLevel() + 2)
			pin.digit = pin.digitFrame:CreateFontString(nil, "OVERLAY")
			-- A font before the first SetText: SizePin sets the real size only after this (the game refuses SetText on a
			-- font string without a font: "FontString:SetText(): Font not set", map drawing failed, 2026-11-15 to 12-03)
			Style.SetFont(pin.digit, Style.GAME_FONT, 10, "")
			pin.digit:SetPoint("CENTER", 0.5, 0)
		end
		pin.digitDark = data.numberDark ~= false
		pin.digit:SetText(data.number)
		pin.digitFrame:Show()
	elseif pin.digitFrame then
		pin.digitFrame:Hide()
	end
	if data.outerGlow and AtlasInfo(data.outerGlow) then
		if not pin.outer then
			pin.outer = pin:CreateTexture(nil, "BACKGROUND", nil, -2)
			pin.outer:SetPoint("CENTER")
		end
		pin.outer:SetAtlas(data.outerGlow)
		pin.outer:SetAlpha(data.outerGlowAlpha or 1)
		pin.outerScale = data.outerGlowScale or 1.6
		pin.outer:Show()
	elseif pin.outer then
		pin.outer:Hide()
	end
	if data.square then
		icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		if not pin.frameLine then pin.frameLine = Style.Border(pin, "line", "OVERLAY") pin.frameLine:SetRGBA(0, 0, 0, 0.8) end
		pin.frameLine:SetShown(true)
	elseif pin.frameLine then
		pin.frameLine:SetShown(false)
	end
	-- A quest in your log: Blizzard's own quest pin, its disc and its mark at their atlas sizes on a 20 button.
	if data.poi and AtlasInfo(C.POI_DISC) then
		if not pin.disc then pin.disc = pin:CreateTexture(nil, "BACKGROUND", nil, 1) pin.disc:SetPoint("CENTER") end
		-- (0.99.372: the selected quest's disc is Blizzard's yellow one, as its own ring's; under the pointer the pin
		-- lights up with the ring's own highlight - Blizzard_POIButton/POIButton.xml HighlightTexture, 32 on a 20 button)
		local selected = Nav.QuestSelected(data)
		pin.disc:SetAtlas(selected and AtlasInfo(C.POI_DISC_SELECTED) and C.POI_DISC_SELECTED or C.POI_DISC)
		pin.disc:Show()
		if AtlasInfo(C.POI_GLOW) then
			if not pin.poiGlow then
				pin.poiGlow = pin:CreateTexture(nil, "HIGHLIGHT")
				pin.poiGlow:SetPoint("CENTER")
				pin.poiGlow:SetBlendMode("ADD")
			end
			pin.poiGlow:SetAtlas(C.POI_GLOW)
			pin.poiGlow:Show()
		end
		local mark = C.POI_MARK[data.poi] or C.POI_MARK.progress
		if AtlasInfo(mark) then icon:SetAtlas(mark) else icon:SetTexture(data.icon) end
		pin.poi, pin.dotSize = data.poi, false
		return
	end
	-- round (0.99.158, trainers; the user 2026-11-18: every profession looked alike): the entry's own icon cut round in
	-- Blizzard's round map button - Blizzard_WorldMap/Mainline/Blizzard_WorldMapTemplates.xml:32-55, the map's own
	-- tracking button (UI-Minimap-Background disc, the icon, MiniMap-TrackingBorder ring) - with the circle mask of
	-- Blizzard's map boss pins (Blizzard_SharedMapDataProviders/EncounterJournalDataProvider.xml:24,
	-- TempPortraitAlphaMask). MapRail.lua's buttons are the same recipe at 36; SizePin scales it to ROUND_BOX. No filter
	-- argument on any of it (Blizzard's files: the 0.99.122 crash).
	if data.round and data.icon and icon:SetTexture(data.icon) then
		if not pin.roundRing then
			pin.roundDisc = pin:CreateTexture(nil, "BACKGROUND", nil, 1)
			pin.roundDisc:SetPoint("CENTER")
			pin.roundDisc:SetTexture(C.ROUND_DISC)
			pin.roundDisc:SetVertexColor(0, 0, 0, 1)
			pin.roundRing = pin:CreateTexture(nil, "OVERLAY", nil, 1)
			pin.roundRing:SetTexture(C.ROUND_RING)
			pin.roundMask = pin:CreateMaskTexture()
			pin.roundMask:SetTexture(C.ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			pin.roundMask:SetAllPoints(icon)
		end
		if not pin.masked then icon:AddMaskTexture(pin.roundMask) pin.masked = true end
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		pin.roundDisc:Show()
		pin.roundRing:Show()
		pin.round, pin.dotSize = true, false
		return
	end
	if not data.dot then
		if data.atlas and AtlasInfo(data.atlas) then
			icon:SetAtlas(data.atlas)
			pin.dotSize, pin.drawSize = false, AtlasSize(data.atlas)
			local glow = PinGlow(pin, data)
			if glow then glow:SetAtlas(data.atlas) end
			return
		end
		if data.icon and icon:SetTexture(data.icon) then
			pin.dotSize = false
			if type(data.icon) == "string" and data.icon:find("Minimap\\Tracking\\") then
				pin.drawSize = C.ATLAS_SIZE[C.TRACKING_ATLAS[data.icon:match("([^\\]+)$") or ""] or ""] or 22
			end
			local c = data.texCoord
			if c then icon:SetTexCoord(c[1], c[2], c[3], c[4]) else icon:SetTexCoord(0, 1, 0, 1) end
			local glow = PinGlow(pin, data)
			if glow then
				glow:SetTexture(data.icon)
				if c then glow:SetTexCoord(c[1], c[2], c[3], c[4]) end
			end
			return
		end
	end
	icon:SetTexture(C.DOT, nil, nil, MediaFilter())
	icon:SetTexCoord(0, 1, 0, 1) -- (0.99.514: after the file - a pooled pin that had an atlas kept its crop: black squares)
	pin.dotSize = true
end

-- A cluster's count: a small dark pill with a white number, its centre just off the pin's lower right corner.
-- The pin's band is scaled by zoom (MapSurface.lua, size by zoom); the pill takes the inverse scale (Nav.CountScale), so
-- its number is never drawn scaled (review 0.99.125: the band's SetScale resampled the count's glyphs).
C.COUNT_HEIGHT = 11
Nav.countBadges = {}
function Nav.CountScale(size)
	local k = 1 / math.max(0.1, size or 1)
	for _, badge in ipairs(Nav.countBadges) do badge:SetScale(k) end
end
local function CountBadge(pin)
	local badge = pin.countBadge
	if badge then return badge end
	badge = CreateFrame("Frame", nil, pin)
	badge:SetScale(1 / math.max(0.1, Surface.bandScale or 1))
	Nav.countBadges[#Nav.countBadges + 1] = badge
	badge:SetFrameLevel(pin:GetFrameLevel() + 2)
	badge:SetSize(C.COUNT_HEIGHT, C.COUNT_HEIGHT)
	local function Piece()
		local t = badge:CreateTexture(nil, "ARTWORK")
		t:SetVertexColor(0.05, 0.05, 0.06, 0.9)
		return t
	end
	badge.left, badge.mid, badge.right = Piece(), Piece(), Piece()
	badge.left:SetTexture(C.DISC, nil, nil, MediaFilter())
	badge.left:SetTexCoord(0, 0.5, 0, 1)
	badge.left:SetPoint("TOPLEFT")
	badge.left:SetPoint("BOTTOMLEFT")
	badge.right:SetTexture(C.DISC, nil, nil, MediaFilter())
	badge.right:SetTexCoord(0.5, 1, 0, 1)
	badge.right:SetPoint("TOPRIGHT")
	badge.right:SetPoint("BOTTOMRIGHT")
	badge.mid:SetTexture(WHITE)
	badge.mid:SetPoint("TOPLEFT", badge.left, "TOPRIGHT")
	badge.mid:SetPoint("BOTTOMRIGHT", badge.right, "BOTTOMLEFT")
	badge.text = badge:CreateFontString(nil, "OVERLAY")
	Style.SetFont(badge.text, Style.GAME_FONT, 9, "")
	badge.text:SetTextColor(1, 1, 1)
	badge.text:SetPoint("CENTER", 0.5, 0)
	pin.countBadge = badge
	return badge
end

-- The pill in whole pixels: its height, its round ends and its width (round for one digit, longer for more).
local function SizeCountBadge(badge)
	local px = Surface.Px()
	local P = ns.Pixel
	local h = P and P.Even(C.COUNT_HEIGHT, px) or C.COUNT_HEIGHT
	local w = badge.text:GetStringWidth()
	if type(w) ~= "number" then w = 6 end
	badge:SetHeight(h)
	badge.left:SetWidth(h / 2)
	badge.right:SetWidth(h / 2)
	local width = math.max(h, math.ceil(w) + 5)
	badge:SetWidth(P and P.Snap(width, px, 2) or width)
end

-- One pin at its size on the surface: whole physical pixels, an even count so its middle is on a pixel edge.
-- Per-type size (0.99.127, the user 2026-11-15: right-click a Show on the map tile for a small slider; "..."): navigation.typeSizes[tile key] = percent (50-200, missing: 100), times Icon size. A layer's tile key:
-- its own key, the "all" trainers and riding / weapon masters their trainer tile's, pet trainers the stable masters',
-- forges the anvils' (0.99.513: one tile, Anvils and forges).
local TYPE_OF = { riding = "class", weaponmaster = "class", pettrainer = "stable",
	dungeonQuests = "availableQuests", beasts = "rares", forge = "anvil" }
function Nav.TypeKey(layer) return layer and (TYPE_OF[layer] or layer) or nil end
function Nav.TypeScale(key)
	local db = Kit.DB()
	local v = key and db and type(db.typeSizes) == "table" and tonumber(db.typeSizes[key])
	if not v then return 1 end
	return math.max(0.5, math.min(2, v / 100))
end

-- Per-type band (0.99.160, the user 2026-11-19: innkeepers came in only zoomed in close): navigation.typeBands[tile key]
-- = "always" / "zone" / "close" (MapSurface.lua's bands), missing: the type's own (services, spirit healers and the hidden
-- ways "close", the rest "zone"). ownBand: the band a type's pins had without a choice, as last seen (for its tile).
local BAND_OK = { always = true, zone = true, close = true }
local ownBand = {}
function Nav.ChosenBand(key)
	local db = Kit.DB()
	local v = key and db and type(db.typeBands) == "table" and db.typeBands[key]
	return BAND_OK[v] and v or nil
end
function Nav.TypeBand(key)
	return Nav.ChosenBand(key) or ownBand[key] or "zone", ownBand[key] or "zone"
end
function Nav.SetTypeBand(key, band)
	local db = Kit.DB()
	if not (db and key) then return end
	if type(db.typeBands) ~= "table" then db.typeBands = {} end
	if band ~= nil and not BAND_OK[band] then return end
	if band == (ownBand[key] or "zone") then band = nil end -- (its own: no choice kept)
	db.typeBands[key] = band
	Nav.RefreshPins(false)
end

-- ring (a quest pin on Blizzard's ring, LogQuests.lua LQ.CoverRings): its disc exactly that wide, never rounded.
local function SizePin(pin, ring)
	local db = Kit.DB()
	local k = (db and db.pinSize or 18) / 18 * (pin.typeScale or 1)
	if pin.cover and not ring then ring = pin.coverW end
	local px = Surface.Px()
	local P = not Surface.Off("pixel") and ns.Pixel or nil -- (map safe part "pixel": sizes as given, 0.99.115)
	local function Even(v) return P and P.Even(v, px) or v end
	if pin.poi then
		local discInfo, markInfo = AtlasInfo(C.POI_DISC), AtlasInfo(C.POI_MARK[pin.poi] or C.POI_MARK.progress)
		if ring then
			k = ring / (discInfo and discInfo.width or 32)
			Even = function(v) return v end
		end
		pin:SetSize(Even(C.POI_BUTTON * k), Even(C.POI_BUTTON * k))
		local dw = (discInfo and discInfo.width or 32) * k
		pin.disc:SetSize(Even(dw), Even(dw))
		local mw, mh = (markInfo and markInfo.width or 32) * k, (markInfo and markInfo.height or 32) * k
		pin.icon:SetSize(Even(mw), Even(mh))
		if pin.poiGlow then pin.poiGlow:SetSize(Even(C.POI_GLOW_SIZE * k), Even(C.POI_GLOW_SIZE * k)) end
	elseif pin.round then
		-- the round marker (SetPinLook): its ring's circle ROUND_BOX across at marker size 18; disc 28, icon 26 and ring
		-- art 61 (from -2, +1.5) per 36 of it, MapRail.lua's measures (the ring art's circle sits at 21, 20.5 of its 64)
		local s = Even(C.ROUND_BOX * k)
		pin:SetSize(s, s)
		local disc, face = Even(s * 28 / 36), Even(s * 26 / 36)
		pin.roundDisc:SetSize(disc, disc)
		pin.icon:SetSize(face, face)
		local ring = s * 61 / 36
		pin.roundRing:SetSize(ring, ring)
		pin.roundRing:ClearAllPoints()
		pin.roundRing:SetPoint("TOPLEFT", pin, "TOPLEFT", -2 * s / 36, 1.5 * s / 36)
	elseif pin.chip then
		local s = Even((pin.chip.size or 20) * k)
		pin:SetSize(s, s)
		pin.back:SetSize(s, s)
		local ih = Even(s * (pin.chip.icon or 0.62))
		pin.icon:SetSize(Even(ih * (pin.aspect or 1)), ih)
	else
		local s
		if pin.dotSize then s = math.max(6, 18 * 0.55 * (pin.sizeScale or 1)) * k
		elseif pin.drawSize then s = pin.drawSize * k
		else s = 18 * k * (pin.sizeScale or 1) end
		local w, h = Even(s * (pin.dotSize and 1 or pin.aspect or 1)), Even(s)
		pin:SetSize(w, h)
		pin.icon:SetSize(w, h)
		if pin.outer and pin.outer:IsShown() then pin.outer:SetSize(Even(s * (pin.outerScale or 1.6)), Even(s * (pin.outerScale or 1.6))) end
		if pin.badge and pin.badge:IsShown() and pin.badgeBox then
			-- badgeBox { x, y, w, h }: the badge's box in the picture drawn 30 at marker size 18 (the locked quest's lock,
			-- 9 x 12 at the bang's foot), scaled with the picture, on whole pixels
			local box, f = pin.badgeBox, w / 30
			local bx, by, bw, bh = box[1] * f, box[2] * f, box[3] * f, box[4] * f
			if P then bx, by, bw, bh = P.Snap(bx, px), P.Snap(by, px), P.Snap(bw, px), P.Snap(bh, px) end
			pin.badge:ClearAllPoints()
			pin.badge:SetSize(bw, bh)
			pin.badge:SetPoint("TOPLEFT", pin, "TOPLEFT", bx, -by)
		elseif pin.badge and pin.badge:IsShown() then
			pin.badge:ClearAllPoints()
			local b = Even(s * 0.62)
			pin.badge:SetSize(b, b)
			pin.badge:SetPoint("CENTER", pin, "BOTTOMRIGHT", P and P.Snap(b * 0.2, px) or b * 0.2, -(P and P.Snap(b * 0.1, px) or b * 0.1))
		end
	end
	if pin.ring and pin.ring:IsShown() then
		-- 12 across on the 20 "!" of marker size 18, centred on the picture's right edge a little above its foot: the "!" is
		-- the middle third of its picture, so it is never covered
		local w = pin:GetWidth()
		local f = w * 0.6 / 24
		pin.ring:SetScale(f)
		pin.ring:ClearAllPoints()
		pin.ring:SetPoint("CENTER", pin, "BOTTOMRIGHT", 0, w * 0.2 / f)
	end
	-- (0.99.514: a found thing's small dot takes the pointer a little outside itself)
	local slack = pin.dotSize and (pin.sizeScale or 1) < 1 and -3 or 0
	if (pin.hitSlack or 0) ~= slack then
		pin.hitSlack = slack
		pin:SetHitRectInsets(slack, slack, slack, slack)
	end
	if pin.frameLine then pin.frameLine:SetThickness(px) end
	if pin.digitFrame and pin.digitFrame:IsShown() then
		local size = math.max(6, math.floor(10 * k + 0.5))
		Style.SetFont(pin.digit, Style.GAME_FONT, size, "")
		if pin.digitDark then pin.digit:SetTextColor(0, 0, 0) else pin.digit:SetTextColor(1, 1, 1) end
	end
	if pin.countBadge and pin.countBadge:IsShown() then SizeCountBadge(pin.countBadge) end
end


--------------------------------------------------------------------------------
-- Collecting: everything the layers put on the map
--
-- Each item: its world point (continent, north, west), its host fractions (hx, hy: its own map's x, y for the map
-- underneath, past 0..1 for a zone the stitched view reaches), a key naming the thing itself (its title at its world
-- point to the yard; near: the same split up, so a pin also finds its thing again one yard over), its priority, group
-- and band. A pin drawing it keeps it across zoom steps, map changes, refreshes and opens.
--------------------------------------------------------------------------------

local items = {}
local itemC, itemN, itemW, hxOf, hyOf, keyOf, nearOf = {}, {}, {}, {}, {}, {}, {}
local prioOf, groupOf, bandOf, layerOf, trackedOf = {}, {}, {}, {}, {}
local rankOf = {} -- the older rank (Nav.RANK) per item, for files that still read it
local guidedItem
local neighbours = {} -- the other maps this collect asked (the stitched view's reach), sorted
local dataVersion, collectedVersion, collectedAt = 0, -1, -math.huge
local sinceCollect = math.huge -- seconds of the open map since the last collect (the refresh gap counts these)

-- The answers kept (pin engine stage 1, docs/specs/2026-12-03-map-pin-engine.md; the user 2026-12-03: "..."). Every collect asked every shown layer for every map in view again, from
-- nothing: 130-760 ms in the recorder, rares alone up to 172. Now each layer's answer for a map is kept until that layer's
-- data changes: Nav.RefreshPins(key) for one layer (and the layers that read it, C.DEPENDS), Nav.RefreshPins() for all,
-- Nav.RefreshPins(false) for a pass over the kept answers (a new arrow target, a selected rare, a band: what CollectItems
-- itself works out). The study of every layer: no provider reads the view, the arrow's target or the time; these do not
-- keep: logQuests reads the map underneath and moves its rows in place (LogQuests.lua LikeBlizzard); a layer no event
-- refreshes is asked again after C.EXPIRE seconds; an answer older than KEEP_FOR is asked again at a map open and
-- while a map safe part is on (Surface.Off reads the map underneath in cities).
local allVersion = 0 -- Nav.RefreshPins(): every layer
local staleBefore = -math.huge -- answers kept from before this GetTime are asked again (set at each open, KEEP_FOR)
C.KEEP_FOR = 300 -- seconds an answer is kept across opens without its layer's refresh (the net for a missed event)
local layerVersion = {} -- key -> number: Nav.RefreshPins(key)
local answers = {} -- key -> { [mapAsked] = { fn, all, v, at, list } } (fn: the provider asked - a layer given a new one is asked again)
C.NO_KEEP = { logQuests = true, found = true } -- (found, 0.99.513: its answer hangs on which map is underneath - FindWorld.lua keeps its own per map)
C.EXPIRE = { flight = 300 } -- (no event says a flight master was learned; 300 s outlives the warm-up's queue)
C.DEPENDS = { availableQuests = { "lockedQuests" }, logQuests = { "lockedQuests" }, -- (LockedQuests.lua reads both)
	dungeons = { "dungeonQuests" } } -- (a dungeon quest's step at a cave dungeon's entrance: Dungeons.lua NextStep)
local function BumpLayer(key)
	layerVersion[key] = (layerVersion[key] or 0) + 1
	local deps = C.DEPENDS[key]
	if deps then for _, dep in ipairs(deps) do layerVersion[dep] = (layerVersion[dep] or 0) + 1 end end
end
local function SafePartsOn()
	local safe = type(SpookieUIDB) == "table" and SpookieUIDB.mapSafe
	if type(safe) ~= "table" then return false end
	if safe.all or safe.city == true then return true end -- (ownframe and trace are no safe part, review of stage 1)
	for _, part in ipairs(Surface.SAFE_PARTS or {}) do if safe[part] then return true end end
	return false
end
-- One layer's answer for a map: kept or asked. ok, list as pcall gives them.
local function AskLayer(key, mapAsked, hostMap)
	-- (a map the client cannot place on a continent yet answers nil once: several layers then return a partial list on
	-- purpose, to be asked again - Places, Rares, MapExtras, AvailableQuests; review of stage 1)
	local keep = not C.NO_KEEP[key] and not SafePartsOn() and (not Nav.MapContinent or Nav.MapContinent(mapAsked) ~= nil)
	local byMap = answers[key]
	local entry = keep and byMap and byMap[mapAsked]
	local v = layerVersion[key] or 0
	local provider = layers[key].provider
	if entry and entry.fn == provider and entry.all == allVersion and entry.v == v and entry.at >= staleBefore and (not C.EXPIRE[key] or GetTime() - entry.at < C.EXPIRE[key]) then
		stats.kept = stats.kept + 1
		return true, entry.list
	end
	stats.asked = stats.asked + 1
	local ok, list = pcall(provider, mapAsked, hostMap)
	if ok and keep then
		if not byMap then byMap = {} answers[key] = byMap end
		if entry then
			entry.fn, entry.all, entry.v, entry.at, entry.list = provider, allVersion, v, GetTime(), list
		else
			byMap[mapAsked] = { fn = provider, all = allVersion, v = v, at = GetTime(), list = list }
		end
	end
	return ok, list
end

local function ItemKey(title, c, north, west, mapID, x, y)
	if c then
		local base, kn, kw = (title or "") .. "|" .. c, math.floor(north + 0.5), math.floor(west + 0.5)
		return base .. "|" .. kn .. "|" .. kw, base, kn, kw
	end
	return ("%s|m%s|%d|%d"):format(title or "", tostring(mapID), math.floor(x * 2000), math.floor(y * 2000))
end

-- An item's priority, group and band from its layer and its data.
local function Classify(data, layer)
	local prio
	if data.behind then prio = PRIO.behind
	elseif data.poi then prio = data.poi == "turnin" and PRIO.turnin or PRIO.progress
	elseif layer == "dungeons" then prio = (data.kind == "exit") and PRIO.exit or PRIO.dungeon
	else prio = LAYER_PRIO[layer] or PRIO.service end
	local group = (prio == PRIO.flight or prio == PRIO.dungeon or prio == PRIO.ride) and TRAVEL
		or (prio == PRIO.turnin or prio == PRIO.progress or prio == PRIO.giver or prio == PRIO.locked) and QUESTS or REST
	return prio, group
end

--------------------------------------------------------------------------------
-- The work in slices (0.99.133, the user 2026-11-15: "..."; SpookieProbe's
-- map recorder, 0.99.131, report 20261115-182539: the first open after a reload collected for 374 ms in one frame, every
-- later open 43-56 ms, and a refresh right after the open another 30-48 ms the frame after). A drawing - collect, layout,
-- the drawings - runs as a job: a coroutine the overlay's OnUpdate resumes once a frame, which yields between the layers
-- and every few dozen items and pins once SLICE_MS of this frame is used (Breathe). A collect builds new tables and puts
-- them in place at its end (Publish), so the pins shown meanwhile stay those of the last drawing, untouched. One job at a
-- time: what asks for a drawing while one runs is done after it (the overlay's dirty flag, or the map underneath having
-- changed, is looked at again then). Nav.SLICE_MS = math.huge draws in one go (the harness).
--------------------------------------------------------------------------------

Nav.SLICE_MS = 2.5 -- (pin engine stage 2: the engine's frame budget is 4 ms, the rest of a frame - bands, fades, the reach - fits beside 2; 6 until 0.99.367)
local job, sliceStart, jobSlices, jobWorst = nil, 0, 0, 0
local newPins = {} -- pins new to the view in the layout running now: shown together at its end (Layout's ShowNew)
-- The frame a slice last ran in (its GetTime, one value per frame): one slice a frame, whoever starts it - the map's open
-- hook and the same frame's OnUpdate ran two before (pin engine stage 2, docs/harness/mapengine.lua frame 1: 28 ms).
-- Both: a flag reset by each OnUpdate with time passed (an extra call with no time passed runs none) and the frame's
-- GetTime (the open hook's call and the OnUpdate after it in the same frame).
local sliceAt, sliceFlag = nil, false
local function SlicedThisFrame() return sliceFlag or sliceAt == GetTime() end
local function Breathe()
	if job and coroutine.running() == job and clock() - sliceStart > Nav.SLICE_MS then coroutine.yield() end
end
-- One slice of the job; false when there is none (or it ended now).
local function RunJob()
	if not job then return false end
	sliceStart = clock()
	sliceAt, sliceFlag = GetTime(), true
	local running = job
	local ok, err = coroutine.resume(running)
	local spent = clock() - sliceStart
	jobSlices = jobSlices + 1
	if spent > jobWorst then jobWorst = spent end
	if not ok then
		-- (0.99.134, review: a flag of its own, the coroutine's own stack - a pcall inside it would stop its yields in
		-- Lua 5.1 - and the surface shown again, so a failed drawing never leaves the map blank)
		job = nil
		Surface.Blank(false)
		if not ns.navJobErrorShown then
			ns.navJobErrorShown = true
			local trace = debug and debug.traceback and debug.traceback(running, tostring(err)) or tostring(err)
			ns.HandleError(trace)
			ns.Print("map drawing failed (shown once): " .. tostring(err))
		end
		return false
	end
	if coroutine.status(job) == "dead" then
		job = nil
		return false
	end
	return true
end
local function StartJob(fn, what)
	jobSlices, jobWorst = 0, 0
	local started = clock()
	job = coroutine.create(function()
		fn()
		-- (in the recorder's own fields: ms its whole time from start to end, items its slices, dots its longest slice)
		if Nav.tracing then Nav.Trace("job", { what = what or "?", items = jobSlices + 1, dots = math.floor(math.max(jobWorst, clock() - sliceStart) + 0.5), ms = clock() - started }) end
	end)
	return RunJob()
end
Nav.JobForTest = function() return job end
Nav.JobSlicesForTest = function() return jobSlices end

local function Publish(t)
	items, itemC, itemN, itemW, hxOf, hyOf, keyOf, nearOf = t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8]
	prioOf, groupOf, bandOf, layerOf, trackedOf, rankOf = t[9], t[10], t[11], t[12], t[13], t[14]
	guidedItem, neighbours = t[15], t[16]
end

-- The layers whose type is set to show Always on its Show on the map tile: zoomed out, where only the map underneath
-- answers, the zones in view are asked for these (MapSurface.lua FarZones). nil: none.
local farAsked = {} -- the zones the last collect asked for them
local function AlwaysLayers()
	local set
	for _, key in ipairs(layerOrder) do
		if Nav.LayerShown(key) and Nav.ChosenBand(Nav.TypeKey(key)) == "always" then
			set = set or {}
			set[key] = true
		end
	end
	return set
end

local function CollectItems(mapID)
	-- (locals: put in place by Publish at the end, the last drawing's stay meanwhile)
	local items = {}
	local itemC, itemN, itemW, hxOf, hyOf, keyOf, nearOf = {}, {}, {}, {}, {}, {}, {}
	local prioOf, groupOf, bandOf, layerOf, trackedOf, rankOf = {}, {}, {}, {}, {}, {}
	local guidedItem
	local neighbours = {}
	wipe(atlasKnown)
	stats.collects = stats.collects + 1
	local byPlace, byKey = {}, {}
	local atBase = {} -- title|continent -> { { north, west }, ... }: the things placed this collect (another map's same thing)
	local turnIns = {} -- quests in your log already pinned as a turn-in this collect (LogQuests.lua)
	local source, own
	local function Put(data, c, n, w, hx, hy, key, base, kn, kw)
		if base then nearOf[data] = { base, kn, kw } end
		if byKey[key] then
			local i = 2
			while byKey[key .. "#" .. i] do i = i + 1 end
			key = key .. "#" .. i
		end
		byKey[key] = data
		if base and kn then
			local at = atBase[base]
			if not at then at = {} atBase[base] = at end
			at[#at + 1] = { kn, kw }
		end
		items[#items + 1] = data
		itemC[data], itemN[data], itemW[data] = c, n, w
		hxOf[data], hyOf[data], keyOf[data] = hx, hy, key
		return data
	end
	local world = Surface.mode == "world"
	local Finite = Surface.Finite
	local function Add(data)
		if not (Finite(data.x) and Finite(data.y)) or data.x < 0 or data.x > 1 or data.y < 0 or data.y > 1 then return end
		-- One turn-in pin per quest across the zones the stitched view asks: a turn-in by a zone border is listed by both
		-- zones, each at its own point (2026-11-17 "multiples??", Tirion Fordring between the Plaguelands). The host's stays.
		if data.logQuest and data.poi == "turnin" then
			if turnIns[data.logQuest] then return end
		end
		local c, north, west = Surface.WorldOf(source, data.x, data.y)
		-- (a quest in your log on the map underneath is drawn at Blizzard's spot for its pin, LogQuests.lua; its key stays
		-- the quest's own point, so a change of the map underneath keeps its pin instead of fading in a new one)
		local kx, ky = data.rawX or data.x, data.rawY or data.y
		local kc, kn0, kw0 = c, north, west
		if kx ~= data.x or ky ~= data.y then kc, kn0, kw0 = Surface.WorldOf(source, kx, ky) end
		local itemKey, base, kn, kw = ItemKey(data.title, kc, kn0, kw0, source, kx, ky)
		local hx, hy = data.x, data.y
		if not own then
			-- Another map's thing (a zone the view reaches); one the host (or a map before) has is not added again.
			if byKey[itemKey] then return end
			-- Nor one of the same name close by (0.99.182, report 20261121-052300 "...": Ott at north -158.5
			-- rounded to -158 through the host's map, to -159 through the next zone's; 0.99.183, report 20261121-060212
			-- "...": a continent and its zones give the same dungeon entrance or flight
			-- master yards apart, each map its own point): another map's thing within SAME_THING yards is that thing.
			local at = base and kn and atBase[base]
			if at then
				local near = C.SAME_THING
				for i = 1, #at do
					local p = at[i]
					if math.abs(p[1] - kn) <= near and math.abs(p[2] - kw) <= near then return end
				end
			end
			if world then
				hx, hy = nil, nil
				if not c then return end
			else
				local x, y = Surface.Project(c, north, west)
				if not x then return end
				hx, hy = x / Surface.width, y / Surface.height
			end
		end
		-- The same NPC from several layers (an innkeeper who also sells pet food) is one pin with several roles.
		local key = not data.alone and data.title and (data.title .. ":" .. source .. ":" .. math.floor(data.x * 2000) .. ":" .. math.floor(data.y * 2000)) or nil
		local existing = key and byPlace[key]
		if existing then
			if not rawget(existing, "roles") then
				local roles = {}
				for i, role in ipairs(existing.roles or { { text = existing.lines and existing.lines[1] or "", icon = IconMarkup(existing) } }) do roles[i] = role end
				existing.roles = roles
			end
			existing.roles[#existing.roles + 1] = { text = data.lines and data.lines[1] or "", icon = IconMarkup(data) }
			return
		end
		if key then
			data = setmetatable({}, { __index = data }) -- this collect's copy: layers cache their pins per map
			byPlace[key] = data
		end
		return Put(data, c, north, west, hx, hy, itemKey, base, kn, kw)
	end
	local function Ask(mapAsked, only)
		source, own = mapAsked, mapAsked == mapID
		for _, key in ipairs(layerOrder) do
			if Nav.LayerShown(key) and (not only or only[key]) then
				local t0 = Nav.tracing and clock()
				local before = #items
				local ok, list = AskLayer(key, mapAsked, mapID)
				if ok and list then
					for _, data in ipairs(list) do
						local added = Add(data)
						if added then
							layerOf[added] = key
							if data.logQuest and data.poi == "turnin" then turnIns[data.logQuest] = true end
						end
					end
				elseif not ok and not ns.navLayerErrorShown then
					ns.navLayerErrorShown = true
					ns.HandleError(list)
					ns.Print(("map layer \"%s\" failed (shown once): %s"):format(layers[key].label, tostring(list)))
				end
				if t0 then
					Nav.traceLayers[key] = (Nav.traceLayers[key] or 0) + #items - before
					Nav.traceLayerMs[key] = (Nav.traceLayerMs[key] or 0) + clock() - t0
				end
				Breathe()
			end
		end
	end
	Ask(mapID)
	wipe(neighbours)
	if Surface.stitched then
		local x0, y0, x1, y1 = Surface.ViewRect(Surface.width, Surface.height, Surface.Scale() or 1)
		for i, id in ipairs(Surface.Reached(x0, y0, x1, y1)) do neighbours[i] = id end
		for _, id in ipairs(neighbours) do Ask(id) end
		-- (0.99.373: zoomed out no zone is asked above - the kinds set to show Always are asked for the zones in view)
		wipe(farAsked)
		local always = not Surface.zonesAsked and AlwaysLayers()
		if always then
			for i, id in ipairs(Surface.FarZones(x0, y0, x1, y1)) do farAsked[i] = id end
			for _, id in ipairs(farAsked) do Ask(id, always) end
		end
	end
	-- Each item's priority, group and band; the first one the arrow's target belongs to is the guided one.
	-- 0.99.158 (report 20261118-181946, "..."): a target set by
	-- something else than a pin - Guide me's stop at Nathanos Blightcaller (Dungeons.lua, the dungeon data's spot) - is
	-- no layer's place, so it got a waypoint pin of its own, and Available quests' "!" for the same NPC (its own data, a
	-- few yards off) lay on it. The nearest item with the target's title within Nav.GUIDE_NEAR yards is the guided one
	-- then: one pin, the giver's own icon, on top of every other (Z.guided) with the ring.
	local guidedPick
	local target = Kit.Target()
	if target then
		for _, data in ipairs(items) do
			if not data.behind and GuidedBy(data) then guidedPick = data break end
		end
		local title = not guidedPick and type(target.title) == "string" and target.title:lower()
		local tc, tn, tw
		if title then tc, tn, tw = PlaceWorldPosition(target) end
		if tc then
			local best
			for _, data in ipairs(items) do
				local n, w = itemN[data], itemW[data]
				if not data.behind and itemC[data] == tc and n and w and type(data.title) == "string" and data.title:lower() == title then
					local yards = math.sqrt((n - tn) ^ 2 + (w - tw) ^ 2)
					if yards <= Nav.GUIDE_NEAR and (not best or yards < best) then guidedPick, best = data, yards end
				end
			end
		end
	end
	for i, data in ipairs(items) do
		if i % 24 == 0 then Breathe() end
		local prio, group = Classify(data, layerOf[data])
		local tracked = data.tracked and true or false
		if not guidedItem and data == guidedPick then
			guidedItem, prio, group = data, PRIO.guided, REST
		elseif not tracked and not data.behind then
			for _, test in ipairs(trackedTests) do
				local ok, yes = pcall(test, data)
				if ok and yes then tracked = true break end
			end
		end
		prioOf[data], groupOf[data], trackedOf[data] = prio, group, tracked
		-- (0.99.124: services, spirit healers and the hidden ways come in later than quests: MapSurface.lua's bands)
		bandOf[data] = (prio <= PRIO.turnin or tracked) and "always"
			or (prio == PRIO.service or prio == PRIO.healer or prio == PRIO.exit) and "close" or "zone"
		-- (0.99.160: a type's own band, chosen on its Show on the map tile; a tracked or guided pin keeps "always")
		if bandOf[data] ~= "always" then
			local typeKey = Nav.TypeKey(layerOf[data])
			if typeKey then
				ownBand[typeKey] = ownBand[typeKey] or bandOf[data]
				local chosen = Nav.ChosenBand(typeKey)
				if chosen then bandOf[data] = chosen end
			end
		end
		rankOf[data] = prio == PRIO.guided and RANK.guided or tracked and RANK.tracked or prio == PRIO.behind and RANK.behind
			or prio == PRIO.rare and RANK.rares or (prio == PRIO.guide or prio == PRIO.giver) and RANK.books or RANK.services
	end
	-- A place of the arrow's (its target, the route's steps) on this map.
	local function Placed(place)
		local x, y = Nav.PlaceOnMap(place, mapID)
		if x then return x, y end
		if not Surface.stitched then return nil end
		local cx, cy = Surface.Project(PlaceWorldPosition(place))
		if cx then return cx / Surface.width, cy / Surface.height end
	end
	local function PutPlace(data, prio)
		local c, north, west = Surface.WorldOf(mapID, data.x, data.y)
		if not c then c, north, west = PlaceWorldPosition(data.place or {}) end
		local key, base, kn, kw = ItemKey(data.title, c, north, west, mapID, data.x, data.y)
		local item = Put(data, c, north, west, data.x, data.y, key, base, kn, kw)
		prioOf[item], groupOf[item], bandOf[item], rankOf[item] = prio, REST, "always", RANK.guided
		return item
	end
	if Kit.Target() then
		local target = Kit.Target()
		local x, y = Placed(target)
		if x and not guidedItem then
			guidedItem = PutPlace({ x = x, y = y, atlas = "Waypoint-MapPin-ChatIcon", icon = Style.MEDIA .. "Arrow.png", title = target.title,
				lines = { target.note }, color = { 0.18, 0.77, 0.88 }, alone = true, place = target }, PRIO.guided)
		end
		if Kit.Route() then
			for i, leg in ipairs(Kit.Route().legs) do
				if leg.to ~= Kit.Route().goal then
					local px, py = Placed(NodePlace(leg.to))
					local now = i == Kit.Route().index
					if px then PutPlace({ x = px, y = py, atlas = "Waypoint-MapPin-ChatIcon", icon = Style.MEDIA .. "Arrow.png", scale = now and 0.8 or 0.6,
						desaturate = not now or nil, alpha = now and 1 or 0.55, title = ("Step %d: %s"):format(i, leg.text), alone = true,
						place = NodePlace(leg.to) }, PRIO.step) end
				end
			end
		end
	end
	Publish({ items, itemC, itemN, itemW, hxOf, hyOf, keyOf, nearOf, prioOf, groupOf, bandOf, layerOf, trackedOf, rankOf, guidedItem, neighbours })
	collectedVersion, collectedAt, sinceCollect = dataVersion, GetTime(), 0
end

--------------------------------------------------------------------------------
-- Fades and glides: one step on the overlay's OnUpdate walking only the pins in transition
--------------------------------------------------------------------------------

C.FADE_IN, C.FADE_OUT, C.GLIDE = 0.2, 0.15, 0.15 -- (pin engine stage 2, the user 2026-12-03: 0.2 in, 0.15 out; 0.99.124 had 0.1 both)
local moving = {} -- pins with a fade or a glide running
local live, spare = {}, {}

local function Still()
	return InCombatLockdown() or (ns.Motion and ns.Motion.reduced) or false
end

local function ReleasePin(pin)
	pin:Hide()
	pin.leaving, pin.key, pin.fadeT, pin.glideT, pin.splitFrom = nil, nil, nil, nil, nil
	-- (a quest pin's click handed to Blizzard's pin while hovered: its own again for the next thing it shows)
	if pin.toBlizzard and Nav.MarkPassBy then Nav.MarkPassBy(pin, false) end
	pin.toBlizzard, pin.passData, pin.underRing = nil, nil, nil
	if pin.passBy then pin.passBy = nil PinMouse(pin) end
	if ns.LogQuests and ns.LogQuests.WatchRing then ns.LogQuests.WatchRing(pin, nil) end
	if pin:GetScript("OnUpdate") then pin:SetScript("OnUpdate", nil) end
	if pin.lookSnap then pin.lookSnap.version = -1 end
	if ns.Motion then ns.Motion.Stop(pin, "fade") end
	spare[#spare + 1] = pin
	stats.released = stats.released + 1
end

local function Moving(pin)
	if not pin.inMotion then pin.inMotion = true moving[#moving + 1] = pin end
end

-- The pin's alpha to `to` over d seconds (from where it is now); d 0: at once.
local function FadeTo(pin, to, d)
	if d <= 0 then
		pin.fadeT, pin.alphaNow = nil, to
		pin:SetAlpha(to)
		return
	end
	pin.fadeFrom, pin.fadeTo, pin.fadeT, pin.fadeD = pin.alphaNow or 0, to, 0, d
	Moving(pin)
end

local function PointPin(pin, ox, oy)
	if not (Surface.Finite(ox) and Surface.Finite(oy)) then ox, oy = 0, 0 end
	pin.ox, pin.oy = ox, oy
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", pin.at, "TOPLEFT", ox, -oy)
end

-- The pin's offset from its anchor to (ox, oy) screen units, gliding when d > 0.
local function GlideTo(pin, ox, oy, d)
	if pin.ox == ox and pin.oy == oy and not pin.glideT then return end
	if d <= 0 or pin.ox == nil then
		pin.glideT = nil
		PointPin(pin, ox, oy)
		return
	end
	pin.gx0, pin.gy0, pin.gx1, pin.gy1, pin.glideT = pin.ox, pin.oy, ox, oy, 0
	Moving(pin)
end

local function EaseOut(t) return 1 - (1 - t) ^ 3 end

local function StepMotion(elapsed)
	if #moving == 0 then return end
	local speed = (ns.Motion and ns.Motion.speed) or 1
	elapsed = (elapsed or 0) * speed
	local i = 1
	while i <= #moving do
		local pin = moving[i]
		local busy = false
		if pin.fadeT then
			pin.fadeT = pin.fadeT + elapsed
			local t = math.min(1, pin.fadeT / pin.fadeD)
			local a = pin.fadeFrom + (pin.fadeTo - pin.fadeFrom) * EaseOut(t)
			pin.alphaNow = a
			pin:SetAlpha(a)
			if t >= 1 then
				pin.fadeT = nil
				if pin.leaving then ReleasePin(pin) end
			else
				busy = true
			end
		end
		if pin.glideT and pin.key then
			pin.glideT = pin.glideT + elapsed
			local t = math.min(1, pin.glideT / C.GLIDE)
			local e = EaseOut(t)
			PointPin(pin, pin.gx0 + (pin.gx1 - pin.gx0) * e, pin.gy0 + (pin.gy1 - pin.gy0) * e)
			if t >= 1 then pin.glideT = nil else busy = true end
		end
		if busy then
			i = i + 1
		else
			pin.inMotion = nil
			moving[i] = moving[#moving]
			moving[#moving] = nil
		end
	end
end

-- Every running fade and glide at its end now (combat, a full redraw).
local function EndMotion()
	for i = #moving, 1, -1 do
		local pin = moving[i]
		pin.inMotion = nil
		if pin.fadeT then
			pin.fadeT = nil
			pin.alphaNow = pin.fadeTo
			pin:SetAlpha(pin.fadeTo)
			if pin.leaving then ReleasePin(pin) end
		end
		if pin.glideT then pin.glideT = nil if pin.key then PointPin(pin, pin.gx1, pin.gy1) end end
		moving[i] = nil
	end
end

--------------------------------------------------------------------------------
-- Pins
--------------------------------------------------------------------------------

local function AcquirePin()
	local pin = table.remove(spare)
	if pin then return pin end
	pin = CreatePin(Surface.band.zone)
	-- (pin engine stage 2: a new frame is shown at alpha 1; the layout took it for a pin already on screen and it showed
	-- one frame whole before fading in - the blink of every new icon. Hidden at 0 like a pin back from the pool.)
	pin:Hide()
	pin:SetAlpha(0)
	pin.alphaNow = 0
	pins[#pins + 1] = pin
	stats.made = stats.made + 1
	return pin
end

-- The pin hung at its thing's point: a world anchor (mode "world") or a canvas anchor (the other two).
local function Hang(pin, data, width, height)
	if Surface.mode == "world" then
		-- (0.99.137: the world point's u, v kept on the pin while its thing stays at the same yards - one call into
		-- SpookieUI Map per pin and layout was a good part of a layout's 25-51 ms in the recorder)
		local c, n, w = itemC[data], itemN[data], itemW[data]
		local u, v
		if pin.wc == c and pin.wn == n and pin.ww == w and pin.wu then
			u, v = pin.wu, pin.wv
		else
			u, v = Surface.WorldUV(c, n, w)
			if not u then return false end
			pin.wc, pin.wn, pin.ww = c, n, w
		end
		if pin.wu ~= u or pin.wv ~= v or not pin.wanchor then
			pin.wanchor = Surface.WorldAnchor(pin.wanchor, u, v)
			if not pin.wanchor then return false end
			pin.wu, pin.wv = u, v
			stats.placed = stats.placed + 1
		end
		if pin.at ~= pin.wanchor then pin.at = pin.wanchor PointPin(pin, pin.ox or 0, pin.oy or 0) end
		return true
	end
	local hx, hy = hxOf[data], hyOf[data]
	if not (Surface.Finite(hx) and Surface.Finite(hy)) then return false end
	if not pin.anchor then pin.anchor = Surface.Anchor() end
	local ax, ay = hx * width, hy * height
	if pin.cax ~= ax or pin.cay ~= ay then
		pin.cax, pin.cay = ax, ay
		Surface.PlaceAnchor(pin.anchor, ax, ay)
		stats.placed = stats.placed + 1
	end
	if pin.at ~= pin.anchor then pin.at = pin.anchor PointPin(pin, pin.ox or 0, pin.oy or 0) end
	return true
end

-- A wide view: a continent or the world (zoomed out): pins let clicks through to the map, so a zone can be clicked into
-- under a flight master (2026-10-04); hovering still shows the tooltip.
local function WideView()
	return Surface.Zoom() < 2.6
end

-- Whether a pin takes the mouse: not while it fades out, not while the canvas is see-through, not while its band is
-- mostly faded; else as the view wants (a wide view lets clicks through). A quest in your log with Blizzard's own pin
-- for it under the pointer (toBlizzard, PassUpdate below) lets its clicks through too, and keeps the hover.
function PinMouse(pin)
	local on = not pin.leaving and not pin.underRing and not Surface.MouseOff() and Surface.BandMouse(pin.band)
	if pin.mouseOn ~= on then
		pin.mouseOn = on
		pin:EnableMouse(on)
		pin.clicksOff = nil
	end
	pin.passClicks = on and pin.passWanted or nil -- (the tooltip's: a wide view's click is the map's)
	-- (2026-11-20, report 211208: a quest objective's icon has no click of its own - QuestObjectives.lua - yet caught the
	-- click a quest pin on it passed on to Blizzard's pin, so four clicks did nothing: it lets clicks through, alone too)
	-- (0.99.384: one with a place has a click of its own since 0.99.381 - the arrow to its spot - and this rule had kept
	-- it from ever arriving on a lone marker. It takes its click now; under a quest pin that passes its click on, it
	-- still lets it through - passBy, Nav.MarkPassBy.)
	local objective = pin.data and pin.data.objective and not pin.data.place and not pin.members
	local off = (pin.passWanted or pin.toBlizzard or pin.passBy or objective) and true or false
	if on and pin.clicksOff ~= off then
		pin.clicksOff = off
		pin:SetMouseClickEnabled(not off)
	end
end
Nav.PinMouseForTest = PinMouse -- (docs/harness/mapunify.lua)

--------------------------------------------------------------------------------
-- A quest in your log: the click is Blizzard's where its own ring lies under ours (2026-11-19; since 0.99.181 ours is
-- unseen under Blizzard's ring on the map underneath, LogQuests.lua LQ.UnderRing, so what lies on the ring now is
-- another pin of ours - a giver, a rare - and the rest below holds for it)
--
-- The user: a click on a quest on the map selects it as the game does (yellow, super-tracked). Since 0.99.137 our pin
-- lies on Blizzard's own quest pin for the same quest on the map underneath (LogQuests.lua LikeBlizzard) and took the
-- pointer, so the click only set our arrow. SpookieUI never super-tracks or watches a quest itself (C_SuperTrack from
-- addon code tainted the objective tracker, measured 2026-11-14). So while the pointer is on our pin AND on Blizzard's
-- pin for the same quest, our pin lets its clicks through (SetMouseClickEnabled(false) on our own frame, as a wide view
-- does): the player's own click lands on Blizzard's pin, which watches and super-tracks it (POIButtonMixin:OnClick;
-- a click on the quest already selected clears the selection, as Blizzard's does). The hover stays ours: the tooltip
-- with the objectives and the quest's area (LogQuests.lua). QuestFollow.lua points the arrow at the quest Blizzard's
-- click super-tracks; LogQuests.lua glides the map there (PassedClick). Where Blizzard has no pin under the pointer
-- (a quest of another zone than the one underneath), the click stays ours: the arrow, and the glide (PickData).
-- Read only: Blizzard's pins listed by the map's own Enumerate, each one's questID field, IsShown and IsMouseOver;
-- nothing of Blizzard's is written, called, hooked or clicked.
--------------------------------------------------------------------------------

C.QUEST_PIN = "QuestPinTemplate" -- (QuestDataProviderMixin:GetPinTemplate)
C.PASS_EVERY = 0.05 -- seconds between two looks while the pointer is on a quest pin

-- Blizzard's quest ring under the pointer, any quest's (0.99.181: one ring, LogQuests.lua OneRing - on the map
-- underneath ours no longer lies on Blizzard's, so a pin of ours on Blizzard's ring is another pin: a giver, a rare).
-- Visible and under the pointer; of two, the top one (the click lands there).
local function BlizzardRingUnder()
	local Plain = ns.Plain
	local map = WorldMapFrame
	if not (map and map.EnumeratePinsByTemplate and map:IsVisible()) then return nil end
	local each, pool, first = map:EnumeratePinsByTemplate(C.QUEST_PIN) -- (a read: the map's active pins of that template)
	if type(each) ~= "function" then return nil end
	local best, level
	for blizzardPin in each, pool, first do
		if Plain(rawget(blizzardPin, "questID"), "number") and blizzardPin:IsVisible() and blizzardPin:IsMouseOver() then
			local at = Plain(blizzardPin:GetFrameLevel(), "number") or 0
			if not level or at > level then best, level = blizzardPin, at end
		end
	end
	return best
end
Nav.BlizzardRingUnder = BlizzardRingUnder

-- The quests in your log a pin carries: its own, then those of the pins on it (the spot's members, zoomed in:
-- Nav.SpotMembers) - the passed click's quest is named after one of them when it is there.
function PassQuests(pin)
	local list = {}
	if pin.members then return list end
	local data = pin.data
	if data and data.logQuest and not data.objective then list[1] = data end
	for _, member in ipairs(pin.spotMembers or {}) do
		if member ~= data and member.logQuest and not member.objective then list[#list + 1] = member end
	end
	return list
end

-- A quest under Blizzard's ring that no pin of ours carries: one table per quest (the same each look: PassUpdate
-- compares them).
local ringQuest = setmetatable({}, { __mode = "v" })
local function RingQuest(id)
	local q = ringQuest[id]
	if not q then
		local title = ns.Plain(C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id), "string")
		q = { logQuest = id, title = title }
		ringQuest[id] = q
	end
	return q
end

-- While a pin passes its click to Blizzard, the other pins of ours on its spot pass theirs too (passBy): our quest
-- pin lies exactly on Blizzard's (LogQuests.lua LikeBlizzard) and would catch the click the giver above it let go
-- (review of 0.99.179, as report 211208's objective icons). on false: the marks this pin set go.
local function MarkPassBy(pin, on)
	local onSpot = {}
	if on then for _, member in ipairs(pin.spotMembers or {}) do onSpot[member] = true end end
	for _, other in pairs(live) do
		if other ~= pin then
			local want = on and other.data and onSpot[other.data] and true or false
			if want and other.passBy ~= pin then
				other.passBy = pin
				PinMouse(other)
			elseif not want and other.passBy == pin then
				other.passBy = nil
				PinMouse(other)
			end
		end
	end
end
Nav.MarkPassBy = MarkPassBy

-- Blizzard changed the map underneath (MapSet, the frame Blizzard's rings change): our quest pins give way to its
-- rings or come back at once, never through the sliced drawing a moment later (0.99.181 review: two rings, or none,
-- at each switch of the map underneath).
function Nav.RingSwap(host)
	local LQ = ns.LogQuests
	if not (LQ and LQ.UnderRing) then return end
	for _, pin in pairs(live) do
		local data = pin.data
		if data and data.logQuest and not pin.members and not pin.leaving then
			local under = LQ.UnderRing(data, host) or nil
			if pin.underRing ~= under then
				pin.underRing = under
				PinMouse(pin)
				local to = under and 0 or data.alpha or 1
				if pin:IsShown() then FadeTo(pin, to, 0) else pin.showTo = to end
			end
		end
	end
end

-- The click of this pin goes to Blizzard's quest ring under the pointer, or is ours again; true when that changed.
-- 0.99.179 (report 20261121-014138): a pin of ours on a quest's ring (the guided giver) took the click, so the quest
-- could not be selected (yellow) there; Blizzard's ring under the pointer wins the click over every pin of ours on it
-- (they stay in the tooltip's "Also here"). Both buttons go (SetMouseClickEnabled on our frame has no one-button form):
-- there the right-click list is not reached, the price of the click Blizzard's ring needs.
function PassUpdate(pin)
	local under, passData
	-- (2026-11-20, plan F1 stage 2: under SpookieUI Map's own view Blizzard's pins lie unseen on a canvas that does not
	-- move with the view: never passed to; the click is ours - the glide and the arrow, PickData)
	if not pin.members and not Surface.OwnWanted() then
		under = BlizzardRingUnder()
		local id = under and ns.Plain(rawget(under, "questID"), "number")
		if id then
			for _, member in ipairs(PassQuests(pin)) do
				if member.logQuest == id then passData = member break end
			end
			passData = passData or RingQuest(id)
		end
	end
	local pass = under ~= nil
	-- (0.99.372: no ring of Blizzard's under the pointer - zoomed out, or a zone beside the one underneath: the click
	-- for the pin's quest is handed to Blizzard's own quest button in the list, QuestClick.lua. A stack only where
	-- the right click still reaches its list.)
	local listData
	local QC = ns.QuestClick
	if QC then
		local quest
		if not pass then
			if pin.members then
				local face = pin.data
				quest = QC.rightPasses and face and face.logQuest and not face.objective and face or nil
			else
				quest = PassQuests(pin)[1]
			end
		end
		if QC.Hover(pin, quest) then listData = quest end
	end
	if (pin.toBlizzard or false) == pass and pin.passData == passData and pin.toList == listData then return false end
	pin.toBlizzard, pin.passData, pin.toList = pass or nil, passData, listData
	PinMouse(pin)
	MarkPassBy(pin, pass)
	return true
end

-- While the pointer is on the pin: looked at again every PASS_EVERY; when the click changed hands the tooltip is drawn
-- again (its click line says whose it is).
WatchPass = Guard(function(self, elapsed)
	self.passWait = (self.passWait or 0) - (elapsed or 0)
	if self.passWait > 0 then return end
	self.passWait = C.PASS_EVERY
	if PassUpdate(self) then
		local enter = self:GetScript("OnEnter") -- own frame: our pin's tooltip again
		if enter then enter(self) end
	end
end)

-- The click line of a quest whose click is Blizzard's: it selects the quest, or clears the selection when it is the
-- selected one (Blizzard's own pin does both). title: the quest's name, when the pin's face is another pin.
function Nav.QuestClickText(questID, title)
	local selected = ns.Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
	if questID and selected == questID then return "Click: clear the selection" .. (title and (" of " .. title) or "") end
	return "Click: select " .. (title or "this quest")
end

local function CountBadgeFor(pin, n)
	if n > 1 then
		local badge = CountBadge(pin)
		if badge.n ~= n then
			badge.n = n
			badge.text:SetText(n)
		end
		local corner = pin.badge and pin.badge:IsShown() and "TOPRIGHT" or "BOTTOMRIGHT"
		if badge.corner ~= corner then
			badge.corner = corner
			badge:ClearAllPoints()
			badge:SetPoint("CENTER", pin, corner, 2, 0)
		end
		badge:Show()
		SizeCountBadge(badge)
	elseif pin.countBadge then
		pin.countBadge:Hide()
	end
end

-- What a pin looks like, as it was last skinned: SetPinLook runs again only when one of these changed.
local LOOK_FIELDS = { "atlas", "icon", "dot", "scale", "aspect", "keepAspect", "rotation", "desaturate", "iconAlpha", "shadow",
	"badge", "badgeIcon", "badgeBox", "number", "numberDark", "outerGlow", "outerGlowScale", "outerGlowAlpha", "square", "hoverGlow", "poi", "chip", "round", "ringIcon" }
local lookVersion = 0 -- up on Nav.RefreshLooks (a setting): everything skinned again
local function LookKept(pin, data)
	local snap = pin.lookSnap
	if not snap or snap.version ~= lookVersion or snap.pinSize ~= Kit.DB().pinSize or snap.px ~= Surface.Px()
		or snap.typeScale ~= pin.typeScale then return false end
	-- (2026-12-14: the tracked quest's yellow disc too - the pin kept its old one when the tracking changed)
	if snap.selected ~= (data.poi ~= nil and Nav.QuestSelected(data)) then return false end
	for i = 1, #LOOK_FIELDS do
		local field = LOOK_FIELDS[i]
		if snap[field] ~= data[field] then return false end
	end
	local c, t = data.color, data.texCoord
	if (c and c[1]) ~= snap.r or (c and c[2]) ~= snap.g or (c and c[3]) ~= snap.b or (c and c[4]) ~= snap.a then return false end
	return (t and t[1]) == snap.t1 and (t and t[2]) == snap.t2 and (t and t[3]) == snap.t3 and (t and t[4]) == snap.t4
end
local function KeepLook(pin, data)
	local snap = pin.lookSnap or {}
	pin.lookSnap = snap
	for i = 1, #LOOK_FIELDS do
		local field = LOOK_FIELDS[i]
		snap[field] = data[field]
	end
	local c, t = data.color, data.texCoord
	snap.r, snap.g, snap.b, snap.a = c and c[1], c and c[2], c and c[3], c and c[4]
	snap.t1, snap.t2, snap.t3, snap.t4 = t and t[1], t and t[2], t and t[3], t and t[4]
	snap.selected = data.poi ~= nil and Nav.QuestSelected(data)
	snap.version, snap.pinSize, snap.px, snap.typeScale = lookVersion, Kit.DB().pinSize, Surface.Px(), pin.typeScale
end

local fadeAlpha = {} -- data.fadeKey -> the icon alpha its pin was last drawn with

--------------------------------------------------------------------------------
-- The guided ring (docs/mockups/route-line.html): Media/Map/SelectRing.png in the route line's colour round the arrow's
-- target, its stroke 5 units clear of the pin's larger side, at alpha 0.9, on a frame of its own just under the guided
-- pin. It lands when a new target is guided (alpha 0 -> 0.9, size 1.15 -> 1, 200 ms ease-out; at once in combat and with
-- Reduce motion); the route line's passing light makes it breathe (Nav.RingPulse).
--------------------------------------------------------------------------------

local guidedPin
local guidedRing
C.RING_FILE = Style.MEDIA .. "Map\\SelectRing.png"
C.RING_FILL = 64 / 56
C.RING_ALPHA, C.RING_GAP = 0.9, 5
C.ROUTE_COLORS = { gold = { 1, 0.82, 0 }, white = { 1, 1, 1 }, cyan = { 0.176, 0.765, 0.878 } }
function Nav.RouteColor()
	return C.ROUTE_COLORS[Kit.DB() and Kit.DB().routeColor] or C.ROUTE_COLORS.gold
end

local function RingRadius()
	if not (guidedPin and guidedPin:IsShown()) then return 0 end
	return math.max(guidedPin:GetWidth(), guidedPin:GetHeight()) / 2 + C.RING_GAP
end

local function SizeRing()
	if not (guidedRing and guidedRing.frame:IsShown()) then return end
	local size = RingRadius() * 2 * C.RING_FILL * (guidedRing.pulse or 1)
	if not guidedRing.pulse and ns.Pixel then size = ns.Pixel.Even(size, Surface.Px()) end
	local alpha = (guidedRing.alpha or C.RING_ALPHA) * (guidedRing.landing or 1)
	if size == guidedRing.shownSize and alpha == guidedRing.shownAlpha then return end
	guidedRing.shownSize, guidedRing.shownAlpha = size, alpha
	guidedRing.texture:SetSize(size, size)
	guidedRing.frame:SetAlpha(alpha)
end

-- A quest pin sized to Blizzard's ring, or back to its own size (LogQuests.lua LQ.CoverRings); the guided ring follows.
function Nav.SizeQuestPin(pin, ring)
	SizePin(pin, ring)
	if pin == guidedPin then SizeRing() end
end

local function ShowGuidedRing()
	-- RestedXP's arrow shows (report 20261117-144506): no ring round our target, as no line leads to it meanwhile
	local yielding = guidedPin and Nav.GuideArrowShown and Nav.GuideArrowShown()
	if not guidedPin or yielding then
		-- stepped aside for RestedXP only: the same target lands again without its landing motion
		if guidedRing then guidedRing.frame:Hide() if not yielding then guidedRing.landed = nil end end
		return
	end
	if not guidedRing then
		local frame = CreateFrame("Frame", nil, Surface.band.always)
		frame:SetAllPoints()
		local texture = frame:CreateTexture(nil, "OVERLAY")
		texture:SetTexture(C.RING_FILE, nil, nil, "TRILINEAR")
		guidedRing = { frame = frame, texture = texture }
	end
	local r = guidedRing
	r.frame:SetFrameLevel(Nav.MapLevel("guidedRing"))
	r.texture:SetVertexColor(unpack(Nav.RouteColor()))
	if r.on ~= guidedPin then
		r.on = guidedPin
		r.texture:ClearAllPoints()
		r.texture:SetPoint("CENTER", guidedPin, "CENTER")
	end
	r.shownSize = nil
	r.frame:Show()
	local Motion = ns.Motion
	if r.landed ~= Kit.Target() then
		r.landed = Kit.Target()
		if Motion and not Motion.reduced and not InCombatLockdown() then
			Motion.Run(r, "land", 0.2, 0, function(p)
				r.landing, r.pulse = p, 1.15 - 0.15 * p
				SizeRing()
			end, function() r.landing, r.pulse = nil, nil SizeRing() end, Motion.EaseOut)
			return
		end
	end
	SizeRing()
end

-- The guided pin on this map, for the route line: its centre on the canvas (canvas units from the canvas's top left),
-- the ring's radius in canvas units at the zoom now, and its radius on screen; nil when the target has no pin here.
function Nav.GuidedRing()
	if not (guidedPin and guidedPin:IsShown() and overlay and guidedPin.cx) then return nil end
	local r = RingRadius()
	return guidedPin.cx, guidedPin.cy, r / (Surface.Scale() or 1), r
end

Nav.RefreshGuidedRing = ShowGuidedRing -- RouteLine.lua GuideChanged: RestedXP's arrow came or went

function Nav.GuidedData() return guidedPin and guidedPin:IsShown() and guidedPin.data or nil end

function Nav.RingPulse(size, alpha)
	if not guidedRing then return end
	guidedRing.pulse, guidedRing.alpha = size, alpha
	SizeRing()
end

--------------------------------------------------------------------------------
-- The layout: still stacks zoomed out; zoomed in every pin on its own spot, the most important on top (0.99.124)
--
-- The user, 2026-11-15, after 0.99.123 in game ("..."): pins stay
-- fixed at their world spot and never move by themselves. 0.99.116's spread (rings round the most important pin,
-- worked out 0.2 s after the view stood still, pins gliding there) is gone, and so are the glides. Under
-- SPREAD_FROM (MapSurface.lua, the zone band's zoom) pins closer than a marker's seen size form a stack with a count
-- that never moves; from there on nothing merges: overlapping pins lie on each other, the one of the higher priority
-- on top (Z by priority: turn-ins over everything, then travel, the other quests, services - 0.99.405, 0.99.407), and the top one's tooltip lists everything at that spot.
-- A pin only fades in or out (FADE_IN / FADE_OUT, 100 ms; none in combat or with Reduce motion).
--------------------------------------------------------------------------------

local REACH = 18 -- pins closer than this (screen units at marker size 18, 100 % size) overlap
local faces, members, sx, sy, placedX, placedY, cxOf, cyOf = {}, {}, {}, {}, {}, {}, {}, {}
local layoutZoom, layoutScale
local lastZoomedOut = false
Nav.LayoutStats = { faces = 0, moved = 0, stacks = 0 }

-- Every item's place on the view now (screen units, y down) into sx, sy; false when it has none.
local function ScreenPoints(width, height)
	wipe(sx) wipe(sy) wipe(cxOf) wipe(cyOf)
	local world = Surface.mode ~= "canvas"
	-- (pin engine stage 2: the view as it is when the layout starts, for every item - this runs in slices and the view may
	-- zoom between them now that layouts run while it moves; points from two zooms put pins under each other that are
	-- apart, docs/harness/mapinvariants.lua "1 monotonic")
	local scale = Surface.Scale() or 1
	local h0, v0 = Surface.Scroll()
	for n, data in ipairs(items) do
		if n % 64 == 0 then Breathe() end
		local cx, cy
		if world and itemC[data] then cx, cy = Surface.Project(itemC[data], itemN[data], itemW[data]) end
		if not cx and hxOf[data] then cx, cy = hxOf[data] * width, hyOf[data] * height end
		if cx and Surface.Finite(cx) and Surface.Finite(cy) then
			sx[data], sy[data] = (cx - h0) * scale, (cy - v0) * scale
			cxOf[data], cyOf[data] = cx, cy -- (the guided pin's canvas point: the route line's ring clearance)
		end
	end
end

local function ByPrio(a, b)
	local pa, pb = prioOf[a] or PRIO.service, prioOf[b] or PRIO.service
	if pa ~= pb then return pa < pb end
	-- (0.99.624, report 20261224-051234: a giver with only low-level quests - data.low, AvailableQuests.lua - stood over
	-- one with a quest for the character's level, by its name's order: among equals the low one goes after)
	if (a.low and true or false) ~= (b.low and true or false) then return not a.low end -- (Nav.ByPrio: docs/harness/reports1224.lua)
	return (keyOf[a] or "") < (keyOf[b] or "")
end
Nav.ByPrio = ByPrio

-- The faces and their members: zoomed out, stacks per group (the face its highest member); else every item its own.
-- An item whose band is not seen at this zoom (0.99.124) is a face of its own that takes no part: before, the zone
-- band's unseen pins stood in the stacks and the spread at continent zoom, pushing the seen ones off their spots.
-- The reach is the spread's (REACH, the seen size of a marker), so two stacks never overlap either.
local hiddenFace = {}
-- 0.99.127 (the user, 2026-11-15: "..."; Thunder Bluff a heap):
--   * zoomed in, a pin lying on another's middle (closer than COVER of a marker's seen size) is under it: hidden and
--     listed with the top one (its count and tooltip), so a city at its first zoom is no heap; pins only partly on
--     each other both show, the more important on top. Zoomed out, stacks per group as before (a marker's size);
--   * hysteresis: a thing that was under a face at the last layout stays under it until it is SPLIT x the reach away,
--     so a still view or a small zoom step never splits and joins the same stack; zoomedOut itself switches at
--     SPREAD_FROM -/+ 10 % (Layout).
local COVER, SPLIT = 0.5, 1.3
local NEAR = 25 -- yards: the same thing (title, continent) read off two maps
local underOf = {} -- thing key -> the key of the face it was under at the last layout
local faceBefore = {} -- thing key -> true: a pin of its own (of a seen band) at the last layout
local stackZoom, stackK -- the zoom and the Icon size factor of the last layout
local workedZoom -- the zoom the stacks were last worked out at (a layout that keeps them leaves it; review of 0.99.458)
-- (0.99.458, the user 2026-12-08: "...") How far the zoom may
-- move from the last stacks' before they are worked out again while the view still moves: 10 %. Before, stacks were
-- worked out only once the view stood still, so a zoom showed the old stacks (and their sizes) until then.
C.RESTACK = 0.1
-- Returns "in" or "out" (the way the zoom went since), or false.
function Nav.ZoomedPastStacks(zoom)
	if not workedZoom then return false end
	zoom = zoom or Surface.Zoom()
	if type(zoom) ~= "number" or zoom <= 0 then return false end
	local r = zoom / workedZoom
	if r > 1 + C.RESTACK then return "in" end
	if r < 1 / (1 + C.RESTACK) then return "out" end
	return false
end
-- The stacks' mode for a layout while the view moves: kept as they are while it pans (true); zoomed in past them,
-- "split" - a stack may split, nothing joins (a thing drawn on its own never goes under another as you come closer:
-- docs/harness/mapinvariants.lua "1 monotonic"); zoomed out past them, worked out anew (nil: joins as you go out).
function Nav.MovingStackMode()
	local way = Nav.ZoomedPastStacks()
	if way == "in" then return "split" end
	if way == "out" then return nil end
	return true
end
-- (pin engine stage 2) The last layout's own pins also by name and continent (nearOf's base) with their yards: a thing
-- read off another map since (a zone's answer coming in mid-zoom, where the continent's was) has a new key a few yards
-- off; it is still the pin of its own it was - as Layout's own match below finds its pin. Without this, zooming in fast
-- put givers under a turn-in (docs/harness/mapinvariants.lua "1 monotonic").
local faceBeforeAt = {} -- base -> { { north, west }, ... }
local function WasFace(data)
	if faceBefore[keyOf[data]] then return true end
	local near = nearOf[data]
	local list = near and faceBeforeAt[near[1]]
	if not list then return false end
	for i = 1, #list do
		local p = list[i]
		if math.abs(p[1] - near[2]) <= NEAR and math.abs(p[2] - near[3]) <= NEAR then return true end
	end
	return false
end
-- keep (pin engine stage 2): a layout while the view moves (new zones in reach) keeps the stacks as they are - a thing
-- that was a pin of its own stays one, a thing under a face stays under it while that face is there; only things new
-- to the map are stacked. The stacks are worked out anew once the view stands still (Settle), as before stage 2.
local function Stack(zoomedOut, k, zoom, keep)
	wipe(faces)
	wipe(hiddenFace)
	local faceByKey = keep == true and {} or nil
	local sorted = {}
	for _, data in ipairs(items) do if sx[data] then sorted[#sorted + 1] = data end end
	table.sort(sorted, ByPrio)
	local reach = REACH * k * Surface.SizeAt(zoom) * (zoomedOut and 1 or COVER)
	local stacks = 0
	local seenBand = {}
	for _, name in ipairs(Surface.BANDS or { "always", "zone" }) do seenBand[name] = name == "always" or Surface.BandSeen(name, zoom) end
	-- (0.99.133: the faces a thing may join in a grid of cells the size of the widest reach, so each thing looks at the
	-- nine cells round it, not at every face: the scan over all faces was O(n^2), 30+ ms for a city and its zones)
	local cell = math.max(1, reach * SPLIT)
	-- (a larger Icon size is as a zoom out: the pins grow onto each other)
	local zoomingOut = stackZoom ~= nil and (zoom < stackZoom - 1e-6 or k > stackK + 1e-9)
	local grid, order = {}, {}
	for n, data in ipairs(sorted) do
		if n % 16 == 0 then Breathe() end
		local into
		local seen = seenBand[bandOf[data] or "zone"] ~= false
		if not seen then hiddenFace[data] = true end
		local joins = seen and not data.alone and prioOf[data] ~= PRIO.guided
		local x, y = sx[data], sy[data]
		local gx, gy = math.floor(x / cell), math.floor(y / cell)
		if joins and keep == true then
			local was = underOf[keyOf[data]]
			local old = was and faceByKey[was]
			-- (no new stack while it moves: a layout begun at one zoom ends at another, and a join worked out for the first is
			-- wrong at the second - a giver went under its turn-in zooming in, mapinvariants "1 monotonic")
			if old and groupOf[old] == groupOf[data] then into = old else joins = false end
		end
		if joins and not into then
			local g = groupOf[data]
			local was = underOf[keyOf[data]]
			local wasFace = WasFace(data)
			local best
			for i = gx - 1, gx + 1 do
				local column = grid[i]
				if column then
					for j = gy - 1, gy + 1 do
						local list = column[j]
						if list then
							for _, face in ipairs(list) do
								-- (0.99.133, the map's invariants: a pin of its own last time goes under another only as you zoom
								-- out, and only under one that was a pin of its own too - a stack splitting as you zoom in, or a
								-- second layout at the same zoom, never swallows the pin beside it)
								if groupOf[face] == g and (not wasFace or (zoomingOut and WasFace(face))) and (not best or order[face] < order[best])
									and (keep ~= "split" or (was ~= nil and was == keyOf[face])) then -- (split: only back under the face it was under) -- (0.99.133: inside one group at every zoom, so a zoom in only splits: a quest never goes under a flight master as you come closer)
									local r = (was ~= nil and was == keyOf[face]) and reach * SPLIT or reach
									if math.abs(sx[face] - x) < r and math.abs(sy[face] - y) < r then best = face end
								end
							end
						end
					end
				end
			end
			into = best
		end
		if not joins then into = nil end
		if into then
			local list = members[into]
			if #list == 1 then stacks = stacks + 1 end
			list[#list + 1] = data
		else
			faces[#faces + 1] = data
			order[data] = #faces
			members[data] = { data }
			if faceByKey then faceByKey[keyOf[data]] = data end
			if joins then
				local column = grid[gx]
				if not column then column = {} grid[gx] = column end
				local list = column[gy]
				if not list then list = {} column[gy] = list end
				list[#list + 1] = data
			end
		end
	end
	wipe(underOf)
	wipe(faceBefore)
	wipe(faceBeforeAt)
	-- (0.99.134, review: kept with the faces they belong to, at the end - a layout dropped in its slices keeps the last
	-- whole one's zoom)
	stackZoom, stackK = zoom, k
	if keep ~= true then workedZoom = zoom end
	for _, face in ipairs(faces) do
		local list = members[face]
		if not hiddenFace[face] then
			faceBefore[keyOf[face]] = true
			local near = nearOf[face]
			if near then
				local list = faceBeforeAt[near[1]]
				if not list then list = {} faceBeforeAt[near[1]] = list end
				list[#list + 1] = { near[2], near[3] }
			end
		end
		for i = 2, #list do underOf[keyOf[list[i]]] = keyOf[face] end
	end
	Nav.LayoutStats.stacks = stacks
	return faces
end

-- The number under a stack (0.99.183, the user 2026-11-21): how many kinds of thing it holds, not how many things -
-- four repair vendors side by side are one kind (no number), four repair vendors and an innkeeper are two. Quests are
-- the one exception: each quest counts (a giver's "!", a quest in your log, a locked quest). A trainer's kind is what
-- it teaches (its role line) and a battlemaster's its battleground (0.99.513), every other thing's its layer.
local QUEST_LAYERS = { availableQuests = true, dungeonQuests = true, lockedQuests = true, logQuests = true }
local TRAINER_LAYERS = { class = true, profession = true, weaponmaster = true, riding = true, battlemaster = true }
local function KindsIn(list)
	local kinds, n = {}, 0
	for i = 1, #list do
		local d = list[i]
		local layer = layerOf[d] or ""
		if QUEST_LAYERS[layer] or d.logQuest then
			n = n + 1
		else
			local kind = layer
			if TRAINER_LAYERS[layer] then kind = layer .. ":" .. tostring(d.lines and d.lines[1] or d.title) end
			if not kinds[kind] then kinds[kind] = true n = n + 1 end
		end
	end
	return n
end
Nav.KindsInForTest = KindsIn

-- One face (a stack or a single thing) on its pin: data, look, band, level, count and offset.
local function ShowFace(pin, face, list, passClicks, width, height, fade, ox, oy)
	local n = #list
	pin.passWanted = passClicks
	local data = face
	pin.data = data
	if n > 1 then
		local memberList = pin.memberList or {}
		pin.memberList = memberList
		wipe(memberList)
		for i = 1, n do memberList[i] = list[i] end
		pin.members = memberList
	else
		pin.members = nil
	end
	pin.rank, pin.prio, pin.tracked = rankOf[data] or RANK.services, prioOf[data] or PRIO.service, trackedOf[data] or prioOf[data] == PRIO.guided
	local band = bandOf[data] or "zone"
	if pin.band ~= band then
		pin.band = band
		pin:SetParent(Surface.band[band])
		pin.level = nil
	end
	-- (0.99.181, one ring: a quest of the map underneath whose ring Blizzard draws: ours unseen, no mouse; LogQuests.lua)
	pin.underRing = (not pin.members and ns.LogQuests and ns.LogQuests.UnderRing and ns.LogQuests.UnderRing(data)) or nil
	PinMouse(pin)
	pin.typeScale = Nav.TypeScale(Nav.TypeKey(layerOf[data]))
	if not LookKept(pin, data) then
		SetPinLook(pin, data)
		SizePin(pin)
		KeepLook(pin, data)
		stats.looks = stats.looks + 1
	end
	if ns.LogQuests and ns.LogQuests.WatchRing then ns.LogQuests.WatchRing(pin, data) end
	local prio = pin.prio
	-- (0.99.407: a turn-in first - a tracked or guided one too; data.poi, as the guided item's prio is PRIO.guided)
	local level = (prio == PRIO.turnin or (data.poi == "turnin" and not data.behind)) and "turnin" or prio == PRIO.guided and "guided"
		or (pin.tracked or prio == PRIO.step) and "tracked" or prio == PRIO.behind and "behind"
		or prio <= PRIO.ride and "travel" or prio <= PRIO.giver and "ordinary" or prio <= PRIO.rare and "guide" or "service" -- (0.99.127: a locked quest under the quests; 0.99.380: a turn-in over them)
	local at = Nav.MapLevel(level)
	if pin.level ~= at then
		pin.level = at
		SetPinLevel(pin, at)
	end
	if prio == PRIO.guided then guidedPin = pin end
	pin.cx, pin.cy = cxOf[data], cyOf[data]
	-- The icon's own alpha for the same thing (data.fadeKey: a book picked up) fades over 200 ms.
	local Motion = ns.Motion
	local key = data.fadeKey
	if key ~= nil then
		local faded = data.iconAlpha and pin.icon or nil
		local was, now = fadeAlpha[key], data.iconAlpha or data.alpha or 1
		fadeAlpha[key] = now
		if faded and was and was ~= now and Motion and fade then
			faded:SetAlpha(was)
			Motion.Run(pin, "fade", 0.2, 0, function(p) faded:SetAlpha(was + (now - was) * p) end)
		elseif Motion then
			Motion.Stop(pin, "fade")
		end
	end
	CountBadgeFor(pin, n > 1 and KindsIn(list) or n)
	if not Hang(pin, data, width, height) then return false end
	local px = Surface.Px()
	if ns.Pixel then ox, oy = ns.Pixel.Snap(ox, px), ns.Pixel.Snap(oy, px) end
	GlideTo(pin, ox, oy, (fade and pin:IsShown()) and C.GLIDE or 0)
	-- Its alpha: a pin new to the view fades in, a pin that was leaving comes back.
	local target = pin.underRing and 0 or data.alpha or 1
	if not pin:IsShown() then
		-- (0.99.137, the user: icons "...", in steps: a pin new to the view waits for the end of its
		-- layout, Layout's ShowNew, so all of a drawing's new pins come in the same frame however many slices it took)
		pin.alphaNow = 0
		pin:SetAlpha(0)
		newPins[#newPins + 1] = pin
		pin.showTo, pin.showFade = target, fade
	elseif pin.fadeTo ~= target or pin.alphaNow ~= target then
		if pin.fadeT and pin.fadeTo == target then -- (already on its way)
		else FadeTo(pin, target, fade and C.FADE_IN or 0) end
	end
	return true
end

-- The pins for the items now: stacks or the spread for this zoom, pins kept by key, the rest leaving. fade: real
-- changes fade and moves glide (never in combat, with Reduce motion or as the map opens).
-- Whether a pin's thing is on the view now (a marker's size of slack): from its canvas point and the view as it is this
-- frame - a drawing in slices ends frames after its screen points were taken, the view moved meanwhile.
local function OnView(data, w, h)
	local cx, cy = data and cxOf[data], data and cyOf[data]
	local x, y = cx and Surface.ScreenOf(cx, cy)
	if not y then return true end -- (no point: as before, faded)
	return x >= -REACH and y >= -REACH and x <= w + REACH and y <= h + REACH
end
-- Stacks that split and join (0.99.458, the user 2026-12-08 picked "..."): a thing leaving a stack as
-- you zoom in starts on the stack's spot and glides out to its own while it fades in; a thing going under a stack as
-- you zoom out glides onto it while it fades out. Only over a stack's own reach (a marker or two), so nothing flies
-- across the map (the user, 2026-11-15). The offset is in the pin's band units: screen units over the band's scale.
local splitFrom = {} -- thing key -> the key of the face it was under at the last layout (Layout's copy of underOf)
local function GlideOffset(fromCx, fromCy, toCx, toCy, k)
	local fx, fy = Surface.ScreenOf(fromCx, fromCy)
	local tx, ty = Surface.ScreenOf(toCx, toCy)
	if not (fx and tx) then return nil end
	local dx, dy = fx - tx, fy - ty
	local most = REACH * 2 * k * (Surface.bandScale or 1)
	if dx * dx + dy * dy > most * most or (dx == 0 and dy == 0) then return nil end
	local bs = math.max(0.1, Surface.bandScale or 1)
	return dx / bs, dy / bs
end
local function ShowNew()
	-- (pin engine stage 2, review: most new pins lie in the reach's margin, off the view: they come in at once - a fade
	-- nobody sees costs a SetAlpha a frame per pin)
	local w, h = Surface.ViewSize()
	for i = 1, #newPins do
		local pin = newPins[i]
		newPins[i] = nil
		if pin.key and not pin.leaving then
			pin:Show()
			if pin.showFade and OnView(pin.data, w, h) then
				FadeTo(pin, pin.showTo or 1, C.FADE_IN)
				stats.fadesIn = stats.fadesIn + 1
				local from = pin.splitFrom -- (out of the stack it was under: from its spot to its own, the view as it is now)
				local dx, dy
				if from and from.cx and pin.cx then dx, dy = GlideOffset(from.cx, from.cy, pin.cx, pin.cy, (Kit.DB().pinSize or 18) / 18) end
				if dx then
					PointPin(pin, dx, dy)
					GlideTo(pin, 0, 0, C.GLIDE)
					stats.splits = (stats.splits or 0) + 1
				end
			else
				FadeTo(pin, pin.showTo or 1, 0)
			end
		end
		pin.splitFrom = nil
	end
end

local function Layout(fade, keep)
	local t0 = clock()
	wipe(newPins)
	if Still() or Surface.Off("fades") then fade = false end
	if not fade then EndMotion() end
	stats.regroups = stats.regroups + 1
	stats.spreads = stats.spreads + 1
	local width, height = Surface.width or 0, Surface.height or 0
	local zoom = Surface.Zoom() -- (stage 2: read with the screen points' view, before ScreenPoints' slices)
	layoutZoom, layoutScale = zoom, Surface.Scale()
	ScreenPoints(width, height)
	local k = (Kit.DB().pinSize or 18) / 18
	-- (hysteresis: once zoomed out, it stays so up to SPREAD_FROM + 10 %; once in, down to SPREAD_FROM - 10 %)
	local edge = Surface.SPREAD_FROM * (lastZoomedOut and 1.1 or 0.9)
	local zoomedOut = zoom < edge
	lastZoomedOut = zoomedOut
	wipe(members)
	wipe(splitFrom)
	if fade then for thing, face in pairs(underOf) do splitFrom[thing] = face end end
	Stack(zoomedOut, k, zoom, keep)
	wipe(placedX) wipe(placedY) -- (every pin on its own spot: no offsets since 0.99.124)
	local moved = 0
	Nav.LayoutStats.faces, Nav.LayoutStats.moved = #faces, 0
	local passClicks = WideView()
	guidedPin = nil
	local seen = {}
	-- The live pins by their thing's name and continent (near[1]): a pin finds its thing a yard over among those only.
	local byBase = {}
	for oldKey, other in pairs(live) do
		local at = other.near
		if at then
			local list = byBase[at[1]]
			if not list then list = {} byBase[at[1]] = list end
			list[#list + 1] = oldKey
		end
	end
	for faceIndex, face in ipairs(faces) do
		if faceIndex % 8 == 0 then Breathe() end
		local key = keyOf[face]
		local pin = live[key]
		local near = not pin and nearOf[face]
		if near then
			for _, oldKey in ipairs(byBase[near[1]] or {}) do
				local other = live[oldKey]
				local at = other and other.near
				-- (0.99.127: within NEAR yards - the same flight master or quest read off a zone's and a continent's map
				-- lands a few yards apart; a new key for it made a new pin, fading out and in on each zoom across)
				if not seen[oldKey] and at and math.abs(at[2] - near[2]) <= NEAR and math.abs(at[3] - near[3]) <= NEAR then
					live[oldKey], live[key], other.key, pin = nil, other, key, other
					break
				end
			end
		end
		local fresh = pin == nil
		if fresh then
			pin = AcquirePin()
			pin.key = key
			pin.leaving = nil
			live[key] = pin
		elseif pin.leaving then
			pin.leaving = nil
		end
		seen[key] = true
		pin.near = nearOf[face]
		pin.splitFrom = nil
		if fresh and fade then
			local was = splitFrom[key]
			local from = was and live[was]
			if from and from ~= pin and not from.leaving and from:IsShown() and from.cx then pin.splitFrom = from end
		end
		if not ShowFace(pin, face, members[face], passClicks, width, height, fade, placedX[face] or 0, placedY[face] or 0) then
			live[key], seen[key] = nil, nil
			pin.leaving = true
			ReleasePin(pin)
		end
	end
	for key, pin in pairs(live) do
		if not seen[key] then
			live[key] = nil
			pin.leaving = true
			PinMouse(pin)
			if fade and pin:IsShown() and OnView(pin.data, Surface.ViewSize()) then -- (off the view: gone at once, stage 2)
				FadeTo(pin, 0, C.FADE_OUT)
				stats.fadesOut = stats.fadesOut + 1
				local into = underOf[key]
				local face = into and live[into]
				if face and face ~= pin and face.cx and pin.cx then -- (under a stack now: onto its spot)
					local dx, dy = GlideOffset(face.cx, face.cy, pin.cx, pin.cy, k)
					if dx then
						GlideTo(pin, dx, dy, C.GLIDE) -- (from its own spot: a home offset is 0)
						stats.joins = (stats.joins or 0) + 1
					end
				end
			else
				ReleasePin(pin)
			end
		end
	end
	wipe(members)
	ShowNew()
	ShowGuidedRing()
	local shown = 0
	for _ in pairs(live) do shown = shown + 1 end
	Nav.shownPins = shown
	if Nav.tracing then Nav.Trace("layout", { ms = clock() - t0, pins = shown, moved = moved, stacks = Nav.LayoutStats.stacks }) end
end

-- The pins lying on this one now (zoomed in, no stacks: 0.99.124): every live pin of a seen band whose spot on screen
-- is within a marker's seen size of this one's, this one first, then by priority; nil when it is alone. From the last
-- layout's screen points (sx, sy), scaled by the zoom since. Read when the pointer comes onto a pin, never per frame.
function Nav.SpotMembers(pin)
	local data = pin and pin.data
	local x, y = data and sx[data], data and sy[data]
	if not (x and y) or pin.members then return nil end
	local now = Surface.Scale()
	local f = (now and layoutScale and layoutScale > 0) and now / layoutScale or 1
	local db = Kit.DB()
	local reach = REACH * ((db and db.pinSize or 18) / 18) * Surface.SizeAt(Surface.Zoom())
	local list
	for _, other in pairs(live) do
		local od = other.data
		if other ~= pin and od and not other.leaving and other:IsShown() and Surface.BandSeen(other.band or "zone") then
			local ox, oy = sx[od], sy[od]
			-- (0.99.514: dots of one found thing are never a list of each other - a dot keeps its own short tooltip and its
			-- right-click; a dot is half a marker's size, so it lies on another pin only that close)
			local r = (data.foundDot or od.foundDot) and reach / 2 or reach
			if ox and oy and not (data.foundDot and od.found == data.found) and math.abs(ox - x) * f < r and math.abs(oy - y) * f < r then
				list = list or {}
				for _, member in ipairs(other.members or { od }) do list[#list + 1] = member end
			end
		end
	end
	if not list then return nil end
	table.sort(list, function(a, b)
		local pa, pb = prioOf[a] or PRIO.service, prioOf[b] or PRIO.service
		if pa ~= pb then return pa < pb end
		return (a.title or "") < (b.title or "")
	end)
	table.insert(list, 1, data)
	return list
end

-- The members of a stack or spot list the hover leaves out: { [member] = true }. A quest objective's icon
-- (QuestObjectives.lua, objLines with quest and obj) whose every line is a quest in your log listed there (its own pin
-- names the objectives) or an objective an earlier icon in the list already named (2026-11-20: one row per spawn
-- point and per mob - "The Love Potion / Giant Silver Vein" five times in Azshara, Weldon Barov's head four times).
function Nav.SpotHidden(list)
	local hidden, quests, seen = {}, {}, {}
	for _, m in ipairs(list or {}) do
		if not m.objective and m.logQuest then quests[m.logQuest] = true end
	end
	for _, m in ipairs(list or {}) do
		if m.objective and type(m.objLines) == "table" and #m.objLines > 0 then
			local new = false
			for _, l in ipairs(m.objLines) do
				local key = tostring(l.quest) .. "|" .. tostring(l.obj or l.text)
				if not (quests[l.quest] or seen[key]) then new = true end
				seen[key] = true
			end
			if not new then hidden[m] = true end
		end
	end
	-- (2026-11-30, report 032541: "The Corrupter / Maurin Bonesplitter" three times - one pin per spawn point of the same
	-- giver. A row that says what an earlier row said already is left out.)
	local rows = {}
	for _, m in ipairs(list or {}) do
		if not hidden[m] and not m.stackLines and m.title then
			local role = m.roles and m.roles[1]
			local key = m.title .. "|" .. tostring(role and role.text or (m.lines and m.lines[1]) or "")
			if rows[key] then hidden[m] = true else rows[key] = true end
		end
	end
	return hidden
end

-- The drawings of other modules on the canvas (the rare's patrol), with the canvas scale they are drawn for.
local function RunDrawings(canvasScale)
	overlay.drawnScale = canvasScale
	for _, fn in ipairs(drawings) do
		local ok, err = pcall(fn, overlay, shownMap, canvasScale, Surface.width, Surface.height)
		if not ok and not ns.navDrawErrorShown then
			ns.navDrawErrorShown = true
			ns.HandleError(err)
			ns.Print("map drawing failed (shown once): " .. tostring(err))
		end
	end
end

local function RunSurfaceDrawings(canvasScale)
	for _, fn in ipairs(surfaceDrawings) do
		local ok, err = pcall(fn, shownMap, canvasScale)
		if not ok and not ns.navDrawErrorShown then
			ns.navDrawErrorShown = true
			ns.HandleError(err)
			ns.Print("map drawing failed (shown once): " .. tostring(err))
		end
	end
end

-- Everything drawn for the map now. reason: "open", "host", "refresh", "zones", "settle", "reach" (new zones while the
-- view moves: the stacks kept, stage 2); fade: real changes fade.
local function Redraw(canvasScale, fade, reason)
	local t0 = clock()
	Surface.Crumb("draw " .. tostring(reason))
	local width, height = overlay:GetParent():GetSize()
	local wasMode = Surface.mode
	Surface.SetHost(shownMap, width, height)
	if wasMode ~= nil and wasMode ~= Surface.mode then fade = false end -- (every pin hangs from another anchor now)
	if Surface.mode ~= "world" then fade = false end -- (canvas anchors: placed per map underneath, as before stage 2)
	if Nav.tracing then wipe(Nav.traceLayers) wipe(Nav.traceLayerMs) end
	CollectItems(shownMap)
	Surface.Crumb("layout")
	-- (stage 2: while the view pans the stacks stay as they are; 0.99.458: not once the zoom has moved RESTACK past the
	-- last stacks' - a zoom works them out at once, Nav.ZoomedPastStacks)
	local keep = nil
	if reason == "reach" or C.viewMoving then keep = Nav.MovingStackMode() end
	Layout(fade, keep)
	-- (after the layout: a drawing in slices shows nothing on a new canvas before its pins are placed; 0.99.134, review:
	-- and only for the map now on screen - a drawing for a map already left keeps the surface blank for the next one)
	if shownMap == WorldMapFrame:GetMapID() then Surface.Blank(false) end
	Surface.Crumb("canvas drawings")
	RunDrawings(canvasScale)
	Surface.Crumb("surface drawings")
	RunSurfaceDrawings(canvasScale)
	Surface.Crumb("drawn")
	if Nav.tracing then
		-- (0.99.137: each layer's own time too - the recorder had the counts only - and the collect's and the layout's
		-- own cost apart from the frames a drawing in slices spreads over)
		local parts, times = {}, {}
		for key, n in pairs(Nav.traceLayers) do if n > 0 then parts[#parts + 1] = key .. "=" .. n end end
		for key, ms in pairs(Nav.traceLayerMs) do if ms >= 0.5 then times[#times + 1] = ("%s=%.1f"):format(key, ms) end end
		table.sort(parts)
		table.sort(times)
		Nav.Trace("collect", { reason = reason or "?", ms = clock() - t0, items = #items, zones = #neighbours, layers = table.concat(parts, " ") })
		-- (SpookieProbe's map recorder keeps a "layers" string of key=whole numbers: each layer's milliseconds so)
		wipe(times)
		for key, ms in pairs(Nav.traceLayerMs) do if ms >= 0.5 then times[#times + 1] = ("%s=%d"):format(key, math.floor(ms + 0.5)) end end
		table.sort(times)
		if #times > 0 then Nav.Trace("layerms", { layers = table.concat(times, " ") }) end
	end
end

-- The view stood still for SETTLE seconds after a zoom or a pan: stacks or the spread for this zoom, the canvas
-- drawings for this zoom, the zones the stitched view reaches now.
C.SETTLE = 0.15 -- (0.99.458: 0.2 until then; the still time also runs while a drawing does, UpdateOverlay)
local function SameList(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do if a[i] ~= b[i] then return false end end
	return true
end
local function ReachChanged(canvasScale)
	if not Surface.stitched then return false end
	local x0, y0, x1, y1 = Surface.ViewRect(Surface.width, Surface.height, canvasScale)
	if not SameList(Surface.Reached(x0, y0, x1, y1), neighbours) then return true end
	-- (zoomed out with a kind set to Always: the zones in view asked for it changed)
	if not Surface.zonesAsked and AlwaysLayers() then return not SameList(Surface.FarZones(x0, y0, x1, y1), farAsked) end
	return #farAsked > 0
end
local function Settle(canvasScale)
	StartJob(function()
		if (Surface.OpenMap() ~= nil) ~= (Surface.stitched == true) then
			Redraw(canvasScale, true, "settle") -- OpenMap's stitched map came or went
		elseif ReachChanged(canvasScale) then
			Redraw(canvasScale, true, "zones")
		else
			Layout(true)
		end
		if overlay.drawnScale ~= canvasScale then RunDrawings(canvasScale) end
	end, "settle")
end

-- Every frame the map is open and something of ours is on it (the overlay's OnUpdate). No table, closure or string is
-- made here unless something changes: docs/harness/mapsurface.lua counts it.
C.REFRESH_GAP = 0.1 -- a refresh collects at most this often (quest data answers come in bursts)
C.REACH_EVERY = 0.15 -- seconds: while the view moves, how often the zones in reach are looked at (stage 2)
-- (the zones in view: looked at every REACH_EVERY while the view moves, and once it stands still, Settle)
local view = { scale = nil, h = 0, v = 0, moving = false, still = 0 }
local function UpdateOverlay(self, elapsed)
	local mapID = WorldMapFrame:GetMapID()
	local canvasScale = Surface.Scale()
	if not canvasScale then return end
	local h, v = Surface.Scroll()
	elapsed = elapsed or 0
	if elapsed > 0 then sliceFlag = false end
	sinceCollect = sinceCollect + elapsed
	self.skipOpen = nil
	-- (plan F1: the own frame came or went under an open map - a dungeon's map put up and back: drawn again)
	if Surface.ownWanted ~= nil and Surface.OwnWanted() ~= Surface.ownWanted and not self.dirty then self.dirty = "host" end
	if Surface.FollowCanvas(ns.Plain(self:GetParent():GetAlpha(), "number")) then
		for _, pin in pairs(live) do PinMouse(pin) end
	end
	if InCombatLockdown() and #moving > 0 then EndMotion() end
	StepMotion(elapsed)
	-- The view's own bookkeeping, every frame, a drawing running or not (pin engine stage 2, review: a running drawing
	-- skipped it - the route line's OnMove and the drawings on a zoom went stale, and the reach was looked at only
	-- between drawings). No table is made here.
	local viewMoved = canvasScale ~= view.scale or h ~= view.h or v ~= view.v
	C.viewMoving = view.moving or viewMoved -- (read by Redraw: any drawing while it moves keeps the stacks)
	if viewMoved then
		local zoomed = canvasScale ~= view.scale
		view.scale, view.h, view.v, view.moving, view.still = canvasScale, h, v, true, 0
		for i = 1, #moveListeners do moveListeners[i](canvasScale) end
		if zoomed then
			-- (0.99.458: the stacks follow the zoom while it moves - worked out again each time it is RESTACK past them)
			if Nav.ZoomedPastStacks() then view.restackDue = true end
			local drawn = self.drawnScale
			if #drawings > 0 and drawn and math.abs(canvasScale - drawn) / drawn > 0.12 then RunDrawings(canvasScale) end
		end
		-- (the user 2026-12-03: "...": the zones coming into reach are looked at every
		-- REACH_EVERY seconds while it moves, not once it stands still; asked as soon as no drawing runs)
		view.reach = (view.reach or 0) + elapsed
		if view.reach >= C.REACH_EVERY then view.reach, view.reachDue = 0, true end
	end
	-- A drawing in slices (above): its next slice; the bands follow the zoom meanwhile, nothing else starts. 0.99.134
	-- (review of 0.99.133): a drawing for a map no longer underneath (Blizzard's MapSet in between) is dropped - its pins
	-- would land on the new map's canvas - and the new map's drawing starts at once; one slice a frame at most, so a
	-- frame that ran one (or the MapSet timer's extra call in the same frame) starts nothing more.
	-- (on the canvas modes only: there a pin hangs from the canvas of the map underneath. With SpookieUI Map's world
	-- anchors a change of the map underneath moves nothing, and a drawing under way finishes - its pins stay put - and
	-- the new map's follows; 0.99.137: OpenMap switches the map underneath half a second after most opens, and each
	-- dropped drawing began again from nothing)
	if job and mapID ~= shownMap and Surface.mode ~= "world" then job = nil end
	-- (0.99.458: the view's still time runs while a drawing does too - before, a reach drawing under way when the zoom
	-- stopped held the settle back by its whole length, then SETTLE more)
	if view.moving and not viewMoved then view.still = view.still + elapsed end
	if job then
		if SlicedThisFrame() then return end
		RunJob()
		sliceAt, sliceFlag = GetTime(), true
		local mouse = Surface.ApplyBands(elapsed)
		if mouse then for _, pin in pairs(live) do PinMouse(pin) end end
		return
	end
	if SlicedThisFrame() then return end
	if mapID ~= shownMap or self.dirty then
		local reason = self.dirty or "host"
		if mapID ~= shownMap and shownMap ~= nil then
			if Nav.tracing then Nav.Trace("host", { from = shownMap, to = mapID, stitched = Surface.stitched and true or false }) end
			reason = "host"
		end
		-- A refresh waits for REFRESH_GAP since the last collect (one collect for a burst of answers).
		if reason == "refresh" and mapID == shownMap and sinceCollect < C.REFRESH_GAP then
			return
		end
		-- (pin engine stage 2: the first open's pins fade in too - with the map's own fade in since SpookieUI Map 1.2.0; they
		-- were put up whole at the end of the drawing)
		local fade = (Surface.mode == "world" or reason == "open") and reason ~= "dirty" -- (the open: the mode is known after SetHost, Redraw)
		shownMap, self.dirty = mapID, false
		if reason == "refresh" then stats.refreshRun = stats.refreshRun + 1 end
		view.scale, view.h, view.v, view.moving, view.still = canvasScale, h, v, false, 0
		StartJob(function()
			Redraw(canvasScale, fade, reason)
			Surface.ApplyBands(0)
		end, reason)
		sliceAt, sliceFlag = GetTime(), true
		return
	end
	local mouseChanged = Surface.ApplyBands(elapsed)
	if mouseChanged then for _, pin in pairs(live) do PinMouse(pin) end end
	-- The view stood still SETTLE: the settle (it looks at the zones in reach itself, so a reach due is dropped).
	if not viewMoved and view.moving and view.still >= C.SETTLE then
		view.moving, view.reachDue, view.restackDue = false, false, false
		C.viewMoving = false -- (review of 0.99.458: Settle's own Redraw works the stacks out whole)
		Settle(canvasScale)
		return
	end
	if view.reachDue then
		view.reachDue = false
		if ReachChanged(canvasScale) then
			view.restackDue = false -- (its layout restacks when the zoom is past the stacks: Redraw)
			StartJob(function()
				Redraw(canvasScale, true, "reach")
				Surface.ApplyBands(0)
			end, "reach")
			return
		end
	end
	if view.restackDue then
		view.restackDue = false
		if Nav.ZoomedPastStacks() then
			StartJob(function()
				Layout(true, Nav.MovingStackMode())
				Surface.ApplyBands(0)
			end, "restack")
			return
		end
	end
end

-- A layer's data changed (a quest's data arrived, a bag change, a setting of a layer ...): the map collects again on
-- its next frame, at most every REFRESH_GAP seconds, and only what changed comes or goes.
-- key (pin engine stage 1, the answers kept above): nil - every layer's data may have changed; a layer's key - only that
-- layer's (and C.DEPENDS'); false - no layer's: a pass over the kept answers for what the collect works out itself.
function Nav.RefreshPins(key)
	dataVersion = dataVersion + 1
	if key == nil then allVersion = allVersion + 1 elseif key then BumpLayer(key) end
	stats.refreshAsked = stats.refreshAsked + 1
	if Nav.tracing and debugstack and WorldMapFrame and WorldMapFrame:IsShown() then -- (only while the map shows)
		local ok, stack = pcall(debugstack, 2, 1, 0)
		local from = ok and type(stack) == "string" and stack:match("AddOns[/\\]SpookieUI[/\\]([^:]+:%d+)")
		from = from and ("SpookieUI/" .. (from:gsub("\\", "/"))) or nil
		Nav.Trace("refresh", { from = from, coalesced = overlay ~= nil and overlay.dirty ~= false and overlay.dirty ~= nil })
	end
	if overlay then
		if not overlay.dirty then overlay.dirty = "refresh" end
		Nav.SyncMap() -- a layer's feature may have just come on
	elseif Nav.EnsureOverlay then
		Nav.EnsureOverlay()
	end
end

-- A setting that changes how pins look (Marker size, a colour): everything skinned again on the next collect.
function Nav.RefreshLooks()
	lookVersion = lookVersion + 1
	Nav.RefreshPins(false) -- (no layer's data: the kept answers stand)
end

-- The stack's members in a menu (ns.ContextMenu): name and first line, a click picks.
function StackMenu(stack)
	local list = stack.members or stack.spotMembers
	if not list then return end
	GameTooltip:Hide()
	ns.ContextMenu(stack, function(_, root)
		root:CreateTitle("Pick one")
		local said = {}
		for _, member in ipairs(list) do
			local line = member.roles and member.roles[1] and member.roles[1].text or (member.lines and member.lines[1]) or ""
			local label = IconMarkup(member) .. (member.title or "?") .. (line ~= "" and ("  |cff858a91" .. line .. "|r") or "")
			if (rankOf[member] or RANK.services) <= RANK.tracked then label = label .. "  |cffffd100Tracked|r" end
			-- (0.99.513: the markers of one found thing in a stack say the same - one row for them, the first one's place)
			if not (member.found and said[label]) then
				if member.found then said[label] = true end
				root:CreateButton(label, function() Guard(PickData)(member) end)
			end
		end
	end)
end


-- For /spookie map: what the overlay holds for the open map.
function Nav.Report()
	if not overlay then ns.Print("  overlay: not built (Blizzard_WorldMap not loaded when the module started?)") return end
	local canvas = overlay:GetParent()
	ns.Print(("  overlay: %s, %dx%d, level %d (canvas %d), alpha %.2f | map shown as %s"):format(overlay:IsShown() and "shown" or "hidden", overlay:GetWidth(), overlay:GetHeight(), overlay:GetFrameLevel(), canvas:GetFrameLevel(), overlay:GetAlpha(), tostring(shownMap)))
	local on = {}
	for _, key in ipairs(layerOrder) do if Nav.LayerShown(key) then on[#on + 1] = key end end
	ns.Print("  layers on: " .. (#on > 0 and table.concat(on, ", ") or "none"))
	local mapID = shownMap or (WorldMapFrame and WorldMapFrame:GetMapID())
	for _, key in ipairs(layerOrder) do
		local ok, list = pcall(layers[key].provider, mapID, mapID)
		ns.Print(("  layer %s (%s): %s"):format(key, Nav.LayerShown(key) and "on" or "off",
			ok and (type(list) == "table" and (#list .. " pins") or tostring(list)) or ("ERROR " .. tostring(list))))
	end
	local drawn, visible = 0, 0
	for _, pin in ipairs(pins) do
		if pin:IsShown() then drawn = drawn + 1 end
		if pin:IsVisible() then visible = visible + 1 end
	end
	ns.Print(("  items collected: %d | pins shown: %d, of which visible on screen: %d"):format(#items, drawn, visible))
	ns.Print(("  surface: %s, mode %s, zoom %.2f, zone band %.2f | %d pins made, %d skinned, %d anchors placed, %d layouts, %d collects | %d zone(s) in view"):format(
		Surface.holder and (Surface.holder:IsShown() and "shown" or "hidden") or "not built", tostring(Surface.mode), Surface.Zoom(),
		Surface.band and Surface.band.zone.alpha or 0, stats.made, stats.looks, stats.placed, stats.regroups, stats.collects, #neighbours))
end

--------------------------------------------------------------------------------
-- SpookieProbe's map recorder (SpookieProbe/MapTrace.lua): read only. SpookieUI_MapTraceState(true) starts the event
-- log (a ring of TRACE_RING; off it costs nothing), false stops it; it returns the trace table.
--------------------------------------------------------------------------------

C.TRACE_RING = 200
local trace = { on = false, n = 0, events = {}, stats = stats, pins = 0 }
Nav.traceLayers = {}
Nav.traceLayerMs = {}
function Nav.Trace(kind, fields)
	if not trace.on then return end
	trace.n = trace.n + 1
	fields.t, fields.kind = GetTime(), kind
	trace.events[(trace.n - 1) % C.TRACE_RING + 1] = fields
end
function SpookieUI_MapTraceState(on)
	if on == true then trace.on, Nav.tracing = true, true
	elseif on == false then trace.on, Nav.tracing = false, false end
	trace.version = ns.VERSION
	trace.pins = Nav.shownPins or 0
	trace.mode = Surface.mode
	trace.facts = trace.facts or function()
		local pin
		for _, p in pairs(live) do pin = p break end
		local function Ask(object, method)
			if not (object and object[method]) then return nil end
			local ok, value = pcall(object[method], object)
			if ok then return value end
		end
		return { holderScale = Ask(Surface.holder, "GetEffectiveScale"), pixel = Surface.Px(),
			pinSnap = pin and Ask(pin.icon, "IsSnappingToPixelGrid"), pinBias = pin and Ask(pin.icon, "GetTexelSnappingBias") }
	end
	return trace
end

--------------------------------------------------------------------------------
-- The overlay
--------------------------------------------------------------------------------

local mapShown = {} -- functions run each time the world map opens (Nav.OnMapShow)
function Nav.OnMapShow(fn) mapShown[#mapShown + 1] = fn end
-- The map's controls (MapRail.lua) stand where the old map button stood: its Show on the map button answers for it.
function Nav.MapButton() return Nav.RailButton and Nav.RailButton("show") or nil end

-- Opening the map: nothing is collected when no layer's data changed since the last collect, the view is the same
-- kind and the zones in view the same (data-sources/out/map-unify-2026-11-15.md section 6.2); the open is never
-- animated (since pin engine stage 2 the first open's pins fade in with the map).
C.OPEN_STALE = 60 -- seconds: a collect older than this is done again after an open (a layer that counts no version)
local function OpenFrame()
	local t0 = clock()
	Surface.Crumb("open")
	job, sliceAt, sliceFlag = nil, nil, false -- (a drawing the map's close left half done: the open draws again)
	if Nav.WarmTrace then Nav.WarmTrace() end
	local mapID = WorldMapFrame:GetMapID()
	local canvasScale = Surface.Scale()
	if not canvasScale then shownMap = nil return end
	local width, height = overlay:GetParent():GetSize()
	local mode = Surface.mode
	-- (a layer no event refreshes: an answer older than KEEP_FOR is asked again at an open - per answer, so the warm-up's
	-- fresh reads stay; review of stage 2a: a bump of every answer here threw the warm-up away at the first open)
	staleBefore = GetTime() - C.KEEP_FOR
	local stale = GetTime() - collectedAt >= C.OPEN_STALE
	-- 0.99.137 (the user: icons go away and come back, and take time to appear): with SpookieUI Map's world anchors the
	-- pins of the last drawing are right whatever map Blizzard's open puts underneath (it always shows your zone first),
	-- and they are still shown - the map's holder hid with the map. So an open keeps them and lays them out for this
	-- view; a collect follows as a drawing of its own only where something may differ (a layer's data changed, the map
	-- underneath or the zones in view are others, or the last collect is OPEN_STALE old), in slices, its new pins shown
	-- together and its pins already drawn left where they are. Until 0.99.136 an open on another map underneath (most
	-- opens) collected from nothing first.
	if mode == "world" and collectedVersion >= 0 then
		Surface.SetHost(mapID, width, height)
		if Surface.mode == mode then
			stats.skippedOpens = stats.skippedOpens + 1
			EndMotion()
			view.scale, view.h, view.v = canvasScale, Surface.Scroll()
			local again = mapID ~= shownMap or collectedVersion ~= dataVersion or stale or ReachChanged(canvasScale)
			shownMap = mapID
			overlay.dirty, overlay.skipOpen = again and "refresh" or false, true
			if again then sinceCollect = C.REFRESH_GAP end -- (no wait for the refresh gap: it runs right after this layout)
			StartJob(function()
				Layout(false)
				Surface.ApplyBands(0)
				RunSurfaceDrawings(canvasScale)
			end, "open")
			if Nav.tracing then Nav.Trace("open", { ms = clock() - t0, collected = false, again = again }) end
			return
		end
	end
	overlay.dirty = "open"
	UpdateOverlay(overlay, 0)
	if Nav.tracing then Nav.Trace("open", { ms = clock() - t0, collected = true }) end
end

local function BuildOverlay()
	if overlay or not (WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child) then return end
	local canvas = WorldMapFrame.ScrollContainer.Child
	overlay = CreateFrame("Frame", nil, canvas)
	overlay:SetAllPoints()
	-- Blizzard's pins sit at absolute frame levels from 2000 up (MapCanvas_PinFrameLevelsManager.lua). Ours go just above
	-- exploration, fog and quest blobs, below Blizzard's own POIs. Read only.
	local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
	local level = levels and levels.GetFrameLevelStart and levels:GetFrameLevelStart("PIN_FRAME_LEVEL_DIG_SITE")
	overlay:SetFrameLevel(level or (canvas:GetFrameLevel() + 50))
	-- (an open OpenFrame found unchanged: the overlay's own OnShow, which may come after it, asks for no collect)
	overlay:SetScript("OnShow", function(self) if not self.dirty and not self.skipOpen then self.dirty = "open" end end)
	overlay:SetScript("OnUpdate", Guard(function(self, elapsed) -- children of the canvas only update while the map is open
		UpdateOverlay(self, elapsed)
		if ns.LogQuests and ns.LogQuests.CoverRings then ns.LogQuests.CoverRings() end
	end))

	Surface.Build(overlay)
	WorldMapFrame:HookScript("OnShow", Guard(function()
		Nav.SyncMap()
		if overlay:IsShown() then OpenFrame() end
		C_Timer.After(0, Guard(function()
			if not WorldMapFrame:IsShown() then return end
			for _, fn in ipairs(mapShown) do Guard(fn)() end
		end))
	end))
	WorldMapFrame:HookScript("OnHide", Guard(function()
		EndMotion()
		if Nav.tracing then Nav.Trace("close", { ms = 0 }) end
	end))
	-- A map change: Blizzard's "MapCanvas.MapSet" (fired by MapCanvasMixin:SetMapID). With world anchors (mode "world")
	-- nothing is blanked: the pins stay where they are and the next frame diffs what the new host adds or takes away.
	-- In the canvas modes the anchors hold the old canvas's points: the surface is see-through until the next frame
	-- draws on the new canvas.
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("MapCanvas.MapSet", Guard(function(_, mapID)
			if mapID == nil or mapID ~= WorldMapFrame:GetMapID() then return end
			Nav.RingSwap(mapID)
			if Surface.mode ~= "world" then Surface.Blank(true) end
			if not overlay.dirty then overlay.dirty = "host" end
			C_Timer.After(0, Guard(function()
				if overlay:IsShown() then UpdateOverlay(overlay, 0) end
			end))
		end), Nav)
	end
	Nav.SyncMap()
end

-- Something of ours is on the map: a layer whose feature is on, the arrow or its target (plan 2026-10-12 Task 29:
-- with every map feature off nothing is drawn, updated or built).
function Nav.MapWanted()
	local wanted = (Kit.DB() and Kit.DB().arrow or Kit.Target() ~= nil) and true or false
	for _, key in ipairs(layerOrder) do
		if wanted then break end
		local layer = layers[key]
		if layer.wanted then
			-- (a layer whose switch lives on the map itself: its feature stays on so the tile can turn it on, LockedQuests.lua)
			local ok, yes = pcall(layer.wanted)
			wanted = ok and yes and true or false
		elseif layer.feature ~= nil then
			wanted = Nav.LayerOwnerOn(key)
		elseif layer.isShown then
			local ok, shown = pcall(layer.isShown)
			wanted = ok and shown and true or false
		else
			wanted = true
		end
	end
	return wanted
end

function Nav.SyncMap()
	if not overlay then return end
	local wanted = Nav.MapWanted()

	if overlay:IsShown() ~= wanted then overlay:SetShown(wanted) end
	local holder = Surface.holder
	if holder and holder:IsShown() ~= wanted then holder:SetShown(wanted) end
	-- (map safe mode, MapSurface.lua: the rail can be switched off; built already, it is hidden)
	local railOff = Surface.Off("rail")
	if wanted and Nav.BuildRail and not railOff then Guard(Nav.BuildRail)() end
	local rail = ns.MapRail and ns.MapRail.frame
	if rail and railOff == rail:IsShown() then rail:SetShown(not railOff) end
end

--------------------------------------------------------------------------------
-- Flight points layer (straight from the game, no database)
--------------------------------------------------------------------------------

local function FlightPoints(mapID)
	local nodes = C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap and C_TaxiMap.GetTaxiNodesForMap(mapID)
	if not nodes then return end
	local mine = UnitFactionGroup("player") == "Horde" and 1 or 2
	local list = {}
	for _, node in ipairs(nodes) do
		local position = node.position
		if position and (node.faction == 0 or node.faction == mine) and not (node.name or ""):find("^zzOLD") then
			local x, y = position:GetXY()
			list[#list + 1] = {
				x = x, y = y, atlas = node.atlasName or "TaxiNode_Neutral", icon = "Interface\\Minimap\\Tracking\\FlightMaster", title = node.name, lines = { "Flight Master" },
				place = { mapID = mapID, x = x, y = y, title = node.name, note = "Flight Master" },
			}
		end
	end
	return list
end
Nav.AddLayer("flight", "Flight masters", FlightPoints, { group = "Places", feature = "places" })
Nav.FlightPoints = FlightPoints

-- The nearest flight master on the player's current map, for the button on the options page.
local function NearestFlightMaster()
	if not (Kit.DB() and Kit.DB().arrow) then ns.Print(Nav.ArrowOffText("the nearest flight master")) return end
	local mapID = C_Map.GetBestMapForUnit("player")
	local best, bestDistance
	for _, data in ipairs(mapID and FlightPoints(mapID) or {}) do
		if data.x >= 0 and data.x <= 1 and data.y >= 0 and data.y <= 1 then
			local distance = Nav.Measure({ mapID = mapID, x = data.x, y = data.y })
			if distance and (not bestDistance or distance < bestDistance) then best, bestDistance = data, distance end
		end
	end
	if best then Nav.SetTarget(best.place) else ns.Print("no flight master found on this map.") end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local loader = CreateFrame("Frame")
loader:SetScript("OnEvent", Guard(function(self, _, addon)
	if addon == "Blizzard_WorldMap" then
		self:UnregisterAllEvents()
		if Nav.MapWanted() then BuildOverlay() end
	end
end))

--------------------------------------------------------------------------------
-- Warmed during a loading screen (0.99.133): the first open after a /reload or a login drew for 374 ms (the map
-- recorder, report 20261115-182539): the layers' own first reads of their data for the zones in view (quest givers,
-- locked quests, rares, services; each keeps what it read per map). During each loading screen (PLAYER_ENTERING_WORLD
-- comes before it lifts) every shown layer is asked once for the zone you stand in and the zones its exits lead to
-- (Data/ZoneExits.lua), so the open finds them read. Called by the quest givers' layer one tenth of a second after its
-- own PLAYER_ENTERING_WORLD (AvailableQuests.lua: no event of the map's own, so off = free); never in combat.
--------------------------------------------------------------------------------

function Nav.WarmMaps()
	local maps, seen = {}, {}
	local best = C_Map.GetBestMapForUnit and ns.Plain(C_Map.GetBestMapForUnit("player"), "number")
	if not best then return maps end
	local function Add(id) if id and not seen[id] then seen[id] = true maps[#maps + 1] = id end end
	Add(best)
	local info = C_Map.GetMapInfo(best)
	local parent = type(info) == "table" and ns.Plain(info.parentMapID, "number")
	if parent and Surface.InCity(best) then Add(parent) end
	for _, exit in ipairs(ns.Data and ns.Data.ZoneExits or {}) do
		if exit[1] == best or exit[1] == parent then Add(exit[2]) end
	end
	return maps
end

-- 0.99.134 (review of 0.99.133): whether the warm-up runs before the loading screen lifts is measured, not assumed.
-- Nav.LoadingScreen(on) is told by the quest givers' layer (its PLAYER_ENTERING_WORLD and LOADING_SCREEN_DISABLED,
-- AvailableQuests.lua); stats.warmLead (in Nav.MapStats, so SpookieProbe's map recorder keeps it with each session) is
-- the milliseconds from the warm-up to the screen lifting - negative when the warm-up came after it. Inside the loading
-- screen every read runs at once (nothing to see); once it has lifted, one read every WARM_GAP seconds, so no frame
-- of the world carries more than one layer's read. The first error of a read goes to the error handler.
C.WARM_GAP = 0.05
local inLoading, warmAt, lastWarm = false, nil, nil
local warmQueue, warmQueued = {}, false
local warmErrorShown = false
local function WarmOne(map, key)
	if not Nav.LayerShown(key) then return end -- (switched off since it was queued: off stays free)
	local ok, err = AskLayer(key, map, map) -- (pin engine stage 2: into the kept answers, so the map finds them read)
	if not ok and not warmErrorShown then
		warmErrorShown = true
		ns.HandleError(err)
	end
end
local function WarmStep()
	warmQueued = false
	if not Nav.MapWanted() then wipe(warmQueue) return end
	-- (stage 2 review: combat, or the open map drawing or moving - its frames have the budget: wait, never drop the queue)
	if InCombatLockdown() or (WorldMapFrame and WorldMapFrame:IsShown() and (job or view.moving)) then
		warmQueued = true
		C_Timer.After(0.5, Guard(WarmStep))
		return
	end
	local t0 = clock()
	local nextRead = table.remove(warmQueue, 1)
	if nextRead then
		WarmOne(nextRead[1], nextRead[2])
		stats.warmMs = (stats.warmMs or 0) + clock() - t0
	end
	if #warmQueue > 0 and not warmQueued then
		warmQueued = true
		C_Timer.After(C.WARM_GAP, Guard(WarmStep))
	end
end
function Nav.LoadingScreen(on)
	inLoading = on and true or false
	if not on and warmAt then
		stats.warmLead = math.floor((GetTime() - warmAt) * 1000 + 0.5)
		if lastWarm then lastWarm.lead = stats.warmLead end
	end
end
-- 0.99.137: SpookieProbe's map recorder keeps only what happens between an open and a close, so the warm-up (at a
-- loading screen) is told at the first open after it: a "warm" event, ms = how long before the screen lifted it ran
-- (negative: after; -99999: the screen's lifting not seen), items = the reads, zones = the maps, what = "loading" (all
-- at once inside the screen) or "world" (spread over frames).
function Nav.WarmTrace()
	if not (lastWarm and Nav.tracing) then return end
	Nav.Trace("warm", { ms = lastWarm.lead or -99999, items = lastWarm.asked, zones = lastWarm.maps, what = lastWarm.inLoading and "loading" or "world" })
	lastWarm = nil
end
-- The zones of the continent you are on (pin engine stage 2): read in the background after the near ones, one read
-- every WARM_GAP, never in combat or with the map open - so a pan across the continent finds its answers kept.
C.CONTINENT_MAP = { [0] = 1415, [1] = 1414 } -- (Eastern Kingdoms, Kalimdor: Navigation.lua's)
function Nav.WarmContinent()
	local list = {}
	local best = C_Map.GetBestMapForUnit and ns.Plain(C_Map.GetBestMapForUnit("player"), "number")
	local instance = best and Nav.MapContinent and Nav.MapContinent(best)
	local continent = instance and C.CONTINENT_MAP[instance]
	if not (continent and C_Map.GetMapChildrenInfo) then return list end
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	local ok, children = pcall(C_Map.GetMapChildrenInfo, continent, zone, false)
	if not (ok and type(children) == "table") then return list end
	for _, info in ipairs(children) do
		local id = type(info) == "table" and ns.Plain(info.mapID, "number")
		if id then list[#list + 1] = id end
	end
	return list
end
function Nav.Warm()
	if InCombatLockdown() or not Nav.MapWanted() then return 0 end
	local t0, asked = clock(), 0
	warmAt = GetTime()
	stats.warmInLoading = inLoading
	stats.warmMs = 0
	wipe(warmQueue)
	local near = {}
	for _, map in ipairs(Nav.WarmMaps()) do
		near[map] = true
		for _, key in ipairs(layerOrder) do
			-- (not the quests in your log: cheap to read, and asking it starts its quest log events)
			if key ~= "logQuests" and Nav.LayerShown(key) then
				if inLoading then WarmOne(map, key) else warmQueue[#warmQueue + 1] = { map, key } end
				asked = asked + 1
			end
		end
	end
	if inLoading then stats.warmMs = clock() - t0 end
	for _, map in ipairs(Nav.WarmContinent()) do
		if not near[map] then
			for _, key in ipairs(layerOrder) do
				if key ~= "logQuests" and Nav.LayerShown(key) then warmQueue[#warmQueue + 1] = { map, key } end
			end
		end
	end
	if #warmQueue > 0 and not warmQueued then WarmStep() end
	stats.warmAsked = asked
	lastWarm = { asked = asked, maps = #Nav.WarmMaps(), inLoading = inLoading }
	return asked
end
Nav.WarmQueueForTest = function() return warmQueue end

function Nav.EnsureOverlay()
	if overlay or not Nav.MapWanted() then return end
	if C_AddOns.IsAddOnLoaded("Blizzard_WorldMap") then BuildOverlay() else loader:RegisterEvent("ADDON_LOADED") end
end

Kit.NearestFlightMaster = NearestFlightMaster
-- docs/harness/run.lua: what the layers give for a map now (the shown map is collected again on the next frame); every
-- layer asked afresh - the tests change the game's answers under it without an event.
Nav.CollectForTest = function(mapID)
	allVersion = allVersion + 1
	if overlay and Surface.width then Surface.SetHost(mapID, Surface.width, Surface.height) end
	CollectItems(mapID)
	if overlay then overlay.dirty = "dirty" end
	return items
end
Nav.OverlayForTest = function() return overlay, pins end
Nav.FarAskedForTest = function() return farAsked end -- (docs/harness/mapunify.lua)
Nav.LayersForTest = function() return layers end
Nav.LayerOrderForTest = function() return layerOrder end
-- docs/harness/mapunify.lua: the items with their priority, band and group, and the live pins by key.
Nav.FadeTimesForTest = function() return C.FADE_IN, C.FADE_OUT end
Nav.LayoutForTest = function()
	return { items = items, prio = prioOf, band = bandOf, group = groupOf, live = live, moving = moving, faces = faces,
		offsets = { x = placedX, y = placedY }, stats = Nav.LayoutStats, Layout = Layout, Screen = { x = sx, y = sy }, layerOf = layerOf }
end
