-- Guide > Dungeon loot: the open instance's bosses, folded out under its row in the window's left list
-- (docs/mockups/dungeon-loot-v4, design A). DungeonsFinder.lua's LayoutList asks Tree.Open for the row that is open and
-- how high its block is, and places the block under it; everything inside the block is this file's:
--   * a boss: its portrait (22), its name, and at the right a tick once killed this run, else a star when something you
--     wish for drops there; the chosen one on Blizzard's selected art, which slides from the last one (140 ms);
--   * "Rares" before the rares; a head per wing with its levels, only the chosen boss's wing open; Trash, Shared loot
--     and Recipes last.
-- The list scrolls by whole rows, and the open instance's own row stays at the top while its bosses scroll under it.
local _, ns = ...

local Loot = ns.DungeonLoot
local K = ns.DungeonFinderKit
local A, L = K.A, K.L
local Font = A.Font

local Tree = {}
ns.DungeonLootTree = Tree

local T = { W = 244, BOSS_H = 26, WING_H = 24, SUB_H = 20, GAP = 5, PAD = 3, FOOT = 5, FACE = 22, FACE_X = 8, NAME_X = 36, NAME_W = 180,
	MARK_W = 16, MARK_H = 14 }
Tree.T = T
local RECIPE_ICON = "Interface\\Icons\\INV_Scroll_03"

--------------------------------------------------------------------------------
-- What the block holds
--------------------------------------------------------------------------------

-- The lines of an instance: { entry }, { wing, open, entries }, { sub = "Rares" }, { gap = true }, each with its y and h;
-- then the block's height.
function Tree.Lines(instance)
	local list = Loot.Entries(instance)
	if not list then return nil end
	local wings = Loot.Wings(list)
	local chosen, wing = Loot.Chosen(instance, list, wings)
	local lines, y = {}, T.PAD
	local function Add(line, h)
		line.y, line.h = y, h
		lines[#lines + 1] = line
		y = y + h
	end
	local function Part(want)
		for _, entry in ipairs(list) do
			if entry.kind == "boss" and (want == nil or entry.wing == want) then Add({ entry = entry }, T.BOSS_H) end
		end
		local first = true
		for _, entry in ipairs(list) do
			if entry.kind == "rare" and (want == nil or entry.wing == want) then
				if first then Add({ sub = "Rares" }, T.SUB_H) first = false end
				Add({ entry = entry }, T.BOSS_H)
			end
		end
	end
	if #wings > 0 then
		for _, name in ipairs(wings) do
			Add({ wing = name, open = name == wing }, T.WING_H)
			if name == wing then Part(name) end
		end
		-- (a rare the data places in no wing)
		for _, entry in ipairs(list) do if entry.kind == "rare" and not entry.wing then Add({ entry = entry }, T.BOSS_H) end end
	else
		Part(nil)
	end
	local last = false
	for _, entry in ipairs(list) do
		if entry.kind == "drops" or entry.kind == "recipes" then
			if not last then Add({ gap = true }, T.GAP) last = true end
			Add({ entry = entry }, T.BOSS_H)
		end
	end
	return lines, y + T.FOOT, chosen, list
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function SetFace(row, entry)
	local rec = entry.rec
	-- (a boss the data has no model for: the client's own answer, Art.CreatureDisplay)
	local display = (entry.kind == "boss" or entry.kind == "rare") and (rec.display or A.CreatureDisplay(rec.id)) or nil
	local key = entry.kind == "recipes" and "recipes" or entry.kind == "drops" and "drops" or ("npc:" .. tostring(display or "none"))
	if row.faceKey == key then return end
	row.faceKey = key
	local face = row.face
	row.mask:SetShown(entry.kind == "boss" or entry.kind == "rare")
	if entry.kind == "recipes" then
		if face:SetTexture(RECIPE_ICON) == false then face:SetTexture(A.UNKNOWN_ICON) end
		face:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	elseif entry.kind == "drops" then
		A.SetDice(face)
		face:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	else
		face:SetTexCoord(0, 1, 0, 1)
		face:SetTexture(nil)
		if not (display and SetPortraitTextureFromCreatureDisplayID and pcall(SetPortraitTextureFromCreatureDisplayID, face, display)) then
			-- (no model known: Blizzard's elite mark, never a question mark)
			A.Set(face, "bossMark")
		end
	end
end
A.ART.bossMark = { { atlas = "nameplates-icon-elite-gold" }, { file = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull" } }

local function RowTip(row)
	local entry = row.entry
	local rec = entry.rec
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(rec.name or "?", 1, 0.82, 0)
	if entry.kind == "recipes" then
		GameTooltip:AddLine("Profession recipes that drop in this dungeon", 1, 1, 1, true)
	elseif entry.shared then
		GameTooltip:AddLine("What several of its bosses can drop", 1, 1, 1, true)
	elseif entry.kind == "drops" then
		GameTooltip:AddLine("Drops that are not a boss's: from its mobs and its chests", 1, 1, 1, true)
	else
		local level = Loot.LevelText(rec)
		local kind = entry.kind == "rare" and "Rare Elite" or (rec.elite and "Elite" or "")
		if level == "??" then GameTooltip:AddLine("Boss", 1, 1, 1)
		elseif level then
			local r, g, b = Loot.LevelColor(rec)
			GameTooltip:AddLine(("Level %s %s"):format(level, kind), r, g, b)
		end
	end
	if entry.wing then GameTooltip:AddLine(entry.wing, 0.8, 0.8, 0.8) end
	local wished = Loot.WishedIn(entry.items)
	GameTooltip:AddLine(#entry.items == 0 and "No loot known yet"
		or A.Plural(#entry.items, entry.kind == "recipes" and "recipe" or "item", entry.kind == "recipes" and "recipes" or "items")
		.. (wished > 0 and (", %d on your wishlist"):format(wished) or ""), 0.8, 0.8, 0.8)
	if row.killed then GameTooltip:AddLine("Killed this run", A.GREEN[1], A.GREEN[2], A.GREEN[3]) end
	GameTooltip:Show()
end

local function NewBossRow(panel, block)
	local row = CreateFrame("Button", nil, block.body)
	row:SetSize(T.W, T.BOSS_H)
	row:RegisterForClicks("LeftButtonUp")
	row.hover = A.Texture(row, "BACKGROUND", "treeSel", 1)
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.back = A.Solid(row, "BORDER", 0.05, 0.04, 0.03, 1)
	row.back:SetSize(T.FACE, T.FACE)
	row.back:SetPoint("TOPLEFT", T.FACE_X, -(T.BOSS_H - T.FACE) / 2)
	row.face = row:CreateTexture(nil, "ARTWORK")
	row.face:SetAllPoints(row.back)
	row.mask = row:CreateMaskTexture()
	row.mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	row.mask:SetAllPoints(row.back)
	row.face:AddMaskTexture(row.mask)
	row.back:AddMaskTexture(row.mask)
	row.name = Font(row, "ARTWORK", "GameFontHighlight", 12)
	row.name:SetPoint("LEFT", T.NAME_X, 0)
	row.mark = row:CreateTexture(nil, "OVERLAY")
	row.mark:SetSize(T.MARK_W, T.MARK_H)
	row.mark:SetPoint("RIGHT", -10, 0)
	row:SetScript("OnEnter", K.Guard(function(self)
		if not self.chosen then A.HoverFade(self, self.hover, true, 0.4) end
		RowTip(self)
	end))
	row:SetScript("OnLeave", K.Guard(function(self)
		A.HoverFade(self, self.hover, false)
		A.HideTip(self)
	end))
	row:SetScript("OnClick", K.Guard(function(self) Loot.Choose(panel, self.entry.index) end))
	return row
end

-- A boss's row; it greys as the kill happens (Loot.OnRunsChange sets block.animateKills).
local function FillBoss(row, entry, chosen, animate)
	local rec = entry.rec
	row.entry, row.chosen = entry, chosen
	SetFace(row, entry)
	if chosen then A.HoverFade(row, row.hover, false) end
	local killed = entry.kind == "boss" and rec.id ~= nil and Loot.Opt("thisRun") and ns.DungeonRuns.KilledThisRun(rec.id) and true or false
	local fresh = killed and not row.killed and row.killedFor == rec and animate and not A.Quiet()
	row.killed, row.killedFor = killed, rec
	row.name:SetWidth(0)
	row.name:SetText(rec.name or "?")
	row.nameFits = ns.DungeonLootCells.StepFont(row.name, T.NAME_W, { 12, 11, 10 })
	row.name:SetWidth(T.NAME_W)
	A.Color(row.name, chosen and A.GOLD or killed and A.GREY or A.WHITE_INK)
	row.face:SetDesaturated(killed)
	local shade = killed and 0.7 or 1
	row.face:SetVertexColor(shade, shade, shade, 1)
	local star = not killed and Loot.WishedIn(entry.items) > 0
	row.mark:SetShown(killed or star)
	if killed then A.Set(row.mark, "check") elseif star then A.Set(row.mark, "favorite") end
	row.mark:SetAlpha(1)
	if fresh then A.Animate(row, "kill", 0.2, 0, function(p) row.mark:SetAlpha(p) end) end
end

local function NewWingRow(panel, block)
	local row = CreateFrame("Button", nil, block.body)
	row:SetSize(T.W, T.WING_H)
	row.hover = A.Texture(row, "BACKGROUND", "treeSel", 1)
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.name = Font(row, "ARTWORK", "GameFontNormal", 12)
	row.name:SetPoint("LEFT", 10, 0)
	row.range = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.range:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
	row.rule = row:CreateTexture(nil, "ARTWORK")
	row.rule:SetColorTexture(1, 0.82, 0, 0.2)
	row.rule:SetPoint("BOTTOMLEFT", 8, 1)
	row.rule:SetSize(T.W - 16, 1)
	row.plus = A.Texture(row, "ARTWORK", "plus")
	row.plus:SetSize(11, 11)
	row.plus:SetPoint("CENTER", row, "RIGHT", -16, 0)
	row.minus = A.Texture(row, "ARTWORK", "minus")
	row.minus:SetSize(11, 3)
	row.minus:SetPoint("CENTER", row, "RIGHT", -16, 0)
	row:SetScript("OnEnter", K.Guard(function(self)
		A.HoverFade(self, self.hover, true, 0.4)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.wing, 1, 0.82, 0)
		local range = Loot.WingRange[self.wing]
		if range then GameTooltip:AddLine(("Level %d-%d (approximate)"):format(range[1], range[2]), 1, 1, 1) end
		GameTooltip:Show()
	end))
	row:SetScript("OnLeave", K.Guard(function(self)
		A.HoverFade(self, self.hover, false)
		A.HideTip(self)
	end))
	row:SetScript("OnClick", K.Guard(function(self) Loot.ChooseWing(panel, self.wing) end))
	return row
end

--------------------------------------------------------------------------------
-- The block (two of them: the old one fades where it was as the new one opens)
--------------------------------------------------------------------------------

local function NewBlock(panel)
	local block = CreateFrame("Frame", nil, panel.listChild)
	block:SetWidth(T.W)
	block:SetFrameLevel(panel.treeBase)
	block:SetClipsChildren(true)
	A.Solid(block, "BACKGROUND", 0, 0, 0, 0.42):SetAllPoints()
	for _, side in ipairs({ "LEFT", "RIGHT", "BOTTOM" }) do
		local line = A.Solid(block, "BORDER", 0.47, 0.35, 0.16, 0.28)
		if side == "BOTTOM" then
			line:SetPoint("BOTTOMLEFT")
			line:SetPoint("BOTTOMRIGHT")
			line:SetHeight(1)
		else
			line:SetPoint("TOP" .. side)
			line:SetPoint("BOTTOM" .. side)
			line:SetWidth(1)
		end
	end
	block.body = CreateFrame("Frame", nil, block)
	block.body:SetPoint("TOPLEFT")
	block.body:SetSize(T.W, 10)
	block.sel = block.body:CreateTexture(nil, "BACKGROUND", nil, 0)
	A.Set(block.sel, "treeSel")
	block.sel:SetSize(T.W, T.BOSS_H)
	block.sel:Hide()
	block.bosses, block.wings, block.subs = {}, {}, {}
	block:Hide()
	return block
end

local function PlaceSel(block, y, slide)
	local sel = block.sel
	local function At(v)
		sel.y = v
		sel:ClearAllPoints()
		sel:SetPoint("TOPLEFT", 0, -v)
	end
	if not y then
		A.Stop(sel, "slide")
		sel:Hide()
		sel.y = nil
		return
	end
	local from = sel:IsShown() and sel.y or nil
	sel.toY = y
	sel:Show()
	if slide and from and from ~= y and not A.Quiet() then
		A.Animate(sel, "slide", 0.14, 0, function(p) At(A.Lerp(from, y, p)) end)
	else
		A.Stop(sel, "slide")
		At(y)
	end
end

local function Fill(panel, block, instance, lines, height, chosen)
	local bosses, wings, subs = 0, 0, 0
	local same = block.instance == instance
	local selY
	block.byIndex = {}
	for _, line in ipairs(lines) do
		local row
		if line.entry then
			bosses = bosses + 1
			row = block.bosses[bosses] or NewBossRow(panel, block)
			block.bosses[bosses] = row
			FillBoss(row, line.entry, line.entry == chosen, same and Tree.animateKills)
			block.byIndex[line.entry.index] = row
			if line.entry == chosen then selY = line.y end
		elseif line.wing then
			wings = wings + 1
			row = block.wings[wings] or NewWingRow(panel, block)
			block.wings[wings] = row
			row.wing = line.wing
			row.name:SetText(line.wing)
			local range = Loot.WingRange[line.wing]
			row.range:SetText(range and ("%d-%d"):format(range[1], range[2]) or "")
			if range then row.range:SetTextColor(A.Difficulty(range[1])) end
			row.plus:SetShown(not line.open)
			row.minus:SetShown(line.open)
		elseif line.sub then
			subs = subs + 1
			row = block.subs[subs] or CreateFrame("Frame", nil, block.body)
			block.subs[subs] = row
			if not row.text then
				row:SetSize(T.W, T.SUB_H)
				row.text = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
				row.text:SetPoint("TOPLEFT", 10, -6)
				row.text:SetTextColor(0.84, 0.78, 0.67)
			end
			row.text:SetText(line.sub)
		end
		if row then
			row.y = line.y
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -line.y)
			row:Show()
		end
	end
	for i = bosses + 1, #block.bosses do block.bosses[i]:Hide() end
	for i = wings + 1, #block.wings do block.wings[i]:Hide() end
	for i = subs + 1, #block.subs do block.subs[i]:Hide() end
	block.body:SetHeight(height)
	block.instance, block.lines, block.height = instance, lines, height
	PlaceSel(block, selY, same)
end

-- What LayoutList needs: the row that is open, its block and the room the block takes; nil when nothing is open (not
-- Dungeon loot, a search, Recent runs, an instance with no bosses known). Drawn anew each time: killed, wished, chosen.
function Tree.Open(panel)
	if K.S.mode ~= "loot" or #Loot.State().query >= 2 then return nil end
	local instance = Loot.Current()
	if not instance or Loot.State().folded == instance.key then return nil end
	local row
	if instance.raid then row = panel.raidRowsByKey and panel.raidRowsByKey[instance.key]
	else row = panel.dungeonRows[K.S.selected] end
	if not row then return nil end
	return row, instance
end

function Tree.Draw(panel)
	local row, instance = Tree.Open(panel)
	local lines, height, chosen, list
	if row then lines, height, chosen, list = Tree.Lines(instance) end
	-- One entry (Onyxia's Lair: its one boss, nothing else): the instance's own row is the boss's, no row under it
	-- (report 20261223-170913: "...").
	if list and #list == 1 then lines = nil end
	panel.blocks = panel.blocks or { NewBlock(panel), NewBlock(panel) }
	if not lines then
		for _, block in ipairs(panel.blocks) do A.Stop(block, "leave") block.leaving = nil block:Hide() end
		panel.openRow, panel.openBlock = nil, nil
		return nil
	end
	local block = panel.openBlock
	if not block or block.instance ~= instance then
		local old = block
		block = old == panel.blocks[1] and panel.blocks[2] or panel.blocks[1]
		panel.openBlock = block
		if old and old:IsShown() and old.atY and not A.Quiet() then
			old.leaving = true
			A.Animate(old, "leave", 0.1, 0, function(p) old:SetAlpha(1 - p) end, function()
				old.leaving = nil
				if panel.openBlock ~= old then old:Hide() end
			end)
		elseif old then
			old:Hide()
		end
		A.Stop(block, "leave")
		block.leaving = nil
	end
	Fill(panel, block, instance, lines, height, chosen)
	panel.openRow = row
	return row, block, height
end

-- The open instance's own row clicked: its bosses fold away, a second click has them back (0.99.518, report
-- 20261214-040422: "can't close this"). The page at the right stays. False when the row is not the open instance's.
function Tree.Toggle(panel, row)
	if K.S.mode ~= "loot" or #Loot.State().query >= 2 or K.S.special == "recent" then return false end
	local instance = Loot.Current()
	if not instance then return false end
	local own
	if instance.raid then own = panel.raidRowsByKey and panel.raidRowsByKey[instance.key] else own = panel.dungeonRows[K.S.selected] end
	if row ~= own then return false end
	local V = Loot.State()
	V.folded = V.folded ~= instance.key and instance.key or nil
	K.GlideList(panel, function()
		K.DrawList(panel)
		if not V.folded then Tree.Reveal(panel)
		elseif row.listY and (panel.listScroll:GetVerticalScroll() or 0) > row.listY then Tree.ScrollTo(panel, row.listY) end
	end)
	return true
end

-- LayoutList's placing: the block's top at y, open (0..1) of its height, alpha.
function Tree.Place(block, y, open, alpha)
	block.atY = y
	block:ClearAllPoints()
	block:SetPoint("TOPLEFT", L.ROW_X, -y)
	block:SetHeight(math.max(1, (block.height - 3) * open))
	block:SetAlpha(alpha)
	block:Show()
end

--------------------------------------------------------------------------------
-- Scrolling by whole rows; the open instance's row pinned
--------------------------------------------------------------------------------

local FULL = L.TREE_H - 2 * L.LIST_Y
local function Most(panel) return math.max(0, (panel.listHeight or 0) - FULL) end

-- How high the list is, for LayoutList: its rows, and as much under them as lets its last stop stand at the top of a row
-- (report 20261214-040214: a list opened at its end cut the first row through its name).
function Tree.EndHeight(places, openRow, block, height)
	local want = height - FULL
	if want <= 0.5 then return height end
	local best
	local function At(y) if y >= want - 0.5 and (not best or y < best) then best = y end end
	for _, y in pairs(places) do At(y) end
	if openRow and places[openRow] then
		for _, line in ipairs(block.lines) do if not line.gap then At(places[openRow] + line.y) end end
	end
	return best and best + FULL or height
end

-- The tops a scroll may stop at, from the list's own places (LayoutList) and the block's lines.
local function Edges(panel)
	local edges = { 0 }
	for frame, y in pairs(panel.listPlaces or {}) do
		if frame ~= panel.openBlock then edges[#edges + 1] = y end
	end
	local block = panel.openRow and panel.openBlock
	if block and block:IsShown() and block.atY then
		-- (under the pinned row: a boss's row stands right below it)
		for _, line in ipairs(block.lines) do if not line.gap then edges[#edges + 1] = block.atY + line.y - L.ROW_STEP end end
	end
	table.sort(edges)
	return edges
end

local function ScrollTo(panel, want)
	local most = Most(panel)
	local to = most
	for _, y in ipairs(Edges(panel)) do if y >= want - 0.5 then to = math.min(most, y) break end end
	panel.listScroll:SetVerticalScroll(to)
	panel.listScroll:UpdateFades()
end
Tree.ScrollTo = ScrollTo

-- A list that changed under its scroll (a section folded): back to the top of a row.
function Tree.Settle(panel)
	local at = panel.listScroll:GetVerticalScroll() or 0
	if at <= 0.5 then return end
	for _, y in ipairs(Edges(panel)) do if math.abs(y - at) <= 0.5 then return end end
	ScrollTo(panel, at)
end

-- The list ends on a whole row: its view is as high as the rows that fit from where it is scrolled to.
function Tree.Snap(panel)
	local scroll = panel.listScroll
	local full = FULL
	local at, height = scroll:GetVerticalScroll() or 0, panel.listHeight or 0
	local view = full
	-- (at its end the whole view: the last row ends a little before the list does, and a shorter view would move that end)
	local atEnd = at >= Most(panel) - 0.5
	if height > full + 0.5 and not atEnd then
		local best = 0
		local function End(y) if y <= at + full + 0.5 and y > best then best = y end end
		for frame, y in pairs(panel.listPlaces or {}) do End(y + (frame.rows and L.HEAD_H or L.ROW_H)) end
		local block = panel.openRow and panel.openBlock
		if block and block:IsShown() and block.atY then
			for _, line in ipairs(block.lines) do if not line.sub and not line.gap then End(block.atY + line.y + line.h) end end
		end
		if best > at + full / 2 then view = best - at end
	end
	if math.abs((scroll.viewH or 0) - view) >= 0.5 then
		scroll.viewH = view
		scroll:SetHeight(view)
		scroll:UpdateFades()
	end
	if atEnd then scroll.fadeBottom:Hide() end
end

-- The wheel: two rows a notch.
function Tree.Wheel(panel, delta)
	local edges, at, most = Edges(panel), panel.listScroll:GetVerticalScroll() or 0, Most(panel)
	local index = 1
	for i, y in ipairs(edges) do if y <= at + 0.5 then index = i end end
	index = math.max(1, math.min(#edges, index + (delta > 0 and -2 or 2)))
	panel.listScroll:SetVerticalScroll(math.max(0, math.min(most, edges[index])))
	panel.listScroll:UpdateFades()
end

-- The chosen boss in sight, with its instance's row above it.
function Tree.Reveal(panel)
	local row, block = panel.openRow, panel.openBlock
	if not (row and row.listY and block and block:IsShown()) then return end
	local at, view = panel.listScroll:GetVerticalScroll() or 0, FULL
	local top = row.listY
	local selY = block.sel.y and (row.listY + L.ROW_STEP + (block.sel.toY or block.sel.y)) or top
	if row.listY + L.ROW_STEP + block.height <= at + view and top >= at then return end -- all of it shows
	if selY + T.BOSS_H <= top + view then ScrollTo(panel, top) else ScrollTo(panel, selY + T.BOSS_H - view) end
end

function Tree.Pin(panel)
	local pin = panel.treePin
	local row, block = panel.openRow, panel.openBlock
	local at = panel.listScroll:GetVerticalScroll() or 0
	local on = row and row.listY and block and block:IsShown() and at > row.listY + 0.5 and at < row.listY + block.height
	if not on then
		if pin then pin:Hide() end
		return
	end
	if not pin then
		pin = CreateFrame("Frame", nil, panel.treeInset)
		pin:SetFrameStrata("HIGH")
		pin:SetFrameLevel(panel.listScroll:GetFrameLevel() + 12)
		pin:SetPoint("TOPLEFT", panel.listScroll, "TOPLEFT", 0, 0)
		pin:SetSize(L.HEAD_W, L.ROW_STEP)
		pin:EnableMouse(true)
		pin:SetScript("OnMouseUp", K.Guard(function(_, button) if button == "LeftButton" then Tree.Toggle(panel, panel.openRow) end end))
		A.Solid(pin, "BACKGROUND", 0.063, 0.043, 0.031, 1):SetAllPoints()
		pin.art = A.Texture(pin, "BORDER", "treeRow")
		pin.art:SetPoint("TOPLEFT", L.ROW_X, 0)
		pin.art:SetSize(L.ROW_W, L.ROW_H)
		pin.name = Font(pin, "ARTWORK", "GameFontNormal", 13)
		pin.name:SetPoint("TOPLEFT", L.ROW_X + L.NAME_X, -8)
		pin.right = Font(pin, "ARTWORK", "GameFontHighlightSmall", 11)
		pin.right:SetPoint("TOPRIGHT", -10, -9)
		pin.right:SetJustifyH("RIGHT")
		panel.treePin = pin
	end
	pin.name:SetText(row.name:GetText() or "")
	local right = row.progress:GetText() or ""
	local from = right ~= "" and row.progress or row.range
	pin.right:SetText(from:GetText() or "")
	pin.right:SetTextColor(from:GetTextColor())
	pin:Show()
end
