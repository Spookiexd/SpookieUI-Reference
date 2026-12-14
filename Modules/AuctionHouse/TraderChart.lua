-- Trader's chart: candles of an item's lowest listing, as a trading site draws them (the user's reference, 2026-12-10:
-- a dark chart, green candles up and red down, the price scale on the right, the time under it, a cross under the
-- pointer with its price and time, the last price tagged on the scale). Built once, drawn only when its data, zoom or
-- place changes; the cross follows the pointer by itself.
--   chart = ns.TraderChart.New(parent, width, height)
--   chart:SetCandles(candles, seconds)   candles oldest first: { t, o, h, l, c, q } (TraderData.Candles), the frame's length
--   chart:SetMarks(marks)                your own purchases and sales: { { t, kind = "buy" | "sell", p, n } }, set before
--                                        SetCandles; a small diamond on the candle of its time, blue under it for a
--                                        purchase, gold over it for a sale
--   chart:SetEmpty(text)                 what to say while there is nothing to draw
-- 0.99.476 (the refinement brief, point 2): the marks, an average line (the mean close of the last AVERAGE candles,
-- drawn as a thin step on each candle) and a zoom that keeps the candle under the pointer where it is.
--   chart.onHover(candle or nil)         the candle under the pointer (the page's read-out)
-- The mouse wheel zooms (the candle's width, BAR_WIDTHS), a drag moves through time; the newest candle is at the
-- right edge until dragged away. Candles stand side by side whatever the time between them (a stretch not watched
-- takes no room), as a trading chart skips the hours a market is closed.
-- Geometry (chart units): the scale on the right SCALE_W wide, the time axis AXIS_H high at the bottom, the units
-- listed as bars in a band VOL_H high above it; the candles in the rest, PAD from its top and bottom.

local _, ns = ...

local C = {}
ns.TraderChart = C

local Guard = ns.Guard("auction trader chart")

local SCALE_W, AXIS_H, VOL_H, PAD = 58, 16, 40, 8
local BAR_WIDTHS = { 2, 3, 4, 6, 8, 11, 15, 20, 28 }
local DEFAULT_BAR = 5 -- index into BAR_WIDTHS: 8 wide
local GRID_LINES, TIME_LABELS, TIME_GAP = 5, 8, 84
local UP, DOWN = { 0.15, 0.65, 0.60 }, { 0.94, 0.33, 0.31 }
local WEB_ALPHA = 0.55
local AVERAGE, AVG_COLOR = 20, { 1, 0.82, 0.25 }
local MARKS, BUY_COLOR, SELL_COLOR = 60, { 0.35, 0.7, 1 }, { 1, 0.82, 0 }
-- (the back, edge and grid colours: the Trader's theme since 0.99.487, TraderSkin.lua)
C.BAR_WIDTHS, C.SCALE_W, C.AXIS_H, C.VOL_H = BAR_WIDTHS, SCALE_W, AXIS_H, VOL_H

-- A price on the scale: short, in the largest unit that says it ("58.5g", "85s", "12c").
function C.Short(copper)
	if copper >= 10000 then
		-- (0.99.521: never rounded up - 31g 98s 87c read "31.99g" beside "You 31.98", one price as two)
		local text = ("%.2f"):format(math.floor(copper / 100 + 0.000001) / 100):gsub("0+$", ""):gsub("%.$", "")
		return text .. "g"
	end
	if copper >= 100 then return ("%.0fs"):format(copper / 100) end
	return ("%.0fc"):format(copper)
end

-- A grid line's price: with as many decimals as the lines are apart, so no two of them read the same (0.99.521: a
-- price that hardly moved had "1.6g" at three lines).
function C.Axis(copper, step)
	if copper < 10000 or step >= 100 then return C.Short(copper) end
	local text = (step >= 10 and "%.3f" or "%.4f"):format(copper / 10000):gsub("0+$", ""):gsub("%.$", "")
	return text .. "g"
end

-- A round step for about `lines` grid lines over `range`: 1, 2 or 5 times a power of ten.
function C.NiceStep(range, lines)
	if range <= 0 then return 1 end
	local raw = range / lines
	local power = 10 ^ math.floor(math.log10(raw))
	local share = raw / power
	local nice = share <= 1 and 1 or share <= 2 and 2 or share <= 5 and 5 or 10
	return math.max(1, nice * power)
end

-- Which candles show: the last one's index and how many, for `count` candles, a plot `width` wide, candles `bar`
-- wide, `offset` candles dragged away from the right.
function C.Window(count, width, bar, offset)
	local fit = math.max(1, math.floor(width / bar))
	local last = math.max(math.min(count, 1), count - math.max(0, offset))
	local first = math.max(1, last - fit + 1)
	return first, last, fit
end

-- The mean close of the last `span` candles at each candle (nil while fewer came before): { [index] = mean }.
function C.Average(candles, span)
	local out, sum = {}, 0
	for i, c in ipairs(candles) do
		sum = sum + c.c
		if i > span then sum = sum - candles[i - span].c end
		if i >= span then out[i] = sum / span end
	end
	return out
end

-- Which candle each mark falls on: { [candle index] = { buy = { n, p, list }, sell = { n, p, list } } } (p: the mean
-- price of one; list: each price by itself, { { p, n } }, cheapest first). A mark in a stretch no candle covers is
-- left out.
function C.MarkCandles(candles, seconds, marks)
	local out = {}
	local i = 1
	for _, mark in ipairs(marks or {}) do
		while candles[i + 1] and candles[i + 1].t <= mark.t do i = i + 1 end
		local c = candles[i]
		if c and mark.t >= c.t and mark.t < c.t + seconds then
			out[i] = out[i] or {}
			local side = out[i][mark.kind] or { n = 0, sum = 0, list = {} }
			side.n, side.sum = side.n + mark.n, side.sum + mark.p * mark.n
			side.p = side.sum / side.n
			local same
			for _, e in ipairs(side.list) do
				if e.p == mark.p then same = e break end
			end
			if same then
				same.n = same.n + mark.n
			else
				side.list[#side.list + 1] = { p = mark.p, n = mark.n }
				table.sort(side.list, function(a, b) return a.p < b.p end)
			end
			out[i][mark.kind] = side
		end
	end
	return out
end

local function TimeText(at, seconds)
	if seconds >= 86400 then return (date("%d %b", at):gsub("^0", "")) end
	if seconds >= 3600 then return (date("%d %b %H:%M", at):gsub("^0", "")) end
	return date("%H:%M", at)
end
C.TimeText = TimeText

local function Solid(parent, layer, color, alpha, sub)
	local t = parent:CreateTexture(nil, layer, nil, sub or 0)
	t:SetColorTexture(color[1], color[2], color[3], alpha or color[4] or 1)
	return t
end

local function Draw(chart)
	local list, seconds = chart.candles, chart.seconds
	local plotW, plotH = chart.plotW, chart.plotH
	local bar = BAR_WIDTHS[chart.zoom]
	local first, last = C.Window(#list, plotW, bar, chart.offset)
	chart.first, chart.last, chart.bar = first, last, bar
	local shown = #list > 0 and last - first + 1 or 0
	chart.empty:SetShown(shown == 0)
	-- the price range of what shows
	-- The bars under the candles: the units SOLD in each frame where the data knows them (hours and days of web
	-- data, 0.99.475), else the units listed.
	local low, high, most, sold = math.huge, 0, 0, false
	for i = first, first + shown - 1 do
		if list[i].v ~= nil then sold = true break end
	end
	chart.barsAreSold = sold
	local function Bar(c) if sold then return c.v or 0 end return c.q or 0 end
	for i = first, first + shown - 1 do
		local c = list[i]
		if c.l < low then low = c.l end
		if c.h > high then high = c.h end
		if Bar(c) > most then most = Bar(c) end
	end
	if shown == 0 then low, high = 0, 1 end
	local span = high - low
	if span < high * 0.02 then span = math.max(2, high * 0.02) end
	low = math.max(0, low - span * 0.06)
	high = high + span * 0.06
	chart.low, chart.high = low, high
	local function Y(price) return PAD + (high - price) / (high - low) * (plotH - 2 * PAD) end
	chart.Y = Y
	-- grid lines and the scale's labels
	local step = C.NiceStep(high - low, GRID_LINES)
	local at = math.ceil(low / step) * step
	for i = 1, GRID_LINES + 2 do
		local line, label = chart.grid[i], chart.priceLabels[i]
		if shown > 0 and at <= high then
			local y = Y(at)
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", 0, -y)
			line:SetSize(plotW, 1)
			line:Show()
			label:ClearAllPoints()
			label:SetPoint("RIGHT", chart, "TOPRIGHT", -6, -y)
			label:SetText(C.Axis(at, step))
			label:Show()
			at = at + step
		else
			line:Hide()
			label:Hide()
		end
	end
	-- candles, newest at the right edge
	local prevX, prevMean -- the average line's last point (0.99.486: one joined line, was a step per candle)
	for i = 1, #chart.bars do
		local piece = chart.bars[i]
		local c = list[first + i - 1]
		if i <= shown and c then
			local color = c.c >= c.o and UP or DOWN
			local strength = c.web and WEB_ALPHA or 1 -- web data (hourly at best) is drawn dimmer than what the watch saw
			local x = plotW - (shown - i + 1) * bar
			local body = math.max(1, bar - (bar >= 4 and 2 or 1))
			local top, bottom = Y(math.max(c.o, c.c)), Y(math.min(c.o, c.c))
			piece.wick:ClearAllPoints()
			piece.wick:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", x + math.floor(body / 2), -Y(c.h))
			piece.wick:SetSize(1, math.max(1, Y(c.l) - Y(c.h)))
			piece.wick:SetColorTexture(color[1], color[2], color[3], strength)
			piece.wick:Show()
			piece.body:ClearAllPoints()
			piece.body:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", x, -top)
			piece.body:SetSize(body, math.max(1, bottom - top))
			piece.body:SetColorTexture(color[1], color[2], color[3], strength)
			piece.body:Show()
			-- the average line: from the last candle's mean to this one's, through the bodies' middles
			local mean = chart.average[first + i - 1]
			local mid = x + body / 2
			if mean and mean >= low and mean <= high and prevMean then
				piece.avg:SetStartPoint("TOPLEFT", chart.plot, prevX, -Y(prevMean))
				piece.avg:SetEndPoint("TOPLEFT", chart.plot, mid, -Y(mean))
				piece.avg:Show()
			else
				piece.avg:Hide()
			end
			if mean and mean >= low and mean <= high then prevX, prevMean = mid, mean else prevMean = nil end
			local tall = most > 0 and Bar(c) > 0 and math.max(1, Bar(c) / most * (VOL_H - 4)) or 0
			piece.vol:ClearAllPoints()
			piece.vol:SetPoint("BOTTOMLEFT", chart.volume, "BOTTOMLEFT", x, 0)
			piece.vol:SetSize(body, tall)
			piece.vol:SetColorTexture(color[1], color[2], color[3], 0.3) -- (0.99.486: quieter under the candles, was 0.45)
			piece.vol:SetShown(tall > 0)
		else
			piece.wick:Hide()
			piece.body:Hide()
			piece.vol:Hide()
			piece.avg:Hide()
		end
	end
	-- Your own purchases and sales: a mark at each price paid or got, on its candle.
	-- 0.99.498 (report 20261212-060557: "..."): there
	-- was one mark a candle, under its low for a purchase and over its high for a sale - a place, not a price, and it
	-- read as one. A price outside the scale stands at the plot's edge.
	local used = 0
	for i = 1, shown do
		local index = first + i - 1
		local on = chart.onCandle[index]
		if on then
			local x = plotW - (shown - i + 1) * bar + math.max(1, bar - (bar >= 4 and 2 or 1)) / 2
			for kind, side in pairs(on) do
				local color = kind == "buy" and BUY_COLOR or SELL_COLOR
				for _, e in ipairs(side.list) do
					used = used + 1
					local mark = chart.markPool[used]
					if mark then
						mark:SetColorTexture(color[1], color[2], color[3], 1)
						mark:ClearAllPoints()
						mark:SetPoint("CENTER", chart.plot, "TOPLEFT", x, -math.max(4, math.min(plotH - 4, Y(e.p))))
						mark:Show()
						side.shown = true
					end
				end
			end
		end
	end
	for i = used + 1, #chart.markPool do chart.markPool[i]:Hide() end
	-- the time under it: a label every TIME_GAP units, each under its candle
	local every = math.max(1, math.ceil(TIME_GAP / bar))
	local used = 0
	for i = shown, 1, -every do
		used = used + 1
		local label = chart.timeLabels[used]
		if not label then break end
		local c = list[first + i - 1]
		local x = plotW - (shown - i + 1) * bar + bar / 2
		label:ClearAllPoints()
		label:SetPoint("TOP", chart.plot, "TOPLEFT", x, -(chart.height - AXIS_H) - 2)
		label:SetText(TimeText(c.t, seconds))
		label:SetShown(x > 24 and x < plotW - 10)
		local line = chart.timeGrid[used]
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", math.floor(x), 0)
		line:SetSize(1, chart.plotH)
		line:SetShown(label:IsShown())
	end
	for i = used + 1, TIME_LABELS do chart.timeLabels[i]:Hide() if chart.timeGrid[i] then chart.timeGrid[i]:Hide() end end
	-- the last price, tagged on the scale
	local newest = list[#list]
	if newest and shown > 0 and newest.c >= low and newest.c <= high then
		local color = newest.c >= newest.o and UP or DOWN
		local y = Y(newest.c)
		chart.lastLine:ClearAllPoints()
		chart.lastLine:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", 0, -y)
		chart.lastLine:SetSize(plotW, 1)
		chart.lastLine:SetColorTexture(color[1], color[2], color[3], 0.5)
		chart.lastLine:Show()
		chart.lastTag:ClearAllPoints()
		chart.lastTag:SetPoint("RIGHT", chart, "TOPRIGHT", -1, -y)
		chart.lastTag.back:SetColorTexture(color[1], color[2], color[3], 1)
		chart.lastTag.text:SetText(C.Short(newest.c))
		chart.lastTag:Show()
	else
		chart.lastLine:Hide()
		chart.lastTag:Hide()
	end
	-- (0.99.487, sketch A) the price you would post at: a gold line in dashes and its tag under the last price's
	local yours = chart.yours
	if yours and shown > 0 and yours >= low and yours <= high then
		local y = Y(yours)
		for i, dash in ipairs(chart.yourDashes) do
			local x = (i - 1) * 9
			dash:ClearAllPoints()
			dash:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", x, -y)
			dash:SetShown(x < plotW)
		end
		local tagY = y
		if chart.lastTag:IsShown() and math.abs(Y(newest.c) - y) < 15 then tagY = Y(newest.c) + 15 end
		chart.yourTag:ClearAllPoints()
		chart.yourTag:SetPoint("RIGHT", chart, "TOPRIGHT", -1, -tagY)
		-- (to the copper's hundredth of a gold, as sketch A's "You 43.99": a price one copper under the lowest must
		-- not read as the lowest)
		local g = yours / 10000
		chart.yourTag.text:SetText("You " .. (g >= 1000 and ("%.0f"):format(math.floor(g)) or ("%.2f"):format(math.floor(yours / 100) / 100)))
		chart.yourTag:Show()
	else
		for _, dash in ipairs(chart.yourDashes) do dash:Hide() end
		chart.yourTag:Hide()
	end
end

-- The price the item's panel would post at (nil: none): drawn as a line in dashes and a tag (chart:SetYours).
local function SetYours(chart, copper)
	if chart.yours == copper then return end
	chart.yours = copper
	if chart.Y then Draw(chart) end
end

-- The candle under a place x of the plot (nil: none there).
local function CandleAt(chart, x)
	local shown = #chart.candles > 0 and chart.last - chart.first + 1 or 0
	if shown == 0 then return nil end
	local fromRight = math.floor((chart.plotW - x) / chart.bar) -- 0 = the newest
	local index = chart.last - fromRight
	if index < chart.first or index > chart.last then return nil end
	return chart.candles[index], chart.plotW - (fromRight + 1) * chart.bar + chart.bar / 2
end

local function Cross(chart)
	local over = chart.plotArea:IsMouseOver()
	local x, y
	if over then
		local scale = chart:GetEffectiveScale()
		local cx, cy = GetCursorPosition()
		x, y = cx / scale - chart:GetLeft(), chart:GetTop() - cy / scale
		over = x >= 0 and x <= chart.plotW and y >= 0 and y <= chart.plotH
	end
	if chart.dragging then
		local scale = chart:GetEffectiveScale()
		local cx = GetCursorPosition() / scale
		local moved = math.floor((cx - chart.dragX) / chart.bar + 0.5)
		local offset = math.max(0, math.min(math.max(0, #chart.candles - 3), chart.dragOffset + moved))
		if offset ~= chart.offset then
			chart.offset = offset
			Draw(chart)
		end
	end
	if not over or #chart.candles == 0 then
		if chart.crossShown then
			chart.crossShown, chart.hovered = false, nil
			chart.crossV:Hide() chart.crossH:Hide() chart.priceTag:Hide() chart.timeTag:Hide()
			if chart.onHover then chart.onHover(nil) end
		end
		return
	end
	if x == chart.crossX and y == chart.crossY and chart.crossShown then return end
	chart.crossX, chart.crossY, chart.crossShown = x, y, true
	local candle, centre = CandleAt(chart, x)
	local lineX = centre or x
	chart.crossV:ClearAllPoints()
	chart.crossV:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", lineX, 0)
	chart.crossV:SetSize(1, chart.height - AXIS_H)
	chart.crossV:Show()
	chart.crossH:ClearAllPoints()
	chart.crossH:SetPoint("TOPLEFT", chart.plot, "TOPLEFT", 0, -y)
	chart.crossH:SetSize(chart.plotW, 1)
	chart.crossH:Show()
	local price = chart.high - (y - PAD) / (chart.plotH - 2 * PAD) * (chart.high - chart.low)
	chart.priceTag:ClearAllPoints()
	chart.priceTag:SetPoint("RIGHT", chart, "TOPRIGHT", -1, -y)
	chart.priceTag.text:SetText(C.Short(math.max(0, price)))
	chart.priceTag:Show()
	if candle then
		chart.timeTag:ClearAllPoints()
		chart.timeTag:SetPoint("TOP", chart.plot, "TOPLEFT", math.max(34, math.min(chart.plotW - 34, lineX)), -(chart.height - AXIS_H))
		chart.timeTag.text:SetText(TimeText(candle.t, chart.seconds))
		chart.timeTag:Show()
	else
		chart.timeTag:Hide()
	end
	if candle ~= chart.hovered then
		chart.hovered = candle
		local index = candle and (chart.last - math.floor((chart.plotW - x) / chart.bar)) or nil
		if chart.onHover then chart.onHover(candle, index and chart.onCandle[index] or nil) end
	end
end

local function Tag(chart, color, width)
	local tag = CreateFrame("Frame", nil, chart)
	tag:SetSize(width, 14)
	tag:SetFrameLevel(chart:GetFrameLevel() + 4)
	tag.back = Solid(tag, "BACKGROUND", color, 1)
	tag.back:SetAllPoints()
	tag.text = tag:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	tag.text:SetPoint("CENTER")
	tag:Hide()
	return tag
end

function C.New(parent, width, height)
	local chart = CreateFrame("Frame", nil, parent)
	chart:SetSize(width, height)
	chart.width, chart.height = width, height
	chart.plotW, chart.plotH = width - SCALE_W, height - AXIS_H - VOL_H
	chart.candles, chart.seconds, chart.zoom, chart.offset = {}, 3600, DEFAULT_BAR, 0
	-- (0.99.487) its back, edge and lines take the Trader's theme (TraderSkin.lua: chart, chartEdge, grid)
	local Skin = ns.TraderSkin
	Skin.Fill(chart, "chartEdge", "BACKGROUND", -2)
	local back = chart:CreateTexture(nil, "BACKGROUND", nil, -1)
	back:SetPoint("TOPLEFT", 1, -1)
	back:SetPoint("BOTTOMRIGHT", -1, 1)
	Skin.OnApply(function(t) back:SetColorTexture(Skin.RGBA(t.chart)) end)
	-- the candles' room: clipped, so a candle half out at the left edge is cut, not drawn over the border
	chart.plot = CreateFrame("Frame", nil, chart)
	chart.plot:SetPoint("TOPLEFT")
	chart.plot:SetSize(chart.plotW, height)
	chart.plot:SetClipsChildren(true)
	chart.plotArea = CreateFrame("Frame", nil, chart)
	chart.plotArea:SetPoint("TOPLEFT")
	chart.plotArea:SetSize(chart.plotW, chart.plotH)
	chart.volume = CreateFrame("Frame", nil, chart.plot)
	chart.volume:SetPoint("TOPLEFT", 0, -chart.plotH)
	chart.volume:SetSize(chart.plotW, VOL_H)
	local rule = chart:CreateTexture(nil, "BORDER")
	rule:SetPoint("TOPLEFT", 0, -chart.plotH)
	rule:SetSize(chart.plotW, 1)
	local axis = chart:CreateTexture(nil, "BORDER")
	axis:SetPoint("TOPLEFT", 0, -(height - AXIS_H))
	axis:SetSize(width, 1)
	local side = chart:CreateTexture(nil, "BORDER")
	side:SetPoint("TOPLEFT", chart.plotW, 0)
	side:SetSize(1, height - AXIS_H)
	chart.grid, chart.priceLabels, chart.timeLabels, chart.bars = {}, {}, {}, {}
	for i = 1, GRID_LINES + 2 do
		chart.grid[i] = chart.plot:CreateTexture(nil, "BORDER")
		chart.priceLabels[i] = Skin.Text(chart, "GameFontDisableSmall", "muted")
	end
	for i = 1, TIME_LABELS do chart.timeLabels[i] = Skin.Text(chart, "GameFontDisableSmall", "muted") end
	-- (the grid's vertical lines at the time labels: sketch A's date lines)
	chart.timeGrid = {}
	for i = 1, TIME_LABELS do chart.timeGrid[i] = chart.plot:CreateTexture(nil, "BORDER") chart.timeGrid[i]:Hide() end
	Skin.OnApply(function(t)
		for _, tex in ipairs({ rule, axis, side }) do tex:SetColorTexture(Skin.RGBA(t.chartEdge)) end
		for _, tex in ipairs(chart.grid) do tex:SetColorTexture(Skin.RGBA(t.grid)) end
		for _, tex in ipairs(chart.timeGrid) do tex:SetColorTexture(Skin.RGBA(t.grid)) end
	end)
	for i = 1, math.ceil(chart.plotW / BAR_WIDTHS[1]) do
		chart.bars[i] = { wick = chart.plot:CreateTexture(nil, "ARTWORK", nil, 1), body = chart.plot:CreateTexture(nil, "ARTWORK", nil, 2),
			vol = chart.volume:CreateTexture(nil, "ARTWORK"), avg = chart.plot:CreateLine(nil, "ARTWORK", nil, 4) }
		local avg = chart.bars[i].avg
		avg:SetThickness(1.5)
		avg:SetColorTexture(AVG_COLOR[1], AVG_COLOR[2], AVG_COLOR[3], 0.85)
		avg:Hide()
	end
	chart.average, chart.onCandle, chart.marks, chart.markPool = {}, {}, {}, {}
	for i = 1, MARKS do
		local mark = chart.plot:CreateTexture(nil, "OVERLAY", nil, 1)
		mark:SetSize(6, 6)
		mark:SetRotation(math.rad(45))
		mark:Hide()
		chart.markPool[i] = mark
	end
	chart.lastLine = chart.plot:CreateTexture(nil, "ARTWORK", nil, 3)
	chart.lastTag = Tag(chart, UP, SCALE_W - 2)
	chart.yourDashes = {}
	for i = 1, math.ceil(chart.plotW / 9) do
		local dash = chart.plot:CreateTexture(nil, "ARTWORK", nil, 3)
		dash:SetSize(5, 1)
		dash:SetColorTexture(AVG_COLOR[1], AVG_COLOR[2], AVG_COLOR[3], 0.9)
		dash:Hide()
		chart.yourDashes[i] = dash
	end
	chart.yourTag = Tag(chart, AVG_COLOR, SCALE_W - 2)
	chart.yourTag.text:SetTextColor(0.1, 0.08, 0.03)
	chart.crossV = Solid(chart.plot, "OVERLAY", { 1, 1, 1 }, 0.3)
	chart.crossH = Solid(chart.plot, "OVERLAY", { 1, 1, 1 }, 0.3)
	chart.crossV:Hide()
	chart.crossH:Hide()
	chart.priceTag = Tag(chart, { 0.24, 0.26, 0.33 }, SCALE_W - 2)
	chart.priceTag:SetFrameLevel(chart:GetFrameLevel() + 5)
	chart.timeTag = Tag(chart, { 0.24, 0.26, 0.33 }, 76)
	chart.timeTag:SetHeight(AXIS_H - 1)
	chart.empty = chart:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	chart.empty:SetPoint("CENTER", chart.plotArea, "CENTER")
	chart.empty:SetWidth(chart.plotW - 40)
	chart.empty:SetText("No prices yet")
	chart:EnableMouse(true)
	chart:EnableMouseWheel(true)
	chart:SetScript("OnMouseWheel", Guard(function(self, delta)
		local zoom = math.max(1, math.min(#BAR_WIDTHS, self.zoom + (delta > 0 and 1 or -1)))
		if zoom ~= self.zoom then
			-- the candle under the pointer stays under it: the same share of the way from the right edge
			local fromRight
			if self.plotArea:IsMouseOver() and self.bar then
				local x = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
				fromRight = (self.plotW - x) / self.bar -- candles between the pointer and the right edge, now
				local under = self.offset + fromRight
				self.offset = math.max(0, math.min(math.max(0, #self.candles - 3), math.floor(under - (self.plotW - x) / BAR_WIDTHS[zoom] + 0.5)))
			end
			self.zoom = zoom
			Draw(self)
			self.crossX = nil
		end
	end))
	chart:SetScript("OnMouseDown", Guard(function(self, button)
		if button ~= "LeftButton" then return end
		self.dragging, self.dragX, self.dragOffset = true, GetCursorPosition() / self:GetEffectiveScale(), self.offset
	end))
	chart:SetScript("OnMouseUp", function(self) self.dragging = nil end)
	chart:SetScript("OnHide", function(self) self.dragging = nil end)
	chart:SetScript("OnUpdate", Guard(Cross))

	function chart:SetMarks(marks) self.marks = marks or {} end
	function chart:SetCandles(candles, seconds)
		local same = self.seconds == seconds and self.candles[1] and candles[1] and self.candles[1].t == candles[1].t
		self.candles, self.seconds = candles or {}, seconds or self.seconds
		self.average = C.Average(self.candles, AVERAGE)
		self.onCandle = C.MarkCandles(self.candles, self.seconds, self.marks)
		if not same then self.offset = 0 end -- another item or frame: back to the newest
		self.offset = math.max(0, math.min(math.max(0, #self.candles - 3), self.offset))
		Draw(self)
		self.crossX = nil
	end
	function chart:SetEmpty(text) self.empty:SetText(text) end
	function chart:SetYours(copper) SetYours(self, copper) end
	Draw(chart)
	return chart
end
