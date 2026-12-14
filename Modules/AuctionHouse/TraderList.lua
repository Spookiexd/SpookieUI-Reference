-- Trader, the list under the chart (0.99.522, the user 2026-12-14: "..."). What its lines are, which of them are marked, and the numbers
-- under them; Trader.lua draws it.
--   Sales: the mails (Bought.lua's soldLog, the record of money) and the sales heard whose mail is not read yet. Until
--     0.99.522 Sold listed the sales heard alone: 200 at most, so "all time" ended there.
--   Marks, as Explorer's: a click marks one line (the only marked one again: none), a drag all it passes, Ctrl one more or
--     one less. Shift marks from the last clicked line to this one - and a line already marked loses its mark.
--   Numbers: of the marked lines, else of every line listed.

local _, ns = ...

local L = {}
ns.TraderList = L

local A = ns.Auction
local costs -- the sales' costs, once worked out (Costs)
local PAIR = 5 -- seconds between a sale heard and its mail (TraderSales.lua MAIL_PAIR; seen: 0 or 1)

--------------------------------------------------------------------------------
-- The lines
--------------------------------------------------------------------------------

-- Server time of the last midnight on the player's clock.
function L.Midnight()
	local d = date("*t")
	return GetServerTime() - ((d.hour or 0) * 3600 + (d.min or 0) * 60 + (d.sec or 0))
end

-- A sale heard and its mail are one line: the heard one is its key, so a marked line stays marked when its mail comes.
local function Sales(out)
	local store = A.Store()
	local heard = {} -- name -> the sales heard of it
	for _, s in ipairs(ns.TraderSales.Sales()) do
		if s.name and s.t then
			heard[s.name] = heard[s.name] or {}
			table.insert(heard[s.name], s)
		end
	end
	local used = {}
	for who, log in pairs(type(store.soldLog) == "table" and store.soldLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.t and (e.c or 0) > 0 then
				local best, gap
				for _, s in ipairs(heard[e.name] or {}) do
					local d = math.abs((s.m or s.t) - e.t)
					if not used[s] and (s.who == nil or s.who == who) and d <= PAIR and (not gap or d < gap) then best, gap = s, d end
				end
				if best then used[best] = true end
				out[#out + 1] = { key = best or e, t = e.t, kind = "sell", id = e.id or best and best.id, name = e.name, n = e.n or 1, c = e.c, f = e.f or 0 }
			end
		end
	end
	for _, list in pairs(heard) do
		for _, s in ipairs(list) do
			if not used[s] then
				out[#out + 1] = { key = s, t = s.t, kind = "sell", id = s.id, name = s.name, n = 1, c = s.unit,
					f = s.unit and math.floor(s.unit * ns.AuctionPrices.CUT) or 0 }
			end
		end
	end
end

-- view "bought" / "sold" / "log", newest first; from: server time they begin at (nil: all); of(id, name): whether a
-- line is of what is shown. c nil: a sale whose price is not known before its mail.
function L.Rows(view, from, of)
	costs = nil
	local all = {}
	if view ~= "sold" then
		local store = A.Store()
		for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
			for _, e in ipairs(type(log) == "table" and log or {}) do
				if type(e) == "table" and e.t and (e.c or 0) > 0 then all[#all + 1] = { key = e, t = e.t, kind = "buy", id = e.id, n = e.n or 1, c = e.c } end
			end
		end
	end
	if view ~= "bought" then Sales(all) end
	local out = {}
	for _, e in ipairs(all) do
		if (not from or e.t >= from) and of(e.id, e.name) then
			e.at = #out
			out[#out + 1] = e
		end
	end
	table.sort(out, function(a, b)
		if a.t ~= b.t then return a.t > b.t end
		return a.at < b.at
	end)
	return out
end

--------------------------------------------------------------------------------
-- The marks
--------------------------------------------------------------------------------

local marks = {}        -- key -> true
local anchor            -- the key of the line clicked last
local drag              -- { from = its key, base = the marks before it, add = it marks (false: takes marks away), only }

function L.Has(key) return marks[key] == true end
function L.Dragging() return drag ~= nil end
function L.Clear() marks, anchor, drag = {}, nil, nil end

local function IndexOf(rows, key)
	for index, e in ipairs(rows) do if e.key == key then return index end end
	return nil
end
local function CopyMarks(from)
	local to = {}
	for key in pairs(from) do to[key] = true end
	return to
end
local function Range(rows, from, to, on)
	for index = math.min(from, to), math.max(from, to) do marks[rows[index].key] = on or nil end
end

-- The mouse goes down on a line.
function L.Down(rows, index, shift, ctrl)
	local e = rows[index]
	if not e then return end
	local key, had = e.key, marks[e.key] == true
	if shift or ctrl then
		local from = shift and not had and anchor and IndexOf(rows, anchor) or index
		Range(rows, from, index, not had)
		-- (a line just taken out starts no range: the next Shift-click adds its own line alone)
		anchor = not (shift and had) and key or nil
		drag = { from = key, base = CopyMarks(marks), add = not had }
	else
		local only = had and next(marks) == key and next(marks, key) == nil
		marks = { [key] = true }
		anchor = key
		drag = { from = key, base = {}, add = true, only = only }
	end
end

-- The pointer stands on a line while the button is held. True when the marks changed.
function L.Over(rows, index)
	if not drag or drag.last == index then return false end
	local from = IndexOf(rows, drag.from)
	if not (from and rows[index]) then return false end
	if index == from and not drag.last then return false end -- (still on the line it began on)
	drag.last, drag.only = index, nil
	marks = CopyMarks(drag.base)
	Range(rows, from, index, drag.add)
	return true
end

-- The button is let go: the only marked line clicked again is let go too.
function L.Up()
	if drag and drag.only then marks, anchor = {}, nil end
	drag = nil
end

-- The marked lines among those listed.
function L.Marked(rows)
	local out = {}
	for _, e in ipairs(rows) do if marks[e.key] then out[#out + 1] = e end end
	return out
end

--------------------------------------------------------------------------------
-- The numbers
--------------------------------------------------------------------------------

-- What the units of each sale cost: a sale takes the oldest ones bought before it and not sold yet, so what is left is
-- what the order panel's Paid each is of (the user, 2026-12-14: "..."). The sale's
-- key -> copper; nothing for a sale of something never bought here. Kept until the lines are made again.
local function Costs()
	if costs then return costs end
	costs = {}
	local lots, ids, store = {}, {}, A.Store()
	for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.id and e.t and (e.c or 0) > 0 then
				lots[e.id] = lots[e.id] or { at = 1 }
				table.insert(lots[e.id], { t = e.t, n = e.n or 1, each = e.c / (e.n or 1) })
			end
		end
	end
	for _, list in pairs(lots) do table.sort(list, function(a, b) return a.t < b.t end) end
	local sales = {}
	Sales(sales)
	for index, e in ipairs(sales) do
		e.at = index
		if e.id and e.name then ids[e.name] = e.id end
	end
	table.sort(sales, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		return a.at < b.at
	end)
	for _, e in ipairs(sales) do
		local list = lots[e.id or ids[e.name]]
		local left, sum = e.n, 0
		while list and left > 0 do
			local lot = list[list.at]
			if not lot or lot.t > e.t then break end
			local take = math.min(left, lot.n)
			left, sum, lot.n = left - take, sum + take * lot.each, lot.n - take
			if lot.n <= 0 then list.at = list.at + 1 end
		end
		if left <= 0 then costs[e.key] = sum end
	end
	return costs
end

-- The numbers of some lines, most wanted first (a narrow panel shows the first of them): { label, n = a count | c =
-- copper | gain = copper won or lost, under = how many are undercut }. c false: not known.
function L.Facts(view, rows, marked)
	local bn, bc, sn, sc, net, known, under = 0, 0, 0, 0, 0, 0, 0
	for _, e in ipairs(rows) do
		if e.kind == "buy" then
			bn, bc = bn + e.n, bc + e.c
		else
			sn = sn + e.n
			if e.c then known, sc, net = known + e.n, sc + e.c, net + e.c - (e.f or 0) end
			if e.under then under = under + 1 end
		end
	end
	local word = marked and "Selected" or nil
	if view == "bought" then
		return { { label = word or "Bought", n = bn }, { label = "Total", c = bc }, { label = "Average", c = bn > 0 and bc / bn } }
	end
	local total = known < sn and ("Total of %d"):format(known) or "Total"
	if view == "mine" then
		return { { label = word or "Up", n = sn, under = under }, { label = "Total", c = known > 0 and sc }, { label = "Average", c = known > 0 and sc / known },
			{ label = "After the cut", c = known > 0 and net } }
	end
	-- the profit: what the sales paid after the cut, less what those units cost
	local cost, paid, spent, of = Costs(), 0, 0, 0
	for _, e in ipairs(rows) do
		local sum = e.kind ~= "buy" and e.c and cost[e.key]
		if sum then paid, spent, of = paid + e.c - (e.f or 0), spent + sum, of + e.n end
	end
	local profit = { label = of > 0 and of < sn and ("Profit of %d"):format(of) or "Profit", gain = of > 0 and math.floor(paid - spent + 0.5) }
	if view == "log" then
		return { { label = "Bought", n = bn }, { label = "Paid", c = bn > 0 and bc }, { label = "Sold", n = sn }, { label = "After the cut", c = known > 0 and net }, profit }
	end
	return { { label = word or "Sold", n = sn }, { label = total, c = known > 0 and sc }, { label = "Average", c = known > 0 and sc / known },
		{ label = "After the cut", c = known > 0 and net }, profit }
end
