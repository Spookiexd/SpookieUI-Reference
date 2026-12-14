-- Quality of life > Merchant > Restock: ammo into the pouch (0.80.x, the user at Kaja: 1,451 Solid Shot in eight
-- ordinary bag slots while an ammo pouch was worn). Option "ammoTidy" (Merchant page, Restock section; on in the
-- setup's defaults, off in neutral).
-- While a bow, crossbow or gun is worn and a matching ammo bag sits in a bag slot (a quiver for arrows, an ammo pouch
-- for shot), ammo of THAT kind lying in the ordinary bags moves into it: onto a partial stack of the same item in the
-- ammo bag first (topped up), else into a free slot. Ammo of the other kind never moves; other bags (profession bags,
-- family ~= 0) are left alone. One stack per step; the next step waits for the bags to settle (BAG_UPDATE_DELAYED).
-- When: after the bags change (Bags.OnDelayed: looting, buying - the restock purchases included), at login, after a
-- weapon or bag swap and after combat; never in combat, never while anything is on the cursor (the player's own drag
-- wins), never while the vendor's purchase queue runs (Merchant.lua ns.MerchantBusy).
-- Facts: C_Container.PickupContainerItem has no restriction flag (ContainerDocumentation.lua for this client:
-- SecretArguments only, no HasRestrictions), so no hardware event is needed - an event or timer may move; whether
-- Forever's server answers a move from a timer is [OPEN] until seen in game (/spookie probe ammotidy says what was tried).
-- Taint (rulebook "Taint: action slots and the cursor"): a pickup fires ACTIONBAR_SHOWGRID inside the call and leaves
-- the bars' showAllButtons written in our taint; a later drag of a spell onto a bar IN COMBAT may then be blocked.
-- Accepted for this option (out of combat only, a handful of moves after a bag change, switch off to never pick up).
-- Enum.ItemClass.Quiver 11, ItemQuiverSubclass Quiver 2 / Ammopouch 3 (live enums, AmmoUpgrade.lua); ammo kind and
-- the worn weapon's kind from RestockLevel.lua (RL.AmmoKind, RL.RangedKind).

local _, ns = ...

local AT = {}
ns.AmmoTidy = AT

local Guard = ns.Guard("ammo tidy")
local Plain, Call = ns.Plain, ns.Call

local QUIVER_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Quiver or 11
local BAG_FOR = { arrow = 2, bullet = 3 }
local LAST_BAG = NUM_BAG_SLOTS or 4
local SETTLE = 0.5 -- seconds after a bag change before a step
local BURST = 40 -- moves at most before the bags must change some other way (a move the server ignores never loops)

local function DB() return ns.GetDB and ns.GetDB("merchant") end

function AT.On()
	local db = DB()
	return db and db.ammoTidy and true or false -- (the merchant module has no switch: its old db.enabled check went in 0.93)
end

local function InCombat()
	if InCombatLockdown() then return true end
	return Plain(Call(UnitAffectingCombat, "player"), "boolean") == true
end

-- Anything on the cursor (an item, a spell, money): the player is dragging - never touch it.
local function CursorBusy()
	if Call(GetCursorInfo) ~= nil then return true end
	return Plain(Call(CursorHasItem), "boolean") == true
end

-- The bag (1..4) holding the ammo bag for `kind`, or nil.
local function AmmoBag(kind)
	local want = BAG_FOR[kind]
	if not want then return nil end
	for bag = 1, LAST_BAG do
		local slot = Plain(Call(C_Container.ContainerIDToInventoryID, bag), "number")
		local item = slot and Plain(Call(GetInventoryItemID, "player", slot), "number")
		if item and ns.Bags.NumSlots(bag) > 0 then
			local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, item)
			if ok and Plain(classID, "number") == QUIVER_CLASS and Plain(subclassID, "number") == want then return bag end
		end
	end
	return nil
end

-- The next move, or nil: { from = { bag, slot }, to = { bag, slot }, itemID, count }. Into the ammo bag: a partial stack
-- of the same item first, else its first free slot. From the ordinary bags (family 0) only, unlocked stacks only.
function AT.NextMove()
	local rl = ns.RestockLevel
	if not (rl and rl.RangedKind and rl.AmmoKind) then return nil end
	local kind = rl.RangedKind()
	local pouch = kind and AmmoBag(kind)
	if not pouch then return nil end
	local empty, partial = nil, {}
	for slot = 1, ns.Bags.NumSlots(pouch) do
		local info = ns.Bags.Info(pouch, slot)
		if not info then
			empty = empty or slot
		else
			local id, count = Plain(info.itemID, "number"), Plain(info.stackCount, "number")
			if id and count and not info.isLocked and not partial[id] and count < rl.MaxStack(id, 200) then partial[id] = slot end
		end
	end
	if not empty and not next(partial) then return nil end
	for bag = 0, LAST_BAG do
		local _, family = ns.Bags.Free(bag)
		if bag ~= pouch and family == 0 then
			for slot = 1, ns.Bags.NumSlots(bag) do
				local info = ns.Bags.Info(bag, slot)
				local id = info and Plain(info.itemID, "number")
				if id and not info.isLocked and rl.AmmoKind(id) == kind then
					local to = partial[id] or empty
					if to then return { from = { bag, slot }, to = { pouch, to }, itemID = id, count = Plain(info.stackCount, "number") } end
				end
			end
		end
	end
	return nil
end

-- What the last pass did (/spookie probe ammotidy, the harness).
local stats = { moves = 0, burst = 0, last = nil, refused = nil }
AT.Stats = function() return stats end

local function Live(bag, slot)
	local info = Call(C_Container.GetContainerItemInfo, bag, slot)
	return type(info) == "table" and info or nil
end

-- One move. The source is read live first (the snapshot may lag a click); the target slot again (it must still be
-- empty or hold the same item). A cursor left holding anything goes back to its slot (ClearCursor).
local function Move(m)
	local src, dst = Live(m.from[1], m.from[2]), Live(m.to[1], m.to[2])
	if not (src and Plain(src.itemID, "number") == m.itemID and not src.isLocked) then return false end
	if dst and (Plain(dst.itemID, "number") ~= m.itemID or dst.isLocked) then return false end
	-- The "Ammo into the pouch" option (header): out of combat, an empty cursor, one stack per bag change; the bars'
	-- showAllButtons written in our taint is the accepted cost (switch the option off to never pick up).
	-- taint: cursor - the pick-up half of the move, accepted as above.
	C_Container.PickupContainerItem(m.from[1], m.from[2])
	if not CursorBusy() then return false end
	-- taint: cursor - the drop half of the same move (see above).
	C_Container.PickupContainerItem(m.to[1], m.to[2])
	if CursorBusy() then ClearCursor() end -- refused: the stack goes back where it was
	return true
end

local pending = false
local function Step()
	pending = false
	if not AT.On() then return end
	if InCombat() then stats.refused = "combat" return end -- PLAYER_REGEN_ENABLED tries again
	if CursorBusy() then stats.refused = "cursor" return end -- the next bag change tries again
	if ns.MerchantBusy and ns.MerchantBusy() then stats.refused = "buying" AT.Queue(1) return end
	local m = AT.NextMove()
	if not m then stats.burst, stats.refused = 0, nil return end
	if stats.burst >= BURST then stats.refused = "burst" return end
	stats.burst = stats.burst + 1
	if Move(m) then
		stats.moves = stats.moves + 1
		stats.last = m
		stats.refused = nil
	end
	-- The move's BAG_UPDATE_DELAYED queues the next; a move that changed nothing waits for the next real bag change.
end

-- A step `delay` seconds from now (one at a time; a step asked for over 5 s ago and never run no longer blocks).
function AT.Queue(delay)
	if not AT.On() then return end
	local now = GetTime()
	if pending and now - pending < 5 then return end
	pending = now
	C_Timer.After(delay or SETTLE, Guard(Step))
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	-- A new start: a weapon or bag swap, the end of combat, a login - the burst limit is reset.
	if event ~= "MERCHANT_CLOSED" then stats.burst = 0 end
	AT.Queue(event == "PLAYER_ENTERING_WORLD" and 3 or SETTLE)
end))

local listening = false
if ns.Bags and ns.Bags.OnDelayed then
	ns.Bags.OnDelayed(function() if listening then AT.Queue(SETTLE) end end)
end

-- Merchant.lua's Refresh: the events follow the option.
function AT.Refresh()
	events:UnregisterAllEvents()
	listening = AT.On()
	if not listening then return end
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "BAG_CONTAINER_UPDATE", "PLAYER_REGEN_ENABLED", "MERCHANT_CLOSED" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	AT.Queue(SETTLE)
end

if ns.Slash and ns.Slash.Probe then
	ns.Slash.Probe("ammotidy", function()
		local rl = ns.RestockLevel
		local kind = rl and rl.RangedKind and rl.RangedKind()
		local m = AT.NextMove()
		ns.Print(("ammo tidy: %s; weapon fires %s; ammo bag %s; moves made %d; last refused: %s; next: %s"):format(
			AT.On() and "on" or "off", tostring(kind or "nothing"), tostring(kind and AmmoBag(kind) or "none"), stats.moves,
			tostring(stats.refused or "-"), m and ("bag %d slot %d -> bag %d slot %d (item %d)"):format(m.from[1], m.from[2], m.to[1], m.to[2], m.itemID) or "nothing to move"))
	end, "where ammo in the ordinary bags would move (Ammo into the pouch)")
end
