-- Layer (2026-11-15): SpookieUI's own layer swap, speaking LayerSwap's protocol (Modules/Guide/LayerProtocol.lua), so
-- SpookieUI players and LayerSwap players find each other and swap layers together. The user's decisions of 2026-11-15:
-- our own module "..."; a Layer button on the map's rail above SpookieUI's
-- (Modules/Guide/LayerPanel.lua); Host off until the player turns it on once; Hop to a friend; the badge shows the number
-- every player shares; with LayerSwap enabled too, one question, one of them kept.
-- Background, LayerSwap's measurements and what they rest on: data-sources/out/layerswap-research-2026-11-15.md. Every
-- claim about live realms there is LayerSwap's; SpookieProbe's /probe layer (SpookieProbe/LayerCheck.lua) checks them
-- in the game: addon chat restricted, which addon messages go through, the zone search, the layer number.
--
-- From game build 71037 (2026-11-20) the numbers are private: see "Private numbers" below the limits - it overrides
-- Reading, the badge, the layer list, Hop's "want" and how a move is told (0.99.201).
-- The parts:
--   Reading   the game has no layer API: the layer is read from creature GUIDs (target, mouseover, nameplates), one
--             vote per creature, believed when 2 of the last 5 agree (3 to change a layer already believed); player
--             controlled units (pets, totems) never count. A zone border, an instance or a world refresh starts over.
--             The badge shows the id's server part (6843 of 6843-8): the part two players on one layer share
--             (LayerSwap's live measurement of 9 Nov; [guess] stable until the world refreshes - the probe records it).
--   Asker     Swap (a click: the zone search needs one) asks the game who stands in this zone (C_FriendList.SendWho with
--             the map filter, our own question only: Blizzard's who lists are kept from opening meanwhile), then
--             whispers the ask to each of them who stands in this zone (0.99.144: never the rows from other zones):
--             users who answered before first (hosts that can move us first of all), 8 at once, then one a second, at
--             most 49 names; a player asked who never answered is not asked again for 15 min, a host that turned out to
--             share our layer is passed over for 10 min. No ask on a flight path. 2026-11-20: the ask without a layer
--             is never sent (LayerSwap 1.14.38 dropped it too: hosts 1.14.13-1.14.37 invite on it blind, into the
--             asker's own layer); our host still reads it. The wait after the last whisper adapts (QUIET, HOST_WAIT, WAIT_MAX). Blizzard's
--             invite popup stays the player's: nothing here accepts; the ask ends when the popup closes without a
--             group, PARTY_INVITE_CANCEL or INVITED_FOR. After the join the layer is read again; moved: the group
--             is left 3 s later (Leave after a swap); not moved after 15 s with 3 fresh creatures on the old layer: left.
--   Hop       the same ask to one friend or guild member in this zone (LayerPanel's list), "want" their layer when a
--             reply named it.
--   Host      off until the player turns it on (then kept): answers asks in its own zone only, never onto the layer
--             the asker leaves or one it has seen, at most 6 invites in 10 min, 1 s between invites, the same player
--             again after 60 s, a group of 5 at most (pending invites counted), never in an instance, during a world
--             refresh, in combat and 2 s after it (Pause in combat, on), while listed in the group finder (a guest's
--             join would take the listing down), while its own ask waits, or in a group it did not fill. Every
--             user in the asker's zone answers "heard" (at most once in 10 s per asker); Host off answers "-".
--   Both      LayerSwap enabled too: one question in a frame of our own (never a StaticPopup, never Blizzard's Menu),
--             kept for the account (SpookieUIDB.layerChoice). Until it is answered, and while LayerSwap is kept, this
--             module is dormant: nothing registered, nothing sent (two hosts in one client would invite twice).
-- Privacy: other players' names live in memory only, for this session (the asked list, replies, the host's cooldowns);
-- nothing with a name is saved or logged. The book (0.99.145, LayerBook.lua) keeps who answered or moved us across
-- reloads as salted hashes only, and only orders the zone search's rows. Off = free: nothing is made or registered before the module starts, and off
-- it unregisters every event and stops its ticker (docs/harness/offfree.lua, docs/harness/layer.lua).
-- Taint: SendWho only from a click or a typed command; InviteUnit and LeaveParty from events and timers (no
-- restriction on them in this client's API documentation); UninviteUnit (restricted) only from the Host click.

local _, ns = ...

local P = ns.LayerProtocol
local Guard = ns.Guard("layer")
local Plain = ns.Plain

local L = {}
ns.Layer = L

local MODULE_ID = "layer"
L.OTHER = "LayerSwap" -- the addon this one speaks with

-- The limits (research doc section 2 "Hosting, throttles and safety" and "A swap, step by step"; ours where noted).
L.LIMITS = {
	VOTES = 5, STALE = 10,                    -- votes kept; seconds the creatures in view before a refresh do not count
	ASK_GAP = 10,                             -- seconds between two asks
	WHO_WAIT = 8, WHO_LATE = 30,              -- seconds for the zone search to answer (5 until 0.99.139); lists muted at most this long
	WHO_QUIET = 1,                            -- the search answered in the chat: done this long after its last line
	BURST = 8, STEP = 1, ROUNDS = 45, NAMES = 49, -- the whisper burst: 8 at once, then 1 a second, 45 rounds, 49 names
	-- not asked again after no answer (2026-11-20: 15 min as LayerSwap since 1.14.34, 6 h before: a run of clicks still
	-- skips the silent players, and one who installed an addon or whose answer was lost is asked again the same
	-- evening); a host on our layer passed over
	ASKED_FOR = 15 * 60, SAME_FOR = 600,
	INVITE_WAIT = 60,                         -- Hop: give up waiting for an invite
	-- 0.99.144 (the user: "..."): the swap's wait after its last whisper
	-- adapts. No host that can move us heard it: over QUIET seconds after the last whisper (replies came within a second
	-- in the reports; a LayerSwap host on a restricted realm invites with no delay). A host heard: its invite gets
	-- HOST_WAIT seconds from its reply. Never past WAIT_MAX after the last whisper (60 s before, on every ask).
	QUIET = 6, HOST_WAIT = 15, WAIT_MAX = 30,
	-- The invite: Blizzard's popup lasts StaticPopupTimeoutSec (60, Blizzard_StaticPopup/StaticPopup.lua); the ask
	-- waits for the player's accept at most INVITED_FOR, and ends sooner when the popup is gone without a group.
	INVITED_FOR = 65, POPUP_GONE = 2,
	-- after the join; LEAVE_AFTER 6 s from 0.99.410 (LayerSwap 1.14.68, 2 Dec 2026: "auto leave waits 6 seconds ... giving the
	-- move more time to settle"; 3 s before)
	LEAVE_AFTER = 6, JUDGE_AFTER = 15, JUDGE_LAST = 60, FRESH = 3,
	HOST_GAP = 1, PLAYER_GAP = 60, PENDING_FOR = 60, CAP = 6, WINDOW = 600, PARTY = 5,
	COMBAT_REST = 2,                          -- Pause in combat: the host also rests this long after a fight (2026-11-20)
	HEARD_GAP = 10, REASK_FOR = 30,
	BUSY_LAST = 3, OFF_LAST = 6,              -- asks that put a busy / Host-off answer last (0.99.410, LayerSwap 1.14.68)
	PREF_HOLD = 5, PREF_ASK = 120,            -- a host's pair and its invite this far apart; an asker's pair kept for the invite
	-- 0.99.410 (LayerSwap 1.14.68-69): an invite of a host our moved swap reached, LATE_FOR s after the move, is declined
	-- for us (it would take us back); our own host rests MOVED_REST s after the move
	LATE_FOR = 120, MOVED_REST = 20,
	BUDGET = 10, BUDGET_RATE = 1,             -- the client's addon message budget per prefix: 10 at once, then 1 a second
	-- the zone search's slices (0.99.410, LayerSwap 1.14.68, measured 2 Dec 2026: the game ignores the search's class
	-- filter - one class asked, eight answered - and takes a level band and a class in the search TEXT): when the zone's
	-- search fills its LIST_CAP rows, the next clicks ask its BANDS with players in them, the fullest first; a band that
	-- fills again is split in two, a full one-level band (60) one class at a time; a band whose players were all asked
	-- rests BAND_SKIP s. The zone's own search again after PIC_FOR s, or when no band is left.
	LIST_CAP = 50, PIC_FOR = 15 * 60, BAND_SKIP = 15 * 60,
	BANDS = { { 1, 19 }, { 20, 29 }, { 30, 39 }, { 40, 49 }, { 50, 59 }, { 60, 60 } },
	-- Forever's classes (an Undead paladin on the Horde, so none left out by side)
	CLASSES = { "WARRIOR", "PALADIN", "SHAMAN", "HUNTER", "ROGUE", "PRIEST", "MAGE", "WARLOCK", "DRUID" },
}
local LIM = L.LIMITS

-- Private numbers (2026-11-23, after LayerSwap 1.14.41-1.14.47): from game build 71037 (20 Nov 2026) every creature
-- carries a number of its own in its GUID (LayerSwap's author, that evening in Duskwood: 24 creatures, 24 numbers, four
-- of them on one layer). A layer can no longer be read off the creatures, so on such a build:
--   * the number is the first creature's, or the host's (its heard reply) after it moved us or stood with us - only a
--     host's number is shared (by everyone that host moved), and an ask that names it keeps those hosts out;
--   * Swap asks without a read layer; the badge, the layer list and Hop's "want" are gone (nothing to tell apart);
--   * a move is the game's SHARD_TRANSFER after the join (0.6-1.1 s after it, 35 of 35 on 19 Nov 2026, LayerSwap's
--     log); no move REFUSE_AFTER s after the join: the group's phase mark on the host (UnitPhaseReason, the party frame's
--     phase icon) says nil = on our layer, 1 = apart (the game refused the move: its hour's limit, as a rule);
--   * the game moves a character at most MOVES times an hour IN EACH ZONE (0.99.410, LayerSwap 1.14.64's measurement of
--     29 Nov 2026 on build 71139: ten moves in Stonetalon, then refused; ten more in Desolace ten minutes later, then
--     refused; back in Stonetalon 25 min after its tenth, still refused - a join that moves nobody is not counted, nor the
--     game's own change between zones). Counted per character and zone; the zone's hour opens with its first move. A
--     zone used up (ten moves, or the game's refusal) holds Swap there until it opens: an hour from its first move, or
--     CAP_UNSURE after a refusal with fewer than ten moves known (LayerSwap 1.14.68: "you now wait 15 minutes").
L.PRIVATE_BUILD = 71037
L.MOVES, L.MOVES_FOR, L.MOVES_WARN, L.CAP_UNSURE = 10, 3600, 3, 15 * 60 -- (16 joins an hour for the character until 0.99.408)
LIM.REFUSE_AFTER, LIM.SAME_AFTER = 3, 6
function L.Private()
	if L.private == nil then -- (the build does not change within a session; the harness sets it)
		local ok, _, build = pcall(GetBuildInfo)
		L.private = ok and (tonumber(build) or 0) >= L.PRIVATE_BUILD or false
	end
	return L.private
end

-- This character's moves per zone (SpookieUIDB.layerMoves[character] = { zones = { [uiMapID] = { start = server time its
-- hour opened, moves = { times }, hold = server time it opens again } } }): own character keys, zone ids and times only.
-- (The record of 0.99.201-0.99.408, one count for the character, is started over: it counted joins, not moves.)
local function MovesRecord(make)
	if type(SpookieUIDB) ~= "table" or not ns.CharacterKey then return nil end
	local me = ns.CharacterKey()
	local all = type(SpookieUIDB.layerMoves) == "table" and SpookieUIDB.layerMoves or nil
	local c = all and all[me]
	if type(c) ~= "table" or type(c.zones) ~= "table" then
		if not make then return nil end
		all = all or {}
		SpookieUIDB.layerMoves = all
		c = { zones = {} }
		all[me] = c
	end
	return c
end
local function ZoneRecord(zone, make)
	local c = zone and MovesRecord(make)
	if not c then return nil end
	local z = c.zones[zone]
	if type(z) ~= "table" or type(z.start) ~= "number" or type(z.moves) ~= "table" then
		if not make then return nil end
		z = { start = GetServerTime(), moves = {} }
		c.zones[zone] = z
	end
	return z
end
-- The moves used in the zone's hour now, and the seconds until it opens again (0, 0 when nothing runs). A hold (the
-- game's refusal) counts as all used.
local function RunState(z, now)
	if not z then return 0, 0 end
	if type(z.hold) == "number" and now < z.hold then return L.MOVES, z.hold - now end
	local n = 0
	for _, at in ipairs(z.moves) do
		if type(at) == "number" and at >= z.start then n = n + 1 end
	end
	local closes = z.start + L.MOVES_FOR
	if now >= closes then return 0, 0 end
	return n, closes - now
end
-- zone: the zone-level uiMapID, the one we stand in when left out
function L.MovesUsed(zone)
	return RunState(ZoneRecord(zone or L.Zone(), false), GetServerTime())
end
-- The game refused a move in this zone and the hold runs: true and the seconds left. Only this stops Swap (0.99.448:
-- report 20261208-074428 - Swap was greyed after the tenth counted move in Stranglethorn, yet the game moved the
-- player again once the count was cleared: 12 moves there in 26 minutes, and not one refusal in any report so far
-- (1033 moves). The count stays, as a number for the player.)
function L.Held(zone)
	local z = ZoneRecord(zone or L.Zone(), false)
	local now = GetServerTime()
	if z and type(z.hold) == "number" and now < z.hold then return true, z.hold - now end
	return false, 0
end
local function CountMove(zone)
	zone = zone or L.Zone()
	local z = ZoneRecord(zone, true)
	if not z then return end
	local now = GetServerTime()
	if select(2, RunState(z, now)) == 0 then z.start, z.hold = now, nil end
	z.moves[#z.moves + 1] = now
	while z.moves[1] and (type(z.moves[1]) ~= "number" or now - z.moves[1] > 2 * L.MOVES_FOR) do table.remove(z.moves, 1) end
	-- zones with nothing of the last two hours go
	local c = MovesRecord(false)
	for id, other in pairs(c and c.zones or {}) do
		if type(other) ~= "table" or ((tonumber(other.hold) or 0) < now and now - (tonumber(other.start) or 0) > 2 * L.MOVES_FOR) then c.zones[id] = nil end
	end
end
L.CountMove = CountMove
-- The game refused a move here: the zone holds until its hour is over - an hour from its first move when its ten are
-- known, else CAP_UNSURE from now (LayerSwap 1.14.68).
local function Refused(zone)
	local z = ZoneRecord(zone or L.Zone(), true)
	if not z then return end
	local now = GetServerTime()
	local used = RunState(z, now)
	z.hold = (used >= L.MOVES) and (z.start + L.MOVES_FOR) or (now + L.CAP_UNSURE)
end
L.Refused = Refused

local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3

local db -- this module's settings, from Start
local events -- the one event frame, made at Start
local ticker -- the burst's ticker, only while an ask whispers

-- Everything this session knows (memory only; names never leave it).
local S
local function Fresh()
	S = {
		running = false, dormant = nil,   -- dormant: "ask" (the question waits), "other" (LayerSwap is used), "reload"
		zone = nil, zoneName = nil, current = nil, votes = {}, voted = {}, seen = {}, stale = nil, evictAt = nil,
		ask = nil, lastAskAt = -1000, asked = {}, sameHost = {}, users = {}, zoneLv = {},
		lastResult = nil,                  -- { text, kind, at } after an ask ends
		host = { lastInviteAt = -1000, last = {}, pending = {}, hosted = {}, sent = {}, heardAt = {}, leaves = {}, prefOf = {} },
		prefWait = {}, prefSeen = {},      -- a host's pair note and its invite, paired (L.PrefHeard / PrefInvite)
		budget = LIM.BUDGET, budgetAt = 0, whoMuted = {}, whoInFlight = nil,
		stats = { asks = 0, whispers = 0, heard = 0, invites = 0, answered = 0, refused = 0 },
	}
end
Fresh()

local function Now() return GetTime() end
local function Print(text) ns.Print(text) end

local function Settings() return db or (ns.GetDB and ns.GetDB(MODULE_ID)) or {} end
function L.Hosting() return Settings().host == true and S.running end

--------------------------------------------------------------------------------
-- The game, read safely
--------------------------------------------------------------------------------

local function InInstance()
	local inside = Plain((IsInInstance()))
	return inside == true
end

local function InCombat() return InCombatLockdown() and true or false end

-- On a flight path (2026-11-20): an ask sent in the air is answered by a host of the zone below, and the player is
-- elsewhere by the join.
local function OnTaxi()
	local fn = rawget(_G, "UnitOnTaxi")
	if type(fn) ~= "function" then return false end
	local ok, on = pcall(fn, "player")
	return ok and Plain(on) == true
end

-- Listed in the group finder (2026-11-20): a guest's join would take the host's listing down.
local function Listed()
	local api = rawget(_G, "C_LFGList")
	if type(api) ~= "table" or type(api.HasActiveEntryInfo) ~= "function" then return false end
	local ok, on = pcall(api.HasActiveEntryInfo)
	return ok and Plain(on) == true
end

-- The zone-level map the player stands in (a cave or a building counts as its zone), and its name.
function L.ZoneOf()
	local id = Plain(C_Map.GetBestMapForUnit("player"), "number")
	if not id or id <= 0 then return nil end
	local zone = id
	for _ = 1, 6 do
		local info = C_Map.GetMapInfo(zone)
		local kind = info and Plain(info.mapType, "number")
		if not kind then break end
		if kind == ZONE_TYPE then return zone, Plain(info.name, "string") end
		local up = Plain(info.parentMapID, "number")
		if kind < ZONE_TYPE or not up or up <= 0 then break end
		zone = up
	end
	local info = C_Map.GetMapInfo(id)
	-- A continent or the world is no zone (report 20261207-220952: right after a loading screen the game named Eastern
	-- Kingdoms, 1415; Swap then searched z-"..." in Badlands and found nobody, for good): not read yet.
	local kind = info and Plain(info.mapType, "number")
	-- A continent as the best map (report 20261218-022738: in the cave outside Wailing Caverns the game named Kalimdor,
	-- 1414, and Swap stayed grey): the zone under the player's spot on that continent, if the game places one there.
	if kind and kind < ZONE_TYPE and C_Map.GetMapInfoAtPosition then
		local pos = C_Map.GetPlayerMapPosition(id, "player")
		local x, y
		if pos then
			x, y = pos.x, pos.y
			if pos.GetXY then x, y = pos:GetXY() end
			x, y = Plain(x, "number"), Plain(y, "number")
		end
		local at = x and y and C_Map.GetMapInfoAtPosition(id, x, y)
		local zone = at and Plain(at.mapID, "number")
		for _ = 1, 6 do
			local zi = zone and C_Map.GetMapInfo(zone)
			local zk = zi and Plain(zi.mapType, "number")
			if not zk or zk < ZONE_TYPE then break end
			if zk == ZONE_TYPE then return zone, Plain(zi.name, "string") end
			zone = Plain(zi.parentMapID, "number")
		end
	end
	if kind and kind < ZONE_TYPE then return nil end
	return id, info and Plain(info.name, "string") or nil
end

-- The player's spot on the zone map (0-1), for the ask's position.
local function Spot(zone)
	if not zone then return nil end
	local pos = C_Map.GetPlayerMapPosition(zone, "player")
	if not pos then return nil end
	local x, y = pos.x, pos.y
	if pos.GetXY then x, y = pos:GetXY() end
	return Plain(x, "number"), Plain(y, "number")
end

local function MyName() return ns.PlayerName() end

-- Our Preferred Play pair "<language>.<location>" (Options > Social; 0.99.410, LayerSwap 1.14.70: the game places a player
-- outside a group by it, so a host of another pair can move us back once its group is left). nil while the game has not
-- given it: asked for once a session, as the game's own options page does. Read only.
function L.PrefKey()
	local api = rawget(_G, "C_AccountServices")
	if type(api) ~= "table" or type(api.GetPreferredPlaySettings) ~= "function" then return nil end
	local ok, loaded, lang, loc = pcall(api.GetPreferredPlaySettings)
	loaded, lang, loc = Plain(loaded), Plain(lang, "number"), Plain(loc, "number")
	if not ok or loaded ~= true or not lang or not loc or lang < 0 or loc < 0 or lang % 1 ~= 0 or loc % 1 ~= 0 then
		if not L.prefAsked and type(api.RequestPreferredPlaySettings) == "function" then
			L.prefAsked = true
			pcall(api.RequestPreferredPlaySettings)
		end
		return nil
	end
	return ("%d.%d"):format(lang, loc)
end

-- The group as short names (without the player); nil in a raid or when a member cannot be read.
local function Members()
	local list = {}
	if not IsInGroup() then return list end
	if IsInRaid() then return nil end
	for i = 1, LIM.PARTY - 1 do
		local unit = "party" .. i
		if UnitExists(unit) then
			local first, surname = UnitName(unit)
			first, surname = Plain(first, "string"), Plain(surname, "string")
			if not first then return nil end
			local name = first
			if surname and surname ~= "" and not first:find(surname, 1, true) then
				local consts = Constants and Constants.CharacterNameSeparatorConsts
				local sep = consts and consts.CHARACTERNAME_SURNAME_SEPARATOR
				name = first .. ((type(sep) == "string" and sep ~= "") and sep or " ") .. surname
			end
			list[#list + 1] = P.Short(name)
		end
	end
	return list
end

local function IsLeader() return UnitIsGroupLeader("player") and true or false end

-- The world refresh countdown: announced by SHARD_TRANSFER_IMMINENT, or the game's own timer.
local function Refreshing()
	if S.evictAt and Now() < S.evictAt then return true end
	local left = Plain(rawget(_G, "GetEvictionTimeRemaining") and GetEvictionTimeRemaining(), "number")
	return left ~= nil and left > 0
end

--------------------------------------------------------------------------------
-- The changed hook: the panel and the badge redraw (LayerPanel.lua sets it)
--------------------------------------------------------------------------------

local listeners = {}
function L.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
	for _, fn in ipairs(listeners) do Guard(fn)() end
end
L.Changed = Changed

--------------------------------------------------------------------------------
-- Reading the layer
--------------------------------------------------------------------------------

function L.Current() return S.current end
function L.Key() return P.Key(S.current) end
function L.Zone() return S.zone, S.zoneName end

local function ClearReading()
	S.current, S.votes, S.voted = nil, {}, {}
end

-- A new zone (or an instance): the layer is the zone's, read again.
local function ZoneCheck()
	local zone, name = nil, nil
	if not InInstance() then zone, name = L.ZoneOf() end
	if zone ~= S.zone then
		S.zone, S.zoneName = zone, name
		ClearReading()
		Changed()
	end
end


local Moved -- below: the asker's join moved the player

-- The layers you have been on (2026-11-15, the user: "..."): the newest first, each the
-- layer number and the zone's map id with when it was first and last read, at most HISTORY_MAX, none older than
-- HISTORY_FOR. Kept for the account in SpookieUIDB.layerHistory - numbers, zone ids and times only, never a name.
L.HISTORY_MAX, L.HISTORY_FOR = 12, 24 * 3600
function L.History()
	if type(SpookieUIDB) ~= "table" then return {} end
	local list = type(SpookieUIDB.layerHistory) == "table" and SpookieUIDB.layerHistory or {}
	local now, kept = GetServerTime(), {}
	for _, e in ipairs(list) do
		if type(e) == "table" and type(e.key) == "string" and type(e.zone) == "number" and type(e.last) == "number"
			and now - e.last <= L.HISTORY_FOR and #kept < L.HISTORY_MAX then
			kept[#kept + 1] = { key = e.key, zone = e.zone, first = tonumber(e.first) or e.last, last = e.last }
		end
	end
	SpookieUIDB.layerHistory = kept
	return kept
end
local function Remember(id)
	if not (S.zone and id) or type(SpookieUIDB) ~= "table" then return end
	local key, list = P.Key(id), L.History()
	local now = GetServerTime()
	local top = list[1]
	if top and top.key == key and top.zone == S.zone then top.last = now return end
	table.insert(list, 1, { key = key, zone = S.zone, first = now, last = now })
	while #list > L.HISTORY_MAX do table.remove(list) end
end

local function SetCurrent(id)
	local was = S.current
	S.current = id
	if S.zone then
		S.seen[S.zone] = S.seen[S.zone] or {}
		S.seen[S.zone][P.Key(id)] = true
	end
	if L.Private() then -- (a number of one creature or one host: no layer list, and a move is the game's word)
		if not P.SameLayer(was, id) then Changed() end
		return
	end
	Remember(id)
	local ask = S.ask
	if ask and ask.phase == "joined" and ask.from and not P.SameLayer(ask.from, id) then Moved(id) end
	if not P.SameLayer(was, id) then Changed() end
end

-- One creature's GUID: a vote.
function L.Observe(unit)
	if not S.running or not S.zone then return end
	local guid = Plain(UnitGUID(unit), "string")
	local id = guid and P.IdOfGuid(guid)
	if not id then return end
	if Plain(UnitPlayerControlled(unit)) == true then return end
	local now = Now()
	if S.stale and now < S.stale.untilAt and S.stale.guids[guid] then return end
	local ask = S.ask
	if ask and ask.phase == "joined" and ask.from and P.SameLayer(id, ask.from) and not ask.readGuid[guid] and (ask.beforeJoin[guid] == nil) then
		-- a creature first read after the join, still on the layer we left: the join did not move us (yet)
		ask.readGuid[guid] = true
		ask.fresh = ask.fresh + 1
	end
	if S.voted[guid] then return end
	S.voted[guid] = now
	if L.Private() then -- every creature its own number: the first one stands until a host's number replaces it
		if not S.current then SetCurrent(id) end
		return
	end
	local votes = S.votes
	votes[#votes + 1] = id
	if #votes > LIM.VOTES then table.remove(votes, 1) end
	if S.current and P.SameLayer(id, S.current) then return end
	local agree = 0
	for _, v in ipairs(votes) do if P.SameLayer(v, id) then agree = agree + 1 end end
	if agree >= (S.current and 3 or 2) then SetCurrent(id) end
end

-- Every unit in view, once (a click that needs the layer, a re-read after a join).
function L.Scan()
	if not S.running then return end
	L.Observe("target")
	L.Observe("mouseover")
	for i = 1, 40 do
		local unit = "nameplate" .. i
		if UnitExists(unit) then L.Observe(unit) end
	end
end

-- A world refresh moved us (SHARD_TRANSFER): the creatures in view still carry the old layer for a while.
local function Transferred()
	local guids = {}
	for guid in pairs(S.voted) do guids[guid] = true end
	S.stale = { untilAt = Now() + LIM.STALE, guids = guids }
	S.evictAt = nil
	local ask = S.ask
	if ask and ask.phase == "joined" then ask.transferAt = Now() end
	ClearReading()
	if L.Private() and ask and ask.phase == "joined" then
		-- the move in the host's group: our layer is the host's now, and its number is the one it said
		local said = ask.inviter and ask.heard[ask.inviter]
		if said and said.layer then SetCurrent(said.layer) end
		Moved(S.current)
		return
	end
	Changed()
end

-- The group's phase mark on the swap's host (UnitPhaseReason: nil with us, 1 on another layer); nil when the host is not
-- in the group (yet) or the game does not say.
local function HostMark(ask)
	local UnitPhaseReason = rawget(_G, "UnitPhaseReason")
	if not (ask and ask.inviter and UnitPhaseReason) then return nil end
	for i = 1, 4 do
		local unit = "party" .. i
		local name = UnitExists(unit) and UnitName(unit) or nil -- (one value: UnitName's realm is not Plain's type)
		if name and P.Short(Plain(name, "string")) == ask.inviter then
			local ok, r = pcall(UnitPhaseReason, unit)
			if not ok then return nil end
			r = Plain(r)
			if r == nil then return "here" end
			return r == 1 and "apart" or nil
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Sending: one budget per prefix, shared by the asker and the host's replies
--------------------------------------------------------------------------------

local function Budget()
	local now = Now()
	S.budget = math.min(LIM.BUDGET, S.budget + (now - S.budgetAt) * LIM.BUDGET_RATE)
	S.budgetAt = now
	return S.budget
end

-- One whisper; true when the client took it. 3 (throttled) gives the budget back to zero; a refusal of the whisper
-- route itself (4: the chat type) stops whispers for the session.
local function Whisper(text, to)
	if Budget() < 1 then return false, "budget" end
	S.budget = S.budget - 1
	local ok, result = pcall(C_ChatInfo.SendAddonMessage, P.PREFIX, text, "WHISPER", to)
	result = ok and Plain(result) or nil
	if result == nil or result == 0 or result == true then return true end
	if result == 3 then S.budget = 0 return false, "throttle" end
	if result == 4 then S.whispersRefused = true end
	S.stats.refused = S.stats.refused + 1
	return false, "refused"
end
L.Whisper = Whisper

--------------------------------------------------------------------------------
-- The asker
--------------------------------------------------------------------------------

local function StopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end

local function Finish(text, kind)
	StopTicker()
	S.lastResult = text and { text = text, kind = kind or "info", at = Now() } or nil
	S.ask = nil
	Changed()
end
L.Finish = Finish

-- Blizzard's who lists open their window on any who answer (LFGWhoListMixin:UpdateWhoList calls ShowUIPanel): while our
-- own question is out, the ones not on screen are kept from the event, and given it back after.
local WHO_LISTS = { "LFGWhoListFrame", "FriendsFrame" }
local function Hush()
	for _, name in ipairs(WHO_LISTS) do
		local frame = rawget(_G, name)
		if type(frame) == "table" and frame.IsEventRegistered and not S.whoMuted[name] then
			local okR, registered = pcall(frame.IsEventRegistered, frame, "WHO_LIST_UPDATE")
			local okV, visible = pcall(frame.IsVisible, frame)
			if okR and registered == true and okV and visible ~= true and pcall(frame.UnregisterEvent, frame, "WHO_LIST_UPDATE") then
				S.whoMuted[name] = frame
			end
		end
	end
end
local function Unhush()
	for name, frame in pairs(S.whoMuted) do
		pcall(frame.RegisterEvent, frame, "WHO_LIST_UPDATE")
		S.whoMuted[name] = nil
	end
	if events then
		events:UnregisterEvent("WHO_LIST_UPDATE")
		events:UnregisterEvent("CHAT_MSG_SYSTEM")
		events:UnregisterEvent("UI_ERROR_MESSAGE")
	end
	S.whoInFlight = nil
	if C_FriendList.SetWhoToUi then
		local open = false
		for _, name in ipairs({ "LFGWhoListFrame", "WhoFrame" }) do
			local frame = rawget(_G, name)
			if type(frame) == "table" and frame.IsVisible and select(2, pcall(frame.IsVisible, frame)) == true then open = true end
		end
		if not open then pcall(C_FriendList.SetWhoToUi, false) end
	end
end


-- The search recorder (0.99.139; the user: "..."): each Swap's steps, no names - what SendWho was
-- given and said, which events came and when, what the list held at the end, the result. The last TRACE_MAX, in memory;
-- /spookie layer status prints the last; SpookieProbe's layer check reads SpookieUI_LayerTrace() into its reports.
local TRACE_MAX = 5
local function Trace(ask, kind, fields)
	local t = ask and ask.trace
	if not t then return end
	local e = { e = kind, s = math.floor((Now() - ask.at) * 100 + 0.5) / 100 }
	for k, v in pairs(fields or {}) do e[k] = v end
	if #t.steps < 40 then t.steps[#t.steps + 1] = e end
end
-- A system or error line as it may be kept: player links and quoted names out.
local function Clean(text)
	text = Plain(text, "string")
	if not text then return nil end
	text = text:gsub("|Hplayer:[^|]*|h[^|]*|h", "<player>"):gsub("'[^']*'", "'?'"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return text:sub(1, 80)
end
function SpookieUI_LayerTrace()
	local out = {}
	for i, t in ipairs(S.traces or {}) do out[i] = t end
	return out
end

-- 0.99.144: the ask ends with a status key; its trace keeps the key and when (the reports of 0.99.140-0.99.143 stopped
-- at "asking": what came after a search - replies, invites, the move - was never recorded).
local function Mark(ask, key)
	local t = ask and ask.trace
	if not t then return end
	t.result = key
	t.endS = math.floor((Now() - ask.at) * 10 + 0.5) / 10
end
local function End(key, fields)
	Mark(S.ask, key)
	Finish(nil)
	local r = { key = key, at = Now() }
	for k, v in pairs(fields or {}) do r[k] = v end
	S.lastResult = r
	Changed()
end
L.End = End

-- Why a swap cannot start now (a status key), or nil.
function L.Blocked()
	if not S.running then return S.dormant and "dormant" or "off" end
	if InInstance() then return "instance" end
	if InCombat() then return "combat" end -- (the "r2" rules: no ask in a fight)
	if not S.zone then return "nozone" end
	if OnTaxi() then return "taxi" end
	if IsInGroup() and not (S.ask and S.ask.joined) then return "group" end
	if Refreshing() then return "refresh" end
	if S.whispersRefused then return "refused" end
	-- (the game refused a move here: it would refuse the next too; another zone swaps at once. Since 0.99.448 only a
	-- refusal holds - our own count of ten blocked swaps the game still allowed, L.Held)
	if L.Private() and L.Held() then return "cap" end
	return nil
end

-- The ask's text for one player: leaving our layer, or to the one wanted, with our spot.
local function AskText(want)
	local x, y = Spot(S.zone)
	return P.Ask({ zone = S.zone, want = want, avoid = (not want) and S.current or nil, x = x, y = y, pref = L.PrefKey() })
end

-- The zone's slices (LIM.BANDS above): S.zoneLv[zone] = { at = its own search, queue = { band ... }, seen = { key = at } }.
function L.BandKey(b) return b[1] .. "-" .. b[2] .. (b.cls and (" " .. b.cls) or "") end
-- A class as the search text takes it, in the client's words ('c-"Warrior"').
function L.ClassTerm(cls)
	local names = rawget(_G, "LOCALIZED_CLASS_NAMES_MALE")
	local name = type(names) == "table" and Plain(names[cls], "string") or nil
	if not name or name == "" then name = cls:sub(1, 1) .. cls:sub(2):lower() end
	local tag = Plain(rawget(_G, "WHO_TAG_CLASS"), "string")
	return ((tag and tag ~= "") and tag or "c-") .. '"' .. name .. '"'
end
-- The next band to ask in this zone, or nil: the zone's own search (first, again after PIC_FOR, or none left).
function L.NextBand(zone, now)
	local z = zone and S.zoneLv[zone]
	if not (z and z.at and now - z.at < LIM.PIC_FOR) then return nil end
	while #z.queue > 0 do
		local b = z.queue[1]
		local seen = z.seen[L.BandKey(b)]
		if not (seen and now - seen < LIM.BAND_SKIP) then return b end
		table.remove(z.queue, 1)
	end
	return nil
end
-- What a search answered: n rows in all (the game sends LIST_CAP at most), their levels and classes.
local function BandResult(ask, n, levels, classes)
	local zone, now = ask.zone, Now()
	if not zone then return end
	local z = S.zoneLv[zone] or { seen = {}, queue = {} }
	S.zoneLv[zone] = z
	local b = ask.band
	if not b then
		z.at = now
		z.queue = {}
		if n >= LIM.LIST_CAP then
			local count = {}
			for _, lv in ipairs(levels) do
				for i, band in ipairs(LIM.BANDS) do if lv >= band[1] and lv <= band[2] then count[i] = (count[i] or 0) + 1 end end
			end
			for i, band in ipairs(LIM.BANDS) do z.queue[#z.queue + 1] = { band[1], band[2], n = count[i] or 0 } end
			table.sort(z.queue, function(x, y) return x.n > y.n or (x.n == y.n and x[1] > y[1]) end)
		end
		return
	end
	local split
	if n >= LIM.LIST_CAP and b[2] > b[1] then
		local mid = math.floor((b[1] + b[2]) / 2)
		split = { { b[1], mid }, { mid + 1, b[2] } }
	elseif n >= LIM.LIST_CAP and not b.cls then
		split = {}
		for i, cls in ipairs(LIM.CLASSES) do split[#split + 1] = { b[1], b[2], cls = cls, n = classes[cls] or 0, i = i } end
		table.sort(split, function(x, y) return x.n > y.n or (x.n == y.n and x.i < y.i) end)
	end
	for i, q in ipairs(z.queue) do if q == b then table.remove(z.queue, i) break end end
	if split then
		for i = #split, 1, -1 do table.insert(z.queue, 1, split[i]) end
		Trace(ask, "split", { band = L.BandKey(b), n = #split })
	elseif n == 0 then
		z.seen[L.BandKey(b)] = now
	else
		ask.bandOpen = true -- (done once its players were all whispered: Round)
		table.insert(z.queue, 1, b)
	end
end

-- Swap: from a click or a typed command (the zone search needs one). Returns true when the ask started, else false and
-- the status key.
function L.Swap()
	ZoneCheck() -- (the zone as it is now: a read at a loading screen can be stale)
	local why = L.Blocked()
	if why then S.lastResult = { key = why, at = Now() } Changed() return false, why end
	if S.ask then return false, "busy" end
	local now = Now()
	-- 0.99.624 (report 20261224-050041: "..." - the layer trace: an
	-- ask at 05:00:27 ended "empty", then every press inside the ten seconds between two asks was dropped without a
	-- word): a press inside the gap is answered - the bar counts the seconds left (L.WaitLeft, LayerPanel.lua). The
	-- search itself needs a press of its own (C_FriendList.SendWho is HasRestrictions: never from a timer), so the
	-- press after the gap starts it.
	if now - S.lastAskAt < LIM.ASK_GAP then
		S.waitShown = S.lastAskAt + LIM.ASK_GAP
		Changed()
		return false, "wait"
	end
	S.waitShown = nil
	if not S.current then L.Scan() end
	-- (private numbers: no layer to read first - the ask names the one number we hold, if any)
	if not S.current and not L.Private() then S.lastResult = { key = "unread", at = now } Changed() return false, "unread" end
	S.lastAskAt = now
	S.stats.asks = S.stats.asks + 1
	-- the zone search: the whole zone, then its bands (L.NextBand)
	local band = L.NextBand(S.zone, now)
	local class = band and band.cls or nil
	local ask = { id = S.stats.asks, via = "swap", at = now, zone = S.zone, from = S.current, phase = "who",
		queue = {}, sent = 0, rounds = 0, heard = {}, nHeard = 0, nHosts = 0, nSame = 0, readGuid = {}, beforeJoin = {}, fresh = 0 }
	S.ask = ask
	ask.band = band
	ask.trace = { at = date("%H:%M:%S"), zone = S.zone, class = class or 0, band = band and L.BandKey(band) or nil, steps = {} }
	S.traces = S.traces or {}
	table.insert(S.traces, 1, ask.trace)
	while #S.traces > TRACE_MAX do table.remove(S.traces) end
	ask.n0 = Plain(C_FriendList.GetNumWhoResults(), "number") or 0
	Hush()
	local hushed = 0
	for _ in pairs(S.whoMuted) do hushed = hushed + 1 end
	-- the answer as the who list (WHO_LIST_UPDATE), or as chat lines (CHAT_MSG_SYSTEM) on a client that sends it there;
	-- a refusal as a red error (UI_ERROR_MESSAGE)
	events:RegisterEvent("WHO_LIST_UPDATE")
	events:RegisterEvent("CHAT_MSG_SYSTEM")
	events:RegisterEvent("UI_ERROR_MESSAGE")
	S.whoInFlight = ask
	ask.sysRows = {}
	if ns.LayerQuiet then ns.LayerQuiet.AskStarted() end
	if C_FriendList.SetWhoToUi then pcall(C_FriendList.SetWhoToUi, true) end
	local term = (rawget(_G, "WHO_TAG_ZONE") or "z-") .. '"' .. (S.zoneName or "") .. '"'
	if not S.zoneName then term = "" end
	if band then term = (term ~= "" and (term .. " ") or "") .. band[1] .. "-" .. band[2] end
	if class then term = term .. " " .. L.ClassTerm(class) end
	local origin = (Enum and Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social) or 1
	local filters = { classIDs = {}, raceIDs = {}, uiMapIDs = { S.zone } }
	local ok, err = pcall(C_FriendList.SendWho, term, origin, filters)
	Trace(ask, "send", { ok = ok, err = (not ok) and Clean(tostring(err)) or nil, named = S.zoneName ~= nil, hushed = hushed,
		n0 = ask.n0, toUi = C_FriendList.SetWhoToUi ~= nil })
	if not ok then
		ask.trace.result = "nowho"
		Unhush()
		Finish(nil)
		S.lastResult = { key = "nowho", at = now }
		Changed()
		return false, "nowho"
	end
	-- No answer within WHO_WAIT: the ask ends, but Blizzard's who lists stay kept from the event and our handler stays
	-- until WHO_LATE, so a late answer is ours to swallow: it would open the group finder (ShowUIPanel), even in combat.
	C_Timer.After(LIM.WHO_WAIT, Guard(function()
		if S.ask == ask and ask.phase == "who" then
			-- no event in time: the list may hold the answer anyway (filled without an event reaching us)
			local n = Plain(C_FriendList.GetNumWhoResults(), "number") or 0
			Trace(ask, "timeout", { n = n })
			if n > 0 and L.WhoAnswered("poll") then return end
			ask.trace.result = "nowho"
			Finish(nil)
			S.lastResult = { key = "nowho", at = Now() }
			Changed()
		end
	end))
	C_Timer.After(LIM.WHO_LATE, Guard(function() if S.whoInFlight == ask then Unhush() end end))
	Changed()
	return true
end

-- Hop: the ask to one friend or guild member (LayerPanel's list), from a click.
function L.Hop(name)
	local why = L.Blocked()
	if why then S.lastResult = { key = why, at = Now() } Changed() return false, why end
	if S.ask or type(name) ~= "string" then return false, "busy" end
	if not S.current then L.Scan() end
	local now = Now()
	S.stats.asks = S.stats.asks + 1
	local known = S.users[P.Short(name)]
	-- (private numbers: the friend's number is its own, no host holds it - joining the friend moves us anyway)
	local want = not L.Private() and known and known.layer and not P.SameLayer(known.layer, S.current) and known.layer or nil
	local ask = { id = S.stats.asks, via = "hop", target = P.Short(name), at = now, zone = S.zone, from = S.current,
		phase = "waiting", queue = {}, sent = 0, rounds = 0, heard = {}, nHeard = 0, nHosts = 0, nSame = 0,
		readGuid = {}, beforeJoin = {}, fresh = 0 }
	S.ask = ask
	S.lastAskAt = now
	-- our own send budget empty is a wait, not a refusal (audit 2026-11-29)
	local sentOk, why = Whisper(AskText(want), name)
	if not sentOk then
		if why == "budget" or why == "throttle" then End("wait") return false, "wait" end
		End("refused") return false, "refused"
	end
	ask.sent = 1
	S.stats.whispers = S.stats.whispers + 1
	C_Timer.After(LIM.INVITE_WAIT, Guard(function()
		if S.ask == ask and ask.phase == "waiting" then End("hopnone", { name = ask.target }) end
	end))
	Changed()
	return true
end

-- Blizzard's invite popup is up: StaticPopup1-4 read (shown, and the dialog's which), and the group finder's role popup
-- (GameEvent.HandlePartyInviteRequest shows one of them). Read only: never hidden, answered or hooked here (the
-- rulebook's StaticPopup rules). nil when the client has none of these frames (nothing to tell from).
local function InvitePopupUp()
	local any = false
	for i = 1, 4 do
		local popup = rawget(_G, "StaticPopup" .. i)
		if type(popup) == "table" and popup.IsShown then
			any = true
			if Plain(popup:IsShown()) == true and rawget(popup, "which") == "PARTY_INVITE" then return true end
		end
	end
	local lfg = rawget(_G, "LFGInvitePopup")
	if type(lfg) == "table" and lfg.IsShown then
		any = true
		if Plain(lfg:IsShown()) == true then return true end
	end
	if not any then return nil end
	return false
end
L.InvitePopupUp = InvitePopupUp

local Joined -- below: a group joined
local Known, CloseInvite -- below: a friend or guildmate; the invite window closed after a decline

-- The wait after the whispers, and the wait for the player's accept: checked once a second by the ask's ticker.
--   waiting  (a Swap) ends QUIET after the last whisper when no host that can move us heard it, else HOST_WAIT after
--            the last such host's reply, never past WAIT_MAX (a Hop keeps its own INVITE_WAIT timer)
--   invited  (0.99.144, the user's screenshot: the bar stuck on "...", Swap grey for good - nothing but
--            GROUP_JOINED ended this phase): in a group, the join; the popup gone POPUP_GONE seconds without a group
--            (declined, or it ran out), or INVITED_FOR passed: the ask ends ("inviteend") and Swap is free again
local function Watch(ask)
	local now = Now()
	if ask.phase == "waiting" then
		if ask.via ~= "swap" or not ask.doneAt then return end
		local endAt = ask.doneAt + LIM.QUIET
		if ask.hostAt then endAt = math.max(endAt, ask.hostAt + LIM.HOST_WAIT) end
		endAt = math.min(endAt, ask.doneAt + LIM.WAIT_MAX)
		if now >= endAt - 0.001 then
			End((ask.sameDeclined or 0) > 0 and "onlysame" or (ask.nMovers or 0) > 0 and "nomove" or (ask.nHeard > 0 and "nohost" or "nobody"), { heard = ask.nHeard })
		end
	elseif ask.phase == "invited" then
		local since = now - (ask.invitedAt or now)
		if IsInGroup() then
			if since >= LIM.POPUP_GONE then Joined() end -- (GROUP_JOINED did not reach us)
			return
		end
		if since >= LIM.INVITED_FOR then End("inviteend") return end
		if InvitePopupUp() == false then
			ask.popupGone = ask.popupGone or now
			if since >= LIM.POPUP_GONE and now - ask.popupGone >= LIM.POPUP_GONE - 0.001 then End("inviteend") end
		else
			ask.popupGone = nil
		end
	end
end

-- The ask's ticker, once a second while it whispers, waits or waits for the accept.
local function Tick()
	if not ticker then ticker = C_Timer.NewTicker(LIM.STEP, Guard(L.Round)) end
end

-- The whisper rounds: up to BURST now (the budget allowing), then one a second, until the list is done, an invite came,
-- or ROUNDS passed. Then Watch ends the wait.
local function Round()
	local ask = S.ask
	if not ask then StopTicker() return end
	if ask.phase == "waiting" or ask.phase == "invited" then Watch(ask) return end
	if ask.phase ~= "asking" then StopTicker() return end
	ask.rounds = ask.rounds + 1
	local n = 0
	local cap = ask.rounds == 1 and LIM.BURST or 1
	while #ask.queue > 0 and n < cap do
		local name = ask.queue[1]
		local ok, why = Whisper(ask.line, name)
		if not ok then
			if why == "refused" and S.whispersRefused then
				End("refused") return
			end
			if why ~= "refused" then break end -- the budget or the throttle: next round
			-- one name the game would not send to (any other result code): passed over, the queue goes on (audit 2026-11-29)
			table.remove(ask.queue, 1)
			S.asked[name] = Now()
		else
			table.remove(ask.queue, 1)
			S.asked[name] = Now()
			ask.sent = ask.sent + 1
			S.stats.whispers = S.stats.whispers + 1
			n = n + 1
		end
	end
	if #ask.queue == 0 or ask.rounds >= LIM.ROUNDS then
		-- a band whose players were all whispered rests BAND_SKIP s (0.99.410)
		if #ask.queue == 0 and ask.bandOpen and ask.band then
			local z = S.zoneLv[ask.zone]
			if z then z.seen[L.BandKey(ask.band)] = Now() end
		end
		ask.phase = "waiting"
		ask.doneAt = Now()
		Trace(ask, "sent", { n = ask.sent })
		-- (the ticker goes on: Watch ends the wait. 2026-11-20: no ask without a layer to the hosts that answered
		-- without one - LayerSwap hosts 1.14.13-1.14.37 invite on it blind, into the layer we leave)
	end
	Changed()
end
L.Round = Round

-- The zone search answered (WHO_LIST_UPDATE): our own question only.
-- source: "event" (WHO_LIST_UPDATE), "chat" (the answer came as system lines, ask.sysRows) or "poll" (no event, the list
-- read at the wait's end: only rows in this zone, an older search's list may still be there). True when it was ours.
local function WhoAnswered(source)
	local ask = S.whoInFlight
	if not ask then return false end
	local mine = S.ask == ask and ask.phase == "who"
	local rows = {}
	if source == "chat" then
		rows = ask.sysRows or {}
	else
		local count = Plain(C_FriendList.GetNumWhoResults(), "number") or 0
		for i = 1, (mine and math.min(count, LIM.LIST_CAP) or 0) do
			local info = C_FriendList.GetWhoInfo(i)
			if type(info) == "table" then
				local area = Plain(info.area, "string")
				if source ~= "poll" or area == S.zoneName then
					rows[#rows + 1] = { name = Plain(info.fullName, "string"), area = area, level = Plain(info.level, "number"), class = Plain(info.filename, "string") }
				end
			end
		end
	end
	Trace(ask, source or "event", { mine = mine, rows = #rows })
	if not mine then return false end -- (a late answer, swallowed: the lists get the event back at WHO_LATE)
	if source == "poll" and #rows == 0 then return false end
	-- the zone's picture and its bands (0.99.410)
	local levels, classes = {}, {}
	for _, row in ipairs(rows) do
		if row.level then levels[#levels + 1] = row.level end
		if row.class then classes[row.class] = (classes[row.class] or 0) + 1 end
	end
	BandResult(ask, #rows, levels, classes)
	local me = MyName()
	-- 0.99.144: only players in this zone are whispered. The reports (0.99.140-0.99.143, 8 searches): 49 rows each, 6 to
	-- 15 of them in the zone; 2 of every 3 whispers went to players elsewhere, whom no host can move us from (the game
	-- moves a guest only to a leader in its own zone) and who never answer (a LayerSwap user answers asks from its own
	-- zone only), and those whispers kept the ask open some 40 s. Users who answered before come first, the hosts that
	-- can move us (another layer, or theirs unknown) before the rest. Without a zone name every row counts as here.
	-- 0.99.145, the book (LayerBook.lua, kept across reloads as hashes): the order is hosts that moved us, hosts, other
	-- users who answered, users this session knows on our own layer, then strangers. What this session heard wins over
	-- the book (it is fresher); a book entry alone is enough to be asked again within ASKED_FOR.
	local Book = ns.LayerBook
	local here, known, later = {}, {}, {}
	local mine = L.PrefKey()
	local now = Now()
	local inZone, others, far, fromBook = 0, 0, 0, 0
	for _, row in ipairs(rows) do
		local name = row.name
		local short = name and P.Short(name)
		local near = S.zoneName == nil or row.area == S.zoneName
		if row.area == S.zoneName then inZone = inZone + 1 end
		if short and short ~= me and name ~= me then
			if near then others = others + 1 else far = far + 1 end
			local askedAt = S.asked[name]
			local user = S.users[short]
			local booked = near and Book and Book.Rank(name) or nil
			local skipSame = S.sameHost[short] and now - S.sameHost[short] < LIM.SAME_FOR
			if near and not skipSame and (user or booked or not (askedAt and now - askedAt < LIM.ASKED_FOR)) then
				local rank
				if user then
					local ours = user.layer and S.current and P.SameLayer(user.layer, S.current)
					if ours then rank = 4 elseif user.host then rank = booked == 1 and 1 or 2 else rank = 3 end
				elseif booked then
					rank = booked
					fromBook = fromBook + 1
				end
				-- (0.99.410, LayerSwap 1.14.68-70: a busy or Host-off answer lately goes last; among the hosts, those that told
				-- our own Preferred Play pair first)
				if Book and Book.Later(name) then
					later[#later + 1] = name
				else
					if rank and rank <= 2 and Book and Book.SamePref(name, mine) then rank = rank - 0.5 end
					if rank then known[#known + 1] = { name = name, rank = rank, i = #known } else here[#here + 1] = name end
				end
			end
		end
	end
	table.sort(known, function(x, y) if x.rank ~= y.rank then return x.rank < y.rank end return x.i < y.i end)
	local count = #rows
	ask.trace.rows, ask.trace.inZone, ask.trace.source, ask.trace.far, ask.trace.book = count, inZone, source or "event", far, fromBook
	-- The list's own event: the answer is in, Blizzard's lists get the event back now. Read at the wait's end or from the
	-- chat: the list's event may still come late, so the lists stay muted and our handler stays until WHO_LATE (its timer
	-- gives them back), and that late answer is swallowed.
	if source == nil or source == "event" then Unhush() end
	local queue, nKnown = {}, 0
	for _, k in ipairs(known) do if #queue < LIM.NAMES then queue[#queue + 1] = k.name nKnown = nKnown + 1 end end
	for _, name in ipairs(here) do if #queue < LIM.NAMES then queue[#queue + 1] = name end end
	for _, name in ipairs(later) do if #queue < LIM.NAMES then queue[#queue + 1] = name end end
	ask.queue, ask.found = queue, #queue
	ask.trace.queued, ask.trace.known = #queue, nKnown
	if #queue == 0 then
		-- (a band whose players were all asked before: done for BAND_SKIP s too)
		if ask.bandOpen and ask.band and S.zoneLv[ask.zone] then S.zoneLv[ask.zone].seen[L.BandKey(ask.band)] = Now() end
		End(others > 0 and "askedall" or "empty")
		return true
	end
	ask.trace.result = "asking"
	ask.phase = "asking"
	ask.line = AskText(nil)
	Round()
	if S.ask == ask then Tick() end -- (whispers left, or the wait: Watch ends it)
	return true
end
L.WhoAnswered = WhoAnswered

-- A who row as Blizzard writes it to the chat (WHO_LIST_FORMAT "|Hplayer:%s|h[%s]|h: Level %d %s %s - %s", and
-- WHO_LIST_GUILD_FORMAT with "<guild>" before the zone): the link at the start, ": ", a word and the level, race and
-- class, " - " and the zone. name, zone; nil for any other line ("X has come online", joins, loot: they carry a link too).
function L.WhoRow(text)
	if type(text) ~= "string" then return nil end
	local name, rest = text:match("^|Hplayer:([^|:]+)[^|]*|h%[[^%]]*%]|h: (.+)$")
	if not name then return nil end
	local level, middle, zone = rest:match("^%S+ (%d+) (.-) %- ([^|]+)$")
	if not (level and middle ~= "" and zone) then return nil end
	zone = zone:gsub("%s+$", "")
	if zone == "" then return nil end
	return name, zone
end

-- A system line while our search is out: a who row sent to the chat (L.WhoRow) is gathered, and the search counts as
-- answered WHO_QUIET after the last one. Any other line is only counted - its text is never kept (it can hold a name).
local function SystemLine(text)
	local ask = S.whoInFlight
	text = Plain(text, "string")
	if not (ask and text) then return end
	local name, area = L.WhoRow(text)
	if not name then
		ask.trace.otherLines = (ask.trace.otherLines or 0) + 1
		if ask.trace.otherLines == 1 then Trace(ask, "system") end
		return
	end
	ask.sysRows[#ask.sysRows + 1] = { name = name, area = area }
	if #ask.sysRows == 1 then Trace(ask, "chat line") end
	ask.sysAt = Now()
	C_Timer.After(LIM.WHO_QUIET, Guard(function()
		if S.whoInFlight == ask and ask.sysAt and Now() - ask.sysAt >= LIM.WHO_QUIET - 0.01 then WhoAnswered("chat") end
	end))
end


-- Stop: the ask ends where it is (a click).
function L.Stop()
	-- (a search still out keeps the lists muted until WHO_LATE: its answer may still come)
	if S.ask and S.ask.phase ~= "joined" and S.ask.phase ~= "moved" then End("stopped") end
end
-- The seconds left of the gap between two asks, once a Swap was pressed inside it (L.Swap); nil when there is none to
-- show (no such press, the gap over, an ask running).
function L.WaitLeft()
	local to = S.waitShown
	if not to or S.ask then return nil end
	local left = to - Now()
	if left <= 0 then S.waitShown = nil return nil end
	return left
end

-- A reply to our ask: heard (its layer, zone, whether it can invite), or same (a host on our own layer).
local function Reply(text, sender, short)
	local asker, id, zone, host, mark = P.ReadHeard(text)
	if asker then
		if asker ~= MyName() and P.Short(asker) ~= P.Short(MyName()) then return end
		S.users[short] = { layer = id, zone = zone, host = host, mark = mark, at = Now() }
		-- (a hash only, LayerBook.lua; 0.99.410, LayerSwap 1.14.68: busy "p" goes last in our next BUSY_LAST asks, Host
		-- off "o" in the next OFF_LAST, a host's "h" / "s" ends it)
		if ns.LayerBook then ns.LayerBook.Note(sender, { host = host or mark == "s", last = (mark == "p" and LIM.BUSY_LAST) or (mark == "o" and LIM.OFF_LAST) or 0 }) end
		S.stats.heard = S.stats.heard + 1
		local ask = S.ask
		if ask and (ask.phase == "asking" or ask.phase == "waiting") and not ask.heard[short] then
			ask.heard[short] = { layer = id, host = host }
			ask.nHeard = ask.nHeard + 1
			local ours = id and S.current and P.SameLayer(id, S.current)
			if host then ask.nHosts = ask.nHosts + 1 end
			-- a host that can move us (on another layer it has read): the wait runs HOST_WAIT from its reply. A host whose
			-- own layer is unknown skips an ask that names the layer left (ours and LayerSwap 1.14.39 alike): it moves no one.
			-- 2026-11-29: "h" from a host whose own layer is unread counts too. Since LayerSwap 1.14.54 a host holds its
			-- reply until it has decided, so "h" means an invite is coming; with private numbers almost every host is
			-- unread, and leaving them out ended the wait at QUIET with "Nobody hosts here now" while the invite was on
			-- its way (report 20261126-211950, 17:12:55; the move at 17:13:09 came from such a host).
			if host and not ours then ask.nMovers = (ask.nMovers or 0) + 1 ask.hostAt = Now() end
			local t = ask.trace
			if t then
				t.heard = (t.heard or 0) + 1
				if host and not ours then t.movers = (t.movers or 0) + 1 elseif host then t.hostsSame = (t.hostsSame or 0) + 1 end
				if t.heard <= 6 then Trace(ask, "heard", { host = host or nil, layer = (not id) and "?" or (ours and "same" or "other") }) end
			end
			if ask.via == "hop" and short == ask.target then
				if ours then
					End("hopsame", { name = short }) return
				elseif not host then
					End("hopnohost", { name = short }) return
				end
			end
			Changed()
		end
		return
	end
	local pref = P.ReadPref(text)
	if pref then L.PrefHeard(sender, pref) return end
	if P.IsSame(text) then
		S.users[short] = S.users[short] or { at = Now() }
		S.users[short].layer = S.current
		S.sameHost[short] = Now()
		if ns.LayerBook then ns.LayerBook.Note(sender, { host = true }) end
		local ask = S.ask
		if ask and (ask.phase == "asking" or ask.phase == "waiting") then
			ask.nSame = ask.nSame + 1
			if ask.trace then ask.trace.same = (ask.trace.same or 0) + 1 end
			if ask.via == "hop" and short == ask.target then
				End("hopsame", { name = short }) return
			end
			Changed()
		end
	end
end

-- Whether a player is one this ask reached: the Hop's target, one who answered it, or one it whispered.
local function Reached(ask, short)
	if not (ask and short) then return false end
	if ask.target == short or ask.heard[short] then return true end
	for name, at in pairs(S.asked) do
		if at >= ask.at and P.Short(name) == short then return true end
	end
	return false
end
L.Reached = Reached

-- Blizzard's invite popup is up (PARTY_INVITE_REQUEST): the player accepts it, nothing here does. Only an invite from a
-- player this ask reached is the swap's (0.99.131): a guildmate's invite meanwhile is the player's own business.
local function Invited(name)
	local ask = S.ask
	if not (ask and (ask.phase == "asking" or ask.phase == "waiting")) then return end
	local short = P.Short(Plain(name, "string"))
	if not Reached(ask, short) then return end
	ask.phase = "invited"
	ask.inviter = short
	if ns.LayerQuiet then ns.LayerQuiet.KeptInvite() end
	ask.inviterName = Plain(name, "string") -- (the name as the game gave it, for the book's hash after a move)
	ask.invitedAt, ask.popupGone = Now(), nil
	Trace(ask, "invite", { mark = ask.inviteMark or "none" })
	Tick() -- (Watch: the accept, or the popup gone, or INVITED_FOR)
	Changed()
end

-- The "r3" rules (LayerSwap 1.14.50/52, here 2026-11-29: hosts whose own layer is unread invite only an asker that keeps
-- them): an invite for our ask that the game marks as from our own layer is declined here - the one invite SpookieUI
-- answers for the player. The mark is PARTY_INVITE_REQUEST's 6th field on Forever (documented as allowMultipleRoles;
-- LayerSwap measured it as "another shard": true / false, 12 of 12 readings on build 71037). Never a friend's or a
-- guildmate's invite; at most SAME_DECLINE_MAX (10) per ask; and never again this session once a "same" mark moved us
-- (Moved). DeclineGroup, then Blizzard's window is closed (0.99.267, a tested exception to the rulebook's StaticPopup
-- rules); the trace notes whether it stayed up. True when declined.
-- A friend or a guildmate (never declined for the player, never quieted).
function Known(name)
	local okG, guild = pcall(IsGuildMember, name)
	if okG and Plain(guild, "boolean") == true then return true end
	local info = C_FriendList and C_FriendList.GetFriendInfo and select(2, pcall(C_FriendList.GetFriendInfo, name))
	return type(info) == "table"
end
L.Known = function(name) return Known(name) end

-- The invite's window closed after DeclineGroup.
-- 0.99.267 (user's test, 2026-11-29): Blizzard's window stayed up after DeclineGroup in 8 of 8 reports, so the
-- declined invite looked live. It is closed now, as LayerSwap 1.14.63 does - a tested exception to the rulebook's
-- "never close a Blizzard StaticPopup"; the trace below says whether it went, the taint log whether it costs.
-- 0.99.284: StaticPopup_Hide left it up in every report of 0.99.279 (popupAfterDecline up=true); its error, if any,
-- is traced now, and the shown PARTY_INVITE dialog itself is hidden as a fallback (its OnHide declines once more).
function CloseInvite(ask)
	local function Close()
		-- taint: allowed - the user's test 2026-11-29 (see above); popupAfterDecline + taint.log tell if it costs
		if type(StaticPopup_Hide) == "function" then
			local ok, err = pcall(StaticPopup_Hide, "PARTY_INVITE") -- taint: allowed - the user's test 2026-11-29
			if not ok then Trace(ask, "hideErr", { err = tostring(err):sub(1, 120) }) end
		end
		for i = 1, 4 do
			local popup = rawget(_G, "StaticPopup" .. i)
			if type(popup) == "table" and popup.Hide and rawget(popup, "which") == "PARTY_INVITE" and Plain(popup:IsShown()) == true then
				local ok = pcall(popup.Hide, popup) -- taint: allowed - same test as above
				Trace(ask, "hideDirect", { ok = ok, up = Plain(popup:IsShown()) == true })
			end
		end
	end
	Close()
	C_Timer.After(0, Guard(Close))
	C_Timer.After(0.5, Guard(function() Trace(ask, "popupAfterDecline", { up = InvitePopupUp() }) end))
end

L.SAME_DECLINE_MAX = 10 -- (5 until 0.99.408; LayerSwap 1.14.72: ten in a crowded city)
L.shardTrusted = true
local function SameShardInvite(name, mark)
	local ask = S.ask
	if not (L.Private() and ask and (ask.phase == "asking" or ask.phase == "waiting")) then return false end
	name = Plain(name, "string")
	local short = name and P.Short(name)
	if not (short and Reached(ask, short)) then return false end
	if issecretvalue and issecretvalue(mark) then return false end
	if type(mark) ~= "boolean" then return false end
	ask.inviteMark = mark and "other" or "same"
	if mark then return false end
	Trace(ask, "sameMark")
	if not L.shardTrusted or (ask.sameDeclined or 0) >= L.SAME_DECLINE_MAX then return false end
	if Known(name) then return false end
	if type(DeclineGroup) ~= "function" or not pcall(DeclineGroup) then return false end
	ask.sameDeclined = (ask.sameDeclined or 0) + 1
	S.sameHost[short] = Now()
	Trace(ask, "sameDeclined", { n = ask.sameDeclined })
	CloseInvite(ask)
	Changed()
	return true
end

-- 0.99.410 (LayerSwap 1.14.68: "once a swap has moved you, a late invite from another host that heard the same request
-- is declined for you"): an invite LATE_FOR s after our swap moved us, from a player that swap reached - never a friend
-- or a guildmate - would take us back to a layer we left; declined and its window closed, as SameShardInvite does.
local function LateInvite(name)
	local ask = S.movedAsk
	if not (ask and S.movedAt and Now() - S.movedAt <= LIM.LATE_FOR) then return false end
	if S.ask and S.ask ~= ask then return false end -- (a new ask of ours: its own rules)
	name = Plain(name, "string")
	local short = name and P.Short(name)
	if not (short and short ~= ask.inviter and Reached(ask, short)) then return false end
	if Known(name) then return false end
	if type(DeclineGroup) ~= "function" or not pcall(DeclineGroup) then return false end
	ask.lateDeclined = (ask.lateDeclined or 0) + 1
	Trace(ask, "lateDeclined", { n = ask.lateDeclined })
	CloseInvite(ask)
	Changed()
	return true
end

-- The invite is over without a group (PARTY_INVITE_CANCEL: the inviter took it back, or it ran out; GROUP_LEFT): the ask
-- ends, Swap is free again.
local function InviteOver()
	local ask = S.ask
	if ask and ask.phase == "invited" and not IsInGroup() then End("inviteend") end
end

function Moved(id)
	local ask = S.ask
	if not ask or ask.phase ~= "joined" then return end
	ask.phase = "moved"
	ask.to = id
	CountMove(ask.zone)
	S.movedAt, S.movedAsk = Now(), ask -- (late invites of this ask declined, our host's rest: LATE_FOR, MOVED_REST)
	-- a "same layer" mark that moved us after all: the mark is not trusted again this session (LayerSwap 1.14.57)
	if ask.inviteMark == "same" then L.shardTrusted = false Trace(ask, "markWrong") end
	Trace(ask, "moved")
	Mark(ask, "moved")
	if ns.LayerBook and ask.inviterName then ns.LayerBook.Note(ask.inviterName, { moved = true }) end
	S.lastResult = { key = "moved", layer = P.Key(id), at = Now() }
	Changed()
	if Settings().autoLeave ~= false then
		ask.leaveAt = Now() + LIM.LEAVE_AFTER -- (the window counts it down: L.LeaveIn)
		C_Timer.After(LIM.LEAVE_AFTER, Guard(function()
			if S.ask == ask and ask.phase == "moved" and IsInGroup() then pcall(C_PartyInfo.LeaveParty) end
		end))
	end
end

-- Private numbers: no move REFUSE_AFTER s after the join. The host the game shows with us stands on our layer (left,
-- passed over for SAME_FOR, and its number taken for ours, so the next ask keeps it and the players it moved out); one
-- shown apart is the game's refusal (left). No mark yet: asked again at SAME_AFTER, then read as our layer.
local function JudgePrivate(ask, last)
	if S.ask ~= ask or ask.phase ~= "joined" or ask.transferAt then return end
	local mark = HostMark(ask)
	if not mark and not last then return end
	local key = mark == "apart" and "denied" or "same"
	if key == "same" and ask.inviter then
		S.sameHost[ask.inviter] = Now()
		local said = ask.heard[ask.inviter]
		if said and said.layer then SetCurrent(said.layer) end
	end
	-- (0.99.410: a join on the host's own layer moved nobody and is none of the zone's ten - LayerSwap 1.14.64. The
	-- game's refusal holds the zone.)
	if key == "denied" then Refused(ask.zone) end
	ask.phase = key
	Mark(ask, key)
	S.lastResult = { key = key, at = Now() }
	if IsInGroup() then pcall(C_PartyInfo.LeaveParty) end
	S.ask = nil
	Changed()
end

-- Not moved: the host shares our layer; left, and passed over for SAME_FOR.
local function Judge(ask, last)
	if S.ask ~= ask or ask.phase ~= "joined" then return end
	if L.Private() then return end
	if ask.fresh >= LIM.FRESH and not ask.transferAt then
		if ask.inviter then S.sameHost[ask.inviter] = Now() end
		ask.phase = "same"
		Mark(ask, "same")
		S.lastResult = { key = "same", at = Now() }
		if IsInGroup() then pcall(C_PartyInfo.LeaveParty) end
		S.ask = nil
		Changed()
	elseif last then
		-- nothing to tell from: the group is left to the player
		Mark(ask, "unclear")
		S.lastResult = { key = "unclear", at = Now() }
		S.ask = nil
		Changed()
	end
end

-- A group joined: the swap's only after its host's invite (phase "invited"); any other group is the player's, and the
-- ask is dropped so nothing here ever leaves it (0.99.131).
function Joined()
	local ask = S.ask
	if not ask then return end
	if not (ask.phase == "invited" and Reached(ask, ask.inviter)) then
		if ask.phase ~= "joined" and ask.phase ~= "moved" then
			StopTicker()
			Mark(ask, "stopped")
			S.ask = nil
			S.lastResult = { key = "stopped", at = Now() }
			Changed()
		end
		return
	end
	StopTicker()
	Trace(ask, "joined")
	ask.phase = "joined"
	ask.joined = true
	ask.joinedAt = Now()
	for guid in pairs(S.voted) do ask.beforeJoin[guid] = true end
	if L.Private() then
		C_Timer.After(LIM.REFUSE_AFTER, Guard(function() JudgePrivate(ask) end))
		C_Timer.After(LIM.SAME_AFTER, Guard(function() JudgePrivate(ask, true) end))
	end
	for _, delay in ipairs({ 0, 1, 3 }) do C_Timer.After(delay, Guard(function() if S.ask == ask then L.Scan() end end)) end
	C_Timer.After(LIM.JUDGE_AFTER, Guard(function() Judge(ask) end))
	C_Timer.After(LIM.JUDGE_LAST, Guard(function() Judge(ask, true) end))
	Changed()
end

local function GroupLeft()
	local ask = S.ask
	if ask and (ask.phase == "moved" or ask.phase == "joined") then
		S.swapLeftAt = Now() -- (its lines stay quiet a moment longer, LayerQuiet.lua)
		S.ask = nil
		Changed()
	elseif ask and ask.phase == "invited" then
		InviteOver()
	end
	-- the host's guests are gone with the group
	S.host.hosted, S.host.pending = {}, {}
end

--------------------------------------------------------------------------------
-- The host
--------------------------------------------------------------------------------

local function PendingCount()
	local now, n = Now(), 0
	for name, at in pairs(S.host.pending) do
		if now - at > LIM.PENDING_FOR then S.host.pending[name] = nil else n = n + 1 end
	end
	return n
end

-- Invites sent within the window; when the cap is reached, the seconds until the oldest leaves it.
local function OnBreak()
	local now, sent, kept = Now(), S.host.sent, {}
	for _, at in ipairs(sent) do if now - at < LIM.WINDOW then kept[#kept + 1] = at end end
	S.host.sent = kept
	if #kept >= LIM.CAP then return LIM.WINDOW - (now - kept[1]) end
	return nil
end


-- In a fight, or less than COMBAT_REST after one (2026-11-20, as LayerSwap: a guest who joins in the moment after a
-- fight finds the host still busy). The fight's end comes with PLAYER_REGEN_ENABLED; a look while in combat marks it
-- too, so a missed event still counts.
local function Fighting()
	local H, now = S.host, Now()
	if InCombat() then H.foughtAt = now return true end
	return H.foughtAt ~= nil and now - H.foughtAt < LIM.COMBAT_REST
end

-- Whether this host may invite now, and why not.
function L.CanInvite()
	local ask = S.ask
	if ask and ask.phase ~= "moved" and ask.phase ~= "same" then return false, "own ask" end
	if InInstance() then return false, "instance" end
	if Listed() then return false, "listed" end
	if Fighting() and Settings().combatPause ~= false then return false, "combat" end
	if Refreshing() then return false, "refresh" end
	if OnBreak() then return false, "break" end
	-- (0.99.410, LayerSwap 1.14.68-69: after our own swap moved us, our host invites nobody for MOVED_REST s - a guest
	-- would join the layer we just arrived on while the move settles)
	if S.movedAt and Now() - S.movedAt < LIM.MOVED_REST then return false, "moved" end
	local members = Members()
	if not members then return false, "raid" end
	for _, name in ipairs(members) do
		if not S.host.hosted[name] then return false, "group" end
	end
	if #members > 0 and not IsLeader() then return false, "leader" end
	if 1 + #members + PendingCount() >= LIM.PARTY then return false, "full" end
	return true
end

local function Invite(short, sender)
	local H = S.host
	if H.pending[short] then return false end
	local now = Now()
	if now - H.lastInviteAt < LIM.HOST_GAP then
		C_Timer.After(LIM.HOST_GAP, Guard(function() if L.Hosting() then Invite(short, sender) end end))
		return false
	end
	local ok = L.CanInvite()
	if not ok then return false end
	H.lastInviteAt, H.last[short], H.pending[short], H.hosted[short] = now, now, now, true
	H.sent[#H.sent + 1] = now
	S.stats.invites = S.stats.invites + 1
	if ns.LayerQuiet then ns.LayerQuiet.HostInvited() end
	pcall(C_PartyInfo.InviteUnit, sender or short) -- (the name with its realm, as the game sent it)
	-- (0.99.410, LayerSwap 1.14.70: our own pair with the invite, to an asker that sent its own - a hidden whisper)
	local a = H.prefOf[short]
	H.prefOf[short] = nil
	local mine = a and now - a.at <= LIM.PREF_ASK and L.PrefKey()
	if mine then Whisper(P.Pref(mine), sender or short) end
	Changed()
	return true
end
L.Invite = Invite

-- A host's pair note and its invite (either first, PREF_HOLD s apart): the pair kept in the book for that host. A note
-- with no invite keeps nothing.
local function PrefKeep(name, key)
	local short = P.Short(name)
	S.prefWait[short], S.prefSeen[short] = nil, nil
	if ns.LayerBook then ns.LayerBook.Note(name, { host = true, pref = key, last = 0 }) end
end
function L.PrefHeard(name, key)
	local short, now = P.Short(name), Now()
	if not short then return end
	local seen = S.prefSeen[short]
	if seen and now - seen <= LIM.PREF_HOLD then PrefKeep(name, key) return end
	S.prefWait[short] = { key = key, at = now, name = name }
end
local function PrefInvite(name)
	name = Plain(name, "string")
	local short, now = name and P.Short(name), Now()
	if not short or not S.ask then return end
	local w = S.prefWait[short]
	if w and now - w.at <= LIM.PREF_HOLD then PrefKeep(w.name or name, w.key) return end
	S.prefSeen[short] = now
end

-- An ask came (a hidden whisper "inv layer ..."): heard back from anyone in the asker's zone; an invite when hosting and
-- every rule holds. Returns what it did, for the harness: "skip:<why>", "same", "invite".
function L.OnAsk(text, sender)
	local short = P.Short(sender)
	if not short or short == MyName() or short == P.Short(MyName()) then return "skip:own" end
	S.stats.answered = S.stats.answered + 1
	local tag = P.ReadAsk(text)
	local here = S.zone
	local hosting = L.Hosting()
	local H = S.host
	local now = Now()
	if not S.current and here then L.Scan() end
	-- heard: every user in the asker's zone, once in 10 s per asker
	if tag.zone and here and tag.zone == here and not (H.heardAt[short] and now - H.heardAt[short] < LIM.HEARD_GAP) then
		H.heardAt[short] = now
		-- (0.99.410: "p" hosting but not now, "o" Host off - LayerSwap 1.14.61's letters)
		Whisper(P.Heard(short, S.current, here, hosting and (L.CanInvite() and "h" or "p") or "o"), sender)
	end
	-- the asker's pair, for our invite's own (L.Invite)
	if tag.pref then H.prefOf[short] = { key = tag.pref, at = now } else H.prefOf[short] = nil end
	if not hosting then return "skip:host off" end
	if H.last[short] and now - H.last[short] < LIM.PLAYER_GAP then return "skip:player gap" end
	if not tag.zone then return "skip:no zone" end
	if not here or tag.zone ~= here then return "skip:other zone" end
	local want, avoid, avoids = tag.want, tag.avoid, tag.avoids
	local left = H.leaves[short]
	if avoid then
		H.leaves[short] = { layer = avoid, seen = avoids, at = now }
	elseif want then
		H.leaves[short] = nil
	elseif left and now - left.at <= LIM.REASK_FOR then
		avoid, avoids = left.layer, left.seen -- the re-ask without a layer: what it left a moment ago still counts
	end
	if want and not P.SameLayer(want, S.current) then return "skip:wants another" end
	-- (private numbers: an unknown layer of ours may be the asker's; its client sees that and leaves at once)
	if avoid and not S.current and not L.Private() then return "skip:own layer unknown" end
	if avoid and P.SameLayer(avoid, S.current) then
		if L.CanInvite() then Whisper(P.SAME, sender) end
		return "same"
	end
	for i = 2, #(avoids or {}) do
		if P.SameLayer(avoids[i], S.current) then return "skip:seen" end
	end
	local ok, why = L.CanInvite()
	if not ok then return "skip:" .. why end
	return Invite(short, sender) and "invite" or "skip:spacing"
end

-- The roster moved: an invited guest who came in is no longer pending.
local function Roster()
	local members = Members() or {}
	for _, name in ipairs(members) do S.host.pending[name] = nil end
end

-- Host on or off (the panel's toggle and the options row; a click). Off: the guests we invited leave the group
-- (UninviteUnit wants the click this comes from).
function L.SetHost(on, fromClick)
	if ns.SetOption then ns.SetOption(MODULE_ID, "host", on and true or false) end
	if not on and fromClick and IsInGroup() and IsLeader() then
		for name in pairs(S.host.hosted) do
			if C_PartyInfo.UninviteUnit then pcall(C_PartyInfo.UninviteUnit, name) end
		end
		S.host.hosted, S.host.pending = {}, {}
	end
	Changed()
end

--------------------------------------------------------------------------------
-- LayerSwap enabled too: ask once, keep one
--------------------------------------------------------------------------------

local function AddOns() return C_AddOns or {} end
local function Character() return Plain(UnitGUID("player"), "string") end

function L.OtherInstalled()
	local api = AddOns()
	return api.DoesAddOnExist and ns.Call(api.DoesAddOnExist, L.OTHER) == true or false
end
local function OtherLoaded()
	local api = AddOns()
	return api.IsAddOnLoaded and ns.Call(api.IsAddOnLoaded, L.OTHER) == true or false
end
local function OtherEnabled()
	local api = AddOns()
	if not api.GetAddOnEnableState then return false end
	local who = Character()
	local v = who and ns.Call(api.GetAddOnEnableState, L.OTHER, who) or ns.Call(api.GetAddOnEnableState, L.OTHER)
	v = Plain(v, "number")
	return v ~= nil and v > 0
end
-- LayerSwap runs this session or will at the next login.
function L.OtherOn()
	if not L.OtherInstalled() then return false end
	return OtherLoaded() or OtherEnabled()
end
function L.Choice()
	return type(SpookieUIDB) == "table" and SpookieUIDB.layerChoice or nil
end
local function SetChoiceValue(choice)
	if type(SpookieUIDB) == "table" then SpookieUIDB.layerChoice = choice end
end
local function DisableOther()
	local api, who = AddOns(), Character()
	if not (api.DisableAddOn and who) then return false end
	ns.Call(api.DisableAddOn, L.OTHER, who)
	if api.SaveAddOns then ns.Call(api.SaveAddOns) end
	return not OtherEnabled()
end
local function EnableOther()
	local api, who = AddOns(), Character()
	if not (api.EnableAddOn and who) then return false end
	ns.Call(api.EnableAddOn, L.OTHER, who)
	if api.SaveAddOns then ns.Call(api.SaveAddOns) end
	return OtherEnabled()
end

local function OfferReload(text)
	if ns.Setup and ns.Setup.Notice then
		ns.Setup.Notice({ title = "Layer", text = text, button = "Reload", reload = true, other = "Later", onButton = function() ReloadUI() end })
	else
		Print(text)
	end
end

local Run, Halt -- below

-- What the start finds: nil (run), "ask", "other", "reload".
function L.Decide()
	if not L.OtherOn() then return nil end
	local choice = L.Choice()
	if choice == "layerswap" then return "other" end
	if choice == "ours" then
		DisableOther()
		return OtherLoaded() and "reload" or nil
	end
	return "ask"
end

-- The question's frame: Blizzard's popup look and place, as the map's question (Modules/Guide/MapCompanion.lua).
local ask
local ASK_TOP, ASK_WIDTH, ASK_PAD, ASK_GAP_Y = -135, 320, 16, 9
local function BuildAsk()
	if ask then return ask end
	ask = CreateFrame("Frame", "SpookieUILayerAsk", UIParent)
	ask:SetFrameStrata("DIALOG")
	ask:SetToplevel(true)
	ask:EnableMouse(true)
	ask:SetWidth(ASK_WIDTH)
	ask:Hide()
	local border, fill = "UI-DiamondDialogBox-Border", "UI-DialogBox-Background-Dark"
	if C_Texture.GetAtlasInfo(border) and C_Texture.GetAtlasInfo(fill) then
		local f = ask:CreateTexture(nil, "BACKGROUND", nil, -7)
		f:SetAtlas(fill)
		f:SetPoint("TOPLEFT", 7, -7)
		f:SetPoint("BOTTOMRIGHT", -7, 7)
		local b = ask:CreateTexture(nil, "BACKGROUND", nil, -4)
		b:SetAtlas(border)
		b:SetAllPoints()
	else
		CreateFrame("Frame", nil, ask, "DialogBorderTemplate"):SetAllPoints()
	end
	ask.text = ask:CreateFontString(nil, "ARTWORK")
	local font = rawget(_G, "UserScaledFontGameHighlight")
	ask.text:SetFontObject(type(font) == "table" and font or GameFontHighlight)
	ask.text:SetPoint("TOP", 0, -ASK_PAD)
	ask.text:SetWidth(ASK_WIDTH - 30)
	ask.text:SetText("LayerSwap is installed too. Which one swaps your layer?")
	-- SpookieUI's own choice first, on the left, the main one (docs/DESIGN.md 4 "Answers")
	ask.answers = ns.Widgets.Answers(ask, { look = "dialog", main = "Use SpookieUI's Layer", other = "Keep LayerSwap",
		gap = 10, width = 120, height = 21,
		onMain = Guard(function() L.SetChoice("ours") end), onOther = Guard(function() L.SetChoice("layerswap") end) })
	ask.answers:SetPoint("TOP", ask.text, "BOTTOM", 0, -ASK_GAP_Y)
	ask:SetScript("OnShow", function() PlaySound(SOUNDKIT.IG_MAINMENU_OPEN) end)
	ask:SetScript("OnHide", function() PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE) end)
	return ask
end

function L.Ask()
	local frame = BuildAsk()
	local wide = 120
	for _, button in ipairs({ frame.answers.main, frame.answers.other }) do
		local w = button.label and Plain(button.label:GetStringWidth(), "number")
		if w then wide = math.max(wide, math.ceil(w) + 20) end
	end
	frame.answers.main:SetWidth(wide)
	frame.answers.other:SetWidth(wide)
	frame.answers:Layout()
	local width = math.max(ASK_WIDTH, 2 * wide + 10 + 2 * ASK_PAD)
	frame.text:SetWidth(width - 30)
	local h = Plain(frame.text:GetStringHeight(), "number") or 24
	frame:SetSize(width, ASK_PAD + h + ASK_GAP_Y + 21 + ASK_PAD)
	-- under Blizzard's popups that are up (numbers read, never an anchor to them)
	local y = ASK_TOP
	local top, scale = Plain(UIParent:GetTop(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
	if top and scale and scale > 0 then
		local list = {}
		for i = 1, 4 do list[#list + 1] = "StaticPopup" .. i end
		for _, name in ipairs(ns.SpecialPopups or {}) do list[#list + 1] = name end
		list[#list + 1] = "SpookieUIMapAsk"
		for _, name in ipairs(list) do
			local popup = rawget(_G, name)
			if type(popup) == "table" and popup.IsShown and Plain(popup:IsShown()) == true then
				local bottom, its = Plain(popup:GetBottom(), "number"), Plain(popup:GetEffectiveScale(), "number")
				if bottom and its then y = math.min(y, bottom * its / scale - top - 8) end
			end
		end
	end
	frame:ClearAllPoints()
	frame:SetPoint("TOP", UIParent, "TOP", 0, y)
	frame:Show()
	return frame
end

-- "ours" / "layerswap" / nil (ask again at the next login). Kept for the account.
function L.SetChoice(choice)
	if ask and ask:IsShown() then ask:Hide() end
	if choice ~= "ours" and choice ~= "layerswap" then
		SetChoiceValue(nil)
		if L.OtherInstalled() and not OtherEnabled() then EnableOther() end
		S.dormant = L.Decide()
		if S.dormant then Halt() else Run() end
		return
	end
	SetChoiceValue(choice)
	if choice == "ours" then
		if not DisableOther() and OtherEnabled() then
			Print("LayerSwap could not be switched off for this character: switch it off in the AddOns list to use SpookieUI's Layer.")
			return
		end
		if OtherLoaded() then
			S.dormant = "reload"
			Halt() -- (LayerSwap runs until the reload: two hosts in one client would invite twice)
			OfferReload("Reload to swap layers with SpookieUI.")
		else
			S.dormant = nil
			Run()
		end
	else
		S.dormant = "other"
		Halt()
		Print("LayerSwap swaps your layer. Change it under Map > Map > Layer.")
	end
	Changed()
end

--------------------------------------------------------------------------------
-- Events, start and stop
--------------------------------------------------------------------------------

-- (nameplates come through the plate bus, Modules/Nameplates/PlateBus.lua: one listener for every plate feature)
-- (BN_CHAT_MSG_ADDON: Layer friends' Battle.net route, LayerFriends.lua, 0.99.139)
local EVENTS = { "CHAT_MSG_ADDON", "BN_CHAT_MSG_ADDON", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT",
	"ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "SHARD_TRANSFER", "SHARD_TRANSFER_IMMINENT",
	"SHARD_TRANSFER_CANCELLED", "PARTY_INVITE_REQUEST", "PARTY_INVITE_CANCEL", "GROUP_JOINED", "GROUP_LEFT", "GROUP_ROSTER_UPDATE",
	"PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_CONTROL_GAINED", "PLAYER_CONTROL_LOST" }
L.EVENTS = EVENTS

local function OnEvent(_, event, a1, a2, a3, a4, a5, a6)
	if (event == "CHAT_MSG_ADDON" or event == "BN_CHAT_MSG_ADDON") and ns.LayerFriends and Plain(a1) == ns.LayerFriends.PREFIX then
		-- SpookieUI's own: the layers of friends and guild members who run it (LayerFriends.lua)
		if ns.LayerFriends then ns.LayerFriends.OnMessage(event, a1, a2, a3, a4) end
		return
	end
	if event == "BN_CHAT_MSG_ADDON" then return end
	if event == "CHAT_MSG_ADDON" then
		if Plain(a1) ~= P.PREFIX then return end
		local text, channel, sender = Plain(a2, "string"), Plain(a3, "string"), Plain(a4, "string")
		if not (text and sender) then return end
		local short = P.Short(sender)
		if short == MyName() or short == P.Short(MyName()) then return end
		if channel == "WHISPER" and P.IsAsk(text) then L.OnAsk(text, sender) return end
		Reply(text, sender, short)
	elseif event == "PLAYER_TARGET_CHANGED" then
		L.Observe("target")
	elseif event == "UPDATE_MOUSEOVER_UNIT" then
		L.Observe("mouseover")
	elseif event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD" then
		ZoneCheck()
		-- and again once the loading screen has settled (the map the game names at the event can be the continent's)
		C_Timer.After(2, Guard(function() if S.running then ZoneCheck() end end))
	elseif event == "SHARD_TRANSFER" then
		Transferred()
	elseif event == "SHARD_TRANSFER_IMMINENT" then
		local left = Plain(rawget(_G, "GetEvictionTimeRemaining") and GetEvictionTimeRemaining(), "number")
		S.evictAt = Now() + ((left and left > 0) and left or 60)
		Changed()
	elseif event == "SHARD_TRANSFER_CANCELLED" then
		S.evictAt = nil
		Changed()
	elseif event == "PARTY_INVITE_REQUEST" then
		PrefInvite(a1)
		if LateInvite(a1) then return end
		if not SameShardInvite(a1, a6) then Invited(a1) end
	elseif event == "PARTY_INVITE_CANCEL" then
		InviteOver()
	elseif event == "GROUP_JOINED" then
		Joined()
	elseif event == "GROUP_LEFT" then
		GroupLeft()
	elseif event == "GROUP_ROSTER_UPDATE" then
		Roster()
	elseif event == "PLAYER_REGEN_ENABLED" then
		S.host.foughtAt = Now() -- (the host's rest after a fight, Fighting)
		Changed() -- Swap's "combat" block is over (report 20261129-021358: grey after the fight)
	elseif event == "PLAYER_REGEN_DISABLED" then
		Changed()
	elseif event == "PLAYER_CONTROL_GAINED" or event == "PLAYER_CONTROL_LOST" then
		-- landed after a flight (or taking off: LOST): Swap's "taxi" block (L.Blocked) changed, the panel draws it again.
		-- UnitOnTaxi can lag the event (MinimapTick.lua), so it is drawn again after 0.3 s and 1 s too.
		Changed()
		if event == "PLAYER_CONTROL_GAINED" and C_Timer then
			C_Timer.After(0.3, Guard(function() if S.running then Changed() end end))
			C_Timer.After(1, Guard(function() if S.running then Changed() end end))
		end
	elseif event == "WHO_LIST_UPDATE" then
		WhoAnswered("event")
	elseif event == "CHAT_MSG_SYSTEM" then
		SystemLine(a1)
	elseif event == "UI_ERROR_MESSAGE" then
		if S.whoInFlight then Trace(S.whoInFlight, "error", { text = Clean(a2) }) end
	end
end

-- Running: the prefix, the events, the zone read.
function Run()
	if not events or S.running then return end
	S.running = true
	if C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, P.PREFIX) end
	for _, e in ipairs(EVENTS) do events:RegisterEvent(e) end
	if ns.PlateBus then ns.PlateBus.Update() end
	if ns.LayerFriends then ns.LayerFriends.Start() end
	if ns.LayerBook then ns.LayerBook.Prune() end -- (past 7 days, over 500)
	if ns.LayerQuiet then ns.LayerQuiet.Start() end -- (the chat filter; a mute a crash left given back)
	ZoneCheck()
	L.Scan()
	Changed()
end

-- Stopped: every event off, the ticker stopped, an ask given up (the knowledge of this session stays in memory).
function Halt()
	if events then events:UnregisterAllEvents() end
	StopTicker()
	if S.whoInFlight then Unhush() end
	S.ask = nil
	S.waitShown = nil
	S.running = false
	if ns.PlateBus then ns.PlateBus.Update() end
	if ns.LayerFriends then ns.LayerFriends.Stop() end
	if ns.LayerQuiet then ns.LayerQuiet.Stop() end
	Changed()
end
L.Run, L.Halt = function() Run() end, function() Halt() end

function L.Running() return S.running end

-- For the quiet swaps (LayerQuiet.lua, 0.99.410).
-- An ask of ours is out (searching, whispering, waiting, or its invite waits).
function L.AskOpen()
	local ask = S.ask
	return ask ~= nil and (ask.phase == "who" or ask.phase == "asking" or ask.phase == "waiting" or ask.phase == "invited")
end
-- In the group our swap joined (swapFor s from the join at most), or out of it leftFor s ago at most.
function L.InSwapGroup(now, swapFor, leftFor)
	local ask = S.ask
	if ask and (ask.phase == "joined" or ask.phase == "moved") and ask.joinedAt and now - ask.joinedAt <= swapFor then return true end
	return S.swapLeftAt ~= nil and now - S.swapLeftAt <= leftFor
end
-- A player an ask of ours whispered, or that answered it, within the last `within` s.
function L.RecentlyAsked(short, now, within)
	if not short then return false end
	for name, at in pairs(S.asked) do
		if now - at <= within and P.Short(name) == short then return true end
	end
	for _, ask in ipairs({ S.ask, S.movedAsk }) do
		if ask and now - ask.at <= within and (ask.heard[short] or ask.target == short or ask.inviter == short) then return true end
	end
	return false
end
-- A player our host invited within `within` s, or a guest still in its group.
function L.HostGuest(short, now, within)
	local H = S.host
	local at = short and H.last[short]
	return (at ~= nil and now - at <= within) or (short ~= nil and H.hosted[short] == true and IsInGroup())
end
-- An invite of our host still waits for its answer (within `within` s of it).
function L.HostInviting(now, within)
	return now - S.host.lastInviteAt <= within and PendingCount() > 0
end
-- The last ask's end ({ key, at, layer, name }), or nil (the Layer window's one word).
function L.Result() return S.lastResult end
-- How many players the running ask whispered (0 without one).
function L.Sent() return S.ask and S.ask.sent or 0 end
-- An ask is out (searching, whispering or waiting for an invite): the panel's Swap is Stop then; and the ask's phase.
-- The seconds until the host's group is left by itself after a move (Leave after a swap), or nil.
function L.LeaveIn()
	local ask = S.ask
	if not (ask and ask.phase == "moved" and ask.leaveAt and IsInGroup()) then return nil end
	return math.max(0, ask.leaveAt - Now())
end

-- The running ask's counts for the window: players asked, hosts that answered (nil without an ask).
function L.AskCounts()
	local ask = S.ask
	if not ask then return nil end
	return ask.sent or 0, ask.nHosts or 0
end

function L.Asking()
	local ask = S.ask
	return ask ~= nil and (ask.phase == "who" or ask.phase == "asking" or ask.phase == "waiting"), ask and ask.phase or nil
end

-- A new nameplate is a creature to read (the bus asks Active once a frame; order after every look of the plates).
if ns.PlateBus then
	ns.PlateBus.Add("layer", { order = 80, Active = function() return S.running end,
		Added = function(_, unit) L.Observe(unit) end })
end
function L.Dormant() return S.dormant end

local function Start(settings)
	db = settings
	events = CreateFrame("Frame")
	events:SetScript("OnEvent", Guard(OnEvent))
	S.dormant = L.Decide()
	if S.dormant == "ask" then
		-- (after the setup window and the map's ask, 0.99.194: one first-login ask at a time)
		local function Due() return S.dormant == "ask" and Settings().enabled end
		local function Later()
			local mapAsk = rawget(_G, "SpookieUIMapAsk")
			if mapAsk and mapAsk:IsShown() then C_Timer.After(2, Guard(Later)) return end
			if Due() then L.Ask() end
		end
		C_Timer.After(2, Guard(function()
			if not Due() then return end
			if ns.Setup and ns.Setup.AfterSetup then ns.Setup.AfterSetup(function() C_Timer.After(3, Guard(Later)) end) else L.Ask() end
		end))
	elseif S.dormant == "reload" then
		OfferReload("Reload to swap layers with SpookieUI (LayerSwap is still loaded).")
	end
	if not S.dormant then Run() end
	if ns.LayerPanel and ns.LayerPanel.Attach then ns.LayerPanel.Attach() end
end

-- (a table entry: registered at load, answers only once the module started)
ns.Slash.Register("layer", function(args)
	if not events then Print("Layer is off: Map > Map > Layer.") return end
	L.Command(args)
end, "the Layer window; or swap, host, stop, status", "[swap|host|stop|status]")

local function Refresh(settings)
	db = settings
	if settings.enabled and not S.dormant then Run() else Halt() end
	Changed()
end

--------------------------------------------------------------------------------
-- What the status line says: the one thing to know or do now
--------------------------------------------------------------------------------

local WORDS = {
	off = "Layer is off", dormant = "LayerSwap swaps your layer", instance = "No layers in an instance",
	nozone = "No zone here", group = "Leave your group to swap", refresh = "The world is refreshing", taxi = "Swap when you land",
	refused = "Whispers are refused here", unread = "Target an NPC to read your layer", nowho = "The search got no answer",
	empty = "Nobody else in this zone", askedall = "Everyone here was asked", stopped = "Stopped",
	nobody = "Nobody answered", nohost = "Nobody hosts here now", nomove = "No host invited you", onlysame = "Only your own layer invited: try again",
	same = "That host shares your layer", unclear = "Could not tell", wait = "A moment",
	hopsame = "Already on %s's layer", hopnohost = "%s is not hosting", hopnone = "%s did not answer",
	inviteend = "The invite closed", combat = "Swap after the fight", denied = "The game kept you on your layer",
	cap = "The game refused a swap here: another zone swaps at once",
}
L.WORDS = WORDS

-- text, kind ("info" / "action" / "good" / "bad")
function L.Status()
	if S.dormant == "ask" then return "Answer the question first", "action" end
	if S.dormant == "other" then return WORDS.dormant, "info" end
	if S.dormant == "reload" then return "Reload to use SpookieUI's Layer", "action" end
	if not S.running then return WORDS.off, "info" end
	local ask = S.ask
	if ask then
		if ask.phase == "who" then return "Searching this zone", "info" end
		if ask.phase == "asking" or ask.phase == "waiting" then
			local parts = { ask.via == "hop" and ("Asked " .. tostring(ask.target)) or ("Asked " .. ask.sent) }
			if ask.nHeard > 0 then parts[#parts + 1] = ask.nHeard .. " heard" end
			if ask.nHosts > 0 then parts[#parts + 1] = ask.nHosts .. (ask.nHosts == 1 and " hosts" or " host") end
			return table.concat(parts, " \194\183 "), "info"
		end
		if ask.phase == "invited" then return "Accept the invite", "action" end
		if ask.phase == "joined" then return "Moving", "info" end
		if ask.phase == "moved" then
			if L.Private() then return "Moved to another layer", "good" end
			return ("Moved to layer %s"):format(tostring(P.Key(ask.to))), "good"
		end
	end
	local r = S.lastResult
	if r and Now() - r.at < 60 then
		if r.key == "moved" then
			if L.Private() then return "Moved to another layer", "good" end
			return ("Moved to layer %s"):format(tostring(r.layer)), "good"
		end
		local word = WORDS[r.key]
		if word then
			if word:find("%s", 1, true) then word = word:format(tostring(r.name)) end
			return word, (r.key == "unread" or r.key == "group") and "action" or "bad"
		end
	end
	if InInstance() then return WORDS.instance, "info" end
	if InCombat() then return WORDS.combat, "info" end
	if L.Private() then
		local held, left = L.Held()
		if held then
			return ("The game refused a swap here: try again in %d min, or in another zone"):format(math.max(1, math.ceil(left / 60))), "bad"
		end
	elseif not S.current then
		return WORDS.unread, "action"
	end
	-- Whatever keeps Swap greyed says so (report 20261207-035925: "Ready" under a grey Swap while the world counted down
	-- to a refresh - L.Blocked "refresh"; a group and a flight greyed it the same silent way).
	local blocked = L.Blocked()
	if blocked and WORDS[blocked] then return WORDS[blocked], blocked == "group" and "action" or "info" end
	if L.Hosting() then
		local pause = OnBreak()
		if pause then return ("Hosting resumes in %d min"):format(math.ceil(pause / 60)), "info" end
		return "Hosting", "good"
	end
	return "Ready", "info"
end

-- /spookie layer [swap | host | stop | status] (a typed command is the player's own key press: Swap may search).
function L.Command(args)
	local word = (type(args) == "string" and args:lower():match("^%s*(%S*)")) or ""
	if not S.running and word ~= "status" then
		if S.dormant == "other" or S.dormant == "ask" then L.Ask() return end
		Print(L.Status())
		return
	end
	if word == "" then
		-- the Layer window (LayerPanel.lua), as the map's button opens it
		if ns.LayerPanel and ns.LayerPanel.Toggle then ns.LayerPanel.Toggle() end
	elseif word == "swap" then
		local ok, why = L.Swap()
		if not ok then Print(WORDS[why] or L.Status()) end
	elseif word == "host" then
		L.SetHost(not (Settings().host == true), true)
		Print(L.Hosting() and "Hosting: on." or "Hosting: off.")
	elseif word == "stop" then
		L.Stop()
	else
		local text = L.Status()
		Print(("%s. Layer %s, %d asks, %d heard, %d invites."):format(text, tostring(L.Key() or "?"), S.stats.asks, S.stats.heard, S.stats.invites))
		local t = S.traces and S.traces[1]
		if t then
			local parts = {}
			for _, e in ipairs(t.steps) do
				parts[#parts + 1] = ("%s %.1fs%s%s%s"):format(e.e, e.s, e.rows and (" rows " .. e.rows) or "", e.n and (" n " .. e.n) or "",
					e.ok == false and (" " .. tostring(e.err)) or "")
			end
			Print(("Last search %s (map %s): %s -> %s"):format(t.at, tostring(t.zone), table.concat(parts, ", "), tostring(t.result or "?")))
			Print(("Rows %s, in this zone %s, asked %s (%s known, %s from the book), %s heard, %s hosts that can move you, %s same."):format(tostring(t.rows or 0),
				tostring(t.inZone or 0), tostring(t.queued or 0), tostring(t.known or 0), tostring(t.book or 0), tostring(t.heard or 0), tostring(t.movers or 0), tostring(t.same or 0)))
		end
	end
end

--------------------------------------------------------------------------------
-- The module
--------------------------------------------------------------------------------

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Layer",
	defaults = {
		enabled = true,
		host = false,        -- off until the player turns it on once (the user's decision 3, 2026-11-15)
		autoLeave = true,    -- leave the host's group LEAVE_AFTER (6) s after the move
		combatPause = true,  -- a host invites nobody in combat and COMBAT_REST after it
	},
	neutral = { enabled = false },
	Start = Start,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

local function WithChoices()
	return { { value = "ask", label = "Ask" }, { value = "ours", label = "SpookieUI" }, { value = "layerswap", label = "LayerSwap" } }
end

-- Test mode on Map > Map > Layer (Data/Menu.lua TEST): the map's Layer button shows a stand-in number and Host's green
-- ring until it stops (LayerPanel.lua reads L.Testing); nothing is sent, nothing saved.
L.TEST_KEY = "6843"
function L.Testing() return S.testing == true end
ns.modules[MODULE_ID].test = {
	Start = function() S.testing = true Changed() end,
	Stop = function() S.testing = nil Changed() end,
	Shown = function() return S.testing == true end,
}

ns.modules[MODULE_ID].page = {
	search = "layer swap shard sharding layerswap host invite hop friend",
	footer = "Swap is on the map's Layer button  \194\183  /spookie layer swaps from the chat",
	sections = {
		{ title = "Layer swap", options = {
			{ key = "host", label = "Host", type = "check", dependsOn = "enabled",
				tip = "Invite players in your zone who ask, onto your layer. At most 6 invites in 10 minutes; never in an instance." },
			{ key = "combatPause", label = "Pause in combat", type = "check", dependsOn = "host",
				tip = "No invites while you fight, and for 2 seconds after." },
			{ key = "autoLeave", label = "Leave after a swap", type = "check", dependsOn = "enabled",
				tip = "Leave the host's group 6 seconds after you moved. The new layer stays." },
			{ label = "With LayerSwap", type = "choice", choices = WithChoices(),
				rowShownIf = function() return L.OtherInstalled() end,
				get = function() return L.Choice() or "ask" end,
				set = function(value) L.SetChoice(value ~= "ask" and value or nil) end,
				tip = "LayerSwap is installed too: which one swaps your layer. Two at once would invite twice." },
		} },
	},
}

--------------------------------------------------------------------------------
-- For docs/harness/layer.lua
--------------------------------------------------------------------------------

function L.StateForTest() return S end
function L.ResetForTest()
	StopTicker()
	if events then events:UnregisterAllEvents() end
	Fresh()
end
function L.EventsForTest() return events end
