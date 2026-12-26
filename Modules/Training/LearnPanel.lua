-- Training, wave 3 (docs/mockups/wave3.html, views "Learn panel" and "Panel states"): the learn panel beside the class
-- trainer's window (ClassTrainerFrame, Blizzard_TrainerUI; Camelot uses the Mainline frame with categories).
--   * Blizzard's language: ButtonFrameTemplate without portrait or close button (260 x 424, 18 right of the trainer),
--     the trainer's own row plates, highlight and yellow selection (Interface\ClassTrainerFrame\TrainerTextures), its
--     category headers (Professions-recipe-header-*), MagicButtonTemplate buttons, GameTooltip.
--   * Rows: On your bars (ranks of spells on your action bars), New spells, Not on your bars; cheapest first in each.
--     Ticked once per visit, in that order, as far as your money goes; a click ticks or unticks. Costs that do not fit
--     are red.
--   * Learn next: ONE press buys ONE spell, through the trainer's own path - the client's selection
--     (SelectTrainerService; never ClassTrainer_SetSelection, which would taint Blizzard's Train button) and
--     BuyTrainerService of that index, called from the button's OnClick (a hardware event), never from a timer. Our yellow selection marks the row the next press buys and slides to the
--     next ticked row (140 ms) when the trainer confirms (TRAINER_UPDATE); the row's check turns into a learned tick
--     (120 ms). Until the first press Blizzard's list keeps its own selection - two yellow rows, decided acceptable.
--   * "Learn all": only when /spookie trainprobe direct stored that a call outside a press works (db.trainVerdict.direct
--     = "works"); the button then buys every ticked row in its one click.
--   * Space presses Learn next while the panel is shown (SetOverrideBindingClick, the pattern of
--     Modules/AuctionHouse/Deals.lua; cleared on hide and when combat starts). Any key: the CLICK binding in Bindings.xml.
--   * Update bars (Bars.lua) with its count and tooltip. The bars are written only from a press and the interface
--     reloads right after (Bars.ApplyAndReload: writing slots from addon code taints Blizzard's bars until a reload).
--     After learning: once the press that learned the last ticked row is through and the spellbook has the new rank
--     (SPELLS_CHANGED / LEARNED_SPELL_IN_SKILL_LINE after the trainer's word, 0.3 s at the latest), Learn next turns
--     into Update bars - one more press (Space) updates them.
--   * States: all learned, not enough money, in combat (both buttons off), nothing new (the next training named).
-- Nothing is registered while the module or its Learn panel option is off.

local _, ns = ...
local Guard = ns.Guard("training")
local issecretvalue = issecretvalue or function() return false end
local Ranks, Bars = ns.TrainingRanks, ns.TrainingBars

local Panel = {}
ns.TrainingPanel = Panel

local PW, PH, ROWW, ROWH, HEADH = 260, 424, 242, 34, 26
local LIST_H = 338 - 20 - 6 -- the inset less the footer band and its gaps
local SLIDE, CHECK = 0.14, 0.12
local TEX = "Interface\\ClassTrainerFrame\\TrainerTextures"
local COORD = {
	plate = { 0.00195313, 0.57421875, 0.65820313, 0.75000000 },
	highlight = { 0.00195313, 0.57421875, 0.75390625, 0.84570313 },
	selected = { 0.00195313, 0.57421875, 0.84960938, 0.94140625 },
	bg = { 0.00195313, 0.58593750, 0.00195313, 0.65429688 },
}
local GROUPS = { { key = "bars", title = "On your bars" }, { key = "new", title = "New spells" }, { key = "other", title = "Not on your bars" } }
local LEARN_NAME = "SpookieUITrainingLearnNext"
Panel.LEARN_NAME = LEARN_NAME
_G["BINDING_NAME_CLICK " .. LEARN_NAME .. ":LeftButton"] = "Learn next (class trainer)"

local db
local frame -- the panel
local rows = {} -- this visit's rows, in display order
local preview = false
local inFlight -- { id, at, direct } a purchase sent, not confirmed yet
local reason -- a short footer line after a press that could not buy (nil: the state decides)
local spent, learnedCount = 0, 0
local lastLearnFromPress = false
local updateNext = false -- After learning: everything ticked is learned, Learn next now reads Update bars
-- After learning runs once the spellbook has the new rank: on the next SPELLS_CHANGED / LEARNED_SPELL_IN_SKILL_LINE
-- after the trainer's word, or AFTER_WAIT later at the latest - never inside TRAINER_UPDATE itself.
local afterPending, afterToken = false, 0
local AFTER_WAIT = 0.3
local WAIT = 3 -- seconds a purchase waits for the trainer's word; a second press is ignored for exactly this long

local Plain = ns.Plain

local function Coin(amount) return C_CurrencyInfo.GetCoinTextureString(amount or 0) end

local function PlayerMoney()
	if preview then return Panel.previewMoney or 0 end
	return Plain(GetMoney(), "number") or 0
end

-- PLAYER_REGEN_DISABLED fires before the lockdown starts: from that event on the panel counts as in combat (fighting)
-- until PLAYER_REGEN_ENABLED.
local fighting = false
local function InCombat() return fighting or (InCombatLockdown() and true or false) end

local function Verdict()
	if not db then return {} end
	db.trainVerdict = type(db.trainVerdict) == "table" and db.trainVerdict or {}
	return db.trainVerdict
end
Panel.Verdict = Verdict

-- Read only (Test mode's preview draws the panel: a read lays no empty record; only a stored verdict makes it).
local function LearnAll()
	local verdict = db and db.trainVerdict
	return type(verdict) == "table" and verdict.direct == "works"
end

--------------------------------------------------------------------------------
-- The model (plain tables; the harness drives these directly)
--------------------------------------------------------------------------------

local function ByCost(a, b)
	if a.cost ~= b.cost then return a.cost < b.cost end
	return (a.name or "") < (b.name or "")
end

-- services: { id, name, icon, cost, rank, fromRank, lowerID, onBars }. Returns the rows in display order.
function Panel.Order(services)
	local out = {}
	for _, group in ipairs(GROUPS) do
		local list = {}
		for _, s in ipairs(services) do
			local key = not s.fromRank and "new" or (s.onBars and "bars" or "other")
			if key == group.key then list[#list + 1] = s end
		end
		table.sort(list, ByCost)
		for _, s in ipairs(list) do
			s.group = group.key
			out[#out + 1] = s
		end
	end
	return out
end

-- Ticks rows in order while the money lasts (once per visit). Learned rows are left alone.
function Panel.Tick(list, money)
	local running = 0
	for _, row in ipairs(list) do
		if not row.learned then
			row.ticked = running + (row.cost or 0) <= money
			if row.ticked then running = running + (row.cost or 0) end
		end
	end
end

function Panel.Next(list)
	for _, row in ipairs(list) do
		if row.ticked and not row.learned then return row end
	end
end

-- Total of the ticked rows still to learn, and their number.
function Panel.Total(list)
	local total, n = 0, 0
	for _, row in ipairs(list) do
		if row.ticked and not row.learned then total, n = total + (row.cost or 0), n + 1 end
	end
	return total, n
end

-- A cost is red when its row is not ticked and does not fit in what the ticked rows leave.
function Panel.Red(list, row, money)
	if row.learned or row.ticked then return row.ticked and (row.cost or 0) > money end
	local total = Panel.Total(list)
	return (row.cost or 0) > money - total
end

--------------------------------------------------------------------------------
-- Reading the trainer
--------------------------------------------------------------------------------

local function IsClassTrainer()
	if IsTradeskillTrainer and IsTradeskillTrainer() then return false end
	local kind = C_Trainer and C_Trainer.GetTrainerType and C_Trainer.GetTrainerType()
	local general = Enum and Enum.TrainerType and Enum.TrainerType.General or 0
	return kind == nil or kind == general
end

-- Every service: { index, id, kind = "available" | "used" | "unavailable", name, icon, cost, rank }.
local function ReadServices()
	local out = {}
	local count = Plain(GetNumTrainerServices and GetNumTrainerServices(), "number") or 0
	for index = 1, count do
		local name, kind, icon, _, sub = GetTrainerServiceInfo(index)
		local data = C_TooltipInfo and C_TooltipInfo.GetTrainerService and C_TooltipInfo.GetTrainerService(index)
		local id = data and Plain(data.id, "number")
		local cost = Plain(GetTrainerServiceCost(index), "number")
		kind = Plain(kind, "string")
		if id and kind then
			out[#out + 1] = { index = index, id = id, kind = kind, name = Plain(name, "string") or Ranks.Name(id), icon = icon, cost = cost or 0, rank = Ranks.RankText(sub) or Ranks.Rank(id) }
		end
	end
	return out
end

local function Describe(service, byName)
	local lower, lowerRank = Ranks.KnownLower(service.id)
	if not lower and service.rank then
		local best = Ranks.BestKnown(service.name)
		if best and best.rank and best.rank < service.rank then lower, lowerRank = best.id, best.rank end
	end
	return {
		id = service.id, name = service.name, icon = service.icon, cost = service.cost, rank = service.rank,
		fromRank = lowerRank, lowerID = lower, onBars = byName[service.name] ~= nil,
	}
end

-- id -> index of every service still offered (read once per press).
local function OfferedIndex()
	local map = {}
	for _, service in ipairs(ReadServices()) do
		if service.kind == "available" and not map[service.id] then map[service.id] = service.index end
	end
	return map
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local function SetCoords(texture, key)
	local c = COORD[key]
	texture:SetTexture(TEX)
	texture:SetTexCoord(c[1], c[2], c[3], c[4])
end

local function HideTip(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end

local Refresh, Layout

local function RowTooltip(row)
	local r = row.data
	if not r then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if r.id and not preview then GameTooltip:SetSpellByID(r.id) else GameTooltip:SetText(r.name, 1, 1, 1) end
	local white, green, gold = HIGHLIGHT_FONT_COLOR, GREEN_FONT_COLOR, NORMAL_FONT_COLOR
	GameTooltip:AddLine(" ")
	if r.fromRank then
		local gain = Panel.GainText(r)
		GameTooltip:AddLine(("Replaces your Rank %d%s"):format(r.fromRank, gain and (": " .. green:WrapTextInColorCode(gain)) or ""), white.r, white.g, white.b)
	else
		GameTooltip:AddLine("New to you", white.r, white.g, white.b)
	end
	if r.slots and r.slots[1] then
		GameTooltip:AddDoubleLine("On your bars", Bars.Label(r.slots[1]), white.r, white.g, white.b, white.r, white.g, white.b)
	end
	if not r.learned then
		local red = (r.cost or 0) > PlayerMoney()
		GameTooltip:AddDoubleLine("Cost", Coin(r.cost), white.r, white.g, white.b, 1, red and 0.13 or 1, red and 0.13 or 1)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(r.ticked and "<Click to untick>" or "<Click to tick>", green.r, green.g, green.b)
	else
		GameTooltip:AddLine("Learned", gold.r, gold.g, gold.b)
	end
	GameTooltip:Show()
end

function Panel.GainText(r)
	if not (r.lowerID and r.id) or (db and db.gains == false) then return r.previewGain end
	return Ranks.Gain(r.id, r.lowerID) or r.previewGain
end

local function Toggle(row)
	local r = row.data
	if not r or r.learned or InCombat() then return end
	r.ticked = not r.ticked
	PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
	local mark = row.check.mark
	if ns.Motion and not ns.Motion.reduced then
		local on = r.ticked
		local check = row.check
		check.animating = true
		ns.Motion.Run(mark, "tick", CHECK, 0, function(p) mark:SetAlpha(on and p or 1 - p) end, function()
			check.animating = nil
			mark:SetAlpha(on and 1 or 0)
		end)
	end
	reason = nil
	Refresh(true)
	if GameTooltip:IsOwned(row) then RowTooltip(row) end
end

local function CreateRow(list)
	local row = CreateFrame("Button", nil, list)
	row:SetSize(ROWW, ROWH)
	row:RegisterForClicks("LeftButtonUp")
	row.plate = row:CreateTexture(nil, "BACKGROUND")
	row.plate:SetAllPoints()
	SetCoords(row.plate, "plate")
	local hl = row:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	SetCoords(hl, "highlight")
	hl:SetBlendMode("ADD")
	row.check = CreateFrame("Button", nil, row)
	row.check:SetSize(20, 20)
	row.check:SetPoint("TOPLEFT", 5, -7)
	row.check.box = row.check:CreateTexture(nil, "ARTWORK")
	row.check.box:SetAllPoints()
	row.check.box:SetAtlas("checkbox-minimal")
	row.check.mark = row.check:CreateTexture(nil, "OVERLAY")
	row.check.mark:SetAllPoints()
	row.check.mark:SetAtlas("checkmark-minimal")
	row.check:SetScript("OnClick", Guard(function() Toggle(row) end))
	row.done = row:CreateTexture(nil, "ARTWORK")
	row.done:SetSize(16, 16)
	row.done:SetPoint("TOPLEFT", 7, -9)
	row.done:SetAtlas("common-icon-checkmark")
	row.iconEdge = row:CreateTexture(nil, "ARTWORK")
	row.iconEdge:SetColorTexture(0, 0, 0, 1)
	row.iconEdge:SetSize(26, 26)
	row.iconEdge:SetPoint("TOPLEFT", 29, -4)
	row.icon = row:CreateTexture(nil, "ARTWORK", nil, 1)
	row.icon:SetSize(24, 24)
	row.icon:SetPoint("TOPLEFT", 30, -5)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.name:SetPoint("TOPLEFT", 60, -4)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	-- the cost on the name's line, so the rank line has the whole width (the user 2026-12-18: "..." was cut beside its cost)
	row.cost = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.cost:SetPoint("TOPRIGHT", -6, -5)
	row.cost:SetJustifyH("RIGHT")
	row.name:SetPoint("RIGHT", row.cost, "LEFT", -6, 0)
	row.line2 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.line2:SetPoint("TOPLEFT", 60, -19)
	row.line2:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row.line2:SetJustifyH("LEFT")
	row.line2:SetWordWrap(false)
	row:SetScript("OnClick", Guard(function(self) Toggle(self) end))
	row:SetScript("OnEnter", Guard(RowTooltip))
	row:SetScript("OnLeave", HideTip)
	row:SetScript("OnHide", HideTip)
	return row
end

local function CreateHeader(list)
	local head = CreateFrame("Frame", nil, list)
	head:SetSize(ROWW, HEADH)
	local left = head:CreateTexture(nil, "BACKGROUND")
	left:SetAtlas("Professions-recipe-header-left", true)
	left:SetPoint("LEFT", 0, 0)
	local right = head:CreateTexture(nil, "BACKGROUND")
	right:SetAtlas("Professions-recipe-header-right", true)
	right:SetPoint("RIGHT", 0, 0)
	local middle = head:CreateTexture(nil, "BACKGROUND")
	middle:SetAtlas("Professions-recipe-header-middle")
	middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
	middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
	head.label = head:CreateFontString(nil, "OVERLAY", "GameFontNormal_NoShadow")
	head.label:SetPoint("LEFT", 10, 0)
	return head
end

-- A redraw re-uses the items in order (Begin, Acquire..., Finish): an item still in use is never hidden in between,
-- so its tooltip and a running tick animation survive a refresh; only the items left over are hidden.
local function Pool(create)
	local pool = { used = 0 }
	function pool.Begin() pool.used = 0 end
	function pool.Acquire(parent)
		pool.used = pool.used + 1
		local item = pool[pool.used]
		if not item then item = create(parent) pool[pool.used] = item end
		if not item:IsShown() then item:Show() end
		return item
	end
	function pool.Finish()
		for i = pool.used + 1, #pool do
			local item = pool[i]
			item:Hide()
			item.data = nil
			if item.check then item.check.animating = nil end
		end
	end
	function pool.Release()
		pool.Begin()
		pool.Finish()
	end
	return pool
end

local function HeaderLine(parent, y)
	local line = {}
	line.left = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	line.left:SetPoint("TOPLEFT", 12, -y)
	line.right = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	line.right:SetPoint("TOPRIGHT", -14, -y)
	line.right:SetJustifyH("RIGHT")
	return line
end

local function Build()
	if frame then return frame end
	frame = CreateFrame("Frame", "SpookieUITrainingPanel", UIParent, "ButtonFrameTemplate")
	frame:SetSize(PW, PH)
	frame:SetToplevel(true)
	frame:EnableMouse(true)
	frame:Hide()
	if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, frame) end
	if type(frame.CloseButton) == "table" then frame.CloseButton:Hide() end
	if type(frame.SetTitle) == "function" then frame:SetTitle("Learn all")
	elseif type(frame.TitleContainer) == "table" and frame.TitleContainer.TitleText then frame.TitleContainer.TitleText:SetText("Learn all") end

	frame.head1 = HeaderLine(frame, 28)
	frame.head2 = HeaderLine(frame, 43)

	-- Our content sits over the template's inset (useParentLevel: it keeps the panel's level), counted from the panel.
	local content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -60)
	content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 26)
	content:SetFrameLevel(frame:GetFrameLevel() + 2)
	frame.content = content
	local bg = content:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", 2, -2)
	bg:SetPoint("BOTTOMRIGHT", -2, 2)
	SetCoords(bg, "bg")

	local scroll = CreateFrame("ScrollFrame", nil, content)
	scroll:SetPoint("TOPLEFT", 4, -3)
	scroll:SetSize(ROWW, LIST_H)
	scroll:EnableMouseWheel(true)
	local list = CreateFrame("Frame", nil, scroll)
	list:SetSize(ROWW, LIST_H)
	scroll:SetScrollChild(list)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local max = math.max(0, list:GetHeight() - LIST_H)
		self:SetVerticalScroll(math.max(0, math.min(max, self:GetVerticalScroll() - delta * ROWH)))
	end)
	frame.scroll, frame.list = scroll, list
	-- Levels (2026-10-07 self-test: the first row at level 6 lay under ButtonFrameTemplate's NineSlice at 500, whose left
	-- edge spans the corners' width): the border just above the content's own painting, the list above the border, all
	-- counted from the content's level on every show (rulebook: frame levels, never trust a level set once).
	function frame.Layer()
		local base = content:GetFrameLevel()
		if type(frame.NineSlice) == "table" and frame.NineSlice.SetFrameLevel then frame.NineSlice:SetFrameLevel(base + 1) end
		scroll:SetFrameLevel(base + 2)
		list:SetFrameLevel(base + 3)
		if frame.marker then frame.marker:SetFrameLevel(base + 8) end
	end
	frame.rows = Pool(function() return CreateRow(list) end)
	frame.heads = Pool(function() return CreateHeader(list) end)

	-- The yellow selection: the trainer's own (ADD), over the row the next press buys.
	-- A frame of its own above the rows (rows are child frames of the list: a texture of the list would sit under them).
	local marker = CreateFrame("Frame", nil, list)
	marker:SetSize(ROWW, ROWH)
	marker:SetFrameLevel(list:GetFrameLevel() + 5)
	marker:EnableMouse(false)
	marker.texture = marker:CreateTexture(nil, "OVERLAY")
	marker.texture:SetAllPoints()
	SetCoords(marker.texture, "selected")
	marker.texture:SetBlendMode("ADD")
	marker:Hide()
	frame.marker = marker

	-- Nothing new: two centred lines.
	frame.empty1 = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.empty1:SetPoint("TOP", 0, -120)
	frame.empty1:SetWidth(PW - 30)
	frame.empty2 = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	frame.empty2:SetPoint("TOP", frame.empty1, "BOTTOM", 0, -8)
	frame.empty2:SetWidth(PW - 30)

	-- The footer band inside the inset: the hint or the reason.
	local band = CreateFrame("Frame", nil, content)
	band:SetPoint("BOTTOMLEFT", 3, 3)
	band:SetPoint("BOTTOMRIGHT", -3, 3)
	band:SetHeight(20)
	local shade = band:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.25)
	local rule = band:CreateTexture(nil, "BORDER")
	rule:SetPoint("TOPLEFT")
	rule:SetPoint("TOPRIGHT")
	rule:SetHeight(1)
	rule:SetColorTexture(0, 0, 0, 0.6)
	band.text = band:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	band.text:SetPoint("LEFT", 6, 0)
	band.text:SetPoint("RIGHT", -6, 0)
	band.text:SetJustifyH("LEFT")
	band.text:SetWordWrap(false)
	frame.footer = band

	local update = CreateFrame("Button", nil, frame, "MagicButtonTemplate")
	update:SetSize(118, 22)
	update:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 4, 4)
	update:SetMotionScriptsWhileDisabled(true)
	update:SetScript("OnEnter", Guard(function(self) Bars.Tooltip(self, nil, "ANCHOR_TOP") end))
	update:SetScript("OnLeave", HideTip)
	update:SetScript("OnClick", Guard(function(self)
		if preview then return end
		local n, why = Bars.ApplyAndReload()
		if not n and why == "combat" then reason = { "In combat: the bars wait", "red" }
		elseif not n and why == "cursor" then reason = { "Put down what you hold, then click again", "red" } end
		Refresh()
		if GameTooltip:IsOwned(self) then Bars.Tooltip(self, nil, "ANCHOR_TOP") end
	end))
	frame.update = update

	local learn = CreateFrame("Button", LEARN_NAME, frame, "MagicButtonTemplate")
	learn:SetSize(104, 22)
	learn:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 4)
	learn:SetScript("OnClick", Guard(function() Panel.Press() end))
	frame.learn = learn

	frame:SetScript("OnShow", Guard(function() Panel.OnShow() end))
	frame:SetScript("OnHide", Guard(function() Panel.OnHide() end))
	return frame
end
Panel.Build = Build

local previewBeside -- Panel.Preview's opts.beside: the frame the preview stands beside (Test mode: the options window)

-- Beside a frame as the panel stands beside the trainer: 18 to its right, else to its left when the screen has no room
-- there, at its strata (over a window at a higher strata it would be hidden under it).
local function PlaceBeside(other)
	local right, scale = other:GetRight(), other:GetEffectiveScale()
	local screen = UIParent:GetRight()
	local fits = right and scale and screen
		and (right * scale + 18 * scale + PW * frame:GetEffectiveScale()) <= screen * UIParent:GetEffectiveScale()
	if fits then
		frame:SetPoint("TOPLEFT", other, "TOPRIGHT", 18, 0)
	else
		frame:SetPoint("TOPRIGHT", other, "TOPLEFT", -18, 0)
	end
	frame:SetFrameStrata(other:GetFrameStrata())
end

local function Place()
	frame:ClearAllPoints()
	if preview and previewBeside then
		PlaceBeside(previewBeside)
		return
	end
	local trainer = _G.ClassTrainerFrame
	if not preview and type(trainer) == "table" and trainer:IsShown() then
		frame:SetPoint("TOPLEFT", trainer, "TOPRIGHT", 18, 0)
		frame:SetFrameStrata(trainer:GetFrameStrata())
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 200, 0)
		frame:SetFrameStrata("HIGH")
	end
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function MarkerTo(y, animate)
	local marker = frame.marker
	local from = marker.y
	marker.y = y
	if not y then
		if marker:IsShown() and animate and ns.Motion then
			ns.Motion.Run(marker, "fade", SLIDE, 0, function(p) marker:SetAlpha(1 - p) end, function() marker:Hide() end, function(t) return t * t * t end)
		else
			marker:Hide()
		end
		return
	end
	if ns.Motion then ns.Motion.Stop(marker, "fade") end
	marker:SetAlpha(1)
	local wasShown = marker:IsShown()
	marker:Show()
	if animate and wasShown and from and from ~= y and ns.Motion then
		ns.Motion.Run(marker, "slide", SLIDE, 0, function(p)
			marker:ClearAllPoints()
			marker:SetPoint("TOPLEFT", frame.list, "TOPLEFT", 0, -(from + (y - from) * p))
		end)
	else
		if ns.Motion then ns.Motion.Stop(marker, "slide") end
		marker:ClearAllPoints()
		marker:SetPoint("TOPLEFT", frame.list, "TOPLEFT", 0, -y)
	end
	-- Keep the row the next press buys in sight.
	local scroll = frame.scroll
	local top = scroll:GetVerticalScroll()
	if y < top then scroll:SetVerticalScroll(y) elseif y + ROWH > top + LIST_H then scroll:SetVerticalScroll(y + ROWH - LIST_H) end
end

local function DrawRow(row, r, money)
	row.data = r
	row.icon:SetTexture(r.icon or 134400)
	row.icon:SetDesaturated(r.learned and true or false)
	if r.learned then row.icon:SetVertexColor(0.8, 0.8, 0.8)
	elseif not r.ticked then row.icon:SetVertexColor(0.85, 0.85, 0.85)
	else row.icon:SetVertexColor(1, 1, 1) end
	row.name:SetText(r.name or "")
	local grey, red = GRAY_FONT_COLOR, RED_FONT_COLOR
	if r.learned then row.name:SetTextColor(grey.r, grey.g, grey.b) else row.name:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b) end
	local line
	if r.fromRank and r.rank then
		local gain = Panel.GainText(r)
		line = ("Rank %d \226\128\186 %d"):format(r.fromRank, r.rank)
		if gain then line = line .. "  " .. (r.learned and gain or GREEN_FONT_COLOR:WrapTextInColorCode(gain)) end
		if r.learned then line = grey:WrapTextInColorCode(line) end
	else
		line = grey:WrapTextInColorCode("New")
	end
	row.line2:SetText(line)
	row.check:SetShown(not r.learned)
	row.check:EnableMouse(not InCombat())
	if not row.check.animating then row.check.mark:SetAlpha(r.ticked and 1 or 0) end
	row.done:SetShown(r.learned and true or false)
	if r.learned then
		row.cost:SetText("Learned")
		row.cost:SetTextColor(grey.r, grey.g, grey.b)
	else
		row.cost:SetText(Coin(r.cost))
		if Panel.Red(rows, r, money) then row.cost:SetTextColor(red.r, red.g, red.b) else row.cost:SetTextColor(1, 1, 1) end
	end
end

-- The next training when this trainer has nothing now: level, number of spells, their cost (the imported data).
function Panel.NextTraining()
	local wt = ns.WT
	if not (wt and wt.SpellsByLevel) then return nil end
	local level = Plain(UnitLevel("player"), "number") or 1
	local levels = {}
	for l in pairs(wt.SpellsByLevel) do if l > level then levels[#levels + 1] = l end end
	table.sort(levels)
	for _, l in ipairs(levels) do
		local n, cost = 0, 0
		for _, spell in ipairs(wt.SpellsByLevel[l]) do
			-- a quest-taught spell (What's Training 11.4.11 QuestSpells.lua) is not the trainer's
			local info = not spell.quest and wt.SpellInfo and wt:SpellInfo(spell.id)
			if info then
				local okPet, pet = pcall(wt.IsPetAbility, wt, spell.id)
				local okKnown, known = pcall(wt.isAbilityKnown, spell.id)
				if okPet and okKnown and not pet and not known then n, cost = n + 1, cost + (spell.cost or 0) end
			end
		end
		if n > 0 then return l, n, cost end
	end
end

function Layout()
	frame.rows.Begin()
	frame.heads.Begin()
	local money = PlayerMoney()
	local y, group = 3, nil
	for _, r in ipairs(rows) do
		if r.group ~= group then
			group = r.group
			local head = frame.heads.Acquire()
			for _, g in ipairs(GROUPS) do if g.key == group then head.label:SetText(g.title) end end
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", frame.list, "TOPLEFT", 0, -y)
			y = y + HEADH
		end
		local row = frame.rows.Acquire()
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", frame.list, "TOPLEFT", 0, -y)
		r.y = y
		DrawRow(row, r, money)
		y = y + ROWH
	end
	frame.rows.Finish()
	frame.heads.Finish()
	frame.list:SetHeight(math.max(LIST_H, y + 3))
end

local function UpdateCount()
	if preview then return Panel.previewUpdate or 0 end
	return Bars.Count()
end

function Refresh(animate)
	if not (frame and frame:IsShown()) then return end
	local money = PlayerMoney()
	local combat = InCombat()
	local nothing = #rows == 0
	local nextRow = Panel.Next(rows)
	local total, nTicked = Panel.Total(rows)
	-- Header
	if nothing then
		local level = Panel.NextTraining()
		frame.head1.left:SetText(level and "Next training" or "")
		frame.head1.right:SetText(level and ("Level %d"):format(level) or "")
		frame.head1.right:SetTextColor(1, 1, 1)
	elseif nTicked > 0 then
		frame.head1.left:SetText(("Cost of %d spell%s"):format(nTicked, nTicked == 1 and "" or "s"))
		frame.head1.right:SetText(Coin(total))
		if total > money then frame.head1.right:SetTextColor(RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b) else frame.head1.right:SetTextColor(1, 1, 1) end
	elseif learnedCount > 0 then
		frame.head1.left:SetText(("Spent on %d spell%s"):format(learnedCount, learnedCount == 1 and "" or "s"))
		frame.head1.right:SetText(Coin(spent))
		frame.head1.right:SetTextColor(1, 1, 1)
	else
		frame.head1.left:SetText("Nothing ticked")
		frame.head1.right:SetText("")
	end
	frame.head2.left:SetText("Your money")
	frame.head2.right:SetText(Coin(money))

	-- Body
	frame.scroll:SetShown(not nothing)
	frame.empty1:SetShown(nothing)
	frame.empty2:SetShown(nothing)
	if nothing then
		frame.empty1:SetText("Nothing new at this trainer.")
		local level, n, cost = Panel.NextTraining()
		frame.empty2:SetText(level and ("Level %d brings %d spell%s for %s."):format(level, n, n == 1 and "" or "s", Coin(cost)) or "")
		frame.rows.Release()
		frame.heads.Release()
		MarkerTo(nil, false)
	else
		Layout()
		if combat or not nextRow then MarkerTo(nil, animate) else MarkerTo(nextRow.y, animate) end
	end

	-- Footer
	local text, color = "", "grey"
	local updCount = UpdateCount()
	local mode = db and db.updateBars or "click"
	if combat then text, color = "In combat: learning waits", "red"
	elseif reason then text, color = reason[1], reason[2]
	elseif inFlight then text = "Learning " .. (inFlight.name or "") .. "..."
	elseif nothing then text = ""
	elseif not nextRow and learnedCount > 0 then
		text, color = ("Learned %d"):format(learnedCount), "gold"
		if mode ~= "off" and updCount > 0 then text = text .. " \194\183 Update bars next" end
	elseif not nextRow then
		local anyLeft = false
		for _, r in ipairs(rows) do if not r.learned and (r.cost or 0) <= money then anyLeft = true end end
		if anyLeft then text = "Tick a spell to learn it" else text, color = "Not enough money for any of these", "red" end
	elseif db and db.spaceKey ~= false and not preview then text = "Space learns the next one"
	elseif preview then text = "Space learns the next one"
	else text = LearnAll() and "Learn all buys every ticked spell" or "Learn next buys the next ticked spell" end
	frame.footer.text:SetText(text)
	local c = color == "red" and RED_FONT_COLOR or color == "gold" and NORMAL_FONT_COLOR or GRAY_FONT_COLOR
	frame.footer.text:SetTextColor(c.r, c.g, c.b)

	-- Buttons
	local offerUpdate = updateNext and not nextRow and updCount > 0 and mode == "after"
	frame.learn:SetText(offerUpdate and "Update bars" or (LearnAll() and "Learn all" or "Learn next"))
	frame.learn:SetEnabled(not combat and ((nextRow ~= nil and not nothing and not inFlight) or offerUpdate))
	frame.update:SetShown(mode ~= "off")
	frame.update:SetText(updCount > 0 and ("Update bars (%d)"):format(updCount) or "Update bars")
	frame.update:SetEnabled(not combat and updCount > 0)
end
Panel.Refresh = function(animate) Guard(Refresh)(animate) end

--------------------------------------------------------------------------------
-- A visit
--------------------------------------------------------------------------------

local function NewVisit()
	wipe(rows)
	spent, learnedCount, inFlight, reason = 0, 0, nil, nil
	lastLearnFromPress, updateNext = false, false
	afterToken = afterToken + 1
	afterPending = false
	Ranks.MarkStale()
	local _, byName = Bars.Scan()
	local services = {}
	for _, service in ipairs(ReadServices()) do
		if service.kind == "available" then
			local s = Describe(service, byName)
			s.slots = byName[service.name]
			services[#services + 1] = s
		end
	end
	for _, r in ipairs(Panel.Order(services)) do rows[#rows + 1] = r end
	Panel.Tick(rows, PlayerMoney())
end

-- After TRAINER_UPDATE: rows learned since, and services that appeared (unticked).
local function Sync()
	local available, used = {}, {}
	for _, service in ipairs(ReadServices()) do
		if service.kind == "available" then available[service.id] = service else used[service.id] = service.kind == "used" end
	end
	local newlyLearned = false
	for _, r in ipairs(rows) do
		if not r.learned and not available[r.id] and (used[r.id] or Ranks.Known(r.id)) then
			r.learned = true
			r.ticked = false
			spent, learnedCount = spent + (r.cost or 0), learnedCount + 1
			newlyLearned = true
			if inFlight and inFlight.id == r.id then
				Verdict()[inFlight.direct and "direct" or "press"] = "works"
				inFlight = nil
				lastLearnFromPress = true
			end
			if r.group == "new" and db and db.newSpells == "free" then Bars.NoteNew(r.id) end
			r.justLearned = true
		end
	end
	-- The book holds a new rank now (or will in a moment): the best known ranks are read again.
	if newlyLearned then Ranks.MarkStale() end
	return newlyLearned
end

local function AnimateLearned()
	for i = 1, frame.rows.used do
		local row = frame.rows[i]
		local r = row.data
		if r and r.justLearned then
			r.justLearned = nil
			if ns.Motion and not ns.Motion.reduced then
				row.done:SetAlpha(0)
				row.check:Show()
				row.check.animating = true
				ns.Motion.Run(row.done, "learned", CHECK, 0, function(p) row.done:SetAlpha(p) end)
				ns.Motion.Run(row.check, "learned", CHECK, 0, function(p) row.check:SetAlpha(1 - p) end, function()
					row.check:Hide()
					row.check:SetAlpha(1)
					row.check.animating = nil
				end, function(t) return t * t * t end)
			end
		end
	end
end

local function AfterLearning()
	if not (lastLearnFromPress and db and db.updateBars == "after") then return end
	if Panel.Next(rows) or InCombat() then return end
	lastLearnFromPress = false
	-- Not written here (no press: a reload needs one, and a write without it taints the bars): Learn next turns into
	-- Update bars, so the next press (Space) runs Bars.ApplyAndReload.
	updateNext = UpdateCount() > 0
end

-- The spellbook caught up with what was learned: After learning, then a redraw.
local function RunAfter()
	if not afterPending then return end
	afterPending = false
	afterToken = afterToken + 1
	if preview or not (frame and frame:IsShown()) then return end
	Ranks.MarkStale()
	AfterLearning()
	Refresh()
end

local function QueueAfter()
	afterPending = true
	afterToken = afterToken + 1
	local mine = afterToken
	C_Timer.After(AFTER_WAIT, function()
		if afterToken == mine then Guard(RunAfter)() end
	end)
end

-- The trainer's word on a purchase (or anything else that changed the list).
-- Never re-entered: a trainer call made while it runs (SelectTrainerService, a filter, a skill line) fires
-- TRAINER_UPDATE inside that call, and the update already running reads the list after it anyway.
local updating = false
function Panel.TrainerUpdated()
	if preview or not frame or updating then return end
	updating = true
	local ok, err = pcall(function()
		local learned = Sync()
		if learned then QueueAfter() end
		Refresh(true)
		if learned then AnimateLearned() end
	end)
	updating = false
	if not ok then error(err, 0) end
end

--------------------------------------------------------------------------------
-- The press
--------------------------------------------------------------------------------

Panel.pressLog = {} -- the last presses: { id, index, at, result } (/spookie trainprobe)

local function Log(entry)
	local log = Panel.pressLog
	log[#log + 1] = entry
	if #log > 5 then table.remove(log, 1) end
end

-- offered: id -> index (OfferedIndex), read once for the whole press.
local function Buy(r, offered)
	local index = offered[r.id]
	if not index then
		Log({ id = r.id, name = r.name, at = GetTime(), result = "not offered" })
		if Ranks.Known(r.id) then Panel.TrainerUpdated() end
		return false
	end
	if (r.cost or 0) > PlayerMoney() then
		reason = { "Not enough money for " .. (r.name or "this spell"), "red" }
		Log({ id = r.id, name = r.name, index = index, at = GetTime(), result = "money" })
		return false
	end
	-- The trainer's own path: the client's selection (SelectTrainerService, C) and the purchase of that same index.
	-- Never ClassTrainer_SetSelection: it writes ClassTrainerFrame.selectedService from our code, which taints
	-- Blizzard's Train button and its CONFIRM_PROFESSION path; Blizzard's TRAINER_UPDATE handler moves its own yellow row.
	if SelectTrainerService then pcall(SelectTrainerService, index) end
	BuyTrainerService(index)
	Log({ id = r.id, name = r.name, index = index, at = GetTime(), result = "sent" })
	return true
end

-- One press: Learn next buys the next ticked row; Learn all (when the probe found direct calls work) every one.
function Panel.Press()
	if preview then
		local r = Panel.Next(rows)
		if not r then return end
		r.learned, r.ticked, r.justLearned = true, false, true
		spent, learnedCount = spent + (r.cost or 0), learnedCount + 1
		Panel.previewMoney = (Panel.previewMoney or 0) - (r.cost or 0)
		Refresh(true)
		AnimateLearned()
		return
	end
	if InCombat() or not (frame and frame:IsShown()) then return end
	-- After learning: everything ticked is learned and Learn next reads Update bars.
	if updateNext and not Panel.Next(rows) and db and db.updateBars == "after" then
		updateNext = false
		local _, why = Bars.ApplyAndReload()
		if why == "cursor" then reason, updateNext = { "Put down what you hold, then press again", "red" }, true end
		Refresh()
		return
	end
	-- One press per spell: until the trainer confirms the last one (Sync), the game blocks it, or the WAIT timeout below
	-- frees it - the same window, nothing shorter.
	if inFlight then return end
	local r = Panel.Next(rows)
	if not r then return end
	reason = nil
	local offered = OfferedIndex()
	if LearnAll() then
		local money = PlayerMoney()
		for _, row in ipairs(rows) do
			if row.ticked and not row.learned and (row.cost or 0) <= money then
				if Buy(row, offered) then money = money - (row.cost or 0) end
			end
		end
		inFlight = { id = r.id, name = r.name, at = GetTime(), all = true }
	elseif Buy(r, offered) then
		inFlight = { id = r.id, name = r.name, at = GetTime() }
	end
	local sent = inFlight
	if sent then
		-- No word within WAIT seconds: the press is free again and the footer says so.
		C_Timer.After(WAIT, function()
			if inFlight ~= sent then return end
			inFlight = nil
			reason = { "No answer from the trainer: press again", "red" }
			Panel.Refresh()
		end)
	end
	Refresh()
end

--------------------------------------------------------------------------------
-- Showing, keys, events
--------------------------------------------------------------------------------

local function Bind(on)
	if not frame or InCombat() then return end
	ClearOverrideBindings(frame)
	if on and db and db.spaceKey ~= false and not preview then
		SetOverrideBindingClick(frame, true, "SPACE", LEARN_NAME, "LeftButton")
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, arg1, arg2)
	if event == "TRAINER_UPDATE" then
		Panel.TrainerUpdated()
	elseif event == "LEARNED_SPELL_IN_SKILL_LINE" or event == "SPELLS_CHANGED" then
		-- The book changed: a learn waiting for it runs After learning now (the one queued by an earlier word).
		local waiting = afterPending
		if event == "LEARNED_SPELL_IN_SKILL_LINE" then Panel.TrainerUpdated() end
		if waiting then RunAfter() end
	elseif event == "PLAYER_MONEY" then
		Refresh()
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- Fires before the lockdown: the event itself is the start of combat for the panel.
		fighting = true
		ClearOverrideBindings(frame) -- still allowed as combat starts
		Refresh()
	elseif event == "PLAYER_REGEN_ENABLED" then
		fighting = false
		Bind(true)
		Refresh()
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		local fn = Plain(arg2, "string") or ""
		if inFlight and fn:find("BuyTrainerService", 1, true) then
			Verdict()[inFlight.direct and "direct" or "press"] = "blocked"
			Log({ id = inFlight.id, at = GetTime(), result = "blocked: " .. event })
			inFlight = nil
			reason = { "The game blocked the purchase: use the trainer's Train button", "red" }
			Refresh()
		end
	end
end))
local EVENTS = { "TRAINER_UPDATE", "LEARNED_SPELL_IN_SKILL_LINE", "SPELLS_CHANGED", "PLAYER_MONEY", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }

function Panel.OnShow()
	if frame and frame.Layer then frame.Layer() end
	Place()
	-- The combat events were not watched while hidden: the lockdown alone says whether a fight is on.
	fighting = false
	for _, event in ipairs(EVENTS) do events:RegisterEvent(event) end
	Bind(true)
	Refresh()
end

function Panel.OnHide()
	events:UnregisterAllEvents()
	fighting = false
	afterToken = afterToken + 1
	afterPending = false
	if frame and not InCombatLockdown() then ClearOverrideBindings(frame) end
	if GameTooltip:IsOwned(frame.learn) or GameTooltip:IsOwned(frame.update) then GameTooltip:Hide() end
end

local trainerHooked = false

-- TRAINER_SHOW (next frame: Blizzard's window is up by then): a class trainer gets the panel.
function Panel.Open()
	if not (db and db.panel == true) then return end
	if not (_G.ClassTrainerFrame and _G.ClassTrainerFrame:IsShown()) or not IsClassTrainer() then
		if frame and not preview then frame:Hide() end
		return
	end
	preview = false
	Build()
	-- Walking away hides Blizzard's window through the interaction manager (Blizzard_TrainerUI_Bootstrap.lua), and
	-- TRAINER_CLOSED alone left the panel standing (2026-10-19 report): it leaves with the window.
	if not trainerHooked then
		trainerHooked = true
		_G.ClassTrainerFrame:HookScript("OnHide", Guard(function() Panel.Close() end))
	end
	NewVisit()
	if frame:IsShown() then Refresh() else frame:Show() end
end

function Panel.Close()
	if frame and not preview then frame:Hide() end
end

local watch = CreateFrame("Frame")
watch:SetScript("OnEvent", Guard(function(_, event)
	if event == "TRAINER_SHOW" then
		C_Timer.After(0, function() Guard(Panel.Open)() end)
		-- Blizzard's window may come up a moment later than the event: one more look.
		C_Timer.After(0.3, function() if not (frame and frame:IsShown()) then Guard(Panel.Open)() end end)
	else Panel.Close() end
end))

Ranks.OnTextLoaded(function() if frame and frame:IsShown() then Refresh() end end)
Bars.OnChange = function()
	if frame and frame:IsShown() then Refresh() end
	-- The Training tab's footer counts the slots too.
	if ns.TrainingTab and ns.TrainingTab.Redraw then ns.TrainingTab.Redraw() end
end

function Panel.SetActive(settings)
	db = settings
	watch:UnregisterAllEvents()
	local on = settings and settings.panel == true
	if on then
		watch:RegisterEvent("TRAINER_SHOW")
		watch:RegisterEvent("TRAINER_CLOSED")
		if _G.ClassTrainerFrame and _G.ClassTrainerFrame:IsShown() then Panel.Open() end
	elseif frame and not preview then
		frame:Hide()
	end
	if frame and frame:IsShown() then
		Bind(true)
		Refresh()
	end
end

-- /spookie trainprobe direct: does a purchase work outside a key press or click? Buys the next ticked row from a timer
-- (the one place that calls BuyTrainerService without a press, and only when typed) and stores the answer: "works"
-- turns Learn next into Learn all; "blocked" (ADDON_ACTION_BLOCKED / FORBIDDEN names it) or "no answer" keep one press
-- per spell.
function Panel.ProbeDirect(say)
	if not (frame and frame:IsShown()) or preview then say("open your class trainer first (the learn panel must be shown).") return end
	if InCombat() then say("not in combat.") return end
	local r = Panel.Next(rows)
	if not r then say("tick a spell you can afford first.") return end
	if inFlight then say("a purchase is still waiting for the trainer; try again in a moment.") return end
	say(("buying %s from a timer, without a key press..."):format(r.name or "?"))
	C_Timer.After(0, function()
		local index = OfferedIndex()[r.id]
		if not index then say("the trainer no longer offers it.") return end
		local sent = { id = r.id, name = r.name, at = GetTime(), direct = true }
		inFlight = sent
		local ok, err = pcall(BuyTrainerService, index)
		if not ok then
			inFlight = nil
			Verdict().direct = "error"
			say("BuyTrainerService raised an error: " .. tostring(err))
			Panel.Refresh()
			return
		end
		C_Timer.After(WAIT, function()
			if inFlight == sent then
				inFlight = nil
				Verdict().direct = "no answer"
			end
			local verdict = Verdict().direct
			say(("direct call: %s. %s"):format(tostring(verdict), verdict == "works"
				and "The button now reads Learn all and buys every ticked spell in one click."
				or "Learn next stays one press per spell."))
			Panel.Refresh()
		end)
	end)
end

function Panel.Watching() return watch:IsEventRegistered("TRAINER_SHOW") and true or false end
function Panel.Listening() return events:IsEventRegistered("TRAINER_UPDATE") and true or false end
function Panel.Frame() return frame end
function Panel.Rows() return rows end
function Panel.State() return { spent = spent, learned = learnedCount, reason = reason and reason[1] } end

--------------------------------------------------------------------------------
-- Preview (the self-test, docs/mockups/wave3.html's hunter at level 22 with 1g 8s): sample rows, no trainer
--------------------------------------------------------------------------------

local SAMPLE = {
	{ id = 14261, name = "Raptor Strike", icon = 132223, fromRank = 2, rank = 3, cost = 1800, onBars = true, previewGain = "+91% damage" },
	{ id = 13550, name = "Serpent Sting", icon = 132204, fromRank = 2, rank = 3, cost = 2000, onBars = true, previewGain = "+50% damage" },
	{ id = 14282, name = "Arcane Shot", icon = 132218, fromRank = 2, rank = 3, cost = 2200, onBars = true, previewGain = "+57% damage" },
	{ id = 5118, name = "Aspect of the Cheetah", icon = 132242, cost = 2200 },
	{ id = 781, name = "Disengage", icon = 132294, cost = 2200 },
	{ id = 3111, name = "Mend Pet", icon = 132179, fromRank = 1, rank = 2, cost = 2200, previewGain = "+90% healing" },
	{ id = 14274, name = "Distracting Shot", icon = 135736, fromRank = 1, rank = 2, cost = 2200, previewGain = "+28%" },
}
Panel.SAMPLE = SAMPLE

-- opts: { money = copper, combat = bool (shown as in combat: not used, the client decides), nothing = bool, beside = a
-- frame to stand beside (Test mode, Training.lua: the options window) }
function Panel.Preview(on, opts)
	opts = opts or {}
	Build()
	if not on then
		preview = false
		previewBeside = nil
		frame:Hide()
		wipe(rows)
		-- The trainer is still open behind the preview: its real panel comes back.
		local trainer = _G.ClassTrainerFrame
		if type(trainer) == "table" and trainer:IsShown() then Panel.Open() end
		return
	end
	preview = true
	previewBeside = opts.beside
	wipe(rows)
	spent, learnedCount, inFlight, reason = 0, 0, nil, nil
	updateNext = false
	Panel.previewMoney = opts.money or 10800
	Panel.previewUpdate = opts.update or 0
	if not opts.nothing then
		local list = {}
		for _, s in ipairs(SAMPLE) do
			local copy = {}
			for k, v in pairs(s) do copy[k] = v end
			list[#list + 1] = copy
		end
		for _, r in ipairs(Panel.Order(list)) do rows[#rows + 1] = r end
		Panel.Tick(rows, Panel.previewMoney)
	end
	if frame:IsShown() then Place() Refresh() else frame:Show() end
	return frame
end

function Panel.Previewing() return preview end
