-- A price chart for the Prices tab once four days or more are known (docs/mockups/ah-v3.html, ah-v3-prices-5/-14/
-- -hover.png), drawn with Line regions:
--   * the x axis starts at the first known day, seven days at least, today at the right edge;
--   * the normal range: a faint band from the 25th to the 75th percentile of the day prices, the normal price (their
--     median) as a dashed line (6 on, 4 off) through it;
--   * gold day prices (each day's average of its scans, so labelled on hover; the legend's "Last scan" is the single
--     latest scan), a dot per day - orange under the low line (Sell's "low": lowPercent of the normal price) - and a
--     gold square on the latest day; a green tick at today for the lowest listing right now;
--   * a faint vertical line at today, "Today" in white under it;
--   * the calm scale (0.99.111, docs/mockups/ah-overhaul.html "Prices"): always at least the normal price -20% to +20%
--     (Sell's low line is 80% of it), widened to the data, rounded to whole 1-2-5 x 10^n copper steps; a gridline and a
--     label on every step - so 46c of movement on 5s 40c looks small (before: the data's own spread filled the chart);
--     a lone price far over the rest (G.Cap, 0.99.114) does not set the top: it sits on the top edge under a ^;
--   * what each mark means, written in the chart (GameFontHighlightSmall / GameFontDisableSmall): "Normal 5s 48c" above
--     the band and "usual 5s 40c - 5s 50c" under it, in the plot's empty start (before the first known day; with none,
--     at the plot's left and at 0.6), and "Now 5s 35c" in green under the green tick (kept clear of the day labels;
--     with no tick, over the plot's top right corner).
-- Hover snaps to the nearest day: a cursor line, a ring on its dot and a GameTooltip. A new item's chart moves the
-- day points from where the last chart had them (240 ms ease-out); everything else is redrawn in place.
-- Lines, dots and labels come from pools, reused.
--   local graph = ns.AuctionGraph.Create(parent)   graph:SetData(days, normal, lowest, { low = 0.8, animate = true,
--     now = "..." }) - now: the "Now" label's text when there is no lowest listing to tick ("...", "?", "none").
--   days: { { day = dayNumber, price = copper, scans = n }, ... } oldest first (Prices.lua day numbers; scans optional)
local _, ns = ...

local G = {}
ns.AuctionGraph = G

local P = ns.AuctionPrices
local Guard = ns.Guard("auction")
local Motion = ns.Motion
local GOLD = { 1, 0.82, 0 }
local ORANGE = { 1, 0.5, 0.25 }
local GREEN = { 0.1, 1, 0.1 }
local GRID = { 1, 1, 1, 0.06 }
local BASE = { 1, 1, 1, 0.22 } -- the bottom gridline and the day ticks
local DASH = { 0.9, 0.9, 0.9, 0.7 }
local TODAY_LINE = { 1, 1, 1, 0.14 }
local PAD_LEFT, PAD_BOTTOM, PAD_TOP, PAD_RIGHT = 66, 26, 10, 18
local MIN_SPAN = 7 -- days the x axis covers at least
local MOVE = 0.24 -- the day points' move to a new item's chart
local LABEL_ROOM = 120 -- the plot's empty start the normal labels need (else they sit under the line, at 0.6)
local NOW_CLEAR = 16 -- the Now label's top at least this far over the axis (the day labels sit 9 under it)
-- The Normal / usual labels: LABEL_H high (GameFontHighlightSmall / DisableSmall, 10 + leading), the lower one's bottom
-- at least LABEL_FLOOR over the axis.
local LABEL_H, LABEL_FLOOR = 12, 3
local MIDDOT = string.char(194, 183)

-- "3 Oct", without the leading zero date() gives.
function G.DateText(day)
	return (date("%d %b", P.Midday(day)):gsub("^0", ""))
end

-- The calm price scale: the normal price -20% to +20% at least (CALM), widened to the data (low, high); the step is
-- the first 1-2-5 x 10^n copper value of at least a third of the span; bottom and top on whole steps. Every label is
-- a multiple of the step, so in full coins no two read the same. Without a normal price: the data's middle.
local CALM = 0.2
function G.Scale(low, high, normal)
	normal = normal or (low + high) / 2
	low, high = math.min(low, normal * (1 - CALM)), math.max(high, normal * (1 + CALM))
	local raw, magnitude, step = math.max(high - low, 1) / 3, 1, nil
	while not step do
		for _, factor in ipairs({ 1, 2, 5 }) do
			if factor * magnitude >= raw then step = factor * magnitude break end
		end
		magnitude = magnitude * 10
	end
	local bottom = math.max(0, math.floor(low / step) * step)
	local top = math.ceil(high / step) * step
	if top <= bottom then top = bottom + step end
	return bottom, top, step
end

-- The highest price the scale makes room for (0.99.114, the user 2026-11-15: one early high price flattened the whole
-- chart, the ±20% minimum did not help). Tukey's upper fence over the day prices - the upper quartile plus 1.5 times
-- the middle half's spread, at least 25% over the upper quartile - but never under one of the last RECENT days, so a
-- real rise now is never cut. Chosen over a percentile scale: it works from four days, cuts only what stands far out,
-- and leaves an ordinary chart exactly as it was. A day above it is drawn on the top edge with a mark (^); its
-- tooltip says its real price. sorted: the day prices sorted; days: oldest first.
local RECENT = 3
function G.Cap(sorted, days)
	local n = #sorted
	if n < 4 then return math.huge end
	local q1, q3 = G.Percentile(sorted, 0.25), G.Percentile(sorted, 0.75)
	local cap = math.max(q3 + 1.5 * (q3 - q1), q3 * 1.25)
	for i = math.max(1, #days - RECENT + 1), #days do cap = math.max(cap, days[i].price) end
	return cap
end

-- The p-th share (0..1) of a sorted list, between neighbours (the mockup's percentile).
function G.Percentile(sorted, p)
	local n = #sorted
	if n == 0 then return nil end
	local x = (n - 1) * p
	local i = math.floor(x)
	local low, high = sorted[i + 1], sorted[math.min(i + 2, n)]
	return low + (high - low) * (x - i)
end

-- The x axis: from the first known day (MIN_SPAN days at least) to today, or to the last day when a stored day lies
-- ahead of today (a player west of UTC, Prices.lua).
function G.Axis(days, today)
	local last = math.max(today, days[#days] and days[#days].day or today)
	local first = days[1] and days[1].day or last
	local span = math.max(MIN_SPAN, last - first + 1)
	return last - span + 1, last
end

local methods = {}

function methods:Line()
	self.used = self.used + 1
	local line = self.lines[self.used]
	if not line then
		line = self.plot:CreateLine(nil, "ARTWORK")
		self.lines[self.used] = line
	end
	line:Show()
	return line
end

function methods:Dot(color)
	self.dotUsed = self.dotUsed + 1
	local dot = self.dots[self.dotUsed]
	if not dot then
		dot = self.plot:CreateTexture(nil, "OVERLAY")
		dot:SetSize(4, 4)
		self.dots[self.dotUsed] = dot
	end
	dot:SetColorTexture(color[1], color[2], color[3])
	dot:Show()
	return dot
end

function methods:Label(text, font, point, x, y)
	self.labelUsed = self.labelUsed + 1
	local label = self.labels[self.labelUsed]
	if not label then
		label = self.frame:CreateFontString(nil, "OVERLAY", font)
		self.labels[self.labelUsed] = label
	end
	label:SetFontObject(font)
	label:ClearAllPoints()
	label:SetPoint(point, self.plot, "BOTTOMLEFT", x, y)
	label:SetText(text)
	-- A pooled label takes its font's own colour again (the Now label is set green after this).
	local object = _G[font]
	if type(object) == "table" and object.GetTextColor then label:SetTextColor(object:GetTextColor()) end
	label:SetAlpha(1)
	label:Show()
	return label
end

local function Place(line, x1, y1, x2, y2, plot)
	line:SetStartPoint("BOTTOMLEFT", plot, x1, y1)
	line:SetEndPoint("BOTTOMLEFT", plot, x2, y2)
end

function methods:Segment(x1, y1, x2, y2, color, thickness)
	local line = self:Line()
	line:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
	line:SetThickness(thickness or 2)
	Place(line, x1, y1, x2, y2, self.plot)
	return line
end

function methods:Clear()
	for i = 1, #self.lines do self.lines[i]:Hide() end
	for i = 1, #self.labels do self.labels[i]:Hide() end
	for i = 1, #self.dots do self.dots[i]:Hide() end
	self.used, self.labelUsed, self.dotUsed = 0, 0, 0
	self.today:Hide()
	self.todayEdge:Hide()
	self.band:Hide()
	self.cursor:Hide()
	self.ring:Hide()
	self.hovered = nil
	self.points = {}
end

-- Nothing drawn and nothing remembered: the next chart is drawn in place (the Prices tab shows a card meanwhile).
function methods:Reset()
	Motion.Stop(self, "move")
	self:Clear()
	self.data, self.lastY = nil, nil
end

-- opts.low: the low line as a share of the normal price (dots under it are orange); opts.animate: the day points move
-- from the last chart's places (a new item chosen; a refill or a new size redraws in place).
function methods:SetData(days, normal, lowest, opts)
	opts = opts or {}
	Motion.Stop(self, "move")
	self:Clear()
	self.days, self.normal, self.low = days, normal, opts.low
	self.data = { days, normal, lowest, { low = opts.low, now = opts.now } } -- redrawn by OnSizeChanged, in place
	local width, height = self.plot:GetWidth(), self.plot:GetHeight()
	-- Not laid out yet (the first SetData can run before the plot has a size): OnSizeChanged draws it.
	if width <= 0 or height <= 0 or not days or #days == 0 then return end
	local low, high = math.huge, 0
	local sorted = {}
	for i, d in ipairs(days) do sorted[i] = d.price end
	table.sort(sorted)
	local cap = G.Cap(sorted, days)
	self.cap = cap -- docs/harness/ahlook.lua
	for _, d in ipairs(days) do
		local price = math.min(d.price, cap)
		low, high = math.min(low, price), math.max(high, price)
	end
	for _, v in ipairs({ normal, lowest }) do
		if v then low, high = math.min(low, v), math.max(high, v) end
	end
	local bottom, top, step = G.Scale(low, high, normal)
	self.bottom, self.top, self.step = bottom, top, step -- docs/harness/ahlook.lua
	local function Y(price) return (price - bottom) / (top - bottom) * height end
	local function Clamp(y) return math.max(0, math.min(height, y)) end
	local today = P.Day(GetServerTime())
	local first, last = G.Axis(days, today)
	self.first, self.last = first, last -- docs/harness/run.lua
	local function X(day) return (day - first) / (last - first) * width end
	-- The normal range: the middle half of the known days, one faint texture under everything else.
	local bandTop, bandBottom = Clamp(Y(G.Percentile(sorted, 0.75))), Clamp(Y(G.Percentile(sorted, 0.25)))
	self.band:ClearAllPoints()
	self.band:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", 0, bandBottom)
	self.band:SetSize(width, math.max(1, bandTop - bandBottom))
	self.band:Show()
	-- Grid and price labels (no vertical axis line): a line and a label on every step.
	self.scaleLabels = {}
	for value = bottom, top + step / 2, step do
		self:Segment(0, Y(value), width, Y(value), value == bottom and BASE or GRID, 1)
		self.scaleLabels[#self.scaleLabels + 1] = self:Label(GetMoneyString(value, true), "Number13FontWhite", "RIGHT", -8, Y(value))
	end
	-- Today: a faint line through the plot; the normal price dashed.
	self:Segment(X(today), 0, X(today), height, TODAY_LINE, 1)
	if normal then
		local y = Y(normal)
		for x = 0, width, 10 do self:Segment(x, y, math.min(x + 6, width), y, DASH, 1) end
	end
	-- A tick per day; labels every other day on a week, every fourth on a longer axis, counted back from the end.
	-- The first day gets none, so it sits clear of the price labels.
	local span = last - first + 1
	for day = first, last do self:Segment(X(day), -1, X(day), -5, BASE, 1) end
	for back = 0, span - 2, span > MIN_SPAN and 4 or 2 do
		local day = last - back
		local isToday = day == today
		self:Label(isToday and "Today" or G.DateText(day), isToday and "GameFontHighlightSmall" or "GameFontDisableSmall", "TOP", X(day), -9)
	end
	-- Day prices, oldest first; days before the axis (none after Prices.lua's DropOld) are left out. A day over the top
	-- (G.Cap) sits on the top edge under a small ^.
	self.clipped = 0
	for _, d in ipairs(days) do
		if d.day >= first and d.day <= last then
			local y = Y(d.price)
			if y > height then
				y = height
				self.clipped = self.clipped + 1
				local x = X(d.day)
				self:Segment(x - 4, height - 7, x, height - 2, GOLD, 1)
				self:Segment(x, height - 2, x + 4, height - 7, GOLD, 1)
			end
			self.points[#self.points + 1] = { x = X(d.day), y = y, day = d }
		end
	end
	local points = self.points
	local lowLine = normal and opts.low and normal * opts.low
	local segments, dots = {}, {}
	for i, point in ipairs(points) do
		if i > 1 then segments[#segments + 1] = { line = self:Segment(0, 0, 0, 0, GOLD, 2), a = i - 1, b = i } end
		if i < #points then
			dots[#dots + 1] = { dot = self:Dot(lowLine and point.day.price < lowLine and ORANGE or GOLD), i = i }
		end
	end
	if lowest then self:Segment(X(today) - 7, Y(lowest), X(today) + 7, Y(lowest), GREEN, 2) end
	-- What the marks mean, in the chart: the normal price above the band, the normal range under it, in the plot's
	-- empty start (before the first day drawn); "Now" under the green tick (or, with nothing to tick, at the right
	-- under the axis line's end).
	local p25, p75 = G.Percentile(sorted, 0.25), G.Percentile(sorted, 0.75)
	local firstX = #points > 0 and points[1].x or width
	local crowded = firstX < LABEL_ROOM
	self.normalLabel, self.rangeLabel = nil, nil
	if normal then
		-- Never on the axis or the day labels under it (0.99.114, the user 2026-11-15: "usual" sat on the zero line and
		-- ran into the dates when the band lay low): "usual" at least LABEL_FLOOR over the axis, "Normal" over it and
		-- under the plot's top; no room for both: one line, "Normal 5s 48c · usual 5s 40c - 5s 50c".
		local normalText = "Normal " .. GetMoneyString(math.floor(normal + 0.5), true)
		local rangeText = ("usual %s - %s"):format(GetMoneyString(math.floor(p25 + 0.5), true), GetMoneyString(math.floor(p75 + 0.5), true))
		local rangeTop = math.max(bandBottom - 3, LABEL_FLOOR + LABEL_H)
		local normalBottom = math.min(math.max(bandTop + 3, rangeTop + 2), height - LABEL_H)
		if normalBottom >= rangeTop + 2 then
			self.normalLabel = self:Label(normalText, "GameFontHighlightSmall", "BOTTOMLEFT", 6, normalBottom)
			self.rangeLabel = self:Label(rangeText, "GameFontDisableSmall", "TOPLEFT", 6, rangeTop)
		else
			self.normalLabel = self:Label(normalText .. " |cff808080" .. MIDDOT .. " " .. rangeText .. "|r", "GameFontHighlightSmall", "BOTTOMLEFT", 6, math.max(LABEL_FLOOR, math.min(bandTop + 3, height - LABEL_H)))
			self.rangeLabel = self.normalLabel
		end
		if crowded then self.normalLabel:SetAlpha(0.6) self.rangeLabel:SetAlpha(0.6) end
	end
	local nowText = lowest and GetMoneyString(math.floor(lowest + 0.5), true) or opts.now
	self.nowLabel = nil
	if nowText then
		-- Never on the day labels under the axis (review 0.99.111): under the tick but at least NOW_CLEAR over the axis;
		-- with no tick ("...", "?", "none"; every chart opens with "...") over the plot's top right corner.
		if lowest then
			self.nowLabel = self:Label("Now " .. nowText, "GameFontHighlightSmall", "TOPRIGHT", math.min(width, X(today) + 7), math.max(Y(lowest) - 6, NOW_CLEAR))
		else
			self.nowLabel = self:Label("Now " .. nowText, "GameFontHighlightSmall", "BOTTOMRIGHT", width, height + 2)
		end
		self.nowLabel:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
	end
	-- Where each point starts: the y the last chart had for the same day, else its own (it does not move).
	local from = {}
	local previous = opts.animate and self.lastY
	for i, point in ipairs(points) do from[i] = previous and previous[point.day.day] or point.y end
	local plot, square, edge = self.plot, self.today, self.todayEdge
	local function Move(p)
		local function At(i) return from[i] + (points[i].y - from[i]) * p end
		for _, s in ipairs(segments) do Place(s.line, points[s.a].x, At(s.a), points[s.b].x, At(s.b), plot) end
		for _, d in ipairs(dots) do
			d.dot:ClearAllPoints()
			d.dot:SetPoint("CENTER", plot, "BOTTOMLEFT", points[d.i].x, At(d.i))
		end
		local n = #points
		if n > 0 then
			for _, mark in ipairs({ edge, square }) do
				mark:ClearAllPoints()
				mark:SetPoint("CENTER", plot, "BOTTOMLEFT", points[n].x, At(n))
				mark:Show()
			end
		end
	end
	local moved
	for i, point in ipairs(points) do if from[i] ~= point.y then moved = true break end end
	if moved then Motion.Run(self, "move", MOVE, 0, Move, nil, Motion.EaseOut) else Move(1) end
	self.lastY = {}
	for _, point in ipairs(points) do self.lastY[point.day.day] = point.y end
end

-- Hover: the nearest day, snapped (no slide: it follows the pointer); a ring on its dot (the latest day has the
-- square); the tooltip names the day, its average, how it sits against the normal price and how many scans made it.
local function OnUpdate(self)
	local graph = self.graph
	if not (graph.points and #graph.points > 0) then return end
	local x = select(1, GetCursorPosition()) / self:GetEffectiveScale() - self:GetLeft()
	local best, distance = nil, math.huge
	for _, point in ipairs(graph.points) do
		local d = math.abs(point.x - x)
		if d < distance then best, distance = point, d end
	end
	if best == graph.hovered then return end
	graph.hovered = best
	graph.cursor:ClearAllPoints()
	graph.cursor:SetStartPoint("BOTTOMLEFT", self, best.x, 0)
	graph.cursor:SetEndPoint("BOTTOMLEFT", self, best.x, self:GetHeight())
	graph.cursor:Show()
	graph.ring:ClearAllPoints()
	graph.ring:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, best.y)
	graph.ring:SetShown(best ~= graph.points[#graph.points])
	G.Tooltip(self, best.day, graph.normal, graph.low)
end

-- The hover tooltip (docs/harness/run.lua reads its lines).
function G.Tooltip(owner, day, normal, low)
	local today = P.Day(GetServerTime())
	local title = day.day == today and ("Today, " .. G.DateText(day.day)) or (date("%A ", P.Midday(day.day)) .. G.DateText(day.day))
	-- Beside the AH window: at the pointer it covered the next days' points and the Now mark it is compared with.
	if ns.Auction and ns.Auction.TipBeside then ns.Auction.TipBeside(owner) else GameTooltip:SetOwner(owner, "ANCHOR_CURSOR") end
	GameTooltip:AddLine(title, 1, 1, 1)
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	GameTooltip:AddDoubleLine("Day average", GetMoneyString(day.price, true), r, g, b, 1, 1, 1)
	if normal and normal > 0 then
		local pct = math.floor(day.price / normal * 100 + 0.5)
		if low and pct < low * 100 then
			GameTooltip:AddLine(("%d%% of the normal price"):format(pct), ORANGE[1], ORANGE[2], ORANGE[3])
		elseif pct > 100 then
			GameTooltip:AddLine(("%d%% over the normal price"):format(pct - 100), 1, 1, 1)
		elseif pct < 100 then
			GameTooltip:AddLine(("%d%% under the normal price"):format(100 - pct), 1, 1, 1)
		else
			GameTooltip:AddLine("The normal price", 1, 1, 1)
		end
	end
	if day.scans then
		GameTooltip:AddLine(("%d scan%s that day"):format(day.scans, day.scans == 1 and "" or "s"), 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

function G.Create(parent)
	local graph = setmetatable({ lines = {}, labels = {}, dots = {}, used = 0, labelUsed = 0, dotUsed = 0, points = {} },
		{ __index = methods })
	local frame = CreateFrame("Frame", nil, parent)
	graph.frame = frame
	local plot = CreateFrame("Frame", nil, frame)
	plot:SetPoint("TOPLEFT", PAD_LEFT, -PAD_TOP)
	plot:SetPoint("BOTTOMRIGHT", -PAD_RIGHT, PAD_BOTTOM)
	plot.graph = graph
	graph.plot = plot
	graph.band = plot:CreateTexture(nil, "BACKGROUND")
	graph.band:SetColorTexture(1, 1, 1, 0.06)
	graph.band:Hide()
	-- The latest day: a 7-unit gold square with a 1-unit black edge.
	graph.todayEdge = plot:CreateTexture(nil, "OVERLAY", nil, 1)
	graph.todayEdge:SetSize(9, 9)
	graph.todayEdge:SetColorTexture(0, 0, 0)
	graph.today = plot:CreateTexture(nil, "OVERLAY", nil, 2)
	graph.today:SetSize(7, 7)
	graph.today:SetColorTexture(GOLD[1], GOLD[2], GOLD[3])
	graph.cursor = plot:CreateLine(nil, "OVERLAY")
	graph.cursor:SetThickness(1)
	graph.cursor:SetColorTexture(1, 1, 1, 0.35)
	graph.cursor:Hide()
	-- The hover ring: a 1-unit white square outline, 8 wide, around the day's dot.
	local ring = CreateFrame("Frame", nil, plot)
	ring:SetSize(8, 8)
	ring:SetFrameLevel(plot:GetFrameLevel() + 2)
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 },
		{ "TOPLEFT", "BOTTOMLEFT", 1, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 1, nil } }) do
		local edge = ring:CreateTexture(nil, "OVERLAY")
		edge:SetColorTexture(1, 1, 1, 1)
		edge:SetPoint(side[1])
		edge:SetPoint(side[2])
		if side[3] then edge:SetWidth(side[3]) else edge:SetHeight(side[4]) end
	end
	ring:Hide()
	graph.ring = ring
	plot:EnableMouse(true)
	local hover = Guard(OnUpdate)
	plot:SetScript("OnUpdate", function(self) if self:IsMouseOver() then hover(self) end end)
	plot:SetScript("OnLeave", function()
		graph.hovered = nil
		graph.cursor:Hide()
		graph.ring:Hide()
		GameTooltip:Hide()
	end)
	-- Positions are absolute offsets, so a new size (first layout, window resize) redraws the last data in place.
	plot:SetScript("OnSizeChanged", Guard(function()
		if graph.data then graph:SetData(graph.data[1], graph.data[2], graph.data[3], graph.data[4]) end
	end))
	return graph
end
