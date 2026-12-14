-- Layer on the map (2026-11-15; the user's decisions 2 and 4): a round button on the map's rail, its own group just above
-- SpookieUI's (Modules/Guide/MapRail.lua, Rail.Add), and since 0.99.135 the Layer window it opens (below: it stays when the
-- map closes; the user's request of 2026-11-15 replaced the panel beside the button). Blizzard's language, as the rail's other panels
-- (docs/DESIGN.md 5 "Controls on a Blizzard frame"): the dropdown art, Blizzard's fonts and button templates, words in
-- tooltips, little text (the user's "..." rule):
--   the button   Astral Recall's swirl (Spell_Nature_AstralRecal, a vanilla icon [guess: shipped on Forever, checked
--                by sight]), the layer's number every player shares as a small badge at its foot, the ring green while
--                hosting.
--   the window   see "The Layer bar (v3" below; /spookie layer opens it too.
-- Built only when the Layer module starts (Attach), and the rail builds the button with itself; the window on its first
-- open. Nothing here when Layer is off or dormant (the button is not wanted then, the window closes).

local _, ns = ...

local Guard = ns.Guard("layer")
local Plain = ns.Plain

local LP = {}
ns.LayerPanel = LP

local ICON = "Interface\\Icons\\Spell_Nature_AstralRecal"
local GREEN_RING = { 0.35, 1, 0.35 }

local button -- the rail's button, once the rail built it

local function Rail() return ns.MapRail end
local function Layer() return ns.Layer end

--------------------------------------------------------------------------------
-- The rail button: the badge and the ring
--------------------------------------------------------------------------------

local function Badge()
	if not button then return end
	local L = Layer()
	local key = L.Key() or (L.Testing() and L.TEST_KEY) or nil -- (Test mode: a stand-in number)
	if L.Private() then key = nil end -- (every creature its own number: nothing every player shares to show)
	local badge = button.badge
	if key then
		badge.text:SetText(key)
		local w = Plain(badge.text:GetStringWidth(), "number") or 20
		badge:SetWidth(math.ceil(w) + 6)
		badge:Show()
	else
		badge:Hide()
	end
	local ring = button.ring
	if L.Hosting() or L.Testing() then ring:SetVertexColor(GREEN_RING[1], GREEN_RING[2], GREEN_RING[3]) else ring:SetVertexColor(1, 1, 1) end
end

local function Built(b)
	button = b
	local badge = CreateFrame("Frame", nil, b)
	badge:SetFrameLevel(b:GetFrameLevel() + 2)
	badge:SetHeight(11)
	badge:SetPoint("BOTTOM", b, "BOTTOM", 0, -3)
	local back = badge:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.78)
	badge.text = Rail().Font(badge, "GameFontHighlightSmall", 9)
	badge.text:SetPoint("CENTER", 0, 0)
	badge:Hide()
	b.badge = badge
	Badge()
end

local function Tip(b)
	local R, L = Rail(), Layer()
	R.TipLeft(b)
	local key = not L.Private() and L.Key() or nil
	GameTooltip:AddLine(key and ("Layer " .. key) or "Layer", R.White())
	local text = L.Status()
	GameTooltip:AddLine(text, R.White())
	GameTooltip:AddLine("Click: the Layer window", R.Green())
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- The Layer bar (v3, 2026-11-29; docs/mockups/layer-panel-v3.html, option G - the user: "...")
--------------------------------------------------------------------------------
-- 142 x 26 on UIParent, HIGH strata, a faint dark box (the tooltip's ink at a low alpha, a grey 1-unit edge). Inside:
-- ONE red Blizzard button (UIPanelButtonTemplate, 92 x 22) that says what a click does, in the same spot - Swap, Stop
-- while an ask runs, Stop with a gold edge while an invite waits (it is accepted in Blizzard's own popup: that dialog
-- declines by itself when an addon hides it, GameDialogDefs.lua PARTY_INVITE OnHide), Leave group once you joined a
-- host's group - and beside it the swaps used this hour ("8/16", light red at 16). Everything else is in the
-- GameTooltip: zone, the hour's count in words, the status in its colour, the click hint, "Hosting" while Host is on.
-- Host is turned on and off only in the options (Layer swap: Host) - report 20261208-073357: the bar's right-click
-- did nothing on a greyed Swap and does not belong here. A left press on the box moves it (0.99.137); place and open state kept in the layer settings'
-- `window` record. The friends list and the recent layers of the old bar are gone from here (LayerFriends still runs:
-- Hop is /spookie hop and the guild's numbers).

local BAR_W, BAR_H, BTN_W, BTN_H = 142, 26, 92, 22
LP.BAR_W, LP.BAR_H = BAR_W, BAR_H
local BAD = { 1, 0.45, 0.40 }

local win -- the bar, once built
local function Gold() return Rail().Gold() end

local function Saved()
	local db = ns.GetDB("layer")
	if not db then return {} end
	if type(db.window) ~= "table" then db.window = {} end
	return db.window
end

-- What the button says and does now: label, action ("swap" / "stop" / "leave" / nil), enabled, glow (an invite waits).
function LP.ButtonState()
	local L = Layer()
	if not L.Running() then return "Swap", nil, false, false end
	local asking, phase = L.Asking()
	if asking then return "Stop", "stop", true, false end
	if phase == "invited" then return "Stop", "stop", true, true end
	if (phase == "joined" or phase == "moved") and IsInGroup() then return "Leave group", "leave", true, false end
	if L.Blocked() then return "Swap", nil, false, false end
	return "Swap", "swap", true, false
end

-- The count beside the button: the swaps made in this zone's hour where layer numbers are private, else the shared
-- number. 0.99.448: no "/10" - the game moved the player past ten (report 20261208-074428); light red only while the
-- game's own refusal holds the zone (L.Held).
local function Count()
	local L = Layer()
	if L.Private() then
		return tostring(L.MovesUsed()), (L.Held())
	end
	return L.Key() or "?", false
end

local function Tip(owner)
	local L, R = Layer(), Rail()
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPLEFT", win, "BOTTOMLEFT", 0, -4)
	GameTooltip:AddLine("Layer", R.White())
	local _, zoneName = L.Zone()
	if zoneName then GameTooltip:AddLine(zoneName, Gold()) end
	if L.Private() then
		local used = L.MovesUsed()
		GameTooltip:AddLine(used == 1 and "1 swap in this zone this hour" or ("%d swaps in this zone this hour"):format(used), R.White())
		local held, left = L.Held()
		if held then
			GameTooltip:AddLine(("The game refused one: try again in %d min, or in another zone"):format(math.max(1, math.ceil(left / 60))), BAD[1], BAD[2], BAD[3])
		end
	end
	local status = L.Status()
	if status and status ~= "" then GameTooltip:AddLine(status, R.Grey(), true) end
	local label, action, enabled, glow = LP.ButtonState()
	if glow then GameTooltip:AddLine("Accept the invite in its window", Gold()) end
	if enabled and action then GameTooltip:AddLine("Click: " .. label, R.Green()) end
	if ns.GetDB("layer").host == true then GameTooltip:AddLine("Hosting", R.Green()) end
	GameTooltip:Show()
end

local function Draw(force)
	if not (win and (force or win:IsShown())) then return end
	local label, action, enabled, glow = LP.ButtonState()
	win.swap:SetText(label)
	win.swap.action = action
	win.swap:SetEnabled(enabled)
	for _, t in ipairs(win.glow) do t:SetShown(glow) end
	local text, full = Count()
	win.count:SetText(text)
	if full then win.count:SetTextColor(BAD[1], BAD[2], BAD[3]) else win.count:SetTextColor(Rail().White()) end
	if GameTooltip:IsOwned(win) or GameTooltip:IsOwned(win.swap) then Tip(GameTooltip:GetOwner()) end
end
LP.Draw = Draw

-- Its place: saved, else at the screen's right, a third down.
local function Place()
	local w = Saved()
	win:ClearAllPoints()
	if type(w.point) == "string" and ns.PlaceNumber(w.x) and ns.PlaceNumber(w.y) then
		win:SetPoint(w.point, UIParent, w.point, w.x, w.y)
	else
		win:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260, -220)
	end
end

local function Act(action)
	local L = Layer()
	if action == "swap" then L.Swap()
	elseif action == "stop" then L.Stop()
	elseif action == "leave" then if IsInGroup() then pcall(C_PartyInfo.LeaveParty) end end
	Draw()
end

local function Build()
	if win then return win end
	local R = Rail()
	win = CreateFrame("Frame", "SpookieUILayerWindow", UIParent)
	win:SetFrameStrata("HIGH")
	win:SetToplevel(true)
	win:EnableMouse(true)
	win:SetMovable(true)
	win:SetClampedToScreen(true)
	win:SetSize(BAR_W, BAR_H)
	local function Press(self, button)
		if button ~= "LeftButton" then return end
		self:Raise()
		self.moving = true
		self:StartMoving()
	end
	local function Stop(self)
		if not self.moving then return end
		self.moving = nil
		self:StopMovingOrSizing()
		local point, _, _, x, y = self:GetPoint(1)
		local w = Saved()
		w.point, w.x, w.y = point, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5)
	end
	win:SetScript("OnMouseDown", Press)
	win:SetScript("OnMouseUp", Guard(function(self, button)
		Stop(self)
	end))
	win:SetScript("OnHide", Guard(Stop))
	win:SetScript("OnEnter", Guard(function(self) Tip(self) end))
	win:SetScript("OnLeave", function() GameTooltip:Hide() end)
	win:Hide()
	-- the faint box
	win.back = win:CreateTexture(nil, "BACKGROUND")
	win.back:SetAllPoints()
	win.back:SetColorTexture(0.035, 0.035, 0.07, 0.55)
	win.edge = R.Edge(win, "BORDER")
	R.EdgeColor(win.edge, 0.5, 0.5, 0.5, 0.45)
	-- the button: Swap / Stop / Leave group
	win.swap = ns.Widgets.PanelAnswerButton(win, "Swap", nil, true)
	win.swap:SetSize(BTN_W, BTN_H)
	win.swap:SetPoint("LEFT", 2, 0)
	win.swap:RegisterForClicks("LeftButtonUp")
	win.swap:SetScript("OnClick", Guard(function(self)
		Act(self.action)
	end))
	-- (a disabled Swap still shows its tip - why it is off is the point: report 20261207-035925, "...", the window's tip showed, the greyed button's did not)
	win.swap:SetMotionScriptsWhileDisabled(true)
	win.swap:SetScript("OnEnter", Guard(function(self) Tip(self) end))
	win.swap:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- the invite's gold edge round the button (steady, no pulse)
	win.glow = R.Edge(win.swap, "OVERLAY")
	R.EdgeColor(win.glow, 1, 0.82, 0, 1)
	for _, t in ipairs(win.glow) do t:Hide() end
	-- the count
	win.count = R.Font(win, "GameFontHighlight")
	win.count:SetPoint("LEFT", win.swap, "RIGHT", 6, 0)
	win.count:SetPoint("RIGHT", win, "RIGHT", -4, 0)
	win.count:SetJustifyH("LEFT")
	win.count.cutWithTip = true -- (the whole count is in the tooltip)
	Place()
	return win
end

local Watch -- below (Swap's state, once a second while shown)
local watcher -- Watch's ticker, only while the window shows
function LP.Show()
	Build()
	Layer().Scan()
	if Saved().open and ns.LayerFriends then ns.LayerFriends.Ask() end
	Place()
	Draw(true)
	win:Show()
	win:Raise()
	if not watcher then watcher = C_Timer.NewTicker(1, Guard(function() Watch() end)) end
	return win
end
function LP.Hide()
	if watcher then watcher:Cancel() watcher = nil end
	if win then win:Hide() end
end
-- The player's own open / close (the rail button, /spookie layer): kept, so the window is back after a /reload or a
-- login until the player closes it (the user, 2026-11-29). The module stopping hides it without touching this.
function LP.Toggle()
	if win and win:IsShown() then
		Saved().shown = nil
		LP.Hide()
	else
		Saved().shown = true
		LP.Show()
	end
end

-- Swap's grey / free state follows things that send no event of ours: a fight's end, the move's lock running out
-- (GetEvictionTimeRemaining), the taxi landing late. While the window shows, a look once a second redraws it when what
-- the button should say changed (report 20261129-021358: still grey 3 s after the fight, fine after hide and show).
local function SwapState()
	local label, action, enabled, glow = LP.ButtonState()
	return table.concat({ label, tostring(action), tostring(enabled), tostring(glow), (select(1, Count())) }, "|")
end
local lastState
function Watch()
	if not (win and win:IsShown()) then return end
	local now = SwapState()
	if now ~= lastState then lastState = now Draw() end
end

-- The Layer module started: its button on the rail (built now or with the rail) opens the window; both redrawn on
-- every change.
local attached = false
function LP.Attach()
	if attached then return end
	local R = Rail()
	if not (R and R.Add) then return end
	attached = true
	R.Add({ key = "layer", group = "layer", title = "Layer", file = ICON,
		wanted = function() return Layer().Running() end,
		open = function() LP.Toggle() end, tip = Tip, built = Built })
	local running = Layer().Running()
	-- kept open by the player: back once the module runs (a /reload, a login)
	local function Restore()
		if Saved().shown and Layer().Running() and not (win and win:IsShown()) then LP.Show() end
	end
	C_Timer.After(1, Guard(Restore))
	Layer().OnChange(function()
		-- the button comes and goes with the module (Layer off or dormant: not wanted); the window closes with it
		if Layer().Running() ~= running then
			running = Layer().Running()
			if R.Layout then R.Layout() end
			if not running then LP.Hide() else Restore() end
		end
		lastState = win and win:IsShown() and SwapState() or nil
		Badge()
		Draw()
		if button and GameTooltip:IsOwned(button) then Tip(button) end
	end)
end

-- For docs/harness/layer.lua.
function LP.StateForTest() return { button = button, window = win, attached = attached } end
