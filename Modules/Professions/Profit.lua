-- Professions > Profit (wave 9 spec section 4, D8, D9): what a craft earns, in the Recipes window's Profit tab and as a
-- card in Blizzard's recipe form (0.99.378; one line before, which never showed in the game - see the card below).
--   * Profit = sell (the Auction House after its 5% cut, or the vendor, whichever is higher - or the one chosen) minus
--     reagents (the cheaper of the Auction House and a vendor - or the Auction House). Reagents in your bags are priced
--     too: using one still costs what it would sell for. A bind-on-pickup output sells to a vendor only. A price that is
--     missing makes the profit unknown ("?", never a guess).
--   * Prices: our Auction House scans (ns.Auction.House, ns.AuctionPrices), vendor buy prices learned at MERCHANT_SHOW
--     (plain gold only, account-wide) with the data's classic BuyPrice as the fallback, vendor sell prices from
--     C_Item.GetItemInfo (else the data). The output count from the recipe's schematic (quantityMin).
--   * The card in Blizzard's form is our own frame (a child of UIParent) anchored to the form: nothing of
--     Blizzard's is written. Its recipe comes from EventRegistry "ProfessionsRecipeListMixin.Event.OnRecipeSelected".
--     Text swaps only, no motion (Blizzard's form redraws instantly).
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local Guard = ns.Guard("professions profit")
local Plain, Call = P.Plain, P.Call

local Profit = {}
ns.ProfessionProfit = Profit

Profit.CUT = ns.AuctionPrices and ns.AuctionPrices.CUT or 0.05

--------------------------------------------------------------------------------
-- The pure part (docs/harness/wave9.lua feeds fixtures)
--------------------------------------------------------------------------------

-- recipe: { item, count, reagents = { { id, n } } }; count: the output per craft (nil: recipe.count);
-- prices = { ah = fn(id) -> copper, at | nil, vendorBuy = fn(id) -> copper | nil, vendorSell = fn(id) -> copper | nil,
--            bop = fn(id) -> bool }; settings = { sellsFor = "ah" | "vendor" | "higher", reagentsAt = "ah" | "cheapest" }.
-- Returns { cost, each, sell, profit, count, sellWhere, reagents = { { id, n, price, where } }, at } - profit nil when a
-- price is missing (missing = the first item without one). noSale: what it makes cannot be sold at all (an enchant makes
-- no item; a bind-on-pickup item no vendor buys): its cost is the whole answer, and missing counts the reagents only.
function Profit.Compute(recipe, count, prices, settings)
	settings = settings or {}
	count = count or recipe.count or 1
	local out = { count = count, reagents = {}, cost = 0 }
	local oldest
	local function Seen(at) if at and (not oldest or at < oldest) then oldest = at end end
	for _, reagent in ipairs(recipe.reagents or {}) do
		local ah, at = prices.ah(reagent.id)
		local vendor = prices.vendorBuy(reagent.id)
		if vendor and vendor <= 0 then vendor = nil end
		local price, where
		if settings.reagentsAt == "ah" then
			if ah then price, where = ah, "AH" elseif vendor then price, where = vendor, "Vendor" end
		else
			if ah and vendor then
				if vendor < ah then price, where = vendor, "Vendor" else price, where = ah, "AH" end
			elseif ah then price, where = ah, "AH"
			elseif vendor then price, where = vendor, "Vendor" end
		end
		if where == "AH" then Seen(at) end
		out.reagents[#out.reagents + 1] = { id = reagent.id, n = reagent.n, price = price, where = where }
		if price then out.cost = out.cost + price * reagent.n
		elseif not out.missing then out.missing = reagent.id end
	end
	-- The sale.
	local each, sellWhere
	if recipe.item then
		local vendor = prices.vendorSell(recipe.item)
		if vendor and vendor <= 0 then vendor = nil end
		local net
		if not prices.bop(recipe.item) then
			local ah, at = prices.ah(recipe.item)
			if ah then net = math.floor(ah * (1 - Profit.CUT)) end
			if net then Seen(at) end
		end
		local mode = settings.sellsFor or "higher"
		if mode == "ah" then
			if net then each, sellWhere = net, "ah" end
		elseif mode == "vendor" then
			if vendor then each, sellWhere = vendor, "vendor" end
		else
			if net and vendor then
				if net >= vendor then each, sellWhere = net, "ah" else each, sellWhere = vendor, "vendor" end
			elseif net then each, sellWhere = net, "ah"
			elseif vendor then each, sellWhere = vendor, "vendor" end
		end
		if prices.bop(recipe.item) and mode == "ah" and vendor then each, sellWhere = vendor, "vendor" end
	end
	out.each, out.sellWhere, out.at = each, sellWhere, oldest
	if each then out.sell = each * count end
	if not each and (not recipe.item or (prices.bop(recipe.item) and not prices.vendorSell(recipe.item))) then out.noSale = true end
	if not each and not out.noSale and not out.missing then out.missing = recipe.item end
	if each and not out.missing then out.profit = out.sell - out.cost end
	return out
end

--------------------------------------------------------------------------------
-- The live prices
--------------------------------------------------------------------------------

local itemInfoAsked = {}
local function ItemInfo(id)
	if not (C_Item and C_Item.GetItemInfo) then return nil end
	local name, _, _, _, _, _, _, _, _, _, sellPrice, _, _, bindType = Call(C_Item.GetItemInfo, id)
	if name == nil and not itemInfoAsked[id] and C_Item.RequestLoadItemDataByID then
		itemInfoAsked[id] = true -- rulebook "Ask for data once"
		Call(C_Item.RequestLoadItemDataByID, id)
	end
	return Plain(name, "string"), Plain(sellPrice, "number"), Plain(bindType, "number")
end

Profit.live = {
	ah = function(id) return S.AuctionPrice(id) end,
	vendorBuy = function(id)
		local db = P.DB()
		local learned = db and type(db.vendorBuy) == "table" and db.vendorBuy[id]
		if type(learned) == "number" and learned > 0 then return learned end
		local item = P.Item(id)
		return item and item.buy and item.buy > 0 and item.buy or nil
	end,
	vendorSell = function(id)
		local _, sell = ItemInfo(id)
		if sell and sell > 0 then return sell end
		local item = P.Item(id)
		return item and item.sell and item.sell > 0 and item.sell or nil
	end,
	bop = function(id)
		local item = P.Item(id)
		if item then return item.bop end
		local _, _, bind = ItemInfo(id)
		return bind == 1
	end,
}

-- The output per craft: the schematic's minimum, else the data's.
local countCache = {}
function Profit.Count(recipe)
	if countCache[recipe.spell] then return countCache[recipe.spell] end
	local ui = C_TradeSkillUI
	local schematic = ui and ui.GetRecipeSchematic and Call(ui.GetRecipeSchematic, recipe.spell, false)
	local n = type(schematic) == "table" and Plain(schematic.quantityMin, "number")
	if n and n > 0 then countCache[recipe.spell] = n return n end
	return recipe.count or 1
end

-- The profit's share as a colour (the user 2026-12-06, report 094036: "..."): red
-- at -50 % and below, gold at 0, green at +50 % and above, blended between - the same red and green as the money.
local function ShareColor(share)
	local red, gold, green = P.COLOR.LIGHT_RED, P.COLOR.NORMAL, P.COLOR.GREEN
	local t = math.max(-1, math.min(1, (share or 0) / 50))
	local a, b = gold, t < 0 and red or green
	t = math.abs(t)
	return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

-- Cached per recipe until a price, a setting or the bags change.
local cache = {}
function Profit.Forget() cache = {} end
function Profit.For(recipe)
	local hit = cache[recipe.spell]
	if hit then return hit end
	local db = P.DB() or {}
	local result = Profit.Compute(recipe, Profit.Count(recipe), Profit.live, { sellsFor = db.sellsFor, reagentsAt = db.reagentsAt })
	cache[recipe.spell] = result
	return result
end

P.Listen("refresh", Profit.Forget)
P.Listen("prices", Profit.Forget)

-- "2 h ago" from a scan's time.
function Profit.Ago(at)
	if type(at) ~= "number" then return "today" end
	local now = GetServerTime and GetServerTime() or time()
	local minutes = math.max(0, math.floor((now - at) / 60))
	if minutes < 1 then return "just now" end
	if minutes < 60 then return minutes .. " min ago" end
	local hours = math.floor(minutes / 60)
	if hours < 48 then return hours .. " h ago" end
	return math.floor(hours / 24) .. " days ago"
end

-- The value's text and colour: "+33s" green, "-72c" light red, "?" / "no price" grey.
function Profit.ValueText(result, short)
	if not (result and result.profit) then return short and "?" or "no price", P.COLOR.DISABLED end
	if result.profit >= 0 then return P.SignedMoney(result.profit), P.COLOR.GREEN end
	return P.SignedMoney(result.profit), P.COLOR.LIGHT_RED
end

-- The tooltip (the form's line, the Profit tab's rows): each reagent, Costs, Sells for, Profit, the scan's age.
function Profit.Tooltip(owner, recipe, anchor)
	local result = Profit.For(recipe)
	if anchor ~= "keep" then GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT") end
	local item = recipe.item and P.Item(recipe.item)
	local color = P.QualityColor(item and item.quality)
	GameTooltip:SetText(S.Name(recipe), color[1], color[2], color[3])
	local W, D = P.COLOR.HIGHLIGHT, P.COLOR.DISABLED
	for _, r in ipairs(result.reagents) do
		local right = r.price and (P.Money(r.price * r.n) .. " " .. r.where) or "?"
		GameTooltip:AddDoubleLine(("%d %s"):format(r.n, S.ItemName(r.id)), right, W[1], W[2], W[3], W[1], W[2], W[3])
	end
	local N = P.COLOR.NORMAL
	GameTooltip:AddDoubleLine("Costs", result.missing and result.cost == 0 and "?" or P.Money(result.cost), N[1], N[2], N[3], W[1], W[2], W[3])
	if not result.noSale then -- (an enchant: the cost is the whole answer, report 20261215-001634)
		local sells = "?"
		if result.sell then
			sells = P.Money(result.sell) .. (result.sellWhere == "ah" and " AH, after the 5% cut" or " Vendor")
			if result.count > 1 then sells = sells .. (" (%d)"):format(result.count) end
		end
		GameTooltip:AddDoubleLine("Sells for", sells, N[1], N[2], N[3], W[1], W[2], W[3])
		local text, c = Profit.ValueText(result, true)
		GameTooltip:AddDoubleLine("Profit", text, N[1], N[2], N[3], c[1], c[2], c[3])
	end
	if result.missing then
		GameTooltip:AddLine("Scan at the Auction House to price these", D[1], D[2], D[3], true)
	else
		-- (0.99.385, the user 2026-12-04: "...")
		GameTooltip:AddLine("Scanned " .. Profit.Ago(result.at), D[1], D[2], D[3], true)
	end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Vendor buy prices learned at a merchant (plain gold only)
--------------------------------------------------------------------------------

-- Listened to only while a feature that shows profit is on (P.ProfitsOn; plan 2026-10-12 Task 28, options audit
-- 2026-10-18); it read nothing otherwise.
local merchant = CreateFrame("Frame")
P.Listen("refresh", function()
	merchant:UnregisterAllEvents()
	if P.ProfitsOn() then merchant:RegisterEvent("MERCHANT_SHOW") end
end)
merchant:SetScript("OnEvent", Guard(function()
	if not P.ProfitsOn() then return end
	local db = P.DB()
	if not (db and GetMerchantNumItems and GetMerchantItemID and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return end
	if type(db.vendorBuy) ~= "table" then db.vendorBuy = {} end
	local changed = false
	for index = 1, Plain(Call(GetMerchantNumItems), "number") or 0 do
		local id = Plain(Call(GetMerchantItemID, index), "number")
		if id and P.Item(id) then
			-- C_MerchantFrame.GetItemInfo (Modules/QoL/Merchant.lua reads it the same way; GetMerchantItemInfo is not on Forever).
			local info = Call(C_MerchantFrame.GetItemInfo, index)
			local price = type(info) == "table" and Plain(info.price, "number")
			local quantity = type(info) == "table" and Plain(info.stackCount, "number") or 1
			if price and price > 0 and not info.hasExtendedCost and quantity > 0 then
				local each = math.floor(price / quantity + 0.5)
				if db.vendorBuy[id] ~= each then db.vendorBuy[id] = each changed = true end
			end
		end
	end
	if changed then Profit.Forget() P.Fire("prices") end
	Profit.ReadFavorPrices(db)
end))

-- Merchant's Favor prices (the Recipes window's Waylaid Crates tab, 2026-10-09): every item this merchant sells for
-- currency 3402, kept account-wide as db.favorPrices[itemID] = { favor, vendor creature id } - read only, at
-- MERCHANT_SHOW (GetMerchantItemCostInfo / GetMerchantItemCostItem, Blizzard's MerchantFrame.lua reads them the same way).
local FAVOR = "currency:3402"
function Profit.ReadFavorPrices(db)
	if not (db and GetMerchantItemCostInfo and GetMerchantItemCostItem) then return 0 end
	if type(db.favorPrices) ~= "table" then db.favorPrices = {} end
	local guid = UnitGUID and Plain(UnitGUID("npc"), "string")
	local npc = guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or 0
	local found = 0
	local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Call(C_CurrencyInfo.GetCurrencyInfo, 3402)
	local favorName = type(info) == "table" and Plain(info.name, "string") or "Merchant's Favor"
	for index = 1, Plain(Call(GetMerchantNumItems), "number") or 0 do
		local id = Plain(Call(GetMerchantItemID, index), "number")
		local costs = id and Plain(Call(GetMerchantItemCostInfo, index), "number") or 0
		-- Blizzard's MerchantFrame walks up to MAX_ITEM_COST and skips empty slots; a currency is told by its link or
		-- by its name (the 4th return).
		for i = 1, costs > 0 and math.max(costs, MAX_ITEM_COST or 3) or 0 do
			local texture, value, link, currencyName = Call(GetMerchantItemCostItem, index, i)
			value, link, currencyName = Plain(value, "number"), Plain(link, "string"), Plain(currencyName, "string")
			if texture and value and ((link and link:find(FAVOR, 1, true)) or (currencyName and currencyName == favorName)) then
				local old = db.favorPrices[id]
				if not (type(old) == "table" and old[1] == value and old[2] == npc) then db.favorPrices[id] = { value, npc } end
				found = found + 1
			end
		end
	end
	if found > 0 then P.Fire("favorPrices") end
	return found
end

--------------------------------------------------------------------------------
-- The card in Blizzard's recipe form (0.99.378), and the Create row under it
--------------------------------------------------------------------------------
-- The user, 2026-12-04, with pictures of Blizzard's recipe form: "..." Before, this was one line ("Profit +33s") at the form's bottom right, and it never showed in the game:
-- our frame stood at the form's level + 30 (130) while Blizzard's own frames inside the form reach 598 (/spookie
-- profprobe 2026-10-13: "our read-outs level 130 ... form top 598"; the user's pictures of 2026-12-03 and 12-04 show
-- neither the line nor the Create row). 0.99.378 put the frame above the highest frame in the form (P.TopLevel) and
-- it still did not show (report 20261204-061215: "...", and the pointer on its place found only
-- Blizzard's window): the window is toplevel and draws over everything of its own strata. 0.99.379: one strata up.
--
-- The card, read like a receipt, per item (a craft that makes 5 is divided by 5):
--   If you sell it:                       each of 5 a craft
--   Costs to make                                    2g 30s
--   Sells at the Auction House                       3g 68s      (after its 5% cut; "Sells to a vendor")
--   ---------------------------------------------------------
--   Profit  60%                                     +1g 38s      (green; a loss light red; "?" without a price)
--   All 12 you can make                            +16g 56s      (only when you can make more than one)
--   Scanned 2 h ago                                              (or: Scan the Auction House to price this)
-- What cannot be sold (an enchant; report 20261215-001634: "...") has one row and the scan's age:
--   Costs to make                               44g 62s 41c
--   Scanned 2 h ago
-- It lies in the form's free lower part, above the row Track Recipe stands in. How much room there is is measured
-- (the lowest shown reagent slot down to that row): the whole card when it fits, else the Profit row with one line
-- "Costs 2g 30s  ·  sells 3g 68s", else the Profit row alone, else nothing (the Profit tab of the Recipes window has
-- it). Hovering it shows each reagent's price (Profit.Tooltip). The Create row lies left of Track Recipe now (it was
-- written over its label).
-- Our own frames, children of UIParent anchored to the form: nothing of Blizzard's is written.

local strip
local current -- the recipe on Blizzard's form (a recipe table of ours, or nil)

local function Form()
	local frame = _G.ProfessionsFrame
	local page = type(frame) == "table" and frame.CraftingPage
	return type(page) == "table" and page.SchematicForm or nil
end
Profit.Form = Form

local CARD = {
	LEFT = 14, RIGHT = 14,   -- from the form's sides
	BOTTOM = 46,             -- over Track Recipe's row (its box: 11..37 from the form's bottom, profprobe 2026-10-13)
	GAP = 10,                -- under the lowest reagent
	ROW = 12, BIG = 14,      -- text heights
	CREATE_Y = 18,           -- the Create row's baseline, in Track Recipe's row
	TRACK_LEFT = 111,        -- Track Recipe's box from the form's right edge
}
Profit.CARD = CARD

-- The heights of the three sizes (the "all" row counts only when it shows).
local function FullHeight(withAll) return 12 + 5 + 12 + 4 + 12 + 6 + 1 + 6 + 14 + (withAll and (4 + 12) or 0) + 6 + 10 end
local COMPACT_HEIGHT, TINY_HEIGHT = 14 + 4 + 12, 14
local COST_HEIGHT = 14 + 6 + 10 -- the cost-only card

local function Text(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- The card's frame on a strip-like parent (the form's strip; a stand-in in docs/tools/uisim).
function Profit.BuildCard(strip)
	local card = CreateFrame("Frame", nil, strip)
	card:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", CARD.LEFT, CARD.BOTTOM)
	card:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", -CARD.RIGHT, CARD.BOTTOM)
	card:SetHeight(FullHeight(true))
	card:EnableMouse(true)
	card:SetScript("OnEnter", Guard(function(self) if current then Profit.Tooltip(self, current, "ANCHOR_TOPLEFT") end end))
	card:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	card.heading = Text(card, "GameFontNormalSmall")
	card.note = Text(card, "GameFontDisableSmall", "RIGHT")
	card.costLabel, card.cost = Text(card, "GameFontHighlightSmall"), Text(card, "GameFontHighlightSmall", "RIGHT")
	card.sellLabel, card.sell = Text(card, "GameFontHighlightSmall"), Text(card, "GameFontHighlightSmall", "RIGHT")
	card.rule = card:CreateTexture(nil, "ARTWORK")
	card.rule:SetColorTexture(1, 0.82, 0, 0.35)
	card.rule:SetHeight(1)
	card.profitLabel, card.profit = Text(card, "GameFontNormal"), Text(card, "GameFontHighlight", "RIGHT")
	card.allLabel, card.all = Text(card, "GameFontHighlightSmall"), Text(card, "GameFontHighlightSmall", "RIGHT")
	card.foot = Text(card, "GameFontDisableSmall")
	card.line = Text(card, "GameFontHighlightSmall") -- the compact size's one line under the Profit row
	return card
end

--------------------------------------------------------------------------------
-- Skill-up chance (docs/mockups/unlearned-recipe-v1, approved 2026-12-06: "% to skill up when not maxed"), under the
-- recipe's name on Blizzard's form and on our unlearned detail. Classic's rule on the data's thresholds (req = orange,
-- yellow, grey; green the midpoint as P.DifficultyKey): orange 100 %, from yellow it falls straight to 0 at grey,
-- (grey - skill) / (grey - yellow).
--------------------------------------------------------------------------------

-- The chance 0..100 at skill, or nil and why: "requires" (under the learn level), "max" (at the cap), "none" (no data).
function Profit.SkillUp(recipe, skill, cap)
	if type(recipe) ~= "table" or type(skill) ~= "number" then return nil, "none" end
	local req, yellow, grey = recipe.req, recipe.yellow, recipe.grey
	if type(req) ~= "number" or type(yellow) ~= "number" or type(grey) ~= "number" or grey <= 0 then return nil, "none" end
	if type(cap) == "number" and cap > 0 and skill >= cap then return nil, "max" end
	if skill < req then return nil, "requires" end
	if skill < yellow then return 100 end
	if skill >= grey or grey <= yellow then return 0 end
	return math.floor((grey - skill) / (grey - yellow) * 100 + 0.5)
end

-- The line: "Skill-up chance: 75%" (the number in the difficulty's colour), a red "Requires Leatherworking (210)"
-- under the learn level, nothing at the cap. Hovering it lists the four ranges.
function Profit.SkillLine(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(240, 14)
	f:EnableMouse(true)
	f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.text:SetPoint("LEFT")
	f.text:SetJustifyH("LEFT")
	f.text:SetWordWrap(false)
	f:SetScript("OnEnter", Guard(function(self) Profit.SkillTooltip(self) end))
	f:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	f:Hide()
	return f
end

function Profit.SkillTooltip(owner)
	local r, skill = owner.recipe, owner.skill
	if not (r and skill and r.yellow and r.grey and r.req) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText("Skill-up chance")
	GameTooltip:AddDoubleLine("Your skill", tostring(skill), 1, 0.82, 0, 1, 1, 1)
	local green = math.floor((r.yellow + r.grey) / 2)
	local function At(s) return Profit.SkillUp(r, s) or 0 end
	local rows = {
		{ "OPTIMAL", r.req, r.yellow - 1, "100%" },
		{ "MEDIUM", r.yellow, green - 1, ("%d%% - %d%%"):format(At(r.yellow), At(green - 1)) },
		{ "EASY", green, r.grey - 1, ("%d%% - %d%%"):format(At(green), At(r.grey - 1)) },
	}
	for _, row in ipairs(rows) do
		local c = P.COLOR[row[1]]
		if row[3] >= row[2] and c then GameTooltip:AddDoubleLine(("%d - %d"):format(row[2], row[3]), row[4], c[1], c[2], c[3], c[1], c[2], c[3]) end
	end
	local c = P.COLOR.TRIVIAL or P.COLOR.DISABLED
	GameTooltip:AddDoubleLine(r.grey .. "+", "0%", c[1], c[2], c[3], c[1], c[2], c[3])
	GameTooltip:Show()
end

-- Under the form's recipe name (OutputText), and under Blizzard's "Requires: Anvil" line when the recipe has one (it
-- stands on that same spot: Blizzard_ProfessionsRecipeSchematicForm.xml, RequiredTools 3 under OutputText).
local function AnchorSkill(line, form)
	line:ClearAllPoints()
	local name = type(form) == "table" and form.OutputText
	if type(name) ~= "table" then line:SetPoint("TOPLEFT", line:GetParent(), "TOPLEFT", 89, -43) return end
	local dy = -3
	local tools = form.RequiredTools
	if type(tools) == "table" then
		local okS, shown = pcall(tools.IsShown, tools)
		local text = Plain(Call(tools.GetText, tools), "string")
		if okS and Plain(shown, "boolean") and text and text ~= "" then
			dy = dy - (Plain(Call(tools.GetStringHeight, tools), "number") or 12) - 3
		end
	end
	line:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, dy)
end

-- line: Profit.SkillLine's; recipe: a recipe table of ours; form: the schematic form it stands on.
function Profit.PaintSkill(line, recipe, form)
	local prof = recipe and recipe.line and P.MyProfession and P.MyProfession(recipe.line)
	local skill, cap = prof and Plain(prof.skill, "number"), prof and Plain(prof.cap, "number")
	line.recipe, line.skill = recipe, skill
	if not (recipe and skill) or recipe.unknown then line:Hide() return end
	local chance, why = Profit.SkillUp(recipe, skill, cap)
	if chance then
		local c = P.COLOR[P.DifficultyKey(skill, recipe.yellow, recipe.grey)] or P.COLOR.HIGHLIGHT
		line.text:SetText("Skill-up chance: " .. P.Hex(c) .. chance .. "%|r")
	elseif why == "requires" then
		local info = P.LineInfo and P.LineInfo(recipe.line)
		line.text:SetText(P.Hex(P.COLOR.LIGHT_RED) .. ("Requires %s (%d)"):format(info and info.name or "skill", recipe.req) .. "|r")
	else
		line:Hide()
		return
	end
	AnchorSkill(line, form)
	line:SetWidth(math.max(40, (Plain(line.text:GetStringWidth(), "number") or 120) + 4))
	line:Show()
end

function Profit.Strip()
	if strip then return strip end
	local form = Form()
	if not form then return nil end
	strip = CreateFrame("Frame", "SpookieUIProfessionsReadouts", UIParent)
	strip:SetAllPoints(form) -- an unprotected frame of ours anchored to Blizzard's (allowed; nothing of theirs written)
	strip.form = form
	strip:EnableMouse(false)
	strip:Hide()
	-- The Create row: left of Track Recipe, in its row.
	strip.create = Text(strip, "GameFontHighlightSmall")
	strip.create:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", CARD.LEFT, CARD.CREATE_Y)
	strip.card = Profit.BuildCard(strip)
	strip.skill = Profit.SkillLine(strip)
	return strip
end

-- Over Blizzard's form: one strata over the window's (P.STRATA_ABOVE: the window is toplevel and draws over anything
-- of its own strata - 0.99.378 stood in its strata at a higher level and was never drawn), and there above the highest
-- frame the form holds.
function Profit.Raise()
	if not strip then return end
	local frame, form = _G.ProfessionsFrame, Form()
	if not (frame and form) then return end
	local strata = Plain(Call(frame.GetFrameStrata, frame), "string")
	strata = strata and P.STRATA_ABOVE[strata] or "HIGH"
	if strata ~= strip.strata then strip.strata = strata strip:SetFrameStrata(strata) end
	local level = Plain(Call(form.GetFrameLevel, form), "number") or 100
	local top = math.max(level + 30, P.TopLevel(form, 3) + 5)
	top = math.min(top, 9000)
	strip.formLevel = level
	if strip.level ~= top then
		strip.level = top
		strip:SetFrameLevel(top)
		strip.card:SetFrameLevel(top + 1)
		strip.skill:SetFrameLevel(top + 1)
	end
end

function Profit.Current() return current end

-- The room for the card: from the lowest shown reagent slot (the form's Reagents and OptionalReagents, their shown
-- children) down to the card's bottom, in the strip's units. nil when the form says nothing to measure.
function Profit.Room()
	local form = Form()
	if not (form and strip) then return nil end
	local formBottom, formScale = Plain(Call(form.GetBottom, form), "number"), Plain(Call(form.GetEffectiveScale, form), "number")
	local stripScale = Plain(strip:GetEffectiveScale(), "number")
	if not (formBottom and formScale and stripScale and stripScale > 0) then return nil end
	local lowest
	local function Look(frame, depth)
		if type(frame) ~= "table" or not frame.GetBottom then return end
		local okShown, shown = pcall(frame.IsShown, frame)
		if not (okShown and Plain(shown, "boolean")) then return end
		local bottom = Plain(Call(frame.GetBottom, frame), "number")
		local height = Plain(Call(frame.GetHeight, frame), "number")
		if bottom and height and height > 1 and (not lowest or bottom < lowest) then lowest = bottom end
		if depth > 0 and frame.GetChildren then
			local kids = { pcall(frame.GetChildren, frame) }
			for i = 2, #kids do Look(kids[i], depth - 1) end
		end
	end
	Look(form.Reagents, 2)
	Look(form.OptionalReagents, 2)
	if not lowest then return nil end
	return (lowest - formBottom) * formScale / stripScale - CARD.BOTTOM - CARD.GAP
end

-- What the card says for a result (pure: docs/harness/recipecard.lua): the rows' texts and colours.
--   result: Profit.Compute's; canMake: how many crafts the bags allow (nil: unknown).
-- Returns { note, cost, sellLabel, sell, profitLabel, profit, color, all, allLabel, foot, line } - all per item.
function Profit.CardTexts(result, canMake)
	local out = {}
	local count = math.max(1, result.count or 1)
	local known = result.profit ~= nil
	-- (a reagent without a price: the cost is not known, whatever the others add up to)
	local costKnown = #(result.reagents or {}) > 0
	for _, reagent in ipairs(result.reagents or {}) do if not reagent.price then costKnown = false end end
	local costEach = costKnown and result.cost / count or nil
	out.note = count > 1 and ("each of %d a craft"):format(count) or ""
	out.cost = costEach and P.Money(math.floor(costEach + 0.5)) or "?"
	if result.noSale then
		out.noSale = true
		out.profitLabel, out.profit = count > 1 and "Costs to make one" or "Costs to make", out.cost
		out.color = costEach and P.COLOR.HIGHLIGHT or P.COLOR.DISABLED
		out.foot = not costEach and "Scan the Auction House to price this" or result.at and ("Scanned " .. Profit.Ago(result.at)) or "Vendor prices"
		return out
	end
	out.sellLabel = result.sellWhere == "vendor" and "Sells to a vendor" or "Sells at the Auction House"
	out.sell = result.each and P.Money(result.each) or "?"
	local profitEach = known and (result.each - result.cost / count) or nil
	if profitEach then
		profitEach = profitEach >= 0 and math.floor(profitEach + 0.5) or -math.floor(-profitEach + 0.5) -- (to the copper, away from zero)
		out.profit = P.SignedMoney(profitEach)
		out.color = profitEach >= 0 and P.COLOR.GREEN or P.COLOR.LIGHT_RED
		local share = result.cost > 0 and math.floor(profitEach * count / result.cost * 100 + 0.5) or nil
		out.profitLabel = "Profit" .. ((share and share ~= 0) and ("  " .. P.Hex(ShareColor(share)) .. share .. "%|r") or "")
		if canMake and canMake > 1 then
			out.allLabel = ("All %d you can make"):format(canMake)
			out.all = P.SignedMoney(result.profit * canMake)
		end
		out.foot = "Scanned " .. Profit.Ago(result.at)
		if result.sellWhere ~= "ah" and not result.at then out.foot = "Vendor prices" end
	else
		out.profit, out.color, out.profitLabel = "?", P.COLOR.DISABLED, "Profit"
		out.foot = "Scan the Auction House to price this"
	end
	out.line = ("Costs %s  \194\183  sells %s"):format(out.cost, out.sell)
	return out
end

-- How many crafts the bags allow now (the client's own count, what Create All shows), or nil.
local function CanMake(recipe)
	local ui = C_TradeSkillUI
	local info = ui and ui.GetRecipeInfo and Call(ui.GetRecipeInfo, recipe.spell)
	return type(info) == "table" and Plain(info.numAvailable, "number") or nil
end

-- Lays the card out at one of its sizes ("full", "compact", "tiny") from the top down.
local function Lay(card, size, texts)
	if texts.noSale then
		for _, fs in ipairs({ card.heading, card.note, card.costLabel, card.cost, card.sellLabel, card.sell, card.rule, card.allLabel, card.all, card.line }) do fs:Hide() end
		card:SetHeight(size == "full" and COST_HEIGHT or TINY_HEIGHT)
		card.profitLabel:ClearAllPoints()
		card.profitLabel:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
		card.profit:ClearAllPoints()
		card.profit:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, 0)
		card.foot:ClearAllPoints()
		card.foot:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -20)
		card.foot:SetShown(size == "full")
		return
	end
	local full, compact = size == "full", size == "compact"
	local withAll = full and texts.all ~= nil
	card:SetHeight(full and FullHeight(withAll) or (compact and COMPACT_HEIGHT or TINY_HEIGHT))
	for _, fs in ipairs({ card.heading, card.note, card.costLabel, card.cost, card.sellLabel, card.sell, card.allLabel, card.all, card.foot }) do fs:SetShown(full) end
	card.rule:SetShown(full)
	card.allLabel:SetShown(withAll)
	card.all:SetShown(withAll)
	card.line:SetShown(compact)
	local y = 0
	local function Row(label, value, height, gap)
		label:ClearAllPoints()
		label:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -y)
		if value then
			value:ClearAllPoints()
			value:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, -y)
		end
		y = y + height + gap
	end
	if full then
		Row(card.heading, card.note, 12, 5)
		Row(card.costLabel, card.cost, 12, 4)
		Row(card.sellLabel, card.sell, 12, 6)
		card.rule:ClearAllPoints()
		card.rule:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -y)
		card.rule:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, -y)
		y = y + 1 + 6
		Row(card.profitLabel, card.profit, 14, withAll and 4 or 6)
		if withAll then Row(card.allLabel, card.all, 12, 6) end
		Row(card.foot, nil, 10, 0)
	else
		Row(card.profitLabel, card.profit, 14, 4)
		if compact then Row(card.line, nil, 12, 0) end
	end
end

-- The card for a result on any strip-like frame (the form's, or a stand-in: docs/tools/uisim). room: the height free
-- for it (nil: all of it).
function Profit.PaintCard(card, result, canMake, room)
	local texts = Profit.CardTexts(result, canMake)
	local size
	if room == nil or room >= (texts.noSale and COST_HEIGHT or FullHeight(texts.all ~= nil)) then size = "full"
	elseif texts.noSale then size = room >= TINY_HEIGHT and "tiny" or nil
	elseif room >= COMPACT_HEIGHT then size = "compact"
	elseif room >= TINY_HEIGHT then size = "tiny" end
	card.size = size
	if not size then card:Hide() return nil end
	card.heading:SetText("If you sell it:")
	card.note:SetText(texts.note)
	card.costLabel:SetText("Costs to make")
	card.cost:SetText(texts.cost)
	card.sellLabel:SetText(texts.sellLabel or "")
	card.sell:SetText(texts.sell or "")
	card.profitLabel:SetText(texts.profitLabel)
	card.profit:SetText(texts.profit)
	card.profit:SetTextColor(texts.color[1], texts.color[2], texts.color[3])
	card.allLabel:SetText(texts.allLabel or "")
	card.all:SetText(texts.all or "")
	if texts.all then card.all:SetTextColor(texts.color[1], texts.color[2], texts.color[3]) end
	card.foot:SetText(texts.foot)
	card.line:SetText(texts.line or "")
	Lay(card, size, texts)
	card:Show()
	return size
end

function Profit.PaintLine()
	if not strip then return end
	Profit.PaintSkill(strip.skill, current, Form())
	local db = P.DB()
	local card = strip.card
	if not (current and db and db.profitLine) or current.unknown then
		card:Hide()
		rawset(_G, "SpookieUIRecipeCardTrace", { at = date("%H:%M:%S"), shown = false, recipe = current and current.spell or false,
			why = not current and "no recipe" or (current.unknown and "a recipe the data does not have" or "off") })
		return
	end
	local room = Profit.Room()
	local size = Profit.PaintCard(card, Profit.For(current), CanMake(current), room == nil and COMPACT_HEIGHT or room)
	-- What was drawn and from what, for a report (SpookieProbe copies every SpookieUI...Trace): nothing here was ever
	-- seen in the game before 0.99.378.
	rawset(_G, "SpookieUIRecipeCardTrace", { at = date("%H:%M:%S"), shown = size or false, recipe = current.spell, room = room and math.floor(room) or "unmeasured",
		level = strip.level, formLevel = strip.formLevel, strata = strip.strata, stripVisible = strip:IsVisible() and true or false,
		form = ("%s x %s"):format(tostring(Plain(Call(strip.form.GetWidth, strip.form), "number")), tostring(Plain(Call(strip.form.GetHeight, strip.form), "number"))) })
end

-- After a change (the form shown, a recipe picked, a click on the window): Blizzard lays the reagents out and lifts
-- the window (it is toplevel: a click raises it and everything in it) after our own handler ran, so the level and the
-- room are looked at again on the next frame and a moment later. One-shot timers: no OnUpdate (spec F.1).
local settling = false
local function Settled()
	if not (strip and strip:IsShown()) then return end
	Profit.Raise()
	Profit.PaintLine()
end
function Profit.Settle()
	if settling then return end
	settling = true
	C_Timer.After(0, Guard(Settled))
	C_Timer.After(0.2, Guard(function() settling = false Settled() end))
end

-- SpookieUI's own Recipes or Planner window over Blizzard's form: the card is the form's, so it goes while one covers it
-- (report 20261208-095536, "...": Alchemy's Mana Well card, HIGH strata, drawn in the middle of the
-- Recipes window's Enchanting recipe - Blizzard's window was still open under it). Each window, once made, tells us
-- when it shows or hides.
local COVERS = { "SpookieUIRecipes", "SpookieUIPlanner" }
local coverHooked = {}
local function Covered(form)
	local fl, fr, ft, fb = form:GetLeft(), form:GetRight(), form:GetTop(), form:GetBottom()
	for _, name in ipairs(COVERS) do
		local w = rawget(_G, name)
		if type(w) == "table" and w.HookScript then
			if not coverHooked[name] then
				coverHooked[name] = true
				w:HookScript("OnShow", Guard(function() Profit.Update() end))
				w:HookScript("OnHide", Guard(function() Profit.Update() end))
			end
			if w:IsShown() then
				local l, r, t, b = w:GetLeft(), w:GetRight(), w:GetTop(), w:GetBottom()
				-- (its rectangle against the form's: both in UIParent's scale here, the form's frame and ours at 1)
				local es = w:GetEffectiveScale() / form:GetEffectiveScale()
				if not (l and fl) then return true end
				l, r, t, b = l * es, r * es, t * es, b * es
				if l < fr and r > fl and b < ft and t > fb then return true end
			end
		end
	end
	return false
end
Profit.Covered = function(form) return form and Covered(form) or false end

-- Shown while the form shows a recipe of ours, something is on, and no window of ours covers it.
function Profit.Update()
	local s = Profit.Strip()
	if not s then return end
	local form = Form()
	local db = P.DB()
	local any = db and (db.profitLine or (db.createRow and db.createRow ~= "off"))
	local show = any and form and form:IsVisible() and current ~= nil and not Covered(form)
	if show then
		Profit.Raise()
		s:Show()
		Profit.PaintLine()
		Profit.Settle()
		if ns.ProfessionCreate and ns.ProfessionCreate.Paint then ns.ProfessionCreate.Paint() end
	else
		s:Hide()
	end
end

-- The recipe Blizzard's form shows (a recipe ID), from its selection event.
function Profit.SetRecipe(recipeID)
	recipeID = Plain(recipeID, "number")
	local recipe = recipeID and P.Recipe(recipeID) or nil
	-- A recipe the data does not have (a new Forever one): still timed and roomed with what the client says.
	if recipeID and not recipe then recipe = { spell = recipeID, reagents = {}, sources = {}, count = 1, unknown = true } end
	current = recipe
	P.Fire("recipeSelected", recipe)
	Profit.Update()
end

-- A profession with nothing in its list (Fishing; a filter that leaves no recipe): Blizzard empties the form - Init(nil),
-- after which its GetRecipeInfo answers nil - and selects no recipe, so no selection event comes
-- (Blizzard_ProfessionsCrafting.lua, Blizzard_ProfessionsRecipeSchematicForm.lua). Report 20261208-034619: Alchemy's
-- profit box and skill-up chance stayed on the Fishing tab. Read only, a moment after the list changed.
function Profit.FormEmptied()
	local form = Form()
	if not (current and form and type(form.GetRecipeInfo) == "function") then return false end
	local ok, info = pcall(form.GetRecipeInfo, form)
	if not (ok and info == nil) then return false end
	Profit.SetRecipe(nil)
	return true
end
-- (the module's own trade-skill events, heard only while Blizzard's window shows: Professions.lua)
P.Listen("tradeList", ns.Debounce(0.1, Guard(function() Profit.FormEmptied() end)))

local hooked -- the form hooked (once per frame)
function Profit.Hook()
	local frame, form = _G.ProfessionsFrame, Form()
	if not (frame and form) or hooked == form then return end
	hooked = form
	if strip and strip.form ~= form then strip:ClearAllPoints() strip:SetAllPoints(form) strip.form = form end
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("ProfessionsRecipeListMixin.Event.OnRecipeSelected", function(_, recipeInfo)
			Guard(function()
				Profit.selectedSeen = (Profit.selectedSeen or 0) + 1 -- /spookie profprobe: does it fire on Forever?
				Profit.SetRecipe(type(recipeInfo) == "table" and recipeInfo.recipeID or nil)
			end)()
		end, Profit)
	end
	form:HookScript("OnShow", Guard(Profit.Update))
	form:HookScript("OnHide", Guard(Profit.Update))
	frame:HookScript("OnHide", Guard(function() current = nil Profit.Update() end))
	-- Blizzard's window comes to the front on a click (toplevel): ours goes with it.
	frame:HookScript("OnMouseDown", Guard(function() Profit.Raise() Profit.Settle() end))
	Profit.Update()
end

P.Listen("refresh", function() Profit.Update() end)
P.Listen("prices", function() Profit.PaintLine() end)
