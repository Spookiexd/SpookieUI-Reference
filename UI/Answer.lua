-- Help check answers (0.99.110): a friend who helps you (Spookie, with his own debug addon's /probe users window) asks
-- quietly which SpookieUI version you run and whether SpookieUI had errors this session; SpookieUI answers without
-- showing anything. General > Errors > Answer help checks (launchers.answerChecks, on in every setup) switches it off.
--
-- Cost: on, one addon message prefix and four events (CHAT_MSG_ADDON, BN_CHAT_MSG_ADDON, and ADDON_ACTION_BLOCKED /
-- FORBIDDEN, which only count SpookieUI's own blocked actions); nothing else runs until a question comes in. Off at
-- login: nothing is registered. Switched off later: the events go; the prefix stays registered until /reload (the
-- client has no call to take it back), and with no event registered nothing of ours reads it.
--
-- Messages (prefix "SpookieUI", plain text, every message under 255 bytes):
--   question  "Q1"                                   who runs SpookieUI?
--   question  "E1"                                   your latest SpookieUI errors (a whisper or Battle.net data only)
--   answer    "A1|<version>|<CLASS>|<level>|<errors>|<blocked>"
--   answer    "T1|<part>|<parts>|<text>"             the error text, at most 6 parts of 200 bytes; a backslash in the
--                                                    text is a line break (backslashes in paths are sent as /)
--   answer    "T1|0|<parts>|failed"                  (0.99.115) the client refused or kept holding back a part: the
--                                                    rest of the text will not come (SpookieProbe 0.21.1 reads it)
-- Only these are shared: SpookieUI's version, the character's class and level, how many SpookieUI errors and blocked
-- actions this session, and on an E1 the text of the latest three: each message cleaned of colour and link codes,
-- other addons' file paths replaced, with only the stack lines in SpookieUI's own files; no locals.
--
-- Who is answered (anyone else is ignored):
--   * a question over PARTY / RAID / INSTANCE_CHAT while in a group, or GUILD while in a guild: the server delivers
--     those only from members of that group or guild;
--   * a WHISPER from a character on the friend list, a guild member or a group member (the error text is asked by
--     whisper, so a helper in your guild or group can ask it too);
--   * Battle.net game data (BN_CHAT_MSG_ADDON) from a game account of a Battle.net friend.
-- An asker is answered once per 10 s (the error text once per 30 s), counted from the answer's first part sent; an
-- answer the client never let out holds nobody back. A guild or raid question waits 1-6 s at random
-- before its answer, so a guild does not answer in one frame. The answer goes back by whisper (Battle.net data for
-- a Battle.net question); a group or guild question's answer goes over that channel only when the whisper is refused.
-- Facts: references/wow-ui-source-forever ChatInfoDocumentation.lua (CHAT_MSG_ADDON and BN_CHAT_MSG_ADDON payloads,
-- SendAddonMessage's SendAddonMessageResult), BattleNetDocumentation.lua (C_BattleNet.SendGameData); every call used
-- here is in the live dump (references/live/launch/functions.txt, namespaces.txt). A whisper to oneself arrived
-- within 2 s on Forever (rulebook, 2026-09-21).

local addonName, ns = ...

local A = {}
ns.Answer = A

local PREFIX = "SpookieUI"
local ASKER_GAP = 10    -- seconds before the same asker is answered again
local TEXT_GAP = 30     -- the error text, per asker
local SPREAD = 5        -- a guild or raid question's answer waits 1 + up to this many seconds
local MAX_ERRORS = 3    -- errors in the error text
local MAX_STACK = 4     -- SpookieUI stack lines per error
local PART = 200        -- bytes of error text per message
local MAX_PARTS = 6
local RETRY = 10        -- seconds before a send the client held back (throttle, lockdown) is tried again
local MAX_TRIES = 3

local issecret = issecretvalue or function() return false end
local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("help check answers")

local frame
local on = false
local prefixAsked = false
local lastAnswer, lastText = {}, {}       -- asker key -> GetTime() of the last answer's first part sent
local pendingAnswer, pendingText = {}, {} -- asker key -> true while an answer waits or is being sent
local blocked = { count = 0, last = {} }  -- ADDON_ACTION_BLOCKED / FORBIDDEN naming SpookieUI this session

local GROUP = { PARTY = true, RAID = true, INSTANCE_CHAT = true }
local SPREAD_CHANNELS = { GUILD = true, RAID = true }
local RETRY_RESULTS = { [3] = true, [8] = true, [11] = true } -- AddonMessageThrottle, ChannelThrottle, AddOnMessageLockdown

local function Clip(text, cap)
	if #text > cap then return text:sub(1, cap - 3) .. "..." end
	return text
end

--------------------------------------------------------------------------------
-- Who asks
--------------------------------------------------------------------------------

-- "Name" for this realm's characters, "Name-Realm" for another's (Ambiguate's "none").
local function Short(name)
	local short = Call(Ambiguate, name, "none")
	if type(short) == "string" and not issecret(short) then return short end
	return name
end

local function SameName(a, b)
	return type(a) == "string" and type(b) == "string" and a:lower() == b:lower()
end

-- Whether a sender ("Name-Realm", as CHAT_MSG_ADDON gives it) is the character a list names ("Name" or "Name-Realm").
local function Matches(sender, name)
	name = Plain(name, "string")
	if not name or name == "" then return false end
	return SameName(name, sender) or SameName(name, Short(sender)) or SameName(Short(name), Short(sender))
end

local function IsSelf(sender)
	return Matches(sender, (UnitName("player"))) or Matches(sender, ns.PlayerName())
end

-- fn(info) for each WoW game account of a Battle.net friend; returns the first info fn says true to.
local function EachBattleNetGame(fn)
	local BN = C_BattleNet
	if not (BN and BN.GetFriendNumGameAccounts and BN.GetFriendGameAccountInfo) then return nil end
	local friends = Plain(Call(BNGetNumFriends), "number") or 0
	for i = 1, math.min(friends, 200) do
		local games = Plain(Call(BN.GetFriendNumGameAccounts, i), "number") or 0
		for j = 1, math.min(games, 10) do
			local info = Call(BN.GetFriendGameAccountInfo, i, j)
			if type(info) == "table" and fn(info) then return info end
		end
	end
	return nil
end

local function IsFriend(sender)
	local FL = C_FriendList
	if FL and FL.GetNumFriends and FL.GetFriendInfoByIndex then
		local count = Plain(Call(FL.GetNumFriends), "number") or 0
		for i = 1, math.min(count, 200) do
			local info = Call(FL.GetFriendInfoByIndex, i)
			if type(info) == "table" and Matches(sender, info.name) then return true end
		end
	end
	-- A Battle.net friend is asked and answered by game data (BN_CHAT_MSG_ADDON), never trusted by a character name:
	-- the name alone says nothing of the realm (review 2026-11-14).
	return false
end

local function IsGuildMember(sender)
	if not (IsInGuild() and C_GuildInfo and C_GuildInfo.MemberExistsByName) then return false end
	return Call(C_GuildInfo.MemberExistsByName, Short(sender)) == true or Call(C_GuildInfo.MemberExistsByName, sender) == true
end

local function IsGroupMember(sender)
	if not IsInGroup() then return false end
	local raid = IsInRaid()
	local count = Plain(GetNumGroupMembers(), "number") or 0
	for i = 1, math.min(count, 40) do
		local name, realm = UnitName(raid and ("raid" .. i) or ("party" .. i))
		name, realm = Plain(name, "string"), Plain(realm, "string")
		if name and (Matches(sender, name) or (realm and realm ~= "" and SameName(sender, name .. "-" .. realm))) then return true end
	end
	return false
end

-- Whether a question over this channel from this sender is answered.
local function Allowed(channel, sender)
	if GROUP[channel] then return IsInGroup() end
	if channel == "GUILD" then return IsInGuild() end
	if channel == "WHISPER" then return IsFriend(sender) or IsGuildMember(sender) or IsGroupMember(sender) end
	return false
end

--------------------------------------------------------------------------------
-- What is said
--------------------------------------------------------------------------------

-- An error message or stack line as it may be sent: no colour, link, texture or atlas codes, no control bytes, "/"
-- for every "|" and "\", and the paths of addons other than SpookieUI and Blizzard's own replaced.
-- The game cuts a long path at its front: "...rface/AddOns/SpookieUI/Modules/AuctionHouse/Bags.lua:85: ..." and
-- "...nterface/AddOns/SpookieUI/Modules/Bars/MacroLint.lua:471: ..." (reports-inbox), or inside a folder name
-- ("...ParentPanelManager/Shared/UIParentPanelManager.lua:124").
local function OtherAddon(addon)
	if addon == "SpookieUI" or addon:find("^Blizzard_") then return nil end
	return "(another addon)"
end
-- Whether a cut folder name ("...ookieUI_AuctionHistory") is the end of an installed addon's that is neither
-- SpookieUI nor Blizzard's own: only then is it replaced (a cut Blizzard folder stays readable).
local function OtherAddonEnd(fragment)
	local count = Plain(Call(C_AddOns and C_AddOns.GetNumAddOns), "number") or 0
	fragment = fragment:lower()
	for i = 1, math.min(count, 500) do
		local name = Plain(Call(C_AddOns.GetAddOnInfo, i), "string")
		if name and name ~= "SpookieUI" and not name:find("^Blizzard_") and #name >= #fragment and name:lower():sub(-#fragment) == fragment then
			return true
		end
	end
	return false
end
-- A path the game cut with "...": up to its AddOns folder it becomes "AddOns/" (a cut "AddOns" itself too); a cut
-- inside a folder name is replaced when that folder is another addon's.
local function CutPath(path)
	local after = path:match("^[^%s/]*/[Aa]dd[Oo]ns/(.*)$")
	if after then return "AddOns/" .. after end
	local first, rest = path:match("^([^%s/]+)/(.*)$")
	if not first then return nil end
	if #first >= 3 and #first <= 6 and ("addons"):sub(-#first) == first:lower() then return "AddOns/" .. rest end
	if OtherAddonEnd(first) then return "(another addon)" end
	return nil
end
local function Clean(text)
	text = tostring(text or "")
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
	text = text:gsub("|K.-|k", "?"):gsub("|", "/"):gsub("\\", "/"):gsub("%c", " ")
	text = text:gsub("%.%.%.([^%s:\"%]%)>]+)", CutPath)
	text = text:gsub("[Aa]dd[Oo]ns/([^/%s\"%]]+)/[^%s:\"%]%)>]*", OtherAddon)
	return text
end

-- True for a line in SpookieUI's own files (not SpookieUI_AuctionHistory's).
local function OwnLine(line)
	return line:find("[Aa]dd[Oo]ns/SpookieUI/") ~= nil or line:find("^%[?SpookieUI/") ~= nil
		or line:find("^%[string \"@?SpookieUI/") ~= nil
end

-- The stack lines in SpookieUI's own files, cleaned and cut (at most MAX_STACK).
local function OwnStack(stack)
	local out = {}
	if type(stack) ~= "string" or issecret(stack) then return out end
	for line in stack:gmatch("[^\n]+") do
		line = line:gsub("\\", "/")
		if OwnLine(line) then
			out[#out + 1] = Clip(Clean(line), 140)
			if #out >= MAX_STACK then break end
		end
	end
	return out
end

-- One key for a message whichever way it was stored (BugGrabber's copy and ours of one error).
local function Key(text)
	return (tostring(text):gsub("\\", "/"):gsub("^%s+", ""):gsub("^[^%s]-[Aa]dd[Oo]ns/", ""):sub(1, 200):lower())
end

-- This session's SpookieUI errors in !BugGrabber (when it is loaded), newest first: errors in our files and taint
-- naming SpookieUI. Only read when someone asks.
local function GrabberErrors()
	local out = {}
	local grabber = _G.BugGrabber
	if type(grabber) ~= "table" or type(grabber.GetDB) ~= "function" then return out end
	local list = Call(grabber.GetDB, grabber)
	if type(list) ~= "table" then return out end
	local session = type(grabber.GetSessionId) == "function" and Call(grabber.GetSessionId, grabber) or nil
	local first = math.max(1, #list - 300)
	for i = #list, first, -1 do
		local e = list[i]
		if type(e) == "table" and (session == nil or e.session == session) then
			local message, stack = Plain(e.message, "string") or "", Plain(e.stack, "string") or ""
			local both = (message .. "\n" .. stack):gsub("\\", "/")
			-- BugGrabber's own lines for a blocked action ("[ADDON_ACTION_BLOCKED] AddOn 'SpookieUI' tried ...") are
			-- counted as blocked actions, not again as errors.
			if (both:find("[Aa]dd[Oo]ns/SpookieUI/") or both:find("'SpookieUI'", 1, true)) and not message:find("^%[ADDON_ACTION_") then
				out[#out + 1] = { text = message, stack = stack, count = tonumber(e.counter) or 1 }
			end
		end
	end
	return out
end

-- SpookieUI's errors this session, newest first: !BugGrabber's (they carry a stack) and the ones SpookieUI caught
-- itself (Core.lua ns.HandleError) that BugGrabber does not have.
local function Errors()
	local list, seen = GrabberErrors(), {}
	for _, e in ipairs(list) do seen[Key(e.text)] = true end
	local own = ns.ownErrors or {}
	for i = #own, 1, -1 do
		local e = own[i]
		if not seen[Key(e.text)] then
			seen[Key(e.text)] = true
			-- (the message alone as text, its stack apart: OwnStack cleans and cuts it like BugGrabber's)
			list[#list + 1] = { text = e.message or e.text, count = e.count, stack = e.stack }
		end
	end
	return list
end

local function Field(value)
	return Clip((tostring(value or "?"):gsub("[|%c]", "")), 24)
end

-- The answer to "Q1".
function A.Status()
	local _, class = UnitClass("player")
	local level = Plain(UnitLevel("player"), "number") or 0
	return ("A1|%s|%s|%d|%d|%d"):format(Field(ns.VERSION), Field(Plain(class, "string")), level, #Errors(), blocked.count)
end

-- The text an "E1" is answered with: the latest MAX_ERRORS errors and the blocked actions, one line each with its
-- own stack lines under it; a backslash is a line break.
function A.ErrorText()
	local lines = {}
	local list = Errors()
	for i = 1, math.min(#list, MAX_ERRORS) do
		local e = list[i]
		lines[#lines + 1] = ("%d) x%d %s"):format(i, e.count or 1, Clip(Clean(e.text), 240))
		for _, line in ipairs(OwnStack(e.stack)) do lines[#lines + 1] = "   " .. line end
	end
	if #list > MAX_ERRORS then lines[#lines + 1] = ("(%d more)"):format(#list - MAX_ERRORS) end
	if blocked.count > 0 then
		lines[#lines + 1] = ("Blocked actions: %d, last: %s"):format(blocked.count, Clean(table.concat(blocked.last, ", ")))
	end
	if #lines == 0 then lines[1] = "No SpookieUI errors this session." end
	return Clip(table.concat(lines, "\\"), PART * MAX_PARTS)
end

-- The text as "T1" messages of at most PART bytes, never cut inside a UTF-8 character.
function A.Parts(text)
	local chunks, at = {}, 1
	while at <= #text and #chunks < MAX_PARTS do
		local stop = math.min(#text, at + PART - 1)
		while stop < #text and stop > at do
			local byte = text:byte(stop + 1)
			if byte < 128 or byte >= 192 then break end -- the next byte starts a character
			stop = stop - 1
		end
		chunks[#chunks + 1] = text:sub(at, stop)
		at = stop + 1
	end
	local out = {}
	for i, chunk in ipairs(chunks) do out[i] = ("T1|%d|%d|%s"):format(i, #chunks, chunk) end
	return out
end

--------------------------------------------------------------------------------
-- Sending
--------------------------------------------------------------------------------

local function Sent(result)
	return result == nil or result == true or result == 0
end

-- One message to the asker. Returns the client's result.
local function SendOne(asker, message)
	if asker.bn then
		local send = (C_BattleNet and C_BattleNet.SendGameData) or BNSendGameData
		if type(send) ~= "function" then return 9 end
		local ok, result = pcall(send, asker.bn, PREFIX, message)
		return ok and result or 9
	end
	local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, message, "WHISPER", asker.sender)
	if not ok then result = 9 end
	-- The whisper was refused (another realm the client cannot whisper, a name it does not know): a group or guild
	-- question is answered over its own channel. The error text only ever goes by whisper.
	-- Not when the asker went offline (TargetOffline, 12).
	if not Sent(result) and not RETRY_RESULTS[result] and result ~= 12 and asker.channel ~= "WHISPER" and message:sub(1, 2) == "A1" then
		ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, message, asker.channel)
		if not ok then result = 9 end
	end
	return result
end

-- The send of one answer ended. Sent whole: the asker's gap runs from its first part (stamped when that went). Given
-- up (refused, or held back MAX_TRIES times; 0.99.115): the asker is not held back for an answer that never came, and
-- an error text cut short says so with "T1|0|<parts>|failed" (one try; a SpookieProbe before 0.21.1 drops it, part 0
-- being out of its range) so the helper's window does not wait for the missing parts.
local function Ended(job, whole)
	job.pending[job.asker.key] = nil
	if whole then return end
	-- The wait is lifted even after part 1 went out: the asker is told "failed" and asks again with a click
	-- (SpookieProbe's users window), which must not be held back.
	job.last[job.asker.key] = nil
	if job.kind == "E" and on then SendOne(job.asker, ("T1|0|%d|failed"):format(#job.messages)) end
end

-- The messages one after the other, 0.3 s apart; a message the client held back is tried again later.
local function SendAll(job, index, tries)
	if not on then job.pending[job.asker.key] = nil return end
	index, tries = index or 1, tries or 1
	local message = job.messages[index]
	if not message then Ended(job, true) return end
	local locked = Call(C_ChatInfo.InChatMessagingLockdown) == true
	local result = locked and 11 or SendOne(job.asker, message)
	if not Sent(result) then
		if RETRY_RESULTS[result] and tries < MAX_TRIES then
			C_Timer.After(RETRY, Guard(function() SendAll(job, index, tries + 1) end))
		else
			Ended(job, false)
		end
		return
	end
	if index == 1 then job.last[job.asker.key] = GetTime() end
	if job.messages[index + 1] then
		C_Timer.After(0.3, Guard(function() SendAll(job, index + 1, 1) end))
	else
		Ended(job, true)
	end
end

-- A question accepted: answered after its wait, unless the asker was answered a moment ago or an answer to them is
-- still on its way (waiting, or held back by the client).
local function Take(kind, asker)
	local now = GetTime()
	local last = kind == "E" and lastText or lastAnswer
	local pending = kind == "E" and pendingText or pendingAnswer
	if pending[asker.key] then return end
	if last[asker.key] and now - last[asker.key] < (kind == "E" and TEXT_GAP or ASKER_GAP) then return end
	pending[asker.key] = true
	local wait = SPREAD_CHANNELS[asker.channel] and (1 + math.random() * SPREAD) or (0.2 + math.random() * 0.5)
	C_Timer.After(wait, Guard(function()
		if not on then pending[asker.key] = nil return end
		-- An error while building the answer must not block this asker for the session (review 2026-11-15).
		local ok, messages = pcall(function() return kind == "E" and A.Parts(A.ErrorText()) or { A.Status() } end)
		if not ok or type(messages) ~= "table" then
			pending[asker.key] = nil
			if not ok then error(messages, 0) end
			return
		end
		SendAll({ kind = kind, asker = asker, messages = messages, last = last, pending = pending })
	end))
end

local function Kind(text)
	if text == "Q1" then return "Q" end
	if text == "E1" then return "E" end
	return nil
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local Handle = Guard(function(event, prefix, text, channel, sender)
	if issecret(text) or issecret(channel) or issecret(sender) then return end
	local kind = type(text) == "string" and Kind(text)
	if not kind then return end
	if event == "BN_CHAT_MSG_ADDON" then
		local id = Plain(sender, "number") -- the sender's game account
		if not id then return end
		local info = EachBattleNetGame(function(game) return Plain(game.gameAccountID, "number") == id end)
		if not info then return end
		local name = Plain(info.characterName, "string")
		Take(kind, { bn = id, channel = "WHISPER", key = name and Short(name):lower() or ("bn" .. id) })
		return
	end
	if type(channel) ~= "string" or type(sender) ~= "string" or sender == "" or IsSelf(sender) then return end
	if kind == "E" and channel ~= "WHISPER" then return end
	if not Allowed(channel, sender) then return end
	Take(kind, { sender = sender, channel = channel, key = Short(sender):lower() })
end)

local function OnEvent(_, event, a, b, c, d)
	if event == "CHAT_MSG_ADDON" or event == "BN_CHAT_MSG_ADDON" then
		-- Every addon's messages come through here: a cheap look at the prefix first.
		if issecret(a) or a ~= PREFIX then return end
		Handle(event, a, b, c, d)
	elseif not issecret(a) and a == addonName then -- ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN: addon, function
		blocked.count = blocked.count + 1
		local fn = Plain(b, "string")
		if fn then
			for i = #blocked.last, 1, -1 do if blocked.last[i] == fn then table.remove(blocked.last, i) end end
			table.insert(blocked.last, 1, Clip(fn, 60))
			if #blocked.last > 3 then blocked.last[4] = nil end
		end
	end
end

local EVENTS = { "CHAT_MSG_ADDON", "BN_CHAT_MSG_ADDON", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }

-- General > Errors > Answer help checks: on registers the prefix (once) and the events, off unregisters them.
function A.Refresh(enabled)
	on = enabled and true or false
	if not on then
		if frame then frame:UnregisterAllEvents() end
		return
	end
	if not frame then
		frame = CreateFrame("Frame")
		frame:SetScript("OnEvent", OnEvent)
	end
	if not prefixAsked then
		prefixAsked = true
		Call(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
	end
	for _, event in ipairs(EVENTS) do
		local valid = not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event)
		if valid then pcall(frame.RegisterEvent, frame, event) end
	end
end

-- For docs/harness/answer.lua: whether it is on, and a fresh start of the per-asker waits and the blocked count.
function A.IsOn() return on end
function A.ResetForTest()
	lastAnswer, lastText = {}, {}
	pendingAnswer, pendingText = {}, {}
	blocked = { count = 0, last = {} }
end
