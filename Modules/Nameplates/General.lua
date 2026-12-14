-- Options page "Nameplates > General": Blizzard's own nameplate cast bar settings, surfaced in our panel.
--
-- Nothing here is saved by SpookieUI. The five checks read and write Blizzard's cast bar display bitfield, so they
-- always agree with Blizzard's Options > Nameplates and survive lost SavedVariables.

local _, ns = ...

local B = {}
ns.BlizzardCastBar = B

local MODULE_ID = "nameplatesGeneral"

-- Blizzard's nameplate bitfield cvars (Blizzard_NamePlateConstants.lua, live cvars 2026-09-22): the cast bar's
-- display flags, what the health bar writes on itself (nameplateInfoDisplay: Enum.NamePlateInfoDisplay), and which
-- plates stack instead of overlapping (nameplateStackingTypes: Enum.NamePlateStackType).
local FIELDS = {
	cast = { cvar = function() return NamePlateConstants and NamePlateConstants.CAST_BAR_DISPLAY_CVAR end, enum = "NamePlateCastBarDisplay" },
	info = { cvar = function() return NamePlateConstants and NamePlateConstants.INFO_DISPLAY_CVAR or "nameplateInfoDisplay" end, enum = "NamePlateInfoDisplay" },
	stack = { cvar = function() return "nameplateStackingTypes" end, enum = "NamePlateStackType" },
}

local function Target(flag, field)
	local spec = FIELDS[field or "cast"]
	local cvar = spec.cvar()
	local index = Enum[spec.enum] and Enum[spec.enum][flag]
	if cvar and index then return cvar, index end
end

-- Answers kept for the rest of the frame (0.80.0 audit, Low: ApplyPlate asked 4 times per plate, each a pcall into the
-- cvar): a burst of plates reads each flag once, and the next frame reads afresh. They were kept until a CVAR_UPDATE,
-- listened to with every plate feature off; now nothing is registered (plan 2026-10-12 Task 29).
-- cache[field][flag] = true or false
local cache = { cast = {}, info = {}, stack = {} }
local held = false -- a clear is queued for the next frame
local function ClearCache()
	held = false
	for _, answers in pairs(cache) do
		for flag in pairs(answers) do answers[flag] = nil end
	end
end

-- flag: a key of the field's enum, e.g. "SpellTarget" of the cast bar field (the default), "CurrentHealthPercent"
-- of "info", "Enemy" of "stack".
function B.Get(flag, field)
	field = field or "cast"
	local answers = cache[field]
	local known = answers and answers[flag]
	if known ~= nil then return known end
	local cvar, index = Target(flag, field)
	if not cvar then return false end
	-- The cvar itself is the fresh value; Blizzard's callback registry (what the nameplates read) is the fallback.
	local ok, value
	if GetCVarBitfield then ok, value = pcall(GetCVarBitfield, cvar, index) end
	if not ok and CVarCallbackRegistry then
		ok, value = pcall(CVarCallbackRegistry.GetCVarBitfieldIndex, CVarCallbackRegistry, cvar, index)
	end
	local answer = ok and value and true or false
	if answers then
		answers[flag] = answer
		if not held then
			held = true
			C_Timer.After(0, ClearCache)
		end
	end
	return answer
end

function B.Set(flag, value, field)
	if InCombatLockdown() then
		ns.Print("Blizzard's nameplate settings cannot be changed in combat.")
		return false
	end
	local cvar, index = Target(flag, field)
	local written = cvar and SetCVarBitfield and pcall(SetCVarBitfield, cvar, index, value and true or false)
	ClearCache() -- read the cvar afresh, whether or not the write went through
	if not written then
		ns.Print("that setting could not be changed from here. It is under Options > Gameplay > Nameplates.")
		return false
	end
	ns.TestMode.Restyle()
	ns.RefreshModule("castTimer") -- its one-line spell text follows the target name setting
	return true
end

local function Flag(flag, label, field, tip)
	return {
		label = label, type = "check", tip = tip, gameSetting = true,
		get = function() return B.Get(flag, field) end,
		set = function(value) B.Set(flag, value, field) end,
	}
end

-- A number cvar as a slider: read from the cvar, written out of combat.
local function Number(cvar, label, min, max, step, tip)
	return {
		label = label, type = "slider", min = min, max = max, step = step, tip = tip, gameSetting = true,
		get = function() return tonumber(GetCVar(cvar)) or min end,
		set = function(value) if not InCombatLockdown() then SetCVar(cvar, tostring(value)) end end,
		-- right-click: the game's own default for the cvar (0.14.74)
		reset = function()
			local default = GetCVarDefault and GetCVarDefault(cvar)
			if default and not InCombatLockdown() then SetCVar(cvar, default) end
		end,
	}
end

-- A distance cvar the game counts backwards from nameplateMaxDistance, shown and set as yards from you.
local function MaxDistance()
	return tonumber(GetCVar("nameplateMaxDistance")) or 45
end

local FROM_CVARS = { "nameplateMinScaleDistance", "nameplateMinAlphaDistance" }
local function MaxDistanceRow(label, min, max, tip)
	local row = Number("nameplateMaxDistance", label, min, max, 1, tip)
	local function Keep(write)
		if InCombatLockdown() then return end
		local yards, old = {}, MaxDistance()
		for i, cvar in ipairs(FROM_CVARS) do yards[i] = math.max(0, old - (tonumber(GetCVar(cvar)) or 10)) end
		write()
		local new = MaxDistance()
		for i, cvar in ipairs(FROM_CVARS) do SetCVar(cvar, tostring(math.max(0, new - math.min(yards[i], new)))) end
	end
	row.set = function(value) Keep(function() SetCVar("nameplateMaxDistance", tostring(value)) end) end
	row.reset = function()
		local default = GetCVarDefault and GetCVarDefault("nameplateMaxDistance")
		if default then Keep(function() SetCVar("nameplateMaxDistance", default) end) end
	end
	return row
end

local function FromMax(cvar, label, tip)
	return {
		label = label, type = "slider", min = 5, max = 60, step = 1, tip = tip, gameSetting = true,
		get = function() return math.max(5, math.min(MaxDistance(), math.floor(MaxDistance() - (tonumber(GetCVar(cvar)) or 10) + 0.5))) end,
		set = function(value) if not InCombatLockdown() then SetCVar(cvar, tostring(math.max(0, MaxDistance() - math.min(value, MaxDistance())))) end end,
		reset = function()
			local default = GetCVarDefault and GetCVarDefault(cvar)
			if default and not InCombatLockdown() then SetCVar(cvar, default) end
		end,
	}
end

-- A setting of the Appearance module offered on this page: read and written in its table, refreshed there.
local function AppearanceDB()
	return ns.GetDB("nameplateAppearance") or {}
end

local function Appearance(key, spec)
	-- Its default while that module has no settings yet (a slider must never be handed nil: UI/Widgets.lua Slider).
	spec.get = function()
		local value = AppearanceDB()[key]
		if value == nil then
			local def = ns.modules.nameplateAppearance
			value = def and def.defaults and def.defaults[key]
		end
		return value
	end
	spec.set = function(value)
		local db = ns.GetDB("nameplateAppearance")
		if not db then return end
		db[key] = value
		ns.RefreshModule("nameplateAppearance")
	end
	spec.reset = function()
		ns.ResetOption("nameplateAppearance", key)
		ns.RefreshModule("nameplateAppearance")
	end
	return spec
end

-- The emblem is drawn by the Health bar page's pass (Appearance.lua Decoration): its rows grey while that page is off.
local function StyleOn() return AppearanceDB().enabled and true or false end
local function FactionOn() return StyleOn() and AppearanceDB().factionIcon ~= "off" end

-- A distance slider counted in yards.
local function Yards(row)
	row.unit = " yd"
	return row
end

-- The spacing sliders only matter while some plates stack.
local function Stacked(row)
	row.enabledIf = function() return B.Get("Enemy", "stack") or B.Get("Friendly", "stack") end
	row.hint = "no plates stack"
	return row
end

local previewHost, previewBar

--------------------------------------------------------------------------------
-- Preview scenes (UI/Panel.lua): what the row under the pointer changes, drawn with still Blizzard plates
-- (CastTimerStyles.NewScenePlate). The default is the looping sample cast.
--------------------------------------------------------------------------------

-- Every size, scale, opacity and gap in these scenes comes from the plate metrics (CastTimerStyles: PlateMetrics and
-- Arrange): the plates are drawn as large as the game draws them, and a scene that cannot fit at true size is shrunk
-- as a whole with a note saying so.

-- Sample players: an enemy of the other faction, a friend of your own.
local ENEMY_PLAYER = { Alliance = { name = "Aldric", class = "PALADIN" }, Horde = { name = "Grushnak", class = "WARRIOR" } }
local FRIENDLY_PLAYER = { Horde = { name = "Zanjin", class = "SHAMAN" }, Alliance = { name = "Elowen", class = "MAGE" } }
local GUARDS = { Horde = { "Orgrimmar Grunt", "Razor Hill Grunt" }, Alliance = { "Stormwind Guard", "Goldshire Guard" } }
local HOSTILE_NAME = { 1, 0.13, 0.13 }

local function Factions()
	local mine = UnitFactionGroup("player")
	if mine ~= "Alliance" then mine = "Horde" end
	return mine, mine == "Horde" and "Alliance" or "Horde"
end

local function Metrics() return ns.PlateMetrics.Get() end

-- count plates, and a caption for each of `captions` (one per column).
local function Plates(frame, count, captions)
	local S = ns.CastTimerStyles
	frame.plates, frame.captions = {}, {}
	for index = 1, count do frame.plates[index] = S.NewScenePlate(frame) end
	for index, text in ipairs(captions) do
		frame.captions[index] = S.Caption(frame)
		frame.captions[index]:SetText(text)
	end
end

-- One plate per column: { scale, room = decoration info for NameplateAppearance.PreviewRoom }.
local function Row(frame, specs)
	local A = ns.NameplateAppearance
	local columns = {}
	for index, spec in ipairs(specs) do
		local left, right = 0, 0
		if A and A.PreviewRoom and spec.room then left, right = A.PreviewRoom(spec.room) end
		columns[index] = { caption = frame.captions[index], plates = { { plate = frame.plates[index], scale = spec.scale, left = left, right = right } } }
	end
	return ns.CastTimerStyles.Arrange(frame, columns)
end

local SCENES = {}

-- "Faction on players": an enemy player of the other faction, and a friendly one, each with the emblem the settings
-- give it (the friend's only with "..."). Players close by: the near scale.
SCENES.faction = {
	Build = function(frame) Plates(frame, 2, { "Enemy player", "Friendly player" }) end,
	Update = function(frame)
		local S, A = ns.CastTimerStyles, ns.NameplateAppearance
		local mine, theirs = Factions()
		local level = UnitLevel("player") or 20
		local enemy, friend = ENEMY_PLAYER[theirs], FRIENDLY_PLAYER[mine]
		local enemyInfo = { player = true, faction = theirs, hostile = true }
		local friendInfo = { player = true, faction = mine, hostile = false }
		frame.plates[1]:Set({ name = enemy.name, nameColor = HOSTILE_NAME, healthColor = S.ClassColorTable(enemy.class), level = level + 1, health = 0.85 })
		frame.plates[2]:Set({ name = friend.name, nameColor = { 1, 1, 1 }, healthColor = S.ClassColorTable(friend.class), level = level, health = 1 })
		if A then
			A.DecoratePreview(frame.plates[1].frame, enemyInfo)
			A.DecoratePreview(frame.plates[2].frame, friendInfo)
		end
		local near = Metrics().scales.near
		Row(frame, { { scale = near, room = enemyInfo }, { scale = near, room = friendInfo } })
	end,
}

-- "Scale": your target beside a plate at the far-away scale.
SCENES.scale = {
	Build = function(frame) Plates(frame, 2, { "Your target", "Far away" }) end,
	Update = function(frame)
		local A = ns.NameplateAppearance
		local scales = Metrics().scales
		frame.plates[1]:Set({ name = "Kolkar Stormer", level = 14, health = 0.7, target = true })
		frame.plates[2]:Set({ name = "Kolkar Wrangler", level = 15, health = 1, target = false })
		if A then
			A.ArrowsPreview(frame.plates[1].frame, true)
			A.ArrowsPreview(frame.plates[2].frame, false)
		end
		Row(frame, { { scale = scales.target, room = { target = true } }, { scale = scales.far } })
	end,
}

-- "Fade": your target, a far plate and a near one behind something, each at the scale and opacity the game gives it.
SCENES.fade = {
	Build = function(frame) Plates(frame, 3, { "Your target", "Far away", "Behind something" }) end,
	Update = function(frame)
		local A = ns.NameplateAppearance
		local m = Metrics()
		frame.plates[1]:Set({ name = "Kolkar Stormer", level = 14, health = 0.7, target = true, alpha = m.alphas.target })
		frame.plates[2]:Set({ name = "Kolkar Wrangler", level = 15, health = 1, alpha = m.alphas.far })
		frame.plates[3]:Set({ name = "Kolkar Scout", level = 13, health = 1, alpha = m.alphas.occluded })
		if A then A.ArrowsPreview(frame.plates[1].frame, true) end
		Row(frame, { { scale = m.scales.target, room = { target = true } }, { scale = m.scales.far }, { scale = m.scales.near } })
	end,
}

-- "Stacking": two enemies and two friends standing close together, drawn over one another or pushed apart, by the
-- rule and the numbers of the plate metrics (CastTimerStyles.lua, "Plate metrics": M.StackReach, M.StackStep).
-- Where the sample units stand is the scene's choice, not the game's: a little apart sideways (SAMPLE_SIDEWAYS of the
-- bars' width) and almost level (SAMPLE_RISE of the health bar's height), as units in a group do.
local SAMPLE_SIDEWAYS, SAMPLE_RISE = 0.15, 0.3

SCENES.stacking = {
	Build = function(frame) Plates(frame, 4, { "", "" }) end,
	Update = function(frame)
		local S, PM = ns.CastTimerStyles, ns.PlateMetrics
		local mine = Factions()
		local m = PM.Get()
		local far = m.scales.far
		local plates = frame.plates
		plates[1]:Set({ name = "Razormane Hunter", level = 12, health = 0.6 })
		plates[2]:Set({ name = "Razormane Scout", level = 11, health = 1 })
		plates[3]:Set({ name = GUARDS[mine][1], level = 20, health = 1, healthColor = S.FRIENDLY })
		plates[4]:Set({ name = GUARDS[mine][2], level = 20, health = 1, healthColor = S.FRIENDLY })

		local stacked = { B.Get("Enemy", "stack"), B.Get("Friendly", "stack") }
		frame.captions[1]:SetText(stacked[1] and "Enemies stacked" or "Enemies overlapping")
		frame.captions[2]:SetText(stacked[2] and "Friendly stacked" or "Friendly overlapping")
		-- In plate units at scale 1 (Arrange scales them): the sideways step between the units, and the rise the
		-- engine gives the second plate when the pair stacks.
		local sideways = SAMPLE_SIDEWAYS * m.content * far
		local columns = {}
		for group = 1, 2 do
			local lifts = stacked[group] and sideways < PM.StackReach(m, far)
			local rise = lifts and PM.StackStep(m, far) or SAMPLE_RISE * m.health * far
			columns[group] = { caption = frame.captions[group], plates = {
				{ plate = plates[group * 2 - 1], scale = far, dx = -sideways / 2, dy = 0 },
				{ plate = plates[group * 2], scale = far, dx = sideways / 2, dy = rise },
			} }
		end
		local targets = S.Arrange(frame, columns, true)
		-- A switch between overlapping and stacked glides the plates to their places (280 ms); a spacing slider
		-- moves them with the thumb.
		local key = tostring(stacked[1]) .. tostring(stacked[2])
		local glide = frame.stackKey ~= nil and frame.stackKey ~= key and frame:IsVisible()
		frame.stackKey = key
		if not glide then
			ns.Motion.Stop(frame, "stack")
			for index, plate in ipairs(plates) do plate:Place(targets[index][1], targets[index][2]) end
			return
		end
		local from = {}
		for index, plate in ipairs(plates) do from[index] = { plate.x or targets[index][1], plate.y or targets[index][2] } end
		ns.Motion.Run(frame, "stack", 0.28, 0, function(p)
			for index, plate in ipairs(plates) do
				plate:Place(from[index][1] + (targets[index][1] - from[index][1]) * p, from[index][2] + (targets[index][2] - from[index][2]) * p)
			end
		end, nil, ns.Motion.EaseOut)
	end,
}

-- "Blizzard's cast bar": the sample cast, looping while it shows.
SCENES.cast = {
	Build = function(frame) previewHost, previewBar = ns.CastTimerStyles.BuildPlate(frame) end,
	Update = function() ns.CastTimerStyles.RescalePreviews() end, -- the far-away scale may have changed
	OnShow = function() ns.TestMode.AddPreview(previewHost, previewBar) end,
	OnHide = function() ns.TestMode.RemovePreview(previewHost) end,
}

-- Test mode's scene (menu v3, plan 2026-10-19 Task 10; UI/Panel.lua holds it while the page's stand-ins run): stand-in
-- plates around you - an enemy, a friend, an elite and a caster whose Shadow Bolt loops every 2 s (a 1.3 s cast and
-- TestMode's 0.7 s rest, on its one ticker), each as the settings draw it. The world's sample casts are T.test's.
local TEST_PLATES = {
	{ caption = "Enemy", name = "Defias Thug", level = 16 },
	{ caption = "Friend", name = "Brokk", level = 30, class = "WARRIOR" },
	{ caption = "Elite", name = "Defias Overseer", level = 20, classification = "elite" },
	{ caption = "Caster", name = "Defias Evoker", level = 18 },
}
local SHADOW_BOLT = "Interface\\Icons\\Spell_Shadow_ShadowBolt"
local testFrame -- the test scene's frame, once built
-- (Latent, left as is in menu v3 Task 18: the LAST frame built wins. Panel builds a module's scene once, so in game it is
-- the window's; a second Build on another frame - only the harness does that - would take OnShow / Shown over.)

SCENES.test = {
	Build = function(frame)
		testFrame = frame
		local captions = {}
		for index, spec in ipairs(TEST_PLATES) do captions[index] = spec.caption end
		Plates(frame, #TEST_PLATES, captions)
		local caster = frame.plates[#TEST_PLATES].frame
		pcall(caster.CastBarsContainer.Show, caster.CastBarsContainer)
		frame.castBar = ns.TestMode.AdoptCastBar(caster.CastBarsContainer.castBar, "Shadow Bolt")
		if frame.castBar then pcall(frame.castBar.Icon.SetTexture, frame.castBar.Icon, SHADOW_BOLT) end
		-- a layout pass of the plate hides its cast bar (CastTimerStyles Plate:Relayout): back while it is mid-cast
		ns.CastTimerStyles.previews[#ns.CastTimerStyles.previews + 1] = function()
			if not frame:IsVisible() then return end
			pcall(caster.CastBarsContainer.Show, caster.CastBarsContainer)
			ns.TestMode.Reshow(caster)
		end
	end,
	Update = function(frame)
		local S, A = ns.CastTimerStyles, ns.NameplateAppearance
		local mine = Factions()
		local near = Metrics().scales.near
		local specs = {}
		for index, spec in ipairs(TEST_PLATES) do
			local plate = frame.plates[index]
			local info = { classification = spec.classification }
			if spec.class then
				info = { player = true, faction = mine, hostile = false }
				plate:Set({ name = spec.name, nameColor = { 1, 1, 1 }, healthColor = S.ClassColorTable(spec.class), level = spec.level, health = 1 })
			else
				plate:Set({ name = spec.name, nameColor = { 1, 1, 1 }, healthColor = S.HOSTILE, level = spec.level, health = 1 })
			end
			if A then A.DecoratePreview(plate.frame, info) end
			specs[index] = { scale = near, room = info }
		end
		Row(frame, specs)
	end,
	OnShow = function()
		if testFrame and testFrame.castBar then
			ns.TestMode.AddPreview(testFrame.plates[#TEST_PLATES].frame, testFrame.castBar, nil, { length = 1.3, icon = SHADOW_BOLT })
		end
	end,
	OnHide = function()
		if testFrame then ns.TestMode.RemovePreview(testFrame.plates[#TEST_PLATES].frame) end
	end,
}

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "General",
	passive = true, -- no neutral needed (the setup's Off): the page writes the game's own nameplate settings when you change a row; nothing by itself
	defaults = {},
})

-- Test mode on this page (Data/Menu.lua TEST): T.test's sample casts on the plates in sight (TestMode.lua gives it as
-- this module's test), and this one: the preview held on its test scene (Panel does the holding; this test is how the
-- page asks for it and tells whether it shows).
local testing = false
ns.modules[MODULE_ID].tests = {
	scene = {
		Start = function() testing = true end,
		Stop = function() testing = false end,
		Shown = function() return testing and testFrame ~= nil and testFrame:IsVisible() or false end,
	},
}

ns.modules[MODULE_ID].page = {
	noReset = true,
	-- Opens on still plates (your target and a far one); the looping sample cast runs only for the cast bar section
	-- (the user, 2026-09-28: no spamming cast where the page is not about casts).
	-- Taller than the standard strip: two stacked plates at true size need it (the Stacking scene; any scene that
	-- still does not fit is shrunk as a whole and says so). Its "test" scene is Test mode's (above).
	preview = { default = "scale", scenes = SCENES, height = 120 },
	sections = {
		{ title = "Scale", preview = "scale", options = {
			Yards(MaxDistanceRow("Show within", 10, 60, "How far away plates are shown. The game may cap it lower. Small from and Faded from count yards from you, so they keep their places.")),
			Number("nameplateSelectedScale", "Target size", 0.5, 1.6, 0.05, "How large the plate you have targeted is drawn, relative to the others."),
			Number("nameplateMinScale", "Far size", 0.5, 1, 0.05, "Plates at the Small from distance and beyond are drawn at this scale; closer ones shrink toward it from full size."),
			Yards(FromMax("nameplateMinScaleDistance", "Small from", "Yards from you at which a plate reaches the Far size.")),
		} },
		{ title = "Fade", side = true, preview = "fade", options = {
			Number("nameplateSelectedAlpha", "Target opacity", 0.5, 1, 0.05, "How opaque the plate you have targeted is drawn."),
			Number("nameplateMinAlpha", "Far opacity", 0.2, 1, 0.05, "Plates at the Faded from distance and beyond fade to this. 1 is no fade; the game's default 0.6 makes distant plates look gray."),
			Yards(FromMax("nameplateMinAlphaDistance", "Faded from", "Yards from you at which a plate reaches the Far opacity.")),
			Number("nameplateOccludedAlphaMult", "Behind things", 0.1, 1, 0.05, "Opacity of a plate whose unit is behind something."),
		} },
		-- The faction emblem is drawn by the Appearance module (its settings live there) while its Health bar page is on;
		-- it is offered here, greyed while that page is off.
		{ title = "Faction on players", preview = "faction", options = {
			Appearance("factionIcon", { label = "Show on", type = "choice", enabledIf = StyleOn, hint = "Health bar page is off",
				tip = "A Horde or Alliance emblem left of a player's health bar. Blizzard's own crisp art.", choices = {
				{ value = "off", label = "Off" }, { value = "enemies", label = "Enemy players" }, { value = "all", label = "All players" } } }),
			Appearance("factionStyle", { label = "Style", type = "choice", enabledIf = FactionOn, hint = "off", tip = "Crest: the character-creation emblems. Badge: the small round faction badges. Banner: the PvP flags. Symbol: the flat emblems. A style this client lacks falls back to the next.", choices = {
				{ value = "crest", label = "Crest" }, { value = "badge", label = "Badge" }, { value = "banner", label = "Banner" }, { value = "symbol", label = "Symbol" } } }),
			Appearance("factionSize", { label = "Size", type = "slider", min = 10, max = 48, step = 1, enabledIf = FactionOn, hint = "off" }),
		} },
		{ title = "Stacking", side = true, preview = "stacking", options = {
			{ label = "Stack plates", type = "choice", tip = "Stacked plates are pushed apart instead of drawn over one another.", choices = {
				{ value = "none", label = "None" }, { value = "enemy", label = "Enemy" }, { value = "friendly", label = "Friendly" }, { value = "both", label = "Both" } },
				get = function()
					local enemy, friendly = B.Get("Enemy", "stack"), B.Get("Friendly", "stack")
					return enemy and friendly and "both" or enemy and "enemy" or friendly and "friendly" or "none"
				end,
				set = function(value)
					B.Set("Enemy", value == "enemy" or value == "both", "stack")
					B.Set("Friendly", value == "friendly" or value == "both", "stack")
				end,
				reset = function() B.Set("Enemy", false, "stack") B.Set("Friendly", false, "stack") end }, -- the game's default: no stacking
			Stacked(Number("nameplateOverlapH", "Horizontal spacing", 0.3, 1.5, 0.05, "How far apart sideways two plates may be and still stack, as a share of the plate's width: lower lets plates that are side by side stay level.")),
			Stacked(Number("nameplateOverlapV", "Vertical spacing", 0.3, 2, 0.05, "How far apart stacked plates are pushed, as a share of the plate's height: 1 is edge to edge.")),
		} },
		-- Row labels (options v3 LK): "Show" and "Highlight" once, the checks after them in shared columns.
		{ title = "Blizzard's cast bar", preview = "cast", rows = {
			{ label = "Show", "Spell name", "Spell icon", "Target name" },
			{ label = "Highlight", "Important casts", "Casts aimed at you" },
		}, options = {
			Flag("SpellName", "Spell name"),
			Flag("SpellIcon", "Spell icon"),
			Flag("SpellTarget", "Target name"),
			Flag("HighlightImportantCasts", "Important casts"),
			Flag("HighlightWhenCastTarget", "Casts aimed at you", nil, "The cast bar flashes when an enemy's cast is aimed at you."),
		} },
	},
}
