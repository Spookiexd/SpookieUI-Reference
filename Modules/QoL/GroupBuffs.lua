-- Missing group buffs (wave 6, docs/mockups/wave6.html section 8 and its Spec "8. Group buffs"; Reminders > Group
-- buffs). One alert-stack row per buff you can cast ("buff:fort", "buff:spirit", "buff:int", "buff:mark", "buff:bless"
-- through Reminders.Put): "Fortitude missing on 3" (YELLOW) - the group members in range without it; solo "Arcane
-- Intellect missing". The tooltip: the spell name gold, the names in class colours, out of range grey + "out of
-- range", "Click: name" grey. Paladins: one row for every blessing - Might for warriors, rogues and hunters, Wisdom for
-- the rest; any blessing on a member counts.
-- Click: the row's icon is our SecureActionButtonTemplate (type "spell", the highest rank known, unit = the next one in
-- range), its attributes set only out of combat (GROUP_ROSTER_UPDATE / UNIT_AURA, coalesced 0.3 s); hidden and
-- unanchored at PLAYER_REGEN_DISABLED before the lockdown; the rows leave in combat.
-- Auras: party1-4 / raid1-40 (and the player) HELPFUL by spell ID, read only when C_Secrets.ShouldAurasBeSecret() is
-- false and out of combat (the consumables' gate); else the last counts stay, grey. Range: UnitInRange.
-- Spell IDs: CMaNGOS classic-db spell_template (data-sources/json), every rank and the group versions.

local _, ns = ...

local GB = {}
ns.GroupBuffs = GB

local Reminders, Stack = ns.Reminders, ns.AlertStack
local Guard = ns.Guard("group buffs")
local issecret = issecretvalue or function() return false end

local function Set(list) local s = {} for _, v in ipairs(list) do s[v] = true end return s end

-- cast: the single-target ranks, lowest first (the highest known is cast); auras: every ID that counts as having it.
local FAMILIES = {
	{ key = "buff:fort", class = "PRIEST", name = "Power Word: Fortitude", short = "Fortitude",
		cast = { 1243, 1244, 1245, 2791, 10937, 10938 }, auras = Set({ 1243, 1244, 1245, 2791, 10937, 10938, 23947, 23948, 21562, 21564 }) },
	{ key = "buff:spirit", class = "PRIEST", name = "Divine Spirit", short = "Divine Spirit",
		cast = { 14752, 14818, 14819, 27841 }, auras = Set({ 14752, 14818, 14819, 16875, 27841, 27681 }) },
	{ key = "buff:int", class = "MAGE", name = "Arcane Intellect", short = "Arcane Intellect",
		cast = { 1459, 1460, 1461, 10156, 10157 }, auras = Set({ 1459, 1460, 1461, 10156, 10157, 13326, 16876, 23028 }) },
	{ key = "buff:mark", class = "DRUID", name = "Mark of the Wild", short = "Mark of the Wild",
		cast = { 1126, 5232, 6756, 5234, 8907, 9884, 9885 }, auras = Set({ 1126, 5232, 6756, 5234, 8907, 9884, 9885, 24752, 21849, 21850 }) },
	{ key = "buff:bless", class = "PALADIN", name = "Blessings", short = "Blessing", blessing = true,
		might = { 19740, 19834, 19835, 19836, 19837, 19838, 25291 }, wisdom = { 19742, 19850, 19852, 19853, 19854, 25290 },
		auras = Set({ 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916, 19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918,
			20217, 25898, 1038, 25895, 19977, 19978, 19979, 26650, 25890, 20911, 20912, 20913, 20914, 25899 }) },
}
GB.FAMILIES = FAMILIES
local KEYS = {}
for _, family in ipairs(FAMILIES) do KEYS[#KEYS + 1] = family.key end
local MIGHT_CLASSES = { WARRIOR = true, ROGUE = true, HUNTER = true }
GB.CASTERS = { PRIEST = true, MAGE = true, DRUID = true, PALADIN = true }

local Plain = ns.Plain

local function DB() return Reminders and Reminders.DB() end

local function Known(spellID)
	local ok, known = pcall(IsPlayerSpell, spellID)
	return ok and Plain(known, "boolean") == true
end

local function Highest(ranks, known)
	local best
	for _, id in ipairs(ranks or {}) do if (known or Known)(id) then best = id end end
	return best
end

--------------------------------------------------------------------------------
-- The roster: { { unit, name, class, inRange, auras = { [spellID] = true }, me } }
--------------------------------------------------------------------------------

local function Units()
	local units = {}
	if IsInRaid() then
		for i = 1, 40 do units[#units + 1] = "raid" .. i end
	else
		units[1] = "player"
		if IsInGroup() then for i = 1, 4 do units[#units + 1] = "party" .. i end end
	end
	return units
end

-- unit -> { [auraInstanceID] = true } for the buffs of the families this character casts, as last read: UNIT_AURA's
-- updateInfo names a removed aura only by its instance ID (audit 2026-10-08 H2).
local tracked = {}
local watched = {} -- spellID -> true: every aura of the families this character casts (set by Update)

local function ReadAuras(unit)
	local auras = {}
	local ids = tracked[unit]
	if ids then wipe(ids) else ids = {} tracked[unit] = ids end
	for index = 1, 40 do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HELPFUL")
		if not ok or type(aura) ~= "table" then break end
		local id = Plain(aura.spellId, "number")
		if id then
			auras[id] = true
			local instance = Plain(aura.auraInstanceID, "number")
			if instance and watched[id] then ids[instance] = true end
		end
	end
	return auras
end

-- Whose auras count: the player and the party or raid tokens the roster reads (Units). A nameplate, the target, the
-- mouseover or a passing player is not read: their UNIT_AURA changes nothing here.
local NONE = {} -- an empty list to walk, never written
local function GroupUnit(unit)
	if unit == "player" then return true end
	if type(unit) ~= "string" then return false end
	if IsInRaid() then return unit:find("^raid%d+$") ~= nil end
	return unit:find("^party[1-4]$") ~= nil
end

-- Whether an aura change on a group unit can change a count: a full update, a watched buff added, or a removed aura
-- that was a watched buff when last read (or a unit never read). A refreshed buff (updatedAuraInstanceIDs) cannot.
local function Relevant(unit, info)
	-- (0.99.425: isFullUpdate came secret in a group, report 20261206-192742 - a secret anywhere = everything)
	if type(info) ~= "table" or issecret(info) then return true end
	local full, added, removed0 = info.isFullUpdate, info.addedAuras, info.removedAuraInstanceIDs
	if issecret(full) or issecret(added) or issecret(removed0) or full then return true end
	for _, aura in ipairs(added or NONE) do
		local id = aura.spellId
		if issecret(id) or type(id) ~= "number" or watched[id] then return true end
	end
	local removed = info.removedAuraInstanceIDs
	if removed and #removed > 0 then
		local ids = tracked[unit]
		if not ids then return true end
		for _, instance in ipairs(removed) do
			if issecret(instance) or ids[instance] then return true end
		end
	end
	return false
end
GB.GroupUnit, GB.Relevant = GroupUnit, Relevant -- docs/harness

function GB.Roster()
	local roster = {}
	for _, unit in ipairs(Units()) do
		if UnitExists(unit) and not Plain(UnitIsDeadOrGhost(unit), "boolean") and Plain(UnitIsConnected(unit), "boolean") ~= false then
			local me = unit == "player" or Plain(UnitIsUnit(unit, "player"), "boolean") == true -- the answer may be secret
			-- UnitInRange has SecretReturns (UnitDocumentation.lua): a secret or missing answer is "unknown", counted as
			-- in range (the cast itself then says when someone is too far); only a plain false that was checked is away.
			local inRange = true
			if not me then
				local ok, range, checked = pcall(UnitInRange, unit)
				range, checked = ok and Plain(range, "boolean"), ok and Plain(checked, "boolean")
				if range == false and checked ~= false then inRange = false end
			end
			local _, class = UnitClass(unit)
			roster[#roster + 1] = { unit = unit, name = Plain(UnitName(unit), "string") or "?", class = Plain(class, "string"),
				inRange = inRange, auras = ReadAuras(unit), me = me }
		end
	end
	return roster
end

-- What a family lacks on a roster: missing (in range, in order), away (out of range) and the spell to cast on each.
-- known(spellID) answers whether the player knows a rank (the harness passes its own).
function GB.Missing(roster, family, known)
	local out = { missing = {}, away = {} }
	local might = family.blessing and Highest(family.might, known)
	local wisdom = family.blessing and Highest(family.wisdom, known)
	local cast = not family.blessing and Highest(family.cast, known)
	for _, member in ipairs(roster) do
		local has = false
		for id in pairs(member.auras or {}) do if family.auras[id] then has = true break end end
		if not has then
			local spell, word = cast, nil
			if family.blessing then
				local wantMight = MIGHT_CLASSES[member.class or ""] or not wisdom
				spell = wantMight and might or wisdom
				word = wantMight and "Might" or "Wisdom"
			end
			local entry = { unit = member.unit, name = member.name, class = member.class, spell = spell, word = word }
			if member.inRange then out.missing[#out.missing + 1] = entry else out.away[#out.away + 1] = entry end
		end
	end
	return out
end

-- The families this character can cast now.
function GB.Mine(known)
	local _, class = UnitClass("player")
	local list = {}
	for _, family in ipairs(FAMILIES) do
		if family.class == class then
			local any = family.blessing and (Highest(family.might, known) or Highest(family.wisdom, known)) or Highest(family.cast, known)
			if any then list[#list + 1] = family end
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Rows, tooltips, the secure buttons
--------------------------------------------------------------------------------

local state = {}      -- key -> the last Missing() result
local frozen = false
local buttons = {}    -- key -> our secure button

local function ClassRGB(class) return ns.ClassColor(class, 1, 1, 1) end

local function FamilyOf(key)
	for _, family in ipairs(FAMILIES) do if family.key == key then return family end end
end

local function Tooltip(owner, key)
	local family = FamilyOf(key)
	local result = state[key]
	if not family then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(family.name, NORMAL_FONT_COLOR:GetRGB())
	local grey, white = DISABLED_FONT_COLOR, HIGHLIGHT_FONT_COLOR
	if frozen then GameTooltip:AddLine("Auras are hidden here right now.", grey.r, grey.g, grey.b) end
	for _, entry in ipairs(result and result.missing or {}) do
		local r, g, b = ClassRGB(entry.class)
		if entry.word then GameTooltip:AddDoubleLine(entry.name, entry.word, r, g, b, white.r, white.g, white.b)
		else GameTooltip:AddLine(entry.name, r, g, b) end
	end
	for _, entry in ipairs(result and result.away or {}) do
		GameTooltip:AddDoubleLine(entry.name, "out of range", grey.r, grey.g, grey.b, grey.r, grey.g, grey.b)
	end
	local first = result and result.missing[1]
	local db = DB()
	if first and db and db.buffsClick and not frozen then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Click: " .. (first.word and (first.word .. " on ") or "") .. first.name, grey.r, grey.g, grey.b)
	end
	GameTooltip:Show()
end

local function BuildButton(key)
	if buttons[key] or InCombatLockdown() then return buttons[key] end
	local button = CreateFrame("Button", "SpookieUIGroupBuff" .. key:gsub("buff:", ""), UIParent, "SecureActionButtonTemplate")
	button:RegisterForClicks("AnyUp", "AnyDown") -- rulebook: press or release by ActionButtonUseKeyDown
	button:SetFrameStrata("MEDIUM")
	button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	button:SetScript("OnEnter", function(self) Guard(Tooltip)(self, key) end)
	button:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	button:Hide()
	buttons[key] = button
	return button
end

-- The button over a row's icon, armed for the next one in range (out of combat only).
local function Arm(key, entry)
	if InCombatLockdown() or not Reminders.Calm() then return end
	local db = DB()
	local row = Stack.Row(key)
	local button = buttons[key]
	if not (db and db.buffsClick and entry and entry.spell and row and row:IsShown() and not frozen) then
		if button then Stack.Release(button) button:Hide() button:ClearAllPoints() end
		return
	end
	button = BuildButton(key)
	button:SetAttribute("type", "spell")
	button:SetAttribute("spell", entry.spell)
	button:SetAttribute("unit", entry.unit)
	-- Above the row's own mouse area (a child of the row): counted from the row's level (rulebook "Frame levels").
	button:SetFrameLevel(row:GetFrameLevel() + 5)
	button:Show()
	-- Placed over the icon, not anchored to the row: the stack stays free in combat (UI/AlertStack.lua header).
	if not Stack.Cover(button, key) then button:Hide() end
end
GB.Arm = Arm

local hits = {} -- key -> a plain mouse area over the icon (the tooltip when the click is off)
local function EnsureHit(key)
	local row = Stack.Row(key)
	if not row or hits[key] then return end
	local hit = CreateFrame("Frame", nil, row)
	hit:SetAllPoints(row.edge)
	hit:EnableMouse(true)
	hit:SetScript("OnEnter", function(self) Guard(Tooltip)(self, key) end)
	hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	hits[key] = hit
end

local function Text(family, result)
	local count = #result.missing
	if not IsInGroup() then return family.short .. " missing" end
	return ("%s missing on %d"):format(family.short, count)
end

local function AurasSecret()
	if ns.Consumables and ns.Consumables.AurasSecret then return ns.Consumables.AurasSecret() end
	return false
end

local function Update()
	local db = DB()
	if not db then return end
	local mine = GB.Mine()
	-- In an instance only (Reminders.InInstance; the user, 2026-11-08): no buff rows while questing in a group.
	if not (db.buffsMissing and Reminders.Calm() and Reminders.InInstance and Reminders.InInstance()) or #mine == 0 then
		for _, key in ipairs(KEYS) do Reminders.Put(key, nil) end
		for _, button in pairs(buttons) do if not InCombatLockdown() then button:Hide() button:ClearAllPoints() end end
		return
	end
	frozen = AurasSecret()
	wipe(watched)
	for _, family in ipairs(mine) do for id in pairs(family.auras) do watched[id] = true end end
	local roster = not frozen and GB.Roster() or nil
	local colors = Reminders.Colors
	for _, family in ipairs(mine) do
		if roster then state[family.key] = GB.Missing(roster, family) end
		local result = state[family.key]
		if result and #result.missing > 0 then
			local ok, icon = pcall(C_Spell.GetSpellTexture, result.missing[1].spell or (family.cast and family.cast[1]) or family.might[1])
			Reminders.Put(family.key, { text = Text(family, result), color = frozen and colors.GREY or colors.YELLOW,
				icon = ok and icon or Reminders.Samples()[family.key].icon })
		else
			Reminders.Put(family.key, nil)
		end
		if Stack.Get(family.key) then EnsureHit(family.key) end
		Arm(family.key, result and result.missing[1])
	end
end
GB.Update = function() Guard(Update)() end

local Queue = ns.Debounce(0.3, Guard(function() Update() end))

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, unit, info)
	if event == "UNIT_AURA" then
		if not (GroupUnit(unit) and Relevant(unit, info)) then return end
	elseif event == "PLAYER_REGEN_DISABLED" then
		GB.Combat(true)
		-- The rows are gone in combat: nobody's buffs are read until it ends.
		events:UnregisterEvent("UNIT_AURA")
		return
	elseif event == "PLAYER_REGEN_ENABLED" then
		events:RegisterEvent("UNIT_AURA")
	end
	Queue()
end))

function GB.Combat(on)
	if on then
		for _, button in pairs(buttons) do
			if not InCombatLockdown() then
				button:Hide()
				button:ClearAllPoints()
			end
		end
	end
end

local function Refresh(db)
	events:UnregisterAllEvents()
	local _, class = UnitClass("player")
	if not (db and db.buffsMissing and GB.CASTERS[class or ""]) then return end
	for _, event in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD" }) do events:RegisterEvent(event) end
	-- UNIT_AURA out of combat, kept only for the group's units and a change of a watched buff (coalesced 0.3 s).
	if not InCombatLockdown() then events:RegisterEvent("UNIT_AURA") end
end

if Reminders and Reminders.Register then
	Reminders.Register({ keys = KEYS, update = Update, refresh = Refresh, combat = GB.Combat })
end

-- The self-test: the class's first row forced to its sample, its button armed on the player.
function GB.Test(on)
	local mine = GB.Mine()
	local family = mine[1]
	if not family then return nil end
	Reminders.Force(family.key, on)
	if on then
		EnsureHit(family.key)
		local spell = family.blessing and (Highest(family.might) or Highest(family.wisdom)) or Highest(family.cast)
		local db = DB()
		if db and db.buffsClick then
			state[family.key] = { missing = { { unit = "player", name = ns.PlayerName(), spell = spell } }, away = {} }
			Arm(family.key, state[family.key].missing[1])
		end
	elseif buttons[family.key] and not InCombatLockdown() then
		buttons[family.key]:Hide()
	end
	return family.key
end

GB.Buttons = function() return buttons end
GB.State = function() return state end
GB.Frozen = function() return frozen end
GB.Tooltip = Tooltip
