-- Guide > Dungeons > Group Finder: Blizzard's own Group Browser (the Looking For Group window's middle tab), made a
-- little better in place (the user, 2026-11-15: "...").
-- Research: data-sources/out/lfg-research-2026-11-15.md, lfg-players-first-2026-11-15.md. Switches, each its own row:
--   * allLevels: the level filter off by default. Blizzard's search and its Activity list drop every activity outside
--     your level unless the CVar disableSuggestedLevelActivityFilter is on (Blizzard_LFGVanilla_ParentFrame.lua
--     LFGUtil_GetFilteredActivities, 246-268); its own switch is the gear icon's "Ignore suggested level"
--     (Blizzard_LFGVanilla_Browse.lua 1276-1288). We turn that CVar on once and never again: the player's later
--     choice in Blizzard's menu stands. Turned off here, the value from before is given back.
--   * roleStrip ("Players first", 2026-11-15; the Healers / Tanks strip beside the list before): while you have a listing
--     or lead a party that is not full, our own player list lies over Blizzard's list in its place - solo players who
--     offer a role your party lacks on top, then the other solo players, groups folded at the bottom - each with Whisper
--     and Invite, a Refresh in its header and a switch back to Blizzard's list. GroupBrowserPlayers.lua draws it; this
--     file reads the data.
--   * clickRefresh / roleAlert: the search again from your own clicks, and a sound (a toast while the window is shut)
--     when a player arrives who offers a role you lack (GroupBrowserPlayers.lua).
--   * emptyReason: one short line when the list says less than it could: under an empty list why (no category, a
--     failed search - wait N s, your level only, nobody listed); over a full one (exactly 100, the server's cap) "Showing
--     the first 100, pick a dungeon to see all".
-- Languages: 0.99.130-0.99.133 saved every offered language and showed an All languages box. Blizzard's search passes
-- languageFilter nil (Browse.lua 342-345), which never reads the saved filter, so the A/B (/probe lfglang) could not
-- tell; the box went (0.99.135) and the player's own language filter from before is given back once
-- (SpookieUIDB.groupBrowser.languages).
--
-- A solo player's roles: GetSearchResultPlayerInfo(id, 1).lfgRoles {tank, healer, dps}, the roles they signed up with,
-- as Blizzard's own solo row draws them (Browse.lua 380, 391-392). GetSearchResultMemberCounts' LEADER_ROLE_* was never
-- true in 141 recorded answers (SpookieProbe LfgTrace, 2026-11-15) and is not read. Solo = numMembers == 1 (Browse.lua
-- 373). A group never counts as "a healer" because it has one.
--
-- Not built, and why: re-sorting Blizzard's own list. Its order is LFGBrowseUtil_SortSearchResults (Browse.lua
-- 1342-1460), a fixed comparator; any other order means writing the result ids into LFGBrowseFrame.results (or the
-- ScrollBox's data provider) from addon code, and every row's click, Invite and right-click menu then runs tainted
-- (rulebook "The Group Browser's order is Blizzard's"). Hence our own rows, over the list, never in it.
--
-- What is touched of Blizzard's: nothing is hooked or written. Our frames are children of LFGBrowseFrame (so they show
-- and hide with the tab). Read only: LFGBrowseFrame.searching / searchFailed / results (its identity only),
-- CategoryDropdown.selectedCategoryID, ActivityDropdown.selectedValues, NoResultsFound:IsShown(), C_LFGList's getters.
-- Writes: one CVar while the group finder is not loaded (its cache, CVarCallbackRegistry, caches the CVar only after
-- Blizzard_GroupFinder_VanillaStyle loads: Blizzard_LFGVanilla_ParentFrame.lua 4, CvarUtil.lua OnEvent / GetCVarValue),
-- once the language filter from before (C_LFGList.SaveLanguageSearchFilter, a C call; its CVar is cached by no one), and
-- C_LFGList.Search from a press of the player's (GroupBrowserPlayers.lua says which).
-- The waiting for the window's addon: ADDON_LOADED, whose handler only asks for the next frame (the load runs inside
-- Blizzard's own PLAYER_ENTERING_WORLD handler; nothing of ours runs in it but that).

local _, ns = ...

local MODULE_ID = "groupBrowser"
local FINDER_ADDON = "Blizzard_GroupFinder_VanillaStyle"
local LEVEL_CVAR = "disableSuggestedLevelActivityFilter"
-- Seconds a failed search asks to wait before the next. NOT measured: SpookieProbe's LFG recorder keeps the smallest
-- gap that still succeeded; this follows it once it is known.
local THROTTLE_WAIT = 5
local LOOK_EVERY = 0.2
local SERVER_CAP = 100  -- a search answers at most this many results
local PARTY_SIZE = 5
-- Blizzard's own expectation of a dungeon party (Browse.lua 27-29): one tank, one healer.
local NEED = { TANK = 1, HEALER = 1 }

local Guard = ns.Guard("group browser")
local issecretvalue = issecretvalue or function() return false end
local GB = {}
ns.GroupBrowser = GB

local DEFAULTS = {
	allLevels = true,
	roleStrip = true,
	-- the search again from the player's own clicks: "off", "open" (while the window shows), "listed" (while you
	-- recruit, the window open or not)
	clickRefresh = "listed",
	roleAlert = true,
	emptyReason = true,
	-- the view's switch in its header (not an options row): "players" or "blizzard"
	listView = "players",
}

local built = { line = nil, cap = nil, looker = nil }
local loader -- the ADDON_LOADED frame, made the first time a row is on
local seen = { searching = false, failed = false, failedAt = nil }

local function Settings() return ns.GetDB(MODULE_ID) or DEFAULTS end
GB.Settings = Settings
local function AnyOn(db)
	db = db or Settings()
	return db.allLevels == true or db.roleStrip == true or db.emptyReason == true or db.roleAlert == true
		or (db.clickRefresh ~= nil and db.clickRefresh ~= "off")
end

-- What SpookieUI wrote, account-wide (the CVar and the language filter are the account's): SpookieUIDB.groupBrowser =
-- { level = "<the value before>" while our level default stands, languages = { <the saved filter before> } until it
-- is given back, trace = { counts of our searches, GroupBrowserPlayers.lua } }.
local function Written()
	if type(SpookieUIDB) ~= "table" then return {} end
	if type(SpookieUIDB.groupBrowser) ~= "table" then SpookieUIDB.groupBrowser = {} end
	return SpookieUIDB.groupBrowser
end
GB.Written = Written

local function FinderLoaded()
	local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(FINDER_ADDON)
	return loaded and true or false
end
GB.FinderLoaded = FinderLoaded

local function GetCVarPlain(name)
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	local ok, value = pcall(get, name)
	if ok and type(value) == "string" then return value end
	return nil
end

local Plain = ns.Plain

--------------------------------------------------------------------------------
-- The defaults we write once (and give back when turned off)
--------------------------------------------------------------------------------

-- The level filter: the CVar is written only while the group finder is not loaded, never in combat. Blizzard loads it
-- on every PLAYER_ENTERING_WORLD (Blizzard_Game/Camelot/EventImplementation.lua 12 SetLookingForGroupUIAvailable ->
-- Blizzard_LFGUtil/Camelot/LFGUtil.lua 4 GroupFinderVanillaStyle_LoadUI), which comes after PLAYER_LOGIN, where
-- OnEnable runs this (measured 2026-11-15: SpookieProbe LfgTrace "finder loaded at login false", report
-- 20261115-182317, its trail shows the CVar set to 1 at that login). A row turned on later waits for the next /reload;
-- a login or /reload in combat writes nothing (by the fight's end the finder is loaded).
local function ApplyLevel(db)
	local w = Written()
	if FinderLoaded() or InCombatLockdown() then return end
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	if db.allLevels == true and w.level == nil then
		w.level = GetCVarPlain(LEVEL_CVAR) or "0"
		if w.level ~= "1" then pcall(set, LEVEL_CVAR, "1") end
	elseif db.allLevels ~= true and w.level ~= nil then
		if GetCVarPlain(LEVEL_CVAR) == "1" and w.level ~= "1" then pcall(set, LEVEL_CVAR, w.level) end
		w.level = nil
	end
end

-- The language filter 0.99.130-0.99.133 saved (every offered language): the player's own from before back, once, and
-- only while ours still stands (a choice made with the old box since is left).
local function LanguagesBack()
	local w = Written()
	if type(w.languages) ~= "table" then return end
	local get = C_LFGList and C_LFGList.GetLanguageSearchFilter
	local offered = C_LFGList and C_LFGList.GetAvailableLanguageSearchFilter
	local okS, saved = pcall(get)
	local okO, list = pcall(offered)
	local ours = okS and okO and type(saved) == "table" and type(list) == "table"
	if ours then
		for _, code in ipairs(list) do if saved[code] ~= true then ours = false end end
	end
	if ours and C_LFGList.SaveLanguageSearchFilter then pcall(C_LFGList.SaveLanguageSearchFilter, w.languages) end
	w.languages = nil
end

local function Browse()
	local frame = _G.LFGBrowseFrame
	if type(frame) ~= "table" or type(frame.IsShown) ~= "function" then return nil end
	return frame
end
GB.Browse = Browse

--------------------------------------------------------------------------------
-- The line: why the list is empty, or that it is cut at the server's 100
--------------------------------------------------------------------------------

-- The line for a state (a pure function: the harness feeds it states). state: shown (Blizzard's "No results found"
-- shows), searching, failed, failedAt, now, category (the Category dropdown's value), levelFilter (only your level is
-- searched). Returns the text, or nil for no line.
function GB.Reason(state)
	if not state.shown or state.searching then return nil end
	if not state.category or state.category <= 0 then return "Pick a category to search." end
	if state.failed then
		local wait = state.failedAt and math.ceil(THROTTLE_WAIT - (state.now - state.failedAt)) or 0
		if wait > 0 then return ("The search failed. Try again in %d s."):format(wait) end
		return "The search failed. Press Refresh to try again."
	end
	if state.levelFilter then return "Only groups for your level are searched." end
	return "Nobody is listed for this right now."
end

-- The cap line: a list of exactly the server's 100.
function GB.CapText(count, searching)
	if searching or count ~= SERVER_CAP then return nil end
	return ("Showing the first %d, pick a dungeon to see all"):format(SERVER_CAP)
end

-- The state as Blizzard's Browse frame holds it (read only).
function GB.ReadState(now)
	local frame = Browse()
	if not frame then return nil end
	local text = frame.NoResultsFound
	local dropdown = frame.CategoryDropdown
	local category = type(dropdown) == "table" and rawget(dropdown, "selectedCategoryID") or nil
	local searching, failed = frame.searching == true, frame.searchFailed == true
	if searching and not seen.searching then seen.failedAt = nil end
	if failed and not seen.failed then seen.failedAt = now end
	seen.searching, seen.failed = searching, failed
	return {
		shown = type(text) == "table" and text.IsShown and text:IsShown() and true or false,
		searching = searching, failed = failed, failedAt = seen.failedAt, now = now,
		category = type(category) == "number" and category or 0,
		levelFilter = GetCVarPlain(LEVEL_CVAR) ~= "1",
	}
end

--------------------------------------------------------------------------------
-- The players' data (read only, as Blizzard's list reads it)
--------------------------------------------------------------------------------

GB.ROLE_ORDER = { "TANK", "HEALER", "DAMAGER" }
-- lfgRoles' field per role (LFGListInfoDocumentation.lua LFGRoles: tank, healer, dps)
local LFG_ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps" }

-- The result ids now, or nil when the count is secret. Returns ids, count.
local function ResultIds()
	if not (C_LFGList and C_LFGList.GetFilteredSearchResults) then return nil, 0 end
	local ok, total, ids = pcall(C_LFGList.GetFilteredSearchResults)
	if not ok or issecretvalue(total) or type(ids) ~= "table" then return nil, 0 end
	return ids, #ids
end

-- Roles from an LFGRoles table: { TANK = bool, HEALER = bool, DAMAGER = bool }, false when one is secret, nil when
-- there is no table.
function GB.RolesOf(lfg)
	if issecretvalue(lfg) then return false end
	if type(lfg) ~= "table" then return nil end
	local roles = {}
	for role, key in pairs(LFG_ROLE) do
		local v = lfg[key]
		if issecretvalue(v) then return false end
		roles[role] = v == true
	end
	return roles
end

-- A solo player's sign-up: GetSearchResultPlayerInfo(id, 1) (Blizzard's solo row), else the leader's info (the same
-- player). Returns roles (or false: secret), the info table.
local function SoloInfo(id)
	local info
	if C_LFGList.GetSearchResultPlayerInfo then
		local ok, got = pcall(C_LFGList.GetSearchResultPlayerInfo, id, 1)
		if ok and type(got) == "table" then info = got end
	end
	if not info and C_LFGList.GetSearchResultLeaderInfo then
		local ok, got = pcall(C_LFGList.GetSearchResultLeaderInfo, id)
		if ok and type(got) == "table" then info = got end
	end
	if not info then return nil, nil end
	return GB.RolesOf(info.lfgRoles), info
end

local function ActivityName(id)
	if not (id and C_LFGList.GetActivityInfoTable) then return nil end
	local ok, a = pcall(C_LFGList.GetActivityInfoTable, id)
	if not (ok and type(a) == "table") then return nil end
	local short, full = Plain(a.shortName, "string"), Plain(a.fullName, "string")
	if short and short ~= "" then return short end
	return full
end

-- One result as our list shows it, or nil (delisted, ours, unreadable) or false (a secret field: the list shows
-- nothing). { id, leader, solo, members, roles (solo only), class, level, comment, activity, activityIDs, age }.
function GB.Entry(id)
	local ok, info = pcall(C_LFGList.GetSearchResultInfo, id)
	if not ok or type(info) ~= "table" then return nil end
	local members, leader, delisted, mine = info.numMembers, info.leaderName, info.isDelisted, info.hasSelf
	if issecretvalue(members) or issecretvalue(leader) or issecretvalue(delisted) or issecretvalue(mine) then return false end
	if delisted == true or mine == true or type(leader) ~= "string" or leader == "" or type(members) ~= "number" then return nil end
	local solo = members == 1
	local roles, player
	if solo then
		roles, player = SoloInfo(id)
		if roles == false then return false end
	else
		local okL, lead = pcall(C_LFGList.GetSearchResultLeaderInfo, id)
		player = okL and type(lead) == "table" and lead or nil
	end
	local class = player and Plain(player.classFilename, "string") or nil
	local level = player and Plain(player.level, "number") or nil
	local activityIDs = {}
	if type(info.activityIDs) == "table" then
		for _, a in ipairs(info.activityIDs) do
			local plain = Plain(a, "number")
			if plain then activityIDs[#activityIDs + 1] = plain end
		end
	end
	return { id = id, leader = leader, solo = solo, members = members, roles = roles or {}, class = class, level = level,
		comment = Plain(info.comment, "string"), activity = ActivityName(activityIDs[1]), activityIDs = activityIDs,
		age = Plain(info.age, "number") or 0 }
end

-- Every listing now (not delisted, not yours), or false while anything is secret.
function GB.Entries()
	local ids = ResultIds()
	if not ids then return {} end
	local out = {}
	for _, id in ipairs(ids) do
		local entry = GB.Entry(id)
		if entry == false then return false end
		if entry then out[#out + 1] = entry end
	end
	return out
end

-- Your party as the role count needs it (read only). { inGroup, inRaid, leader, size, listed, counts (GetGroupMemberCounts:
-- TANK, HEALER, DAMAGER, NOROLE), mine (your sign-up roles, C_LFGListRoles.GetRoles), myAssigned, activities (your
-- listing's), category }.
function GB.ReadParty()
	local inGroup = IsInGroup and IsInGroup() and true or false
	local party = { inGroup = inGroup, inRaid = IsInRaid and IsInRaid() and true or false,
		leader = not inGroup or (UnitIsGroupLeader and UnitIsGroupLeader("player") and true or false),
		size = inGroup and (Plain(GetNumGroupMembers and GetNumGroupMembers(), "number") or 1) or 1,
		listed = C_LFGList and C_LFGList.HasActiveEntryInfo and C_LFGList.HasActiveEntryInfo() and true or false }
	if inGroup and GetGroupMemberCounts then
		local ok, counts = pcall(GetGroupMemberCounts)
		if ok and type(counts) == "table" then party.counts = counts end
	end
	if C_LFGListRoles and C_LFGListRoles.GetRoles then
		local ok, roles = pcall(C_LFGListRoles.GetRoles)
		if ok then party.mine = GB.RolesOf(roles) or nil end
	end
	if UnitGroupRolesAssigned then party.myAssigned = Plain(UnitGroupRolesAssigned("player"), "string") end
	if party.listed and C_LFGList.GetActiveEntryInfo then
		local ok, entry = pcall(C_LFGList.GetActiveEntryInfo)
		if ok and type(entry) == "table" and type(entry.activityIDs) == "table" then
			party.activities = {}
			for _, a in ipairs(entry.activityIDs) do
				local plain = Plain(a, "number")
				if plain then party.activities[#party.activities + 1] = plain end
			end
			local first = party.activities[1]
			if first and C_LFGList.GetActivityInfoTable then
				local okA, a = pcall(C_LFGList.GetActivityInfoTable, first)
				if okA and type(a) == "table" then party.category = Plain(a.categoryID, "number") end
			end
		end
	end
	return party
end

-- Whether you are building a group: you have a listing, or lead a party that is not full; a party member who does
-- not lead cannot invite, and a raid is not a dungeon party. A pure function of ReadParty's table.
function GB.Recruiting(party)
	if not party or party.inRaid then return false end
	if party.inGroup and (not party.leader or (party.size or 0) >= PARTY_SIZE) then return false end
	return party.listed == true or party.inGroup == true
end

-- The roles your party lacks: { TANK = bool, HEALER = bool } (a pure function of ReadParty's table). The party's
-- assigned roles count; you yourself count by your sign-up while you have no party role (alone, or NONE in a party)
-- when it names one of the two alone (tank but not healer: you tank).
function GB.MissingRoles(party)
	local have = { TANK = 0, HEALER = 0 }
	if party.inGroup and type(party.counts) == "table" then
		for role in pairs(have) do have[role] = Plain(party.counts[role], "number") or 0 end
	end
	local assigned = party.myAssigned
	if not party.inGroup or assigned == nil or assigned == "NONE" then
		local mine = party.mine or {}
		if mine.TANK and not mine.HEALER then have.TANK = have.TANK + 1
		elseif mine.HEALER and not mine.TANK then have.HEALER = have.HEALER + 1 end
	end
	return { TANK = have.TANK < NEED.TANK, HEALER = have.HEALER < NEED.HEALER }
end

local function Offers(entry, missing)
	local n = 0
	for role, lacking in pairs(missing) do
		if lacking and entry.roles[role] then n = n + 1 end
	end
	return n
end
GB.Offers = Offers

local function Matches(entry, activities)
	if not activities then return false end
	for _, a in ipairs(entry.activityIDs or {}) do
		for _, b in ipairs(activities) do if a == b then return true end end
	end
	return false
end

-- The view's order (a pure function): need = solo players offering a role your party lacks (more of the lacking roles
-- first), others = the other solo players, groups. Within each: your listing's activities first, then the newest
-- (speed: a fresh sign-up is the one still looking), then the id.
function GB.Order(entries, missing, activities)
	local need, others, groups = {}, {}, {}
	for _, e in ipairs(entries) do
		e.offers = e.solo and Offers(e, missing) or 0
		e.matches = Matches(e, activities)
		if not e.solo then groups[#groups + 1] = e
		elseif e.offers > 0 then need[#need + 1] = e
		else others[#others + 1] = e end
	end
	local function ByFit(a, b)
		if a.offers ~= b.offers then return a.offers > b.offers end
		if a.matches ~= b.matches then return a.matches end
		if a.age ~= b.age then return a.age < b.age end
		return a.id < b.id
	end
	table.sort(need, ByFit)
	table.sort(others, ByFit)
	table.sort(groups, ByFit)
	return need, others, groups
end

--------------------------------------------------------------------------------
-- The looks (our own OnUpdate, only while the tab shows)
--------------------------------------------------------------------------------

local function LookNow()
	local db = Settings()
	local state = GB.ReadState(GetTime())
	local players = GB.Players
	local covered = players and players.Covers and players.Covers() or false
	if built.line then
		local text = db.emptyReason == true and state and not covered and GB.Reason(state) or nil
		if text then
			built.line.text:SetText(text)
			built.line:Show()
		else
			built.line:Hide()
		end
	end
	if built.cap then
		local _, count = ResultIds()
		local text = db.emptyReason == true and state and GB.CapText(count, state.searching) or nil
		if text then
			built.cap.text:SetText(text)
			built.cap:Show()
		else
			built.cap:Hide()
		end
	end
	if players and players.Look then players.Look() end
end
GB.LookNow = LookNow

local function BuildLine(frame)
	local anchor = frame.NoResultsFound
	if type(anchor) ~= "table" then return end
	local line = CreateFrame("Frame", nil, frame)
	line:SetSize(300, 16)
	line:SetPoint("TOP", anchor, "BOTTOM", 0, -6)
	line.text = line:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	line.text:SetPoint("TOP", 0, 0)
	line.text:SetWidth(300)
	line.text:SetJustifyH("CENTER")
	line.text:SetTextColor(0.8, 0.8, 0.8)
	line:Hide()
	built.line = line
end

-- The list's top (BackgroundArt, Browse.xml: TOPLEFT 4, -80).
GB.LIST_TOP = 80

-- The cap line in the band between the dropdowns (y -43, 25 high) and the list's top (BackgroundArt, y -80).
local function BuildCap(frame)
	local cap = CreateFrame("Frame", nil, frame)
	cap:SetSize(360, 12)
	cap:SetPoint("TOP", frame, "TOP", 0, -GB.LIST_TOP + 12)
	cap.text = cap:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	cap.text:SetPoint("CENTER")
	cap.text:SetWidth(360)
	cap.text:SetJustifyH("CENTER")
	cap.text:SetTextColor(0.8, 0.8, 0.8)
	cap:Hide()
	built.cap = cap
end

local function BuildLooker(frame)
	local looker = CreateFrame("Frame", nil, frame)
	looker:SetSize(1, 1)
	looker:SetPoint("TOPLEFT")
	local wait = 0
	looker:SetScript("OnUpdate", Guard(function(_, elapsed)
		wait = wait - elapsed
		if wait > 0 then return end
		wait = LOOK_EVERY
		LookNow()
	end))
	looker:Hide()
	built.looker = looker
end

-- Shows or hides our frames by the settings (built the first time one is needed, once the window's addon is loaded).
local function Place()
	local frame = Browse()
	local db = Settings()
	if not frame then return end
	if db.emptyReason == true and not built.line then BuildLine(frame) end
	if db.emptyReason == true and not built.cap then BuildCap(frame) end
	local any = db.emptyReason == true or db.roleStrip == true
	if any and not built.looker then BuildLooker(frame) end
	if built.line and db.emptyReason ~= true then built.line:Hide() end
	if built.cap and db.emptyReason ~= true then built.cap:Hide() end
	if built.looker then built.looker:SetShown(any) end
	if GB.Players and GB.Players.Place then GB.Players.Place(frame, db) end
end

local function Listen(db)
	local want = AnyOn(db) and not FinderLoaded()
	if want and not loader then
		loader = CreateFrame("Frame")
		loader:SetScript("OnEvent", function(_, _, addon)
			if addon == FINDER_ADDON then C_Timer.After(0, Guard(Place)) end
		end)
	end
	if not loader then return end
	if want and C_EventUtils.IsEventValid("ADDON_LOADED") then loader:RegisterEvent("ADDON_LOADED") else loader:UnregisterEvent("ADDON_LOADED") end
end

local function Refresh(db)
	db = db or Settings()
	ApplyLevel(db)
	LanguagesBack()
	Listen(db)
	if FinderLoaded() then Place() end
	if GB.Players and GB.Players.Refresh then GB.Players.Refresh(db) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Group Browser",
	defaults = DEFAULTS,
	neutral = { allLevels = false, roleStrip = false, clickRefresh = "off", roleAlert = false, emptyReason = false },
	-- Quality of life's setup has them too (added after its profile was frozen at 0.99.41): they change what a window
	-- of Blizzard's searches and says, nothing always on screen.
	qolDefaults = { allLevels = true, roleStrip = true, clickRefresh = "listed", roleAlert = true, emptyReason = true },
	OnEnable = Guard(Refresh),
	Refresh = Guard(Refresh),
})

-- 0.99.135: the All languages box and its row went (the A/B found no difference); the saved choice goes with them.
ns.Migrations.Split({ id = "groupBrowserLanguagesRetired", ver = "0.99.135", module = MODULE_ID, reset = { "allLanguages" } })

ns.modules[MODULE_ID].page = {
	search = "group finder browser looking for group lfg level players first healers tanks role whisper invite refresh alert sound empty search",
	sections = {
		{ title = "Group Browser", rows = { { "allLevels" }, { "roleStrip" }, { "clickRefresh" }, { "roleAlert" }, { "emptyReason" } }, options = {
			{ key = "allLevels", label = "All levels", type = "check",
				tip = "The Group Browser searches every dungeon, not only those for your level. Set once: Blizzard's Ignore suggested level (the gear icon) keeps your later choice. Turned on during play, it applies from the next login or /reload." },
			{ key = "roleStrip", label = "Players first", type = "check",
				tip = "While you have a listing or lead a party that is not full: players instead of groups, those who offer the tank or healer your party lacks on top, each with Whisper and Invite. A switch in its header goes back to Blizzard's list." },
			{ key = "clickRefresh", label = "Search on clicks", type = "choice",
				tip = "The game lets a search start only from a click or key press, so none can run on a timer. This searches again with your own clicks in the world, at most every 1.5 s, never in combat or an instance. Any key: Key Bindings > AddOns > SpookieUI > Refresh group finder.",
				choices = { { value = "listed", label = "While recruiting" }, { value = "open", label = "Window open" }, { value = "off", label = "Off" } } },
			{ key = "roleAlert", label = "Needed role alert", type = "check",
				tip = "A sound when a player arrives who offers the tank or healer your party lacks; the row lights up, or with the window shut a note by the minimap with Invite." },
			{ key = "emptyReason", label = "Why the list is short", type = "check",
				tip = "One short line: why an empty list is empty (pick a category, a failed search, your level only, nobody listed), or that a full one shows only the first 100." },
		} },
	},
}

-- docs/harness/groupbrowser.lua: our frames and the written record.
function GB.ForTest()
	return { built = built, seen = seen, written = Written, loader = function() return loader end,
		wait = THROTTLE_WAIT, cap = SERVER_CAP, refresh = Refresh }
end
