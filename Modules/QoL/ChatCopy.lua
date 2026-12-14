-- Chat text: the window the chat's C button and /copychat open (Quality of life, "Copy chat"). Every line of a docked
-- chat tab in its own chat colours, chips that filter by kind, a search, and a selection of whole lines whose plain
-- text goes into a copy box. Design: docs/mockups/chat-copy-v2.html (approved 2026-10-01).
--
-- Facts from Blizzard's source for client 1.60.1:
--   * ScrollingMessageFrameMixin:GetMessageInfo(i) returns message, r, g, b and the extra data AddMessage was given;
--     i = 1 is the oldest line (Blizzard_SharedXML/ScrollingMessageFrame.lua:30). For what players say the chat
--     passes info.id, accessID, typeID, the event and its packed arguments (ChatFrameOverrides.lua:684); for system,
--     loot and money lines only info.id (= GetChatTypeIndex(type), ChatTypeInfoColors.lua:12).
--   * The timestamp is part of the message text (TimeUtil.BetterDate in front, ChatFrameOverrides.lua:658), in one of
--     the TIMESTAMP_FORMAT_* formats; "%I:%M %p" has no space after it.
--   * Chat lines can be secret during chat lockdown (rulebook): such a line is shown if a FontString takes it, and is
--     never compared, searched or copied.
--   * CopyToClipboard is protected (rulebook): the copy box selects the text and the player presses Ctrl+C.
--   * SetHyperlinksEnabled is flagged IsProtectedFunction (SimpleFrameAPIDocumentation.lua:1339): that binds protected
--     frames; the rows here are our own unprotected frames (EllesmereUI calls it from addon code on chat frames).
--   * The chat frame's font object (FontableFrameMixin:GetFontObject) carries its font, size and shadow.

local _, ns = ...

local Style, Motion, Widgets = ns.Style, ns.Motion, ns.Widgets
local Guard = ns.Guard("chat text")
local issecretvalue = issecretvalue or function() return false end

local WIDTH, HEIGHT = 640, 440
local MIN_W, MIN_H, MAX_W, MAX_H = 420, 260, 1000, 800
local HEADER, TOOLBAR, COPYROW, FOOTER = 32, 34, 40, 26
local TIME_WIDTH, TIME_GAP, SIDE = 40, 6, 10 -- the time column, the gap after it, a row's left and right padding
local PAD_TOP, PAD_BOTTOM = 4, 6 -- above the oldest line and under the newest
local BAR = 8 -- the scrollbar
local MAX_LINES = 300
local DRAG_SPEED = 400 -- units a second the list scrolls while a drag is past its edge
local ACCENT_CODE = "|cff2dc3e0" -- search hits: Style.colors.accent

local REST_HINT = "Shift-click or drag for several lines." -- the copy box itself says "Click a line, then Ctrl+C"
local PROTECTED_HINT = "This line is protected by the game and can't be copied."

-- The chips. types: the chat types (CHAT_MSG_<type>) each covers, its tooltip says which in words.
local FILTERS = {
	{ key = "all", label = "All" },
	{ key = "say", label = "Say", tip = "Say, yell and emotes, NPCs' too",
		types = { "SAY", "YELL", "EMOTE", "TEXT_EMOTE", "MONSTER_SAY", "MONSTER_YELL", "MONSTER_EMOTE", "MONSTER_WHISPER", "RAID_BOSS_EMOTE", "RAID_BOSS_WHISPER" } },
	{ key = "guild", label = "Guild", tip = "Guild and officer chat, guild achievements and loot",
		types = { "GUILD", "OFFICER", "GUILD_ACHIEVEMENT", "GUILD_ITEM_LOOTED" } },
	{ key = "group", label = "Group", tip = "Party, raid, raid warnings, instance and battleground chat",
		types = { "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER", "MONSTER_PARTY" } },
	{ key = "whisper", label = "Whisper", tip = "Whispers you got and sent, Battle.net ones too, and away replies",
		types = { "WHISPER", "WHISPER_INFORM", "BN_WHISPER", "BN_WHISPER_INFORM", "AFK", "DND" } },
	{ key = "chan", label = "Channels", tip = "Trade, General, LookingForGroup and every other numbered channel",
		types = { "CHANNEL", "CHANNEL_JOIN", "CHANNEL_LEAVE", "CHANNEL_NOTICE", "CHANNEL_NOTICE_USER", "COMMUNITIES_CHANNEL" } },
	{ key = "sys", label = "System", tip = "System messages, loot, money, experience, reputation and skills",
		types = { "SYSTEM", "LOOT", "MONEY", "CURRENCY", "SKILL", "TRADESKILLS", "OPENING", "PET_INFO", "COMBAT_XP_GAIN",
			"COMBAT_HONOR_GAIN", "COMBAT_FACTION_CHANGE", "COMBAT_MISC_INFO", "ACHIEVEMENT", "TARGETICONS", "IGNORED",
			"FILTERED", "RESTRICTED", "BN_INLINE_TOAST_ALERT" } },
}
local GROUP_OF = {}
for _, filter in ipairs(FILTERS) do
	for _, chatType in ipairs(filter.types or {}) do GROUP_OF[chatType] = filter.key end
end

-- Link types GameTooltip:SetHyperlink shows; player and channel links have no tooltip.
local TOOLTIP_LINKS = { item = true, spell = true, enchant = true, quest = true, achievement = true, currency = true, talent = true }

local window, list, sel, copyBox, searchBox, measure
local events -- combat's start, while the window shows (below)
local rows = {}
local chips = {}

local S = {
	lines = {},      -- every line read, oldest first
	view = {},       -- the lines the chip and search let through, oldest first
	incoming = {},   -- new chat lines waiting for the next frame
	filter = "all", query = "",
	scroll = 0, maxScroll = 0, base = PAD_TOP, total = 0,
	pending = 0,     -- new lines that arrived while scrolled up
	copyText = "",
	timeWidth = TIME_WIDTH, lineHeight = 14,
}

local function NoMotion()
	return Motion.reduced or InCombatLockdown()
end

--------------------------------------------------------------------------------
-- Reading a chat line
--------------------------------------------------------------------------------

-- A chat type from the event the chat passed along, else from info.id (GetChatTypeIndex of the type).
local typeById

local function ChatType(id, event)
	if type(event) == "string" and not issecretvalue(event) then
		local chatType = event:match("^CHAT_MSG_(.+)$")
		if chatType then return chatType end
	end
	if type(id) ~= "number" or issecretvalue(id) then return nil end
	if not typeById then
		typeById = {}
		local names = {}
		for chatType in pairs(GROUP_OF) do names[#names + 1] = chatType end
		for n = 1, 20 do names[#names + 1] = "CHANNEL" .. n end
		for _, chatType in ipairs(names) do
			local ok, index = pcall(GetChatTypeIndex, chatType)
			if ok and type(index) == "number" and index > 0 then
				-- Two types on one index: neither is trusted.
				typeById[index] = (typeById[index] == nil) and chatType or false
			end
		end
	end
	return typeById[id] or nil
end

local function GroupOf(chatType)
	if not chatType then return nil end
	if GROUP_OF[chatType] then return GROUP_OF[chatType] end
	if chatType:match("^CHANNEL%d") then return "chan" end
	if chatType:match("^BG_SYSTEM_") or chatType:match("^COMBAT_") then return "sys" end
	return nil
end

-- The client's escape sequences (|c colour, |r, |H link data |h, |T texture |t, |A atlas |a, |K protected name |k,
-- |n, ||) apart from the text that shows, so a line can be searched, marked and copied without breaking a code.
local function Tokenize(text)
	local tokens, pos, len = {}, 1, #text
	while pos <= len do
		local bar = text:find("|", pos, true)
		if not bar then
			tokens[#tokens + 1] = { "text", text:sub(pos) }
			break
		end
		if bar > pos then tokens[#tokens + 1] = { "text", text:sub(pos, bar - 1) } end
		local code = text:sub(bar + 1, bar + 1)
		local kind, stop = "code", nil
		if code == "c" then
			stop = text:match("^|c%x%x%x%x%x%x%x%x()", bar) or text:match("^|cn[^:|]*:()", bar)
			if stop then kind, stop = "color", stop - 1 end
		elseif code == "r" then
			kind, stop = "reset", bar + 1
		elseif code == "H" then
			stop = select(2, text:find("|h", bar + 2, true))
		elseif code == "T" then
			stop = select(2, text:find("|t", bar + 2, true))
		elseif code == "A" then
			stop = select(2, text:find("|a", bar + 2, true))
		elseif code == "K" then
			kind, stop = "name", select(2, text:find("|k", bar + 2, true))
		elseif code == "n" then
			kind, stop = "newline", bar + 1
		elseif code == "|" then
			kind, stop = "pipe", bar + 1
		end
		if not stop then kind, stop = "code", math.min(bar + 1, len) end
		tokens[#tokens + 1] = { kind, text:sub(bar, stop) }
		pos = stop + 1
	end
	return tokens
end

-- What the line says, for the copy box: no colours, a link as its [Name], a protected Battle.net name as "?".
local function TokensText(tokens)
	local out = {}
	for _, token in ipairs(tokens) do
		local kind = token[1]
		if kind == "text" then out[#out + 1] = token[2]
		elseif kind == "pipe" then out[#out + 1] = "|"
		elseif kind == "name" then out[#out + 1] = "?"
		elseif kind == "newline" then out[#out + 1] = " " end
	end
	return (table.concat(out):gsub("%c", "")) -- control bytes make an edit box drop its whole text
end

-- The visible text the search looks in (protected names left out), and where each text token starts in it.
local function Visible(tokens)
	local parts, starts, at = {}, {}, 0
	for index, token in ipairs(tokens) do
		local kind = token[1]
		if kind == "text" or kind == "pipe" then
			local piece = kind == "pipe" and "|" or token[2]
			starts[index] = at
			parts[#parts + 1] = piece
			at = at + #piece
		end
	end
	return table.concat(parts), starts
end

-- The line's text with every hit of query (lower case) in the accent colour. The colours open at a hit are closed
-- before it and opened again after it, so the text after a hit has the colour it had before - whether the client's
-- |r ends the last colour or all of them. nil when nothing in the text matches.
local function Mark(tokens, query)
	local visible, starts = Visible(tokens)
	visible = visible:lower()
	local hits, from = {}, 1
	while true do
		local first, last = visible:find(query, from, true)
		if not first then break end
		hits[#hits + 1] = { first - 1, last } -- start (0-based) and end (exclusive) in the visible text
		from = last + 1
	end
	if #hits == 0 then return nil end
	local out, stack, h = {}, {}, 1
	local function Piece(text, hit)
		if hit then
			out[#out + 1] = string.rep("|r", #stack) .. ACCENT_CODE .. text .. "|r" .. table.concat(stack)
		else
			out[#out + 1] = text
		end
	end
	for index, token in ipairs(tokens) do
		local kind, text = token[1], token[2]
		local base = starts[index]
		if kind == "color" then
			stack[#stack + 1] = text
			out[#out + 1] = text
		elseif kind == "reset" then
			stack[#stack] = nil
			out[#out + 1] = text
		elseif kind == "pipe" then
			while hits[h] and hits[h][2] <= base do h = h + 1 end
			Piece(text, hits[h] and hits[h][1] <= base)
		elseif base then
			local pos, length = 0, #text
			while pos < length do
				while hits[h] and hits[h][2] <= base + pos do h = h + 1 end
				local hit = hits[h]
				if not hit then
					Piece(text:sub(pos + 1))
					break
				end
				local inside = hit[1] <= base + pos
				local stop = math.min(length, (inside and hit[2] or hit[1]) - base)
				Piece(text:sub(pos + 1, stop), inside)
				pos = stop
			end
		else
			out[#out + 1] = text
		end
	end
	return table.concat(out)
end

-- The timestamp the chat put in front, in any of the TIMESTAMP_FORMAT_* formats: time, rest.
local function SplitTime(text)
	local time, rest = text:match("^(%d%d?:%d%d:%d%d [AaPp][Mm])([^%a].*)$")
	if not time then time, rest = text:match("^(%d%d?:%d%d [AaPp][Mm])([^%a].*)$") end
	if time then return time, (rest:gsub("^ ", "")) end
	time, rest = text:match("^(%d%d?:%d%d:%d%d) (.*)$")
	if not time then time, rest = text:match("^(%d%d?:%d%d) (.*)$") end
	if time then return time, rest end
	return nil, text
end

local function Number(value)
	return type(value) == "number" and not issecretvalue(value)
end

-- One line from what GetMessageInfo returns (or what AddMessage was called with); nil for no text at all.
local function ParseLine(message, r, g, b, id, _, _, event, eventArgs)
	local secret = issecretvalue(message)
	if not secret and type(message) ~= "string" then return nil end
	S.seq = (S.seq or 0) + 1
	local line = { seq = S.seq, r = 1, g = 1, b = 1 }
	if Number(r) and Number(g) and Number(b) then line.r, line.g, line.b = r, g, b end
	line.group = GroupOf(ChatType(id, event))
	if secret then
		line.secret, line.raw = true, message
		return line
	end
	line.time, line.body = SplitTime(message)
	line.tokens = Tokenize(line.body)
	line.plain = TokensText(line.tokens)
	line.search = ((line.time and (line.time .. " ") or "") .. Visible(line.tokens)):lower()
	-- "Message": what the player typed (the event's first argument), without channel and name.
	if type(eventArgs) == "table" then
		local ok, typed = pcall(function() return eventArgs[1] end)
		if ok and type(typed) == "string" and not issecretvalue(typed) and typed ~= "" then line.message = TokensText(Tokenize(typed)) end
	end
	return line
end

--------------------------------------------------------------------------------
-- The chat tab the lines come from
--------------------------------------------------------------------------------

local function Readable(frame)
	return type(frame) == "table" and type(frame.GetNumMessages) == "function" and type(frame.GetMessageInfo) == "function"
		and not (IsCombatLog and IsCombatLog(frame))
end

local function SourceFrames()
	local frames = {}
	local docked = GENERAL_CHAT_DOCK and FCFDock_GetChatFrames and FCFDock_GetChatFrames(GENERAL_CHAT_DOCK)
	if type(docked) == "table" then
		for _, frame in ipairs(docked) do
			if Readable(frame) and frame:GetName() then frames[#frames + 1] = frame end
		end
	end
	if #frames == 0 and Readable(ChatFrame1) then frames[1] = ChatFrame1 end
	return frames
end

local function TabName(frame)
	local ok, name = pcall(FCF_GetChatWindowInfo, frame:GetID())
	if ok and type(name) == "string" and not issecretvalue(name) and name ~= "" then return name end
	return frame:GetName() or "Chat"
end

local function SourceChoices()
	local choices = {}
	for _, frame in ipairs(SourceFrames()) do choices[#choices + 1] = { value = frame:GetName(), label = TabName(frame) } end
	return choices
end

-- New lines: read from the tab's history every 0.1 s while the window is open (Watch). Not a post-hook on its
-- AddMessage: on build 70291 that made Blizzard's own self:AddMessage() find nil (ChatFrameOverrides.lua:407, 411x,
-- 2026-10-10; rulebook "hooksecurefunc on a Blizzard manager" - ScrollingMessageFrameMixin:AddMessage is Lua). New
-- lines only queue; the list takes the queue on the next frame, so a burst of lines is one layout.
local marks = setmetatable({}, { __mode = "k" }) -- tab -> its newest history entry (or line count) when last read
local Flush

local Queue = Guard(function(...)
	local line = ParseLine(...)
	if not line then return end
	S.incoming[#S.incoming + 1] = line
	if not S.flushQueued then
		S.flushQueued = true
		C_Timer.After(0, function() Flush() end)
	end
end)

local function OnAdded(frame, ...)
	if frame ~= S.source or not (window and window:IsShown()) then return end
	Queue(...)
end

-- The tab's newest line as it stands: the history buffer's front entry (a table, so a full buffer that drops its
-- oldest line still shows what is new), or the line count where there is no buffer to read.
local function Newest(frame)
	local buffer = frame.historyBuffer
	if type(buffer) == "table" and buffer.GetEntryAtIndex then return buffer:GetEntryAtIndex(1) or false end
	return frame:GetNumMessages() or 0
end

-- The lines added since the last read, oldest first (GetMessageInfo(n) is the newest).
local function ReadNew(frame)
	local mark, n = marks[frame], frame:GetNumMessages() or 0
	local buffer = frame.historyBuffer
	if type(mark) == "number" then
		for i = mark + 1, n do OnAdded(frame, frame:GetMessageInfo(i)) end
	elseif type(buffer) == "table" and buffer.GetEntryAtIndex and mark ~= nil then
		local fresh, found = 0, false
		for k = 1, n do
			if buffer:GetEntryAtIndex(k) == mark then found = true break end
			fresh = k
		end
		-- Not found: the tab was cleared, or it is the first read: nothing queued, the mark starts here.
		if found or mark == false then
			for k = fresh, 1, -1 do OnAdded(frame, frame:GetMessageInfo(n - k + 1)) end
		end
	end
	marks[frame] = Newest(frame)
end

local polling = false
local function Poll()
	polling = false
	if not (window and window:IsShown() and S.source) then return end
	pcall(ReadNew, S.source)
	polling = true
	C_Timer.After(0.1, Poll)
end

-- The window has read the tab in full (ReadSource): new lines count from here.
local function Watch(frame)
	marks[frame] = Newest(frame)
	if not polling then
		polling = true
		C_Timer.After(0.1, Poll)
	end
end

--------------------------------------------------------------------------------
-- Layout: heights measured once per line and width, rows drawn only for what is in sight
--------------------------------------------------------------------------------

local function Matches(line)
	if S.filter ~= "all" and line.group ~= S.filter then return false end
	if S.query == "" then return true end
	return not line.secret and line.search:find(S.query, 1, true) ~= nil
end

local function TextWidth()
	local gap = S.timeWidth > 0 and TIME_GAP or 0
	return math.max(50, (list:GetWidth() or 0) - BAR - SIDE * 2 - S.timeWidth - gap)
end

local function Measure(line, width)
	if line.secret then
		line.height = S.lineHeight + 4
	else
		measure:SetWidth(width)
		measure:SetText(line.body)
		local height = measure:GetStringHeight()
		line.height = math.max(S.lineHeight, math.ceil(Number(height) and height or 0)) + 4
	end
	line.width = width
end

local function Layout()
	local width = TextWidth()
	wipe(S.view)
	local y = 0
	for _, line in ipairs(S.lines) do
		line.vi = nil
		if Matches(line) then
			if line.width ~= width then Measure(line, width) end
			local index = #S.view + 1
			S.view[index] = line
			line.vi, line.top = index, y
			y = y + line.height
		end
	end
	S.total = y
end

-- The view index of the line at content height y (0 = the oldest line's top), clamped to the first and last.
local function IndexAt(y)
	local view = S.view
	if #view == 0 then return nil end
	local low, high = 1, #view
	while low < high do
		local mid = math.floor((low + high + 1) / 2)
		if view[mid].top <= y then low = mid else high = mid - 1 end
	end
	return low
end

-- The chat frame's font object on our strings (font, size, shadow), else the game's chat font.
local function ApplyFont(fontString)
	local object = S.source and S.source.GetFontObject and S.source:GetFontObject()
	if not (object and pcall(fontString.SetFontObject, fontString, object)) then
		Style.SetFont(fontString, "Fonts\\ARIALN.TTF", 14, "")
		fontString:SetShadowOffset(1, -1)
		fontString:SetShadowColor(0, 0, 0, 1)
	end
	-- The chat's font object indents wrapped lines (screenshot 2026-10-01); here they hang flush under the text.
	pcall(fontString.SetIndentedWordWrap, fontString, false)
end

local function FontKey()
	local object = S.source and S.source.GetFontObject and S.source:GetFontObject()
	if not object then return "default" end
	local ok, file, size, flags = pcall(object.GetFont, object)
	return ok and (tostring(file) .. tostring(size) .. tostring(flags)) or "default"
end

local function LinkEnter(row, link)
	if type(link) ~= "string" or issecretvalue(link) then return end
	if not TOOLTIP_LINKS[link:match("^(%a+):") or ""] then return end
	-- Beside the window, level with the row (2026-11-15 tooltip pass: at the cursor it lay on the lines being read and
	-- followed the mouse along the link): on the side with room, the right unless the window sits to the right.
	GameTooltip:SetOwner(row, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local box = window or row
	local left, right, width = box:GetLeft(), box:GetRight(), UIParent:GetWidth()
	-- level with the hovered line, not the window's top
	local top, rowTop = box:GetTop(), row:GetTop()
	local dy = (type(top) == "number" and type(rowTop) == "number") and (rowTop - top) or 0
	if type(left) == "number" and type(right) == "number" and type(width) == "number" and (width - right) < left then
		GameTooltip:SetPoint("TOPRIGHT", box, "TOPLEFT", -4, dy)
	else
		GameTooltip:SetPoint("TOPLEFT", box, "TOPRIGHT", 4, dy)
	end
	if pcall(GameTooltip.SetHyperlink, GameTooltip, link) then GameTooltip:Show() else GameTooltip:Hide() end
end

local function LinkLeave(row)
	if GameTooltip:IsOwned(row) then GameTooltip:Hide() end
end

-- Link tooltips need hyperlinks on the row frame (our own plain frame, so the call is allowed in combat too).
local function EnableLinks(row)
	pcall(row.SetHyperlinksEnabled, row, true)
end

local Press, Release

local function NewRow()
	local row = CreateFrame("Frame", nil, list)
	row:EnableMouse(true)
	row.hover = Style.Solid(row, "BACKGROUND", "panel")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.time = row:CreateFontString(nil, "ARTWORK")
	row.text = row:CreateFontString(nil, "ARTWORK")
	ApplyFont(row.time)
	ApplyFont(row.text)
	row.time:SetPoint("TOPLEFT", SIDE, -2)
	row.time:SetJustifyH("LEFT")
	row.time:SetWordWrap(false)
	row.time:SetTextColor(Style.Color("muted"))
	row.text:SetJustifyH("LEFT")
	row.text:SetJustifyV("TOP")
	row.text:SetNonSpaceWrap(true)
	row.tag = Style.Text(row, 11, "faint")
	row.tag:SetPoint("TOPRIGHT", -SIDE, -3)
	row.tag:SetText("protected")
	row.tag:Hide()
	row:SetScript("OnEnter", function(self)
		self.hover:Show()
		self.tag:SetTextColor(Style.Color("muted"))
	end)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		self.tag:SetTextColor(Style.Color("faint"))
	end)
	row:SetScript("OnMouseDown", Guard(function(self, button)
		if button == "LeftButton" then Press(self.line, IsShiftKeyDown()) end
	end))
	row:SetScript("OnMouseUp", Guard(function(_, button)
		if button == "LeftButton" then Release() end
	end))
	row:SetScript("OnHyperlinkEnter", LinkEnter)
	row:SetScript("OnHyperlinkLeave", LinkLeave)
	EnableLinks(row)
	rows[#rows + 1] = row
	return row
end

-- Fills a row for a line; nothing is set again while the row keeps its line, search and font.
local function ShowLine(row, line)
	if row.line == line and row.query == S.query and row.font == S.fontKey and row.timeWidth == S.timeWidth then return end
	if row.line ~= line then
		Motion.Stop(row, "fade")
		row:SetAlpha(1)
	end
	if row.font ~= S.fontKey then
		ApplyFont(row.time)
		ApplyFont(row.text)
		row.time:SetTextColor(Style.Color("muted"))
	end
	row.line, row.query, row.font, row.timeWidth = line, S.query, S.fontKey, S.timeWidth
	row.time:SetWidth(math.max(1, S.timeWidth))
	row.time:SetShown(S.timeWidth > 0)
	row.time:SetText(line.time or "")
	local left = SIDE + (S.timeWidth > 0 and (S.timeWidth + TIME_GAP) or 0)
	row.text:ClearAllPoints()
	row.text:SetPoint("TOPLEFT", left, -2)
	row.text:SetPoint("TOPRIGHT", -(SIDE + (line.secret and 64 or 0)), -2)
	row.text:SetTextColor(line.r, line.g, line.b)
	row.tag:SetShown(line.secret == true)
	if line.secret then
		-- One line, as tall as any: the height of a secret text cannot be read.
		row.text:SetWordWrap(false)
		if not pcall(row.text.SetText, row.text, line.raw) then row.text:SetText("Protected line") end
	else
		row.text:SetWordWrap(true)
		row.text:SetText(S.query ~= "" and Mark(line.tokens, S.query) or line.body)
	end
end

local PositionSelection

local function UpdateScrollbar(viewport, content)
	local track = list.track
	if S.maxScroll <= 0 or viewport <= 0 then
		track:Hide()
		return
	end
	track:Show()
	local thumbHeight = math.max(24, viewport * viewport / content)
	track.thumb:SetHeight(thumbHeight)
	track.thumb:ClearAllPoints()
	track.thumb:SetPoint("TOPRIGHT", track, "TOPRIGHT", 0, -(viewport - thumbHeight) * S.scroll / S.maxScroll)
end

local function Render(again)
	local viewport = list:GetHeight() or 0
	local grew = false
	local content = PAD_TOP + S.total + PAD_BOTTOM
	S.maxScroll = math.max(0, content - viewport)
	S.scroll = math.max(0, math.min(S.maxScroll, S.scroll))
	-- Newest at the bottom, like the chat: a short list sits on the bottom edge.
	S.base = PAD_TOP + math.max(0, viewport - content)
	local used = 0
	local first = IndexAt(S.scroll - S.base) or 1
	for index = first, #S.view do
		local line = S.view[index]
		local y = S.base + line.top - S.scroll
		if y >= viewport then break end
		used = used + 1
		local row = rows[used] or NewRow()
		ShowLine(row, line)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
		row:SetPoint("TOPRIGHT", list, "TOPRIGHT", -BAR, -y)
		-- The drawn text is the truth: a row that wraps to more lines than the ruler said takes its height (screenshot
		-- 2026-10-09: the login line with the support link wrapped to 3 lines in a 2-line row and covered the next).
		if not line.secret then
			local drawn = row.text:GetStringHeight()
			-- A row that showed a protected (secret) line keeps a secret measure for a while: read it only when plain
			-- (2026-11-09, BugSack: numeric conversion on a secret number at a reused row in The Drowned City).
			drawn = Number(drawn) and math.ceil(drawn) + 4 or 0
			if drawn > line.height then line.height = drawn grew = true row:SetHeight(drawn) end
		end
		row:SetHeight(line.height)
		row:Show()
	end
	if grew and not again then
		Layout()
		return Render(true)
	end
	for index = used + 1, #rows do
		rows[index]:Hide()
		rows[index].line = nil
	end
	PositionSelection()
	UpdateScrollbar(viewport, content)
end

local function AtBottom()
	return S.scroll >= S.maxScroll - 1
end

local function HideNewBar()
	S.pending = 0
	local bar = list.newBar
	if not bar:IsShown() or bar.leaving then return end
	if NoMotion() then
		bar:Hide()
		return
	end
	bar.leaving = true
	Motion.Run(bar, "show", 0.15, 0, function(p)
		bar:SetAlpha(1 - p)
		bar:SetPoint("BOTTOM", list, "BOTTOM", 0, 8 - 6 * p)
	end, function()
		bar.leaving = nil
		bar:Hide()
	end, function(t) return t * t end)
end

local function SetScroll(y)
	S.scroll = y
	Render()
	if S.pending > 0 and AtBottom() then HideNewBar() end
end

--------------------------------------------------------------------------------
-- Selection and the copy box
--------------------------------------------------------------------------------

local function Range()
	local a, b = S.anchor and S.anchor.vi, S.focus and S.focus.vi
	if not (a and b) then return nil end
	if a > b then a, b = b, a end
	return a, b
end

function PositionSelection()
	if not sel.on then return end
	local y = S.base + sel.top - S.scroll
	sel:ClearAllPoints()
	sel:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
	sel:SetPoint("TOPRIGHT", list, "TOPRIGHT", -BAR, -y)
	sel:SetHeight(math.max(1, sel.height))
end

-- The block over the selected rows. slide: it moves from where it was (a click, a shift-click); a drag, a filter, a
-- new line or a resize put it in place at once.
local function UpdateSelection(slide)
	local a, b = Range()
	if not a then
		if sel.on then
			sel.on = false
			Motion.Stop(sel, "rect")
			if NoMotion() then
				sel:Hide()
			else
				Motion.Run(sel, "alpha", 0.12, 0, function(p) sel:SetAlpha(1 - p) end, function() sel:Hide() end)
			end
		end
		return
	end
	local top = S.view[a].top
	local height = S.view[b].top + S.view[b].height - top
	if sel.on and slide and not NoMotion() then
		local fromTop, fromHeight = sel.top, sel.height
		Motion.Run(sel, "rect", 0.14, 0, function(p)
			sel.top, sel.height = fromTop + (top - fromTop) * p, fromHeight + (height - fromHeight) * p
			PositionSelection()
		end)
	else
		-- Appears at the clicked row; never slides in from nowhere.
		Motion.Stop(sel, "rect")
		sel.top, sel.height = top, height
	end
	if not sel.on then
		sel.on = true
		Motion.Stop(sel, "alpha")
		sel:SetAlpha(1)
		sel:Show()
	end
	PositionSelection()
end

-- The footer hint has four kinds: rest, selection, protected and copied. It fades in only when the kind changes and
-- no drag is running; a new count within the same kind ("3 lines" -> "4 lines") is set at full strength.
local HINT_COLORS = { rest = "muted", selection = "text", protected = "muted", copied = "ok" }

local function SetHint(kind, text)
	local hint = window.hint
	if hint:GetText() == text and hint.kind == kind then return end
	S.hintToken = (S.hintToken or 0) + 1
	local fade = hint.kind ~= kind and not S.dragging and not NoMotion()
	hint:SetText(text)
	hint.kind = kind
	hint:SetTextColor(Style.Color(HINT_COLORS[kind]))
	if fade then
		Motion.Run(hint, "alpha", 0.12, 0, function(p) hint:SetAlpha(p) end)
	else
		Motion.Stop(hint, "alpha")
		hint:SetAlpha(1)
	end
end

local function PlainOf(line)
	if S.mode == "message" then return line.message or line.plain end
	return line.time and (line.time .. " " .. line.plain) or line.plain
end

local function ShowCopyText(text)
	S.copyText = text
	copyBox:SetText(text)
	copyBox:SetCursorPosition(0)
	copyBox.placeholder:SetShown(text == "")
end

-- The selected lines' plain text into the copy box; focus: also focused and fully highlighted, for Ctrl+C.
local function FillCopy(focus)
	local a, b = Range()
	local out, left = {}, 0
	for index = a or 1, a and b or 0 do
		local line = S.view[index]
		if line.secret then left = left + 1 else out[#out + 1] = PlainOf(line) end
	end
	ShowCopyText(table.concat(out, "\n"))
	if #out == 0 then
		SetHint("rest", REST_HINT)
		return
	end
	-- In combat the box does not take the keyboard by itself (the movement keys would stop): the player clicks it.
	local combat = InCombatLockdown()
	if #out > 1 or left > 0 then
		SetHint("selection", ("%d %s selected%s - %s"):format(#out, #out == 1 and "line" or "lines", left > 0 and (", " .. left .. " protected left out") or "",
			combat and "click the box, then Ctrl+C" or "Ctrl+C to copy"))
	else
		SetHint("selection", combat and "Click the box, then Ctrl+C" or "Ctrl+C to copy")
	end
	if focus then
		if not combat then copyBox:SetFocus() end
		copyBox:SetCursorPosition(0)
		copyBox:HighlightText()
	end
end

local function ClearSelection()
	S.anchor, S.focus = nil, nil
	UpdateSelection(false)
	ShowCopyText("")
	SetHint("rest", REST_HINT)
end

-- The pointer is polled while the button is down: whole rows from the pressed one to the one under the pointer,
-- shrinking when it comes back, and the list scrolls while the pointer is past its top or bottom edge.
local Track

local function LineAtCursor(elapsed)
	local _, cursorY = GetCursorPosition()
	local top, bottom = list:GetTop(), list:GetBottom()
	if type(cursorY) ~= "number" or not (top and bottom) then return nil end
	local y = cursorY / list:GetEffectiveScale()
	if y > top then SetScroll(S.scroll - DRAG_SPEED * elapsed)
	elseif y < bottom then SetScroll(S.scroll + DRAG_SPEED * elapsed) end
	y = math.min(top - 2, math.max(bottom + 2, y))
	local index = IndexAt(top - y - S.base + S.scroll)
	return index and S.view[index]
end

local function DragUpdate(_, elapsed)
	if not IsMouseButtonDown("LeftButton") then
		Release()
		return
	end
	Track(LineAtCursor(elapsed))
end

function Press(line, shift)
	if not line then return end
	local extend = shift and S.anchor and S.anchor.vi
	if line.secret and not extend then
		SetHint("protected", PROTECTED_HINT)
		return
	end
	-- A click on the one selected line takes the selection away again (on release, if the pointer did not move).
	S.toggle = not extend and S.anchor == line and S.focus == line
	if extend then S.focus = line else S.anchor, S.focus = line, line end
	S.dragging, S.moved = true, false
	UpdateSelection(true)
	FillCopy(false)
	list:SetScript("OnUpdate", Guard(DragUpdate))
end

function Track(line)
	if not S.dragging or not line or line == S.focus then return end
	S.focus, S.moved = line, true
	UpdateSelection(false)
	FillCopy(false)
end

function Release()
	if not S.dragging then return end
	S.dragging = false
	list:SetScript("OnUpdate", nil)
	if S.toggle and not S.moved then
		ClearSelection()
		return
	end
	FillCopy(true)
end

local function SelectAll()
	local first, last
	for _, line in ipairs(S.view) do
		if not line.secret then
			first = first or line
			last = line
		end
	end
	if not first then return end
	S.anchor, S.focus = first, last
	UpdateSelection(true)
	FillCopy(true)
end

--------------------------------------------------------------------------------
-- Chips, count, empty states
--------------------------------------------------------------------------------

local function PlaceUnderline(slide)
	local chip = chips[S.filter]
	local under = window.under
	local toX, toWidth = chip.x, chip:GetWidth()
	if slide and under.x and not NoMotion() then
		local fromX, fromWidth = under.x, under.w
		Motion.Run(under, "slide", 0.14, 0, function(p)
			under.x, under.w = fromX + (toX - fromX) * p, fromWidth + (toWidth - fromWidth) * p
			under:SetPoint("BOTTOMLEFT", window.toolbar, "BOTTOMLEFT", under.x, 0)
			under:SetWidth(math.max(1, under.w))
		end)
	else
		Motion.Stop(under, "slide")
		under.x, under.w = toX, toWidth
		under:SetPoint("BOTTOMLEFT", window.toolbar, "BOTTOMLEFT", toX, 0)
		under:SetWidth(math.max(1, toWidth))
	end
end

local function PaintChip(chip)
	local key = chip.filter.key
	local color = (S.filter == key or chip.over) and "text" or (chip.empty and "faint" or "muted")
	chip.text:SetTextColor(Style.Color(color))
end

local function UpdateChips()
	local has = {}
	for _, line in ipairs(S.lines) do
		if line.group then has[line.group] = true end
	end
	for _, filter in ipairs(FILTERS) do
		local chip = chips[filter.key]
		chip.empty = filter.key ~= "all" and not has[filter.key]
		chip:EnableMouse(not chip.empty or S.filter == filter.key)
		PaintChip(chip)
	end
end

local function UpdateStatus()
	local total = #S.lines
	if S.filter == "all" and S.query == "" then
		window.count:SetText(total == 1 and "1 line" or (total .. " lines"))
	else
		window.count:SetText(#S.view .. " of " .. total)
	end
	local empty = list.empty
	if total == 0 then
		empty:SetText(("No lines in %s yet."):format(S.source and TabName(S.source) or "this tab"))
	elseif #S.view == 0 then
		empty:SetText(S.query ~= "" and ('No lines match "%s".\nEsc clears the search.'):format(searchBox:GetText()) or "No lines of this kind.")
	end
	empty:SetShown(#S.view == 0)
	local any = false
	for _, line in ipairs(S.view) do
		if not line.secret then any = true break end
	end
	local all = window.selectAll
	all:EnableMouse(any)
	all.text:SetTextColor(Style.Color(any and "muted" or "faint"))
end

-- After a chip, the search, a new tab or a resize: the list laid out again; keepBottom stays at the newest line.
local function Refresh(keepBottom)
	local atBottom = keepBottom or AtBottom()
	Layout()
	if atBottom then S.scroll = math.huge end
	Render()
	UpdateChips()
	UpdateStatus()
	UpdateSelection(false)
end

local function SetFilter(key)
	if S.filter == key then return end
	S.filter = key
	PlaceUnderline(true)
	Refresh(true)
	FillCopy(false)
end

local function SetQuery(text)
	window.clear:SetShown((text or "") ~= "")
	window.searchHint:SetShown((text or "") == "")
	local query = strtrim(text or ""):lower()
	if query == S.query then return end
	S.query = query
	Refresh(true)
	FillCopy(false)
end

local function ClearSearch()
	searchBox:SetText("")
	SetQuery("")
end

--------------------------------------------------------------------------------
-- Reading the tab, new lines
--------------------------------------------------------------------------------

local function TimeWidthOf(line)
	if not line.time then return 0 end
	if not line.timeWidth then
		measure:SetWidth(400)
		measure:SetText(line.time)
		local width = measure:GetStringWidth()
		line.timeWidth = Number(width) and math.ceil(width) or TIME_WIDTH
	end
	return line.timeWidth
end

-- The time column fits the widest timestamp (40 for "08:46"), and goes when no line has one. grow: only new lines
-- were measured, the column can only widen.
local function FitTimes(lines, grow)
	local widest = 0
	for _, line in ipairs(lines) do widest = math.max(widest, TimeWidthOf(line)) end
	local timeWidth = widest > 0 and math.max(TIME_WIDTH, widest + 2) or 0
	if grow then timeWidth = math.max(timeWidth, S.timeWidth) end
	if timeWidth ~= S.timeWidth then
		S.timeWidth = timeWidth
		for _, line in ipairs(S.lines) do line.width = nil end
	end
end

local function ReadSource()
	wipe(S.lines)
	wipe(S.incoming)
	S.anchor, S.focus = nil, nil
	sel.on = false
	sel:Hide()
	local frame = S.source
	if not frame then return end
	S.fontKey = FontKey()
	ApplyFont(measure)
	measure:SetWidth(400)
	measure:SetText("Ag")
	local height = measure:GetStringHeight()
	S.lineHeight = math.max(8, math.ceil(Number(height) and height or 14))
	local ok, count = pcall(frame.GetNumMessages, frame)
	if not ok or not Number(count) then return end
	for index = math.max(1, count - MAX_LINES + 1), count do
		local info = { pcall(frame.GetMessageInfo, frame, index) }
		local line = info[1] and ParseLine(unpack(info, 2, table.maxn(info)))
		if line then S.lines[#S.lines + 1] = line end
	end
	FitTimes(S.lines, false)
end

local function ShowNewBar()
	local bar = list.newBar
	bar.text:SetText(S.pending == 1 and "1 new line" or (S.pending .. " new lines"))
	bar:SetWidth(math.ceil(bar.text:GetStringWidth()) + 20)
	if bar:IsShown() and not bar.leaving then return end
	bar.leaving = nil
	bar:Show()
	if NoMotion() then
		bar:SetAlpha(1)
		bar:SetPoint("BOTTOM", list, "BOTTOM", 0, 8)
		return
	end
	Motion.Run(bar, "show", 0.2, 0, function(p)
		bar:SetAlpha(p)
		bar:SetPoint("BOTTOM", list, "BOTTOM", 0, 2 + 6 * p)
	end)
end

function Flush()
	S.flushQueued = false
	if not (window and window:IsShown()) or #S.incoming == 0 then
		wipe(S.incoming)
		return
	end
	local atBottom = AtBottom()
	local fresh = {}
	for _, line in ipairs(S.incoming) do
		S.lines[#S.lines + 1] = line
		fresh[#fresh + 1] = line
	end
	wipe(S.incoming)
	-- The oldest go past MAX_LINES; while scrolled up the list stays where it is.
	local dropped, lost = 0, false
	while #S.lines > MAX_LINES do
		local old = table.remove(S.lines, 1)
		if old.vi then dropped = dropped + old.height end
		if old == S.anchor or old == S.focus then lost = true end
	end
	if lost then S.anchor, S.focus = nil, nil end
	FitTimes(fresh, true)
	Layout() -- measures only the new lines (and all of them if the time column widened)
	local shown = 0
	for _, line in ipairs(fresh) do
		if line.vi then shown = shown + 1 end
	end
	if atBottom then
		S.scroll = math.huge
	else
		S.scroll = S.scroll - dropped
		if shown > 0 then
			S.pending = S.pending + shown
			ShowNewBar()
		end
	end
	Render()
	UpdateChips()
	UpdateStatus()
	if lost then ClearSelection() else UpdateSelection(false) end
	-- New rows fade in where they appear (not in combat, not with Reduce motion).
	if atBottom and not NoMotion() then
		for _, row in ipairs(rows) do
			local line = row.line
			if row:IsShown() and line and fresh[1] and line.seq >= fresh[1].seq then
				Motion.Run(row, "fade", 0.14, 0, function(p) row:SetAlpha(row.line == line and p or 1) end)
			end
		end
	end
end

local function SetSource(name)
	local frame = type(name) == "string" and _G[name]
	if not Readable(frame) then return end
	S.source = frame
	Watch(frame)
	window.source:SetValue(name)
	ReadSource()
	HideNewBar()
	ShowCopyText("")
	SetHint("rest", REST_HINT)
	Refresh(true)
end

-- The tab the dock shows now, if it can be read, else the first docked one.
local function DockedSource()
	local frames = SourceFrames()
	local selected = GENERAL_CHAT_DOCK and FCFDock_GetSelectedWindow and FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK)
	for _, frame in ipairs(frames) do
		if frame == selected then return frame end
	end
	return frames[1]
end

-- A tab that leaves the dock while the window shows it - closed with its X (FCF_Close undocks first,
-- FloatingChatFrame.lua:1872) or dragged out - hands the window to the tab the dock shows now.
local function SourceLeft()
	if not (window and window:IsShown() and S.source) then return end
	for _, frame in ipairs(SourceFrames()) do
		if frame == S.source then return end
	end
	local frame = DockedSource()
	if frame then SetSource(frame:GetName()) end
end
-- Hooked when the window is first built (Build below; plan 2026-10-12 Task 25), not at load: the hook stays until
-- /reload and does nothing while the window is closed.
local function HookUndock()
	if not FCF_UnDockFrame then return end
	hooksecurefunc("FCF_UnDockFrame", function() C_Timer.After(0, Guard(SourceLeft)) end)
	ns.Features.Hooked({ "chatCopy" }, function()
		local qol = ns.GetDB("qol")
		return qol and qol.copyButton and true or false
	end)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local function DB()
	return ns.GetDB("qol")
end

-- Where the window is: its saved place (a record, see ns.RECORDS) or the middle of the screen; dy lifts or lowers it
-- for the open and close motion.
local function Place(dy)
	local db = DB()
	local saved = db and db.copyWindow
	window:ClearAllPoints()
	if type(saved) == "table" and Number(saved.left) and Number(saved.top) then
		window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", saved.left, saved.top + dy)
	else
		window:SetPoint("CENTER", UIParent, "CENTER", 0, dy)
	end
end

local function SaveWindow()
	local db = DB()
	local left, top = window:GetLeft(), window:GetTop()
	if not (db and left and top) then return end
	db.copyWindow = { left = left, top = top - UIParent:GetHeight(), width = window:GetWidth(), height = window:GetHeight() }
end

local function Close()
	if not (window and window:IsShown()) then return end
	searchBox:ClearFocus()
	copyBox:ClearFocus()
	if NoMotion() then
		window:Hide()
		return
	end
	S.closing = true
	Motion.Run(window, "show", 0.15, 0, function(p)
		window:SetAlpha(1 - p)
		Place(-6 * p)
	end, function()
		S.closing = false
		window:Hide()
	end, function(t) return t * t end) -- ease-in: leaving, a little faster than it came
end

-- Esc: the selection first, then the search, then the window.
local function Escape()
	if Range() then -- a selection the chip or search hides does not take the Esc
		ClearSelection()
		if not InCombatLockdown() then searchBox:SetFocus() end
	elseif searchBox:GetText() ~= "" or S.query ~= "" then
		ClearSearch()
	else
		Close()
	end
end

-- A flat field with a border that lights on hover and focus, like the options search.
local function Field(parent, width, height)
	local field = CreateFrame("Frame", nil, parent)
	field:SetSize(width, height)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	field.border = Style.Border(field, "line")
	local box = CreateFrame("EditBox", nil, field)
	box:SetAutoFocus(false)
	Style.SetFontAllAlphabets(box, Style.UI_FONT, 12, "") -- copied chat lines hold other players' names and words
	box:SetTextColor(Style.Color("text"))
	local function Paint()
		field.border:SetColor(box:HasFocus() and "accent" or (field.over and "lineHi" or "line"))
	end
	box:SetScript("OnEnter", function() field.over = true Paint() end)
	box:SetScript("OnLeave", function() field.over = false Paint() end)
	box:SetScript("OnEditFocusGained", Paint)
	box:SetScript("OnEditFocusLost", Paint)
	field.box = box
	return field, box
end

-- The first-run introduction (UI/Hook.lua, own-window skin: the chat text window is one of SpookieUI's own).
local function HookDef()
	if not window then return nil end
	return {
		key = "chatText", skin = "own", title = "Chat text", icon = "Interface\\Icons\\INV_Misc_Note_01",
		what = "Every line of a chat tab in its own colours, ready to copy out of the game.",
		steps = {
			{ icon = "Interface\\Icons\\INV_Misc_Note_01", a = "Click a line", b = "drag or Shift for more" },
			{ icon = "Interface\\Icons\\INV_Scroll_03", a = "Press Ctrl+C", b = "it is already selected" },
			{ icon = "Interface\\Icons\\INV_Misc_Book_09", a = "Paste it anywhere", b = "outside the game too" },
		},
		why = "The chips keep one kind of chat, like whispers; Search finds a word in all of it.",
		button = "Got it",
		tips = {
			{ text = "Whisper keeps only whispers; All brings every line back.", target = function() return chips.whisper end, side = "bottom" },
			{ text = "Line copies the time, channel and name too; Message only what was said.", target = function() return window.mode end, side = "top", button = "Got it" },
		},
		dims = ns.Hook.Frames(window.toolbar, list, window.footer),
	}
end

local function BuildHeader()
	local header = CreateFrame("Frame", nil, window)
	header:SetPoint("TOPLEFT")
	header:SetPoint("TOPRIGHT")
	header:SetHeight(HEADER)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	local line = Style.Solid(header, "BORDER", "hair")
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	header:SetScript("OnDragStart", function() window:StartMoving() end)
	header:SetScript("OnDragStop", function()
		window:StopMovingOrSizing()
		SaveWindow()
	end)

	local title = Style.Text(header, 14, "text")
	title:SetPoint("LEFT", 12, 0)
	title:SetText("Chat text")

	-- "From [tab]": the options window's dropdown with a muted "From" in front of the tab's name.
	local source = Widgets.Dropdown(header, { width = 112, choices = SourceChoices, onChange = Guard(SetSource) })
	source:SetPoint("LEFT", title, "RIGHT", 12, 0)
	local from = Style.Text(source, 12, "muted")
	from:SetPoint("LEFT", 8, 0)
	from:SetText("From")
	source.text:ClearAllPoints()
	source.text:SetPoint("LEFT", from, "RIGHT", 4, 0)
	source.text:SetPoint("RIGHT", -18, 0)
	window.source = source

	local close = CreateFrame("Button", nil, header)
	close:SetSize(22, 22)
	close:SetPoint("RIGHT", -6, 0)
	close.text = Style.Text(close, 16, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", Guard(Close))
	-- The "?" left of the close button: the introduction again.
	window.help = ns.Hook.HelpButton(window, "chatText", HookDef, "own")
	window.help:SetFrameLevel(header:GetFrameLevel() + 2)
	window.help:SetPoint("RIGHT", close, "LEFT", -6, 0)
end

local function BuildToolbar()
	local toolbar = CreateFrame("Frame", nil, window)
	toolbar:SetPoint("TOPLEFT", 0, -HEADER)
	toolbar:SetPoint("TOPRIGHT", 0, -HEADER)
	toolbar:SetHeight(TOOLBAR)
	local line = Style.Solid(toolbar, "BORDER", "hair")
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	window.toolbar = toolbar

	local x = 12
	for _, filter in ipairs(FILTERS) do
		local chip = CreateFrame("Button", nil, toolbar)
		chip.filter = filter
		chip.text = Style.Text(chip, 12, "muted")
		chip.text:SetPoint("CENTER", 0, 1)
		chip.text:SetText(filter.label)
		local width = math.ceil(chip.text:GetStringWidth())
		chip:SetSize(width, TOOLBAR)
		chip:SetPoint("TOPLEFT", x, 0)
		chip.x = x
		x = x + width + 14
		chip:SetScript("OnEnter", function(self)
			self.over = true
			PaintChip(self)
			if filter.tip then
				GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
				GameTooltip:AddLine(filter.label)
				GameTooltip:AddLine(filter.tip, 1, 1, 1, true)
				if self.empty then GameTooltip:AddLine("No lines of this kind yet.", Style.Color("muted")) end
				GameTooltip:Show()
			end
		end)
		chip:SetScript("OnLeave", function(self)
			self.over = false
			PaintChip(self)
			if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		end)
		chip:SetScript("OnClick", Guard(function() SetFilter(filter.key) end))
		chips[filter.key] = chip
	end
	window.under = Style.Solid(toolbar, "OVERLAY", "accent")
	window.under:SetHeight(2)

	local field, box = Field(toolbar, 168, 22)
	field:SetPoint("RIGHT", -8, 0)
	box:SetAllPoints()
	box:SetTextInsets(7, 22, 0, 0)
	box:SetMaxLetters(60)
	searchBox = box
	window.searchHint = Style.Text(field, 12, "muted")
	window.searchHint:SetPoint("LEFT", 7, 0)
	window.searchHint:SetText("Search")
	local clear = CreateFrame("Button", nil, field)
	clear:SetSize(18, 20)
	clear:SetPoint("RIGHT", -2, 0)
	clear:SetFrameLevel(box:GetFrameLevel() + 2)
	clear.text = Style.Text(clear, 12, "muted")
	clear.text:SetPoint("CENTER", 0, 1)
	clear.text:SetText("x")
	clear:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	clear:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	clear:SetScript("OnClick", Guard(function()
		ClearSearch()
		if not InCombatLockdown() then searchBox:SetFocus() end
	end))
	clear:Hide()
	window.clear = clear
	box:SetScript("OnTextChanged", Guard(function(self) SetQuery(self:GetText()) end))
	box:SetScript("OnEscapePressed", Guard(Escape))
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

	window.count = Style.Text(toolbar, 11, "muted")
	window.count:SetPoint("RIGHT", field, "LEFT", -8, 0)
end

local function BuildList()
	list = CreateFrame("Frame", nil, window)
	list:SetPoint("TOPLEFT", 0, -(HEADER + TOOLBAR))
	list:SetPoint("BOTTOMRIGHT", 0, COPYROW + FOOTER)
	list:SetClipsChildren(true)
	list:EnableMouseWheel(true)
	Style.Solid(list, "BACKGROUND", "field"):SetAllPoints()
	list:SetScript("OnMouseWheel", Guard(function(_, delta) SetScroll(S.scroll - delta * S.lineHeight * 3) end))
	-- While the grip is dragged the rows are only placed again; the lines are measured once, at its release.
	list:SetScript("OnSizeChanged", Guard(function()
		if not window:IsShown() then return end
		if S.sizing then Render() else Refresh(false) end
	end))

	-- The ruler lines are measured with: on a frame of its own at alpha 0. Alpha 0 on the string itself did not hide
	-- it in game (2026-10-01 screenshot: the last measured line sat over the top rows).
	local ruler = CreateFrame("Frame", nil, list)
	ruler:SetSize(1, 1)
	ruler:SetPoint("TOPLEFT")
	ruler:SetAlpha(0)
	ruler:EnableMouse(false)
	measure = ruler:CreateFontString(nil, "BACKGROUND")
	ApplyFont(measure)
	measure:SetPoint("TOPLEFT")
	measure:SetNonSpaceWrap(true)
	measure:SetJustifyH("LEFT")

	-- The selection: one block over the whole range, accent at 0.12 with a 2-unit edge; it never takes the mouse.
	sel = CreateFrame("Frame", nil, list)
	sel:SetFrameLevel(list:GetFrameLevel() + 5)
	sel:EnableMouse(false)
	local r, g, b = Style.Color("accent")
	local fill = sel:CreateTexture(nil, "ARTWORK")
	fill:SetAllPoints()
	fill:SetColorTexture(r, g, b, 0.12)
	local edge = sel:CreateTexture(nil, "OVERLAY")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)
	edge:SetColorTexture(r, g, b, 1)
	sel:Hide()

	-- Scrollbar, 8 wide: the wheel, a drag on the thumb, or a click above / below it for a page.
	local track = CreateFrame("Frame", nil, list)
	track:SetPoint("TOPRIGHT")
	track:SetPoint("BOTTOMRIGHT")
	track:SetWidth(BAR)
	track:SetFrameLevel(list:GetFrameLevel() + 6)
	track:EnableMouse(true)
	track:SetScript("OnMouseDown", Guard(function(self)
		local _, cursorY = GetCursorPosition()
		local thumbTop = self.thumb:GetTop()
		if type(cursorY) ~= "number" or not thumbTop then return end
		local page = (list:GetHeight() or 0) - S.lineHeight
		SetScroll(S.scroll + (cursorY / self:GetEffectiveScale() > thumbTop and -page or page))
	end))
	local thumb = CreateFrame("Button", nil, track)
	thumb:SetWidth(BAR)
	thumb.fill = Style.Solid(thumb, "ARTWORK", "line")
	thumb.fill:SetAllPoints()
	thumb:SetScript("OnEnter", function(self) self.fill:SetColorTexture(Style.Color("lineHi")) end)
	thumb:SetScript("OnLeave", function(self) self.fill:SetColorTexture(Style.Color("line")) end)
	thumb:SetScript("OnMouseDown", Guard(function(self)
		local _, cursorY = GetCursorPosition()
		if type(cursorY) ~= "number" then return end
		local scale = self:GetEffectiveScale()
		local fromY, fromScroll = cursorY / scale, S.scroll
		self:SetScript("OnUpdate", Guard(function()
			local _, nowY = GetCursorPosition()
			if not IsMouseButtonDown("LeftButton") or type(nowY) ~= "number" then
				self:SetScript("OnUpdate", nil)
				return
			end
			local room = (list:GetHeight() or 0) - self:GetHeight()
			if room > 0 then SetScroll(fromScroll + (fromY - nowY / scale) * S.maxScroll / room) end
		end))
	end))
	thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
	track.thumb = thumb
	track:Hide()
	list.track = track

	list.empty = Style.Text(list, 12, "muted")
	list.empty:SetPoint("CENTER")
	list.empty:SetJustifyH("CENTER")
	list.empty:Hide()

	-- "N new lines" while scrolled up: a click goes down to the newest.
	local bar = Widgets.Button(list, "", Guard(function()
		local from = S.scroll
		HideNewBar()
		if NoMotion() then
			SetScroll(math.huge)
			return
		end
		Render()
		local to = S.maxScroll
		Motion.Run(list, "scroll", 0.2, 0, function(p) SetScroll(from + (to - from) * p) end)
	end))
	Style.SetFont(bar.text, Style.UI_FONT, 11, "")
	bar:SetHeight(20)
	bar:SetFrameLevel(list:GetFrameLevel() + 10)
	bar:SetPoint("BOTTOM", list, "BOTTOM", 0, 8)
	bar:Hide()
	list.newBar = bar
end

local function BuildCopyRow()
	local footer = CreateFrame("Frame", nil, window)
	window.footer = footer
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	Style.Solid(footer, "BACKGROUND", "rail"):SetAllPoints()
	local footLine = Style.Solid(footer, "BORDER", "hair")
	footLine:SetPoint("TOPLEFT")
	footLine:SetPoint("TOPRIGHT")
	footLine:SetHeight(1)

	local copyRow = CreateFrame("Frame", nil, window)
	copyRow:SetPoint("BOTTOMLEFT", 0, FOOTER)
	copyRow:SetPoint("BOTTOMRIGHT", 0, FOOTER)
	copyRow:SetHeight(COPYROW)
	local rowLine = Style.Solid(copyRow, "BORDER", "hair")
	rowLine:SetPoint("TOPLEFT")
	rowLine:SetPoint("TOPRIGHT")
	rowLine:SetHeight(1)

	-- The copy box: read-only, one line high; several selected lines are all in it (clipped), and all get highlighted.
	local field, box = Field(copyRow, 100, 24)
	field:SetPoint("LEFT", 12, 0)
	field:SetPoint("RIGHT", -12, 0)
	field:SetClipsChildren(true)
	box:SetMultiLine(true)
	box:SetPoint("TOPLEFT")
	box:SetPoint("TOPRIGHT")
	box:SetHeight(24)
	box:SetTextInsets(7, 7, 6, 0)
	copyBox = box
	box.placeholder = Style.Text(field, 12, "faint")
	box.placeholder:SetPoint("LEFT", 7, 0)
	box.placeholder:SetText("Click a line, then Ctrl+C")
	box:HookScript("OnEditFocusGained", function(self) if S.copyText ~= "" then self:HighlightText() end end)
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(S.copyText)
			self:HighlightText()
		end
	end)
	box:SetScript("OnEscapePressed", Guard(Escape))
	-- Ctrl+C with the text selected: say it was copied, then back to the instruction.
	box:SetScript("OnKeyDown", Guard(function(_, key)
		if key ~= "C" or not IsControlKeyDown() or S.copyText == "" then return end
		local text = window.hint:GetText()
		SetHint("copied", "Copied")
		local token = S.hintToken
		C_Timer.After(1.6, function()
			if S.hintToken == token and window:IsShown() then SetHint("selection", text) end
		end)
	end))

	local hint = Style.Text(footer, 11, "muted")
	hint:SetPoint("LEFT", 12, 0)
	hint:SetJustifyH("LEFT")
	hint:SetWordWrap(false)
	window.hint = hint

	-- Resize grip, as on the options window.
	local grip = CreateFrame("Button", nil, footer)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -2, 2)
	for i = 1, 3 do
		local dot = Style.Solid(grip, "ARTWORK", "muted")
		dot:SetSize(2, 2)
		dot:SetPoint("BOTTOMRIGHT", -(i - 1) * 4 - 2, 2)
		local dot2 = Style.Solid(grip, "ARTWORK", "muted")
		dot2:SetSize(2, 2)
		dot2:SetPoint("BOTTOMRIGHT", -2, (i - 1) * 4 + 2)
	end
	grip:SetScript("OnMouseDown", function()
		S.sizing = true
		window:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", Guard(function()
		window:StopMovingOrSizing()
		S.sizing = false
		SaveWindow()
		Refresh(false)
	end))

	-- "Copy [Line | Message]": Line is time, channel, name and text; Message only what was said.
	local mode = Widgets.Segmented(footer, { choices = { { value = "line", label = "Line" }, { value = "message", label = "Message" } },
		onChange = Guard(function(value)
			S.mode = value
			local db = DB()
			if db then db.copyMode = value end
			if S.anchor then FillCopy(true) end
		end) })
	mode:SetPoint("RIGHT", -22, 0)
	window.mode = mode
	local label = Style.Text(footer, 11, "muted")
	label:SetPoint("RIGHT", mode, "LEFT", -6, 0)
	label:SetText("Copy")
	local all = Widgets.Button(footer, "Select all", Guard(SelectAll))
	Style.SetFont(all.text, Style.UI_FONT, 11, "") -- footer size, as the mockup's
	all:SetSize(math.ceil(all.text:GetStringWidth()) + 16, 20)
	all:SetPoint("RIGHT", label, "LEFT", -16, 0)
	window.selectAll = all
	hint:SetPoint("RIGHT", all, "LEFT", -10, 0)
end

local function Build()
	HookUndock()
	window = CreateFrame("Frame", "SpookieUIChatText", UIParent)
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("CENTER")
	window:SetFrameStrata("FULLSCREEN_DIALOG")
	window:SetFrameLevel(400) -- above the options window, which is on the same strata
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:SetResizable(true)
	window:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
	window:EnableMouse(true)
	window:SetDontSavePosition(true) -- its place is our record (copyWindow), not the client's layout cache
	window:Hide()
	tinsert(UISpecialFrames, "SpookieUIChatText") -- Esc with no box focused closes it at once
	Style.Solid(window, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(window, "line")
	BuildHeader()
	BuildToolbar()
	BuildList()
	BuildCopyRow()
	window:SetScript("OnShow", function() events:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	window:SetScript("OnHide", function()
		events:UnregisterEvent("PLAYER_REGEN_DISABLED")
		S.closing, S.sizing = false, false
		S.dragging = false
		list:SetScript("OnUpdate", nil)
		searchBox:ClearFocus()
		copyBox:ClearFocus()
		wipe(S.incoming)
		if GameTooltip:IsOwned(window) then GameTooltip:Hide() end
	end)
end

local function Open()
	if not window then Build() end
	local db = DB()
	S.mode = (db and db.copyMode == "message") and "message" or "line"
	window.mode:SetValue(S.mode)
	local saved = db and db.copyWindow
	local width = type(saved) == "table" and Number(saved.width) and saved.width or WIDTH
	local height = type(saved) == "table" and Number(saved.height) and saved.height or HEIGHT
	window:SetSize(math.max(MIN_W, math.min(MAX_W, width)), math.max(MIN_H, math.min(MAX_H, height)))
	S.closing = false
	Motion.Stop(window, "show") -- a close still running must not hide the window it reopened
	window:SetAlpha(1)
	Place(0)
	window:Show()
	-- The tab the chat shows, unless the window is already on another docked one.
	local current
	for _, frame in ipairs(SourceFrames()) do
		if frame == S.source then current = frame end
	end
	current = current or DockedSource()
	S.scroll = math.huge
	searchBox:SetText("")
	S.query = ""
	window.clear:Hide()
	window.searchHint:Show()
	if current then
		SetSource(current:GetName())
	else
		ReadSource()
		Refresh(true)
	end
	PlaceUnderline(false)
	-- Opens at the newest line; the list has its size a frame later.
	C_Timer.After(0, Guard(function() if window:IsShown() then Refresh(true) end end))
	if not InCombatLockdown() then searchBox:SetFocus() end
	-- The introduction, the first time (only when the window is tall enough for it); the search lets go of the keys.
	if (tonumber(window:GetHeight()) or 0) >= 330 and ns.Hook.Show(window, HookDef()) then searchBox:ClearFocus() end
	if not NoMotion() then
		Motion.Run(window, "show", 0.2, 0, function(p)
			window:SetAlpha(p)
			Place(-6 * (1 - p))
		end)
	end
end

-- The chat's C button and /copychat: open, or close again when open.
ns.ShowCopyChat = Guard(function()
	if window and window:IsShown() and not S.closing then Close() else Open() end
end)

-- Combat: the boxes let go of the keyboard (the movement keys reach the character). Listened to only while the window
-- shows (its OnShow / OnHide in Build; plan 2026-10-12 Task 28).
events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function()
	if not window then return end
	searchBox:ClearFocus()
	copyBox:ClearFocus()
end))

-- For docs/harness/run.lua: what a click, a drag, a chip and typing do, by view index (1 = oldest line shown).
ns.ChatCopy = {
	List = function() return list end,
	Scroll = function(y) SetScroll(y) end,
	-- Each drawn row: its offset under the list's top (negative while it is partly scrolled out) and its line's top.
	Placed = function()
		local out = {}
		for _, row in ipairs(rows) do
			if row:IsShown() and row.line then
				local _, _, _, _, y = row:GetPoint(1)
				out[#out + 1] = { y = -y, top = row.line.top, height = row.line.height }
			end
		end
		return out, S.base, S.scroll
	end,
	Open = Open,
	Close = Close,
	IsShown = function() return window ~= nil and window:IsShown() end,
	Press = function(index, shift) Press(S.view[index], shift) end,
	DragTo = function(index) Track(S.view[index]) end,
	Release = function() Release() end,
	Filter = SetFilter,
	Search = function(text) searchBox:SetText(text) SetQuery(text) end,
	Escape = Escape,
	Mode = function(value) window.mode:SetValue(value) S.mode = value if S.anchor then FillCopy(true) end end,
	SelectAll = SelectAll,
	CopyText = function() return copyBox:GetText() end,
	Count = function() return window.count:GetText() end,
	Hint = function() return window.hint:GetText() end,
	Time = function(index) return S.view[index] and S.view[index].time end,
	Display = function(index) local line = S.view[index] return line and not line.secret and (S.query ~= "" and Mark(line.tokens, S.query) or line.body) end,
	ChipEnabled = function(key) return not chips[key].empty end,
	Rows = function() return rows end,
	Flush = function() if S.flushQueued then Flush() end end,
}
