-- The alert stack (wave 1, docs/mockups/wave1.html, HUD view): every reminder of SpookieUI in one column above the
-- character, under one mover. Blizzard's language (docs/DESIGN.md section 1): a 20-unit icon with a 1-unit black edge,
-- GameFontNormalMed2 text in a Blizzard colour, no panel behind it.
--
-- Rows are 22 high, one every 26, in a fixed order (ORDER below) so a row never changes place because another one
-- came first; the pet-health row is always the last one, so its alpha-driven gap (secret-safe, Reminders.lua) never
-- opens between two rows.
-- Align (0.77.6, the user: "..."): Left (the icons form one column), Center
-- (each row - icon and text as one unit - centred on the stack's anchor), Right (each unit ending at the anchor, the
-- icon still left of its text). The anchor is one point on the screen - the first row's bottom left, bottom centre or
-- bottom right (its top when growing down) - and the holder hangs from that very point, so no row's width, text, count
-- or the edge flip ever moves it. Before 0.77.6 the stack was always hung by its left edge: a stack placed "in the
-- middle" (the move box's centre on the screen's centre line, with the move preview's widths) drew its real rows off
-- to one side by half their width difference, and every text change ("Camp 9 min", "3 bag slots free") moved the
-- block's middle - the ~20 units the user saw. Not clamped to the screen out of a drag either: the clamp pushed a wide
-- stack near an edge sideways.
-- Motion (docs/DESIGN.md section 3; the mockup's motion scenarios):
--   arrive  200 ms, fade in + rise 6 at the row's own slot (ease-out)
--   leave   140 ms fade out (ease-in; 600 ms for an entry with calmLeave), then the rows after it close the gap: 280 ms
--           slide (ease-out)
--   in combat everything is placed at once (nothing slides in combat); Reduce motion = the end state (ns.Motion).
-- Nothing here is protected, and nothing protected is anchored to it: the secure buttons over rows (the gather, the
-- consumables' flyout, the group buffs; Reminders.lua, Consumables.lua, GroupBuffs.lua) are parented to UIParent and
-- placed on the screen where their row's icon will stand (AlertStack.Cover / Beside, out of combat only), never anchored
-- to a row. 0.77.1 anchored them to row.slot: a frame a protected frame is anchored to is restricted in combat with
-- everything it hangs on, so the stack could no longer lay itself out or clear its samples in a fight (0.77.3, in game:
-- the move box and its sample rows stuck on the screen after combat).
--
-- API (Modules/QoL/Reminders.lua is the only writer):
--   AlertStack.Set(key, entry)   entry = { text = "..." | fmt = "%s", value = v (may be secret: SetFormattedText),
--                                          color = { r, g, b }, icon = fileID or path, atlas = "name",
--                                          cooldown = { start, duration } (a reverse swipe), alpha = number (may be
--                                          secret: the row's alpha, never animated) }
--   AlertStack.Set(key, nil)     the row leaves
--   AlertStack.Configure{ grows = "up" | "down", align = "left" | "center" | "right", scale = 1,
--                         point = { x, y, "LEFT" | "CENTER" | "RIGHT" } | false, shown = bool, onMoved = fn }
--     point: the anchor from the screen's centre (UIParent units), for the alignment named in it (none: LEFT, as
--     saved before 0.77.6); read for another alignment it is moved by the share of MIN_WIDTH between the two.
--   AlertStack.SetMoving(bool), AlertStack.Moving(), AlertStack.Row(key), AlertStack.Holder(), AlertStack.Shown()
local _, ns = ...

local Motion = ns.Motion
local AlertStack = {}
ns.AlertStack = AlertStack

local Guard = ns.Guard("alert stack")
local issecret = issecretvalue or function() return false end

-- Wave 6 (docs/mockups/wave6.html "Decisions"): restock, bags, the consumables and one row per group buff sit between
-- ammo and camp, so every reminder shares one order.
-- 0.77.2: ammoBag (the quiver or pouch no longer fits) right after ammo (Modules/QoL/AmmoUpgrade.lua). The ammoKind row
-- (swap the list's ammo) went in 0.77.4: the list is swapped by itself, with [Undo] in chat.
-- Wave 9: profRank (train the next profession rank, Modules/Professions/RankAlert.lua) right after talents.
-- Wave 10: "bag" (the Cozy Sleeping Bag: ready to unroll, or Well-Rested's count while you lie in it) right after camp.
local ORDER = { "durability", "talents", "profRank", "ammo", "ammoBag", "restock", "bags", "food", "flask", "elixir", "scroll",
	"buff:fort", "buff:spirit", "buff:int", "buff:mark", "buff:bless", "camp", "bag", "gather", "pet", "petHealth" }
local ROW, PITCH, ICON = 22, 26, 20
local TEXT_X = ICON + 2 + 6 -- the icon with its 1-unit edge on each side, then 6
local MIN_WIDTH = 200 -- the mover's width when the rows are short (Edit Mode look: one block to grab)
local ARRIVE, LEAVE, SLIDE, RISE = 0.2, 0.14, 0.28, 6
local LEAVE_CALM = 0.6 -- an entry with calmLeave (the bags row after a loot, 0.77.6): it goes by itself, slowly
local DEFAULT_X, DEFAULT_Y = -100, 100 -- the first row's bottom left, from the screen's centre (the mockup)
AlertStack.ORDER, AlertStack.ROW, AlertStack.PITCH, AlertStack.ICON = ORDER, ROW, PITCH, ICON

local rank = {}
for index, key in ipairs(ORDER) do rank[key] = index end

local entries = {}   -- key -> entry (what should show)
local rows = {}      -- key -> row frame
local holder, mover
local config = { grows = "up", align = "left", scale = 1, point = false, shown = true }
local moving = false
local combat = false
local movers = {} -- every NewMover frame (the move mode hides them while it is open)
local generation = 0 -- a new layout cancels what a leave fade was going to do after it

local function EaseIn(t) return t * t * t end

local function InCombat()
	if combat or InCombatLockdown() then return true end
	local affecting = UnitAffectingCombat and UnitAffectingCombat("player")
	if issecret(affecting) then return true end
	return affecting and true or false
end
AlertStack.InCombat = InCombat

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

-- The way the stack grows now: the chosen one (Grow), or the other when the rows would run off the screen's edge that
-- way from where the first row sits (0.77.3). grow is set by Layout before anything is placed.
local grow = "up"
local preview, hiddenCount = nil, 0 -- moving: at most this many rows (a short preview from the anchor); how many not shown

local ALIGNS = { left = 0, center = 0.5, right = 1 } -- the anchor's share of the width from the left
local SIDE = { left = "LEFT", center = "", right = "RIGHT" }
-- A saved point names its alignment by a point name (Profiles keep only anchor names in a place: ns.ValidPlace).
local POINT_ALIGN = { LEFT = "left", CENTER = "center", RIGHT = "right", left = "left", center = "center", right = "right" }
local ALIGN_POINT = { left = "LEFT", center = "CENTER", right = "RIGHT" }

local function Align() return ALIGNS[config.align] and config.align or "left" end
AlertStack.Align = Align

-- The holder's and every row's anchor point: the bottom (top growing down) at the alignment's side.
local function Anchor()
	return (grow == "down" and "TOP" or "BOTTOM") .. SIDE[Align()]
end

-- Where the first row's slot is (holder units), and the offset of slot n from it: up the screen or down.
local function SlotY(slot)
	local step = (slot - 1) * PITCH
	return grow == "down" and -step or step
end

-- The anchor (the first row's bottom at the alignment's side) from the screen's centre (UIParent units), as saved. A
-- point saved for another alignment (or none: before 0.77.6, "left") moves by MIN_WIDTH's share between the two, so
-- the default place keeps its middle (-100 left = 0 center = +100 right) and a switch back and forth is lossless.
local function SavedPoint()
	local point = config.point
	local x, y, from = DEFAULT_X, DEFAULT_Y, "left"
	-- No saved place: the owner's own default when it gives one (defaultPoint() -> x, y, from; Reminders: on top of the
	-- Battle.net toast at the screen's left edge, read each time), else the mockup's.
	if type(point) ~= "table" and type(config.defaultPoint) == "function" then
		local ok, dx, dy, dfrom = pcall(config.defaultPoint)
		if ok and type(dx) == "number" and type(dy) == "number" then x, y, from = dx, dy, POINT_ALIGN[dfrom] or "left" end
	end
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		x, y, from = point[1], point[2], POINT_ALIGN[point[3]] or "left"
	end
	local scale = config.scale > 0 and config.scale or 1
	return x + (ALIGNS[Align()] - ALIGNS[from]) * MIN_WIDTH * scale, y
end

-- The direction for count rows: the chosen one when they fit on the screen that way, else the other when they fit
-- there (or more of them do).
function AlertStack.GrowFor(count)
	local chosen = config.grows == "down" and "down" or "up"
	local height = UIParent:GetHeight()
	if type(height) ~= "number" or issecret(height) or height < 200 then return chosen end -- no real screen (the harness's stand-in)
	local half = height / 2
	local _, y = SavedPoint()
	local scale = config.scale > 0 and config.scale or 1
	local tall = (math.max(1, count) * PITCH - (PITCH - ROW)) * scale
	local roomUp = half - y              -- from the first row's bottom to the screen's top
	local roomDown = half + y + ROW * scale -- from the first row's top to the screen's bottom
	if chosen == "up" and tall > roomUp and roomDown > roomUp then return "down" end
	if chosen == "down" and tall > roomDown and roomUp > roomDown then return "up" end
	return chosen
end

local function PlaceHolder()
	holder:ClearAllPoints()
	local x, y = SavedPoint()
	-- Saved as the anchor from the screen's centre, in screen (UIParent) units; the holder is scaled. Hung from that one
	-- point, so a wider or narrower holder grows about it and never moves it.
	local scale = config.scale > 0 and config.scale or 1
	if grow == "down" then
		holder:SetPoint(Anchor(), UIParent, "CENTER", x / scale, (y + ROW * scale) / scale)
	else
		holder:SetPoint(Anchor(), UIParent, "CENTER", x / scale, y / scale)
	end
end

local function SavePoint()
	local left, right, bottom, top = holder:GetLeft(), holder:GetRight(), holder:GetBottom(), holder:GetTop()
	local cx, cy = UIParent:GetCenter()
	if not (left and right and bottom and top and cx and cy) then return end
	local factor = holder:GetScale() or 1 -- holder units -> UIParent units (its parent)
	local firstBottom = grow == "down" and (top - ROW) or bottom
	local x = left + (right - left) * ALIGNS[Align()]
	config.point = { math.floor(x * factor - cx + 0.5), math.floor(firstBottom * factor - cy + 0.5), ALIGN_POINT[Align()] }
	if config.onMoved then config.onMoved(config.point) end
end

-- A mover in Blizzard's Edit Mode look (the mockup's "Moving the alerts": a blue selection with the frame's name):
-- a 2-unit edge, a faint blue fill, the name in the middle. It covers target (4 units around it) and drags it.
-- canMove() says whether a drag may start now; onStop runs after the drop (save the place there).
function AlertStack.NewMover(target, label, canMove, onStop)
	local frame = CreateFrame("Frame", nil, target)
	frame:SetPoint("TOPLEFT", -4, 4)
	frame:SetPoint("BOTTOMRIGHT", 4, -4)
	frame:SetFrameLevel(target:GetFrameLevel() + 10)
	local fill = frame:CreateTexture(nil, "BACKGROUND")
	fill:SetAllPoints()
	fill:SetColorTexture(0.157, 0.471, 0.784, 0.28)
	local edges = {}
	for index = 1, 4 do
		local edge = frame:CreateTexture(nil, "BORDER")
		edge:SetColorTexture(0.247, 0.580, 0.839, 1)
		edges[index] = edge
	end
	edges[1]:SetPoint("TOPLEFT") edges[1]:SetPoint("TOPRIGHT") edges[1]:SetHeight(2)
	edges[2]:SetPoint("BOTTOMLEFT") edges[2]:SetPoint("BOTTOMRIGHT") edges[2]:SetHeight(2)
	edges[3]:SetPoint("TOPLEFT") edges[3]:SetPoint("BOTTOMLEFT") edges[3]:SetWidth(2)
	edges[4]:SetPoint("TOPRIGHT") edges[4]:SetPoint("BOTTOMRIGHT") edges[4]:SetWidth(2)
	-- The name on a dark plate above the box (below it when the screen's top leaves no room), never over the rows
	-- (0.77.3: "Reminders" over "Fortitude missing on 3" could not be read).
	frame.plate = CreateFrame("Frame", nil, frame)
	frame.plate:SetFrameLevel(frame:GetFrameLevel() + 2)
	local plateBg = frame.plate:CreateTexture(nil, "BACKGROUND")
	plateBg:SetAllPoints()
	plateBg:SetColorTexture(0, 0, 0, 0.85)
	frame.label = frame.plate:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.label:SetPoint("CENTER")
	frame.label:SetText(label)
	frame.PlacePlate = function(self)
		local w = self.label:GetUnboundedStringWidth()
		w = (not issecret(w) and type(w) == "number") and w or 60
		self.plate:SetSize(math.ceil(w) + 12, 20)
		self.plate:ClearAllPoints()
		local top, screenTop = self:GetTop(), UIParent:GetTop()
		if type(top) == "number" and type(screenTop) == "number" and not issecret(top) and top + 22 > screenTop then
			self.plate:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
		else
			self.plate:SetPoint("BOTTOMLEFT", self, "TOPLEFT", 0, 2)
		end
	end
	frame:HookScript("OnShow", function(self) self:PlacePlate() end)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function() if canMove() and not InCombatLockdown() then target:StartMoving() end end)
	frame:SetScript("OnDragStop", Guard(function()
		target:StopMovingOrSizing()
		onStop()
		frame:PlacePlate()
	end))
	-- While the one move mode is open (UI/MoveMode.lua) its own box stands for the element: this one stays hidden.
	frame:HookScript("OnShow", function(self)
		if ns.MoveMode and ns.MoveMode.SuppressesMovers() then self:Hide() end
	end)
	frame:Hide()
	movers[#movers + 1] = frame
	return frame
end

-- Every mover hidden (the one move mode opening: a per-module Move left on would put a second box on its element).
-- Each module shows its own again from its Move / Lock state when the mode ends (its sample(false) lays it out).
function AlertStack.HideMovers()
	for _, frame in ipairs(movers) do frame:Hide() end
end
function AlertStack.Movers() return movers end

-- The stack's place from where its holder is now (the move mode's drop), then placed from it.
function AlertStack.SaveDrag()
	if not holder then return end
	SavePoint()
	PlaceHolder()
	AlertStack.Reanchor()
end

-- The stack's mover also shows which way it grows (a small arrow at that end) and, in a preview, how many rows more
-- the stack can hold beyond the ones shown ("+14 more" faint on its name plate).
local function PaintMover()
	if not mover then return end
	mover.label:SetText(hiddenCount > 0 and ("Reminders  |cff8a8a8a+%d more|r"):format(hiddenCount) or "Reminders")
	mover.arrow:ClearAllPoints()
	if grow == "down" then
		mover.arrow:SetPoint("BOTTOMRIGHT", -4, 4)
		mover.arrow:SetRotation(math.pi)
	else
		mover.arrow:SetPoint("TOPRIGHT", -4, -4)
		mover.arrow:SetRotation(0)
	end
	if mover:IsShown() then mover:PlacePlate() end
end
AlertStack.Grow = function() return grow end

local function BuildMover()
	mover = AlertStack.NewMover(holder, "Reminders", function() return moving end, function()
		SavePoint()
		PlaceHolder()
		AlertStack.Reanchor()
	end)
	mover.arrow = mover:CreateTexture(nil, "OVERLAY")
	mover.arrow:SetSize(12, 12)
	mover.arrow:SetTexture(ns.Style.MEDIA .. "Arrow.png")
	mover.arrow:SetVertexColor(0.247, 0.580, 0.839, 1)
	PaintMover()
end

local function Build()
	if holder then return end
	holder = CreateFrame("Frame", "SpookieUIAlertStack", UIParent)
	holder:SetFrameStrata("MEDIUM")
	holder:SetSize(MIN_WIDTH, ROW)
	holder:SetMovable(true)
	-- Clamped only while it is being moved (the preview, SetPreview): out of that a clamp would push a stack whose rows
	-- grew near an edge sideways, and the anchor must never move by itself (0.77.6).
	holder:SetClampedToScreen(false)
	-- The stack hidden: every "Hide for now" box with it (a hidden parent need not tell its rows).
	holder:HookScript("OnHide", function() if AlertStack.HideAllBoxes then AlertStack.HideAllBoxes(true) end end)
	BuildMover()
	-- What AlertStack.Configure kept before the stack existed.
	holder:SetScale(config.scale > 0 and config.scale or 1)
	PlaceHolder()
	if moving then AlertStack.SetMoving(true) end
	-- Combat from now on (a stack built inside a fight starts in it).
	if InCombatLockdown() then combat = true end
	if AlertStack.Listen then AlertStack.Listen() end
end

-- Files that add to a row once it exists (Modules/QoL/RowGuide.lua: the guide click): fn(row, key), now for the rows
-- already made and later for each new one.
AlertStack.newRowListeners = {}
function AlertStack.OnNewRow(fn)
	AlertStack.newRowListeners[#AlertStack.newRowListeners + 1] = fn
	for key, row in pairs(rows) do fn(row, key) end
end

local function NewRow(key)
	local row = CreateFrame("Frame", nil, holder)
	row:SetSize(MIN_WIDTH, ROW)
	row.key = key
	row.edge = row:CreateTexture(nil, "BACKGROUND")
	row.edge:SetColorTexture(0, 0, 0, 1)
	row.edge:SetSize(ICON + 2, ICON + 2)
	row.edge:SetPoint("LEFT", 0, 0)
	-- The icon's square as a frame: what a secure button over the icon is anchored to (the consumables flyout, the
	-- gather and group buff buttons). The game refuses a protected frame anchored to a texture ("Cannot anchor
	-- protected frames to regions", 0.77.0 in game), so never anchor those to row.edge. No mouse: it takes no clicks.
	row.slot = CreateFrame("Frame", nil, row)
	row.slot:SetAllPoints(row.edge)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ICON, ICON)
	row.icon:SetPoint("CENTER", row.edge, "CENTER")
	-- Blizzard's cooldown swipe on the icon (Camp: the time left, drawn in reverse).
	row.cooldown = CreateFrame("Cooldown", nil, row, "CooldownFrameTemplate")
	row.cooldown:SetAllPoints(row.icon)
	row.cooldown:SetReverse(true)
	row.cooldown:SetHideCountdownNumbers(true)
	row.cooldown:Hide()
	row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalMed2")
	row.text:SetPoint("LEFT", TEXT_X, 0)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	AlertStack.BuildHideBox(row)
	row:Hide()
	rows[key] = row
	for _, fn in ipairs(AlertStack.newRowListeners) do fn(row, key) end
	return row
end

-- The entry's look on its row, in place (a value change never replays the arrival).
local function Paint(row, entry)
	row.calmLeave = entry.calmLeave and true or nil
	if entry.fmt then row.text:SetFormattedText(entry.fmt, entry.value) else row.text:SetText(entry.text or "") end
	local color = entry.color or { 1, 0.82, 0 }
	row.text:SetTextColor(color[1], color[2], color[3])
	local square = true
	if entry.atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(entry.atlas) then
		row.icon:SetTexCoord(0, 1, 0, 1)
		row.icon:SetAtlas(entry.atlas)
		square = entry.atlasSquare and true or false
	else
		row.icon:SetTexture(entry.icon or 134400) -- INV_Misc_QuestionMark
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	end
	if square then
		row.icon:SetSize(ICON, ICON)
	else
		row.icon:SetSize(math.floor(ICON * 32 / 41 + 0.5), ICON) -- a micro button's shape, 32 x 41
	end
	if entry.cooldown and type(entry.cooldown[1]) == "number" and type(entry.cooldown[2]) == "number" then
		row.cooldown:SetCooldown(entry.cooldown[1], entry.cooldown[2])
		row.cooldown:Show()
	else
		row.cooldown:Clear()
		row.cooldown:Hide()
	end
	-- The row is exactly the unit (icon and text), so Center and Right place what is drawn; the box keeps its gap.
	local width = TEXT_X
	local textWidth = row.text:GetUnboundedStringWidth()
	if not issecret(textWidth) and type(textWidth) == "number" then width = width + math.ceil(textWidth) end
	row:SetWidth(width)
end

--------------------------------------------------------------------------------
-- Layout
--------------------------------------------------------------------------------

local function Wanted()
	local list = {}
	hiddenCount = 0
	if not config.shown then return list end
	for _, key in ipairs(ORDER) do
		if entries[key] then
			if preview and #list >= preview then hiddenCount = hiddenCount + 1 else list[#list + 1] = key end
		end
	end
	return list
end

-- The row's anchor is the stack's (TOPLEFT growing down, BOTTOMLEFT up) and is set again when Grow changes: the first
-- slot's offset is 0 both ways, so a row checked by its offset alone kept the old anchor (0.77.3, in game with Grow down:
-- "Low durability" drawn over the last row and an empty first slot).
local function SetY(row, y)
	row.y, row.anchor = y, Anchor()
	row:ClearAllPoints()
	row:SetPoint(Anchor(), holder, Anchor(), 0, y)
end

local function SizeHolder(count)
	local width = MIN_WIDTH
	for _, row in pairs(rows) do
		if row:IsShown() and not row.leaving then
			local w = row:GetWidth()
			if not issecret(w) and type(w) == "number" and w > width then width = w end
		end
	end
	holder:SetSize(width, math.max(ROW, count * PITCH - (PITCH - ROW)))
end

-- Every wanted row at its slot: new ones arrive, moved ones slide (or jump when animate is false).
local function Place(list, animate)
	for slot, key in ipairs(list) do
		local row = rows[key] or NewRow(key)
		local entry = entries[key]
		local target = SlotY(slot)
		row.alphaDriven = type(entry.alpha) ~= "nil"
		Motion.Stop(row, "fade")
		row.leaving = nil
		if not row:IsShown() then
			row.slotIndex = slot -- (row.slot is the icon's square frame the secure buttons anchor to: never a number)
			Paint(row, entry)
			row:Show()
			if animate and type(entry.alpha) == "nil" then
				SetY(row, target - RISE)
				row:SetAlpha(0)
				Motion.Run(row, "slide", ARRIVE, 0, function(p)
					row:SetAlpha(p)
					SetY(row, target - RISE * (1 - p))
				end)
			else
				Motion.Stop(row, "slide")
				SetY(row, target)
				if type(entry.alpha) ~= "nil" then row:SetAlpha(entry.alpha) else row:SetAlpha(1) end
			end
		else
			if type(entry.alpha) ~= "nil" then row:SetAlpha(entry.alpha) elseif not animate then row:SetAlpha(1) end
			if row.slotIndex ~= slot or row.y ~= target or row.anchor ~= Anchor() then
				row.slotIndex = slot
				if row.anchor ~= Anchor() then animate = false end -- the direction changed: placed, not slid across the stack
				if animate then
					local from = row.y or target
					-- A row still arriving is taken over by the slide: its fade-in finishes with it.
					local fromAlpha = type(entry.alpha) == "nil" and row:GetAlpha() or nil
					if issecret(fromAlpha) or type(fromAlpha) ~= "number" then fromAlpha = nil end
					Motion.Run(row, "slide", SLIDE, 0, function(p)
						SetY(row, from + (target - from) * p)
						if fromAlpha and fromAlpha < 1 then row:SetAlpha(fromAlpha + (1 - fromAlpha) * p) end
					end)
				else
					Motion.Stop(row, "slide")
					SetY(row, target)
				end
			end
			if not animate and type(entry.alpha) == "nil" then row:SetAlpha(1) end
		end
	end
	SizeHolder(#list)
	PaintMover()
	AlertStack.Reanchor()
	if config.onLayout then config.onLayout() end
end

local function Layout(animate)
	if not holder then return end
	if animate == nil then animate = not InCombat() end
	generation = generation + 1
	local token = generation
	local list = Wanted()
	local direction = AlertStack.GrowFor(#list)
	if direction ~= grow then
		grow = direction
		PlaceHolder()
		animate = false -- the other way round: placed, not slid
	end
	local wanted = {}
	for _, key in ipairs(list) do wanted[key] = true end
	local leaving = {}
	for key, row in pairs(rows) do
		if row:IsShown() and not wanted[key] then leaving[#leaving + 1] = row end
	end
	-- A leaving row with an alpha of its own (pet health) goes at once: its alpha is the game's, not ours.
	if animate and #leaving > 0 then
		local pending = 0
		for _, row in ipairs(leaving) do
			if row.alphaDriven then
				Motion.Stop(row, "fade")
				row:Hide()
			else
				pending = pending + 1
				row.leaving = true
				Motion.Stop(row, "slide")
				local from = row:GetAlpha()
				if issecret(from) or type(from) ~= "number" then from = 1 end
				Motion.Run(row, "fade", row.calmLeave and LEAVE_CALM or LEAVE, 0, function(p) row:SetAlpha(from * (1 - p)) end, function()
					row:Hide()
					row.leaving = nil
					pending = pending - 1
					if pending == 0 and token == generation then Place(Wanted(), not InCombat()) end
				end, EaseIn)
			end
		end
		if pending > 0 then
			-- The rows that stay wait where they are; the new ones arrive once the gap has closed.
			SizeHolder(#list)
			return
		end
	else
		for _, row in ipairs(leaving) do
			Motion.Stop(row, "fade")
			Motion.Stop(row, "slide")
			row.leaving = nil
			row:Hide()
		end
	end
	Place(list, animate)
end
AlertStack.Layout = Guard(Layout)

--------------------------------------------------------------------------------
-- API
--------------------------------------------------------------------------------

function AlertStack.Set(key, entry)
	if not rank[key] then error("AlertStack.Set: unknown key " .. tostring(key), 2) end
	-- Nothing to clear and nothing built yet (a row that is off says so at login): the stack is not built for it (plan
	-- 2026-10-12 Task 29: an Off login builds nothing).
	if not holder and entry == nil then return end
	Build()
	entry = AlertStack.Filter(key, entry)
	local had = entries[key] ~= nil
	entries[key] = entry
	local row = rows[key]
	if row and entry then row.alphaDriven = type(entry.alpha) ~= "nil" end
	if entry and had and row and row:IsShown() and not row.leaving then
		-- Already on screen: redrawn in place.
		Paint(row, entry)
		if type(entry.alpha) ~= "nil" then row:SetAlpha(entry.alpha) end
		SizeHolder(#Wanted())
		-- Centered or right-aligned, a new text width moves the icon: the secure button over it follows (out of combat).
		AlertStack.Reanchor()
		return
	end
	if (entry ~= nil) ~= had or (entry and row and row.leaving) then Layout() end
end

function AlertStack.Get(key) return entries[key] end

--------------------------------------------------------------------------------
-- "Hide for now" (0.77.3, the user: "..."): a small check box fades in
-- (120 ms) just right of the row's text while the row is pointed at. A click hides this occurrence - the row leaves as
-- any row does - until its condition clears and comes back, or the row says something else: the signature is the
-- entry's dismissKey, else its text with the numbers taken out plus its colour ("3 bag slots free" and "2 bag slots free" are the
-- same occurrence until the colour turns orange at 1 free; "No food buff" until you have food and lose it again). A
-- right-click hides the row for this session (until a /reload). Rows with a secure button (gather, the consumables, the
-- group buffs): nothing in combat ("after combat" in the box's tooltip). Samples (test mode, Move, self-tests) are never
-- hidden. The box sits outside the row: it never covers the row's click areas (restock, swap, the secure buttons).
--------------------------------------------------------------------------------

local dismissed, sessionHidden, real = {}, {}, {}
local SECURE = { gather = true, bag = true, food = true, flask = true, elixir = true, scroll = true }
local function Secure(key) return SECURE[key] or key:find("^buff:") ~= nil end

local function Signature(entry)
	if entry.dismissKey ~= nil then return tostring(entry.dismissKey) end
	local text = entry.text or entry.fmt or ""
	local c = type(entry.color) == "table" and entry.color or {}
	local color = ("%s,%s,%s"):format(tostring(c[1]), tostring(c[2]), tostring(c[3]))
	return (text:gsub("%d+", "#")) .. "|" .. color
end

-- The entry as the stack keeps it: nil while this occurrence is hidden.
function AlertStack.Filter(key, entry)
	real[key] = entry
	if entry == nil then dismissed[key] = nil return nil end -- the condition cleared: the next one shows
	if entry.sample then return entry end
	if sessionHidden[key] then return nil end
	if dismissed[key] then
		if dismissed[key] == Signature(entry) then return nil end
		dismissed[key] = nil
	end
	return entry
end

-- 0.77.4 (in game: the box stayed up beside "Restock 2 items" after the pointer had left): leaving is no longer an event
-- the box waits for. The restock row's click area set its own OnLeave after WatchHover had hooked it (SetScript drops
-- the hook), a row that slides or leaves under a still pointer gets no OnLeave, and a row hidden with its box up showed
-- the box again on its next arrival. Now, while the box is up, it asks every frame whether the pointer is over the row
-- or the box (IsMouseOver: the rectangle, whatever child frame lies on top) and fades out (120 ms) after 0.1 s away; a
-- row that hides, a stack that hides and combat take the box at once.
local BOX, GAP, LINGER, BOX_FADE = 14, 6, 0.1, 0.12 -- GAP: from the text's end (the row's right edge)

local function Over(frame, ...)
	local ok, over = pcall(frame.IsMouseOver, frame, ...)
	return ok and over == true
end

-- The pointer on the row or on its box (the row's rectangle reaches over the gap to the box's right edge).
local function Pointed(row)
	if not (row:IsVisible() and entries[row.key] and not row.leaving) then return false end
	return Over(row, 0, 0, 0, GAP + BOX + 2) or Over(row.hideBox)
end
AlertStack.Pointed = Pointed

-- The box goes: a 120 ms fade, or at once (instant: the row or the stack hid, or the harness).
local function HideBox(row, instant)
	local box = row.hideBox
	if not box then return end
	box.away = nil
	if not box:IsShown() then return end
	if instant then
		Motion.Stop(box, "fade")
		box.fadingOut = nil
		box.tick:Hide()
		box:Hide()
		return
	end
	if box.fadingOut then return end
	box.fadingOut = true
	local from = box:GetAlpha()
	if issecret(from) or type(from) ~= "number" then from = 1 end
	if issecret(from) or type(from) ~= "number" then from = 1 end
	Motion.Run(box, "fade", BOX_FADE, 0, function(p) box:SetAlpha(from * (1 - p)) end, function()
		box.fadingOut = nil
		box.tick:Hide()
		box:Hide()
	end, EaseIn)
end
AlertStack.HideBox = HideBox

local function ShowBox(row, on)
	local box = row.hideBox
	if not box then return end
	if not on then
		-- A leave event only starts the count: the box's own check (OnUpdate) decides, so it ends the same way
		-- whichever frame the pointer left by.
		if box:IsShown() and not box.away then box.away = 0 end
		return
	end
	local entry = entries[row.key]
	if not entry or entry.sample or row.leaving or not row:IsVisible() then return end
	box.away, box.fadingOut = nil, nil
	if not box:IsShown() then
		box:SetAlpha(0)
		box:Show()
	end
	-- The alpha it starts from, read once: GetAlpha can be a secret number in combat (report 2026-10-10, AlertStack:634).
	local start = box:GetAlpha()
	if issecret(start) or type(start) ~= "number" then start = 0 end
	Motion.Run(box, "fade", BOX_FADE, 0, function(p) box:SetAlpha(math.max(start, p)) end)
end

-- The self-test (Tests/Requests0772.lua): the box up on a row as a hover would show it, samples included.
function AlertStack.ShowBoxForTest(row)
	local box = row and row.hideBox
	if not box then return end
	box.away, box.fadingOut = nil, nil
	Motion.Stop(box, "fade")
	box:SetAlpha(1)
	box:Show()
end

-- Every box down (the stack hid, combat began).
local function HideAllBoxes(instant)
	for _, row in pairs(rows) do HideBox(row, instant) end
end
AlertStack.HideAllBoxes = HideAllBoxes

-- A frame of another file over a row (the restock click, the ammo swap, the guide click) shows the box too while
-- pointed at. Hooked, so the frame's own OnEnter / OnLeave stay; a frame that sets them after this call loses only the
-- show (the hide never depends on it).
function AlertStack.WatchHover(frame, key)
	local row = rows[key]
	if not (frame and row) or frame.hideBoxWatch then return end
	frame.hideBoxWatch = true
	frame:HookScript("OnEnter", function() ShowBox(row, true) end)
	frame:HookScript("OnLeave", function() ShowBox(row, false) end)
end

function AlertStack.Dismiss(key, session)
	local entry = real[key]
	if not entry or entry.sample then return false end
	if Secure(key) and InCombatLockdown() then return false end
	if session then sessionHidden[key] = true else dismissed[key] = Signature(entry) end
	AlertStack.Set(key, entry)
	return true
end
AlertStack.ForgetDismissed = function() dismissed, sessionHidden = {}, {} end -- the harness

function AlertStack.BuildHideBox(row)
	-- The row tells hover only (clicks go through to the world, as before).
	if row.SetMouseMotionEnabled then
		pcall(row.SetMouseMotionEnabled, row, true)
		if row.SetMouseClickEnabled then pcall(row.SetMouseClickEnabled, row, false) end
	end
	row:SetScript("OnEnter", function(self) ShowBox(self, true) end)
	row:SetScript("OnLeave", function(self) ShowBox(self, false) end)
	-- A row that leaves (or hides with the stack) takes its box with it: never shown again on its next arrival.
	row:HookScript("OnHide", function(self) HideBox(self, true) end)
	local box = CreateFrame("Button", nil, row)
	box:SetSize(BOX, BOX)
	box:SetPoint("LEFT", row, "RIGHT", GAP, 0)
	box:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	box.art = box:CreateTexture(nil, "ARTWORK")
	box.art:SetAllPoints()
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("checkbox-minimal") then box.art:SetAtlas("checkbox-minimal")
	else box.art:SetTexture("Interface\\Buttons\\UI-CheckBox-Up") end
	box.tick = box:CreateTexture(nil, "OVERLAY")
	box.tick:SetAllPoints()
	box.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	box.tick:Hide()
	box:SetScript("OnEnter", function(self)
		self.tick:Show()
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Hide for now", 1, 1, 1)
		if Secure(row.key) and InCombatLockdown() then
			GameTooltip:AddLine("After combat", NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
		else
			GameTooltip:AddLine("Comes back when it changes or clears.", 0.52, 0.54, 0.57, true)
			GameTooltip:AddLine("Right-click: hide for this session", 0.52, 0.54, 0.57)
		end
		GameTooltip:Show()
	end)
	box:SetScript("OnLeave", function(self)
		self.tick:Hide()
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		ShowBox(row, false)
	end)
	-- While up: the pointer away from the row and the box for LINGER -> the fade; back during the fade -> up again.
	box:SetScript("OnUpdate", function(self, elapsed)
		if Pointed(row) then
			self.away = nil
			if self.fadingOut then ShowBox(row, true) end
			return
		end
		if not entries[row.key] or row.leaving then HideBox(row) return end
		self.away = (self.away or 0) + (tonumber(elapsed) or 0)
		if self.away >= LINGER then HideBox(row) end
	end)
	box:SetScript("OnClick", Guard(function(self, button)
		if not AlertStack.Dismiss(row.key, button == "RightButton") then return end
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		self.tick:Hide()
		self:Hide()
	end))
	box:Hide()
	row.hideBox = box
end

-- Only the alpha of a row on screen (the pet-health row on every health change: nothing repainted). False when the
-- row is not up (the caller sets it whole then).
function AlertStack.SetAlpha(key, alpha)
	local entry, row = entries[key], rows[key]
	if not (entry and row and row:IsShown() and not row.leaving) or type(entry.alpha) == "nil" then return false end
	entry.alpha = alpha
	row:SetAlpha(alpha)
	return true
end

-- Every row at once, the way it should be now (used after the stack's settings change and when combat starts).
function AlertStack.Snap()
	if holder then Layout(false) end
end

function AlertStack.Configure(settings)
	for key, value in pairs(settings) do config[key] = value end
	if type(config.scale) ~= "number" or config.scale <= 0 then config.scale = 1 end
	-- Not built yet: kept for the first row, which builds the stack with it (Build; plan 2026-10-12 Task 29: an Off
	-- login builds nothing).
	if not holder then return end
	holder:SetScale(config.scale)
	PlaceHolder()
	holder:SetShown(true)
	Layout(false)
	AlertStack.SetMoving(moving)
end

function AlertStack.SetMoving(on)
	moving = on and true or false
	if not mover then return end
	if moving and InCombatLockdown() then moving = false end
	mover:SetShown(moving)
end

function AlertStack.Moving() return moving end

-- Where a row's icon square will stand on the screen, in UIParent units: left, bottom, size (its target slot, not the
-- place a slide has reached). nil when the row is not laid out.
function AlertStack.SquareRect(key)
	local row = rows[key]
	if not (holder and row and row.slotIndex and row:IsShown()) then return nil end
	local left, right, bottom, top = holder:GetLeft(), holder:GetRight(), holder:GetBottom(), holder:GetTop()
	if not (type(left) == "number" and type(right) == "number" and type(bottom) == "number" and type(top) == "number")
		or issecret(left) then return nil end
	local width = row:GetWidth()
	if issecret(width) or type(width) ~= "number" then width = right - left end
	-- The row hangs from the holder's anchor point: its left edge is the anchor less the alignment's share of its width.
	local share = ALIGNS[Align()]
	local rowLeft = left + (right - left) * share - width * share
	local y = SlotY(row.slotIndex)
	local centre = grow == "down" and (top + y - ROW / 2) or (bottom + y + ROW / 2)
	local size = ICON + 2
	local ratio = (holder:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
	return rowLeft * ratio, (centre - size / 2) * ratio, size * ratio
end

-- Protected frames placed by the stack (frame -> { key, point, relPoint, dx, dy } or { key } to cover the square), set
-- again whenever the stack lays out or moves, out of combat.
local placed = setmetatable({}, { __mode = "k" })
local RELATIVE = { LEFT = { 0, 0.5 }, RIGHT = { 1, 0.5 }, CENTER = { 0.5, 0.5 }, TOP = { 0.5, 1 }, BOTTOM = { 0.5, 0 },
	TOPLEFT = { 0, 1 }, TOPRIGHT = { 1, 1 }, BOTTOMLEFT = { 0, 0 }, BOTTOMRIGHT = { 1, 0 } }
local function Apply(frame, spec)
	if InCombatLockdown() then return false end
	local l, b, size = AlertStack.SquareRect(spec.key)
	if not l then return false end
	frame:ClearAllPoints()
	if spec.cover then
		frame:SetSize(size, size)
		frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l, b)
	else
		local rel = RELATIVE[spec.relPoint] or RELATIVE.CENTER
		frame:SetPoint(spec.point, UIParent, "BOTTOMLEFT", l + rel[1] * size + (spec.dx or 0), b + rel[2] * size + (spec.dy or 0))
	end
	return true
end
-- Over the row's icon (a secure button the size of the icon). False when it could not be placed (combat, no row).
function AlertStack.Cover(frame, key)
	placed[frame] = { key = key, cover = true }
	return Apply(frame, placed[frame])
end
-- frame's point at the icon's relPoint plus dx, dy (the consumables' flyout: RIGHT at the icon's LEFT, -4).
function AlertStack.Beside(frame, key, point, relPoint, dx, dy)
	placed[frame] = { key = key, point = point, relPoint = relPoint, dx = dx, dy = dy }
	return Apply(frame, placed[frame])
end
function AlertStack.Release(frame) placed[frame] = nil end
function AlertStack.Reanchor()
	if InCombatLockdown() then return end
	for frame, spec in pairs(placed) do
		if frame:IsShown() then Apply(frame, spec) end
	end
end

-- Moving: at most n rows (a short preview from the anchor), nil for all of them.
function AlertStack.SetPreview(n)
	if preview == n then return end
	preview = n
	if holder then
		holder:SetClampedToScreen(n ~= nil)
		if n == nil then PlaceHolder() end -- whatever a clamp did while moving, back on the saved anchor
		Layout(false)
	end
end
AlertStack.Hidden = function() return hiddenCount end
function AlertStack.Row(key) return rows[key] end
function AlertStack.Holder() Build() return holder end
function AlertStack.Mover() return mover end

-- The keys on screen now, in stack order (not the ones fading out).
function AlertStack.Shown()
	local list = {}
	for _, key in ipairs(ORDER) do
		local row = rows[key]
		if row and row:IsShown() and not row.leaving then list[#list + 1] = key end
	end
	return list
end

-- Where a row sits, for the harness and the self-test: its slot and its offset from the stack's anchor.
function AlertStack.Slot(key)
	local row = rows[key]
	if not row or not row:IsShown() then return nil end
	return row.slotIndex, row.y
end

-- Told by Reminders.lua at PLAYER_REGEN_DISABLED before it changes rows, whatever order the two frames hear it in.
function AlertStack.SetCombat(on) combat = on and true or false end

--------------------------------------------------------------------------------
-- Sounds (Reminders: Camp running out; Combat > Helpers: debuff sounds)
-- Sound FILE ids, because C_UnitAuras.AddAuraSound takes a file (UnitAuraSoundInfo: soundFileID / soundFileName),
-- not a sound kit. The ids and their files as DeadlyBossMods lists them (references/thirdparty/DeadlyBossMods,
-- DBM-GUI Announcements.lua and DBM-Core defaults); 567421 is iTellMessage (Modules/QoL/QoL.lua).
--------------------------------------------------------------------------------

local SOUNDS = {
	{ value = 567458, label = "Alarm clock" },      -- Sound\interface\AlarmClockWarning3.ogg
	{ value = 567397, label = "Raid warning" },     -- Sound\interface\RaidWarning.ogg
	{ value = 566558, label = "Bell toll" },        -- Sound\Doodad\BellTollNightElf.ogg
	{ value = 569200, label = "PvP flag taken" },   -- Sound\Spells\PVPFlagTaken.ogg
	{ value = 567421, label = "Whisper (the game's own)" },
	{ value = "Interface\\AddOns\\SpookieUI\\Media\\Sounds\\Whisper.ogg", label = "Whisper (soft)" },
}

-- withNone: a "None" first (the camp's sound may be off on its own).
function AlertStack.SoundChoices(withNone)
	local list = {}
	if withNone then list[1] = { value = 0, label = "None" } end
	for _, sound in ipairs(SOUNDS) do list[#list + 1] = sound end
	local media = LibStub and LibStub("LibSharedMedia-3.0", true)
	if media then
		local names = media:List("sound")
		table.sort(names)
		for _, name in ipairs(names) do
			local file = media:Fetch("sound", name, true)
			if (type(file) == "string" and file ~= "") or (type(file) == "number" and file > 1) then list[#list + 1] = { value = file, label = name } end
		end
	end
	return list
end

function AlertStack.PlaySound(value)
	if value == nil or value == 0 or value == false then return end
	pcall(PlaySoundFile, value, "Master")
end

-- Combat: nothing slides from the moment it starts (PLAYER_REGEN_DISABLED comes before the lockdown); the mover
-- closes. The rows themselves are told by Reminders.lua, which hides what does not matter in combat. Listened to from
-- the moment the stack is built (Build; plan 2026-10-12 Task 29: an Off login builds and registers nothing).
local events = CreateFrame("Frame")
function AlertStack.Listen()
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
end
if holder then AlertStack.Listen() end
events:SetScript("OnEvent", Guard(function(_, event)
	combat = event == "PLAYER_REGEN_DISABLED"
	if combat then
		AlertStack.SetMoving(false)
		HideAllBoxes() -- the "Hide for now" boxes fade out with the fight's start (the pointer must come back for one)
		if holder then
			for _, row in pairs(rows) do
				Motion.Stop(row, "fade")
				Motion.Stop(row, "slide")
			end
			Layout(false)
		end
	end
end))
