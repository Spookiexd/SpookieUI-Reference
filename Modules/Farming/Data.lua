-- Farming's data (wave 1 of docs/plans/2026-11-20-farming-build.md): where each raw material comes from, in its own
-- load-on-demand addon, SpookieUI_Farming (Data/Farm.lua, about 1 MB, written by data-sources/build-farm-data.js).
-- Nobody pays for it at login: this file loads it (C_AddOns.LoadAddOn, as Modules/AuctionHouse/History.lua loads the
-- price history) the first time the Farming window or a material's tooltip asks, never in combat, once per session.
-- Farm.lua leaves its table in the global SpookieUI_FarmData; it is taken from there into this file and the global
-- cleared. A client that cannot load it (the folder not there, turned off in the AddOn list) gets FD.WhyText's line;
-- the recorder (Recorder.lua) does not need it and keeps recording.
--
-- The pack, format 2 (the data audit docs/audit/2026-11-22-farming-data.md; Farm.lua's header has the same). A pack of
-- another format (an old SpookieUI_Farming folder) is not read: FD.WhyText says to get the folder again.
--   rows[item]  "kind,id,zone,chance,skill,flags;..."  a material's top 20 sources (the item tooltip, By item, a searched
--               material's sources), best first (Classic chance x spawn points)
--     kind   d drop, s skin, h herb, m mine, f fish (id: a fishing place), p fish from a pool (id: its object),
--            o object (a chest, a crate)
--     zone   a uiMapID, "i<map>" an instance (inst[map] says dungeon or raid), or empty (no place known)
--     chance Classic's chance per corpse, node or cast in 0.001 % steps, or empty (no Classic value)
--     skill  the gather skill (a skin's is Classic's formula from the mob's level; fishing: the skill that lands every
--            cast, base + 95), or empty
--     flags  as loot's (e, c, S, W), r a source SpookieUI's recorders saw (no rate), w Wowhead names it (no rate)
--   places      "kind,id,zone,up,respawn,skill,spots,catches,loot" every place a tab lists (herbs and ores: one line per
--               node kind, a zone's lines are one place): up the spots up at a time, respawn their mean seconds (the pace
--               is worked out from these, Lists.lua; none given = not known), skill a skin's / node's skill or the
--               fishing base skill, spots a node kind's spots in its zone (its share), catches a pool's mean catches,
--               loot the loot key when it is not the kind's own (d n<id>, s s<id> + n<id>, h m p o<id>, f f<id>)
--   loot[key]   "item,chance,count,flags;..." a source's loot: chance in 0.001 % steps, count the mean count when it
--               drops (empty 1), flags e an equal split of a group's rest (an estimate: "~"), c conditional (a holiday,
--               a quest: listed, never in a value), S / W seasonal (seasons: only in its season)
--   other[key]  copper a try of the loot under the listed lines (world drops at a few hundredths of a percent), at vendor
--   items[id]   "sell price,quality" of every item in rows and loot (the worth without asking the client)
--   seasons     { S = { first day of the year, days }, W = ... }: Summer / Winter Season Fishing (game_event 36 / 35)
--   pts.n<id>_<uiMap> / pts.o<id>_<uiMap>  spawn points, 4 base-36 characters each: x then y in 0.1 % of the map
--   npcs[id] "name|min level|max level|rank|coin min|coin max", objects[id] name, areas[id] a fishing place's
--   subzones, inst[map] "d|name" / "r|name", new[item] a Forever-new material's "kinds|uiMapIDs|top source" (Wowhead)
local _, ns = ...

local Guard = ns.Guard("farming")

local FD = {}
ns.FarmData = FD
FD.ADDON = "SpookieUI_Farming"
FD.FORMAT = 2

-- The kinds of a source, by the letter the pack and the recorder use.
FD.KIND = { d = "drop", s = "skin", h = "herb", m = "mine", f = "fish", p = "pool", o = "object", k = "pickpocket" }

local data -- the pack, once loaded
local tried, why = false, nil

local REASONS = {
	MISSING = "the SpookieUI_Farming folder is not in your AddOns folder (it comes with SpookieUI; put it next to SpookieUI, then /reload)",
	DISABLED = "SpookieUI Farming is turned off in the AddOn list (turn it on, then /reload)",
	DEP_DISABLED = "SpookieUI Farming is turned off in the AddOn list (turn it on, then /reload)",
	NO_API = "this client cannot load addons on demand",
	NO_DATA = "SpookieUI Farming loaded without its data (get the folder again)",
	COMBAT = "it loads after combat",
	INTERFACE_VERSION = "SpookieUI Farming is out of date for this game version (get SpookieUI again, then /reload)",
	DEP_MISSING = "SpookieUI Farming needs SpookieUI, which is not loaded",
	CORRUPT = "the SpookieUI Farming folder is damaged (get it again with SpookieUI, then /reload)",
	OLD_DATA = "the SpookieUI_Farming folder in your AddOns folder is out of date (get it again with SpookieUI, put it next to SpookieUI, then /reload)",
}

-- One line for the player on why the data is not there (nil when it is).
function FD.WhyText(reason)
	reason = reason or why
	if reason == nil then return nil end
	-- (a reason the game gives that is not listed: one sentence that says what to do, the game's word in brackets)
	return "Farming data: " .. (REASONS[reason]
		or ("the game did not load SpookieUI Farming (%s) - check it is on in the AddOn list and up to date, then /reload"):format(tostring(reason)))
end

-- Loads the pack once per session; true when it is there, else false and the reason (REASONS' keys). Never in combat
-- (asked again after it); any other failure is not tried again until the next /reload.
function FD.Load()
	if data then return true end
	if tried then return false, why end
	if InCombatLockdown and InCombatLockdown() then return false, "COMBAT" end
	tried = true
	local api = C_AddOns
	if not (api and api.LoadAddOn) then
		why = "NO_API"
		return false, why
	end
	local loaded = api.IsAddOnLoaded and ns.Call(api.IsAddOnLoaded, FD.ADDON)
	if not loaded then
		local ok, done, reason = pcall(api.LoadAddOn, FD.ADDON)
		if not (ok and done) then
			why = ok and tostring(reason or "NOT_LOADED") or "ERROR"
			return false, why
		end
	end
	local pack = rawget(_G, "SpookieUI_FarmData")
	if type(pack) ~= "table" or type(pack.rows) ~= "table" then
		why = "NO_DATA"
		return false, why
	end
	if pack.version ~= FD.FORMAT or type(pack.places) ~= "table" or type(pack.loot) ~= "table" then
		rawset(_G, "SpookieUI_FarmData", nil)
		why = "OLD_DATA"
		return false, why
	end
	data = pack
	rawset(_G, "SpookieUI_FarmData", nil)
	FD.TakeExtra()
	why = nil
	return true
end

-- The hand-kept part (SpookieUI_Farming/Data/Extra.lua; an older folder has none): its loot, items and corrected drop
-- chances go into the pack, its farms, kill rates and Scarce list are read as FD.Extra().
local extra = {}
local scarce = {}
function FD.TakeExtra()
	local e = rawget(_G, "SpookieUI_FarmExtra")
	rawset(_G, "SpookieUI_FarmExtra", nil)
	extra = type(e) == "table" and e or {}
	wipe(scarce)
	for _, id in ipairs(extra.scarce or {}) do scarce[id] = true end
	data.items, data.other = data.items or {}, data.other or {}
	for id, packed in pairs(extra.items or {}) do data.items[id] = data.items[id] or packed end
	for key, packed in pairs(extra.loot or {}) do data.loot[key] = data.loot[key] or packed end
	for key, copper in pairs(extra.other or {}) do data.other[key] = data.other[key] or copper end
	-- (the creatures new on Forever, Data/New.lua: names, spots and the places the pack lacks)
	data.npcs, data.pts = data.npcs or {}, data.pts or {}
	for id, packed in pairs(extra.npcs or {}) do data.npcs[id] = data.npcs[id] or packed end
	for key, packed in pairs(extra.pts or {}) do data.pts[key] = data.pts[key] or packed end
	local have = {}
	for _, line in ipairs(extra.places and data.places or {}) do have[line:match("^%a,%d+,[^,]*") or ""] = true end
	for _, line in ipairs(extra.places or {}) do
		if not have[line:match("^%a,%d+,[^,]*")] then data.places[#data.places + 1] = line end
	end
end
function FD.Extra() return extra end
function FD.Scarce(itemID) return scarce[itemID] == true end

function FD.Loaded() return data ~= nil end
-- The pack's table as loaded (nil before): for the window's lists, whoever loaded it first. Shared: read it only.
function FD.Pack() return data end
function FD.Why() return why end

-- Unpacked rows per material (made once each).
local rowCache = {}
local npcCache = {}

-- A mob's facts: { name, minLevel, maxLevel, rank, coinMin, coinMax } (coin nil when Classic gives none).
function FD.Npc(id)
	if not data then return nil end
	local hit = npcCache[id]
	if hit ~= nil then return hit or nil end
	local packed = data.npcs and data.npcs[id]
	if type(packed) ~= "string" then npcCache[id] = false return nil end
	local name, lo, hi, rank, cmin, cmax = packed:match("^(.-)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
	if not name then npcCache[id] = false return nil end
	local info = { name = name, minLevel = tonumber(lo), maxLevel = tonumber(hi) or tonumber(lo), rank = tonumber(rank) or 0,
		coinMin = tonumber(cmin), coinMax = tonumber(cmax) }
	if (info.coinMin or 0) == 0 and (info.coinMax or 0) == 0 then info.coinMin, info.coinMax = nil, nil end
	npcCache[id] = info
	return info
end

-- An instance's { kind = "dungeon" | "raid", name }.
function FD.Instance(map)
	local packed = data and data.inst and data.inst[map]
	if type(packed) ~= "string" then return nil end
	local kind, name = packed:match("^(%a)|(.*)$")
	return { kind = kind == "r" and "raid" or "dungeon", name = name }
end

-- A material's rows, best first: { kind, id, zone (uiMapID or nil), instance (map or nil), instanceKind ("dungeon" /
-- "raid" / nil), chance (0-1 or nil), skill, conditional, estimate, season ("S" / "W" / nil), recorded, wowhead, name,
-- subzones (fishing) }.
function FD.Rows(itemID)
	if not data then return nil end
	local hit = rowCache[itemID]
	if hit then return hit end
	local out = {}
	local packed = data.rows[itemID]
	if type(packed) == "string" then
		for row in packed:gmatch("[^;]+") do
			local kind, id, zone, chance, skill, flags = row:match("^(%a),(%d+),([^,]*),([^,]*),([^,]*),(%a*)$")
			if kind then
				local r = { kind = kind, id = tonumber(id), chance = chance ~= "" and tonumber(chance) / 100000 or nil,
					skill = tonumber(skill), conditional = flags:find("c", 1, true) ~= nil, recorded = flags:find("r", 1, true) ~= nil,
					wowhead = flags:find("w", 1, true) ~= nil, estimate = flags:find("e", 1, true) ~= nil, season = flags:match("[SW]") }
				if zone:sub(1, 1) == "i" then
					r.instance = tonumber(zone:sub(2))
					local inst = FD.Instance(r.instance)
					r.instanceKind = inst and inst.kind or "dungeon"
				elseif zone ~= "" then
					r.zone = tonumber(zone)
				end
				if kind == "f" then
					r.name = "Fishing"
					r.subzones = data.areas and data.areas[r.id] or ""
				elseif kind == "p" or kind == "h" or kind == "m" or kind == "o" then
					r.name = data.objects and data.objects[r.id]
				else
					local npc = FD.Npc(r.id)
					r.name = npc and npc.name
				end
				out[#out + 1] = r
			end
		end
	end
	rowCache[itemID] = out
	return out
end

-- Classic's chance for one source of a material (kind letter and id), or nil.
function FD.ClassicChance(itemID, kind, id)
	for _, r in ipairs(FD.Rows(itemID) or {}) do
		if r.kind == kind and r.id == id and r.chance then return r.chance end
	end
	return nil
end

-- Every place line, unpacked once: { kind, id, zone or instance, up, respawn, skill, spots, catches, loot (the loot
-- key) }; up / respawn nil when the pace is not known (a recorded or Wowhead source, no Classic spawn).
local places
local OWN_LOOT = { d = "n", s = "s", h = "o", m = "o", p = "o", f = "f" }
-- (tick: called every 100 lines, a list built over several frames gives the frame back there)
function FD.Places(tick)
	if not data then return nil end
	if places then return places end
	local places_ = {}
	for n, line in ipairs(data.places) do
		if tick and n % 100 == 0 then tick() end
		local f = {}
		for v in (line .. ","):gmatch("([^,]*),") do f[#f + 1] = v end
		local kind, id = f[1], tonumber(f[2])
		if OWN_LOOT[kind] and id then
			local p = { kind = kind, id = id, up = tonumber(f[4] or ""), respawn = tonumber(f[5] or ""), skill = tonumber(f[6] or ""),
				spots = tonumber(f[7] or ""), catches = tonumber(f[8] or "") }
			p.loot = (f[9] and f[9] ~= "") and f[9] or (OWN_LOOT[kind] .. id)
			local zone = f[3] or ""
			if zone:sub(1, 1) == "i" then p.instance = tonumber(zone:sub(2)) else p.zone = tonumber(zone) end
			if p.zone or p.instance then places_[#places_ + 1] = p end
		end
	end
	places = places_
	return places
end

-- A source's loot by its key: { { item, chance (0-1), count (mean when it drops), estimate, conditional, season } },
-- most likely first; an empty list for a key with none.
local lootCache = {}
function FD.Loot(key)
	if not (data and key) then return {} end
	local hit = lootCache[key]
	if hit then return hit end
	local out = {}
	local packed = data.loot[key]
	local fixed = extra.chance and extra.chance[key]
	if type(packed) == "string" then
		for entry in packed:gmatch("[^;]+") do
			local item, chance, count, flags = entry:match("^(%d+),(%d+),?([%d%.]*),?(%a*)$")
			if item then
				item = tonumber(item)
				out[#out + 1] = { item = item, chance = fixed and fixed[item] or tonumber(chance) / 100000, count = tonumber(count) or 1,
					estimate = flags:find("e", 1, true) ~= nil, conditional = flags:find("c", 1, true) ~= nil, season = flags:match("[SW]") }
			end
		end
	end
	lootCache[key] = out
	return out
end

-- The copper a try of a source's loot under its listed lines (vendor prices), or nil.
function FD.Other(key)
	local v = data and data.other and key and data.other[key]
	return type(v) == "number" and v or nil
end

-- An item's sell price and quality as the pack has them (nil, nil for an item it does not name).
function FD.Item(itemID)
	local packed = data and data.items and data.items[itemID]
	if type(packed) ~= "string" then return nil end
	local sell, quality = packed:match("^(%d+),(%d+)$")
	return tonumber(sell), tonumber(quality)
end

-- Whether a seasonal item ("S" summer, "W" winter) can come now: the season's days of the year (the pack's seasons).
function FD.InSeason(season, now)
	local s = data and data.seasons and data.seasons[season]
	if type(s) ~= "table" or not now then return true end
	local day = tonumber(date("%j", now))
	if not day then return true end
	return (day - s[1]) % 365 < s[2]
end

-- A row's spawn points on its zone's map: { { x, y } } in 0-100 (empty for fishing, instances and no place).
local function B36(s) return tonumber(s, 36) or 0 end
function FD.Points(row)
	if not (data and row and row.zone and row.kind ~= "f") then return {} end
	local isObject = row.kind == "p" or row.kind == "h" or row.kind == "m" or row.kind == "o"
	local packed = data.pts and data.pts[(isObject and "o" or "n") .. row.id .. "_" .. row.zone]
	local out = {}
	if type(packed) ~= "string" then return out end
	for i = 1, #packed - 3, 4 do
		out[#out + 1] = { x = B36(packed:sub(i, i + 1)) / 10, y = B36(packed:sub(i + 2, i + 3)) / 10 }
	end
	return out
end

-- A Forever-new material: { new = true, kinds = { "d", "s" }, zones = { uiMapID }, top = "name" or nil }; nil for a
-- Classic one (or before the pack loaded).
function FD.Material(itemID)
	local packed = data and data.new and data.new[itemID]
	if type(packed) ~= "string" then return nil end
	local kinds, zones, top = packed:match("^([^|]*)|([^|]*)|(.*)$")
	local out = { new = true, kinds = {}, zones = {}, top = top ~= "" and top or nil }
	for k in (kinds or ""):gmatch("%a") do out.kinds[#out.kinds + 1] = k end
	for z in (zones or ""):gmatch("%d+") do out.zones[#out.zones + 1] = tonumber(z) end
	return out
end

-- docs/harness/farming.lua: as after a /reload (nothing loaded yet this session).
function FD.ForgetSession()
	data, tried, why, places = nil, false, nil, nil
	extra = {}
	wipe(scarce)
	wipe(rowCache)
	wipe(npcCache)
	wipe(lootCache)
end

-- /spookie probe farmdata: whether the data loads here, and one material's rows.
ns.Slash.Probe("farmdata", Guard(function(rest)
	local api = C_AddOns or {}
	local ok, reason = FD.Load()
	ns.Print(("farm data: exists %s, loaded %s%s"):format(tostring(ns.Call(api.DoesAddOnExist, FD.ADDON)), tostring(ok),
		reason and (" - " .. (FD.WhyText(reason) or reason)) or ""))
	local item = tonumber(rest)
	if ok and item then
		for i, r in ipairs(FD.Rows(item) or {}) do
			if i > 8 then break end
			ns.Print(("  %s %s %s zone %s chance %s skill %s"):format(FD.KIND[r.kind] or r.kind, tostring(r.name), tostring(r.id),
				tostring(r.zone or (r.instance and ("instance " .. r.instance)) or "-"), r.chance and ("%.2f%%"):format(r.chance * 100) or "-", tostring(r.skill or "-")))
		end
	end
end), "whether the Farming data loads; with an item ID, its first rows")
