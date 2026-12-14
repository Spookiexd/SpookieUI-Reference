-- Quality of life > Quests > Quest log > Show the quest you track: a quest you start following (super-track) while the
-- world map is open - clicked on the map, in the objective tracker, on SpookieUI's pins - opens that quest's zone in
-- the quest list beside the map, folds the other zones and scrolls the list there in a short glide, with a short glow
-- on the quest (the user, 2026-12-03: "..."; 0.99.366, the same day after a second try:
-- "when I track a new quest, on the map or in quest objectives, the map moves; the other zones should fold, the one I
-- picked open, and the list should scroll there nicely, animated").
--
-- Facts (Blizzard's source for client 1.60.1; Camelot loads Mainline's QuestMapFrame.lua):
--   * POIButtonMixin:OnClick (Blizzard_POIButton/POIButton.lua) and the objective tracker's click watch the quest and
--     call C_SuperTrack.SetSuperTrackedQuestID: the pick shows here as SUPER_TRACKING_CHANGED. SpookieUI never sets the
--     super-track itself (Modules/Guide/QuestFollow.lua); its quest pins hand their click to Blizzard's pin.
--   * The list is QuestScrollFrame (QuestLogScrollFrameMixin). Blizzard's own hover callout (OnMapCanvasPinEnter, only
--     with the scrollToLogQuest CVar) expands the quest's header and scrolls with ScrollToQuest: the same two steps.
--   * ExpandQuestHeader / CollapseQuestHeader are plain game calls; the game answers with QUEST_LOG_UPDATE and
--     QuestMapFrame_OnEvent redraws the list itself (QuestMapFrame_DoFullUpdate).
--   * Accepting a quest can super-track it by itself (Blizzard_QuestSuperTracking's CheckAutoSuperTrackQuest), before or
--     after QUEST_ACCEPTED: the decision waits a frame and leaves a pick within 0.5 s of an accept alone.
--
-- 0.99.366 (0.99.352 reacted only when the cursor was over the map's canvas, and jumped when headers changed):
--   * any new super-track counts, except one made in the list itself (the cursor over it: the list is already there)
--     and Blizzard's automatic one on accepting a quest;
--   * a pick while the map is closed is kept and shown when the map next opens, if it is still the followed quest;
--   * the list always glides to the quest (0.3 s, smoothstep), also after the game redrew it for the folds;
--   * never in combat (a quest-log change from addon code in a fight breaks the tracker's next redraw, OpenMap #295);
--   * each pick and what came of it is kept (the last 20) for SpookieProbe's report: SpookieUI_ProbeFacts().questFocus.
-- 0.99.380 (reports 20261204-052419 / 052436: "..."): a quest leaving the log
-- (abandoned, turned in) makes the game follow another quest by itself, and that counted as a pick: the other zones
-- folded and the list glided away from where you were. A new super-track within LEFT_GAP of a quest leaving the log is
-- the game's own, and is left alone, like the one on accepting a quest.
-- How it stays smooth: only the headers that must change are touched, all in one go (the game redraws once); the glide
-- waits for that redraw; nothing while the list is filtered by its search box or a quest's details are open.
-- No Blizzard function is called and no Blizzard frame is written to except the list's scroll offset (the widget's
-- SetVerticalScroll, what ScrollToQuest itself uses); the glow is a texture of our own laid over the row.
-- Off = free: the events are registered only while the row is on; the map's OnShow hook is set on the first use and
-- returns at once while off.

local _, ns = ...

local Guard = ns.Guard("quest focus")
local Plain = ns.Plain

local QF = {}
ns.QuestFocus = QF

local on = false
local events = CreateFrame("Frame")
local watcher -- our frame for the wait and the glide (OnUpdate only while busy)
local job     -- { quest, header, changed, updated, waited, from, to, t, source }
local glow    -- the row's glow (our own frame, over Blizzard's row)
local pending -- a quest picked while the map was closed: shown when it opens
local acceptedAt = -10
local mapHooked = false
local GLIDE = 0.3
local WAIT = 1.0 -- seconds to wait for the redraw before giving up
local ACCEPT_GAP = 0.5
local leftAt = -10 -- GetTime() of the last quest that left the log (QUEST_REMOVED, QUEST_TURNED_IN)
local LEFT_GAP = 1.5

-- The picks and what came of them, newest last (SpookieProbe's report)
local facts = {}
local function Note(quest, source, result)
	facts[#facts + 1] = { at = date("%H:%M:%S"), quest = quest, source = source, result = result }
	if #facts > 20 then table.remove(facts, 1) end
end

local function List() return rawget(_G, "QuestScrollFrame") end

local function MapOpen()
	local map = rawget(_G, "WorldMapFrame")
	return map and map:IsShown()
end

local function OverMap()
	local map = rawget(_G, "WorldMapFrame")
	local canvas = map and map.ScrollContainer
	return canvas and canvas:IsMouseOver() or false
end

local function OverList()
	local list = List()
	return list and list:IsVisible() and list:IsMouseOver() or false
end

-- The list as it shows now: visible, not filtered by a search, no quest's details over it.
local function ListShown()
	local list = List()
	if not (list and list:IsVisible()) then return false end
	local box = list.SearchBox
	local text = box and box.GetText and Plain(box:GetText(), "string")
	if text and text ~= "" then return false end
	return true
end

local function Info(index)
	local info = C_QuestLog.GetInfo(index)
	return type(info) == "table" and info or nil
end

-- Open the quest's header, fold every other one: only the ones that must change. True when any changed.
local function FoldOthers(quest)
	local headerIndex = Plain(C_QuestLog.GetHeaderIndexForQuest(quest), "number")
	local target = headerIndex and Info(headerIndex)
	if not (target and target.isHeader) then return nil end
	local title = target.title
	local changed = false
	local i, guard = 1, 0
	while i <= (Plain(C_QuestLog.GetNumQuestLogEntries(), "number") or 0) and guard < 200 do
		guard = guard + 1
		local info = Info(i)
		if info and info.isHeader then
			local want = info.title == title
			if want and info.isCollapsed then ExpandQuestHeader(i) changed = true
			elseif not want and not info.isCollapsed then CollapseQuestHeader(i) changed = true end
		end
		i = i + 1
	end
	return changed, title
end

-- The quest's row and its header's row in the list, as drawn now.
local function Rows(quest, headerTitle)
	local list = List()
	local row
	if list and list.titleFramePool then
		for frame in list.titleFramePool:EnumerateActive() do
			if frame.questID == quest then row = frame break end
		end
	end
	local header
	for _, key in ipairs({ "headerFramePool", "campaignHeaderFramePool", "campaignHeaderMinimalFramePool", "covenantCallingsHeaderFramePool" }) do
		local pool = list and list[key]
		if pool and not header then
			for frame in pool:EnumerateActive() do
				local index = frame.questLogIndex
				local info = index and Info(index)
				if info and info.title == headerTitle then header = frame break end
			end
		end
	end
	return row, header
end

-- Where the list must stand so the header and the quest show (ScrollToQuest's rule: the header with the quest when they
-- fit, else the quest alone). nil: nothing to do / not drawn yet.
local function TargetOffset(row, header)
	local list = List()
	local top, bottom = row and Plain(row:GetTop(), "number"), row and Plain(row:GetBottom(), "number")
	local listTop, listBottom = Plain(list:GetTop(), "number"), Plain(list:GetBottom(), "number")
	if not (top and bottom and listTop and listBottom) then return nil end
	local range = Plain(list:GetVerticalScrollRange(), "number") or 0
	local offset = Plain(list:GetVerticalScroll(), "number") or 0
	if range <= 0 then return offset end
	local sectionTop, sectionBottom = top, bottom
	local headerTop = header and Plain(header:GetTop(), "number")
	if headerTop and headerTop - bottom < listTop - listBottom then sectionTop = headerTop end
	if sectionTop > listTop then return math.max(0, offset - (sectionTop - listTop)) end
	if sectionBottom < listBottom then return math.min(range, offset + (listBottom - sectionBottom)) end
	return offset
end

local function Glow(row)
	if not glow then
		glow = CreateFrame("Frame", nil, UIParent)

		local tex = glow:CreateTexture(nil, "OVERLAY")
		tex:SetAllPoints()
		tex:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(1, 0.82, 0.2)
		local anim = glow:CreateAnimationGroup()
		local fadeIn = anim:CreateAnimation("Alpha")
		fadeIn:SetFromAlpha(0) fadeIn:SetToAlpha(0.9) fadeIn:SetDuration(0.15) fadeIn:SetOrder(1)
		local fadeOut = anim:CreateAnimation("Alpha")
		fadeOut:SetFromAlpha(0.9) fadeOut:SetToAlpha(0) fadeOut:SetDuration(0.9) fadeOut:SetStartDelay(0.3) fadeOut:SetOrder(2)
		anim:SetScript("OnFinished", function() glow:Hide() end)
		glow.anim = anim
	end
	-- on the row itself (our frame, Blizzard's row its parent): it scrolls and clips with the list
	glow:SetParent(row)
	glow:SetFrameLevel(row:GetFrameLevel() + 5)
	glow:ClearAllPoints()
	glow:SetPoint("TOPLEFT", row, "TOPLEFT", -2, 1)
	glow:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 2, -1)
	glow:SetAlpha(0)
	glow:Show()
	glow.anim:Stop()
	glow.anim:Play()
end

local function Stop(result)
	if job and result then Note(job.quest, job.source, result) end
	job = nil
	if watcher then watcher:SetScript("OnUpdate", nil) end
	events:UnregisterEvent("QUEST_LOG_UPDATE")
end

local function SetScroll(value)
	local list = List()
	if InCombatLockdown() and list:IsProtected() then return end
	list:SetVerticalScroll(value)
end

local function Smooth(p) return p * p * (3 - 2 * p) end

local function Tick(_, elapsed)
	local j = job
	if not j then return Stop() end
	if not (MapOpen() and ListShown()) then return Stop("list closed or filtered meanwhile") end
	if j.from then -- the glide
		j.t = j.t + elapsed
		local p = math.min(1, j.t / GLIDE)
		SetScroll(j.from + (j.to - j.from) * Smooth(p))
		if p >= 1 then
			local row = Rows(j.quest, j.header)
			if row then Glow(row) end
			Stop(j.changed and "shown (folded, glided)" or "shown (glided)")
		end
		return
	end
	j.waited = j.waited + elapsed
	if j.waited > WAIT then return Stop(j.changed and not j.updated and "no redraw after the folds" or "row not drawn") end
	if j.changed and not j.updated then return end -- the game's redraw first
	local row, header = Rows(j.quest, j.header)
	if not row then return end
	local target = TargetOffset(row, header)
	if not target then return end
	local now = Plain(List():GetVerticalScroll(), "number") or 0
	if math.abs(target - now) < 1 then
		SetScroll(target)
		Glow(row)
		return Stop(j.changed and "shown (folded, in view)" or "shown (in view)")
	end
	j.from, j.to, j.t = now, target, 0
end

local function Focus(quest, source)
	if InCombatLockdown() then return Note(quest, source, "in combat: left as it is") end
	if not MapOpen() then return Note(quest, source, "map closed") end
	if not ListShown() then return Note(quest, source, "list hidden, filtered or showing details") end
	local changed, header = FoldOthers(quest)
	if not header then return Note(quest, source, "no header for the quest") end
	if job then Stop("replaced by a newer pick") end
	job = { quest = quest, header = header, changed = changed, updated = false, waited = 0, source = source }
	if changed then events:RegisterEvent("QUEST_LOG_UPDATE") end
	if not watcher then watcher = CreateFrame("Frame") end
	watcher:SetScript("OnUpdate", Guard(Tick))
end

local function Followed()
	return C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and Plain(C_SuperTrack.GetSuperTrackedQuestID(), "number") or nil
end

-- A pick, decided a frame later (an automatic super-track's QUEST_ACCEPTED may come right after it)
local function Decide(quest, source)
	if not on or Followed() ~= quest then return end
	if GetTime() - acceptedAt < ACCEPT_GAP then return Note(quest, source, "accepted quest (the game's own pick)") end
	if GetTime() - leftAt < LEFT_GAP then return Note(quest, source, "a quest left the log (the game's own pick)") end
	if not MapOpen() then
		pending = quest
		return Note(quest, source, "map closed: shown when it opens")
	end
	Focus(quest, source)
end

-- The map opening: a quest picked while it was closed, if it is still the followed one (a frame later: the list is
-- laid out with the map)
local function MapShown()
	if not (on and pending) then return end
	local quest = pending
	pending = nil
	C_Timer.After(0.05, Guard(function()
		if Followed() == quest then Focus(quest, "map opened") end
	end))
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "QUEST_LOG_UPDATE" then
		if job then job.updated = true end
		return
	end
	if event == "QUEST_ACCEPTED" then
		acceptedAt = GetTime()
		return
	end
	if event == "QUEST_REMOVED" or event == "QUEST_TURNED_IN" then
		leftAt = GetTime()
		-- (a fold or a glide under way for a pick made just before is dropped too: the list is the player's)
		if job then Stop("a quest left the log meanwhile") end
		pending = nil
		return
	end
	-- SUPER_TRACKING_CHANGED: a quest picked
	if not on then return end
	local quest = Followed()
	if not quest or quest == 0 then pending = nil return end
	if not Plain(C_QuestLog.GetLogIndexForQuestID(quest), "number") then return Note(quest, "?", "not in the log") end
	if OverList() then return Note(quest, "list", "picked in the list itself") end
	local source = OverMap() and "map" or "elsewhere"
	C_Timer.After(0, Guard(function() Decide(quest, source) end))
end))

-- Modules/QoL/Quests.lua Refresh
function QF.Refresh(settings)
	local wanted = settings and settings.mapFocus == true or false
	if wanted == on then return end
	on = wanted
	if on then
		events:RegisterEvent("SUPER_TRACKING_CHANGED")
		events:RegisterEvent("QUEST_ACCEPTED")
		events:RegisterEvent("QUEST_REMOVED")
		events:RegisterEvent("QUEST_TURNED_IN")
		local map = rawget(_G, "WorldMapFrame")
		if not mapHooked and map then
			mapHooked = true
			map:HookScript("OnShow", Guard(MapShown))
		end
	else
		events:UnregisterEvent("SUPER_TRACKING_CHANGED")
		events:UnregisterEvent("QUEST_ACCEPTED")
		events:UnregisterEvent("QUEST_REMOVED")
		events:UnregisterEvent("QUEST_TURNED_IN")
		pending = nil
		Stop()
	end
end

-- For the self-test, the harness and SpookieProbe's report
function QF.StateForTest() return { on = on, busy = job ~= nil, pending = pending } end
function QF.Facts()
	local copy = {}
	for i, f in ipairs(facts) do copy[i] = { at = f.at, quest = f.quest, source = f.source, result = f.result } end
	return copy
end
QF.Focus = Focus -- the self-test's direct way in (a quest of the log, the map open)
