-- Guide > Dungeon loot: an item's cell (docs/mockups/dungeon-loot-v4, section 2). Two columns of them are the page: 24
-- items in sight (38 high), 30 when there are more (30 high). Read left to right: the icon on its quality colour (a
-- pink dot: a look you lack; a tick: you have it), the name, and under it the slot and type - or the mob, the boss or
-- the skill - with the chance (the loot bag), what it gains you (the green arrow) and the wish star at fixed places.
-- A name that does not fit is drawn at 12, then 11 - never cut. What the small marks mean stands in the tooltip.
local _, ns = ...

local Loot = ns.DungeonLoot
local K = ns.DungeonFinderKit
local A = K.A
local Font = A.Font

local Cells = {}
ns.DungeonLootCells = Cells

-- The cell in its two sizes, and the columns both share (units).
local ROOMY = { step = 40, h = 38, icon = 34, name = 4, line = 21, text = 46 }
local TIGHT = { step = 32, h = 30, icon = 26, name = 2, line = 16, text = 38 }
local C = { W = 352, X = { 6, 362 }, ICON_X = 2, ICON_Y = 2, NAME_W = 304, LINE_W = 186, FROM_W = 283,
	CHANCE = 234, CHANCE_TEXT = 248, CHANCE_W = 34, GAIN = 284, GAIN_TEXT = 295, GAIN_W = 36, STAR = 333, STAR_W = 15, STAR_H = 14,
	HEAD_H = 22, CROP = 0.07, NAME_SIZES = { 13, 12, 11 }, LINE_SIZES = { 11, 10 } }
C.ROOMY, C.TIGHT = ROOMY, TIGHT
Cells.C = C

-- The only pink (TRANSMOGRIFY_FONT_COLOR, DESIGN.md wave 5).
local LOOK_PINK = { 1, 0.5, 1 }
local SEP = "  \194\183  "

-- Blizzard's own art for the two values, each with a fallback.
A.ART.lootBag = { { atlas = "crosshair_lootall_48" }, { file = "Interface\\Cursor\\LootAll" } }
A.ART.gainArrow = { { atlas = "bags-greenarrow" }, { file = "Interface\\Buttons\\JumpUpArrow", color = { 0.12, 1, 0, 1 } } }
A.PROBE_ATLASES[#A.PROBE_ATLASES + 1] = "crosshair_lootall_48"

-- The text at the first of the sizes whose width fits the room; true when one does.
local function StepFont(fs, room, sizes)
	local file, _, flags = fs:GetFont()
	for i, size in ipairs(sizes) do
		if type(file) == "string" then fs:SetFont(file, size, flags or "") end
		if A.TextWidth(fs) <= room then return true end
		if i == #sizes then return false end
	end
end
Cells.StepFont = StepFont

--------------------------------------------------------------------------------
-- The tooltip
--------------------------------------------------------------------------------

local function ItemTip(cell)
	local item = cell.item
	GameTooltip:SetItemByID(item.id)
	if cell.itemLevel or cell.gain then
		GameTooltip:AddLine(" ")
		if cell.itemLevel then GameTooltip:AddLine("Item level " .. cell.itemLevel, 1, 0.82, 0) end
		local gain = cell.gain
		if gain and gain.pct then
			local ink = ns.ForMe and ns.ForMe.GainInk and ns.ForMe.GainInk(gain.pct) or { 0.12, 1, 0 }
			GameTooltip:AddLine(("Gain: %s for you%s"):format(Loot.GainText(gain.pct), gain.later and " (at a higher level)" or ""), ink[1], ink[2], ink[3], true)
		elseif gain and not gain.loading then
			GameTooltip:AddLine("Gain: none for you", 0.62, 0.62, 0.62, true)
		end
	end
	if item.change or item.tag == "new" or cell.look or cell.owned or cell.chance then
		GameTooltip:AddLine(" ")
		if item.tag == "new" then GameTooltip:AddLine("New in Forever", 0.35, 0.9, 0.35)
		elseif item.change then GameTooltip:AddLine("Changed in Forever: " .. item.change, 1, 0.82, 0, true) end
		if cell.look then GameTooltip:AddLine("New look: an appearance you don't have", LOOK_PINK[1], LOOK_PINK[2], LOOK_PINK[3], true) end
		if cell.owned == "Worn" then GameTooltip:AddLine("You wear it", 1, 1, 1)
		elseif cell.owned == "In bags" then GameTooltip:AddLine("In your bags", 1, 1, 1)
		elseif cell.owned == "In bank" then GameTooltip:AddLine("In your bank", 1, 1, 1) end
		if cell.chance then
			GameTooltip:AddLine(("Chance: drops in %s of kills on Forever"):format(Loot.ChanceText(cell.chance)), 0.8, 0.8, 0.8, true)
		end
	end
	if cell.from then GameTooltip:AddLine(cell.from, 0.62, 0.62, 0.62, true) end
	for i, mob in ipairs(item.mobs or {}) do
		local from = (i == 1 and "Drops from " or "  also ") .. (mob.name or "?")
		-- (a mob with no counted rate is named without one)
		GameTooltip:AddLine(mob.chance and ("%s: %s%% a kill"):format(from, tostring(mob.chance)) or from, 0.8, 0.8, 0.8)
	end
	if item.bosses then GameTooltip:AddLine("Drops from " .. table.concat(item.bosses, ", "), 0.8, 0.8, 0.8, true) end
	if item.drop then
		GameTooltip:AddLine(("Seen in %d of %d kills on Wowhead (a small sample)"):format(item.drop[1], item.drop[2]), 0.62, 0.62, 0.62, true)
	end
	if Loot.Wishes()[item.id] then GameTooltip:AddLine("On your wishlist", 1, 0.82, 0) end
	if cell.hit then GameTooltip:AddLine("Click: go to it", 0.5, 0.5, 0.5)
	elseif Loot.TopMob(item) then GameTooltip:AddLine("Click: the mob that drops it", 0.5, 0.5, 0.5) end
end

local function CellEnter(cell)
	cell.over = true
	A.HoverFade(cell, cell.hover, true)
	cell:UpdateStar()
	if not cell.item then return end
	if cell.recipe then
		ns.DungeonLootRecipes.RowTip(cell) -- (a recipe: its own words)
		return
	end
	GameTooltip:SetOwner(cell, "ANCHOR_RIGHT")
	if cell.quest then
		GameTooltip:SetText(cell.quest.item, 1, 1, 1)
		GameTooltip:AddLine("Quest item for " .. cell.quest.title, 1, 0.82, 0)
	else
		ItemTip(cell)
	end
	GameTooltip:Show()
end

local function CellLeave(cell)
	cell.over = nil
	A.HoverFade(cell, cell.hover, false)
	A.HideTip(cell)
	cell:UpdateStar()
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Round(slot, layer, sub, size, r, g, b)
	local t = slot:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(r, g, b, 1)
	t:SetSize(size, size)
	local mask = slot:CreateMaskTexture()
	mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(t)
	t:AddMaskTexture(mask)
	t:Hide()
	return t
end

-- A click: what each button and modifier does with an item (a recipe's clicks are DungeonLootRecipes.lua's).
local function CellClick(panel, cell, button)
	local item = cell.item
	if not item or cell.quest then return end
	if cell.recipe then ns.DungeonLootRecipes.RowClick(cell, button) return end
	if button == "RightButton" then
		local name = (C_Item.GetItemInfo(item.id)) or item.name or ("item " .. item.id)
		if ns.ForMe and ns.ForMe.OpenItem then
			ns.ContextMenu(cell, function(_, root)
				root:CreateTitle(name)
				-- Only while the For me tab is on (its own switch).
				if K.ForMeOn and K.ForMeOn() then root:CreateButton("Show in For me", function() ns.ForMe.OpenItem(panel, item.id) end) end
				if ns.BiS and ns.BiS.AddLootMenu then ns.BiS.AddLootMenu(root, item.id) end
			end, { style = "blizzard" })
		end
		return
	end
	local _, link = C_Item.GetItemInfo(item.id)
	if link and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then ChatEdit_InsertLink(link) return end
	if link and IsModifiedClick and IsModifiedClick("DRESSUP") and DressUpItemLink then DressUpItemLink(link) return end
	if cell.hit then Loot.GoTo(panel, cell.hit)
	elseif Loot.TopMob(item) then Loot.ChooseItem(panel, item) end
end

function Cells.New(parent, panel)
	local cell = CreateFrame("Button", nil, parent)
	cell:SetSize(C.W, ROOMY.h)
	cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	cell.art = A.Sliced(cell, "BACKGROUND", 0, "row")
	cell.hover = A.Sliced(cell, "BACKGROUND", 1, "rowHover")
	cell.hover:SetAlpha(0)
	cell.selected = A.Sliced(cell, "BACKGROUND", 2, "rowSelected")
	cell.selected:Hide()
	local slot = A.ItemSlot(cell, ROOMY.icon)
	slot:SetPoint("TOPLEFT", C.ICON_X, -C.ICON_Y)
	slot:EnableMouse(false)
	slot.icon:ClearAllPoints()
	slot.icon:SetPoint("TOPLEFT", 1, -1)
	slot.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	cell.slot = slot
	cell.lookRing = Round(slot, "OVERLAY", 1, 10, 0.05, 0.03, 0.05)
	cell.lookRing:SetPoint("CENTER", slot, "TOPRIGHT", -6, -6)
	cell.lookDot = Round(slot, "OVERLAY", 2, 8, LOOK_PINK[1], LOOK_PINK[2], LOOK_PINK[3])
	cell.lookDot:SetPoint("CENTER", cell.lookRing, "CENTER", 0, 0)
	cell.tick = slot:CreateTexture(nil, "OVERLAY", nil, 3)
	A.Set(cell.tick, "check")
	cell.tick:SetSize(16, 14)
	cell.tick:SetPoint("BOTTOMRIGHT", -1, 0)
	cell.tick:Hide()
	cell.questMark = slot:CreateTexture(nil, "OVERLAY", nil, 3)
	A.Set(cell.questMark, "questNormal")
	cell.questMark:SetSize(20, 20)
	cell.questMark:SetPoint("BOTTOMRIGHT", 3, -2)
	cell.questMark:Hide()
	cell.name = Font(cell, "ARTWORK", "GameFontNormal", 13)
	cell.line = Font(cell, "ARTWORK", "GameFontHighlightSmall", 11)
	cell.chanceIcon = A.Texture(cell, "ARTWORK", "lootBag")
	cell.chanceIcon:SetSize(13, 13)
	cell.chanceText = Font(cell, "ARTWORK", "GameFontHighlightSmall", 11)
	cell.chanceText:SetWidth(C.CHANCE_W)
	A.Color(cell.chanceText, A.HI)
	cell.gainIcon = A.Texture(cell, "ARTWORK", "gainArrow")
	cell.gainIcon:SetSize(10, 11)
	cell.gainText = Font(cell, "ARTWORK", "GameFontHighlightSmall", 11)
	cell.gainText:SetWidth(C.GAIN_W)
	cell.star = CreateFrame("Button", nil, cell)
	cell.star:SetSize(19, 18)
	cell.star.tex = cell.star:CreateTexture(nil, "ARTWORK")
	cell.star.tex:SetSize(C.STAR_W, C.STAR_H)
	cell.star.tex:SetPoint("CENTER")
	function cell:UpdateStar()
		local on = self.item and Loot.Wishes()[self.item.id]
		A.Set(self.star.tex, on and "favorite" or "favoriteOff")
		self.star.tex:SetAlpha(on and 1 or ((self.starHover or self.over) and 0.75 or 0))
	end
	cell.star:SetScript("OnClick", K.Guard(function()
		if not cell.item then return end
		local wishes = Loot.Wishes()
		wishes[cell.item.id] = not wishes[cell.item.id] or nil
		Loot.Redraw(panel, "quiet")
		K.DrawList(panel) -- the stars on the bosses
	end))
	cell.star:SetScript("OnEnter", function(self)
		cell.starHover = true
		cell:UpdateStar()
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(cell.item and Loot.Wishes()[cell.item.id] and "On your wishlist" or "Add to your wishlist", 1, 1, 1)
		GameTooltip:AddLine("A star marks the boss that drops it.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	cell.star:SetScript("OnLeave", function(self)
		cell.starHover = nil
		cell:UpdateStar()
		A.HideTip(self)
	end)
	cell:SetScript("OnEnter", CellEnter)
	cell:SetScript("OnLeave", CellLeave)
	cell:SetScript("OnHide", function(self) self.over, self.starHover = nil, nil end)
	cell:SetScript("OnClick", K.Guard(function(self, button) CellClick(panel, self, button) end))
	cell:Hide()
	return cell
end

-- The cell's places for its size (roomy or tight); only when the size changed.
local function Place(cell, M)
	if cell.M == M then return end
	cell.M = M
	cell:SetSize(C.W, M.h)
	cell.slot:SetSize(M.icon, M.icon)
	cell.name:ClearAllPoints()
	cell.name:SetPoint("TOPLEFT", M.text, -M.name)
	cell.line:ClearAllPoints()
	cell.line:SetPoint("TOPLEFT", M.text, -M.line)
	local function At(region, x, up)
		region:ClearAllPoints()
		region:SetPoint("TOPLEFT", x, -(M.line - (up or 0)))
	end
	At(cell.chanceIcon, C.CHANCE, 1)
	At(cell.chanceText, C.CHANCE_TEXT)
	At(cell.gainIcon, C.GAIN)
	At(cell.gainText, C.GAIN_TEXT)
	At(cell.star, C.STAR - 2, 4)
end

--------------------------------------------------------------------------------
-- Filling
--------------------------------------------------------------------------------

local function Name(cell, text)
	cell.name:SetWidth(0)
	cell.name:SetText(text)
	cell.nameFits = StepFont(cell.name, C.NAME_W, C.NAME_SIZES)
	cell.name:SetWidth(C.NAME_W)
end

-- The second line; shorter: what it says when even the smallest size is too wide.
local function Line(cell, text, room, shorter)
	cell.line:SetWidth(0)
	cell.line:SetText(text)
	cell.lineFits = StepFont(cell.line, room, C.LINE_SIZES)
	if not cell.lineFits and shorter then
		cell.line:SetText(shorter)
		cell.lineFits = StepFont(cell.line, room, C.LINE_SIZES)
	end
	cell.line:SetWidth(room)
	cell.line.cutWithTip = true -- (the tooltip says who drops it, whole)
end

local RED, GOLD = "|cffff7366", "|cffffd100"

-- What the second line says of an item: the text, and a shorter one.
local function TypeLine(item, facts, opts, owned)
	if opts.hit then
		local where = opts.hit.entry.rec.name or "?"
		return GOLD .. where .. "|r" .. SEP .. opts.hit.dungeon.name, GOLD .. where .. "|r"
	end
	if opts.source then
		local who, more = Loot.DropSource(item)
		if not who then return "Any mob inside" end
		return GOLD .. who .. "|r" .. (more and " and others" or ""), GOLD .. who .. "|r"
	end
	local Recipes = ns.DungeonLootRecipes
	local line = Recipes and Recipes.TypeLine(item.id) or nil
	if not line then
		line = facts.line
		-- The type a character cannot use, in light red (as bags and vendors do it).
		if Loot.Usable(item.id) == false and facts.word then
			line = line:gsub(facts.word:gsub("%p", "%%%0"), RED .. facts.word .. "|r", 1)
		end
		if line == "" then line = (item.quest or item.token or facts.quest) and "Quest item" or "Miscellaneous" end
	end
	local short = line
	if item.tag == "new" then line = line .. SEP .. "|cff59e659New|r" end
	return line, short
end

-- opts: M (the size), rec (the boss, for its chance), source (a trash or shared drop: its mob on the line), hit (a
-- search's), from (the tooltip's "Drops from ..."), quest { item, title }, chosen, standIn (the options page's facts).
function Cells.Fill(cell, item, opts)
	Place(cell, opts.M or ROOMY)
	cell.item, cell.quest, cell.hit, cell.from = item, opts.quest, opts.hit, opts.from
	cell.recipe, cell.look, cell.owned, cell.gain, cell.itemLevel, cell.chance, cell.gainLoading = nil, nil, nil, nil, nil, nil, nil
	cell.loading = false
	cell.selected:SetShown(opts.chosen and true or false)
	cell.slot.icon:SetDesaturated(false)
	cell.slot.icon:SetVertexColor(1, 1, 1, 1)
	for _, part in ipairs({ cell.lookDot, cell.lookRing, cell.tick, cell.questMark, cell.chanceIcon, cell.gainIcon }) do part:Hide() end
	cell.chanceText:SetText("")
	cell.gainText:SetText("")
	local crop = C.CROP
	if opts.quest then
		A.SetSlotItem(cell.slot, nil, "Interface\\Icons\\INV_Misc_Note_01", 1, nil, false)
		cell.slot.border:Hide()
		cell.slot.bg:SetColorTexture(1, 1, 1, 1)
		cell.slot.icon:SetTexCoord(crop, 1 - crop, crop, 1 - crop)
		cell.questMark:Show()
		Name(cell, opts.quest.item)
		A.Color(cell.name, A.WHITE_INK)
		Line(cell, "Quest item", C.LINE_W)
		A.Color(cell.line, A.GREY)
		cell.star:Hide()
		cell:Show()
		return
	end
	local facts = Loot.ItemFacts(item)
	cell.loading, cell.missing = not facts.loaded and not facts.missing, facts.missing
	cell.itemLevel = facts.level
	A.SetSlotItem(cell.slot, item.id, facts.icon, facts.quality, nil, cell.loading, true)
	cell.slot.border:Hide()
	cell.slot.icon:SetTexCoord(crop, 1 - crop, crop, 1 - crop)
	if cell.loading then cell.slot.bg:SetColorTexture(0, 0, 0, 1) else cell.slot.bg:SetColorTexture(A.QualityColor(facts.quality)) end
	Name(cell, facts.name)
	cell.star:SetShown(not opts.hit and not opts.standIn)
	cell:UpdateStar()
	local room = (opts.hit or opts.source) and C.FROM_W or C.LINE_W
	-- The chance: a boss's kill, or a trash drop's best mob.
	local standIn = opts.standIn
	if Loot.Opt("lootChance") and not opts.hit then
		local mob = opts.source and Loot.TopMob(item)
		local p = standIn and standIn.chance or mob and tonumber(mob.chance) and mob.chance / 100 or not opts.source and Loot.Chance(item, opts.rec) or nil
		if p and p > 0 then
			cell.chance = not mob and p or nil -- (the mob's own line says it in the tooltip)
			cell.chanceIcon:Show()
			cell.chanceText:SetText(Loot.ChanceText(p))
			room = C.LINE_W
		end
	end
	if cell.loading or facts.missing then
		A.Color(cell.name, A.GREY)
		Line(cell, facts.missing and "Not in the game's data" or "", room)
		cell:Show()
		return
	end
	cell.name:SetTextColor(A.QualityColor(facts.quality))
	if standIn then cell.owned = Loot.Opt("lootOwned") and standIn.owned or nil else cell.owned = Loot.Owned(item.id) end
	cell.tick:SetShown(cell.owned ~= nil)
	if standIn then cell.look = Loot.Opt("lootLooks") and standIn.look and true or false else cell.look = Loot.NewLook(item.id) end
	cell.lookDot:SetShown(cell.look)
	cell.lookRing:SetShown(cell.look)
	if not opts.hit then
		local gain = Loot.Gain(item.id)
		cell.gain = gain
		cell.gainLoading = gain and gain.loading or false
		if gain and gain.pct then
			cell.gainIcon:Show()
			-- (a hundred and up without its decimal: "283.1%" ended in "..."; the tooltip has it)
			cell.gainText:SetText(gain.pct >= 99.95 and ("%.0f%%"):format(gain.pct) or (Loot.GainText(gain.pct):gsub("^%+", "")))
			StepFont(cell.gainText, C.GAIN_W, { 11, 10, 9 })
			local ink = ns.ForMe and ns.ForMe.GainInk and ns.ForMe.GainInk(gain.pct) or { 0.12, 1, 0 }
			cell.gainText:SetTextColor(ink[1], ink[2], ink[3])
			room = C.LINE_W
		end
	end
	local line, short = TypeLine(item, facts, opts)
	A.Color(cell.line, A.GREY)
	Line(cell, line, room, short)
	cell:Show()
end

-- A recipe of the Recipes entry: what it makes (or who alone drops it) and the skill it needs.
function Cells.FillRecipe(cell, row, M)
	Cells.Fill(cell, row, { M = M })
	cell.recipe = row.recipe
	cell.chance, cell.gain, cell.look = nil, nil, nil
	for _, part in ipairs({ cell.chanceIcon, cell.gainIcon, cell.lookDot, cell.lookRing }) do part:Hide() end
	cell.chanceText:SetText("")
	cell.gainText:SetText("")
	if cell.loading or cell.missing then return end
	local known = row.state == "known"
	cell.tick:SetShown(known)
	if known then
		cell.slot.icon:SetDesaturated(true)
		A.Color(cell.name, A.GREY)
	end
	local skill = "Skill " .. tostring(row.recipe.req)
	if row.state == "learn" or row.state == "unchecked" then skill = "|cffd9d9d9" .. skill .. "|r"
	elseif row.state == "low" then skill = RED .. skill .. "|r" end
	local what = ns.DungeonLootRecipes.What(row)
	Line(cell, what ~= "" and (what .. SEP .. skill) or skill, C.FROM_W, skill)
end

--------------------------------------------------------------------------------
-- A group's head (Recipes): the gold name, the count, a thin line, across both columns
--------------------------------------------------------------------------------

function Cells.NewHead(parent)
	local head = CreateFrame("Frame", nil, parent)
	head:SetSize(708, C.HEAD_H)
	head.label = Font(head, "ARTWORK", "GameFontNormal", 12)
	head.label:SetPoint("TOPLEFT", 6, -6)
	head.count = Font(head, "ARTWORK", "GameFontDisableSmall", 11)
	head.count:SetPoint("LEFT", head.label, "RIGHT", 6, -1)
	head.rule = head:CreateTexture(nil, "ARTWORK")
	head.rule:SetColorTexture(1, 0.82, 0, 0.2)
	head.rule:SetHeight(1)
	head.rule:SetPoint("LEFT", head.count, "RIGHT", 10, 0)
	head.rule:SetPoint("RIGHT", head, "RIGHT", -6, 0)
	head:Hide()
	return head
end

--------------------------------------------------------------------------------
-- The options page's two sample cells (Dungeons > In the dungeon, DungeonRunsOptions.lua): stand-in facts, no star and
-- no click (both would touch the wishlist)
--------------------------------------------------------------------------------

Loot.ROW_STEP = ROOMY.step
function Loot.StandInRow(parent)
	local cell = Cells.New(parent, nil)
	cell:SetScript("OnClick", nil)
	cell:SetScript("OnEnter", function(self)
		A.HoverFade(self, self.hover, true)
		if not self.item then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.item.id)
		if self.look or self.owned or self.chance then GameTooltip:AddLine(" ") end
		if self.look then GameTooltip:AddLine("New look: an appearance you don't have", LOOK_PINK[1], LOOK_PINK[2], LOOK_PINK[3], true) end
		if self.owned == "In bags" then GameTooltip:AddLine("In your bags", 1, 1, 1) end
		if self.chance then GameTooltip:AddLine(("Chance: drops in %s of kills on Forever"):format(Loot.ChanceText(self.chance)), 0.8, 0.8, 0.8, true) end
		GameTooltip:Show()
	end)
	cell:SetScript("OnLeave", function(self)
		A.HoverFade(self, self.hover, false)
		A.HideTip(self)
	end)
	cell.star:EnableMouse(false)
	cell.UpdateStar = function() end
	cell.star:Hide()
	return cell
end

-- facts: { chance = 0..1, owned = "In bags" or nil, look = boolean }. Returns whether the item still loads.
function Loot.FillStandIn(cell, item, facts)
	Cells.Fill(cell, item, { standIn = facts or {} })
	cell.star:Hide()
	return cell.loading and true or false
end
