-- Drop alerts (wave 4, docs/mockups/wave4.html section 4): an item on your BiS list or wishlist (ns.Gear.RankOf) is
--   up for a roll   START_LOOT_ROLL (rollID, GetLootRollItemLink)
--   dropped         LOOT_READY (each slot's GetLootSlotLink, GetLootSourceInfo's GUID), or a group member's loot line
--                   (CHAT_MSG_LOOT, LOOT_ITEM / LOOT_ITEM_MULTIPLE)
--   yours           CHAT_MSG_LOOT with LOOT_ITEM_SELF(_MULTIPLE) / LOOT_ITEM_PUSHED_SELF(_MULTIPLE); when the text is
--                   secret (rulebook: CHAT_MSG texts can be), the bags' new items on BAG_UPDATE_DELAYED instead
-- -> a toast (our frame in LootWonAlertFrameTemplate's art and numbers), one chat line in the loot colour, a sound per
-- event kind (Blizzard SOUNDKIT names, Master channel), and a star on Blizzard's roll frame (GroupLootFrame1..4) - our
-- own frame (parent UIParent, the roll frame's strata, its level + 5, mouse off) anchored to its IconFrame; the roll
-- frame is read (rollID), never written.
-- Option "Alert for": BiS / BiS and backups / Everything wanted (+ the wishlist).
-- Dedupe: "roll:"..rollID, else GUID..":"..itemID, else "own:"..itemID (and "loot:"..name..":"..itemID for a group
-- member's line); a key fires once per 300 s (the tables are pruned on every event, before any check). Roll then
-- yours: both. A drop and a roll for the same item: the roll only (a drop waits 1 s for a roll of that item); a drop
-- and your own loot of it: yours only. A roll you lost, or an item a corpse's "dropped" already named: no second
-- "dropped" line for the winner's loot line within the window.
-- Toast motion (DESIGN.md through ns.Motion): alpha in 200 ms, held 5 s (paused under the pointer), alpha out 400 ms;
-- in combat full alpha at once and gone at once after 5 s. Left-click: the item in For me; right-click: dismiss.
-- Placed by SpookieUI's one toast area (UI/Toasts.lua, 0.97.6): newest nearest its anchor, with the level-up toast,
-- the rare alert and the notices; a full area lets the oldest go first (a drop alert then goes at once, to the pool).
-- Every payload may be secret in an instance: each is checked with issecretvalue before any string or compare.

local _, ns = ...

local Alerts = {}
ns.DropAlerts = Alerts

local Guard = ns.Guard("drop alerts")
local issecret = issecretvalue or function() return false end
local Motion = ns.Motion

local STAR = "auctionhouse-icon-favorite"
local TOAST_FILE = 609618 -- Interface\LootFrame\LootToast
local DEDUPE = 300
local HOLD, FADE_IN, FADE_OUT = 5, 0.2, 0.4
local DROP_WAIT = 1 -- a drop waits this long for a roll of the same item
local TOAST_W, TOAST_H = 276, 96

-- Sounds: Blizzard SOUNDKIT names (Blizzard_SharedXML/Mainline/SoundKitConstants.lua), saved by name.
Alerts.SOUNDS = {
	{ value = "none", label = "None" },
	{ value = "RAID_WARNING", label = "Raid warning" },
	{ value = "UI_EPICLOOT_TOAST", label = "Loot toast" },
	{ value = "UI_LEGENDARY_LOOT_TOAST", label = "Legendary toast" },
	{ value = "UI_RAID_LOOT_TOAST_LESSER_ITEM_WON", label = "Item won" },
	{ value = "READY_CHECK", label = "Ready check" },
	{ value = "IG_QUEST_LIST_COMPLETE", label = "Quest complete" },
}
local SOUND_KEY = { roll = "soundRoll", drop = "soundDrop", own = "soundOwn" }

local Plain = ns.Plain

local db
local function On(key) return db and db[key] end

-- Any piece on: the toast, the chat line, the roll frame star or a sound (each its own switch since 0.89.5, when the
-- Gear page's switch retired). settings: a Gear settings table (the page asks for its own), else the live one.
function Alerts.AnyOn(settings)
	local s = settings or db
	if not s then return false end
	return (s.alertToast or s.alertChat or s.alertRollStar or (s.soundRoll ~= nil and s.soundRoll ~= "none")
		or (s.soundDrop ~= nil and s.soundDrop ~= "none") or (s.soundOwn ~= nil and s.soundOwn ~= "none")) and true or false
end

function Alerts.PlaySound(name)
	if type(name) ~= "string" or name == "none" then return end
	local kit = SOUNDKIT and SOUNDKIT[name]
	if type(kit) == "number" then pcall(PlaySound, kit, "Master") end
end

-- The For me tab is on (Guide > Dungeons, its own switch since 0.89.2): the toast's click opens the item there; off,
-- the click only dismisses the toast.
local function ForMeOn()
	local K = ns.DungeonFinderKit
	return K ~= nil and K.ForMeOn ~= nil and K.ForMeOn() and true or false
end

local function InCombat()
	if InCombatLockdown() then return true end
	local affecting = UnitAffectingCombat and UnitAffectingCombat("player")
	if issecret(affecting) then return true end
	return affecting and true or false
end

--------------------------------------------------------------------------------
-- Dedupe
--------------------------------------------------------------------------------

local fired = {}       -- key -> time
local rolledItem = {}  -- itemID -> time of a roll alert (a winner's loot line then stays quiet)
local droppedItem = {} -- itemID -> time a corpse's "dropped" alert fired or was queued (a member's loot line of it stays quiet)
local pendingDrops = {} -- dedupe key -> { kind, key, itemID, link, entry, source, timer } (a drop waiting for a roll)

-- Entries older than the window go first, on every event and before every check.
local function Prune(now)
	for key, at in pairs(fired) do if now - at > DEDUPE then fired[key] = nil end end
	for id, at in pairs(rolledItem) do if now - at > DEDUPE then rolledItem[id] = nil end end
	for id, at in pairs(droppedItem) do if now - at > DEDUPE then droppedItem[id] = nil end end
end

-- true when key may fire now (and records it).
local function Fresh(key)
	local now = GetTime()
	Prune(now)
	if fired[key] then return false end
	fired[key] = now
	return true
end
Alerts.Fresh = Fresh
function Alerts.ForgetFired()
	wipe(fired) wipe(rolledItem) wipe(droppedItem)
	for _, p in pairs(pendingDrops) do if p.timer then p.timer:Cancel() end end
	wipe(pendingDrops)
end

-- A roll or your own loot of an item: its drops still waiting are dropped (that event says more), their keys
-- recorded so the corpse does not alert again within the window.
local function CancelDrops(itemID)
	for key, pending in pairs(pendingDrops) do
		if pending.itemID == itemID then
			if pending.timer then pending.timer:Cancel() end
			pendingDrops[key] = nil
			Fresh(key)
		end
	end
end

--------------------------------------------------------------------------------
-- Toast
--------------------------------------------------------------------------------

local holder
local toasts = {}  -- shown toasts, oldest first
local pool = {}

local LABELS = {
	roll = { BiS = "BiS up for a roll", Backup = "Backup up for a roll", ["Wishlist item"] = "Wishlist item up for a roll" },
	drop = { BiS = "BiS dropped", Backup = "Backup dropped", ["Wishlist item"] = "Wishlist item dropped" },
	own = { BiS = "BiS is yours", Backup = "Backup is yours", ["Wishlist item"] = "Wishlist item is yours" },
}

-- The toasts' parent (their strata and level); where they stand is the toast area's (UI/Toasts.lua, loaded before
-- this file), not its: it has no place of its own.
local function Holder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpookieUIDropAlerts", UIParent)
	holder:SetFrameStrata("HIGH")
	holder:SetSize(TOAST_W, TOAST_H)
	return holder
end

local Dismiss

local function StartHold(toast, seconds)
	if toast.timer then toast.timer:Cancel() end
	toast.holdStarted, toast.holdLeft = GetTime(), seconds
	local timer
	timer = C_Timer.NewTimer(seconds, Guard(function()
		if toast.timer ~= timer then return end -- cancelled or replaced (Alerts.Hold): never a late dismiss
		toast.timer = nil
		if toast:IsMouseOver() then toast.holdLeft = 0 return end -- paused under the pointer; leaving dismisses it
		Dismiss(toast)
	end))
	toast.timer = timer
end

-- Test mode (For me's drop alert, GearOptions.lua tests.drops; plan 2026-10-19 Task 12): a toast kept up until the test
-- ends - its hold let go of, held = true (ShowToast clears it when the toast is used again).
function Alerts.Hold(toast)
	if toast.timer then toast.timer:Cancel() toast.timer = nil end
	toast.held = true
end

function Dismiss(toast, instant)
	if not toast:IsShown() or toast.leaving then return end
	if toast.timer then toast.timer:Cancel() toast.timer = nil end
	toast.leaving = true
	local function Gone()
		toast:Hide()
		toast.leaving = nil
		for i, t in ipairs(toasts) do if t == toast then table.remove(toasts, i) break end end
		pool[#pool + 1] = toast
		if ns.Toasts then ns.Toasts.Remove(toast) end -- (its OnHide did already; the area is told either way)
	end
	if instant or InCombat() then
		Motion.Stop(toast, "fade")
		Gone()
	else
		local from = toast:GetAlpha()
		if issecret(from) or type(from) ~= "number" then from = 1 end
		Motion.Run(toast, "fade", FADE_OUT, 0, function(p) toast:SetAlpha(from * (1 - p)) end, Gone, function(t) return t * t end)
	end
end
Alerts.Dismiss = Dismiss

local function NewToast()
	local toast = CreateFrame("Button", nil, Holder())
	toast:SetSize(TOAST_W, TOAST_H)
	toast:SetFrameLevel(Holder():GetFrameLevel() + 1)
	toast:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	toast.bg = toast:CreateTexture(nil, "BACKGROUND")
	toast.bg:SetTexture(TOAST_FILE)
	toast.bg:SetTexCoord(0.28222656, 0.55175781, 0.578125, 0.953125)
	toast.bg:SetAllPoints()
	toast.icon = toast:CreateTexture(nil, "ARTWORK")
	toast.icon:SetSize(52, 52)
	toast.icon:SetPoint("TOPLEFT", 22, -23)
	toast.iconBorder = toast:CreateTexture(nil, "OVERLAY")
	toast.iconBorder:SetPoint("CENTER", toast.icon, "CENTER")
	toast.iconBorder:SetSize(58, 58)
	-- Label: GameFontNormal at the item's TOPRIGHT +7; 150 wide (Blizzard's 167 would run under the star).
	toast.label = toast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	toast.label:SetPoint("TOPLEFT", toast.icon, "TOPRIGHT", 7, 0)
	toast.label:SetSize(150, 16)
	toast.label:SetJustifyH("LEFT")
	toast.label:SetWordWrap(false)
	toast.name = toast:CreateFontString(nil, "OVERLAY", "GameFontNormalMed3")
	toast.name:SetPoint("TOPLEFT", toast.icon, "TOPRIGHT", 10, -19)
	-- Two lines at most, as Blizzard's 167 x 33 box; the height follows the text so the source line sits under it.
	toast.name:SetWidth(167)
	toast.name:SetJustifyH("LEFT")
	toast.name:SetWordWrap(true)
	toast.name:SetMaxLines(2)
	toast.source = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	toast.source:SetPoint("TOPLEFT", toast.name, "BOTTOMLEFT", 0, -1)
	toast.source:SetSize(167, 12)
	toast.source:SetJustifyH("LEFT")
	toast.source:SetWordWrap(false)
	toast.star = toast:CreateTexture(nil, "OVERLAY")
	toast.star:SetAtlas(STAR)
	toast.star:SetSize(22, 22)
	toast.star:SetPoint("TOPRIGHT", -20, -18)
	toast:SetScript("OnClick", Guard(function(self, button)
		if button == "RightButton" then Dismiss(self) return end
		Alerts.OpenInForMe(self.itemID)
		Dismiss(self)
	end))
	toast:SetScript("OnEnter", function(self)
		if self.timer then
			self.timer:Cancel()
			self.timer = nil
			self.holdLeft = math.max(0.5, (self.holdLeft or HOLD) - (GetTime() - (self.holdStarted or GetTime())))
		end
		if self.link then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			pcall(GameTooltip.SetHyperlink, GameTooltip, self.link)
			GameTooltip:Show()
		end
	end)
	toast:SetScript("OnLeave", function(self)
		GameTooltip:Hide()
		if self:IsShown() and not self.leaving and not self.timer and not self.held then StartHold(self, math.max(0.5, self.holdLeft or HOLD)) end
	end)
	-- The window closed: the click is the player's own on the Group Finder micro button, through our secure layer
	-- (Widgets.MicroLayer; after the scripts above: a later SetScript would drop its hook), then For me on the item.
	if ns.Widgets and ns.Widgets.MicroLayer then
		ns.Widgets.MicroLayer(toast, "groupfinder", {
			ready = function(self)
				if ns.Toasts and not ns.Toasts.LayerReady(self) then return false end -- sliding, or a move-mode sample
				local finder = _G.LFGParentFrame
				return ForMeOn() and not (type(finder) == "table" and finder:IsShown())
			end,
			after = Guard(function(self)
				Alerts.OpenInForMe(self.itemID)
				Dismiss(self)
			end),
			right = Guard(function(self) Dismiss(self) end),
		})
	end
	return toast
end

local function PaintToast(toast, alert)
	local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(alert.link)
	name, quality, icon = Plain(name), tonumber(Plain(quality)), Plain(icon)
	if not name then name = alert.link:match("%[(.-)%]") or ("item " .. tostring(alert.itemID)) end
	if not icon then icon = select(5, C_Item.GetItemInfoInstant(alert.itemID)) end
	toast.icon:SetTexture(icon or 134400)
	if ns.BagMarks then ns.BagMarks.PaintNumber(toast, toast.icon, 52, alert.itemID) end
	local border = ColorManager and ColorManager.GetAtlasDataForLootBorderItemQuality and quality and ColorManager.GetAtlasDataForLootBorderItemQuality(quality)
	if type(border) == "string" then toast.iconBorder:SetAtlas(border) else toast.iconBorder:SetAtlas("loottoast-itemborder-green") end
	if alert.kind == "value" then toast.label:SetText(alert.label or "")
	else toast.label:SetText((LABELS[alert.kind] or LABELS.drop)[ns.Gear.Kind(alert.entry)] or "Wanted item") end
	toast.name:SetText(name)
	local r, g, b = 1, 1, 1
	if quality and C_Item.GetItemQualityColor then
		local qr, qg, qb = C_Item.GetItemQualityColor(quality)
		if type(qr) == "number" then r, g, b = qr, qg, qb end
	end
	toast.name:SetTextColor(r, g, b)
	toast.source:SetText(alert.source or "")
	toast.source:SetShown(alert.source ~= nil)
	toast.star:SetShown(alert.kind ~= "value")
	if alert.kind ~= "value" then ns.CharacterMarks.PaintStar(toast.star, ns.Gear.Star(alert.entry) or "gold") end
end

local function ShowToast(alert)
	local toast = table.remove(pool) or NewToast()
	toast.itemID, toast.link, toast.leaving, toast.held = alert.itemID, alert.link, nil, nil
	PaintToast(toast, alert)
	-- The name waits for the item if the client has not loaded it.
	if not Plain((C_Item.GetItemInfo(alert.link))) and Item and Item.CreateFromItemID then
		local ok, item = pcall(Item.CreateFromItemID, Item, alert.itemID)
		if ok and item and not item:IsItemEmpty() then
			item:ContinueOnItemLoad(Guard(function() if toast.itemID == alert.itemID and toast:IsShown() then PaintToast(toast, alert) end end))
		end
	end
	toasts[#toasts + 1] = toast
	toast:Show()
	ns.Toasts.Push(toast, { kind = "drops", evict = function(t) Dismiss(t, true) end })
	Motion.Stop(toast, "fade")
	if InCombat() then
		toast:SetAlpha(1)
	else
		toast:SetAlpha(0)
		Motion.Run(toast, "fade", FADE_IN, 0, function(p) toast:SetAlpha(p) end)
	end
	StartHold(toast, HOLD)
	return toast
end

function Alerts.Toasts() return toasts end

-- The one toast area (UI/Toasts.lua): on while the toast row is; its move-mode sample a quiet "dropped" through the
-- alert's own test path (no chat line, no sound), held until the mode ends.
local moveSample
if ns.Toasts then
	ns.Toasts.Kind("drops", {
		label = "Drop alert", order = 40,
		on = function() return db ~= nil and db.alertToast and true or false end,
		sample = function(on)
			if on then
				if not db then return end
				local toast = Alerts.Test("drop", { quiet = true })
				if toast then
					Alerts.Hold(toast)
					moveSample = toast
				end
			else
				local toast = moveSample
				moveSample = nil
				-- held: still the sample (a toast dismissed meanwhile went back to the pool and may carry a real alert)
				if toast and toast.held and toast:IsShown() then Dismiss(toast, true) end
			end
		end,
	})
end

--------------------------------------------------------------------------------
-- Opening the item in For me (the toast's click): For me on the item's slot in the Looking For Group window. The window
-- is never opened from addon code (0.80.0, rulebook "Blizzard windows: opened by the player"): the toast's click opens
-- it through our secure layer on the Group Finder micro button (above); without the layer (in combat, the window
-- already open) DF.WhenOpen does it now when the window is up, else when the player opens it, and says how. Not in
-- combat. Returns true when For me showed now.
--------------------------------------------------------------------------------

function Alerts.OpenInForMe(itemID)
	if not itemID or InCombatLockdown() or not ForMeOn() then return false end
	local DF = ns.DungeonFinder
	if not (DF and DF.WhenOpen) then return false end
	local ok, shown = pcall(DF.WhenOpen, function()
		local finder = _G.LFGParentFrame
		if not (type(finder) == "table" and finder:IsShown() and DF.Show and DF.Panel) then return end
		DF.Show(finder, true)
		local panel = DF.Panel(finder)
		if panel and ns.ForMe and ns.ForMe.OpenItem then ns.ForMe.OpenItem(panel, itemID) end
	end, "For me")
	return ok and shown and true or false
end

--------------------------------------------------------------------------------
-- One alert: toast, chat line, sound
--------------------------------------------------------------------------------

Alerts.lines = 0 -- chat lines printed (the self-test counts them)

local function ChatLine(alert)
	local describe = ns.Gear.Describe(alert.entry) or "wanted"
	local text
	if alert.kind == "roll" then
		text = ("%s is up for a roll - %s"):format(alert.link, describe)
	elseif alert.kind == "own" then
		text = ("%s is yours - %s"):format(alert.link, describe)
	elseif alert.source then
		text = ("%s dropped %s - %s"):format(alert.source, alert.link, describe)
	else
		text = ("%s dropped - %s"):format(alert.link, describe)
	end
	if alert.test then text = text .. " (test)" end
	local info = ChatTypeInfo and ChatTypeInfo.LOOT
	local r, g, b = 0, 0.67, 0
	if type(info) == "table" and type(info.r) == "number" then r, g, b = info.r, info.g, info.b end
	DEFAULT_CHAT_FRAME:AddMessage(text, r, g, b)
	Alerts.lines = Alerts.lines + 1
	return text
end

-- alert = { kind = "roll" / "drop" / "own", key, itemID, link, entry, source?, rollID?, test? }. Returns the toast.
function Alerts.Fire(alert)
	if not (db and alert and alert.entry) then return nil end
	if not alert.test and not ns.Gear.Wanted(alert.entry, db.alertFor) then return nil end
	if alert.key and not Fresh(alert.key) then return nil end
	if alert.kind == "roll" and alert.itemID then rolledItem[alert.itemID] = GetTime() end
	local toast
	if db.alertToast then toast = ShowToast(alert) end
	-- quiet (Test mode's toast again in the same session, GearOptions.lua tests.drops): the toast alone
	if db.alertChat and not alert.quiet then ChatLine(alert) end
	if not alert.quiet then Alerts.PlaySound(db[SOUND_KEY[alert.kind] or "soundDrop"]) end
	Alerts.last = alert
	return toast
end

-- Farming's valuable-loot alert (Farming > Alert for loot worth; Recorder.lua's Alert): the same toast with the worth
-- as its label and no star, and the loot toast sound. alert = { itemID, link, label }. Not gated by the Gear settings:
-- Farming's own choice is its switch. Every valuable item alerts (no dedupe: each one is worth the gold).
function Alerts.FireValue(alert)
	if not (alert and alert.itemID and alert.link) then return nil end
	alert.kind = "value"
	local toast = ShowToast(alert)
	Alerts.PlaySound("UI_EPICLOOT_TOAST")
	return toast
end

-- The item behind a link: id, entry (nil when not on a list / the wishlist, or the link is secret).
local function Lookup(link)
	link = Plain(link)
	if type(link) ~= "string" then return nil end
	local id = tonumber(link:match("item:(%d+)"))
	if not id then return nil end
	return id, ns.Gear.RankOf(id, link), link
end
Alerts.Lookup = Lookup

--------------------------------------------------------------------------------
-- Roll frame badge
--------------------------------------------------------------------------------

local badges = setmetatable({}, { __mode = "k" }) -- roll frame -> our badge frame

local function Badge(rollFrame)
	local badge = badges[rollFrame]
	if badge then return badge end
	badge = CreateFrame("Frame", nil, UIParent)
	badge:SetSize(18, 16)
	badge:EnableMouse(false)
	badge.star = badge:CreateTexture(nil, "OVERLAY")
	badge.star:SetAllPoints()
	badge.star:SetAtlas(STAR)
	badge:Hide()
	badges[rollFrame] = badge
	return badge
end
Alerts.Badge = function(rollFrame) return badges[rollFrame] end

-- Shows or hides the star on a roll frame (ours or a stand-in) for the link it rolls on.
local function PaintBadge(rollFrame, link)
	local entry = nil
	if On("alertRollStar") then
		local _, found = Lookup(link)
		if found and ns.Gear.Wanted(found, db.alertFor) then entry = found end
	end
	local badge = badges[rollFrame]
	if not entry then
		if badge then badge:Hide() end
		return nil
	end
	badge = Badge(rollFrame)
	local icon = rollFrame.IconFrame or rollFrame
	badge:SetFrameStrata(rollFrame:GetFrameStrata())
	badge:SetFrameLevel(rollFrame:GetFrameLevel() + 5)
	badge:ClearAllPoints()
	badge:SetPoint("CENTER", icon, "TOPRIGHT", -2, -2)
	ns.CharacterMarks.PaintStar(badge.star, ns.Gear.Star(entry))
	badge:Show()
	return badge
end
Alerts.PaintBadge = PaintBadge

local function RollLink(rollFrame)
	local rollID = Plain(rollFrame.rollID)
	if type(rollID) ~= "number" then return nil end
	local ok, link = pcall(GetLootRollItemLink, rollID)
	return ok and link or nil
end

local hookedRolls = {}
local function HookRollFrames()
	for i = 1, 4 do
		local frame = _G["GroupLootFrame" .. i]
		if type(frame) == "table" and not hookedRolls[frame] then
			hookedRolls[frame] = true
			frame:HookScript("OnShow", Guard(function(self) PaintBadge(self, RollLink(self)) end))
			frame:HookScript("OnHide", Guard(function(self) local badge = badges[self] if badge then badge:Hide() end end))
		end
	end
end

local function RepaintRollFrames()
	for frame in pairs(hookedRolls) do
		if frame:IsShown() then PaintBadge(frame, RollLink(frame)) else local badge = badges[frame] if badge then badge:Hide() end end
	end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local function OnRoll(rollID)
	rollID = Plain(rollID)
	if type(rollID) ~= "number" then return end
	local ok, link = pcall(GetLootRollItemLink, rollID)
	local id, entry, plain = Lookup(ok and link or nil)
	if not entry then return end
	-- Drops of the same item waiting for a roll: the roll only.
	CancelDrops(id)
	Alerts.Fire({ kind = "roll", key = "roll:" .. rollID, itemID = id, link = plain, entry = entry, rollID = rollID })
	C_Timer.After(0, Guard(RepaintRollFrames))
end

local function SourceName(guid)
	guid = Plain(guid)
	if type(guid) ~= "string" then return nil end
	local target = Plain((UnitGUID("target")))
	if target and target == guid then
		local name = Plain((UnitName("target")))
		if type(name) == "string" and name ~= "" then return name end
	end
	return nil
end

local function QueueDrop(alert)
	if pendingDrops[alert.key] then return end -- the loot window reopened on the same corpse within the wait
	pendingDrops[alert.key] = alert
	droppedItem[alert.itemID] = GetTime()
	alert.timer = C_Timer.NewTimer(DROP_WAIT, Guard(function()
		if pendingDrops[alert.key] ~= alert then return end
		pendingDrops[alert.key] = nil
		alert.timer = nil
		Alerts.Fire(alert)
	end))
end

local function OnLootReady()
	local count = Plain((GetNumLootItems()))
	if type(count) ~= "number" then return end
	for slot = 1, count do
		local okLink, link = pcall(GetLootSlotLink, slot)
		local id, entry, plain = Lookup(okLink and link or nil)
		if entry then
			local okSource, guid = pcall(GetLootSourceInfo, slot)
			guid = okSource and Plain(guid) or nil
			local key = (type(guid) == "string" and guid or "loot") .. ":" .. id
			if not fired[key] then
				QueueDrop({ kind = "drop", key = key, itemID = id, link = plain, entry = entry, source = SourceName(guid) })
			end
		end
	end
end

-- Chat patterns from Blizzard's globals ("You receive loot: %s" -> "^You receive loot: (.+)$").
local function Pattern(global, fallback)
	local text = rawget(_G, global)
	if type(text) ~= "string" then text = fallback end
	local escaped = text:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "%%d+")
	return "^" .. escaped .. "$"
end
local SELF_PATTERNS, OTHER_PATTERNS
local function Patterns()
	if SELF_PATTERNS then return end
	SELF_PATTERNS = {
		Pattern("LOOT_ITEM_SELF_MULTIPLE", "You receive loot: %sx%d"), Pattern("LOOT_ITEM_SELF", "You receive loot: %s"),
		Pattern("LOOT_ITEM_PUSHED_SELF_MULTIPLE", "You receive item: %sx%d"), Pattern("LOOT_ITEM_PUSHED_SELF", "You receive item: %s"),
	}
	OTHER_PATTERNS = { Pattern("LOOT_ITEM_MULTIPLE", "%s receives loot: %sx%d."), Pattern("LOOT_ITEM", "%s receives loot: %s.") }
end

-- The bag-diff path for a secret loot line: counts of wanted items per bag, compared on BAG_UPDATE_DELAYED. One read
-- per BAG_UPDATE_DELAYED of only the bags BAG_UPDATE named since the last one (all of them for the first snapshot, or
-- when no BAG_UPDATE came). Items taken out of the bank (bank open) are no loot: no gain is recorded for them.
local counts           -- itemID -> count over every bag (nil = no snapshot yet)
local perBag = {}      -- bag -> { itemID -> count }
local changedBags = {} -- bag -> true (BAG_UPDATE since the last BAG_UPDATE_DELAYED)
local bankOpen = false
-- The mailbox (the user 2026-12-06, report 061224: "..."):
-- what the mail gives - an auction that expired, a purchase, a gift - is not a drop; its "You receive item" lines and
-- bag gains say nothing while the mailbox is open, and for MAIL_GRACE s after (the last attachment's line comes late).
-- MAIL_CLOSED does not come on Forever (2026-12-09: 2959 MAIL_SHOW and not one MAIL_CLOSED in December's report
-- trails), so the flag stood from the first mailbox of a session on and every alert for your own loot after it was
-- lost. The close is the game's own PLAYER_INTERACTION_MANAGER_FRAME_HIDE for the mailbox (what hides Blizzard's
-- MailFrame, PlayerInteractionFrameManager.lua), and the window itself has the last word: not on screen, not open.
local mailOpen, mailClosedAt = false, -100
local MAIL_GRACE = 2
local MAIL_INFO = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo
local function MailShown()
	local frame = rawget(_G, "MailFrame")
	if type(frame) ~= "table" or not frame.IsShown then return false end
	local ok, shown = pcall(frame.IsShown, frame)
	return ok and shown == true
end
local function FromMail()
	if mailOpen and not MailShown() then mailOpen = false end
	return mailOpen or GetTime() - mailClosedAt < MAIL_GRACE
end
Alerts.FromMail = FromMail
local secretSeen, gained = -100, {}
Alerts.reads = 0 -- container slots read (the harness counts them)

local function LAST_BAG() return tonumber(NUM_TOTAL_BAG_FRAMES) or 5 end

local function ReadBag(bag)
	local out = {}
	local slots = Plain((C_Container.GetContainerNumSlots(bag))) or 0
	for slot = 1, slots do
		Alerts.reads = Alerts.reads + 1
		local info = C_Container.GetContainerItemInfo(bag, slot)
		local id = info and tonumber(Plain(info.itemID))
		if id and ns.Gear.RankOf(id) then out[id] = (out[id] or 0) + (tonumber(Plain(info.stackCount)) or 1) end
	end
	return out
end

local function FireOwn(id, link)
	local entry = ns.Gear.RankOf(id, link)
	if not entry then return end
	if not link then
		local _, itemLink = C_Item.GetItemInfo(id)
		link = Plain(itemLink) or ("item:" .. id)
	end
	-- It is yours: a "dropped" still waiting for it says nothing more.
	CancelDrops(id)
	Alerts.Fire({ kind = "own", key = "own:" .. id, itemID = id, link = link, entry = entry })
end

local function OnBagsChanged()
	if not ns.Gear.HasLists() then counts = nil wipe(perBag) wipe(changedBags) return end
	local bags = {}
	if not counts or not next(changedBags) then
		for bag = 0, LAST_BAG() do bags[#bags + 1] = bag end
	else
		for bag in pairs(changedBags) do
			if type(bag) == "number" and bag >= 0 and bag <= LAST_BAG() then bags[#bags + 1] = bag end
		end
	end
	wipe(changedBags)
	local first = counts == nil
	local was = counts or {}
	local now = {}
	for id, n in pairs(was) do now[id] = n end
	for _, bag in ipairs(bags) do
		local old, new = perBag[bag] or {}, ReadBag(bag)
		for id, n in pairs(old) do now[id] = (now[id] or 0) - n end
		for id, n in pairs(new) do now[id] = (now[id] or 0) + n end
		perBag[bag] = new
	end
	for id, n in pairs(now) do if n <= 0 then now[id] = nil end end
	counts = now
	if first or bankOpen or FromMail() then return end
	local t = GetTime()
	for id, n in pairs(now) do
		if n > (was[id] or 0) then
			gained[id] = t
			if t - secretSeen < 3 then FireOwn(id) end
		end
	end
end

local function OnChatLoot(text, player)
	if FromMail() then return end
	if issecret(text) or type(text) ~= "string" then
		-- The text is secret: the bags tell what came in (both orders: the bag update may come first).
		secretSeen = GetTime()
		for id, at in pairs(gained) do
			if secretSeen - at < 3 then FireOwn(id) end
		end
		return
	end
	Patterns()
	for _, pattern in ipairs(SELF_PATTERNS) do
		local link = text:match(pattern)
		if link then
			local id, entry, plain = Lookup(link)
			if entry then
				CancelDrops(id) -- yours: a "dropped" still waiting for it says nothing more
				Alerts.Fire({ kind = "own", key = "own:" .. id, itemID = id, link = plain, entry = entry })
			end
			return
		end
	end
	for _, pattern in ipairs(OTHER_PATTERNS) do
		local who, link = text:match(pattern)
		if who and link then
			local id, entry, plain = Lookup(link)
			-- A roll alert for it already, or its corpse's "dropped" (fired or waiting) within the window: the
			-- winner's line stays quiet.
			if entry and not rolledItem[id] and not droppedItem[id] then
				Alerts.Fire({ kind = "drop", key = "loot:" .. who .. ":" .. id, itemID = id, link = plain, entry = entry, source = who })
			end
			return
		end
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, ...)
	if not db then return end
	Prune(GetTime()) -- the dedupe tables lose what is past the window before anything is checked
	if event == "START_LOOT_ROLL" then
		OnRoll(...)
	elseif event == "LOOT_READY" then
		OnLootReady()
	elseif event == "CHAT_MSG_LOOT" then
		OnChatLoot(...)
	elseif event == "BAG_UPDATE" then
		local bag = Plain((...))
		if type(bag) == "number" then changedBags[bag] = true end
	elseif event == "BAG_UPDATE_DELAYED" then
		OnBagsChanged()
	elseif event == "MAIL_SHOW" then
		mailOpen = true
	elseif event == "MAIL_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and MAIL_INFO ~= nil and Plain((...)) == MAIL_INFO) then
		if mailOpen then mailOpen, mailClosedAt = false, GetTime() end
	elseif event == "BANKFRAME_OPENED" then
		bankOpen = true
	elseif event == "BANKFRAME_CLOSED" then
		-- What moved while it was open is the new snapshot (read on the next BAG_UPDATE_DELAYED, without gains).
		bankOpen = false
	end
end))

local EVENTS = { "START_LOOT_ROLL", "LOOT_READY", "CHAT_MSG_LOOT", "BAG_UPDATE", "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	"MAIL_SHOW", "MAIL_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }
local function Register(on)
	for _, event in ipairs(EVENTS) do
		if on then
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		else
			events:UnregisterEvent(event)
		end
	end
end

--------------------------------------------------------------------------------
-- Test (options): a fake event through the same path, with your first BiS item; Roll also shows a preview roll frame
--------------------------------------------------------------------------------

local SAMPLE_ITEM = 7690 -- Ebon Vise, the mockup's item, when no list has one
local preview
local testCount = 0

function Alerts.Preview(show, link)
	if not show then
		if preview then preview:Hide() local badge = badges[preview] if badge then badge:Hide() end end
		return preview
	end
	if not preview then
		preview = CreateFrame("Frame", "SpookieUIDropAlertsPreview", UIParent, "BackdropTemplate")
		preview:SetSize(243, 64)
		preview:SetFrameStrata("DIALOG")
		preview:SetPoint("TOP", UIParent, "TOP", 0, -160)
		if preview.SetBackdrop then
			preview:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				tile = true, tileSize = 16, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
			preview:SetBackdropColor(0, 0, 0, 0.9)
		end
		preview.IconFrame = CreateFrame("Frame", nil, preview)
		preview.IconFrame:SetSize(40, 40)
		preview.IconFrame:SetPoint("LEFT", 12, 0)
		preview.icon = preview.IconFrame:CreateTexture(nil, "ARTWORK")
		preview.icon:SetAllPoints()
		preview.name = preview:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		preview.name:SetPoint("LEFT", preview.IconFrame, "RIGHT", 10, 0)
		preview.name:SetWidth(170)
		preview.name:SetJustifyH("LEFT")
		preview.name:SetWordWrap(false)
		preview.close = CreateFrame("Button", nil, preview, "UIPanelCloseButton")
		preview.close:SetPoint("TOPRIGHT", 2, 2)
		preview.close:SetScript("OnClick", function() Alerts.Preview(false) end)
		preview:SetScript("OnHide", function(self) local badge = badges[self] if badge then badge:Hide() end end)
	end
	local id = link and tonumber(link:match("item:(%d+)")) or SAMPLE_ITEM
	local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(link or id)
	preview.icon:SetTexture(Plain(icon) or select(5, C_Item.GetItemInfoInstant(id)) or 134400)
	preview.name:SetText(Plain(name) or (link and link:match("%[(.-)%]")) or ("item " .. id))
	local q = tonumber(Plain(quality))
	if q and C_Item.GetItemQualityColor then
		local r, g, b = C_Item.GetItemQualityColor(q)
		if type(r) == "number" then preview.name:SetTextColor(r, g, b) end
	end
	preview:Show()
	return preview
end

-- kind: "roll" / "drop" / "own"; opts.rollID: a fixed roll ID (the dedupe test); opts.quiet: no chat line or sound.
-- Returns the toast, the alert.
function Alerts.Test(kind, opts)
	opts = opts or {}
	local id = ns.Gear.FirstItem() or SAMPLE_ITEM
	local entry = ns.Gear.RankOf(id) or { rank = 1, slot = "hands", list = "test" }
	local _, link = C_Item.GetItemInfo(id)
	link = Plain(link) or ("|cff0070dd|Hitem:" .. id .. "::::::::::::|h[item " .. id .. "]|h|r")
	testCount = testCount + 1
	local key = opts.rollID and ("roll:" .. opts.rollID) or ("test:" .. kind .. ":" .. testCount)
	local alert = { kind = kind, key = key, itemID = id, link = link, entry = entry, test = true,
		source = kind == "drop" and "Test dummy" or nil, quiet = opts.quiet }
	local toast = Alerts.Fire(alert)
	if kind == "roll" then
		local frame = Alerts.Preview(true, link)
		-- The badge as on a real roll frame (it shows whatever "Alert for" says for a test).
		local badge = Badge(frame)
		badge:SetFrameStrata(frame:GetFrameStrata())
		badge:SetFrameLevel(frame:GetFrameLevel() + 5)
		badge:ClearAllPoints()
		badge:SetPoint("CENTER", frame.IconFrame, "TOPRIGHT", -2, -2)
		ns.CharacterMarks.PaintStar(badge.star, ns.Gear.Star(entry) or "gold")
		badge:SetShown(db and db.alertRollStar and true or false)
	end
	return toast, alert
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local started
function Alerts.Refresh(settings)
	db = settings
	local on = Alerts.AnyOn(db)
	Register(on)
	if on and not started then
		started = true
		HookRollFrames()
		if ns.Gear then ns.Gear.OnChange(function() counts = nil end) end
	end
	if started then RepaintRollFrames() end
	if not on then
		for i = #toasts, 1, -1 do Dismiss(toasts[i], true) end
		Alerts.Preview(false)
	end
end
