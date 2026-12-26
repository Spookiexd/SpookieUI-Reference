-- The farm list (docs/superpowers/specs/2026-12-22-farming-design.md, parts 1, 3 and 5): every farm of the data pack with
-- its gold an hour per kind - loot, skinning, herbs, ore, fishing -, worked out once in small slices over frames and kept
-- until prices, skills or perks change. No frames here: Window.lua draws it, Tracker.lua takes the kinds from it,
-- docs/harness/farms.lua checks the numbers.
--
-- A farm: { key, name, zone (uiMapID) or instance, level = { lo, hi }, skill (herbs, ore, water), skinSkill, npcs, nodes,
-- water, kinds = { loot, skin, herb, ore, fish = copper an hour }, perHour (tries an hour, nil: not known), word ("Kills",
-- "Herbs", "Veins", "Catches"), timed (a player timed it), elite, quest = { id, name, what }, best (the item worth most),
-- scarce (Bountiful Harvest matters here), covered (its creatures are part of a named farm) }.
-- Keys: "c:<npc>:<zone>" one creature in one zone; "h:<zone>" / "m:<zone>" a zone's herbs / veins; "p:<object>:<zone>" a
-- pool; "f:<area>:<zone>" open water; "t:<name>" a named farm of SpookieUI_Farming/Data/Extra.lua.
--
-- Pace: a timed rate, else what respawns, at most F.KILLS (90 [the design]: under the good timed runs of 106 to 143, so an
-- estimate never flatters), elites 12, veins 30, herbs 40, casts 160 (Model.CAP). The player's own runs never change
-- anything here (the user, twice): neither their pace nor their loot.
-- Worth: Price.lua's verdict per item and what sells in a few hours; an item that drops less than once in two hours is
-- luck and counts at the vendor's price (most hours never see it).
-- Perks (Legacy.lua): Bountiful Harvest +20 % Scarce a rank, never on top of a timed run; Luremaster 25 / 50 % more fish.
local _, ns = ...

local F = {}
ns.Farms = F

F.KILLS = 90
F.RARE = 0.5       -- an hour
F.MAX = 150        -- the list's length
F.POOR = 0.25      -- a farm under this share of the tenth best is left out (searching still finds it)
F.SLICE = 4        -- ms of work a frame
F.ABOVE = 2        -- For my level: mobs up to this many levels over the player
F.KINDS = { "loot", "skin", "herb", "ore", "fish" }
F.KIND_NAME = { loot = "Loot", skin = "Skinning", herb = "Herbs", ore = "Ore", fish = "Fishing" }
F.KIND_ICON = {
	loot = "Interface\\Icons\\INV_Misc_Bag_10", skin = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01", herb = "Interface\\Icons\\Trade_Herbalism",
	ore = "Interface\\Icons\\Trade_Mining", fish = "Interface\\Icons\\Trade_Fishing",
}
F.WORD = { kill = "Kills", herb = "Herbs", ore = "Veins", fish = "Catches" }
-- The recorder's kind letters per counted kind: everything that is no gathering is Loot (rolled items, shared coin,
-- clams, chests), so a session's kind rows always add up to its gold.
F.KIND_OF = { s = "skin", h = "herb", m = "ore", f = "fish", p = "fish" }
-- The recorder's kind a run of a farm starts with.
F.SESSION = { loot = "d", skin = "s", herb = "h", ore = "m", fish = "f" }
-- The player's skill a kind needs (Lists' skill names).
F.SKILL = { skin = "skin", herb = "herb", ore = "mine", fish = "fish" }
F.PERK_SCARCE, F.PERK_LURE = 110291, 110293
F.PERK_SCARCE_MAX = 5

local RANK_RARE = { [2] = true, [3] = true, [4] = true } -- Classic's creature ranks: rare elite, boss, rare

--------------------------------------------------------------------------------
-- What is counted (per character, shared by the window and the tracker)
--------------------------------------------------------------------------------

-- { loot, skin, herb, ore, fish = boolean }. First time: Loot, and the gathering professions the character has.
function F.Count()
	local db = ns.GetDB("farming")
	db.farmCount = type(db.farmCount) == "table" and db.farmCount or {}
	local key = ns.CharacterKey()
	local count = db.farmCount[key]
	if type(count) ~= "table" then
		local skills = F.Player().skills
		count = { loot = true, skin = skills.skin ~= nil, herb = skills.herb ~= nil, ore = skills.mine ~= nil, fish = false }
		-- (none known: perhaps not read yet, at login - asked again next time; a switch pressed keeps it, F.SetCount)
		if next(skills) then db.farmCount[key] = count end
	end
	return count
end
function F.SetCount(kind, on)
	local count = F.Count()
	count[kind] = on and true or false
	ns.GetDB("farming").farmCount[ns.CharacterKey()] = count
	if ns.FarmTracker and ns.FarmTracker.Refresh then ns.FarmTracker.Refresh() end
	if ns.FarmWindow and ns.FarmWindow.CountChanged then ns.FarmWindow.CountChanged() end
end

--------------------------------------------------------------------------------
-- The game's side (docs/harness replaces ns.FarmLists.deps)
--------------------------------------------------------------------------------

local function Deps() return ns.FarmLists.Deps() end
function F.Player() return Deps().player() end

function F.Perks()
	local Has = ns.Legacy and ns.Legacy.Has
	return { scarce = Has and tonumber(Has(F.PERK_SCARCE) or 0) or 0, lure = Has and tonumber(Has(F.PERK_LURE) or 0) or 0 }
end

-- The highest level that is grey to a player (Classic's rule).
function F.GreyLevel(level)
	if level <= 5 then return 0 end
	if level < 40 then return level - math.floor(level / 10) - 5 end
	if level < 60 then return level - math.floor(level / 5) - 1 end
	return level - 9
end

--------------------------------------------------------------------------------
-- One farm's units an hour
--------------------------------------------------------------------------------

local function Counts(e, now)
	return not e.conditional and (not e.season or ns.FarmData.InSeason(e.season, now))
end

-- Adds a loot list's units an hour (tries an hour x chance x count) to units[item].
local function Take(units, key, tries, ctx, factor)
	local FD = ns.FarmData
	for _, e in ipairs(FD.Loot(key)) do
		if Counts(e, ctx.now) then
			local n = tries * e.chance * e.count
			if factor then n = n * factor end
			units[e.item] = (units[e.item] or 0) + n
		end
	end
	local tail = FD.Other(key)
	return tail and tail * tries or 0
end

-- Scarce skins (Extra.lua): what a level 40+ beast gives, by whether its skin has scales.
local function TakeScarceSkin(units, key, level, tries)
	local rule = ns.FarmData.Extra().skins
	if not rule or not level or level < rule.level then return end
	local list = ns.FarmData.Loot(key)
	if not list[1] then return end
	local scales = false
	for _, e in ipairs(list) do
		for _, id in ipairs(rule.scales) do if e.item == id then scales = true end end
	end
	local item, chance = rule.hide, rule.hideChance
	if scales then item, chance = rule.scale, rule.scaleChance end
	units[item] = (units[item] or 0) + tries * chance
end

-- What a farm gives an hour: { [kind] = { units = { [item] = n }, flat = copper (coin and what no line lists) } }.
function F.Units(farm, ctx, tries)
	local FD = ns.FarmData
	local out = {}
	tries = tries or farm.perHour
	if not tries then return out end
	if farm.npcs then
		local loot = { units = {}, flat = 0 }
		local skin
		for _, m in ipairs(farm.npcs) do
			local n = tries * m.share
			if m.loot then loot.flat = loot.flat + Take(loot.units, m.loot, n, ctx) end
			local npc = FD.Npc(m.id)
			if npc and npc.coinMin then loot.flat = loot.flat + n * (npc.coinMin + (npc.coinMax or npc.coinMin)) / 2 end
			if m.skin then
				skin = skin or { units = {}, flat = 0 }
				skin.flat = skin.flat + Take(skin.units, m.skin, n, ctx)
				TakeScarceSkin(skin.units, m.skin, npc and npc.maxLevel, n)
			end
		end
		out.loot, out.skin = loot, skin
	elseif farm.nodes then
		local kind = { units = {}, flat = 0 }
		-- (each node kind's part of the lap: what respawns of it, not its possible spots - a Black Lotus has many, one is up)
		local spots, opens = 0, FD.Extra().opens
		for _, node in ipairs(farm.nodes) do
			node.part = node.up and ns.FarmModel.Supply(node.up, node.respawn) or (farm.pace and node.spots) or 0
			if node.use then spots = spots + node.part end
		end
		for _, node in ipairs(farm.nodes) do
			if node.use then
				local times = opens and farm.gather == "ore" and (opens[node.id] or opens.ore) or 1
				kind.flat = kind.flat + Take(kind.units, node.loot, tries * times * (spots > 0 and node.part / spots or 1), ctx)
			end
		end
		out[farm.gather] = kind
	elseif farm.water then
		local kind = { units = {}, flat = 0 }
		-- (the lure's extra fish: open water and schools; no source says it counts for trunks)
		kind.flat = Take(kind.units, farm.water, tries, ctx, not farm.trunks and ctx.perks.lure > 0 and 1 + 0.25 * ctx.perks.lure or nil)
		out.fish = kind
	end
	if not farm.timed and ctx.perks.scarce > 0 then
		for name, kind in pairs(out) do
			if name ~= "loot" and name ~= "fish" then
				for id, n in pairs(kind.units) do if FD.Scarce(id) then kind.units[id] = n * (1 + 0.2 * ctx.perks.scarce) end end
			end
		end
	end
	return out
end

-- The copper n units an hour bring, and Price.lua's verdict on the item.
local function Worth(id, n)
	local Pr = ns.FarmPrice
	local sell, quality = ns.FarmData.Item(id)
	local item = Pr.Item(id, quality, sell)
	if n < F.RARE then return (item.vendor or 0) * n, item end
	return Pr.PerHour(item, n), item
end

-- Fills in a farm's kinds, its best item and whether Scarce materials matter.
local function Value(farm, ctx)
	farm.kinds, farm.best, farm.scarce = {}, nil, nil
	-- (no known pace: worked out for one try, only to pick the icon)
	local most
	for name, kind in pairs(F.Units(farm, ctx, farm.perHour or 1)) do
		local sum = kind.flat
		for id, n in pairs(kind.units) do
			local copper = Worth(id, n)
			sum = sum + copper
			if not most or copper > most or (copper == most and id < farm.best) then most, farm.best = copper, id end
			if copper > 0 and ns.FarmData.Scarce(id) then farm.scarce = (farm.scarce or 0) + copper end
		end
		if farm.perHour then farm.kinds[name] = sum end
	end
end

-- A farm's items for the panel: { { item, kind, perHour, gold, state, price, normal, vendor, rare } } best first, and each
-- kind's coin and small change as { flat = true }. on: the kinds counted (nil: all).
function F.Items(farm, on)
	local ctx = F.Context()
	local out = {}
	for name, kind in pairs(F.Units(farm, ctx, farm.perHour or 1)) do
		if not on or on[name] then
			for id, n in pairs(kind.units) do
				local gold, item = Worth(id, n)
				out[#out + 1] = { item = id, kind = name, perHour = farm.perHour and n or nil, gold = farm.perHour and gold or nil, worth = gold,
					state = item.state, price = item.price, vendor = item.vendor, each = item.each, listed = item.listed, rare = farm.perHour and n < F.RARE or nil }
			end
			if kind.flat > 0 and farm.perHour then out[#out + 1] = { flat = true, kind = name, gold = kind.flat, worth = kind.flat } end
		end
	end
	table.sort(out, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return (a.item or 0) < (b.item or 0)
	end)
	return out
end

--------------------------------------------------------------------------------
-- Building the list
--------------------------------------------------------------------------------

function F.Context()
	local deps = Deps()
	return { player = deps.player(), perks = F.Perks(), now = deps.now and deps.now() or nil }
end

-- What the list was worked out for: anything of it changing means a new list.
local function Stamp(ctx)
	local s = ctx.player.skills
	return table.concat({ ns.FarmPrice.Stamp(), tostring(s.skin), tostring(s.herb), tostring(s.mine), tostring(s.fish), ctx.perks.scarce, ctx.perks.lure }, ",")
end

local function ZoneName(farm)
	if farm.zone then return Deps().zone(farm.zone) end
	local inst = farm.instance and ns.FarmData.Instance(farm.instance)
	return inst and inst.name or nil
end


local function KillPace(farm, up, respawnUp)
	-- up spots in all, respawnUp = the kills an hour their respawn gives (nil: not known)
	local cap = farm.elite and ns.FarmModel.CAP.elite or F.KILLS
	-- (spawns far apart: the walk between them sets the pace, SpookieUI_Farming/Data/Walk.lua)
	local walk = ns.FarmData.Extra().walk
	walk = walk and walk[farm.key]
	-- (new on Forever: no respawn is known, the walk between the places we saw it is all there is)
	if not respawnUp then return walk and math.min(walk, cap) or nil end
	return up > 0 and math.min(respawnUp, cap, walk or cap) or nil
end

-- Creature farms: one per creature and zone, and the named ones.
local function Creatures(places, add, tick)
	local FD, M = ns.FarmData, ns.FarmModel
	local byKey, order = {}, {}
	local gone = {} -- (not in the world on Forever: no row, no search hit)
	for _, id in ipairs(FD.Extra().gone or {}) do gone[id] = true end
	for n, p in ipairs(places) do
		if n % 200 == 0 then tick() end
		if (p.kind == "d" or p.kind == "s") and not gone[p.id] then
			local key = "c:" .. p.id .. ":" .. (p.zone or ("i" .. p.instance))
			local c = byKey[key]
			if not c then
				c = { key = key, id = p.id, zone = p.zone, instance = p.instance }
				byKey[key] = c
				order[#order + 1] = c
			end
			c.up, c.respawn = c.up or p.up, c.respawn or p.respawn
			if p.kind == "d" then c.loot = p.loot else c.skin, c.skinSkill = p.loot, p.skill end
		end
	end
	local function Levels(farm, npc)
		if not npc or not npc.minLevel then return end
		farm.level = farm.level or { npc.minLevel, npc.maxLevel }
		farm.level[1], farm.level[2] = math.min(farm.level[1], npc.minLevel), math.max(farm.level[2], npc.maxLevel)
	end
	local covered = {}
	for _, key in ipairs(FD.Extra().covered or {}) do covered[key] = true end
	for _, def in ipairs(FD.Extra().farms or {}) do
		if def.npcs then
			local farm = { key = "t:" .. def.key, name = def.name, zone = def.zone, npcs = {}, word = "kill", quest = def.quest, named = true }
			local up, supply, elites = 0, nil, 0
			for _, id in ipairs(def.npcs) do
				local c = byKey["c:" .. id .. ":" .. def.zone]
				if c then
					covered[c.key] = true
					local spots = c.up or 1
					farm.npcs[#farm.npcs + 1] = { id = id, share = spots, loot = c.loot or ("n" .. id), skin = c.skin }
					farm.skinSkill = c.skinSkill and math.max(farm.skinSkill or 0, c.skinSkill) or farm.skinSkill
					up = up + spots
					local s = M.Supply(c.up, c.respawn)
					if s then supply = (supply or 0) + s end
					local npc = FD.Npc(id)
					if npc and (npc.rank or 0) > 0 then elites = elites + spots end
					Levels(farm, npc)
				end
			end
			for _, m in ipairs(farm.npcs) do m.share = m.share / up end
			if farm.npcs[1] then
				farm.elite = elites * 2 > up or nil
				farm.timed = def.timed ~= nil or nil
				farm.perHour = def.timed or def.pace or KillPace(farm, up, supply)
				add(farm)
			end
		end
	end
	for _, c in ipairs(order) do
		local npc = FD.Npc(c.id)
		local farm = { key = c.key, name = npc and npc.name or ("Creature " .. c.id), zone = c.zone, instance = c.instance, word = "kill",
			npcs = { { id = c.id, share = 1, loot = c.loot, skin = c.skin } }, skinSkill = c.skinSkill, covered = covered[c.key] }
		Levels(farm, npc)
		farm.elite = npc and (npc.rank or 0) > 0 or nil
		farm.rare = npc and RANK_RARE[npc.rank or 0] or nil
		-- (an instance resets, it does not respawn: its spawn times say nothing about an hour)
		if not c.instance then farm.perHour = KillPace(farm, c.up or 0, M.Supply(c.up, c.respawn)) end
		add(farm)
	end
end

-- Herbs and ore: one loop per zone and kind (only one kind can be tracked at a time, so they are never one farm).
local function Loops(places, add, ctx)
	local M = ns.FarmModel
	local loops, order = {}, {}
	local nodes = ns.FarmData.Extra().nodes
	for _, p in ipairs(places) do
		if p.kind == "h" or p.kind == "m" then
			local key = p.kind .. ":" .. (p.zone or ("i" .. p.instance))
			local farm = loops[key]
			if not farm then
				local gather = p.kind == "h" and "herb" or "ore"
				farm = { key = key, name = gather == "herb" and "Herb loop" or "Ore loop", zone = p.zone, instance = p.instance, gather = gather, word = gather, nodes = {} }
				loops[key] = farm
				order[#order + 1] = farm
			end
			local fixed = nodes and nodes[p.id]
			farm.nodes[#farm.nodes + 1] = { id = p.id, loot = p.loot, skill = p.skill, spots = p.spots or 0,
				up = p.up and (fixed and fixed[1] or p.up), respawn = fixed and fixed[2] or p.respawn }
		end
	end
	for _, def in ipairs(ns.FarmData.Extra().farms or {}) do
		if def.ore then
			local farm = { key = "t:" .. def.key, name = def.name, zone = def.zone, gather = "ore", word = "ore", nodes = {}, named = true, pace = def.pace }
			for _, id in ipairs(def.ore) do farm.nodes[#farm.nodes + 1] = { id = id, loot = "o" .. id, skill = def.skill, spots = 1 } end
			order[#order + 1] = farm
		end
	end
	for _, farm in ipairs(order) do
		-- only the nodes the player's skill opens; none of them (or the profession not learned): all, as a goal
		local skill = ctx.player.skills[F.SKILL[farm.gather]]
		local any = false
		for _, node in ipairs(farm.nodes) do
			node.use = not skill or not node.skill or node.skill <= skill
			any = any or node.use
			farm.lowest = math.min(farm.lowest or 999, node.skill or 1)
		end
		local used = {}
		for _, node in ipairs(farm.nodes) do
			node.use = node.use or not any
			if node.use then
				used[#used + 1] = node
				farm.skill = math.max(farm.skill or 1, node.skill or 1)
			end
		end
		if not farm.instance then farm.perHour = farm.pace or M.NodePace(used, farm.gather) end
		add(farm)
	end
end

local function Waters(places, add, ctx)
	local FD, M = ns.FarmData, ns.FarmModel
	local pack = FD.Pack()
	local skill = ctx.player.skills.fish
	for _, p in ipairs(places) do
		if p.kind == "f" or p.kind == "p" then
			local farm = { key = p.kind .. ":" .. p.id .. ":" .. (p.zone or ("i" .. p.instance)), zone = p.zone, instance = p.instance, water = p.loot, word = "fish" }
			if p.kind == "p" then
				farm.name, farm.pool = pack.objects and pack.objects[p.id] or "Pool", p.id
			else
				local first = pack.areas and pack.areas[p.id] and pack.areas[p.id]:match("^%s*([^,]+)")
				farm.name, farm.open = first and strtrim(first) or "Open water", true
			end
			-- (the skill that lands every cast; the share that lands at the player's own)
			farm.skill = p.skill and math.max(1, p.skill + M.LAND_ALL) or nil
			local landing = M.Landing(skill, p.skill)
			farm.landing = landing
			if p.kind == "f" then farm.perHour = M.FishPace(landing)
			elseif not p.instance then farm.perHour = M.PoolPace(p.up, p.respawn, p.catches, landing) end
			if farm.perHour == 0 then farm.perHour = nil end
			add(farm)
		end
	end
	for _, def in ipairs(FD.Extra().farms or {}) do
		if def.water then
			add({ key = "t:" .. def.key, name = def.name, zone = def.zone, water = def.water, word = "fish", skill = def.skill, trunks = true, named = true,
				perHour = def.pace, landing = (not skill or skill >= (def.skill or 0)) and 1 or 0 })
		end
	end
end

local list, byKey, listStamp

local function Build(tick)
	local ctx = F.Context()
	local stamp = Stamp(ctx)
	local FD = ns.FarmData
	local places = FD.Places(tick)
	local farms, keys, n = {}, {}, 0
	local function add(farm)
		n = n + 1
		if n % 5 == 0 then tick() end
		Value(farm, ctx)
		farms[#farms + 1] = farm
		keys[farm.key] = farm
	end
	Creatures(places, add, tick)
	tick()
	Loops(places, add, ctx)
	tick()
	Waters(places, add, ctx)
	list, byKey, listStamp = farms, keys, stamp
end

-- The list as it is, made at once (docs/harness; the game goes through F.Prepare).
function F.BuildNow() Build(function() end) return list end

local runner, job
F.trace = { builds = 0 } -- read by the report (Window.lua keeps it): how long each phase took here
local function Ms() return debugprofilestop and debugprofilestop() or 0 end

-- Whether the list is there and right for this character; F.Prepare(done) makes it over the next frames and calls done.
function F.Ready() return list ~= nil and listStamp == Stamp(F.Context()) end
function F.List() return list end
function F.ByKey(key) return byKey and byKey[key] or nil end
function F.Prepare(done)
	if F.Ready() then if done then done() end return end
	if job then job.done = done or job.done return end
	job = { done = done, frames = 0, longest = 0, spent = 0 }
	job.co = coroutine.create(function() Build(function() if Ms() - job.t0 >= F.SLICE then coroutine.yield() end end) end)
	runner = runner or CreateFrame("Frame")
	runner:SetScript("OnUpdate", function(self)
		local t = Ms()
		job.t0 = t
		local ok, err = coroutine.resume(job.co)
		local took = Ms() - t
		job.frames, job.spent, job.longest = job.frames + 1, job.spent + took, math.max(job.longest, took)
		if ok and coroutine.status(job.co) ~= "dead" then return end
		self:SetScript("OnUpdate", nil)
		local finished = job
		job = nil
		F.trace.builds = F.trace.builds + 1
		F.trace.frames, F.trace.ms, F.trace.longest = finished.frames, math.floor(finished.spent * 10) / 10, math.floor(finished.longest * 10) / 10
		if not ok then ns.HandleError(err) return end
		if finished.done then finished.done() end
	end)
end
-- The feature went off while the list was being worked out (Farming.lua): the work ends, nothing runs on.
function F.Cancel()
	job = nil
	if runner then runner:SetScript("OnUpdate", nil) end
end
function F.Forget() list, byKey, listStamp = nil, nil, nil end

--------------------------------------------------------------------------------
-- What the window shows
--------------------------------------------------------------------------------

-- Whether a farm is for this player: level and skill.
function F.Fits(farm, player)
	if farm.instance or farm.rare then return false end
	if farm.npcs then
		if farm.elite and not farm.named then return false end
		if not farm.level then return true end
		if farm.level[1] > player.level + F.ABOVE then return false end
		return farm.named or farm.level[2] > F.GreyLevel(player.level)
	end
	local skill = player.skills[F.SKILL[farm.gather or "fish"]]
	if not skill then return true end -- (not learned, yet its switch is on: the player asks what it would give)
	if farm.gather then return (farm.lowest or 1) <= skill end
	return (farm.landing or 1) >= ns.FarmLists.LAND_MIN
end

-- A farm's gold an hour of the counted kinds: total and { [kind] = copper }; nil when nothing counted is there.
function F.Gold(farm, on, player, mine)
	local sum, kinds
	for _, name in ipairs(F.KINDS) do
		local v = on[name] and farm.kinds[name]
		-- (Skinning not learned: the switch decides alone; learned, but too low for these skins: no gold from them)
		if v and name == "skin" and mine and player.skills.skin and (farm.skinSkill or 1) > player.skills.skin then v = nil end
		if v then
			sum = (sum or 0) + v
			kinds = kinds or {}
			kinds[name] = v
		end
	end
	return sum, kinds
end

local function HasKind(farm, on)
	if farm.gather then return on[farm.gather] end
	if farm.water then return on.fish end
	if on.loot then return true end
	if on.skin then for _, m in ipairs(farm.npcs) do if m.skin then return true end end end
	return false
end

local function ByGold(a, b)
	local x, y = a.gold or -1, b.gold or -1
	if x ~= y then return x > y end
	return a.farm.key < b.farm.key
end

-- The items whose name holds the text (their names loaded in the client), best match first: { { item, name, rank } }.
function F.Materials(text, max) return ns.FarmLists.Materials(text, Deps(), max) end

-- The farms an item comes from: { [key] = units of it an hour or 0 }.
local function FarmsOf(itemID)
	local out = {}
	for _, r in ipairs(ns.FarmData.Rows(itemID) or {}) do
		local where = r.zone or (r.instance and "i" .. r.instance)
		if where then
			local letter = (r.kind == "d" or r.kind == "s") and "c" or r.kind
			local key = (letter == "h" or letter == "m") and (letter .. ":" .. where) or (letter .. ":" .. r.id .. ":" .. where)
			if byKey[key] then out[key] = true end
		end
	end
	for key, farm in pairs(byKey) do
		if farm.named then
			for _, m in ipairs(farm.npcs or {}) do if out["c:" .. m.id .. ":" .. farm.zone] then out[key] = true end end
			for _, loot in ipairs({ farm.water, farm.nodes and farm.nodes[1] and farm.nodes[1].loot }) do
				for _, e in ipairs(ns.FarmData.Loot(loot)) do if e.item == itemID then out[key] = true end end
			end
		end
	end
	return out
end

-- The rows: { { farm, gold, kinds } } best first. opts: { on = F.Count(), mine = For my level, search }. Second result: the
-- item the search is about (its farms are listed, the most of it an hour first), if it is one.
function F.Rows(opts)
	if not list then return {} end
	local player = F.Player()
	local on, mine = opts.on, opts.mine
	local q = strtrim(opts.search or ""):lower()
	local out = {}
	local function Row(farm)
		local gold, kinds = F.Gold(farm, on, player, mine)
		return { farm = farm, gold = gold, kinds = kinds or {} }
	end
	if q == "" then
		for _, farm in ipairs(list) do
			if not farm.covered and farm.perHour and not farm.rare and not farm.instance and (not mine or F.Fits(farm, player)) then
				local row = Row(farm)
				if row.gold and row.gold > 0 then out[#out + 1] = row end
			end
		end
		table.sort(out, ByGold)
		local floor = out[10] and out[10].gold * F.POOR or 0
		for i = #out, 1, -1 do
			if i > F.MAX or out[i].gold < floor then out[i] = nil end
		end
		return out
	end
	-- A search looks through everything, the poor and the far too high too: an item by its exact name or as the only match,
	-- then farms and zones by name, then the item whose name fits best.
	local hits = F.Materials(q, 2)
	local function OfItem(item)
		local ctx = F.Context()
		for key in pairs(FarmsOf(item)) do
			local farm = byKey[key]
			local row = Row(farm)
			row.item = 0
			for _, kind in pairs(F.Units(farm, ctx)) do row.item = row.item + (kind.units[item] or 0) end
			out[#out + 1] = row
		end
		table.sort(out, function(a, b)
			if a.item ~= b.item then return a.item > b.item end
			return ByGold(a, b)
		end)
		return #out > 0 and item or nil
	end
	if hits[1] and (hits[1].rank == 1 or #hits == 1) and OfItem(hits[1].item) then return out, hits[1].item end
	for _, farm in ipairs(list) do
		if HasKind(farm, on) then
			local zone = ZoneName(farm)
			if farm.name:lower():find(q, 1, true) or (zone and zone:lower():find(q, 1, true)) then out[#out + 1] = Row(farm) end
		end
	end
	if #out == 0 and hits[1] and OfItem(hits[1].item) then return out, hits[1].item end
	table.sort(out, ByGold)
	for i = #out, F.MAX + 1, -1 do out[i] = nil end
	return out
end

-- The creatures and nodes of a farm on its zone's map: { { x, y } } in 0-100.
function F.Points(farm)
	local FD = ns.FarmData
	local out = {}
	local function Add(kind, id) for _, p in ipairs(FD.Points({ kind = kind, id = id, zone = farm.zone })) do out[#out + 1] = p end end
	for _, m in ipairs(farm.npcs or {}) do Add("d", m.id) end
	for _, node in ipairs(farm.nodes or {}) do if node.use then Add("h", node.id) end end
	if farm.pool then Add("p", farm.pool) end
	return out
end

-- The place line under a farm's name: "Felwood, 53-54", "Winterspring, skill 275".
function F.PlaceText(farm)
	local zone = ZoneName(farm)
	local extra
	if farm.level then
		extra = farm.level[1] == farm.level[2] and tostring(farm.level[1]) or (farm.level[1] .. "-" .. farm.level[2])
		if farm.elite then extra = extra .. " elite" end
	elseif farm.skill then extra = "skill " .. farm.skill end
	if zone and extra then return zone .. ", " .. extra end
	return zone or extra or ""
end

-- The perk line of the panel, or nil: Bountiful Harvest where Scarce materials are a real part (5 %) of the gold.
function F.PerkText(farm, gold)
	if not farm.scarce or not gold or gold <= 0 or farm.scarce / gold < 0.05 then return nil end
	local rank = F.Perks().scarce
	if rank > 0 and not farm.timed then return ("Bountiful Harvest %d/%d: +%d%% Scarce"):format(rank, F.PERK_SCARCE_MAX, rank * 20) end
	if rank < F.PERK_SCARCE_MAX then return "Bountiful Harvest gives more here" end
	return nil
end
