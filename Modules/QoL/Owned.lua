-- Items across alts (wave 6, docs/mockups/wave6.html section 4 and its Spec "4. Items across alts"): GameTooltip
-- lines below Blizzard's own - "Owned 87" in gold, then this character first and the others by count, each name in its
-- class colour with where the items are on the right ("14 bags · 20 bank · 13 mail · 1 worn"); six characters at most,
-- then "N more characters (M)" grey; a bank copy older than a day adds "Bank seen N days ago" grey. It replaces the
-- bank view's old "Bank N" line. Options: Quality of life > Bank view > Item counts and Characters (Bank.lua's page;
-- the module "bank" keeps the keys ownedCounts, ownedBags, ownedBank, ownedMail, ownedWorn).
-- Data: SpookieUIDB.owned[realm][guid] = { name, class, level, seen, bags = { [itemID] = n }, worn = {...},
-- mail = {...} } - bags (0-5, the reagent bag too) and worn items at login, on BAG_UPDATE_DELAYED and
-- PLAYER_EQUIPMENT_CHANGED (2 s after the last) and at PLAYER_LOGOUT; mail from the mailbox's attachments on
-- MAIL_INBOX_UPDATE (GetInboxItem). The bank stays in Bank.lua's store (snapshots[realm][name]), read by name.
-- Tooltip: TooltipDataProcessor's Item post-call; the item ID may be secret on some tooltips - then nothing is added.
-- A per-item total cache, wiped when this character's own counts change.

local _, ns = ...

local Owned = {}
ns.Owned = Owned

local Guard = ns.Guard("items across alts")
local issecret = issecretvalue or function() return false end

local MAX_LINES = 6
local DAY = 86400

local Plain = ns.Plain

local function DB() return ns.GetDB and ns.GetDB("bank") end

local function Realm() return ns.RealmName() or "?" end

local function MyGUID()
	return Plain(UnitGUID("player"), "string")
end

-- This realm's records: guid -> record.
local function RealmStore(create)
	if type(SpookieUIDB) ~= "table" then return nil end
	if create then
		SpookieUIDB.owned = type(SpookieUIDB.owned) == "table" and SpookieUIDB.owned or {}
		SpookieUIDB.owned[Realm()] = SpookieUIDB.owned[Realm()] or {}
	end
	return SpookieUIDB.owned and SpookieUIDB.owned[Realm()]
end
Owned.RealmStore = RealmStore

local function Mine(create)
	local guid = MyGUID()
	local store = guid and RealmStore(create)
	if not store then return nil end
	if create and not store[guid] then store[guid] = { bags = {}, worn = {}, mail = {} } end
	local record = store[guid]
	if record and create then
		local _, class = UnitClass("player")
		record.name = ns.PlayerName()
		record.class = Plain(class, "string") or record.class
		record.level = math.max(Plain(UnitLevel("player"), "number") or 0, record.level or 0)
		-- the side, for mail (2026-12-08, the planner's "Mail from your alts": mail goes to your own side only)
		record.faction = Plain(UnitFactionGroup("player"), "string") or record.faction
		record.seen = GetServerTime()
	end
	return record
end

--------------------------------------------------------------------------------
-- Reading this character's things
--------------------------------------------------------------------------------

local cache = {} -- itemID -> the lines' data (Lines below); wiped when this character's own counts change

-- From the shared snapshot (UI/Bags.lua, audit 2026-10-08 H3), the reagent bag too; a copy, as it is saved.
local function ReadBags()
	local bags = {}
	for id, n in pairs(ns.Bags.Counts({ reagent = true })) do bags[id] = n end
	return bags
end

local function ReadWorn()
	local worn = {}
	for slot = 1, 19 do
		local id = Plain(GetInventoryItemID("player", slot), "number")
		if id then worn[id] = (worn[id] or 0) + 1 end
	end
	return worn
end

local function ReadMail()
	if not (GetInboxNumItems and GetInboxItem) then return nil end
	local ok, count = pcall(GetInboxNumItems)
	count = ok and Plain(count, "number") or 0
	local mail = {}
	for index = 1, count do
		-- GetInboxHeaderInfo's 8th value is the mail's item count (nil without items, MailFrame.lua): letters and
		-- money-only mails are skipped without asking for their 16 attachments.
		local hasItems = true
		if GetInboxHeaderInfo then
			local okHeader, _, _, _, _, _, _, _, itemCount = pcall(GetInboxHeaderInfo, index)
			if okHeader then hasItems = issecret(itemCount) or (type(itemCount) == "number" and itemCount > 0) end
		end
		for attachment = 1, hasItems and (ATTACHMENTS_MAX_RECEIVE or 16) or 0 do
			local okItem, _, id, _, n = pcall(GetInboxItem, index, attachment)
			id, n = okItem and Plain(id, "number"), okItem and Plain(n, "number")
			if id then mail[id] = (mail[id] or 0) + (n or 1) end
		end
	end
	return mail
end

-- The gold and the level: the game answers 0 gold (and an old level) as a character logs out, and that 0 was saved over
-- the real sum (report 20261222-011134: 1,009 gold in play, 0 once logged out). A 0 counts only when the game says the
-- gold changed (PLAYER_MONEY) in play; record.broke marks such a real 0.
local function SaveMoney(record, changed)
	local money = Plain(GetMoney(), "number")
	if not money then return end
	if money > 0 then record.money, record.broke = money, nil
	elseif changed then record.money, record.broke = 0, true end
end

local function SaveBags()
	local record = Mine(true)
	if not record then return end
	record.bags = ReadBags()
	record.worn = ReadWorn()
	-- the character's gold, for the bag's gold tooltip (MoneyTip below)
	SaveMoney(record)
	wipe(cache)
end

local function SaveMail()
	local mail = ReadMail()
	local record = Mine(true)
	if not (record and mail) then return end
	record.mail = mail
	wipe(cache)
end

--------------------------------------------------------------------------------
-- Characters: the owned records and the bank copies (Bank.lua) merged by name
--------------------------------------------------------------------------------

local forgotten = {} -- name -> { records = { [guid] = record }, bank }: until /reload, Forget can be undone

local function BankSnapshots()
	local bank = DB()
	return bank and type(bank.snapshots) == "table" and bank.snapshots[Realm()] or nil
end

-- { name -> { name, class, level, seen, guid, record, bankTime } } for this realm.
function Owned.Characters()
	local out = {}
	for guid, record in pairs(RealmStore(false) or {}) do
		-- Two records of one name (a character deleted and made again): the one seen last stands for the name.
		local have = type(record) == "table" and type(record.name) == "string" and out[record.name]
		if type(record) == "table" and type(record.name) == "string" and not (have and (tonumber(have.seen) or 0) >= (tonumber(record.seen) or 0)) then
			out[record.name] = { name = record.name, class = record.class, level = record.level, seen = record.seen, guid = guid, record = record }
		end
	end
	for name, snap in pairs(BankSnapshots() or {}) do
		if type(snap) == "table" and type(snap.tabs) == "table" and type(name) == "string" then
			local c = out[name]
			if not c then
				c = { name = name, class = snap.class }
				out[name] = c
			end
			c.bankTime = tonumber(snap.time)
			c.seen = c.seen or tonumber(snap.time)
		end
	end
	return out
end

local function BankCount(itemID, name)
	if not (ns.BankView and ns.BankView.TooltipCount) then return 0 end
	return tonumber(ns.BankView.TooltipCount(itemID, name)) or 0
end

-- The per-character parts of an item: { { name, class, total, bags, bank, mail, worn, bankTime, me } } sorted (this
-- character first, then by count), only those holding any. from = { bags, bank, mail, worn } flags; only = this
-- character alone.
function Owned.Lines(itemID, from, only)
	local key = itemID .. ":" .. (from.bags and "b" or "") .. (from.bank and "k" or "") .. (from.mail and "m" or "") .. (from.worn and "w" or "") .. (only and "1" or "")
	local hit = cache[key]
	if hit then return hit end
	local me = ns.PlayerName()
	local lines = {}
	for name, c in pairs(Owned.Characters()) do
		if not only or name == me then
			local r = c.record or {}
			local part = { name = name, class = c.class, me = name == me, bankTime = c.bankTime,
				bags = from.bags and (r.bags and r.bags[itemID]) or 0, worn = from.worn and (r.worn and r.worn[itemID]) or 0,
				mail = from.mail and (r.mail and r.mail[itemID]) or 0, bank = from.bank and BankCount(itemID, name) or 0 }
			part.total = part.bags + part.bank + part.mail + part.worn
			if part.total > 0 then lines[#lines + 1] = part end
		end
	end
	table.sort(lines, function(a, b)
		if a.me ~= b.me then return a.me end
		if a.total ~= b.total then return a.total > b.total end
		return a.name < b.name
	end)
	cache[key] = lines
	return lines
end

local function Number(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end

-- "14 bags · 20 bank · 13 mail · 1 worn"
function Owned.Where(part)
	local bits = {}
	for _, kind in ipairs({ "bags", "bank", "mail", "worn" }) do
		if (part[kind] or 0) > 0 then bits[#bits + 1] = Number(part[kind]) .. " " .. kind end
	end
	return table.concat(bits, " \194\183 ")
end

local function ClassRGB(classFile) return ns.ClassColor(classFile, 1, 1, 1) end

--------------------------------------------------------------------------------
-- The tooltip
--------------------------------------------------------------------------------

local fromKept, fromCode -- the last flags table, reused while the four options stay (no table per tooltip refresh)
local function From(db)
	local code = (db.ownedBags ~= false and 1 or 0) + (db.ownedBank ~= false and 2 or 0) + (db.ownedMail ~= false and 4 or 0) + (db.ownedWorn ~= false and 8 or 0)
	if fromKept and fromCode == code then return fromKept end
	fromKept, fromCode = { bags = db.ownedBags ~= false, bank = db.ownedBank ~= false, mail = db.ownedMail ~= false, worn = db.ownedWorn ~= false }, code
	return fromKept
end

local lineCache = ns.TooltipLines.New()

-- Adds the block to a tooltip; returns how many lines it added (the self-test and the harness read it). hovered: how
-- many the pointed-at thing holds (a bag stack, a worn item: 1), when known. Only you own it and that is all of it:
-- the block would say what the player is looking at (report 2026-10-11) - nothing is added.
function Owned.AddLines(tooltip, itemID, db, hovered)
	db = db or DB()
	if not db or db.ownedCounts == "off" or db.ownedCounts == nil then return 0 end
	local lines = Owned.Lines(itemID, From(db), db.ownedCounts == "this")
	if #lines == 0 then return 0 end
	if hovered and #lines == 1 and lines[1].me and lines[1].total <= hovered then return 0 end
	-- The finished lines (audit 2026-10-08 H4): kept per lines table (Owned.Lines gives the same one until this
	-- character's counts or the settings change) and per day ("Bank seen N days ago").
	local now = GetServerTime()
	local record = lineCache:Get(lines, math.floor(now / DAY))
	if not record then
		record = lineCache:Start(lines, math.floor(now / DAY))
		local total = 0
		for _, part in ipairs(lines) do total = total + part.total end
		local gold, white, grey = NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR, DISABLED_FONT_COLOR
		record:AddLine(" ")
		record:AddLine("Owned " .. Number(total), gold.r, gold.g, gold.b)
		for index, part in ipairs(lines) do
			if index > MAX_LINES then
				local rest, restCount = 0, #lines - MAX_LINES
				for i = MAX_LINES + 1, #lines do rest = rest + lines[i].total end
				record:AddLine(("%d more character%s (%s)"):format(restCount, restCount == 1 and "" or "s", Number(rest)), grey.r, grey.g, grey.b)
				break
			end
			local r, g, b = ClassRGB(part.class)
			record:AddDoubleLine(part.name, Owned.Where(part), r, g, b, white.r, white.g, white.b)
			if part.bank > 0 and part.bankTime and now - part.bankTime > DAY then
				local days = math.floor((now - part.bankTime) / DAY)
				record:AddLine(("Bank seen %d day%s ago"):format(days, days == 1 and "" or "s"), grey.r, grey.g, grey.b)
			end
		end
	end
	return ns.TooltipLines.Show(tooltip, record)
end

local function OnItem(tooltip, data)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() then return end
	if type(data) ~= "table" then return end
	local id = data.id
	if issecret(id) or type(id) ~= "number" then return end
	-- What the pointer is on: an item button's stack (SetItemButtonCount keeps button.count; 0 or none: one item).
	local hovered
	local okOwner, owner = pcall(tooltip.GetOwner, tooltip)
	if okOwner and type(owner) == "table" then
		local okCount, count = pcall(function() return owner.count end)
		count = okCount and Plain(count) or nil
		if type(count) == "number" then hovered = math.max(1, count)
		elseif owner.icon or owner.Icon or owner.IconBorder then hovered = 1 end
	end
	Owned.AddLines(tooltip, id, nil, hovered)
end

--------------------------------------------------------------------------------
-- Forget / Undo (the Characters rows on the Bank view page)
--------------------------------------------------------------------------------

function Owned.Forget(name)
	if name == ns.PlayerName() then return false end
	-- Every record of that name (by guid: two characters may have shared it), added to what an earlier Forget of the
	-- name took, so Undo brings all of it back.
	local entry = forgotten[name] or { records = {} }
	local store = RealmStore(false)
	local remove = {}
	for guid, record in pairs(store or {}) do
		if type(record) == "table" and record.name == name then remove[#remove + 1] = guid end
	end
	for _, guid in ipairs(remove) do
		entry.records[guid] = store[guid]
		store[guid] = nil
	end
	local snaps = BankSnapshots()
	if snaps and snaps[name] then
		entry.bank = snaps[name]
		snaps[name] = nil
	end
	forgotten[name] = entry
	wipe(cache)
	return true
end

function Owned.Undo(name)
	local entry = forgotten[name]
	if not entry then return false end
	local store = next(entry.records) and RealmStore(true)
	for guid, record in pairs(entry.records) do store[guid] = record end
	if entry.bank then
		local bank = DB()
		if bank then
			bank.snapshots = bank.snapshots or {}
			bank.snapshots[Realm()] = bank.snapshots[Realm()] or {}
			bank.snapshots[Realm()][name] = entry.bank
		end
	end
	forgotten[name] = nil
	wipe(cache)
	return true
end

function Owned.IsForgotten(name) return forgotten[name] ~= nil end

-- The Characters section's rows (Bank.lua's page): one button row per character known when the session began.
local MAX_ROWS = 12

local function Ago(time)
	time = tonumber(time)
	if not time then return "" end
	local seconds = GetServerTime() - time
	if seconds < 3600 then return "now" end
	if date then return (date("%d %b", time):gsub("^0", "")) end
	return math.floor(seconds / DAY) .. " d"
end

function Owned.FillRows(options)
	wipe(options)
	Mine(true) -- this character's record (name, class, level) before its first count is saved
	local list = {}
	for _, c in pairs(Owned.Characters()) do list[#list + 1] = c end
	local me = ns.PlayerName()
	table.sort(list, function(a, b)
		if (a.name == me) ~= (b.name == me) then return a.name == me end
		return (a.seen or 0) > (b.seen or 0)
	end)
	for index = 1, math.min(#list, MAX_ROWS) do
		local c = list[index]
		local r, g, b = ClassRGB(c.class)
		local label = ("|cff%02x%02x%02x%s|r"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), c.name)
		local name = c.name
		options[#options + 1] = {
			label = label, type = "button", text = "Forget", searchHidden = true,
			note = function()
				local level = c.level and tostring(c.level) or ""
				local seen = name == me and "now" or Ago(c.seen)
				return (level ~= "" and (level .. "  \194\183  ") or "") .. seen
			end,
			-- (with the bank view or the counts on: the two features that show what Forget takes away)
			enabledIf = function(settings)
				return (settings.bankWindow or (settings.ownedCounts ~= nil and settings.ownedCounts ~= "off")) and name ~= me
			end,
			tip = name == me and "The character you play now: its counts update as you go." or
				"Forget its bags, bank and mail counts. Undo brings them back until you reload.",
			onClick = function(button)
				if Owned.IsForgotten(name) then Owned.Undo(name) else Owned.Forget(name) end
				if button and button.text then
					button.text:SetText(Owned.IsForgotten(name) and "Undo" or "Forget")
					button:SetWidth(math.ceil(button.text:GetStringWidth()) + 24)
				end
			end,
		}
	end
	return options
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local QueueBags = ns.Debounce(2, Guard(function() SaveBags() end))

-- The inbox is read once per burst of MAIL_INBOX_UPDATE, half a second after its first (it fires on every letter
-- taken; audit 2026-10-08 M9: up to 50 letters x 16 attachments each time), and at once when the mailbox closes with
-- one waiting.
local mailQueued, mailQueuedAt = false, 0
local QueuedMail = Guard(function()
	if not mailQueued then return end
	mailQueued = false
	SaveMail()
end)

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "MAIL_INBOX_UPDATE" then
		-- (A wait older than 2 s is taken as lost and asked again.)
		local now = GetTime()
		if not mailQueued or now - mailQueuedAt > 2 then
			mailQueued, mailQueuedAt = true, now
			C_Timer.After(0.5, QueuedMail)
		end
	elseif event == "MAIL_CLOSED" then
		QueuedMail()
	elseif event == "PLAYER_LOGOUT" then
		SaveBags()
	else
		-- at once: the bags' 2 s wait would lose what was earned right before logging out
		if event == "PLAYER_MONEY" then
			local record = Mine(true)
			if record then SaveMoney(record, true) end
		end
		QueueBags()
	end
end))

-- The bag's gold (the user 2026-12-18: "..."): every character of this realm the counts know, this one first and
-- its gold as it is now, the rest by their gold, each in its class colour, then the total.
local function MoneyTip(owner, box)
	local db = DB()
	if not db or db.ownedCounts == "off" or db.ownedCounts == nil then return end
	local store = RealmStore(false)
	if not store then return end
	local me, rows, total = MyGUID(), {}, 0
	for guid, r in pairs(store) do
		local money = guid == me and (Plain(GetMoney(), "number") or r.money) or r.money
		if type(money) == "number" and type(r.name) == "string" then
			-- a 0 from before 0.99.606 is not known to be true (SaveMoney)
			local unknown = money == 0 and guid ~= me and not r.broke
			rows[#rows + 1] = { name = r.name, class = r.class, money = money, me = guid == me, unknown = unknown }
			total = total + money
		end
	end
	if #rows == 0 then return end
	table.sort(rows, function(a, b)
		if a.me ~= b.me then return a.me end
		if a.money ~= b.money then return a.money > b.money end
		return a.name < b.name
	end)
	-- one place whichever coin the pointer is on (the user 2026-12-18: "..." - it hung from the gold, silver or copper button): over the whole gold box, toward the
	-- screen's room (memory tooltip-standard: next to the hovered thing, toward room)
	box = box or owner
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local x, y = box:GetCenter()
	local cx, cy = UIParent:GetCenter()
	local right = x and cx and x > cx
	local below = y and cy and y > cy
	local point = (below and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
	local rel = (below and "BOTTOM" or "TOP") .. (right and "RIGHT" or "LEFT")
	GameTooltip:SetPoint(point, box, rel, 0, below and -4 or 4)
	local realm = ns.RealmName()
	GameTooltip:AddLine((realm and realm ~= "") and ("Gold on " .. realm) or "Gold", 1, 0.82, 0)
	for _, r in ipairs(rows) do
		local cr, cg, cb = ClassRGB(r.class)
		if r.unknown then GameTooltip:AddDoubleLine(r.name, "Log in once", cr, cg, cb, 0.5, 0.5, 0.5)
		else GameTooltip:AddDoubleLine(r.name, GetMoneyString(r.money, true), cr, cg, cb, 1, 1, 1) end
	end
	if #rows > 1 then
		GameTooltip:AddLine(" ")
		GameTooltip:AddDoubleLine("Total", GetMoneyString(total, true), 1, 0.82, 0, 1, 1, 1)
	end
	GameTooltip:Show()
end

-- The bags' gold boxes (the backpack's and the combined bags'): their coin buttons point the tip, once.
local moneyHooked = {}
local function HookMoney()
	for _, bag in ipairs({ rawget(_G, "ContainerFrame1"), rawget(_G, "ContainerFrameCombinedBags") }) do
		local box = type(bag) == "table" and bag.MoneyFrame
		if box and not moneyHooked[box] then
			moneyHooked[box] = true
			for _, part in ipairs({ box, box.GoldButton, box.SilverButton, box.CopperButton }) do
				if type(part) == "table" and part.HookScript then
					part:HookScript("OnEnter", Guard(function(self) MoneyTip(self, box) end))
					part:HookScript("OnLeave", function() GameTooltip:Hide() end)
				end
			end
		end
	end
end

local tooltipHooked
-- Bank.lua's Refresh (the module "bank" owns the settings). Since 0.88.9 the counts' own switch alone: the bank view's
-- window is another feature.
function Owned.Refresh(db)
	events:UnregisterAllEvents()
	if not db or db.ownedCounts == "off" or db.ownedCounts == nil then return end
	HookMoney()
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "PLAYER_LOGOUT", "PLAYER_LEVEL_UP", "PLAYER_MONEY" }) do
		if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	QueueBags()
	wipe(cache)
	if not tooltipHooked and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		tooltipHooked = true
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(OnItem))
		ns.Features.Hooked({ "itemCounts" }, function()
			local bank = ns.GetDB("bank")
			return bank ~= nil and bank.ownedCounts ~= nil and bank.ownedCounts ~= "off"
		end)
	end
end

function Owned.ResetForTest() wipe(forgotten) wipe(cache) end
Owned.ClearCache = function() wipe(cache) end
Owned.OnItem = function(tooltip, data) return Guard(OnItem)(tooltip, data) end
