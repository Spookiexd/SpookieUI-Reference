-- Guide > Map and arrow, wave 1 (docs/mockups/wave1.html, "Dialogs and map"): three more world map layers and two kinds
-- of minimap pins.
--   World map (layers in the map button's menu, under Places, like every layer - Modules/Guide/Navigation.lua):
--     Spirit healers       every graveyard (Data/SpiritHealers.lua): Media/Map/SpiritHealer.tga, a round pale-blue winged
--                          spirit in a silver-blue ring (docs/make-spirit-healer-icon.js). Until 0.77.4 Blizzard's
--                          poi-graveyard-neutral tombstone, which is also Blizzard's corpse marker: the two were mixed up
--                          (docs/mockups/spirit-healer-icon.png). Since 0.80.3 on zone maps only (Spirit healers on:
--                          Also continent maps adds the continents), and a graveyard only the other side is sent to
--                          is hidden unless Other faction's graveyards is Show (docs/research/2026-10-08-spirit-healers.md).
--     Zone exits           where the roads leave the zone (Data/ZoneExits.lua): our straight arrow (Media/Arrow.png, the
--                          guide arrow's) turned along the road, on a dark chip with an accent blue rim (0.99.116). The next
--                          zone's name is in its tooltip only (0.91.14, the user: "..."; until then Blizzard's curved poi-traveldirections-arrow with the name in gold).
--     Boats and zeppelins  both ends of every boat and zeppelin (Data/Transport.lua) this character can take.
--   A click (left or right) on an exit or a dock points the arrow there. The map is never switched from addon code
--   (rulebook "WorldMapFrame:SetMapID from addon code: confirmed taint"): the 0.77.2 experiment that opened the next
--   zone's map on a left-click tainted the map in game, was turned off in 0.77.5 and deleted in 0.80.0 with its
--   watchdog and /spookie mapnav (Core.lua removes its old navigation.mapNavBlocked record once).
--   Minimap (Map and arrow > Minimap): mailboxes (Data/POI.lua) and spirit healers near you, as RaresMinimap.lua draws
--   its pins (its math: Modules/Guide/RaresMinimap.lua). Redrawn ten times a second only while you move, or turn
--   with Rotate Minimap on, five times a second on a flight path, a boat or a zeppelin (both by the shared driver of
--   every minimap layer, Modules/Guide/MinimapTick.lua; 0.80.2: until then the "once a second on a flight" waited for
--   a moving event that a flight never fires), once on a zone change, a zoom or a settings change; nothing runs while
--   you stand still, and nothing listens with both kinds off. Hidden in instances. Unnamed frames (rulebook 8).
local _, ns = ...

local Nav = ns.Nav
local Style = ns.Style
local Extras = {}
ns.MapExtras = Extras

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("map extras")

-- Our own file, never an atlas: no tombstone, and nothing that may be missing on the client.
local HEALER_FILE = Style.MEDIA .. "Map\\SpiritHealer.tga"
Extras.HEALER_FILE = HEALER_FILE
local EXIT_FILE = Style.MEDIA .. "Arrow.png"
-- 0.99.124 (the user, 2026-11-15, after 0.99.116's blue arrow chips: "not nice", "doesn't make sense to have an arrow",
-- "more confusing"; docs/mockups/map-exits/): SpookieUI Map shows the next zone across every border, so a road or a
-- bridge needs no mark - the road is drawn there. Only the ways the map art does not show get one: tunnels, lifts and
-- elevators, passes, paths and trails over the mountains, the gates in walls (Exits.Hidden, by the way's own words in
-- Data/ZoneExits.lua). Their mark is Blizzard's own door (poi-door-up, the map's entrance mark) at the size of every
-- marker, in the close band (one zone in view), with the way and the next zone in its tooltip. While the arrow guides,
-- its route's step pins mark the exits on the way, roads too (NavigationMap.lua).
local EXIT_ATLAS = "poi-door-up"
local HIDDEN_WAYS = { "tunnel", "elevator", "lift", "pass$", "pass ", "path", "trail", "ramp$", "gate in", "searing gorge gate",
	"blackrock mountain" }
function Extras.Hidden(way)
	if type(way) ~= "string" then return false end
	local lower = way:lower()
	for _, word in ipairs(HIDDEN_WAYS) do
		if lower:find(word, 1, word:sub(-1) ~= "$") then return true end
	end
	return false
end
local BOAT_ATLAS, ZEPPELIN_ATLAS = "Ships_CargoShip-Map", "dragonriding-barbershop-icon-delvesairshipgoblin"
local RIDE_FILE = "Interface\\Minimap\\Tracking\\FlightMaster"
local MAIL_ATLAS, MAIL_FILE = "Mailbox", "Interface\\Minimap\\Tracking\\Mailbox"
local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end

local function IsZoneMap(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	return info and info.mapType == ZONE or false
end

local function HasAtlas(name)
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil or false
end

--------------------------------------------------------------------------------
-- Spirit healers
--------------------------------------------------------------------------------

-- The graveyard's own place (Data/SpiritHealers.lua's 7th field), else its zone.
local function HealerName(entry)
	local name = entry[7]
	if type(name) ~= "string" or name == "" then name = entry[6] end
	return type(name) == "string" and name or ""
end

-- The tooltip's line: "Horde graveyard · Kargath" for a one-side graveyard (Data/SpiritHealers.lua's 8th field, "A" /
-- "H": only that side's dead are sent there), "Graveyard · Kargath" for one both sides use.
local SIDE_WORD = { A = "Alliance graveyard", H = "Horde graveyard" }
local function HealerLine(entry)
	local name = HealerName(entry)
	return (SIDE_WORD[entry[8]] or "Graveyard") .. (name ~= "" and (" \194\183 " .. name) or "")
end
Extras.HealerLine = HealerLine

local function HealerPlace(entry)
	return { c = entry[1], wx = entry[2], wy = entry[3], wz = entry[4], title = "Spirit Healer", note = HealerLine(entry) }
end

-- Map and arrow > World map > Other faction's graveyards (healerOtherFaction "hide" / "show", default hide): a graveyard
-- only the other side is sent to is left off the map and the minimap.
local function HealerUsable(entry)
	local side = entry[8]
	if side ~= "A" and side ~= "H" then return true end
	local db = Settings()
	if db and db.healerOtherFaction == "show" then return true end
	return side == ns.MySide()
end
Extras.HealerUsable = HealerUsable

-- Which maps carry the pins (Map and arrow > World map > Spirit healers on, healerMaps "zone" / "continent", default
-- zone; 2026-10-08: the ~90 graveyards covered a whole continent map): zone, micro and dungeon maps always, continent
-- maps only with "Also continent maps", the world and cosmic maps never.
local UIMAP = Enum and Enum.UIMapType or {}
local HEALER_MAP_TYPES = { [UIMAP.Zone or 3] = true, [UIMAP.Micro or 5] = true, [UIMAP.Dungeon or 4] = true }
local CONTINENT_TYPE = UIMAP.Continent or 2
local function HealerMapShown(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	if not info then return false end
	if HEALER_MAP_TYPES[info.mapType] then return true end
	local db = Settings()
	return info.mapType == CONTINENT_TYPE and db ~= nil and db.healerMaps == "continent"
end

-- Kept per map and per setting (the two options above and the character's side), so a settings change never needs
-- the cache cleared before the map redraws.
local healerCache = {}
local function SpiritHealers(mapID)
	if not HealerMapShown(mapID) then return nil end
	local db = Settings()
	local key = tostring(mapID) .. ":" .. tostring(db and db.healerMaps) .. ":" .. tostring(db and db.healerOtherFaction) .. ":" .. ns.MySide()
	if healerCache[key] then return healerCache[key] end
	local list = {}
	for _, entry in ipairs(ns.Data and ns.Data.SpiritHealers or {}) do
		if HealerUsable(entry) then
			local place = HealerPlace(entry)
			local x, y = Nav.PlaceOnMap(place, mapID)
			if x then
				list[#list + 1] = { x = x, y = y, icon = HEALER_FILE,
					title = "Spirit Healer", lines = { place.note }, place = place }
			end
		end
	end
	if Nav.MapContinent(mapID) then healerCache[key] = list end
	return list
end
Extras.SpiritHealers = SpiritHealers

--------------------------------------------------------------------------------
-- Zone exits
--------------------------------------------------------------------------------

-- The turn of the arrow when an exit has no stored heading (Data/ZoneExits.lua field 7: the road's own direction):
-- from the map's middle toward the exit, radians counter-clockwise from up (the atlas points up).
function Extras.ExitRotation(x, y)
	return math.atan2(-(x - 0.5), 0.5 - y)
end

local function LevelLine(mapID)
	local Z = ns.ZoneLevels
	local low, high, estimated
	if Z and Z.Range then low, high, estimated = Z.Range(mapID) end
	if not (low and high) then return nil end
	local level = tonumber(UnitLevel("player")) or 1
	local r, g, b = 1, 0.82, 0
	if Z.Color then r, g, b = Z.Color(low, high, level) end
	return ("Levels %s%s"):format(estimated and "~" or "", low == high and tostring(high) or (low .. "-" .. high)), r, g, b
end

--------------------------------------------------------------------------------
-- Clicks: left and right both point the arrow there (never a map switch, see the header)
--------------------------------------------------------------------------------

local function ArrowClick(data)
	if data.place then Nav.SetTarget(data.place) end
end

local function ClickLines(tooltip, data, arrowWords)
	tooltip:AddLine(" ")
	tooltip:AddLine("Click: " .. arrowWords, 0.52, 0.54, 0.57, true)
end

local function ExitTooltip(tooltip, data)
	tooltip:AddLine(data.title, 1, 0.82, 0)
	local text, r, g, b = LevelLine(data.toMap)
	if text then tooltip:AddLine(text, r, g, b) end
	-- The way (Data/ZoneExits.lua field 9) and, behind a gate, what opens it (Route.lua GATES; 0.80.3).
	if data.way then tooltip:AddLine("Way: " .. data.way, 0.86, 0.87, 0.88, true) end
	local gate = data.gate and ns.Route and ns.Route.GATES and ns.Route.GATES[data.gate]
	if gate then
		local open = ns.Route.GateOpen(data.gate)
		tooltip:AddLine(gate.text, 1, 0.5, 0.35, true)
		tooltip:AddLine(open and "You can open it." or "Not open to you yet: the arrow's route goes round.", open and 0.4 or 1, open and 0.85 or 0.5, open and 0.4 or 0.35, true)
	end
	ClickLines(tooltip, data, "guide me to the way into " .. data.title)
end

local exitCache = {}
local function ZoneExits(mapID)
	if not IsZoneMap(mapID) then return nil end
	if exitCache[mapID] then return exitCache[mapID] end
	local list = {}
	for _, entry in ipairs(ns.Data and ns.Data.ZoneExits or {}) do
		-- entry[11]: for the route only (another exit's arrow stands at that tunnel mouth), no pin.
		local way = type(entry[9]) == "string" and entry[9] or nil
		if entry[1] == mapID and not entry[11] and Extras.Hidden(way) then
			local place = { c = entry[3], wx = entry[4], wy = entry[5], title = entry[6], note = "Way into " .. entry[6] .. (way and (": " .. way) or "") }
			local x, y = Nav.PlaceOnMap(place, mapID)
			if x then
				list[#list + 1] = { x = x, y = y, atlas = EXIT_ATLAS, icon = EXIT_FILE, hoverGlow = true, kind = "exit",
					way = way, gate = entry[10] or nil,
					title = entry[6], toMap = entry[2], lines = { place.note }, place = place, tooltip = ExitTooltip, -- (0.99.127: no "alone": a door on a service's middle goes under it, listed)
					onClick = ArrowClick, onRightClick = ArrowClick, rightClickHint = "arrow here" }
			end
		end
	end
	if Nav.MapContinent(mapID) then exitCache[mapID] = list end
	return list
end
Extras.ZoneExits = ZoneExits

--------------------------------------------------------------------------------
-- Boats and zeppelins
--------------------------------------------------------------------------------

-- 0.99.127 (the user, 2026-11-15: the Steamwheedle Port boat, the Feathermoon ferry "..." missing):
-- with SpookieUI Map's own boats and zeppelins pinned off, this layer draws every way across water and the portals.
-- Until then it drew only boats and zeppelins of the player's side from Data/Transport.lua (the route's data, which
-- lists the Alliance-only ones with a side, and no Forever-only ride). Now: every boat, ferry, zeppelin and
-- transporter (portal, the Deeprun Tram) of Data/Transport.lua whatever its side (another side's ride says so in its
-- tooltip), and the rides only Forever's own game tables list (SpookieUI_Map/Data/Forever/Places.lua `transports`,
-- read from the client: the Steamwheedle Port - Powderfuse Port boat, Stormwind - Auberdine, the Southshore stop of
-- Menethil's boat, the airships to Zephras Isle). Map only: Route.lua plans with Data/Transport.lua alone. Docks
-- closer than DOCK_SAME yards are one pin naming every destination. Elevators are not rides here (the hidden ways'
-- doors, Data/ZoneExits.lua).
local MAP_RIDES = {
	{ kind = "boat", name = "Boat", a = { c = 1, x = -6932.6, y = -4950.8, label = "Steamwheedle Port docks", place = "Steamwheedle Port" },
		b = { c = 0, x = -8232.3, y = -5800.8, label = "Powderfuse Port docks", place = "Powderfuse Port" } },
	{ kind = "boat", name = "Boat", a = { c = 1, x = 6548.3, y = 942.2, label = "Auberdine docks", place = "Auberdine" },
		b = { c = 0, x = -8654.5, y = 1344.4, label = "Stormwind Harbor", place = "Stormwind" } },
	{ kind = "boat", name = "Boat", a = { c = 0, x = -3709.5, y = -575.1, label = "Menethil Harbor docks", place = "Menethil Harbor" },
		b = { c = 0, x = -1102.6, y = -554.7, label = "Southshore docks", place = "Southshore" } },
	{ kind = "boat", name = "Boat", a = { c = 0, x = -1102.6, y = -554.7, label = "Southshore docks", place = "Southshore" },
		b = { c = 1, x = 6406.2, y = 823.1, label = "Auberdine docks", place = "Auberdine" } },
	{ kind = "airship", name = "Airship", a = { c = 0, x = 544.8, y = 424.2, label = "Airship dock, Alterac Mountains", place = "Alterac Mountains" },
		b = { c = 2991, x = 1848.3, y = 569.1, label = "Zephras Isle docks", place = "Zephras Isle" } },
	{ kind = "airship", name = "Airship", a = { c = 1, x = -802.0, y = 366.5, label = "Airship dock, Mulgore", place = "Mulgore" },
		b = { c = 2991, x = 1952.5, y = 1019.1, label = "Zephras Isle docks", place = "Zephras Isle" } },
}
local DOCK_SAME = 60
local RIDE_KINDS = { boat = true, zeppelin = true, airship = true, transporter = true }
local PORTAL_FILE = Style.MEDIA .. "Map\\Portal.png"

local function Usable(link)
	return RIDE_KINDS[link.kind] == true
end

local function MinutesText(seconds)
	if not seconds or seconds <= 0 then return nil end
	local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
	return ("about %d min ride"):format(minutes)
end

local function RideTooltip(tooltip, data)
	tooltip:AddLine(data.dock, 1, 1, 1)
	for _, ride in ipairs(data.rides) do
		local line = ride.name .. (MinutesText(ride.time) and ("  \194\183  " .. MinutesText(ride.time)) or "")
		tooltip:AddLine(line, 0.86, 0.87, 0.88, true)
		if ride.toZone then tooltip:AddLine("   Lands in " .. ride.toZone, 0.62, 0.64, 0.67, true) end
		if ride.side and ride.side ~= UnitFactionGroup("player") then tooltip:AddLine("   " .. ride.side .. " only", 1, 0.45, 0.35, true) end
	end
	ClickLines(tooltip, data, "guide me to the dock")
end

-- Every ride's ends, both ways: Data/Transport.lua's and MAP_RIDES (docs/harness: Extras.AllRides).
local function AllRides()
	local all = {}
	for _, link in ipairs(ns.Data and ns.Data.Transport or {}) do if Usable(link) then all[#all + 1] = link end end
	for _, link in ipairs(MAP_RIDES) do all[#all + 1] = link end
	return all
end
Extras.AllRides = AllRides

local function RideLook(link)
	if link.kind == "zeppelin" or link.kind == "airship" then return ZEPPELIN_ATLAS, RIDE_FILE end
	if link.kind == "transporter" then return nil, PORTAL_FILE end
	return BOAT_ATLAS, RIDE_FILE
end

local rideCache = {}
local function Rides(mapID)
	if rideCache[mapID] then return rideCache[mapID] end
	local list = {}
	for _, link in ipairs(AllRides()) do
		for _, pair in ipairs({ { link.a, link.b }, { link.b, link.a } }) do
			local here, there = pair[1], pair[2]
			if not (link.oneWay and here == link.b) then
				local place = { c = here.c, wx = here.x, wy = here.y, wz = here.z, title = here.label, note = here.place }
				local x, y = Nav.PlaceOnMap(place, mapID)
				if x then
					local _, _, _, toZone = Nav.PlaceZone({ c = there.c, wx = there.x, wy = there.y })
					local word = link.kind == "zeppelin" and "Zeppelin" or link.kind == "airship" and "Airship" or (link.name or "Boat")
					local ride = { name = word .. " to " .. (there.place or "?"):gsub("^the ", ""), time = link.time, toZone = toZone, side = link.side }
					local atlas, file = RideLook(link)
					local dock
					for _, other in ipairs(list) do
						if other.icon == file and other.place.c == here.c and math.abs(other.place.wx - here.x) < DOCK_SAME
							and math.abs(other.place.wy - here.y) < DOCK_SAME then dock = other break end
					end
					if dock then
						local same = false
						for _, r in ipairs(dock.rides) do if r.name == ride.name then same = true end end
						if not same then
							dock.rides[#dock.rides + 1] = ride
							dock.title = dock.title .. ", " .. (there.place or "?"):gsub("^the ", "")
						end
					else
						list[#list + 1] = { x = x, y = y, atlas = atlas, icon = file, keepAspect = atlas ~= nil, scale = atlas == nil and 20 / 18 or nil,
							title = ride.name, dock = here.label or "", rides = { ride }, lines = { here.label }, place = place,
							tooltip = RideTooltip, alone = true, onClick = ArrowClick, onRightClick = ArrowClick, rightClickHint = "arrow here" }
					end
				end
			end
		end
	end
	if Nav.MapContinent(mapID) then rideCache[mapID] = list end
	return list
end
Extras.Rides = Rides

-- Owners (0.89.3): Spirit healers their own switch, the exits and the rides Map places'.
Nav.AddLayer("spiritHealers", "Spirit healers", Guard(SpiritHealers), { group = "Places", default = true, icon = HEALER_FILE, feature = "healers" })
Nav.AddLayer("zoneExits", "Zone exits", Guard(ZoneExits), { group = "Places", default = true, icon = EXIT_FILE, feature = "places" })
Nav.AddLayer("rides", "Boats and zeppelins", Guard(Rides), { group = "Places", default = true, icon = RIDE_FILE, feature = "places" })

--------------------------------------------------------------------------------
-- Minimap: mailboxes and spirit healers near you
--------------------------------------------------------------------------------

local MM = ns.RaresMinimap
local PIN = 12
-- (a mailbox as large as the game's own minimap mailbox: 18 px in the user's picture beside ours at 12 - a picture
-- 2026-12-22 04:44, report 20261222-043350 "...")
local MAIL_PIN = 18
local FAST = 0.1

-- 0.89.3: no module switch; the minimap's spirit healers need the Spirit healers switch too.
local function MinimapOn(kind)
	local db = Settings()
	if not db then return false end
	local mail, healer = db.minimapMail ~= false, db.healers ~= false and db.minimapHealers ~= false
	if kind == "mail" then return mail end
	if kind == "healer" then return healer end
	return mail or healer
end

local function InInstance()
	local inside = IsInInstance()
	if issecretvalue(inside) then return true end
	return inside and true or false
end

-- Everything that can show on a continent: { c, north, west, kind, title }.
local spots = {}
local function Spots(continent)
	local db = Settings()
	local key = tostring(continent) .. ":" .. tostring(MinimapOn("mail")) .. ":" .. tostring(MinimapOn("healer")) .. ":" .. tostring(db and db.healerOtherFaction)
	if spots[key] then return spots[key] end
	local list = {}
	if MinimapOn("mail") then
		local side = ns.MySide()
		for _, entry in ipairs(ns.Data and ns.Data.POI and ns.Data.POI.mailbox or {}) do
			if entry[3] == continent and (entry[2] == "N" or entry[2] == side) then
				list[#list + 1] = { north = entry[4], west = entry[5], kind = "mail", title = "Mailbox" }
			end
		end
	end
	if MinimapOn("healer") then
		for _, entry in ipairs(ns.Data and ns.Data.SpiritHealers or {}) do
			if entry[1] == continent and HealerUsable(entry) then list[#list + 1] = { north = entry[2], west = entry[3], kind = "healer", title = "Spirit Healer", line = HealerLine(entry) } end
		end
	end
	spots[key] = list
	return list
end

local layer
local pins, used = {}, 0

local function PinEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip:AddLine(self.spot.title, 1, 1, 1)
	if (self.spot.kind == "healer" or self.spot.kind == "standIn") and self.spot.line then GameTooltip:AddLine(self.spot.line, 0.86, 0.87, 0.88) end
	GameTooltip:Show()
end

-- Test mode's stand-in pins (Places.lua, plan 2026-10-19 Task 12): drawn with these, whatever the two kinds' switches
-- say, while the test runs; none otherwise.
local NO_STAND_INS = {}
local function StandInsOn() return ns.Places ~= nil and ns.Places.HasStandIns ~= nil and ns.Places.HasStandIns() end
local function StandIns() return StandInsOn() and ns.Places.StandInSpots() or NO_STAND_INS end -- Places.lua's own list

local function Layer()
	if layer then return layer end
	layer = CreateFrame("Frame", nil, Minimap)
	layer:SetAllPoints(Minimap)
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 4)
	layer:Hide()
	return layer
end

local function PlacePin(spot, x, y)
	used = used + 1
	local pin = pins[used]
	if not pin then
		pin = CreateFrame("Frame", nil, layer)
		pin:SetFrameLevel(layer:GetFrameLevel() + 2)
		pin:SetSize(PIN, PIN)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		pin:EnableMouse(true)
		pin:SetScript("OnEnter", Guard(PinEnter))
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		pins[used] = pin
	end
	if spot.kind == "standIn" then
		if pin.kind ~= spot.icon then
			pin.kind = spot.icon -- the look changes with the stand-in, not with the kind
			if spot.atlas and not spot.square and HasAtlas(spot.atlas) then pin.icon:SetAtlas(spot.atlas) else pin.icon:SetTexture(spot.icon) end
			pin.icon:SetTexCoord(0, 1, 0, 1)
			if spot.square then pin.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
			pin:SetSize(PIN, PIN)
		end
	elseif pin.kind ~= spot.kind then
		pin.kind = spot.kind
		pin.icon:SetTexCoord(0, 1, 0, 1)
		if spot.kind == "mail" then
			if HasAtlas(MAIL_ATLAS) then pin.icon:SetAtlas(MAIL_ATLAS) else pin.icon:SetTexture(MAIL_FILE) end
			pin:SetSize(MAIL_PIN, MAIL_PIN)
		else
			pin.icon:SetTexture(HEALER_FILE)
			pin:SetSize(PIN, PIN)
		end
	end
	pin.spot = spot
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", layer, "CENTER", x, y)
	pin:Show()
end

local function HideAll()
	used = 0
	for _, pin in ipairs(pins) do pin:Hide() end
	if layer then layer:Hide() end
end

-- One redraw: the spots within the minimap (none held at the rim: a mailbox past the edge says nothing). shared: from
-- a tick, the view the other minimap layers read in this frame (RaresMinimap.lua FrameView).
-- A spot pinned when it lies within reach (yards) and inside the minimap's shape.
local function Near(v, reach, spot)
	local dn, dw = spot.north - v.north, spot.west - v.west
	if dn * dn + dw * dw <= reach * reach then
		local x, y = MM.Project(v, spot.north, spot.west)
		if MM.Inside(v, x, y) then PlacePin(spot, x, y) end
	end
end

local function Draw(shared)
	local standIns = StandIns()
	if not (MM and MM.View) or not (MinimapOn() or #standIns > 0) or InInstance() then HideAll() return false end
	local v = (shared == true and MM.FrameView) and MM.FrameView() or MM.View()
	if not v then HideAll() return false end
	Layer()
	local Tk = ns.MinimapTick if Tk and Tk.Anchor then Tk.Anchor(layer, v, pins) end -- (where these pins are drawn from: the glide, MinimapTick.lua)
	used = 0
	local reach = v.yards * 1.42
	if MinimapOn() then
		for _, spot in ipairs(Spots(v.continent)) do Near(v, reach, spot) end
	end
	for _, spot in ipairs(standIns) do
		if spot.c == v.continent then Near(v, reach, spot) end
	end
	for i = used + 1, #pins do pins[i]:Hide() end
	layer:SetShown(used > 0)
	return true
end
Extras.DrawMinimap = Draw

-- When it runs: the shared minimap driver (Modules/Guide/MinimapTick.lua; plan 2026-10-12 Task 26: one driver for
-- every minimap layer) redraws ten times a second while you walk or turn a rotating minimap, five times a second on
-- a flight, a boat or a zeppelin, and once where you stop or land. Its own events: a zone change, a loading screen,
-- a zoom - registered only while a kind of pin is on.
local Ticks = ns.MinimapTick
local tickLayer
local events = CreateFrame("Frame")
local EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "MINIMAP_UPDATE_ZOOM" }
events:SetScript("OnEvent", Guard(function() Draw() end))

if Ticks then
	tickLayer = Ticks.Listen(function(shared, ended)
		if not (MinimapOn() or StandInsOn()) or InInstance() then return end
		Draw(shared and not ended)
	end, { on = function() return MinimapOn() or StandInsOn() end, walk = function() return (MinimapOn() or StandInsOn()) and not InInstance() end, every = FAST })
end
Extras.MinimapRunning = function() return Ticks ~= nil and Ticks.Walking(tickLayer) end

-- Test mode's stand-in pins came or went (Places.lua): one redraw, and the shared driver asked again (it follows you
-- while they are up).
function Extras.StandInsChanged()
	Draw()
	if Ticks then Ticks.Refresh() end
end
-- Whether a stand-in pin is on the minimap now.
function Extras.StandInsShown()
	if not (layer and layer:IsVisible()) then return false end
	for i = 1, used do
		local pin = pins[i]
		if pin and pin.spot and pin.spot.kind == "standIn" and pin:IsShown() then return true end
	end
	return false
end

-- A settings change (Map and arrow's Refresh): the lists again, the events on or off, one redraw.
function Extras.Refresh()
	spots = {}
	healerCache, exitCache, rideCache = {}, {}, {}
	events:UnregisterAllEvents()
	if MinimapOn() then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
	Draw()
	if Ticks then Ticks.Refresh() end
end
