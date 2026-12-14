-- Quest objectives on the world map (2026-11-20; the user: every quest in your log shows on the map where its work
-- is - kill, loot or use - an icon on each spawn place of its mobs and objects, Blizzard's own icons, a toggle on the
-- map; it arrives as new with the next update). A layer of NavigationMap.lua ("Show on the map": Quest objectives).
--
-- What: for each quest in your log that is not ready to turn in, its unfinished objectives -
--   kill  a mob the quest wants slain                 (QuestFollow.lua QF.KillTargets, no item)
--   loot  a mob that drops an item the quest wants    (QF.KillTargets with an item: Data/QuestTargets.lua's droppers,
--                                                      the world recorder's, the mobs learned from their tooltips)
--   use   an object: one that holds a quest item, or a quest object to click (Data/MobSpawns.lua objects/objectDrops)
-- each drawn at every spawn place of that mob or object in the zone the map shows (QT.SpawnsIn: Classic's spawns, the
-- places the recorder and this account saw; QT.ObjectSpawnsIn). One icon per name and place: two objectives on one mob
-- (slay it, and loot what it drops) share the icon and the tooltip lists both.
-- Icons: Blizzard's soft-target cursors (the same art the game shows over a unit or object you can attack, loot or
-- use): crosshair_attack, crosshair_lootall, crosshair_interact, each with Blizzard's cursor file as the fallback.
-- A click points the arrow at that very spot (0.99.381, the user's word of 2026-12-04; before, no click: "..." - still never an arrow there unasked).
-- The tooltip (0.99.384): QO.GroupLines below.
-- Only on a zone's own map (a continent would be a field of icons). While this layer is on, SpookieUI's own blue quest
-- area (LogQuests.lua) is not drawn; Blizzard's own area for the selected quest is Blizzard's (its only switch, the
-- questPOI setting, would hide every quest pin too), so it stays.
-- Off = free: no events until the layer is asked for (Nav.LayerShown), none after it goes.

local _, ns = ...

local Nav = ns.Nav
local Guard = ns.Guard("map quest objectives")
local Plain, Call = ns.Plain, ns.Call

local QO = {}
ns.QuestObjectives = QO

local KEY = "questObjectives"
local NONE = {}
local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

local ICON = {
	kill = { atlas = "crosshair_attack_32", file = "Interface\\CURSOR\\Attack", verb = "Kill" },
	loot = { atlas = "crosshair_lootall_32", file = "Interface\\CURSOR\\LootAll", verb = "Loot" },
	use = { atlas = "crosshair_interact_32", file = "Interface\\CURSOR\\Interact", verb = "Use" },
}
QO.ICON = ICON
-- (drawn at the map's own icon size: NavigationMap.lua ATLAS_SIZE holds only atlases whose visible box was measured)

local function TypeOf(mapID)
	local info = Call(C_Map.GetMapInfo, mapID)
	return type(info) == "table" and Plain(info.mapType, "number") or nil
end

local function Complete(id)
	local done = Call(C_QuestLog.ReadyForTurnIn, id)
	if done == nil then done = Call(C_QuestLog.IsComplete, id) end
	return Plain(done, "boolean") == true
end

-- The log's quests not ready to turn in: { { id, title } }.
local function LogQuests()
	local out = {}
	local n = Plain(Call(C_QuestLog.GetNumQuestLogEntries), "number") or 0
	for i = 1, math.min(n, 200) do
		local info = Call(C_QuestLog.GetInfo, i)
		if type(info) == "table" and not Plain(info.isHeader, "boolean") and not Plain(info.isHidden, "boolean") then
			local id = Plain(info.questID, "number")
			if id and id > 0 and not Complete(id) then out[#out + 1] = { id = id, title = Plain(info.title, "string") or ("Quest " .. id) } end
		end
	end
	return out
end

-- An objective's line: "Loot: item from source  2/10"; short (the map's stacks, where several sources of one objective
-- fold into one row) without the source. A source named as its item (an object: Redpath's Shield) is not said twice.
local function ObjLine(verb, what, source, count)
	local short = verb .. ": " .. what .. count
	if not source or source == what then return short, short end
	return verb .. ": " .. what .. " from " .. source .. count, short
end

-- Spawn points of one name closer than this (in map percent) are one icon (2026-11-20, report 211221: Weldon Barov's
-- two Classic points half a unit apart and a seen one beside them drew three icons that said the same).
local MERGE = 1

-- One quest's work in a zone: adds { name, kind, x, y, objLines } to `at` (keyed by name and place) and `list`.
-- objLines: { quest, title, text, short, obj } - obj names the objective itself ("item:Head of Weldon Barov"), so a
-- stack of icons for one objective lists it once (NavigationMap.lua Nav.SpotHidden).
local function AddQuest(q, zone, at, list)
	local QT, QF = ns.QuestTargets, ns.QuestFollow
	if not (QT and QF and QF.KillTargets) then return end
	local function Near(name, x, y)
		for _, e in ipairs(list) do
			if e.name == name and math.abs(e.x * 100 - x) < MERGE and math.abs(e.y * 100 - y) < MERGE then return e end
		end
		return nil
	end
	-- info: the line's parts for the tooltip - kind, what (the item, or the mob to slay), source (who drops or holds it),
	-- object (the source is an object: no level), have, need.
	local function Put(name, kind, points, line, short, obj, info)
		for _, p in ipairs(points or NONE) do
			local key = name .. "|" .. p.x .. "|" .. p.y
			local e = at[key] or Near(name, p.x, p.y)
			if not e then
				e = { name = name, kind = kind, x = p.x / 100, y = p.y / 100, objLines = {} }
				list[#list + 1] = e
			elseif kind == "kill" then
				e.kind = "kill" -- (slay it and loot it: the sword)
			end
			at[key] = e
			local dup = false
			for _, l in ipairs(e.objLines) do if l.quest == q.id and (l.text == line or l.obj == obj) then dup = true break end end
			if not dup then
				info = info or NONE
				e.objLines[#e.objLines + 1] = { quest = q.id, title = q.title, text = line, short = short, obj = obj,
					kind = info.kind, what = info.what, source = info.source, object = info.object, have = info.have, need = info.need }
			end
		end
	end
	-- Mobs: the kills and the droppers.
	for _, t in ipairs(QF.KillTargets(q.id) or NONE) do
		local count = (t.have and t.need) and ("  %d/%d"):format(t.have, t.need) or ""
		local kind = t.item and "loot" or "kill"
		local line, short
		if t.item then line, short = ObjLine(ICON.loot.verb, t.item, t.name, count)
		else line, short = ObjLine(ICON.kill.verb, t.name, nil, count) end
		Put(t.name, kind, QT.SpawnsIn(t.name, zone), line, short, t.item and ("item:" .. t.item) or ("kill:" .. t.name),
			{ kind = kind, what = t.item or t.name, source = t.item and t.name or nil, have = t.have, need = t.need })
	end
	-- Objects: an item objective's objects, a quest object to use.
	local objectives = Call(C_QuestLog.GetQuestObjectives, q.id)
	for _, o in ipairs(type(objectives) == "table" and objectives or NONE) do
		local kind = Plain(o.type, "string")
		local text = Plain(o.text, "string")
		local finished = Plain(o.finished, "boolean")
		if text and finished == false then
			local key = QT.Key(text)
			local have, need = Plain(o.numFulfilled, "number"), Plain(o.numRequired, "number")
			local count = (have and need) and ("  %d/%d"):format(have, need) or ""
			if kind == "item" and key then
				-- (the mobs again, per objective: KillTargets names each mob once, so a mob both slain and looted
				-- lost its loot line there)
				local data = QT.Data(q.id)
				local droppers = {}
				for _, id in ipairs(data and data.items[key] or NONE) do droppers[#droppers + 1] = QT.NpcName(id) end
				for _, name in ipairs(QT.RecordedDroppers(key)) do droppers[#droppers + 1] = name end
				for _, name in ipairs(droppers) do
					local line, short = ObjLine(ICON.loot.verb, key, name, count)
					Put(name, "loot", QT.SpawnsIn(name, zone), line, short, "item:" .. key, { kind = "loot", what = key, source = name, have = have, need = need })
				end
				for _, obj in ipairs(QT.ObjectDroppers(key)) do
					local line, short = ObjLine(ICON.loot.verb, key, obj, count)
					Put(obj, "use", QT.ObjectSpawnsIn(obj, zone), line, short, "item:" .. key, { kind = "loot", what = key, source = obj, object = true, have = have, need = need })
				end
			elseif kind == "object" and key then
				local line, short = ObjLine(ICON.use.verb, key, nil, count)
				Put(key, "use", QT.ObjectSpawnsIn(key, zone), line, short, "use:" .. key, { kind = "use", what = key, have = have, need = need })
			end
		end
	end
end

-- A mob's level (Data/MobLevels.lua: seen on Forever, else Classic's): min, max, elite; nil for a name without one.
local levels = {}
function QO.Level(name)
	if type(name) ~= "string" or name == "" then return nil end
	local known = levels[name]
	if known == nil then
		known = false
		local data = ns.Data.MobLevels
		local to
		if type(data) == "string" then _, to = data:find("\n" .. name .. "\t", 1, true) end
		if to then
			local min, max, elite = data:match("^(%d+)%-?(%d*)(%+?)", to + 1)
			if min then known = { tonumber(min), tonumber(max) or tonumber(min), elite == "+" } end
		end
		levels[name] = known
	end
	if known then return known[1], known[2], known[3] end
	return nil
end

-- The level as the tooltip writes it: "33-34" ("+" on an elite) in the game's own colour for a mob of that level
-- against yours (GetCreatureDifficultyColor: grey, green, yellow, orange, red; the mob's highest level decides). nil
-- without a level. The second answer is the bare text.
function QO.LevelText(name)
	local min, max, elite = QO.Level(name)
	if not min then return nil end
	local text = (min == max and tostring(min) or (min .. "-" .. max)) .. (elite and "+" or "")
	local r, g, b = 1, 0.82, 0
	local color = GetCreatureDifficultyColor and Call(GetCreatureDifficultyColor, max)
	if type(color) == "table" then
		r, g, b = Plain(color.r, "number") or r, Plain(color.g, "number") or g, Plain(color.b, "number") or b
	end
	return ("|cff%02x%02x%02x%s|r"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), text), text
end

-- A kind's icon as text, the marker's own (the sword, the bag, the cog), and a gap as wide for the rows under it.
-- (spaces, not an empty texture: a texture file the client lacks draws a green box, and no see-through one is proven
-- on Forever)
local SPACER = "      "
local markup = {}
function QO.IconMarkup(kind)
	local known = markup[kind]
	if known then return known end
	local icon = ICON[kind] or ICON.use
	if CreateAtlasMarkup and C_Texture and C_Texture.GetAtlasInfo and Call(C_Texture.GetAtlasInfo, icon.atlas) then
		known = CreateAtlasMarkup(icon.atlas, 14, 14) .. " "
	else
		known = ("|T%s:14:14|t "):format(icon.file)
	end
	markup[kind] = known
	return known
end
QO.SPACER = SPACER
QO.MAX_SOURCES = 4

-- The tooltip of one marker or of several on one spot (0.99.384; the user's pick of 2026-12-04, proposal A, after report
-- 20261204-053859: "Clam Bait" stood twice, no mob was named, no level). Per quest its title in gold, once; under it
-- each thing once - the marker's icon, the thing, the count at the right; under a thing to loot who drops it here, grey,
-- with its level at the right; a mob to slay has its level beside its count. skip: quests left out (their own pin in
-- the same list names them, NavigationMap.lua). right: words at the right of the first title ("Tracked"). Returns
-- whether anything was written.
function QO.GroupLines(tooltip, members, skip, right)
	local order, byQuest = {}, {}
	for _, m in ipairs(members or NONE) do
		for _, l in ipairs(m.objLines or NONE) do
			if not (skip and skip[l.quest]) then
				local Q = byQuest[l.quest]
				if not Q then
					Q = { title = l.title, objs = {}, by = {} }
					byQuest[l.quest] = Q
					order[#order + 1] = Q
				end
				local key = l.obj or l.text
				local O = Q.by[key]
				if not O then
					O = { kind = l.kind, what = l.what, text = l.short or l.text, have = l.have, need = l.need, sources = {}, has = {} }
					Q.by[key] = O
					Q.objs[#Q.objs + 1] = O
				end
				if l.source and l.source ~= l.what and not O.has[l.source] then
					O.has[l.source] = true
					O.sources[#O.sources + 1] = { name = l.source, object = l.object }
				end
			end
		end
	end
	for i, Q in ipairs(order) do
		if i > 1 then tooltip:AddLine(" ") end
		if i == 1 and right then tooltip:AddDoubleLine(Q.title or "", right, 1, 0.82, 0, 1, 0.82, 0)
		else tooltip:AddLine(Q.title or "", 1, 0.82, 0) end
		for _, O in ipairs(Q.objs) do
			if O.what then
				local count = (O.have and O.need) and ("%d/%d"):format(O.have, O.need) or " "
				local level = O.kind == "kill" and QO.LevelText(O.what) or nil
				tooltip:AddDoubleLine(QO.IconMarkup(O.kind) .. O.what, level and (level .. "   " .. count) or count, 1, 1, 1, 1, 1, 1)
				for n, source in ipairs(O.sources) do
					if n > QO.MAX_SOURCES then
						tooltip:AddLine(SPACER .. ("and %d more"):format(#O.sources - QO.MAX_SOURCES), 0.52, 0.54, 0.57)
						break
					end
					tooltip:AddDoubleLine(SPACER .. source.name, not source.object and QO.LevelText(source.name) or " ", 0.62, 0.62, 0.62, 1, 1, 1)
				end
			else
				tooltip:AddLine(O.text or "", 1, 1, 1, true)
			end
		end
	end
	return #order > 0
end

-- One marker's lines (NavigationMap.lua's stackLines; right: "Tracked").
local function Lines(tooltip, data, right)
	QO.GroupLines(tooltip, { data }, nil, right)
end
local function Tooltip(tooltip, data)
	Lines(tooltip, data)
	if data.place then
		tooltip:AddLine(" ")
		tooltip:AddLine("Click: guide me here", 0.52, 0.54, 0.57)
	end
end

local cache, signature = {}, nil
local drawn = {} -- quest ID -> true: some map drew icons for it (until the next change)
local events

-- The quest log's state (LogQuests.lua) and what the target button learned since (a mob's objective, a place seen):
-- either changes what the icons show.
local function Signature()
	local LQ, QT = ns.LogQuests, ns.QuestTargets
	local learned = QT and QT.LearnVersion and QT.LearnVersion() or 0
	return (LQ and LQ.Signature and LQ.Signature() or tostring(GetTime and GetTime())) .. "|" .. learned
end

local Check = Guard(function(self)
	if not Nav.LayerShown(KEY) then self:UnregisterAllEvents() events = nil wipe(cache) return end
	local now = Signature()
	if now == signature then return end
	signature = now
	wipe(cache)
	wipe(drawn)
	Nav.RefreshPins("questObjectives") -- (also with the map closed: its next open collects again, NavigationMap.lua's data version)
end)
local function Listen()
	if events then return end
	signature = Signature()
	events = CreateFrame("Frame")
	for _, e in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "PLAYER_REGEN_ENABLED" }) do
		if C_EventUtils.IsEventValid(e) then events:RegisterEvent(e) end
	end
	events:SetScript("OnEvent", function(self) Check(self) end)
end

-- The settings changed (Navigation.lua's Refresh): the layer gone, its events go at once.
function QO.Refresh()
	if events and not Nav.LayerShown(KEY) then
		events:UnregisterAllEvents()
		events = nil
		wipe(cache)
	end
end

-- The layer: a zone's own map only.
local function Provider(mapID)
	if not mapID or (ns.MapSurface and ns.MapSurface.Off and ns.MapSurface.Off("questobjectives")) then return NONE end
	local QT = ns.QuestTargets
	if not QT or TypeOf(mapID) ~= ZONE then return NONE end
	Listen()
	local list = cache[mapID]
	if list then return list end
	local at, items = {}, {}
	for _, q in ipairs(LogQuests()) do AddQuest(q, mapID, at, items) end
	list = {}
	for _, e in ipairs(items) do
		local icon = ICON[e.kind] or ICON.use
		-- (lines: the first line as text, for NavigationMap.lua's stack menu and same-spot merge; objLines: the whole
		-- tooltip.)
		-- place (0.99.381; report 20261204-055948, "..."): a click points
		-- the arrow at this very spot, under the quest's name. Until then a click did nothing (the user's earlier "...", 2026-11-20, taken back by this report). logQuest: the quest's place for the arrow -
		-- it stays there, pointing down (Navigation.lua Nav.HereEnter).
		local first = e.objLines[1]
		list[#list + 1] = { x = e.x, y = e.y, atlas = icon.atlas, icon = icon.file, title = e.name, kind = e.kind,
			lines = { first and first.text or e.name }, objLines = e.objLines,
			tooltip = Tooltip, stackLines = Lines, objective = true,
			place = first and { mapID = mapID, x = e.x, y = e.y, title = first.title or e.name, note = e.name, logQuest = first.quest } or nil }
		for _, l in ipairs(e.objLines) do drawn[l.quest] = true end
	end
	cache[mapID] = list
	return list
end

--------------------------------------------------------------------------------
-- A mob's own tooltip (0.99.389; the user 2026-12-04, report 20261204-073331, the pointer on an Enraged Reef Crawler:
-- "..."). Blizzard
-- writes a quest's lines on a mob only for some kill objectives; a mob that drops a quest item said nothing.
--------------------------------------------------------------------------------

-- name -> { { quest, title, kind, what, have, need } }: every mob the quests in your log want slain or looted, by
-- name, built once per state of the log (Signature) - the sources the map's markers use.
local mobIndex, mobSignature
function QO.MobLines(name)
	local QT, QF = ns.QuestTargets, ns.QuestFollow
	if type(name) ~= "string" or name == "" or not (QT and QF and QF.KillTargets) then return nil end
	local now = Signature()
	if mobSignature ~= now or not mobIndex then
		mobSignature, mobIndex = now, {}
		local function Add(mob, line)
			if type(mob) ~= "string" then return end
			local list = mobIndex[mob]
			if not list then
				list = {}
				mobIndex[mob] = list
			end
			for _, l in ipairs(list) do if l.quest == line.quest and l.kind == line.kind and l.what == line.what then return end end
			list[#list + 1] = line
		end
		for _, q in ipairs(LogQuests()) do
			for _, t in ipairs(QF.KillTargets(q.id) or NONE) do
				Add(t.name, { quest = q.id, title = q.title, kind = t.item and "loot" or "kill", what = t.item or t.name, have = t.have, need = t.need })
			end
			local objectives = Call(C_QuestLog.GetQuestObjectives, q.id)
			for _, o in ipairs(type(objectives) == "table" and objectives or NONE) do
				local text = Plain(o.text, "string")
				local key = text and Plain(o.type, "string") == "item" and Plain(o.finished, "boolean") == false and QT.Key(text)
				if key then
					local have, need = Plain(o.numFulfilled, "number"), Plain(o.numRequired, "number")
					local data = QT.Data(q.id)
					for _, id in ipairs(data and data.items[key] or NONE) do Add(QT.NpcName(id), { quest = q.id, title = q.title, kind = "loot", what = key, have = have, need = need }) end
					for _, mob in ipairs(QT.RecordedDroppers(key)) do Add(mob, { quest = q.id, title = q.title, kind = "loot", what = key, have = have, need = need }) end
				end
			end
		end
	end
	return mobIndex[name]
end

-- The lines on a mob's tooltip: a blank line, then per quest its title in gold and under it what the mob is for - the
-- marker's icon, "Slay" or the thing it drops, the count at the right (the map tooltip's layout, QO.GroupLines; the
-- mob's own name and level are the tooltip's already). shown: titles the tooltip names already ({ [title] = true },
-- Blizzard's own quest lines) - those quests are left out. Returns whether a line was added.
function QO.MobTooltip(tooltip, name, shown)
	local lines = QO.MobLines(name)
	if not lines or #lines == 0 then return false end
	local lastQuest, added = nil, false
	for _, l in ipairs(lines) do
		if not (shown and l.title and shown[l.title]) then
			if l.quest ~= lastQuest then
				if not added then tooltip:AddLine(" ") end
				tooltip:AddLine(l.title or "", 1, 0.82, 0)
				lastQuest, added = l.quest, true
			end
			local count = (l.have and l.need) and ("%d/%d"):format(l.have, l.need) or " "
			tooltip:AddDoubleLine(QO.IconMarkup(l.kind) .. (l.kind == "kill" and "Slay" or l.what), count, 1, 1, 1, 1, 1, 1)
		end
	end
	return added
end

Nav.AddLayer(KEY, "Quest objectives", Guard(Provider), { group = "Quests", default = true, feature = "places" })

-- SpookieUI's own blue quest area (LogQuests.lua) gives way to the icons for a quest they mark: a quest with no
-- known spawn places keeps its area.
function QO.ReplacesArea(questID) return questID ~= nil and drawn[questID] == true and Nav.LayerShown(KEY) end

-- New with 0.99.166: one tip, the first time the map opens with the layer on, at the rail's Show on the map button.
local TIP_KEY = "questObjectivesMap"
local function FirstTip()
	local Hook, Rail = ns.Hook, ns.MapRail
	if not (Hook and Hook.TipOnce and Rail and Rail.Button) or Hook.Seen(TIP_KEY) or Hook.Busy() then return end
	if not Nav.LayerShown(KEY) then return end
	local b = Rail.Button("show")
	if not (b and b:IsVisible()) then return end
	if not Hook.Seen(Rail.TIP_KEY) then return end -- (the rail's own first tip goes first)
	Hook.TipOnce(TIP_KEY, { parent = b:GetParent(), strata = "HIGH", level = 30, target = b, side = "left", width = 240,
		text = "New: your quests' objectives on the map - kill, loot or use - where their mobs and objects spawn. Show on the map turns them off." })
end
if Nav.OnMapShow then Nav.OnMapShow(Guard(function() if C_Timer then C_Timer.After(0.5, Guard(FirstTip)) end end)) end

-- docs/harness/questobjectives.lua
QO.ProviderForTest = Provider
QO.TIP_KEY = TIP_KEY
function QO.Forget()
	wipe(cache)
	wipe(drawn)
	signature = nil
	if events then events:UnregisterAllEvents() events = nil end
end
