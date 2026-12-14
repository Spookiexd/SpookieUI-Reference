-- Character panel: marks equipped items that are missing an enchant (or a hunter's scope), and weapons without the
-- temporary buff their class puts on them (a rogue's poison, a shaman's weapon imbue, optionally a stone or oil).
-- Mockup and spec: docs/mockups/character-enhancements.html.
--
-- What counts as missing (vanilla content, no gems):
--   Enchants, on any item but Poor ones, when ns.EnchantRank has an enchant within reach for the slot at this level
--   (the same answer the tooltip's "Best:" gives, so marker and tooltip never disagree). A hunter's ranged slot:
--   a scope on a bow, gun or crossbow. Only without the ranking data does the old table stand in (Uncommon or better,
--   level 10+ most slots, gloves 20+, head and legs 50+, shoulders 55+).
--   A permanent enchant is read from the item link ("item:ID:ENCHANT:..."); any non-zero ENCHANT counts.
--   Weapon buffs (GetWeaponEnchantInfo), on weapons only (no fishing poles, wands or ranged weapons):
--     rogue 20+   poison on the main hand and the off hand
--     shaman 10+  weapon imbue on the main hand
--     others 20+  sharpening stone, weightstone or oil, when "Stones and oils" is on (off by default)
--
-- Best enchants in the slot tooltip (docs/mockups/character-best-enchants.html, changed to two tiers by the user):
--   ranked by ns.EnchantRank.Best for the class, For me's tree (its Weights choice, else the talent tree with the most
--   points, fewer than 5 or a tie: the class's default tree - ns.Gear.Spec), the character level (higher-level grants
--   are left out there) and PvE or PvP.
--   No enchant:        red "Missing enchant", then "Best: <name>" and "Budget: <name>".
--   A better one:      "Better enchant", then "Best: <name>" and "Budget: <name>" (Budget only if it beats yours).
--   Yours is the best: nothing. The same lines with Shift held (2026-10-06, the user: a Shift view "..."
--   1. 2. 3. made the tooltip change form every time Shift compared items - removed).
--   Budget = ns.EnchantRank.Budget: the cheapest enchant (recipe skill) worth at least half the best one.
--   Your enchant is the item link's enchant ID, scored on its own (ns.EnchantRank.Score, no reach filter) and compared
--   with the best one's score; an enchant the data does not know gets no line and no dot (report 2026-10-11).
--
-- Nothing here is protected: the slot buttons are plain ItemButtons, and the marker textures and the toggle button
-- are our own. Tooltip lines come from a TooltipDataProcessor post-call (it also runs when Blizzard refreshes the
-- slot tooltip), limited to GameTooltip while it belongs to a slot button. Shift down or up rebuilds the shown
-- tooltip with GameTooltip:RefreshData (Blizzard's own rebuild on TOOLTIP_DATA_UPDATE), not the slot's OnEnter.
--
-- Wave 4 (docs/mockups/wave4.html, Character frame): the marker lives on our own overlay frame per slot (a child of the
-- slot button, kept in a weak-keyed table - nothing is written to Blizzard's button), shared with CharacterMarks.lua.
-- One corner, one meaning (option Enchant marks): Missing = today's caution only; All = the caution, or a green dot
-- (Interface\COMMON\Indicator-Green, file 518449) when yours is the best within reach, a yellow one (518451) when a
-- better one is. The module's options page is Gear (Modules/Character/GearOptions.lua).

local _, ns = ...

local ALERT = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew" -- Blizzard's caution icon (WeeklyRewards, AuctionHouse)
local DOT_GREEN, DOT_YELLOW = 518449, 518451 -- Interface\COMMON\Indicator-Green / -Yellow (build 69893, the mockup's art)
local MIN_QUALITY = 2 -- Uncommon

local db
local issecretvalue = issecretvalue or function() return false end

-- One of this file's pieces is on: the enchant marks, the best enchants or the toggle button (each its own switch since
-- 0.89.5, when the Gear page's switch retired).
local function AnyOn()
	return db ~= nil and ((db.enchantMarks ~= nil and db.enchantMarks ~= "off") or db.bestEnchants or db.button) and true or false
end
-- The marks shown: the toggle button's hidden state counts only while the button is there to undo it (options audit
-- 2026-10-18: hidden, then the button turned off, the marks stayed away for good; CharacterMarks.lua DrawSlot too).
local function MarksShown()
	return db.shown ~= false or not db.button
end
local Guard = ns.Guard("character panel")

local Plain = ns.Plain

-- Slot buttons by frame name. kind: "armor", "main", "off" or "ranged". level: from which character level an
-- enchant is expected.
local SLOTS = {
	{ frame = "CharacterHeadSlot", kind = "armor", level = 50 },
	{ frame = "CharacterShoulderSlot", kind = "armor", level = 55 },
	{ frame = "CharacterBackSlot", kind = "armor", level = 10 },
	{ frame = "CharacterChestSlot", kind = "armor", level = 10 },
	{ frame = "CharacterWristSlot", kind = "armor", level = 10 },
	{ frame = "CharacterHandsSlot", kind = "armor", level = 20 },
	{ frame = "CharacterLegsSlot", kind = "armor", level = 50 },
	{ frame = "CharacterFeetSlot", kind = "armor", level = 10 },
	{ frame = "CharacterMainHandSlot", kind = "main", level = 10 },
	{ frame = "CharacterSecondaryHandSlot", kind = "off", level = 10 },
	{ frame = "CharacterRangedSlot", kind = "ranged", level = 10 },
}

-- Item classes (Enum.ItemClass / Enum.ItemWeaponSubclass / Enum.ItemArmorSubclass values).
local CLASS_WEAPON, CLASS_ARMOR = 2, 4
local ARMOR_SHIELD = 6
local ARMOR_MISC = 0 -- a held-in-off-hand item (INVTYPE_HOLDABLE) in the off-hand slot
local SCOPED = { [2] = true, [3] = true, [18] = true } -- bows, guns, crossbows
local NOT_MELEE = { [2] = true, [3] = true, [16] = true, [18] = true, [19] = true, [20] = true } -- ranged, thrown, wands, fishing poles

local RED, ORANGE = "red", "orange"

local slotOf = {}   -- slot button -> its SLOTS entry
local problems = {} -- slot button -> { { text, color }, ... } for what is missing now
local ranked = {}   -- slot button -> { list, budget, have, haveScore, kind } for the best-enchant lines
local shownMarkers = false
local toggle

-- The permanent enchant ID in an item link ("item:ID:ENCHANT:..."); 0 or nil for none.
local function EnchantID(link)
	return tonumber(link:match("item:%-?%d+:(%-?%d*)") or "")
end

local function PermanentEnchant(link)
	local enchant = EnchantID(link)
	return enchant ~= nil and enchant ~= 0
end

local function IsMeleeWeapon(classID, subclassID)
	return classID == CLASS_WEAPON and not NOT_MELEE[subclassID]
end

-- Can this item carry a permanent enchant, for this class?
local function Enchantable(kind, classID, subclassID, class)
	if kind == "armor" then return true end
	if kind == "main" then return IsMeleeWeapon(classID, subclassID) end
	-- Forever added off-hand enchants (Enchant Off-Hand - Superior Intellect / Excellent Spirit / Wisdom, HOLDABLE in
	-- Data/EnchantRanks.lua): held items take one too (audit 2026-10-11; they were skipped, so a caster never saw them).
	if kind == "off" then
		return IsMeleeWeapon(classID, subclassID) or (classID == CLASS_ARMOR and (subclassID == ARMOR_SHIELD or subclassID == ARMOR_MISC))
	end
	if kind == "ranged" then return class == "HUNTER" and classID == CLASS_WEAPON and SCOPED[subclassID] == true end
	return false
end

-- The weapon buff this class is expected to keep on this hand, as the tooltip words it; nil for none.
local function ExpectedBuff(kind, class, level)
	if kind ~= "main" and kind ~= "off" then return end
	if class == "ROGUE" then
		if level >= 20 then return "Missing poison" end
	elseif class == "SHAMAN" then
		if kind == "main" and level >= 10 then return "Missing weapon imbue" end
	elseif db.stonesAndOils and level >= 20 then
		return "Missing stone or oil"
	end
end

local function WeaponBuffs()
	local get = GetWeaponEnchantInfo or (C_Item and C_Item.GetWeaponEnchantInfo)
	if not get then return true, true end -- no way to know: never claim one is missing
	local hasMain, _, _, _, hasOff = get()
	return Plain(hasMain) and true or false, Plain(hasOff) and true or false
end

local function Check(button, entry, level, class, hasMain, hasOff)
	local list = problems[button]
	if list then wipe(list) else list = {} problems[button] = list end
	local id = button:GetID()
	local link = Plain((GetInventoryItemLink("player", id)))
	if not link then return list end
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	classID, subclassID = Plain(classID), Plain(subclassID)
	if not classID then return list end

	-- One rule with the tooltip (the user, 2026-09-28: some items without an enchant were marked, others not): an
	-- item that is not Poor, has no enchant, and has an enchant within reach for this level (the same ranking the
	-- tooltip's "Best:" comes from). Without the ranking data, the old level table stands in.
	if db.enchantMarks ~= "off" and Enchantable(entry.kind, classID, subclassID, class) and not PermanentEnchant(link) then
		local quality = Plain((GetInventoryItemQuality("player", id)))
		local reachable
		if ns.EnchantRank then
			reachable = ranked[button] ~= nil
		else
			reachable = level >= entry.level and quality ~= nil and quality >= MIN_QUALITY
		end
		if quality and quality >= 1 and reachable then
			list[#list + 1] = { entry.kind == "ranged" and "Missing scope" or "Missing enchant", RED }
		end
	end
	if db.enchantMarks ~= "off" and db.weaponBuffs and IsMeleeWeapon(classID, subclassID) then
		local text = ExpectedBuff(entry.kind, class, level)
		local has = entry.kind == "main" and hasMain or hasOff
		if text and not has then list[#list + 1] = { text, ORANGE } end
	end
	return list
end

--------------------------------------------------------------------------------
-- Best enchants
--------------------------------------------------------------------------------

local MIN_SPEC_POINTS = 5
local INDENT = "  "
-- A name that already says its stat needs no effect beside it.
local SAYS_STAT = { "Agility", "Stamina", "Intellect", "Spirit", "Strength", "Health", "Mana", "Stats", "Resistance",
	"Protection", "Scope" }
-- Effects whose own text only repeats the name, worded from the proc notes in Data/EnchantRanks.lua.
local EFFECTS = {
	["Crusader"] = "+100 Strength proc",
	["Grand Crusader"] = "+120 Strength proc",
	["Grand Inquisitor"] = "+200 Strength proc",
	["Fiery Weapon"] = "Fire damage proc",
	["Fiery Blaze Enchantment"] = "Fire damage proc",
	["Lifestealing"] = "Shadow damage proc",
	["Grand Arcanist"] = "Spell power and mana proc",
	["Grand Sorcerer"] = "Spell power and mana proc",
	["Insight"] = "Spirit proc",
	["Minor Speed"] = "Run speed",
}

-- "Enchant Chest - Minor Stats" -> "Minor Stats".
local function ShortName(name)
	return (name:gsub("^Enchant .- %- ", ""))
end

-- The gray text on the right, or nil when the name says enough.
local function Effect(entry, short)
	if EFFECTS[short] then return EFFECTS[short] end
	for _, word in ipairs(SAYS_STAT) do
		if short:find(word, 1, true) then return nil end
	end
	local text = entry.text
	if not text or #text > 40 or text:find("\n", 1, true) or text:lower():find(short:lower(), 1, true) then return nil end
	return text
end

-- The talent tree to rank for: For me's (its Weights choice, else the tree with the most points, else the class's
-- default - ns.Gear.Spec), so the dots and For me weigh alike. Without the gear data: the tree with the most points,
-- nil (the class's default) below 5 points or on a tie.
local function RankSpec()
	if ns.Gear and ns.Gear.Spec then
		local ok, tab = pcall(ns.Gear.Spec)
		if ok and type(tab) == "number" then return tab end
	end
	local index, _, guessed, points, tie = ns.EnchantRank.Spec()
	if guessed or tie or (points or 0) < MIN_SPEC_POINTS then return nil end
	return index
end

-- The ranking for one slot, or nil when its item takes no enchant (Poor items and non-enchantable gear).
local function Rank(button, entry, level, class, spec)
	local id = button:GetID()
	local link = Plain((GetInventoryItemLink("player", id)))
	if not link then return nil end
	local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	equipLoc, classID, subclassID = Plain(equipLoc), Plain(classID), Plain(subclassID)
	local quality = Plain((GetInventoryItemQuality("player", id)))
	if not (classID and quality and quality >= 1 and Enchantable(entry.kind, classID, subclassID, class)) then return nil end
	local list = ns.EnchantRank.Best(id, equipLoc, class, spec, level, db.bestMode)
	if not list[1] then return nil end
	local have = EnchantID(link)
	if have == 0 then have = nil end
	-- The worn enchant is scored on its own (report 2026-10-11): it used to count 0 whenever it was missing from the
	-- candidate list, and that list leaves out recipes beyond this level's reach - Armor +60 (Greater Defense, skill
	-- 225) bought at level 30 then read as worthless. An enchant the data does not know (haveScore nil) is never
	-- called worse: no "Better enchant" line and no dot.
	local haveScore = 0
	if have then
		haveScore = ns.EnchantRank.Score and ns.EnchantRank.Score(have, id, equipLoc, class, spec, level, db.bestMode) or nil
	end
	return { list = list, budget = ns.EnchantRank.Budget(list), have = have, haveScore = haveScore, kind = entry.kind }
end

local function AddEnchant(tooltip, left, entry, color, effectColor)
	local effect = Effect(entry, ShortName(entry.name))
	local r, g, b = color:GetRGB()
	if effect then
		local er, eg, eb = effectColor:GetRGB()
		tooltip:AddDoubleLine(left, effect, r, g, b, er, eg, eb)
	else
		tooltip:AddLine(left, r, g, b)
	end
end

-- "  Best: <name>": label in Blizzard gold, name in white.
local function Named(label, entry)
	return INDENT .. NORMAL_FONT_COLOR:WrapTextInColorCode(label .. ":") .. " "
		.. HIGHLIGHT_FONT_COLOR:WrapTextInColorCode(ShortName(entry.name))
end

-- printed: our "Missing ..." lines are already in the tooltip; missing: one of them is the red enchant or scope line.
local function AddBest(tooltip, owner, printed, missing)
	local rank = ranked[owner]
	if not rank then return end
	local list, top = rank.list, rank.list[1]
	local pvp = db.bestMode == "pvp" and " (PvP)" or ""
	if not rank.have and not missing then
		tooltip:AddLine(rank.kind == "ranged" and "Missing scope" or "Missing enchant", RED_FONT_COLOR:GetRGB())
		printed = true
	end
	if rank.have then
		-- Yours is as good or better, or one we do not know: say nothing.
		if not rank.haveScore or rank.haveScore >= top.score then return end
		tooltip:AddLine("Better enchant" .. pvp, NORMAL_FONT_COLOR:GetRGB())
		pvp = "" -- said once, on the header
	end
	-- With no enchant the red line is the header, so " (PvP)" goes on the first label.
	AddEnchant(tooltip, Named("Best" .. pvp, top), top, HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR)
	local budget = rank.budget
	if budget and budget.score > rank.haveScore then
		AddEnchant(tooltip, Named("Budget", budget), budget, HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR)
	end
end

-- Our overlay over a slot button: a child frame (mouse off, two levels above the button), in a weak-keyed table.
-- CharacterMarks.lua draws the item level and the BiS star on the same frame.
local overlays = setmetatable({}, { __mode = "k" })
local function Overlay(button)
	local overlay = overlays[button]
	if overlay then return overlay end
	overlay = CreateFrame("Frame", nil, button)
	overlay:SetAllPoints(button)
	overlay:SetFrameLevel(button:GetFrameLevel() + 2)
	overlay:EnableMouse(false)
	overlays[button] = overlay
	return overlay
end

-- The enchant corner: the caution (missing) and the dot (best / better within reach); at most one is shown.
local function Marker(button)
	local overlay = Overlay(button)
	if not overlay.caution then
		local marker = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
		marker:SetTexture(ALERT)
		marker:SetSize(16, 16)
		marker:SetPoint("TOPRIGHT", 3, 3)
		marker:Hide()
		overlay.caution = marker
		local dot = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
		dot:SetSize(10, 10)
		dot:SetPoint("TOPRIGHT", 1, 1)
		dot:Hide()
		overlay.dot = dot
	end
	return overlay.caution, overlay.dot
end

local function Corner(button)
	local overlay = overlays[button]
	return overlay and overlay.caution, overlay and overlay.dot
end

local function Paint(marker, color)
	if color == RED then
		marker:SetDesaturated(true)
		marker:SetVertexColor(RED_FONT_COLOR:GetRGB())
	else
		marker:SetDesaturated(false)
		marker:SetVertexColor(1, 1, 1)
	end
end

local function Collect()
	if next(slotOf) then return end
	for _, entry in ipairs(SLOTS) do
		local button = _G[entry.frame]
		if button and button.GetID then slotOf[button] = entry end
	end
end

-- Recomputes every slot and shows or hides the markers. fade: the player just clicked the toggle.
local function Update(fade)
	Collect()
	local active = AnyOn() and MarksShown()
	local level = UnitLevel("player") or 1
	local _, class = UnitClass("player")
	local hasMain, hasOff = WeaponBuffs()
	-- Ranked even with the tooltip lines off: the markers ask the same ranking whether an enchant is within reach.
	local ranking = AnyOn() and ns.EnchantRank ~= nil
	local spec = ranking and RankSpec() or nil
	local markers = {}
	local dots = active and db.enchantMarks == "all"
	for button, entry in pairs(slotOf) do
		ranked[button] = ranking and Rank(button, entry, level, class, spec) or nil
		local list = active and Check(button, entry, level, class, hasMain, hasOff) or nil
		if not active and problems[button] then wipe(problems[button]) end
		local marker, dot = Corner(button)
		local missing = list ~= nil and #list > 0
		if missing then
			marker, dot = Marker(button)
			local color = ORANGE
			for _, problem in ipairs(list) do if problem[2] == RED then color = RED end end
			Paint(marker, color)
			markers[#markers + 1] = marker
		end
		if marker then marker:SetShown(missing) end
		-- All: an enchant on the item and a ranking for it - green when it is the best within reach, else yellow; none
		-- for an enchant the data does not know (haveScore nil).
		local rank = ranked[button]
		local file = dots and not missing and rank and rank.have and rank.haveScore and rank.list[1] and (rank.haveScore >= rank.list[1].score and DOT_GREEN or DOT_YELLOW) or nil
		if file then
			marker, dot = Marker(button)
			dot:SetTexture(file)
			dot:SetAlpha(1)
		end
		if dot then dot:SetShown(file ~= nil) end
	end
	-- The one animation: markers fade in (120 ms) or out (90 ms) after a click on the toggle. Everything else changes
	-- in place.
	if fade and ns.Motion then
		if active then
			for _, marker in ipairs(markers) do marker:SetAlpha(0) end
			ns.Motion.Run(slotOf, "markerFade", 0.12, 0, function(p) for _, marker in ipairs(markers) do marker:SetAlpha(p) end end)
		else
			local fading = {}
			for button in pairs(slotOf) do
				local marker = Corner(button)
				if marker and shownMarkers then marker:Show() fading[#fading + 1] = marker end
			end
			-- Keyed: a click back within 90 ms cancels this fade, its done never hides the markers (review 0.66.1).
			ns.Motion.Run(slotOf, "markerFade", 0.09, 0, function(p) for _, marker in ipairs(fading) do marker:SetAlpha(1 - p) end end,
				function() for _, marker in ipairs(fading) do marker:Hide() marker:SetAlpha(1) end end)
		end
	else
		for _, marker in ipairs(markers) do marker:SetAlpha(1) end
	end
	shownMarkers = active and #markers > 0
end

local function PaintToggle()
	if not toggle then return end
	toggle:SetShown(db.button and true or false)
	toggle.icon:SetDesaturated(not db.shown)
	local shade = db.shown and 1 or 0.75
	toggle.icon:SetVertexColor(shade, shade, shade)
end

local function ToggleTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Gear marks", HIGHLIGHT_FONT_COLOR:GetRGB())
	GameTooltip:AddLine("Item levels, BiS stars and enchant marks on the slots.", NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	GameTooltip:AddLine(db.shown and "<Click to hide the marks>" or "<Click to show the marks>", GREEN_FONT_COLOR:GetRGB())
	GameTooltip:Show()
end

-- A square Blizzard button left of the arrow that folds the stats away (CharacterFrameRightPaneToggleButton).
local function BuildToggle()
	if toggle or not PaperDollFrame then return end
	local arrow = CharacterFrameRightPaneToggleButton or (CharacterFrame and CharacterFrame.RightPaneToggleButton)
	toggle = CreateFrame("Button", nil, PaperDollFrame)
	toggle:SetSize(28, 28)
	if arrow then
		toggle:SetPoint("RIGHT", arrow, "LEFT", -1, 0)
		toggle:SetFrameLevel(arrow:GetFrameLevel())
	elseif CharacterHandsSlot then
		toggle:SetPoint("BOTTOMRIGHT", CharacterHandsSlot, "TOPRIGHT", 4, 6)
		toggle:SetFrameLevel(CharacterHandsSlot:GetFrameLevel() + 5)
	end
	toggle:SetNormalTexture("Interface\\Buttons\\UI-SquareButton-Up")
	toggle:SetPushedTexture("Interface\\Buttons\\UI-SquareButton-Down")
	toggle:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	toggle.icon = toggle:CreateTexture(nil, "OVERLAY")
	toggle.icon:SetTexture(ALERT)
	toggle.icon:SetSize(14, 14)
	toggle.icon:SetPoint("CENTER", 0, 0)
	-- Blizzard's pressed look: the icon moves one unit right and down with the pushed texture.
	toggle:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", 1, -1) end)
	toggle:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER", 0, 0) end)
	toggle:SetScript("OnClick", Guard(function(self)
		db.shown = not db.shown
		if SOUNDKIT then PlaySound(db.shown and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF) end
		PaintToggle()
		Update(true)
		if ns.CharacterMarks then ns.CharacterMarks.Update() end
		if GameTooltip:GetOwner() == self then ToggleTooltip(self) end
	end))
	toggle:SetScript("OnEnter", ToggleTooltip)
	toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function OnItemTooltip(tooltip)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() or not AnyOn() then return end
	local owner = tooltip:GetOwner()
	if not (owner and slotOf[owner]) then return end
	local printed, missing = false, false
	local list = MarksShown() and problems[owner]
	if list then
		for _, problem in ipairs(list) do
			local color = problem[2] == RED and RED_FONT_COLOR or ORANGE_FONT_COLOR
			tooltip:AddLine(problem[1], color:GetRGB())
			printed = true
			if problem[2] == RED then missing = true end
		end
	end
	if db.bestEnchants then AddBest(tooltip, owner, printed, missing) end
end

local events = CreateFrame("Frame")
local started

local function Visible()
	return PaperDollFrame and PaperDollFrame:IsVisible()
end

events:SetScript("OnEvent", Guard(function(_, event, arg1)
	if event == "UNIT_INVENTORY_CHANGED" and arg1 ~= "player" then return end
	-- PLAYER_LEVEL_UP arrives before UnitLevel has the new level; the next frame has it.
	if event == "PLAYER_LEVEL_UP" then C_Timer.After(0, Guard(function() if Visible() then Update() end end)) return end
	if Visible() then Update() end
end))

-- What the events redraw: the marks and the best-enchant ranking. The toggle button alone draws nothing that changes
-- with the gear (Task 27).
local function MarksOn()
	return db ~= nil and ((db.enchantMarks ~= nil and db.enchantMarks ~= "off") or db.bestEnchants) and true or false
end

-- The gear events only while marks or best enchants are on and the character panel is open (audit 2026-10-08; the
-- level-up too since Task 27): the panel's OnShow redraws everything that changed while it was closed.
local watching = false
local function Watch(on)
	on = on and true or false
	if on == watching then return end
	watching = on
	if not on then events:UnregisterAllEvents() return end
	events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
	events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player") -- also fires when a poison, imbue or oil runs out
	events:RegisterEvent("PLAYER_LEVEL_UP")
	-- Talents changed: the tree the best enchants are ranked for may have too.
	if C_EventUtils and C_EventUtils.IsEventValid("TRAIT_CONFIG_UPDATED") then events:RegisterEvent("TRAIT_CONFIG_UPDATED") end
end

local function Start()
	if started then return end
	started = true
	Collect()
	BuildToggle()
	if PaperDollFrame then PaperDollFrame:HookScript("OnHide", function() Watch(false) end) end
	if PaperDollFrame then PaperDollFrame:HookScript("OnShow", Guard(function()
		Watch(MarksOn())
		Update()
		-- The markers' first-run tip (UI/Hook.lua, once per account): the first time a slot is marked.
		if shownMarkers and toggle and toggle:IsVisible() then
			ns.Hook.TipOnce("characterMarkers", {
				parent = PaperDollFrame, target = toggle, side = "top",
				text = "A marked slot is missing an enchant you could get. Mouse over it for what. This button hides the marks.",
			})
		end
	end)) end
	-- For me's Weights choice (or the talents, through the gear data) changed: rank again.
	if ns.Gear and ns.Gear.OnChange then ns.Gear.OnChange(function() if AnyOn() and Visible() then Update() end end) end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(OnItemTooltip))
	end
end

local function Refresh(settings)
	db = settings
	if AnyOn() then Start() end
	Watch(MarksOn() and Visible())
	PaintToggle()
	if started then Update() end
end

-- Test mode's stand-in gear (GearOptions.lua tests.panel, menu v3 plan 2026-10-19 Task 12): the enchant corner on one of
-- our own slot buttons, drawn with this file's marker as Enchant marks says - kind "missing" (the red caution, Missing
-- and All), "best" or "better" (the green or yellow dot, All only), nil (nothing). The toggle button's hidden state is
-- not asked: the stand-ins show what the rows draw.
local function DrawStandIn(button, kind)
	local mode = db and db.enchantMarks or "off"
	local marker, dot = Marker(button)
	local missing = kind == "missing" and mode ~= "off"
	if missing then Paint(marker, RED) marker:SetAlpha(1) end
	marker:SetShown(missing)
	local file = mode == "all" and (kind == "best" and DOT_GREEN or kind == "better" and DOT_YELLOW) or nil
	if file then dot:SetTexture(file) dot:SetAlpha(1) end
	dot:SetShown(file ~= nil)
end

-- For the Gear page (GearOptions.lua registers the module "characterPanel") and CharacterMarks.lua.
ns.CharacterEnchants = {
	DrawStandIn = DrawStandIn,
	Refresh = Refresh,
	Update = function() if started then Update() end end,
	Overlay = Overlay,
	Slots = function() Collect() return slotOf end,
	Ranked = function(button) return ranked[button] end,
	AddBest = AddBest, -- the slot tooltip's best-enchant lines, for docs/harness/enchants1011.lua
	Toggle = function() return toggle end,
	AnyOn = AnyOn,
}
