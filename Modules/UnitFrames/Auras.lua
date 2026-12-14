-- Unit frames > Buffs and debuffs: the target's, focus's and target-of-target's auras with the time left written on
-- each icon, in containers of our own that the engine fills. Debuffs and buffs are separate rows, each placed
-- above or below its frame with its own offsets.
--
-- Why not Blizzard's own aura buttons: on this client their code loads into the secure environment
-- (Blizzard_UnitFrame.toc: TargetFrameAuraButton.lua [LoadIntoEnvironment secure]); they are not reachable from an
-- addon, and aura data is secret in combat ("Auras cannot be accessed when secret"). The 12.1 engine offers the
-- other way round instead: an "AuraContainer" intrinsic frame (Blizzard_AuraContainer, whose toc says its templates
-- are meant "to be instantiated by external code") that reads the auras itself and drives regions we hand it -
-- icon, cooldown swipe, duration text, stack count, dispel border. Nothing here reads an aura. Facts and line
-- numbers: read from Blizzard's source 2026-09-23 (Blizzard_CustomAuraContainer.lua, Blizzard_CustomAuraButton.lua,
-- Blizzard_AuraContainerFlowLayout.lua, Blizzard_AuraContainerShared.lua).
--   * CreateFrame("AuraContainer", name, parent, "CustomAuraContainerTemplate"), then SetUnit(unit) and
--     AddAuraGroup(key, "HARMFUL"|"HELPFUL", { initializeFrame, maxFrameCount, sortMethod, layout }).
--   * The engine creates the buttons and calls initializeFrame(button) once per button through securecallfunction;
--     the regions we create there are registered with SetIcon, SetDurationCooldown, SetDurationText,
--     SetApplicationCount, AddDispelTypeTexture. After PLAYER_ENTERING_WORLD the buttons are closed to addon code
--     while auras are secret, so a button's regions and their anchors are decided at load. Font, size and colour of
--     the texts can still be set out of combat.
--   * The time's text comes from a SecondsFormatter of ours (C_StringUtil.CreateSecondsFormatter) handed to the
--     button as the duration text's formatter: "24s", "3m", "2h" without the engine default's spaces.
--   * Sizes and spacing go through SetAuraGroupLayout and SetFlowLayoutMaximumLineSize, which stay open.
--   * Blizzard's own aura rows are hidden while ours replace them, through public setters and post-hooks only: see
--     "Blizzard's own rows" below (fixed 2026-10-05, both rows showed). /spookie auraprobe prints what it found.

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "auras"
local db

local Guard = ns.Guard("buffs and debuffs")

local function Supported()
	return C_AuraContainerUtil ~= nil and AuraContainerSortMethod ~= nil and C_StringUtil and C_StringUtil.CreateSecondsFormatter ~= nil
end

--------------------------------------------------------------------------------
-- Containers: one per unit and kind
--------------------------------------------------------------------------------

-- kind: "debuffs" or "buffs"; each has its own settings block db[kind] = { shown, side, x, y }.
local ROWS = {
	{ unit = "target", frame = "TargetFrame", kind = "debuffs", filter = "HARMFUL" },
	{ unit = "target", frame = "TargetFrame", kind = "buffs", filter = "HELPFUL" },
	{ unit = "focus", frame = "FocusFrame", kind = "debuffs", filter = "HARMFUL" },
	{ unit = "focus", frame = "FocusFrame", kind = "buffs", filter = "HELPFUL" },
	{ unit = "targettarget", frame = "TargetFrameToT", kind = "debuffs", filter = "HARMFUL", small = true },
}

local StyleOwnBuffs -- defined with the own-buffs section below
local containers = {} -- row -> AuraContainer
local split = {} -- row -> true while its own and others' groups show, false while one plain group does (a far unit)
-- every region we made: { fontString, small, kind = "duration"|"count" }, { icon, row, own }, { border, row, own } (a
-- line border), { swipe }, or { dispel, row, own } (Blizzard's dispel-type frame)
local regions = {}
local formatter, colorCurve

-- Each row's own settings block: db.debuffs, db.buffs or db.tot.
local function RowSettings(row)
	return row.small and db.tot or db[row.kind]
end

-- Your own auras and everyone else's are two aura groups in the same container, told apart by the engine through
-- the filter string ("HARMFUL|PLAYER" and "HARMFUL|!PLAYER": Blizzard_FrameXMLUtil/AuraUtil.lua, the "!" prefix
-- negates a component), so each can have its own size and border and the others can be greyed. The target of
-- target's small row stays one group. Falls back to one group if this client's AuraUtil rejects the negation.
-- 0.99.2 took the split out after a party member on another continent showed every aura in both groups (2026-10-21);
-- it is back with a guard: while the row's unit is not visible the row shows one group with the plain filter (see
-- "Far units" in the module section below; rulebook "Your own auras apart from others' in an AuraContainer").
-- Asked when a row is built; the row keeps the groups it was built with (rowGroups), so Apply and the far-unit guard
-- never name a group the container does not have.
local function SplitSupported()
	local ok, valid = pcall(function() return AuraUtil and AuraUtil.IsValidFilterString and AuraUtil.IsValidFilterString("HARMFUL|!PLAYER") end)
	return ok and valid == true
end

-- The aura groups of a row: { key, filter, own }; the own group lays out first.
local rowGroups = {} -- row -> the groups Build declared
local function Groups(row)
	if rowGroups[row] then return rowGroups[row] end
	if row.small or not SplitSupported() then return { { key = row.kind, filter = row.filter, own = false, all = true } } end
	return {
		{ key = row.kind .. ":own", filter = row.filter .. "|PLAYER", own = true },
		{ key = row.kind, filter = row.filter .. "|!PLAYER", own = false },
	}
end

local function IconSize(row, own)
	if row.small then return db.smallSize end
	local settings = RowSettings(row)
	return own and settings.ownSize or settings.size
end

-- Others' icons: greyed and a little dimmer when the row asks for it (never your own, never the small row), and
-- only on a unit you can attack: on a friendly target nothing is "competing" with yours, so everything shows as
-- it is (screenshot 2026-09-24). Whether you have an aura on it cannot be read safely (aura data is secret in
-- combat), and the icons are closed in combat anyway, so the greying is re-evaluated when the target changes
-- and when combat ends.
-- During a restyle pass the answer is worked out once per unit (dimPass; audit 2026-10-08), not once per icon.
local dimPass
local function Dimmed(row, own)
	if own or row.small or RowSettings(row).othersDim ~= true then return false end
	local known = dimPass and dimPass[row.unit]
	if known ~= nil then return known end
	local ok, canAttack = pcall(UnitCanAttack, "player", row.unit)
	local answer = ok and canAttack == true
	if dimPass then dimPass[row.unit] = answer end
	return answer
end

-- "24s", "3m", "2h": one unit, one letter, no space, seconds up to 90 s.
local function BuildFormatter()
	formatter = C_StringUtil.CreateSecondsFormatter()
	formatter:SetDefaultAbbreviation(Enum.SecondsFormatterAbbreviation.OneLetter)
	formatter:SetRounding(Enum.SecondsFormatterRounding.Truncate)
	formatter:SetCanRoundUpLastUnit(true)
	formatter:SetMinInterval(Enum.SecondsFormatterInterval.Seconds)
	formatter:SetDesiredUnitCount(1)
	if formatter.SetStripIntervalWhitespace and Enum.SecondsFormatterIntervalWhitespace then
		formatter:SetStripIntervalWhitespace(Enum.SecondsFormatterIntervalWhitespace.StripIgnoreLocale)
	end
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(Enum.LuaCurveType.Step)
	curve:AddPoint(0, Enum.SecondsFormatterInterval.Seconds)
	curve:AddPoint(91, Enum.SecondsFormatterInterval.Minutes)
	curve:AddPoint(1 + 90 * 60, Enum.SecondsFormatterInterval.Hours)
	curve:AddPoint(1 + 90 * 3600, Enum.SecondsFormatterInterval.Days)
	formatter:SetMaxIntervalCurve(curve)
end

-- The time's colour: the normal colour, and another under lowSeconds (a step curve on the remaining duration).
-- Built anew only when one of its settings changed (curveGeneration counts the builds); the buttons bound to an older
-- one are bound again out of combat (Apply: SetDurationText rebuilds a button's binding, as PlateAuras.lua does), so
-- the four settings land without a /reload (options audit 2026-10-18: they waited for one).
local curveKey, curveGeneration = nil, 0
local function BuildColorCurve()
	local low, normal = db.lowColor, db.textColor
	local key = db.lowEnabled and ("%s %.3f %.3f %.3f %.3f %.3f %.3f"):format(tostring(db.lowSeconds), low[1], low[2], low[3], normal[1], normal[2], normal[3]) or "off"
	if key == curveKey then return end
	curveKey, curveGeneration = key, curveGeneration + 1
	colorCurve = nil
	if not (db.lowEnabled and C_CurveUtil and C_CurveUtil.CreateColorCurve) then return end
	colorCurve = C_CurveUtil.CreateColorCurve()
	colorCurve:SetType(Enum.LuaCurveType.Step)
	colorCurve:AddPoint(0, CreateColor(low[1], low[2], low[3], 1))
	colorCurve:AddPoint(db.lowSeconds, CreateColor(normal[1], normal[2], normal[3], 1))
end

-- The duration text's binding: our formatter, and the colour curve while there is one.
local function DurationOptions()
	return { textFormatter = formatter, textColor = colorCurve and { curve = colorCurve, property = Enum.DurationTextBindingProperty.RemainingDuration } or nil }
end

local function TextSize(entry)
	return entry.small and math.max(6, db.fontSize - 2) or db.fontSize
end

local function PlaceDuration(text, row)
	text:ClearAllPoints()
	local button = text:GetParent()
	local where = RowSettings(row).text
	if where == "below" then
		text:SetPoint("TOP", button, "BOTTOM", 0, -1)
	elseif where == "above" then
		text:SetPoint("BOTTOM", button, "TOP", 0, 1)
	elseif where == "bottom" then
		text:SetPoint("BOTTOM", button, "BOTTOM", 0, 1)
	else
		text:SetPoint("CENTER", button, "CENTER", 0, 0)
	end
end

local function StyleText(entry)
	local text = entry.fontString
	if db.fontOutline == "default" then
		Style.ApplyDefaultOutline(text, SystemFont_NamePlate, TextSize(entry), db.font) -- the chosen font with the plate name's halo and shadow
	else
		Style.SetFont(text, db.font, TextSize(entry), Style.Flags(db.fontOutline, db.fontSharp))
		text:SetShadowColor(0, 0, 0, db.fontOutline == "none" and 1 or 0)
		text:SetShadowOffset(1, -1)
	end
	if entry.kind == "duration" then PlaceDuration(text, entry.row) end
	if entry.kind == "duration" and not colorCurve then text:SetTextColor(db.textColor[1], db.textColor[2], db.textColor[3]) end
end

-- The clock sweep and its edge light on one Cooldown frame (ours: the real rows' and the preview's alike), from
-- the settings. Cooldown API on this client (FrameAPICooldownDocumentation.lua): SetDrawSwipe, SetSwipeColor,
-- SetDrawEdge, SetEdgeScale, SetEdgeTexture(texture, r, g, b, a), SetUseCircularEdge, SetDrawBling.
local EDGE_TEXTURES = { thin = "Interface\\Cooldown\\edge", glow = "Interface\\Cooldown\\edge-LoC" }

function ns.ApplyAuraSweep(swipe, settings)
	pcall(swipe.SetDrawSwipe, swipe, settings.swipe ~= false)
	pcall(swipe.SetSwipeColor, swipe, 0, 0, 0, (settings.swipeAlpha or 60) / 100)
	pcall(swipe.SetDrawEdge, swipe, settings.edge == true)
	if settings.edge then
		local c = settings.edgeColor or { 1, 1, 1 }
		pcall(swipe.SetEdgeTexture, swipe, EDGE_TEXTURES[settings.edgeStyle] or EDGE_TEXTURES.thin, c[1], c[2], c[3], 1)
		pcall(swipe.SetEdgeScale, swipe, settings.edgeScale or 1)
		pcall(swipe.SetUseCircularEdge, swipe, settings.edgeCircular == true)
	end
	pcall(swipe.SetDrawBling, swipe, settings.bling == true)
end

-- Others' icons greyed or not, and every line border's colour: from the row's settings, out of combat.
local function StyleIcon(entry)
	local dim = Dimmed(entry.row, entry.own)
	entry.icon:SetDesaturated(dim)
	entry.icon:SetAlpha(dim and 0.6 or 1)
end

local function StyleBorder(entry)
	local settings = RowSettings(entry.row)
	local colour = entry.own and settings.ownBorder or settings.othersBorder
	if colour then entry.border:SetRGBA(colour[1], colour[2], colour[3], 1) end
	entry.border:SetShown(colour ~= nil)
end

-- One button's regions. Runs once per button, at load, inside the engine's securecallfunction.
-- A row's line is as tall as its taller icon (your own or the others'); the smaller icon sits in that height by
-- the row's alignment. Blizzard's flow layout has no alignment of its own (AnchorUtil.lua FlowLayoutMixin), so
-- every button is the line's height and holds a frame the icon's size, placed at the top, middle or bottom;
-- the icon and everything round it live in that holder.
local holders = setmetatable({}, { __mode = "k" }) -- button -> { frame, row, own }

local function RowHeight(row)
	if row.small then return db.smallSize end
	local settings = RowSettings(row)
	return math.max(settings.size or 22, settings.ownSize or 22)
end

local function PlaceHolder(button, holder, size, height, align)
	holder:SetSize(size, size)
	holder:ClearAllPoints()
	if size >= height then holder:SetPoint("CENTER", button, "CENTER", 0, 0)
	elseif align == "bottom" then holder:SetPoint("BOTTOM", button, "BOTTOM", 0, 0)
	elseif align == "center" then holder:SetPoint("CENTER", button, "CENTER", 0, 0)
	else holder:SetPoint("TOP", button, "TOP", 0, 0) end
end

-- The dispel-type border round an icon of this size. The engine's Border style puts Blizzard's debuff border atlas on
-- the texture (Blizzard_CustomAuraButton.lua:522-525: AuraUtil.SetAuraBorderAtlas, Mainline/AuraUtil.lua:20-24,
-- "ui-debuff-border-<type>-noicon" with IgnoreAtlasSize, so our anchors stay). That art is 40 x 40
-- (UiTextureAtlasMember 1.60.1.70245) and Blizzard draws it 40 x 40 centred on a 30 px icon (BuffFrameTemplates.xml
-- DebuffBorder): a sixth of the icon past each edge. Until 2026-10-21 it hung 1 px out, the numbers of Blizzard's old
-- file border (TargetFrameAuraButton.xml:61-67, UI-Debuff-Overlays cut by texcoords), so the art's frame was squeezed
-- inside the icon and under the sweep (report 2026-10-21: "the border doesn't sit right").
local function PlaceDispel(border, size)
	local out = size / 6
	border:ClearAllPoints()
	border:SetPoint("TOPLEFT", -out, out)
	border:SetPoint("BOTTOMRIGHT", out, -out)
end

-- Called by the engine from Blizzard's secure aura environment (securecallfunction, Blizzard_AuraContainer
-- FrameProviders.lua:79): an error must never leave this function and cross back into that code.
local InitializeButtonBody
local function InitializeButton(button, row, group) ns.Guard("aura icons")(InitializeButtonBody)(button, row, group) end

InitializeButtonBody = function(button, row, group)
	local own = group.own
	local size, height = IconSize(row, own), RowHeight(row)
	button:SetSize(size, height)
	local holder = CreateFrame("Frame", nil, button)
	holders[button] = { frame = holder, row = row, own = own }
	PlaceHolder(button, holder, size, height, RowSettings(row).align)
	local icon = holder:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local iconEntry = { icon = icon, row = row, own = own, kind = "icon" }
	regions[#regions + 1] = iconEntry
	StyleIcon(iconEntry)
	local swipe = CreateFrame("Cooldown", nil, holder, "CooldownFrameTemplate")
	swipe:SetAllPoints()
	swipe:SetHideCountdownNumbers(true)
	swipe:SetReverse(true)
	regions[#regions + 1] = { swipe = swipe, kind = "swipe" }
	ns.ApplyAuraSweep(swipe, db)

	local duration = holder:CreateFontString(nil, "OVERLAY")
	if SystemFont_NamePlate then duration:SetFontObject(SystemFont_NamePlate) end -- "Default" outline = this font's slug halo
	-- button and curve: bound again when the colour curve changes (Apply)
	local durationEntry = { fontString = duration, small = row.small, kind = "duration", row = row, button = button, curve = curveGeneration }
	regions[#regions + 1] = durationEntry
	StyleText(durationEntry)

	local count = holder:CreateFontString(nil, "OVERLAY")
	if SystemFont_NamePlate then count:SetFontObject(SystemFont_NamePlate) end
	count:SetPoint("BOTTOMRIGHT", 1, 0) -- Blizzard's own target aura count (TargetFrameAuraButton.xml: BOTTOMRIGHT x 1)
	local countEntry = { fontString = count, small = row.small, kind = "count" }
	regions[#regions + 1] = countEntry
	StyleText(countEntry)

	-- The borders ride a frame of their own over the clock sweep (a child Cooldown draws above every region of its
	-- parent, so a border on the holder sat under the sweep's dark).
	local over = CreateFrame("Frame", nil, holder)
	over:SetAllPoints()
	over:SetFrameLevel(swipe:GetFrameLevel() + 1)
	if row.kind == "debuffs" and not own then
		-- Blizzard's dispel-type border on others' debuffs (and the whole small row): magic blue, curse purple,
		-- disease brown, poison green.
		local border = over:CreateTexture(nil, "OVERLAY")
		PlaceDispel(border, size)
		border:SetAlpha(db.dispelBorder and 1 or 0)
		button:AddDispelTypeTexture(border, { style = Enum.CustomAuraButtonDispelTypeTextureStyle.Border })
		regions[#regions + 1] = { dispel = border, row = row, own = own, kind = "dispel" }
	else
		-- A thin frame in the row's colour: your own auras in one colour, others' buffs in another.
		local edge = Style.Border(over, "line", "OVERLAY")
		local borderEntry = { border = edge, row = row, own = own, kind = "border" }
		regions[#regions + 1] = borderEntry
		StyleBorder(borderEntry)
	end

	button:SetIcon(icon)
	button:SetDurationCooldown(swipe)
	button:SetDurationText(duration, DurationOptions())
	button:SetApplicationCount(count)
	button:SetTooltipAnchorPoint("ANCHOR_BOTTOMRIGHT")
end

-- One group's share of the row's flow layout: its icon size, the gap, and its place (your own first).
local function Layout(row, group)
	local size, gap = IconSize(row, group.own), db.gap
	local where = RowSettings(row).text
	local extra = (where == "below" or where == "above") and (db.fontSize + 2) or 0 -- room for a text outside the icon
	-- AddAuraGroup asserts on these (non-negative numbers, Blizzard_CustomAuraContainer.lua:171): clamped, never NaN.
	local function Clamp(value, low) value = tonumber(value) or low return (value == value and value >= low) and value or low end
	return { elementSpacing = Clamp(gap, 0), lineSpacing = Clamp((tonumber(db.rowGap) or 0) + extra, 0), groupSpacing = Clamp(gap, 0),
		elementWidth = Clamp(size, 1), elementHeight = Clamp(RowHeight(row), 1), layoutIndex = group.own and 1 or 2 }
end

local function Build(row)
	local parent = _G[row.frame]
	if not parent then return end
	local container = CreateFrame("AuraContainer", "SpookieUIAuras" .. row.unit .. row.kind, parent, "CustomAuraContainerTemplate")
	container:SetEditModePreviewEnabled(false)
	container:SetFlowLayoutAxis(AnchorUtil.FlowLayoutAxis.Horizontal)
	container:SetFlowLayoutAnchorPoint("TOPLEFT")
	container:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Down)
	container:SetUnit(row.unit)
	rowGroups[row] = nil
	local groups = Groups(row)
	for _, group in ipairs(groups) do
		container:AddAuraGroup(group.key, group.filter, {
			maxFrameCount = row.small and 4 or (db.maxCount or 16),
			initializeFrame = function(button) InitializeButton(button, row, group) end,
			sortMethod = row.kind == "debuffs" and AuraContainerSortMethod.UnitFrameDebuff or AuraContainerSortMethod.Default,
			layout = Layout(row, group),
		})
	end
	containers[row] = container
	rowGroups[row] = groups
	split[row] = #groups == 2 or nil -- built split; the far-unit guard switches it (SetSplit)
	return container
end

--------------------------------------------------------------------------------
-- Blizzard's own rows, while ours replace them (option "Hide Blizzard's own")
--
-- Target and focus: <frame>.TargetFrameContent.TargetFrameContentContextual.Auras, an AuraContainer from
-- TargetFrameAuraContainerTemplate (Blizzard_UnitFrame/Shared/TargetFrameAuraContainer.xml; its Lua runs in the
-- secure environment, the Inbound mixin's methods are public wrappers; not a forbidden object). Bug 2026-10-05, both
-- rows showing: SetMaxBuffs(0) / SetMaxDebuffs(0) were set once, but TargetFrameMixin:ConfigureAuraContainer
-- (Mainline/TargetFrame.lua:497, Camelot's TargetFrame.lua has no aura code of its own) sets them back to
-- self.maxBuffs or 32 / self.maxDebuffs or 16 on every PLAYER_TARGET_CHANGED / PLAYER_FOCUS_CHANGED (UpdateAuras),
-- UNIT_TARGET, UNIT_FACTION, the target of target showing or hiding, and Edit Mode enter / exit. Now:
--   * SetEnabled(false) (AuraContainerSharedMixin, Blizzard_AuraContainer.lua:28): a disabled container parses no
--     aura and releases its buttons (Blizzard_ManagedAuraContainer.lua ParseAllAuras, RefreshFrameAssignments).
--     TargetFrame never calls SetEnabled, so nothing of Blizzard's turns it back on.
--   * the max counts at 0 too, put back after every ConfigureAuraContainer by a post-hook on the frame (it runs
--     before UpdateAuras' UpdateAllAuras), and alpha 0.
--   Off again: enabled, the max counts ConfigureAuraContainer itself would set (the frame's maxBuffs / maxDebuffs or
--   TargetFrameAuraContainerDefaults), alpha 1.
-- Blizzard's buttons themselves are never touched: with RestrictedAuraAPI they are forbidden objects.
-- Target of target: four plain frames, TargetFrameToTDebuff1-4 (TargetofTargetDebuffFrameTemplate), that
-- AuraUtil.RefreshAuras shows on every update: alpha 0 and no mouse while our small row replaces them.
-- Blizzard's cast bar under the target (TargetSpellBarMixin:AdjustPosition, TargetFrame.lua:822) hangs under the
-- aura container only while that has rows; emptied, it moves up to 5 under the frame - into our rows below. While
-- we hide Blizzard's row it is put below two lines of ours instead (anchored to the frame: our containers forbid
-- untrusted layout scripts, and only a frame carrying that aspect may anchor to them - Blizzard_CustomAuraContainer
-- .lua:317 - which addon code cannot add). Each call is protected and its outcome kept for /spookie auraprobe.
--------------------------------------------------------------------------------

-- The frame's events after which Blizzard has run ConfigureAuraContainer or AdjustPosition (TargetFrame.lua OnEvent).
local CONFIGURE_EVENTS = {
	PLAYER_ENTERING_WORLD = true, PLAYER_TARGET_CHANGED = true, PLAYER_FOCUS_CHANGED = true, UNIT_TARGET = true,
	UNIT_FACTION = true, INSTANCE_ENCOUNTER_ENGAGE_UNIT = true, UNIT_TARGETABLE_CHANGED = true,
}

local blizzard = {} -- frame name -> { hidden, hookedFrame, resets, lastReset, calls = { [call] = "ok" or the error }, castBar }

local function BlizzardState(frameName)
	if not blizzard[frameName] then blizzard[frameName] = { calls = {}, resets = 0 } end
	return blizzard[frameName]
end

-- One public method on a Blizzard object, protected; the outcome is kept under label.
local function Try(state, label, object, method, ...)
	local fn = object and object[method]
	if type(fn) ~= "function" then state.calls[label] = "missing" return false end
	local ok, err = pcall(fn, object, ...)
	state.calls[label] = ok and "ok" or tostring(err)
	return ok
end

-- The container, or nil and why not.
local function BlizzardAuras(frameName)
	local frame = _G[frameName]
	if not frame then return nil, "no " .. frameName end
	local content = frame.TargetFrameContent
	local contextual = content and content.TargetFrameContentContextual
	local auras = contextual and contextual.Auras
	if not auras then return nil, "no TargetFrameContentContextual.Auras" end
	local okF, forbidden = pcall(auras.IsForbidden, auras)
	if not okF or forbidden then return nil, "forbidden" end
	return auras
end

local function EmptyBlizzardAuras(state, auras)
	Try(state, "SetEnabled", auras, "SetEnabled", false)
	Try(state, "SetMaxBuffs", auras, "SetMaxBuffs", 0)
	Try(state, "SetMaxDebuffs", auras, "SetMaxDebuffs", 0)
	Try(state, "SetAlpha", auras, "SetAlpha", 0)
end

local function SetBlizzardAuras(frameName, shown)
	local frame = _G[frameName]
	local state = BlizzardState(frameName)
	local auras, why = BlizzardAuras(frameName)
	state.missing = why
	if not auras then return end
	if shown then
		if not state.hidden then return end -- never hidden: Blizzard's row is left exactly as Blizzard has it
		state.hidden = false
		local defaults = TargetFrameAuraContainerDefaults
		Try(state, "SetMaxBuffs", auras, "SetMaxBuffs", frame.maxBuffs or (defaults and defaults.MaxBuffs) or 32)
		Try(state, "SetMaxDebuffs", auras, "SetMaxDebuffs", frame.maxDebuffs or (defaults and defaults.MaxDebuffs) or 16)
		Try(state, "SetAlpha", auras, "SetAlpha", 1)
		Try(state, "SetEnabled", auras, "SetEnabled", true)
		return
	end
	state.hidden = true
	-- Blizzard's ConfigureAuraContainer runs from the frame's OnEvent (target / focus change, UNIT_TARGET, UNIT_FACTION),
	-- the target of target showing or hiding, and Edit Mode: followed there (HookScript, right after Blizzard's
	-- handler), not hooked - with hooksecurefunc(frame, "ConfigureAuraContainer") on build 70291 Blizzard's own
	-- self:ConfigureAuraContainer() found nil (TargetFrame.lua:216 on UNIT_FACTION, 340x, 2026-10-10; rulebook
	-- "hooksecurefunc on a Blizzard manager").
	if state.hookedFrame ~= frame then
		state.hookedFrame = frame
		local function After()
			if not state.hidden then return end
			local current = BlizzardAuras(frameName)
			if not current then return end
			local okB, buffs = pcall(current.GetMaxBuffs, current)
			local okD, debuffs = pcall(current.GetMaxDebuffs, current)
			if (okB and type(buffs) == "number" and buffs > 0) or (okD and type(debuffs) == "number" and debuffs > 0) then
				state.resets = state.resets + 1
				state.lastReset = GetTime()
			end
			-- Only what changed: a disabled container parses no aura whatever its max counts say, and SetMaxBuffs /
			-- SetMaxDebuffs run its UpdateAllAuras from our hook - Blizzard's CallbackRegistry then warned "execution
			-- tainted by 'SpookieUI'" on target changes (reports 2026-10-10, main and alt).
			local okE, enabled = pcall(current.IsEnabled, current)
			if not okE or enabled then Try(state, "SetEnabled", current, "SetEnabled", false) end
			local okA, alpha = pcall(current.GetAlpha, current)
			if not okA or alpha ~= 0 then Try(state, "SetAlpha", current, "SetAlpha", 0) end
		end
		pcall(frame.HookScript, frame, "OnEvent", function(_, event)
			if CONFIGURE_EVENTS[event] then pcall(After) end
		end)
		local tot = frame.totFrame
		if tot and not tot:IsForbidden() then
			pcall(tot.HookScript, tot, "OnShow", function() pcall(After) end)
			pcall(tot.HookScript, tot, "OnHide", function() pcall(After) end)
		end
		if EventRegistry then
			EventRegistry:RegisterCallback("EditMode.Enter", function() C_Timer.After(0, function() pcall(After) end) end, state)
			EventRegistry:RegisterCallback("EditMode.Exit", function() C_Timer.After(0, function() pcall(After) end) end, state)
		end
	end
	EmptyBlizzardAuras(state, auras)
end

local function SetBlizzardToTDebuffs(shown, force)
	local state = BlizzardState("TargetFrameToT")
	if shown and not state.hidden and not force then return end
	state.hidden = not shown
	for index = 1, 4 do
		local debuff = _G["TargetFrameToTDebuff" .. index]
		if debuff and not debuff:IsForbidden() then
			Try(state, "SetAlpha", debuff, "SetAlpha", shown and 1 or 0)
			if InCombatLockdown() and debuff:IsProtected() then
				state.calls.EnableMouse = "left for now (protected in combat)"
				state.mousePending = true
			else
				Try(state, "EnableMouse", debuff, "EnableMouse", shown and true or false) -- enableMouse="true" in its template
			end
		else
			state.calls["TargetFrameToTDebuff" .. index] = "missing"
		end
	end
end

-- Where Blizzard's cast bar goes while its aura row is hidden: under two lines of the lowest row of ours below the
-- frame (frame units, from the frame's bottom edge); nil when no row of ours is below (Blizzard's place is free).
local function CastBarY(frameName)
	local lowest
	for _, row in ipairs(ROWS) do
		local settings = RowSettings(row)
		if row.frame == frameName and db.enabled and settings.shown and settings.side ~= "above" then
			local where = settings.text
			local extra = (where == "below" or where == "above") and (db.fontSize + 2) or 0
			local bottom = settings.y - 2 * (RowHeight(row) + extra) - db.rowGap
			lowest = lowest and math.min(lowest, bottom) or bottom
		end
	end
	return lowest and lowest - 4
end

local function PlaceCastBar(frameName)
	local frame = _G[frameName]
	local bar = frame and frame.spellbar
	local state = BlizzardState(frameName)
	if not bar or bar:IsForbidden() then state.castBar = "no cast bar" return end
	if not state.hidden then
		-- Ours was there: Blizzard places the bar itself the next time it shows (the template's OnShow is AdjustPosition,
		-- TargetFrame.xml:539; a new target too), and a hidden bar's place shows nothing. 2026-10-19: no longer called from
		-- here - Blizzard's AdjustPosition asks ShouldAnchorSpellBarToAuraContainer, a compare of the aura container's
		-- line count, which ran under our taint with a secret value (taint log 2026-10-11 00:30). The place it would set
		-- needs that count, so it is not copied either.
		state.castBar = "Blizzard's place"
		return
	end
	local y = CastBarY(frameName)
	if not y then state.castBar = "Blizzard's place (no row of ours below the frame)" return end
	local scale = bar:GetScale() -- frame units to the bar's own (the small focus scales it 1.33)
	if type(scale) == "number" and scale > 0 then y = y / scale end
	if frame.haveToT then y = math.min(y, frame.smallSize and -48 or -46) end -- Blizzard's own room for the target of target
	if InCombatLockdown() and bar:IsProtected() then state.castBar = "left for now (protected in combat)" return end
	local x = frame.smallSize and 38 or 43 -- Blizzard's own x (AdjustPosition)
	-- Already there (most of the bar's own events, every cast): not anchored again (options audit 2026-10-18).
	local okP, point, rel, relPoint, px, py = pcall(bar.GetPoint, bar, 1)
	if okP and ns.Plain(point, "string") == "TOPLEFT" and ns.IsPlain(rel) and rel == frame and ns.Plain(relPoint, "string") == "BOTTOMLEFT"
		and ns.Plain(px, "number") == x and ns.Plain(py, "number") == y then
		return
	end
	if Try(state, "cast bar ClearAllPoints", bar, "ClearAllPoints") and Try(state, "cast bar SetPoint", bar, "SetPoint", "TOPLEFT", frame, "BOTTOMLEFT", x, y) then
		state.castBar = ("under our rows: TOPLEFT to the frame's BOTTOMLEFT %d, %d"):format(x, y)
	end
end

-- Blizzard places the bar (AdjustPosition) from its own OnShow and OnEvent, the frame's events and the target of
-- target showing or hiding: ours goes on right after each (HookScript). Not a hooksecurefunc on AdjustPosition: on
-- build 70291 that makes Blizzard's own self:Method() calls find nil (rulebook "hooksecurefunc on a Blizzard manager").
local castBarHooked = {}
local function HookCastBar(frameName)
	local frame = _G[frameName]
	local bar = frame and frame.spellbar
	if not bar or castBarHooked[bar] or bar:IsForbidden() then return end
	castBarHooked[bar] = true
	local function Place() pcall(PlaceCastBar, frameName) end
	pcall(bar.HookScript, bar, "OnShow", Place)
	pcall(bar.HookScript, bar, "OnEvent", Place)
	pcall(frame.HookScript, frame, "OnEvent", function(_, event) if CONFIGURE_EVENTS[event] then Place() end end)
	local tot = frame.totFrame
	if tot and not tot:IsForbidden() then
		pcall(tot.HookScript, tot, "OnShow", Place)
		pcall(tot.HookScript, tot, "OnHide", Place)
	end
end

local function Place(row, container)
	local frame = _G[row.frame]
	local settings = RowSettings(row)
	container:ClearAllPoints()
	-- Grow: right from the frame's left edge (the offset counts from there), or left from its right edge.
	local left = settings.grow == "left"
	local side = left and "RIGHT" or "LEFT"
	local along = left and AnchorUtil.FlowDirection.Left or AnchorUtil.FlowDirection.Right
	if settings.side == "above" then
		container:SetFlowLayoutAnchorPoint("BOTTOM" .. side)
		container:SetFlowLayoutGrowthDirection(along, AnchorUtil.FlowDirection.Up)
		container:SetPoint("BOTTOM" .. side, frame, "TOP" .. side, settings.x, settings.y)
	else
		container:SetFlowLayoutAnchorPoint("TOP" .. side)
		container:SetFlowLayoutGrowthDirection(along, AnchorUtil.FlowDirection.Down)
		container:SetPoint("TOP" .. side, frame, "BOTTOM" .. side, settings.x, settings.y)
	end
end

--------------------------------------------------------------------------------
-- Your own buffs: the time under Blizzard's buff and debuff icons (BuffFrame / DebuffFrame, in the global
-- environment on this client). Blizzard puts its font object back on a layout; ours is put back after Blizzard's
-- aura events and on a slow ticker (below; no Blizzard method is hooked). SetFont makes the client lay the text out again, so it runs only
-- when the string's font is no longer what we last applied (GetFont read back per FontString; Naowh study
-- 2026-10-06, finding 4), and the font and flags are worked out once per settings change.
--------------------------------------------------------------------------------

local issecret = issecretvalue or function() return false end
local appliedFont = setmetatable({}, { __mode = "k" }) -- FontString -> { file, size, flags, generation } as read back
local ownLook = { generation = 0 } -- the settings the font path and flags were worked out for, and their generation

-- The generation of the own-buff font settings, bumped (and the path and flags worked out again) when one changed.
local function OwnGeneration()
	local font, size, outline, sharp = db.ownFont, db.ownSize, db.ownOutline, db.ownSharp
	if ownLook.font ~= font or ownLook.size ~= size or ownLook.outline ~= outline or ownLook.sharp ~= sharp or ownLook.generation == 0 then
		ownLook.font, ownLook.size, ownLook.outline, ownLook.sharp = font, size, outline, sharp
		ownLook.path = font ~= Style.BLIZZARD_TEXTURE and font or nil
		ownLook.flags = outline ~= "default" and Style.Flags(outline, sharp) or nil
		ownLook.generation = ownLook.generation + 1
	end
	return ownLook.generation
end

local function StyleOwnDuration(button)
	if not (db and db.enabled and db.ownFont) or not button.Duration or button:IsForbidden() then return end
	if db.ownFont == Style.BLIZZARD_TEXTURE and db.ownOutline == "default" then return end
	local fontString = button.Duration
	local key = OwnGeneration()
	local applied = appliedFont[fontString]
	if applied and applied[4] == key then
		local file, size, flags = fontString:GetFont()
		if not (issecret(file) or issecret(size) or issecret(flags))
			and file == applied[1] and size == applied[2] and flags == applied[3] then
			return
		end
	end
	Style.ApplyFont(fontString, ownLook.path, db.ownSize, ownLook.flags)
	applied = applied or {}
	applied[1], applied[2], applied[3] = fontString:GetFont()
	applied[4] = key
	appliedFont[fontString] = applied
end

-- When ours goes back on. Until 0.87.12 a hooksecurefunc on AuraButtonMixin.UpdateDuration (every frame per timed
-- buff); on build 70291 a hook on a Blizzard mixin's Lua method can make Blizzard's own call of it find nil (rulebook
-- "hooksecurefunc on a Blizzard manager"). UpdateDuration only writes the text and colour; on this client's locale
-- the font is put back only when the buttons are laid out (BuffFrame.lua:426, the Edit Mode example; :1209 is zhTW
-- only), so ours goes on after BuffFrame's and DebuffFrame's own event handler (UNIT_AURA, PLAYER_ENTERING_WORLD,
-- weapon enchants: HookScript runs right after Blizzard's, the same frame) and from a slow ticker while an own-buff
-- font is chosen (leaving Edit Mode and anything else). Each pass reads the font back first, so it costs no layout.
local function StyleAll()
	for _, frame in ipairs({ BuffFrame, DebuffFrame }) do
		for _, button in ipairs(frame and frame.auraFrames or {}) do pcall(StyleOwnDuration, button) end
	end
end
local function OwnChosen()
	return db and db.enabled and db.ownFont and not (db.ownFont == Style.BLIZZARD_TEXTURE and db.ownOutline == "default")
end
local scriptsHooked, ownTicker = false, nil
local function FollowDuration()
	if not OwnChosen() then
		if ownTicker then ownTicker:Cancel() ownTicker = nil end
		return
	end
	if not scriptsHooked then
		scriptsHooked = true
		for _, frame in ipairs({ BuffFrame, DebuffFrame }) do
			if frame and frame.HookScript then frame:HookScript("OnEvent", function() if OwnChosen() then StyleAll() end end) end
		end
	end
	if not ownTicker then ownTicker = C_Timer.NewTicker(0.5, StyleAll) end
end

StyleOwnBuffs = function()
	FollowDuration()
	StyleAll()
end

local function Apply()
	BuildColorCurve()
	local anyShown = {}
	for _, row in ipairs(ROWS) do
		local container = containers[row] or Build(row)
		if container then
			local settings = RowSettings(row)
			local shown = db.enabled and settings.shown
			container:SetShown(shown)
			Place(row, container)
			-- The row wraps after perRow icons of the row's (others') size.
			local rowSize = IconSize(row, false)
			container:SetFlowLayoutMaximumLineSize(db.perRow * rowSize + (db.perRow - 1) * db.gap)
			for _, group in ipairs(Groups(row)) do
				local size = IconSize(row, group.own)
				container:SetAuraGroupLayout(group.key, Layout(row, group))
				-- The layout's slot size is not the button's: the buttons themselves are resized too (they are open
				-- to addon code out of combat), or a larger size would only add padding round icons that stayed small.
				if not InCombatLockdown() and container.GetAuraGroupFrameCount then
					local okCount, count = pcall(container.GetAuraGroupFrameCount, container, group.key)
					for index = 1, okCount and count or 0 do
						local okFrame, button = pcall(container.GetAuraGroupFrame, container, group.key, index)
						if okFrame and button then
							pcall(button.SetSize, button, size, RowHeight(row))
							local holder = holders[button]
							if holder then pcall(PlaceHolder, button, holder.frame, size, RowHeight(row), RowSettings(row).align) end
						end
					end
				end
			end
			if shown then anyShown[row.frame] = true end
		end
	end
	for _, frameName in ipairs({ "TargetFrame", "FocusFrame" }) do
		SetBlizzardAuras(frameName, not (anyShown[frameName] and db.replace))
		if blizzard[frameName] and blizzard[frameName].hidden then HookCastBar(frameName) end
		PlaceCastBar(frameName)
	end
	SetBlizzardToTDebuffs(not (anyShown.TargetFrameToT and db.replace))
	-- The regions are ours, but closed to us while auras are secret (in combat): a change lands when the game lets it.
	if not InCombatLockdown() then
		for _, entry in ipairs(regions) do
			if entry.button and entry.curve ~= curveGeneration
				and pcall(entry.button.SetDurationText, entry.button, entry.fontString, DurationOptions()) then
				entry.curve = curveGeneration
			end
			if entry.fontString then pcall(StyleText, entry)
			elseif entry.icon then pcall(StyleIcon, entry)
			elseif entry.border then pcall(StyleBorder, entry)
			elseif entry.dispel then
				pcall(entry.dispel.SetAlpha, entry.dispel, db.dispelBorder and 1 or 0)
				pcall(PlaceDispel, entry.dispel, IconSize(entry.row, entry.own)) -- the icon's size may have changed
			elseif entry.swipe then ns.ApplyAuraSweep(entry.swipe, db) end
		end
	end
	StyleOwnBuffs()
end

-- /spookie auraprobe: what draws Blizzard's aura row on the target, focus and target of target, what we did to it,
-- and whether Blizzard set it back - one paste to confirm the 2026-10-05 fix in the game.
local function ProbeValue(object, method)
	local fn = object and object[method]
	if type(fn) ~= "function" then return "n/a" end
	local ok, value = pcall(fn, object)
	if not ok then return "error" end
	if issecretvalue and issecretvalue(value) then return "secret" end
	if type(value) == "number" then return (("%.2f"):format(value):gsub("%.?0+$", "")) end
	return tostring(value)
end

local function ProbeCalls(state)
	local list = {}
	for call, outcome in pairs(state.calls) do list[#list + 1] = call .. " " .. tostring(outcome):sub(1, 90) end
	table.sort(list)
	return #list > 0 and table.concat(list, ", ") or "none yet"
end

local function Probe()
	local Print = ns.Print
	if not db then Print("auraprobe: buffs and debuffs has not started.") return end
	local built = 0
	for _ in pairs(containers) do built = built + 1 end
	Print(("auraprobe: buffs and debuffs %s, hide Blizzard's own %s, %d row(s) of ours built, aura containers for addons %s")
		:format(db.enabled and "on" or "off", db.replace and "on" or "off", built, Supported() and "yes" or "no"))
	for _, frameName in ipairs({ "TargetFrame", "FocusFrame" }) do
		local state = BlizzardState(frameName)
		local auras, why = BlizzardAuras(frameName)
		if not auras then
			Print(("%s: Blizzard's aura row not reachable (%s)"):format(frameName, why))
		else
			Print(("%s: Blizzard's row = %s.TargetFrameContent.TargetFrameContentContextual.Auras (TargetFrameAuraContainerTemplate) - shown %s, alpha %s, enabled %s, max buffs %s, max debuffs %s, lines %s")
				:format(frameName, frameName, ProbeValue(auras, "IsShown"), ProbeValue(auras, "GetAlpha"), ProbeValue(auras, "IsEnabled"),
					ProbeValue(auras, "GetMaxBuffs"), ProbeValue(auras, "GetMaxDebuffs"), ProbeValue(auras, "GetNumVisibleFlowLayoutLines")))
			local frame = _G[frameName]
			Print(("  we %s it; ConfigureAuraContainer hook %s; Blizzard set the max counts back %d time(s)%s; calls: %s")
				:format(state.hidden and "hide" or "leave", state.hookedFrame == frame and "on" or "off", state.resets,
					state.lastReset and (" (last %ds ago)"):format(math.floor(GetTime() - state.lastReset)) or "", ProbeCalls(state)))
			local bar = frame and frame.spellbar
			Print(("  cast bar: %s; it has forbidden aspects %s; last SetPoint %s")
				:format(tostring(state.castBar or "not placed by us"), ProbeValue(bar, "HasAnyForbiddenAspects"), tostring(state.calls["cast bar SetPoint"] or "none")))
		end
	end
	local tot = BlizzardState("TargetFrameToT")
	local first = _G.TargetFrameToTDebuff1
	Print(("TargetFrameToT: Blizzard's debuffs TargetFrameToTDebuff1-4 - we %s them; Debuff1 shown %s, alpha %s, mouse %s; calls: %s")
		:format(tot.hidden and "hide" or "leave", ProbeValue(first, "IsShown"), ProbeValue(first, "GetAlpha"), ProbeValue(first, "IsMouseEnabled"), ProbeCalls(tot)))
	local modes = {}
	for _, row in ipairs(ROWS) do
		if split[row] ~= nil then
			modes[#modes + 1] = ("%s %s %s"):format(row.unit, row.kind, split[row] and "yours apart" or "one group (unit not visible)")
		end
	end
	Print("own/others split: " .. (#modes > 0 and table.concat(modes, ", ") or "no split rows built"))
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function UpdateUnit(unit)
	for row, container in pairs(containers) do
		if row.unit == unit then container:UpdateAllAuras() end
	end
end

-- The greying of others' icons follows the unit (attackable or not): re-applied out of combat only.
-- unitA / unitB (optional): only the rows of these units (a target change leaves the focus rows alone).
local dimAnswers = {}
local function RestyleIcons(unitA, unitB)
	if InCombatLockdown() then return end
	for key in pairs(dimAnswers) do dimAnswers[key] = nil end
	dimPass = dimAnswers
	for _, entry in ipairs(regions) do
		if entry.icon and (not unitA or entry.row.unit == unitA or entry.row.unit == unitB) then pcall(StyleIcon, entry) end
	end
	dimPass = nil
end

-- Far units. Nothing in Blizzard's container keeps one aura out of a second group: each enabled group is asked on its
-- own with its own filter (Blizzard_AuraContainerGroups.lua:159-170 UpdateAuraInGroups, :541-559), and the engine's
-- aura data can be missing for "a unit that is not visible (eg. party members on other maps)"
-- (Blizzard_APIDocumentationGenerated/UnitAuraDocumentation.lua:461). 2026-10-21, a party member on another continent
-- as target: every aura showed in both groups. Working theory, not proven by a recorder: PLAYER / !PLAYER does not
-- split a far unit's auras. So while a row's unit is not visible (UnitIsVisible: never secret, UnitDocumentation.lua
-- :2428, the live combat dump) the row shows ONE group: the own group disabled and the others' group on the plain
-- filter, every aura once in the others' look. Visible again, the split returns. No group is ever removed (removing
-- one loses its buttons for good: Blizzard_CustomAuraContainer.lua:641-646). SetAuraGroupEnabled and
-- SetAuraGroupFilterString each make the container read its auras again (UpdateAllAuras inside them:
-- Blizzard_ManagedAuraContainer.lua:201-204, Blizzard_CustomAuraContainer.lua:370-379); it is asked once more here all
-- the same. Neither setter looks at combat (they only assert on their arguments; the secret-aura restriction is put on
-- the buttons, Blizzard_AuraContainerShared.lua:108), like the UpdateAllAuras a target change already calls in combat.
-- Should a switch raise anyway, the row keeps the mode it had and the switch waits for the end of combat (held).
-- No event says a unit went out of sight or came back into view (EllesmereUI's raid frames poll UnitIsVisible each
-- second for it): a 1 s ticker runs while the module is on and a target or focus exists, so a party member walking off
-- the map while targeted is caught too, and stops once neither exists.
local function FarUnit(unit)
	local okE, exists = pcall(UnitExists, unit)
	if not (okE and exists == true) then return false end
	local okV, visible = pcall(UnitIsVisible, unit)
	return okV and visible == false
end

-- One row to its two groups (on) or to its one plain group; false when a call raised (the row's mode stays).
local function SetSplit(row, on)
	local container = containers[row]
	if split[row] == nil or split[row] == on or not container then return true end
	local own, others = Groups(row)[1], Groups(row)[2]
	if not pcall(container.SetAuraGroupEnabled, container, own.key, on) then return false end
	if not pcall(container.SetAuraGroupFilterString, container, others.key, on and others.filter or row.filter) then
		pcall(container.SetAuraGroupEnabled, container, own.key, not on) -- back to the mode it had, never half of each
		return false
	end
	split[row] = on
	pcall(container.UpdateAllAuras, container)
	return true
end

local farTicker, held = nil, false
local function StopFarTicker()
	if farTicker then farTicker:Cancel() farTicker = nil end
end

local function CheckVisibility()
	if not (db and db.enabled) then StopFarTicker() return end
	local anyUnit = false
	for _, row in ipairs(ROWS) do
		if split[row] ~= nil then
			local far = FarUnit(row.unit)
			local okE, exists = pcall(UnitExists, row.unit)
			anyUnit = anyUnit or (okE and exists == true)
			if not (held and InCombatLockdown()) and not SetSplit(row, not far) then held = InCombatLockdown() end
		end
	end
	if anyUnit and not farTicker then
		farTicker = C_Timer.NewTicker(1, Guard(CheckVisibility))
	elseif not anyUnit then
		StopFarTicker()
	end
end

-- Auras.lua's insides for docs/harness/auravisible.lua (the split, the far-unit guard and its ticker).
ns.UnitAuras = { Probe = Probe, ROWS = ROWS, Build = Build, containers = containers, groups = rowGroups, split = split,
	CheckVisibility = CheckVisibility, FarTicker = function() return farTicker end }

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, unit)
	if event == "PLAYER_TARGET_CHANGED" then
		CheckVisibility()
		UpdateUnit("target")
		UpdateUnit("targettarget")
		RestyleIcons("target", "targettarget")
	elseif event == "PLAYER_FOCUS_CHANGED" then
		CheckVisibility()
		UpdateUnit("focus")
		RestyleIcons("focus", "focustarget")
	elseif event == "UNIT_TARGET" and unit == "target" then
		UpdateUnit("targettarget")
	elseif event == "PLAYER_REGEN_ENABLED" then
		RestyleIcons()
		held = false
		CheckVisibility()
		-- what combat held back: the cast bar's place, the target of target debuffs' mouse
		PlaceCastBar("TargetFrame")
		PlaceCastBar("FocusFrame")
		local tot = blizzard.TargetFrameToT
		if tot and tot.mousePending then
			tot.mousePending = false
			SetBlizzardToTDebuffs(not tot.hidden, true)
		end
		-- Off: it was only waiting for this (a restore that combat held back), so it listens to nothing now.
		if not (db and db.enabled) then events:UnregisterEvent("PLAYER_REGEN_ENABLED") end
	end
end))

local ROW_DEFAULTS -- the defaults of the per-row blocks, set with the module registration below

-- Row settings added later (0.14.23: grow; 0.14.30: size, ownSize, ownBorder, othersBorder, othersDim) are missing from
-- saved sub-tables, since defaults are merged per top-level key. On every Refresh, and on the page's rows before the
-- module started (lazy start). (The old global size and buffBorder, carried into the rows since 0.14.30, are no longer
-- defaults: options audit 2026-10-18.)
local function FillRows(settings)
	for kind, defaults in pairs(ROW_DEFAULTS) do
		if type(settings[kind]) ~= "table" then settings[kind] = {} end
		local row = settings[kind]
		for key, value in pairs(defaults) do
			if row[key] == nil then row[key] = type(value) == "table" and { value[1], value[2], value[3] } or value end
		end
	end
	return settings
end

local function Refresh(settings)
	db = settings
	FillRows(db)
	if not Supported() then return end
	if not formatter then BuildFormatter() end
	events:UnregisterAllEvents()
	if db.enabled then
		events:RegisterEvent("PLAYER_TARGET_CHANGED")
		if C_EventUtils.IsEventValid("PLAYER_FOCUS_CHANGED") then events:RegisterEvent("PLAYER_FOCUS_CHANGED") end
		events:RegisterUnitEvent("UNIT_TARGET", "target")
	end
	-- On: what combat held back lands when it ends. Off: only while in combat now - a restore of Blizzard's rows that
	-- combat holds back lands then (the handler lets the event go after it).
	if db.enabled or InCombatLockdown() then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
	Guard(Apply)()
	Guard(CheckVisibility)() -- off: only stops the far-unit ticker
	if ns.UnitFramePreview then ns.UnitFramePreview.Refresh() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Unit frames",
	title = "Buffs and debuffs",
	neutral = { enabled = false },
	defaults = {
		enabled = true, replace = true,
		-- size: others' icons; ownSize: your own; ownBorder / othersBorder: the line round each (nil = none, others'
		-- debuffs get Blizzard's dispel-type frame instead); othersDim: others' icons greyed.
		debuffs = { shown = true, side = "below", x = 35, y = 24, text = "center", grow = "right",
			size = 22, ownSize = 26, ownBorder = { 1, 0.85, 0.3 }, othersDim = true, align = "top" },
		buffs = { shown = true, side = "above", x = 35, y = 2, text = "center", grow = "right",
			size = 22, ownSize = 26, ownBorder = { 0.35, 0.8, 0.35 }, othersBorder = { 0.45, 0.45, 0.45 }, othersDim = false, align = "top" },
		tot = { shown = true, side = "below", x = 2, y = -2, text = "center", grow = "right" },
		smallSize = 14, gap = 2, rowGap = 2, perRow = 8, maxCount = 16,
		font = Style.GAME_FONT, fontSize = 11, fontOutline = "thin", fontSharp = false, dispelBorder = true,
		ownFont = Style.BLIZZARD_TEXTURE, ownSize = 10, ownOutline = "default", ownSharp = false,
		textColor = { 1, 1, 1 },
		lowEnabled = true, lowSeconds = 5, lowColor = { 1, 0.3, 0.3 },
		swipe = true, swipeAlpha = 60, edge = false, edgeStyle = "thin", edgeColor = { 1, 1, 1 }, edgeScale = 1, edgeCircular = false, bling = false,
	},
	-- Lazy start (Core.lua def.Start): the aura rows are built the first time the module is on (Apply), never while it
	-- stays off; Blizzard's rows stay untouched until then. The registry's own buff durations row has no switch of its
	-- own, so the module's switch says when it is active.
	Start = function(settings)
		db = settings
		if not Supported() then
			ns.Print("buffs and debuffs: this client has no aura containers for addons; the module is off.")
		end
	end,
	Active = function(settings) return settings.enabled == true end,
	-- The rows are AuraContainers built on TargetFrame and FocusFrame (the rulebook: build them out of combat), so a first
	-- start asked for in combat waits for the fight's end (Core.lua def.secure).
	secure = true,
	Refresh = Refresh,
})
do
	local defaults = ns.modules[MODULE_ID].defaults
	ROW_DEFAULTS = { debuffs = defaults.debuffs, buffs = defaults.buffs, tot = defaults.tot }
end

-- A sub-table's field as an option: get/set on db.debuffs.x and the like, refreshed like any setting.
-- Before the start (lazy start) the page reads and writes the saved settings, their rows filled as Refresh does.
-- A row's settings grey out while its Show is off (options audit 2026-10-18: they stayed live).
local function RowOn(table)
	return function(settings)
		local row = settings[table]
		return type(row) ~= "table" or row.shown ~= false
	end
end
local function DispelRowsOn(settings) return RowOn("debuffs")(settings) or RowOn("tot")(settings) end

local function Sub(table, field, spec)
	spec.get = function() return FillRows(db or ns.GetDB(MODULE_ID))[table][field] end
	spec.set = function(value) FillRows(db or ns.GetDB(MODULE_ID))[table][field] = value ns.RefreshModule(MODULE_ID) end
	if field ~= "shown" and not spec.enabledIf then spec.enabledIf = RowOn(table) end
	return spec
end
local function FontsWithDefault()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = Style.BLIZZARD_TEXTURE, label = "Default" })
	return fonts
end
local SIDES = { { value = "below", label = "Below the frame" }, { value = "above", label = "Above the frame" } }
local GROWS = { { value = "right", label = "Right" }, { value = "left", label = "Left" } }
local TEXT_POSITIONS = { { value = "center", label = "Center" }, { value = "bottom", label = "Bottom" }, { value = "below", label = "Below" }, { value = "above", label = "Above" } }
local SHARP_TIP = "Sharp: no smoothing on the letters, every edge lands on whole pixels. Crisp at small sizes, rough on large text."

local previewStrip -- the strip this page's preview was built into (the test's Shown looks at it)
ns.modules[MODULE_ID].page = {
	preview = {
		Build = function(strip)
			previewStrip = strip
			ns.UnitFramePreview.Build(strip)
		end,
		height = 290, -- room for two rows above and two below the target frame, texts under the icons included
		OnShow = function() ns.UnitFramePreview.Refresh() end,
	},
	sections = {
		{ title = "Buffs and debuffs", options = {
			{ key = "enabled", label = "Time left on target auras", type = "check" },
		} },
		-- Debuffs and buffs side by side, the same rows in the same order so they read across (options v3).
		{ title = "Debuffs on target and focus", options = {
			Sub("debuffs", "shown", { label = "Show", type = "check", dependsOn = "enabled" }),
			Sub("debuffs", "side", { label = "Where", type = "choice", choices = SIDES, dependsOn = "enabled" }),
			Sub("debuffs", "grow", { label = "Grow", type = "choice", choices = GROWS, dependsOn = "enabled", tip = "Right: the first icon sits at the frame's left edge plus the X offset and new ones go right. Left: from the right edge, going left." }),
			Sub("debuffs", "x", { label = "X offset", type = "slider", min = -100, max = 200, step = 1, dependsOn = "enabled" }),
			Sub("debuffs", "y", { label = "Y offset", type = "slider", min = -100, max = 100, step = 1, dependsOn = "enabled", tip = "Below: from the frame's bottom edge, positive is up. Above: from its top edge." }),
			Sub("debuffs", "size", { label = "Icon size", type = "slider", min = 14, max = 36, step = 1, dependsOn = "enabled", tip = "Others' debuffs; the row wraps after Per row of these." }),
			Sub("debuffs", "ownSize", { label = "Your own size", type = "slider", min = 14, max = 44, step = 1, dependsOn = "enabled", tip = "Debuffs you or your pet applied come first in the row, at this icon size." }),
			Sub("debuffs", "ownBorder", { label = "Your own border", type = "color", dependsOn = "enabled", tip = "The border color of debuffs you or your pet applied." }),
			{ key = "dispelBorder", label = "Debuff type border", type = "check", dependsOn = "enabled", enabledIf = DispelRowsOn, tip = "Blizzard's border around others' debuffs, on the Target of Target too: blue for Magic, purple for Curse, brown for Disease, green for Poison." },
			Sub("debuffs", "othersDim", { label = "Others grayed out", type = "check", dependsOn = "enabled", tip = "Other people's debuffs in gray and a little dimmer, on a target you can attack; a friendly target shows everything as it is. Changes land out of combat." }),
			Sub("debuffs", "align", { label = "Smaller icons sit", type = "choice", dependsOn = "enabled", tip = "Where the smaller of the two sizes sits in the row: level with the top of the larger icons, their center, or their bottom.", choices = {
				{ value = "top", label = "Top" }, { value = "center", label = "Center" }, { value = "bottom", label = "Bottom" } } }),
			Sub("debuffs", "text", { label = "Time left position", type = "choice", choices = TEXT_POSITIONS, dependsOn = "enabled" }),
		} },
		{ title = "Buffs on target and focus", side = true, options = {
			Sub("buffs", "shown", { label = "Show", type = "check", dependsOn = "enabled" }),
			Sub("buffs", "side", { label = "Where", type = "choice", choices = SIDES, dependsOn = "enabled" }),
			Sub("buffs", "grow", { label = "Grow", type = "choice", choices = GROWS, dependsOn = "enabled", tip = "Right: the first icon sits at the frame's left edge plus the X offset and new ones go right. Left: from the right edge, going left." }),
			Sub("buffs", "x", { label = "X offset", type = "slider", min = -100, max = 200, step = 1, dependsOn = "enabled" }),
			Sub("buffs", "y", { label = "Y offset", type = "slider", min = -100, max = 100, step = 1, dependsOn = "enabled" }),
			Sub("buffs", "size", { label = "Icon size", type = "slider", min = 14, max = 36, step = 1, dependsOn = "enabled", tip = "Others' buffs; the row wraps after Per row of these." }),
			Sub("buffs", "ownSize", { label = "Your own size", type = "slider", min = 14, max = 44, step = 1, dependsOn = "enabled", tip = "Buffs you or your pet applied come first in the row, at this icon size." }),
			Sub("buffs", "ownBorder", { label = "Your own border", type = "color", dependsOn = "enabled", tip = "The border color of buffs you or your pet applied." }),
			Sub("buffs", "othersBorder", { label = "Others' border", type = "color", dependsOn = "enabled", tip = "The border color of other people's buffs." }),
			Sub("buffs", "othersDim", { label = "Others grayed out", type = "check", dependsOn = "enabled", tip = "Other people's buffs in gray and a little dimmer, on a target you can attack; a friendly target shows everything as it is. Changes land out of combat." }),
			Sub("buffs", "align", { label = "Smaller icons sit", type = "choice", dependsOn = "enabled", tip = "Where the smaller of the two sizes sits in the row: level with the top of the larger icons, their center, or their bottom.", choices = {
				{ value = "top", label = "Top" }, { value = "center", label = "Center" }, { value = "bottom", label = "Bottom" } } }),
			Sub("buffs", "text", { label = "Time left position", type = "choice", choices = TEXT_POSITIONS, dependsOn = "enabled" }),
		} },
		{ title = "Debuffs on Target of Target", rows = {
			{ "Show" },
			{ "Where", "Grow" },
			{ "X offset", "Y offset" },
			{ "smallSize", "Time left position" },
		}, options = {
			Sub("tot", "shown", { label = "Show", type = "check", dependsOn = "enabled" }),
			Sub("tot", "side", { label = "Where", type = "choice", choices = SIDES, dependsOn = "enabled" }),
			Sub("tot", "grow", { label = "Grow", type = "choice", choices = GROWS, dependsOn = "enabled", tip = "Right: the first icon sits at the frame's left edge plus the X offset and new ones go right. Left: from the right edge, going left." }),
			Sub("tot", "x", { label = "X offset", type = "slider", min = -100, max = 100, step = 1, dependsOn = "enabled" }),
			Sub("tot", "y", { label = "Y offset", type = "slider", min = -50, max = 50, step = 1, dependsOn = "enabled" }),
			{ key = "smallSize", label = "Icon size", type = "slider", min = 10, max = 24, step = 1, dependsOn = "enabled", enabledIf = RowOn("tot") },
			Sub("tot", "text", { label = "Time left position", type = "choice", choices = TEXT_POSITIONS, dependsOn = "enabled" }),
		} },
		{ title = "Icons", rows = {
			{ "gap", "rowGap" },
			{ "perRow", "maxCount" },
			{ "replace" },
		}, options = {
			{ key = "gap", label = "Gap between icons", type = "slider", min = 0, max = 24, step = 1, dependsOn = "enabled", tip = "Room for a wide time like 58m without neighboring timers touching." },
			{ key = "rowGap", label = "Gap between rows", type = "slider", min = 0, max = 24, step = 1, dependsOn = "enabled" },
			{ key = "perRow", label = "Per row", type = "slider", min = 3, max = 16, step = 1, dependsOn = "enabled", tip = "The row wraps after this many; the preview's test mode shows it." },
			{ key = "maxCount", reload = true, label = "At most", type = "slider", min = 4, max = 32, step = 1, dependsOn = "enabled", tip = "Your own and others' each, per row on the target and focus: up to twice this in all. The Target of Target shows up to 4. Takes a /reload." },
			{ key = "replace", label = "Hide Blizzard's own", type = "check", dependsOn = "enabled", tip = "Blizzard's aura buttons on the target and focus frames are hidden while these show." },
		} },
		{ title = "Clock sweep", rows = {
			{ "swipe", "swipeAlpha" },
			{ "edge", "edgeStyle" },
			{ "edgeColor" },
			{ "bling" },
		}, options = {
			{ key = "swipe", label = "Darkening sweep", type = "check", dependsOn = "enabled", tip = "The shadow that runs around the icon as the time runs out." },
			{ key = "swipeAlpha", label = "Sweep darkness", type = "slider", min = 0, max = 100, step = 5, unit = "%", dependsOn = "swipe" },
			{ key = "edge", label = "Edge light", type = "check", dependsOn = "enabled", tip = "A bright line at the sweep's leading edge, running around the icon." },
			{ key = "edgeStyle", label = "Edge style", type = "choice", dependsOn = "edge", choices = { { value = "thin", label = "Thin" }, { value = "glow", label = "Glow" } } },
			{ key = "edgeColor", label = "Edge color", type = "color", dependsOn = "edge", tip = "Round edge: the edge follows a circle instead of the square icon.",
				with = {
					{ key = "edgeScale", label = "Edge size", type = "slider", min = 0.5, max = 3, step = 0.1, dependsOn = "edge" },
					{ key = "edgeCircular", label = "Round edge", type = "check", dependsOn = "edge" },
				} },
			{ key = "bling", label = "Flash when it ends", type = "check", dependsOn = "enabled" },
		} },
		{ title = "Time left", rows = {
			{ "font" },
			{ "textColor", "lowEnabled" },
			{ "lowSeconds", "lowColor" },
		}, options = {
			{ key = "font", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "enabled", tip = "Text changes land out of combat. Outline None keeps a shadow instead. " .. SHARP_TIP,
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 7, max = 18, step = 0.5, dependsOn = "enabled" },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled" },
					{ key = "fontSharp", label = "Sharp", type = "check", dependsOn = "enabled" },
				} },
			{ key = "textColor", label = "Color", type = "color", dependsOn = "enabled" },
			{ key = "lowEnabled", label = "Different color near the end", type = "check", dependsOn = "enabled", tip = "Changes land out of combat." },
			{ key = "lowSeconds", label = "Below seconds", type = "slider", min = 1, max = 30, step = 1, dependsOn = "lowEnabled" },
			{ key = "lowColor", label = "Color near the end", type = "color", dependsOn = "lowEnabled" },
		} },
		{ title = "Your own buffs", rows = {
			{ "Buff durations" },
			{ "ownFont" },
		}, options = {
			{ label = "Buff durations", type = "check", tip = "Blizzard's Buff Durations setting: the time left under the icons.",
				get = function() return GetCVarBool("buffDurations") end,
				set = function(value) if not InCombatLockdown() then SetCVar("buffDurations", value and "1" or "0") end end },
			-- Font and Outline both Default leave Blizzard's text alone (StyleOwnDuration), so Size waits for one of them;
			-- Sharp needs an outline (Style.Flags gives nil at Default).
			{ key = "ownFont", label = "Font", type = "select", width = 120, choices = FontsWithDefault, dependsOn = "enabled",
				tip = "Size applies once a font or an outline is chosen; Default and Default is Blizzard's own text. " .. SHARP_TIP,
				with = {
					{ key = "ownSize", label = "Size", type = "slider", min = 7, max = 18, step = 0.5, dependsOn = "enabled",
						enabledIf = function(s) return s.ownFont ~= Style.BLIZZARD_TEXTURE or s.ownOutline ~= "default" end },
					{ key = "ownOutline", label = "Outline", type = "choice", dependsOn = "enabled", choices = {
						{ value = "default", label = "Default" }, { value = "none", label = "None" }, { value = "thin", label = "Thin" }, { value = "thick", label = "Thick" } } },
					{ key = "ownSharp", label = "Sharp", type = "check", dependsOn = "enabled", enabledIf = function(s) return s.ownOutline ~= "default" end },
				} },
		} },
	},
}

-- The options window's Test mode (menu v3, 2026-10-19; it was a "Test mode" section on this page): 16 debuffs, 12
-- buffs and 4 debuffs on the Target of Target in the preview, with stacks and a few times near the end, so the rows
-- can be laid out for a real fight; and (plan 2026-10-19 Task 9) your own buffs over your frame, their time under
-- each as the game's buff frame writes it, in the Player section's font. The preview only: the real frames show real
-- auras.
ns.modules[MODULE_ID].test = {
	Start = function() ns.UnitFramePreview.SetTestMode(true) end,
	Stop = function() ns.UnitFramePreview.SetTestMode(false) end,
	-- The test contract (plan 2026-10-19 Task 7): the preview filled with the stand-in auras, your own buffs among them,
	-- and this page's strip on screen (the Unit frames page's strip is another).
	Shown = function()
		return (ns.UnitFramePreview.testMode and previewStrip ~= nil and previewStrip:IsVisible() and ns.UnitFramePreview.OwnRowShown()) and true or false
	end,
}

-- 0.94.0 (options audit 2026-10-18): two settings nothing read any more.
ns.Migrations.Split({ id = "aurasDeadKeys", ver = "0.94.0", module = MODULE_ID, reset = { "size", "buffBorder" } })
