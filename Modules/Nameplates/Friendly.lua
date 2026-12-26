-- Nameplates > Friendly plates: friendly players and NPCs as a name only, the name's text, a guild line under it,
-- and small icons above the name - crowd control on your teammates and the big cooldowns they have up.
-- (docs/research/betterblizzplates-study.md section 5, phase 3: our own design.)
--
--   * Players, name only: Blizzard's own cvar nameplateShowOnlyNameForFriendlyPlayerUnits (live cvars 2026-09-22,
--     default 0), switched on while "Friendly players" is ticked and put back to the player's own value when it is not
--     (ApplyCvars). Blizzard then lays the plate out itself (Camelot hides the level disc for them:
--     Camelot/Blizzard_NamePlateLevelFrame.lua). Class-coloured names are its cvar
--     nameplateUseClassColorForFriendlyPlayerUnitNames, the same way with its own check. Until the options audit of
--     2026-10-18 both were written "0" whenever any friendly feature was on, which turned Blizzard's own settings off.
--   * NPCs, name only: no cvar exists, so the health bar container and the level box go to alpha 0 - alpha only, set
--     on every plate hand-out and put back when a plate goes to another unit (Filters.lua's lesson: never Hide()).
--     A name-only NPC stays a name on your target; with "Keep the NPC's bar on your target" (npcBarOnTarget, off by
--     default since 0.88.9) its alpha follows UnitIsUnit(unit, "target") through SetAlphaFromBoolean, which takes a
--     secret answer as it is. Neutral (yellow, UnitReaction 4) NPCs you can interact with (UnitIsInteractable: town
--     and faction NPCs, never the yellow mobs you hunt) get the same look (2026-10-12), and
--     every name-only NPC's name is painted in its reaction colour (green / yellow). While the NPC is in combat
--     (UnitAffectingCombat; a secret answer counts as yes) its bar shows. Hostile NPCs are never touched.
--     The names follow your friendly plates key (section "Your friendly plates key"): with friendly NPC or friendly
--     player plates switched off, a name-only NPC shows nothing at all.
--   * The name: font, size and outline on Blizzard's FontString (widget calls, as the Health bar page does), on every
--     new plate from the plate bus (PlateBus.lua, the last consumer) and after the Health bar page's re-layout passes
--     (AfterLayout, with that page on or off).
--   * Guild: a FontString of ours under the name, "<Guild>", from GetGuildInfo(unit); a secret name goes in through
--     SetFormattedText untouched (rulebook 6.2). PvP titles would mean writing Blizzard's name text: not done.
--   * Health in the name: the name (and the guild line) drawn twice, the filled copy clipped at the right edge of an
--     invisible StatusBar's fill that the engine moves with the unit's secret health (section "Health in the name").
--   * Icons above the name: the shared engine (PlateAuras.lua), a container per friendly player centred on the name -
--     the full set for your group; with "Only on my group" off a light set (one icon per group) for other players,
--     out of combat only while they have an aura to show (section "Strangers"). Sets come from PlateAuras' builder.
--     Crowd control and dispellable debuffs come from the game's own categories - for a friend's debuffs the engine
--     refuses spell lists (Blizzard_AuraContainerUtil.lua:59-120). Cooldowns are a friend's buffs, where a spell list
--     is allowed: the checklist on this page.
--   * Your buffs (a second row: the buffs you cast on a friendly player) and the raid target marker's place beside the
--     name: BuffRow.lua (this file's main chunk is near Lua's 200 locals), called from Refresh, Decorate and the preview.

local _, ns = ...

local Style = ns.Style
local P = ns.PlateAuras
local issecret = issecretvalue or function() return false end
local F = {}
ns.PlateFriendly = F

local MODULE_ID = "plateFriendly"
local BLIZZARD = Style.BLIZZARD_TEXTURE
local db

local Guard = ns.Guard("friendly plates")
local DATA = P.DATA

-- The player's own values of the cvars we write, kept to put back when its features go off (a record: never part of
-- a reset or a profile).
ns.RECORDS.friendlyCvarsWas = true
ns.RECORDS.npcPlatesHeld = true -- true while the friendly NPC plates are off because your friendly plates key is (FollowKey)

local CVARS = {
	nameOnly = "nameplateShowOnlyNameForFriendlyPlayerUnits",
	classColor = "nameplateUseClassColorForFriendlyPlayerUnitNames",
}

-- A friendly plate feature that needs a pass over the plates: name only (players, NPCs), the icons above the name, the
-- guild line and the name's look (nameLook: font, size, outline). Each piece also checks its own key. The class-coloured
-- names are only the game's setting (ApplyCvars) and need no pass (options audit 2026-10-18). The Modules overview's
-- three tiles cover them all (Data/Features.lua: name only, icons, the name look's three), so every tile off is
-- nothing on (Task 29).
local function AnyOn(settings)
	return settings and (settings.nameOnlyPlayers or settings.nameOnlyNpcs or settings.icons or settings.guild
		or settings.nameLook) and true or false
end
F.AnyOn = AnyOn

local function Active()
	return AnyOn(db)
end

--------------------------------------------------------------------------------
-- The game's switches
--------------------------------------------------------------------------------

local cvarPending = false
local function CVarValue(cvar)
	local value = GetCVar(cvar)
	if value == true then return "1" end
	if value == false or value == nil then return "0" end
	return tostring(value)
end

local function ApplyCvars()
	if not db then return end
	if InCombatLockdown() then cvarPending = true return end
	cvarPending = false
	if type(db.friendlyCvarsWas) ~= "table" then db.friendlyCvarsWas = {} end
	local was = db.friendlyCvarsWas
	-- Each cvar is ours only while its own check is on: switched on then, the player's own value back when it goes off.
	-- An unticked check never writes Blizzard's setting.
	local want = { [CVARS.nameOnly] = db.nameOnlyPlayers, [CVARS.classColor] = db.classColor }
	for cvar, on in pairs(want) do
		if on then
			local current = CVarValue(cvar)
			if was[cvar] == nil then was[cvar] = current end
			if current ~= "1" then pcall(SetCVar, cvar, "1") end
		elseif was[cvar] ~= nil then
			if CVarValue(cvar) ~= was[cvar] then pcall(SetCVar, cvar, was[cvar]) end
			was[cvar] = nil
		end
	end
end
F.ApplyCvars = ApplyCvars

--------------------------------------------------------------------------------
-- Name only for NPCs, the name's look, the guild line
--------------------------------------------------------------------------------

local hidden = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its bars carry our alpha 0
local styled = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its name carries our font
local guilds = setmetatable({}, { __mode = "k" }) -- unit frame -> our guild FontString
local guildStyled = setmetatable({}, { __mode = "k" }) -- our guild FontString -> the styleGen its look was set in
local previewKind = setmetatable({}, { __mode = "k" }) -- preview unit frame (no unit) -> the kind it stands for
-- The look's generation: bumped on every settings change of this page and of the Health bar page (F.ForgetCap). What
-- only settings decide - the guild line's font, the health name's copied look, the icons' look - is set once per
-- generation on each frame, not on every hand-out (the plate burst audit, 2026-10-12: a city's 60 plates redid it all).
local styleGen = 1

-- The Name and level page's level look (Appearance.lua LevelMode: Blizzard's box while that page is off).
local function LevelMode()
	local A = ns.NameplateAppearance
	return A and A.LevelMode and A.LevelMode() or "box"
end

-- The level box's alpha the Name and level page wants (it hides the level there when asked).
local function LevelAlpha()
	return LevelMode() == "hidden" and 0 or 1
end

-- The unit's reaction to you (1-8: hostile 1-3, neutral 4, friendly 5-8) when the client says it plainly, else nil.
local function Reaction(unit)
	local ok, reaction = pcall(UnitReaction, unit, "player")
	if ok and type(reaction) == "number" and not issecret(reaction) then return reaction end
end

-- A yellow NPC you deal with - gossip, quests, a vendor, a trainer: UnitIsInteractable, the game's own answer to "can
-- you interact with it" (the gamepad's Interact button asks it before Attack, Blizzard_GamepadActionBars/
-- MainActionBarFrame.lua:182-196; present on Forever, live dump). A yellow mob you hunt is not interactable and keeps
-- its enemy plate untouched (the user, 0.88.8: "..."). A secret
-- or missing answer counts as no: the normal plate.
local function Interactable(unit)
	if type(UnitIsInteractable) ~= "function" then return false end
	local ok, answer = pcall(UnitIsInteractable, unit)
	return ok and not issecret(answer) and answer == true
end

-- "friendlyPlayer", "friendlyNpc", "neutralNpc" (a yellow NPC you interact with: you can attack it, so the engine's
-- kind says enemy; the user, 2026-10-12: "..."), "enemy"
-- (a yellow mob too) or nil.
local function KindOf(frame)
	local preview = previewKind[frame]
	if preview then return preview end
	local unit = frame.unit
	if type(unit) ~= "string" then return nil end
	local kind, player = P.UnitKind(unit)
	if kind == "enemy" and player == false and Reaction(unit) == 4 and Interactable(unit) then return "neutralNpc" end
	return kind
end
F.KindOf = KindOf

local function IsNpc(kind) return kind == "friendlyNpc" or kind == "neutralNpc" end
local function IsFriendlyLook(kind) return kind == "friendlyPlayer" or kind == "friendlyNpc" end

-- The NPC is fighting (UnitAffectingCombat: in combat with you or anyone; a neutral beast you pull, a guard at
-- work): its bar stays. A secret answer counts as fighting.
local function Fighting(unit)
	if type(unit) ~= "string" then return false end
	local ok, combat = pcall(UnitAffectingCombat, unit)
	if not ok then return false end
	if issecret(combat) then return true end
	return combat == true
end

-- gone: the NPC's name is hidden by your friendly plates key; its bar stays hidden then, on your target too.
local function SetBars(frame, unit, hide, gone)
	local level = frame.PlayerLevelDiffFrame
	if hide then
		hidden[frame] = true
		local byTarget = db.npcBarOnTarget and not gone
		local isTarget
		if byTarget and type(unit) == "string" then
			local ok, answer = pcall(UnitIsUnit, unit, "target")
			if ok then isTarget = answer end
		end
		-- the bar's alpha is shared with Totems.lua's "hide their health bar": through the engine's one owner
		P.HoldBar(frame, "friendly", byTarget and { byTarget = true, target = isTarget } or { full = true })
		if level then
			if type(isTarget) ~= "nil" and level.SetAlphaFromBoolean then
				pcall(level.SetAlphaFromBoolean, level, isTarget, 1, 0)
			else
				pcall(level.SetAlpha, level, 0)
			end
		end
	elseif hidden[frame] then
		hidden[frame] = nil
		P.HoldBar(frame, "friendly", nil)
		if level then pcall(level.SetAlpha, level, LevelAlpha()) end
	end
end

local function NameFlags()
	return db.nameOutline ~= "default" and Style.Flags(db.nameOutline, db.nameSharp) or nil
end

local function StyleName(frame, friendly)
	local name = frame.name
	if not name then return end
	if friendly then
		styled[frame] = true
		Style.ApplyNameFont(name, db.nameFont ~= BLIZZARD and db.nameFont or nil, db.nameSize, NameFlags(), true)
		pcall(name.SetTextHeight, name, db.nameSize)
	elseif styled[frame] then
		styled[frame] = nil
		-- Blizzard's own back, unless the Name and level page restyles every name itself (its pass ran or runs anyway)
		local A = ns.NameplateAppearance
		if not (A and A.TextActive and A.TextActive()) then Style.ApplyNameFont(name, nil, nil, nil, true) end
	end
end

-- Name-only NPCs: the name in its reaction's colour, the game's own (FACTION_BAR_COLORS: yellow for neutral, green for
-- friendly; the user, 2026-10-12). Blizzard paints the name again on every name pass (CompactUnitFrame_UpdateName:
-- white, or the selection colour in the Legacy style, Blizzard_UnitFrame/Shared/CompactUnitFrame.lua:858-886); ours
-- follows right after it from the post-hook on that global function (HookNameUpdates below). Dead and tap-denied
-- units keep Blizzard's grey. Taken off: the colour Blizzard's own pass would give (no Blizzard function is called).
local REACTION_FALLBACK = { [4] = { 0.9, 0.7, 0 }, [5] = { 0, 0.6, 0.1 } } -- classic FACTION_BAR_COLORS
local PREVIEW_REACTION = { friendlyNpc = 5, neutralNpc = 4 }
local tinted = setmetatable({}, { __mode = "k" }) -- unit frame -> the reaction its name is painted in
F.TintOf = function(frame) return tinted[frame] end -- docs/harness/plateauras.lua

local function ReactionRGB(reaction)
	local c = type(FACTION_BAR_COLORS) == "table" and FACTION_BAR_COLORS[reaction]
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b end
	c = REACTION_FALLBACK[reaction >= 5 and 5 or 4]
	return c[1], c[2], c[3]
end

local function Greyed(unit)
	if type(unit) ~= "string" then return false end
	for _, ask in ipairs({ UnitIsTapDenied, UnitIsDead }) do
		local ok, answer = pcall(ask, unit)
		if ok and not issecret(answer) and answer == true then return true end
	end
	return false
end

local function PaintName(frame)
	local reaction, name = tinted[frame], frame.name
	if not (reaction and name) then return end
	if not previewKind[frame] and Greyed(frame.unit) then return end
	pcall(name.SetVertexColor, name, ReactionRGB(reaction))
end
local GuardedPaint = Guard(PaintName)

local HookNameUpdates -- below (Health in the name): the post-hook on Blizzard's name pass
local function TintName(frame, on)
	local reaction = on and (PREVIEW_REACTION[previewKind[frame]] or Reaction(frame.unit))
	if reaction and reaction < 4 then reaction = nil end
	if reaction then
		tinted[frame] = reaction
		HookNameUpdates()
		PaintName(frame)
	elseif tinted[frame] then
		tinted[frame] = nil
		local name, unit = frame.name, frame.unit
		if not name or previewKind[frame] then return end
		local r, g, b = 1, 1, 1
		local options = frame.optionTable
		if type(options) == "table" and options.colorNameBySelection == true and type(unit) == "string" then
			local ok, sr, sg, sb = pcall(UnitSelectionColor, unit)
			if ok and type(sr) == "number" and not issecret(sr) and not issecret(sg) and not issecret(sb) then r, g, b = sr, sg, sb end
		end
		pcall(name.SetVertexColor, name, r, g, b)
	end
end

-- The name centred over the plate while it is shown as a name only: one anchor of ours on Blizzard's name (below,
-- CentreAnchor). Every layout pass of Blizzard's (UpdateAnchors) is followed by ours (AfterLayout), so the centre
-- comes back after each. A plate that stops being name only (handed to an enemy, a setting off) only forgets the mark
-- on the layout path: Blizzard's pass has just anchored the name itself and the Health bar page has added its own
-- anchors (the cut before the health numbers, Appearance.lua) - putting Blizzard's anchors back there would wipe
-- those. Blizzard's own anchors are put back where no layout pass runs: a settings change (Refresh, the Health bar
-- page's) and a plate event such as an NPC's bar coming back in combat (CentreName).
local centred = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its name carries our CENTER
F.CentredOf = function(frame) return centred[frame] end -- docs/harness/plateauras.lua

-- Whether Blizzard draws this plate name only (frame:IsShowOnlyName): a plain true; a refusal, a secret answer or no
-- such method is false. One copy for the five places that asked (2026-10-19; two of them compared the answer unchecked).
local function ShowsOnlyName(frame)
	local ok, only = pcall(function() return frame.IsShowOnlyName and frame:IsShowOnlyName() end)
	return ok and not issecret(only) and only == true
end

local function BlizzardJustify(frame)
	if ShowsOnlyName(frame) then return "CENTER" end
	local options = NamePlateSetupOptions
	local styles = NamePlateConstants and NamePlateConstants.NAME_ANCHOR_STYLES
	if type(options) ~= "table" or type(styles) ~= "table" then return "LEFT" end
	if options.unitNameAnchorStyle == styles.InsideHealthBar then return "LEFT" end
	if options.unitNameAnchorStyle == styles.CenteredAboveHealthBar then return "CENTER" end
	return options.nameJustificationWhenAboveHealthBar or "LEFT"
end

-- Why a justification alone left the name off-centre (the user, 0.87.42: "..."):
-- Blizzard spans the name across the HealthBarsContainer, and on a player's plate that container stops short of the
-- plate's right edge by the level box's width (UpdateAnchors :702-707: xOffset = -levelFrameWidth while the level box
-- shows - for every player outside your party, PlayerLevelDiffFrame:ShouldDisplay). A centred text in that span sits
-- half a level box left of the character, and a long name is cut ("Ultrafather Foreverp..."). So while a plate is name
-- only, its name gets one anchor of ours: BOTTOM (CENTER inside the bar) on the container, moved right by half of what
-- the container lacks on the right against the left - read from the anchors' own offsets where the client allows it
-- (our previews), else worked out from the level box (LevelGap: a real plate's anchors cannot be read). One point and no
-- width: the name is as wide as its text, never cut, and its centre is the plate's at any length and size. The guild
-- line hangs from the name's BOTTOM and the icons from its TOP, so all three share the axis. Blizzard re-anchors the
-- name on every layout pass; ours follows every pass (AfterLayout). Going off, Blizzard's own anchors are put back.

-- The x offset of region's `side` edge ("LEFT" / "RIGHT") from the same edge of `frame`, by following the anchor
-- chain (each point on that side, to the same side of its relative frame); nil when the chain is not that simple.
local function EdgeX(region, side, frame)
	local total = 0
	for _ = 1, 6 do
		if region == frame then return total end
		local nextRegion, offset
		for index = 1, 4 do
			local ok, point, rel, relPoint, x = pcall(region.GetPoint, region, index)
			if not ok or type(point) ~= "string" or issecret(point) or issecret(relPoint) or issecret(x) then break end
			if rel and not issecret(rel) and type(relPoint) == "string" and point:find(side, 1, true) and relPoint:find(side, 1, true) and type(x) == "number" then
				nextRegion, offset = rel, x
				break
			end
		end
		if not nextRegion then return nil end
		total = total + offset
		region = nextRegion
	end
	return nil
end

local function AnchorStyle()
	local options = NamePlateSetupOptions
	local styles = NamePlateConstants and NamePlateConstants.NAME_ANCHOR_STYLES
	if type(options) ~= "table" or type(styles) ~= "table" then return nil, options end
	return options.unitNameAnchorStyle == styles.InsideHealthBar and "inside" or "above", options
end

-- The Name and level page's own name offset (X / Y), which our anchor replaces with Blizzard's.
local function NameShift()
	local A = ns.NameplateAppearance
	local look = ns.GetDB("nameplateAppearance")
	if not (look and A and A.TextActive and A.TextActive()) then return 0, 0 end
	return tonumber(look.nameX) or 0, tonumber(look.nameY) or 0
end

-- What the container lacks on the right when its anchors cannot be read: a real plate's never can ("Can't measure
-- restricted regions", /spookie probe friendly in game 0.88.1 - the shift was 0 and the name sat half a level box
-- left). Blizzard stops it a level box short while the box shows (UpdateAnchors :702-707), and so does the Name and
-- level page's Number look (Appearance.lua, LevelBars); its Hidden look gives the room back.
local function LevelGap(frame)
	if LevelMode() == "hidden" then return 0 end
	local A = ns.NameplateAppearance
	if not (A and A.LevelShows) or A.LevelShows(frame) == false then return 0 end
	return A.LevelWidth(frame)
end

-- The name's own height on a name-only plate (Name > Offset Y, nameY, plate units; 0 = Blizzard's place over the bars,
-- the look before it existed). The user, 2026-10-21: the name sits too high above everyone and covers an NPC's quest
-- mark. Only while the name stands alone (alone: a player's name-only plate, an NPC whose bar is faded): an NPC whose
-- bar is back (in combat, on your target with "Keep the NPC's bar") has its name over the bar again, not on it. From
-- -40, the name's foot on the plate's bottom edge at Blizzard's Medium size (cast bar 16 + gap 2 + health bar 20 + the
-- name's gap 2, Camelot/Blizzard_NamePlateConstants.lua), the nearest to the character a plate reaches, to +20.
-- player: a friendly player's plate takes its own height (namePlayerY, 0.99.83): the user, 2026-11-09, lowered the
-- names to see an orc NPC's quest mark and a troll player's name sank into his head - an NPC's lone name stands over
-- its faded bars, a player's name-only plate is the engine's own, and players carry no quest mark to clear.
-- Per race and sex (the user 2026-11-25: the game's name point sits higher on a troll male, lower on an orc female;
-- orc males are right): a lift of its own for each, set in the game on your target (Name > "..."), RACE_Y the shipped ones. Keyed "<race file name>:<UnitSex>"; a unit the game gives no plain race or sex for
-- (an NPC it does not tell, a secret) gets none.
-- The user's own, tuned in the game on Horde (report 2026-11-25 20:55); Alliance races to come. NPCs: the game hides
-- their race on Forever (raceProbe: 258 of 258 NPC plates hidden), so these are players' only.
local RACE_Y = {
	["Orc:2"] = 8, ["Orc:3"] = 15,
	["Scourge:2"] = 8, ["Scourge:3"] = 8,
	["Skyborne:2"] = 10, ["Skyborne:3"] = 16, -- the user's own profile (upload 2026-11-25 22:56)
	["Tauren:2"] = 1,
	["Troll:2"] = 3, ["Troll:3"] = 3, -- the user: "..."
}
local function RaceKey(unit)
	if not unit then return nil end
	local okR, _, race = pcall(UnitRace, unit)
	local okS, sex = pcall(UnitSex, unit)
	race = okR and ns.Plain(race, "string") or nil
	sex = okS and ns.Plain(sex, "number") or nil
	if not race or race == "" or not sex then return nil end
	return race .. ":" .. sex
end
-- (0.99.244's raceProbe record, 2026-11-25: players' race and sex are plain on every plate; an NPC's are hidden on its
-- plate and on your target alike, 258 of 258 - so NPCs get no race height)
local function RaceLift(unit)
	local key = RaceKey(unit)
	if not key then return 0 end
	local own = db and type(db.raceY) == "table" and tonumber(db.raceY[key])
	return own or RACE_Y[key] or 0
end

local function NameLift(alone, player, unit)
	if not alone then return 0 end
	return (tonumber(db and (player and db.namePlayerY or db.nameY)) or 0) + RaceLift(unit)
end

-- lift: plate units up (NameLift), on top of the Name and level page's offset.
local function CentreAnchor(frame, lift)
	local name, container = frame.name, frame.HealthBarsContainer
	if not (name and container) then return end
	-- Only a preview's anchors can be read: on a real plate every GetPoint is refused (and each refusal built an error
	-- string, up to eight a pass), so a real plate goes by the level box at once.
	local left, right
	if previewKind[frame] then left, right = EdgeX(container, "LEFT", frame), EdgeX(container, "RIGHT", frame) end
	-- container centre = plate centre + (left + right) / 2; the name goes the other way by as much. Unreadable (a
	-- real plate): the insets match, so only the level box's gap on the right counts
	local shift = (left and right) and -(left + right) / 2 or LevelGap(frame) / 2
	local style, options = AnchorStyle()
	local dx, dy = NameShift()
	dy = dy + (tonumber(lift) or 0)
	pcall(name.ClearAllPoints, name)
	if style == "inside" then
		pcall(name.SetPoint, name, "CENTER", container, "CENTER", shift + dx, dy)
	else
		pcall(name.SetPoint, name, "BOTTOM", container, "TOP", shift + dx, 2 + dy)
	end
	pcall(name.SetJustifyH, name, "CENTER")
	-- Name width: as wide as its text up to the cap (db.nameWidth, % of the bars' width; 100 = the bars' width), then
	-- cut with "..." - never before; the guild line under it takes the same cap
	pcall(name.SetWidth, name, F.NameCap())
end

-- The name's (and guild line's) widest, in plate units: the bars' width x db.nameWidth %.
-- Kept for the frame it was worked out in: PlateMetrics.Get reads a dozen cvars and builds tables, and a city's plates
-- come in many to a frame, each asking two or three times.
local capAt, capValue
function F.NameCap()
	local now = GetTime()
	if capAt == now and capValue then return capValue end
	capAt, capValue = now, F.WorkOutCap()
	return capValue
end
-- A settings change (this page, the Health bar page: its width, the name's font): the cap is worked out again and the
-- look is due again on every frame (styleGen).
function F.ForgetCap()
	capAt = nil
	styleGen = styleGen + 1
end
function F.WorkOutCap()
	local content = 0
	local metrics = ns.PlateMetrics and ns.PlateMetrics.Get and ns.PlateMetrics.Get()
	if metrics then content = tonumber(metrics.content) or 0 end
	if content <= 0 then content = 120 end
	return math.floor(content * (tonumber(db and db.nameWidth) or 100) / 100 + 0.5)
end

-- Blizzard's own anchors for the name, as UpdateAnchors sets them (Blizzard_NamePlateUnitFrame.lua:733-771).
local function BlizzardAnchors(frame)
	local name, container = frame.name, frame.HealthBarsContainer
	if not (name and container) then return end
	local style, options = AnchorStyle()
	options = type(options) == "table" and options or {}
	local styles = NamePlateConstants and NamePlateConstants.NAME_ANCHOR_STYLES or {}
	local bar = container.healthBar
	local text = bar and bar.Text
	local onlyName = ShowsOnlyName(frame)
	pcall(name.ClearAllPoints, name)
	if onlyName then
		if style == "inside" then
			pcall(name.SetPoint, name, "LEFT", container, "LEFT", 4, 0)
			pcall(name.SetPoint, name, "RIGHT", container, "RIGHT", -4, 0)
		else
			pcall(name.SetPoint, name, "BOTTOMLEFT", container, "TOPLEFT", 4, 2)
			pcall(name.SetPoint, name, "BOTTOMRIGHT", container, "TOPRIGHT", -4, 2)
		end
	elseif style == "inside" then
		pcall(name.SetPoint, name, "LEFT", container, "LEFT", 4, 0)
		if text then pcall(name.SetPoint, name, "RIGHT", text, "LEFT", -2, 0) end
	elseif options.unitNameAnchorStyle == styles.CenteredAboveHealthBar then
		pcall(name.SetPoint, name, "BOTTOM", container, "TOP", 0, options.healthBarToNameAboveSpacing or 2)
	else
		pcall(name.SetPoint, name, "BOTTOMLEFT", container, "TOPLEFT", 0, options.healthBarToNameAboveSpacing or 2)
		if text then pcall(name.SetPoint, name, "RIGHT", text, "LEFT", -2, 0) end
	end
	local dx, dy = NameShift()
	if dx ~= 0 or dy ~= 0 then pcall(name.AdjustPointsOffset, name, dx, dy) end
end

-- how: "layout" right after Blizzard's own anchoring (a plate handed out, a layout pass); else a settings change
-- (Refresh) or a plate event (an NPC's bar back in combat: UNIT_FLAGS, the user 2026-10-23 - the name had stayed on
-- our centre, over the health numbers), where no pass of Blizzard's follows and its anchors are put back here, with the
-- Health bar page's own on them (Appearance.lua RelayoutText).
-- lift: the name's own height while it is ours (NameLift); going off, Blizzard's anchors carry none of it.
local function CentreName(frame, on, how, lift)
	local name = frame.name
	if not name then return end
	if on then
		centred[frame] = true
		CentreAnchor(frame, lift)
	elseif centred[frame] then
		centred[frame] = nil
		pcall(name.SetWidth, name, 0) -- our width cap off (Blizzard's anchors size it again)
		if how ~= "layout" then
			BlizzardAnchors(frame)
			pcall(name.SetJustifyH, name, BlizzardJustify(frame))
			local A = ns.NameplateAppearance
			if A and A.RelayoutText then A.RelayoutText(frame) end
		end
	end
end

-- Harness: the guild line of a plate, if one was made.
function F.GuildLineOf(frame) return guilds[frame] end

-- The guild line's place from the name's bottom centre (Name > Guild offset: guildX, guildY, plate units; 0, 0 = one
-- unit under the name, centred: the place before the setting existed). The user, 2026-10-21: the guild line was locked
-- to the name. The NPC's role line takes the same place, as it takes the guild line's size.
local function LineOffset()
	return tonumber(db.guildX) or 0, (tonumber(db.guildY) or 0) - 1
end

local function GuildText(frame)
	local text = guilds[frame]
	if not text then
		text = frame:CreateFontString(nil, "OVERLAY")
		guilds[frame] = text
	end
	return text
end

local function ShowGuild(frame, unit, sample)
	local text = guilds[frame]
	if not (Active() and db.guild) then
		if text then text:Hide() end
		return
	end
	local guild = sample
	if not sample then
		local ok, value = pcall(GetGuildInfo, unit)
		if ok then guild = value end -- kept as it is: a secret is never tested (rulebook 6.1)
	end
	-- a secret name is shown as it is; only a plain nothing hides the line
	if not issecret(guild) and type(guild) ~= "string" then
		if text then text:Hide() end
		return
	end
	text = GuildText(frame)
	-- The font, scaling, colour and place: our own FontString, which Blizzard never touches, so once per look
	-- generation (styleGen); the height, width and text on every pass.
	if guildStyled[text] ~= styleGen then
		guildStyled[text] = styleGen
		text.han = nil -- the Han check below runs again on the new look
		if SystemFont_NamePlate then Style.ApplyDefaultNameOutline(text, SystemFont_NamePlate, db.guildSize, nil)
		else Style.SetFont(text, Style.GAME_FONT, db.guildSize, "OUTLINE") end
		-- and the name's own scaling (Blizzard's names carry smoothScaling; the Health bar page may switch it off)
		local name = frame.name
		local okS, smooth = false, nil
		if name then okS, smooth = pcall(name.GetSmoothScaling, name) end
		if okS and type(smooth) == "boolean" then pcall(text.SetSmoothScaling, text, smooth) end
		pcall(text.SetWordWrap, text, false)
		local c = db.guildColor or { 0.66, 0.6, 1 }
		text:SetTextColor(c[1], c[2], c[3])
		-- centred under the name: the name's rectangle spans the plate and its text is centred in it (CentreName); the
		-- offset is a setting, so a change of it is a new styleGen (Refresh -> F.ForgetCap) and lands here at once
		text:ClearAllPoints()
		if name then text:SetPoint("TOP", name, "BOTTOM", LineOffset()) end
		pcall(text.SetJustifyH, text, "CENTER")
	end
	-- the same unit as the name (StyleName): font size and text height equal. Without SetTextHeight the line kept
	-- SystemFont_NamePlate's own text height and its glyphs were stretched to it, whatever the Size said (the user,
	-- 0.87.42: "...").
	pcall(text.SetTextHeight, text, db.guildSize)
	pcall(text.SetWidth, text, centred[frame] and F.NameCap() or 0)
	text:SetFormattedText("<%s>", guild)
	-- A guild in Han script needs a font of ours (Style.ApplyNameFont: Blizzard's slug fonts box traditional Chinese),
	-- and one in Cyrillic, Korean or Chinese under SpookieUI > Fonts' own file a family (Style.ApplyDefaultNameOutline);
	-- the line is reused from plate to plate, so the font follows its text when that flips.
	local han = Style.AlphabetKey(text)
	if SystemFont_NamePlate and text.han ~= han then
		text.han = han
		Style.ApplyDefaultNameOutline(text, SystemFont_NamePlate, db.guildSize, nil)
		pcall(text.SetTextHeight, text, db.guildSize)
		local c = db.guildColor or { 0.66, 0.6, 1 }
		text:SetTextColor(c[1], c[2], c[3])
	end
	text:Show()
end

--------------------------------------------------------------------------------
-- The NPC's role under its name
--
-- Report 20261017-074940 (the user, Razor Hill and the Valley of Trials): "...".
-- A line under a name-only NPC's name, in the guild line's size: what it is for, from Data/POI.lua (the world map's
-- vendor and trainer layers, by name and side): "Hunter Trainer", "Leatherworking Trainer", "Innkeeper", "Ammo",
-- "Food", ... - at most two, the rarer first. An NPC the data does not know (Forever's own, as the Valley's Zor'la):
-- the service its title in the game's tooltip names, out of combat, in the same words ("Junior Herbalism Trainer" ->
-- "Herbalism Trainer", "Journeyman Blacksmith" -> "Blacksmithing Trainer", "Food & Drink Vendor" -> "Food"); a title
-- that names no service ("Witch Doctor in Training", a companion's "An'drak's Pet") gives none (TITLES, 2026-10-21).
-- Nothing known: no line. It sits where the guild line sits (LineOffset).
--------------------------------------------------------------------------------

local roles = setmetatable({}, { __mode = "k" }) -- unit frame -> our role FontString
local roleStyled = setmetatable({}, { __mode = "k" }) -- our role FontString -> the styleGen its look was set in
local ROLE_COLOR = { 0.85, 0.82, 0.74 } -- a soft parchment white under the green or yellow name
-- Data/POI.lua's layers in the order a line names them (the first two that know the NPC), and what each says.
local ROLE_LAYERS = {
	{ "class", function(note) return note and (note .. " Trainer") end },
	{ "profession", function(note) return note and (note .. " Trainer") end },
	{ "pettrainer", function() return "Pet Trainer" end },
	{ "innkeeper", function() return "Innkeeper" end },
	{ "banker", function() return "Bank" end },
	{ "auction", function() return "Auction House" end },
	{ "stable", function() return "Stable Master" end },
	{ "riding", function() return "Riding" end },
	{ "ammo", function() return "Ammo" end },
	{ "petfood", function() return "Food" end },
	{ "reagents", function() return "Reagents" end },
	{ "general", function(note) return note == "Trade Supplies" and note or "Goods" end },
	{ "repair", function() return "Repair" end },
}
local roleIndex -- name -> { side, line } for this faction, built once
local titleCache = {} -- NPC name -> its tooltip title without the rank, or false

local function RoleIndex()
	if roleIndex then return roleIndex end
	roleIndex = {}
	local poi = ns.Data and ns.Data.POI
	if not poi then return roleIndex end
	local okF, faction = pcall(UnitFactionGroup, "player")
	faction = okF and ns.Plain(faction, "string")
	if faction ~= "Alliance" and faction ~= "Horde" then return {} end -- not known yet: asked again next time
	local mine = faction == "Alliance" and "A" or "H"
	local parts = {}
	for _, layer in ipairs(ROLE_LAYERS) do
		for _, entry in ipairs(poi[layer[1]] or {}) do
			local name, side = entry[1], entry[2]
			if type(name) == "string" and (side == mine or side == "N") then
				local said = layer[2](entry[7])
				local list = parts[name]
				if not list then list = {} parts[name] = list end
				if said and #list < 2 then
					local seen = false
					for _, s in ipairs(list) do if s == said then seen = true end end
					if not seen then list[#list + 1] = said end
				end
			end
		end
	end
	for name, list in pairs(parts) do
		if #list > 0 then roleIndex[name] = table.concat(list, "  \194\183  ") end
	end
	-- A zeppelin master, a shipmaster, Scooty: where they send you (the user 2026-12-08, report 041127: "...", then "the same for boats where it makes sense"), from
	-- Data/Transport.lua's ends and the NPC standing at each.
	for _, t in ipairs(ns.Data.Transport or {}) do
		if (not t.side or t.side == faction) and t.a and t.b then
			for _, pair in ipairs({ { t.a, t.b }, { t.b, t.a } }) do
				local here, there = pair[1], pair[2]
				if here.master and there.place then roleIndex[here.master] = "To " .. (there.place:gsub("^the ", "")) end
			end
		end
	end
	return roleIndex
end

-- A tooltip title becomes a line only when it names a service a player walks up for, said in the POI line's words
-- (2026-10-21, the user: "..." - a companion showed "An'drak's Pet", Bom'bay "Witch Doctor in Training").
-- Everything else - an owner's line, a flavour title - gives no line. One table (the main chunk is near 200 locals).
local TITLES = {
	RANKS = { "Grand Master ", "Apprentice ", "Journeyman ", "Junior ", "Expert ", "Artisan ", "Master " },
	-- a rank and a craftsman's noun is a profession trainer in the old titles ("Journeyman Blacksmith")
	CRAFTS = { Alchemist = "Alchemy", Blacksmith = "Blacksmithing", Enchanter = "Enchanting", Engineer = "Engineering",
		Herbalist = "Herbalism", Leatherworker = "Leatherworking", Miner = "Mining", Skinner = "Skinning", Tailor = "Tailoring",
		Cook = "Cooking", Chef = "Cooking", Fisherman = "Fishing", Angler = "Fishing", Physician = "First Aid", Surgeon = "First Aid" },
	-- { pattern on the lower-cased title, the line } in order, the first match wins; true keeps the title itself (a
	-- trainer: "Hunter Trainer", "Herbalism Trainer"). Short words only as whole words (%f frontiers).
	SERVICES = {
		{ "trainer$", true }, { "^weapon master$", "Weapon Trainer" },
		-- a profession's supplier in its own words ("Cooking Supplier": the user 2026-12-18, "...")
		{ "supplier$", true },
		{ "innkeeper", "Innkeeper" },
		{ "flight master", "Flight Master" }, { "wind rider master", "Flight Master" }, { "gryphon master", "Flight Master" },
		{ "hippogryph master", "Flight Master" }, { "bat handler", "Flight Master" },
		{ "stable ?master", "Stable Master" }, { "banker", "Bank" }, { "auctioneer", "Auction House" },
		{ "guild master", "Guild Master" }, { "tabard", "Tabards" },
		-- the game's own words, which battleground ("Darkspear Islands Battlemaster": the user 2026-12-19, "...")
		{ "battlemaster", true },
		{ "spirit healer", "Spirit Healer" },
		{ "general goods", "Goods" }, { "general supplies", "Goods" },
		{ "trade supplies", "Trade Supplies" }, { "trade goods", "Trade Supplies" }, { "supplies$", "Trade Supplies" },
		{ "%f[%a]reagents?%f[%A]", "Reagents" }, { "%f[%a]poisons?%f[%A]", "Poisons" },
		{ "ammunition", "Ammo" }, { "bowyer", "Ammo" }, { "gunsmith", "Ammo" }, { "%f[%a]arrows?%f[%A]", "Ammo" }, { "%f[%a]bullets?%f[%A]", "Ammo" },
		{ "%f[%a]food%f[%A]", "Food" }, { "%f[%a]drinks?%f[%A]", "Food" }, { "%f[%a]baker%f[%A]", "Food" }, { "%f[%a]butcher%f[%A]", "Food" },
		{ "bartender", "Food" }, { "fruit vendor", "Food" }, { "cheese", "Food" }, { "meat vendor", "Food" }, { "fish vendor", "Food" },
		{ "%f[%a]wine%f[%A]", "Food" },
		{ "armorer", "Repair" }, { "armorsmith", "Repair" }, { "weaponsmith", "Repair" }, { "blacksmith", "Repair" },
		{ "%f[%a]repairs?%f[%A]", "Repair" }, { "armor merchant", "Repair" }, { "weapon merchant", "Repair" },
		{ "armor vendor", "Repair" }, { "weapon vendor", "Repair" }, { "shield merchant", "Repair" },
		{ "%f[%a]breeder%f[%A]", "Mounts" }, { "raptor handler", "Mounts" }, { "mount vendor", "Mounts" }, { "%f[%a]riding%f[%A]", "Riding" },
	},
}

-- The line a tooltip title gives (TITLES), or nil.
function TITLES.Service(title)
	if type(title) ~= "string" or title == "" then return nil end
	local original = title
	local ranked = false
	for _, rank in ipairs(TITLES.RANKS) do
		if title:sub(1, #rank) == rank then title, ranked = title:sub(#rank + 1), true break end
	end
	-- (the game's own words, rank and all: "Expert Leatherworker" - the user 2026-12-18, "..."; it read "Leatherworking Trainer" before)
	if ranked and TITLES.CRAFTS[title] then return original end
	local lower = title:lower()
	for _, rule in ipairs(TITLES.SERVICES) do
		if lower:find(rule[1]) then return rule[2] == true and title or rule[2] end
	end
	return nil
end
F.ServiceOf = TITLES.Service -- docs/harness/plateauras.lua

-- The service the NPC's title in the game's tooltip names (its second line unless that is the level line), or nil.
-- Blizzard's plate draws nothing under a name: this line is ours alone.
local function TooltipTitle(unit, name)
	local cached = titleCache[name]
	if cached ~= nil then return cached or nil end
	if InCombatLockdown() or not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return nil end
	-- a pet's second line is its owner's ("Spookie's Pet"): not even read (review 0.92.5). A companion or guardian the
	-- game does not count as player-controlled gets past this; the service list (TITLES) turns its owner line away.
	local okP, controlled = pcall(UnitPlayerControlled, unit)
	if not okP or ns.Plain(controlled, "boolean") ~= false then return nil end
	local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
	local line = ok and type(data) == "table" and type(data.lines) == "table" and data.lines[2]
	if not line then return nil end -- not known yet (or refused): asked again next time, nothing cached
	local text = ns.Plain(line.leftText, "string")
	local service = text and not text:find("Level", 1, true) and TITLES.Service(text) or nil
	titleCache[name] = service or false
	return service
end

-- The line for a unit: Data/POI.lua's roles, else the tooltip title; nil when nothing is known.
local function RoleOf(unit)
	local okN, name = pcall(UnitName, unit)
	name = okN and ns.Plain(name, "string")
	if not name then return nil end
	local known = RoleIndex()[name]
	-- a trainer the place list names: the game's title when it says the rank ("Expert Leatherworker" over "Leatherworking
	-- Trainer", the user 2026-12-18)
	if known and (known:find("Trainer$") or known == "Battlemaster") then return TooltipTitle(unit, name) or known end
	return known or TooltipTitle(unit, name)
end
F.RoleOf = RoleOf -- docs/harness

local function ShowRole(frame, unit, wanted, sample)
	local text = roles[frame]
	local role = wanted and Active() and db.npcRole and (sample or (unit and RoleOf(unit))) or nil
	if not role then
		if text then text:Hide() end
		return
	end
	if not text then
		text = frame:CreateFontString(nil, "OVERLAY")
		roles[frame] = text
	end
	if roleStyled[text] ~= styleGen then
		roleStyled[text] = styleGen
		if SystemFont_NamePlate then Style.ApplyDefaultNameOutline(text, SystemFont_NamePlate, db.guildSize, nil)
		else Style.SetFont(text, Style.GAME_FONT, db.guildSize, "OUTLINE") end
		local name = frame.name
		local okS, smooth = false, nil
		if name then okS, smooth = pcall(name.GetSmoothScaling, name) end
		if okS and type(smooth) == "boolean" then pcall(text.SetSmoothScaling, text, smooth) end
		pcall(text.SetWordWrap, text, false)
		text:SetTextColor(ROLE_COLOR[1], ROLE_COLOR[2], ROLE_COLOR[3])
		text:ClearAllPoints()
		if name then text:SetPoint("TOP", name, "BOTTOM", LineOffset()) end
		pcall(text.SetJustifyH, text, "CENTER")
	end
	pcall(text.SetTextHeight, text, db.guildSize)
	pcall(text.SetWidth, text, centred[frame] and F.NameCap() or 0)
	text:SetText(role)
	text:Show()
end

--------------------------------------------------------------------------------
-- Health in the name
--------------------------------------------------------------------------------

-- The section is a block (0.99.87): its own locals stop counting against Lua's 200 per file when it ends. These are
-- the names the rest of the file uses, set inside - but GuardedDecorate, which is set further down, after Decorate.
local healthNames, healthByUnit, previewHealth, previewClass, Shown, GuardedDecorate, HealthName
do
	-- A name-only friendly plate's name (and with Guild too its guild line) coloured from the left by the unit's health: at
	-- 50 % half the name in the Filled colour, the rest in the Missing colour. Other units' health is secret on Forever
	-- (rulebook, live dump 2026-09-22: UnitHealth always, UnitHealthMax of other units), so no Lua here reads, compares or
	-- divides it - the engine draws the split:
	--   * two FontStrings of ours with the source's text, font, size, outline and shadow: "missing" below, "filled" above
	--     inside a clip frame (SetClipsChildren). The filled copy takes the missing copy's rectangle (SetAllPoints), so the
	--     two lie on each other exactly; the missing copy has one anchor and no width, so it is as wide as its text (cut
	--     at the name's cap like Blizzard's when its plain width says so).
	--   * a StatusBar of ours over exactly that rectangle, its fill invisible, fed UnitHealthMax / UnitHealth as they come
	--     (SimpleStatusBarAPIDocumentation.lua: SetMinMaxValues and SetValue are SecretArguments = "AllowedWhenTainted",
	--     SecretArgumentsAddAspect BarValue - the way Blizzard's own health bars take them).
	--   * the clip frame from the text's left edge to the RIGHT of that fill texture: anchors only, so the engine moves the
	--     edge with the health. Its size may turn secret with the bar's value; nothing of ours reads it.
	-- Blizzard's name and our guild line go to alpha 0 while the copies show (alpha only, put back to 1). Each plate
	-- listens for UNIT_HEALTH / UNIT_MAXHEALTH of its own unit only (RegisterUnitEvent on a frame of ours outside the
	-- plate's tree), re-armed when the plate goes to another unit, dropped on NAME_PLATE_UNIT_REMOVED. After each of
	-- Blizzard's name passes (the global CompactUnitFrame_UpdateName: a hook on a global function is allowed, rulebook
	-- "hooksecurefunc on a Blizzard manager") the copies take the new text (only when it changed), fill colour and shown
	-- state - no font work, since that pass runs on every plate at each mouseover and target change; the look (font, size,
	-- shadow, cap, Missing colour) is copied only from a plate pass or a settings change. A plate that stopped being
	-- friendly there (a faction change without a new hand-out, also UNIT_FACTION) gets the whole pass and Blizzard's name
	-- back. A dead unit (UnitIsDeadOrGhost, plain) or a plain maximum of 0 shows all grey: the filled copy hides.
	local WHITE_TEXTURE = "Interface\\Buttons\\WHITE8x8"
	local CLIP_PAD = 4 -- whole units of room above and below the text inside the clip (outline and shadow)
	local HEALTH_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH" }
	healthNames = setmetatable({}, { __mode = "k" }) -- unit frame -> { frame, holder, events, unit, name, guild }
	healthByUnit = {} -- unit token -> the unit frame listening for it
	previewHealth = setmetatable({}, { __mode = "k" }) -- preview unit frame -> its sample health, 0..1
	previewClass = setmetatable({}, { __mode = "k" }) -- preview unit frame -> its sample class token

	-- Harness: a plate's health-in-the-name pieces, if made.
	function F.HealthNameOf(frame) return healthNames[frame] end
	-- Harness: a preview plate's sample health (0..1) until the scene's next Update.
	function F.SetSampleHealth(frame, value) previewHealth[frame] = value end

	local Plain = ns.Plain -- value when not secret and of that Lua type, else nil

	-- One copy pair over one source text: missing, the bar over it, the clip to the bar's fill, filled inside the clip.
	local function NewPair(holder)
		local pair = { missingRGB = {}, filledRGB = {} } -- the colours last set (no table per pass)
		pair.missing = holder:CreateFontString(nil, "OVERLAY")
		local bar = CreateFrame("StatusBar", nil, holder)
		pair.bar = bar
		bar:SetStatusBarTexture(WHITE_TEXTURE)
		bar:SetStatusBarColor(0, 0, 0, 0) -- draws nothing: the bar only measures
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(1)
		bar:SetAllPoints(pair.missing)
		pair.fill = bar:GetStatusBarTexture()
		local clip = CreateFrame("Frame", nil, holder)
		pair.clip = clip
		clip:SetClipsChildren(true)
		clip:SetPoint("TOPLEFT", pair.missing, "TOPLEFT", 0, CLIP_PAD)
		clip:SetPoint("BOTTOMRIGHT", pair.fill, "BOTTOMRIGHT", 0, -CLIP_PAD)
		pair.filled = clip:CreateFontString(nil, "OVERLAY")
		pair.filled:SetAllPoints(pair.missing)
		return pair
	end

	-- The source's font, size, outline, shadow and scaling on a copy.
	local function CopyLook(source, copy, height)
		-- The source's object as it is: a family keeps every alphabet (Style.CopyFont; report 2026-10-21, a Cyrillic name in
		-- boxes on the copies only). The size is the text height, as the source has it.
		local _, _, onObject = Style.CopyFont(source, copy)
		if height then pcall(copy.SetTextHeight, copy, height) end
		local okS, x, y = pcall(source.GetShadowOffset, source)
		if okS and Plain(x, "number") and Plain(y, "number") then pcall(copy.SetShadowOffset, copy, x, y) end
		local okC, r, g, b, a = pcall(source.GetShadowColor, source)
		if okC and Plain(r, "number") and Plain(g, "number") and Plain(b, "number") then pcall(copy.SetShadowColor, copy, r, g, b, Plain(a, "number") or 1) end
		local okM, smooth = pcall(source.GetSmoothScaling, source)
		if okM and not issecret(smooth) and type(smooth) == "boolean" then pcall(copy.SetSmoothScaling, copy, smooth) end
		pcall(copy.SetWordWrap, copy, false)
		pcall(copy.SetJustifyH, copy, "CENTER")
		return onObject
	end

	-- Shown when its source is; the filled copy also not on a dead unit (all grey: at 0 health the fill texture may be
	-- hidden, and a clip anchored to a hidden region is not something to trust).
	local function ShowPair(pair, shown, dead)
		pair.shown = shown and true or false
		pair.missing:SetShown(pair.shown)
		pair.clip:SetShown(pair.shown and not dead)
	end

	-- The text as it is: a secret one goes in untouched and is never looked at (rulebook 6.2); a plain one only when it
	-- changed. A new text is measured again: as wide as itself, cut at the cap as the source is (a secret width is never
	-- compared).
	local function PairText(pair, source, cap, force)
		local text = source:GetText()
		local plain = not issecret(text) and type(text) == "string"
		if plain and not force and pair.text == text then return end
		pair.text = plain and text or nil
		pcall(pair.missing.SetText, pair.missing, text)
		pcall(pair.filled.SetText, pair.filled, text)
		local width = 0
		local full = pair.missing:GetUnboundedStringWidth()
		if not issecret(full) and type(full) == "number" and full > cap then width = cap end
		pcall(pair.missing.SetWidth, pair.missing, width)
	end

	local function PairColor(region, slot, r, g, b)
		if slot[1] == r and slot[2] == g and slot[3] == b then return end
		slot[1], slot[2], slot[3] = r, g, b
		region:SetTextColor(r, g, b)
	end

	-- The source's font as the copies last took it: its object and file. The pair is reused from unit to unit on a plate,
	-- and a name's font follows its letters (Style.ApplyNameFont: a family of ours for Han, and for Cyrillic, Korean and
	-- Chinese under a custom file), so a plate pass re-copies the font when the source's changed - two getters, no relayout.
	local function SourceFont(source)
		local okO, object = pcall(source.GetFontObject, source)
		local okF, file = pcall(source.GetFont, source)
		return okO and not issecret(object) and type(object) == "table" and object or false,
			okF and not issecret(file) and type(file) == "string" and file or false
	end

	-- The look of a pair over `source`: placed on its centre, the source's font, size, outline and shadow, its text, the
	-- Missing colour. Only from a plate pass or a settings change (Decorate), never per name pass; the place and the copied
	-- font once per look generation, and the font again when the source's changed (SourceFont).
	local function PairLook(pair, source, height, cap, missing)
		local object, file = SourceFont(source)
		if pair.lookGen ~= styleGen or pair.fontObject ~= object or pair.fontFile ~= file then
			pair.lookGen, pair.fontObject, pair.fontFile = styleGen, object, file
			pair.missing:ClearAllPoints()
			pair.missing:SetPoint("CENTER", source, "CENTER", 0, 0)
			pair.onObject = CopyLook(source, pair.missing, height) -- /spookie probe friendly: "copy font"
			CopyLook(source, pair.filled, height)
			-- a font object may reset the text colour: the colours go on again (PairColor skips one it already set)
			pair.missingRGB[1], pair.filledRGB[1] = nil, nil
		end
		PairText(pair, source, cap, true)
		PairColor(pair.missing, pair.missingRGB, missing[1], missing[2], missing[3])
	end

	-- Filled: the class colour (players), the name's own colour (NPCs), or the chosen one. Three numbers, no table.
	local function FillColor(frame, unit)
		if db.healthNameFill == "custom" then
			local c = db.healthNameFillColor or { 1, 1, 1 }
			return c[1], c[2], c[3]
		end
		local token = previewClass[frame]
		if not token and not previewKind[frame] and type(unit) == "string" then
			local okP, isPlayer = pcall(UnitIsPlayer, unit)
			if okP and Plain(isPlayer, "boolean") then
				local okC, class = pcall(UnitClassBase, unit)
				if okC then token = Plain(class, "string") end
			end
		end
		if token then
			local r, g, b = ns.ClassColor(token)
			if r then return r, g, b end
		end
		local name = frame.name
		local ok, r, g, b = pcall(name.GetVertexColor, name)
		if ok and Plain(r, "number") and Plain(g, "number") and Plain(b, "number") then return r, g, b end
		return 1, 1, 1
	end

	function Shown(region)
		local ok, shown = pcall(region.IsShown, region)
		if ok and not issecret(shown) and type(shown) == "boolean" then return shown end
		return true
	end

	local DEFAULT_MISSING, DEFAULT_GUILD = { 0.5, 0.5, 0.5 }, { 0.66, 0.6, 1 }

	-- After each of Blizzard's name passes (mouseover, target, faction...): the text when it changed, the fill colour,
	-- shown or not. No font work here.
	local function HealthText(entry)
		local frame = entry.frame
		local name = frame.name
		local cap = F.NameCap()
		PairText(entry.name, name, cap)
		PairColor(entry.name.filled, entry.name.filledRGB, FillColor(frame, entry.unit))
		ShowPair(entry.name, Shown(name), entry.dead)
		local guild = guilds[frame]
		if entry.guildDimmed and guild then
			PairText(entry.guild, guild, cap)
			ShowPair(entry.guild, guild:IsShown(), entry.dead)
		end
	end
	local GuardedText = Guard(HealthText)

	-- The whole look (a plate pass or a settings change); the sources go to alpha 0.
	local function HealthLook(entry)
		local frame = entry.frame
		local name = frame.name
		local cap = F.NameCap()
		local missing = db.healthNameMissing or DEFAULT_MISSING
		PairLook(entry.name, name, db.nameSize, cap, missing)
		pcall(name.SetAlpha, name, 0)
		entry.dimmed = true
		local guild = guilds[frame]
		if db.healthNameGuild and db.guild and guild then
			if not entry.guild then
				entry.guild = NewPair(entry.holder)
				entry.pairs[#entry.pairs + 1] = entry.guild
			end
			PairLook(entry.guild, guild, db.guildSize, cap, missing)
			local c = db.guildColor or DEFAULT_GUILD
			PairColor(entry.guild.filled, entry.guild.filledRGB, c[1], c[2], c[3])
			guild:SetAlpha(0)
			entry.guildDimmed = true
		else
			if entry.guild then ShowPair(entry.guild, false) end
			if entry.guildDimmed and guild then guild:SetAlpha(1) end
			entry.guildDimmed = nil
		end
		HealthText(entry)
	end

	-- The engine's numbers into the bars, never looked at: a preview's sample, else the unit's health as the API gives it.
	-- Dead (UnitIsDeadOrGhost is plain on Forever, like UnitIsDead in the live dump) or a plain zero maximum: all grey.
	local function FeedHealth(entry)
		local top, value, dead
		local sample = previewHealth[entry.frame]
		if sample then
			top, value, dead = 1, sample, sample <= 0
		elseif type(entry.unit) == "string" then
			local okM, m = pcall(UnitHealthMax, entry.unit)
			local okH, h = pcall(UnitHealth, entry.unit)
			local okD, gone = pcall(UnitIsDeadOrGhost, entry.unit)
			if okM then top = m end
			if okH then value = h end
			dead = (okD and not issecret(gone) and gone == true) or (okM and not issecret(m) and m == 0)
		end
		dead = dead and true or false
		for _, pair in ipairs(entry.pairs) do
			local bar = pair.bar
			if type(top) ~= "nil" then pcall(bar.SetMinMaxValues, bar, 0, top) end
			if type(value) ~= "nil" then pcall(bar.SetValue, bar, value) end
		end
		if entry.dead ~= dead then
			entry.dead = dead
			for _, pair in ipairs(entry.pairs) do
				if pair.shown ~= nil then ShowPair(pair, pair.shown, dead) end
			end
		end
	end
	local GuardedFeed = Guard(FeedHealth)

	local function StopListening(entry)
		entry.events:UnregisterAllEvents()
		if entry.unit and healthByUnit[entry.unit] == entry.frame then healthByUnit[entry.unit] = nil end
		entry.unit = nil
	end

	-- This plate's unit only; a token another plate listened for is taken from it.
	local function Listen(entry, unit)
		if entry.unit == unit then return end
		StopListening(entry)
		if type(unit) ~= "string" then return end
		local other = healthByUnit[unit]
		if other and other ~= entry.frame and healthNames[other] then StopListening(healthNames[other]) end
		for _, event in ipairs(HEALTH_EVENTS) do pcall(entry.events.RegisterUnitEvent, entry.events, event, unit) end
		entry.unit = unit
		healthByUnit[unit] = entry.frame
	end

	local nameHooked = false
	-- Installed the first time a plate gets a health name or a name-only NPC's colour (a global function: the rulebook
	-- allows it; no Blizzard mixin method is hooked).
	function HookNameUpdates() -- declared above (TintName)
		if nameHooked or type(CompactUnitFrame_UpdateName) ~= "function" then return end
		nameHooked = true
		ns.Features.Hooked({ "friendlyNameOnly", "friendlyNameLook" }, Active)
		hooksecurefunc("CompactUnitFrame_UpdateName", function(frame)
			-- every compact unit frame passes here: only plates whose name we colour or draw a health name on
			if type(frame) ~= "table" then return end
			-- a first name first (Interface > Names), so the copies below read it whatever order the hooks run in
			if ns.PlayerNames then pcall(ns.PlayerNames.Apply, frame) end
			if tinted[frame] then GuardedPaint(frame) end
			local entry = healthNames[frame]
			if not (entry and entry.unit and Active() and db.healthName) then return end
			-- a faction change (a duel, a PvP flag, an NPC turning on you) reaches UpdateName without a new hand-out: a
			-- plate no longer friendly gets the whole pass (Blizzard's name back), the rest only text and colour
			local kind = KindOf(frame)
			if IsFriendlyLook(kind) or kind == "neutralNpc" then GuardedText(entry) else GuardedDecorate(frame) end
		end)
	end

	local function HealthEntry(frame)
		local entry = healthNames[frame]
		if entry then return entry end
		local ok, holder = pcall(CreateFrame, "Frame", nil, frame)
		if not ok or not holder then return nil end
		pcall(holder.SetAllPoints, holder, frame)
		pcall(holder.SetFrameLevel, holder, P.LevelAbove(frame, 2))
		entry = { frame = frame, holder = holder, events = CreateFrame("Frame"), dead = false }
		entry.name = NewPair(holder)
		entry.pairs = { entry.name } -- the guild's joins when made: fed on every health event without a new table
		entry.events:SetScript("OnEvent", function() GuardedFeed(entry) end)
		healthNames[frame] = entry
		HookNameUpdates()
		return entry
	end

	function HealthName(frame, unit, on)
		local entry = healthNames[frame]
		if not on then
			if not entry then return end
			StopListening(entry)
			entry.holder:Hide()
			if entry.dimmed and frame.name then pcall(frame.name.SetAlpha, frame.name, 1) end
			local guild = guilds[frame]
			if entry.guildDimmed and guild then guild:SetAlpha(1) end
			entry.dimmed, entry.guildDimmed = nil, nil
			return
		end
		if not frame.name then return end
		entry = HealthEntry(frame)
		if not entry then return end
		entry.holder:Show()
		Listen(entry, not previewKind[frame] and unit or nil)
		HealthLook(entry)
		FeedHealth(entry)
	end
end

--------------------------------------------------------------------------------
-- Your friendly plates key
--------------------------------------------------------------------------------

-- The user, 2026-10-12: "..." (yellow names), then the green ones with Ctrl+V.
-- A neutral NPC's plate is an enemy plate to the engine and a friendly NPC's follows nameplateShowFriendlyNpcs alone,
-- while Camelot's keys switch nameplateShowFriendlyPlayers (Shift-V, FRIENDNAMEPLATES) and that plus
-- nameplateShowEnemies (Ctrl+V, ALLNAMEPLATES; Blizzard_FrameXML/Bindings_Camelot.xml:1107-1137) - never the NPC one.
-- So a name-only NPC (friendly or neutral) shows only while both friendly cvars are on: else its name goes to alpha 0
-- and its bar stays hidden (alpha only, never Hide() on a Blizzard plate; put back to 1 when the key comes on again,
-- the plate goes to another unit or name only goes off). Read at every settings change and on CVAR_UPDATE, which is
-- registered only while name only for NPCs is on. Previews always show.
local FRIENDLY_KEYS = { nameplateshowfriendlynpcs = "nameplateShowFriendlyNpcs", nameplateshowfriendlyplayers = "nameplateShowFriendlyPlayers" }
-- 0.91.6: with the key off, an NPC's name follows Blizzard's own "NPC Names" (Options > Nameplates > Names), as the
-- floating names of the players do. The report 20261014-051528 ("..."; NPC Names: All NPCs): Shift-V switches the players' plates off, so they get Blizzard's floating
-- names, while a friendly NPC keeps its plate (nameplateShowFriendlyNpcs stays on) - and a unit with a plate gets no
-- floating name. Our alpha 0 on that plate's name left it with none. So it stays as Blizzard would show its name:
-- UnitNameNPC (All NPCs) every NPC; UnitNameInteractiveNPC (Interactive) one you can deal with; else hidden as before.
local NAME_CVARS = { unitnamenpc = true, unitnameinteractivenpc = true }
local npcNames = { all = false, interactive = false }
local function On(cvar)
	local ok, value = pcall(GetCVar, cvar)
	return ok and (value == "1" or value == 1 or value == true)
end
local function ReadNameCVars()
	local all, interactive = On("UnitNameNPC"), On("UnitNameInteractiveNPC")
	local changed = all ~= npcNames.all or interactive ~= npcNames.interactive
	npcNames.all, npcNames.interactive = all, interactive
	return changed
end
-- Whether Blizzard would name this NPC with no plate: its "NPC Names" choice.
local function BlizzardNames(unit)
	if npcNames.all then return true end
	return npcNames.interactive and type(unit) == "string" and Interactable(unit) or false
end
local keysOn = true
local vanished = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its name carries our alpha 0

-- 0.91.12, the user 2026-10-14: "...". A unit with a
-- plate gets no floating name, and Shift-V / Ctrl+V switch nameplateShowFriendlyPlayers only (Bindings_Camelot.xml
-- 1107-1137). So the NPC plates follow that key: off, nameplateShowFriendlyNpcs goes off too (remembered in
-- npcPlatesHeld) and the NPC shows Blizzard's own green name under its NPC Names choice; on, it comes back. Only the
-- players' key is followed - a change to the NPC switch itself (the Filters page) is yours and stays. Never in combat
-- (the Filters page's rule): it waits for PLAYER_REGEN_ENABLED. Only while name only for NPCs is on; off, a held
-- switch is put back.
local PLAYERS_KEY, NPC_PLATES = "nameplateShowFriendlyPlayers", "nameplateShowFriendlyNpcs"
local function FollowKey()
	if not db then return end
	if InCombatLockdown() then
		cvarPending = true
		return
	end
	if Active() and db.nameOnlyNpcs and not On(PLAYERS_KEY) then
		if On(NPC_PLATES) then
			db.npcPlatesHeld = true
			pcall(SetCVar, NPC_PLATES, "0")
		end
	elseif db.npcPlatesHeld then
		db.npcPlatesHeld = nil
		if not On(NPC_PLATES) then pcall(SetCVar, NPC_PLATES, "1") end
	end
end

-- Whether both cvars are on now; a cvar the client lacks counts as on. Returns true when the answer changed.
local function ReadKeys()
	local on = true
	for _, cvar in pairs(FRIENDLY_KEYS) do
		local ok, value = pcall(GetCVar, cvar)
		if ok and (value == "0" or value == false or value == 0) then on = false end
	end
	local changed = on ~= keysOn
	keysOn = on
	return changed
end
function F.KeysOn() return keysOn end -- docs/harness/plateauras.lua

local function Vanish(frame, on)
	local name = frame.name
	if on then
		vanished[frame] = true
		if name then pcall(name.SetAlpha, name, 0) end
	elseif vanished[frame] then
		vanished[frame] = nil
		-- the health name keeps Blizzard's name at 0 while its copies show
		local entry = healthNames[frame]
		if name and not (entry and entry.dimmed) then pcall(name.SetAlpha, name, 1) end
	end
end

-- A friendly player's name to click (0.91.13; the user 2026-10-14: "..."). Blizzard clears a name-only plate's hit area (Blizzard_NamePlateUnitFrame.lua:588 UpdateHitTestArea ->
-- ClearAllHitTestPoints); /spookie probe friendly in game: CanChangeHitTestPoints true, SetHitTestPoints taken, the name
-- targets on a click. The area covers the name's text only, not its box: our centring makes the box as wide as the
-- name width cap (CentreAnchor), and a wide area in front would take the clicks meant for the players behind ("players
-- standing together, one behind a plate"). The text is measured on a FontString of ours in the name's font (a plate's
-- own regions refuse to be measured). Never in combat: a plate that needs it then gets it when combat ends. Off, or the
-- plate gone to another kind, a name-only plate is left as Blizzard has it (no area).
local hitSet = setmetatable({}, { __mode = "k" }) -- unit frame -> true while it carries our hit area
local hitPending = false
local HitWait -- below (the plate events): PLAYER_REGEN_ENABLED registered for it
local measure
local HIT_PAD_X, HIT_PAD_Y = 4, 2
local function NameTextSize(name)
	local okT, text = pcall(name.GetText, name)
	if not okT or issecret(text) or type(text) ~= "string" or text == "" then return nil end
	if not measure then
		measure = UIParent:CreateFontString(nil, "BACKGROUND")
		measure:Hide()
	end
	local okF, file, size = pcall(name.GetFont, name)
	if okF and not issecret(file) and type(file) == "string" and type(size) == "number" and not issecret(size) then
		-- the name's own family when it draws with one: a Cyrillic or Chinese name is measured in its glyphs, not boxes
		Style.CopyFont(name, measure)
		pcall(measure.SetTextHeight, measure, size)
	else
		local okO, object = pcall(name.GetFontObject, name)
		if not (okO and type(object) == "table" and not issecret(object)) then return nil end
		measure:SetFontObject(object)
		local _, objectSize = measure:GetFont()
		size = objectSize
	end
	measure:SetText(text)
	local width = measure:GetStringWidth()
	if type(width) ~= "number" or width <= 0 then return nil end
	return math.min(width, F.NameCap()), type(size) == "number" and size or 12
end
function F.NameTextSize(frame) return frame and frame.name and NameTextSize(frame.name) end -- docs/harness/plateauras.lua
local function PlateOf(frame)
	local ok, plate = pcall(function() return frame.GetNamePlateFrame and frame:GetNamePlateFrame() or frame:GetParent() end)
	return ok and type(plate) == "table" and plate or nil
end
local function HitArea(frame, want)
	if not (want or hitSet[frame]) then return end
	if InCombatLockdown() then
		hitPending = true
		if HitWait then HitWait() end
		return
	end
	local plate = PlateOf(frame)
	if not (plate and plate.SetHitTestPoints and plate.CanChangeHitTestPoints) then return end
	local okC, can = pcall(plate.CanChangeHitTestPoints, plate)
	if not (okC and can == true) then return end
	if want and not frame.widgetsOnlyMode then
		local width, height = NameTextSize(frame.name)
		if width then
			local halfW, halfH = width / 2 + HIT_PAD_X, height / 2 + HIT_PAD_Y
			local ok = pcall(plate.SetHitTestPoints, plate, {
				{ point = "TOPLEFT", relativeTo = frame.name, relativePoint = "CENTER", offsetX = -halfW, offsetY = halfH },
				{ point = "BOTTOMRIGHT", relativeTo = frame.name, relativePoint = "CENTER", offsetX = halfW, offsetY = -halfH },
			})
			hitSet[frame] = ok or nil
			return
		end
	end
	if hitSet[frame] then
		hitSet[frame] = nil
		-- Blizzard's own for a name-only plate: none (a full plate got its own area back from Blizzard's layout)
		if ShowsOnlyName(frame) and plate.ClearAllHitTestPoints then pcall(plate.ClearAllHitTestPoints, plate) end
	end
end
function F.HitAreaOf(frame) return hitSet[frame] end -- docs/harness/plateauras.lua

-- The NPCs whose bar is back because they fight. UNIT_FLAGS brings the bar back and fades it again; once a second only
-- these plates are looked at again, so one whose fight ended without that event reaching us is a name again (the user,
-- 2026-10-23: the guards kept their bars after the fight). The ticker runs only while such a plate is up.
local fights = { plates = setmetatable({}, { __mode = "k" }) }
function fights.Tick()
	for frame in pairs(fights.plates) do
		if frame:IsForbidden() or not Fighting(frame.unit) then
			fights.plates[frame] = nil
			if not frame:IsForbidden() then GuardedDecorate(frame) end -- still fighting: Decorate keeps it here
		end
	end
	fights.Stop()
end
function fights.Stop()
	if next(fights.plates) or not fights.ticker then return end
	fights.ticker:Cancel()
	fights.ticker = nil
end
function fights.Mark(frame, on)
	fights.plates[frame] = on or nil
	if on and not fights.ticker then fights.ticker = C_Timer.NewTicker(1, Guard(fights.Tick)) end
	if not on then fights.Stop() end
end
F.FightTick = fights.Tick -- docs/harness/plateauras.lua (its tickers run once)

-- The friendly look on one plate (or its removal on a plate that went to an enemy). how: CentreName's.
local function Decorate(frame, how)
	if not frame or frame:IsForbidden() then return end
	local kind = KindOf(frame)
	local on = Active()
	local unit = frame.unit
	-- NPCs as a name only: friendly and neutral (yellow) ones; the bar comes back while it fights (and on your target,
	-- SetBars). Hostile (red) NPCs are never touched.
	local npcNameOnly = on and db.nameOnlyNpcs and IsNpc(kind) and true or false
	-- your friendly plates key off: no bar of the NPC shows (not even in combat), and its name only where Blizzard's
	-- NPC Names would name it (a floating name has no bar either)
	local keyOff = npcNameOnly and not keysOn and not previewKind[frame] and true or false
	local gone = keyOff and not BlizzardNames(unit) and true or false
	local barsHidden = npcNameOnly and (keyOff or previewKind[frame] or not Fighting(unit)) and true or false
	SetBars(frame, unit, barsHidden, keyOff)
	fights.Mark(frame, npcNameOnly and not barsHidden)
	TintName(frame, npcNameOnly)
	-- In a preview the player's name-only look is drawn by hand (no cvar reaches a plate without a unit).
	if previewKind[frame] == "friendlyPlayer" then
		local health, level = frame.HealthBarsContainer, frame.PlayerLevelDiffFrame
		local nameOnly = on and db.nameOnlyPlayers
		if health then health:SetAlpha(nameOnly and 0 or 1) end
		if level then level:SetAlpha(nameOnly and 0 or LevelAlpha()) end
	end
	local nameOnly = (on and kind == "friendlyPlayer" and db.nameOnlyPlayers or npcNameOnly) and true or false
	-- an NPC's bar kept on your target (a plain answer; a secret one counts as no, the bar's own alpha takes it as it is)
	local onTargetBar = false
	if barsHidden and db.npcBarOnTarget and unit then
		local okT, isTarget = pcall(UnitIsUnit, unit, "target")
		onTargetBar = okT and ns.Plain(isTarget, "boolean") == true
	end
	-- the name stands alone - no bar under it - on a player's name-only plate and on an NPC with its bar faded: only
	-- then does it take its own height (NameLift)
	local alone = nameOnly and (kind == "friendlyPlayer" and (previewKind[frame] or ShowsOnlyName(frame))
		or (kind ~= "friendlyPlayer" and barsHidden and not onTargetBar)) and true or false
	-- the name is ours (centred, health in it) on a player's name-only plate and on an NPC's lone name; an NPC with its
	-- bar back (fighting, your target with its bar kept) is laid out like any plate, the name beside the numbers
	local ownName = nameOnly and (kind == "friendlyPlayer" or alone) and true or false
	CentreName(frame, ownName, how, NameLift(alone, kind == "friendlyPlayer", unit))
	-- after the name's place: giving it back runs the Health bar page's text pass, whose font this one goes over
	StyleName(frame, on and db.nameLook and (IsFriendlyLook(kind) or (kind == "neutralNpc" and npcNameOnly)) and true or false)
	if on and kind == "friendlyPlayer" then
		ShowGuild(frame, unit, previewKind[frame] and "Forever Open III" or nil)
	elseif guilds[frame] then
		guilds[frame]:Hide()
	end
	-- the role line only under a name with no bar: not while it fights, not on your target with its bar kept there, not
	-- while your key hides the name (review 0.92.5)
	ShowRole(frame, unit, barsHidden and not gone and not onTargetBar, previewKind[frame] == "neutralNpc" and "Goods" or nil)
	-- last: the copies take the name's and guild line's final text and look; then the key's alpha on the name
	HealthName(frame, unit, ownName and db.healthName and not gone and true or false)
	Vanish(frame, gone)
	HitArea(frame, on and kind == "friendlyPlayer" and db.nameOnlyPlayers and db.clickNames and not previewKind[frame] and true or false)
	-- last of all: the row of your buffs and the raid target marker follow the name's place and look (BuffRow.lua)
	if ns.PlateBuffRow then ns.PlateBuffRow.AfterLayout(frame) end
end
GuardedDecorate = Guard(Decorate)

-- Called by the Health bar page at the end of its re-layout after Blizzard's option pass, its settings pass and its
-- preview plates (Appearance.lua), so ours goes on last there. A plate handed out gets ours from this file's own plate
-- bus consumer (below), after the Health bar page's.
-- how: "layout" (the default) after Blizzard's pass; true from the Health bar page's settings pass, where none ran.
function F.AfterLayout(frame, how)
	GuardedDecorate(frame, how or "layout")
end

local function EachPlate(fn)
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		if frame and not frame:IsForbidden() then fn(frame) end
	end
end

-- A plate handed out gets the friendly look, one taken back stops its health name: the plate bus (PlateBus.lua, Task
-- 10), order 60 - the last plate pass, after the Health bar page's (20) and the icons' (PlateAuras.lua, 40).
ns.PlateBus.Add(MODULE_ID, {
	order = 60,
	Active = Active,
	Added = function(frame) Decorate(frame, "layout") end, -- Blizzard has just laid it out (SetUnit)
	Removed = function(seen, unit)
		-- the health name stops listening for that unit (Blizzard drops plate.UnitFrame first: our own map)
		local frame = healthByUnit[unit]
		if frame then HealthName(frame, nil, false) end
		if F.StrangerGone then F.StrangerGone(unit) end -- a stranger's aura watch (Strangers, below)
		-- the reaction tint is forgotten, not repainted: Blizzard paints the next unit's name on this frame itself
		if seen then tinted[seen] = nil fights.plates[seen] = nil end
		-- a name the friendly plates key hid goes back to Blizzard's pool visible
		if seen and not seen:IsForbidden() then Vanish(seen, false) end
	end,
})

-- The other events, each registered only while it has something to do (UpdateEvents, from Refresh):
--   UNIT_FACTION: a plate turning friendly or hostile without a new hand-out (a duel, a PvP flag, an NPC turning on
--     you) gets the friendly look on or off; the player's own change (flagging) can flip every plate. While on.
--   UNIT_NAME_UPDATE: a name (and guild) that came late is centred and its guild line shown. While a name only or the
--     guild line is on.
--   PLAYER_TARGET_CHANGED: the NPC's bar on your target. While name only for NPCs and "keep the bar" are on.
--   CVAR_UPDATE: your friendly plates key (Shift-V, Ctrl+V, the Filters page) hides or brings back the name-only NPCs.
--     While name only for NPCs is on.
--   UNIT_FLAGS: an NPC entering or leaving combat (its combat flag; Blizzard's own frames listen to it too,
--     CompactUnitFrame.lua:360) gets its bar back or faded again. While name only for NPCs is on.
--   GROUP_ROSTER_UPDATE: a player joining or leaving your group gets or loses the full icons. While icons are on.
--   (Strangers' own events, PLAYER_REGEN_DISABLED / ENABLED and UNIT_AURA: StrangerEvents below.)
--   PLAYER_REGEN_ENABLED: the game's switches changed in combat. While such a change waits.
local plateEvents = CreateFrame("Frame")
local function SetEvent(event, on)
	if on then pcall(plateEvents.RegisterEvent, plateEvents, event) else plateEvents:UnregisterEvent(event) end
end
HitWait = function() SetEvent("PLAYER_REGEN_ENABLED", true) end
local IconsWanted -- below (Icons above the name)
local StrangerEvents -- below (Strangers): their combat edges and UNIT_AURA
local function UpdateEvents()
	local on = Active()
	SetEvent("UNIT_FACTION", on)
	SetEvent("UNIT_NAME_UPDATE", on and (db.nameOnlyPlayers or db.nameOnlyNpcs or db.guild) and true or false)
	-- also for the menu's "Height for your target's race" row
	SetEvent("PLAYER_TARGET_CHANGED", on and (db.nameOnlyNpcs or db.nameOnlyPlayers) and true or false)
	SetEvent("UNIT_FLAGS", on and db.nameOnlyNpcs and true or false)
	SetEvent("CVAR_UPDATE", on and db.nameOnlyNpcs and true or false)
	SetEvent("GROUP_ROSTER_UPDATE", on and P.Supported() and IconsWanted() and true or false)
	SetEvent("PLAYER_REGEN_ENABLED", cvarPending or hitPending)
	StrangerEvents()
end
local targetQueued = false
local keysQueued = false
local rosterQueued = false
local function FlushRoster()
	rosterQueued = false
	-- a player who joined gets the full set, one who left a stranger's (or none): only those plates (Strangers, below)
	F.RosterTick()
end
local factionQueued, factionAll, factionUnits = false, false, {}
local function FlushFaction()
	factionQueued = false
	if factionAll then
		EachPlate(GuardedDecorate)
	else
		for unit in pairs(factionUnits) do
			local frame = P.UnitFrameOf(unit)
			if frame then GuardedDecorate(frame) end
		end
	end
	factionAll = false
	wipe(factionUnits)
end
plateEvents:SetScript("OnEvent", Guard(function(_, event, unit)
	if event == "PLAYER_REGEN_ENABLED" then
		if cvarPending then
			ApplyCvars()
			FollowKey()
		end
		if hitPending then
			hitPending = false
			EachPlate(function(frame) if KindOf(frame) == "friendlyPlayer" or hitSet[frame] then GuardedDecorate(frame) end end)
		end
		UpdateEvents()
		return
	end
	if event == "GROUP_ROSTER_UPDATE" then
		-- someone joined or left: their icons follow; once per frame however many updates came
		if not (Active() and IconsWanted()) or rosterQueued then return end
		rosterQueued = true
		C_Timer.After(0, FlushRoster)
		return
	end
	if event == "UNIT_FLAGS" then
		-- only a plate this page fades or could fade (a friendly or neutral NPC); a hostile one is never touched
		if type(unit) ~= "string" or issecret(unit) or not unit:find("^nameplate") then return end
		local frame = P.UnitFrameOf(unit)
		if frame and (hidden[frame] or IsNpc(KindOf(frame))) then GuardedDecorate(frame) end
		return
	end
	if event == "PLAYER_TARGET_CHANGED" then
		-- the menu's "Height for your target's race" row (Panel.RefreshPage does nothing while the window is closed)
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
		-- the bar on your target: every name-only NPC plate follows, one frame later (once however many changes)
		if not (Active() and db.nameOnlyNpcs and db.npcBarOnTarget) or targetQueued then return end
		targetQueued = true
		C_Timer.After(0, function()
			targetQueued = false
			EachPlate(function(frame) if hidden[frame] then GuardedDecorate(frame) end end)
		end)
		return
	end
	if event == "CVAR_UPDATE" then
		-- your friendly plates key: every NPC plate follows, one frame later (after Blizzard's own plate changes)
		local cvar = unit -- CVAR_UPDATE's first argument is the cvar's name
		if type(cvar) ~= "string" or issecret(cvar) then return end
		local lower = cvar:lower()
		if not (FRIENDLY_KEYS[lower] or NAME_CVARS[lower]) then return end
		if lower == PLAYERS_KEY:lower() then
			FollowKey()
			if cvarPending then UpdateEvents() end -- pressed in combat: PLAYER_REGEN_ENABLED brings it
		end
		if not (Active() and db.nameOnlyNpcs) or keysQueued then return end
		local changed = FRIENDLY_KEYS[lower] and ReadKeys()
		if NAME_CVARS[lower] then changed = ReadNameCVars() or changed end
		if not changed then return end
		keysQueued = true
		C_Timer.After(0, function()
			keysQueued = false
			EachPlate(function(frame) if hidden[frame] or vanished[frame] or IsNpc(KindOf(frame)) then GuardedDecorate(frame) end end)
		end)
		return
	end
	-- A faction change re-lays the plate out (OnUnitFactionChanged -> UpdateIsFriend -> UpdateShowOnlyName ->
	-- UpdateAnchors) in Blizzard's own handler, which runs after ours (the plate registers UNIT_FACTION later than this
	-- frame): ours goes one frame later, once for all, or the name keeps Blizzard's off-centre anchors.
	if event == "UNIT_FACTION" then
		if unit == "player" then
			factionAll = true
		elseif type(unit) == "string" and unit:find("^nameplate") then
			factionUnits[unit] = true
		else
			return
		end
		if not factionQueued then
			factionQueued = true
			C_Timer.After(0, FlushFaction)
		end
		return
	end
	-- UNIT_NAME_UPDATE (a new plate needs nothing here: the plate bus consumer above decorates it)
	if type(unit) ~= "string" or issecret(unit) or not unit:find("^nameplate") then return end
	local frame = P.UnitFrameOf(unit)
	if frame then GuardedDecorate(frame) end
end))

--------------------------------------------------------------------------------
-- Icons above the name (the shared engine)
--------------------------------------------------------------------------------

-- Groups, laid out left to right in this order and centred on the name.
local GROUPS = {
	{ key = "cc", setting = "iconCC", filters = { "HARMFUL|INCLUDE_NAME_PLATE_ONLY|CROWD_CONTROL", "HARMFUL|CROWD_CONTROL" } },
	{ key = "dispel", setting = "iconDispel", filters = { "HARMFUL|RAID_PLAYER_DISPELLABLE|!CROWD_CONTROL", "HARMFUL|RAID_PLAYER_DISPELLABLE" } },
	{ key = "defensive", setting = "iconDefensive", filters = { "HELPFUL|BIG_DEFENSIVE" } },
	{ key = "external", setting = "iconDefensive", filters = { "HELPFUL|EXTERNAL_DEFENSIVE|!BIG_DEFENSIVE", "HELPFUL|EXTERNAL_DEFENSIVE" } },
	{ key = "list", setting = "iconList", filters = { "HELPFUL|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE", "HELPFUL" } },
}
F.GROUPS = GROUPS

local function CooldownDefault(entry) return entry.kind == "defensive" end

local function ListCandidates()
	local ticked = P.WithCustom(P.IdSet(DATA.buffs, function(entry) return P.EntryOn(db.cooldowns, entry, CooldownDefault) end), db.cooldownsCustom)
	return { includeSpellIDs = ticked or {} }
end

-- The icons' Spacing (db.iconSpacing, 2 by default) between every two icons; groupSpacing 0, since the last icon's own
-- trailing gap already sits between two groups (AnchorUtil.ApplyFlowLayout).
local function Spacing() return math.max(0, tonumber(db.iconSpacing) or 2) end
F.Spacing = Spacing
local function Layout(index)
	local gap = Spacing()
	return { elementWidth = db.iconSize, elementHeight = db.iconSize, elementSpacing = gap, lineSpacing = gap, groupSpacing = 0, layoutIndex = index }
end

function IconsWanted() -- declared above (UpdateEvents)
	return db.icons and (db.iconCC or db.iconDispel or db.iconDefensive or db.iconList) and true or false
end

-- One look per group (its Auto colour) for the current settings, shared by every icon of that group (r.look; nothing
-- writes into it): no tables per icon.
local looks, looksGen = {}, nil
local function IconLook(slot)
	if looksGen ~= styleGen then
		wipe(looks)
		looksGen = styleGen
	end
	local look = looks[slot]
	if not look then
		-- glow and motion (UI/Glow.lua): Auto colours by the group (crowd control, dispellable, defensives, the list)
		look = P.GlowLook(db, "icon", P.AUTO_COLORS[slot] or P.AUTO_COLORS.cc,
			{ size = db.iconSize, timer = db.iconTimer, timerSize = db.iconTimerSize, swipe = true, text = P.TextLook(db, "iconTimer") })
		looks[slot] = look
	end
	return look
end

-- One icon's look: in initializeFrame (still open in combat) and out of combat after a change.
local function StyleRegion(r)
	pcall(r.host.SetSize, r.host, db.iconSize, db.iconSize)
	P.StyleIcon(r, IconLook(r.slot))
end

-- One icon of a group: our regions, styled, then handed over (the glow laid out once, by HandOver). Only from the
-- engine's initializeFrame (InitIcon, one guarded function for every button): once it has run the button has secret
-- aspects, and a frame made under it later takes no script. 0.89.1 styled the buttons a builder step each, after
-- initializeFrame; in game (/spookie probe friendly, Orgrimmar 2026-10-13) Glow.lua's holder was refused:
-- "Frame:SetScript(): Cannot assign script handler for 'onshow' (blocked by secret aspects)" (rulebook).
local function StyleButton(set, slot, button)
	local r = P.IconRegions(button, true)
	r.slot = slot -- its Auto glow colour
	set.regions[#set.regions + 1] = r
	StyleRegion(r)
	P.HandOver(button, r, true)
end
local InitIcon = Guard(StyleButton)

-- A set is built by PlateAuras.lua's builder (a stepped kind): Begin makes the container, each Step adds one group,
-- its buttons styled as the engine makes them. Only the groups switched on are built (the dispellable group is off by
-- default: a fifth of the buttons were built for nothing); one switched on later is added to every set by the builder
-- (ApplyChanges' recheck).
local function BeginFriendlySet()
	local set = { regions = {}, groups = {}, enabled = {}, tried = {} }
	local container = CreateFrame("AuraContainer", nil, P.stash, "CustomAuraContainerTemplate")
	set.container = container
	container:SetSize(1, 1)
	pcall(container.SetEditModePreviewEnabled, container, false)
	P.EnableOnce(container) -- on for good, only shown and hidden from now on (PlateAuras.lua P.EnableOnce)
	container:SetFlowLayoutAxis(AnchorUtil.FlowLayoutAxis.Horizontal)
	container:SetFlowLayoutAnchorPoint("BOTTOMLEFT")
	container:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Up)
	return set
end

-- The first group the settings want that the set lacks in `have` (its groups, or a light set's slots); one the client
-- refused is not asked for again.
local function MissingGroup(set, have)
	for index, group in ipairs(GROUPS) do
		if db[group.setting] and not have[group.key] and not set.tried[group.key] then return index, group end
	end
end

-- One step: one group more. Returns done (nothing missing) and what the step was ("group", or nil: nothing to do).
local function StepFriendlySet(set)
	local index, group = MissingGroup(set, set.groups)
	if not index then return true, nil end
	set.tried[group.key] = true
	local filter = P.PickFilter(group.filters)
	if filter then
		local container, key = set.container, group.key
		local ok = pcall(container.AddAuraGroup, container, key, filter, {
			maxFrameCount = math.max(1, db.iconMax),
			candidateFilters = key == "list" and ListCandidates() or nil,
			layout = Layout(index),
			initializeFrame = function(button) InitIcon(set, key, button) end,
		})
		if ok then set.groups[key] = index end
	end
	return MissingGroup(set, set.groups) == nil, "group"
end

local function ApplyFriendly(set)
	local container = set.container
	for key, index in pairs(set.groups) do
		pcall(container.SetAuraGroupMaxFrameCount, container, key, math.max(1, db.iconMax))
		pcall(container.SetAuraGroupLayout, container, key, Layout(index))
		if key == "list" then pcall(container.SetAuraGroupCandidateFilters, container, key, ListCandidates()) end
	end
	pcall(container.SetFlowLayoutMaximumLineSize, container, db.iconMax * db.iconSize + (db.iconMax - 1) * Spacing())
end

local function RestyleFriendly(set)
	for _, r in ipairs(set.regions) do StyleRegion(r) end
end

local function BindFriendly(set, unit, frame)
	local container = set.container
	for _, group in ipairs(GROUPS) do
		if set.groups[group.key] then
			local on = db[group.setting] and true or false
			if set.enabled[group.key] ~= on and pcall(container.SetAuraGroupEnabled, container, group.key, on) then
				set.enabled[group.key] = on
			end
		end
	end
	P.AttachToPlate(container, frame, 5) -- guarded; see PlateAuras.lua "Putting a set's top frame on a plate"
	container:ClearAllPoints()
	local anchor = frame.name or frame.HealthBarsContainer
	if anchor then pcall(container.SetPoint, container, "BOTTOM", anchor, "TOP", 0, db.iconY) end
	container:SetUnit(unit)
	container:Show()
end

local function UnbindFriendly(set)
	P.DetachFromPlate(set.container)
end

-- Icons on your group only (default): each set is a Blizzard aura container with its buttons that follows the unit's
-- auras, so one on every friendly player in a city (40 and more) built thousands of buttons at once and rebuilt them
-- all at every change of yours (the user, 0.88.0: "..."). UnitInParty / UnitInRaid
-- on a plate's unit is what Blizzard's own level frame asks (Blizzard_NamePlateLevelFrame.lua); a secret answer counts
-- as in the group.
local function Asks(ask, unit)
	if type(ask) ~= "function" then return false end
	local ok, answer = pcall(ask, unit)
	return ok and (issecret(answer) or (answer and answer ~= 0)) and true or false
end
local function InGroup(unit)
	return Asks(UnitInParty, unit) or Asks(UnitInRaid, unit)
end
F.InGroup = InGroup

-- How far the icon row above the name reaches over the name's top on this plate (plate units, Offset Y + Size; 0 when
-- that player gets no icons): BuffRow.lua lifts the row of your buffs and the raid marker past it when they go above
-- the name. Wanted, not shown: the row is there for a player whose icons are on even while no aura fills it, so
-- nothing jumps when one lands. frame nil: the options' player sample.
function F.IconReach(frame)
	if not (db and Active() and IconsWanted()) then return 0 end
	if frame ~= nil then
		if KindOf(frame) ~= "friendlyPlayer" then return 0 end
		if not P.Supported() then return 0 end
		local unit = frame.unit
		if db.iconsGroupOnly and not previewKind[frame] and not (type(unit) == "string" and not issecret(unit) and InGroup(unit)) then return 0 end
	end
	-- the container wraps upward past At most icons a line (SetFlowLayoutMaximumLineSize): one line per At most groups on
	local groups = 0
	for _, group in ipairs(GROUPS) do if db[group.setting] then groups = groups + 1 end end
	local size = tonumber(db.iconSize) or 0
	local lines = math.max(1, math.ceil(groups / math.max(1, tonumber(db.iconMax) or 1)))
	return math.max(0, (tonumber(db.iconY) or 0) + size + (lines - 1) * (size + Spacing()))
end

-- Each plated friendly player's InGroup answer when its icons were last decided: a roster change rebinds only the
-- plates whose answer changed (F.RosterTick).
local memberOf = {}
-- Every slot of a light set refused: the strangers' kind stops until the next settings change (Refresh), so a client
-- that refused AddAuraSlot would not build (and drop) a container a step without end. Strangers then go without icons;
-- the fallback to the full sets (slotsBroken) went in 0.94.2 (AddAuraSlot measured accepted, see StepStrangerSet).
local slotsRefused = false
local refusedSaid = false -- the chat line about it, once per session

-- Your group's players: the full sets (every group up to At most icons), always, in combat at once (urgent).
P.RegisterKind("friendly", {
	prebuild = 2,
	urgent = true,
	plateKind = "friendlyPlayer", -- only friendly players' plates wait in its queue
	styledOnInit = true, -- each button is styled as it is made (StyleRegion), in initializeFrame
	Active = function() return Active() and P.Supported() and IconsWanted() end,
	Wants = function(unit)
		if P.UnitKind(unit) ~= "friendlyPlayer" then return false end
		local member = InGroup(unit)
		memberOf[unit] = member
		return member
	end,
	Begin = BeginFriendlySet,
	Step = StepFriendlySet,
	Apply = ApplyFriendly,
	Restyle = RestyleFriendly,
	Bind = BindFriendly,
	Unbind = UnbindFriendly,
})

--------------------------------------------------------------------------------
-- Strangers: "Only on my group" off (the plate burst fix, 2026-10-12, both looks approved by the user)
--------------------------------------------------------------------------------
-- The section is a block (0.99.87): its locals stop counting against Lua's 200 per file when it ends. Nothing after
-- it uses them: the rest of the file reaches it through F and the names declared above it.
do
	-- A friendly player outside your party and raid gets a light set: one icon per group (an aura slot, one engine button,
	-- where a group is a batch of ten), so a city's strangers cost a tenth of what they did. The engine lays out groups
	-- only, never slots: the slots sit on anchors of ours in a row centred on the name. Out of combat the row is packed
	-- from the stranger's auras as we read them (below): the groups with an aura side by side in GROUPS order, the other
	-- slots after them, so an aura that comes later in combat (when nothing is read) never covers another. AddAuraSlot is
	-- accepted for strangers (SpookieProbe BetaCheck, 1.60.1.70450, 2026-10-19: 8 slots, 0 failed); a refusal would only
	-- show in /spookie probe friendly (failures, the last error) - the full-set fallback went in 0.94.2.
	--
	-- And out of combat a stranger has a set only while it has an aura one of the groups switched on would show, read with
	-- C_UnitAuras by the groups' own filter strings (GetUnitAuraInstanceIDs, at most one ID; the list in one
	-- GetUnitAuras, matched against its ticked spell IDs) - only while the client says auras are not secret, every call in
	-- a pcall, a secret spell ID counted as wanted, anything unreadable counted as wanted (a set, as before). What was read
	-- is kept per plate until its UNIT_AURA says it changed, so a hand-out, a roster change or a settings change reads
	-- nothing again. UNIT_AURA is registered only while there is something to watch (a stranger without a set, one waiting
	-- for or holding a set) and out of combat: a stranger without a set that gains an aura gets one, a stranger whose
	-- auras ran out loses its set (back to the pool) and the row of the others is packed again - once per frame for all.
	-- In combat (PLAYER_REGEN_DISABLED) every stranger's plate gets its set through the builder, as before this change and
	-- within its budget, and nothing is taken away; after combat the rule applies again as auras change.
	local fighting = false -- between PLAYER_REGEN_DISABLED and PLAYER_REGEN_ENABLED (while strangers are on)
	local idle = {} -- unit token -> true: a plated stranger without a wanted aura (watched on UNIT_AURA)
	local known = {} -- unit token -> { [group key] = true, any = bool, gen = styleGen, valid = bool }: its auras as read
	local ticked, tickedGen -- the list group's ticked spell IDs for the current settings
	local WatchAuras -- below: UNIT_AURA on or off by whether anything is watched

	-- Whether a stranger's auras may be read now: out of combat, the API there, auras not secret.
	local function Lazy()
		if fighting or InCombatLockdown() then return false end
		local auras = C_UnitAuras
		if not (auras and auras.GetUnitAuraInstanceIDs and auras.GetUnitAuras) then return false end
		local should = C_Secrets and C_Secrets.ShouldAurasBeSecret
		if should then
			local ok, secret = pcall(should)
			if not ok or issecret(secret) or secret == true then return false end
		end
		return true
	end

	local function Ticked()
		if tickedGen ~= styleGen then
			ticked, tickedGen = ListCandidates().includeSpellIDs, styleGen
		end
		return ticked
	end

	-- The groups (switched on) with an aura on `unit`: its entry in `known`, read again only when UNIT_AURA or a settings
	-- change made it stale; nil when it cannot be read now (combat, secret, an error) - then it counts as wanted.
	local function ReadGroups(unit)
		local entry = known[unit]
		if entry and entry.valid and entry.gen == styleGen then return entry end
		if not Lazy() then return nil end
		entry = entry or {}
		known[unit] = entry
		wipe(entry)
		local auras = C_UnitAuras
		for _, group in ipairs(GROUPS) do
			local filter = db[group.setting] and P.PickFilter(group.filters)
			if filter then
				if group.key == "list" then
					-- one bulk read for the list: the helpful auras the group's filter keeps, matched against the ticked IDs
					local ok, list = pcall(auras.GetUnitAuras, unit, filter)
					if not ok or issecret(list) or type(list) ~= "table" then return nil end
					local want = Ticked()
					for _, aura in ipairs(list) do
						local spell = not issecret(aura) and type(aura) == "table" and aura.spellId
						if issecret(aura) or issecret(spell) or (spell and want[spell]) then
							entry.list, entry.any = true, true
							break
						end
					end
				else
					local ok, ids = pcall(auras.GetUnitAuraInstanceIDs, unit, filter, 1)
					if not ok or issecret(ids) or type(ids) ~= "table" then return nil end
					if next(ids) ~= nil then entry[group.key], entry.any = true, true end
				end
			end
		end
		entry.any = entry.any and true or false
		entry.gen, entry.valid = styleGen, true
		return entry
	end

	-- The light set: the container, an anchor of ours per group (all made first, before any slot), then one slot a step.
	local function BeginStrangerSet()
		local set = { regions = {}, slots = {}, enabled = {}, tried = {}, anchors = {} }
		local container = CreateFrame("AuraContainer", nil, P.stash, "CustomAuraContainerTemplate")
		set.container = container
		container:SetSize(1, 1)
		pcall(container.SetEditModePreviewEnabled, container, false)
		P.EnableOnce(container)
		for _, group in ipairs(GROUPS) do
			local anchor = CreateFrame("Frame", nil, container)
			anchor:SetSize(db.iconSize, db.iconSize)
			set.anchors[group.key] = anchor
		end
		return set
	end

	-- One slot's button, from the engine's initializeFrame: on its anchor, our regions, styled, handed over.
	local InitSlotIcon = Guard(function(set, slot, button)
		button:ClearAllPoints()
		button:SetAllPoints(set.anchors[slot])
		local r = P.IconRegions(button, true)
		r.slot = slot
		set.regions[#set.regions + 1] = r
		StyleRegion(r)
		P.HandOver(button, r, true)
	end)

	-- The row: centred on the name, the groups with an aura first (when they could be read), then the others.
	-- 2026-10-21 (the user, a polymorphed stranger: "...";
	-- the icon 80 px left of the name at 44-unit icons): a row nobody could read (combat, secret auras) was packed over
	-- every switched-on slot from the left, so a lone crowd control icon sat at the left end (4 slots: 69 plate units
	-- left). The engine lays out groups only, never slots, and which slot shows is secret then, so such a row goes
	-- centre-out instead: the groups last seen with an aura first, then GROUPS' order (crowd control first), the first on
	-- the name's axis, then one step right, one left, ... - one icon in the first of them is centred.
	local function LayoutRow(set, frame, unit)
		local ref = frame.name or frame.HealthBarsContainer
		if not ref then return end
		local read = ReadGroups(unit)
		local size, gap = db.iconSize, Spacing()
		if not read then
			local stale, index = known[unit], 0
			for pass = 1, 2 do
				for _, group in ipairs(GROUPS) do
					local key = group.key
					if set.slots[key] and db[group.setting] and ((stale and stale[key]) and true or false) == (pass == 1) then
						index = index + 1
						local steps = math.floor(index / 2) * (index % 2 == 0 and 1 or -1) -- 0, +1, -1, +2, -2
						local anchor = set.anchors[key]
						anchor:ClearAllPoints()
						pcall(anchor.SetPoint, anchor, "BOTTOM", ref, "TOP", steps * (size + gap), db.iconY)
					end
				end
			end
			return
		end
		local shown = 0
		for _, group in ipairs(GROUPS) do
			if set.slots[group.key] and db[group.setting] and read[group.key] then shown = shown + 1 end
		end
		local x, step = -(shown * size + math.max(0, shown - 1) * gap) / 2, size + gap
		for pass = 1, 2 do
			for _, group in ipairs(GROUPS) do
				local key = group.key
				if set.slots[key] and db[group.setting] and (read[key] and true or false) == (pass == 1) then
					local anchor = set.anchors[key]
					anchor:ClearAllPoints()
					pcall(anchor.SetPoint, anchor, "BOTTOMLEFT", ref, "TOP", x, db.iconY)
					x = x + step
				end
			end
		end
	end

	-- One slot more (its one button styled in initializeFrame: a slot is already the smallest step). Returns done and what
	-- the step was ("slot", or nil: nothing to do).
	local function StepStrangerSet(set)
		local index, group = MissingGroup(set, set.slots)
		if not index then return true, nil end
		set.tried[group.key] = true
		local filter = P.PickFilter(group.filters)
		if filter then
			local container, key = set.container, group.key
			local ok, err = pcall(container.AddAuraSlot, container, key, filter, {
				candidateFilters = key == "list" and ListCandidates() or nil,
				initializeFrame = function(button) InitSlotIcon(set, key, button) end,
			})
			if ok then
				set.slots[key] = index
				-- a group switched on later, added to a set on a plate: its switch and the row now
				if set.unit and set.frame then
					local on = db[group.setting] and true or false
					if pcall(container.SetAuraSlotEnabled, container, key, on) then set.enabled[key] = on end
					LayoutRow(set, set.frame, set.unit)
				end
			else
				set.lastError = err
			end
		end
		local done = MissingGroup(set, set.slots) == nil
		if done and next(set.slots) == nil then
			-- a set without a single slot is no set: not counted complete in silence (the kind's failed count and lastError,
			-- F.StrangerSlots). Until 0.94.1 every slot refused also sent strangers to the full sets (slotsBroken); SpookieProbe
			-- BetaCheck measured AddAuraSlot accepted on 1.60.1.70450 (8 slots, 0 failed, 2026-10-19, report 20261019-071759;
			-- workarounds audit entry 12), so that fallback went in 0.94.2; the kind only stops trying (slotsRefused).
			if not slotsRefused and not refusedSaid then
				refusedSaid = true
				ns.Print("Friendly plates: the game took no aura icon for players outside your group, so their icons stay off until you change a Friendly plates setting.")
			end
			slotsRefused = true
			error("no aura slot was accepted: " .. tostring(set.lastError or "no filter this client accepts"))
		end
		return done, "slot"
	end

	local function ApplyStranger(set)
		local container = set.container
		if set.slots.list then pcall(container.SetAuraSlotCandidateFilters, container, "list", ListCandidates()) end
		for _, anchor in pairs(set.anchors) do anchor:SetSize(db.iconSize, db.iconSize) end
	end

	local function BindStranger(set, unit, frame)
		local container = set.container
		for _, group in ipairs(GROUPS) do
			if set.slots[group.key] then
				local on = db[group.setting] and true or false
				if set.enabled[group.key] ~= on and pcall(container.SetAuraSlotEnabled, container, group.key, on) then
					set.enabled[group.key] = on
				end
			end
		end
		P.AttachToPlate(container, frame, 5)
		container:ClearAllPoints()
		local anchor = frame.name or frame.HealthBarsContainer
		if anchor then pcall(container.SetPoint, container, "BOTTOM", anchor, "TOP", 0, db.iconY) end
		LayoutRow(set, frame, unit)
		container:SetUnit(unit)
		container:Show()
		WatchAuras()
	end

	local function UnbindStranger(set)
		UnbindFriendly(set)
		WatchAuras()
	end

	local function StrangersOn()
		return Active() and P.Supported() and IconsWanted() and not db.iconsGroupOnly and not slotsRefused and true or false
	end

	P.RegisterKind("stranger", {
		prebuild = 2,
		plateKind = "friendlyPlayer",
		styledOnInit = true,
		Active = StrangersOn,
		Wants = function(unit)
			if P.UnitKind(unit) ~= "friendlyPlayer" then return false end
			local member = InGroup(unit)
			memberOf[unit] = member
			if member then return false end
			if not Lazy() then return true end
			local read = ReadGroups(unit)
			if read and not read.any then
				idle[unit] = true
				WatchAuras()
				return false
			end
			idle[unit] = nil
			return true
		end,
		Begin = BeginStrangerSet,
		Step = StepStrangerSet,
		Apply = ApplyStranger,
		Restyle = RestyleFriendly,
		Bind = BindStranger,
		Unbind = UnbindStranger,
	})

	-- A roster change (GROUP_ROSTER_UPDATE, once per frame): only the plates whose InGroup answer changed are bound again,
	-- each to the kind it belongs to now (a raid's roster ticks often; the strangers' auras are not read again).
	local function RosterPlate(frame)
		local unit = frame.unit
		if type(unit) ~= "string" or issecret(unit) or P.UnitKind(unit) ~= "friendlyPlayer" then return end
		local member = InGroup(unit)
		if memberOf[unit] == member then return end
		memberOf[unit] = member
		P.RefreshUnit("friendly", unit)
		P.RefreshUnit("stranger", unit)
		-- the icon row came or went over the name (Only on my group): your buffs going up and the marker Above follow it
		-- (F.IconReach; BuffRow.lua's AfterLayout is guarded and only places)
		local B = ns.PlateBuffRow
		if B and B.AfterLayout then B.AfterLayout(frame) end
	end
	function F.RosterTick() -- FlushRoster above
		EachPlate(RosterPlate)
	end

	-- The watch: UNIT_AURA for plated strangers (without a set, waiting for one or holding one), out of combat; the
	-- combat edges. Everything goes once per frame through one function.
	local strangerEvents = CreateFrame("Frame")
	local dirty = {} -- unit token -> true: its auras changed this frame
	local dirtyQueued = false
	local auraWatching = false

	-- Anything to watch: a stranger without a set, one waiting for a set or one holding a set.
	local function Watched(unit)
		local kind = P.kinds.stranger
		return idle[unit] or (kind and (kind.bound[unit] or kind.waiting[unit])) and true or false
	end

	function WatchAuras() -- declared above
		local kind = P.kinds.stranger
		local want = StrangersOn() and not fighting and not InCombatLockdown()
			and (next(idle) ~= nil or (kind and (next(kind.bound) ~= nil or next(kind.waiting) ~= nil))) and true or false
		if want == auraWatching then return end
		auraWatching = want
		if want then pcall(strangerEvents.RegisterEvent, strangerEvents, "UNIT_AURA") else strangerEvents:UnregisterEvent("UNIT_AURA") end
	end

	local function FlushDirty()
		dirtyQueued = false
		if not StrangersOn() or fighting then
			wipe(dirty)
			return
		end
		-- auras secret out of combat: a row is left as it is, a stranger without a set is still offered one (unreadable
		-- counts as wanted)
		local readable = Lazy()
		for unit in pairs(dirty) do
			dirty[unit] = nil
			local set = P.BoundSet("stranger", unit)
			if set then
				if readable and set.frame and P.UnitFrameOf(unit) == set.frame then
					local read = ReadGroups(unit)
					if read and not read.any then
						P.RefreshUnit("stranger", unit) -- its auras ran out: the set goes back to the pool
					elseif read then
						LayoutRow(set, set.frame, unit)
					end
				end
			elseif idle[unit] then
				idle[unit] = nil -- watched again if it still has nothing (Wants)
				P.Offer("stranger", unit)
			end
		end
		WatchAuras()
	end
	local GuardedFlushDirty = Guard(FlushDirty)
	-- A plate taken back (the plate bus consumer above): its token is watched no more.
	function F.StrangerGone(unit)
		idle[unit], dirty[unit], known[unit], memberOf[unit] = nil, nil, nil, nil
		WatchAuras()
	end

	function StrangerEvents() -- declared above (UpdateEvents)
		local on = StrangersOn()
		for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
			if on then pcall(strangerEvents.RegisterEvent, strangerEvents, event) else strangerEvents:UnregisterEvent(event) end
		end
		if not on then fighting = false end
		if not on or fighting or InCombatLockdown() then
			wipe(idle)
			wipe(dirty)
		end
		WatchAuras()
	end

	strangerEvents:SetScript("OnEvent", Guard(function(_, event, unit, info)
		if event == "UNIT_AURA" then
			if type(unit) ~= "string" or issecret(unit) or fighting or not Watched(unit) then return end
			if type(info) == "table" and not issecret(info) and not issecret(info.isFullUpdate) and not info.isFullUpdate then
				local added, removed = info.addedAuras, info.removedAuraInstanceIDs
				-- a stranger without a set only cares about new auras; one waiting for or holding a set about any coming
				-- or going (its row, or its auras running out)
				local changed = (type(added) == "table" and next(added) ~= nil)
					or (not idle[unit] and type(removed) == "table" and next(removed) ~= nil)
				if not changed then return end
			end
			local entry = known[unit]
			if entry then entry.valid = false end
			dirty[unit] = true
			if not dirtyQueued then
				dirtyQueued = true
				C_Timer.After(0, GuardedFlushDirty)
			end
		elseif event == "PLAYER_REGEN_DISABLED" then
			-- combat: every stranger's plate gets its set (through the builder, within its budget); none is taken away
			-- (what was read stays as a hint for the rows' order, LayoutRow; it is read again after combat)
			fighting = true
			for _, entry in pairs(known) do entry.valid = false end
			StrangerEvents()
			P.RebindKind("stranger")
		elseif event == "PLAYER_REGEN_ENABLED" then
			fighting = false
			StrangerEvents()
			-- every row laid out while nothing could be read is read and packed again now (until 2026-10-21 it kept its
			-- combat layout until that stranger's auras next changed). Nothing is taken away here: a set whose auras ran
			-- out goes on its next UNIT_AURA, as before
			local kind = P.kinds.stranger
			if kind and Lazy() then
				for boundUnit, set in pairs(kind.bound) do
					if set.frame and P.UnitFrameOf(boundUnit) == set.frame then LayoutRow(set, set.frame, boundUnit) end
				end
			end
		end
	end))

	-- For the probe: the light sets' slots and the kind's failures.
	function F.StrangerSlots()
		local kind = P.kinds.stranger
		local slots = 0
		for _, set in ipairs(kind and kind.all or {}) do
			for _ in pairs(set.slots or {}) do slots = slots + 1 end
		end
		return slots, kind and kind.failed or 0, kind and kind.lastError
	end
end

--------------------------------------------------------------------------------
-- Preview: a friendly player and a friendly NPC, each as the settings draw it
--------------------------------------------------------------------------------

-- Test mode (menu v3, plan 2026-10-19 Task 10): while the page's stand-ins run, the icons' sweeps and times run from
-- the test's start (clock) and start again when done, the preview redrawn on one 1 s ticker (ticker); scenes: every
-- frame the scene was built on (the options window's strip; a self-test or the harness may build it on frames of its
-- own too, so "the last one built" is not the one on screen), kept weakly; the visible ones are drawn and counted.
local previewTest = { clock = nil, ticker = nil, scenes = setmetatable({}, { __mode = "k" }), SECONDS = 8 } -- SECONDS: each sample's whole time

-- A sample icon's label and elapsed time: its still time (left), or counting down from it on the test's clock (the ceil a
-- hair low, as EnemyPreview's AuraTime: a whole second the float clock reads as x.9999999 must not show one more).
function previewTest.Time(left)
	local since = previewTest.clock
	if not since then return tostring(left), 2 end
	local elapsed = (previewTest.SECONDS - left + (GetTime() - since)) % previewTest.SECONDS
	return tostring(math.max(1, math.ceil(previewTest.SECONDS - elapsed - 1e-6))), elapsed
end
F.PreviewTest = previewTest -- BuffRow.lua: its stand-ins run on the same clock

local function PreviewIcons(frame, unitFrame)
	frame.icons = frame.icons or { P.PreviewIcon(unitFrame), P.PreviewIcon(unitFrame) }
	local on = Active() and IconsWanted()
	local list = {}
	if db.iconCC then list[#list + 1] = { icon = P.IconOf(DATA.cc, "polymorph"), left = 2, slot = "cc" } end
	if db.iconDefensive or db.iconList then list[#list + 1] = { icon = P.IconOf(DATA.buffs, "blessingOfProtection"), left = 8, slot = "defensive" } end
	local count = math.min(#list, db.iconMax)
	local size = db.iconSize
	local look = P.TextLook(db, "iconTimer")
	for index, icon in ipairs(frame.icons) do
		local sample = list[index]
		local label, elapsed = "", 2
		if sample then label, elapsed = previewTest.Time(sample.left) end
		-- the glow and motion run here as on the plates, so the choices show moving
		icon:Set(P.GlowLook(db, "icon", P.AUTO_COLORS[sample and sample.slot or "cc"], { size = size, icon = sample and sample.icon,
			timer = db.iconTimer, timerSize = db.iconTimerSize, text = look,
			label = label, elapsed = elapsed, duration = previewTest.SECONDS, shown = (on and sample and index <= count) and true or false }))
		icon.frame:SetFrameLevel(P.LevelAbove(unitFrame, 5))
		icon.frame:ClearAllPoints()
		local step = size + Spacing()
		local offset = (index - 1) * step - (count - 1) * step / 2
		icon.frame:SetPoint("BOTTOM", unitFrame.name, "TOP", offset, db.iconY)
	end
end

-- The preview's names and lines: their heights and the parts a click finds (one table: the main chunk is near Lua's
-- 200 locals).
local previewParts = {}

-- The preview name's height (NameLift) for a sample: players' while they are names only, NPCs' while theirs are.
function previewParts.Lift(npc)
	if not Active() then return 0 end
	return NameLift((npc and db.nameOnlyNpcs or not npc and db.nameOnlyPlayers) and true or false, not npc)
end

-- How far above the bar's centre a friendly sample reaches (plate units; the name sits on the bar's top at its own
-- height, the player's icons on the name): the scene keeps it inside the preview at any size and height.
function F.PreviewTop(npc)
	local half = (tonumber(ns.PlateMetrics.Get().health) or 10) / 2
	local name = half + 2 + previewParts.Lift(npc) + (tonumber(db.nameSize) or 11)
	-- the row of your buffs (BuffRow.lua), wherever it is placed
	local buffs = not npc and ns.PlateBuffRow and ns.PlateBuffRow.PreviewReach(name - (tonumber(db.nameSize) or 11), name, half)
	buffs = buffs and buffs + 2 or half
	if npc or not (Active() and IconsWanted()) then return math.max(half, name, buffs) end
	return math.max(buffs, name + (tonumber(db.iconY) or 0) + db.iconSize + 4)
end

-- How far below the bar's centre a friendly sample reaches: a name brought down, and the line under it (the player's
-- guild, the neutral NPC's role) at its offset (LineOffset).
function F.PreviewBottom(npc, line)
	local half = (tonumber(ns.PlateMetrics.Get().health) or 10) / 2
	local low = half + 2 + previewParts.Lift(npc) -- the name's foot, above the centre
	if line and Active() then
		local _, y = LineOffset()
		-- the line's box is taller than its size (0.97.9: about 1.3 times; S.Arrange's captions also go by what is drawn)
		low = low + y - math.ceil((tonumber(db.guildSize) or 9) * 1.3)
	end
	-- the row of your buffs (BuffRow.lua) on the player sample: its lowest point
	if not npc and ns.PlateBuffRow then
		local lift = half + 2 + previewParts.Lift(false)
		local _, bottom = ns.PlateBuffRow.PreviewReach(lift, lift + (tonumber(db.nameSize) or 11), half)
		if bottom then low = math.min(low, bottom - 2) end
	end
	return math.max(half, -low)
end

-- The preview's parts (menu v3 "Preview part", docs/DESIGN.md 4): each sample's name, the guild line and the role line
-- are buttons to the row that places them - under the pointer Enemy plates' outline and "<part> · click to find its
-- setting" (EnemyPreview.lua HotRegion), a click finds the row on this page (Panel.Reveal: a glide if out of sight, the
-- mark). A part shows only while what it covers does. key: the row's option (its first key).
previewParts.LIST = {
	{ name = "Name", key = "nameY", level = 2 },
	{ name = "Guild", key = "guildX", level = 3 },
	{ name = "NPC's role", key = "npcRole", level = 3 },
}

function previewParts.RowOption(key)
	local page = ns.modules[MODULE_ID] and ns.modules[MODULE_ID].page
	for _, section in ipairs(page and page.sections or {}) do
		for _, option in ipairs(section.options or {}) do
			if option.key == key then return option end
		end
	end
end
F.RowOption = previewParts.RowOption -- docs/harness/plateauras.lua

function previewParts.Build(frame)
	local E = ns.EnemyPlatePreview
	if not (E and E.HotRegion) then return end
	local layer = CreateFrame("Frame", nil, frame)
	layer:SetAllPoints()
	layer:SetFrameLevel(frame:GetFrameLevel() + 60) -- over everything the plates draw, as Enemy plates' parts
	frame.parts = {}
	for _, spec in ipairs(previewParts.LIST) do
		local part = { name = spec.name, level = spec.level, reveal = function()
			local option = previewParts.RowOption(spec.key)
			if option and ns.Panel and ns.Panel.Reveal then ns.Panel.Reveal(MODULE_ID, option) end
		end }
		-- one name part per sample plate, one guild and one role part
		local count = spec.key == "nameY" and #frame.plates or 1
		frame.parts[spec.key] = {}
		for index = 1, count do frame.parts[spec.key][index] = E.HotRegion(layer, part) end
	end
end

-- Each part over its text's box (the name's and the lines' boxes are as wide as the name cap), shown while the text is
-- (Health in the name fades Blizzard's name to alpha 0 under its copies, which lie on the same box: still shown).
function previewParts.Place(frame)
	if not frame.parts then return end
	local function Over(region, text)
		local shown = text and text:IsShown() or false
		region:SetShown(shown and true or false)
		if not shown then return end
		region:ClearAllPoints()
		region:SetPoint("TOPLEFT", text, "TOPLEFT", 0, 1)
		region:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT", 0, -1)
	end
	for index, region in ipairs(frame.parts.nameY) do Over(region, frame.plates[index] and frame.plates[index].frame.name) end
	Over(frame.parts.guildX[1], guilds[frame.plates[1].frame])
	Over(frame.parts.npcRole[1], roles[frame.plates[3].frame])
end
F.PreviewParts = function(frame) return frame and frame.parts end -- docs/harness/plateauras.lua, the self-test

local SCENES = {
	friendly = {
		Build = function(frame)
			previewTest.scenes[frame] = true
			P.ScenePlates(frame, { "Friendly player", "Friendly NPC", "Neutral NPC" })
			previewKind[frame.plates[1].frame] = "friendlyPlayer"
			previewKind[frame.plates[2].frame] = "friendlyNpc"
			previewKind[frame.plates[3].frame] = "neutralNpc"
			previewParts.Build(frame)
		end,
		Update = function(frame)
			local S = ns.CastTimerStyles
			local mine = UnitFactionGroup("player") == "Alliance" and "Alliance" or "Horde"
			local level = UnitLevel("player") or 20
			local classColor = db.classColor -- the game's own setting: no pass of ours needed
			-- Health in the name: the player at 60 %, the NPC unhurt
			previewClass[frame.plates[1].frame] = mine == "Horde" and "SHAMAN" or "MAGE"
			previewHealth[frame.plates[1].frame], previewHealth[frame.plates[2].frame], previewHealth[frame.plates[3].frame] = 0.6, 1, 1
			frame.plates[1]:Set({ name = mine == "Horde" and "Zanjin" or "Elowen", nameColor = classColor and S.ClassColorTable(mine == "Horde" and "SHAMAN" or "MAGE") or { 1, 1, 1 },
				healthColor = S.ClassColorTable(mine == "Horde" and "SHAMAN" or "MAGE"), level = level, health = 1 })
			frame.plates[2]:Set({ name = mine == "Horde" and "Orgrimmar Grunt" or "Stormwind Guard", nameColor = { 0.1, 1, 0.1 }, healthColor = S.FRIENDLY, level = 55, health = 1 })
			-- a yellow NPC (the Darkspear Emissary of the user's report): name only like the friendly one, in yellow
			frame.plates[3]:Set({ name = mine == "Horde" and "Darkspear Emissary" or "Wandering Merchant", nameColor = S.NEUTRAL, healthColor = S.NEUTRAL, level = 30, health = 1 })
			for _, plate in ipairs(frame.plates) do GuardedDecorate(plate.frame) end
			PreviewIcons(frame, frame.plates[1].frame)
			-- the row of your buffs: an Arcane Intellect stand-in (BuffRow.lua)
			if ns.PlateBuffRow then ns.PlateBuffRow.Preview(frame, frame.plates[1].frame) end
			local near = ns.PlateMetrics.Get().scales.near
			-- each sample's reach above and below its bar's centre: the names at their height, the lines at their offset
			local npcLine = db.npcRole and db.nameOnlyNpcs and true or false
			S.Arrange(frame, {
				{ caption = frame.captions[1], plates = { { plate = frame.plates[1], scale = near, top = F.PreviewTop(), bottom = F.PreviewBottom(false, db.guild) } } },
				{ caption = frame.captions[2], plates = { { plate = frame.plates[2], scale = near, top = F.PreviewTop(true), bottom = F.PreviewBottom(true) } } },
				{ caption = frame.captions[3], plates = { { plate = frame.plates[3], scale = near, top = F.PreviewTop(true), bottom = F.PreviewBottom(true, npcLine) } } },
			})
			previewParts.Place(frame)
		end,
	},
}

-- The page's stand-ins (Data/Menu.lua TEST): the preview's icons on the test's clock (above), redrawn every second;
-- the names follow Class colors as always (the scene's Update).
function previewTest.Tick()
	if not db then return end
	for frame in pairs(previewTest.scenes) do
		if frame:IsVisible() and frame.plates then
			PreviewIcons(frame, frame.plates[1].frame)
			if ns.PlateBuffRow then ns.PlateBuffRow.Preview(frame, frame.plates[1].frame) end
		end
	end
end
previewTest.test = {
	Start = function()
		previewTest.clock = GetTime()
		if previewTest.ticker then previewTest.ticker:Cancel() end
		previewTest.ticker = C_Timer.NewTicker(1, Guard(previewTest.Tick))
		previewTest.Tick()
	end,
	Stop = function()
		if previewTest.ticker then previewTest.ticker:Cancel() end
		previewTest.ticker, previewTest.clock = nil, nil
		previewTest.Tick() -- the still picture again
	end,
	Shown = function()
		if previewTest.clock == nil then return false end
		for frame in pairs(previewTest.scenes) do if frame:IsVisible() then return true end end
		return false
	end,
}

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	F.ForgetCap()
	if ns.PlateBuffRow then ns.PlateBuffRow.Refresh(db) end -- your buffs and the raid marker (BuffRow.lua), before the plate pass
	slotsRefused = false -- a settings change tries the strangers' light sets again
	if type(db.cooldowns) ~= "table" then db.cooldowns = {} end
	-- once: a glow still at 0.87.40/41's default goes to None (the user disliked the default glow, 2026-10-11)
	P.GlowsOffOnce(db, "glowsOff0874", { iconGlowStyle = "soft" })
	P.UnderSplit(db, MODULE_ID, { "iconTimer" })
	ApplyCvars()
	FollowKey()
	ReadKeys()
	ReadNameCVars()
	EachPlate(function(frame) GuardedDecorate(frame, true) end)
	if not Active() then
		-- Frames in Blizzard's pool that still carry our look get Blizzard's back now: with this page and the Health bar
		-- page off, no layout pass meets them when they are handed out again (the plate bus, Task 9).
		for _, marks in ipairs({ hidden, styled, centred, guilds, tinted, vanished }) do
			for frame in pairs(marks) do GuardedDecorate(frame, true) end
		end
	end
	UpdateEvents()
	-- Appearance.lua's re-layout after Blizzard's option pass (CVars, display and UI scale) ends in AfterLayout here and
	-- runs while this page is on too, so its events follow ours; it ends in PlateBus.Update (this file's consumer).
	local A = ns.NameplateAppearance
	if A and A.UpdateEvents then A.UpdateEvents() else ns.PlateBus.Update() end
	if P.ApplyBlizzardAuras then P.ApplyBlizzardAuras() end -- Blizzard's friendly player aura row follows our icons
	if P.Supported() then
		P.Changed()
		P.Prebuild()
	end
end

-- Every feature off: a fresh install's (Off), and what these became where the module switch was off (0.89.4).
local GATED = { nameOnlyPlayers = false, nameOnlyNpcs = false, icons = false, guild = false, classColor = false }
local NEUTRAL = { nameOnlyPlayers = false, nameOnlyNpcs = false, icons = false, guild = false, classColor = false, nameLook = false, npcRole = false,
	buffRow = false }

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Friendly plates",
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { classColor = false, nameLook = false }, -- looks only: name only and the icons are features (a Reset keeps them); the raid marker stays left of the name, a fix in every setup
	neutral = NEUTRAL,
	defaults = {
		nameOnlyPlayers = true, nameOnlyNpcs = true, npcBarOnTarget = false, clickNames = true,
		nameLook = true, -- our font, size and outline on friendly names (0.89.4: what the page's switch did for them)
		nameFont = BLIZZARD, nameSize = 11, nameOutline = "default", nameSharp = false, classColor = true, nameWidth = 100,
		nameY = 0, -- a name-only NPC name's height (NameLift); 0 = Blizzard's place
		namePlayerY = 0, -- a name-only player's name's height (NameLift, 0.99.83: from nameY)
		raceY = {}, -- per race and sex ("<race>:<sex>" = lift), set on your target (RaceLift, 0.99.243)
		guild = true, guildSize = 9, guildColor = { 0.66, 0.6, 1 },
		guildX = 0, guildY = 0, -- the guild and role lines from the name (LineOffset); 0, 0 = one unit under it, centred
		npcRole = true, -- the NPC's role under its name (0.92.5, ShowRole)
		healthName = false, healthNameFill = "class", healthNameFillColor = { 1, 1, 1 }, healthNameMissing = { 0.5, 0.5, 0.5 }, healthNameGuild = false,
		icons = true, iconsGroupOnly = true, iconCC = true, iconDispel = false, iconDefensive = true, iconList = true,
		iconSize = 28, iconMax = 3, iconY = 2, iconTimer = true,
		iconGlowStyle = "none", iconGlowAuto = true, iconGlowTint = { 0.4, 0.78, 1 }, iconGlowSize = 100, iconGlowStrength = 70, iconAnim = "none",
		iconTimerFont = BLIZZARD, iconTimerSize = 14, iconTimerOutline = "default", iconTimerShadow = false, iconTimerColor = { 1, 1, 1 },
		iconTimerUnder = true, iconTimerUnderSec = 3, iconTimerUnderColor = { 1, 0.3, 0.3 }, iconTimerUnderMotion = "none", iconSpacing = 2,
		cooldowns = {}, -- list key -> true / false; never set: on for defensives, off for the rest
		cooldownsCustom = {}, -- your own spells (Add spell): { key, label, icon, ids, on }; also the Auras page's big buff list
		-- Your buffs (BuffRow.lua, 0.97.7): the buffs you cast on a friendly player, left of the name, smaller than the icons
		buffRow = true, buffRowSlots = 1, buffRowSize = 18, buffRowGrow = "left", buffRowAnchor = "name", buffRowX = 0, buffRowY = 0,
		buffRowTimer = true, buffRowTimerSize = 9, buffRowTimerFont = BLIZZARD, buffRowTimerOutline = "default", buffRowTimerShadow = false,
		buffRowTimerColor = { 1, 1, 1 }, buffRowTimerUnder = true, buffRowTimerUnderSec = 3, buffRowTimerUnderColor = { 1, 0.3, 0.3 },
		buffRowTimerUnderMotion = "none",
		buffRowHidden = {}, -- hide list key -> true while ticked (hidden)
		buffRowCustom = {}, -- your own spells to hide (Add spell): { key, label, icon, ids, on }
		-- the raid target marker beside the name (BuffRow.lua, 0.97.7; a fix: every setup the same); "blizzard": untouched
		raidMarker = "above", raidMarkerSize = 29, raidMarkerX = 0, raidMarkerY = 7, -- 0.99.246: the user's (was left, 22, 0, 0)
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 2026-10-12 (the user, 0.88.8: "..."): a name-only NPC
-- stays a name on your target. "Keep the NPC's bar on your target" was barOnTarget, on by default; it is now
-- npcBarOnTarget, off by default, and off for everyone once - whatever barOnTarget said, the new key starts off.
-- Migrations.lua carries it over everywhere a setting lives: the live settings and stored profiles at load (once),
-- profile strings, UI packages and the preset by the version that wrote them. The old key goes.
ns.Migrations.Split({ id = "npcBarOnTarget", ver = "0.88.9", module = MODULE_ID, master = "barOnTarget", retire = true,
	masterDefaults = { spookie = true, neutral = true, qol = true },
	new = { npcBarOnTarget = { on = false, off = false } } })

-- 0.99.83 (the user, 2026-11-09): players' names got their own height (namePlayerY); it starts where the one shared
-- height (nameY, now NPCs' only) was, so nobody's plates move until they change it.
-- 0.99.246 (the user 2026-11-25): the raid target marker above the name, 29, 7 up
for _, base in ipairs({ "spookie", "neutral", "qol" }) do
	ns.Migrations.DefaultChanged("0.99.246", base, MODULE_ID, "raidMarker", "left")
	ns.Migrations.DefaultChanged("0.99.246", base, MODULE_ID, "raidMarkerSize", 22)
	ns.Migrations.DefaultChanged("0.99.246", base, MODULE_ID, "raidMarkerY", 0)
end
ns.Migrations.Split({ id = "namePlayerY", ver = "0.99.83", module = MODULE_ID, copy = {
	{ from = { MODULE_ID, "nameY" }, to = { MODULE_ID, "namePlayerY" } },
} })

-- 0.89.4 (plan 2026-10-12 Task 22): the module's switch retires; name only, the icons, the guild line and the class
-- colours are each their own switch, and the name's look gets one (nameLook, from the switch). What did nothing while
-- the switch was off goes off; with the switch on everything stays as it was. Before, a fresh install (Off) had these
-- on under the switch that was off.
local OLD_ROWS = { nameOnlyPlayers = true, nameOnlyNpcs = true, icons = true, guild = true, classColor = true }
ns.Migrations.Split({ id = "plateFriendlyRowsSplit", ver = "0.89.4", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = false },
	gated = GATED, new = { nameLook = { on = true, off = false } },
	oldDefaults = { spookie = OLD_ROWS, neutral = OLD_ROWS, qol = OLD_ROWS } })

local FontChoices = P.FontChoices

-- /spookie probe friendly: how each friendly plate's name is centred (the user, 0.88.0: "...") and what SpookieUI costs right now (C_AddOnProfiler, live dump: present). The client refuses to
-- measure a plate (0.88.1: "Can't measure restricted regions"), so this prints what the centring works from.
ns.Slash.Probe("friendly", function()
	local shown = 0
	EachPlate(function(frame)
		local kind = KindOf(frame)
		if shown >= 6 or not (IsFriendlyLook(kind) or kind == "neutralNpc") then return end
		shown = shown + 1
		local only = ShowsOnlyName(frame)
		local left, right = EdgeX(frame.HealthBarsContainer, "LEFT", frame), EdgeX(frame.HealthBarsContainer, "RIGHT", frame)
		local okT, text = pcall(frame.name.GetText, frame.name)
		local A = ns.NameplateAppearance
		ns.Print(("friendly %d: %s %s, name only %s, centred by us %s, anchors %s, level box %s, gap %s"):format(
			shown, kind, (okT and not issecret(text) and text) or "?", tostring(only),
			tostring(centred[frame] or false), (left and right) and "read" or "unreadable",
			tostring(A and A.LevelShows and A.LevelShows(frame)), tostring(LevelGap(frame))))
		-- The name's font (report 20261013-161408: one Chinese name in boxes, its guild line fine): the font object it
		-- draws with (ours "..." has every alphabet, Blizzard's too) and the file GetFont answers.
		local okO, object = pcall(frame.name.GetFontObject, frame.name)
		local okF, file = pcall(frame.name.GetFont, frame.name)
		local objectName = okO and not issecret(object) and type(object) == "table" and object.GetName and object:GetName()
		ns.Print(("   name font: object %s, file %s"):format(tostring(objectName or (okO and "none" or "refused")),
			tostring(okF and not issecret(file) and file or "?")))
		-- and the health-in-the-name copy drawn over it (report 2026-10-21: a Cyrillic name in boxes on the copy only)
		local entry = healthNames[frame]
		local pair = entry and entry.name
		if pair and pair.missing then
			local copy = pair.missing
			local okCO, copyObject = pcall(copy.GetFontObject, copy)
			local okCF, copyFile = pcall(copy.GetFont, copy)
			local copyName = okCO and not issecret(copyObject) and type(copyObject) == "table" and copyObject.GetName and copyObject:GetName()
			ns.Print(("   copy font: object %s, file %s, %s"):format(tostring(copyName or (okCO and "none" or "refused")),
				tostring(okCF and not issecret(copyFile) and copyFile or "?"),
				pair.onObject and "every alphabet (the object)" or "ONE FILE (no Cyrillic/CJK)"))
		end
	end)
	if shown == 0 then ns.Print("friendly: no friendly plate on screen - stand near friendly players and run it again") end
	if ns.Style.NameFontStats then ns.Print("friendly: name fonts " .. ns.Style.NameFontStats()) end
	-- yellow NPCs: name only for the ones you can interact with, the normal plate for the mobs (UnitIsInteractable)
	local yellow = 0
	EachPlate(function(frame)
		local unit = frame.unit
		if yellow >= 6 or type(unit) ~= "string" or Reaction(unit) ~= 4 then return end
		local okP, isPlayer = pcall(UnitIsPlayer, unit)
		if okP and isPlayer == true then return end
		yellow = yellow + 1
		local okI, answer = pcall(function() return UnitIsInteractable and UnitIsInteractable(unit) end)
		local okT, text = false, nil
		if frame.name then okT, text = pcall(frame.name.GetText, frame.name) end
		ns.Print(("friendly yellow %d: %s, interactable %s, plate %s"):format(yellow, (okT and not issecret(text) and text) or "?",
			okI and (issecret(answer) and "secret" or tostring(answer)) or "error", KindOf(frame) == "neutralNpc" and "name only" or "normal"))
	end)
	if not keysOn then ns.Print("friendly: your friendly plates key is off: name-only NPCs are hidden") end
	local profiler = C_AddOnProfiler
	if profiler and profiler.GetAddOnMetric and Enum.AddOnProfilerMetric then
		local M = Enum.AddOnProfilerMetric
		local function Get(metric) local ok, v = pcall(profiler.GetAddOnMetric, "SpookieUI", metric) return ok and not issecret(v) and type(v) == "number" and v or 0 end
		local okA, all = pcall(profiler.GetApplicationMetric, M.RecentAverageTime)
		ns.Print(("friendly: SpookieUI %.2f ms per frame now (peak %.1f ms, frames over 5 ms: %d), the whole game %.2f ms, %d plates"):format(
			Get(M.RecentAverageTime), Get(M.PeakTime), Get(M.CountTimeOver5Ms), okA and not issecret(all) and type(all) == "number" and all or 0, #(C_NamePlate.GetNamePlates() or {})))
	end
	local A = ns.NameplateAppearance
	if A and A.PassCost then
		local count, total, worst = A.PassCost()
		ns.Print(("friendly: plate passes since /reload %d, %.2f ms each on average, worst %.2f ms"):format(count, count > 0 and total / count or 0, worst))
	end
	-- The plate burst (V / Shift-V in a city): the worst frame of plates handed out and taken back, and the icon sets
	-- the builder made outside those frames (PlateAuras.lua "The builder").
	local B = ns.PlateBus
	if B and B.Cost then
		local cost = B.Cost()
		ns.Print(("friendly: plate bus worst frame %.2f ms for %d plates, last busy frame %.2f ms for %d plates"):format(cost.worst, cost.worstPlates, cost.last, cost.lastPlates))
	end
	-- where that worst frame went, per consumer (ms in it on hand-outs / take-backs), and each one's average per plate
	if B and B.ConsumerCost then
		local parts = {}
		for _, c in ipairs(B.ConsumerCost()) do
			if c.worstAdded + c.worstRemoved + c.added + c.removed > 0 then
				parts[#parts + 1] = ("%s %.2f/%.2f (%.3f, %.3f)"):format(c.name, c.worstAdded, c.worstRemoved, c.added, c.removed)
			end
		end
		ns.Print("friendly: by consumer, worst frame ms added/removed (average ms per plate added, removed): " .. table.concat(parts, ", "))
	end
	if P.BuildStats then
		local s = P.BuildStats()
		local kind, light = P.kinds and P.kinds.friendly, P.kinds and P.kinds.stranger
		local boundLight = 0
		for _ in pairs(light and light.bound or {}) do boundLight = boundLight + 1 end
		ns.Print(("friendly: icon sets %d for your group, %d light ones for strangers (%d on a plate now); %d made by the builder (%d steps in %d frames, worst frame %.2f ms), %d sets of any kind built inside a hand-out, %d plates waiting now"):format(
			kind and #kind.all or 0, light and #light.all or 0, boundLight, s.built, s.steps, s.frames, s.worst, s.inHandOut, s.waiting))
		-- the builder's steps: the worst one, and each kind's average (count) - a group is the engine's ten buttons with
		-- our styling of each, a serve a set bound to a plate
		local steps = {}
		for what, c in pairs(s.cost) do steps[#steps + 1] = ("%s %.2f ms (%d)"):format(what, c.ms, c.count) end
		table.sort(steps)
		ns.Print(("friendly: builder worst step %.2f ms (%s), frames sat out %d, sets dropped %d; steps: %s"):format(
			s.worstStep, tostring(s.worstWhat), s.rested, s.dropped,
			#steps > 0 and table.concat(steps, ", ") or "none yet"))
		-- the light sets' aura slots (AddAuraSlot, accepted in game since 2026-10-19): with strangers on, above 0
		local slots, failed, lastError = F.StrangerSlots()
		ns.Print(("friendly: strangers' slots %d, failures %d%s%s"):format(slots, failed,
			slotsRefused and ", every slot refused: strangers' icons wait for a settings change" or "",
			lastError and (", last error: " .. tostring(lastError)) or ""))
		local fkind = P.kinds and P.kinds.friendly
		if fkind and fkind.lastError then ns.Print("friendly: full sets' last error: " .. tostring(fkind.lastError)) end
	end
end, "friendly plates: where names sit against the plate, and SpookieUI's cost right now")

-- Health in the name works on name-only plates: greyed out while neither kind is shown as a name.
local function NameOnlyAny(settings) return (settings.nameOnlyPlayers or settings.nameOnlyNpcs) and true or false end

-- The guild line's size is the NPC role line's too.
local function SmallLineOn(settings) return (settings.guild or (settings.npcRole and settings.nameOnlyNpcs)) and true or false end

-- The cooldown list is read by the icons above the name and by the Auras page's big buff icon (its "Your ticked
-- cooldowns"): greyed only while neither uses it.
local function ListUsed(settings)
	if settings.icons and settings.iconList then return true end
	local auras = ns.GetDB("plateAuras")
	return type(auras) == "table" and auras.buffs and auras.buffList and true or false
end

ns.modules[MODULE_ID].test = previewTest.test

ns.modules[MODULE_ID].page = {
	preview = { default = "friendly", scenes = SCENES, height = 110 },
	sections = {
		{ title = "Name only", preview = "friendly", rows = {
			{ label = "Show as a name", "nameOnlyPlayers", "nameOnlyNpcs" },
			{ "npcBarOnTarget" },
			{ "clickNames" },
		}, options = {
			{ key = "nameOnlyPlayers", label = "Friendly players", type = "check", tip = "Blizzard's own name-only plates for friendly players, switched on while this is on. Off: Blizzard's own setting." },
			{ key = "nameOnlyNpcs", label = "Friendly and neutral NPCs", type = "check", tip = "Friendly and talkable neutral NPCs show only their name; the bar returns in combat. Mobs you can hunt keep their plate." },
			{ key = "npcBarOnTarget", label = "Keep the NPC's bar on your target", type = "check", dependsOn = "nameOnlyNpcs", tip = "Off: a name-only NPC stays a name when you target it. On: its bar shows while it is your target." },
			{ key = "clickNames", label = "Click a player's name to target", type = "check", dependsOn = "nameOnlyPlayers", tip = "Blizzard's name-only plates cannot be clicked. On: the name's text can, just its letters, so players standing behind stay clickable. Set out of combat; a plate that shows in combat gets it when combat ends." },
		} },
		-- Name and guild line in the same unit and range (font size = text height, 6-24), one row each
		{ title = "Name", preview = "friendly", rows = {
			{ "nameLook" },
			{ "nameFont" },
			{ "nameSize" },
			{ "nameWidth" },
			{ "nameY" },
			{ "raceY" },
			{ "classColor" },
			{ "guild" },
			{ "guildX" },
			{ "npcRole" },
			{ "healthName" },
			{ "healthNameFill" },
			{ "healthNameMissing" },
		}, options = {
			{ key = "nameLook", label = "Restyle the names", type = "check", tip = "Friendly names in the font, size and outline below. Off: Blizzard's own." },
			{ key = "nameFont", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "nameLook",
				tip = "Friendly plates only; enemies keep the Name and level page's. Outline Default is the nameplate font's own soft halo. Sharp: no smoothing, every edge on whole pixels.",
				with = {
					{ key = "nameOutline", label = "Outline", type = "choice", choices = Style.OUTLINES },
					{ key = "nameSharp", label = "Sharp", type = "check" },
				} },
			{ key = "nameSize", label = "Size", type = "slider", min = 6, max = 24, step = 0.5, dependsOn = "nameLook", tip = "The name's text height; the guild line uses the same unit." },
			{ key = "nameWidth", label = "Name width", type = "slider", min = 50, max = 250, step = 5, unit = "%",
				tip = "How wide a name-only name and its guild line may grow, as a share of the bar's width, before they are cut. A shorter name is never cut." },
			{ key = "nameY", label = "Offset Y, NPCs", type = "slider", min = -40, max = 20, step = 1, enabledIf = NameOnlyAny, hint = "no plate is a name only",
				tip = "Moves a name-only name up or down from Blizzard's place; below 0 it comes down toward the character. NPCs and players each have their own: an NPC's name can sit under its quest mark while a player's stays over the head. The guild line and the icons follow it. An NPC whose bar shows (in combat) keeps its name over the bar. Or click a name in the preview.",
				with = {
					{ key = "namePlayerY", label = "Players", type = "slider", min = -40, max = 20, step = 1, enabledIf = NameOnlyAny },
				} },
			{ key = "raceY", label = "Height for your target's race", type = "slider", min = -30, max = 30, step = 1,
				enabledIf = function() return RaceKey("target") ~= nil end, hint = "target a friendly player or NPC",
				tip = "Some races carry their name higher or lower than others (the game's own name point). Target one - a troll man, an orc woman - and move its name here: every player of that race and sex follows. Greyed out: the game does not tell this target's race (NPCs: Forever never does). Right-click resets it.",
				get = function()
					local key = RaceKey("target")
					local own = key and type(db.raceY) == "table" and tonumber(db.raceY[key])
					return own or (key and RACE_Y[key]) or 0
				end,
				set = function(value)
					local key = RaceKey("target")
					if not key then return end
					if type(db.raceY) ~= "table" then db.raceY = {} end
					db.raceY[key] = value
					ns.RefreshModule(MODULE_ID)
				end,
				reset = function()
					local key = RaceKey("target")
					if key and type(db.raceY) == "table" then db.raceY[key] = nil end
					ns.RefreshModule(MODULE_ID)
				end },
			{ key = "classColor", label = "Players' names in class color", type = "check", tip = "Blizzard's class colors on friendly players' names. Off: Blizzard's own setting." },
			{ key = "guild", label = "Guild under the name", type = "check", tip = "<Guild> under a friendly player's name, when the game knows it.",
				with = {
					{ key = "guildSize", label = "Size", type = "slider", min = 6, max = 24, step = 0.5, enabledIf = SmallLineOn,
						tip = "Also the NPC's role line." },
					{ key = "guildColor", label = "Color", type = "color", dependsOn = "guild" },
				} },
			{ key = "guildX", label = "Guild offset X", type = "slider", min = -40, max = 40, step = 1, enabledIf = SmallLineOn,
				tip = "The guild line's place from the name: X to the side, Y up or down (0, 0: just under the name, centred). Also the NPC's role line. Or click the guild line in the preview.",
				with = {
					{ key = "guildY", label = "Y", type = "slider", min = -20, max = 20, step = 1, enabledIf = SmallLineOn },
				} },
			{ key = "npcRole", label = "NPC's role under the name", type = "check", dependsOn = "nameOnlyNpcs",
				tip = "Under a name-only NPC: what it is for - Ammo, Food, Innkeeper, Hunter Trainer, Herbalism Trainer and so on, at most two - from the world map's vendor and trainer data, or a service named in the NPC's own title in the game; never a pet's owner or a title with no service. In the guild line's size and place." },
			{ key = "healthName", label = "Health in the name", type = "check", enabledIf = NameOnlyAny, hint = "no plate is a name only",
				tip = "A name-only plate's name fills with color from the left by the unit's health: at half health half the name is in the Filled color, the rest in the Missing color. A dead unit's name is all Missing.",
				with = {
					{ key = "healthNameGuild", label = "Guild too", type = "check", dependsOn = "healthName", enabledIf = function(settings) return NameOnlyAny(settings) and settings.guild and true or false end,
						hint = "the guild line is off", tip = "The guild line fills the same way: the filled part in the guild line's own Color (Guild under the name), the rest in the Missing color." },
				} },
			{ key = "healthNameFill", label = "Filled", type = "choice", dependsOn = "healthName", enabledIf = NameOnlyAny, hint = "no plate is a name only", choices = {
				{ value = "class", label = "Class" }, { value = "custom", label = "Custom" } },
				tip = "Class: a player's class color; an NPC keeps its name's own color.",
				with = {
					{ key = "healthNameFillColor", label = "", type = "color", dependsOn = "healthName", enabledIf = function(settings) return NameOnlyAny(settings) and settings.healthNameFill == "custom" end },
				} },
			{ key = "healthNameMissing", label = "Missing", type = "color", dependsOn = "healthName", enabledIf = NameOnlyAny, hint = "no plate is a name only", tip = "The part of the name the unit's lost health covers." },
		} },
		{ title = "Icons above the name", preview = "friendly", rows = P.WithOptions({
			{ "icons" },
			{ "iconsGroupOnly" },
			{ label = "Show", "iconCC", "iconDispel", "iconDefensive", "iconList" },
			{ heading = "Layout" },
			{ "iconSize" },
			{ "iconSpacing" },
			{ "iconY" },
		}, P.LookRows("icon"), P.TimeRows("icon", { noSwipe = true })), options = P.WithOptions({
			{ key = "icons", label = "Icons on friendly players", type = "check", tip = "Small icons centered above the name: crowd control on your teammates and the big cooldowns they have up." },
			{ key = "iconsGroupOnly", label = "Only on my group", type = "check", dependsOn = "icons",
				tip = "Icons only over your party and raid. Off: other friendly players get one icon of each kind too - out of combat only while they have one to show (the icons go again when it runs out); in combat every friendly player gets them." },
			{ key = "iconCC", label = "Crowd control", type = "check", dependsOn = "icons", tip = "Stuns, fears, polymorphs and roots on them, as the game sorts them." },
			{ key = "iconDispel", label = "Your group can dispel", type = "check", dependsOn = "icons", tip = "Debuffs someone in your group can remove." },
			{ key = "iconDefensive", label = "Big defensives", type = "check", dependsOn = "icons", tip = "The game's big and external defensives." },
			{ key = "iconList", label = "Ticked cooldowns", type = "check", dependsOn = "icons", tip = "The cooldowns ticked in the list below." },
			{ key = "iconSize", label = "Size", type = "slider", min = 12, max = 64, step = 1, dependsOn = "icons",
				with = {
					{ key = "iconMax", label = "At most", type = "slider", min = 1, max = 6, step = 1, dependsOn = "icons",
						tip = "Per kind; more wrap to a second line." },
				} },
			{ key = "iconSpacing", label = "Spacing", type = "slider", min = 0, max = 20, step = 1, dependsOn = "icons", tip = "Room between two icons." },
			{ key = "iconY", label = "Offset Y", type = "slider", min = -10, max = 30, step = 1, dependsOn = "icons", tip = "Up from the name." },
		}, P.LookOptions("icon", "icons", "Crowd control: ice blue, dispellable: violet, defensives: pink and green, the cooldown list: mint."),
			P.TimeOptions("icon", "icons", "the icons above the name", { noSwipe = true })) },
		P.ChecklistSection({
			title = "Cooldowns to show", preview = "friendly", entries = DATA.buffs, field = "cooldowns", moduleId = MODULE_ID, custom = "cooldownsCustom", want = "buff",
			group = function(entry) return entry.class end, default = CooldownDefault,
			enabledIf = ListUsed, hint = "the list is off",
			tip = "Shown above a friendly player's name while it is up, and in the enemy big buff icon (Auras page). Defensives are on by default, the rest off.",
		}),
	},
}
