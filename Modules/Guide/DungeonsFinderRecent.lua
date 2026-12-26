-- The tree's special pages (wave 5, docs/mockups/wave5.html sections 6 and 9, wave5/spec.html "Recent runs" and
-- "Raids / closed"), in both Dungeon quests and Dungeon loot, in the right column under the banner:
--   * Recent runs (the first tree row): your last kills and drops in every dungeon side by side (ns.DungeonRuns.Recent):
--     two columns 352 / 346 at 6 / 362 from y 102, Who-list small buttons 38 high, 41 apart, under "Kills (N)" and
--     "Drops (N)" with a rule; a kill: the boss's round portrait, its name, "wing · date · fight" and a Record chip; a
--     drop: the item, its boss and date, who won it right-aligned (You in GREEN, else the class colour), everyone's
--     roll in its tooltip. A kill opens that boss's Kills in Dungeon loot; a drop its boss's loot (shift-click links it).
--   * a raid in Dungeon quests (the Raids group, Data/RaidPlans.lua; Dungeon loot shows its loot instead): Legacy's card
--     bar with the Dungeon atlas (grey), the opening date and a line under it; "Bosses (N)" with a rule; the bosses in
--     their order as numbered rows (the quest POI number), two columns.
-- Motion: a page chosen comes in with the panel's rise (alpha + 4 units, 30 ms apart, 8 at most); redraws in place.

local _, ns = ...

local Pages = {}
ns.DungeonFinderRecent = Pages

local K = ns.DungeonFinderKit
local A = K.A
local Font = A.Font
local Guard = ns.Guard("dungeon recent runs")

local P = {
	Y = 80, HEAD_Y = 82, ROWS_Y = 102, KILL_X = 6, KILL_W = 352, DROP_X = 362, DROP_W = 346, WINNER_MIN = 30, WINNER_MAX = 150, ROW_H = 38, ROW_STEP = 41,
	SCROLL_X = 4, SCROLL_W = 710, SCROLL_H = 416,
	CARD_X = 4, CARD_Y = 80, CARD_W = 722, CARD_H = 44, BOSSES_Y = 136, BOSS_ROWS_Y = 158, BOSS_W = 352, BOSS_H = 30,
	BOSS_STEP = 34, BOSS_COL = 360,
}
Pages.P = P

local function Runs() return ns.DungeonRuns end

--------------------------------------------------------------------------------
-- The banner of a special page
--------------------------------------------------------------------------------

-- { key, name, line } for DungeonsFinder.lua's DrawBanner.
function Pages.Banner(special)
	if special == "recent" then
		local recent = Runs() and Runs().Recent() or { killCount = 0, dropCount = 0 }
		local who = ns.PlayerFirstName and ns.PlayerFirstName() or UnitName("player") or "You"
		local line = who .. "  ·  " .. ("%d %s, %d %s"):format(recent.killCount, recent.killCount == 1 and "kill" or "kills",
			recent.dropCount, recent.dropCount == 1 and "drop" or "drops")
		if recent.since then line = line .. " since " .. (K.DayText(recent.since)) end
		return { key = "special:recent", name = "Recent runs", line = line }
	end
	local key = type(special) == "string" and special:match("^raid:(.+)$")
	local plan = key and K.RaidPlan(key)
	if plan then
		return { key = "special:" .. special, name = plan.name, line = plan.size and ("Raid, %d players"):format(plan.size) or "Raid" }
	end
	return { key = "special:none", name = "", line = "" }
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function ColumnHead(parent, x, width)
	local head = CreateFrame("Frame", nil, parent)
	head:SetPoint("TOPLEFT", x, -P.HEAD_Y)
	head:SetSize(width, 18)
	head.label = Font(head, "ARTWORK", "GameFontNormal", 12)
	head.label:SetPoint("TOPLEFT", 2, 0)
	head.count = Font(head, "ARTWORK", "GameFontDisableSmall", 11)
	head.count:SetPoint("TOPLEFT", head.label, "TOPRIGHT", 6, -1)
	head.rule = A.Rule(head, "ARTWORK", 7)
	head.width = width
	return head
end

local function LayoutHead(head, label, count)
	head.label:SetText(label)
	head.count:SetText(("(%d)"):format(count))
	local x = 2 + A.TextWidth(head.label) + 6 + A.TextWidth(head.count) + 8
	head.rule:ClearAllPoints()
	head.rule:SetPoint("TOPLEFT", x, -3)
	head.rule:SetWidth(math.max(10, head.width - x - 4))
end

local function Row(parent, width)
	local row = CreateFrame("Button", nil, parent)
	row:SetSize(width, P.ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row.art = A.Sliced(row, "BACKGROUND", 0, "row")
	row.hover = A.Sliced(row, "BACKGROUND", 1, "rowHover")
	row.hover:SetAlpha(0)
	row:SetScript("OnLeave", function(self)
		A.HoverFade(self, self.hover, false)
		A.HideTip(self)
	end)
	return row
end

-- Dungeon loot on a boss: its dungeon, its wing, the list's face (Kills for a kill).
local function GoToBoss(panel, key, npc, sub)
	local Loot = ns.DungeonLoot
	if Loot and K.LootOn() then
		K.S.special = nil
		Loot.OpenOn(panel.finder, key, npc, "loot", sub)
	end
end

local function KillEnter(row)
	A.HoverFade(row, row.hover, true)
	local kill = row.kill
	if not kill then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(kill.name or "?", 1, 0.82, 0)
	local day, time = K.DayText(kill.at)
	GameTooltip:AddLine(("%s, %s  ·  fight %s"):format(day, time, Runs().FightText(kill.fight)), 1, 1, 1)
	if kill.newRecord then GameTooltip:AddLine("A new record", A.GREEN[1], A.GREEN[2], A.GREEN[3]) end
	GameTooltip:AddLine("Click: its kills in Dungeon loot", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

local function DropEnter(row)
	A.HoverFade(row, row.hover, true)
	local drop = row.drop
	if not drop then return end
	local Boss = ns.DungeonFinderBoss
	GameTooltip:SetOwner(row, "ANCHOR_BOTTOMLEFT")
	local facts = A.ItemFacts(drop.itemID) or {}
	GameTooltip:SetText(facts.name or "?", A.QualityColor(facts.quality))
	if drop.winner then
		local r, g, b = 1, 1, 1
		if Boss then r, g, b = Boss.ClassRGB(drop.winner.class) end
		if drop.winner.self then r, g, b = A.GREEN[1], A.GREEN[2], A.GREEN[3] end
		GameTooltip:AddLine("Won by " .. A.Hex(r, g, b) .. (drop.winner.self and "you" or drop.winner.name) .. "|r", 1, 1, 1)
	end
	if #drop.rolls > 0 then
		GameTooltip:AddLine(" ")
		local words = { need = "Need", greed = "Greed", transmog = "Transmog", pass = "Pass", none = "-" }
		for _, roll in ipairs(drop.rolls) do
			local r, g, b = 1, 1, 1
			if Boss then r, g, b = Boss.ClassRGB(roll.class) end
			local need = roll.state == "need"
			GameTooltip:AddDoubleLine(roll.name, (words[roll.state or ""] or "") .. (roll.roll and (" " .. roll.roll) or ""), r, g, b,
				need and 1 or 0.62, need and 1 or 0.62, need and 1 or 0.62)
		end
	end
	local day, time = K.DayText(drop.at)
	GameTooltip:AddLine(("%s%s, %s"):format(drop.boss and (drop.boss .. "  ·  ") or "", day, time), 0.62, 0.62, 0.62)
	GameTooltip:AddLine("Click: its boss in Dungeon loot; shift-click: link it", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

local function NewKillRow(page, panel)
	local row = Row(page.child, P.KILL_W)
	row.disc = A.Solid(row, "BORDER", 0.05, 0.04, 0.03, 1)
	row.disc:SetSize(28, 28)
	row.disc:SetPoint("TOPLEFT", 7, -5)
	row.portrait = row:CreateTexture(nil, "ARTWORK")
	row.portrait:SetSize(28, 28)
	row.portrait:SetPoint("TOPLEFT", 7, -5)
	row.mask = row:CreateMaskTexture()
	row.mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	row.mask:SetAllPoints(row.portrait)
	row.portrait:AddMaskTexture(row.mask)
	row.disc:AddMaskTexture(row.mask)
	row.ring = A.Texture(row, "OVERLAY", "guideRing")
	row.ring:SetSize(36, 36)
	row.ring:SetPoint("CENTER", row.portrait, "CENTER", 0, 0)
	row.name = Font(row, "ARTWORK", "GameFontHighlight", 12)
	row.name:SetPoint("TOPLEFT", 42, -6)
	row.name:SetWidth(P.KILL_W - 52)
	row.line = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.line:SetPoint("TOPLEFT", 42, -22)
	row.chip = CreateFrame("Frame", nil, row)
	row.chip:SetSize(50, 14)
	row.chip.bg = A.Solid(row.chip, "BACKGROUND", A.GREEN[1], A.GREEN[2], A.GREEN[3], 0.15)
	row.chip.bg:SetAllPoints()
	row.chip.text = Font(row.chip, "ARTWORK", "GameFontHighlightSmall", 10)
	row.chip.text:SetPoint("CENTER")
	row.chip.text:SetTextColor(0.5, 0.86, 0.5)
	row.chip:Hide()
	row:SetScript("OnEnter", KillEnter)
	row:SetScript("OnClick", Guard(function(self) if self.kill then GoToBoss(panel, self.kill.key, self.kill.npc, "kills") end end))
	row:Hide()
	return row
end

local function NewDropRow(page, panel)
	local row = Row(page.child, P.DROP_W)
	row.slot = A.ItemSlot(row, 30)
	row.slot:SetPoint("TOPLEFT", 5, -4)
	row.slot:EnableMouse(false)
	row.name = Font(row, "ARTWORK", "GameFontNormal", 12)
	row.name:SetPoint("TOPLEFT", 42, -6)
	row.name:SetWidth(P.DROP_W - 122)
	row.name.cutWithTip = true -- the item, its boss and the day are all in the row's tooltip
	row.line = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.line:SetPoint("TOPLEFT", 42, -22)
	row.line:SetWidth(P.DROP_W - 122)
	row.line.cutWithTip = true
	row.winner = Font(row, "ARTWORK", "GameFontHighlight", 12)
	row.winner:SetPoint("TOPLEFT", P.DROP_W - 76, -13)
	row.winner:SetWidth(66)
	row.winner:SetJustifyH("RIGHT")
	row:SetScript("OnEnter", DropEnter)
	row:SetScript("OnClick", Guard(function(self)
		local drop = self.drop
		if not drop then return end
		if type(drop.item) == "string" and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
			ChatEdit_InsertLink(drop.item)
			return
		end
		if drop.key and drop.npc then GoToBoss(panel, drop.key, drop.npc, "loot") end
	end))
	row:Hide()
	return row
end

local function NewBossRow(page)
	local row = CreateFrame("Frame", nil, page.raid)
	row:SetSize(P.BOSS_W, P.BOSS_H)
	row.art = A.Sliced(row, "BACKGROUND", 0, "row")
	row.poi = A.Texture(row, "ARTWORK", "poi")
	row.poi:SetSize(20, 20)
	row.poi:SetPoint("TOPLEFT", 6, -5)
	row.number = Font(row, "OVERLAY", "GameFontHighlightSmall", 11)
	row.number:SetPoint("CENTER", row.poi, "CENTER", 0, 0)
	row.number:SetJustifyH("CENTER")
	row.name = Font(row, "ARTWORK", "GameFontHighlight", 12)
	row.name:SetPoint("TOPLEFT", 34, -9)
	row.name:SetWidth(P.BOSS_W - 44)
	A.Color(row.name, A.HI)
	row:Hide()
	return row
end

-- The page frame over the right column under the banner (built once per panel).
local function Build(panel)
	local page = CreateFrame("Frame", nil, panel.col)
	page:SetAllPoints(panel.col)
	page:SetSize(K.L.RIGHT_W, K.L.RIGHT_H)
	-- Recent runs.
	local recent = CreateFrame("Frame", nil, page)
	recent:SetAllPoints()
	recent:SetSize(K.L.RIGHT_W, K.L.RIGHT_H)
	page.recent = recent
	page.killHead = ColumnHead(recent, P.KILL_X, P.KILL_W)
	page.dropHead = ColumnHead(recent, P.DROP_X, P.DROP_W)
	page.scroll, page.child = K.Scroll(recent, P.SCROLL_X, P.ROWS_Y, P.SCROLL_W, P.SCROLL_H, 14, 22)
	page.killRows, page.dropRows = {}, {}
	page.empty = Font(page.child, "ARTWORK", "GameFontDisable", 12)
	page.empty:SetPoint("TOPLEFT", 4, -10)
	page.empty:SetWidth(P.SCROLL_W - 20)
	page.empty:SetWordWrap(true)
	page.empty:Hide()
	-- A raid.
	local raid = CreateFrame("Frame", nil, page)
	raid:SetAllPoints()
	raid:SetSize(K.L.RIGHT_W, K.L.RIGHT_H)
	page.raid = raid
	local card = CreateFrame("Frame", nil, raid)
	card:SetPoint("TOPLEFT", P.CARD_X, -P.CARD_Y)
	card:SetSize(P.CARD_W, P.CARD_H)
	card:EnableMouse(true)
	card.art = A.Sliced(card, "BACKGROUND", 0, "strip")
	card.mark = A.Texture(card, "ARTWORK", "dungeon")
	card.mark:SetSize(32, 32)
	card.mark:SetPoint("TOPLEFT", 8, -6)
	card.mark:SetDesaturated(true)
	card.date = Font(card, "ARTWORK", "GameFontNormal", 13)
	card.date:SetPoint("TOPLEFT", 48, -8)
	card.date:SetWidth(P.CARD_W - 60)
	card.sub = Font(card, "ARTWORK", "GameFontHighlightSmall", 11)
	card.sub:SetPoint("TOPLEFT", 48, -26)
	card.sub:SetWidth(P.CARD_W - 60)
	A.Color(card.sub, A.HI)
	card:SetScript("OnEnter", function(self)
		if not self.note then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(self.date:GetText() or "", 1, 0.82, 0)
		GameTooltip:AddLine(self.note, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	card:SetScript("OnLeave", A.HideTip)
	page.card = card
	page.bossHead = CreateFrame("Frame", nil, raid)
	page.bossHead:SetPoint("TOPLEFT", 6, -P.BOSSES_Y)
	page.bossHead:SetSize(P.CARD_W - 6, 18)
	page.bossHead.label = Font(page.bossHead, "ARTWORK", "GameFontNormal", 12)
	page.bossHead.label:SetPoint("TOPLEFT", 0, 0)
	page.bossHead.label:SetText("Bosses")
	page.bossHead.count = Font(page.bossHead, "ARTWORK", "GameFontDisableSmall", 11)
	page.bossHead.count:SetPoint("TOPLEFT", page.bossHead.label, "TOPRIGHT", 6, -1)
	page.bossHead.rule = A.Rule(page.bossHead, "ARTWORK", 7)
	page.bossRows = {}
	page.bossNone = Font(raid, "ARTWORK", "GameFontDisable", 12)
	page.bossNone:SetPoint("TOPLEFT", 8, -(P.BOSS_ROWS_Y + 4))
	page.bossNone:SetWidth(P.CARD_W - 20)
	page.bossNone:Hide()
	page:Hide()
	panel.specialPage = page
	return page
end

local function Ensure(panel)
	return panel.specialPage or Build(panel)
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function DrawRecent(panel, page)
	page.recent:Show()
	page.raid:Hide()
	local data = Runs() and Runs().Recent() or { kills = {}, drops = {}, killCount = 0, dropCount = 0 }
	LayoutHead(page.killHead, "Kills", data.killCount)
	LayoutHead(page.dropHead, "Drops", data.dropCount)
	local order = {}
	local y = 0
	for i, kill in ipairs(data.kills) do
		local row = page.killRows[i] or NewKillRow(page, panel)
		page.killRows[i] = row
		row.kill = kill
		local boss = Runs().Boss(kill.npc)
		local display = boss and (boss.display or A.CreatureDisplay(boss.id))
		if row.display ~= (display or 0) then
			row.display = display or 0 -- (0: none known - drawn once too, not left an empty ring)
			row.portrait:SetTexture(nil)
			if not (display and SetPortraitTextureFromCreatureDisplayID and pcall(SetPortraitTextureFromCreatureDisplayID, row.portrait, display)) then
				-- (no model known: Blizzard's elite mark, as the boss list has it)
				if not (A.ART.bossMark and A.Set(row.portrait, "bossMark")) then row.portrait:SetTexture(A.UNKNOWN_ICON) end
			end
		end
		row.name:SetText(kill.name or "?")
		local where = kill.wing
		if not where then
			for _, d in ipairs(K.G.All()) do if d.key == kill.key then where = d.name end end
			local raid = not where and ns.DungeonLoot and ns.DungeonLoot.Raid(kill.key)
			if raid then where = raid.name end
		end
		row.line:SetText(("%s  ·  %s  ·  %s"):format(where or "?", (K.DayText(kill.at)), Runs().FightText(kill.fight)))
		local lineW = math.min(A.TextWidth(row.line), P.KILL_W - 52)
		row.line:SetWidth(lineW)
		local chip = kill.newRecord and "New record" or (kill.record and "Record") or nil
		row.chip:SetShown(chip ~= nil)
		if chip then
			row.chip.text:SetText(chip)
			local w = A.TextWidth(row.chip.text) + 8
			if 42 + lineW + 6 + w > P.KILL_W - 6 then
				lineW = math.max(20, P.KILL_W - 6 - w - 6 - 42)
				row.line:SetWidth(lineW)
			end
			row.chip:SetSize(w, 14)
			row.chip:SetWidth(w)
			row.chip:ClearAllPoints()
			row.chip:SetPoint("TOPLEFT", 42 + lineW + 6, -21)
		end
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", P.KILL_X - P.SCROLL_X, -((i - 1) * P.ROW_STEP))
		row.x, row.y = P.KILL_X - P.SCROLL_X, (i - 1) * P.ROW_STEP
		row:SetAlpha(1)
		row:Show()
		order[#order + 1] = row
		y = math.max(y, (i - 1) * P.ROW_STEP + P.ROW_H)
	end
	for i = #data.kills + 1, #page.killRows do page.killRows[i]:Hide() end
	for i, drop in ipairs(data.drops) do
		local row = page.dropRows[i] or NewDropRow(page, panel)
		page.dropRows[i] = row
		row.drop = drop
		local facts = A.ItemFacts(drop.itemID) or {}
		A.SetSlotItem(row.slot, drop.itemID, facts.icon, facts.quality, nil, not facts.loaded and not facts.icon)
		row.name:SetText(facts.name or (type(drop.item) == "string" and drop.item:match("%[(.-)%]")) or "?")
		row.name:SetTextColor(A.QualityColor(facts.quality))
		row.line:SetText(("%s  ·  %s"):format(drop.boss or "?", (K.DayText(drop.at))))
		local winner = drop.winner
		if winner then
			row.winner:SetText(winner.self and "You" or winner.name)
			if winner.self then
				A.Color(row.winner, A.GREEN)
			else
				local Boss = ns.DungeonFinderBoss
				local r, g, b = 1, 1, 1
				if Boss then r, g, b = Boss.ClassRGB(winner.class) end
				row.winner:SetTextColor(r, g, b)
			end
		else
			row.winner:SetText(drop.allPassed and "Passed" or "")
			A.Color(row.winner, A.GREY)
		end
		-- The winner's name whole (report 20261223-171211: "..." in a 66 wide box); the item's two lines
		-- take what is left (they cut with a tooltip).
		row.winner:SetWidth(0)
		local winnerW = math.min(P.WINNER_MAX, math.max(P.WINNER_MIN, math.ceil(row.winner:GetStringWidth() or 0) + 2))
		row.winner:SetWidth(winnerW)
		row.winner:ClearAllPoints()
		row.winner:SetPoint("TOPLEFT", P.DROP_W - 10 - winnerW, -13)
		row.name:SetWidth(P.DROP_W - 42 - 10 - winnerW - 8)
		row.line:SetWidth(P.DROP_W - 42 - 10 - winnerW - 8)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", P.DROP_X - P.SCROLL_X, -((i - 1) * P.ROW_STEP))
		row.x, row.y = P.DROP_X - P.SCROLL_X, (i - 1) * P.ROW_STEP
		row:SetAlpha(1)
		row:Show()
		order[#order + 1] = row
		y = math.max(y, (i - 1) * P.ROW_STEP + P.ROW_H)
	end
	for i = #data.drops + 1, #page.dropRows do page.dropRows[i]:Hide() end
	local none = #data.kills == 0 and #data.drops == 0
	page.empty:SetShown(none)
	if none then
		page.empty:SetText("No kills yet. Bosses you kill inside a dungeon show here, with the group and the rolls.")
		y = 40
	end
	page.scroll:SetContentHeight(y)
	page.order = order
	page.kind = "recent"
end

-- The raid page; page = { date (the card's first line), dateOff (DISABLED: not open), sub, note (tooltip), bosses =
-- { names } } - Pages.DrawRaid for Data/RaidPlans.lua.
local function DrawBossPage(panel, page, info)
	page.recent:Hide()
	page.raid:Show()
	local card = page.card
	card.date:SetText(info.date)
	if info.dateOff then A.Color(card.date, A.GREY) else A.Color(card.date, A.GOLD) end
	card.sub:SetText(info.sub or "")
	card.note = info.note
	page.bossHead.count:SetText(("(%d)"):format(#info.bosses))
	local x = A.TextWidth(page.bossHead.label) + 6 + A.TextWidth(page.bossHead.count) + 8
	page.bossHead.rule:ClearAllPoints()
	page.bossHead.rule:SetPoint("TOPLEFT", x, -3)
	page.bossHead.rule:SetWidth(math.max(10, P.CARD_W - 12 - x))
	local order = { card, page.bossHead }
	card.x, card.y = P.CARD_X, P.CARD_Y
	page.bossHead.x, page.bossHead.y = 6, P.BOSSES_Y
	for i, name in ipairs(info.bosses) do
		local row = page.bossRows[i] or NewBossRow(page)
		page.bossRows[i] = row
		row.number:SetText(tostring(i))
		row.name:SetText(name)
		local col, line = (i - 1) % 2, math.floor((i - 1) / 2)
		row.x, row.y = 6 + col * P.BOSS_COL, P.BOSS_ROWS_Y + line * P.BOSS_STEP
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", row.x, -row.y)
		row:SetAlpha(1)
		row:Show()
		order[#order + 1] = row
	end
	for i = #info.bosses + 1, #page.bossRows do page.bossRows[i]:Hide() end
	page.bossNone:SetShown(#info.bosses == 0)
	page.bossNone:SetText(info.none or "")
	page.order = order
end

function Pages.DrawRaid(panel, key)
	local page = Ensure(panel)
	local plan = K.RaidPlan(key)
	if not plan then return end
	local _, long = K.RaidDate(plan)
	local opened = K.RaidOpened(plan)
	local bosses = {}
	for _, boss in ipairs(plan.bosses or {}) do bosses[#bosses + 1] = boss.name or "?" end
	DrawBossPage(panel, page, {
		date = long and ((opened and "Open since " or "Opens ") .. long) or "Opening date not announced",
		dateOff = long == nil,
		sub = long and "Its loot is in Dungeon loot" or "Not in Blizzard's announcement yet",
		note = plan.dateNote or (plan.dateSource and ("Source: " .. plan.dateSource)) or nil,
		bosses = bosses,
		none = "Its bosses are not known yet.",
	})
	page.kind = "raid:" .. key
end

-- A special page of the tree: "recent" or "raid:<key>".
function Pages.Draw(panel, special)
	local page = Ensure(panel)
	page:Show()
	if special == "recent" then
		DrawRecent(panel, page)
	else
		local key = type(special) == "string" and special:match("^raid:(.+)$")
		if key then Pages.DrawRaid(panel, key) end
	end
end

-- The page's content comes in (a special row chosen): alpha with a 4-unit rise, 30 ms apart (8 at most).
function Pages.In(panel)
	local page = panel.specialPage
	if not (page and page:IsShown() and page.order) then return end
	K.ContentIn(page.order, 0)
end

function Pages.Hide(panel)
	local page = panel and panel.specialPage
	if page then page:Hide() end
end

function Pages.Frame(panel) return panel and panel.specialPage or nil end
