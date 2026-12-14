-- The chain page of the Dungeon quests panel (2026-11-24, the user's design: docs/mockups/dungeon-quests-v7, A2-A5).
-- A card clicked opens its chain on its own page, nothing unfolds in the list:
--   * "Quest chains" back at the top left;
--   * the chain's name and Step n / N;
--   * one tile per step (36, two even rows past 13): a tick when done, the quest's ! or ? on the step you are on (a gold
--     edge only when it is in your log), a darker tile with the group finder's lock (60%) when it is not open yet, the
--     dungeon portal on a step done inside; a click shows that step. The page opens on the step you are on;
--   * a rule with a notch under the chosen tile; under it the step: "Step 4  What Is Going On?", its state as a line
--     (icon and words), a gold divider, then what you do, top to bottom on a thin thread - pick up, enter, do, leave,
--     turn in: the one you are on white and larger, done grey with the tick, the rest grey;
--   * right: who the action you are on is about (the 3D model by display id, turning slowly) and where (the zone map
--     snippet with one pin, Path.DrawMap), filling the column down to the page's foot.
-- The footer's button says "Guide this chain" here and points the arrow at the action you are on (DungeonsFinder.lua).
-- Kept names (DungeonsFinder.lua calls them): Build, Open, Close, Away, Redraw, ChooseStep; S.zoom is the card's step,
-- S.zoomStep the chosen tile's.
-- Motion: the list goes (120 ms), the page rises in (180 ms); a tile chosen: the step cross-fades (90 / 160), the notch
-- slides (160). None in combat or with Reduce motion.
local _, ns = ...
local K = ns.DungeonFinderKit
local A, L, S, G, Guard = K.A, K.L, K.S, K.G, K.Guard
local Font = A.Font
local Zoom = {}
ns.DungeonFinderZoom = Zoom

-- The page's grid, in the right column's units (docs/mockups/dungeon-quests-v7/src.html, aPage).
local P = {
	X = 4, Y = 78, W = 698, H = 442,
	EDGE = 12,            -- left and right edge of the page
	TILE = 36, GAP = 4, TILES_Y = 64, PER_ROW = 16,
	COL_R = 440,          -- the step column's right edge; the model and the map right of it
	ROW = 30,             -- an action's row
}

-- A raid's attunement guide on this page (0.99.383, DungeonsFinderAttune.lua): its heading stands on Back's line and
-- its tiles in one row under it (up to ONE_ROW steps; 16 are 29 wide), so that a tip has a strip of its own across the
-- page's foot, never cut: "Tip" in gold and up to three lines, the step's column and the map ending above it.
local GUIDE = { TITLE_X = 78, TITLE_Y = 3, TILES_Y = 32, ONE_ROW = 18, TIP_GAP = 8, TIP_HEAD = 16 }
Zoom.GUIDE = GUIDE

local function Chains() return ns.DungeonFinderChains end

-- Never cut (the user's golden rule, 2026-11-24): a line too long for its room is drawn smaller, down to 80%.
local function Fit(fs)
	if fs.SetTextScale then fs:SetTextScale(1) end
	local room = fs:GetWidth()
	local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or A.TextWidth(fs)
	if w > room and w > 0 and fs.SetTextScale then fs:SetTextScale(math.max(0.8, room / w)) end
end

local function Edge(frame, layer)
	local edges = {}
	for i = 1, 4 do
		local line = frame:CreateTexture(nil, layer or "OVERLAY")
		edges[i] = line
	end
	edges[1]:SetPoint("TOPLEFT") edges[1]:SetPoint("TOPRIGHT") edges[1]:SetHeight(1)
	edges[2]:SetPoint("BOTTOMLEFT") edges[2]:SetPoint("BOTTOMRIGHT") edges[2]:SetHeight(1)
	edges[3]:SetPoint("TOPLEFT") edges[3]:SetPoint("BOTTOMLEFT") edges[3]:SetWidth(1)
	edges[4]:SetPoint("TOPRIGHT") edges[4]:SetPoint("BOTTOMRIGHT") edges[4]:SetWidth(1)
	return edges
end
local function SetEdge(edges, r, g, b, a)
	for _, line in ipairs(edges) do line:SetColorTexture(r, g, b, a) end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function NewTile(page, panel)
	local tile = CreateFrame("Button", nil, page)
	tile:SetSize(P.TILE, P.TILE)
	tile.fill = tile:CreateTexture(nil, "BACKGROUND")
	tile.fill:SetAllPoints()
	tile.edges = Edge(tile, "BORDER")
	tile.icon = tile:CreateTexture(nil, "ARTWORK")
	tile.icon:SetPoint("CENTER")
	tile.portal = A.Texture(tile, "OVERLAY", "dungeon")
	tile:RegisterForClicks("LeftButtonUp")
	tile:SetScript("OnEnter", function(self)
		if not self.step then return end
		Chains().StepTip(self, self.step, page.steps, page.chainTitle, nil)
	end)
	tile:SetScript("OnLeave", A.HideTip)
	tile:SetScript("OnClick", Guard(function(self) if self.step then Zoom.ChooseStep(panel, self.step.key) end end))
	return tile
end

local function NewAction(page)
	local row = {}
	row.icon = page.step:CreateTexture(nil, "ARTWORK")
	row.dot = page.step:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(6, 6)
	row.dot:SetColorTexture(0.75, 0.7, 0.63, 0.6)
	row.thread = page.step:CreateTexture(nil, "BORDER")
	row.thread:SetColorTexture(0.75, 0.7, 0.63, 0.32)
	row.thread:SetWidth(2)
	row.text = Font(page.step, "ARTWORK", "GameFontHighlight", 12)
	row.text:SetWordWrap(true) -- 2026-11-24: "do not have text cut off" - a long action takes two lines
	row.text:SetJustifyH("LEFT")
	return row
end

function Zoom.Build(panel)
	local page = CreateFrame("Frame", nil, panel.body)
	page:SetPoint("TOPLEFT", P.X, -P.Y)
	page:SetSize(P.W, P.H)
	page:EnableMouse(true)
	page:Hide()
	panel.detail = page
	local RE = P.W - P.EDGE
	-- Back to the list: Blizzard's small arrow and the words, gold.
	local back = CreateFrame("Button", nil, page)
	back:SetPoint("TOPLEFT", P.EDGE - 2, 0)
	back:SetSize(130, 22)
	back.arrow = A.Texture(back, "ARTWORK", "arrowLeft")
	back.arrow:SetSize(8, 14)
	back.arrow:SetPoint("LEFT", 2, 0)
	back.text = Font(back, "ARTWORK", "GameFontNormal", 12)
	back.text:SetPoint("LEFT", 16, 0)
	back.text:SetText(BACK or "Back") -- 2026-11-24: "Quest chains" read wrong on a dungeon without chains
	back:SetScript("OnEnter", function(self) A.Color(self.text, A.HI) end)
	back:SetScript("OnLeave", function(self) A.Color(self.text, A.GOLD) end)
	back:SetScript("OnClick", Guard(function() Zoom.Close(panel) end))
	page.back = back
	-- The chain's name, and where you are in it.
	page.title = Font(page, "ARTWORK", "GameFontNormalLarge", 15)
	page.title:SetPoint("TOPLEFT", P.EDGE, -36)
	page.title:SetWidth(RE - 130 - P.EDGE)
	page.title:SetWordWrap(false)
	page.counter = Font(page, "ARTWORK", "GameFontHighlight", 12)
	page.counter:SetPoint("TOPRIGHT", page, "TOPLEFT", RE, -38)
	page.counter:SetJustifyH("RIGHT")
	page.tiles = {}
	-- The rule and its notch (Blizzard's small arrow turned up).
	page.rule = page:CreateTexture(nil, "ARTWORK")
	page.rule:SetColorTexture(1, 0.82, 0, 0.35)
	page.rule:SetHeight(1)
	page.notch = A.Texture(page, "ARTWORK", "arrowLeft")
	page.notch:SetSize(8, 14)
	page.notch:SetRotation(-math.pi / 2)
	-- The chosen step: its own frame, so it cross-fades as one.
	-- The step's column clips at the page's foot and scrolls with the wheel when its actions run longer (report
	-- 20261124-051223: "Turn in to Mokvar" drawn under the window's edge).
	local clip = CreateFrame("Frame", nil, page)
	clip:SetClipsChildren(true)
	clip:EnableMouseWheel(true)
	clip:SetScript("OnMouseWheel", function(self, delta)
		local room = self:GetHeight()
		local over = math.max(0, (page.stepH or 0) - room)
		page.stepScroll = math.max(0, math.min(over, (page.stepScroll or 0) - delta * 30))
		page.step:ClearAllPoints()
		page.step:SetPoint("TOPLEFT", 0, page.stepScroll)
	end)
	page.stepClip = clip
	local step = CreateFrame("Frame", nil, clip)
	step:SetSize(P.COL_R - P.EDGE, 600)
	page.step = step
	page.name = Font(step, "ARTWORK", "GameFontHighlightLarge", 14)
	page.name:SetPoint("TOPLEFT", 0, 0)
	page.name:SetWidth(P.COL_R - P.EDGE)
	page.name:SetWordWrap(false)
	page.stateIcon = step:CreateTexture(nil, "ARTWORK")
	page.stateText = Font(step, "ARTWORK", "GameFontHighlight", 12)
	page.stateText:SetPoint("TOPLEFT", 24, -22)
	page.divider = step:CreateTexture(nil, "ARTWORK")
	page.divider:SetPoint("TOPLEFT", 0, -41)
	page.divider:SetSize(P.COL_R - P.EDGE, 1)
	page.divider:SetColorTexture(1, 1, 1, 1)
	if page.divider.SetGradient and CreateColor then
		page.divider:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.45), CreateColor(1, 0.82, 0, 0))
	else
		page.divider:SetColorTexture(1, 0.82, 0, 0.3)
	end
	page.actions = {}
	-- Right: the model, the map.
	page.box = A.ModelBox(page, RE - P.COL_R - 16, 120, 28)
	page.map = ns.DungeonFinderPath and ns.DungeonFinderPath.NewMapSnippet(page, RE - P.COL_R - 16, 96) or nil
	-- The chosen step's rewards, between the model and the map (the user 2026-11-24: always shown): XP and money on
	-- one line, the items as slots (tooltip, shift-click links), the reputation lines under them.
	local rw = CreateFrame("Frame", nil, page)
	rw:SetSize(RE - P.COL_R - 16, 1)
	rw.head = Font(rw, "ARTWORK", "GameFontNormalSmall", 11)
	rw.head:SetPoint("TOPLEFT", 0, 0)
	rw.line = Font(rw, "ARTWORK", "GameFontHighlight", 12)
	rw.line:SetWidth(RE - P.COL_R - 16)
	rw.line:SetWordWrap(true)
	rw.choose = Font(rw, "ARTWORK", "GameFontDisableSmall", 11)
	rw.choose:SetText("Choose one")
	rw.slots, rw.reps = {}, {}
	page.rewards = rw
end

-- The rewards block for a quest key: returns its height (0 when the quest gives nothing we know of).
local REWARD_SLOT, REWARD_GAP = 28, 4
local function FillRewards(page, key)
	local rw = page.rewards
	local width = rw:GetWidth()
	local r = K.QuestRewards and K.QuestRewards(key) or { items = {} }
	local id = G.QuestID(key)
	local reps = type(id) == "number" and ns.Data.QuestRep and ns.Data.QuestRep[id] or {}
	local y = 0
	local parts = {}
	if type(r.xp) == "number" and r.xp > 0 then parts[#parts + 1] = ("%s |cff9d9d9dXP|r"):format(BreakUpLargeNumbers and BreakUpLargeNumbers(r.xp) or r.xp) end
	if type(r.money) == "number" and r.money > 0 then parts[#parts + 1] = ns.Money(r.money) end
	local items = r.items or {}
	if #parts == 0 and #items == 0 and #reps == 0 then rw:Hide() return 0 end
	rw:Show()
	rw.head:SetText("Rewards")
	y = 16
	if #parts > 0 then
		rw.line:SetText(table.concat(parts, "   "))
		rw.line:ClearAllPoints()
		rw.line:SetPoint("TOPLEFT", 0, -y)
		rw.line:Show()
		y = y + math.ceil(rw.line:GetStringHeight() or 14) + 6
	else
		rw.line:Hide()
	end
	rw.choose:SetShown(r.choose and true or false)
	local perRow = math.max(1, math.floor((width + REWARD_GAP) / (REWARD_SLOT + REWARD_GAP)))
	local shown = 0
	-- Fixed items first, then the ones to choose from (under "Choose one").
	for pass = 1, 2 do
		local col = 0
		local any = false
		for _, item in ipairs(items) do
			if (pass == 1) ~= (item.choice and r.choose or false) then
				if not any then
					any = true
					if pass == 2 then
						rw.choose:ClearAllPoints()
						rw.choose:SetPoint("TOPLEFT", 0, -y)
						y = y + 14
					end
				end
				shown = shown + 1
				local slot = rw.slots[shown] or A.ItemSlot(rw, REWARD_SLOT)
				rw.slots[shown] = slot
				slot.size = REWARD_SLOT
				local icon = item.icon or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item.id))
				A.SetSlotItem(slot, item.id, icon, item.quality, item.n, item.loading)
				slot:ClearAllPoints()
				slot:SetPoint("TOPLEFT", col * (REWARD_SLOT + REWARD_GAP), -y)
				slot:Show()
				col = col + 1
				if col >= perRow then col = 0 y = y + REWARD_SLOT + REWARD_GAP end
			end
		end
		if col > 0 then y = y + REWARD_SLOT + REWARD_GAP end
	end
	for i = shown + 1, #rw.slots do rw.slots[i]:Hide() end
	for i, rep in ipairs(reps) do
		local fs = rw.reps[i] or Font(rw, "ARTWORK", "GameFontHighlightSmall", 11)
		rw.reps[i] = fs
		fs:SetWidth(width)
		fs:SetWordWrap(true)
		fs:SetText(("|cff40bf40+%s|r %s"):format(BreakUpLargeNumbers and BreakUpLargeNumbers(rep.n) or rep.n, rep.name))
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", 0, -y)
		fs:Show()
		y = y + math.ceil(fs:GetStringHeight() or 12) + 2
	end
	for i = #reps + 1, #rw.reps do rw.reps[i]:Hide() end
	rw:SetHeight(y)
	return y
end

--------------------------------------------------------------------------------
-- Filling
--------------------------------------------------------------------------------

local function DrawTiles(page)
	local C = Chains()
	local steps = page.steps
	local n = #steps
	local one = page.att ~= nil and n <= GUIDE.ONE_ROW
	local perRow = (one or n <= P.PER_ROW) and n or math.ceil(n / 2)
	local tilesY = page.att and GUIDE.TILES_Y or P.TILES_Y
	local avail = P.W - 2 * P.EDGE
	local z = math.min(P.TILE, math.floor((avail - (perRow - 1) * P.GAP) / math.max(1, perRow)))
	local cur = page.current
	for i, step in ipairs(steps) do
		local tile = page.tiles[i] or NewTile(page, page.panel)
		page.tiles[i] = tile
		tile.step = step
		tile:SetSize(z, z)
		local row, col = math.floor((i - 1) / perRow), (i - 1) % perRow
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", P.EDGE + col * (z + P.GAP), -(tilesY + row * (z + P.GAP)))
		local chosen = step.key == page.chosen.key
		local done = step.state == "done"
		local picked = step.state == "active" or step.state == "turnin"
		local locked = step.state == "locked"
		local fill = C.FILL[done and "done" or locked and "locked" or "open"]
		tile.fill:SetColorTexture(fill[1], fill[2], fill[3], fill[4] * (done and 0.8 or 1))
		if chosen then tile.fill:SetColorTexture(1, 1, 1, 0.16) end
		if picked then SetEdge(tile.edges, 1, 0.82, 0, 1) else SetEdge(tile.edges, 1, 1, 1, 0.1) end
		tile.icon:SetAlpha(1)
		tile.icon:ClearAllPoints()
		tile.icon:SetPoint("CENTER")
		tile.portal:ClearAllPoints()
		if done then
			C.SetIcon(tile.icon, "check")
			tile.icon:SetSize(20, 18)
			tile.portal:Hide()
		elseif step == cur then
			local _, _, piece, grey = C.Word(step, steps)
			C.SetIcon(tile.icon, piece, grey)
			local s = piece == "questNormal" and 26 or 22
			tile.icon:SetSize(s, s)
			tile.portal:Hide()
		else
			-- not open yet (or open but not the one you are on): the lock at 60%, the portal small in the corner
			C.SetIcon(tile.icon, "lock")
			tile.icon:SetSize(14, 16)
			tile.icon:SetAlpha(0.6)
			tile.portal:SetSize(13, 13)
			tile.portal:SetPoint("TOPRIGHT", -1, -1)
			tile.portal:SetAlpha(0.85)
			tile.portal:SetShown(step.inside)
		end
		tile:Show()
	end
	for i = n + 1, #page.tiles do page.tiles[i]:Hide() end
	local rows = math.ceil(n / perRow)
	local tilesEnd = tilesY + rows * (z + P.GAP) - P.GAP
	local ruleY = tilesEnd + 12
	page.rule:ClearAllPoints()
	page.rule:SetPoint("TOPLEFT", P.EDGE, -ruleY)
	page.rule:SetWidth(P.W - 2 * P.EDGE)
	local ci = page.chosen.n - 1
	local cx = P.EDGE + (ci % perRow) * (z + P.GAP) + z / 2
	page.notch:ClearAllPoints()
	page.notch:SetPoint("CENTER", page, "TOPLEFT", cx, -(ruleY - 4))
	return ruleY
end

-- Where an action happens, for the map: an NPC's or object's place, the dungeon's entrance.
local function PlaceFor(act, step, dungeon)
	if act.dungeon then return G.EntranceOf(act.dungeon) end
	local who = act.who
	if who and who.inside then
		local d = Chains().DungeonOf(step.quest, dungeon)
		return d and G.EntranceOf(d) or nil
	end
	if who then return G.PlaceOf(who, G.Title(step.key)) end
end

-- The place of the action you are on; when it has none (a delivery's "do" names no one), the next action's that has
-- one - where you are headed anyway (0.99.383: "Guide this chain" said "No place known" on a delivery in your log, and
-- the map beside it stayed empty). Returns the place and its action.
local function PlaceFrom(acts, at, step, dungeon)
	for i = at or 1, #acts do
		local place = PlaceFor(acts[i], step, dungeon)
		if place then return place, acts[i] end
	end
end

local function FillModel(page, who)
	local box = page.box
	-- an NPC: by its id, else by its name (Forever.lua names its givers only); not an item or an object
	local kind = who and who.kind
	local id = who and (kind == nil or kind == "npc") and (type(who.id) == "number" and who.id or Chains().NpcIdByName(who.name)) or nil
	local npc = id and who or nil
	box.plate.name:SetText(who and who.name or "")
	if box.plate.role then box.plate.role:SetText("") end
	if page.modelNpc ~= id then
		page.modelNpc = id
		local ok = false
		if box.model and id then
			pcall(box.model.ClearModel, box.model)
			ok = ns.TooltipModel and ns.TooltipModel.Set(box.model, npc.display, id) or (pcall(box.model.SetCreature, box.model, id) and true)
			if ok and ns.ModelFit then ns.ModelFit.Fit(box.model) end
		end
		page.modelled = ok and true or false
	end
	if box.model then box.model:SetShown(page.modelled) end
	if box.mark then
		box.mark:SetShown(not page.modelled)
		A.Set(box.mark, "questNormal")
		box.mark:SetSize(48, 48)
	end
end

local function FillStep(page, dungeon)
	local C = Chains()
	local step, steps = page.chosen, page.steps
	local ruleY = DrawTiles(page)
	-- name and state
	local frame = page.step
	page.stepClip:ClearAllPoints()
	page.stepClip:SetPoint("TOPLEFT", P.EDGE, -(ruleY + 14))
	-- The tip's strip across the page's foot (a raid's attunement guide): its height is taken from the column and the map.
	local tip, warn
	if page.att and page.att.Tip then tip, warn = page.att.Tip(step) end
	local tipH = 0
	if tip and not page.tip then
		local strip = CreateFrame("Frame", nil, page)
		strip.rule = strip:CreateTexture(nil, "ARTWORK")
		strip.rule:SetPoint("TOPLEFT")
		strip.rule:SetSize(P.W - 2 * P.EDGE, 1)
		strip.rule:SetColorTexture(1, 1, 1, 1)
		if strip.rule.SetGradient and CreateColor then
			strip.rule:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.45), CreateColor(1, 0.82, 0, 0))
		else
			strip.rule:SetColorTexture(1, 0.82, 0, 0.3)
		end
		strip.head = Font(strip, "ARTWORK", "GameFontNormalSmall", 11)
		strip.head:SetPoint("TOPLEFT", 0, -GUIDE.TIP_GAP)
		strip.head:SetText("Tip")
		strip.text = Font(strip, "ARTWORK", "GameFontHighlight", 12)
		strip.text:SetPoint("TOPLEFT", 0, -(GUIDE.TIP_GAP + GUIDE.TIP_HEAD))
		strip.text:SetWidth(P.W - 2 * P.EDGE)
		strip.text:SetJustifyH("LEFT")
		strip.text:SetWordWrap(true)
		if strip.text.SetSpacing then strip.text:SetSpacing(2) end
		page.tip = strip
	end
	if page.tip then
		page.tip:SetShown(tip ~= nil)
		if tip then
			page.tip.text:SetText(tip)
			if warn then page.tip.text:SetTextColor(1, 0.5, 0.25) else page.tip.text:SetTextColor(0.88, 0.88, 0.88) end
			tipH = GUIDE.TIP_GAP + GUIDE.TIP_HEAD + math.ceil(page.tip.text:GetStringHeight() or 14) + 6
			page.tip:ClearAllPoints()
			page.tip:SetPoint("TOPLEFT", page, "TOPLEFT", P.EDGE, -(P.H - tipH))
			page.tip:SetSize(P.W - 2 * P.EDGE, tipH)
			tipH = tipH + 6 -- the gap above the strip
		end
	end
	page.tipH = tipH
	page.stepClip:SetSize(P.COL_R - P.EDGE, P.H - (ruleY + 14) - 4 - tipH)
	page.stepScroll = 0
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", 0, 0)
	page.name:SetText(("|cff9d9d9dStep %d|r  %s"):format(step.n, G.Title(step.key)))
	Fit(page.name)
	local isCurrent = step == page.current
	local word, color, piece, grey = C.Word(step, steps)
	C.SetIcon(page.stateIcon, piece, grey)
	page.stateIcon:SetSize(piece == "lock" and 12 or 16, piece == "lock" and 14 or 16)
	page.stateIcon:SetAlpha(piece == "lock" and 0.6 or 1)
	page.stateIcon:ClearAllPoints()
	page.stateIcon:SetPoint("CENTER", frame, "TOPLEFT", 12, -28)
	page.stateText:SetText(word)
	page.stateText:SetTextColor(color[1], color[2], color[3])
	-- the actions, top to bottom
	local plan = C.Actions(step, steps, dungeon)
	local acts = plan.acts
	local nextAt = isCurrent and plan.next or (step.state == "done" and #acts + 1 or nil)
	local y = 54
	for i, act in ipairs(acts) do
		local row = page.actions[i] or NewAction(page)
		page.actions[i] = row
		row.text:SetWidth(P.COL_R - P.EDGE - 36)
		row.text:SetText(act.text)
		local lines = (A.TextWidth(row.text) > P.COL_R - P.EDGE - 36) and 2 or 1
		local rowH = lines == 2 and (P.ROW + 14) or P.ROW
		local cy = y + rowH / 2
		row.rowH = rowH
		y = y + rowH
		local isDone = nextAt and i < nextAt
		local isNext = nextAt == i
		row.icon:ClearAllPoints()
		row.icon:SetPoint("CENTER", frame, "TOPLEFT", 12, -cy)
		row.dot:ClearAllPoints()
		row.dot:SetPoint("CENTER", frame, "TOPLEFT", 12, -cy)
		if isDone then
			C.SetIcon(row.icon, "check") row.icon:SetSize(16, 14) row.icon:Show() row.dot:Hide()
		elseif isNext then
			C.SetIcon(row.icon, act.piece, act.grey)
			local s = act.piece == "dungeon" and 20 or 16
			row.icon:SetSize(s, s) row.icon:Show() row.dot:Hide()
		else
			row.icon:Hide() row.dot:Show()
		end
		row.text:SetFontObject("GameFontHighlight") -- one size; the one you are on is white, the rest grey
		row.text:ClearAllPoints()
		row.text:SetPoint("LEFT", frame, "TOPLEFT", 36, -cy)
		if isDone then row.text:SetTextColor(0.5, 0.5, 0.5) elseif isNext then row.text:SetTextColor(1, 1, 1) else row.text:SetTextColor(0.62, 0.62, 0.62) end
		row.text:Show()
		-- the thread to the next action, in the gap between the icons
		if i < #acts then
			row.thread:ClearAllPoints()
			local nextH = (page.actions[i + 1] and acts[i + 1]) and P.ROW or P.ROW
			row.thread:SetPoint("TOP", frame, "TOPLEFT", 12, -(cy + 11))
			row.thread:SetHeight(math.max(2, row.rowH / 2 + nextH / 2 - 22))
			row.thread:Show()
		else
			row.thread:Hide()
		end
	end
	page.stepH = y + 6
	for i = #acts + 1, #page.actions do
		local row = page.actions[i]
		row.icon:Hide() row.dot:Hide() row.thread:Hide() row.text:Hide()
	end
	-- right: who and where for the action you are on (else the first)
	local act = acts[(nextAt and nextAt <= #acts) and nextAt or 1]
	local RE = P.W - P.EDGE
	local mx = P.COL_R + 16
	local top = ruleY + 14
	local mapH = 96
	local mapY = P.H - 8 - mapH - tipH
	local rewardsH = FillRewards(page, step.key)
	local rewardsY = mapY - 8 - rewardsH
	page.rewards:ClearAllPoints()
	page.rewards:SetPoint("TOPLEFT", mx, -rewardsY)
	page.box:ClearAllPoints()
	page.box:SetPoint("TOPLEFT", mx, -top)
	-- The model gives way to the rewards: under 70 high it is not drawn (the action line names who it is).
	local boxH = (rewardsH > 0 and rewardsY - 8 or mapY - 8) - top
	page.box:SetSize(RE - mx, math.max(60, boxH))
	page.box:SetShown(boxH >= 70)
	FillModel(page, act and act.who or (act and act.dungeon and nil) or step.quest and step.quest.start)
	if page.map then
		page.map:ClearAllPoints()
		page.map:SetPoint("TOPLEFT", mx, -mapY)
		local place, placeAct = PlaceFrom(acts, (nextAt and nextAt <= #acts) and nextAt or 1, step, dungeon)
		if place then
			local Path = ns.DungeonFinderPath
			if Path.SetPin then Path.SetPin(page.map, nil, placeAct.piece == "dungeon" and "dungeon" or placeAct.piece) end
			Path.DrawMap(page.map, place, false)
			page.map:Show()
		else
			page.map:Hide()
		end
	end
	page.shownAct = act
end

local function Fill(panel, dungeon)
	local page = panel.detail
	page.panel = panel
	local C = Chains()
	-- (0.99.383: a raid's attunement guide draws on this page too - its own steps, heading and tips,
	-- DungeonsFinderAttune.lua; dungeon is nil there)
	local att = S.attune and ns.DungeonFinderAttune and ns.DungeonFinderAttune.Page(panel) or nil
	page.att = att
	if att then
		page.steps = att.steps
	else
		local known = panel.sorted and panel.sorted.chains and panel.sorted.chains[S.zoom]
		page.steps = C.Steps(S.zoom, known)
	end
	page.current = C.Current(page.steps)
	page.chosen = page.current
	if S.zoomStep then
		for _, step in ipairs(page.steps) do if step.key == S.zoomStep then page.chosen = step end end
	end
	page.chainTitle = att and att.title or G.Title(page.steps[1].key)
	local RE = P.W - P.EDGE
	page.title:ClearAllPoints()
	page.counter:ClearAllPoints()
	if att then
		page.title:SetPoint("TOPLEFT", GUIDE.TITLE_X, -GUIDE.TITLE_Y)
		page.title:SetWidth(RE - 110 - GUIDE.TITLE_X)
		page.counter:SetPoint("TOPRIGHT", page, "TOPLEFT", RE, -(GUIDE.TITLE_Y + 2))
	else
		page.title:SetPoint("TOPLEFT", P.EDGE, -36)
		page.title:SetWidth(RE - 130 - P.EDGE)
		page.counter:SetPoint("TOPRIGHT", page, "TOPLEFT", RE, -38)
	end
	local quest = page.current.quest or {}
	page.title:SetText(att and att.heading or page.chainTitle)
	Fit(page.title)
	if att then
		local ink = att.attuned and A.GREEN or A.GOLD
		page.title:SetTextColor(ink[1], ink[2], ink[3])
	else
		page.title:SetTextColor(A.Difficulty(quest.level or quest.min))
	end
	local cur = page.current
	page.counter:SetText((cur.state == "done" or (att and att.attuned)) and "|cff40bf40Done|r" or ("|cff9d9d9dStep|r %d / %d"):format(cur.n, #page.steps))
	FillStep(page, dungeon)
end

--------------------------------------------------------------------------------
-- Open, close
--------------------------------------------------------------------------------

function Zoom.Open(panel, card)
	local dungeon = S.selected and G.All()[S.selected]
	if not dungeon then return end
	local page = panel.detail
	S.zoom, S.zoomStep = card.key, card.openStep
	card.openStep = nil
	page.card = card
	Fill(panel, dungeon)
	page:Show()
	local list = panel.questsView
	if A.Quiet() then
		list:Hide()
		page:SetAlpha(1)
	else
		page:SetAlpha(0)
		page.moving = true
		A.Timeline(page, "zoom", 0.3, function(seconds, last)
			if last then seconds = 1 end
			list:SetAlpha(1 - A.EaseOut(A.Part(seconds, 0, 0.12)))
			page:SetAlpha(A.EaseOut(A.Part(seconds, 0.12, 0.18)))
		end, function()
			page.moving = nil
			list:Hide()
			list:SetAlpha(1)
		end)
	end
	Zoom.GuideText(panel)
end

function Zoom.Close(panel, instant)
	-- (a raid's attunement guide: Back brings the raid's own page back, DungeonsFinderAttune.lua)
	if S.attune and ns.DungeonFinderAttune then ns.DungeonFinderAttune.Close(panel) return end
	if not S.zoom then return end
	local page = panel.detail
	local key = S.zoom
	S.zoom, S.zoomStep = nil, nil
	local card
	for _, c in ipairs(panel.questRows or {}) do if c.key == key and c:IsShown() then card = c end end
	if instant or S.view ~= "quests" or A.Quiet() then
		Zoom.Away(panel)
	else
		local list = panel.questsView
		list:Show()
		list:SetAlpha(0)
		page.moving = true
		A.Timeline(page, "zoom", 0.24, function(seconds, last)
			if last then seconds = 1 end
			page:SetAlpha(1 - A.EaseOut(A.Part(seconds, 0, 0.1)))
			list:SetAlpha(A.EaseOut(A.Part(seconds, 0.08, 0.16)))
		end, function() Zoom.Away(panel) end)
		if card and card.flash then
			card.flash:SetAlpha(0.3)
			A.Animate(card, "flash", 0.26, 0.12, function(p) card.flash:SetAlpha(0.3 * (1 - p)) end)
		end
	end
end

function Zoom.Away(panel)
	local page = panel.detail
	if not page then return end
	A.Stop(page, "zoom")
	page.moving = nil
	page:Hide()
	page:SetAlpha(1)
	if panel.questsView and S.view == "quests" and S.mode == "quests" and not panel.switching and not S.special then
		panel.questsView:SetAlpha(1)
		panel.questsView:Show()
	end
	Zoom.GuideText(panel)
end

-- The footer button on a chain page (2026-12-07, the user: "..."): the quest you can take now "Pick up quest", one waiting on earlier quests
-- "Do pre-quests" - both walk it as Guide all quests does, pre-quests first and on by itself (G.StartPlan with only);
-- in your log "Guide me" (the arrow to what you do next in it); its level above yours "From level N" (off); done "Done"
-- (off); no longer offered "Not offered" (off); its own walk running "Stop guiding". An attunement page has no dungeon
-- plan: "Guide me". Returns text, enabled, what a click does ("walk" / "stop" / "arrow").
function Zoom.ChainButton(panel)
	local page = panel.detail
	local step = page and page.current
	local key = step and step.key
	if not key then return "Guide me", true, "arrow" end
	local dungeon = not S.attune and S.selected and G.All()[S.selected] or nil
	if dungeon and G.ActiveOnly and G.ActiveOnly() == key and G.ActivePlan() == dungeon.key then return "Stop guiding", true, "stop" end
	local state = G.State(key)
	if state == "done" then return "Done", false end
	if state == "closed" then return "Not offered", false end
	if state == "level" then
		local quest = ns.Data.Quests[key]
		return ("From level %d"):format(quest and quest.min or 0), false
	end
	if state == "active" or state == "turnin" or not dungeon then return "Guide me", true, "arrow" end
	if state == "blocked" then return "Do pre-quests", true, "walk" end
	return "Pick up quest", true, "walk"
end

-- Its tooltip's line.
function Zoom.GuideTip(panel)
	local text, _, how = Zoom.ChainButton(panel)
	if text == "Do pre-quests" then return "The quests this one needs first, in order, then this quest. The arrow moves on by itself." end
	if how == "walk" then return "The arrow takes you to its giver and stops once you have it." end
	if how == "stop" then return "The arrow stops guiding this quest." end
	return "The arrow points at what you do next in this chain."
end

-- The footer button's words: the chain page's (Zoom.ChainButton), the list's own otherwise (DungeonsFinder.lua DrawGuide).
function Zoom.GuideText(panel)
	local guide = panel.guide
	if not guide then return end
	if S.zoom then
		local text, on = Zoom.ChainButton(panel)
		guide:SetText(text)
		guide:SetEnabled(on and true or false)
	elseif guide.listText then
		guide:SetText(guide.listText)
	end
end

function Zoom.Redraw(panel, dungeon)
	local page = panel.detail
	Fill(panel, dungeon)
	page:Show()
	if not page.moving then page:SetAlpha(1) panel.questsView:Hide() end
end

-- A tile clicked: the step cross-fades in place (90 out / 160 in).
function Zoom.ChooseStep(panel, key)
	local page = panel.detail
	if not key or (page.chosen and key == page.chosen.key) then return end
	local dungeon = not S.attune and S.selected and G.All()[S.selected] or nil
	if not dungeon and not S.attune then return end
	S.zoomStep = key
	if A.Quiet() then Fill(panel, dungeon) return end
	local filled = false
	A.Timeline(page, "step", 0.25, function(seconds, last)
		if last then seconds = 1 end
		if (seconds >= 0.09 or last) and not filled then
			filled = true
			Fill(panel, dungeon)
		end
		local a = filled and A.EaseOut(A.Part(seconds, 0.09, 0.16)) or (1 - A.Part(seconds, 0, 0.09))
		page.step:SetAlpha(a)
		if page.tip then page.tip:SetAlpha(a) end
		page.box:SetAlpha(a)
		if page.map then page.map:SetAlpha(a) end
	end, function()
		page.step:SetAlpha(1)
		if page.tip then page.tip:SetAlpha(1) end
		page.box:SetAlpha(1)
		if page.map then page.map:SetAlpha(1) end
	end)
end

-- The chain page's button (Zoom.ChainButton): "Pick up quest" / "Do pre-quests" walk this one quest as Guide all
-- quests does; "Stop guiding" ends that; "Guide me" (in your log, or an attunement page) points the arrow at the action
-- you are on (the giver, the target, the entrance, who takes it back).
function Zoom.Guide(panel)
	local page = panel.detail
	if not (page and page.current) then return false end
	local dungeon = not S.attune and S.selected and G.All()[S.selected] or nil
	local _, _, how = Zoom.ChainButton(panel)
	if how == "stop" then
		G.StopPlan()
		if ns.Nav.Clear then ns.Nav.Clear() end
		Zoom.GuideText(panel)
		return true
	end
	if how == "walk" and dungeon then
		G.StartPlan(dungeon, page.current.key)
		if G.WatchCaves then G.WatchCaves() end
		Zoom.GuideText(panel)
		return G.ActivePlan() == dungeon.key
	end
	local plan = Chains().Actions(page.current, page.steps, dungeon)
	local place = PlaceFrom(plan.acts, plan.next or 1, page.current, dungeon)
	if place and ns.Nav and ns.Nav.SetTarget then
		ns.Nav.SetTarget(place)
		return true
	end
	return false
end

-- What the page drew, for the harness and /spookie lfgprobe.
function Zoom.Facts(panel)
	local page = panel and panel.detail
	if not (page and page.steps) then return nil end
	return { steps = #page.steps, current = page.current and page.current.n, chosen = page.chosen and page.chosen.n,
		action = page.shownAct and page.shownAct.text }
end
