-- Guide > Dungeon runs: Share all (wave 5, docs/mockups/wave5.html section 7, spec "Quests: share" and Data plan 4).
-- Shares the dungeon's quests from your log with your party one at a time: QuestLogPushQuest(log index of the quest) -
-- Blizzard's own QuestUtil.ShareQuest, no SetSelectedQuest - then waits for every member's answer (the
-- ERR_QUEST_PUSH_*_S lines in CHAT_MSG_SYSTEM / UI_INFO_MESSAGE / UI_ERROR_MESSAGE, each secret-checked), asks a busy
-- member once more after a pause, and waits out combat. Also: how many of the party have a quest
-- (C_QuestLog.IsUnitOnQuest per party unit).
--
-- QuestLogPushQuest is NOT protected on Forever (measured 2026-10-19, SpookieProbe BetaCheck on build 1.60.1.70450: one
-- call, pcall(QuestLogPushQuest, 0) at login, made once per build and cached - the three saves of report
-- 20261019-071759 copy that one answer: share = "free", no ADDON_ACTION_FORBIDDEN / BLOCKED). Index 0 rules out
-- protection only, not that a push from a timer (no hardware event) reaches the party: Share.Facts counts the real
-- pushes from the click and from timers and how many of each were heard, for /spookie probe runs and
-- SpookieUI_ProbeFacts, until the first real shares answer it. Until
-- 0.94.1 this file assumed it was (decision 2026-10-07, from classicuiforever) and kept a mode machine (blocked / press
-- / auto), the /spookie shareprobe test and a disabled button with a guide; all of that went in 0.94.2 (workarounds
-- audit 2026-10-18, entry 2). A click now starts a plain queue: the first quest goes inside the click, the rest from
-- timers. The queue stays because of the pacing the game needs: a member sees one share dialog at a time (a second
-- push while it is up answers "busy"), so each quest waits for every member's answer (or ANSWER_WAIT), a busy member
-- gets the quest once more after BUSY_RETRY, and NEXT_GAP lies between two quests.
--
-- The panel builder (DungeonsFinder.lua's readiness strip and quest cards) calls: Share.ButtonState(dungeon),
-- Share.Press(dungeon) from the button's OnClick, Share.PartyCount(questID), Share.WhoIsOn(questID), Share.Busy(),
-- Share.Sharing(questID), and Share.OnChange(fn) to redraw.

local _, ns = ...

local Share = {}
ns.DungeonShare = Share

local Guard = ns.Guard("share quests")

local ANSWER_WAIT = 20  -- seconds a quest waits for every member's answer, then the next one goes
local BUSY_RETRY = 3    -- seconds before a busy member gets the quest again (once per quest)
local NEXT_GAP = 0.6    -- seconds between two quests
-- Seconds after a push by which the game has said who it went to: "Sharing quest with X..." for each member who got
-- the dialog, a refusal line for each who could not take it. A member who said nothing by then (out of reach, loading,
-- offline between roster updates) is not waited for - once anything at all was heard for the push (report
-- 20261207-075341: My Character "already on that quest", the third member silent, every quest waited the whole 20 s).
local SETTLE = 4
Share.ANSWER_WAIT, Share.BUSY_RETRY, Share.NEXT_GAP, Share.SETTLE = ANSWER_WAIT, BUSY_RETRY, NEXT_GAP, SETTLE

local listeners = {}
local queue -- { key, quests = { id, ... }, index, push = { quest, at, heard, expected, answered }, ... }
local finished = {} -- dungeon key -> { [member name] = true }: who was in the group when a queue ran to its end
-- This session's lasting answers per quest and member: told[questID][name] = kind (ACCEPTED, ONQUEST, ALREADY_DONE and
-- the refusals that do not pass - class, race, level, ...). C_QuestLog.IsUnitOnQuest said 0 of 2 for a quest the member
-- answered "already on that quest" (report 20261207-075341), so a second press pushed it again first.
local told = {}
local LASTING = { ACCEPTED = true, ONQUEST = true, ALREADY_DONE = true, CLASS = true, RACE = true, LOW_LEVEL = true,
	HIGH_LEVEL = true, LOW_FACTION = true, HIGH_FACTION = true, PREREQUISITE = true, EXPANSION = true, INVALID = true,
	NOT_GARRISON_OWNER = true, NEW_PLAYER_EXPERIENCE = true, DIFFERENT_SERVER_DAILY = true, WRONG_FACTION = true,
	WRONG_COVENANT = true }
local HAS = { ACCEPTED = true, ONQUEST = true }
local preview -- a stand-in group for the self-test and the panel's preview: { members = { names }, onQuest = { [id] = n } }
-- This session's real pushes (a stand-in's fake ones are not counted): from the click or from a timer, and how many of
-- each were heard (any answer about the push). Four counters, nothing per push kept (reviewer 2026-10-19).
local facts = { clickPushes = 0, clickHeard = 0, timerPushes = 0, timerHeard = 0 }
-- One timer token counter for the whole file: a timer of an old queue (or of a stand-in's fake answers) never matches a
-- new queue's token.
local tokenSeq = 0
local function NextToken()
	tokenSeq = tokenSeq + 1
	return tokenSeq
end

local IsPlain = ns.IsPlain

local function Settings() return ns.DungeonRuns and ns.DungeonRuns.Settings() end
local function On(option) return ns.DungeonRuns and ns.DungeonRuns.Option(option) or false end

local function Fire()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
end

-- fn() runs after every change of the queue or of what the party has.
function Share.OnChange(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

--------------------------------------------------------------------------------
-- The party
--------------------------------------------------------------------------------

local function PlainName(unit)
	local name = UnitName(unit)
	if not IsPlain(name) or type(name) ~= "string" or name == "" then return nil end
	return name
end

-- The other party members: { { unit, name }, ... } (a raid counts its own sub-group's party units, as sharing does).
local function Members()
	local out = {}
	if preview then
		for index, name in ipairs(preview.members or {}) do out[#out + 1] = { unit = "party" .. index, name = name } end
		return out
	end
	if not (IsInGroup and IsInGroup()) then return out end
	for i = 1, 4 do
		local unit = "party" .. i
		local okExists, exists = pcall(UnitExists, unit)
		-- An offline member gets no share and says nothing: not one of the members a share waits for.
		local okOn, online = true, true
		if UnitIsConnected then okOn, online = pcall(UnitIsConnected, unit) end
		local offline = okOn and IsPlain(online) and online == false
		if okExists and IsPlain(exists) and exists and not offline then out[#out + 1] = { unit = unit, name = PlainName(unit) } end
	end
	return out
end
Share.Members = Members

local function InGroup() return #Members() > 0 end

-- How many of the party have the quest: onQuest, members (others than you). nil when solo or Who is on it is off.
function Share.PartyCount(questID)
	if not On("partyCount") or type(questID) ~= "number" then return nil end
	local members = Members()
	if #members == 0 then return nil end
	if preview then return math.min(#members, (preview.onQuest or {})[questID] or 0), #members end
	local count = 0
	local answers = told[questID] or {}
	for _, member in ipairs(members) do
		local ok, on = pcall(C_QuestLog.IsUnitOnQuest, member.unit, questID)
		if (ok and IsPlain(on) and on) or (member.name and HAS[answers[member.name]]) then count = count + 1 end
	end
	return count, #members
end

-- The tooltip's list: { { name, class, on = bool } } (names the client keeps secret are left out).
function Share.WhoIsOn(questID)
	local out = {}
	if type(questID) ~= "number" then return out end
	for index, member in ipairs(Members()) do
		if member.name then
			local on
			if preview then
				on = index <= ((preview.onQuest or {})[questID] or 0)
			else
				local ok, value = pcall(C_QuestLog.IsUnitOnQuest, member.unit, questID)
				on = (ok and IsPlain(value) and value) or HAS[(told[questID] or {})[member.name]] or false
			end
			local class
			if not preview then
				local _, token = UnitClass(member.unit)
				if IsPlain(token) then class = token end
			end
			out[#out + 1] = { name = member.name, class = class, on = on }
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- What to share
--------------------------------------------------------------------------------

local function DungeonOf(dungeon)
	if type(dungeon) == "table" then return dungeon end
	if type(dungeon) == "string" and ns.DungeonGuide and ns.DungeonGuide.All then
		for _, d in ipairs(ns.DungeonGuide.All()) do if d.key == dungeon then return d end end
	end
	return nil
end

local function QuestIDOf(key)
	if ns.DungeonGuide and ns.DungeonGuide.QuestID then return ns.DungeonGuide.QuestID(key) end
	return type(key) == "number" and key or nil
end

local function InLog(questID)
	if preview then return true end
	local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, questID)
	return ok and IsPlain(index) and type(index) == "number" and index > 0 and index or nil
end

local function Pushable(questID)
	if preview then return true end
	if not (C_QuestLog and C_QuestLog.IsPushableQuest) then return true end
	local ok, pushable = pcall(C_QuestLog.IsPushableQuest, questID)
	return ok and IsPlain(pushable) and pushable and true or false
end

-- The dungeon's quests in your log that can be shared and that not everyone has: { questID, ... }.
function Share.Candidates(dungeon)
	local d = DungeonOf(dungeon)
	local out, seen = {}, {}
	if not d then return out end
	local members = #Members()
	for _, key in ipairs(d.quests or {}) do
		local id = QuestIDOf(key)
		if type(id) == "number" and not seen[id] and InLog(id) and Pushable(id) then
			seen[id] = true
			local on = Share.PartyCount(id)
			if (on == nil or on < members) and not Share.AllAnswered(id) then out[#out + 1] = id end
		end
	end
	return out
end

-- Every member the client names has given this quest a lasting answer this session (has it, has done it, cannot take
-- it): sharing it again changes nothing.
function Share.AllAnswered(questID)
	local answers = told[questID]
	if not answers then return false end
	local any = false
	for _, member in ipairs(Members()) do
		if not (member.name and answers[member.name]) then return false end
		any = true
	end
	return any
end

--------------------------------------------------------------------------------
-- The queue
--------------------------------------------------------------------------------

local function Remaining()
	if not queue then return 0 end
	return math.max(0, #queue.quests - queue.index + 1)
end

-- A queue is running (sharing, waiting for answers or for combat to end).
function Share.Busy() return queue ~= nil end

-- The quest being shared right now (its card's party cell blinks the wait dot), or nil.
function Share.Sharing(questID)
	local current = queue and queue.push and queue.push.quest
	if questID == nil then return current end
	return current == questID
end

-- The members by name (the ones the client names): who a finished queue went out to.
local function MemberSet()
	local set = {}
	for _, member in ipairs(Members()) do if member.name then set[member.name] = true end end
	return set
end

-- A queue of this dungeon ran to its end with everyone now in the group there (a member who joined since has not had
-- it; one who left changes nothing).
local function SharedWithAll(key)
	local set = finished[key]
	if not set then return false end
	for _, member in ipairs(Members()) do
		if member.name and not set[member.name] then return false end
	end
	return true
end

local function Finish(completed)
	if queue and completed then finished[queue.key] = MemberSet() end
	queue = nil
	Fire()
end

function Share.Stop() Finish(false) end

-- What a share did, for SpookieProbe's reports (SpookieUIShareTrace; report 20261207-071224: "..." - one push per click, "has completed that quest" heard, and the report could not say why the next did
-- not go). The last 40 events: press (the candidates, each with pushable and party count), push, answer (kind, name),
-- advance (why), skip (why), finish.
local function Trace(what, extra)
	local trace = rawget(_G, "SpookieUIShareTrace")
	if type(trace) ~= "table" then trace = { events = {} } rawset(_G, "SpookieUIShareTrace", trace) end
	local e = { at = date("%H:%M:%S"), what = what, index = queue and queue.index or false, of = queue and #queue.quests or false }
	for k, v in pairs(extra or {}) do e[k] = v end
	table.insert(trace.events, e)
	while #trace.events > 40 do table.remove(trace.events, 1) end
end

local Step -- below

local function After(seconds, fn)
	local token = queue and queue.token
	C_Timer.After(seconds, Guard(function()
		if queue and queue.token == token then fn() end
	end))
end

local function Advance(why)
	if not queue then return end
	Trace("advance", { why = why or "answered" })
	queue.index = queue.index + 1
	queue.push = nil
	queue.token = NextToken()
	if queue.index > #queue.quests then Finish(true) return end
	local gap = queue.retryNext and BUSY_RETRY or NEXT_GAP
	queue.retryNext = false
	Fire()
	After(gap, Step)
end

-- Every member has answered (or the quest waited long enough): the next one. Once settled (SETTLE after the push, with
-- something heard), only the members the game said it shared with are waited for.
local function CheckDone()
	local push = queue and queue.push
	if not push then return end
	local answered = 0
	for _ in pairs(push.answered) do answered = answered + 1 end
	if answered >= push.expected then Advance() return end
	if push.settled and push.heard then
		for name in pairs(push.sharing) do
			if not push.answered[name] then return end
		end
		Advance("the rest said nothing")
	end
end

-- A preview's push: fake answers a moment later (accepted, one busy then accepted).
local function FakePush()
	After(0.2, function() Share.Answer("SUCCESS", "Stand-in") end)
	for index, member in ipairs(Members()) do
		After(0.3 + index * 0.1, function() Share.Answer("ACCEPTED", member.name or ("Member " .. index)) end)
	end
end

local function Push(questID, fromClick)
	local logIndex = InLog(questID)
	if not logIndex then return false end
	queue.token = NextToken()
	queue.push = { quest = questID, at = GetTime(), fromClick = fromClick and true or false, heard = false, expected = #Members(), answered = {}, sharing = {} }
	local push = queue.push
	if preview then
		FakePush()
	else
		local ok, err = pcall(QuestLogPushQuest, logIndex)
		if not ok then
			-- An error from the call itself: this quest is skipped.
			ns.Print("sharing " .. tostring(questID) .. " failed: " .. tostring(err))
			Advance("push failed")
			return true
		end
		local kind = push.fromClick and "click" or "timer"
		facts[kind .. "Pushes"] = facts[kind .. "Pushes"] + 1
	end
	Trace("push", { quest = questID, expected = push.expected, click = fromClick and true or false })
	After(SETTLE, function()
		if queue.push == push then
			push.settled = true
			CheckDone()
		end
	end)
	After(ANSWER_WAIT, function()
		if queue.push == push then Advance("no answer in time") end
	end)
	Fire()
	return true
end

-- The next quest of the queue: fromClick for the click's first one, then from timers. Combat pauses it.
function Step(fromClick)
	if not queue then return end
	if InCombatLockdown() then
		queue.combat = true
		Fire()
		return
	end
	queue.combat = false
	-- Quests that left the log (or can no longer be shared) are skipped.
	while queue.index <= #queue.quests and not (InLog(queue.quests[queue.index]) and Pushable(queue.quests[queue.index])) do
		Trace("skip", { quest = queue.quests[queue.index], inLog = InLog(queue.quests[queue.index]) and true or false })
		queue.index = queue.index + 1
	end
	if queue.index > #queue.quests then Finish(true) return end
	Push(queue.quests[queue.index], fromClick)
end

-- The share button's click: starts the queue (its first push in this click) or stops this dungeon's running one.
-- Another dungeon's button does nothing while a share runs (it shows disabled, ButtonState). In combat it does nothing.
function Share.Press(dungeon)
	if InCombatLockdown() then return end
	if not On("shareAll") then return end
	local d = DungeonOf(dungeon)
	if queue then
		if d and queue.key == d.key then Share.Stop() end
		return
	end
	if not d or not InGroup() then return end
	local quests = Share.Candidates(d)
	local seen = {}
	for _, key in ipairs(d.quests or {}) do
		local id = QuestIDOf(key)
		if type(id) == "number" and InLog(id) then
			seen[#seen + 1] = ("%d:%s/%s"):format(id, Pushable(id) and "push" or "nopush", tostring(Share.PartyCount(id)))
		end
	end
	Trace("press", { candidates = table.concat(quests, ","), inLog = table.concat(seen, " "), members = #Members() })
	if #quests == 0 then finished[d.key] = MemberSet() Fire() return end
	queue = { key = d.key, name = d.name, quests = quests, index = 1, token = NextToken(), retried = {} }
	finished[d.key] = nil
	Step(true)
end

-- What the button shows for a dungeon: { shown, text, enabled, tip, remaining }.
--   solo or Share all off: shown = false. Running: "Stop". Another dungeon's share running: disabled, its tooltip
--   names that dungeon (one share at a time; its own page stops it). Combat: disabled, "waits". Nothing left:
--   "Shared" (disabled). Else "Share all (N)".
function Share.ButtonState(dungeon)
	local state = { shown = false, text = "Share all", enabled = false }
	if not On("shareAll") or not InGroup() then return state end
	local d = DungeonOf(dungeon)
	if not d then return state end
	state.shown = true
	local combat = InCombatLockdown()
	if queue and queue.key == d.key then
		state.remaining = Remaining()
		if queue.combat and not queue.push then
			state.text = ("Share all (%d)"):format(state.remaining)
			state.tip = "Waits for the fight to end."
		else
			state.text = "Stop"
			state.enabled = not combat
		end
		return state
	end
	if queue then
		state.remaining = #Share.Candidates(d)
		state.text = ("Share all (%d)"):format(state.remaining)
		state.tip = ("Sharing %s's quests now - wait for it to end, or stop it on its page."):format(queue.name or "another dungeon")
		return state
	end
	local count = #Share.Candidates(d)
	state.remaining = count
	if count == 0 then
		state.text = "Shared"
		state.tip = SharedWithAll(d.key) and "Every quest you can share went out." or "Everyone has your quests of this dungeon, or none can be shared."
		return state
	end
	state.text = ("Share all (%d)"):format(count)
	state.enabled = not combat
	state.tip = combat and "Waits for the fight to end." or "Shares your quests of this dungeon with the party, one at a time."
	return state
end

--------------------------------------------------------------------------------
-- Answers
--------------------------------------------------------------------------------

-- ERR_QUEST_PUSH_*_S: kind -> the client's text. Kinds with a name answer for one member.
local ANSWER_KINDS = { "SUCCESS", "ACCEPTED", "DECLINED", "BUSY", "ONQUEST", "ALREADY_DONE", "INVALID", "LOG_FULL", "DEAD",
	"CLASS", "RACE", "LOW_LEVEL", "HIGH_LEVEL", "LOW_FACTION", "HIGH_FACTION", "PREREQUISITE", "EXPANSION",
	"NOT_GARRISON_OWNER", "NEW_PLAYER_EXPERIENCE", "DIFFERENT_SERVER_DAILY", "TOO_FAR", "WRONG_FACTION", "WRONG_COVENANT" }
-- Whole-quest refusals (no name): the quest is skipped.
local QUEST_KINDS = { NOT_ALLOWED = "ERR_QUEST_PUSH_NOT_ALLOWED_S", NOT_DAILY = "ERR_QUEST_PUSH_NOT_DAILY_S",
	NOT_IN_PARTY = "ERR_QUEST_PUSH_NOT_IN_PARTY_S", CROSS_FACTION = "ERR_QUEST_PUSH_CROSS_FACTION_RESTRICTED_S" }

local patterns
local function Patterns()
	if patterns then return patterns end
	patterns = {}
	local Pattern = ns.DungeonRuns and ns.DungeonRuns.Loot.Pattern
	for _, kind in ipairs(ANSWER_KINDS) do
		local text = _G["ERR_QUEST_PUSH_" .. kind .. "_S"]
		local p = Pattern and Pattern(text)
		if p then patterns[#patterns + 1] = { kind = kind, pattern = p } end
	end
	for kind, global in pairs(QUEST_KINDS) do
		local text = _G[global]
		if type(text) == "string" then patterns[#patterns + 1] = { kind = kind, text = text } end
	end
	return patterns
end

-- One answer: kind (ANSWER_KINDS or QUEST_KINDS), the member's name (nil for a whole-quest refusal).
function Share.Answer(kind, name)
	local push = queue and queue.push
	if not push then return end
	if not push.heard and not preview then
		local heard = push.fromClick and "clickHeard" or "timerHeard"
		facts[heard] = facts[heard] + 1
	end
	push.heard = true
	Trace("answer", { kind = kind, name = name or false, quest = push.quest })
	if kind == "SUCCESS" then
		if name then push.sharing[name] = true end
		Fire()
		return
	end
	if QUEST_KINDS[kind] then
		if kind == "NOT_IN_PARTY" then Finish(false) else Advance() end
		return
	end
	local who = name or "?"
	if kind == "BUSY" and not queue.retried[push.quest] then
		-- Busy (another dialog up): the quest goes once more, right after this one and after a pause (BUSY_RETRY).
		-- Members who have it by then answer "already on that quest".
		queue.retried[push.quest] = true
		table.insert(queue.quests, queue.index + 1, push.quest)
		queue.retryNext = true
	end
	push.answered[who] = kind
	if name and LASTING[kind] then
		told[push.quest] = told[push.quest] or {}
		told[push.quest][name] = kind
	end
	Fire()
	CheckDone()
end

local function ReadMessage(message)
	if not IsPlain(message) or type(message) ~= "string" then return end
	if not queue or not queue.push then return end
	for _, entry in ipairs(Patterns()) do
		if entry.pattern then
			local name = message:match(entry.pattern)
			if name then Share.Answer(entry.kind, name) return end
		elseif message == entry.text then
			Share.Answer(entry.kind, nil)
			return
		end
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, a, b)
	if event == "CHAT_MSG_SYSTEM" then
		ReadMessage(a)
	elseif event == "UI_INFO_MESSAGE" or event == "UI_ERROR_MESSAGE" then
		ReadMessage(b)
	elseif event == "PLAYER_REGEN_DISABLED" then
		if queue then
			queue.combat = true
			Fire()
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if queue and queue.combat then
			queue.combat = false
			if not queue.push then Step(false) else Fire() end
		end
	elseif event == "GROUP_ROSTER_UPDATE" then
		-- "Shared" stays per member (SharedWithAll): someone joining sees it again, a roster refresh does not reset it.
		if queue and not InGroup() then Finish(false) end
		Fire()
	elseif event == "QUEST_LOG_UPDATE" or event == "UNIT_QUEST_LOG_CHANGED" then
		Fire()
	end
end))

local EVENTS = { "CHAT_MSG_SYSTEM", "UI_INFO_MESSAGE", "UI_ERROR_MESSAGE", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
	"GROUP_ROSTER_UPDATE", "QUEST_LOG_UPDATE", "UNIT_QUEST_LOG_CHANGED" }

-- Share all and Who is on it show only on the Dungeon quests tab: their events only while one of them and that tab are
-- on (ns.DungeonRuns.ShareOn; plan 2026-10-12 Task 27).
local function Listen(settings)
	local on = (ns.DungeonRuns and ns.DungeonRuns.ShareOn and ns.DungeonRuns.ShareOn(settings)) or false
	events:UnregisterAllEvents()
	if on then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
	return on
end

-- DungeonRunsOptions.lua's Refresh.
function Share.Refresh(settings)
	local on = Listen(settings)
	if queue and not (on and settings.shareAll) then Finish(false) end
	Fire()
end

-- Dungeons.lua's refresh: the Dungeon quests tab may have gone on or off. Nothing redraws unless a queue had to stop
-- (Finish says so).
function Share.Listen()
	local settings = Settings()
	if not settings then return end
	local on = Listen(settings)
	if queue and not (on and settings.shareAll) then Finish(false) end
end

-- A stand-in group (the self-test, the panel's preview hook): { members = { "Grakk", ... }, onQuest = { [id] = n } };
-- nil puts the real party back. While it is on, pushes are faked (no QuestLogPushQuest).
function Share.SetPreview(stand)
	if queue then Finish(false) end
	preview = stand
	for key in pairs(finished) do finished[key] = nil end
	for key in pairs(told) do told[key] = nil end
	Fire()
end
function Share.Preview() return preview end

-- /spookie probe runs: the queue and the party.
function Share.Probe()
	local members = Members()
	local names = {}
	for _, member in ipairs(members) do names[#names + 1] = member.name or "?" end
	ns.Print(("  share: queue %s, party %d (%s)"):format(queue and ("%s %d/%d%s"):format(queue.key, queue.index, #queue.quests,
		queue.combat and " in combat" or "") or "none", #members, table.concat(names, ", ")))
	ns.Print(("  pushes this session: from the click %d (heard %d), from timers %d (heard %d)"):format(facts.clickPushes,
		facts.clickHeard, facts.timerPushes, facts.timerHeard))
	if queue and queue.push then
		local answered = {}
		for name, kind in pairs(queue.push.answered) do answered[#answered + 1] = name .. " " .. kind end
		ns.Print(("  quest %d: heard %s, answers %s"):format(queue.push.quest, tostring(queue.push.heard), table.concat(answered, ", ")))
	end
end

-- This session's push facts (a copy): { clickPushes, clickHeard, timerPushes, timerHeard } - SpookieUI_ProbeFacts.
function Share.Facts()
	return { clickPushes = facts.clickPushes, clickHeard = facts.clickHeard, timerPushes = facts.timerPushes, timerHeard = facts.timerHeard }
end

-- docs/harness/wave5b.lua
function Share.StateForTest() return queue, finished end
function Share.ForgetForTest() for key in pairs(told) do told[key] = nil end end
function Share.HandlerForTest() return events:GetScript("OnEvent") end
function Share.ResetForTest()
	queue, preview, patterns = nil, nil, nil
	for key in pairs(finished) do finished[key] = nil end
	for key in pairs(told) do told[key] = nil end
	for key in pairs(facts) do facts[key] = 0 end
end
