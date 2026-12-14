-- Blizzard's alerts in a place of the player's own (0.99.112; the user 2026-11-14: "...").
--
-- Blizzard's side (Blizzard_FrameXML/Mainline/AlertFrames.xml / .lua, AlertFrameSystems.lua, this client's source):
--   * AlertFrame (AlertFrameMixin over AlertContainerMixin) is a plain 10 x 10 Frame at UIParent BOTTOM 0, 128 - no
--     secure template (live dump: references/live/launch/frames.txt "AlertFrame|Frame|UIParent|MEDIUM|1|hidden|10x10").
--     It is the root of every alert's chain: AlertContainerMixin:UpdateAnchors starts from its baseAnchorFrame (itself)
--     and each subsystem anchors its alerts on the one before - a queued alert BOTTOM on the previous TOP + 10 - so loot
--     won, loot upgrades, money, achievements, criteria, recipes, new pets and mounts... all follow it.
--   * Nothing re-anchors AlertFrame itself: no SetPoint on it anywhere in the source (its XML anchor only), no UIParent
--     managed-frame position, no Edit Mode system. The Account Store and the Perks Program swap the chain's base for
--     their own frame while they are open (SetBaseAnchorFrame / ResetBaseAnchorFrame) and give it back: AlertFrame does
--     not move then either. So a place of ours is one ClearAllPoints + SetPoint and stays: no hook, no watcher.
--   * The alerts are parented to UIParent (the container's fullscreenFrame), not to AlertFrame: a scale on AlertFrame
--     would not reach them. Our size is set on each alert as Blizzard shows it: a post-hook of the global function
--     AlertFrame_ShowNewAlert (a global: allowed - rulebook "hooksecurefunc on a Blizzard manager frame"), installed the
--     first time a size other than 100 % is chosen. An alert is a plain ContainedAlertFrame button (no protection), so
--     its scale is set in combat too.
--   * Two frames sit in the chain that Blizzard places itself: GroupLootContainer (the roll frames, a bottom managed
--     frame, priority 30) and TalkingHeadFrame (priority 0, while in its default Edit Mode place). While one of them
--     shows, the alerts after it stack on it, as in Blizzard's place - they are not ours to move.
--   * Moving AlertFrame from addon code is safe in and out of combat (alerts come in combat): it is not protected and no
--     protected frame hangs on it. Should a client ever protect it, a place asked for in combat waits for its end.
--
-- The place (General > Toasts > Game alerts; launchers.gameAlerts):
--   "blizzard" Blizzard's place: nothing of AlertFrame is touched (after a place of ours this session, Blizzard's point
--              read before our first move is set back, once).
--   "toasts"   with SpookieUI's toasts (UI/Toasts.lua): beside the toast area, 10 from its side that faces the screen's
--              middle (the other side when that one has no room), the first alert's bottom level with the area's anchor
--              (its bottom growing up, its top growing down), lowered when needed so two alerts (2 x 106 x the size)
--              always fit under the screen's top. Why beside and not over it (review 2026-11-14): Blizzard's chain always
--              grows up and AlertFrame is not clamped, so a stack over the area went off the top of the screen for an
--              area near the top (Grow Down is offered for that) or a tall Grow Up stack; and a place over a Grow Up
--              stack would move with every toast. Beside, the two stacks never cover each other whatever either does,
--              and the alerts keep still while our toasts come and go. No room on either side: Blizzard's place. Placed
--              by numbers (BOTTOM on UIParent), again whenever the area moves or changes (Toasts.lua calls Follow).
--   "own"      launchers.alertsPoint = { x, y }: AlertFrame's bottom centre from the screen's centre (UIParent units),
--              set in the one move mode ("Game alerts") over a stand-in drawn like a loot-won alert.
-- The size: launchers.alertsScale, 50-200 % (100 = Blizzard's, nothing hooked).
-- Default: Blizzard's place in every setup but Spookie's, where it is With SpookieUI's toasts (the user's own wish).

local _, ns = ...

local MODULE_ID = "launchers"
local Guard = ns.Guard("game alerts")
local issecret = issecretvalue or function() return false end

local A = {}
ns.GameAlerts = A

local W_ALERT, H_ALERT = 276, 96 -- LootWonAlertFrameTemplate
local GAP = 10                   -- each alert 10 over the one before (AlertFrameQueueMixin:AdjustAnchors)
local BASE_H = 10                -- AlertFrame's own height
local HOME_Y = 128               -- AlertFrames.xml: BOTTOM 0, 128 on UIParent
local moved = false  -- AlertFrame is at a place of ours (this session)
local home           -- Blizzard's point, read before our first move
local hooked = false -- AlertFrame_ShowNewAlert post-hooked (once a size of ours was chosen)
local waiting        -- our events frame, only while a place waits for the end of combat
local holder, sample

local function Num(value)
	if issecret(value) or type(value) ~= "number" or value ~= value then return nil end
	return value
end

local function Settings() return ns.GetDB and ns.GetDB(MODULE_ID) or nil end

local function Mode()
	local db = Settings()
	local mode = db and db.gameAlerts
	if mode == "toasts" or mode == "own" then return mode end
	return "blizzard"
end

local function SavedPoint()
	local db = Settings()
	local p = db and db.alertsPoint
	if type(p) == "table" and Num(p[1]) and Num(p[2]) then return p end
	return nil
end

-- Our size as a scale factor (1 = Blizzard's).
local function Scale()
	local db = Settings()
	local percent = Num(db and db.alertsScale)
	if not percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

local function Root()
	local frame = rawget(_G, "AlertFrame")
	if type(frame) == "table" and frame.SetPoint and frame.ClearAllPoints and frame.GetPoint then return frame end
	return nil
end

local function ToastArea() return ns.Toasts and ns.Toasts.Holder and ns.Toasts.Holder() or nil end

-- Two numbers differ beyond a float's rounding (a scale reads back as 1.1499999761581 for 1.15).
local function Differs(a, b) return math.abs((a or 0) - (b or 0)) > 0.001 end

-- With the toasts: where the first alert stands beside the toast area - its bottom centre in UIParent units from the
-- bottom left - or nil when neither side has room (Blizzard's place then). See the header.
local function BesideToasts()
	local area = ToastArea()
	local rect = area and ns.MoveMode and ns.MoveMode.Rect(area)
	if not rect then return nil end
	local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
	local k = Scale()
	local half = W_ALERT / 2 * k
	-- The area as wide as its widest toast (Toasts.ROOM_W, in the rect's units) around its middle - a fixed width, so the
	-- alerts keep still when a wider toast comes or goes (0.99.115: worked out from the stack's width now, they jumped
	-- sideways with every rare alert); a wider stack than that still counts whole.
	local holderW, roomW = Num(area:GetWidth()), ns.Toasts and ns.Toasts.ROOM_W
	local w = rect.w
	if holderW and holderW > 0 and roomW then w = math.max(w, rect.w * roomW / holderW) end
	local middle = rect.l + rect.w / 2
	local left, right = middle - w / 2 - GAP - half, middle + w / 2 + GAP + half
	local function Fits(x) return x - half >= 0 and x + half <= W end
	local first, second = right, left
	if middle >= W / 2 then first, second = left, right end
	local x = (Fits(first) and first) or (Fits(second) and second) or nil
	if not x then return nil end
	local down = ns.Toasts and ns.Toasts.Grow and ns.Toasts.Grow() == "down"
	local y = down and (rect.b + rect.h) or rect.b
	y = math.max(0, math.min(y, H - 2 * (H_ALERT + GAP) * k))
	return x, y
end

-- The point we want AlertFrame at: { point, relativeTo, relativePoint, x, y }, or nil for Blizzard's.
local function Wanted(frame)
	local mode = Mode()
	if mode == "toasts" then
		local x, y = BesideToasts()
		if x then
			local fs = Num(ns.Call(frame.GetEffectiveScale, frame))
			local us = Num(UIParent:GetEffectiveScale())
			local c = (fs and us and fs > 0) and us / fs or 1
			-- AlertFrame's bottom: the first alert's bottom less its own height and the alert's offset (10 x the size)
			return { "BOTTOM", UIParent, "BOTTOMLEFT", x * c, (y - BASE_H - GAP * Scale()) * c }
		end
	elseif mode == "own" then
		local p = SavedPoint()
		if p then
			local fs = Num(ns.Call(frame.GetEffectiveScale, frame))
			local us = Num(UIParent:GetEffectiveScale())
			local k = (fs and us and fs > 0) and us / fs or 1
			return { "BOTTOM", UIParent, "CENTER", p[1] * k, p[2] * k }
		end
	end
	return nil
end

local function AtPoint(frame, want)
	if Num(ns.Call(frame.GetNumPoints, frame)) ~= 1 then return false end
	local ok, point, rel, relPoint, x, y = pcall(frame.GetPoint, frame, 1)
	x, y = ok and Num(x), ok and Num(y)
	return ok and point == want[1] and rel == want[2] and relPoint == want[3] and x and y
		and math.abs(x - want[4]) < 0.5 and math.abs(y - want[5]) < 0.5 or false
end

local function ReadHome(frame)
	if Num(ns.Call(frame.GetNumPoints, frame)) ~= 1 then return nil end
	local ok, point, rel, relPoint, x, y = pcall(frame.GetPoint, frame, 1)
	if not ok then return nil end
	if issecret(point) or issecret(relPoint) or not ns.IsPlain(rel) then return nil end
	x, y = Num(x), Num(y)
	if type(point) ~= "string" or type(relPoint) ~= "string" or type(rel) ~= "table" or not (x and y) then return nil end
	return { point, rel, relPoint, x, y }
end

local function Protected(frame)
	local ok, protected = pcall(function() return frame.IsProtected and frame:IsProtected() end)
	return ok and protected == true
end

-- A place asked for in combat on a client that protects AlertFrame waits for the end of combat (never on this one).
local Place
local function WaitForCombat()
	if not waiting then
		waiting = CreateFrame("Frame")
		waiting:SetScript("OnEvent", Guard(function(self)
			self:UnregisterAllEvents()
			Place()
		end))
	end
	waiting:RegisterEvent("PLAYER_REGEN_ENABLED")
end

-- AlertFrame at the place we want, or back at Blizzard's once we moved it; otherwise nothing is touched.
function Place()
	local frame = Root()
	if not frame then return end
	local want = Wanted(frame)
	if not want and not moved then return end
	if InCombatLockdown() and Protected(frame) then WaitForCombat() return end
	if want then
		if moved and AtPoint(frame, want) then return end
		if not moved then home = ReadHome(frame) end
		frame:ClearAllPoints()
		frame:SetPoint(want[1], want[2], want[3], want[4], want[5])
		moved = true
	else
		frame:ClearAllPoints()
		if home then
			frame:SetPoint(home[1], home[2], home[3], home[4], home[5])
		else
			frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, HOME_Y) -- AlertFrames.xml's anchor
		end
		moved, home = false, nil
	end
end

-- The size, on each alert as Blizzard shows it (its anchors are set just before: AddAlertFrame -> UpdateAnchors ->
-- AlertFrame_ShowNewAlert). The hook stays until /reload; at 100 % it sets nothing new (an alert scaled before goes
-- back to 1 the next time it shows). Only AlertFrame's own alerts (their container, set by Blizzard's SetAlertContainer:
-- AlertFrameIntrinsic.lua, AlertFrames.lua ContainFrame): ChatAlertFrame's - the Battle.net toast (with its own size,
-- BNetToast.lua), the time alarm, the voice chat prompt, social and delve toasts - go through the same function and
-- are left alone (review 2026-11-14).
local function OnShowAlert(frame)
	if type(frame) ~= "table" or not frame.SetScale then return end
	local root = Root()
	if not root or rawget(frame, "alertContainer") ~= root then return end
	local k = Scale()
	local now = Num(ns.Call(frame.GetScale, frame)) or 1
	if Differs(now, k) then frame:SetScale(k) end
end

local function Hook()
	if hooked or Scale() == 1 then return end
	if type(rawget(_G, "AlertFrame_ShowNewAlert")) ~= "function" then return end
	hooked = true
	hooksecurefunc("AlertFrame_ShowNewAlert", Guard(OnShowAlert))
end

--------------------------------------------------------------------------------
-- The move mode's holder and stand-in (where the first alert stands: 10 over AlertFrame's top)
--------------------------------------------------------------------------------

-- Where AlertFrame's bottom centre is, in UIParent units from its bottom left: ours, else Blizzard's.
local function BaseSpot()
	local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
	if Mode() == "own" then
		local p = SavedPoint()
		if p then return W / 2 + p[1], H / 2 + p[2] end
	end
	if Mode() == "toasts" then
		local x, y = BesideToasts()
		if x then return x, y - BASE_H - GAP * Scale() end
	end
	-- Blizzard's place: its XML point (nothing moves AlertFrame but us), not read from the frame - its rectangle is not
	-- ours to ask for while it is Blizzard's (docs/harness/toasts.lua: nothing of SpookieUI touches it then).
	return W / 2, HOME_Y
end

local function PlaceHolder()
	if not holder then return end
	local k = Scale()
	holder:SetScale(k)
	holder:ClearAllPoints()
	-- The first alert: AlertFrame's top and the alert's own offset, 10 in the alert's units (10 x the size).
	local x, y = BaseSpot()
	holder:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x / k, (y + BASE_H + GAP * k) / k)
end

local function Holder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpookieUIGameAlertsHolder", UIParent)
	holder:SetSize(W_ALERT, H_ALERT)
	holder:SetFrameStrata("HIGH")
	holder:SetMovable(true) -- the move mode's drag (StartMoving)
	holder:SetClampedToScreen(true)
	holder:EnableMouse(false)
	PlaceHolder()
	return holder
end
A.Holder = Holder

-- Drawn like the loot-won alert (LootWonAlertFrameTemplate): its toast art, an item in its slot, "You Won!" in gold and
-- an item's name in its quality colour. Our own frame inside the holder; Blizzard's alerts are never shown from here.
local function Sample()
	if sample then return sample end
	sample = CreateFrame("Frame", nil, Holder())
	sample:SetAllPoints()
	local bg = sample:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	if bg:SetTexture("Interface\\LootFrame\\LootToast") ~= false then
		bg:SetTexCoord(0.28222656, 0.55175781, 0.57812500, 0.95312500)
	else
		bg:SetColorTexture(0, 0, 0, 0.75)
	end
	local icon = sample:CreateTexture(nil, "ARTWORK")
	icon:SetSize(38, 38)
	icon:SetPoint("TOPLEFT", 26, -27)
	icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
	local label = sample:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	label:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 4)
	label:SetJustifyH("LEFT")
	label:SetText(type(rawget(_G, "YOU_WON_LABEL")) == "string" and rawget(_G, "YOU_WON_LABEL") or "You Won!")
	local name = sample:CreateFontString(nil, "ARTWORK", "GameFontNormalMed3")
	name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 13, -15)
	name:SetWidth(167)
	name:SetJustifyH("LEFT")
	name:SetTextColor(0.12, 1, 0)
	name:SetText("Ridgeback Pants of the Monkey")
	sample.label, sample.name = label, name
	sample:Hide()
	return sample
end

function A.Sample(on)
	if on then
		PlaceHolder()
		Sample():Show()
	elseif sample then
		sample:Hide()
	end
end

-- After a drop or a nudge: My own place, AlertFrame's bottom centre from the holder's (the first alert's) bottom.
local function Save()
	local db = Settings()
	local rect = ns.MoveMode and ns.MoveMode.Rect(Holder())
	if db and rect then
		local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
		db.alertsPoint = { math.floor(rect.l + rect.w / 2 - W / 2 + 0.5), math.floor(rect.b - BASE_H - GAP * Scale() - H / 2 + 0.5) }
		db.gameAlerts = "own"
	end
	A.Refresh()
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

-- General's Refresh (and the toast area's): the place, the size's hook when wanted, the move mode's stand-in.
function A.Refresh()
	Place()
	Hook()
	PlaceHolder()
end

-- The toast area moved or changed (UI/Toasts.lua): AlertFrame follows by its anchor; the move mode's box too.
function A.Follow()
	if Mode() ~= "toasts" then return end
	Place()
	PlaceHolder()
	if ns.MoveMode and ns.MoveMode.PlaceBoxOf then ns.MoveMode.PlaceBoxOf("gameAlerts") end
end

function A.Move()
	local MoveMode = ns.MoveMode
	if not MoveMode or InCombatLockdown() then return false end
	if MoveMode.IsActive() then MoveMode.Choose("gameAlerts") return true end
	return MoveMode.Enter("own", "gameAlerts")
end

-- Back to Blizzard's place (the page's Reset; the move mode's Reset To Default Position does the same through its keys).
function A.Reset()
	if InCombatLockdown() then return end
	local db = Settings()
	if db then db.alertsPoint = false end
	ns.SetOption(MODULE_ID, "gameAlerts", "blizzard")
	A.Refresh()
end

-- Every text PlaceNote can say (the options row measures its note column by them: UI/Panel.lua NoteRoom).
A.PLACE_NOTES = { "Moved", "Blizzard's place", "With SpookieUI's toasts" }
function A.PlaceNote()
	local mode = Mode()
	if mode == "own" then return SavedPoint() and A.PLACE_NOTES[1] or A.PLACE_NOTES[2] end
	if mode == "toasts" then return A.PLACE_NOTES[3] end
	return A.PLACE_NOTES[2]
end
-- Read only, for the harness (docs/harness/gamealerts.lua).
function A.Moved() return moved end
function A.Hooked() return hooked end
function A.StandIn() return sample end
A.GAP = GAP

-- The one move mode: the stand-in at the first alert's spot; a drop makes it My own place. Its default centre is the
-- first alert in Blizzard's place on a 768-high screen: 128 + 10 + 10 + 96 / 2 - 384.
ns.MoveMode.Register("gameAlerts", {
	label = "Game alerts", module = MODULE_ID, keys = { "gameAlerts", "alertsPoint" }, default = { 0, 128 + BASE_H + GAP + H_ALERT / 2 - 384 },
	quick = { { key = "gameAlerts", label = "Place" }, { key = "alertsScale", label = "Size" } }, size = "alertsScale",
	strata = "HIGH",
	enabled = function() return true end,
	frame = Holder,
	sample = Guard(function(on) A.Sample(on) end),
	save = Save,
	apply = function() A.Refresh() end,
})
