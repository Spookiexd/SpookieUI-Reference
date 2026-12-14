-- The Overview, layout B (docs/specs/2026-10-18-menu-v3-design.md sections 4d and 5; the model's buildModules /
-- buildCardBC / layoutCards in docs/mockups/menu-v3/model-src.html; plan 2026-10-19 Task 16): the options window's start
-- page.
--
--   Overview  131 of 148 on
--   [Everything | Quality of life only | Off]  Your own mix         the quick picks (24 high), nothing lit for a mix
--   Interface ---------------------------------- 5 of 6 on [=]     a section: heading, count, its switch
--   [icon] Unit frames  18 of 19                  [On|Off]  >      a compact line (40 high), 8 apart
--     ------------------------------------------------------       opened (280 ms): its pages in two columns, each with
--     Frames                       [=]  Auras             [=]        a small switch; a page with tabs lists them under
--                                                                    it (x +14, `muted`), each with its own
--   Off ---------------------------------------------------         the Off line: on lines above it, off ones below
--   [icon] Combat  Off                            [On|Off]  >
--   Guides & tools ----------------------------- 8 of 8 on [=]
--   [icon] Dungeons  5 of 5                         [==]   >      a guide: its switch; opened, its features (checks)
--   Click a line to see its features  ·  Anything off costs nothing          the footer (after a pick: what it did, Undo)
--
-- Every switch here writes through MenuSwitches.lua (the side menu, the page's title switch and this page read the same
-- states): a section switch turns its items off and brings each back as it was, a quick pick sets Spookie's setup with a
-- session Undo. In combat the quick picks and the section switches wait (dead, "Waits for the end of combat"), so does
-- a line whose switch would write a module that waits (Action bars: "· after combat"); everything else works.
--
-- Motion (spec 5): a line unfolds over 280 ms, its rows fading in after 60 ms (200 ms); it folds over 220 ms after its
-- rows leave (100 ms); a line near the bottom glides the list in the same 280 ms. A line going off or on slides past its
-- section's Off line in 300 ms (ease-out cubic), drawn above the others, dimming in the first 120 ms; a quick pick moves
-- the lines that change group 40 ms apart in their new order (MenuSwitches.lua's Delays rule, worked out here from the
-- groups before, as the side menu does: Ruling 36). The Off line's label fades in and its rule draws from it, and goes
-- back the other way. The footer cross-fades (120 ms). Nothing replays when the page opens; Reduce motion lands every
-- change at once.
--
-- Light (the user wants the addon light): a refresh reads the states and stops there when none differs (no paint, no
-- layout); nothing runs while the page is not shown (combat's start and end come through Panel's one listener, which
-- listens only while the options window shows).
--
-- ns.Overview: Cards(), Heading(sectionKey), OffLine(sectionKey), PickBar(), Mix(), Summary(), Footer(), Undo(),
-- Refresh(animate), and for docs/harness/overview.lua Title(), Scroll(), Thumb(), FooterText(), UndoButton(),
-- LastDelays(), Stats(). A card: .key, .kind ("category" | "guide"), .open, :SetOpen(open), .y (its resting offset in
-- the list), .h (its resting height), .choice (a category's On / Off) or .switch (a guide's), .icon, .name, .count,
-- .arrow, .body; an open category's .pageSwitches[pageKey], .tabSwitches[pageKey] (a list, pages with a tab row only),
-- .tabNames[pageKey]; a guide's .tiles (rows: .feature, .check, .name). Every control keeps its handler as
-- control.onChange (the harness calls it as a click would).

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local F = ns.Features
-- Never a local named Menu: a bare "Menu." reads as Blizzard's menu system (docs/harness/lint.lua; Ruling 19).
local Tree = ns.Menu
local MODULE_ID = "overview"
local Guard = ns.Guard("overview")

local Overview = {}
ns.Overview = Overview

local CONTENT, FOOTER = ns.Panel.CONTENT, ns.Panel.FOOTER

-- Geometry (UI units). The model's page starts 14 above the window's content (its title row's top 12 + 2), so its
-- y 48 (the quick picks) and y 86 (the list) are 34 and 72 here.
local PICKS_Y, LIST_Y = 34, 72
local LINE_H, GAP, HEAD_H, HEAD_GAP, OFF_H = 40, 8, 40, 4, 24
local ICON, ICON_X, ICON_Y, NAME_X = 24, 12, 8, 48
local CHOICE_W, CHOICE_H, CONTROL_RIGHT, ARROW_RIGHT, ARROW = 38, 22, 36, 12, 12
local RULE_X = 26
local RULE_W = CONTENT - RULE_X
local PAGE_ROW, TAB_INDENT, GRID_X, GRID_RIGHT, GRID_GAP, GRID_TOP = 24, 14, 48, 12, 28, 8
local GRID_COL = (CONTENT - GRID_X - GRID_RIGHT - GRID_GAP) / 2 -- 295
local TILE_ROW, TILE_COL, TILE_COLUMNS, TILE_NAME_W, TILE_TOP = 22, 203, 3, 178, 30
local BODY_FOOT = 10
local GUTTER, BAR = 10, 4 -- the list's bar: 10 after the 678 content, 4 wide (spec 4d)
local LIST_FOOT = 12 -- the model's padding under the last line
local WHEEL = 60

-- Timings (seconds, spec 5).
local OPEN, FOLD, FOLD_AFTER = 0.28, 0.22, 0.06
local ROWS_IN, ROWS_IN_AFTER, ROWS_OUT = 0.20, 0.06, 0.10
local REORDER, DIM, TINT, HOVER, TURN = 0.30, 0.12, 0.12, 0.12, 0.22
local LINE_LABEL, LINE_LABEL_AFTER, LINE_RULE, LINE_RULE_AFTER = 0.16, 0.04, 0.28, 0.08
local LINE_BACK, LINE_LABEL_OUT, LINE_LABEL_OUT_AFTER = 0.20, 0.12, 0.12
local FOOT_FADE, STAGGER = 0.12, 0.04

-- Easing: ease-out (entering, opening: the model's cubic-bezier(0.23, 1, 0.32, 1)), ease-out cubic (a line changing
-- group), ease-in (leaving).
local EASE = Motion.EaseOutStrong
local MOVE = Motion.EaseOut
local function EaseIn(t) return t * t * t end

local DOT = " \194\183 "
local FOOT_REST = "Click a line to see its features  \194\183  Anything off costs nothing"
local FOOT_COMBAT = "In combat: the quick picks and the section switches wait for the end of combat  \194\183  Everything else works"
local WAITS = "Waits for the end of combat"
local AFTER_COMBAT = DOT .. "after combat"
local PICKS = {
	{ value = "everything", label = "Everything", tip = "Every category and every guide and tool on, as Spookie's setup has it" },
	{ value = "qol", label = "Quality of life only", tip = "The Quality of life category and the guides and tools, with their usual features; the other categories go off and cost nothing" },
	{ value = "off", label = "Off", tip = "Every category, guide and tool off: Blizzard's UI as it was" },
}
local PICK_DONE = { everything = "Everything is on, as Spookie's setup has it", off = "Everything is off: Blizzard's UI as it was" }
local SECTIONS = { interface = "Interface", guides = "Guides & tools" }

local live -- the page as built (Build)
local NONE = {}
-- For docs/harness/overview.lua: how often the states were read, painted, laid out.
local stats = { reads = 0, applies = 0, layouts = 0 }

--------------------------------------------------------------------------------
-- Small helpers (the side menu's way: colours eased per text, an icon's off look dimming at a delay)
--------------------------------------------------------------------------------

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

-- A text's colour, over `duration` after `delay` when animated; the drawn colour kept in fs.dr / dg / db.
local function Tint(fs, key, animate, delay, duration)
	local rgb = TokenRGB(key)
	local from = fs.rgb
	local r, g, b = rgb[1], rgb[2], rgb[3]
	local settled = fs.dr == r and fs.dg == g and fs.db == b
	if from == rgb and (animate or settled) then return end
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
	if icon.isOff == off and animate then return end -- there, or on its way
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

local function Tip(owner, title, line, note, anchor)
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_TOP")
	GameTooltip:AddLine(title, 1, 1, 1)
	if line and line ~= "" then GameTooltip:AddLine(line, 0.86, 0.87, 0.88, true) end
	if note and note ~= "" then
		local r, g, b = Style.Color("muted")
		GameTooltip:AddLine(note, r, g, b, true)
	end
	GameTooltip:Show()
end

-- Whether a change moves: the caller asked, Reduce motion is off and the page is on screen.
local function Moving(o, animate)
	return (animate and not Motion.reduced and o.frame:IsVisible()) and true or false
end

-- A page key opened; one that is a module id too opens on the tab last used (Ruling 27, as the side menu does).
local function OpenPage(pageKey, tab)
	local Panel = ns.Panel
	if not (Panel and Panel.ShowPage) then return end
	if not tab and ns.modules[pageKey] then
		local built = Panel.BuiltPage and Panel.BuiltPage(pageKey)
		tab = (built and built.id == pageKey and built.tab) or 1
	end
	Panel.ShowPage(pageKey, tab and { tab = tab } or nil)
end

-- The fight from its event on (Menu.InCombat: Panel's combat listener sets it while the window shows).
local function InCombat() return Tree.InCombat() end

--------------------------------------------------------------------------------
-- States: read from the settings with MenuSwitches.lua's rules, compared in place with the last reading. Light (review
-- of Task 16): the tile lists are taken once (CacheTiles: at Build and when the page opens) and a reading allocates
-- nothing - no Menu.Counts, no Menu.Tiles lists, no F.Tiles list; the quick pick the tiles match is asked again only
-- when a tile's state changed (Menu.PickMatching reads nothing but the tiles' states).
--------------------------------------------------------------------------------

local differs -- set by Put while Read reads
local function Put(t, key, value)
	if t[key] ~= value then
		t[key] = value
		differs = true
	end
end

-- A tile a switch can turn (MenuSwitches.lua's Switchable): a switch of its own, not another class's.
local function Switchable(f) return F.HasSwitch(f) and not F.WrongClass(f) end

-- The tiles, each page's and tab's (with the tab's switch module), each guide's, and a guide's static refusal ("class":
-- every tile another class's; "none": nothing with a switch), as MenuSwitches.lua's Blocked finds them out of combat.
local function CacheTiles(o)
	o.allTiles = F.Tiles()
	o.pageTiles, o.pageTabs, o.guideTiles = {}, {}, {}
	for _, c in ipairs(Tree.Categories()) do
		for _, pageKey in ipairs(c.pages) do
			o.pageTiles[pageKey] = Tree.Tiles(pageKey)
			local tabs = {}
			for tab, spec in ipairs(Tree.Compose(pageKey) or NONE) do
				tabs[tab] = { key = pageKey .. "." .. tab, index = tab, module = spec.switch and spec.switch.module or nil, tiles = Tree.Tiles(pageKey, tab) }
			end
			o.pageTabs[pageKey] = tabs
		end
	end
	for _, key in ipairs(o.guideKeys) do
		local tiles = Tree.Tiles(key)
		o.guideTiles[key] = tiles
		local anyRight, anySwitch = false, false
		for _, f in ipairs(tiles) do
			if not F.WrongClass(f) then anyRight = true end
			if Switchable(f) then anySwitch = true end
		end
		for _, spec in ipairs(Tree.Compose(key) or NONE) do
			if spec.switch and spec.switch.module then anySwitch = true end
		end
		local why = (#tiles > 0 and not anyRight and "class") or (not anySwitch and "none") or nil
		o.guideWhy[key], o.guideTip[key] = why, nil
		if why == "class" then
			-- another class's guide (Hunter pets for a priest): its switch is dead and says so
			local classOnly
			for _, f in ipairs(tiles) do classOnly = classOnly or f.classOnly or (ns.modules[f.module] and ns.modules[f.module].classOnly) end
			o.guideTip[key] = "For " .. (ns.CLASS_PLURAL[classOnly] or tostring(classOnly)) .. " only. It is off for this character and uses nothing."
		elseif why == "none" then
			o.guideTip[key] = "Nothing here has a switch of its own."
		end
	end
	o.waits = { category = {}, guide = {}, page = {}, tab = {} }
end

-- Whether a switch waits for the end of combat. MenuSwitches.lua's combat refusal is static (the modules under a switch,
-- whatever their states), so each answer is asked once, in combat, and kept.
local function Waits(o, kind, key, tab, id)
	local cache = o.waits[kind]
	id = id or key
	local answer = cache[id]
	if answer == nil then
		answer = Tree.Blocked(kind, key, tab) == "combat"
		cache[id] = answer
	end
	return answer
end

local function TilesOn(o, tiles)
	local on, total = 0, 0
	for _, f in ipairs(tiles) do
		if Switchable(f) then
			total = total + 1
			if o.st.tileOn[f] then on = on + 1 end
		end
	end
	return on, total
end

-- Every line's state, the sections, the summary, the pick, the Undo, combat; an open guide's needs. Returns whether
-- anything differs from the last reading. The groups before are kept in o.prevOn (one table, reused).
local function Read(o)
	stats.reads = stats.reads + 1
	differs = false
	local st = o.st
	for key, on in pairs(st.on) do o.prevOn[key] = on end
	local combat = InCombat()
	Put(st, "combat", combat)
	-- every tile once (F.IsOn); the summary counts them all, a tile without a switch counting as on (it is set on its page)
	local tilesChanged, sum = false, 0
	for _, f in ipairs(o.allTiles) do
		local on = F.IsOn(f) and true or false
		if st.tileOn[f] ~= on then
			st.tileOn[f] = on
			tilesChanged, differs = true, true
		end
		if on then sum = sum + 1 end
	end
	Put(st, "sumOn", sum)
	Put(st, "sumTotal", #o.allTiles)
	-- a tab is on while its switch module is on or any of its tiles is (Menu.TabOn), a page while any tab is
	-- (Menu.PageOn), a category while any page is (Menu.CategoryOn); its count: its tiles on of its tiles
	local catsOn, guidesOn = 0, 0
	for _, c in ipairs(Tree.Categories()) do
		local key, anyPage, n, total = c.key, false, 0, 0
		for _, pageKey in ipairs(c.pages) do
			local pageOn = false
			for _, tab in ipairs(o.pageTabs[pageKey]) do
				local on = (tab.module ~= nil and F.ModuleOn(tab.module)) or TilesOn(o, tab.tiles) > 0
				Put(st.tabOn, tab.key, on)
				Put(st.tabDead, tab.key, combat and Waits(o, "tab", pageKey, tab.index, tab.key) or false)
				if on then pageOn = true end
			end
			Put(st.pageOn, pageKey, pageOn)
			Put(st.pageDead, pageKey, combat and Waits(o, "page", pageKey) or false)
			if pageOn then anyPage = true end
			local on, all = TilesOn(o, o.pageTiles[pageKey])
			n, total = n + on, total + all
		end
		Put(st.on, key, anyPage)
		Put(st.cnt, key, n)
		Put(st.tot, key, total)
		Put(st.dead, key, combat and Waits(o, "category", key) or false)
		if anyPage then catsOn = catsOn + 1 end
	end
	for _, key in ipairs(o.guideKeys) do
		local n, total = TilesOn(o, o.guideTiles[key])
		local on = n > 0 -- Menu.GuideOn: any of its tiles on
		Put(st.on, key, on)
		Put(st.cnt, key, n)
		Put(st.tot, key, total)
		Put(st.dead, key, o.guideWhy[key] or (combat and Waits(o, "guide", key) and "combat") or false)
		if on then guidesOn = guidesOn + 1 end
	end
	Put(st.sec, "interface", catsOn)
	Put(st.sec, "guides", guidesOn)
	if tilesChanged or st.pick == nil then Put(st, "pick", Tree.PickMatching() or false) end
	Put(st, "undo", Tree.CanUndo() and true or false)
	-- an open guide: what keeps an off tile from running (F.Blocker, asked only where there can be an answer)
	local open = o.open and o.cards[o.open]
	if open and open.kind == "guide" then
		for _, row in ipairs(open.tiles) do
			local f = row.feature
			local need = false
			if not st.tileOn[f] and Switchable(f) and (f.needs or (f.keys and f.keys[1] ~= "enabled" and not f.free)) then
				need = F.Blocker(f) or false
			end
			Put(st.need, f, need)
		end
	end
	return differs
end

-- The lines whose group changed since the reading before (o.prevOn; On <-> Off), 40 ms apart in their new order (on
-- ones first, then off ones, in menu order), per section: MenuSwitches.lua's Delays rule, so a quick pick's table and
-- this one agree key for key (Ruling 36; docs/harness/overview.lua proves it after Off, Quality of life only and
-- Everything).
local function GroupDelays(o)
	local before, on = o.prevOn, o.st.on
	local delays, changed = {}, {}
	for _, keys in ipairs({ o.catKeys, o.guideKeys }) do
		local step = 0
		for _, group in ipairs({ true, false }) do
			for _, key in ipairs(keys) do
				if on[key] == group and before[key] ~= nil and before[key] ~= group then
					delays[key] = step * STAGGER
					changed[key] = true
					step = step + 1
				end
			end
		end
	end
	return delays, changed
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

local function PaintBody(o, card, animate)
	if not card.open then return end
	local st = o.st
	local cardOff = not st.on[card.key]
	if card.kind == "category" then
		for _, pageKey in ipairs(card.pages) do
			local sw = card.pageSwitches[pageKey]
			sw:SetValue(st.pageOn[pageKey], animate)
			sw:SetEnabled(not st.pageDead[pageKey], WAITS)
			if sw.enabled and cardOff then sw:SetAlpha(0.45) end
			Tint(card.pageNames[pageKey], cardOff and "faint" or "text", animate)
			for tab, key in ipairs(card.tabKeys[pageKey] or NONE) do
				local tsw = card.tabSwitches[pageKey][tab]
				tsw:SetValue(st.tabOn[key], animate)
				tsw:SetEnabled(not st.tabDead[key], WAITS)
				if tsw.enabled and cardOff then tsw:SetAlpha(0.45) end
				Tint(card.tabNames[pageKey][tab], cardOff and "faint" or "muted", animate)
			end
		end
	else
		for _, row in ipairs(card.tiles) do
			local f = row.feature
			local has, wrong = F.HasSwitch(f), F.WrongClass(f)
			row.check:SetShown(has)
			row.check:SetValue(st.tileOn[f])
			local dead = (wrong or st.need[f]) and true or false
			row.check:SetEnabled(not dead) -- Widgets.Checkbox: a dead box at 0.35
			-- a guide that is off keeps its checks (shown at 0.35); a click on one turns the guide on
			if not dead and cardOff then row.check:SetAlpha(0.35) end
			Tint(row.name, (dead or cardOff) and "faint" or "text", animate)
		end
	end
end

local function PaintArrow(card, animate)
	local arrow = card.arrow
	local want = card.open and -math.pi / 2 or 0
	if arrow.target == want and (animate or arrow.angle == want) then return end
	arrow.target = want
	if animate then
		local from = arrow.angle
		Motion.Run(arrow, "turn", TURN, 0, function(p)
			arrow.angle = from + (want - from) * p
			arrow:SetRotation(arrow.angle)
		end, nil, EASE)
	else
		Motion.Stop(arrow, "turn")
		arrow.angle = want
		arrow:SetRotation(want)
	end
end

local function PaintFooter(o, animate)
	local st = o.st
	if o.footUndo and not st.undo then o.footUndo = false end -- the pick's Undo is gone (a profile change, a Reset)
	local text = o.footUndo and o.footText or (st.combat and FOOT_COMBAT or FOOT_REST)
	if o.footer:GetText() ~= text then
		o.footer:SetText(text)
		if animate then
			o.footer:SetAlpha(0)
			Fade(o.footer, "fade", 1, FOOT_FADE, 0, EASE)
		else
			Motion.Stop(o.footer, "fade")
			o.footer:SetAlpha(1)
		end
	end
	o.undo:SetShown(o.footUndo and true or false)
	o.undo:SetAlpha(st.combat and 0.35 or 1)
	o.undo:EnableMouse(not st.combat)
end

-- Every text, switch and colour from the states. animate: switches travel, colours ease; a line that changes group dims
-- at its delay.
local function ApplyAll(o, animate, delays)
	stats.applies = stats.applies + 1
	delays = delays or NONE
	local st = o.st
	o.summary:SetText(st.sumOn .. " of " .. st.sumTotal .. " on")
	o.pickBar:SetValue(st.pick or nil)
	o.pickBar:SetEnabled(not st.combat)
	o.pickBar:EnableMouse(true) -- dead, the bar itself keeps the pointer for its tooltip
	o.mix:SetShown(not st.pick)
	for sec, head in pairs(o.headings) do
		local n = st.sec[sec]
		head.count:SetText(n > 0 and (n .. " of " .. head.total .. " on") or "Off")
		Tint(head.title, n > 0 and "heading" or "muted", animate)
		head.switch:SetValue(n > 0, animate)
		head.switch:SetEnabled(not st.combat, WAITS)
	end
	for key, card in pairs(o.cards) do
		local on, dead = st.on[key], st.dead[key]
		local delay = delays[key] or 0
		card.count:SetText((on and (st.cnt[key] .. " of " .. st.tot[key]) or "Off") .. ((dead == true or dead == "combat") and AFTER_COMBAT or ""))
		Tint(card.name, on and "text" or "muted", animate, delay, DIM)
		IconOff(card.icon, not on, animate, delay)
		if card.choice then
			card.choice:SetValue(on and "on" or "off")
			card.choice:SetEnabled(not dead)
			card.choice:EnableMouse(true)
		else
			card.switch:SetValue(on, animate)
			card.switch:SetEnabled(not dead, o.guideTip[key] or WAITS)
		end
		PaintArrow(card, animate)
		PaintBody(o, card, animate)
	end
	PaintFooter(o, animate)
end

--------------------------------------------------------------------------------
-- Layout and motion
--------------------------------------------------------------------------------

local function Draw(item, y)
	item.drawnY = y
	item:SetPoint("TOPLEFT", item:GetParent(), "TOPLEFT", 0, -y)
end

local function SetHeightNow(card, h)
	card.drawnH = h
	card:SetHeight(h)
end

-- The list's bar: 4 wide, 10 after the content, as long as the view's share of the list (hidden when it all fits).
local function UpdateThumb(o)
	local scroll, thumb = o.scroll, o.thumb
	local range = scroll:GetVerticalScrollRange()
	local visible = scroll:GetHeight()
	if not (type(range) == "number" and range > 0 and type(visible) == "number" and visible > 0) then thumb:Hide() return end
	local height = math.max(24, visible * visible / (visible + range))
	thumb:SetHeight(height)
	thumb:ClearAllPoints()
	thumb:SetPoint("TOPLEFT", scroll, "TOPLEFT", CONTENT + GUTTER, -(scroll:GetVerticalScroll() / range) * (visible - height))
	thumb:Show()
end

-- The Off line: shown, "Off" fades in (160 ms, +40) and the rule draws from it (280 ms, +80); moved, it glides with
-- the lines; gone, the rule goes back into the label (200 ms ease-in), then the label fades (120 ms).
local function PlaceLine(line, y, shown, moving, duration, ease)
	local was = line.lineShown
	line.lineShown = shown
	if shown then
		if not was then
			line.leaving = false
			Motion.Stop(line, "move")
			Motion.Stop(line.label, "fade")
			Motion.Stop(line.rule, "draw")
			Draw(line, y)
			line:SetAlpha(1)
			line:Show()
			if moving then
				line.label:SetAlpha(0)
				Fade(line.label, "fade", 1, LINE_LABEL, LINE_LABEL_AFTER, EASE)
				line.rule:SetWidth(0.01)
				Motion.Run(line.rule, "draw", LINE_RULE, LINE_RULE_AFTER, function(p) line.rule:SetWidth(math.max(0.01, RULE_W * p)) end, nil, EASE)
			else
				line.label:SetAlpha(1)
				line.rule:SetWidth(RULE_W)
			end
		elseif moving and line.drawnY ~= y then
			local from = line.drawnY or y
			Motion.Run(line, "move", duration, 0, function(p) Draw(line, from + (y - from) * p) end, nil, ease)
		else
			Motion.Stop(line, "move")
			Draw(line, y)
			if not moving then
				Motion.Stop(line.label, "fade")
				Motion.Stop(line.rule, "draw")
				line.label:SetAlpha(1)
				line.rule:SetWidth(RULE_W)
			end
		end
	else
		if was and moving then
			line.leaving = true
			local from = line.rule:GetWidth()
			if type(from) ~= "number" or from <= 0 then from = RULE_W end
			Motion.Run(line.rule, "draw", LINE_BACK, 0, function(p) line.rule:SetWidth(math.max(0.01, from * (1 - p))) end, nil, EaseIn)
			Fade(line.label, "fade", 0, LINE_LABEL_OUT, LINE_LABEL_OUT_AFTER, EaseIn, function()
				line.leaving = false
				if not line.lineShown then line:Hide() end
			end)
		elseif not (line.leaving and moving) then
			line.leaving = false
			Motion.Stop(line.label, "fade")
			Motion.Stop(line.rule, "draw")
			line:Hide()
		end
		if not line:IsShown() then Draw(line, y) end
	end
end

-- A heading or a line to its resting y: at once (not moving, or its first placing), or gliding there (`duration` after
-- `delay`); a line changing group is drawn above the others while it travels.
local function MoveItem(item, moving, duration, delay, ease, raise)
	local to = item.y
	item.baseLevel = item.baseLevel or item:GetFrameLevel()
	if not (moving and item.placed) then
		if item.drawnY ~= to or item.target ~= to then
			Motion.Stop(item, "move")
			item:SetFrameLevel(item.baseLevel)
			Draw(item, to)
		end
		item.target, item.placed = to, true
		return
	end
	if item.target == to then return end -- at rest there, or on its way
	item.target = to
	local from = item.drawnY or to
	if raise then item:SetFrameLevel(item.baseLevel + 3) end
	Motion.Run(item, "move", duration, delay or 0, function(p) Draw(item, from + (to - from) * p) end, function()
		item:SetFrameLevel(item.baseLevel)
	end, ease)
end

-- The resting place of every heading, line and Off line (item.y / line.want), the open line's height (card.h), the
-- list's height. Nothing allocated.
-- One section's heading, its on lines, its Off line and its off lines from y; returns the y after them.
local function SectionTargets(o, sec, keys, line, y)
	local on = o.st.on
	o.headings[sec].y = y
	y = y + HEAD_H
	local anyOff = false
	for _, key in ipairs(keys) do
		local card = o.cards[key]
		card.h = LINE_H + (card.open and card.bodyH or 0)
		if on[key] then
			card.y = y
			y = y + card.h + GAP
		else
			anyOff = true
		end
	end
	line.y, line.want = y, anyOff
	if anyOff then y = y + OFF_H end
	for _, key in ipairs(keys) do
		local card = o.cards[key]
		if not on[key] then
			card.y = y
			y = y + card.h + GAP
		end
	end
	return y
end

local function Targets(o)
	local y = SectionTargets(o, "interface", o.catKeys, o.lines.interface, 0)
	return SectionTargets(o, "guides", o.guideKeys, o.lines.guides, y + HEAD_GAP)
end

-- opts: reorder (a state change: 300 ms ease-out cubic, delays by key, changed keys drawn above), unfold ("open" |
-- "fold": a line's body; the rest glide 280 ms, or 220 ms after the 60 ms its rows take to leave).
local function Layout(o, moving, opts)
	stats.layouts = stats.layouts + 1
	opts = opts or NONE
	local delays, changed = opts.delays or NONE, opts.changed or NONE
	local total = Targets(o)
	o.child:SetHeight(total + LIST_FOOT)
	o.total = total
	local duration, ease, after = REORDER, MOVE, 0
	if opts.unfold == "open" then
		duration, ease = OPEN, EASE
	elseif opts.unfold == "fold" then
		duration, ease, after = FOLD, EASE, FOLD_AFTER
	end
	-- the guides' heading glides with the lines above it; the Interface heading stays at the top
	for _, head in pairs(o.headings) do MoveItem(head, moving, duration, after, ease) end
	for key, card in pairs(o.cards) do
		MoveItem(card, moving, duration, after + (delays[key] or 0), ease, changed[key])
		-- the line's own height: it unfolds (280 ms) or folds (220 ms after its rows left)
		local h = card.h
		if card.targetH ~= h or (not moving and card.drawnH ~= h) then
			card.targetH = h
			if moving and card.placedH then
				local from, opening = card.drawnH or LINE_H, h > (card.drawnH or LINE_H)
				Motion.Run(card, "grow", opening and OPEN or FOLD, opening and 0 or FOLD_AFTER, function(p)
					SetHeightNow(card, from + (h - from) * p)
				end, function()
					if not card.open then card.body:Hide() end
				end, EASE)
			else
				Motion.Stop(card, "grow")
				SetHeightNow(card, h)
				Motion.Stop(card.body, "fade")
				card.body:SetAlpha(1)
				card.body:SetShown(card.open)
			end
		elseif not moving then
			Motion.Stop(card.body, "fade")
			card.body:SetAlpha(1)
			card.body:SetShown(card.open)
		end
		card.placedH = true
	end
	for _, line in pairs(o.lines) do
		local same = line.placed and line.target == line.y and line.lineShown == line.want
		if not same or not moving then PlaceLine(line, line.y, line.want, moving and line.placed, duration, ease) end
		line.target, line.placed = line.y, true
	end
	UpdateThumb(o)
end

-- A line that opened near the bottom: the list glides (280 ms) so its rows come into sight, its top kept in view.
local function Follow(o, card, moving)
	local scroll = o.scroll
	local view = scroll:GetHeight()
	if not (type(view) == "number" and view > 0) then return end
	local current = scroll:GetVerticalScroll() or 0
	local need = math.min(card.y, card.y + card.h + GAP - view)
	local most = math.max(0, (o.total or 0) + LIST_FOOT - view)
	need = math.min(need, most)
	if need <= current then return end
	if moving then
		Motion.Run(scroll, "glide", OPEN, 0, function(p) scroll:SetVerticalScroll(current + (need - current) * p) UpdateThumb(o) end, nil, EASE)
	else
		Motion.Stop(scroll, "glide")
		scroll:SetVerticalScroll(need)
		UpdateThumb(o)
	end
end

-- One line opened (the others fold) or folded: its rows fade in after 60 ms (200 ms) while it grows (280 ms), or leave
-- (100 ms) before it folds (220 ms); the lines below glide with it.
local function SetOpen(o, key, open, animate)
	local card = o.cards[key]
	if not card then return end
	local want = o.open
	if open then
		want = key
	elseif o.open == key then
		want = nil
	end
	if want == o.open then return end
	local was = o.open and o.cards[o.open]
	o.open = want
	if was then was.open = false end
	if want then card.open = true end
	local moving = Moving(o, animate)
	if want then
		-- its rows read and drawn at once: a switch never travels when its rows come into view (anything else the
		-- reading finds changed is drawn too, else the next refresh would find nothing new to paint)
		if Read(o) then ApplyAll(o, false) else PaintBody(o, card, false) end
		Motion.Stop(card.body, "fade")
		card.body:Show()
		if moving then
			card.body:SetAlpha(0)
			Fade(card.body, "fade", 1, ROWS_IN, ROWS_IN_AFTER, EASE)
		else
			card.body:SetAlpha(1)
		end
	end
	if was then
		if moving then
			Fade(was.body, "fade", 0, ROWS_OUT, 0, EaseIn)
		else
			Motion.Stop(was.body, "fade")
			was.body:Hide()
		end
		PaintArrow(was, moving)
	end
	PaintArrow(card, moving)
	Layout(o, moving, { unfold = want and "open" or "fold" })
	if want then Follow(o, card, moving) end
end

--------------------------------------------------------------------------------
-- The switches' handlers (each kept as control.onChange)
--------------------------------------------------------------------------------

local function RefreshAll()
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
end

local function CatsOff()
	local n = 0
	for _, c in ipairs(Tree.Categories()) do
		if not Tree.CategoryOn(c.key) then n = n + 1 end
	end
	return n
end

local function SetFooter(o, text, undo)
	o.footText, o.footUndo = text, undo
	PaintFooter(o, Moving(o, true))
end

-- A quick pick: Spookie's setup for every line (MenuSwitches.lua's Pick refreshes the window, so the lines move with its
-- delays), then the footer says what it did, with Undo; the reload bar counts the hook features now off.
function Overview.Pick(name)
	local o = live
	local ok = Tree.Pick(name)
	if not o then return ok end
	if not ok then
		o.pickBar:SetValue(o.st.pick or nil) -- refused (combat): the choice shows the state again
		return false
	end
	local text = PICK_DONE[name]
	if name == "qol" then
		local n = CatsOff()
		text = ("Quality of life only: %d %s off"):format(n, n == 1 and "category is" or "categories are")
	end
	SetFooter(o, text, Tree.CanUndo()) -- the reload bar was counted by the pick's own Panel.RefreshAll
	return true
end

-- The last pick undone (every tile, module switch and the memory it cleared); the footer back at rest.
function Overview.Undo()
	local o = live
	local ok = Tree.Undo()
	if o and ok then SetFooter(o, nil, false) end
	return ok
end

-- A control flipped but refused (combat): drawn back to the state.
local function Refused(o)
	if live then ApplyAll(o, false) end
end

local function OnCategory(o, key, value)
	local ok = Tree.SetCategory(key, value == "on")
	if not ok then Refused(o) end
end

local function OnGuide(o, key, value)
	local ok = Tree.SetGuide(key, value)
	if not ok then Refused(o) end
end

local function OnSection(o, sec, value)
	local ok = Tree.SetSection(sec, value)
	if not ok then Refused(o) end
end

local function OnPage(o, pageKey, value)
	local ok = Tree.SetPage(pageKey, value)
	if not ok then Refused(o) end
end

local function OnTab(o, pageKey, tab, value)
	local ok = Tree.SetTab(pageKey, tab, value)
	if not ok then Refused(o) end
end

-- A feature's check: refused in combat when its tab waits; on in a guide that is off, the guide comes on first (each
-- of its features as it was; MenuSwitches.lua refreshes the window), then this one with one more refresh only when it
-- is still not as asked.
local function OnTile(o, card, f, value)
	local pageKey, tab = Tree.TileTab(f)
	if pageKey and Tree.Blocked("tab", pageKey, tab) == "combat" then Refused(o) return end
	value = value and true or false
	local restored = value and not o.st.on[card.key]
	if restored then Tree.SetGuide(card.key, true) end
	if (F.IsOn(f) and true or false) ~= value then
		F.Set(f, value)
		RefreshAll()
	elseif not restored then
		Refused(o) -- nothing to write: the check shows the state again
	end
end

local function OpenTile(f)
	local pageId, tab, target = F.Target(f)
	if pageId and ns.Panel and ns.Panel.ShowPage then ns.Panel.ShowPage(pageId, { how = "jump", tab = tab, target = target }) end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Hover(card, on)
	card.hovered = on
	card.border:SetColor(on and "lineHi" or "hair")
	local arrow = card.arrow
	local from, to = arrow:GetAlpha(), on and 0.95 or 0.6
	if Motion.reduced then arrow:SetAlpha(to) else Motion.Run(arrow, "hover", HOVER, 0, function(p) arrow:SetAlpha(from + (to - from) * p) end) end
end

-- A control on a line keeps the line under the pointer (its edge) and shows its tooltip.
local function Hooks(control, card, tip)
	control:HookScript("OnEnter", function(self)
		Hover(card, true)
		if tip then tip(self) end
	end)
	control:HookScript("OnLeave", function()
		Hover(card, false)
		GameTooltip:Hide()
	end)
end

local function SwitchTip(title, onText, offText)
	return function(self)
		if self.why then Tip(self, title, self.why) return end
		Tip(self, title, self.value and onText or offText)
	end
end

-- A row of an open category: a page (or a tab, x +14 and `muted`), its name opening it ("Open" under the pointer), its
-- small switch at the column's right end.
local function NewPageRow(o, card, x, y, title, pageKey, tab, multi)
	local name = CreateFrame("Button", nil, card.body)
	name.text = Style.Text(name, 12, tab and "muted" or "text")
	name.text:SetPoint("LEFT", name, "LEFT", 0, 0)
	name.text:SetText(title)
	name.text:SetJustifyH("LEFT")
	name.text:SetWordWrap(false)
	name.text:SetWidth(GRID_COL - (tab and TAB_INDENT or 0) - 26 - 8)
	name:SetSize(math.min(GRID_COL - 34, math.ceil(name.text:GetStringWidth() or 0) + 4), PAGE_ROW)
	name:SetPoint("TOPLEFT", card.body, "TOPLEFT", x + (tab and TAB_INDENT or 0), -y)
	name:SetScript("OnClick", function() OpenPage(pageKey, tab) end)
	Hooks(name, card, function(self)
		Tint(self.text, "text", false)
		Tip(self, "Open", nil, nil, "ANCHOR_TOP")
	end)
	-- back to its own colour (only this name: `muted` a tab, `text` a page, `faint` in a line that is off)
	name:HookScript("OnLeave", function(self) Tint(self.text, o.st.on[card.key] and (tab and "muted" or "text") or "faint", false) end)
	local sw = Widgets.Switch(card.body, { small = true })
	sw:SetPoint("TOPRIGHT", card.body, "TOPLEFT", x + GRID_COL, -(y + (PAGE_ROW - 14) / 2))
	local info = Tree.Page(pageKey)
	if tab then
		sw.onChange = function(value) ns.ByPlayer(OnTab, o, pageKey, tab, value) end
		Hooks(sw, card, SwitchTip(title, "On. Off: nothing of it runs; your settings are kept.", "Off. Click to turn it on."))
	else
		sw.onChange = function(value) ns.ByPlayer(OnPage, o, pageKey, value) end
		Hooks(sw, card, SwitchTip(info.title, (multi and "All its tabs at once. " or "") .. "On. Off: nothing of it runs; your settings are kept.",
			(multi and "All its tabs at once. " or "") .. "Off. Click to turn it on."))
	end
	return name.text, sw
end

local function BuildCategoryBody(o, card, c)
	card.pages = c.pages
	card.pageSwitches, card.tabSwitches, card.pageNames, card.tabNames, card.tabKeys = {}, {}, {}, {}, {}
	local rowTop, rowH = GRID_TOP, 0
	for index, pageKey in ipairs(c.pages) do
		local column = (index - 1) % 2
		if column == 0 and index > 1 then
			rowTop = rowTop + rowH
			rowH = 0
		end
		local x = GRID_X + column * (GRID_COL + GRID_GAP)
		local info = Tree.Page(pageKey)
		local multi = #info.tabs > 1 or info.forceTabs and true or false
		local y = rowTop
		card.pageNames[pageKey], card.pageSwitches[pageKey] = NewPageRow(o, card, x, y, info.title, pageKey, nil, multi)
		y = y + PAGE_ROW
		if multi then
			card.tabSwitches[pageKey], card.tabNames[pageKey], card.tabKeys[pageKey] = {}, {}, {}
			for tab, spec in ipairs(info.tabs) do
				card.tabNames[pageKey][tab], card.tabSwitches[pageKey][tab] = NewPageRow(o, card, x, y, spec.title or info.title, pageKey, tab)
				card.tabKeys[pageKey][tab] = pageKey .. "." .. tab
				y = y + PAGE_ROW
			end
		end
		rowH = math.max(rowH, y - rowTop)
	end
	card.bodyH = rowTop + rowH + BODY_FOOT
end

-- A guide's features: "Open <guide>" (11 `muted`), then a check and a name each, three columns of 203 from x 48, rows
-- 22; a name is cut with "..." at 178 and the tooltip has it whole, its line and its note.
local function BuildGuideBody(o, card, key)
	local info = Tree.Page(key)
	local open = CreateFrame("Button", nil, card.body)
	open.text = Style.Text(open, 11, "muted")
	open.text:SetPoint("LEFT")
	open.text:SetText("Open " .. info.title)
	open:SetSize(math.ceil(open.text:GetStringWidth() or 0) + 4, TILE_ROW)
	open:SetPoint("TOPLEFT", card.body, "TOPLEFT", GRID_X, -GRID_TOP)
	open:SetScript("OnClick", function() OpenPage(key) end)
	Hooks(open, card, function(self) self.text:SetTextColor(Style.Color("text")) end)
	open:HookScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	card.openButton = open
	card.tiles = {}
	local list = Tree.Tiles(key)
	for index, f in ipairs(list) do
		local column, line = (index - 1) % TILE_COLUMNS, math.floor((index - 1) / TILE_COLUMNS)
		local row = CreateFrame("Frame", nil, card.body)
		row:SetSize(TILE_COL - 3, TILE_ROW)
		row:SetPoint("TOPLEFT", card.body, "TOPLEFT", GRID_X + column * TILE_COL, -(TILE_TOP + line * TILE_ROW))
		row.feature = f
		row.check = Widgets.Checkbox(row, {})
		row.check:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.check.onChange = function(value) ns.ByPlayer(OnTile, o, card, f, value) end
		-- a left click only: a right-click resets elsewhere in the window and must not toggle here
		row.check:RegisterForClicks("LeftButtonUp")
		row.check:SetScript("OnClick", function(self)
			self:SetValue(not self.value)
			self.onChange(self.value)
		end)
		local nameButton = CreateFrame("Button", nil, row)
		row.name = Style.Text(nameButton, 12, "text")
		row.name:SetPoint("LEFT", nameButton, "LEFT", 0, 0)
		row.name:SetWidth(TILE_NAME_W)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.name:SetText(f.title)
		nameButton:SetPoint("LEFT", row, "LEFT", 14 + 7, 0)
		nameButton:SetSize(TILE_NAME_W, TILE_ROW)
		nameButton:SetScript("OnClick", function() OpenTile(f) end)
		local function TileTip(self)
			local note = o.st.need[f] and ("Needs " .. o.st.need[f]) or F.Note(f)
			Tip(self, f.title, f.line, note, "ANCHOR_RIGHT")
		end
		Hooks(nameButton, card, TileTip)
		Hooks(row.check, card, TileTip)
		card.tiles[index] = row
	end
	card.bodyH = TILE_TOP + math.ceil(#list / TILE_COLUMNS) * TILE_ROW + BODY_FOOT
end

local function NewCard(o, key, kind, title, iconKey)
	local card = CreateFrame("Frame", nil, o.child)
	card:SetSize(CONTENT, LINE_H)
	card:SetClipsChildren(true)
	card.key, card.kind, card.open, card.h, card.y = key, kind, false, LINE_H, 0
	Style.Solid(card, "BACKGROUND", "panel"):SetAllPoints()
	card.border = Style.Border(card, "hair")
	card.head = CreateFrame("Button", nil, card)
	card.head:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
	card.head:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, 0)
	card.head:SetHeight(LINE_H)
	card.head:SetScript("OnClick", function() SetOpen(o, key, not card.open, true) end)
	card.head:SetScript("OnEnter", function() Hover(card, true) end)
	card.head:SetScript("OnLeave", function() Hover(card, false) end)
	card.icon = ns.MenuIcons.Create(card.head, iconKey, ICON)
	card.icon:SetPoint("TOPLEFT", card.head, "TOPLEFT", ICON_X, -ICON_Y)
	card.name = Style.Text(card.head, 14, "text")
	card.name:SetPoint("LEFT", card.head, "LEFT", NAME_X, 0)
	card.name:SetText(title)
	card.count = Style.Text(card.head, 11, "muted")
	card.count:SetPoint("BOTTOMLEFT", card.name, "BOTTOMRIGHT", 10, 1)
	card.arrow = card.head:CreateTexture(nil, "ARTWORK")
	card.arrow:SetSize(ARROW, ARROW)
	card.arrow:SetPoint("RIGHT", card.head, "RIGHT", -ARROW_RIGHT, 0)
	card.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
	card.arrow:SetVertexColor(Style.Color("muted"))
	card.arrow:SetAlpha(0.6)
	card.arrow.angle = 0
	card.body = CreateFrame("Frame", nil, card)
	card.body:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -LINE_H)
	card.body:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, -LINE_H)
	card.body:SetHeight(1)
	card.body:Hide()
	local rule = Style.Solid(card.body, "ARTWORK", "hair")
	rule:SetPoint("TOPLEFT", card.body, "TOPLEFT", 12, 0)
	rule:SetPoint("TOPRIGHT", card.body, "TOPRIGHT", -12, 0)
	rule:SetHeight(1)
	card.SetOpen = function(self, open) SetOpen(o, self.key, open, true) end
	o.cards[key] = card
	return card
end

local function NewCategoryCard(o, c)
	local card = NewCard(o, c.key, "category", c.title, c.icon)
	local choice
	choice = Widgets.Segmented(card.head, {
		choices = { { value = "on", label = "On" }, { value = "off", label = "Off" } },
		height = CHOICE_H, buttonWidth = CHOICE_W,
		onChange = function(value) choice.onChange(value) end,
	})
	choice:SetPoint("RIGHT", card.head, "RIGHT", -CONTROL_RIGHT, 0)
	choice.onChange = function(value) ns.ByPlayer(OnCategory, o, c.key, value) end
	card.choice = choice
	local function DeadTip(self)
		if o.st.dead[c.key] then Tip(self, c.title, WAITS) end
	end
	Hooks(choice, card, DeadTip)
	for _, button in ipairs(choice.buttons) do Hooks(button, card) end
	BuildCategoryBody(o, card, c)
	card.body:SetHeight(card.bodyH)
	return card
end

local function NewGuideCard(o, key)
	local info = Tree.Page(key)
	local card = NewCard(o, key, "guide", info.title, key)
	local sw = Widgets.Switch(card.head, {})
	sw:SetPoint("RIGHT", card.head, "RIGHT", -CONTROL_RIGHT, 0)
	sw.onChange = function(value) ns.ByPlayer(OnGuide, o, key, value) end
	card.switch = sw
	Hooks(sw, card, SwitchTip(info.title, "On. Off: none of it runs or loads; your settings are kept.", "Off: none of it runs or loads. Click to turn it on."))
	BuildGuideBody(o, card, key)
	card.body:SetHeight(card.bodyH)
	return card
end

local function NewHeading(o, sec, total)
	local head = CreateFrame("Frame", nil, o.child)
	head:SetSize(CONTENT, HEAD_H)
	head.key, head.total, head.y = sec, total, 0
	head.title = Style.Text(head, 14, "heading")
	head.title:SetPoint("LEFT", head, "TOPLEFT", 0, -16)
	head.title:SetText(SECTIONS[sec])
	head.switch = Widgets.Switch(head, { small = true })
	head.switch:SetPoint("RIGHT", head, "TOPRIGHT", 0, -16)
	head.switch.onChange = function(value) ns.ByPlayer(OnSection, o, sec, value) end
	head.switch:HookScript("OnEnter", function(self)
		if self.why then Tip(self, SECTIONS[sec], self.why) return end
		Tip(self, SECTIONS[sec], self.value and "On. Off: every one of them at once; each comes back as it was." or "Off. Click: each comes back as it was.")
	end)
	head.switch:HookScript("OnLeave", function() GameTooltip:Hide() end)
	head.count = Style.Text(head, 11, "muted")
	head.count:SetPoint("RIGHT", head.switch, "LEFT", -10, 0)
	head.rule = Style.Solid(head, "ARTWORK", "heading", 0.22)
	head.rule:SetHeight(1)
	head.rule:SetPoint("LEFT", head.title, "RIGHT", 10, 0)
	head.rule:SetPoint("RIGHT", head.count, "LEFT", -10, 0)
	o.headings[sec] = head
	return head
end

local function NewOffLine(o, sec)
	local line = CreateFrame("Frame", nil, o.child)
	line:SetSize(CONTENT, OFF_H)
	line:EnableMouse(false)
	line.label = Style.Text(line, 11, "muted")
	line.label:SetPoint("TOPLEFT", line, "TOPLEFT", 0, -2)
	line.label:SetText("Off")
	line.rule = Style.Solid(line, "ARTWORK", "lineHi")
	line.rule:SetPoint("TOPLEFT", line, "TOPLEFT", RULE_X, -8)
	line.rule:SetSize(RULE_W, 1)
	line:Hide()
	line.y, line.want = 0, false
	o.lines[sec] = line
	return line
end

-- "Don't like it? [Back to your old UI]" at the title row's right (0.99.18, the user 2026-10-23): Original UI's
-- restore, every part ticked. Shown while Original UI is kept and not the UI in use; faint in combat.
local function UpdateOldUI(o)
	local O = ns.Original
	local shown = O and O.Exists() and not (ns.Profiles and ns.Profiles.IsPristine and ns.Profiles.IsPristine(ns.Profiles.Active())) and true or false
	o.oldUI:SetShown(shown)
	o.oldUIText:SetShown(shown)
	-- the menu's fight flag: InCombatLockdown is still false at PLAYER_REGEN_DISABLED (Panel.lua)
	if shown then ns.ProfilePopups.SetUsable(o.oldUI, not (ns.Menu and ns.Menu.InCombat and ns.Menu.InCombat() or InCombatLockdown())) end
end

local function Build(frame)
	local o = { frame = frame, cards = {}, headings = {}, lines = {}, catKeys = {}, guideKeys = {}, prevOn = {},
		guideWhy = {}, guideTip = {}, open = nil,
		st = { on = {}, cnt = {}, tot = {}, dead = {}, sec = {}, pageOn = {}, pageDead = {}, tabOn = {}, tabDead = {}, tileOn = {}, need = {} } }
	for index, c in ipairs(Tree.Categories()) do o.catKeys[index] = c.key end
	for index, key in ipairs(Tree.Guides()) do o.guideKeys[index] = key end
	CacheTiles(o)

	o.title = Style.Text(frame, 18, "text")
	o.title:SetPoint("TOPLEFT", 0, 0)
	o.title:SetText("Overview")
	o.summary = Style.Text(frame, 11, "muted")
	o.summary:SetPoint("BOTTOMLEFT", o.title, "BOTTOMRIGHT", 10, 2)
	o.oldUI = Widgets.Button(frame, "Back to your old UI", function(self)
		if InCombatLockdown() or not ns.ProfilePopups then return end
		ns.ProfilePopups.OpenRestore(self)
	end)
	o.oldUI:SetSize(math.ceil(o.oldUI.text:GetStringWidth() or 0) + 24, 22)
	o.oldUI:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 2)
	o.oldUI:HookScript("OnEnter", function(self)
		Tip(self, "Back to your old UI", (ns.Menu and ns.Menu.InCombat and ns.Menu.InCombat() or InCombatLockdown()) and "After combat." or "Your UI from before SpookieUI: settings, layout, keybinds, action bars, macros and game settings. You untick what to keep; the interface reloads once.")
	end)
	o.oldUI:HookScript("OnLeave", function() GameTooltip:Hide() end)
	o.oldUIText = Style.Text(frame, 11, "muted")
	o.oldUIText:SetPoint("RIGHT", o.oldUI, "LEFT", -10, 0)
	o.oldUIText:SetText("Don't like it?")

	local bar
	bar = Widgets.Segmented(frame, { choices = PICKS, height = 24, onChange = function(value) bar.onChange(value) end })
	bar:SetPoint("TOPLEFT", 0, -PICKS_Y)
	bar.onChange = function(value) Overview.Pick(value) end
	bar:SetScript("OnEnter", function(self) if live and live.st.combat then Tip(self, "Quick picks", WAITS) end end)
	bar:SetScript("OnLeave", function() GameTooltip:Hide() end)
	for index, button in ipairs(bar.buttons) do
		local pick = PICKS[index]
		button:HookScript("OnEnter", function(self) Tip(self, pick.label, pick.tip) end)
		button:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end
	o.pickBar = bar
	o.mix = Style.Text(frame, 11, "muted")
	o.mix:SetPoint("LEFT", bar, "RIGHT", 12, 0)
	o.mix:SetText("Your own mix")
	o.mix:Hide()

	-- The list runs to the window's right edge with its gutter reserved: the 678 content, 10, the 4-unit bar.
	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -LIST_Y)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", GUTTER + BAR, FOOTER)
	scroll:SetSize(CONTENT + GUTTER + BAR, 1)
	scroll:EnableMouseWheel(true)
	o.scroll = scroll
	o.thumb = Style.Solid(scroll, "OVERLAY", "lineHi")
	o.thumb:SetWidth(BAR)
	o.thumb:SetPoint("TOPLEFT", scroll, "TOPLEFT", CONTENT + GUTTER, 0)
	o.thumb:Hide()
	scroll:SetScript("OnMouseWheel", function(self, delta)
		Motion.Stop(self, "glide")
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * WHEEL)))
		UpdateThumb(o)
	end)
	scroll:SetScript("OnScrollRangeChanged", function() UpdateThumb(o) end)
	o.child = CreateFrame("Frame", nil, scroll)
	o.child:SetSize(CONTENT, 1)
	scroll:SetScrollChild(o.child)

	NewHeading(o, "interface", #o.catKeys)
	for _, c in ipairs(Tree.Categories()) do NewCategoryCard(o, c) end
	NewOffLine(o, "interface")
	NewHeading(o, "guides", #o.guideKeys)
	for _, key in ipairs(o.guideKeys) do NewGuideCard(o, key) end
	NewOffLine(o, "guides")

	local footLine = Style.Solid(frame, "BORDER", "hair")
	footLine:SetHeight(1)
	footLine:SetPoint("BOTTOMLEFT", 0, FOOTER)
	footLine:SetPoint("BOTTOMRIGHT", 0, FOOTER)
	o.footer = Style.Text(frame, 11, "muted")
	o.footer:SetPoint("BOTTOMLEFT", 0, 8)
	o.footer:SetText(FOOT_REST)
	o.undo = Widgets.Button(frame, "Undo", function() Overview.Undo() end)
	o.undo:SetSize(math.ceil(o.undo.text:GetStringWidth() or 0) + 16, 18)
	o.undo:SetPoint("LEFT", o.footer, "RIGHT", 10, 0)
	o.undo:Hide()

	-- Combat starting or ending while the page shows: the picks, section switches and waiting lines die or wake through
	-- the overlay's Refresh, from Panel's one combat listener (Panel.RefreshAll; final review 2026-10-19: one listener,
	-- the fight flag set before anything repaints).

	live = o
	Read(o)
	ApplyAll(o, false)
	Layout(o, false)
	UpdateOldUI(o)
end

--------------------------------------------------------------------------------
-- The API
--------------------------------------------------------------------------------

-- Settings changed under the page (a switch, a pick, a reset, combat): the states read, and painted and laid out only
-- when one differs. animate: the lines that changed group move with the delays (spec 5).
function Overview.Refresh(animate)
	local o = live
	if not o then return end
	UpdateOldUI(o)
	local force = o.dirty
	o.dirty = false
	if not Read(o) and not force then return end
	local delays, changed = GroupDelays(o)
	local moving = Moving(o, animate)
	ApplyAll(o, moving, delays)
	Layout(o, moving, { reorder = true, delays = delays, changed = changed })
	o.lastDelays = delays
end

function Overview.Cards() return live and live.cards or {} end
function Overview.Heading(sec) return live and live.headings[sec] end
function Overview.OffLine(sec) return live and live.lines[sec] end
function Overview.PickBar() return live and live.pickBar end
function Overview.Mix() return live and live.mix end
function Overview.Summary() return live and live.summary:GetText() end
function Overview.Footer() return live and live.footer:GetText() end
-- docs/harness/overview.lua
function Overview.Title() return live and live.title end
function Overview.OldUI() return live and live.oldUI end
function Overview.Scroll() return live and live.scroll end
function Overview.Thumb() return live and live.thumb end
function Overview.FooterText() return live and live.footer end
function Overview.UndoButton() return live and live.undo end
function Overview.LastDelays() return live and live.lastDelays end
function Overview.Stats() return stats end
function Overview.States() return live and live.st end -- the last reading (read it): on, cnt, tot, pageOn, tabOn, pick...

ns.RegisterModule(MODULE_ID, {
	group = "Modules",
	title = "Overview",
	passive = true, -- no neutral needed (the setup's Off): a page of the options window
	defaults = {},
})

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	search = "overview modules features categories guides tools switches on off quick picks everything quality of life",
	overlay = {
		ShouldShow = function() return true end,
		Build = function(frame) Build(frame) end,
		-- Opening the page: every line at rest at once (nothing replays).
		OnShow = Guard(function()
			local o = live
			if not o then return end
			CacheTiles(o) -- the registry's tiles as they are now (a feature registered since)
			o.dirty = true
			Overview.Refresh(false)
		end),
		-- Panel.RefreshAll while the page shows: whatever changed moves (spec 5: wherever the switch was flipped).
		Refresh = Guard(function() Overview.Refresh(true) end),
		OnHide = function()
			GameTooltip:Hide()
		end,
	},
}
