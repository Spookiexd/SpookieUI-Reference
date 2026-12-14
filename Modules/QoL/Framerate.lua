-- Quality of life > FPS counter: a small "60 fps" text of our own, optionally with the latency ("60 fps  ·  45 ms"),
-- coloured by the frame rate, movable and kept where it was dragged.
--
-- Why our own and not Blizzard's (read 2026-10-05 in references/wow-ui-source-forever, client 1.60.1):
--   * Blizzard's counter is FramerateFrame (Blizzard_FramerateFrame, Mainline family: the live dump has
--     FramerateFrameMixin), parented to WorldFrame, toggled by the TOGGLEFPS binding (Ctrl+R) with
--     FramerateFrame:Toggle() (Bindings_Camelot.xml).
--   * Its toc loads FramerateFrameOverrides.lua with [ExcludeLoadGameType camelot, classic], so on Forever the
--     micro-menu anchoring is left out and the frame stays at its XML anchor: bottom right of the screen (-2, 2).
--   * It is not an Edit Mode system (Enum.EditModeSystem has no framerate entry), so Edit Mode cannot move it.
--   * So ours is the default; "Counter: Blizzard's" (0.92.1, the user asked for Blizzard's to move) hangs Blizzard's
--     frame on our holder instead (HoldBlizzard below).
-- APIs (Blizzard_APIDocumentationGenerated): GetFramerate() -> number (ClientDocumentation.lua); GetNetStats() ->
-- in, out, latencyHome, latencyWorld in ms (ConnectionDocumentation.lua, latencyList). Both in the live dump.
--
-- Updated twice a second by a ticker that runs only while the text is on screen (rulebook 10.4: no OnUpdate).

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "fps"
local db

local Guard = ns.Guard("fps counter")
local issecretvalue = issecretvalue or function() return false end

local INTERVAL = 0.5 -- seconds between updates: twice a second
local GOOD, OKAY = 50, 30 -- fps: green from 50, yellow from 30, red below
local BLIZZARD_W, BLIZZARD_H = 140, 14 -- the box Move shows for Blizzard's counter: about its one line
local WHITE = { 1, 1, 1 }
local DOT = "  \194\183  "

local holder, text, backdrop, border, ticker
local measure -- an unseen copy of the text's font: how wide the part before the dot is (centred: the dot stands still)
local centred = false -- Place: the text centred on the holder
-- Two reasons to show it movable: the player unlocked it, or test mode is on (as the swing timer does).
local unlocked, testing = false, false
local function Moving() return unlocked or testing end

--------------------------------------------------------------------------------
-- The text
--------------------------------------------------------------------------------

local function FramerateColor(fps)
	if db.colorMode == "custom" and type(db.customColor) == "table" then return db.customColor end
	if db.colorMode == "white" or fps == nil then return WHITE end
	if fps >= GOOD then return Style.colors.ok end
	if fps >= OKAY then return Style.colors.attention end
	return Style.colors.danger
end

-- The latency in ms the option asks for, or nil (off, or nothing usable).
local function Latency()
	if not db.showLatency or type(GetNetStats) ~= "function" then return nil end
	local ok, _, _, home, world = pcall(GetNetStats)
	if not ok then return nil end
	local value = db.latencySource == "home" and home or world
	if type(value) ~= "number" and not issecretvalue(value) then return nil end
	return value
end

-- One update: the frame rate (and latency), the colour, and the frame sized to the text.
local function Update()
	if not (holder and text and db) then return end
	local fps = GetFramerate and GetFramerate()
	local latency = Latency()
	if issecretvalue(fps) or issecretvalue(latency) then
		-- Never seen secret; if it ever is, the engine formats it and the colour stays neutral (rulebook 6).
		text:SetTextColor(WHITE[1], WHITE[2], WHITE[3])
		if type(latency) ~= "nil" then text:SetFormattedText("%.0f fps" .. DOT .. "%.0f ms", fps, latency) else text:SetFormattedText("%.0f fps", fps) end
	else
		fps = type(fps) == "number" and math.floor(fps + 0.5) or nil
		local color = FramerateColor(fps)
		text:SetTextColor(color[1], color[2], color[3])
		local line = (fps and tostring(fps) or "?") .. " fps"
		if latency ~= nil then line = line .. DOT .. math.floor(latency + 0.5) .. " ms" end
		text:SetText(line)
		-- Centred with the latency (the user 2026-11-25): the dot stays on the holder's centre and the numbers grow away
		-- from it, so the line no longer slides sideways when a number gains a digit.
		if centred and measure and latency ~= nil then
			local font, size, flags = text:GetFont()
			if font then
				measure:SetFont(font, size, flags)
				measure:SetText((fps and tostring(fps) or "?") .. " fps")
				local before = measure:GetStringWidth()
				measure:SetText(DOT) -- DOT has the same spaces on both sides: its middle is the dot
				local dot = measure:GetStringWidth()
				text:ClearAllPoints()
				text:SetPoint("LEFT", holder, "CENTER", -(before + dot / 2), 0)
				holder:SetSize(math.max(20, 2 * math.max(before + dot / 2, text:GetStringWidth() - before - dot / 2) + 6), math.max(10, text:GetStringHeight() + 4))
				return
			end
		end
	end
	holder:SetSize(math.max(20, text:GetStringWidth() + 6), math.max(10, text:GetStringHeight() + 4))
end

local function StopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end

local function StartTicker()
	if ticker then return end
	ticker = C_Timer.NewTicker(INTERVAL, Guard(Update))
end

--------------------------------------------------------------------------------
-- Place and look
--------------------------------------------------------------------------------

-- No saved place: centred over the minimap, on its compass arrow (before 0.99.230: under the minimap clock; the top
-- bar, Blizzard_TimeManager.xml), else under the minimap's top right corner, else the screen's top right. Anchoring
-- our frame to theirs only reads their position.
local function Place()
	holder:ClearAllPoints()
	local point = db.point
	local side = "RIGHT"
	if type(point) == "table" and point[1] == "MINIMAP" and type(point[2]) == "number" and type(point[3]) == "number" and _G.Minimap then
		-- dropped by the minimap (0.99.236): kept from the map's top centre, so it follows the map when it moves
		holder:SetPoint("BOTTOM", _G.Minimap, "TOP", point[2], point[3])
		side = "CENTER"
	elseif type(point) == "table" and (point[1] == "TOPLEFT" or point[1] == "TOPRIGHT") and type(point[2]) == "number" and type(point[3]) == "number" then
		holder:SetPoint(point[1], UIParent, point[1], point[2], point[3])
		if point[1] == "TOPLEFT" then side = "LEFT" end
	else
		-- the user 2026-11-25: centred over the minimap, just above the compass arrow ("..."), and with the minimap wherever it is moved or scaled to: anchored to the minimap's frame art
		-- (MinimapCompassTexture, Blizzard_Minimap/Mainline/Minimap.xml), so it follows by itself
		-- 0.99.233: on the map itself, not the frame art: the art's top reaches up into the zone bar (screenshot
		-- 2026-11-25 18:47, the text sat on the zone name)
		local minimap = _G.Minimap
		side = "CENTER"
		if minimap then
			holder:SetPoint("BOTTOM", minimap, "TOP", 0, 21) -- 0.99.240: 13 higher (screenshots 19:53 right, 20:05 on the arrow); the user's own place (report 2026-11-25 19:53 "ser du ?": TOPRIGHT -87.9, -21.8 on a 2069 x 1164 screen, MinimapCluster 1795.7, 880.6, 273 x 283)
		else
			side = "RIGHT"
			holder:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -10, -10)
		end
	end
	centred = side == "CENTER"
	text:SetJustifyH(side)
	text:ClearAllPoints()
	text:SetPoint(side, holder, side, side == "LEFT" and 3 or side == "RIGHT" and -3 or 0, 0)
end

-- Stored by the side of the screen it was left on, so a longer text ("144 fps  ·  45 ms") grows away from the edge:
-- the top right corner from the screen's top right on the right half, the top left from the top left on the left.
local function SavePosition()
	local left, right, top = holder:GetLeft(), holder:GetRight(), holder:GetTop()
	if not (left and right and top) then return end
	local width, height = UIParent:GetWidth(), UIParent:GetHeight()
	-- Dropped near the minimap (the user 2026-11-25: "..."): kept from the
	-- map's top centre, in UIParent units (the holder's own), so it follows the map wherever it goes.
	local minimap = _G.Minimap
	local okM, ml, mr, mt = pcall(function() return minimap:GetLeft(), minimap:GetRight(), minimap:GetTop() end)
	local bottom = holder:GetBottom()
	if minimap and okM and type(ml) == "number" and type(mr) == "number" and type(mt) == "number" and bottom
		and not (issecretvalue and (issecretvalue(ml) or issecretvalue(mr) or issecretvalue(mt))) then
		local k = (minimap:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
		ml, mr, mt = ml * k, mr * k, mt * k
		local cx = (left + right) / 2
		local mx = (ml + mr) / 2
		local reach = (mr - ml) / 2 + 60
		if math.abs(cx - mx) <= reach and bottom >= mt - 40 and bottom <= mt + 80 then
			db.point = { "MINIMAP", math.floor(cx - mx + 0.5), math.floor(bottom - mt + 0.5) }
			return
		end
	end
	if (left + right) / 2 > width / 2 then
		db.point = { "TOPRIGHT", right - width, top - height }
	else
		db.point = { "TOPLEFT", left, top - height }
	end
end

local function StyleText()
	if db.fontOutline == "default" then
		Style.ApplyDefaultOutline(text, SystemFont_Shadow_Med1, db.fontSize, db.font) -- the font Blizzard's counter uses
	else
		Style.SetFont(text, db.font, db.fontSize, Style.Flags(db.fontOutline))
	end
end

-- Counter: Blizzard's (the user 2026-10-16: "..."; Forever's shows the CPU or GPU bound too): its
-- FramerateFrame hangs on our holder by the same corner, so it grows away from the screen's edge as ours does, and
-- Ctrl+R still shows and hides it. Not a protected frame, and on Forever nothing of Blizzard's places it after its XML
-- anchor (FramerateFrameOverrides.lua is excluded for camelot), so the place holds. Back on its XML anchor (WorldFrame
-- BOTTOMRIGHT -2, 2) when the counter is ours again or off.
local blizzardHeld = false
local function HoldBlizzard(on)
	local frame = _G.FramerateFrame
	if not frame or frame:IsForbidden() or not (on or blizzardHeld) then return end
	blizzardHeld = on
	frame:ClearAllPoints()
	if on then
		local corner = text:GetJustifyH() == "LEFT" and "TOPLEFT" or "TOPRIGHT"
		frame:SetPoint(corner, holder, corner, 0, 0)
	else
		frame:SetPoint("BOTTOMRIGHT", WorldFrame, "BOTTOMRIGHT", -2, 2)
	end
end

local function Layout()
	if not holder then return end
	local shown = db.enabled or testing
	local blizzard = db.counter == "blizzard"
	StyleText()
	Place()
	backdrop:SetShown(Moving())
	border:SetShown(Moving())
	holder:EnableMouse(Moving())
	holder:SetShown(shown and true or false)
	text:SetShown(not blizzard)
	HoldBlizzard(shown and blizzard)
	if shown and not blizzard then
		Update()
		StartTicker()
	else
		StopTicker()
		if blizzard then holder:SetSize(BLIZZARD_W, BLIZZARD_H) end -- what Move shows and drags: about Blizzard's line
	end
end

local function Build()
	holder = CreateFrame("Frame", nil, UIParent)
	holder:SetFrameStrata("MEDIUM")
	holder:SetClampedToScreen(true)
	holder:SetMovable(true)
	holder:RegisterForDrag("LeftButton")
	holder:SetSize(40, 14)
	holder:SetScript("OnDragStart", function(self) if Moving() then self:StartMoving() end end)
	holder:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		SavePosition()
		Layout()
	end))
	holder:Hide()
	-- Only while it can be dragged: a faint box shows what to grab.
	backdrop = Style.Solid(holder, "BACKGROUND", "bg", 0.7)
	backdrop:SetAllPoints()
	border = Style.Border(holder, "line")
	text = holder:CreateFontString(nil, "OVERLAY")
	Style.SetFont(text, Style.GAME_FONT, 11, "OUTLINE") -- a font before any SetText (rulebook 5.3)
	measure = holder:CreateFontString(nil, "OVERLAY")
	Style.SetFont(measure, Style.GAME_FONT, 11, "OUTLINE")
	measure:SetAlpha(0)
	text:SetWordWrap(false)
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- Lazy start (Core.lua def.Start): the counter is built the first time it is turned on, never while it stays off.
local function Start(settings)
	db = settings
	if not holder then Build() end
end

local function Refresh(settings)
	db = settings
	if not holder then Build() end
	Layout()
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "FPS counter",
	-- Off unless asked for, in both setups: nothing appears on screen that the player did not turn on.
	neutral = { enabled = false },
	defaults = {
		enabled = false,
		counter = "spookie", -- whose counter: ours, or Blizzard's (Ctrl+R) placed where ours would be
		showLatency = false, latencySource = "world",
		colorMode = "fps",
		customColor = { 1, 1, 1 }, -- Colour: Custom (0.87.33, the user: any colour)
		font = Style.GAME_FONT, fontSize = 11, fontOutline = "thin",
		point = false, -- false: over the minimap; { "MINIMAP", x, y } from the map's top centre; else { "TOPLEFT" or "TOPRIGHT", x, y } from that screen corner
	},
	Start = Start,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

-- Test mode: the counter shows and can be dragged while this page is open, even when it is off (built here when it
-- never started: the player asked to see it).
ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		db = db or ns.GetDB(MODULE_ID)
		if db and not holder then Build() end
		if db then Layout() end
	end,
	Stop = function()
		testing = false
		if db then Layout() end
	end,
	-- The test contract (plan 2026-10-19 Task 7): the counter on screen for the test.
	Shown = function() return (testing and holder ~= nil and holder:IsShown()) and true or false end,
}

-- The one move mode (UI/MoveMode.lua): the counter (only while it is on), saved by the side of the screen it was left
-- on (db.point).
ns.MoveMode.Register("framerate", {
	quick = { "counter", { key = "fontSize", label = "Text size" }, "showLatency" }, size = "fontSize",
	label = "Framerate", module = MODULE_ID, keys = { "point" }, default = { 452, 184 },
	frame = function() return holder end,
	save = function()
		SavePosition()
		Layout()
	end,
})

-- The look rows are for SpookieUI's counter only.
local function Ours(settings) return settings.counter ~= "blizzard" end

ns.modules[MODULE_ID].page = {
	search = "fps framerate frame rate latency ping ms counter",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = function(settings) return settings.enabled end,
			tip = "Drag the counter where you want it; Lock keeps it there.", moveMode = true,
			onClick = function()
				unlocked = not unlocked
				if db then Layout() end
			end },
	},
	footer = "Ctrl+R shows and hides Blizzard's own counter  \194\183  Right-click a row for its default",
	sections = {
		{ title = "Counter", rows = {
			{ "counter" },
			{ "showLatency", "latencySource" },
			{ "colorMode", "customColor" },
			{ "Position" },
		}, options = {
			{ key = "counter", label = "Counter", type = "choice", dependsOn = "enabled",
				choices = { { value = "spookie", label = "SpookieUI's" }, { value = "blizzard", label = "Blizzard's" } },
				tip = "SpookieUI's: the small colored text below. Blizzard's: the game's own counter, with whether the CPU or the GPU holds the frame rate back; Ctrl+R still shows and hides it, Move places it." },
			{ key = "showLatency", label = "Show latency", type = "check", dependsOn = "enabled", enabledIf = Ours, tip = "Adds your latency in milliseconds: 60 fps  \194\183  45 ms." },
			{ key = "latencySource", label = "Latency", type = "choice", dependsOn = "showLatency",
				enabledIf = function(settings) return settings.enabled and Ours(settings) end,
				choices = { { value = "world", label = "World" }, { value = "home", label = "Home" } },
				tip = "World: the connection to the game world, what combat feels. Home: the connection to the realm, what chat and the auction house use." },
			{ key = "colorMode", label = "Color", type = "choice", dependsOn = "enabled", enabledIf = Ours,
				choices = { { value = "fps", label = "By frame rate" }, { value = "white", label = "White" }, { value = "custom", label = "Custom" } },
				tip = "By frame rate: green from 50 fps, yellow from 30, red below. Custom: the color beside it." },
			{ key = "customColor", label = "Custom color", type = "color", dependsOn = "enabled",
				enabledIf = function(settings) return settings.enabled and Ours(settings) and settings.colorMode == "custom" end },
			{ label = "Position", type = "button", text = "Reset", tip = "Back under the minimap clock.",
				onClick = function()
					-- also before the counter has ever started (lazy start: db is set by its first Refresh)
					local settings = db or ns.GetDB(MODULE_ID)
					if not settings then return end
					settings.point = false
					if db then Layout() end
				end },
		} },
		{ title = "Text", options = {
			{ key = "font", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "enabled", enabledIf = Ours,
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 6, max = 24, step = 0.5, dependsOn = "enabled", enabledIf = Ours },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled", enabledIf = Ours },
				} },
		} },
	},
}

-- docs/harness/fps.lua reads the counter through this.
ns.FPSCounter = {
	Frame = function() return holder end,
	Text = function() return text end,
	Update = Update,
	Moving = Moving,
	Ticking = function() return ticker ~= nil end,
}
