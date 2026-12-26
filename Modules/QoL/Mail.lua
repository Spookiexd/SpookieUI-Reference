-- Quality of life > Mail: a pull-down arrow right of the "To:" box on the Send Mail page, with the names you are
-- likely to mail: your other characters on this realm, the people you mailed last, friends and guild members
-- who are online, and your group. One click fills the box.
--
--   * Your characters: every character this addon has been logged in on, per realm, remembered in this module's
--     settings (name, class, level, when last seen). Nothing in the API lists an account's characters in game.
--   * Recent recipients: a post-hook on SendMail keeps the last few names.
--   * Friends: C_FriendList.GetNumFriends / GetFriendInfoByIndex (live namespaces). Guild: GetNumGuildMembers /
--     GetGuildRosterInfo. Group: the party or raid unit tokens. All read only when the menu opens.
--   * The menu is SpookieUI's own (ns.ContextMenu, UI/ContextMenu.lua: Blizzard's crashes the client when an addon
--     opens it, build 70338), the same as the map button's; the arrow is Blizzard's own
--     scroll-down art, or its auction house dropdown arrow atlas when the file is not there.
--
-- Money in chat: every letter gold is taken from gets a chat line (what an auction sold and for how much, an outbid
-- refund, a player's gold with the subject), and a run of them ends in one summary with the sales grouped by item.
-- See "Money from the mailbox" below.

local _, ns = ...

local MODULE_ID = "mail"
local db

local Guard = ns.Guard("mail")
local issecretvalue = issecretvalue or function() return false end

local function Realm()
	return ns.NormalizedRealmName() or "?"
end

-- "Name-Realm" -> "Name" when the realm is ours, otherwise unchanged (mail wants the full name across realms).
local function ShortName(name)
	if type(name) ~= "string" then return name end
	local base, realm = name:match("^([^%-]+)%-(.+)$")
	if base and realm and realm:gsub("%s", "") == Realm():gsub("%s", "") then return base end
	return name
end

--------------------------------------------------------------------------------
-- What the menu offers
--------------------------------------------------------------------------------

local function ClassColour(classFile)
	return ns.ClassColor(classFile, 1, 1, 1)
end

local function Coloured(text, r, g, b)
	return ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, text)
end

-- This character's full name ("My Character": Forever names have two parts, Core.lua ns.PlayerName). Up to 0.48.1 the
-- list kept the first part alone ("Spookie"); RememberSelf moves that entry to the full name.
local function Me()
	local name = ns.PlayerName()
	return name ~= "?" and name or nil
end

-- A name that is this character's: the full one, or the first part alone (a recipient typed short).
local function IsMe(name)
	return name ~= nil and (name == Me() or name == ns.PlayerFirstName())
end

local function RememberSelf()
	local name = Me()
	local _, classFile = UnitClass("player")
	if not name then return end
	db.characters = db.characters or {}
	local realm = Realm()
	db.characters[realm] = db.characters[realm] or {}
	local list = db.characters[realm]
	local first = ns.PlayerFirstName()
	if first and first ~= name then list[first] = nil end -- the cut name an earlier version kept for this character
	-- class and level only, so every character stays a few dozen chars in the saved settings
	list[name] = { class = classFile, level = UnitLevel("player") }
end

local function Alts()
	local list = {}
	for name, info in pairs(db.characters and db.characters[Realm()] or {}) do
		if not IsMe(name) then list[#list + 1] = { name = name, class = info.class, level = info.level } end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

local function Friends()
	local list = {}
	if not (C_FriendList and C_FriendList.GetNumFriends) then return list end
	local ok, count = pcall(C_FriendList.GetNumFriends)
	for i = 1, (ok and count) or 0 do
		local okI, info = pcall(C_FriendList.GetFriendInfoByIndex, i)
		if okI and info and info.name and (info.connected or not db.onlineOnly) then
			list[#list + 1] = { name = info.name, class = info.className and info.className:upper(), level = info.level, online = info.connected }
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

local function GuildMembers()
	local list = {}
	if not (IsInGuild and IsInGuild() and GetNumGuildMembers) then return list end
	local ok, count = pcall(GetNumGuildMembers)
	for i = 1, (ok and count) or 0 do
		local okI, name, _, _, level, _, _, _, _, online, _, classFile = pcall(GetGuildRosterInfo, i)
		if okI and name and (online or not db.onlineOnly) then
			list[#list + 1] = { name = ShortName(name), class = classFile, level = level, online = online }
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

local function GroupMembers()
	local list = {}
	local prefix, count = "party", GetNumSubgroupMembers and GetNumSubgroupMembers() or 0
	if IsInRaid and IsInRaid() then prefix, count = "raid", GetNumGroupMembers() end
	for i = 1, count do
		local unit = prefix .. i
		local name = UnitName(unit)
		-- Restricted maps make both secret (0.80.0, the taint audit): a secret name is left out, a secret "is me" taken
		-- as no (a party unit is never you; a raid list may then hold your own name).
		local me = UnitIsUnit(unit, "player")
		if issecretvalue(me) then me = false end
		-- the secret check first: a secret is never tested as true or false (rulebook 6.1)
		if not issecretvalue(name) and name and not me then
			local _, classFile = UnitClass(unit)
			list[#list + 1] = { name = name, class = classFile, level = UnitLevel(unit) }
		end
	end
	return list
end

local function Recent()
	local list = {}
	for _, name in ipairs(db.recent or {}) do list[#list + 1] = { name = name } end
	return list
end

--------------------------------------------------------------------------------
-- The arrow and its menu
--------------------------------------------------------------------------------

local arrow

local function Fill(name)
	local box = SendMailNameEditBox
	if not box then return end
	box:SetText(name)
	box:SetCursorPosition(#name)
	if SendMailSubjectEditBox then SendMailSubjectEditBox:SetFocus() end
end

local function Names(into, entries, cap)
	for i, entry in ipairs(entries) do
		if cap and i > cap then
			into:CreateButton(("|cff8a8f96... and %d more|r"):format(#entries - cap), function() end)
			break
		end
		local r, g, b = ClassColour(entry.class)
		local label = Coloured(entry.name, r, g, b)
		-- a known level only: UnitLevel's -1 (too high to tell), a friend list's 0 or a secret is no number at all
		local level = ns.Plain(entry.level, "number")
		if level and level > 0 then label = label .. ("  |cff8a8f96%d|r"):format(level) end
		into:CreateButton(label, function() Fill(entry.name) end)
	end
end

-- One list of names: flat under a title when it is the only one, otherwise a row of its own that opens the
-- names beside the menu (0.14.85: "Your characters" and "Friends" run together in one column otherwise).
local function Menu(_, root)
	pcall(root.SetTag, root, "SPOOKIEUI_MAIL_TO")
	root:CreateTitle("Send to")
	local groups = {}
	local function Add(title, entries, cap)
		if #entries > 0 then groups[#groups + 1] = { title = title, entries = entries, cap = cap } end
	end
	if db.alts then Add("Your characters", Alts()) end
	if db.recentEnabled then Add("Recent", Recent()) end
	if db.group then Add("Your group", GroupMembers()) end
	if db.friends then Add("Friends", Friends(), 25) end
	if db.guild then Add("Guild", GuildMembers(), 25) end
	if #groups == 0 then
		-- an empty menu is not drawn at all (0.14.81: "nothing happens"), so the reason is written out
		root:CreateButton("|cff8a8f96No names yet: your other characters appear once you have logged in on them, recipients once you have sent mail" .. (db.onlineOnly and ", friends and guild when online" or "") .. ".|r", function() end)
	elseif #groups == 1 then
		Names(root, groups[1].entries, groups[1].cap)
	else
		for _, group in ipairs(groups) do
			local row = root:CreateButton(("%s  |cff8a8f96%d|r"):format(group.title, #group.entries))
			Names(row, group.entries, group.cap)
		end
	end
end

local function BuildArrow()
	if arrow or not (SendMailFrame and SendMailNameEditBox) then return end
	arrow = CreateFrame("Button", nil, SendMailFrame)
	arrow:SetSize(22, 22)
	arrow:SetPoint("LEFT", SendMailNameEditBox, "RIGHT", -1, 0)
	-- Blizzard's own scroll-down art (the chat window's arrows); the auction house dropdown arrow atlas if not
	local file = "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up"
	arrow:SetNormalTexture(file)
	local ok, normal = pcall(function() return arrow:GetNormalTexture():GetTexture() end)
	if ok and normal then
		arrow:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Down")
		arrow:SetDisabledTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Disabled")
		arrow:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	else
		local atlas = "auctionhouse-ui-dropdown-arrow-down"
		arrow:SetNormalAtlas(atlas)
		arrow:SetPushedAtlas(atlas)
		arrow:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	end
	-- The arrow's first-run tip (UI/Hook.lua, once per account), the first time the Send Mail page shows with it.
	SendMailFrame:HookScript("OnShow", Guard(function()
		if not (arrow:IsVisible() and db and db.recipientList) then return end
		ns.Hook.TipOnce("mailSendTo", {
			-- (Hook.Tip lays it a strata over the whole mail window: report 20261218-042749, the window's border was drawn
			-- across the tip's text; still the Send Mail page's child, so it closes with it)
			parent = SendMailFrame, target = arrow, side = "right",
			text = "Click for names to send to: your other characters, people you mailed lately, your group, friends and guild.",
		})
	end))
	arrow:SetScript("OnClick", Guard(function(self)
		ns.ContextMenu(self, Menu)
	end))
	arrow:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Send to...", 1, 1, 1)
		GameTooltip:AddLine("Your characters, recent recipients, friends, guild and group.", 0.86, 0.87, 0.88, true)
		GameTooltip:Show()
	end)
	arrow:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

--------------------------------------------------------------------------------
-- Money from the mailbox
--
--   * Post-hooks on TakeInboxMoney (the coin button in an open letter, MailFrame.xml OpenMailMoneyButton, and
--     Blizzard's Open All, OpenAllMailMixin:ProcessNextItem) and AutoLootMailItem (Shift-click on a letter in the
--     inbox, InboxFrame_OnModifiedClick). The letter is read in the hook, right after the call and before the
--     server's answer removes the money. In case the client clears it at once, a copy of the inbox taken at every
--     MAIL_INBOX_UPDATE stands in (only when sender and subject still match).
--   * GetInboxInvoiceInfo(index): invoiceType "seller" is a sale, with the item's name, the buyer (nil for several)
--     and the stack (11th return, read by MailFrame.lua:785). The header's money is what arrives: bid + deposit -
--     the house cut (MailFrame.lua:831). The subject "Auction successful: Linen Cloth (9)" is the fallback.
--   * GetInboxHeaderInfo's 12th return canReply tells a player's letter from the auction house's or an NPC's
--     (MailFrame.lua:763 hides Reply on the same test). GetInboxText is never called: it opens the letter.
--   * A take on a letter still waiting for the server's answer is not counted twice (a double click).
--   * A run ends 2 s after the last take once Blizzard's Open All button is enabled again (StartOpening disables
--     it, StopOpening enables it - read only), or when the mailbox closes. One letter alone gets no summary unless
--     "Summary only" is chosen, where the summary is all there is.
--------------------------------------------------------------------------------

local MUTED = "|cff8a8f96%s|r"
local ITEM_LINES = 10 -- grouped sales listed under a summary, the rest folded into one line

local Money = ns.Money

-- A value we may compare and print, else nil.
local Plain = ns.Plain

-- "Outbid on %s" -> "^Outbid on (.+)$"
local function SubjectPattern(format)
	if type(format) ~= "string" or not format:find("%s", 1, true) then return nil end
	local escaped = format:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
	return "^" .. escaped:gsub("%%%%s", "(.+)", 1) .. "$"
end

local subjectKinds
local function SubjectKind(subject)
	if not subjectKinds then
		subjectKinds = {}
		for _, entry in ipairs({
			{ "sold", AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s" },
			{ "outbid", AUCTION_OUTBID_MAIL_SUBJECT or "Outbid on %s" },
			{ "cancelled", AUCTION_REMOVED_MAIL_SUBJECT or "Auction canceled: %s" },
			{ "expired", AUCTION_EXPIRED_MAIL_SUBJECT or "Auction expired: %s" },
			{ "won", AUCTION_WON_MAIL_SUBJECT or "Auction won: %s" },
		}) do
			local pattern = SubjectPattern(entry[2])
			if pattern then subjectKinds[#subjectKinds + 1] = { kind = entry[1], pattern = pattern } end
		end
	end
	for _, entry in ipairs(subjectKinds) do
		local rest = subject:match(entry.pattern)
		if rest then return entry.kind, rest end
	end
end

local function ReadLetter(index)
	local ok, _, _, sender, subject, money, _, _, _, _, wasReturned, _, canReply = pcall(GetInboxHeaderInfo, index)
	money = ok and Plain(money)
	if type(money) ~= "number" then return nil end
	sender, subject = Plain(sender), Plain(subject)
	local letter = {
		sender = type(sender) == "string" and sender ~= "" and sender or nil,
		subject = type(subject) == "string" and subject or "",
		money = money,
		returned = Plain(wasReturned) and true or false,
		player = Plain(canReply) and true or false,
	}
	local okI, invoiceType, itemName, buyer, _, _, _, _, _, _, _, count = pcall(GetInboxInvoiceInfo, index)
	if okI and type(Plain(invoiceType)) == "string" then
		letter.invoice = invoiceType
		itemName, buyer, count = Plain(itemName), Plain(buyer), Plain(count)
		letter.item = type(itemName) == "string" and itemName ~= "" and itemName or nil
		letter.buyer = type(buyer) == "string" and buyer ~= "" and buyer or nil
		letter.count = type(count) == "number" and count > 0 and count or nil
	end
	return letter
end

-- What a letter is: "sale" (item, stack), "outbid" / "cancelled" / "expired" / "won" (item), "returned", "player",
-- "other".
local function Classify(letter)
	local kind, rest = SubjectKind(letter.subject)
	if letter.invoice == "seller" or kind == "sold" then
		local name, count = letter.item, letter.count
		if kind == "sold" and rest then
			local subjectName, stack = rest:match("^(.-) %((%d+)%)$")
			name = name or subjectName or rest
			count = count or tonumber(stack)
		end
		return "sale", name or "?", count or 1
	end
	if kind and kind ~= "sold" then return kind, rest end
	if letter.returned then return "returned" end
	if letter.player then return "player" end
	return "other"
end

-- The item as its link (coloured by quality) when the client knows it by name, else the plain name.
local function ItemText(name)
	if C_Item and C_Item.GetItemInfo then
		local ok, _, link = pcall(C_Item.GetItemInfo, name)
		if ok and type(Plain(link)) == "string" then return link end
	end
	return name
end

local function Subject(letter)
	if letter.subject == "" then return "" end
	return "  " .. MUTED:format(letter.subject)
end

local LABELS = { outbid = "Outbid refund", cancelled = "Auction cancelled", expired = "Auction expired", won = "Auction won" }

local function LetterLine(letter, kind, a, b)
	local amount = Money(letter.money)
	if kind == "sale" then
		local text = ("Sold %s%s - %s"):format(ItemText(a), b > 1 and (" x" .. b) or "", amount)
		if letter.buyer then text = text .. "  " .. MUTED:format(ShortName(letter.buyer)) end
		return text
	elseif LABELS[kind] then
		return ("%s: %s - %s"):format(LABELS[kind], a and ItemText(a) or "?", amount)
	elseif kind == "returned" then
		return ("Returned by %s: %s"):format(ShortName(letter.sender or "?"), amount) .. Subject(letter)
	elseif kind == "player" then
		return ("From %s: %s"):format(ShortName(letter.sender or "?"), amount) .. Subject(letter)
	end
	return ("%s: %s"):format(letter.sender or "Unknown sender", amount) .. Subject(letter)
end

local session -- the run being counted
local pending = {} -- inbox index -> true: taken, the server's answer not here yet
local inbox = {} -- inbox index -> letter, as of the last MAIL_INBOX_UPDATE
local generation = 0 -- the armed end-of-run timer that still counts

local function NewSession()
	return {
		letters = 0, total = 0,
		sales = { n = 0, money = 0 }, items = {}, itemOrder = {},
		outbid = { n = 0, money = 0 }, refunds = { n = 0, money = 0 }, other = { n = 0, money = 0 },
		players = { n = 0, money = 0, names = {}, distinct = 0 },
	}
end

local function Plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

local function Flush()
	generation = generation + 1 -- an armed timer is spent
	local s = session
	session = nil
	if not s or s.letters == 0 or not db then return end
	local summaryOnly = db.moneyDetail == "summary"
	-- 0.99.182 (report 20261121-041326, the user: "..." - each sale's line,
	-- the summary, then the same sales grouped again): each sum is said once. One letter: its own line (Each letter
	-- printed it already). Each letter: the total alone after the letter lines. Summary only: the items, then the total.
	if s.letters == 1 then
		if summaryOnly and s.firstLine then ns.Print(s.firstLine) end
		return
	end
	local kinds = {}
	if s.sales.n > 0 then kinds[#kinds + 1] = { Plural(s.sales.n, "AH sale"), s.sales.money } end
	if s.outbid.n > 0 then kinds[#kinds + 1] = { Plural(s.outbid.n, "outbid refund"), s.outbid.money } end
	if s.refunds.n > 0 then kinds[#kinds + 1] = { Plural(s.refunds.n, "AH refund"), s.refunds.money } end
	if s.players.n > 0 then
		local who = s.players.distinct == 1 and next(s.players.names) or Plural(s.players.distinct, "player")
		kinds[#kinds + 1] = { ("%d from %s"):format(s.players.n, who), s.players.money }
	end
	if s.other.n > 0 then kinds[#kinds + 1] = { ("%d other"):format(s.other.n), s.other.money } end
	local parts = {}
	if #kinds == 1 then
		-- (one kind: its sum is the total - said once)
		parts[1] = kinds[1][1]
	else
		parts[1] = Plural(s.letters, "letter")
		for _, kind in ipairs(kinds) do parts[#parts + 1] = ("%s (%s)"):format(kind[1], Money(kind[2])) end
	end
	parts[#parts + 1] = "total " .. Money(s.total)
	local totalLine = "Mail: " .. table.concat(parts, ", ")
	if not summaryOnly then ns.Print(totalLine) return end

	-- Sales by item, most gold first, then the total.
	local list = {}
	for _, name in ipairs(s.itemOrder) do list[#list + 1] = s.items[name] end
	-- 0.99.482 (report 20261210-120404, "???" at "Sold [Five of Elementals] x4 (4 sales) - 115g" over "Mail: 4 AH
	-- sales, total 115g"): sales of one item and nothing else - that item's line is the whole run, said once. "(N
	-- sales)" only where it adds something: not when every sale was a single one (x4 from 4 sales).
	local function ItemLine(item)
		local sales = item.sales > 1 and item.sales ~= item.qty and (" (%d sales)"):format(item.sales) or ""
		return ("Sold %s x%d%s - %s"):format(ItemText(item.name), item.qty, sales, Money(item.money))
	end
	if #kinds == 1 and s.sales.n == s.letters and #list == 1 then
		ns.Print(ItemLine(list[1]))
		return
	end
	table.sort(list, function(x, y) if x.money ~= y.money then return x.money > y.money end return x.name < y.name end)
	local foldedCount, foldedMoney = 0, 0
	for i, item in ipairs(list) do
		if i > ITEM_LINES then
			foldedCount, foldedMoney = foldedCount + 1, foldedMoney + item.money
		else
			ns.Print(ItemLine(item))
		end
	end
	if foldedCount > 0 then ns.Print(MUTED:format(("... and %s (%s)"):format(Plural(foldedCount, "more item"), Money(foldedMoney)))) end
	-- (letters other than sales are in the total's parts)
	ns.Print(totalLine)
end

local function OpenAllRunning()
	local ok, running = pcall(function()
		local button = (InboxFrame and InboxFrame.OpenAllMail) or OpenAllMail
		return button and button.IsEnabled and not button:IsEnabled()
	end)
	return ok and running == true
end

local function Arm()
	generation = generation + 1
	local mine = generation
	C_Timer.After(2, Guard(function()
		if mine ~= generation then return end
		if OpenAllRunning() then Arm() else Flush() end
	end))
end

local function Took(index)
	if not (db and db.moneySummary) or type(index) ~= "number" or pending[index] then return end
	local letter, copy = ReadLetter(index), inbox[index]
	if copy and copy.money > 0 and (not letter or (letter.money <= 0 and letter.sender == copy.sender and letter.subject == copy.subject)) then
		letter = copy -- the client cleared the money already
	end
	if not letter or letter.money <= 0 then return end
	pending[index] = true

	local kind, a, b = Classify(letter)
	session = session or NewSession()
	local s, money = session, letter.money
	s.letters, s.total = s.letters + 1, s.total + money
	if kind == "sale" then
		s.sales.n, s.sales.money = s.sales.n + 1, s.sales.money + money
		local item = s.items[a]
		if not item then
			item = { name = a, qty = 0, sales = 0, money = 0 }
			s.items[a] = item
			s.itemOrder[#s.itemOrder + 1] = a
		end
		item.qty, item.sales, item.money = item.qty + b, item.sales + 1, item.money + money
	elseif kind == "outbid" then
		s.outbid.n, s.outbid.money = s.outbid.n + 1, s.outbid.money + money
	elseif LABELS[kind] then
		s.refunds.n, s.refunds.money = s.refunds.n + 1, s.refunds.money + money
	elseif kind == "player" or kind == "returned" then
		local p = s.players
		local name = ShortName(letter.sender or "?")
		if not p.names[name] then p.names[name], p.distinct = true, p.distinct + 1 end
		p.n, p.money = p.n + 1, p.money + money
	else
		s.other.n, s.other.money = s.other.n + 1, s.other.money + money
	end
	local line = LetterLine(letter, kind, a, b)
	if s.letters == 1 then s.firstLine = line end
	if db.moneyDetail ~= "summary" then ns.Print(line) end
	Arm()
end

local function ReadInbox()
	wipe(pending)
	wipe(inbox)
	local ok, count = pcall(GetInboxNumItems)
	count = ok and Plain(count)
	for i = 1, type(count) == "number" and count or 0 do inbox[i] = ReadLetter(i) end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- The hooks on Blizzard's global mail functions go in the first time their feature is on (plan 2026-10-12 Task 25),
-- not at load: a hook stays until /reload, so each body checks its own key (Took: moneySummary).
local moneyHooked, listHooked = false, false
local function HookMoney()
	if moneyHooked then return end
	moneyHooked = true
	if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", Guard(function(index) Took(index) end)) end
	if AutoLootMailItem then hooksecurefunc("AutoLootMailItem", Guard(function(index) Took(index) end)) end
	ns.Features.Hooked({ "mailMoney" }, function() return db and db.moneySummary and true or false end)
end

local function HookList()
	if listHooked then return end
	listHooked = true
	if SendMail then
		hooksecurefunc("SendMail", Guard(function(name)
			if not (db and db.recipientList) or type(name) ~= "string" or name == "" then return end
			name = ShortName(name)
			if IsMe(name) then return end
			db.recent = db.recent or {}
			for i = #db.recent, 1, -1 do if db.recent[i] == name then table.remove(db.recent, i) end end
			table.insert(db.recent, 1, name)
			while #db.recent > (db.recentMax or 10) do table.remove(db.recent) end
		end))
	end
	ns.Features.Hooked({ "mailList" }, function() return db and db.recipientList and true or false end)
end

local MAIL_INFO = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, addon)
	if event == "PLAYER_ENTERING_WORLD" then
		RememberSelf()
		BuildArrow()
	elseif event == "ADDON_LOADED" and addon == "Blizzard_MailFrame" then
		BuildArrow()
	elseif event == "MAIL_INBOX_UPDATE" then
		ReadInbox()
	-- (MAIL_CLOSED does not come on Forever - not one in December 2026's report trails; the mailbox closing is the
	-- game's PLAYER_INTERACTION_MANAGER_FRAME_HIDE for it, what hides Blizzard's MailFrame)
	elseif event == "MAIL_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and MAIL_INFO ~= nil and addon == MAIL_INFO) then
		Flush()
		wipe(pending)
		wipe(inbox)
	end
end))

local function Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	-- 0.89.3: the list and the money summary are switched apart (the module switch was the list's).
	if db.recipientList then
		HookList()
		events:RegisterEvent("PLAYER_ENTERING_WORLD")
		events:RegisterEvent("ADDON_LOADED")
		RememberSelf()
		BuildArrow()
	end
	if db.moneySummary then
		HookMoney()
		events:RegisterEvent("MAIL_INBOX_UPDATE")
		events:RegisterEvent("MAIL_CLOSED")
		pcall(events.RegisterEvent, events, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
	else
		session = nil
		generation = generation + 1
		wipe(pending)
		wipe(inbox)
	end
	if arrow then arrow:SetShown(db.recipientList and true or false) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Mail",
	neutral = { recipientList = false, moneySummary = false },
	qolLine = "Mail recipients",
	defaults = {
		recipientList = true, -- the name list at the To: box
		alts = true, recentEnabled = true, friends = true, guild = true, group = true, onlineOnly = true,
		recentMax = 10,
		moneySummary = true, moneyDetail = "summary", -- (0.99.182: summary by default, mailSummaryDefault below)
		recent = {}, -- names, newest first
		characters = {}, -- realm -> name -> { class, level }
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.3 (plan 2026-10-12 Task 23): the module's switch retires. It was the name list's own: recipientList takes it
-- over. The money summary no longer needs it, so a summary that said nothing while it was off goes off. Before, a
-- fresh install (Off) had the summary on under the switch that was off.
-- 0.99.182 (report 20261121-041326, "..."): Summary only is the default;
-- the saved choice goes so every player gets it (no one chose Each letter on purpose: it was the default).
ns.Migrations.Split({ id = "mailSummaryDefault", ver = "0.99.182", module = MODULE_ID, reset = { "moneyDetail" } })
ns.Migrations.Split({ id = "mailListSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	new = { recipientList = { on = true, off = false } }, gated = { moneySummary = false },
	oldDefaults = { spookie = { moneySummary = true }, neutral = { moneySummary = true }, qol = { moneySummary = true } } })

--------------------------------------------------------------------------------
-- Test mode (Vendors and mail > Mail; menu v3, plan 2026-10-19 Task 12). The mailbox is Blizzard's window: opened by
-- the player, never from addon code (rulebook). The stand-in recipient list is drawn in the page's strip by the menu's
-- own row builder (Names, handed a builder of preview rows in place of the menu): your other characters as the
-- profiles know them (ns.Profiles, every profile's characters but this one), else three stand-ins. At Start one money
-- summary line goes to the chat, made by Flush's own summary from a stand-in run of three letters (with Money in chat
-- on). Nothing is written.
--------------------------------------------------------------------------------

local LIST_ROWS = 5
local STAND_IN_ALTS = { { name = "Brokk", class = "WARRIOR", level = 30 }, { name = "Liandra", class = "MAGE", level = 27 }, { name = "Tobi", class = "PRIEST", level = 24 } }
local listHolders = setmetatable({}, { __mode = "k" }) -- every frame the strip's scene was built on
local listTesting = false

-- Your other characters from the profiles (Name-Realm keys, the realm left out when it is yours), else the stand-ins.
local function ProfileAlts()
	local P, mine, list, seen = ns.Profiles, ns.CharacterKey(), {}, {}
	for _, profile in ipairs(P and P.Names and P.Names() or {}) do
		for _, key in ipairs(P.CharactersOf(profile)) do
			if key ~= mine and not seen[key] then
				seen[key] = true
				list[#list + 1] = { name = P.CharacterLabel(key), class = P.ClassOf(key) }
			end
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return #list > 0 and list or STAND_IN_ALTS
end

local function BuildList(frame)
	listHolders[frame] = true
	frame.title = ns.Style.Text(frame, 11, "muted")
	frame.title:SetPoint("TOPLEFT", 16, -8)
	frame.rows = {}
	for i = 1, LIST_ROWS + 1 do
		local row = ns.Style.Text(frame, 12, "text")
		row:SetPoint("TOPLEFT", 24, -10 - i * 15)
		row:SetJustifyH("LEFT")
		row:SetWordWrap(false)
		frame.rows[i] = row
	end
end

local function DrawList(frame)
	if not frame.rows then return end
	local labels = {}
	-- The menu's builder (Names): each name a button there, a row here.
	local builder = { CreateButton = function(_, label) labels[#labels + 1] = label return {} end }
	Names(builder, ProfileAlts(), LIST_ROWS)
	frame.title:SetText("Send to  \194\183  Your characters")
	for i, row in ipairs(frame.rows) do row:SetText(labels[i] or "") end
	frame.labels = labels
end

local function StandInSummary()
	if not (db and db.moneySummary) then return end
	-- Two auction sales and an outbid refund; no item list, so Flush says its summary line alone, in its own words.
	-- The run being counted (a real one may be under way) and its end timer's count are put back as they were.
	local saved, mark = session, generation
	local s = NewSession()
	s.letters, s.total = 3, 15600
	s.sales.n, s.sales.money = 2, 14600
	s.outbid.n, s.outbid.money = 1, 1000
	session = s
	Flush()
	session, generation = saved, mark
end

ns.modules[MODULE_ID].test = {
	Start = function()
		listTesting = true
		-- the chat line once a Test mode session, not after every fight
		if not (ns.Panel and ns.Panel.TestOnce) or ns.Panel.TestOnce("mail") then StandInSummary() end
	end,
	Stop = function() listTesting = false end,
	Shown = function()
		if not listTesting then return false end
		for frame in pairs(listHolders) do if frame:IsVisible() then return true end end
		return false
	end,
}
-- Read only, for the harness: the rows of a visible strip as last drawn.
ns.MailStandIn = function()
	for frame in pairs(listHolders) do if frame:IsVisible() then return frame.labels end end
end

ns.modules[MODULE_ID].page = {
	preview = { testOnly = true, height = 120, default = "list",
		scenes = { list = { Build = Guard(BuildList), Update = Guard(DrawList) } } },
	sections = {
		{ title = "Mail", options = {
			{ key = "recipientList", label = "Recipient list", type = "check", tip = "A list beside the To: box: your characters, recent recipients, friends, guild and group." },
		} },
		{ title = "The list offers", rows = {
			{ "recentEnabled", "alts" },
			{ "recentMax" },
			{ "friends", "guild" },
			{ "group", "onlineOnly" },
		}, options = {
			{ key = "recentEnabled", label = "Recent recipients", type = "check", dependsOn = "recipientList" },
			{ key = "recentMax", label = "Recent names kept", type = "slider", min = 3, max = 30, step = 1, dependsOn = "recentEnabled", enabledIf = function(d) return d.recipientList and true or false end },
			{ key = "alts", label = "Your characters", type = "check", dependsOn = "recipientList", tip = "Every character this addon has been logged in on, on this realm." },
			{ key = "friends", label = "Friends", type = "check", dependsOn = "recipientList" },
			{ key = "guild", label = "Guild members", type = "check", dependsOn = "recipientList" },
			{ key = "group", label = "Your group", type = "check", dependsOn = "recipientList" },
			{ key = "onlineOnly", label = "Only online friends and guild", type = "check", dependsOn = "recipientList" },
		} },
		{ title = "Money in chat", search = "gold money auction sold sales outbid summary chat letters open all", rows = {
			{ "moneySummary", "moneyDetail" },
		}, options = {
			{ key = "moneySummary", label = "Money summary in chat", type = "check", tip = "When you take gold from your mail (Open All, the coin in a letter, Shift-click): what the auction house sold and for how much, outbid refunds, gold from players. A run of letters ends in a summary with the sales grouped by item." },
			{ key = "moneyDetail", label = "Show", type = "choice", dependsOn = "moneySummary", tip = "Summary only: each item sold with its gold, then the total, when the run ends. Each letter: a line per letter, then the total.", choices = {
				{ value = "each", label = "Each letter" }, { value = "summary", label = "Summary only" } } },
		} },
	},
}
