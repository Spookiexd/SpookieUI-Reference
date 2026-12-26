-- Quality of life > Loot feed, rethought (0.99.385; the user, 2026-12-04, report 20261204-064335 and two briefs: "..."; and of the place: "in that box, at that size, where I have it - not toasts popping up over everything").
-- One box, placed with its mover, and two things in it:
--   * a find worth a look: an item that comes into your bags worth at least "Show from" (the whole stack), or Rare and
--     better - a small plate with its icon (the quality's edge, the count on it), its name in the quality's colour, what
--     it fetches and where: the higher of the Auction House (SpookieUI's last scan, the cut taken off; never for an item
--     that binds when picked up or a quest item) and a vendor. It stays "Stays" seconds; the same item again within 5 s
--     adds to its plate. Several stand over each other, from the box's bottom up or from its top down ("Grows").
--   * the run summary: the count starts as you enter a dungeon or raid and ends as you leave it. Then a plate comes in
--     for "Stays" seconds (30 by default): the instance and the time in it; "You made" - coins plus every item at its
--     best price; its parts by what you do with them (Coins, Sell to a vendor, Worth auctioning, each with its number of
--     items); and the dungeon's quests in your log - ready to hand in in gold, still missing in grey with how far. A run
--     that gave nothing and has no quest shows none. Back inside within 5 minutes (a corpse run) the same run goes on.
-- Gone with this: the running list (every item, money, kill XP, quest and reputation lines, the session line) and their
-- options. The user's "...": his profile had Value off and Money off, so nothing was ever counted - the
-- price is not a choice any more.
-- Sources: the state is the truth. Items: BAG_UPDATE_DELAYED (through UI/Bags.lua's snapshot) and
-- PLAYER_EQUIPMENT_CHANGED against a cache of item counts in the bags and the worn slots (a gear swap nets zero); money:
-- the PLAYER_MONEY delta, only during a run. Neither while the bank, mail, a vendor, trade or the auction house is open;
-- and never an item the game's own line calls received or created instead of looted ("Handed over, not looted" below).
-- Layout: 300 wide. A find: 46 high - icon 32 at 8, name from 48, the coins under it, the place at the right. The
-- summary: rows 18 apart on the same grid, as high as it has rows. 4 between two plates.
-- Motion (ns.Motion; in combat and with Reduce motion everything lands at once): a find fades in with a 6-unit rise
-- (200 ms) and out (300 ms); the summary in 400 ms and out 600 ms; the others slide to close a gap (200 ms).
-- Sound ("Sound"): a coin for a find (at most one a second), Blizzard's item-won chime for the summary.
-- Performance: plates pooled, one expiry timer for the next plate due, no OnUpdate; the money event only with the
-- summary on. Mouse off: the box never takes a click.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "lootFeed"
local Guard = ns.Guard("loot feed")
local Plain, Call = ns.Plain, ns.Call
local issecret = issecretvalue or function() return false end

local LootFeed = {}
ns.LootFeed = LootFeed

local WIDTH, FIND_H, GAP = 300, 46, 4
local ICON, TEXT_X, EDGE = 32, 48, 10
local ROW = 18 -- the summary's row pitch
local MAX_FINDS = 5
local POOL_WINDOW = 5 -- seconds within which the same item adds to its plate
local RISE = 6
local RESUME = 300 -- seconds outside after which a run is over for good
local RUN_DELAY = 1.5 -- the summary waits for the loading screen to clear
local DEFAULT_X, DEFAULT_Y = 360, -120 -- the box's bottom right from the screen's centre
local RARE = 3
LootFeed.WIDTH, LootFeed.FIND_H, LootFeed.GAP = WIDTH, FIND_H, GAP
-- The Auction House's cut (Modules/AuctionHouse, as the recipe card counts it).
LootFeed.CUT = ns.AuctionPrices and ns.AuctionPrices.CUT or 0.05

local AH_MARK, VENDOR_MARK = "|A:Auctioneer:14:14|a", "|TInterface\\CURSOR\\Buy:14:14:0:-1|t"
local WHERE = { ah = { mark = AH_MARK, word = "Auction House" }, vendor = { mark = VENDOR_MARK, word = "Vendor" } }

local db
-- Lazy start (Core.lua def.Start): db is nil until the box was on. Test mode and Move show it before that: its look and
-- place (not what it listens to) follow the saved settings then.
local function Settings() return db or (SpookieUIDB and ns.GetDB(MODULE_ID)) end
local holder, mover
local finds = {} -- the pool of find plates
local summary -- the one summary plate
local lines = {} -- on screen, oldest first: { key, kind, card, h, at, expires, ... }
local unlocked, testing = false, false
local expiryToken = 0
local clock = function() return GetTime() end
LootFeed.SetClock = function(fn) clock = fn end

--------------------------------------------------------------------------------
-- Text helpers
--------------------------------------------------------------------------------

local COIN = { "auctionhouse-icon-coin-gold", "auctionhouse-icon-coin-silver", "auctionhouse-icon-coin-copper" }

-- Copper as Blizzard's coin marks: "4[g] 12[s] 37[c]" (parts that are 0 left out; 0 copper reads "0[c]"). From a gold
-- up the copper is left out: nobody reads it there.
function LootFeed.Coins(copper, size)
	copper = math.max(0, math.floor(copper or 0))
	size = size or 12
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local out = {}
	local function Part(value, index) out[#out + 1] = ("%d|A:%s:%d:%d|a"):format(value, COIN[index], size, size) end
	if g > 0 then Part(g, 1) end
	if s > 0 then Part(s, 2) end
	if (c > 0 and g == 0) or #out == 0 then Part(c, 3) end
	return table.concat(out, " ")
end

local function QualityColor(quality)
	if C_Item and C_Item.GetItemQualityColor and type(quality) == "number" then
		local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
		if ok and type(r) == "number" then return r, g, b end
	end
	return 1, 1, 1
end

local function Now() return (GetServerTime and GetServerTime()) or time() end

local function GUID()
	local guid = UnitGUID("player")
	if issecret(guid) or type(guid) ~= "string" then return nil end
	return guid
end

-- "47 min", "1 h 12 min", "under a minute".
function LootFeed.Duration(seconds)
	local minutes = math.floor((seconds or 0) / 60 + 0.5)
	if minutes < 1 then return "under a minute" end
	if minutes < 60 then return minutes .. " min" end
	return ("%d h %d min"):format(math.floor(minutes / 60), minutes % 60)
end

--------------------------------------------------------------------------------
-- What an item is worth
--------------------------------------------------------------------------------

-- The item's latest Auction House price from our scans (ns.Auction.Latest: either store version), or nil.
local function AuctionPrice(itemID)
	local A = ns.Auction
	if not (A and A.Latest) then return nil end
	local ok, entry = pcall(A.Latest, tostring(itemID))
	return ok and type(entry) == "table" and type(entry.price) == "number" and entry.price > 0 and entry.price or nil
end

-- One of an item: its best price in copper and where ("ah" / "vendor"), then both prices (nil for one it has not).
-- The Auction House: the last scan's price with the cut off, only for an item you can put there - not one that binds
-- when picked up (bind type 1) and not a quest item (4). Nothing known: nil.
function LootFeed.Worth(itemID)
	local _, _, _, _, _, _, _, _, _, _, sell, _, _, bind = C_Item.GetItemInfo(itemID)
	if issecret(sell) or type(sell) ~= "number" or sell <= 0 then sell = nil end
	if issecret(bind) then bind = nil end
	local ah
	if bind ~= 1 and bind ~= 4 then
		local price = AuctionPrice(itemID)
		if price then ah = math.floor(price * (1 - LootFeed.CUT)) end
	end
	if ah and (not sell or ah > sell) then return ah, "ah", ah, sell end
	if sell then return sell, "vendor", ah, sell end
	return nil, nil, ah, sell
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local function StyleText(fs, size)
	local db = Settings()
	local outline = db and db.fontOutline or "none"
	Style.SetFont(fs, db and db.font or Style.GAME_FONT, size or (db and db.fontSize) or 12, Style.Flags(outline) or "")
	if outline == "none" then
		fs:SetShadowColor(0, 0, 0, 1)
		fs:SetShadowOffset(1, -1)
	else
		fs:SetShadowOffset(0, 0)
	end
end

local function Text(parent, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	Style.SetFont(fs, Style.GAME_FONT, 12, "") -- a font before any SetText (rulebook 5.3)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- Blizzard's tooltip plate (TooltipBackdropTemplate, as the search box's list and the farming window's use it).
local function Plate(height)
	local card = Style.SolidPlate(CreateFrame("Frame", nil, holder, "TooltipBackdropTemplate"))
	card:SetSize(WIDTH, height)
	card:EnableMouse(false)
	card:Hide()
	return card
end

local function NewFind()
	local card = Plate(FIND_H)
	card.edge = card:CreateTexture(nil, "BORDER")
	card.edge:SetSize(ICON + 2, ICON + 2)
	card.edge:SetPoint("TOPLEFT", 7, -6)
	card.icon = card:CreateTexture(nil, "ARTWORK")
	card.icon:SetSize(ICON, ICON)
	card.icon:SetPoint("TOPLEFT", 8, -7)
	card.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	card.count = card:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	card.count:SetPoint("BOTTOMRIGHT", card.icon, "BOTTOMRIGHT", -1, 1)
	card.name = Text(card)
	card.name:SetPoint("TOPLEFT", TEXT_X, -8)
	card.name:SetWidth(WIDTH - TEXT_X - EDGE)
	card.value = Text(card)
	card.value:SetPoint("TOPLEFT", TEXT_X, -26)
	card.where = Text(card, "RIGHT")
	card.where:SetPoint("TOPRIGHT", -EDGE, -27)
	return card
end

local function NewSummary()
	local card = Plate(120)
	card.mark = card:CreateTexture(nil, "ARTWORK")
	card.mark:SetSize(20, 20)
	card.mark:SetPoint("TOPLEFT", 9, -8)
	card.mark:SetAtlas("Dungeon")
	card.title = Text(card)
	card.title:SetPoint("TOPLEFT", 34, -11)
	card.time = Text(card, "RIGHT")
	card.time:SetPoint("TOPRIGHT", -EDGE, -13)
	card.rules, card.rows = {}, {}
	return card
end

local function Rule(card, index, y)
	local rule = card.rules[index]
	if not rule then
		rule = card:CreateTexture(nil, "ARTWORK")
		rule:SetHeight(1)
		rule:SetColorTexture(1, 0.82, 0, 0.28)
		card.rules[index] = rule
	end
	rule:ClearAllPoints()
	rule:SetPoint("TOPLEFT", EDGE, -y)
	rule:SetPoint("TOPRIGHT", -EDGE, -y)
	rule:Show()
end

-- A row of the summary: a mark, the words, the value at the right.
local function Row(card, index)
	local row = card.rows[index]
	if not row then
		row = { mark = card:CreateTexture(nil, "ARTWORK"), left = Text(card), right = Text(card, "RIGHT") }
		card.rows[index] = row
	end
	return row
end

local function Place()
	if not holder then return end
	holder:ClearAllPoints()
	local db = Settings()
	local point = db and db.point
	local x, y = DEFAULT_X, DEFAULT_Y
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then x, y = point[1], point[2] end
	holder:SetSize(WIDTH, LootFeed.HOLDER_H)
	if db and db.grows == "down" then
		holder:SetPoint("TOPRIGHT", UIParent, "CENTER", x, y)
	else
		holder:SetPoint("BOTTOMRIGHT", UIParent, "CENTER", x, y)
	end
end
LootFeed.HOLDER_H = 180 -- the box the mover shows

local function SavePoint()
	local right, bottom, top = holder:GetRight(), holder:GetBottom(), holder:GetTop()
	local cx, cy = UIParent:GetCenter()
	if not (right and bottom and top and cx and cy) or not db then return end
	local edge = db.grows == "down" and top or bottom
	db.point = { math.floor(right - cx + 0.5), math.floor(edge - cy + 0.5) }
end

local function Build()
	if holder then return end
	holder = CreateFrame("Frame", "SpookieUILootFeed", UIParent)
	holder:SetFrameStrata("MEDIUM")
	holder:SetMovable(true)
	holder:SetClampedToScreen(true)
	holder:SetSize(WIDTH, LootFeed.HOLDER_H)
	holder:EnableMouse(false)
	holder.api = LootFeed -- (for SpookieProbe and the UI simulator: another addon has no shared namespace)
	for i = 1, MAX_FINDS + 1 do finds[i] = NewFind() end
	summary = NewSummary()
	mover = ns.AlertStack.NewMover(holder, "Loot feed", function() return unlocked end, function()
		SavePoint()
		Place()
	end)
	Place()
end

local function InCombat()
	if InCombatLockdown() then return true end
	local affecting = UnitAffectingCombat and UnitAffectingCombat("player")
	if issecret(affecting) then return true end
	return affecting and true or false
end
local function Instant() return Motion.reduced or InCombat() end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

local function PaintFind(line)
	local card = line.card
	local db = Settings()
	local size = db and db.fontSize or 12
	StyleText(card.name, size)
	StyleText(card.value, size)
	StyleText(card.where, math.max(10, size - 1))
	local r, g, b = QualityColor(line.quality)
	card.edge:SetColorTexture(r, g, b, 1)
	card.icon:SetTexture(line.icon or 134400)
	card.count:SetText(line.n > 1 and line.n or "")
	if ns.BagMarks then ns.BagMarks.PaintNumber(card, card.icon, ICON, line.itemID) end
	card.name:SetText(line.name or "?")
	card.name:SetTextColor(r, g, b)
	local where = WHERE[line.where]
	if line.unit and where then
		card.value:SetText(LootFeed.Coins(line.unit * line.n, size))
		card.value:SetTextColor(1, 1, 1)
		card.where:SetText(where.mark .. " " .. where.word)
		card.where:SetTextColor(0.62, 0.62, 0.62)
	else
		card.value:SetText("No price known")
		card.value:SetTextColor(0.62, 0.62, 0.62)
		card.where:SetText("")
	end
end

-- The summary's rows, top to bottom; sets the plate's height. line: { name, seconds, coins, vendor, vendorN, ah, ahN,
-- quests = { { title, ready, progress } } }.
local function PaintSummary(line)
	local card = line.card
	local db = Settings()
	local size = db and db.fontSize or 12
	StyleText(card.title, size + 1)
	StyleText(card.time, math.max(10, size - 1))
	card.title:SetWidth(WIDTH - 34 - EDGE - 76)
	card.title:SetText(line.name or "Instance")
	card.title:SetTextColor(1, 0.82, 0)
	card.time:SetText(LootFeed.Duration(line.seconds))
	card.time:SetTextColor(0.62, 0.62, 0.62)
	for _, rule in ipairs(card.rules) do rule:Hide() end
	local used, rules, y = 0, 0, 34
	local function Add(mark, atlas, grey, left, lr, lg, lb, right, rr, rg, rb, big)
		used = used + 1
		local row = Row(card, used)
		row.mark:ClearAllPoints()
		if mark then
			row.mark:SetSize(14, 14)
			row.mark:SetPoint("TOPLEFT", EDGE, -(y + 1))
			row.mark:SetTexCoord(0, 1, 0, 1)
			if atlas then row.mark:SetAtlas(mark) else row.mark:SetTexture(mark) end
			if row.mark.SetDesaturated then row.mark:SetDesaturated(grey and true or false) end
			row.mark:SetAlpha(grey and 0.6 or 1)
			row.mark:Show()
		else
			row.mark:Hide()
		end
		StyleText(row.left, big and size or size)
		StyleText(row.right, big and (size + 2) or size)
		row.left:ClearAllPoints()
		row.left:SetPoint("TOPLEFT", mark and (EDGE + 20) or EDGE, -(y + (big and 3 or 1)))
		row.right:ClearAllPoints()
		row.right:SetPoint("TOPRIGHT", -EDGE, -(y + 1))
		row.right:SetText(right or "")
		row.right:SetTextColor(rr or 1, rg or 1, rb or 1)
		local rightW = 0
		local ok, w = pcall(row.right.GetStringWidth, row.right)
		if ok and type(w) == "number" and not issecret(w) then rightW = math.ceil(w) end
		row.left:SetWidth(WIDTH - (mark and (EDGE + 20) or EDGE) - EDGE - rightW - 8)
		row.left:SetText(left or "")
		row.left:SetTextColor(lr or 1, lg or 1, lb or 1)
		row.left:Show()
		row.right:Show()
		y = y + (big and ROW + 6 or ROW)
	end
	local function Line()
		rules = rules + 1
		Rule(card, rules, y)
		y = y + 7
	end
	local total = (line.coins or 0) + (line.vendor or 0) + (line.ah or 0)
	local grey = "|cff9d9d9d"
	local function Items(n) return n and n > 0 and ("  " .. grey .. n .. (n == 1 and " item" or " items") .. "|r") or "" end
	if total > 0 then
		Line()
		Add(nil, nil, nil, "You made", 1, 0.82, 0, LootFeed.Coins(total, size + 2), 1, 1, 1, true)
		if (line.coins or 0) > 0 then Add("Interface\\MoneyFrame\\UI-GoldIcon", false, false, "Coins", 1, 1, 1, LootFeed.Coins(line.coins, size)) end
		if (line.vendor or 0) > 0 then Add("Interface\\CURSOR\\Buy", false, false, "Sell to a vendor" .. Items(line.vendorN), 1, 1, 1, LootFeed.Coins(line.vendor, size)) end
		if (line.ah or 0) > 0 then Add("Auctioneer", true, false, "Worth auctioning" .. Items(line.ahN), 1, 1, 1, LootFeed.Coins(line.ah, size)) end
	end
	local quests = line.quests or {}
	if #quests > 0 then
		y = y + 3
		Line()
		Add(nil, nil, nil, "Quests", 1, 0.82, 0, "")
		for i, quest in ipairs(quests) do
			if i > LootFeed.MAX_QUESTS then
				Add(nil, nil, nil, ("and %d more"):format(#quests - LootFeed.MAX_QUESTS), 0.52, 0.54, 0.57, "")
				break
			end
			if quest.ready then Add("QuestTurnin", true, false, quest.title, 1, 1, 1, "Ready", 1, 0.82, 0)
			else Add("QuestTurnin", true, true, quest.title, 0.62, 0.62, 0.62, quest.progress or "", 0.62, 0.62, 0.62) end
		end
	end
	for i = used + 1, #card.rows do
		local row = card.rows[i]
		row.mark:Hide() row.left:Hide() row.right:Hide()
	end
	line.h = y + 8
	card:SetHeight(line.h)
end
LootFeed.MAX_QUESTS = 5

local function Paint(line)
	if not line.card then return end
	if line.kind == "run" then PaintSummary(line) else PaintFind(line) end
end

--------------------------------------------------------------------------------
-- The stack
--------------------------------------------------------------------------------

local function SetY(card, y)
	local db = Settings()
	card:ClearAllPoints()
	if db and db.grows == "down" then card:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, -y) else card:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, y) end
	card.y = y
end

-- Every plate to its slot, the oldest at the box's growing edge: moved ones glide (out of combat), the new one rises in.
local function Layout(fresh)
	local instant = Instant()
	local y = 0
	for _, line in ipairs(lines) do
		local card = line.card
		local arrive = line.kind == "run" and 0.4 or 0.2
		if line == fresh then
			card:Show()
			if instant then
				SetY(card, y)
				card:SetAlpha(1)
			else
				local to = y
				SetY(card, to - RISE)
				card:SetAlpha(0)
				Motion.Run(card, "move", arrive, 0, function(k)
					SetY(card, to - RISE * (1 - k))
					card:SetAlpha(k)
				end, nil, Motion.EaseOut)
			end
		elseif card.y ~= y then
			local from, to, fromAlpha = card.y or y, y, card:GetAlpha() or 1
			if instant then
				Motion.Stop(card, "move")
				SetY(card, to)
				card:SetAlpha(1)
			else
				Motion.Run(card, "move", 0.2, 0, function(k)
					SetY(card, from + (to - from) * k)
					if fromAlpha < 1 then card:SetAlpha(fromAlpha + (1 - fromAlpha) * k) end
				end, nil, Motion.EaseOut)
			end
		end
		y = y + line.h + GAP
	end
end

local function Release(card)
	Motion.Stop(card, "move")
	Motion.Stop(card, "fade")
	card:Hide()
	card:SetAlpha(1)
	card.busy = false
end

local function Remove(line, instant)
	for i = #lines, 1, -1 do if lines[i] == line then table.remove(lines, i) break end end
	local card = line.card
	line.card = nil
	if not card then return end
	if instant or Instant() then
		Release(card)
	else
		Motion.Stop(card, "move")
		Motion.Run(card, "fade", line.kind == "run" and 0.6 or 0.3, 0, function(k) card:SetAlpha(1 - k) end, function() Release(card) end, function(t) return t * t end)
	end
	Layout(nil)
end

local function ArmExpiry()
	expiryToken = expiryToken + 1
	local token = expiryToken
	local due
	for _, line in ipairs(lines) do if not due or line.expires < due then due = line.expires end end
	if not due then return end
	C_Timer.After(math.max(0.05, due - clock()), Guard(function()
		if token ~= expiryToken then return end
		local now = clock()
		local i = 1
		while i <= #lines do
			if lines[i].expires <= now + 0.05 then Remove(lines[i]) else i = i + 1 end
		end
		ArmExpiry()
	end))
end

local function FreeFind()
	for _, card in ipairs(finds) do if not card.busy then return card end end
	-- All in use (fading ones too): one no line holds gives up now.
	for _, card in ipairs(finds) do
		local used = false
		for _, line in ipairs(lines) do if line.card == card then used = true break end end
		if not used then Release(card) return card end
	end
	return nil
end

local lastSound = 0
local function Sound(name)
	local db = Settings()
	if not (db and db.sound ~= false) or testing then return end
	local kit = type(SOUNDKIT) == "table" and SOUNDKIT[name]
	if type(kit) == "number" and PlaySound then pcall(PlaySound, kit, "Master") end
end

-- One thing to show. entry: a find { key, kind = "find", itemID, n, quality, icon, name, unit, where } - the same key
-- within 5 s adds to its plate - or the run's summary { kind = "run", name, seconds, coins, vendor, vendorN, ah, ahN,
-- quests }.
function LootFeed.Push(entry)
	if not holder then Build() end
	local db = Settings()
	local now = clock()
	if entry.kind == "run" then
		for i = #lines, 1, -1 do if lines[i].kind == "run" then Remove(lines[i], true) end end
		if summary.busy then Release(summary) end
		summary.busy = true
		local line = {}
		for k, v in pairs(entry) do line[k] = v end
		line.card, line.at, line.expires = summary, now, now + (db and db.summaryTime or 30)
		lines[#lines + 1] = line
		Paint(line)
		Layout(line)
		ArmExpiry()
		return line
	end
	local stay = db and db.fadeAfter or 8
	for _, line in ipairs(lines) do
		if line.kind == "find" and line.key == entry.key and now - line.at <= POOL_WINDOW then
			line.n = line.n + (entry.n or 1)
			line.at, line.expires = now, now + stay
			Paint(line)
			ArmExpiry()
			return line
		end
	end
	local count = 0
	for _, line in ipairs(lines) do if line.kind == "find" then count = count + 1 end end
	while count >= MAX_FINDS do
		for _, line in ipairs(lines) do if line.kind == "find" then Remove(line, true) break end end
		count = count - 1
	end
	local card = FreeFind()
	if not card then return nil end
	card.busy = true
	local line = {}
	for k, v in pairs(entry) do line[k] = v end
	line.kind, line.n, line.h = "find", line.n or 1, FIND_H
	line.card, line.at, line.expires = card, now, now + stay
	lines[#lines + 1] = line
	Paint(line)
	Layout(line)
	ArmExpiry()
	return line
end

function LootFeed.Clear()
	for i = #lines, 1, -1 do Remove(lines[i], true) end
end

--------------------------------------------------------------------------------
-- The run: from the door in to the door out
--------------------------------------------------------------------------------

-- { id, name } of the dungeon or raid you are in, or nil.
local function InstanceNow()
	local inside, kind = IsInInstance()
	inside, kind = Plain(inside, "boolean"), Plain(kind, "string")
	if not inside or not (kind == "party" or kind == "raid") then return nil end
	local name, _, _, _, _, _, _, id = GetInstanceInfo()
	return { id = Plain(id, "number") or 0, name = Plain(name, "string") or "Instance" }
end

-- The saved run of this character (SpookieUIDB.lootRun: it lives through a reload inside), or nil.
local function Run()
	local run = SpookieUIDB.lootRun
	if type(run) ~= "table" then return nil end
	local guid = GUID()
	if guid and run.guid ~= guid then return nil end
	return run
end
LootFeed.Run = Run

-- The run's quests: the dungeon's quests in your log (Modules/Guide's data), the ready ones first.
-- { { title, ready, progress } }.
function LootFeed.RunQuests(instanceID)
	local out = {}
	local G = ns.DungeonGuide
	if not (G and G.All and G.Quests and G.State and G.Title and G.QuestID and instanceID) then return out end
	local dungeon
	for _, d in ipairs(G.All()) do if d.map == instanceID then dungeon = d break end end
	if not dungeon then return out end
	local later = {}
	for _, entry in ipairs(G.Quests(dungeon) or {}) do
		local state = G.State(entry.key)
		if state == "turnin" then
			out[#out + 1] = { title = G.Title(entry.key), ready = true }
		elseif state == "active" then
			local progress
			local id = G.QuestID(entry.key)
			local objectives = type(id) == "number" and Call(C_QuestLog.GetQuestObjectives, id)
			for _, objective in ipairs(type(objectives) == "table" and objectives or {}) do
				local have, need = Plain(objective.numFulfilled, "number"), Plain(objective.numRequired, "number")
				if Plain(objective.finished, "boolean") == false and have and need and need > 0 then
					progress = ("%d/%d"):format(have, need)
					break
				end
			end
			later[#later + 1] = { title = G.Title(entry.key), ready = false, progress = progress }
		end
	end
	for _, quest in ipairs(later) do out[#out + 1] = quest end
	return out
end

-- The run's quests as one string (title, ready, progress), to tell whether any moved during the run.
local function QuestMark(quests)
	local parts = {}
	for i, quest in ipairs(quests) do
		parts[i] = ("%s:%s:%s"):format(tostring(quest.title), quest.ready and "r" or "", tostring(quest.progress or ""))
	end
	return table.concat(parts, "|")
end
LootFeed.QuestMark = QuestMark

-- The summary of a run that ended; nothing for one that gave nothing and moved no quest (the user 2026-12-07, report
-- 205342: "..." - Blackrock Spire's quests in the log showed a
-- summary of a run of under a minute). A run saved before its quests were marked (questMark nil): the old rule.
function LootFeed.ShowRun(run)
	local db = Settings()
	if not (db and db.enabled and db.summary ~= false) or not run then return nil end
	local quests = LootFeed.RunQuests(run.id)
	local total = (run.coins or 0) + (run.vendor or 0) + (run.ah or 0)
	if total <= 0 and (#quests == 0 or run.questMark == QuestMark(quests)) then return nil end
	local line = LootFeed.Push({ kind = "run", name = run.name, seconds = (run.left or Now()) - (run.start or Now()),
		coins = run.coins, vendor = run.vendor, vendorN = run.vendorN, ah = run.ah, ahN = run.ahN, quests = quests })
	Sound("UI_RAID_LOOT_TOAST_LESSER_ITEM_WON")
	return line
end

-- A world entered: a run starts, goes on (back inside within RESUME seconds) or ends.
function LootFeed.CheckRun(initialLogin)
	local db = Settings()
	local now = InstanceNow()
	local run = Run()
	if not (db and db.enabled and db.summary ~= false) then
		SpookieUIDB.lootRun = nil
		return
	end
	if now then
		if run and run.id == now.id and (not run.left or Now() - run.left <= RESUME) then
			run.left = nil
			for i = #lines, 1, -1 do if lines[i].kind == "run" then Remove(lines[i]) end end
		else
			SpookieUIDB.lootRun = { guid = GUID(), id = now.id, name = now.name, start = Now(), coins = 0, vendor = 0, vendorN = 0, ah = 0, ahN = 0,
				questMark = QuestMark(LootFeed.RunQuests(now.id)) }
		end
	elseif run then
		if run.left then
			if Now() - run.left > RESUME then SpookieUIDB.lootRun = nil end
		elseif initialLogin then
			SpookieUIDB.lootRun = nil -- logged out inside, back outside: that run's moment has passed
		else
			run.left = Now()
			C_Timer.After(RUN_DELAY, Guard(function()
				local still = Run()
				if still == run and run.left then LootFeed.ShowRun(run) end
			end))
		end
	end
end

--------------------------------------------------------------------------------
-- Sources
--------------------------------------------------------------------------------

local counts, spare = {}, {} -- itemID -> count in the bags and worn (two tables, swapped)
local itemInfo = {} -- itemID -> { quality, icon, name }
local primed = false
-- Until then (GetTime) a bag pass only sets the starting point again: at login the bags are not all read when
-- PLAYER_ENTERING_WORLD primes, and the first full pass after it counted everything carried as loot (report 2026-10-10).
LootFeed.SETTLE = 5 -- seconds (the harness sets 0 for its timing tests)
local settleUntil = 0
local lastMoney

local function Shows(name)
	local frame = rawget(_G, name)
	if type(frame) ~= "table" or not frame.IsShown then return false end
	local ok, shown = pcall(frame.IsShown, frame)
	return ok and shown == true
end

-- A window where items and money change hands without being loot.
function LootFeed.Suppressed()
	-- (the profession window too: what you craft is not loot - the user 2026-12-08, report 035910: "...")
	return Shows("BankFrame") or Shows("MailFrame") or Shows("MerchantFrame") or Shows("TradeFrame") or Shows("AuctionHouseFrame") or Shows("GuildBankFrame")
		or Shows("ProfessionsFrame")
end

-- Handed over, not looted. The game has its own line in CHAT_MSG_LOOT for an item that is no loot: "You receive item:
-- [item]x5." (LOOT_ITEM_PUSHED_SELF / _MULTIPLE - the mailbox, a quest's reward, a trade, a vendor) and "You create:
-- [item]." (LOOT_ITEM_CREATED_SELF / _MULTIPLE); loot says "You receive loot:". Such an item is no find and no part of
-- a run, whatever window is open (the user 2026-12-09, report 174827: "..." - five of nine cards taken with Open All stood as finds with the Inbox on screen; the report's trail has
-- each of them as "You receive item:"). The line and the bags come in either order: a line first is kept HANDED_KEEP s
-- for its bag gain; a bag gain first waits LootFeed.HOLD s for its line before it is shown. A line the game hides
-- (secret) says nothing: its gain counts as before.
LootFeed.HOLD = 0.3 -- seconds (the harness sets 0: a gain is shown at once)
local HANDED_KEEP = 3
local HANDED_LINES = { LOOT_ITEM_CREATED_SELF = "You create: ", LOOT_ITEM_PUSHED_SELF = "You receive item: " }
local handed = {}  -- itemID -> { n, at }: said by a line, not yet seen in the bags
local waiting = {} -- { id, n, at }: bag gains waiting for their line, oldest first
local holdArmed = false

-- What the loot box did last (SpookieUIDB.lootTrace, the newest last, TRACE_KEEP lines): each find shown with the
-- windows open then, each gain a line took back and in which order they came. A report carries it, so a plate that
-- should not have stood says why.
local TRACE_KEEP = 40
local TRACE_WINDOWS = { "MailFrame", "MerchantFrame", "BankFrame", "TradeFrame", "AuctionHouseFrame", "GuildBankFrame", "ProfessionsFrame" }
local function Note(what, itemID, n, how)
	local store = rawget(_G, "SpookieUIDB")
	if type(store) ~= "table" then return end
	if type(store.lootTrace) ~= "table" then store.lootTrace = {} end
	local trace = store.lootTrace
	trace[#trace + 1] = ("%s %s %s x%s %s"):format(date("%H:%M:%S"), what, tostring(itemID), tostring(n), how or "")
	while #trace > TRACE_KEEP do table.remove(trace, 1) end
end

local function LineHead(fmt)
	if type(fmt) ~= "string" then return nil end
	local head = fmt:match("^(.-)%%s")
	return head and head ~= "" and head or nil
end
function LootFeed.OnLootLine(text)
	if issecret(text) or type(text) ~= "string" then return end
	local ours = false
	for global, fallback in pairs(HANDED_LINES) do
		local head = LineHead(rawget(_G, global)) or fallback
		if text:sub(1, #head) == head then ours = true break end
	end
	if not ours then return end
	local id = tonumber(text:match("item:(%d+)"))
	if not id then return end
	local n = tonumber(text:match("|h|rx(%d+)") or text:match("%]x(%d+)") or "") or 1
	-- The bags came first: taken off the gains that wait.
	for i = #waiting, 1, -1 do
		local gain = waiting[i]
		if n > 0 and gain.id == id then
			local take = math.min(n, gain.n)
			gain.n, n = gain.n - take, n - take
			Note("handed", id, take, "bags first")
			if gain.n <= 0 then table.remove(waiting, i) end
		end
	end
	if n <= 0 then return end
	local now = clock()
	local said = handed[id]
	if said and now - said.at <= HANDED_KEEP then said.n, said.at = said.n + n, now
	else handed[id] = { n = n, at = now } end
end

-- How many of a bag gain a line already spoke for.
local function TakeHanded(itemID, gain)
	local said = handed[itemID]
	if not said then return 0 end
	if clock() - said.at > HANDED_KEEP then handed[itemID] = nil return 0 end
	local take = math.min(gain, said.n)
	said.n = said.n - take
	if said.n <= 0 then handed[itemID] = nil end
	Note("handed", itemID, take, "line first")
	return take
end

local function NameFromLink(link)
	if issecret(link) or type(link) ~= "string" then return nil end
	return link:match("|h%[(.-)%]|h")
end

local readInto -- the table ReadBags fills (ReadSlot is built once, not a closure per pass)
local BAGS_WITH_REAGENT = { reagent = true } -- the reagent bag counts (rulebook: bag 5)
local function ReadSlot(_, _, info)
	local id, stack = info.itemID, info.stackCount
	if type(id) == "number" and not issecret(id) and type(stack) == "number" and not issecret(stack) then
		readInto[id] = (readInto[id] or 0) + stack
		if not itemInfo[id] then
			itemInfo[id] = { quality = not issecret(info.quality) and info.quality or nil, icon = not issecret(info.iconFileID) and info.iconFileID or nil, name = NameFromLink(info.hyperlink) }
		end
	end
end

local function ReadBags(into)
	readInto = into
	for k in pairs(into) do into[k] = nil end
	-- Worn items count too: equipping one from the bags is not loot.
	for slot = 1, 19 do
		local id = GetInventoryItemID("player", slot)
		if type(id) == "number" and not issecret(id) then into[id] = (into[id] or 0) + 1 end
	end
	-- The shared snapshot (UI/Bags.lua, audit 2026-10-08 H3): only the bags BAG_UPDATE named are read again.
	ns.Bags.Each(ReadSlot, BAGS_WITH_REAGENT)
	readInto = nil
end

-- n of an item came into the bags: the run counts it, and it is shown when it is a find.
local function AddItem(itemID, n)
	local info = itemInfo[itemID] or {}
	local quality = info.quality
	if quality == nil then quality = select(3, C_Item.GetItemInfo(itemID)) end
	if issecret(quality) then quality = nil end
	local unit, where = LootFeed.Worth(itemID)
	local run = Run()
	if run and not run.left and unit then
		if where == "ah" then run.ah, run.ahN = (run.ah or 0) + unit * n, (run.ahN or 0) + n
		else run.vendor, run.vendorN = (run.vendor or 0) + unit * n, (run.vendorN or 0) + n end
	end
	if not (db and db.finds ~= false) then return end
	local worth = unit and unit * n or 0
	local find = worth >= (db.threshold or 10000) or (db.rare ~= false and type(quality) == "number" and quality >= RARE)
	-- More of an item whose plate still stands (the same 5 s) adds to it, however little this handful is worth.
	if not find then
		local now = clock()
		for _, line in ipairs(lines) do
			if line.kind == "find" and line.key == "i" .. itemID and now - line.at <= POOL_WINDOW then find = true break end
		end
	end
	if not find then return end
	local name = info.name or C_Item.GetItemInfo(itemID)
	if issecret(name) then name = nil end
	LootFeed.Push({ key = "i" .. itemID, kind = "find", itemID = itemID, n = n, quality = quality, icon = info.icon or C_Item.GetItemIconByID(itemID), name = name, unit = unit, where = where })
	local open
	for _, window in ipairs(TRACE_WINDOWS) do
		if Shows(window) then open = (open and open .. "," or "") .. window end
	end
	Note("find", itemID, n, "open=" .. (open or "-"))
	local now = clock()
	if now - lastSound >= 1 then
		lastSound = now
		Sound("LOOT_WINDOW_COIN_SOUND")
	end
end

-- The gains that waited HOLD s with no line taking them back: loot.
local ArmHold
local function FlushWaiting()
	holdArmed = false
	local now, hold = clock(), LootFeed.HOLD or 0
	local i = 1
	while i <= #waiting do
		local gain = waiting[i]
		if now - gain.at >= hold - 0.01 then
			table.remove(waiting, i)
			AddItem(gain.id, gain.n)
		else
			i = i + 1
		end
	end
	if #waiting > 0 then ArmHold(math.max(0.05, hold - (now - waiting[1].at))) end
end
ArmHold = function(after)
	if holdArmed then return end
	holdArmed = true
	C_Timer.After(after, Guard(FlushWaiting))
end
LootFeed.Waiting = function() return #waiting end

-- n of an item came into the bags with no line before it: shown at once without a hold, else after its wait.
local function Gain(itemID, n)
	local hold = LootFeed.HOLD or 0
	if hold <= 0 then AddItem(itemID, n) return end
	waiting[#waiting + 1] = { id = itemID, n = n, at = clock() }
	ArmHold(hold)
end

local function OnBags()
	ReadBags(spare)
	counts, spare = spare, counts
	if not primed then primed = true return end
	if GetTime() < settleUntil then return end
	if not db or LootFeed.Suppressed() then return end
	for id, n in pairs(counts) do
		local gain = n - (spare[id] or 0)
		if gain > 0 then gain = gain - TakeHanded(id, gain) end
		if gain > 0 then Gain(id, gain) end
	end
end

local function OnMoney()
	local money = GetMoney()
	if issecret(money) or type(money) ~= "number" then return end
	local delta = lastMoney and money - lastMoney or 0
	lastMoney = money
	local run = Run()
	if delta > 0 and run and not run.left and not LootFeed.Suppressed() then run.coins = (run.coins or 0) + delta end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "PLAYER_EQUIPMENT_CHANGED" then
		-- 0.99.422 (the user 2026-12-06, report 085123: "..."): the worn slots are read live,
		-- the bags from the shared snapshot - which marks its bags only at their BAG_UPDATE, after this event. The item
		-- put on stood in the old bag read and in the worn read at once: a gain of one, shown as a find. Every bag is
		-- read again here, so a swap nets zero.
		ns.Bags.MarkAll()
		OnBags()
	elseif event == "BAG_UPDATE_DELAYED" then OnBags()
	elseif event == "CHAT_MSG_LOOT" then LootFeed.OnLootLine((...))
	elseif event == "PLAYER_MONEY" then OnMoney()
	elseif event == "PLAYER_ENTERING_WORLD" then
		local initialLogin = ...
		LootFeed.Prime()
		LootFeed.CheckRun(initialLogin == true)
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- Nothing moves in combat: running arrivals and moves land now.
		for _, line in ipairs(lines) do
			Motion.Stop(line.card, "move")
			line.card:SetAlpha(1)
		end
		Layout(nil)
	end
end))
LootFeed.HandlerForTest = function() return events:GetScript("OnEvent") end

-- Starting points for the deltas: what the bags and the money are now (nothing shown for them).
function LootFeed.Prime()
	ReadBags(counts)
	primed = true
	settleUntil = GetTime() + (LootFeed.SETTLE or 5)
	local money = GetMoney()
	lastMoney = (type(money) == "number" and not issecret(money)) and money or nil
end

local function Wanted()
	local on = db and db.enabled
	local want = { PLAYER_ENTERING_WORLD = on, PLAYER_REGEN_DISABLED = on }
	if on then
		local items = db.finds ~= false or db.summary ~= false
		want.BAG_UPDATE_DELAYED = items
		want.CHAT_MSG_LOOT = db.finds ~= false
		want.PLAYER_EQUIPMENT_CHANGED = items
		want.PLAYER_MONEY = db.summary ~= false
	end
	return want
end

local ALL_EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_MONEY", "CHAT_MSG_LOOT" }

-- BAG_UPDATE_DELAYED comes through the shared snapshot (UI/Bags.lua) once it has marked the changed bags, so the read
-- below never sees the bags as they were; the flag stands for the registration.
local bagsWanted = false
ns.Bags.OnDelayed(Guard(function() if bagsWanted then OnBags() end end))

local function Register()
	local want = Wanted()
	bagsWanted = want.BAG_UPDATE_DELAYED and true or false
	for _, event in ipairs(ALL_EVENTS) do
		if event == "BAG_UPDATE_DELAYED" then
			if events:IsEventRegistered(event) then events:UnregisterEvent(event) end
		elseif want[event] then
			if not events:IsEventRegistered(event) then events:RegisterEvent(event) end
		elseif events:IsEventRegistered(event) then
			events:UnregisterEvent(event)
		end
	end
end
LootFeed.Registered = function(event)
	if event == "BAG_UPDATE_DELAYED" then return bagsWanted end
	return events:IsEventRegistered(event)
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	Build()
	local wasOn = holder.on
	holder.on = settings.enabled and true or false
	Register()
	if holder.on and not wasOn then
		LootFeed.Prime()
		LootFeed.CheckRun(false)
	end
	Place()
	if mover then mover:SetShown(unlocked and true or false) end
	holder:SetShown(holder.on or testing or unlocked)
	for _, line in ipairs(lines) do Paint(line) end
	-- (the growing edge may have changed: every plate is anchored again. false, not nil: the slot is asked for by value)
	for _, line in ipairs(lines) do line.card.y = false end
	Layout(nil)
	if not holder.on and not testing then LootFeed.Clear() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Loot feed",
	defaults = {
		enabled = true,
		finds = true, threshold = 10000, rare = true,
		summary = true, summaryTime = 30,
		grows = "up", fadeAfter = 8, sound = true,
		font = Style.GAME_FONT, fontSize = 12, fontOutline = "none",
		point = false,
	},
	neutral = {
		enabled = false, finds = false, summary = false, sound = false,
	},
	-- Lazy start (Core.lua def.Start): the box is built the first time it is on (or test mode or Move shows it), never
	-- while it stays off.
	Start = function(settings)
		db = settings
		Build()
	end,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

-- What the self-test, Test mode and Move show: two finds and a run's summary.
LootFeed.SAMPLES = {
	{ key = "i9776", kind = "find", itemID = 9776, n = 1, quality = 2, icon = 134586, name = "Ridgeback Pants of the Monkey", unit = 18200, where = "vendor" },
	{ key = "i7971", kind = "find", itemID = 7971, n = 3, quality = 2, icon = "Interface\\Icons\\INV_Misc_Gem_Pearl_01", name = "Black Pearl", unit = 45000, where = "ah" },
	{ kind = "run", name = "Scarlet Monastery", seconds = 23 * 60, coins = 21400, vendor = 46000, vendorN = 31, ah = 90500, ahN = 6,
		quests = { { title = "Hearts of Zeal", ready = true }, { title = "Into The Scarlet Monastery", ready = false, progress = "1/4" } } },
}

-- Pushes every sample (the box shows even while off, until Stop).
function LootFeed.Test()
	testing = true
	Build()
	holder:Show()
	for _, sample in ipairs(LootFeed.SAMPLES) do LootFeed.Push(sample) end
end

function LootFeed.StopTest()
	testing = false
	LootFeed.Clear()
	if holder and not (db and db.enabled) and not unlocked then holder:Hide() end
end

-- Shown (the test contract, plan 2026-10-19 Task 7): the box with its samples on screen for the test.
ns.modules[MODULE_ID].test = { Start = function() LootFeed.Test() end, Stop = function() LootFeed.StopTest() end,
	Shown = function() return (testing and holder ~= nil and holder:IsShown()) and true or false end }

-- The one move mode (UI/MoveMode.lua): the box with its samples when it has nothing, saved as its right edge and
-- growing edge (db.point).
local moveSamples = false
ns.MoveMode.Register("lootFeed", {
	quick = { "grows", { key = "fontSize", label = "Text size" } }, size = "fontSize",
	label = "Loot feed", module = MODULE_ID, keys = { "point" }, default = { DEFAULT_X - WIDTH / 2, DEFAULT_Y + 80 },
	frame = function() if db then Build() end return holder end,
	sample = function(on)
		if on then
			Build()
			holder:Show()
			if #lines == 0 and not testing then
				moveSamples = true
				local was = testing
				testing = true -- (no sound for a sample)
				for _, sample in ipairs(LootFeed.SAMPLES) do LootFeed.Push(sample) end
				testing = was
			end
		else
			if moveSamples and not testing then LootFeed.Clear() end
			moveSamples = false
			if db then Refresh(db) end
		end
	end,
	save = function()
		SavePoint()
		Place()
	end,
})

local function ModuleOn(settings) return settings.enabled and true or false end
local THRESHOLDS = {
	{ value = 1000, label = "10 silver" }, { value = 5000, label = "50 silver" }, { value = 10000, label = "1 gold" },
	{ value = 20000, label = "2 gold" }, { value = 50000, label = "5 gold" }, { value = 100000, label = "10 gold" },
	{ value = 250000, label = "25 gold" }, { value = 500000, label = "50 gold" }, { value = 1000000, label = "100 gold" },
}

ns.modules[MODULE_ID].page = {
	search = "loot feed find item worth value gold auction vendor price instance dungeon raid run summary earned made",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = ModuleOn,
			tip = "Drag the box where you want it; Lock keeps it there.", moveMode = true,
			onClick = function()
				unlocked = not unlocked
				if db then Refresh(db) end
			end },
	},
	footer = "Move places the box  \194\183  Right-click a row for its default",
	sections = {
		{ title = "Finds", rows = { { "finds" }, { "rare" }, { "fadeAfter" } }, options = {
			{ key = "finds", label = "Show from", type = "check", enabledIf = ModuleOn,
				tip = "An item that comes into your bags worth at least this much shows in the box: what it fetches and where, the higher of the Auction House and a vendor.",
				with = {
					{ key = "threshold", label = "", type = "select", width = 110, choices = THRESHOLDS, dependsOn = "finds", enabledIf = ModuleOn },
				} },
			{ key = "rare", label = "Rare and better always", type = "check", dependsOn = "finds", enabledIf = ModuleOn, tip = "A Rare, Epic or better item shows whatever it is worth." },
			{ key = "fadeAfter", label = "Stays", type = "slider", min = 3, max = 20, step = 1, unit = " s", dependsOn = "finds", enabledIf = ModuleOn, tip = "Seconds a find stays." },
		} },
		{ title = "Run summary", rows = { { "summary" }, { "summaryTime" } }, options = {
			{ key = "summary", label = "When you leave an instance", type = "check", enabledIf = ModuleOn,
				tip = "What the run made you: coins, what to sell to a vendor, what is worth auctioning, and the dungeon's quests in your log." },
			{ key = "summaryTime", label = "Stays", type = "slider", min = 10, max = 60, step = 5, unit = " s", dependsOn = "summary", enabledIf = ModuleOn, tip = "Seconds the summary stays." },
		} },
		{ title = "Look", side = true, rows = { { "grows" }, { "sound" } }, options = {
			{ key = "grows", label = "Grows", type = "choice", enabledIf = ModuleOn,
				choices = { { value = "up", label = "Up" }, { value = "down", label = "Down" } },
				tip = "Up: the first at the box's bottom, the next over it. Down: from its top, for a box placed high on the screen." },
			{ key = "sound", label = "Sound", type = "check", enabledIf = ModuleOn, tip = "A coin for a find, a chime for the summary." },
		} },
		{ title = "Font", rows = { { "font" } }, options = {
			{ key = "font", label = "Font", type = "select", width = 120, enabledIf = ModuleOn,
				choices = function() return ns.XPBar and ns.XPBar.GameFonts() or Style.GetFonts() end,
				tip = "Font, size and outline of the box's text.",
				with = {
					{ key = "fontSize", label = "", type = "slider", min = 10, max = 16, step = 1, enabledIf = ModuleOn },
					{ key = "fontOutline", label = "", type = "choice", enabledIf = ModuleOn,
						choices = { { value = "none", label = "None" }, { value = "thin", label = "Outline" } } },
				} },
		} },
	},
}

--------------------------------------------------------------------------------
-- For the harness and the self-test
--------------------------------------------------------------------------------

function LootFeed.Frame() return holder end
function LootFeed.Lines() return lines end
function LootFeed.Rows()
	local out = {}
	for _, line in ipairs(lines) do out[#out + 1] = line.card end
	return out
end
function LootFeed.Pool() return finds end
function LootFeed.Summary() return summary end
function LootFeed.Counts() return counts end
