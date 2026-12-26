-- Professions > Recipes window: the list (docs/mockups/professions-recipes-v2.html, spec "List", "Selection" and the
-- Motion table). Our own virtual list in a clipping ScrollFrameTemplate (Blizzard's MinimalScrollBar), because its
-- motion needs rows that keep their frame:
--   * element kinds: "header" (26 high, 4 above it unless first), "note" (24, a faint line with a tooltip) and "item"
--     (34): a row that looks like the item it is - a 28 item button at 8, 3 fully inside the row (icon inset 1, a
--     1-unit quality line inside its edge, white quality a faint 0.18 white line; bags-greenarrow 11 x 12 in its top
--     left for an upgrade; the icon's vertex colour red when you cannot wear it; a count bottom right), the name 12 at
--     44, 5 in its quality colour, the second line 10 grey at 44, 20, and one right column: a number (the skill a
--     recipe needs, in its difficulty colour), a short text, or a chip ("Ready", 0.14 tint). No prices on recipe rows.
--   * headers: Blizzard's professions-recipe-header 3-slice, its expand / collapse icon at 6, 5, "Learn now (29)" 12
--     gold with the count grey, a range ("151-225") 10 grey at the right.
--   * select: professions_recipe_active under the row, one bar per list, sliding 140 ms ease-out (SetPoint y); never
--     on a header or a note; hover: professions_recipe_hover at 0.55 in the HIGHLIGHT layer (instant, Blizzard's).
--   * fold and search (in place, per key): rows that stay slide to their new place 280 ms ease-out, new rows fade in
--     with a 6-unit rise, 200 ms, 40 ms apart (at most 8), starting after 60; rows that go fade 120 ms ease-in; the bar
--     moves with its row or fades when its row went; nothing replays.
--   * scrolling binds rows at once (no motion). Reduce motion or combat: every tween is its end state.
-- A row is bound to its element's key while it is on screen: the same frame for the same element across a redraw
-- (docs/harness/wave9.lua checks the identity). Pool: as many rows as fit plus those still fading.
local _, ns = ...

local Motion = ns.Motion
local Guard = ns.Guard("professions list")

local L = {}
ns.RecipesList = L

L.ROW_H, L.HEADER_H, L.NOTE_H, L.HEADER_GAP = 34, 26, 24, 4
L.ICON_X, L.ICON = 8, 28
L.TEXT_X = 44
L.RIGHT_W = 52 -- the right column's room: name and second line end this far from the row's right edge
L.SCROLL_ROOM = 14 -- rows end this far left of the list's right edge (the scroll bar)
local MOVE, OUT, IN, IN_DELAY, STAGGER, STAGGER_MAX, RISE = 0.28, 0.12, 0.2, 0.06, 0.04, 8, 6
local SELECT_SLIDE = 0.14
L.MOTION = { move = MOVE, out = OUT, ["in"] = IN, delay = IN_DELAY, stagger = STAGGER, select = SELECT_SLIDE }

-- An atlas, else its Camelot "-c60" twin (Forever's table names most profession atlases so), else a flat colour.
local function HasAtlas(name)
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end
local function AtlasName(name)
	if HasAtlas(name) then return name end
	if HasAtlas(name .. "-c60") then return name .. "-c60" end
	return nil
end
local function SetAtlasOr(texture, atlas, r, g, b, a)
	local name = AtlasName(atlas)
	if name then texture:SetAtlas(name) return true end
	texture:SetColorTexture(r or 0.3, g or 0.25, b or 0.1, a or 0.6)
	return false
end
L.HasAtlas, L.AtlasName, L.SetAtlasOr = HasAtlas, AtlasName, SetAtlasOr

local function EaseIn(t) return t * t * t end
-- No motion with Reduce motion or in combat (docs/DESIGN.md "In the game": nothing animates in combat).
local function Calm() return Motion.reduced or (InCombatLockdown and InCombatLockdown()) and true or false end
L.Calm = Calm

--------------------------------------------------------------------------------
-- The item button (rows, the detail's head, reagents, crates): Blizzard's item look, drawn by us
--------------------------------------------------------------------------------

-- A size x size button-looking frame of plain textures (no mouse): back, icon inset 1, quality line, upgrade arrow,
-- count. b:Set{ icon, quality, arrow, red, dim, count, countColor }.
function L.ItemButton(parent, size)
	local b = CreateFrame("Frame", nil, parent)
	b:SetSize(size, size)
	b.back = b:CreateTexture(nil, "BACKGROUND")
	b.back:SetAllPoints()
	b.back:SetColorTexture(0, 0, 0, 1)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("TOPLEFT", 1, -1)
	b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	b.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
	b.edges = {}
	for i, spec in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
		local e = b:CreateTexture(nil, "OVERLAY")
		e:SetPoint(spec[1]) e:SetPoint(spec[2])
		if spec[3] == "h" then e:SetHeight(1) else e:SetWidth(1) end
		b.edges[i] = e
	end
	b.arrow = b:CreateTexture(nil, "OVERLAY", nil, 2)
	b.arrow:SetSize(11, 12)
	b.arrow:SetPoint("TOPLEFT", 1, -1)
	SetAtlasOr(b.arrow, "bags-greenarrow", 0.1, 1, 0.1, 1)
	b.arrow:Hide()
	b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	b.count:SetPoint("BOTTOMRIGHT", -1, 1)
	b.count:SetJustifyH("RIGHT")
	b.Set = L.SetItemButton
	return b
end

function L.SetItemButton(b, o)
	o = o or {}
	b.icon:SetTexture(o.icon or 134400)
	if o.red then b.icon:SetVertexColor(1, 0.25, 0.25) elseif o.dim then b.icon:SetVertexColor(0.55, 0.55, 0.55) else b.icon:SetVertexColor(1, 1, 1) end
	if b.icon.SetDesaturated then b.icon:SetDesaturated(o.dim and true or false) end
	local q = o.quality
	local r, g, bl, a = 1, 1, 1, 0.18
	if type(q) == "number" and q >= 2 and ns.Professions then
		local c = ns.Professions.QualityColor(q)
		r, g, bl, a = c[1], c[2], c[3], 0.9
	end
	for _, e in ipairs(b.edges) do e:SetColorTexture(r, g, bl, a) end
	b.arrow:SetShown(o.arrow and true or false)
	b.state = { arrow = o.arrow and true or false, red = o.red and true or false, quality = q }
	if o.count ~= nil then
		b.count:SetText(tostring(o.count))
		local c = o.countColor
		if c then b.count:SetTextColor(c[1], c[2], c[3]) else b.count:SetTextColor(1, 1, 1) end
		b.count:Show()
	else
		b.count:SetText("")
		b.count:Hide()
	end
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function NewRow(list)
	local row = CreateFrame("Button", nil, list.content)
	row:SetSize(list.rowWidth, L.ROW_H)
	row:SetFrameLevel(list.content:GetFrameLevel() + 2) -- above the selection bar (counted from the content: rulebook "Frame levels")
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	-- Header art (headers only): Blizzard's 3-slice, 14 / stretch / 14.
	row.hl, row.hm, row.hr = row:CreateTexture(nil, "BACKGROUND"), row:CreateTexture(nil, "BACKGROUND"), row:CreateTexture(nil, "BACKGROUND")
	SetAtlasOr(row.hl, "professions-recipe-header-left", 0.2, 0.16, 0.08, 0.8)
	SetAtlasOr(row.hm, "professions-recipe-header-middle", 0.2, 0.16, 0.08, 0.8)
	SetAtlasOr(row.hr, "professions-recipe-header-right", 0.2, 0.16, 0.08, 0.8)
	row.hl:SetPoint("TOPLEFT") row.hl:SetPoint("BOTTOMLEFT") row.hl:SetWidth(14)
	row.hr:SetPoint("TOPRIGHT") row.hr:SetPoint("BOTTOMRIGHT") row.hr:SetWidth(14)
	row.hm:SetPoint("TOPLEFT", row.hl, "TOPRIGHT") row.hm:SetPoint("BOTTOMRIGHT", row.hr, "BOTTOMLEFT")
	row.fold = row:CreateTexture(nil, "ARTWORK")
	row.fold:SetSize(22, 16)
	row.fold:SetPoint("TOPLEFT", 6, -5)
	row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.title:SetPoint("LEFT", 30, 0)
	row.title:SetJustifyH("LEFT")
	row.title:SetWordWrap(false)
	row.range = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.range:SetPoint("RIGHT", -10, 0)
	row.range:SetJustifyH("RIGHT")
	-- Item parts
	row.btn = L.ItemButton(row, L.ICON)
	row.btn:SetPoint("TOPLEFT", L.ICON_X, -3)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.name:SetPoint("TOPLEFT", L.TEXT_X, -5)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.name.cutWithTip = true -- "..." with the whole name in the row's tooltip (docs/DESIGN.md "Columns in a list row")
	row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.sub:SetPoint("TOPLEFT", L.TEXT_X, -20)
	row.sub:SetJustifyH("LEFT")
	row.sub:SetWordWrap(false)
	row.sub.cutWithTip = true -- the whole line is in the tooltip
	row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.right:SetPoint("RIGHT", -10, 0)
	row.right:SetJustifyH("RIGHT")
	row.right:SetWordWrap(false)
	-- The status chip (docs/DESIGN.md "Status chips"): a short word on a 0.14 tint, 14 high.
	row.chip = CreateFrame("Frame", nil, row)
	row.chip:SetSize(40, 14)
	row.chip:SetPoint("RIGHT", -10, 0)
	row.chip.tint = row.chip:CreateTexture(nil, "BACKGROUND")
	row.chip.tint:SetAllPoints()
	row.chip.text = row.chip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall2")
	row.chip.text:SetPoint("CENTER")
	row.chip:Hide()
	-- Blizzard's own hover, instant.
	row.hover = row:CreateTexture(nil, "HIGHLIGHT")
	row.hover:SetPoint("TOPLEFT", 2, 0)
	row.hover:SetPoint("BOTTOMRIGHT", -2, 0)
	SetAtlasOr(row.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
	row.hover:SetAlpha(0.55)
	row:SetScript("OnClick", Guard(function(self, button)
		if not self.element then return end
		if self.element.kind == "header" then
			if list.handlers.onHeader then list.handlers.onHeader(self.element) end
		elseif self.element.kind ~= "note" and list.handlers.onClick then
			list.handlers.onClick(self.element, button, self)
		end
	end))
	row:SetScript("OnEnter", Guard(function(self)
		local element = self.element
		if not element then return end
		if element.kind == "note" then
			if element.tip then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(element.text or "", 1, 1, 1)
				GameTooltip:AddLine(element.tip, nil, nil, nil, true)
				GameTooltip:Show()
			end
		elseif list.handlers.onEnter then
			list.handlers.onEnter(self, element)
		end
	end))
	row:SetScript("OnLeave", function(self)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		if list.handlers.onLeave then list.handlers.onLeave(self) end
	end)
	return row
end

-- The name's and the second line's width: clear of the right column (set before this), at most the row less RIGHT_W.
function L.FitName(list, row)
	local right = 0
	if row.chip:IsShown() then right = row.chip:GetWidth()
	elseif row.right:GetText() and row.right:GetText() ~= "" then right = row.right:GetUnboundedStringWidth() end
	if type(right) ~= "number" or (issecretvalue and issecretvalue(right)) then right = 0 end
	local room = list.rowWidth - L.TEXT_X - 10 - (right > 0 and right + 8 or 0)
	local width = math.max(40, math.min(list.rowWidth - L.TEXT_X - L.RIGHT_W + (right > 0 and 0 or 42), room))
	row.name:SetWidth(width)
	row.sub:SetWidth(width)
end

local function Init(list, row, element)
	row.element = element
	row.key = element.key
	local kind = element.kind
	local header, note = kind == "header", kind == "note"
	row:SetSize(list.rowWidth, element.height) -- the width too: a row may come from a pool laid out at another width
	for _, t in ipairs({ row.hl, row.hm, row.hr, row.fold, row.title, row.range }) do t:SetShown(header) end
	for _, t in ipairs({ row.btn, row.name, row.right }) do t:SetShown(not header and not note) end
	row.sub:SetShown(not header)
	row.hover:SetShown(not header and not note)
	row.chip:Hide()
	if header then
		local atlas = element.folded and "professions-recipe-header-expand" or "professions-recipe-header-collapse"
		if not SetAtlasOr(row.fold, atlas, 1, 1, 1, 0) then row.fold:SetTexture(element.folded and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up") end
		local count = element.count and (" |cff808080(" .. element.count .. ")|r") or ""
		row.title:SetText((element.title or "") .. count)
		row.range:SetText(element.range or "")
		row.title:SetWidth(list.rowWidth - 40 - (element.range and 60 or 0))
	elseif note then
		row.sub:ClearAllPoints()
		row.sub:SetPoint("LEFT", 10, 0)
		row.sub:SetWidth(list.rowWidth - 20)
		row.sub:SetText(element.text or "")
	else
		row.sub:ClearAllPoints()
		row.sub:SetPoint("TOPLEFT", L.TEXT_X, -20)
		row.right:SetText("")
		if list.handlers.init then list.handlers.init(row, element) end
		L.FitName(list, row)
	end
end

-- The chip on a row: text, its colour { r, g, b } (the tint is the same colour at 0.14).
function L.Chip(row, text, color)
	row.chip.text:SetText(text)
	row.chip.text:SetTextColor(color[1], color[2], color[3])
	row.chip.tint:SetColorTexture(color[1], color[2], color[3], 0.14)
	local w = row.chip.text:GetUnboundedStringWidth()
	row.chip:SetWidth(math.max(40, (type(w) == "number" and w or 30) + 8))
	row.chip:Show()
	row.right:SetText("")
end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local function SetY(row, y)
	row.drawY = y
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", row:GetParent(), "TOPLEFT", 0, -y)
end

local function Acquire(list)
	local row = table.remove(list.free)
	if not row then
		row = NewRow(list)
		list.made = list.made + 1
	end
	row:Show()
	row:SetAlpha(1)
	row.leaving = nil
	return row
end

local function Release(list, row)
	Motion.Stop(row, "y")
	Motion.Stop(row, "alpha")
	if list.rows[row.key] == row then list.rows[row.key] = nil end
	row.element, row.key, row.leaving = nil, nil, nil
	row:Hide()
	list.free[#list.free + 1] = row
end

local function Offset(list)
	local v = list.scroll:GetVerticalScroll()
	return type(v) == "number" and v or 0
end

local function Visible(list, y, h)
	local top = Offset(list)
	return y + h > top - 2 and y < top + list.height + 2
end

local function Selectable(element) return element and element.kind ~= "header" and element.kind ~= "note" end

-- The bar on a key (nil: hidden). animate: it fades out where it is and in at the key (Motion.Hop).
local function PlaceBar(list, animate, duration)
	local bar = list.bar
	local key = list.selected
	local y = key and list.y[key]
	local element = key and list.byKey[key]
	if not (y and Selectable(element)) then
		if bar:IsShown() and animate and not Calm() then
			Motion.Run(bar, "alpha", OUT, 0, function(p) bar:SetAlpha(1 - p) end, function() bar:Hide() bar:SetAlpha(1) end, EaseIn)
		else
			Motion.Stop(bar, "alpha")
			bar:Hide()
		end
		return
	end
	Motion.Stop(bar, "alpha")
	bar:SetAlpha(1)
	bar:SetHeight(element.height)
	local from = bar.drawY
	if animate and bar:IsShown() and from and from ~= y and not Calm() then
		Motion.Stop(bar, "y")
		Motion.Hop(bar, "alpha", bar, function() SetY(bar, y) end) -- never slides across rows (Motion.Hop)
	else
		Motion.Stop(bar, "y")
		SetY(bar, y)
	end
	bar:Show()
end

function L.New(parent, width, height, handlers)
	local list = { width = width, rowWidth = width - L.SCROLL_ROOM, height = height, handlers = handlers or {}, elements = {},
		y = {}, byKey = {}, rows = {}, free = {}, made = 0 }
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	scroll:SetSize(width, height)
	scroll:SetClipsChildren(true)
	local bar = scroll.ScrollBar
	if type(bar) == "table" and bar.ClearAllPoints then
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", -9, -2)
		bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", -9, 2)
		if bar.SetHideIfUnscrollable then bar:SetHideIfUnscrollable(true) end
	end
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(width, 1)
	scroll:SetScrollChild(content)
	list.scroll, list.content = scroll, content
	-- The selection bar: under the rows (its own frame at the content's level), Blizzard's active recipe atlas.
	local selection = CreateFrame("Frame", nil, content)
	selection:SetSize(list.rowWidth, L.ROW_H)
	selection:SetFrameLevel(content:GetFrameLevel() + 1)
	selection.tex = selection:CreateTexture(nil, "BACKGROUND")
	selection.tex:SetPoint("TOPLEFT", 2, 0)
	selection.tex:SetPoint("BOTTOMRIGHT", -2, 0)
	SetAtlasOr(selection.tex, "professions_recipe_active", 1, 0.82, 0, 0.18)
	selection:Hide()
	list.bar = selection
	scroll:HookScript("OnVerticalScroll", Guard(function() L.Bind(list) end))
	scroll:HookScript("OnSizeChanged", Guard(function() L.Bind(list) end))
	return list
end

-- Binds rows to the elements in view (and frees the rest), with no motion.
function L.Bind(list)
	for key, row in pairs(list.rows) do
		local y, element = list.y[key], list.byKey[key]
		if not (y and element and Visible(list, y, element.height)) then Release(list, row) end
	end
	for _, element in ipairs(list.elements) do
		local y = list.y[element.key]
		if Visible(list, y, element.height) and not list.rows[element.key] then
			local row = Acquire(list)
			list.rows[element.key] = row
			Init(list, row, element)
			SetY(row, y)
		end
	end
end

local HEIGHT = { header = L.HEADER_H, note = L.NOTE_H }

-- The list's elements, in order: { key, kind = "header" | "note" | "item", ... }.
-- how: nil (at once), "search", "fold" (in place, with motion), "replace" (a new list: at once, the bar placed at once).
function L.SetElements(list, elements, how)
	local oldY = list.y
	local newY, byKey, y = {}, {}, 0
	for i, element in ipairs(elements) do
		element.height = HEIGHT[element.kind] or L.ROW_H
		if element.kind == "header" and i > 1 then y = y + L.HEADER_GAP end
		newY[element.key] = y
		byKey[element.key] = element
		y = y + element.height
	end
	list.elements, list.y, list.byKey = elements, newY, byKey
	local bottom = y + 6
	list.content:SetHeight(math.max(1, bottom))
	list.total = y
	-- Keep the scroll in range.
	local maxScroll = math.max(0, bottom - list.height)
	if Offset(list) > maxScroll then list.scroll:SetVerticalScroll(maxScroll) end
	local animate = (how == "search" or how == "fold") and not Calm()
	-- Rows on screen: stay (move), or go (fade).
	for key, row in pairs(list.rows) do
		local to = newY[key]
		if to and Visible(list, to, byKey[key].height) or (to and animate and Visible(list, row.drawY or to, byKey[key].height)) then
			Init(list, row, byKey[key])
			local from = row.drawY or to
			if animate and from ~= to then
				Motion.Run(row, "y", MOVE, 0, function(p) SetY(row, from + (to - from) * p) end, function() L.Bind(list) end)
			else
				Motion.Stop(row, "y")
				SetY(row, to)
			end
		else
			list.rows[key] = nil
			if animate and row:IsShown() then
				row.leaving = true
				Motion.Stop(row, "y")
				Motion.Run(row, "alpha", OUT, 0, function(p) row:SetAlpha(1 - p) end,
					function() if row.leaving then row.key = nil Release(list, row) end end, EaseIn)
			else
				row.key = key
				Release(list, row)
			end
		end
	end
	-- New rows in view: fade in with a 6-unit rise, 40 ms apart (at most 8 staggered).
	local fresh = 0
	for _, element in ipairs(elements) do
		local at = newY[element.key]
		if Visible(list, at, element.height) and not list.rows[element.key] then
			local row = Acquire(list)
			list.rows[element.key] = row
			Init(list, row, element)
			SetY(row, at)
			if animate and oldY[element.key] == nil then
				row:SetAlpha(0)
				SetY(row, at + RISE)
				local delay = IN_DELAY + math.min(fresh, STAGGER_MAX - 1) * STAGGER
				fresh = fresh + 1
				Motion.Run(row, "alpha", IN, delay, function(p) row:SetAlpha(p) SetY(row, at + RISE * (1 - p)) end)
			end
		end
	end
	if list.selected and not byKey[list.selected] and how ~= "search" and how ~= "fold" then list.selected = nil end
	PlaceBar(list, animate, MOVE)
end

-- Selects an element (never a header or a note). animate: the bar slides from the last row.
function L.Select(list, key, animate)
	local element = key and list.byKey[key]
	if element and not Selectable(element) then return false end
	list.selected = element and key or nil
	PlaceBar(list, animate and not Calm(), SELECT_SLIDE)
	return element ~= nil
end

-- Scrolls so that a key is in view (at once): a third from the top when it was out of view.
function L.ScrollTo(list, key)
	local y = list.y[key]
	local element = list.byKey[key]
	if not (y and element) then return end
	local top = Offset(list)
	if y < top or y + element.height > top + list.height then
		local maxScroll = math.max(0, (list.total or 0) + 6 - list.height)
		list.scroll:SetVerticalScroll(math.max(0, math.min(maxScroll, y - math.floor(list.height / 3))))
	end
	L.Bind(list)
end

-- The scroll as it stood before, as far as the list goes now.
function L.SetScroll(list, y)
	list.scroll:SetVerticalScroll(math.max(0, math.min(math.max(0, (list.total or 0) + 6 - list.height), y or 0)))
	L.Bind(list)
end

function L.Row(list, key) return list.rows[key] end
function L.Rows(list)
	local out = {}
	for _, row in pairs(list.rows) do out[#out + 1] = row end
	table.sort(out, function(a, b) return (a.drawY or 0) < (b.drawY or 0) end)
	return out
end
function L.FirstItem(list)
	for _, element in ipairs(list.elements) do
		if Selectable(element) then return element end
	end
	return nil
end
