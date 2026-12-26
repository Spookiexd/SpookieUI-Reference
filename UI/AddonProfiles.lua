-- Spookie's BigWigs and Capping settings (the user's wish 2026-12-16/17: everyone who uses SpookieUI gets his settings
-- for the two addons; nobody has to fuss, nobody's own setup is wrecked). SpookieUI applies the export strings in
-- Data/AddonProfiles.lua into a profile of its own, "Spookie", in each addon: the player's own profiles stay as they
-- were and can be picked again in the addon's profile list.
--
-- The switch: General > BigWigs and Capping > Spookie's settings (launchers.addonProfiles; a tile on the Modules page).
-- On in Spookie's setup and Quality of life, off in Off. Off: nothing runs - no frame, event or timer.
--
-- The record (SpookieUIDB.addonProfiles, account-wide like both addons' own saved settings):
--   bigWigs / capping / bigWigsBosses = the fingerprint (length and a 32-bit sum) of the string last written into the
--     "Spookie" profile; bigWigs = "no:" .. it when BigWigs' popup was cancelled (nothing more for that string).
--   chars[addon][character] = true once this character was put on the "Spookie" profile (or BigWigs' popup answered on
--     it). Never again after that: a player who goes back to an own profile stays there.
-- Per character (both addons keep the chosen profile per character):
--   * not handled yet: put on "Spookie" (Capping: at once, written if the profile lacks the current string; BigWigs: the
--     profile switch alone when "Spookie" already holds the current string, else BigWigs' own popup imports it);
--   * handled and on "Spookie" with an older string there: the new one is written (Capping) / offered (BigWigs);
--   * handled and on another profile: nothing.
-- A record from 0.99.536 (marks per profile name) is dropped: those players are offered the "Spookie" profile once.
--
-- How each is applied (the addons' sources read 2026-12-17: BigWigs v431.1, Capping v12.1.29):
--   * BigWigs: BigWigsAPI.RegisterProfile(addonName, string, "Spookie", callback) - the public API (BigWigs/API.lua ->
--     BigWigs_Options/Options.lua SaveImportStringDataFromAddOn). It loads BigWigs' load-on-demand core and options and
--     shows BigWigs' own confirm popup naming the new profile; Accept switches to "Spookie" and imports, callback(true);
--     Cancel: callback(false). The boss settings ("BWB1:") go through BigWigsAPI.ImportBossOptions (into the current
--     profile) only after that true and only while "Spookie" is current; an export that lists no instance is skipped.
--     The switch alone: BigWigsLoader.db:SetProfile (the loader's AceDB; BigWigs listens to OnProfileChanged).
--     Both API calls raise on a string BigWigs no longer reads: caught, said once, nothing marked.
--   * Capping: no public call. Its import (Capping_Options/Options.lua ImportProfile) decodes C_EncodingUtil Base64 ->
--     Deflate -> CBOR, checks version "CAP1", writes every key of CappingFrame.defaultProfile into cap.db.profile (the
--     import's value, else the default) and calls cap.UpdateProfile(). The same here, after cap.db:SetProfile("Spookie")
--     (Capping listens to OnProfileChanged as well), without loading Capping_Options.
-- Never in combat, never while the setup window, a notice of ours or a reload notice is up: a short wait, then again.
--
-- The font: both strings name the LibSharedMedia font "Expressway". Capping resets a font LibSharedMedia does not know
-- at every login (its ValidateMediaSettings), so SpookieUI's own Expressway is registered with LibSharedMedia when this
-- file loads when the library is already there; SpookieUI's own Capping registers it itself before its check
-- (SpookieUI_Capping/SpookieFont.lua, docs/tools/bigwigs_spookie.py: it loads after SpookieUI, 2026-12-18).

local _, ns = ...

local Guard = ns.Guard("addon profiles")

local AP = {}
ns.AddonProfiles = AP

local MODULE_ID, KEY = "launchers", "addonProfiles"
local ADDON = "SpookieUI"   -- the name BigWigs' popup shows
local PROFILE = "Spookie"   -- the profile SpookieUI writes into, in both addons
AP.PROFILE = PROFILE
local WAIT, TRIES = 3, 200 -- seconds between looks while something is in the way; looks before giving up this session

-- LibSharedMedia's Expressway (see the head). langmask 128: the western alphabets only, as the font has.
do
	local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
	if lsm and lsm.Register then
		pcall(lsm.Register, lsm, "font", "Expressway", "Interface\\AddOns\\SpookieUI\\Media\\Fonts\\Expressway.ttf", 128)
	end
end

--------------------------------------------------------------------------------
-- The addons and the strings
--------------------------------------------------------------------------------

local function Strings()
	local data = ns.Data and ns.Data.AddonProfiles or {}
	local function Text(value) return type(value) == "string" and value ~= "" and value or nil end
	return Text(data.bigWigs), Text(data.bigWigsBosses), Text(data.capping)
end

-- Only SpookieUI's own BigWigs (the SpookieUI_BigWigs folders, 2026-12-18), never a friend's public one: with both on,
-- ours stands down (SpookieUI_BigWigsStoodDown) and BigWigsAPI is the public BigWigs - its settings are the friend's.
local function OursRuns()
	local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("SpookieUI_BigWigs")
	return loaded and not rawget(_G, "SpookieUI_BigWigsStoodDown") and true or false
end
AP.OursRuns = OursRuns

local function BigWigs()
	if not OursRuns() then return nil end
	local api = rawget(_G, "BigWigsAPI")
	if type(api) ~= "table" or type(api.RegisterProfile) ~= "function" or type(api.GetProfileName) ~= "function" then return nil end
	return api
end

-- The same for SpookieUI's own Capping (SpookieUI_Capping, 2026-12-18): the global CappingFrame stays its name, so a
-- friend's public Capping would answer to it too - never written into.
local function OursCappingRuns()
	local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("SpookieUI_Capping")
	return loaded and not rawget(_G, "SpookieUI_CappingStoodDown") and true or false
end

local function Capping()
	if not OursCappingRuns() then return nil end
	local cap = rawget(_G, "CappingFrame")
	if type(cap) ~= "table" or type(cap.db) ~= "table" or type(cap.defaultProfile) ~= "table" then return nil end
	if type(cap.UpdateProfile) ~= "function" or type(cap.db.GetCurrentProfile) ~= "function" or type(cap.db.SetProfile) ~= "function" then return nil end
	return cap
end

-- The addon's current profile name, or nil.
local function BigWigsProfile(api)
	local ok, name = pcall(api.GetProfileName)
	return ok and type(name) == "string" and name or nil
end
local function CappingProfile(cap)
	local ok, name = pcall(cap.db.GetCurrentProfile, cap.db)
	return ok and type(name) == "string" and name or nil
end

-- Does BigWigs have the "Spookie" profile? (nil: cannot tell)
local function BigWigsHasProfile(api)
	if type(api.IsValidProfile) ~= "function" then return nil end
	local ok, has = pcall(api.IsValidProfile, PROFILE)
	if ok then return has and true or false end
	return nil
end

-- BigWigs' profile switch without its popup: the loader's AceDB (BigWigsLoader.db). true when switched.
local function BigWigsSwitch()
	if not OursRuns() then return false end
	local loader = rawget(_G, "BigWigsLoader")
	local db = type(loader) == "table" and loader.db
	if type(db) ~= "table" or type(db.SetProfile) ~= "function" then return false end
	local ok, err = pcall(db.SetProfile, db, PROFILE)
	if not ok then ns.HandleError(err) return false end
	return true
end

-- The names of the addons that are here: "BigWigs and Capping", "BigWigs" or "Capping"; nil for neither.
local function Names()
	local bwText, _, capText = Strings()
	local bw, cap = BigWigs() and bwText and true, Capping() and capText and true
	if bw and cap then return "BigWigs and Capping" end
	return (bw and "BigWigs") or (cap and "Capping") or nil
end
AP.Names = Names

-- A string's fingerprint: its length and a 32-bit sum (exact in doubles: at most 2^32 * 31 + 255).
local function Fingerprint(text)
	local h = 0
	for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
	return #text .. ":" .. h
end
AP.Fingerprint = Fingerprint

-- "CAP1:" / "BWB1:" .. Base64(Deflate(CBOR)) -> the table, or nil. A seam: the harness swaps it (its C_EncodingUtil is a
-- stand-in).
function AP.Decode(text)
	local E = C_EncodingUtil
	if type(text) ~= "string" or not (E and E.DecodeBase64 and E.DecompressString and E.DeserializeCBOR) then return nil end
	local data = text:match("^%w+:(%S+)$")
	if not data then return nil end
	local ok, raw = pcall(E.DecodeBase64, data)
	if not ok or type(raw) ~= "string" then return nil end
	local okUnzip, plain = pcall(E.DecompressString, raw, 0) -- Enum.CompressionMethod.Deflate = 0, as both addons use
	if not okUnzip or type(plain) ~= "string" then return nil end
	local okRead, value = pcall(E.DeserializeCBOR, plain)
	return okRead and type(value) == "table" and value or nil
end

--------------------------------------------------------------------------------
-- The record (account-wide, beside SpookieUIDB.setupWrote: a Reset of the settings keeps it)
--------------------------------------------------------------------------------

-- This character's key in the record, or nil before the realm is known. The whole name with its surname ("My Character"):
-- up to 0.99.567 the first part alone, so every "Spookie ..." on an account shared one mark and only the first one
-- logged in got the settings (the user's second account, 2026-12-18). Those old first-name marks stay unread: each
-- character is looked at once more and, already on "Spookie" with the same strings, only switched (no popup, no write).
local function Char()
	local name = ns.PlayerName and ns.PlayerName()
	-- the realm "?" while the client names none (Forever's empty realm, 2026-12-19: the user's second account never knew
	-- its realm, so this waited every session and gave up - nothing set up, nothing said). A key under "?" only means
	-- the character is looked at once more when the realm is known: already on "Spookie", it is only switched.
	local realm = ns.RealmName and ns.RealmName() or "?"
	if type(name) ~= "string" or name == "" or name == "?" then return nil end
	return name .. "-" .. realm
end

local function Record()
	if type(SpookieUIDB) ~= "table" then return nil end
	local rec = SpookieUIDB.addonProfiles
	-- 0.99.536 kept marks per profile name (tables): dropped, the "Spookie" profile is offered once
	if type(rec) ~= "table" or type(rec.bigWigs) == "table" or type(rec.capping) == "table" then
		rec = {}
		SpookieUIDB.addonProfiles = rec
	end
	if type(rec.chars) ~= "table" then rec.chars = {} end
	for _, part in ipairs({ "bigWigs", "capping" }) do
		if type(rec.chars[part]) ~= "table" then rec.chars[part] = {} end
	end
	-- 0.99.561: the BigWigs marks were for the public-named BigWigs and its settings (BigWigs3DB). SpookieUI's own BigWigs
	-- keeps its own (SpookieUI_BigWigs3DB, empty at first): once ours runs, those marks go, so the Spookie profile and the
	-- boss settings are written again into ours ("they get my settings"). Never while ours stands down.
	if rec.bigWigsStore ~= "SpookieUI_BigWigs3DB" and OursRuns() then
		rec.bigWigs, rec.bigWigsBosses, rec.chars.bigWigs = nil, nil, {}
		rec.bigWigsStore = "SpookieUI_BigWigs3DB"
	end
	-- the same for Capping (0.99.565: SpookieUI_CappingSettings, empty at first, instead of the public CappingSettings)
	if rec.cappingStore ~= "SpookieUI_CappingSettings" and OursCappingRuns() then
		rec.capping, rec.chars.capping = nil, {}
		rec.cappingStore = "SpookieUI_CappingSettings"
	end
	return rec
end
AP.Record = Record
AP.Capping = Capping -- UI/CappingAsk.lua

-- What is still to do for this character: { capping = "switch" | "write" | "both", bigWigs = "switch" | "import",
-- bigWigsBosses = true }, or nil.
local function Owed(rec)
	local char = Char()
	if not char then return nil end
	local bwText, bossText, capText = Strings()
	local owed, any = {}, false

	local cap = Capping()
	if cap and capText then
		local fp = Fingerprint(capText)
		local handled = rec.chars.capping[char]
		local current = CappingProfile(cap)
		if not handled then
			owed.capping, any = (rec.capping == fp) and "switch" or "both", true
		elseif current == PROFILE and rec.capping ~= fp then
			owed.capping, any = "write", true
		end
	end

	local api = BigWigs()
	if api and bwText then
		local fp = Fingerprint(bwText)
		local handled = rec.chars.bigWigs[char]
		local current = BigWigsProfile(api)
		if rec.bigWigs ~= "no:" .. fp then
			if not handled then
				if rec.bigWigs == fp and BigWigsHasProfile(api) ~= false then
					owed.bigWigs = "switch"
				else
					owed.bigWigs = "import"
				end
				any = true
			elseif current == PROFILE and rec.bigWigs ~= fp then
				owed.bigWigs, any = "import", true
			end
		end
		-- the boss settings: on their own once the general ones are in and "Spookie" is current
		if bossText and rec.bigWigs == fp and current == PROFILE and rec.bigWigsBosses ~= Fingerprint(bossText) then
			owed.bigWigsBosses, any = true, true
		end
	end
	return any and owed or nil
end
AP.Owed = Owed

--------------------------------------------------------------------------------
-- Applying
--------------------------------------------------------------------------------

local busy = false   -- BigWigs' popup is up (its answer comes in the callback)
local said = {}      -- a line is said once a session
local Schedule       -- the wait chain, below

-- A short trace in the record (2026-12-19: the user's second account never got the settings and nothing said why):
-- the last 12 steps, "...", read from the bridge's saved settings. A step said once a session.
local traced = {}
local function Trace(what)
	if traced[what] then return end
	traced[what] = true
	local rec = type(SpookieUIDB) == "table" and type(SpookieUIDB.addonProfiles) == "table" and SpookieUIDB.addonProfiles
	if not rec then return end
	local list = type(rec.trace) == "table" and rec.trace or {}
	rec.trace = list
	list[#list + 1] = date("%H:%M:%S") .. " " .. what
	while #list > 12 do table.remove(list, 1) end
end
AP.Trace = Trace

local function Say(text)
	if said[text] then return end
	said[text] = true
	ns.Print(text)
end

-- Capping's import into the current profile, as its own import writes (see the head). true when written.
function AP.ApplyCapping(cap, text)
	local data = AP.Decode(text)
	if not (data and data.version == "CAP1" and type(data.profile) == "table") then
		Say("Spookie's Capping settings could not be read by this Capping version.")
		return false
	end
	local profile = cap.db.profile
	if type(profile) ~= "table" then return false end
	-- the enemy list is the player's own answer (UI/CappingAsk.lua), or what they chose in Capping's options since
	local rec = AP.Record()
	local enemies = profile.enemiesEnabled
	if rec and rec.capping == nil and type(rec.cappingEnemies) == "boolean" then enemies = rec.cappingEnemies end
	for key, default in pairs(cap.defaultProfile) do
		local value = data.profile[key]
		if value == nil then value = default end
		profile[key] = type(value) == "table" and CopyTable(value) or value
	end
	if enemies ~= nil and cap.defaultProfile.enemiesEnabled ~= nil then profile.enemiesEnabled = enemies end
	local ok, err = pcall(cap.UpdateProfile)
	if not ok then ns.HandleError(err) end
	return true
end

local function DoCapping(rec, how)
	local cap = Capping()
	local _, _, capText = Strings()
	local char = Char()
	if not (cap and capText and char) then Trace("Capping: not ready") return end
	Trace("Capping: " .. how .. " on " .. tostring(CappingProfile(cap)))
	if how == "switch" or how == "both" then
		local ok, err = pcall(cap.db.SetProfile, cap.db, PROFILE)
		if not ok then ns.HandleError(err) return end
		rec.chars.capping[char] = true
		if how == "switch" then Say("Capping: Spookie's profile picked.") return end
	end
	if CappingProfile(cap) ~= PROFILE then return end
	if AP.ApplyCapping(cap, capText) then
		rec.capping = Fingerprint(capText)
		Say("Capping set up like Spookie's.")
	end
end

-- The instances a BigWigs boss export lists (0 for none or an unreadable one).
local function BossCount(text)
	local data = AP.Decode(text)
	local list = data and data.bossExport and type(data.exportTable) == "table" and data.exportTable
	local n = 0
	if list then for _ in pairs(list) do n = n + 1 end end
	return n
end
AP.BossCount = BossCount

local function ApplyBosses(api, rec, text)
	local fp = Fingerprint(text)
	if BossCount(text) == 0 or type(api.ImportBossOptions) ~= "function" then
		rec.bigWigsBosses = fp -- nothing to import: marked, never asked again for this string
		return
	end
	busy = true
	local ok, err = pcall(api.ImportBossOptions, ADDON, text, Guard(function(accepted)
		busy = false
		rec.bigWigsBosses = fp -- a Cancel is kept as well
		if accepted then Say("BigWigs boss settings set up like Spookie's.") end
	end))
	if not ok then
		busy = false
		ns.HandleError(err)
		Say("Spookie's BigWigs boss settings could not be read by this BigWigs version.")
	end
end

local function DoBigWigs(api, rec, owed)
	local bwText, bossText = Strings()
	local char = Char()
	if not char then return end
	if owed.bigWigs == "switch" then
		if BigWigsSwitch() then Say("BigWigs: Spookie's profile picked.") end
		rec.chars.bigWigs[char] = true
		return
	end
	if owed.bigWigs ~= "import" then
		if owed.bigWigsBosses and bossText then ApplyBosses(api, rec, bossText) end
		return
	end
	local fp = Fingerprint(bwText)
	busy = true
	local ok, err = pcall(api.RegisterProfile, ADDON, bwText, PROFILE, Guard(function(accepted)
		busy = false
		rec.chars.bigWigs[char] = true
		rec.bigWigs = accepted and fp or ("no:" .. fp)
		if accepted then
			Say("BigWigs set up like Spookie's.")
			-- the popup may be answered in a fight: the boss step stays owed and waits for its end
			if bossText and rec.bigWigsBosses ~= Fingerprint(bossText) then Schedule() end
		end
	end))
	if not ok then
		busy = false
		ns.HandleError(err)
		Say("Spookie's BigWigs settings could not be read by this BigWigs version.")
	end
end

-- Something on the screen that must go first: combat, the setup window, a notice of ours, a reload still owed.
local function InTheWay()
	if InCombatLockdown() then return "a fight" end
	local Setup = ns.Setup
	local window = Setup and Setup.Window and Setup.Window()
	if window and window.IsShown and window:IsShown() then return "the setup window" end
	if Setup and Setup.ReloadOwed and Setup.ReloadOwed() then return "a reload owed" end
	local notice = rawget(_G, "SpookieUINotice")
	if notice and notice.IsShown and notice:IsShown() then return "a notice" end
	return false
end
AP.InTheWay = function() return busy and "the boss popup" or InTheWay() end

local function ApplyNow()
	if busy then return end
	local rec = Record()
	local owed = rec and Owed(rec)
	if not owed then Trace("nothing owed") return end
	Trace(("owed: capping %s, bigWigs %s"):format(tostring(owed.capping), tostring(owed.bigWigs)))
	if owed.capping then DoCapping(rec, owed.capping) end
	local api = BigWigs()
	if api and (owed.bigWigs or owed.bigWigsBosses) then DoBigWigs(api, rec, owed) end
end

--------------------------------------------------------------------------------
-- When: one short wait chain, only while there is something to do
--------------------------------------------------------------------------------

local waiting, tries = false, 0

local function Step()
	waiting = false
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if not (settings and settings[KEY] == true) then return end
	local way = InTheWay()
	if busy or way or not Char() then
		Trace("waits: " .. (busy and "the boss popup" or way or "no name yet"))
		tries = tries + 1
		if tries < TRIES then Schedule() else Trace("gave up this session") end
		return
	end
	tries = 0
	ApplyNow()
end

function Schedule()
	if waiting then return end
	waiting = true
	C_Timer.After(WAIT, Guard(Step))
end

--------------------------------------------------------------------------------
-- The switch (launchers' Refresh calls this at login and after any General setting changed)
--------------------------------------------------------------------------------

function AP.Refresh(settings)
	ns.CappingAsk.Watch() -- its own question, whatever the switch says
	if type(settings) ~= "table" or settings[KEY] ~= true then return end
	local rec = Record()
	if not rec then return end
	if not Names() then
		Trace(("no addon to set up (ours: bw %s, cap %s)"):format(tostring(OursRuns()), tostring(OursCappingRuns())))
		return
	end
	Trace("looked at login or a setting")
	-- before the realm is known Owed cannot tell: the wait chain looks again
	if not Char() or Owed(rec) then Schedule() end
end

-- The page's Apply again: this character back on "Spookie" with the current strings, the switch on.
function AP.ApplyAgain()
	local rec = Record()
	if not rec then return end
	local char = Char()
	rec.bigWigs, rec.capping, rec.bigWigsBosses = nil, nil, nil
	if char then rec.chars.bigWigs[char], rec.chars.capping[char] = nil, nil end
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if settings and settings[KEY] ~= true and ns.SetOption then
		ns.SetOption(MODULE_ID, KEY, true)
	else
		Schedule()
	end
end

-- The page row's note: what is there to set up.
function AP.Note()
	local names = Names()
	if not names then return "Neither addon is installed" end
	if busy then return "Waiting for your answer" end
	local rec = Record()
	local bwText = Strings()
	if rec and bwText and rec.bigWigs == "no:" .. Fingerprint(bwText) then return "BigWigs: you said No" end
	if rec and not Owed(rec) then return "Set up" end
	return ""
end

function AP.Enabled() return not InCombatLockdown() and not busy and Names() ~= nil end

-- The harness starts each case as a new session (docs/harness/addonprofiles.lua).
function AP._ForgetSession()
	busy, waiting, tries = false, false, 0
	wipe(said)
	wipe(traced)
end
