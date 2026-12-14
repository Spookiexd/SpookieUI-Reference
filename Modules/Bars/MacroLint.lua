-- Macro check's reader (wave 8, docs/mockups/wave8.html section 2): one macro text in, one row per line out - what the
-- line does in plain English, or what is wrong with it, with a "did you mean" fix where one word is two letters or
-- less from a known one. Pure: no frames, no game state of its own. What is known (commands, spells, items, levels)
-- comes in as a context table, built by Modules/Bars/MacroCheck.lua from the game once per open:
--   ctx = {
--     commands = { ["/cast"] = true, ... },   every slash command, lower case
--     spells   = { ["serpent sting"] = "Serpent Sting", ... },   spells you know (spellbook, pet book), lower -> name
--     later    = { ["volley"] = { name = "Volley", level = 40 }, ... },   your class's spells you have not learned yet
--     items    = { ["healing potion"] = "Healing Potion", ... },   items in your bags and worn, lower -> name
--     itemName = function(id) end,   an item's name by ID (for item:929), or nil
--     spellName = function(name) end,   true when the game knows a spell of this name (racials, professions ...)
--   }
-- Lint.Read(text, ctx) -> { lines = { row, ... }, problems = n, later = n, fixes = { fix, ... } }
--   row = { n = line number, from = first byte, to = last byte, reading = "...", problems = { problem, ... } }
--   problem = { kind = "unknown" | "level" | "bags", word = "...", from = , to = (bytes in the whole text),
--               fix = "replacement" or nil, level = n }
-- Lint.Apply(text, fix) and Lint.ApplyAll(text, fixes): the text with the word(s) replaced (the edit box's text only).
local _, ns = ...

local Lint = {}
ns.MacroLint = Lint

local lower, find, sub, gsub, match, format = string.lower, string.find, string.sub, string.gsub, string.match, string.format

--------------------------------------------------------------------------------
-- What the game knows without asking it
--------------------------------------------------------------------------------

-- Units an @ or target= may name, and how a reading says them.
local UNITS = {
	player = "yourself", target = "your target", focus = "your focus", mouseover = "the unit under the pointer",
	pet = "your pet", targettarget = "your target's target", focustarget = "your focus's target",
	pettarget = "your pet's target", mouseovertarget = "the target of the unit under the pointer", none = "no one",
	cursor = "the place under the pointer", vehicle = "your vehicle", anchor = "the anchored unit",
}

local function UnitPhrase(unit)
	if UNITS[unit] then return UNITS[unit] end
	local n = match(unit, "^party(%d)$") if n then return "party member " .. n end
	n = match(unit, "^raid(%d+)$") if n then return "raid member " .. n end
	n = match(unit, "^boss(%d)$") if n then return "boss " .. n end
	n = match(unit, "^arena(%d)$") if n then return "arena enemy " .. n end
	n = match(unit, "^partypet(%d)$") if n then return "party member " .. n .. "'s pet" end
	local base = match(unit, "^(.-)target$")
	if base and base ~= "" then return "the target of " .. UnitPhrase(base) end
	return unit
end

local function KnownUnit(unit)
	if UNITS[unit] then return true end
	if match(unit, "^party[1-4]$") or match(unit, "^partypet[1-4]$") or match(unit, "^boss[1-5]$") or match(unit, "^arena[1-5]$") then return true end
	local r = tonumber(match(unit, "^raid(%d+)$") or match(unit, "^raidpet(%d+)$") or "")
	if r and r >= 1 and r <= 40 then return true end
	local base = match(unit, "^(.-)target$")
	if base and base ~= "" then return KnownUnit(base) end
	return false
end

-- Macro conditions (without "no"), and how a reading says them; nil reads "when <name>".
local CONDITIONS = {
	harm = false, help = false, -- said through the unit ("the enemy under the pointer")
	dead = "if dead", exists = "if there is one", combat = "in combat", stealth = "in stealth", mounted = "while mounted",
	swimming = "while swimming", flying = "while flying", flyable = "where you can fly", indoors = "indoors",
	outdoors = "outdoors", group = "in a group", party = "in your party", raid = "in your raid", pet = "with a pet out",
	channeling = "while channeling", resting = "while resting", mod = "with a modifier held", modifier = "with a modifier held",
	form = "in a form", stance = "in a stance", equipped = "with it equipped", worn = "with it worn", button = "with that mouse button",
	btn = "with that mouse button", actionbar = "on that bar page", bar = "on that bar page", bonusbar = "on a bonus bar",
	extrabar = "with the extra button", possessbar = "while possessing", overridebar = "with an override bar",
	vehicleui = "in a vehicle", unithasvehicleui = "in a vehicle", petbattle = "in a pet battle", known = "if known",
	spec = "in that spec", talent = "with that talent", canexitvehicle = "when you can leave the vehicle", cursor = "holding something",
	advflyable = "where you can skyride", shapeshift = "while shapeshifted",
}
local NEGATED = { dead = "if alive", exists = "if there is none", combat = "out of combat", stealth = "out of stealth",
	mounted = "when not mounted", mod = "without a modifier", modifier = "without a modifier", pet = "without a pet",
	group = "when not in a group", channeling = "when not channeling", form = "in no form", stance = "in no stance",
	swimming = "when not swimming", flying = "when not flying", indoors = "outdoors", outdoors = "indoors" }
local MODS = { shift = "Shift", ctrl = "Ctrl", alt = "Alt", lshift = "left Shift", rshift = "right Shift", lctrl = "left Ctrl",
	rctrl = "right Ctrl", lalt = "left Alt", ralt = "right Alt" }

-- The commands that take [conditions] (Blizzard's SecureCmdList), and the ones that act on a unit.
local CONDITIONAL = {
	["/cast"] = true, ["/spell"] = true, ["/use"] = true, ["/castsequence"] = true, ["/castrandom"] = true, ["/userandom"] = true,
	["/target"] = true, ["/tar"] = true, ["/focus"] = true, ["/assist"] = true, ["/petattack"] = true, ["/startattack"] = true,
	["/stopattack"] = true, ["/stopcasting"] = true, ["/stopmacro"] = true, ["/cleartarget"] = true, ["/clearfocus"] = true,
	["/click"] = true, ["/equip"] = true, ["/equipslot"] = true, ["/cancelaura"] = true, ["/cancelform"] = true,
	["/dismount"] = true, ["/petfollow"] = true, ["/petstay"] = true, ["/petpassive"] = true, ["/petdefensive"] = true,
	["/petaggressive"] = true, ["/petassist"] = true, ["/petautocasttoggle"] = true, ["/petautocaston"] = true,
	["/petautocastoff"] = true, ["/targetenemy"] = true, ["/targetfriend"] = true, ["/targetexact"] = true,
	["/targetlasttarget"] = true, ["/targetparty"] = true, ["/targetraid"] = true, ["/tm"] = true, ["/targetmarker"] = true,
	["/worldmarker"] = true, ["/wm"] = true, ["/clearworldmarker"] = true, ["/stopspelltarget"] = true, ["/cancelqueuedspell"] = true,
	["/changeactionbar"] = true, ["/swapactionbar"] = true, ["/stopcast"] = true,
}

-- Commands every client has (Blizzard's slash command lists add the rest in game). The harness and a client that
-- hides SlashCmdList still read these.
Lint.FALLBACK_COMMANDS = {
	"/cast", "/spell", "/use", "/castsequence", "/castrandom", "/userandom", "/target", "/tar", "/focus", "/assist",
	"/petattack", "/startattack", "/stopattack", "/stopcasting", "/stopmacro", "/cleartarget", "/clearfocus", "/click",
	"/equip", "/equipslot", "/cancelaura", "/cancelform", "/dismount", "/petfollow", "/petstay", "/petpassive",
	"/petdefensive", "/petaggressive", "/petassist", "/petautocasttoggle", "/targetenemy", "/targetfriend", "/targetexact",
	"/targetlasttarget", "/tm", "/targetmarker", "/say", "/s", "/yell", "/y", "/party", "/p", "/raid", "/ra", "/guild",
	"/g", "/whisper", "/w", "/emote", "/e", "/me", "/run", "/script", "/dump", "/reload", "/rl", "/console", "/follow",
	"/f", "/stand", "/sit", "/dance", "/wave", "/cheer", "/roll", "/random", "/rw", "/i", "/instance", "/macro", "/played",
	"/who", "/invite", "/inv", "/leave", "/logout", "/camp", "/afk", "/dnd", "/readycheck", "/combatlog", "/clear",
	"/stopcast", "/changeactionbar", "/swapactionbar", "/petautocaston", "/petautocastoff", "/worldmarker", "/wm",
}

--------------------------------------------------------------------------------
-- Did you mean
--------------------------------------------------------------------------------

-- Edit distance with swapped neighbours counting as one edit ("csat" -> "cast" is 1), case-insensitive, giving up
-- past max (nil then).
local function Distance(a, b, max)
	a, b = lower(a), lower(b)
	local la, lb = #a, #b
	if math.abs(la - lb) > max then return nil end
	if a == b then return 0 end
	local before, prev = nil, {}
	for j = 0, lb do prev[j] = j end
	for i = 1, la do
		local cur = { [0] = i }
		local best = cur[0]
		local ca = a:byte(i)
		for j = 1, lb do
			local cb = b:byte(j)
			local v = prev[j - 1] + ((ca == cb) and 0 or 1)
			if prev[j] + 1 < v then v = prev[j] + 1 end
			if cur[j - 1] + 1 < v then v = cur[j - 1] + 1 end
			if before and i > 1 and j > 1 and ca == b:byte(j - 1) and a:byte(i - 1) == cb and before[j - 2] + 1 < v then
				v = before[j - 2] + 1
			end
			cur[j] = v
			if v < best then best = v end
		end
		if best > max then return nil end
		before, prev = prev, cur
	end
	local d = prev[lb]
	if d > max then return nil end
	return d
end
Lint.Distance = Distance

-- The nearest of the candidates (a set: key = the word to compare, value = the word to suggest; true = the key)
-- within 2; ties go to a command that takes conditions, then the shorter word, then alphabetically. Nil when none
-- is that near.
local function Better(key, d, bestKey, bestD)
	if not bestD or d < bestD then return true end
	if d > bestD then return false end
	local a, b = CONDITIONAL[key] and 1 or 0, CONDITIONAL[bestKey] and 1 or 0
	if a ~= b then return a > b end
	if #key ~= #bestKey then return #key < #bestKey end
	return key < bestKey
end
local function Nearest(word, candidates)
	local best, bestD, bestKey
	for key, value in pairs(candidates or {}) do
		local d = Distance(word, key, 2)
		if d and d > 0 and Better(key, d, bestKey, bestD) then
			best, bestD, bestKey = (value == true) and key or value, d, key
		end
	end
	return best
end
Lint.Nearest = Nearest

--------------------------------------------------------------------------------
-- Reading one line
--------------------------------------------------------------------------------

local function Trim(s, from)
	-- s trimmed, and the byte offset its first kept character had (from = the byte of s[1] in the whole text)
	local lead = match(s, "^%s*")
	local body = gsub(sub(s, #lead + 1), "%s+$", "")
	return body, from + #lead
end

-- "[a,b][c] rest" -> { { tokens = { { text, from, to }, ... } }, ... }, rest, restFrom; text starts at byte `from`.
local function Groups(text, from)
	local groups = {}
	local pos = 1
	while true do
		local ws = match(text, "^%s*", pos)
		local start = pos + #ws
		if sub(text, start, start) ~= "[" then break end
		local close = find(text, "]", start, true)
		if not close then break end
		local inner = sub(text, start + 1, close - 1)
		local group = { tokens = {} }
		local p = 1
		for piece in (inner .. ","):gmatch("([^,]*),") do
			local lead = match(piece, "^%s*")
			local word = gsub(sub(piece, #lead + 1), "%s+$", "")
			local wordFrom = from + start + p - 1 + #lead
			if word ~= "" then group.tokens[#group.tokens + 1] = { text = word, from = wordFrom, to = wordFrom + #word - 1 } end
			p = p + #piece + 1
		end
		groups[#groups + 1] = group
		pos = close + 1
	end
	local rest = sub(text, pos)
	local lead = match(rest, "^%s*")
	return groups, gsub(sub(rest, #lead + 1), "%s+$", ""), from + pos - 1 + #lead
end

-- One condition token: its problem (or nil), and what it says about the unit / the reading.
local function ReadToken(token, out, problems)
	local word = token.text
	local unit = match(word, "^@(.*)$") or match(word, "^target%s*=%s*(.*)$")
	if unit then
		local u = lower(unit)
		if KnownUnit(u) then
			out.unit = u
		else
			local units = {}
			for k in pairs(UNITS) do units[k] = true end
			local fix = Nearest(u, units)
			local prefix = sub(word, 1, #word - #unit)
			problems[#problems + 1] = { kind = "unknown", word = word, from = token.from, to = token.to, fix = fix and (prefix .. fix) or nil }
		end
		return
	end
	local name, value = match(word, "^([^:]+):?(.*)$")
	name = lower(gsub(name or word, "%s+", ""))
	local negated = false
	if CONDITIONS[name] == nil and sub(name, 1, 2) == "no" and CONDITIONS[sub(name, 3)] ~= nil then
		negated, name = true, sub(name, 3)
	end
	if CONDITIONS[name] == nil then
		local known = {}
		for k in pairs(CONDITIONS) do known[k] = true end
		local fix = Nearest(name, known)
		-- a negated one ("nocombt" -> "nocombat"): the rest after "no" compared too
		if not fix and sub(name, 1, 2) == "no" then
			local rest = Nearest(sub(name, 3), known)
			if rest then fix = "no" .. rest end
		end
		-- the value stays ("modd:shift" -> "mod:shift")
		if fix and value and value ~= "" then fix = fix .. ":" .. value end
		problems[#problems + 1] = { kind = "unknown", word = word, from = token.from, to = token.to, fix = fix }
		return
	end
	if name == "harm" then out.kind = negated and "friend" or "enemy" return end
	if name == "help" then out.kind = negated and "enemy" or "friend" return end
	local said
	if (name == "mod" or name == "modifier") and value ~= "" and not negated then
		local keys = {}
		for key in value:gmatch("[^/]+") do keys[#keys + 1] = MODS[lower(key)] or key end
		said = "with " .. table.concat(keys, " or ") .. " held"
	elseif negated then
		said = NEGATED[name] or ("when not " .. name)
	else
		said = CONDITIONS[name] or ("when " .. name)
	end
	out.says[#out.says + 1] = said
end

-- What one [group] says: "the enemy under the pointer if alive"; target is the default unit's phrase.
local function GroupPhrase(group, problems)
	local out = { says = {} }
	for _, token in ipairs(group.tokens) do ReadToken(token, out, problems) end
	local who
	local unit = out.unit or "target"
	if out.kind and (unit == "mouseover" or unit == "target" or unit == "focus") then
		local where = unit == "mouseover" and "under the pointer" or (unit == "focus" and "you focus on" or "you target")
		who = "the " .. out.kind .. " " .. where
		if unit == "target" then who = "your target if " .. (out.kind == "enemy" and "an enemy" or "a friend") end
	else
		who = UnitPhrase(unit)
	end
	local tail = #out.says > 0 and (" " .. table.concat(out.says, ", ")) or ""
	return who, tail, out
end

-- Splits "a; b; c" at the semicolons that are not inside [ ]; each part with its first byte in the whole text.
local function Parts(text, from)
	local parts, depth, start = {}, 0, 1
	for i = 1, #text do
		local c = sub(text, i, i)
		if c == "[" then depth = depth + 1 elseif c == "]" then depth = math.max(0, depth - 1)
		elseif c == ";" and depth == 0 then
			parts[#parts + 1] = { text = sub(text, start, i - 1), from = from + start - 1 }
			start = i + 1
		end
	end
	parts[#parts + 1] = { text = sub(text, start), from = from + start - 1 }
	return parts
end

local function SlotPhrase(arg)
	local slot = tonumber(arg)
	local SLOTS = { [13] = "your top trinket", [14] = "your bottom trinket", [16] = "your main hand", [17] = "your off hand",
		[18] = "your ranged weapon", [1] = "your helm", [5] = "your chest", [6] = "your belt", [8] = "your boots",
		[10] = "your gloves", [15] = "your cloak", [11] = "your top ring", [12] = "your bottom ring" }
	return SLOTS[slot] or ("equipment slot " .. arg)
end

-- A spell or item name in a /cast or /use: checked against what the context knows. Returns the name as said.
local function CheckName(kind, name, from, ctx, problems)
	local plain = gsub(name, "^!", "")
	local cut = #name - #plain
	plain = gsub(plain, "%s*%(.-%)%s*$", "") -- "(Rank 3)"
	local key = lower(plain)
	local itemID = tonumber(match(plain, "^item:(%d+)"))
	if itemID then
		local itemName = ctx.itemName and ctx.itemName(itemID)
		local said = itemName or ("item " .. itemID)
		if ctx.items and itemName and not ctx.items[lower(itemName)] then
			problems[#problems + 1] = { kind = "bags", word = name, label = itemName, from = from, to = from + #name - 1 }
		end
		return said
	end
	if kind == "use" then
		if match(plain, "^%d+$") then return SlotPhrase(plain) end
		local bag, slot = match(plain, "^(%d+)%s+(%d+)$")
		if bag then return format("the item in bag %s, slot %s", bag, slot) end
	end
	local spells, items, later = ctx.spells or {}, ctx.items or {}, ctx.later or {}
	if spells[key] then return spells[key] end
	if items[key] then return items[key] end
	if later[key] then
		problems[#problems + 1] = { kind = "level", word = later[key].name, level = later[key].level, from = from + cut, to = from + cut + #plain - 1 }
		return later[key].name
	end
	if ctx.spellName and ctx.spellName(plain) then return plain end
	if kind == "use" and ctx.itemKnown and ctx.itemKnown(plain) then
		problems[#problems + 1] = { kind = "bags", word = plain, from = from + cut, to = from + cut + #plain - 1 }
		return plain
	end
	local candidates = {}
	for k, v in pairs(spells) do candidates[k] = v end
	if kind == "use" then for k, v in pairs(items) do candidates[k] = v end end
	local fix = Nearest(key, candidates)
	problems[#problems + 1] = { kind = "unknown", word = plain, from = from + cut, to = from + cut + #plain - 1, fix = fix }
	return plain
end

-- What a command with conditions does with its argument, in words.
local ACTS = {
	["/petattack"] = function(who) return "Your pet attacks " .. who end,
	["/startattack"] = function(who) return "Starts attacking " .. who end,
	["/stopattack"] = function() return "Stops attacking" end,
	["/stopcasting"] = function() return "Stops the cast in progress" end,
	["/stopcast"] = function() return "Stops the cast in progress" end,
	["/stopmacro"] = function() return "Stops the macro here" end,
	["/cleartarget"] = function() return "Clears your target" end,
	["/clearfocus"] = function() return "Clears your focus" end,
	["/targetenemy"] = function() return "Targets the nearest enemy" end,
	["/targetfriend"] = function() return "Targets the nearest friend" end,
	["/targetlasttarget"] = function() return "Targets your last target" end,
	["/assist"] = function(who) return "Targets what " .. who .. " targets" end,
	["/focus"] = function(who) return "Makes " .. who .. " your focus" end,
	["/petfollow"] = function() return "Your pet follows you" end,
	["/petstay"] = function() return "Your pet stays where it is" end,
	["/petpassive"] = function() return "Your pet goes passive" end,
	["/petdefensive"] = function() return "Your pet goes defensive" end,
	["/petaggressive"] = function() return "Your pet goes aggressive" end,
	["/petassist"] = function() return "Your pet assists you" end,
	["/dismount"] = function() return "Dismounts" end,
	["/cancelform"] = function() return "Leaves your form" end,
}

local VERBS = { Casts = true, Uses = true, Targets = true, Your = true, Starts = true, Stops = true, Clears = true,
	Makes = true, Puts = true, Cancels = true, Clicks = true, Runs = true, Dismounts = true, Leaves = true }

local function ReadConditional(cmd, rest, restFrom, ctx, problems)
	local parts = Parts(rest, restFrom)
	local sentences = {}
	for _, part in ipairs(parts) do
		local groups, arg, argFrom = Groups(part.text, part.from)
		local phrases = {}
		for _, group in ipairs(groups) do
			local who, tail = GroupPhrase(group, problems)
			phrases[#phrases + 1] = { who = who, tail = tail, empty = #group.tokens == 0 }
		end
		if #phrases == 0 then phrases[1] = { who = "your target", tail = "", empty = true, implicit = true } end
		local said
		if cmd == "/cast" or cmd == "/spell" or cmd == "/use" then
			if arg == "" then
				said = (cmd == "/use") and "Uses nothing (no item named)" or "Casts nothing (no spell named)"
			else
				local name = CheckName(cmd == "/use" and "use" or "cast", arg, argFrom, ctx, problems)
				if phrases[1].implicit then
					said = (cmd == "/use" and "Uses " or "Casts ") .. name
				else
					local targets = {}
					for _, p in ipairs(phrases) do
						-- "your target if a friend, if alive"..."if"
						local sep = (p.tail ~= "" and find(p.who, " if ", 1, true)) and "," or ""
						targets[#targets + 1] = "on " .. p.who .. sep .. p.tail
					end
					said = name .. " " .. table.concat(targets, ", else ")
				end
			end
		elseif cmd == "/castsequence" then
			local reset, list = match(arg, "^reset=(%S+)%s*(.*)$")
			list = list or arg
			local listFrom = argFrom + (#arg - #list)
			local names, pos = {}, 1
			for piece in (list .. ","):gmatch("([^,]*),") do
				local name, nameFrom = Trim(piece, listFrom + pos - 1)
				if name ~= "" then names[#names + 1] = CheckName("cast", name, nameFrom, ctx, problems) end
				pos = pos + #piece + 1
			end
			said = "Casts " .. table.concat(names, ", ") .. " in turn"
			if reset then
				local how = {}
				for r in reset:gmatch("[^/]+") do
					if tonumber(r) then how[#how + 1] = "after " .. r .. " s"
					elseif r == "target" then how[#how + 1] = "on a new target"
					elseif r == "combat" then how[#how + 1] = "after combat"
					else how[#how + 1] = "with " .. (MODS[r] or r) end
				end
				said = said .. "; starts over " .. table.concat(how, " or ")
			end
		elseif cmd == "/castrandom" or cmd == "/userandom" then
			said = "Casts one of these at random: " .. arg
		elseif cmd == "/target" or cmd == "/tar" or cmd == "/targetexact" then
			said = arg ~= "" and ("Targets " .. arg) or ("Targets " .. phrases[1].who)
		elseif cmd == "/equip" or cmd == "/equipslot" then
			said = "Puts on " .. arg
		elseif cmd == "/cancelaura" then
			said = "Cancels " .. arg
		elseif cmd == "/click" then
			said = "Clicks " .. arg
		elseif cmd == "/tm" or cmd == "/targetmarker" then
			said = "Puts raid mark " .. arg .. " on " .. phrases[1].who
		elseif ACTS[cmd] then
			said = ACTS[cmd](phrases[1].who) .. (phrases[1].implicit and "" or phrases[1].tail)
		else
			said = "Runs " .. cmd .. (arg ~= "" and (" " .. arg) or "")
		end
		-- "...; otherwise casts Serpent Sting": a later sentence's own verb in lower case (never a spell's name)
		local verb = #sentences > 0 and match(said, "^(%u%l+)")
		if verb and VERBS[verb] then said = lower(sub(said, 1, 1)) .. sub(said, 2) end
		sentences[#sentences + 1] = said
	end
	return table.concat(sentences, "; otherwise ")
end

local CHAT = { ["/say"] = "Says", ["/s"] = "Says", ["/yell"] = "Yells", ["/y"] = "Yells", ["/party"] = "Tells your party",
	["/p"] = "Tells your party", ["/raid"] = "Tells your raid", ["/ra"] = "Tells your raid", ["/guild"] = "Tells your guild",
	["/g"] = "Tells your guild", ["/emote"] = "Emotes", ["/e"] = "Emotes", ["/me"] = "Emotes", ["/i"] = "Tells your instance",
	["/instance"] = "Tells your instance", ["/rw"] = "Warns the raid" }

local function ReadLine(line, lineFrom, ctx)
	local problems = {}
	local text, from = Trim(line, lineFrom)
	local reading
	if text == "" then return nil end
	local first = sub(text, 1, 1)
	if first == "#" then
		local tag, arg = match(text, "^#(%S*)%s*(.*)$")
		tag = lower(tag or "")
		if tag == "showtooltip" then
			reading = arg ~= "" and ("Icon and tooltip show " .. arg) or "Icon and tooltip follow what it casts"
		elseif tag == "show" then
			reading = arg ~= "" and ("Icon shows " .. arg) or "Icon follows what it casts"
		elseif tag == "spookie" then
			reading = "SpookieUI's mark: how it finds its macros"
		else
			reading = "A note; the game skips this line"
		end
	elseif first == "/" then
		local cmd, rest = match(text, "^(/%S*)%s*(.*)$") -- "/" alone too (BugSack 2026-11-09: lower(nil) at a bare slash)
		local key = lower(cmd)
		local restFrom = from + #text - #rest
		local commands = ctx.commands or {}
		if not commands[key] and not CONDITIONAL[key] then
			local fix = Nearest(key, commands)
			problems[#problems + 1] = { kind = "unknown", word = cmd, from = from, to = from + #cmd - 1, fix = fix }
			-- Read the rest as the suggested command would be, so its other mistakes show too.
			if fix and CONDITIONAL[fix] then ReadConditional(fix, rest, restFrom, ctx, problems) end
			reading = "Not a command the game knows"
		elseif CONDITIONAL[key] then
			reading = ReadConditional(key, rest, restFrom, ctx, problems)
		elseif CHAT[key] then
			reading = CHAT[key] .. (rest ~= "" and (": " .. rest) or "")
		elseif key == "/run" or key == "/script" then
			reading = "Runs Lua code"
		else
			reading = "Runs " .. cmd .. (rest ~= "" and (" " .. rest) or "")
		end
	else
		reading = "Says this in chat"
	end
	return { reading = reading, problems = problems, from = from, to = from + #text - 1 }
end

--------------------------------------------------------------------------------
-- The whole macro
--------------------------------------------------------------------------------

function Lint.Read(text, ctx)
	ctx = ctx or {}
	text = type(text) == "string" and text or ""
	local result = { lines = {}, problems = 0, later = 0, fixes = {}, text = text }
	local n, pos = 0, 1
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		n = n + 1
		local row = ReadLine(gsub(line, "\r$", ""), pos, ctx)
		if row then
			row.n = n
			result.lines[#result.lines + 1] = row
			for _, problem in ipairs(row.problems) do
				problem.line = n
				if problem.kind == "unknown" then result.problems = result.problems + 1 end
				if problem.kind == "level" then result.later = result.later + 1 end
				if problem.fix then result.fixes[#result.fixes + 1] = problem end
			end
		end
		pos = pos + #line + 1
	end
	return result
end

-- The text with one problem's word replaced by its fix (nil when the word is no longer where it was).
function Lint.Apply(text, problem)
	if not (problem and problem.fix and problem.from and problem.to) then return nil end
	if sub(text, problem.from, problem.to) ~= problem.word then return nil end
	return sub(text, 1, problem.from - 1) .. problem.fix .. sub(text, problem.to + 1)
end

-- Every fix at once, from the last to the first so the earlier positions hold.
function Lint.ApplyAll(text, fixes)
	local list = {}
	for _, fix in ipairs(fixes or {}) do list[#list + 1] = fix end
	table.sort(list, function(a, b) return a.from > b.from end)
	for _, fix in ipairs(list) do text = Lint.Apply(text, fix) or text end
	return text
end
