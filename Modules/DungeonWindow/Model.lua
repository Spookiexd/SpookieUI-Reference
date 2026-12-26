-- Dungeon run window, the pure half (docs/mockups/dungeon-run-v4, approved 2026-12-17; facts
-- docs/research/2026-12-16-dungeon-run-window.md): a dungeon's boss list, where each portrait and loot slot stands, the
-- loot's order, the lockout count and its words. No frames, no events: Run.lua feeds the state, Window.lua draws it, the
-- harness (docs/harness/dungeonwindow.lua) checks these against the mock-up's numbers.
local _, ns = ...

local M = {}
ns.DungeonWindowModel = M

-- Every duration and delay of motion.md is x4 (the user 2026-12-17: "..."): one constant.
M.SLOW = 4
M.HOUR = 3600
M.LIMIT = 5           -- instances an hour (Blizzard's hotfix of 20 Nov 2026)
M.RUN_PACE = 12 * 60  -- "ahead / behind" = against 5 an hour at 12 min a run (the user 2026-12-16)
M.STAY = 120          -- the window stays this long after you leave
M.GRACE = 15 * 60     -- a walk out and back in within this is the same run (Modules/Guide/DungeonRuns.lua's grace)
M.MAX_ROW = 6         -- portraits a row at most

-- Names /targetexact needs where ours differ (research section 4, "Names that will not work in /targetexact").
M.TARGET_NAME = {
	["Kirtonos"] = "Kirtonos the Herald", ["Ras Frostwhisperer"] = "Ras Frostwhisper", ["Geilhast"] = "Gelihast",
	["Handler Ashka"] = "War Handler Ashka", ["Overseer Mugg"] = "Overlord Mugg",
}
-- Bosses Wowhead Forever's own npc pages call rare elites (research section 4): the rare look, ticked by their encounter.
M.RARE_BOSS = { [3586] = true, [10558] = true, [10808] = true, [10393] = true, [10809] = true, [255699] = true, [247032] = true, [10584] = true }
-- Models the game's portrait camera shows badly (elementals, crystals: the user's export of 2026-12-17,
-- docs/mockups/portraits): Crystal Fang, Arcane Anomaly, Arcanic Enigma, Mana Wraith, Hydrospawn, Unstable Sentinel,
-- Infurnus, Pyroguard Emberseer, Lord Incendius. They get a framed model.
M.NO_PORTRAIT = { [9755] = true, [129891] = true, [129900] = true, [130220] = true, [5489] = true, [129954] = true, [1070] = true, [2172] = true, [1204] = true }

-- A dungeon's entries for the window, bosses in the data's order then the rares: { id, name, display, rare, encounter,
-- target (the /targetexact name, nil for a group fight whose members' names we do not hold), group }.
function M.Bosses(key)
	local data = ns.Data and ns.Data.Loot and ns.Data.Loot[key]
	local out = {}
	if not data then return out end
	local function Add(boss, rare)
		local group = type(boss.members) == "table" and #boss.members > 0
		local name = type(boss.name) == "string" and boss.name or "?"
		out[#out + 1] = { id = boss.id, name = name, display = boss.display, rare = rare or (boss.id and M.RARE_BOSS[boss.id]) or false,
			encounter = boss.encounter, members = boss.members, group = group, target = not group and (M.TARGET_NAME[name] or name) or nil }
	end
	for _, boss in ipairs(data.bosses or {}) do if type(boss) == "table" then Add(boss, false) end end
	for _, rare in ipairs(data.rares or {}) do if type(rare) == "table" then Add(rare, true) end end
	return out
end

-- The entry an npc id names (a boss, a group's member, a rare), or nil.
function M.IndexOfNpc(list, npc)
	if type(npc) ~= "number" then return nil end
	for i, b in ipairs(list) do
		if b.id == npc then return i end
		for _, member in ipairs(b.members or {}) do if member == npc then return i end end
	end
	return nil
end

-- The entry an encounter's name names (its encounter field, else its name), case ignored.
function M.IndexOfName(list, name)
	if type(name) ~= "string" then return nil end
	local lower = name:lower()
	for i, b in ipairs(list) do
		local encounter = type(b.encounter) == "string" and b.encounter or b.name
		if encounter:lower() == lower or b.name:lower() == lower then return i end
	end
	return nil
end

-- Rows: at most 6, as even as the count allows (7 -> 4+3, 9 -> 5+4, 13 -> 5+4+4), short rows centred (the user
-- 2026-12-17: whatever the number, never ugly).
function M.RowsOf(n, most)
	most = math.max(1, math.min(M.MAX_ROW, most or M.MAX_ROW))
	local rows = math.max(1, math.ceil(n / most))
	local out, left = {}, n
	for r = rows, 1, -1 do
		local k = math.ceil(left / r)
		out[#out + 1] = k
		left = left - k
	end
	return out
end

-- Where each portrait's box stands inside the tiles block: { x, y } of its top left, and the block's height.
-- size: the disc (32 in the window, 28 docked), gap: between discs in a row (5 / 6), rowGap (7 / 6), width: the block's
-- inner width (the window less its padding), top / bottom padding.
function M.TilePlaces(n, size, gap, rowGap, width, top, bottom)
	local places = {}
	-- as many a row as fit with their rings (3 outside each disc) inside the width (the self-test 2026-12-18: Zul'Farrak's
	-- six a row reached past the window's edge once the gap grew to 11 in 0.99.541)
	local fit = math.floor((width - 6 + gap) / (size + gap))
	local rows = n > 0 and M.RowsOf(n, fit) or {}
	local y = top
	local i = 0
	for r, k in ipairs(rows) do
		local used = k * size + (k - 1) * gap
		local x = math.floor((width - used) / 2 + 0.5)
		for c = 1, k do
			i = i + 1
			places[i] = { x = x + (c - 1) * (size + gap), y = y }
		end
		y = y + size + (r < #rows and rowGap or 0)
	end
	return places, (#rows > 0 and y or top) + bottom
end

-- The two loot looks, in window units (live.js MODE): the viewport's left / top / width, the padding round it, where
-- slot k goes, the shown height of n slots (3 rows at most, then it scrolls) and the full height.
M.MODE = {
	icons = { vp = { 12, 8, 220 }, pad = 17, row = 28, per = 8,
		pos = function(k) return ((k - 1) % 8) * 28, math.floor((k - 1) / 8) * 28 end,
		lane = function(k) return math.floor((k - 1) / 8) end,
		h = function(n) if n <= 0 then return 0 end return math.min(math.ceil(n / 8), 3) * 28 - 4 end,
		full = function(n) if n <= 0 then return 0 end return math.ceil(n / 8) * 28 - 4 end },
	names = { vp = { 9, 7, 226 }, pad = 16, row = 21, per = 1,
		pos = function(k) return 0, (k - 1) * 21 end,
		lane = function() return 0 end,
		h = function(n) return math.min(n * 21, 136) end,
		full = function(n) return n * 21 end },
}

-- The loot's order, as Spookie Farming's tracker sorts its slots (Modules/Farming/Tracker.lua Slots): most worth first,
-- then the larger count, then the item id; quest items last. worth(id, n) -> copper or nil, quest(id) -> bool.
function M.SortLoot(counts, worth, quest)
	local ids, rank = {}, {}
	for id, n in pairs(counts) do
		ids[#ids + 1] = id
		rank[id] = quest(id) and -1 or (worth(id, n) or 0)
	end
	table.sort(ids, function(a, b)
		if rank[a] ~= rank[b] then return rank[a] > rank[b] end
		if counts[a] ~= counts[b] then return counts[a] > counts[b] end
		return a < b
	end)
	return ids
end

-- The longest run of the old order that can stay in order (indices into list), for a loot batch: the slots outside it
-- would have to pass a neighbour, so they fade out and in instead of sliding (motion.md "New loot", phase A).
function M.LongestKept(list)
	local n = #list
	local len, prev = {}, {}
	local best = 0
	for i = 1, n do
		len[i], prev[i] = 1, 0
		for j = 1, i - 1 do
			if list[j] < list[i] and len[j] + 1 > len[i] then len[i], prev[i] = len[j] + 1, j end
		end
		if best == 0 or len[i] > len[best] then best = i end
	end
	local keep = {}
	local i = best
	while i and i > 0 do keep[i] = true i = prev[i] end
	return keep
end

-- One loot batch's plan (live.js loot()): from the old order to the new one in mode m. Returns hop (ids that fade out
-- and in: a new row, or they would pass a neighbour), slides (ids that keep row and order and move), fresh (new ids),
-- and the phase times in ms (base, before SLOW): tA (fade out ends), tC (the arrivals start).
function M.PlanBatch(old, new, mode, grow)
	local M_ = M.MODE[mode]
	local oldIdx, newIdx = {}, {}
	for k, id in ipairs(old) do oldIdx[id] = k end
	for k, id in ipairs(new) do newIdx[id] = k end
	local hop, byLane = {}, {}
	for _, id in ipairs(old) do
		if newIdx[id] then
			local lane = M_.lane(oldIdx[id])
			if lane ~= M_.lane(newIdx[id]) then hop[id] = true
			else
				byLane[lane] = byLane[lane] or {}
				table.insert(byLane[lane], id)
			end
		end
	end
	for _, ids in pairs(byLane) do
		table.sort(ids, function(a, b) return oldIdx[a] < oldIdx[b] end)
		local seq = {}
		for i, id in ipairs(ids) do seq[i] = newIdx[id] end
		local keep = M.LongestKept(seq)
		for i, id in ipairs(ids) do if not keep[i] then hop[id] = true end end
	end
	local slides, fresh = {}, {}
	for _, id in ipairs(old) do if newIdx[id] and not hop[id] and oldIdx[id] ~= newIdx[id] then slides[#slides + 1] = id end end
	for _, id in ipairs(new) do if not oldIdx[id] then fresh[#fresh + 1] = id end end
	local tA = next(hop) and 80 or 0
	local tB = #slides > 0 and tA + 160 or tA
	local tC = math.max(tB, grow and 100 or 0)
	return { hop = hop, slides = slides, fresh = fresh, tA = tA, tC = tC, oldIdx = oldIdx, newIdx = newIdx }
end

--------------------------------------------------------------------------------
-- Instances an hour: our own count (research section 2: 5 an hour is proven, shared or per dungeon is not)
--------------------------------------------------------------------------------

-- entries: { { t = seconds, name = dungeon name or nil (not seen) }, ... } oldest first. Drops what is older than an hour.
function M.Prune(entries, now)
	for i = #entries, 1, -1 do
		local e = entries[i]
		if type(e) ~= "table" or type(e.t) ~= "number" or now - e.t >= M.HOUR then table.remove(entries, i) end
	end
	table.sort(entries, function(a, b) return a.t < b.t end)
	return entries
end

-- Seconds until the next instance is free when all five are used, else nil.
function M.NextFree(entries, now)
	if #entries < M.LIMIT then return nil end
	return math.max(0, entries[#entries - M.LIMIT + 1].t + M.HOUR - now)
end

-- Seconds of slack against 5 an hour at 12 min a run: the next runs taken at 12 min each from now, the least room any of
-- them has before the hour of the entry five before it is up. Positive: ahead (no waiting); negative: behind. nil with
-- fewer than two entries (nothing to measure).
function M.Pace(entries, now)
	local n = #entries
	if n < 2 then return nil end
	local least
	for m = math.max(1, M.LIMIT + 1 - n), M.LIMIT do
		local before = n + m - M.LIMIT
		if before >= 1 and before <= n then
			local slack = now + m * M.RUN_PACE - (entries[before].t + M.HOUR)
			if not least or slack < least then least = slack end
		end
	end
	return least
end

-- m:ss under an hour; from an hour "1h 16m" (report 20261218-030350: "...").
function M.Clock(seconds)
	seconds = math.max(0, math.floor(seconds + 0.5))
	if seconds >= 3600 then return ("%dh %02dm"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60)) end
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function Minutes(seconds) return math.floor(math.abs(seconds) / 60 + 0.5) end

-- The marks row's short word: "4 min ahead" / "3 min behind" / "Next in 2:14" / "" (live.js paceText).
function M.MarkWord(entries, now)
	local wait = M.NextFree(entries, now)
	if wait then return "Next in " .. M.Clock(wait), "full" end
	local pace = M.Pace(entries, now)
	if not pace then return "", nil end
	if pace >= 0 then return Minutes(pace) .. " min ahead", "ahead" end
	return Minutes(pace) .. " min behind", "behind"
end

-- The list's one line, plain (the user 2026-12-17: the texts exactly):
--   "..." / "All 5 used. Next one free in 2:14." / "Locked out at 21:15. Free again at 21:21."
-- Returns the bold part, the rest, and "no" when it is the red lockout line.
function M.ListLine(entries, now, lockedAt, clockText)
	local wait = M.NextFree(entries, now)
	if lockedAt and wait and wait > 0 then
		return "Locked out at " .. clockText(lockedAt) .. ".", " Free again at " .. clockText(now + wait) .. ".", "no"
	end
	if wait then return "All 5 used.", " Next one free in " .. M.Clock(wait) .. "." end
	local used = #entries
	local head = used .. " of 5 used."
	local pace = M.Pace(entries, now)
	if not pace then return head, "" end
	if pace >= 0 then return head, " " .. Minutes(pace) .. " min ahead: no waiting." end
	return head, " " .. Minutes(pace) .. " min behind: you may have to wait."
end

-- The reset's chat lines (the user 2026-12-16): the first always, the second with 2 or fewer left.
function M.ResetLines(name, entries, now)
	local lines = { ("%s has been reset."):format(name) }
	local used = #entries
	if M.LIMIT - used <= 2 and used > 0 then
		-- (the oldest of the hour frees first: "next ready" is when one more comes back)
		local free = math.max(0, entries[1].t + M.HOUR - now)
		lines[2] = ("%d/5 instances spent this hour, next ready in %d min."):format(used, math.ceil(free / 60))
	end
	return lines
end

--------------------------------------------------------------------------------
-- Numbers
--------------------------------------------------------------------------------

-- "45.2k" (live.js fmtXP); "0" under 100.
function M.ShortXP(v)
	if not v or v < 100 then return "0" end
	return ("%.1fk"):format(v / 1000)
end

-- The coin parts of a copper amount the window shows: gold and silver (live.js fmtG), or gold alone at 1 gold and up
-- for a rate (fmtR). Returns a list of { digits, "g" | "s" | "c" }.
function M.CoinParts(copper, rate)
	copper = math.max(0, math.floor((copper or 0) + 0.5))
	if rate then
		if copper >= 10000 then return { { tostring(math.floor(copper / 10000 + 0.5)), "g" } } end
		return { { tostring(math.floor(copper / 100 + 0.5)), "s" } }
	end
	local g, s = math.floor(copper / 10000), math.floor(copper / 100) % 100
	local out = {}
	if g > 0 then out[#out + 1] = { tostring(g), "g" } end
	out[#out + 1] = { tostring(s), "s" }
	return out
end

-- An escape-free plain coin text for chat-like places ("5g 4s").
function M.CoinText(copper)
	local parts = M.CoinParts(copper)
	local out = {}
	for _, p in ipairs(parts) do out[#out + 1] = p[1] .. p[2] end
	return table.concat(out, " ")
end
