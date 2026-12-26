-- Bags and tooltips > Bags > Unlock and read with a right-click (the user, 2026-12-18): a mage who points at a scroll
-- that needs Comprehension, or a rogue at a locked box, gets Blizzard's own pointer for it - a key over a lock, a scroll
-- over a scroll - and a right-click casts the spell on that item ("when I right-click these scrolls as a mage it should
-- start Comprehension on the scroll, the same for a rogue and lockpick, and the pointer should change to what you do").
--
-- How: GameTooltip:SetBagItem (hooksecurefunc) says which bag slot the pointer is on. Out of combat one
-- SecureActionButton of ours is laid over that slot in screen coordinates (a protected frame is never anchored to the
-- bag's button: rulebook 2026-10-07) with type2 = spell and target-bag2 / target-slot2: Blizzard's SecureTemplates
-- OnActionButtonClick casts the spell, then uses the item while the spell waits for an item target (SpellCanTargetItem).
-- The button takes the right button only: the left one goes through it to the bag's own button (SetPassThroughButtons,
-- 0.99.607; before that a locked box could not be dragged), which picks up and drops the item itself - our code never
-- does (PickupContainerItem from addon code taints every action bar, docs/harness taint rule). With an item on the
-- pointer the button stays away, so the slot takes the drop. Hold Alt, Shift or Ctrl and it steps aside: the bag's own
-- button links or tries on the item. The button leaves as the pointer leaves the slot, as
-- the bag closes, and as combat begins (a secure button cannot be placed in combat: the bag's own right-click is back).
-- What an item needs is read from its tooltip data (C_TooltipInfo.GetBagItem): "Requires Comprehension" or the game's
-- LOCKED line. Only with the spell known.
-- The pointers: Blizzard's own cursor files, the first one this client has (a texture that loads: GetTexture, the
-- PNG lesson in docs/FOREVER-RULEBOOK.md). Which one was used goes into SpookieUIItemSpellsTrace for the next report.
-- Off = free: the SetBagItem hook is installed the first time the row is on; the button exists from the first use.

local _, ns = ...

local Plain = ns.Plain
local Guard = ns.Guard("item spells")

local IS = {}
ns.ItemSpells = IS

local on, hooked = false, false
local button
local lastMiss -- the last slot whose spell was not known (one trace line each)

IS.SPELLS = {
	-- Comprehend Scroll, the mage's spell of the Comprehension skill (the world recorder's trainer list, 100 copper;
	-- 0.99.554 asked for a spell named "Comprehension", the skill's name: the live trace found none)
	read = { spell = 1296017, need = "^Requires Comprehension" },
	lock = { spell = 1804, need = nil }, -- Pick Lock; a box that says "Locked"
}
-- Blizzard's cursor files, best first (the first that loads is used)
IS.CURSORS = {
	lock = { "Interface\\Cursor\\PickLock", "Interface\\Cursor\\UnableInteract" },
	read = { "Interface\\Cursor\\Directions", "Interface\\Cursor\\Quest", "Interface\\Cursor\\Inspect" },
}

local function Trace(entry)
	local trace = rawget(_G, "SpookieUIItemSpellsTrace")
	if type(trace) ~= "table" then trace = {} rawset(_G, "SpookieUIItemSpellsTrace", trace) end
	entry.at = date and date("%H:%M:%S") or nil
	trace[#trace + 1] = entry
	while #trace > 30 do table.remove(trace, 1) end
end

-- The first cursor file of a kind the client has, once.
local chosen = {}
local function CursorFor(kind)
	if chosen[kind] ~= nil then return chosen[kind] or nil end
	local probe = UIParent:CreateTexture(nil, "BACKGROUND")
	probe:Hide()
	for _, path in ipairs(IS.CURSORS[kind] or {}) do
		probe:SetTexture(path)
		if Plain(probe:GetTexture()) ~= nil then
			chosen[kind] = path
			Trace({ event = "cursor", kind = kind, file = path })
			return path
		end
	end
	chosen[kind] = false
	Trace({ event = "cursor", kind = kind, file = "none" })
	return nil
end

-- The spell's ID when this character knows it, else nil.
local function Known(spell)
	local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spell)
	local id = type(info) == "table" and Plain(info.spellID, "number") or nil
	if not id then return nil end
	local ok, known = pcall(IsPlayerSpell, id)
	if ok and Plain(known) == true then return id end
	return nil
end

-- What the item in a bag slot asks for: "read", "lock" or nil.
function IS.KindOf(bag, slot)
	if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil end
	local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
	local locked = rawget(_G, "LOCKED") or "Locked"
	for _, line in ipairs(data.lines) do
		local text = Plain(line.leftText, "string")
		if text then
			if text:find(IS.SPELLS.read.need) then return "read" end
			if text == locked then return "lock" end
		end
	end
	return nil
end

local function Hide(why)
	if not button or InCombatLockdown() then return end
	if button:IsShown() then
		button:Hide()
		if not (CursorHasItem and CursorHasItem()) then ResetCursor() end -- (a picked up item keeps its own pointer)
		if why then Trace({ event = "hidden", why = why }) end
	end
end

local function Build()
	if button then return button end
	button = CreateFrame("Button", "SpookieUIItemSpellButton", UIParent, "SecureActionButtonTemplate")
	button:SetFrameStrata("TOOLTIP")
	button:RegisterForClicks("RightButtonUp", "RightButtonDown")
	if button.SetPassThroughButtons then IS.leftPasses = pcall(button.SetPassThroughButtons, button, "LeftButton") and true or false end
	button:SetAttribute("type2", "spell")
	button:Hide()
	button:SetScript("OnEnter", Guard(function(self)
		if self.bag then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetBagItem(self.bag, self.slot)
			GameTooltip:AddLine("Right-click: " .. (self.kind == "lock" and "Pick Lock" or "Comprehend Scroll"), 0.1, 1, 0.1)
			GameTooltip:Show()
		end
	end))
	button:SetScript("OnLeave", Guard(function()
		GameTooltip:Hide()
		Hide()
	end))
	-- the pointer, every frame while it is over the slot (the bag's own button sets the plain one back)
	button:SetScript("OnUpdate", Guard(function(self)
		-- (a held Alt, Shift or Ctrl, or an item on the pointer: the bag's own button takes the click - link, try on, drop)
		if not self:IsMouseOver() or IsModifierKeyDown() or (CursorHasItem and CursorHasItem()) then Hide() return end
		if self.cursor then SetCursor(self.cursor) end
	end))
	-- (as a fight begins the game still lets a protected frame hide; listened for only while the button is up)
	button:SetScript("OnEvent", Guard(function() Hide("a fight") end))
	button:SetScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	button:SetScript("OnHide", function(self) self:UnregisterEvent("PLAYER_REGEN_DISABLED") end)
	return button
end

-- The pointer is on a bag slot (after the game filled the tooltip).
local function OnBagItem(tooltip, bag, slot)
	if not on or tooltip ~= GameTooltip or InCombatLockdown() or IsModifierKeyDown() then return end
	bag, slot = Plain(bag, "number"), Plain(slot, "number")
	if not (bag and slot) or (CursorHasItem and CursorHasItem()) then return end
	local owner = tooltip:GetOwner()
	if not owner or owner == button or not owner.GetRect then return end
	local kind = IS.KindOf(bag, slot)
	local id = kind and Known(IS.SPELLS[kind].spell)
	-- (for the next report: why a scroll or a box got no button - the spell not known by that name or ID)
	if kind and not id and lastMiss ~= kind .. bag .. ":" .. slot then
		lastMiss = kind .. bag .. ":" .. slot
		local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(IS.SPELLS[kind].spell)
		Trace({ event = "no spell", kind = kind, spell = tostring(IS.SPELLS[kind].spell), found = type(info) == "table" and tostring(Plain(info.spellID)) or "nil" })
	end
	if not id then Hide() return end
	local b = Build()
	local left, bottom, width, height = owner:GetRect()
	if not left then return end
	local scale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
	b:ClearAllPoints()
	b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
	b:SetSize(width * scale, height * scale)
	b:SetAttribute("spell2", id)
	b:SetAttribute("target-bag2", bag)
	b:SetAttribute("target-slot2", slot)
	b.bag, b.slot, b.kind, b.cursor = bag, slot, kind, CursorFor(kind)
	if not b:IsShown() then Trace({ event = "shown", kind = kind, spell = id, bag = bag, slot = slot }) end
	b:Show()
	if b.cursor then SetCursor(b.cursor) end
end

function IS.Refresh(settings)
	on = settings and settings.itemSpells == true or false
	if on and not hooked and GameTooltip and GameTooltip.SetBagItem then
		hooked = true
		hooksecurefunc(GameTooltip, "SetBagItem", Guard(OnBagItem))
		if ns.Features and ns.Features.Hooked then ns.Features.Hooked({ "itemSpells" }, function() return on end) end
	end
	if not on then Hide("turned off") end
end

-- For the self-test and the harness
function IS.StateForTest()
	return { on = on, hooked = hooked, button = button, kindOf = IS.KindOf, place = OnBagItem }
end
