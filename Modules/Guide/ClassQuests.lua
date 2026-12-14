-- Guide > Class: the quest chains of the character's class that teach an ability - Redemption, Tame Beast, the
-- totems, the warlock pets, the druid forms, the stances - from Data/ClassQuests.lua. One row per chain: what it
-- teaches, where it stands, and a Go that points the arrow at the next quest's giver.
--
-- The quest records (ns.Data.Quests) are the same shape as the dungeon guide's; completion and "in the log" come from
-- C_QuestLog.IsQuestFlaggedCompleted and IsOnQuest, which return real data on this client (rulebook section 13).
-- Forever's own class quests are not in the database; a chain whose first quest the client does not know says so.
--
-- ns.ClassQuests = { Chains, NextQuest, Go }: the same rules for For me's class rows (DungeonsFinderForMe.lua).
--
-- Its own switch since 0.95.0 (enabled): off, the page builds nothing and hears nothing, and For me shows no class
-- rows. The page is drawn into the Class quests page's area under its title row (menu v3, opts.embedded).

local _, ns = ...

local Style, Widgets = ns.Style, ns.Widgets
local MODULE_ID = "classQuests"
local db, page

local Guard = ns.Guard("class quests")

local ROW = 30
local COLUMNS = { name = 250, level = 36, teaches = 160, state = 100, go = 48, gap = 8, pad = 10 }

--------------------------------------------------------------------------------
-- Chains
--------------------------------------------------------------------------------

local MySide = ns.MySide

-- The 1.12 race bit of this character (UnitRace's file name), for chains a race gets from its own trainer.
local RACE_BITS = { Human = 1, Orc = 2, Dwarf = 4, NightElf = 8, Scourge = 16, Tauren = 32, Gnome = 64, Troll = 128 }

local function Chains()
	local _, classFile = UnitClass("player")
	local _, raceFile = UnitRace("player")
	local bit = RACE_BITS[raceFile] or 0
	local all = ns.Data.ClassQuests and ns.Data.ClassQuests[classFile] or {}
	local mine = {}
	for _, chain in ipairs(all) do
		local sideOk = chain.side == "B" or chain.side == MySide()
		local raceOk = not chain.races or chain.races == 0 or (bit > 0 and math.floor(chain.races / bit) % 2 == 1)
		if sideOk and raceOk and type(chain.quests) == "table" then mine[#mine + 1] = chain end
	end
	if #mine == 0 then -- a race the database never gave this class (Forever's undead paladins): every chain of the faction
		for _, chain in ipairs(all) do
			if (chain.side == "B" or chain.side == MySide()) and type(chain.quests) == "table" then mine[#mine + 1] = chain end
		end
	end
	table.sort(mine, function(a, b)
		if a.min ~= b.min then return a.min < b.min end
		return a.name < b.name
	end)
	return mine
end

local function Teaches(chain)
	local parts = {}
	if chain.spell and chain.spell > 0 and C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, chain.spell)
		if ok and info and type(info.name) == "string" then parts[#parts + 1] = info.name end
	end
	for _, item in ipairs(chain.items or {}) do parts[#parts + 1] = item end
	return table.concat(parts, ", ")
end

local function Completed(id)
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, id)
	return ok and done == true
end

local function OnQuest(id)
	local ok, on = pcall(C_QuestLog.IsOnQuest, id)
	return ok and on == true
end

-- Where the chain stands: label, colour, and the quest to go for (nil when done or out of reach). Knowing the
-- ability is what counts as done: a breadcrumb at the front that was never picked up does not keep a chain open.
local function State(chain)
	if chain.spell and chain.spell > 0 and IsPlayerSpell and IsPlayerSpell(chain.spell) then return "Done", "muted" end
	if Completed(chain.quests[#chain.quests]) then return "Done", "muted" end
	local first = ns.Data.Quests[chain.quests[1]]
	if first and C_QuestLog.GetTitleForQuestID then
		local ok, title = pcall(C_QuestLog.GetTitleForQuestID, chain.quests[1])
		if ok and title == nil then return "Not in this client", "muted" end
	end
	local done, next = 0, nil
	for _, id in ipairs(chain.quests) do
		if Completed(id) then done = done + 1
		elseif OnQuest(id) then return ("In your log (%d of %d done)"):format(done, #chain.quests), "accent", id
		elseif not next then next = id end
	end
	if done == #chain.quests then return "Done", "muted" end
	if UnitLevel("player") < chain.min then return ("Level %d+"):format(chain.min), "muted" end
	if done > 0 then return ("%d of %d done"):format(done, #chain.quests), "warn", next end
	return "Available", "text", next
end

-- The quest to go for, as State picks it: the first one in the log, else the first not done; nil when every quest
-- of the chain is done.
local function NextQuest(chain)
	local next
	for _, id in ipairs(chain.quests) do
		if not Completed(id) then
			if OnQuest(id) then return id end
			next = next or id
		end
	end
	return next
end

local function PlaceOf(who, title, note)
	if not who or who.inside or not (who.c and who.x) then return end
	return { c = who.c, wx = who.x, wy = who.y, wz = who.z, title = title, note = note }
end

-- The arrow: the giver of the next quest, or its hand-in when that quest is in the log. True when the arrow was set;
-- otherwise why is printed.
local function Go(chain, id)
	local quest = id and ns.Data.Quests[id]
	if not quest then
		ns.Print(("%s: its next quest is not in the quest database."):format(chain and chain.name or "?"))
		return false
	end
	local who, what = quest.start, "Quest giver"
	if OnQuest(id) then who, what = quest.finish, "Turn in" end
	local place = PlaceOf(who, quest.title, ("%s: %s"):format(what, who and who.name or "?"))
	-- An NPC: the target button near it (Modules/Guide/Rares.lua); the button's line is the quest.
	if place and who.kind == "npc" and not who.drop and type(who.name) == "string" then place.npc = { name = who.name, id = who.id, role = quest.title } end
	-- Nav.Lead: with the arrow off, a chat line says how to turn it on (the press is not lost in silence).
	if place then return ns.Nav.Lead(place, "class quests") end
	ns.Print(("%s: %s is not at a fixed place (an item, an event, or inside an instance)."):format(quest.title, what))
	return false
end

ns.ClassQuests = { Chains = Chains, NextQuest = NextQuest, Go = Go }

--------------------------------------------------------------------------------
-- Page
--------------------------------------------------------------------------------

local rows = {}

local function BuildRow(parent, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(ns.Panel.CONTENT, ROW - 2)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW)
	Style.Solid(row, "BACKGROUND", "panel"):SetAllPoints()
	row.border = Style.Border(row, "line")
	local c = COLUMNS
	row.name = Style.Text(row, 12, "text")
	row.name:SetPoint("LEFT", c.pad, 0)
	row.name:SetWidth(c.name)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.level = Style.Text(row, 11, "muted")
	row.level:SetPoint("LEFT", row.name, "RIGHT", c.gap, 0)
	row.level:SetWidth(c.level)
	row.level:SetJustifyH("LEFT")
	row.teaches = Style.Text(row, 11, "muted")
	row.teaches:SetPoint("LEFT", row.level, "RIGHT", c.gap, 0)
	row.teaches:SetWidth(c.teaches)
	row.teaches:SetJustifyH("LEFT")
	row.teaches:SetWordWrap(false)
	row.teaches.cutWithTip = true -- the row's tooltip lists it whole
	row.go = Widgets.Button(row, "Go", function() if row.chain and row.next then Go(row.chain, row.next) end end)
	row.go:SetSize(c.go, 20)
	row.go:SetPoint("RIGHT", -c.pad, 0)
	row.state = Style.Text(row, 11, "muted")
	row.state:SetPoint("RIGHT", row.go, "LEFT", -c.gap, 0)
	row.state:SetWidth(c.state)
	row.state:SetJustifyH("RIGHT")
	row.state:SetWordWrap(false)
	row:SetScript("OnEnter", function(self)
		self.border:SetColor("lineHi")
		if not self.chain then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(self.chain.name, 1, 1, 1)
		-- What it teaches, whole (the column cuts a long list: "Glacial Spike, Arcane Crystal Pendant, Fire Ruby").
		local teaches = self.teaches:GetText()
		if type(teaches) == "string" and teaches ~= "" then GameTooltip:AddLine(teaches, 0.52, 0.54, 0.57, true) end
		for index, id in ipairs(self.chain.quests) do
			local quest = ns.Data.Quests[id]
			local mark = Completed(id) and "|cff7f8790done|r" or (OnQuest(id) and "|cff2dc3e0in your log|r" or "")
			GameTooltip:AddDoubleLine(("%d. %s"):format(index, quest and quest.title or id), mark, 0.86, 0.87, 0.88, 1, 1, 1)
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self) self.border:SetColor("line") GameTooltip:Hide() end)
	rows[index] = row
	return row
end

local function Refresh()
	if not (page and page.child and page:IsShown()) then return end
	local chains = Chains()
	for index, chain in ipairs(chains) do
		local row = rows[index] or BuildRow(page.child, index)
		row.chain = chain
		row.name:SetText(chain.name)
		row.level:SetText(chain.min .. "+")
		local color = GetQuestDifficultyColor and select(2, pcall(GetQuestDifficultyColor, chain.min))
		if type(color) == "table" and color.r then row.level:SetTextColor(color.r, color.g, color.b) else row.level:SetTextColor(Style.Color("muted")) end
		row.teaches:SetText(Teaches(chain))
		local label, colorKey, next = State(chain)
		row.state:SetText(label)
		row.state:SetTextColor(Style.Color(colorKey))
		row.name:SetTextColor(Style.Color(colorKey == "muted" and "muted" or "text"))
		row.next = next
		row.go:SetEnabled(next ~= nil)
		row:Show()
	end
	for index = #chains + 1, #rows do rows[index]:Hide() end
	page.child:SetHeight(math.max(1, #chains * ROW))
	page.empty:SetShown(#chains == 0)
end

-- The guide's parts, built once and only while Class quests is on (its own switch since 0.95.0): Build keeps the
-- frame it is given, the first show while on builds the rest. opts.embedded (menu v3, the Class quests page's area under
-- its title row, UI/Panel.lua): no title of its own, the list from y 0. No introduction or "?" on an options page
-- (user, 2026-11-09).
local opts, shown, wasOn = {}, false, nil

local function On() return ns.ModuleActive(MODULE_ID) end

local function BuildContent()
	if page.scroll then return end
	local frame = page
	local top = 0
	if not (opts.embedded and opts.titleAnchor) then
		local title = Style.Text(frame, 18, "text")
		title:SetPoint("TOPLEFT", 0, 0)
		title:SetText(page.titleText)
		top = 36
	end

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", 0, -top)
	scroll:SetPoint("BOTTOMRIGHT", 0, 0)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * ROW * 2)))
	end)
	page.child = CreateFrame("Frame", nil, scroll)
	page.child:SetWidth(ns.Panel.CONTENT)
	page.child:SetHeight(1)
	scroll:SetScrollChild(page.child)
	page.scroll = scroll
	page.empty = Style.Text(frame, 12, "muted")
	page.empty:SetPoint("TOPLEFT", 0, -(top + 4))
	page.empty:SetText("No class quests that teach something for this class and faction in the database.")
	page.empty:Hide()

	-- The quest log matters only while the page shows and the guide is on (Listen; plan 2026-10-12 Task 29: closed,
	-- nothing listens).
	page.events = CreateFrame("Frame", nil, frame)
	page.events:SetScript("OnEvent", Guard(Refresh))
end

local function Listen(on)
	if not (page and page.events) then return end
	page.events:UnregisterAllEvents()
	if on then
		page.events:RegisterEvent("QUEST_LOG_UPDATE")
		page.events:RegisterEvent("QUEST_TURNED_IN")
	end
end

-- The guide as it shows: on, built (once), listening and drawn; off,
-- nothing of it (the page says so with its Off band) and nothing heard.
local function Show()
	if not page then return end
	if not On() then
		Listen(false)
		if page.scroll then
			page.scroll:Hide()
			page.empty:Hide()
		end
		return
	end
	BuildContent()
	page.scroll:Show()
	Listen(true)
	Refresh()
end

local function Build(frame, buildOpts)
	page, opts = frame, buildOpts or {}
	local _, classFile = UnitClass("player")
	local className = classFile and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[classFile] or "Class"
	page.titleText = className .. " quests"
	if On() then BuildContent() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Class quests",
	-- Its own switch since 0.95.0 (menu v3, the user 2026-10-19): off, nothing of it runs or loads - the page builds
	-- nothing, no event is heard, For me has no class rows (DungeonsFinderForMe.lua). The setup's Off has it off, as
	-- every feature (neutral). Data/ClassQuests.lua stays a data file loaded with the addon, as every Data/ file is.
	defaults = { enabled = true },
	neutral = { enabled = false },
	Active = function(settings) return settings.enabled ~= false end,
	Refresh = function(settings)
		db = settings
		local on = settings.enabled ~= false
		if on == wasOn then return end
		-- For me's class rows follow the switch: its next pass reads the chains again.
		if wasOn ~= nil and ns.ForMe and ns.ForMe.Invalidate then ns.ForMe.Invalidate() end
		wasOn = on
		if shown then Show() end
	end,
})

-- 0.95.0: the switch is new - on in Spookie's defaults, off in a fresh install's (the setup's Off). No Migrations record
-- (menu v3, controller Ruling 28): everything on the Off base reads it off, live settings, stored profiles, old strings
-- and packages alike ("Off means every feature off"); one switch brings it back.

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	overlay = {
		ShouldShow = function() return true end,
		Build = Build,
		OnShow = Guard(function()
			shown = true
			Show()
		end),
		OnHide = function()
			shown = false
			Listen(false)
			GameTooltip:Hide()
		end,
	},
}
