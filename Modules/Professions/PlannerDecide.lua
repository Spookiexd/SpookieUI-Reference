-- Profession planner: what to do now (2026-12-16, docs/research/2026-12-16-planner-root-causes.md section 9). Pure, as
-- Route.lua: no frame, no event, no call into the game. E.Decide(run, f) reads the kept route and the facts it is handed
-- and returns ONE errand. No window is a fact: an open Auction House, vendor or mailbox can never change the errand
-- (docs/harness/plannerdrive.lua opens and closes every window at every errand). What the key does about the errand at this
-- moment - walk, talk, buy - is PlannerRun.lua's, and it can never answer with another errand.
--
-- A route is cut into rounds (Route.lua R.Rounds). A round in order:
--   unlearn (before all of it) two main professions and the route's is neither: the player unlearns one by hand
--   shop    one Auction House list: the round's materials, the raw materials of what it makes itself, the tools, the
--           patterns sold there - less what is owned (bags, bank, mail, on its way)
--   mail    what the next crafts use, in the order they use it, and no more than the bags have room for (E.Load)
--   bank    the same out of the bank
--   train   the rank and every recipe of this visit
--   learn   a pattern out of the bags        pattern   a pattern from its vendor
--   vendor  the goods only a vendor sells
--   craft   the round's steps in order
--   room    too little room for even the next craft: how many slots to free
--   wait    nothing can be done: what is missing
-- run.flow keeps where the round stands: { round, list (the shopping lines), load (what to carry now), top }. An errand ends
-- when what it is for is there, never because something else could be done as well. Back only in two cases: out of
-- material (OutOf) and no room.
--
-- f, the facts: full (no room to learn the route's profession), skill, level, free (empty bag slots that take anything), settling (counts on their way between mail and
--   bags), scan (a scan is asked for and can be made); functions of an item: bag, bank, mail, coming (bought, not seen in
--   the mail yet), part (room in stacks already there), unit (what the plan pays for one), listed (the Auction House has a
--   price for it), vendorSells, gone (the
--   Auction House lists none at a price the plan allows), alt (what your alts will mail); bagFor(item) = more empty slots
--   only it may take (a bag of its kind); parcels() = the mail's attachments { { item, count }, ... }; known(spell);
--   how(st) = how a step's recipe is learned ("trainer", "vendor", "ah", nil); req(recipe) = the skill it needs; tools(spell) = { { item, alts }, ... } not owned in the bags;
--   maker(tool, skill) = the line's recipe that makes a tool nobody sells, when that skill is enough; quest(st) = { { item, count }, ... } an unlock quest of
--   a train step needs.
local _, ns = ...
local R = ns.ProfessionRoute

local E = {}
ns.PlannerDecide = E
E.VERSION = 2 -- run.v of a route with rounds

-- The cushion (9.3): a yellow or green craft gives its point only now and then, so how many it takes is a guess. Bought on
-- top, in deviations of that guess, by what ONE craft costs: plenty where it is cheap, almost none where it is dear;
-- pooled per item over the round (the steps' bad luck does not all fall at once). The third number: on a second trip in the
-- same round, where one more walk costs more than the few crafts bought on top.
E.CUSHION = { { 1000, 2, 3 }, { 5000, 1.28, 2.2 }, { 10000, 0.7, 1.5 }, { math.huge, 0.5, 1 } }
E.HANDFUL = 5    -- nobody is sent for fewer units than this, unless the recipe needs fewer
E.TAIL = 15      -- points short at a round's end that the next round's list takes along: the walk to the Auction House is
                 -- made for both (the study said 5; with 12 left the two walks came a few minutes apart)
E.LAST = 2.25      -- the route's last step: a craft and a half on top at least (its square)
E.ONE_MORE = 10000 -- a step with any luck in it gets one craft on top at least, where a craft costs less than this
E.LEFT = 0.25    -- a leftover recipe is made again only where a craft gives its point this often

--------------------------------------------------------------------------------
-- What the steps use
--------------------------------------------------------------------------------

local recipes = {} -- line -> spell -> recipe (R.Recipes parses every string: once a line)
function E.Recipe(line, spell)
	local bySpell = recipes[line]
	if not bySpell then
		bySpell = {}
		for _, r in ipairs(R.Recipes(line)) do bySpell[r.spell] = r end
		recipes[line] = bySpell
	end
	return bySpell[spell]
end

-- The crafts expected from skill a to b with a recipe, and how much that number varies: point by point (the last points of
-- a green stretch take most of the crafts - counted by the share of the points left, a step ran dry near its end).
function E.Span(r, a, b)
	local n, var = 0, 0
	for s = a, b - 1 do
		local p = R.Chance(r, s)
		if p <= 0 then p = 0.05 end -- (past grey: only an old route's step can ask)
		n, var = n + 1 / p, var + (1 - p) / (p * p)
	end
	return n, var
end

local function Stack(id)
	local item = R.Item(id)
	return math.max(1, item and item.stack or 1)
end
local function Deviations(cost, again)
	for _, c in ipairs(E.CUSHION) do if cost < c[1] then return again and c[3] or c[2] end end
	return 0
end

-- A step's materials for `crafts` crafts: { { id, per craft } } - what it makes itself (st.make) as its raw materials.
local function Raw(run, st, r)
	local out, at = {}, {}
	local function Add(id, per)
		if at[id] then at[id][2] = at[id][2] + per else at[id] = { id, per } out[#out + 1] = at[id] end
	end
	for _, rg in ipairs(r.reagents) do
		local m = st.make and st.make[rg[1]]
		local from = m and not m.convert and E.Recipe(m.line or run.line, m.spell)
		if m and m.convert then
			-- (an essence of the other size: 3 lesser make 1 greater, 1 greater makes 3 lesser)
			local greater = false
			for _, pair in ipairs(R.ESSENCES) do if pair[2] == rg[1] then greater = true end end
			Add(m.convert, greater and rg[2] * 3 or rg[2] / 3)
		elseif from then
			for _, x in ipairs(from.reagents) do Add(x[1], rg[2] * x[2] / math.max(1, from.count or 1)) end
		else Add(rg[1], rg[2]) end
	end
	return out
end

-- Everything owned of an item, wherever it is; the one that serves as a tool, if any does.
local function Have(f, id) return f.bag(id) + f.bank(id) + f.mail(id) + f.coming(id) end
E.Have = Have
local function HaveAny(f, tool)
	for _, id in ipairs(tool.alts) do if Have(f, id) > 0 then return id end end
	return nil
end
E.HaveTool = HaveAny

-- The craft steps from the one you are on to the end of round `last`, as far as they are still to be made: { i, st, r,
-- crafts (expected), extra (crafts on top, the step's own cushion), sure (crafts it makes even with luck), raw = { { item,
-- per craft }, ... }, tools, pattern, once (what is needed once: a train step's quest items, the materials of a tool the route has to make itself) }.
function E.Uses(run, f, last, again)
	local out, making = {}, {}
	for i = run.cur or 1, #run.steps do
		local st = run.steps[i]
		if (st.round or 1) > last then break end
		if st.kind == "craft" then
			local r = E.Recipe(run.line, st.spell)
			local from = math.max(f.skill, st.from)
			if r and from < st.to then
				local crafts, var = E.Span(r, from, st.to)
				local raw, cost = Raw(run, st, r), 0
				for _, x in ipairs(raw) do cost = cost + x[2] * (f.unit(x[1]) or 0) end
				local z = Deviations(cost, again)
				local luck = var * z * z
				if var > 0.2 and cost < E.ONE_MORE then luck = math.max(luck, 1) end
				-- (the route's last step takes what the ones before it fell short of, and no list comes after it)
				if i == #run.steps and cost < E.ONE_MORE then luck = math.max(luck, E.LAST) end
				-- (what it makes for a later step is counted on only as far as luck cannot take it away: a lucky stretch makes fewer
				-- - 66 Rough Grinding Stones where 74 were expected, and the boots after it ran dry)
				local sure = math.max(st.to - from, crafts - Deviations((f.unit(r.out) or 0) * math.max(1, r.count or 1)) * math.sqrt(var))
				local u = { i = i, st = st, r = r, crafts = crafts, sure = sure, var = luck, extra = math.sqrt(luck), raw = raw, tools = f.tools(st.spell),
					pattern = not f.known(st.spell) and r.recipeItem and r.recipeItem > 0 and r.recipeItem or nil }
				-- (an enchanter's rod: nobody sells it, a recipe of the line makes it)
				for _, tool in ipairs(u.tools) do
					local maker = not making[tool.item] and not E.HaveTool(f, tool) and f.maker(tool, from) or nil
					if maker then
						making[tool.item] = true
						u.once = u.once or {}
						for _, rg in ipairs(maker.reagents) do u.once[#u.once + 1] = { rg[1], rg[2] } end
					end
				end
				out[#out + 1] = u
			end
		elseif st.kind == "train" then
			local quest = f.quest(st)
			if quest and #quest > 0 then out[#out + 1] = { i = i, st = st, raw = {}, once = quest } end
		end
	end
	return out
end

-- What those steps need of each item: need[item] = { mean, var, per, want }, and the items in the order they are first
-- used. What an earlier step of the route makes is used by the later ones, not bought (Fire Oil, 0.99.417). again: a second
-- trip in the round, with more on top.
function E.Need(run, f, last, again)
	local need, order, made = {}, {}, {}
	for _, u in ipairs(E.Uses(run, f, last, again)) do
		for _, x in ipairs(u.raw) do
			local id, units = x[1], x[2] * u.crafts
			local own = math.min(units, made[id] or 0)
			if own > 0 then made[id] = made[id] - own units = units - own end
			local n = need[id]
			if not n then n = { mean = 0, var = 0, per = x[2] } need[id] = n order[#order + 1] = id end
			n.mean, n.per = n.mean + units, math.max(n.per, x[2])
			if units > 0 then n.var = n.var + x[2] * x[2] * u.var end
		end
		for _, q in ipairs(u.once or {}) do
			if not need[q[1]] then need[q[1]] = { mean = 0, var = 0, per = q[2] } order[#order + 1] = q[1] end
			need[q[1]].mean = need[q[1]].mean + q[2]
		end
		if u.r then made[u.r.out] = (made[u.r.out] or 0) + u.sure * math.max(1, u.r.count or 1) end
	end
	for _, n in pairs(need) do n.want = math.ceil(n.mean + math.sqrt(n.var) - 1e-6) end
	return need, order
end

-- The units of each item a whole route uses, before what you own ({ [item] = units }, items in order of use): what your
-- alts could mail (Planner.lua PL.AltSend). No cushion: what is asked of another character is what the route expects.
local NOTHING = {}
local PLAIN = { skill = 0, unit = function() return 0 end, known = function() return true end, tools = function() return NOTHING end, maker = function() return nil end }
function E.RouteNeed(line, steps, quest)
	PLAIN.quest = quest or function() return nil end
	local need, order = E.Need({ line = line, steps = steps, cur = 1 }, PLAIN, math.huge)
	local out = {}
	for id, n in pairs(need) do out[id] = math.ceil(n.mean - 1e-6) end
	return out, order
end

--------------------------------------------------------------------------------
-- Errand 1: the round's shopping list
--------------------------------------------------------------------------------

-- The lines: { id, want (owned in all when the line is done), n (to buy now), tool | pattern }. In the order of use: whoever
-- stops early has bought what comes first. light: a route from before the rounds, or one bought whole: only what it falls
-- well short of.
function E.ShopList(run, f, last, again, light)
	local need, order = E.Need(run, f, last, again)
	local list, seen = {}, {}
	-- every pattern the whole route buys on the Auction House first, at the first visit (the user 2026-12-18: Pattern:
	-- Wicked Leather Boots for 263 was gone once the route was under way). One not listed is Open's "gone": the route is
	-- planned again right there, before the trip.
	for _, u in ipairs(E.Uses(run, f, math.huge)) do
		local p = u.pattern
		if p and not seen[p] and Have(f, p) < 1 and f.how(u.st) == "ah" then
			seen[p] = true
			list[#list + 1] = { id = p, want = 1, n = 1, pattern = true }
		end
	end
	for _, u in ipairs(E.Uses(run, f, last)) do
		-- the tools and the pattern of a step before its materials (a tool owned anywhere is fetched, never bought again: the
		-- user 2026-12-15, three Arclight Spanners in the mail and a fourth offered)
		for _, tool in ipairs(u.tools or NOTHING) do
			if not seen[tool.item] and not HaveAny(f, tool) and not f.vendorSells(tool.item, true) and not f.maker(tool, u.st.from) and f.listed(tool.item) then
				seen[tool.item] = true
				list[#list + 1] = { id = tool.item, want = 1, n = 1, tool = true }
			end
		end
		local p = u.pattern
		if p and not seen[p] and Have(f, p) < 1 and f.how(u.st) == "ah" then
			seen[p] = true
			list[#list + 1] = { id = p, want = 1, n = 1, pattern = true }
		end
	end
	for _, id in ipairs(order) do
		local x, have = need[id], Have(f, id) + (not again and f.alt(id) or 0)
		local n = x.want - have
		if n > 0 and not f.vendorSells(id) then
			if (light and have >= 0.9 * x.mean) or (n < E.HANDFUL and x.want >= E.HANDFUL and have >= x.mean) then n = 0
			elseif n < E.HANDFUL and x.want >= E.HANDFUL then n = E.HANDFUL end
			if n > 0 then list[#list + 1] = { id = id, want = have + n, n = n } end
		end
	end
	return list
end

-- The lines still to buy, and those the Auction House has none of at the plan's price. A line once bought stays done.
local function Open(list, f)
	local open, gone = {}, {}
	for _, line in ipairs(list) do
		if not line.done then
			local have = Have(f, line.id)
			if have >= line.want then line.done = true
			elseif f.gone(line.id) then gone[#gone + 1] = line
			else line.n = line.want - have open[#open + 1] = line end
		end
	end
	return open, gone
end

--------------------------------------------------------------------------------
-- What to carry now (9.4 errand 2, and the user 2026-12-16: "...")
--------------------------------------------------------------------------------
-- The order of use decides, never the order of the letters or the size of a stack: the next craft's materials first, then the
-- one after it, as long as they fit. Of a later round nothing. All of the round at once only when all of it fits. The
-- bags' room is counted first: empty slots, and room in stacks already there; a few slots stay free for what is crafted.

-- Which of an item's attachments to take for n units still wanted: the smallest that covers them, else the biggest (list:
-- { { item, count }, ... } in the mail's order; the first of equal ones). The plan (Fill) and the mailbox itself
-- (PlannerRun.lua TakeNext) ask the same question, so what is named before the mailbox opens is what is taken in it.
function E.Piece(list, n)
	local covers, biggest
	for k, box in ipairs(list) do
		if box[2] >= n and (not covers or box[2] < list[covers][2]) then covers = k end
		if not biggest or box[2] > list[biggest][2] then biggest = k end
	end
	return covers or biggest
end

-- The slots kept free for what the steps ahead make.
local function Reserve(f, u)
	if not (u and u.r) then return 1 end
	local units = u.crafts * math.max(1, u.r.count or 1) - f.part(u.r.out)
	local slots = math.max(1, math.min(3, math.ceil(units / Stack(u.r.out))))
	return f.free <= 3 and 1 or f.free <= 8 and math.min(2, slots) or slots
end

-- One load for the steps in `uses` (u.left = the crafts still to be made of each), with `free` empty slots and `bag` units
-- there; boxes[item] = its attachments in the mail. Returns { take = { { item, n } } (the mail), bank, buy (a vendor),
-- crafts = { [u] = n }, all = every step is covered }, or lack = the slots to free for the next craft.
local function Fill(f, uses, free, bag, boxes)
	local out = { take = {}, bank = {}, buy = {}, crafts = {}, pieces = {} }
	local part, taken, special = {}, {}, {}
	local function Part(id) if not part[id] then part[id] = f.part(id) end return part[id] end
	-- the slots n more units of an item take, and (commit) taking them
	local function Slots(id, n, commit)
		local stack, over = Stack(id), math.max(0, n - Part(id))
		local slots = math.ceil(over / stack)
		local own = special[id] or f.bagFor(id)
		local used = math.min(own, slots)
		if commit then
			special[id] = own - used
			part[id] = over > 0 and slots * stack - over or Part(id) - n
		end
		return slots - used
	end
	local function Pieces(id, n)
		local list, got, pieces = {}, 0, {}
		for _, box in ipairs(boxes[id] or NOTHING) do if not taken[box] then list[#list + 1] = box end end
		while got < n and #list > 0 do
			local k = E.Piece(list, n - got)
			got, pieces[#pieces + 1] = got + list[k][2], list[k]
			table.remove(list, k)
		end
		return pieces, got
	end
	local function Try(wants, commit)
		local slots, picks = 0, {}
		for _, w in ipairs(wants) do
			local id = w[1]
			local n = w[2] - (bag[id] or 0)
			if n > 0 then
				local pieces, got = Pieces(id, n)
				local fromBank = math.min(math.max(0, n - got), math.max(0, f.bank(id) - (taken["bank" .. id] or 0)))
				local buy = math.max(0, n - got - fromBank)
				if buy > 0 and not f.vendorSells(id, w.tool) then buy = 0 end
				slots = slots + Slots(id, got + fromBank + buy)
				picks[#picks + 1] = { id, pieces, got, fromBank, buy }
			end
		end
		if commit then
			for _, p in ipairs(picks) do
				local id = p[1]
				Slots(id, p[3] + p[4] + p[5], true)
				for _, box in ipairs(p[2]) do
					taken[box] = true
					out.pieces[id] = out.pieces[id] or {}
					table.insert(out.pieces[id], box[2])
				end
				taken["bank" .. id] = (taken["bank" .. id] or 0) + p[4]
				bag[id] = (bag[id] or 0) + p[3] + p[4] + p[5]
				local function Add(list, n)
					if n <= 0 then return end
					for _, x in ipairs(list) do if x[1] == id then x[2] = x[2] + n return end end
					list[#list + 1] = { id, n }
				end
				Add(out.take, p[3]) Add(out.bank, p[4]) Add(out.buy, p[5])
			end
		end
		return slots
	end
	-- what `crafts` crafts of a step want in the bags, its tools, its pattern and its quest's items with them
	local function Wants(u, crafts)
		local wants = {}
		for _, tool in ipairs(u.tools or NOTHING) do
			local id = HaveAny(f, tool)
			if id or not f.maker(tool, u.st.from) then wants[#wants + 1] = { id or tool.item, 1, tool = true } end
		end
		if u.pattern and Have(f, u.pattern) > 0 then wants[#wants + 1] = { u.pattern, 1 } end
		for _, x in ipairs(u.raw) do wants[#wants + 1] = { x[1], math.ceil(x[2] * crafts - 1e-6) } end
		for _, q in ipairs(u.once or NOTHING) do
			local w
			for _, x in ipairs(wants) do if x[1] == q[1] then w = x end end
			if w then w[2] = w[2] + q[2] else wants[#wants + 1] = { q[1], q[2] } end
		end
		return wants
	end
	-- how many crafts of a step all that is owned makes, at most `most`
	local function Possible(u, most)
		for _, x in ipairs(u.raw) do
			if not f.vendorSells(x[1]) then
				local units = (bag[x[1]] or 0) + math.max(0, f.bank(x[1]) - (taken["bank" .. x[1]] or 0))
				for _, box in ipairs(boxes[x[1]] or NOTHING) do if not taken[box] then units = units + box[2] end end
				most = math.min(most, math.floor(units / x[2] + 1e-6))
			end
		end
		return math.max(0, most)
	end
	local function Spend(u, crafts)
		out.crafts[u] = crafts
		for _, x in ipairs(u.raw) do bag[x[1]] = math.max(0, (bag[x[1]] or 0) - x[2] * crafts) end
	end
	local first = true
	for _, u in ipairs(uses) do
		local all = math.max(1, math.ceil(u.left - 1e-6))
		local crafts = u.r and Possible(u, all) or 1
		-- (nothing of it is owned: the step waits for a shopping trip, the next one is the next craft)
		if crafts >= 1 then
			local slots = Try(Wants(u, crafts))
			if slots <= free then
				free = free - Try(Wants(u, crafts), true)
				Spend(u, crafts)
			elseif first and u.r then
				-- the next craft, as many of it as there is room for
				local low, high = 0, crafts - 1
				while low < high do
					local mid = math.ceil((low + high) / 2)
					if Try(Wants(u, mid)) <= free then low = mid else high = mid - 1 end
				end
				if low < 1 then
					-- (asked once for the whole craft rather than for one slot again and again - four at most, unless one craft
					-- needs more)
					out.lack = math.max(Try(Wants(u, 1)) - free, math.min(4, slots - free))
					return out
				end
				Try(Wants(u, low), true)
				Spend(u, low)
				return out
			elseif first then
				out.lack = slots - free
				return out
			else return out end
			first = false
		end
	end
	out.all = true
	return out
end

-- What to fetch now for the crafts ahead in the round: { take = { { id, n } } (from the mail), bank, buy (from a vendor),
-- visits (how many times the mailbox is needed for the round with this room), lack (slots to free first), all }.
function E.Load(run, f, last)
	local uses = E.Uses(run, f, last)
	local boxes = {}
	for _, p in ipairs(f.parcels()) do
		boxes[p[1]] = boxes[p[1]] or {}
		table.insert(boxes[p[1]], p)
	end
	local need = E.Need(run, f, last)
	-- whole round in one go: every step with its cushion, when all of it fits
	for _, u in ipairs(uses) do u.left = u.r and u.crafts + u.extra or 1 end
	local bag = {}
	for id in pairs(need) do bag[id] = f.bag(id) end
	for _, u in ipairs(uses) do
		for _, tool in ipairs(u.tools or NOTHING) do bag[tool.item] = 0 for _, id in ipairs(tool.alts) do bag[id] = f.bag(id) end end
		if u.pattern then bag[u.pattern] = f.bag(u.pattern) end
	end
	local function Twin(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
	local free = f.free - Reserve(f, uses[1])
	local load = Fill(f, uses, free, Twin(bag), boxes)
	load.visits = #load.take > 0 and 1 or 0
	if load.all or load.lack then return load end
	-- the loads after this one, with the room there is now: what is crafted from makes room, what is crafted takes it (what
	-- no later step uses stays in the bags until the guide asks for room, which clears it)
	local room, made = free, {}
	local function Held()
		local slots = 0
		for id, units in pairs(made) do slots = slots + math.ceil(units / Stack(id)) end
		return slots
	end
	local gone, step = {}, load
	for _ = 1, 40 do
		local rest = {}
		for _, u in ipairs(uses) do
			local crafts = step.crafts[u] or 0
			u.left = u.left - crafts
			if u.left >= 0.5 then rest[#rest + 1] = u end
			if crafts > 0 and u.r and not need[u.r.out] then made[u.r.out] = (made[u.r.out] or 0) + crafts * math.max(1, u.r.count or 1) end
		end
		if #rest == 0 then break end
		for _, x in ipairs(step.take) do gone[x[1]] = (gone[x[1]] or 0) + x[2] end
		local boxes2 = {}
		for id, list in pairs(boxes) do
			local skip = gone[id] or 0
			for _, p in ipairs(list) do if skip > 0 then skip = skip - p[2] else boxes2[id] = boxes2[id] or {} table.insert(boxes2[id], p) end end
		end
		local held = Held()
		step = Fill(f, rest, math.max(1, room - held), {}, boxes2)
		if step.lack then
			-- (the room it will ask for: what was made goes first, then what the player clears besides)
			if held > 0 then made = {} else room = room + step.lack end
		elseif not next(step.crafts) then break
		else
			if #step.take > 0 then load.visits = load.visits + 1 end
			if step.all then break end
		end
	end
	return load
end

--------------------------------------------------------------------------------
-- The craft
--------------------------------------------------------------------------------

-- How many crafts of a step the bags make (what it makes itself counted from its raw materials).
function E.Can(run, f, st, r)
	r = r or E.Recipe(run.line, st.spell)
	if not r then return 0 end
	local can = math.huge
	for _, rg in ipairs(r.reagents) do
		local units, m = f.bag(rg[1]), st.make and st.make[rg[1]]
		if m then
			local from = not m.convert and E.Recipe(m.line or run.line, m.spell)
			local makes = math.huge
			for _, x in ipairs(Raw(run, { make = { [rg[1]] = m } }, { reagents = { { rg[1], 1 } } })) do makes = math.min(makes, f.bag(x[1]) / x[2]) end
			if from or m.convert then units = units + math.floor(makes + 1e-6) end
		end
		can = math.min(can, math.floor(units / rg[2] + 1e-6))
	end
	return can == math.huge and 0 or can
end

-- The room for what a recipe makes: how many crafts of it fit.
function E.RoomFor(f, r)
	local per = math.max(1, r.count or 1)
	return math.floor((f.part(r.out) + (f.free + f.bagFor(r.out)) * Stack(r.out)) / per)
end

local function Craft(run, f, i, borrow)
	local st = run.steps[i]
	local r = E.Recipe(run.line, st.spell)
	local to = borrow and run.steps[borrow].to or st.to
	local crafts = E.Span(r, math.max(f.skill, 1), math.max(to, f.skill + 1))
	local can = E.Can(run, f, st, r)
	-- what it makes itself comes first: all the rest of the stretch needs of it, in one go (run.flow.making keeps it going
	-- past the first one; a point gained meanwhile takes one off)
	local flow = run.flow
	for _, rg in ipairs(r.reagents) do
		local m = st.make and st.make[rg[1]]
		local units = m and math.max(rg[2], math.ceil(rg[2] * math.min(can, math.ceil(crafts - 1e-6)))) - f.bag(rg[1]) or 0
		if units <= 0 and flow.making == rg[1] then flow.making = nil end
		if m and (f.bag(rg[1]) < rg[2] or flow.making == rg[1]) then
			flow.making = rg[1]
			if m.convert then return { kind = "convert", item = m.convert, out = rg[1], step = i } end
			local from = E.Recipe(m.line or run.line, m.spell)
			local n = math.ceil(units / math.max(1, from.count or 1))
			for _, x in ipairs(from.reagents) do n = math.min(n, math.floor(f.bag(x[1]) / x[2])) end
			if n >= 1 then
				local room = E.RoomFor(f, from)
				if room < 1 then return { kind = "room", slots = 1, step = i } end
				return { kind = "craft", spell = m.spell, line = m.line or run.line, count = math.min(n, room), make = rg[1], step = i }
			end
			flow.making = nil
		end
	end
	local room = E.RoomFor(f, r)
	if room < 1 then
		local slots = math.ceil(math.min(can, crafts) * math.max(1, r.count or 1) / Stack(r.out))
		return { kind = "room", slots = math.max(1, math.min(3, slots)), step = i }
	end
	return { kind = "craft", spell = st.spell, line = run.line, count = math.max(1, math.min(can, math.ceil(crafts - 1e-6), room)), about = math.max(1, math.ceil(crafts - 1e-6)),
		to = to, step = i, borrow = borrow }
end

--------------------------------------------------------------------------------
-- The decision
--------------------------------------------------------------------------------

local function LastRound(run) return run.steps[#run.steps].round or 1 end
local function RoundEnd(run, round)
	local to = 0
	for _, st in ipairs(run.steps) do if st.kind == "craft" and (st.round or 1) <= round then to = st.to end end
	return to
end

local function StartRound(run, f, round, how)
	run.flow = { round = round }
	local flow = run.flow
	local last = run.whole and LastRound(run) or round
	flow.list = E.ShopList(run, f, last, false, how == "light" or (run.whole and round > 1))
	flow.load = true
end

-- A route kept from before the rounds (run.v): its steps get rounds, its trainings their caps. What is owned stays what it
-- is; the round it stands in is bought only where it falls well short.
function E.Upgrade(run, ranks)
	R.Rounds(run.steps, function(st) return st.kind == "craft" and E.Recipe(run.line, st.spell) or nil end)
	for _, st in ipairs(run.steps) do
		if st.kind == "train" and not st.cap then for _, rank in ipairs(ranks) do if rank.name == st.name then st.cap = rank.cap end end end
	end
	run.v, run.flow, run.stocked = E.VERSION, nil, nil
	run.light = true
end

-- The trainer's visit: the rank at hand and every recipe of the round (and the ones this far) a trainer of the same place
-- teaches at this skill.
local function Lesson(run, f, last)
	local cur = run.cur or 1
	local st = run.steps[cur]
	local learn = {}
	local e = { kind = "train", learn = learn, step = cur, place = st.place }
	run.flow.lesson = { learn = learn, step = cur, place = st.place }
	if st.kind == "train" then e.rank = st end
	for i = cur, #run.steps do
		local x = run.steps[i]
		if (x.round or 1) > last then break end
		if x.kind == "craft" and not f.known(x.spell) and f.how(x) == "trainer" then
			local r = E.Recipe(run.line, x.spell)
			if r and f.req(r) <= f.skill and (x.place == nil or e.place == nil or x.place == e.place) then
				local twice = false
				for _, spell in ipairs(learn) do if spell == x.spell then twice = true end end
				if not twice then learn[#learn + 1] = x.spell end
			end
		end
	end
	return e
end

-- A recipe of the visit that cannot be learned there after all: let go of, unless the step you are on needs it.
function E.DropLesson(run, spell)
	local st, lesson = run.steps[run.cur or 1], run.flow and run.flow.lesson
	if not lesson or (st and st.spell == spell) then return false end
	for i = #lesson.learn, 1, -1 do if lesson.learn[i] == spell then table.remove(lesson.learn, i) end end
	return true
end

-- Out of material before the step's goal, nothing of it anywhere (9.3): first what the round still has for another recipe,
-- then - a few points short of the round's end - the next round's list, only then a trip for all that is missing.
local function OutOf(run, f, flow)
	local cur = run.cur or 1
	local function Use(i, least)
		local x = run.steps[i]
		if not x or x.kind ~= "craft" or (x.round or 1) > flow.round or i == cur then return nil end
		local r = E.Recipe(run.line, x.spell)
		if not r or f.req(r) > f.skill or R.Chance(r, f.skill) < least then return nil end
		if #f.tools(x.spell) > 0 then return nil end
		if not f.known(x.spell) then
			-- learned on the next visit, which can be made now as well as later
			if f.how(x) ~= "trainer" or i > cur + 2 then return nil end
			for k = cur + 1, #run.steps do
				local y = run.steps[k]
				local ry = y.kind == "craft" and E.Recipe(run.line, y.spell)
				if y.kind == "train" or (ry and not f.known(y.spell) and f.how(y) == "trainer" and y.from <= x.to and f.req(ry) > f.skill) then return nil end
			end
			local all = true
			for _, v in ipairs(Raw(run, x, r)) do if Have(f, v[1]) < v[2] and not f.vendorSells(v[1]) then all = false end end
			return all and { kind = "train", learn = { x.spell }, step = i, place = x.place } or nil
		end
		if E.Can(run, f, x, r) >= 1 then return Craft(run, f, i, cur) end
		-- (a later step's materials wait in the mail or the bank)
		if i < cur then return nil end
		for _, v in ipairs(Raw(run, x, r)) do if f.bag(v[1]) + f.mail(v[1]) + f.bank(v[1]) < v[2] then return nil end end
		return "load"
	end
	for i = cur + 1, #run.steps do
		local e = Use(i, 0.01)
		if e then return e end
	end
	for i = cur - 1, 1, -1 do
		local e = Use(i, E.LEFT)
		if e then return e end
	end
	local goal = RoundEnd(run, flow.round)
	if flow.round < LastRound(run) and goal - f.skill <= E.TAIL then
		StartRound(run, f, flow.round + 1)
		return "again"
	end
	local list = {}
	for _, line in ipairs(E.ShopList(run, f, flow.round, true)) do if not f.gone(line.id) then list[#list + 1] = line end end
	if #list > 0 then
		flow.list, flow.top, flow.load = list, (flow.top or 0) + 1, true
		return "again"
	end
	return nil
end

local function Missing(run, f)
	local st = run.steps[run.cur or 1]
	local r, out = E.Recipe(run.line, st.spell), {}
	for _, x in ipairs(r and Raw(run, st, r) or NOTHING) do if Have(f, x[1]) < x[2] then out[#out + 1] = { x[1], math.ceil(x[2]) } end end
	return out
end

-- One errand, or nil when the round's state moved on and it has to be asked again.
local function Once(run, f)
	local cur = run.cur or 1
	local st = run.steps[cur]
	if not st then return { kind = "done" } end
	-- (nothing is scanned, bought or fetched for a profession there is no room for)
	if f.full then return { kind = "unlearn" } end
	if run.scanFirst and f.scan then return { kind = "scan" } end
	local flow = run.flow
	if not flow or (st.round or 1) > flow.round then
		StartRound(run, f, st.round or 1, run.light and "light" or nil)
		run.light = nil
		flow = run.flow
	end
	-- 1 the round's list
	if flow.list then
		local open, gone = Open(flow.list, f)
		if #open > 0 then return { kind = "shop", lines = open, gone = gone, top = flow.top } end
		flow.list, flow.load = nil, true
	end
	-- 2 what the next crafts use, out of the mail and the bank (and the vendor's goods with it, errand 4)
	if flow.load == true then
		local load = E.Load(run, f, flow.round)
		if load.lack then return { kind = "room", slots = load.lack, step = cur } end
		flow.load = { take = {}, bank = {}, buy = {}, visits = load.visits }
		for _, kind in ipairs({ "take", "bank", "buy" }) do
			for _, x in ipairs(load[kind]) do table.insert(flow.load[kind], { id = x[1], n = x[2], pieces = kind == "take" and load.pieces[x[1]] or nil }) end
		end
		flow.visit = (flow.visit or 0) + (#load.take > 0 and 1 or 0)
	end
	local load = flow.load
	-- a line is done when its units are in the bags; what is not where it was said to be is let go of
	local function Left(list, there)
		local left = {}
		for _, x in ipairs(list or NOTHING) do
			if not x.done then
				x.goal = x.goal or f.bag(x.id) + x.n
				if f.bag(x.id) >= x.goal or there(x.id) <= 0 then x.done = true else left[#left + 1] = { x.id, x.goal - f.bag(x.id), pieces = x.pieces } end
			end
		end
		return left
	end
	if load then
		local take = Left(load.take, function(id) return f.mail(id) + f.coming(id) end)
		if #take > 0 then return { kind = "mail", take = take, visit = flow.visit, visits = flow.visit + (load.visits or 1) - 1 } end
		local bank = Left(load.bank, f.bank)
		if #bank > 0 then return { kind = "bank", take = bank } end
	end
	-- 3 the trainer
	if st.kind == "train" then
		-- (a rank read from a book, or given for a quest: what it takes comes first)
		local buy = load and f.quest(st) and Left(load.buy, function(id) return f.vendorSells(id, true) and 1 or 0 end) or NOTHING
		if #buy > 0 then return { kind = "vendor", lines = buy } end
		if st.level and f.level < st.level then return { kind = "level", level = st.level, name = st.name } end
		return Lesson(run, f, flow.round)
	end
	-- (the visit is over when all of it is learned, not when this step's recipe is: the next ones would each take a walk)
	if flow.lesson then
		local left = {}
		for _, spell in ipairs(flow.lesson.learn) do if not f.known(spell) then left[#left + 1] = spell end end
		if #left > 0 then return { kind = "train", learn = left, step = flow.lesson.step, place = flow.lesson.place } end
		flow.lesson = nil
	end
	local r = E.Recipe(run.line, st.spell)
	if not r then return { kind = "wait", why = "recipe" } end
	if not f.known(st.spell) then
		local item = r.recipeItem and r.recipeItem > 0 and r.recipeItem or nil
		local how = f.how(st)
		if item and f.bag(item) > 0 then
			if f.req(r) <= f.skill then return { kind = "learn", item = item, spell = st.spell, step = cur } end
		elseif item and Have(f, item) > 0 then
			-- (with it whatever the next crafts use and the bags have room for: E.Load puts a step's pattern first)
			flow.load = true
			return nil
		elseif how == "vendor" then
			-- (a pattern bought into bags with no empty slot: "Inventory is full" at the vendor - room first)
			if item and f.free + f.bagFor(item) < 1 then return { kind = "room", slots = 1, step = cur } end
			return { kind = "pattern", item = item, spell = st.spell, step = cur, place = st.place }
		elseif how == "ah" and item then
			if f.gone(item) then return { kind = "wait", why = "gone", missing = { { item, 1 } } } end
			flow.list = { { id = item, want = 1, n = 1, pattern = true } }
			return nil
		elseif how == "trainer" then return Lesson(run, f, flow.round) end
		if not (item and f.bag(item) > 0) then return { kind = "wait", why = "learn", spell = st.spell } end
	end
	-- 4 the vendor's goods
	if load then
		local buy = Left(load.buy, function(id) return f.vendorSells(id, true) and 1 or 0 end)
		if #buy > 0 then
			-- (the room went since the load was made up: a new one - all the lines together, they go into the same bags)
			local slots = 0
			for _, x in ipairs(buy) do
				slots = slots + math.max(0, math.ceil(math.max(0, x[2] - f.part(x[1])) / Stack(x[1])) - f.bagFor(x[1]))
			end
			if slots > f.free then flow.load = true return nil end
			return { kind = "vendor", lines = buy }
		end
	end
	-- 5 craft
	local tools = f.tools(st.spell)
	for _, tool in ipairs(tools) do
		local id = HaveAny(f, tool)
		local maker = not id and f.maker(tool, f.skill)
		if maker then
			if not f.known(maker.spell) then return { kind = "train", learn = { maker.spell }, step = cur, place = st.place } end
			local all, owned = true, true
			for _, rg in ipairs(maker.reagents) do
				if f.bag(rg[1]) < rg[2] then all = false end
				if Have(f, rg[1]) < rg[2] and not f.vendorSells(rg[1]) then owned = false end
			end
			if all then return { kind = "craft", spell = maker.spell, line = run.line, count = 1, make = maker.out, step = cur } end
			if owned then flow.load = true return nil end
			local list = {}
			for _, rg in ipairs(maker.reagents) do if Have(f, rg[1]) < rg[2] and not f.gone(rg[1]) then list[#list + 1] = { id = rg[1], want = rg[2], n = rg[2] - Have(f, rg[1]) } end end
			if #list == 0 then return { kind = "wait", why = "tool", missing = { { tool.item, 1 } } } end
			flow.list, flow.load = list, true
			return nil
		end
		if id or f.vendorSells(tool.item, true) then
			flow.load = true
			return nil
		end
		if f.listed(tool.item) and not f.gone(tool.item) then
			flow.list = { { id = tool.item, want = 1, n = 1, tool = true } }
			return nil
		end
		return { kind = "wait", why = "tool", missing = { { tool.item, 1 } } }
	end
	if E.Can(run, f, st, r) >= 1 then return Craft(run, f, cur) end
	-- the next craft's materials are owned, only not here: the next load
	local short = Missing(run, f)
	local shop = false
	for _, m in ipairs(short) do if not f.vendorSells(m[1]) then shop = true end end
	if not shop then
		flow.load = true
		return nil
	end
	local e = OutOf(run, f, flow)
	if e == "load" then flow.load = true return nil end
	if e == "again" then return nil end
	return e or { kind = "wait", why = "gone", missing = short }
end

-- The errand now. prev: the one returned last time - kept while the counts are on their way between the mail and the bags
-- (f.settling): for a second goods are out of the mail and not yet in the bags.
function E.Decide(run, f, prev)
	if f.settling and prev then return prev end
	for _ = 1, 8 do
		local e = Once(run, f)
		if e then return e end
	end
	return { kind = "wait", why = "gone", missing = run.steps[run.cur or 1] and Missing(run, f) or {} }
end

-- What names an errand: two with the same key are the same errand, whatever is left to do of it.
function E.Key(e)
	if not e then return "" end
	if e.kind == "craft" then return ("craft:%s:%s"):format(tostring(e.spell), tostring(e.step)) end
	if e.kind == "learn" or e.kind == "pattern" then return e.kind .. ":" .. tostring(e.item) end
	if e.kind == "train" then return ("train:%s:%s"):format(tostring(e.step), tostring(e.place)) end
	if e.kind == "mail" then return "mail:" .. tostring(e.visit) end
	return e.kind
end
