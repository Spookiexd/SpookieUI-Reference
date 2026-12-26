-- The first-run hook: a short introduction a module shows the first time its window opens, then never again on this
-- account (docs/mockups/library-books-v2.html, approved 2026-10-06; first user: Modules/Guide/LibraryBooks.lua; meant
-- for the LFG panel, hunter pets, rares and the rest later). Blizzard's look, drawn by us from texture files:
--   * the plate: inside the owner window, the owner's content dimmed to 25%. A ringed icon, the title, one line of what
--     it is, a loop of three steps (icon, two short lines, arrows between), one line of why, one button - the first
--     step of the loop (def.onButton). X, Esc (the owner closing) or the button = seen for good.
--   * help tips afterwards: at most two, "1 / 2" and "2 / 2"; Next moves the same box to its next target in one 280 ms
--     motion. Also usable alone (Hook.Tip), with an arrow at a target or as a toast without one (in SpookieUI's one
--     toast area since 0.97.6, UI/Toasts.lua: the Library Books and Sleeping Bag notices with the minimap button hidden).
--   * the "i" button (Blizzard's MainHelpPlateButton look: Interface\common\help-i in MiniMap-TrackingBorder) shows the
--     plate again.
-- The glow box is Blizzard's GlowBoxTemplate rebuilt from its parts (Blizzard_HelpPlate.xml texcoords on
-- TalentFrame-Parts / -Vertical2 / -Horizontal2): HelpTip:Show and the template itself are not used, so nothing of
-- Blizzard's tutorial state is touched. Never in combat: Show and Tip refuse, and combat starting closes what is open
-- (not counted as seen).
-- Two skins, never mixed (docs/DESIGN.md section 1): Blizzard's (above) for anything on or beside Blizzard's frames,
-- and the own-window skin (def.skin = "own", the mockup's ".ownplate") for SpookieUI's own pages and windows: Style
-- tokens, Expressway, a lineHi edge, the default button, a "?" instead of the "i"; no glow, no gold, no ring. The
-- follow-up tips (def.tips) come in the plate's skin. Hook.TipOnce: a single tip shown once per account, for a
-- surface too small for a plate (the arrow, the map button, the mail names, the pet bar, the character marks).
-- Users (2026-10-06): Library Books, the LFG tabs, the restock list (Guide > Hunter pets / Class quests / Dungeons had
-- one until 2026-11-09: none on an options page, the user),
-- the bank view, the chat text window, the AH's Deals / Prices / sell popup, the classic spellbook, the Training tab,
-- the rare mobs map layer. docs/harness/hooks.lua walks them.
-- Seen state per account: SpookieUIDB.hooksSeen[key] = true.
-- Motion (docs/mockups/library-books-v2/src.html, playPlate and the HelpTip functions), every piece through
-- Hook.Animate (Reduce motion = the end state, nothing in combat unless clicked): the owner's content 1 -> 0.25 (200);
-- the plate rises 6 and fades in (200); the icon settles 0.9 -> 1 (200, +60), its ring glows once (400, +120); title
-- (+80) and line (+120) fade (200); each step lights up (desaturated -> colour, 160 at 260 + 140 per step), its lines
-- rise 3 and fade (160, +30 / +60), the connector after it grows (160, +100); the why line and the button fade (200,
-- +620), the button's glow after them (200, +760). Closing: the plate fades out (140, ease-in), the content back to 1
-- (200). A tip arrives with a fade and 4 units along its arrow (160), moves to the next target in 280 (the text back
-- in after 30%, the arrow after 60%), leaves with a fade (120, ease-in).
local _, ns = ...

local Hook = {}
ns.Hook = Hook

local Guard = ns.Guard("introduction")

local PARTS = "Interface\\TalentFrame\\TalentFrame-Parts"
local VERT = "Interface\\TalentFrame\\TalentFrame-Vertical2"
local HORZ = "Interface\\TalentFrame\\TalentFrame-Horizontal2"
-- Blizzard_HelpPlate.xml: HelpPlateBox-Glow-* and HelpPlateArrowDown / HelpPlateArrow-GlowDown.
local GLOW = {
	TL = { PARTS, 0.91796875, 0.96093750, 0.65625000, 0.67773438 },
	TR = { PARTS, 0.12890625, 0.17187500, 0.96679688, 0.98828125 },
	BL = { PARTS, 0.30859375, 0.35156250, 0.96679688, 0.98828125 },
	BR = { PARTS, 0.94921875, 0.99218750, 0.32226563, 0.34375000 },
	T = { HORZ, 0, 1, 0.29687500, 0.33984375 },
	B = { HORZ, 0, 1, 0.24609375, 0.28906250 },
	L = { VERT, 0.25781250, 0.30078125, 0, 1 },
	R = { VERT, 0.20703125, 0.25000000, 0, 1 },
}
local ARROW = { PARTS, 0.78515625, 0.99218750, 0.54687500, 0.58789063 } -- 53 x 21, points down
local ARROW_GLOW = { PARTS, 0.40625000, 0.66015625, 0.77343750, 0.82812500 } -- 65 x 28
local HELP_I = "Interface\\common\\help-i"
local HELP_RING = "Interface\\Minimap\\MiniMap-TrackingBorder"
local RING_GLOW = "Interface\\TutorialFrame\\minimap-glow"
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local CLOSE_ATLAS, CLOSE_FILE = "common-icon-yellowx", "Interface\\Buttons\\UI-Panel-MinimizeButton-Up"
local RING_ATLAS = "adventureguide-ring"
local TIP_LINE = { 0.86, 0.87, 0.88 } -- the tooltip's light grey line colour (mockup --tipLine)
Hook.TIP_LINE = TIP_LINE -- LibraryBooks.lua's line ink

local PLATE_W, PLATE_H = 380, 318
local TIP_W = 226

--------------------------------------------------------------------------------
-- Shared helpers (also used by the modules that show a hook)
--------------------------------------------------------------------------------

local function HasAtlas(name)
	return name ~= nil and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end
Hook.HasAtlas = HasAtlas

-- The atlas when this client has it, else the file (with its texcoords { left, right, top, bottom }); false when
-- neither is given.
function Hook.Look(texture, atlas, file, coords)
	if HasAtlas(atlas) then
		texture:SetAtlas(atlas)
		return true
	end
	if file then
		texture:SetTexture(file)
		if coords then texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4]) end
		return true
	end
	return false
end

-- Inline markup for an atlas, or the file when the client lacks the atlas.
function Hook.Markup(atlas, file, width, height)
	if HasAtlas(atlas) then return ("|A:%s:%d:%d|a"):format(atlas, height, width) end
	if file then return ("|T%s:%d:%d|t"):format(file, height, width) end
	return ""
end

Hook.Linear = function(t) return t end
Hook.EaseIn = function(t) return t * t * t end

-- In-game motion: through ns.Motion (one driver, no permanent OnUpdate). Reduce motion, or combat when the player did
-- not just click, gives the end state at once. step(p) gets the eased progress (ease: Motion.EaseOutStrong unless
-- given; Hook.EaseIn for things leaving, Hook.Linear for steps that ease themselves).
function Hook.Animate(owner, slot, duration, delay, step, done, ease, clicked)
	local Motion = ns.Motion
	if not (Motion and Motion.Run) or Motion.reduced or not duration or duration <= 0 or (InCombatLockdown() and not clicked) then
		if Motion and Motion.Stop then Motion.Stop(owner, slot) end
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, delay or 0, step, done, ease or Motion.EaseOutStrong)
end
local Animate = Hook.Animate

-- A glow that rises to its peak at 35% and fades out again (the ring and the border glows): alpha for progress p.
function Hook.Pulse(p, peak)
	peak = peak or 0.9
	if p < 0.35 then return peak * p / 0.35 end
	return peak * (1 - (p - 0.35) / 0.65)
end

--------------------------------------------------------------------------------
-- Seen state (per account)
--------------------------------------------------------------------------------

local function SeenTable()
	if type(SpookieUIDB) ~= "table" then return nil end
	SpookieUIDB.hooksSeen = SpookieUIDB.hooksSeen or {}
	return SpookieUIDB.hooksSeen
end

function Hook.Seen(key)
	local seen = SeenTable()
	return seen ~= nil and seen[key] == true
end

function Hook.MarkSeen(key)
	local seen = SeenTable()
	if seen and key then seen[key] = true end
end

-- Shows the introduction again on the next opening: one key, or every one with no key (/spookie intro).
function Hook.Reset(key)
	local seen = SeenTable()
	if not seen then return end
	if key then seen[key] = nil else for k in pairs(seen) do seen[k] = nil end end
end

--------------------------------------------------------------------------------
-- Parts: the glow box, the arrow, the close X, the button glow
--------------------------------------------------------------------------------

local function Part(frame, layer, sub, spec, width, height)
	local texture = frame:CreateTexture(nil, layer, nil, sub)
	texture:SetTexture(spec[1])
	texture:SetTexCoord(spec[2], spec[3], spec[4], spec[5])
	if width then texture:SetSize(width, height) end
	return texture
end

-- GlowBoxTemplate: the yellow-black gradient and the ADD glow around it, on the frame given.
function Hook.GlowBox(frame)
	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", 1, -1)
	bg:SetPoint("BOTTOMRIGHT", -1, 1)
	bg:SetColorTexture(1, 1, 1, 1)
	if bg.SetGradient and CreateColor then bg:SetGradient("VERTICAL", CreateColor(0.23, 0.19, 0, 1), CreateColor(0, 0, 0, 1)) end
	local function Glow(spec, width, height)
		local texture = Part(frame, "BACKGROUND", -1, spec, width, height)
		texture:SetBlendMode("ADD")
		return texture
	end
	local tl = Glow(GLOW.TL, 11, 11)
	tl:SetPoint("TOPLEFT", -6, 6)
	local tr = Glow(GLOW.TR, 11, 11)
	tr:SetPoint("TOPRIGHT", 6, 6)
	local bl = Glow(GLOW.BL, 11, 11)
	bl:SetPoint("BOTTOMLEFT", -6, -6)
	local br = Glow(GLOW.BR, 11, 11)
	br:SetPoint("BOTTOMRIGHT", 6, -6)
	local top = Glow(GLOW.T)
	top:SetHeight(11)
	top:SetPoint("TOPLEFT", tl, "TOPRIGHT")
	top:SetPoint("TOPRIGHT", tr, "TOPLEFT")
	local bottom = Glow(GLOW.B)
	bottom:SetHeight(11)
	bottom:SetPoint("BOTTOMLEFT", bl, "BOTTOMRIGHT")
	bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
	local left = Glow(GLOW.L)
	left:SetWidth(11)
	left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
	left:SetPoint("BOTTOMLEFT", bl, "TOPLEFT")
	local right = Glow(GLOW.R)
	right:SetWidth(11)
	right:SetPoint("TOPRIGHT", tr, "BOTTOMRIGHT")
	right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
	return frame
end

-- The arrow pointing "down", "up", "left" or "right" (HelpTip.Rotations, by texture coordinates).
local function Rotate(texture, spec, dir)
	local l, r, t, b = spec[2], spec[3], spec[4], spec[5]
	if dir == "left" then texture:SetTexCoord(l, b, r, b, l, t, r, t)
	elseif dir == "up" then texture:SetTexCoord(r, b, r, t, l, b, l, t)
	elseif dir == "right" then texture:SetTexCoord(r, t, l, t, r, b, l, b)
	else texture:SetTexCoord(l, r, t, b) end
end

local function NewArrow(parent)
	local arrow = CreateFrame("Frame", nil, parent)
	arrow:SetSize(53, 21)
	arrow.glow = Part(arrow, "BORDER", 0, ARROW_GLOW)
	arrow.glow:SetBlendMode("ADD")
	arrow.glow:SetAlpha(0.5)
	arrow.art = Part(arrow, "ARTWORK", 0, ARROW)
	return arrow
end

local GLOW_SHIFT = { down = { 0, 4 }, up = { 0, -4 }, left = { 4, 0 }, right = { -4, 0 } }

local function PointArrow(arrow, dir)
	local side = dir == "left" or dir == "right"
	arrow:SetSize(side and 21 or 53, side and 53 or 21)
	arrow.art:SetSize(side and 21 or 53, side and 53 or 21)
	arrow.art:ClearAllPoints()
	arrow.art:SetPoint("CENTER")
	arrow.glow:SetSize(side and 28 or 65, side and 65 or 28)
	arrow.glow:ClearAllPoints()
	local shift = GLOW_SHIFT[dir] or GLOW_SHIFT.down
	arrow.glow:SetPoint("CENTER", arrow.art, "CENTER", shift[1], shift[2])
	Rotate(arrow.art, ARROW, dir)
	Rotate(arrow.glow, ARROW_GLOW, dir)
end

local function NewClose(parent, onClick)
	local close = CreateFrame("Button", nil, parent)
	close:SetSize(18, 18)
	close:SetPoint("TOPRIGHT", -2, -2)
	close.art = close:CreateTexture(nil, "ARTWORK")
	close.art:SetAllPoints()
	if not Hook.Look(close.art, CLOSE_ATLAS, CLOSE_FILE) then close.art:SetColorTexture(1, 0.82, 0, 1) end
	close.hover = close:CreateTexture(nil, "HIGHLIGHT")
	close.hover:SetAllPoints()
	Hook.Look(close.hover, CLOSE_ATLAS, CLOSE_FILE)
	close.hover:SetBlendMode("ADD")
	close.hover:SetAlpha(0.5)
	close:SetScript("OnClick", Guard(onClick))
	return close
end

local function NewButton(parent, width)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width or 96, 22)
	local label = button.GetFontString and button:GetFontString()
	if label then label:SetWordWrap(false) end
	return button
end

local function Font(parent, template, r, g, b)
	local text = parent:CreateFontString(nil, "OVERLAY", template)
	if r then text:SetTextColor(r, g, b) end
	return text
end

--------------------------------------------------------------------------------
-- The plate
--------------------------------------------------------------------------------

local plates = setmetatable({}, { __mode = "k" }) -- owner -> its plate
local active = {} -- plates and tips now showing, to close when combat starts

local function StepIcon(holder, step, size)
	local icon = holder.icon
	icon:ClearAllPoints()
	icon:SetTexCoord(0, 1, 0, 1)
	if step.atlas and HasAtlas(step.atlas) then
		icon:SetAtlas(step.atlas)
		icon:SetSize(size * 0.9, size * 0.9)
	else
		icon:SetTexture(step.icon or step.file or "Interface\\Icons\\INV_Misc_QuestionMark")
		icon:SetSize(size, size)
	end
	icon:SetPoint("CENTER")
end

-- The frames given that exist, as a list (for def.dims: a page's parts, some of them built later or not at all).
function Hook.Frames(...)
	local list = {}
	for i = 1, select("#", ...) do
		local frame = select(i, ...)
		if frame then list[#list + 1] = frame end
	end
	return list
end

-- What the plate keeps clicks from while it shows: def.blockInsets { left, top, right, bottom } inside the owner (a
-- part of it, so the plate's own X outside that part stays clickable over higher layers); def.block (a frame) to
-- def.blockTo's bottom right when given (a dimmed area made of two frames); else def.dim, else the whole owner.
local function PlaceBlocker(blocker, owner, def)
	blocker:ClearAllPoints()
	local insets = def.blockInsets
	if insets then
		blocker:SetPoint("TOPLEFT", owner, "TOPLEFT", insets[1], -insets[2])
		blocker:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -insets[3], insets[4])
	elseif def.block and def.blockTo then
		blocker:SetPoint("TOPLEFT", def.block, "TOPLEFT")
		blocker:SetPoint("BOTTOMRIGHT", def.blockTo, "BOTTOMRIGHT")
	else
		blocker:SetAllPoints(def.block or def.dim or owner)
	end
end

-- What the plate dims: def.dims (a list, for a page with no single content frame) or def.dim.
local function Dims(def)
	if not def then return {} end
	if def.dims then return def.dims end
	return def.dim and { def.dim } or {}
end

local function Undim(def)
	for _, dim in ipairs(Dims(def)) do
		if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(dim, "hookDim") end
		dim:SetAlpha(1)
	end
end

-- The owner closing (Esc, its X) takes the plate with it: that counts as dismissed.
-- The plate's own Hide too: a child hidden with its parent keeps its shown flag and would come back, dead, the next
-- time the owner opens (review 2026-10-06). A running dim stops first, or it would finish at 25% after this.
local function WatchHide(plate, owner)
	plate:SetScript("OnHide", Guard(function(self)
		if not self.showing then return end
		self.showing = false
		active[self] = nil
		local Motion = ns.Motion
		if Motion and Motion.Stop then Motion.Stop(self, "rise") end
		self:Hide()
		self:SetAlpha(1)
		self.blocker:Hide()
		if self.def then
			Hook.MarkSeen(self.def.key)
			Undim(self.def)
			if self.def.onClose then Guard(self.def.onClose)("hidden") end
		end
		Hook.CloseTips(owner, "combat") -- at once: the owner is gone
	end))
end

-- Where the plate's parts sit, from its top (the Blizzard skin; the own-window skin has its own, below).
local LAYOUT = { height = PLATE_H, title = -90, what = -114, strip = -156, why = -232, lineGap = -6 }
local OWN_LAYOUT = { height = 304, title = -76, what = -104, strip = -146, why = -222, lineGap = -6 }

-- The own-window skin (docs/mockups/library-books-v2/src.html ".ownplate"): the same plate for a page inside
-- SpookieUI's own window, in Style tokens - panel fill, lineHi edge, Expressway, the default button. No glow, no
-- gold, no ring (the icon in a 1-unit lineHi square); a muted "x" closes it, as the window's own.
local function BuildOwnPlate(owner)
	local Style, Widgets = ns.Style, ns.Widgets
	local plate = CreateFrame("Frame", nil, owner)
	plate.skin, plate.layout = "own", OWN_LAYOUT
	plate:SetSize(PLATE_W, OWN_LAYOUT.height)
	plate:EnableMouse(true)
	plate:Hide()
	Style.Solid(plate, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(plate, "lineHi")
	plate.blocker = CreateFrame("Frame", nil, owner)
	plate.blocker:EnableMouse(true)
	plate.blocker:Hide()
	local close = CreateFrame("Button", nil, plate)
	close:SetSize(20, 20)
	close:SetPoint("TOPRIGHT", -4, -2)
	close.text = Style.Text(close, 14, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", Guard(function() Hook.Close(owner, "dismiss") end))
	plate.close = close
	local ring = CreateFrame("Frame", nil, plate)
	ring:SetSize(48, 48)
	ring:SetPoint("TOP", 0, -18)
	ring.icon = ring:CreateTexture(nil, "ARTWORK")
	ring.icon:SetSize(48, 48)
	ring.icon:SetPoint("CENTER")
	local edge = Style.Solid(ring, "BACKGROUND", "lineHi")
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	plate.ring = ring
	local function Line(size, color)
		local text = Style.Text(plate, size, color)
		text:SetPoint("TOPLEFT", 28, 0)
		text:SetPoint("TOPRIGHT", -28, 0)
		text:SetJustifyH("CENTER")
		text:SetSpacing(2)
		return text
	end
	plate.title = Style.Text(plate, 18, "text")
	plate.title:SetPoint("TOP", 0, OWN_LAYOUT.title)
	plate.what = Line(12, "text")
	plate.what:SetPoint("TOPLEFT", 28, OWN_LAYOUT.what)
	plate.what:SetPoint("TOPRIGHT", -28, OWN_LAYOUT.what)
	plate.strip = CreateFrame("Frame", nil, plate)
	plate.strip:SetSize(352, 70)
	plate.strip:SetPoint("TOP", 0, OWN_LAYOUT.strip)
	plate.steps, plate.links = {}, {}
	for i = 1, 3 do
		local step = CreateFrame("Frame", nil, plate.strip)
		step:SetSize(108, 70)
		step:SetPoint("TOPLEFT", (i - 1) * 122, 0)
		step.box = CreateFrame("Frame", nil, step)
		step.box:SetSize(34, 34)
		step.box:SetPoint("TOP")
		local boxEdge = Style.Solid(step.box, "BACKGROUND", "lineHi")
		boxEdge:SetPoint("TOPLEFT", -1, 1)
		boxEdge:SetPoint("BOTTOMRIGHT", 1, -1)
		local fill = Style.Solid(step.box, "BACKGROUND", "field")
		fill:SetAllPoints()
		fill:SetDrawLayer("BACKGROUND", 1)
		step.box.icon = step.box:CreateTexture(nil, "ARTWORK")
		step.line1 = Style.Text(step, 12, "text")
		step.line1:SetPoint("TOP", step.box, "BOTTOM", 0, -6)
		step.line1:SetWidth(120)
		step.line1:SetWordWrap(false)
		step.line2 = Style.Text(step, 11, "muted")
		step.line2:SetPoint("TOP", step.line1, "BOTTOM", 0, -2)
		step.line2:SetWidth(130) -- centred, 122 apart: "Owen Thadd, Undercity" needs 125 at the harness's pessimistic widths
		step.line2:SetWordWrap(false)
		plate.steps[i] = step
		if i < 3 then
			local link = CreateFrame("Frame", nil, plate.strip)
			link:SetSize(74, 8)
			link:SetPoint("LEFT", plate.strip, "TOPLEFT", (i - 1) * 122 + 76, -17)
			link.line = Style.Solid(link, "ARTWORK", "lineHi")
			link.line:SetHeight(1)
			link.line:SetPoint("LEFT")
			link.line:SetPoint("RIGHT", -4, 0)
			-- The head: the same small arrow as the Blizzard skin's, greyed to the line's colour.
			link.head = Part(link, "ARTWORK", 1, ARROW)
			link.head:SetSize(6, 8)
			link.head:SetPoint("RIGHT")
			Rotate(link.head, ARROW, "right")
			link.head:SetDesaturated(true)
			link.head:SetVertexColor(Style.Color("lineHi"))
			link:SetClipsChildren(true)
			plate.links[i] = link
		end
	end
	plate.why = Line(12, "muted")
	plate.why:SetPoint("TOPLEFT", 28, OWN_LAYOUT.why)
	plate.why:SetPoint("TOPRIGHT", -28, OWN_LAYOUT.why)
	plate.button = Widgets.DefaultButton(plate, "", Guard(function() Hook.Close(owner, "button") end))
	plate.button:SetHeight(26)
	plate.button:SetPoint("BOTTOM", 0, 16)
	WatchHide(plate, owner)
	return plate
end

local function BuildPlate(owner, skin)
	if skin == "own" then
		local plate = BuildOwnPlate(owner)
		plates[owner] = plate
		return plate
	end
	local plate = CreateFrame("Frame", nil, owner)
	plate.layout = LAYOUT
	plate:SetSize(PLATE_W, PLATE_H)
	plate:EnableMouse(true)
	plate:Hide()
	Hook.GlowBox(plate)
	-- Under the plate, over the dimmed content: the content takes no clicks while the plate shows.
	plate.blocker = CreateFrame("Frame", nil, owner)
	plate.blocker:EnableMouse(true)
	plate.blocker:Hide()
	plate.close = NewClose(plate, function() Hook.Close(owner, "dismiss") end)
	-- The icon in its ring (adventureguide-ring, the Adventure Guide's round frame), with the ring glow over it.
	local ring = CreateFrame("Frame", nil, plate)
	ring:SetSize(72, 72)
	ring:SetPoint("TOP", 0, -12)
	ring.icon = ring:CreateTexture(nil, "ARTWORK")
	ring.icon:SetSize(48, 48)
	ring.icon:SetPoint("CENTER")
	local mask = ring:CreateMaskTexture()
	mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(ring.icon)
	ring.icon:AddMaskTexture(mask)
	ring.frame = ring:CreateTexture(nil, "OVERLAY")
	ring.frame:SetSize(94, 95)
	ring.frame:SetPoint("CENTER")
	if not Hook.Look(ring.frame, RING_ATLAS, HELP_RING) then ring.frame:Hide() end
	ring.glow = ring:CreateTexture(nil, "OVERLAY", nil, 1)
	ring.glow:SetSize(96, 96)
	ring.glow:SetPoint("CENTER")
	ring.glow:SetTexture(RING_GLOW)
	ring.glow:SetBlendMode("ADD")
	ring.glow:SetAlpha(0)
	plate.ring = ring
	plate.title = Font(plate, "GameFontNormalLarge")
	plate.title:SetPoint("TOP", 0, -90)
	plate.what = Font(plate, "GameFontHighlight")
	plate.what:SetPoint("TOPLEFT", 28, -114)
	plate.what:SetPoint("TOPRIGHT", -28, -114)
	plate.what:SetJustifyH("CENTER")
	plate.what:SetSpacing(2)
	-- The loop: three steps 122 apart, a connector growing from each to the next.
	plate.strip = CreateFrame("Frame", nil, plate)
	plate.strip:SetSize(352, 70)
	plate.strip:SetPoint("TOP", 0, -156)
	plate.steps, plate.links = {}, {}
	for i = 1, 3 do
		local step = CreateFrame("Frame", nil, plate.strip)
		step:SetSize(108, 70)
		step:SetPoint("TOPLEFT", (i - 1) * 122, 0)
		step.box = CreateFrame("Frame", nil, step)
		step.box:SetSize(34, 34)
		step.box:SetPoint("TOP")
		local edge = step.box:CreateTexture(nil, "BACKGROUND")
		edge:SetPoint("TOPLEFT", -2, 2)
		edge:SetPoint("BOTTOMRIGHT", 2, -2)
		edge:SetColorTexture(1, 0.82, 0, 0.35)
		local black = step.box:CreateTexture(nil, "BACKGROUND", nil, 1)
		black:SetPoint("TOPLEFT", -1, 1)
		black:SetPoint("BOTTOMRIGHT", 1, -1)
		black:SetColorTexture(0, 0, 0, 1)
		step.box.icon = step.box:CreateTexture(nil, "ARTWORK")
		step.line1 = Font(step, "GameFontNormalSmall2")
		step.line1:SetPoint("TOP", step.box, "BOTTOM", 0, -6)
		step.line1:SetWidth(120)
		step.line1:SetWordWrap(false)
		step.line2 = Font(step, "GameFontHighlightSmall", TIP_LINE[1], TIP_LINE[2], TIP_LINE[3])
		step.line2:SetPoint("TOP", step.line1, "BOTTOM", 0, -1)
		step.line2:SetWidth(130) -- centred, 122 apart: "Owen Thadd, Undercity" needs 125 at the harness's pessimistic widths
		step.line2:SetWordWrap(false)
		plate.steps[i] = step
		if i < 3 then
			local link = CreateFrame("Frame", nil, plate.strip)
			link:SetSize(74, 8)
			link:SetPoint("LEFT", plate.strip, "TOPLEFT", (i - 1) * 122 + 76, -17)
			link.line = link:CreateTexture(nil, "ARTWORK")
			link.line:SetHeight(2)
			link.line:SetPoint("LEFT")
			link.line:SetPoint("RIGHT", -4, 0)
			link.line:SetColorTexture(1, 1, 1, 1)
			if link.line.SetGradient and CreateColor then link.line:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.15), CreateColor(1, 0.82, 0, 0.7)) end
			-- The head: Blizzard's help arrow, small, pointing on.
			link.head = Part(link, "ARTWORK", 1, ARROW)
			link.head:SetSize(6, 8)
			link.head:SetPoint("RIGHT")
			Rotate(link.head, ARROW, "right")
			link:SetClipsChildren(true)
			plate.links[i] = link
		end
	end
	plate.why = Font(plate, "GameFontHighlight", TIP_LINE[1], TIP_LINE[2], TIP_LINE[3])
	plate.why:SetPoint("TOPLEFT", 28, -232)
	plate.why:SetPoint("TOPRIGHT", -28, -232)
	plate.why:SetJustifyH("CENTER")
	plate.why:SetSpacing(2)
	plate.button = NewButton(plate, 150)
	plate.button:SetPoint("BOTTOM", 0, 16)
	plate.button:SetScript("OnClick", Guard(function() Hook.Close(owner, "button") end))
	-- No tutorial glow round the button (0.70.2, in game: the new-player glow atlas sat off the button as a dark box);
	-- the button keeps its own highlight lit instead (LockHighlight in Show).
	plate.buttonGlow = nil
	WatchHide(plate, owner)
	plates[owner] = plate
	return plate
end

local function Resolve(def) if type(def) == "function" then return def() end return def end

-- Shows the plate in the owner window; nil when seen (unless def.force), in combat, or with no def. def: key, title,
-- what, why, icon (a file) or iconAtlas, steps = { { icon = file | atlas = name, a = "line 1", b = "line 2" } x3 },
-- button, buttonWidth, onButton(owner) (not run when combat started meanwhile), onClose(how) (every way it closes:
-- "dismiss", "button", "combat", "hidden"), afterTips(shown), block / blockTo / blockInsets (PlaceBlocker), tips (a list for Hook.ShowTips, or a function giving one: shown after the
-- button and onButton, those whose target is visible then, at most two), dim (the owner's content frame, faded to
-- 25%; never the owner itself, the plate would fade with it) or dims (a list of them), top (from the owner's top;
-- centred when nil), force, skin ("own" for a page inside SpookieUI's own window: Style tokens, Expressway; nil =
-- Blizzard's look, for anything on or beside Blizzard's frames - docs/DESIGN.md section 1, never mixed).
function Hook.Show(owner, def)
	def = Resolve(def)
	if not (owner and def and def.key) then return nil end
	if InCombatLockdown() then return nil end
	if not def.force and Hook.Seen(def.key) then return nil end
	local plate = plates[owner]
	-- Asked again while it shows (a page redrawn, a tab re-asked for): left as it is, not played again.
	if plate and plate.showing and not def.force and plate.def and plate.def.key == def.key then return plate end
	if plate and plate.skin ~= def.skin then
		if plate.showing then Hook.Close(owner, "combat") end
		plate = nil
	end
	plate = plate or BuildPlate(owner, def.skin)
	local L = plate.layout or LAYOUT
	plate.def = def
	-- def.level: over frames of the owner that sit higher (a secure overlay); a function: asked again a moment after the
	-- plate shows, for an owner that builds its rows after the first opening (For me's Upgrades, report 2026-11-25 23:31:
	-- the rows painted through the plate and took its button's clicks)
	-- (and over the owner's highest part, whatever page it shows: the self-test of 2026-12-18 found the Nameplates
	-- page's preview layer at +60 over the plate's +40, taking the plate's close clicks)
	local function Highest(frame, depth)
		local top = frame:GetFrameLevel()
		if depth > 6 then return top end
		for _, child in ipairs({ frame:GetChildren() }) do
			if child ~= plate and child ~= plate.blocker and child:IsShown() then top = math.max(top, Highest(child, depth + 1)) end
		end
		return top
	end
	local function Lift()
		local lv = def.level
		if type(lv) == "function" then local ok, v = pcall(lv) lv = ok and tonumber(v) or nil end
		lv = lv or 40
		local level = math.max(owner:GetFrameLevel() + lv, Highest(owner, 1) + 2)
		plate:SetFrameLevel(level)
		plate.blocker:SetFrameLevel(level - 1)
	end
	Lift()
	if type(def.level) == "function" and C_Timer then
		for _, delay in ipairs({ 0.1, 0.5, 1.5 }) do C_Timer.After(delay, function() if plate.showing and plate.def == def then Lift() end end) end
	end
	-- def.strata: over parts of the owner in a higher strata than its own (the world map's border and buttons).
	-- Without one: the owner's again (one plate per owner serves every page of it, some with a strata, some without).
	local strata = def.strata or owner:GetFrameStrata()
	plate:SetFrameStrata(strata)
	plate.blocker:SetFrameStrata(strata)
	PlaceBlocker(plate.blocker, owner, def)
	plate.blocker:Show()
	-- Content.
	local ring = plate.ring
	ring.icon:SetTexCoord(0, 1, 0, 1)
	if def.iconAtlas and HasAtlas(def.iconAtlas) then ring.icon:SetAtlas(def.iconAtlas) else ring.icon:SetTexture(def.icon or "Interface\\Icons\\INV_Misc_QuestionMark") end
	plate.title:SetText(def.title or "")
	plate.what:SetText(def.what or "")
	plate.why:SetText(def.why or "")
	for i, step in ipairs(plate.steps) do
		local info = def.steps and def.steps[i]
		step:SetShown(info ~= nil)
		if info then
			StepIcon(step.box, info, 34)
			step.line1:SetText(info.a or "")
			step.line2:SetText(info.b or "")
		end
		if plate.links[i] then plate.links[i]:SetShown(info ~= nil and def.steps[i + 1] ~= nil) end
	end
	if plate.skin == "own" then
		plate.button.text:SetText(def.button or "Got it")
		plate.button:SetWidth(math.max(def.buttonWidth or 0, math.ceil(tonumber(plate.button.text:GetStringWidth()) or 0) + 28))
	else
		plate.button:SetText(def.button or "Got it")
		plate.button:SetWidth(def.buttonWidth or 150)
	end
	-- The plate grows to hold a why line that wraps to three lines or more (0.70.2, in game: the Library Books intro's
	-- last line sat under the button), then is placed.
	local whyH = tonumber(plate.why:GetStringHeight()) or 0
	local buttonH = tonumber(plate.button:GetHeight()) or 22
	local height = math.max(L.height, math.ceil(-L.why + whyH + 14 + buttonH + 16))
	plate:SetHeight(height)
	local top = def.top or math.max(0, ((tonumber(owner:GetHeight()) or height) - height) / 2)
	plate:ClearAllPoints()
	plate:SetPoint("TOP", owner, "TOP", 0, -top)
	Hook.CloseTips(owner)
	plate.showing = true
	active[plate] = owner
	plate:SetAlpha(1)
	plate:Show()
	-- Motion (the header's list): every piece starts from its first state at once and plays from there.
	for _, dim in ipairs(Dims(def)) do Animate(dim, "hookDim", 0.2, 0, function(p) dim:SetAlpha(1 - 0.75 * p) end, nil, nil, true) end
	Animate(plate, "rise", 0.2, 0, function(p)
		plate:SetAlpha(p)
		plate:ClearAllPoints()
		plate:SetPoint("TOP", owner, "TOP", 0, -(top + 6 * (1 - p)))
	end, nil, nil, true)
	Animate(ring.icon, "settle", 0.2, 0.06, function(p)
		ring.icon:SetAlpha(p)
		ring.icon:SetSize(48 * (0.9 + 0.1 * p), 48 * (0.9 + 0.1 * p))
	end, nil, nil, true)
	if ring.glow then Animate(ring.glow, "pulse", 0.4, 0.12, function(p) ring.glow:SetAlpha(Hook.Pulse(p)) end, function() ring.glow:SetAlpha(0) end, ns.Motion and ns.Motion.EaseOut, true) end
	Animate(plate.title, "fade", 0.2, 0.08, function(p) plate.title:SetAlpha(p) end, nil, nil, true)
	Animate(plate.what, "fade", 0.2, 0.12, function(p) plate.what:SetAlpha(p) end, nil, nil, true)
	for i, step in ipairs(plate.steps) do
		local base = 0.26 + (i - 1) * 0.14
		local icon, box = step.box.icon, step.box
		Animate(box, "light", 0.16, base, function(p)
			box:SetAlpha(0.3 + 0.7 * p)
			if icon.SetDesaturation then icon:SetDesaturation(1 - p) end
		end, nil, nil, true)
		Animate(step.line1, "rise", 0.16, base + 0.03, function(p)
			step.line1:SetAlpha(p)
			step.line1:ClearAllPoints()
			step.line1:SetPoint("TOP", step.box, "BOTTOM", 0, L.lineGap - 3 * (1 - p))
		end, nil, nil, true)
		Animate(step.line2, "fade", 0.16, base + 0.06, function(p) step.line2:SetAlpha(p) end, nil, nil, true)
		local link = plate.links[i]
		if link then
			Animate(link, "grow", 0.16, base + 0.1, function(p)
				link:SetAlpha(p)
				link:SetWidth(math.max(0.1, 74 * p))
			end, nil, nil, true)
		end
	end
	Animate(plate.why, "fade", 0.2, 0.62, function(p) plate.why:SetAlpha(p) end, nil, nil, true)
	Animate(plate.button, "fade", 0.2, 0.62, function(p) plate.button:SetAlpha(p) end, nil, nil, true)
	if plate.button.LockHighlight then plate.button:LockHighlight() end
	return plate
end

-- how: "dismiss" (X), "button" (its button: seen, then def.onButton), "combat" (closed at once, not seen).
function Hook.Close(owner, how)
	local plate = plates[owner]
	if not (plate and plate.showing) then return end
	local def = plate.def
	plate.showing = false
	active[plate] = nil
	plate.blocker:Hide()
	if how == "combat" then
		if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(plate, "rise") end
		plate:Hide()
		Undim(def)
		if def and def.onClose then Guard(def.onClose)(how) end
		return
	end
	if def then Hook.MarkSeen(def.key) end
	Animate(plate, "rise", 0.14, 0, function(p) plate:SetAlpha(1 - p) end, function()
		plate:Hide()
		plate:SetAlpha(1)
		if def and def.onClose then Guard(def.onClose)(how) end
		-- Combat started during the fade: seen all the same, but no first step and no tips (review 2026-10-06).
		if how ~= "button" or not def or InCombatLockdown() then return end
		if def.onButton then Guard(def.onButton)(owner) end
		-- The follow-up tips (def.tips: a list, or a function giving one once the first step ran), in the plate's skin;
		-- only those whose target is visible then. def.afterTips(shown): told whether any came up.
		local shown = false
		if def.tips and not InCombatLockdown() then
			local kept = {}
			for _, info in ipairs(Resolve(def.tips) or {}) do
				local target = info.target
				if type(target) == "function" then target = target() end
				if target and target.IsVisible and target:IsVisible() then kept[#kept + 1] = info end
			end
			if #kept > 0 then
				if #kept > 1 and not kept[1].button then kept[1].button = "Next" end
				shown = Hook.ShowTips(owner, kept, def.skin, def.strata) ~= nil
			end
		end
		if def.afterTips then Guard(def.afterTips)(shown) end
	end, Hook.EaseIn, true)
	for _, dim in ipairs(Dims(def)) do Animate(dim, "hookDim", 0.2, 0, function(p) dim:SetAlpha(0.25 + 0.75 * p) end, nil, nil, true) end
end

-- Some plate or tip is up now (a once-only tip waits for the next chance rather than stack on it).
function Hook.Busy() return next(active) ~= nil end

function Hook.IsShown(owner)
	local plate = plates[owner]
	return plate ~= nil and plate.showing == true
end

--------------------------------------------------------------------------------
-- Help tips
--------------------------------------------------------------------------------

local tips = setmetatable({}, { __mode = "k" }) -- owner -> its tip box (the plate's follow-up tips)

-- skin "own": the tip in the own-window skin (panel fill, lineHi edge, Expressway, the default button, the arrow
-- greyed to the edge's colour with no glow), for a page inside SpookieUI's window.
-- The strata a tip takes over the whole window it belongs to: one step above the strata of the window's top frame
-- (the parent's ancestor right under UIParent), so the window's own border and children never draw across the tip
-- (report 20261218-042749: Send Mail's border over its tip's text; the user: "...").
-- A strata the caller asks for wins when it is higher.
local STRATA = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
local STRATA_RANK = {}
for i, name in ipairs(STRATA) do STRATA_RANK[name] = i end
local function StrataOver(parent, asked)
	local top = parent
	while top and top.GetParent and top:GetParent() and top:GetParent() ~= UIParent do top = top:GetParent() end
	local rank = math.min((STRATA_RANK[top and top.GetFrameStrata and top:GetFrameStrata() or "MEDIUM"] or 3) + 1, STRATA_RANK.FULLSCREEN_DIALOG)
	if asked and STRATA_RANK[asked] and STRATA_RANK[asked] > rank then rank = STRATA_RANK[asked] end
	return STRATA[rank]
end

local function BuildTip(parent, skin)
	local tip = CreateFrame("Frame", nil, parent)
	tip.skin = skin
	tip:SetSize(TIP_W, 100)
	tip:EnableMouse(true)
	tip:Hide()
	if skin == "own" then
		local Style, Widgets = ns.Style, ns.Widgets
		Style.Solid(tip, "BACKGROUND", "panel"):SetAllPoints()
		Style.Border(tip, "lineHi")
		tip.text = Style.Text(tip, 12, "text")
		tip.step = Style.Text(tip, 11, "muted")
		tip.button = Widgets.DefaultButton(tip, "", nil)
		tip.arrow = NewArrow(tip)
		tip.arrow.glow:Hide()
		tip.arrow.art:SetDesaturated(true)
		tip.arrow.art:SetVertexColor(Style.Color("lineHi"))
		local close = CreateFrame("Button", nil, tip)
		close:SetSize(20, 20)
		close:SetPoint("TOPRIGHT", -2, -2)
		close.text = Style.Text(close, 14, "muted")
		close.text:SetPoint("CENTER")
		close.text:SetText("x")
		close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
		close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
		close:SetScript("OnClick", Guard(function() Hook.CloseTip(tip) end))
		tip.close = close
	else
		Hook.GlowBox(tip)
		tip.text = Font(tip, "GameFontHighlightLeft")
		tip.step = Font(tip, "GameFontDisableSmall")
		tip.button = NewButton(tip, 80)
		tip.arrow = NewArrow(tip)
		tip.close = NewClose(tip, function() Hook.CloseTip(tip) end)
	end
	tip.text:SetPoint("TOPLEFT", 15, -15)
	tip.text:SetWidth(TIP_W - 30)
	tip.text:SetJustifyH("LEFT")
	tip.text:SetSpacing(2)
	tip.step:SetPoint("BOTTOMLEFT", 15, 16)
	tip.button:SetPoint("BOTTOMRIGHT", -15, 12)
	tip.button:SetScript("OnClick", Guard(function() if tip.onButton then tip.onButton(tip) else Hook.CloseTip(tip) end end))
	-- Hidden with its parent (the owner closing, Alt-Z, a cinematic): hidden for good, as the plate.
	tip:SetScript("OnHide", function(self)
		active[self] = nil
		-- A once-only tip (Hook.TipOnce) gone with its parent counts as seen, as a plate does with its owner.
		if self.showing and self.seenKey then Hook.MarkSeen(self.seenKey) end
		self.showing = false
		if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(self, "move") end
		self:Hide()
		self:SetAlpha(1)
	end)
	return tip
end

-- Where the box sits for a side of the target ("right" = right of it, the arrow pointing left at it), and where the
-- arrow's centre is from the box's anchor point (the numbers of the mockup's HelpTips).
local function Anchor(side, height)
	if side == "left" then return "TOPRIGHT", "LEFT", -23, 28, "right", "TOPRIGHT", 10.5, -28 end
	if side == "top" then return "BOTTOMLEFT", "TOP", -76, 18, "down", "BOTTOMLEFT", 76, -7.5 end
	if side == "bottom" then return "TOPLEFT", "BOTTOM", -76, -18, "up", "TOPLEFT", 76, 7.5 end
	local y = math.min(36, (height or 100) / 2)
	return "TOPLEFT", "RIGHT", 28, y, "left", "TOPLEFT", -10.5, -y
end
-- 4 units away from the target along the arrow: where an arriving tip starts.
local AWAY = { right = { 4, 0 }, left = { -4, 0 }, top = { 0, 4 }, bottom = { 0, -4 }, toast = { 0, 4 } }

local function Fill(tip, info, index, count)
	tip.text:SetText(info.text or "")
	local textHeight = tonumber(tip.text:GetStringHeight()) or 30
	local hasButton = info.button ~= false
	tip.button:SetShown(hasButton)
	if hasButton and tip.skin == "own" then
		tip.button.text:SetText(info.button or "Got it")
		tip.button:SetWidth(math.max(info.buttonWidth or 0, math.ceil(tonumber(tip.button.text:GetStringWidth()) or 0) + 24))
	elseif hasButton then
		tip.button:SetText(info.button or "Got it")
		tip.button:SetWidth(info.buttonWidth or 80)
	end
	tip.step:SetText(count and count > 1 and ("%d / %d"):format(index, count) or "")
	local height = math.floor(15 + textHeight + (hasButton and 46 or 18) + 0.5)
	return height
end

-- A tip stays inside its window (2026-11-09: the Dungeons page's tip ran past the options window's right edge): the
-- bounds are the tip's parent when the box fits in it, else the screen. Left/right of the target: the other side when
-- this one runs out. Above/below: the box slides sideways, the arrow keeps pointing at the target.
local MARGIN = 4
local function Span(frame, tip)
	if not (frame and frame.GetLeft) then return nil end
	local l, r = tonumber(frame:GetLeft()), tonumber(frame:GetRight())
	if not (l and r) then return nil end
	local k = (tonumber(frame.GetEffectiveScale and frame:GetEffectiveScale()) or 1) / (tonumber(tip:GetEffectiveScale()) or 1)
	return l * k, r * k
end
local function Bounds(tip)
	local width = tonumber(tip:GetWidth()) or TIP_W
	local l, r = Span(tip:GetParent(), tip)
	if l and r - l >= width + 2 * MARGIN then return l + MARGIN, r - MARGIN end
	l, r = Span(UIParent, tip)
	if l then return l + MARGIN, r - MARGIN end
end
local function Fit(tip, target, side)
	if side ~= "left" and side ~= "right" then return side end
	local tl, tr = Span(target, tip)
	local bl, br = Bounds(tip)
	if not (tl and bl) then return side end
	local width = tonumber(tip:GetWidth()) or TIP_W
	if side == "right" and tr + 28 + width > br and tl - 23 - width >= bl then return "left" end
	if side == "left" and tl - 23 - width < bl and tr + 28 + width <= br then return "right" end
	return side
end
local function Slide(tip, target, x)
	local tl, tr = Span(target, tip)
	local bl, br = Bounds(tip)
	if not (tl and bl) then return 0 end
	local width = tonumber(tip:GetWidth()) or TIP_W
	local left = (tl + tr) / 2 + x
	local shift = 0
	if left + width > br then shift = br - (left + width) end
	if left + shift < bl then shift = bl - left end
	return shift
end

local function Place(tip, info, height, dx, dy)
	tip:ClearAllPoints()
	local target = info.target
	if type(target) == "function" then target = target() end
	if not target then
		-- A toast: no target, no arrow, in the one toast area (UI/Toasts.lua: it rises 4 into its slot there); a full
		-- area closes the oldest at once and unseen, as combat does. Without the area: under the top of the screen.
		tip.arrow:Hide()
		tip.side = "toast"
		if ns.Toasts then
			tip.anchor = nil
			ns.Toasts.Push(tip, { kind = "notice", rise = 4, riseTime = 0.16, evict = function(t) Hook.CloseTip(t, "combat") end })
			return
		end
		tip.anchor = { "TOP", UIParent, "TOP", 0, -140 }
	else
		if ns.Toasts then ns.Toasts.Remove(tip) end -- a frame that was a toast before points at its target now
		local side = Fit(tip, target, info.side or "right")
		local point, relPoint, x, y, dir, arrowPoint, ax, ay = Anchor(side, height)
		if side == "top" or side == "bottom" then
			local shift = Slide(tip, target, x)
			x = x + shift
			ax = math.max(26, math.min((tonumber(tip:GetWidth()) or TIP_W) - 26, ax - shift)) -- still at the target
		end
		tip.anchor = { point, target, relPoint, x, y }
		tip.side = side
		PointArrow(tip.arrow, dir)
		tip.arrow:ClearAllPoints()
		tip.arrow:SetPoint("CENTER", tip, arrowPoint, ax, ay)
		tip.arrow:Show()
	end
	local a = tip.anchor
	tip:SetPoint(a[1], a[2], a[3], a[4] + (dx or 0), a[5] + (dy or 0))
end

local function Arrive(tip, clicked)
	local away = AWAY[tip.side] or { 0, 0 }
	local a = tip.anchor
	if not a then -- in the toast area: it places and lifts the tip, the tip only fades in
		Animate(tip, "move", 0.16, 0, function(p) tip:SetAlpha(p) end, nil, nil, clicked)
		return
	end
	Animate(tip, "move", 0.16, 0, function(p)
		tip:SetAlpha(p)
		tip:ClearAllPoints()
		tip:SetPoint(a[1], a[2], a[3], a[4] + away[1] * (1 - p), a[5] + away[2] * (1 - p))
	end, nil, nil, clicked)
end

-- One tip on its own (the world hook): def.parent (UIParent when nil), text, target (a region or a function giving
-- one; none = a toast at the top of the screen), side, width, button (false for none), buttonWidth, onButton(tip),
-- onClose(tip, how) where how is "dismiss" (its X) or "combat". Nil in combat.
function Hook.Tip(def)
	if not def or InCombatLockdown() then return nil end
	local tip = def.frame or BuildTip(def.parent or UIParent, def.skin)
	tip:SetWidth(def.width or TIP_W)
	tip.text:SetWidth((def.width or TIP_W) - 30)
	if not def.parent or def.parent == UIParent then
		tip:SetFrameStrata(def.strata or "DIALOG")
	else
		-- over the whole window it belongs to (StrataOver), and over the parent's own children
		tip:SetFrameStrata(StrataOver(def.parent, def.strata))
		tip:SetFrameLevel(def.parent:GetFrameLevel() + (def.level or 30))
	end
	tip.seenKey = def.seenKey
	local height = Fill(tip, def)
	tip:SetHeight(height)
	Place(tip, def, height)
	tip.onButton = def.onButton
	tip.onClose = def.onClose
	tip.showing = true
	active[tip] = true
	tip:Show()
	Arrive(tip, false)
	return tip
end

-- A tip shown once per account (key in SpookieUIDB.hooksSeen, reset by /spookie intro): its X, its button or its
-- parent closing marks it seen; combat closes it unseen. Nil when seen or in combat. def as Hook.Tip's.
local onceTips = {} -- key -> the tip TipOnce showed last (docs/harness/hooks.lua)
function Hook.TipOnce(key, def)
	if not (key and def) or Hook.Seen(key) or InCombatLockdown() then return nil end
	-- One tip per key: still up, it stays as it is; shown before (closed unseen), the same frame comes back.
	local old = onceTips[key]
	if old and old.showing then return old end
	local copy = {}
	for k, v in pairs(def) do copy[k] = v end
	copy.seenKey = key
	local onClose = def.onClose
	copy.onClose = function(tip, how)
		if how ~= "combat" then Hook.MarkSeen(key) end
		if onClose then onClose(tip, how) end
	end
	if old and old:GetParent() == (def.parent or UIParent) and old.skin == def.skin then copy.frame = old end
	local tip = Hook.Tip(copy)
	onceTips[key] = tip
	return tip
end

-- Takes a once-only tip down unseen (its target went away: the pet bar hidden, the arrow stopped).
function Hook.CloseOnce(key)
	local tip = onceTips[key]
	if tip and tip.showing then Hook.CloseTip(tip, "combat") end
end

function Hook.CloseTip(tip, how)
	if not (tip and tip.showing) then return end
	tip.showing = false
	active[tip] = nil
	local onClose = tip.onClose
	if how == "combat" then
		tip:Hide()
		if onClose then Guard(onClose)(tip, how) end
		return
	end
	Animate(tip, "move", 0.12, 0, function(p) tip:SetAlpha(1 - p) end, function()
		tip:Hide()
		tip:SetAlpha(1)
	end, Hook.EaseIn, true)
	if onClose then Guard(onClose)(tip, how or "dismiss") end
end

-- The plate's follow-up tips in the owner window (at most two): list = { { text, target, side, button }, ... }.
-- "Next" on the first moves the box to the second's target in one motion; the last button closes.
function Hook.ShowTips(owner, list, skin, strata)
	if not (owner and list and #list > 0) or InCombatLockdown() then return nil end
	local count = math.min(2, #list)
	local tip = tips[owner]
	if tip and tip.skin ~= skin then
		if tip.showing then Hook.CloseTip(tip, "combat") end
		tip = nil
	end
	if not tip then
		tip = BuildTip(owner, skin)
		tips[owner] = tip
	end
	-- Over the window's border (a tip may point past its edge, at a tab under it): above the whole window (StrataOver).
	tip:SetFrameStrata(StrataOver(owner, strata))
	tip:SetFrameLevel(math.max(owner:GetFrameLevel() + 45, 520))
	local index = 1
	local function Show(i, moving)
		index = i
		local info = list[i]
		local fromLeft, fromTop, fromHeight = tip:GetLeft(), tip:GetTop(), tip:GetHeight()
		local height = Fill(tip, info, i, count)
		tip.onButton = function() if index < count then Show(index + 1, true) else Hook.CloseTip(tip) end end
		tip:SetHeight(height)
		Place(tip, info, height)
		if not moving or not tip.anchor then -- (no anchor: a toast now, placed by the toast area)
			Arrive(tip, true)
			return
		end
		-- One motion to the next target: the box glides from where it was (280), its height follows, the text comes
		-- back after 30% of it and the arrow after 60%. Measured with the new height set, so a box anchored by its
		-- bottom (its top moving with its height) starts exactly where the old one stood.
		local toLeft, toTop = tip:GetLeft(), tip:GetTop()
		local dx = (tonumber(fromLeft) and tonumber(toLeft)) and (fromLeft - toLeft) or 0
		local dy = (tonumber(fromTop) and tonumber(toTop)) and (fromTop - toTop) or 0
		if tip.anchor[1]:find("^BOTTOM") then dy = dy - ((tonumber(fromHeight) or height) - height) end
		local a = tip.anchor
		local startHeight = tonumber(fromHeight) or height
		Animate(tip, "move", 0.28, 0, function(p)
			tip:SetAlpha(1)
			tip:SetHeight(startHeight + (height - startHeight) * p)
			tip:ClearAllPoints()
			tip:SetPoint(a[1], a[2], a[3], a[4] + dx * (1 - p), a[5] + dy * (1 - p))
			tip.text:SetAlpha(p < 0.3 and 0 or (p - 0.3) / 0.7)
			tip.step:SetAlpha(p < 0.3 and 0 or (p - 0.3) / 0.7)
			tip.arrow:SetAlpha(p < 0.6 and 0 or (p - 0.6) / 0.4)
		end, nil, nil, true)
	end
	tip.onClose = nil
	tip.showing = true
	active[tip] = true
	tip:SetAlpha(1)
	tip.text:SetAlpha(1)
	tip.step:SetAlpha(1)
	tip.arrow:SetAlpha(1)
	tip:Show()
	Show(1, false)
	return tip
end

function Hook.CloseTips(owner, how)
	local tip = tips[owner]
	if tip and tip.showing then Hook.CloseTip(tip, how) end
end

function Hook.TipsFor(owner) return tips[owner] end -- docs/harness/books.lua
function Hook.PlateFor(owner) return plates[owner] end -- docs/harness/books.lua
-- docs/harness/hooks.lua: the plate showing for a key (and its owner); the tip TipOnce gave for a key.
function Hook.ShowingPlate(key)
	for frame, owner in pairs(active) do
		if plates[owner] == frame and frame.def and frame.def.key == key then return frame, owner end
	end
end
function Hook.OnceTip(key) return onceTips[key] end

--------------------------------------------------------------------------------
-- The "i" button
--------------------------------------------------------------------------------

-- Blizzard's MainHelpPlateButton look (Blizzard_HelpPlate.xml), built from its two files; a click shows the plate
-- again (def as Hook.Show's, or a function giving it). Place it yourself (Blizzard: TOPLEFT of the window, 39, 20).
-- skin "own": the own-window skin's "?" instead - a 20 x 20 square with a 1-unit line edge and a muted "?" in
-- Expressway, for a page header inside SpookieUI's window (the mockup's ".ownwin .rail .q").
local function Toggle(owner, key, def)
	GameTooltip:Hide()
	if InCombatLockdown() then
		ns.Print("the introduction does not open in combat.")
		return
	end
	local info = Resolve(def)
	if not info then return end
	local copy = {}
	for k, v in pairs(info) do copy[k] = v end
	copy.key, copy.force = key or info.key, true
	owner = info.owner or owner -- (a window with more than one pane: the one that shows)
	if Hook.IsShown(owner) then Hook.Close(owner, "dismiss") else Hook.Show(owner, copy) end
end

local function OwnHelpButton(owner, key, def)
	local Style = ns.Style
	local button = CreateFrame("Button", nil, owner)
	button:SetSize(20, 20)
	local border = Style.Border(button, "line")
	button.text = Style.Text(button, 12, "muted")
	button.text:SetPoint("CENTER", 0, 0)
	button.text:SetText("?")
	button:SetScript("OnEnter", function(self)
		border:SetColor("lineHi")
		self.text:SetTextColor(Style.Color("text"))
		local info = Resolve(def)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("Introduction", 0.86, 0.87, 0.88)
		GameTooltip:AddLine(("What %s is and how it works."):format(info and info.title or "this"), 0.52, 0.54, 0.57, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function(self)
		border:SetColor("line")
		self.text:SetTextColor(Style.Color("muted"))
		GameTooltip:Hide()
	end)
	button:SetScript("OnClick", Guard(function() Toggle(owner, key, def) end))
	return button
end

function Hook.HelpButton(owner, key, def, skin)
	if skin == "own" then return OwnHelpButton(owner, key, def) end
	local button = CreateFrame("Button", nil, owner)
	button:SetSize(64, 64)
	button:SetHitRectInsets(20, 20, 20, 20)
	-- Over the window's border and portrait (NineSlicePanelTemplate 500, PortraitContainer 400), as Blizzard's 510.
	button:SetFrameLevel(math.max(owner:GetFrameLevel() + 30, 510))
	button.i = button:CreateTexture(nil, "BACKGROUND")
	button.i:SetTexture(HELP_I)
	button.i:SetSize(46, 46)
	button.i:SetPoint("CENTER")
	button.ring = button:CreateTexture(nil, "BORDER")
	button.ring:SetTexture(HELP_RING)
	button.ring:SetSize(64, 64)
	button.ring:SetPoint("CENTER", 12, -13)
	button.hover = button:CreateTexture(nil, "HIGHLIGHT")
	button.hover:SetTexture(HELP_I)
	button.hover:SetSize(46, 46)
	button.hover:SetPoint("CENTER")
	button.hover:SetBlendMode("ADD")
	button.hover:SetAlpha(0.4)
	button:SetScript("OnEnter", function(self)
		local info = Resolve(def)
		-- At the visible i's corner (the button is 64 with 20 insets) on the side of the screen's middle: an i near the
		-- screen's right edge (the Auction House's, top right) had its tip clamped back over it (0.99.115, layout lint).
		local x = self.GetCenter and self:GetCenter()
		local scale, uiScale = self:GetEffectiveScale(), UIParent:GetEffectiveScale()
		local screenW = UIParent:GetWidth()
		local right = type(x) == "number" and not (issecretvalue and issecretvalue(x)) and type(scale) == "number" and type(uiScale) == "number"
			and uiScale > 0 and type(screenW) == "number" and x * scale / uiScale > screenW / 2
		-- the 20 insets in the tip's units (the Auction House draws its i scaled)
		local tipScale = GameTooltip:GetEffectiveScale()
		local inset = (type(scale) == "number" and type(tipScale) == "number" and tipScale > 0) and 20 * scale / tipScale or 20
		if right then GameTooltip:SetOwner(self, "ANCHOR_LEFT", inset, -inset) else GameTooltip:SetOwner(self, "ANCHOR_RIGHT", -inset, -inset) end
		GameTooltip:SetText("Introduction", 1, 1, 1)
		GameTooltip:AddLine(("Show what %s is and how it works."):format(info and info.title or "this"), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetScript("OnClick", Guard(function() Toggle(owner, key, def) end))
	return button
end

--------------------------------------------------------------------------------
-- Combat closes every plate and tip at once (they come back from the "i" button or the next trigger)
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:SetScript("OnEvent", Guard(function()
	local list = {}
	for frame, owner in pairs(active) do list[#list + 1] = { frame, owner } end
	for _, entry in ipairs(list) do
		local frame, owner = entry[1], entry[2]
		if plates[owner] == frame then Hook.Close(owner, "combat") else Hook.CloseTip(frame, "combat") end
	end
end))
