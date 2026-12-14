-- Group Browser > Players first (2026-11-15; the user, 2026-11-15: "..."; "a healer often shows up and
-- you must press refresh to see them, so it's about being quick"). Research: data-sources/out/lfg-players-first-2026-11-15.md.
-- GroupBrowser.lua reads the data (GB.Entries, GB.ReadParty, GB.MissingRoles, GB.Order); this file draws and searches.
--
-- The view: while you recruit (GB.Recruiting: a listing, or leading a party that is not full), a header of ours in the
-- empty band over Blizzard's list (y -80 to -100: the switch Players first | Blizzard's list, Refresh and how old the
-- list is) and, with Players first chosen, our own list over Blizzard's list in its place (Browse.xml ScrollBox: 7, -112 to
-- -6, 40; ours from y -100 to 46 over the bottom buttons' tops), a higher frame level with an opaque background. Nothing
-- of Blizzard's is hidden, moved, sorted or written: switch to Blizzard's list and it is there as it was. Rows: class
-- icon, name in class colour, level, the roles signed up with, the comment, Whisper and Invite (solo players only).
-- Applicants: none on Forever. Blizzard_GroupFinder_VanillaStyle never calls ApplyToGroup, GetApplicants or
-- InviteApplicant and has no applicant view (the only C_LFGList calls it makes are listed in the rulebook entry); the
-- functions exist in the live dump but nobody can apply from the game's own window, so there is nothing to show.
--
-- The trace is a proof, so an answer while Blizzard's own search also ran (LFGBrowseFrame.searching seen true while ours
-- waits: Blizzard's DoSearch from its own Refresh or the window) counts as "shared", not as ours.
-- Searching: C_LFGList.Search is HasRestrictions (it needs a key or mouse press), so no timer may search. Every ask is
-- P.Ask(reason) from a press: "button" (our Refresh's OnClick), "key" (the binding Refresh group finder), "open" (the
-- view's OnShow inside the press that opened the window: the micro button, the minimap eye, the key, the tab; not when
-- Blizzard searches itself right then - it does before showing the tab after you list, LFGParentFrame_SearchActiveEntry),
-- "click" (a mouse press in the world - WorldFrame's OnMouseDown, HookScript - or on our view, with clickRefresh on).
-- Whether a HookScript'd OnMouseDown counts as the press a restricted function needs is NOT proven: each reason's asks,
-- answers, fails and blocks are counted in SpookieUIDB.groupBrowser.trace (counts only, no names; the bridge uploads the
-- file), and a block (ADDON_ACTION_BLOCKED / FORBIDDEN naming Search) or two unanswered asks turn that reason off for the
-- session, so one session settles it. Never in combat or an instance from clicks; at most one ask per MIN_GAP, none
-- while Blizzard's own search runs (LFGBrowseFrame.searching), so ours never throttles Blizzard's. The search: your
-- listing's activities and category, else Blizzard's dropdowns as they stand (read only), else nothing. Its answer is
-- Blizzard's own LFG_LIST_SEARCH_RESULTS_RECEIVED, which Blizzard's Browse handles in its own execution (it redraws its
-- list too); we only watch the list's table change.
--
-- The alert (roleAlert): when a new solo player offers a role your party lacks, a short Blizzard sound; the row lights
-- up in our view, or with the window shut a small note by the minimap's LFG eye: "Healer: Name  Lvl 24" with Invite
-- first and Whisper after it (DESIGN.md "Answers"). The first list seen when you start recruiting is taken as known.

local addonName, ns = ...
local GB = ns.GroupBrowser
if not GB then return end

local Guard = ns.Guard("group browser")
local issecretvalue = issecretvalue or function() return false end
local Plain = ns.Plain
local P = {}
GB.Players = P

local MODULE_ID = "groupBrowser"
local MIN_GAP = 1.5      -- seconds between two of our asks, and after an answer (125 ms failed "throttled", 520 ms answered)
local ANSWER_WAIT = 5    -- an ask with no answer by then counts as unanswered
local SILENT_LIMIT = 2   -- unanswered asks of one reason before it stops for the session
local WATCH_EVERY = 0.5  -- the recruiting state and the list's table, looked at twice a second while a row is on
local TOAST_TIME = 30
local FRESH_TIME = 10    -- a new arrival's row lights up when drawn within this long
local HEAD_H, ROW_H, SECTION_H = 20, 26, 22
local BODY_TOP, BODY_BOTTOM, SIDE_L, SIDE_R = 100, 46, 7, 6
local BODY_H = 535 - BODY_TOP - BODY_BOTTOM -- Browse.xml's window is 458 x 535
local ROW_PAD = 4
local ROLE_ATLAS = { TANK = "groupfinder-icon-role-micro-tank", HEALER = "groupfinder-icon-role-micro-heal",
	DAMAGER = "groupfinder-icon-role-micro-dps" }
local ROLE_WORD = { TANK = "Tank", HEALER = "Healer", DAMAGER = "Damage" }

local view = { head = nil, body = nil, heads = {}, rows = {}, items = {}, scroll = 0, groupsOpen = false,
	resultsSeen = nil, placing = false, frame = nil, age = nil }
local ask = { at = nil, answeredAt = nil, pending = nil, reason = nil, shared = false, refused = {}, silent = {} }
local watch = { frame = nil, recruiting = false, party = nil, list = nil, known = {}, fresh = {}, wait = 0 }
local ears, toast, hooked
-- Search on clicks is on (set by P.Refresh): the press hooks' first line reads only this.
local clickOn = false

local function Settings() return GB.Settings() end
local function Now() return GetTime() end

--------------------------------------------------------------------------------
-- The trace: what each kind of ask got (counts only)
--------------------------------------------------------------------------------

local function Trace(reason, what)
	local w = GB.Written()
	if type(w.trace) ~= "table" then w.trace = {} end
	local t = w.trace[reason]
	if type(t) ~= "table" then t = {} w.trace[reason] = t end
	t[what] = (t[what] or 0) + 1
	return t
end

--------------------------------------------------------------------------------
-- Asking (only from a press)
--------------------------------------------------------------------------------

function P.Ready(now)
	now = now or Now()
	if ask.at and now - ask.at < MIN_GAP then return false end
	if ask.answeredAt and now - ask.answeredAt < MIN_GAP then return false end
	return true
end

-- What to search. While the Browse tab shows: what Blizzard's dropdowns hold (read only; the player sees and chose it),
-- your listing's only when no category is chosen. With the window shut: your listing's category and activities.
function P.Target(party, frame)
	local listing = party and party.category and party.activities and #party.activities > 0
	local dropdown = frame and frame.CategoryDropdown
	local category = type(dropdown) == "table" and rawget(dropdown, "selectedCategoryID") or nil
	local open = frame and frame:IsVisible()
	if listing and (not open or type(category) ~= "number" or category <= 0) then return party.category, party.activities end
	if not open or type(category) ~= "number" or category <= 0 then return nil end
	local chosen = type(frame.ActivityDropdown) == "table" and rawget(frame.ActivityDropdown, "selectedValues") or nil
	local list = {}
	if type(chosen) == "table" then
		for _, a in ipairs(chosen) do if type(a) == "number" then list[#list + 1] = a end end
	end
	if #list == 0 and C_LFGList.GetAvailableActivities then
		local ok, all = pcall(C_LFGList.GetAvailableActivities, category)
		if ok and type(all) == "table" then
			for _, a in ipairs(all) do if type(a) == "number" then list[#list + 1] = a end end
		end
	end
	return category, #list > 0 and list or nil
end

local function Hear(on)
	if on and not ears then
		ears = CreateFrame("Frame")
		-- Upvalues only: nothing of Blizzard's is read here.
		ears:SetScript("OnEvent", function(_, event, a, b)
			if not ask.pending then return end
			local reason = ask.reason
			local frame = GB.Browse()
			if frame and frame.searching == true then ask.shared = true end
			if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
				Trace(reason, ask.shared and "shared" or "answers")
				ask.answeredAt, ask.pending = Now(), nil
				ask.silent[reason] = 0
			elseif event == "LFG_LIST_SEARCH_FAILED" then
				local t = Trace(reason, ask.shared and "sharedFails" or "fails")
				t.lastFail = Plain(a, "string") or "?"
				ask.answeredAt, ask.pending = Now(), nil
			elseif Plain(a) == addonName and type(Plain(b)) == "string" and b:find("Search", 1, true) then
				local t = Trace(reason, "blocked")
				t.lastBlocked = b
				ask.refused[reason] = true
				ask.pending = nil
			end
			if not ask.pending then Hear(false) end
		end)
		-- While ours waits (at most ANSWER_WAIT): did Blizzard's own search start too? Read only.
		ears:SetScript("OnUpdate", function()
			local frame = GB.Browse()
			if ask.pending and frame and frame.searching == true then ask.shared = true end
		end)
	end
	if not ears then return end
	ears:SetShown(on and true or false)
	for _, event in ipairs({ "LFG_LIST_SEARCH_RESULTS_RECEIVED", "LFG_LIST_SEARCH_FAILED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
		if on and C_EventUtils.IsEventValid(event) then ears:RegisterEvent(event) else ears:UnregisterEvent(event) end
	end
end

-- One search, from a press. Returns what happened: "asked", or why not.
function P.Ask(reason)
	local frame = GB.Browse()
	if not frame then return "no window" end
	if ask.refused[reason] then return "refused" end
	if frame.searching == true then return "searching" end
	local now = Now()
	if not P.Ready(now) then return "wait" end
	local category, activities = P.Target(GB.ReadParty(), frame)
	if not category then return "no category" end
	ask.at, ask.pending, ask.reason, ask.shared = now, now, reason, false
	Trace(reason, "asks")
	Hear(true)
	local ok = pcall(C_LFGList.Search, category, 0, 0, nil, false, nil, activities)
	if not ok then Trace(reason, "errors") end
	local mine = ask.pending
	C_Timer.After(ANSWER_WAIT, Guard(function()
		if ask.pending ~= mine or not mine then return end
		Trace(reason, ask.shared and "sharedSilent" or "silent")
		ask.pending = nil
		Hear(false)
		ask.silent[reason] = (ask.silent[reason] or 0) + 1
		if ask.silent[reason] >= SILENT_LIMIT and reason ~= "button" and reason ~= "key" then ask.refused[reason] = true end
	end))
	return "asked"
end

-- A press in the world or on our view: a search when clickRefresh wants one now.
function P.ClickWanted(now)
	local db = Settings()
	local mode = db.clickRefresh
	if mode ~= "listed" and mode ~= "open" then return false end
	-- with a listing only: a party leader without one is building by invites, not searching
	if not (watch.recruiting and watch.party and watch.party.listed) or ask.refused.click then return false end
	if InCombatLockdown() or (IsInInstance and IsInInstance()) then return false end
	if mode == "open" then
		local frame = GB.Browse()
		if not (frame and frame:IsVisible()) then return false end
	end
	return P.Ready(now)
end

local function OnPress()
	if P.ClickWanted(Now()) then P.Ask("click") end
end
local GuardedPress = Guard(OnPress)

local function Pressable(frame)
	frame:HookScript("OnMouseDown", function()
		if not clickOn then return end
		GuardedPress()
	end)
end

-- WorldFrame's OnMouseDown. A HookScript cannot be taken back, so it goes in only once Search on clicks is on and you
-- first recruit with a listing (never in the Off setup, never with the option off: offfree.lua), and stays until
-- /reload; its first line returns while the option is off, so off it costs one upvalue read per press.
local function HookWorld()
	if hooked or not _G.WorldFrame then return end
	hooked = true
	_G.WorldFrame:HookScript("OnMouseDown", function()
		if not clickOn then return end
		GuardedPress()
	end)
end

-- The key binding (Bindings.xml SPOOKIEUI_LFGREFRESH): a key press is a press.
BINDING_NAME_SPOOKIEUI_LFGREFRESH = "Refresh group finder"
function SpookieUI_RefreshGroupFinder()
	local result = P.Ask("key")
	if result == "no category" then ns.Print("group finder: pick a category in the Group Browser first.") end
	return result
end

--------------------------------------------------------------------------------
-- Whisper and Invite (our own buttons only)
--------------------------------------------------------------------------------

local function Whisper(entry)
	if not (entry and entry.leader) then return end
	local util = _G.ChatFrameUtil
	local send = (type(util) == "table" and util.SendTell) or _G.ChatFrame_SendTell
	if type(send) == "function" then send(entry.leader) end
end

local function Invite(entry)
	if not (entry and entry.solo and entry.leader) or issecretvalue(entry.leader) then return end
	if C_PartyInfo and C_PartyInfo.InviteUnit then C_PartyInfo.InviteUnit(entry.leader) end
end

local function ShortName(name) return name:match("^([^%-]+)") or name end

local function NameColor(class) return ns.ClassColor(class, 1, 0.82, 0) end

local function LevelText(e)
	if not e.solo then return ("%d/5"):format(e.members) end
	return e.level and ((LEVEL_ABBR or "Lvl") .. " " .. e.level) or ""
end

local function Tooltip(owner, e)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(e.leader, NameColor(e.class))
	local words = {}
	for _, role in ipairs(GB.ROLE_ORDER) do if e.roles[role] then words[#words + 1] = ROLE_WORD[role] end end
	local line = LevelText(e)
	if #words > 0 then line = line .. "  " .. table.concat(words, ", ") end
	GameTooltip:AddLine(line, 1, 1, 1)
	if e.activity then GameTooltip:AddLine(e.activity, nil, nil, nil, true) end
	if e.comment and e.comment ~= "" then GameTooltip:AddLine(e.comment, 0.8, 0.8, 0.8, true) end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- The view's frames
--------------------------------------------------------------------------------

local function SmallButton(parent, label, width)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 20)
	b:SetText(label)
	local fs = b:GetFontString()
	if fs then fs:SetFontObject("GameFontHighlightSmall") end
	return b
end

local function Light(row)
	local flash = row.flash
	local M = ns.Motion
	if not (M and M.Run) or M.reduced then
		flash:SetAlpha(0.6)
		C_Timer.After(3, function() flash:SetAlpha(0) end)
		return
	end
	M.Run(row, "flash", 0.2, 0, function(p) flash:SetAlpha(0.6 * p) end, function()
		M.Run(row, "flash", 0.4, 3, function(p) flash:SetAlpha(0.6 * (1 - p)) end)
	end)
end

local function BuildRow(body)
	local row = CreateFrame("Button", nil, body)
	row:SetSize(445 - 2 * ROW_PAD, ROW_H)
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAtlas("groupfinder-highlightbar")
	row.bg:SetPoint("TOPLEFT", 0, -1)
	row.bg:SetPoint("BOTTOMRIGHT", 0, 1)
	row.flash = row:CreateTexture(nil, "BORDER")
	row.flash:SetAtlas("groupfinder-highlightbar-yellow")
	row.flash:SetAllPoints(row.bg)
	row.flash:SetAlpha(0)
	row.class = row:CreateTexture(nil, "ARTWORK")
	row.class:SetSize(16, 16)
	row.class:SetPoint("LEFT", row, "LEFT", 4, 0)
	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.name:SetPoint("LEFT", row, "LEFT", 24, 0)
	row.name:SetWidth(94)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.level = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.level:SetPoint("LEFT", row, "LEFT", 120, 0)
	row.level:SetWidth(40)
	row.level:SetJustifyH("LEFT")
	row.level:SetWordWrap(false)
	row.icons = {}
	for i = 1, 3 do
		local icon = row:CreateTexture(nil, "ARTWORK")
		icon:SetSize(14, 14)
		icon:SetPoint("LEFT", row, "LEFT", 162 + (i - 1) * 15, 0)
		row.icons[i] = icon
	end
	row.invite = SmallButton(row, "Invite", 50)
	row.invite:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	row.whisper = SmallButton(row, "Whisper", 60)
	row.whisper:SetPoint("RIGHT", row.invite, "LEFT", -2, 0)
	row.note = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.note:SetPoint("LEFT", row, "LEFT", 210, 0)
	row.note:SetPoint("RIGHT", row.whisper, "LEFT", -6, 0)
	row.note:SetJustifyH("LEFT")
	row.note:SetWordWrap(false)
	row.note.cutWithTip = true
	row.whisper:SetScript("OnClick", Guard(function() Whisper(row.entry) end))
	row.invite:SetScript("OnClick", Guard(function() Invite(row.entry) end))
	row:SetScript("OnEnter", function(self) if self.entry then Tooltip(self, self.entry) end end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	Pressable(row)
	row:Hide()
	return row
end

local function FillRow(row, e)
	row.entry = e
	row.name:SetText(ShortName(e.leader))
	row.name:SetTextColor(NameColor(e.class))
	row.level:SetText(LevelText(e))
	if e.solo and e.class then
		row.class:SetAtlas("groupfinder-icon-class-" .. e.class:lower())
		row.class:Show()
	else
		row.class:Hide()
	end
	local n = 0
	for _, role in ipairs(GB.ROLE_ORDER) do
		if e.solo and e.roles[role] then
			n = n + 1
			row.icons[n]:SetAtlas(ROLE_ATLAS[role])
			row.icons[n]:Show()
		end
	end
	for i = n + 1, 3 do row.icons[i]:Hide() end
	row.note:SetText((e.comment and e.comment ~= "" and e.comment) or e.activity or "")
	row.invite:SetShown(e.solo)
	local fresh = watch.fresh[e.leader]
	if fresh and Now() - fresh < FRESH_TIME then
		watch.fresh[e.leader] = nil
		Light(row)
	end
	row:Show()
end

local function BuildHead(body)
	local head = CreateFrame("Button", nil, body)
	head:SetSize(445 - 2 * ROW_PAD, SECTION_H)
	head.bg = head:CreateTexture(nil, "BACKGROUND")
	head.bg:SetAtlas("common-button-list-collapseExpand")
	head.bg:SetPoint("TOPLEFT", 0, -2)
	head.bg:SetPoint("BOTTOMRIGHT", 0, 0)
	head.label = head:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	head.label:SetPoint("LEFT", head, "LEFT", 10, -1)
	head.label:SetJustifyH("LEFT")
	head.fold = head:CreateTexture(nil, "ARTWORK")
	head.fold:SetPoint("RIGHT", head, "RIGHT", -10, -1)
	head:SetScript("OnClick", Guard(function(self)
		if not self.foldable then return end
		view.groupsOpen = not view.groupsOpen
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		P.Draw()
	end))
	Pressable(head)
	head:Hide()
	return head
end

local function NeedTitle(missing)
	if missing.TANK and missing.HEALER then return "Tanks and healers" end
	if missing.TANK then return "Tanks" end
	if missing.HEALER then return "Healers" end
	return nil
end

-- The items to draw: heads and rows, in order (a pure function of GB.Order's lists).
function P.Items(need, others, groups, missing, groupsOpen)
	local items = {}
	local title = NeedTitle(missing)
	if title and #need > 0 then
		items[#items + 1] = { head = ("%s (%d)"):format(title, #need) }
		for _, e in ipairs(need) do items[#items + 1] = { entry = e } end
	end
	if #others > 0 then
		items[#items + 1] = { head = ("%s (%d)"):format(#items > 0 and "Other players" or "Players", #others) }
		for _, e in ipairs(others) do items[#items + 1] = { entry = e } end
	end
	if #groups > 0 then
		items[#items + 1] = { head = ("Groups (%d)"):format(#groups), foldable = true, open = groupsOpen }
		if groupsOpen then for _, e in ipairs(groups) do items[#items + 1] = { entry = e } end end
	end
	return items
end

local function Searching()
	local frame = GB.Browse()
	return frame and frame.searching == true
end

function P.Draw()
	local body = view.body
	if not (body and body:IsShown()) then return end
	local entries = GB.Entries()
	local party = watch.party or GB.ReadParty()
	local items = {}
	local empty
	if entries == false then
		empty = "Players show outside instances."
	else
		local missing = GB.MissingRoles(party)
		local need, others, groups = GB.Order(entries, missing, party.activities)
		items = P.Items(need, others, groups, missing, view.groupsOpen)
		if #items == 0 then empty = Searching() and (SEARCHING or "Searching...") or "Nobody is listed yet. Press Refresh." end
	end
	view.items = items
	local height = BODY_H
	view.scroll = math.max(0, math.min(view.scroll, #items - 1))
	local y, nh, nr = ROW_PAD, 0, 0
	local last = view.scroll
	for i = view.scroll + 1, #items do
		local item = items[i]
		local h = item.head and SECTION_H or ROW_H
		if y + h > height - ROW_PAD then break end
		local line
		if item.head then
			nh = nh + 1
			view.heads[nh] = view.heads[nh] or BuildHead(body)
			line = view.heads[nh]
			line.label:SetText(item.head)
			line.foldable = item.foldable
			if item.foldable then
				line.fold:SetAtlas(item.open and "common-button-list-minus" or "common-button-list-plus", true)
				line.fold:Show()
			else
				line.fold:Hide()
			end
			line:Show()
		else
			nr = nr + 1
			view.rows[nr] = view.rows[nr] or BuildRow(body)
			line = view.rows[nr]
			FillRow(line, item.entry)
		end
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", body, "TOPLEFT", ROW_PAD, -y)
		y = y + h
		last = i
	end
	for i = nh + 1, #view.heads do view.heads[i]:Hide() end
	for i = nr + 1, #view.rows do view.rows[i].entry = nil view.rows[i]:Hide() end
	local below = #items - last
	body.more:SetShown(below > 0)
	if below > 0 then body.more:SetText(("%d more below"):format(below)) end
	body.empty:SetShown(empty ~= nil)
	if empty then body.empty:SetText(empty) end
	-- The header: the switch, Refresh's state and how old the list is.
	P.DrawHead()
end

function P.DrawHead()
	local head = view.head
	if not head then return end
	local db = Settings()
	for value, tab in pairs(head.tabs) do
		local on = (db.listView == "blizzard") == (value == "blizzard")
		tab.text:SetFontObject(on and "GameFontNormalSmall" or "GameFontHighlightSmall")
		tab.mark:SetShown(on)
	end
	P.DrawAge()
end

-- Refresh's state and how old the list is: a few comparisons, the text set only when it changes.
function P.DrawAge()
	local head = view.head
	if not head then return end
	local now = Now()
	local searching = Searching()
	local ready = not searching and P.Ready(now)
	if head.refresh:IsEnabled() ~= ready then head.refresh:SetEnabled(ready) end
	local age = ask.answeredAt and math.floor(now - ask.answeredAt) or nil
	local text
	if searching then text = SEARCHING or "Searching..."
	elseif age == nil then text = ""
	elseif age < 5 then text = "Just now"
	elseif age < 60 then text = ("%d s ago"):format(age - age % 5)
	else text = ("%d min ago"):format(math.floor(age / 60)) end
	if text ~= view.age then
		view.age = text
		head.age:SetText(text)
	end
end

local function Shown()
	local db = Settings()
	local want = db.roleStrip == true and watch.recruiting
	return want, want and db.listView ~= "blizzard"
end

-- Shows or hides the header and the list by the state; our own Show never asks (only a press does).
local function UpdateShown()
	if not view.head then return end
	local head, body = Shown()
	view.placing = true
	view.head:SetShown(head)
	view.body:SetShown(body)
	view.placing = false
	if body then P.Draw() elseif head then P.DrawHead() end
end

local function Choose(value)
	if Settings().listView == value then return end
	ns.SetOption(MODULE_ID, "listView", value)
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	view.scroll = 0
	UpdateShown()
end

local function Build(frame)
	local level = frame:GetFrameLevel() + 20
	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_L, -GB.LIST_TOP)
	head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -SIDE_R, -GB.LIST_TOP)
	head:SetHeight(HEAD_H)
	head:SetFrameLevel(level)
	head:EnableMouse(true)
	-- The switch: Players first | Blizzard's list, two small tabs at the left.
	head.tabs = {}
	local x = 2
	for _, spec in ipairs({ { "players", "Players first", 92 }, { "blizzard", "Blizzard's list", 96 } }) do
		local value = spec[1]
		local tab = CreateFrame("Button", nil, head)
		tab:SetSize(spec[3], HEAD_H)
		tab:SetPoint("LEFT", head, "LEFT", x, 0)
		x = x + spec[3] + 2
		tab.mark = tab:CreateTexture(nil, "BACKGROUND")
		tab.mark:SetAtlas("groupfinder-highlightbar-yellow")
		tab.mark:SetAlpha(0.6)
		tab.mark:SetAllPoints()
		tab.text = tab:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		tab.text:SetPoint("CENTER")
		tab.text:SetText(spec[2])
		tab:SetScript("OnClick", Guard(function() Choose(value) end))
		head.tabs[value] = tab
	end
	head.refresh = SmallButton(head, REFRESH or "Refresh", 70)
	head.refresh:SetPoint("RIGHT", head, "RIGHT", -2, 0)
	head.refresh:SetScript("OnClick", Guard(function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		P.Ask("button")
		P.DrawHead()
	end))
	head.refresh:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(LFG_LIST_SEARCH_AGAIN or "Search again", 1, 1, 1)
		GameTooltip:AddLine("Any key: Key Bindings > AddOns > SpookieUI > Refresh group finder.", 0.8, 0.8, 0.8, true)
		GameTooltip:Show()
	end)
	head.refresh:SetScript("OnLeave", function() GameTooltip:Hide() end)
	head.age = head:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	head.age:SetPoint("RIGHT", head.refresh, "LEFT", -6, 0)
	head.age:SetJustifyH("RIGHT")
	-- The view opens inside the press that opened the window: one search then, unless Blizzard searches itself.
	head:SetScript("OnShow", Guard(function()
		if view.placing then return end
		if Settings().listView ~= "blizzard" and not Searching() then P.Ask("open") end
	end))
	Pressable(head)
	head:Hide()

	local body = CreateFrame("Frame", nil, frame)
	-- The window's size is fixed (Browse.xml 458 x 535): a set height, so the rows that fit are known at once.
	body:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_L, -BODY_TOP)
	body:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -SIDE_R, -BODY_TOP)
	body:SetHeight(BODY_H)
	body:SetFrameLevel(level)
	body:EnableMouse(true)
	body:EnableMouseWheel(true)
	body.bg = body:CreateTexture(nil, "BACKGROUND")
	body.bg:SetAtlas("groupfinder-background")
	body.bg:SetAllPoints()
	body.empty = body:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	body.empty:SetPoint("TOP", body, "TOP", 0, -40)
	body.empty:SetWidth(300)
	body.more = body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	body.more:SetPoint("BOTTOM", body, "BOTTOM", 0, 2)
	body.more:Hide()
	body:SetScript("OnMouseWheel", Guard(function(_, delta)
		local before = view.scroll
		view.scroll = math.max(0, math.min(view.scroll - delta * 3, #view.items - 1))
		if view.scroll ~= before then P.Draw() end
	end))
	Pressable(body)
	body:Hide()
	view.head, view.body, view.frame = head, body, frame
end

-- GroupBrowser.lua's Place: the frames once the window's addon is loaded (built the first time the view is on).
function P.Place(frame, db)
	if db.roleStrip == true and not view.head then Build(frame) end
	P.Refresh(db)
end

-- Whether our list covers Blizzard's (its empty-list line then stays hidden).
function P.Covers() return view.body ~= nil and view.body:IsShown() end

-- The browse looker's step (five times a second while the tab shows).
-- The list is drawn again only when Blizzard's list holds a new table (a new answer; a delisting in place shows at the
-- next answer, and Invite on it does nothing harmful); a new answer keeps where you scrolled to. Between answers only
-- the age and Refresh's state.
function P.Look()
	if not (view.body and view.body:IsShown()) then
		if view.head and view.head:IsShown() then P.DrawAge() end
		return
	end
	local frame = GB.Browse()
	local results = frame and frame.results
	if results ~= view.resultsSeen then
		view.resultsSeen = results
		P.Draw()
	else
		P.DrawAge()
	end
end

--------------------------------------------------------------------------------
-- The alert: a sound, the row lit, or a note by the minimap's eye
--------------------------------------------------------------------------------

local function PlayAlert()
	local kit = SOUNDKIT and (SOUNDKIT.UI_GROUP_FINDER_RECEIVE_APPLICATION or SOUNDKIT.READY_CHECK)
	if not kit then return end
	local willPlay = PlaySound(kit)
	if willPlay == false and SOUNDKIT.READY_CHECK and kit ~= SOUNDKIT.READY_CHECK then PlaySound(SOUNDKIT.READY_CHECK) end
end

local function HideToast() if toast then toast:Hide() end end

-- Beside the minimap's LFG eye (QueueStatusButton on this client), else under the minimap: its place copied, never
-- anchored to Blizzard's frame.
local function PlaceToast()
	toast:ClearAllPoints()
	local function Scale(frame)
		local value = frame:GetEffectiveScale()
		return (type(value) == "number" and value > 0) and value or 1
	end
	local scale = Scale(UIParent)
	for _, spec in ipairs({ { _G.QueueStatusButton, "eye" }, { _G.Minimap, "minimap" } }) do
		local anchor = spec[1]
		if type(anchor) == "table" and anchor.IsVisible and anchor:IsVisible() then
			local ok, left, bottom, width, height = pcall(anchor.GetRect, anchor)
			if ok and type(left) == "number" and not issecretvalue(left) then
				local k = Scale(anchor) / scale
				if spec[2] == "eye" then
					toast:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", left * k - 4, (bottom + height) * k)
				else
					toast:SetPoint("TOP", UIParent, "BOTTOMLEFT", (left + width / 2) * k, bottom * k - 8)
				end
				return
			end
		end
	end
	toast:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -260)
end

local function BuildToast()
	toast = CreateFrame("Frame", "SpookieUIGroupFinderToast", UIParent)
	toast:SetFrameStrata("HIGH")
	toast:SetSize(270, 74)
	toast:SetClampedToScreen(true)
	toast:EnableMouse(true)
	if C_Texture.GetAtlasInfo("UI-DialogBox-Background-Dark") and C_Texture.GetAtlasInfo("UI-DiamondDialogBox-Border") then
		local fill = toast:CreateTexture(nil, "BACKGROUND", nil, -7)
		fill:SetAtlas("UI-DialogBox-Background-Dark")
		fill:SetPoint("TOPLEFT", 7, -7)
		fill:SetPoint("BOTTOMRIGHT", -7, 7)
		local border = toast:CreateTexture(nil, "BACKGROUND", nil, -4)
		border:SetAtlas("UI-DiamondDialogBox-Border")
		border:SetAllPoints()
	else
		CreateFrame("Frame", nil, toast, "DialogBorderTemplate"):SetAllPoints()
	end
	toast.role = toast:CreateTexture(nil, "ARTWORK")
	toast.role:SetSize(16, 16)
	toast.role:SetPoint("TOPLEFT", toast, "TOPLEFT", 16, -14)
	toast.text = toast:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	toast.text:SetPoint("LEFT", toast.role, "RIGHT", 4, 0)
	toast.text:SetPoint("RIGHT", toast, "RIGHT", -30, 0)
	toast.text:SetJustifyH("LEFT")
	toast.text:SetWordWrap(false)
	toast.close = CreateFrame("Button", nil, toast, "UIPanelCloseButton")
	toast.close:SetSize(24, 24)
	toast.close:SetPoint("TOPRIGHT", toast, "TOPRIGHT", -4, -4)
	toast.close:SetScript("OnClick", Guard(HideToast))
	-- Invite first, on the left, in the popup's gold; Whisper after it (DESIGN.md 4 "Answers").
	toast.answers = ns.Widgets.Answers(toast, { look = "dialog", main = "Invite", other = "Whisper", width = 104, height = 21,
		onMain = Guard(function() Invite(toast.entry) HideToast() end),
		onOther = Guard(function() Whisper(toast.entry) HideToast() end) })
	toast.answers:SetPoint("BOTTOM", toast, "BOTTOM", 0, 14)
	toast:SetScript("OnUpdate", function(self, elapsed)
		self.left = (self.left or 0) - elapsed
		if self.left <= 0 then self:Hide() end
	end)
	toast:Hide()
end

local function ShowToast(e, missing)
	if not toast then BuildToast() end
	local role
	for _, r in ipairs({ "HEALER", "TANK" }) do if missing[r] and e.roles[r] then role = r break end end
	role = role or "HEALER"
	toast.entry = e
	toast.role:SetAtlas(ROLE_ATLAS[role])
	local r, g, b = NameColor(e.class)
	local level = e.level and ("  |cffb0b0b0" .. (LEVEL_ABBR or "Lvl") .. " " .. e.level .. "|r") or ""
	toast.text:SetText(("%s: |cff%02x%02x%02x%s|r%s"):format(ROLE_WORD[role], math.floor(r * 255), math.floor(g * 255), math.floor(b * 255), ShortName(e.leader), level))
	toast.answers:Set("Invite", "Whisper")
	toast.left = TOAST_TIME
	PlaceToast()
	toast:Show()
end

-- A new answer: who is new among the solo players offering a role you lack (a pure step over the known set).
function P.NewArrivals(entries, missing, known)
	local new = {}
	for _, e in ipairs(entries) do
		if e.solo then
			if not known[e.leader] and GB.Offers(e, missing) > 0 then new[#new + 1] = e end
			known[e.leader] = true
		end
	end
	return new
end

local function OnAnswer(baseline)
	local entries = GB.Entries()
	if entries == false then return end
	local party = watch.party
	local missing = GB.MissingRoles(party)
	local new = P.NewArrivals(entries, missing, watch.known)
	if baseline or #new == 0 or not party.listed or Settings().roleAlert ~= true or InCombatLockdown() then return end
	local need = GB.Order(new, missing, party.activities)
	for _, e in ipairs(need) do watch.fresh[e.leader] = Now() end
	PlayAlert()
	local frame = GB.Browse()
	if view.body and view.body:IsVisible() then
		P.Draw()
	elseif not (frame and frame:IsVisible()) then
		ShowToast(need[1], missing)
	end
end

--------------------------------------------------------------------------------
-- The watch: twice a second while a row is on - are you recruiting, did a new list arrive
--------------------------------------------------------------------------------

local function Step()
	local party = GB.ReadParty()
	local recruiting = GB.Recruiting(party)
	watch.party = party
	local frame = GB.Browse()
	local results = frame and frame.results
	if recruiting and party.listed and clickOn then HookWorld() end
	if recruiting ~= watch.recruiting then
		watch.recruiting = recruiting
		watch.known, watch.fresh = {}, {}
		watch.list = results
		if recruiting then
			OnAnswer(true) -- the list as it stands is known
		else
			HideToast()
		end
		view.scroll = 0
		UpdateShown()
		return
	end
	if recruiting and results ~= watch.list then
		watch.list = results
		ask.answeredAt = ask.answeredAt and math.max(ask.answeredAt, Now()) or Now()
		OnAnswer(false)
	end
	if toast and toast:IsShown() and frame and frame:IsVisible() then HideToast() end
end
P.Step = Step

local function WatchWanted(db)
	return GB.FinderLoaded() and (db.roleStrip == true or db.roleAlert == true or (db.clickRefresh ~= nil and db.clickRefresh ~= "off"))
end

-- The settings changed (and at login, once the window's addon is loaded): the watch on or off, our frames by the state.
function P.Refresh(db)
	db = db or Settings()
	local want = WatchWanted(db)
	if want and not watch.frame then
		watch.frame = CreateFrame("Frame", nil, UIParent)
		watch.frame:SetScript("OnUpdate", Guard(function(_, elapsed)
			watch.wait = watch.wait - elapsed
			if watch.wait > 0 then return end
			watch.wait = WATCH_EVERY
			Step()
		end))
	end
	if watch.frame then watch.frame:SetShown(want) end
	if not want then
		watch.recruiting = false
		HideToast()
		Hear(false)
	end
	if db.roleAlert ~= true then HideToast() end
	clickOn = want and (db.clickRefresh == "listed" or db.clickRefresh == "open")
	if clickOn and watch.recruiting and watch.party and watch.party.listed then HookWorld() end
	UpdateShown()
end

-- docs/harness/groupbrowser.lua
function P.ForTest()
	return { view = view, ask = ask, watch = watch, toast = function() return toast end, ears = function() return ears end,
		hooked = function() return hooked end, gap = MIN_GAP, answerWait = ANSWER_WAIT, step = Step, look = P.Look }
end
