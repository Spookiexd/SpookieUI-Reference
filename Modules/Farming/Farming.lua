-- Farming (2026-11-20, rebuilt 2026-12-22: docs/superpowers/specs/2026-12-22-farming-design.md, look
-- docs/mockups/farming-v5): what is worth farming today and what a run brings. Its own switch on the Guides & tools menu
-- ("Farming", default on in Spookie's and Quality of life's setups, off in Off's as every feature). The parts: the data
-- (Data.lua), the recorder (Recorder.lua), what a run is worth (Model.lua, Price.lua), the farm list (Farms.lua; names and
-- the pack through Lists.lua), tooltips (Tip.lua), the window (Window.lua: list, Panel.lua: the chosen farm, History.lua)
-- and the block among the objectives (Tracker.lua). The menu's button, /spookie farm and a key open or start it.
-- Off = free: no event is heard, no frame is built beyond the recorder's bare event frame, no data is loaded; turned
-- off, a running session stops, the window closes, the block goes. The switch is new in its version: no Migrations record (as
-- Class quests' in 0.95.0, controller Ruling 28) - every base reads it from the module's defaults, neutral and
-- qolDefaults.
local _, ns = ...

local MODULE_ID = "farming"

-- New prices (an Auction House scan): every verdict is asked again, and what shows is drawn with them.
local hooked = false
local function HookScan()
	local S = ns.AuctionScan
	if hooked or not (S and type(S.onDone) == "table") then return end
	hooked = true
	S.onDone[#S.onDone + 1] = ns.Guard("farming")(function()
		ns.FarmPrice.Reset()
		if ns.FarmRecorder.Enabled() then ns.FarmTracker.Refresh() ns.FarmWindow.PricesChanged() end
	end)
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Farming",
	-- alertWorth (0.99.191): an item you get worth at least this many gold pops the loot toast ("off" = none)
	-- prices (0.99.620): "checked" = Price.lua's verdicts, "latest" = the last scan's price as it is
	defaults = { enabled = true, alertWorth = "5", prices = "checked" },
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
		local changed = ns.FarmPrice.SetMode(settings.prices)
		if on then HookScan() else ns.FarmWindow.Close() ns.Farms.Cancel() end
		if changed and on then ns.FarmWindow.PricesChanged() end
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
		{ title = "Prices", rows = { { "prices" } }, options = {
			{ key = "prices", label = "Count items at", type = "select", width = 160,
				choices = { { value = "checked", label = "Checked prices" }, { value = "latest", label = "Latest scan" } },
				tip = "Checked prices: only prices that sales or several scans back up. Latest scan: your last scan's price, as it is." },
		} },
	},
	noReset = true,
}
