-- Character frame marks (wave 4, docs/mockups/wave4.html section 6): the item level of each worn item in its quality
-- colour and the BiS star, on our own overlay frame per slot (Enhancements.lua's, shared with the enchant corner).
-- Nothing is written to, hidden on or moved on Blizzard's slot buttons (rulebook section 6, rule 8).
--
--   Item level  option Item level: Inside (NumberFontNormal centred at the slot's BOTTOM +1) / Beside (GameFontNormalSmall
--               4 units off the slot toward the model: left column LEFT at slot RIGHT +4, right column RIGHT at slot
--               LEFT -4, weapons BOTTOM at slot TOP +2) / Off. Quality colour (C_Item.GetItemQualityColor). Not on
--               shirts and tabards. An item the client has not loaded: nothing until Item:ContinueOnItemLoad, then that
--               slot alone.
--   Slot edge   Blizzard's IconBorder already shows Uncommon and better in quality colour: nothing added.
--   BiS star    14 x 13 at the slot's TOPLEFT -3, +3: gold = you wear your BiS (or a wishlist item), silver = a backup.
--   The square toggle beside the pane arrow (Enhancements.lua) shows and hides every mark.
-- Updates: the paper doll shown, PLAYER_EQUIPMENT_CHANGED, the lists changed (ns.Gear.OnChange), a setting changed;
-- only while the paper doll is visible (else marked dirty). Never animated (they sit on Blizzard's frame).

local _, ns = ...

local Marks = {}
ns.CharacterMarks = Marks

local Guard = ns.Guard("character frame marks")
local STAR = "auctionhouse-icon-favorite"

local Plain = ns.Plain

-- Slot frame -> its column for "Beside": "left", "right" or "weapon"; nolevel: no item level (shirt, tabard).
local SLOTS = {
	{ "CharacterHeadSlot", "left" }, { "CharacterNeckSlot", "left" }, { "CharacterShoulderSlot", "left" },
	{ "CharacterBackSlot", "left" }, { "CharacterChestSlot", "left" }, { "CharacterShirtSlot", "left", true },
	{ "CharacterTabardSlot", "left", true }, { "CharacterWristSlot", "left" },
	{ "CharacterHandsSlot", "right" }, { "CharacterWaistSlot", "right" }, { "CharacterLegsSlot", "right" },
	{ "CharacterFeetSlot", "right" }, { "CharacterFinger0Slot", "right" }, { "CharacterFinger1Slot", "right" },
	{ "CharacterTrinket0Slot", "right" }, { "CharacterTrinket1Slot", "right" },
	{ "CharacterMainHandSlot", "weapon" }, { "CharacterSecondaryHandSlot", "weapon" }, { "CharacterRangedSlot", "weapon" },
}
Marks.SLOTS = SLOTS

local buttons = {} -- { button, column, nolevel } in SLOTS order
local db

local function Settings() return db end

-- The item level or the BiS star is on: each is its own switch (0.89.5: the Gear page's switch retired).
local function AnyOn()
	return db ~= nil and ((db.charItemLevel ~= nil and db.charItemLevel ~= "off") or db.charStars) and true or false
end
Marks.AnyOn = AnyOn

local function Collect()
	if #buttons > 0 then return end
	for _, entry in ipairs(SLOTS) do
		local button = _G[entry[1]]
		if type(button) == "table" and button.GetID then buttons[#buttons + 1] = { button = button, column = entry[2], nolevel = entry[3] } end
	end
end

-- The star texture painted gold or silver (silver: the same art desaturated).
function Marks.PaintStar(tex, kind)
	tex:SetAtlas(STAR)
	tex:SetDesaturated(kind == "silver")
	tex:SetVertexColor(1, 1, 1)
end

local function Overlay(button)
	local E = ns.CharacterEnchants
	return E and E.Overlay(button)
end

local function Parts(slot)
	local overlay = Overlay(slot.button)
	if not overlay then return nil end
	if not overlay.level then
		overlay.level = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		overlay.level:SetWordWrap(false)
		overlay.level:Hide()
		overlay.star = overlay:CreateTexture(nil, "OVERLAY", nil, 6)
		overlay.star:SetSize(14, 13)
		overlay.star:SetPoint("TOPLEFT", -3, 3)
		overlay.star:Hide()
	end
	return overlay
end

local function PlaceLevel(overlay, slot, mode)
	local x, y = tonumber(db.charLevelX) or 0, tonumber(db.charLevelY) or 0
	local key = mode .. ":" .. x .. ":" .. y
	if overlay.levelMode == key then return end
	overlay.levelMode = key
	local fs, button = overlay.level, slot.button
	fs.spookieGearFont = nil -- SetFontObject below puts Blizzard's back: the chosen font goes on again
	fs:ClearAllPoints()
	if mode == "beside" then
		fs:SetFontObject(GameFontNormalSmall)
		if slot.column == "left" then
			fs:SetPoint("LEFT", button, "RIGHT", 4 + x, y)
			fs:SetJustifyH("LEFT")
		elseif slot.column == "right" then
			fs:SetPoint("RIGHT", button, "LEFT", -4 + x, y)
			fs:SetJustifyH("RIGHT")
		else
			fs:SetPoint("BOTTOM", button, "TOP", x, 2 + y)
			fs:SetJustifyH("CENTER")
		end
	else
		fs:SetFontObject(NumberFontNormal)
		fs:SetPoint("BOTTOM", button, "BOTTOM", x, 1 + y)
		fs:SetJustifyH("CENTER")
	end
end

local waiting = setmetatable({}, { __mode = "k" }) -- slot button -> the link we wait for

local DrawSlot
local function WaitFor(slot, link)
	if waiting[slot.button] == link or not (Item and Item.CreateFromItemLink) then return end
	waiting[slot.button] = link
	local ok, item = pcall(Item.CreateFromItemLink, Item, link)
	if not ok or not item or item:IsItemEmpty() then return end
	item:ContinueOnItemLoad(Guard(function()
		if waiting[slot.button] ~= link then return end
		waiting[slot.button] = nil
		DrawSlot(slot)
	end))
end

function DrawSlot(slot)
	-- The toggle button's hidden state counts only while the button is there to undo it (options audit 2026-10-18:
	-- hidden, then the button turned off, the marks stayed away for good).
	local on = AnyOn() and (db.shown ~= false or not db.button)
	local overlay = Parts(slot)
	if not overlay then return end
	local button = slot.button
	local link = on and Plain((GetInventoryItemLink("player", button:GetID()))) or nil
	-- Item level
	local mode = on and db.charItemLevel or "off"
	local text, r, g, b
	if link and mode ~= "off" and not slot.nolevel then
		local name, _, quality = C_Item.GetItemInfo(link)
		local level = C_Item.GetDetailedItemLevelInfo and C_Item.GetDetailedItemLevelInfo(link)
		level, quality = tonumber(Plain(level)), tonumber(Plain(quality))
		if Plain(name) and level and level > 1 then
			text = tostring(level)
			r, g, b = 1, 1, 1
			if quality and C_Item.GetItemQualityColor then
				local qr, qg, qb = C_Item.GetItemQualityColor(quality)
				if type(qr) == "number" then r, g, b = qr, qg, qb end
			end
		elseif not Plain(name) then
			WaitFor(slot, link)
		end
	end
	if text then
		PlaceLevel(overlay, slot, mode)
		if ns.GearTextFont then ns.GearTextFont(overlay.level, db, "charLevelFont", "charLevelSize", "charLevelOutline") end
		overlay.level:SetText(text)
		overlay.level:SetTextColor(r, g, b)
		overlay.level:Show()
	else
		overlay.level:Hide()
	end
	-- BiS star (from the ID at once; it does not wait for the item to load)
	local kind
	if link and db.charStars and ns.Gear then
		local id = Plain((GetInventoryItemID("player", button:GetID())))
		kind = ns.Gear.Star(ns.Gear.RankOf(id, link))
	end
	if kind then
		Marks.PaintStar(overlay.star, kind)
		overlay.star:Show()
	else
		overlay.star:Hide()
	end
end

-- Test mode's stand-in gear (GearOptions.lua tests.panel, menu v3 plan 2026-10-19 Task 12): one of our own slot buttons
-- drawn with this file's marks as the rows say - the item level (Inside or Beside by its column, the chosen font and
-- place, the quality colour; Off: none) and the BiS star - from the stand-in's numbers, item = { level, quality, star
-- ("gold" / "silver" / nil) }. The toggle button's hidden state is not asked: the stand-ins show what the rows draw.
function Marks.DrawStandIn(button, column, item)
	if not db then return end
	local slot = { button = button, column = column }
	local overlay = Parts(slot)
	if not overlay then return end
	local mode = db.charItemLevel or "off"
	if mode ~= "off" and item.level then
		PlaceLevel(overlay, slot, mode)
		if ns.GearTextFont then ns.GearTextFont(overlay.level, db, "charLevelFont", "charLevelSize", "charLevelOutline") end
		local r, g, b = 1, 1, 1
		if item.quality and C_Item.GetItemQualityColor then
			local qr, qg, qb = C_Item.GetItemQualityColor(item.quality)
			if type(qr) == "number" then r, g, b = qr, qg, qb end
		end
		overlay.level:SetText(tostring(item.level))
		overlay.level:SetTextColor(r, g, b)
		overlay.level:Show()
	else
		overlay.level:Hide()
	end
	if db.charStars and item.star then
		Marks.PaintStar(overlay.star, item.star)
		overlay.star:Show()
	else
		overlay.star:Hide()
	end
	return overlay
end

local function Visible() return PaperDollFrame and PaperDollFrame:IsVisible() end

function Marks.Update(force)
	Collect()
	if not force and not Visible() then return end -- redrawn when the paper doll shows
	for _, slot in ipairs(buttons) do DrawSlot(slot) end
end

-- For the self-test and the harness: each slot's overlay parts.
function Marks.Parts()
	Collect()
	local out = {}
	for _, slot in ipairs(buttons) do
		local overlay = Overlay(slot.button)
		out[#out + 1] = { button = slot.button, column = slot.column, overlay = overlay, level = overlay and overlay.level,
			star = overlay and overlay.star, caution = overlay and overlay.caution, dot = overlay and overlay.dot }
	end
	return out
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function() Marks.Update() end))

local started
local function Start()
	if started then return end
	started = true
	if PaperDollFrame then PaperDollFrame:HookScript("OnShow", Guard(function() Marks.Update(true) end)) end
	-- Deferred a frame: the lists may change while a redraw reads them.
	if ns.Gear then ns.Gear.OnChange(function() if AnyOn() then C_Timer.After(0, Guard(function() Marks.Update() end)) end end) end
end

function Marks.Refresh(settings)
	db = settings
	if AnyOn() then Start() end
	-- The equipment event only while a mark is on (plan 2026-10-12 Task 27); the update below and the paper doll's OnShow
	-- draw what changed meanwhile.
	if AnyOn() then events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED") else events:UnregisterEvent("PLAYER_EQUIPMENT_CHANGED") end
	if started then Marks.Update() end
end

Marks.Settings = Settings
