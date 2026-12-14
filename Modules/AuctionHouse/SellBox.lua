-- Price arrows on Blizzard's own Sell page (reports 20261210-033219 and -041418: "...", "the buttons should be under and over these boxes, so it updates the Blizzard box
-- text"). 0.99.468 had a box of its own under Create Auction; it lay over that button whenever the page showed a
-- Quantity row, and the player wanted Blizzard's price itself to change.
--   * An arrow over and under each of Blizzard's three price boxes (gold, silver, copper), anchored to the boxes
--     themselves, so they follow the page's layout: a click moves Blizzard's price by one (ten with Shift).
--   * An item put in the slot starts one copper under the lowest listing that is not yours (your own cheapest matched
--     while it is the cheapest alone: nobody undercuts themselves - a tie with somebody else is undercut, 0.99.505),
--     and follows the list while the price is not touched. A
--     price typed by hand, or moved with the arrows, is left alone.
--   * One muted line under Create Auction says which.
-- Writing the price: Blizzard's PriceInput:SetAmount, the method its own page calls. What that write touches was read
-- through (Blizzard_AuctionHouseSellFrame.lua, Blizzard_AuctionHouseItemSellFrame.lua, MoneyInputFrame.lua): the amount
-- lives in the three edit boxes (widget state, not a Lua field); the change callback, run from our call, writes the
-- Deposit and Total Price displays, the button's tooltip and its enabled state. Create Auction then reads the slot's
-- item, the duration, the quantity and the boxes' numbers - none of what our call wrote. The buy page's refusals
-- (0.99.321) came from fields its Buy button did read. This is read from the source, not seen in the game: so each
-- press of Create Auction after a write is watched - an answer from the game within POST_WAIT s or none - and after
-- two presses in a row without one the arrows turn themselves off until /reload (the trace says so: sellBoxTrace).
-- The price logic (SB.Base, SB.Price) also serves the Trader tab.

local _, ns = ...

local A = ns.Auction
local SB = {}
ns.AuctionSellBox = SB

local Guard = ns.Guard("auction sell box")
local Plain = ns.Plain

local REFRESH = 0.3   -- seconds between two looks at Blizzard's page while it shows
local POST_WAIT = 4   -- an answer to Create Auction comes within this, or the press did nothing
local TRACE_KEEP = 30
local STEPS = { GoldBox = 10000, SilverBox = 100, CopperBox = 1 }
local ANSWERS = { "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_MULTISELL_START", "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR" }

local holder          -- our frame on the Auction House window: the arrows and the line
local shownItem       -- the slot's item the state below belongs to
local auto = true     -- the price follows the list (false: typed or moved by hand)
local lastWritten     -- the amount we wrote last for this item
local pressed         -- GetTime() of a Create Auction press after a write, until the game answers
local silent = 0      -- such presses in a row without an answer
local off = false     -- the arrows turned themselves off (until /reload)

local function Note(text)
	local store = A.Store()
	if type(store.sellBoxTrace) ~= "table" then store.sellBoxTrace = {} end
	local trace = store.sellBoxTrace
	trace[#trace + 1] = date("%H:%M:%S") .. " " .. text
	while #trace > TRACE_KEEP do table.remove(trace, 1) end
end

-- What the listings say: the price to start from and why.
--   rows: { { unit, own } }; returns base (copper or nil), mine (true: your own cheapest is the base, matched), other
--   (the lowest listing that is not yours)
--   (0.99.505, report 20261212-145438, "...": somebody else stood at the very price of
--   his own cheapest - "Tied" - and the next post matched that price too.) Your own is matched only while it is the
--   cheapest ALONE; with somebody else at the same price the base is theirs, and the post goes a copper under both.
function SB.Base(rows)
	local other, own
	for _, row in ipairs(rows or {}) do
		local unit = Plain(row.unit, "number")
		if unit and unit > 0 then
			if row.own then
				if not own or unit < own then own = unit end
			elseif not other or unit < other then
				other = unit
			end
		end
	end
	if own and (not other or own < other) then return own, true, other end
	return other, false, other
end

-- The price to post at: one copper under somebody else's lowest, your own lowest matched, moved by `moved` copper.
function SB.Price(base, mine, moved)
	if not base then return nil end
	local price = base + (moved or (mine and 0 or -1))
	return math.max(1, math.floor(price))
end

-- Blizzard's item sell page, its price input and the three boxes; nil while the page is not there.
local function Page()
	local frame = AuctionHouseFrame and AuctionHouseFrame.ItemSellFrame
	if not (type(frame) == "table" and type(frame.IsShown) == "function" and frame:IsShown()) then return nil end
	local input = type(frame.PriceInput) == "table" and frame.PriceInput or nil
	local money = input and type(input.MoneyInputFrame) == "table" and input.MoneyInputFrame or nil
	if not (money and type(input.SetAmount) == "function" and type(input.GetAmount) == "function") then return nil end
	return frame, input, money
end

local function SlotItem(frame)
	if type(frame.GetItem) ~= "function" then return nil end
	local ok, location = pcall(frame.GetItem, frame)
	if not ok or type(location) ~= "table" then return nil end
	local okE, exists = pcall(C_Item.DoesItemExist, location)
	if not (okE and exists) then return nil end
	return location
end

local function Rows(location)
	local AH = C_AuctionHouse
	local ok, key = pcall(AH.GetItemKeyFromItem, location)
	if not ok or type(key) ~= "table" then return nil end
	local rows = {}
	for i = 1, Plain(ns.Call(AH.GetNumItemSearchResults, key), "number") or 0 do
		local info = ns.Call(AH.GetItemSearchResultInfo, key, i)
		if type(info) == "table" then
			rows[#rows + 1] = { unit = Plain(info.buyoutAmount, "number"), own = Plain(info.containsOwnerItem, "boolean") or false }
		end
	end
	return rows
end

local function Write(input, amount, why)
	local before = Plain(ns.Call(input.GetAmount, input), "number")
	input:SetAmount(amount)
	lastWritten = amount
	Note(("write %s -> %d (%s)"):format(tostring(before), amount, why))
end

-- One look at the page: the arrows on their boxes, the price following the list, the line under Create Auction.
local function Paint()
	if not holder then return end
	local frame, input, money = Page()
	local location = frame and SlotItem(frame)
	local show = location ~= nil and not off
	for _, arrow in ipairs(holder.arrows) do
		local box = money and money[arrow.box]
		local shown = show and type(box) == "table" and box:IsShown()
		arrow:SetShown(shown and true or false)
		if shown and arrow.on ~= box then
			arrow.on = box
			arrow:ClearAllPoints()
			if arrow.up then arrow:SetPoint("BOTTOM", box, "TOP", 0, 0) else arrow:SetPoint("TOP", box, "BOTTOM", 0, 0) end
		end
	end
	if frame and type(frame.PostButton) == "table" and holder.lineOn ~= frame.PostButton then
		holder.lineOn = frame.PostButton
		holder.line:ClearAllPoints()
		holder.line:SetPoint("TOP", frame.PostButton, "BOTTOM", 0, -6)
	end
	if not location then
		holder.line:SetText("")
		shownItem = nil
		return
	end
	local id = Plain(ns.Call(C_Item.GetItemGUID, location), "string") or Plain(ns.Call(C_Item.GetItemID, location), "number")
	if id ~= shownItem then shownItem, auto, lastWritten = id, true, nil end
	if off then
		holder.line:SetText("Price arrows are off until /reload: Create Auction did not answer after them")
		return
	end
	-- a press of Create Auction the game never answered
	if pressed and GetTime() - pressed > POST_WAIT then
		pressed, silent = nil, silent + 1
		Note("Create Auction: no answer in " .. POST_WAIT .. " s (" .. silent .. " in a row)")
		if silent >= 2 then
			off = true
			ns.Print("Create Auction did nothing twice after SpookieUI set the price: the price arrows are off until /reload. Please send a report.")
			return
		end
	end
	local rows = Rows(location)
	local base, mine, other = SB.Base(rows)
	local current = Plain(ns.Call(input.GetAmount, input), "number") or 0
	local default = SB.Price(base, mine)
	if auto and default and current ~= default then
		-- Blizzard's own price (the lowest listing) or ours from a moment ago: follow the list. Anything else was typed.
		if current == lastWritten or current == base or current == other or current == 0 then
			Write(input, default, mine and "matched your own" or "one copper under")
			current = default
		else
			auto = false
		end
	end
	local text
	if not default then text = "Nobody else lists it"
	elseif current == default then text = mine and "Yours is the cheapest: matched" or ("One copper under the lowest, " .. ns.Money(other))
	elseif other then
		local apart = current - other
		text = apart == 0 and ("The same as the lowest, " .. ns.Money(other))
			or ("%s %s the lowest, %s"):format(ns.Money(math.abs(apart)), apart < 0 and "under" or "over", ns.Money(other))
	else text = "" end
	holder.line:SetText(text)
end
SB.Paint = Paint

-- An arrow's click: Blizzard's price one step up or down (ten with Shift), never under a copper.
local function Move(copper)
	local frame, input = Page()
	if not (frame and SlotItem(frame)) or off then return end
	local current = Plain(ns.Call(input.GetAmount, input), "number") or 0
	local amount = math.max(1, current + copper * (IsShiftKeyDown() and 10 or 1))
	if amount == current then return end
	auto = false
	Write(input, amount, "arrow")
	Paint()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if pressed and event ~= "ITEM_SEARCH_RESULTS_UPDATED" then
		pressed, silent = nil, 0
		Note("Create Auction answered: " .. event)
	end
	Paint()
end))

local function Arrow(box, up)
	local b = CreateFrame("Button", nil, holder)
	b:SetSize(16, 16)
	b.box, b.up = box, up
	local name = up and "Up" or "Down"
	b:SetNormalTexture("Interface\\Buttons\\Arrow-" .. name .. "-Up")
	b:SetPushedTexture("Interface\\Buttons\\Arrow-" .. name .. "-Down")
	b:SetDisabledTexture("Interface\\Buttons\\Arrow-" .. name .. "-Disabled")
	b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	b:SetScript("OnClick", Guard(function() Move(STEPS[box] * (up and 1 or -1)) end))
	b:Hide()
	return b
end

local postHooked
local function Build()
	holder = CreateFrame("Frame", nil, AuctionHouseFrame)
	holder:SetSize(1, 1)
	holder:SetPoint("TOPLEFT")
	holder:SetFrameLevel((AuctionHouseFrame:GetFrameLevel() or 1) + 20)
	holder.arrows = {}
	for _, box in ipairs({ "GoldBox", "SilverBox", "CopperBox" }) do
		holder.arrows[#holder.arrows + 1] = Arrow(box, true)
		holder.arrows[#holder.arrows + 1] = Arrow(box, false)
	end
	holder.line = holder:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	holder.line:SetWidth(320)
	holder.line:SetJustifyH("CENTER")
	local waited = 0
	holder:SetScript("OnUpdate", Guard(function(_, elapsed)
		waited = waited + elapsed
		if waited < REFRESH then return end
		waited = 0
		Paint()
	end))
	holder:SetScript("OnShow", function()
		for _, name in ipairs(ANSWERS) do if C_EventUtils.IsEventValid(name) then events:RegisterEvent(name) end end
		if C_EventUtils.IsEventValid("ITEM_SEARCH_RESULTS_UPDATED") then events:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED") end
		-- Create Auction pressed after we wrote the price: the game must answer (see the file's head). Hooked once;
		-- Blizzard's own handler has run by then.
		local frame = AuctionHouseFrame.ItemSellFrame
		local button = type(frame) == "table" and frame.PostButton
		if not postHooked and type(button) == "table" and button.HookScript then
			postHooked = true
			button:HookScript("OnClick", Guard(function()
				if lastWritten and not off then
					pressed = GetTime()
					Note("Create Auction pressed at " .. tostring(lastWritten))
				end
			end))
		end
		Paint()
	end)
	holder:SetScript("OnHide", function()
		events:UnregisterAllEvents()
		pressed = nil
	end)
	holder:Hide()
	-- With the item sell page (Tabs.lua follows what Blizzard's window shows).
	ns.AuctionTabs.OnDisplayMode(Guard(function(self)
		local modes = AuctionHouseFrameDisplayMode
		local on = A.db and A.db.sellTab and type(modes) == "table" and self.displayMode == modes.ItemSell
		holder:SetShown(on and true or false)
	end))
end

-- With the module's other parts, at every settings change (AuctionHouse.lua ApplyTabs).
A.tabApply[#A.tabApply + 1] = function()
	local on = A.db and A.db.sellTab and true or false
	if on and AuctionHouseFrame and not holder then
		ns.AuctionTabs.Hook()
		Build()
	end
	if holder and not on then holder:Hide() end
end
