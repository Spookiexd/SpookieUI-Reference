-- Professions > Recipes window > Waylaid Crates tab (docs/mockups/professions-recipes-v2.html, spec "Waylaid Crates
-- tab"; stills -crates, -crates-shop, -crates-sealed, -combat; research docs/research/wayline-crates.md). The same
-- skeleton as a profession: a plate at the top left, a grouped list, one detail plate on the right.
--   * The plate: Merchant's Favor (currency 3402, C_CurrencyInfo) with its icon and balance; a reputation bar 272 x 16
--     with "Durotar Supply · Friendly 1,250 / 3,000" centred on it (C_Reputation, faction 2587 Horde / 2586 Alliance;
--     the full name in its tooltip); under it which crate tiers drop at your level (mob levels from the research).
--   * The list: In your bags (fillable crates, the unread Waylaid Crate), Sealed (waiting to be handed in), Buy on the
--     Auction House (the crates that cost least per Favor all in: C.Buys), Merchant's Favor buys (the camp's goods from Data/WaylaidCrates.lua plus every item a camp vendor was seen selling for Favor:
--     Profit.lua's db.favorPrices). Rows look like items; the right column is Favor with its icon.
--   * A crate's detail: the fill calculator - each bundle with You have / To buy / Per Favor (Auction House unit prices
--     from our scans: S.AuctionPrice; a bundle without a price says "unknown"), the cheapest per Favor on the active
--     bar with a "Cheapest" chip; Fill crate (a secure item button of ours over it, out of combat only; greyed in
--     combat); then the Hand it in plate (the camp's turn-in NPC, the sealed crates waiting, the next buy, Guide me).
--   * A pattern bought with Favor: its recipe's detail (item, reagents, where) with Price / To go / Standing.
-- Unknown in the data (Artisan Favor, the Horde camp's exact spot, the blue crates) reads "unknown", never a guess.
-- Reads only: nothing is bought, used or handed in by addon code; Fill crate and Read label are the player's own
-- clicks on a SecureActionButtonTemplate (type item) laid over our button, parented to UIParent and placed by
-- coordinates (rulebook "Protected frames anchor only to frames", "Anchoring a protected frame restricts what it hangs
-- on"), hidden as the pointer leaves and at PLAYER_REGEN_DISABLED.
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local L = ns.RecipesList
local D = ns.RecipesDetail
local Guard = ns.Guard("waylaid crates")
local Plain, Call = P.Plain, P.Call

local C = {}
ns.RecipesCrates = C

local DOT = " \194\183 "
local GREY, LRED, GREEN, WHITE = D.GREY, D.LRED, D.GREEN, D.WHITE

local function Data() return ns.Data and ns.Data.WaylaidCrates end
local function Side() return ns.MySide and ns.MySide() or "H" end

--------------------------------------------------------------------------------
-- The live state
--------------------------------------------------------------------------------

-- The Favor icon as text ("|T...|t"), and Merchant's Favor in text: "45" + icon.
function C.FavorIcon()
	local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Call(C_CurrencyInfo.GetCurrencyInfo, Data().currency)
	local icon = type(info) == "table" and Plain(info.iconFileID, "number")
	return icon or 134400
end
function C.Favor(n, size)
	if n == nil then return GREY("unknown") end
	return ("%d|T%s:%d:%d:1:0|t"):format(n, tostring(C.FavorIcon()), size or 12, size or 12)
end

function C.Balance()
	local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Call(C_CurrencyInfo.GetCurrencyInfo, Data().currency)
	return type(info) == "table" and Plain(info.quantity, "number") or nil
end

local REACTION_NAME = { [6] = "Honored", [7] = "Revered", [8] = "Exalted" }
local function ReactionName(reaction)
	return Plain(_G["FACTION_STANDING_LABEL" .. tostring(reaction)], "string") or REACTION_NAME[reaction] or ("standing " .. tostring(reaction))
end

local function Thousands(n)
	if BreakUpLargeNumbers then
		local text = Plain(Call(BreakUpLargeNumbers, n), "string")
		if text then return text end
	end
	return tostring(n)
end

-- { name, short, reaction, label, cur, max } with the camp's faction, or nil (no answer: not met, or no API).
function C.Standing()
	local side = Side()
	local id = Data().faction[side]
	local data = C_Reputation and C_Reputation.GetFactionDataByID and Call(C_Reputation.GetFactionDataByID, id)
	if type(data) ~= "table" then return nil end
	local reaction = Plain(data.reaction, "number")
	local standing, lo, hi = Plain(data.currentStanding, "number"), Plain(data.currentReactionThreshold, "number"), Plain(data.nextReactionThreshold, "number")
	if not (reaction and standing and lo and hi) then return nil end
	return { name = Plain(data.name, "string") or Data().factionShort[side], short = Data().factionShort[side], reaction = reaction,
		label = ReactionName(reaction), cur = math.max(0, standing - lo), max = math.max(1, hi - lo) }
end

-- The tiers that drop at a level (a crate tier's mobs from a little under to a little over it).
function C.TiersAt(level)
	local out = {}
	for _, tier in ipairs(Data().tiers) do
		if level >= tier.lo - 3 and (tier.hi == nil or level <= tier.hi + 5) then out[#out + 1] = tier end
	end
	return out
end

-- Favor and copper for a turn-in: (favor, copper) or nil (unknown: Artisan).
function C.Pay(tier, green)
	local t = Data().tiers[tier]
	local pay = t and t.pay
	if not pay then return nil end
	if green then return pay[3], pay[4] end
	return pay[1], pay[2]
end

local function Count(id) return ns.Bags and ns.Bags.Count(id) or 0 end

-- The bundle calculator for a crate: { { id, n, have, buy, unit, worth, buyCost, per } }, the cheapest index, the
-- Favor. per = (crateCost + the bundle's worth - the coin the hand-in pays) / Favor, one formula with C.Buys (Waylaid
-- Crates v3): crateCost is the crate's Auction House price while it is still to be bought, else 0; your own reagents
-- count at their price. unit nil = no Auction House price in our scans (worth, buyCost and per nil: "unknown").
-- The fourth result: the cheapest bundle by its worth, for a crate whose Favor is unknown (Artisan: no per Favor).
function C.Bundles(crateID, prices, crateCost)
	local def = Data().crates[crateID]
	if not def then return {}, nil end
	local favor, coin = C.Pay(def[2], def[3])
	local extra = (crateCost or 0) - (coin or 0)
	local rows, best, cheap = {}, nil, nil
	for i, b in ipairs(def[4]) do
		local id, n = b[1], b[2]
		local have = math.min(n, (prices and prices.have or Count)(id))
		local unit = (prices and prices.ah or S.AuctionPrice)(id)
		local row = { id = id, n = n, have = have, buy = n - have, unit = unit }
		if unit then
			row.worth, row.buyCost = unit * n, unit * (n - have)
			if favor and favor > 0 then row.per = (row.worth + extra) / favor end
		end
		rows[i] = row
		if row.per and (not best or row.per < rows[best].per) then best = i end
		if row.worth and (not cheap or row.worth < rows[cheap].worth) then cheap = i end
	end
	return rows, best, favor, cheap
end

-- Crates to buy on the Auction House for Merchant's Favor (2026-10-15, the user: "..."). The crates of one kind are not bound (ItemSparse 1.60.1.70291
-- Bonding 0; the sealed ones are), so one bought there, filled with its cheapest bundle and handed in pays its Favor
-- and coin. Per Favor all in = (the crate's price + the cheapest bundle's worth - the coin the hand-in pays) / Favor,
-- bags left out (what it costs to buy it all). Only crates with a known Favor (not Artisan) and both prices in our
-- scans; cheapest first, the first BUY_ROWS. Each: { id, def, crate, fill, fillID, fillN, favor, coin, per, total
-- (the crate and the bundle: the gold to buy it all), req }.
local BUY_ROWS = 8
local function TierReq(def) local tierNo = def[2] local tier = Data().tiers[tierNo] return tier and tier.req end
C.BUY_ROWS = BUY_ROWS
function C.Buys(prices)
	local d = Data()
	local ah = prices and prices.ah or S.AuctionPrice
	local none = function() return 0 end
	local out = {}
	for id, def in pairs(d.crates) do
		local favor, coin = C.Pay(def[2], def[3])
		local crate = favor and favor > 0 and ah(id) or nil
		if crate then
			local rows, best = C.Bundles(id, { ah = ah, have = none }, crate)
			local b = best and rows[best]
			if b then
				out[#out + 1] = { id = id, def = def, crate = crate, fill = b.worth, fillID = b.id, fillN = b.n, favor = favor, coin = coin or 0,
					per = b.per, total = crate + b.worth, req = TierReq(def) }
			end
		end
	end
	table.sort(out, function(a, b) if a.per ~= b.per then return a.per < b.per end return a.id < b.id end)
	for i = #out, BUY_ROWS + 1, -1 do out[i] = nil end
	return out
end

-- Per Favor in words: money, or "profit" when the coin back covers it all.
function C.PerText(per)
	if per <= 0 then return GREEN("profit") end
	return P.CoinShort(per)
end

-- What the character holds and can buy: crates (fillable, by item), the unread generic crate, sealed crates.
function C.Model()
	local d = Data()
	local m = { side = Side(), favor = C.Balance(), standing = C.Standing(), crates = {}, sealed = {}, shop = {}, buys = C.Buys() }
	for id, def in pairs(d.crates) do
		local n = Count(id)
		if n > 0 then m.crates[#m.crates + 1] = { id = id, def = def, count = n } end
	end
	table.sort(m.crates, function(a, b) if a.def[2] ~= b.def[2] then return a.def[2] < b.def[2] end return a.id < b.id end)
	m.unread = Count(d.generic)
	for id, def in pairs(d.sealed) do
		local n = Count(id)
		if n > 0 then m.sealed[#m.sealed + 1] = { id = id, tier = def[1], green = def[2], count = n, favor = C.Pay(def[1], def[2]) } end
	end
	table.sort(m.sealed, function(a, b) return a.id < b.id end)
	m.waiting, m.waitingFavor = 0, 0
	for _, s in ipairs(m.sealed) do
		m.waiting = m.waiting + s.count
		if s.favor and m.waitingFavor then m.waitingFavor = m.waitingFavor + s.favor * s.count else m.waitingFavor = nil end
	end
	-- The patterns your camp sells for Favor in each of your professions that you have not learned (the data's F sources,
	-- 2026-10-13: the user saw none of them here - Brawler's Leather Hood, 30 Favor - and the shop below only held what a
	-- vendor had been seen selling). By the skill they need, then the price.
	local seen = {}
	m.patterns = {}
	for _, prof in ipairs(P.MyProfessions()) do
		local rows = {}
		for _, recipe in ipairs(P.Recipes(prof.line)) do
			if recipe.recipeItem and not P.IsLearned(recipe) then
				local best
				for _, source in ipairs(recipe.sources) do
					if source.kind == "vendor" and (source.favor or 0) > 0 then
						local npc = P.Npc(source.npc)
						if npc and (npc.side == m.side or npc.side == "N") and (not best or source.favor < best.favor) then best = source end
					end
				end
				if best then
					rows[#rows + 1] = { id = recipe.recipeItem, favor = best.favor, vendor = best.npc, skill = recipe.req, line = prof.line, mySkill = prof.skill }
					seen[recipe.recipeItem] = true
				end
			end
		end
		table.sort(rows, function(a, b)
			if a.skill ~= b.skill then return a.skill < b.skill end
			if a.favor ~= b.favor then return a.favor < b.favor end
			return a.id < b.id
		end)
		if #rows > 0 then m.patterns[#m.patterns + 1] = { line = prof.line, rows = rows } end
	end
	-- The camp's goods, then every item seen sold for Favor (a pattern, a title...), cheapest first.
	for _, row in ipairs(d.shop[m.side] or {}) do
		m.shop[#m.shop + 1] = { id = row[1], favor = row[2], rep = row[3], level = row[4], sub = row[5] }
		seen[row[1]] = true
	end
	local db = P.DB()
	for id, price in pairs(db and type(db.favorPrices) == "table" and db.favorPrices or {}) do
		if not seen[id] and type(price) == "table" and type(price[1]) == "number" then
			m.shop[#m.shop + 1] = { id = id, favor = price[1], vendor = price[2], learned = true }
		end
	end
	table.sort(m.shop, function(a, b) if a.favor ~= b.favor then return a.favor < b.favor end return a.id < b.id end)
	return m
end

-- A shop row's state: can you buy it now? (false and the reason).
function C.CanBuy(m, row)
	if m.favor == nil then return false, "balance unknown" end
	if row.rep and (not m.standing or m.standing.reaction < row.rep) then return false, "standing" end
	if row.level and P.Level() < row.level then return false, "level" end
	return m.favor >= row.favor, m.favor >= row.favor and nil or "favor"
end

-- The recipe a pattern teaches (the data's recipe item), or nil.
local recipeOfItem
function C.RecipeOf(itemID)
	if not recipeOfItem then
		recipeOfItem = {}
		local data = P.Data()
		for line in pairs(data and data.recipes or {}) do
			for _, recipe in ipairs(P.Recipes(line)) do
				if recipe.recipeItem then recipeOfItem[recipe.recipeItem] = recipe end
			end
		end
	end
	return recipeOfItem[itemID]
end
function C.Forget() recipeOfItem = nil end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

function C.Elements(m, folded)
	local out = {}
	local function Group(key, title, rows)
		local isFolded = folded[key] == true
		out[#out + 1] = { key = "h:" .. key, kind = "header", title = title, count = #rows, group = key, folded = isFolded }
		if not isFolded then for _, e in ipairs(rows) do e.group = key out[#out + 1] = e end end
	end
	local bags = {}
	for _, c in ipairs(m.crates) do bags[#bags + 1] = { key = "c:" .. c.id, kind = "item", crate = c } end
	if m.unread > 0 then bags[#bags + 1] = { key = "c:unread", kind = "item", unread = m.unread } end
	Group("bags", "In your bags", bags)
	if #bags == 0 and not folded.bags then
		out[#out + 1] = { key = "n:bags", kind = "note", text = "No crates: they drop from mobs, rarely",
			tip = "Waylaid Crates are rare drops from ordinary mobs (Wowhead: about one in 8,000 to 75,000 kills by tier). Read the label of a Waylaid Crate to see what it takes." }
	end
	if #m.sealed > 0 then
		local rows = {}
		for _, s in ipairs(m.sealed) do rows[#rows + 1] = { key = "s:" .. s.id, kind = "item", sealed = s } end
		Group("sealed", "Sealed", rows)
	end
	local buys = {}
	for _, b in ipairs(m.buys or {}) do buys[#buys + 1] = { key = "a:" .. b.id, kind = "item", buy = b } end
	local buysAt = #out + 1
	Group("ah", "Auction House", buys)
	out[buysAt].range = "per Favor"
	out[buysAt].tip = "Crates sell on the Auction House (only sealed crates are bound). Cheapest per Favor first: the crate, its cheapest bundle, minus the coin the hand-in pays, at your latest scan's prices."
	if #buys == 0 and not folded.ah then
		out[#out + 1] = { key = "n:ah", kind = "note", text = "Scan the Auction House to price the crates", group = "ah",
			tip = "A crate shows here once our scans have a price for it and for one of its bundles." }
	end
	local shop = {}
	for _, row in ipairs(m.shop) do shop[#shop + 1] = { key = "b:" .. row.id, kind = "item", shop = row } end
	Group("shop", "Merchant's Favor buys", shop)
	-- Your professions' patterns sold for Favor, one group each (the camp's vendor per profession).
	for _, p in ipairs(m.patterns or {}) do
		local info = P.LineInfo(p.line)
		local rows = {}
		for _, row in ipairs(p.rows) do rows[#rows + 1] = { key = "p:" .. row.id, kind = "item", shop = row } end
		Group("p" .. p.line, (info and info.name or "Profession") .. " patterns", rows)
	end
	return out
end

-- Names and quality of items the professions data does not hold (the pet, the mount, crates, Favor goods): asked of
-- the client once; the window redraws once when it answers (RecipesDetail.lua D.Wait).
local loadAsked = {}
local function AskLoad(id)
	if loadAsked[id] or not (C_Item and C_Item.RequestLoadItemDataByID) then return end
	loadAsked[id] = true
	Call(C_Item.RequestLoadItemDataByID, id)
	D.Wait(id)
end
local function ItemName(id)
	local item = P.Item(id)
	if item and item.name then return item.name end
	local name = C_Item and C_Item.GetItemNameByID and Plain(Call(C_Item.GetItemNameByID, id), "string")
	if name then return name end
	AskLoad(id)
	return S.UNKNOWN_ITEM -- until the client answers (the redraw follows); never the raw ID (the user, 2026-10-14)
end
C.ItemName = ItemName
local function ItemQuality(id)
	local q = C_Item and C_Item.GetItemQualityByID and Plain(Call(C_Item.GetItemQualityByID, id), "number")
	if q then return q end
	local item = P.Item(id)
	if item and item.quality then return item.quality end
	AskLoad(id)
	return 1
end
C.ItemQuality = ItemQuality

-- A pattern's slot ("Head"), from the crafted item's inventory type; nil when unknown.
local function SlotName(recipe)
	if not (recipe and recipe.item and C_Item and C_Item.GetItemInfoInstant) then return nil end
	local equipLoc = Plain(select(4, Call(C_Item.GetItemInfoInstant, recipe.item)), "string")
	local name = equipLoc and equipLoc ~= "" and Plain(_G[equipLoc], "string")
	return name and name ~= "" and name or nil
end

-- The list rows (Waylaid Crates v3; report 20261015-134932: "..."): one short fact under the name, one value at the right, compact money (P.CoinShort).
--   In your bags: "Ready · 20 Wool Cloth" (a bundle held in full) or "Buy 6 Medium Leather"; the Favor it pays.
--   Auction House: "Pays 15 [Favor] · 1g 4s total" (the user, 2026-10-15: the crate and its cheapest bundle together),
--     a level you lack in front; per Favor at the right (the group's header names the column).
--   Favor buys: a short kind, then the first need you do not meet; patterns: "Head · skill 125".
function C.InitRow(row, e, m)
	local name, sub, right, quality, icon, count = "", "", "", 1, 134400, nil
	local rightColor = P.COLOR.HIGHLIGHT
	if e.crate then
		local c = e.crate
		icon, quality, name = D.ItemIcon(c.id), c.def[3] and 2 or 1, c.def[1]
		local rows, best, _, cheap = C.Bundles(c.id)
		best = best or cheap
		local full
		if best and rows[best].have >= rows[best].n then full = rows[best] end
		for _, r in ipairs(rows) do if not full and r.have >= r.n then full = r end end
		if full then sub = GREEN("Ready") .. DOT .. ("%d %s"):format(full.n, ItemName(full.id))
		elseif best then sub = ("Buy %d %s"):format(rows[best].buy, ItemName(rows[best].id))
		else sub = "No Auction House prices yet" end
		right = C.Favor(C.Pay(c.def[2], c.def[3]), 11)
		count = c.count > 1 and c.count or nil
	elseif e.buy then
		local b = e.buy
		icon, quality, name = D.ItemIcon(b.id), b.def[3] and 2 or 1, b.def[1]
		sub = "Pays " .. C.Favor(b.favor, 11) .. DOT .. P.CoinShort(b.total) .. " total"
		if b.req and P.Level() < b.req then sub = LRED("Level " .. b.req) .. DOT .. sub end
		right = C.PerText(b.per)
	elseif e.unread then
		icon, quality, name = D.ItemIcon(Data().generic), 2, "Waylaid Crate"
		sub = "Read the label first"
		count = e.unread > 1 and e.unread or nil
	elseif e.sealed then
		local s = e.sealed
		icon, quality, name = D.ItemIcon(s.id), ItemQuality(s.id), ItemName(s.id)
		sub = "Hand in to " .. (Data().camps[m.side] and Data().camps[m.side].name or "the camp")
		right = C.Favor(s.favor and s.favor * s.count, 11)
		count = s.count
	elseif e.shop then
		local s = e.shop
		icon, quality, name = D.ItemIcon(s.id), ItemQuality(s.id), ItemName(s.id)
		local recipe = C.RecipeOf(s.id)
		if recipe then
			-- The group's title names the profession: the slot and the skill it needs, red while yours is lower.
			sub = SlotName(recipe) or "Pattern"
			if s.skill then
				local words = "skill " .. s.skill
				sub = sub .. DOT .. ((not s.mySkill or s.mySkill >= s.skill) and words or LRED(words))
			end
		else
			sub = s.sub or (s.learned and "Sold for Favor" or "")
		end
		-- Only the first need you do not meet.
		if s.rep and not (m.standing and m.standing.reaction >= s.rep) then sub = sub .. DOT .. LRED(ReactionName(s.rep))
		elseif s.level and P.Level() < s.level then sub = sub .. DOT .. LRED("Level " .. s.level) end
		right = C.Favor(s.favor, 11)
		if not C.CanBuy(m, s) then rightColor = P.COLOR.DISABLED end
	end
	row.btn:Set({ icon = icon, quality = quality, count = count })
	row.name:SetText(name)
	local qc = P.QualityColor(quality)
	row.name:SetTextColor(qc[1], qc[2], qc[3])
	row.sub:SetText(sub)
	row.right:SetText(right)
	row.right:SetTextColor(rightColor[1], rightColor[2], rightColor[3])
end

--------------------------------------------------------------------------------
-- Secure item use (Fill crate, Read label): a layer of ours over our button, out of combat
--------------------------------------------------------------------------------

local useLayer
local function HideUse()
	if useLayer and useLayer:IsShown() and not InCombatLockdown() then useLayer:Hide() end
end
C.HideUse = HideUse

local function UseLayer()
	if useLayer then return useLayer end
	if InCombatLockdown() then return nil end
	useLayer = CreateFrame("Button", "SpookieUIRecipesUse", UIParent, "SecureActionButtonTemplate")
	useLayer:RegisterForClicks("AnyUp", "AnyDown") -- rulebook: a secure button acts on exactly one of the two
	useLayer:SetFrameStrata("FULLSCREEN_DIALOG")
	useLayer:Hide()
	useLayer:SetScript("OnEnter", function(self)
		local owner = self.owner
		local enter = owner and owner:GetScript("OnEnter") -- own frame: the layer's owners are our buttons
		if enter then enter(owner) end
	end)
	useLayer:SetScript("OnLeave", function(self)
		local owner = self.owner
		local leave = owner and owner:GetScript("OnLeave") -- own frame
		HideUse()
		if leave then leave(owner) end
	end)
	-- Hidden after the press the secure click acted on (ActionButtonUseKeyDown on: the press, else the release; rulebook
	-- "Secure action buttons must register for clicks up AND down", UI/Widgets.lua's layer the same way).
	useLayer:SetScript("PostClick", function(_, button, down)
		local actsDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")
		if button == "LeftButton" and (down and true or false) ~= (actsDown and true or false) then return end
		if button ~= "LeftButton" and down then return end
		HideUse()
	end)
	-- Combat's start only matters while the layer is up (plan 2026-10-12 Task 29: nothing listens while it is hidden).
	useLayer:HookScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	useLayer:HookScript("OnHide", function(self) self:UnregisterEvent("PLAYER_REGEN_DISABLED") end)
	useLayer:SetScript("OnEvent", function(self) if self:IsShown() then self:Hide() end end)
	return useLayer
end
function C.UseLayerFrame() return useLayer end

-- owner: a button of ours; its .useItem is the item to use (nil: no layer).
function C.AttachUse(owner)
	owner:HookScript("OnEnter", function(self)
		if InCombatLockdown() or not self.useItem or not self:IsEnabled() then return end
		local left, bottom, width, height = self:GetRect()
		left, bottom, width, height = Plain(left, "number"), Plain(bottom, "number"), Plain(width, "number"), Plain(height, "number")
		if not (left and bottom and width and height) then return end
		local layer = UseLayer()
		if not layer then return end
		local k = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
		layer:ClearAllPoints()
		layer:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * k, bottom * k)
		layer:SetSize(math.max(1, width * k), math.max(1, height * k))
		layer:SetAttribute("type1", "item")
		layer:SetAttribute("item1", "item:" .. self.useItem)
		layer.owner = self
		layer:Show()
	end)
	-- The layer goes with its owner (a tab switch, the window closing): never left over the screen.
	owner:HookScript("OnHide", function(self) if useLayer and useLayer.owner == self then HideUse() end end)
	owner:SetScript("OnClick", Guard(function() ns.Print("Waylaid Crates: use it out of combat.") end))
end

--------------------------------------------------------------------------------
-- The detail
--------------------------------------------------------------------------------

local LIGHT_RED = { 1, 0.451, 0.4 } -- LRED's colour as a table (a count on an icon)

-- An item's tooltip with our lines under it. An item the client has not loaded shows its name alone: the item tooltip
-- would rebuild when the data arrives and drop the lines added after it (review 2026-10-15).
local function ItemTip(owner, id, name)
	if owner then GameTooltip:SetOwner(owner, "ANCHOR_RIGHT") end -- nil: the caller placed it
	local cached = not (C_Item and C_Item.IsItemDataCachedByID) or Plain(Call(C_Item.IsItemDataCachedByID, id), "boolean")
	if cached then GameTooltip:SetItemByID(id) else GameTooltip:SetText(name or ItemName(id), 1, 1, 1) end
end
C.ItemTip = ItemTip

-- A bundle's tooltip (the recommended one and the others): what you hold, what the rest costs, per Favor.
local function BundleTip(self)
	local b = self.bundle
	if not b then return end
	ItemTip(self, b.id)
	GameTooltip:AddLine(" ")
	GameTooltip:AddDoubleLine("You have", ("%d of %d"):format(b.have, b.n), 1, 1, 1, 1, 1, 1)
	if b.buy > 0 then GameTooltip:AddDoubleLine("Buy " .. b.buy, b.buyCost and P.CoinShort(b.buyCost) or GREY("no price"), 1, 1, 1, 1, 1, 1) end
	if (self.crateCost or 0) > 0 then GameTooltip:AddDoubleLine("Crate", P.CoinShort(self.crateCost), 1, 1, 1, 1, 1, 1) end
	if (self.coin or 0) > 0 then GameTooltip:AddDoubleLine("Coin back", P.CoinShort(-self.coin), 1, 1, 1, 1, 1, 1) end
	local G = P.COLOR.GREEN
	GameTooltip:AddDoubleLine(self.favor and ("Per Favor (%d)"):format(self.favor) or "Per Favor", b.per and C.PerText(b.per) or GREY("unknown"), G[1], G[2], G[3], 1, 1, 1)
	GameTooltip:Show()
end
local function TipLeave(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end

local OTHER_ROWS, ROW_H, HAVE_RIGHT, COL_W = 5, 22, 262, 60

-- The crate parts (Waylaid Crates v3, docs/mockups/waylaid-crates-v3.html; report 20261015-135002: "..."): Fill it with (the recommended bundle as a reagent slot, "cheapest per
-- Favor" at the title row's right as the reason, never a highlight; Fill crate with what the game takes), Other bundles
-- (the rest in the same per Favor column), the Favor facts of a buy.
local function Parts(d)
	if d.extraParts then return d.extraParts end
	local parts = {}
	-- One host for the crate parts: the detail's "extra" section (it cross-fades like the others).
	d.extra = CreateFrame("Frame", nil, d)
	d.extra:SetAllPoints()
	local g = CreateFrame("Frame", nil, d.extra)
	g:SetSize(D.INNER, 90)
	g.title = D.Title(g, "Fill it with")
	g.caption = D.Font(g, "GameFontDisableSmall", D.INNER - 140, 2, 140, "RIGHT")
	local rec = CreateFrame("Frame", nil, g)
	rec:SetSize(D.INNER, 34)
	rec:SetPoint("TOPLEFT", 0, -20)
	rec.icon = L.ItemButton(rec, 28)
	rec.icon:SetPoint("TOPLEFT", 4, -3)
	rec.name = D.Font(rec, "GameFontHighlight", 40, 4, D.INNER - 40 - COL_W - 8)
	rec.name.cutWithTip = true
	rec.sub = D.Font(rec, "GameFontDisableSmall", 40, 20, D.INNER - 40 - COL_W - 8)
	rec.per = D.Font(rec, "GameFontHighlight", D.INNER - COL_W, 11, COL_W, "RIGHT")
	rec:EnableMouse(true)
	rec:SetScript("OnEnter", Guard(BundleTip))
	rec:SetScript("OnLeave", TipLeave)
	g.rec = rec
	g.use = D.Button(g, "Fill crate", 120)
	-- The tooltip is the button's own script; AttachUse hooks the layer onto it (the layer replays it while over it).
	g.use:SetScript("OnLeave", TipLeave)
	g.use:SetScript("OnEnter", Guard(function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self:GetText() or "", 1, 1, 1)
		GameTooltip:AddLine(self:IsEnabled() and "Uses the crate: the game takes one bundle you hold." or (self.why or "After combat."), nil, nil, nil, true)
		GameTooltip:Show()
	end))
	C.AttachUse(g.use)
	g.hint = D.Font(g, "GameFontDisableSmall", 130, 0, D.INNER - 130)
	g.hint.cutWithTip = true
	parts.fill = g
	-- Other bundles: icon 18, "40 Silk Cloth", You have (right edge 262), per Favor (right edge 345).
	local o = CreateFrame("Frame", nil, d.extra)
	o:SetSize(D.INNER, 20 + OTHER_ROWS * ROW_H)
	o.title = D.Title(o, "Other bundles", HAVE_RIGHT - 50 - 8)
	o.haveCap = D.Font(o, "GameFontDisableSmall", HAVE_RIGHT - COL_W, 2, COL_W, "RIGHT")
	o.haveCap:SetText("You have")
	o.perCap = D.Font(o, "GameFontDisableSmall", D.INNER - COL_W, 2, COL_W, "RIGHT")
	o.perCap:SetText("per Favor")
	o.rows = {}
	for i = 1, OTHER_ROWS do
		local r = CreateFrame("Frame", nil, o)
		r:SetSize(D.INNER, ROW_H)
		r:SetPoint("TOPLEFT", 0, -(20 + (i - 1) * ROW_H))
		r.hover = r:CreateTexture(nil, "BACKGROUND")
		r.hover:SetPoint("TOPLEFT", -4, 0)
		r.hover:SetPoint("BOTTOMRIGHT", 4, 0)
		L.SetAtlasOr(r.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
		r.hover:SetAlpha(0.45)
		r.hover:Hide()
		r.icon = L.ItemButton(r, 18)
		r.icon:SetPoint("TOPLEFT", 0, -2)
		r.name = D.Font(r, "GameFontHighlightSmall", 26, 5, HAVE_RIGHT - COL_W - 26 - 4)
		r.name.cutWithTip = true
		r.have = D.Font(r, "GameFontHighlightSmall", HAVE_RIGHT - COL_W, 5, COL_W, "RIGHT")
		r.per = D.Font(r, "GameFontHighlightSmall", D.INNER - COL_W, 5, COL_W, "RIGHT")
		r:EnableMouse(true)
		r:SetScript("OnEnter", Guard(function(self) self.hover:Show() BundleTip(self) end))
		r:SetScript("OnLeave", function(self) self.hover:Hide() TipLeave(self) end)
		o.rows[i] = r
	end
	parts.others = o
	-- Favor facts: Price, To go, Standing.
	local f = CreateFrame("Frame", nil, d.extra)
	f:SetSize(D.INNER, 60)
	f.labels, f.values = {}, {}
	for i = 1, 3 do
		f.labels[i] = D.Font(f, "GameFontNormal", 0, (i - 1) * 20 + 2)
		f.values[i] = D.Font(f, "GameFontHighlightSmall2", 60, (i - 1) * 20 + 3, 280)
	end
	parts.favorFacts = f
	d.extraParts = parts
	return parts
end

-- Favor needed after the balance, in crates of the tiers that drop at your level: "2 Journeyman crates or 3 Apprentice".
function C.ToGo(short, level)
	if short <= 0 then return GREEN("Enough Favor") end
	local words = {}
	for _, tier in ipairs(C.TiersAt(level)) do
		local favor = tier.pay and tier.pay[1]
		if favor then words[#words + 1] = ("%d %s"):format(math.ceil(short / favor), tier.name) end
	end
	if #words == 0 then return ("%d more Favor"):format(short) end
	return ("%s crates"):format(words[1]) .. (words[2] and GREY(" or " .. words[2]) or "") .. GREY(DOT .. short .. " Favor")
end

local function PaintFavorFacts(d, y, m, s)
	local f = Parts(d).favorFacts
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", D.PAD, -y)
	local lines = {}
	local balance = m.favor
	local standingOk = not s.rep or (m.standing and m.standing.reaction >= s.rep)
	lines[#lines + 1] = { "Price", (balance and balance >= s.favor and WHITE(C.Favor(s.favor)) or LRED(C.Favor(s.favor))) .. GREY(DOT .. "you have " .. (balance and tostring(balance) or "unknown")) }
	local toGo = balance and C.ToGo(s.favor - balance, P.Level()) or GREY("unknown")
	if balance and balance >= s.favor and not standingOk then toGo = WHITE("Enough Favor") .. GREY(DOT .. "the standing is missing") end
	lines[#lines + 1] = { "To go", toGo }
	if s.rep then
		local text = standingOk and WHITE(ReactionName(s.rep)) or LRED(ReactionName(s.rep))
		lines[#lines + 1] = { "Standing", text .. GREY(DOT .. "you are " .. (m.standing and m.standing.label or "unknown")) }
	elseif s.level then
		lines[#lines + 1] = { "Level", (P.Level() >= s.level and WHITE or LRED)(tostring(s.level)) .. GREY(DOT .. "you are " .. P.Level()) }
	end
	for i = 1, 3 do
		f.labels[i]:SetText(lines[i] and lines[i][1] or "")
		f.values[i]:SetText(lines[i] and lines[i][2] or "")
	end
	f:Show()
	d.extra:Show()
	d.sig.extra = "ff" .. s.id .. ":" .. tostring(balance)
	return y + #lines * 20 + 8
end

-- Fill it with and Other bundles at y, for a crate (crateCost: its Auction House price while it is still to be bought,
-- else 0). Returns where the next part starts.
local function PaintFill(d, y, crateID, crateCost)
	local parts = Parts(d)
	local g, o = parts.fill, parts.others
	local def = Data().crates[crateID]
	local _, coin = C.Pay(def[2], def[3])
	local rows, best, favor, cheap = C.Bundles(crateID, nil, crateCost)
	-- Favor unknown (Artisan): the cheapest bundle by its worth is still the one to buy.
	if not favor then best = cheap end
	local held = Count(crateID) > 0
	local req = TierReq(def)
	local low = req and P.Level() < req
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	g.title:SetText("Fill it with")
	g.title:Show() g.title.rule:Show()
	g.caption:SetText(not favor and "Favor unknown" or (best and "cheapest per Favor" or ""))
	g.caption:Show()
	local captionW = Plain(g.caption:GetStringWidth(), "number") or 100
	g.title.rule:SetPoint("RIGHT", g, "TOPLEFT", D.INNER - (captionW > 0 and (captionW + 8) or 0), -7)
	local rec, by = g.rec, 22
	if best then
		local b = rows[best]
		rec.bundle, rec.favor, rec.coin, rec.crateCost = b, favor, coin, crateCost
		rec.icon:Set({ icon = D.ItemIcon(b.id), quality = ItemQuality(b.id), dim = b.have == 0, count = b.have .. "/" .. b.n,
			countColor = b.have < b.n and LIGHT_RED or nil })
		rec.name:SetText(("%d %s"):format(b.n, ItemName(b.id)))
		rec.sub:SetText(b.buy > 0 and (("Buy %d for "):format(b.buy) .. (b.buyCost and WHITE(P.CoinShort(b.buyCost)) or "unknown")) or GREEN("In your bags"))
		rec.per:SetText(b.per and C.PerText(b.per) or GREY("unknown"))
		rec:Show()
		by = 20 + 34 + 8
	else
		rec.bundle = nil
		rec:Hide()
	end
	-- The button row: Fill crate and what the game will take; no button while the crate is not in your bags.
	local full = {}
	for _, r in ipairs(rows) do if r.have >= r.n then full[#full + 1] = r end end
	g.use.useItem = crateID
	g.use:SetText("Fill crate")
	g.use:ClearAllPoints()
	g.use:SetPoint("TOPLEFT", 0, -by)
	g.hint:ClearAllPoints()
	local hint
	if held then
		g.use:Show()
		g.use.why = low and ("Needs level " .. req .. ".") or (#full > 0 and "After combat." or "No bundle in your bags in full yet.")
		g.use:SetEnabled(#full > 0 and not low and not InCombatLockdown())
		if #full == 1 then hint = ("Uses your %d %s"):format(full[1].n, ItemName(full[1].id))
		elseif #full > 1 then hint = "Uses one bundle you hold in full"
		elseif best then hint = ("Buy %d %s first"):format(rows[best].buy, ItemName(rows[best].id))
		else hint = "Scan the Auction House to price the bundles" end
		g.hint:SetPoint("TOPLEFT", 130, -(by + 5))
		g.hint:SetWidth(D.INNER - 130)
	else
		g.use:Hide()
		if not best then hint = "Scan the Auction House to price the bundles"
		elseif rows[best].buy > 0 then hint = ("Buy the crate and %d %s, then fill it"):format(rows[best].buy, ItemName(rows[best].id))
		else hint = "Buy the crate, then fill it" end
		g.hint:SetPoint("TOPLEFT", 0, -(by + 5))
		g.hint:SetWidth(D.INNER) -- no button beside it: the whole width
	end
	g.hint:SetText(hint)
	g:SetHeight(by + 22)
	g:Show()
	local bottom = y + by + 22
	-- Other bundles (every bundle when none is priced).
	local list = {}
	for i, r in ipairs(rows) do if i ~= best then list[#list + 1] = r end end
	if #list > 0 then
		o:ClearAllPoints()
		o:SetPoint("TOPLEFT", D.PAD, -(bottom + 10))
		o.title:SetText(best and "Other bundles" or "Bundles")
		o.perCap:SetText(favor and "per Favor" or "")
		for i, r in ipairs(o.rows) do
			local b = list[i]
			r:SetShown(b ~= nil)
			r.hover:Hide()
			if b then
				r.bundle, r.favor, r.coin, r.crateCost = b, favor, coin, crateCost
				r.icon:Set({ icon = D.ItemIcon(b.id), quality = ItemQuality(b.id) })
				r.name:SetText(("%d %s"):format(b.n, ItemName(b.id)))
				r.have:SetText(("%d/%d"):format(b.have, b.n))
				local hc = b.have >= b.n and P.COLOR.GREEN or P.COLOR.HIGHLIGHT
				r.have:SetTextColor(hc[1], hc[2], hc[3])
				r.per:SetText(b.per and C.PerText(b.per) or GREY(favor and "no price" or "unknown"))
			end
		end
		o:SetHeight(20 + #list * ROW_H)
		o:Show()
		bottom = bottom + 10 + 20 + #list * ROW_H
	else
		o:Hide()
	end
	d.extra:Show()
	d.sig.extra = "f" .. crateID .. (held and "h" or "")
	return bottom
end

-- The unread crate: Read label at the block's left edge, like Fill crate.
local function PaintReadLabel(d, y, count)
	local g = Parts(d).fill
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	g.title:Hide() g.title.rule:Hide()
	g.caption:Hide()
	g.rec:Hide()
	g.use:ClearAllPoints()
	g.use:SetPoint("TOPLEFT", 0, 0)
	g.use.useItem = Data().generic
	g.use.why = nil
	g.use:SetText("Read label")
	g.use:SetEnabled(not InCombatLockdown())
	g.use:Show()
	g.hint:ClearAllPoints()
	g.hint:SetPoint("TOPLEFT", 130, -5)
	g.hint:SetWidth(D.INNER - 130)
	g.hint:SetText(count > 1 and (count .. " in your bags") or "")
	g:SetHeight(30)
	g:Show()
	d.extra:Show()
	d.sig.extra = "u"
	return y + 40
end

-- The camp's turn-in plate (Hand it in) at y. The zone is on the nameplate; "approximate" is Guide me's tooltip.
local function PaintHandIn(d, y, m, ctx)
	local camp = Data().camps[m.side]
	local npc = camp and { id = camp.npc, name = camp.name, zone = camp.zone }
	local next
	for _, row in ipairs(m.shop) do if not C.CanBuy(m, row) then next = row break end end
	local where = camp and (camp.where:gsub("^%l", string.upper)) or GREY("unknown")
	local waiting = m.waiting > 0 and (WHITE(tostring(m.waiting)) .. (m.waiting == 1 and " sealed crate" or " sealed crates") .. DOT .. C.Favor(m.waitingFavor)) or GREY("None yet")
	local nextText = next and (ItemName(next.id) .. DOT .. C.Favor(next.favor)) or GREY("Nothing out of reach")
	D.PaintPlate(d, y, {
		title = "Hand it in", card = D.CardAtlas({ name = "Leatherworking" }), npc = npc,
		nameplate = camp and { name = camp.name, sub = "Crate turn-in" .. DOT .. camp.zone } or { name = "unknown", sub = "" },
		lines = { { "Camp", where }, { "Waiting", waiting }, { "Next buy", nextText } },
		guidable = camp ~= nil and ns.Nav ~= nil, why = camp and nil or "The camp is not known for your side.",
		guideNote = camp and camp.approx and "The camp's spot is approximate" or nil,
		onGuide = function() C.GuideCamp() end, sig = "handin:" .. m.waiting,
	}, ctx.animate)
end

function C.GuideCamp()
	local camp = Data().camps[Side()]
	if not (camp and ns.Nav and ns.Nav.GuideTo) then return false end
	return S.DetourStarted(ns.Nav.GuideTo({ mapID = camp.mapID, x = camp.x, y = camp.y, title = camp.name, note = "Crate turn-in" },
		{ who = "guide", kind = "profGuide", name = camp.name, why = camp.zone .. (camp.approx and ", the camp's spot is approximate" or "") }))
end

-- "Pays 10 [Favor] and 5s" (or Favor unknown).
local function PaysText(def)
	local favor, coin = C.Pay(def[2], def[3])
	if not favor then return GREY("Favor unknown") end
	return "Pays " .. C.Favor(favor) .. ((coin or 0) > 0 and (" and " .. P.CoinShort(coin)) or "")
end

-- Paints element e on detail d. ctx: { animate, recipeDetail = fn(d, recipe, opts) (the window's recipe stack) }.
function C.PaintDetail(d, e, m, ctx)
	D.Clear(d)
	local parts = Parts(d)
	for _, part in pairs(parts) do part:Hide() end
	if e.crate then
		local c = e.crate
		local tierNo = c.def[2]
		local tier = Data().tiers[tierNo]
		D.PaintHead(d, { icon = D.ItemIcon(c.id), quality = c.def[3] and 2 or 1, name = ItemName(c.id), itemID = c.id, count = c.count > 1 and c.count or nil,
			lines = { PaysText(c.def), GREY(tier.name .. " crate" .. DOT .. "mobs level " .. tier.lo .. (tier.hi and ("-" .. tier.hi) or "+")) }, sig = "c" .. c.id })
		local y = PaintFill(d, D.REAGENTS_Y, c.id, 0)
		PaintHandIn(d, math.max(y + 8, 270), m, ctx)
	elseif e.buy then
		local b = e.buy
		local held = Count(b.id)
		local lack = b.req and P.Level() < b.req and LRED(DOT .. "level " .. b.req) or ""
		D.PaintHead(d, { icon = D.ItemIcon(b.id), quality = b.def[3] and 2 or 1, name = ItemName(b.id), itemID = b.id, count = held > 1 and held or nil,
			lines = { PaysText(b.def), P.CoinShort(b.crate) .. " on the Auction House" .. GREY(DOT .. (held > 0 and (held .. " in your bags") or "none in your bags")) .. lack }, sig = "a" .. b.id })
		local y = PaintFill(d, D.REAGENTS_Y, b.id, held > 0 and 0 or b.crate)
		PaintHandIn(d, math.max(y + 8, 270), m, ctx)
	elseif e.unread then
		D.PaintHead(d, { icon = D.ItemIcon(Data().generic), quality = 2, name = "Waylaid Crate", itemID = Data().generic, count = e.unread > 1 and e.unread or nil,
			lines = { "Use it to read its label: it becomes a crate of one kind", GREY("2 s cast, not in combat") }, sig = "u" })
		PaintReadLabel(d, D.REAGENTS_Y, e.unread)
		PaintHandIn(d, 270, m, ctx)
	elseif e.sealed then
		local s = e.sealed
		D.PaintHead(d, { icon = D.ItemIcon(s.id), quality = ItemQuality(s.id), name = ItemName(s.id), itemID = s.id, count = s.count,
			lines = { WHITE(tostring(s.count)) .. " in your bags" .. DOT .. (s.favor and (C.Favor(s.favor * s.count) .. " and " .. P.CoinShort((select(2, C.Pay(s.tier, s.green)) or 0) * s.count)) or GREY("Favor unknown")),
				GREY("Turn in at " .. (Data().camps[m.side] and Data().camps[m.side].name or "the camp") .. ", one quest each") }, sig = "s" .. s.id })
		PaintHandIn(d, 270, m, ctx)
	elseif e.shop then
		local s = e.shop
		local recipe = C.RecipeOf(s.id)
		if recipe and ctx.recipeDetail then
			ctx.recipeDetail(d, recipe, { favorFacts = function(y) return PaintFavorFacts(d, y, m, s) end })
		else
			D.PaintHead(d, { icon = D.ItemIcon(s.id), quality = ItemQuality(s.id), name = ItemName(s.id), itemID = s.id,
				lines = { s.sub or "", s.learned and GREY("Sold for Merchant's Favor at the camp") or nil }, sig = "b" .. s.id })
			PaintFavorFacts(d, D.REAGENTS_Y, m, s)
		end
	end
end

-- The top plate's spec (the window draws it): Favor, standing, what drops at your level.
function C.PlateSpec(m)
	local st = m.standing
	local bar
	if st then
		bar = { value = st.cur, max = st.max, text = ("%s%s%s %s / %s"):format(st.short, DOT, st.label, Thousands(st.cur), Thousands(st.max)),
			tip = st.name, reaction = st.reaction }
	else
		bar = { value = 0, max = 1, text = "Standing unknown", tip = "No answer for " .. Data().factionShort[m.side] .. " yet: you have not met them." }
	end
	local tiers = C.TiersAt(P.Level())
	local names = {}
	for _, t in ipairs(tiers) do names[#names + 1] = WHITE(t.name) end
	local info = #names > 0 and (("At level %d: %s crates drop"):format(P.Level(), table.concat(names, " and "))) or "No crates drop at your level"
	local tipLines = {}
	for _, t in ipairs(Data().tiers) do tipLines[#tipLines + 1] = ("%s: mobs %d-%s"):format(t.name, t.lo, t.hi and tostring(t.hi) or "unknown") end
	return { icon = C.FavorIcon(), title = "Merchant's Favor", value = m.favor and tostring(m.favor) or "unknown", bar = bar,
		info = info, infoTip = table.concat(tipLines, "\n") .. "\nRare: about one crate in 8,000 to 75,000 kills (Wowhead).",
		titleTip = function(tooltip) C.FavorTooltip(tooltip, m) end }
end

-- What Merchant's Favor is (2026-10-15, the user: "..."): the plate's
-- title, icon and balance. How it is earned (per tier, from the data), where it is handed in, what it buys.
function C.FavorTooltip(tooltip, m)
	local d = Data()
	local camp = d.camps[m.side]
	tooltip:SetText("Merchant's Favor", 1, 1, 1)
	tooltip:AddLine("The Waylaid Crates currency of " .. (d.factionShort[m.side] or "the camp") .. ".", nil, nil, nil, true)
	tooltip:AddLine(" ")
	tooltip:AddLine("Earn it: fill a crate with one bundle, then hand the sealed crate in" .. (camp and (" to " .. camp.name .. " (" .. camp.zone .. ")") or "") .. ".", 1, 1, 1, true)
	local pay = {}
	for _, t in ipairs(d.tiers) do pay[#pay + 1] = t.name .. " " .. (t.pay and tostring(t.pay[1]) or "unknown") end
	tooltip:AddLine("Per crate: " .. table.concat(pay, ", ") .. "; green crates pay twice that.", nil, nil, nil, true)
	tooltip:AddLine("Spend it at the camp's vendors: patterns for your professions, a pet at Revered and a mount at Exalted (Merchant's Favor buys).", nil, nil, nil, true)
	local first = m.buys and m.buys[1]
	if first then
		tooltip:AddLine(" ")
		tooltip:AddLine("Cheapest from the Auction House now: " .. first.def[1] .. ", " .. C.PerText(first.per) .. " per Favor.", 0.25, 1, 0.25, true)
	end
end

-- The tab's tooltip line: "1 crate to fill, 2 sealed to hand in".
function C.Summary(m)
	local crates = m.unread
	for _, c in ipairs(m.crates) do crates = crates + c.count end
	return (crates == 1 and "1 crate to fill" or (crates .. " crates to fill")) .. ", " .. m.waiting .. " sealed to hand in"
end
