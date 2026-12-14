-- Menu v3's side menu (docs/specs/2026-10-18-menu-v3-design.md sections 4, 4b and 5; the model's buildNav in
-- docs/mockups/menu-v3/model-src.html; plan 2026-10-19 Task 15). The 150-wide column on the left of the options window:
--
--   Overview                         a page row (24), then a `line` divider (8 + 1 + 8)
--   Interface                        a label (22, 11 `accent`), not a button: the categories never fold away as a group
--   [icon] Unit frames         3/4   a category (30): icon 20, name 12 at x 40; "N/M" (its pages on) on the open one
--     |  * Frames                    its pages (24) when open, on a 1-unit `line` rail at x 22, each with a 5 x 5 node:
--     |  * Auras                       `accent` the page you stand on, near-white an on page, hollow `faint` an off one
--   Off ----------                   the Off line (20) when some category is off: on ones above it, off ones below
--   ----------
--   Guides & tools >           5/8   a row (30), the one place a name is cyan, and its chevron; it unfolds the eight
--   | [glyph] Dungeons                guides (24 each, glyph 16) on a rail at x 9, grouped by their own Off line
--   ----------
--   [icon] SpookieUI                 last, a category of four pages that never changes place
--
-- One category or the guides are open at a time (an accordion): a category opens with its page, the guides with theirs
-- or with a click on their row; a click on an open category folds it. No row carries a word at its right: an off
-- category or guide is dimmed under its Off line, an off page has its hollow node and `faint` name. The search puts its
-- hits at the right (SetCounts), What's new its "New" (SetTag), a page whose module needs the player its attention
-- square.
--
-- Motion (spec 5): rows glide 280 ms ease-out (a fold 220); the selection mark slides 140 ms and rides with its row; a
-- category or guide changing group slides past its Off line in 300 ms (ease-out cubic), above the others, dimming in the
-- first 120 ms, its block delayed as a quick pick staggers it (40 ms apart in the new order, the rule of
-- MenuSwitches.lua's Delays, worked out here: Rulings 16 and 36, equal to Pick's own table); the Off line's label
-- fades in and its rule draws from it, and goes back the other way; the count fades in as its row opens and dips when
-- it changes in place; the rails grow and shrink with their rows; the guides arrive one after another, 8 down into
-- place, their glyphs growing from 0.6, and leave together 6 up. Reduce motion: every change is its end state at once.
--
-- Light (the user wants the addon light): a refresh reads the states and stops there when none differs; the page's own
-- value changes (slider ticks) come to one refresh a frame (RefreshSoon); nothing is allocated for a repaint's colours.
--
-- ns.SideMenu: Build(parent), Select(pageKey, animate), Refresh(animate), RefreshSoon(), ToggleGuides(), GuidesOpen(),
-- SetCounts(counts), SetTag(pageKey, text, color), Tag(pageKey), Rows(), Node(pageKey), Count(rowKey),
-- BuildForTest(parent). Rows() keys: "overview", "label", category keys, "page:<key>", "guides", "guide:<key>",
-- "spookie", "offline:cats", "offline:guides"; each row's .y is its resting offset (units down from the column's top)
-- and .shown whether it rests shown. Nothing here runs before the window is first built (off = free).

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
-- Never a local named Menu: a bare "Menu." reads as Blizzard's menu system (docs/harness/lint.lua; Ruling 19).
local Tree = ns.Menu

local SideMenu = {}
ns.SideMenu = SideMenu

-- Geometry (UI units).
local ROW_W = 149 -- the column (150) less its right edge line
local TOP = 10
local OVERVIEW_H, LABEL_H, CAT_H, PAGE_H, GUIDE_H, OFF_H = 24, 22, 30, 24, 24, 20
local GAP = 8 -- a divider: 8 + 1 + 8
local TEXT_X = 40 -- the one text column of categories, pages and guides
local RAIL_X, GUIDE_RAIL_X = 22, 9
local RULE_X, RULE_W = 34, 101 -- the Off line's rule: x 34 to x 135
local DIV_X, DIV_W = 14, 121

-- Colours beside Style's tokens (the model's): an on page's node and its name, a step brighter than `muted`; the
-- guides row under the pointer.
local NODE_ON = { 0.769, 0.784, 0.800 } -- #c4c8cc, 0.77 grey
local PAGE_ON = { 0.706, 0.722, 0.741 } -- #b4b8bd
-- A sanctioned exception to the tokens (controller Ruling 37): the model's lighter cyan under the pointer on the one
-- row whose name is cyan.
local GUIDES_HOT = { 0.435, 0.847, 0.925 } -- #6fd8ec

-- Timings (seconds, spec 5).
local GLIDE, FOLD, REORDER = 0.28, 0.22, 0.30
local MARK = 0.14
local DIM, TINT, HOVER = 0.12, 0.12, 0.12
local COUNT_IN, COUNT_IN_AFTER, COUNT_OUT, DIP = 0.18, 0.08, 0.12, 0.16
local CHEVRON = 0.22
local ARRIVE, ARRIVE_DROP, GROW, GROW_AFTER, GROW_FROM = 0.24, 8, 0.26, 0.04, 0.6
local LEAVE, LEAVE_RISE, LEAVE_WAIT = 0.10, 6, 0.07
local LINE_LABEL, LINE_LABEL_AFTER, LINE_RULE, LINE_RULE_AFTER = 0.16, 0.04, 0.28, 0.08
local LINE_BACK, LINE_LABEL_OUT, LINE_LABEL_OUT_AFTER = 0.20, 0.12, 0.12
local STAGGER, STAGGER_MAX = 0.04, 7
local WHEEL_KEEP = 34 -- a chosen row brought into sight stands this far from the column's edge

-- Easing: ease-out (entering and moving, the model's cubic-bezier(0.23, 1, 0.32, 1)), ease-out cubic (travel across the
-- list: a row changing group) and ease-in (leaving).
local EASE = Motion.EaseOutStrong
local MOVE = Motion.EaseOut
local function EaseIn(t) return t * t * t end

local live -- the menu the window shows (Build)
-- id as given -> { text, color }; kept while the window is not built (What's new sets it at login). Resolved to page keys
-- only when the menu paints (tagsByPage, made again after a change): nothing builds the menu's index at login.
local tags, tagsByPage = {}, nil
local hits -- the search's hits by page key while its results show, else nil
local pending -- a refresh asked for this frame (SideMenu.RefreshSoon)
-- For docs/harness/sidemenu.lua: how often the states were read, the right ends and colours painted, the rows laid out.
local stats = { computes = 0, applies = 0, layouts = 0 }

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local function PageKeyOf(id)
	if Tree.Page(id) then return id end
	local key = Tree.Resolve(id)
	return key
end

-- The modules a page's tabs take their bands from (each tab's src and its extras' srcs). A new list: the menu makes
-- each page's once (m.modulesOf).
local function ModulesOf(pageKey)
	local out, seen = {}, {}
	local info = Tree.Page(pageKey)
	local function Add(id)
		if id and not seen[id] and ns.modules[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	for _, tab in ipairs(info and info.tabs or {}) do
		Add(tab.src)
		for _, extra in ipairs(tab.extra or {}) do Add(extra.src) end
	end
	return out
end

-- A page needs the player: a module of it shows its conflict notice, or a page it needs is off (the attention square;
-- asked for every page, so it is right for pages not opened yet).
local function ModuleAttention(id)
	local def = ns.modules[id]
	local spec = def and def.page
	local db = ns.GetDB(id)
	if not spec or not db or ns.WrongClass(def) then return false end
	if spec.notice then
		local ok, info = pcall(spec.notice, db)
		if ok and info then return true end
	end
	local requires = spec.requires and ns.GetDB(spec.requires.id)
	return requires ~= nil and not requires.enabled
end

-- The class a whole page is for when none of it is this character's ("HUNTER"), else nil: Menu.WrongClassOf, the rule
-- Panel's static page uses too (a section's classOnly counts: Hunter pets' Growl is qol's Hunter section).
local function ClassOnlyOf(pageKey)
	return Tree.WrongClassOf(pageKey)
end

-- A token's colour as one shared { r, g, b } (made once per token: a repaint allocates nothing).
local tokenRGB = {}
local function TokenRGB(key)
	local rgb = tokenRGB[key]
	if not rgb then
		local r, g, b = Style.Color(key)
		rgb = { r, g, b }
		tokenRGB[key] = rgb
	end
	return rgb
end

-- A text's colour, changing over `duration` after `delay` when animated; a colour already set is left alone (a
-- running change is not cut by the same repaint). The colour drawn now is kept in fs.dr / dg / db (no table per frame).
local function Tint(fs, rgb, animate, delay, duration)
	local from = fs.rgb
	local r, g, b = rgb[1], rgb[2], rgb[3]
	local settled = fs.dr == r and fs.dg == g and fs.db == b
	if from and from[1] == r and from[2] == g and from[3] == b and (animate or settled) then return end
	fs.rgb = rgb
	if animate and from and fs.dr then
		local r0, g0, b0 = fs.dr, fs.dg, fs.db
		Motion.Run(fs, "tint", duration or TINT, delay or 0, function(p)
			fs.dr, fs.dg, fs.db = r0 + (r - r0) * p, g0 + (g - g0) * p, b0 + (b - b0) * p
			fs:SetTextColor(fs.dr, fs.dg, fs.db)
		end)
	else
		Motion.Stop(fs, "tint")
		fs.dr, fs.dg, fs.db = r, g, b
		fs:SetTextColor(r, g, b)
	end
end

-- An icon's off look (MenuIcons: desaturated at 0.4); animated, it dims over 120 ms after `delay`.
local function IconOff(icon, off, animate, delay)
	if not icon or (icon.isOff == off and animate) then return end
	icon.isOff = off
	if not animate then
		Motion.Stop(icon, "dim")
		icon:SetOff(off)
		return
	end
	local from, applied, to = icon:GetAlpha(), false, nil
	Motion.Run(icon, "dim", DIM, delay or 0, function(p)
		if p <= 0 then return end
		if not applied then
			applied = true
			icon:SetOff(off)
			to = icon:GetAlpha()
		end
		icon:SetAlpha(from + (to - from) * p)
	end)
end

local function Fade(region, slot, to, duration, delay, ease, done)
	local from = region:GetAlpha()
	Motion.Run(region, slot, duration, delay or 0, function(p) region:SetAlpha(from + (to - from) * p) end, done, ease)
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

-- Whether a change moves: the caller asked, Reduce motion is off and the column is on screen.
local function Moving(m, animate)
	return (animate and not Motion.reduced and m.parent:IsVisible()) and true or false
end

local Paint, Layout, PlaceMark, ApplyAll -- defined below

local function NewRow(m, key, kind, height, button)
	local row = CreateFrame(button and "Button" or "Frame", nil, m.parent)
	row:SetSize(ROW_W, height)
	row:SetFrameLevel(m.level + 2)
	row.key, row.kind, row.height, row.x = key, kind, height, 0
	row.y, row.shown = 0, false
	row:Hide()
	if key then m.rows[key] = row end
	m.all[#m.all + 1] = row
	return row
end

local function ShowTip(row)
	if not row.tipTitle then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:AddLine(row.tipTitle, 1, 1, 1)
	if row.tipLine then GameTooltip:AddLine(row.tipLine, 0.86, 0.87, 0.88, true) end
	GameTooltip:Show()
end

-- A row that takes the pointer: the `panelHi` band under it (not on the chosen row: the mark is there), its colours
-- repainted, its tooltip.
local function Hoverable(m, row)
	row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row:SetScript("OnEnter", function(self)
		self.hovered = true
		Paint(m, self, Moving(m, true))
		ShowTip(self)
	end)
	row:SetScript("OnLeave", function(self)
		self.hovered = false
		Paint(m, self, Moving(m, true))
		if self.tipTitle then GameTooltip:Hide() end
	end)
end

local function Label(row, x, size, color)
	local text = Style.Text(row, size or 12, color or "muted")
	text:SetPoint("LEFT", row, "LEFT", x, 0)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	return text
end

-- The right end: the count ("3/4", or a search's hits), a tag ("New"), the attention square.
local function RightEnd(row, countX)
	row.count = Style.Text(row, 11, "muted")
	row.count:SetPoint("RIGHT", row, "RIGHT", countX, 0)
	row.count:SetAlpha(0)
	row.countText, row.countShown = "", false
	row.tag = Style.Text(row, 11, "info")
	row.tag:SetPoint("RIGHT", row, "RIGHT", -10, 0)
	row.tag:Hide()
	row.square = Style.Solid(row, "ARTWORK", "attention")
	row.square:SetSize(5, 5)
	row.square:SetPoint("RIGHT", row, "RIGHT", -10, 0)
	row.square:Hide()
end

local function Open(pageKey)
	if not (ns.Panel and ns.Panel.ShowPage) then return end
	-- Ruling 27: a page key that is a module id too opens on the tab last used (Panel opens the module's own tab when
	-- no tab is asked); any other page keeps its last tab by itself.
	local opts
	if ns.modules[pageKey] then
		local built = ns.Panel.BuiltPage and ns.Panel.BuiltPage(pageKey)
		opts = { tab = (built and built.id == pageKey and built.tab) or 1 }
	end
	ns.Panel.ShowPage(pageKey, opts)
end

local function NewPageRow(m, pageKey, group, catKey)
	local info = Tree.Page(pageKey)
	local row = NewRow(m, "page:" .. pageKey, "page", PAGE_H, true)
	row.page, row.group, row.cat = pageKey, group, catKey
	Hoverable(m, row)
	row.text = Label(row, TEXT_X)
	row.text:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.textX = TEXT_X -- (PaintCount moves its right end before the count while that shows)
	row.text:SetText(info.menu or info.title)
	if info.menu and info.menu ~= info.title then row.tipTitle = info.title end
	-- The node rides on its own frame over the rail (the rails' frame lies over the rows, so a row's band never hides
	-- the rail).
	row.nodeFrame = CreateFrame("Frame", nil, row)
	row.nodeFrame:SetSize(5, 5)
	row.nodeFrame:SetPoint("TOPLEFT", row, "TOPLEFT", RAIL_X - 2, -10)
	row.nodeFrame:SetFrameLevel(m.level + 6)
	row.node = Style.Solid(row.nodeFrame, "ARTWORK", "rail")
	row.node:SetAllPoints()
	row.nodeEdge = Style.Border(row.nodeFrame, "faint", "OVERLAY")
	row.nodeEdge:SetShown(false)
	RightEnd(row, -10)
	row:SetScript("OnClick", function() Open(pageKey) end)
	return row
end

local function NewCategoryRow(m, key, title, iconKey, pages, group)
	local row = NewRow(m, key, "cat", CAT_H, true)
	row.group, row.cat, row.pages = group, key, pages
	Hoverable(m, row)
	row.icon = ns.MenuIcons.Create(row, iconKey, 20)
	row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -5)
	row.text = Label(row, TEXT_X)
	row.text:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.textX = TEXT_X -- (PaintCount moves its right end before the count while that shows)
	row.text:SetText(title)
	RightEnd(row, -9)
	row:SetScript("OnClick", function()
		if m.openCat == key then
			-- A click on the open category folds it; the page stays.
			m.openCat = nil
			local moving = Moving(m, true)
			ApplyAll(m, moving)
			Layout(m, moving)
			PlaceMark(m, moving, { moving = true })
		else
			Open(pages[1])
		end
	end)
	m.pagesOf[key] = pages
	for _, pageKey in ipairs(pages) do NewPageRow(m, pageKey, group, key) end
	return row
end

local function NewGuideRow(m, key)
	local info = Tree.Page(key)
	local row = NewRow(m, "guide:" .. key, "guide", GUIDE_H, true)
	row.page, row.group = key, key
	Hoverable(m, row)
	row.icon = ns.MenuIcons.Create(row, key, 16)
	row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 14, -4)
	row.text = Label(row, TEXT_X)
	row.text:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.textX = TEXT_X -- (PaintCount moves its right end before the count while that shows)
	row.text:SetText(info.menu or info.title)
	if info.menu and info.menu ~= info.title then row.tipTitle = info.title end
	local classOnly = ClassOnlyOf(key)
	if classOnly then
		row.tipTitle = info.title
		row.tipLine = "For " .. (ns.CLASS_PLURAL[classOnly] or classOnly) .. " only. It is off for this character and uses nothing."
	end
	RightEnd(row, -10)
	row:SetScript("OnClick", function() Open(key) end)
	return row
end

local function NewOffLine(m, key)
	local row = NewRow(m, key, "offline", OFF_H, false)
	row:EnableMouse(false)
	row.label = Style.Text(row, 11, "muted")
	row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -3)
	row.label:SetText("Off")
	row.rule = Style.Solid(row, "ARTWORK", "lineHi")
	row.rule:SetPoint("TOPLEFT", row, "TOPLEFT", RULE_X, -10)
	row.rule:SetSize(RULE_W, 1)
	return row
end

local function NewDivider(m)
	local row = NewRow(m, nil, "div", 1, false)
	row:SetSize(DIV_W, 1)
	row.x = DIV_X
	row:EnableMouse(false)
	Style.Solid(row, "ARTWORK", "line"):SetAllPoints()
	return row
end

local function New(parent)
	local m = { parent = parent, nav = parent:GetParent(), rows = {}, all = {}, pagesOf = {}, on = {}, pageOn = {},
		pagesOnOf = {}, attention = {}, rails = {}, openCat = nil, guidesOpen = false, page = nil, height = 0 }
	m.level = parent:GetFrameLevel()
	m.catKeys, m.guideKeys, m.prevOn, m.modulesOf = {}, {}, {}, {}
	for _, pageKey in ipairs(Tree.PageKeys()) do m.modulesOf[pageKey] = ModulesOf(pageKey) end
	for index, c in ipairs(Tree.Categories()) do m.catKeys[index] = c.key end
	for index, key in ipairs(Tree.Guides()) do m.guideKeys[index] = key end

	-- The selection mark: one `panel` band with its 2-unit `accent` edge, under the rows; never on a category row.
	m.mark = CreateFrame("Frame", nil, parent)
	m.mark:SetSize(ROW_W, PAGE_H)
	m.mark:SetFrameLevel(m.level + 1)
	Style.Solid(m.mark, "BACKGROUND", "panel"):SetAllPoints()
	local edge = Style.Solid(m.mark, "ARTWORK", "accent")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)
	m.mark:Hide()

	-- The rails: over the rows (a hovered row's band never hides them), under the nodes.
	m.railFrame = CreateFrame("Frame", nil, parent)
	m.railFrame:SetAllPoints(parent)
	m.railFrame:SetFrameLevel(m.level + 4)
	m.railFrame:EnableMouse(false)
	local function Rail(key, x)
		local tex = Style.Solid(m.railFrame, "ARTWORK", "line")
		tex:SetWidth(1)
		tex.x = x
		tex:Hide()
		m.rails[key] = tex
	end

	local overview = NewRow(m, "overview", "overview", OVERVIEW_H, true)
	overview.page = "overview"
	Hoverable(m, overview)
	overview.text = Label(overview, 12)
	overview.text:SetText(Tree.Page("overview").title)
	RightEnd(overview, -10)
	overview:SetScript("OnClick", function() Open("overview") end)
	m.divOverview = NewDivider(m)

	local label = NewRow(m, "label", "label", LABEL_H, false)
	label:EnableMouse(false)
	label.text = Style.Text(label, 11, "accent")
	label.text:SetPoint("BOTTOMLEFT", label, "BOTTOMLEFT", 12, 3)
	label.text:SetText("Interface")

	for _, c in ipairs(Tree.Categories()) do
		NewCategoryRow(m, c.key, c.title, c.icon, c.pages, c.key)
		Rail(c.key, RAIL_X)
	end
	m.offCats = NewOffLine(m, "offline:cats")
	m.divGuides = NewDivider(m)

	local guides = NewRow(m, "guides", "guides", CAT_H, true)
	Hoverable(m, guides)
	guides.text = Style.Text(guides, 12, "accent")
	guides.text:SetPoint("LEFT", guides, "LEFT", 12, 0)
	guides.text:SetText("Guides & tools")
	guides.chevron = guides:CreateTexture(nil, "ARTWORK")
	guides.chevron:SetSize(10, 10)
	guides.chevron:SetPoint("LEFT", guides, "LEFT", 12 + math.ceil(guides.text:GetStringWidth() or 0) + 8, 0)
	guides.chevron:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
	guides.chevron:SetVertexColor(Style.Color("accent"))
	guides.chevron.angle = 0
	RightEnd(guides, -9)
	guides:SetScript("OnClick", function() SideMenu.ToggleGuides() end)
	for _, key in ipairs(Tree.Guides()) do NewGuideRow(m, key) end
	m.offGuides = NewOffLine(m, "offline:guides")
	Rail("guides", GUIDE_RAIL_X)
	m.divSpookie = NewDivider(m)

	local sp = Tree.Spookie()
	NewCategoryRow(m, sp.key, sp.title, sp.icon, sp.pages, nil)
	Rail(sp.key, RAIL_X)

	SideMenu.ComputeStates(m)
	ApplyAll(m, false)
	Layout(m, false)
	PlaceMark(m, false)
	return m
end

--------------------------------------------------------------------------------
-- States
--------------------------------------------------------------------------------

local differs -- set by Put while ComputeStates reads
local function Put(t, key, value)
	if t[key] ~= value then
		t[key] = value
		differs = true
	end
end

-- Every category, page and guide read from the settings (Menu.PageOn / GuideOn: the switches' own rule), the
-- attention squares. SpookieUI's pages are always on (nothing to turn off, spec 4e). The categories' and guides' groups
-- before are kept in m.prevOn (one table, reused). Returns whether anything differs from the last reading (nothing is
-- allocated here beyond what Menu.PageOn / GuideOn make).
function SideMenu.ComputeStates(m)
	stats.computes = stats.computes + 1
	differs = false
	for key, on in pairs(m.on) do m.prevOn[key] = on end
	for _, c in ipairs(Tree.Categories()) do
		local n = 0
		for _, pageKey in ipairs(c.pages) do
			local on = Tree.PageOn(pageKey) and true or false
			Put(m.pageOn, pageKey, on)
			if on then n = n + 1 end
		end
		Put(m.on, c.key, n > 0) -- Menu.CategoryOn: any page on
		Put(m.pagesOnOf, c.key, n)
	end
	for _, pageKey in ipairs(Tree.Spookie().pages) do Put(m.pageOn, pageKey, true) end
	for _, key in ipairs(Tree.Guides()) do Put(m.on, key, Tree.GuideOn(key) and true or false) end
	for _, pageKey in ipairs(Tree.PageKeys()) do
		local attention = false
		if pageKey ~= "overview" then
			for _, id in ipairs(m.modulesOf[pageKey]) do
				if ModuleAttention(id) then attention = true break end
			end
		end
		Put(m.attention, pageKey, attention)
	end
	return differs
end

-- The items whose group changed since the reading before (m.prevOn; On <-> Off), 40 ms apart in their new order (on
-- ones first, then off ones, in menu order), per section: MenuSwitches.lua's Delays rule, so a quick pick's table and
-- this one agree (Ruling 36).
local function GroupDelays(m)
	local before = m.prevOn
	local delays, changed = {}, {}
	for _, keys in ipairs({ m.catKeys, m.guideKeys }) do
		local step = 0
		for _, group in ipairs({ true, false }) do
			for _, key in ipairs(keys) do
				if m.on[key] == group and before[key] ~= nil and before[key] ~= group then
					delays[key] = step * STAGGER
					changed[key] = true
					step = step + 1
				end
			end
		end
	end
	return delays, changed
end

local function GuidesOn(m)
	local n = 0
	for _, key in ipairs(m.guideKeys) do if m.on[key] then n = n + 1 end end
	return n
end

--------------------------------------------------------------------------------
-- Painting: colours, icons, nodes, counts, tags, squares
--------------------------------------------------------------------------------

local function Active(m, row)
	return row.page ~= nil and row.page == m.page and hits == nil
end

-- A row's look from the states. animate: colour changes over 120 ms after `delay` (a block that changes group dims
-- with its delay).
function Paint(m, row, animate, delay)
	local kind = row.kind
	if not row.text or kind == "label" then return end
	local hovered, active = row.hovered and true or false, Active(m, row)
	if row.hover then
		local want = (hovered and not active) and 1 or 0
		if row.hoverAlpha ~= want then
			row.hoverAlpha = want
			if animate then
				Fade(row.hover, "hover", want, HOVER, 0, EASE)
			else
				Motion.Stop(row.hover, "hover")
				row.hover:SetAlpha(want)
			end
		end
	end
	local rgb
	if kind == "guides" then
		rgb = hovered and GUIDES_HOT or TokenRGB("accent")
	elseif kind == "overview" then
		rgb = TokenRGB((hovered or active) and "text" or "muted")
		if hits and (hits[row.page] or 0) == 0 then rgb = TokenRGB("faint") end
	elseif kind == "cat" then
		local off = row.group ~= nil and not m.on[row.cat]
		if off then
			rgb = TokenRGB(hovered and "muted" or "faint")
		else
			rgb = TokenRGB((hovered or m.openCat == row.cat) and "text" or "muted")
		end
		IconOff(row.icon, off, animate, delay)
	elseif kind == "page" then
		local off = not m.pageOn[row.page]
		if off then
			rgb = TokenRGB((hovered or active) and "muted" or "faint")
		elseif hovered or active then
			rgb = TokenRGB("text")
		else
			rgb = PAGE_ON
		end
		if hits and (hits[row.page] or 0) == 0 then rgb = TokenRGB("faint") end
		local node = SideMenu.NodeOf(m, row.page)
		if row.nodeState ~= node then
			row.nodeState = node
			if node == "off" then
				row.node:SetColorTexture(Style.Color("rail"))
				row.nodeEdge:SetShown(true)
			else
				local c = node == "current" and TokenRGB("accent") or NODE_ON
				row.node:SetColorTexture(c[1], c[2], c[3], 1)
				row.nodeEdge:SetShown(false)
			end
		end
	elseif kind == "guide" then
		local off = not m.on[row.page]
		if off then
			rgb = TokenRGB((hovered or active) and "muted" or "faint")
		else
			rgb = TokenRGB((hovered or active) and "text" or "muted")
		end
		if hits and (hits[row.page] or 0) == 0 then rgb = TokenRGB("faint") end
		IconOff(row.icon, off, animate, delay)
	end
	if rgb then Tint(row.text, rgb, animate, delay, TINT) end
end

-- The count at a row's right end: in (180 ms after 80), out (120 ms), a change in place dips 0.25 -> 1 (160 ms).
local function PaintCount(row, text, show, animate)
	local changed = row.countText ~= text
	if show or changed then row.count:SetText(text) end
	row.countText = text
	local was = row.countShown
	row.countShown = show
	-- The name ends 4 before the count while it shows (0.99.115, the layout lint: its box ran under "3/4", so a long
	-- name such as Quality of life met a two-digit count), else 8 before the row's end as before.
	if row.textX and row.text and (show ~= was or row.textEnd == nil) then
		row.text:ClearAllPoints()
		row.text:SetPoint("LEFT", row, "LEFT", row.textX, 0)
		if show then row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0) else row.text:SetPoint("RIGHT", row, "RIGHT", -8, 0) end
		row.textEnd = show and "count" or "row"
	end
	if not animate then
		Motion.Stop(row.count, "fade")
		row.count:SetAlpha(show and 1 or 0)
		return
	end
	if show and not was then
		Fade(row.count, "fade", 1, COUNT_IN, COUNT_IN_AFTER, EASE)
	elseif not show and was then
		Fade(row.count, "fade", 0, COUNT_OUT, 0, EASE)
	elseif show and changed then
		row.count:SetAlpha(0.25)
		Fade(row.count, "fade", 1, DIP, 0, EASE)
	end
end

local function Sum(pages)
	local sum = 0
	for _, pageKey in ipairs(pages) do sum = sum + (hits[pageKey] or 0) end
	return sum
end

-- Counts, tags and squares of every row (the right ends), then every row's colours.
local NO_DELAYS = {}

-- The tags by page key (ids resolved here, when the menu paints, not when What's new sets one at login).
local function TagsByPage()
	if not tagsByPage then
		tagsByPage = {}
		for id, tag in pairs(tags) do
			local key = PageKeyOf(id) or id
			tagsByPage[key] = tag
		end
	end
	return tagsByPage
end

function ApplyAll(m, animate, delays)
	stats.applies = stats.applies + 1
	delays = delays or NO_DELAYS
	local tags = TagsByPage()
	local guideTotal = #m.guideKeys
	for _, row in ipairs(m.all) do
		local kind = row.kind
		if row.count then
			local text, show = "", false
			if hits then
				if kind == "cat" then
					local sum = Sum(row.pages)
					text, show = tostring(sum), sum > 0 and m.openCat ~= row.cat
				elseif kind == "guides" then
					local sum = Sum(m.guideKeys)
					text, show = tostring(sum), sum > 0 and not m.guidesOpen
				else
					local n = hits[row.page] or 0
					text, show = tostring(n), n > 0
				end
			elseif kind == "cat" and row.group then
				text, show = m.pagesOnOf[row.cat] .. "/" .. #row.pages, m.openCat == row.cat
			elseif kind == "guides" then
				text, show = GuidesOn(m) .. "/" .. guideTotal, m.guidesOpen
			end
			PaintCount(row, text, show, animate)
			-- the tag: a page's own; a folded category carries its pages' (the folded SpookieUI row: What's new's "New")
			local tag
			if row.page then
				tag = tags[row.page]
			elseif kind == "cat" and m.openCat ~= row.cat then
				for _, pageKey in ipairs(row.pages) do
					if tags[pageKey] then tag = tags[pageKey] break end
				end
			end
			if tag and not hits then
				row.tag:SetText(tag.text)
				row.tag:SetTextColor(Style.Color(tag.color or "info"))
				row.tag:Show()
			else
				row.tag:Hide()
			end
			row.tagText = (tag and not hits) and tag.text or nil
			row.square:SetShown((row.page and m.attention[row.page] and not hits and not row.tagText) and true or false)
		end
		Paint(m, row, animate, row.group and delays[row.group] or 0)
	end
	-- The chevron turns down while the guides are open (220 ms).
	local chevron = m.rows.guides.chevron
	local want = m.guidesOpen and -math.pi / 2 or 0
	if chevron.target ~= want or (not animate and chevron.angle ~= want) then
		chevron.target = want
		if animate then
			local from = chevron.angle
			Motion.Run(chevron, "turn", CHEVRON, 0, function(p)
				chevron.angle = from + (want - from) * p
				chevron:SetRotation(chevron.angle)
			end, nil, EASE)
		else
			Motion.Stop(chevron, "turn")
			chevron.angle = want
			chevron:SetRotation(want)
		end
	end
end

--------------------------------------------------------------------------------
-- Layout and motion
--------------------------------------------------------------------------------

-- The resting place of every row: { row, y, shown } in order, the rails ({ top, h } by key), the column's height.
local function Targets(m)
	local out, rails, y = {}, {}, TOP
	local rows = m.rows
	local function Put(row, at, shown) out[#out + 1] = { row = row, y = at, shown = shown } end
	local function Block(key)
		local catY, open = y, m.openCat == key
		Put(rows[key], y, true)
		y = y + CAT_H
		local last
		for _, pageKey in ipairs(m.pagesOf[key]) do
			local row = rows["page:" .. pageKey]
			if open then
				Put(row, y, true)
				last = y
				y = y + PAGE_H
			else
				Put(row, catY + 3, false) -- folded: tucked under its category, where it slides out from
			end
		end
		local top = catY + CAT_H - 4
		rails[key] = { top = top, h = (open and last) and (last + PAGE_H / 2 - top) or 0 }
	end
	Put(rows.overview, y, true)
	y = y + OVERVIEW_H + GAP
	Put(m.divOverview, y, true)
	y = y + 1 + GAP
	Put(rows.label, y, true)
	y = y + LABEL_H
	local anyOff = false
	for _, key in ipairs(m.catKeys) do
		if m.on[key] then Block(key) else anyOff = true end
	end
	Put(m.offCats, y, anyOff)
	if anyOff then y = y + OFF_H end
	for _, key in ipairs(m.catKeys) do
		if not m.on[key] then Block(key) end
	end
	y = y + GAP
	Put(m.divGuides, y, true)
	y = y + 1 + GAP
	local headY, open = y, m.guidesOpen
	Put(rows.guides, y, true)
	y = y + CAT_H
	local guidesOff = false
	local function Guide(key)
		Put(rows["guide:" .. key], open and y or headY + 3, open)
		if open then y = y + GUIDE_H end
	end
	for _, key in ipairs(m.guideKeys) do
		if m.on[key] then Guide(key) else guidesOff = true end
	end
	Put(m.offGuides, y, open and guidesOff)
	if open and guidesOff then y = y + OFF_H end
	for _, key in ipairs(m.guideKeys) do
		if not m.on[key] then Guide(key) end
	end
	local top = headY + CAT_H - 4
	rails.guides = { top = top, h = open and (y - GUIDE_H / 2 - top) or 0 }
	y = y + GAP
	Put(m.divSpookie, y, true)
	y = y + 1 + GAP
	Block(Tree.Spookie().key)
	return out, rails, y + 10
end

local function Draw(row, y)
	row.drawnY = y
	row:SetPoint("TOPLEFT", row:GetParent(), "TOPLEFT", row.x, -y)
end

-- At rest at once (no motion, Reduce motion, the column hidden).
local function Rest(row, y, shown)
	Motion.Stop(row, "move")
	row:SetFrameLevel(row.baseLevel or row:GetFrameLevel())
	Draw(row, y)
	row:SetAlpha(1)
	row:SetShown(shown)
	if row.icon and row.kind == "guide" then
		Motion.Stop(row.icon, "grow")
		row.icon:SetGrow(1)
	end
end

-- The Off line: shown, "Off" fades in (160 ms, +40) and the rule draws from it (280 ms, +80); moved, it glides with
-- the rows; gone, the rule goes back into the label (200 ms ease-in), then the label fades (120 ms).
local function PlaceLine(row, y, shown, moving, duration, ease)
	local was = row.lineShown
	row.lineShown = shown
	if shown then
		if not was then
			row.leaving = false
			Motion.Stop(row, "move")
			Motion.Stop(row.label, "fade")
			Motion.Stop(row.rule, "draw")
			Draw(row, y)
			row:SetAlpha(1)
			row:Show()
			if moving then
				row.label:SetAlpha(0)
				Fade(row.label, "fade", 1, LINE_LABEL, LINE_LABEL_AFTER, EASE)
				row.rule:SetWidth(0.01)
				Motion.Run(row.rule, "draw", LINE_RULE, LINE_RULE_AFTER, function(p) row.rule:SetWidth(math.max(0.01, RULE_W * p)) end, nil, EASE)
			else
				row.label:SetAlpha(1)
				row.rule:SetWidth(RULE_W)
			end
		elseif moving and row.drawnY ~= y then
			local from = row.drawnY or y
			Motion.Run(row, "move", duration, 0, function(p) Draw(row, from + (y - from) * p) end, nil, ease)
		else
			Motion.Stop(row, "move")
			Draw(row, y)
			if not moving then
				-- at rest at once, also out of a draw still running
				Motion.Stop(row.label, "fade")
				Motion.Stop(row.rule, "draw")
				row.label:SetAlpha(1)
				row.rule:SetWidth(RULE_W)
			end
		end
	else
		if was and moving then
			row.leaving = true
			local from = row.rule:GetWidth()
			if type(from) ~= "number" or from <= 0 then from = RULE_W end
			Motion.Run(row.rule, "draw", LINE_BACK, 0, function(p) row.rule:SetWidth(math.max(0.01, from * (1 - p))) end, nil, EaseIn)
			Fade(row.label, "fade", 0, LINE_LABEL_OUT, LINE_LABEL_OUT_AFTER, EaseIn, function()
				row.leaving = false
				if not row.lineShown then
					row:Hide()
					Draw(row, row.y)
				end
			end)
		elseif not (row.leaving and moving) then
			row.leaving = false
			Motion.Stop(row.label, "fade")
			Motion.Stop(row.rule, "draw")
			row:Hide()
		end
		if not row:IsShown() then Draw(row, y) end
	end
end

local function SetRail(m, tex, top, h)
	tex.top, tex.h = top, h
	tex:SetPoint("TOPLEFT", m.railFrame, "TOPLEFT", tex.x, -top)
	tex:SetHeight(math.max(0.01, h))
	tex:SetShown(h >= 0.5)
end

-- opts: delays (by category or guide key: the block waits that long), changed (keys whose group changed: drawn above
-- the others while they travel), reorder (a state change: 300 ms ease-out cubic), unfold ("open" / "fold": the guides).
function Layout(m, moving, opts)
	stats.layouts = stats.layouts + 1
	opts = opts or NO_DELAYS
	local delays, changed = opts.delays or NO_DELAYS, opts.changed or NO_DELAYS
	local list, rails, height = Targets(m)
	m.height = height
	m.parent:SetHeight(height)
	if m.nav then
		m.nav.contentHeight = height
		-- a column that got shorter never stays scrolled past its end
		local view = m.nav.GetHeight and m.nav:GetHeight() or 0
		local overflow = math.max(0, height - (view or 0))
		if (m.nav.offset or 0) > overflow and view and view > 0 then
			m.nav.offset = overflow
			m.parent:SetPoint("TOPLEFT", 0, overflow)
		end
	end
	-- the guides' unfold: one after another (on ones, then off ones), 40 ms apart
	local order = {}
	if opts.unfold == "open" then
		local i = 0
		for _, group in ipairs({ true, false }) do
			for _, key in ipairs(m.guideKeys) do
				if m.on[key] == group then
					order[key] = math.min(i, STAGGER_MAX) * STAGGER
					i = i + 1
				end
			end
		end
	end
	local folding = opts.unfold == "fold"
	for _, t in ipairs(list) do
		local row = t.row
		row.baseLevel = row.baseLevel or row:GetFrameLevel()
		local same = row.placed and row.y == t.y and row.shown == t.shown
		row.y, row.shown = t.y, t.shown
		local duration = opts.reorder and REORDER or (t.shown and GLIDE or FOLD)
		local ease = opts.reorder and MOVE or EASE
		-- Not moving (Reduce motion, the column hidden): a row still on its way from an earlier change lands too.
		local astray = not moving and (row.drawnY ~= t.y or row:IsShown() ~= t.shown or (t.shown and row:GetAlpha() ~= 1))
		if row.kind == "offline" then
			if not same or astray or (not moving and row.leaving) then PlaceLine(row, t.y, t.shown, moving and row.placed, duration, ease) end
		elseif not same or astray then
			local wasShown = row:IsShown()
			if not (moving and row.placed) or (not t.shown and not wasShown) then
				Rest(row, t.y, t.shown)
			elseif row.kind == "guide" and opts.unfold and t.shown ~= wasShown then
				Motion.Stop(row, "move")
				Draw(row, t.y)
				if t.shown then
					-- arrives 8 down into its place with a fade (240 ms), its glyph growing from 0.6 (260 ms, +40)
					local delay = order[row.page] or 0
					row:SetAlpha(0)
					row:Show()
					Motion.Run(row, "move", ARRIVE, delay, function(p)
						Draw(row, t.y - ARRIVE_DROP * (1 - p))
						row:SetAlpha(p)
					end, nil, EASE)
					row.icon:SetGrow(GROW_FROM)
					Motion.Run(row.icon, "grow", GROW, delay + GROW_AFTER, function(p) row.icon:SetGrow(GROW_FROM + (1 - GROW_FROM) * p) end, nil, EASE)
				else
					-- the guides leave together, 6 up with a fade (100 ms ease-in)
					local from, alpha = row.drawnY or t.y, row:GetAlpha()
					Motion.Run(row, "move", LEAVE, 0, function(p)
						Draw(row, from - LEAVE_RISE * p)
						row:SetAlpha(alpha * (1 - p))
					end, function()
						if not row.shown then
							row:Hide()
							Draw(row, row.y)
						end
						row:SetAlpha(1)
					end, EaseIn)
				end
			else
				local key = row.group
				local delay = (key and delays[key]) or 0
				if folding then
					-- the rows below wait for the guides to leave (70 ms), then close the gap (220 ms)
					delay, duration = delay + LEAVE_WAIT, FOLD
				end
				local fromY = row.drawnY or t.y
				local fromA = wasShown and row:GetAlpha() or 0
				local toA = t.shown and 1 or 0
				if key and changed[key] then row:SetFrameLevel(row.baseLevel + 1) end
				row:SetAlpha(fromA)
				row:Show()
				Motion.Run(row, "move", duration, delay, function(p)
					Draw(row, fromY + (t.y - fromY) * p)
					if fromA ~= toA then row:SetAlpha(fromA + (toA - fromA) * p) end
				end, function()
					row:SetFrameLevel(row.baseLevel)
					if not row.shown then row:Hide() end
					row:SetAlpha(1)
				end, ease)
			end
		end
		row.placed = true
	end
	-- The rails grow with their rows (280 ms) and shrink back into the row (220 ms).
	for key, tex in pairs(m.rails) do
		local t = rails[key] or { top = 0, h = 0 }
		local was = tex.target
		tex.target = t
		if was and was.top == t.top and was.h == t.h and (moving or (tex.top == t.top and tex.h == t.h)) then
			-- at rest or on its way there: left alone
		elseif moving and was then
			local fromTop, fromH = tex.top or t.top, tex.h or 0
			local delay = (delays[key] or 0) + ((folding and key ~= "guides") and LEAVE_WAIT or 0)
			local duration = opts.reorder and REORDER or (t.h > (was.h or 0) and GLIDE or FOLD)
			Motion.Run(tex, "rail", duration, delay, function(p) SetRail(m, tex, fromTop + (t.top - fromTop) * p, fromH + (t.h - fromH) * p) end, nil, opts.reorder and MOVE or EASE)
		else
			Motion.Stop(tex, "rail")
			SetRail(m, tex, t.top, t.h)
		end
	end
end

local function ActiveRow(m)
	if not m.page then return nil end
	if m.page == "overview" then return m.rows.overview end
	return m.rows["page:" .. m.page] or m.rows["guide:" .. m.page]
end

-- The selection mark on the chosen row: it slides there (140 ms), or rides with its row when the menu re-lays
-- (o.moving: 280 ms; o.duration / o.delay: a state change's 300 ms and its block's delay). Hidden while the search's
-- counts show or the row is folded away. The column keeps the chosen row in sight.
function PlaceMark(m, moving, o)
	o = o or {}
	local mark, row = m.mark, ActiveRow(m)
	if hits or not row or not row.shown then
		Motion.Stop(mark, "move")
		mark:Hide()
		m.markY = nil
		return
	end
	local y = row.y
	local first = m.markY == nil or not mark:IsShown()
	if not first and m.markY == y and (moving or mark.drawnY == y) then return end
	m.markY = y
	mark:Show()
	if not moving or first then
		Motion.Stop(mark, "move")
		mark.drawnY = y
		mark:SetPoint("TOPLEFT", m.parent, "TOPLEFT", 0, -y)
	else
		local from = mark.drawnY or y
		local duration = o.duration or (o.moving and GLIDE or MARK)
		Motion.Run(mark, "move", duration, o.delay or 0, function(p)
			mark.drawnY = from + (y - from) * p
			mark:SetPoint("TOPLEFT", m.parent, "TOPLEFT", 0, -mark.drawnY)
		end, nil, o.duration and MOVE or EASE)
	end
	-- in sight (the column scrolls with the wheel, 52 a notch: Panel)
	local nav = m.nav
	local view = nav and nav.GetHeight and nav:GetHeight() or 0
	if type(view) == "number" and view > 0 then
		local current = nav.offset or 0
		local want = current
		if y < current + 4 then
			want = math.max(0, y - WHEEL_KEEP)
		elseif y + PAGE_H > current + view - 4 then
			want = math.min(math.max(0, m.height - view), y + PAGE_H - view + WHEEL_KEEP)
		end
		if want ~= current then
			nav.offset = want
			if moving then
				Motion.Run(nav, "scroll", GLIDE, 0, function(p) m.parent:SetPoint("TOPLEFT", 0, current + (want - current) * p) end, nil, EASE)
			else
				Motion.Stop(nav, "scroll")
				m.parent:SetPoint("TOPLEFT", 0, want)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- The API
--------------------------------------------------------------------------------

-- "current" (the page you stand on, on), "on" or "off" (its switch off, or every tab of it: a hollow node), nil for a
-- key without a node (the overview, a guide). An off page you stand on reads "off": its node stays hollow under the
-- mark, as the model draws Swing timer turned off.
function SideMenu.NodeOf(m, pageKey)
	if not (m and m.rows["page:" .. tostring(pageKey)]) then return nil end
	if not m.pageOn[pageKey] then return "off" end
	return pageKey == m.page and "current" or "on"
end

function SideMenu.Build(parent)
	live = New(parent)
	return live
end

-- The menu built once more on another parent (docs/harness/cleanup1019.lua: as another class sees it), the window's
-- own left as it is. Returns pcall's answers.
function SideMenu.BuildForTest(parent)
	return pcall(New, parent)
end

-- The window opened a page: its category opens (the guides fold), or the guides open for a guide (the open category
-- folds); the overview leaves the guides as they are. The mark slides to its row.
function SideMenu.Select(pageKey, animate)
	local m = live
	if not m then return end
	local info = Tree.Page(pageKey)
	if not info then return end
	pending = false -- the states are read here
	local delays, changed = NO_DELAYS, NO_DELAYS
	if SideMenu.ComputeStates(m) then delays, changed = GroupDelays(m) end
	local wasCat, wasGuides = m.openCat, m.guidesOpen
	m.page = pageKey
	if info.kind == "guide" then
		m.openCat, m.guidesOpen = nil, true
	elseif info.kind == "category" or info.kind == "spookie" then
		m.openCat, m.guidesOpen = Tree.CategoryOf(pageKey), false
	else
		m.openCat = nil
	end
	local moving = Moving(m, animate)
	local unfold = wasGuides ~= m.guidesOpen and (m.guidesOpen and "open" or "fold") or nil
	ApplyAll(m, moving, delays)
	Layout(m, moving, { unfold = unfold, delays = delays, changed = changed, reorder = next(changed) ~= nil })
	PlaceMark(m, moving, { moving = wasCat ~= m.openCat or wasGuides ~= m.guidesOpen })
end

-- Settings changed under the window (a switch, a quick pick, a reset): states, counts and the order. Nothing is painted
-- or laid out when no state differs from the last reading. The blocks that changed group move with MenuSwitches'
-- Delays rule, worked out here (controller Ruling 36: equal to a quick pick's own table, key for key).
function SideMenu.Refresh(animate)
	local m = live
	if not m then return end
	pending = false
	if not SideMenu.ComputeStates(m) then return end
	local delays, changed = GroupDelays(m)
	local moving = Moving(m, animate)
	ApplyAll(m, moving, delays)
	Layout(m, moving, { reorder = true, delays = delays, changed = changed })
	local row = ActiveRow(m)
	PlaceMark(m, moving, { duration = REORDER, delay = row and row.group and delays[row.group] or 0 })
	m.lastDelays = delays
end

-- A row of the open page changed a setting (Panel's RefreshPage: every value change, slider ticks included): one
-- Refresh on the next frame however many come in this one. A Refresh or Select before then reads the states and the
-- frame's one is dropped (Panel.RefreshAll's own Refresh right after its page's).
function SideMenu.RefreshSoon()
	if not live or pending then return end
	pending = true
	C_Timer.After(0, function()
		if pending then SideMenu.Refresh(true) end
	end)
end

function SideMenu.GuidesOpen() return live ~= nil and live.guidesOpen end

-- The Guides & tools row's click: the guides unfold or fold, nothing else; unfolding folds the open category.
function SideMenu.ToggleGuides()
	local m = live
	if not m then return end
	m.guidesOpen = not m.guidesOpen
	if m.guidesOpen then m.openCat = nil end
	local moving = Moving(m, true)
	ApplyAll(m, moving)
	Layout(m, moving, { unfold = m.guidesOpen and "open" or "fold" })
	PlaceMark(m, moving, { moving = true })
end

-- The search's hits by page key (a module id or old page id is counted on the page that holds it), or nil.
function SideMenu.SetCounts(counts)
	if counts then
		hits = {}
		for id, n in pairs(counts) do
			local key = PageKeyOf(id)
			if key then hits[key] = (hits[key] or 0) + (tonumber(n) or 0) end
		end
	else
		hits = nil
	end
	local m = live
	if not m then return end
	local moving = Moving(m, true)
	ApplyAll(m, moving)
	PlaceMark(m, moving)
end

-- A short word at a row's right end (What's new: "New" until the page is seen); text nil takes it away.
-- The id is kept as given and resolved when the menu paints (off = free at login: no index built for a tag).
function SideMenu.SetTag(id, text, color)
	tags[id] = text and { text = text, color = color or "info" } or nil
	tagsByPage = nil
	if live then ApplyAll(live, Moving(live, true)) end
end

-- The tag on the page `id` opens (as given first; resolved only once the window is built).
function SideMenu.Tag(id)
	if tags[id] then return tags[id].text end
	if not live then return nil end
	local key = PageKeyOf(id)
	local tag = key and TagsByPage()[key]
	return tag and tag.text
end

-- The rows by key (a shared table: read it).
function SideMenu.Rows() return live and live.rows or {} end

function SideMenu.Node(pageKey) return SideMenu.NodeOf(live, pageKey) end

-- The text at a row's right end while it shows ("3/4", a search's hits), else "".
function SideMenu.Count(rowKey)
	local row = live and live.rows[rowKey]
	if not (row and row.count and row.countShown) then return "" end
	return row.countText or ""
end

-- For docs/harness/sidemenu.lua: the delays the last Refresh that moved a block used (a quick pick's own table), the
-- selection mark, a rail ({ top, h } as drawn, x, shown).
function SideMenu.LastDelays() return live and live.lastDelays end
function SideMenu.Stats() return stats end -- { computes, applies, layouts }: counted since load
function SideMenu.Mark() return live and live.mark end
function SideMenu.Rail(key)
	local tex = live and live.rails[key]
	if not tex then return nil end
	return { top = tex.top, h = tex.h, x = tex.x, shown = tex:IsShown() }
end
