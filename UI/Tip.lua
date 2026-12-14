-- A light text tooltip of our own (2026-10-11; the user: "...", after the XP bars' hover panels). For SpookieUI's own text tips only: anything that shows an item, a spell
-- or a link (SetHyperlink, SetItemByID, ...) stays on GameTooltip, and GameTooltip itself is never restyled.
--
--   ns.Tip:Show(owner, anchor, spec)   anchor: "ANCHOR_RIGHT" / "ANCHOR_LEFT" / "ANCHOR_TOP" / "ANCHOR_BOTTOM"
--                                      (GameTooltip's meaning), or { point, relativePoint, x, y } on the owner
--   ns.Tip:Hide(owner)                 hides it when that owner shows it (no owner: whoever does)
--   ns.Tip:IsOwned(owner)
--
-- spec = {
--   title = "Everyday Etiquette",                       -- GameFontNormal gold (titleColor = a colour to change it)
--   lines = { "Azshara, Haldarr Encampment", { text = "...", color = "warn" }, ... },  -- body, GameFontHighlightSmall
--   steps = { { text = "Flight master: Orgrimmar", state = "current" | "done" | nil }, ... },  -- numbered list
--   after = { ... },                                      -- lines under the steps, as lines
--   hints = { "Right-click: stop · Drag: move", ... },   -- the muted foot under a hairline
-- }
-- A line is a string (white) or { text, color }: color is a key of COLORS or { r, g, b }. lines' first entry under
-- a title reads as its subtitle when given color = "line".
--
-- Look (Blizzard's tooltip, lighter): a dark translucent slate fill, a hairline edge, a 1-unit gold line along the
-- top with a faint gold glow under it; the title in gold, the body in white small text, step numbers in a muted
-- column (the current one gold, done steps dimmed), hints at the foot in grey. Width from the longest line (MIN_W ..
-- MAX_W; longer lines wrap), height from the text. TOOLTIP strata, clamped to the screen, never takes the mouse.
-- Arrives with a 0.1 s fade (none with Reduce motion), leaves at once, and goes with its owner when the owner hides.

local _, ns = ...

local Tip = {}
ns.Tip = Tip

local PAD_X, PAD_TOP, PAD_BOTTOM = 10, 9, 8
local MIN_W, MAX_W = 100, 300
local TITLE_GAP, LINE_GAP, SECTION_GAP = 3, 2, 6
local NUM_GAP = 6 -- between the number column and its step
local RULE_ABOVE, RULE_BELOW = 6, 5
local FADE = 0.1
Tip.PAD_X, Tip.MIN_W, Tip.MAX_W = PAD_X, MIN_W, MAX_W

local frame
local owner
local pools = { title = {}, body = {}, num = {}, hint = {} }
local used = { title = 0, body = 0, num = 0, hint = 0 }
local hooked = setmetatable({}, { __mode = "k" })

-- Blizzard's font colour globals when the client has them, else their values.
local function GlobalColor(name, r, g, b)
	local color = rawget(_G, name)
	if type(color) == "table" and type(color.r) == "number" then return { color.r, color.g, color.b } end
	return { r, g, b }
end

local COLORS
local function Colors()
	if COLORS then return COLORS end
	COLORS = {
		white = GlobalColor("HIGHLIGHT_FONT_COLOR", 1, 1, 1),
		gold = GlobalColor("NORMAL_FONT_COLOR", 1, 0.82, 0),
		grey = GlobalColor("DISABLED_FONT_COLOR", 0.5, 0.5, 0.5),
		green = GlobalColor("GREEN_FONT_COLOR", 0.1, 1, 0.1),
		line = { 0.80, 0.81, 0.83 }, -- a subtitle, a place: lighter than the body
		muted = { 0.62, 0.64, 0.67 }, -- the number column, the foot
		dim = { 0.45, 0.47, 0.50 }, -- done steps
		warn = { 1, 0.5, 0.35 }, -- "no way there": the light red of the arrow's tip before
	}
	return COLORS
end

local function ColorOf(color, default)
	if type(color) == "table" and type(color[1]) == "number" then return color end
	return Colors()[color or default] or Colors()[default]
end

local function Build()
	frame = CreateFrame("Frame", "SpookieUITip", UIParent)
	frame:SetFrameStrata("TOOLTIP")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(false)
	frame:SetSize(MIN_W, 24)
	frame:Hide()
	-- Fill: dark slate, a little see-through.
	frame.fill = frame:CreateTexture(nil, "BACKGROUND")
	frame.fill:SetAllPoints()
	frame.fill:SetColorTexture(0.050, 0.055, 0.066, 0.92)
	-- Hairline edge.
	frame.edges = {}
	for i, spec in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local edge = frame:CreateTexture(nil, "BORDER")
		edge:SetColorTexture(1, 1, 1, 0.10)
		edge:SetPoint(spec[1])
		edge:SetPoint(spec[2])
		if spec[3] then edge:SetHeight(1) else edge:SetWidth(1) end
		frame.edges[i] = edge
	end
	-- The gold line along the top (over the hairline there) and its glow (a vertical gradient; left out where SetGradient refuses).
	local gold = Colors().gold
	frame.accent = frame:CreateTexture(nil, "ARTWORK")
	frame.accent:SetPoint("TOPLEFT")
	frame.accent:SetPoint("TOPRIGHT")
	frame.accent:SetHeight(1)
	frame.accent:SetColorTexture(gold[1], gold[2], gold[3], 0.70)
	frame.glow = frame:CreateTexture(nil, "BORDER", nil, 1)
	frame.glow:SetPoint("TOPLEFT", 1, -1)
	frame.glow:SetPoint("TOPRIGHT", -1, -1)
	frame.glow:SetHeight(12)
	frame.glow:SetColorTexture(1, 1, 1, 1)
	local okGradient = CreateColor and pcall(frame.glow.SetGradient, frame.glow, "VERTICAL",
		CreateColor(gold[1], gold[2], gold[3], 0), CreateColor(gold[1], gold[2], gold[3], 0.08))
	if not okGradient then frame.glow:Hide() end
	-- The foot's hairline.
	frame.rule = frame:CreateTexture(nil, "ARTWORK")
	frame.rule:SetHeight(1)
	frame.rule:SetColorTexture(1, 1, 1, 0.10)
	frame.rule:Hide()
	-- It goes with the frame it hangs on.
	frame:SetScript("OnHide", function() owner = nil end)
end

local FONTS = { title = "GameFontNormal", body = "GameFontHighlightSmall", num = "GameFontDisableSmall", hint = "GameFontDisableSmall" }

local function Take(kind)
	used[kind] = used[kind] + 1
	local fs = pools[kind][used[kind]]
	if not fs then
		fs = frame:CreateFontString(nil, "OVERLAY", FONTS[kind])
		fs:SetJustifyH(kind == "num" and "RIGHT" or "LEFT")
		fs:SetJustifyV("TOP")
		fs:SetWordWrap(kind ~= "num")
		pools[kind][used[kind]] = fs
	end
	fs:ClearAllPoints()
	fs:Show()
	return fs
end

local function NaturalWidth(fs)
	local ok, width = pcall(fs.GetUnboundedStringWidth, fs)
	if not (ok and type(width) == "number") then ok, width = pcall(fs.GetStringWidth, fs) end
	return (ok and type(width) == "number") and math.ceil(width) or 0
end

local function Height(fs)
	local ok, height = pcall(fs.GetStringHeight, fs)
	return (ok and type(height) == "number" and height > 0) and height or 12
end

local function Paint(fs, color, alpha)
	fs:SetTextColor(color[1], color[2], color[3], alpha or 1)
end

local function LineText(entry)
	if type(entry) == "table" then return entry.text or entry[1], entry.color end
	return entry, nil
end

-- Lays the spec out: every string set and measured first (the width is the longest line's), then placed top-down at
-- that width (wrapped ones take their lines' height).
local function Layout(spec)
	for kind in pairs(used) do used[kind] = 0 end
	local rows, widest = {}, 0
	local function Add(row, natural)
		rows[#rows + 1] = row
		if natural > widest then widest = natural end
	end
	if spec.title and spec.title ~= "" then
		local fs = Take("title")
		fs:SetWidth(0)
		fs:SetText(spec.title)
		Paint(fs, ColorOf(spec.titleColor, "gold"))
		Add({ kind = "text", fs = fs, gap = 0 }, NaturalWidth(fs))
	end
	local function Lines(list, firstGap)
		for index, entry in ipairs(list or {}) do
			local text, color = LineText(entry)
			if text and text ~= "" then
				local fs = Take("body")
				fs:SetWidth(0)
				fs:SetText(text)
				Paint(fs, ColorOf(color, "white"))
				Add({ kind = "text", fs = fs, gap = #rows == 0 and 0 or (index == 1 and firstGap or LINE_GAP) }, NaturalWidth(fs))
			end
		end
	end
	Lines(spec.lines, TITLE_GAP)
	if spec.steps and #spec.steps > 0 then
		local nums, numW = {}, 0
		for i in ipairs(spec.steps) do
			local fs = Take("num")
			fs:SetWidth(0)
			fs:SetText(i .. ".")
			nums[i] = fs
			numW = math.max(numW, NaturalWidth(fs))
		end
		for i, step in ipairs(spec.steps) do
			local text = type(step) == "table" and (step.text or step[1]) or step
			local state = type(step) == "table" and step.state or nil
			local fs = Take("body")
			fs:SetWidth(0)
			fs:SetText(text or "")
			local num = nums[i]
			if state == "current" then
				Paint(fs, Colors().white)
				Paint(num, Colors().gold)
			elseif state == "done" then
				Paint(fs, Colors().dim)
				Paint(num, Colors().dim)
			else
				Paint(fs, Colors().line)
				Paint(num, Colors().muted)
			end
			Add({ kind = "step", fs = fs, num = num, numW = numW, gap = #rows == 0 and 0 or (i == 1 and SECTION_GAP or LINE_GAP) },
				numW + NUM_GAP + NaturalWidth(fs))
		end
	end
	Lines(spec.after, SECTION_GAP)
	local hints = {}
	for _, hint in ipairs(spec.hints or {}) do
		if hint and hint ~= "" then hints[#hints + 1] = hint end
	end
	for index, hint in ipairs(hints) do
		local fs = Take("hint")
		fs:SetWidth(0)
		fs:SetText(hint)
		Paint(fs, Colors().muted)
		Add({ kind = "hint", fs = fs, first = index == 1, gap = index == 1 and 0 or 1 }, NaturalWidth(fs))
	end

	local width = math.max(MIN_W, math.min(MAX_W, widest + 1)) -- a unit to spare: a line exactly its width may wrap
	local y = PAD_TOP
	frame.rule:Hide()
	for index, row in ipairs(rows) do
		if row.kind == "hint" and row.first then
			if index > 1 then
				y = y + RULE_ABOVE
				frame.rule:ClearAllPoints()
				frame.rule:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_X, -y)
				frame.rule:SetWidth(width)
				frame.rule:Show()
				y = y + 1 + RULE_BELOW
			end
		else
			y = y + row.gap
		end
		if row.kind == "step" then
			row.num:SetWidth(row.numW)
			row.num:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_X, -y)
			row.fs:SetWidth(width - row.numW - NUM_GAP)
			row.fs:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_X + row.numW + NUM_GAP, -y)
		else
			row.fs:SetWidth(width)
			row.fs:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_X, -y)
		end
		y = y + Height(row.fs)
	end
	y = y + PAD_BOTTOM
	for kind, list in pairs(pools) do
		for i = used[kind] + 1, #list do list[i]:Hide() list[i]:SetText("") end
	end
	frame:SetSize(width + 2 * PAD_X, math.max(y, PAD_TOP + PAD_BOTTOM + 12))
end

local ANCHORS = {
	ANCHOR_RIGHT = { "BOTTOMLEFT", "TOPRIGHT", 0, 0 },
	ANCHOR_LEFT = { "BOTTOMRIGHT", "TOPLEFT", 0, 0 },
	ANCHOR_TOP = { "BOTTOM", "TOP", 0, 4 },
	ANCHOR_BOTTOM = { "TOP", "BOTTOM", 0, -4 },
	ANCHOR_BOTTOMRIGHT = { "TOPLEFT", "BOTTOMRIGHT", 0, -4 },
	ANCHOR_BOTTOMLEFT = { "TOPRIGHT", "BOTTOMLEFT", 0, -4 },
}

function Tip:Show(who, anchor, spec)
	if type(who) ~= "table" or type(spec) ~= "table" then return end
	if not frame then Build() end
	local again = frame:IsShown() and owner == who
	owner = who
	Layout(spec)
	local place = type(anchor) == "table" and anchor or ANCHORS[anchor or "ANCHOR_RIGHT"] or ANCHORS.ANCHOR_RIGHT
	frame:ClearAllPoints()
	frame:SetPoint(place[1], who, place[2] or place[1], place[3] or 0, place[4] or 0)
	if who.HookScript and not hooked[who] then
		hooked[who] = true
		who:HookScript("OnHide", function(self) Tip:Hide(self) end) -- own frames only (the owners of our tips)
	end
	frame:Show()
	-- The fade only on arrival: a tip redrawn under the pointer stays as it is.
	if again then return end
	local Motion = ns.Motion
	if Motion and Motion.Run and not Motion.reduced then
		frame:SetAlpha(0)
		Motion.Run(frame, "alpha", FADE, 0, function(p) frame:SetAlpha(p) end)
	else
		if Motion and Motion.Stop then Motion.Stop(frame, "alpha") end
		frame:SetAlpha(1)
	end
end

function Tip:Hide(who)
	if not frame or not frame:IsShown() then return end
	if who ~= nil and owner ~= who then return end
	if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(frame, "alpha") end
	frame:Hide()
	owner = nil
end

function Tip:IsOwned(who)
	return frame ~= nil and frame:IsShown() and owner == who
end

-- For the harness: the frame (nil before the first Show), the strings it shows now, its sizes.
function Tip:Frame() return frame end
function Tip:Strings()
	local list = {}
	for _, kind in ipairs({ "title", "num", "body", "hint" }) do
		for i = 1, used[kind] do list[#list + 1] = pools[kind][i] end
	end
	return list
end
