-- Deals v2, the other half (docs/mockups/ah-deals-v2.html, "done" state): what Deals bought is remembered per
-- character (Store().dealsBought: itemID -> units), and the merchant window gets a "Sell deals" button left of its
-- filter dropdown (Blizzard_UIPanels_Game/Mainline/MerchantFrame.xml: FilterDropdown at TOPRIGHT -11,-30) that sells
-- exactly those items.
-- Facts: C_Container.UseContainerItem at an open merchant sells the slot; it has no restriction flag in
-- ContainerDocumentation.lua and QoL/Merchant.lua already sells junk with it from timers. [SRC, live test pending] So
-- one click sells every tracked stack, one every STEP s (the server drops a burst; Merchant.lua's pace). If the stacks
-- sold from the timer stay in the bags while the one sold by the click went, the client wants a click per sale after
-- all: the button turns into "Sell next" and sells one stack per click. Never in combat.
-- Only stacks that fit inside what Deals bought are sold (a stack that merged with copies you had before is left).
local _, ns = ...

local Guard = ns.Guard("auction")
local V = {}
ns.AuctionDealsVendor = V

local STEP, VERIFY = 0.2, 0.6
local ALL_BAGS = { reagent = true }
local button, selling, manual

-- Kept per character under ns.CharacterKey ("Name Surname-Realm"); before 2026-11-20 under the first name alone, so two
-- characters with one first name shared it (audit 2026-11-20 H3). Registered so ns.MigrateCharacterKeys moves the old
-- key once at login and Profiles.ForgetOthers clears other characters' purchases. Read only: never makes the table.
ns.RegisterCharacterStore("dealsBought", function()
	local db = SpookieUIAuctionDB
	return type(db) == "table" and db.dealsBought or nil
end)

-- This character's tracked purchases: itemID -> units still to sell.
function V.Bought()
	local store = ns.Auction.Store()
	if type(store.dealsBought) ~= "table" then store.dealsBought = {} end
	local key = ns.CharacterKey()
	if type(store.dealsBought[key]) ~= "table" then store.dealsBought[key] = {} end
	return store.dealsBought[key]
end

function V.Add(itemID, units)
	local bought = V.Bought()
	bought[itemID] = (bought[itemID] or 0) + units
end

-- The tracked stacks in the bags: { bag, slot, itemID, count, value }, each fitting inside what is still tracked.
function V.Stacks()
	local left = {}
	for id, n in pairs(V.Bought()) do left[id] = n end
	local stacks, value = {}, 0
	-- Every bag, the reagent bag too (bought trade goods land there; audit 2026-10-08), from the shared snapshot
	-- (UI/Bags.lua). SellOne reads the slot live again before it sells.
	ns.Bags.Each(function(bag, slot, info)
		local id = info.itemID
		if id and (left[id] or 0) > 0 and not info.isLocked and not info.hasNoValue then
			local count = info.stackCount or 1
			if count <= left[id] then
				local price = select(11, C_Item.GetItemInfo(id)) or 0
				stacks[#stacks + 1] = { bag = bag, slot = slot, itemID = id, count = count, value = price * count }
				value = value + price * count
				left[id] = left[id] - count
			end
		end
	end, ALL_BAGS)
	return stacks, value
end

-- Tracked items no longer in the bags (sold by hand, used, banked) are forgotten.
local function Prune()
	local bought = V.Bought()
	for id in pairs(bought) do
		if (C_Item.GetItemCount(id) or 0) == 0 or bought[id] <= 0 then bought[id] = nil end
	end
end

local function Update()
	if not button then return end
	local stacks = V.Stacks()
	local on = ns.Auction.db and ns.Auction.db.dealsTab and #stacks > 0 -- Deals' other half: with the Deals tab
	button:SetShown(on and true or false)
	button:SetText(manual and ("Sell next (%d)"):format(#stacks) or "Sell deals")
	button:SetEnabled(not selling and not InCombatLockdown())
	-- 0.97.9: it shares the strip left of the filter dropdown with the Restock lists button (RestockLists.lua), which
	-- lays both out (narrower side by side).
	if ns.RestockLists and ns.RestockLists.Layout then ns.RestockLists.Layout() end
end

-- The Sell deals button, once built (RestockLists.Layout; the harness).
function V.Button() return button end

-- One stack, if it is still the same item in the same place; the tracked count goes down with it.
local function SellOne(stack)
	local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
	if not (info and info.itemID == stack.itemID and (info.stackCount or 1) == stack.count and not info.isLocked) then return false end
	C_Container.UseContainerItem(stack.bag, stack.slot)
	return true
end

local function StillThere(stack)
	local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
	return info ~= nil and info.itemID == stack.itemID
end

local function Receipt(sold)
	local count, value = 0, 0
	local bought = V.Bought()
	for _, stack in ipairs(sold) do
		count, value = count + stack.count, value + stack.value
		bought[stack.itemID] = (bought[stack.itemID] or 0) - stack.count
		if bought[stack.itemID] <= 0 then bought[stack.itemID] = nil end
	end
	if count > 0 then ns.Print(("sold %d deal item%s for %s."):format(count, count == 1 and "" or "s", GetMoneyString(value, true))) end
end

-- A click: the first stack now (inside the click), the rest one per STEP s; then each is checked.
local function Click()
	if InCombatLockdown() or not (MerchantFrame and MerchantFrame:IsShown()) then return end
	local stacks = V.Stacks()
	if #stacks == 0 then Update() return end
	if manual then
		if SellOne(stacks[1]) then
			C_Timer.After(VERIFY, Guard(function()
				if not StillThere(stacks[1]) then Receipt({ stacks[1] }) end
				Update()
			end))
		end
		return
	end
	selling = true
	Update()
	local tried = {}
	if SellOne(stacks[1]) then tried[1] = stacks[1] end
	local function Step(i)
		if i > #stacks or not (MerchantFrame and MerchantFrame:IsShown()) or InCombatLockdown() then
			C_Timer.After(VERIFY, Guard(function()
				selling = nil
				local sold, timedLeft = {}, 0
				for index, stack in pairs(tried) do
					if StillThere(stack) then
						if index > 1 then timedLeft = timedLeft + 1 end
					else
						sold[#sold + 1] = stack
					end
				end
				-- The click's sale went through, the timed ones did not: one click per sale from now on.
				if timedLeft > 0 and tried[1] and not StillThere(tried[1]) then manual = true end
				Receipt(sold)
				Update()
			end))
			return
		end
		if SellOne(stacks[i]) then tried[i] = stacks[i] end
		C_Timer.After(STEP, Guard(function() Step(i + 1) end))
	end
	C_Timer.After(STEP, Guard(function() Step(2) end))
end

local function Build()
	if button or not MerchantFrame then return end
	button = CreateFrame("Button", nil, MerchantFrame, "UIPanelButtonTemplate")
	button:SetSize(104, 22)
	local dropdown = MerchantFrame.FilterDropdown
	if type(dropdown) == "table" and dropdown.GetLeft then
		button:SetPoint("RIGHT", dropdown, "LEFT", -6, 0)
	else
		button:SetPoint("TOPRIGHT", MerchantFrame, "TOPRIGHT", -169, -30)
	end
	button:SetScript("OnClick", Guard(Click))
	button:SetScript("OnEnter", Guard(function(self)
		local stacks, value = V.Stacks()
		local units = 0
		for _, stack in ipairs(stacks) do units = units + stack.count end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Sell deals")
		GameTooltip:AddLine("Sells what the Auction House Deals page bought.", 1, 1, 1, true)
		local r, g, b = NORMAL_FONT_COLOR:GetRGB()
		GameTooltip:AddDoubleLine("Items", units, r, g, b, 1, 1, 1)
		GameTooltip:AddDoubleLine("Vendor pays", GetMoneyString(value, true), r, g, b, 1, 1, 1)
		if manual then GameTooltip:AddLine("One stack per click on this client.", DISABLED_FONT_COLOR:GetRGB()) end
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:Hide()
end

local events = CreateFrame("Frame")
local function OnEvent(_, event)
	if event == "MERCHANT_SHOW" then
		Build()
		Prune()
		Update()
		events:RegisterEvent("BAG_UPDATE_DELAYED")
	elseif event == "MERCHANT_CLOSED" then
		selling = nil
		events:UnregisterEvent("BAG_UPDATE_DELAYED")
		if button then button:Hide() end
	else
		Update()
	end
end
events:SetScript("OnEvent", Guard(OnEvent))

-- Listened to only while the Deals tab is on (plan 2026-10-12 Task 28): the button is Deals' other half. Switched on
-- with a merchant window open, it comes up as if the window had just opened; switched off, it goes.
local listening = false
local function Listen()
	local on = ns.Auction.db and ns.Auction.db.dealsTab and true or false
	if on == listening then return end
	listening = on
	events:UnregisterAllEvents()
	if not on then
		selling = nil
		if button then button:Hide() end
		return
	end
	for _, event in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	-- Not at the login (no window is open then): a switch turned on later, at an open merchant.
	local merchant = _G.MerchantFrame
	local afterLogin = ns.Features and ns.Features.SnapshotTaken and ns.Features.SnapshotTaken()
	if afterLogin and merchant and merchant.IsShown and ns.Plain(merchant:IsShown(), "boolean") then Guard(OnEvent)(events, "MERCHANT_SHOW") end
end

-- the Deals tab switched on or off with a merchant window open: the button follows at once
if ns.Auction and ns.Auction.tabApply then ns.Auction.tabApply[#ns.Auction.tabApply + 1] = function() Listen() Update() end end

V.Click = Click -- docs/harness/run.lua
V.Button = function() return button end
