-- Docked tracker blocks (0.78.0, the user 2026-10-07: "..."). Our blocks beside Blizzard's objective tracker - Library Books, then
-- the dungeon quest tracker - stand, by default, directly under the last visible line of ObjectiveTrackerFrame, in a
-- fixed order, Blizzard's module spacing (10) apart, at the quest lines' left edge and width. A block dragged away is
-- "free" (its owner keeps the point); "Dock under quests" (the move dialog) or Place on its page brings it back.
--
-- Read only on Blizzard's side (rulebook "Map, quests, minimap": ObjectiveTrackerFrame:Update taints):
--   * never a Blizzard tracker field written, never its Update / layout / collapse called, nothing re-parented;
--   * read: its modules list, each module's IsVisible and rectangle, the container's isCollapsed, its own rectangle;
--   * listened to: HookScript OnShow / OnHide / OnSizeChanged on the container, its NineSlice background (it spans the
--     top to the last module's bottom, so every content change resizes it) and every module; the header's minimize
--     button (a collapse) and the Edit Mode Selection's drag (the move), EditMode.Enter / Exit and a layout switch.
--     No hooksecurefunc on its Update (rulebook "hooksecurefunc on a Blizzard manager frame broke its own event
--     handler (build 70291)").
-- Our blocks are placed by screen position (TOPLEFT to UIParent's BOTTOMLEFT), never anchored to Blizzard's frames:
-- no anchor family with a frame the game may protect, and a place that may change in combat (our frames are plain).
--
-- Blizzard's state -> ours:
--   content   the tracker shows lines: docked blocks under its lowest visible module (module bottom - 10).
--   collapsed its header's minimize button folded it: docked blocks hide (they are part of the list it folded); they
--             come back with it.
--   empty     the tracker is hidden (nothing tracked - the container hides itself -, or hidden by the game or another
--             addon): docked blocks take its place, their top at its top, as the first module would stand. They do not
--             vanish with it: the user's books and dungeon quests are not in Blizzard's list.
--   missing   no ObjectiveTrackerFrame or no rectangle yet: each owner's own fallback place (its old default).
local _, ns = ...

local Dock = {}
ns.TrackerDock = Dock

local Guard = ns.Guard("tracker dock")
local issecret = issecretvalue or function() return false end

local SPACING = 10 -- ObjectiveTrackerContainerTemplate's moduleSpacing
Dock.SPACING = SPACING

-- One-time migration mark (0.78.0: every tracker docked once): a record, never part of a profile or a Reset.
ns.RECORDS.dockOnce = true

local entries = {} -- key -> { key, order, frame(), docked(), refresh(state), width(w) }
local sorted = {}
local hooked = setmetatable({}, { __mode = "k" }) -- Blizzard frames we listen to (kept here, never on them)
local ours = setmetatable({}, { __mode = "k" })   -- our frames we listen to
local pending = false
local events = CreateFrame("Frame") -- its events only while a docked block shows (Arm)
local lastState = nil
local lastAnchor = nil -- { x, y, w } in screen units: the last good place (the tracker's rectangle can be unknown)

local function Num(value)
	if type(value) ~= "number" or issecret(value) or value ~= value or value == math.huge or value == -math.huge then return nil end
	return value
end

local function Method(frame, name)
	local fn = type(frame) == "table" and frame[name]
	return type(fn) == "function" and fn or nil
end

local function Ask(frame, name)
	local fn = Method(frame, name)
	if not fn then return nil end
	local ok, value = pcall(fn, frame)
	if not ok or issecret(value) then return nil end
	return value
end

-- A frame's edge in screen units (its effective scale applied); nil when it has no rectangle.
local function Edge(frame, getter)
	local value, scale = Num(Ask(frame, getter)), Num(Ask(frame, "GetEffectiveScale"))
	if value and scale and scale > 0 then return value * scale end
	return nil
end

local function Game()
	local game = rawget(_G, "ObjectiveTrackerFrame")
	if Method(game, "IsShown") and Method(game, "GetLeft") and Method(game, "HookScript") then return game end
	return nil
end
Dock.Game = Game

--------------------------------------------------------------------------------
-- Reading Blizzard's tracker
--------------------------------------------------------------------------------

-- The tracker's modules (its own list, read only).
local function Modules(game)
	local list = rawget(game, "modules")
	if type(list) ~= "table" then return {} end
	return list
end

-- The state, and for "content" / "empty" the docked stack's top left and width in screen units.
function Dock.Anchor()
	local game = Game()
	if not game then return "missing" end
	-- The quest lines' width (the container's, 260 at scale 1); anything far off it is not a width to take.
	local width = Edge(game, "GetWidth")
	local gameScale = Num(Ask(game, "GetEffectiveScale")) or 1
	if width and (width < 200 * gameScale or width > 400 * gameScale) then width = nil end
	if Ask(game, "IsVisible") ~= true then
		local x, y = Edge(game, "GetLeft"), Edge(game, "GetTop")
		if x and y then return "empty", x, y, width end
		if lastAnchor then return "empty", lastAnchor.x, lastAnchor.y, lastAnchor.w end
		return "missing"
	end
	if rawget(game, "isCollapsed") == true then return "collapsed" end
	local bottom, left
	for _, module in ipairs(Modules(game)) do
		if Ask(module, "IsVisible") == true then
			local b = Edge(module, "GetBottom")
			if b and (not bottom or b < bottom) then bottom, left = b, Edge(module, "GetLeft") end
		end
	end
	local scale = gameScale
	if bottom then return "content", left or Edge(game, "GetLeft"), bottom - SPACING * scale, width end
	-- Shown with no module (Edit Mode's empty box): under its header.
	local header = rawget(game, "Header")
	local hb = header and Edge(header, "GetBottom")
	local x = Edge(game, "GetLeft")
	if hb and x then return "content", x, hb - SPACING * scale, width end
	local y = Edge(game, "GetTop")
	if x and y then return "empty", x, y, width end
	return "missing"
end

--------------------------------------------------------------------------------
-- Our blocks
--------------------------------------------------------------------------------

-- def: order (Library Books 1, Dungeon runs 2), frame() -> our frame or nil, docked() -> bool, refresh(state) (the
-- owner redraws: a collapsed tracker hides its docked block), width(w) optional (the block takes the quest lines' width,
-- in its own units; nil = back to its own width).
function Dock.Register(key, def)
	def.key = key
	entries[key] = def
	sorted = {}
	for _, entry in pairs(entries) do sorted[#sorted + 1] = entry end
	table.sort(sorted, function(a, b) return (a.order or 99) < (b.order or 99) end)
	if Dock.Arm then Dock.Arm() end -- a block already up listens at once (Arm, below)
end
Dock.Entries = function() return entries end

local function Frame(entry)
	local ok, frame = pcall(entry.frame)
	if ok and type(frame) == "table" and Method(frame, "SetPoint") then return frame end
	return nil
end

local function Docked(entry)
	local ok, on = pcall(entry.docked)
	return ok and on == true
end

-- A docked block hides while the tracker is collapsed.
function Dock.Hidden(key)
	local entry = entries[key]
	if entry and not Docked(entry) then return false end
	return (Dock.Anchor()) == "collapsed"
end

local Request -- below

local function Listen(frame, table_)
	if not frame or table_[frame] or not Method(frame, "HookScript") then return end
	table_[frame] = true
	for _, script in ipairs({ "OnShow", "OnHide", "OnSizeChanged" }) do
		pcall(frame.HookScript, frame, script, function() Request() end)
	end
end

-- Blizzard's side: the container (its collapse button and Edit Mode drag too), its background, every module (new ones
-- join at login).
local function HookGame()
	local game = Game()
	if not game then return end
	if not hooked[game] then
		Listen(game, hooked)
		-- Rulebook "hooksecurefunc on a Blizzard manager frame broke its own event handler (build 70291)": no hook on
		-- its Update. What that hook caught, from scripts instead: a collapse (the header's minimize button: OnClick ->
		-- ToggleCollapsed -> Update; the modules' OnHide / OnShow follow too) and the Edit Mode move (its Selection
		-- drag: followed every frame while it lasts, like the per-frame Update it set off; Edit Mode enter / exit and
		-- a layout switch below). Content changes were already the NineSlice's and the modules' sizes.
		local header = rawget(game, "Header")
		local button = type(header) == "table" and rawget(header, "MinimizeButton")
		if Method(button, "HookScript") then pcall(button.HookScript, button, "OnClick", function() Request() end) end
		local selection = rawget(game, "Selection")
		if Method(selection, "HookScript") then
			pcall(selection.HookScript, selection, "OnDragStart", function() Dock.follower:Show() end)
			for _, script in ipairs({ "OnDragStop", "OnMouseUp", "OnHide" }) do
				pcall(selection.HookScript, selection, script, function() Dock.follower:Hide() Request() end)
			end
		end
	end
	local nine = rawget(game, "NineSlice")
	if type(nine) == "table" then Listen(nine, hooked) end
	for _, module in ipairs(Modules(game)) do
		if type(module) == "table" then Listen(module, hooked) end
	end
end

-- Places every docked, shown block from the top down; returns the state. Our frames' own scale is applied (offsets
-- are in the frame's units).
-- Nothing docked: nothing to place and no state anyone asks (audit 2026-10-08 M15: 30-60 pcalls per tracker update).
local function AnyDocked()
	for _, entry in ipairs(sorted) do
		if Docked(entry) then return true end
	end
	return false
end

-- The events (a loading screen, the UI scale, the tracked quests, Edit Mode layouts) only while a docked block shows
-- (plan 2026-10-12 Task 26): with none, nothing listens. Asked at every layout; a block shown or hidden asks for one
-- (its OnShow / OnHide: Listen), so does every owner's Place.
local EVENTS = { "PLAYER_ENTERING_WORLD", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "QUEST_WATCH_LIST_CHANGED", "EDIT_MODE_LAYOUTS_UPDATED" }
local function Arm()
	local on = false
	for _, entry in ipairs(sorted) do
		local frame = Docked(entry) and Frame(entry)
		if frame then Listen(frame, ours) end -- its show and hide ask again
		if frame and Ask(frame, "IsShown") == true then on = true end
	end
	if on == (events.armed == true) then return end
	events.armed = on
	events:UnregisterAllEvents()
	if not on then return end
	for _, event in ipairs(EVENTS) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
end
Dock.Arm = Arm

function Dock.Layout()
	pending = false
	Arm()
	if not AnyDocked() then return lastState end
	HookGame()
	local state, x, y, width = Dock.Anchor()
	if x and y then
		lastAnchor = lastAnchor or {}
		lastAnchor.x, lastAnchor.y, lastAnchor.w = x, y, width
	end
	if state ~= lastState then
		local was = lastState
		lastState = state
		if was ~= nil then
			for _, entry in ipairs(sorted) do
				if entry.refresh and Docked(entry) then pcall(entry.refresh, state) end
			end
		end
	end
	if not (x and y) then return state end
	for _, entry in ipairs(sorted) do
		local frame = Frame(entry)
		if frame then Listen(frame, ours) end
		local until_ = Num(rawget(frame or {}, "arriveUntil"))
		local busy = rawget(frame or {}, "dragging") or (until_ and until_ > (Num(GetTime and GetTime()) or 0))
		if frame and Docked(entry) and Ask(frame, "IsShown") == true and busy then
			-- Under the pointer's drag or mid-arrival (its own motion places it): kept, its room still taken.
			local s = Num(Ask(frame, "GetEffectiveScale")) or 1
			y = y - (Num(Ask(frame, "GetHeight")) or 0) * s - SPACING * s
		elseif frame and Docked(entry) and Ask(frame, "IsShown") == true then
			local scale = Num(Ask(frame, "GetEffectiveScale")) or 1
			if scale <= 0 then scale = 1 end
			if entry.width then pcall(entry.width, width and width / scale or nil) end
			-- Already there: no re-anchor.
			local fx, fy = x / scale, y / scale
			local okPoint, point, relative, relativePoint, px, py = pcall(frame.GetPoint, frame, 1)
			if not (okPoint and point == "TOPLEFT" and relative == UIParent and relativePoint == "BOTTOMLEFT" and px == fx and py == fy
				and Ask(frame, "GetNumPoints") == 1) then
				frame:ClearAllPoints()
				frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", fx, fy)
			end
			local h = Num(Ask(frame, "GetHeight")) or 0
			y = y - h * scale - SPACING * scale
		end
	end
	return state
end

-- Where one block stands now (its owner's Place): true when placed docked, false when the owner places it itself.
function Dock.Place(key)
	local entry = entries[key]
	if not entry or not Docked(entry) then
		if entry and entry.width then pcall(entry.width, nil) end
		return false
	end
	local state = Dock.Layout()
	if state == "missing" then
		if entry.width then pcall(entry.width, nil) end
		return false
	end
	-- A block not shown yet (its owner places it before Show): put under the shown ones above it.
	local frame = Frame(entry)
	if frame and Ask(frame, "IsShown") ~= true then
		local _, x, y, width = Dock.Anchor()
		if not (x and y) and lastAnchor then x, y, width = lastAnchor.x, lastAnchor.y, lastAnchor.w end
		if not (x and y) then return false end
		for _, other in ipairs(sorted) do
			if other == entry then break end
			local f = Frame(other)
			if f and Docked(other) and Ask(f, "IsShown") == true then
				local s = Num(Ask(f, "GetEffectiveScale")) or 1
				y = y - (Num(Ask(f, "GetHeight")) or 0) * s - SPACING * s
			end
		end
		local scale = Num(Ask(frame, "GetEffectiveScale")) or 1
		if scale <= 0 then scale = 1 end
		if entry.width then pcall(entry.width, width and width / scale or nil) end
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
	end
	return true
end

-- Coalesced: one layout on the next frame after any number of signals.
function Request()
	if pending then return end
	pending = true
	if C_Timer and C_Timer.After then
		C_Timer.After(0, Guard(Dock.Layout))
	else
		Guard(Dock.Layout)()
	end
end
Dock.Request = Request

events:SetScript("OnEvent", Guard(function() Request() end))
-- Edit Mode enter (expands a collapsed tracker) and exit (its anchors applied): the Update hook's other callers.
if EventRegistry and EventRegistry.RegisterCallback then
	for _, name in ipairs({ "EditMode.Enter", "EditMode.Exit" }) do
		EventRegistry:RegisterCallback(name, function() Request() end, Dock)
	end
end

-- While the tracker is dragged in Edit Mode: a layout every frame (its position changes no size; HookGame shows it).
Dock.follower = CreateFrame("Frame")
Dock.follower:Hide()
Dock.follower:SetScript("OnUpdate", function() Request() end)

-- docs/harness/trackerdock.lua
function Dock.ResetForTest()
	lastState, lastAnchor, pending = nil, nil, false
	for k in pairs(hooked) do hooked[k] = nil end
end
