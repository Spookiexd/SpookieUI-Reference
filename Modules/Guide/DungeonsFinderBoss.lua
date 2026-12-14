-- Dungeon loot's list column, its other two faces (wave 5, docs/mockups/wave5.html sections 2-4, wave5/spec.html
-- "Abilities" and "Kills"): the boss stays chosen, its model and the Wowhead comment stay put; under the header
-- "Loot · Abilities · Kills" (DungeonLoot.lua) the list shows
--   * Abilities (redesigned 2026-10-11, report 044525: "no text fits here" - the tip and every description ended in
--     "..."): our own fight tip on Legacy's card bar (Data/FightTips.lua - never on parchment: parchment is a Wowhead
--     comment, the dark bar is ours), its whole text wrapped and its credit under it; a hairline; then each ability as
--     a card in the Adventure Guide's manner on the Who list's small button (both bars nine-sliced, as tall as their
--     text, 6 apart): the icon (36), the name in gold, a tag line (cast time, range), the whole description - names,
--     icons and text from the client by spell ID (C_Spell; Data/BossAbilities.lua holds IDs only). (Until 0.99.98 an
--     ability seen only in the Classic data was greyed with a "Not seen" chip; Classic's data now stands until
--     something disproves it, so every ability reads the same.) Shift-click links it
--     in chat; the hint says so under the last card. Nothing is cut: the list scrolls.
--   * Kills (ns.DungeonRuns.Kills): a summary on the card bar (how often, the best time and when, the first kill, this
--     run done or not), then the last 10 kills (362 x 38, 41 apart): date and time, the fight's length (GREEN when it
--     holds the record, a "Record" / "New record" chip), who was there, the drops right-aligned (their tooltip: who won
--     and everyone's roll). A rare: "Kills of rares cannot be counted inside a dungeon." (their kills are secret).
-- Rows live in Dungeon loot's own scroll child; DungeonLoot.lua's Draw calls Boss.Draw / Boss.Hide and Boss.Counts.

local _, ns = ...

local Boss = {}
ns.DungeonFinderBoss = Boss

local K = ns.DungeonFinderKit
local A = K.A
local Font = A.Font
local Guard = ns.Guard("dungeon loot abilities")

local B = {
	W = 352, GAP = 6, X = { 6, 362 },
	-- Abilities (2026-10-11 redesign, report 044525 "no text fits here"): every text whole and wrapped, the cards as tall
	-- as their text. The tip: "Tip" at PAD, 9; its text from TIP_TEXT_Y, TIP_TEXT_W wide; the credit CREDIT_GAP under
	-- it; TIP_BOTTOM below; at least TIP_H. Then a hairline, then the ability cards: icon 36 at 8, 8; name, the tag line
	-- (cast time, range) and the description from TEXT_X, TEXT_W wide; CARD_GAP apart. The hint last.
	TIP_H = 46, PAD = 12, TIP_TEXT_Y = 28, TIP_TEXT_W = 328, CREDIT_GAP = 6, TIP_BOTTOM = 10, RULE_GAP = 8,
	ICON = 36, ICON_X = 8, ICON_Y = 8, TEXT_X = 54, TEXT_W = 288, NAME_Y = 9, TAG_GAP = 3, TAG_H = 13, DESC_GAP = 6,
	CARD_BOTTOM = 10, CARD_MIN_H = 52, CARD_GAP = 6, HINT_GAP = 8, HINT_H = 24,
	SUM_H = 44, KILL_H = 38, KILL_STEP = 41, DROP = 28,
}
Boss.B = B

local IsPlain = ns.IsPlain

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

-- An npc's abilities: { { id } } in Wowhead's order (Data/BossAbilities.lua).
function Boss.Spells(npc)
	local data = ns.Data.BossAbilities
	local list = type(data) == "table" and npc and data[npc]
	local out = {}
	if type(list) ~= "table" then return out end
	-- One spell of a name (report 20261214-040642: "..." - Odo casts three spell ids of that name). A spell
	-- whose name the client has not sent yet is shown until it has.
	local seen = {}
	for _, id in ipairs(list) do
		if type(id) == "number" then
			local name = ns.Plain(ns.Call(C_Spell.GetSpellName, id), "string")
			if not name or name == "" or not seen[name] then out[#out + 1] = { id = id } end
			if name and name ~= "" then seen[name] = true end
		end
	end
	return out
end

-- Our fight tip for a boss or rare (by npc id, else by name), or nil.
function Boss.Tip(rec)
	local tips = ns.Data.FightTips
	if type(tips) ~= "table" or type(rec) ~= "table" then return nil end
	local entry = (rec.id and tips[rec.id]) or (rec.name and tips[rec.name])
	if type(entry) == "table" and type(entry.tip) == "string" and entry.tip ~= "" then return entry end
	return nil
end

-- What the client says of a spell: name, icon, cast text, description; loaded = false while it still fetches it
-- (SPELL_DATA_LOAD_RESULT redraws then; listened to only while a spell is waited for, Task 27).
local waiting = {}
local spellEvents = CreateFrame("Frame")
function Boss.SpellFacts(id)
	local facts = { id = id, loaded = true }
	local ok, info = pcall(C_Spell.GetSpellInfo, id)
	if ok and type(info) == "table" and IsPlain(info.name) then
		facts.name, facts.icon = info.name, info.iconID
		local cast = IsPlain(info.castTime) and tonumber(info.castTime) or nil
		if cast then
			if cast <= 0 then
				facts.cast = type(SPELL_CAST_TIME_INSTANT) == "string" and SPELL_CAST_TIME_INSTANT or "Instant"
			else
				local format = type(SPELL_CAST_TIME_SEC) == "string" and SPELL_CAST_TIME_SEC or "%.2g sec cast"
				local okFormat, text = pcall(string.format, format, cast / 1000)
				facts.cast = okFormat and text or ("%.1f sec cast"):format(cast / 1000)
			end
		end
		-- Its reach: "Melee range" up to 5 yards, else "30 yd range"; none for a spell on the caster (0).
		local reach = IsPlain(info.maxRange) and tonumber(info.maxRange) or nil
		if reach and reach > 0 then
			facts.range = reach <= 5 and "Melee range" or ("%d yd range"):format(math.floor(reach + 0.5))
		end
	end
	if not facts.icon and C_Spell.GetSpellTexture then
		local okIcon, icon = pcall(C_Spell.GetSpellTexture, id)
		if okIcon and IsPlain(icon) then facts.icon = icon end
	end
	local okDesc, desc = pcall(C_Spell.GetSpellDescription, id)
	facts.desc = okDesc and IsPlain(desc) and type(desc) == "string" and desc:gsub("[\r\n]+", " ") or ""
	if not facts.name or facts.desc == "" then
		local cached = C_Spell.IsSpellDataCached and select(2, pcall(C_Spell.IsSpellDataCached, id))
		if cached ~= true and C_Spell.RequestLoadSpellData then
			waiting[id] = true
			if C_EventUtils.IsEventValid("SPELL_DATA_LOAD_RESULT") then spellEvents:RegisterEvent("SPELL_DATA_LOAD_RESULT") end
			pcall(C_Spell.RequestLoadSpellData, id)
			facts.loaded = false
		end
	end
	facts.name = facts.name or ("Spell " .. id)
	return facts
end

-- A class token's colour (r, g, b), white when not known.
local function ClassRGB(class) return ns.ClassColor(class, 1, 1, 1) end
Boss.ClassRGB = ClassRGB

local ROLL_WORD = { need = "Need", greed = "Greed", transmog = "Transmog", pass = "Pass", none = "-" }

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function Card(parent, height)
	local card = CreateFrame("Button", nil, parent)
	card:SetSize(B.W, height)
	card.art = A.Sliced(card, "BACKGROUND", 0, "strip")
	return card
end

local function SmallRow(parent, height)
	local row = CreateFrame("Button", nil, parent)
	row:SetSize(B.W, height)
	row.art = A.Sliced(row, "BACKGROUND", 0, "row")
	row.hover = A.Sliced(row, "BACKGROUND", 1, "rowHover")
	row.hover:SetAlpha(0)
	return row
end

-- Nine-slicing for a card that grows with its text: a bar atlas (strip, row) cut in 3 x 3, the corners at their native
-- size (Art.CAP's caps across, capH down), the edges stretched one way, the middle both - so a three-line tip keeps the
-- bar's thin edges instead of stretching them. A flat fallback is one piece. The object answers SetAlpha / SetShown
-- like Art.Slice3's; .source is what the chain drew with (the harness and /spookie selftest read it).
local Nine = {}
Nine.__index = Nine
function Nine:SetAlpha(a) for _, t in ipairs(self) do t:SetAlpha(a) end self.alpha = a end
function Nine:GetAlpha() return self.alpha or 1 end
function Nine:SetShown(on) for _, t in ipairs(self) do t:SetShown(on) end end
function Nine:Show() self:SetShown(true) end
function Nine:Hide() self:SetShown(false) end
function Nine:IsShown() return self[1]:IsShown() end

local SIDE_X = { { "LEFT", 0, "LEFT", 1 }, { "LEFT", 1, "RIGHT", -1 }, { "RIGHT", -1, "RIGHT", 0 } }
local SIDE_Y = { { "TOP", 0, "TOP", -1 }, { "TOP", -1, "BOTTOM", 1 }, { "BOTTOM", 1, "BOTTOM", 0 } }
local function Sliced9(owner, piece, capH, capFracH)
	local cap = A.CAP[piece] or { 8, 0.1 }
	local capW, capFracW = cap[1], cap[2]
	local s = setmetatable({}, Nine)
	local fx = { { 0, capFracW }, { capFracW, 1 - capFracW }, { 1 - capFracW, 1 } }
	local fy = { { 0, capFracH }, { capFracH, 1 - capFracH }, { 1 - capFracH, 1 } }
	for row = 1, 3 do
		for col = 1, 3 do
			local t = owner:CreateTexture(nil, "BACKGROUND", nil, 0)
			local source = A.Set(t, piece, nil, { fx[col][1], fx[col][2], fy[row][1], fy[row][2] })
			s.source = s.source or source
			local x, y = SIDE_X[col], SIDE_Y[row]
			t:SetPoint("TOPLEFT", owner, y[1] .. x[1], x[2] * capW, y[2] * capH)
			t:SetPoint("BOTTOMRIGHT", owner, y[3] .. x[3], x[4] * capW, y[4] * capH)
			s[#s + 1] = t
		end
	end
	if s.source == "colour" or s.source == "none" then
		-- One flat piece: the other eight go.
		local mid = s[5]
		for i, t in ipairs(s) do if i ~= 5 then t:Hide() end end
		mid:ClearAllPoints()
		mid:SetAllPoints(owner)
		for i = #s, 1, -1 do s[i] = nil end
		s[1] = mid
		s.flat = true
	end
	return s
end

-- A wrapped text's height: what the client measures, at least its lines times the line (a font string not drawn yet
-- can measure 0).
local function TextHeight(fs)
	local ok, h = pcall(fs.GetStringHeight, fs)
	h = ok and type(h) == "number" and h or 0
	local okLines, lines = pcall(fs.GetNumLines, fs)
	local _, size = fs:GetFont()
	local byLines = ((okLines and type(lines) == "number" and lines > 0) and lines or 1) * ((size or 12) + (fs.lineGap or 0))
	return math.ceil(math.max(h, byLines - (fs.lineGap or 0)))
end
Boss.TextHeight = TextHeight

-- A font string that wraps, whole: no line limit, never "...".
local function Paragraph(parent, object, size, width, gap)
	local fs = Font(parent, "ARTWORK", object, size)
	fs:SetWidth(width)
	fs:SetWordWrap(true)
	fs:SetJustifyV("TOP")
	if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
	if gap and fs.SetSpacing then fs:SetSpacing(gap) end
	fs.lineGap = gap or 0
	return fs
end

-- Where a tip comes from, said under it.
local TIP_FROM = {
	comments = "SpookieUI's own tip, summed up from Wowhead Forever comments",
	abilities = "SpookieUI's own tip, from the boss's abilities",
	guide = "SpookieUI's own tip, summed up from Wowhead Forever's dungeon guide",
	dungeon = "SpookieUI's own tip: this boss is not documented yet, so it is about the dungeon",
}
function Boss.TipCredit(tip) return TIP_FROM[tip and tip.source] or TIP_FROM.comments end

-- The tip: our own words on Legacy's card bar (never parchment: parchment is a Wowhead comment). "Tip" in gold, the
-- whole text wrapped under it, the credit in grey under that; as tall as they need.
local function NewTipCard(lp)
	local card = CreateFrame("Frame", nil, lp.child)
	card:SetSize(B.W, B.TIP_H)
	card.art = Sliced9(card, "strip", 10, 10 / 30)
	card.label = Font(card, "ARTWORK", "GameFontNormal", 12)
	card.label:SetPoint("TOPLEFT", B.PAD, -9)
	card.label:SetText("Tip")
	card.text = Paragraph(card, "GameFontHighlight", 12, B.TIP_TEXT_W, 3)
	card.text:SetPoint("TOPLEFT", B.PAD, -B.TIP_TEXT_Y)
	A.Color(card.text, A.HI)
	card.credit = Paragraph(card, "GameFontDisableSmall", 10, B.TIP_TEXT_W, 1)
	card.credit:SetTextColor(0.62, 0.62, 0.62)
	card:Hide()
	return card
end

-- Fills the tip card and returns its height.
local function FillTip(card, tip)
	card.entry = tip
	card.text:SetText(tip.tip)
	card.credit:SetText(Boss.TipCredit(tip))
	local textH = TextHeight(card.text)
	card.credit:ClearAllPoints()
	card.credit:SetPoint("TOPLEFT", B.PAD, -(B.TIP_TEXT_Y + textH + B.CREDIT_GAP))
	local h = math.max(B.TIP_H, B.TIP_TEXT_Y + textH + B.CREDIT_GAP + TextHeight(card.credit) + B.TIP_BOTTOM)
	card:SetHeight(h)
	card:SetSize(B.W, h)
	return h
end

-- A spell's own tooltip on any frame of ours, and its link (the stage under a short list uses both too).
function Boss.SpellTip(owner, spell)
	if not spell then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local ok = pcall(GameTooltip.SetSpellByID, GameTooltip, spell.id)
	if not ok then GameTooltip:SetText(Boss.SpellFacts(spell.id).name, 1, 1, 1) end
	GameTooltip:AddLine("Shift-click: link it in chat", A.GREEN[1], A.GREEN[2], A.GREEN[3])
	GameTooltip:Show()
end
function Boss.SpellLink(spell)
	if not (spell and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink) then return end
	local ok, link = pcall(C_Spell.GetSpellLink, spell.id)
	if ok and IsPlain(link) and link then ChatEdit_InsertLink(link) end
end

local function SpellEnter(row)
	A.HoverFade(row, row.hover, true)
	Boss.SpellTip(row, row.spell)
end

local function SpellLeave(row)
	A.HoverFade(row, row.hover, false)
	A.HideTip(row)
end

-- An ability card (the Who list's small button, nine-sliced to its height), the Adventure Guide's way: the icon on the
-- left, the name in gold, a quiet tag line (cast time, range), then the
-- whole description.
local function NewSpellRow(lp)
	local row = CreateFrame("Button", nil, lp.child)
	row:SetSize(B.W, B.CARD_MIN_H)
	row.art = Sliced9(row, "row", 10, 10 / 33)
	row.hover = A.Solid(row, "BACKGROUND", 1, 0.9, 0.7, 0.06, 2)
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row:RegisterForClicks("LeftButtonUp")
	row.iconBg = A.Solid(row, "BORDER", 0, 0, 0, 1)
	row.iconBg:SetSize(B.ICON + 2, B.ICON + 2)
	row.iconBg:SetPoint("TOPLEFT", B.ICON_X - 1, -(B.ICON_Y - 1))
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(B.ICON, B.ICON)
	row.icon:SetPoint("TOPLEFT", B.ICON_X, -B.ICON_Y)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = Paragraph(row, "GameFontNormal", 13, B.TEXT_W, 1)
	row.name:SetPoint("TOPLEFT", B.TEXT_X, -B.NAME_Y)
	row.name:SetTextColor(1, 0.82, 0)
	-- The tag line (row.cast keeps its name: the self-test reads it).
	row.cast = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.cast:SetTextColor(0.62, 0.62, 0.62)
	row.desc = Paragraph(row, "GameFontHighlightSmall", 12, B.TEXT_W, 3)
	row.desc:SetTextColor(1, 1, 1, 0.82)
	row:SetScript("OnEnter", SpellEnter)
	row:SetScript("OnLeave", SpellLeave)
	row:SetScript("OnClick", Guard(function(self) Boss.SpellLink(self.spell) end))
	row:Hide()
	return row
end

-- Fills an ability card and returns its height.
local function FillSpell(row, spell)
	local facts = Boss.SpellFacts(spell.id)
	row.spell, row.facts = spell, facts
	row.icon:SetTexture(facts.icon or A.UNKNOWN_ICON)
	row.name:SetText(facts.name)
	local y = B.NAME_Y + TextHeight(row.name) + B.TAG_GAP
	-- The tag line: "Instant · 30 yd range".
	local parts = {}
	if facts.cast then parts[#parts + 1] = facts.cast end
	if facts.range then parts[#parts + 1] = facts.range end
	local tag = table.concat(parts, "  \194\183  ")
	row.cast:SetText(tag)
	row.cast:ClearAllPoints()
	row.cast:SetPoint("TOPLEFT", B.TEXT_X, -y)
	row.cast:SetWidth(B.TEXT_W)
	row.cast:SetShown(tag ~= "")
	if tag ~= "" then y = y + B.TAG_H end
	y = y + B.DESC_GAP
	-- The description, whole.
	local desc = facts.loaded and facts.desc or "Loading from the game ..."
	row.desc:SetText(desc)
	row.desc:ClearAllPoints()
	row.desc:SetPoint("TOPLEFT", B.TEXT_X, -y)
	row.desc:SetShown(desc ~= "")
	if desc ~= "" then y = y + TextHeight(row.desc) end
	local h = math.max(B.CARD_MIN_H, y + B.CARD_BOTTOM)
	row:SetHeight(h)
	row:SetSize(B.W, h)
	return h
end

local function KillEnter(row)
	A.HoverFade(row, row.hover, true)
	local kill = row.kill
	if not kill then return end
	local day, time = K.DayText(kill.at)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(("%s, %s"):format(day, time), 1, 1, 1)
	local Runs = ns.DungeonRuns
	GameTooltip:AddLine("Fight " .. (Runs and Runs.FightText(kill.fight) or "-") .. (kill.record and "  ·  your best" or ""),
		kill.record and A.GREEN[1] or 1, kill.record and A.GREEN[2] or 1, kill.record and A.GREEN[3] or 1)
	if #kill.group > 0 then
		GameTooltip:AddLine(" ")
		for _, who in ipairs(kill.group) do
			local r, g, b = ClassRGB(who.class)
			GameTooltip:AddDoubleLine(who.name, who.role and who.role:lower() or "", r, g, b, 0.62, 0.62, 0.62)
		end
	end
	GameTooltip:Show()
end

local function KillLeave(row)
	A.HoverFade(row, row.hover, false)
	A.HideTip(row)
end

-- A drop's tooltip: the item, who won it, everyone's roll, when.
local function DropEnter(slot)
	local drop = slot.drop
	if not drop then return end
	GameTooltip:SetOwner(slot, "ANCHOR_RIGHT")
	local facts = A.ItemFacts(drop.itemID) or {}
	GameTooltip:SetText(facts.name or (type(drop.item) == "string" and drop.item) or ("item " .. tostring(drop.itemID)), A.QualityColor(facts.quality))
	if drop.winner then
		local r, g, b = ClassRGB(drop.winner.class)
		if drop.winner.self then r, g, b = A.GREEN[1], A.GREEN[2], A.GREEN[3] end
		GameTooltip:AddLine("Won by " .. A.Hex(r, g, b) .. (drop.winner.self and "you" or drop.winner.name) .. "|r", 1, 1, 1)
	elseif drop.allPassed then
		GameTooltip:AddLine("Everyone passed", 0.62, 0.62, 0.62)
	end
	if #drop.rolls > 0 then
		GameTooltip:AddLine(" ")
		for _, roll in ipairs(drop.rolls) do
			local r, g, b = ClassRGB(roll.class)
			local word = (ROLL_WORD[roll.state or ""] or "") .. (roll.roll and (" " .. roll.roll) or "")
			local need = roll.state == "need"
			GameTooltip:AddDoubleLine(roll.name, word, r, g, b, need and 1 or 0.62, need and 1 or 0.62, need and 1 or 0.62)
		end
	end
	local day, time = K.DayText(drop.at)
	GameTooltip:AddLine(("%s, %s"):format(day, time), 0.62, 0.62, 0.62)
	GameTooltip:AddLine("Shift-click: link it in chat", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

local function NewKillRow(lp)
	local row = SmallRow(lp.child, B.KILL_H)
	row.when = Font(row, "ARTWORK", "GameFontHighlight", 12)
	row.when:SetPoint("TOPLEFT", 10, -6)
	row.when:SetWidth(200)
	row.fight = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.fight:SetPoint("TOPLEFT", 10, -22)
	row.chip = CreateFrame("Frame", nil, row)
	row.chip:SetSize(50, 14)
	row.chip.bg = A.Solid(row.chip, "BACKGROUND", A.GREEN[1], A.GREEN[2], A.GREEN[3], 0.15)
	row.chip.bg:SetAllPoints()
	row.chip.text = Font(row.chip, "ARTWORK", "GameFontHighlightSmall", 10)
	row.chip.text:SetPoint("CENTER")
	row.chip.text:SetTextColor(0.5, 0.86, 0.5)
	row.chip:Hide()
	row.with = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.drops = {}
	for i = 1, 3 do
		local slot = A.ItemSlot(row, B.DROP)
		slot:SetScript("OnEnter", DropEnter)
		slot:SetScript("OnLeave", A.HideTip)
		slot:SetScript("OnClick", Guard(function(self)
			if self.drop and type(self.drop.item) == "string" and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
				ChatEdit_InsertLink(self.drop.item)
			end
		end))
		slot:Hide()
		row.drops[i] = slot
	end
	row.none = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.none:SetPoint("TOPLEFT", 230, -13)
	row.none:SetWidth(122)
	row.none:SetJustifyH("RIGHT")
	row.none:SetText("No drop seen")
	row:SetScript("OnEnter", KillEnter)
	row:SetScript("OnLeave", KillLeave)
	row:Hide()
	return row
end

local function FillKill(row, kill)
	row.kill = kill
	local Runs = ns.DungeonRuns
	local day, time = K.DayText(kill.at)
	row.when:SetText(("%s|cff9d9d9d  %s|r"):format(day, time))
	row.fight:SetText(Runs.FightText(kill.fight))
	if kill.record then A.Color(row.fight, A.GREEN) else A.Color(row.fight, A.HI) end
	local x = 10 + A.TextWidth(row.fight) + 6
	local chip = kill.newRecord and "New record" or (kill.record and "Record") or nil
	row.chip:SetShown(chip ~= nil)
	if chip then
		row.chip.text:SetText(chip)
		local w = A.TextWidth(row.chip.text) + 8
		row.chip:SetWidth(w)
		row.chip:SetSize(w, 14)
		row.chip:ClearAllPoints()
		row.chip:SetPoint("TOPLEFT", x, -21)
		x = x + w + 6
	end
	-- Who was there (you left out), ending before the drops.
	local me = UnitName and UnitName("player")
	local names = {}
	for _, who in ipairs(kill.group or {}) do
		if who.name ~= me then names[#names + 1] = who.name end
	end
	local drops = kill.drops or {}
	local dropsX = B.W - 10 - math.min(3, #drops) * (B.DROP + 2)
	row.with:SetText(#names > 0 and ("with " .. table.concat(names, ", ")) or "")
	row.with:ClearAllPoints()
	row.with:SetPoint("TOPLEFT", x, -22)
	row.with:SetWidth(math.max(10, (#drops > 0 and dropsX or 230) - 6 - x))
	for i, slot in ipairs(row.drops) do
		local drop = drops[i]
		slot.drop = drop
		slot:SetShown(drop ~= nil)
		if drop then
			local facts = A.ItemFacts(drop.itemID) or {}
			A.SetSlotItem(slot, drop.itemID, facts.icon, facts.quality, nil, not facts.loaded and not facts.icon)
			slot:ClearAllPoints()
			slot:SetPoint("TOPLEFT", B.W - 10 - (math.min(3, #drops) - i + 1) * (B.DROP + 2) + 2, -5)
		end
	end
	row.none:SetText(kill.dropsLost and "Drops not saved" or "No drop seen")
	row.none:SetShown(#drops == 0)
	row.dropsX = dropsX
end

local function Text(lp, text, y)
	local note = lp.bossNote
	if not note then
		note = Font(lp.child, "ARTWORK", "GameFontDisable", 12)
		note:SetWidth(690)
		note:SetWordWrap(true)
		lp.bossNote = note
	end
	note:ClearAllPoints()
	note:SetPoint("TOPLEFT", 12, -(y or 12))
	note:SetText(text)
	note:Show()
	return note
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- Everything of this file in the list away (Loot shows).
function Boss.Hide(panel)
	local lp = panel and panel.loot
	if not lp then return end
	-- Not ipairs over the five: one not built yet (a nil, e.g. no boss with kills seen) ended the loop there, and the
	-- Abilities hint and "No kills yet." stayed up under the Loot rows (2026-10-11 report).
	for _, key in ipairs({ "tipCard", "pageQuote", "killSummary", "bossNote" }) do
		local frame = lp[key]
		if frame then frame:Hide() end
	end
	for _, row in ipairs(lp.spellRows or {}) do row:Hide() end
	for _, row in ipairs(lp.killRows or {}) do row:Hide() end
end

-- The Abilities tab: the Wowhead comment, our fight tip and a card per ability, each into the shorter of two columns
-- and as tall as its text.
local function DrawAbilities(lp, entry)
	local ends = { 0, 0 }
	local function Put(frame, h)
		local column = ends[1] <= ends[2] and 1 or 2
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", B.X[column], -ends[column])
		frame:Show()
		ends[column] = ends[column] + h + B.CARD_GAP
	end
	lp.pageQuote = lp.pageQuote or ns.DungeonLoot.NewQuote(lp.child)
	local quoteH = ns.DungeonLoot.FillQuote(lp.pageQuote, entry.rec, B.W, 30)
	if quoteH > 0 then Put(lp.pageQuote, quoteH) end
	local tip = Boss.Tip(entry.rec)
	lp.tipCard = lp.tipCard or NewTipCard(lp)
	lp.tipCard:SetShown(tip ~= nil)
	if tip then Put(lp.tipCard, FillTip(lp.tipCard, tip)) end
	local spells = Boss.Spells(entry.rec.id)
	lp.spellRows = lp.spellRows or {}
	for i, spell in ipairs(spells) do
		local row = lp.spellRows[i] or NewSpellRow(lp)
		lp.spellRows[i] = row
		row.hover:SetAlpha(0)
		Put(row, FillSpell(row, spell))
	end
	for i = #spells + 1, #lp.spellRows do lp.spellRows[i]:Hide() end
	local y = math.max(ends[1], ends[2])
	if #spells == 0 then
		Text(lp, "No abilities known for this boss yet.", y + 8)
		y = y + 40
	elseif lp.bossNote then
		lp.bossNote:Hide()
	end
	lp.abilitiesShown = #spells
	return y
end

local function DrawKills(lp, entry)
	local Runs = ns.DungeonRuns
	if entry.kind == "rare" then
		Text(lp, "Kills of rares cannot be counted inside a dungeon.")
		return 40
	end
	if not (Runs and K.RunsOpt("killLog")) then
		Text(lp, "Kills are not kept: turn on Kills and loot in Guide > Dungeon runs.")
		return 40
	end
	local kills = entry.rec.id and Runs.Kills(entry.rec.id)
	if not kills or kills.count == 0 then
		Text(lp, "No kills yet.")
		return 40
	end
	if lp.bossNote then lp.bossNote:Hide() end
	-- The summary on the card bar.
	local sum = lp.killSummary
	if not sum then
		sum = Card(lp.child, B.SUM_H)
		sum.title = Font(sum, "ARTWORK", "GameFontNormal", 13)
		sum.title:SetPoint("TOPLEFT", 12, -8)
		sum.title:SetWidth(400)
		sum.line = Font(sum, "ARTWORK", "GameFontHighlightSmall", 11)
		sum.line:SetPoint("TOPLEFT", 12, -26)
		sum.line:SetWidth(500)
		A.Color(sum.line, A.HI)
		sum.run = Font(sum, "ARTWORK", "GameFontHighlightSmall", 11)
		sum.run:SetPoint("TOPRIGHT", -12, -17)
		sum.run:SetWidth(160)
		sum.run:SetJustifyH("RIGHT")
		lp.killSummary = sum
	end
	sum.title:SetText(("Killed %d %s"):format(kills.count, kills.count == 1 and "time" or "times"))
	local parts = {}
	if kills.best then parts[#parts + 1] = ("Best %s on %s"):format(Runs.FightText(kills.best), (K.DayText(kills.bestAt))) end
	if kills.first then parts[#parts + 1] = "first " .. (K.DayText(kills.first)) end
	sum.line:SetText(table.concat(parts, "  ·  "))
	local done = entry.rec.id and K.RunsOpt("thisRun") and Runs.KilledThisRun(entry.rec.id)
	sum.run:SetText(done and "This run: done" or "This run: not yet")
	if done then A.Color(sum.run, A.GREEN) else A.Color(sum.run, A.GREY) end
	sum:ClearAllPoints()
	sum:SetPoint("TOPLEFT", B.X[1], 0)
	sum:SetWidth(B.X[2] + B.W - B.X[1])
	sum:Show()
	local y = B.SUM_H + B.GAP
	lp.killRows = lp.killRows or {}
	for i, kill in ipairs(kills.last) do
		local row = lp.killRows[i] or NewKillRow(lp)
		lp.killRows[i] = row
		FillKill(row, kill)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", B.X[(i - 1) % 2 + 1], -(y + math.floor((i - 1) / 2) * B.KILL_STEP))
		row:Show()
	end
	y = y + math.ceil(#kills.last / 2) * B.KILL_STEP
	for i = #kills.last + 1, #lp.killRows do lp.killRows[i]:Hide() end
	lp.killsShown = #kills.last
	return y
end

-- The Abilities or Kills tab of a boss or rare, in the pane's scrolled page (two columns).
function Boss.Draw(panel, dungeon, entry, sub)
	local lp = panel.loot
	Boss.Hide(panel)
	local key = tostring(entry.rec.id or entry.rec.name) .. sub
	if lp.bossPage ~= key then lp.scroll:SetVerticalScroll(0) end
	lp.bossPage = key
	lp.scroll:SetContentHeight(sub == "abilities" and DrawAbilities(lp, entry) or DrawKills(lp, entry))
end

-- A spell the client fetched: the Abilities redraw in place (once per 0.2 s at most). Nothing left waiting: the event
-- goes (a spell never answered keeps it until the next answer).
local RedrawAbilitiesSoon = ns.Debounce(0.2, Guard(function()
	local panel = K.OpenPanel()
	local lp = panel and panel.loot
	if lp and lp:IsVisible() and (lp.sub == "abilities" or lp.sub == "loot") and ns.DungeonLoot then ns.DungeonLoot.Redraw(panel, "quiet") end
end))
spellEvents:SetScript("OnEvent", Guard(function(_, _, id)
	if not (id and waiting[id]) then return end
	waiting[id] = nil
	if next(waiting) == nil then spellEvents:UnregisterEvent("SPELL_DATA_LOAD_RESULT") end
	RedrawAbilitiesSoon()
end))
