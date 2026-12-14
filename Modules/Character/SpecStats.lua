-- "Your spec" stat pane (wave 4, docs/mockups/wave4.html section 7): a dropdown in the empty 30-unit footer under the
-- Character frame's stat list switches between "Game stats" (Blizzard's list, untouched) and the tree For me weighs
-- with (ns.Gear.Spec / Weights: the sim's PvE weights from Data/EnchantRanks.lua). The tree view is our own frame
-- covering CharacterStatsPaneScrollBox from the stone band to 30 above its bottom - Blizzard's list is covered, never
-- hidden - painted with what Blizzard paints there (UI-Character-Info-Stat-BG, UI-Character-Info-<CLASS>-BG at 0, +5).
--   Head    UI-Character-Info-Title "Marksmanship" (GameFontHighlight); UI-Character-Info-ItemLevel-Bounce
--           "Item level 22" (GetAverageItemLevel, equipped).
--   Rows    187 x 23 on UI-Character-Info-Line-Bounce2 every other row: label GameFontNormal at 11, value
--           GameFontHighlight right -8, worth 11 grey right-aligned ending at 128 ("= 7.0"). Only stats whose weight is at
--           least 5 % of the main stat's (the primary attribute with the largest weight; Stamina for a TANK tree), by
--           worth; the main stat reads "main". Then "Not weighed" (folded, click to unfold) with the rest.
--   Tooltip "Critical Strike 10.4%" / "1% Critical Strike is worth 7.0 Agility for Marksmanship." / for a rating stat
--           "Crit rating on gear counts as percent at your level." (For me's conversion).
-- Values come from Blizzard's own getters (the ones Camelot's PaperDollFrameStats.lua uses). The pane is a side tab of
-- its own (the user, 2026-10-12: "..."): our
-- tab button and the pane sit in Blizzard's side tab row (PaperDollSidebarTabs, shown with the Character tab's right
-- pane), the pane over whichever side pane is open. Never open by itself: closed at every login and /reload, and
-- whenever Blizzard picks a side pane (PaperDollFrame_SetSidebar: a side tab clicked, the Character frame opened -
-- PaperDollFrame_OnShow goes back to the stats). One tab looks selected at a time, with Blizzard's own art: while ours
-- is, the checked Blizzard tab's CheckedTexture is at alpha 0 (a widget value, as Unlearned.lua's side tab does) and a
-- button of ours lies over that tab, so its click closes the weights without toggling Blizzard's CheckButton. No
-- Blizzard frame is clicked and no Blizzard field written. Switching cross-fades in place (new 200 ms, old 140 ms);
-- the rows never animate.

local _, ns = ...

local Spec = {}
ns.SpecStats = Spec

local Guard = ns.Guard("spec stats")
local issecret = issecretvalue or function() return false end
local Motion = ns.Motion

local FOOTER = 0 -- the list's whole height (the switch moved up beside the side tabs, 0.87.33)
local ROW_W, ROW_H, CENTER_X = 187, 23, 106
local SHARE = 0.05 -- a stat is listed when its weight is at least 5 % of the main stat's

-- sawSecret: a read since ValueText cleared it met a secret (stats are secret in combat: C_Secrets.ShouldUnitStatsBeSecret,
-- references/live/launch/secrets.txt), so a nil from the getter means "hidden now", not "there is none".
local sawSecret = false
local function Num(v)
	if issecret(v) then sawSecret = true return nil end
	return type(v) == "number" and v or nil
end

local db

--------------------------------------------------------------------------------
-- The stats: weight key, label (Blizzard's words, under 92 units), value, unit ("%" per 1 %, "" per point)
--------------------------------------------------------------------------------

local function Stat(index) return function() local _, effective = UnitStat("player", index) return Num(effective) end end

local function Dps(fn)
	return function()
		local speed, low, high = fn()
		speed, low, high = Num(speed), Num(low), Num(high)
		if not (speed and low and high) or speed <= 0 then return nil end
		return (low + high) / 2 / speed
	end
end

local function RangedDamage() local speed, low, high = UnitRangedDamage("player") return speed, low, high end
local function MainDamage()
	local low, high = UnitDamage("player")
	local speed = UnitAttackSpeed("player")
	return speed, low, high
end
local function OffDamage()
	local _, _, offLow, offHigh = UnitDamage("player")
	local _, offSpeed = UnitAttackSpeed("player")
	return offSpeed, offLow, offHigh
end

local function Sum(...)
	local total = 0
	for i = 1, select("#", ...) do
		local v = Num((select(i, ...)))
		if not v then return nil end
		total = total + v
	end
	return total
end

local function Rating(name) local index = _G[name] if type(index) ~= "number" then return 0 end local ok, v = pcall(GetCombatRatingBonus, index) return ok and Num(v) or 0 end

local function SpellPower(healer)
	if healer then return Num(GetSpellBonusHealing()) end
	local best
	for school = 2, 7 do
		local v = Num(GetSpellBonusDamage(school))
		if v and (not best or v > best) then best = v end
	end
	return best
end

local function SpellCrit()
	local best
	for school = 2, 7 do
		local v = Num(GetSpellCritChance(school))
		if v and (not best or v > best) then best = v end
	end
	return best
end

-- key: the weight name; rating: "Crit" / "Hit" for the tooltip's conversion line.
local CATALOGUE = {
	RANGED = {
		{ key = "RangedDps", label = "Ranged DPS", get = Dps(RangedDamage), unit = "", fmt = "%.1f" },
		{ key = "RangedSpeedMultiplier", label = "Attack Speed", get = function() local base, ammo = GetRangedHaste() return Sum(base, ammo or 0) end, unit = "%" },
		{ key = "MeleeCrit", label = "Critical Strike", get = function() return Num(GetRangedCritChance()) end, unit = "%", rating = "Crit" },
		{ key = "MeleeHit", label = "Hit Chance", get = function() return Sum(Rating("CR_HIT_RANGED"), GetRangedHitModifier()) end, unit = "%", rating = "Hit" },
		{ key = "RangedAttackPower", label = "Attack Power", get = function() return Sum(UnitRangedAttackPower("player")) end, unit = "", fmt = "%d",
			tip = "The ranged value; melee Attack Power counts for ranged attacks too." },
		{ key = "MP5", label = "Mana Regen", get = function() local base = GetManaRegen() base = Num(base) return base and base * 5 or nil end, unit = "", fmt = "%d",
			tip = "Mana every 5 seconds while not casting." },
	},
	MELEE = {
		{ key = "MainHandDps", label = "Weapon DPS", get = Dps(MainDamage), unit = "", fmt = "%.1f" },
		{ key = "OffHandDps", label = "Off Hand DPS", get = Dps(OffDamage), unit = "", fmt = "%.1f" },
		{ key = "MeleeSpeedMultiplier", label = "Attack Speed", get = function() return Num(GetMeleeHaste()) end, unit = "%" },
		{ key = "MeleeCrit", label = "Critical Strike", get = function() return Num(GetCritChance()) end, unit = "%", rating = "Crit" },
		{ key = "MeleeHit", label = "Hit Chance", get = function() return Sum(Rating("CR_HIT_MELEE"), GetHitModifier()) end, unit = "%", rating = "Hit" },
		{ key = "AttackPower", label = "Attack Power", get = function() return Sum(UnitAttackPower("player")) end, unit = "", fmt = "%d" },
	},
	TANK = {
		{ key = "Defense", label = "Defense", get = function() return Sum(UnitDefenseSkill("player")) end, unit = "", fmt = "%d" },
		{ key = "Dodge", label = "Dodge", get = function() return Num(GetDodgeChance()) end, unit = "%" },
		{ key = "Parry", label = "Parry", get = function() return Num(GetParryChance()) end, unit = "%" },
		{ key = "Block", label = "Block", get = function() return Num(GetBlockChance()) end, unit = "%" },
		{ key = "BlockValue", label = "Block Value", get = function() return Num(GetShieldBlock()) end, unit = "", fmt = "%d" },
		{ key = "Armor", label = "Armor", get = function() local _, effective = UnitArmor("player") return Num(effective) end, unit = "", fmt = "%d" },
		{ key = "MainHandDps", label = "Weapon DPS", get = Dps(MainDamage), unit = "", fmt = "%.1f" },
		{ key = "MeleeCrit", label = "Critical Strike", get = function() return Num(GetCritChance()) end, unit = "%", rating = "Crit" },
		{ key = "MeleeHit", label = "Hit Chance", get = function() return Sum(Rating("CR_HIT_MELEE"), GetHitModifier()) end, unit = "%", rating = "Hit" },
		{ key = "AttackPower", label = "Attack Power", get = function() return Sum(UnitAttackPower("player")) end, unit = "", fmt = "%d" },
	},
	CASTER = {
		{ key = "SpellPower", label = "Spell Power", get = function() return SpellPower(false) end, unit = "", fmt = "%d" },
		{ key = "SpellCrit", label = "Spell Crit", get = SpellCrit, unit = "%", rating = "Crit" },
		{ key = "SpellHit", label = "Spell Hit", get = function() return Sum(Rating("CR_HIT_SPELL"), GetSpellHitModifier()) end, unit = "%", rating = "Hit" },
		{ key = "SpellHaste", label = "Spell Haste", get = function() return Num(UnitSpellHaste("player")) end, unit = "%" },
		{ key = "MP5", label = "Mana Regen", get = function() local base = GetManaRegen() base = Num(base) return base and base * 5 or nil end, unit = "", fmt = "%d",
			tip = "Mana every 5 seconds while not casting." },
	},
}
CATALOGUE.HEALER = {
	{ key = "SpellPower", label = "Healing", get = function() return SpellPower(true) end, unit = "", fmt = "%d" },
	CATALOGUE.CASTER[2], CATALOGUE.CASTER[4], CATALOGUE.CASTER[5],
}
local PRIMARIES = {
	{ key = "Strength", label = "Strength", get = Stat(1), unit = "", fmt = "%d" },
	{ key = "Agility", label = "Agility", get = Stat(2), unit = "", fmt = "%d" },
	{ key = "Stamina", label = "Stamina", get = Stat(3), unit = "", fmt = "%d" },
	{ key = "Intellect", label = "Intellect", get = Stat(4), unit = "", fmt = "%d" },
	{ key = "Spirit", label = "Spirit", get = Stat(5), unit = "", fmt = "%d" },
}
Spec.CATALOGUE, Spec.PRIMARIES = CATALOGUE, PRIMARIES

local function Weight(weights, stat)
	local w = weights[stat.key] or 0
	-- A hunter's ranged attack power: the larger of its ranged and its general attack power weights.
	if stat.key == "RangedAttackPower" then w = math.max(w, weights.AttackPower or 0) end
	return w
end

-- The model: { tree, main, mainLabel, rows = { { stat, worth, value, isMain } }, rest = { ... } } or nil (no weights).
function Spec.Model()
	if not ns.Gear then return nil end
	local weights, role = ns.Gear.Weights()
	if not weights then return nil end
	local _, tree = ns.Gear.Spec()
	local mainKey, mainWeight = ns.Gear.MainStat(weights, role) -- a TANK tree: Stamina
	if not mainKey or mainWeight <= 0 then return nil end
	local list = {}
	for _, stat in ipairs(CATALOGUE[role] or CATALOGUE.MELEE) do list[#list + 1] = stat end
	for _, stat in ipairs(PRIMARIES) do list[#list + 1] = stat end
	local rows, rest, seen = {}, {}, {}
	for _, stat in ipairs(list) do
		if not seen[stat.key] then
			seen[stat.key] = true
			local worth = Weight(weights, stat) / mainWeight
			local entry = { stat = stat, worth = worth, isMain = stat.key == mainKey }
			if worth >= SHARE then rows[#rows + 1] = entry else rest[#rest + 1] = entry end
		end
	end
	table.sort(rows, function(a, b)
		if a.isMain ~= b.isMain then return not a.isMain end -- the main stat after the stats worth more than it
		if math.abs(a.worth - b.worth) > 1e-9 then return a.worth > b.worth end
		return a.stat.label < b.stat.label
	end)
	-- The main stat goes among the others by worth 1.0 (the mockup: after Attack Power 1.6, before Strength 0.5).
	local ordered, placed = {}, false
	local mainRow
	for _, r in ipairs(rows) do if r.isMain then mainRow = r end end
	for _, r in ipairs(rows) do
		if not r.isMain then
			if mainRow and not placed and r.worth < 1 then ordered[#ordered + 1] = mainRow placed = true end
			ordered[#ordered + 1] = r
		end
	end
	if mainRow and not placed then ordered[#ordered + 1] = mainRow end
	return { tree = tree ~= "" and tree or "Your spec", mainKey = mainKey, mainLabel = mainKey, rows = ordered, rest = rest }
end

-- The last plain value per stat entry (audit 2026-11-20 E4), shown while a read is secret instead of "-"; the pane
-- repaints when combat ends (PLAYER_REGEN_ENABLED, Spec.Listen). Keyed by the entry, not its key: Critical Strike reads
-- the ranged getter for a hunter and the melee one for others. A read that met a secret never replaces it (Rating
-- reads a secret as 0, so a sum can come back plain but short); a plain nil (no off hand) clears it: "-".
local lastValue = setmetatable({}, { __mode = "k" })
local function ValueText(stat)
	sawSecret = false
	local ok, v = pcall(stat.get)
	v = ok and Num(v) or nil
	local hidden = sawSecret or not ok -- a getter that threw: read as hidden too (a secret it did arithmetic on)
	sawSecret = false
	if hidden then
		v = lastValue[stat]
	else
		lastValue[stat] = v
	end
	if not v then return "-" end
	-- (second value: true for a kept value - the row draws it grey, the last known number, not the current one)
	if stat.unit == "%" then return ("%.1f%%"):format(v), hidden end
	return (stat.fmt or "%d"):format(stat.fmt == "%d" and math.floor(v + 0.5) or v), hidden
end
Spec.ValueText = ValueText

local function WorthText(entry)
	if entry.isMain then return "main" end
	return ("= %.1f"):format(entry.worth)
end
Spec.WorthText = WorthText

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local pane, dropdown

local function Host() return CharacterStatsPaneScrollBox end

-- Open or not, for this session only: every login and /reload starts closed (the user, 2026-10-12: "...").
local open = false

local function Mode() return open and "spec" or "game" end

local function SetMode(mode) open = mode == "spec" end

local function RowTooltip(self)
	local e = self.entry
	if not e then return end
	local model = pane and pane.model
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(e.stat.label .. " " .. (ValueText(e.stat)), HIGHLIGHT_FONT_COLOR:GetRGB())
	local main = model and model.mainLabel or "your main stat"
	local tree = model and model.tree or "your spec"
	if e.isMain then
		GameTooltip:AddLine(("%s is the stat %s weighs most."):format(e.stat.label, tree), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	elseif e.worth > 0 then
		local unit = e.stat.unit == "%" and "1% " or "1 "
		GameTooltip:AddLine(("%s%s is worth %.1f %s for %s."):format(unit, e.stat.label, e.worth, main, tree), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	else
		GameTooltip:AddLine(("%s weighs nothing for %s."):format(e.stat.label, tree), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	end
	if e.stat.rating then
		GameTooltip:AddLine(e.stat.rating .. " rating on gear counts as percent at your level.", DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true)
	end
	if e.stat.tip then GameTooltip:AddLine(e.stat.tip, DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true) end
	GameTooltip:Show()
end

local function NewRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(ROW_W, ROW_H)
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAtlas("UI-Character-Info-Line-Bounce2", true)
	row.bg:SetPoint("CENTER")
	row.label = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	-- Three columns that never meet (2026-10-07 self-test: the label's 92 ran 6 into the worth column, and "= 10.6"
	-- needed 36 of 34): label 11-95, worth 96-134, value 137-179. A label longer than its column is cut, the row's
	-- tooltip names it.
	row.label:SetPoint("LEFT", 11, 0)
	row.label:SetWidth(84)
	row.label.cutWithTip = true
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	row.worth = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	local file, _, flags = row.worth:GetFont()
	if file then row.worth:SetFont(file, 11, flags or "") end -- 11, grey (the spec's worth column)
	row.worth:SetPoint("RIGHT", row, "LEFT", 134, 0)
	row.worth:SetWidth(38)
	row.worth:SetJustifyH("RIGHT")
	row.worth:SetWordWrap(false)
	row.value = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.value:SetPoint("RIGHT", -8, 0)
	row.value:SetWidth(42)
	row.value.cutWithTip = true -- "100.0%" would be cut; the row's tooltip has it
	row.value:SetJustifyH("RIGHT")
	row.value:SetWordWrap(false)
	row:EnableMouse(true)
	row:SetScript("OnEnter", RowTooltip)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function Title(parent, text)
	local frame = CreateFrame("Button", nil, parent)
	frame:SetSize(197, 40)
	frame.bg = frame:CreateTexture(nil, "BACKGROUND")
	frame.bg:SetAtlas("UI-Character-Info-Title")
	frame.bg:SetAllPoints()
	frame.text = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	frame.text:SetPoint("CENTER", 0, 1)
	frame.text:SetText(text or "")
	return frame
end

-- Above every side pane it may cover (the stats, the equipment sets, the pet's stats) and their rows.
local function PaneLevel()
	local top = 0
	local doll = rawget(_G, "PaperDollFrame")
	for _, frame in ipairs({ Host() or false, type(doll) == "table" and doll.EquipmentManagerPane or false, rawget(_G, "CharacterStatsPanePetScrollBox") or false }) do
		if frame and frame.GetFrameLevel then
			local level = frame:GetFrameLevel()
			if type(level) == "number" and level > top then top = level end
		end
	end
	return top + 30
end

-- The Blizzard side tab that is checked now (its pane is the one open under ours), if any.
local function CheckedTab()
	local tabs = rawget(_G, "PaperDollSidebarTabs")
	if not tabs then return nil end
	for _, tab in ipairs(type(tabs.Tabs) == "table" and tabs.Tabs or {}) do
		if tab.GetChecked and tab:IsShown() then
			local ok, checked = pcall(tab.GetChecked, tab)
			if ok and checked == true then return tab end
		end
	end
end

local covered, catcher -- the Blizzard tab whose checked art is at alpha 0 while ours is selected; our button over it

-- One selected tab: ours (on) or Blizzard's (off).
local function Look(on)
	if dropdown then dropdown.lit:SetShown(on and true or false) end
	if covered then
		local art = covered.GetCheckedTexture and covered:GetCheckedTexture()
		if art then art:SetAlpha(1) end
		covered = nil
	end
	if catcher then catcher:Hide() end
	if not (on and catcher) then return end
	local tab = CheckedTab()
	if not tab then return end
	covered = tab
	local art = tab.GetCheckedTexture and tab:GetCheckedTexture()
	if art then art:SetAlpha(0) end
	catcher:ClearAllPoints()
	catcher:SetAllPoints(tab)
	catcher:SetFrameLevel(tab:GetFrameLevel() + 5)
	catcher:Show()
end
Spec.Look = Look

local function Build()
	if pane or not Host() then return pane end
	local host = Host()
	local tabs = rawget(_G, "PaperDollSidebarTabs")
	-- In the side tab row's tree (shown with the Character tab's right pane, like Blizzard's side panes), over the
	-- side panes' place.
	pane = CreateFrame("Frame", "SpookieUISpecStatsPane", tabs or host)
	pane:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	pane:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, FOOTER)
	pane:SetFrameLevel(PaneLevel())
	pane:SetClipsChildren(true)
	pane:EnableMouse(true)
	pane:EnableMouseWheel(true)
	pane:SetScript("OnMouseWheel", function() end) -- Blizzard's list under it does not scroll
	-- Blizzard's painting there: the stat background (from the right pane's top left) and the class art (0, +5).
	local art = CreateFrame("Frame", nil, pane)
	art:SetAllPoints()
	art:SetFrameLevel(pane:GetFrameLevel())
	pane.statBg = art:CreateTexture(nil, "BACKGROUND", nil, 1)
	pane.statBg:SetAtlas("UI-Character-Info-Stat-BG", true)
	pane.statBg:SetPoint("TOPLEFT", CharacterFrameRightPaneHost or host, "TOPLEFT", 0, 0)
	pane.classBg = art:CreateTexture(nil, "BACKGROUND", nil, 2)
	local _, class = UnitClass("player")
	pane.classBg:SetAtlas(("UI-Character-Info-%s-BG"):format(class or "WARRIOR"), true)
	pane.classBg:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 5)
	-- Head: the tree's title and the equipped item level.
	pane.title = Title(pane, "")
	pane.title:SetPoint("TOP", pane, "TOPLEFT", CENTER_X, -2)
	pane.title:EnableMouse(false)
	pane.level = CreateFrame("Frame", nil, pane)
	pane.level:SetSize(ROW_W, 29)
	pane.level:SetPoint("TOP", pane.title, "BOTTOM", 0, 0)
	pane.level.bg = pane.level:CreateTexture(nil, "BORDER")
	pane.level.bg:SetAtlas("UI-Character-Info-ItemLevel-Bounce", true)
	pane.level.bg:SetPoint("CENTER")
	pane.level.text = pane.level:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	pane.level.text:SetPoint("CENTER", 0, -1)
	pane.rows = {}
	pane.rest = Title(pane, "Not weighed")
	pane.rest:SetScript("OnClick", Guard(function()
		pane.unfolded = not pane.unfolded
		Spec.Draw()
	end))
	pane.rest:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Not weighed", HIGHLIGHT_FONT_COLOR:GetRGB())
		GameTooltip:AddLine(pane.unfolded and "<Click to fold>" or "<Click to show them>", GREEN_FONT_COLOR:GetRGB())
		GameTooltip:Show()
	end)
	pane.rest:SetScript("OnLeave", function() GameTooltip:Hide() end)
	pane:Hide()

	-- The switch (0.87.34, report 2026-10-11): a side tab of its own, "Stat weights", in the row of Blizzard's own
	-- (PaperDollSidebarTabs, parented there so it shows on every side tab, not only with the stat list), drawn as theirs
	-- (UI-Character-Info-StatTab over the icon, StatTab-Selected while on; no hover art, as theirs have none). The icon is
	-- 36 x 33 at the centre, as Blizzard sizes the stats and pet tabs' (PaperDollFrame.lua:371-376): at 42 x 42 it ran
	-- out of the border (the user, 2026-10-12). The row moves half a tab left so all of them sit inside the pane; Blizzard
	-- lays out the tabs inside the row (PaperDollFrame_UpdateSidebarTabLayout), never the row.
	dropdown = CreateFrame("Button", "SpookieUISpecStatsDropdown", tabs or host)
	dropdown:SetSize(42, 42)
	if not tabs then dropdown:SetFrameLevel(host:GetFrameLevel() + 30) end
	dropdown.icon = dropdown:CreateTexture(nil, "BACKGROUND")
	dropdown.icon:SetSize(36, 33)
	dropdown.icon:SetPoint("CENTER")
	dropdown.icon:SetTexture("Interface/Icons/INV_Misc_Book_09")
	dropdown.icon:SetTexCoord(0.08, 0.92, 0.115, 0.885) -- the icon's own edge cut, the 36 x 33 aspect kept
	dropdown.border = dropdown:CreateTexture(nil, "BORDER")
	dropdown.border:SetAtlas("UI-Character-Info-StatTab", true)
	dropdown.border:SetPoint("CENTER")
	dropdown.lit = dropdown:CreateTexture(nil, "ARTWORK")
	dropdown.lit:SetAtlas("UI-Character-Info-StatTab-Selected", true)
	dropdown.lit:SetPoint("CENTER")
	dropdown.lit:Hide()
	-- The label the tooltip reads (kept as .text: Draw and Update set it).
	dropdown.text = dropdown:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	dropdown.text:Hide()
	local function Place()
		local last, right
		-- the row's tabs, not our pane or our button over a tab (children of the row too)
		for _, tab in ipairs(tabs and { tabs:GetChildren() } or {}) do
			local r = tab ~= dropdown and tab ~= pane and tab ~= catcher and tab:IsShown() and tab:GetRight()
			if r and (not right or r > right) then last, right = tab, r end
		end
		dropdown:ClearAllPoints()
		if last then dropdown:SetPoint("LEFT", last, "RIGHT", 0, 0) else dropdown:SetPoint("TOPRIGHT", host, "TOPRIGHT", -4, 40) end
		local pane = rawget(_G, "CharacterFrameRightPaneHost")
		if tabs and pane and not InCombatLockdown() then
			tabs:ClearAllPoints()
			tabs:SetPoint("TOP", pane, "TOP", -21, -4)
		end
	end
	dropdown.Place = Place
	dropdown:SetScript("OnShow", Guard(Place))
	if tabs then tabs:HookScript("OnShow", Guard(Place)) end
	dropdown:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Stat weights", HIGHLIGHT_FONT_COLOR:GetRGB())
		local model = Spec.Model()
		GameTooltip:AddLine("The stats " .. (model and model.tree or "your talent tree") .. " weighs, each with its worth.", NORMAL_FONT_COLOR:GetRGB())
		if Mode() ~= "spec" then GameTooltip:AddLine("Click to show them", GREEN_FONT_COLOR:GetRGB()) end
		GameTooltip:Show()
	end)
	dropdown:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- A tab: a click selects it (over whichever side pane is open); clicking it again changes nothing, as Blizzard's.
	dropdown:SetScript("OnClick", Guard(function()
		if Mode() == "spec" then return end
		Spec.Switch("spec")
		if PlaySound and SOUNDKIT then pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_TAB) end
	end))
	dropdown:Hide()

	pane:SetScript("OnShow", Guard(function() Spec.Listen(true) end))
	pane:SetScript("OnHide", Guard(function() Spec.Listen(false) end))
	return pane
end

-- The parts that need Blizzard's side tab row and PaperDollFrame_SetSidebar, made once each is there.
local sidebarHooked = false
local function TabParts()
	-- Over the Blizzard tab that is checked under ours (Look): its click selects that tab again - our pane goes, its own
	-- pane is already the one open - without reaching Blizzard's CheckButton, which would toggle itself unchecked.
	local tabs = rawget(_G, "PaperDollSidebarTabs")
	if tabs and not catcher then
		catcher = CreateFrame("Button", nil, tabs)
		catcher:Hide()
		catcher:SetScript("OnClick", Guard(function()
			Spec.Switch("game")
			if PlaySound and SOUNDKIT then pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_TAB) end
		end))
		catcher:SetScript("OnEnter", function(self)
			local id = covered and covered.GetID and covered:GetID()
			local info = type(PAPERDOLL_SIDEBARS) == "table" and id and PAPERDOLL_SIDEBARS[id]
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(type(info) == "table" and type(info.name) == "string" and info.name or "Character Stats", HIGHLIGHT_FONT_COLOR:GetRGB())
			GameTooltip:Show()
		end)
		catcher:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	-- Blizzard picking a side pane (a side tab clicked, the Character frame opened): ours closes. A post-hook on a
	-- global function (rulebook: hooksecurefunc on a Blizzard global, no mixin method).
	if not sidebarHooked and type(rawget(_G, "PaperDollFrame_SetSidebar")) == "function" then
		sidebarHooked = true
		-- On the Character frame opening, Blizzard sets the side pane before its tab row shows: closed at once there, no
		-- fade-out over the stats (review 0.88.9); a side tab clicked on a shown frame fades it.
		hooksecurefunc("PaperDollFrame_SetSidebar", Guard(function()
			if not open then return end
			local tabs = rawget(_G, "PaperDollSidebarTabs")
			local shown = tabs and tabs:IsVisible()
			if issecret(shown) or not shown then SetMode("game") Spec.Update() else Spec.Switch("game") end
		end))
	end
end

function Spec.Draw()
	if not pane then return end
	local model = Spec.Model()
	pane.model = model
	pane.title.text:SetText(model and model.tree or "Your spec")
	local _, equipped = GetAverageItemLevel()
	equipped = Num(equipped)
	pane.level.text:SetText(NORMAL_FONT_COLOR:WrapTextInColorCode("Item level ") .. HIGHLIGHT_FONT_COLOR:WrapTextInColorCode(equipped and tostring(math.floor(equipped)) or "-"))
	local entries = {}
	for _, e in ipairs(model and model.rows or {}) do entries[#entries + 1] = e end
	local restAt = #entries + 1
	if pane.unfolded then for _, e in ipairs(model and model.rest or {}) do entries[#entries + 1] = e end end
	local y = -(2 + 40 + 29 + 4)
	for index, e in ipairs(entries) do
		if index == restAt then
			pane.rest:ClearAllPoints()
			pane.rest:SetPoint("TOP", pane, "TOPLEFT", CENTER_X, y + 6)
			y = y - 36
		end
		local row = pane.rows[index] or NewRow(pane)
		pane.rows[index] = row
		row.entry = e
		row:ClearAllPoints()
		row:SetPoint("TOP", pane, "TOPLEFT", CENTER_X, y)
		row.bg:SetShown(index % 2 == 1)
		row.label:SetText(e.stat.label)
		row.worth:SetText(WorthText(e))
		local text, kept = ValueText(e.stat)
		row.value:SetText(text)
		local c = kept and DISABLED_FONT_COLOR or HIGHLIGHT_FONT_COLOR
		if c then row.value:SetTextColor(c.r, c.g, c.b) end
		row:Show()
		y = y - ROW_H
	end
	for index = #entries + 1, #pane.rows do pane.rows[index]:Hide() pane.rows[index].entry = nil end
	local rest = model and #model.rest or 0
	if not pane.unfolded then
		pane.rest:ClearAllPoints()
		pane.rest:SetPoint("TOP", pane, "TOPLEFT", CENTER_X, y + 6 - 4)
	end
	pane.rest.text:SetText(("Not weighed |cff808080(%d)|r"):format(rest))
	pane.rest:SetShown(rest > 0)
	dropdown.text:SetText(Mode() == "spec" and (model and model.tree or "Your spec") or "Game stats")
	dropdown.lit:SetShown(Mode() == "spec")
end

local events = CreateFrame("Frame")
-- Registered only while the pane is shown (Listen). PLAYER_REGEN_ENABLED: the stats read plain again once combat ends,
-- and no stat event has to come for the last values kept through combat to be read anew (audit 2026-11-20 E4).
local EVENTS = { "PLAYER_EQUIPMENT_CHANGED", "UNIT_STATS", "UNIT_ATTACK_SPEED", "UNIT_RANGEDDAMAGE", "UNIT_DAMAGE",
	"UNIT_ATTACK_POWER", "UNIT_RANGED_ATTACK_POWER", "COMBAT_RATING_UPDATE", "PLAYER_LEVEL_UP", "UNIT_AURA",
	"PLAYER_REGEN_ENABLED" }
local UNIT_EVENTS = { UNIT_STATS = true, UNIT_ATTACK_SPEED = true, UNIT_RANGEDDAMAGE = true, UNIT_DAMAGE = true,
	UNIT_ATTACK_POWER = true, UNIT_RANGED_ATTACK_POWER = true, UNIT_AURA = true }
local DrawSoon = ns.Debounce(0.1, Guard(function() if pane and pane:IsVisible() then Spec.Draw() end end))
events:SetScript("OnEvent", function() DrawSoon() end)

function Spec.Listen(on)
	for _, event in ipairs(EVENTS) do
		if on then
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
				if UNIT_EVENTS[event] then events:RegisterUnitEvent(event, "player") else events:RegisterEvent(event) end
			end
		else
			events:UnregisterEvent(event)
		end
	end
end

local function Active() return db and db.specStats and ns.Gear and ns.Gear.Weights() ~= nil end

-- Shows the pane or Blizzard's list as chosen; fade: the player just switched (cross-fade in place).
function Spec.Update(fade)
	if not Active() then
		open = false
		if pane then pane:Hide() dropdown:Hide() end
		Look(false)
		Spec.Listen(false)
		return
	end
	Build()
	if not pane then return end
	TabParts()
	dropdown:Show()
	local show = Mode() == "spec"
	if show then
		pane:SetFrameLevel(PaneLevel())
		Spec.Draw()
	else
		dropdown.text:SetText("Game stats")
	end
	Look(show)
	Spec.Listen(show and pane:GetParent():IsVisible())
	Motion.Stop(pane, "fade")
	if not fade then
		pane:SetShown(show)
		pane:SetAlpha(1)
	elseif show then
		pane:SetAlpha(0)
		pane:Show()
		Motion.Run(pane, "fade", 0.2, 0, function(p) pane:SetAlpha(p) end)
	elseif pane:IsShown() then
		local from = pane:GetAlpha()
		if issecret(from) or type(from) ~= "number" then from = 1 end
		Motion.Run(pane, "fade", 0.14, 0, function(p) pane:SetAlpha(from * (1 - p)) end, function() pane:Hide() pane:SetAlpha(1) end)
	end
end

function Spec.Switch(mode)
	SetMode(mode)
	Spec.Update(true)
end

function Spec.Frames() return pane, dropdown, catcher end
function Spec.Mode() return Mode() end

local started
function Spec.Refresh(settings)
	db = settings
	-- until 0.88.9 the pane's last state was kept per character and it opened by itself after a /reload: gone
	if db and db.specPane ~= nil then db.specPane = nil end
	if Active() and not started then
		started = true
		if ns.Gear then ns.Gear.OnChange(function() if pane and pane:IsVisible() then Spec.Draw() end end) end
	end
	Spec.Update()
end
