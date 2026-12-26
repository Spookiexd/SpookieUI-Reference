-- Dungeon map window (2026-12-17; mock-up docs/mockups/dungeon-map-v1, approved that day: "ser bra ut"; facts
-- data-sources/out/dungeon-maps-2026-12-16/summary.md and docs/research/2026-12-16-dungeon-map-behaviour.md; build notes
-- docs/research/2026-12-17-dungeon-map-build.md). M inside a dungeon or raid opens SpookieUI's own map of it instead of the
-- world map: the client's own room pictures, the room you stand in lit, the other floors grey behind, the bosses where
-- they stand, your quests, chests, stairs and the way in, the bosses in kill order at the side. Its own switch on the
-- Dungeons page ("Map window" tab), on by default for everyone (new features ship on: Quality of life's setup group too).
--
-- Where you are: inside an instance an addon gets no position (rulebook "No player position inside Forever's dungeons").
-- The room's name does it: GetSubZoneText() at ZONE_CHANGED / ZONE_CHANGED_INDOORS / NEW_WMO_CHUNK, held 0.4 s at a
-- doorway (Model.Feed), lights that room and opens its floor; a name on several floors, or none, keeps the last floor and
-- light ("Last known"). Never "am I inside" from a nil map: GetInstanceInfo's instance map.
-- M: an override binding on a frame of ours, for the keys bound to TOGGLEWORLDMAP, only inside an instance we have a map
-- of, set and cleared only out of combat (a change in a fight waits for its end). The player's own bindings are never
-- written; outside, M is the world map as always. A key binding clicks our button by name (no secure frame of ours).
-- Off = free: no event, no frame, no binding; turned off, the window goes and M is the world map again.
-- Parts: Model.lua (pure: data, layout, floors), Window.lua (the frame and its motion).
local _, ns = ...

local MODULE_ID = "dungeonMapWindow"
local Guard = ns.Guard("dungeon map")
local Plain = ns.Plain or function(v) return v end

local DM = {}
ns.DungeonMap = DM

-- Records (never a page reset): each dungeon's floor and view, the window's place.
for _, key in ipairs({ "dmViews", "dmPoint" }) do ns.RECORDS[key] = true end

-- Quality of life's setup takes the module's qolDefaults (new features ship on, the user 2026-12-09).
if ns.QOL_MODULES then ns.QOL_MODULES[MODULE_ID] = true end

local M = ns.DungeonMapModel
local events = CreateFrame("Frame") -- a bare event frame (its events only while the module is on)
local binder = CreateFrame("Frame") -- owns the override bindings
local toggle                        -- the named button the M key clicks (made at the first binding)
local db
local enabled = false
local here = { key = nil, track = nil }
local bound = false
local wantBind = false
local hold = 0                      -- a doorway's 0.4 s hold: the newest ask wins

local function Settings() return db or {} end
local function On(key) local v = Settings()[key] return v == nil or v == true end

--------------------------------------------------------------------------------
-- Where you are
--------------------------------------------------------------------------------

-- The instance you stand in that we have a map of: its key, or nil outside / in one we have no map of.
local function InstanceKey()
	if not GetInstanceInfo then return nil end
	local ok, _, kind, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if not ok or not ns.IsPlain(kind) or (kind ~= "party" and kind ~= "raid") then return nil end
	if not ns.IsPlain(instanceID) or type(instanceID) ~= "number" then return nil end
	return M.KeyOfMap(instanceID)
end
DM.InstanceKey = InstanceKey

local function RoomName()
	local ok, name = pcall(GetSubZoneText)
	name = ok and Plain(name, "string") or nil
	return name or ""
end

local Feed
local function Ask()
	hold = hold + 1
	local mine = hold
	C_Timer.After(M.HOLD + 0.02, Guard(function() if mine == hold then Feed() end end))
end

function Feed()
	if not (here.key and here.track) then return end
	local d = M.Data(here.key)
	local res = M.Feed(here.track, d, RoomName(), GetTime())
	if res == "wait" then Ask()
	elseif res == "changed" and ns.DungeonMapWindow then ns.DungeonMapWindow.Where(here.key, here.track, false) end
end
DM.Feed = function() Feed() end

local ROOM_EVENTS = { "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "NEW_WMO_CHUNK" }
local function Want(event, on)
	if not (C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid(event)) then return end
	if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
end

--------------------------------------------------------------------------------
-- M: the override binding (out of combat only)
--------------------------------------------------------------------------------

-- One short line now and then (never a stream when M is pressed again and again).
local said = {}
local function Say(what, text)
	local now = GetTime()
	if said[what] and now - said[what] < 10 then return end
	said[what] = now
	ns.Print(text)
end

local function Toggle()
	local W = ns.DungeonMapWindow
	if not (W and enabled) then return end
	-- (Blizzard's world map is the player's, opened by the player: ours only toggles itself, never hides that one)
	local map = rawget(_G, "WorldMapFrame")
	if map and map:IsShown() then Say("world", "Esc closes the world map.") end
	if W.Shown() then W.Close() return end
	local key = here.key or InstanceKey()
	if key then
		W.Where(key, here.track or M.NewTracker(), false)
		W.Open(key)
	elseif bound and InCombatLockdown() then
		-- left the instance in a fight: the key is still ours until it ends (bindings never change in combat)
		Say("fight", "The map key opens the world map again after the fight.")
	end
end
DM.Toggle = Toggle

local function Bind(on)
	wantBind = on
	if InCombatLockdown() then
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	ClearOverrideBindings(binder)
	bound = false
	if not on then return end
	if not toggle then
		toggle = CreateFrame("Button", "SpookieUIDungeonMapToggle", UIParent)
		toggle:Hide()
		toggle:SetScript("OnClick", Guard(function() Toggle() end))
	end
	for _, key in ipairs({ GetBindingKey("TOGGLEWORLDMAP") }) do
		if type(key) == "string" and key ~= "" then
			SetOverrideBindingClick(binder, false, key, "SpookieUIDungeonMapToggle", "LeftButton")
			bound = true
		end
	end
end
DM.Bound = function() return bound end

-- M is ours here (DungeonMapOverlay.lua: the world map then shows the world, not a second dungeon map on it).
function DM.HoldsKey() return enabled and bound and here.key ~= nil end

--------------------------------------------------------------------------------
-- Entering and leaving
--------------------------------------------------------------------------------

local function UpdateHere()
	local key = enabled and InstanceKey() or nil
	if key ~= here.key then
		here.key = key
		here.track = key and M.NewTracker() or nil
		hold = hold + 1
	end
	for _, event in ipairs(ROOM_EVENTS) do Want(event, key ~= nil) end
	Bind(key ~= nil and On("mKey"))
	local W = ns.DungeonMapWindow
	if key then
		-- the first name at once (a loading screen is the doorway)
		local d = M.Data(key)
		here.track.pending = nil
		M.Feed(here.track, d, RoomName(), GetTime(), 0)
		if W then W.Where(key, here.track, false) end
	elseif W then
		W.Where(nil, nil, true)
	end
end
DM.UpdateHere = UpdateHere

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		if ns.DungeonMapWindow then ns.DungeonMapWindow.SetCombat(true) end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if ns.DungeonMapWindow then ns.DungeonMapWindow.SetCombat(false) end
		if wantBind ~= bound then Bind(wantBind) end
		-- (turned off in a fight: the bindings went now, and with them the last event)
		if not enabled then events:UnregisterAllEvents() end
	elseif event == "UPDATE_BINDINGS" then
		if not InCombatLockdown() and wantBind then Bind(true) end
	elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
		UpdateHere()
	else
		Feed()
	end
end))

-- Kills and quests: drawn again in place while the window shows (no event of its own: the runs' and the guide's listeners).
local listening = false
local function Listen()
	if listening then return end
	listening = true
	if ns.DungeonRuns and ns.DungeonRuns.OnChange then
		ns.DungeonRuns.OnChange(function(what) if enabled and (what == "run" or what == "kill") and ns.DungeonMapWindow then ns.DungeonMapWindow.Refresh() end end)
	end
	if ns.DungeonWindowRun and ns.DungeonWindowRun.OnChange then
		ns.DungeonWindowRun.OnChange(function() if enabled and ns.DungeonMapWindow then ns.DungeonMapWindow.Refresh() end end)
	end
	if ns.DungeonGuide and ns.DungeonGuide.OnChange then
		ns.DungeonGuide.OnChange(Guard(function() if enabled and ns.DungeonMapWindow then ns.DungeonMapWindow.Refresh() end end))
	end
end

local function Refresh(settings)
	db = settings
	local W = ns.DungeonMapWindow
	if W then W.SetDB(settings) end
	enabled = settings.enabled ~= false
	events:UnregisterAllEvents()
	-- (the combat flag from the game itself: turned off in a fight, no regen event comes to clear it)
	if W then W.SetCombat(InCombatLockdown() and true or false) end
	if enabled then
		Listen()
		for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UPDATE_BINDINGS" }) do
			events:RegisterEvent(event)
		end
		UpdateHere()
	else
		here.key, here.track = nil, nil
		hold = hold + 1
		Bind(false)
		if not (wantBind or bound) then events:UnregisterAllEvents() end
		if W and W.Shown() and not W.Previewing() then W.Close() end
	end
end
DM.Refresh = Refresh

function DM.Here() return here.key, here.track end
function DM.ResetForTest() here.key, here.track, bound, wantBind, hold = nil, nil, false, false, 0 end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Dungeon map window",
	defaults = { enabled = true, mKey = true },
	neutral = { enabled = false },
	qolDefaults = { enabled = true },
	Active = function(settings) return settings.enabled ~= false end,
	-- (lazy: nothing at an Off login; the events go on and off with the switch in Refresh)
	Start = function() end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Map window", rows = { { "mKey" } }, options = {
			{ key = "mKey", label = "M opens it in dungeons and raids", type = "check",
				tip = "Inside a dungeon or raid, the world map key opens this map instead. The map's own button opens the world map." },
		} },
	},
}

-- Test mode (the options panel's): the window with the mock-up's Blackrock Depths run.
ns.modules[MODULE_ID].test = {
	Start = function() ns.DungeonMapWindow.Preview("brd") end,
	Stop = function() ns.DungeonMapWindow.Preview(nil) end,
	Shown = function() return ns.DungeonMapWindow.Previewing() end,
}

-- /spookie dungeonmap [brd | hover | card | floor | last | fit | combat | wc | gnomer | stairs | alcaz | outside | off]:
-- the mock-up's states with its made-up run, to look at (docs/tools/uisim scenario "dungeonmap"). Never stored.
-- /spookie dungeonmap <key> opens that dungeon's map (any instance with a map).
ns.Slash.Register("dungeonmap", function(rest)
	local word = (rest or ""):lower():match("^(%w+)") or "brd"
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if not (settings and settings.enabled ~= false) then
		ns.Print("The dungeon map window is off (Dungeons page, Map window).")
		return
	end
	local W = ns.DungeonMapWindow
	if W.STATES[word] then W.Preview(word) return end
	if word == "off" then W.Preview(nil) return end
	if M.Data(word) then W.Preview(nil) W.Open(word) return end
	ns.Print("Unknown dungeon or state: " .. word)
end, nil, "[state | dungeon key | off]")
