-- Whether an Auction House price is real (docs/superpowers/specs/2026-12-22-farming-design.md, part 3; the user
-- 2026-12-22: "..."). What the farm list,
-- the tracker and History count an item at:
--   "ah"         the price stands: units really sold near it, or our own scans of 3+ days say about the same with
--                several listed
--   "usual"      it rose past what is proven: counted at the proven price (what was paid; else the median of our days)
--   "odd"        sales data exists, nothing sold near it, and only a few are listed: vendor price
--   "unchecked"  not enough known (one scan, a few listed, gear or a recipe nobody is known to buy): vendor price until it is
--   "vendor"     greys, no Auction House price, or the vendor pays more
-- NEAR and FEW were set against 1418 real items (2026-12-22): 749 stand, 126 had risen, 71 had a few listed.
-- The loot alert and the dungeon run window keep Model.lua's ItemValue (a rare find is worth telling about).
-- Pr.mode (the Farming page's "Prices" pick, 0.99.620): "checked" is all of the above; "latest" counts every item at
-- the last scan's price as it is (less the cut; the vendor's when that pays more), and an hour's units are not capped.
local _, ns = ...

local Pr = {}
ns.FarmPrice = Pr

Pr.NEAR = 1.5 -- a price up to this many times what is proven is "about the same"
Pr.FEW = 3    -- this many units listed, or fewer, prove nothing
Pr.HOURS = 3  -- no more of an item counts at the Auction House an hour than sells there in this many hours

local WEAPON, ARMOR, RECIPE = 2, 4, 9 -- Enum.ItemClass

local real
function Pr.RealDeps()
	if real then return real end
	real = {
		latest = function(id)
			local A = ns.Auction
			local latest = A and A.Latest and ns.Call(A.Latest, tostring(id))
			return type(latest) == "table" and latest.price and latest or nil
		end,
		-- { sold = units a day, paid = copper a unit } from the player's own sales data, nil without it
		sales = function(id)
			local TD = ns.TraderData
			local facts = TD and TD.WebFacts and ns.Call(TD.WebFacts, id)
			if type(facts) ~= "table" then return nil end
			local sold = math.max(facts.sold24 or 0, facts.sold or 0)
			if facts.sold24 == nil and facts.sold == nil then return nil end
			return { sold = sold, paid = facts.paid24 or facts.sale }
		end,
		info = function(id) return ns.FarmModel.Deps().info(id) end,
		gear = function(id)
			local get = C_Item and C_Item.GetItemInfoInstant
			local class = get and ns.Plain((select(6, ns.Call(get, id))), "number")
			return class == WEAPON or class == ARMOR or class == RECIPE
		end,
	}
	return real
end
function Pr.Deps() return Pr.deps or Pr.RealDeps() end

local function Cut() local P = ns.AuctionPrices return P and P.CUT or 0.05 end

-- The verdict on a price: the copper that may be counted (before the cut, nil: vendor only) and the state's word.
function Pr.Judge(price, listed, normal, sales, gear)
	if not price then return nil, "vendor" end
	local few = (listed or 0) <= Pr.FEW
	if sales then
		if sales.sold > 0 and sales.paid and sales.paid > 0 then
			if price <= sales.paid * Pr.NEAR then return price, "ah" end
			if few then return nil, "odd" end
			return sales.paid, "usual"
		end
		if sales.sold <= 0 and few then return nil, "odd" end
		return nil, "unchecked"
	end
	if gear or few or not normal then return nil, "unchecked" end
	if price <= normal * Pr.NEAR then return price, "ah" end
	return normal, "usual"
end

local cache, stamp = {}, 0
Pr.mode = "checked"
-- The page's pick: a change asks every verdict again. True when it changed.
function Pr.SetMode(mode)
	mode = mode == "latest" and "latest" or "checked"
	if mode == Pr.mode then return false end
	Pr.mode = mode
	cache, stamp = {}, stamp + 1
	return true
end
-- A new scan, a new day: everything is asked again. Pr.Stamp goes up (the farm list is built again after it).
function Pr.Reset() cache, stamp = {}, stamp + 1 end
function Pr.Stamp() return stamp end

-- One item: { each (copper a unit after the cut), state, vendor, price, listed, normal, perDay }, kept until Pr.Reset;
-- an item the client has not loaded and the pack does not name is not kept. quality and vendor: when the caller has them.
function Pr.Item(id, quality, vendor)
	local hit = cache[id]
	if hit then return hit end
	local deps = Pr.Deps()
	if quality == nil then quality, vendor = deps.info(id) end
	local out = { vendor = vendor }
	if quality == 0 then
		out.each, out.state = vendor, "vendor"
	else
		local latest = deps.latest(id)
		local sales = latest and deps.sales(id) or nil
		local counted, state
		if Pr.mode == "latest" then
			if latest then counted, state = latest.price, "ah" else state = "vendor" end
		else
			counted, state = Pr.Judge(latest and latest.price, latest and latest.units, latest and latest.normal, sales, latest and deps.gear(id))
		end
		if latest then out.price, out.listed, out.normal = latest.price, latest.units, latest.normal end
		out.perDay = sales and sales.sold or nil
		local net = counted and math.floor(counted * (1 - Cut())) or nil
		if net and net > (vendor or 0) then out.each, out.state = net, state
		else out.each, out.state = vendor, (state == "ah" or state == "usual") and "vendor" or state end
	end
	if quality ~= nil then cache[id] = out end
	return out
end

-- What n units an hour bring: at most what sells in Pr.HOURS (without sales data: what is listed) at the Auction House
-- price, the rest at the vendor's.
function Pr.PerHour(item, n)
	local each = item.each
	if not each then return 0 end
	if Pr.mode == "latest" or (item.state ~= "ah" and item.state ~= "usual") then return each * n end
	local most = item.perDay and item.perDay / 24 * Pr.HOURS or item.listed or 0
	if n <= most then return each * n end
	return each * most + (item.vendor or 0) * (n - most)
end
