-- Quality of life > Experience bars: the data behind the XP bar's "Rate" text and its tooltip (wave 6,
-- docs/mockups/wave6.html sections 1-2 and its Spec "1-2. XP bar and XP per hour"), and the Levels list.
--
-- What it keeps:
--   * XP gains in a ring of 60 one-minute buckets (two arrays of 60 numbers, no table churn): the rate over the last
--     15 minutes (or the session), how it moved against the 15 minutes before, time to level. "—" for the first two
--     minutes after a login. A /reload keeps the ring: PLAYER_LOGOUT (it fires on a reload too) copies it into
--     SpookieUIDB.xpSession.ring, the PLAYER_ENTERING_WORLD after it reads it back (GetTime runs on across a reload,
--     so the minute stamps still hold) and drops the copy, so a later loading screen finds none.
--   * The session (since login; kept across a /reload in SpookieUIDB.xpSession): its start, its XP, the money the
--     loot feed counts, the last /played answer, and the time spent Away (UnitIsAFK on PLAYER_FLAGS_CHANGED; secret
--     in a chat lockdown: that change is skipped). Session time and the session rate leave the Away time out, as the
--     DrHeals WeakAura's Pause button does by hand (docs/research/drheals-xp-weakaura.lua).
--   * A level up sets "time this level" to 0 at once (from the last /played answer counted on), before the new answer
--     comes, as the WeakAura does; the answer then puts the server's numbers in.
--   * Kill XP: the XP of the last kill (CHAT_MSG_COMBAT_XP_GAIN; its number when the text is readable, else the
--     PLAYER_XP_UPDATE delta next to it). Quest XP: the mean of the quest log's rewards (XPBar.lua scans the log).
--     Only a line that names what died is a kill (COMBATLOG_XPGAIN_FIRSTPERSON "%s dies, you gain %d experience.",
--     its rested / group variants start the same). "You gain %d experience." (..._UNNAMED, and COMBATLOG_XPGAIN_QUEST
--     "You gain %d experience. (%s exp %s bonus)") names nothing: XP that is not a kill, a quest's among it. Up to
--     0.99.151 it counted as a kill, and a turned-in quest's 5,974 became "Kills to level ... 5,974 XP each" at level
--     59 (report 20261117-191905). An unreadable (secret) line is not taken within a second of QUEST_TURNED_IN.
--   * /played, asked quietly at login and at each level up: every ChatFrameN registered for TIME_PLAYED_MSG
--     unregisters it (Frame:UnregisterEvent - the chat frames are not protected and nothing is written on them),
--     RequestTimePlayed(), and on our TIME_PLAYED_MSG (or after 3 s) they register it again, the next frame. A
--     /played the player types meanwhile (a hook on RequestTimePlayed that is not ours) puts the chat frames back at
--     once, so its answer prints; our own listener (a frame of ours, it never prints) keeps waiting for the first
--     answer - up to 15 s - so the level history is still filled. Blizzard_ChatFrameBase: ChatTypeGroup.SYSTEM holds TIME_PLAYED_MSG, the slash
--     command calls RequestTimePlayed() (Shared/SlashCommands.lua), the frame prints it in SystemEventHandler.
--   * Per-character level history: SpookieUIDB.levels[guid] = { name, class, start = { level, at },
--     [level] = { took = played seconds on that level, at = /played when it ended } }, filled from the /played answer
--     after PLAYER_LEVEL_UP. Alts' pace compares "at" for the same level across the account's characters.
-- The Levels list (an overlay of the Experience bars page, like the Restock list) shows one row per level of a chosen
-- character.
-- A pet's rate (hunters, XPPetBar.lua) uses its own ring from the same constructor.

local _, ns = ...

local Style, Widgets = ns.Style, ns.Widgets
local Guard = ns.Guard("experience rate")
local issecret = issecretvalue or function() return false end

local XPRate = {}
ns.XPRate = XPRate

local BUCKETS = 60
local WINDOW = 15 -- minutes
local WARMUP = 120 -- seconds before a rate is shown
local ASK_TIMEOUT = 3 -- the chat frames get TIME_PLAYED_MSG back after this at the latest
local WATCH_TIMEOUT = 15 -- our own listener waits this long for the answer (a slow server), then gives up

-- Clocks (the harness replaces them): GetTime for the ring (survives a reload), the server time for stored stamps.
XPRate.clock = function() return GetTime() end
XPRate.now = function() return (GetServerTime and GetServerTime()) or time() end

--------------------------------------------------------------------------------
-- Formatting
--------------------------------------------------------------------------------

-- 1234567 -> "1,234,567" (Blizzard's BreakUpLargeNumbers when there).
function XPRate.Big(n)
	n = math.floor((n or 0) + 0.5)
	if BreakUpLargeNumbers then
		local ok, text = pcall(BreakUpLargeNumbers, n)
		if ok and type(text) == "string" then return text end
	end
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

-- 12400 -> "12.4k"
function XPRate.Short(n)
	n = n or 0
	if n >= 1000000 then return ("%.1fm"):format(n / 1000000) end
	if n >= 1000 then return ("%.1fk"):format(n / 1000) end
	return tostring(math.floor(n + 0.5))
end

-- Seconds -> "1d 4h", "1h 23m", "23m".
function XPRate.Span(seconds)
	seconds = math.max(0, math.floor((seconds or 0) + 0.5))
	local minutes = math.floor(seconds / 60)
	if minutes >= 1440 then return ("%dd %dh"):format(math.floor(minutes / 1440), math.floor(minutes % 1440 / 60)) end
	if minutes >= 60 then return ("%dh %02dm"):format(math.floor(minutes / 60), minutes % 60) end
	return ("%dm"):format(minutes)
end

--------------------------------------------------------------------------------
-- The ring: XP per minute, 60 minutes
--------------------------------------------------------------------------------

-- A ring of one-minute buckets. Its methods take the clock's seconds.
function XPRate.NewRing()
	local amount, stamp = {}, {}
	for i = 1, BUCKETS do amount[i], stamp[i] = 0, -1 end
	local ring = { started = nil }
	function ring:Start(now) self.started = now for i = 1, BUCKETS do amount[i], stamp[i] = 0, -1 end end
	function ring:Add(xp, now)
		if not self.started then self.started = now end
		local minute = math.floor(now / 60)
		local i = minute % BUCKETS + 1
		if stamp[i] ~= minute then stamp[i], amount[i] = minute, 0 end
		amount[i] = amount[i] + xp
	end
	-- The XP of minutes m0..m1 (whole minute numbers).
	function ring:Sum(m0, m1)
		local sum = 0
		for i = 1, BUCKETS do
			if stamp[i] >= m0 and stamp[i] <= m1 then sum = sum + amount[i] end
		end
		return sum
	end
	-- XP per hour over the last `window` minutes, nil before WARMUP seconds of tracking.
	function ring:Rate(now, window)
		if not self.started or now - self.started < WARMUP then return nil end
		local minute = math.floor(now / 60)
		local span = (window - 1) * 60 + (now - minute * 60)
		span = math.min(span, now - self.started)
		if span <= 0 then return nil end
		return self:Sum(minute - window + 1, minute) / span * 3600
	end
	-- Seconds of tracking still needed before Rate has an answer (0 once it can).
	function ring:WarmupLeft(now)
		if not self.started then return WARMUP end
		return math.max(0, WARMUP - (now - self.started))
	end
	-- XP per hour over the `window` minutes before those, nil until the ring covers them whole.
	function ring:Before(now, window)
		if not self.started then return nil end
		local minute = math.floor(now / 60)
		local first = minute - 2 * window + 1
		if self.started > first * 60 then return nil end
		return self:Sum(first, minute - window) / (window * 60) * 3600
	end
	-- A plain copy for the saved variables, and back (nil when the copy is unusable: wrong shape, from a later clock).
	function ring:Save()
		local a, s = {}, {}
		for i = 1, BUCKETS do a[i], s[i] = amount[i], stamp[i] end
		return { amount = a, stamp = s, started = self.started }
	end
	function ring:Load(saved, now)
		if type(saved) ~= "table" or type(saved.amount) ~= "table" or type(saved.stamp) ~= "table" then return false end
		if type(saved.started) ~= "number" or saved.started > now then return false end
		for i = 1, BUCKETS do
			if type(saved.amount[i]) ~= "number" or type(saved.stamp[i]) ~= "number" then return false end
		end
		for i = 1, BUCKETS do amount[i], stamp[i] = saved.amount[i], saved.stamp[i] end
		self.started = saved.started
		return true
	end
	return ring
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local db -- the xpBar module's settings (XPBar.lua hands them over)
local ring = XPRate.NewRing()
local last = { xp = nil, max = nil, level = nil }
local killXP, lastDelta, lastDeltaAt, killPendingAt
local questAt -- XPRate.clock() of the last QUEST_TURNED_IN
local fallback -- an unreadable line's delta taken as kill XP: { at, before } (a turn-in just after puts it back)
local QUEST_GUARD = 1 -- seconds around a turn-in in which an unreadable line's delta is not a kill
local pendingDing -- the level just completed, until the next /played answer
local listeners = {}
local questListeners = {} -- told of each turn-in (the pet bar drops a gain of the same moment)
local active = false
local Flush -- (the five-minute points, below: deals the time since its last call, and adds XP to the point of now)

local function Notify()
	for _, fn in ipairs(listeners) do fn() end
end
function XPRate.OnChange(fn) listeners[#listeners + 1] = fn end

local function GUID()
	local guid = UnitGUID("player")
	if issecret(guid) or type(guid) ~= "string" then return nil end
	return guid
end

-- This session's record (created on first use, a new one at a fresh login).
local function Session()
	SpookieUIDB.xpSession = type(SpookieUIDB.xpSession) == "table" and SpookieUIDB.xpSession or {}
	local s = SpookieUIDB.xpSession
	local guid = GUID()
	if not s.start or (guid and s.guid ~= guid) then
		s.guid, s.start, s.xp, s.gold, s.goldStart, s.played = guid, XPRate.now(), 0, 0, XPRate.now(), nil
	end
	return s
end

function XPRate.NewSession()
	SpookieUIDB.xpSession = nil
	return Session()
end

-- The level history of a character (this one when guid is nil).
function XPRate.History(guid, create)
	SpookieUIDB.levels = type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}
	guid = guid or GUID()
	if not guid then return nil end
	local rec = SpookieUIDB.levels[guid]
	if not rec and create then
		local _, class = UnitClass("player")
		rec = { name = ns.PlayerName(), class = class }
		SpookieUIDB.levels[guid] = rec
	end
	if rec and create and guid == GUID() then rec.name = ns.PlayerName() ~= "?" and ns.PlayerName() or rec.name end
	return rec
end

local function ReadXP()
	local cur, max, level = UnitXP("player"), UnitXPMax("player"), UnitLevel("player")
	if issecret(cur) or issecret(max) or issecret(level) then return nil end
	if type(cur) ~= "number" or type(max) ~= "number" or type(level) ~= "number" then return nil end
	return cur, max, level
end
XPRate.ReadXP = ReadXP

-- The XP gained between two reads, across one level up.
function XPRate.Delta(prev, cur, max, level)
	if not (prev and prev.xp and cur) then return 0 end
	if level == prev.level then return math.max(0, cur - prev.xp) end
	if level == prev.level + 1 and prev.max then return math.max(0, prev.max - prev.xp) + cur end
	return 0
end

local function NearQuest(t) return questAt ~= nil and math.abs(t - questAt) < QUEST_GUARD end

-- Whether t lies within QUEST_GUARD of the last turn-in (the pet bar's gains too), and who hears of a turn-in.
XPRate.NearQuest = NearQuest
XPRate.QUEST_GUARD = QUEST_GUARD
function XPRate.OnQuestTurnedIn(fn) questListeners[#questListeners + 1] = fn end

-- An unreadable line's delta as kill XP (not next to a turn-in; a turn-in right after puts the one before back).
local function TakeFallback(delta, t)
	if NearQuest(t) then return end
	fallback = { at = t, before = killXP }
	killXP = delta
end

local function OnXP()
	local cur, max, level = ReadXP()
	if not cur then return end -- secret: skipped
	local delta = XPRate.Delta(last, cur, max, level)
	last.xp, last.max, last.level = cur, max, level
	if delta > 0 then
		local t = XPRate.clock()
		ring:Add(delta, t)
		local s = Session()
		s.xp = (s.xp or 0) + delta
		Flush(delta)
		lastDelta, lastDeltaAt = delta, t
		if killPendingAt and t - killPendingAt < 0.5 then TakeFallback(delta, t) end
		killPendingAt = nil
	end
	Notify()
end

-- QUEST_TURNED_IN: XP around it is the quest's, never a kill's.
local function OnQuestTurnedIn()
	local t = XPRate.clock()
	questAt = t
	killPendingAt = nil
	if fallback and t - fallback.at < QUEST_GUARD then killXP = fallback.before end
	fallback = nil
	for _, fn in ipairs(questListeners) do fn(t) end
end

--------------------------------------------------------------------------------
-- Kill XP from the chat line (only a label: the number when readable, else the delta beside it)
--------------------------------------------------------------------------------

local function Pattern(global)
	local text = _G[global]
	if issecret(text) or type(text) ~= "string" then return nil end
	local escaped = text:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)")
	return "^" .. escaped
end
XPRate.Pattern = Pattern

-- Only the line that names what died (its rested, group and raid variants start the same way). The unnamed lines
-- ("You gain %d experience." and its quest / group / raid variants) are XP that is not a kill: never matched here.
local killPattern
local function KillPattern()
	if killPattern == nil then killPattern = Pattern("COMBATLOG_XPGAIN_FIRSTPERSON") or false end
	return killPattern or nil
end

-- The name and XP of a kill line, or nil (secret, or a line that is not a kill).
function XPRate.ParseKill(message)
	if issecret(message) or type(message) ~= "string" then return nil end
	local pattern = KillPattern()
	if not pattern then return nil end
	local name, xp = message:match(pattern)
	if name and xp then return name, tonumber(xp) end
	return nil
end

local function OnKillLine(message)
	local t = XPRate.clock()
	if issecret(message) or type(message) ~= "string" then
		-- unreadable: the delta beside it, unless a quest was turned in at the same moment
		if lastDeltaAt and t - lastDeltaAt < 0.5 then TakeFallback(lastDelta, t) else killPendingAt = t end
		return
	end
	local _, xp = XPRate.ParseKill(message)
	if xp then killXP, fallback = xp, nil end
	-- a readable line that names nothing (quest XP and the like) is not a kill: nothing changes
end

--------------------------------------------------------------------------------
-- /played, quietly
--------------------------------------------------------------------------------

local asking = false -- the chat frames are muted for our request
local watching = false -- our listener waits for the answer (also after the chat frames got it back)
local muted = {}
local askToken = 0
local ours = false
local watcher = CreateFrame("Frame")

local function ChatFrames()
	local out = {}
	for i = 1, (tonumber(NUM_CHAT_WINDOWS) or 10) do
		local frame = rawget(_G, "ChatFrame" .. i)
		if type(frame) == "table" and frame.IsEventRegistered then out[#out + 1] = frame end
	end
	return out
end

-- The chat frames get TIME_PLAYED_MSG back (only those we took it from, only if still without it). Our listener stays.
local function GiveBack()
	for i = #muted, 1, -1 do
		local frame = muted[i]
		if not frame:IsEventRegistered("TIME_PLAYED_MSG") then frame:RegisterEvent("TIME_PLAYED_MSG") end
		muted[i] = nil
	end
	asking = false
end

local function StopWatching()
	watching = false
	watcher:UnregisterEvent("TIME_PLAYED_MSG")
end

-- Everything back: the chat frames and our listener.
local function Unmute()
	GiveBack()
	StopWatching()
end
XPRate.Unmute = Unmute

function XPRate.Asking() return asking end

-- A /played the player typed while we wait: the chat frames get the event back now, so its answer prints. Our
-- listener keeps waiting, so the level history of a level up is still filled from the answer. Hooked before our first
-- request (plan 2026-10-12 Task 25), not at load: it stays until /reload and does nothing while we are not asking.
local playedHooked = false
local function HookPlayed()
	if playedHooked then return end
	playedHooked = true
	hooksecurefunc("RequestTimePlayed", function()
		if not ours and asking then GiveBack() end
	end)
	ns.Features.Hooked({ "xpRate" }, function() return db and db.enabled and db.playedTime ~= false and true or false end)
end

function XPRate.QuietPlayed()
	if asking or type(RequestTimePlayed) ~= "function" then return false end
	if db and db.playedTime == false then return false end
	HookPlayed()
	for _, frame in ipairs(ChatFrames()) do
		if frame:IsEventRegistered("TIME_PLAYED_MSG") then
			frame:UnregisterEvent("TIME_PLAYED_MSG")
			muted[#muted + 1] = frame
		end
	end
	asking, watching = true, true
	askToken = askToken + 1
	local token = askToken
	watcher:RegisterEvent("TIME_PLAYED_MSG")
	ours = true
	local ok = pcall(RequestTimePlayed)
	ours = false
	if not ok then Unmute() return false end
	-- The chat frames come back after ASK_TIMEOUT at the latest; our listener waits on for a slow answer (it never
	-- prints anything itself) until WATCH_TIMEOUT.
	C_Timer.After(ASK_TIMEOUT, Guard(function()
		if asking and askToken == token then GiveBack() end
	end))
	C_Timer.After(WATCH_TIMEOUT, Guard(function()
		if watching and askToken == token then StopWatching() end
	end))
	return true
end

local function OnPlayed(total, thisLevel)
	-- One answer is ours: the listener stops now (a second answer - the player's own /played - only prints); the chat
	-- frames come back on the next frame, as this very event is being handed out now.
	StopWatching()
	C_Timer.After(0, Guard(GiveBack))
	if issecret(total) or issecret(thisLevel) or type(total) ~= "number" or type(thisLevel) ~= "number" then return end
	local s = Session()
	s.played = { total = total, level = thisLevel, at = XPRate.now() }
	Flush() -- (the points' clock is played time: from here it runs)
	local startedAt = total - thisLevel
	local rec = XPRate.History(nil, true)
	if rec then
		if pendingDing then
			local done = rec.start and rec.start.level == pendingDing and (startedAt - rec.start.at) or nil
			rec[pendingDing] = { took = done and done > 0 and done or nil, at = startedAt }
			pendingDing = nil
		end
		local level = UnitLevel("player")
		if type(level) == "number" and not issecret(level) then rec.start = { level = level, at = startedAt } end
	end
	Notify()
end

-- Played seconds now: total and this level (counted on from the last answer), or nil before one.
function XPRate.Played()
	local s = SpookieUIDB and type(SpookieUIDB.xpSession) == "table" and SpookieUIDB.xpSession
	local p = s and s.played
	if not p then return nil end
	local since = math.max(0, XPRate.now() - (p.at or XPRate.now()))
	return p.total + since, p.level + since
end

--------------------------------------------------------------------------------
-- Five-minute points (0.99.622): XP and Away seconds for every five minutes of PLAYED time, kept seven days. The
-- leveling window's graph will read them (XPRate.Points); nothing draws them yet - this version only records, so the
-- history is there when the window comes.
--   SpookieUIDB.xpPoints[guid] = { n = { [index] = { x = XP, a = Away seconds, at = server time, l = level } },
--                                  trace = { since, flushes, pruned, last } }       index = floor(played / 300)
-- No ticker: the time since the last hand-out is dealt to the points it ran through whenever XP comes, Away starts
-- or ends, the /played answer comes, at logout and when the points are read. A point that got time but no XP is
-- kept (it is "no XP" in the graph, or Away by its seconds).
--------------------------------------------------------------------------------

local POINT, POINT_KEEP, POINT_SPAN_MAX = 300, 7 * 86400, 12 * 3600
local flushAt, pendingXP = nil, 0
XPRate.POINT, XPRate.POINT_KEEP = POINT, POINT_KEEP

local function PointStore(create)
	if type(SpookieUIDB) ~= "table" then return nil end
	local guid = GUID()
	if not guid then return nil end
	if type(SpookieUIDB.xpPoints) ~= "table" then
		if not create then return nil end
		SpookieUIDB.xpPoints = {}
	end
	local all = SpookieUIDB.xpPoints
	if type(all[guid]) ~= "table" or type(all[guid].n) ~= "table" then
		if not create then return nil end
		all[guid] = { n = {}, trace = { since = XPRate.now(), flushes = 0, pruned = 0 } }
	end
	if type(all[guid].trace) ~= "table" then all[guid].trace = { since = XPRate.now(), flushes = 0, pruned = 0 } end
	return all[guid]
end

Flush = function(xp)
	pendingXP = pendingXP + (xp or 0)
	local total = XPRate.Played()
	if not total then return end -- no /played answer yet: the time and the XP wait for it
	local store = PointStore(true)
	if not store then return end
	local now = XPRate.now()
	local away = Session().afkSince ~= nil
	local span = flushAt and math.max(0, now - flushAt) or 0
	flushAt = now
	if span > POINT_SPAN_MAX then span = 0 end -- a clock that jumped: no time is dealt
	local level = last.level
	local p = math.max(0, total - span)
	local index, turns = math.floor(p / POINT), 0
	repeat
		local edge = math.min(total, (index + 1) * POINT)
		local point = store.n[index]
		if type(point) ~= "table" then
			point = { x = 0, a = 0 }
			store.n[index] = point
		end
		point.at, point.l = now, level or point.l
		if away and edge > p then point.a = math.min(POINT, (point.a or 0) + (edge - p)) end
		p, index, turns = edge, index + 1, turns + 1
	until p >= total or turns > 200
	if pendingXP > 0 then
		local at = math.floor(total / POINT)
		local point = store.n[at]
		if type(point) ~= "table" then
			point = { x = 0, a = 0, at = now, l = level }
			store.n[at] = point
		end
		point.x = (point.x or 0) + pendingXP
		pendingXP = 0
	end
	store.trace.flushes, store.trace.last = (store.trace.flushes or 0) + 1, now
end

-- Points older than seven days go, for every character (at a login).
local function PrunePoints()
	local all = type(SpookieUIDB) == "table" and SpookieUIDB.xpPoints
	if type(all) ~= "table" then return end
	local cut = XPRate.now() - POINT_KEEP
	for _, store in pairs(all) do
		if type(store) == "table" and type(store.n) == "table" then
			local gone = 0
			for index, point in pairs(store.n) do
				if type(point) ~= "table" or (point.at or 0) < cut then
					store.n[index] = nil
					gone = gone + 1
				end
			end
			if type(store.trace) == "table" then store.trace.pruned = (store.trace.pruned or 0) + gone end
		end
	end
end

-- A character's points (this one when guid is nil), oldest first: { { index, xp, away, level, at } }. This
-- character's time is dealt first, so the last point is up to date.
function XPRate.Points(guid)
	local mine = GUID()
	if not guid or guid == mine then Flush() end
	local all = type(SpookieUIDB) == "table" and SpookieUIDB.xpPoints
	local store = type(all) == "table" and all[guid or mine or ""]
	local out = {}
	if type(store) == "table" and type(store.n) == "table" then
		for index, point in pairs(store.n) do
			if type(point) == "table" then
				out[#out + 1] = { index = index, xp = point.x or 0, away = point.a or 0, level = point.l, at = point.at }
			end
		end
	end
	table.sort(out, function(a, b) return a.index < b.index end)
	return out
end

--------------------------------------------------------------------------------
-- What the bar and its tooltip read
--------------------------------------------------------------------------------

function XPRate.Ring() return ring end

-- The session's played-for-real seconds (Away left out), its XP, and whether you are Away now.
function XPRate.Session()
	local s = Session()
	local t = XPRate.now()
	local away = (s.afk or 0) + (s.afkSince and math.max(0, t - s.afkSince) or 0)
	return math.max(0, t - (s.start or t) - away), s.xp or 0, s.afkSince ~= nil
end

-- XP per hour of the whole session, Away left out (0.99.622; the leveling window's number): nil for the first two
-- minutes after a login or a reset, when one turn-in would read as an absurd pace and none as 0.
function XPRate.SessionRate()
	local seconds, xp = XPRate.Session()
	if not ring.started or XPRate.clock() - ring.started < WARMUP or seconds < WARMUP then return nil end
	return xp / seconds * 3600
end

-- The session from zero (its time, XP and money); the /played answer and an Away that is on stay.
function XPRate.ResetSession()
	local old = Session()
	local played, away = old.played, old.afkSince ~= nil
	Flush()
	local s = XPRate.NewSession()
	s.played = played
	if away then s.afkSince = XPRate.now() end
	Notify()
	return s
end

-- XP per hour (the option's window), nil while warming up.
function XPRate.Rate()
	local t = XPRate.clock()
	if db and db.rateOver == "session" then
		local seconds, xp = XPRate.Session()
		if not ring.started or t - ring.started < WARMUP or seconds <= 0 then return nil end
		return xp / seconds * 3600
	end
	return ring:Rate(t, WINDOW)
end

-- Seconds before Rate has an answer (0 once it can): the panel's "after N minutes".
function XPRate.WarmupLeft() return ring:WarmupLeft(XPRate.clock()) end

-- "after 2 minutes" / "after 1 minute" for seconds still to wait (the panels' muted value before a rate).
function XPRate.After(seconds)
	local minutes = math.max(1, math.ceil((seconds or 0) / 60))
	return ("after %d minute%s"):format(minutes, minutes == 1 and "" or "s")
end

-- XP per hour of the 15 minutes before the last 15, nil until known.
function XPRate.Before() return ring:Before(XPRate.clock(), WINDOW) end

-- Seconds to the next level at a rate (nil without a rate).
function XPRate.TimeToLevel(left, rate)
	if not rate or rate <= 0 or not left then return nil end
	return left / rate * 3600
end

function XPRate.KillXP() return killXP end

-- The level before this one: what it took for you, and the fastest alt's time for it.
function XPRate.LastLevel()
	local level = UnitLevel("player")
	if issecret(level) or type(level) ~= "number" or level < 2 then return nil end
	local rec = XPRate.History()
	local mine = rec and rec[level - 1]
	local altTook, altName, altClass = XPRate.FastestAlt(level - 1)
	return level - 1, mine and mine.took, altTook, altName, altClass
end

-- The fastest of the account's other characters at a level: took, name, class.
function XPRate.FastestAlt(level, guid)
	local me = guid or GUID()
	local best, name, class
	for other, rec in pairs(type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}) do
		if other ~= me and type(rec) == "table" then
			local entry = rec[level]
			if type(entry) == "table" and type(entry.took) == "number" and (not best or entry.took < best) then
				best, name, class = entry.took, rec.name, rec.class
			end
		end
	end
	return best, name, class
end

-- When the account's other characters reached `level` (the earliest /played), and when you did.
function XPRate.AltsReached(level)
	local me = GUID()
	local best
	for other, rec in pairs(type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}) do
		if other ~= me and type(rec) == "table" then
			local entry = rec[level - 1]
			if type(entry) == "table" and type(entry.at) == "number" and (not best or entry.at < best) then best = entry.at end
		end
	end
	local rec = XPRate.History()
	local mine = rec and rec.start and rec.start.level == level and rec.start.at or nil
	return best, mine
end

-- Any other character with history at all (the tooltip leaves the alt lines out otherwise).
function XPRate.HasAlts()
	local me = GUID()
	for other in pairs(type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}) do
		if other ~= me then return true end
	end
	return false
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local EVENTS = { "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "CHAT_MSG_COMBAT_XP_GAIN", "QUEST_TURNED_IN", "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT" }

-- Away or not now (nil: secret in a chat lockdown, or no API): the session's Away time starts or ends.
local function SyncAway()
	local afk = UnitIsAFK and UnitIsAFK("player")
	if issecret(afk) or type(afk) ~= "boolean" then return end
	local s, t = Session(), XPRate.now()
	if afk and not s.afkSince then
		s.afkSince = t
	elseif not afk and s.afkSince then
		s.afk = (s.afk or 0) + math.max(0, t - s.afkSince)
		s.afkSince = nil
	end
end

local function Prime()
	local cur, max, level = ReadXP()
	if cur then last.xp, last.max, last.level = cur, max, level end
	if not ring.started then ring:Start(XPRate.clock()) end
	Session()
	SyncAway()
end

events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "PLAYER_XP_UPDATE" then
		OnXP()
	elseif event == "PLAYER_FLAGS_CHANGED" then
		Flush() -- (the time up to here was Away or not, as it stood before this change)
		SyncAway()
		Notify()
	elseif event == "PLAYER_LOGOUT" then
		-- A reload (or a logout): the ring rides along in the saved session.
		local s = SpookieUIDB and type(SpookieUIDB.xpSession) == "table" and SpookieUIDB.xpSession
		if s and ring.started then s.ring = ring:Save() end
		Flush()
	elseif event == "PLAYER_LEVEL_UP" then
		local level = ...
		if type(level) == "number" and not issecret(level) then pendingDing = level - 1 end
		-- Time this level starts at 0 now; the /played answer below puts the server's numbers in.
		local total = XPRate.Played()
		if total then Session().played = { total = total, level = 0, at = XPRate.now() } end
		XPRate.QuietPlayed()
	elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
		OnKillLine((...))
	elseif event == "QUEST_TURNED_IN" then
		OnQuestTurnedIn()
	elseif event == "PLAYER_ENTERING_WORLD" then
		local initialLogin = ...
		if initialLogin == true then
			PrunePoints()
			XPRate.NewSession()
			ring:Start(XPRate.clock())
		else
			-- After a reload: the ring as it was (once; a later loading screen finds no copy).
			local s = Session()
			if s.ring then ring:Load(s.ring, XPRate.clock()) end
			s.ring = nil
		end
		Prime()
		-- /played at login; after a reload only when the session has none yet.
		if initialLogin == true or not Session().played then XPRate.QuietPlayed() end
		Notify()
	end
end))

watcher:SetScript("OnEvent", Guard(function(_, event, total, thisLevel)
	if event == "TIME_PLAYED_MSG" then OnPlayed(total, thisLevel) end
end))

-- XPBar.lua turns the data on with the module and hands over its settings.
function XPRate.Refresh(settings)
	db = settings
	local on = settings and settings.enabled and true or false
	if on == active then return end
	active = on
	for _, event in ipairs(EVENTS) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	if on then events:RegisterUnitEvent("PLAYER_FLAGS_CHANGED", "player") else events:UnregisterEvent("PLAYER_FLAGS_CHANGED") end
	if on then
		Prime()
		if not Session().played and IsLoggedIn and IsLoggedIn() then XPRate.QuietPlayed() end
	elseif asking or watching then
		Unmute()
	end
end

function XPRate.Active() return active end

-- For the harness: back to an empty ring and no kill.
function XPRate.ResetForTest()
	ring:Start(XPRate.clock())
	killXP, lastDelta, lastDeltaAt, killPendingAt, pendingDing = nil, nil, nil, nil, nil
	questAt, fallback = nil, nil
	last.xp, last.max, last.level = nil, nil, nil
	flushAt, pendingXP = nil, 0
end
XPRate.PrunePointsForTest = function() PrunePoints() end
XPRate.HandlerForTest = function() return events:GetScript("OnEvent") end
XPRate.SetPendingDing = function(level) pendingDing = level end

--------------------------------------------------------------------------------
-- The Levels list (an overlay of the Experience bars page; own window)
--------------------------------------------------------------------------------

local LIST_ROW = 30
local COLUMNS = { level = 12, took = 60, played = 150, alt = 250, theirs = 380 }
local list -- the overlay frame, once built
local rowPool = {}
local shownGUID

-- A class's colour (ns.ClassColor), the text colour when it is not known.
local function ClassRGB(class)
	return ns.ClassColor(class, Style.Color("text"))
end

local function Characters()
	local out = {}
	for guid, rec in pairs(type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}) do
		if type(rec) == "table" then
			local r, g, b = ClassRGB(rec.class)
			out[#out + 1] = { value = guid, label = rec.name or "?", color = { r, g, b } }
		end
	end
	table.sort(out, function(a, b) return a.label < b.label end)
	return out
end

-- The rows of a character's list, newest level first: { level, took, at, soFar, altTook, altName, altClass, diff }.
function XPRate.LevelRows(guid)
	local rec = XPRate.History(guid)
	local rows = {}
	if not rec then return rows end
	local top = 0
	for key in pairs(rec) do if type(key) == "number" and key > top then top = key end end
	local current = rec.start and rec.start.level
	if guid == GUID() then
		local level = UnitLevel("player")
		if type(level) == "number" and not issecret(level) then current = level end
	end
	if current and current > top then top = current end
	for level = top, 1, -1 do
		local entry = rec[level]
		local row
		if type(entry) == "table" then
			row = { level = level, took = entry.took, at = entry.at }
		elseif level == current and guid == GUID() then
			local total, thisLevel = XPRate.Played()
			if total then row = { level = level, took = thisLevel, at = total, soFar = true } end
		end
		if row then
			row.altTook, row.altName, row.altClass = XPRate.FastestAlt(level, guid)
			if row.took and row.altTook and not row.soFar then row.diff = row.took - row.altTook end
			rows[#rows + 1] = row
		end
	end
	return rows
end

local function Cell(row, x, size, color)
	local fs = Style.Text(row, size or 12, color or "text")
	fs:SetPoint("LEFT", x, 0)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function NewRow(index)
	local row = CreateFrame("Frame", nil, list.child)
	row:SetSize(ns.Panel.CONTENT, LIST_ROW)
	row.hair = Style.Solid(row, "BORDER", "hair")
	row.hair:SetPoint("TOPLEFT", 12, 0)
	row.hair:SetPoint("TOPRIGHT", 0, 0)
	row.hair:SetHeight(1)
	row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.level = Cell(row, COLUMNS.level)
	row.took = Cell(row, COLUMNS.took)
	row.played = Cell(row, COLUMNS.played, 12, "muted")
	row.alt = Cell(row, COLUMNS.alt)
	row.alt:SetWidth(COLUMNS.theirs - COLUMNS.alt - 8)
	row.theirs = Cell(row, COLUMNS.theirs)
	row.you = Style.Text(row, 12, "ok")
	row.you:SetPoint("RIGHT", -12, 0)
	row.you:SetJustifyH("RIGHT")
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self) self.hover:Show() end)
	row:SetScript("OnLeave", function(self) self.hover:Hide() end)
	rowPool[index] = row
	return row
end

function XPRate.RenderLevels()
	if not (list and list:IsShown()) then return end
	local guid = shownGUID or GUID()
	local rec = XPRate.History(guid)
	local rows = XPRate.LevelRows(guid)
	for index, data in ipairs(rows) do
		local row = rowPool[index] or NewRow(index)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -(index - 1) * LIST_ROW)
		row.hair:SetShown(index > 1)
		row.level:SetText(tostring(data.level))
		row.took:SetText(data.took and (XPRate.Span(data.took) .. (data.soFar and "  |cff858a91so far|r" or "")) or "—")
		row.played:SetText(data.at and XPRate.Span(data.at) or "—")
		if data.altName then
			row.alt:SetText(data.altName)
			row.alt:SetTextColor(ClassRGB(data.altClass))
			row.theirs:SetText(XPRate.Span(data.altTook))
		else
			row.alt:SetText("")
			row.theirs:SetText("")
		end
		if data.diff then
			local faster = data.diff <= 0
			row.you:SetText(XPRate.Span(math.abs(data.diff)) .. (faster and " faster" or " slower"))
			row.you:SetTextColor(Style.Color(faster and "ok" or "danger"))
		else
			row.you:SetText("")
		end
		row:Show()
	end
	for index = #rows + 1, #rowPool do rowPool[index]:Hide() end
	list.child:SetHeight(math.max(1, #rows * LIST_ROW))
	list.empty:SetShown(#rows == 0)
	local name = rec and rec.name or ns.PlayerName()
	list.meta:SetText(("%s  \194\183  %d %s"):format(name or "?", #rows, #rows == 1 and "level" or "levels"))
	list.select:SetValue(guid)
end

function XPRate.BuildLevels(frame)
	list = frame
	local title = Style.Text(frame, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("Levels")
	frame.meta = Style.Text(frame, 11, "muted")
	frame.meta:SetPoint("LEFT", title, "RIGHT", 12, -1)
	local done = Widgets.Button(frame, "Done", function() ns.Panel.CloseOverlay("xpBar") end)
	done:SetSize(54, 22)
	done:SetPoint("TOPRIGHT", 0, 2)
	frame.done = done
	frame.select = Widgets.Dropdown(frame, { width = 130, choices = Characters, onChange = function(value)
		shownGUID = value
		XPRate.RenderLevels()
	end })
	frame.select:SetPoint("RIGHT", done, "LEFT", -12, 0)

	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", 0, -36)
	head:SetSize(ns.Panel.CONTENT, 20)
	frame.head = head
	for _, column in ipairs({ { "Level", COLUMNS.level }, { "Took", COLUMNS.took }, { "Played at the end", COLUMNS.played },
		{ "Fastest alt", COLUMNS.alt }, { "Their time", COLUMNS.theirs } }) do
		local fs = Style.Text(head, 11, "muted")
		fs:SetPoint("LEFT", column[2], 0)
		fs:SetText(column[1])
	end
	local you = Style.Text(head, 11, "muted")
	you:SetPoint("RIGHT", -12, 0)
	you:SetText("You")
	local rule = Style.Solid(head, "BORDER", "line")
	rule:SetPoint("BOTTOMLEFT")
	rule:SetPoint("BOTTOMRIGHT")
	rule:SetHeight(1)

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", 0, -60)
	scroll:SetPoint("BOTTOMRIGHT", 0, 22)
	frame.scroll = scroll
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * LIST_ROW * 2)))
	end)
	frame.child = CreateFrame("Frame", nil, scroll)
	frame.child:SetWidth(ns.Panel.CONTENT)
	frame.child:SetHeight(1)
	scroll:SetScrollChild(frame.child)

	frame.empty = Style.Text(frame, 12, "muted")
	frame.empty:SetPoint("TOPLEFT", 12, -72)
	frame.empty:SetText("No levels yet. Each level up is kept from now on, with /played asked quietly.")
	frame.empty:Hide()

	local foot = Style.Text(frame, 11, "muted")
	foot:SetPoint("BOTTOMLEFT", 0, 4)
	foot:SetText("Times count /played on the level, not the clock  \194\183  The menu at the top shows another character")
	frame.foot = foot
end

function XPRate.LevelsShown() return list and list:IsShown() and true or false end
function XPRate.LevelsFrame() return list end
function XPRate.LevelsOnShow()
	shownGUID = GUID()
	XPRate.RenderLevels()
end
function XPRate.LevelsRows()
	local out = {}
	for _, row in ipairs(rowPool) do if row:IsShown() then out[#out + 1] = row end end
	return out
end
