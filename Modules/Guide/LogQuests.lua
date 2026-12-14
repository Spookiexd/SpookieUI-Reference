-- Quests in your log on the world map (0.99.116, the user's decision 4 of 2026-11-15): SpookieUI's own pins for the
-- objectives and turn-ins of the quests in your log on every zone (since 0.99.137 the map underneath too), drawn as
-- Blizzard's own quest pin (Blizzard_POIButton: the "UI-QuestPoi-QuestNumber" disc with "Quest-In-Progress-Icon-yellow"
-- or "UI-QuestIcon-TurnIn-Normal", their atlas sizes on a 20 button; NavigationMap.lua's poi look). Blizzard's map shows
-- a zone's quests only on that zone's own map (its QuestDataProvider) and on a continent only the super-tracked one, so
-- with SpookieUI Map's stitched view the zone beside the one underneath had none, and zoomed out none at all.
-- Blizzard's own pins on the host are left as they are (nothing of Blizzard's is touched: no taint on the map, the quest
-- log or the tracker); OpenMap's quest badges are off (its bridge pins allQuests off).
--
-- What shows where (NavigationMap.lua's bands): quests ready to turn in at every zoom (the user: "..." on the world and continent view), quests in progress from zone zoom with the zone's art.
-- A click points the arrow there and glides the map there (never tracks or super-tracks from our code: that taints the
-- objective tracker). 2026-11-19: where Blizzard's own pin for the quest lies under the pointer on the map underneath,
-- the click is Blizzard's (NavigationMap.lua PassUpdate): it selects the quest (yellow), QuestFollow.lua points the
-- arrow at it, and the map glides to it (PassedClick below).
--
-- Data: C_QuestLog.GetQuestsOnMap(zone) for each zone (a continent asks its zones, the world both continents), kept per
-- map until the quest log changes (QUEST_LOG_UPDATE, QUEST_POI_UPDATE, SUPER_TRACKING_CHANGED: one refresh of the map,
-- NavigationMap.lua coalesces bursts). Events only once the layer was asked for (off = free).

local _, ns = ...

local Nav = ns.Nav
local Guard = ns.Guard("map log quests")
local Plain = ns.Plain

local LQ = {}
ns.LogQuests = LQ

local NONE = {}
local cache = {} -- mapID -> list, for this version of the quest log
local zonesOf = {} -- continent / world -> its zones
local IN_PROGRESS_FILE = "Interface\\GossipFrame\\IncompleteQuestIcon"
local TURN_IN_FILE = "Interface\\GossipFrame\\ActiveQuestIcon"

local function TypeOf(mapID)
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	return ok and type(info) == "table" and Plain(info.mapType, "number") or nil
end

local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

-- A continent's zones, or the world's (both continents'; every zone under it), read once.
local function Zones(mapID)
	local list = zonesOf[mapID]
	if list then return list end
	list = {}
	local ok, children = pcall(C_Map.GetMapChildrenInfo, mapID, ZONE, true)
	if ok and type(children) == "table" then
		for _, info in ipairs(children) do
			local id = Plain(info.mapID, "number")
			if id and Plain(info.mapType, "number") == ZONE then list[#list + 1] = id end
		end
	end
	if #list > 0 then zonesOf[mapID] = list end
	return list
end

local function Title(id)
	local title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	return Plain(title, "string") or ("Quest " .. id)
end

local function Complete(id)
	local done = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(id)
	if done == nil and C_QuestLog.IsComplete then done = C_QuestLog.IsComplete(id) end
	return Plain(done, "boolean") == true
end

-- Whether the quest is in the log now (no index once it is turned in or abandoned). Unknown API: counted as in it.
local function InLog(id)
	if not (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) then return true end
	return Plain(C_QuestLog.GetLogIndexForQuestID(id), "number") ~= nil
end

-- The quest's tooltip: its title in gold, "Ready to turn in" or its objectives not done (Blizzard's own words).
-- Body: the title and objectives alone; also a stack's line for this quest (NavigationMap.lua: zoomed out, pins close
-- together share one stack, whose tooltip showed only the quest's name - the user 2026-11-18). right: a word at the
-- title's right ("Tracked").
local function Body(tooltip, data, right)
	-- (0.99.372: the title as Blizzard's own ring writes it - the level before it, in the quest's difficulty colour:
	-- QuestDataProvider.lua QuestPinMixin:OnMouseEnter, SetQuestTitleLevelAndDifficultyColor)
	local title = data.title or ""
	local format = rawget(_G, "SetQuestTitleLevelAndDifficultyColor")
	if type(format) == "function" and data.questID then title = Plain(ns.Call(format, data.questID, title), "string") or title end
	if right then
		tooltip:AddDoubleLine(title, right, 1, 0.82, 0, 1, 0.82, 0)
	else
		tooltip:AddLine(title, 1, 0.82, 0)
	end
	if data.poi == "turnin" then
		tooltip:AddLine(_G.QUEST_WATCH_QUEST_READY or "Ready to turn in", 0.5, 0.95, 0.4)
	else
		local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(data.questID)
		for _, o in ipairs(type(objectives) == "table" and objectives or NONE) do
			local text, finished = Plain(o.text, "string"), Plain(o.finished, "boolean")
			if text and not finished then tooltip:AddLine((_G.QUEST_DASH or "- ") .. text, 1, 1, 1, true) end
		end
	end
end

-- What handing the quest in gives (0.99.389; the user 2026-12-04, report 20261204-083006, the pointer on a quest ready
-- to turn in: "..."). The game's
-- own answers for a quest in your log: { xp, money, items = { { name, icon, n, quality } }, choices = { ... } }. Item
-- rewards the client has not loaded yet are asked for once (they are there at the next hover).
local askedRewards = {}
local function Rewards(id)
	local function Num(name)
		local fn = rawget(_G, name)
		if type(fn) ~= "function" then return nil end
		local ok, v = pcall(fn, id)
		return ok and Plain(v, "number") or nil
	end
	local out = { xp = Num("GetQuestLogRewardXP"), money = Num("GetQuestLogRewardMoney"), items = {}, choices = {} }
	local have = rawget(_G, "HaveQuestRewardData")
	if type(have) == "function" and not Plain(ns.Call(have, id), "boolean") then
		if not askedRewards[id] and C_TaskQuest and C_TaskQuest.RequestPreloadRewardData then
			askedRewards[id] = true
			pcall(C_TaskQuest.RequestPreloadRewardData, id)
		end
		return out
	end
	local function Read(countName, infoName, into)
		local count, info = Num(countName), rawget(_G, infoName)
		if not count or type(info) ~= "function" then return end
		for i = 1, math.min(count, 10) do
			local ok, name, icon, n, quality = pcall(info, i, id)
			name, icon = ok and Plain(name, "string"), ok and Plain(icon)
			if name and name ~= "" then
				into[#into + 1] = { name = name, icon = (type(icon) == "number" or type(icon) == "string") and icon or nil, n = Plain(n, "number") or 1, quality = Plain(quality, "number") }
			end
		end
	end
	Read("GetNumQuestLogRewards", "GetQuestLogRewardInfo", out.items)
	Read("GetNumQuestLogChoices", "GetQuestLogChoiceInfo", out.choices)
	return out
end

-- The rewards' lines, in the map tooltip's layout (an icon, the thing, numbers at the right): "Rewards" in gold, XP
-- with the coins beside it, each item with its icon in its quality's colour, "Choose one" over the ones you pick from.
-- Returns whether anything was written.
local function RewardLines(tooltip, rewards)
	local xp, money = rewards.xp or 0, rewards.money or 0
	if xp <= 0 and money <= 0 and #rewards.items == 0 and #rewards.choices == 0 then return false end
	tooltip:AddLine(" ")
	tooltip:AddLine("Rewards", 1, 0.82, 0)
	local coins
	if money > 0 then
		local text = rawget(_G, "GetCoinTextureString")
		coins = type(text) == "function" and Plain(ns.Call(text, money), "string") or nil
		coins = coins or (ns.LootFeed and ns.LootFeed.Coins and ns.LootFeed.Coins(money, 12)) or tostring(money)
	end
	local big = rawget(_G, "BreakUpLargeNumbers")
	local xpText = xp > 0 and ((type(big) == "function" and Plain(ns.Call(big, xp), "string") or tostring(xp)) .. " XP") or nil
	if xpText and coins then tooltip:AddDoubleLine(xpText, coins, 1, 1, 1, 1, 1, 1)
	elseif xpText or coins then tooltip:AddLine(xpText or coins, 1, 1, 1) end
	local function Items(list)
		for _, item in ipairs(list) do
			local r, g, b = 1, 1, 1
			if item.quality and C_Item and C_Item.GetItemQualityColor then
				local ok, qr, qg, qb = pcall(C_Item.GetItemQualityColor, item.quality)
				if ok and type(qr) == "number" then r, g, b = qr, qg, qb end
			end
			local icon = item.icon and ("|T%s:14:14|t "):format(tostring(item.icon)) or ""
			tooltip:AddLine(icon .. item.name .. (item.n > 1 and ("  |cffffffffx%d|r"):format(item.n) or ""), r, g, b)
		end
	end
	Items(rewards.items)
	if #rewards.choices > 0 then
		if #rewards.choices > 1 then tooltip:AddLine("Choose one", 0.62, 0.62, 0.62) end
		Items(rewards.choices)
	end
	return true
end
LQ.RewardLines, LQ.Rewards = RewardLines, Rewards

-- pin: the pin hovered; its click is Blizzard's while Blizzard's own pin for the quest is under the pointer
-- (NavigationMap.lua PassUpdate), and the last line says what it does then.
local function Tooltip(tooltip, data, pin)
	Body(tooltip, data)
	-- ready to hand in: what you get for it
	if data.poi == "turnin" and data.questID then RewardLines(tooltip, Rewards(data.questID)) end
	-- (0.99.127: the locked quests of the giver standing here, greyed: their own pin gives way to this one)
	if ns.LockedQuests and ns.LockedQuests.TooltipNear and data.zone and data.place then
		ns.LockedQuests.TooltipNear(tooltip, data.zone, data.place.x, data.place.y)
	end
	-- (0.99.372: where the click is handed to Blizzard's list button for this quest, QuestClick.lua, the tooltip ends as
	-- Blizzard's own ring's does: with no line about the click)
	if pin and pin.toBlizzard and Nav.QuestClickText then
		local passed = pin.passData or data
		tooltip:AddLine(" ")
		tooltip:AddLine(Nav.QuestClickText(passed.logQuest, passed ~= data and passed.title or nil), 0.52, 0.54, 0.57)
	elseif not (pin and pin.toList) then
		tooltip:AddLine(" ")
		tooltip:AddLine("Click: guide me", 0.52, 0.54, 0.57)
	end
end

-- The quests of one zone: { x, y, poi, ... } on the map asked (onMap: the zone's own point placed on it through its
-- world position, Nav.PlaceOnMap; none where it does not land); turnOnly: only those ready to turn in.
local function ZoneQuests(zone, out, turnOnly, skip, onMap)
	local ok, quests = pcall(C_QuestLog.GetQuestsOnMap, zone)
	if not ok or type(quests) ~= "table" then return end
	for _, q in ipairs(quests) do
		local id, x, y = Plain(q.questID, "number"), Plain(q.x, "number"), Plain(q.y, "number")
		local indicator = Plain(q.isMapIndicatorQuest, "boolean")
		-- (2026-11-22, a friend on 0.99.185: a turned-in quest still showed as a turn-in: GetQuestsOnMap may lag the log a
		-- moment after a turn-in, and a list read then was kept until the log changed again. A quest no longer in the log
		-- is never drawn, whatever the map data says: docs/harness/turnin.lua)
		if id and x and y and not indicator and id ~= skip and InLog(id) and (not HaveQuestData or HaveQuestData(id)) then
			local complete = Complete(id)
			local mx, my = x, y
			if onMap and onMap ~= zone then
				-- (through the world point: Nav.PlaceOnMap places by continent and yards, never by another map's x, y)
				local c, north, west = ns.MapSurface.WorldOf(zone, x, y)
				mx, my = nil, nil
				if c then mx, my = Nav.PlaceOnMap({ c = c, wx = north, wy = west }, onMap) end
			end
			if (complete or not turnOnly) and mx then
				local title = Title(id)
				-- (logQuest: the quest whose area shows while the pin is hovered or the arrow is on it, below)
				out[#out + 1] = { x = mx, y = my, rawX = mx, rawY = my, zone = zone, questID = id, logQuest = id, poi = complete and "turnin" or "progress",
					icon = complete and TURN_IN_FILE or IN_PROGRESS_FILE, title = title, tooltip = Tooltip, stackLines = Body, alone = true,
					place = { mapID = zone, x = x, y = y, title = title, note = complete and "Turn in" or "Quest", logQuest = id } }
			end
		end
	end
end

local events
local missing -- below (LQ.UnderRing)
local realigned = {} -- mapID -> times a turn-in was put on Blizzard's ring for this state of the log (Verify, 0.99.408)
local REALIGN_MAX = 4
local function Changed()
	wipe(cache)
	if missing then wipe(missing) end
	Nav.RefreshPins("logQuests")
end

local signature -- the quest log's state at the last change (LQ.Signature)
local focusHooked -- the quest log's details hooked (once: a hook cannot be taken back; it returns at once while off)
local PassedClickSoon -- below
local Check = Guard(function(self)
	-- The layer off (its switch, or Places off): nothing listens until it is asked for again.
	if not Nav.LayerShown("logQuests") then self:UnregisterAllEvents() events = nil wipe(cache) return end
	-- 0.99.133 (the map recorder: every open drew everything twice): opening the map makes Blizzard's quest log set its
	-- map for the quest POIs, which fires QUEST_POI_UPDATE and QUEST_LOG_UPDATE with nothing changed. The log's own
	-- state (each quest, its data loaded or not, ready to turn in or not, each objective's count, the super-tracked
	-- and the focused one) is compared first: unchanged, nothing is dropped or drawn again.
	local now = LQ.Signature()
	if now == signature then return end
	signature = now
	wipe(realigned)
	-- Only while the map shows: else the next open asks again (the cache is dropped either way).
	wipe(cache)
	Changed() -- (also with the map closed: its next open collects again, NavigationMap.lua's data version)
end)
local function Listen()
	if events then return end
	signature = LQ.Signature and LQ.Signature() or nil
	events = CreateFrame("Frame")
	for _, e in ipairs({ "QUEST_LOG_UPDATE", "QUEST_POI_UPDATE", "SUPER_TRACKING_CHANGED", "QUEST_ACCEPTED", "QUEST_REMOVED" }) do
		if C_EventUtils.IsEventValid(e) then events:RegisterEvent(e) end
	end
	events:SetScript("OnEvent", function(self, event)
		-- (2026-11-19: a super-track may be the player's click on Blizzard's pin under ours; looked at on the next frame,
		-- never inside the event's dispatch, which runs inside Blizzard's C_SuperTrack call)
		if event == "SUPER_TRACKING_CHANGED" and PassedClickSoon then PassedClickSoon() end
		Check(self)
	end)
	-- A quest's details opened or closed in the map's quest log (no event: Blizzard's map callback SetFocusedQuestID /
	-- ClearFocusedQuestID, where its quest pins are placed again, the focused one alone at its own spot: LikeBlizzard).
	-- The two global functions that set and clear it are hooked (the rulebook allows global functions; never the map's
	-- callback registry or its Lua methods).
	if not focusHooked and type(QuestMapFrame_ShowQuestDetails) == "function" and type(QuestMapFrame_CloseQuestDetails) == "function" then
		focusHooked = true
		local function Focus() if events then Check(events) end end
		hooksecurefunc("QuestMapFrame_ShowQuestDetails", Focus)
		-- (0.99.382: a quest opened from the tracker - the map glides to hold you and the quest, MapFind.lua F.FitQuest;
		-- a frame later, when the map that just opened has its view)
		if ns.MapFind and ns.MapFind.WatchMapOpen then
			ns.MapFind.WatchMapOpen()
			hooksecurefunc("QuestMapFrame_ShowQuestDetails", function(questID)
				questID = Plain(questID, "number")
				if questID then C_Timer.After(0.05, Guard(function() ns.MapFind.FitQuest(questID) end)) end
			end)
		end
		hooksecurefunc("QuestMapFrame_CloseQuestDetails", Focus)
	end
end

-- The page's settings changed (Navigation.lua's Refresh): the layer gone (its switch, or Places off), its events go at
-- once (off = free), not at the next quest log event.
function LQ.Refresh()
	if events and not Nav.LayerShown("logQuests") then
		events:UnregisterAllEvents()
		events = nil
		wipe(cache)
		if missing then wipe(missing) end
	end
end

-- The quest log's state as one string: its quests, each with "d" once its data is loaded (a quest whose data comes late
-- is drawn then: the provider leaves it out until HaveQuestData), "!" when ready to turn in, each objective's count done
-- (a count moves a quest's pin: Blizzard's POI goes to the next objective), and the super-tracked one (0.99.134, review
-- of 0.99.133: until then a count or late data changed nothing here, and the pin stayed at its old spot or missing).
function LQ.Signature()
	local parts = {}
	local n = C_QuestLog.GetNumQuestLogEntries and Plain(C_QuestLog.GetNumQuestLogEntries(), "number") or 0
	for i = 1, n do
		local info = C_QuestLog.GetInfo and C_QuestLog.GetInfo(i)
		local id = type(info) == "table" and not info.isHeader and Plain(info.questID, "number")
		if id then
			local part = tostring(id)
			if not HaveQuestData or HaveQuestData(id) then part = part .. "d" end
			if Complete(id) then part = part .. "!" end
			local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(id)
			for _, o in ipairs(type(objectives) == "table" and objectives or NONE) do
				part = part .. ":" .. tostring(Plain(o.numFulfilled, "number") or (Plain(o.finished, "boolean") and "f" or "-"))
			end
			parts[#parts + 1] = part
		end
	end
	if C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID then parts[#parts + 1] = "s" .. tostring(Plain(C_SuperTrack.GetSuperTrackedQuestID(), "number")) end
	-- (the quest open in the log's details: Blizzard's map then shows it alone, at its own spot; ours follow, LikeBlizzard)
	parts[#parts + 1] = "f" .. tostring(Plain(ns.Call(QuestMapFrame_GetFocusedQuestID), "number"))
	return table.concat(parts, ",")
end

-- Blizzard's spot for each quest pin on the map underneath (2026-11-17, reports 20261117-205914 / 205925 "...", Gadgetzan): Blizzard's QuestDataProvider (RefreshAllData) runs its pins through a POI
-- quantizer, a grid 75 cells high and as wide as the canvas' ratio, where a pin with another in a neighbouring cell goes
-- to its cell's middle. Tran'rek's Super Sticky turn-in (Tanaris 51.5, 26.8) has Pestlezugg's beside it, so Blizzard's
-- pin stood at its cell's middle (51.8, 27.3, read off the report) and ours at the turn-in itself: two "?" for one quest.
-- Ours on the map underneath now go where Blizzard's go: the same quantizer (Blizzard's WorldMapPOIQuantizerMixin, an
-- object of our own), Blizzard's grid size read off its provider (read only), the same quests in the same order (its
-- ShouldShowQuest, then the focused or super-tracked quest's waypoint), so Blizzard's pin lies on ours again. Only the
-- drawn spot moves: the place a click guides to stays the turn-in's own (data.place). Elsewhere the spot is the raw one.
local quantizer -- ours (false: the client has no quantizer)

local function BlizzardGrid()
	local mixin = QuestDataProviderMixin
	if type(mixin) ~= "table" or not (WorldMapFrame and type(WorldMapFrame.dataProviders) == "table") then return nil end
	for provider in pairs(WorldMapFrame.dataProviders) do
		local q = type(provider) == "table" and provider.GetPinTemplate == mixin.GetPinTemplate and provider.poiQuantizer
		if type(q) == "table" then
			local w, h = Plain(q.numCellsWide, "number"), Plain(q.numCellsHigh, "number")
			if w and h and w >= 1 and h >= 1 then return w, h end
		end
	end
end

-- Whether Blizzard's map shows quest id on mapID (QuestDataProviderMixin:ShouldShowQuest: a quest open in the log's
-- details alone; world quests only where the map shows task objectives; no bonus objectives. Indicator quests and
-- quests without data are in neither list.)
local function BlizzardShows(mapID, id)
	local focused = Plain(ns.Call(QuestMapFrame_GetFocusedQuestID), "number")
	if focused and focused ~= id then return false end
	if Plain(ns.Call(QuestUtils_IsQuestWorldQuest, id), "boolean")
		and not Plain(ns.Call(C_TaskQuest and C_TaskQuest.DoesMapShowTaskQuestObjectives, mapID), "boolean") then return false end
	return not Plain(ns.Call(QuestUtils_IsQuestBonusObjective, id), "boolean")
end

local function LikeBlizzard(mapID, list)
	for _, q in ipairs(list) do q.x, q.y = q.rawX or q.x, q.rawY or q.y end
	local shown = WorldMapFrame and WorldMapFrame.GetMapID and Plain(ns.Call(WorldMapFrame.GetMapID, WorldMapFrame), "number")
	if shown ~= mapID or #list == 0 then return end
	local focused = Plain(ns.Call(QuestMapFrame_GetFocusedQuestID), "number")
	local function Shows(id) return BlizzardShows(mapID, id) end
	if quantizer == nil then
		local ok, made = false, nil
		if type(WorldMapPOIQuantizerMixin) == "table" and type(SparseGridMixin) == "table" and CreateFromMixins then
			ok, made = pcall(CreateFromMixins, WorldMapPOIQuantizerMixin)
		end
		quantizer = ok and type(made) == "table" and made or false
	end
	if not quantizer then return end
	local w, h = BlizzardGrid()
	if not w then return end
	if quantizer.numCellsWide ~= w or quantizer.numCellsHigh ~= h then
		if not pcall(quantizer.OnLoad, quantizer, w, h) then return end
	end
	local pois = {}
	for _, q in ipairs(list) do
		if Shows(q.questID) then pois[#pois + 1] = { x = q.rawX, y = q.rawY, of = q } end
	end
	local way = focused or Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
	if way and way > 0 and Shows(way) and (not HaveQuestData or HaveQuestData(way)) then
		local wx, wy = ns.Call(C_QuestLog.GetNextWaypointForMap, way, mapID)
		wx, wy = Plain(wx, "number"), Plain(wy, "number")
		if wx and wy then pois[#pois + 1] = { x = wx, y = wy } end
	end
	if not pcall(quantizer.ClearAndQuantize, quantizer, pois) then return end
	for _, p in ipairs(pois) do
		local qx, qy = Plain(p.quantizedX, "number"), Plain(p.quantizedY, "number")
		if p.of and qx and qy then p.of.x, p.of.y = qx, qy end
	end
end

-- 0.99.408 (report 20261206-012243, "..."): a turn-in is ours
-- on top (LQ.UnderRing), so it must lie exactly on Blizzard's ring - the spot Blizzard's pin was given, read off it,
-- not our copy of the quantizer, which put Goblin Invaders a ring's width off.
-- 0.99.411 (report 20261206-023632, "..."): also a turn-in of a zone
-- beside the map underneath - Ukor's Lost Pack (Durotar) drawn by Blizzard on The Barrens: its ring's spot on the map
-- shown, carried through the world position onto this list's own zone map. Returns whether a spot moved.
local function AlignTurnIns(mapID, list)
	local shown = WorldMapFrame and WorldMapFrame.GetMapID and Plain(ns.Call(WorldMapFrame.GetMapID, WorldMapFrame), "number")
	if not shown then return false end
	local any = false
	for _, q in ipairs(list) do if q.poi == "turnin" then any = true break end end
	if not any then return false end
	local _, spots = LQ.Rings()
	if not spots then return false end
	local moved = false
	for _, q in ipairs(list) do
		local spot = q.poi == "turnin" and spots[q.questID]
		local x, y
		if spot and mapID == shown then
			x, y = spot[1], spot[2]
		elseif spot and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D then
			local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, shown, CreateVector2D(spot[1], spot[2]))
			if ok and continent and world then
				local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, world, mapID)
				if ok2 and pos then x, y = Plain(pos.x, "number"), Plain(pos.y, "number") end
			end
		end
		if x and y and (math.abs((q.x or -1) - x) > 0.0005 or math.abs((q.y or -1) - y) > 0.0005) then
			q.x, q.y = x, y
			moved = true
		end
	end
	return moved
end

-- One ring (0.99.181, the user 2026-11-21: "..."; report 20261121-032641): ours lay on Blizzard's ring for the same quest on the map underneath (0.99.137,
-- LikeBlizzard), a little off, and passed the click on only while a look every 0.05 s found the pointer on Blizzard's
-- too (NavigationMap.lua PassUpdate): a click on the edge of ours, or between two looks, only set the arrow. Now ours
-- stays in the layout there (no swap as the map underneath changes: 0.99.137's "go away and come back") but is unseen
-- and takes no mouse (NavigationMap.lua pin.underRing): Blizzard's ring alone shows and takes every click itself - it
-- selects the quest (yellow) or clears the selection. NavigationMap.lua turns ours unseen or seen again in the frame
-- of Blizzard's own map change (MapSet), so the two never show together or both go. Ours shows on every other zone of
-- the stitched view and zoomed out, where Blizzard draws none. Checked a moment after: a quest whose Blizzard ring
-- did not come (not visible on the map underneath) shows ours again until the quest log changes.
missing = {} -- "mapID:questID" -> true: Blizzard's ring did not show there
local verifyMaps = {} -- the maps underneath a look is waiting for
-- mapID -> { [questID] = true }: ours gave way to Blizzard's ring there and the look has not been taken yet. The look
-- walked the map's own quests (cache) until 0.99.386, which a continent or the world does not hold: the tracked quest's
-- pin stayed unseen there with no ring of Blizzard's either (reports 20261204-093022 / 093045, "...").
local gaveWay = {}
local verifyArmed = false

-- (2026-12-14: a tracked quest can have two pins of Blizzard's, its own and the way to it - POIButtonUtil.Style.Waypoint,
-- the zone's edge, a boat. Only its own is a spot a turn-in of ours is put on.)
local watched = {} -- our quest pins on the map now (LQ.WatchRing, below)
local function IsWay(pin)
	local way = POIButtonUtil and POIButtonUtil.Style and POIButtonUtil.Style.Waypoint
	return way ~= nil and Plain(rawget(pin, "style"), "number") == way
end
local function BlizzardRings()
	local seen, spots = {}, {}
	local map = WorldMapFrame
	if not (map and map.EnumeratePinsByTemplate and map:IsVisible()) then return nil end
	-- (the canvas see-through - SpookieUI Map's own view sets it to 0 - says nothing of a ring: looked at again later)
	local child = map.ScrollContainer and map.ScrollContainer.Child
	if child and child.GetEffectiveAlpha and (Plain(child:GetEffectiveAlpha(), "number") or 1) < 0.1 then return nil end
	local ok, each, pool, first = pcall(map.EnumeratePinsByTemplate, map, "QuestPinTemplate") -- (a read)
	if not ok or type(each) ~= "function" then return nil end
	for pin in each, pool, first do
		local id = Plain(rawget(pin, "questID"), "number")
		if id and pin:IsVisible() and (pin.GetEffectiveAlpha and Plain(pin:GetEffectiveAlpha(), "number") or 1) > 0.1 then
			seen[id] = true
			-- where Blizzard put it (MapCanvasPinMixin:SetPosition keeps normalizedX / Y; a read)
			local x, y = Plain(rawget(pin, "normalizedX"), "number"), Plain(rawget(pin, "normalizedY"), "number")
			if x and y and not IsWay(pin) then spots[id] = { x, y } end
		end
	end
	return seen, spots
end
LQ.Rings = BlizzardRings

local function ShownMap()
	return WorldMapFrame and WorldMapFrame.GetMapID and Plain(ns.Call(WorldMapFrame.GetMapID, WorldMapFrame), "number")
end

-- The look: for the map underneath now (a map asked for and since left waits for its next showing), each quest whose
-- ring was Blizzard's and is not there gets ours back.
local alignMaps = {} -- the maps underneath whose turn-ins are to be checked against Blizzard's rings (0.99.408)
local function Verify()
	verifyArmed = false
	local mapID = ShownMap()
	-- A turn-in of ours not on Blizzard's ring (its ring came after our list was made): the list is made again, and
	-- LikeBlizzard puts it on the ring.
	if mapID and alignMaps[mapID] and BlizzardRings() then
		alignMaps[mapID] = nil
		-- (every zone list drawn now: the map underneath's and those beside it, 0.99.411)
		local moved = false
		for zone, list in pairs(cache) do
			if type(zone) == "number" and AlignTurnIns(zone, list) then moved = true end
		end
		-- (0.99.456, report 20261208-110701 "...", Panther Mastery: drawn again after each
		-- move, up to REALIGN_MAX times for one state of the log - only once until then, so a ring Blizzard placed again
		-- later kept ours at its old spot beside it. The cap only stops a back-and-forth.)
		realigned[mapID] = realigned[mapID] or 0
		if moved and realigned[mapID] < REALIGN_MAX then
			realigned[mapID] = realigned[mapID] + 1
			Nav.RefreshPins("logQuests") -- (the lists moved in place: drawn again, not made again)
		end
		-- What was compared, for SpookieProbe's report (it copies every SpookieUI...Trace): each turn-in of the map shown,
		-- our spot against Blizzard's ring.
		local _, spots = BlizzardRings()
		local rows = {}
		for _, q in ipairs(cache[mapID] or NONE) do
			if q.poi == "turnin" and #rows < 12 then
				local s = spots and spots[q.questID]
				-- (and how large each is drawn, in our pin's units: 2026-12-14)
				local size = "not drawn"
				for pin in pairs(watched) do
					if pin.data and pin.data.logQuest == q.questID and pin.disc then
						size = ("%.1f%s"):format(Plain(pin.disc:GetWidth(), "number") or -1, pin.coverW and (" on a ring of %.1f"):format(pin.coverW) or "")
					end
				end
				rows[#rows + 1] = ("%d ours %.4f,%.4f ring %s, size %s"):format(q.questID, q.x or -1, q.y or -1,
					s and ("%.4f,%.4f"):format(s[1], s[2]) or "none", size)
			end
		end
		rawset(_G, "SpookieUILogRingTrace", { at = date("%H:%M:%S"), map = mapID, moved = moved, redraws = realigned[mapID], turnIns = rows })
	end
	if not (mapID and verifyMaps[mapID]) then return end
	local seen = BlizzardRings()
	if not seen then return end -- (the map closed: looked at again when it is drawn again)
	verifyMaps[mapID] = nil
	local more = false
	for questID in pairs(gaveWay[mapID] or NONE) do
		local key = mapID .. ":" .. questID
		if not seen[questID] and not missing[key] then missing[key] = true more = true end
	end
	gaveWay[mapID] = nil
	if more then Nav.RefreshPins(false) end
end
local GuardedVerify = Guard(Verify)
LQ.VerifyForTest = function() local id = ShownMap() if id then verifyMaps[id] = true end Verify() end

-- Whether our pin for this quest gives way to Blizzard's ring: a quest of the map underneath (host: that map, or the
-- map shown) that Blizzard's map shows, its ring not found missing; never under SpookieUI Map's own view (Blizzard's
-- pins unseen there). Read by NavigationMap.lua at each layout and at Blizzard's map change.
function LQ.UnderRing(data, host)
	if type(data) ~= "table" or not data.logQuest or data.objective or not data.zone then return false end
	-- 0.99.407 (report 20261206-004400, the user: "..."): a quest ready to turn in never gives way. Blizzard's ring lies under every pin of ours (the
	-- Ratchet flight master took the pointer over Samophlange's ring), so ours is drawn on top at the same spot.
	if data.poi == "turnin" then
		-- (0.99.408: checked a moment after against Blizzard's ring, Verify)
		local shown = ShownMap()
		if shown and not alignMaps[shown] then
			alignMaps[shown] = true
			if not verifyArmed then
				verifyArmed = true
				C_Timer.After(0.3, GuardedVerify)
			end
		end
		return false
	end
	if ns.MapSurface.OwnWanted and ns.MapSurface.OwnWanted() then return false end
	host = host or ShownMap()
	if not host then return false end
	if data.zone ~= host then
		-- (a continent underneath: Blizzard draws the super-tracked quest alone there, QuestDataProvider - review of 0.99.181)
		local kind = TypeOf(host)
		if not (kind and kind < ZONE) then return false end
		local super = Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
		if super ~= data.logQuest then return false end
	end
	if missing[host .. ":" .. data.logQuest] then return false end
	if not BlizzardShows(host, data.logQuest) then return false end
	verifyMaps[host] = true
	gaveWay[host] = gaveWay[host] or {}
	gaveWay[host][data.logQuest] = true
	if not verifyArmed then
		verifyArmed = true
		C_Timer.After(0.3, GuardedVerify)
	end
	return true
end

-- One ring at every zoom (2026-12-14, report 20261214-012700 "..."): a turn-in of
-- ours is drawn on top of Blizzard's ring (UnderRing above), at its spot since 0.99.408 - but each had its own size:
-- Blizzard's is scaled with the zoom (MapCanvasPinMixin:ApplyCurrentScale), ours by the map's icon size, so at most
-- zooms Blizzard's stood out round ours. Now, whenever a quest pin of ours and Blizzard's ring for the same quest both
-- show, our art hangs on the ring's own centre and is as large as the ring is on the screen that frame: the same disc
-- over the same disc, whatever the zoom, the spot or the state. Reads of Blizzard's pin only; the anchor is ours.
-- Looked for anew every frame (Blizzard makes its pins again at each quest update, from a pool), only while a quest pin
-- of ours is on the map.
local ringOf = {} -- quest id -> Blizzard's ring, this frame

-- (NavigationMap.lua ShowFace / ReleasePin)
function LQ.WatchRing(pin, data)
	local on = data and data.logQuest and data.poi and not data.objective and true or nil
	watched[pin] = on
	if not on then LQ.Uncover(pin) end
end

-- Our art back on our own pin (NavigationMap.lua sizes it again).
function LQ.Uncover(pin)
	if not pin.cover then return false end
	pin.cover, pin.coverW = nil, nil
	for _, part in ipairs({ pin.disc or false, pin.icon or false, pin.poiGlow or false }) do
		if part then
			part:ClearAllPoints()
			part:SetPoint("CENTER", pin, "CENTER", 0, 0)
		end
	end
	return true
end

local function FindRings()
	wipe(ringOf)
	if ns.MapSurface.OwnWanted and ns.MapSurface.OwnWanted() then return end
	local map = WorldMapFrame
	if not (map and map.EnumeratePinsByTemplate) then return end
	local child = map.ScrollContainer and map.ScrollContainer.Child
	if child and child.GetEffectiveAlpha and (Plain(child:GetEffectiveAlpha(), "number") or 1) < 0.1 then return end
	local ok, each, pool, first = pcall(map.EnumeratePinsByTemplate, map, "QuestPinTemplate") -- (a read)
	if not ok or type(each) ~= "function" then return end
	local kind
	for pin in each, pool, first do
		local id = Plain(rawget(pin, "questID"), "number")
		if id and pin:IsVisible() and (pin.GetEffectiveAlpha and Plain(pin:GetEffectiveAlpha(), "number") or 1) > 0.1 then
			if not IsWay(pin) then
				ringOf[id] = pin
			elseif not ringOf[id] then
				kind = kind or TypeOf(Plain(ns.Call(map.GetMapID, map), "number")) or ZONE
				if kind < ZONE then ringOf[id] = pin end
			end
		end
	end
end

-- The ring's disc across, in our pin's units, or nil.
local function RingWidth(ring, pin)
	local disc = rawget(ring, "NormalTexture") or ring
	local w = Plain(disc:GetWidth(), "number")
	local theirs = Plain((disc.GetEffectiveScale and disc or ring):GetEffectiveScale(), "number")
	local ours = Plain(pin:GetEffectiveScale(), "number")
	if not (w and theirs and ours) or w <= 0 or ours <= 0 then return nil end
	return w * theirs / ours
end

-- The ring lies on our pin's spot (within NEAR_RINGS of its widths): a quest listed by two zones has a ring in one of
-- them, and the way to a quest can be a boat far from it - our marker there stays where it is.
local NEAR_RINGS = 2
local function OnSpot(ring, pin, w)
	local rx, ry = ring:GetCenter()
	local px, py = pin:GetCenter()
	rx, ry, px, py = Plain(rx, "number"), Plain(ry, "number"), Plain(px, "number"), Plain(py, "number")
	if not (rx and ry and px and py) then return false end
	local theirs, ours = Plain(ring:GetEffectiveScale(), "number") or 1, Plain(pin:GetEffectiveScale(), "number") or 1
	local dx, dy, most = rx * theirs - px * ours, ry * theirs - py * ours, NEAR_RINGS * w * ours
	return dx * dx + dy * dy <= most * most
end

-- Each frame the map is open (NavigationMap.lua's overlay), after the pins took their places.
function LQ.CoverRings()
	if next(watched) == nil then return end
	FindRings()
	for pin in pairs(watched) do
		local id = pin.data and pin.data.logQuest
		local ring = id and not pin.underRing and pin.disc and pin.poi and ringOf[id] or nil
		if pin.leaving and ring ~= pin.cover then ring = nil end -- (one fading out keeps its ring, takes no new one)
		local w = ring and RingWidth(ring, pin)
		if w and OnSpot(ring, pin, w) then
			if pin.cover ~= ring then
				pin.cover, pin.coverW = ring, nil
				for _, part in ipairs({ pin.disc, pin.icon, pin.poiGlow }) do
					part:ClearAllPoints()
					part:SetPoint("CENTER", ring, "CENTER", 0, 0)
				end
			end
			if not pin.coverW or math.abs(pin.coverW - w) > 0.01 then
				pin.coverW = w
				Nav.SizeQuestPin(pin, w)
			end
		elseif LQ.Uncover(pin) then
			Nav.SizeQuestPin(pin)
		end
	end
end

-- The layer: a zone's quests; a continent's or the world's turn-ins of all its zones.
local function Provider(mapID)
	if not (mapID and C_QuestLog and C_QuestLog.GetQuestsOnMap) then return NONE end
	if ns.MapSurface.Off("logquests") then return NONE end -- (map safe mode, MapSurface.lua)
	if GetCVarBool and not GetCVarBool("questPOI") then return NONE end -- the map's own Quest Objectives off: as Blizzard's
	Listen()
	local kind = TypeOf(mapID)
	if not kind then return NONE end
	-- 0.99.137 (the user: icons "..."): the map underneath too. Until now its quests were left to
	-- Blizzard's own pins, so each switch of the map underneath (OpenMap's, half a second after the view stops) swapped
	-- ours out and Blizzard's in, and back on the way out - the same quests going and coming. Ours stay now; on the map
	-- underneath ours is unseen under Blizzard's ring (0.99.181, LQ.UnderRing above), at the same spot.
	local list = cache[mapID]
	if list then
		-- (a zone's list is kept per map, drawn as the map underneath or beside it: its spots set for this drawing)
		if kind >= ZONE then LikeBlizzard(mapID, list) AlignTurnIns(mapID, list) end
		return list
	end
	list = {}
	if kind >= ZONE then
		ZoneQuests(mapID, list, false)
		LikeBlizzard(mapID, list)
		AlignTurnIns(mapID, list)
	else
		for _, zone in ipairs(Zones(mapID)) do ZoneQuests(zone, list, true, nil, mapID) end
		-- One pin per quest: a turn-in by a zone border is listed by both zones (2026-11-17 "multiples??": Blood Tinged
		-- Skies and Carrion Grubbage, Tirion Fordring between the Plaguelands, twice each in one stack). The first stays.
		local seen, kept = {}, {}
		for _, q in ipairs(list) do
			if not seen[q.questID] then seen[q.questID] = true kept[#kept + 1] = q end
		end
		list = kept
	end
	cache[mapID] = list
	return list
end

Nav.AddLayer("logQuests", "Quests in your log", Guard(Provider), { group = "Quests", default = true, feature = "places" })

-- The quests in your log on a map, its parent and its children, as world points { c, north, west, questID, poi }:
-- where a turn-in or a quest in progress stands (Blizzard's own pins on the map underneath, ours elsewhere). For the
-- locked quests' layer (0.99.127, the user 2026-11-15: a grey locked "!" lay on a giver's green "?"), which leaves
-- such a giver to the quest pin. Read on each collect, never kept (no quest log event needed).
function LQ.WorldPoints(mapID)
	local out = {}
	if not (mapID and C_QuestLog and C_QuestLog.GetQuestsOnMap) then return out end
	local maps = { mapID }
	local info = ns.Call(C_Map.GetMapInfo, mapID)
	local parent = type(info) == "table" and Plain(info.parentMapID, "number")
	if parent and parent > 0 then maps[#maps + 1] = parent end
	local children = ns.Call(C_Map.GetMapChildrenInfo, mapID)
	for _, child in ipairs(type(children) == "table" and children or NONE) do
		local id = Plain(child.mapID, "number")
		if id then maps[#maps + 1] = id end
	end
	for _, map in ipairs(maps) do
		local ok, quests = pcall(C_QuestLog.GetQuestsOnMap, map)
		for _, q in ipairs(ok and type(quests) == "table" and quests or NONE) do
			local id, x, y = Plain(q.questID, "number"), Plain(q.x, "number"), Plain(q.y, "number")
			if id and x and y then
				local c, north, west = ns.MapSurface.WorldOf(map, x, y)
				if c then out[#out + 1] = { c = c, n = north, w = west, questID = id, poi = Complete(id) and "turnin" or "progress" } end
			end
		end
	end
	return out
end

-- The first of those points within `yards` of a world point, or nil.
function LQ.NearPoint(points, c, north, west, yards)
	if not (c and north and west) then return nil end
	for _, p in ipairs(points) do
		if p.c == c and math.abs(p.n - north) <= yards and math.abs(p.w - west) <= yards then return p end
	end
end

--------------------------------------------------------------------------------
-- The quest's area (0.99.143; the user 2026-11-15: "..."). Blizzard's area (QuestBlobDataProvider.lua) is drawn
-- for the super-tracked quest, the one its own quest pin is hovering (POIButtonHighlightManager) and the focused one,
-- and only on a zone map (MapUtil.ShouldMapTypeShowQuests). Since 0.99.138 our pin lies on Blizzard's own at the same
-- spot on the map underneath and takes the pointer where it covers it (the user: only the ring's rim showed the area;
-- why ours wins the pointer over Blizzard's higher pin level is not proven), so a hover shows our tooltip and no
-- area, and a click there sets our arrow (never a super-track: it taints the tracker), so the quest followed had no
-- area either.
-- Now our own area frame (a QuestPOIFrame, the frame type of Blizzard's QuestBlobPinTemplate, its textures and alphas;
-- nothing of Blizzard's is written or hooked) draws on the map underneath, as Blizzard's would: the quest of our pin
-- under the pointer, and the quest the arrow follows (our pin's click, or QuestFollow.lua's Track). The quest
-- Blizzard already draws (super-tracked, or its own pin hovered) is left to Blizzard: never twice. The frame takes no
-- mouse, is made the first time an area is wanted and is hidden (no OnUpdate) while no quest is hovered or followed.
--------------------------------------------------------------------------------

local AREA_FILL = "Interface\\WorldMap\\UI-QuestBlob-Inside"
local AREA_BORDER = "Interface\\WorldMap\\UI-QuestBlob-Outside"
local area -- the frame (false: the client would not make one)
-- (2026-11-20, plan F1 stage 2) Under SpookieUI Map's own view Blizzard's canvas lies unseen and does not move with the
-- view: the area is drawn on our marker layer (MapSurface's holder) instead, by a second QuestPOIFrame of ours hung
-- between two world anchors at the quest zone's corners - it follows the view's pans and zooms by itself, and is drawn
-- again on each new scale as the canvas one is. Its map is the hovered quest's zone, else the followed quest's.
local ownArea -- the own view's frame (false: the client would not make one)
-- (review: read live, not MapSurface's mode of the last drawing - the first opening after a /reload asks for the area
-- before the map's drawing knows the own view is up)
local function OwnView()
	local Surface = ns.MapSurface
	return Surface and Surface.OwnWanted and Surface.OwnWanted() and Surface.OwnState and Surface.OwnState() ~= nil
		and Surface.holder ~= nil or false
end
local hoverPin -- our pin under the pointer
local mapTypes = {} -- mapID -> its type (C_Map.GetMapInfo makes a table per call: read once per map)

local function MapType(mapID)
	local kind = mapTypes[mapID]
	if kind == nil then
		kind = TypeOf(mapID) or false
		mapTypes[mapID] = kind
	end
	return kind or nil
end

-- The quest whose area we may draw: in the log, not the one Blizzard's own area pin draws already, and of a kind
-- Blizzard draws (QuestBlobPinMixin:TryDrawQuest: no world quest, no bonus objective unless a threat).
-- own: under SpookieUI Map's own view Blizzard's area pin lies unseen on its canvas - the super-tracked and the
-- highlighted quest are ours to draw too (plan F1 review).
local function AreaQuest(id, own)
	id = Plain(id, "number")
	if not id or id <= 0 then return nil end
	if not Plain(ns.Call(C_QuestLog.GetLogIndexForQuestID, id), "number") then return nil end
	if not own then
		if id == Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number") then return nil end
		local manager = POIButtonHighlightManager
		if type(manager) == "table" and id == Plain(ns.Call(manager.GetQuestID, manager), "number") then return nil end
	end
	if Plain(ns.Call(QuestUtils_IsQuestWorldQuest, id), "boolean") then return nil end
	if Plain(ns.Call(QuestUtils_IsQuestBonusObjective, id), "boolean") and not Plain(ns.Call(C_QuestLog.IsThreatQuest, id), "boolean") then
		return nil
	end
	return id
end

-- The quests that may want an area: the hovered pin's, the followed one's (nil, nil: none; the frame hides).
local function Candidates()
	local hoverData = hoverPin and (hoverPin.passData or hoverPin.data)
	local hover = hoverPin and hoverPin:IsVisible() and hoverData and hoverData.logQuest or nil
	local target = Nav.GetTarget and Nav.GetTarget()
	local follow = type(target) == "table" and (target.logQuest or target.questFollow) or nil
	return hover, follow
end

-- The two quests drawn now (nil, nil: none, for the moment: the super-track or the map may change).
local function Wanted(hover, follow, own)
	hover, follow = AreaQuest(hover, own), AreaQuest(follow, own)
	-- (2026-11-20: a quest the objectives' icons mark on the map has them instead of the area, QuestObjectives.lua)
	local QO = ns.QuestObjectives
	if QO and QO.ReplacesArea then
		if QO.ReplacesArea(hover) then hover = nil end
		if QO.ReplacesArea(follow) then follow = nil end
	end
	if follow == hover then follow = nil end
	return hover, follow
end

local function Clear(self)
	if self.map then self:DrawNone() end
	self.map, self.scale, self.hover, self.follow = nil, nil, nil, nil
end

-- The own view's frame: its map is the hovered quest's zone, else the followed one's; hung between world anchors at that
-- zone's corners (OpenMapAPI.WorldFromMap: the stitched world). The map, or nil (off the stitched world: nothing drawn).
local function OwnMap(self, hover, follow)
	local zone
	if hover then local hoverData = hoverPin and (hoverPin.passData or hoverPin.data) zone = hoverData and Plain(hoverData.zone, "number") end
	if not zone and follow then
		local target = Nav.GetTarget and Nav.GetTarget()
		zone = type(target) == "table" and Plain(target.mapID, "number") or nil
	end
	if not zone then return nil end
	if zone == self.anchoredMap and self.a1 and self.a2 then return zone end
	local api = rawget(_G, "OpenMapAPI")
	local Surface = ns.MapSurface
	if not (type(api) == "table" and type(api.WorldFromMap) == "function" and Surface and Surface.WorldAnchor) then return nil end
	local ok0, u0, v0 = pcall(api.WorldFromMap, zone, 0, 0)
	local ok1, u1, v1 = pcall(api.WorldFromMap, zone, 1, 1)
	if not (ok0 and ok1 and Surface.Finite(u0) and Surface.Finite(v0) and Surface.Finite(u1) and Surface.Finite(v1)) then return nil end
	self.a1 = Surface.WorldAnchor(self.a1, u0, v0)
	self.a2 = Surface.WorldAnchor(self.a2, u1, v1)
	if not (self.a1 and self.a2) then self.anchoredMap = nil return nil end
	self:ClearAllPoints()
	self:SetPoint("TOPLEFT", self.a1, "CENTER")
	self:SetPoint("BOTTOMRIGHT", self.a2, "CENTER")
	self.anchoredMap = zone
	return zone
end

local GuardedWake -- (below)
-- Every frame while shown (nothing is made here: no table, closure or string).
local function UpdateArea(self)
	local hover, follow = Candidates()
	if not (hover or follow) then
		Clear(self)
		self:Hide()
		return
	end
	-- (the own view came or went - a first opening, a dungeon's map and back: the other frame takes over)
	if (self.own or false) ~= OwnView() then
		Clear(self)
		self:Hide()
		if GuardedWake then GuardedWake() end
		return
	end
	hover, follow = Wanted(hover, follow, self.own)
	local host = WorldMapFrame and Plain(WorldMapFrame:GetMapID(), "number")
	if self.own then
		host = (hover or follow) and OwnMap(self, hover, follow) or nil
		-- (one zone drawn: a followed quest of another zone than the hovered one waits for the pointer to leave)
		if hover and follow and Nav.GetTarget then
			local target = Nav.GetTarget()
			if not (type(target) == "table" and Plain(target.mapID, "number") == host) then follow = nil end
		end
	end
	local kind = host and MapType(host)
	if not (hover or follow) or not (kind and kind >= ZONE) or (GetCVarBool and not GetCVarBool("questPOI")) then
		-- (Blizzard's own draws it, or a continent or the world underneath, or the map's Quest Objectives off: no area
		-- of ours, as Blizzard's)
		Clear(self)
		return
	end
	-- (drawn again for a new scale too: Blizzard's own redraws on each, QuestBlobPinMixin:OnCanvasScaleChanged)
	local scale = ns.MapSurface.Scale()
	if host == self.map and scale == self.scale and hover == self.hover and follow == self.follow then return end
	self.map, self.scale, self.hover, self.follow = host, scale, hover, follow
	self:DrawNone()
	-- taint: allowed - our own area frame's map (a QuestPOIFrame of ours, FrameAPIBlob SetMapID), never WorldMapFrame's
	self:SetMapID(host)
	if follow then self:DrawBlob(follow, true) end
	if hover then self:DrawBlob(hover, true) end
end
local GuardedUpdateArea = Guard(UpdateArea)

local function Area()
	if OwnView() then
		if ownArea ~= nil then return ownArea or nil end
	elseif area ~= nil then return area or nil end
	local own = OwnView()
	local canvas = WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child
	local parent = own and ns.MapSurface.holder or canvas
	if not parent then return nil end
	local ok, frame = pcall(CreateFrame, "QuestPOIFrame", nil, parent)
	if not (ok and frame and frame.DrawBlob) then
		if own then ownArea = false else area = false end
		return nil
	end
	-- (Blizzard's files, no filter argument: crash-log-filedata, mapunify.lua checks)
	frame:SetFillTexture(AREA_FILL)
	frame:SetBorderTexture(AREA_BORDER)
	frame:SetFillAlpha(128)
	frame:SetBorderAlpha(192)
	frame:SetBorderScalar(1.0)
	if not own then frame:SetAllPoints(canvas) end -- (the own view's: between its world anchors, OwnMap)
	frame:EnableMouse(false)
	frame:Hide()
	frame:SetScript("OnUpdate", GuardedUpdateArea)
	frame.own = own or nil
	if own then ownArea = frame else area = frame end
	return frame
end

-- Something may want an area: the frame (made the first time) at Blizzard's quest-area level, shown and drawn now.
local function Wake()
	if not (WorldMapFrame and WorldMapFrame:IsShown()) then return end
	local hover, follow = Candidates()
	if not (hover or follow) then return end
	local frame = Area()
	if not frame then return end
	-- (the other mode's frame, if one was made: hidden)
	local other = frame.own and area or ownArea
	if other and other:IsShown() then Clear(other) other:Hide() end
	local level
	if frame.own then
		level = ns.MapSurface.holder:GetFrameLevel() -- (under our pins: their levels are their own, far above the holder)
	else
		-- (read each time: SpookieUI Map adds its levels when it builds, after ours may have been made)
		local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
		level = levels and Plain(ns.Call(levels.GetValidFrameLevel, levels, "PIN_FRAME_LEVEL_QUEST_BLOB"), "number")
	end
	if level and frame:GetFrameLevel() ~= level then frame:SetFrameLevel(level) end
	frame:Show()
	UpdateArea(frame)
end
GuardedWake = Guard(Wake)

-- NavigationMap.lua's pins: the pin under the pointer (nil: it left).
function Nav.PinHover(pin)
	hoverPin = pin
	if pin and (pin.passData or pin.data or {}).logQuest then GuardedWake() end
end
Nav.OnTarget(GuardedWake)
Nav.OnMapShow(GuardedWake)

-- After the player's click on Blizzard's own pin under ours (2026-11-19; NavigationMap.lua PassUpdate): the quest it
-- selected is the hovered pin's. The map glides to it (the user: the view moves there smoothly), and the arrow points
-- at it when QuestFollow.lua does not already (Follow the tracked quest off): a click on a quest guides as it did. A
-- selection cleared by that click (the quest was the selected one) leaves both alone. Nothing of Blizzard's is called.
-- 0.99.181 (one ring): on the map underneath the click is on Blizzard's ring itself, ours unseen under it; the quest
-- it selected is the one whose ring is under the pointer, and its pin of ours (with the place) is in the drawn lists.
local function OurQuest(id)
	for _, list in pairs(cache) do
		for _, q in ipairs(list) do if q.logQuest == id and q.place then return q end end
	end
end

local ringData -- the quest of the ring under the pointer as the super-track changed (read then: the change drops the lists)
local function PassedClick()
	local selected = Plain(ns.Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
	local fromRing = ringData
	ringData = nil
	if not selected then return end
	local pin = hoverPin
	local data = pin and pin.toBlizzard and pin:IsVisible() and (pin.passData or pin.data)
	if not (data and data.logQuest == selected and data.place) then data = fromRing end
	if not (data and data.logQuest and data.place) then return end
	if selected ~= data.logQuest then return end
	if ns.MapFind and ns.MapFind.Glide then ns.MapFind.Glide(data.place, data.zone) end
	local follow = ns.QuestFollow
	if not (follow and follow.On and follow.On()) then Nav.SetTarget(data.place) end
end
local GuardedPassedClick = Guard(PassedClick)
function PassedClickSoon()
	local ring = Nav.BlizzardRingUnder and Nav.BlizzardRingUnder()
	local id = ring and Plain(rawget(ring, "questID"), "number")
	ringData = id and OurQuest(id) or nil
	C_Timer.After(0, GuardedPassedClick)
end

-- docs/harness/mapunify.lua
LQ.AreaForTest = function() return area or nil, Wake, ownArea or nil end
LQ.ProviderForTest = Provider
LQ.Forget = function()
	wipe(cache) wipe(zonesOf) wipe(mapTypes) wipe(missing)
	hoverPin, quantizer, verifyArmed = nil, nil, false
	wipe(verifyMaps)
	if events then events:UnregisterAllEvents() events = nil end
end
