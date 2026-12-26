-- Combat > Paladin seals (2026-12-17; mock-up docs/mockups/paladin-seal-v2, approved that day "...";
-- behaviour study docs/research/2026-12-16-paladin-seal-display.md; build notes docs/research/2026-12-17-paladin-seal-build.md):
-- a living arc of light beside your character for your seal's 30 s, the stored copies under its icon, the swing line,
-- and the next button - the one thing the best retribution rotation (forever-sim) presses now: Judgement before the
-- swap, the swap before the next swing, the swap back after that one hit, Hammer of Wrath right after a swing.
-- For paladins only (Alliance and Undead alike): others see the page greyed, as Hunter pets; it never starts for them.
-- On by default for paladins (new features ship on, the user 2026-12-09: Quality of life's setup too).
-- Off = free: nothing is built until it is on; off, no event is heard and nothing shows.
-- Parts: Model.lua (pure), Seal.lua (the state, its sources, the recorder), Display.lua (the frames).
local _, ns = ...

local MODULE_ID = "paladinSeal"
local S, D = ns.PaladinSeal, ns.PaladinSealDisplay

-- Quality of life's setup takes the module's qolDefaults (Core.lua stays untouched, as the dungeon window does).
if ns.QOL_MODULES then ns.QOL_MODULES[MODULE_ID] = true end

local db
local moving = false

S.onChange = function() D.Wake() end
S.onKeys = function() D.RefreshKeys() end

local function Refresh(settings)
	db = settings
	local on = settings.enabled ~= false
	D.Build(settings)
	S.SetEnabled(on, settings)
	D.Refresh(settings, on)
	if on and moving then D.Preview("swap", true) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Paladin seals",
	classOnly = "PALADIN",
	defaults = { enabled = true, side = "left", number = true, nextButton = true, holyShield = false, combatOnly = false, motion = true, size = 100, point = { 0, 6 } },
	neutral = { enabled = false },
	qolDefaults = { enabled = true },
	Active = function(settings) return settings.enabled ~= false end,
	-- the engine's aura slots are made in Start: never in combat
	secure = true,
	-- (the spells and keys are read first: the engine-drawn calls take their icon and key when they are made)
	Start = function(settings)
		db = settings
		S.ReadKnown()
		D.Build(settings)
		D.RefreshKeys()
	end,
	Refresh = Refresh,
})

local SIDES = { { value = "left", label = "Left" }, { value = "right", label = "Right" }, { value = "both", label = "Both" } }

ns.modules[MODULE_ID].page = {
	search = "paladin seal righteousness command fury judgement hammer of wrath holy shield unsealed wrath echo twist swap",
	titleButtons = {
		{ label = "Move", enabledIf = function(settings) return settings.enabled ~= false end, moveMode = true,
			tip = "Place the seal display; it shows a stand-in seal while you do.",
			onClick = function() if ns.MoveMode and ns.MoveMode.EnterFor then ns.MoveMode.EnterFor(MODULE_ID) end end },
	},
	sections = {
		{ title = "Seal display", rows = { { "side", "size" }, { "number", "nextButton" }, { "holyShield", "combatOnly" }, { "motion" } }, options = {
			{ key = "side", label = "Side", type = "choice", choices = SIDES, dependsOn = "enabled",
				tip = "Which side of your character the arc of light stands on. Both: the same seal on each side." },
			{ key = "size", label = "Size", type = "slider", min = 50, max = 200, step = 5, unit = "%", dependsOn = "enabled" },
			{ key = "number", label = "Seconds left", type = "check", dependsOn = "enabled",
				tip = "The seal's seconds left, above its icon." },
			{ key = "nextButton", label = "Next button", type = "check", dependsOn = "enabled",
				tip = "The one thing to press now, big, with its name and key: Judgement first, the swap to your second seal when three copies are stored, the swap back after one hit, Hammer of Wrath right after a swing." },
			{ key = "holyShield", label = "Holy Shield arc", type = "check", dependsOn = "enabled",
				tip = "For tanks: Holy Shield's 10 s as a pale arc on the other side, with its four charges. Not with Both sides." },
			{ key = "combatOnly", label = "Only in combat", type = "check", dependsOn = "enabled",
				tip = "Off: it shows while a seal is up. On: only during a fight." },
			{ key = "motion", label = "Moving light", type = "check", dependsOn = "enabled",
				tip = "The light flows, sparks drift and stars twinkle. Off: a still arc that only drains (as with Reduce motion)." },
		} },
	},
	footer = "Your seal's 30 s, the copies Unsealed Wrath stores and what to press next  \194\183  Right-click a row for its default",
}

-- Test mode (the options panel's): the mock-up's fight, played over and over.
ns.modules[MODULE_ID].test = {
	Start = function() D.Preview("fight") end,
	Stop = function() D.Preview(nil) end,
	Shown = function() return D.Previewing() end,
}

-- The move mode: the whole display as one box, a stand-in seal while it is open.
local function SavePoint()
	local root = D.Root()
	if not (root and db) then return end
	local x, y = root:GetCenter()
	local cx, cy = UIParent:GetCenter()
	local issecret = issecretvalue or function() return false end
	if not (x and y and cx and cy) or issecret(x) or issecret(cx) then return end
	local scale = root:GetScale() or 1
	db.point = { math.floor(x * scale - cx + 0.5), math.floor(y * scale - cy + 0.5) }
end
ns.MoveMode.Register(MODULE_ID, {
	label = "Paladin seals", module = MODULE_ID, keys = { "point" }, default = { 0, 6 },
	quick = { "side", { key = "size", label = "Size" }, "number" }, size = "size",
	frame = function()
		if db and not D.Built() then D.Build(db) end
		local root = D.Root()
		if root then root:SetMovable(true) root:SetClampedToScreen(true) end
		return root
	end,
	sample = function(on)
		moving = on and true or false
		if not D.Built() then return end
		D.Preview(moving and "swap" or nil, moving)
	end,
	save = function()
		SavePoint()
		D.Place()
	end,
})

-- /spookie paladinseal [fight | judgement | swap | hammer | low | shield | off] [still]: the display with the mock-up's
-- fight or one of its moments, to look at it (docs/tools/uisim scenario "paladinseal"). Never stored.
ns.Slash.Register("paladinseal", function(rest)
	local mode = (rest or ""):lower():match("^(%a+)") or "fight"
	local still = (rest or ""):lower():find("still") ~= nil
	if ns.WrongClass(ns.modules[MODULE_ID]) then ns.Print("The seal display is for paladins.") return end
	local settings = ns.GetDB and ns.GetDB(MODULE_ID)
	if not (settings and settings.enabled ~= false) then
		ns.Print("The paladin seal display is off (Combat > Paladin seals).")
		return
	end
	if not D.Built() then ns.EnsureStarted(MODULE_ID) end
	D.Preview(mode ~= "off" and mode or nil, still)
end, nil, "[fight | judgement | swap | hammer | low | shield | off] [still]")
