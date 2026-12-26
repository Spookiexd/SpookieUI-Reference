-- Tooltips: Blizzard's tooltip with a few additions. Who a unit is targeting and who is targeting it, class-coloured
-- player names, guild rank, optional spell/item IDs, optional cursor anchoring, and the health bar hidden or
-- class-coloured, and which quests an item is for (Modules/Tooltips/QuestItems.lua). Items: Blizzard's comparison
-- tooltips on Shift with a short "If equipped" block instead, and chat links opened above the chat
-- (Modules/Tooltips/ItemCompare.lua).
--
-- Everything goes through TooltipDataProcessor.AddTooltipPostCall, which runs addon callbacks fenced off from
-- Blizzard's secure tooltip path (Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua:181-199). Unit identity can
-- be secret on this client: every name, class and comparison is checked with issecretvalue before it is used, and a
-- unit whose identity is restricted simply gets no extra lines. The health bar is only restyled, never re-pointed
-- (GameTooltip.lua:1049 warns that touching its unit tracking can break the tooltip when health is secret).

local _, ns = ...

local MODULE_ID = "tooltips"
local db
local barColor -- the class colour the tooltip health bar should keep while a player is shown (see the hook below)

local issecretvalue = issecretvalue or function() return false end
local TARGET_LABEL = "Targeting:"

local Plain = ns.Plain

-- A player unit's class colour as r, g, b; nothing for anyone else.
local function UnitClassRGB(unit)
	if not UnitIsPlayer(unit) then return end
	local _, classFile = UnitClass(unit)
	return ns.ClassColor(classFile)
end

local function ReactionColor(unit)
	local reaction = Plain((UnitReaction(unit, "player")))
	local color = reaction and FACTION_BAR_COLORS and FACTION_BAR_COLORS[reaction]
	if color then return color.r, color.g, color.b end
	return 0.9, 0.9, 0.9
end

local function TargetLine(tooltip, unit)
	local target = unit .. "target"
	if C_Secrets and C_Secrets.ShouldUnitIdentityBeSecret then
		local restricted = C_Secrets.ShouldUnitIdentityBeSecret(target)
		if issecretvalue(restricted) or restricted then return end
	end
	local name, r, g, b
	if UnitExists(target) then
		local isPlayer = UnitIsUnit(target, "player")
		if not issecretvalue(isPlayer) and isPlayer then
			name, r, g, b = "YOU", 1, 0.35, 0.3
		else
			name = Plain((UnitName(target)))
			if name then
				r, g, b = UnitClassRGB(target)
				if not r then r, g, b = ReactionColor(target) end
			end
		end
	end
	-- The post-call runs again while the tooltip is up: update our line in place instead of adding a second one.
	for i = 2, tooltip:NumLines() do
		local left = _G["GameTooltipTextLeft" .. i]
		local text = left and Plain((left:GetText()))
		if text == TARGET_LABEL then
			local right = _G["GameTooltipTextRight" .. i]
			if right then
				right:SetText(name or "-")
				right:SetTextColor(r or 0.6, g or 0.6, b or 0.6)
			end
			return
		end
	end
	if name then tooltip:AddDoubleLine(TARGET_LABEL, name, 1, 1, 1, r, g, b) end
end

-- "Targeted by (N):" - who has the shown unit targeted. The game has no list of that, so it is asked unit by unit of the
-- units an addon can name: your pet, your group and every unit with a nameplate - never you (report 20261013-154221:
-- "..."). Someone outside the group
-- without a nameplate on screen is not seen. Each answer comes from UnitIsUnit(source's target, unit); when the game
-- refuses that comparison (C_Secrets.CanCompareUnitTokens false, or the answer is secret or missing, as EllesmereUI
-- measured in 12.1 dungeons) that source is skipped, never guessed. A unit seen through two tokens (a raid member with
-- a nameplate) counts once, by GUID.
-- Compared with TipTac Reborn (ttStyle.lua GenerateTargetedByLines: the group when grouped, else the nameplates),
-- ElvUI (Tooltip.lua AddTargetInfo: the group only) and TinyTooltip-Remake (Target.lua: the group only): this asks
-- every source at once, keeps their "Targeted by (N):" count and class/reaction colours, and like TinyTooltip
-- pcalls the comparison, since the API documents that a refused comparison "will fail".
local TARGETED_LABEL = "Targeted by" -- the line starts with this; the update in place finds it by that
local TARGETED_MAX = 8 -- names on the line; the rest become "and N more"
local THROTTLE = 0.2   -- seconds between refreshes of an open tooltip

local SOURCES, SOURCE_TARGETS = { "pet" }, { "pettarget" }
for i = 1, 4 do SOURCES[#SOURCES + 1], SOURCE_TARGETS[#SOURCE_TARGETS + 1] = "party" .. i, "party" .. i .. "target" end
for i = 1, 40 do SOURCES[#SOURCES + 1], SOURCE_TARGETS[#SOURCE_TARGETS + 1] = "raid" .. i, "raid" .. i .. "target" end
for i = 1, 40 do SOURCES[#SOURCES + 1], SOURCE_TARGETS[#SOURCE_TARGETS + 1] = "nameplate" .. i, "nameplate" .. i .. "target" end

-- Does this target token point at unit? true or false, or nil when the game will not say.
local function Points(target, unit)
	local exists = UnitExists(target)
	if issecretvalue(exists) or not exists then return false end
	local canCompare = C_Secrets and C_Secrets.CanCompareUnitTokens
	if canCompare then
		local allowed = canCompare(target, unit)
		if issecretvalue(allowed) or not allowed then return nil end
	end
	local ok, same = pcall(UnitIsUnit, target, unit)
	if not ok or type(same) ~= "boolean" or issecretvalue(same) then return nil end
	return same
end

local seen, entries, byName = {}, {}, {} -- reused on every build

-- The line's text, or nil when nobody (that the addon can see) has the unit targeted. Same-named units (five
-- Defias Thugs) share one entry: "Defias Thug x5".
local function TargetedByText(unit)
	wipe(seen) wipe(entries) wipe(byName)
	local total = 0
	for i = 1, #SOURCES do
		local source = SOURCES[i]
		local exists = UnitExists(source)
		if not issecretvalue(exists) and exists then
			local guid, name = Plain((UnitGUID(source))), Plain((UnitName(source)))
			local key = guid or name
			if name and not seen[key] then
				local targeted = Points(SOURCE_TARGETS[i], unit)
				if targeted ~= nil then seen[key] = true end -- a skipped token may still answer through another one
				if targeted then
					total = total + 1
					local r, g, b = UnitClassRGB(source)
					if not r then r, g, b = ReactionColor(source) end -- hostile NPCs red, neutral yellow, friendly green
					local label = ns.Hex(r, g, b) .. name .. "|r"
					local entry = byName[label]
					if entry then
						entry.count = entry.count + 1
					else
						entry = { label = label, count = 1 }
						byName[label] = entry
						entries[#entries + 1] = entry
					end
				end
			end
		end
	end
	if total == 0 then return end
	local parts, shown = {}, 0
	for i = 1, math.min(#entries, TARGETED_MAX) do
		local entry = entries[i]
		parts[i] = entry.count > 1 and (entry.label .. " x" .. entry.count) or entry.label
		shown = shown + entry.count
	end
	local text = TARGETED_LABEL .. " (" .. total .. "): " .. table.concat(parts, ", ")
	if total > shown then text = text .. " and " .. (total - shown) .. " more" end
	return text
end

-- Adds the line, or updates it in place when the tooltip already has it. Returns true when the text changed.
local function TargetedByLine(tooltip, unit)
	local text = TargetedByText(unit)
	for i = 2, tooltip:NumLines() do
		local left = _G["GameTooltipTextLeft" .. i]
		local current = left and Plain((left:GetText()))
		if current and current:sub(1, #TARGETED_LABEL) == TARGETED_LABEL then
			text = text or (TARGETED_LABEL .. ": |cff999999-|r") -- a line cannot be taken out of an open tooltip
			if current == text then return false end
			left:SetText(text)
			return true
		end
	end
	if not text then return false end
	tooltip:AddLine(text, 1, 1, 1, true)
	return true
end

-- The tooltip's unit. A secret one (restricted maps) gives nothing: "mouseover" may then be another unit than the one
-- shown (a nameplate's, a unit frame's), so it is no stand-in (0.80.0, the Forever audit).
local function TooltipUnit(tooltip)
	local _, unit = tooltip:GetUnit()
	if issecretvalue(unit) then return nil end
	unit = Plain(unit)
	if not unit and UnitExists("mouseover") then unit = "mouseover" end
	return unit
end

local function GuildRank(tooltip, unit)
	local guild, rank = GetGuildInfo(unit)
	guild, rank = Plain(guild), Plain(rank)
	if not (guild and rank) then return end
	for i = 2, tooltip:NumLines() do
		local left = _G["GameTooltipTextLeft" .. i]
		local text = left and Plain((left:GetText()))
		if text and (text == guild or text == "<" .. guild .. ">") then
			left:SetText(text .. "  |cff858a91" .. rank .. "|r")
			return
		end
	end
end

local shownGUID -- the unit the open tooltip shows while its "Targeted by" line is kept up to date
local pending   -- a refresh is queued

-- The events that can change the line are listened to only while a unit tooltip with the line is open: UNIT_TARGET
-- fires for every group member's target change (Naowh study 2026-10-06, finding 8). The handler is set in Hook.
local watcher = CreateFrame("Frame")
local WATCH_EVENTS = { "UNIT_TARGET", "PLAYER_TARGET_CHANGED", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED",
	"GROUP_ROSTER_UPDATE", "UNIT_PET" }
local watching = false
local function Watch(on)
	on = on and true or false
	if on == watching then return end
	watching = on
	for _, event in ipairs(WATCH_EVENTS) do
		if on then watcher:RegisterEvent(event) else watcher:UnregisterEvent(event) end
	end
end

local function OnUnit(tooltip)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() then return end
	local unit = TooltipUnit(tooltip)
	if not unit then return end

	local r, g, b = UnitClassRGB(unit)
	if r and db.classColorNames then GameTooltipTextLeft1:SetTextColor(r, g, b) end
	if db.healthBar == "class" and GameTooltipStatusBar then
		barColor = r and { r, g, b } or nil
		if r then GameTooltipStatusBar:SetStatusBarColor(r, g, b) end
	end
	if db.guildRank and UnitIsPlayer(unit) then GuildRank(tooltip, unit) end
	if db.gatherSkill and ns.GatherSkill then ns.GatherSkill.OnUnit(tooltip, unit) end
	-- (0.99.389: a mob your quests want slain or looted says so - what it drops for which quest, and how far you are;
	-- Modules/Guide/QuestObjectives.lua QO.MobTooltip. A quest Blizzard's own lines name already is left out)
	local QO = ns.QuestObjectives
	if db.questItems and QO and QO.MobTooltip and not UnitIsPlayer(unit) then
		local name = Plain((UnitName(unit)))
		if type(name) == "string" then
			local shown = {}
			for i = 2, tooltip:NumLines() do
				local fs = _G["GameTooltipTextLeft" .. i]
				local text = fs and Plain(fs:GetText())
				if type(text) == "string" then shown[text] = true end
			end
			QO.MobTooltip(tooltip, name, shown)
		end
	end
	if db.targetLine then TargetLine(tooltip, unit) end
	shownGUID = nil
	if db.targetedBy then
		TargetedByLine(tooltip, unit) -- Blizzard shows (and sizes) the tooltip right after this post-call
		shownGUID = Plain((UnitGUID(unit)))
	end
	Watch(shownGUID ~= nil)
end

-- A target change while the tooltip is open: the line again, in place, at most every THROTTLE seconds. Only when the
-- tooltip still shows the same unit; Show() on an open tooltip only re-sizes it to the new text (OnShow does not run).
local function RefreshTargetedBy()
	pending = false
	if not shownGUID then Watch(false) return end
	local tooltip = GameTooltip
	if tooltip:IsForbidden() or not tooltip:IsShown() or not db.targetedBy then shownGUID = nil Watch(false) return end
	local unit = TooltipUnit(tooltip)
	local guid = unit and Plain((UnitGUID(unit)))
	if not guid or guid ~= shownGUID then shownGUID = nil Watch(false) return end
	if TargetedByLine(tooltip, unit) then tooltip:Show() end
end

local function AddID(label)
	return function(tooltip, data)
		if tooltip ~= GameTooltip or tooltip:IsForbidden() or not db.showIDs then return end
		local id = data and Plain(data.id)
		if id then tooltip:AddDoubleLine(label, tostring(id), 0.52, 0.54, 0.57, 0.86, 0.87, 0.88) end
	end
end

local Guard = ns.Guard("tooltip")

-- Who cast it (report 20261209-233927: "..."): a buff's or debuff's
-- tooltip names its caster in the class colour, from the aura's own data (sourceUnit: "party2", "raid7", a pet).
-- "You" for your own (since 0.99.553); nothing for a caster the game does not name (out of your group's reach), or while the game keeps
-- auras from addons (in combat: reading one is an error there, not a secret value - the rulebook).
local AURA_READS = {
	SetUnitAuraByAuraInstanceID = "GetAuraDataByAuraInstanceID", SetUnitBuffByAuraInstanceID = "GetAuraDataByAuraInstanceID",
	SetUnitDebuffByAuraInstanceID = "GetAuraDataByAuraInstanceID",
	SetUnitAura = "GetAuraDataByIndex", SetUnitBuff = "GetBuffDataByIndex", SetUnitDebuff = "GetDebuffDataByIndex",
}
local function AuraCaster(read, unit, which, filter)
	if not (C_UnitAuras and C_UnitAuras[read]) or InCombatLockdown() then return end
	if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then return end
	if Plain(unit, "string") == nil or Plain(which, "number") == nil then return end
	local ok, aura
	if read == "GetAuraDataByAuraInstanceID" then
		ok, aura = pcall(C_UnitAuras[read], unit, which)
	else
		ok, aura = pcall(C_UnitAuras[read], unit, which, Plain(filter, "string"))
	end
	if not ok or type(aura) ~= "table" or issecretvalue(aura) then return end
	local source = aura.sourceUnit
	if issecretvalue(source) or type(source) ~= "string" then return end
	local mine = UnitIsUnit(source, "player")
	if issecretvalue(mine) then return end
	-- your own: "From  You" (the user 2026-12-18: "...")
	if mine then return "You", UnitClassRGB("player") end
	local name = Plain(UnitName(source), "string")
	if not name or name == "" then return end
	return name, UnitClassRGB(source)
end
local function OnAura(method)
	return function(tooltip, unit, which, filter)
		if tooltip ~= GameTooltip or tooltip:IsForbidden() or not (db and db.auraSource) then return end
		local name, r, g, b = AuraCaster(AURA_READS[method], unit, which, filter)
		if not name then return end
		tooltip:AddDoubleLine("From", name, 0.52, 0.54, 0.57, r or 1, g or 1, b or 1)
		tooltip:Show()
	end
end

local hooked, barHooked

-- Blizzard's HealthBar_OnValueChanged runs from the bar's OnUpdate every frame and paints it green/yellow/red by
-- health (seen live 2026-09-22 as a flicker between green and the class colour). It runs first; this puts the class
-- colour back right after it. When no class colour applies, Blizzard's own colour stands. Hooked the first time the
-- class-coloured bar is chosen (plan 2026-10-12 Task 25), not at load: it stays until /reload and checks the choice.
local function HookHealthBar()
	if barHooked or not HealthBar_OnValueChanged then return end
	barHooked = true
	hooksecurefunc("HealthBar_OnValueChanged", function(bar)
		if barColor and bar == GameTooltipStatusBar and db and db.healthBar == "class" then
			bar:SetStatusBarColor(barColor[1], barColor[2], barColor[3])
		end
	end)
	ns.Features.Hooked({ "unitTooltips" }, function() return db and db.healthBar == "class" or false end)
end

-- 0.89.3: no module switch; the post-calls go in once a line, the class-coloured bar or the anchor is on.
local LINES = { "targetLine", "targetedBy", "classColorNames", "guildRank", "questItems", "showIDs", "atCursor", "gatherSkill", "auraSource" }
local function AnyOn(settings)
	if settings.healthBar == "class" then return true end
	-- Items (Modules/Tooltips/ItemCompare.lua): the "If equipped" block rides the item post-call
	if settings.compare == "shift" then return true end
	for _, key in ipairs(LINES) do if settings[key] then return true end end
	return false
end

local BackTooltips -- below

local function Refresh(settings)
	db = settings
	if ns.GatherSkill then ns.GatherSkill.Refresh(db) end
	if GameTooltipStatusBar then GameTooltipStatusBar:SetAlpha(db.healthBar == "hidden" and 0 or 1) end
	Guard(BackTooltips)()
	if db.healthBar ~= "class" then barColor = nil else HookHealthBar() end
	if hooked and ns.QuestItems then ns.QuestItems.Start() end -- its quest log events follow its line (Task 28)
	-- Items: the comparison setting, the link's place (Modules/Tooltips/ItemCompare.lua); nothing while both are off
	if ns.ItemCompare then Guard(ns.ItemCompare.Refresh)(db) end
	if hooked or not (AnyOn(db) or (ns.QuestItems and ns.QuestItems.BooksOn())) then return end -- the books' lines ride the item post-call
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then
		ns.Print("tooltips are off: this client lacks the tooltip data API.")
		return
	end
	hooked = true
	-- The unit, item and spell post-calls and the anchor hook go in together: each of the four tiles keeps them.
	ns.Features.Hooked({ "unitTooltips", "questItemTooltips", "tooltipIDs", "tooltipAtCursor", "gatherTooltips", "auraSourceTooltips" }, function()
		return db ~= nil and (AnyOn(db) or (ns.QuestItems ~= nil and ns.QuestItems.BooksOn())) and true or false
	end)
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, Guard(OnUnit))
	-- Quest info first (Modules/Tooltips/QuestItems.lua), so its lines sit above the item ID and the later modules' lines.
	if ns.QuestItems then
		ns.QuestItems.Start()
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.QuestItems.OnItem)
	end
	-- "If equipped" under the quest lines, above the IDs (it checks its setting itself)
	if ns.ItemCompare then TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.ItemCompare.OnItem) end
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(AddID("Item ID")))
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, Guard(AddID("Spell ID")))
	-- a buff's or debuff's own spell ID too (the user 2026-12-18: "..." on aura tooltips)
	if Enum.TooltipDataType.UnitAura then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.UnitAura, Guard(AddID("Spell ID")))
	end
	-- Herb and ore nodes (Modules/Tooltips/GatherSkill.lua; it checks its setting itself)
	if ns.GatherSkill and Enum.TooltipDataType.Object then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, Guard(ns.GatherSkill.OnObject))
	end
	-- Who cast a buff: after the game filled the tooltip (each checks its setting itself)
	for method in pairs(AURA_READS) do
		if type(GameTooltip[method]) == "function" then hooksecurefunc(GameTooltip, method, Guard(OnAura(method))) end
	end
	-- At the cursor: only the anchor type changes (SetAnchorType, as Blizzard's own EncounterJournal and EquipmentFlyout
	-- do on an owned tooltip). Until 0.79 this was SetOwner inside the hook, which owned the tooltip again from addon
	-- code over Blizzard's own SetOwner (the taint audit).
	hooksecurefunc("GameTooltip_SetDefaultAnchor", Guard(function(tooltip)
		if db.atCursor and tooltip == GameTooltip and not tooltip:IsForbidden() and tooltip.SetAnchorType then
			tooltip:SetAnchorType("ANCHOR_CURSOR_RIGHT", 18, -18)
		end
	end))
	local refresh = Guard(RefreshTargetedBy)
	-- pet events: upvalues and a timer only (rulebook "Events fired inside a secure call"; docs/harness/petevents.lua)
	watcher:SetScript("OnEvent", Guard(function()
		if not shownGUID or pending then return end
		pending = true
		C_Timer.After(THROTTLE, refresh)
	end))
	-- The tooltip closing ends the watch.
	GameTooltip:HookScript("OnHide", function()
		shownGUID = nil
		Watch(false)
	end)
end

-- Background opacity (0.99.0, the user: "..."): Blizzard's tooltip background is a
-- see-through texture (SharedTooltip_SetBackdropStyle sets its centre colour at alpha 1 and it still shows through),
-- so a plain colour change cannot make it denser. A backing of ours - a frame of our own on UIParent in the strata just
-- under the tooltip's, inside its border, in Blizzard's own background colour at the chosen opacity -
-- sits behind each tooltip while it shows. Nothing is set on Blizzard's tooltips; HookScript only follows their show,
-- hide and level. 0 = Blizzard's look: nothing is built or hooked.
local BACKED = { "GameTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefTooltip", "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2" }
local BACK_INSET = 3
local backings = {}

local function BackColor()
	local c = rawget(_G, "TOOLTIP_DEFAULT_BACKGROUND_COLOR")
	if type(c) == "table" and c.GetRGB then return c:GetRGB() end
	return 0.09, 0.09, 0.19
end

-- Under the tooltip: in the strata just below its own, at the top of it (a level under the tooltip in its own strata
-- would depend on levels the game may set lower than UIParent's children get), so it covers the bags and our windows
-- and nothing of the tooltip.
local STRATA_BELOW = { TOOLTIP = "FULLSCREEN_DIALOG", FULLSCREEN_DIALOG = "FULLSCREEN", FULLSCREEN = "DIALOG", DIALOG = "HIGH",
	HIGH = "MEDIUM", MEDIUM = "LOW", LOW = "BACKGROUND" }
local BACK_LEVEL = 9900

local function PlaceBacking(tip, back)
	if not (db and (tonumber(db.backOpacity) or 0) > 0) or tip:IsForbidden() or not tip:IsShown() then back:Hide() return end
	local okS, strata = pcall(tip.GetFrameStrata, tip)
	back:SetFrameStrata(okS and STRATA_BELOW[strata] or "FULLSCREEN_DIALOG")
	back:SetFrameLevel(BACK_LEVEL)
	local r, g, b = BackColor()
	back.texture:SetColorTexture(r, g, b, math.min(100, math.max(0, tonumber(db.backOpacity) or 0)) / 100)
	back:Show()
end

function BackTooltips()
	ns.Style.SetPlateOpacity(db and db.backOpacity) -- our own cards on the same plate follow it
	if not (db and (tonumber(db.backOpacity) or 0) > 0) then
		for _, back in pairs(backings) do back:Hide() end
		return
	end
	for _, name in ipairs(BACKED) do
		local tip = rawget(_G, name)
		if type(tip) == "table" and tip.HookScript and not backings[tip] then
			local back = CreateFrame("Frame", nil, UIParent)
			back:EnableMouse(false)
			back.texture = back:CreateTexture(nil, "BACKGROUND")
			back.texture:SetAllPoints()
			pcall(back.SetPoint, back, "TOPLEFT", tip, "TOPLEFT", BACK_INSET, -BACK_INSET)
			pcall(back.SetPoint, back, "BOTTOMRIGHT", tip, "BOTTOMRIGHT", -BACK_INSET, BACK_INSET)
			back:Hide()
			backings[tip] = back
			tip:HookScript("OnShow", function(self) PlaceBacking(self, back) end)
			tip:HookScript("OnHide", function() back:Hide() end)
		end
	end
	for tip, back in pairs(backings) do PlaceBacking(tip, back) end
end

ns.Tooltips = { OnUnit = Guard(OnUnit), RefreshTargetedBy = Guard(RefreshTargetedBy), AnyOn = AnyOn, AuraCaster = AuraCaster, -- for the harness
	Backing = function(tip) return backings[tip] end }

ns.RegisterModule(MODULE_ID, {
	group = "Tooltips",
	title = "Tooltips",
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { healthBar = "blizzard", classColorNames = false, backOpacity = 0, compare = "always", linkAboveChat = false },
	neutral = { targetLine = false, targetedBy = false, classColorNames = false, guildRank = false, healthBar = "blizzard",
		showIDs = false, atCursor = false, questItems = false, backOpacity = 0, compare = "always", linkAboveChat = false,
		gatherSkill = false, auraSource = false },
	-- The setup's Quality of life: the lines only; the colours and the backing are Screen extras (Data/SetupGroups.lua).
	qolLine = "Tooltip lines",
	defaults = {
		targetLine = true, targetedBy = true, classColorNames = true, guildRank = true,
		healthBar = "class", -- "blizzard", "class" or "hidden"
		showIDs = false, atCursor = false,
		questItems = true,
		gatherSkill = true, -- 0.99.363: the skill a herb, ore or skinnable corpse needs (Modules/Tooltips/GatherSkill.lua)
		auraSource = true, -- 0.99.464: who cast a buff or debuff (AuraCaster above)
		backOpacity = 90, -- 0.99.0: the backing behind the tooltip (0 = Blizzard's see-through background alone)
		-- Items (Modules/Tooltips/ItemCompare.lua, the user 2026-11-15): Blizzard's comparison tooltips only while Shift is
		-- held ("shift"; "always" = the game's own setting) with a short "If equipped" block instead; links above the chat
		compare = "shift",
		linkAboveChat = true,
	},
	-- 0.99.459 (the user, 2026-12-09: new features come on): on under Quality of life too; the row is newer than its
	-- frozen preset, which gave it Off's value
	qolDefaults = { gatherSkill = true, auraSource = true },
	OnEnable = Refresh,
	Refresh = Refresh,
})
-- 0.99.459: a saved off goes (it shipped off under Quality of life): the setup's default applies
ns.Migrations.NowOn("0.99.459", MODULE_ID, { gatherSkill = false })

-- 0.89.3 (plan 2026-10-12 Task 23): "Enhance tooltips" retires; each line is its own switch. A line that did nothing
-- while it was off goes off, the health bar to Blizzard's. Before, a fresh install (Off) had the unit lines, the bar's
-- class colour and quest info on under the switch that was off.
ns.Migrations.Split({ id = "tooltipsLinesSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = { targetLine = false, targetedBy = false, classColorNames = false, guildRank = false, healthBar = "blizzard",
		showIDs = false, atCursor = false, questItems = false },
	oldDefaults = {
		spookie = { targetLine = true, targetedBy = true, classColorNames = true, guildRank = true, healthBar = "class",
			showIDs = false, atCursor = false, questItems = true },
		neutral = { targetLine = true, targetedBy = true, classColorNames = true, guildRank = true, healthBar = "class",
			showIDs = false, atCursor = false, questItems = true },
		-- Quality of life's (the 0.89.2 preset over Off's): the same with item and spell IDs.
		qol = { targetLine = true, targetedBy = true, classColorNames = true, guildRank = true, healthBar = "class",
			showIDs = true, atCursor = false, questItems = true },
	} })

-- Test mode (Bags and tooltips > Tooltips; menu v3, plan 2026-10-19 Task 12): GameTooltip owned by the page's Test band
-- (Panel.Band), showing the Hearthstone (6948) to its right, outside the window: this module's post-call adds the IDs and
-- Owned.lua's the counts, as on any item tooltip. One 2 s ticker shows it again when something hid it (a row's tooltip
-- that owns it meanwhile is left alone). Stop hides it while it is still the band's.
local TEST_ITEM = 6948
ns.modules[MODULE_ID].test = (function()
	local ticker, owner
	local function ShowTip()
		if not owner then return end
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(TEST_ITEM)
		GameTooltip:Show()
	end
	return {
		Start = function()
			owner = ns.Panel and ns.Panel.Band and ns.Panel.Band("test")
			ShowTip()
			if ticker then ticker:Cancel() end
			local mine
			mine = C_Timer.NewTicker(2, Guard(function()
				if ticker ~= mine then return end -- a ticker Stop cancelled draws nothing
				if not GameTooltip:IsShown() then ShowTip() end
			end))
			ticker = mine
		end,
		Stop = function()
			if ticker then ticker:Cancel() ticker = nil end
			if owner and GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
			owner = nil
		end,
		Shown = function()
			return (ticker ~= nil and owner ~= nil and GameTooltip:IsOwned(owner) and GameTooltip:IsShown()) and true or false
		end,
	}
end)()

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Units", rows = {
			{ "targetLine", "classColorNames" },
			{ "targetedBy", "guildRank" },
			{ "healthBar" },
		}, options = {
			{ key = "targetLine", label = "Who they are targeting", type = "check", tip = "A \"Targeting\" line with the unit's target, in class or reaction color. A unit the game keeps secret gets none." },
			{ key = "targetedBy", label = "Targeted by", type = "check", tip = "Who else has the unit targeted (never you). Only your pet, your group and units with a nameplate on screen can be seen; anyone else is missed, and the game may hide some of them in instances." },
			{ key = "classColorNames", label = "Player names in class color", type = "check" },
			{ key = "guildRank", label = "Guild rank after the guild name", type = "check" },
			{ key = "healthBar", label = "Health bar", type = "choice", choices = {
				{ value = "blizzard", label = "Blizzard" }, { value = "class", label = "Class color" }, { value = "hidden", label = "Hidden" } },
				tip = "Class color: players' bars in their class color. Hidden: no bar." },
		} },
		{ title = "Items", search = "item comparison compare equipped shift stat changes if equipped link chat position", options = {
			{ key = "compare", label = "Item comparison", type = "choice", choices = {
				{ value = "shift", label = "Hold Shift" }, { value = "always", label = "Always" } },
				tip = "Hold Shift: Blizzard's Equipped tooltips only while you hold Shift; the item's own tooltip shows what changes for you if you equip it. Always: the game's own setting." },
			{ key = "linkAboveChat", label = "Links above the chat", type = "check",
				tip = "A link you click in chat (an item, a quest, a spell) opens above the chat, not over your action bars." },
		} },
		{ title = "Look", search = "tooltip background opacity transparent see through dark readable", options = {
			{ key = "backOpacity", label = "Background opacity", type = "slider", min = 0, max = 100, step = 5, unit = "%",
				tip = "A dark backing behind every tooltip and card, in Blizzard's own background colour, so the bags or the world behind it do not show through. 0 is Blizzard's see-through background alone, on tooltips only." },
		} },
		{ title = "Extras", search = "quest items bags objectives progress gathering herbalism mining skinning node skill buff debuff aura caster who cast from", options = {
			{ key = "questItems", label = "Quest info on items", type = "check", tip = "An item's tooltip names the quests it is for: in your log with its progress, not taken, or done (grey), and the quest an item begins. A mob your quests want slain or looted says what it drops for which quest. A libram, a class book and other things you hand in for an item say what you get, where, and what else it takes." },
			{ key = "gatherSkill", label = "Gathering skill on nodes", type = "check", tip = "Herbs, ore and skinnable corpses show the skill they need. Orange, yellow, green: your chance of a skill-up. Grey: none. Red: too low." },
			{ key = "auraSource", label = "Who cast a buff", type = "check", tip = "A buff or debuff from someone else names who cast it. Not in combat: the game hides it from addons there." },
			{ key = "showIDs", label = "Item and spell IDs", type = "check" },
			{ key = "atCursor", label = "Anchor at cursor", type = "check" },
		} },
	},
}
