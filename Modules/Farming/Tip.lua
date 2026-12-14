-- Farming's tooltips (wave 2 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md
-- "Tooltips"): GameTooltip with one grid. A title, a grey sub line, then sections, each a short gold head and lines of a
-- label left and its values right, every value column of every section lined up (one grid per tooltip), the column
-- heads grey on the section's head line, right-aligned; nothing wraps; the market facts last (listed now with a warning
-- under 5, a 7-day price line, the scan's age; no sales). Also money as the window writes it. (The item tooltip's "Farm"
-- line went in 0.99.197: where a material drops is the window's job, not every item tooltip's.)
--
-- How (as UI/TooltipModel.lua puts its model on GameTooltip): the labels are GameTooltip's own lines (AddLine, no wrap);
-- the value columns are font strings of our own on a frame of ours parented to GameTooltip, each anchored to its line's
-- left text at the column's right edge, and GameTooltip:SetMinimumWidth leaves room for them. Never
-- GameTooltip_InsertFrame (it writes GameTooltip.insertedFrames, a Blizzard table). The frame and its two hooks
-- (OnHide, OnTooltipCleared: our values go with the lines) are made at the first grid tooltip, never at login.
local _, ns = ...

local T = {}
ns.FarmTip = T

local Guard = ns.Guard("farming")
local Plain, Call = ns.Plain, ns.Call

T.GOLD = { 1, 0.82, 0 }
T.WHITE = { 1, 1, 1 }
T.GREY = { 0.62, 0.62, 0.62 }
T.ORANGE = { 1, 0.5, 0.25 }
T.GAP = 12       -- between grid columns
T.PAD = 10       -- GameTooltip's own side padding (its lines start 10 in)
T.SPARK_W, T.SPARK_H = 34, 12
T.WARN_UNDER = 5 -- listed now under this: a warning sign before the count

--------------------------------------------------------------------------------
-- Text pieces
--------------------------------------------------------------------------------

-- An icon as the game draws one in text: the baked border trimmed (4/64 each side).
function T.Icon(file, size)
	size = size or 0
	return ("|T%s:%d:%d:0:0:64:64:4:60:4:60|t"):format(tostring(file or 134400), size, size)
end

local COIN = {
	gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
	silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
	copper = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
T.COIN = COIN

-- Money as the window writes it: gold and silver, copper only under a gold ("16[g] 54[s]", "3[s] 80[c]"); "-" for none.
function T.Coins(copper)
	copper = Plain(copper, "number")
	if not copper then return "-" end
	copper = math.floor(copper + 0.5)
	local sign = copper < 0 and "-" or ""
	copper = math.abs(copper)
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local out = {}
	if g > 0 then out[#out + 1] = g .. COIN.gold end
	if s > 0 then out[#out + 1] = s .. COIN.silver end
	if g == 0 and (c > 0 or s == 0) then out[#out + 1] = c .. COIN.copper end
	return sign .. table.concat(out, " ")
end

-- The biggest coin only, rounded (the list's Gold/hr: "17[g]", "40[s]", "5[c]").
function T.MoneyWhole(copper)
	copper = Plain(copper, "number")
	if not copper then return "-" end
	if copper >= 9950 then return math.floor(copper / 10000 + 0.5) .. COIN.gold end
	if copper >= 99.5 then return math.floor(copper / 100 + 0.5) .. COIN.silver end
	return math.floor(copper + 0.5) .. COIN.copper
end

-- A percentage: one decimal under 10 ("4.5%"), whole from 10 ("31%").
function T.Percent(share)
	if not share then return "-" end
	local p = share * 100
	if p < 10 then
		local text = ("%.1f"):format(p):gsub("%.0$", "")
		return text .. "%"
	end
	return ("%d%%"):format(math.floor(p + 0.5))
end

-- A range of two shares, both written as the higher one is ("1-35%", "0.4-6.2%").
function T.Range(low, high)
	if not (low and high) then return "-" end
	local fine = high * 100 < 10
	local function P(v)
		if fine then return (("%.1f"):format(v * 100):gsub("%.0$", "")) end
		return tostring(math.floor(v * 100 + 0.5))
	end
	return P(low) .. "-" .. P(high) .. "%"
end

-- A count per hour, whole ("33/hr" is the caller's).
function T.Whole(n) if not n then return "-" end return tostring(math.floor(n + 0.5)) end

-- Seconds as the clock reads them: "42:10", "1:05:30".
function T.Clock(seconds)
	seconds = math.max(0, math.floor(seconds or 0))
	local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
	if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
	return ("%d:%02d"):format(m, s)
end

function T.Color(text, c) return ("|cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, text) end
function T.Grey(text) return T.Color(text, T.GREY) end

-- A level range coloured as Blizzard colours a level against the player's (each end on its own).
function T.Levels(lo, hi)
	if not lo then return "-" end
	local function One(level)
		local color = GetQuestDifficultyColor and Call(GetQuestDifficultyColor, level)
		if type(color) ~= "table" or not color.r then return tostring(level) end
		return T.Color(tostring(level), { color.r, color.g, color.b })
	end
	if not hi or hi == lo then return One(lo) end
	return One(lo) .. T.Color("-", T.GREY) .. One(hi)
end

-- The warning sign (few listed).
function T.Warn()
	local Hook = ns.Hook
	if Hook and Hook.Markup then return Hook.Markup("services-icon-warning", "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew", 14, 14) .. " " end
	return "! "
end

-- Listed now, with the warning under WARN_UNDER.
function T.Listed(n)
	if not n then return "-" end
	if n < T.WARN_UNDER then return T.Warn() .. n end
	return tostring(n)
end

-- "Last AH scan: 2 h ago" (the clock first), or nil without a scan.
function T.ScanLine(at)
	if not at then return nil end
	local A = ns.Auction
	local ago = A and A.AgoText and A.AgoText(at) or "?"
	return "|TInterface\\Icons\\INV_Misc_PocketWatch_01:0:0:0:0:64:64:4:60:4:60|t Last AH scan: " .. ago
end

--------------------------------------------------------------------------------
-- The grid on GameTooltip
--------------------------------------------------------------------------------

local area -- our frame on GameTooltip (made at the first grid)
local measure -- a hidden string for widths
local cells, sparks = {}, {}
local usedCells, usedSparks = 0, 0
local minWidth -- the minimum width we set (put back when the grid goes)
T.last = nil -- what the last grid drew: { title, sub, lines = { { label, cells = { text, ... }, kind } } } (docs/harness)

local function Clear()
	for i = 1, usedCells do cells[i]:Hide() end
	for i = 1, usedSparks do sparks[i]:Hide() end
	usedCells, usedSparks = 0, 0
	if minWidth and GameTooltip.GetMinimumWidth and Plain(GameTooltip:GetMinimumWidth(), "number") == minWidth then
		GameTooltip:SetMinimumWidth(0)
	end
	minWidth = nil
end

local function Area()
	if area then return area end
	area = CreateFrame("Frame", nil, GameTooltip)
	area:SetAllPoints()
	measure = area:CreateFontString(nil, "OVERLAY", "GameTooltipText")
	measure:Hide()
	GameTooltip:HookScript("OnHide", Guard(Clear))
	GameTooltip:HookScript("OnTooltipCleared", Guard(Clear))
	return area
end

local function Width(text, font)
	measure:SetFontObject(font or "GameTooltipText")
	measure:SetText(text or "")
	return Plain(measure:GetUnboundedStringWidth(), "number") or 0
end
T.Width = function(text, font) Area() return Width(text, font) end

local function Cell(font)
	usedCells = usedCells + 1
	local fs = cells[usedCells]
	if not fs then
		fs = area:CreateFontString(nil, "OVERLAY", "GameTooltipText")
		fs:SetJustifyH("RIGHT")
		fs:SetWordWrap(false)
		cells[usedCells] = fs
	end
	fs:SetFontObject(font or "GameTooltipText")
	fs:ClearAllPoints()
	fs:Show()
	return fs
end

local function Spark(values)
	usedSparks = usedSparks + 1
	local f = sparks[usedSparks]
	if not f then
		f = CreateFrame("Frame", nil, area)
		f:SetSize(T.SPARK_W, T.SPARK_H)
		f.lines = {}
		f.dot = f:CreateTexture(nil, "OVERLAY")
		f.dot:SetSize(3, 3)
		f.dot:SetColorTexture(T.GOLD[1], T.GOLD[2], T.GOLD[3], 1)
		sparks[usedSparks] = f
	end
	for _, line in ipairs(f.lines) do line:Hide() end
	local lo, hi = math.huge, -math.huge
	for _, v in ipairs(values) do lo, hi = math.min(lo, v), math.max(hi, v) end
	local n = #values
	local function Point(i)
		local x = (i - 1) * (T.SPARK_W - 2) / math.max(1, n - 1) + 1
		local y = hi > lo and 1 + (values[i] - lo) / (hi - lo) * (T.SPARK_H - 2) or T.SPARK_H / 2
		return x, y
	end
	for i = 1, n - 1 do
		local line = f.lines[i]
		if not line then
			line = f:CreateLine(nil, "OVERLAY")
			line:SetThickness(1.2)
			line:SetColorTexture(T.GOLD[1], T.GOLD[2], T.GOLD[3], 1)
			f.lines[i] = line
		end
		local x1, y1 = Point(i)
		local x2, y2 = Point(i + 1)
		line:SetStartPoint("BOTTOMLEFT", f, x1, y1)
		line:SetEndPoint("BOTTOMLEFT", f, x2, y2)
		line:Show()
	end
	local lx, ly = Point(n)
	f.dot:ClearAllPoints()
	f.dot:SetPoint("CENTER", f, "BOTTOMLEFT", lx, ly)
	f:ClearAllPoints()
	f:Show()
	return f
end

local function LeftLine(i)
	local line = GameTooltip.GetLeftLine and GameTooltip:GetLeftLine(i)
	if type(line) ~= "table" then line = rawget(_G, "GameTooltipTextLeft" .. i) end
	return line
end

-- Shows a grid tooltip on owner. spec = {
--   title = "Bay of Storms", titleColor = { r, g, b }, sub = "Azshara · Pools",
--   sections = { { head = "Each catch", cols = { "Chance", "Price", "Listed", "7 days" },
--                   rows = { { "label", "62%", "22[g] 80[s]", "4", { spark = { ... } } , color = { r, g, b } } } } },
--   foot = "Last AH scan: 2 h ago" (grey, small), lines = { "text", ... } (plain grey lines after the title) }
-- A cell is a string or { spark = { values } } (two or more), or nil (empty).
function T.Show(owner, anchor, spec)
	Area()
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	Clear()
	-- (the lines counted here: SetOwner cleared them, and only this adds)
	local count = 0
	local function Add(text, c)
		count = count + 1
		GameTooltip:AddLine(text, c and c[1], c and c[2], c and c[3])
		return count
	end
	Add(spec.title or "", spec.titleColor or T.WHITE)
	local record = { title = spec.title, sub = spec.sub, lines = {} }
	if spec.sub then Add(spec.sub, T.GREY) end
	for _, text in ipairs(spec.lines or {}) do Add(text, T.GREY) end
	-- The lines, and what goes on each in the grid.
	local grid = {}
	local ncols = 0
	for _, section in ipairs(spec.sections or {}) do
		Add(" ")
		if section.head then
			grid[#grid + 1] = { line = Add(section.head, T.GOLD), label = section.head, cells = section.cols or {}, head = true }
			ncols = math.max(ncols, #(section.cols or {}))
			record.lines[#record.lines + 1] = { label = section.head, cells = section.cols or {}, kind = "head" }
		end
		for _, row in ipairs(section.rows or {}) do
			local line = Add(row[1] or "", row.color or T.WHITE)
			local values = {}
			local n = 0
			for i = 2, 8 do if row[i] ~= nil then n = i - 1 end end
			for i = 1, n do values[i] = row[i + 1] end
			grid[#grid + 1] = { line = line, label = row[1] or "", cells = values, n = n }
			ncols = math.max(ncols, n)
			local texts = {}
			for i = 1, n do texts[i] = type(values[i]) == "table" and "spark" or values[i] or "" end
			record.lines[#record.lines + 1] = { label = row[1] or "", cells = texts, kind = "row" }
		end
	end
	if spec.foot then
		Add(" ")
		Add(spec.foot, T.GREY)
		record.foot = spec.foot
	end
	-- Column widths over the whole tooltip, then each value at its column's right edge.
	if ncols > 0 then
		local labelW, widths = 0, {}
		for c = 1, ncols do widths[c] = 0 end
		for _, g in ipairs(grid) do
			labelW = math.max(labelW, Width(g.label, "GameTooltipText"))
			for c = 1, ncols do
				local v = g.cells[c]
				local w = 0
				if type(v) == "table" then w = T.SPARK_W
				elseif v ~= nil and v ~= "" then w = Width(v, g.head and "GameFontDisableSmall" or "GameTooltipText") end
				widths[c] = math.max(widths[c], w)
			end
		end
		local rights, x = {}, labelW
		for c = 1, ncols do
			if widths[c] > 0 then x = x + T.GAP + widths[c] end
			rights[c] = x
		end
		for _, g in ipairs(grid) do
			local left = LeftLine(g.line)
			if left then
				-- (a row puts each value in the column the caller gave it: { label, nil, "120" } is the second column)
				local n = g.head and #g.cells or g.n or #g.cells
				for c = 1, n do
					local v = g.cells[c]
					local right = rights[c]
					if type(v) == "table" and v.spark and #v.spark >= 2 then
						local f = Spark(v.spark)
						f:SetPoint("RIGHT", left, "LEFT", right, 0)
					elseif v ~= nil and v ~= "" and type(v) ~= "table" then
						local fs = Cell(g.head and "GameFontDisableSmall" or "GameTooltipText")
						fs:SetText(v)
						fs:SetPoint("RIGHT", left, "LEFT", right, 0)
						if g.head then fs:SetTextColor(T.GREY[1], T.GREY[2], T.GREY[3]) else fs:SetTextColor(1, 1, 1) end
					end
				end
			end
		end
		minWidth = math.ceil(T.PAD * 2 + rights[ncols])
		if GameTooltip.SetMinimumWidth then GameTooltip:SetMinimumWidth(minWidth) end
		record.width, record.labelW, record.rights = minWidth, labelW, rights
	end
	T.last = record
	GameTooltip:Show()
	return record
end

function T.Hide(owner)
	if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

--------------------------------------------------------------------------------
-- Market facts (shared by the window's gold tooltips and the tracker's slot tooltips)
--------------------------------------------------------------------------------

-- { listed, spark = { prices } or nil, at } for an item from SpookieUI's own scans (Model.Market), or nil.
function T.Market(itemID)
	local M = ns.FarmModel
	local market = M.Market and M.Market(itemID, { history = true })
	if not market then return nil end
	local spark
	if market.days and #market.days >= 2 then
		spark = {}
		for _, d in ipairs(market.days) do spark[#spark + 1] = d.price end
	end
	return { listed = market.listed, spark = spark, at = market.at, net = market.net }
end
