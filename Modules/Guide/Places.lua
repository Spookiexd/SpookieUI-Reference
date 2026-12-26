-- Guide: places on the world map - innkeepers, mailboxes, banks, auctioneers, repairs, ammunition and pet food
-- vendors, stable masters, class and profession trainers. Data: Data/POI.lua (generated from the classic database,
-- see its header). Each kind is a layer of the map (Modules/Guide/Navigation.lua), switched on and off with the
-- SpookieUI button on the map; the layers for hunters start on for hunters only, trainers show the character's own
-- class and professions. NPCs of the other faction are never shown.
--
-- No module of its own: nothing here has settings beyond the layer switches, and if this file fails the map still
-- works without these layers.
--
-- Ammunition and pet food vendors: the database's lists checked against Wowhead Classic when Data/POI.lua is generated
-- (data-sources/build-poi.js, rulebook "Vendor data"); nothing is read from merchant windows at run time. Ammunition
-- vendors list arrows / bullets and their quivers and ammo pouches (the database's own stock lists, 0.77.2).

local _, ns = ...

local issecretvalue = issecretvalue or function() return false end

local Guard = ns.Guard("map places")

local TRACKING = "Interface\\Minimap\\Tracking\\"
local ICON = "Interface\\Icons\\"

-- What a trainer teaches: the profession's own icon, or the class icon - on the map, on its target button and in its
-- tooltip. 0.99.124 (the user's video 2026-11-15) drew every trainer as the minimap's one grey tracking icon, because
-- the square spell and item icons in a city read as a heap of loot; then every profession looked alike (the user,
-- 2026-11-18: "..."). Since 0.99.158 a trainer's own art sits in a round
-- marker the size of the other map markers (NavigationMap.lua's round look: the icon cut round, Blizzard's minimap
-- button ring), so each one is told apart and nothing is a square. The icons are the classic ones Data/Professions.lua
-- uses too (First Aid: its own red drop, Spell_Holy_SealOfSacrifice - 0.99.183, the user 2026-11-21: "...". The 0.99.122 crash reading that file was a texture filter on Blizzard art, gone
-- since 0.99.123; no filter is ever passed for Blizzard's icons).
local PROFESSION_ICON = {
	Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Enchanting = "Trade_Engraving", Engineering = "Trade_Engineering",
	Herbalism = "Spell_Nature_NatureTouchGrow", Mining = "Trade_Mining", Skinning = "INV_Misc_Pelt_Wolf_01", Leatherworking = "INV_Misc_ArmorKit_17",
	Tailoring = "Trade_Tailoring", Cooking = "INV_Misc_Food_15", ["First Aid"] = "Spell_Holy_SealOfSacrifice", Fishing = "Trade_Fishing",
	Survival = "Spell_Fire_Fire", Poisons = "Trade_BrewPoison",
}
local CLASS_ICON = {
	Warrior = "ClassIcon_Warrior", Paladin = "ClassIcon_Paladin", Hunter = "ClassIcon_Hunter", Rogue = "ClassIcon_Rogue", Priest = "ClassIcon_Priest",
	Shaman = "ClassIcon_Shaman", Mage = "ClassIcon_Mage", Warlock = "ClassIcon_Warlock", Druid = "ClassIcon_Druid",
}
local WEAPON_ICON = "INV_Sword_04"
-- The database's specialist trainers (their notes are their subtitles) under the profession they teach: its icon, and
-- "Mine" for a character of that profession. "Profession" (two NPCs whose craft the data does not name) keeps the
-- tracking icon.
local PROFESSION_OF = {
	Weaponsmith = "Blacksmithing", Armorsmith = "Blacksmithing", ["Weapon Crafter"] = "Blacksmithing", ["Armor Crafter"] = "Blacksmithing",
	["Special Weapon Crafter"] = "Blacksmithing", ["Trauma Surgeon"] = "First Aid", Physician = "First Aid",
	["Expert Leathercrafter"] = "Leatherworking", ["Superior Butcher"] = "Cooking",
}
local function ProfessionOf(note) return note and (PROFESSION_OF[note] or note) or nil end
-- 0.99.513 (the user 2026-12-13: battlemasters, a mage's portal trainers, anvils, forges and moonwells on the map):
-- their art by the game's own file numbers, read from the client's Item and SpellMisc tables (build 1.60.1.71139,
-- data-sources/wago-cache) so no file name is guessed - the Blacksmith Hammer (item 5956), Smelting (spell 2656),
-- Elune's Grace (2651: a moon); your side's Insignia (items 18834 / 18854) and its Portal spell (11417 / 10059).
local OWN_ICON = { anvil = 133057, forge = 135811, moonwell = 135900, poison = 132273 } -- (poison: Instant Poison's icon, item 6947)
local SIDE_ICON = { battlemaster = { Horde = 133453, Alliance = 133452 }, portal = { Horde = 135744, Alliance = 135748 } }
local function KindIcon(key)
	if OWN_ICON[key] then return OWN_ICON[key] end
	local bySide = SIDE_ICON[key]
	if not bySide then return nil end
	local side = UnitFactionGroup and UnitFactionGroup("player")
	return bySide[side] or bySide.Horde
end
-- A pin's own icon (a texture path or file number) and whether it is the entry's own art (true) or the kind's
-- tracking icon (false).
local function EntryIcon(kind, note)
	local own = KindIcon(kind.key)
	if own then return own, true end
	local profession = kind.key == "profession" and ProfessionOf(note)
	if profession and PROFESSION_ICON[profession] then return ICON .. PROFESSION_ICON[profession], true end
	if kind.key == "class" and note and CLASS_ICON[note] then return ICON .. CLASS_ICON[note], true end
	if kind.key == "weaponmaster" then return ICON .. WEAPON_ICON, true end
	return kind.icon, false
end

-- Class and profession trainers: one switch per group, "off", "mine" (your class, your professions) or "all"
-- (navigation.classTrainers / professionTrainers, 0.99.158; the user 2026-11-18: "...").
-- The map's Show tile turns its group off and back on at the scope it had (lastScope: this session's, else Mine), as the
-- rare tile does; the tile's right-click panel and the Map page choose Mine or All (MapRail.lua, Navigation.lua).
local SCOPE_KEY = { class = "classTrainers", profession = "professionTrainers" }
local SCOPES = { off = true, mine = true, all = true }
local lastScope = {}
local function NavDB() return ns.GetDB and ns.GetDB("navigation") or nil end
local function TrainerScope(group)
	local db, key = NavDB(), SCOPE_KEY[group]
	local value = db and key and db[key]
	value = SCOPES[value] and value or "mine"
	-- (remembered whenever seen on: set Off from the Map page, the tile still comes back at All)
	if value ~= "off" then lastScope[group] = value end
	return value
end
-- The scope the group comes back at when it is turned on (its scope now while on).
local function LastScope(group)
	local now = TrainerScope(group)
	if now ~= "off" then return now end
	return lastScope[group] or "mine"
end
local function SetTrainerScope(group, scope)
	local key = SCOPE_KEY[group]
	if not (key and SCOPES[scope]) then return end
	local was = TrainerScope(group)
	if was ~= "off" then lastScope[group] = was end
	if scope ~= "off" then lastScope[group] = scope end
	if was == scope then return end
	ns.SetOption("navigation", key, scope) -- (the module's Refresh redraws the pins)
end
local isHunter = select(2, UnitClass("player")) == "HUNTER"
-- The database's note is the English class name: made from the class file name (HUNTER -> Hunter), so the
-- filter also works on clients in other languages.
local classFile = select(2, UnitClass("player")) or ""
local myClass = classFile:sub(1, 1) .. classFile:sub(2):lower()

-- A trainer's role line is its in-game subtitle: "Hunter Trainer", "Alchemy Trainer".
local function Trainer(note)
	return note and (note .. " Trainer") or "Trainer"
end

-- key = { label, group, atlas, texture, default, filter(entry) -> bool, role, object (not an NPC: no target button) }
-- role: the line under the pin's name, singular like the NPC's own subtitle (a string, or a function of the note).
-- scope: a trainer group (class / profession): its filter only at Mine, its switch navigation.<group>Trainers.
-- round: drawn as the entry's own icon in a round marker (NavigationMap.lua) where EntryIcon has one. except: a note
-- left out (the weapon masters in the profession list: their own layer).
local KINDS = {
	{ key = "innkeeper", label = "Innkeepers", group = "Places", atlas = "Innkeeper", icon = TRACKING .. "Innkeeper", default = true, role = "Innkeeper" },
	{ key = "mailbox", label = "Mailboxes", group = "Places", atlas = "Mailbox", icon = TRACKING .. "Mailbox", default = true, role = "Mailbox", object = true },
	{ key = "banker", label = "Bankers", group = "Places", atlas = "Banker", icon = TRACKING .. "Banker", default = false, role = "Banker" },
	{ key = "auction", label = "Auction houses", group = "Places", atlas = "Auctioneer", icon = TRACKING .. "Auctioneer", default = false, role = "Auctioneer" },
	{ key = "repair", label = "Repair vendors", group = "Places", atlas = "Repair", icon = TRACKING .. "Repair", default = false, role = "Repair vendor" },
	{ key = "class", label = "Class trainers", group = "Trainers", atlas = "Class", icon = TRACKING .. "Class", default = true, role = Trainer, scope = "class", round = true,
		filter = function(entry) return entry[7] == myClass end },
	{ key = "profession", label = "Profession trainers", group = "Trainers", atlas = "Profession", icon = TRACKING .. "Profession", default = true, role = Trainer, scope = "profession", round = true, except = "Weapon Master",
		filter = function(entry, professions) return professions[ProfessionOf(entry[7]) or ""] == true end },
	{ key = "riding", label = "Riding trainers", group = "Trainers", atlas = "Class", icon = TRACKING .. "Class", default = false, role = "Riding Trainer" },
	-- Weapon masters are trainers of the profession type in the database; the generator gives them this note. Their
	-- marker: a sword in the round marker (no longer the class trainers' tracking icon, now that those show their class).
	{ key = "weaponmaster", label = "Weapon masters", group = "Trainers", atlas = "Class", icon = TRACKING .. "Class", default = false, source = "profession", role = "Weapon Master", round = true,
		filter = function(entry) return entry[7] == "Weapon Master" end },
	{ key = "ammo", label = "Ammunition vendors", group = "Hunter", atlas = "Ammunition", icon = TRACKING .. "Ammunition", default = isHunter, role = "Ammunition vendor" },
	{ key = "petfood", label = "Pet food vendors", group = "Hunter", atlas = "Food", icon = TRACKING .. "Food", default = isHunter, role = "Pet food vendor" },
	{ key = "stable", label = "Stable masters", group = "Hunter", atlas = "StableMaster", icon = TRACKING .. "StableMaster", default = isHunter, role = "Stable Master" },
	{ key = "pettrainer", label = "Pet trainers", group = "Hunter", atlas = "StableMaster", icon = TRACKING .. "StableMaster", default = isHunter, role = "Pet Trainer" },
	-- 0.99.513 (the user 2026-12-13). Battlemasters: for everyone; the role is the title ("...").
	-- Portal trainers: a layer for mages only (class: no layer, no tile and no pins on another class). The stations are
	-- objects, one entry per smithy or well (Data/POI.lua); station: the professions that work at one - until the tile
	-- is clicked they show for a character with one of those, and for nobody else (StationShown).
	{ key = "battlemaster", label = "Battlemasters", group = "Places", icon = TRACKING .. "Class", default = true, round = true,
		role = function(note) return note or "Battlemaster" end },
	{ key = "portal", label = "Portal trainers", group = "Trainers", icon = TRACKING .. "Class", default = true, round = true, role = "Portal Trainer", class = "MAGE" },
	-- Poison vendors (2026-12-22, the user: "..."): a rogue's layer as the portal trainers are a
	-- mage's - who sells Flash Powder (Data/POI.lua poison); the role is the vendor's own title.
	{ key = "poison", label = "Poison vendors", group = "Places", icon = TRACKING .. "Class", default = true, round = true, class = "ROGUE",
		role = function(note) return note or "Poison Supplier" end },
	{ key = "anvil", label = "Anvils", group = "Places", icon = TRACKING .. "Profession", round = true, role = "Anvil", object = true,
		station = { "Blacksmithing", "Engineering", "Mining" } },
	{ key = "forge", label = "Forges", group = "Places", icon = TRACKING .. "Profession", round = true, role = "Forge", object = true,
		station = { "Blacksmithing", "Engineering", "Mining" } },
	{ key = "moonwell", label = "Moonwells", group = "Places", icon = TRACKING .. "Profession", round = true, role = "Moonwell", object = true,
		station = { "Tailoring" } },
}

-- The character's professions by name, from the game (nil when the API is missing or values are secret).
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

local MySide = ns.MySide

-- Pins are computed once per map and kind and kept; the wheel and zoom never recompute them.
local cache = {}

-- A station's layer (anvils, forges, moonwells): what its tile was last set to (navigation.layers, as every layer);
-- never set, it shows for a character with a profession that works at one. The professions are read once and again
-- after SKILL_LINES_CHANGED (ForgetProfessions below).
local stationMine = {}
local function StationShown(kind)
	local db = NavDB()
	local saved = db and type(db.layers) == "table" and db.layers[kind.key]
	if saved ~= nil then return saved and true or false end
	local mine = stationMine[kind.key]
	if mine == nil then
		mine = false
		local professions = MyProfessions()
		for _, name in ipairs(kind.station) do if professions[name] then mine = true break end end
		stationMine[kind.key] = mine
	end
	return mine
end
local function SetStationShown(kind, on)
	local db = NavDB()
	if db and type(db.layers) == "table" then db.layers[kind.key] = on and true or false end
end

-- 0.48.1 read every merchant window and kept what it saw in SpookieUIDB.modules.navigation.vendorsSeen. That
-- learning is gone (the vendor lists are checked against Wowhead Classic when Data/POI.lua is generated); its saved
-- table is dropped once at login so no dead data lingers.
-- 0.99.158: the trainer layers' own switches (layers.class, classAll, profession, professionAll) went with them: the
-- groups are navigation.classTrainers / professionTrainers now (Navigation.lua's "trainerScopes" split carried them
-- over at load); their dead entries in layers go at the same login, once the scope keys are there.
local DEAD_LAYERS = { "class", "classAll", "profession", "professionAll" }
local function DropVendorsSeen()
	local db = SpookieUIDB and SpookieUIDB.modules and SpookieUIDB.modules.navigation
	if not db then return end
	db.vendorsSeen = nil
	if type(db.layers) == "table" and SCOPES[db.classTrainers] and SCOPES[db.professionTrainers] then
		for _, key in ipairs(DEAD_LAYERS) do db.layers[key] = nil end
	end
end
local cleanup = CreateFrame("Frame")
cleanup:RegisterEvent("PLAYER_LOGIN")
cleanup:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	Guard(DropVendorsSeen)()
end)

-- Places show on zone maps and finer (a zone, a dungeon, a city's micro map), never on a continent or the world map
-- (report 20261015-090936, the world map: "...").
-- Told by the map's own type (C_Map.GetMapInfo mapType, plain-checked); a map the client cannot type keeps its places.
local NONE = {}
local function ZoneOrFiner(mapID)
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	local mapType = ok and type(info) == "table" and ns.Plain(info.mapType, "number") or nil
	local zone = Enum.UIMapType and ns.Plain(Enum.UIMapType.Zone, "number") or 3
	return mapType == nil or mapType >= zone
end

-- The kind's filter now: a trainer group's only at Mine (All: every trainer of that type).
local function FilterOf(kind)
	if kind.scope and TrainerScope(kind.scope) == "all" then return nil end
	return kind.filter
end

local function Provider(kind)
	return function(mapID)
		-- (a trainer group's scope is part of the key: Mine and All are two lists)
		local cacheKey = kind.key .. ":" .. (kind.scope and TrainerScope(kind.scope) or "") .. ":" .. tostring(mapID)
		if cache[cacheKey] then return cache[cacheKey] end
		if not ZoneOrFiner(mapID) then return NONE end
		-- A map whose continent the client cannot name yet places nothing; that empty list is not kept.
		local continent = ns.Nav.MapContinent(mapID)
		local category = kind.source or kind.key
		local entries = ns.Data.POI and ns.Data.POI[category] or {}
		local filter = FilterOf(kind)
		local side, professions = MySide(), filter and MyProfessions() or nil
		local list = {}
		for _, entry in ipairs(entries) do
			local name, entrySide, continent, x, y, z, note = entry[1], entry[2], entry[3], entry[4], entry[5], entry[6], entry[7]
			if (entrySide == "N" or entrySide == side) and (kind.except == nil or note ~= kind.except) and (not filter or filter(entry, professions)) then
				local role = type(kind.role) == "function" and kind.role(note) or kind.role
				local place = { c = continent, wx = x, wy = y, wz = z, title = name, note = role }
				local px, py = ns.Nav.PlaceOnMap(place, mapID)
				if px then
					local icon, own = EntryIcon(kind, note)
					-- Every kind but the mailbox is an NPC: the target button near it (Modules/Guide/Rares.lua).
					if not kind.object then place.npc = { name = name, role = role, icon = icon } end
					-- An ammunition vendor says what it sells and its quivers and ammo pouches by name (0.77.2, the user:
					-- "..."): "Sells bullets · shot pouch", "Small Shot Pouch".
					local lines = { role }
					if kind.key == "ammo" and note then
						lines[2] = "Sells " .. note
						if entry[8] then lines[3] = entry[8] end
					end
					-- roleIcon: a trainer's own icon only; a service's tooltip keeps its atlas markup (review 0.99.125).
					-- round: the trainer's own icon in the round marker (no atlas: SetPinLook would draw that instead);
					-- a note without an icon keeps the kind's tracking art.
					local round = kind.round and own
					list[#list + 1] = { x = px, y = py, atlas = not round and kind.atlas or nil, icon = round and icon or kind.icon or icon,
						round = round or nil, title = name, lines = lines, place = place, roleIcon = own and icon or nil }
				end
			end
		end
		if continent then cache[cacheKey] = list end
		return list
	end
end

-- For docs/harness/run.lua: a layer's pins for a map, and the one-time cleanup of the old vendor records.
local providers = {}
ns.PlacesForTest = {
	Pins = function(key, mapID) return providers[key] and providers[key](mapID) end,
	ZoneOrFiner = ZoneOrFiner,
	DropVendorsSeen = DropVendorsSeen,
	EntryIcon = function(key, note)
		for _, kind in ipairs(KINDS) do if kind.key == key then return EntryIcon(kind, note) end end
	end,
	PROFESSION_ICON = PROFESSION_ICON, CLASS_ICON = CLASS_ICON, PROFESSION_OF = PROFESSION_OF,
	ForgetLastScope = function() wipe(lastScope) wipe(cache) end,
}

-- /spookie map: what the open map answers and where the points of interest of its continent land on it, layer by
-- layer. For the "no pins on this map" question: the numbers say whether the map, the continent lookup, the side or
-- class filter, the layer switch or the placement is at fault.
function ns.MapReport()
	local mapID = WorldMapFrame and WorldMapFrame:GetMapID()
	if not mapID then ns.Print("map: open the world map first") return end
	local info = C_Map.GetMapInfo(mapID)
	local continent = ns.Nav.MapContinent(mapID)
	ns.Print(("map %d '%s' (type %s, parent %s): continent %s, side %s"):format(mapID, info and info.name or "?", tostring(info and info.mapType), tostring(info and info.parentMapID), tostring(continent), tostring(MySide())))
	for _, corner in ipairs({ { 0, 0 }, { 1, 1 } }) do
		local ok, c, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(corner[1], corner[2]))
		local x, y
		if ok and pos then x, y = pos:GetXY() end
		ns.Print(("  corner %d,%d -> continent %s, world north %s, west %s"):format(corner[1], corner[2], tostring(ok and c), tostring(x), tostring(y)))
	end
	local side, professions = MySide(), MyProfessions()
	for _, kind in ipairs(KINDS) do
		local entries = ns.Data.POI and ns.Data.POI[kind.source or kind.key] or {}
		local filter = FilterOf(kind)
		local onContinent, passFilter, inside, examples = 0, 0, 0, {}
		for _, entry in ipairs(entries) do
			if entry[3] == continent then
				onContinent = onContinent + 1
				if (entry[2] == "N" or entry[2] == side) and (kind.except == nil or entry[7] ~= kind.except) and (not filter or filter(entry, professions)) then
					passFilter = passFilter + 1
					local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, entry[3], CreateVector2D(entry[4], entry[5]), mapID)
					local x, y
					if ok and pos then x, y = pos:GetXY() end
					local landed = x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1
					if landed then inside = inside + 1 end
					if #examples < 2 and (landed or #examples == 0) then
						examples[#examples + 1] = ("%s %.0f,%.0f -> %s,%s"):format(entry[1], entry[4], entry[5], x and ("%.2f"):format(x) or "nil", y and ("%.2f"):format(y) or "nil")
					end
				end
			end
		end
		if onContinent > 0 then
			ns.Print(("  %s: %s | on continent %d, past the side/class filter %d, inside this map %d | %s"):format(kind.key, ns.Nav.LayerShown(kind.key) and "shown" or "off", onContinent, passFilter, inside, table.concat(examples, "; ")))
		end
	end
	if ns.Nav.Report then ns.Nav.Report() end
	if ns.DungeonEntranceReport then ns.DungeonEntranceReport(mapID) end
	local layers = C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(mapID)
	for index, layer in ipairs(layers or {}) do
		ns.Print(("  art layer %d: %dx%d, scale %.2f-%.2f, extra zoom steps %d"):format(index, layer.layerWidth, layer.layerHeight, layer.minScale, layer.maxScale, layer.additionalZoomSteps))
	end
end

for _, kind in ipairs(KINDS) do
	-- (a class's own kind - a mage's portal trainers - is no layer at all on another class)
	if kind.class == nil or kind.class == classFile then
		providers[kind.key] = Guard(Provider(kind))
		local options = { group = kind.group, default = kind.default, icon = KindIcon(kind.key) or kind.icon, feature = "places" }
		if kind.scope then
			-- a trainer group: shown unless its scope is off; turned on, back at the scope it had
			local group = kind.scope
			options.isShown = function() return TrainerScope(group) ~= "off" end
			options.setShown = function(on) SetTrainerScope(group, on and LastScope(group) or "off") end
		elseif kind.station then
			options.isShown = function() return StationShown(kind) end
			options.setShown = function(on) SetStationShown(kind, on) end
		end
		ns.Nav.AddLayer(kind.key, kind.label, providers[kind.key], options)
	end
end

-- A new profession changes what "yours" means: listened to only while the places are on (plan 2026-10-12 Task 26);
-- turned on again, the profession pins are worked out afresh (a profession learned meanwhile).
local function ForgetProfessions()
	for key in pairs(cache) do
		if key:find("^profession") then cache[key] = nil end
	end
	wipe(stationMine)
end
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function()
	ForgetProfessions()
	ns.Nav.RefreshPins("profession")
	-- (a station's layer never clicked follows your professions: one learned or dropped shows or hides its pins)
	for _, kind in ipairs(KINDS) do if kind.station then ns.Nav.RefreshPins(kind.key) end end
end)

--------------------------------------------------------------------------------
-- Test mode (menu v3, plan 2026-10-19 Task 12; Navigation.lua tests.map): six stand-in pins around where you stand
-- when it starts - an innkeeper, a vendor, your class trainer, a flight master, a mailbox and a spirit healer, 25 to
-- 40 yards out, one every 60 degrees - drawn by this module's own pin code: on the minimap by MapExtras.lua's (the
-- mailbox and spirit healer pins), on the world map as a layer of their own when the player opens it (nothing opens
-- it for them: rulebook "Blizzard windows"). The layer's switch, menu and owner are the test itself: it is in no menu
-- and wants nothing while the test is off. A click on a stand-in does nothing. Stop takes them away.
--------------------------------------------------------------------------------

local MEDIA = ns.Style and ns.Style.MEDIA or "Interface\\AddOns\\SpookieUI\\Media\\"
local STAND_INS = {
	{ title = "Innkeeper", role = "Innkeeper", atlas = "Innkeeper", icon = TRACKING .. "Innkeeper", yards = 25 },
	{ title = "Vendor", role = "Trade Goods", atlas = "Repair", icon = TRACKING .. "Repair", yards = 28 },
	{ title = "Trainer", role = Trainer(myClass ~= "" and myClass or nil), atlas = "Class", icon = TRACKING .. "Class", yards = 31,
		class = CLASS_ICON[myClass] and (ICON .. CLASS_ICON[myClass]) or nil },
	{ title = "Flight Master", role = "Flight Master", atlas = "TaxiNode_Neutral", icon = TRACKING .. "FlightMaster", yards = 34 },
	{ title = "Mailbox", role = "Mailbox", atlas = "Mailbox", icon = TRACKING .. "Mailbox", yards = 37 },
	{ title = "Spirit Healer", role = "Spirit Healer", icon = MEDIA .. "Map\\SpiritHealer.tga", yards = 40 },
}
local standIns = {} -- the pins while the test runs: { c, north, west, title, role, atlas, icon, square, place }
local minimapSpots = {} -- as MapExtras.lua's minimap spots, made once a start (drawn 10 times a second while you move)
local function NOOP() end -- a click on a stand-in

local function StandInLayer(mapID)
	local list = {}
	for _, spot in ipairs(standIns) do
		local x, y = ns.Nav.PlaceOnMap(spot.place, mapID)
		if x then
			list[#list + 1] = { x = x, y = y, atlas = not spot.square and spot.atlas or nil, icon = spot.icon, square = spot.square,
				title = spot.title .. " (stand-in)", lines = { spot.role, "Test mode" }, place = spot.place, alone = true,
				onClick = NOOP, clusterHint = "nothing (a stand-in)" }
		end
	end
	return list
end
ns.Nav.AddLayer("standIns", "Test mode stand-ins", Guard(StandInLayer), { group = "Places",
	feature = function() return #standIns > 0 end, isShown = function() return #standIns > 0 end,
	setShown = function() end, menu = function() end })

local function SetStandIns(on)
	wipe(standIns)
	wipe(minimapSpots)
	local continent, north, west
	if on then continent, north, west = ns.Nav.PlayerWorldPosition() end
	if continent then
		for index, spec in ipairs(STAND_INS) do
			local angle = math.rad((index - 1) * 60) -- counter-clockwise from north: north, then toward the west
			local n, w = north + spec.yards * math.cos(angle), west + spec.yards * math.sin(angle)
			local icon, square = spec.class or spec.icon, spec.class ~= nil
			standIns[index] = { c = continent, north = n, west = w, title = spec.title, role = spec.role,
				atlas = spec.atlas, icon = icon, square = square,
				place = { c = continent, wx = n, wy = w, title = spec.title, note = spec.role, sample = true } }
			minimapSpots[index] = { kind = "standIn", c = continent, north = n, west = w, title = spec.title .. " (stand-in)",
				line = spec.role, atlas = spec.atlas, icon = icon, square = square }
		end
	end
	ns.Nav.RefreshPins("standIns")
	if ns.MapExtras and ns.MapExtras.StandInsChanged then ns.MapExtras.StandInsChanged() end
end

ns.NavTests = ns.NavTests or {}
local mapTesting = false
ns.NavTests.MapStart = function() mapTesting = true SetStandIns(true) end
ns.NavTests.MapStop = function() mapTesting = false SetStandIns(false) end
-- Shown: the pins on the minimap (or the world map open with them).
ns.NavTests.MapShown = function()
	if not (mapTesting and #standIns > 0) then return false end
	if ns.MapExtras and ns.MapExtras.StandInsShown and ns.MapExtras.StandInsShown() then return true end
	return (WorldMapFrame and WorldMapFrame:IsVisible()) and true or false
end

-- From Map and arrow's Refresh (Modules/Guide/Navigation.lua).
ns.Places = {
	-- Class and profession trainers (group "class" / "profession"): the scope "off" / "mine" / "all", the one it comes
	-- back at when turned on, and a new one (MapRail.lua's tile and its Mine | All choice).
	TrainerScope = TrainerScope,
	LastScope = LastScope,
	SetTrainerScope = SetTrainerScope,
	-- A kind's own art (battlemaster, portal, anvil, forge, moonwell): the game's file number, for its tile (MapRail.lua)
	-- and its row in Find anything (MapFindData.lua); nil for a kind drawn with a tracking icon.
	Icon = KindIcon,
	-- Whether Test mode's pins are up (MapExtras.lua draws them on the minimap); false while the test is off.
	HasStandIns = function() return #standIns > 0 end,
	-- The same pins as minimap spots (MapExtras.lua's Draw): the list itself, made once a start - read only. (Its copy
	-- StandInPins, read only by the harness, went in menu v3 Task 18.)
	StandInSpots = function() return minimapSpots end,
	Refresh = function(db)
		local on = db and db.places and true or false
		if on == (events.on == true) then return end
		events.on = on
		events:UnregisterAllEvents()
		if on then
			ForgetProfessions()
			events:RegisterEvent("SKILL_LINES_CHANGED")
		end
	end,
}
