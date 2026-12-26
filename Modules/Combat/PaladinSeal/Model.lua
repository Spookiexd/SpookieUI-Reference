-- Paladin seals, the pure part (2026-12-17; mock-up docs/mockups/paladin-seal-v2 approved that day; facts
-- docs/research/2026-12-16-paladin-seal-display.md; build notes docs/research/2026-12-17-paladin-seal-build.md).
-- No frames, no events, no game calls: the spell tables, the geometry of the arc (in UI units round the circle's centre,
-- y up), the light's sparks as the mock-up computes them, the "next button" (which call the rotation makes now) and the
-- mock-up's own fight, played by the preview. Read by Seal.lua (the state), Display.lua (the frames) and the harness.
local _, ns = ...

local M = {}
ns.PaladinSealModel = M

--------------------------------------------------------------------------------
-- Spells (research 2.1, the client's tables, build 1.60.1.71309). Matched by id, never by name: other spells share the
-- seals' names. No faction or race limits: one list serves Alliance and Undead paladins.
--------------------------------------------------------------------------------

-- kind -> { name (the mock-up's short word), color (0-255), ids (every rank, lowest first), echo (its Echo's id) }
M.KINDS = {
	r = { name = "Righteousness", color = { 255, 196, 56 }, ids = { 20154, 21084, 20287, 20288, 20289, 20290, 20291, 20292, 20293 }, echo = 1311704 },
	c = { name = "Command", color = { 255, 132, 32 }, ids = { 20375, 20915, 20918, 20919, 20920 }, echo = 1311703 },
	u = { name = "Crusader", color = { 255, 172, 104 }, ids = { 21082, 20162, 20305, 20306, 20307, 20308 } },
	l = { name = "Light", color = { 255, 236, 140 }, ids = { 20165, 20347, 20348, 20349 }, echo = 1328198 },
	w = { name = "Wisdom", color = { 58, 146, 255 }, ids = { 20166, 20356, 20357 }, echo = 1328206 },
	j = { name = "Justice", color = { 176, 200, 255 }, ids = { 20164 }, echo = 1311705 },
	f = { name = "Fury", color = { 255, 70, 28 }, ids = { 20163, 20419, 20421, 20422, 20423, 1311649, 1311656 }, echo = 1311701 },
	m = { name = "Martyrdom", color = { 184, 112, 255 }, ids = { 407798 } },
	-- the two calls that are no seal
	jd = { name = "Judgement", color = { 255, 222, 110 }, ids = { 20271 } },
	hm = { name = "Hammer of Wrath", color = { 255, 196, 70 }, ids = { 24275, 24274, 24239 } },
}
M.SEAL_KINDS = { "r", "c", "u", "l", "w", "j", "f", "m" } -- (the order of the slots and the tests)
M.ECHO_KINDS = { "r", "c", "l", "w", "j", "f" }           -- the seals with an Echo (no Crusader, no Martyrdom)
M.SHIELD = { 20925, 20927, 20928 }                         -- Holy Shield, 10 s, 4 charges
M.UNSEALED = 1310735                                       -- Unsealed Wrath, the talent that stores copies
M.SEAL_TIME, M.SHIELD_TIME, M.ECHO_TIME = 30, 10, 15
M.GCD = 1.5
M.EMBER, M.PALE = { 255, 64, 18 }, { 112, 186, 255 }

-- id -> kind, for the seals; id -> kind of the seal an Echo copies
M.SEAL_OF, M.ECHO_OF, M.SHIELD_ID = {}, {}, {}
for _, kind in ipairs(M.SEAL_KINDS) do
	for _, id in ipairs(M.KINDS[kind].ids) do M.SEAL_OF[id] = kind end
	if M.KINDS[kind].echo then M.ECHO_OF[M.KINDS[kind].echo] = kind end
end
for _, id in ipairs(M.SHIELD) do M.SHIELD_ID[id] = true end
M.JUDGEMENT = 20271

-- The twist (forever-sim's best retribution rotation, ui/specs/paladin/retribution default and uw_sor_sof): build copies
-- with the home seal, swap to the spender before the next swing (that hit releases them), swap back after that one hit.
-- Judgement of Fury taunts, so no Judgement under Fury.
M.PAIRS = {
	c = { spend = "r", build = 3 }, -- Command x3 -> Righteousness x1
	r = { spend = "f", build = 3 }, -- Righteousness x3 -> Fury x1
}

--------------------------------------------------------------------------------
-- Geometry (the mock-up's const I, R, SPAN, ... in UI units; its canvas y runs down, ours up)
--------------------------------------------------------------------------------

M.R, M.SPAN, M.TH = 120, 52 * math.pi / 180, 12
M.CXO, M.CYO = -30, 14       -- the left circle's centre from the character's middle (the right one mirrored)
M.COL = -95                  -- the left edge of the column inside the arc
M.IC = 22                    -- the seal's icon
M.MID = M.COL + 13           -- the icon's and the number's middle
M.NUM_Y = 21                 -- the number above the icon
M.STEP, M.PIP_X0, M.PIP_Y = 7.4, M.COL + 2.8, -18.5 -- the stored copies, under the icon
M.LIFE_X, M.LIFE_Y, M.LIFE_W, M.LIFE_H = M.COL, -24.6, 21, 2.2 -- the copies' 15 s line
M.NX, M.NS = -41, 29         -- the next button
M.NAME_X, M.NAME_Y = -47, -35.5
M.KEY_X, M.KEY_Y = M.NX + 9.5, 9
M.CHEV_X = { -66.3, -63.5 }  -- the two blinking chevrons between the column and the next button
-- The textures' frame (docs/tools/make-paladin-seal-art.js): x -160..-32, y -128..128, 2 texels a unit.
M.TEX_L, M.TEX_R, M.TEX_B, M.TEX_T = -160, -32, -128, 128

-- The arc's thickness at s (0 = bottom tip, 1 = top tip).
function M.Wide(s)
	local v = math.sin(math.pi * s)
	if v < 0 then v = 0 end
	return M.TH * v ^ 0.85
end
-- A point of the arc at s, off units outward (left side, y up); also its angle.
function M.At(s, off)
	local a = math.pi + M.SPAN - 2 * M.SPAN * s
	local r = M.R - M.Wide(s) / 2 + (off or 0)
	return math.cos(a) * r, math.sin(a) * r, a
end
-- The swing line's point at s (radius R + 7).
function M.Out(s)
	local a = math.pi + M.SPAN - 2 * M.SPAN * s
	return math.cos(a) * (M.R + 7), math.sin(a) * (M.R + 7)
end
-- The pip i (0-based) of the stored copies: its middle.
function M.PipX(i) return M.PIP_X0 + i * M.STEP end

-- The mock-up's rnd(): a fixed noise, the same in every frame for the same n.
function M.Rnd(n)
	local v = math.sin(n * 127.1 + 311.7) * 43758.5453
	return v - math.floor(v)
end

local function Clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
M.Clamp = Clamp
function M.Mix(a, b, t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t } end

-- The light's look for seconds left of a length (parts() in the mock-up): left (0-1, how much of the arc is lit), urge
-- (0-1, the ember warning of the last 5 s, pulsing), beat (the light's pulse), color (the seal's toward ember), flash
-- (the band that runs up a fresh seal, 0..1.1, or nil). calm: no warning (Holy Shield).
function M.Look(sec, dur, color, time, born, calm)
	local left = Clamp(sec / dur, 0, 1)
	local u = calm and 0 or Clamp((5 - sec) / 0.6, 0, 1)
	local look = {
		left = left,
		u = u,
		urge = u * (0.65 + 0.35 * math.sin(time * 8.8)),
		beat = u > 0 and (0.78 + 0.3 * math.sin(time * 8.8)) or 1,
		color = M.Mix(color, M.EMBER, u),
	}
	local age = born and (time - born) or 9
	look.flash = age < 0.75 and (age / 0.75 * 1.1) or nil
	return look
end

--------------------------------------------------------------------------------
-- Sparks (sparks() in the mock-up): soft motes that leave the light and drift, small stars that twinkle in it, embers
-- that fall from its end. Fills out (reused): out[i] = { kind = "mote" | "star" | "ember", x, y, r, a, turn }, and the
-- count. Left side, y up.
--------------------------------------------------------------------------------

M.MOTES, M.STARS, M.EMBERS = 22, 7, 8
local floor, sin, pi = math.floor, math.sin, math.pi
local function Put(out, n, kind, x, y, r, a, turn)
	local s = out[n]
	if not s then s = {} out[n] = s end
	s.kind, s.x, s.y, s.r, s.a, s.turn = kind, x, y, r, a, turn or 0
end
function M.Sparks(left, time, out)
	local Rnd, n = M.Rnd, 0
	if left >= 0.02 then
		for i = 0, M.MOTES - 1 do
			local life = 1.5 + Rnd(i) * 1.7
			local t = time / life + Rnd(i + 50)
			local k = floor(t)
			local f = t - k
			local s = Rnd(i * 7 + k * 3.1) * left
			local side = Rnd(i + k * 1.7) < 0.72 and 1 or -0.35
			local way = (5 + Rnd(i * 3 + k) * 17) * side
			local x, y = M.At(s, M.Wide(s) * 0.3 * side + way * f)
			local a = sin(pi * math.min(1, f * 1.05)) * (0.35 + 0.65 * Rnd(i * 5 + k))
			n = n + 1
			Put(out, n, "mote", x + sin(f * 5 + i) * 1.6, y + f * (7 + 9 * Rnd(i + 9)), 1.7 + Rnd(i * 11 + k) * 2.6, a)
		end
	end
	for i = 0, M.STARS - 1 do
		local life = 0.9 + Rnd(i + 20) * 1.1
		local t = time / life + Rnd(i + 70)
		local k = floor(t)
		local f = t - k
		local s = 0.05 + Rnd(i * 13 + k * 5.3) * (left - 0.07)
		if s >= 0.04 and s <= left then
			local x, y = M.At(s, (Rnd(i + k) - 0.5) * M.Wide(s) * 0.8)
			local a = sin(pi * f) ^ 2
			n = n + 1
			Put(out, n, "star", x, y, (3.2 + Rnd(i * 3 + k * 2) * 4.6) * (0.5 + 0.5 * a), a * 0.95, Rnd(i + k) * 0.5)
		end
	end
	for i = 0, M.EMBERS - 1 do
		local life = 0.7 + Rnd(i + 33) * 0.6
		local t = time / life + Rnd(i + 90)
		local k = floor(t)
		local f = t - k
		local x, y = M.At(left, (Rnd(i + k * 2) - 0.5) * M.Wide(left) * 0.7)
		local way = 8 + Rnd(i * 2 + k) * 12
		n = n + 1
		Put(out, n, "ember", x + (Rnd(i * 9 + k) - 0.72) * way * f, y + way * 0.5 * f - 16 * f * f, 1.1 + Rnd(i + k * 4) * 1.3, (1 - f) * 0.85)
	end
	return n
end

--------------------------------------------------------------------------------
-- The next button: which call the rotation makes now. st (all plain, or nil where the game said nothing plain):
--   now, inCombat, targetOk (an enemy you can attack: true only when the game said so plainly)
--   seal        { kind, start, dur } (the cast clock) or nil
--   home        the seal copies are built with (the last seal cast that was no spend), or nil
--   talent      Unsealed Wrath known
--   known       kind -> true for the seals, "jd" and "hm" you know
--   counts      kind -> stored copies of that seal (plain), or nil when the game said nothing plain
--   judgeReadyAt  when Judgement is ready (GetTime seconds), or nil unknown
--   manaBoth    false: not enough mana for the swap and the swap back (blocks the swap); true or nil (unknown): go.
--               (UnitPower is secret on the live client: unknown must not block, the review of 2026-12-17)
--   hammerUsable, hammerInRange  true / false / nil
--   swing       { start, dur } of the last melee swing, or nil
-- Returns call (a kind of M.KINDS: "jd", "hm" or the seal to cast) or nil, and gate: when the copies are not readable,
-- the engine gate that may show the call by itself ("c-build", "c-spend", "r-build", "r-spend"), else nil; and why (a
-- short word for the recorder and the tests).
--------------------------------------------------------------------------------

function M.Decide(st)
	local seal = st.seal
	if not seal or not st.inCombat then return nil, nil, "calm" end
	if seal.start + seal.dur <= st.now then return nil, nil, "no seal" end
	local known = st.known or {}
	-- 1 Judgement first, under any seal but Fury (it taunts), when it is ready and the target can be hit
	if known.jd and seal.kind ~= "f" and st.targetOk == true and st.judgeReadyAt and st.now >= st.judgeReadyAt then
		return "jd", nil, "judgement ready"
	end
	-- 2 Hammer of Wrath right after a swing (never holding the next one back)
	local swing = st.swing
	local since = swing and (st.now - swing.start) or nil
	if known.hm and st.hammerUsable == true and st.hammerInRange == true and since and since >= 0 and swing.dur > 0
		and since <= 0.7 * swing.dur then
		return "hm", nil, "hammer after swing"
	end
	-- 3 the twist, only with the talent and both seals of the pair known
	if not st.talent then return nil, nil, "no talent" end
	local home = st.home
	local pair = home and M.PAIRS[home]
	if not pair then return nil, nil, "no pair" end
	local spend = pair.spend
	if not (known[home] and known[spend]) then return nil, nil, "pair unknown" end
	local counts = st.counts
	if seal.kind == home then
		if st.manaBoth == false then return nil, nil, "no mana" end
		-- Judgement before the swap: wait while it comes back before the next swing and the swap's global cooldown
		if known.jd and st.judgeReadyAt and swing then
			local toSwing = math.max(0, swing.start + swing.dur - st.now)
			if st.judgeReadyAt - st.now < toSwing + M.GCD then return nil, nil, "judgement soon" end
		end
		local have = counts and counts[home]
		if have == nil then return nil, home .. "-build", "copies unknown" end
		if have >= pair.build then return spend, nil, "copies full" end
		return nil, nil, "building"
	elseif seal.kind == spend then
		local have = counts and counts[spend]
		if have == nil then return nil, home .. "-spend", "copies unknown" end
		if have >= 1 then return home, nil, "spent" end
		return nil, nil, "waiting for the hit"
	end
	return nil, nil, "other seal"
end

-- The home seal after a seal cast: a cast of the home's spender keeps the home (the twist), any other cast is the new home.
function M.NextHome(home, cast)
	local pair = home and M.PAIRS[home]
	if pair and cast == pair.spend then return home end
	return cast
end

--------------------------------------------------------------------------------
-- The mock-up's fight (fight() in src.html): a 3.5 s weapon, again and again, every 21.5 s. For the preview, Test mode
-- and the uisim shots, never for the real display. A = the home seal ("c" or "r"). Returns { k, sec, full, next =
-- { k, age, key } or nil, swing (0-1), life (0-1), born (seconds since the seal came, while under .75), say }.
--------------------------------------------------------------------------------

local DAY, SPEED, FIRST = 21.5, 3.5, 1
function M.Fight(e, A)
	A = A or "c"
	local B = M.PAIRS[A] and M.PAIRS[A].spend or "r"
	local t = e % DAY
	local function hit(n) return FIRST + n * SPEED end
	local done = floor((t - FIRST) / SPEED)
	local swing = ((t - FIRST) / SPEED % 1 + 1) % 1
	local k, since, full, nx = A, t + 4, Clamp(done + 1, 0, 3), nil
	local nA, nB = M.KINDS[A].name, M.KINDS[B].name
	local say = nA .. " is up. Every hit stores a copy."
	local last = hit(math.min(2, done))
	if t >= 5.8 and t < 7.2 then nx = { k = "jd", age = t - 5.8, key = "1" } say = "Judgement is ready. Use it first, while the right seal is up." end
	if t >= hit(2) and t < 9.8 then nx = { k = B, age = t - hit(2), key = "3" } say = "Three copies. Swap to " .. nB .. " before the next hit." end
	if t >= 9.8 then k = B since = t - 9.8 say = nB .. " is up. The coming hit releases all three." end
	if t >= hit(3) then full = 0 last = nil nx = { k = A, age = t - hit(3), key = "2" } say = "All three released! Back to " .. nA .. "." end
	if t >= 12.9 then k = A since = t - 12.9 nx = nil full = 0 say = nA .. " is up again. Start over." end
	if t >= hit(4) then full = math.min(3, done - 3) last = hit(done) end
	if t >= hit(4) + 0.12 and t < 16.9 then nx = { k = "hm", age = t - hit(4) - 0.12, key = "4" } say = "The target is under 20 %. Hammer of Wrath, right after a hit." end
	return {
		k = k, sec = math.max(0.1, 30 - since * 1.5), full = full, next = nx, swing = swing, say = say,
		life = (full > 0 and last ~= nil) and math.max(0.02, 1 - (t - last) / 15) or 0,
		home = A, born = since < 0.75 and since or nil,
	}
end

-- The mock-up's four moments and Holy Shield (FOUR), at a time t: the same fields as Fight, shield = { sec, full } for
-- the Holy Shield arc on the other side.
M.STILLS = {
	judgement = function(t) return { k = "c", home = "c", sec = 19 - t % 6, full = 2, life = 0.8, swing = 0.35 + t % 2 * 0.25, next = { k = "jd", age = 1 + t % 6, key = "1" } } end,
	swap = function(t) return { k = "c", home = "c", sec = 15 - t % 5, full = 3, life = 0.9, swing = t % 3.5 / 3.5, next = { k = "r", age = 0.3 + t % 3.5, key = "3" } } end,
	hammer = function(t) return { k = "c", home = "c", sec = 24 - t % 6, full = 1, life = 0.9, swing = t % 3.5 / 3.5, next = { k = "hm", age = 0.3 + t % 3.5, key = "4" } } end,
	low = function(t) return { k = "c", home = "c", sec = 4.9 - t % 4.6, full = 1, life = 0.5, swing = t % 3.5 / 3.5, next = { k = "c", age = 1 + t % 4.6, key = "2" } } end,
	shield = function(t) return { k = "w", home = "w", sec = 24 - t % 8, full = 0, nopips = true, shield = { sec = 9.6 - t % 8, full = 4 - floor(t % 8 / 2.2) } } end,
}
M.STILL_ORDER = { "judgement", "swap", "hammer", "low", "shield" }
