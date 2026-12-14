-- Combat > Damage meter: Blizzard's built-in meter with nicer row text, an optional bar texture, a detail tooltip
-- on the spell rows of a player's breakdown, and (as an experiment) "Current" instead of "Overall" at login.
--
-- From Blizzard's source for client 1.60.1 (Blizzard_DamageMeter, see docs/ROADMAP.md):
--   * Rows are pooled Buttons whose text is two FontStrings, Name and Value (row:GetName() returns the FontString,
--     not a frame name). Each window's ScrollBox initialises its rows; its OnInitializedFrame callback applies our
--     font and texture after Blizzard's Init (no hook on the row mixins: build 70291, see the rulebook). Widget
--     calls only; no field is written on a row.
--   * What the game knows about one spell is: total, per second, overkill, avoidable, deadly, and one target.
--     There are no cast, hit, crit or miss counts anywhere in C_DamageMeter, and addons get no combat log on this
--     client - so that part of the wish list cannot be built.
--   * All amounts are secret while in combat. The tooltip shows them only when they are plain numbers.
--   * The default session type is hard-coded to Overall and saved per character. The only way to switch is
--     DamageMeter:SetSessionWindowSessionID, which makes addon code write into the meter's own window data; the
--     meter then reads that while handling secret combat numbers. Tried as an experiment and seen live 2026-09-22:
--     "attempt to compare field sourceDisplayType (a secret number value, while execution tainted by SpookieUI)"
--     in DamageMeterEntry.lua:96 on every refresh. Not possible from an addon on this client; the option is gone.

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "damageMeter"
local BLIZZARD = Style.BLIZZARD_TEXTURE
local db

local issecretvalue = issecretvalue or function() return false end
local spellData = setmetatable({}, { __mode = "k" }) -- spell row -> the combatSpell it was last given
local hookedRows = setmetatable({}, { __mode = "k" })

local function Active()
	return db and db.enabled
end

local Guard = ns.Guard("damage meter")

local function Number(value)
	if type(value) == "number" and not issecretvalue(value) then return value end
end

--------------------------------------------------------------------------------
-- Row style
--------------------------------------------------------------------------------

-- Blizzard's own font of each text, read before it is first changed, so "Default" puts it back.
local originalFont = setmetatable({}, { __mode = "k" })

-- The settings generation each row was styled in. Blizzard never sets a row's fonts or bar texture after it is
-- made (DamageMeterEntry.lua: Init only writes values, UpdateStyle only anchors), but the ScrollBox re-initialises
-- rows on every redraw: a row already in the current look is skipped (Naowh study 2026-10-06, finding 10). RestyleAll starts a
-- new generation.
local rowStamps = setmetatable({}, { __mode = "k" })
local styleGeneration = 1

-- anyName: the text holds a player's name (row.Name): a family with every alphabet, never one file (report 2026-10-21:
-- a Cyrillic name in boxes where one file was set). Blizzard's look back is its own font object, a family too.
local function StyleText(text, font, flags, size, anyName)
	if type(text) ~= "table" or not text.SetFont then return end
	if not originalFont[text] then
		local file, fontSize, textFlags = text:GetFont()
		local okO, object = pcall(text.GetFontObject, text)
		originalFont[text] = { file, fontSize, textFlags or "",
			object = okO and not issecretvalue(object) and type(object) == "table" and object or nil }
	end
	if font ~= BLIZZARD then
		if anyName then Style.SetFontAllAlphabets(text, font, size, flags) else Style.SetFont(text, font, size, flags) end
		if flags then -- "Default" (nil) keeps Blizzard's own outline and shadow
			text:SetShadowColor(0, 0, 0, flags ~= "" and 0 or 1)
			text:SetShadowOffset(1, -1)
		end
	else
		local original = originalFont[text]
		-- the object itself when it is what the text drew with (its file and size), else the file as read
		local object = original.object
		local okF, oFile, oSize
		if object then okF, oFile, oSize = pcall(object.GetFont, object) end
		if okF and oFile == original[1] and oSize == original[2] then
			pcall(text.SetFontObject, text, object)
		elseif original[1] then
			text:SetFont(original[1], original[2], original[3])
		end
	end
end

-- One row's look from the settings (nil: Blizzard's): its two texts and its bar. The live rows (StyleRow) and the
-- page's preview rows (below) both go through here, so the preview is drawn by the same rules. Off means Blizzard's
-- look: the rows get their own font and bar back (quality sweep 2026-09-28: they were restyled while the module was
-- off). fallback: a bar texture for a bar that has none of Blizzard's (the preview's own StatusBar, when the meter's
-- atlas is missing); the live rows keep the one their XML gave them.
local METER_BAR = "UI-HUD-CoolDownManager-Bar" -- the meter's own bar (DamageMeterEntry.xml)
local function StyleParts(name, value, bar, settings, fallback)
	local on = settings and settings.enabled
	local flags = Style.Flags(settings and settings.fontOutline)
	local font = on and settings.font or BLIZZARD
	local texture = on and Style.OwnMedia(settings.texture, BLIZZARD) or BLIZZARD -- another addon's while it is off: Blizzard's
	local size = settings and settings.fontSize
	StyleText(name, font, flags, size, true)
	StyleText(value, font, flags, size)
	if bar and bar.SetStatusBarTexture then
		if texture ~= BLIZZARD then
			bar:SetStatusBarTexture(texture)
		elseif C_Texture.GetAtlasInfo(METER_BAR) then
			bar:SetStatusBarTexture(METER_BAR)
		elseif fallback then
			bar:SetStatusBarTexture(fallback)
		end
	end
end

local function StyleRow(row)
	if not row or row:IsForbidden() then return end
	if rowStamps[row] == styleGeneration then return end
	rowStamps[row] = styleGeneration
	StyleParts(row.Name or (row.GetName and row:GetName()), row.Value or (row.GetValue and row:GetValue()),
		row.GetStatusBar and row:GetStatusBar(), db)
end

-- Every row that exists right now, in every meter window: for a settings change to show at once, not only on
-- rows the meter builds later.
local function RestyleAll()
	styleGeneration = styleGeneration + 1
	if not (DamageMeter and DamageMeter.ForEachSessionWindow) then return end
	pcall(DamageMeter.ForEachSessionWindow, DamageMeter, function(window)
		local box = window and window.GetScrollBox and window:GetScrollBox()
		if box and box.ForEachFrame then box:ForEachFrame(function(row) pcall(StyleRow, row) end) end
		local pinned = window and window.GetLocalPlayerEntry and window:GetLocalPlayerEntry()
		if pinned then pcall(StyleRow, pinned) end
		local source = window and window.GetSourceWindow and window:GetSourceWindow()
		local spells = source and source.GetScrollBox and source:GetScrollBox()
		if spells and spells.ForEachFrame then spells:ForEachFrame(function(row) pcall(StyleRow, row) end) end
	end)
end

--------------------------------------------------------------------------------
-- Spell details
--------------------------------------------------------------------------------

local function Compact(value)
	if value >= 1e6 then return ("%.2fm"):format(value / 1e6) end
	if value >= 1e4 then return ("%.1fk"):format(value / 1e3) end
	return ("%d"):format(value)
end

local function ShowSpellTooltip(row)
	if not (Active() and db.spellDetails) then return end
	local spell = spellData[row]
	if not spell then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	local name = Number(spell.spellID) and C_Spell.GetSpellName(spell.spellID)
	GameTooltip:AddLine(name or "Spell", 1, 1, 1)

	local total, perSecond = Number(spell.totalAmount), Number(spell.amountPerSecond)
	if not total then
		GameTooltip:AddLine("Numbers are hidden by the game while you are in combat.", 0.52, 0.54, 0.57, true)
		GameTooltip:Show()
		return
	end
	GameTooltip:AddDoubleLine("Total", Compact(total), 0.86, 0.87, 0.88, 1, 1, 1)
	if perSecond then GameTooltip:AddDoubleLine("Per second", Compact(perSecond), 0.86, 0.87, 0.88, 1, 1, 1) end
	local sourceTotal = Number(row.sessionTotalValue) or Number(spell.sessionTotalAmount)
	if sourceTotal and sourceTotal > 0 then
		GameTooltip:AddDoubleLine("Share", ("%.1f%%"):format(total / sourceTotal * 100), 0.86, 0.87, 0.88, 1, 1, 1)
	end
	local overkill = Number(spell.overkillAmount)
	if overkill and overkill > 0 then GameTooltip:AddDoubleLine("Overkill", Compact(overkill), 0.86, 0.87, 0.88, 1, 1, 1) end

	local details = spell.combatSpellDetails
	local targetName = details and details.unitName
	local targetAmount = details and Number(details.amount)
	-- Only when the game names a target: the Forever client hands an empty name and 0 for most spells.
	if type(targetName) == "string" and not issecretvalue(targetName) and targetName ~= "" and targetAmount and targetAmount > 0 then
		GameTooltip:AddDoubleLine("Most on", ("%s  %s"):format(targetName, Compact(targetAmount)), 0.86, 0.87, 0.88, 1, 1, 1)
	end
	if spell.isAvoidable == true then GameTooltip:AddLine("Avoidable damage", 1, 0.65, 0.2) end
	if spell.isDeadly == true then GameTooltip:AddLine("Dealt a killing blow", 1, 0.35, 0.3) end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Hooks: each window's ScrollBox, not the row mixins
--------------------------------------------------------------------------------

-- Rulebook "hooksecurefunc on a Blizzard manager frame broke its own event handler (build 70291)": no hook on
-- DamageMeterEntryMixin / DamageMeterSpellEntryMixin methods. Every row of a window is initialised by its ScrollBox
-- (session window: InitEntry -> Init; source window: Init, then SetStyle -> UpdateStyle), and the ScrollBox fires
-- OnInitializedFrame right after that initializer. Blizzard's other Init path (UpdateExistingDataProvider, rows
-- already on screen) keeps the row and mutates the same element table in place, so nothing is lost there.
-- The pinned own-player row (LocalPlayerEntry) is outside the ScrollBox: its OnShow covers it.
local attached = setmetatable({}, { __mode = "k" }) -- ScrollBox or row -> true once followed

local function OnSourceRow(_, row)
	if Active() then StyleRow(row) end
end

local function OnSpellRow(_, row, combatSpell)
	if row:IsForbidden() then return end
	-- Kept only while the tooltip can show it: off, the callback (it stays until /reload) stores nothing.
	spellData[row] = (Active() and db.spellDetails) and combatSpell or nil
	if not hookedRows[row] then
		hookedRows[row] = true
		row:HookScript("OnEnter", Guard(ShowSpellTooltip))
		row:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end
	if Active() then StyleRow(row) end
end

local function Follow(box, fn)
	if not box or attached[box] or not (box.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event) then return end
	local event = ScrollBoxListMixin.Event.OnInitializedFrame
	if not event then return end
	if not next(attached) then ns.Features.Hooked({ "damageMeter" }, function() return Active() and true or false end) end
	attached[box] = true
	box:RegisterCallback(event, Guard(fn), attached)
	-- Rows already on screen (a window made before this ran).
	if box.ForEachFrame then
		box:ForEachFrame(function(row, elementData) pcall(fn, nil, row, elementData) end)
	end
end

-- Windows can be added later (the meter's settings menu makes a second and third one), so this runs again on the
-- meter's events and after a mouse click; a window already followed costs one table lookup.
local function AttachWindows()
	if not (DamageMeter and DamageMeter.ForEachSessionWindow) then return end
	pcall(DamageMeter.ForEachSessionWindow, DamageMeter, function(window)
		Follow(window.GetScrollBox and window:GetScrollBox(), OnSourceRow)
		local source = window.GetSourceWindow and window:GetSourceWindow()
		Follow(source and source.GetScrollBox and source:GetScrollBox(), OnSpellRow)
		local pinned = window.GetLocalPlayerEntry and window:GetLocalPlayerEntry()
		if pinned and not attached[pinned] and pinned.HookScript then
			attached[pinned] = true
			pinned:HookScript("OnShow", Guard(function(row) if Active() then StyleRow(row) end end))
		end
	end)
end

-- The meter's events and every mouse click, only while the restyle is on (Refresh): made at the start, which also
-- follows the windows there are by then. A window made while it is off is followed when it is turned on again.
local WATCH_EVENTS = { "PLAYER_ENTERING_WORLD", "DAMAGE_METER_COMBAT_SESSION_UPDATED", "DAMAGE_METER_RESET",
	"DAMAGE_METER_CURRENT_SESSION_UPDATED", "GLOBAL_MOUSE_UP" }
local watcher

local function Start(settings)
	db = settings
	if watcher then return end
	watcher = CreateFrame("Frame")
	watcher:SetScript("OnEvent", function(_, event)
		if event == "GLOBAL_MOUSE_UP" then
			-- A new window is made inside the menu click and fills its rows there; Follow styles those rows.
			C_Timer.After(0, AttachWindows)
		else
			AttachWindows()
		end
	end)
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local RedrawPreview -- the page's preview window (below): a font or texture change redraws it in place

local function Refresh(settings)
	db = settings
	db.currentAtLogin = nil -- the removed experiment, in case an old setting still carries it
	if RedrawPreview then RedrawPreview() end
	if not watcher then Start(settings) end
	for _, event in ipairs(WATCH_EVENTS) do
		if db.enabled then pcall(watcher.RegisterEvent, watcher, event) else pcall(watcher.UnregisterEvent, watcher, event) end
	end
	-- Off: the rows get Blizzard's look back (RestyleAll), and the hooks already on the windows do nothing (Active).
	if db.enabled then AttachWindows() end
	RestyleAll()
end

local function FontChoices()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = BLIZZARD, label = "Default" })
	return fonts
end

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Damage meter",
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { font = "blizzard" },
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		font = Style.GAME_FONT, fontSize = 11, fontOutline = "none",
		texture = BLIZZARD,
		spellDetails = true,
	},
	-- Lazy start (Core.lua def.Start): no event and no hook on Blizzard's meter windows until the restyle was on. Its
	-- callbacks and HookScripts on the windows stay until /reload. The registry's spell details row has no switch of its
	-- own, so the restyle's switch says when the module is active.
	Start = Start,
	Active = function(settings) return settings.enabled == true end,
	-- Its first start follows Blizzard's meter windows (ScrollBox callbacks, HookScripts on their rows): never in the middle
	-- of a fight, so one asked for in combat waits for its end (Core.lua def.secure).
	secure = true,
	Refresh = Refresh,
})

local function FontChosen(settings) return settings.font ~= BLIZZARD end

--------------------------------------------------------------------------------
-- The page's preview: a meter window of our own in Blizzard's look (0.97.9: always drawn, Test mode animates it)
--------------------------------------------------------------------------------
-- Built as Blizzard's session window is (Blizzard_DamageMeter, client 1.60.1: DamageMeterSessionWindow.xml,
-- DamageMeterEntry.xml/.lua, DamageMeterSettingsDropdownButton.xml, Blizzard_Menu Mainline MenuTemplates), with its
-- numbers and art, so the page shows what the restyle changes on the real thing. Blizzard's meter is a Blizzard
-- window: nothing here opens, fills, reads or touches it (rulebook "Blizzard windows").
--   * The title bar: "ui-damagemeters-header-bar", 32 high, the window's width; the session timer (GameFontNormalMed1,
--     "[00:31] ", only while a fight runs - here while Test mode runs) at 1, -9; the type dropdown's arrow
--     ("common-dropdown-a-button-shadowless", 25 x 25 button) after it and the type's name "Damage Done"
--     (DAMAGE_METER_TYPE_DAMAGE_DONE, GameFontNormalMed1 gold); at the right the minimize button
--     ("ui-questtrackerbutton-collapse-all", 18 x 19 at -3, -5), the settings button (27 x 27,
--     "common-dropdown-a-button-settings-shadowless") and the session dropdown (18 x 18 on "common-dropdown-c-button",
--     "O" for Overall: DAMAGE_METER_OVERALL_SESSION_SHORT). All plain textures of ours: nothing is clickable.
--   * The window's background "damagemeters-background" at 0.5 (Edit Mode's default background transparency 50).
--   * Five rows (Default style, bar icons on, class colours on - Edit Mode's preset), 5 in from the left and 1 from the
--     right under the header: the class icon (GetClassAtlas: "classicon-<class>", 24 x 24 there, the row's height
--     here) at the left; the bar from the icon's right, 1 in at top and bottom, 4 from the right, on
--     "ui-damagemeters-bar-shadowbg" and "ui-damagemeters-bar-shadowedge" 2 out; "1. Spookie" (DAMAGE_METER_SOURCE_NAME)
--     at 2 and the value 3 from the right, both NumberFontNormal; the bar in its class colour.
--   * The value in the meter's Complete numbers (DAMAGE_METER_ENTRY_FORMAT_COMPLETE "%s (%s) %d%%": the total, per
--     second and share of the fight, AbbreviateLargeNumbers), the user's own format (2026-10-21: "...").
--   * Font, size, outline and bar texture through StyleParts: the very rules the live rows are restyled by.
-- Rows are 17 high and 2 apart here (the meter's bar height and spacing are Edit Mode settings; 25 and 4 by default):
-- the window, 300 x 133, fits the 150-high strip. Each atlas is looked up when drawn (C_Texture.GetAtlasInfo), with a
-- plain fallback. Test mode only animates it: the stand-in fight starts at 30 s and one ticker grows it by 1 s a
-- second - the totals climb, the order and every share hold, the timer counts.
local STAND_INS = {
	{ name = "Spookie", class = "HUNTER", dps = 612.3 },
	{ name = "Brokk", class = "WARRIOR", dps = 504 },
	{ name = "Liandra", class = "MAGE", dps = 496.3 },
	{ name = "Zul'ka", class = "SHAMAN", dps = 207 },
	{ name = "Tobi", class = "PRIEST", dps = 68 },
}
local FIGHT_FROM = 30
local PREVIEW_HEIGHT = 150
local WIN_W, HEADER_H, ROW_H, ROW_GAP = 300, 32, 17, 2
local INSET_L, INSET_R, INSET_TOP, INSET_BOTTOM = 5, 1, 2, 6 -- the ScrollBox's anchors under the header
local WIN_H = HEADER_H + INSET_TOP + #STAND_INS * ROW_H + (#STAND_INS - 1) * ROW_GAP + INSET_BOTTOM
local BACKGROUND_ALPHA = 0.5
local CLASS_ICONS = "Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES"
local fightLength = FIGHT_FROM
local testTicker
-- Every holder the preview was built on (the options window's strip; a self-test or the harness may build it on frames
-- of their own), kept weakly: the visible ones are drawn.
local previewHolders = setmetatable({}, { __mode = "k" })

-- The settings: the started module's, else the saved ones (the page's preview may draw before the module starts).
local function Settings()
	if db then return db end
	local ok, settings = pcall(ns.GetDB, MODULE_ID)
	return ok and type(settings) == "table" and settings or nil
end

local function Short(value)
	value = math.floor(value + 0.5)
	if type(AbbreviateLargeNumbers) == "function" then
		local ok, text = pcall(AbbreviateLargeNumbers, value)
		if ok and type(text) == "string" and not issecretvalue(text) then return text end
	end
	return Compact(value)
end

local function Format(name, fallback)
	local value = _G[name]
	return type(value) == "string" and not issecretvalue(value) and value or fallback
end

-- An atlas on a texture when this client has it; false when not (the caller's fallback).
local function Atlas(texture, atlas, useSize)
	local ok, info = pcall(C_Texture.GetAtlasInfo, atlas)
	if not (ok and info) then return false end
	texture:SetAtlas(atlas, useSize and true or false)
	return true
end

local function MeterText(parent, template)
	local ok, fs = pcall(parent.CreateFontString, parent, nil, "OVERLAY", template)
	if not ok or type(fs) ~= "table" then fs = parent:CreateFontString(nil, "OVERLAY") Style.SetFont(fs, Style.GAME_FONT, 13, "") end
	return fs
end

local function ClassIcon(texture, class)
	if Atlas(texture, "classicon-" .. class:lower()) then return end
	local coords = type(CLASS_ICON_TCOORDS) == "table" and CLASS_ICON_TCOORDS[class]
	texture:SetTexture(CLASS_ICONS)
	if type(coords) == "table" and type(coords[1]) == "number" then texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4]) end
end

local function BuildHeader(window)
	local header = window:CreateTexture(nil, "BACKGROUND", nil, 1)
	header:SetPoint("TOPLEFT")
	header:SetPoint("TOPRIGHT")
	header:SetHeight(HEADER_H)
	if not Atlas(header, "ui-damagemeters-header-bar") then header:SetColorTexture(0, 0, 0, 0.6) end
	window.header = header
	local timer = MeterText(window, "GameFontNormalMed1")
	timer:SetPoint("TOPLEFT", header, "TOPLEFT", 1, -9)
	timer:SetJustifyH("LEFT")
	timer:SetText("")
	window.timer = timer
	-- the type dropdown (WowStyle1ArrowDropdownTemplate, 25 x 25, its arrow centred 2 down) at the timer's right
	local typeButton = CreateFrame("Frame", nil, window)
	typeButton:SetSize(25, 25)
	typeButton:SetPoint("TOPLEFT", timer, "TOPRIGHT", 0, 6)
	local arrow = typeButton:CreateTexture(nil, "ARTWORK")
	arrow:SetPoint("CENTER", 0, -2)
	if not Atlas(arrow, "common-dropdown-a-button-shadowless", true) then arrow:Hide() end
	window.arrow = arrow
	-- the right end: minimize, settings, session
	local minimize = window:CreateTexture(nil, "ARTWORK")
	minimize:SetSize(18, 19)
	minimize:SetPoint("TOPRIGHT", header, "TOPRIGHT", -3, -5)
	if not Atlas(minimize, "ui-questtrackerbutton-collapse-all") then minimize:Hide() end
	local settingsButton = CreateFrame("Frame", nil, window)
	settingsButton:SetSize(27, 27)
	settingsButton:SetPoint("RIGHT", minimize, "LEFT", -2, -2)
	local gear = settingsButton:CreateTexture(nil, "ARTWORK")
	gear:SetAllPoints()
	if not Atlas(gear, "common-dropdown-a-button-settings-shadowless") then gear:Hide() end
	local session = CreateFrame("Frame", nil, window)
	session:SetSize(18, 18)
	session:SetPoint("RIGHT", settingsButton, "LEFT", -2, 3)
	local sessionBack = session:CreateTexture(nil, "BACKGROUND")
	sessionBack:SetPoint("TOPLEFT", -7, 7)
	sessionBack:SetPoint("BOTTOMRIGHT", 7, -7)
	if not Atlas(sessionBack, "common-dropdown-c-button") then sessionBack:Hide() end
	local sessionName = MeterText(session, "GameFontNormalMed1")
	sessionName:SetPoint("TOPLEFT")
	sessionName:SetPoint("BOTTOMRIGHT")
	sessionName:SetJustifyH("CENTER")
	sessionName:SetText(Format("DAMAGE_METER_OVERALL_SESSION_SHORT", "O"))
	window.sessionName = sessionName
	local typeName = MeterText(typeButton, "GameFontNormalMed1")
	typeName:SetPoint("LEFT", arrow, "RIGHT", 0, 3)
	typeName:SetPoint("RIGHT", session, "LEFT", -5, 0)
	typeName:SetJustifyH("LEFT")
	typeName:SetWordWrap(false)
	typeName:SetText(Format("DAMAGE_METER_TYPE_DAMAGE_DONE", "Damage Done"))
	window.typeName = typeName
end

local function BuildRow(window, index)
	local entry = CreateFrame("Frame", nil, window)
	entry:SetPoint("TOPLEFT", window.header, "BOTTOMLEFT", INSET_L, -(INSET_TOP + (index - 1) * (ROW_H + ROW_GAP)))
	entry:SetSize(WIN_W - INSET_L - INSET_R, ROW_H)
	local iconFrame = CreateFrame("Frame", nil, entry)
	iconFrame:SetSize(ROW_H, ROW_H)
	iconFrame:SetPoint("LEFT")
	local icon = iconFrame:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	local bar = CreateFrame("StatusBar", nil, entry)
	bar:SetPoint("LEFT", iconFrame, "RIGHT", 0, 0)
	bar:SetPoint("TOP", entry, "TOP", 0, -1)
	bar:SetPoint("BOTTOMRIGHT", entry, "BOTTOMRIGHT", -4, 1)
	bar:SetMinMaxValues(0, 1)
	bar:EnableMouse(false)
	if not C_Texture.GetAtlasInfo(METER_BAR) then bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar") end
	local shadow = bar:CreateTexture(nil, "BACKGROUND")
	shadow:SetPoint("TOPLEFT", -2, 2)
	shadow:SetPoint("BOTTOMRIGHT", 2, -2)
	if not Atlas(shadow, "ui-damagemeters-bar-shadowbg") then shadow:SetColorTexture(0, 0, 0, 0.45) end
	local edge = bar:CreateTexture(nil, "OVERLAY")
	edge:SetPoint("TOPLEFT", -2, 2)
	edge:SetPoint("BOTTOMRIGHT", 2, -2)
	if not Atlas(edge, "ui-damagemeters-bar-shadowedge") then edge:Hide() end
	bar.valueText = MeterText(bar, "NumberFontNormal")
	bar.valueText:SetPoint("RIGHT", bar, "RIGHT", -3, 0)
	bar.valueText:SetJustifyH("LEFT")
	bar.nameText = MeterText(bar, "NumberFontNormal")
	bar.nameText:SetPoint("LEFT", bar, "LEFT", 2, 0)
	bar.nameText:SetPoint("RIGHT", bar.valueText, "LEFT", -25, 0)
	bar.nameText:SetJustifyH("LEFT")
	bar.nameText:SetWordWrap(false)
	bar.icon, bar.entry = icon, entry
	ClassIcon(icon, STAND_INS[index].class)
	return bar
end

local function BuildPreview(holder)
	previewHolders[holder] = true
	local window = CreateFrame("Frame", nil, holder)
	window:SetSize(WIN_W, WIN_H)
	window:SetPoint("CENTER", holder, "CENTER", 0, 0)
	window:EnableMouse(false)
	local background = window:CreateTexture(nil, "BACKGROUND", nil, -1)
	background:SetAllPoints()
	if not Atlas(background, "damagemeters-background") then background:SetColorTexture(0, 0, 0, 1) end
	background:SetAlpha(BACKGROUND_ALPHA)
	BuildHeader(window)
	holder.meterWindow = window
	holder.meterRows = {}
	for index in ipairs(STAND_INS) do holder.meterRows[index] = BuildRow(window, index) end
end

local function Clock(seconds)
	if type(SecondsToClock) == "function" then
		local ok, text = pcall(SecondsToClock, seconds)
		if ok and type(text) == "string" and not issecretvalue(text) then return text end
	end
	return ("%02d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function DrawPreview(holder)
	if not holder.meterRows then return end
	local settings = Settings()
	local nameFormat = Format("DAMAGE_METER_SOURCE_NAME", "%d. %s")
	local valueFormat = Format("DAMAGE_METER_ENTRY_FORMAT_COMPLETE", "%s (%s) %d%%")
	local top, sum = STAND_INS[1].dps * fightLength, 0
	for _, who in ipairs(STAND_INS) do sum = sum + who.dps * fightLength end
	holder.meterWindow.timer:SetText(testTicker and ("[%s] "):format(Clock(fightLength)) or "")
	for index, who in ipairs(STAND_INS) do
		local bar = holder.meterRows[index]
		local value = who.dps * fightLength
		StyleParts(bar.nameText, bar.valueText, bar, settings, "Interface\\TargetingFrame\\UI-StatusBar")
		bar:SetStatusBarColor(ns.ClassColor(who.class, 0.6, 0.6, 0.6))
		bar:SetValue(value / top)
		bar.value = value
		-- a client string that takes other arguments than Blizzard's does: the plain format instead
		local share = math.floor(value / sum * 100 + 0.5)
		local okName, name = pcall(string.format, nameFormat, index, who.name)
		local okValue, text = pcall(string.format, valueFormat, Short(value), Short(who.dps), share)
		bar.nameText:SetText(okName and name or ("%d. %s"):format(index, who.name))
		bar.valueText:SetText(okValue and text or ("%s (%s) %d%%"):format(Short(value), Short(who.dps), share))
	end
end

local function DrawVisible()
	for holder in pairs(previewHolders) do
		if holder:IsVisible() then DrawPreview(holder) end
	end
end
RedrawPreview = DrawVisible

ns.modules[MODULE_ID].test = {
	Start = function()
		if testTicker then testTicker:Cancel() end
		fightLength = FIGHT_FROM
		local ticker
		ticker = C_Timer.NewTicker(1, Guard(function()
			if testTicker ~= ticker then return end
			fightLength = fightLength + 1
			DrawVisible()
		end))
		testTicker = ticker
		DrawVisible()
	end,
	Stop = function()
		if testTicker then testTicker:Cancel() end
		testTicker = nil
		fightLength = FIGHT_FROM
		DrawVisible()
	end,
	Shown = function()
		if not testTicker then return false end
		for holder in pairs(previewHolders) do if holder:IsVisible() then return true end end
		return false
	end,
}

-- Test seam (read only): the stand-in rows of the visible preview (else of any built one), top first:
-- { { name, class, value (the total drawn), frame (its bar: .nameText, .valueText, .icon) } }, and the window
-- (.typeName, .timer, .sessionName); empty before the preview was first built.
ns.DamageMeter = ns.DamageMeter or {}
local function PickHolder()
	local pick
	for holder in pairs(previewHolders) do
		if holder:IsVisible() then return holder end
		pick = pick or holder
	end
	return pick
end
function ns.DamageMeter.PreviewRows()
	local pick = PickHolder()
	local list = {}
	if not (pick and pick.meterRows) then return list end
	for index, bar in ipairs(pick.meterRows) do
		list[index] = { name = STAND_INS[index].name, class = STAND_INS[index].class, value = bar.value, frame = bar }
	end
	return list
end


ns.modules[MODULE_ID].page = {
	-- The meter window in Blizzard's look (above): always drawn on this page; Test mode runs its stand-in fight.
	preview = {
		height = PREVIEW_HEIGHT,
		Build = function(holder)
			BuildPreview(holder)
			DrawPreview(holder)
		end,
		OnShow = DrawVisible,
		Update = DrawVisible,
	},
	sections = {
		{ title = "Damage meter", options = {
			{ key = "enabled", label = "Enhance the damage meter", type = "check" },
		} },
		{ title = "Rows", rows = {
			{ "font" },
			{ "texture", "spellDetails" },
		}, options = {
			-- Size and Outline apply only to a font of ours: Default puts Blizzard's whole font back (StyleText).
			{ key = "font", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled", tip = "Size and Outline apply to a chosen font; Default is Blizzard's. Outline None keeps the text's shadow.",
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 8, max = 18, step = 0.5, dependsOn = "enabled", enabledIf = FontChosen },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled", enabledIf = FontChosen },
				} },
			{ key = "texture", label = "Bar texture", type = "select", width = 170, choices = Style.GetTextures, dependsOn = "enabled" },
			-- The spell breakdown section is merged into this one (options v3).
			{ key = "spellDetails", label = "Spell details on hover", type = "check", dependsOn = "enabled", tip = "Total, per second, share and overkill of a spell in a player's breakdown. The game records no casts, crits or misses." },
		} },
	},
}
