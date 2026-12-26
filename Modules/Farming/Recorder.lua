-- Farming's recorder (wave 1 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md): what
-- the player loots, from what, where, and in what time - the player's own "n of m" and gold per hour. It runs while the
-- Farming feature is on (Farming.lua's switch), not only while a window is open; off, it listens to nothing.
--
-- One loot window is one source: Forever has no area loot (the user, 2026-11-20). At LOOT_READY each slot is read:
--   * its source from GetLootSourceInfo's first GUID: a Creature (or Vehicle) or a GameObject; an Item GUID (a clam, a
--     junkbox, a fishing crate opened from the bags) is source "c<itemID>" (C_Item.GetItemIDByGUID): its contents count
--     where it is opened and the opened item leaves that record (no double count), with no place, point or time;
--     anything else is not a farm source and is left out;
--   * the kind: fishing (IsFishingLoot; when it answers nothing, a Fishing cast within FISH_WINDOW) "f", or "p" when the catch names a pool
--     object (Data/Farm.lua's pool rows, joinable by id); else the player's last gathering cast within CAST_WINDOW seconds
--     (UNIT_SPELLCAST_SUCCEEDED, by spell ID, or by name: the names those IDs have on this client and the English ones),
--     which belongs to the first GUID looted after it (never to the next corpse looted right after a skin) and is
--     remembered for that GUID (a skin window opened again later is still a skin): skinning "s", herb gathering "h",
--     mining "m", pick pocket "k"; else "d" (a corpse) for a creature, "o" (a chest, a crate) for an object;
--   * items with their counts (GetLootSlotLink, GetLootSlotInfo's quantity); coin: a slot of Enum.LootSlotType.Money.
--     The window only OFFERS: an item counts when its "You receive loot" line (CHAT_MSG_LOOT, LOOT_ITEM_SELF(_MULTIPLE))
--     comes while the window is open or within RECEIPT_GRACE after it closed - full bags leave it on the corpse and it
--     does not count. A secret line (rulebook: CHAT_MSG texts can be, in an instance) makes the waiting windows count
--     what they offered, as before 0.99.191; so does a client without CHAT_MSG_LOOT.
-- Counted once: LOOT_READY fires twice for one corpse (SpookieProbe World.lua) and a corpse may be opened again, so a
-- corpse, a chest, a pick pocket and a skin count once per GUID (their reads joined: each item's largest count). A herb
-- or ore node can be gathered again (another swing, a respawn under the same GUID): once per gathering cast. Fishing:
-- once per loot window (until LOOT_CLOSED).
-- A locked slot (a roll, a master looter's) is not the player's: the items and coin the player did get still count in
-- the record, but the source gets no try - a group's corpse would read low for its rolled items (own n/m).
-- Own n/m is per kill (0.99.421, OnDeath): a tagged creature's death is a try, looted or not, as Classic's chance is
-- per kill; a corpse it was before only when lootable (a kill with nothing on it opens no loot window).
-- Coin: the loot slot names no amount. The amount is the GetMoney rise (PLAYER_MONEY) while that window is open, or
-- within COIN_GRACE seconds after it closed - exactly what reached the player (a group's share, auto loot too; the
-- "You loot" line would add only timers, 0.99.191). Windows with a coin slot queue up (first in, first paid, each until its own deadline), so a corpse looted right after
-- another does not take its coin. A share of what another in the group looted comes with no window: a rise within
-- COIN_GRACE of a money line (CHAT_MSG_MONEY), before or after it, counts in the record only (what dropped it is not
-- known, so no source gets it). Other money (a vendor, a quest) has no such line. /spookie probe farm shows the last window read.
-- Place: a cave's or building's own map (C_Map's Micro or Dungeon type in the open world, e.g. Jangolode Mine) goes up
-- to its zone, so one zone is one place (inside an instance the client gives no map at all).
-- Place: the player's map (C_Map.GetBestMapForUnit) and position at loot time, as "uiMapID"; inside an instance the
-- client gives neither (rulebook 2026-11-09), so the place is "i<instance ID>" as Data/Farm.lua keys instances.
--
-- Storage, SpookieUIFarmDB (account-wide, its own SavedVariable):
--   { version = 1, nextId, current = id of the running session or nil,
--     sessions = { record, ... }, days = { record, ... }   oldest first
--     archive = { records = n, src = { [source] = totals } } }
--   record = { id, start, stop, kind, char, paused, pausedAt, pauseWhy, restSince, leftAt, lastAt, count,
--              places = { [place] = tries }, tries = { [kind] = n }, items = { [itemID] = n }, coin,
--              src = { [source] = totals } }  (a session), or
--            { id, day = YYYYMMDD, zone = place, count, places, tries, items, coin, src } (a day block: what was looted
--            outside a session, one per place and day)
--   totals = { t = tries, c = coin, i = { [itemID] = count }, h = { [itemID] = tries that had it }, p = { "place:x:y" } }
--   source = kind .. id ("d1234" a corpse of npc 1234, "s1234" its skin, "h1617" a herb node, "p180248" a pool),
--            kind .. "n" .. id for a herb or ore gathered from a creature ("hn1234": never an object's id), "c5523" an
--            item opened from the bags (its tries are opens; never in a record's tries or places), or
--            "f:<place>:<subzone>" for open water (no API names the AreaTable area the pack's fishing rows use: the
--            window matches the place and the subzone's name against the pack's areas)
-- Each record carries its own per-source totals, so a Count switch or a delete needs no bookkeeping: the totals the
-- model reads (R.Totals) are the archive plus every counted record. They are summed once and then kept up to date by
-- every try, item and coin as it is recorded; Count, Delete, a cap and a damaged file make them sum again.
-- Caps: CAPS.sessions sessions and CAPS.days day blocks, the oldest go first (never the running session). A counted
-- record that goes is folded into the archive first, so the player's own n/m outlives it (its time does not: pace
-- reads sessions only); an excluded one simply goes. The archive keeps CAPS.archive sources (the least tried go).
-- A record that is not a table, or lacks its tries, src or places, is dropped when the file is read (a damaged file).
-- Pauses (paused time is no farming time; loot while paused still counts): AFK or dead pause at once. A rest area (a
-- city, an inn) pauses only after REST_IDLE seconds without loot, from the last loot - fishing in a city is farming.
-- A pause by hand (R.Pause, the user 2026-12-22) ends only by hand (R.Continue), never by coming back from AFK or a death, and
-- while it lasts nothing counts: not a kill, not the loot of a corpse killed before it, not the coin (Held). A creature
-- killed in the pause counts nothing afterwards either (entry.silent).
-- A session left running at a logout or /reload goes on after it (the time away is paused; after a crash, from its
-- last loot) unless the player was away longer than STALE or another character logs in: then it ends where it was left.
-- A session's kind is the one it was started for (R.Start(kind)), else R.SessionKind works it out.
local _, ns = ...

local Guard = ns.Guard("farming")
local Plain, Call = ns.Plain, ns.Call

local R = {}
ns.FarmRecorder = R

R.CAPS = { sessions = 300, days = 120, archive = 3000, points = 8 }
R.CAST_WINDOW = 2.5 -- seconds from a gathering cast to its loot
R.FISH_WINDOW = 30  -- seconds from a Fishing cast (the channel's start) to its catch, when IsFishingLoot says nothing
R.COIN_GRACE = 1.5  -- seconds after LOOT_CLOSED in which the coin of that window may still arrive
R.RECEIPT_GRACE = 3 -- seconds after LOOT_CLOSED in which a window's "You receive loot" lines may still arrive
R.STALE = 30 * 60   -- a session left running longer than this across a logout ends where it was left
R.MIN_SESSION = 60  -- a stopped session with nothing looted and less farming time than this is not kept
R.REST_IDLE = 120   -- seconds without loot in a rest area before the session pauses (from the last loot)
local BOBBER = 35591 -- the fishing bobber's object: a catch from open water, not a pool

-- Gathering spells by ID (Classic's ranks; Forever may use others) and by name: the names of these IDs as this client
-- calls them, and the English names as a fallback.
local GATHER = {
	[8613] = "s", [8617] = "s", [8618] = "s", [10768] = "s",   -- Skinning
	[2366] = "h", [2368] = "h", [3570] = "h", [11993] = "h",   -- Herb Gathering
	[2575] = "m", [2576] = "m", [3564] = "m", [10248] = "m",   -- Mining
	[921] = "k",                                               -- Pick Pocket
	[7620] = "f", [7731] = "f", [7732] = "f", [18248] = "f",   -- Fishing
}
local GATHER_NAMES = { Skinning = "s", ["Herb Gathering"] = "h", Herbalism = "h", Mining = "m", ["Pick Pocket"] = "k", Fishing = "f" }
local gatherByName -- name -> kind; asked again until the client named at least one of the IDs
local function GatherKind(spellID)
	if GATHER[spellID] then return GATHER[spellID] end
	if not gatherByName then
		local map, found = {}, false
		for name, kind in pairs(GATHER_NAMES) do map[name] = kind end
		local getName = C_Spell and C_Spell.GetSpellName
		for id, kind in pairs(GATHER) do
			local name = Plain(Call(getName, id), "string")
			if name and name ~= "" then map[name] = kind found = true end
		end
		if found then gatherByName = map else gatherByName = nil end
		map = gatherByName or map
		local name = Plain(Call(getName, spellID), "string")
		return name and map[name] or nil
	end
	local name = Plain(Call(C_Spell and C_Spell.GetSpellName, spellID), "string")
	return name and gatherByName[name] or nil
end

--------------------------------------------------------------------------------
-- The saved file
--------------------------------------------------------------------------------

local version = 0 -- goes up on every change (the model's and the window's caches)
function R.Version() return version end
-- Who wants to hear of a change (the window, the session block): told once per frame however many changes came in it
-- (a loot window is several), on the next frame - never inside the loot or money event that made it.
local listeners, notifyArmed = {}, false
local function Notify()
	notifyArmed = false
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn, version)
		if not ok then ns.HandleError(err) end
	end
end
local function Changed()
	version = version + 1
	if notifyArmed or #listeners == 0 then return end
	if C_Timer and C_Timer.After then
		notifyArmed = true
		C_Timer.After(0, Notify)
	end
end
-- fn(version) after any change of the records or the totals (coalesced per frame).
function R.OnChange(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

local totals -- the summed totals (R.Totals), nil when they must be summed again
local function Invalidate() totals = nil end

-- A record as the recorder writes it (a damaged file's other entries are dropped).
local function Whole(rec)
	return type(rec) == "table" and type(rec.tries) == "table" and type(rec.src) == "table" and type(rec.places) == "table"
		and type(rec.items) == "table" and type(rec.id) == "number"
end

local checkedFile -- the file table last checked for damaged records
local function Saved()
	local saved = SpookieUIFarmDB
	if type(saved) ~= "table" or saved.version ~= 1 then
		saved = { version = 1, nextId = 1, sessions = {}, days = {}, archive = { records = 0, src = {} } }
		SpookieUIFarmDB = saved
	end
	if checkedFile ~= saved then
		if type(saved.sessions) ~= "table" then saved.sessions = {} end
		if type(saved.days) ~= "table" then saved.days = {} end
		if type(saved.archive) ~= "table" or type(saved.archive.src) ~= "table" then saved.archive = { records = 0, src = {} } end
		if type(saved.nextId) ~= "number" then saved.nextId = 1 end
		for _, list in ipairs({ saved.sessions, saved.days }) do
			for i = #list, 1, -1 do
				if not Whole(list[i]) then table.remove(list, i) end
			end
			for _, rec in ipairs(list) do
				if rec.id >= saved.nextId then saved.nextId = rec.id + 1 end
			end
		end
		for key, s in pairs(saved.archive.src) do
			if type(s) ~= "table" or type(s.i) ~= "table" or type(s.h) ~= "table" then saved.archive.src[key] = nil end
		end
		checkedFile = saved
		Invalidate()
	end
	return saved
end
R.DB = Saved

local function Now() return GetServerTime() end

local function NewRecord(saved)
	local id = saved.nextId
	saved.nextId = id + 1
	return { id = id, count = true, places = {}, tries = {}, items = {}, coin = 0, src = {} }
end

local function Totals(src, key)
	local s = src[key]
	if not s then
		s = { t = 0, c = 0, i = {}, h = {} }
		src[key] = s
	end
	return s
end

-- One record's totals folded into another totals table (the archive's, or a sum).
local function Fold(into, from)
	for key, s in pairs(from) do
		local t = Totals(into, key)
		t.t = t.t + (s.t or 0)
		t.c = t.c + (s.c or 0)
		for id, n in pairs(s.i or {}) do t.i[id] = (t.i[id] or 0) + n end
		for id, n in pairs(s.h or {}) do t.h[id] = (t.h[id] or 0) + n end
	end
end
R.Fold = Fold

-- The archive's sources over the cap: the least tried go.
local function TrimArchive(archive)
	local keys = {}
	for key in pairs(archive.src) do keys[#keys + 1] = key end
	if #keys <= R.CAPS.archive then return end
	table.sort(keys, function(a, b) return (archive.src[a].t or 0) > (archive.src[b].t or 0) end)
	for i = R.CAPS.archive + 1, #keys do archive.src[keys[i]] = nil end
end

-- A list over its cap: the oldest go (never the running session), a counted one into the archive first.
local function Cap(saved, list, cap)
	local i, removed = 1, false
	while #list > cap and i <= #list do
		local rec = list[i]
		if rec.id == saved.current then
			i = i + 1
		else
			table.remove(list, i)
			removed = true
			if rec.count ~= false then
				Fold(saved.archive.src, rec.src or {})
				saved.archive.records = (saved.archive.records or 0) + 1
			end
		end
	end
	if removed then
		TrimArchive(saved.archive)
		Invalidate()
	end
end

-- The running session (nil when none).
function R.Running()
	local saved = Saved()
	if not saved.current then return nil end
	for i = #saved.sessions, 1, -1 do
		if saved.sessions[i].id == saved.current then return saved.sessions[i] end
	end
	saved.current = nil
	return nil
end

-- Seconds of a running session's rest-area pause so far (REST_IDLE after the last loot or the arrival, until now).
local function RestIdle(rec, now)
	if not (rec.restSince and not rec.pausedAt and not rec.stop) then return 0 end
	local base = math.max(rec.restSince, rec.lastAt or 0)
	return math.max(0, now - (base + R.REST_IDLE))
end

-- A session's farming time in seconds: start to stop (or now), less the paused time.
function R.ActiveSeconds(rec, now)
	if not (rec and rec.start) or rec.waiting then return 0 end
	now = now or Now()
	local stop = rec.stop or now
	local paused = (rec.paused or 0) + ((rec.pausedAt and not rec.stop) and math.max(0, now - rec.pausedAt) or 0) + RestIdle(rec, now)
	return math.max(0, stop - rec.start - paused)
end

-- Why a running session counts no time now: "hand", "wait" (no kill yet), "afk", "dead", "rest" or nil.
function R.PausedWhy(rec, now)
	if not rec or rec.stop then return nil end
	if rec.pausedAt and rec.pauseWhy == "hand" then return "hand" end
	if rec.waiting then return "wait" end
	if rec.pausedAt then return rec.pauseWhy end
	if RestIdle(rec, now or Now()) > 0 then return "rest" end
	return nil
end

-- Whether a record is paused by hand: nothing counts into it.
local function Held(rec) return rec.pausedAt ~= nil and rec.pauseWhy == "hand" and not rec.stop end

-- The rest-area pause up to now made paused time (its idle clock goes on from now).
local function FoldRest(rec, now)
	local idle = RestIdle(rec, now)
	if idle > 0 then
		rec.paused = (rec.paused or 0) + idle
		rec.restSince = now - R.REST_IDLE
	end
end

-- Today as YYYYMMDD (the player's own calendar day).
local function Today() return tonumber(date("%Y%m%d")) end
R.Today = Today

-- The record loot goes into now: the running session, else this place's block for today.
local function Target(saved, place)
	local session = R.Running()
	if session then return session end
	local day = Today()
	for i = #saved.days, 1, -1 do
		local rec = saved.days[i]
		if rec.day == day and rec.zone == place then return rec end
		if rec.day ~= day then break end -- (the list is oldest first: earlier days need no look)
	end
	local rec = NewRecord(saved)
	rec.day, rec.zone = day, place
	saved.days[#saved.days + 1] = rec
	Cap(saved, saved.days, R.CAPS.days)
	return rec
end

--------------------------------------------------------------------------------
-- Sessions
--------------------------------------------------------------------------------

local SetSessionEvents -- below

-- Pauses or resumes the running session as the player's state says: AFK and dead at once; a rest area starts its idle
-- clock (RestIdle).
function R.CheckPause(now)
	local rec = R.Running()
	if not rec or Held(rec) then return end -- (a pause by hand ends only by hand)
	now = now or Now()
	local resting = Plain(Call(IsResting), "boolean") == true
	local reason
	if Plain(Call(UnitIsAFK, "player"), "boolean") then reason = "afk"
	elseif Plain(Call(UnitIsDeadOrGhost, "player"), "boolean") then reason = "dead" end
	if reason and not rec.pausedAt then
		FoldRest(rec, now)
		rec.pausedAt, rec.pauseWhy = now, reason
		Changed()
	elseif not reason and rec.pausedAt then
		rec.paused = (rec.paused or 0) + math.max(0, now - rec.pausedAt)
		rec.pausedAt, rec.pauseWhy = nil, nil
		if rec.restSince then rec.restSince = now end
		Changed()
	elseif reason and rec.pauseWhy ~= reason then
		rec.pauseWhy = reason
	end
	if resting and not rec.restSince then
		rec.restSince = now
		Changed()
	elseif not resting and rec.restSince then
		FoldRest(rec, now)
		rec.restSince = nil
		Changed()
	end
end

local enabled = false

-- Pauses the running session by hand; an AFK or death pause under way becomes one. Returns the session or nil.
function R.Pause()
	local rec = R.Running()
	if not rec or Held(rec) then return rec end
	local now = Now()
	if not rec.pausedAt then
		FoldRest(rec, now)
		rec.pausedAt = now
	end
	rec.pauseWhy = "hand"
	Changed()
	return rec
end

-- Goes on after a pause by hand (still AFK or dead: that pause starts now).
function R.Continue()
	local rec = R.Running()
	if not rec or not Held(rec) then return rec end
	local now = Now()
	rec.paused = (rec.paused or 0) + math.max(0, now - rec.pausedAt)
	rec.pausedAt, rec.pauseWhy, rec.restSince = nil, nil, nil
	R.CheckPause(now)
	Changed()
	return rec
end

-- Starts a session (the running one when there is one). nil while the feature is off. kind: what the player sets out
-- to farm (a kind letter), kept as the session's kind; without it R.SessionKind works it out. farm: { key, name } of the
-- farm it was started at (Farms.lua), or nil.
function R.Start(kind, farm)
	if not enabled then return nil end
	local running = R.Running()
	if running then return running end
	local saved = Saved()
	local rec = NewRecord(saved)
	-- (waiting: its clock starts at the first kill, skin, node or catch - ReadLoot - so getting ready is no farming time)
	rec.start, rec.paused, rec.kind, rec.waiting = Now(), 0, type(kind) == "string" and kind or nil, true
	if type(farm) == "table" and farm.name then rec.farm = { key = farm.key, name = farm.name } end
	rec.char = ns.CharacterKey and ns.Call(ns.CharacterKey) or nil -- (another character never resumes it)
	saved.sessions[#saved.sessions + 1] = rec
	saved.current = rec.id
	Cap(saved, saved.sessions, R.CAPS.sessions)
	R.CheckPause(rec.start)
	SetSessionEvents(true)
	Changed()
	return rec
end

-- A session's kind: the one it was started for, else the gathering kind with the most tries (a skinning session has as
-- many kills as skins: it is a skinning one), else "d" with any kill, else the kind with the most tries; nil when empty.
local GATHER_KINDS = { s = true, h = true, m = true, f = true, p = true, k = true }
function R.SessionKind(rec)
	if not rec then return nil end
	if rec.kind then return rec.kind end
	local best, most, any, anyMost
	for kind, n in pairs(rec.tries or {}) do
		if n > 0 then
			if GATHER_KINDS[kind] and (not most or n > most or (n == most and kind < best)) then best, most = kind, n end
			if not anyMost or n > anyMost or (n == anyMost and kind < any) then any, anyMost = kind, n end
		end
	end
	if best then return best end
	if (rec.tries or {}).d then return "d" end
	return any
end

local function Empty(rec)
	for _, n in pairs(rec.tries) do if n > 0 then return false end end
	return (rec.coin or 0) == 0
end

-- Stops the running session (at `at`, a server time, when given: a session left running across a long logout).
function R.Stop(at)
	local rec = R.Running()
	if not rec then return nil end
	local saved = Saved()
	local stop = math.max(at or Now(), rec.start)
	if rec.pausedAt then
		rec.paused = (rec.paused or 0) + math.max(0, stop - rec.pausedAt)
		rec.pausedAt, rec.pauseWhy = nil, nil
	end
	FoldRest(rec, stop)
	rec.stop, rec.leftAt, rec.restSince = stop, nil, nil
	saved.current = nil
	SetSessionEvents(false)
	if Empty(rec) and R.ActiveSeconds(rec) < R.MIN_SESSION then
		for i = #saved.sessions, 1, -1 do if saved.sessions[i] == rec then table.remove(saved.sessions, i) break end end
		rec = nil
		Invalidate()
	end
	Changed()
	return rec
end

-- Ends the running session into the history (an empty one is not kept) and starts from zero at the same farm.
function R.Reset()
	local rec = R.Running()
	if not rec then return nil end
	local kind, farm = rec.kind, rec.farm
	local kept = R.Stop()
	if kept and Empty(kept) then R.Delete(kept.id) end
	return R.Start(kind, farm)
end

--------------------------------------------------------------------------------
-- History: Count and Delete (the window's History tab, wave 3)
--------------------------------------------------------------------------------

-- A session or day block by its id, and the list that holds it.
function R.Find(id)
	local saved = Saved()
	for _, list in ipairs({ saved.sessions, saved.days }) do
		for i, rec in ipairs(list) do
			if rec.id == id then return rec, list, i end
		end
	end
	return nil
end

-- Count on or off: an entry not counted changes no number (its loot stays in it).
function R.SetCount(id, on)
	local rec = R.Find(id)
	if not rec then return false end
	on = on and true or false
	if (rec.count ~= false) ~= on then
		rec.count = on
		Invalidate()
	end
	Changed()
	return true
end

-- Deletes a session or a day block (the running session stops first: an empty one is gone already, which is done).
function R.Delete(id)
	local saved = Saved()
	if saved.current == id and not R.Stop() then return true end
	local rec, list, i = R.Find(id)
	if not rec then return false end
	table.remove(list, i)
	Invalidate()
	Changed()
	return true
end

-- Takes one item out of a record (the tracker's right-click: a wrong count, a stray drop): its count and every
-- source's count of it go; the tries stay (the corpse was still looted). Returns true when it was there.
function R.RemoveItem(id, itemID)
	local rec = R.Find(id)
	if not (rec and itemID and rec.items[itemID]) then return false end
	rec.items[itemID] = nil
	for _, s in pairs(rec.src) do
		if s.i then s.i[itemID] = nil end
		if s.h then s.h[itemID] = nil end
	end
	Invalidate()
	Changed()
	return true
end

function R.Sessions() return Saved().sessions end
function R.Days() return Saved().days end

-- Every counted record (sessions and day blocks), oldest first per list.
function R.Counted()
	local out = {}
	local saved = Saved()
	for _, list in ipairs({ saved.sessions, saved.days }) do
		for _, rec in ipairs(list) do
			if rec.count ~= false then out[#out + 1] = rec end
		end
	end
	return out
end

-- A record changed by hand (or a test's): the totals are summed again and the listeners told.
function R.Retotal()
	Invalidate()
	Changed()
end

-- Per-source totals of the archive and every counted record: { [source] = { t, c, i, h } }. Shared: read it, do not
-- change it (kept up to date as loot is recorded; summed again after Count, Delete, a cap).
function R.Totals()
	local saved = Saved()
	if totals then return totals end
	local out = {}
	Fold(out, saved.archive.src)
	for _, rec in ipairs(R.Counted()) do Fold(out, rec.src or {}) end
	totals = out
	return out
end

-- A source key's parts: kind letter and id ("d1234" -> "d", 1234; "hn1234" -> "h", 1234, true: from a creature), or for
-- open water "f", place, subzone.
function R.ParseSource(key)
	if type(key) ~= "string" then return nil end
	if key:sub(1, 2) == "f:" then
		local place, sub = key:match("^f:([^:]*):(.*)$")
		return "f", place, sub
	end
	local kind, npc, id = key:match("^(%a)(n?)(%d+)$")
	return kind, tonumber(id), npc == "n" or nil
end

--------------------------------------------------------------------------------
-- Loot
--------------------------------------------------------------------------------

local MONEY = Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2
local ITEM = Enum and Enum.LootSlotType and Enum.LootSlotType.Item or 1
local RING_MAX = 200

local lastCast  -- { kind, at = GetTime(), serial, guid = the GUID it went to }
local fishCast  -- GetTime() of the last Fishing cast
local castSerial = 0
local seen, seenOrder = {}, {}     -- dedupe key -> { rec, srcKey, items = { [id] = count }, coin, noTry }
local claims, claimOrder = {}, {}  -- GUID -> { kind, serial }: what a gathering cast made of it
local windowSerial = 1
local coinQueue = {} -- { entry, untilAt (nil while its window is open) }, oldest first
local lastMoney
local shareUntil -- a money line came: a rise until then is loot
local spare      -- { coin, untilAt }: a rise no window waits for, until its money line comes

R.last = nil -- the last window read, for /spookie probe farm

-- The player's place now: "uiMapID" and a point "uiMapID:x:y" (x, y in % with one decimal), or "i<instance ID>".
local MICRO = Enum and Enum.UIMapType and Enum.UIMapType.Micro or 5
local DUNGEON = Enum and Enum.UIMapType and Enum.UIMapType.Dungeon or 4
-- A cave's or building's map goes up to the zone around it (module comment).
local function ZoneMap(map)
	for _ = 1, 4 do
		local info = Call(C_Map.GetMapInfo, map)
		if type(info) ~= "table" then return map end
		local kind, parent = Plain(info.mapType, "number"), Plain(info.parentMapID, "number")
		if not (kind == MICRO or kind == DUNGEON) or not parent or parent <= 0 then return map end
		map = parent
	end
	return map
end

local function Place()
	local map = Plain(Call(C_Map.GetBestMapForUnit, "player"), "number")
	if map then map = ZoneMap(map) end
	if map then
		local pos = Call(C_Map.GetPlayerMapPosition, map, "player")
		local x, y
		if type(pos) == "table" then x, y = Call(pos.GetXY, pos) end
		x, y = Plain(x, "number"), Plain(y, "number")
		local point = (x and y and (x > 0 or y > 0)) and ("%d:%.1f:%.1f"):format(map, x * 100, y * 100) or nil
		return tostring(map), point
	end
	local instanceID = Plain(select(8, Call(GetInstanceInfo)), "number")
	if instanceID and instanceID > 0 then return "i" .. instanceID, nil end
	return "?", nil
end
R.Place = Place

-- A GUID's type and id ("Creature-0-1-2-3-<npc>-<spawn>").
local function GuidParts(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	return kind, tonumber(id)
end

local function Ring(map, order, key, value)
	if map[key] == nil then order[#order + 1] = key end
	map[key] = value
	while #order > RING_MAX do map[table.remove(order, 1)] = nil end
end

-- The summed totals too, while they are kept (a counted record's source with a try).
local function Live(entry) return totals and entry.rec.count ~= false and not entry.noTry end

-- Whether a window's entry counts nothing now: its record is paused by hand, or it was made in such a pause.
local function Silent(entry) return entry.silent or Held(entry.rec) end

local function AddTry(entry, kind, place, point)
	if Silent(entry) then return end
	local rec = entry.rec
	rec.tries[kind] = (rec.tries[kind] or 0) + 1
	rec.places[place] = (rec.places[place] or 0) + 1
	local s = Totals(rec.src, entry.srcKey)
	s.t = s.t + 1
	if point then
		s.p = s.p or {}
		if #s.p < R.CAPS.points then s.p[#s.p + 1] = point end
	end
	if Live(entry) then local t = Totals(totals, entry.srcKey) t.t = t.t + 1 end
end

local function AddItem(entry, id, count, first)
	if Silent(entry) then return end
	local rec = entry.rec
	rec.items[id] = (rec.items[id] or 0) + count
	if entry.noTry then return end
	for _, s in ipairs({ Totals(rec.src, entry.srcKey), Live(entry) and Totals(totals, entry.srcKey) or nil }) do
		s.i[id] = (s.i[id] or 0) + count
		if first then s.h[id] = (s.h[id] or 0) + 1 end
	end
end

local function AddCoin(entry, copper)
	if Silent(entry) then return end
	local rec = entry.rec
	rec.coin = (rec.coin or 0) + copper
	if entry.noTry then return end
	for _, s in ipairs({ Totals(rec.src, entry.srcKey), Live(entry) and Totals(totals, entry.srcKey) or nil }) do
		s.c = (s.c or 0) + copper
	end
end

--------------------------------------------------------------------------------
-- Receipts: what the window offered counts when its line comes (module comment)
--------------------------------------------------------------------------------

local issecret = issecretvalue or function() return false end
local waiting = {}         -- entries whose window is open, or closed less than RECEIPT_GRACE ago
local receiptsOn = false   -- CHAT_MSG_LOOT is heard (SetEnabled)
R.alertWorth = nil         -- copper: an item got worth at least this alerts (Farming.lua; nil = off)

-- A valuable item got: the drop alerts' toast with its worth, and their loot sound.
local function Alert(id, count, link)
	local worth = R.alertWorth
	if not worth or worth <= 0 then return end
	local M, L, T, A = ns.FarmModel, ns.FarmLists, ns.FarmTip, ns.DropAlerts
	if not (M and L and T and A and A.FireValue) then return end
	local each = M.ItemValue(id, L.Deps())
	if not each or each * count < worth then return end
	link = Plain(link, "string") or Plain((select(2, Call(C_Item.GetItemInfo, id))), "string")
	if not link then return end
	A.FireValue({ itemID = id, link = link, label = T.Coins(each * count) })
end

local function Receive(entry, id, count, link)
	AddItem(entry, id, count, entry.items[id] == nil)
	entry.items[id] = (entry.items[id] or 0) + count
	Alert(id, count, link)
end

-- A window's entry waits for its lines (again, when a corpse is opened again).
local function Wait(entry)
	if not entry.waiting then
		entry.waiting = true
		waiting[#waiting + 1] = entry
	end
	entry.untilAt = nil
	if not receiptsOn then entry.trust = true end
end

-- Entries past their grace leave the list; a trusted one (a secret line came) counts what it offered and did not get.
local function Expire(all)
	local nowT, changed = GetTime(), false
	for i = #waiting, 1, -1 do
		local e = waiting[i]
		if all or (e.untilAt and nowT > e.untilAt) then
			if e.trust then
				for id, offered in pairs(e.offer or {}) do
					local got = e.items[id] or 0
					if offered > got then Receive(e, id, offered - got) changed = true end
				end
			end
			e.waiting, e.trust = nil, nil
			table.remove(waiting, i)
		end
	end
	if changed then Changed() end
end

-- The client's format strings as patterns: "%s" -> "(.+)", "%d" -> "(%d+)", everything else literal.
local function Pattern(fmt)
	if type(fmt) ~= "string" then return nil end
	local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
	p = p:gsub("%%s", "(.+)")
	p = p:gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end
local lootPatterns -- (the multiple form first: the single one would swallow its "x3")

-- "You receive loot: [link]x3" -> link, 3 (nil for anything else).
local function ParseLootLine(msg)
	if not lootPatterns then
		lootPatterns = {}
		for _, fmt in ipairs({ LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF }) do lootPatterns[#lootPatterns + 1] = Pattern(fmt) end
	end
	for _, p in ipairs(lootPatterns) do
		local link, n = msg:match(p)
		if link then return link, tonumber(n) or 1 end
	end
	return nil
end

local function OnLootLine(msg)
	if issecret(msg) then
		local nowT = GetTime()
		for _, e in ipairs(waiting) do if not (e.untilAt and nowT > e.untilAt) then e.trust = true end end
		return
	end
	msg = Plain(msg, "string")
	if not msg then return end
	local link, count = ParseLootLine(msg)
	local id = link and tonumber(link:match("item:(%d+)"))
	if not id then return end
	Expire()
	for _, e in ipairs(waiting) do
		if (e.offer and e.offer[id] or 0) > (e.items[id] or 0) then
			Receive(e, id, count, link)
			Changed()
			return
		end
	end
end

-- The first GUID GetLootSourceInfo names for a slot (its returns: guid, quantity, guid, quantity ...).
local function SlotSource(slot)
	local got = { pcall(GetLootSourceInfo, slot) }
	if not got[1] then return nil end
	for i = 2, #got, 2 do
		local guid = Plain(got[i], "string")
		if guid and guid ~= "" then return guid end
	end
	return nil
end

local function ItemOf(slot)
	local link = Plain(Call(GetLootSlotLink, slot), "string")
	return link and tonumber(link:match("item:(%d+)")) or nil
end

-- One LOOT_READY: each slot's source, kind, items and coin, counted once (module comment above).
-- A source's first try (its GUID, or its window): the record it goes to, the try, the session clock (Wait above).
local function NewEntry(saved, skey, srcKey, kind, place, point, noTry)
	local entry = { rec = Target(saved, place), srcKey = srcKey, items = {}, noTry = noTry }
	Ring(seen, seenOrder, skey, entry)
	if Held(entry.rec) then entry.silent = true return entry end -- (no try, no clock, no last loot)
	if not entry.noTry then AddTry(entry, kind, place, point) end
	local rec = entry.rec
	if rec.waiting and not rec.stop then
		-- (the first try: the clock starts now; what it counted while waiting is dropped)
		rec.start, rec.paused, rec.pausedAt, rec.pauseWhy, rec.waiting = Now(), 0, nil, nil, nil
		if rec.restSince then rec.restSince = rec.start end
	end
	if rec.start and not rec.stop then FoldRest(rec, Now()) end -- (a rest-area pause ends here)
	entry.rec.lastAt = Now()
	return entry
end

-- A kill (0.99.421; the user 2026-12-06, report 080434: "..."): a creature you tagged that dies is a try at its death, looted or not
-- (Classic's drop chance is per kill). The combat log is closed to addons (rulebook), so the death is seen where the
-- addon sees units: the target's UNIT_HEALTH, and a nameplate taken away (a dead mob's plate goes at its death; one
-- that only went out of range is alive and left out). Once per GUID: its corpse's loot window then adds no second try
-- (the same "d:<guid>" key ReadLoot uses).
local function OnDeath(unit)
	local guid = Plain(Call(UnitGUID, unit), "string")
	local gtype, id = GuidParts(guid)
	if (gtype ~= "Creature" and gtype ~= "Vehicle") or not id then return end
	if seen["d:" .. guid] then return end
	if Plain(Call(UnitIsDead, unit), "boolean") ~= true then return end
	if Plain(Call(UnitIsTapDenied, unit), "boolean") == true then return end -- (another's kill)
	if Plain(Call(UnitPlayerControlled, unit), "boolean") == true then return end -- (a pet, a player's guardian)
	if Plain(Call(UnitIsFriend, "player", unit), "boolean") == true then return end
	local place, point = Place()
	NewEntry(Saved(), "d:" .. guid, "d" .. id, "d", place, point, false)
	if R.Running() then R.CheckPause() end
	Changed()
end
-- (the plates come through the one plate bus, Nameplates/PlateBus.lua: a plate taken back while the feature is on)
local busAdded = false
local function JoinBus()
	local bus = ns.PlateBus
	if not bus then return end
	if not busAdded then
		busAdded = true
		bus.Add("farmingKills", { order = 80, Removed = function(_, unit) OnDeath(unit) end, Active = function() return enabled end })
	end
	bus.Update()
end

local function ReadLoot()
	local n = Plain(Call(GetNumLootItems), "number") or 0
	if n <= 0 then return end
	local nowT = GetTime()
	-- (IsFishingLoot decides; only when it answers nothing does a Fishing cast within FISH_WINDOW)
	local fishing = Plain(Call(IsFishingLoot), "boolean")
	if fishing == nil then fishing = fishCast ~= nil and nowT - fishCast <= R.FISH_WINDOW end
	local recent = lastCast and (nowT - lastCast.at) <= R.CAST_WINDOW and lastCast or nil
	-- The gathering kind of a GUID: a recent cast's (it goes to the first GUID it meets), else what a cast made of it
	-- before (a window opened again), else none. Returns the kind and the cast's serial.
	local function CastFor(guid)
		if recent and (recent.guid == nil or recent.guid == guid) then
			recent.guid = guid
			Ring(claims, claimOrder, guid, { kind = recent.kind, serial = recent.serial })
			return recent.kind, recent.serial
		end
		local claim = claims[guid]
		if claim then return claim.kind, claim.serial end
		return nil
	end
	local place, point = Place()
	local bySource, order = {}, {}
	local function SourceFor(guid)
		local skey, srcKey, kind
		local gtype, id = GuidParts(guid)
		if gtype == "Item" then
			-- (a clam, a junkbox, a fishing crate opened from the bags - first: a fishing cast just before must not claim
			-- it; one source per window, as a stack keeps one GUID)
			local itemID = Plain(Call(C_Item.GetItemIDByGUID, guid), "number")
			if not itemID then return nil end
			kind, srcKey, skey = "c", "c" .. itemID, "c:w" .. windowSerial
		elseif fishing then
			if gtype == "GameObject" and id and id ~= BOBBER then kind, srcKey = "p", "p" .. id
			else kind, srcKey = "f", "f:" .. place .. ":" .. (Plain(Call(GetSubZoneText), "string") or "") end
			skey = "f:w" .. windowSerial
		else
			if not id then return nil end
			local cast, serial
			if gtype == "Creature" or gtype == "Vehicle" then
				cast, serial = CastFor(guid)
				if cast ~= "s" and cast ~= "h" and cast ~= "m" and cast ~= "k" then cast = nil end
				kind = cast or "d"
				srcKey = kind .. ((kind == "h" or kind == "m") and "n" or "") .. id
			elseif gtype == "GameObject" then
				cast, serial = CastFor(guid)
				if cast ~= "h" and cast ~= "m" then cast = nil end
				kind = cast or "o"
				srcKey = kind .. id
			else
				return nil -- a player, anything else: no farm source
			end
			skey = kind .. ":" .. guid .. ((kind == "h" or kind == "m") and (":" .. tostring(serial)) or "")
		end
		local s = bySource[skey]
		if not s then
			s = { key = skey, srcKey = srcKey, kind = kind, items = {}, coin = false, locked = false }
			bySource[skey] = s
			order[#order + 1] = s
		end
		return s
	end
	-- (a slot that names no source - unproven, but a coin slot might not - goes to the window's one source)
	local loose = {}
	local function Put(s, slot, slotType)
		if slotType == MONEY then
			s.coin = true
			return
		end
		local id = ItemOf(slot)
		local _, _, quantity, _, _, locked = Call(GetLootSlotInfo, slot)
		quantity = Plain(quantity, "number") or 1
		if Plain(locked, "boolean") == true then s.locked = true
		elseif id then s.items[id] = (s.items[id] or 0) + math.max(1, quantity) end
	end
	for slot = 1, n do
		local slotType = Plain(Call(GetLootSlotType, slot), "number")
		if slotType == MONEY or slotType == ITEM then
			local guid = SlotSource(slot)
			local s = (guid or fishing) and SourceFor(guid)
			if s then Put(s, slot, slotType) elseif not guid then loose[#loose + 1] = { slot, slotType } end
		end
	end
	if #order == 1 then
		for _, l in ipairs(loose) do Put(order[1], l[1], l[2]) end
	end
	if #order == 0 then return end
	local saved = Saved()
	for _, s in ipairs(order) do
		local entry = seen[s.key]
		if not entry and s.kind == "c" then
			-- Opened from the bags: its contents count where it is opened, and the opened one leaves that record (it was
			-- counted as an item when looted - no double count). A try for its own source only: no place, no point, no
			-- time (opening clams in a city is not farming there, and does not end a rest pause).
			entry = { rec = Target(saved, place), srcKey = s.srcKey, items = {} }
			Ring(seen, seenOrder, s.key, entry)
			local rec, id = entry.rec, tonumber(s.srcKey:sub(2))
			entry.silent = Held(rec) or nil
			if not entry.silent then
				if rec.items[id] then rec.items[id] = rec.items[id] > 1 and rec.items[id] - 1 or nil end
				local own = Totals(rec.src, s.srcKey)
				own.t = own.t + 1
				if Live(entry) then local t = Totals(totals, s.srcKey) t.t = t.t + 1 end
			end
		elseif not entry then
			entry = NewEntry(saved, s.key, s.srcKey, s.kind, place, point, s.locked)
		end
		-- (offered only: the receipt line counts it - Receipt below; entry.items holds what was received)
		entry.offer = entry.offer or {}
		for id, count in pairs(s.items) do
			if count > (entry.offer[id] or 0) then entry.offer[id] = count end
		end
		Wait(entry)
		if s.coin and not entry.coin and not entry.queued then
			entry.queued = true
			coinQueue[#coinQueue + 1] = { entry = entry }
		end
	end
	local first = order[1]
	R.last = { kind = first.kind, source = first.srcKey, place = place, items = first.items, coinSlot = first.coin, at = Now(), sources = #order,
		locked = first.locked, cast = lastCast and lastCast.kind or nil, castAge = lastCast and (nowT - lastCast.at) or nil }
	if R.Running() then R.CheckPause() end
	Changed()
end

-- A share of another's loot: in the session or the place's day, under no source.
local function AddShare(copper)
	local rec = Target(Saved(), (Place()))
	if Held(rec) then return end
	rec.coin = (rec.coin or 0) + copper
	Changed()
end

-- The game says money was looted (the player's own, or a share). Only that it came is used, so a secret line works too;
-- the amount is the GetMoney rise, so nothing counts twice.
local function OnMoneyLine()
	local nowT = GetTime()
	shareUntil = nowT + R.COIN_GRACE
	local held = spare
	spare = nil
	if held and nowT <= held.untilAt then AddShare(held.coin) end
end

-- The coin of the oldest window still waiting (open, or closed less than COIN_GRACE ago): the GetMoney rise.
local function OnMoney()
	local money = Plain(Call(GetMoney), "number")
	if not money then return end
	local delta = lastMoney and (money - lastMoney) or 0
	lastMoney = money
	if delta <= 0 then return end
	local nowT = GetTime()
	while coinQueue[1] and coinQueue[1].untilAt and nowT > coinQueue[1].untilAt do table.remove(coinQueue, 1) end
	local p = table.remove(coinQueue, 1)
	if not p then
		if shareUntil and nowT <= shareUntil then
			AddShare(delta)
		else
			local held = spare and nowT <= spare.untilAt and spare.coin or 0
			spare = { coin = held + delta, untilAt = nowT + R.COIN_GRACE }
		end
		return
	end
	p.entry.coin, p.entry.queued = true, nil
	AddCoin(p.entry, delta)
	if R.last then R.last.coin = delta end
	Changed()
end

local function OnClosed()
	windowSerial = windowSerial + 1
	local nowT = GetTime()
	local untilAt = nowT + R.COIN_GRACE
	for _, p in ipairs(coinQueue) do if not p.untilAt then p.untilAt = untilAt end end
	for _, e in ipairs(waiting) do if not e.untilAt then e.untilAt = nowT + R.RECEIPT_GRACE end end
	C_Timer.After(R.RECEIPT_GRACE + 0.2, Guard(function() Expire() end))
end

--------------------------------------------------------------------------------
-- Events: loot and casts while the feature is on; the pause states and the logout only while a session runs
--------------------------------------------------------------------------------

local LOOT_EVENTS = { "LOOT_READY", "LOOT_CLOSED", "PLAYER_MONEY", "CHAT_MSG_MONEY", "CHAT_MSG_LOOT" }
local SESSION_EVENTS = { "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_UPDATE_RESTING", "PLAYER_LOGOUT" }

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", Guard(function(_, event, a1, _, a3)
	if event == "LOOT_READY" then
		Expire()
		ReadLoot()
	elseif event == "LOOT_CLOSED" then
		OnClosed()
	elseif event == "PLAYER_MONEY" then
		OnMoney()
	elseif event == "CHAT_MSG_MONEY" then
		OnMoneyLine()
	elseif event == "CHAT_MSG_LOOT" then
		OnLootLine(a1)
	elseif event == "UNIT_HEALTH" then
		local unit = Plain(a1, "string")
		if unit then OnDeath(unit) end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if Plain(a1, "string") ~= "player" then return end
		local spellID = Plain(a3, "number")
		local kind = spellID and GatherKind(spellID)
		if kind == "f" then
			fishCast = GetTime()
		elseif kind then
			castSerial = castSerial + 1
			lastCast = { kind = kind, at = GetTime(), serial = castSerial }
		end
	elseif event == "PLAYER_LOGOUT" then
		local rec = R.Running()
		if rec then rec.leftAt = Now() end
	elseif event == "PLAYER_FLAGS_CHANGED" then
		if Plain(a1, "string") == "player" then R.CheckPause() end
	else
		R.CheckPause()
	end
end))

local function Valid(event) return not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) end

SetSessionEvents = function(on)
	if on and enabled then
		for _, event in ipairs(SESSION_EVENTS) do if Valid(event) then frame:RegisterEvent(event) end end
		frame:RegisterUnitEvent("PLAYER_FLAGS_CHANGED", "player")
	else
		for _, event in ipairs(SESSION_EVENTS) do frame:UnregisterEvent(event) end
		frame:UnregisterEvent("PLAYER_FLAGS_CHANGED")
	end
end

-- A session left running at the last logout (or a crash): it goes on, the time away paused (after a crash: from its
-- last loot), unless that time was longer than STALE or another character logs in - then it ends where it was left.
local function Resume(now)
	local rec = R.Running()
	if not rec then return end
	local left = rec.leftAt or rec.pausedAt or rec.lastAt or rec.start
	local me = ns.CharacterKey and ns.Call(ns.CharacterKey) or nil
	if now - left > R.STALE or (rec.char and me and rec.char ~= me) then
		R.Stop(left)
		return
	end
	if not rec.pausedAt then
		FoldRest(rec, left)
		rec.paused = (rec.paused or 0) + math.max(0, now - left)
		if rec.restSince then rec.restSince = now end
	end
	rec.leftAt = nil
	SetSessionEvents(true)
	R.CheckPause(now)
end

local function ForgetLoot()
	lastCast, fishCast = nil, nil
	shareUntil, spare = nil, nil
	wipe(coinQueue)
	wipe(waiting)
	wipe(seen)
	wipe(seenOrder)
	wipe(claims)
	wipe(claimOrder)
end

-- The feature on or off (Farming.lua's Refresh). Off: every event goes first, then a running session stops.
function R.SetEnabled(on)
	on = on and true or false
	if on == enabled then return end
	if on then
		enabled = true
		for _, event in ipairs(LOOT_EVENTS) do if Valid(event) then frame:RegisterEvent(event) end end
		frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		frame:RegisterUnitEvent("UNIT_HEALTH", "target")
		JoinBus()
		receiptsOn = Valid("CHAT_MSG_LOOT") and true or false
		lastMoney = Plain(Call(GetMoney), "number")
		Resume(Now())
	else
		enabled = false
		frame:UnregisterAllEvents()
		if busAdded and ns.PlateBus then ns.PlateBus.Update() end
		ForgetLoot()
		local ok, err = pcall(R.Stop)
		if not ok then ns.HandleError(err) end
	end
end

function R.Enabled() return enabled end

-- docs/harness/farming.lua: the in-memory state as after a /reload (the saved file stays).
function R.ForgetSession()
	enabled = false
	frame:UnregisterAllEvents()
	ForgetLoot()
	lastMoney, R.last, gatherByName, checkedFile = nil, nil, nil, nil
	Invalidate()
	Changed()
end
R.frame = frame

-- /spookie probe farm: what the recorder holds and the last loot window it read (the facts the coin and kind rules
-- rest on: one source per window, the coin that came with it).
local function KindName(kind) return (ns.FarmData and ns.FarmData.KIND[kind]) or tostring(kind) end
ns.Slash.Probe("farm", Guard(function()
	local saved = Saved()
	local running = R.Running()
	ns.Print(("farm: recording %s; %d session(s), %d day block(s), %d archived; running: %s"):format(enabled and "on" or "off",
		#saved.sessions, #saved.days, saved.archive.records or 0,
		running and ("%d min, paused %s"):format(math.floor(R.ActiveSeconds(running) / 60), tostring(R.PausedWhy(running) or "no")) or "none"))
	local last = R.last
	if not last then ns.Print("farm: no loot window read this session") return end
	local parts = {}
	for id, n in pairs(last.items or {}) do parts[#parts + 1] = id .. "x" .. n end
	ns.Print(("farm: last window %s from %s at %s (%d source%s%s), items %s, coin slot %s, coin %s; last gathering cast %s"):format(KindName(last.kind),
		tostring(last.source), tostring(last.place), last.sources or 1, (last.sources or 1) == 1 and "" or "s", last.locked and ", a locked slot" or "",
		#parts > 0 and table.concat(parts, " ") or "none", last.coinSlot and "yes" or "no", last.coin and (last.coin .. " copper") or "none seen",
		last.cast and ("%s %.1f s before"):format(KindName(last.cast), last.castAge or 0) or "none"))
end), "Farming's recorder: sessions, day blocks and the last loot window read")
