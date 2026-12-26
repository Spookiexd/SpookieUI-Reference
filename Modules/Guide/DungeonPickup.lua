-- Guide me at a quest giver (0.99.158): what the Looking For Group window's Guide me button (the dungeon prep plan,
-- Modules/Guide/Dungeons.lua Plan / FollowPlan) does once the arrow has brought you to a stop.
--
-- The user, report 20261118-182118 (at Nathanos Blightcaller for Stratholme): "..." - and reports 20261118-184526 / -184535 at Mokvar:
-- "...". The trails and a replay of the plan (docs/harness/guidepickup.lua) show:
--   * Nathanos offered Duskwing and The Corpulent One; the plan asked for Duskwing only (Ramstein needs both: the plan
--     followed one link of its chain - fixed in Plan, Dungeons.lua Gate.Open) and the arrival said only "arrived:
--     Nathanos Blightcaller". The second "arrived" was the same stop again after Guide me was clicked off and on.
--   * Mokvar (npc 230317 on Forever) offers the hunter's "An Earnest Proposition" as quest 84156; the plan's step was
--     8914 (the classic id). Once 84156 was taken, IsOnQuest(8914) stayed false, so the step never dropped and Mokvar's
--     list showed only the quest in the log.
--
-- What it does, for the step the plan points at (Step, told by FollowPlan):
--   * The arrival line names the work: "Nathanos Blightcaller: talk to them to pick up A and B (accepted for you)" -
--     once per step (a minute), never "arrived" twice (place.arrived, Navigation.lua Arrive).
--   * The giver's own list (GOSSIP_SHOW, QUEST_GREETING) is read. A wanted quest found by its title under another id
--     that is no quest of the data's (84156) is that quest on Forever: the id is learned (Dungeons.lua LearnID, by data
--     key). A wanted quest neither offered nor in the log, at a stop with no hand-in still to do there: the giver has
--     no such quest now - skipped for the session (SetNotOffered), said in chat with the next stop. Every skip reason
--     of the plan itself is in its skipped / later lists: /spookie probe plan.
--   * With Accept its quests on (Dungeon runs > Guide me; module "dungeons" guideAccept, on by default): the wanted
--     quest is picked from the list (C_GossipInfo.SelectAvailableQuest, or the greeting's SelectAvailableQuest(i)) and
--     accepted on its detail page (AcceptQuest; AcknowledgeAutoAcceptQuest for an auto-accept quest) - the calls
--     Quality of life > Quests has made from events since 0.9 (rulebook: none blocked; GossipInfoDocumentation.lua:
--     SecretArguments only). Never a quest the stop did not ask for; never with Shift held as the talk opens (or a
--     second before); never in combat; never an escort or timed quest (Data/QuestSkip.lua noAccept: accepting starts
--     it) or one on Quests' "never automate" list; each quest once per 10 s (a full log). While the guide takes a
--     quest, Quests' own automation stands down for that window (Claims).
--   * QUEST_ACCEPTED of a wanted quest: "Picked up X - next: Y, Zone" once the plan has moved on. A refusal (the log
--     full) prints the game's own message.
--   * Off: the giver's list lights each wanted quest's row with Blizzard's quest-title highlight (frames of ours over
--     Blizzard's rows, read with EnumerateFrames / GetElementData only; re-placed as the list scrolls or reuses its
--     rows) and one chat line says which to take.
--   * Walking away from a stop the arrow has reached while its quests are not taken: the arrow points at it again.
-- Off is free: nothing is registered while no plan runs.

local _, ns = ...

local Guard = ns.Guard("guide pickup")
local issecretvalue = issecretvalue or function() return false end

local P = {}
ns.DungeonPickup = P

local SAY_AGAIN = 60 -- seconds before a stop's arrival line is said again
local AWAY_YARDS, AWAY_CHECK = 40, 5 -- stranding: this far from a reached stop, this long after you start moving
local FRESH = 10 -- each quest is picked or accepted once per this many seconds

local step, dungeon -- the plan's step now (Step), nil without a plan
local state = {
	talk = { paused = false, listShown = false, pick = nil, hinted = false, token = 0 },
	lastShift = 0,
	fresh = {}, -- "up<id>" / "acc<id>" -> GetTime()
	said = {}, -- step id -> GetTime() its arrival line was said
	note = nil, -- { text, at }: said with the next stop once the plan moves on ("Picked up X")
	waiting = nil, -- { title, at }: our AcceptQuest, until QUEST_ACCEPTED or the game's refusal
	reached = nil, -- the step id whose stop the arrow reached (stranding)
	learned = {}, -- data key -> true: the learned-id line was said this session
}
local events = CreateFrame("Frame")
local highlights = {} -- our bars over the gossip rows

local function G() return ns.DungeonGuide end
local function Text(v) if type(v) == "string" and not issecretvalue(v) then return v end end
local function Norm(title)
	title = Text(title)
	if not title then return nil end
	return (title:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

local function Settings() return G() and G().Settings() or nil end
local function AcceptOn()
	local s = Settings()
	return s ~= nil and s.guideAccept == true
end

local function NpcID()
	local guid = UnitGUID("npc")
	if type(guid) ~= "string" or issecretvalue(guid) then return nil end
	return tonumber((select(6, strsplit("-", guid))))
end

-- The NPC you talk to is this stop's giver: its data id, or its name (Forever gives classic NPCs new ids: Mokvar is
-- 230317 there, 16012 in the data).
local function AtGiver()
	local who = step and step.kind == "stop" and step.who
	if not who or who.task then return false end -- (a quest's work: no giver)
	local id = NpcID()
	if id and who.id and id == who.id then return true end
	local name = Norm(UnitName("npc"))
	return name ~= nil and name == Norm(who.name)
end

-- The stop's pick-ups { key, id, title, norm } and whether a hand-in there is still to do (its quest still in the
-- log: a quest picked up after it is not offered before it).
local function Wanted()
	local list, handsLeft = {}, false
	local guide = G()
	for _, mark in ipairs(step and step.marks or {}) do
		local id = guide.QuestID(mark.key)
		if mark.kind == "pick" then
			local title = guide.Title(mark.key)
			list[#list + 1] = { key = mark.key, id = id, title = title, norm = Norm(title) }
		elseif mark.kind == "hand" and id and C_QuestLog.IsOnQuest(id) then
			handsLeft = true
		end
	end
	return list, handsLeft
end

-- The open window's quests: available and active, each { id, title, index }. window "gossip" or "greeting".
local function Lists(window)
	local available, active = {}, {}
	if window == "gossip" then
		for i, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
			if not quest.isIgnored then available[#available + 1] = { id = quest.questID, title = Text(quest.title), index = i } end
		end
		for i, quest in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
			active[#active + 1] = { id = quest.questID, title = Text(quest.title), index = i }
		end
	else
		for i = 1, GetNumAvailableQuests() or 0 do
			available[#available + 1] = { id = select(5, GetAvailableQuestInfo(i)), title = Text(GetAvailableTitle(i)), index = i }
		end
		for i = 1, GetNumActiveQuests() or 0 do
			active[#active + 1] = { id = GetActiveQuestID and GetActiveQuestID(i) or nil, title = Text((GetActiveTitle(i))), index = i }
		end
	end
	return available, active
end

-- The entry of list that is this wanted quest: by id, else by title when its id is none of the data's quests (Forever's
-- own id for it). The second value: found by title.
local function Find(want, list)
	for _, entry in ipairs(list) do
		if want.id and entry.id == want.id then return entry, false end
	end
	if not want.norm then return nil end
	local guide = G()
	for _, entry in ipairs(list) do
		if Norm(entry.title) == want.norm and (entry.id == nil or not guide.KnownID(entry.id, want.key)) then return entry, true end
	end
	return nil
end

local function Paused()
	return state.talk.paused or IsShiftKeyDown() or GetTime() - state.lastShift < 1
end

-- Accepting it for you is allowed: not on Quests' never list, not an escort or timed quest. The second value: why not.
local function Allowed(id)
	local quests = ns.GetDB and ns.GetDB("quests")
	if id and quests and quests.never and quests.never[id] then return false, "on your never-automate list" end
	local skip = ns.Data.QuestSkip
	local why = id and skip and skip.noAccept and skip.noAccept[id]
	if why then return false, (why == "escort" and "an escort quest: it starts as you accept" or "a timed quest: it starts as you accept") end
	return true
end

local function Fresh(key)
	local now = GetTime()
	if state.fresh[key] and now - state.fresh[key] < FRESH and now >= state.fresh[key] then return false end
	state.fresh[key] = now
	return true
end

-- The same block read without stamping (Claims, Holds; review of 0.99.158): key stamped less than FRESH seconds ago -
-- but not at this very moment. GetTime() is one value through every handler of one event, so the stamp our handler
-- made for this event (when it heard it before Quests asks) still reads as the guide's own window.
local function Blocked(key)
	local at, now = state.fresh[key], GetTime()
	return at ~= nil and at ~= now and now >= at and now - at < FRESH
end

local function CanAct()
	return step ~= nil and AcceptOn() and not Paused() and not InCombatLockdown()
end

-- The wanted quest this list window offers that the guide takes now (its entry), or nil.
local function Offered(window)
	if not (CanAct() and AtGiver()) then return nil end
	local wanted = Wanted()
	local available = Lists(window)
	for _, want in ipairs(wanted) do
		local entry = Find(want, available)
		if entry and Allowed(entry.id) then return entry, want end
	end
	return nil
end

-- The detail page shows a wanted quest the guide accepts now: picked by the guide from the list, or opened straight
-- from the NPC (no list). One the player clicked in the list is theirs to read.
local function DetailWanted()
	if not (CanAct() and AtGiver()) then return nil end
	local id = GetQuestID()
	if id == 0 then id = nil end
	local title = Norm(GetTitleText())
	for _, want in ipairs((Wanted())) do
		local match = (id and want.id == id) or (title and want.norm == title and (not id or not G().KnownID(id, want.key)))
		if match then
			local pick = state.talk.pick
			local ours = pick ~= nil and (pick == id or pick == want.norm)
			if (ours or not state.talk.listShown) and Allowed(id) then return want, id end
			return nil
		end
	end
	return nil
end

-- Quality of life > Quests asks before it picks or accepts anything (Modules/QoL/Quests.lua GuideClaims): true while
-- this window is the guide's - it picks or accepts here now. The same answer whichever of the two hears the event first.
-- Review of 0.99.158: not while the quest it would take is in its 10 s block (a refusal, a talk opened again at once):
-- the guide does nothing in that window, so Quests' own rules run (its list noted: a quest the player opens is theirs).
function P.Claims(window)
	if not step then return false end
	if window == "detail" then
		local want, id = DetailWanted()
		return want ~= nil and not Blocked("acc" .. tostring(id or want.norm))
	end
	local entry = Offered(window)
	return entry ~= nil and not Blocked("up" .. tostring(entry.id or entry.title))
end

-- A quest the guide picked or accepted less than FRESH seconds ago: Quests' automation leaves it alone as long (the same
-- refusal - a full log - would come back; Quests.lua GuideHolds).
function P.Holds(questID)
	if questID == nil then return false end
	return Blocked("up" .. tostring(questID)) or Blocked("acc" .. tostring(questID))
end

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

local function Join(list)
	if #list <= 1 then return list[1] or "" end
	return table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
end

-- What the stop is for: "turn in A, then pick up B and C".
local function Work(s)
	local hand, pick, work = {}, {}, {}
	for _, mark in ipairs(s.marks or {}) do
		table.insert(mark.kind == "hand" and hand or mark.kind == "do" and work or pick, mark.title or "?")
	end
	-- a pre-quest's work (Dungeons.lua's plan, 2026-12-07): its own stop, no NPC
	if #work > 0 then return "do " .. Join(work), false end
	local parts = {}
	if #hand > 0 then parts[#parts + 1] = "turn in " .. Join(hand) end
	if #pick > 0 then parts[#parts + 1] = (#hand > 0 and "then pick up " or "pick up ") .. Join(pick) end
	return table.concat(parts, ", "), #pick > 0
end

-- "Eva Sarkhoff, Western Plaguelands"; "The Corpulent One here" at the same NPC; the dungeon's entrance last.
local function NextWords(s, before)
	if not s then return "nothing left" end
	if s.kind == "entrance" then return "the entrance of " .. (dungeon and dungeon.name or "the dungeon") end
	local name = s.who and s.who.name or "?"
	if before and s.stopKey and s.stopKey == before then return (Work(s)) .. " here" end
	local zone = select(4, ns.Nav.PlaceZone(s.place))
	return zone and (name .. ", " .. zone) or name
end

-- The arrival line of a stop (Navigation.lua Arrive calls place.arrived): what to do there, once per step a minute.
local function Arrival(s)
	return function()
		if not step or step.id ~= s.id then return nil end
		state.reached = s.id
		if C_EventUtils.IsEventValid("PLAYER_STARTED_MOVING") then events:RegisterEvent("PLAYER_STARTED_MOVING") end
		local now = GetTime()
		if state.said[s.id] and now - state.said[s.id] < SAY_AGAIN and now >= state.said[s.id] then return nil end
		state.said[s.id] = now
		local work, picks = Work(s)
		if s.who and (s.who.task or s.who.unknown) then return ((work:gsub("^%l", string.upper))) .. " here" end
		local name = s.who and s.who.name or "the quest giver"
		if picks and AcceptOn() then return ("%s: talk to them to %s (accepted for you)"):format(name, work) end
		return ("%s: %s"):format(name, work)
	end
end

--------------------------------------------------------------------------------
-- The giver's list: highlight (accept off), learn, skip
--------------------------------------------------------------------------------

-- The rows lit now: the ids asked for and where they sit (a key of row and quest per lit row), and a watcher of ours that
-- runs only while some row is lit: the list scrolls and its rows are reused for other entries (ScrollBox), so every
-- 0.1 s the lit rows are read again and the marks re-placed when they changed (review of 0.99.158).
local litIds, litKey
local watch = CreateFrame("Frame")
watch:Hide()

local function HideBars()
	for _, bar in ipairs(highlights) do bar:Hide() end
end
local function HideHighlights()
	HideBars()
	litIds, litKey = nil, nil
	watch:Hide()
end

-- The list's rows of the wanted quests now, wholly inside the list (a row half scrolled out is left unlit: our marks are
-- not clipped by Blizzard's box), and their key.
local function LitRows(ids)
	local box = GossipFrame and GossipFrame.GreetingPanel and GossipFrame.GreetingPanel.ScrollBox
	if not (box and box.EnumerateFrames and GossipFrame:IsShown()) then return {}, "" end
	local top, bottom = box.GetTop and box:GetTop(), box.GetBottom and box:GetBottom()
	local rows, parts = {}, {}
	for _, row in box:EnumerateFrames() do
		if type(row) ~= "table" then break end
		local data = type(row.GetElementData) == "function" and row:GetElementData()
		local info = type(data) == "table" and data.buttonType == GOSSIP_BUTTON_TYPE_AVAILABLE_QUEST and data.info
		local rowTop, rowBottom = row.GetTop and row:GetTop(), row.GetBottom and row:GetBottom()
		local inside = not (type(top) == "number" and type(rowTop) == "number" and rowTop > top + 0.5)
			and not (type(bottom) == "number" and type(rowBottom) == "number" and rowBottom < bottom - 0.5)
		if type(info) == "table" and ids[info.questID] and inside and row:IsVisible() then
			rows[#rows + 1] = row
			parts[#parts + 1] = tostring(row) .. ":" .. tostring(info.questID)
		end
	end
	return rows, table.concat(parts, ",")
end

-- Each wanted quest's row in the gossip list lit with Blizzard's own quest-title highlight (the art its rows light on
-- hover, GossipFrame.xml GossipTitleButtonArtTemplate: UI-QuestTitleHighlight, ADD), held on: textures of frames of ours
-- over Blizzard's rows (read with EnumerateFrames and GetElementData; nothing of theirs is written). DESIGN.md
-- section 1: a mark on Blizzard's frame is Blizzard's art, never our flat colour.
local function Highlight(ids)
	HideBars()
	if not (GossipFrame and GossipFrame:IsShown()) then HideHighlights() return end
	local rows, key = LitRows(ids)
	for n, row in ipairs(rows) do
		local bar = highlights[n]
		if not bar then
			bar = CreateFrame("Frame", nil, GossipFrame)
			bar.light = bar:CreateTexture(nil, "ARTWORK")
			bar.light:SetAllPoints()
			bar.light:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
			bar.light:SetBlendMode("ADD")
			bar.light:SetAlpha(0.8)
			bar:EnableMouse(false)
			highlights[n] = bar
		end
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
		bar:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
		bar:SetFrameLevel(row:GetFrameLevel() + 2)
		bar:Show()
	end
	-- watched while the list is up, lit rows or not (scrolled back, they light again); the talk's end stops it
	litIds, litKey = ids, key
	watch:Show()
end

local watchWait = 0
watch:SetScript("OnUpdate", Guard(function(_, elapsed)
	watchWait = watchWait - (elapsed or 0)
	if watchWait > 0 then return end
	watchWait = 0.1
	local ids = litIds
	if not (ids and GossipFrame and GossipFrame:IsShown()) then HideHighlights() return end
	local _, key = LitRows(ids)
	if key ~= litKey then Highlight(ids) end
end))

local function TalkOpened()
	state.talk.token = state.talk.token + 1
	if IsShiftKeyDown() or GetTime() - state.lastShift < 1 then state.talk.paused = true end
end

local function TalkClosed()
	state.talk.token = state.talk.token + 1
	local token = state.talk.token
	HideHighlights()
	C_Timer.After(0.3, function()
		if token == state.talk.token then
			state.talk.paused, state.talk.listShown, state.talk.pick, state.talk.hinted = false, false, nil, false
		end
	end)
end

local function OnList(window)
	if not AtGiver() then return end
	local guide = G()
	local available, active = Lists(window)
	if #available > 0 then state.talk.listShown = true end
	local wanted, handsLeft = Wanted()
	local npc = Text(UnitName("npc")) or (step.who and step.who.name) or "the quest giver"
	local missing = {}
	for _, want in ipairs(wanted) do
		local entry, byTitle = Find(want, available)
		local held, heldByTitle
		if not entry then held, heldByTitle = Find(want, active) end
		local learnFrom = (byTitle and entry) or (heldByTitle and held)
		if learnFrom and learnFrom.id then
			-- Forever's own id for this quest (Mokvar: 84156 for 8914): the plan reads it from now on.
			if not state.learned[want.key] then
				state.learned[want.key] = true
				ns.Print(("guide: %s gives \"%s\" as quest %d here - the guide follows that one."):format(npc, want.title or "?", learnFrom.id))
			end
			if held then state.note = { text = ("\"%s\" is in your log"):format(want.title or "?"), at = GetTime() } end
			guide.LearnID(want.key, learnFrom.id) -- (the plan moves on at once when it is in the log: Step)
			if not step then return end
		end
		if not entry and not held then missing[#missing + 1] = want end
	end
	-- A quest the giver does not list (and no hand-in there first, which would bring it): skipped for this session.
	if #missing > 0 and not handsLeft then
		local titles = {}
		for _, want in ipairs(missing) do titles[#titles + 1] = "\"" .. (want.title or "?") .. "\"" end
		state.note = { text = ("%s has no %s for you now - skipped"):format(npc, Join(titles)), at = GetTime() }
		for _, want in ipairs(missing) do
			guide.SetNotOffered(want.key, ("%s did not offer it when you talked to them"):format(npc))
		end
		if not step then return end
	end
	local entry = Offered(window)
	if entry and Fresh("up" .. tostring(entry.id or entry.title)) then
		state.talk.pick = entry.id or Norm(entry.title)
		HideHighlights()
		if window == "gossip" and entry.id then C_GossipInfo.SelectAvailableQuest(entry.id) else SelectAvailableQuest(entry.index) end
		return
	end
	-- Not taken for you (the option off, Shift, an escort or timed quest): the rows lit and one line saying which.
	local ids, names, reasons = {}, {}, {}
	for _, want in ipairs((Wanted())) do
		local found = Find(want, available)
		if found then
			if found.id then ids[found.id] = true end
			names[#names + 1] = found.title or want.title or "?"
			local ok, why = Allowed(found.id)
			if not ok then reasons[#reasons + 1] = ("%s is %s"):format(found.title or want.title or "?", why) end
		end
	end
	if #names == 0 then return end
	if window == "gossip" then C_Timer.After(0, Guard(function() if state.talk.listShown then Highlight(ids) end end)) end
	if not state.talk.hinted then
		state.talk.hinted = true
		ns.Print(("guide: pick up %s%s"):format(Join(names), #reasons > 0 and (" (" .. table.concat(reasons, "; ") .. ")") or ""))
	end
end

local function OnDetail()
	local want, id = DetailWanted()
	if G() and G().Trace then G().Trace(("offer %s at %s: %s"):format(tostring(GetQuestID()), tostring(step and step.id), want and "taken" or "not this step's")) end
	if not want or not Fresh("acc" .. tostring(id or want.norm)) then return end
	state.waiting = { title = want.title, at = GetTime() }
	if C_EventUtils.IsEventValid("UI_ERROR_MESSAGE") then events:RegisterEvent("UI_ERROR_MESSAGE") end
	if QuestGetAutoAccept and QuestGetAutoAccept() then AcknowledgeAutoAcceptQuest() else AcceptQuest() end
end

local function OnAccepted(questID)
	state.waiting = nil
	if events:IsEventRegistered("UI_ERROR_MESSAGE") then events:UnregisterEvent("UI_ERROR_MESSAGE") end
	if not step or type(questID) ~= "number" then return end
	local title = Text(C_QuestLog.GetTitleForQuestID(questID))
	local guide = G()
	for _, want in ipairs((Wanted())) do
		local byTitle = title and Norm(title) == want.norm and want.id ~= questID and not guide.KnownID(questID, want.key)
		if want.id == questID or byTitle then
			state.talk.pick = nil
			-- (the line first: learning the id moves the plan on at once, and Step says it with the next stop)
			state.note = { text = "Picked up " .. (title or want.title or "?"), at = GetTime() }
			if byTitle then guide.LearnID(want.key, questID) end
			return
		end
	end
end

-- Walking away from a stop the arrow reached, its quests not taken: the arrow on it again.
local function CheckAway()
	if not (step and state.reached == step.id) or ns.Nav.GetTarget() ~= nil then return end
	local place = G().PlanPlace()
	local yards = place and ns.Nav.Measure(place)
	if yards and yards > AWAY_YARDS then
		events:UnregisterEvent("PLAYER_STARTED_MOVING")
		state.reached = nil
		ns.Nav.SetTarget(place)
	end
end

local LISTENED = { "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_ACCEPTED", "GOSSIP_CLOSED", "QUEST_FINISHED", "MODIFIER_STATE_CHANGED", "QUEST_COMPLETE" }

events:SetScript("OnEvent", Guard(function(_, event, a, b)
	if event == "MODIFIER_STATE_CHANGED" then
		if (a == "LSHIFT" or a == "RSHIFT") and b == 1 then state.lastShift = GetTime() end
	elseif event == "GOSSIP_CLOSED" or event == "QUEST_FINISHED" then
		state.talk.detail = false
		TalkClosed()
	elseif event == "QUEST_COMPLETE" then
		-- 0.99.610 (report 20261223-043853: Strange Pylons turned in, the giver offered Fragments of the Pylons one
		-- second later and nothing took it): a hand-in page is open, so a detail page that follows it is the giver's own
		-- offer of the next quest, not a row the player clicked in a list.
		state.talk.listShown, state.talk.pick = false, nil
	elseif event == "GOSSIP_SHOW" or event == "QUEST_GREETING" then
		TalkOpened()
		OnList(event == "GOSSIP_SHOW" and "gossip" or "greeting")
	elseif event == "QUEST_DETAIL" then
		TalkOpened()
		HideHighlights()
		state.talk.detail = true
		OnDetail()
	elseif event == "QUEST_ACCEPTED" then
		-- (questId on this client, QuestLogDocumentation.lua; (logIndex, questID) on older ones)
		OnAccepted(type(b) == "number" and b or a)
	elseif event == "UI_ERROR_MESSAGE" then
		local waiting = state.waiting
		events:UnregisterEvent("UI_ERROR_MESSAGE")
		state.waiting = nil
		local message = Text(b)
		if waiting and message and GetTime() - waiting.at < 2 then
			ns.Print(("guide: %s was not accepted - %s"):format(waiting.title or "the quest", message))
		end
	elseif event == "PLAYER_STARTED_MOVING" then
		C_Timer.After(AWAY_CHECK, Guard(CheckAway))
	end
end))

--------------------------------------------------------------------------------
-- The plan's step (Dungeons.lua FollowPlan)
--------------------------------------------------------------------------------

-- s: the plan's step now (nil: no plan); d: its dungeon. The line kept for it ("Picked up X", "Y has no Z") is said
-- with where to go next.
-- moved (0.99.610): the same step, its quest's place moved on to the next objective - it is a new place to arrive at.
function P.Step(s, d, moved)
	local before = step and step.stopKey
	local beforeID = step and step.id
	if not s then
		step, dungeon, state.reached, state.note, state.waiting = nil, nil, nil, nil, nil
		state.talk.detail = false
		events:UnregisterAllEvents()
		HideHighlights()
		return
	end
	step, dungeon = s, d
	if moved then
		state.said[s.id] = nil
		if state.reached == s.id then state.reached = nil events:UnregisterEvent("PLAYER_STARTED_MOVING") end
	end
	local note = state.note
	state.note = nil
	if note and GetTime() - note.at < 5 and GetTime() >= note.at then
		ns.Print(("%s - next: %s"):format(note.text, NextWords(s, before)))
	end
	if s.kind == "stop" and s.place then s.place.arrived = Arrival(s) end
	if state.reached and state.reached ~= s.id then
		-- the same NPC with a pick-up left (no new arrow): still reached
		if not (before and s.stopKey == before) then state.reached = nil events:UnregisterEvent("PLAYER_STARTED_MOVING") else state.reached = s.id end
	end
	for _, event in ipairs(LISTENED) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	-- The giver's offer of the next quest opened before the plan had moved on to it (the turn-in and the offer come
	-- within a second): the page still open is read again for the new step.
	if state.talk.detail and s.id ~= beforeID then OnDetail() end
end

-- docs/harness/guidepickup.lua: the step followed now, and the state kept between events.
P.Now = function() return step end
P.State = function() return state end
P.Highlights = function() return highlights end
P.HighlightWatch = function() return watch end
P.Events = function() return events end
P.Forget = function()
	wipe(state.fresh) wipe(state.said) wipe(state.learned)
	state.note, state.waiting, state.reached, state.lastShift = nil, nil, nil, 0
	state.talk.paused, state.talk.listShown, state.talk.pick, state.talk.hinted = false, false, nil, false
end

--------------------------------------------------------------------------------
-- /spookie probe plan: the active plan's steps, what it left out and why, the learned ids and the skipped quests
--------------------------------------------------------------------------------

local function Probe()
	local guide = G()
	if not guide then return end
	local key = guide.ActivePlan()
	local d
	for _, each in ipairs(guide.All()) do if each.key == key then d = each end end
	if not d then
		local name = guide.Selected()
		for _, each in ipairs(guide.All()) do if each.name == name then d = each end end
	end
	if not d then ns.Print("plan: no dungeon chosen and no plan running.") return end
	local plan = guide.Plan(d)
	ns.Print(("plan: %s%s, accept its quests %s"):format(d.name, key == d.key and " (guiding)" or "", AcceptOn() and "on" or "off"))
	for i, s in ipairs(plan.steps) do ns.Print(("  %d. %s"):format(i, s.text)) end
	for _, text in ipairs(plan.later) do ns.Print("  later: " .. text) end
	for _, text in ipairs(plan.skipped) do ns.Print("  skipped: " .. text) end
	for _, text in ipairs(plan.inside) do ns.Print("  inside: " .. text) end
	for k, id in pairs(guide.Aliases and guide.Aliases() or {}) do ns.Print(("  learned: %s is quest %d here"):format(guide.Title(k), id)) end
	ns.Print(("  following: %s"):format(step and step.text or "nothing"))
end
ns.Slash.Probe("plan", function() Guard(Probe)() end, "Guide me's plan: its stops, what it left out and why, learned quest ids", "planprobe")
