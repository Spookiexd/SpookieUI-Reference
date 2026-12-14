-- Farming's lists (wave 2 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md v4): the
-- rows the Farming window shows, worked out from the data pack (Data.lua), the player's own records (Recorder.lua) and
-- the model's numbers (Model.lua). No frames: Window.lua draws what this returns, docs/harness/farmingui.lua checks the
-- numbers. What the game is asked (prices, item names, the player's level and skills) comes through L.Deps(), which a
-- test may replace.
--
-- A place, from the pack's place lines (Data.lua FD.Places: every place, format 2; it has no sub-zone for a mob's
-- spawns or a node's):
--   Mobs, Skinning   one creature in one zone ("Frenzied Plaguehound, Eastern Plaguelands"): its drops (a skin place:
--                    its skins plus the kill's own loot and coin - a session counts everything got, the user 2026-11-20)
--   Herbalism, Mining one zone: every herb (ore) node kind there, each kind's share by its real spawn count
--   Fishing          one fishing place of a zone (open water: its first sub-zone, or the zone when the place is all of
--                    it), or one kind of pool in a zone ("Pools": pools of one name are one place)
-- Per place: the worth of one try - the player's own loot per try once a source has Model.UNCERTAIN tries, else the
-- pack's whole loot of the source (every listed item's chance x its mean count x its worth - Model's ItemValue: AH
-- less 5 %, vendor when better, a grey at the vendor's -, the long tail's vendor sum, a mob's Classic coin; a
-- conditional item and a seasonal one out of its season count nothing) -, tries an hour from the data alone (Model's
-- KillPace, NodePace, PoolPace, FishPace: spots up x 3600 / respawn under a cap; never the player's own pace, the user
-- 2026-11-22), and gold an hour = the two multiplied, both shown with "~". No pace data (a recorded source, a mob or
-- node in an instance - instances reset, they do not respawn) = no pace ("-") and no gold; such rows sort after the
-- others by their worth a try. An item with no known worth yet adds nothing and is counted (partial); a place where
-- nothing has a worth shows no gold ("-"), never 0. Fishing: the share of casts that land (Model.Landing, at the
-- player's skill) cuts the catches; the Skill column is the skill that lands every cast (base + 95).
-- Filters: "Only what I can do" hides places above the player - an elite, rare or boss; a mob whose lowest level is 5 or more over theirs (red,
-- GetQuestDifficultyColor's line), a skill over theirs (skinning, herb, ore; a node kind over it leaves the zone with
-- the rest), water where fewer than L.LAND_MIN of the casts land - and a whole tab whose profession they have not
-- learned (the window says so). "Show dungeons" (default off) adds instance mobs, nodes and waters; open world only
-- otherwise.
-- By item: each material of the tab's kind once, at its best place (the most of it an hour; with no pace, the most a
-- try), with its own numbers.
-- All: every place of the five tabs, best gold first; with a material's name searched, that material's sources
-- (Classic chance, own n/m, the Wilson range under Model.UNCERTAIN, No data yet).
--
-- The pack's list of materials: Data.lua keeps the pack but answers only per item (FD.Rows), so this file keeps its own
-- reference to the same table, taken in the moment it loads (L.Load; FD.Load hands the global over and clears it). Every
-- path that loads the pack goes through L.Load (the window); should something load it through
-- FD.Load alone first, the list cannot be made until a /reload (L.WhyText says so) - FD.Pack() would end that (wave 1
-- change asked for in the wave 2 report).
local _, ns = ...

local L = {}
ns.FarmLists = L

local Plain, Call = ns.Plain, ns.Call

-- Which tab a pack row's kind belongs to, and each tab's kinds, gather skill, try word and count icon.
L.TABS = { "all", "mobs", "skin", "herb", "mine", "fish", "history" }
local TAB_OF_KIND = { d = "mobs", s = "skin", h = "herb", m = "mine", f = "fish", p = "fish" }
-- The recorder's kind letter a session started on a tab gets (R.Start).
L.SESSION_KIND = { mobs = "d", skin = "s", herb = "h", mine = "m", fish = "f" }
-- Blizzard's skill lines (GetProfessionInfo's 7th return).
L.SKILL_LINE = { skin = 393, herb = 182, mine = 186, fish = 356 }
L.PROFESSION = { skin = "Skinning", herb = "Herbalism", mine = "Mining", fish = "Fishing" }
-- The icons of what is counted (the mockup's icons.json: the real Warcraft icons).
L.ICON = {
	kills = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", skins = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
	casts = "Interface\\Icons\\Trade_Fishing", herbs = "Interface\\Icons\\Trade_Herbalism", ore = "Interface\\Icons\\Trade_Mining",
	time = "Interface\\Icons\\INV_Misc_PocketWatch_01", loot = "Interface\\Icons\\INV_Misc_Bag_10", gold = "Interface\\Icons\\INV_Misc_Coin_01",
	unknown = "Interface\\Icons\\INV_Misc_QuestionMark", chest = "Interface\\Icons\\INV_Box_01",
}
-- Per tab: the try's icon, its words ("Kills/hr", the tooltip's "Kills" and "Each kill").
L.TRY = {
	mobs = { icon = L.ICON.kills, perHour = "Kills/hr", word = "Kills", each = "Each kill", one = "One kill" },
	skin = { icon = L.ICON.skins, perHour = "Skins/hr", word = "Skins", each = "Each skin", one = "One skin" },
	herb = { icon = L.ICON.herbs, perHour = "Herbs/hr", word = "Herbs", each = "Each herb", one = "One herb" },
	mine = { icon = L.ICON.ore, perHour = "Ore/hr", word = "Nodes", each = "Each node", one = "One node" },
	fish = { icon = L.ICON.casts, perHour = "Catches/hr", word = "Catches", each = "Each catch", one = "One catch" },
}
-- What a source is, in a word (the item view's line 2).
L.HOW = { d = "Dropped", s = "Skinned", h = "Gathered", m = "Mined", f = "Fished", p = "Pool", o = "Chest", k = "Pickpocket" }
L.HOW_ICON = { d = L.ICON.loot, s = L.ICON.skins, h = L.ICON.herbs, m = L.ICON.ore, f = L.ICON.casts, p = L.ICON.casts, o = L.ICON.chest, k = L.ICON.loot }
-- The tab names as the All list's line 2 says them.
L.TAB_WORD = { mobs = "Mobs", skin = "Skinning", herb = "Herbalism", mine = "Mining", fish = "Fishing" }

-- A mob this many levels over the player is red (GetQuestDifficultyColor): above what they can do.
L.RED_LEVELS = 5
-- The All list's length (best gold first).
L.ALL_MAX = 150
-- Only what I can do: water where at least this share of the casts land (Model.Landing).
L.LAND_MIN = 0.5

--------------------------------------------------------------------------------
-- The game's side (a test replaces L.deps)
--------------------------------------------------------------------------------

local function Professions()
	local P = ns.Professions
	return P and P.MyProfessions and P.MyProfessions() or {}
end

local names, asked = {}, {} -- itemID -> name; itemID -> true once its data was asked for (once a session)
local zoneNames = {} -- uiMapID -> name (false: the client gave none)
local real -- the real deps, made once (their functions read the game when called)
function L.RealDeps()
	if real then return real end
	local deps = ns.FarmModel.Deps()
	deps.player = function()
		local skills = {}
		for _, prof in ipairs(Professions()) do
			for tab, line in pairs(L.SKILL_LINE) do
				if prof.line == line then skills[tab] = prof.skill or 0 end
			end
		end
		return { level = Plain(Call(UnitLevel, "player"), "number") or 1, skills = skills }
	end
	-- An item's name and icon (nil while the client has not loaded it; asked for once).
	deps.item = function(itemID)
		local name = names[itemID]
		local icon = C_Item and C_Item.GetItemIconByID and Plain(Call(C_Item.GetItemIconByID, itemID), "number")
		if not name then
			name = C_Item and C_Item.GetItemNameByID and Plain(Call(C_Item.GetItemNameByID, itemID), "string")
			if not name and C_Item and C_Item.GetItemInfo then name = Plain((Call(C_Item.GetItemInfo, itemID)), "string") end
			if name then names[itemID] = name
			elseif not asked[itemID] then
				asked[itemID] = true
				L.missing = true
				if C_Item and C_Item.RequestLoadItemDataByID then Call(C_Item.RequestLoadItemDataByID, itemID) end
			else
				L.missing = true
			end
		end
		return name, icon or 134400
	end
	deps.zone = function(uiMap)
		local hit = zoneNames[uiMap]
		if hit ~= nil then return hit or nil end
		local info = C_Map and C_Map.GetMapInfo and Call(C_Map.GetMapInfo, uiMap)
		local name = type(info) == "table" and Plain(info.name, "string") or nil
		zoneNames[uiMap] = name or false
		return name
	end
	deps.zoneLevels = function(uiMap)
		local Z = ns.ZoneLevels
		if Z and Z.Range then return Z.Range(uiMap) end
		return nil
	end
	real = deps
	return deps
end

function L.Deps() return L.deps or L.RealDeps() end
-- A name arrived (GET_ITEM_INFO_RECEIVED): it is read again at the next look.
function L.Arrived(itemID) if itemID then asked[itemID] = nil end end

--------------------------------------------------------------------------------
-- The pack and its index
--------------------------------------------------------------------------------

local pack, index
local why

local REASONS = {
	NO_INDEX = "the farming data was loaded before the window could list it (/reload, then open Farming)",
}
function L.WhyText(reason)
	reason = reason or why
	if reason == nil then return nil end
	if REASONS[reason] then return "Farming data: " .. REASONS[reason] end
	return ns.FarmData.WhyText(reason)
end

-- Loads the pack (never in combat) and keeps the table for the lists; true, or false and the reason.
function L.Load()
	local FD = ns.FarmData
	if pack and FD.Loaded() then return true end
	if not FD.Loaded() then pack, index = nil, nil end
	if FD.Pack then
		local ok, reason = FD.Load()
		if not ok then why = reason return false, reason end
		pack = FD.Pack()
	else
		if not FD.Loaded() then
			if InCombatLockdown() then return false, "COMBAT" end
			local api = C_AddOns
			-- (the addon's main chunk leaves the global; FD.Load takes it from there and clears it)
			if rawget(_G, "SpookieUI_FarmData") == nil and api and api.LoadAddOn and not (api.IsAddOnLoaded and Call(api.IsAddOnLoaded, FD.ADDON)) then
				pcall(api.LoadAddOn, FD.ADDON)
			end
			local global = rawget(_G, "SpookieUI_FarmData")
			local ok, reason = FD.Load()
			if not ok then why = reason return false, reason end
			if type(global) == "table" then pack = global end
		end
	end
	if type(pack) ~= "table" or type(pack.rows) ~= "table" then
		pack = nil
		why = "NO_INDEX"
		return false, why
	end
	why, index = nil, nil
	return true
end
function L.Why() return why end

local function Key(r) -- a pack row's place key
	local where = r.zone and tostring(r.zone) or (r.instance and ("i" .. r.instance)) or nil
	if not where then return nil end
	if r.kind == "d" or r.kind == "s" then return r.kind .. ":" .. r.id .. ":" .. where end
	if r.kind == "h" or r.kind == "m" then return r.kind .. ":" .. where end
	if r.kind == "f" or r.kind == "p" then return r.kind .. ":" .. r.id .. ":" .. where end
	return nil
end

-- Every place of the five tabs (the pack's place lines) and every material per tab kind (its rows), made once per pack.
-- A place: { key, tab, kind, id, zone, instance, instanceKind, name, up, respawn, loot (its loot key), skill (a skin's;
-- fishing: the skill that lands every cast), base (fishing base skill), catches (a pool's), subzones (open water),
-- nodes (herbs, ores: { id, name, skill, points (its real spawn count in the zone), up, respawn, loot, items }) }.
local function Index()
	if index then return index end
	local FD, M = ns.FarmData, ns.FarmModel
	index = { places = {}, list = { mobs = {}, skin = {}, herb = {}, mine = {}, fish = {} }, materials = {}, ofTab = { mobs = {}, skin = {}, herb = {}, mine = {}, fish = {} } }
	local objects = pack.objects or {}
	for _, p in ipairs(FD.Places() or {}) do
		local tab = TAB_OF_KIND[p.kind]
		local where = p.zone and tostring(p.zone) or ("i" .. p.instance)
		local nodeKind = p.kind == "h" or p.kind == "m"
		local key = nodeKind and (p.kind .. ":" .. where) or (p.kind .. ":" .. p.id .. ":" .. where)
		local place = index.places[key]
		if not place then
			place = { key = key, tab = tab, kind = p.kind, id = p.id, zone = p.zone, instance = p.instance, nodes = {} }
			if p.instance then
				local inst = FD.Instance(p.instance)
				place.instanceKind = inst and inst.kind or "dungeon"
			end
			index.places[key] = place
			local list = index.list[tab]
			list[#list + 1] = place
		end
		if nodeKind then
			local node = { id = p.id, name = objects[p.id], skill = p.skill, points = p.spots or 0, up = p.up, respawn = p.respawn, loot = p.loot,
				items = FD.Loot(p.loot) }
			place.nodes[p.id] = node
			place.nodes[#place.nodes + 1] = node
		else
			place.up, place.respawn, place.loot, place.catches = p.up, p.respawn, p.loot, p.catches
			if p.kind == "s" then place.skill = p.skill end
			if p.kind == "f" or p.kind == "p" then
				place.base = p.skill
				place.skill = p.skill and math.max(1, p.skill + M.LAND_ALL) or nil
			end
			if p.kind == "f" then place.subzones = pack.areas and pack.areas[p.id] or "" end
			if p.kind == "p" then place.name = objects[p.id] end
			if p.kind == "d" or p.kind == "s" then local npc = FD.Npc(p.id) place.name = npc and npc.name end
		end
	end
	local ids = {}
	for itemID in pairs(pack.rows) do ids[#ids + 1] = itemID end
	table.sort(ids)
	for _, itemID in ipairs(ids) do
		index.materials[#index.materials + 1] = itemID
		local seenTab = {}
		for _, r in ipairs(FD.Rows(itemID) or {}) do
			local tab = TAB_OF_KIND[r.kind]
			if tab and not seenTab[tab] then
				seenTab[tab] = true
				local list = index.ofTab[tab]
				list[#list + 1] = itemID
			end
		end
	end
	return index
end

--------------------------------------------------------------------------------
-- The player's own loot per source (the recorder's totals; one read per recorder change). Their pace is never read.
--------------------------------------------------------------------------------

local own, ownAt
-- { totals = R.Totals() }
local function Own()
	local R = ns.FarmRecorder
	local version = R.Version()
	if own and ownAt == version then return own end
	own = { totals = R.Totals() }
	ownAt = version
	return own
end

-- The fishing totals of an area (the recorder keys a catch by its place and sub-zone): every "f:<zone>:<sub>" whose
-- sub-zone is one of the area's (or any, for an area that is the whole zone).
local function FishTotals(place, totals)
	local R = ns.FarmRecorder
	local subs
	if place.subzones and place.subzones ~= "" then
		subs = {}
		for s in place.subzones:gmatch("[^,]+") do subs[strtrim(s)] = true end
	end
	local sum
	for key, t in pairs(totals) do
		local kind, zone, sub = R.ParseSource(key)
		if kind == "f" and zone == tostring(place.zone) and (not subs or subs[sub or ""]) then
			sum = sum or {}
			R.Fold(sum, { [key] = t })
		end
	end
	if not sum then return nil end
	local out = { t = 0, c = 0, i = {}, h = {} }
	for _, t in pairs(sum) do
		out.t, out.c = out.t + t.t, out.c + t.c
		for id, n in pairs(t.i) do out.i[id] = (out.i[id] or 0) + n end
		for id, n in pairs(t.h) do out.h[id] = (out.h[id] or 0) + n end
	end
	return out
end

-- A place's own totals (nil when none): the source's, or for a herb / ore zone each node kind's.
local function SourceTotals(place, totals, nodeID)
	if place.kind == "f" then return FishTotals(place, totals) end
	if place.kind == "h" or place.kind == "m" then return totals[place.kind .. (nodeID or 0)] end
	return totals[place.kind .. place.id]
end

--------------------------------------------------------------------------------
-- A place's numbers
--------------------------------------------------------------------------------

-- One fill's item worth (Model.ItemValue once per item; the pack's sell price and quality when it names the item, so
-- the client is not asked about every item of every place): copper, how ("ah" / "vendor") or nil.
local function Worth(cache, itemID, deps)
	local hit = cache[itemID]
	if hit == nil then
		local sell, quality = ns.FarmData.Item(itemID)
		local value, how = ns.FarmModel.ItemValue(itemID, deps, quality, sell)
		hit = value and { value, how } or false
		cache[itemID] = hit
	end
	if hit then return hit[1], hit[2] end
	return nil
end

-- The worth of one try of a loot list (FD.Loot), its items added to the row's: copper (nil when no item has a known
-- worth), the items with no known worth, and the chance that a try gives none of the counted items. A conditional
-- item, or a seasonal one out of its season, counts nothing and is not listed.
local function LootWorth(row, list, cache, deps, now, share, nodeID)
	local FD = ns.FarmData
	local sum, known, unknown, any = 0, false, 0, 0
	for _, e in ipairs(list) do
		if not e.conditional and (not e.season or FD.InSeason(e.season, now)) then
			local perTry = e.chance * (e.count or 1)
			local each = Worth(cache, e.item, deps)
			if each then sum, known = sum + perTry * each, true else unknown = unknown + 1 end
			any = any + e.chance
			row.items[#row.items + 1] = { item = e.item, share = share, perTry = perTry, chance = e.chance, count = e.count, estimate = e.estimate, node = nodeID }
		end
	end
	return known and sum or nil, unknown, math.max(0, 1 - any)
end

-- Whether a place (or a node kind of a herb / ore zone) is for this player: level and skill.
local function NodeFits(node, skill) return not node.skill or (skill and node.skill <= skill) end

function L.Fits(place, player, opts)
	if place.instance and not opts.dungeons then return false end
	if not opts.only then return true end
	local tab = place.tab
	if tab == "mobs" or tab == "skin" then
		local npc = ns.FarmData.Npc(place.id)
		if npc and npc.minLevel and npc.minLevel - player.level >= L.RED_LEVELS then return false end
		-- an elite, a rare or a boss (the pack's rank 1-4) is not what one player farms for an hour: Only what I can do
		-- leaves it out (off, it shows with the rest)
		if npc and (npc.rank or 0) > 0 then return false end
	end
	if tab == "skin" then
		local skill = player.skills[tab]
		if not skill then return false end
		if place.skill and place.skill > skill then return false end
	end
	if tab == "fish" then
		local skill = player.skills[tab]
		if not skill then return false end
		local landing = ns.FarmModel.Landing(skill, place.base)
		if landing and landing < L.LAND_MIN then return false end
	end
	if tab == "herb" or tab == "mine" then
		local skill = player.skills[tab]
		if not skill then return false end
		for _, node in ipairs(place.nodes) do if NodeFits(node, skill) then return true end end
		return false
	end
	return true
end

-- The numbers of one place under the filters: a new row table (the window's list keeps its own copies).
-- { place, tab, key, name, zone, zoneName, level = { lo, hi } or nil, skill, perHour (the data's pace, nil = not known),
-- value (copper a try), gold (copper an hour) or nil, partial (items with no worth), items = { { item, share, perTry,
-- chance, count, estimate, each, worth } } best first (the tooltip's lines), best (the item worth most here), coin (a
-- try's coin), other (a try's long-tail loot at vendor), missing (fishing: the share of catches the data has no item
-- for), landing (fishing: the share of casts that land) }
function L.PlaceRow(place, player, opts, deps, cache)
	local FD, M = ns.FarmData, ns.FarmModel
	local o = Own()
	local now = deps.now and deps.now() or nil
	local row = { place = place, tab = place.tab, key = place.key, kind = place.kind, items = {}, zone = place.zone, instance = place.instance }
	-- Name and where.
	if place.tab == "mobs" or place.tab == "skin" then
		local npc = FD.Npc(place.id)
		row.name = (npc and npc.name) or place.name or ("Creature " .. place.id)
		if npc and npc.minLevel then row.level = { npc.minLevel, npc.maxLevel or npc.minLevel } end
		row.npc = npc
	elseif place.kind == "f" then
		local first = place.subzones and place.subzones:match("^%s*([^,]+)")
		row.name = first and strtrim(first) or nil
		row.water = "Open"
	elseif place.kind == "p" then
		row.name = place.name or "Pool"
		row.water = "Pools"
	end
	if place.zone then
		row.zoneName = deps.zone(place.zone)
		if not row.level and deps.zoneLevels then
			local lo, hi = deps.zoneLevels(place.zone)
			if lo then row.level = { lo, hi } end
		end
	elseif place.instance then
		local inst = FD.Instance(place.instance)
		row.zoneName = inst and inst.name or ("Instance " .. place.instance)
		row.instanceKind = inst and inst.kind or place.instanceKind
	end
	if place.tab == "herb" or place.tab == "mine" then
		row.name, row.zoneName = row.zoneName, nil
	end
	if not row.name then row.name, row.zoneName = row.zoneName or "?", nil end
	-- Worth of one try.
	local skillMe = player.skills[place.tab]
	local value, unknown, coin, other = nil, 0, nil, 0
	local function Add(v) if v then value = (value or 0) + v end end
	local nodes = {}
	if place.kind == "h" or place.kind == "m" then
		local total = 0
		for _, node in ipairs(place.nodes) do
			if not opts.only or NodeFits(node, skillMe) then nodes[#nodes + 1] = node total = total + math.max(node.points, 0) end
		end
		row.skill = nil
		for _, node in ipairs(nodes) do
			local share = total > 0 and node.points / total or 1 / #nodes
			local totals = SourceTotals(place, o.totals, node.id)
			local each, unk
			if totals and (totals.t or 0) >= M.UNCERTAIN then
				each, unk = M.ValuePerTry(totals, deps)
				for id, n in pairs(totals.i or {}) do row.items[#row.items + 1] = { item = id, share = share, perTry = n / totals.t, own = true } end
			else
				each, unk = LootWorth(row, node.items, cache, deps, now, share, node.id)
				local tail = FD.Other(node.loot)
				if tail then each, other = (each or 0) + tail, other + share * tail end
			end
			unknown = unknown + (unk or 0)
			if each then Add(share * each) end
			if node.skill and (not row.skill or node.skill > row.skill) then row.skill = node.skill end
		end
		row.nodes = #nodes
	else
		row.skill = place.skill
		local totals = SourceTotals(place, o.totals)
		if totals and (totals.t or 0) >= M.UNCERTAIN then
			local each, unk = M.ValuePerTry(totals, deps)
			value, unknown, row.ownValue = each, unk or 0, true
			for id, n in pairs(totals.i or {}) do row.items[#row.items + 1] = { item = id, perTry = n / totals.t, own = true } end
			coin = (totals.c or 0) / totals.t
		else
			-- (a skin place: the skins, then the kill's own loot and coin)
			local keys = { place.loot }
			if place.kind == "s" then keys[2] = "n" .. place.id end
			for _, key in ipairs(keys) do
				local each, unk, missing = LootWorth(row, FD.Loot(key), cache, deps, now)
				Add(each)
				unknown = unknown + unk
				local tail = FD.Other(key)
				if tail then Add(tail) other = other + tail end
				if (place.kind == "f" or place.kind == "p") and missing > 0.05 then row.missing = missing end
			end
			if (place.kind == "d" or place.kind == "s") and row.npc and row.npc.coinMin then
				coin = (row.npc.coinMin + (row.npc.coinMax or row.npc.coinMin)) / 2
				Add(coin)
			end
		end
	end
	row.coin = coin
	row.other = other > 0 and other or nil
	row.partial = unknown
	-- Each item's worth, the best first.
	for _, it in ipairs(row.items) do
		it.each, it.how = Worth(cache, it.item, deps)
		it.worth = it.each and (it.perTry or 0) * (it.share or 1) * it.each or nil
	end
	table.sort(row.items, function(a, b)
		local wa, wb = a.worth or -1, b.worth or -1
		if wa ~= wb then return wa > wb end
		return (a.perTry or 0) > (b.perTry or 0)
	end)
	row.best = row.items[1] and row.items[1].item or nil
	-- Tries an hour, from the data alone (never the player's own pace).
	local pace
	if place.kind == "f" or place.kind == "p" then row.landing = M.Landing(skillMe, place.base) end
	if place.kind == "f" then
		pace = M.FishPace(row.landing) -- (open water is never used up: a dungeon's too)
	elseif place.instance then
		pace = nil -- an instance resets, it does not respawn: its spawn times say nothing about an hour
	elseif place.kind == "p" then
		pace = M.PoolPace(place.up, place.respawn, place.catches, row.landing)
	elseif place.kind == "h" or place.kind == "m" then
		pace = M.NodePace(nodes, place.kind == "h" and "herb" or "ore")
	else
		pace = M.KillPace(place.up, place.respawn, row.npc and row.npc.rank)
	end
	row.perHour = pace
	row.value = value
	row.gold = M.GoldPerHour(value, pace)
	return row
end

--------------------------------------------------------------------------------
-- The lists
--------------------------------------------------------------------------------

local function Lower(s) return (s or ""):lower() end

local function Matches(text, q)
	return q == "" or (text ~= nil and Lower(text):find(q, 1, true) ~= nil)
end

-- Best gold an hour first; rows with no gold (no pace or no worth known) after them, by their worth a try.
local function ByGold(a, b)
	local ga, gb = a.gold or -1, b.gold or -1
	if ga ~= gb then return ga > gb end
	local va, vb = a.value or -1, b.value or -1
	if va ~= vb then return va > vb end
	return Lower(a.name) < Lower(b.name)
end

-- A tab's place rows (filters applied, best gold first).
function L.PlaceRows(tab, opts, deps, cache)
	local idx = Index()
	local player = opts.player or deps.player()
	local out = {}
	for _, place in ipairs(idx.list[tab] or {}) do
		if (place.zone or place.instance) and L.Fits(place, player, opts) then
			out[#out + 1] = L.PlaceRow(place, player, opts, deps, cache)
		end
	end
	table.sort(out, ByGold)
	return out
end

-- A tab's item rows: each material once, at the place that gives the most of it an hour (a place with no pace after
-- those, by the most of it a try). How much of it a try: the place row's items (every node kind with its share, the
-- mean counts), so it is the same number the place's tooltip gives.
function L.ItemRows(tab, opts, deps, cache, placeRows)
	local idx = Index()
	local byKey = {}
	for _, row in ipairs(placeRows) do byKey[row.key] = row end
	local out = {}
	local function Better(a, b) -- a better than b
		if not b then return true end
		if (a.perHour ~= nil) ~= (b.perHour ~= nil) then return a.perHour ~= nil end
		if a.perHour then return a.perHour > b.perHour end
		return a.perTry > b.perTry
	end
	for _, itemID in ipairs(idx.ofTab[tab] or {}) do
		local best
		local seen = {}
		for _, r in ipairs(ns.FarmData.Rows(itemID) or {}) do
			if TAB_OF_KIND[r.kind] == tab then
				local pr = byKey[Key(r) or ""]
				if pr and not seen[pr] then
					seen[pr] = true
					local perTry = 0
					for _, it in ipairs(pr.items) do
						if it.item == itemID then perTry = perTry + (it.perTry or 0) * (it.share or 1) end
					end
					if perTry > 0 then
						local cand = { place = pr, perTry = perTry, perHour = pr.perHour and pr.perHour * perTry or nil, chance = r.chance, skill = r.skill }
						if Better(cand, best) then best = cand end
					end
				end
			end
		end
		if best then
			local name, icon = deps.item(itemID)
			local each = Worth(cache, itemID, deps)
			out[#out + 1] = { key = "i:" .. itemID, item = itemID, name = name or ("Item " .. itemID), icon = icon, at = best.place,
				tab = tab, skill = best.skill or best.place.skill, chance = best.chance, perHour = best.perHour,
				each = each, gold = each and best.perHour and best.perHour * each or nil, value = each and best.perTry * each or nil,
				zoneName = best.place.zoneName, placeName = best.place.name }
		end
	end
	table.sort(out, ByGold)
	return out
end

-- The materials whose name holds the text, best match first (exact, start, a word's start, inside): { itemID, name }.
function L.Materials(text, deps, max)
	local q = Lower(strtrim(text or ""))
	if q == "" or not pack then return {} end
	local out = {}
	for _, itemID in ipairs(Index().materials) do
		local name = deps.item(itemID)
		if name then
			local n = Lower(name)
			local at = n:find(q, 1, true)
			if at then
				local rank = n == q and 1 or at == 1 and 2 or n:sub(at - 1, at - 1) == " " and 3 or 4
				out[#out + 1] = { item = itemID, name = name, rank = rank }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.name < b.name
	end)
	if max then for i = #out, max + 1, -1 do out[i] = nil end end
	return out
end

-- One material's sources (the All tab's item view): a row per pack row that passes the filters.
function L.SourceRows(itemID, opts, deps, cache)
	local FD, M = ns.FarmData, ns.FarmModel
	local idx = Index()
	local player = opts.player or deps.player()
	local totals = Own().totals
	local material = FD.Material(itemID)
	local out = {}
	local placeRows = {}
	for _, r in ipairs(FD.Rows(itemID) or {}) do
		local key = Key(r)
		local place = key and idx.places[key]
		local ok = not (r.instance and not opts.dungeons)
		if ok and place and opts.only then ok = L.Fits(place, player, opts) end
		if ok then
			local row = { key = "s:" .. r.kind .. r.id .. ":" .. tostring(r.zone or r.instance or ""), kind = r.kind, item = itemID, row = r, how = L.HOW[r.kind] or r.kind }
			if r.kind == "d" or r.kind == "s" then
				local npc = FD.Npc(r.id)
				row.name = (npc and npc.name) or r.name or ("Creature " .. r.id)
				if npc and npc.minLevel then row.level = { npc.minLevel, npc.maxLevel or npc.minLevel } end
			elseif r.kind == "f" then
				local first = r.subzones and r.subzones:match("^%s*([^,]+)")
				row.name = first and strtrim(first) or (r.zone and deps.zone(r.zone)) or "Fishing"
			else
				row.name = r.name or L.HOW[r.kind]
			end
			if r.zone then
				row.zoneName = deps.zone(r.zone)
				if not row.level and deps.zoneLevels then
					local lo, hi = deps.zoneLevels(r.zone)
					if lo then row.level = { lo, hi } end
				end
			elseif r.instance then
				local inst = FD.Instance(r.instance)
				row.zoneName = inst and inst.name or nil
			end
			row.top = material and material.top ~= nil and row.name == material.top or nil
			-- Own n/m: the source's tries and the tries that had the item.
			local t
			if place then t = SourceTotals(place, totals, r.id) else t = totals[r.kind .. r.id] end
			local n, m = M.OwnOf(t, itemID)
			row.chance = M.Chance(r.chance, n, m)
			-- The source's gold an hour: its place's.
			if place then
				local pr = placeRows[key]
				if not pr then pr = L.PlaceRow(place, player, opts, deps, cache) placeRows[key] = pr end
				row.gold, row.at, row.perHour = pr.gold, pr, pr.perHour
			end
			local c = row.chance
			row.sortKey = c.state == "classic" and c.classic or (c.state == "own" or c.state == "uncertain") and (c.low or 0) or (row.top and -1 or -2)
			out[#out + 1] = row
		end
	end
	table.sort(out, function(a, b)
		if a.sortKey ~= b.sortKey then return a.sortKey > b.sortKey end
		return ByGold(a, b)
	end)
	return out
end

-- The All tab's rows: every place of the five tabs, best gold first, at most ALL_MAX.
function L.AllRows(opts, deps, cache)
	local out = {}
	local player = opts.player or deps.player()
	for _, tab in ipairs({ "mobs", "skin", "herb", "mine", "fish" }) do
		local learned = tab == "mobs" or player.skills[tab] ~= nil
		if learned or not opts.only then
			for _, row in ipairs(L.PlaceRows(tab, opts, deps, cache)) do
				if row.gold or row.value then out[#out + 1] = row end
			end
		end
	end
	table.sort(out, ByGold)
	for i = #out, L.ALL_MAX + 1, -1 do out[i] = nil end
	return out
end

-- What the window shows for a tab: { layout, rows, empty = { text, icon } or nil, material = itemID (item view) }.
-- opts: tab, by ("place" / "item"), only, dungeons, search.
function L.Build(given, deps)
	deps = deps or L.Deps()
	local cache = {}
	local opts = {}
	for k, v in pairs(given) do opts[k] = v end
	local tab = opts.tab or "all"
	local q = Lower(strtrim(opts.search or ""))
	local out = { tab = tab }
	if tab == "history" then out.layout, out.rows = "hist", {} return out end
	local player = deps.player()
	opts.player = player
	if tab ~= "all" and tab ~= "mobs" and opts.only and not player.skills[tab] then
		out.layout = tab .. (opts.by == "item" and "-i" or "-p")
		out.rows = {}
		out.empty = { text = L.PROFESSION[tab] .. " not learned", icon = L.TRY[tab].icon }
		return out
	end
	if tab == "all" then
		if q ~= "" then
			local hits = L.Materials(q, deps, 1)
			-- a material only on its exact name or when one alone matches; else the places, filtered (the suggestions pick)
			if hits[1] and (hits[1].rank == 1 or #L.Materials(q, deps, 2) == 1) then
				out.layout, out.material = "item", hits[1].item
				out.rows = L.SourceRows(hits[1].item, opts, deps, cache)
				if #out.rows == 0 then
					local _, icon = deps.item(hits[1].item)
					out.empty = { text = hits[1].name .. ": no source with these filters", icon = icon }
				end
				return out
			end
		end
		out.layout = "all"
		local rows = L.AllRows(opts, deps, cache)
		if q ~= "" then
			local kept = {}
			for _, row in ipairs(rows) do
				local bestName = row.best and deps.item(row.best)
				if Matches(row.name, q) or Matches(row.zoneName, q) or Matches(bestName, q) then kept[#kept + 1] = row end
			end
			rows = kept
			if #rows == 0 then out.empty = { text = ('No material or place named "%s"'):format(strtrim(opts.search)) } end
		end
		out.rows = rows
		return out
	end
	local places = L.PlaceRows(tab, opts, deps, cache)
	if opts.by == "item" then
		out.layout = tab .. "-i"
		local rows = L.ItemRows(tab, opts, deps, cache, places)
		if q ~= "" then
			local kept = {}
			for _, row in ipairs(rows) do if Matches(row.name, q) then kept[#kept + 1] = row end end
			rows = kept
		end
		out.rows = rows
	else
		out.layout = tab .. "-p"
		if q ~= "" then
			local kept = {}
			for _, row in ipairs(places) do
				local hit = Matches(row.name, q) or Matches(row.zoneName, q)
				for _, it in ipairs(row.items) do if not hit then hit = Matches(deps.item(it.item), q) end end
				if hit then kept[#kept + 1] = row end
			end
			places = kept
		end
		out.rows = places
	end
	if #out.rows == 0 then
		out.empty = { text = q ~= "" and ('No place for "%s"'):format(strtrim(opts.search)) or "Nothing here with these filters" }
	end
	return out
end

-- docs/harness/farmingui.lua: as after a /reload.
function L.ForgetSession()
	pack, index, why, own, ownAt, real = nil, nil, nil, nil, nil, nil
	wipe(names)
	wipe(asked)
	wipe(zoneNames)
end
