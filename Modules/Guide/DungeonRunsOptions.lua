-- Guide > Dungeon runs: the module and its options page (wave 5, docs/mockups/wave5.html section 10).
-- Sections by what they style: the panel's loot rows, the group (Share all, who is on it), what happens inside a
-- dungeon (kills and loot, this run, the quest tracker with its text and place), the world map (our map, the journal).
-- On in Spookie's setup, off in the neutral one (ns.ChosenDefaults). No page switch since 0.89.3: each row is its own. The tracker's font, size and outline are one row.
-- Refresh hands the settings to each part: DungeonRuns.lua, DungeonShare.lua, DungeonMapOverlay.lua, DungeonTracker.lua.
-- The loot-row keys (lootChance, lootOwned, lootLooks, lootClosed) are read by Dungeon loot through
-- ns.DungeonRuns.Option(key).
-- /spookie probe runs: one line per part, for a bug report.

local _, ns = ...

local MODULE_ID = "dungeonRuns"
local Style = ns.Style

local DEFAULTS = {
	lootChance = true,
	lootOwned = true,
	lootLooks = true,
	lootClosed = true,
	shareAll = true,
	partyCount = true,
	killLog = true,
	thisRun = true,
	tracker = "fade",
	trackerFont = Style.GAME_FONT,
	trackerSize = 12,
	trackerOutline = "none",
	trackerPlace = "dock", -- 0.78.0: "dock" (under the game's quest tracker, Modules/Guide/TrackerDock.lua) / "free"
	mapOverlay = true,
	mapJournal = true,
}

local function Refresh(settings)
	if ns.DungeonRuns then ns.DungeonRuns.Refresh(settings) end
	if ns.DungeonShare then ns.DungeonShare.Refresh(settings) end
	if ns.DungeonMapOverlay then ns.DungeonMapOverlay.Refresh(settings) end
	if ns.DungeonTracker then ns.DungeonTracker.Refresh(settings) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Dungeon runs",
	neutral = {
		lootChance = false, lootOwned = false, lootLooks = false, lootClosed = false, shareAll = false,
		partyCount = false, killLog = false, thisRun = false, tracker = "off", mapOverlay = false, mapJournal = false,
	},
	defaults = DEFAULTS,
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.3 (plan 2026-10-12 Task 23): the module's switch retires; each row is its own switch. A row that did nothing
-- while the switch was off goes off. Off's rows were all off already, so oldDefaults never fills anything.
local ROWS = { "lootChance", "lootOwned", "lootLooks", "lootClosed", "shareAll", "partyCount", "killLog", "thisRun", "tracker",
	"mapOverlay", "mapJournal" }
local GATED, OLD_ON, OLD_OFF = {}, {}, {}
for _, key in ipairs(ROWS) do
	GATED[key] = key == "tracker" and "off" or false
	OLD_ON[key] = DEFAULTS[key]
	OLD_OFF[key] = GATED[key]
end
-- Quality of life's (the 0.89.2 preset over Off's) had every row on, the tracker fading the game's: Spookie's own.
ns.Migrations.Split({ id = "dungeonRunsRowsSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = GATED, oldDefaults = { spookie = OLD_ON, neutral = OLD_OFF, qol = OLD_ON } })

-- 0.94.2 (workarounds audit 2026-10-18, entry 2): QuestLogPushQuest measured free (SpookieProbe BetaCheck, build
-- 1.60.1.70450), so Share all no longer learns a mode; the record of what it learned goes.
ns.Migrations.Split({ id = "shareModeRetired", ver = "0.94.2", module = MODULE_ID, reset = { "shareMode" } })

-- The tracker's fonts: the game's own first ("Game font" = Friz Quadrata), then SpookieUI's list.
local function TrackerFonts()
	local out = { { value = Style.GAME_FONT, label = "Game font" } }
	for _, font in ipairs(Style.GetFonts()) do
		if font.value ~= Style.GAME_FONT then out[#out + 1] = font end
	end
	return out
end

local function TrackerOn(settings) return settings.tracker ~= "off" end
-- The rows that show on the Looking For Group window's tabs (Dungeons.lua's title-row switches, module "dungeons"):
-- greyed while the tab they show on is off (options audit 2026-10-18). Drop chance also shows in the map's journal
-- (DungeonMapOverlay.lua); Closed dungeons and raids is the tree's Raids group, in the Quests and the Loot tab alike
-- (DungeonsFinder.lua RaidsOn); Share all and Who has each quest live on the Quests tab only (DungeonRuns.lua ShareOn).
local function Tabs() return ns.GetDB("dungeons") or {} end
local function LootTabOn() return Tabs().lootTab ~= false end
local function QuestsTabOn() return Tabs().groupFinderButton ~= false end
local function ChanceOn(settings) return LootTabOn() or (settings.mapOverlay and settings.mapJournal) and true or false end
local function TreeOn() return LootTabOn() or QuestsTabOn() end

--------------------------------------------------------------------------------
-- The page's strip (Dungeons > In the dungeon; Test mode: menu v3, plan 2026-10-19 Task 13; drawn without Test mode
-- since 0.97.9): a run in Scarlet Monastery as it looks inside. Left, the quest tracker's block - drawn by the
-- tracker's own code (DungeonTracker.lua Tracker.NewBlock / DrawBlock: Blizzard's objective header art, the dungeon,
-- "1/2 bosses", the collapse button, the four sample lines with their diamonds, the turn-in mark and the counts) in the
-- Text row's font, size and outline; with Quest tracker Off it is dimmed under "Tracker off". Nothing on it clicks.
-- Right, the loot rows: the Looking For Group window's (Blizzard's: never opened from addon code), drawn by Dungeon
-- loot's own row (DungeonLoot.lua Loot.StandInRow) for two Scarlet Monastery drops, with a stand-in drop chance, "In
-- bags" and a New look as the Loot rows switches say. Redrawn in place as the rows change.
-- Test mode fills and animates: the real tracker shows the move mode's sample (docked or free as its rows say; a
-- tracker already up - a real run - stays as it is), and the strip's "Hearts of Zeal" count climbs (12/20 -> 20/20,
-- then again), cross-fading as the live tracker's counts do. Nothing is read from or written to the wishlist, the
-- quest log or the run records.
--------------------------------------------------------------------------------

local STRIP_H = 140
local TRACKER_X, TRACKER_Y, COLUMN_GAP = 24, 14, 24 -- the block's top left (its header art reaches 6 left, 4 up)
local LOOT_Y = 10
local ZEAL_FROM, ZEAL_TO = 12, 20
local runsTesting = false
local lootHolders = setmetatable({}, { __mode = "k" }) -- every frame the strip's scene was built on
local LOOT_STAND_INS = { -- Scarlet Monastery: Herod's (Armory) and High Inquisitor Fairbanks' (Cathedral)
	{ id = 7717, name = "Ravager", facts = { chance = 0.19, look = true } },
	{ id = 19507, name = "Inquisitor's Shawl", facts = { chance = 0.27, owned = "In bags" } },
}
local retry = { token = 0, left = 0 } -- an item the client still loads: drawn again shortly, a few times
local zeal = { count = ZEAL_FROM, ticker = nil } -- Test mode's climbing count
local Guard = ns.Guard("dungeon runs")

-- The data's own record of the item (its tag and change), else the plain stand-in.
local function LootItem(standIn)
	local data = ns.Data.Loot and ns.Data.Loot.sm
	for _, boss in ipairs(data and data.bosses or {}) do
		for _, item in ipairs(boss.items or {}) do
			if item.id == standIn.id then return item end
		end
	end
	return { id = standIn.id, name = standIn.name }
end

local DrawLootStandIns
local function RetryLoading()
	retry.token = retry.token + 1
	local mine = retry.token
	C_Timer.After(0.5, Guard(function()
		if retry.token ~= mine then return end -- a newer draw
		retry.left = retry.left - 1
		for frame in pairs(lootHolders) do
			if frame:IsVisible() then
				DrawLootStandIns(frame, true)
				-- an item that finished loading may draw wider: the strip's fit measures it fresh (UI/Panel.lua)
				if ns.Panel and ns.Panel.RefitPreview then ns.Panel.RefitPreview(frame) end
			end
		end
	end))
end

local function BuildLootStandIns(frame)
	lootHolders[frame] = true
	local Tracker, Loot = ns.DungeonTracker, ns.DungeonLoot
	if Tracker and Tracker.NewBlock then
		frame.tracker = Tracker.NewBlock(frame)
		frame.tracker:SetPoint("TOPLEFT", frame, "TOPLEFT", TRACKER_X, -TRACKER_Y)
		frame.trackerLines = Tracker.SampleLines()
		frame.trackerOff = Style.Text(frame, 12, "text")
		frame.trackerOff:SetPoint("CENTER", frame.tracker, "CENTER", 0, 0)
		frame.trackerOff:SetText("Tracker off")
		frame.trackerOff:Hide()
	end
	local lootX = TRACKER_X + ((Tracker and Tracker.WIDTH) or 250) + COLUMN_GAP
	frame.lootHead = Style.Text(frame, 11, "muted")
	frame.lootHead:SetPoint("TOPLEFT", lootX, -LOOT_Y)
	frame.lootHead:SetText("Loot tab  \194\183  Scarlet Monastery")
	frame.lootRows = {}
	if not (Loot and Loot.StandInRow) then return end
	for i = 1, #LOOT_STAND_INS do
		local row = Loot.StandInRow(frame)
		row:SetPoint("TOPLEFT", lootX, -(LOOT_Y + 16) - (i - 1) * Loot.ROW_STEP)
		frame.lootRows[i] = row
	end
end

-- The tracker's block: the sample run in the Text row's look, dimmed while the tracker is off. animate: a count that
-- changed cross-fades (Test mode's climb).
local function DrawTrackerStandIn(frame, animate)
	local Tracker = ns.DungeonTracker
	if not (frame.tracker and Tracker and Tracker.DrawBlock) then return end
	local settings = ns.GetDB(MODULE_ID) or DEFAULTS
	frame.trackerLines[2].progress = ("%d/20"):format(zeal.count)
	Tracker.DrawBlock(frame.tracker, Tracker.SAMPLE_NAME, Tracker.SAMPLE_COUNT, frame.trackerLines, animate)
	local off = settings.tracker == "off"
	frame.tracker:SetAlpha(off and 0.3 or 1)
	frame.trackerOff:SetShown(off)
end

-- again: a redraw for an item that was still loading (it keeps the retries left).
function DrawLootStandIns(frame, again)
	local Loot = ns.DungeonLoot
	if not again then DrawTrackerStandIn(frame) end
	if not (Loot and Loot.FillStandIn and frame.lootRows) then return end
	if not again then retry.left = 6 end
	local loading = false
	for i, row in ipairs(frame.lootRows) do
		local standIn = LOOT_STAND_INS[i]
		if Loot.FillStandIn(row, LootItem(standIn), standIn.facts) then loading = true end
	end
	if loading and retry.left > 0 then RetryLoading() end
end

local function TrackerSample(on)
	local entry = ns.MoveMode and ns.MoveMode.Entry("dungeonTracker")
	if entry then entry.sample(on) end
end

local function StopClimb()
	if zeal.ticker then zeal.ticker:Cancel() end
	zeal.ticker = nil
	zeal.count = ZEAL_FROM
end

local function DrawVisible(animate)
	for frame in pairs(lootHolders) do
		if frame:IsVisible() then DrawTrackerStandIn(frame, animate) end
	end
end

ns.modules[MODULE_ID].test = {
	Start = function()
		runsTesting = true
		TrackerSample(true)
		StopClimb()
		local ticker
		ticker = C_Timer.NewTicker(1.6, Guard(function()
			if zeal.ticker ~= ticker then return end
			zeal.count = zeal.count >= ZEAL_TO and ZEAL_FROM or zeal.count + 1
			DrawVisible(true)
		end))
		zeal.ticker = ticker
	end,
	Stop = function()
		runsTesting = false
		retry.token = retry.token + 1
		StopClimb()
		DrawVisible(false)
		TrackerSample(false)
	end,
	-- the tracker on screen (the sample, or a real one already up) and the loot rows in a visible strip
	Shown = function()
		if not runsTesting then return false end
		local tracker = ns.DungeonTracker and ns.DungeonTracker.Frame()
		if not (tracker and tracker:IsShown()) then return false end
		for frame in pairs(lootHolders) do
			if frame:IsVisible() and frame.lootRows and frame.lootRows[1] and frame.lootRows[1]:IsShown() then return true end
		end
		return false
	end,
}

-- Read only, for the harness: the stand-in loot rows of a visible strip (else of any built one).
ns.DungeonRunsStandIns = function()
	local pick
	for frame in pairs(lootHolders) do
		pick = frame
		if frame:IsVisible() then break end
	end
	return pick and pick.lootRows or nil
end
-- The strip's tracker block and its "Tracker off" note, of a visible strip (else of any built one); nil before.
ns.DungeonRunsTrackerStandIn = function()
	local pick
	for frame in pairs(lootHolders) do
		pick = frame
		if frame:IsVisible() then break end
	end
	return pick and pick.tracker, pick and pick.trackerOff
end

ns.modules[MODULE_ID].page = {
	preview = { height = STRIP_H, default = "loot",
		scenes = { loot = { Build = Guard(BuildLootStandIns), Update = Guard(function(frame) DrawLootStandIns(frame) end) } } },
	search = "dungeon runs kills boss record fight time this run loot history rolls recent share quests party tracker world map journal chance looks transmog guide me accept pick up auto",
	footer = "Right-click a row for its default  \194\183  Kills and Recent runs live in Dungeon loot",
	sections = {
		{ title = "Loot rows", side = true, rows = { { "lootChance" }, { "lootOwned" }, { "lootLooks" }, { "lootClosed" } }, options = {
			{ key = "lootChance", label = "Drop chance", type = "check", enabledIf = ChanceOn,
				tip = "The chance per kill, from Wowhead Forever's counts, on the Loot tab and in the map's journal. Nothing under 30 kills seen." },
			{ key = "lootOwned", label = "Where you have it", type = "check", enabledIf = LootTabOn,
				tip = "On the Loot tab: in bags, in bank or worn, after the item's type." },
			{ key = "lootLooks", label = "Looks you lack", type = "check", enabledIf = LootTabOn,
				tip = "On the Loot tab: a pink New look chip on items whose appearance you have not collected, and the count per dungeon." },
			{ key = "lootClosed", label = "Closed dungeons and raids", type = "check", enabledIf = TreeOn,
				tip = "Raids and Forever's closed dungeons in the Looking For Group tabs' list, with their bosses and opening date." },
		} },
		{ title = "Group", side = true, rows = { { "shareAll" }, { "partyCount" } }, options = {
			{ key = "shareAll", label = "Share all", type = "check", enabledIf = QuestsTabOn,
				tip = "A button on the Quests tab's readiness strip that shares your dungeon quests one by one." },
			{ key = "partyCount", label = "Who has each quest", type = "check", enabledIf = QuestsTabOn,
				tip = "How many in your group have each quest, on its card on the Quests tab." },
		} },
		-- 0.99.158 (report 20261118-182118: "..."): what Guide me does at a
		-- quest giver (Modules/Guide/DungeonPickup.lua). The value lives with the plan, in Dungeons' settings.
		{ title = "Guide me", side = true, rows = { { "guideAccept" } }, options = {
			{ key = "guideAccept", module = "dungeons", label = "Accept its quests", type = "check", enabledIf = QuestsTabOn,
				tip = "When Guide me leads you to a quest giver, talking to them accepts the quests that stop is for, and the arrow goes on to the next stop. Only those quests; hold Shift as you talk to do it yourself. Escort and timed quests are left to you." },
		} },
		{ title = "Inside a dungeon", rows = { { "killLog" }, { "thisRun" }, { "tracker" }, { "trackerFont" }, { "trackerPlace" } }, options = {
			{ key = "killLog", label = "Kills and loot", type = "check", note = "this character",
				tip = "Keeps your kills, fight times, the group and the rolls. Shown in Kills and Recent runs." },
			{ key = "thisRun", label = "Bosses killed this run", type = "check",
				tip = "Marks the bosses you killed since you went in, on the roster, the map and the banner." },
			{ key = "tracker", label = "Quest tracker", type = "choice",
				choices = { { value = "off", label = "Off" }, { value = "on", label = "On" }, { value = "fade", label = "On, fade the game's" } },
				tip = "One line per quest of the dungeon you are in. With fade, the game's tracker fades while this one shows, and is full again under the pointer." },
			{ key = "trackerFont", label = "Text", type = "select", width = 120, choices = TrackerFonts, dependsOn = "tracker", dependsOff = "off", enabledIf = TrackerOn,
				tip = "Font, size and outline of the tracker.",
				with = {
					{ key = "trackerSize", label = "", type = "slider", min = 11, max = 14, step = 1, dependsOn = "tracker", dependsOff = "off", enabledIf = TrackerOn },
					{ key = "trackerOutline", label = "", type = "choice", dependsOn = "tracker", dependsOff = "off", enabledIf = TrackerOn,
						choices = { { value = "none", label = "None" }, { value = "thin", label = "Outline" } } },
				} },
			{ key = "trackerPlace", label = "Position", type = "choice", dependsOn = "tracker", dependsOff = "off", enabledIf = TrackerOn,
				choices = { { value = "dock", label = "Under the quest tracker" }, { value = "free", label = "Free" } },
				tip = "Under the quest tracker: right under the last quest of the game's tracker (after Library Books), in line with it, hidden while you fold that tracker. Free: where you Shift-drag it to; a Shift-drag away from the quests makes it Free." },
		} },
		{ title = "World map", rows = { { "mapOverlay" }, { "mapJournal" } }, options = {
			{ key = "mapOverlay", label = "Dungeon map", type = "check",
				tip = "Inside a dungeon, the world map shows its map with the bosses. Right-click it for the world map at the entrance." },
			{ key = "mapJournal", label = "Journal beside it", type = "check", dependsOn = "mapOverlay",
				tip = "Beside the map: the bosses with the chosen one's loot, and the dungeon's quests." },
		} },
	},
}

--------------------------------------------------------------------------------
-- /spookie runsprobe
--------------------------------------------------------------------------------

local function Probe()
	local Runs, Share, Overlay, Tracker = ns.DungeonRuns, ns.DungeonShare, ns.DungeonMapOverlay, ns.DungeonTracker
	local db = ns.GetDB(MODULE_ID)
	ns.Print(("runsprobe: any part on %s, kills %s, this run %s"):format(tostring(db and Runs and Runs.AnyOn(db)), tostring(db and db.killLog), tostring(db and db.thisRun)))
	if Runs then
		local key, name, map, difficulty = Runs.Here()
		local place = Runs.ReadHere()
		ns.Print(("  here: %s (%s), instance %s, difficulty %s; read now: %s"):format(tostring(key), tostring(name), tostring(map),
			tostring(difficulty), place and (place.key .. " " .. tostring(place.map)) or "outside"))
		local run = key and Runs.RunFor(key)
		if run then
			ns.Print(("  this run: started %s, %d killed, %s"):format(date("%H:%M", run.started), #run.order, tostring(Runs.ProgressText(key))))
		end
		local recent = Runs.Recent()
		ns.Print(("  kills kept %d, drops kept %d; encounter IDs known %s"):format(recent.killCount, recent.dropCount,
			tostring(ns.Data and ns.Data.DungeonEncounters ~= nil)))
	end
	if Overlay then
		local unsafe, blocked = Overlay.Unsafe()
		local key = Runs and Runs.Here()
		ns.Print(("  world map: map data for here %s, turned off %s (blocks %d), Data/DungeonMaps %s"):format(
			tostring(key and Overlay.MapData(key) ~= nil), tostring(unsafe), blocked, tostring(ns.Data and ns.Data.DungeonMaps ~= nil)))
	end
	if Tracker then
		local frame = Tracker.Frame()
		ns.Print(("  tracker: shown %s, lines %d, game's tracker faded %s"):format(tostring(frame and frame:IsShown()), #Tracker.ShownLines(), tostring(Tracker.Faded())))
	end
	if Share then Share.Probe() end
end

-- /spookie probe runs (old name: runsprobe).
ns.Slash.Probe("runs", function() Probe() end, "dungeon runs, kills, the tracker and quest sharing", "runsprobe")
