-- Dungeon run window (2026-12-17; mock-up docs/mockups/dungeon-run-v4, approved in full that day; facts
-- docs/research/2026-12-16-dungeon-run-window.md; build notes docs/research/2026-12-17-dungeon-window-build.md): opens
-- when you enter a dungeon (never a raid) and goes about two minutes after you leave. The dungeon, its time, the bosses
-- to click, XP or loot worth, gold and gold an hour, the loot as Spookie Farming shows it, the instances this hour, the
-- reset at the top. Its own switch on the Dungeons page ("Run window" tab), on by default for everyone (new features
-- ship on: Quality of life's setup group too, Data/SetupGroups.lua).
-- Off = free: no event, no frame, no ticker; turned off, the window goes (after a fight).
-- Parts: Model.lua (pure: rows, places, sorting, the lockout's words), Run.lua (the run and its events),
-- Window.lua (the frame and its motion).
local _, ns = ...

local MODULE_ID = "dungeonWindow"

-- Quality of life's setup takes the module's qolDefaults (new features ship on, the user 2026-12-09).
if ns.QOL_MODULES then ns.QOL_MODULES[MODULE_ID] = true end

local function Refresh(settings)
	local on = settings.enabled ~= false
	ns.DungeonWindow.SetDB(settings)
	ns.DungeonWindowRun.SetEnabled(on, settings)
	ns.DungeonWindow.Refresh(settings, on)
	if not on then ns.DungeonWindow.Preview(nil) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Dungeon run window",
	defaults = { enabled = true, openAuto = true, tellParty = true, lootView = "icons", bgAlpha = 100 },
	neutral = { enabled = false },
	qolDefaults = { enabled = true },
	Active = function(settings) return settings.enabled ~= false end,
	-- (lazy: nothing at an Off login; the events go on and off with the switch in Refresh)
	Start = function() end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Run window", rows = { { "openAuto", "tellParty" }, { "lootView", "bgAlpha" } }, options = {
			{ key = "openAuto", label = "Open in every dungeon", type = "check",
				tip = "The window opens when you enter a dungeon (never a raid) and goes about two minutes after you leave." },
			{ key = "tellParty", label = "Tell the party on reset", type = "check",
				tip = "When you reset a dungeon, one line in party chat (your own chat when alone): \"Zul'Farrak has been reset.\" With 2 or fewer instances left this hour, a second line says when the next one is free." },
			{ key = "lootView", label = "Loot", type = "select", width = 180,
				choices = { { value = "icons", label = "Icons" }, { value = "names", label = "Icons, names and gold" } },
				tip = "Icons with their counts, as Spookie Farming shows them, or a list with names and gold." },
			-- (the user 2026-12-19: "...")
			{ key = "bgAlpha", label = "Background", type = "slider", min = 0, max = 100, step = 5, unit = " %",
				tip = "How solid the window's background is. Lower lets the game show through, like the quest list." },
		} },
	},
}

-- Test mode (the options panel's): the window with the mock-up's Zul'Farrak run.
ns.modules[MODULE_ID].test = {
	Start = function() ns.DungeonWindow.Preview("mid") end,
	Stop = function() ns.DungeonWindow.Preview(nil) end,
	Shown = function() return ns.DungeonWindow.Previewing() end,
}

-- /spookie dungeonwindow [enter | mid | full | left | docked | names | list | menu | off]: the window with the mock-up's
-- Zul'Farrak run, outside a dungeon, to look at it (docs/tools/uisim scenario "dungeonwindow"). Never stored.
ns.Slash.Register("dungeonwindow", function(rest)
	local state = (rest or ""):lower():match("^(%a+)") or "mid"
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if not (settings and settings.enabled ~= false) then
		ns.Print("The dungeon run window is off (Dungeons page, Run window).")
		return
	end
	ns.DungeonWindow.Preview(state)
end, nil, "[enter | mid | full | left | docked | names | list | menu | off]")

-- /spookie dungeon: the run window back after its Close (the cog's), inside the dungeon or within two minutes of
-- leaving it (2026-12-19: a friend closed it in Zul'Farrak and had to run out and in again).
-- /spookie dungeon reset (/dng reset): the cog's Reset stats.
ns.Slash.Register("dungeon", function(rest)
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if not (settings and settings.enabled ~= false) then
		ns.Print("The dungeon run window is off (Dungeons page, Run window).")
		return
	end
	if (rest or ""):lower():match("^(%S*)") == "reset" then
		if ns.DungeonWindowRun.ResetStats() then ns.Print("Dungeon stats reset. Killed bosses and instances this hour are kept.")
		else ns.Print("No dungeon run to reset: go into a dungeon first.") end
		return
	end
	if not (ns.DungeonWindow and ns.DungeonWindow.Reopen()) then ns.Print("No dungeon run to show: go into a dungeon first.") end
end, "the dungeon run window again after you closed it; reset: its loot, gold, XP, kills and time start over", "[reset]")
