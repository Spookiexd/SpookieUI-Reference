-- Find anything's answers ("Find nearest" until 0.99.513; 0.99.116, docs/mockups/map-unify/SPEC.md section 3; the user's decision 8 of 2026-11-15): what
-- a chip or a typed word asks for, and the places that answer it, nearest first. No frames here (Modules/Guide/MapFind.lua
-- draws them), nothing made or registered when the file loads.
--
-- Order: a chip, or a typed word that names a kind ("rep", "flight", "hunt", "ammo", "inn", "stable", "mail", "bank",
-- "auction", "train", "food"), gives the NEAREST THREE of that kind; then, under a "Places" heading, zones, dungeons and
-- raids and flight masters whose name holds the word, nearest first. (No town list exists in SpookieUI's data: a town is
-- found through its flight master's name, "Sun Rock Retreat, Stonetalon Mountains".)
-- 0.99.513: a word of 3 letters or more also names the world - creatures, objects, herbs, veins and items (D.Things,
-- Modules/Guide/FindWorld.lua) - listed last, five at most; "anvil", "forge", "moonwell", "battlemaster" and "portal"
-- name kinds of their own (Data/POI.lua's new lists). The field empty: what is on the map (D.FoundRows).
-- Distances are straight-line yards from you, as the arrow gives them (Nav.PlayerWorldPosition: continent, north, west).
-- The NPCs: Data/POI.lua's lists ({ name, side, continent, north, west, z, note[, extra] }, as Places.lua reads them),
-- your continent only, the other faction's never ("N" or your side). Flight masters: C_TaxiMap's nodes of your
-- continent's map, faction-filtered as the flight layer does (NavigationMap.lua Nav.FlightPoints).

local _, ns = ...

local D = {}
ns.MapFindData = D

local issecretvalue = issecretvalue or function() return false end

local TRACKING = "Interface\\Minimap\\Tracking\\"
local ICONS = "Interface\\Icons\\"
local MEDIA = ns.Style and ns.Style.MEDIA or "Interface\\AddOns\\SpookieUI\\Media\\"

D.COUNT = 3       -- the nearest of a kind
D.PLACES = 5      -- places under the heading, at most
D.HERE = 30       -- yards: "here" under this (a row's own yards otherwise)
D.CONTINENT_MAPS = { 1414, 1415 } -- Kalimdor, Eastern Kingdoms (Navigation.lua CONTINENT_MAP): the zones of both

local function Trainer(note) return note and (note .. " Trainer") or "Trainer" end
local function Note(note) return note end
-- A place kind's own art by the game's file number (Places.lua Icon), asked when a row is made: your side's.
local function KindIcon(key) return ns.Places and ns.Places.Icon and ns.Places.Icon(key) or nil end

-- The kinds. sets: Data/POI.lua's lists; note: entries with this note only; mine: "class" (your class) or "profession"
-- (your professions); taxi: the flight masters; role: the line under the name (a string or a function of the note);
-- words: what a typed word may name it by. The chips' icons are Blizzard's tracking icons (atlas, then the file).
local KINDS = {
	repair = { label = "Repair", sets = { "repair" }, atlas = "Repair", file = TRACKING .. "Repair", role = "Repair vendor",
		words = { "repair", "repairs", "armor", "armour" } },
	flight = { label = "Flight master", taxi = true, atlas = function() return ns.MapRail.FlightAtlas() end, file = TRACKING .. "FlightMaster", role = "Flight Master",
		words = { "flight", "flight master", "fly", "taxi", "gryphon", "wind rider" } },
	innkeeper = { label = "Innkeeper", sets = { "innkeeper" }, atlas = "Innkeeper", file = TRACKING .. "Innkeeper", role = "Innkeeper",
		words = { "inn", "innkeeper", "hearth", "hearthstone" } },
	class = { label = "Class trainer", sets = { "class" }, mine = "class", atlas = "Class", file = TRACKING .. "Class", role = Trainer,
		words = { "trainer", "train", "class", "class trainer" } },
	ammo = { label = "Ammunition", sets = { "ammo" }, atlas = "Ammunition", file = TRACKING .. "Ammunition", role = "Ammunition vendor",
		words = { "ammo", "ammunition", "arrow", "arrows", "bullet", "bullets", "quiver", "shot pouch" } },
	-- Food and drink: the general goods vendors (their own title as the line) and the innkeepers, who sell it too
	food = { label = "Food and drink", sets = { "general", "innkeeper" }, atlas = "Food", file = TRACKING .. "Food", role = Note,
		words = { "food", "drink", "water", "bread", "general goods", "supplies" } },
	mailbox = { label = "Mailbox", sets = { "mailbox" }, object = true, atlas = "Mailbox", file = TRACKING .. "Mailbox", role = "Mailbox",
		words = { "mail", "mailbox", "post" } },
	stable = { label = "Stable master", sets = { "stable" }, atlas = "StableMaster", file = TRACKING .. "StableMaster", role = "Stable Master",
		words = { "stable", "stables", "stable master", "pet" } },
	banker = { label = "Banker", sets = { "banker" }, atlas = "Banker", file = TRACKING .. "Banker", role = "Banker",
		words = { "bank", "banker", "vault" } },
	auction = { label = "Auction house", sets = { "auction" }, atlas = "Auctioneer", file = TRACKING .. "Auctioneer", role = "Auctioneer",
		words = { "auction", "auctioneer", "auction house", "ah" } },
	profession = { label = "Profession trainer", sets = { "profession" }, mine = "profession", atlas = "Profession", file = TRACKING .. "Profession",
		role = Trainer, words = { "profession", "profession trainer" } },
	petfood = { label = "Pet food", sets = { "petfood" }, atlas = "Food", file = TRACKING .. "Food", role = "Pet food vendor",
		words = { "pet food", "petfood", "meat", "fish", "fungus", "fruit", "cheese" } },
	pettrainer = { label = "Pet trainer", sets = { "pettrainer" }, atlas = "StableMaster", file = TRACKING .. "StableMaster", role = "Pet Trainer",
		words = { "pet trainer" } },
	riding = { label = "Riding trainer", sets = { "riding" }, atlas = "Class", file = TRACKING .. "Class", role = function(note) return note or "Riding Trainer" end,
		words = { "riding", "ride", "mount" } },
	weaponmaster = { label = "Weapon master", sets = { "profession" }, note = "Weapon Master", file = ICONS .. "INV_Sword_04", square = true,
		role = "Weapon Master", words = { "weapon", "weapons", "weapon master" } },
	-- 0.99.513 (the user 2026-12-13; Data/POI.lua's new lists, Places.lua's kinds and their art): "anvil" named the repair
	-- vendors until then.
	battlemaster = { label = "Battlemaster", sets = { "battlemaster" }, file = function() return KindIcon("battlemaster") end, square = true, role = Note,
		words = { "battlemaster", "battlemasters", "battleground", "battlegrounds", "bg", "pvp", "warsong", "arathi", "alterac" } },
	portal = { label = "Portal trainer", sets = { "portal" }, file = function() return KindIcon("portal") end, square = true, role = "Portal Trainer",
		words = { "portal", "portals", "portal trainer", "teleport" } },
	poison = { label = "Poison vendor", sets = { "poison" }, file = function() return KindIcon("poison") end, square = true, role = Note,
		words = { "poison", "poisons", "poison vendor", "flash powder" } },
	anvil = { label = "Anvil", sets = { "anvil" }, object = true, file = function() return KindIcon("anvil") end, square = true, role = "Anvil",
		words = { "anvil", "anvils", "smithy" } },
	forge = { label = "Forge", sets = { "forge" }, object = true, file = function() return KindIcon("forge") end, square = true, role = "Forge",
		words = { "forge", "forges", "smelt", "smelting" } },
	moonwell = { label = "Moonwell", sets = { "moonwell" }, object = true, file = function() return KindIcon("moonwell") end, square = true, role = "Moonwell",
		words = { "moonwell", "moonwells", "moon well" } },
}
for key, kind in pairs(KINDS) do kind.key = key end
D.KINDS = KINDS

-- The chips (SPEC: eight): Ammunition and Stable master for hunters; Bankers and Auction houses take their places for
-- every other class.
local CHIPS_HUNTER = { "repair", "flight", "innkeeper", "class", "ammo", "food", "mailbox", "stable" }
local CHIPS_OTHER = { "repair", "flight", "innkeeper", "class", "banker", "food", "mailbox", "auction" }
function D.Chips()
	return select(2, UnitClass("player")) == "HUNTER" and CHIPS_HUNTER or CHIPS_OTHER
end

-- A class or a profession by its name (the database's notes are English: Places.lua): "hunt" finds the hunter trainers,
-- "alch" the alchemy trainers. Made once each.
local CLASSES = { "Warrior", "Paladin", "Hunter", "Rogue", "Priest", "Shaman", "Mage", "Warlock", "Druid" }
local PROFESSIONS = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Mining", "Skinning", "Leatherworking",
	"Tailoring", "Cooking", "First Aid", "Fishing" }
local named = {}
local function Named(name, base)
	local kind = named[name]
	if not kind then
		kind = { key = base .. ":" .. name, label = name .. " trainer", sets = { base }, note = name, atlas = base == "class" and "Class" or "Profession",
			file = TRACKING .. (base == "class" and "Class" or "Profession"), role = Trainer, words = { name:lower(), name:lower() .. " trainer" } }
		named[name] = kind
	end
	return kind
end

-- Lower case, one space between words, trimmed.
function D.Clean(text)
	if type(text) ~= "string" or issecretvalue(text) then return "" end
	return (text:lower():gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- A typed word names a word of a kind: the same, the start of it (3 letters or more: "rep", "inn"), or it with an ending
-- ("repairs", "hunters").
local function Names(q, w)
	if q == w then return true end
	if #q >= 3 and w:sub(1, #q) == q then return true end
	if #w >= 3 and #q > #w and #q - #w <= 2 and q:sub(1, #w) == w then return true end
	return false
end

-- The kinds a typed word names (a list; empty when it names none).
function D.KindsFor(word)
	local q = D.Clean(word)
	local out = {}
	if q == "" then return out end
	local order = { "repair", "flight", "innkeeper", "class", "ammo", "food", "mailbox", "stable", "banker", "auction", "profession",
		"petfood", "pettrainer", "riding", "weaponmaster", "battlemaster", "portal", "poison", "anvil", "forge", "moonwell" }
	for _, key in ipairs(order) do
		for _, w in ipairs(KINDS[key].words) do
			if Names(q, w) then out[#out + 1] = KINDS[key] break end
		end
	end
	for _, list in ipairs({ { CLASSES, "class" }, { PROFESSIONS, "profession" } }) do
		for _, name in ipairs(list[1]) do
			local kind = Named(name, list[2])
			for _, w in ipairs(kind.words) do
				if Names(q, w) then out[#out + 1] = kind break end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Where you are
--------------------------------------------------------------------------------

-- The player's world point: { c, wx, wy } or nil (an instance, a loading screen).
function D.From()
	local c, north, west = ns.Nav.PlayerWorldPosition()
	if c and north and west then return { c = c, wx = north, wy = west } end
end

-- The map of a type a map lies in (mapType: Enum.UIMapType's number; walking up the parents).
local function MapOfType(mapID, mapType)
	for _ = 1, 8 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if type(info) ~= "table" then return nil end
		local t = ns.Plain(info.mapType, "number")
		if t == mapType then return mapID end
		if not t or t < mapType then return nil end
		mapID = info.parentMapID
	end
end
local function ZoneType() return Enum and Enum.UIMapType and ns.Plain(Enum.UIMapType.Zone, "number") or 3 end
local function ContinentType() return Enum and Enum.UIMapType and ns.Plain(Enum.UIMapType.Continent, "number") or 2 end

-- Your continent's map and the zone you are in (uiMapIDs; nil when the client cannot say).
function D.PlayerMaps()
	local mapID = C_Map.GetBestMapForUnit("player")
	return MapOfType(mapID, ContinentType()), MapOfType(mapID, ZoneType())
end

local function Distance(from, c, north, west)
	if not (from and c and north and west) or c ~= from.c then return nil end
	local dn, dw = north - from.wx, west - from.wy
	return math.sqrt(dn * dn + dw * dw)
end

-- "here" under D.HERE yards, else the yards ("2,410 yd"); nil for no distance (another continent, no position).
function D.YardsText(yards)
	if type(yards) ~= "number" then return nil end
	if yards < D.HERE then return "here" end
	local n = math.floor(yards + 0.5)
	if n >= 1000 then return ("%d,%03d yd"):format(math.floor(n / 1000), n % 1000) end
	return n .. " yd"
end

--------------------------------------------------------------------------------
-- The nearest of a kind
--------------------------------------------------------------------------------

-- Your professions by name (Places.lua's MyProfessions: plain values only).
local function MyProfessions()
	local names = {}
	if not (GetProfessions and GetProfessionInfo) then return names end
	local ok, list = pcall(function() return { GetProfessions() } end)
	if not ok then return names end
	for _, index in pairs(list) do
		if type(index) == "number" and not issecretvalue(index) then
			local okInfo, name = pcall(GetProfessionInfo, index)
			if okInfo and type(name) == "string" and not issecretvalue(name) then names[name] = true end
		end
	end
	return names
end

local function MyClass()
	local file = select(2, UnitClass("player")) or ""
	return file:sub(1, 1) .. file:sub(2):lower()
end

local function RoleOf(kind, note)
	if type(kind.role) == "function" then return kind.role(note) or kind.label end
	return kind.role or kind.label
end

-- A kind's texture: its file, or what its function answers now (0.99.513: a kind's own art by your side).
function D.KindFile(kind)
	local file = kind and kind.file
	if type(file) == "function" then file = file() end
	return file
end

-- A row: { key, kind, name, place, yards, icon = { atlas, file, square }, where (filled when drawn) }.
local function Row(kind, name, place, yards)
	return { key = ("%s|%d|%d"):format(name, math.floor((place.wx or 0) + 0.5), math.floor((place.wy or 0) + 0.5)),
		kind = kind, name = name, place = place, yards = yards, atlas = kind.atlas, file = D.KindFile(kind), square = kind.square }
end

-- Your continent's flight masters as rows (C_TaxiMap through the flight layer's provider).
local function TaxiRows(from, kind)
	local out = {}
	local continentMap = D.PlayerMaps()
	local nodes = continentMap and ns.Nav.FlightPoints and ns.Nav.FlightPoints(continentMap)
	for _, node in ipairs(type(nodes) == "table" and nodes or {}) do
		local p = node.place
		if p and node.x and node.x >= 0 and node.x <= 1 and node.y >= 0 and node.y <= 1 then
			local c, north, west = ns.Nav.PlaceWorldPosition(p)
			if c then
				local title = tostring(node.title or "Flight Master")
				local town, zone = title:match("^(.-),%s*(.+)$")
				local place = { c = c, wx = north, wy = west, mapID = p.mapID, x = p.x, y = p.y, title = town or title, note = "Flight Master" }
				local row = Row(kind, town or title, place, Distance(from, c, north, west))
				row.whereText = zone
				out[#out + 1] = row
			end
		end
	end
	return out
end

-- Every entry of a kind on your continent and your side (the other faction's never), as rows with their yards.
function D.Rows(kind, from)
	if not (kind and from) then return {} end
	if kind.taxi then return TaxiRows(from, kind) end
	local side = ns.MySide()
	local mine = kind.mine == "class" and MyClass() or nil
	local professions = kind.mine == "profession" and MyProfessions() or nil
	local out, seen = {}, {}
	local poi = ns.Data and ns.Data.POI or {}
	for _, set in ipairs(kind.sets or {}) do
		for _, entry in ipairs(poi[set] or {}) do
			local name, entrySide, c, north, west, z, note = entry[1], entry[2], entry[3], entry[4], entry[5], entry[6], entry[7]
			local fits = c == from.c and (entrySide == "N" or entrySide == side)
				and (not kind.note or note == kind.note)
				and (not mine or note == mine)
				and (not professions or (professions[note or ""] == true and note ~= "Weapon Master"))
			if fits then
				local id = ("%s|%d|%d"):format(name, math.floor(north + 0.5), math.floor(west + 0.5))
				if not seen[id] then
					seen[id] = true
					local role = RoleOf(kind, note)
					local place = { c = c, wx = north, wy = west, wz = z, title = name, note = role }
					-- an NPC: the target button near it (Rares.lua), as the map's own pins carry it (Places.lua)
					if not kind.object then place.npc = { name = name, role = role, icon = D.KindFile(kind) } end
					out[#out + 1] = Row(kind, name, place, Distance(from, c, north, west))
				end
			end
		end
	end
	return out
end

local function ByYards(a, b)
	if a.yards ~= b.yards then
		if a.yards and b.yards then return a.yards < b.yards end
		return a.yards ~= nil
	end
	return a.name < b.name
end

-- The nearest count (D.COUNT) of one or more kinds together, nearest first.
function D.Nearest(kinds, from, count)
	local all = {}
	for _, kind in ipairs(kinds) do
		for _, row in ipairs(D.Rows(kind, from)) do if row.yards then all[#all + 1] = row end end
	end
	table.sort(all, ByYards)
	local out, seen = {}, {}
	for _, row in ipairs(all) do
		if not seen[row.key] then
			seen[row.key] = true
			out[#out + 1] = row
			if #out >= (count or D.COUNT) then break end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Places by name: zones, dungeons and raids, flight masters
--------------------------------------------------------------------------------

local ZONE_KIND = { key = "zone", label = "Zone", file = ICONS .. "INV_Misc_Map_01", square = true }
local DUNGEON_KIND = { key = "dungeon", label = "Dungeon", atlas = "Dungeon", file = MEDIA .. "Map\\Portal.png" }
local RAID_KIND = { key = "raid", label = "Raid", atlas = "Raid", file = MEDIA .. "Map\\RaidPortal.png" }

-- The zones of both continents (and of yours, when it is another), read once a session: { name, mapID, continent map }.
local zones
function D.Zones()
	if zones then return zones end
	local list, seen = {}, {}
	local maps = {}
	for _, id in ipairs(D.CONTINENT_MAPS) do maps[#maps + 1] = id end
	local mine = D.PlayerMaps()
	if mine then
		local known = false
		for _, id in ipairs(maps) do if id == mine then known = true end end
		if not known then maps[#maps + 1] = mine end
	end
	for _, continentMap in ipairs(maps) do
		local ok, children = pcall(C_Map.GetMapChildrenInfo, continentMap, ZoneType())
		for _, child in ipairs(ok and type(children) == "table" and children or {}) do
			local id, name = ns.Plain(child.mapID, "number"), ns.Plain(child.name, "string")
			if id and name and not seen[id] then
				seen[id] = true
				list[#list + 1] = { name = name, mapID = id, continentMap = continentMap }
			end
		end
	end
	-- (a list nobody answered for is not kept: asked again next time)
	if #list > 0 then zones = list end
	return list
end
function D.ForgetZones() zones = nil end

local function ContinentName(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	return type(info) == "table" and ns.Plain(info.name, "string") or nil
end

-- The places whose name holds the word (2 letters or more), nearest first; another continent's after yours, by name.
function D.Places(word, from)
	local q = D.Clean(word)
	if #q < 2 then return {} end
	local out = {}
	local _, myZone = D.PlayerMaps()
	for _, zone in ipairs(D.Zones()) do
		if zone.name:lower():find(q, 1, true) then
			local place = { mapID = zone.mapID, x = 0.5, y = 0.5, title = zone.name, note = "Zone" }
			local c, north, west = ns.Nav.PlaceWorldPosition(place)
			local yards = Distance(from, c, north, west)
			if zone.mapID == myZone then yards = 0 end
			if c then place.c, place.wx, place.wy = c, north, west end
			local row = Row(ZONE_KIND, zone.name, place, yards)
			row.whereText = ContinentName(zone.continentMap) or "Zone"
			out[#out + 1] = row
		end
	end
	local guide = ns.DungeonGuide
	local list = {}
	if guide and guide.All then for _, d in ipairs(guide.All() or {}) do list[#list + 1] = d end end
	for _, raid in ipairs(ns.Data and ns.Data.Raids or {}) do list[#list + 1] = raid end
	for _, dungeon in ipairs(list) do
		local name = type(dungeon.name) == "string" and dungeon.name or nil
		if name and name:lower():find(q, 1, true) and guide and guide.EntranceOf then
			local ok, place = pcall(guide.EntranceOf, dungeon)
			if ok and type(place) == "table" then
				local c, north, west = ns.Nav.PlaceWorldPosition(place)
				place.title = place.title or name
				local kind = dungeon.raid and RAID_KIND or DUNGEON_KIND
				local row = Row(kind, name, place, Distance(from, c, north, west))
				row.wherePrefix = kind.label
				out[#out + 1] = row
			end
		end
	end
	for _, row in ipairs(TaxiRows(from, KINDS.flight)) do
		if row.name:lower():find(q, 1, true) or (row.whereText or ""):lower():find(q, 1, true) then
			row.wherePrefix = "Flight master"
			out[#out + 1] = row
		end
	end
	table.sort(out, ByYards)
	local kept = {}
	for i = 1, math.min(D.PLACES, #out) do kept[i] = out[i] end
	return kept
end

--------------------------------------------------------------------------------
-- The world by name (0.99.513, Modules/Guide/FindWorld.lua): creatures, objects and items
--------------------------------------------------------------------------------

D.THINGS = 5 -- rows under "In the world", at most
D.ROWS = 12  -- rows a typed word lists in all (the panel has no scroll bar: 0.99.117's lesson)

-- A hit's row: its nearest place and what the map will draw there. key "w:<the thing's key>"; world: the hit;
-- reach: FindWorld.lua's W.Reach; count: its markers in the zone of that place (the row says it when more than one).
-- The line under the name: an NPC's title or an item's source before the zone ("Leatherworking Supplies, Orgrimmar");
-- a thing that only stands in an instance names it; another side's NPC says whose it is.
local function ThingRow(hit, from)
	local W = ns.FindWorld
	local reach = W.Reach(hit, from)
	if not reach.place then return nil end
	local atlas, file, square = W.Look(hit)
	local row = { key = "w:" .. hit.key, world = hit, reach = reach, name = hit.name, place = reach.place, yards = reach.yards,
		atlas = atlas, file = file, square = square, count = reach.count }
	-- (0.99.522: an item people farm - the zone of its best farm, and no yards: the row shows its price)
	local best = hit.kind == "i" and W.Farms(hit)[1] or nil
	if best then
		row.farm = best
		row.whereText = best.kind == "closed" and "Not open yet" or best.where
	elseif reach.inside then
		row.whereText = "In " .. reach.inside
	else
		-- The zone under the name. A thing with several places there: the zone they are filed under - the one its
		-- "55 places" counts (a pool's or a spawn group's own zone in the database). A single place: the game's own
		-- answer for that very point (D.Where asks Nav.PlaceZone) - near a border the data's zone is only a best guess.
		if reach.count and reach.count > 1 and reach.map then
			local info = C_Map.GetMapInfo(reach.map)
			row.whereText = type(info) == "table" and ns.Plain(info.name, "string") or nil
		end
		local mySide = ns.MySide and ns.MySide() or nil
		if hit.side and mySide and hit.side ~= mySide then row.wherePrefix = hit.side == "A" and "Alliance" or "Horde"
		elseif hit.title then row.wherePrefix = hit.title
		elseif reach.source and reach.source ~= hit.name then row.wherePrefix = reach.source end
	end
	return row
end

-- The things a word names, as rows, and how many more there were. The best match by its words first (FindWorld.lua's
-- order), among equals the nearest.
function D.Things(word, from)
	local W = ns.FindWorld
	if not (W and W.Search) or #word < W.MIN then return {}, 0 end
	local hits, total = W.Search(word, D.THINGS * 4)
	local rows = {}
	for _, hit in ipairs(hits) do
		local row = ThingRow(hit, from)
		if row then rows[#rows + 1] = row end
	end
	table.sort(rows, function(a, b)
		if a.world.score ~= b.world.score then return a.world.score < b.world.score end
		if a.yards ~= b.yards then
			if a.yards and b.yards then return a.yards < b.yards end
			return a.yards ~= nil
		end
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end)
	local kept = {}
	for i = 1, math.min(D.THINGS, #rows) do kept[i] = rows[i] end
	return kept, math.max(0, total - #kept)
end

-- What this character put on the map (the field empty): a gold "On the map" heading and a row each, newest first.
function D.FoundRows(from)
	local W = ns.FindWorld
	local out = {}
	if not (W and W.Found) then return out end
	for _, hit in ipairs(W.Found()) do
		local row = ThingRow(hit, from)
		if row then
			row.found = true
			out[#out + 1] = row
		end
	end
	if #out > 0 then table.insert(out, 1, { head = "On the map", key = "head:On the map" }) end
	return out
end

--------------------------------------------------------------------------------
-- A query: { chip = kind key } or { word = text } -> rows, with { head = "Quests" } before the quests by name,
-- { head = "Places" } between what comes before and the places, and { head = "In the world" } before the creatures,
-- objects and items by name (0.99.513; last, and without its heading when nothing stands above)
--------------------------------------------------------------------------------

function D.Query(query, from)
	local out = {}
	if not query then return out end
	if query.chip then
		local kind = KINDS[query.chip]
		if kind then for _, row in ipairs(D.Nearest({ kind }, from)) do out[#out + 1] = row end end
		return out
	end
	local word = D.Clean(query.word)
	if word == "" then return out end
	local kinds = D.KindsFor(word)
	if #kinds > 0 then for _, row in ipairs(D.Nearest(kinds, from)) do out[#out + 1] = row end end
	-- 0.99.513: the world by name - creatures, objects and items, at most D.THINGS - comes last, after the quests and
	-- the places as they were. With things to list those two take three rows each at most, and a word never lists
	-- more than D.ROWS rows in all.
	local things, more = D.Things(word, from)
	local room = math.max(0, D.ROWS - #out - #things)
	local share = #things > 0 and 3 or nil
	-- 0.99.119: quests by name under a gold Quests heading (Modules/Guide/LockedQuests.lua, docs/mockups/locked-quests
	-- SPEC section 4): a word of 3 letters or more, at most 4, fewest steps first
	local LQ = ns.LockedQuests
	local quests = (LQ and LQ.Search and #word >= 3) and LQ.Search(word, from) or {}
	if LQ and #word >= 3 and ns.AvailableQuests and ns.AvailableQuests.QuestieLoaded() then
		-- SpookieUI steps aside for Questie (as the Quest givers tile): one grey line says so
		out[#out + 1] = { note = "Another quest addon shows quests", key = "note:questie" }
	elseif #quests > 0 and room > 0 then
		out[#out + 1] = { head = "Quests", key = "head:Quests" }
		local n = math.min(#quests, share or #quests, room)
		for i = 1, n do out[#out + 1] = quests[i] end
		room = room - n
	end
	local places = D.Places(word, from)
	if #places > 0 and room > 0 then
		-- (the heading parts the places from a kind's nearest; with places alone it would head nothing: the mockup's rule)
		if #out > 0 then out[#out + 1] = { head = "Places", key = "head:Places" } end
		for i = 1, math.min(#places, share or #places, room) do out[#out + 1] = places[i] end
	end
	if #things > 0 then
		-- (under a gold "In the world" heading when something stands above; one grey line when the word names more)
		if #out > 0 then out[#out + 1] = { head = "In the world", key = "head:In the world" } end
		for _, row in ipairs(things) do out[#out + 1] = row end
		if more > 0 then out[#out + 1] = { note = ("%d more: type more of the name"):format(more), key = "note:more" } end
	end
	return out
end

-- A row's second line: the zone under it (Nav.PlaceZone; worked out when the row is drawn, not for every entry), with
-- the place's kind before it for places ("Dungeon, The Barrens").
function D.Where(row)
	if row.where then return row.where end
	local text = row.whereText
	if not text then
		local ok, _, _, _, name = pcall(ns.Nav.PlaceZone, row.place)
		text = ok and name or nil
	end
	if row.wherePrefix then text = text and (row.wherePrefix .. ", " .. text) or row.wherePrefix end
	row.where = text or ""
	return row.where
end
