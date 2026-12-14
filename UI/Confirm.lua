-- The options window's confirm popup (0.97.4; the user, 2026-10-21: the inline "..." ask in a list row cut
-- the name). Used by Profiles and Action bars > Bar sets for Delete; one at a time, one for the whole window.
--   * Dim: the whole options window under a black layer at 0.55 (WoW draws no blur), which takes every click and
--     wheel turn; a click on it is Keep.
--   * The popup: 340 wide, centred on the window, on `bg` with a 1-unit `lineHi` edge (the own-window popups' look,
--     UI/ProfilePopups.lua) and 16 padding. The question as its title (14 `text`, wrapped, so the whole name always
--     shows), one short line on what goes under it (12 `muted`, wrapped), the answers at the bottom right
--     (Widgets.Answers, docs/DESIGN.md 4 "Answers", 2026-11-15): the action first, on the left, as the main button
--     (`danger` text for a delete), Keep after it, plain.
--   * Keys: an invisible field of the popup takes the keyboard while it is open, as the other popups' fields do
--     (nothing passes through our frames: UI/Search.lua's note). Esc and Enter are Keep - Enter never deletes. The
--     keyboard goes back when it closes: to the field of the window that had it before, else to nobody, so the
--     window's own Esc (UISpecialFrames) closes the window again. When combat starts, the window's fields let go of
--     the keyboard (UI/Search.lua); Esc then closes the window, and with it this popup, as Keep;
--     opened in combat it never takes the keyboard.
--   * Motion: in, the dim 0 -> 0.55 and the popup alpha 0 -> 1, scale 0.97 -> 1, 6 units up into place, 200 ms
--     ease-out; out, both fade in 140 ms ease-in. Reduce motion = end state.
--   * The window hidden (Esc in combat, /reload, the window's x elsewhere) or the page that asked left: closed at once
--     as Keep. Each question has an owner (opts.owner); a page hiding closes only its own (Confirm.CloseFor), never
--     another's - the restock list window's Delete stays up when the options window's page hides.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("confirm")

local Confirm = {}
ns.Confirm = Confirm

local WIDTH, PAD = 340, 16
local TITLE_GAP, TEXT_GAP, BUTTONS = 8, 20, 22
local DIM = 0.55
local LEVEL = 80 -- over the window's own popups (UI/ProfilePopups.lua: the window's level + 60)
local function EaseIn(t) return t * t end

local frame -- the dim layer; frame.popup the popup
local open -- what is asked now: { onConfirm, onCancel, focus }

local function Window()
	return ns.Panel and ns.Panel.Window and ns.Panel.Window() or nil
end

-- The field of the options window that has the keyboard, if one has (given back when the popup closes).
local function WindowFocus(window)
	local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
	if not (focus and window) or (frame and focus == frame.keys) then return nil end
	local up = focus
	while up do
		if up == window then return focus end
		up = up.GetParent and up:GetParent() or nil
	end
	return nil
end

local function Height(fs, fallback)
	local h = fs:GetStringHeight()
	if type(h) ~= "number" or h ~= h or h < fallback then h = fallback end
	return math.ceil(h)
end

local function Build()
	local f = CreateFrame("Frame", nil, UIParent)
	f:Hide()
	f:EnableMouse(true)
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function() end) -- the page under it does not scroll
	f:SetScript("OnMouseDown", Guard(function() Confirm.Close() end)) -- a click on the dim: Keep
	f.dim = f:CreateTexture(nil, "BACKGROUND")
	f.dim:SetAllPoints()
	f.dim:SetColorTexture(0, 0, 0, 1)
	f.dim:SetAlpha(0)

	local p = CreateFrame("Frame", nil, f)
	p:SetWidth(WIDTH)
	p:EnableMouse(true) -- a click on the popup is not a click on the dim
	Style.Solid(p, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(p, "lineHi", "OVERLAY")
	p.title = Style.Text(p, 14, "text")
	p.title:SetPoint("TOPLEFT", PAD, -PAD)
	p.title:SetWidth(WIDTH - PAD * 2)
	p.title:SetJustifyH("LEFT")
	p.title:SetWordWrap(true)
	p.text = Style.Text(p, 12, "muted")
	p.text:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -TITLE_GAP)
	p.text:SetWidth(WIDTH - PAD * 2)
	p.text:SetJustifyH("LEFT")
	p.text:SetWordWrap(true)
	p.answers = Widgets.Answers(p, { main = "Delete", other = "Keep", height = BUTTONS,
		onMain = Guard(function() Confirm.Accept() end), onOther = Guard(function() Confirm.Close() end) })
	p.answers:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	p.action, p.keep = p.answers.main, p.answers.other
	f.popup = p

	-- The keyboard while it is open: an invisible field (no text kept), Esc and Enter both Keep.
	local keys = CreateFrame("EditBox", nil, p)
	keys:SetSize(1, 1)
	keys:SetPoint("TOPLEFT", 0, 0)
	keys:SetAlpha(0)
	keys:SetAutoFocus(false)
	Style.SetFont(keys, Style.UI_FONT, 12, "")
	keys:SetScript("OnEscapePressed", Guard(function() Confirm.Close() end))
	keys:SetScript("OnEnterPressed", Guard(function() Confirm.Close() end))
	keys:SetScript("OnTabPressed", function() end)
	keys:SetScript("OnTextChanged", function(self) if (self:GetText() or "") ~= "" then self:SetText("") end end)
	f.keys = keys

	-- Hidden with the window (or anything else): Keep, and the keyboard let go.
	-- Also mid-fade (Esc, then Esc again within 140 ms closes the window): the fade never ends, so its end state is
	-- set here, and a dim shown again with no question (the window opened again) hides itself (review 0.97.4).
	f.onHide = Guard(function()
		Motion.Stop(f, "show")
		f:EnableMouse(true)
		f.dim:SetAlpha(0)
		f.popup:SetAlpha(1)
		f.popup:SetScale(1)
		local was = open
		open = nil
		keys:ClearFocus()
		if was and was.onCancel then was.onCancel() end
	end)
	f:SetScript("OnHide", f.onHide)
	f:SetScript("OnShow", function(self) if not open then self:Hide() end end)
	frame = f
	return f
end

-- opts: title (the question, with the whole name), text (what goes), action (the button's label, "Delete"), danger
-- (the action in `danger` text), onConfirm(), onCancel(), over (a window of ours in place of the options window),
-- owner (who asked: Confirm.CloseFor closes only that one's question).
-- Returns the popup.
function Confirm.Open(opts)
	opts = opts or {}
	local f = frame or Build()
	if open then Confirm.Close(true) end
	if ns.ProfilePopups and ns.ProfilePopups.Close then ns.ProfilePopups.Close(true) end -- one popup at a time
	GameTooltip:Hide()
	-- opts.over (0.98.3): another window of ours to dim and centre on (the restock list window, RestockLists.lua),
	-- the popup no wider than it.
	local window = opts.over or Window() or UIParent
	local focus = WindowFocus(window)
	local width = WIDTH
	local overWidth = opts.over and opts.over.GetWidth and opts.over:GetWidth()
	if type(overWidth) == "number" and overWidth - 24 < WIDTH then width = math.max(200, overWidth - 24) end
	f.popup:SetWidth(width)
	f.popup.title:SetWidth(width - PAD * 2)
	f.popup.text:SetWidth(width - PAD * 2)
	if f:GetParent() ~= window then f:SetParent(window) end
	f:ClearAllPoints()
	f:SetAllPoints(window)
	f:SetFrameStrata(window:GetFrameStrata() or "FULLSCREEN_DIALOG")
	f:SetFrameLevel((window:GetFrameLevel() or 20) + LEVEL)
	local p = f.popup
	p:SetFrameLevel(f:GetFrameLevel() + 2)
	p.title:SetText(opts.title or "")
	p.text:SetText(opts.text or "")
	p.text:SetShown((opts.text or "") ~= "")
	p.answers:Set(opts.action or "Delete", "Keep")
	p.answers:SetDanger(opts.danger)
	local textH = p.text:IsShown() and (TITLE_GAP + Height(p.text, 14)) or 0
	p:SetHeight(PAD + Height(p.title, 16) + textH + TEXT_GAP + BUTTONS + PAD)
	open = { onConfirm = opts.onConfirm, onCancel = opts.onCancel, focus = focus, owner = opts.owner }
	Motion.Stop(f, "show")
	f:EnableMouse(true)
	f.dim:SetAlpha(0)
	p:SetAlpha(0)
	p:SetScale(0.97)
	p:ClearAllPoints()
	p:SetPoint("CENTER", f, "CENTER", 0, -6)
	f:Show()
	f.keys:SetText("")
	-- In combat the keyboard stays with the game (movement, abilities: UI/Search.lua's rule); Esc then closes the
	-- window, and this popup with it, as Keep.
	if not InCombatLockdown() then f.keys:SetFocus() end
	Motion.Run(f, "show", 0.2, 0, function(t)
		f.dim:SetAlpha(DIM * t)
		p:SetAlpha(t)
		p:SetScale(0.97 + 0.03 * t)
		p:SetPoint("CENTER", f, "CENTER", 0, -6 * (1 - t))
	end, nil, Motion.EaseOut)
	return p
end

-- Closed without the action (Keep, Esc, Enter, a click on the dim). now: no motion (the page hiding).
function Confirm.Close(now, accepted)
	local f = frame
	if not (f and open) then return end
	local was = open
	open = nil
	f.keys:ClearFocus()
	-- The keyboard back to the window's field that had it (only one of ours, still on show).
	local focus = was.focus
	if focus and not InCombatLockdown() and focus.IsVisible and focus:IsVisible() and focus.SetFocus then focus:SetFocus() end
	if not accepted and was.onCancel then was.onCancel() end
	local p = f.popup
	local function Gone()
		f:SetScript("OnHide", nil) -- this hide is ours: Keep already ran
		f:Hide()
		f:SetScript("OnHide", f.onHide)
		f.dim:SetAlpha(0)
		p:SetAlpha(1)
		p:SetScale(1)
	end
	if now then
		Motion.Stop(f, "show")
		Gone()
		return
	end
	local fromDim, fromAlpha = f.dim:GetAlpha() or DIM, p:GetAlpha() or 1
	f:EnableMouse(false) -- the fade takes no clicks
	Motion.Run(f, "show", 0.14, 0, function(t)
		f.dim:SetAlpha(fromDim * (1 - t))
		p:SetAlpha(fromAlpha * (1 - t))
	end, function()
		f:EnableMouse(true)
		Gone()
	end, EaseIn)
end

-- Closed as Keep only when the question up is owner's (a page hiding: its own question, never another's).
function Confirm.CloseFor(owner, now)
	if open and owner ~= nil and open.owner == owner then Confirm.Close(now) end
end

-- The action: the popup closes and onConfirm runs.
function Confirm.Accept()
	local was = open
	if not was then return end
	Confirm.Close(false, true)
	if was.onConfirm then was.onConfirm() end
end

-- Whether a question is up (the fade out does not count).
function Confirm.IsOpen() return open ~= nil end

-- The built frame: .dim, .keys, .popup with .title, .text, .action, .keep (the self-test and the harness).
function Confirm.Frame() return frame end
