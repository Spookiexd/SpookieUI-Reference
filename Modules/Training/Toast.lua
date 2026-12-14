-- Training, wave 3 (docs/mockups/wave3.html, view "Level-up toast"): when a level brings spells, a toast in the look
-- of Blizzard's new-recipe alert (NewRecipeLearnedAlertFrameTemplate: atlas recipetoast-bg, 312 x 89, the round icon,
-- Title / Name lines, the achievement glow) says how many spells you can learn now, what they cost and whether your
-- money covers them.
--   * Our own frame in SpookieUI's one toast area (UI/Toasts.lua, 0.97.6; by default where Blizzard's alert stack puts
--     its first alert, General > Toasts moves it): adding a subsystem to AlertFrame would write into Blizzard's tables
--     (rulebook: no writes into Blizzard tables), so the toast is not queued in Blizzard's system and can overlap a
--     Blizzard alert shown at the same moment. Before 0.97.6 it was anchored on top of AlertFrame itself.
--   * Blizzard's timings: fade in 0.2 s, the glow 0.2 in and 0.5 out, held 4.05 s, a 1.5 s fade out; the pointer over
--     it holds it, leaving lets it go after 1 s (AlertFrame_ResumeOutAnimation). Right-click: away at once.
--   * Click: the Training tab in the spellbook. The pin (only while the arrow is on: navigation.arrow, Map & guide): the arrow to the
--     nearest class trainer (Page.ClassTrainer, Data/POI.lua).
--   * Counted: everything learnable now (the imported data's Learn now list). No spells, no toast. Levelled in combat:
--     shown when the fight ends.
-- Nothing is registered while the module or its Level-up toast option is off.

local _, ns = ...
local Guard = ns.Guard("training")
local issecretvalue = issecretvalue or function() return false end

local Toast = {}
ns.TrainingToast = Toast

local HOLD, FADE_IN, FADE_OUT, RESUME = 4.05, 0.2, 1.5, 1
local ICON = "Interface\\Icons\\INV_Scroll_03"

local db
local frame
local pendingLevel -- a level reached in combat, shown when it ends
local run = 0 -- each show / hold / fade out: a newer one wins
local fadeIn = 0 -- the fade-in's own token: the hold that follows it must not cancel it (only a new show, the pointer or Hide)

local function Linear(t) return t end

local function Coin(amount) return C_CurrencyInfo.GetCoinTextureString(amount or 0) end

local function InCombat() return InCombatLockdown() and true or false end

-- Everything learnable now: count and cost (the imported data's Learn now list, ignored spells left out).
function Toast.Available()
	local wt = ns.WT
	if not wt then return 0, 0 end
	local n, cost = 0, 0
	for _, category in ipairs(wt.brokerSpellData or {}) do
		if category.key == wt.AVAILABLE_KEY then
			for _, spell in ipairs(category.spells or {}) do
				-- a quest-taught spell (What's Training 11.4.11 QuestSpells.lua) is not the trainer's
				if not spell.quest then n, cost = n + 1, cost + (spell.cost or 0) end
			end
		end
	end
	return n, cost
end

local function Page() return ns.TrainingPage end

local function TrainerPlace()
	local page = Page()
	return page and page.ClassTrainer and page.ClassTrainer() or nil
end

local function ArrowOn()
	local wt = ns.WT
	return wt and wt.arrowOn and wt.arrowOn() or false
end

local function PinTooltip(pin)
	local place = TrainerPlace()
	if not place then return end
	local white, grey, green = HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR, GREEN_FONT_COLOR
	GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
	GameTooltip:SetText(place.title or "Class trainer", white.r, white.g, white.b)
	if place.note then GameTooltip:AddLine(place.note, white.r, white.g, white.b) end
	local city = Page().PlaceCity and Page().PlaceCity(place)
	if city then GameTooltip:AddLine(city, white.r, white.g, white.b) end
	if frame.count and frame.count > 0 then
		GameTooltip:AddLine(("Teaches you %d spell%s"):format(frame.count, frame.count == 1 and "" or "s"), white.r, white.g, white.b, true)
	end
	GameTooltip:AddLine(" ")
	local tracked = Page().Tracked and Page().Tracked(place)
	GameTooltip:AddLine(tracked and "Click: stop guiding" or "Click: guide me", green.r, green.g, green.b)
	if not ArrowOn() then GameTooltip:AddLine("Turn on the arrow (Map & guide) to point it here.", grey.r, grey.g, grey.b, true) end
	GameTooltip:Show()
end

local function PaintPin()
	local place = TrainerPlace()
	local shown = place ~= nil and ArrowOn()
	frame.pin:SetShown(shown)
	if shown then
		local tracked = Page().Tracked and Page().Tracked(place)
		frame.pin.texture:SetAtlas(tracked and "Waypoint-MapPin-Tracked" or "Waypoint-MapPin-Untracked")
	end
end

local Hide
local sample = false -- a sample is up (Test mode's Toast.Sample, the move mode's): held, no fade out
local wanted = { test = false, move = false } -- who holds the sample up

local function FadeOut(delay)
	if sample then return end
	run = run + 1
	local mine = run
	C_Timer.After(delay, function()
		if run ~= mine or not frame:IsShown() then return end
		if ns.Motion then
			ns.Motion.Tween(FADE_OUT, 0, function(p) if run == mine then frame:SetAlpha(1 - p) end end, function()
				if run == mine then Hide() end
			end, Linear)
		else
			Hide()
		end
	end)
end

function Hide()
	run = run + 1
	fadeIn = fadeIn + 1
	if frame then
		frame:Hide()
		frame:SetAlpha(1)
		if GameTooltip:IsOwned(frame) or GameTooltip:IsOwned(frame.pin) then GameTooltip:Hide() end
	end
end
Toast.Hide = function() Hide() end

local function Build()
	if frame then return frame end
	frame = CreateFrame("Button", "SpookieUITrainingToast", UIParent)
	frame:SetSize(312, 89)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	frame:Hide()
	frame.icon = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
	frame.icon:SetSize(64, 64)
	frame.icon:SetPoint("LEFT", 18, 0)
	frame.icon:SetTexture(ICON)
	if frame.icon.SetMask then pcall(frame.icon.SetMask, frame.icon, "Interface\\CharacterFrame\\TempPortraitAlphaMask") end
	frame.bg = frame:CreateTexture(nil, "BACKGROUND")
	frame.bg:SetAtlas("recipetoast-bg", true)
	frame.bg:SetPoint("CENTER")
	frame.title = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	frame.title:SetPoint("TOP", 31, -15)
	frame.name = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	frame.name:SetPoint("TOPLEFT", 98, -31)
	frame.name:SetPoint("TOPRIGHT", -32, -31)
	frame.name:SetJustifyH("CENTER")
	frame.name:SetWordWrap(false)
	frame.line2 = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	frame.line2:SetPoint("TOPLEFT", 98, -49)
	frame.line2:SetPoint("TOPRIGHT", -32, -49)
	frame.line2:SetJustifyH("CENTER")
	frame.line2:SetWordWrap(false)
	frame.glow = frame:CreateTexture(nil, "OVERLAY")
	frame.glow:SetTexture("Interface\\AchievementFrame\\UI-Achievement-Alert-Glow")
	frame.glow:SetTexCoord(0, 0.78125, 0, 0.66796875)
	frame.glow:SetBlendMode("ADD")
	frame.glow:SetSize(400, 171)
	frame.glow:SetPoint("CENTER")
	frame.glow:SetAlpha(0)

	local pin = CreateFrame("Button", nil, frame)
	pin:SetSize(24, 24)
	pin:SetPoint("TOPRIGHT", -22, -38)
	pin.texture = pin:CreateTexture(nil, "ARTWORK")
	pin.texture:SetAllPoints()
	pin:SetScript("OnEnter", Guard(function(self)
		run = run + 1 -- held while the pointer is on it
		fadeIn = fadeIn + 1
		frame:SetAlpha(1)
		PinTooltip(self)
	end))
	pin:SetScript("OnLeave", function(self)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		if not frame:IsMouseOver() then FadeOut(RESUME) end
	end)
	pin:SetScript("OnClick", Guard(function(self)
		if sample then return end -- Test mode's sample points nothing (its pin takes no mouse either, Toast.Show)
		local place = TrainerPlace()
		if place and Page().PointAt then Page().PointAt(place) end
		PaintPin()
		if GameTooltip:IsOwned(self) then PinTooltip(self) end
	end))
	frame.pin = pin

	frame:SetScript("OnEnter", function()
		run = run + 1
		fadeIn = fadeIn + 1
		frame:SetAlpha(1)
	end)
	frame:SetScript("OnLeave", function()
		if not frame.pin:IsMouseOver() then FadeOut(RESUME) end
	end)
	frame:SetScript("OnClick", Guard(function(_, button)
		if button == "RightButton" or sample then Hide() return end -- Test mode's sample: a click only dismisses it
		Hide()
		if ns.TrainingTab and ns.TrainingTab.Open then ns.TrainingTab.Open() end
	end))
	-- The spellbook closed: the left click is the player's own on the Spellbook micro button, through our secure layer
	-- (Widgets.MicroLayer, 0.80.0; the pin's corner left free), then the Training page. Without the layer (in combat,
	-- the book open, Test mode's sample: it opens nothing) the click above runs.
	if ns.Widgets and ns.Widgets.MicroLayer then
		ns.Widgets.MicroLayer(frame, "spellbook", {
			inset = { 0, 50, 0, 0 },
			ready = function()
				if ns.Toasts and not ns.Toasts.LayerReady(frame) then return false end -- sliding in the toast area
				return not sample and not (PlayerSpellsFrame and PlayerSpellsFrame:IsShown())
			end,
			after = Guard(function()
				Hide()
				if ns.TrainingTab and ns.TrainingTab.Open then ns.TrainingTab.Open() end
			end),
			right = Guard(function() Hide() end),
		})
	end
	return frame
end

-- The one toast area places it (newest nearest its anchor); a fuller stack lets the oldest go first.
local function Place()
	ns.Toasts.Push(frame, { kind = "training", evict = function() Hide() end })
end

-- level, n spells, cost, money (copper; nil: the player's). opts (Toast.Sample): { sample = true, quiet = no sound }.
function Toast.Show(level, n, cost, money, opts)
	Build()
	sample = opts and opts.sample and true or false
	money = money or GetMoney()
	if issecretvalue(money) or type(money) ~= "number" then money = nil end
	frame.count = n
	frame.title:SetText(("Level %d"):format(level or UnitLevel("player") or 0))
	frame.name:SetText(("%d spell%s to learn, %s"):format(n, n == 1 and "" or "s", Coin(cost)))
	if money and money >= cost then
		frame.line2:SetText("Your money covers them")
		frame.line2:SetTextColor(GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b)
	elseif money then
		frame.line2:SetText(Coin(cost - money) .. " short")
		frame.line2:SetTextColor(RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b)
	else
		frame.line2:SetText("")
	end
	PaintPin()
	frame.pin:EnableMouse(not sample) -- the sample's pin is drawn but points nothing
	Place()
	fadeIn = fadeIn + 1
	local mine = fadeIn
	frame:SetAlpha(0)
	frame:Show()
	local kit = SOUNDKIT and SOUNDKIT.UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST
	if kit and not (opts and opts.quiet) then PlaySound(kit) end
	local Motion = ns.Motion
	if Motion then
		Motion.Tween(FADE_IN, 0, function(p) if fadeIn == mine then frame:SetAlpha(p) end end, nil, Linear)
		-- The glow: 0.2 s in, 0.5 s out (0.7 s, the peak at 2/7).
		Motion.Tween(0.7, 0, function(p)
			local a = p < 0.2857 and p / 0.2857 or (1 - p) / 0.7143
			frame.glow:SetAlpha(Motion.reduced and 0 or math.max(0, math.min(1, a)))
		end, nil, Linear)
	else
		frame:SetAlpha(1)
	end
	FadeOut(HOLD)
	return frame
end

-- The level-up itself: shown now, or when the fight ends.
function Toast.LevelUp(level)
	if not (db and db.toast ~= false) then return end
	if InCombat() then
		pendingLevel = level
		Toast.events:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	pendingLevel = nil
	local n, cost = Toast.Available()
	if n > 0 then Toast.Show(level, n, cost) end
end

local events = CreateFrame("Frame")
Toast.events = events
events:SetScript("OnEvent", Guard(function(self, event, level)
	if event == "PLAYER_LEVEL_UP" then
		level = (not issecretvalue(level) and tonumber(level)) or nil
		-- The imported data rebuilds on the same event; read it a moment later.
		C_Timer.After(1, function() Guard(Toast.LevelUp)(level) end)
	elseif event == "PLAYER_REGEN_ENABLED" then
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
		if pendingLevel then
			local wanted = pendingLevel
			C_Timer.After(0.5, function() Guard(Toast.LevelUp)(wanted) end)
		end
	end
end))

function Toast.SetActive(settings)
	db = settings
	events:UnregisterAllEvents()
	pendingLevel = nil
	if settings and settings.toast ~= false then
		events:RegisterEvent("PLAYER_LEVEL_UP")
	elseif frame then
		Hide()
	end
end

-- Stand-in Hunter spells for the sample toast: their count and cost.
local SAMPLE = {
	{ id = 14261, name = "Raptor Strike", cost = 1800 },
	{ id = 13550, name = "Serpent Sting", cost = 2000 },
	{ id = 14282, name = "Arcane Shot", cost = 2200 },
	{ id = 5118, name = "Aspect of the Cheetah", cost = 2200 },
	{ id = 781, name = "Disengage", cost = 2200 },
	{ id = 3111, name = "Mend Pet", cost = 2200 },
	{ id = 14274, name = "Distracting Shot", cost = 2200 },
}
Toast.SAMPLE = SAMPLE

-- Test mode (Training; menu v3, plan 2026-10-19 Task 13, Training.lua's test): the toast for this level with the sample
-- spells (SAMPLE: their count and cost) against your money, in its own place. It is held
-- while the test runs (no fade out). A click only takes it away: no spellbook (no secure layer is laid over it), and its
-- pin points nothing (Ruling 34). Its sound plays once a Test mode session. A real toast on screen is left as it is.
-- Sample(false) hides it while it is the sample.
-- who: "test" (default) or "move" (the toast area's sample stack, UI/Toasts.lua: always quiet).
function Toast.Sample(on, who)
	who = who == "move" and "move" or "test"
	wanted[who] = on and true or false
	if on then
		if frame and frame:IsShown() then return end -- a real toast or the other sample: left as it is
		local cost = 0
		for _, spell in ipairs(SAMPLE) do cost = cost + spell.cost end
		local quiet = who == "move" or (ns.Panel and ns.Panel.TestOnce and not ns.Panel.TestOnce("trainingToast"))
		Toast.Show(nil, #SAMPLE, cost, nil, { sample = true, quiet = quiet })
	elseif sample and not (wanted.test or wanted.move) then
		sample = false
		Hide()
	end
end
function Toast.SampleShown() return (sample and frame ~= nil and frame:IsShown()) and true or false end

function Toast.Frame() return frame end

-- The one toast area (UI/Toasts.lua): on while the Level-up toast option is; its move-mode sample is Test mode's.
if ns.Toasts then
	ns.Toasts.Kind("training", {
		label = "Level-up toast", order = 50,
		on = function() return db ~= nil and db.toast ~= false end,
		sample = function(on) Toast.Sample(on, "move") end,
	})
end
function Toast.Pending() return pendingLevel end
function Toast.Watching() return events:IsEventRegistered("PLAYER_LEVEL_UP") and true or false end
