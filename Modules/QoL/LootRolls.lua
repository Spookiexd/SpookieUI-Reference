-- Loot roll choices (Interface > Loot, key rollChoices; the user 2026-12-03, from a screenshot: a number beside each
-- roll button, and the names under the pointer). On Blizzard's roll frame a number sits on Need, Greed and Pass: how
-- many of your group chose it. Pointing at a button names them, and who has not chosen yet.
--
-- Facts (Blizzard's source for client 1.60.1, Blizzard_UIPanels_Game/Mainline/GroupLootFrame.lua + .xml):
--   * GroupLootFrame1..4 (MKBGroupLootFrameTemplate) hold rollID and LootButtonContainer with NeedButton, PassButton,
--     GreedButton and TransmogButton (in Greed's place when the item can be rolled for its look). There is no
--     Disenchant button on Forever. A button is 32 x 32; its OnEnter sets GameTooltip's title (tooltipText) and, when
--     it cannot be pressed, its reason in red. Your own choice takes the frame away (CANCEL_LOOT_ROLL).
--   * Two sources say what the others chose:
--       - the loot chat lines [LIVE, reports 2026-11-10, a green from trash in Razorfen Kraul]: LOOT_ROLL_NEED,
--         LOOT_ROLL_GREED, LOOT_ROLL_PASSED ("[Loot]: Notrox Vonstekt has selected Greed for: [Armor Piercer]"), read
--         with patterns made from the client's own strings; the name is the first text argument, the item the last;
--       - Blizzard's loot history [SRC, not seen live for a trash drop]: LOOT_HISTORY_UPDATE_DROP(encounterID,
--         lootListKey) -> C_LootHistory.GetSortedInfoForDrop: rollInfos with playerName, playerClass (class file),
--         state (Enum.EncounterLootDropRollState: 0/1 Need, 2 Transmog, 3 Greed, 4 NoRoll, 5 Pass), isSelf. It names
--         exactly who may roll, so "not chosen yet" is exact. When a drop answers with names it is used alone;
--         otherwise the chat lines, and "not chosen yet" is the rest of your group.
--     A roll and a history drop (or a chat line) meet on the item's ID: the oldest open roll of that item.
--   * Every payload may be secret in an instance (rulebook section 6): each is checked before any string work, and a
--     secret line or name is left out.
-- Look: the number is Blizzard's stack count font (NumberFontNormal) at the button's bottom right, on a frame of ours
-- that is a child of the button (kept in a weak table; it ignores the button's 0.35 alpha so it stays readable on a
-- button you cannot press). No number for nobody. Nothing of Blizzard's is written, moved or sized; the tooltip is
-- GameTooltip, with our lines after Blizzard's.

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("loot rolls")

local R = {}
ns.LootRolls = R

local LIFE = 330 -- seconds a roll or a history drop is kept without an end (a roll runs a few minutes at most)
local BUTTONS = { need = "NeedButton", greed = "GreedButton", pass = "PassButton", transmog = "TransmogButton" }
local STATE = { [0] = "need", [1] = "need", [2] = "transmog", [3] = "greed", [5] = "pass" } -- 4 (NoRoll): not chosen yet
-- The chat lines of the others' choices: the client's string, the choice.
local LINES = {
	{ "LOOT_ROLL_PASSED_AUTO", "pass" }, { "LOOT_ROLL_PASSED_AUTO_FEMALE", "pass" },
	{ "LOOT_ROLL_NEED", "need" }, { "LOOT_ROLL_GREED", "greed" }, { "LOOT_ROLL_PASSED", "pass" },
}
local EVENTS = { "START_LOOT_ROLL", "CANCEL_LOOT_ROLL", "CANCEL_ALL_LOOT_ROLLS", "CHAT_MSG_LOOT", "LOOT_HISTORY_UPDATE_DROP",
	"GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }

local db
local events = CreateFrame("Frame", "SpookieUILootRolls") -- named for the UI simulator (docs/tools/uisim/scenarios/lootrolls.json)
local records = {} -- rollID -> { id, item, at, picks = { [name] = choice }, order = { name, ... }, drop }
local drops = {} -- "encounterID:lootListKey" -> { item, at, rolls = { { name, class, choice }, ... }, rec, done }
local group = {} -- the others in your group: { name, full, class }, the last good read
local counts = setmetatable({}, { __mode = "k" }) -- Blizzard's roll button -> our number
local place = setmetatable({}, { __mode = "k" }) -- Blizzard's roll button -> { frame = its roll frame, choice = }
local hookedFrames = setmetatable({}, { __mode = "k" })
local patterns

local function On() return db and db.rollChoices and true or false end

local function Now() return Plain(GetTime(), "number") or 0 end

local function ItemID(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

-- A field of a table the client gave us (the read itself can throw on a secret), of Lua type kind when given.
local function Field(tbl, key, kind)
	return Plain(Call(function() return tbl[key] end), kind)
end

--------------------------------------------------------------------------------
-- Chat lines
--------------------------------------------------------------------------------

-- A client format string ("... %s has selected Need for: %s", also "%2$s ... %1$s") as a Lua pattern, and which
-- capture is the name (the first text argument) and which the item (the last). nil for a string without two.
local function Pattern(format)
	if type(format) ~= "string" or format == "" then return nil end
	local args, n = {}, 0
	local p = format:gsub("%%(%d?)%$?([sd])", function(pos, kind)
		n = n + 1
		args[n] = { arg = tonumber(pos) or n, text = kind == "s" }
		return kind == "s" and "\1" or "\2"
	end)
	p = p:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")
	p = p:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
	local nameAt, itemAt
	for capture, a in ipairs(args) do
		if a.text then
			if not nameAt or a.arg < args[nameAt].arg then nameAt = capture end
			if not itemAt or a.arg > args[itemAt].arg then itemAt = capture end
		end
	end
	if not nameAt or nameAt == itemAt then return nil end
	return "^" .. p .. "$", nameAt, itemAt
end
R.Pattern = Pattern

local function Patterns()
	if patterns then return patterns end
	patterns = {}
	for _, line in ipairs(LINES) do
		local p, nameAt, itemAt = Pattern(rawget(_G, line[1]))
		if p then patterns[#patterns + 1] = { p, line[2], nameAt, itemAt } end
	end
	return patterns
end

-- name, choice, item ID of a loot chat line that says another player's choice.
local function ReadLine(message)
	message = Plain(message, "string")
	if not message then return nil end
	for _, entry in ipairs(Patterns()) do
		local captures = { message:match(entry[1]) }
		if captures[1] then
			local name, item = captures[entry[3]], ItemID(captures[entry[4]])
			if name and name ~= "" and item then return name, entry[2], item end
			return nil
		end
	end
	return nil
end
R.ReadLine = ReadLine

--------------------------------------------------------------------------------
-- Rolls, history drops and the group
--------------------------------------------------------------------------------

-- The oldest of a list's entries that test passes.
local function Oldest(list, test)
	local best
	for _, entry in pairs(list) do
		if test(entry) and (not best or entry.at < best.at or (entry.at == best.at and (entry.id or 0) < (best.id or 0))) then best = entry end
	end
	return best
end

local function Join(rec, drop)
	rec.drop = drop
	drop.rec = rec
end

local function Record(rollID)
	local rec = records[rollID]
	if rec then return rec end
	local item = ItemID(Plain(Call(GetLootRollItemLink, rollID), "string"))
	if not item then return nil end
	rec = { id = rollID, item = item, at = Now(), picks = {}, order = {} }
	records[rollID] = rec
	-- its history drop may have answered first
	local drop = Oldest(drops, function(d) return d.item == item and not d.rec and not d.done end)
	if drop then Join(rec, drop) end
	return rec
end

local function Close(rollID)
	local rec = records[rollID]
	if not rec then return end
	if rec.drop then rec.drop.rec, rec.drop.done = nil, true end
	records[rollID] = nil
end

local function Prune()
	local now = Now()
	for id, rec in pairs(records) do if now - rec.at > LIFE then Close(id) end end
	for key, drop in pairs(drops) do if now - drop.at > LIFE then drops[key] = nil end end
end

local function ReadGroup()
	local units = {}
	if IsInRaid and Plain(IsInRaid()) then
		for i = 1, 40 do units[#units + 1] = "raid" .. i end
	else
		for i = 1, 4 do units[#units + 1] = "party" .. i end
	end
	local list = {}
	for _, unit in ipairs(units) do
		if Plain(Call(UnitExists, unit)) and Plain(Call(UnitIsUnit, unit, "player")) == false then
			local name, realm = Call(UnitName, unit)
			name, realm = Plain(name, "string"), Plain(realm, "string")
			if name and name ~= "" then
				local _, class = Call(UnitClass, unit)
				list[#list + 1] = { name = name, full = (realm and realm ~= "") and (name .. "-" .. realm) or nil, class = Plain(class, "string") }
			end
		end
	end
	-- Names can be secret inside an instance: an empty read while still in a group keeps the last good one.
	if #list > 0 or not (IsInGroup and Plain(IsInGroup())) then group = list end
end

local function Member(name)
	for _, member in ipairs(group) do
		if member.name == name or member.full == name then return member end
	end
	return nil
end

-- A roll's choices: { need = { { name, class }, ... }, greed = , pass = , transmog = , waiting = }.
local function View(rec)
	local view = { need = {}, greed = {}, pass = {}, transmog = {}, waiting = {} }
	local rolls = rec.drop and rec.drop.rolls
	if rolls and #rolls > 0 then
		for _, roll in ipairs(rolls) do
			local list = view[roll.choice or "waiting"]
			list[#list + 1] = { name = roll.name, class = roll.class }
		end
		return view
	end
	local chosen = {}
	for _, name in ipairs(rec.order) do
		local member = Member(name)
		local list = view[rec.picks[name]]
		list[#list + 1] = { name = name, class = member and member.class }
		if member then chosen[member] = true end
	end
	for _, member in ipairs(group) do
		if not chosen[member] then view.waiting[#view.waiting + 1] = { name = member.name, class = member.class } end
	end
	return view
end
R.View = View

--------------------------------------------------------------------------------
-- The numbers and the tooltip
--------------------------------------------------------------------------------

local function Count(button)
	local count = counts[button]
	if count then return count end
	count = CreateFrame("Frame", nil, button)
	count:SetAllPoints(button)
	count:SetFrameLevel(button:GetFrameLevel() + 2)
	count:SetIgnoreParentAlpha(true)
	local text = count:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	text:SetPoint("BOTTOMRIGHT", count, "BOTTOMRIGHT", -1, 3)
	text:SetJustifyH("RIGHT")
	count.text = text
	counts[button] = count
	return count
end

local function FrameView(frame)
	if not On() then return nil end
	local rollID = Plain(frame.rollID, "number")
	local rec = rollID and Record(rollID)
	return rec and View(rec)
end

local function AddNames(list)
	for _, who in ipairs(list) do
		GameTooltip:AddLine(who.name, ns.ClassColor(who.class, 1, 1, 1))
	end
end

-- Our lines under Blizzard's own on a roll button's tooltip.
local function AddLines(button)
	local at = place[button]
	local view = at and FrameView(at.frame)
	if not view then return false end
	local list = view[at.choice]
	if #list == 0 then GameTooltip:AddLine("Nobody yet", 0.5, 0.5, 0.5) else AddNames(list) end
	if #view.waiting > 0 then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Not chosen yet (" .. #view.waiting .. ")", 1, 0.82, 0)
		AddNames(view.waiting)
	end
	return true
end

local function OnEnter(button)
	if not GameTooltip:IsOwned(button) then return end
	if AddLines(button) then GameTooltip:Show() end
end

-- The tooltip under the pointer again after a choice came in: Blizzard's own lines (GroupLootFrame.xml,
-- LootRollButtonTemplate OnEnter), then ours.
local function RefreshTip()
	for button in pairs(place) do
		if GameTooltip:IsOwned(button) and button:IsVisible() then
			local title = Plain(button.tooltipText, "string")
			if not title then return end
			GameTooltip:ClearLines()
			GameTooltip_SetTitle(GameTooltip, title)
			local reason = Plain(button.reason, "string")
			if reason and not button:IsEnabled() then GameTooltip:AddLine(reason, 1, 0.125, 0.125, true) end
			AddLines(button)
			GameTooltip:Show()
			return
		end
	end
end

local function Paint()
	for frame in pairs(hookedFrames) do
		local view = frame:IsShown() and FrameView(frame) or nil
		local container = frame.LootButtonContainer
		for choice, key in pairs(BUTTONS) do
			local button = type(container) == "table" and container[key]
			if button then
				local n = view and #view[choice] or 0
				if n > 0 then
					local count = Count(button)
					count.text:SetText(n)
					count:Show()
				elseif counts[button] then
					counts[button]:Hide()
				end
			end
		end
	end
	if On() then RefreshTip() end
end
R.Paint = Guard(Paint)

local hookNoted
local function HookFrames()
	for i = 1, 4 do
		local frame = rawget(_G, "GroupLootFrame" .. i)
		local container = type(frame) == "table" and frame.LootButtonContainer
		if type(container) == "table" and not hookedFrames[frame] then
			hookedFrames[frame] = true
			if not hookNoted then
				hookNoted = true
				ns.Features.Hooked({ "lootRollChoices" }, On)
			end
			frame:HookScript("OnShow", R.Paint)
			for choice, key in pairs(BUTTONS) do
				local button = container[key]
				if button then
					place[button] = { frame = frame, choice = choice }
					button:HookScript("OnEnter", Guard(OnEnter))
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local function OnLine(message)
	local name, choice, item = ReadLine(message)
	if not name then return end
	local rec = Oldest(records, function(r) return r.item == item and not r.picks[name] end)
	if not rec then return end
	rec.picks[name] = choice
	rec.order[#rec.order + 1] = name
	Paint()
end

local function OnDrop(encounterID, listKey)
	encounterID, listKey = Plain(encounterID, "number"), Plain(listKey, "number")
	if not (encounterID and listKey and C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
	local info = Plain(Call(C_LootHistory.GetSortedInfoForDrop, encounterID, listKey), "table")
	if not info then return end
	local item = ItemID(Field(info, "itemHyperlink", "string"))
	local list = Field(info, "rollInfos", "table")
	if not (item and list) then return end
	local key = encounterID .. ":" .. listKey
	local drop = drops[key]
	if not drop then
		drop = { item = item, at = Now() }
		drops[key] = drop
	end
	drop.rolls = {}
	for _, roll in ipairs(list) do
		local name, state = Field(roll, "playerName", "string"), Field(roll, "state", "number")
		if name and name ~= "" and state and Field(roll, "isSelf") == false then
			drop.rolls[#drop.rolls + 1] = { name = name, class = Field(roll, "playerClass", "string"), choice = STATE[state] }
		end
	end
	if Field(info, "winner", "table") or Field(info, "allPassed") == true then drop.done = true end
	if not drop.rec and not drop.done then
		local rec = Oldest(records, function(r) return r.item == item and not r.drop end)
		if rec then Join(rec, drop) end
	end
	if drop.rec then Paint() end
end

local function OnEvent(_, event, a, b)
	if event == "START_LOOT_ROLL" then
		Prune()
		ReadGroup()
		HookFrames()
		local rollID = Plain(a, "number")
		if rollID then Record(rollID) end
		C_Timer.After(0, R.Paint) -- Blizzard's own handler may open the frame after ours ran
	elseif event == "CANCEL_LOOT_ROLL" then
		local rollID = Plain(a, "number")
		if rollID then Close(rollID) end
	elseif event == "CANCEL_ALL_LOOT_ROLLS" then
		for id in pairs(records) do Close(id) end
	elseif event == "CHAT_MSG_LOOT" then
		if next(records) then OnLine(a) end
	elseif event == "LOOT_HISTORY_UPDATE_DROP" then
		OnDrop(a, b)
	else
		ReadGroup()
		if next(records) then Paint() end
	end
end
events:SetScript("OnEvent", Guard(OnEvent))

function R.Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	if On() then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		HookFrames()
		ReadGroup()
	else
		records, drops = {}, {}
	end
	Paint()
end

-- For the harness: an event as the client sends it, the numbers, the patterns made again from the strings.
R.Event = function(event, a, b) OnEvent(events, event, a, b) end
R.Counts = function() return counts end
R.ResetPatterns = function() patterns = nil end
