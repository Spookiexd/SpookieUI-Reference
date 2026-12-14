-- Guide > Training: What's Training? (imported, Vendor/WhatsTraining) as a page in Blizzard's spellbook, with two
-- tabs: spells from your class trainer, and weapon skills. Our changes: Modules/Training/*.lua.
-- At a trainer, what it really charges is recorded per character to override the imported data. Launch (build 70755,
-- patch notes 2026-11-04) changed every class's training costs; the import carries Forever's costs since What's
-- Training 11.4.11 (2026-12-07), and a price seen at a trainer still outranks the data. Whether
-- GetTrainerServiceCost already has the reputation discount taken off is still unverified, and Pricing.lua takes the
-- discount off the stored base cost (Honored = 10% in Forever): a price is therefore only recorded while the player
-- is below Honored with every faction that trains the class (NoDiscount) - then the price the trainer asks is the
-- base cost either way.

local _, ns = ...
local MODULE_ID = "training"
local db
local HONORED = 6
local issecretvalue = issecretvalue or function() return false end

-- True while no trainer of the class can give a reputation discount (What's Training's Pricing.lua: Forever's
-- trainers take 10% off from Honored). A standing that cannot be read counts as a possible discount.
local function NoDiscount()
	local wt = ns.WT
	local roles = wt and wt.TrainerFactions and wt.TrainerFactions.roles
	local role = roles and roles[wt.currentClass]
	local keys = role and role[wt.playerFaction]
	if type(keys) ~= "table" or not (C_Reputation and C_Reputation.GetFactionDataByID) then return false end
	for _, key in ipairs(keys) do
		local faction = wt.TrainerFactions.factions and wt.TrainerFactions.factions[key]
		if not (faction and faction.noRep) then
			local ok, data = pcall(C_Reputation.GetFactionDataByID, key)
			if not ok then return false end
			-- no data (a faction not met yet): Neutral, as Pricing.lua reads it
			local reaction = data == nil and 4 or (type(data) == "table" and data.reaction)
			if type(reaction) ~= "number" or issecretvalue(reaction) then return false end
			if reaction >= HONORED then return false end
		end
	end
	return true
end

local function Seen()
	local key = ns.CharacterKey() -- "Name Surname-Realm" (Core.lua; records under the cut name moved at login)
	db.trainerSeen[key] = db.trainerSeen[key] or {}
	return db.trainerSeen[key]
end

local Guard = ns.Guard("training")

local function SpellsById()
	local byId = {}
	for level, spells in pairs(ns.WT.SpellsByLevel or {}) do
		for _, spell in ipairs(spells) do byId[spell.id] = { spell = spell, level = level } end
	end
	return byId
end

-- The data file's cost, and the one cached for display (Cache.lua keeps its own copy with the coin text).
local function SetCost(spell, cost)
	spell.cost = cost
	local info = ns.WT:SpellInfo(spell.id)
	if info then
		info.cost = cost
		info.formattedCost = C_CurrencyInfo.GetCoinTextureString(cost)
	end
end

-- The trainer's list: the spell id from the service's tooltip data, the cost from the service.
local function ReadTrainer()
	if not (GetNumTrainerServices and GetTrainerServiceCost and C_TooltipInfo and C_TooltipInfo.GetTrainerService) then return end
	if not NoDiscount() then return end
	local byId, changed = SpellsById(), 0
	for i = 1, GetNumTrainerServices() do
		local data = C_TooltipInfo.GetTrainerService(i)
		local known = data and data.id and byId[data.id]
		local cost = known and GetTrainerServiceCost(i)
		if type(cost) == "number" and not issecretvalue(cost) and cost ~= known.spell.cost then
			Seen()[data.id] = cost
			SetCost(known.spell, cost)
			changed = changed + 1
		end
	end
	if changed > 0 then ns.WT:RebuildData() end
end

-- Costs seen at a trainer earlier, laid over the data file once per session.
local applied = false
local function ApplySeen()
	if applied then return end
	applied = true
	local byId = SpellsById()
	for id, cost in pairs(Seen()) do
		if byId[id] and type(cost) == "number" then SetCost(byId[id].spell, cost) end
	end
end

-- Read once per trainer visit, a frame after the trainer opened or its list first changed: never inside Blizzard's
-- TRAINER_UPDATE (a read there runs again on every list change - docs/harness/trainerfps.lua,
-- rulebook "Ask for data once"). TRAINER_CLOSED starts the next visit.
local readThisVisit, readQueued = false, false
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "TRAINER_CLOSED" then readThisVisit = false return end
	if readThisVisit or readQueued then return end
	readQueued = true
	C_Timer.After(0, Guard(function()
		readQueued = false
		if readThisVisit then return end
		readThisVisit = true
		ReadTrainer()
	end))
end))

-- Wave 3 records kept per character (Reset leaves them): the kept-slot record of each action slot, the marks on
-- changed slots, new spells waiting for a free slot, and what /spookie trainprobe direct learned about the trainer.
ns.RECORDS.barSlots, ns.RECORDS.barMarks, ns.RECORDS.barNew, ns.RECORDS.trainVerdict = true, true, true, true

-- 0.89.3: no module switch; one of the four features on (the tabs, the learn panel, the toast, Update bars).
local function AnyOn(settings)
	return settings.tabs ~= false or settings.panel == true or settings.toast ~= false or settings.updateBars ~= "off"
end

local function Refresh(settings)
	db = settings
	db.trainerSeen = db.trainerSeen or {}
	events:UnregisterAllEvents()
	local on = AnyOn(db)
	if on then
		events:RegisterEvent("TRAINER_SHOW")
		events:RegisterEvent("TRAINER_UPDATE")
		events:RegisterEvent("TRAINER_CLOSED")
		Guard(ApplySeen)()
	end
	-- What's Training's skill-up rebuilds only while a Training feature is on (Fixes.lua, audit 2026-10-08 H6).
	if ns.WT and ns.WT.SetActive then ns.WT.SetActive(on) end
	if ns.TrainingTab then ns.TrainingTab.SetEnabled(db.tabs ~= false) end
	-- Wave 3: rank gains, Update bars, the learn panel and the level-up toast (Modules/Training/*.lua).
	if ns.TrainingRanks then ns.TrainingRanks.SetActive(on) end
	if ns.TrainingBars then ns.TrainingBars.SetActive(db) end
	if ns.TrainingPanel then ns.TrainingPanel.SetActive(db) end
	if ns.TrainingToast then ns.TrainingToast.SetActive(db) end
	if ns.TrainingTab and ns.TrainingTab.Redraw then ns.TrainingTab.Redraw() end
end

-- A rank's description arrived: the Training tab's gains fill in.
if ns.TrainingRanks then
	ns.TrainingRanks.OnTextLoaded(function() if ns.TrainingTab and ns.TrainingTab.Redraw then ns.TrainingTab.Redraw() end end)
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Training",
	-- A fresh install: the game unchanged (every feature off: no tabs, Update bars Off, new spells stay in the
	-- spellbook). Only a neutral install uses these: on Spookie's setup the missing keys, Reset and each row's default
	-- come from `defaults` (Core.lua ns.ChosenDefaults).
	neutral = { tabs = false, gains = false, panel = false, spaceKey = false, updateBars = "off", newSpells = "spellbook", marks = false, toast = false },
	-- The setup's Quality of life: the trainer tab; Update bars stays off (it never writes a slot).
	qolLine = "Trainer tab",
	defaults = {
		trainerSeen = {},
		tabs = true,
		gains = true,
		-- 0.99.52 (the user: "..."): the learn panel is back, off until
		-- turned on (removed in 0.99.39).
		panel = false,
		spaceKey = true,
		updateBars = "click",
		newSpells = "free",
		marks = true,
		toast = true,
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.3 (plan 2026-10-12 Task 23): the module's switch retires; each feature is its own switch. A feature that did
-- nothing while the switch was off goes off. Before, a fresh install (Off) had the Training tabs on under the switch
-- that was off.
ns.Migrations.Split({ id = "trainingFeaturesSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = { tabs = false, panel = false, toast = false, updateBars = "off" },
	oldDefaults = {
		spookie = { tabs = true, panel = true, toast = true, updateBars = "click" },
		neutral = { tabs = true, panel = false, toast = false, updateBars = "off" },
		-- Quality of life's (the 0.89.2 preset over Off's): everything on.
		qol = { tabs = true, panel = true, toast = true, updateBars = "click" },
	} })

-- 0.99.39 (the user: "..."): the learn panel beside the class trainer is
-- gone, and with it its rows (Learn panel, Space learns next), the record of what /spookie trainprobe direct learned,
-- and Update bars' After learning (the panel's Learn next turned into Update bars): a saved After learning is On click
-- now, which is all it still did (the Training tab's link). The value moves out and back, as copies only fill a key
-- that is missing.
ns.Migrations.Split({ id = "trainingPanelRetired", ver = "0.99.39", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "updateBars" }, to = { MODULE_ID, "updateBarsWas" } } },
	reset = { "panel", "spaceKey", "trainVerdict", "updateBars" } })
ns.Migrations.Split({ id = "trainingAfterLearningRetired", ver = "0.99.39", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "updateBarsWas" }, to = { MODULE_ID, "updateBars" },
		map = function(value) if value == "after" then return "click" end return value end } },
	reset = { "updateBarsWas" } })

local function UpdateBarsOn(settings) return settings.updateBars ~= "off" end

ns.modules[MODULE_ID].page = {
	footer = "Right-click a row for its default",
	sections = {
		{ title = "Spellbook", options = {
			{ key = "tabs", label = "Training tabs", type = "check", tip = "Two tabs next to the spellbook's own: what your class trainer has for you, and weapon skills. Based on What's Training? by fusionpit (MIT)." },
			{ key = "gains", label = "Rank gains", type = "check", tip = "On the Training tab and its tooltips, each new rank shows the first number of its description that grew against the rank you know: +18% damage." },
		} },
		{ title = "Trainer", options = {
			{ key = "panel", label = "Learn panel", type = "check", tip = "Beside your class trainer: what you can learn, the spells on your bars first, ticked as far as your money goes. Learn next buys the next ticked one." },
			{ key = "spaceKey", label = "Space learns next", type = "check", dependsOn = "panel", tip = "While the panel is open. Any key: Key Bindings > SpookieUI > Learn next." },
		} },
		{ title = "Action bars", options = {
			{ key = "updateBars", label = "Update bars", type = "choice", note = "Out of combat", tip = "On click: the learn panel's Update bars button and the Training tab's link. After learning: once everything ticked is learned, Learn next turns into Update bars (one more press or Space). A new rank takes the place of the lower rank, wherever that sits; updating reloads the interface. Slots you set to a lower rank on purpose are left alone.", choices = {
				{ value = "click", label = "On click" }, { value = "after", label = "After learning" }, { value = "off", label = "Off" },
			} },
			{ key = "newSpells", label = "New spells", type = "choice", dependsOn = "updateBars", dependsOff = "off", enabledIf = UpdateBarsOn, tip = "Free slots: a spell you had no rank of before goes to an empty slot of the bars you show, main bar first. A new rank is never a new spell: it only replaces its lower rank. Passives never.", choices = {
				{ value = "free", label = "Free slots" }, { value = "spellbook", label = "Spellbook" },
			} },
			{ key = "marks", label = "Mark changes", type = "check", dependsOn = "updateBars", dependsOff = "off", enabledIf = UpdateBarsOn, tip = "Changed slots wear Blizzard's new-action border until you cast that spell." },
		} },
		{ title = "Level up", options = {
			{ key = "toast", label = "Level-up toast", type = "check", tip = "When a level brings spells: how many, what they cost, whether your money covers them. Click for the Training tab; the diamond points the arrow at your trainer." },
		} },
	},
	notice = function()
		if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("WhatsTraining") then
			return { title = "What's Training? is loaded too", detail = "The spellbook then has its tab as well as ours. Turn one of them off." }
		end
	end,
}

-- Test mode (Training; menu v3, plan 2026-10-19 Task 13): the level-up toast with its sample spells (Toast.lua Sample),
-- and the learn panel's preview while the panel is on (LearnPanel.lua Preview: its sample rows, no trainer; nothing it
-- presses buys, binds or writes), beside the options window as the real one stands beside the trainer. A learn panel
-- already up for a real trainer stays as it is.
local panelPreviewed, testing = false, false
ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		local toast, panel = ns.TrainingToast, ns.TrainingPanel
		if toast and toast.Sample then toast.Sample(true) end
		if not (panel and db and db.panel == true) then return end
		local frame = panel.Frame()
		if frame and frame:IsShown() and not panel.Previewing() then return end
		panelPreviewed = true
		panel.Preview(true, { beside = ns.Panel and ns.Panel.Window and ns.Panel.Window() or nil })
	end,
	Stop = function()
		testing = false
		local toast, panel = ns.TrainingToast, ns.TrainingPanel
		if toast and toast.Sample then toast.Sample(false) end
		if panelPreviewed and panel and panel.Previewing() then panel.Preview(false) end
		panelPreviewed = false
	end,
	-- the toast on screen (the sample, or a real one already up)
	Shown = function()
		local toast = ns.TrainingToast
		local toastFrame = toast and toast.Frame()
		return (testing and toastFrame ~= nil and toastFrame:IsShown()) and true or false
	end,
}

-- /spookie trainprobe [direct]: the options, the trainer window, the learn panel and what Update bars would do (wave
-- 3). Read only, except "direct", which buys the next ticked spell once from a timer to learn whether purchases need a
-- key press (LearnPanel.lua).
function ns.TrainingProbe(arg)
	local function say(text) ns.Print("trainprobe: " .. text) end
	local B, P = ns.TrainingBars, ns.TrainingPanel
	if not (db and B) then say("the Training module is not loaded.") return end
	if arg == "direct" then
		if P and P.ProbeDirect then P.ProbeDirect(say) else say("the learn panel is not loaded.") end
		return
	end
	say(("options: tabs %s, learn panel %s, Space %s, update bars %s, new spells %s, marks %s, toast %s"):format(
		db.tabs ~= false and "on" or "off", db.panel == true and "on" or "off", db.spaceKey ~= false and "on" or "off",
		tostring(db.updateBars), tostring(db.newSpells), db.marks ~= false and "on" or "off", db.toast ~= false and "on" or "off"))
	if P and P.Frame and P.Rows and P.Next then
		local frame, rowList = P.Frame(), P.Rows()
		local nextRow = P.Next(rowList)
		say(("learn panel: %s, %d rows, next %s"):format(frame and frame:IsShown() and "shown" or "hidden", #rowList, nextRow and nextRow.name or "none"))
	end
	local trainer = _G.ClassTrainerFrame
	if type(trainer) ~= "table" then
		say("trainer window: not loaded yet (Blizzard_TrainerUI loads at the first trainer)")
	else
		local count = GetNumTrainerServices and GetNumTrainerServices() or 0
		say(("trainer window: %s, %s services"):format(trainer:IsShown() and "open" or "closed", tostring(count)))
	end
	if not B.Active() then say("update bars: off") return end
	local plan = B.Plan()
	say(("update bars: %d rank change%s, %d new on free slots, %d kept"):format(#plan.changes, #plan.changes == 1 and "" or "s", #plan.new, #plan.kept))
	for _, change in ipairs(plan.changes) do say(("  %s Rank %d > %d on %s"):format(change.name, change.fromRank, change.toRank, B.Label(change.slot))) end
	for _, spell in ipairs(plan.new) do say(("  new %s on %s"):format(spell.name, B.Label(spell.slot))) end
	for _, kept in ipairs(plan.kept) do say(("  kept %s Rank %d on %s (%s)"):format(kept.name, kept.rank, B.Label(kept.slot), kept.reason == "set" and "you put it there" or ("best rank on " .. B.Label(kept.other)))) end
	local marks, records, keptRecords = 0, 0, 0
	for _ in pairs(B.Marks()) do marks = marks + 1 end
	for _, record in pairs(B.Records()) do records = records + 1 if record.kept then keptRecords = keptRecords + 1 end end
	say(("marks %d, slot records %d (%d set on purpose), cast watch %s"):format(marks, records, keptRecords, tostring(B.CastWatching())))
	if B.lastApply then say(("last update: %d placed, %d failed, %.0f s ago"):format(B.lastApply.placed, B.lastApply.failed, GetTime() - B.lastApply.at)) end
end
