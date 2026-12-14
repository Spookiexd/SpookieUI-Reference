-- Layer friends (0.99.139; the user, 2026-11-15: "..."): friends and guild members who run SpookieUI tell each other their layer, and
-- the Layer window lists them with it (Modules/Guide/LayerPanel.lua).
--
-- Messages: a prefix of their own, "SpookieLayer" (0.99.140: not UI/Answer.lua's "SpookieUI", so neither eats the other's
-- share of the client's per-prefix budget), plain text:
--   "L1|<zone>|<number>|<side>|<CLASS>|<h or ->[|q]"   my layer now: the zone's uiMapID and the layer number ("-" when
--                                                     unread or in an instance), A / H, the class token, hosting;
--                                                     q: "and tell me yours" (sent when the window opens)
-- Routes, each message to everyone at once:
--   * the guild: one GUILD message (the server hands it only to the guild);
--   * character friends online: a WHISPER each (same faction only; the game whispers no one of the other side);
--   * Battle.net friends in this game (WoW, Forever's project): C_BattleNet.SendGameData to their game account - the
--     one route that reaches the other faction (BattleNetDocumentation.lua; BNSendGameData / C_BattleNet.SendGameData in
--     references/live/launch). A Battle.net friend's character is not whispered as well.
-- When: at the start (a few seconds in), when what I would say changes (zone, number, hosting), every HEARTBEAT, and
-- with q when the Layer window opens (at most once in ASK_GAP). A q is answered to its sender once in ANSWER_GAP.
-- Messages go through one queue paced to the client's addon budget (BUDGET at once, then one a second).
-- Who is believed: GUILD from the guild; WHISPER only from a character friend or guild member; Battle.net data only
-- from a friend's game account (the name read from that account, never from the text).
-- Privacy: the list lives in memory (names, for the window) and goes with a /reload; nothing of it is saved.
-- Cost: nothing unless Layer runs (Layer.lua starts and stops it); then one heartbeat ticker.

local _, ns = ...

local Guard = ns.Guard("layer friends")
local Plain, Call = ns.Plain, ns.Call
local P = ns.LayerProtocol

local LF = {}
ns.LayerFriends = LF

LF.PREFIX = "SpookieLayer"
LF.HEARTBEAT, LF.KEEP, LF.SEND_GAP, LF.ASK_GAP, LF.ANSWER_GAP = 300, 720, 10, 30, 10
LF.MAX_WHISPERS, LF.MAX_BN, LF.BUDGET = 20, 30, 8

local running = false
local ticker
local peers = {}        -- key -> { name, zone, layer, side, class, host, at, sender, bn, via } (memory only)
local lastText, lastSentAt, lastAskAt, sendLater = nil, -1000, -1000, false
local answered = {}     -- key -> GetTime() of our last answer to a q
local queue, budget, budgetAt, draining = {}, LF.BUDGET, 0, false
local stats = { sent = 0, received = 0, refused = 0 }

local function Now() return GetTime() end
local function Layer() return ns.Layer end
local function Side()
	local side = Plain((UnitFactionGroup("player")), "string")
	return side == "Alliance" and "A" or side == "Horde" and "H" or "-"
end
function LF.Side() return Side() end

--------------------------------------------------------------------------------
-- The message
--------------------------------------------------------------------------------

function LF.Encode(o)
	return ("L1|%s|%s|%s|%s|%s%s"):format(o.zone and tostring(o.zone) or "-", o.layer or "-", o.side or "-",
		o.class or "-", o.host and "h" or "-", o.ask and "|q" or "")
end

-- { zone, layer, side, class, host, ask } or nil.
function LF.Decode(text)
	if type(text) ~= "string" then return nil end
	local zone, layer, side, class, host, rest = text:match("^L1|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)(.*)$")
	if not zone then return nil end
	return { zone = tonumber(zone), layer = (layer ~= "-" and layer:match("^%d+$")) and layer or nil,
		side = (side == "A" or side == "H") and side or nil, class = class:match("^%u+$") and class or nil,
		host = host == "h", ask = rest == "|q" }
end

local function Mine(ask)
	local L = Layer()
	local zone = L.Zone()
	return LF.Encode({ zone = zone, layer = L.Key(), side = Side(), class = Plain((select(2, UnitClass("player"))), "string"),
		host = L.Hosting(), ask = ask })
end
LF.Mine = Mine

--------------------------------------------------------------------------------
-- Routes and the paced queue
--------------------------------------------------------------------------------

-- fn(info) for each Battle.net friend's online WoW game account of this game.
local function EachGame(fn)
	local BN = C_BattleNet
	if not (BN and BN.GetFriendNumGameAccounts and BN.GetFriendGameAccountInfo) then return end
	local friends = Plain(Call(BNGetNumFriends), "number") or 0
	for i = 1, math.min(friends, 200) do
		local games = Plain(Call(BN.GetFriendNumGameAccounts, i), "number") or 0
		for j = 1, math.min(games, 10) do
			local info = Call(BN.GetFriendGameAccountInfo, i, j)
			local project = Plain(rawget(_G, "WOW_PROJECT_ID"), "number")
			local theirs = type(info) == "table" and Plain(info.wowProjectID, "number") or nil
			if type(info) == "table" and Plain(info.isOnline) == true and Plain(info.clientProgram) == (rawget(_G, "BNET_CLIENT_WOW") or "WoW")
				and (theirs == nil or project == nil or theirs == project) then
				if fn(info) then return info end
			end
		end
	end
end

local function GameById(id)
	local found
	EachGame(function(info) if Plain(info.gameAccountID, "number") == id then found = info return true end end)
	return found
end

-- Everyone to tell: { { chan = "GUILD" } | { chan = "WHISPER", to = name } | { bn = gameAccountID } }.
function LF.Routes()
	local list, viaBN = {}, {}
	local n = 0
	EachGame(function(info)
		local id = Plain(info.gameAccountID, "number")
		if id and n < LF.MAX_BN then
			n = n + 1
			list[#list + 1] = { bn = id }
			local name = Plain(info.characterName, "string")
			if name then viaBN[P.Short(name)] = true end
		end
	end)
	if IsInGuild() then list[#list + 1] = { chan = "GUILD" } end
	local FL = C_FriendList
	local count = Plain(Call(FL.GetNumFriends), "number") or 0
	local w = 0
	for i = 1, math.min(count, 200) do
		local info = Call(FL.GetFriendInfoByIndex, i)
		local name = type(info) == "table" and Plain(info.connected) == true and Plain(info.name, "string") or nil
		if name and not viaBN[P.Short(name)] and w < LF.MAX_WHISPERS then
			w = w + 1
			list[#list + 1] = { chan = "WHISPER", to = name }
		end
	end
	return list
end

local function Budget()
	local now = Now()
	budget = math.min(LF.BUDGET, budget + (now - budgetAt))
	budgetAt = now
	return budget
end

-- Battle.net's Appear Offline on: nothing is sent, so no friend or guild member sees you online through the Layer
-- window (the map's sharing does the same: SpookieUI_Map Friends.lua). Read from your own account's info, a few
-- times a minute at most; false where the client cannot say.
local offline = { at = -1000, on = false }
function LF.AppearOffline()
	local now = Now()
	if now - offline.at < 5 then return offline.on end
	offline.at = now
	local on = false
	local BN = C_BattleNet
	if BNGetInfo and BN and BN.GetAccountInfoByID then
		local ok, _, _, account = pcall(BNGetInfo)
		account = ok and Plain(account, "number") or nil
		local info = account and Call(BN.GetAccountInfoByID, account)
		if type(info) == "table" then
			local game = type(info.gameAccountInfo) == "table" and info.gameAccountInfo or nil
			on = Plain(info.appearOffline) == true or (game ~= nil and Plain(game.isAppearOffline) == true)
		end
	end
	offline.on = on
	return on
end

local function SendOne(item)
	if LF.AppearOffline() then return end
	local ok, result
	if item.bn then
		local send = (C_BattleNet and C_BattleNet.SendGameData) or rawget(_G, "BNSendGameData")
		if type(send) ~= "function" then return end
		ok, result = pcall(send, item.bn, LF.PREFIX, item.text)
	else
		ok, result = pcall(C_ChatInfo.SendAddonMessage, LF.PREFIX, item.text, item.chan, item.to)
	end
	result = ok and Plain(result) or 9
	if result == nil or result == 0 or result == true then stats.sent = stats.sent + 1 else stats.refused = stats.refused + 1 end
end

local function Drain()
	draining = false
	if not running then queue = {} return end
	while #queue > 0 and Budget() >= 1 do
		budget = budget - 1
		SendOne(table.remove(queue, 1))
	end
	if #queue > 0 then
		draining = true
		C_Timer.After(1, Guard(Drain))
	end
end

local function Queue(text, routes)
	for _, r in ipairs(routes) do
		-- (one waiting message per route: a newer one takes its place)
		local replaced = false
		for _, q in ipairs(queue) do
			if q.bn == r.bn and q.chan == r.chan and q.to == r.to then q.text, replaced = text, true break end
		end
		if not replaced then queue[#queue + 1] = { text = text, bn = r.bn, chan = r.chan, to = r.to } end
	end
	if not draining then Drain() end
end

--------------------------------------------------------------------------------
-- Telling
--------------------------------------------------------------------------------

-- Tells everyone my layer: when it changed (or force), at most once in SEND_GAP (a later change waits for the gap).
function LF.Tell(force, ask)
	if not running then return false end
	local text = Mine(ask)
	if not force and not ask and text == lastText then return false end
	local now = Now()
	if now - lastSentAt < LF.SEND_GAP then
		if not sendLater then
			sendLater = true
			C_Timer.After(LF.SEND_GAP - (now - lastSentAt), Guard(function() sendLater = false LF.Tell(force, ask) end))
		end
		return false
	end
	lastText, lastSentAt = Mine(false), now
	Queue(text, LF.Routes())
	return true
end

-- The window opened: mine with "tell me yours", at most once in ASK_GAP.
function LF.Ask()
	if not running or Now() - lastAskAt < LF.ASK_GAP then return false end
	lastAskAt = Now()
	lastSentAt = -1000 -- (an ask is never held back by the change gap)
	return LF.Tell(true, true)
end

--------------------------------------------------------------------------------
-- Hearing
--------------------------------------------------------------------------------

local function IsFriendOrGuild(short)
	local FL = C_FriendList
	local friend = FL.GetFriendInfo and Call(FL.GetFriendInfo, short) or nil
	if type(friend) == "table" then return true end
	if IsInGuild() and C_GuildInfo and C_GuildInfo.MemberExistsByName and Call(C_GuildInfo.MemberExistsByName, short) == true then return true end
	return false
end

-- CHAT_MSG_ADDON / BN_CHAT_MSG_ADDON with our prefix (Layer.lua hands them over). Returns what it did, for the harness.
function LF.OnMessage(event, prefix, text, channel, sender)
	if not running or Plain(prefix) ~= LF.PREFIX then return "skip" end
	text = Plain(text, "string")
	local msg = text and LF.Decode(text)
	if not msg then return "skip" end
	local peer
	if event == "BN_CHAT_MSG_ADDON" then
		local id = Plain(sender, "number")
		local info = id and GameById(id)
		if not info then return "skip:not a friend" end
		local name = Plain(info.characterName, "string")
		peer = { key = "bn" .. id, name = name or "?", bn = id, via = "bn",
			sender = (name and msg.side == Side()) and name or nil }
	else
		sender = Plain(sender, "string")
		channel = Plain(channel, "string")
		local short = sender and P.Short(sender)
		if not short or short == ns.PlayerName() or short == P.Short(ns.PlayerName()) then return "skip:own" end
		if channel == "WHISPER" then
			if not IsFriendOrGuild(short) then return "skip:not a friend" end
		elseif channel ~= "GUILD" then
			return "skip:channel"
		end
		peer = { key = short, name = short, sender = sender, via = channel == "GUILD" and "guild" or "friend" }
	end
	-- one person, one row: a Battle.net friend who also writes in the guild keeps one entry (by name)
	for key, p in pairs(peers) do
		if key ~= peer.key and p.name == peer.name then peers[key] = nil end
	end
	peer.zone, peer.layer, peer.side, peer.class, peer.host, peer.at = msg.zone, msg.layer, msg.side, msg.class, msg.host, Now()
	peers[peer.key] = peer
	stats.received = stats.received + 1
	if msg.ask then
		local last = answered[peer.key]
		if not (last and Now() - last < LF.ANSWER_GAP) then
			answered[peer.key] = Now()
			local route = peer.bn and { bn = peer.bn } or { chan = "WHISPER", to = sender }
			Queue(Mine(false), { route })
		end
	end
	local L = Layer()
	if L and L.Changed then L.Changed() end
	return "kept"
end

-- Same exact layer as mine: the same zone and number.
function LF.SameAsMine(peer)
	local L = Layer()
	local zone = L.Zone()
	return peer ~= nil and peer.layer ~= nil and peer.zone == zone and peer.layer == L.Key()
end

-- The friends who told us, newest KEEP seconds: on my layer first, then by name.
function LF.Peers()
	local now, list = Now(), {}
	for key, p in pairs(peers) do
		if now - p.at > LF.KEEP then peers[key] = nil else list[#list + 1] = p end
	end
	table.sort(list, function(a, b)
		local sa, sb = LF.SameAsMine(a), LF.SameAsMine(b)
		if sa ~= sb then return sa end
		return tostring(a.name) < tostring(b.name)
	end)
	return list
end

--------------------------------------------------------------------------------
-- Start and stop (Layer.lua's Run and Halt)
--------------------------------------------------------------------------------

local listening = false
function LF.Start()
	if running then return end
	running = true
	if C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, LF.PREFIX) end
	ticker = C_Timer.NewTicker(LF.HEARTBEAT, Guard(function() LF.Tell(true) end))
	C_Timer.After(5, Guard(function() LF.Tell(true) end))
	if not listening then
		listening = true
		-- what I would say changed (zone, number, hosting): tell, within the gap
		Layer().OnChange(function() if running then LF.Tell(false) end end)
	end
end

function LF.Stop()
	running = false
	if ticker then ticker:Cancel() ticker = nil end
	peers, queue, answered = {}, {}, {}
	lastText, sendLater = nil, false
end

function LF.Running() return running end
function LF.StateForTest() return { peers = peers, queue = queue, stats = stats } end
function LF.ResetForTest()
	LF.Stop()
	lastSentAt, lastAskAt, budget, budgetAt, draining = -1000, -1000, LF.BUDGET, 0, false
	stats = { sent = 0, received = 0, refused = 0 }
end
