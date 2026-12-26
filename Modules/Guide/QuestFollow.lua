-- Map and arrow > Follow the tracked quest (0.78.0; the user 2026-10-07: "..."). Blizzard's own click on a quest in its objective tracker or on the map super-tracks it; our arrow
-- (ns.Nav) then points at that quest's next place. Nothing of Blizzard's click code is hooked and nothing of the super
-- track is ever set by us (C_SuperTrack.SetSuperTrackedQuestID taints the map's pins - rulebook "Map, quests,
-- minimap", EllesmereUI removed its setter): we only listen (SUPER_TRACKING_CHANGED) and read
-- (C_SuperTrack.GetSuperTrackedQuestID, in the live dump's namespaces).
--
-- The quest's next place, first that answers:
--   1. C_QuestLog.GetNextWaypoint(questID) -> mapID, x, y (the engine's own next step; text: GetNextWaypointText);
--   2. its POI: C_QuestLog.GetQuestsOnMap(mapID) on the map you are on and the maps above it (the quest's blob centre
--      while under way, the hand-in once complete - the client's own choice);
--   3. our data's hand-in NPC (ns.Data.Quests[questID].finish: Data/Dungeons.lua, Data/ClassQuests.lua).
-- Title: the quest's name; note: the waypoint text, "Objective", or "Turn in at <NPC>".
--
-- Whose arrow it is - the newest choice wins:
--   * a super-track (the player's click) points the arrow at the quest, also over a detour or a guided book;
--   * so does the player's Track (the quest details' Track button, the quest log's check box and menus, the world
--     map's quest menu: all call QuestMapQuestOptions_TrackQuest, which only adds a quest watch and never super-tracks,
--     QuestMapFrame.lua:1436). A friend's screenshot 2026-11-15: Track on Elixir of Agony, the arrow stayed on the older
--     super-tracked Heicular's Revenge. Followed through a post-hook (hooksecurefunc: Blizzard's call runs first and is
--     never touched); until the super-track really changes, it stays on the tracked quest. Untrack of it stops it;
--   * then a book picked, a pin, a detour: theirs - progress (QUEST_LOG_UPDATE) moves the arrow only while it is
--     still on this quest; a detour started from it comes back to it (Nav's detour keeps the target before it), and
--     the next progress moves it on;
--   * the quest complete: the arrow goes to the hand-in, when it is on the quest or has stopped (arrived);
--   * turned in, abandoned or no longer super-tracked: the arrow stops - only if it is still on this quest.
-- The first seconds after a loading screen only note the tracked quest (the game restores it; a login is no click).
-- A quest just accepted (QUEST_ACCEPTED within 0.5 s of the super-track, either order) is Blizzard's automatic
-- super-track: followed, but it points the arrow only when the arrow is empty.
-- A quest's kill and item objectives (QF.KillTargets) feed the target button in its zone: Rares.WatchQuest is told
-- when the followed quest changes and after each progress (Modules/Guide/Rares.lua, "The target button for quest
-- targets"; the list itself: Modules/Guide/QuestTargets.lua).
local _, ns = ...

local QF = {}
ns.QuestFollow = QF

local Guard = ns.Guard("follow quest")
local issecret = issecretvalue or function() return false end

local GRACE = 3       -- seconds after PLAYER_ENTERING_WORLD in which a super-track change is not a click
local AUTO = 0.5      -- a super-track of a quest accepted this close (either order) is Blizzard's automatic one
local THROTTLE = 0.5  -- QUEST_LOG_UPDATE comes in bursts

local db
local followed      -- the super-tracked quest we follow (nil: none)
local wasComplete   -- followed's completion when last read
local graceUntil = 0
local pending = false
local byTrack       -- followed came from the player's Track click: the super-track at that moment (0: none), kept
                    -- until the super-track really changes
local hooked        -- QuestMapQuestOptions_TrackQuest post-hooked (once, the first time the option is on)
local accepted -- { id, at }: the last QUEST_ACCEPTED (Blizzard_QuestSuperTracking's CheckAutoSuperTrackQuest
               -- super-tracks a newly accepted quest when nothing is super-tracked: not the player's click)

local Plain, Call = ns.Plain, ns.Call

local function Now() return tonumber(GetTime and GetTime()) or 0 end

local function On() return db ~= nil and db.arrow and db.followQuest and true or false end
QF.On = On -- (LogQuests.lua: after a click on Blizzard's quest pin the arrow is ours to point only while this is off)

-- The super-tracked quest, or nil.
function QF.SuperTracked()
	local id = Plain(Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
	return id and id > 0 and id or nil
end

local function Complete(questID)
	return Plain(Call(C_QuestLog.IsComplete, questID), "boolean") == true
end

local function Title(questID)
	local title = Plain(Call(C_QuestLog.GetTitleForQuestID, questID), "string")
	if title and title ~= "" then return title end
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questID]
	return quest and quest.title or ("Quest " .. questID)
end

local function Coord(v) v = Plain(v, "number") return v and v >= 0 and v <= 1 and v or nil end

-- The quest's POI on mapID: x, y, or nil.
local function OnMap(questID, mapID)
	local list = Call(C_QuestLog.GetQuestsOnMap, mapID)
	if type(list) ~= "table" or issecret(list) then return nil end
	for _, info in ipairs(list) do
		if type(info) == "table" and Plain(info.questID, "number") == questID then
			local x, y = Coord(info.x), Coord(info.y)
			if x and y then return x, y end
		end
	end
	return nil
end

-- The hand-in NPC from our data (Modules/Guide/Rares.lua's target button near it), or nil.
local function Npc(questID, title)
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questID]
	local who = quest and quest.finish
	if who and who.kind == "npc" and not who.drop and type(who.name) == "string" and who.name ~= "" then
		return { name = who.name, id = who.id, role = title }
	end
	-- Any other quest: its hand-in from Data/QuestTargets.lua (Modules/Guide/QuestTargets.lua)
	local QT = ns.QuestTargets
	local data = QT and QT.Data(questID)
	local id = data and data.enders[1]
	local name = id and QT.NpcName(id)
	if name then return { name = name, id = id, role = title } end
	return nil
end

-- The quest's next place for the arrow, or nil when nothing answers. A complete quest's place carries its hand-in NPC
-- (place.npc) for the target button.
function QF.PlaceFor(questID)
	if type(questID) ~= "number" then return nil end
	local title, complete = Title(questID), Complete(questID)
	-- 1. The engine's next waypoint.
	local mapID, x, y = Call(C_QuestLog.GetNextWaypoint, questID)
	mapID, x, y = Plain(mapID, "number"), Coord(x), Coord(y)
	if mapID and x and y then
		local text = Plain(Call(C_QuestLog.GetNextWaypointText, questID), "string")
		return { mapID = mapID, x = x, y = y, title = title, note = (text and text ~= "") and text or (complete and "Turn in" or "Objective"), questFollow = questID,
			npc = complete and Npc(questID, title) or nil }
	end
	-- 2. Its POI on the map you are on, then the maps above it.
	local map = Plain(Call(C_Map.GetBestMapForUnit, "player"), "number")
	for _ = 1, 4 do
		if not map or map <= 0 then break end
		local px, py = OnMap(questID, map)
		if px then return { mapID = map, x = px, y = py, title = title, note = complete and "Turn in" or "Objective", questFollow = questID, npc = complete and Npc(questID, title) or nil } end
		local info = Call(C_Map.GetMapInfo, map)
		map = type(info) == "table" and Plain(info.parentMapID, "number") or nil
	end
	-- 3. Our data's hand-in NPC.
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questID]
	local who = quest and quest.finish
	if who and who.c and who.x and who.y and not who.inside then
		return { c = who.c, wx = who.x, wy = who.y, wz = who.z, title = title, note = "Turn in at " .. (who.name or "the quest giver"), questFollow = questID,
			npc = Npc(questID, title) }
	end
	return nil
end

-- A quest's kill targets, for the target button (Modules/Guide/Rares.lua, the user 2026-11-19: "..."): its unfinished "monster" objectives by the name in their
-- text, and for its unfinished "item" objectives the NPCs that drop the item - our dungeon data's (Data/Dungeons.lua
-- targets: kind "npc" with item), Data/QuestTargets.lua's (every classic quest) - plus, for any unfinished objective,
-- the mobs learned in the game to serve it (Modules/Guide/QuestTargets.lua: a unit's tooltip names the quest and the
-- objective; Forever's own quests are in no data). The client's text is QUEST_MONSTERS_KILLED, "%2$d/%3$d %1$s slain"
-- on enUS (references/live constants; a live recording, reports-inbox/world, reads "0/6 Highborne Apparition slain"),
-- an item's QUEST_ITEMS_NEEDED "%2$d/%3$d %1$s".
-- A name the client has not loaded yet comes as blanks ("0/2   slain"): left out until a later QUEST_LOG_UPDATE.
-- Returns { { name, have, need, id, display, item }, ... } in the log's order, each name once (empty: none left), or
-- nil when the client says nothing (no list, a secret) - the caller keeps what it had then.
local function TextPattern(format, fallback)
	if type(format) ~= "string" or format == "" then format = fallback end
	local p = format:gsub("%%%d%$d", "\001"):gsub("%%d", "\001"):gsub("%%%d%$s", "\002"):gsub("%%s", "\002")
	p = p:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
	p = p:gsub("\001", "%%d+"):gsub("\002", "(.-)")
	return "^%s*" .. p .. "%s*$"
end
local killedPattern, itemsPattern

local function Trim(s) return s and s:match("^%s*(.-)%s*$") or nil end

-- Our data's NPC for a quest: by name (a kill), or the one that gives item.
local function DataNpc(quest, name, item)
	for _, t in ipairs(quest and quest.targets or {}) do
		if t.kind == "npc" and type(t.name) == "string" and ((item and t.item == item) or (not item and not t.item and t.name == name)) then return t end
	end
	return nil
end

function QF.KillTargets(questID)
	if type(questID) ~= "number" then return nil end
	local list = Call(C_QuestLog.GetQuestObjectives, questID)
	if type(list) ~= "table" or issecret(list) then return nil end
	killedPattern = killedPattern or TextPattern(rawget(_G, "QUEST_MONSTERS_KILLED"), "%2$d/%3$d %1$s slain")
	itemsPattern = itemsPattern or TextPattern(rawget(_G, "QUEST_ITEMS_NEEDED"), "%2$d/%3$d %1$s")
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questID]
	-- Data/QuestTargets.lua's droppers and the mobs learned from their tooltips (Modules/Guide/QuestTargets.lua)
	local QT = ns.QuestTargets
	local drops = QT and QT.Data(questID)
	local learned = QT and QT.Learned(questID)
	local learnedNames = {}
	for name, mob in pairs(learned or {}) do
		if type(mob) == "table" and type(mob.k) == "string" then learnedNames[#learnedNames + 1] = name end
	end
	table.sort(learnedNames)
	local out, seen = {}, {}
	local function Add(t)
		if seen[t.name] then return end
		seen[t.name] = true
		out[#out + 1] = t
	end
	for _, o in ipairs(list) do
		local kind = type(o) == "table" and Plain(o.type, "string")
		local text = kind and Plain(o.text, "string")
		local have, need = kind and Plain(o.numFulfilled, "number"), kind and Plain(o.numRequired, "number")
		local finished = kind and Plain(o.finished, "boolean")
		if finished == nil and have and need then finished = have >= need end
		-- Something unreadable (a secret, a missing field): the whole answer is unknown, never "done".
		if not kind or finished == nil or (finished == false and not text) then return nil end
		if finished == false then
			local key, item
			if kind == "monster" then
				-- (the older "Name slain: 0/6" shape too)
				local name = Trim(text:match(killedPattern) or text:match("^%s*(.-)%s+slain:%s*%d+%s*/%s*%d+%s*$"))
				if name and name ~= "" then
					local npc = DataNpc(quest, name)
					Add({ name = name, have = have, need = need, id = npc and tonumber(npc.id), display = npc and tonumber(npc.display) })
					key = name
				end
			elseif kind == "item" then
				item = Trim(text:match(itemsPattern))
				if item == "" then item = nil end
				key = item
				local npc = item and quest and DataNpc(quest, nil, item)
				if npc then
					Add({ name = npc.name, have = have, need = need, id = tonumber(npc.id), display = tonumber(npc.display), item = item })
				end
				for _, id in ipairs(item and drops and drops.items[item] or {}) do
					local name = QT.NpcName(id)
					if name then Add({ name = name, have = have, need = need, id = id, item = item }) end
				end
				-- the NPCs seen dropping it in Forever (Data/MobSpawns.lua drops: Forever's own quest items)
				for _, name in ipairs(item and QT and QT.RecordedDroppers and QT.RecordedDroppers(item) or {}) do
					Add({ name = name, have = have, need = need, item = item })
				end
			end
			key = key or (QT and QT.Key(text))
			for _, name in ipairs(key and learnedNames or {}) do
				local mob = learned[name]
				if mob.k == key then Add({ name = name, have = have, need = need, id = tonumber(mob.id), item = item }) end
			end
		end
	end
	return out
end

-- Rares.lua's target button is told when the followed quest changes, and on its progress (refresh).
local told = false
local function Tell(refresh)
	if followed == told and not refresh then return end
	told = followed
	local R = ns.Rares
	if R and R.WatchQuest then R.WatchQuest(followed, refresh) end
end

local function Ours()
	local target = ns.Nav and ns.Nav.GetTarget()
	return target ~= nil and followed ~= nil and target.questFollow == followed
end

local function SameTarget(a, b)
	if not (a and b) then return false end
	local function Near(p, q, slack) return p == q or (type(p) == "number" and type(q) == "number" and math.abs(p - q) <= slack) end
	return a.questFollow == b.questFollow and a.note == b.note and a.mapID == b.mapID and a.c == b.c
		and Near(a.x, b.x, 0.002) and Near(a.y, b.y, 0.002) and Near(a.wx, b.wx, 1) and Near(a.wy, b.wy, 1)
end

-- The arrow to the followed quest's place (force: a click - it takes the arrow from anything).
-- questID: follow this one from now on (the self-test).
local function Point(force, questID)
	if questID then
		followed, wasComplete = questID, Complete(questID)
		Tell()
	end
	if not (followed and ns.Nav) then return end
	-- The arrow someone else took: nothing to work out (plan 2026-10-12 Task 26, audit I5: the map work ran first).
	if not force and not Ours() then return end
	local place = QF.PlaceFor(followed)
	if not place then return end
	if not force and SameTarget(ns.Nav.GetTarget(), place) then return end
	ns.Nav.SetTarget(place)
end
QF.Point = Point

-- 0.99.610: the quest Guide me's plan is on now (Modules/Guide/Dungeons.lua FollowPlan; its step's quests) is the
-- plan's to point at. That quest getting ready, being accepted or being super-tracked while the arrow is empty pointed
-- the arrow at it from here, which ended the plan with "you chose another target" though nothing else was chosen. Now
-- the plan keeps it: its own next step takes the arrow. show: a super-track of it brings the plan's arrow back when
-- it had stopped. Every other quest is followed as before.
function QF.PlanHolds(questID, why, show)
	local G, P = ns.DungeonGuide, ns.DungeonPickup
	local step = G and G.PlanFollowed and G.PlanFollowed() and P and P.Now and P.Now() or nil
	if not step then return false end
	for _, mark in ipairs(step.marks or {}) do
		if G.QuestID(mark.key) == questID then
			if G.Trace then G.Trace(("arrow left to the plan: quest %s %s"):format(tostring(questID), tostring(why))) end
			if show and ns.Nav.GetTarget() == nil and G.PlanShow then G.PlanShow() end
			return true
		end
	end
	return false
end

local function StopIfOurs()
	if Ours() then ns.Nav.Clear() end
end

local function OnSuperTrack()
	local id = QF.SuperTracked()
	if byTrack then
		-- The arrow is on the quest the player tracked: the same super-track as at that click (the event fires for other
		-- reasons too), or none at all, leaves it there; a new super-track is a newer choice and takes over below.
		-- A super-track that was there at the Track click and is now cleared is the player stopping it (to focus that
		-- quest again in one more click, review 2026-11-15): the arrow stays on the tracked quest, but the next focus of
		-- any quest is a new choice again.
		if (id or 0) == byTrack then return end
		if id == nil then
			if byTrack == 0 then return end
			byTrack = 0
			return
		end
		byTrack = nil
	end
	if Now() < graceUntil then
		followed, wasComplete = id, id and Complete(id) or nil
		return
	end
	if id and accepted and accepted.id == id and math.abs(Now() - accepted.at) <= AUTO then
		-- Automatic (a quest just accepted): followed, but the arrow only when it is empty - never taken.
		followed, wasComplete = id, Complete(id)
		if ns.Nav.GetTarget() == nil and not QF.PlanHolds(id, "accepted") then Point(true) end
		return
	end
	if id then
		if id == followed and not Ours() and ns.Nav.GetTarget() ~= nil then
			-- The same quest again without a click of ours to read (the event fires for other reasons too): the
			-- arrow someone else took stays theirs.
			return
		end
		followed, wasComplete = id, Complete(id)
		if QF.PlanHolds(id, "super-tracked", true) then return end
		Point(true)
	else
		StopIfOurs()
		followed, wasComplete = nil, nil
	end
end

local function OnProgress()
	pending = false
	if not followed then return end
	local complete = Complete(followed)
	if complete and not wasComplete then
		wasComplete = true
		-- Complete: to the hand-in - when the arrow is on the quest or has stopped (arrived at the objective).
		if Ours() or (ns.Nav.GetTarget() == nil and not QF.PlanHolds(followed, "ready")) then Point(true) end
		return
	end
	wasComplete = complete
	Point(false)
end

-- After Blizzard's Track / Untrack (QuestMapQuestOptions_TrackQuest(questID) has run): a quest now watched is the
-- player's newest choice; the followed quest no longer watched stops the arrow if it is still on it.
local function OnTrackClick(questID)
	if not On() then return end
	questID = Plain(questID, "number")
	if not questID or questID <= 0 then return end
	local watched = Call(C_QuestLog.GetQuestWatchType, questID) ~= nil
	if watched then
		followed, wasComplete = questID, Complete(questID)
		byTrack = QF.SuperTracked() or 0
		Point(true)
	elseif questID == followed then
		StopIfOurs()
		followed, wasComplete, byTrack = nil, nil, nil
	end
end

-- Guarded once, not per event (audit I5: a Guard closure per SUPER_TRACKING_CHANGED and quest log burst).
local GuardedSuperTrack = Guard(function() OnSuperTrack() Tell() end)
local GuardedProgress = Guard(function() OnProgress() Tell(true) end)
local GuardedTrack = Guard(function(questID) OnTrackClick(questID) Tell() end)

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, questID)
	if event == "PLAYER_ENTERING_WORLD" then
		graceUntil = Now() + GRACE
		followed = QF.SuperTracked()
		wasComplete = followed and Complete(followed) or nil
	elseif event == "SUPER_TRACKING_CHANGED" then
		-- On the next frame: QUEST_ACCEPTED may come right after the automatic super-track it caused.
		C_Timer.After(0, GuardedSuperTrack)
	elseif event == "QUEST_ACCEPTED" then
		-- QUEST_ACCEPTED's payload is the questID on this client (Blizzard_ObjectiveTracker.lua: local questID = ...).
		if Plain(questID, "number") then accepted = { id = questID, at = Now() } end
		if not pending then
			pending = true
			C_Timer.After(THROTTLE, GuardedProgress)
		end
	elseif event == "QUEST_TURNED_IN" or event == "QUEST_REMOVED" then
		if Plain(questID, "number") and questID == followed then
			StopIfOurs()
			followed, wasComplete, byTrack = nil, nil, nil
		end
	elseif not pending then
		pending = true
		C_Timer.After(THROTTLE, GuardedProgress)
	end
	Tell()
end))

local EVENTS = { "SUPER_TRACKING_CHANGED", "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_ENTERING_WORLD" }

-- From Map and arrow's Refresh (Modules/Guide/Navigation.lua).
function QF.Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	if On() then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		-- Off = free: hooked only once the option is on (a hook cannot be taken back; it returns at once while off).
		if not hooked and type(QuestMapQuestOptions_TrackQuest) == "function" then
			hooked = true
			hooksecurefunc("QuestMapQuestOptions_TrackQuest", function(questID) GuardedTrack(questID) end)
		end
	else
		StopIfOurs()
		followed, wasComplete, byTrack = nil, nil, nil
	end
	Tell(true)
end

-- docs/harness/questfollow.lua and the self-test.
function QF.Followed() return followed end
function QF.ResetForTest() followed, wasComplete, graceUntil, pending, accepted, byTrack = nil, nil, 0, false, nil, nil Tell() end
