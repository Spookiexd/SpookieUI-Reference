-- What an item disenchants into, in its tooltip (the user, 2026-12-23): a block of its own under the prices, an empty line
-- between them. Beside the title what a disenchant is worth on average, to set against the vendor's and the auction's
-- price; then one row per possible result: icon, how many, the material in its quality's colour, and the chance alone on
-- the right (0.99.608, the user: "..." was very hard to read).
-- An enchanter always sees it; anyone else while holding Shift (0.99.608, the user).
-- Data: Data/Disenchant.lua (its generator names the sources and checks every item). The rule is the game's own table:
-- weapon or armor (shields and held items are armor), the quality and the item level. Nothing for an item the game does
-- not let you disenchant, and nothing the addon does not know.
-- AuctionHouse.lua's item post-call draws it (one hook for both; auction.disenchantLine), so the order stays the same.

local _, ns = ...

local DE = {}
ns.Disenchant = DE

local Plain = ns.Plain

local never -- item id -> true, read from the data's text at the first item
local function Never(id)
	if not never then
		never = {}
		for word in ns.Data.Disenchant.NEVER:gmatch("%d+") do never[tonumber(word)] = true end
	end
	return never[id]
end

-- The results of an item: { { material, chance, fewest, most }, ... } or nil.
function DE.Results(id, class, quality, level)
	local D = ns.Data.Disenchant
	local bands = D.BANDS[quality]
	if not (bands and level and (class == 2 or class == 4)) or level < D.LOWEST[quality] or Never(id) then return nil end
	for _, band in ipairs(bands) do
		if level <= band[1] then return D.RESULTS[class == 2 and band[3] or band[2]] end
	end
	return nil
end

-- The same for the item a tooltip shows; second value: false while the game still loads the item.
function DE.For(id, link)
	local _, _, quality, level, _, _, _, _, _, _, _, class = C_Item.GetItemInfo(link or id)
	quality, level, class = Plain(quality, "number"), Plain(level, "number"), Plain(class, "number")
	if not (quality and level and class) then return nil, false end
	if link and C_Item.GetDetailedItemLevelInfo then
		level = Plain((C_Item.GetDetailedItemLevelInfo(link)), "number") or level
	end
	return DE.Results(id, class, quality, level), true
end

local function Percent(chance) return (("%.1f"):format(chance):gsub("%.0$", "")) .. "%" end

-- An average is no exact sum: whole silver from one silver up.
local function About(copper)
	if copper >= 100 then copper = math.floor(copper / 100 + 0.5) * 100 end
	return "about " .. ns.Money(math.floor(copper + 0.5))
end

-- { average or nil, rows = { { left, right, r, g, b } } }. price(id) -> copper for one, or nil.
function DE.Lines(results, price)
	local out, total = { rows = {} }, 0
	for _, r in ipairs(results) do
		local id, chance, low, high = r[1], r[2], r[3], r[4]
		local each = price(id)
		local count = low == high and tostring(low) or (low .. "-" .. high)
		total = total and each and total + chance / 100 * (low + high) / 2 * each or nil
		local known = ns.Data.Disenchant.MATERIALS[id]
		local name = Plain(C_Item.GetItemNameByID and C_Item.GetItemNameByID(id), "string") or known[1]
		local icon = Plain(C_Item.GetItemIconByID and C_Item.GetItemIconByID(id), "number")
		local red, green, blue = C_Item.GetItemQualityColor(known[2])
		out.rows[#out.rows + 1] = {
			("%s|cffffffff%sx|r %s"):format(icon and ("|T%d:14:14:0:0:64:64:5:59:5:59|t "):format(icon) or "", count, name),
			Percent(chance),
			red or 1, green or 1, blue or 1,
		}
	end
	out.average = total and total >= 1 and About(total) or nil
	return out
end

local cache -- finished lines per item (UI/TooltipLines.lua); the prices are read again each minute
function DE.Clear() if cache then cache:Clear() end end

-- The market price of a material from the last scan (AuctionHouse.lua A.Latest), or nil.
local function Price(id)
	local entry = ns.Auction.Latest(tostring(id))
	return entry and entry.price and entry.price > 0 and entry.price or nil
end

-- Enchanting (skill line 333) is one of the character's two main professions.
local ENCHANTING = 333
function DE.Enchanter()
	local first, second = ns.Call(GetProfessions)
	for _, index in pairs({ first or false, second or false }) do
		index = Plain(index, "number")
		if index and Plain((select(7, ns.Call(GetProfessionInfo, index))), "number") == ENCHANTING then return true end
	end
	return false
end

-- Shift pressed or let go while such a tooltip is up. Most item buttons build their tooltip again five times a second by
-- themselves (owner.UpdateTooltip), and our own windows' items answer Shift in ItemCompare.lua; a link's tooltip and the
-- rest are built again here. The key is listened to only while a tooltip that has something to show is up.
local watched, hooked = {}, {} -- tooltip -> true
local shiftWatch = CreateFrame("Frame")
local function Unwatch(tooltip)
	watched[tooltip] = nil
	if not next(watched) then shiftWatch:UnregisterEvent("MODIFIER_STATE_CHANGED") end
end
local function Watch(tooltip)
	if not tooltip.HookScript then return end
	if not hooked[tooltip] then
		hooked[tooltip] = true
		tooltip:HookScript("OnHide", Unwatch)
	end
	watched[tooltip] = true
	shiftWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
end
shiftWatch:SetScript("OnEvent", ns.Guard("auction")(function(_, _, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
	local up = {}
	for tooltip in pairs(watched) do up[#up + 1] = tooltip end
	for _, tooltip in ipairs(up) do
		local owner = tooltip:GetOwner()
		local own = type(owner) == "table" and (owner.UpdateTooltip or ns.ItemCompare.Ours(owner))
		if not tooltip:IsShown() then
			Unwatch(tooltip)
		elseif not own and tooltip.RefreshData then
			tooltip:RefreshData()
		end
	end
end))
DE.Watching = function() return shiftWatch:IsEventRegistered("MODIFIER_STATE_CHANGED"), shiftWatch end -- (the harness)

function DE.Show(tooltip, id, link)
	if not id then return end
	cache = cache or ns.TooltipLines.New()
	local key, minute = link or id, math.floor(GetServerTime() / 60)
	local record = cache:Get(key, minute, ns.Auction.HouseLabel())
	if not record then
		local results, loaded = DE.For(id, link)
		record = cache:Start(loaded and key or nil, minute, ns.Auction.HouseLabel())
		if results then
			local lines = DE.Lines(results, Price)
			local gold, white = NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR
			record:AddLine(" ")
			record:AddDoubleLine("Disenchant", lines.average or " ", gold.r, gold.g, gold.b, white.r, white.g, white.b)
			for _, row in ipairs(lines.rows) do
				record:AddDoubleLine(row[1], row[2], row[3], row[4], row[5], white.r, white.g, white.b)
			end
		end
	end
	if #record == 0 then return end
	if not DE.Enchanter() then
		Watch(tooltip)
		if not IsShiftKeyDown() then return end
	end
	ns.TooltipLines.Show(tooltip, record)
end
