-- Guide > Dungeon runs, the data half (wave 5, docs/mockups/wave5.html + wave5/spec.html "Data plan" rows 1-3):
--   * Kills: ENCOUNTER_START / ENCOUNTER_END per boss and per character - how often, the last 10 kills with their date,
--     fight length and group, the best time (a kill that beats it is a "New record"), wipes.
--   * This run: the bosses killed since you went in, per instance map + difficulty. Kept across a death, a /reload and a
--     short walk out (15 minutes of grace since you were last inside); a run older than 4 hours starts over. A reset
--     instance starts a new run: a boss of this run killed again, or "<instance> has been reset." in the chat. (Not by
--     instance ID: GetInstanceInfo's instanceID is the instance map ID, the same for every copy of the dungeon.)
--   * Loot history (Runs.Loot): your last 20 dungeon drops - the boss (a drop within 15 minutes of its kill), the group
--     at the kill and everyone's rolls (C_LootHistory, which can answer up to 120 s after the kill); your own loot from
--     a boss without a roll (solo, free for all) comes from the loot chat line.
-- Nothing here draws: Dungeon loot's Kills, banner and Recent runs (DungeonLoot.lua / DungeonsFinder.lua), the world
-- map journal (DungeonMapOverlay.lua) and the tracker (DungeonTracker.lua) read it through the API at the bottom.
--
-- Secret values (rulebook section 6): every event argument goes through issecretvalue before it is compared; a secret
-- encounter, name or loot line records nothing (rares inside instances are secret, so they are never counted). Group
-- names are read out of combat (GROUP_ROSTER_UPDATE, PLAYER_REGEN_ENABLED) and the last snapshot goes with a kill.
-- Storage: the module's settings (DungeonRunsOptions.lua), per character (ns.PerCharacter, "Name-Realm"), compact:
-- a group is one string "Name:CLASS:ROLE;..." and rolls are one string per drop. Every field is a record (ns.RECORDS),
-- so a Reset of the page never clears them.

local _, ns = ...

local Runs = {}
ns.DungeonRuns = Runs
local Loot = {}
Runs.Loot = Loot

local Guard = ns.Guard("dungeon runs")

local GRACE = 15 * 60       -- a run survives this long outside (death, a walk out, a /reload, a disconnect)
local CAP = 4 * 60 * 60     -- a run older than this starts over at the next kill or entry
local LAST_KILLS = 10       -- per boss
local RECENT_KILLS = 30     -- the Recent runs list, every boss
local LOOT_MAX = 20         -- drops the Recent runs list shows
-- Drops kept, for the kills' own rows. Report 20261210-002402 ("..."): until 0.99.463
-- only the last 20 drops of all bosses were kept - one run's worth - while each boss keeps its last 10 kills, so every
-- kill but the newest read "No drop seen".
local LOOT_KEPT = 400
local LOOT_WINDOW = 15 * 60 -- a drop names the boss killed this long before it at most
local SEEN_TICK = 60        -- while inside, the run's "last seen" is refreshed this often
Runs.GRACE, Runs.CAP, Runs.LOOT_MAX, Runs.LAST_KILLS = GRACE, CAP, LOOT_MAX, LAST_KILLS

-- Records (never cleared by a Reset, never part of the setup's defaults): kills per boss, the recent kill list, the
-- drops, the runs per instance, and where the tracker was dragged (shareMode, what Share all learned, retired in 0.94.2:
-- DungeonRunsOptions.lua shareModeRetired).
for _, key in ipairs({ "runKills", "runRecent", "runLoot", "runLootFrom", "runCurrent", "trackerPoint", "trackerCollapsed" }) do
	ns.RECORDS[key] = true
end

local db
local listeners = {}
local pending -- the encounter under way: { id, npc, key, at = GetTime() }
local snapshot = "" -- the group as last read out of combat
local here -- the dungeon the player is in: { key, map, difficulty, name } or nil
local seenTicker

-- Clocks (the harness replaces them): calendar seconds for dates, GetTime for fight lengths.
function Runs.clock() return (GetServerTime and GetServerTime()) or time() end
function Runs.fightClock() return GetTime() end
local function Now() return Runs.clock() end

local IsPlain = ns.IsPlain

--------------------------------------------------------------------------------
-- Boss data (Data/Loot.lua) and encounter IDs (Data/DungeonEncounters.lua)
--------------------------------------------------------------------------------

local bossIndex -- npc id -> { key, boss, rare }
local function BossIndex()
	if bossIndex then return bossIndex end
	bossIndex = {}
	-- (the raids' bosses too: Data/RaidBosses.lua, Data/Loot.lua's shape without loot - 2026-11-19, the raids' map)
	local all = {}
	for key, dungeon in pairs(ns.Data and ns.Data.Loot or {}) do all[key] = dungeon end
	for key, raid in pairs(ns.Data and ns.Data.RaidBosses or {}) do if not all[key] then all[key] = raid end end
	-- (Forever's own raids and the world bosses: Data/RaidLoot.lua)
	for key, raid in pairs(ns.Data and ns.Data.RaidLoot or {}) do if not all[key] then all[key] = raid end end
	for key, dungeon in pairs(all) do
		for _, boss in ipairs(dungeon.bosses or {}) do
			if type(boss.id) == "number" then bossIndex[boss.id] = { key = key, boss = boss } end
			for _, member in ipairs(boss.members or {}) do
				if type(member) == "number" and not bossIndex[member] then bossIndex[member] = { key = key, boss = boss } end
			end
		end
		for _, rare in ipairs(dungeon.rares or {}) do
			if type(rare.id) == "number" then bossIndex[rare.id] = { key = key, boss = rare, rare = true } end
		end
	end
	return bossIndex
end

-- The boss entry of an npc id: Data/Loot.lua's table (id, name, level, elite, display, wing, items), its dungeon key,
-- and whether it is a rare.
function Runs.Boss(npc)
	local entry = BossIndex()[npc]
	if not entry then return nil end
	return entry.boss, entry.key, entry.rare
end

-- The bosses (not the rares) of a dungeon or a raid (Data/RaidBosses.lua), optionally of one wing, in kill order.
function Runs.Bosses(key, wing)
	local out = {}
	local D = ns.Data or {}
	local dungeon = key and (D.Loot and D.Loot[key] or D.RaidBosses and D.RaidBosses[key] or D.RaidLoot and D.RaidLoot[key])
	for _, boss in ipairs(dungeon and dungeon.bosses or {}) do
		if not wing or boss.wing == nil or boss.wing == wing then out[#out + 1] = boss end
	end
	return out
end

-- The kill order number of a boss: its place among the bosses of its wing (or of the dungeon when it has no wing),
-- counting a group boss's members as the boss; nil for a rare or an npc we do not know. One numbering for the panel's
-- Map view and the world map companion (DungeonsFinderMap.lua, DungeonMapOverlay.lua).
function Runs.OrderOf(key, npc)
	local boss, _, rare = Runs.Boss(npc)
	if not boss or rare then return nil end
	for index, other in ipairs(Runs.Bosses(key, boss.wing)) do
		if other.id == npc then return index end
		for _, member in ipairs(other.members or {}) do if member == npc then return index end end
	end
end

-- Encounter ID (or name, inside the dungeon key given) -> boss npc id and dungeon key.
local function EncounterBoss(encounterID, name, key)
	local data = ns.Data and ns.Data.DungeonEncounters
	local hit = data and data.ids and type(encounterID) == "number" and data.ids[encounterID]
	if hit then return hit[2], hit[1] end
	if type(encounterID) == "number" then
		for raidKey, raid in pairs(ns.Data and ns.Data.RaidLoot or {}) do
			for _, boss in ipairs(raid.bosses or {}) do if boss.encounterID == encounterID and boss.id then return boss.id, raidKey end end
		end
	end
	-- Not in the table (a build newer than the data): the boss of that name in the dungeon we are in. The client names
	-- the encounter, which is the boss's encounter field when the boss is shown by its npc's name (Arcanic Enigma's
	-- encounter is "Mana Elemental", The Baron's "The Butcher" - Data/Loot.lua).
	if type(name) == "string" and key then
		local lower = name:lower()
		for _, boss in ipairs(Runs.Bosses(key)) do
			local encounter = type(boss.encounter) == "string" and boss.encounter or boss.name
			if type(encounter) == "string" and encounter:lower() == lower then return boss.id, key end
		end
	end
	return nil
end
Runs.EncounterBoss = EncounterBoss

--------------------------------------------------------------------------------
-- Where the player is
--------------------------------------------------------------------------------

-- The dungeon the player stands in: { key, map, difficulty, name } or nil (outside, a raid we do not know, secret).
local function ReadHere()
	if not GetInstanceInfo then return nil end
	local ok, name, kind, difficulty, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if not ok or not IsPlain(kind) or (kind ~= "party" and kind ~= "raid") then return nil end
	if not IsPlain(instanceID) or type(instanceID) ~= "number" then instanceID = nil end
	if not IsPlain(difficulty) or type(difficulty) ~= "number" then difficulty = 0 end
	if not IsPlain(name) or type(name) ~= "string" then name = nil end
	local data = ns.Data and ns.Data.DungeonEncounters
	local key = instanceID and data and data.maps and data.maps[instanceID]
	if not key and name and ns.DungeonGuide and ns.DungeonGuide.All then
		for _, dungeon in ipairs(ns.DungeonGuide.All()) do
			if dungeon.name == name or (instanceID and dungeon.map == instanceID) then key = dungeon.key break end
		end
	end
	-- A classic raid with its bosses (Data/RaidBosses.lua) by its instance map (Data/Dungeons.lua ns.Data.Raids).
	if not key and instanceID and ns.Data and ns.Data.RaidBosses then
		for _, raid in ipairs(ns.Data.Raids or {}) do
			if raid.map == instanceID and ns.Data.RaidBosses[raid.key] then key = raid.key break end
		end
	end
	-- Forever's own raids (Hyjal Summit, The Barrow Deeps)
	if not key and instanceID then
		for raidKey, raid in pairs(ns.Data and ns.Data.RaidLoot or {}) do if raid.map == instanceID then key = raidKey break end end
	end
	if not key then return nil end
	return { key = key, map = instanceID or 0, difficulty = difficulty, name = name }
end
Runs.ReadHere = ReadHere

-- The dungeon the player is in (as last read): key, its client name, instance map, difficulty; nil outside.
function Runs.Here()
	if not here then return nil end
	return here.key, here.name, here.map, here.difficulty
end

--------------------------------------------------------------------------------
-- Storage
--------------------------------------------------------------------------------

local function Store(field)
	if not db then return {} end
	return ns.PerCharacter(db, field)
end

local function List(field)
	if not db then return {} end
	local key = ns.CharacterKey()
	db[field] = db[field] or {}
	if type(db[field][key]) ~= "table" then db[field][key] = {} end
	return db[field][key]
end

local function On(option)
	return db and db[option] and true or false
end
Runs.On = On

-- 0.89.3: no module switch; one of the page's parts on (the tracker, the world map, the kill log, This run, Share all,
-- Who is on it). The loot rows' options are Dungeon loot's.
local function AnyOn(settings)
	return (settings.tracker ~= nil and settings.tracker ~= "off") or settings.mapOverlay or settings.mapJournal
		or settings.killLog or settings.thisRun or settings.shareAll or settings.partyCount or false
end
Runs.AnyOn = AnyOn

-- Share all and Who is on it show only on the Dungeon quests tab (DungeonsFinder.lua's cards and readiness strip):
-- with that tab off they listen to nothing (plan 2026-10-12 Task 27). Dungeons.lua's refresh calls Runs.Listen and
-- ns.DungeonShare.Listen when the tab changes.
local function ShareOn(settings)
	if not (settings and (settings.shareAll or settings.partyCount)) then return false end
	local dungeons = ns.GetDB and ns.GetDB("dungeons")
	return dungeons ~= nil and dungeons.groupFinderButton ~= false
end
Runs.ShareOn = ShareOn

-- Where the player is: read while a part that shows it is on.
local function HereOn(settings)
	return ((settings.tracker ~= nil and settings.tracker ~= "off") or settings.mapOverlay or settings.mapJournal
		or settings.killLog or settings.thisRun or ShareOn(settings)) and true or false
end

function Runs.Settings() return db end

-- Option(key): the page's On switch and that row both on (the panel's loot rows ask this: lootChance, lootOwned,
-- lootLooks, lootClosed, shareAll, partyCount, killLog, thisRun, mapOverlay, mapJournal).
function Runs.Option(key) return On(key) end

local function Fire(what)
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn, what)
		if not ok then geterrorhandler()(err) end
	end
end
Runs.Fire = Fire

-- fn(what) runs after every change: "run" (a run started, a boss killed this run), "kill", "loot".
function Runs.OnChange(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

--------------------------------------------------------------------------------
-- Groups: one string per kill
--------------------------------------------------------------------------------

local function PlainString(value)
	if not IsPlain(value) or type(value) ~= "string" or value == "" then return nil end
	return value
end

-- The other members of the group as "Name:CLASS:ROLE;..." (out of combat only; nothing secret is kept).
local function ReadGroup()
	local parts = {}
	local units = {}
	if IsInRaid and IsInRaid() then
		for i = 1, 40 do units[#units + 1] = "raid" .. i end
	else
		for i = 1, 4 do units[#units + 1] = "party" .. i end
	end
	for _, unit in ipairs(units) do
		local okExists, exists = pcall(UnitExists, unit)
		if okExists and IsPlain(exists) and exists and not (UnitIsUnit and IsPlain(UnitIsUnit(unit, "player")) and UnitIsUnit(unit, "player")) then
			local name = PlainString((UnitName(unit)))
			if name and not name:find("[:;]") then
				local _, class = UnitClass(unit)
				local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
				parts[#parts + 1] = name .. ":" .. (PlainString(class) or "") .. ":" .. ((PlainString(role) and role ~= "NONE") and role or "")
			end
		end
	end
	return table.concat(parts, ";")
end

-- A read that comes back empty while still in a group (names secret inside the instance, members not loaded yet)
-- keeps the last good one.
local function TakeSnapshot()
	if InCombatLockdown() then return end
	local group = ReadGroup()
	if group ~= "" or not (IsInGroup and IsInGroup()) then snapshot = group end
end

-- "Name:CLASS:ROLE;..." -> { { name, class, role }, ... }
local function DecodeGroup(text)
	local out = {}
	if type(text) ~= "string" then return out end
	for part in text:gmatch("[^;]+") do
		local name, class, role = part:match("^([^:]*):([^:]*):?([^:]*)$")
		if name and name ~= "" then out[#out + 1] = { name = name, class = class ~= "" and class or nil, role = role ~= "" and role or nil } end
	end
	return out
end

--------------------------------------------------------------------------------
-- This run
--------------------------------------------------------------------------------

local function RunId(place) return tostring(place.map or 0) .. ":" .. tostring(place.difficulty or 0) end

local function Fresh(run, now)
	return type(run) == "table" and type(run.started) == "number" and now - run.started < CAP
		and now - (run.seen or run.started) <= GRACE
end
Runs.Fresh = Fresh

-- The run of this place, a new one when the last is stale (too old, or left too long ago) or when anew is set (the
-- instance was reset: a boss of this run died a second time). Runs of other places that went stale are dropped.
-- resume: a login or /reload inside the instance. The game only lets you back into a copy that still exists, so the
-- run goes on whatever the grace says - after a client crash the SavedVariables keep the "last seen" of the last save
-- (BFD 0/7 after a crash, report 2026-10-10).
local function EnsureRun(place, now, anew, resume)
	local runs = Store("runCurrent")
	local id = RunId(place)
	local run = runs[id]
	local started = false
	local resumable = resume and type(run) == "table" and type(run.started) == "number" and now - run.started < CAP
	if anew or not (Fresh(run, now) or resumable) then
		run = { key = place.key, map = place.map, difficulty = place.difficulty, name = place.name, started = now, seen = now, killed = {}, order = {} }
		runs[id] = run
		started = true
	end
	run.seen = now
	for other, old in pairs(runs) do
		if other ~= id and not Fresh(old, now) then runs[other] = nil end
	end
	if started then Fire("run") end
	return run
end

-- The run of the dungeon the player is in, or nil (outside, This run off, no run yet):
-- { instance = key, key, map, difficulty, started = seconds, seen, killed = { [npc] = seconds }, order = { npc, ... } }.
-- The table is the stored one: read it, do not change it.
function Runs.Run()
	if not (here and On("thisRun")) then return nil end
	local run = Store("runCurrent")[RunId(here)]
	if not Fresh(run, Now()) then return nil end
	run.instance = run.key
	return run
end

-- The freshest run of a dungeon key (also from just outside, within the grace), or nil.
function Runs.RunFor(key)
	if not On("thisRun") then return nil end
	local best
	local now = Now()
	for _, run in pairs(Store("runCurrent")) do
		if run.key == key and Fresh(run, now) and (not best or run.seen > best.seen) then best = run end
	end
	if best then best.instance = best.key end
	return best
end

-- Killed this run (the run of that boss's dungeon).
function Runs.KilledThisRun(npc)
	local _, key = Runs.Boss(npc)
	local run = key and Runs.RunFor(key)
	return run and run.killed[npc] or nil
end

-- A run's progress for the banner: killed, total bosses (of the wing when given), minutes since it started, cleared.
function Runs.Progress(key, wing)
	local run = Runs.RunFor(key)
	if not run then return nil end
	local killed, total = 0, 0
	for _, boss in ipairs(Runs.Bosses(key, wing)) do
		if boss.id then total = total + 1 end -- (one whose npc nobody has seen - Umbrinoth - cannot be counted)
		if boss.id and run.killed[boss.id] then killed = killed + 1 end
	end
	local minutes = math.max(0, math.floor((Now() - run.started) / 60))
	return killed, total, minutes, total > 0 and killed >= total
end

-- "1 of 2 · 18 min" / "Cleared · 31 min" (nil without a run).
function Runs.ProgressText(key, wing)
	local killed, total, minutes, cleared = Runs.Progress(key, wing)
	if not killed then return nil end
	if cleared then return ("Cleared \194\183 %d min"):format(minutes) end
	return ("%d of %d \194\183 %d min"):format(killed, total, minutes)
end

--------------------------------------------------------------------------------
-- Kills
--------------------------------------------------------------------------------

local function BossKills(npc, create)
	local kills = Store("runKills")
	local k = kills[npc]
	if not k and create then
		k = { n = 0, wipes = 0, last = {} }
		kills[npc] = k
	end
	return k
end

local function RecordKill(npc, key, fight, now)
	local recordWas
	if On("killLog") then
		local k = BossKills(npc, true)
		k.n = (k.n or 0) + 1
		k.first = k.first or now
		local entry = { t = now, f = fight, g = snapshot ~= "" and snapshot or nil }
		if fight then
			recordWas = k.best
			if not k.best or fight < k.best then
				if k.best then entry.nr = true end -- beat an earlier best: "New record"
				k.best, k.bestAt = fight, now
			end
		end
		k.last = k.last or {}
		table.insert(k.last, 1, entry)
		for i = #k.last, LAST_KILLS + 1, -1 do k.last[i] = nil end
		local recent = List("runRecent")
		local boss = Runs.Boss(npc)
		table.insert(recent, 1, { t = now, npc = npc, key = key, wing = boss and boss.wing or nil, f = fight, nr = entry.nr })
		for i = #recent, RECENT_KILLS + 1, -1 do recent[i] = nil end
	end
	if On("thisRun") and here and here.key == key then
		local run = EnsureRun(here, now)
		-- A boss of this run killed again: the instance was reset (a boss dies once per instance), so a new run.
		if run.killed[npc] then run = EnsureRun(here, now, true) end
		run.order[#run.order + 1] = npc
		run.killed[npc] = now
		Fire("run")
	end
	Fire("kill")
	return recordWas
end

-- One boss's kills (npc id; an encounter ID is read as the boss it names when no boss has that npc id), or nil:
-- { count, wipes, best = seconds, bestAt, first, last = { { at, fight, record, newRecord, group = { {name, class,
-- role} }, drops = Loot.ForKill(...) }, ... } newest first }. record: this kill holds the best time.
function Runs.Kills(npcOrEncounter)
	local npc = npcOrEncounter
	if type(npc) == "number" and not BossIndex()[npc] then npc = EncounterBoss(npc) or npc end
	local k = BossKills(npc, false)
	if not k then return nil end
	local out = { count = k.n or 0, wipes = k.wipes or 0, best = k.best, bestAt = k.bestAt, first = k.first, last = {} }
	for index, entry in ipairs(k.last or {}) do
		out.last[index] = { at = entry.t, fight = entry.f, newRecord = entry.nr or false,
			record = entry.f ~= nil and entry.f == k.best and entry.t == k.bestAt,
			group = DecodeGroup(entry.g), drops = Loot.ForKill(npc, entry.t) }
		-- (a kill from before the drops were kept: its row says so instead of No drop seen)
		if #out.last[index].drops == 0 and entry.t < Loot.KeptFrom() then out.last[index].dropsLost = true end
	end
	return out
end

-- The Recent runs page and the tree row: { kills = { { npc, name, key, wing, at, fight, record, newRecord } },
-- drops = Loot.Recent(), killCount, dropCount, since = the oldest date shown, last = the newest }.
function Runs.Recent()
	local out = { kills = {}, drops = Loot.Recent() }
	local since, last
	for _, entry in ipairs(List("runRecent")) do
		local boss = Runs.Boss(entry.npc)
		local k = BossKills(entry.npc, false)
		out.kills[#out.kills + 1] = { npc = entry.npc, name = boss and boss.name or ("npc " .. tostring(entry.npc)), key = entry.key,
			wing = entry.wing, at = entry.t, fight = entry.f, newRecord = entry.nr or false,
			record = k ~= nil and entry.f ~= nil and entry.f == k.best and entry.t == k.bestAt }
		since = math.min(since or entry.t, entry.t)
		last = math.max(last or entry.t, entry.t)
	end
	for _, drop in ipairs(out.drops) do
		since = math.min(since or drop.at, drop.at)
		last = math.max(last or drop.at, drop.at)
	end
	out.killCount, out.dropCount, out.since, out.last = #out.kills, #out.drops, since, last
	return out
end

-- m:ss for a fight length.
function Runs.FightText(seconds)
	if type(seconds) ~= "number" then return "-" end
	seconds = math.floor(seconds + 0.5)
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

--------------------------------------------------------------------------------
-- Encounters
--------------------------------------------------------------------------------

local function EncounterStart(encounterID, name)
	if not IsPlain(encounterID) or type(encounterID) ~= "number" then pending = nil return end
	if not IsPlain(name) then name = nil end
	local npc, key = EncounterBoss(encounterID, name, here and here.key)
	pending = { id = encounterID, npc = npc, key = key, at = Runs.fightClock() }
	TakeSnapshot() -- the pull can come before combat starts
end

local function EncounterEnd(encounterID, name, _, _, success)
	local started = pending
	pending = nil
	if not IsPlain(encounterID) or type(encounterID) ~= "number" or not IsPlain(success) then return end
	if not IsPlain(name) then name = nil end
	local npc, key = EncounterBoss(encounterID, name, here and here.key)
	if not npc then return end
	if success == 1 or success == true then
		local fight
		if started and started.id == encounterID and type(started.at) == "number" then
			fight = Runs.fightClock() - started.at
			if fight < 0 or fight > CAP then fight = nil end
		end
		RecordKill(npc, key, fight, Now())
	elseif On("killLog") then
		local k = BossKills(npc, true)
		k.wipes = (k.wipes or 0) + 1
		Fire("kill")
	end
end

--------------------------------------------------------------------------------
-- Loot history
--------------------------------------------------------------------------------

local ROLL_STATE = { [0] = "need", [1] = "need", [2] = "transmog", [3] = "greed", [4] = "none", [5] = "pass" }

local function ItemID(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

-- The kill a drop belongs to: the latest kill (this character, any boss or the encounter's boss) no longer than
-- LOOT_WINDOW ago. Returns its npc, kill time, dungeon key, wing and group string.
local function KillFor(npc, now)
	for _, entry in ipairs(List("runRecent")) do
		if now - entry.t > LOOT_WINDOW then break end
		if not npc or entry.npc == npc then
			local k = BossKills(entry.npc, false)
			local group
			for _, kill in ipairs(k and k.last or {}) do if kill.t == entry.t then group = kill.g break end end
			return entry.npc, entry.t, entry.key, entry.wing, group
		end
	end
	return nil
end

local function PlainField(tbl, field)
	if type(tbl) ~= "table" then return nil end
	local ok, value = pcall(function() return tbl[field] end)
	if not ok or not IsPlain(value) then return nil end
	return value
end

-- "Name:CLASS:1" (1 = you) for a roll info.
local function WhoText(info)
	local name = PlainString(PlainField(info, "playerName"))
	if not name or name:find("[:;]") then return nil end
	return name .. ":" .. (PlainString(PlainField(info, "playerClass")) or "") .. ":" .. (PlainField(info, "isSelf") and "1" or "")
end

-- "loot" for the listeners, once per frame however many drops came in it (a loot history answer is a batch).
local lootPending = false
local function FireLoot()
	if lootPending then return end
	lootPending = true
	C_Timer.After(0, Guard(function()
		lootPending = false
		Fire("loot")
	end))
end

-- Adds or updates one drop: key = its identity (encounter, loot list, kill time); fields as stored.
local function Upsert(entry)
	local drops = List("runLoot")
	for _, old in ipairs(drops) do
		if old.k == entry.k then
			-- A later answer (rolls in, a winner): updated in place, keeping when it was first seen.
			for field, value in pairs(entry) do if field ~= "t" then old[field] = value end end
			return old
		end
	end
	table.insert(drops, 1, entry)
	if #drops > LOOT_KEPT then
		for i = #drops, LOOT_KEPT + 1, -1 do drops[i] = nil end
		-- The oldest kill still here may have lost drops: kept from the one after it.
		local oldest = drops[#drops]
		if db and oldest then
			db.runLootFrom = db.runLootFrom or {}
			db.runLootFrom[ns.CharacterKey()] = (oldest.kt or oldest.t or 0) + 1
		end
	end
	return entry
end

-- The moment this character's drops are kept from: a kill before it has no drops to show, seen or not. Set the first
-- time it is asked (the oldest drop still here: before 0.99.463 only 20 were kept), moved on when the store is full.
function Loot.KeptFrom()
	if not db then return 0 end
	local key = ns.CharacterKey()
	db.runLootFrom = db.runLootFrom or {}
	if type(db.runLootFrom[key]) ~= "number" then
		local drops = List("runLoot")
		local oldest = drops[#drops]
		db.runLootFrom[key] = oldest and (oldest.kt or oldest.t) or Now()
	end
	return db.runLootFrom[key]
end

-- One loot history drop (C_LootHistory.GetSortedInfoForDrop's answer) of encounterID, kept with its boss's kill.
local function TakeDrop(encounterID, info)
	if type(info) ~= "table" then return end
	local link = PlainString(PlainField(info, "itemHyperlink"))
	local listKey = PlainField(info, "lootListKey")
	if not link or type(listKey) ~= "number" then return end
	local now = Now()
	local npc = EncounterBoss(encounterID, nil, here and here.key)
	local killNpc, killAt, key, wing, group = KillFor(npc, now)
	if not killNpc then return end -- no kill of ours within the window: not a drop of our run
	local rolls = {}
	local okRolls, list = pcall(function() return info.rollInfos end)
	if okRolls and type(list) == "table" and IsPlain(list) then
		for _, roll in ipairs(list) do
			local who = WhoText(roll)
			if who then
				local state = PlainField(roll, "state")
				local value = PlainField(roll, "roll")
				rolls[#rolls + 1] = who .. ":" .. (ROLL_STATE[state] or "none") .. ":" .. (type(value) == "number" and tostring(value) or "")
			end
		end
	end
	local winner = WhoText(PlainField(info, "winner"))
	local itemID = ItemID(link)
	-- The loot chat line may have come first (LootLine): the roll's entry takes its place, one drop is one row.
	local drops = List("runLoot")
	for i = #drops, 1, -1 do
		if drops[i].k == "chat:" .. tostring(itemID) .. ":" .. killAt then table.remove(drops, i) end
	end
	Upsert({ k = encounterID .. ":" .. listKey .. ":" .. killAt, t = now, item = link, id = itemID, npc = killNpc, kt = killAt,
		key = key, wing = wing, w = winner, r = #rolls > 0 and table.concat(rolls, ";") or nil, g = group,
		ap = PlainField(info, "allPassed") and true or nil })
	FireLoot()
end

local function ReadDrop(encounterID, listKey)
	if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
	if not IsPlain(encounterID) or not IsPlain(listKey) or type(encounterID) ~= "number" or type(listKey) ~= "number" then return end
	local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, encounterID, listKey)
	if ok and IsPlain(info) then TakeDrop(encounterID, info) end
end

local function ReadEncounter(encounterID)
	if not (C_LootHistory and C_LootHistory.GetSortedDropsForEncounter) then return end
	if not IsPlain(encounterID) or type(encounterID) ~= "number" then return end
	local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, encounterID)
	if not ok or not IsPlain(drops) or type(drops) ~= "table" then return end
	for _, info in ipairs(drops) do TakeDrop(encounterID, info) end
end

-- Patterns of the loot chat lines (LOOT_ITEM_SELF "You receive loot: %s.", LOOT_ITEM "%s receives loot: %s." and
-- their _MULTIPLE forms), built from the client's own strings.
local lootPatterns
local function Pattern(format)
	if type(format) ~= "string" then return nil end
	-- Lua's magic characters escaped (not %, which only starts the client's own %s / %d), then %s and %d captured.
	local p = format:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
	p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end
local function LootPatterns()
	if lootPatterns then return lootPatterns end
	lootPatterns = {}
	for _, entry in ipairs({ { "LOOT_ITEM_SELF_MULTIPLE", true }, { "LOOT_ITEM_SELF", true }, { "LOOT_ITEM_MULTIPLE", false }, { "LOOT_ITEM", false } }) do
		local p = Pattern(_G[entry[1]])
		if p then lootPatterns[#lootPatterns + 1] = { p, entry[2] } end
	end
	return lootPatterns
end
Loot.Pattern = Pattern

-- Is this item in that boss's loot (Data/Loot.lua)?
local function BossDrops(npc, itemID)
	local boss = Runs.Boss(npc)
	for _, item in ipairs(boss and boss.items or {}) do if item.id == itemID then return true end end
	return false
end

-- A loot chat line inside a dungeon: an item of the boss killed last (within the window) that no roll recorded.
local function LootLine(message)
	if not IsPlain(message) or type(message) ~= "string" or not here then return end
	for _, entry in ipairs(LootPatterns()) do
		local a, b = message:match(entry[1])
		if a then
			local link, who
			if entry[2] then link = a else who, link = a, b end
			local itemID = ItemID(link)
			if not itemID then return end
			local now = Now()
			local npc, killAt, key, wing, group = KillFor(nil, now)
			if not npc or not BossDrops(npc, itemID) then return end
			for _, old in ipairs(List("runLoot")) do
				if old.id == itemID and old.kt == killAt then return end -- the roll has it already
			end
			local winner
			if who then
				if who:find("[:;]") then return end
				local class
				for _, member in ipairs(DecodeGroup(group)) do if member.name == who then class = member.class end end
				winner = who .. ":" .. (class or "") .. ":"
			else
				local _, class = UnitClass("player")
				winner = ns.PlayerFirstName and (ns.PlayerFirstName() or "You") .. ":" .. (PlainString(class) or "") .. ":1" or nil
			end
			Upsert({ k = "chat:" .. itemID .. ":" .. killAt, t = now, item = link, id = itemID, npc = npc, kt = killAt, key = key,
				wing = wing, w = winner, g = group })
			FireLoot()
			return
		end
	end
end
Loot.ChatLine = LootLine

-- "Name:CLASS:1" -> { name, class, self }
local function DecodeWho(text)
	if type(text) ~= "string" then return nil end
	local name, class, me = text:match("^([^:]*):([^:]*):?([^:]*)$")
	if not name or name == "" then return nil end
	return { name = name, class = class ~= "" and class or nil, self = me == "1" }
end

local function DecodeDrop(entry)
	local boss = Runs.Boss(entry.npc)
	local rolls = {}
	if type(entry.r) == "string" then
		for part in entry.r:gmatch("[^;]+") do
			local name, class, me, state, roll = part:match("^([^:]*):([^:]*):([^:]*):([^:]*):?([^:]*)$")
			if name and name ~= "" then
				rolls[#rolls + 1] = { name = name, class = class ~= "" and class or nil, self = me == "1", state = state, roll = tonumber(roll) }
			end
		end
	end
	return { item = entry.item, itemID = entry.id, npc = entry.npc, boss = boss and boss.name or nil, key = entry.key, wing = entry.wing,
		at = entry.t, killAt = entry.kt, winner = DecodeWho(entry.w), rolls = rolls, group = DecodeGroup(entry.g), allPassed = entry.ap or false }
end

-- Your last drops, newest first: { { item = link, itemID, npc, boss, key, wing, at, killAt, winner = { name, class,
-- self }, rolls = { { name, class, self, state = "need" / "greed" / "transmog" / "pass" / "none", roll } }, group,
-- allPassed } }.
function Loot.Recent()
	local out = {}
	if not On("killLog") then return out end
	for index, entry in ipairs(List("runLoot")) do
		if index > LOOT_MAX then break end
		out[#out + 1] = DecodeDrop(entry)
	end
	return out
end

-- The drops of one kill (npc, kill time).
function Loot.ForKill(npc, killAt)
	local out = {}
	for _, entry in ipairs(List("runLoot")) do
		if entry.npc == npc and entry.kt == killAt then out[#out + 1] = DecodeDrop(entry) end
	end
	return out
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local function TouchRun()
	if here and On("thisRun") then
		local run = Store("runCurrent")[RunId(here)]
		if run and Fresh(run, Now()) then run.seen = Now() end
	end
end

local function StopSeenTicker()
	if seenTicker then seenTicker:Cancel() end
	seenTicker = nil
end

-- "<instance> has been reset." (the client's INSTANCE_RESET_SUCCESS in CHAT_MSG_SYSTEM, secret-checked): the runs of
-- that instance end, so the next entry starts a new one even within the grace.
local resetPattern
local function ResetLine(message)
	if not IsPlain(message) or type(message) ~= "string" then return end
	if resetPattern == nil then resetPattern = Pattern(_G.INSTANCE_RESET_SUCCESS) or false end
	if not resetPattern then return end
	local name = message:match(resetPattern)
	if not name then return end
	local key
	if ns.DungeonGuide and ns.DungeonGuide.All then
		for _, dungeon in ipairs(ns.DungeonGuide.All()) do if dungeon.name == name then key = dungeon.key break end end
	end
	local runs = Store("runCurrent")
	local ended = false
	for id, run in pairs(runs) do
		if type(run) == "table" and (run.name == name or (key ~= nil and run.key == key)) then
			runs[id] = nil
			ended = true
		end
	end
	if ended then Fire("run") end
end

local Listen -- below: the events follow where the player is

local function UpdateHere(resume)
	local was = here
	if was then TouchRun() end -- leaving: the grace counts from now
	here = ReadHere()
	if here and On("thisRun") then
		EnsureRun(here, Now(), false, resume)
		if not seenTicker and C_Timer and C_Timer.NewTicker then seenTicker = C_Timer.NewTicker(SEEN_TICK, Guard(TouchRun)) end
	else
		StopSeenTicker()
	end
	Listen()
	if (was and was.key) ~= (here and here.key) then Fire("here") end
end
Runs.UpdateHere = UpdateHere

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "ENCOUNTER_START" then
		EncounterStart(...)
	elseif event == "ENCOUNTER_END" then
		EncounterEnd(...)
	elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
		local isLogin, isReload = ...
		UpdateHere(event == "PLAYER_ENTERING_WORLD" and (isLogin == true or isReload == true))
		TakeSnapshot()
	elseif event == "PLAYER_LEAVING_WORLD" then
		TouchRun()
	elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_REGEN_ENABLED" then
		-- The snapshot only goes with a kill in a dungeon: outside one it waits (entering takes one at once).
		if here then TakeSnapshot() end
	elseif event == "LOOT_HISTORY_UPDATE_DROP" then
		if here and On("killLog") then ReadDrop(...) end
	elseif event == "LOOT_HISTORY_UPDATE_ENCOUNTER" then
		if here and On("killLog") then ReadEncounter(...) end
	elseif event == "CHAT_MSG_LOOT" then
		if here and On("killLog") then LootLine(...) end
	elseif event == "CHAT_MSG_SYSTEM" then
		if On("thisRun") then ResetLine(...) end
	end
end))

-- Where the player is matters to every part of the page (the tracker, the world map companion, Share all), not only
-- to the kill log and This run: these two are listened to whenever a part that shows it is on (HereOn).
local HERE_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }
-- The kill log and This run: fights, loot and the group only inside an instance (audit I10; plan 2026-10-12 Task 27):
-- outside one the handler had nothing to do with them. The reset line comes outside, so it is heard while This run is on.
local INSIDE_EVENTS = { "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_LEAVING_WORLD", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED",
	"LOOT_HISTORY_UPDATE_DROP", "LOOT_HISTORY_UPDATE_ENCOUNTER", "CHAT_MSG_LOOT" }

-- In a party or raid instance (here is nil in a raid the data does not know; its encounters still count).
local function InInstance()
	if here then return true end
	if not GetInstanceInfo then return false end
	local ok, _, kind = pcall(GetInstanceInfo)
	return ok and IsPlain(kind) and (kind == "party" or kind == "raid") or false
end

local function Want(event, on)
	if on then
		if not events:IsEventRegistered(event) and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	elseif events:IsEventRegistered(event) then
		events:UnregisterEvent(event)
	end
end

local hereOn = false -- HereOn at the last refresh
function Listen()
	local on = db ~= nil and hereOn
	for _, event in ipairs(HERE_EVENTS) do Want(event, on) end
	local logging = on and (db.killLog or db.thisRun) and true or false
	local inside = logging and InInstance()
	for _, event in ipairs(INSIDE_EVENTS) do Want(event, inside) end
	Want("CHAT_MSG_SYSTEM", on and db.thisRun and true or false)
end

-- DungeonRunsOptions.lua's Refresh (login and every change on the page).
function Runs.Refresh(settings)
	db = settings
	hereOn = HereOn(db)
	if hereOn then
		UpdateHere() -- registers through Listen
		TakeSnapshot()
	else
		here = nil
		pending = nil
		StopSeenTicker()
		Listen()
	end
	Fire("settings")
end

-- The Dungeon quests tab changed (Dungeons.lua's refresh): Share all's part in HereOn may have too.
function Runs.Listen()
	if not db then return end
	if HereOn(db) ~= hereOn then Runs.Refresh(db) end
end

-- docs/harness/wave5b.lua: the event handler, and the state between events.
function Runs.HandlerForTest() return events:GetScript("OnEvent"), events end
function Runs.ResetForTest()
	here, pending, snapshot, bossIndex, lootPatterns, resetPattern, lootPending = nil, nil, "", nil, nil, nil, false
	StopSeenTicker()
end
function Runs.SetHereForTest(place) here = place end
function Runs.SetSnapshotForTest(text) snapshot = text or "" end
