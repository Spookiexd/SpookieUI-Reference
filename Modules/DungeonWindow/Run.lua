-- Dungeon run window, the run (docs/mockups/dungeon-run-v4; facts docs/research/2026-12-16-dungeon-run-window.md): what
-- this run is - the dungeon, its start, the bosses killed, the loot, the coin, the XP - and our own count of instances
-- this hour. Window.lua draws it; nothing here draws.
--
-- Where: GetInstanceInfo's kind "party" and a dungeon of Data/Loot.lua (never a raid). The key comes from
-- DungeonRuns.ReadHere (instance map, else the client's name). A walk out and back within 15 minutes, a /reload or a login
-- inside is the same run; a reset line, a longer time out or another dungeon starts a new one, and only a new one counts as
-- an instance entered this hour.
-- Kills, only from the game's own facts (research 5.2-5.4): ENCOUNTER_END with success (its id through
-- Data/DungeonEncounters.lua, else its name), or a loot window whose source GUID names a boss or rare of this dungeon (the
-- loot window's npc id is readable inside: 3005 of 3011 slots). Never a guess; a rare not seen dead is never called
-- missing.
-- Loot, as Spookie Farming counts it (Modules/Farming/Recorder.lua): an item counts when its "You receive loot" line comes
-- (a secret line: what that window offered); coin is the GetMoney rise while a loot window is open or 1.5 s after it
-- closed, or within 1.5 s of a money line (CHAT_MSG_MONEY), before or after it: a share of what another in the group
-- looted comes with no window of our own ("Your share of the loot is ..."). Other money (a vendor, a quest) has no such
-- line and is not counted. One loot window = one batch (Forever has no area loot), handed to the window as one change.
-- XP: the PLAYER_XP_UPDATE rise (a level up adds what was left of the last level). Worth: Farming's item value (AH price
-- - 5 %, else the vendor's; greys at the vendor's).
-- Instances: an entry per new run, dropped after an hour; the game's "too many instances" line marks a lockout and fills
-- the five with "Not seen" entries we did not record. The reset line ("<name> has been reset.", secret-checked) ends the
-- run; the one who reset (alone, or the leader: only a leader can reset a group) says it in party chat or in their own
-- chat.
-- Combat: nothing here waits; the window decides what may move.
-- Events: with the module off, none. On: where you are (PLAYER_ENTERING_WORLD, ZONE_CHANGED_NEW_AREA) and the system
-- lines (resets, the lockout); the rest only while a run is shown or you are inside.
local _, ns = ...

local R = {}
ns.DungeonWindowRun = R

local Mo = ns.DungeonWindowModel
local Guard = ns.Guard("dungeon window")
local Plain, IsPlain = ns.Plain, ns.IsPlain
local issecret = issecretvalue or function() return false end

-- Records (never a page reset): the runs and the instance list per character, the window's place, docked, locked.
for _, key in ipairs({ "dwRuns", "dwLocks", "dwPoint", "dwDock", "dwLocked" }) do ns.RECORDS[key] = true end

R.COIN_GRACE = 1.5
R.BATCH_WAIT = 0.4

-- Clocks (the harness replaces them).
function R.clock() return (GetServerTime and GetServerTime()) or time() end
function R.fightClock() return GetTime() end

local db
local enabled = false
local listeners = {}
local here        -- { key, name, map } while inside a dungeon
local bosses = {} -- Model.Bosses of the shown run
local combat = false
local target      -- the entry the player's click took (see R.Clicked)
local pendingClick
local lastXP, lastXPMax, lastLevel
local lastMoney
local shareUntil -- a money line came: a rise until then is loot
local spare      -- { coin, untilAt }: a rise with no loot window, waiting for its money line
local loot = { open = false } -- the loot window: { open, untilAt, offered, got, trust, npc }
local batch, batchTimer
local events = CreateFrame("Frame")

local function Fire(what, ...)
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn, what, ...)
		if not ok then geterrorhandler()(err) end
	end
end
R.Fire = Fire
function R.OnChange(fn) listeners[#listeners + 1] = fn end

local function Store(field)
	if not db then return {} end
	return ns.PerCharacter(db, field)
end

-- The run shown (inside, or within its two minutes after leaving), or nil.
function R.Current()
	if R.preview then return R.preview end
	local runs = Store("dwRuns")
	local run = runs.current
	if type(run) ~= "table" or type(run.started) ~= "number" then return nil end
	return run
end
function R.Bosses() return bosses end
function R.Here() return here end
function R.InCombat() return combat end
function R.Target() return target end

-- The instance list of this hour (pruned) and the lockout time, if the game said so within the hour.
function R.Locks()
	if R.previewLocks then return R.previewLocks, nil end
	local locks = Store("dwLocks")
	locks.entries = Mo.Prune(type(locks.entries) == "table" and locks.entries or {}, R.clock())
	if locks.lockedAt and R.clock() - locks.lockedAt >= Mo.HOUR then locks.lockedAt = nil end
	return locks.entries, locks.lockedAt
end

-- Takes one line of the list out (its x button: the player's own correction).
function R.RemoveEntry(i)
	local entries = R.Locks()
	if entries[i] then
		table.remove(entries, i)
		local locks = Store("dwLocks")
		if #entries < Mo.LIMIT then locks.lockedAt = nil end
		Fire("lockout")
	end
end

--------------------------------------------------------------------------------
-- Worth
--------------------------------------------------------------------------------

local function ItemInfo(id)
	if not (C_Item and C_Item.GetItemInfo) then return nil end
	local name, link, quality, _, _, _, _, _, _, icon, sell = ns.Call(C_Item.GetItemInfo, id)
	return Plain(name, "string"), Plain(quality, "number"), Plain(icon, "number") or Plain(icon, "string"), Plain(sell, "number"), Plain(link, "string")
end
R.ItemInfo = ItemInfo

-- One unit's worth in copper and how ("ah" / "vendor"), or nil.
function R.Each(id)
	local FM = ns.FarmModel
	if FM and FM.ItemValue then return FM.ItemValue(id) end
	local _, quality, _, sell = ItemInfo(id)
	if quality == 0 or sell then return sell, sell and "vendor" or nil end
	return nil
end

function R.IsQuest(id)
	if not (C_Item and C_Item.GetItemInfoInstant) then return false end
	local _, _, _, _, _, classID = ns.Call(C_Item.GetItemInfoInstant, id)
	return Plain(classID, "number") == 12
end

function R.IsGrey(id)
	local _, quality = ItemInfo(id)
	return quality == 0
end

-- The run's gold, split as the Gold card says it: items (AH - 5 %), greys, coin, total, items with no price yet.
function R.Sums(run)
	local out = { items = 0, greys = 0, coin = run and run.coin or 0, unknown = 0 }
	for id, n in pairs(run and run.items or {}) do
		local each = R.Each(id)
		if each then
			if R.IsGrey(id) then out.greys = out.greys + each * n else out.items = out.items + each * n end
		elseif not R.IsQuest(id) then
			out.unknown = out.unknown + 1
		end
	end
	out.total = out.items + out.greys + out.coin
	return out
end

-- The slots' ids: not grey (their worth is in the gold, as Farming's tracker), in Farming's order.
function R.Order(run)
	local counts = {}
	for id, n in pairs(run and run.items or {}) do if not R.IsGrey(id) then counts[id] = n end end
	return Mo.SortLoot(counts, function(id, n) local each = R.Each(id) return each and each * n or nil end, R.IsQuest)
end

-- Seconds of this run: from the door to now, or to when you walked out.
function R.Elapsed(run)
	if not run then return 0 end
	return math.max(0, (run.outAt or R.clock()) - run.started)
end

-- XP an hour (nil in the first minute: a rate from seconds is noise), and whether the player is at the top level.
function R.MaxLevel()
	local level = Plain(UnitLevel("player"), "number")
	local top = GetMaxPlayerLevel and Plain(GetMaxPlayerLevel(), "number") or 60
	return level ~= nil and level >= top
end

--------------------------------------------------------------------------------
-- Where you are
--------------------------------------------------------------------------------

local function ReadHere()
	if not GetInstanceInfo then return nil end
	local ok, name, kind = pcall(GetInstanceInfo)
	if not ok or not IsPlain(kind) or kind ~= "party" then return nil end
	local place = ns.DungeonRuns and ns.DungeonRuns.ReadHere and ns.DungeonRuns.ReadHere()
	if not (place and place.key and ns.Data and ns.Data.Loot and ns.Data.Loot[place.key]) then return nil end
	place.name = place.name or (IsPlain(name) and type(name) == "string" and name) or place.key
	return place
end
R.ReadHere = ReadHere

local Listen -- below

-- The farm (the user 2026-12-18: "..."; "you reset it by closing it, or by going into another instance"): a new run of the same
-- dungeon takes the last run's loot, coin, XP, kills and opened things, and its time inside as `before`; the bosses,
-- the start (the bar's clock, "ahead") and the instance entry stay the run's own. The window's X (R.EndFarm) and
-- another dungeon start from nothing.
local function Carry(run, old)
	if not (old and old.key == run.key and not old.farmEnd) then return end
	for id, n in pairs(old.items or {}) do run.items[id] = n end
	run.coin, run.xp = old.coin or 0, old.xp or 0
	run.kills, run.opened = old.kills or 0, old.opened or 0
	run.before = (old.before or 0) + R.Elapsed(old)
end

-- Seconds farmed: this run and the runs it carries (time inside only: the walk out to reset is not farming).
function R.FarmSeconds(run)
	if not run then return 0 end
	return (run.before or 0) + R.Elapsed(run)
end

function R.EndFarm()
	local run = R.Current()
	if run and not R.preview then run.farmEnd = true end
end

-- Reset stats (the user 2026-12-20: "..."): loot, coin, XP,
-- kills, opened things and the farm's time start from nothing, now. The bosses (a dead one is still dead in this copy),
-- the run's own start and the instances this hour stay. `before` takes the run's time so far off the farm clock, so the
-- next run carries only what came after. False with no run to reset.
function R.ResetStats()
	local run = R.Current()
	if not run or R.preview then return false end
	run.items, run.coin, run.xp, run.kills, run.opened = {}, 0, 0, 0, 0
	run.before, run.farmEnd = -R.Elapsed(run), nil
	batch = nil -- (loot still waiting to be shown came before the reset)
	if not loot.open then loot.offered, loot.got, loot.trust = nil, nil, false end
	Fire("stats")
	return true
end

local function NewRun(place, now)
	local runs = Store("dwRuns")
	local run = { key = place.key, name = place.name, map = place.map, started = now, seen = now, killed = {}, items = {}, coin = 0, xp = 0, kills = 0, opened = 0, before = 0 }
	Carry(run, runs.current)
	runs.current = run
	local locks = Store("dwLocks")
	local entries = R.Locks()
	entries[#entries + 1] = { t = now, name = place.name }
	locks.entries = entries
	return run
end

local function Enter(place, resume)
	local now = R.clock()
	local run = R.Current()
	local same = run and run.key == place.key and not run.reset
		and (resume or now - (run.outAt or run.seen or run.started) <= Mo.GRACE)
	local fresh = false
	if not same then
		run = NewRun(place, now)
		fresh = true
	end
	run.outAt, run.seen = nil, now
	run.name = place.name or run.name
	here = place
	bosses = Mo.Bosses(place.key)
	target, pendingClick = nil, nil
	Listen()
	Fire("enter", fresh)
end

local stayTimer
local function Leave()
	local run = R.Current()
	here = nil
	if run and not run.outAt then run.outAt = R.clock() end
	if stayTimer then stayTimer:Cancel() stayTimer = nil end
	local stamp = run and run.outAt
	if C_Timer and C_Timer.NewTimer then
		stayTimer = C_Timer.NewTimer(Mo.STAY, Guard(function()
			stayTimer = nil
			local now = R.Current()
			if not here and now and now.outAt == stamp then Fire("gone") end
			Listen()
		end))
	end
	Listen()
	Fire("leave")
end

function R.UpdateHere(resume)
	local place = ReadHere()
	if place then
		if not (here and here.key == place.key) then Enter(place, resume) end
	elseif here then
		Leave()
	end
end

-- The window's way back to a run it shows after a /reload outside (within its two minutes).
function R.ShownOutside()
	local run = R.Current()
	return run ~= nil and run.outAt ~= nil and R.clock() - run.outAt < Mo.STAY
end

--------------------------------------------------------------------------------
-- Kills
--------------------------------------------------------------------------------

local function Kill(i, how)
	local run = R.Current()
	if not (run and bosses[i]) or run.killed[i] then return end
	run.killed[i] = R.clock()
	if target == i then target = nil end
	Fire("kill", i, how)
end

local function EncounterEnd(encounterID, name, _, _, success)
	if not here or not IsPlain(success) or not (success == 1 or success == true) then return end
	local i
	if IsPlain(encounterID) and type(encounterID) == "number" and ns.DungeonRuns and ns.DungeonRuns.EncounterBoss then
		local npc = ns.DungeonRuns.EncounterBoss(encounterID, IsPlain(name) and name or nil, here.key)
		i = Mo.IndexOfNpc(bosses, npc)
	end
	if not i and IsPlain(name) then i = Mo.IndexOfName(bosses, name) end
	if i then Kill(i, "encounter") end
end

--------------------------------------------------------------------------------
-- Loot: one window, one batch
--------------------------------------------------------------------------------

local function Flush()
	batchTimer = nil
	if loot.untilAt and R.fightClock() < loot.untilAt and loot.open == false then
		batchTimer = true
		C_Timer.After(loot.untilAt - R.fightClock() + 0.05, Guard(Flush))
		return
	end
	if loot.trust and loot.offered then
		for id, n in pairs(loot.offered) do
			local missing = n - (loot.got and loot.got[id] or 0)
			if missing > 0 then
				batch = batch or { adds = {}, order = {}, coin = 0 }
				if not batch.adds[id] then batch.order[#batch.order + 1] = id end
				batch.adds[id] = (batch.adds[id] or 0) + missing
			end
		end
		loot.trust = false
	end
	if loot.open == false then loot.offered, loot.got = nil, nil end
	local b = batch
	batch = nil
	if not b then return end
	local run = R.Current()
	if not run then return end
	local adds = {}
	for _, id in ipairs(b.order) do
		run.items[id] = (run.items[id] or 0) + b.adds[id]
		adds[#adds + 1] = { id, b.adds[id] }
	end
	run.coin = (run.coin or 0) + b.coin
	Fire("loot", adds, b.coin)
end

local function Queue(id, n, coin)
	batch = batch or { adds = {}, order = {}, coin = 0 }
	if id then
		if not batch.adds[id] then batch.order[#batch.order + 1] = id end
		batch.adds[id] = (batch.adds[id] or 0) + n
		if loot.open or (loot.untilAt and R.fightClock() < loot.untilAt) then loot.got = loot.got or {} loot.got[id] = (loot.got[id] or 0) + n end
	end
	if coin then batch.coin = batch.coin + coin end
	if not batchTimer and not loot.open and C_Timer and C_Timer.After then
		batchTimer = true
		C_Timer.After(R.BATCH_WAIT, Guard(Flush))
	end
end

local function NpcOfGuid(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, npc = strsplit("-", guid)
	if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
	return tonumber(npc)
end

-- Kills and opened things, as Spookie Farming counts them (Recorder.lua OnDeath): a creature you or your group tagged
-- that dies, seen where the addon sees units (the target's UNIT_HEALTH, a nameplate taken away at its death), once per
-- GUID; a chest or other object whose loot window opens, once per GUID. Only inside.
local counted, countedOrder = {}, {}
local function Once(guid)
	if counted[guid] then return false end
	counted[guid] = true
	countedOrder[#countedOrder + 1] = guid
	if #countedOrder > 400 then counted[table.remove(countedOrder, 1)] = nil end
	return true
end

local function Count(guid, field)
	local run = R.Current()
	if not (here and run) or not Once(guid) then return end
	run[field] = (run[field] or 0) + 1
	Fire("numbers")
end

local function OnDeath(unit)
	if not here then return end
	local guid = Plain(ns.Call(UnitGUID, unit), "string")
	if not (guid and (guid:match("^Creature%-") or guid:match("^Vehicle%-"))) or counted[guid] then return end
	if Plain(ns.Call(UnitIsDead, unit), "boolean") ~= true then return end
	if Plain(ns.Call(UnitIsTapDenied, unit), "boolean") == true then return end -- (another's kill)
	if Plain(ns.Call(UnitPlayerControlled, unit), "boolean") == true then return end
	if Plain(ns.Call(UnitIsFriend, "player", unit), "boolean") == true then return end
	Count(guid, "kills")
end
R.OnDeath = OnDeath

local function LootReady()
	if loot.open or not here then return end -- (LOOT_READY comes twice for one corpse)
	loot.open, loot.untilAt, loot.offered, loot.got, loot.trust, loot.npc = true, nil, {}, {}, false, nil
	local n = Plain(GetNumLootItems and ns.Call(GetNumLootItems), "number") or 0
	for slot = 1, n do
		local got = { pcall(GetLootSourceInfo, slot) }
		if got[1] then
			for k = 2, #got, 2 do
				local guid = Plain(got[k], "string")
				local npc = not loot.npc and NpcOfGuid(guid)
				if npc then loot.npc = npc end
				-- (a corpse looted is a kill too, when its death went unseen; a chest's window is one opened)
				if NpcOfGuid(guid) then Count(guid, "kills")
				elseif guid and guid:match("^GameObject%-") then Count(guid, "opened") end
			end
		end
		local link = Plain(GetLootSlotLink and ns.Call(GetLootSlotLink, slot), "string")
		local id = link and tonumber(link:match("item:(%d+)"))
		if id then
			local _, _, quantity = ns.Call(GetLootSlotInfo, slot)
			quantity = Plain(quantity, "number") or 1
			loot.offered[id] = math.max(loot.offered[id] or 0, quantity)
		end
	end
	if loot.npc then
		-- (a group fight - The Seven, The Lost Dwarves - is ticked by its encounter only: one member's corpse is not the fight)
		local i = Mo.IndexOfNpc(bosses, loot.npc)
		if i and not bosses[i].members then Kill(i, "loot") end
	end
end

local function LootClosed()
	if not loot.open then return end
	loot.open = false
	loot.untilAt = R.fightClock() + R.COIN_GRACE
	if not batchTimer and C_Timer and C_Timer.After then
		batchTimer = true
		C_Timer.After(R.COIN_GRACE + 0.05, Guard(Flush))
	end
end

local lootPatterns
local function Pattern(fmt)
	if type(fmt) ~= "string" then return nil end
	local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
	p = p:gsub("%%s", "(.+)")
	p = p:gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end
R.Pattern = Pattern

local function LootLine(msg)
	if not here then return end -- (the events stay on for the two minutes after leaving: nothing outside counts)
	if issecret(msg) then
		if loot.open or (loot.untilAt and R.fightClock() < loot.untilAt) then loot.trust = true end
		return
	end
	msg = Plain(msg, "string")
	if not msg then return end
	if not lootPatterns then
		lootPatterns = {}
		-- (only "You receive loot": "You receive item" is a purchase, mail or a quest's reward, not loot)
		for _, fmt in ipairs({ _G.LOOT_ITEM_SELF_MULTIPLE, _G.LOOT_ITEM_SELF }) do
			local p = Pattern(fmt)
			if p then lootPatterns[#lootPatterns + 1] = p end
		end
	end
	for _, p in ipairs(lootPatterns) do
		local link, n = msg:match(p)
		local id = link and tonumber(link:match("item:(%d+)"))
		if id then Queue(id, tonumber(n) or 1) return end
	end
end

local function MoneyRise()
	local money = Plain(GetMoney and ns.Call(GetMoney), "number")
	if not money then return end
	local delta = lastMoney and money - lastMoney or 0
	lastMoney = money
	if delta <= 0 or not here then return end
	local now = R.fightClock()
	if loot.open or (loot.untilAt and now < loot.untilAt) or (shareUntil and now < shareUntil) then
		Queue(nil, nil, delta)
	else
		local waiting = spare and now < spare.untilAt and spare.coin or 0
		spare = { coin = waiting + delta, untilAt = now + R.COIN_GRACE }
	end
end

-- The game says money was looted, by the player or as a share of another's loot. Only that it came is used, so a secret
-- line works too; the amount is the GetMoney rise, so nothing counts twice.
local function MoneyLine()
	if not here then return end
	local now = R.fightClock()
	shareUntil = now + R.COIN_GRACE
	if spare and now < spare.untilAt then Queue(nil, nil, spare.coin) end
	spare = nil
end

--------------------------------------------------------------------------------
-- XP
--------------------------------------------------------------------------------

local function ReadXP()
	return Plain(UnitXP("player"), "number"), Plain(UnitXPMax("player"), "number"), Plain(UnitLevel("player"), "number")
end

local function XP()
	local cur, max, level = ReadXP()
	if not (cur and max and level) then return end
	local gained = 0
	if lastXP and lastLevel then
		if level > lastLevel then gained = (lastXPMax or 0) - lastXP + cur else gained = cur - lastXP end
	end
	lastXP, lastXPMax, lastLevel = cur, max, level
	local run = R.Current()
	if gained > 0 and run and here then
		run.xp = (run.xp or 0) + gained
		Fire("numbers")
	end
end

--------------------------------------------------------------------------------
-- The click on a portrait: what it took
--------------------------------------------------------------------------------

-- Inside a dungeon names are secret, so the target cannot be read back (research 5.3). The glow marks the entry whose
-- click changed the target within half a second; any later change of target takes it away (it may be anything then).
function R.Clicked(i)
	pendingClick = { i = i, at = R.fightClock() }
end

local function TargetChanged()
	local exists = Plain(UnitExists("target"), "boolean")
	local was = target
	if pendingClick and R.fightClock() - pendingClick.at <= 0.6 then
		local run = R.Current()
		target = (exists and run and not run.killed[pendingClick.i]) and pendingClick.i or nil
	else
		target = nil
	end
	pendingClick = nil
	if target ~= was then Fire("target", target) end
end

--------------------------------------------------------------------------------
-- Reset and lockout lines
--------------------------------------------------------------------------------

local resetPattern
local function Leader()
	if not (IsInGroup and IsInGroup()) then return true, false end
	return Plain(UnitIsGroupLeader("player"), "boolean") == true, true
end

-- Says the reset, as the user asked (2026-12-16): party chat in a party, your own chat alone; only the one who reset.
local function Say(name)
	if not (db and db.tellParty ~= false) then return end
	local leads, grouped = Leader()
	if not leads then return end
	local entries = R.Locks()
	for _, line in ipairs(Mo.ResetLines(name, entries, R.clock())) do
		if grouped then
			local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or rawget(_G, "SendChatMessage")
			local ok = send and pcall(send, line, "PARTY")
			if not ok then ns.Print(line) end
		elseif DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
			DEFAULT_CHAT_FRAME:AddMessage(line, 1, 1, 0)
		end
	end
	R.lastSaid = name
end

local function Reset(name)
	local run = R.Current()
	if run and run.name == name then
		-- the bosses are up again in the new copy: the run's kills go with it (the window shows them come back)
		run.reset = true
		run.killed = {}
		Fire("reset")
	end
	Say(name)
end

local function SystemLine(msg)
	-- A secret line says nothing we can read: a refused reset looks the same as a done one, so nothing is announced.
	if issecret(msg) then return end
	msg = Plain(msg, "string")
	if not msg then return end
	if resetPattern == nil then resetPattern = Pattern(_G.INSTANCE_RESET_SUCCESS) or false end
	local name = resetPattern and msg:match(resetPattern)
	if name then
		Reset(name)
		return
	end
	if msg == _G.TRANSFER_ABORT_TOO_MANY_INSTANCES or msg == _G.ERR_TOO_MANY_INSTANCES then
		local locks = Store("dwLocks")
		local entries = R.Locks()
		local now = R.clock()
		locks.lockedAt = now
		-- The game says five are used: the ones we did not record are "Not seen", free an hour from now at the latest.
		for _ = #entries + 1, Mo.LIMIT do entries[#entries + 1] = { t = now } end
		locks.entries = entries
		Fire("lockout")
	end
end

-- The Reset button: the game's own reset (only outside and only alone or as the leader, as the game allows).
function R.ResetInstances()
	if not ResetInstances then return false end
	local ok = pcall(ResetInstances)
	return ok
end

-- May this player reset now: outside, alone or leading.
function R.CanReset()
	if here then return false end
	local leads = Leader()
	return leads
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "PLAYER_ENTERING_WORLD" then
		local isLogin, isReload = ...
		lastMoney = Plain(GetMoney and ns.Call(GetMoney), "number")
		lastXP, lastXPMax, lastLevel = ReadXP()
		R.UpdateHere(isLogin == true or isReload == true)
		if not here and R.ShownOutside() then
			bosses = Mo.Bosses(R.Current().key)
			Listen()
			Fire("outside")
		end
	elseif event == "ZONE_CHANGED_NEW_AREA" then
		R.UpdateHere(false)
	elseif event == "ENCOUNTER_END" then
		EncounterEnd(...)
	elseif event == "LOOT_READY" then
		LootReady()
	elseif event == "LOOT_CLOSED" then
		LootClosed()
	elseif event == "PLAYER_MONEY" then
		MoneyRise()
	elseif event == "CHAT_MSG_MONEY" then
		MoneyLine()
	elseif event == "CHAT_MSG_LOOT" then
		LootLine((...))
	elseif event == "PLAYER_XP_UPDATE" then
		XP()
	elseif event == "PLAYER_REGEN_DISABLED" then
		combat = true
		Fire("combat", true)
	elseif event == "PLAYER_REGEN_ENABLED" then
		combat = false
		Fire("combat", false)
	elseif event == "PLAYER_TARGET_CHANGED" then
		-- fired inside the portrait button's secure /targetexact: our handler runs a frame later, so the click's
		-- dispatch (and every later handler of the event) stays clean; the 0.6 s click window outlives the delay
		C_Timer.After(0, Guard(TargetChanged))
	elseif event == "UNIT_HEALTH" then
		local unit = Plain((...), "string")
		if unit then OnDeath(unit) end
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		Fire("numbers")
	elseif event == "CHAT_MSG_SYSTEM" then
		SystemLine((...))
	elseif event == "UI_ERROR_MESSAGE" then
		local _, msg = ...
		SystemLine(msg)
	end
end))

local ALWAYS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "CHAT_MSG_SYSTEM", "UI_ERROR_MESSAGE" }
local SHOWN = { "ENCOUNTER_END", "LOOT_READY", "LOOT_CLOSED", "PLAYER_MONEY", "CHAT_MSG_MONEY", "CHAT_MSG_LOOT", "PLAYER_XP_UPDATE",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED", "GET_ITEM_INFO_RECEIVED" }

local function Want(event, on)
	if on then
		if not events:IsEventRegistered(event) and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	elseif events:IsEventRegistered(event) then
		events:UnregisterEvent(event)
	end
end

local busAdded = false
function Listen()
	for _, event in ipairs(ALWAYS) do Want(event, enabled) end
	local shown = enabled and (here ~= nil or R.ShownOutside())
	for _, event in ipairs(SHOWN) do Want(event, shown and true or false) end
	-- kills: the target's health and the plates taken away, only inside
	local inside = enabled and here ~= nil
	if inside and not events:IsEventRegistered("UNIT_HEALTH") then events:RegisterUnitEvent("UNIT_HEALTH", "target")
	elseif not inside and events:IsEventRegistered("UNIT_HEALTH") then events:UnregisterEvent("UNIT_HEALTH") end
	local bus = ns.PlateBus
	if bus and (inside or busAdded) then
		if not busAdded then
			busAdded = true
			bus.Add("dungeonKills", { order = 81, Removed = function(_, unit) OnDeath(unit) end, Active = function() return enabled and here ~= nil end })
		end
		bus.Update()
	end
	combat = shown and InCombatLockdown() and true or false
end
R.Listen = function() Listen() end

-- The module's switch (DungeonWindow.lua's Refresh).
function R.SetEnabled(on, settings)
	db = settings
	on = on and true or false
	if on == enabled then Listen() return end
	enabled = on
	if not on then
		here, target, pendingClick, batch = nil, nil, nil, nil
		if stayTimer then stayTimer:Cancel() stayTimer = nil end
		Listen()
		return
	end
	lastMoney = Plain(GetMoney and ns.Call(GetMoney), "number")
	lastXP, lastXPMax, lastLevel = ReadXP()
	Listen()
	R.UpdateHere(true)
end
function R.Enabled() return enabled end
function R.Events() return events end

-- docs/harness/dungeonwindow.lua
function R.ResetForTest()
	here, bosses, target, pendingClick, batch, batchTimer = nil, {}, nil, nil, nil, nil
	loot = { open = false }
	lastXP, lastXPMax, lastLevel, lastMoney = nil, nil, nil, nil
	shareUntil, spare = nil, nil
	if stayTimer then stayTimer:Cancel() stayTimer = nil end
end
-- The preview's own run (Window.Preview): the shown run and its bosses without being inside.
-- (never stored: R.Current answers it while it is set; nil puts the real run back)
function R.UsePreview(run, list)
	R.preview = run
	if run then bosses = list else bosses = here and Mo.Bosses(here.key) or {} end
end
