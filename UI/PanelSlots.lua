-- Our own windows as Blizzard's UI panels (0.97.8; the user, 2026-10-21: the Library Books window lay over the
-- spellbook and the professions window). A window of ours opens in the next free panel slot beside Blizzard's open
-- panels instead of over them; when the player opens a panel that needs its place, it steps to the next slot, or
-- closes when none is left; when Blizzard's panel closes, it moves back. Blizzard's own panels behave so
-- (Blizzard_UIParentPanelManager/Shared/UIParentPanelManager.lua, FramePositionDelegate:ShowUIPanel / HideUIPanel /
-- UpdateUIPanelPositions). Esc closes our windows as before (UISpecialFrames, each window's own file).
--
-- Facts (Blizzard's source for client 1.60.1, references/wow-ui-source-forever):
--   * The slots: the first at LEFT_OFFSET 16, TOP_OFFSET -116 (UIPanelLayoutFrame's attributes,
--     Shared/UIPanelLayoutFrame.lua); the next one PANEl_SPACING_X 32 right of the panel before it. A panel's width for
--     the layout is its UIPanelLayout "width" attribute or its own width, plus "extraWidth", times its scale
--     (GetUIPanelWidth); it stands at the slot's x + its "xoffset" and at y TOP_OFFSET + "yoffset", clamped
--     (ClampUIPanelY: its bottom at least "bottomClampOverride", default 140, over the screen's bottom; its top at least
--     10 under the screen's top). A panel fits while its right edge stays within UIParent's right minus
--     RIGHT_OFFSET_BUFFER 80 (GetMaxUIPanelsWidth, CanShowRightUIPanel); a pushed panel that no longer fits is hidden.
--     Equal panels stand oldest to newest from left to right, and the newest one shown always shows.
--   * Who is in a slot: GetUIPanel("left" / "center" / "right" / "doublewide" / "fullscreen") - a read of the panel
--     manager's state (pcall'd: its FramePositionDelegate is a forbidden frame; should the read be refused, the shown
--     frames UIPanelWindows names that stand where the manager anchors stand in); a panel hidden with a plain Hide
--     stays in its slot until the manager repairs it, so only shown ones count. The attributes are read with
--     GetAttribute, or from UIPanelWindows before the manager copied them.
--   * Nothing of Blizzard's is run or written (rulebook "Blizzard windows", "Dialogs, the panel manager and Blizzard's
--     mixin methods stay Blizzard's"): post-hooks (hooksecurefunc) on the global show, hide and position functions
--     tell when the slots changed, and only our frames move. A watcher (our own frame, shown only while a window of ours
--     is open) compares the slots 4 times a second for what no hook hears: a panel's width or extraWidth changing (the
--     world map's quest log, the professions window's pages), a plain Hide, the UI scale.
--   * A fullscreen panel (the maximized world map, the barber shop) leaves every window of ours where it is, as it
--     leaves Blizzard's other panels: there are no slots then.
-- Rules for the windows (each one's file passes them to Slots.Add):
--   * managed(): the window sits in its default place - never dragged (a dragged window keeps its place, its record),
--     not docked to a Blizzard window (Recipes over the professions window). Only managed windows take a slot.
--   * Level with the panel beside it (0.99.526; reports 20261215-035038 and -035054: "..." -
--     Library Books at the slot's -116 beside a world map the player keeps 50 lower): a Blizzard panel that stands lower
--     than the manager puts it takes ours down by as much, the nearest one counting; never over or under the screen's
--     clamps. One that stands higher (a tall panel the manager lifts) changes nothing.
--   * canMove(): false while it cannot move (the classic spellbook in combat: its secure casting layer cannot follow);
--     it then keeps its place and its slot, and is placed again when combat ends.
--   * The window the player just opened always shows: older windows of ours give way first (the oldest closes) when
--     that makes room, else it takes the least covered place and keeps it until a Blizzard panel opens. A window
--     already open that no longer fits closes (close(), else Hide) - unless nothing else is open (a window too wide
--     for the screen alone stays, as Blizzard's left panel does).
--   * 0.97.8 once per window (key, forget): a place dragged before this version is forgotten, so every window starts in
--     its slot; a place dragged from now on is kept. SpookieUIDB.panelSlots[key] = true marks it done (per account).
-- docs/harness/panels.lua checks the layout (Slots.Solve) and the windows; UI/SelfTest's "panels.*" tests (the tests
-- addon, Tests/Panels.lua) check it against Blizzard's real panels.
local _, ns = ...

local Slots = {}
ns.PanelSlots = Slots

local Guard = ns.Guard("panel slots")
local issecret = issecretvalue or function() return false end

local KEYS = { "left", "center", "right", "doublewide" }
-- Shared/UIPanelLayoutFrame.lua's values, for when its attributes cannot be read.
local LAYOUT = { TOP_OFFSET = -116, LEFT_OFFSET = 16, PANEl_SPACING_X = 32, RIGHT_OFFSET_BUFFER = 80 }
local MIN_Y, BOTTOM_CLAMP = -10, 140 -- ClampUIPanelY's defaults
local WATCH = 0.25 -- seconds between two looks of the watcher

local entries = {} -- frame -> entry { frame, opts, seq, px, py }
local order = {}   -- every entry, in the order the windows were added
local serial = 0   -- the open order: an open entry's seq

local function Num(value)
	if type(value) ~= "number" or issecret(value) then return nil end
	return value
end

-- obj:method(...), pcall'd: nothing when the object or its method is missing or refuses (a forbidden frame).
local function Invoke(obj, method, ...) return obj[method](obj, ...) end
local function Read(obj, method, ...)
	if type(obj) ~= "table" then return nil end
	local ok, a, b, c, d, e = pcall(Invoke, obj, method, ...)
	if ok then return a, b, c, d, e end
	return nil
end

local function Layout(name)
	return Num(Read(rawget(_G, "UIPanelLayoutFrame"), "GetAttribute", name)) or LAYOUT[name]
end
Slots.Layout = Layout

-- A Blizzard panel's layout attribute (GetUIPanelAttribute, read only): the frame's copy once the manager made it,
-- else its UIPanelWindows entry.
local function PanelAttr(frame, name)
	if Read(frame, "GetAttribute", "UIPanelLayout-defined") then return Read(frame, "GetAttribute", "UIPanelLayout-" .. name) end
	local windows = rawget(_G, "UIPanelWindows")
	local key = Read(frame, "GetName")
	local attributes = type(windows) == "table" and type(key) == "string" and not issecret(key) and windows[key]
	if type(attributes) == "table" then return attributes[name] end
	return nil
end

-- The frame in one of Blizzard's slots, while it shows. Slots.readError: GetUIPanel refused (the self-test says so).
local function SlotFrame(key)
	local get = rawget(_G, "GetUIPanel")
	if type(get) ~= "function" then return nil end
	local ok, frame = pcall(get, key)
	if not ok then
		Slots.readError = tostring(frame)
		return nil
	end
	if type(frame) == "table" and not entries[frame] and Read(frame, "IsShown") == true then return frame end
	return nil
end
Slots.SlotFrame = SlotFrame

-- A frame's scale against UIParent's (its sizes and points times this are UIParent units).
local function Ratio(frame)
	local mine, root = Num(Read(frame, "GetEffectiveScale")), Num(UIParent:GetEffectiveScale())
	if not (mine and root and mine > 0 and root > 0) then return nil end
	return mine / root
end

-- ClampUIPanelY: a panel's y from the top of UIParent, its bottom at least `clamp` over the screen's bottom, its top at
-- least 10 under the screen's top.
local function ClampY(y, height, clamp, screenTop)
	local bottom = screenTop + y - height
	if bottom < clamp then y = y + (clamp - bottom) end
	if y > MIN_Y then y = MIN_Y end
	return y
end

-- How much lower a Blizzard panel stands than the manager puts it (dragged, or placed by what draws it), UIParent units.
local function DropOf(frame, k)
	local top, height, screenTop = Num(Read(frame, "GetTop")), Num(Read(frame, "GetHeight")), Num(UIParent:GetHeight())
	if not (top and height and screenTop) then return 0 end
	local want = ClampY(Layout("TOP_OFFSET") + (Num(PanelAttr(frame, "yoffset")) or 0), height * k,
		Num(PanelAttr(frame, "bottomClampOverride")) or BOTTOM_CLAMP, screenTop)
	local drop = want - (top * k - screenTop)
	return drop > 2 and drop or 0
end

-- A Blizzard panel's place as the manager counts it, in UIParent units: from its left edge, its layout width; and its drop.
local function BlizzardSpan(frame)
	local k, left = Ratio(frame), Num(Read(frame, "GetLeft"))
	local width = Num(PanelAttr(frame, "width")) or Num(Read(frame, "GetWidth"))
	if not (k and left and width) then return nil end
	width = width + (Num(PanelAttr(frame, "extraWidth")) or 0)
	return { l = left * k, r = (left + width) * k, frame = frame, drop = DropOf(frame, k) }
end

-- Blizzard's shown panels (into out) and whether a fullscreen one shows. Should GetUIPanel refuse addon code (not
-- seen; the self-test checks), the shown frames UIPanelWindows names stand in, those the manager anchored (TOPLEFT or
-- TOP on UIParent) - a loot window at the cursor is not in a slot.
local function ShownPanels(out)
	for i = #out, 1, -1 do out[i] = nil end
	local full = false
	if not Slots.readError then
		full = SlotFrame("fullscreen") ~= nil
		for i = 1, #KEYS do
			local frame = SlotFrame(KEYS[i])
			if frame then out[#out + 1] = frame end
		end
		if not Slots.readError then return out, full end
	end
	for i = #out, 1, -1 do out[i] = nil end
	full = false
	local windows = rawget(_G, "UIPanelWindows")
	for name, attributes in pairs(type(windows) == "table" and windows or {}) do
		local frame = type(name) == "string" and rawget(_G, name)
		if type(frame) == "table" and not entries[frame] and Read(frame, "IsVisible") == true then
			local point, relativeTo = Read(frame, "GetPoint", 1)
			if type(attributes) == "table" and attributes.area == "full" then
				full = true
			elseif (point == "TOPLEFT" or point == "TOP") and (relativeTo == nil or relativeTo == UIParent) then
				out[#out + 1] = frame
			end
		end
	end
	return out, full
end

-- The taken places of Blizzard's shown panels; nil while a fullscreen panel shows (no slots then).
local shown = {}
local function BlizzardSpans()
	local _, full = ShownPanels(shown)
	if full then return nil end
	local spans = {}
	for i = 1, #shown do
		local span = BlizzardSpan(shown[i])
		if span then spans[#spans + 1] = span end
	end
	return spans
end

--------------------------------------------------------------------------------
-- The layout (no frames: docs/harness/panels.lua runs it on numbers)
--------------------------------------------------------------------------------

local function Free(spans, l, r)
	for i = 1, #spans do
		local s = spans[i]
		if l < s.r - 0.5 and r > s.l + 0.5 then return false end
	end
	return true
end

-- The first slot from the left where a window fits: the left slot, else right of a taken place (its x before
-- xoffset). As CanShowRightUIPanel: a pushed slot fits while its x before the 32 spacing plus the width stays within
-- the right limit (the left slot: its own right edge; a window too wide even alone is handled by Solve).
local function Fit(spans, win, screen)
	local best
	local function Try(x, slack)
		local l = x + win.xoff
		if (best == nil or x < best) and l + win.w - slack <= screen.maxRight and Free(spans, l, l + win.w) then best = x end
	end
	Try(screen.left, 0)
	for i = 1, #spans do Try(spans[i].r + screen.spacing, screen.spacing) end
	return best
end

-- The place covered least (the window the player just opened, when nothing fits), kept on the screen.
local function LeastCovered(spans, win, screen)
	local best, bestCost
	local function Try(x)
		x = math.max(-win.xoff, math.min(x, screen.right - win.w - win.xoff))
		local l = x + win.xoff
		local cost = 0
		for i = 1, #spans do
			local s = spans[i]
			cost = cost + math.max(0, math.min(l + win.w, s.r) - math.max(l, s.l))
		end
		if bestCost == nil or cost < bestCost - 0.5 or (math.abs(cost - bestCost) <= 0.5 and x < best) then best, bestCost = x, cost end
	end
	Try(screen.left)
	for i = 1, #spans do Try(spans[i].r + screen.spacing) end
	return best
end

-- The drop of the panel nearest to a window at l .. r (spans: Blizzard's only), 0 with none.
local function NearestDrop(spans, l, r)
	local best, away
	for i = 1, #spans do
		local s = spans[i]
		local gap = math.max(0, s.l - r, l - s.r)
		if away == nil or gap < away then best, away = s.drop, gap end
	end
	return best or 0
end

-- The window's y from the top of UIParent, at l: the slot's, lowered to the panel beside it.
local function SlotY(win, screen, spans, l)
	local y = screen.topOffset + win.yoff
	local drop = NearestDrop(spans, l, l + win.w)
	return ClampY(y - drop, win.h, win.bottomClamp, screen.top)
end

-- spans: Blizzard's taken places { l, r, drop (how much lower than its slot it stands, nil: none) }; wins: our open windows oldest first { w, h, xoff, yoff, bottomClamp,
-- fixed = { l, r } (cannot move), opening = true (the one the player just opened, or one that showed covered since:
-- it stays until a Blizzard panel opens) }; screen: { left, top, right, maxRight, spacing, topOffset } in UIParent
-- units. Answers one result per window: { x, y, covered } (UIParent units, from its top left; covered: no free slot,
-- the least covered place), { keep = true } or { close = true }.
function Slots.Solve(spans, wins, screen)
	local results, closed = {}, {}
	local base = {}
	for i = 1, #spans do base[i] = spans[i] end
	for _, win in ipairs(wins) do
		if win.fixed then base[#base + 1] = win.fixed end
	end
	local function Covered(taken, i, win)
		local x = LeastCovered(taken, win, screen)
		results[i] = { x = x + win.xoff, y = SlotY(win, screen, spans, x + win.xoff), covered = true }
		taken[#taken + 1] = { l = x + win.xoff, r = x + win.xoff + win.w }
	end
	for _ = 1, #wins + 1 do
		local taken = {}
		for i = 1, #base do taken[i] = base[i] end
		local crowded = false
		for i, win in ipairs(wins) do
			if win.fixed then
				results[i] = { keep = true }
			elseif closed[i] then
				results[i] = { close = true }
			else
				local x = Fit(taken, win, screen)
				if x then
					results[i] = { x = x + win.xoff, y = SlotY(win, screen, spans, x + win.xoff) }
					taken[#taken + 1] = { l = x + win.xoff, r = x + win.xoff + win.w }
				elseif win.opening then
					results[i] = { least = true }
					crowded = true
				elseif #taken == 0 then
					-- Alone on the screen and still too wide: it stays, as Blizzard's left panel always shows.
					Covered(taken, i, win)
				else
					results[i] = { close = true }
				end
			end
		end
		if not crowded then break end
		-- The newest wants room: the oldest of ours that can close gives way, and the rest is laid out again - only
		-- while closing ours can make room at all (Blizzard's panels and the fixed windows alone leave it a slot).
		local victim
		local room = true
		for _, win in ipairs(wins) do
			if win.opening and not win.fixed and not Fit(base, win, screen) then room = false end
		end
		for i, win in ipairs(wins) do
			if room and not (win.fixed or win.opening or closed[i]) then victim = i break end
		end
		if not victim then
			for i, win in ipairs(wins) do
				if results[i].least then Covered(taken, i, win) end
			end
			break
		end
		closed[victim] = true
	end
	return results
end

--------------------------------------------------------------------------------
-- The windows
--------------------------------------------------------------------------------

local function Opt(e, name, ...)
	local fn = e.opts[name]
	if type(fn) ~= "function" then return nil end
	return fn(...)
end

local function Managed(e) return Opt(e, "managed") ~= false end
local function Movable(e) return e.opts.canMove == nil or Opt(e, "canMove") ~= false end

local function Screen()
	local width, height = Num(UIParent:GetWidth()), Num(UIParent:GetHeight())
	if not (width and height) then return nil end
	return { left = Layout("LEFT_OFFSET"), top = height, right = width, maxRight = width - Layout("RIGHT_OFFSET_BUFFER"),
		spacing = Layout("PANEl_SPACING_X"), topOffset = Layout("TOP_OFFSET") }
end

-- One of our windows as the layout needs it, in UIParent units; nil when it cannot be measured. Opening: the frame
-- the player opens now; a window that showed covered since (e.covered) counts as opening too, until a Blizzard panel
-- opens (pushing): then it closes if it still finds no slot, as a pushed panel does.
local function Win(e, opening, pushing)
	local frame, opts = e.frame, e.opts
	local k = Ratio(frame)
	-- (width may be a function: a window that grows - the Farming window with its side panel open)
	local width = opts.width
	if type(width) == "function" then
		local ok, value = pcall(width)
		width = ok and value or nil
	end
	local w = Num(width) or Num(frame:GetWidth())
	local h = Num(opts.height) or Num(frame:GetHeight())
	if not (k and w and h) then return nil end
	local win = { e = e, w = w * k, h = h * k, xoff = Num(opts.xoffset) or 0, yoff = Num(opts.yoffset) or 0,
		bottomClamp = Num(opts.bottomClamp) or BOTTOM_CLAMP, opening = opening == frame or (e.covered == true and not pushing) }
	if not Movable(e) then
		local left = Num(frame:GetLeft())
		win.fixed = left and { l = left * k, r = left * k + w * k } or { l = 0, r = 0 }
	end
	return win
end

local running, again = false, false
local Activate -- below

local function Apply(e, result)
	local frame = e.frame
	if result.close then
		e.px, e.py, e.covered = nil, nil, nil
		if type(e.opts.close) == "function" then e.opts.close() else frame:Hide() end
		return
	end
	if result.keep then return end
	e.covered = result.covered
	local k = Ratio(frame) or 1
	local x, y = result.x / k, result.y / k
	local point, relativeTo, relativePoint, px, py = frame:GetPoint(1)
	local same = e.px and math.abs(e.px - x) < 0.5 and math.abs(e.py - y) < 0.5 and point == "TOPLEFT"
		and relativeTo == UIParent and relativePoint == "TOPLEFT" and Num(px) and math.abs(px - x) < 0.5 and Num(py) and math.abs(py - y) < 0.5
	e.px, e.py = x, y
	if same then return end
	if type(e.opts.place) == "function" then
		e.opts.place(x, y)
	else
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
	end
	Opt(e, "moved")
end
local SafeApply = Guard(Apply)

-- Lays out every open managed window of ours; opening: the frame the player is opening now (shown or about to be);
-- pushing: a Blizzard panel was just shown. A window closed by the layout runs it again from its OnHide: that run waits
-- for this one (again) and follows it, with the same opening frame.
local function LayOutAll(opening, pushing)
	for _ = 1, 3 do
		again = false
		local spans, screen = BlizzardSpans(), Screen()
		if spans and screen then
			local list, wins = {}, {}
			for _, e in ipairs(order) do
				local open = e.frame:IsShown() or e.frame == opening
				if e.seq and not open then e.seq, e.px, e.py, e.covered = nil, nil, nil, nil end -- hidden, no OnHide heard
				if e.seq and open and Managed(e) then list[#list + 1] = e end
			end
			table.sort(list, function(a, b) return a.seq < b.seq end)
			for _, e in ipairs(list) do
				local win = Win(e, opening, pushing)
				if win then wins[#wins + 1] = win end
			end
			local results = Slots.Solve(spans, wins, screen)
			for i, win in ipairs(wins) do SafeApply(win.e, results[i]) end
		end
		if not again then break end
	end
end
local function Run(opening, pushing)
	if running then again = true return end
	running = true
	local ok, err = pcall(LayOutAll, opening, pushing)
	running = false
	if not ok then error(err, 0) end
end
Slots.Run = function() Run(nil) end
local SafeRun = Guard(Run)

-- The watcher's picture of the slots: compared in place, nothing made per look.
local now, last, seen = {}, {}, {}
local function Round(value) return value and math.floor(value + 0.5) or 0 end
local function Snapshot(out)
	local _, full = ShownPanels(seen)
	local n = 0
	for i = 1, #seen do
		local frame = seen[i]
		out[n + 1] = frame
		out[n + 2] = Round(Num(Read(frame, "GetLeft")))
		out[n + 3] = Round(Num(Read(frame, "GetWidth")))
		out[n + 4] = Round(Num(PanelAttr(frame, "extraWidth")))
		out[n + 5] = Round(Num(Read(frame, "GetTop")))
		n = n + 5
	end
	out[n + 1], out[n + 2], out[n + 3] = full, Round(Num(UIParent:GetWidth())), Round(Num(UIParent:GetHeight()))
	n = n + 3
	for _, e in ipairs(order) do
		local shown = e.frame:IsShown() == true
		out[n + 1], out[n + 2], out[n + 3] = shown, shown and Round(Num(e.frame:GetWidth())) or 0, shown and Managed(e) or false
		n = n + 3
	end
	for i = n + 1, #out do out[i] = nil end
	return n
end
local function Changed()
	local n = Snapshot(now)
	local changed = #last ~= n
	for i = 1, n do
		if last[i] ~= now[i] then changed = true end
		last[i] = now[i]
	end
	for i = n + 1, #last do last[i] = nil end
	return changed
end

local watcher = CreateFrame("Frame")
watcher:Hide()
local waited = 0
watcher:SetScript("OnUpdate", function(_, elapsed)
	waited = waited + elapsed
	if waited < WATCH then return end
	waited = 0
	if Changed() then SafeRun(nil) end
	Activate() -- stops itself when the last window went without an OnHide heard
end)
watcher:SetScript("OnEvent", function() SafeRun(nil) end) -- combat ended (a window that could not move), the UI scale

-- The watcher and its events only while a window of ours is open.
function Activate()
	local open = false
	for _, e in ipairs(order) do
		if e.frame:IsShown() then open = true break end
	end
	if open == watcher:IsShown() then return end
	if open then
		waited = 0
		Changed()
		watcher:Show()
		for _, event in ipairs({ "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
			if not C_EventUtils or C_EventUtils.IsEventValid(event) then watcher:RegisterEvent(event) end
		end
	else
		watcher:Hide()
		watcher:UnregisterAllEvents()
	end
end

-- Post-hooks on Blizzard's panel functions: they ran (Blizzard's slots are final), then ours follow. The position
-- update also runs inside a show (before the new panel is shown), so that one looks again a frame later.
-- Hooked again only when the global was replaced by a function that is not our hooked one (the harness swaps stand-ins
-- in; another addon's own hook on top of ours would only run the layout twice, which changes nothing).
local hooked = {} -- function name -> the global as our hook left it
local function OnPanels() if watcher:IsShown() then Run(nil) end end
local function OnShown() if watcher:IsShown() then Run(nil, true) end end
local HOOKS = { ShowUIPanel = Guard(OnShown), HideUIPanel = Guard(OnPanels), UpdateUIPanelPositions = ns.Debounce(0, Guard(OnPanels)) }
local function HookPanels()
	for name, fn in pairs(HOOKS) do
		local current = rawget(_G, name)
		if type(current) == "function" and hooked[name] ~= current then
			hooksecurefunc(name, fn)
			hooked[name] = rawget(_G, name)
		end
	end
end

-- What the watcher does on each look (docs/harness/panels.lua calls it).
Slots.Look = function() if Changed() then SafeRun(nil) end end

local function Opened(e)
	HookPanels()
	-- A seq from Slots.Place just before this show is kept; any older one (placed, never shown) is renewed.
	if not (e.seq and e.placedAt == GetTime()) then
		serial = serial + 1
		e.seq = serial
	end
	Activate()
	if Managed(e) then Run(e.frame) end
end

local function Closed(e)
	e.seq, e.px, e.py, e.covered = nil, nil, nil, nil
	Activate()
	Run(nil) -- the others move back
end

-- 0.97.8, once per window: a place dragged before this version is forgotten (every window starts in its slot).
-- forget() answering false (its settings not there yet) leaves it for the next time the window is added.
local function ForgetOnce(e)
	local key, forget = e.opts.key, e.opts.forget
	if type(key) ~= "string" or type(forget) ~= "function" or type(SpookieUIDB) ~= "table" then return end
	if type(SpookieUIDB.panelSlots) ~= "table" then SpookieUIDB.panelSlots = {} end
	if SpookieUIDB.panelSlots[key] then return end
	if Guard(forget)() ~= false then SpookieUIDB.panelSlots[key] = true end
end

-- A window of ours becomes a panel: frame (ours, a child of UIParent, not protected), opts as above plus place(x, y)
-- (it puts itself at that TOPLEFT point on UIParent, in its own units; default ClearAllPoints + SetPoint), moved()
-- (after a move: what follows the window), close(), and width / height / xoffset / yoffset / bottomClamp for the
-- layout (as UIPanelWindows: classic art with a transparent margin counts less than its frame); width may be a
-- function (read at every layout) for a window that grows - then Slots.Place(frame) after it grew or shrank.
function Slots.Add(frame, opts)
	if type(frame) ~= "table" or entries[frame] then return entries[frame] ~= nil end
	local e = { frame = frame, opts = opts or {} }
	entries[frame] = e
	order[#order + 1] = e
	ForgetOnce(e)
	HookPanels()
	frame:HookScript("OnShow", Guard(function() Opened(e) end))
	frame:HookScript("OnHide", Guard(function() Closed(e) end))
	if frame:IsShown() then Opened(e) end
	return true
end

-- From the window's own placing (before it shows): true when it is managed - it stands in its slot now; false: the
-- window places itself (dragged, docked, not added).
function Slots.Place(frame)
	local e = entries[frame]
	if not (e and Managed(e)) then return false end
	if not frame:IsShown() then
		serial = serial + 1
		e.seq, e.placedAt = serial, GetTime()
	end
	Run(frame)
	return e.px ~= nil or not Movable(e)
end

-- The window's slot point (TOPLEFT on UIParent, its own units) while it is managed: for a window that places itself
-- again during its own motion (the bank view's open and close).
function Slots.Point(frame)
	local e = entries[frame]
	if not (e and Managed(e)) then return nil end
	if not e.px then Slots.Place(frame) end
	return e.px, e.py
end

-- Read only (docs/harness/panels.lua, the self-test).
function Slots.Managed(frame)
	local e = entries[frame]
	return e ~= nil and Managed(e)
end
function Slots.Frames()
	local out = {}
	for i, e in ipairs(order) do out[i] = e.frame end
	return out
end
Slots.Watching = function() return watcher:IsShown() end
Slots.Listening = function() return watcher:IsEventRegistered("PLAYER_REGEN_ENABLED") end
Slots.Hooked = function(name) return hooked[name] ~= nil and hooked[name] == rawget(_G, name) end
