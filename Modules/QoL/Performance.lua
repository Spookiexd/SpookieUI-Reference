-- SpookieUI > Performance (wave 1, docs/mockups/wave1.html, page "Performance"): recommended game settings, one row
-- per setting. Ticked = the recommended value (the player's own value kept: Modules/QoL/CVarBackup.lua, in
-- SpookieUIDB, survives a crash); unticked = the player's value back. The note column says what a tick replaced.
-- Off for everyone by default: the page is a tool, not a preset. Restore all unticks every row.
-- Every CVar here is in the live client's CVar dump (references/live/idle/cvars.txt); one the client lacks leaves its
-- row disabled with "not on this client".
-- Quest item sparkle (0.99.93 - 0.99.117, outlineModeShowLootEffectWhenDisabled 1) is Quality of life > Quests >
-- Quest glow since 0.99.118 (Modules/QoL/Quests.lua, on by default; the user, 2026-11-15): the split below carries a
-- tick there, and Quests takes over the backup of the player's own value.
local _, ns = ...

local MODULE_ID = "performance"
local CV = ns.CVarBackup
local Guard = ns.Guard("performance")

-- key, label, section, { cvar = value, ... } (the first CVar names the row's "was" note), tip.
local ROWS = {
	{ "perfGlow", "Screen glow off", "Effects", { { "ffxGlow", "0" } }, "The full-screen glow (bloom). Off is sharper and a little faster." },
	{ "perfDeath", "Death blur off", "Effects", { { "ffxDeath", "0" } }, "The grey blur while you are dead." },
	{ "perfNether", "Nether effect off", "Effects", { { "ffxNether", "0" } }, "The shimmer of some spells and of being invisible." },
	{ "perfBgCap", "Cap in background", "Frame rate", { { "useMaxFPSBk", "1" }, { "maxFPSBk", "30" } }, "30 frames a second while the game is not the active window: cooler, quieter, less power." },
	{ "perfWeather", "Lighter weather", "World", { { "weatherDensity", "1" } }, "Less rain and snow on screen." },
	{ "perfClutter", "Nearer ground clutter", "World", { { "groundEffectDist", "70" }, { "groundEffectDensity", "16" } }, "Grass and small plants drawn nearer to you, and fewer of them." },
	{ "perfErrorSpeech", "Error speech off", "Sound", { { "Sound_EnableErrorSpeech", "0" } }, "Your character no longer says \"Not enough mana\" and the like." },
	{ "perfEmote", "Emote sounds off", "Sound", { { "Sound_EnableEmoteSounds", "0" } }, "The voices of emotes such as /laugh." },
	{ "perfPet", "Pet sounds off", "Sound", { { "Sound_EnablePetSounds", "0" } }, "The sounds pets make." },
	{ "perfChannels", "More sound channels", "Sound", { { "Sound_NumChannels", "128" } }, "128 sounds at once, so none are cut off in a busy fight." },
	{ "perfRawMouse", "Raw mouse", "Input", { { "rawMouseEnable", "1" } }, "The mouse as the hardware reports it, without the system's acceleration." },
	{ "perfCamSmooth", "Camera following off", "Input", { { "cameraSmoothStyle", "0" } }, "Blizzard's Camera Following Style at Never: the camera no longer swings behind you on its own while you move." },
}
local SECTIONS = { "Effects", "Frame rate", "World", "Sound", "Input" }
ns.PerformanceRows = ROWS -- docs/harness/wave1b.lua

local db

local function Missing(row)
	for _, pair in ipairs(row[4]) do if not CV.Exists(pair[1]) then return true end end
	return false
end

-- Every ticked row's values, as one list for the reconcile (an unticked row's CVars go back).
local function Wanted()
	local wanted = {}
	for _, row in ipairs(ROWS) do
		if db[row[1]] and not Missing(row) then
			for _, pair in ipairs(row[4]) do wanted[pair[1]] = pair[2] end
		end
	end
	return wanted
end

local events = CreateFrame("Frame")

local function AnyTicked()
	for _, row in ipairs(ROWS) do if db[row[1]] then return true end end
	return false
end

local function Refresh(settings)
	db = settings
	CV.Reconcile(MODULE_ID, Wanted())
	-- A ticked row hears the game's settings change: one changed in Blizzard's options is the player's (CV.Watch below).
	events:UnregisterAllEvents()
	if AnyTicked() and C_EventUtils.IsEventValid("CVAR_UPDATE") then events:RegisterEvent("CVAR_UPDATE") end
	if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
end

-- Only a change of one of our rows' settings is reconciled (audit 2026-10-08: another addon setting CVars in a loop no
-- longer runs a full Reconcile per CVar). No name given: reconcile to be safe.
local OWNED = {}
for _, row in ipairs(ROWS) do for _, pair in ipairs(row[4]) do OWNED[pair[1]:lower()] = true end end
events:SetScript("OnEvent", Guard(function(_, _, name)
	if not db then return end
	if type(name) == "string" and not (issecretvalue and issecretvalue(name)) and not OWNED[string.lower(name)] then return end
	Refresh(db)
end))

-- The player changed a ticked row's setting since we set it: their value stays, the row is unticked, and a chat line
-- says so (its "was" note goes with the tick).
CV.Watch(MODULE_ID, Guard(function(names)
	if not db then return end
	local hit = {}
	for _, name in ipairs(names) do hit[name] = true end
	local unticked = {}
	for _, row in ipairs(ROWS) do
		if db[row[1]] then
			for _, pair in ipairs(row[4]) do
				if hit[pair[1]] then
					db[row[1]] = false
					unticked[#unticked + 1] = row[2]
					break
				end
			end
		end
	end
	if #unticked == 0 then return end
	ns.Print(("Performance: %s unticked - you changed it in the game's settings, your value stays."):format(table.concat(unticked, ", ")))
	Refresh(db) -- the rest of an unticked row's settings go back; the page redrawn
end))

-- "was on", "30 fps · was off": what the tick replaced (shown while it is ticked).
local function Note(row)
	return function(settings)
		if Missing(row) then return "not on this client" end
		if not settings[row[1]] then return nil end
		local first = row[4][1][1]
		local was = CV.Was(first)
		if was == nil then return nil end
		local prefix = row[1] == "perfBgCap" and (row[4][2][2] .. " fps  \194\183  ") or ""
		local value = CV.Describe(was)
		if row[1] == "perfClutter" then value = was .. " yd" end
		return prefix .. "was " .. value
	end
end

local function RestoreAll()
	for _, row in ipairs(ROWS) do db[row[1]] = false end
	Refresh(db)
end

local defaults = {}
for _, row in ipairs(ROWS) do defaults[row[1]] = false end

ns.RegisterModule(MODULE_ID, {
	group = "SpookieUI",
	title = "Performance",
	passive = true, -- no neutral needed (the setup's Off): every row is off by default
	defaults = defaults,
	OnEnable = Refresh,
	Refresh = Refresh,
})

local sections = {}
for _, title in ipairs(SECTIONS) do
	local section = { title = title, rows = {}, options = {} }
	-- Side by side in pairs, as the mockup: Effects | Frame rate, World | Sound, Input.
	if title == "Frame rate" or title == "Sound" then section.side = true end
	for _, row in ipairs(ROWS) do
		if row[3] == title then
			section.options[#section.options + 1] = { key = row[1], label = row[2], type = "check", tip = row[5],
				note = Note(row), noteColor = "faint", enabledIf = function() return not Missing(row) end }
			section.rows[#section.rows + 1] = { row[1] }
		end
	end
	sections[#sections + 1] = section
end

-- Quest item sparkle moved to Quality of life > Quests > Quest glow (0.99.118): a tick carried to the glow's switch (an
-- untick carries nothing: the glow's own default applies, on in Spookie's and Quality of life's setups), then the key
-- goes. Data/NewForYou.lua names the version.
ns.Migrations.Split({ id = "questGlowMove", ver = ns.Data.NewForYou.QUEST_GLOW, module = MODULE_ID,
	copy = { { from = { MODULE_ID, "perfLootSparkle" }, to = { "quests", "questGlow" }, map = function(value)
		if value == true then return true end
		return nil
	end } },
	reset = { "perfLootSparkle" } })

ns.modules[MODULE_ID].page = {
	footer = "Each tick sets the game's value and keeps yours  \194\183  Restore all puts every one back",
	search = "cvar fps frame rate graphics sound mouse camera glow weather clutter",
	titleButtons = {
		{ label = "Restore all", onClick = Guard(RestoreAll), tip = "Every setting back to your own value." },
	},
	sections = sections,
}
