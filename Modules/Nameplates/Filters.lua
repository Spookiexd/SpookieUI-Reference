-- Nameplates > Which plates: what gets a nameplate at all.
--
-- Most of it is the game's own: one cvar per kind of unit (nameplateShowEnemies, ...EnemyMinions, ...EnemyPets,
-- ...EnemyGuardians, ...EnemyTotems, ...EnemyMinus, and the friendly set), read and written live, so it holds in
-- combat too and survives lost SavedVariables. Forever's settings window shows only a few of them
-- (Blizzard_SettingsDefinitions_Frame/Nameplates.lua: enemies with minions and minor, friendly players with
-- minions, friendly NPCs), the rest exist in the client all the same (live cvar dump 2026-09-22, all default 0).
-- The engine treats minions as the parent of pets, guardians and totems: those three do nothing while minions
-- are off.
--
-- Critters and companions have no cvar of their own: the game lumps them under minor enemies / friendly NPCs. For
-- those the plate's unit frame is faded to nothing by us when its unit's creature type says so (UnitCreatureType is a plain
-- string in combat). The engine still places the plate, so a click on the empty spot targets the critter.

local _, ns = ...

local MODULE_ID = "nameplateFilter"
local db

local Guard = ns.Guard("nameplate filter")

--------------------------------------------------------------------------------
-- The game's switches
--------------------------------------------------------------------------------

local function CVarOn(cvar)
	local value = GetCVar(cvar)
	return value == "1" or value == 1 or value == true
end

-- A boolean cvar as a checkbox: read from the cvar, written out of combat, right-click puts the game's default back.
local function Switch(cvar, label, tip, parent)
	local spec = {
		label = label, type = "check", tip = tip, gameSetting = true,
		get = function() return CVarOn(cvar) end,
		set = function(value) if not InCombatLockdown() then SetCVar(cvar, value and "1" or "0") end end,
		reset = function()
			local default = GetCVarDefault and GetCVarDefault(cvar)
			if default and not InCombatLockdown() then SetCVar(cvar, default) end
		end,
	}
	if parent then
		spec.enabledIf = function() return CVarOn(parent) end
		spec.hint = "needs minions"
	end
	return spec
end

--------------------------------------------------------------------------------
-- Our own: critters and companions
--------------------------------------------------------------------------------

-- Creature types as the client names them; enUS names, which is what Forever runs.
local CRITTER = { ["Critter"] = true }
local COMPANION = { ["Non-combat Pet"] = true, ["Wild Pet"] = true }

-- Totems.lua's "Only the listed totems get a plate": the plates it hides are this file's (the alpha is set here).
local function TotemsHide()
	local totems = ns.GetDB and ns.GetDB("plateTotems")
	return totems and totems.enabled and totems.hideOthers and true or false
end

-- Whether any plate is to be hidden at all: only then does the plate bus call this file (Task 9).
local function Active()
	if not db then return false end
	if db.hideCritters or db.hideCompanions then return true end
	return TotemsHide()
end

local function ShouldHide(unit)
	if not Active() or not unit or not UnitExists(unit) then return false end
	-- Nameplates > Totems: "Only the listed totems get a plate" (Totems.lua tells, by NPC, name or creature type; the
	-- alpha stays this file's)
	if ns.PlateTotems and ns.PlateTotems.Hides and ns.PlateTotems.Hides(unit) then return true end
	local kind = UnitCreatureType(unit)
	-- A secret creature type (in combat, rulebook 6) cannot be a table key: not known, so the plate shows.
	if issecretvalue and issecretvalue(kind) then return false end
	if type(kind) ~= "string" then return false end
	if db.hideCritters and CRITTER[kind] then return true end
	if db.hideCompanions and COMPANION[kind] then return true end
	return false
end

-- Every plate's look is set from its unit each time, with nothing remembered: alpha 0 for a critter or companion,
-- 1 for anything else. Blizzard never shows, hides or fades a plate's unit frame itself (Blizzard_NamePlates), so a
-- frame we Hide()d stayed hidden for every later unit the pool handed it to once our memory of it was lost: elite
-- mobs without plates, a target's plate showing a moment and going (0.87.13-0.87.20, reports 2026-10-10). An alpha
-- set again on every hand-out cannot leak like that. The engine still places the plate: a click there targets it.
local function ApplyFrame(frame)
	if not frame or frame:IsForbidden() then return end
	local unit = frame.unit
	local hide = unit and ShouldHide(unit) or false
	frame:SetAlpha(hide and 0 or 1)
	-- A frame hidden by an older SpookieUI before this /reload comes back too.
	if not hide and not frame:IsShown() and unit then frame:Show() end
end

local function ApplyAll()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		if plate and not plate:IsForbidden() and plate.UnitFrame then ApplyFrame(plate.UnitFrame) end
	end
end
-- Every plate asked again: Totems.lua calls this when its "only the listed ones" changes (the bus follows it too).
local GuardedApplyAll = Guard(ApplyAll)
ns.NameplateFilter = { ApplyAll = function()
	ns.PlateBus.Update()
	GuardedApplyAll()
end }

-- A plate handed out: the plate bus (PlateBus.lua) calls this from the driver's own event (NamePlateDriverMixin:OnEvent
-- -> OnNamePlateAdded -> SetUnit, the only path), not a hooksecurefunc on NamePlateUnitFrameMixin.OnUnitSet (until
-- 0.87.12; on build 70291 such a hook made Blizzard's own call find nil, rulebook "hooksecurefunc on a Blizzard
-- manager"), and only while something is to be hidden. A plate taken back gets alpha 1 again: a frame faded here goes
-- back to Blizzard's pool visible, so with the feature turned off later (the bus no longer calls this file) the next
-- unit it is handed to still shows (run.lua "nameplate filter recycling").
ns.PlateBus.Add(MODULE_ID, {
	order = 10,
	Active = Active,
	Added = ApplyFrame,
	Removed = function(frame, unit)
		-- a plate the bus never saw handed out (nil frame): the plate's own frame, while Blizzard still has it on it
		if not frame and C_NamePlate.GetNamePlateForUnit then
			local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
			frame = ok and type(plate) == "table" and not plate:IsForbidden() and plate.UnitFrame or nil
		end
		if frame and not frame:IsForbidden() then frame:SetAlpha(1) end
	end,
})

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	ns.PlateBus.Update()
	GuardedApplyAll() -- turned off: every plate on screen visible again
end

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Which plates",
	passive = true, -- no neutral needed (the setup's Off): the game's own nameplate settings, written only when you change a row
	defaults = { hideCritters = false, hideCompanions = false },
	OnEnable = Refresh,
	Refresh = Refresh,
})

--------------------------------------------------------------------------------
-- Test mode (menu v3, plan 2026-10-19 Task 10): a strip drawn only while the page's stand-ins run (testOnly), one
-- still plate of every kind side by side, its kind under it in 11 muted. A kind the rows hide now sits at 0.3 with
-- "Hidden" in faint over its caption, redrawn in place as the rows change. Which rows hide which kind: the game's
-- switches as they stand (minions are the parent of pets and totems; critters count as minor enemies, companions as
-- friendly NPCs, as above) and ours.
--------------------------------------------------------------------------------

local ENEMY_PLAYER = { Horde = { name = "Aldric", class = "PALADIN" }, Alliance = { name = "Grushnak", class = "WARRIOR" } } -- by your faction
local FRIEND = { Horde = { name = "Zanjin", class = "SHAMAN" }, Alliance = { name = "Elowen", class = "MAGE" } }
local KINDS = {
	{ kind = "enemyNpc", caption = "Enemy NPC", name = "Kolkar Stormer", level = 14, reaction = "HOSTILE",
		hidden = function() return not CVarOn("nameplateShowEnemies") end },
	{ kind = "enemyPlayer", caption = "Enemy player", player = ENEMY_PLAYER, level = 21, reaction = "HOSTILE",
		hidden = function() return not CVarOn("nameplateShowEnemies") end },
	{ kind = "enemyPet", caption = "Enemy pet", name = "Wolf", level = 19, reaction = "HOSTILE",
		hidden = function() return not (CVarOn("nameplateShowEnemies") and CVarOn("nameplateShowEnemyMinions") and CVarOn("nameplateShowEnemyPets")) end },
	{ kind = "totem", caption = "Totem", name = "Searing Totem", level = 20, reaction = "HOSTILE",
		hidden = function() return not (CVarOn("nameplateShowEnemies") and CVarOn("nameplateShowEnemyMinions") and CVarOn("nameplateShowEnemyTotems")) end },
	{ kind = "friendlyPlayer", caption = "Friendly player", player = FRIEND, level = 20,
		hidden = function() return not CVarOn("nameplateShowFriendlyPlayers") end },
	{ kind = "friendlyNpc", caption = "Friendly NPC", name = "Guard", level = 55, reaction = "FRIENDLY",
		hidden = function() return not CVarOn("nameplateShowFriendlyNpcs") end },
	{ kind = "critter", caption = "Critter", name = "Rabbit", level = 1, reaction = "NEUTRAL",
		hidden = function(settings) return settings.hideCritters or not CVarOn("nameplateShowEnemyMinus") end },
	{ kind = "companion", caption = "Companion", name = "Mechanical Squirrel", level = 1, reaction = "FRIENDLY",
		hidden = function(settings) return settings.hideCompanions or not CVarOn("nameplateShowFriendlyNpcs") end },
}

local previewFrame -- the strip's scene frame, once built
-- (Latent, left as is in menu v3 Task 18: the last frame built wins; Panel builds it once, so in game it is the window's.)
local testing = false

local SCENES = {
	kinds = {
		Build = function(frame)
			local S = ns.CastTimerStyles
			previewFrame = frame
			frame.plates, frame.captions, frame.hidden = {}, {}, {}
			for index, spec in ipairs(KINDS) do
				frame.plates[index] = S.NewScenePlate(frame)
				frame.captions[index] = S.Caption(frame)
				frame.captions[index]:SetText(spec.caption)
				local hidden = ns.Style.Text(frame, 11, "faint")
				hidden:SetPoint("BOTTOM", frame.captions[index], "TOP", 0, 1)
				hidden:SetText("Hidden")
				frame.hidden[index] = hidden
			end
		end,
		Update = function(frame)
			local S = ns.CastTimerStyles
			local settings = ns.GetDB(MODULE_ID) or {}
			local mine = UnitFactionGroup("player") == "Alliance" and "Alliance" or "Horde"
			local far = ns.PlateMetrics.Get().scales.far
			local columns = {}
			for index, spec in ipairs(KINDS) do
				local plate = frame.plates[index]
				local name, healthColor = spec.name, S[spec.reaction or "FRIENDLY"]
				if spec.player then
					local who = spec.player[mine]
					name, healthColor = who.name, S.ClassColorTable(who.class)
				end
				local hide = spec.hidden(settings) and true or false
				plate:Set({ name = name, nameColor = spec.reaction == "HOSTILE" and { 1, 0.13, 0.13 } or { 1, 1, 1 }, healthColor = healthColor,
					level = spec.level, health = 1, alpha = hide and 0.3 or 1 })
				frame.hidden[index]:SetShown(hide)
				columns[index] = { caption = frame.captions[index], plates = { { plate = plate, scale = far } } }
			end
			S.Arrange(frame, columns)
		end,
	},
}

local MODULE_TEST = {
	Start = function() testing = true end,
	Stop = function() testing = false end,
	Shown = function() return testing and previewFrame ~= nil and previewFrame:IsVisible() or false end,
}
ns.modules[MODULE_ID].test = MODULE_TEST

-- Test seam (read only): the strip's plates, { { kind = "critter", frame = its holder (the alpha) }, ... } in strip
-- order; empty before the strip was first drawn.
function ns.NameplateFilter.PreviewPlates()
	local list = {}
	if not (previewFrame and previewFrame.plates) then return list end
	for index, spec in ipairs(KINDS) do list[index] = { kind = spec.kind, frame = previewFrame.plates[index].holder } end
	return list
end

ns.modules[MODULE_ID].page = {
	noReset = true, -- the switches are the game's own; a right-click on a row puts that one back
	preview = { testOnly = true, height = 110, default = "kinds", scenes = SCENES },
	sections = {
		{ title = "Enemies", options = {
			Switch("nameplateShowEnemies", "Players and NPCs", "The game's own switch (the V key)."),
			Switch("nameplateShowEnemyMinus", "Minor enemies", "Units weaker than normal, which the game marks as minor."),
			Switch("nameplateShowEnemyMinions", "Minions", "Anything summoned by an enemy. Pets, guardians and totems each need this on."),
			Switch("nameplateShowEnemyPets", "Pets", "Hunter and warlock pets.", "nameplateShowEnemyMinions"),
			Switch("nameplateShowEnemyGuardians", "Guardians", "Summons that fight on their own, such as a warlock's Infernal or an engineer's dragonling.", "nameplateShowEnemyMinions"),
			Switch("nameplateShowEnemyTotems", "Totems", nil, "nameplateShowEnemyMinions"),
		} },
		{ title = "Friendly", side = true, options = {
			Switch("nameplateShowFriendlyPlayers", "Players", "The game's own switch (Shift-V)."),
			Switch("nameplateShowFriendlyNpcs", "NPCs", "Vendors, guards, quest givers, companions."),
			Switch("nameplateShowFriendlyPlayerMinions", "Minions", "Anything summoned by a friendly player. Pets, guardians and totems each need this on."),
			Switch("nameplateShowFriendlyPlayerPets", "Pets", nil, "nameplateShowFriendlyPlayerMinions"),
			Switch("nameplateShowFriendlyPlayerGuardians", "Guardians", nil, "nameplateShowFriendlyPlayerMinions"),
			Switch("nameplateShowFriendlyPlayerTotems", "Totems", nil, "nameplateShowFriendlyPlayerMinions"),
		} },
		{ title = "Everyone", options = {
			Switch("nameplateShowAll", "Always show nameplates", "Off: plates appear only in combat or for your target."),
			Switch("nameplateShowOffscreen", "Show offscreen nameplates", "Plates for units outside the view are clamped to the screen's edge."),
		} },
		{ title = "Hidden by SpookieUI", side = true, options = {
			{ key = "hideCritters", label = "Critters", type = "check", tip = "Rabbits, squirrels, cockroaches: units of the Critter type get no plate, whatever the game's switches say. The spot still targets them when clicked." },
			{ key = "hideCompanions", label = "Companions", type = "check", tip = "Vanity pets and wild battle pets get no plate. The spot still targets them when clicked." },
		} },
	},
}
