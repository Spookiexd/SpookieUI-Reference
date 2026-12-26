-- The Map page's rows that reach SpookieUI Map (0.99.116, docs/mockups/map-unify/SPEC.md section 4): one settings
-- place for SpookieUI's markers and OpenMap's map. Everything of OpenMap's goes through its bridge, our own file in the
-- SpookieUI_Map folder (OpenMapAPI.Spookie: Get, Set, Settings, Run; data-sources/openmap/files/SpookieUI_Bridge.lua),
-- never into OpenMap's own tables; its writes are refused in combat (OpenMap's Refresh touches Blizzard's group pins).
--
--   * merged rows: a SpookieUI setting also written to OpenMap's (Push, at login and on each change): Marker size ->
--     OpenMap's icon size (pinSize / 18, held to its range), Unexplored + Darkness -> its unexplored ("show" / "dim" /
--     "hide") and darkening, and OpenMap's own zone levels off (SpookieUI's show the range: two would show it twice);
--   * OpenMap's rows on the page (Map size, Brightness, Coordinates, Share where you are) read and write its settings;
--   * More map settings: generated at login from OpenMap's settings table (Settings(): its labels and types), every
--     row SpookieUI neither pins (its own markers stand for OpenMap's place icons: the bridge's PINNED), shows on the
--     page itself (MERGED) nor leaves out (developer and test rows). A key the build did not know (a new upstream
--     option) carries a "New" note. Without SpookieUI Map these rows are not there and the page's OpenMap rows are grey.
-- Off = free: nothing here runs unless SpookieUI Map is loaded (MapCompanion.lua's login calls Login).

local _, ns = ...

local Nav = ns.Nav
local Guard = ns.Guard("map settings")
local MODULE_ID = "navigation"

local MS = {}
Nav.MapSettings = MS

local function Bridge()
	local api = rawget(_G, "OpenMapAPI")
	local spookie = type(api) == "table" and rawget(api, "Spookie")
	if type(spookie) ~= "table" or type(spookie.Get) ~= "function" or type(spookie.Set) ~= "function" then return nil end
	return spookie
end

local function Settings() return ns.GetDB(MODULE_ID) or {} end

function MS.Ready() return Bridge() ~= nil end

function MS.Get(key)
	local spookie = Bridge()
	if not spookie then return nil end
	local ok, value = pcall(spookie.Get, key)
	return ok and value or nil
end

local combatSaid = false
function MS.Set(key, value)
	local spookie = Bridge()
	if not spookie then return false end
	if not InCombatLockdown() then combatSaid = false end -- (said again in the next fight)
	local ok, done, why = pcall(spookie.Set, key, value)
	if ok and done == false and why == "combat" and not combatSaid then
		combatSaid = true
		ns.Print("SpookieUI Map's settings change out of combat.")
	end
	return ok and done ~= false
end

-- A row of OpenMap's settings table (min, max, values ...), nil when there is none.
local function Row(key)
	local spookie = Bridge()
	if not (spookie and spookie.Settings) then return nil end
	local ok, rows = pcall(spookie.Settings)
	if not ok or type(rows) ~= "table" then return nil end
	for _, row in ipairs(rows) do if row.key == key then return row end end
end

local function Clamp(value, row)
	if row and type(row.min) == "number" and value < row.min then value = row.min end
	if row and type(row.max) == "number" and value > row.max then value = row.max end
	return value
end

-- OpenMap's fractions (1 = 100 %) as the page's percent.
function MS.Percent(key, default)
	local value = tonumber(MS.Get(key))
	if not value then return default end
	return math.floor(value * 100 + 0.5)
end
function MS.SetPercent(key, percent)
	MS.Set(key, Clamp((tonumber(percent) or 100) / 100, Row(key)))
end

-- Unexplored: Show (SpookieUI's reveal at no darkness), Darken (the reveal with its darkness) or Hide (the game's own).
function MS.Unexplored(settings)
	settings = settings or Settings()
	if not settings.mapReveal then return "hide" end
	if (tonumber(settings.mapRevealDarkness) or 0) <= 0 then return "show" end
	return "darken"
end
local keptDarkness -- (Show sets the darkness to 0; Darken brings back what it was this session)
function MS.SetUnexplored(value)
	local settings = Settings()
	if value == "hide" then
		ns.SetOption(MODULE_ID, "mapReveal", false)
	else
		if value == "show" then
			if (tonumber(settings.mapRevealDarkness) or 0) > 0 then keptDarkness = settings.mapRevealDarkness end
			ns.SetOption(MODULE_ID, "mapRevealDarkness", 0)
		elseif (tonumber(settings.mapRevealDarkness) or 0) <= 0 then
			ns.SetOption(MODULE_ID, "mapRevealDarkness", tonumber(keptDarkness) or 45)
		end
		ns.SetOption(MODULE_ID, "mapReveal", true)
	end
	MS.Push()
end

-- (Trainers: 0.99.116's one Yours / All, MS.SetTrainers, went in 0.99.158: each group has its own scope, Places.lua.)

-- SpookieUI Map's own view is the map this session (announced to it at login, MapSurface.lua): the window's place and size
-- are the game's.
function MS.OwnView() return rawget(_G, "SpookieUI_MapOwnFrame") == 1 end

-- SpookieUI's merged settings written to OpenMap's (out of combat; again at the next login otherwise).
function MS.Push()
	if not MS.Ready() or InCombatLockdown() then return end
	if ns.MapSurface.Off("push") then return end -- (map safe mode, MapSurface.lua)
	local settings = Settings()
	local size = Clamp((tonumber(settings.pinSize) or 18) / 18, Row("iconScale"))
	if math.abs((tonumber(MS.Get("iconScale")) or 1) - size) > 0.001 then MS.Set("iconScale", size) end
	-- 0.99.117 hotfix: OpenMap's own "dim" is never set from here. It draws a second copy of every explored piece's art
	-- with masks over each zone (SpookieUI_Map/Map/Stitch.lua Shade.Pieces, Shade.Texture); 0.99.116 set it for every
	-- SpookieUI player with Darken (the default), and the user's client lost the map's art and crashed in Orgrimmar
	-- (2026-11-15 04:34). Darken stays SpookieUI's own on the game's map; SpookieUI Map shows or hides, and a "dim"
	-- that 0.99.116 wrote goes back to OpenMap's default (Show).
	local mode = MS.Unexplored(settings)
	local unexplored = mode == "hide" and "hide" or "show"
	if MS.Get("unexplored") ~= unexplored then MS.Set("unexplored", unexplored) end
	-- (2026-12-16: on SpookieUI Map's own view the zone's name is that map's own label, so its levels are too - SpookieUI's
	-- beside Blizzard's label, ZoneLevels.lua, lie unseen under it; the page's one Zone levels switch holds for both)
	local levels = MS.OwnView() and settings.zoneLevels ~= false
	if MS.Get("zoneLevels") ~= levels then MS.Set("zoneLevels", levels) end
end

-- What SpookieUI tells the own view, once at login (the bridge, version 5): its zone levels (the new zones are in them),
-- and whether its own quest pins show - where they are switched off, the map's quest icons stand for the game's, which lie
-- unseen under it.
local function Tell()
	if not MS.OwnView() then return end -- (the usual map keeps OpenMap's own)
	local spookie = Bridge()
	if not (spookie and type(spookie.SetLayerCheck) == "function" and type(spookie.SetZoneLevels) == "function") then return end
	pcall(spookie.SetZoneLevels, ns.Data and ns.Data.ZoneLevels)
	pcall(spookie.SetLayerCheck, function(key) return Nav.MapWanted() and Nav.LayerShown(key) and true or false end)
end
-- A layer was switched on or off on the map (NavigationMap.lua SetLayerShown).
function MS.LayerChanged(key)
	if not MS.OwnView() or key ~= "logQuests" and key ~= "availableQuests" then return end
	local spookie = Bridge()
	if spookie and type(spookie.LayersChanged) == "function" then pcall(spookie.LayersChanged) end
end

function MS.VersionLine()
	local ours = ns.MapCompanion and ns.MapCompanion.FolderVersion() or "?"
	local api = rawget(_G, "OpenMap")
	local theirs = type(api) == "table" and type(rawget(api, "version")) == "string" and api.version or "?"
	return ("SpookieUI Map %s  \194\183  OpenMap %s"):format(ours, theirs)
end

function MS.Run(action)
	local spookie = Bridge()
	if not (spookie and spookie.Run) then return end
	local ok, done = pcall(spookie.Run, action)
	if ok and done == false then ns.Print("Open the world map first.") end
end

--------------------------------------------------------------------------------
-- More map settings: OpenMap's own rows, generated
--------------------------------------------------------------------------------

local more = 0
function MS.MoreCount() return more > 0 and (more + 3 .. " settings") or "3 settings" end

local function MoreShown(settings) return settings.mapMoreOpen == true end

-- One row of OpenMap's as an option of the page (nil for a kind the page has no control for).
local function OptionOf(row)
	local key = row.key
	local option = { label = row.label, tip = row.desc ~= "" and row.desc or nil, rowShownIf = MoreShown,
		enabledIf = function()
			local spookie = Bridge()
			if not spookie then return false end
			if spookie.Disabled then
				local ok, off = pcall(spookie.Disabled, key)
				if ok and off then return false end
			end
			return true
		end }
	if not row.known then option.note, option.noteColor = "New", "info" end
	if row.type == "toggle" then
		option.type = "check"
		option.get = function() return MS.Get(key) == true end
		option.set = function(value) MS.Set(key, value and true or false) end
	elseif row.type == "range" and type(row.min) == "number" and type(row.max) == "number" then
		option.type = "slider"
		local percent = row.percent and true or false
		local factor = percent and 100 or 1
		option.min, option.max = row.min * factor, row.max * factor
		option.step = (tonumber(row.step) or (percent and 0.05 or 1)) * factor
		if percent then option.unit = "%" end
		option.get = function() return (tonumber(MS.Get(key)) or row.min) * factor end
		option.set = function(value) MS.Set(key, Clamp((tonumber(value) or 0) / factor, row)) end
	elseif row.type == "select" and type(row.values) == "table" then
		local choices = {}
		for _, value in ipairs(row.sorting or {}) do choices[#choices + 1] = { value = value, label = tostring(row.values[value]) } end
		if #choices == 0 then
			for value, label in pairs(row.values) do choices[#choices + 1] = { value = value, label = tostring(label) } end
			table.sort(choices, function(a, b) return tostring(a.label) < tostring(b.label) end)
		end
		option.type, option.choices = #choices <= 3 and "choice" or "select", choices
		if option.type == "select" then option.width = 140 end
		option.get = function() return MS.Get(key) end
		option.set = function(value) MS.Set(key, value) end
	elseif row.type == "execute" then
		option.type, option.text = "button", "Run"
		option.onClick = Guard(function() MS.Set(key, true) end)
	else
		return nil
	end
	return option
end

local added = false
-- At login (before the options panel is built): OpenMap's rows into the More map settings section.
function MS.AddMore()
	if added then return end
	local spookie = Bridge()
	if not (spookie and spookie.Settings) then return end
	local ok, rows = pcall(spookie.Settings)
	if not ok or type(rows) ~= "table" then return end
	local page = ns.modules[MODULE_ID] and ns.modules[MODULE_ID].page
	local section
	for _, s in ipairs(page and page.sections or {}) do if s.title == "More map settings" then section = s break end end
	if not section then return end
	added = true
	local taken = {}
	for _, option in ipairs(section.options) do taken[option.label] = true end
	for _, sectionOption in ipairs(page.sections) do
		for _, option in ipairs(sectionOption.options or {}) do if option.label then taken[option.label] = true end end
	end
	for _, row in ipairs(rows) do
		if not (row.dev or row.pinned or row.merged or row.hidden) and type(row.label) == "string" and row.label ~= "" and not taken[row.label] then
			local option = OptionOf(row)
			if option then
				taken[row.label] = true
				section.options[#section.options + 1] = option
				section.rows[#section.rows + 1] = { row.label }
				more = more + 1
			end
		end
	end
end

-- MapCompanion.lua's login, with SpookieUI Map loaded.
function MS.Login()
	Guard(Tell)()
	Guard(MS.AddMore)()
	Guard(MS.Push)()
end

-- docs/harness/mapunify.lua
MS.OptionOfForTest = OptionOf
