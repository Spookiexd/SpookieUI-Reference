-- Sim export: this character's level, class, race, professions, talents and equipped gear as the JSON the WoW
-- Forever sim's Addon importer reads. /spookie export, or Export on the General page, opens it in a window with the
-- text selected: Ctrl+C, then paste it on the sim (forever-sim.vercel.app, your class, Import > Addon).
--
-- Format: the sim fork's ui/features/import-export/importers/addon.ts, the WowSimsExporter JSON:
--   version, level, class, race (names as in ui/sim/proto/names.ts), professions = [{ name, level }],
--   talents = the sim's talent string, gear = { items = [ItemSpec JSON: id, enchant, gems, random_suffix] }.
-- Facts it rests on:
--   * The importer drops null items, then the sim puts each item in the first free slot it fits
--     (database.ts lookupEquipmentSpec). So items go in the sim's ItemSlot order (Head ... Ranged) and an empty
--     slot is null, as the WowSimsExporter writes it.
--   * An unknown profession name makes the importer throw, so only the eleven the sim knows are written, matched by
--     skill line ID (not by name, which is localized).
--   * Item links (item:id:enchant:gem1:gem2:gem3:gem4:suffix:unique:...): the enchant is SpellItemEnchantment's
--     ID, which the sim matches as the enchant's effectId; gems are gem item IDs; the suffix is the random suffix
--     ID the sim keys its random suffixes by. The unique ID has no field in the format and is left out.
--   * Talents on Forever are traits (Blizzard_PlayerSpells/Camelot/ClassTalents): the config of the active spec
--     group (C_SpecializationInfo.GetCombatConfigIDForSpecGroup), one tree with every node. Each spent node's
--     definition ID is placed at its position in the sim's trees (Data/SimTalents.lua, generated from the fork).
--   * CopyToClipboard is protected on this client (docs/FOREVER-RULEBOOK.md), so the text is selected for Ctrl+C.
--   * Nothing here is secret or combat-restricted: it is your own gear, talents and skills.

local _, ns = ...

local Style = ns.Style
local Guard = ns.Guard("sim export")

local SIM_SITE = "forever-sim.vercel.app"

local Export = {}
ns.SimExport = Export

--------------------------------------------------------------------------------
-- What the sim calls things
--------------------------------------------------------------------------------

-- Inventory slots in the sim's ItemSlot order (proto/common.proto): Head, Neck, Shoulder, Back, Chest, Wrist,
-- Hands, Waist, Legs, Feet, Finger1, Finger2, Trinket1, Trinket2, MainHand, OffHand, Ranged.
local SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

local CLASS_NAMES = {
	DRUID = "Druid", HUNTER = "Hunter", MAGE = "Mage", PALADIN = "Paladin", PRIEST = "Priest",
	ROGUE = "Rogue", SHAMAN = "Shaman", WARLOCK = "Warlock", WARRIOR = "Warrior",
}

-- UnitRace's file name -> the sim's race name. Skyborne is told apart by faction (High Order: Alliance,
-- Windshaper: Horde, as the sim's class/race table lists them).
local RACE_NAMES = {
	Human = "Human", Dwarf = "Dwarf", NightElf = "Night Elf", Gnome = "Gnome",
	Orc = "Orc", Scourge = "Undead", Tauren = "Tauren", Troll = "Troll", BloodElf = "Blood Elf",
}

-- Skill line ID -> the sim's profession name (ui/sim/proto/names.ts professionNames).
local PROFESSION_NAMES = {
	[171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering", [182] = "Herbalism",
	[773] = "Inscription", [755] = "Jewelcrafting", [165] = "Leatherworking", [186] = "Mining", [393] = "Skinning",
	[197] = "Tailoring",
}

--------------------------------------------------------------------------------
-- Reading the character
--------------------------------------------------------------------------------

local function RaceName()
	local name, file = UnitRace("player")
	name, file = tostring(name or ""), tostring(file or "")
	if RACE_NAMES[file] then return RACE_NAMES[file] end
	local lower = (name .. " " .. file):lower()
	if lower:find("high order", 1, true) then return "High Order Skyborne" end
	if lower:find("windshaper", 1, true) then return "Windshaper Skyborne" end
	if lower:find("skyborne", 1, true) then
		return UnitFactionGroup("player") == "Alliance" and "High Order Skyborne" or "Windshaper Skyborne"
	end
	return name
end

-- A number the API gave, or 0 for nil (an empty profession slot, no rank).
local function Num(value)
	return type(value) == "number" and value or 0
end

local function Professions()
	local list = {}
	if not (GetProfessions and GetProfessionInfo) then return list end
	local prof1, prof2 = GetProfessions()
	for _, index in ipairs({ Num(prof1), Num(prof2) }) do
		if index > 0 then
			local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
			local name = PROFESSION_NAMES[skillLine]
			if name then list[#list + 1] = { name = name, level = Num(rank) } end
		end
	end
	return list
end

-- "item:6:7:8" -> { 6, 7, 8 }; empty fields read as 0.
local function LinkFields(link)
	local body = type(link) == "string" and link:match("item:([%-%d:]*)")
	if not body then return nil end
	local fields = {}
	for field in (body .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = tonumber(field) or 0 end
	return fields
end

-- One equipped item as the sim's ItemSpec, or nil for an empty slot.
local function ItemSpec(slot)
	local fields = LinkFields(GetInventoryItemLink("player", slot))
	local id = fields and fields[1] or 0
	if id <= 0 then return nil end
	local spec = { id = id }
	if (fields[2] or 0) > 0 then spec.enchant = fields[2] end
	local gems, anyGem = {}, false
	for i = 3, 6 do
		gems[#gems + 1] = fields[i] or 0
		if (fields[i] or 0) > 0 then anyGem = true end
	end
	if anyGem then
		while gems[#gems] == 0 do gems[#gems] = nil end
		spec.gems = gems
	end
	if (fields[7] or 0) ~= 0 then spec.random_suffix = fields[7] end
	return spec
end

local function ActiveConfigID()
	local info = C_SpecializationInfo
	if info and info.GetCombatConfigIDForSpecGroup and info.GetActiveSpecGroup then
		local configID = info.GetCombatConfigIDForSpecGroup(info.GetActiveSpecGroup() or 1)
		if configID then return configID end
	end
	if C_ClassTalents and C_ClassTalents.GetActiveConfigID then return C_ClassTalents.GetActiveConfigID() end
end

-- Points spent per trait definition ID, and how many were spent in all; nil when the client gives no talent config.
local function SpentByDefinition()
	if not (C_Traits and C_Traits.GetConfigInfo and C_Traits.GetTreeNodes) then return nil end
	local configID = ActiveConfigID()
	local config = configID and C_Traits.GetConfigInfo(configID)
	if not (config and config.treeIDs) then return nil end
	local spent, total = {}, 0
	for _, treeID in ipairs(config.treeIDs) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local node = C_Traits.GetNodeInfo(configID, nodeID)
			local entry = node and node.activeEntry
			local rank = Num(entry and entry.rank)
			if rank > 0 then
				local entryInfo = C_Traits.GetEntryInfo(configID, entry.entryID)
				local definitionID = entryInfo and entryInfo.definitionID
				if type(definitionID) == "number" then
					spent[definitionID] = (spent[definitionID] or 0) + rank
					total = total + rank
				end
			end
		end
	end
	return spent, total
end

-- The sim's talent string ("digits-digits-digits", trailing zeroes and dashes trimmed), how many spent points have no
-- place in the sim's trees, how many were spent, and whether the client gave a talent config at all ("" then is not
-- "no points spent").
local function TalentString(classFile)
	local spent, total = SpentByDefinition()
	local trees = ns.SimTalents and ns.SimTalents[classFile]
	if not spent or not trees then return "", 0, total or 0, false end
	local placed, parts = 0, {}
	for treeIndex, tree in ipairs(trees) do
		local digits = {}
		for talentIndex, definitionID in ipairs(tree) do
			local points = math.min(spent[definitionID] or 0, 9)
			placed = placed + points
			digits[talentIndex] = tostring(points)
		end
		parts[treeIndex] = (table.concat(digits):gsub("0+$", ""))
	end
	return (table.concat(parts, "-"):gsub("%-+$", "")), total - placed, total, true
end

-- For the sim snapshot (Modules/Tools/SimSnapshot.lua) and For me's personal weights: the sim's talent string now, and
-- the worn gear as one string - per slot in the sim's order "id:enchant:bonus.bonus" ("-" for an empty slot). The
-- bonus IDs are the link's (on Forever a random suffix is a bonus ID, docs/FOREVER-RULEBOOK.md "Item links: random
-- suffixes are bonus IDs"): field 13 is how many, the IDs follow.
Export.SLOTS = SLOTS
Export.LinkFields = LinkFields
-- nil while the client gives no talent config (traits not loaded yet, or a class the sim has no trees for).
function Export.Talents()
	local _, classFile = UnitClass("player")
	local text, _, _, ready = TalentString(classFile)
	if not ready then return nil end
	return text
end
function Export.SlotSignature(link)
	local fields = LinkFields(link)
	local id = fields and fields[1] or 0
	if id <= 0 then return "-" end
	local bonus = {}
	for i = 14, 13 + math.min(fields[13] or 0, 16) do bonus[#bonus + 1] = tostring(fields[i] or 0) end
	return id .. ":" .. (fields[2] or 0) .. ":" .. table.concat(bonus, ".")
end
function Export.GearSignature()
	local parts = {}
	for i, slot in ipairs(SLOTS) do parts[i] = Export.SlotSignature(GetInventoryItemLink("player", slot)) end
	return table.concat(parts, ",")
end

--------------------------------------------------------------------------------
-- JSON
--------------------------------------------------------------------------------

local function Quote(text)
	return '"' .. tostring(text):gsub('[%c"\\]', function(c)
		if c == '"' or c == "\\" then return "\\" .. c end
		return ("\\u%04x"):format(c:byte())
	end) .. '"'
end

-- Fields in a fixed order, so the text reads the same every time.
local function Object(value, keys)
	local out = {}
	for _, key in ipairs(keys) do
		local field = value[key]
		if field ~= nil then
			local text
			if type(field) == "table" then
				local list = {}
				for i, n in ipairs(field) do list[i] = tostring(n) end
				text = "[" .. table.concat(list, ",") .. "]"
			elseif type(field) == "number" then
				text = tostring(field)
			else
				text = Quote(field)
			end
			out[#out + 1] = Quote(key) .. ":" .. text
		end
	end
	return "{" .. table.concat(out, ",") .. "}"
end

-- The export as JSON, plus a summary for the window: { class, level, items, talentPoints, unplaced }.
function Export.Build()
	local _, classFile = UnitClass("player")
	local talents, unplaced, talentPoints = TalentString(classFile)
	local professions = {}
	for i, prof in ipairs(Professions()) do professions[i] = Object(prof, { "name", "level" }) end
	local items, count = {}, 0
	for i, slot in ipairs(SLOTS) do
		local spec = ItemSpec(slot)
		if spec then count = count + 1 end
		items[i] = spec and Object(spec, { "id", "enchant", "gems", "random_suffix" }) or "null"
	end
	local summary = {
		class = CLASS_NAMES[classFile] or tostring(classFile), level = Num(UnitLevel("player")),
		items = count, talentPoints = talentPoints, unplaced = unplaced,
	}
	local json = table.concat({
		"{",
		'"version":' .. Quote("SpookieUI " .. tostring(ns.VERSION)) .. ",",
		'"level":' .. summary.level .. ",",
		'"class":' .. Quote(summary.class) .. ",",
		'"race":' .. Quote(RaceName()) .. ",",
		'"professions":[' .. table.concat(professions, ",") .. "],",
		'"talents":' .. Quote(talents) .. ",",
		-- Tells the sim the talent string indexes its own Forever trees, so it may apply it.
		'"talentTrees":"forever",',
		'"gear":{"items":[',
		"  " .. table.concat(items, ",\n  "),
		"]}",
		"}",
	}, "\n")
	return json, summary
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------

local window

local function SelectAll()
	window.box:SetFocus()
	window.box:HighlightText()
	window.hint:SetText("Selected  -  press Ctrl+C")
end

local function CreateWindow()
	local f = CreateFrame("Frame", "SpookieUISimExport", UIParent)
	f:SetSize(560, 380)
	f:SetPoint("CENTER")
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:SetFrameLevel(400) -- above the options window, which is on the same strata
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	tinsert(UISpecialFrames, "SpookieUISimExport")
	Style.Solid(f, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(f, "line")

	f.title = Style.Text(f, 14, "text")
	f.title:SetPoint("TOPLEFT", 16, -14)
	f.title:SetText("Sim export")
	local close = ns.Widgets.Button(f, "Close", function() f:Hide() end)
	close:SetPoint("TOPRIGHT", -12, -10)
	local selectButton = ns.Widgets.Button(f, "Select all", SelectAll)
	selectButton:SetPoint("RIGHT", close, "LEFT", -8, 0)
	f.hint = Style.Text(f, 11, "muted")
	f.hint:SetPoint("RIGHT", selectButton, "LEFT", -12, 0)

	f.where = Style.Text(f, 12, "text")
	f.where:SetPoint("TOPLEFT", 16, -44)
	f.where:SetPoint("RIGHT", -16, 0)
	f.where:SetJustifyH("LEFT")
	f.where:SetText(("Paste it at %s: open your class, then Import > Addon."):format(SIM_SITE))
	f.summary = Style.Text(f, 11, "muted")
	f.summary:SetPoint("TOPLEFT", f.where, "BOTTOMLEFT", 0, -8)
	f.summary:SetPoint("RIGHT", -16, 0)
	f.summary:SetJustifyH("LEFT")

	local field = CreateFrame("Frame", nil, f)
	field:SetPoint("TOPLEFT", 16, -92)
	field:SetPoint("BOTTOMRIGHT", -16, 16)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(field, "line")
	local scroll = CreateFrame("ScrollFrame", nil, field, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -26, 4)
	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	box:SetWidth(490)
	box:SetTextInsets(4, 4, 4, 14) -- room under the last line, as in the chat copy window
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	box:SetScript("OnEscapePressed", function() f:Hide() end)
	-- Read only: typing puts the export back, still selected.
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput and f.json then
			self:SetText(f.json)
			self:HighlightText()
		end
	end)
	scroll:SetScrollChild(box)
	f.box, f.scroll = box, scroll
	return f
end

local function SummaryText(summary)
	local text = ("%s, level %d  ·  %d items  ·  %d talent points"):format(summary.class, summary.level, summary.items, summary.talentPoints)
	if summary.unplaced > 0 then
		local r, g, b = Style.Color("attention")
		text = text .. ("  ·  |cff%02x%02x%02x%d not in the sim's talent trees|r"):format(r * 255, g * 255, b * 255, summary.unplaced)
	end
	return text
end

Export.Show = Guard(function()
	local json, summary = Export.Build()
	if not window then window = CreateWindow() end
	window.json = json
	window.summary:SetText(SummaryText(summary))
	window.box:SetText(json)
	window.scroll:SetVerticalScroll(0)
	window:SetAlpha(0)
	window:Show()
	ns.Motion.Tween(0.2, 0, function(p) window:SetAlpha(p) end)
	-- The box takes its height a frame after SetText; select then, so Ctrl+C is all that is left.
	C_Timer.After(0, SelectAll)
end)
