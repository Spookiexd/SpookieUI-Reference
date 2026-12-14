-- Farming (2026-11-20; plan docs/plans/2026-11-20-farming-build.md, spec docs/mockups/farming-2026-11-20.md): where to
-- farm a material and the player's own gold per hour. Its own switch on the Guides & tools menu ("Farming", default on
-- in Spookie's and Quality of life's setups, off in Off's as every feature). Wave 1: the recorder (Recorder.lua), the
-- model (Model.lua), the data loader (Data.lua). Wave 2: the window (Window.lua, its lists Lists.lua), the tooltips
-- (Tip.lua), the session block under the objectives (Tracker.lua); the page's button and
-- /spookie farm open the window. Wave 3 adds the side panel and History.
-- Off = free: no event is heard, no frame is built beyond the recorder's bare event frame, no data is loaded; turned
-- off, a running session stops, the window closes, the block goes. The switch is new in its version: no Migrations record (as
-- Class quests' in 0.95.0, controller Ruling 28) - every base reads it from the module's defaults, neutral and
-- qolDefaults.
local _, ns = ...

local MODULE_ID = "farming"

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Farming",
	-- alertWorth (0.99.191): an item you get worth at least this many gold pops the loot toast ("off" = none)
	defaults = { enabled = true, alertWorth = "5" },
	neutral = { enabled = false },
	-- Quality of life's base without a preset entry (Spookie's QoL profile is frozen, 0.99.41): on there too.
	qolDefaults = { enabled = true },
	Active = function(settings) return settings.enabled ~= false end,
	-- (lazy: nothing at an Off login; the recorder's events go on and off with the switch in Refresh)
	Start = function() end,
	Refresh = function(settings)
		local on = settings.enabled ~= false
		ns.FarmRecorder.SetEnabled(on)
		local gold = tonumber(settings.alertWorth)
		ns.FarmRecorder.alertWorth = gold and gold > 0 and gold * 10000 or nil
		if not on then ns.FarmWindow.Close() end
		-- (a session left running at the last logout goes on: its block comes back; off, it goes)
		ns.FarmTracker.Refresh()
	end,
})

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Loot", rows = { { "alertWorth" } }, options = {
			{ key = "alertWorth", label = "Alert for loot worth", type = "select", width = 120,
				choices = { { value = "off", label = "Off" }, { value = "1", label = "1 gold" }, { value = "5", label = "5 gold" },
					{ value = "10", label = "10 gold" }, { value = "50", label = "50 gold" } },
				tip = "A toast and a sound when something you loot is worth at least this much (AH price - 5%, or the vendor's)." },
		} },
	},
	noReset = true,
}
