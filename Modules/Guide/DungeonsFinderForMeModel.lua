-- Guide > For me v3's rows (docs/specs/2026-11-18-forme-v3-build.md, concept A with the user's changes): what each
-- slot row, pick row and the hover panel say, from the engine's pass (DungeonsFinderForMe.lua) and the active BiS list
-- (DungeonsFinderBiS.lua). Pure but for the client's item answers (ForMe.Value) and two facts read live (an item in the
-- bags, a quest ready to turn in), so the harness checks it whole (docs/harness/forme4.lua). Loaded between the engine
-- and the view (DungeonsFinderForMeView.lua).
--
-- The user's decisions (2026-11-18):
--   * one row per slot, never grouped, weapons first: Main hand, Off hand, Ranged, then the doll's order (ORDER);
--   * a BiS row shows the best pick of the list you do not wear yet; a slot where you wear its #1 shows that item with
--     the check, dimmed, in its own place; a slot the list has no pick for still has a row that says so;
--   * the check (and the reward moment) count only the list's #1 for that slot; rings and trinkets count as a pair -
--     finger 1's #1 worn in the second ring slot still holds finger 1 (each worn item counts for one slot only);
--   * no "going for this" tracking.
-- A slot's badge on the doll (the item you wear there): the check (it holds a slot's #1), its rank on the list (2..6,
-- the best rank over the pair's two lists for a ring or trinket), a red dash (not on the list), none (nothing worn, or
-- the list has no pick there). Marks that are facts: "bags" (a pick ranked above what you wear is in your bags), "quest"
-- (a pick's quest is ready to turn in).

local _, ns = ...

local ForMe = ns.ForMe
local Kit = ns.ForMeKit
local K = ns.DungeonFinderKit
local A = K.A
local G = K.G

local M = {}
ForMe.Model = M

M.ORDER = { "main", "off", "ranged", "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet",
	"finger1", "finger2", "trinket1", "trinket2" }
M.LABEL = { main = "Main hand", off = "Off hand", ranged = "Ranged", head = "Head", neck = "Neck", shoulder = "Shoulder",
	back = "Back", chest = "Chest", wrist = "Wrist", hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet",
	finger1 = "Finger 1", finger2 = "Finger 2", trinket1 = "Trinket 1", trinket2 = "Trinket 2" }
M.MAX_PICKS = 6
local PAIR = { finger1 = { "finger1", "finger2" }, finger2 = { "finger1", "finger2" }, trinket1 = { "trinket1", "trinket2" },
	trinket2 = { "trinket1", "trinket2" } }
local function PairOf(slot) return PAIR[slot] or { slot } end

local GREY, GREEN, GOLD = { 0.62, 0.62, 0.62 }, { 0.25, 0.75, 0.25 }, A.GOLD or { 1, 0.82, 0 }
M.GREY, M.GREEN = GREY, GREEN
local DOT = "  ·  "

--------------------------------------------------------------------------------
-- The list against what is worn
--------------------------------------------------------------------------------

-- A slot's picks as the views show them: the items not found in the game yet left out unless the list menu shows them
-- (BiS.Hidden), the rest ranked from 1 - the first one shown is the BiS.
local function Hidden(id) return ns.BiS ~= nil and ns.BiS.Hidden ~= nil and ns.BiS.Hidden(id) end
local function PicksOf(list, slot)
	local out = {}
	for _, entry in ipairs(list and list.slots and list.slots[slot] or {}) do
		local id = type(entry) == "table" and entry.id or entry
		if type(id) == "number" and #out < M.MAX_PICKS and not Hidden(id) then
			out[#out + 1] = { id = id, suffix = type(entry) == "table" and entry.suffix or nil, rank = #out + 1 }
		end
	end
	return out
end
-- How many picks of a slot (nil: the whole list) are hidden as not found yet (0 while they are shown).
function M.HiddenCount(list, slot)
	local n = 0
	for key, picks in pairs(list and list.slots or {}) do
		if slot == nil or key == slot then
			for _, entry in ipairs(type(picks) == "table" and picks or {}) do
				if Hidden(type(entry) == "table" and entry.id or entry) then n = n + 1 end
			end
		end
	end
	return n
end

-- An item in the bags (not worn): C_Item.GetItemCount without the bank, as Dungeon loot's "In bags".
local function InBags(id)
	local okWorn, worn = pcall(C_Item.IsEquippedItem, id)
	if okWorn and not issecretvalue(worn) and worn == true then return false end
	local ok, count = pcall(C_Item.GetItemCount, id, false)
	return ok and type(count) == "number" and not issecretvalue(count) and count > 0
end

-- A quest of the item's ready to turn in (Dungeons.lua's state "turnin": in the log, its objectives done).
local function QuestReady(C, id)
	for _, c in ipairs(C.byId and C.byId[id] or {}) do
		local S = C.defs[c.src]
		if S and S.kind == "quest" and S.quest and G.State(S.quest) == "turnin" then return true end
	end
	return false
end

-- { slots = { [slot] = { slot, picks, wornId, held, badge ("check" / rank / "dash" / nil), wait ("bags" / "quest"),
-- pick (the row's pick) } }, have, total, list }. list nil: no list chosen (every slot empty, total 0).
function M.BisState(C, list)
	local out = { slots = {}, have = 0, total = 0, list = list }
	local worn = C.worn or {}
	local function WornId(slot) local w = worn[slot] return w and w.id or nil end
	local claimed = {} -- physical slot -> the slot whose #1 its item holds
	-- The list's main hand #1 a two-hander: its off hand picks can never be worn with it - not counted, not checked.
	local mainTop = PicksOf(list, "main")[1]
	mainTop = mainTop and mainTop.id
	local mainInfo = type(mainTop) == "number" and ForMe.Instant(mainTop) or nil
	local twoHandTop = mainInfo ~= nil and mainInfo.kind == "twohand"
	for _, slot in ipairs(M.ORDER) do
		local st = { slot = slot, picks = PicksOf(list, slot), wornId = WornId(slot) }
		out.slots[slot] = st
		if slot == "off" and twoHandTop then
			st.blocked = true
		elseif #st.picks > 0 then
			out.total = out.total + 1
			local top = st.picks[1].id
			for _, at in ipairs(PairOf(slot)) do
				if not claimed[at] and WornId(at) == top then
					claimed[at], st.held, st.heldAt = slot, true, at
					break
				end
			end
			if st.held then out.have = out.have + 1 end
		end
	end
	local wornIds = C.wornIds or {}
	for _, slot in ipairs(M.ORDER) do
		local st = out.slots[slot]
		-- The badge: what the item worn in this doll slot is on the list (the pair's two lists for rings and trinkets).
		local listed, best = false, nil
		for _, s in ipairs(PairOf(slot)) do
			for _, p in ipairs(out.slots[s].picks) do
				listed = true
				if p.id == st.wornId and (not best or p.rank < best) then best = p.rank end
			end
		end
		if claimed[slot] then st.badge = "check"
		elseif st.wornId and best then st.badge = best
		elseif st.wornId and listed then st.badge = "dash" end
		-- What is worn here on the list: its own list's rank (ownRank), else the best over the pair (a ring worn in the
		-- other ring slot: wornRank, wornFor), as the badge reads it; 99 = not on the list.
		st.wornRank, st.ownRank = 99, nil
		for _, p in ipairs(st.picks) do if p.id == st.wornId then st.ownRank = p.rank end end
		for _, s in ipairs(PairOf(slot)) do
			for _, p in ipairs(out.slots[s].picks) do
				if st.wornId and p.id == st.wornId and p.rank < st.wornRank then st.wornRank, st.wornFor = p.rank, s end
			end
		end
		if st.ownRank then st.wornRank, st.wornFor = math.min(st.wornRank, st.ownRank), (st.ownRank <= st.wornRank) and slot or st.wornFor end
		if st.blocked then st.badge, st.pick = nil, nil end
		-- The row's pick: the #1 held, else the best pick not worn anywhere, else the #1.
		if st.blocked then
			st.pick = nil
		elseif st.held then
			st.pick = st.picks[1]
		else
			for _, p in ipairs(st.picks) do
				if not wornIds[p.id] then st.pick = p break end
			end
			st.pick = st.pick or st.picks[1]
		end
		-- Facts that wait for you: a better pick in the bags, a pick's quest ready to hand in.
		if not st.held and not st.blocked then
			for _, p in ipairs(st.picks) do
				if p.rank < st.wornRank and not wornIds[p.id] then
					if InBags(p.id) then st.wait = "bags" break end
					if not st.wait and QuestReady(C, p.id) then st.wait = "quest" end
				end
			end
		end
	end
	return out
end

-- The slots that hold their #1 now (the reward moment compares two of these).
function M.HeldSet(state)
	local out = {}
	for slot, st in pairs(state and state.slots or {}) do if st.held then out[slot] = true end end
	return out
end

--------------------------------------------------------------------------------
-- Where it comes from: the row's source line (short) and the hover panel's (whole)
--------------------------------------------------------------------------------

local function CraftShort(c, S)
	local need = c.need or (c.recipe and c.recipe.req) or nil
	local head = (S.name or "Crafted") .. (need and (" " .. tostring(need)) or "")
	if not S.prof then return head .. DOT .. "a crafter or the Auction House" end
	return head .. DOT .. (c.learned and "you know it" or "recipe not learned")
end

-- A crafted item's whole words (the hover panel; docs/harness/recipes1009.lua): learned ("Learned · Leatherworking 300"),
-- else where the recipe is learned (the Recipes window's first source: "Trainer · Telonis, Darnassus · 45s") or that no
-- source is known; another profession: who makes it.
function ForMe.CraftWords(c, S)
	if not (S and S.prof) then return "|cffa0a0a0" .. tostring(S and S.name or "A") .. " crafter or the Auction House|r" end
	local need = c.need or (c.recipe and c.recipe.req) or 1
	if c.learned then return ("|cff40bf40Learned|r|cffa0a0a0  ·  %s %d|r"):format(S.name or "skill", need) end
	local PS = ns.ProfessionSources
	local options = PS and PS.Options and c.recipe and PS.Options(c.recipe) or {}
	local first = options[1]
	local where = first and PS.Text(first) or "where to learn it is not known yet"
	return ("|cffff7266Not learned|r|cffa0a0a0  ·  %d  ·  %s|r"):format(need, where)
end

-- A craft made at one of Forever's own stations (Data/CraftStations.lua): one grey line under where it comes from -
-- "Made at a Master Forge  ·  nobody has found its blueprint yet". The item still counts as found (the user
-- 2026-11-20: "...").
local function StationNote(id)
	local data = ns.Data and ns.Data.CraftStations
	local station = data and data.items and data.stations and data.stations[data.items[id] or 0]
	if not station then return nil end
	local name = tostring(station.name)
	local note = "Made at " .. (name:find("^[AEIOU]") and "an " or "a ") .. name
	if station.blueprint then note = note .. DOT .. station.blueprint end
	return note
end
M.StationNote = StationNote

-- { mark = { piece | file | dice }, text, full, grey, note } for a candidate (cand) of an item, or the item's best place.
local Source -- below
function M.Source(C, id, cand)
	local src = Source(C, id, cand)
	if src then src.note = StationNote(id) end
	return src
end
Source = function(C, id, cand)
	if not cand then
		local place = ForMe.PlaceOf(C, id)
		cand = place and place.cand
	end
	local S = cand and C.defs[cand.src]
	if not S then
		-- Not in For me's own data: the researched source (Data/ItemSources.lua: world drops, reputation and PvP vendors,
		-- outdoor quests, the Dire Maul tribute chest, Forever's new places), else not known.
		local known = ns.Data and ns.Data.ItemSources and ns.Data.ItemSources[id]
		-- (an item nobody has found in the game yet says so first: shown only while the list menu shows those)
		if known and known.unfound then
			local text = known.unknown and "Not found in game yet" or ("Not found in game yet" .. DOT .. known.text)
			return { text = text, full = "Nobody has found it in the game yet: it is in the game's item data" .. DOT .. known.full, grey = true }
		end
		if known then return { text = known.text, full = known.full, grey = known.unknown or nil } end
		return { text = "Source not known yet", full = "Source not known yet: not from a dungeon, quest or book in For me's data", grey = true }
	end
	if S.kind == "dungeon" then
		local where = S.short or S.name or "?"
		if cand.whoKind == "mob" then
			local who = (cand.who or "Any mob inside") .. (cand.chance and (", " .. tostring(cand.chance) .. "%") or "")
			return { mark = { dice = true }, text = who .. DOT .. where, full = who .. DOT .. (S.name or where) .. (S.sub and (", " .. S.sub) or "") }
		end
		local who = cand.who or "?"
		local kind = cand.whoKind == "rare" and " (rare elite)" or ""
		return { mark = { piece = "dungeon" }, text = who .. DOT .. where, full = who .. kind .. DOT .. (S.name or where) .. (S.sub and (", " .. S.sub) or "") }
	elseif S.kind == "quest" then
		local where = S.where or (S.dungeon and S.dungeon.name) or ""
		local choose = S.choose and (DOT .. "choose 1 of " .. tostring(S.choices or 2)) or ""
		return { mark = { piece = "questNormal" }, text = (S.name or "?") .. (where ~= "" and (DOT .. where) or ""),
			full = (S.name or "?") .. (where ~= "" and (DOT .. where) or "") .. choose }
	elseif S.kind == "class" then
		return { mark = { piece = "questNormal" }, text = (S.name or "?") .. DOT .. "class quest",
			full = (S.name or "?") .. DOT .. "class quest" .. (S.choose and (DOT .. "choose one") or "") }
	elseif S.kind == "books" then
		local left = math.max(0, (S.need or 0) - (S.have or 0))
		local text = "Library Books" .. DOT .. Kit.Plural(S.need or 0, "book", "books")
		return { mark = { piece = "loreBook" }, text = text .. (left > 0 and (DOT .. left .. " to go") or (DOT .. "ready")), full = text .. (left > 0 and (DOT .. left .. " to go") or (DOT .. "ready to claim")) }
	elseif S.kind == "craft" then
		local full = (S.prof and ((S.name or "Crafted") .. DOT) or "") .. ForMe.CraftWords(cand, S)
		local drop = ForMe.RecipeDrop(S, cand)
		if drop then full = full .. DOT .. drop.text end
		return { mark = { file = "Interface\\Icons\\" .. tostring(S.icon or "INV_Misc_QuestionMark") }, text = CraftShort(cand, S), full = full }
	end
	return { text = S.name or "?", full = S.name or "?" }
end

--------------------------------------------------------------------------------
-- Rows: { key, kind ("pick" / "up" / "worn" / "empty"), slot, id, suffix, facts, icon, loading, vary, pct, later, req,
-- rank, held, dim, name, nameInk, src (Source), r1, r1Ink, r2, r2Ink, cand }
--------------------------------------------------------------------------------

local function Gain(row, v, C)
	if not v then return end
	row.facts, row.loading, row.vary, row.later, row.req = v.facts, v.loading, v.vary, v.later, v.req
	row.kind = row.kind or "pick"
	if v.loading then row.r2 = "" return end
	if v.vary then row.r2, row.r2Ink = "stats vary", GREY return end
	if type(v.pct) == "number" then
		row.pct = v.pct
		row.r2 = Kit.PctText(v.pct)
		row.r2Ink = v.pct >= 0 and Kit.GainInk(v.pct) or GREY
	end
end

local function Named(row)
	local f = row.facts
	if f and f.name then
		row.name = f.name
		row.quality = f.quality
		row.icon = f.icon
	else
		local info = ForMe.Instant(row.id)
		row.icon = row.icon or (info and info.icon)
		row.name = (row.cand and row.cand.dataName) or ("item " .. tostring(row.id))
		row.nameInk = GREY
		-- The client has no such item (no instant answer) or answered that its load failed (ForMe.Failed): said so, never a
		-- spinner for ever.
		if not info or ForMe.Failed()[row.id] then
			row.loading, row.missing, row.dim = false, true, true
			row.r2 = ""
			row.src = { text = "Not in this game", full = "Not in this game: the client has no such item", grey = true }
		else
			row.loading = true
			row.src = { text = "Loading from the game ...", full = "Loading from the game ...", grey = true }
		end
	end
end

-- A list pick as a row (an overview row when over is set: the slot in the right column; else its rank).
local function PickRow(C, st, p, over)
	local slot = st.slot
	local row = { key = (over and "o:" or "p:") .. slot .. (over and "" or (":" .. p.id)), kind = "pick", slot = slot, id = p.id, suffix = p.suffix, rank = p.rank }
	Gain(row, ForMe.Value(p.id, slot, p.suffix, C), C)
	row.src = M.Source(C, p.id)
	Named(row)
	local wornHere = st.wornId == p.id
	row.held = p.rank == 1 and st.held or false
	if over then
		row.r1, row.r1Ink = M.LABEL[slot], { 1, 1, 1 }
	else
		row.r1, row.r1Ink = "#" .. p.rank, p.rank == 1 and GOLD or GREY
	end
	if row.held or wornHere then
		row.r2, row.r2Ink, row.worn = "Equipped", GREEN, true
		row.dim = over and row.held or nil
	end
	return row
end

local function EmptyRow(slot, name, src, key)
	return { key = key or ("o:" .. slot), kind = "empty", slot = slot, name = name, nameInk = GREY, src = { text = src, full = src, grey = true },
		r1 = M.LABEL[slot], r1Ink = { 1, 1, 1 }, empty = true }
end

-- What you wear in a slot as a row: the last row of an opened slot, an Upgrades slot with nothing better.
local function WornRow(C, slot, words, key, r1)
	local w = C.worn and C.worn[slot]
	if not (w and w.id) then return nil end
	local row = { key = key or ("w:" .. slot), kind = "worn", slot = slot, id = w.id, facts = w.loaded and { name = w.name, link = w.link, quality = w.quality, icon = w.icon, stats = w.stats } or nil,
		icon = w.icon, worn = true, dim = true, src = { text = words, full = words, grey = true }, r1 = r1, r1Ink = { 1, 1, 1 }, r2 = "Equipped", r2Ink = GREY }
	if w.loaded then row.name, row.quality = w.name, w.quality else row.name, row.nameInk = "item " .. tostring(w.id), GREY end
	return row
end

local function TwoHandOff(C, slot) return slot == "off" and C.worn and C.worn.main and C.worn.main.twoHand end

-- The BiS overview: one row per slot.
local function BisOverview(C, state)
	local rows = {}
	for _, slot in ipairs(M.ORDER) do
		local st = state.slots[slot]
		-- The off hand under a two-hander (the list's #1, or the one you wear with no off hand picks): no row at all - the
		-- Character frame shows that slot empty, and a row that says why only took room (2026-11-18 report).
		if st.blocked or (#st.picks == 0 and TwoHandOff(C, slot)) then
			-- (none)
		elseif #st.picks == 0 and M.HiddenCount(state.list, slot) > 0 then
			rows[#rows + 1] = EmptyRow(slot, "Not found in game yet", "Its picks: Show items not found yet, in the list menu")
		elseif #st.picks == 0 then
			rows[#rows + 1] = EmptyRow(slot, "No pick for " .. M.LABEL[slot], "This list has none: right-click the slot to add one")
		else
			local row = PickRow(C, st, st.pick, true)
			row.wait = st.wait
			rows[#rows + 1] = row
		end
	end
	return rows
end

-- A BiS slot opened: its picks best first, what you wear last when it is not one of them.
local function BisSlot(C, state, slot)
	local st = state.slots[slot]
	local rows = {}
	for _, p in ipairs(st.picks) do rows[#rows + 1] = PickRow(C, st, p, false) end
	if st.wornId and not st.ownRank then
		local words = st.wornRank < 99 and st.wornFor and ("You wear it" .. DOT .. "#" .. st.wornRank .. " for " .. M.LABEL[st.wornFor]) or ("You wear it" .. DOT .. "not on this list")
		local row = WornRow(C, slot, words, "w:" .. slot)
		if row then rows[#rows + 1] = row end
	end
	return rows
end

-- An upgrade (a pass row, ForMe.Compute's ups / vary) as a row.
local function UpRow(C, u, slot, over)
	local row = { key = (over and "o:" .. slot) or ("u:" .. u.key), kind = "up", slot = slot, id = u.id, cand = u.cand, facts = u.facts,
		pct = u.pct, vary = u.vary, later = u.later, req = u.req }
	if u.vary then row.r2, row.r2Ink = "stats vary", GREY
	elseif type(u.pct) == "number" then row.r2, row.r2Ink = Kit.PctText(u.pct), Kit.GainInk(u.pct) end
	row.src = M.Source(C, u.id, u.cand)
	Named(row)
	if over then row.r1, row.r1Ink = M.LABEL[slot], { 1, 1, 1 }
	elseif u.later and u.req then row.r1, row.r1Ink = "Level " .. u.req, { A.Difficulty(u.req) } end
	return row
end

local function Words(C) return Kit.SHOW_BY[C.show] and Kit.SHOW_BY[C.show].words or "" end

-- The Upgrades overview: one row per slot, its best upgrade - else a "stats vary" one, else one still loading (never
-- "Nothing better" while the game is still answering: 0.99.96) - else what you wear, else that it is empty.
-- A ring or trinket: the pair's upgrades together (the engine files each under one of the two), the first slot of the
-- pair showing the best and the second the next one - what the opened slot lists.
local PairList -- below
local function UpOverview(C)
	local rows = {}
	for _, slot in ipairs(M.ORDER) do
		local pair = PairOf(slot)
		local u = PairList(C, slot)[(#pair > 1 and pair[2] == slot) and 2 or 1]
		if u then
			rows[#rows + 1] = UpRow(C, u, slot, true)
		else
			local words = "Nothing better " .. Words(C)
			local row = WornRow(C, slot, words, "o:" .. slot, M.LABEL[slot])
			if row then row.r2, row.r2Ink = "", GREY end
			if row then rows[#rows + 1] = row elseif not TwoHandOff(C, slot) then rows[#rows + 1] = EmptyRow(slot, "Nothing in " .. M.LABEL[slot], words) end
		end
	end
	return rows
end

-- An Upgrades slot opened: its best upgrades (a ring or trinket: the pair's, each item once), the stats-vary ones and
-- those still loading after them, at most MAX_PICKS; what you wear last.
function PairList(C, slot)
	local list, seen = {}, {}
	for _, s in ipairs(PairOf(slot)) do
		for _, u in ipairs(C.bySlot and C.bySlot[s] or {}) do if not seen[u.id] then seen[u.id] = true list[#list + 1] = u end end
	end
	table.sort(list, function(a, b) if a.pct ~= b.pct then return a.pct > b.pct end return a.key < b.key end)
	for _, s in ipairs(PairOf(slot)) do
		for _, v in ipairs(C.vary and C.vary[s] or {}) do if not seen[v.id] then seen[v.id] = true list[#list + 1] = v end end
	end
	for _, s in ipairs(PairOf(slot)) do
		for _, l in ipairs(C.loading and C.loading[s] or {}) do if not seen[l.id] then seen[l.id] = true list[#list + 1] = l end end
	end
	return list
end

local function UpSlot(C, slot)
	local list = PairList(C, slot)
	local rows = {}
	for i = 1, math.min(M.MAX_PICKS, #list) do rows[#rows + 1] = UpRow(C, list[i], slot, false) end
	local worn = WornRow(C, slot, "You wear it", "w:" .. slot)
	if worn then rows[#rows + 1] = worn end
	return rows, #list
end

-- The page the right side shows: { rows, heading = { title, count }, empty = { text, sub } | nil, foot, count (rows
-- listed) }. view: "bis" / "up"; slot: the slot opened or nil.
function M.Page(C, view, list, state, slot)
	local page = { slot = slot, view = view }
	if view == "bis" and not list then
		page.rows = {}
		page.heading = { title = "No BiS list chosen", count = "" }
		page.empty = { "No BiS list for " .. tostring(C.spec and C.spec.name or "this tree") .. " yet.", "Choose one in the list dropdown above, or make one: New list..." }
		page.foot = "The ready-made Pre-BiS lists are in the list dropdown"
		return page
	end
	local name = view == "bis" and ns.BiS.SafeName(list.name) or ("Upgrades " .. Words(C))
	if slot then
		local rows, n
		if view == "bis" then rows = BisSlot(C, state, slot) n = #state.slots[slot].picks else rows, n = UpSlot(C, slot) end
		page.rows = rows
		-- Upgrades shows its best MAX_PICKS: the count says how many there are beyond them.
		local count = n > M.MAX_PICKS and ("(" .. M.MAX_PICKS .. " of " .. n .. ")") or ("(" .. n .. ")")
		-- A BiS slot with picks hidden as not found yet: how many of the list's it shows (Upgrades' way of saying it).
		local hidden = view == "bis" and M.HiddenCount(list, slot) or 0
		if hidden > 0 then count = "(" .. n .. " of " .. (n + hidden) .. ")" end
		page.heading = { title = name .. ", " .. (M.LABEL[slot] or slot), count = count }
		if #rows == 0 then
			page.empty = view == "bis" and (hidden > 0 and { "Nobody has found this list's " .. M.LABEL[slot] .. " picks in the game yet.", "Show items not found yet, in the list menu, shows them." }
				or { "No pick for " .. M.LABEL[slot] .. " on this list.", "Right-click the slot on the doll to add one." })
				or { "Nothing better for " .. M.LABEL[slot] .. " " .. Words(C) .. ".", C.show ~= "any" and "Any level, in the tree dropdown above, shows what comes later." or "" }
		end
		page.foot = "Click a row: show where it comes from" .. DOT .. "Right-click: more"
		return page
	end
	page.rows = view == "bis" and BisOverview(C, state) or UpOverview(C)
	local n = 0
	for _, row in ipairs(page.rows) do if row.kind == "pick" or row.kind == "up" then n = n + 1 end end
	page.heading = { title = name, count = "(" .. n .. ")" }
	page.foot = view == "bis" and ("Click: a slot's picks" .. DOT .. "Right-click a slot: edit the list") or ("Click: a slot's upgrades" .. DOT .. "Right-click a slot: BiS picks")
	return page
end

--------------------------------------------------------------------------------
-- The hover panel: { id, icon, quality, name, source (whole), gain (one line), delta (the stat changes, each a part) }
--------------------------------------------------------------------------------

function M.Hover(C, row)
	if not row then return nil end
	local out = { id = row.id, icon = row.icon, quality = row.quality, name = row.name or "?", nameInk = row.nameInk, slot = row.slot, link = row.facts and row.facts.link }
	out.source = row.src and row.src.full or ""
	out.sourceGrey = row.src and row.src.grey
	out.note = row.src and row.src.note
	out.mark = row.src and row.src.mark
	local spec = C.spec and C.spec.name or "your tree"
	if row.kind == "empty" then
		out.empty = true
		out.gain = ""
	elseif row.worn then
		out.gain = row.held and ("Equipped" .. DOT .. "best in slot") or "Equipped"
		out.gainInk = GREEN
	elseif row.loading then
		out.gain = ""
	elseif row.vary then
		out.gain = "Stats vary: a random suffix decides them"
		out.gainInk = GREY
	elseif type(row.pct) == "number" then
		out.gain = Kit.PctText(row.pct) .. " for " .. spec .. (row.later and row.req and (DOT .. "from level " .. row.req) or "")
		out.gainInk = row.pct >= 0 and Kit.GainInk(row.pct) or GREY
		local kind = ForMe.Instant(row.id)
		if row.facts and row.facts.stats and kind then
			local delta = ForMe.Delta({ slot = row.slot, kind = kind.kind, facts = row.facts }, C)
			out.delta = {}
			for part in delta:gmatch("[^,]+") do out.delta[#out.delta + 1] = (part:gsub("^%s+", "")) end
		end
	else
		out.gain = ""
	end
	return out
end
