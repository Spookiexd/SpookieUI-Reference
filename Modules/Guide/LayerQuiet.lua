-- Quiet swaps (0.99.410; the user 2026-12-06, report 20261206-020809: "..." -
-- the chat full of "X has invited you to join a group" and "... could not accept because you are already in a group"
-- through one swap). LayerSwap 1.14.50-1.14.72 measured and solved the same; this file is written from its facts only
-- (the game's sound files and chat lines it names, the windows of seconds it measured), not from its code.
--
-- While a swap of ours runs, and a moment after:
--   * the game's group lines that the swap brings stay out of the chat windows (CHAT_MSG_SYSTEM filter): as the asker,
--     an invite line ("X has invited you", "X invited you ... already in a group") from a player our swap whispered or
--     that answered it in the last QUIET_NAME s; in the host's group (QUIET_SWAP s from the join) and QUIET_LEFT s after
--     leaving it, its joins, leaves and "You leave the group"; as a host, the lines of a player we invited within
--     QUIET_FOR s (invited, joins, leaves, declines, already in a group). Never a friend's or a guildmate's line, never
--     a line outside a swap. The game's own words are read from the client (its language).
--   * three sounds are muted with the game's MuteSoundFile, no setting touched: the character's voice for "already in
--     a group" (one file per race and sex), the click of the invite window opening and closing, and the invite's own
--     sound. An invite our swap keeps gets its sound back at once. As a host, the invite sound and the click while our
--     invite waits (GUEST_FOR s at most). Everything is the game's again AFTER s after the swap. Muted files are kept in
--     SpookieUIDB.layerMuted while muted, so a login after a crash mid-swap gives them back.
-- Off = free: the filter is added and the ticker runs only while Layer runs (Layer.lua Run / Halt).

local _, ns = ...

local Q = {}
ns.LayerQuiet = Q

local Plain = ns.Plain
local Guard = ns.Guard("layer")
local issecretvalue = issecretvalue or function() return false end

Q.QUIET_NAME, Q.QUIET_FOR, Q.QUIET_LEFT, Q.QUIET_SWAP, Q.AFTER, Q.GUEST_FOR = 150, 30, 3, 30, 3, 15
-- the game's files (wago.tools, build 1.60.1.71139, as LayerSwap measured them 4 Dec 2026)
Q.VOICE_FILES = { 540778, 540579, 541298, 541222, 539901, 539839, 540984, 540941, 542659, 542585, 542952, 542862,
	540356, 540287, 543174, 543146, 7744517, 7744929 } -- VocalUISounds 20, "already in a group", per race and sex
Q.CLICK_FILES = { 567490, 567464 } -- SoundKit 850 / 851, a window's open and close click
Q.INVITE_FILE = 567451            -- SoundKit 880 IG_PLAYER_INVITE's file
Q.INVITED = { "ERR_INVITED_TO_GROUP_SS", "ERR_INVITED_TO_GROUP_S", "ERR_INVITED_ALREADY_IN_GROUP_SS", "ERR_INVITED_ALREADY_IN_GROUP_S" }
Q.NAMED = { "ERR_INVITE_PLAYER_S", "ERR_JOINED_GROUP_S", "ERR_LEFT_GROUP_S", "ERR_DECLINE_GROUP_S", "ERR_ALREADY_IN_GROUP_S" }

local function Now() return GetTime() end
local function L() return ns.Layer end

--------------------------------------------------------------------------------
-- The chat lines
--------------------------------------------------------------------------------

-- A line without links, colours and icons (a link keeps its text: "[Name]").
local function PlainLine(t)
	t = t:gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
	return (t:gsub("^%s+", ""))
end
Q.PlainLine = PlainLine

-- The client's own string as a whole-line pattern: %s is the name, the full stop may be missing.
local patterns = {}
local function Pattern(key)
	local g = rawget(_G, key)
	if issecretvalue(g) or type(g) ~= "string" or g == "" then return nil end
	local c = patterns[key]
	if c and c.from == g then return c.p end
	local t = PlainLine(g):gsub("%.$", "")
	t = t:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.-)")
	t = "^" .. t .. "%.?$"
	patterns[key] = { from = g, p = t }
	return t
end
Q.Pattern = Pattern

local function NameOf(name)
	name = name:gsub("^%[(.*)%]$", "%1")
	return name, (name:match("^([^%-]+)") or name)
end

-- Whether the line is one of a swap's (true = hide it).
function Q.QuietLine(text)
	local Layer = L()
	if not (Layer and Layer.Running and Layer.Running()) then return false end
	if issecretvalue(text) or type(text) ~= "string" then return false end
	local t, now = PlainLine(text), Now()
	for _, key in ipairs(Q.INVITED) do
		local p = Pattern(key)
		local name = p and t:match(p)
		if name then
			local full, short = NameOf(name)
			if Layer.Known(full) then return false end
			return Layer.RecentlyAsked(short, now, Q.QUIET_NAME)
		end
	end
	for _, key in ipairs(Q.NAMED) do
		local p = Pattern(key)
		local name = p and t:match(p)
		if name then
			local full, short = NameOf(name)
			if Layer.Known(full) then return false end
			return Layer.HostGuest(short, now, Q.QUIET_FOR) or Layer.InSwapGroup(now, Q.QUIET_SWAP, Q.QUIET_LEFT)
		end
	end
	for _, key in ipairs({ "ERR_LEFT_GROUP_YOU", "ERR_GROUP_DISBANDED" }) do
		local p = Pattern(key)
		if p and t:match(p) then return Layer.InSwapGroup(now, Q.QUIET_SWAP, Q.QUIET_LEFT) end
	end
	return false
end

-- The chat windows' filter: never an error into the chat (a line shows when anything is off).
local function Filter(_, _, text)
	local ok, hide = pcall(Q.QuietLine, text)
	return ok and hide == true
end
Q.Filter = Filter

--------------------------------------------------------------------------------
-- The sounds
--------------------------------------------------------------------------------

local muted = {} -- file -> { [reason] = true }
local function Saved()
	if type(SpookieUIDB) ~= "table" then return nil end
	if type(SpookieUIDB.layerMuted) ~= "table" then SpookieUIDB.layerMuted = {} end
	return SpookieUIDB.layerMuted
end
-- A file muted for a reason (on) or that reason gone; the game's again when no reason is left.
local function Mute(file, why, on)
	local o = muted[file]
	if on then
		if not o then
			o = {}
			muted[file] = o
			if type(MuteSoundFile) == "function" then pcall(MuteSoundFile, file) end
			local s = Saved()
			if s then s[file] = true end
		end
		o[why] = true
	elseif o then
		o[why] = nil
		if next(o) == nil then
			muted[file] = nil
			if type(UnmuteSoundFile) == "function" then pcall(UnmuteSoundFile, file) end
			local s = Saved()
			if s then s[file] = nil end
		end
	end
end
Q.Mute = Mute
function Q.Muted(file) return muted[file] ~= nil end

local function MuteSet(why, files, on)
	for _, file in ipairs(files) do Mute(file, why, on) end
end

-- What is wanted now: the asker's set (an ask out, or the swap's group), the host's set (an invite of ours waiting).
local askAt, hostAt, kept
local function Wanted(now)
	local Layer = L()
	if not (Layer and Layer.Running and Layer.Running()) then return false, false end
	local asking = Layer.AskOpen() or Layer.InSwapGroup(now, Q.QUIET_SWAP, Q.QUIET_LEFT)
	local hosting = Layer.HostInviting(now, Q.GUEST_FOR)
	return asking, hosting
end

local ticker
local function Tick()
	local now = Now()
	local asking, hosting = Wanted(now)
	if asking then askAt = now end
	if hosting then hostAt = now end
	local askOn = askAt ~= nil and now - askAt <= Q.AFTER
	local hostOn = hostAt ~= nil and now - hostAt <= Q.AFTER
	MuteSet("ask", Q.VOICE_FILES, askOn)
	MuteSet("ask", Q.CLICK_FILES, askOn)
	Mute(Q.INVITE_FILE, "ask", askOn and not kept)
	Mute(Q.INVITE_FILE, "host", hostOn)
	Mute(Q.CLICK_FILES[1], "host", hostOn)
	if not askOn then askAt, kept = nil, nil end
	if not hostOn then hostAt = nil end
	if not askOn and not hostOn and ticker then ticker:Cancel() ticker = nil end
end
Q.Tick = Tick

local function Watch()
	Tick()
	if not ticker and (askAt or hostAt) then ticker = C_Timer.NewTicker(0.5, Guard(Tick)) end
end

-- Layer.lua's calls: an ask went out; an invite of a host our ask keeps came (its sound back, played once); our host
-- invited someone.
function Q.AskStarted() askAt, kept = Now(), nil Watch() end
function Q.KeptInvite()
	kept = true
	Mute(Q.INVITE_FILE, "ask", false)
	if not Q.Muted(Q.INVITE_FILE) and SOUNDKIT and SOUNDKIT.IG_PLAYER_INVITE then pcall(PlaySound, SOUNDKIT.IG_PLAYER_INVITE) end
end
function Q.HostInvited() hostAt = Now() Watch() end

--------------------------------------------------------------------------------
-- Start and stop (Layer.lua Run / Halt)
--------------------------------------------------------------------------------

local filtered = false
local function FilterApi(add)
	local util = rawget(_G, "ChatFrameUtil")
	if add then
		return (type(util) == "table" and util.AddMessageEventFilter) or rawget(_G, "ChatFrame_AddMessageEventFilter")
	end
	return (type(util) == "table" and util.RemoveMessageEventFilter) or rawget(_G, "ChatFrame_RemoveMessageEventFilter")
end

function Q.Start()
	-- a mute left by a crash mid-swap: given back
	local s = Saved()
	if s then
		for file in pairs(s) do
			if not muted[file] and type(UnmuteSoundFile) == "function" then pcall(UnmuteSoundFile, file) end
			if not muted[file] then s[file] = nil end
		end
	end
	if not filtered then
		local add = FilterApi(true)
		if type(add) == "function" and pcall(add, "CHAT_MSG_SYSTEM", Filter) then filtered = true end
	end
end

function Q.Stop()
	if filtered then
		local remove = FilterApi(false)
		if type(remove) == "function" then pcall(remove, "CHAT_MSG_SYSTEM", Filter) end
		filtered = false
	end
	if ticker then ticker:Cancel() ticker = nil end
	askAt, hostAt, kept = nil, nil, nil
	for file, reasons in pairs(muted) do
		for why in pairs(reasons) do Mute(file, why, false) end
	end
end

function Q.Filtered() return filtered end
