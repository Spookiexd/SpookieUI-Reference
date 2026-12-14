-- Profession planner, Running (docs/mockups/profession-planner/SPEC.md v3 - v4.1): the widget, the F key, the login
-- prompt and the confirm. The route is kept per character (Planner.lua PL.Run); this file walks it.
--   * Widget 300 x 176: nav box 40 (where to go: the NPC and its zone; click = the arrow; gear = options; close =
--     Leave route), the step box 104 (current step: range, icon 36 = the action button, name, [F] + what F does; the
--     next two steps), the skill bar 150 and the pager (back / next step by hand). Right-click: the plan, read-only.
--   * F (an override binding owned by the widget, only while it shows and out of combat) clicks one secure button.
--     What it does is the step's next action (rulebook "Crafting and the talk key", 2026-11-30, live-proven):
--       Target <NPC> (macro /target) -> Talk (F re-bound to INTERACTTARGET until the NPC's window opens) -> Train /
--       Buy (trainer service, vendor item) -> Buy N <item> on the AH (Blizzard's buy page, the count set only for
--       listings within PRICE_SLACK of the scan's price; RUN.BuyCount, PageAction) -> Open <profession>
--       (macro /cast) -> Craft N (CraftRecipe from the press; never from a timer).
--   * A step is done when the skill reaches its end (a train step: when the cap rises); the widget moves on.
--   * Owned = bags + bank + the last mailbox visit (MAIL_INBOX_UPDATE: the game shows the mailbox to addons only while
--     it is open).
--   * Combat: the widget greys and does nothing; bindings and attributes are only changed out of combat.
local _, ns = ...

local P = ns.Professions
local R = ns.ProfessionRoute
local S = ns.ProfessionSources
local L = ns.RecipesList
local Motion = ns.Motion
local Guard = ns.Guard("professions")
-- Mining's Smelting window (spell 2656 in the client's Mining skill line): bars a route smelts are made there
local SMELTING_SPELL = 2656
local function SmeltingName()
	local name = C_Spell and C_Spell.GetSpellName and ns.Plain(ns.Call(C_Spell.GetSpellName, SMELTING_SPELL), "string")
	return name or "Smelting"
end

local RUN = {}
ns.PlannerRun = RUN

local PL -- ns.Planner (Planner.lua loads before)
local KEY = "F"
local W, H = 300, 182
local PRICE_SLACK = 1.25 -- an AH buy goes through when the unit price is at most this times the planned one

local widget, keyBtn, prompt, confirm
local action = {}        -- what F does now: { kind, text, ... }
local interactArmed = false
local events = CreateFrame("Frame")

local function C(name) return P.COLOR[name] end
local function InCombat() return InCombatLockdown and InCombatLockdown() end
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
local function Chat(text) if ns.Print then ns.Print(text) else print("SpookieUI: " .. text) end end
local Plain = ns.Plain

local function Run() return PL and PL.Run() end
local function Step(run, i) run = run or Run() return run and run.steps[i or run.cur or 1] end

--------------------------------------------------------------------------------
-- Where the route stands
--------------------------------------------------------------------------------

local function Prof(run) return P.MyProfession(run.line) end

-- The cushion (0.99.387; the user 2026-12-04, reports 095623 / 095717: "..."; a crafting planner he trusts buys with one): a yellow or green
-- recipe gives its point only now and then, so the crafts a step takes are a guess - the expected number is too few
-- half of the times. What is bought covers the expected crafts plus CUSHION_Z deviations of that guess (about five
-- steps in six then need no second visit), never more than CUSHION_CAP of the expected number on top.
RUN.CUSHION_Z, RUN.CUSHION_CAP = 1, 0.5
-- The later steps' cushion in buy-all (RouteNeed), pooled per item. 0 since 0.99.418 (docs/harness/profaudit.lua, every
-- profession on a real scan, 300 simulated runs: with Z 1 the route still had to go back to the AH in 57-87 % of runs
-- and left twice as much over - Blacksmithing 35 gold, Tailoring 40; with 0, 16 and 15): each later step buys its own
-- cushion when it starts (Missing), so buy-all pays only for what the route is expected to use.
RUN.CUSHION_LATER_Z = 0
function RUN.Cushion(st, share)
	local expected = (st.crafts or 1) * share
	return math.min(RUN.CUSHION_Z * math.sqrt(math.max(0, (st.var or 0) * share)), RUN.CUSHION_CAP * expected)
end

-- The tools of a recipe that you do not carry (Data/ProfessionTools.lua: per tool the items that serve, the simplest
-- first): { { item = the simplest, alts = { every item that serves } }, ... }.
local NO_TOOLS = {}
function RUN.MissingTools(spell)
	local T = ns.Data.ProfessionTools
	local text = T and T.spells and spell and T.spells[spell]
	if not text then return NO_TOOLS end
	local out = {}
	for part in text:gmatch("[^,]+") do
		local alts, have = {}, false
		for id in part:gmatch("%d+") do
			id = tonumber(id)
			alts[#alts + 1] = id
			if PL.CarryCount(id) > 0 then have = true end
		end
		if not have and alts[1] then out[#out + 1] = { item = alts[1], alts = alts } end
	end
	return out
end
-- How many crafts of a recipe what you own covers (bags, bank and mail).
local function CanCraft(r)
	local can
	for _, rg in ipairs(r.reagents) do
		local n = math.floor(PL.Owned(rg[1]) / math.max(1, rg[2]))
		if not can or n < can then can = n end
	end
	return can or 0
end

-- What the current step still needs bought: { { item, count }, ... } after what is owned; then the crafts still
-- expected for its points left ("about N left"), the recipe, and the crafts its materials are counted for.
-- The hold (0.99.387): once the step's materials were all there (run.stocked), nothing more is asked for it while
-- you can still craft it once - the count used to follow every craft made and every point gained, so one robe made
-- with no point sent you back for one robe's materials, and a point gained re-counted the rest. Out of materials
-- before the step's end: one more round, for the points left, with its cushion.
local function Missing(run, st)
	local r = PL.StepRecipe(run.line, st)
	if not r then return {} end
	local prof = Prof(run)
	local skill = prof and prof.skill or st.from
	-- the points left of THIS step: from its start when the skill is not there yet (plantest 2026-12-01: a later step
	-- counted from 53 asked for 110 Fine Leather Gloves instead of 6)
	local left = math.max(0, st.to - math.max(skill, st.from))
	local span = math.max(1, st.to - st.from)
	local share = left / span
	local crafts = math.max(1, math.ceil((st.crafts or 1) * share - 1e-9))
	local stock = math.max(crafts, math.ceil((st.crafts or 1) * share + RUN.Cushion(st, share) - 1e-9))
	local can = CanCraft(r)
	local mark = run.stocked
	if mark and (mark.spell ~= st.spell or mark.to ~= st.to or left <= 0) then
		run.stocked = nil
		mark = nil
	end
	if mark and can >= 1 then return {}, math.min(crafts, can), r, math.min(stock, can) end
	run.stocked = nil
	local out = {}
	for _, rg in ipairs(r.reagents) do
		local need = rg[2] * stock - PL.Owned(rg[1])
		if need > 0 then out[#out + 1] = { rg[1], need } end
	end
	if #out == 0 and left > 0 then run.stocked = { spell = st.spell, to = st.to } end
	return out, crafts, r, stock
end
RUN.Missing = Missing

local function TargetName()
	if not UnitExists("target") then return nil end
	return Plain(UnitName("target"), "string")
end

local function ItemName(id)
	local item = R.Item(id)
	if item and item.name then return item.name end
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	return Plain(name, "string") or ("item " .. tostring(id))
end
-- A tool's name: from the data (Data/ProfessionTools.lua), so it reads right before the client has the item.
function RUN.ToolName(id)
	local T = ns.Data.ProfessionTools
	return T and T.names and T.names[id] or ItemName(id)
end

-- Ranks no city trainer teaches (our data has no trainer set for them; Classic's rules, rulebook "Classic until
-- disproven"): Artisan Cooking from Dirge Quikcleave in Gadgetzan, Artisan First Aid from the Trauma Surgeon of your side
-- (places from Data/POI.lua); Expert Cooking and Expert First Aid from a book you read (the user 2026-12-01: "..." had nowhere to go).
local SPECIAL_RANKS = {
	[185] = {
		Expert = { book = 16072 }, -- Expert Cookbook
		Artisan = { N = { name = "Dirge Quikcleave", c = 1, x = -7168.3, y = -3850.3, z = 9, zone = "Tanaris" } },
	},
	[129] = {
		Expert = { book = 16084 }, -- Expert First Aid - Under Wraps
		Artisan = {
			H = { name = "Doctor Gregory Victor", c = 0, x = -1018.8, y = -3509.5, z = 63, zone = "Arathi Highlands" },
			A = { name = "Doctor Gustaf VanHowzen", c = 1, x = -3747.3, y = -4532.3, z = 12, zone = "Dustwallow Marsh" },
		},
	},
}
local function SpecialRank(line, name)
	local byRank = SPECIAL_RANKS[line] and SPECIAL_RANKS[line][name]
	if not byRank then return nil end
	if byRank.book then return nil, byRank.book end
	local side = ns.MySide and ns.MySide() or "H"
	return byRank[side] or byRank.N
end

RUN.SpecialRank = SpecialRank

-- The NPC to go to: a trainer for a rank, the recipe's best source when it is not known yet.
local function Destination(run, st)
	if st.kind == "train" then
		local state = S.RankState({ line = run.line, skill = st.at, cap = st.at })
		local npc = state and state.trainers and state.trainers[1]
		if not npc then npc = SpecialRank(run.line, state and state.rank and state.rank.name or st.name) end
		return npc, "Trainer", state and state.rank
	end
	local recipe = P.Recipe(st.spell)
	if recipe and not PL.KnownRecipe(recipe) then
		-- the source the route priced (Planner.lua PL.LearnOption): a trainer or vendor of your side, else the AH
		local how = PL.LearnOption(recipe, RUN.recipeMiss and RUN.recipeMiss[recipe.spell])
		if how and how.npc then return how.npc, how.kind == "trainer" and "Trainer" or "Vendor", nil, how.option end
		if how and how.kind == "ah" then return nil, "Auction House", nil, { kind = "ah" } end
	end
	return nil
end

-- name: the service's whole name ("Expert Leatherworking"); or rank + prof: a rank's service, whose second word is the
-- profession's own or its craftsman's (0.99.409, report 20261206-024209 at Kray: "...", where
-- "Apprentice Alchemy" was looked for and F never trained) - the same rank word, the same first three letters.
local function TrainerIndex(name, prof)
	if not (GetNumTrainerServices and name) then return nil end
	local whole = prof and (name .. " " .. prof) or name
	for i = 1, (Plain(GetNumTrainerServices(), "number") or 0) do
		local sname, kind = S.ServiceInfo(i)
		if kind == "available" and type(sname) == "string" then
			if sname == whole then return i end
			if prof and sname:sub(1, #name + 1) == name .. " " then
				local rest = sname:sub(#name + 2)
				if #rest >= 3 and rest:sub(1, 3):lower() == prof:sub(1, 3):lower() then return i end
			end
		end
	end
	return nil
end
RUN.TrainerIndex = TrainerIndex
-- Whether the open trainer lists this service by name at all (available, unavailable or known). With the window's
-- "available" or "unavailable" filter off a service can be hidden: then it counts as listed (nothing is judged).
function RUN.ServiceListed(name)
	if not (GetNumTrainerServices and name) then return true end
	if GetTrainerServiceTypeFilter then
		for _, kind in ipairs({ "available", "unavailable" }) do
			local ok, on = pcall(GetTrainerServiceTypeFilter, kind)
			if ok and Plain(on) == false then return true end
		end
	end
	for i = 1, (Plain(GetNumTrainerServices(), "number") or 0) do
		local sname, kind = S.ServiceInfo(i)
		if kind ~= "header" and sname == name then return true end
	end
	return false
end
-- Whether the open trainer lists the rank at all (available, unavailable or known), by the same names as TrainerIndex.
function RUN.RankListed(name, prof)
	if not (GetNumTrainerServices and name) then return false end
	for i = 1, (Plain(GetNumTrainerServices(), "number") or 0) do
		local sname, kind = S.ServiceInfo(i)
		if kind ~= "header" and type(sname) == "string" and sname:sub(1, #name + 1) == name .. " " then
			local rest = sname:sub(#name + 2)
			if rest == prof or (#rest >= 3 and rest:sub(1, 3):lower() == (prof or ""):sub(1, 3):lower()) then return true end
		end
	end
	return false
end

local function MerchantIndex(itemID)
	if not (GetMerchantNumItems and GetMerchantItemID) then return nil end
	for i = 1, (Plain(GetMerchantNumItems(), "number") or 0) do
		if Plain(GetMerchantItemID(i), "number") == itemID then return i end
	end
	return nil
end

local function Open(kind)
	-- a trainer opened before the route started sends no TRAINER_SHOW to us (plantest 2026-12-01): its frame too
	if kind == "trainer" then
		if RUN.trainerOpen then return true end
		local tf = _G.ClassTrainerFrame
		return tf and tf:IsShown() and true or false
	end
	if kind == "merchant" then return MerchantFrame and MerchantFrame:IsShown() end
	if kind == "ah" then return AuctionHouseFrame and AuctionHouseFrame:IsShown() end
	if kind == "craft" then local pf = _G.ProfessionsFrame return pf and pf:IsShown() end
	return false
end

-- The nearest NPC of a place kind (Guide's Find nearest data, Data/POI.lua): { name, c, x, y, z, zone } for the
-- arrow and the /target, or nil. kinds: { kindTable, ... }.
local function NearestNpc(kinds)
	local D = ns.MapFindData
	if not (D and D.Nearest and D.From) then return nil end
	local from = D.From()
	if not from then return nil end
	local row = D.Nearest(kinds, from, 1)[1]
	if not (row and row.place) then return nil end
	local p = row.place
	return { name = row.name, c = p.c, x = p.wx, y = p.wy, z = p.wz, zone = D.Where and D.Where(row) or nil, yards = row.yards }
end
local function Auctioneer() local D = ns.MapFindData return D and D.KINDS and D.KINDS.auction and NearestNpc({ D.KINDS.auction }) end
-- The nearest vendor that SELLS this item (Data/ReagentVendors.lua, classic-db's vendor lists), of your side or
-- neutral, on your continent: { name, c, x, y, z, zone } or nil. Facts only (the user 2026-12-02: "..."):
-- the nearest "Trade Supplies" vendor whatever it sells sent you from Gadgetzan to Jandia in Thousand Needles for
-- Refreshing Spring Water, which four NPCs in Gadgetzan sell. nil: no vendor known - the caller says so.
-- A neutral NPC inside a capital serves that capital's side only (its guards and its own reaction: a planner rule of
-- the same kind, 2026-12-03) - the vendor's zone, once per vendor.
local CAPITAL_SIDE = { Orgrimmar = "H", ["Thunder Bluff"] = "H", Undercity = "H", ["Stormwind City"] = "A", Ironforge = "A", Darnassus = "A" }
local vendorZone = {}
local function ServesYou(v, side)
	if v[2] == side then return true end
	if v[2] ~= "N" then return false end
	local zone = vendorZone[v]
	if zone == nil then
		local Nav = ns.Nav
		zone = Nav and Nav.PlaceZone and select(4, Nav.PlaceZone({ c = v[3], wx = v[4], wy = v[5], wz = v[6] })) or false
		vendorZone[v] = zone
	end
	local only = zone and CAPITAL_SIDE[zone]
	return not only or only == side
end
-- The data names this vendor as a seller of the item (any of them, not only the nearest).
local function SoldBy(id, name)
	local data = ns.Data and ns.Data.ReagentVendors
	local list = data and data.items[id]
	if not (list and name) then return false end
	for token in list:gmatch("[^,]+") do
		local v = data.vendors[tonumber(token:match("%d+"))]
		if v and v[1] == name then return true end
	end
	return false
end
-- also: other items to buy at a vendor too - the vendor that sells the most of them wins, the nearest of those (the
-- user 2026-12-03, a crafting planner's rule: "one vendor for the whole row", not the nearest per item and a second walk).
local function VendorFor(id, also)
	local data = ns.Data and ns.Data.ReagentVendors
	local list = data and data.items[id]
	local from = ns.MapFindData and ns.MapFindData.From and ns.MapFindData.From()
	if not (list and from) then return nil end
	local side = ns.MySide and ns.MySide() or "H"
	local sells = {} -- vendor index -> how many of `also` it sells
	for _, other in ipairs(also or {}) do
		local olist = other ~= id and data.items[other]
		if olist then
			for token in olist:gmatch("[^,]+") do
				local index = tonumber(token:match("%d+"))
				if index then sells[index] = (sells[index] or 0) + 1 end
			end
		end
	end
	local best, bestD, bestN
	for token in list:gmatch("[^,]+") do
		local index = tonumber(token:match("%d+"))
		local v = data.vendors[index]
		local miss = RUN.vendorMiss and RUN.vendorMiss[id]
		if v and v[3] == from.c and ServesYou(v, side) and not (miss and miss[v[1]]) then
			local dx, dy = v[4] - from.wx, v[5] - from.wy
			local d = dx * dx + dy * dy
			local n = sells[index] or 0
			if not bestD or n > bestN or (n == bestN and d < bestD) then best, bestD, bestN = v, d, n end
		end
	end
	if not best then return nil end
	local Nav = ns.Nav
	local zone = Nav and Nav.PlaceZone and select(4, Nav.PlaceZone({ c = best[3], wx = best[4], wy = best[5], wz = best[6] }))
	return { name = best[1], c = best[3], x = best[4], y = best[5], z = best[6], zone = zone }
end
local function Mailbox() local D = ns.MapFindData return D and D.KINDS and D.KINDS.mailbox and NearestNpc({ D.KINDS.mailbox }) end

-- Go to that NPC and open its window: Target, then Talk (the same key; Interact opens an auctioneer or a vendor).
local function GoTo(npc, role, doing, item)
	if not npc then return nil end
	if TargetName() == npc.name then return { kind = "talk", npc = npc, role = role, text = "Talk to " .. npc.name, doing = doing, item = item } end
	return { kind = "target", npc = npc, role = role, text = "Target " .. npc.name, doing = doing, item = item }
end

-- An item that does not stack (a recipe, gear) on the AH: one auction each. F press 1 searches it, the answer gives the
-- cheapest buyout (ITEM_SEARCH_RESULTS_UPDATED), every press after that is one PlaceBid on it (a hardware event per
-- bid, as Deals does) while its price is within PRICE_SLACK of the plan's. RUN.search = { item, pending, best, done }.
-- How far the buying of one item is: "have 3 of 5" (owned, the mail and bought-but-not-arrived counted; the user
-- 2026-12-03: "...").
local function HaveOf(id, count)
	local have = PL.Owned(id)
	return have, have + (count or 0), (" - have %d of %d"):format(have, have + (count or 0))
end
-- Whether the AH sells this item by the unit (a commodity: one price row with a count, StartCommoditiesPurchase) - the
-- game's own word (C_AuctionHouse.GetItemCommodityStatus: 2 commodity, 1 item, 0 not known yet), else by its stack
-- size. 0.99.415 (report 20261206-045154: "..."): Recipe: Magic Resistance Potion is a
-- commodity on Forever - 26 at 15s 70 - and was searched as single auctions, whose price was another.
local function IsCommodity(id)
	local A = C_AuctionHouse
	local ok, status = false, nil
	if A and A.GetItemCommodityStatus then ok, status = pcall(A.GetItemCommodityStatus, id) end
	status = ok and Plain(status, "number") or 0
	if status == 2 then return true end
	if status == 1 then return false end
	local item = R.Item(id)
	return item and (item.stack or 1) > 1 or false
end
RUN.IsCommodity = IsCommodity

local function AHItem(id, count, label)
	local name = ItemName(id)
	-- a commodity: the commodity buy (OpenBuy), as the materials are bought
	if IsCommodity(id) then
		return { kind = "ahbuy", item = id, count = count, doing = name, text = ("%s %d %s"):format(label or "Buy", count, name) }
	end
	local have, total, progress = HaveOf(id, count)
	local s = RUN.search
	if not s or s.item ~= id then
		return { kind = "ahsearch", item = id, count = count, have = have, total = total, text = ("Search AH: %s"):format(name) .. progress }
	end
	-- (0.99.415, report 20261206-045058: "..." - the item's name stood in
	-- both the title and the line, cut off twice. The item is the title (doing) with its own icon; the line is short.)
	if s.pending then return { kind = "wait", doing = name, item = id, text = "Searching...", at = "Auction House" } end
	local best = s.best
	if not best then
		return { kind = "ahsearch", item = id, count = count, have = have, total = total, doing = name,
			text = ("None listed - have %d of %d: search again"):format(have, total) }
	end
	-- no scan price: nothing to hold the price to, so F does not buy it (the user 2026-12-05: "...")
	local planned = S.AuctionPrice(id)
	if not planned then
		return { kind = "wait", doing = name, item = id, text = "No scan price: buy it by hand", at = "Auction House" }
	end
	if best.buyout > planned * PRICE_SLACK then
		return { kind = "wait", doing = name, item = id, text = ("Dearer now: %s (plan %s)"):format(P.CoinShort(best.buyout), P.CoinShort(planned)), at = "Auction House" }
	end
	return { kind = "ahbid", item = id, auction = best.auctionID, price = best.buyout, have = have, total = total,
		text = ("%s %s for %s"):format(label or "Buy", name, P.CoinShort(best.buyout)) .. progress }
end

-- Unlock quests (Data/ProfessionQuests.lua, the user 2026-12-02: "..."). A train step whose rank comes from a quest (Artisan Cooking:
-- Clamlette Surprise at Dirge Quikcleave) guides through it: its items go on the route's shopping list (MissingAll, so
-- they are bought with F at the AH before the trip), then take the quest, get what is left, hand it in. Every line says
-- what happens ("Take Clamlette Surprise"), never only "Talk to". Taking and handing in press Blizzard's own buttons
-- (the gossip quest button, Accept, Continue, Complete Quest) through the key's secure click, as a mouse click does.
local function MySide() return ns.MySide and ns.MySide() or "H" end
local function UnlockQuest(line, at)
	local list = ns.Data and ns.Data.ProfessionQuests
	if not list then return nil end
	for _, q in ipairs(list) do
		if q.kind == "rank" and q.line == line and q.at == at and (q.side == "B" or q.side == MySide()) then return q end
	end
	return nil
end
local function QuestDone(q)
	return C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and Plain(C_QuestLog.IsQuestFlaggedCompleted(q.id), "boolean") or false
end
local function QuestInLog(q)
	return C_QuestLog and C_QuestLog.GetLogIndexForQuestID and Plain(C_QuestLog.GetLogIndexForQuestID(q.id), "number") ~= nil
end
-- what the quest still needs in the bags (handed in from the bags): { { item, count }, ... }
local function QuestShort(q)
	local out = {}
	for _, n in ipairs(q.need) do
		local have = C_Item and C_Item.GetItemCount and Plain(C_Item.GetItemCount(n.id), "number") or 0
		if have < n.n then out[#out + 1] = { n.id, n.n - have } end
	end
	return out
end
RUN.UnlockQuest, RUN.QuestShort = UnlockQuest, QuestShort
-- the quest's NPC as the planner's NPCs are ({ name, c, x, y, z, zone }); the zone from the map once
local function QuestNpc(n)
	if n.zone == nil then
		local Nav = ns.Nav
		local zone = Nav and Nav.PlaceZone and select(4, Nav.PlaceZone({ c = n.c, wx = n.x, wy = n.y, wz = n.z }))
		n.zone = zone or false
	end
	return { name = n.name, c = n.c, x = n.x, y = n.y, z = n.z, zone = n.zone or nil }
end
-- Blizzard's gossip button for that quest (GossipFrameShared.lua: a quest button's ID is its questID), or nil
local function GossipQuestButton(questID)
	local gf = GossipFrame
	local box = gf and gf:IsShown() and gf.GreetingPanel and gf.GreetingPanel.ScrollBox
	if not (box and box.GetFrames) then return nil end
	for _, b in ipairs(box:GetFrames()) do
		if b.GetID and b:GetID() == questID and b:IsShown() and b.GetElementData then
			local ok, data = pcall(b.GetElementData, b)
			if ok and type(data) == "table" and data.info then return b end
		end
	end
	return nil
end
-- Blizzard's gossip option that opens the NPC's shop (an innkeeper asks first: live 2026-12-02, Innkeeper Fizzgrimble
-- for Refreshing Spring Water and F did nothing). The option is known by its icon: the game's own vendor gossip icon,
-- its file id asked from the game (GetFileIDFromPath), never a number written here.
-- 0.99.409 (report 20261206-024140 at Kray, Thunder Bluff's alchemy trainer: "..."): a trainer's "Train me" the same way, by the game's trainer gossip icon (path: the icon's file in the game).
local function GossipVendorButton(path)
	local gf = GossipFrame
	local box = gf and gf:IsShown() and gf.GreetingPanel and gf.GreetingPanel.ScrollBox
	if not (box and box.GetFrames) then return nil end
	local vendorIcon = GetFileIDFromPath and Plain(GetFileIDFromPath(path or "Interface\\GossipFrame\\VendorGossipIcon"), "number")
	if not vendorIcon then return nil end
	for _, btn in ipairs(box:GetFrames()) do
		if btn:IsShown() and btn.GetElementData then
			local ok, data = pcall(btn.GetElementData, btn)
			local info = ok and type(data) == "table" and data.buttonType == GOSSIP_BUTTON_TYPE_OPTION and data.info
			if info and (Plain(info.icon, "number") == vendorIcon or Plain(info.overrideIconID, "number") == vendorIcon) then return btn end
		end
	end
	return nil
end

-- A flight master that asks first ("I need a ride.", report 20261204-094016: "..."): while the route's next leg is a flight, its flight option is picked as the gossip opens - the flight map comes
-- up and F picks the destination, as at a flight master that opens it at once. The option is known by the game's own
-- taxi gossip icon (its file id asked from the game, as the vendor's above). Returns whether it picked one.
local function TakeTaxiGossip()
	local Nav = ns.Nav
	local leg = Nav and Nav.CurrentLeg and Nav.CurrentLeg()
	if not (leg and leg.kind == "ride" and leg.to and leg.to.kind == "flight") then return false end
	local taxiIcon = GetFileIDFromPath and Plain(GetFileIDFromPath("Interface\\GossipFrame\\TaxiGossipIcon"), "number")
	if not (taxiIcon and C_GossipInfo and C_GossipInfo.GetOptions and C_GossipInfo.SelectOption) then return false end
	local ok, options = pcall(C_GossipInfo.GetOptions)
	for _, option in ipairs(ok and type(options) == "table" and options or {}) do
		local id = Plain(option.gossipOptionID, "number")
		if id and (Plain(option.icon, "number") == taxiIcon or Plain(option.overrideIconID, "number") == taxiIcon) then
			C_GossipInfo.SelectOption(id)
			return true
		end
	end
	return false
end

local function ShortText(short)
	local parts = {}
	for _, m in ipairs(short) do parts[#parts + 1] = ("%d %s"):format(m[2], ItemName(m[1])) end
	return table.concat(parts, ", ")
end
local function QuestAction(q)
	local title = q.title
	local inLog = QuestInLog(q)
	local short = QuestShort(q)
	-- Blizzard's quest window on this quest: Accept, Continue, Complete Quest
	local qf = QuestFrame
	if qf and qf:IsShown() and GetQuestID and Plain(GetQuestID(), "number") == q.id then
		if QuestFrameDetailPanel and QuestFrameDetailPanel:IsShown() and QuestFrameAcceptButton and QuestFrameAcceptButton:IsEnabled() then
			return { kind = "click", btn = QuestFrameAcceptButton, role = "Quest", doing = "Accept " .. title, text = "Accept " .. title }
		end
		if QuestFrameProgressPanel and QuestFrameProgressPanel:IsShown() then
			if QuestFrameCompleteButton and QuestFrameCompleteButton:IsEnabled() then
				return { kind = "click", btn = QuestFrameCompleteButton, role = "Quest done", doing = "Hand in " .. title, text = "Hand in " .. title }
			end
			return { kind = "wait", role = "Quest done", doing = title .. ": still needed", text = "Still needed: " .. ShortText(short) }
		end
		if QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown() and QuestFrameCompleteQuestButton and QuestFrameCompleteQuestButton:IsEnabled() then
			return { kind = "click", btn = QuestFrameCompleteQuestButton, role = "Quest done", doing = "Complete " .. title, text = "Complete " .. title }
		end
	end
	-- the NPC's gossip: its button for this quest
	if not inLog or #short == 0 then
		local b = GossipQuestButton(q.id)
		if b then return { kind = "click", btn = b, role = inLog and "Quest done" or "Quest", doing = (inLog and "Hand in " or "Take ") .. title, text = (inLog and "Hand in " or "Take ") .. title } end
	end
	if not inLog then
		local a = GoTo(QuestNpc(q.giver), "Quest", "Take " .. title)
		if a then a.text = "Take " .. title .. " (" .. q.giver.name .. ")" end
		return a
	end
	if #short > 0 then
		-- bought and on its way by mail (AH purchases come by mail on Forever): the mailbox first
		local mailed = false
		for _, m in ipairs(short) do if PL.InMail(m[1]) > 0 then mailed = true break end end
		if mailed then
			local box = Mailbox()
			return { kind = "wait", role = "Mailbox", doing = "Get your mail", npc = box, at = "Mailbox",
				text = title .. ": get your mail" }
		end
		-- the AH errands (NextAction, MissingAll) buy what is listed; here what is still needed
		local auc = Auctioneer()
		if auc and auc.zone == Plain(GetRealZoneText and GetRealZoneText(), "string") and not Open("ah") then
			local a = GoTo(auc, "Auction House", "Buy for " .. title, short[1][1])
			if a then a.text = "Buy for " .. title .. ": " .. ShortText(short) end
			return a
		end
		return { kind = "wait", role = "Quest", doing = title .. ": get items", text = title .. ": get " .. ShortText(short) }
	end
	-- objectives that are not items (First Aid's Triage): done in the world first
	local complete = C_QuestLog and C_QuestLog.IsComplete and Plain(C_QuestLog.IsComplete(q.id), "boolean")
	if complete == false and #q.need == 0 then return { kind = "wait", role = "Quest", doing = title, text = title .. ": do its objectives" } end
	local a = GoTo(QuestNpc(q.ender), "Quest done", "Hand in " .. title)
	if a then a.text = "Hand in " .. title .. " (" .. q.ender.name .. ")" end
	return a
end

-- Crafting a step (the user 2026-12-02: "...", "show the time left"): the line shows the
-- time left (casts left x the recipe's cast time, C_Spell.GetSpellInfo) and the fire's time; a craft that stopped
-- says why (the game's own error, UI_ERROR_MESSAGE while the profession window is open) and F goes on. A cooking
-- fire: Forever's campfire kits (Data/Professions.lua: Basic, Journeyman, Expert Campfire Kit) are used with F.
-- How long a fire burns is not in our data: it is measured - from the kit F used to the next "Requires <fire>" -
-- and kept (plannerFire.seconds, the shortest seen); until then no fire clock is shown.
local FIRE_KITS = { 279974, 279961, 279981 } -- Expert, Journeyman, Basic
local function CastSeconds(spell)
	local info = spell and C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spell)
	local ms = info and Plain(info.castTime, "number")
	return ms and ms > 0 and ms / 1000 or nil
end
local function Clock(s)
	s = math.max(0, math.floor(s + 0.5))
	return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end
local function FireLeft()
	local secs = P.Record("plannerFire").seconds
	if not (RUN.fireAt and type(secs) == "number") then return nil end
	return secs - (GetTime() - RUN.fireAt)
end
local function TimeSuffix(a)
	if not a or a.kind ~= "craft" then return "" end
	local parts = {}
	local cs = CastSeconds(a.spell)
	if cs and a.count then parts[#parts + 1] = Clock(cs * a.count) .. " left" end
	local fl = FireLeft()
	if fl then parts[#parts + 1] = fl > 0 and ("fire " .. Clock(fl)) or "fire out" end
	return #parts > 0 and (" - " .. table.concat(parts, ", ")) or ""
end
RUN.TimeSuffix = TimeSuffix
-- "Requires Cooking Fire" -> "Cooking Fire" (SPELL_FAILED_REQUIRES_SPELL_FOCUS, the client's own words), else nil
local function FocusOf(msg)
	local fmt = type(SPELL_FAILED_REQUIRES_SPELL_FOCUS) == "string" and SPELL_FAILED_REQUIRES_SPELL_FOCUS or "Requires %s"
	local pat = "^" .. fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
	return type(msg) == "string" and msg:match(pat) or nil
end
-- the craft step's action when it stopped or its fire is out; nil: craft on
local function CraftStopAction(run, st, crafts)
	local stop = RUN.craftStop
	local fl = FireLeft()
	local cs = CastSeconds(st.spell) or 0
	local fireOut = run.line == 185 and fl ~= nil and fl <= cs
	if not stop and not fireOut then return nil end
	if (stop and stop.focus and run.line == 185) or fireOut then
		for _, kit in ipairs(FIRE_KITS) do
			if PL.BagCount(kit) > 0 then return { kind = "use", item = kit, fire = true, text = "Light a fire: " .. ItemName(kit) } end
		end
		return { kind = "wait", text = "Needs a cooking fire: stand by one, or get a campfire kit" }
	end
	if stop.focus then return { kind = "wait", text = "Needs " .. stop.focus } end
	return { kind = "craft", spell = st.spell, count = crafts, text = ("Stopped: %s - %s to go on"):format(stop.text, KEY) }
end

-- The next thing to do on this step: { kind, text, ... }.
local function StepAction(run)
	local st = Step(run)
	if not st then return { kind = "done", text = "Route done" } end
	local npc, role, rank, opt = Destination(run, st)
	if st.kind == "train" then
		local name = rank and rank.name or st.name
		local uq = UnlockQuest(run.line, st.at)
		if uq and not QuestDone(uq) then return QuestAction(uq) end
		-- 0.99.411 (reports 20261206-030912/030929 at Kray: "..."): a trainer's window that does not list the rank at all is not the place - the step goes on
		-- to the rank's own trainer; one that lists it unavailable (a level, a skill) says so in its window
		local info = P.LineInfo(run.line)
		local listed = Open("trainer") and RUN.RankListed(name, info and info.name or "")
		if Open("trainer") and listed then
			-- a rank's service is "<rank> <profession>" (live 2026-12-01: "Expert Leatherworking"); the rank word alone
			-- would match another profession's rank at that trainer
			local index = TrainerIndex(name, info and info.name or "")
			if index then return { kind = "train", index = index, name = (S.ServiceInfo(index)), text = "Train " .. name } end
			return { kind = "wait", text = "Train " .. name .. " in the window" }
		end
		if npc then
			if TargetName() == npc.name then return { kind = "talk", npc = npc, text = "Talk to " .. npc.name } end
			return { kind = "target", npc = npc, text = "Target " .. npc.name, role = role }
		end
		local _, book = SpecialRank(run.line, name)
		if book then
			if PL.BagCount(book) > 0 then return { kind = "use", item = book, text = "Read " .. ItemName(book) } end
			if PL.InMail(book) > 0 then return { kind = "wait", text = "Get your mail: " .. ItemName(book), npc = Mailbox(), role = "Mailbox", doing = "Get your mail" } end
			return { kind = "wait", text = "Buy " .. ItemName(book) .. " (a vendor or the Auction House)" }
		end
		return { kind = "wait", text = "Find a " .. ((P.LineInfo(run.line) or {}).name or "") .. " trainer" }
	end
	-- a recipe not known yet
	local recipe = P.Recipe(st.spell)
	if recipe and not PL.KnownRecipe(recipe) then
		-- the recipe item already owned, however it was bought (a vendor, the AH): learn it from the bags, or fetch it from
		-- the mail - never buy another (live 2026-12-02: Recipe: Nightfin Soup bought twice from Gikkix, 2 gold each, and
		-- it asked for a third; only the AH path had this)
		local rid = recipe.recipeItem
		if rid then
			-- just bought: the bags answer a moment later; no second purchase meanwhile
			local rb = RUN.recentBuy
			if rb and rb.item == rid and GetTime() - rb.at < 5 and PL.BagCount(rid) == 0 then return { kind = "wait", text = "Buying " .. ItemName(rid) .. "..." } end
			if PL.BagCount(rid) > 0 then return { kind = "use", item = rid, doing = "Learn " .. ItemName(rid), text = "Learn " .. ItemName(rid) } end
			if PL.InMail(rid) > 0 then
				return { kind = "wait", text = "Get your mail: " .. ItemName(rid), npc = Mailbox(), role = "Mailbox", at = "Mailbox", doing = "Get your mail", item = rid }
			end
		end
		-- whatever trainer is open: it teaches it -> learn it here (plantest 2026-12-01: Karolek's window listed Embossed
		-- Leather Gloves while F still said "Target Kamari", the trainer the route had picked)
		if Open("trainer") then
			local index = TrainerIndex(S.Name(recipe))
			if index then return { kind = "train", index = index, name = (S.ServiceInfo(index)), text = "Learn " .. S.Name(recipe) } end
		end
		-- 0.99.414 (report 20261206-042837 at Kray: "..."): the trainer
		-- we were sent to, its window open, without the recipe in it at all - not that trainer again this session, the next
		-- one of the recipe (Planner.lua PL.LearnOption)
		if npc and role == "Trainer" and Open("trainer") and Plain(UnitName("npc"), "string") == npc.name
			and not RUN.ServiceListed(S.Name(recipe)) then
			RUN.recipeMiss = RUN.recipeMiss or {}
			RUN.recipeMiss[recipe.spell] = RUN.recipeMiss[recipe.spell] or {}
			if not RUN.recipeMiss[recipe.spell][npc.name] then
				RUN.recipeMiss[recipe.spell][npc.name] = true
				Chat(("%s does not teach %s - on to the next trainer."):format(npc.name, S.Name(recipe)))
				return StepAction(run)
			end
		end
		-- the vendor we were sent to, open, without the pattern: a limited stock sold out (Tunkk: one Raptor Hide Harness,
		-- back after a while - Wowhead's comments, the user's screenshot 2026-12-03). Not that vendor again this session:
		-- the next one, else the AH, and the line says why.
		if npc and role == "Vendor" and Open("merchant") and recipe.recipeItem and not MerchantIndex(recipe.recipeItem)
			and Plain(UnitName("npc"), "string") == npc.name then
			RUN.recipeMiss = RUN.recipeMiss or {}
			RUN.recipeMiss[recipe.spell] = RUN.recipeMiss[recipe.spell] or {}
			if not RUN.recipeMiss[recipe.spell][npc.name] then
				RUN.recipeMiss[recipe.spell][npc.name] = true
				RUN.soldOut = { name = npc.name, item = recipe.recipeItem }
				-- the route priced this vendor: price it again without it (the pattern may cost far more on the AH, or
				-- another recipe is better now) - the same replan as an option change, on the next frame
				if npc.id then
					PL.soldOut[recipe.spell] = PL.soldOut[recipe.spell] or {}
					PL.soldOut[recipe.spell][npc.id] = true
					local why = ("%s has no %s now"):format(npc.name, ItemName(recipe.recipeItem))
					C_Timer.After(0, Guard(function() RUN.OptionChanged(why) end))
					return { kind = "wait", text = ("%s has no %s now - working out the route again"):format(npc.name, ItemName(recipe.recipeItem)) }
				end
				return StepAction(run)
			end
		end
		if opt and opt.kind == "ah" and recipe.recipeItem then
			local id = recipe.recipeItem
			local none = RUN.soldOut and RUN.soldOut.item == id and (" - %s has none now"):format(RUN.soldOut.name) or ""
			-- in your bags: use it (a secure /use: learning from an item is a protected action)
			if C_Item and C_Item.GetItemCount and (ns.Plain(C_Item.GetItemCount(id), "number") or 0) > 0 then
				return { kind = "use", item = id, text = "Learn " .. ItemName(id) }
			end
			if PL.InMail(id) > 0 then
				return { kind = "wait", text = "Get your mail: " .. ItemName(id), npc = Mailbox(), role = "Mailbox", at = "Mailbox", doing = "Get your mail" }
			end
			if Open("ah") then return AHItem(id, 1, "Buy") end
			local go = GoTo(Auctioneer(), "Auction House", "Buy " .. ItemName(id), id)
			if go then go.text = go.text .. none return go end
			return { kind = "wait", text = "Buy " .. ItemName(id) .. " on the Auction House" .. none, at = "Auction House" }
		end
		if opt and opt.kind == "ah" then return { kind = "wait", text = "Buy the recipe on the Auction House", at = "Auction House" } end
		if npc then
			if role == "Trainer" and Open("trainer") then
				local index = TrainerIndex(S.Name(recipe))
				if index then return { kind = "train", index = index, name = (S.ServiceInfo(index)), text = "Learn " .. S.Name(recipe) } end
			end
			if role == "Vendor" and Open("merchant") and recipe.recipeItem then
				local index = MerchantIndex(recipe.recipeItem)
				if index then return { kind = "merchant", index = index, count = 1, item = recipe.recipeItem, doing = "Buy " .. ItemName(recipe.recipeItem), text = "Buy " .. ItemName(recipe.recipeItem) } end
			end
			-- on the way: what for, with the recipe's own icon (the user 2026-12-02: "...")
			local doing = role == "Vendor" and rid and ("Buy " .. ItemName(rid)) or ("Learn " .. S.Name(recipe))
			if TargetName() == npc.name then return { kind = "talk", npc = npc, role = role, item = role == "Vendor" and rid or nil, doing = doing, text = "Talk to " .. npc.name } end
			return { kind = "target", npc = npc, role = role, item = role == "Vendor" and rid or nil, doing = doing, text = "Target " .. npc.name }
		end
		return { kind = "wait", text = "Learn " .. S.Name(recipe) }
	end
	if RUN.buying and GetTime() - (RUN.buying.at or 0) > 10 then RUN.buying = nil end -- no answer: not stuck
	if RUN.buying then return { kind = "wait", text = "Buying " .. ItemName(RUN.buying.item) .. "...", at = "Auction House" } end
	-- reagents
	local missing, crafts = Missing(run, st)
	-- an intermediate the route makes (Light Leather from scraps): its materials first, then craft it
	local info0 = P.LineInfo(run.line)
	if #missing > 0 and st.make then
		for _, m in ipairs(missing) do
			local mk = st.make[m[1]]
			-- an essence of the other size: use it (3 lesser combine, a greater splits) - no recipe, a secure /use
			if mk and mk.convert then
				local from = mk.convert
				local per = 3
				local isGreater = false
				for _, pair in ipairs(R.ESSENCES) do if pair[2] == m[1] then isGreater = true end end
				local needFrom = isGreater and m[2] * per or math.ceil(m[2] / per)
				if PL.CarryCount(from) >= (isGreater and per or 1) then
					return { kind = "use", item = from, text = (isGreater and "Use %s to combine 3 into %s" or "Use %s to split it into 3 %s"):format(ItemName(from), ItemName(m[1])) }
				end
				missing = { { from, needFrom - PL.Owned(from) > 0 and (needFrom - PL.Owned(from)) or needFrom } }
				break
			end
			-- (a bar is smelted in Mining's Smelting window: mk.line, Route.lua's smelting makers)
			local mline = mk and mk.line or run.line
			local mr = mk and PL.StepRecipe(mline, { kind = "craft", spell = mk.spell })
			if mr then
				local makeN = math.max(1, math.ceil(m[2] / math.max(1, mr.count)))
				local sub = {}
				for _, rg in ipairs(mr.reagents) do
					local need = rg[2] * makeN - PL.Owned(rg[1])
					if need > 0 then sub[#sub + 1] = { rg[1], need } end
				end
				if #sub == 0 then
					if Open("craft") and P.OpenLine() == mline then
						return { kind = "craft", spell = mk.spell, count = makeN, text = ("Make %d %s"):format(makeN * math.max(1, mr.count), ItemName(m[1])) }
					end
					local openName = mline == R.SMELT_LINE and SmeltingName() or (info0 and info0.name)
					return { kind = "open", spell = openName, text = "Open " .. (openName or "the profession") .. " to make " .. ItemName(m[1]) }
				end
				missing = sub
				break
			end
		end
	end
	if #missing > 0 then
		-- 0.99.411 (report 20261206-030015, "..."): with "Buy it all at the start" the step's own buy is the whole route's count of that item
		-- in one purchase - the step asked for 1 Mageroyal, then "For the rest of the route" for 25 more
		if PL.Options().buyAll ~= false and RUN.MissingAll then
			local routeShort = {}
			for _, r in ipairs(RUN.MissingAll(run)) do routeShort[r[1]] = r[2] end
			local all = {}
			for i, m in ipairs(missing) do all[i] = { m[1], math.max(m[2], routeShort[m[1]] or 0) } end
			missing = all
		end
		-- what the open window can sell first: a vendor's items, then the AH's (an item a vendor sells for no more than
		-- the AH's cheapest is never bought on the AH: plantest 2026-12-01, Coarse Thread 10c at a vendor, 15c on the AH)
		if Open("merchant") then
			for _, m in ipairs(missing) do
				local index = MerchantIndex(m[1])
				if index then return { kind = "merchant", index = index, item = m[1], count = m[2], text = ("Buy %d %s"):format(m[2], ItemName(m[1])) } end
			end
		end
		local function AtVendor(id)
			local item = R.Item(id)
			local vendor = item and item.buy and item.buy > 0 and item.buy
			if not vendor then return false end
			local ladder = ns.AuctionScan and ns.AuctionScan.Ladder and ns.AuctionScan.Ladder(id)
			local ah = ladder and ladder[1] or (S.AuctionPrice(id))
			return not ah or ah >= vendor * R.AH_OVER_VENDOR
		end
		-- F buys commodities only (StartCommoditiesPurchase); an item that does not stack is one auction each, bought by
		-- hand (plantest 2026-12-01: Fine Leather Gloves, 2312)
		local function Commodity(id) return IsCommodity(id) end
		if Open("ah") then
			-- (an item dearer now than the scan said is not offered again until a new scan: RUN.TooDear)
			local dear = RUN.dear or {}
			local dearItem
			for _, m in ipairs(missing) do
				if dear[m[1]] then dearItem = dearItem or m[1]
				elseif not AtVendor(m[1]) and Commodity(m[1]) then return { kind = "ahbuy", item = m[1], count = m[2], text = ("Buy %d %s"):format(m[2], ItemName(m[1])) } end
			end
			for _, m in ipairs(missing) do
				if not AtVendor(m[1]) and not dear[m[1]] then return AHItem(m[1], m[2], "Buy") end
			end
			if dearItem then
				local d = dear[dearItem]
				-- (0.99.415: the item as the title with its icon, the line short - report 20261206-045058)
				local text = d.plan > 0 and ("Dearer now: %s (scan %s)"):format(P.CoinShort(d.live), P.CoinShort(d.plan))
					or "No scan price: buy it by hand"
				return { kind = "wait", doing = ItemName(dearItem), item = dearItem, text = text, at = "Auction House" }
			end
		end
		local m = missing[1]
		local buyText = ("Buy %d %s"):format(m[2], ItemName(m[1]))
		-- (a vendor window open that does not sell it: not that vendor again - review 2026-12-01, a Talk loop)
		if AtVendor(m[1]) and not Open("merchant") then
			local also = {}
			for _, other in ipairs(missing) do if AtVendor(other[1]) then also[#also + 1] = other[1] end end
			return GoTo(VendorFor(m[1], also), "Vendor", buyText, m[1])
				or { kind = "wait", text = buyText .. ": no vendor known for it", missing = missing }
		end
		return GoTo(Auctioneer(), "Auction House", buyText, m[1])
			or { kind = "wait", text = buyText, missing = missing, at = "Auction House" }
	end
	-- owned, but some of it is still in the mailbox (AH purchases come by mail): fetch it first
	local r2 = PL.StepRecipe(run.line, st)
	if r2 then
		local inMail = {}
		for _, rg in ipairs(r2.reagents) do
			local need = rg[2] * (crafts or 1)
			if PL.BagCount(rg[1]) < need and PL.InMail(rg[1]) > 0 then inMail[#inMail + 1] = ItemName(rg[1]) end
		end
		if #inMail > 0 then
			local box = Mailbox()
			return { kind = "wait", text = "Get your mail: " .. table.concat(inMail, ", "), npc = box, role = "Mailbox", at = "Mailbox", doing = "Get your mail" }
		end
		-- owned, but in the bank: the craft cannot use it (the user 2026-12-03: "..." - it
		-- was in the bank; "keep an eye out for that and tell the user")
		local inBank = {}
		for _, rg in ipairs(r2.reagents) do
			local need = rg[2] * (crafts or 1)
			local carry = PL.CarryCount(rg[1])
			local bank = PL.BagCount(rg[1]) - carry
			if carry < need and bank > 0 then inBank[#inBank + 1] = ("%d %s"):format(math.min(bank, need - carry), ItemName(rg[1])) end
		end
		if #inBank > 0 then
			local D = ns.MapFindData
			local banker = D and D.KINDS and D.KINDS.banker and NearestNpc({ D.KINDS.banker })
			-- (0.99.387, report 20261204-095442: "..." - it only said what to take.
			-- With the bank open F takes it out: whole stacks until you carry enough, RUN.BankMoves)
			local wants = {}
			for _, rg in ipairs(r2.reagents) do
				local short = rg[2] * (crafts or 1) - PL.CarryCount(rg[1])
				if short > 0 and PL.BagCount(rg[1]) - PL.CarryCount(rg[1]) > 0 then wants[#wants + 1] = { rg[1], short } end
			end
			if BankFrame and BankFrame:IsShown() and #RUN.BankMoves(wants) > 0 then
				return { kind = "bank", wants = wants, text = "Take out: " .. table.concat(inBank, ", "), at = "Bank", doing = "Get it from your bank" }
			end
			return { kind = "wait", text = "Take out of your bank: " .. table.concat(inBank, ", "), npc = banker, role = "Banker", at = "Bank", doing = "Get it from your bank" }
		end
	end
	-- a tool the recipe asks for and you do not carry (0.99.391, Data/ProfessionTools.lua: a Blacksmith Hammer, an
	-- Arclight Spanner, a rod ...): out of your bank, from a vendor that sells it, from the Auction House - before the
	-- craft, which the game would only refuse
	-- (the game's own word first: with the profession open and the recipe makeable it says so - then no errand, unless
	-- a craft was just refused. A tool kept somewhere this file does not count must never hold the step up.)
	local makeable = false
	if Open("craft") and not RUN.craftStop and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
		local ok, recipeInfo = pcall(C_TradeSkillUI.GetRecipeInfo, st.spell)
		makeable = ok and type(recipeInfo) == "table" and Plain(recipeInfo.craftable, "boolean") == true and (Plain(recipeInfo.numAvailable, "number") or 0) > 0
	end
	for _, tool in ipairs(makeable and NO_TOOLS or RUN.MissingTools(st.spell)) do
		local name = RUN.ToolName(tool.item)
		for _, alt in ipairs(tool.alts) do
			if PL.BagCount(alt) - PL.CarryCount(alt) > 0 then
				local wants = { { alt, 1 } }
				if BankFrame and BankFrame:IsShown() and #RUN.BankMoves(wants) > 0 then
					return { kind = "bank", wants = wants, text = "Take out: " .. RUN.ToolName(alt), at = "Bank", doing = "Get it from your bank" }
				end
				local D = ns.MapFindData
				local banker = D and D.KINDS and D.KINDS.banker and NearestNpc({ D.KINDS.banker })
				return { kind = "wait", text = "Take out of your bank: " .. RUN.ToolName(alt), npc = banker, role = "Banker", at = "Bank", doing = "Get it from your bank" }
			end
		end
		if Open("merchant") then
			local index = MerchantIndex(tool.item)
			if index then return { kind = "merchant", index = index, item = tool.item, count = 1, text = "Buy " .. name, doing = "A tool for " .. (st.name or "this recipe") } end
		else
			local vendor = VendorFor(tool.item, {})
			local go = vendor and GoTo(vendor, "Vendor", "Buy " .. name, tool.item)
			if go then
				go.doing = "A tool for " .. (st.name or "this recipe")
				return go
			end
		end
		if S.AuctionPrice(tool.item) then
			if Open("ah") then return AHItem(tool.item, 1, "Buy") end
			local go = GoTo(Auctioneer(), "Auction House", "Buy " .. name, tool.item)
			if go then return go end
		end
		return { kind = "wait", text = ("Needs %s: you carry none"):format(name) }
	end
	-- craft
	local info = P.LineInfo(run.line)
	if Open("craft") and P.OpenLine() == run.line then
		local stopped = CraftStopAction(run, st, crafts)
		if stopped then return stopped end
		local station = PL.Station({ out = st.out })
		-- more crafts than points left: a yellow recipe gives a point only now and then (the user 2026-12-03: "..."); the step ends when the skill reaches its end, whatever is still in the count
		-- (0.99.387, the user's pick: the goal, not a count that jumps - "...", and about how many that takes.
		-- F makes what you can of that; the step ends when the skill reaches its end, whatever is still in the count)
		local prof = Prof(run)
		local skill = math.max(prof and prof.skill or st.from, st.from)
		local span = math.max(1, st.to - st.from)
		local about = math.max(1, math.ceil((st.crafts or 1) * math.max(0, st.to - skill) / span - 1e-9))
		local text = ("Craft to %d"):format(st.to) .. (about > 1 and ("  \194\183  about %d"):format(about) or "")
		return { kind = "craft", spell = st.spell, count = crafts, about = about, text = text .. (station and (" at your " .. station) or "") }
	end
	return { kind = "open", spell = info and info.name, text = "Open " .. (info and info.name or "the profession") }
end


-- Errands before a trip and for the whole route (the user 2026-12-01: "..."). The step's own action
-- (StepAction) comes last; before it:
--   1 a trainer window open: every recipe of the route it teaches now is learned (not only this step's)
--   2 the AH or a vendor open: what the whole rest of the route needs is bought there
--   3 the step sends you to another zone: first what can be done here - recipes of later steps from a trainer here
--     (skill allowing), the rest of the route's materials at the AH or a trade vendor here
local function Here() return Plain(GetRealZoneText and GetRealZoneText(), "string") end

local function VendorCheaper(id)
	local item = R.Item(id)
	local vendor = item and item.buy and item.buy > 0 and item.buy
	if not vendor then return false end
	local ladder = ns.AuctionScan and ns.AuctionScan.Ladder and ns.AuctionScan.Ladder(id)
	local ah = ladder and ladder[1] or (S.AuctionPrice(id))
	return not ah or ah >= vendor * R.AH_OVER_VENDOR
end
local function Stacks(id)
	-- (0.99.415: the game's own word first - IsCommodity; a recipe can be a commodity)
	local A = C_AuctionHouse
	local ok, status = false, nil
	if A and A.GetItemCommodityStatus then ok, status = pcall(A.GetItemCommodityStatus, id) end
	status = ok and Plain(status, "number") or 0
	if status == 2 then return true elseif status == 1 then return false end
	local item = R.Item(id)
	if item then return (item.stack or 1) > 1 end
	-- an item outside our recipe data (an unlock quest's Giant Egg): the game's stack size
	local n = C_Item and C_Item.GetItemMaxStackSizeByID and Plain(C_Item.GetItemMaxStackSizeByID(id), "number")
	return (n or 1) > 1
end

-- The later step an item is bought for, when the step under way does not use it (the user 2026-12-03: "..." - 5 Thick Armor Kit at 66, for a Forever pattern at 185): nil when it is for now.
local function BoughtFor(run, id)
	if not (run and id) then return nil end
	local cur = run.cur or 1
	for i = cur, #run.steps do
		local st = run.steps[i]
		local r = st.kind == "craft" and PL.StepRecipe(run.line, st)
		if r then
			for _, rg in ipairs(r.reagents) do
				if rg[1] == id then return i > cur and st or nil end
			end
		end
	end
	return nil
end

-- What the rest of the route still needs bought: { { item, count }, ... } (this step's points left, every later step
-- whole; intermediates the route makes are left out - their materials come with their step).
-- What the rest of the route uses of each item, and the items in route order (before what you own is taken off).
local function RouteNeed(run)
	-- 0.99.417 (the user 2026-12-06 after Alchemy 1-275: "..."):
	--   * what an earlier step of the route makes is used by the later ones, not bought (Fire Oil: 130 bought while the
	--     route made 60 of its own for Elixir of Fire Power);
	--   * the later steps' cushions are pooled per item - one cushion over the sum of their variances, not one per step
	--     added up (the steps' bad luck does not all fall at once); the step you are on keeps its own (Missing).
	local need, order, var, mean, produced = {}, {}, {}, {}, {}
	local cur = run.cur or 1
	for i = cur, #run.steps do
		local st = run.steps[i]
		if st.kind == "craft" then
			local r = PL.StepRecipe(run.line, st)
			local crafts = st.crafts or 0
			if i == cur then crafts = select(4, Missing(run, st)) or crafts end
			if r then
				for _, rg in ipairs(r.reagents) do
					local id = rg[1]
					if not (st.make and st.make[id]) then
						local units = rg[2] * crafts
						local own = math.min(units, produced[id] or 0)
						if own > 0 then produced[id] = produced[id] - own units = units - own end
						if not need[id] then order[#order + 1] = id end
						need[id] = (need[id] or 0) + units
						if i ~= cur and units > 0 then
							var[id] = (var[id] or 0) + rg[2] * rg[2] * (st.var or 0)
							mean[id] = (mean[id] or 0) + units
						end
					end
				end
				if r.out then produced[r.out] = (produced[r.out] or 0) + crafts * math.max(1, r.count or 1) end
			end
		end
	end
	for id, v in pairs(var) do
		local cushion = math.min(RUN.CUSHION_LATER_Z * math.sqrt(v), RUN.CUSHION_CAP * (mean[id] or 0))
		need[id] = need[id] + math.ceil(cushion - 1e-9)
	end
	-- the items of unlock quests not done yet (Artisan Cooking: Clamlette Surprise), bought with the rest
	for i = run.cur or 1, #run.steps do
		local st = run.steps[i]
		local uq = st.kind == "train" and UnlockQuest(run.line, st.at)
		if uq and not QuestDone(uq) then
			for _, n in ipairs(uq.need) do
				if not need[n.id] then order[#order + 1] = n.id end
				need[n.id] = (need[n.id] or 0) + n.n
			end
		end
	end
	return need, order
end
local function MissingAll(run)
	local need, order = RouteNeed(run)
	local out = {}
	-- (with "Use your alts' items": what your alts hold is left to the mail - the plan says what to send; what never
	-- arrives is bought when its step comes, Missing)
	local alts = PL.Options().owned ~= false and PL.Options().alts ~= false and PL.AltCount
	for _, id in ipairs(order) do
		local short = need[id] - PL.Owned(id) - (alts and alts(id) or 0)
		if short > 0 then out[#out + 1] = { id, short } end
	end
	return out
end
RUN.MissingAll = MissingAll
RUN.RouteNeed = RouteNeed

-- 0.99.411 (reports 20261206-030206 / 030243 at Thunder Bluff's mailbox: "..."): at
-- an open mailbox F takes what the rest of the route still needs in your bags - every letter, any page, any of its
-- attachments - one attachment at a time, each after the game answered the last (MAIL_INBOX_UPDATE), and stops when it
-- has enough, the mailbox closes or the bags are full. Never a letter with a C.O.D. (it costs). TakeInboxItem: an
-- ordinary call, no hardware event needed.
-- The items and counts to take: { [item] = count } or nil when the mail holds none of what is needed.
local function MailWants(run)
	local need = RouteNeed(run)
	local want, any = {}, false
	for id, n in pairs(need) do
		local w = n - PL.BagCount(id)
		if w > 0 and PL.MailCount(id) > 0 then want[id] = w any = true end
	end
	-- (0.99.414, report 20261206-044558 in Undercity: "..." - the step was a recipe bought on
	-- the AH, Recipe: Troll's Blood Elixir: the recipes the route still has to learn, one of each, are taken too)
	for i = run.cur or 1, #run.steps do
		local st = run.steps[i]
		local recipe = st.kind == "craft" and P.Recipe(st.spell)
		local rid = recipe and not PL.KnownRecipe(recipe) and recipe.recipeItem
		if rid and not want[rid] and PL.BagCount(rid) < 1 and PL.MailCount(rid) > 0 then want[rid] = 1 any = true end
	end
	return any and want or nil
end
local function MailOpen()
	local f = _G.InboxFrame
	return f and f.IsVisible and f:IsVisible() and true or false
end
local function FreeSlots()
	local free = 0
	local api = C_Container
	for bag = 0, 4 do
		local n = api and api.GetContainerNumFreeSlots and Plain((api.GetContainerNumFreeSlots(bag)), "number")
		free = free + (n or 0)
	end
	return free
end
local mailTake -- { want = { [item] = count }, at = when the last take went out }
RUN.MAIL_STEP, RUN.MAIL_WAIT = 0.2, 2
local function TakeNext()
	local t = mailTake
	if not t then return end
	if not MailOpen() or InCombat() then mailTake = nil RUN.Update() return end
	local n = Plain(GetInboxNumItems and GetInboxNumItems(), "number") or 0
	for i = 1, n do
		local _, _, _, _, _, cod, _, items = GetInboxHeaderInfo(i)
		cod, items = Plain(cod, "number") or 0, Plain(items)
		if items and items ~= 0 and cod == 0 then
			for a = 1, (tonumber(ATTACHMENTS_MAX_RECEIVE) or 16) do
				local _, itemID, _, count = GetInboxItem(i, a)
				itemID, count = Plain(itemID, "number"), Plain(count, "number") or 1
				if itemID and (t.want[itemID] or 0) > 0 then
					if FreeSlots() <= 0 then
						Chat("your bags are full - make room and press " .. KEY .. " again.")
						mailTake = nil
						RUN.Update()
						return
					end
					t.want[itemID] = t.want[itemID] - count
					t.at = GetTime()
					pcall(TakeInboxItem, i, a)
					-- the next one after the game's answer (MailInbox), or MAIL_WAIT at most
					C_Timer.After(RUN.MAIL_WAIT, Guard(function() if mailTake == t and GetTime() - t.at >= RUN.MAIL_WAIT - 0.01 then TakeNext() end end))
					return
				end
			end
		end
	end
	mailTake = nil -- nothing more to take
	RUN.Update()
end
RUN.TakeNext = TakeNext
function RUN.MailInbox()
	local t = mailTake
	if t and t.at then C_Timer.After(RUN.MAIL_STEP, Guard(function() if mailTake == t then TakeNext() end end)) end
end
function RUN.TakingMail() return mailTake ~= nil end
-- (docs/harness/planner.lua: the take loop without a route)
function RUN.TakeMailForTest(want) mailTake = { want = want } TakeNext() end

-- Recipes of later steps not known yet: { recipe, how } in route order.
local function LaterRecipes(run)
	local out, seen = {}, {}
	for i = run.cur or 1, #run.steps do
		local st = run.steps[i]
		local recipe = st.kind == "craft" and P.Recipe(st.spell)
		if recipe and not seen[recipe] and not PL.KnownRecipe(recipe) then
			seen[recipe] = true
			out[#out + 1] = { recipe = recipe, how = PL.LearnOption(recipe) }
		end
	end
	return out
end

-- The buy page F opened is on screen with its count: F presses Blizzard's own Buy, then the dialog's Buy Now
-- (the user 2026-12-01: "..."). The same buttons and code as a mouse click, which bought in game
-- (SpookieProbe ahbuy trace 23:24). Asked first in NextAction, so it holds for every AH buy: the step's own
-- materials and the rest of the route's (23:48: "For the rest of the route" re-opened the page on every F).
local function PageAction()
	local o = RUN.opened
	local ahf = AuctionHouseFrame
	local page = ahf and ahf.CommoditiesBuyFrame
	local disp = type(page) == "table" and page.IsShown and page:IsShown() and page.BuyDisplay
	-- (too dear: no count was set and F leaves the page alone - RUN.TooDear)
	if not (o and o.got and not o.dear and type(disp) == "table" and disp.GetItemID) then return nil end
	local okI, shownItem = pcall(disp.GetItemID, disp)
	if not (okI and shownItem == o.item) then return nil end
	local dlg = ahf.BuyDialog
	local okQ, qty = pcall(disp.GetQuantitySelected, disp)
	qty = okQ and Plain(qty, "number") or o.count
	if dlg and dlg:IsShown() then
		local now = dlg.BuyNowButton
		if now and now:IsShown() and now:IsEnabled() then
			-- the game's own quote, read before F presses Buy Now: over PRICE_SLACK of the scan's price, F does not buy
			-- (the user 2026-12-05: cheap listings for the scan, gone at the buy - "...")
			local pf = dlg.PriceFrame
			local okP, total = false, nil
			if pf and pf.GetAmount then okP, total = pcall(pf.GetAmount, pf) end
			total = okP and Plain(total, "number") or nil
			local top = RUN.PlanUnit(o.item, qty)
			if total and qty > 0 and not RUN.PriceOk(total / qty, top) then
				RUN.TooDear(o.item, math.floor(total / qty), top)
				return { kind = "wait", text = ("Too dear: %s each (scan %s) - Cancel"):format(P.CoinShort(math.floor(total / qty)), P.CoinShort(top or 0)), at = "Auction House" }
			end
			return { kind = "ahclick", btn = now, item = o.item, text = ("Confirm: buy %d %s"):format(qty, ItemName(o.item)) }
		end
		return { kind = "wait", text = "Waiting for the price...", at = "Auction House" }
	end
	local buyBtn = disp.BuyButton
	if buyBtn and buyBtn:IsEnabled() and qty > 0 then
		return { kind = "ahclick", btn = buyBtn, item = o.item, text = ("Buy %d %s"):format(qty, ItemName(o.item)) }
	end
	return nil
end

-- The arrow's route flies first (the user 2026-12-02: "...", Thunder Bluff): at the
-- flight master F talks (the interact key, as for any NPC step), and on the flight map F clicks the route's
-- destination (Blizzard's TaxiButton, the same as a mouse click). The step's NPC stays the arrow's goal.
local function FlightAction(a)
	local Nav = ns.Nav
	if not (Nav and Nav.CurrentLeg and Nav.RouteState) then return nil end
	local leg = Nav.CurrentLeg()
	-- in the air: the game's own answer (UnitOnTaxi). The arrow's "riding" is set already within 15 yards of the flight
	-- master (Navigation.lua), so F did nothing at Bulkrek Ragefist (live 2026-12-02)
	if UnitOnTaxi and Plain(UnitOnTaxi("player"), "boolean") then return nil end
	if not (leg and leg.kind == "ride" and leg.to and leg.to.kind == "flight") then return nil end
	local dest = leg.to.label
	if type(dest) ~= "string" or dest == "" then return nil end
	if TaxiFrame and TaxiFrame:IsShown() then
		local slot = ns.TaxiHighlight and ns.TaxiHighlight.FindSlot and ns.TaxiHighlight.FindSlot(dest)
		local b = slot and _G["TaxiButton" .. slot]
		if b and b:IsShown() then return { kind = "click", btn = b, npc = a.npc, role = a.role, text = "Fly to " .. dest } end
		return { kind = "wait", npc = a.npc, role = a.role, text = "Pick " .. dest .. " on the flight map" }
	end
	return { kind = "talk", npc = a.npc, role = a.role, text = "Talk to the flight master" }
end

local function BuyFrom(list, label)
	if Open("merchant") then
		for _, m in ipairs(list) do
			local index = MerchantIndex(m[1])
			if index then return { kind = "merchant", index = index, item = m[1], count = m[2], text = ("Buy %d %s"):format(m[2], ItemName(m[1])), doing = label } end
		end
	end
	if Open("ah") then
		for _, m in ipairs(list) do
			if not VendorCheaper(m[1]) and Stacks(m[1]) then return { kind = "ahbuy", item = m[1], count = m[2], text = ("Buy %d %s"):format(m[2], ItemName(m[1])), doing = label } end
		end
		for _, m in ipairs(list) do
			if not VendorCheaper(m[1]) then return AHItem(m[1], m[2], "Buy") end
		end
	end
	return nil
end

-- an action that buys an item (BoughtFor names the later step it is for)
local BUYS = { ahconfirm = true, ahbuy = true, ahclick = true, ahbid = true, ahsearch = true, merchant = true }
local BUSY = { ahconfirm = true, ahbuy = true, ahopen = true, ahclick = true, ahbid = true, ahsearch = true, train = true, merchant = true, craft = true, use = true }
-- The scan the route starts with (Planner.lua PL.Start: prices older than PL.FRESH; the user 2026-12-05, report 015024:
-- "..."): to the auctioneer, F scans, the route is worked out again when the scan is saved
-- (RUN.ScanDone). The game's 15 minutes still running (a scan whose save failed, report 015226): not held up - the
-- route goes on meanwhile, and the scan is asked for once the game allows it.
local function ScanAction(run)
	if not run.scanFirst then return nil end
	local at = PL.LastScan()
	if at and at > run.scanFirst then run.scanFirst = nil return nil end
	local Sc = ns.AuctionScan
	if not (Sc and Sc.Start) then run.scanFirst = nil return nil end
	if Sc.state and Sc.state ~= "idle" then
		return { kind = "wait", text = "Scanning the Auction House...", doing = "Scan the Auction House", at = "Auction House" }
	end
	if (Sc.Cooldown and Sc.Cooldown() or 0) > 0 then return nil end
	if Open("ah") then return { kind = "scan", text = "Scan the Auction House", doing = "Scan the Auction House", at = "Auction House" } end
	local go = GoTo(Auctioneer(), "Auction House", "Scan the Auction House")
	if go then return go end
	return { kind = "wait", text = "Scan the Auction House", doing = "Scan the Auction House", at = "Auction House" }
end
RUN.ScanAction = ScanAction

function RUN.ScanDone()
	RUN.dear = nil -- new prices: what was too dear is asked again
	local run = Run()
	if not (run and run.scanFirst) then return end
	run.scanFirst = nil
	RUN.OptionChanged() -- the new prices: the route worked out again
end
if ns.AuctionScan and ns.AuctionScan.onDone then
	ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = function() RUN.ScanDone() end
end

local function NextAction(run)
	-- a buy confirmed and its answer not in yet: nothing else is offered (0.99.326 live 00:41: between Buy Now and the
	-- success the eggs were not counted yet, so "Buy 12 Giant Egg" came back and the next F opened the same buy again)
	if RUN.buying and GetTime() - (RUN.buying.at or 0) > 10 then RUN.buying = nil end
	if RUN.buying then return { kind = "wait", text = "Buying " .. ItemName(RUN.buying.item) .. "...", at = "Auction House" } end
	local scan = ScanAction(run)
	if scan then return scan end
	if Open("ah") then
		local pa = PageAction()
		if pa then return pa end
	end
	local a = StepAction(run)
	if BUSY[a.kind] or (a.kind == "wait" and (a.text or ""):find("^Buying")) or a.kind == "done" then return a end
	local prof = Prof(run)
	local skill = prof and prof.skill or 0
	-- 1 a trainer open: learn every route recipe it has now
	if Open("trainer") then
		for _, e in ipairs(LaterRecipes(run)) do
			local index = TrainerIndex(S.Name(e.recipe))
			if index then return { kind = "train", index = index, name = (S.ServiceInfo(index)), text = "Learn " .. S.Name(e.recipe) .. " (for later)" } end
		end
	end
	-- 2 the AH or a vendor open: the whole route's materials - and its recipes sold on the AH (report 20261204-100640,
	-- "...": the pattern of a later step sent him back to the Auction House).
	-- "Buy it all at the start" unticked (Planner.lua options.buyAll, the user's word 2026-12-04: "..."): nothing ahead - each step buys its own when it comes.
	local buyAll = PL.Options().buyAll ~= false
	if buyAll and (Open("ah") or Open("merchant")) then
		local buy = BuyFrom(MissingAll(run), "For the rest of the route")
		if buy then return buy end
		-- a vendor that sells a tool a later step asks for and you own nowhere: bought while you stand there
		if Open("merchant") then
			for i = run.cur or 1, #run.steps do
				local later = run.steps[i]
				for _, tool in ipairs(later.kind == "craft" and RUN.MissingTools(later.spell) or NO_TOOLS) do
					local owned = false
					for _, alt in ipairs(tool.alts) do if PL.Owned(alt) > 0 then owned = true end end
					local index = not owned and MerchantIndex(tool.item)
					if index then return { kind = "merchant", index = index, item = tool.item, count = 1, text = "Buy " .. RUN.ToolName(tool.item), doing = "For the rest of the route" } end
				end
			end
		end
		if Open("ah") then
			for _, e in ipairs(LaterRecipes(run)) do
				local id = e.how and e.how.kind == "ah" and e.recipe.recipeItem
				if id and PL.Owned(id) < 1 and not (RUN.ahTried and RUN.ahTried["recipe:" .. id]) then
					-- searched and none listed, or dearer now than the plan counted: not this visit - its own step asks again
					local s = RUN.search
					local mine = s and s.item == id
					local buyRecipe = not (mine and not s.pending and not s.best) and AHItem(id, 1, "Buy") or nil
					if buyRecipe and (buyRecipe.kind ~= "wait" or (mine and s.pending)) then
						buyRecipe.doing = "For the rest of the route"
						return buyRecipe
					end
					RUN.ahTried = RUN.ahTried or {}
					RUN.ahTried["recipe:" .. id] = true
				end
			end
		end
	end
	-- 3 off to another zone: the errands here first
	local here = Here()
	local far = (a.kind == "target" or a.kind == "talk") and a.npc and a.npc.zone and here and a.npc.zone ~= here
	if far and not buyAll then
		local fa = FlightAction(a)
		if fa then return fa end
		return a
	end
	if far then
		local before = "Before " .. a.npc.zone .. ": "
		for _, e in ipairs(LaterRecipes(run)) do
			local how = e.how
			if how and how.npc and how.npc.zone == here and S.Required(e.recipe) <= skill then
				local g = GoTo(how.npc, how.kind == "trainer" and "Trainer" or "Vendor", "Learn " .. S.Name(e.recipe) .. " now")
				if g then return g end
			end
		end
		local list = MissingAll(run)
		if #list > 0 then
			local ahList, vendorList = {}, {}
			for _, m in ipairs(list) do
				if VendorCheaper(m[1]) then vendorList[#vendorList + 1] = m else ahList[#ahList + 1] = m end
			end
			-- only items the last scan saw listed, and one visit per zone: what the AH or vendor did not have stays
			-- missing and the trip goes on (review 2026-12-01: an unlisted item sent you back to the AH forever)
			local listed = {}
			for _, m in ipairs(ahList) do
				if (ns.AuctionScan and ns.AuctionScan.Ladder and ns.AuctionScan.Ladder(m[1])) or S.AuctionPrice(m[1]) then listed[#listed + 1] = m end
			end
			-- the AH errand stays until each listed item was opened with F (RUN.ahTried, OpenBuy); opening and closing
			-- the AH without buying no longer counts as done (23:48: it sent you to Tanaris with nothing bought)
			local untried = {}
			for _, m in ipairs(listed) do
				if not (RUN.ahTried and RUN.ahTried[m[1]]) then untried[#untried + 1] = m end
			end
			listed = untried
			local auc = #listed > 0 and Auctioneer()
			if auc and auc.zone == here then return GoTo(auc, "Auction House", "Buy materials for later", listed[1][1]) end
			local alsoIds = {}
			for _, m in ipairs(vendorList) do alsoIds[#alsoIds + 1] = m[1] end
			local tv = #vendorList > 0 and VendorFor(vendorList[1][1], alsoIds)
			if tv and tv.zone == here then return GoTo(tv, "Trade goods", "Buy " .. ItemName(vendorList[1][1]) .. " for later", vendorList[1][1]) end
		end
		local fa = FlightAction(a)
		if fa then return fa end
	end
	return a
end

--------------------------------------------------------------------------------
-- The key
--------------------------------------------------------------------------------

-- F at the AH: the crafting addon's way, step for step (the user 2026-12-01: "..."; its AuctionUI.lua, ES:OpenAuctionBuy). Blizzard's commodity buy page opens on the item, the count goes in
-- when its results arrive, and the player's Buy Now (Blizzard's button and confirm) buys.
--   * a second F on the same item within REPEAT_GAP does nothing (a new search over one in flight left "Searching...")
--   * already on the item's page with no results (a lost search): Back first, else Blizzard does not ask again
--   * the count is set on every COMMODITY_SEARCH_RESULTS_UPDATED for the item (after Blizzard's handler, which resets
--     it), and held HOLD_TICKS x HOLD_GAP s after the first; SetBuyCount leaves a count already there alone
--   * only the cheap part (within CHEAP_BAND of the cheapest) when the rest costs more; said in chat
--   * no results after RESULTS_WAIT s: Back and select again, RESULTS_RETRIES times
local CHEAP_BAND = 1.2
local RESULTS_WAIT, RESULTS_RETRIES = 2, 4
local REPEAT_GAP = 1
local BACK_GAP = 0.2
local HOLD_GAP, HOLD_TICKS = 0.1, 20

local function CommodityTiers(itemID)
	local A = C_AuctionHouse
	if not (A and A.GetNumCommoditySearchResults and A.GetCommoditySearchResultInfo) then return nil end
	local okN, n = pcall(A.GetNumCommoditySearchResults, itemID)
	n = okN and Plain(n, "number") or nil
	if not n or n == 0 then return nil end
	local t = { units = 0, rows = {} }
	for i = 1, n do
		local ok, r = pcall(A.GetCommoditySearchResultInfo, itemID, i)
		local price = ok and r and Plain(r.unitPrice, "number")
		local q = ok and r and ((Plain(r.quantity, "number") or 0) - (Plain(r.numOwnerItems, "number") or 0)) or 0
		if price and q > 0 then
			t.min = t.min or price
			t.units = t.units + q
			t.rows[#t.rows + 1] = { price, q }
		end
	end
	return t.min and t or nil
end

-- What the plan counted for qty of an item: the scan's ladder filled cheapest first. Returns the dearest unit the
-- plan needed and its average unit (the scan's market price without a ladder); nil without a scan price.
function RUN.PlanUnit(itemID, qty)
	qty = math.max(1, qty or 1)
	local ladder = ns.AuctionScan and ns.AuctionScan.Ladder and ns.AuctionScan.Ladder(itemID)
	if ladder then
		local got, cost, top = 0, 0, nil
		for i = 1, #ladder - 1, 2 do
			local take = math.min(ladder[i + 1], qty - got)
			got, cost, top = got + take, cost + ladder[i] * take, ladder[i]
			if got >= qty then break end
		end
		if top and got > 0 then return top, cost / got end
	end
	local price = S.AuctionPrice(itemID)
	if price then return price, price end
	return nil
end

-- A unit price F may buy at: within PRICE_SLACK of the dearest unit the plan counted. No scan price: never.
function RUN.PriceOk(unit, top)
	return top ~= nil and unit ~= nil and unit <= top * PRICE_SLACK
end

-- The count F sets on Blizzard's buy page (rows: the listings now, { unit, count } cheapest first; top: RUN.PlanUnit).
-- Only units within CHEAP_BAND of the cheapest listed now (the crafting addon's way) and within PRICE_SLACK of the
-- scan's price (the user 2026-12-05: bait listed for the scan and pulled before the buy). 0 = nothing at a price the
-- plan allows. Second value: the cap; third: the first price over it.
function RUN.BuyCount(qty, rows, top)
	if not (rows and rows[1]) then return qty, nil, nil end
	if not top then return 0, nil, rows[1][1] end
	local cap = math.min(math.floor(rows[1][1] * CHEAP_BAND), math.floor(top * PRICE_SLACK))
	local ok, over = 0, nil
	for _, r in ipairs(rows) do
		if r[1] <= cap then ok = ok + r[2]
		elseif not over then over = r[1] end
	end
	-- all of it within the cap: the asked count (Blizzard's page holds it to what is listed)
	if not over then return qty, cap, nil end
	return math.min(qty, ok), cap, over
end

-- Dearer now than the scan said: not offered again until a new scan, which the route then asks for (run.scanFirst,
-- ScanAction) and works the route out again on (RUN.ScanDone).
function RUN.TooDear(item, live, plan)
	RUN.dear = RUN.dear or {}
	if RUN.dear[item] then return end
	RUN.dear[item] = { live = live or 0, plan = plan or 0 }
	local o = RUN.opened
	if o and o.item == item then o.dear = true end
	if plan then
		Chat(("%s costs %s each now, the scan said %s: not bought."):format(ItemName(item), P.CoinShort(live or 0), P.CoinShort(plan)))
	else
		Chat(("%s has no scan price: not bought."):format(ItemName(item)))
	end
	local run = Run()
	if run and not run.scanFirst then run.scanFirst = PL.LastScan() or 0 end
end

local function SetBuyCount(qty)
	local buy = AuctionHouseFrame and AuctionHouseFrame.CommoditiesBuyFrame
	local display = buy and (buy.BuyDisplay or (buy.GetBuyDisplay and buy:GetBuyDisplay()))
	if not (display and buy:IsShown()) then return false end
	if display.GetQuantitySelected then
		local ok, cur = pcall(display.GetQuantitySelected, display)
		if ok and cur == qty then return true end
	end
	if display.SetQuantitySelected then return pcall(display.SetQuantitySelected, display, qty) end
	local input = display.QuantityInput
	if input and input.SetQuantity then return pcall(input.SetQuantity, input, qty) end
	return false
end

local function Select(f, itemID)
	return pcall(f.SelectBrowseResult, f, { itemKey = C_AuctionHouse.MakeItemKey(itemID), minPrice = 0, totalQuantity = 0, containsOwnerItem = false })
end

local function Back(f)
	if f.SetDisplayMode and AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy then
		return pcall(f.SetDisplayMode, f, AuctionHouseFrameDisplayMode.Buy)
	end
	local back = f.CommoditiesBuyFrame and f.CommoditiesBuyFrame.BackButton
	if back and back.Click then return pcall(back.Click, back) end
	return false
end

-- A buy through Blizzard's page: its confirm names the item and count; counted as coming by mail. Hooked on the first
-- F at the AH (off = free: nothing at login).
local hooked
local function HookConfirm()
	if hooked or not (C_AuctionHouse and C_AuctionHouse.ConfirmCommoditiesPurchase) then return end
	hooked = true
	hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(item, count)
		local o = RUN.opened
		item, count = Plain(item, "number"), Plain(count, "number")
		if not (o and item == o.item and count and count > 0) or RUN.buying then return end
		RUN.opened = nil -- bought: the page (back at 1) is not offered again; the next F opens the next item
		RUN.buying = { item = item, count = count, at = GetTime() }
		RUN.recent = { item = item, count = count, at = GetTime() }
		events:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
		events:RegisterEvent("COMMODITY_PURCHASE_FAILED")
	end)
end

-- Blizzard's buy dialog changing (shown, price in, hidden): the F line follows it.
local dialogHooked
local function HookDialog()
	local dlg = AuctionHouseFrame and AuctionHouseFrame.BuyDialog
	if dialogHooked or not dlg then return end
	dialogHooked = true
	local function Later() C_Timer.After(0, Guard(function() RUN.Update() end)) end
	if dlg.SetState then hooksecurefunc(dlg, "SetState", Later) end
	dlg:HookScript("OnHide", Later)
end

local function OpenBuy(a)
	HookConfirm()
	HookDialog()
	local f = AuctionHouseFrame
	if not (C_AuctionHouse and C_AuctionHouse.MakeItemKey and f and f.SelectBrowseResult and f.CommoditiesBuyFrame) then return false end
	local itemID, qty = a.item, a.count
	local now = GetTime()
	local b0 = RUN.opened
	if b0 and b0.item == itemID and b0.count == qty and now - (b0.at or -99) < REPEAT_GAP then return true end
	if f.CommoditiesBuyFrame:IsShown() and not CommodityTiers(itemID) then Back(f) end
	if not Select(f, itemID) or not f.CommoditiesBuyFrame:IsShown() then return false end
	local buying = { item = itemID, count = qty, at = now }
	RUN.opened = buying
	RUN.ahTried = RUN.ahTried or {}
	RUN.ahTried[itemID] = true
	local warned
	local function Hold(n, ticks)
		if ticks <= 0 or RUN.opened ~= buying or not f.CommoditiesBuyFrame:IsShown() then return end
		SetBuyCount(n)
		C_Timer.After(HOLD_GAP, Guard(function() Hold(n, ticks - 1) end))
	end
	local function Apply()
		if RUN.opened ~= buying or buying.dear then return end
		local t = CommodityTiers(itemID)
		if not t then return end
		buying.got = true
		local top = RUN.PlanUnit(itemID, qty)
		local n, cap, over = RUN.BuyCount(qty, t.rows, top)
		if n <= 0 then
			-- nothing at a price the scan allows: no count set, F leaves the page alone
			RUN.TooDear(itemID, t.min, top)
			C_Timer.After(0, Guard(function() RUN.Update() end))
			return
		end
		SetBuyCount(n)
		if not buying.holding then
			buying.holding = true
			C_Timer.After(HOLD_GAP, Guard(function() Hold(n, HOLD_TICKS) end))
		end
		if n < qty and over and not warned then
			warned = true
			Chat(("%s: only %d at %s or less; set %d of %d (the rest from %s). Buy and press %s again."):format(
				ItemName(itemID), n, P.CoinShort(cap), n, qty, P.CoinShort(over), KEY))
		end
	end
	buying.apply = Apply
	Apply()
	local function Watch(tries)
		C_Timer.After(RESULTS_WAIT, Guard(function()
			if RUN.opened ~= buying or buying.got or not f.CommoditiesBuyFrame:IsShown() then return end
			Apply()
			if buying.got or tries >= RESULTS_RETRIES then return end
			Back(f)
			C_Timer.After(BACK_GAP, Guard(function()
				if RUN.opened == buying and not buying.got then Select(f, itemID) end
			end))
			Watch(tries + 1)
		end))
	end
	Watch(0)
	return true
end

local function BindKey()
	if InCombat() or not widget or not keyBtn then return end
	ClearOverrideBindings(widget)
	if not widget:IsShown() then return end
	if interactArmed then SetOverrideBinding(widget, true, KEY, "INTERACTTARGET")
	else SetOverrideBindingClick(widget, true, KEY, "SpookieUIPlannerKey", "LeftButton") end
end

local function SetSecure()
	if InCombat() or not keyBtn then return end
	if action.kind == "target" and action.npc then
		keyBtn:SetAttribute("type", "macro")
		keyBtn:SetAttribute("macrotext", "/target " .. action.npc.name)
	elseif action.kind == "use" and action.item then
		keyBtn:SetAttribute("type", "macro")
		keyBtn:SetAttribute("macrotext", "/use item:" .. action.item)
	elseif action.kind == "open" and action.spell then
		keyBtn:SetAttribute("type", "macro")
		keyBtn:SetAttribute("macrotext", "/cast " .. action.spell)
	elseif (action.kind == "ahclick" or action.kind == "click") and action.btn and not RUN.dryRun then
		-- the press clicks Blizzard's button itself (SecureTemplates.lua SECURE_ACTIONS.click), once per press
		keyBtn:SetAttribute("type", "click")
		keyBtn:SetAttribute("clickbutton", action.btn)
		keyBtn:SetAttribute("macrotext", nil)
	else
		keyBtn:SetAttribute("type", nil)
		keyBtn:SetAttribute("macrotext", nil)
	end
	if action.kind ~= "ahclick" and action.kind ~= "click" then keyBtn:SetAttribute("clickbutton", nil) end
end

-- The press itself (a click or F): the hardware event the game asks for.
-- RUN.dryRun (SpookieProbe's /probe plantest only): every press that would spend money or craft is written to
-- RUN.dryLog instead; nothing is bought, trained or crafted.
-- What one merchant press asks BuyMerchantItem for: the count is ITEMS, also for an item sold in bundles of 5 (live
-- 2026-12-02, Gadgetzan's innkeeper, Refreshing Spring Water x5: BuyMerchantItem(i, 4) gave 4 waters; 0.99.301-336
-- divided by the bundle and bought 17 as 4 + 3 + 2 + 2 over four presses - "why does it buy 4 x 3 x 2 x 2?"), at most
-- one stack. The dry run logs this same number (/probe plantest checks it), not the action's count.
-- One press buys the whole count, a stack per BuyMerchantItem call (plantest 2026-12-02 at Borya: "Buy 85 Coarse
-- Thread" bought 20 a press - five presses). Returns the calls: { n, n, ... }.
function RUN.MerchantBuys(a)
	local max = GetMerchantItemMaxStack and a.index and Plain(GetMerchantItemMaxStack(a.index), "number") or 1
	max = math.max(1, max or 1)
	local left, calls = math.max(1, a.count or 1), {}
	while left > 0 and #calls < 20 do
		local n = math.min(left, max)
		calls[#calls + 1] = n
		left = left - n
	end
	return calls
end
function RUN.MerchantCount(a)
	local total = 0
	for _, n in ipairs(RUN.MerchantBuys(a)) do total = total + n end
	return total
end
local SPENDS = { train = true, merchant = true, ahbuy = true, ahconfirm = true, ahbid = true, craft = true }

-- The bank slots to take out for { { item, short }, ... }: whole stacks, smallest first, until each item's shortage is
-- covered: { { bag, slot }, ... }. The character's bank tabs (Enum.BagIndex.CharacterBankTab_1..: QoL/Bank.lua).
function RUN.BankMoves(wants)
	local moves = {}
	local C = C_Container
	if not (C and C.GetContainerNumSlots and C.GetContainerItemInfo) then return moves end
	local first = (Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1) or 6
	for _, want in ipairs(wants or {}) do
		local stacks = {}
		for bag = first, first + 8 do
			for slot = 1, Plain(C.GetContainerNumSlots(bag), "number") or 0 do
				local info = C.GetContainerItemInfo(bag, slot)
				if type(info) == "table" and Plain(info.itemID, "number") == want[1] and not Plain(info.isLocked, "boolean") then
					stacks[#stacks + 1] = { bag, slot, Plain(info.stackCount, "number") or 1 }
				end
			end
		end
		table.sort(stacks, function(x, y) return x[3] < y[3] end)
		local short = want[2]
		-- the biggest stacks first would overshoot least in stacks moved; smallest first leaves whole stacks in the bank
		for _, s in ipairs(stacks) do
			if short <= 0 then break end
			moves[#moves + 1] = { s[1], s[2] }
			short = short - s[3]
		end
	end
	return moves
end
local Press0
local function Press()
	if InCombat() then return end
	local a = action
	if SPENDS[a.kind] and not RUN.dryRun then
		Press0(a)
		action = { kind = "wait", text = a.text or "" } -- until the window and bags answer (Soon below)
		C_Timer.After(0.4, Guard(function() RUN.Update() end))
		return
	end
	Press0(a)
end
function Press0(a)
	if a.kind == "next" then RUN.reached = nil RUN.Update(true) return end
	if a.kind == "mail" then
		if not mailTake and a.want then
			local want = {}
			for id, n in pairs(a.want) do want[id] = n end
			mailTake = { want = want }
			TakeNext()
		end
		return
	end
	if RUN.dryRun and SPENDS[a.kind] then
		RUN.dryLog = RUN.dryLog or {}
		RUN.dryLog[#RUN.dryLog + 1] = { kind = a.kind, text = a.text, item = a.item, count = a.count, spell = a.spell,
			buys = a.kind == "merchant" and RUN.MerchantCount(a) or nil }
		return
	end
	if a.kind == "train" and BuyTrainerService then
		-- the list shifts when a service is learned: only the service the action named (review 2026-12-01)
		if a.name and S.ServiceInfo(a.index) ~= a.name then RUN.Update() return end
		pcall(BuyTrainerService, a.index)
	elseif a.kind == "merchant" and BuyMerchantItem then
		if a.item then RUN.recentBuy = { item = a.item, at = GetTime() } end
		for _, n in ipairs(RUN.MerchantBuys(a)) do pcall(BuyMerchantItem, a.index, n) end
	elseif a.kind == "ahbuy" and C_AuctionHouse then
		if not OpenBuy(a) then Chat(("search %s on the Auction House and buy %d."):format(ItemName(a.item), a.count)) end
	elseif a.kind == "ahsearch" and C_AuctionHouse and C_AuctionHouse.SendSearchQuery then
		RUN.search = { item = a.item, pending = true }
		local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
		local ok = pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(a.item), sorts, true)
		if not ok then RUN.search = nil end
		-- no answer in 5 s: the next press searches again
		local s = RUN.search
		C_Timer.After(5, Guard(function() if RUN.search == s and s and s.pending then RUN.search = nil RUN.Update() end end))
	elseif a.kind == "ahbid" and C_AuctionHouse and C_AuctionHouse.PlaceBid then
		RUN.bidding = { auction = a.auction, item = a.item, price = a.price }
		events:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
		local ok = pcall(C_AuctionHouse.PlaceBid, a.auction, a.price)
		-- that auction is gone either way: the next press searches again for the next one
		RUN.search = nil
		if not ok then
			RUN.bidding = nil
			events:UnregisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
			Chat("the bid did not go through.")
		end
	elseif a.kind == "bank" and C_Container and C_Container.UseContainerItem then
		-- (the game's own right-click on a bank slot: Blizzard_UIPanels_Game BankFrameTemplates.lua)
		for _, move in ipairs(RUN.BankMoves(a.wants)) do pcall(C_Container.UseContainerItem, move[1], move[2]) end
		C_Timer.After(0.5, Guard(function() RUN.Update() end))
	elseif a.kind == "craft" and C_TradeSkillUI and C_TradeSkillUI.CraftRecipe then
		local ok, err = pcall(C_TradeSkillUI.CraftRecipe, a.spell, a.count)
		if not ok then Chat("could not craft: " .. tostring(err)) end
	elseif a.kind == "wait" and a.missing then
		RUN.SayMissing(a.missing)
	elseif a.kind == "scan" and ns.AuctionScan and ns.AuctionScan.Start then
		local ok, why = ns.AuctionScan.Start()
		if not ok and why then Chat(why .. ".") end
		C_Timer.After(0.2, Guard(function() RUN.Update() end))
	end
end

-- The unit price the plan counted for an item (the cheapest units of the last scan's ladder, or the flat price).
function RUN.PlannedUnit(item, count)
	local cost = R.Buy(item, count, 0, { ahLadder = ns.AuctionScan and ns.AuctionScan.Ladder, ahPrice = function(id) return (S.AuctionPrice(id)) end })
	return cost and count > 0 and cost / count or nil
end

function RUN.SayMissing(missing)
	local parts = {}
	for _, m in ipairs(missing) do parts[#parts + 1] = ("%d %s"):format(m[2], ItemName(m[1])) end
	Chat("still to buy: " .. table.concat(parts, ", ") .. ". Open the Auction House or a vendor that sells it.")
end

--------------------------------------------------------------------------------
-- The widget
--------------------------------------------------------------------------------

local function SavePoint(self)
	local point, _, relPoint, x, y = self:GetPoint(1)
	local db = P.DB()
	if db and point then db.plannerWidget = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) } end
end

local function PlaceAtSaved(f)
	f:ClearAllPoints()
	local db = P.DB()
	local p = db and type(db.plannerWidget) == "table" and db.plannerWidget
	if p then f:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 60) end
end

local function NextRow(parent, y)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(W - 20, 20)
	row:SetPoint("TOPLEFT", 10, -y)
	row.range = Font(row, "GameFontDisableSmall", 10, C("DISABLED"), "CENTER")
	row.range:SetPoint("CENTER", row, "LEFT", 30, 0)
	row.range:SetWidth(60)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(16, 16)
	row.icon:SetPoint("LEFT", 74, 0)
	row.name = Font(row, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
	row.name:SetPoint("LEFT", 98, 0)
	row.name:SetPoint("RIGHT", 0, 0)
	return row
end

-- Animations (the user 2026-12-01: "..."): Blizzard's own
-- AnimationGroups, never in combat. 0.99.420: every one at the tempo the user chose in the mockup (2026-12-06,
-- "..."): T times the design's seconds.
RUN.TEMPO = 4
-- The user's sounds (2026-12-06, from five Blizzard sounds tried in game): a step's target reached - Artifact gold
-- trait; the route done - World quest complete. Option "Sounds" (Planner.lua) turns both off.
RUN.SOUND_REACHED, RUN.SOUND_DONE = 54125, 73277
-- Pulse: a loop between two alphas. Pop: grow past full size and settle, then fade.
local T = RUN.TEMPO
local function Pulse(tex, low, high, seconds)
	local g = tex:CreateAnimationGroup()
	g:SetLooping("BOUNCE")
	local a = g:CreateAnimation("Alpha")
	a:SetFromAlpha(low)
	a:SetToAlpha(high)
	a:SetDuration((seconds) * T)
	a:SetSmoothing("IN_OUT")
	return g
end
local function Pop(region, hold)
	local g = region:CreateAnimationGroup()
	local grow = g:CreateAnimation("Scale")
	grow:SetScaleFrom(0.4, 0.4)
	grow:SetScaleTo(1.15, 1.15)
	grow:SetDuration((0.18) * T)
	grow:SetSmoothing("OUT")
	grow:SetOrder(1)
	local settle = g:CreateAnimation("Scale")
	settle:SetScaleFrom(1.15, 1.15)
	settle:SetScaleTo(1, 1)
	settle:SetDuration((0.1) * T)
	settle:SetOrder(2)
	local fade = g:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0)
	fade:SetStartDelay((hold or 0.6) * T)
	fade:SetDuration((0.3) * T)
	fade:SetOrder(3)
	g:SetScript("OnPlay", function() region:Show() region:SetAlpha(1) end)
	g:SetScript("OnFinished", function() region:Hide() end)
	return g
end
-- Rise: up and out ("+1" over the skill bar)
local function Rise(region)
	local g = region:CreateAnimationGroup()
	local up = g:CreateAnimation("Translation")
	up:SetOffset(0, 16)
	up:SetDuration((0.9) * T)
	up:SetSmoothing("OUT")
	local fade = g:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0)
	fade:SetStartDelay((0.4) * T)
	fade:SetDuration((0.5) * T)
	g:SetScript("OnPlay", function() region:Show() end)
	g:SetScript("OnFinished", function() region:Hide() end)
	return g
end
-- Flash: in and out once (a whole-widget glow when the route is done)
local function Flash(region, peak, seconds)
	local g = region:CreateAnimationGroup()
	local a = g:CreateAnimation("Alpha")
	a:SetFromAlpha(0)
	a:SetToAlpha(peak)
	a:SetDuration((seconds * 0.35) * T)
	a:SetOrder(1)
	local b = g:CreateAnimation("Alpha")
	b:SetFromAlpha(peak)
	b:SetToAlpha(0)
	b:SetDuration((seconds * 0.65) * T)
	b:SetOrder(2)
	g:SetScript("OnPlay", function() region:Show() end)
	g:SetScript("OnFinished", function() region:Hide() end)
	return g
end

local function Build()
	if widget then return widget end
	PL = ns.Planner
	local f = CreateFrame("Frame", "SpookieUIPlannerWidget", UIParent)
	widget = f
	f:SetSize(W, H)
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) if not InCombat() then self:StartMoving() end end)
	f:SetScript("OnDragStop", Guard(function(self) self:StopMovingOrSizing() SavePoint(self) end))
	f:SetScript("OnMouseUp", Guard(function(_, button) if button == "RightButton" and not InCombat() then PL.OpenRunning() end end))
	f:SetScript("OnShow", Guard(function() BindKey() end))
	f:SetScript("OnHide", Guard(function(self) if not InCombat() then ClearOverrideBindings(self) end end))
	f:Hide()

	-- One Blizzard tooltip backdrop (TooltipBackdropTemplate, as the options panel and the confirm): the profession page
	-- box alone looked bare off its page (the user 2026-12-01: "...").
	-- Everything stays PAD inside the edge. Rows: where (8-36), rule 42, current step (48-96), rule 102, next two
	-- (106, 126), rule 150, skill bar and pager (156-172).
	local PAD = 10
	-- 0.99.424 (the user 2026-12-06: "...", docs/mockups/planner-widget-box.html): the Professions
	-- window's own parts - its background (Profession-Background-Overview, the part the mockup crops) under its form's
	-- frame (common-insideframe, 9-slice, corners 53), the step on the profession's overview card (no rules above and
	-- below it), the scroll line over the bar.
	-- Atlas names: Blizzard's own base names (L.AtlasName tries them, then "-c60"). 0.99.424 asked for "...-c60" names
	-- and the live client found none (report 20261206-185709: the bg had no texture, the card stayed hidden).
	f.bg = f:CreateTexture(nil, "BACKGROUND", nil, 0)
	f.bg:SetPoint("TOPLEFT", 3, -3)
	f.bg:SetPoint("BOTTOMRIGHT", -3, 3)
	do
		local name = L.AtlasName("Profession-Background-Overview")
		local info = name and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
		if type(info) == "table" and info.file then
			local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
			f.bg:SetTexture(info.file)
			-- (the mockup's crop: the art at 0.6, offset 40, 60 - 294 x 176 of its 399 x 342)
			f.bg:SetTexCoord(l + (r - l) * 0.1003, l + (r - l) * 0.837, t + (b - t) * 0.175, t + (b - t) * 0.690)
		else
			f.bg:SetColorTexture(0.07, 0.06, 0.05, 0.95)
		end
	end
	f.back = CreateFrame("Frame", nil, f)
	f.back:SetAllPoints()
	f.back:SetFrameLevel(f:GetFrameLevel())
	ns.RecipesDetail.Nine(f.back, "common-insideframe", 53, 53, "BORDER")
	-- the step's card (the profession's overview card at its own shape, 280 x 60; Update sets the profession's)
	f.card = f:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.card:SetPoint("TOPLEFT", PAD, -42)
	f.card:SetSize(280, 60)
	-- the profession's icon in a round ring on the top-left corner (as a portrait on Blizzard's panels; 0.99.424: on
	-- the frame's corner, 6 lower - the user: "...")
	f.ring = ns.Widgets.RingIcon(f, 44, f:GetFrameLevel() + 6)
	f.ring:SetPoint("CENTER", f, "TOPLEFT", 8, -2)
	-- the rules on a frame of their own above the backdrop (equal frame levels draw in no set order)
	f.lines = CreateFrame("Frame", nil, f)
	f.lines:SetAllPoints()
	f.lines:SetFrameLevel(f:GetFrameLevel() + 2)
	local function Rule(y)
		local t = f.lines:CreateTexture(nil, "ARTWORK")
		t:SetColorTexture(0.6, 0.48, 0.25, 0.45)
		t:SetHeight(1)
		t:SetPoint("TOPLEFT", PAD, -y)
		t:SetPoint("TOPRIGHT", -PAD, -y)
		return t
	end
	local nav = CreateFrame("Frame", nil, f)
	nav:SetPoint("TOPLEFT", 0, 0)
	nav:SetPoint("TOPRIGHT", 0, 0)
	nav:SetHeight(42)
	f.nav = nav
	nav.arrow = nav:CreateTexture(nil, "ARTWORK")
	nav.arrow:SetSize(20, 20)
	nav.arrow:SetPoint("LEFT", nav, "TOPLEFT", PAD, -22)
	L.SetAtlasOr(nav.arrow, "Navigation-Tracked-Arrow", 1, 0.82, 0, 1)
	nav.close = CreateFrame("Button", nil, nav, "UIPanelCloseButton")
	-- (Blizzard's UIPanelCloseButtonDefaultAnchors: 24 at TOPRIGHT 1, 0 - over the frame's corner; the user 2026-12-06:
	-- inset it was "...")
	nav.close:SetSize(24, 24)
	nav.close:SetPoint("TOPRIGHT", 1, 0)
	PL.Tip(nav.close, function(tt) tt:SetText("Leave route") end)
	nav.close:SetScript("OnClick", Guard(function() if not InCombat() then PL.Leave() end end))
	nav.gear = CreateFrame("Button", nil, nav)
	nav.gear:SetSize(18, 18)
	nav.gear:SetPoint("RIGHT", nav.close, "LEFT", -4, 0)
	nav.gear.tex = nav.gear:CreateTexture(nil, "ARTWORK")
	nav.gear.tex:SetAllPoints()
	nav.gear.tex:SetTexture("Interface\\Buttons\\UI-OptionsButton")
	nav.gear.hl = nav.gear:CreateTexture(nil, "HIGHLIGHT")
	nav.gear.hl:SetAllPoints()
	nav.gear.hl:SetTexture("Interface\\Buttons\\UI-Common-MouseHilight")
	nav.gear.hl:SetBlendMode("ADD")
	nav.gear:SetScript("OnClick", Guard(function(self) PL.ToggleOptions(self) end))
	PL.Tip(nav.gear, function(tt) tt:SetText("Route options") end)
	nav.where = Font(nav, "GameFontNormal", 12, C("NORMAL"))
	nav.kind = nav:CreateTexture(nil, "ARTWORK")
	nav.kind:SetSize(20, 20)
	nav.kind:SetPoint("LEFT", nav, "TOPLEFT", PAD + 24, -22)
	nav.kind:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	-- its rim: Forever's action button frame (the user 2026-12-06, "B"); the opening (6, 8, 75 x 73 of 92 x 90) on the 20 icon
	nav.kindFrame = nav:CreateTexture(nil, "OVERLAY")
	-- (no such art in a client: no rim - a filled stand-in covered the icon in the UI simulator)
	local kindArt = L.AtlasName("ui-hud-actionbar-iconframe")
	if kindArt then nav.kindFrame:SetAtlas(kindArt) else nav.kindFrame:SetAlpha(0) end
	nav.kindFrame:SetSize(20 * 92 / 75, 20 * 90 / 73)
	nav.kindFrame:SetPoint("TOPLEFT", nav.kind, "TOPLEFT", -6 * 20 / 75, 8 * 20 / 73)
	nav.kindBump = (function()
		local g = nav.kind:CreateAnimationGroup()
		local up = g:CreateAnimation("Scale")
		up:SetScaleFrom(1, 1) up:SetScaleTo(1.45, 1.45) up:SetDuration((0.14) * T) up:SetOrder(1) up:SetSmoothing("OUT")
		local down = g:CreateAnimation("Scale")
		down:SetScaleFrom(1.45, 1.45) down:SetScaleTo(1, 1) down:SetDuration((0.2) * T) down:SetOrder(2) down:SetSmoothing("IN_OUT")
		return g
	end)()
	nav.where:SetPoint("LEFT", nav, "TOPLEFT", PAD + 50, -15)
	nav.where:SetPoint("RIGHT", nav.gear, "LEFT", -6, 0)
	nav.npc = Font(nav, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
	nav.npc:SetPoint("LEFT", nav, "TOPLEFT", PAD + 50, -30)
	nav.npc:SetPoint("RIGHT", nav.gear, "LEFT", -6, 0)
	nav.go = CreateFrame("Button", nil, nav)
	nav.go:SetPoint("TOPLEFT", PAD, -6)
	nav.go:SetPoint("BOTTOMRIGHT", nav.gear, "BOTTOMLEFT", -4, -8)
	nav.go:SetScript("OnClick", Guard(function()
		if action.npc then S.Guide(action.npc, action.role or "Professions") end
	end))
	PL.Tip(nav.go, function(tt)
		if action.npc then
			tt:SetText(action.npc.name)
			if action.npc.zone then tt:AddLine(action.npc.zone, 1, 1, 1) end
			if action.npc.yards then tt:AddLine(math.floor(action.npc.yards + 0.5) .. " yards", 1, 1, 1) end
			tt:AddLine("Click: guide me there", C("GREEN")[1], C("GREEN")[2], C("GREEN")[3])
		else tt:Hide() end
	end)
	f.rule42 = Rule(42)
	f.rule42:Hide() -- (the card's edge is the line)

	-- the current step
	local box = CreateFrame("Frame", nil, f)
	box:SetPoint("TOPLEFT", 0, -44)
	box:SetPoint("TOPRIGHT", 0, -44)
	box:SetHeight(106)
	f.box = box
	box.range = Font(box, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "CENTER")
	box.range:SetPoint("CENTER", box, "TOPLEFT", PAD + 26, -28) -- (4 left: the widest rank frame clears "180-220")
	box.range:SetWidth(60)
	-- the big icon: the same press as F (a plain button: a click is the hardware event)
	box.btn = CreateFrame("Button", nil, box)
	box.btn:SetSize(36, 36)
	box.btn:SetPoint("TOPLEFT", PAD + 64, -10)
	box.btn.icon = box.btn:CreateTexture(nil, "ARTWORK")
	box.btn.icon:SetAllPoints()
	-- the frame grows with the rank the step is in (the user 2026-12-06): wood, stone, silver, gold (RUN.RankFrame)
	box.btn.rank = box.btn:CreateTexture(nil, "OVERLAY", nil, 1)
	-- a quest line: Blizzard's gossip mark (! or ?) at its own small size on a dark square - stretched to the whole
	-- 36 px it blurred (the user 2026-12-02: "...")
	box.btn.mark = box.btn:CreateTexture(nil, "ARTWORK", nil, 1)
	box.btn.mark:SetSize(20, 20)
	box.btn.mark:SetPoint("CENTER")
	box.btn.mark:Hide()
	-- F can act: the icon breathes (gold, additive)
	box.btn.glow = box.btn:CreateTexture(nil, "OVERLAY")
	box.btn.glow:SetPoint("TOPLEFT", -6, 6)
	box.btn.glow:SetPoint("BOTTOMRIGHT", 6, -6)
	box.btn.glow:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	box.btn.glow:SetBlendMode("ADD")
	box.btn.glow:SetVertexColor(1, 0.82, 0.2)
	box.btn.glow:SetAlpha(0)
	box.btn.pulse = Pulse(box.btn.glow, 0.15, 0.75, 0.9)
	-- a step done: a check pops over it
	box.btn.check = box.btn:CreateTexture(nil, "OVERLAY", nil, 2)
	box.btn.check:SetSize(30, 30)
	box.btn.check:SetPoint("CENTER")
	box.btn.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
	box.btn.check:Hide()
	box.btn.checkPop = Pop(box.btn.check, 0.5)
	box.btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	box.btn:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
	box.btn:SetScript("OnClick", Guard(function()
		if action.kind == "target" or action.kind == "open" or action.kind == "talk" or action.kind == "use" then
			-- these need the secure key (targeting, casting, interacting are protected): say so
			Chat(("press %s: %s"):format(KEY, action.text or ""))
			return
		end
		Press()
	end))
	local textX = PAD + 64 + 36 + 8 + 10 -- (10 more: clear of the widest rank frame)
	box.textX, box.btnX, box.pad = textX, PAD + 64, PAD
	box.name = Font(box, "GameFontNormal", 13, C("NORMAL"))
	box.name:SetPoint("LEFT", box, "TOPLEFT", textX, -19)
	box.name:SetPoint("RIGHT", box, "TOPRIGHT", -PAD, -19)
	box.cap = box:CreateTexture(nil, "ARTWORK")
	box.cap:SetSize(18, 16)
	box.cap:SetPoint("LEFT", box, "TOPLEFT", textX, -37)
	box.cap:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	box.cap:SetTexCoord(0.2, 0.8, 0.2, 0.8)
	box.key = Font(box, "NumberFontNormalSmallGray", 10, C("HIGHLIGHT"), "CENTER")
	box.key:SetPoint("CENTER", box.cap)
	box.key:SetText(KEY)
	-- what F does: up to two lines ("Search AH: Pattern: Heavy Scorpid Vest" is longer than one)
	box.what = Font(box, "GameFontHighlightSmall", 11, C("GREEN"))
	box.what:SetPoint("TOPLEFT", box.cap, "TOPRIGHT", 4, 1)
	box.what:SetPoint("RIGHT", box, "RIGHT", -PAD, 0)
	box.what:SetJustifyV("TOP")
	box.what:SetWordWrap(true)
	if box.what.SetMaxLines then box.what:SetMaxLines(2) end
	-- what is coming up (RUN.peek): where and how far, grey, in the F line's place (no F: F does the step you are on)
	box.ahead = Font(box, "GameFontHighlightSmall", 11, C("DISABLED"))
	box.ahead:SetPoint("TOPLEFT", box, "TOPLEFT", textX, -29)
	box.ahead:SetPoint("RIGHT", box, "RIGHT", -PAD, 0)
	box.ahead:SetJustifyV("TOP")
	box.ahead:SetWordWrap(true)
	if box.ahead.SetMaxLines then box.ahead:SetMaxLines(2) end
	box.ahead:Hide()
	-- what a bought recipe makes, when Blizzard's names differ (the user 2026-12-06: "..."
	-- makes "Elixir of Greater Defense" on Forever): grey, under the F line, which keeps one line then
	box.makes = Font(box, "GameFontHighlightSmall", 10, C("DISABLED"))
	box.makes:SetPoint("LEFT", box, "TOPLEFT", textX, -52)
	box.makes:SetPoint("RIGHT", box, "TOPRIGHT", -PAD, -52)
	box.makes:SetWordWrap(false)
	-- the "Coming up" tab on the step's top edge, at its right (docs/mockups/planner-widget-box.html)
	box.tag = CreateFrame("Frame", nil, box)
	box.tag:SetSize(72, 12)
	box.tag:SetPoint("CENTER", box, "TOPRIGHT", -(PAD + 6 + 36), 2)
	box.tag.edge = box.tag:CreateTexture(nil, "BACKGROUND")
	box.tag.edge:SetAllPoints()
	box.tag.edge:SetColorTexture(0.59, 0.51, 0.39, 0.55)
	box.tag.bg = box.tag:CreateTexture(nil, "BORDER")
	box.tag.bg:SetPoint("TOPLEFT", 1, -1)
	box.tag.bg:SetPoint("BOTTOMRIGHT", -1, 1)
	box.tag.bg:SetColorTexture(0.04, 0.03, 0.02, 0.92)
	box.tag.text = Font(box.tag, "GameFontHighlightSmall", 9, { 0.79, 0.76, 0.71 }, "CENTER")
	box.tag.text:SetPoint("CENTER", 0, 0)
	box.tag.text:SetText("Coming up")
	box.tag:Hide()
	f.rule102 = Rule(102)
	f.rule102:Hide()
	box.next1 = NextRow(box, 62)
	box.next2 = NextRow(box, 82)
	f.rule150 = Rule(150)
	if L.AtlasName("ui-character-info-scrollline") then
		f.rule150:SetAtlas(L.AtlasName("ui-character-info-scrollline"))
		f.rule150:SetVertexColor(1, 1, 1, 1)
		f.rule150:SetHeight(7)
		f.rule150:ClearAllPoints()
		f.rule150:SetPoint("LEFT", f, "TOPLEFT", PAD, -150)
		f.rule150:SetPoint("RIGHT", f, "TOPRIGHT", -PAD, -150)
	end

	-- skill bar + pager
	-- 0.99.413 (report 20261206-042356: "..."): Blizzard's skill bar
	-- art drew its rim about 10 high inside a 16-high texture, so the fill and the numbers hung below it. The bar is drawn
	-- by itself now: a dark well, a 1-pixel rim, the fill one pixel inside it at the full height, the numbers centred.
	local BAR_W, BAR_H = 150, 14
	local bar = CreateFrame("Frame", nil, f)
	bar:SetSize(BAR_W, BAR_H)
	bar:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -157)
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar.bg:SetColorTexture(0, 0, 0, 0.75)
	bar.rim = {}
	for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 }, { "TOPLEFT", "BOTTOMLEFT", 1 }, { "TOPRIGHT", "BOTTOMRIGHT", 1 } }) do
		local t = bar:CreateTexture(nil, "BORDER")
		t:SetColorTexture(0.42, 0.40, 0.36, 1)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetWidth(side[3]) else t:SetHeight(side[4]) end
		bar.rim[i] = t
	end
	bar.fill = bar:CreateTexture(nil, "ARTWORK")
	bar.fill:SetColorTexture(0.1, 0.75, 0.1, 1)
	bar.fill:SetPoint("TOPLEFT", 1, -1)
	bar.fill:SetPoint("BOTTOMLEFT", 1, 1)
	bar.fill.inner = BAR_W - 2
	-- (a lighter top half: the fill reads as a bar, not a flat block)
	bar.shine = bar:CreateTexture(nil, "ARTWORK", nil, 1)
	bar.shine:SetColorTexture(1, 1, 1, 0.12)
	bar.shine:SetPoint("TOPLEFT", bar.fill, "TOPLEFT")
	bar.shine:SetPoint("TOPRIGHT", bar.fill, "TOPRIGHT")
	bar.shine:SetHeight(math.floor((BAR_H - 2) / 2))
	bar.text = Font(bar, "GameFontHighlightSmall", 10, C("HIGHLIGHT"), "CENTER")
	bar.text:SetPoint("TOPLEFT", 0, 0)
	bar.text:SetPoint("BOTTOMRIGHT", 0, 0)
	bar.text:SetJustifyV("MIDDLE")
	f.bar = bar
	bar.plus = Font(f, "GameFontNormal", 13, C("GREEN"), "CENTER")
	bar.plus:SetPoint("BOTTOM", bar, "TOP", 0, 0)
	bar.plus:Hide()
	bar.plusRise = Rise(bar.plus)
	bar.flash = bar:CreateTexture(nil, "OVERLAY", nil, 2)
	bar.flash:SetAllPoints()
	bar.flash:SetColorTexture(1, 1, 1, 1)
	bar.flash:SetBlendMode("ADD")
	bar.flash:Hide()
	bar.flashGo = Flash(bar.flash, 0.35, 0.5)
	-- the route done: a gold glow over the whole widget
	f.doneGlow = f:CreateTexture(nil, "OVERLAY", nil, 7)
	f.doneGlow:SetPoint("TOPLEFT", 3, -3)
	f.doneGlow:SetPoint("BOTTOMRIGHT", -3, 3)
	f.doneGlow:SetColorTexture(1, 0.78, 0.25, 1)
	f.doneGlow:SetBlendMode("ADD")
	f.doneGlow:Hide()
	f.doneGo = Flash(f.doneGlow, 0.35, 1.4)
	-- 0.99.420 (docs/mockups/planner-widget-box.html; the user 2026-12-06): a step's target reached - the icon lifts and
	-- flashes, the check stays, a round gold glow breathes behind the icon until F; the route done - the epic one: the
	-- check, a gold sweep over the step, the ring flares, the frame's edge pulses twice and then breathes.
	local function Glow(parent, layer, size)
		local t = parent:CreateTexture(nil, layer)
		t:SetAtlas("BonusChest-CircleGlow")
		t:SetSize(size, size)
		t:SetBlendMode("ADD")
		t:SetVertexColor(1, 0.8, 0.35)
		t:SetAlpha(0)
		return t
	end
	-- (box textures draw under box.btn, a child frame: the glows sit behind the icon)
	box.halo = Glow(box, "ARTWORK", 92)
	box.halo:SetPoint("CENTER", box.btn)
	box.haloBreath = Pulse(box.halo, 0.35, 0.8, 0.9)
	box.swell = Glow(box, "ARTWORK", 80)
	box.swell:SetPoint("CENTER", box.btn)
	box.swellGo = (function()
		local g = box.swell:CreateAnimationGroup()
		local grow = g:CreateAnimation("Scale") grow:SetScaleFrom(0.8, 0.8) grow:SetScaleTo(1.3, 1.3) grow:SetDuration(0.8 * T) grow:SetSmoothing("OUT")
		local a = g:CreateAnimation("Alpha") a:SetFromAlpha(0) a:SetToAlpha(1) a:SetDuration(0.36 * T)
		local b = g:CreateAnimation("Alpha") b:SetFromAlpha(1) b:SetToAlpha(0) b:SetStartDelay(0.36 * T) b:SetDuration(0.44 * T)
		return g
	end)()
	box.btn.flash = box.btn:CreateTexture(nil, "OVERLAY", nil, 4)
	box.btn.flash:SetAllPoints()
	box.btn.flash:SetColorTexture(1, 1, 1, 1)
	box.btn.flash:SetBlendMode("ADD")
	box.btn.flash:SetAlpha(0)
	box.btn.flashGo = (function()
		local g = box.btn.flash:CreateAnimationGroup()
		local a = g:CreateAnimation("Alpha") a:SetFromAlpha(0) a:SetToAlpha(0.7) a:SetStartDelay(0.18 * T) a:SetDuration(0.066 * T)
		local b = g:CreateAnimation("Alpha") b:SetFromAlpha(0.7) b:SetToAlpha(0) b:SetStartDelay(0.246 * T) b:SetDuration(0.154 * T)
		return g
	end)()
	box.btn.lift = (function()
		local g = box.btn:CreateAnimationGroup()
		local up = g:CreateAnimation("Scale") up:SetScaleFrom(1, 1) up:SetScaleTo(1.1, 1.1) up:SetDuration(0.22 * T) up:SetOrder(1) up:SetSmoothing("OUT")
		local down = g:CreateAnimation("Scale") down:SetScaleFrom(1.1, 1.1) down:SetScaleTo(0.97, 0.97) down:SetDuration(0.2 * T) down:SetOrder(2) down:SetSmoothing("IN_OUT")
		local settle = g:CreateAnimation("Scale") settle:SetScaleFrom(0.97, 0.97) settle:SetScaleTo(1, 1) settle:SetDuration(0.14 * T) settle:SetOrder(3) settle:SetSmoothing("OUT")
		return g
	end)()
	-- the check that stays (a reached target, the route done); checkPop's pops and fades
	box.btn.done = box.btn:CreateTexture(nil, "OVERLAY", nil, 3)
	box.btn.done:SetSize(30, 30)
	box.btn.done:SetPoint("CENTER")
	box.btn.done:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
	box.btn.done:Hide()
	box.btn.stamp = (function()
		local g = box.btn.done:CreateAnimationGroup()
		local sc = g:CreateAnimation("Scale") sc:SetScaleFrom(1.25, 1.25) sc:SetScaleTo(1, 1) sc:SetDuration(0.14 * T) sc:SetSmoothing("OUT")
		local a = g:CreateAnimation("Alpha") a:SetFromAlpha(0) a:SetToAlpha(1) a:SetDuration(0.14 * T)
		return g
	end)()
	-- the route done: the ring flares
	f.ringFlare = Glow(f, "OVERLAY", 80)
	f.ringFlare:SetPoint("CENTER", f.ring)
	f.ringFlareGo = (function()
		local g = f.ringFlare:CreateAnimationGroup()
		local sc = g:CreateAnimation("Scale") sc:SetScaleFrom(0.7, 0.7) sc:SetScaleTo(1.5, 1.5) sc:SetStartDelay(0.08 * T) sc:SetDuration(0.7 * T) sc:SetSmoothing("OUT")
		local a = g:CreateAnimation("Alpha") a:SetFromAlpha(0) a:SetToAlpha(1) a:SetStartDelay(0.08 * T) a:SetDuration(0.21 * T)
		local b = g:CreateAnimation("Alpha") b:SetFromAlpha(1) b:SetToAlpha(0) b:SetStartDelay(0.29 * T) b:SetDuration(0.49 * T)
		return g
	end)()
	-- the route done: a gold band sweeps over the step, inside it (a clipping frame)
	f.sweepClip = CreateFrame("Frame", nil, box)
	f.sweepClip:SetPoint("TOPLEFT", box, "TOPLEFT", PAD, 0)
	f.sweepClip:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -PAD, -58)
	f.sweepClip:SetClipsChildren(true)
	f.sweepClip:SetFrameLevel(box.btn:GetFrameLevel() + 2)
	local band = CreateFrame("Frame", nil, f.sweepClip)
	band:SetSize(90, 58)
	band:SetPoint("RIGHT", f.sweepClip, "LEFT", 0, 0)
	for k = 0, 1 do
		local half = band:CreateTexture(nil, "OVERLAY")
		half:SetSize(45, 58)
		half:SetPoint("LEFT", 45 * k, 0)
		half:SetColorTexture(1, 1, 1, 1)
		half:SetBlendMode("ADD")
		local gold, clear = CreateColor(1, 0.84, 0.43, 0.55), CreateColor(1, 0.84, 0.43, 0)
		if k == 0 then half:SetGradient("HORIZONTAL", clear, gold) else half:SetGradient("HORIZONTAL", gold, clear) end
	end
	band:Hide()
	f.sweepGo = (function()
		local g = band:CreateAnimationGroup()
		local mv = g:CreateAnimation("Translation") mv:SetOffset(370, 0) mv:SetDuration(0.7 * T) mv:SetSmoothing("IN_OUT")
		g:SetScript("OnPlay", function() band:Show() end)
		g:SetScript("OnFinished", function() band:Hide() end)
		return g
	end)()
	-- the route done: the frame's edge glows - four soft strips outside it; two pulses, then it breathes
	f.edgeFx = CreateFrame("Frame", nil, f)
	f.edgeFx:SetAllPoints()
	f.edgeFx:SetAlpha(0)
	local GOLD_IN, GOLD_OUT = CreateColor(1, 0.75, 0.24, 0.75), CreateColor(1, 0.75, 0.24, 0)
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local t = f.edgeFx:CreateTexture(nil, "BACKGROUND")
		t:SetColorTexture(1, 1, 1, 1)
		t:SetBlendMode("ADD")
		if side == "TOP" then t:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, -2) t:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, -2) t:SetHeight(12) t:SetGradient("VERTICAL", GOLD_IN, GOLD_OUT)
		elseif side == "BOTTOM" then t:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, 2) t:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, 2) t:SetHeight(12) t:SetGradient("VERTICAL", GOLD_OUT, GOLD_IN)
		elseif side == "LEFT" then t:SetPoint("TOPRIGHT", f, "TOPLEFT", 2, 0) t:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", 2, 0) t:SetWidth(12) t:SetGradient("HORIZONTAL", GOLD_OUT, GOLD_IN)
		else t:SetPoint("TOPLEFT", f, "TOPRIGHT", -2, 0) t:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", -2, 0) t:SetWidth(12) t:SetGradient("HORIZONTAL", GOLD_IN, GOLD_OUT) end
	end
	f.edgeBreath = Pulse(f.edgeFx, 0.45, 0.85, 0.9)
	f.edgePulse = (function()
		local g = f.edgeFx:CreateAnimationGroup()
		local seq = { { 0, 1 }, { 1, 0.25 }, { 0.25, 1 }, { 1, 0.45 } }
		for i, p in ipairs(seq) do
			local a = g:CreateAnimation("Alpha") a:SetFromAlpha(p[1]) a:SetToAlpha(p[2]) a:SetDuration(0.275 * T) a:SetOrder(i)
		end
		g:SetScript("OnFinished", function() f.edgeFx:SetAlpha(0.45) f.edgeBreath:Play() end)
		return g
	end)()
	local pager = CreateFrame("Frame", nil, f)
	pager:SetSize(104, 24)
	pager:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -152)
	pager.prev = CreateFrame("Button", nil, pager)
	pager.prev:SetSize(24, 24)
	pager.prev:SetPoint("LEFT")
	pager.prev:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
	pager.prev:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
	pager.prev:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
	pager.next = CreateFrame("Button", nil, pager)
	pager.next:SetSize(24, 24)
	pager.next:SetPoint("RIGHT")
	pager.next:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
	pager.next:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
	pager.next:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Disabled")
	pager.text = Font(pager, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "CENTER")
	pager.text:SetPoint("CENTER")
	-- 0.99.419 (the user 2026-12-06: "..."): the arrows only look - what is coming up that asks something of you (RUN.Milestones) -
	-- and F keeps doing the step you are on; the mouse wheel no longer moves the step (the camera zooms again); the mouse
	-- leaving the widget brings "now" back.
	pager.prev:SetScript("OnClick", Guard(function() RUN.Peek(-1) end))
	pager.next:SetScript("OnClick", Guard(function() RUN.Peek(1) end))
	f:HookScript("OnLeave", Guard(function()
		C_Timer.After(0.15, Guard(function()
			if RUN.peek and widget and not widget:IsMouseOver() then RUN.peek = nil RUN.Update() end
		end))
	end))
	f.pager = pager

	-- the secure key button (only F reaches it)
	keyBtn = CreateFrame("Button", "SpookieUIPlannerKey", UIParent, "SecureActionButtonTemplate")
	keyBtn:SetSize(1, 1)
	keyBtn:SetPoint("TOPLEFT", -100, 100)
	keyBtn:RegisterForClicks("AnyDown", "AnyUp")
	keyBtn:HookScript("PostClick", Guard(function(_, _, down)
		if down then return end
		if action.kind == "use" and action.fire then
			RUN.fireAt, RUN.fireUsed, RUN.craftStop = GetTime(), true, nil
			C_Timer.After(0.5, Guard(function() RUN.Update() end))
		elseif action.kind == "target" or action.kind == "ahclick" or action.kind == "click" then
			C_Timer.After(0, Guard(function() RUN.Update() end))
		elseif action.kind ~= "open" and action.kind ~= "use" then
			Press()
		end
	end))
	return f
end

-- What F does now, when it is not the step itself (the user 2026-12-01: "..." - an
-- errand stood under the step's name): its own title and icon; the step follows as the next row. nil: the step.
local ROLE_ICON = {
	["Auction House"] = "Interface\\Icons\\INV_Misc_Coin_01", Mailbox = "Interface\\Icons\\INV_Letter_15", Banker = "Interface\\Icons\\INV_Misc_Bag_10_Blue", Trainer = "Interface\\Icons\\INV_Misc_Book_11",
	Vendor = "Interface\\Icons\\INV_Misc_Bag_10", ["Trade goods"] = "Interface\\Icons\\INV_Fabric_Linen_01",
	-- an unlock quest: Blizzard's own gossip marks, the ! to take it and the ? to hand it in (QuestUtils.lua; the user
	-- 2026-12-02: "...")
	Quest = "Interface/GossipFrame/AvailableQuestIcon", ["Quest done"] = "Interface/GossipFrame/ActiveQuestIcon",
}
local OWN = { train = true, craft = true, open = true, done = true }
-- "Buy Pattern: Rugged Leather Pants" ran out of the line (uisim 2026-12-01): the recipe word goes, its icon says it
local RECIPE_WORDS = { "Pattern: ", "Recipe: ", "Plans: ", "Formula: ", "Schematic: ", "Manual: ", "Design: " }
local function Short(text)
	for _, w in ipairs(RECIPE_WORDS) do
		local at = text:find(w, 1, true)
		if at then text = text:sub(1, at - 1) .. text:sub(at + #w) end
	end
	return text
end
-- The title line: 13 px, 11 px when that does not fit (plantest 2026-12-02: long recipe names ran out of the line)
-- (2026-12-03: "Minor Discolored Healing Potion" ran out even at 11 px: one size smaller still, sizes: largest first)
local function FitSizes(fs, text, sizes)
	local file, _, flags = fs:GetFont()
	for i, size in ipairs(sizes) do
		if file then fs:SetFont(file, size, flags) end
		if i == 1 then fs:SetText(text) end
		if not (file and fs.IsTruncated and fs:IsTruncated()) then return end
	end
end
local function NameFit(fs, text) FitSizes(fs, text, { 13, 11, 10 }) end
local function RowNameFit(fs, text) FitSizes(fs, text, { 11, 10, 9 }) end
-- The step's icon and text move into the range slot when it is empty (report 20261207-022353: "..." - Scan the Auction
-- House has no range and no verb): 48 left, the rank frame still inside the card.
local STEP_SHIFT = 48
function RUN.StepColumn(box)
	local shift = (box.range:GetText() or "") == "" and STEP_SHIFT or 0
	if box.shift == shift then return end
	box.shift = shift
	local x = box.textX - shift
	box.btn:ClearAllPoints()
	box.btn:SetPoint("TOPLEFT", box.btnX - shift, -10)
	box.name:ClearAllPoints()
	box.name:SetPoint("LEFT", box, "TOPLEFT", x, -19)
	box.name:SetPoint("RIGHT", box, "TOPRIGHT", -box.pad, -19)
	box.cap:ClearAllPoints()
	box.cap:SetPoint("LEFT", box, "TOPLEFT", x, -37)
	box.ahead:ClearAllPoints()
	box.ahead:SetPoint("TOPLEFT", box, "TOPLEFT", x, -29)
	box.ahead:SetPoint("RIGHT", box, "RIGHT", -box.pad, 0)
	if box.makes then
		box.makes:ClearAllPoints()
		box.makes:SetPoint("LEFT", box, "TOPLEFT", x, -52)
		box.makes:SetPoint("RIGHT", box, "TOPRIGHT", -box.pad, -52)
	end
end
local function StepName(box, text)
	RUN.StepColumn(box)
	NameFit(box.name, text)
end
local SubStepRaw
-- A recipe item the route buys: the name of what it makes when that is not the recipe's own name ("Recipe: Elixir of
-- Superior Defense" makes "Elixir of Greater Defense" on Forever, foreverdb 2026-12-06), else nil.
function RUN.Makes(run, item)
	if not item or not run or not run.steps then return nil end
	for i = run.cur or 1, #run.steps do
		local r = PL.StepRecipe(run.line, run.steps[i])
		if r and r.recipeItem == item then
			local made = run.steps[i].name or (r.item and ItemName(r.item))
			if not made or made == "" then return nil end
			local own = Short(ItemName(item) or "")
			if own == "" or own == made then return nil end
			return made
		end
	end
	return nil
end
local function SubStep(a, st)
	local title, icon = SubStepRaw(a, st)
	if title then title = Short(title) end
	return title, icon
end
function SubStepRaw(a, st)
	if not a or not st then return nil end
	local icon = a.item and PL.ItemIcon(a.item) or ROLE_ICON[a.role or ""] or nil
	if a.doing then return a.doing, icon or ROLE_ICON["Auction House"] end
	if a.kind == "train" and st.kind == "craft" then return a.text, ROLE_ICON.Trainer end
	if a.kind == "craft" and a.spell ~= st.spell then return a.text, a.item and PL.ItemIcon(a.item) or nil end
	if OWN[a.kind] then return nil end
	if a.kind == "target" or a.kind == "talk" then
		-- going to the step's own trainer / vendor: the step itself
		return nil
	end
	local title = (a.text or ""):gsub(" %- .*$", "")
	-- an AH search: the item alone (the F line under it says "Search AH: ..."; plantest 2026-12-02: "Search AH: Black
	-- Dragonscale Breastplate" ran out of the title line)
	if a.kind == "ahsearch" and a.item then title = ItemName(a.item) end
	if (a.kind == "ahsearch" or a.kind == "ahbid") and a.total and a.total > 1 then title = ("%s %d/%d"):format(title, a.have or 0, a.total) end
	if title == "" then return nil end
	return title, icon or (a.kind == "use" and a.item and PL.ItemIcon(a.item)) or ROLE_ICON["Auction House"]
end

-- A purchase went through (it comes by mail): its icon flies from the step's icon up to the place icon, which turns
-- into the mailbox and bumps (the user 2026-12-01, as Crafter's Journal shows it). Never in combat.
function RUN.Fly(itemID)
	if InCombat() or not (widget and widget:IsShown()) then return end
	local from, to = widget.box.btn, widget.nav.kind
	local fx, fy = from:GetCenter()
	local tx, ty = widget.nav:GetLeft(), widget.nav:GetTop()
	if not (fx and fy and tx and ty) then return end
	tx, ty = tx + 34, ty - 22 -- the place icon's centre: PAD + 24 + 20 / 2 in, 22 down
	local fly = widget.flyer
	if not fly then
		fly = widget:CreateTexture(nil, "OVERLAY", nil, 7)
		fly:SetSize(32, 32)
		fly:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		fly.go = fly:CreateAnimationGroup()
		fly.move = fly.go:CreateAnimation("Translation")
		fly.move:SetDuration((0.55) * T)
		fly.move:SetSmoothing("IN_OUT")
		local shrink = fly.go:CreateAnimation("Scale")
		shrink:SetScaleFrom(1, 1)
		shrink:SetScaleTo(0.5, 0.5)
		shrink:SetDuration((0.55) * T)
		local fade = fly.go:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.2)
		fade:SetStartDelay((0.4) * T)
		fade:SetDuration((0.15) * T)
		fly.go:SetScript("OnFinished", function()
			fly:Hide()
			to:SetTexture(ROLE_ICON.Mailbox)
			to:Show()
			widget.nav.kindBump:Play()
		end)
		widget.flyer = fly
	end
	fly.go:Stop()
	fly:SetTexture(PL.ItemIcon(itemID))
	fly:ClearAllPoints()
	fly:SetPoint("CENTER", from, "CENTER") -- (offsets below in the widget's own units, as GetCenter / GetLeft)
	fly.move:SetOffset(tx - fx, ty - fy)
	fly:Show()
	fly.go:Play()
end

local function DrawNext(row, run, st)
	if not st then row:Hide() return end
	row:Show()
	if st.kind == "train" then
		row.range:SetText(tostring(st.at))
		row.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_11")
		RowNameFit(row.name, "Train " .. (st.name or ""))
	else
		row.range:SetText(("%d-%d"):format(st.from, st.to))
		row.icon:SetTexture(PL.ItemIcon(st.out))
		RowNameFit(row.name, st.name or "")
	end
end

-- The step icon's frame by rank (the user 2026-12-06, docs/mockups/planner-widget-box.html): Apprentice wood, Journeyman
-- stone, Expert silver (the gold frame desaturated), Artisan bright gold. Each: atlas, its size, its opening (left, top,
-- width, height): the 36 icon fills the opening, the frame lies over it.
local RANK_FRAMES = {
	{ "PetJournal-BattleSlot-IconBorder", 53, 54, 10, 11, 33, 32 },
	{ "ZoneAbility-Generic-IconBorder", 63, 65, 14, 15, 35, 35 },
	{ "AftLevelup-IconFrame", 80, 80, 18, 18, 44, 43, true },
	{ "AftLevelup-IconFrame", 80, 80, 18, 18, 44, 43 },
}
function RUN.RankFrame(tex, at)
	local spec = RANK_FRAMES[at < 75 and 1 or at < 150 and 2 or at < 225 and 3 or 4]
	local name = L.AtlasName(spec[1])
	if not name then tex:Hide() return end
	tex:SetAtlas(name)
	tex:SetDesaturated(spec[8] == true)
	local kx, ky = 36 / spec[6], 36 / spec[7]
	tex:SetSize(spec[2] * kx, spec[3] * ky)
	tex:ClearAllPoints()
	tex:SetPoint("TOPLEFT", -spec[4] * kx, spec[5] * ky)
	tex:Show()
end

-- What is coming up that asks something of you, after the step you are on: a rank to train, a recipe to learn or buy,
-- and the route's end - never every craft (the arrows, RUN.peek). Each: { at, icon, title, npc, where, crafts } -
-- crafts: about how many crafts lie before it.
function RUN.Milestones(run)
	local out, crafts = {}, 0
	local cur = run.cur or 1
	local prof = Prof(run)
	for i = cur, #run.steps do
		local st = run.steps[i]
		if i > cur then
			if st.kind == "train" then
				local npc = Destination(run, st)
				out[#out + 1] = { at = st.at, icon = "Interface\\Icons\\INV_Misc_Book_11", title = "Train " .. (st.name or ""), npc = npc, crafts = crafts }
			else
				local npc, role = Destination(run, st)
				if role then
					local recipe = P.Recipe(st.spell)
					local name = recipe and S.Name(recipe) or st.name or ""
					out[#out + 1] = { at = st.from, icon = PL.ItemIcon(st.out), title = (role == "Trainer" and "Learn " or "Buy recipe: ") .. name,
						npc = npc, where = role == "Auction House" and "Auction House" or nil, crafts = crafts }
				end
			end
		end
		if st.kind == "craft" then
			local n = st.crafts or 0
			if i == cur and prof then
				-- the step you are on: the share of its points still left (as Missing counts them)
				local left = math.max(0, st.to - math.max(prof.skill or 0, st.from))
				n = math.ceil(n * left / math.max(1, st.to - st.from))
			end
			crafts = crafts + n
		end
	end
	out[#out + 1] = { at = run.to, icon = PL.Icon(run.line), title = "Route done", crafts = crafts }
	return out
end
local function AheadLine(m)
	local where = m.npc and (m.npc.name .. (m.npc.zone and m.npc.zone ~= "" and (", " .. m.npc.zone) or "")) or m.where
	local far = (m.crafts or 0) > 0 and ("about %d crafts away"):format(m.crafts) or nil
	if where and far then return where .. " · " .. far end
	return where or far or ""
end
local function DrawAhead(row, m)
	if not m then row:Hide() return end
	row:Show()
	row.range:SetText(tostring(m.at))
	row.icon:SetTexture(m.icon)
	RowNameFit(row.name, m.title)
end
-- The arrows: one more or one less of what is coming up; back past the first is now (nil).
function RUN.Peek(delta)
	local run = Run()
	if not run then return end
	local n = #RUN.Milestones(run)
	local p = (RUN.peek or 0) + delta
	RUN.peek = p >= 1 and math.min(p, n) or nil
	RUN.Update()
end

-- Your own arrow (Guide's navigation, a detour of kind "planner") points at where the step sends you, by itself - the
-- widget's arrow icon was only a picture (the user 2026-12-01: "...").
-- A new place replaces our detour; no place, the route left or hidden: our detour ends and your own target is back.
local function GuideArrow()
	local Nav = ns.Nav
	if InCombat() or not (Nav and Nav.Detour and Nav.InDetour and Nav.EndDetour) then return end
	local npc = widget and widget:IsShown() and action.npc or nil
	local key = npc and ("%s:%d:%d"):format(tostring(npc.name), math.floor(npc.x or 0), math.floor(npc.y or 0)) or nil
	if key == RUN.guideKey then return end
	local top = Nav.InDetour()
	if top and top.kind == "planner" then Nav.EndDetour(true) end
	RUN.guideKey = key
	local place = npc and S.Place(npc, action.role or "Professions")
	if place then Nav.Detour(place, { kind = "planner", key = key, hold = true }) end
end


-- Steps whose end is reached are done; the cursor moves on.
-- live: the skill or cap changed while playing (not the first look at a login) - then a craft step's end is a target
-- reached (RUN.reached: the widget holds on it until F) and a rank trained is a rank up (RUN.rankUp).
local function Advance(run, live)
	local prof = Prof(run)
	if not prof then return false end
	local moved = false
	while true do
		local st = run.steps[run.cur or 1]
		if not st then break end
		local done = false
		if st.kind == "train" then done = (prof.cap or 0) > st.at
		else done = (prof.skill or 0) >= st.to end
		if not done then break end
		run.cur = (run.cur or 1) + 1
		moved = true
		RUN.justDone = true
		if live then
			if st.kind == "craft" then
				RUN.reached = { range = ("%d-%d"):format(st.from, st.to), from = st.from, to = st.to, icon = PL.ItemIcon(st.out), fresh = true }
			else
				RUN.rankUp = { name = st.name or "", fresh = true }
			end
		end
	end
	-- the last step done: the route's own moment (Update), not a target to hold on
	if not run.steps[run.cur or 1] then RUN.reached = nil end
	return moved
end

function RUN.Update(stepMoved)
	if not widget or not widget:IsShown() then return end
	local run = Run()
	if not run then RUN.Hide() return end
	-- the route moves on by itself only when the skill or cap changed (a step paged back by hand stays)
	local prof = Prof(run)
	local seen = prof and ((prof.skill or 0) .. "/" .. (prof.cap or 0)) or ""
	if seen ~= RUN.seen then
		local live = RUN.seen ~= nil
		if live then RUN.craftStop = nil RUN.reached = nil end -- (a skill up after a target: you went on - it shows now)
		RUN.seen = seen
		if Advance(run, live) then stepMoved = true end
	end
	if stepMoved then RUN.peek = nil end -- a new step: the widget shows now
	local st = Step(run)
	local box, nav = widget.box, widget.nav
	if not st then
		action = { kind = "done", text = "Route done" }
		box.range:SetText("")
		box.btn.mark:Hide()
		box.btn.icon:SetTexture(PL.Icon(run.line))
		RUN.StepColumn(box)
		box.name:SetText(("Route done: %d"):format(prof and prof.skill or run.to))
		box.what:SetText("Close to leave the route")
		box.next1:Hide() box.next2:Hide()
		nav.where:SetText("Done")
		nav.npc:SetText("")
	else
		action = NextAction(run)
		-- a target just reached: F's first press is "next step" (it clears the hold), nothing else is done
		if RUN.reached then action = { kind = "next", text = "Stop crafting · " .. KEY .. ": next step" } end
		-- talking to a vendor we sent you to and it opened a gossip first: F picks its shop
		if action.kind == "talk" and action.role ~= "Quest" and action.role ~= "Quest done" then
			-- (a train step: its trainer's "Train me", 0.99.409; 0.99.414, report 20261206-042807 "...": a recipe learned at a trainer too - role "Trainer")
			local training = (st and st.kind == "train") or action.role == "Trainer"
			local vb = GossipVendorButton(training and "Interface\\GossipFrame\\TrainerGossipIcon" or nil)
			if vb then action = { kind = "click", btn = vb, npc = action.npc, role = action.role, item = action.item, doing = action.doing, text = training and "Open training" or "Browse goods" } end
		end
		-- at an open mailbox the "get your mail" errand is F's: it takes what the route needs (TakeNext)
		if action.role == "Mailbox" and action.kind == "wait" and MailOpen() then
			local want = MailWants(run)
			if want then
				local names = {}
				for id, n in pairs(want) do names[#names + 1] = ("%d %s"):format(n, ItemName(id)) end
				table.sort(names)
				action = { kind = "mail", want = want, npc = action.npc, role = "Mailbox", doing = "Take from the mail",
					text = (mailTake and "Taking: " or "Take: ") .. table.concat(names, ", ") }
			end
		end
		local subTitle, subIcon = SubStep(action, st)
		local makes = subTitle and RUN.Makes(run, action.item)
		box.makes:SetText(makes and ("Makes " .. makes) or "")
		if box.what.SetMaxLines then box.what:SetMaxLines(makes and 1 or 2) end
		if subTitle then
			-- an errand first: it is the current line, the step comes next
			-- a purchase or an AH search: the verb in the range slot (empty for an errand), the item alone as the title
			-- (plantest 2026-12-02: "Buy Black Dragonscale Breastplate" ran out of the line even at 11 px)
			local verb, rest = subTitle:match("^(Buy) (.+)$")
			if not verb then verb, rest = subTitle:match("^(Learn) (.-)%s*%(for later%)$") end
			if not verb then verb, rest = subTitle:match("^(Learn) (.+)$") end
			if action.kind == "ahsearch" then verb, rest = "Search", subTitle end
			box.range:SetText(verb and rest and verb or "")
			if verb and rest then subTitle = rest end
			if subIcon == ROLE_ICON.Quest or subIcon == ROLE_ICON["Quest done"] then
				box.btn.icon:SetColorTexture(0.08, 0.06, 0.04, 1)
				box.btn.mark:SetTexture(subIcon)
				box.btn.mark:Show()
			else
				box.btn.icon:SetTexture(subIcon or PL.Icon(run.line))
				box.btn.mark:Hide()
			end
			StepName(box, subTitle)
		elseif st.kind == "train" then
			box.range:SetText(tostring(st.at))
			box.btn.mark:Hide()
			box.btn.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_11")
			StepName(box, "Train " .. (st.name or ""))
		else
			-- where the skill stands against the step's end (the user 2026-12-02): "235/285" once it is under way
			local now = prof and prof.skill or 0
			box.range:SetText(now > st.from and now < st.to and ("%d/%d"):format(now, st.to) or ("%d-%d"):format(st.from, st.to))
			box.btn.mark:Hide()
			box.btn.icon:SetTexture(PL.ItemIcon(st.out))
			StepName(box, st.name or "")
		end
		local later = BUYS[action.kind] and BoughtFor(run, action.item)
		box.what:SetText((action.text or "") .. TimeSuffix(action) .. (later and (" - for %s at %d"):format(later.name or "a later step", later.from or 0) or ""))
		-- the fire's clock runs between events: once a second while crafting with a fire clock
		if action.kind == "craft" and FireLeft() and not RUN.clockTicker then
			RUN.clockTicker = C_Timer.NewTicker(1, Guard(function()
				if action.kind ~= "craft" or not FireLeft() or not (widget and widget:IsShown()) then
					RUN.clockTicker:Cancel()
					RUN.clockTicker = nil
					return
				end
				widget.box.what:SetText((action.text or "") .. TimeSuffix(action))
				if FireLeft() <= (CastSeconds(action.spell) or 0) then RUN.Update() end
			end))
		end
		local ready = action.kind ~= "wait" and action.kind ~= "done" and not InCombat()
		local col = ready and C("GREEN") or C("DISABLED")
		box.what:SetTextColor(col[1], col[2], col[3])
		box.cap:SetDesaturated(not ready)
		if subTitle then
			DrawNext(box.next1, run, st)
			DrawNext(box.next2, run, run.steps[(run.cur or 1) + 1])
		else
			DrawNext(box.next1, run, run.steps[(run.cur or 1) + 1])
			DrawNext(box.next2, run, run.steps[(run.cur or 1) + 2])
		end
		local kindIcon = ROLE_ICON[action.role or action.at or ""] or (action.kind == "craft" or action.kind == "open") and PL.Icon(run.line) or nil
		nav.kind:SetTexture(kindIcon)
		nav.kind:SetShown(kindIcon ~= nil)
		nav.kindFrame:SetShown(kindIcon ~= nil)
		if action.npc then
			-- line 1: why you go there ("Buy 11 Raw Mithril Head Trout"), else the place kind; line 2: who and where
			nav.where:SetText(action.role or "Go to")
			-- (the distance is in the tooltip and on the arrow: with it the line ran out of the box, uisim 2026-12-01)
			nav.npc:SetText(action.npc.name .. (action.npc.zone and action.npc.zone ~= "" and (", " .. action.npc.zone) or ""))
		elseif action.at then
			nav.where:SetText(action.at)
			nav.npc:SetText("")
			nav.arrow:Hide()
		else
			nav.where:SetText(P.LineInfo(run.line) and P.LineInfo(run.line).name or "")
			nav.npc:SetText(action.kind == "craft" and "Crafting" or "")
			nav.arrow:Hide()
		end
	end
	-- the profession's look
	local info = P.LineInfo(run.line)
	widget.ring.icon:SetTexture(PL.Icon(run.line))
	local kit = info and ns.RecipesDetail and ns.RecipesDetail.CardAtlas and ns.RecipesDetail.CardAtlas(info)
	local overview = info and L.AtlasName("Profession-overview-Card-" .. (info.name or ""):gsub("%s", "")) or nil
	overview = overview or L.AtlasName("Profession-overview-Card")
	if overview then widget.card:SetAtlas(overview) widget.card:Show() else widget.card:Hide() end
	-- the step icon's frame by rank: the step shown (a look ahead, a target reached, the route done: gold)
	local at
	if RUN.peek and st then
		local ms = RUN.Milestones(run)
		local m = ms[math.min(RUN.peek, #ms)]
		at = m and m.at
	elseif RUN.reached and st then at = RUN.reached.from
	elseif st then at = st.kind == "train" and st.at or st.from
	else at = 300 end
	RUN.RankFrame(box.btn.rank, at or 1)
	-- F can act: the icon breathes
	local ready = st and action.kind ~= "wait" and action.kind ~= "done" and not InCombat()
	if ready then
		if not box.btn.pulse:IsPlaying() then box.btn.pulse:Play() end
	else
		box.btn.pulse:Stop()
		box.btn.glow:SetAlpha(0)
	end
	-- skill bar and pager
	local skill, target = prof and prof.skill or 0, run.to or 1
	local bar = widget.bar
	bar.text:SetText(("%d / %d"):format(skill, target))
	local width = math.max(1, (bar.fill.inner or 148) * math.min(1, skill / math.max(1, target)))
	local gained = RUN.lastSkill and skill > RUN.lastSkill and skill - RUN.lastSkill or 0
	if gained > 0 and not InCombat() then
		-- the fill grows to its new length, the bar flashes, "+1" rises over it
		local from = bar.fill:GetWidth() or width
		Motion.Run(bar.fill, "grow", 0.4 * T, 0, function(t) bar.fill:SetWidth(from + (width - from) * t) end, function() bar.fill:SetWidth(width) end)
		bar.plus:SetText("+" .. gained)
		bar.plusRise:Stop()
		bar.plusRise:Play()
		bar.flashGo:Stop()
		bar.flashGo:Play()
	else
		bar.fill:SetWidth(width)
	end
	RUN.lastSkill = skill
	-- a step finished: the check pops; the whole route: the widget glows gold and the quest-done sound plays
	if RUN.justDone and not InCombat() then
		box.btn.checkPop:Stop()
		box.btn.checkPop:Play()
	end
	if not st and not RUN.celebrated then
		RUN.celebrated = true
		box.btn.done:Show()
		if not InCombat() then
			box.btn.stamp:Play()
			widget.sweepGo:Play()
			widget.ringFlareGo:Play()
			widget.edgePulse:Play()
			if PL.Options().sounds ~= false and PlaySound then pcall(PlaySound, RUN.SOUND_DONE) end
		else
			widget.edgeFx:SetAlpha(0.45)
			widget.edgeBreath:Play()
		end
	end
	if st then
		-- (a route that goes on - a replan past the end, another route: the done glow ends)
		widget.edgePulse:Stop()
		widget.edgeBreath:Stop()
		widget.edgeFx:SetAlpha(0)
	end
	RUN.justDone = nil
	-- a target reached: the step's own icon with the check that stays, "N reached", what F does now in white; the next
	-- step first in the rows; a gold glow breathes behind the icon until F
	local r = st and RUN.reached
	if r then
		box.range:SetText(r.range)
		box.btn.mark:Hide()
		box.btn.icon:SetTexture(r.icon)
		StepName(box, ("%d reached"):format(r.to))
		box.what:SetText(action.text or "")
		local w = C("HIGHLIGHT")
		box.what:SetTextColor(w[1], w[2], w[3])
		DrawNext(box.next1, run, st)
		DrawNext(box.next2, run, run.steps[(run.cur or 1) + 1])
		box.btn.done:Show()
		box.btn.check:Hide()
		if r.fresh and not InCombat() then
			r.fresh = false
			box.btn.stamp:Play()
			box.btn.lift:Play()
			box.btn.flashGo:Play()
			box.swellGo:Play()
			if PL.Options().sounds ~= false and PlaySound then pcall(PlaySound, RUN.SOUND_REACHED) end
		end
		if not box.haloBreath:IsPlaying() then box.haloBreath:Play() end
	else
		box.haloBreath:Stop()
		box.halo:SetAlpha(0)
		if st then box.btn.done:Hide() end
	end
	-- a rank trained: the icon lifts and flashes, the title says it for a moment
	local ru = st and RUN.rankUp
	if ru and not r then
		if ru.fresh then
			ru.fresh = false
			ru["until"] = GetTime() + 0.8 * T
			if not InCombat() then box.btn.lift:Play() box.btn.flashGo:Play() box.swellGo:Play() end
			C_Timer.After(0.8 * T + 0.05, Guard(function() RUN.Update() end))
		end
		if GetTime() < (ru["until"] or 0) then StepName(box, ru.name .. " learned") else RUN.rankUp = nil end
	end
	-- looking ahead (the arrows): what is coming up in the step's place, F's key and line hidden (F still does now)
	local ms = RUN.peek and st and RUN.Milestones(run)
	local m = ms and ms[math.min(RUN.peek, #ms)]
	if m then
		box.range:SetText(tostring(m.at))
		box.btn.mark:Hide()
		box.btn.icon:SetTexture(m.icon)
		StepName(box, m.title)
		box.ahead:SetText(AheadLine(m))
		DrawAhead(box.next1, ms[RUN.peek + 1])
		DrawAhead(box.next2, ms[RUN.peek + 2])
		box.btn.pulse:Stop()
		box.btn.glow:SetAlpha(0)
		widget.pager.text:SetText(("%d / %d"):format(RUN.peek, #ms))
		widget.pager.prev:SetEnabled(true)
		widget.pager.next:SetEnabled(RUN.peek < #ms)
	else
		RUN.peek = nil
		widget.pager.text:SetText(("%d / %d"):format(math.min(run.cur or 1, #run.steps), #run.steps))
		widget.pager.prev:SetEnabled(false)
		widget.pager.next:SetEnabled(st ~= nil and #RUN.Milestones(run) > 0)
	end
	box.what:SetShown(not m)
	box.makes:SetShown(not m and st ~= nil)
	box.cap:SetShown(not m)
	box.key:SetShown(not m)
	box.ahead:SetShown(m ~= nil)
	box.tag:SetShown(m ~= nil)
	widget:SetAlpha(InCombat() and 0.5 or 1)
	widget.nav.arrow:Hide()
	GuideArrow()
	-- F talks while the NPC of the step is targeted (INTERACTTARGET), else it clicks our key button
	local wantTalk = action.kind == "talk"
	if wantTalk ~= interactArmed and not InCombat() then
		interactArmed = wantTalk
		BindKey()
	end
	SetSecure()
	if stepMoved and not InCombat() then
		-- the new step fades in, name, icon and F line together, the next rows with it
		local parts = { box.name, box.what, box.range, box.btn, box.cap }
		Motion.Run(box, "slide", 0.24 * T, RUN.justDoneDelay or 0, function(t)
			for _, p in ipairs(parts) do p:SetAlpha(t) end
			box.next1:SetAlpha(t)
			box.next2:SetAlpha(t)
		end, function()
			for _, p in ipairs(parts) do p:SetAlpha(1) end
			box.next1:SetAlpha(1)
			box.next2:SetAlpha(1)
		end)
	end
	if PL.Shown() then PL.Redraw() end
end

--------------------------------------------------------------------------------
-- Events (only while a route runs)
--------------------------------------------------------------------------------

local LIVE = {
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "SKILL_LINES_CHANGED", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_SHOW",
	"TRADE_SKILL_CLOSE", "BAG_UPDATE_DELAYED", "PLAYER_TARGET_CHANGED", "TRAINER_SHOW", "TRAINER_CLOSED", "TRAINER_UPDATE",
	"MERCHANT_SHOW", "MERCHANT_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MAIL_INBOX_UPDATE",
	"GOSSIP_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "NEW_RECIPE_LEARNED", "ITEM_SEARCH_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_UPDATED", "TAXIMAP_OPENED", "TAXIMAP_CLOSED", "GOSSIP_CLOSED", "QUEST_DETAIL", "QUEST_PROGRESS",
	"QUEST_COMPLETE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_FINISHED", "UI_ERROR_MESSAGE", "UPDATE_TRADESKILL_CAST_STOPPED",
	"CHAT_MSG_SYSTEM",
}

local updateSoon = false
local function Soon()
	if updateSoon then return end
	updateSoon = true
	C_Timer.After(0.2, Guard(function() updateSoon = false RUN.Update() end))
end

-- "You won an auction for Raw Mithril Head Trout (x11)" (ERR_AUCTION_WON_S in the client's language; Forever may add
-- the price after it): the item and how many, or nil. The item by its link, else by its name in our data.
function RUN.ParseAuctionWon(text)
	text = Plain(text, "string")
	if not text then return nil end
	local fmt = type(ERR_AUCTION_WON_S) == "string" and ERR_AUCTION_WON_S or "You won an auction for %s"
	local prefix = fmt:match("^(.-)%%s")
	if not prefix or prefix == "" then return nil end
	local at = text:find(prefix, 1, true)
	if not at then return nil end
	local what = text:sub(at + #prefix):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	local id = tonumber(what:match("|Hitem:(%d+)"))
	local name = what:match("|h%[(.-)%]|h") or what:match("^%[(.-)%]") or what:match("^(.-)%s*%(?[xX]%d+")
	local n = tonumber(what:match("[xX](%d+)")) or 1
	if not id and name then id = R.ItemByName(name) end
	return id, n
end

local function ReadMail()
	if not (GetInboxNumItems and GetInboxItem) then return end
	local counts = {}
	local shown, total = GetInboxNumItems()
	shown, total = Plain(shown, "number") or 0, Plain(total, "number")
	-- every letter read: the inbox holds no more than it shows - and it shows letters (an inbox not loaded yet reads 0)
	local whole = shown > 0 and (total == nil or total <= shown)
	for i = 1, shown do
		for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
			local _, id, _, count = GetInboxItem(i, a)
			id, count = Plain(id, "number"), Plain(count, "number")
			if id and count then counts[id] = (counts[id] or 0) + count end
		end
	end
	local all = P.Record("plannerMail")
	local key = ns.CharacterKey and ns.CharacterKey() or "?"
	local old = all[key]
	counts.pending = type(old) == "table" and type(old.pending) == "table" and old.pending or {}
	for id, e in pairs(counts.pending) do
		if type(e) == "table" and e.base and (counts[id] or 0) < e.base then e.base = counts[id] or 0 end
	end
	all[key] = counts
	PL.MailSeen(counts, whole)
end

events:SetScript("OnEvent", Guard(function(_, event, a, b, c)
	if event == "COMMODITY_PURCHASE_SUCCEEDED" or event == "COMMODITY_PURCHASE_FAILED" then
		events:UnregisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
		events:UnregisterEvent("COMMODITY_PURCHASE_FAILED")
		local bought = RUN.buying
		RUN.buying = nil
		RUN.boughtAt = GetTime() -- (the results read again from empty: not a shortage, RUN.BUY_SETTLE)
		if bought and event == "COMMODITY_PURCHASE_SUCCEEDED" then
			PL.AddPending(bought.item, bought.count)
			RUN.Fly(bought.item)
			Chat(("bought %d %s - it comes by mail."):format(bought.count, ItemName(bought.item)))
		elseif bought then
			Chat(("%s was not bought."):format(ItemName(bought.item)))
		end
		Soon()
		return
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		local bid = RUN.bidding
		if bid and Plain(a, "number") == bid.auction then
			RUN.bidding = nil
			PL.AddPending(bid.item, 1)
			RUN.Fly(bid.item)
			RUN.recent = { item = bid.item, count = 1, at = GetTime() }
			Chat(("bought %s for %s - it comes by mail."):format(ItemName(bid.item), P.CoinShort(bid.price or 0)))
			events:UnregisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
		end
		Soon()
		return
	end
	-- a flight master that asks first: its flight option at once (TakeTaxiGossip above)
	if event == "GOSSIP_SHOW" and Run() and RUN.Shown() and TakeTaxiGossip() then return end
	if event == "PLAYER_REGEN_ENABLED" then
		if prompt and prompt.waiting then prompt.waiting = false RUN.Prompt() end
		if RUN.unbindAfterCombat and widget then
			RUN.unbindAfterCombat = nil
			ClearOverrideBindings(widget)
		end
		BindKey()
		GuideArrow()
		if not Run() then events:UnregisterAllEvents() return end
		-- (the prompt waited for this: with no widget the rest of the session needs no combat event)
		if not RUN.Shown() then events:UnregisterEvent("PLAYER_REGEN_ENABLED") end
	elseif event == "AUCTION_HOUSE_SHOW" then RUN.ahVisit = Here()
	elseif event == "MERCHANT_SHOW" then
		-- the vendor the data names for an item, open and without it (sold out, or Forever changed its list): not that
		-- vendor for that item again this session - a fact seen, not a guess
		local who = Plain(UnitName("npc"), "string")
		local run = Run()
		if who and run then
			C_Timer.After(0.5, Guard(function()
				if not Open("merchant") then return end
				for _, m in ipairs(MissingAll(run)) do
					if SoldBy(m[1], who) and not MerchantIndex(m[1]) then
						RUN.vendorMiss = RUN.vendorMiss or {}
						RUN.vendorMiss[m[1]] = RUN.vendorMiss[m[1]] or {}
						RUN.vendorMiss[m[1]][who] = true
					end
				end
				RUN.Update()
			end))
		end
	elseif event == "TRAINER_SHOW" then RUN.trainerOpen = true
	elseif event == "TRAINER_CLOSED" then RUN.trainerOpen = false
	elseif event == "MAIL_INBOX_UPDATE" then ReadMail() RUN.MailInbox()
	elseif event == "NEW_RECIPE_LEARNED" then
		-- a recipe learned (a trainer, a pattern): counted at once, also when the Recipes features are off and their own
		-- listener is not on (a friend 2026-12-02: stuck on Mithril Coif after learning it)
		local spell = Plain(a, "number")
		if spell and P.AddLearned then P.AddLearned(spell) end
	elseif event == "TRADE_SKILL_SHOW" then
		-- the profession window opened: its list is the truth about what is learned
		if P.ReadLearned then C_Timer.After(0.3, Guard(function() P.ReadLearned() RUN.Update() end)) end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		-- another spell that went off on you (live 2026-12-02: a spell named "Gadgetzan" every second in Gadgetzan ended a
		-- repeat craft with 6 left, SpookieProbe craft trace): kept to name the stop
		local id = Plain(c, "number")
		if id and action.kind == "craft" and id ~= action.spell then RUN.lastOtherCast = { id = id, at = GetTime() } end
		return -- (no redraw: it fires every second in some places)
	elseif event == "UPDATE_TRADESKILL_CAST_STOPPED" then
		-- the game ended a repeat craft early: say so, F goes on
		local left = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts and Plain(C_TradeSkillUI.GetRemainingRecasts(), "number")
		local o = RUN.lastOtherCast
		if action.kind == "craft" and Open("craft") then
			local by = o and GetTime() - o.at < 2 and C_Spell and C_Spell.GetSpellName and Plain(C_Spell.GetSpellName(o.id), "string")
			RUN.craftStop = { text = by and ("interrupted by " .. by) or "interrupted", at = GetTime(), left = left }
		end
	elseif event == "UI_ERROR_MESSAGE" then
		-- a craft that stopped: the game's reason, while the profession window is open and F was crafting
		local msg = Plain(b, "string")
		if msg and action.kind == "craft" and Open("craft") then
			local focus = FocusOf(msg)
			RUN.craftStop = { text = msg, focus = focus, at = GetTime() }
			-- a fire we lit went out: how long it burned (the shortest seen is kept)
			if focus and RUN.fireAt and RUN.fireUsed then
				local burned = GetTime() - RUN.fireAt
				local rec = P.Record("plannerFire")
				if burned > 5 and (type(rec.seconds) ~= "number" or burned < rec.seconds) then rec.seconds = math.floor(burned) end
				RUN.fireUsed = nil
			end
		end
	elseif event == "CHAT_MSG_SYSTEM" then
		local id, n = RUN.ParseAuctionWon(a)
		-- ours were counted at their success event; this line counts buys made by hand or with another addon
		local r = RUN.recent
		if id and r and r.item == id and GetTime() - r.at < 30 and r.count > 0 then
			local mine = math.min(n, r.count)
			r.count, n = r.count - mine, n - mine
			if r.count <= 0 then RUN.recent = nil end
		end
		if id and n > 0 then PL.AddPending(id, n) end
	elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
		-- the opened item's results: the count again, after Blizzard's handler (the crafting addon's way)
		local o = RUN.opened
		if o and Plain(a, "number") == o.item then
			-- 0.99.411 (report 20261206-030015: "..." with 83 at 2s54 on
			-- screen): the results come in parts, and right after a purchase the list is read again from empty - only a
			-- whole answer counts (HasFullCommoditySearchResults), never one within BUY_SETTLE s of a purchase
			local A = C_AuctionHouse
			local full = A and A.HasFullCommoditySearchResults and Plain(ns.Call(A.HasFullCommoditySearchResults, o.item))
			local settling = RUN.boughtAt and GetTime() - RUN.boughtAt < RUN.BUY_SETTLE
			if full ~= false and not settling then
				local tiers = CommodityTiers(o.item)
				RUN.AhLeft(o.item, tiers and tiers.units or 0, o.count or 1)
			end
		end
		if o and o.apply and Plain(a, "number") == o.item then C_Timer.After(0, Guard(o.apply)) end
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
		local s = RUN.search
		local key = type(a) == "table" and a or nil
		if s and key and ns.Plain(key.itemID, "number") == s.item then
			local best
			for i = 1, (ns.Plain(C_AuctionHouse.GetNumItemSearchResults(key), "number") or 0) do
				local info = C_AuctionHouse.GetItemSearchResultInfo(key, i)
				local buyout = info and ns.Plain(info.buyoutAmount, "number")
				local qty = info and ns.Plain(info.quantity, "number") or 1
				if buyout and qty == 1 and not (info.containsOwnerItem or info.containsAccountItem) and (not best or buyout < best.buyout) then
					best = { auctionID = info.auctionID, buyout = buyout }
				end
			end
			s.pending, s.best = false, best
			if not best then RUN.AhLeft(s.item, 0, s.count or 1) end
		end
	elseif event == "AUCTION_HOUSE_CLOSED" then
		RUN.search, RUN.buying, RUN.bidding = nil, nil, nil
		RUN.opened = nil
	end
	Soon()
end))

local function Listen(on)
	events:UnregisterAllEvents()
	if not on then
		-- hidden in combat: F is given back when the combat ends (review 2026-12-01)
		if RUN.unbindAfterCombat then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
		return
	end
	for _, ev in ipairs(LIVE) do
		if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(ev) then events:RegisterEvent(ev) end
	end
	events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player") -- (what ended a repeat craft)
	-- the arrow's route moving on (at the flight master, in the air): F follows it (FlightAction); once, while a route runs
	if not RUN.routeHooked and ns.Nav and ns.Nav.OnRouteChange then
		RUN.routeHooked = true
		ns.Nav.OnRouteChange(function() if Run() then Soon() end end)
	end
end

--------------------------------------------------------------------------------
-- Show / hide, the login prompt, option changes
--------------------------------------------------------------------------------

function RUN.Show(animate)
	if not Run() then return end
	RUN.seen = nil
	RUN.lastSkill, RUN.justDone = nil, nil
	RUN.celebrated = not Step(Run()) -- a route already done does not celebrate again on show
	Build()
	if prompt then prompt:Hide() end
	PlaceAtSaved(widget)
	Listen(true)
	widget:Show()
	interactArmed = false
	BindKey()
	RUN.Update()
	if animate and not InCombat() then
		widget:SetAlpha(0)
		Motion.Run(widget, "alpha", 0.2, 0, function(t) widget:SetAlpha(t) end, function() widget:SetAlpha(1) end)
	end
end

function RUN.Hide()
	if widget then
		widget:Hide()
		GuideArrow() -- (hidden: ends our detour)
		if not InCombat() then ClearOverrideBindings(widget)
		else RUN.unbindAfterCombat = true end
		widget:Hide()
	end
	if prompt then prompt:Hide() end
	if confirm then confirm:Hide() end
	if not Run() then
		RUN.search, RUN.buying, RUN.bidding, RUN.recent, RUN.dear = nil, nil, nil, nil, nil
		Listen(false)
	end
end

function RUN.Shown() return widget ~= nil and widget:IsShown() end
function RUN.Action() return action end
RUN.Press = Press -- the probe presses through the same path as F (dry run only)

-- After login with a kept route: one line at the widget's place, Resume / close (= Leave route).
function RUN.Prompt()
	PL = ns.Planner
	local run = Run()
	if not run then return end
	if InCombat() then
		prompt = prompt or {}
		prompt.waiting = true
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	if not prompt or not prompt.GetObjectType then
		-- the same look as the widget, small: the profession's ring and card art, its name and how far the route is
		-- (a thin bar under the name), Resume / close; it slides in (the user 2026-12-01: "...")
		local f = CreateFrame("Frame", "SpookieUIPlannerPrompt", UIParent, "TooltipBackdropTemplate")
		f:SetSize(300, 40)
		f:SetFrameStrata("MEDIUM")
		f:SetClampedToScreen(true)
		f.card = f:CreateTexture(nil, "BACKGROUND", nil, 2)
		f.card:SetPoint("TOPLEFT", 4, -4)
		f.card:SetPoint("BOTTOMRIGHT", -4, 4)
		f.card:SetAlpha(0.22)
		f.ring = ns.Widgets.RingIcon(f, 44, f:GetFrameLevel() + 6)
		f.ring:SetPoint("CENTER", f, "LEFT", 6, 0)
		f.icon = f.ring.icon
		f.name = Font(f, "GameFontNormal", 12, C("NORMAL"))
		f.name:SetPoint("LEFT", f, "TOPLEFT", 32, -15)
		f.step = Font(f, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
		f.step:SetPoint("LEFT", f.name, "RIGHT", 6, 0)
		f.bar = CreateFrame("Frame", nil, f)
		f.bar:SetSize(120, 5)
		f.bar:SetPoint("TOPLEFT", f, "TOPLEFT", 32, -26)
		f.bar.bg = f.bar:CreateTexture(nil, "BACKGROUND")
		f.bar.bg:SetAllPoints()
		f.bar.bg:SetColorTexture(0, 0, 0, 0.6)
		f.bar.fill = f.bar:CreateTexture(nil, "ARTWORK")
		f.bar.fill:SetPoint("TOPLEFT")
		f.bar.fill:SetPoint("BOTTOMLEFT")
		f.bar.fill:SetColorTexture(0.1, 0.75, 0.1, 1)
		f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		f.close:SetSize(22, 22)
		f.close:SetPoint("RIGHT", -4, 0)
		PL.Tip(f.close, function(tt) tt:SetText("Leave route") end)
		f.close:SetScript("OnClick", Guard(function() f:Hide() PL.Leave() end))
		f.resume = PL.Button(f, "Resume", 76)
		f.resume:SetPoint("RIGHT", f.close, "LEFT", -4, 0)
		f.resume:SetScript("OnClick", Guard(function() f:Hide() RUN.Show(true) end))
		prompt = f
	end
	PlaceAtSaved(prompt)
	local info = P.LineInfo(run.line)
	prompt.icon:SetTexture(PL.Icon(run.line))
	local kit = info and ns.RecipesDetail and ns.RecipesDetail.CardAtlas and ns.RecipesDetail.CardAtlas(info)
	if kit then prompt.card:SetAtlas(kit) prompt.card:Show() else prompt.card:Hide() end
	prompt.name:SetText(info and info.name or "")
	prompt.step:SetText(("%d / %d"):format(run.cur or 1, #run.steps))
	prompt.bar.fill:SetWidth(math.max(1, 120 * math.min(1, ((run.cur or 1) - 1) / math.max(1, #run.steps))))
	prompt:Show()
	-- slides in from 24 to the right while it fades in
	prompt:SetAlpha(0)
	local p1, rel, p2, x, y = prompt:GetPoint(1)
	Motion.Run(prompt, "in", 0.3, 0, function(t)
		prompt:SetAlpha(t)
		prompt:ClearAllPoints()
		prompt:SetPoint(p1, rel, p2, (x or 0) + 24 * (1 - t), y or 0)
	end, function()
		prompt:SetAlpha(1)
		prompt:ClearAllPoints()
		prompt:SetPoint(p1, rel, p2, x or 0, y or 0)
	end)
end

-- Items bought for the old route that the new one does not use (owned now, needed by the old steps left, not by the new).
local function Unused(oldSteps, newSteps, run)
	local function Needs(steps, from)
		local need = {}
		for i = from, #steps do
			local r = PL.StepRecipe(run.line, steps[i])
			if r then for _, rg in ipairs(r.reagents) do need[rg[1]] = (need[rg[1]] or 0) + rg[2] * (steps[i].crafts or 0) end end
		end
		return need
	end
	local old, new = Needs(oldSteps, run.cur or 1), Needs(newSteps, 1)
	local out = {}
	for id, n in pairs(old) do
		local owned = PL.Owned(id)
		local spare = math.min(owned, n) - (new[id] or 0)
		if spare > 0 then out[#out + 1] = { id, spare } end
	end
	return out
end

local function Apply(run, steps, plan)
	run.steps, run.cur, run.totals = steps, 1, plan and plan.totals
	run.opts = CopyTable and CopyTable(PL.Options()) or PL.Options()
	PL.SetRun(run)
	RUN.Update(true)
	PL.Redraw()
end

-- What the AH really lists now, from a search the route made (the user 2026-12-03: "..."). The
-- route is priced with that count instead of the last scan's (Route.lua caps the ladder: PL.ahLeft) and, when it is
-- less than this step wants, worked out again once - another recipe, or the same with what there is. A new scan
-- clears the counts (Planner.lua).
RUN.BUY_SETTLE = 3
function RUN.AhLeft(item, units, wanted)
	if not item then return end
	PL.ahLeft[item] = units
	if units >= wanted then return end
	RUN.shortSeen = RUN.shortSeen or {}
	if RUN.shortSeen[item] then return end
	RUN.shortSeen[item] = true
	local why = units > 0 and ("only %d %s on the AH now"):format(units, ItemName(item)) or ("no %s on the AH now"):format(ItemName(item))
	C_Timer.After(0.3, Guard(function() RUN.OptionChanged(why) end))
end

-- What the bought-and-now-unused items are worth (the scan's price, else a vendor's): under SPARE_ASK the new route
-- is taken without asking (report 20261205-051934: "..." popped up while running, over 2 Large Fang and
-- 2 Kingsblood, without saying why).
RUN.SPARE_ASK = 10000
function RUN.SpareWorth(spare)
	local worth = 0
	for _, s in ipairs(spare) do
		local item = R.Item(s[1])
		local unit = S.AuctionPrice(s[1]) or (item and item.buy) or 0
		worth = worth + unit * s[2]
	end
	return worth
end

-- why: what changed when the route itself saw it (an item gone from the AH, a vendor sold out); nil for an option the
-- player changed.
function RUN.OptionChanged(why)
	local run = Run()
	if not run or InCombat() then return end
	PL.Replan(run, function(steps, plan)
		if Run() ~= run or InCombat() then return end
		local spare = Unused(run.steps, steps, run)
		if #spare == 0 or RUN.SpareWorth(spare) < RUN.SPARE_ASK then
			Apply(run, steps, plan)
			if why then Chat(("route worked out again: %s."):format(why)) end
			return
		end
		RUN.Confirm(run, steps, plan, spare, why)
	end)
end

function RUN.Confirm(run, steps, plan, spare, why)
	if not confirm then
		local f = CreateFrame("Frame", "SpookieUIPlannerConfirm", UIParent, "TooltipBackdropTemplate")
		f:SetSize(300, 210)
		f:SetFrameStrata("DIALOG")
		f:SetPoint("CENTER", 0, 120)
		f:EnableMouse(true)
		f.title = Font(f, "GameFontNormal", 14, C("NORMAL"), "CENTER")
		f.title:SetPoint("TOP", 0, -14)
		f.title:SetText("Change the route?")
		-- (why the route changes: up to two lines, never cut)
		f.what = Font(f, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "CENTER")
		f.what:SetPoint("TOP", 0, -36)
		f.what:SetWidth(268)
		if f.what.SetWordWrap then f.what:SetWordWrap(true) end
		if f.what.SetMaxLines then f.what:SetMaxLines(2) end
		f.head = Font(f, "GameFontNormalSmall", 11, C("NORMAL"))
		f.head:SetPoint("TOPLEFT", 16, -72)
		f.head:SetText("Already bought, no longer used")
		f.items = {}
		for i = 1, 3 do
			local row = CreateFrame("Frame", nil, f)
			row:SetSize(268, 18)
			row:SetPoint("TOPLEFT", 16, -(90 + (i - 1) * 20))
			row.icon = row:CreateTexture(nil, "ARTWORK")
			row.icon:SetSize(12, 12)
			row.icon:SetPoint("LEFT", 2, 0)
			row.name = Font(row, "GameFontHighlightSmall", 11, C("HIGHLIGHT"))
			row.name:SetPoint("LEFT", 18, 0)
			row.count = Font(row, "GameFontHighlightSmall", 11, C("HIGHLIGHT"), "RIGHT")
			row.count:SetPoint("RIGHT", -2, 0)
			f.items[i] = row
		end
		f.note = Font(f, "GameFontDisableSmall", 10, C("DISABLED"), "CENTER")
		f.note:SetPoint("BOTTOM", 0, 44)
		f.note:SetText("They stay in your bags.")
		-- Change route (primary, left) / Cancel: the house answer pair
		f.answers = ns.Widgets.Answers(f, { look = "panel", main = "Change route", other = "Cancel",
			onMain = Guard(function() f:Hide() if f.apply then f.apply() end end),
			onOther = Guard(function() f:Hide() end) })
		f.answers:SetPoint("BOTTOMLEFT", 16, 14)
		f.answers:SetSize(268, 22)
		confirm = f
	end
	local f = confirm
	local why0 = why and (why:sub(1, 1):upper() .. why:sub(2)) or nil
	f.what:SetText(why0 or ("%d steps now, %d in the new route"):format(#run.steps - (run.cur or 1) + 1, #steps))
	for i, row in ipairs(f.items) do
		local s = spare[i]
		if s then
			row:Show()
			row.icon:SetTexture(PL.ItemIcon(s[1]))
			row.name:SetText(ItemName(s[1]))
			row.count:SetText("x" .. s[2])
		else row:Hide() end
	end
	f.apply = function() Apply(run, steps, plan) end
	f:Show()
end

-- The module's refresh (login, setting change): a kept route asks to resume; the window's switch off hides it all.
P.Listen("refresh", function()
	PL = ns.Planner
	if not P.WindowOn() then
		RUN.Hide()
		Listen(false)
		return
	end
	if Run() and not RUN.Shown() and not RUN.asked then
		RUN.asked = true -- once a session: a settings change does not ask again
		C_Timer.After(2, Guard(function() if Run() and not RUN.Shown() and P.WindowOn() then RUN.Prompt() end end))
	end
end)
P.Listen("planner", function()
	if not Run() then RUN.Hide() end
end)
