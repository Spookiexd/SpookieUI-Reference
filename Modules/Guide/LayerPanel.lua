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

-- v4 (2026-12-18, the user's pick of the sketch in Expressway): 220 x 34, Astral Recall in a ring at the left, the red
-- button, then two lines that say where the swap stands - "1 swap / this hour", "Searching... / 12 asked", "Invite /
-- accept it", "Moved / leaving in 4" over a gold line that runs out, "12 min / until next swap".
local BAR_W, BAR_H, BTN_W, BTN_H, RING = 220, 34, 92, 22, 26
local EXPRESSWAY = "Interface\\AddOns\\SpookieUI\\Media\\Fonts\\Expressway.ttf"
local WHITE, GREY, GOLD, GOOD = { 0.95, 0.95, 0.95 }, { 0.62, 0.62, 0.62 }, { 1, 0.82, 0 }, { 0.3, 0.85, 0.38 }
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
	-- (moved, Leave after a swap on: the seconds left, 5 4 3 2 1 - the user, 2026-12-18; a click leaves at once)
	local leaveIn = phase == "moved" and L.LeaveIn and L.LeaveIn()
	if leaveIn then return "Leave now", "leave", true, false end
	if (phase == "joined" or phase == "moved") and IsInGroup() then return "Leave group", "leave", true, false end
	if L.Blocked() then return "Swap", nil, false, false end
	return "Swap", "swap", true, false
end

-- What blocks Swap, in the few words the small line holds (the whole sentence is in the tooltip).
local SHORT = { off = "Layer is off", dormant = "LayerSwap swaps", instance = "in an instance", combat = "after the fight",
	nozone = "no zone here", group = "leave your group", refresh = "world refreshing", taxi = "when you land",
	refused = "whispers refused" }

-- The two lines beside the button: big, its colour, small, its colour, and the gold line's share (0-1) while the host's
-- group is left by itself, else nil.
function LP.Lines()
	local L = Layer()
	local asking, phase = L.Asking()
	if asking then
		local sent, hosts = L.AskCounts()
		local small = "this zone"
		if phase ~= "who" and sent then
			small = ("%d asked"):format(sent)
			if hosts and hosts > 0 then small = small .. (" \194\183 %d %s"):format(hosts, hosts == 1 and "host" or "hosts") end
		end
		return "Searching...", WHITE, small, GREY
	end
	if phase == "invited" then return "Invite", GOLD, "accept it", GOLD end
	-- (0.99.624: a Swap pressed inside the gap between two searches - the seconds until the next one can start)
	local wait = L.WaitLeft and L.WaitLeft()
	if wait then return ("Ready in %d"):format(math.max(1, math.ceil(wait))), WHITE, "between searches", GREY end
	if phase == "joined" and IsInGroup() then return "Moving", WHITE, "in the host's group", GREY end
	if phase == "moved" then
		local left = L.LeaveIn and L.LeaveIn()
		local big = "|A:common-icon-checkmark:12:12|a Moved"
		if left then
			return big, GOOD, ("leaving in %d"):format(math.max(1, math.ceil(left))), GREY, math.min(1, left / L.LIMITS.LEAVE_AFTER)
		end
		if IsInGroup() then return big, GOOD, "leave when ready", GREY end
	end
	local held, left = false, 0
	if L.Private() then held, left = L.Held() end
	if held then return ("%d min"):format(math.max(1, math.ceil(left / 60))), BAD, "until next swap", GREY end
	local big
	if L.Private() then
		local used = L.MovesUsed()
		big = used == 1 and "1 swap" or ("%d swaps"):format(used)
	else
		big = "Layer " .. (L.Key() or "?")
	end
	local why
	if L.Running() then why = L.Blocked() else why = L.Dormant() and "dormant" or "off" end
	if why and SHORT[why] then return big, WHITE, SHORT[why], GREY end
	return big, WHITE, L.Private() and "this hour" or "your layer", GREY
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

local countdown -- a tick a tenth of a second while the leave counts down, so each second shows on time
local function Draw(force)
	if not (win and (force or win:IsShown())) then return end
	-- (and while the seconds between two searches count down after a press inside them, L.WaitLeft - 0.99.624)
	local function Counting()
		local L = Layer()
		return (L.LeaveIn and L.LeaveIn()) or (L.WaitLeft and L.WaitLeft())
	end
	if not countdown and Counting() then
		countdown = C_Timer.NewTicker(0.1, Guard(function()
			if not (win and win:IsShown() and Counting()) then countdown:Cancel() countdown = nil end
			LP.Draw()
		end))
	end
	local label, action, enabled, glow = LP.ButtonState()
	win.swap:SetText(label)
	-- (when the button's meaning last changed: a press right after it was meant for what it said before, Act)
	if win.swap.action ~= action then win.swap.actionAt = GetTime() end
	win.swap.action = action
	win.swap:SetEnabled(enabled)
	for _, t in ipairs(win.glow) do t:SetShown(glow) end
	local big, bc, small, sc, share = LP.Lines()
	win.big:SetText(big) win.big:SetTextColor(bc[1], bc[2], bc[3])
	win.small:SetText(small) win.small:SetTextColor(sc[1], sc[2], sc[3])
	if share then
		win.drain:SetWidth(math.max(1, (BAR_W - 2) * share))
		win.drain:Show()
	else
		win.drain:Hide()
	end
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

-- 0.99.624 (report 20261224-050041, fifteen presses in ten seconds: the trace's ask of 05:00:37 ended "stopped" 0.2 s
-- after it began - the press after the one that started it landed on the same button, by then saying Stop): a press
-- within FLIP_GUARD seconds of the button changing what it does, or within BURST seconds of the press before it, never
-- stops (presses in a row are one wish: swap).
local FLIP_GUARD, BURST = 0.8, 1.5
LP.FLIP_GUARD, LP.BURST = FLIP_GUARD, BURST
local function Act(action)
	local L = Layer()
	local button = win and win.swap
	local now = GetTime()
	local at, last = button and button.actionAt, button and button.lastPress
	if button then button.lastPress = now end
	if action == "stop" and ((at and now - at < FLIP_GUARD) or (last and now - last < BURST)) then return end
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
	-- the box: dark ink, a grey 1-unit edge
	win.back = win:CreateTexture(nil, "BACKGROUND")
	win.back:SetAllPoints()
	win.back:SetColorTexture(0.03, 0.03, 0.055, 0.86)
	win.edge = R.Edge(win, "BORDER")
	R.EdgeColor(win.edge, 0.5, 0.5, 0.5, 0.55)
	-- Astral Recall in a ring
	win.ring = ns.Widgets.RingIcon(win, RING)
	win.ring:SetPoint("LEFT", 4, 0)
	win.ring:SetIcon(ICON)
	win.ring:EnableMouse(false)
	-- the button: Swap / Stop / Leave now / Leave group, its words in Expressway (own font objects, so a grey button
	-- keeps the font)
	win.swap = ns.Widgets.PanelAnswerButton(win, "Swap", nil, true)
	win.swap:SetSize(BTN_W, BTN_H)
	win.swap:SetPoint("LEFT", win.ring, "RIGHT", 6, 0)
	if win.swap.SetNormalFontObject and CreateFont then
		local function Face(name, c)
			local f = CreateFont(name)
			f:SetFont(EXPRESSWAY, 13, "")
			f:SetTextColor(c[1], c[2], c[3])
			f:SetShadowColor(0, 0, 0, 1)
			f:SetShadowOffset(1, -1)
			return f
		end
		win.swap:SetNormalFontObject(Face("SpookieUILayerButtonFont", GOLD))
		win.swap:SetHighlightFontObject(Face("SpookieUILayerButtonFontHi", { 1, 1, 1 }))
		if win.swap.SetDisabledFontObject then win.swap:SetDisabledFontObject(Face("SpookieUILayerButtonFontOff", { 0.5, 0.5, 0.5 })) end
	end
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
	-- the two lines
	local function Line(size)
		local fs = win:CreateFontString(nil, "OVERLAY")
		fs:SetFont(EXPRESSWAY, size, "")
		fs:SetShadowColor(0, 0, 0, 1)
		fs:SetShadowOffset(1, -1)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		fs.cutWithTip = true -- (the whole status is in the tooltip)
		return fs
	end
	win.big = Line(13)
	win.big:SetPoint("BOTTOMLEFT", win.swap, "RIGHT", 6, 0)
	win.big:SetPoint("RIGHT", win, "RIGHT", -4, 0)
	win.small = Line(10)
	win.small:SetPoint("TOPLEFT", win.swap, "RIGHT", 6, -1)
	win.small:SetPoint("RIGHT", win, "RIGHT", -4, 0)
	-- the gold line that runs out while the host's group is left by itself
	win.drain = win:CreateTexture(nil, "OVERLAY")
	win.drain:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
	win.drain:SetHeight(2)
	win.drain:SetPoint("BOTTOMLEFT", 1, 1)
	win.drain:Hide()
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
-- In a raid group the window steps aside (the user, 2026-12-18) and is back when the raid is left; opened by the
-- player while in the raid, it stays.
local function InRaid() return IsInRaid and IsInRaid() and true or false end
local openedInRaid = false

function LP.Toggle()
	if win and win:IsShown() then
		Saved().shown = nil
		LP.Hide()
	else
		Saved().shown = true
		openedInRaid = InRaid()
		LP.Show()
	end
end

-- Swap's grey / free state follows things that send no event of ours: a fight's end, the move's lock running out
-- (GetEvictionTimeRemaining), the taxi landing late. While the window shows, a look once a second redraws it when what
-- the button should say changed (report 20261129-021358: still grey 3 s after the fight, fine after hide and show).
local function SwapState()
	local label, action, enabled, glow = LP.ButtonState()
	local big, _, small = LP.Lines()
	return table.concat({ label, tostring(action), tostring(enabled), tostring(glow), big, small }, "|")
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
		if InRaid() and not openedInRaid then return end
		if Saved().shown and Layer().Running() and not (win and win:IsShown()) then LP.Show() end
	end
	C_Timer.After(1, Guard(Restore))
	-- into a raid: hidden (kept open in the settings); out of it: back. Heard only while Layer runs (off = free).
	local wasRaid = InRaid()
	local raid = CreateFrame("Frame")
	local function HearRaid(on)
		wasRaid = InRaid()
		if on then raid:RegisterEvent("GROUP_ROSTER_UPDATE") else raid:UnregisterEvent("GROUP_ROSTER_UPDATE") end
	end
	HearRaid(running)
	raid:SetScript("OnEvent", Guard(function()
		local now = InRaid()
		if now == wasRaid then return end
		wasRaid, openedInRaid = now, false
		if now then
			if win and win:IsShown() then LP.Hide() end
		else
			Restore()
		end
	end))
	LP.raidFrameForTest = raid
	Layer().OnChange(function()
		-- the button comes and goes with the module (Layer off or dormant: not wanted); the window closes with it
		if Layer().Running() ~= running then
			running = Layer().Running()
			if R.Layout then R.Layout() end
			HearRaid(running)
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
