-- Profession planner, the window ("Level a profession", docs/mockups/profession-planner/SPEC.md v3 - v4.2, approved
-- 2026-11-30). Two pages in one ButtonFrameTemplate window, 460 x 560:
--   * Choose: every profession as a card (learned first), icon, name and skill; one not learned opens too - to see its
--     cost, or to start (with two main professions its route begins with unlearning one); a profession with a
--     kept route says "Route 8 / 15 - resume" and its card's close drops the route. Click = Plan (or Running at the
--     kept step).
--   * Plan: Professions (back), the scan line + Scan; the header box (icon, name, Cheapest / Fastest, Calculate, the
--     options gear; skill, Target, Sell Vendor / AH); the ledger (Materials, Sales, Trainer, Time, Total); the step list;
--     the footer (Start route, the step count, "Stop at 297 - save 1,500g" when the end is expensive).
-- The route itself is Route.lua (pure), what to do now PlannerDecide.lua (pure); Running (the widget, the F key, the login
-- prompt) is PlannerRun.lua. A running route is kept per character across logout (the module's record `planner`,
-- [character] = the run: its steps in rounds, the prices it was planned with, where it stands).
-- Follows the Recipes window's switch (P.WindowOn): off = nothing built, nothing listened to. Opened by its key
-- binding, /spookie plan, or beside the Auction House when it is open (docked to its right, never its child). Else it is
-- a panel beside Blizzard's (UI/PanelSlots.lua) until the player drags it.
local _, ns = ...

local P = ns.Professions
local R = ns.ProfessionRoute
local S = ns.ProfessionSources
local L = ns.RecipesList
local D = ns.RecipesDetail
local E = ns.PlannerDecide
local Motion = ns.Motion
local Guard = ns.Guard("professions")

local PL = {}
ns.Planner = PL

local W, H = 460, 560
local TOP_Y, INSET_Y = 30, 58
local CARD_W, CARD_H, CARD_PITCH = 202, 64, 72
local HEAD = { x = 20, y = 68, w = 420, h = 64 }
local LEDGER = { x = 20, y = 140, w = 420, h = 62 } -- (62: the Total's second line, the other sale)
local LIST = { x = 20, y = 210, w = 420, h = 296 } -- (7 rows of ROW_PITCH)
local ROW_H, ROW_PITCH = 36, 40
local FOOT_Y = 524
local LEDGER_COLS = { 84, 80, 80, 70, 86 }
local DAY = 86400

local frame
local page = "choose"
local shown = {}    -- the Plan page: { line, prof, target, plan }
-- whole (2026-12-16): the whole route bought on the first visit; off = a round at a time (its older name, buyAll, stood on
-- for everybody and is not read any more). altsMail: "I will mail them" - until it is ticked what your alts hold stays on
-- the shopping list (alts, its older name, was on by itself: 51 Linen Cloth left out of a list without a word).
local options = { prio = "cost", sell = "vendor", whole = false, vendor = true, limited = false, ahRecipes = true, owned = true, altsMail = false, trips = true, stations = false, sounds = true }
-- What a trip to another zone has to save (the user 2026-12-01: 5 gold; one number, no gold-per-minute sum). "..." off: the ten minutes it takes, at what Cheapest counts a minute - never nothing (2026-12-15: sent from the
-- Undercity to Orgrimmar for Sandpaper).
PL.TRIP_MIN = 50000
PL.TRIP_TIME = 10000

local function C(name) return P.COLOR[name] end
local function Atlas(tex, name, r, g, b, a) return L.SetAtlasOr(tex, name, r or 0, g or 0, b or 0, a or 0) end
local function InCombat() return InCombatLockdown and InCombatLockdown() end
local function Play(kit) if PlaySound and SOUNDKIT and SOUNDKIT[kit] then pcall(PlaySound, SOUNDKIT[kit]) end end

--------------------------------------------------------------------------------
-- What is kept: the running route per character
--------------------------------------------------------------------------------

local function CharKey() return ns.CharacterKey and ns.CharacterKey() or "?" end

function PL.Run()
	local all = P.Record("planner")
	local run = all[CharKey()]
	if type(run) == "table" and type(run.steps) == "table" and #run.steps > 0 then return run end
	return nil
end

function PL.SetRun(run)
	local all = P.Record("planner")
	all[CharKey()] = run
	P.Fire("planner")
end

function PL.Leave()
	PL.SetRun(nil)
	if ns.PlannerRun then ns.PlannerRun.Hide() end
	PL.Redraw()
end

--------------------------------------------------------------------------------
-- Prices, owned items and the plan
--------------------------------------------------------------------------------

-- How the route learns a recipe not known yet - the same sources Route.lua prices: a trainer or a vendor of your side,
-- else the recipe item on the AH. Never a drop or a quest (uisim 2026-12-01: "First: Drop Southsea Cutthroat" stood on a
-- step the route had priced on the AH). { kind = "trainer" | "vendor" | "ah", npc, option } or nil.
-- skip: names of vendors seen without the recipe this session (PlannerRun.lua: a limited stock sold out - Tunkk's
-- Pattern: Raptor Hide Harness, the user 2026-12-03): the next vendor of the same pattern, else the AH.
-- The route's own options decide as they did when it was priced (Route.lua R.LearnCost): Vendor recipes off = no
-- vendor; Limited stock off = no vendor whose stock is limited (the user 2026-12-03: "..." - the route had priced the pattern on the AH, this picked the first vendor whatever the options).
function PL.LearnOption(recipe, skip)
	if not recipe then return nil end
	for _, opt in ipairs(S.Options(recipe)) do
		if (opt.kind == "trainer" or opt.kind == "vendor") and opt.npc and not opt.other then
			if opt.kind == "vendor" then
				if options.vendor ~= false then
					for _, npc in ipairs(opt.npcs or { opt.npc }) do
						local gone = PL.soldOut[recipe.spell] and PL.soldOut[recipe.spell][npc.id]
						if not gone and not (skip and skip[npc.name]) and (options.limited or not npc.limited) then
							return { kind = "vendor", npc = npc, option = opt }
						end
					end
				end
			else
				-- (0.99.414: a trainer whose window did not list it this session is passed over - the next one)
				for _, npc in ipairs(opt.npcs or { opt.npc }) do
					if not (skip and skip[npc.name]) then return { kind = opt.kind, npc = npc, option = opt } end
				end
			end
		end
	end
	if recipe.recipeItem and options.ahRecipes ~= false then return { kind = "ah" } end
	return nil
end

-- What a recipe is made at: the name, and whether it stands in the world (Data/CraftStations.lua standing: an Anvil, a Forge,
-- a Cooking Fire, the Alchemy Lab in Scholomance) or is a station of your own (Tanning Rack, Loom ...). nil: anywhere.
local standing
function PL.Needs(spell, out)
	local data = ns.Data and ns.Data.CraftStations
	if not data then return nil end
	if not standing then
		standing = {}
		for _, focus in pairs(data.standing or {}) do for id in focus.spells:gmatch("%d+") do standing[tonumber(id)] = focus.name end end
	end
	if standing[spell] then return standing[spell], true end
	local id = data.items and data.items[out]
	local st = id and data.stations and data.stations[id]
	return st and st.name or nil, false
end
-- The station a route takes a recipe only with "Station crafts" ticked for: one of your own, or one that stands in a single
-- far place - an anvil, a forge and a fire are found everywhere.
local EVERYWHERE = { Anvil = true, Forge = true, ["Cooking Fire"] = true }
function PL.Station(r)
	local name = PL.Needs(r.spell, r.out)
	return name and not EVERYWHERE[name] and name or nil
end

-- Where you are now: the zone a trip starts from ({ [zone] = true }).
function PL.Here()
	local zone = ns.Plain(GetRealZoneText and GetRealZoneText(), "string") or ns.Plain(GetZoneText and GetZoneText(), "string")
	return zone and zone ~= "" and { [zone] = true } or {}
end

function PL.LastScan()
	local st = ns.AuctionScan and ns.AuctionScan.Stats and ns.AuctionScan.Stats()
	return st and st.at or nil
end

-- Mail from the last mailbox visit (MAIL_INBOX_UPDATE, PlannerRun.lua): [item] = count.
function PL.MailCount(id)
	local run = P.Record("plannerMail")[CharKey()]
	return type(run) == "table" and type(run[id]) == "number" and run[id] or 0
end

-- AH purchases on Forever come by MAIL ("You won an auction for Raw Mithril Head Trout (x11)", report 2026-12-01: three
-- presses bought 33 because the bags never changed). A purchase is pending - owned, on its way - from its success event
-- until the mailbox shows it: [character].pending[item] = { count (not seen in the mail yet), at, base (the mailbox count
-- then), bag (bags and bank then) }. It is kept as long as the AH's mail is (30 days; 0.99.417, Alchemy 1-275: everything
-- bought twice after a night's break). PL.MailSeen settles it at every mailbox read: units over the base have come; with
-- the whole inbox read, units that stand in the bags since were taken while nobody listened, and a purchase older than
-- MAIL_SETTLE that is neither never came (the same log opened the mailbox 24 minutes after buying and the read held none
-- of it: half an hour. It was two hours, and 30 Rough Stone taken out by hand counted as owned for the rest of the run
-- of 2026-12-15: "Make 3 Rough Blasting Powder" with no stone anywhere).
local PENDING_TTL = 30 * 24 * 3600
PL.MAIL_SETTLE = 1800
local function Pending()
	local all = P.Record("plannerMail")
	local mine = all[CharKey()]
	if type(mine) ~= "table" then mine = {} all[CharKey()] = mine end
	if type(mine.pending) ~= "table" then mine.pending = {} end
	return mine.pending
end
-- (the mailbox count when it was bought, base: only what the mailbox shows OVER it has arrived - review 2026-12-01: 11
-- old Trout in the mail and 11 new ones bought are 22, not 11)
function PL.AddPending(id, count)
	local p = Pending()
	local e = p[id]
	if e and GetServerTime() - (e.at or 0) < PENDING_TTL then e.count, e.at = e.count + count, GetServerTime()
	else e = { count = count, at = GetServerTime(), base = PL.MailCount(id), bag = PL.BagCount(id) } p[id] = e end
	-- (each purchase comes as its own letter: 10 and 30 are stacks of 10, 20 and 10)
	e.lots = type(e.lots) == "table" and e.lots or {}
	e.lots[#e.lots + 1] = count
end
-- What is bought and not yet seen in the mailbox.
function PL.PendingCount(id)
	local e = Pending()[id]
	if not e then return 0 end
	if GetServerTime() - (e.at or 0) >= PENDING_TTL then Pending()[id] = nil return 0 end
	return math.max(0, (e.count or 0) - math.max(0, PL.MailCount(id) - (e.base or 0)))
end
-- The mailbox was read (counts). whole: the read saw every letter (the inbox holds no more than it shows).
function PL.MailSeen(counts, whole)
	local p = Pending()
	local now = GetServerTime()
	for id, e in pairs(p) do
		local there = counts[id] or 0
		local came = math.max(0, there - (e.base or 0))
		e.count, e.base = (e.count or 0) - came, there
		while came > 0 and type(e.lots) == "table" and e.lots[1] do
			local n = math.min(came, e.lots[1])
			came, e.lots[1] = came - n, e.lots[1] - n
			if e.lots[1] <= 0 then table.remove(e.lots, 1) end
		end
		if e.count <= 0 then p[id] = nil
		elseif whole and (now - (e.at or 0) >= PL.MAIL_SETTLE or (e.bag and PL.BagCount(id) - e.bag >= e.count)) then p[id] = nil end
	end
end
-- The mail's attachments, as the last mailbox read kept them (PlannerRun.lua ReadMail: "item:count,..." in the inbox's
-- order), then what is on its way, as it will come: whole stacks and the rest. { { item, count }, ... }
function PL.Parcels()
	local out = {}
	local mine = P.Record("plannerMail")[CharKey()]
	if type(mine) ~= "table" then return out end
	if type(mine.parcels) == "string" then
		for id, n in mine.parcels:gmatch("(%d+):(%d+)") do out[#out + 1] = { tonumber(id), tonumber(n) } end
	else for id, n in pairs(mine) do if type(id) == "number" and type(n) == "number" and n > 0 then out[#out + 1] = { id, n } end end end
	for id, e in pairs(type(mine.pending) == "table" and mine.pending or {}) do
		local left, item = PL.PendingCount(id), R.Item(id)
		local stack = math.max(1, item and item.stack or 1)
		local lots = type(e.lots) == "table" and e.lots or {}
		for i = 1, #lots + 1 do
			local lot = math.min(left, lots[i] or left)
			left = left - lot
			while lot > 0 do
				out[#out + 1] = { id, math.min(lot, stack) }
				lot = lot - stack
			end
		end
	end
	return out
end
-- In the mailbox, plus what is still on its way there.
function PL.InMail(id) return PL.MailCount(id) + PL.PendingCount(id) end

function PL.BagCount(id)
	if not (C_Item and C_Item.GetItemCount) then return 0 end
	local ok, c = pcall(C_Item.GetItemCount, id, true, false, true)
	return ok and type(c) == "number" and c or 0
end

function PL.Owned(id) return PL.BagCount(id) + PL.InMail(id) end

-- Your other characters' items (the user 2026-12-08: "..."): Owned.lua's records of this realm, your own side only (mail does not cross
-- sides; a record from before 0.99.444 has no side and counts). { { name, class, n } } most first, without you.
function PL.AltParts(id)
	local O = ns.Owned
	if not (O and O.Lines and O.Characters) then return {} end
	local chars = O.Characters()
	local mine = UnitFactionGroup("player")
	local out = {}
	for _, part in ipairs(O.Lines(id, { bags = true, bank = true, mail = true })) do
		local c = chars[part.name]
		local side = c and c.record and c.record.faction
		if not part.me and part.total > 0 and (not side or side == mine) then
			out[#out + 1] = { name = part.name, class = part.class, n = part.total }
		end
	end
	return out
end
function PL.AltCount(id)
	local n = 0
	for _, part in ipairs(PL.AltParts(id)) do n = n + part.n end
	return n
end

-- The route's count of what you own: yours, and once you said you will mail it what your alts hold too (memoized for one
-- calculation: Route.lua asks for each reagent many times).
function PL.OwnedWithAlts(alts)
	local memo = {}
	return function(id)
		local hit = memo[id]
		if not hit then
			hit = PL.Owned(id) + (alts and PL.AltCount(id) or 0)
			memo[id] = hit
		end
		return hit
	end
end

-- What your alts could mail for a route: { alts = { { name, class, items = { { id, n } } } }, total } - each item the route
-- needs (PlannerDecide.lua E.RouteNeed) beyond what you own, taken from the alts that hold most first.
function PL.AltSend(line, steps)
	local out = { alts = {}, total = 0 }
	if not (options.owned and steps and #steps > 0) then return out end
	local need, order = E.RouteNeed(line, steps, function(st) return ns.PlannerRun and ns.PlannerRun.QuestNeed(line, st) end)
	local byName = {}
	for _, id in ipairs(order or {}) do
		local short = (need[id] or 0) - PL.Owned(id)
		if short > 0 then
			for _, part in ipairs(PL.AltParts(id)) do
				if short <= 0 then break end
				local take = math.min(short, part.n)
				local alt = byName[part.name]
				if not alt then
					alt = { name = part.name, class = part.class, items = {} }
					byName[part.name] = alt
					out.alts[#out.alts + 1] = alt
				end
				alt.items[#alt.items + 1] = { id, take }
				out.total = out.total + take
				short = short - take
			end
		end
	end
	return out
end
-- Your standing with a faction is at least this (5 Friendly ... 8 Exalted): a pattern that asks for it can be learned.
function PL.RepMet(faction, standing)
	local reaction
	if C_Reputation and C_Reputation.GetFactionDataByID then
		local ok, data = pcall(C_Reputation.GetFactionDataByID, faction)
		reaction = ok and type(data) == "table" and ns.Plain(data.reaction, "number") or nil
	end
	if not reaction and GetFactionInfoByID then
		local ok, _, _, st = pcall(GetFactionInfoByID, faction)
		reaction = ok and ns.Plain(st, "number") or nil
	end
	return (reaction or 4) >= standing
end
-- A quest you have done (a recipe its trainer teaches only after it).
function PL.QuestDone(quest)
	if not (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) then return false end
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, quest)
	return ok and ns.Plain(done, "boolean") or false
end
-- A spell you know: a specialization (Goblin Engineer 20222, Tribal Leatherworking 10660 ...).
function PL.HasSpell(spell)
	if IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, spell)
		if ok and ns.Plain(known, "boolean") then return true end
	end
	if IsSpellKnown then
		local ok, known = pcall(IsSpellKnown, spell)
		if ok and ns.Plain(known, "boolean") then return true end
	end
	return false
end
-- In the bags only (PL.BagCount counts the bank too): what a craft can use now
function PL.CarryCount(id)
	if not (C_Item and C_Item.GetItemCount) then return 0 end
	local ok, c = pcall(C_Item.GetItemCount, id, false, false, false)
	return ok and type(c) == "number" and c or 0
end

-- A recipe with no source and no recipe item comes with the profession (Route.lua counts it free): known, even before
-- the profession window was ever opened (plantest 2026-12-01: Elixir of Minor Defense stood as "Learn" with nowhere to go).
function PL.KnownRecipe(recipe)
	if not recipe then return false end
	-- (the read list outlives a profession you unlearned: its recipes are gone with it)
	if P.IsLearned(recipe) and P.MyProfession(recipe.line) then return true end
	-- (the client's own mark, SkillLineAbility AcquireMethod 1 - the B token: 2026-12-03, a new Forever recipe with no
	-- source known, Centaur Hoofwarmers, counted as learned with the profession and made a 1-75 route of it)
	return recipe.basic == true
end
local function Known(spell) return PL.KnownRecipe(P.Recipe(spell)) end

-- Smelting for another line's route (Route.lua's makers): your Mining skill and the smelts you know - learned in the
-- Smelting window, coming with Mining, or a spell you have (a smelt is a spell of yours: IsPlayerSpell). nil without
-- Mining, or for Mining's own route.
function PL.Smelt(line)
	if line == R.SMELT_LINE then return nil end
	local mining = P.MyProfession(R.SMELT_LINE)
	if not (mining and (mining.skill or 0) > 0) then return nil end
	return { skill = mining.skill, known = function(r) return Known(r.spell) or PL.HasSpell(r.spell) end }
end

-- A route takes up to 350 ms in the live client (plantest 2026-12-01: Leatherworking to 300): it is calculated in
-- slices of SLICE_MS, one a frame (a coroutine that yields between skill points). PL.calcSync: in one go (the harness,
-- /probe plantest's window and running parts).
local SLICE_MS = 12

-- Where things are, for the route's choice (Route.lua opts.zonesOf, cities, base): the zones of your side where a trainer
-- set, a vendor or a rank's trainers stand; the cities with an Auction House; the city the route's errands are done in -
-- where you are when it teaches the profession, else the nearest that does.
PL.CITIES = { H = { Orgrimmar = true, Undercity = true, ["Thunder Bluff"] = true }, A = { ["Stormwind City"] = true, Ironforge = true, Darnassus = true } }
local zoneMemo = {}
local function ZonesOf(line)
	local side = ns.MySide and ns.MySide() or "H"
	return function(kind, id)
		local set = kind == "rank" and (id[7] or 0) or id
		local key = ("%s:%s:%s:%s"):format(side, kind == "vendor" and "v" or "t", tostring(set), set == 0 and (line .. ":" .. tostring(id[1])) or "")
		local zones = zoneMemo[key]
		if not zones then
			zones = {}
			if kind == "rank" and set == 0 then
				-- (a rank no city trainer teaches: its own NPC, or a book you read anywhere)
				local npc = ns.PlannerRun and ns.PlannerRun.SpecialRank and ns.PlannerRun.SpecialRank(line, id[1])
				if npc and npc.zone then zones[npc.zone] = true end
			else
				for _, entry in ipairs(kind == "vendor" and { id } or P.TrainerSet(set)) do
					local npc = P.Npc(entry)
					if npc and npc.zone and S.SideOK(npc, side) then zones[npc.zone] = true end
				end
			end
			zoneMemo[key] = zones
		end
		return zones
	end
end
function PL.Base(line)
	local side = ns.MySide and ns.MySide() or "H"
	local cities, here = PL.CITIES[side] or {}, next(PL.Here())
	local trainers, teaches = {}, {}
	for _, rank in ipairs(P.Ranks(line)) do
		for _, entry in ipairs(P.TrainerSet(rank.set or 0)) do
			local npc = P.Npc(entry)
			if npc and npc.zone and cities[npc.zone] and S.SideOK(npc, side) then
				teaches[npc.zone] = true
				trainers[#trainers + 1] = npc
			end
		end
	end
	if here and (teaches[here] or not trainers[1]) then return here end
	local near = S.Nearest(trainers, { side = side })[1]
	return near and near.zone or here or "home"
end

PL.soldOut = {} -- [recipe spell] = { [vendor npc id] = true }: seen without the pattern this session
PL.ahLeft = {} -- [item] = units the AH listed at the route's last search of it (PlannerRun.lua RUN.AhLeft); a scan clears it
local function PlanOpts(line, from, to, cap, opts)
	opts = opts or options
	return {
		line = line, from = from, to = to, rankCap = cap,
		-- (no green: the planner decides, Route.lua R.Plan - a saved "green" of the old checkbox is not read any more)
		prio = opts.prio, sell = opts.sell, vendor = opts.vendor, limited = opts.limited,
		ahRecipes = opts.ahRecipes,
		keep = opts.keep, -- the route you are on, when it is worked out again (PL.Replan)
		soldOut = PL.soldOut, -- vendors seen without a pattern this session (PlannerRun.lua)
		repMet = PL.RepMet, hasSpell = PL.HasSpell, -- a pattern's reputation and specialization (Route.lua R.LearnCost)
		side = ns.MySide and ns.MySide() or nil, questDone = PL.QuestDone, -- a recipe taught after a quest (U tokens)
		ahLeft = PL.ahLeft, -- what the AH listed at the route's own searches (fresher than the scan)
		ahPrice = function(id) return (S.AuctionPrice(id)) end,
		-- a recipe item: only a price the newest scan saw (a pattern listed once, days ago, is not for sale now)
		ahRecipePrice = function(id)
			local price, at = S.AuctionPrice(id)
			local last = PL.LastScan()
			-- (a price's time is kept to the minute, Prices.lua: floored, so within 60 s of the scan's is that scan)
			if price and at and last and at < last - 60 then return nil end
			return price
		end,
		owned = opts.owned and PL.OwnedWithAlts(opts.altsMail) or nil,
		known = Known,
		smelt = PL.Smelt(line),
		level = P.Level(),
		zonesOf = ZonesOf(line), cities = PL.CITIES[ns.MySide and ns.MySide() or "H"], base = PL.Base(line),
		station = PL.Station,
		stations = opts.stations,
		tripMin = opts.trips ~= false and PL.TRIP_MIN or PL.TRIP_TIME,
	}
end

-- A gathering profession not learned yet: its route is learning it (Apprentice) at a trainer - there is nothing to craft,
-- the skill comes from gathering. nil for any other profession.
function PL.LearnOnly(line)
	local info = P.LineInfo(line)
	if not (info and info.gathering) or P.MyProfession(line) then return nil end
	local rank = P.Ranks(line)[1]
	if not rank then return nil end
	local cost = rank.cost or 0
	return { steps = { { kind = "train", at = 1, name = rank.name, cost = cost, cap = rank.cap } }, reached = 1,
		totals = { materials = 0, sales = 0, trainer = cost, seconds = 0, net = -cost, crafts = 0 } }
end

-- One calculation: c.Resume() runs a slice and says whether it is done; c.plan, c.err, c.longest (ms), c.slices.
function PL.NewCalc(line, from, to, cap, opts)
	local c = { start = 0, longest = 0, slices = 0 }
	local o = PlanOpts(line, from, to, cap, opts)
	o.yield = function() if debugprofilestop() - c.start > SLICE_MS then coroutine.yield() end end
	local co = coroutine.create(function() return R.Plan(o) end)
	function c.Resume()
		c.start = debugprofilestop()
		local ok, res = coroutine.resume(co)
		local took = debugprofilestop() - c.start
		c.slices = c.slices + 1
		if took > c.longest then c.longest = took end
		if not ok then c.err, c.done = res, true
		elseif coroutine.status(co) == "dead" then c.plan, c.done = res, true end
		return c.done
	end
	return c
end

-- In one go: the plan and its calculation (longest slice).
function PL.Calculate(line, from, to, cap, opts)
	local c = PL.NewCalc(line, from, to, cap, opts)
	while not c.Resume() do end
	if c.err then error(c.err, 0) end
	return c.plan, c
end

-- Over frames: done(plan) when finished, unless a newer calculation of the same kind started (PL.calcGen[kind]).
-- kind: "page" (the plan page, the default) or "run" (the running route's replan, PL.Replan). One counter for both let
-- a replan of the running route drop the page's calculation without a word: the page said "Calculating..." for good
-- (the user 2026-12-03: "...").
PL.calcGen = {}

-- Cheapest picks its recipes by what they bring at a vendor (Route.lua: the AH never picks), and shows the total of the Sell
-- choice. With Sell: AH that let Fastest show less gold and less time (the user 2026-12-21, reports 031358/031413: Cheapest
-- 1 h 21 min and -33g, Fastest 14 min and -28g). Fastest's route is the one shown then: as much skill, no more gold
-- spent and no more time.
function PL.Beats(fast, cost)
	if not (fast and cost and fast.totals and cost.totals) then return false end
	local f, c = fast.totals, cost.totals
	if (fast.reached or 0) < (cost.reached or 0) then return false end
	if (f.net or 0) < (c.net or 0) or (f.seconds or 0) > (c.seconds or 0) then return false end
	return (f.net or 0) > (c.net or 0) or (f.seconds or 0) < (c.seconds or 0)
end
local function FastOpts(opts) return setmetatable({ prio = "fast" }, { __index = opts or options }) end
local function Cheapest(opts, kind) return kind == "page" and (opts or options).prio ~= "fast" and not (opts and opts.keep) end

function PL.CalculateAsync(line, from, to, cap, opts, done, kind)
	kind = kind or "page"
	local myGen -- (this page calculation's number: a newer one drops its Fastest check too)
	if Cheapest(opts, kind) then
		local inner = done
		done = function(plan)
			if not plan then inner(plan) return end
			local function Pick(fast)
				if myGen and myGen ~= PL.calcGen[kind] then return end
				if PL.Beats(fast, plan) then fast.fromFastest = true inner(fast) else inner(plan) end
			end
			if PL.calcSync then Pick((PL.Calculate(line, from, to, cap, FastOpts(opts)))) return end
			PL.CalculateAsync(line, from, to, cap, FastOpts(opts), Pick, "pageFast")
		end
	end
	if PL.calcSync then done((PL.Calculate(line, from, to, cap, opts))) return end
	PL.calcGen[kind] = (PL.calcGen[kind] or 0) + 1
	local gen = PL.calcGen[kind]
	myGen = gen
	local c = PL.NewCalc(line, from, to, cap, opts)
	local function Step()
		if gen ~= PL.calcGen[kind] then return end
		if c.Resume() then
			-- a calculation that failed is said on the plan page (PL.calcErr), not left as "scan first" (a friend 2026-12-02:
			-- scanned, prices on tooltips, the page still said scan)
			if c.err then PL.calcErr = tostring(c.err) geterrorhandler()(c.err) done(nil) return end
			PL.calcErr = nil
			done(c.plan)
		else C_Timer.After(0, Guard(Step)) end
	end
	Step()
end

-- A plan's steps in the form that is saved (the recipe as its spell).
function PL.Pack(plan)
	local out = {}
	for _, st in ipairs(plan.steps) do
		if st.kind == "train" then
			out[#out + 1] = { kind = "train", at = st.at, name = st.name, cost = st.cost, cap = st.cap, level = st.level, place = st.place, round = st.round }
		elseif st.kind == "craft" then
			out[#out + 1] = { kind = "craft", from = st.from, to = st.to, spell = st.r.spell, out = st.r.out, name = st.name,
				crafts = st.crafts, materials = st.materials, sales = st.sales, learn = st.learn, seconds = st.seconds,
				short = st.short, expensive = st.expensive, make = st.make, greenAt = st.greenAt, greenPoints = st.greenPoints, greenPick = st.greenPick, round = st.round, how = st.how, place = st.place }
		end
	end
	return out
end

-- The recipe of a saved step, from the data (reagents, yields).
function PL.StepRecipe(line, st)
	if not st or st.kind ~= "craft" then return nil end
	return E.Recipe(line, st.spell)
end

function PL.Profession(line)
	local mine = P.MyProfession(line)
	if mine then return mine end
	local info = P.LineInfo(line)
	return info and { line = line, name = info.name, icon = info.icon, skill = 0, cap = 0, unlearned = true } or nil
end

local function Icon(line)
	local info = P.LineInfo(line)
	local icon = info and info.icon
	if type(icon) == "string" and not icon:find("\\") then icon = "Interface\\Icons\\" .. icon end
	-- our data's icon path, as the Recipes window's portrait (the user 2026-12-01: the portrait from GetProfessionInfo's
	-- icon sat wrong); the game's icon only when the data has none
	if icon then return icon end
	local mine = P.MyProfession(line)
	return mine and mine.icon or nil
end
PL.Icon = Icon

--------------------------------------------------------------------------------
-- Text helpers
--------------------------------------------------------------------------------

local function Signed(copper)
	copper = math.floor((copper or 0) + 0.5)
	local text = P.CoinShort(math.abs(copper))
	if copper < 0 then return "-" .. text, C("LIGHT_RED") end
	if copper > 0 then return "+" .. text, C("GREEN") end
	return text, C("HIGHLIGHT")
end


local function Minutes(seconds)
	local m = math.floor((seconds or 0) / 60 + 0.5)
	-- "3h 20m": "3 h 20 min" was cut off in the ledger's Time cell (the user 2026-12-02 report: "...")
	if m >= 60 then return ("%dh %02dm"):format(math.floor(m / 60), m % 60) end
	return ("%d min"):format(math.max(m, seconds and seconds > 0 and 1 or 0))
end
PL.Minutes = Minutes
PL.Signed = Signed -- /probe plantest checks the shown money against the plan's

local function Ago(at)
	local s = math.max(0, GetServerTime() - at)
	if s < 3600 then return ("%d min ago"):format(math.floor(s / 60)) end
	if s < DAY then return ("%d h ago"):format(math.floor(s / 3600)) end
	local d = math.floor(s / DAY)
	return d == 1 and "1 day ago" or ("%d days ago"):format(d)
end

local function Font(parent, template, size, color, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
	if size then
		local file, _, flags = fs:GetFont()
		if file then fs:SetFont(file, size, flags) end
	end
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function Box(parent, x, y, w, h)
	local b = CreateFrame("Frame", nil, parent)
	b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
	b:SetSize(w, h)
	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetPoint("TOPLEFT", 2, -2)
	b.bg:SetPoint("BOTTOMRIGHT", -2, 2)
	b.bg:SetColorTexture(0.05, 0.04, 0.03, 0.55)
	D.Nine(b, "profession-page-box", 6, 12, "BORDER")
	return b
end
PL.Box = Box

local function Button(parent, text, w)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, 22)
	b:SetText(text)
	b:HookScript("OnClick", function() Play("IG_MAINMENU_OPTION") end)
	return b
end
PL.Button = Button

local function Tip(owner, fill)
	owner:SetScript("OnEnter", Guard(function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		fill(GameTooltip, self)
		GameTooltip:Show()
	end))
	owner:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
end
PL.Tip = Tip

local function Radio(parent, label, onClick)
	local r = CreateFrame("CheckButton", nil, parent, "UIRadioButtonTemplate")
	r:SetSize(16, 16)
	r.label = Font(parent, "GameFontHighlightSmall", nil, C("HIGHLIGHT"))
	r.label:SetPoint("LEFT", r, "RIGHT", 2, 0)
	r.label:SetText(label)
	r:SetScript("OnClick", Guard(function(self)
		Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
		onClick(self)
	end))
	r:SetHitRectInsets(0, -(r.label:GetStringWidth() + 4), 0, 0)
	return r
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local function SavePoint(self)
	local point, _, relPoint, x, y = self:GetPoint(1)
	local db = P.DB()
	if db and point then db.plannerPoint = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) } end
end

-- Docked beside the Auction House where the user put it (report 2026-12-01: left edge 10 right of the AH, top 18 over
-- it, level with the tabs above the AH), in UIParent's space from the AH's own place: any resolution and UI scale.
local DOCK_X, DOCK_Y = 10, 18
local function DockPoint()
	local ah = AuctionHouseFrame
	if not (ah and ah:IsShown() and ah:GetRight() and ah:GetTop()) then return nil end
	local scale = ah:GetEffectiveScale() / frame:GetEffectiveScale()
	local x, y = ah:GetRight() * scale + DOCK_X, ah:GetTop() * scale + DOCK_Y
	-- kept on the screen (a small screen: as far right as it fits)
	local w, h = UIParent:GetWidth() * UIParent:GetEffectiveScale() / frame:GetEffectiveScale(), UIParent:GetHeight() * UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
	x = math.max(0, math.min(x, w - W))
	y = math.max(H, math.min(y, h))
	return x, y
end

-- Glide to the dock (the user 2026-12-01: "..."); at once in combat.
function PL.Dock(animate)
	if not frame then return end
	local x, y = DockPoint()
	if not x then return end
	frame.docked = true
	local fromX, fromY = frame:GetLeft(), frame:GetTop()
	local function Put(px, py)
		frame:ClearAllPoints()
		-- (offsets are in the frame's own units, as GetLeft / GetTop and DockPoint)
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
	end
	if not (animate and fromX and fromY and frame:IsShown()) or InCombat() then Put(x, y) return end
	Motion.Run(frame, "dock", 0.25, 0, function(t) Put(fromX + (x - fromX) * t, fromY + (y - fromY) * t) end, function() Put(x, y) end)
end

local function DraggedTo()
	local db = P.DB()
	return db and type(db.plannerPoint) == "table" and db.plannerPoint or nil
end

local function Place()
	if DockPoint() then frame:ClearAllPoints() PL.Dock(false) return end
	frame.docked = false
	if ns.PanelSlots.Place(frame) then return end -- in its panel slot (never dragged)
	frame:ClearAllPoints()
	local p = DraggedTo()
	if p then frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40) end
end

local BuildChoose, BuildPlan, DrawChoose, DrawPlan

local function Build()
	if frame then return frame end
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIPlanner", UIParent, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then return nil end
	frame = f
	if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
	f:SetSize(W, H)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:SetFrameStrata("HIGH")
	f:Hide()
	if f.SetTitle then pcall(f.SetTitle, f, "Level a profession") end
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIPlanner") end
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) if not InCombat() then self:StartMoving() end end)
	f:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		self.docked = false
		SavePoint(self)
	end))
	-- the portrait, then the border (NineSlice, level 500 in the template) over its edge, our pages above both
	-- (as the Recipes window does): no button of ours under the metal edge
	local function Layer()
		local base = ns.Plain(f:GetFrameLevel(), "number") or 1
		-- (the portrait under the border, its ring over the icon's edge as in Blizzard's windows: reports
		-- 20261208-105519/105537, the icon lay over its ring)
		local pc = f.PortraitContainer
		if type(pc) == "table" and pc.SetFrameLevel then pc:SetFrameLevel(base + 1) end
		if type(f.NineSlice) == "table" and f.NineSlice.SetFrameLevel then f.NineSlice:SetFrameLevel(base + 2) end
		if f.choose then f.choose:SetFrameLevel(base + 3) end
		if f.plan then f.plan:SetFrameLevel(base + 3) end
	end
	f.Layer = Layer
	f:SetScript("OnShow", function() Layer() Play("IG_CHARACTER_INFO_OPEN") end)
	f:SetScript("OnHide", function()
		Play("IG_CHARACTER_INFO_CLOSE")
		if PL.options then PL.options:Hide() end
	end)
	-- A panel beside Blizzard's windows (report 20261215-030734: "..."), after the scripts above (its hooks would go with a later SetScript). Beside the Auction House it keeps
	-- its own place (PL.Dock).
	ns.PanelSlots.Add(f, {
		key = "planner",
		managed = function() return not (f.docked or DraggedTo() or DockPoint()) end,
		forget = function()
			local db = P.DB()
			if not db then return false end
			db.plannerPoint = nil
		end,
	})
	if f.Inset then
		f.Inset:ClearAllPoints()
		f.Inset:SetPoint("TOPLEFT", 10, -INSET_Y)
		f.Inset:SetPoint("BOTTOMRIGHT", -10, 10)
	end
	-- Blizzard's professions page behind the boxes, as the Recipes window has it: the page box art is drawn for it and
	-- looks bare on the plain inset (the user 2026-12-01: "...")
	f.page = f:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.page:SetPoint("TOPLEFT", 3, -21)
	f.page:SetPoint("BOTTOMRIGHT", -3, 3)
	if not L.SetAtlasOr(f.page, "profession-background-template2", 0.08, 0.07, 0.06, 1) then f.page:SetAlpha(1) else f.page:SetAlpha(0.9) end
	f.choose = CreateFrame("Frame", nil, f)
	f.choose:SetAllPoints()
	f.plan = CreateFrame("Frame", nil, f)
	f.plan:SetAllPoints()
	BuildChoose(f.choose)
	BuildPlan(f.plan)
	Layer()
	-- the AH opening while the window shows: glide beside it (the next frame, once the AH has its place)
	f:RegisterEvent("AUCTION_HOUSE_SHOW")
	f:RegisterEvent("AUCTION_HOUSE_CLOSED")
	f:RegisterEvent("SKILL_LINES_CHANGED")
	f:SetScript("OnEvent", Guard(function(self, event)
		if not self:IsShown() then return end
		if event == "SKILL_LINES_CHANGED" then
			-- a profession learned or unlearned: Choose fades the cards that changed; Plan shows the new skill
			if page == "choose" then PL.ChooseChanged()
			elseif shown.line then shown.prof = PL.Profession(shown.line) or shown.prof PL.DrawHead() PL.DrawSteps() end
			return
		end
		PL.ScanTick() -- the Scan button follows the Auction House
		if event == "AUCTION_HOUSE_SHOW" then C_Timer.After(0, Guard(function() PL.Dock(true) end)) end
	end))
	-- an AH scan that ends redraws the plan's scan line and recalculates a shown plan
	if ns.AuctionScan and ns.AuctionScan.onDone then
		ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = function()
			PL.ahLeft = {} -- the new scan knows better than the route's old searches
			if frame:IsShown() and page == "plan" then PL.Recalculate() end
		end
	end
	return f
end

local function SetPortrait(line)
	if not frame then return end
	local icon = line and Icon(line) or "Interface\\Icons\\INV_Misc_Book_09"
	if frame.SetPortraitToAsset then pcall(frame.SetPortraitToAsset, frame, icon)
	elseif frame.PortraitContainer and frame.PortraitContainer.portrait then frame.PortraitContainer.portrait:SetTexture(icon) end
end

--------------------------------------------------------------------------------
-- Choose
--------------------------------------------------------------------------------

local ORDER = { 171, 164, 333, 202, 165, 197, 185, 129, 186, 182, 393, 356 }
-- Cooking, First Aid, Fishing, Archaeology: learned beside the two main professions
local SECONDARY = { [185] = true, [129] = true, [356] = true, [794] = true }

-- A main profession slot is free (the user 2026-12-05, report 010155: "..."): fewer than two main professions learned. Only the cards' professions count:
-- Forever lists a rogue's Poisons (line 40) among GetProfessions too (report 013659: "I don't have two professions" -
-- Leatherworking + Poisons shut every card).
local MAIN = {}
for _, line in ipairs(ORDER) do if not SECONDARY[line] then MAIN[line] = true end end
function PL.FreeSlot()
	local n = 0
	for _, prof in ipairs(P.MyProfessions()) do if MAIN[prof.line] then n = n + 1 end end
	return n < 2
end
-- A main profession not learned, and no slot for it: one has to be unlearned first.
function PL.NeedsSlot(line)
	return MAIN[line] == true and not P.MyProfession(line) and not PL.FreeSlot()
end

function BuildChoose(c)
	c.head = Font(c, "GameFontNormal", 12, C("NORMAL"))
	c.head:SetPoint("TOPLEFT", frame, "TOPLEFT", 62, -(TOP_Y + 5))
	c.head:SetText("Choose your profession")
	c.cards = {}
	for i = 1, #ORDER do
		local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
		local card = CreateFrame("Button", nil, c)
		card:SetSize(CARD_W, CARD_H)
		card:SetPoint("TOPLEFT", frame, "TOPLEFT", 20 + col * (CARD_W + 8), -(INSET_Y + 10 + row * CARD_PITCH))
		card.art = card:CreateTexture(nil, "BACKGROUND")
		card.art:SetPoint("TOPLEFT", 3, -3)
		card.art:SetPoint("BOTTOMRIGHT", -3, 3)
		card.art:SetAlpha(0.55)
		D.Nine(card, "profession-page-box", 6, 12, "BORDER")
		card.active = card:CreateTexture(nil, "ARTWORK", nil, 1)
		card.active:SetAllPoints()
		Atlas(card.active, "professions_recipe_active")
		card.active:Hide()
		card.hover = card:CreateTexture(nil, "HIGHLIGHT")
		card.hover:SetAllPoints()
		Atlas(card.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
		card.icon = card:CreateTexture(nil, "ARTWORK", nil, 2)
		card.icon:SetSize(32, 32)
		card.icon:SetPoint("TOPLEFT", 8, -8)
		card.name = Font(card, "GameFontNormal", 13, C("NORMAL"))
		card.name:SetPoint("LEFT", card, "TOPLEFT", 48, -20)
		card.skill = Font(card, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
		card.skill:SetPoint("LEFT", card, "TOPLEFT", 8, -50)
		card.status = Font(card, "GameFontHighlightSmall", 10, C("GREEN"), "RIGHT")
		card.status:SetPoint("RIGHT", card, "TOPRIGHT", -8, -50)
		card.leave = CreateFrame("Button", nil, card, "UIPanelCloseButton")
		card.leave:SetSize(18, 18)
		card.leave:SetPoint("TOPRIGHT", -2, -2)
		Tip(card.leave, function(tt) tt:SetText("Leave route") end)
		card.leave:SetScript("OnClick", Guard(function()
			Play("IG_MAINMENU_OPTION")
			PL.Leave()
		end))
		card:SetScript("OnClick", Guard(function(self)
			if InCombat() or not self.line or self.disabled then return end
			Play("IG_MAINMENU_OPTION")
			local run = PL.Run()
			if run and run.line == self.line then
				frame:Hide()
				if ns.PlannerRun then ns.PlannerRun.Show(true) end
				return
			end
			PL.OpenPlan(self.line, self)
		end))
		card.fade = card:CreateAnimationGroup()
		card.fade.alpha = card.fade:CreateAnimation("Alpha")
		card.fade:SetToFinalAlpha(true)
		Tip(card, function(tt, self)
			tt:SetText(self.nameText or "", C("NORMAL")[1], C("NORMAL")[2], C("NORMAL")[3])
			if self.why then tt:AddLine(self.why, 1, 1, 1, true) end
		end)
		c.cards[i] = card
	end
end

-- The cards in order (learned first, then ORDER's order): { line, info, mine, needsSlot, sig }. sig: what the card
-- shows, so a change of professions finds the cards that changed (PL.ChooseChanged).
local function ChooseList()
	local list = {}
	for i, line in ipairs(ORDER) do
		local info = P.LineInfo(line)
		if info then
			local mine = P.MyProfession(line)
			-- not learned: open - its route starts at the trainer (Apprentice), or with unlearning another one. A gathering
			-- one too (report 20261205-014828: "..."): its route is the trainer alone
			local needsSlot = PL.NeedsSlot(line)
			list[#list + 1] = { line = line, info = info, mine = mine, needsSlot = needsSlot, order = i,
				sig = ("%d:%s:%s"):format(line, mine and ((mine.skill or 0) .. "/" .. (mine.cap or 0)) or "-", tostring(needsSlot)) }
		end
	end
	table.sort(list, function(a, b)
		if (a.mine ~= nil) ~= (b.mine ~= nil) then return a.mine ~= nil end
		return a.order < b.order
	end)
	return list
end

local function Fade(card, from, to, seconds, done)
	card.fade:Stop()
	card.fade.alpha:SetFromAlpha(from)
	card.fade.alpha:SetToAlpha(to)
	card.fade.alpha:SetDuration(seconds)
	card.fade:SetScript("OnFinished", done)
	card:SetAlpha(from)
	card.fade:Play()
end

-- Professions learned or unlearned while Choose shows (the user 2026-12-05: "..."): the cards that change fade out, the page is drawn anew, they fade in.
PL.FADE_OUT, PL.FADE_IN = 0.2, 0.35
function PL.ChooseChanged()
	if not (frame and frame:IsShown() and page == "choose") then return end
	local list = ChooseList()
	local changed = {}
	for i, card in ipairs(frame.choose.cards) do
		local e = list[i]
		if (e and e.sig) ~= card.sig then changed[#changed + 1] = card end
	end
	if #changed == 0 then return end
	local left = #changed
	for _, card in ipairs(changed) do
		Fade(card, card:IsShown() and 1 or 0, 0, PL.FADE_OUT, Guard(function()
			left = left - 1
			if left > 0 then return end
			DrawChoose()
			for _, c in ipairs(changed) do if c:IsShown() then Fade(c, 0, 1, PL.FADE_IN) else c:SetAlpha(1) end end
		end))
	end
end

function DrawChoose()
	local c = frame.choose
	local run = PL.Run()
	local list = ChooseList()
	for i, card in ipairs(c.cards) do
		local e = list[i]
		card.sig = e and e.sig or nil
		if not e then card:Hide() else
			card:Show()
			card.line, card.nameText = e.line, e.info.name
			card.icon:SetTexture(Icon(e.line))
			card.name:SetText(e.info.name)
			local kit = D.CardAtlas(e.info)
			if kit then card.art:SetAtlas(kit) card.art:Show() else card.art:Hide() end
			local hasRun = run and run.line == e.line
			card.active:SetShown(hasRun and true or false)
			card.leave:SetShown(hasRun and true or false)
			card.disabled, card.why = false, nil
			if not e.mine then
				card.why = e.needsSlot and "Not learned, and you have two professions. Look at the cost here; a route starts with unlearning one."
					or e.info.gathering and "Not learned. The route takes you to a trainer; the skill then comes from gathering."
					or "Not learned. The route starts at a trainer."
				card.icon:SetDesaturated(false)
				local n = C("NORMAL")
				card.name:SetTextColor(n[1], n[2], n[3])
				local g = C("DISABLED")
				card.skill:SetText("Not learned")
				card.skill:SetTextColor(g[1], g[2], g[3])
				card.status:SetText(hasRun and ("Route %d / %d - resume"):format(run.cur or 1, #run.steps) or e.needsSlot and "See cost" or "Learn")
			else
				card.icon:SetDesaturated(false)
				local n = C("NORMAL")
				card.name:SetTextColor(n[1], n[2], n[3])
				local h = C("HIGHLIGHT")
				card.skill:SetTextColor(h[1], h[2], h[3])
				card.skill:SetText(("%d / %d"):format(e.mine.skill or 0, e.mine.cap or 0))
				if e.info.gathering then
					card.disabled, card.why = true, "A gathering profession: skill comes from gathering, there is nothing to craft."
				end
				if hasRun then
					local craftSteps = 0
					for _ in ipairs(run.steps) do craftSteps = craftSteps + 1 end
					card.status:SetText(("Route %d / %d - resume"):format(run.cur or 1, craftSteps))
				else card.status:SetText("") end
			end
			if not card.fade:IsPlaying() then card:SetAlpha(1) end
		end
	end
end

--------------------------------------------------------------------------------
-- Plan
--------------------------------------------------------------------------------

local function StepRow(parent, i)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(LIST.w - 12, ROW_H)
	row:SetPoint("TOPLEFT", 0, -((i - 1) * ROW_PITCH))
	D.Nine(row, "profession-page-box", 6, 12, "BORDER")
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetPoint("TOPLEFT", 2, -2)
	row.bg:SetPoint("BOTTOMRIGHT", -2, 2)
	row.bg:SetColorTexture(0.05, 0.04, 0.03, 0.55)
	row.active = row:CreateTexture(nil, "ARTWORK")
	row.active:SetAllPoints()
	Atlas(row.active, "professions_recipe_active")
	row.active:Hide()
	row.range = Font(row, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "CENTER")
	row.range:SetPoint("CENTER", row, "LEFT", 29, 0)
	row.range:SetWidth(54)
	row.rule = row:CreateTexture(nil, "ARTWORK")
	row.rule:SetColorTexture(0.6, 0.48, 0.25, 0.5)
	row.rule:SetSize(1, ROW_H - 12)
	row.rule:SetPoint("LEFT", 56, 0)
	row.icon = row:CreateTexture(nil, "ARTWORK", nil, 2)
	row.icon:SetSize(26, 26)
	row.icon:SetPoint("LEFT", 62, 0)
	row.name = Font(row, "GameFontNormal", 12, C("NORMAL"))
	row.name:SetPoint("LEFT", row, "TOPLEFT", 94, -11)
	row.line2 = Font(row, "GameFontHighlightSmall", 10, C("HIGHLIGHT"))
	row.line2:SetPoint("LEFT", row, "TOPLEFT", 94, -25)
	row.cost = Font(row, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "RIGHT")
	row.cost:SetPoint("RIGHT", row, "RIGHT", -10, 0)
	row.name:SetPoint("RIGHT", row.cost, "LEFT", -8, 0)
	row.line2:SetPoint("RIGHT", row.cost, "LEFT", -8, 0)
	row:EnableMouse(true)
	Tip(row, function(tt, self) if self.fill then self.fill(tt) else tt:Hide() end end)
	-- Shift-click (the chat-link click): the row's item the way Blizzard's own item buttons do it (ChatEdit_InsertLink:
	-- into an open chat line, else into the Auction House's search box - AuctionHouseFrame:SetSearchText, Blizzard's
	-- ChatFrameUtilOverrides.lua). With the AH open the box gets the focus: Enter searches. Our code never starts the AH
	-- search itself (SearchHistory.lua: StartSearch from addon code taints the AH). The user 2026-12-02: "...".
	row:SetScript("OnMouseUp", Guard(function(self, button)
		if button ~= "LeftButton" or not (IsModifiedClick and IsModifiedClick("CHATLINK")) or not self.item then return end
		local link = select(2, C_Item.GetItemInfo(self.item))
		if not link or not ChatEdit_InsertLink then return end
		ChatEdit_InsertLink(link)
		local ahf = _G.AuctionHouseFrame
		local box = ahf and ahf:IsVisible() and ahf.SearchBar and ahf.SearchBar.SearchBox
		if box and not (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()) then box:SetFocus() end
	end))
	return row
end

local function Ledger(parent)
	local box = Box(parent, LEDGER.x, LEDGER.y, LEDGER.w, LEDGER.h)
	box.cols = {}
	local labels = { "Materials", "Sales", "Trainer", "Time", "Total" }
	local icons = { "Interface\\Icons\\INV_Misc_Bag_10", "Interface\\Icons\\INV_Misc_Coin_02", "Interface\\Icons\\INV_Misc_Book_11",
		"Interface\\Icons\\INV_Misc_PocketWatch_01", "Interface\\Icons\\INV_Misc_Coin_01" }
	local x = 4
	for i, w in ipairs(LEDGER_COLS) do
		local col = CreateFrame("Frame", nil, box)
		col:SetSize(w, LEDGER.h)
		col:SetPoint("TOPLEFT", x, 0)
		x = x + w
		col.icon = col:CreateTexture(nil, "ARTWORK")
		col.icon:SetSize(13, 13)
		col.icon:SetPoint("TOPLEFT", 8, -10)
		col.icon:SetTexture(icons[i])
		col.label = Font(col, "GameFontNormalSmall", 10, C("NORMAL"))
		col.label:SetPoint("LEFT", col.icon, "RIGHT", 3, 0)
		col.label:SetText(labels[i])
		col.value = Font(col, "GameFontHighlight", 12, C("HIGHLIGHT"))
		col.value:SetPoint("TOPLEFT", 8, -28)
		col.value:SetWidth(w - 10)
		-- the Total's second line: the other way to sell ("AH -24g" under a vendor total; the user 2026-12-05, both
		-- totals at once)
		if i == #LEDGER_COLS then
			col.sub = Font(col, "GameFontHighlightSmall", 10, C("DISABLED"))
			col.sub:SetPoint("TOPLEFT", 8, -44)
			col.sub:SetWidth(w - 10)
		end
		box.cols[i] = col
	end
	box.note = Font(box, "GameFontHighlightSmall", 11, C("ORANGE"), "CENTER")
	box.note:SetPoint("CENTER")
	box.note:SetWidth(LEDGER.w - 20)
	box.note:SetWordWrap(true)
	box.note:Hide()
	return box
end

function BuildPlan(p)
	p.back = Button(p, "Professions", 110)
	p.back:SetPoint("TOPLEFT", frame, "TOPLEFT", 62, -TOP_Y)
	p.back:SetScript("OnClick", Guard(function()
		if InCombat() then return end
		PL.ShowPage("choose")
	end))
	p.scan = Button(p, "Scan", 64)
	p.scan:SetPoint("TOPLEFT", frame, "TOPLEFT", W - 80, -TOP_Y)
	p.scan:SetScript("OnClick", Guard(function()
		if not (ns.AuctionScan and ns.AuctionScan.Start) then return end
		local ok, why = ns.AuctionScan.Start()
		if not ok and why then p.scanLine:SetText(why:sub(1, 1):upper() .. why:sub(2)) end
		PL.ScanTick()
	end))
	Tip(p.scan, function(tt)
		tt:SetText("Scan the Auction House")
		tt:AddLine("The route buys at the prices of your last scan.", 1, 1, 1, true)
		if p.scan.why then tt:AddLine(p.scan.why, 1, 0.82, 0, true) end
	end)
	p.scanLine = Font(p, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "RIGHT")
	p.scanLine:SetPoint("RIGHT", p.scan, "LEFT", -8, 0)
	p.scanLine:SetPoint("LEFT", p.back, "RIGHT", 8, 0)

	-- header box
	local head = Box(p, HEAD.x, HEAD.y, HEAD.w, HEAD.h)
	p.head = head
	head.icon = head:CreateTexture(nil, "ARTWORK")
	head.icon:SetSize(44, 44)
	head.icon:SetPoint("LEFT", 10, 0)
	head.name = Font(head, "GameFontNormalLarge", 16, C("NORMAL"))
	head.name:SetPoint("LEFT", head, "TOPLEFT", 62, -20)
	head.cheap = Radio(head, "Cheapest", function() PL.SetOption("prio", "cost") end)
	head.fast = Radio(head, "Fastest", function() PL.SetOption("prio", "fast") end)
	Tip(head.cheap, function(tt) tt:SetText("Cheapest") tt:AddLine("The lowest gold to your target. A few silver more where that saves a walk.", 1, 1, 1, true) tt:AddLine("When the fastest route costs less and takes less time, that route is shown.", 1, 1, 1, true) end)
	Tip(head.fast, function(tt) tt:SetText("Fastest") tt:AddLine("The least time, errands counted. A minute is worth 5 gold.", 1, 1, 1, true) end)
	head.gear = CreateFrame("Button", nil, head)
	head.gear:SetSize(24, 24)
	head.gear:SetPoint("RIGHT", head, "TOPRIGHT", -8, -20)
	head.gear.tex = head.gear:CreateTexture(nil, "ARTWORK")
	head.gear.tex:SetAllPoints()
	Atlas(head.gear.tex, "Options_Gear", 1, 1, 1, 1)
	if not head.gear.tex:GetAtlas() then head.gear.tex:SetTexture("Interface\\Buttons\\UI-OptionsButton") end
	head.gear.hl = head.gear:CreateTexture(nil, "HIGHLIGHT")
	head.gear.hl:SetAllPoints()
	head.gear.hl:SetTexture("Interface\\Buttons\\UI-Common-MouseHilight")
	head.gear.hl:SetBlendMode("ADD")
	head.gear:SetScript("OnClick", Guard(function(self) PL.ToggleOptions(self) end))
	Tip(head.gear, function(tt) tt:SetText("Route options") end)
	head.cheap:SetPoint("LEFT", head.name, "RIGHT", 12, 0)
	head.fast:SetPoint("LEFT", head.cheap.label, "RIGHT", 10, 0)
	head.skill = Font(head, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
	head.skill:SetPoint("LEFT", head, "TOPLEFT", 62, -44)
	head.toLabel = Font(head, "GameFontNormalSmall", 11, C("NORMAL"))
	head.toLabel:SetPoint("LEFT", head.skill, "RIGHT", 10, 0)
	head.toLabel:SetText("Target")
	head.target = CreateFrame("EditBox", nil, head, "InputBoxTemplate")
	head.target:SetSize(38, 18)
	head.target:SetPoint("LEFT", head.toLabel, "RIGHT", 10, 0)
	head.target:SetAutoFocus(false)
	head.target:SetNumeric(true)
	head.target:SetMaxLetters(3)
	head.target:SetScript("OnEnterPressed", Guard(function(self)
		self:ClearFocus()
		PL.Recalculate(true)
	end))
	head.target:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	-- no Calculate button: leaving the box with another number recalculates
	head.target:SetScript("OnEditFocusLost", Guard(function(self)
		local typed = tonumber(self:GetText() or "")
		if typed and typed ~= shown.target then PL.Recalculate(true) end
	end))
	head.targetText = Font(head, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
	head.targetText:SetPoint("LEFT", head.toLabel, "RIGHT", 8, 0)
	head.sellLabel = Font(head, "GameFontNormalSmall", 11, C("NORMAL"))
	head.sellLabel:SetPoint("LEFT", head, "TOPLEFT", 270, -44)
	head.sellLabel:SetText("Sell")
	head.vendor = Radio(head, "Vendor", function() PL.SetOption("sell", "vendor") end)
	head.vendor:SetPoint("LEFT", head.sellLabel, "RIGHT", 8, 0)
	head.ah = Radio(head, "AH", function() PL.SetOption("sell", "ah") end)
	head.ah:SetPoint("LEFT", head.vendor.label, "RIGHT", 10, 0)
	Tip(head.vendor, function(tt) tt:SetText("Sell at a vendor") tt:AddLine("What you craft is counted at the vendor's price.", 1, 1, 1, true) end)
	Tip(head.ah, function(tt) tt:SetText("Sell on the Auction House") tt:AddLine("What you craft is counted at your last scan's price, after the 5% cut.", 1, 1, 1, true) end)

	p.ledger = Ledger(p)

	-- the step list (mouse wheel scrolls by a row)
	local list = CreateFrame("Frame", nil, p)
	list:SetPoint("TOPLEFT", frame, "TOPLEFT", LIST.x, -LIST.y)
	list:SetSize(LIST.w, LIST.h)
	list:SetClipsChildren(true)
	list:EnableMouseWheel(true)
	list.offset = 0
	list.rows = {}
	for i = 1, math.ceil(LIST.h / ROW_PITCH) + 1 do list.rows[i] = StepRow(list, i) end
	list:SetScript("OnMouseWheel", Guard(function(self, delta)
		local max = math.max(0, (self.count or 0) - math.floor(LIST.h / ROW_PITCH))
		self.offset = math.min(max, math.max(0, self.offset - delta))
		PL.DrawSteps()
	end))
	list.bar = list:CreateTexture(nil, "OVERLAY")
	list.bar:SetColorTexture(0.6, 0.48, 0.25, 0.7)
	list.bar:SetWidth(4)
	list.empty = Font(list, "GameFontDisable", 12, C("DISABLED"), "CENTER")
	list.empty:SetPoint("TOP", 0, -60)
	list.empty:SetWidth(LIST.w - 40)
	list.empty:SetWordWrap(true)
	p.list = list

	-- footer
	p.start = Button(p, "Start route", 140)
	p.start:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -FOOT_Y)
	-- old prices: the button scans first and the window stays (the user 2026-12-05, report 030009: "...")
	p.start:SetScript("OnClick", Guard(function(self)
		if self.mode == "scan" then
			local ok, why = ns.AuctionScan.Start()
			if not ok and why then p.scanLine:SetText(why:sub(1, 1):upper() .. why:sub(2)) end
			PL.ScanTick()
			return
		end
		PL.Start()
	end))
	p.start:SetMotionScriptsWhileDisabled(true)
	Tip(p.start, function(tt, self)
		tt:SetText(self:GetText() or "")
		if self.why then tt:AddLine(self.why, 1, 1, 1, true) end
	end)
	p.count = Font(p, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "RIGHT")
	p.count:SetPoint("RIGHT", frame, "TOPRIGHT", -20, -(FOOT_Y + 11))
	p.stop = CreateFrame("Button", nil, p)
	p.stop:SetHeight(22)
	p.stop:SetPoint("LEFT", p.start, "RIGHT", 10, 0)
	p.stop:SetPoint("RIGHT", p.count, "LEFT", -10, 0)
	p.stop.text = Font(p.stop, "GameFontHighlightSmall", 11, C("ORANGE"))
	p.stop.text:SetPoint("LEFT")
	p.stop.text:SetPoint("RIGHT")
	p.stop:SetScript("OnClick", Guard(function(self)
		if not self.at then return end
		Play("IG_MAINMENU_OPTION")
		frame.plan.head.target:SetText(tostring(self.at))
		PL.Recalculate(true)
	end))
	Tip(p.stop, function(tt, self)
		if self.alts then
			tt:SetText(options.altsMail and "Mail from your alts" or "On your alts")
			tt:AddLine(options.altsMail and "The route counts on these: mail them to this character." or "The route buys these too. Tick \"I will mail my alts' items\" and it will not:", 1, 1, 1, true)
			for _, alt in ipairs(self.alts.alts) do
				local color = alt.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[alt.class]
				tt:AddLine(" ")
				tt:AddLine(alt.name, color and color.r or 1, color and color.g or 0.82, color and color.b or 0)
				for _, item in ipairs(alt.items) do
					local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item[1])
					local name = S.ItemName and S.ItemName(item[1]) or tostring(item[1])
					tt:AddDoubleLine((icon and ("|T" .. icon .. ":14|t ") or "") .. name, tostring(item[2]), 1, 1, 1, 1, 1, 1)
				end
			end
			tt:AddLine(" ")
			tt:AddLine("Route options: I will mail my alts' items", C("DISABLED")[1], C("DISABLED")[2], C("DISABLED")[3])
			return
		end
		if self.green then
			tt:SetText("Green points")
			tt:AddLine("At these skills no orange or yellow recipe gives a point, so a green one is used. A green craft does not always give a point.", 1, 1, 1, true)
			return
		end
		tt:SetText("The last points are expensive")
		tt:AddLine(("Stopping at %d saves %s."):format(self.at or 0, P.CoinShort(self.saves or 0)), 1, 1, 1, true)
		tt:AddLine("Click: set the target to " .. tostring(self.at or ""), C("GREEN")[1], C("GREEN")[2], C("GREEN")[3])
	end)
end

-- Prices are fresh for as long as the game keeps a new full scan from being made (15 minutes; Scan.lua THROTTLE): past
-- that, a route started now begins with a scan (the user 2026-12-05, report 015024: "...").
PL.FRESH = 900
local function ScanState()
	local at = PL.LastScan()
	if not at then return "none" end
	if GetServerTime() - at > PL.FRESH then return "old", at end
	return "fresh", at
end
PL.ScanState = ScanState

-- What the plan's main button does now: "start"; "scan" (prices old, a scan can run here); "scanning"; "needah"
-- (prices old, the Auction House closed). The game's 15 minutes running: "start" - no scan can be made, the route
-- asks for one when it can (PlannerRun.lua run.scanFirst).
-- Everything the plan's route needs is in your bags or on its way (report 20261219-023633, the user: "..."):
-- old prices change nothing then.
function PL.HaveAll(line, plan)
	if not (plan and E and E.RouteNeed and PL.Pack) then return false end
	local ok, steps = pcall(PL.Pack, plan)
	if not (ok and type(steps) == "table" and #steps > 0) then return false end
	local okN, need, order = pcall(E.RouteNeed, line, steps, function(st) return ns.PlannerRun and ns.PlannerRun.QuestNeed(line, st) end)
	if not (okN and type(need) == "table") then return false end
	for _, id in ipairs(order or {}) do
		if (need[id] or 0) > PL.Owned(id) then return false end
	end
	return true
end

function PL.StartMode()
	if PL.LearnOnly(shown.line) or ScanState() == "fresh" then return "start" end
	if PL.HaveAll(shown.line, shown.plan) then return "start" end
	local Sc = ns.AuctionScan
	if not (Sc and Sc.Start) then return "start" end
	if Sc.state and Sc.state ~= "idle" then return "scanning" end
	if (Sc.Cooldown and Sc.Cooldown() or 0) > 0 then return "start" end
	if AuctionHouseFrame and AuctionHouseFrame:IsShown() then return "scan" end
	return "needah"
end

-- The Scan button as it is (report 015246: "it looks like I can click scan here but the button doesn't work"): off while
-- a scan runs, while the game's 15 minutes run (the time left on it), and with the Auction House closed.
local function ScanButton(p)
	local Sc = ns.AuctionScan
	local busy = Sc and Sc.state and Sc.state ~= "idle"
	local wait = Sc and Sc.Cooldown and Sc.Cooldown() or 0
	local ah = AuctionHouseFrame and AuctionHouseFrame:IsShown()
	if busy then p.scan:SetText("Scan") p.scan:SetEnabled(false) p.scan.why = "A scan is running."
	elseif wait > 0 then
		p.scan:SetText(("%d:%02d"):format(math.floor(wait / 60), wait % 60))
		p.scan:SetEnabled(false)
		p.scan.why = "The game allows one full scan every 15 minutes."
	elseif not ah then p.scan:SetText("Scan") p.scan:SetEnabled(false) p.scan.why = "Open the Auction House to scan."
	else p.scan:SetText("Scan") p.scan:SetEnabled(true) p.scan.why = nil end
	return wait > 0
end

function PL.ScanTick()
	-- (the window shown: the countdown below re-arms itself once a second and must stop when the window closes)
	if not frame or page ~= "plan" or not frame:IsShown() then return end
	if shown.line then PL.DrawFooter() end -- the main button follows the scan and the Auction House
	local p = frame.plan
	local Sc = ns.AuctionScan
	if Sc and Sc.state and Sc.state ~= "idle" then
		-- (0.99.386, reports 20261204-093703 / 093719: "..." - this line counted rows read, 0 for the whole wait for the list, while the Auction House's own button
		-- counts the wait too. Both read the scan's one answer now: Scan.Progress, and Scan.SaveShare while it saves.)
		if Sc.state == "saving" and Sc.SaveShare then
			p.scanLine:SetText(("Saving %d%%"):format(math.floor(Sc.SaveShare() * 100)))
		else
			local pr = Sc.progress or {}
			local share = Sc.Progress and Sc.Progress() * 100 or (pr.total and pr.total > 0 and 100 * (pr.read or 0) / pr.total) or 0
			p.scanLine:SetText(("Scanning %d%%"):format(math.floor(share)))
		end
		p.scanLine:SetTextColor(C("HIGHLIGHT")[1], C("HIGHLIGHT")[2], C("HIGHLIGHT")[3])
		ScanButton(p)
		C_Timer.After(0.5, Guard(PL.ScanTick))
		return
	end
	local state, at = ScanState()
	local col
	if state == "none" then p.scanLine:SetText("Scan the Auction House first") col = C("ORANGE")
	elseif state == "old" then
		-- short (report 20261205-021843: "..." was cut off); Start says the scan
		p.scanLine:SetText(("Prices %s old"):format((Ago(at):gsub(" ago$", ""))))
		col = YELLOW_FONT_COLOR and { YELLOW_FONT_COLOR:GetRGB() } or { 1, 1, 0 }
	else p.scanLine:SetText("Prices " .. Ago(at)) col = C("GREEN") end
	p.scanLine:SetTextColor(col[1], col[2], col[3])
	-- the button's clock counts down once a second while the page shows
	if ScanButton(p) and not PL.scanTicking then
		PL.scanTicking = true
		C_Timer.After(1, Guard(function() PL.scanTicking = false PL.ScanTick() end))
	end
end

function PL.OpenPlan(line, fromCard)
	local prof = PL.Profession(line)
	if not prof then return end
	shown = { line = line, prof = prof, plan = nil }
	local nxt = P.NextRank(line, prof.cap)
	shown.target = math.min(300, math.max((prof.skill or 0) + 1, prof.cap or 75))
	if (prof.skill or 0) >= (prof.cap or 0) and nxt then shown.target = math.min(300, nxt.cap or shown.target) end
	-- another profession to be given up for it: what the whole way costs is the question
	if PL.NeedsSlot(line) then shown.target = 300 end
	PL.ShowPage("plan", fromCard)
	if PL.LastScan() or PL.LearnOnly(line) then PL.Recalculate() end
end

local LOOK_ONLY = { sounds = true }
function PL.SetOption(key, value)
	if InCombat() then return end
	options[key] = value
	local db = P.DB()
	if db then db.plannerOptions = db.plannerOptions or {} db.plannerOptions[key] = value end
	if LOOK_ONLY[key] then return end -- (sounds: nothing to work out again)
	if ns.PlannerRun and PL.Run() then ns.PlannerRun.OptionChanged() return end
	if page == "plan" then PL.Recalculate() end
	PL.DrawHead()
end

function PL.Options() return options end

function PL.Recalculate(fromButton)
	if not frame or not shown.line or InCombat() then return end
	local head = frame.plan.head
	local typed = tonumber(head.target:GetText() or "")
	if typed then shown.target = math.max(1, math.min(300, typed)) end
	shown.prof = PL.Profession(shown.line)
	local learnOnly = PL.LearnOnly(shown.line)
	if learnOnly then
		shown.target, shown.plan = 1, learnOnly
		PL.DrawPlan(fromButton)
		return
	end
	if ScanState() == "none" then
		shown.plan = nil
		PL.DrawPlan()
		return
	end
	local from = math.max(1, shown.prof.skill or 1) -- not learned yet: learning it gives 1
	if shown.target <= from then
		shown.plan = { steps = {}, totals = { materials = 0, sales = 0, trainer = 0, seconds = 0, net = 0 }, reached = from }
	else
		local line = shown.line
		frame.plan.ledger.note:SetText("Calculating...")
		frame.plan.ledger.note:Show()
		for _, col in ipairs(frame.plan.ledger.cols) do col:Hide() end
		PL.CalculateAsync(line, from, shown.target, shown.prof.cap, nil, function(plan)
			if shown.line ~= line or not frame then return end
			shown.plan = plan
			PL.DrawPlan(fromButton)
		end)
		return
	end
	PL.DrawPlan(fromButton)
end

function PL.DrawHead()
	if not frame then return end
	local head = frame.plan.head
	local prof = shown.prof
	if not prof then return end
	head.icon:SetTexture(Icon(shown.line))
	head.name:SetText(prof.name)
	head.cheap:SetChecked(options.prio ~= "fast")
	head.fast:SetChecked(options.prio == "fast")
	head.vendor:SetChecked(options.sell ~= "ah")
	head.ah:SetChecked(options.sell == "ah")
	head.skill:SetText(prof.unlearned and "Not learned" or ("%d / %d"):format(prof.skill or 0, prof.cap or 0))
	local running = PL.Run() and PL.Run().line == shown.line
	head.target:SetShown(not running)
	head.targetText:SetShown(running and true or false)
	if running then head.targetText:SetText(tostring(PL.Run().to))
	elseif not head.target:HasFocus() then head.target:SetText(tostring(shown.target or "")) end
end

function PL.DrawLedger()
	local box = frame.plan.ledger
	local plan = shown.plan
	if not plan then
		for _, col in ipairs(box.cols) do col:Hide() end
		-- what is really missing: no scan saved, a calculation that failed (its error), or one still running
		local text
		if not PL.LastScan() then text = "Scan the Auction House first. The route buys at the prices of your last scan."
		elseif PL.calcErr then text = "Could not calculate the route: " .. PL.calcErr:gsub("^.-:%d+: ", ""):sub(1, 120)
		else text = "Calculating..." end
		box.note:SetText(text)
		box.note:Show()
		return
	end
	box.note:Hide()
	local t = plan.totals
	local vals = {
		{ Signed(-(t.materials or 0)) }, { Signed(t.sales or 0) }, { Signed(-(t.trainer or 0)) },
		{ Minutes(t.seconds or 0), C("HIGHLIGHT") }, { Signed(t.net or 0) },
	}
	for i, col in ipairs(box.cols) do
		col:Show()
		local text, color = vals[i][1], vals[i][2]
		col.value:SetText(text)
		col.value:SetTextColor(color[1], color[2], color[3])
		if col.sub then
			local ah = options.sell ~= "ah"
			local other = ah and t.ahNet or t.vendorNet
			col.sub:SetText(other and ((ah and "AH " or "Vendor ") .. (Signed(other))) or "")
		end
	end
end

-- The plan's steps, or a running route's (with done / current).
local function Steps()
	local run = PL.Run()
	if run and run.line == shown.line then return run.steps, run.cur or 1, true end
	if not shown.plan then return nil end
	return PL.Pack(shown.plan), 0, false
end

local function ItemIcon(id)
	if not id then return nil end
	local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
	return icon or 134400
end
PL.ItemIcon = ItemIcon

-- A craft row's second line when the recipe is learned first: "x35  First: Trainer Kray" (the count white, the rest
-- orange); when that is wider than the line: the NPC without its kind, then the count and the kind only, then the
-- learn part alone.
function PL.FitLine2(fs, count, first)
	local o = ns.Hex(C("ORANGE"))
	local kindOnly = first:match("^(First: [^,]-) ") or first
	local tries = {
		count .. "  " .. o .. first .. "|r",
		count .. "  " .. o .. (first:gsub("^First: %a+ ", "First: ")) .. "|r",
		count .. "  " .. o .. kindOnly .. "|r",
		o .. first .. "|r",
	}
	local room = fs:GetWidth() or 0
	for _, text in ipairs(tries) do
		fs:SetText(text)
		local need = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0
		if room <= 0 or need <= room then return text end
	end
	return tries[#tries]
end

-- A step's second line and its tooltip filler.
function PL.StepText(line, st, prof)
	if st.kind == "train" then
		local state = S.RankState({ line = line, skill = st.at, cap = st.at })
		local trainer = state and state.trainers and state.trainers[1]
		local book
		if not trainer and ns.PlannerRun and ns.PlannerRun.SpecialRank then trainer, book = ns.PlannerRun.SpecialRank(line, st.name) end
		if book then return "Read " .. (S.ItemName and S.ItemName(book) or "its book"), nil end
		return trainer and (trainer.name .. (trainer.zone and (", " .. trainer.zone) or "")) or "A trainer", nil
	end
	local parts = { ("x%d"):format(st.crafts or 0), Minutes(st.seconds or 0) }
	local station = PL.Station({ spell = st.spell, out = st.out })
	if station then parts[#parts + 1] = "at a " .. station end
	local first, firstLong
	if (st.learn or 0) > 0 or not Known(st.spell) then
		local recipe = P.Recipe(st.spell)
		local how = recipe and not Known(st.spell) and PL.LearnOption(recipe)
		if how then
			-- short: the kind and the NPC (plantest 2026-12-01: zone and price ran out of the row); the tooltip has all
			if how.kind == "ah" then
				-- how many the last scan saw (the user 2026-12-05: "..." - is the price one to trust)
				local _, _, _, units = S.AuctionPrice(recipe.recipeItem)
				first = units and ("First: AH, %d for sale"):format(units) or "First: Auction House"
				firstLong = "First: buy " .. (S.ItemName and S.ItemName(recipe.recipeItem) or "the recipe") .. " on the Auction House"
					.. (units and (" (%d for sale at your last scan)"):format(units) or "")
			else
				first = "First: " .. ((S.KIND_LABEL and S.KIND_LABEL[how.kind]) or "Learn") .. " " .. how.npc.name
				firstLong = "First: " .. (S.Text(how.option) or "learn it")
			end
		end
	end
	return table.concat(parts, "  "), first, firstLong
end

function PL.DrawSteps()
	local list = frame.plan.list
	local steps, cur, running = Steps()
	-- no room for this profession: unlearning one is the first row (the route's first errand, not one of its steps)
	local lead = steps and #steps > 0 and PL.NeedsSlot(shown.line) and 1 or 0
	list.count = steps and #steps + lead or 0
	list.empty:SetShown(not steps or #steps == 0)
	if not steps then
		list.empty:SetText("")
	elseif #steps == 0 then
		list.empty:SetText(shown.plan and shown.plan.reached and shown.target and shown.target <= (shown.prof.skill or 0)
			and "You are there already. Type a higher target." or "No route: no recipe can be priced. Scan the Auction House.")
	end
	local visible = math.floor(LIST.h / ROW_PITCH)
	list.offset = math.min(list.offset, math.max(0, list.count - visible))
	for i, row in ipairs(list.rows) do
		local index = i + list.offset - lead
		local st = steps and steps[index]
		if lead == 1 and index == 0 then
			local n, h = C("NORMAL"), C("HIGHLIGHT")
			row:Show()
			row.active:SetShown(running)
			row.range:SetText("")
			row.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
			row.icon:SetDesaturated(false)
			row.name:SetText("Unlearn a profession")
			row.name:SetTextColor(n[1], n[2], n[3])
			row.item = nil
			row.line2:SetText("You have two. Unlearn one in your Professions window")
			row.line2:SetTextColor(h[1], h[2], h[3])
			row.cost:SetText("")
			row.fill = function(tt)
				tt:SetText("Unlearn a profession")
				tt:AddLine("Its skill and recipes are lost. You choose which one; the route goes on by itself when it is done.", 1, 1, 1, true)
			end
		elseif not st then row:Hide() else
			row:Show()
			local done = running and index < cur
			local isCur = running and lead == 0 and index == cur
			row.active:SetShown(isCur)
			local n, h, g = C("NORMAL"), C("HIGHLIGHT"), C("DISABLED")
			if st.kind == "train" then
				row.range:SetText(tostring(st.at))
				row.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_11")
				row.name:SetText("Train " .. (st.name or ""))
				row.item = nil
				local where = PL.StepText(shown.line, st)
				row.line2:SetText(where)
				local text, color = Signed(-(st.cost or 0))
				row.cost:SetText(text)
				row.cost:SetTextColor(color[1], color[2], color[3])
				row.fill = function(tt)
					tt:SetText("Train " .. (st.name or ""))
					tt:AddLine(where, 1, 1, 1)
					if (st.cost or 0) > 0 then tt:AddDoubleLine("Costs", P.CoinShort(st.cost), n[1], n[2], n[3], 1, 1, 1) end
				end
			else
				row.range:SetText(("%d-%d"):format(st.from, st.to))
				row.icon:SetTexture(ItemIcon(st.out))
				-- shift-click: the recipe while it is still to be bought on the AH, else what the step makes
				local recipe0 = P.Recipe(st.spell)
				local how0 = recipe0 and not Known(st.spell) and PL.LearnOption(recipe0)
				row.item = (how0 and how0.kind == "ah" and recipe0.recipeItem) or st.out
				row.name:SetText(st.name or "")
				local text2, first, firstLong = PL.StepText(shown.line, st)
				if first then
					-- the crafts on every row (the user 2026-12-05: how many to make, also on a row that learns first), white
					-- before the orange learn part; shorter when it does not fit, never cut off
					PL.FitLine2(row.line2, ("x%d"):format(st.crafts or 0), first)
					row.line2:SetTextColor(h[1], h[2], h[3])
				else
					row.line2:SetText(text2)
					row.line2:SetTextColor(h[1], h[2], h[3])
				end
				local net = (st.sales or 0) - (st.materials or 0) - (st.learn or 0)
				local text, color = Signed(net)
				row.cost:SetText(text)
				row.cost:SetTextColor(color[1], color[2], color[3])
				row.fill = function(tt)
					tt:SetText(st.name or "", n[1], n[2], n[3])
					tt:AddLine(("Skill %d to %d, about %d crafts"):format(st.from, st.to, st.crafts or 0), 1, 1, 1)
					tt:AddDoubleLine("Materials", P.CoinShort(st.materials or 0), n[1], n[2], n[3], 1, 1, 1)
					if (st.learn or 0) > 0 then tt:AddDoubleLine("Recipe", P.CoinShort(st.learn), n[1], n[2], n[3], 1, 1, 1) end
					tt:AddDoubleLine("Sales", P.CoinShort(st.sales or 0), n[1], n[2], n[3], 1, 1, 1)
					if first then tt:AddLine(firstLong or first, C("ORANGE")[1], C("ORANGE")[2], C("ORANGE")[3], true) end
					for id, m in pairs(st.make or {}) do
						tt:AddLine(((m.line == R.SMELT_LINE) and "Smelt %d %s yourself (cheaper than buying)" or "Make %d %s yourself (cheaper than buying)"):format(m.count, S.ItemName and S.ItemName(id) or tostring(id)), C("GREEN")[1], C("GREEN")[2], C("GREEN")[3], true)
					end
					if st.greenAt then
						local why = st.greenPick and (options.prio == "fast" and "faster than the other recipes there" or "cheaper than the other recipes there") or "no other recipe gives a point there"
						tt:AddLine(("Green from %d: %s"):format(st.greenAt, why), C("GREEN")[1], C("GREEN")[2], C("GREEN")[3], true)
					end
					if st.short then tt:AddLine("The Auction House has too few of a reagent at these prices.", C("ORANGE")[1], C("ORANGE")[2], C("ORANGE")[3], true) end
					if st.expensive then tt:AddLine("Expensive points.", C("ORANGE")[1], C("ORANGE")[2], C("ORANGE")[3], true) end
				end
			end
			local nameColor = done and g or n
			row.name:SetTextColor(nameColor[1], nameColor[2], nameColor[3])
			row.range:SetTextColor((done and g or h)[1], (done and g or h)[2], (done and g or h)[3])
			row.icon:SetDesaturated(done and true or false)
			if done then row.line2:SetText("Done") row.line2:SetTextColor(g[1], g[2], g[3]) end
		end
	end
	if list.count > visible then
		local share = visible / list.count
		local h = math.max(20, LIST.h * share)
		list.bar:SetHeight(h)
		list.bar:ClearAllPoints()
		list.bar:SetPoint("TOPRIGHT", 0, -((LIST.h - h) * list.offset / math.max(1, list.count - visible)))
		list.bar:Show()
	else list.bar:Hide() end
end

local function CountSteps(steps)
	local n = 0
	for _ in ipairs(steps or {}) do n = n + 1 end
	return n
end

function PL.DrawFooter()
	local p = frame.plan
	local run = PL.Run()
	local steps = Steps()
	local runningHere = run and run.line == shown.line
	if runningHere then
		p.start:SetText("Show widget")
		p.start:SetEnabled(true)
	elseif run then
		p.start:SetText("Start route")
		p.start:SetEnabled(false)
		p.start.why = "Another route is running: leave it first."
	else
		local mode = PL.StartMode()
		p.start.mode = mode
		if mode == "scan" then
			p.start:SetText("Scan")
			p.start:SetEnabled(not InCombat())
			p.start.why = "Prices are old: scan, check the route, then start it."
		elseif mode == "scanning" then
			p.start:SetText("Scanning...")
			p.start:SetEnabled(false)
			p.start.why = "The route is worked out again when the scan is saved."
		elseif mode == "needah" then
			p.start:SetText("Scan first")
			p.start:SetEnabled(false)
			p.start.why = "Prices are old. Open the Auction House to scan, then start the route."
		else
			p.start:SetText("Start route")
			p.start:SetEnabled(steps ~= nil and #steps > 0 and not InCombat())
			p.start.why = nil
		end
	end
	p.count:SetText(steps and (CountSteps(steps) .. " steps") or "")
	local plan = shown.plan
	p.stop.green, p.stop.alts = nil, nil
	local send = not runningHere and plan and PL.AltSend(shown.line, steps)
	if not runningHere and plan and plan.stopAt and plan.stopSaves and plan.stopSaves > 0 then
		p.stop.at, p.stop.saves = plan.stopAt, plan.stopSaves
		p.stop.text:SetText(("Stop at %d - save %s"):format(plan.stopAt, P.CoinShort(plan.stopSaves)))
		local o = C("ORANGE")
		p.stop.text:SetTextColor(o[1], o[2], o[3])
		p.stop:Show()
	elseif send and send.total > 0 then
		-- (the user 2026-12-08: suggest mailing over what your alts hold)
		p.stop.at, p.stop.alts = nil, send
		p.stop.text:SetText(("|TInterface\\Icons\\INV_Letter_15:14|t %s: %d item%s"):format(options.altsMail and "Mail from your alts" or "On your alts", send.total, send.total == 1 and "" or "s"))
		local gr = C("GREEN")
		p.stop.text:SetTextColor(gr[1], gr[2], gr[3])
		p.stop:Show()
	elseif not runningHere and plan and plan.greenForced then
		p.stop.at, p.stop.green = nil, true
		p.stop.text:SetText(("%d green point%s - no other recipe there"):format(plan.greenForced, plan.greenForced == 1 and "" or "s"))
		local g = C("DISABLED")
		p.stop.text:SetTextColor(g[1], g[2], g[3])
		p.stop:Show()
	else p.stop:Hide() end
end

function PL.DrawPlan(animate)
	if not frame then return end
	PL.DrawHead()
	PL.DrawLedger()
	PL.DrawSteps()
	PL.DrawFooter()
	PL.ScanTick()
	if animate and not InCombat() then
		local rows = frame.plan.list.rows
		for i = 1, math.min(8, #rows) do
			local row = rows[i]
			if row:IsShown() then
				row:SetAlpha(0)
				Motion.Run(row, "alpha", 0.2, (i - 1) * 0.04, function(t) row:SetAlpha(t) end, function() row:SetAlpha(1) end)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Options panel (gear): tooltip art beside the window
--------------------------------------------------------------------------------

local OPTION_ROWS = {
	{ key = "whole", label = "Buy the whole route now", icon = "Interface\\Icons\\INV_Misc_Bag_10",
		tip = "Ticked: the first Auction House visit buys for every round. Unticked: one round at a time, up to the next rank - stop early and little is left over." },
	{ key = "vendor", label = "Vendor recipes", icon = "Interface\\Icons\\INV_Scroll_03",
		tip = "Recipes a vendor sells somewhere in the world." },
	{ key = "limited", label = "Limited stock", icon = "Interface\\Icons\\INV_Scroll_05",
		tip = "Vendor recipes in limited supply." },
	{ key = "ahRecipes", label = "Recipes from the AH", icon = "Interface\\Icons\\INV_Misc_Coin_02",
		tip = "Recipes for sale on the Auction House, at your last scan's price." },
	{ key = "owned", label = "Use what you own", icon = "Interface\\Icons\\INV_Misc_Bag_08",
		tip = "Bags, bank and your last mailbox visit are used before anything is bought. What you own counts at what it would sell for (as Sell says), not as free." },
	{ key = "altsMail", label = "I will mail my alts' items", icon = "Interface\\Icons\\INV_Letter_15",
		tip = "Ticked: what your other characters on this realm hold is left off the shopping list, and the plan says what to mail over. Unticked: the route buys it." },
	{ key = "stations", label = "Station crafts", icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
		tip = "Crafts made at a Tanning Rack, a Loom, a Fermenter or another camp station. Tick it when you have the station." },
	{ key = "trips", label = "Skip small trips", icon = "Interface\\Icons\\INV_Misc_Map_01",
		tip = "Ticked: a trip to another zone has to save 5 gold. Unticked: 1 gold, for the time it takes." },
	{ key = "sounds", label = "Sounds", icon = "Interface\\Icons\\INV_Misc_Bell_01",
		tip = "A sound when a step's target is reached and when the route is done." },
}

-- What buying the whole route at once ties up: the shown plan's materials and the bag slots they fill.
function PL.WholeText()
	local steps = shown.line and Steps()
	if not steps or #steps == 0 then return nil end
	local cost, slots = 0, 0
	for _, st in ipairs(steps) do cost = cost + (st.materials or 0) end
	for id, n in pairs((E.RouteNeed(shown.line, steps))) do
		local item = R.Item(id)
		slots = slots + math.ceil(n / math.max(1, item and item.stack or 1))
	end
	return ("This route: %s of materials, about %d bag slots. What does not fit waits in the mail."):format(P.CoinShort(math.floor(cost + 0.5)), slots)
end

function PL.ToggleOptions(anchor)
	if InCombat() then return end
	local o = PL.options
	if not o then
		o = ns.Style.SolidPlate(CreateFrame("Frame", "SpookieUIPlannerOptions", UIParent, "TooltipBackdropTemplate"))
		o:SetSize(236, 40 + #OPTION_ROWS * 30)
		o:SetFrameStrata("DIALOG")
		o:EnableMouse(true)
		o:SetClampedToScreen(true)
		o.title = Font(o, "GameFontNormal", 13, C("NORMAL"))
		o.title:SetPoint("TOPLEFT", 12, -12)
		o.title:SetText("Route options")
		o.close = CreateFrame("Button", nil, o, "UIPanelCloseButton")
		o.close:SetSize(22, 22)
		o.close:SetPoint("TOPRIGHT", -3, -3)
		o.rows = {}
		for i, spec in ipairs(OPTION_ROWS) do
			local row = CreateFrame("Button", nil, o)
			row:SetSize(212, 28)
			row:SetPoint("TOPLEFT", 12, -(34 + (i - 1) * 30))
			row.hover = row:CreateTexture(nil, "HIGHLIGHT")
			row.hover:SetAllPoints()
			Atlas(row.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
			row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
			row.check:SetSize(22, 22)
			row.check:SetPoint("LEFT", 0, 0)
			row.check:EnableMouse(false)
			row.icon = row:CreateTexture(nil, "ARTWORK")
			row.icon:SetSize(16, 16)
			row.icon:SetPoint("LEFT", 26, 0)
			row.icon:SetTexture(spec.icon)
			row.label = Font(row, "GameFontHighlight", 12, C("HIGHLIGHT"))
			row.label:SetPoint("LEFT", 48, 0)
			row.label:SetText(spec.label)
			row:SetScript("OnClick", Guard(function()
				if InCombat() then return end
				local on = not options[spec.key]
				Play(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
				PL.SetOption(spec.key, on)
				PL.DrawOptions()
			end))
			Tip(row, function(tt)
				tt:SetText(spec.label)
				tt:AddLine(spec.tip, 1, 1, 1, true)
				local more = spec.key == "whole" and PL.WholeText()
				if more then tt:AddLine(more, C("NORMAL")[1], C("NORMAL")[2], C("NORMAL")[3], true) end
			end)
			o.rows[i] = row
		end
		PL.options = o
	end
	if o:IsShown() and o.anchor == anchor then o:Hide() return end
	o.anchor = anchor
	o:ClearAllPoints()
	local widget = _G.SpookieUIPlannerWidget
	if frame and frame:IsShown() and anchor and anchor:GetParent() == frame.plan.head then
		o:SetPoint("TOPLEFT", frame, "TOPRIGHT", 2, -HEAD.y)
	elseif widget and anchor and anchor:GetParent() and anchor:GetParent():GetParent() == widget then
		-- beside the route window, on the side with room, its tops level (the user 2026-12-21, report 031330: opened
		-- upward from the gear, the screen's edge pushed it down over the window's header)
		local right = (widget:GetRight() or 0) * widget:GetEffectiveScale() / o:GetEffectiveScale()
		if right + 2 + o:GetWidth() <= UIParent:GetWidth() then o:SetPoint("TOPLEFT", widget, "TOPRIGHT", 2, 0)
		else o:SetPoint("TOPRIGHT", widget, "TOPLEFT", -2, 0) end
	else
		o:SetPoint("BOTTOMRIGHT", anchor or UIParent, "TOPRIGHT", 0, 4)
	end
	PL.DrawOptions()
	o:SetAlpha(0)
	o:Show()
	Motion.Run(o, "alpha", 0.2, 0, function(t) o:SetAlpha(t) end, function() o:SetAlpha(1) end)
end

function PL.DrawOptions()
	local o = PL.options
	if not o then return end
	for i, spec in ipairs(OPTION_ROWS) do
		local row = o.rows[i]
		local on = options[spec.key] and true or false
		row.check:SetChecked(on)
		local col = on and C("HIGHLIGHT") or C("DISABLED")
		row.label:SetTextColor(col[1], col[2], col[3])
		local enabled = not (spec.key == "limited" and not options.vendor)
		row:SetEnabled(enabled)
		row:SetAlpha(enabled and 1 or 0.5)
	end
end

--------------------------------------------------------------------------------
-- Pages, open / close, start
--------------------------------------------------------------------------------

function PL.ShowPage(which, fromCard)
	page = which
	frame.choose:SetShown(which == "choose")
	frame.plan:SetShown(which == "plan")
	if PL.options then PL.options:Hide() end
	if which == "choose" then
		SetPortrait(nil)
		DrawChoose()
	else
		SetPortrait(shown.line)
		frame.plan.list.offset = 0
		PL.DrawPlan()
		if fromCard and not InCombat() then
			for i, part in ipairs({ frame.plan.head, frame.plan.ledger, frame.plan.list }) do
				part:SetAlpha(0)
				Motion.Run(part, "alpha", 0.2, (i - 1) * 0.04, function(t) part:SetAlpha(t) end, function() part:SetAlpha(1) end)
			end
		end
	end
end

function PL.Redraw()
	if not frame or not frame:IsShown() then return end
	if page == "choose" then DrawChoose() else PL.DrawPlan() end
end

function PL.Open(line)
	if not P.WindowOn() then
		if ns.Print then ns.Print("the profession planner is part of the Recipes window: switch it on in Professions.") end
		return
	end
	if not Build() then return end
	local db = P.DB()
	if db and type(db.plannerOptions) == "table" then
		for k, v in pairs(db.plannerOptions) do if options[k] ~= nil then options[k] = v end end
	end
	Place()
	frame:Show()
	if ns.ProfessionProfit and ns.ProfessionProfit.Update then ns.ProfessionProfit.Update() end -- (made just now: the form's card hides under it)
	local run = PL.Run()
	if line then PL.OpenPlan(line)
	elseif run then shown = { line = run.line, prof = PL.Profession(run.line), target = run.to } PL.ShowPage("plan")
	else PL.ShowPage("choose") end
end

function PL.Toggle()
	if frame and frame:IsShown() then frame:Hide() return end
	PL.Open()
end

function PL.Shown() return frame ~= nil and frame:IsShown() end
function PL.Frame() return frame end

-- A route as it is kept: the prices it was planned with stay its prices (unit: what the dearest unit it needs costs) - a list
-- opened at the Auction House rewrites the scan's, and with them the limit it was to be held to.
function PL.NewRun(line, to, steps, totals, scanFirst)
	return { v = E.VERSION, line = line, to = to, opts = CopyTable and CopyTable(options) or options, steps = steps, cur = 1, totals = totals,
		started = GetServerTime(), scanFirst = scanFirst, whole = options.whole or nil, unit = PL.UnitPrices(line, steps) }
end
function PL.UnitPrices(line, steps)
	local unit = {}
	local need = E.RouteNeed(line, steps)
	for id, n in pairs(need) do unit[id] = ns.PlannerRun.ScanUnit(id, n) end
	for _, st in ipairs(steps) do
		local recipe = st.kind == "craft" and P.Recipe(st.spell)
		if recipe and recipe.recipeItem and st.how == "ah" then unit[recipe.recipeItem] = ns.PlannerRun.ScanUnit(recipe.recipeItem, 1) end
	end
	return unit
end

function PL.Start()
	if InCombat() then return end
	local run = PL.Run()
	if run and run.line == shown.line then
		frame:Hide()
		if ns.PlannerRun then ns.PlannerRun.Show(true) end
		return
	end
	if run or not shown.plan or #shown.plan.steps == 0 then return end
	local steps = PL.Pack(shown.plan)
	-- prices past PL.FRESH: the route's first errand is a scan, then it is worked out again (PlannerRun.lua)
	local state, at = ScanState()
	local scanFirst = not PL.LearnOnly(shown.line) and state ~= "fresh" and (at or 0) or nil
	if not P.MyProfession(shown.line) then P.ForgetLearned(shown.line) end
	PL.SetRun(PL.NewRun(shown.line, shown.target, steps, shown.plan.totals, scanFirst))
	frame:Hide()
	if ns.PlannerRun then ns.PlannerRun.Show(true) end
end

-- Right-click on the widget: the plan, read-only (the target is plain text while running).
function PL.OpenRunning()
	local run = PL.Run()
	if not run then return end
	PL.Open()
end

-- A new route from where the player is, same target (PlannerRun.lua asks before it is taken): done(steps, plan).
function PL.Replan(run, done)
	local prof = PL.Profession(run.line)
	-- at or past the target there is nothing to replan: the route stays as it is (done)
	if not prof or (prof.skill or 0) >= (run.to or 0) or PL.LearnOnly(run.line) then return end
	-- the route you are on competes with the new one (Route.lua R.Plan opts.keep): its recipe at each point left
	local at = {}
	for i = run.cur or 1, #run.steps do
		local st = run.steps[i]
		if st.kind == "craft" and st.spell then for s = st.from, st.to - 1 do at[s] = st.spell end end
	end
	local opts = setmetatable({ keep = function(skill) return at[skill] end }, { __index = PL.Options() })
	PL.CalculateAsync(run.line, math.max(1, prof.skill or 1), run.to, prof.cap, opts, function(plan)
		if plan then done(PL.Pack(plan), plan) end
	end, "run")
end

-- SpookieProbe's /probe plantest reads the planner through this (it is another addon: no shared namespace).
function SpookieUI_PlannerTest()
	return { Planner = ns.Planner, Run = ns.PlannerRun, Route = ns.ProfessionRoute, Professions = ns.Professions,
		Sources = ns.ProfessionSources, Scan = ns.AuctionScan, Profit = ns.ProfessionProfit, version = ns.VERSION,
		Trader = ns.AuctionTrader, TraderData = ns.TraderData, Bought = ns.AuctionBought, TraderSales = ns.TraderSales, TraderList = ns.TraderList, MapFind = ns.MapFind, MapSurface = ns.MapSurface, TraderSkin = ns.TraderSkin, BagMarks = ns.BagMarks, -- (the last six: the window simulator's Trader scenario)
		FarmPrice = ns.FarmPrice, Farms = ns.Farms, FarmRecorder = ns.FarmRecorder, -- (its farming scenario)
		XPOverview = ns.XPOverview, XPRate = ns.XPRate } -- (its leveling window scenario)
end

-- Key Bindings > AddOns > SpookieUI, and /spookie plan
BINDING_NAME_SPOOKIEUI_PLANNER = "Toggle profession planner"
function SpookieUI_TogglePlanner() Guard(PL.Toggle)() end
if ns.Slash and ns.Slash.Register then
	ns.Slash.Register("plan", function() Guard(PL.Toggle)() end, "the profession planner: the cheapest or fastest way to a skill")
end
