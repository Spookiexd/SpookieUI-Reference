-- Professions: where a recipe not learned yet comes from (wave 9 spec section 2), the Recipes window's one list
-- (S.Groups, docs/mockups/professions-recipes-v2.html), what a crafted piece of gear is to you (S.Gear) and Guide
-- me (the arrow to the nearest NPC of a source, never the world map: rulebook "WorldMapFrame:SetMapID from addon code").
--   * Sources from Data/Professions.lua: trainers (by set), vendors of the pattern, drops (with chance), world drops,
--     quest rewards. Other-faction NPCs are left out (D7): a pattern only the other faction sells reads "Auction House"
--     (with its price when our scans know one); only when no source of yours or a neutral one has an NPC do the other
--     side's follow, last and dimmed with "(Alliance)" / "(Horde)" (2026-10-09); such a recipe is "Alliance only".
--     Your side's NPCs come before neutral ones; Forever's own NPCs get their side from P.NpcSide (the data says "N").
--   * The required skill is the data's guess until a trainer is seen: at a profession trainer (IsTradeskillTrainer),
--     once on TRAINER_SHOW (never on TRAINER_UPDATE: rulebook "Ask for data once"), each service's
--     GetTrainerServiceSkillReq is read and kept account-wide (trainerSeen) - read only: nothing is selected, bought or
--     filtered. Forever's GetTrainerServiceInfo returns differ in order from classic's: its kind is found by value.
local _, ns = ...

local P = ns.Professions
local Guard = ns.Guard("professions sources")
local Plain, Call = P.Plain, P.Call

local S = {}
ns.ProfessionSources = S

local KIND_ORDER = { trainer = 1, vendor = 2, quest = 3, drop = 4, world = 5, ah = 6, hint = 7 }
S.KINDS = { "trainer", "vendor", "drop", "quest", "world", "ah" }
S.KIND_LABEL = { trainer = "Trainer", vendor = "Vendor", drop = "Drop", quest = "Quest", world = "World drop", ah = "Auction House", hint = "Source" }
-- A hint (Data token H<code>, 2026-10-09): Wowhead Forever's source code for how a recipe is learned when no NPC is known.
S.HINT_LABEL = { [2] = "Drop", [4] = "Quest", [5] = "Vendor", [6] = "Trainer", [7] = "Discovery", [11] = "World event",
	[12] = "Achievement", [16] = "Fishing", [21] = "Pickpocketing" }

--------------------------------------------------------------------------------
-- Names (spell names come from the client's tables at once; the data's item name otherwise)
--------------------------------------------------------------------------------

local names = {}
function S.Name(recipe)
	if names[recipe.spell] then return names[recipe.spell] end
	local name = C_Spell and Plain(Call(C_Spell.GetSpellName, recipe.spell), "string")
	if not name or name == "" then
		local item = recipe.item and P.Item(recipe.item)
		name = item and item.name or ("Recipe " .. recipe.spell)
	end
	names[recipe.spell] = name
	return name
end

-- An item neither the data nor the client's cache knows yet is asked of the client once; the Recipes window redraws
-- when it answers (RecipesDetail.lua D.Wait, read at call time: it loads after this file). Until then a neutral name,
-- never the raw ID (the user, 2026-10-14: "...").
S.UNKNOWN_ITEM = "Unknown item"
local loadAsked = {}
function S.ItemName(id)
	local item = P.Item(id)
	if item and item.name then return item.name end
	local name = C_Item and Plain(Call(C_Item.GetItemNameByID, id), "string")
	if name then return name end
	if type(id) == "number" and not loadAsked[id] and C_Item and C_Item.RequestLoadItemDataByID then
		loadAsked[id] = true
		Call(C_Item.RequestLoadItemDataByID, id)
		local D = ns.RecipesDetail
		if D and D.Wait then D.Wait(id) end
	end
	return S.UNKNOWN_ITEM
end

--------------------------------------------------------------------------------
-- Places and distance
--------------------------------------------------------------------------------

local function Side() return ns.MySide and ns.MySide() or "H" end

function S.SideOK(npc, side)
	if not npc then return false end
	side = side or Side()
	return npc.side == "N" or npc.side == side
end

-- The player's world position: { c, wx, wy } or nil (a test may give its own through opts.from).
function S.From()
	if ns.Nav and ns.Nav.PlayerWorldPosition then
		local c, x, y = ns.Nav.PlayerWorldPosition()
		if c then return { c = c, wx = x, wy = y } end
	end
	return nil
end

local function Straight(npc, from)
	if not (npc.c and npc.x and npc.y) then return math.huge end
	if not from then return 1e8 end
	if npc.c ~= from.c then return 1e9 end
	local dx, dy = npc.x - from.wx, npc.y - from.wy
	return math.sqrt(dx * dx + dy * dy)
end

-- Your side's NPCs before neutral ones (2026-10-09: an Orgrimmar trainer before a Booty Bay one, wherever you stand);
-- the other side's never reach a list of yours (S.Nearest filters them; S.BuildOptions keeps them apart).
local function SideRank(npc, side) return npc.side == side and 1 or (npc.side == "N" and 2 or 3) end

-- NPC entries -> NPC tables of your side (or neutral), your side's first, then nearest first by travel time
-- (Nav.Nearest: the route planner's quick estimate for the closest, the straight line after them; your continent
-- first, by name on a tie). opts.other: the other side's NPCs only (a recipe nobody of yours or neutral teaches).
function S.Nearest(entries, opts)
	opts = opts or {}
	local side, from = opts.side or Side(), opts.from or S.From()
	local list = {}
	for _, entry in ipairs(entries or {}) do
		local npc = type(entry) == "table" and entry or P.Npc(entry)
		if npc and (S.SideOK(npc, side) ~= (opts.other == true)) then
			npc.distance = Straight(npc, from)
			list[#list + 1] = npc
		end
	end
	if not (ns.Nav and ns.Nav.Nearest) then
		table.sort(list, function(a, b)
			if a.distance ~= b.distance then return a.distance < b.distance end
			return (a.name or "") < (b.name or "")
		end)
	else
		local ranked = ns.Nav.Nearest(list, { from = from, place = function(npc) return S.HasPlace(npc) and { c = npc.c, wx = npc.x, wy = npc.y } or nil end,
			tie = function(a, b) return (a.name or "") < (b.name or "") end, continentFirst = true })
		for i, entry in ipairs(ranked) do list[i] = entry.item end
	end
	-- Your side before neutral, the travel order kept inside each (a stable sort by index).
	local order = {}
	for i, npc in ipairs(list) do order[npc] = i end
	table.sort(list, function(a, b)
		local ra, rb = SideRank(a, side), SideRank(b, side)
		if ra ~= rb then return ra < rb end
		return order[a] < order[b]
	end)
	return list
end

function S.HasPlace(npc) return npc and npc.c ~= nil and npc.x ~= nil and npc.y ~= nil end

function S.Place(npc, role)
	if not S.HasPlace(npc) then return nil end
	return { c = npc.c, wx = npc.x, wy = npc.y, wz = npc.z, title = npc.name, note = role or "Professions",
		npc = { name = npc.name, role = role } }
end

-- The detour ends with that NPC's window (a trainer's or a vendor's, within 40 yards of its place). Listened to only
-- once a detour of ours started, until a window closes with none of ours held (plan 2026-10-12 Task 28).
local detourEvents = CreateFrame("Frame")
local function OursHeld()
	local opts = ns.Nav and ns.Nav.InDetour and ns.Nav.InDetour()
	return type(opts) == "table" and opts.kind == "profGuide"
end
detourEvents:SetScript("OnEvent", Guard(function(self)
	if not OursHeld() then self:UnregisterAllEvents() return end
	ns.Nav.EndDetourNear("profGuide")
end))
-- A "profGuide" detour started (here, or the crates' camp in Crates.lua): ok passes through.
function S.DetourStarted(ok)
	if ok then
		detourEvents:RegisterEvent("TRAINER_CLOSED")
		detourEvents:RegisterEvent("MERCHANT_CLOSED")
	end
	return ok
end

-- The arrow to an NPC (a detour held there, the target before it back after its window closes). False when the arrow
-- is off or the NPC has no place; said in chat either way.
function S.Guide(npc, role)
	if not ns.Nav then return false end
	return S.DetourStarted(ns.Nav.GuideTo(S.Place(npc, role), { who = "guide", kind = "profGuide", name = tostring(npc and npc.name or "this"), why = npc and npc.zone }))
end

--------------------------------------------------------------------------------
-- A recipe's sources as the window shows them
--------------------------------------------------------------------------------

-- The skill a recipe needs: a trainer's answer beats the data's guess.
function S.Required(recipe)
	local db = P.DB()
	local seen = db and type(db.trainerSeen) == "table" and db.trainerSeen[recipe.spell]
	if type(seen) == "number" then return seen end
	return recipe.req or 1
end

-- The Auction House price of an item from our scans: copper, the scan's time (or nil), its day, the units listed.
function S.AuctionPrice(itemID)
	local A = ns.Auction
	if not (itemID and A and A.Latest) then return nil end
	local ok, entry = pcall(A.Latest, tostring(itemID))
	if not (ok and type(entry) == "table" and type(entry.price) == "number") then return nil end
	return entry.price, entry.at, entry.day, entry.units
end

-- Which kinds show: the page's Sources choice, then the window's Filter menu.
function S.KindShown(kind, db)
	db = db or P.DB() or {}
	if db.sources == "trainerVendor" and kind ~= "trainer" and kind ~= "vendor" then return false end
	local filter = type(db.recipesFilter) == "table" and db.recipesFilter or nil
	if filter and filter[kind] == false then return false end
	return true
end

-- Everything known about where a recipe comes from, for this side: a list of options, best first, each
-- { kind, npc (or nil), npcs (all places, nearest first), cost/price/chance/limited, text, guidable, why }.
-- Kept per recipe until the side, the place (to 100 yards), the filters or the generation change: typing in the search
-- redraws from here, never from the data (S.Invalidate after a scan, a trainer, a setting).
local optionCache, generation = {}, 0
-- A trainer set ranked once per position cell (100 yards), side and generation: every recipe of a profession asks
-- for the same few sets, and a ranking times up to 8 trainers (review 0.80.0: 482 recipes, one redraw).
local trainerRank = {}
-- optionCacheAll: the Not learned tab's options, every kind whatever the Filter menu says (S.Options opts.all).
local optionCacheAll = {}
function S.Invalidate() generation = generation + 1 optionCache = {} optionCacheAll = {} trainerRank = {} end

-- The trainers of a set, nearest first (S.Nearest), from the cache when you are still in the same 100-yard cell.
function S.NearestTrainers(set, side, from, other)
	side, from = side or Side(), from or S.From()
	local key = ("%s|%s|%s|%s|%s"):format(tostring(set), side, from and from.c or "-",
		from and (math.floor(from.wx / 100) .. ":" .. math.floor(from.wy / 100)) or "-", other and "o" or "")
	local list = trainerRank[key]
	if not list then
		list = S.Nearest(P.TrainerSet(set), { side = side, from = from, other = other })
		trainerRank[key] = list
	end
	return list
end
local function FilterSig(db)
	local f = type(db.recipesFilter) == "table" and db.recipesFilter or {}
	local parts = { tostring(db.sources) }
	for _, kind in ipairs(S.KINDS) do parts[#parts + 1] = f[kind] == false and "0" or "1" end
	return table.concat(parts)
end

local ALL_KINDS = { sources = "all", recipesFilter = {} }
-- The cache key of a recipe's options: the generation, side, place (to 100 yards) and filters. S.Groups works it out
-- once per list and hands it in (opts.cacheKey), not once per recipe (review 2026-10-11).
local function CacheKey(db, side, from)
	return ("%d|%s|%s|%s|%s"):format(generation, side, from and from.c or "-", from and (math.floor(from.wx / 100) .. ":" .. math.floor(from.wy / 100)) or "-", FilterSig(db))
end
function S.Options(recipe, opts)
	opts = opts or {}
	local db = opts.db or P.DB() or {}
	local side = opts.side or Side()
	local from = opts.from or S.From()
	if opts.all then db = ALL_KINDS end
	local cache = opts.all and optionCacheAll or optionCache
	local key = opts.cacheKey or CacheKey(db, side, from)
	local cached = cache[recipe.spell]
	if cached and cached.key == key and not opts.fresh then return cached.list end
	local list = S.BuildOptions(recipe, db, side, from)
	cache[recipe.spell] = { key = key, list = list }
	return list
end

S.SIDE_NAME = { A = "Alliance", H = "Horde" }

-- A Waylaid Crates camp vendor's price (an F source, 2026-10-13): "30 Merchant's Favor".
function S.FavorText(favor) return ("%d Merchant's Favor"):format(favor or 0) end

-- Options, best first: by kind (trainer, vendor, quest, drop, world drop, AH, hint), drops by chance, the rest by the
-- first NPC's side (yours, then neutral) and distance. The other side's trainers, vendors and quest givers (D7) are
-- left out; only when no source of yours or a neutral one has an NPC at all (an Alliance-only pattern: the Auction House
-- alone) do they follow, last, as other = true options: dimmed, "(Alliance)", never guided to (2026-10-09).
-- A creature of a raid that is not open yet (Data/RaidLoot.lua: open), by the place our data gives it: nobody can get
-- its drop (0.99.525, report 20261215-000010: "...").
local closedRaid
local function InClosedRaid(npc)
	if not closedRaid then
		closedRaid = {}
		for _, raid in pairs(ns.Data and ns.Data.RaidLoot or {}) do
			if type(raid) == "table" and raid.name and not raid.open then closedRaid[raid.name] = true end
		end
	end
	return npc.zone ~= nil and closedRaid[npc.zone] == true
end

function S.BuildOptions(recipe, db, side, from)
	local closed = false -- a drop left out: its raid is not open
	local out, others = {}, {}
	local ownSeller = false
	local otherSide = side == "A" and "H" or "A"
	local vendors, otherVendors -- vendors of one pattern: one option, your side first, then nearest
	local function AddVendor(list, npc, source, other)
		npc.distance, npc.limited, npc.price, npc.favor = Straight(npc, from), source.limited, source.price, source.favor
		local holder
		if other then holder = otherVendors else holder = vendors end
		if holder then holder.npcs[#holder.npcs + 1] = npc return end
		holder = { kind = "vendor", npcs = { npc }, npc = npc, price = source.price, limited = source.limited, favor = source.favor,
			other = other or nil }
		if other then otherVendors = holder else vendors = holder end
		list[#list + 1] = holder
	end
	for _, source in ipairs(recipe.sources or {}) do
		if source.kind == "trainer" then
			local npcs = S.NearestTrainers(source.set, side, from)
			if #npcs > 0 then
				ownSeller = true
				out[#out + 1] = { kind = "trainer", npcs = npcs, npc = npcs[1], cost = source.cost }
			else
				local theirs = S.NearestTrainers(source.set, side, from, true)
				if #theirs > 0 then others[#others + 1] = { kind = "trainer", npcs = theirs, npc = theirs[1], cost = source.cost, other = true } end
			end
		elseif source.kind == "vendor" then
			local npc = P.Npc(source.npc)
			if npc and S.SideOK(npc, side) then
				ownSeller = true
				AddVendor(out, npc, source, false)
			elseif npc then
				AddVendor(others, npc, source, true)
			end
		elseif source.kind == "drop" then
			local npc = P.Npc(source.npc)
			if npc and InClosedRaid(npc) then
				closed = true
			elseif npc then
				npc.distance = Straight(npc, from)
				out[#out + 1] = { kind = "drop", npcs = { npc }, npc = npc, chance = source.chance }
			end
		elseif source.kind == "quest" then
			local npc = source.npc and source.npc > 0 and P.Npc(source.npc) or nil
			if npc then npc.distance = Straight(npc, from) end
			if not npc or S.SideOK(npc, side) then
				out[#out + 1] = { kind = "quest", npcs = npc and { npc } or {}, npc = npc, quest = source.quest }
			else
				others[#others + 1] = { kind = "quest", npcs = { npc }, npc = npc, quest = source.quest, other = true }
			end
		elseif source.kind == "world" then
			out[#out + 1] = { kind = "world", npcs = {} }
		elseif source.kind == "hint" then
			out[#out + 1] = { kind = "hint", npcs = {}, code = source.code }
		end
	end
	for _, holder in ipairs({ vendors or false, otherVendors or false }) do
		if holder then
			holder.npcs = S.Nearest(holder.npcs, { side = side, from = from, other = holder.other })
			holder.npc = holder.npcs[1]
			holder.price, holder.limited, holder.favor = holder.npc.price, holder.npc.limited, holder.npc.favor
		end
	end
	-- Only from a raid that is not open: there is no pattern to sell either.
	if closed and #out == 0 and #others == 0 then return { closed = true } end
	-- No seller of your side but a pattern exists: the Auction House.
	if not ownSeller and recipe.recipeItem then
		local price, at = S.AuctionPrice(recipe.recipeItem)
		out[#out + 1] = { kind = "ah", npcs = {}, price = price, at = at }
	end
	local shown, withNpc = {}, false
	for _, option in ipairs(out) do
		if S.KindShown(option.kind, db) then
			option.guidable = option.npc ~= nil and S.HasPlace(option.npc)
			if not option.guidable then
				if option.kind == "world" then option.why = "World drops have no one place."
				elseif option.kind == "ah" then option.why = "Bought at the Auction House: no one place."
				elseif option.kind == "hint" then option.why = "Where is not known yet."
				elseif option.npc then option.why = (option.npc.zone and ("In " .. option.npc.zone .. ": ") or "") .. "no place on the map is known."
				else option.why = "No place on the map is known." end
			end
			if option.npc then withNpc = true end
			shown[#shown + 1] = option
		end
	end
	table.sort(shown, function(a, b)
		if KIND_ORDER[a.kind] ~= KIND_ORDER[b.kind] then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
		if a.kind == "drop" then return (a.chance or 0) > (b.chance or 0) end
		local ra, rb = a.npc and SideRank(a.npc, side) or 2, b.npc and SideRank(b.npc, side) or 2
		if ra ~= rb then return ra < rb end
		return (a.npc and a.npc.distance or math.huge) < (b.npc and b.npc.distance or math.huge)
	end)
	if not withNpc then
		table.sort(others, function(a, b) return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end)
		for _, option in ipairs(others) do
			if S.KindShown(option.kind, db) then
				option.guidable = false
				option.why = ("%s only: %s will not serve you."):format(S.SIDE_NAME[otherSide], option.npc.name)
				shown[#shown + 1] = option
			end
		end
	end
	return shown
end

local function Percent(chance)
	if chance >= 10 then return ("%d%%"):format(math.floor(chance + 0.5)) end
	if chance >= 1 then return ("%.1f%%"):format(chance) end
	return ("%.2f%%"):format(chance)
end
S.Percent = Percent

local function Who(npc)
	if not npc then return nil end
	if npc.zone and npc.zone ~= "" then return npc.name .. ", " .. npc.zone end
	return npc.name
end

-- The second line of a row (and the detail's Where lines): "Trainer · Magar, Orgrimmar · 2s".
local DOT = " \194\183 "
local Text
function S.Text(option)
	if not option then return "" end
	local text = Text(option)
	-- The other side's NPC (only when nothing of yours or neutral teaches it): said, and dimmed by the caller.
	if option.other and option.npc then text = text .. " (" .. (S.SIDE_NAME[option.npc.side] or "other side") .. ")" end
	return text
end
function Text(option)
	local kind = option.kind
	if kind == "trainer" then
		return "Trainer" .. DOT .. Who(option.npc) .. ((option.cost or 0) > 0 and (DOT .. P.Money(option.cost)) or "")
	elseif kind == "vendor" then
		local text = "Vendor" .. DOT .. Who(option.npc)
		if (option.favor or 0) > 0 then text = text .. DOT .. S.FavorText(option.favor)
		elseif (option.price or 0) > 0 then text = text .. DOT .. P.Money(option.price) end
		if option.limited then text = text .. DOT .. "Limited" end
		return text
	elseif kind == "drop" then
		return "Drop" .. DOT .. (option.npc and option.npc.name or "?") .. DOT .. Percent(option.chance or 0)
	elseif kind == "quest" then
		return "Quest" .. (option.npc and (DOT .. Who(option.npc)) or "")
	elseif kind == "world" then
		return "World drop" .. DOT .. "rare, from many creatures"
	elseif kind == "ah" then
		return "Auction House" .. (option.price and (DOT .. P.Money(option.price)) or "")
	elseif kind == "hint" then
		return (S.HINT_LABEL[option.code or 0] or "Source") .. DOT .. "where not known yet"
	end
	return ""
end

-- The detail's Where lines (2026-10-09, the Not learned tab): the row's text with the place in full - a drop's zone or
-- dungeon and chance, a quest's title, a trainer's or vendor's zone and price.
local function QuestTitle(id)
	local title = id and C_QuestLog and C_QuestLog.GetTitleForQuestID and Plain(Call(C_QuestLog.GetTitleForQuestID, id), "string")
	return (title and title ~= "") and title or nil
end
function S.LongText(option)
	if not option then return "" end
	local kind = option.kind
	if kind == "drop" then
		local npc = option.npc
		return "Drop" .. DOT .. (npc and Who(npc) or "?") .. ((option.chance or 0) > 0 and (DOT .. Percent(option.chance)) or "")
	elseif kind == "quest" then
		local title = QuestTitle(option.quest)
		return "Quest" .. DOT .. (title or ("quest " .. tostring(option.quest or "?"))) .. (option.npc and (DOT .. Who(option.npc)) or "")
	end
	return S.Text(option)
end

-- Another NPC of the same source, as a line of its own with the kind first like every source line (2026-10-09:
-- "Pawani · The Barrens" read as nothing): "Vendor · Pawani, The Barrens · 9s", "Trainer · Tepa, Thunder Bluff · 2s".
-- A vendor's price and "Limited" are that vendor's own.
function S.PlaceText(npc, option)
	if not option then return Who(npc) or "" end
	local copy = {}
	for k, v in pairs(option) do copy[k] = v end
	copy.npc = npc
	if option.kind == "vendor" then copy.price, copy.limited, copy.favor = npc.price or option.price, npc.limited, npc.favor or option.favor end
	return S.Text(copy)
end

--------------------------------------------------------------------------------
-- The one list (docs/mockups/professions-recipes-v2.html, spec "List"; the user, 2026-10-09: "To learn" and "Not
-- learned" are the same thing): Learn now, Higher skill, each later rank by name, Alliance / Horde only, Source not
-- known yet, Known
--------------------------------------------------------------------------------

-- What a crafted piece of gear is to this character: nil (not gear), { loading = true } (the client has not loaded
-- the item: asked once, rulebook "Ask for data once"), or { usable, levelShort, req, upgrade, worn (name of what you
-- wear there, nil: the slot is empty), slot (Gear's slot key), equipLoc, subType }.
-- usable: your class can wear its kind (ns.DungeonLoot.Usable) and your level is enough; upgrade: For me's rule
-- (ns.ForMe.ScoreLink: +3 % for its slot, else Gear.Gain). Cached per item until the gear, the level or the weights
-- change (S.ForgetGear).
local gearCache, gearAsked = {}, {}
function S.ForgetGear() gearCache = {} end
function S.Gear(itemID)
	if not itemID then return nil end
	local hit = gearCache[itemID]
	if hit ~= nil then return hit or nil end
	local G = ns.Gear
	if not (C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfo and G and G.IsGear) then return nil end
	local _, _, _, equipLoc = Call(C_Item.GetItemInfoInstant, itemID)
	equipLoc = Plain(equipLoc, "string")
	if not (equipLoc and G.IsGear(equipLoc)) then gearCache[itemID] = false return nil end
	local name, link, _, _, req, _, subType = Call(C_Item.GetItemInfo, itemID)
	name, link, req = Plain(name, "string"), Plain(link, "string"), Plain(req, "number")
	if not (name and link) then
		if not gearAsked[itemID] and C_Item.RequestLoadItemDataByID then
			gearAsked[itemID] = true
			Call(C_Item.RequestLoadItemDataByID, itemID)
			if ns.RecipesDetail then ns.RecipesDetail.Wait(itemID) end -- one redraw when it arrives (Recipes.lua)
		end
		return { loading = true }
	end
	local loot = ns.DungeonLoot
	local classOK = not (loot and loot.Usable and loot.Usable(itemID) == false)
	local levelShort = (req or 0) > P.Level()
	local out = { usable = classOK and not levelShort, classOK = classOK, levelShort = levelShort, req = req or 0, equipLoc = equipLoc,
		subType = Plain(subType, "string") }
	local forMe = ns.ForMe
	local score = forMe and forMe.ScoreLink and select(2, pcall(forMe.ScoreLink, link))
	if type(score) == "table" and score.loading then return { loading = true } end
	if type(score) == "table" then
		out.slot = score.slot
		out.upgrade = out.usable and score.pct ~= nil
	elseif G.Gain then
		local ok, pct, state = pcall(G.Gain, link)
		out.upgrade = ok and out.usable and pct ~= nil and state == "ok" or false
	end
	local inv = out.slot and G.INV and G.INV[out.slot]
	if inv and GetInventoryItemLink then
		local worn = Plain(GetInventoryItemLink("player", inv), "string")
		out.worn = worn and Plain(Call(C_Item.GetItemInfo, worn), "string") or nil
	end
	gearCache[itemID] = out
	return out
end

-- The groups' order and defaults: Learn now and Higher skill open, the next rank open, later ranks, Alliance / Horde
-- only, Source not known yet and Known folded. The old "Not for you" (report 2026-10-11: "what does Not for you mean?")
-- held two different things under one vague name: recipes only the other faction's NPCs teach ("na", titled by that
-- side) and recipes no source is known for at all ("unknown": Forever's new set pieces - Brawler's, Defender's ...
-- Leather Armor / Pants / Helm - have no pattern item, trainer, vendor, drop or quest in the client tables or on
-- Wowhead Forever as of 2026-10-11). Each has a one-line tip (S.GroupTip): the window shows it under the header.
S.GROUP_TITLE = { now = "Learn now", higher = "Higher skill", na = "Other faction only", unknown = "Source not known yet", known = "Known" }

-- "na" names the side: "Alliance only" for a Horde character.
function S.GroupTitle(key, side)
	if key == "na" then
		local other = (side or Side()) == "A" and "H" or "A"
		return S.SIDE_NAME[other] .. " only"
	end
	return S.GROUP_TITLE[key]
end

-- The one line that says what a group is, short (under the header, fits a list row) and long (its tooltip); nil: the
-- title says it all.
function S.GroupTip(key, side)
	if key == "na" then
		local other = S.SIDE_NAME[(side or Side()) == "A" and "H" or "A"]
		return ("Only %s NPCs teach these"):format(other),
			("Only %s trainers, vendors or quest givers teach these, and they will not serve you."):format(other)
	elseif key == "unknown" then
		return "No trainer, vendor, drop or quest known yet",
			"No trainer, vendor, drop or quest is known for these yet - most are new in Forever."
	end
	return nil
end

local function Quality(recipe)
	local item = recipe.item and P.Item(recipe.item)
	return item and item.quality or 1
end

-- groups = { { key, title, range, folded (the default), rows = { { recipe, need, option, options, name, quality,
-- known, gear } } } } for a line; groups.hidden = gear left out by "For my class".
-- opts: skill, cap (your profession's; 0 / 0 when you do not have it), mine (you have it), search, learned (spell ->
-- true; default P.IsLearned), side, from, gearFilter ("mine": gear you cannot wear left out), sort ("profit"), db.
-- What a search finds a recipe by (0.99.525, report 20261215-000258: "..."): any part of its name, or the start of a word of what it makes - the item's kind
-- ("Arrow", "Potion", "Leather") and its slot ("Head", "Ammo"), in the client's own words. Every word typed must fit.
local kindWords = {} -- item ID -> " head leather"
local function KindWords(itemID)
	if not itemID or itemID == 0 then return "" end
	local words = kindWords[itemID]
	if words then return words end
	local id, _, subType, equipLoc, _, classID = Call(C_Item and C_Item.GetItemInfoInstant, itemID)
	if not Plain(id, "number") then return "" end
	equipLoc = Plain(equipLoc, "string")
	local slot = equipLoc and equipLoc ~= "" and Plain(_G[equipLoc], "string") or ""
	words = (" " .. (Plain(subType, "string") or "") .. " " .. slot):lower()
	if Plain(classID, "number") == 6 or equipLoc == "INVTYPE_AMMO" then words = words .. " ammo ammunition" end
	kindWords[itemID] = words
	return words
end
function S.Matches(recipe, name, search)
	name = name:lower()
	if name:find(search, 1, true) then return true end
	local any = false
	for word in search:gmatch("%S+") do
		any = true
		if not (name:find(word, 1, true) or (#word >= 3 and KindWords(recipe.item):find(" " .. word, 1, true))) then return false end
	end
	return any
end

function S.Groups(line, opts)
	opts = opts or {}
	local skill, cap = opts.skill or 0, opts.cap or 0
	local groups, byKey = {}, {}
	local function Add(key, title, range, folded)
		local g = { key = key, title = title, range = range, folded = folded, rows = {} }
		groups[#groups + 1] = g
		byKey[key] = g
		return g
	end
	Add("now", S.GROUP_TITLE.now, nil, false)
	Add("higher", S.GROUP_TITLE.higher, cap > skill and ("%d-%d"):format(skill + 1, cap) or nil, false)
	local ranks, rankGroups, prevCap, first = P.Ranks(line), {}, 0, true
	for _, rank in ipairs(ranks) do
		if (rank.cap or 0) > cap then
			local g = Add("rank:" .. rank.name, rank.name, ("%d-%d"):format(prevCap + 1, rank.cap), not first)
			g.rank = rank
			rankGroups[#rankGroups + 1] = g
			first = false
		end
		prevCap = rank.cap or prevCap
	end
	Add("na", S.GroupTitle("na", opts.side), nil, true)
	Add("unknown", S.GROUP_TITLE.unknown, nil, true)
	Add("known", S.GROUP_TITLE.known, nil, true)
	local search = opts.search and opts.search ~= "" and opts.search:lower() or nil
	local from = opts.from or S.From() -- once per redraw, not per recipe
	local side = opts.side or Side()
	local keyAll, keyShown = CacheKey(ALL_KINDS, side, from), CacheKey(opts.db or P.DB() or {}, side, from)
	local hidden = 0
	for _, recipe in ipairs(P.Recipes(line)) do
		local name = S.Name(recipe)
		if not search or S.Matches(recipe, name, search) then
			local learned
			if opts.learned then learned = opts.learned[recipe.spell] == true else learned = P.IsLearned(recipe) end
			local need = S.Required(recipe)
			local row = { recipe = recipe, need = need, name = name, quality = Quality(recipe), known = learned }
			local group
			if learned then
				group = byKey.known
			else
				local all = S.Options(recipe, { all = true, side = side, from = from, cacheKey = keyAll })
				local own = false
				for _, o in ipairs(all) do if not o.other then own = true break end end
				if all.closed then
					group = nil -- not in the game yet: not listed
				elseif #all == 0 then
					group = byKey.unknown -- nothing known anywhere: never "the other side's"
				elseif not own then
					group, row.options, row.option = byKey.na, all, all[1]
				else
					local shown = S.Options(recipe, { db = opts.db, side = side, from = from, cacheKey = keyShown })
					if #shown > 0 and not shown[1].other then
						row.options, row.option = shown, shown[1]
						if need <= skill and opts.mine then group = byKey.now
						elseif need <= cap then group = byKey.higher
						else
							for _, g in ipairs(rankGroups) do if need <= g.rank.cap then group = g break end end
							-- Past every rank's cap (the data's guess above 300): the highest group there is, never
							-- the other side's.
							if not group then
								group = rankGroups[#rankGroups] or byKey.higher
								group.over = math.max(group.over or 0, need)
							end
						end
					end
				end
			end
			if group and opts.gearFilter == "mine" and not learned then
				local gear = S.Gear(recipe.item)
				if gear and not gear.loading and not gear.classOK then group = nil hidden = hidden + 1 end
			end
			if group then group.rows[#group.rows + 1] = row end
		end
	end
	-- A group that took recipes past every rank's cap shows the skill they need in its range ("226-305").
	for _, g in ipairs(groups) do
		if g.over then
			local lo = g.range and tonumber(g.range:match("^(%d+)")) or (skill + 1)
			g.range = ("%d-%d"):format(lo, g.over)
			g.over = nil
		end
	end
	local Profit = ns.ProfessionProfit
	local byProfit = opts.sort == "profit" and Profit and Profit.For
	local profitOf = {}
	for _, g in ipairs(groups) do
		if byProfit then for _, row in ipairs(g.rows) do local r = Profit.For(row.recipe) profitOf[row] = r and r.profit or false end end
		local newest = g.key == "now"
		table.sort(g.rows, function(a, b)
			if byProfit then
				local pa, pb = profitOf[a], profitOf[b]
				if pa ~= pb then
					if not pa then return false end
					if not pb then return true end
					return pa > pb
				end
			end
			if a.need ~= b.need then if newest then return a.need > b.need end return a.need < b.need end
			if a.quality ~= b.quality then return a.quality > b.quality end
			return a.name < b.name
		end)
	end
	local out = {}
	for _, g in ipairs(groups) do if #g.rows > 0 then out[#out + 1] = g end end
	out.hidden = hidden
	return out
end

--------------------------------------------------------------------------------
-- Ranks: the next one, whether it can be trained, its nearest trainer
--------------------------------------------------------------------------------

-- { rank, ready, trainers (nearest first), why } for a profession { line, skill, cap }, or nil (no next rank).
function S.RankState(prof, opts)
	opts = opts or {}
	local rank = P.NextRank(prof.line, prof.cap)
	if not rank then return nil end
	local level = opts.level or P.Level()
	local trainers = S.NearestTrainers(rank.set or 0, opts.side, opts.from)
	local ready = (prof.skill or 0) >= (rank.skill or 0) and level >= (rank.level or 0)
	return { rank = rank, ready = ready, trainers = trainers, level = level,
		skillShort = (prof.skill or 0) < (rank.skill or 0), levelShort = level < (rank.level or 0),
		capped = (prof.skill or 0) >= (prof.cap or 0) and (prof.cap or 0) > 0 }
end

--------------------------------------------------------------------------------
-- The trainer scan (read only, once per TRAINER_SHOW)
--------------------------------------------------------------------------------

local SERVICE_KINDS = { available = true, unavailable = true, used = true, header = true }

-- One service's name and kind, whatever the order of GetTrainerServiceInfo's returns.
function S.ServiceInfo(index)
	local values = { Call(GetTrainerServiceInfo, index) }
	local name, kind
	for i = 1, 6 do
		local v = Plain(values[i], "string")
		if v then
			if SERVICE_KINDS[v] and not kind then kind = v
			elseif not name then name = v end
		end
	end
	return name, kind
end

S.scan = { reads = 0, written = 0, services = 0 }

function S.ScanTrainer()
	if not (P.WindowOn() and IsTradeskillTrainer and Plain(Call(IsTradeskillTrainer), "boolean")) then return 0 end
	local count = Plain(Call(GetNumTrainerServices), "number") or 0
	local db = P.DB()
	if not db then return 0 end
	if type(db.trainerSeen) ~= "table" then db.trainerSeen = {} end
	local written = 0
	S.scan.reads = S.scan.reads + 1
	S.scan.services = count
	for index = 1, count do
		local name, kind = S.ServiceInfo(index)
		if kind ~= "header" then
			local spell
			local data = C_TooltipInfo and C_TooltipInfo.GetTrainerService and Call(C_TooltipInfo.GetTrainerService, index)
			spell = type(data) == "table" and Plain(data.id, "number") or nil
			local skillName, skillLevel = Call(GetTrainerServiceSkillReq, index)
			skillName, skillLevel = Plain(skillName, "string"), Plain(skillLevel, "number")
			local recipe = spell and P.Recipe(spell)
			if not recipe and name and skillName then
				-- By name inside that profession.
				local line = P.LineByName(skillName)
				for _, r in ipairs(line and P.Recipes(line) or {}) do
					if S.Name(r) == name then recipe = r break end
				end
			end
			if recipe and skillLevel and skillLevel > 0 then
				if db.trainerSeen[recipe.spell] ~= skillLevel then written = written + 1 end
				db.trainerSeen[recipe.spell] = skillLevel
			end
		end
	end
	S.scan.written = S.scan.written + written
	if written > 0 then P.Fire("trainerSeen") end
	return written
end

-- The trainer scan (it reads only while a professions feature is on) and the gear memo below listen only then (plan
-- 2026-10-12 Task 28); the refresh that turns one on forgets the memo first.
local trainerEvents = CreateFrame("Frame")
trainerEvents:SetScript("OnEvent", Guard(function()
	-- A moment later: the list is filled after the event (and the Training module may set its filter first).
	C_Timer.After(0.2, Guard(S.ScanTrainer))
end))
-- What decides a crafted item's arrow and red icon: what you wear, your level, For me's weights.
local gearEvents = CreateFrame("Frame")
gearEvents:SetScript("OnEvent", function() S.ForgetGear() end)
local function Listen()
	trainerEvents:UnregisterAllEvents()
	gearEvents:UnregisterAllEvents()
	-- A detour's end is not waited for once none of ours is held (the arrow turned off ends it; Task 29).
	if not OursHeld() then detourEvents:UnregisterAllEvents() end
	-- The trainer's answers and the gear's fit feed the Recipes window and the Unlearned list (which follows it).
	if not P.WindowOn() then return end
	trainerEvents:RegisterEvent("TRAINER_SHOW")
	gearEvents:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
	gearEvents:RegisterEvent("PLAYER_LEVEL_UP")
	-- Talents change For me's weights. Gear.OnChange says so only while a gear feature is on (GearData.lua, Task 27).
	for _, event in ipairs({ "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED" }) do
		if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then gearEvents:RegisterEvent(event) end
	end
end

-- What changes the options: a setting, a trainer seen, a scan at the Auction House.
P.Listen("refresh", function() S.Invalidate() S.ForgetGear() Listen() end)
P.Listen("trainerSeen", function() S.Invalidate() end)
if ns.AuctionScan and type(ns.AuctionScan.onDone) == "table" then
	ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = function() S.Invalidate() P.Fire("prices") end
end
if ns.Gear and ns.Gear.OnChange then ns.Gear.OnChange(function() S.ForgetGear() end) end
