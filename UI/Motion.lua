-- Short UI transitions for the options panel: fades, small slides, one frame growing into another's place.
-- One shared driver frame runs them and hides itself when none is left, so there is no permanent OnUpdate.

local _, ns = ...

local Motion = {}
ns.Motion = Motion

local active = {}
local origins = setmetatable({}, { __mode = "k" }) -- frame -> its resting anchor, read once

local function EaseOut(t)
	return 1 - (1 - t) ^ 3
end

-- Ease out with a small overshoot at the end, the "spring" settle of current UI motion: past the target by a hair,
-- then back. c1 sets how far past.
local function EaseOutBack(t)
	local c1 = 1.2
	local c3 = c1 + 1
	return 1 + c3 * (t - 1) ^ 3 + c1 * (t - 1) ^ 2
end
Motion.EaseOut, Motion.EaseOutBack = EaseOut, EaseOutBack

local driver = CreateFrame("Frame")
driver:Hide()
-- Slow motion for judging animations in the game (/spookie motion 0.25): time runs at this share of real time.
Motion.speed = 1

driver:SetScript("OnUpdate", function(self, elapsed)
	elapsed = elapsed * Motion.speed
	-- Superseded and stopped tweens (Motion.Run, Motion.Stop) leave before anything steps: never stepped again.
	local kept = 0
	for i = 1, #active do
		local tween = active[i]
		if not tween.dead then
			kept = kept + 1
			active[kept] = tween
		end
	end
	for i = #active, kept + 1, -1 do active[i] = nil end
	for i = #active, 1, -1 do
		local tween = active[i]
		-- A tween with maxStep never jumps more than that in one frame: a heavy frame (a redraw right as it starts)
		-- slows it for a frame instead of skipping half of it.
		tween.time = tween.time + (tween.maxStep and math.min(elapsed, tween.maxStep) or elapsed)
		-- A zero (or missing) duration ends at once: WoW's Lua raises "Division by zero" (2026-10-05, 235x a frame).
		local t = tween.duration > 0 and (tween.time - tween.delay) / tween.duration or (tween.time >= tween.delay and 1 or 0)
		if tween.dead then
			-- stopped by a step or done earlier in this frame
			table.remove(active, i)
		elseif t >= 1 then
			table.remove(active, i)
			tween.step(1)
			if tween.done and not tween.dead then tween.done() end
		elseif t > 0 then
			-- A step that errors is dropped, not retried every frame.
			local ok, err = pcall(tween.step, (tween.ease or EaseOut)(t))
			if not ok then
				for k = #active, 1, -1 do if active[k] == tween then table.remove(active, k) break end end
				geterrorhandler()(err)
			end
		end
	end
	if #active == 0 then self:Hide() end
end)

-- step(progress) is called with 0 at once, eased values while running, and exactly 1 at the end. ease: an easing
-- function of 0..1 (Motion.EaseOut when left out, Motion.EaseOutBack for a settle with overshoot).
-- Reduce motion (General page): every tween jumps to its end state.
Motion.reduced = false

-- Starts a tween record ({ duration, delay, step, done, ease, maxStep }); a record marked dead is never stepped again.
local function Start(tween)
	if Motion.reduced then
		-- The change itself is instant; a delay stays, so a line meant to be read before a window closes is read.
		local function Finish()
			if tween.dead then return end
			tween.step(1)
			if tween.done and not tween.dead then tween.done() end
		end
		if tween.delay > 0 then C_Timer.After(tween.delay, Finish) else Finish() end
		return tween
	end
	tween.step(0)
	local duration = tonumber(tween.duration) or 0
	if duration < 0 then duration = 0 end
	tween.time, tween.duration = 0, duration
	active[#active + 1] = tween
	driver:Show()
	return tween
end

-- Returns the tween's record (Motion.Run keeps it to drop it when a newer one replaces it).
function Motion.Tween(duration, delay, step, done, ease, maxStep)
	return Start({ duration = duration, delay = delay or 0, step = step, done = done, ease = ease, maxStep = maxStep })
end

-- Arrive (docs/DESIGN.md): fade in while sliding up 6 units into place over 350 ms. The frame must be placed with a
-- single anchor point.
function Motion.Rise(frame, delay)
	local origin = origins[frame]
	if not origin then
		origin = { frame:GetPoint(1) }
		origins[frame] = origin
	end
	local point, relativeTo, relativePoint, x, y = unpack(origin)
	Motion.Tween(0.35, delay, function(p)
		frame:SetAlpha(p)
		frame:SetPoint(point, relativeTo, relativePoint, x, y - 6 * (1 - p))
	end)
end

-- A frame moved for good (an options section that moves up when rows above it leave): the next Rise reads its new
-- resting anchor.
function Motion.Forget(frame) origins[frame] = nil end

-- Stagger (docs/DESIGN.md): a list arrives 40 ms apart; past the 8th everything comes with the 8th.
function Motion.Stagger(frames, delay)
	for index, frame in ipairs(frames) do Motion.Rise(frame, (delay or 0) + math.min(index - 1, 7) * 0.04) end
end

function Motion.FadeOut(frame, duration, delay, done)
	Motion.Tween(duration, delay, function(p) frame:SetAlpha(1 - p) end, done)
end

-- The strong ease-out of the search's motion v2 (docs/design-audit/2026-09-28-options-search.md): close to
-- cubic-bezier(0.23, 1, 0.32, 1). It answers at once and settles softly; used for enter, move and leave alike.
function Motion.EaseOutStrong(t)
	return 1 - (1 - t) ^ 4
end

-- A tween that replaces the previous one of the same owner and slot: a row that glides again before it arrived, a
-- fade turned around halfway. The older one stops where it is (its done never runs) and the new one starts from
-- wherever the caller reads the value now, so fast input retargets instead of jumping.
-- The replaced record is marked dead and the driver drops it before its next frame (audit #7: the threat orb's level,
-- retargeted up to ten times a second, left its old tweens running to their end).
-- It goes through Motion.Tween, so a harness that drives Tween on its own clock (docs/harness/ahsim.lua) drives Run too;
-- the run's own dead flag guards its step and done there.
local current = setmetatable({}, { __mode = "k" }) -- owner -> slot -> its running run

local function Kill(run)
	run.dead = true
	if run.record then run.record.dead = true end
end

function Motion.Run(owner, slot, duration, delay, step, done, ease, maxStep)
	local slots = current[owner]
	if not slots then
		slots = {}
		current[owner] = slots
	end
	if slots[slot] then Kill(slots[slot]) end
	local run = {}
	slots[slot] = run
	run.record = Motion.Tween(duration, delay, function(p)
		if not run.dead then step(p) end
	end, function()
		-- At its end the slot lets go of it (its closures hold the owner: kept, they would keep the owner).
		if slots[slot] == run then slots[slot] = nil end
		if not run.dead and done then done() end
	end, ease or Motion.EaseOutStrong, maxStep)
	if run.dead and run.record then run.record.dead = true end -- replaced from inside its own first step
	return run.record
end

-- A highlight that moves to another row or picture never travels there (the user 2026-12-17: a glow sliding across far
-- rows passed behind them and looked clipped): it fades out where it is, moves, and fades in at its new place.
-- move() places it; frame is what fades. A hop again before it arrived starts from its present alpha.
function Motion.Hop(owner, slot, frame, move, outTime, inTime)
	local from = frame:GetAlpha() or 1
	Motion.Run(owner, slot, outTime or 0.07, 0, function(p) frame:SetAlpha(from * (1 - p)) end, function()
		move()
		Motion.Run(owner, slot, inTime or 0.12, 0, function(p) frame:SetAlpha(p) end)
	end)
end

-- Stops the owner's running tween in that slot where it is.
function Motion.Stop(owner, slot)
	local slots = current[owner]
	local run = slots and slots[slot]
	if run then
		Kill(run)
		slots[slot] = nil
	end
end

-- Tweens still to run (dead ones not counted), for the harness (docs/harness/motion.lua).
function Motion.ActiveCount()
	local count = 0
	for _, tween in ipairs(active) do
		if not tween.dead then count = count + 1 end
	end
	return count
end

-- Runs the driver as if this many seconds passed, for the harness (docs/harness/dungeons.lua: a click in the middle
-- of a tween).
function Motion.Advance(seconds)
	local run = driver:GetScript("OnUpdate") -- own frame: Motion's driver
	if run and #active > 0 then run(driver, seconds) end
end

-- Every running tween at its end now, its done included, and the ones those start too (a few rounds at most). For
-- the harness (docs/harness/run.lua), which has no frames to run the driver.
function Motion.Finish()
	for _ = 1, 10 do
		if #active == 0 then break end
		local list = active
		active = {}
		for _, tween in ipairs(list) do
			if not tween.dead then
				tween.step(1)
				if tween.done and not tween.dead then tween.done() end
			end
		end
	end
	driver:Hide()
end

-- The locator (options search, "jump"): marks a cell after the page opened on it. The 2-unit accent edge fades in at
-- the cell's left (120), the band grows out of it to the right (280), both hold, then fade together (320): one beat,
-- 1220 ms from its start. It never takes the mouse. With Reduce motion it is information, not decoration: full
-- strength for 1.2 s, then gone without a fade.
-- cell: the frame whose height is marked; from / to: regions whose left / right edges bound it (the cell when nil).
local locator

local function Linear(t) return t end

-- The locator frame (nil before the first jump): the self-test checks a jump marked its row.
function Motion.Locator() return locator end

function Motion.Locate(cell, from, to, delay)
	if not cell then return end
	local Style = ns.Style
	if not locator then
		locator = CreateFrame("Frame")
		locator:EnableMouse(false)
		locator.band = locator:CreateTexture(nil, "OVERLAY")
		locator.band:SetPoint("TOPLEFT")
		locator.band:SetPoint("BOTTOMLEFT")
		locator.edge = locator:CreateTexture(nil, "OVERLAY", nil, 1)
		locator.edge:SetPoint("TOPLEFT")
		locator.edge:SetPoint("BOTTOMLEFT")
		locator.edge:SetWidth(2)
	end
	local r, g, b = Style.Color("accent")
	locator.band:SetColorTexture(r, g, b, 0.16)
	locator.edge:SetColorTexture(r, g, b, 1)
	locator.run = (locator.run or 0) + 1
	local run = locator.run
	locator:SetParent(cell)
	locator:SetFrameLevel(cell:GetFrameLevel() + 20)
	locator:SetAlpha(0)
	locator:Hide()

	-- Measured when it starts (the page has been laid out by then), not when it is asked for.
	local width
	local function Measure()
		local cellLeft = cell:GetLeft()
		local left, right = 0, cell:GetWidth()
		if cellLeft and from and from ~= cell and from:GetLeft() then left = math.max(0, from:GetLeft() - cellLeft - 6) end
		if cellLeft and to and to ~= cell and to:GetRight() then right = math.min(cell:GetWidth(), to:GetRight() - cellLeft + 6) end
		width = math.max(4, right - left)
		locator:ClearAllPoints()
		locator:SetPoint("TOPLEFT", cell, "TOPLEFT", left, 0)
		locator:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", left, 0)
		locator:SetWidth(width)
		locator:Show()
	end

	if Motion.reduced then
		C_Timer.After(delay or 0, function()
			if locator.run ~= run then return end
			Measure()
			locator.band:SetWidth(width)
			locator.edge:SetAlpha(1)
			locator:SetAlpha(1)
			C_Timer.After(1.2, function() if locator.run == run then locator:Hide() end end)
		end)
		return
	end

	local TOTAL = 1.22
	Motion.Tween(TOTAL, delay or 0, function(p)
		if locator.run ~= run then return end
		if p <= 0 then return end
		if not width then Measure() end
		local ms = p * TOTAL * 1000
		local edge = math.min(1, ms / 120)
		local grow = math.min(1, ms / 280)
		local fade = ms > 900 and math.min(1, (ms - 900) / 320) or 0
		locator.edge:SetAlpha(Motion.EaseOutStrong(edge))
		locator.band:SetWidth(math.max(0.1, width * Motion.EaseOutStrong(grow)))
		locator:SetAlpha(1 - Motion.EaseOutStrong(fade))
	end, function()
		if locator.run == run then locator:Hide() end
	end, Linear)
end
