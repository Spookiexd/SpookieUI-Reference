-- The options search (docs/design-audit/2026-09-28-options-search.md, with its "Motion v2"). A field in the options
-- window's header; while it holds a query, a list of results replaces the page: grouped by page, each row with where
-- the option lives and its current value. Enter (or a click) opens the page on that option's tab, scrolled so its row
-- sits a third of the way down, and marks the row (Motion.Locate). Esc steps back.
-- The engine (index, words, synonyms, scoring) is a port of the mockup's reference implementation
-- (docs/mockups/options-search.html, between ENGINE-START and ENGINE-END). Our own frames only: nothing here touches
-- a Blizzard frame, so combat changes nothing except Ctrl+F (a keyboard hook that may only change out of combat).

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local Search = {}
ns.Search = Search

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

local STOP = {}
for word in ("the a an of on in to and for at by with my is it its change set make setting settings option options how"):gmatch("%S+") do STOP[word] = true end

-- Spelling variants are one word: the index and the query are both written in the addon's American spelling.
local CANON = { colour = "color", colours = "colors", coloured = "colored", grey = "gray", greyed = "grayed", centre = "center", favourite = "favorite" }

-- Synonyms and WoW shorthand: extra alternatives (quality 0.9). Keys of 3 letters or less are abbreviations: they
-- match only whole words literally ("tot" is Target of Target, never Totems or "total"). Add freely.
Search.SYNONYMS = {
	castbar = { "cast bar" }, cb = { "cast bar" }, casting = { "cast" }, hp = { "health" },
	tot = { "target of target" }, targettarget = { "target of target" }, xp = { "experience" }, exp = { "experience" },
	np = { "nameplate" }, nameplate = { "plate" }, uf = { "unit frames" }, unitframe = { "unit frames" }, unitframes = { "unit frames" },
	aura = { "buff", "debuff" }, auras = { "buffs", "debuffs" }, dot = { "debuff" }, dots = { "debuffs" },
	cd = { "sweep" }, cooldown = { "sweep" }, cooldowns = { "sweep" }, swipe = { "sweep" },
	fade = { "opacity", "faded" }, alpha = { "opacity", "fade" }, transparency = { "opacity" }, transparent = { "opacity" }, opacity = { "fade" },
	typeface = { "font" }, fonts = { "font" }, mono = { "sharp" }, monochrome = { "sharp" }, pixel = { "sharp" }, bg = { "background" },
	big = { "size", "scale" }, bigger = { "size", "scale" }, larger = { "size", "scale" }, scale = { "size" }, size = { "scale" },
	pos = { "position", "offset" }, move = { "position", "offset" }, anchor = { "position" }, offset = { "position" }, position = { "offset" },
	dps = { "damage meter" }, dmg = { "damage" }, meter = { "damage meter" }, details = { "damage meter" }, recount = { "damage meter" },
	swing = { "swing timer" }, autoattack = { "swing" }, melee = { "swing" }, autoshot = { "swing", "ranged" },
	tt = { "tooltips" }, tooltip = { "tooltips" }, id = { "ids" }, spellid = { "spell ids" }, itemid = { "item ids" }, mm = { "minimap" },
	lfg = { "group finder" }, lfd = { "group finder" }, queue = { "group finder" }, bags = { "bag bar" }, micromenu = { "micro menu" },
	ammo = { "ammunition" }, bullets = { "ammunition" }, taunt = { "growl" }, durability = { "repair" }, autoaccept = { "accept quests" },
	turnin = { "hand in" }, handin = { "hand in" }, gossip = { "talk" }, dialog = { "talk" }, mailbox = { "mail" },
	whisper = { "whispers" }, tell = { "whispers" }, tells = { "whispers" },
	zoom = { "camera", "distance" }, maxzoom = { "camera" }, face = { "portrait" }, ["3d"] = { "portrait" },
	classcolor = { "class color" }, classcolour = { "class color" }, dragon = { "elite" }, horde = { "faction" }, alliance = { "faction" },
	overlap = { "stack", "room" }, waypoint = { "arrow" }, tomtom = { "arrow" }, coords = { "arrow" },
	fp = { "flight" }, taxi = { "flight" }, ghost = { "corpse" }, dead = { "corpse" }, death = { "corpse" }, hs = { "hearthstone" }, hearth = { "hearthstone" },
	trainer = { "training" }, kick = { "interrupted" }, interrupt = { "interrupted" }, uninterruptible = { "cannot be interrupted" }, shield = { "cannot be interrupted" },
	animation = { "motion" }, animations = { "motion" }, bug = { "errors" }, bugs = { "errors" }, lua = { "errors" }, esc = { "esc menu" },
	wizard = { "setup" }, profile = { "setup" }, timer = { "time" }, ding = { "sound" }, instance = { "dungeons", "group instances" },
}

-- Entry-side words a player uses that a name, section and tip lack. A schema may say the same with `search = "..."`
-- on a page, section or option; these cover modules that do not yet. Keyed by a page's title or by the title of a
-- module whose sections a page shows (menu v3: "Map and arrow" is navigation's, on Arrow and route, Map and Library
-- Books).
Search.PAGE_KEYWORDS = {
	["Damage meter"] = "dps details recount skada", ["Swing timer"] = "auto attack melee autoshot",
	["Map and arrow"] = "waypoint tomtom coordinates navigation", Route = "travel path", Training = "trainer spells",
	Tooltips = "tooltip", Quests = "quest", Mail = "mailbox", ["Which plates"] = "show hide", ["Buffs and debuffs"] = "auras",
	Frames = "player target focus", Dungeons = "instance dungeon quests entrance", ["Class quests"] = "class quest chain",
	["Hunter pets"] = "pet abilities beasts tame",
}
Search.OPTION_KEYWORDS = {
	["Reduce motion"] = "animation", ["Darkening sweep"] = "cooldown", ["Edge light"] = "cooldown", ["Zoom out further"] = "max distance",
	["Ammo into the pouch"] = "tidy quiver", -- Modules/QoL/AmmoTidy.lua: "ammo tidy" is how its notes name it
}
-- The menu titles of 0.94.x (the old F.MENU of Data/Features.lua) that were not their module's title, by module id: a
-- page showing the module keeps the old name findable ("item level and marks" finds Character panel).
Search.OLD_NAMES = {
	nameplatesGeneral = "Nameplates", plateAuras = "Plate auras", unitFrames = "Unit frames", xpBar = "XP bars",
	characterPanel = "Item level and marks", merchant = "Merchant and ammo", qol = "Chat and screen",
}

local APOSTROPHE = "\226\128\153"
local DOT, CRUMB, ELLIPSIS = " \194\183 ", " \226\128\186 ", "\226\128\166"

local function Norm(text)
	text = tostring(text or ""):lower():gsub(APOSTROPHE, ""):gsub("'", "")
	text = text:gsub("[^%w%%]+", " ")
	return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Words(text)
	local out = {}
	for word in Norm(text):gmatch("%S+") do out[#out + 1] = CANON[word] or word end
	return out
end

-- Damerau-Levenshtein (optimal string alignment): typo tolerance for words of 4+ letters.
local function Distance(a, b)
	local m, n = #a, #b
	local d = {}
	for i = 0, m do d[i] = { [0] = i } end
	for j = 0, n do d[0][j] = j end
	for i = 1, m do
		local ai, aPrev = a:byte(i), a:byte(i - 1)
		for j = 1, n do
			local bj = b:byte(j)
			local value = math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (ai == bj and 0 or 1))
			if i > 1 and j > 1 and ai == b:byte(j - 1) and aPrev == bj then value = math.min(value, d[i - 2][j - 2] + 1) end
			d[i][j] = value
		end
	end
	return d[m][n]
end

--------------------------------------------------------------------------------
-- Matching and scoring
--------------------------------------------------------------------------------

-- Index fields, in the order a tie between fields is decided, and their weights.
-- feature: the names of the Modules overview's tiles a page or row switches (Features.lua), so a tile's name finds
-- where it is set (spec 2026-10-11 section 2: "Search stays, and searches tiles too"); their lines go into the tip.
local FIELDS = { "label", "kw", "feature", "choice", "section", "tab", "page", "group", "tip" }
local WEIGHT = { label = 10, kw = 8, feature = 7, choice = 6, section = 5, tab = 5, page = 4, group = 3, tip = 2 }
-- Short fields: typos and inside-a-word matches count there, never in tips (where they turn up noise).
local STRONG = { label = true, feature = true, choice = true, section = true, tab = true, page = true, group = true }
local ENDINGS = { s = true, es = true, ed = true, d = true, ing = true }

local index, vocab, vocabList -- the entries, every word they hold (set and list)
local memoScore, memoKind = {}, {}

-- How well query word q matches field word w: 1 exact, 0.9 an ending (s, es, ed, d, ing), ~0.8-1 a prefix (x 0.6
-- when the prefix is itself a known word: "text" is not half of "texture"), 0.6 / 0.5 a typo, 0.4 inside a word.
-- kind tells the highlighter what to paint: "pre" (the typed letters) or "all" (the whole word).
local function MatchWordRaw(q, w, literalOnly, field)
	if q == w then return 1, "all" end
	if literalOnly then return nil end
	local lq, lw = #q, #w
	if lw > lq and w:sub(1, lq) == q then
		if ENDINGS[w:sub(lq + 1)] then return 0.9, "all" end
		-- one letter: only as the start of a word in a label
		if lq >= 2 or q:find("%d") or field == "label" then
			return (0.8 + 0.2 * lq / lw) * (vocab[q] and 0.6 or 1), "pre"
		end
	end
	if lq > lw and lw >= 3 and q:sub(1, lw) == w and ENDINGS[q:sub(lw + 1)] then return 0.9, "all" end
	if not STRONG[field] then return nil end
	if lq >= 4 and lw >= 3 then
		local limit = lq >= 8 and 2 or 1
		if math.abs(lq - lw) <= limit and Distance(q, w) <= limit then return 0.6, "all" end
		if lq >= 5 then
			for length = lq - 1, lq + 1 do
				if length < lw and length >= 5 and Distance(q, w:sub(1, length)) <= limit then return 0.5, "all" end
			end
		end
		if w:find(q, 1, true) then return 0.4, "all" end
	end
	return nil
end

-- The same, remembered per (q, w, kind of field) for the length of one search: a query scores ~400 entries.
local function MatchWord(q, w, literalOnly, field)
	local key = q .. "\1" .. w .. "\1" .. (literalOnly and "L" or field == "label" and "B" or STRONG[field] and "S" or "W")
	local score = memoScore[key]
	if score == nil then
		local kind
		score, kind = MatchWordRaw(q, w, literalOnly, field)
		memoScore[key] = score or false
		memoKind[key] = kind
		return score, kind
	end
	if score == false then return nil end
	return score, memoKind[key]
end

local function VocabHasPrefix(prefix)
	for _, word in ipairs(vocabList) do
		if word:sub(1, #prefix) == prefix then return true end
	end
	return false
end

-- A query: its words (stop words dropped unless nothing else is left), each with its alternatives: itself,
-- its synonyms, and a run-together word split in two ("castbar", "healthtext").
local function ParseQuery(text)
	local tokens = Words(text)
	local kept = {}
	for _, token in ipairs(tokens) do if not STOP[token] then kept[#kept + 1] = token end end
	if #kept > 0 then tokens = kept end
	local units = {}
	for _, token in ipairs(tokens) do
		local synonyms = Search.SYNONYMS[token]
		local alts = { { w = { token }, q = 1, literalOnly = #token <= 3 and synonyms ~= nil } }
		for _, phrase in ipairs(synonyms or {}) do alts[#alts + 1] = { w = Words(phrase), q = 0.9 } end
		if not synonyms and not vocab[token] and #token >= 5 then
			for i = 2, #token - 2 do
				local a, b = token:sub(1, i), token:sub(i + 1)
				if vocab[a] and VocabHasPrefix(b) then
					alts[#alts + 1] = { w = { a, b }, q = 0.85 }
					break
				end
			end
		end
		units[#units + 1] = { token = token, alts = alts }
	end
	return units
end

-- Best match of one alternative in one field. One word: its best word. A phrase (a synonym, a split word): its
-- words in order and side by side, or nothing.
local function AltInField(alt, fieldWords, field)
	local words = alt.w
	if #words == 1 then
		local literal = alt.literalOnly or (#words[1] == 1 and field ~= "label")
		local best = 0
		for _, word in ipairs(fieldWords) do
			local score = MatchWord(words[1], word, literal, field)
			if score and score > best then best = score end
		end
		return best * alt.q
	end
	local best = 0
	for i = 1, #fieldWords - #words + 1 do
		local least = 1
		for j = 1, #words do
			local score = MatchWord(words[j], fieldWords[i + j - 1], false, field)
			least = score and math.min(least, score) or 0
			if least == 0 then break end
		end
		if least > best then best = least end
	end
	return best * alt.q
end

-- Every word of a label (stop words aside) matched by a query word of its own: a query word is used once, so "target"
-- typed once does not cover "Target of Target".
local function Covered(labelWords, units)
	local used = {}
	for _, word in ipairs(labelWords) do
		if not STOP[word] then
			local found = false
			for u, unit in ipairs(units) do
				if not used[u] then
					for _, alt in ipairs(unit.alts) do
						if #alt.w == 1 and MatchWord(alt.w[1], word, alt.literalOnly, "label") then found = true break end
					end
					if found then used[u] = true break end
				end
			end
			if not found then return false end
		end
	end
	return true
end

local function ScoreEntry(entry, units, queryNorm)
	local total, inLabel, fields, typos = 0, 0, {}, 0
	for u, unit in ipairs(units) do
		local best, bestField = 0, nil
		for _, field in ipairs(FIELDS) do
			local fieldWords = entry.words[field]
			if #fieldWords > 0 then
				for _, alt in ipairs(unit.alts) do
					local score = WEIGHT[field] * AltInField(alt, fieldWords, field)
					if score > best then best, bestField = score, field end
				end
			end
		end
		if best == 0 then return nil end
		-- a page or a section is a result only for the words in its own name (or its keywords)
		if (entry.kind == "section" or entry.kind == "page") and bestField ~= "label" and bestField ~= "kw" and bestField ~= "feature" then return nil end
		total = total + best
		fields[u] = bestField
		if bestField == "label" then inLabel = inLabel + 1 end
		-- a typo or inside-a-word match (0.6 and under): the label bonuses below are for the words as typed
		if best < WEIGHT[bestField] * 0.7 then typos = typos + 1 end
	end
	-- (2026-11-30, report 034220: "loot" listed the section Look first - a one-letter typo took every label bonus)
	local allInLabel = inLabel == #units and typos == 0
	if allInLabel then total = total + 6 end
	-- The label holds nothing the query lacks: every word of it is matched, each by its own query word. The user,
	-- 2026-10-01: "..." listed "Debuffs on target and focus" above "Debuffs on Target of Target"
	-- (both hold debuff, target, target; only the second holds nothing else).
	if allInLabel and Covered(entry.words.label, units) then total = total + 8 end
	if entry.labelNorm == queryNorm then total = total + 10 end
	-- The query is a page's former name, whole ("item level and marks", 0.94.x's title of Character panel; "merchant",
	-- "gear": a module's old title): the page gets the bonuses its label would - all in the label (6), nothing left over
	-- (8), the whole label (10), a page's (8) - on its keyword weight (8 a word, the label's 10), so it comes before a
	-- row or section that only shares a word ("Enchants", Reminders' "Gear") and after a page whose title it is ("auras":
	-- Auras before Enemy plates, whose Auras tab is the old Plate auras). Menu v3 Task 18.
	if entry.formerNorm and entry.formerNorm[queryNorm] and not allInLabel then total = total + 6 + 8 + 10 + 8 end
	if entry.choiceNorm[queryNorm] then total = total + 14 end -- the query is a value's name: 3D, Thick, Crest
	if entry.kind == "page" and allInLabel then total = total + 8 end
	if entry.kind == "section" and allInLabel then total = total + 4 end
	-- several words that all land in one section, tab or page title belong together ("hp text": Health text on the bar)
	if #units > 1 then
		local same = true
		for u = 2, #fields do if fields[u] ~= fields[1] then same = false end end
		if same and (fields[1] == "section" or fields[1] == "tab" or fields[1] == "page") then total = total + 3 end
	end
	if entry.dependsOn and entry.dependsOn ~= "enabled" then total = total - 1 end -- a dependant after its parent
	if entry.wrongClass then total = total - 3 end
	return total, fields
end

--------------------------------------------------------------------------------
-- The index: one entry per page, section and option (a set's members included), by menu v3's pages (Menu.lua): every
-- page in menu order (Menu.PageKeys), its tabs and sections as drawn (Menu.Compose). An entry's pageId is the page key,
-- its tabIndex the page's own tab, its module the module whose settings the row is (section.module: Chat and screen >
-- Screen shows the FPS counter's rows, read from the fps db).
--------------------------------------------------------------------------------

local function TextOf(value)
	if type(value) == "function" then
		local ok, result = pcall(value)
		value = ok and result or nil
	end
	return type(value) == "string" and value or nil
end

local function ChoicesOf(option)
	local list = option.choices
	if type(list) == "function" then
		local ok, result = pcall(list)
		list = ok and result or nil
	end
	return type(list) == "table" and list or {}
end

local function AddEntry(entry)
	entry.words = {}
	for _, field in ipairs(FIELDS) do
		local text = entry.text[field]
		local words = (text and text ~= "") and Words(text) or {}
		entry.words[field] = words
		for _, word in ipairs(words) do vocab[word] = true end
	end
	entry.labelNorm = Norm(entry.text.label)
	entry.choiceNorm = {}
	for _, label in ipairs(entry.choiceLabels or {}) do entry.choiceNorm[Norm(label)] = true end
	entry.order = #index + 1
	index[entry.order] = entry
end

-- A row that only drives something on the page, not a setting (`searchHidden = true` on the option: Owned's Forget).
local function Hidden(option)
	return option.searchHidden
end

-- The tiles a page stands for as a whole (its search words: a tile's name finds the page): the tiles placed on it
-- (Menu.Tiles) that are a module's On switch or have no switch of their own (Features.lua F.IsPageTile).
local function PageTiles(key)
	local out = {}
	for _, f in ipairs(ns.Menu.Tiles(key)) do
		if ns.Features.IsPageTile(f) then out[#out + 1] = f end
	end
	return out
end

-- The class a whole page is for: its tabs' source modules' classOnly, when they all share one (Hunter pets).
local function PageClass(tabs)
	local class
	for index, tab in ipairs(tabs) do
		local def = ns.modules[tab.src]
		local own = def and def.classOnly
		if index == 1 then class = own elseif own ~= class then return nil end
	end
	return class
end

function Search.BuildIndex()
	index, vocab, vocabList = {}, {}, {}
	local _, playerClass = UnitClass("player")
	local labelsByKey = {} -- module id -> option key -> label: a dependant's "needs <parent>"
	local F, Tree = ns.Features, ns.Menu
	for pageOrder, key in ipairs(Tree.PageKeys()) do
		local page, tabs = Tree.Page(key), Tree.Compose(key) or {}
		local title, group = page.title, Tree.GroupTitle(key)
		-- The page's words: its own keywords, and each source module's (its schema's search words, its title and its
		-- 0.94.x menu title), so an old page name stays findable ("Gear", "Item level and marks", "Buffs and debuffs").
		local words, seen, former = {}, {}, {}
		local function Word(text, isName)
			if text and text ~= "" and text ~= title then
				if isName then former[Norm(text)] = true end
				if not seen[text] then
					seen[text] = true
					words[#words + 1] = text
				end
			end
		end
		Word(Search.PAGE_KEYWORDS[title])
		for _, tab in ipairs(tabs) do
			local def = ns.modules[tab.src]
			if def then
				-- the whole old name ranks a page as its label would only on the module's home (Menu.Locate): Threat
				-- shows unit frames' orb, but "unit frames" is the Frames page
				local home = Tree.Locate(tab.src) == key
				Word(def.page and TextOf(def.page.search))
				Word(Search.PAGE_KEYWORDS[def.title])
				Word(def.title, home)
				Word(Search.OLD_NAMES[tab.src], home)
			end
		end
		local pageTitles, pageLines = F.Words(PageTiles(key))
		local showsTabs = #tabs > 1 or page.forceTabs
		local tabTitles
		if showsTabs then
			tabTitles = {}
			for i, tab in ipairs(tabs) do tabTitles[i] = tab.title end
		end
		local pageClass = PageClass(tabs)
		AddEntry({ kind = "page", pageId = key, pageOrder = pageOrder, pageKind = page.kind, tabs = tabTitles, formerNorm = former,
			hasSwitch = page.kind == "category" or page.kind == "guide", -- the title row's switch (Panel: SetPage / SetTab / SetGuide)
			classOnly = pageClass, wrongClass = pageClass ~= nil and pageClass ~= playerClass,
			text = { label = title, group = group ~= title and group or nil, kw = table.concat(words, " "), feature = pageTitles, tip = pageLines } })
		for tabIndex, tab in ipairs(tabs) do
			local tabTitle = showsTabs and tab.title or nil
			for _, section in ipairs(tab.sections or {}) do
				local module = section.module or tab.src
				local def = ns.modules[module]
				local classOnly = section.classOnly or (def and def.classOnly)
				local wrongClass = classOnly ~= nil and classOnly ~= playerClass
				labelsByKey[module] = labelsByKey[module] or {}
				local options = section.options or {}
				local sectionTitle = section.title ~= title and section.title or nil
				-- An LK row's label says what its checks do ("Show": Spell name, Spell icon). A ref names its option by key
				-- or label, or is the option itself (a regrouped tab's rows, Menu.lua REGROUP).
				-- A heading row names the rows under it (a regrouped section: Target of target > Debuffs): its words go with
				-- the section's, so "debuff on target of target" finds that section, not each row in it.
				local rowLabel, headingOf, headings, heading = {}, {}, {}, nil
				for _, refs in ipairs(section.rows or {}) do
					if refs.heading then
						heading = refs.heading
						if not headings[heading] then
							headings[heading] = true
							headings[#headings + 1] = heading
						end
					end
					if heading then
						for _, ref in ipairs(refs) do
							for _, option in ipairs(options) do
								if option == ref or option.key == ref or option.label == ref then headingOf[option] = heading end
							end
						end
					end
					if refs.label then
						for _, ref in ipairs(refs) do
							for _, option in ipairs(options) do
								if option == ref or option.key == ref or option.label == ref then rowLabel[option] = refs.label end
							end
						end
					end
				end
				local shown = 0
				for _, option in ipairs(options) do
					if not Hidden(option) then shown = shown + 1 end
				end
				if shown > 1 and sectionTitle then
					-- The jump's target: the schema's own section; a made section (Ammo, a regrouped one) has none, so its
					-- first row stands for it.
					AddEntry({ kind = "section", pageId = key, pageOrder = pageOrder, tabIndex = tabIndex, module = module,
						sectionRef = section.source, firstOption = options[1], n = shown, classOnly = classOnly, wrongClass = wrongClass,
						text = { label = section.title, tab = tabTitle, page = title, group = group, kw = TextOf(section.search) } })
				end
				-- A heading's rows as a result of their own, "Target of target › Debuffs" (0.94.x's section "Debuffs on
				-- Target of Target"), opening on its first row. Only in a regrouped section (no schema section behind it,
				-- Menu.lua REGROUP): there a heading stands for a whole old section; elsewhere it is a sub-heading
				-- (Layout, Time) whose rows the section's own result already covers (Menu v3 Task 18).
				for _, name in ipairs(section.source == nil and headings or {}) do
					local first, n = nil, 0
					for _, option in ipairs(options) do
						if headingOf[option] == name and not Hidden(option) then
							first, n = first or option, n + 1
						end
					end
					if n > 1 then
						AddEntry({ kind = "section", pageId = key, pageOrder = pageOrder, tabIndex = tabIndex, module = module,
							firstOption = first, n = n, classOnly = classOnly, wrongClass = wrongClass, sectionName = sectionTitle, heading = name,
							text = { label = (sectionTitle and (sectionTitle .. CRUMB) or "") .. name, tab = tabTitle, page = title, group = group } })
					end
				end
				for _, option in ipairs(options) do
					if option.label and not Hidden(option) then
						local function Add(member, parent)
							local choices = ChoicesOf(member)
							local labels = {}
							for i, choice in ipairs(choices) do labels[i] = tostring(choice.label or choice.value) end
							local keywords = (TextOf(member.search) or Search.OPTION_KEYWORDS[member.label] or "") .. " " .. (not parent and rowLabel[option] or "")
							if member.key then labelsByKey[module][member.key] = member.label end
							local rowTitles, rowLines = F.Words(F.RowTiles(module, member.key, member.label))
							local tipText = TextOf(member.tip)
							if rowLines then tipText = (tipText and (tipText .. " ") or "") .. rowLines end
							AddEntry({ kind = "option",
								pageId = key, pageOrder = pageOrder, tabIndex = tabIndex, module = module, sectionRef = section.source, option = member, parent = parent,
								dependsOn = member.dependsOn or (parent and parent.dependsOn), dependsOff = (member.dependsOn or not parent) and member.dependsOff or (not member.dependsOn and parent and parent.dependsOff) or nil, enabledIf = member.enabledIf or (parent and parent.enabledIf),
								choices = choices, choiceLabels = labels, rowLabel = not parent and rowLabel[option] or nil,
								sectionName = sectionTitle, heading = headingOf[option],
								classOnly = classOnly, wrongClass = wrongClass,
								text = { label = member.label, kw = keywords, choice = table.concat(labels, " "),
									section = headingOf[option] and ((sectionTitle or "") .. " " .. headingOf[option]) or sectionTitle, tab = tabTitle,
									page = title, group = group, tip = tipText, feature = rowTitles } })
						end
						Add(option)
						for _, extra in ipairs(option.with or {}) do
							if extra.label and not Hidden(extra) then Add(extra, option) end
						end
					end
				end
			end
		end
	end
	-- The parent a dependant waits for, by its module (it may sit on another tab or page than the row).
	for _, entry in ipairs(index) do
		if entry.dependsOn and entry.module then entry.parentLabel = labelsByKey[entry.module] and labelsByKey[entry.module][entry.dependsOn] end
	end
	for word in pairs(vocab) do vocabList[#vocabList + 1] = word end
	table.sort(vocabList)
	return #index
end

-- The schemas changed (a module added a page): the next search indexes again.
function Search.Invalidate()
	index = nil
end

-- result = { units, groups = { { pageId, pageOrder, best, list = { hit } } }, total }; hit = { e = entry, score, fields }
function Search.Find(text)
	if not index then Search.BuildIndex() end
	memoScore, memoKind = {}, {}
	local units = ParseQuery(text)
	local result = { units = units, groups = {}, total = 0 }
	if #units == 0 then return result end
	local queryNorm = Norm(text)
	local hits = {}
	for _, entry in ipairs(index) do
		local score, fields = ScoreEntry(entry, units, queryNorm)
		if score then hits[#hits + 1] = { e = entry, score = score, fields = fields } end
	end
	-- An option that matched no word in its own name, keywords or values - only where it lives (section, tab, page)
	-- or its tip - is listed only when nothing better was found. The user, 2026-10-01: "..."
	-- listed every option of "Debuffs on target and focus" and "Buffs on target and focus" one by one.
	local OWN = { label = true, kw = true, choice = true }
	local function Own(hit)
		if hit.e.kind == "section" or hit.e.kind == "page" then return true end
		for _, field in pairs(hit.fields) do
			if OWN[field] then return true end
		end
		return false
	end
	local kept = {}
	for _, hit in ipairs(hits) do
		if Own(hit) then kept[#kept + 1] = hit end
	end
	if #kept > 0 then hits = kept end
	table.sort(hits, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.e.order < b.e.order
	end)
	local byPage = {}
	for _, hit in ipairs(hits) do
		local group = byPage[hit.e.pageId]
		if not group then
			group = { pageId = hit.e.pageId, pageOrder = hit.e.pageOrder, best = hit.score, list = {} }
			byPage[hit.e.pageId] = group
			result.groups[#result.groups + 1] = group
		end
		group.list[#group.list + 1] = hit
	end
	table.sort(result.groups, function(a, b)
		if a.best ~= b.best then return a.best > b.best end
		return a.pageOrder < b.pageOrder
	end)
	result.total = #hits
	return result
end

-- "Did you mean": each word that matched nothing replaced by the closest known word, when it is 1-2 letters away.
local function Suggest(units)
	local fixes, changed = {}, false
	for u, unit in ipairs(units) do
		local any = false
		for _, entry in ipairs(index) do
			for _, field in ipairs(FIELDS) do
				if #entry.words[field] > 0 then
					for _, alt in ipairs(unit.alts) do
						if AltInField(alt, entry.words[field], field) > 0 then any = true break end
					end
				end
				if any then break end
			end
			if any then break end
		end
		if any then
			fixes[u] = unit.token
		else
			local best, bestDistance = nil, 3
			if #unit.token >= 4 then
				for _, word in ipairs(vocabList) do
					if #word >= 3 and math.abs(#word - #unit.token) <= 2 then
						local distance = Distance(unit.token, word)
						if distance < bestDistance then best, bestDistance = word, distance end
					end
				end
			end
			if not best then return nil end
			fixes[u] = best
			changed = true
		end
	end
	return changed and table.concat(fixes, " ") or nil
end

--------------------------------------------------------------------------------
-- Painting text: matched letters in accent, tip snippets, values
--------------------------------------------------------------------------------

-- "|cffrrggbb" of a Style colour key.
local function KeyHex(key) return ns.Hex(Style.Color(key)) end

local function Escape(text)
	return (tostring(text or ""):gsub("|", "||"))
end

-- How many letters of a word the query paints (0: none).
local function Paint(word, units, field)
	local w = Norm(word)
	w = CANON[w] or w
	local paint = 0
	for _, unit in ipairs(units) do
		for _, alt in ipairs(unit.alts) do
			for _, q in ipairs(alt.w) do
				local score, kind = MatchWord(q, w, alt.literalOnly or (#q == 1 and field ~= "label"), field)
				if score then
					local n = kind == "pre" and #q or #w
					if n > paint then paint = n end
				end
			end
		end
	end
	return paint
end

local function Highlight(text, units, field)
	text = tostring(text or "")
	if not units then return Escape(text) end
	local out, pos, accent = {}, 1, KeyHex("accent")
	for start, word, stop in text:gmatch("()([%w%%']+)()") do
		out[#out + 1] = Escape(text:sub(pos, start - 1))
		local paint = Paint(word, units, field)
		if paint > 0 then
			-- normalized letters back onto the original word (an apostrophe is not a letter)
			local letters, cut = 0, 0
			while cut < #word and letters < paint do
				cut = cut + 1
				if word:sub(cut, cut) ~= "'" then letters = letters + 1 end
			end
			out[#out + 1] = accent .. Escape(word:sub(1, cut)) .. "|r" .. Escape(word:sub(cut + 1))
		else
			out[#out + 1] = Escape(word)
		end
		pos = stop
	end
	out[#out + 1] = Escape(text:sub(pos))
	return table.concat(out)
end

-- About 110 characters of a tooltip around its first hit, "…" where it is cut.
local function Snippet(tip, units)
	local first
	for start, word in tip:gmatch("()([%w%%']+)") do
		if Paint(word, units, "tip") > 0 then first = start break end
	end
	if not first then return nil end
	local from = 1
	local limit = math.max(1, first - 28)
	for i = limit, 1, -1 do
		if tip:sub(i, i) == " " then from = i break end
	end
	local to = math.min(#tip, from + 109)
	while to < #tip and tip:byte(to + 1) >= 128 and tip:byte(to + 1) < 192 do to = to + 1 end -- not inside a letter
	local cut = tip:sub(from, to):gsub("^%s+", ""):gsub("%s+$", "")
	return (from > 1 and ELLIPSIS or "") .. Highlight(cut, units, "tip") .. (to < #tip and ELLIPSIS or "")
end

-- A page: its title switch's state (MenuSwitches: a category page's PageOn, a guide's GuideOn). A row: its value in its
-- own module's db (entry.module), or its get().
local function CurrentValue(entry)
	local option = entry.option
	if entry.kind == "page" then
		if not entry.hasSwitch then return nil end
		local Tree = ns.Menu
		if entry.pageKind == "guide" then return Tree.GuideOn and Tree.GuideOn(entry.pageId) end
		return Tree.PageOn and Tree.PageOn(entry.pageId)
	end
	if option.get then
		local ok, value = pcall(option.get)
		return ok and value or nil
	end
	local db = entry.module and ns.GetDB(entry.module)
	return db and option.key and db[option.key]
end

-- Whether a result's option is off right now, and the parent it waits for.
local function IsOff(entry)
	if entry.kind == "page" or entry.kind == "section" then return false end
	local db = entry.module and ns.GetDB(entry.module)
	if not db then return false end
	if entry.dependsOn and entry.dependsOn ~= "enabled" and not ns.Panel.DependsMet(entry, db) then return true, entry.parentLabel end
	if entry.enabledIf then
		local ok, enabled = pcall(entry.enabledIf, db)
		if ok and not enabled then return true end
	end
	return false
end

local function ChoiceLabel(entry, value)
	for _, choice in ipairs(entry.choices) do
		if choice.value == value then return tostring(choice.label) end
	end
	if type(value) == "string" and (value:find("\\", 1, true) or value:find("/", 1, true)) then
		return (value:match("([^\\/]+)$") or value):gsub("%.%w+$", "")
	end
	return value ~= nil and tostring(value) or ""
end

local function FormatNumber(value, step)
	if type(value) ~= "number" then return "" end
	if step and step < 1 then return ("%.1f"):format(value) end
	return tostring(math.floor(value + 0.5))
end

local function HasField(hit, name)
	for _, field in ipairs(hit.fields) do if field == name then return true end end
	return false
end

-- Line 2 of a result: where it lives inside the page, then why it matched when that is not its name.
local function Line2(hit, units)
	local entry = hit.e
	if entry.kind == "page" then
		return "Page" .. (entry.tabs and (DOT .. Escape(table.concat(entry.tabs, ", "))) or "")
	end
	if entry.kind == "section" then
		return (entry.text.tab and (Escape(entry.text.tab) .. CRUMB) or "") .. "Section" .. DOT .. entry.n .. " options"
	end
	local parts, crumb = {}, {}
	if entry.text.tab then crumb[#crumb + 1] = entry.text.tab end
	if entry.sectionName then crumb[#crumb + 1] = entry.sectionName end
	if entry.heading then crumb[#crumb + 1] = entry.heading end
	if entry.rowLabel then crumb[#crumb + 1] = entry.rowLabel end
	if #crumb > 0 then parts[#parts + 1] = Escape(table.concat(crumb, CRUMB)) end
	if HasField(hit, "choice") then
		local painted = {}
		for i, label in ipairs(entry.choiceLabels) do painted[i] = Highlight(label, units, "choice") end
		parts[#parts + 1] = table.concat(painted, ", ")
	elseif HasField(hit, "tip") and entry.text.tip then
		local snippet = Snippet(entry.text.tip, units)
		if snippet then parts[#parts + 1] = snippet end
	end
	local off, parentLabel = IsOff(entry)
	if off and parentLabel then parts[#parts + 1] = "needs " .. Escape(parentLabel) end
	local plural = entry.classOnly and ns.CLASS_PLURAL[entry.classOnly]
	if entry.classOnly then parts[#parts + 1] = (plural and plural:gsub("^%l", string.upper) or entry.classOnly) .. " only" end
	return table.concat(parts, DOT)
end

--------------------------------------------------------------------------------
-- The results panel
--------------------------------------------------------------------------------

local HEIGHT = { head = 32, row = 36, more = 30, empty = 150 }
local GROUP_GAP, PER_PAGE, FOOTER = 8, 5, 26
local FIELD_REST, FIELD_OPEN = 200, 300

-- S: what the search is doing; UI: its frames.
local S = { mode = "page", items = {}, sel = 1, live = false, expanded = {}, lastInput = "", focused = false }
local UI = { pool = { head = {}, row = {}, more = {}, empty = {} }, live = {} }

local function PageTitle(pageKey)
	local page = ns.Menu.Page(pageKey)
	return page and page.title or tostring(pageKey)
end

local function SetY(frame, y)
	frame.curY = y
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", UI.list, "TOPLEFT", 0, -y)
end

local function MiniCheck(parent)
	local box = CreateFrame("Frame", nil, parent)
	box:SetSize(12, 12)
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	box.border = Style.Border(box, "line")
	box.mark = Style.Solid(box, "ARTWORK", "accent")
	box.mark:SetPoint("TOPLEFT", 3, -3)
	box.mark:SetPoint("BOTTOMRIGHT", -3, 3)
	return box
end

local Hover, Pick, OpenPageTop, TypeQuery -- defined with the keys below

local FACTORY = {}

function FACTORY.head()
	local head = CreateFrame("Button", nil, UI.list)
	-- opaque and above the bar: the chosen-row bar passes under a group title, never over it
	head.bg = Style.Solid(head, "BACKGROUND", "bg")
	head.bg:SetAllPoints()
	head.title = Style.Text(head, 14, "heading")
	head.title:SetPoint("LEFT", head, "BOTTOMLEFT", 0, HEIGHT.head / 2)
	head.count = Style.Text(head, 11, "muted")
	head.count:SetPoint("RIGHT", head, "BOTTOMRIGHT", 0, HEIGHT.head / 2)
	head.rule = Style.Solid(head, "BORDER", "heading", 0.22)
	head.rule:SetPoint("LEFT", head.title, "RIGHT", 10, 0)
	head.rule:SetPoint("RIGHT", head.count, "LEFT", -10, 0)
	head.rule:SetHeight(1)
	head:SetScript("OnClick", function(self) OpenPageTop(self.pageId) end)
	return head
end

function FACTORY.row()
	local row = CreateFrame("Button", nil, UI.list)
	row:SetHeight(HEIGHT.row)
	row.hair = Style.Solid(row, "BORDER", "hair")
	row.hair:SetPoint("TOPLEFT", 12, 0)
	row.hair:SetPoint("TOPRIGHT", 0, 0)
	row.hair:SetHeight(1)
	row.label = Style.Text(row, 12, "text")
	row.label:SetPoint("TOPLEFT", 12, -4)
	row.label:SetPoint("TOPRIGHT", -194, -4)
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	row.line2 = Style.Text(row, 11, "muted")
	row.line2:SetPoint("TOPLEFT", 12, -19)
	row.line2:SetPoint("TOPRIGHT", -194, -19)
	row.line2:SetJustifyH("LEFT")
	row.line2:SetWordWrap(false)
	-- the value, at the right: a number or a name, a small check, or a swatch
	row.value = Style.Text(row, 12, "text")
	row.value:SetPoint("RIGHT", -12, 0)
	row.value:SetWidth(170)
	row.value:SetJustifyH("RIGHT")
	row.value:SetWordWrap(false)
	row.check = MiniCheck(row)
	row.check:SetPoint("RIGHT", -12, 0)
	row.swatch = CreateFrame("Frame", nil, row)
	row.swatch:SetSize(24, 14)
	row.swatch:SetPoint("RIGHT", -12, 0)
	row.swatch.fill = row.swatch:CreateTexture(nil, "ARTWORK")
	row.swatch.fill:SetAllPoints()
	Style.Border(row.swatch, "line", "OVERLAY")
	row:SetScript("OnEnter", function(self) Hover(self.itemIndex) end)
	row:SetScript("OnClick", function(self) Pick(self.itemIndex) end)
	return row
end

function FACTORY.more()
	local more = CreateFrame("Button", nil, UI.list)
	more:SetHeight(HEIGHT.more)
	more.hair = Style.Solid(more, "BORDER", "hair")
	more.hair:SetPoint("TOPLEFT", 12, 0)
	more.hair:SetPoint("TOPRIGHT", 0, 0)
	more.hair:SetHeight(1)
	more.text = Style.Text(more, 12, "muted")
	more.text:SetPoint("LEFT", 12, 0)
	more:SetScript("OnEnter", function(self) Hover(self.itemIndex) end)
	more:SetScript("OnClick", function(self) Pick(self.itemIndex) end)
	return more
end

local function Link(parent, onClick)
	local link = CreateFrame("Button", nil, parent)
	link.text = Style.Text(link, 12, "text")
	link.text:SetPoint("LEFT")
	link:SetHeight(16)
	link:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("accent")) end)
	link:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("text")) end)
	link:SetScript("OnClick", function(self) onClick(self) end)
	function link:Set(text)
		self.text:SetText(text)
		self:SetWidth(math.ceil(self.text:GetStringWidth()) + 2)
	end
	return link
end

local TRY_WORDS = { "cast bar", "font", "fade", "minimap" }

function FACTORY.empty()
	local empty = CreateFrame("Frame", nil, UI.list)
	empty:SetHeight(HEIGHT.empty)
	empty.big = Style.Text(empty, 14, "text")
	empty.big:SetPoint("TOPLEFT", 12, -14)
	empty.fix = Link(empty, function(self) TypeQuery(self.query) end)
	empty.fix.text:SetTextColor(Style.Color("muted"))
	empty.fix:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	empty.about = Style.Text(empty, 12, "muted")
	empty.about:SetText("Search looks at every option's name, its section and page, its choices and its tooltip.")
	empty.try = Style.Text(empty, 12, "muted")
	empty.try:SetText("Try a shorter word, or one of")
	empty.links = {}
	local last = empty.try
	for i, word in ipairs(TRY_WORDS) do
		local link = Link(empty, function() TypeQuery(word) end)
		link:Set(word)
		if i == 1 then link:SetPoint("LEFT", last, "RIGHT", 8, 0) else
			local dot = Style.Text(empty, 12, "muted")
			dot:SetPoint("LEFT", last, "RIGHT", 6, 0)
			dot:SetText("\194\183")
			link:SetPoint("LEFT", dot, "RIGHT", 6, 0)
		end
		last = link
		empty.links[i] = link
	end
	empty.game = Style.Text(empty, 12, "muted")
	empty.game:SetText("Not a SpookieUI setting? The game's own are under Esc" .. CRUMB .. "Options.")
	return empty
end

local function Acquire(kind)
	local frame = table.remove(UI.pool[kind])
	if not frame then
		frame = FACTORY[kind]()
		frame.kind = kind
		frame.takesMouse = frame:IsMouseEnabled()
		frame:SetWidth(ns.Panel.CONTENT)
	end
	frame:EnableMouse(frame.takesMouse)
	local base = UI.list:GetFrameLevel()
	frame:SetFrameLevel(base + (kind == "head" and 3 or 2))
	Motion.Stop(frame, "y")
	Motion.Stop(frame, "alpha")
	frame:SetAlpha(1)
	frame:Show()
	return frame
end

local function Release(frame)
	Motion.Stop(frame, "y")
	Motion.Stop(frame, "alpha")
	frame:Hide()
	frame.key = nil
	local pool = UI.pool[frame.kind]
	pool[#pool + 1] = frame
end

local function ReleaseAll()
	for key, frame in pairs(UI.live) do
		Release(frame)
		UI.live[key] = nil
	end
end

local function FillValue(row, entry, off)
	row.value:Hide()
	row.check:Hide()
	row.swatch:Hide()
	local alpha = off and 0.45 or 1
	if entry.kind == "section" then return end
	local value = CurrentValue(entry)
	if entry.kind == "page" then
		if entry.hasSwitch then
			row.value:SetText(value and "On" or "Off")
			row.value:SetTextColor(Style.Color("muted"))
			row.value:Show()
		end
		return
	end
	local option = entry.option
	local kind = option.type
	if kind == "check" then
		row.check.mark:SetShown(value and true or false)
		row.check.border:SetColor(value and "muted" or "line")
		row.check:SetAlpha(alpha)
		row.check:Show()
		return
	elseif kind == "color" then
		local color = type(value) == "table" and value or { 0.8, 0.8, 0.8 }
		row.swatch.fill:SetColorTexture(color[1] or 0.8, color[2] or 0.8, color[3] or 0.8, 1)
		row.swatch:SetAlpha(alpha)
		row.swatch:Show()
		return
	end
	local text, key = "", "text"
	if kind == "slider" then text = FormatNumber(value, option.step)
	elseif kind == "choice" or kind == "select" then text = ChoiceLabel(entry, value)
	elseif kind == "button" then text, key = "Button", "muted" end
	row.value:SetText(Escape(text))
	row.value:SetTextColor(Style.Color(key))
	row.value:SetAlpha(alpha)
	row.value:Show()
end

local function Fill(frame, item, units, previous)
	frame.itemIndex = item.index
	if item.type == "head" then
		local pageId = item.group.pageId
		-- "Nameplates › Enemy plates", "Guides & tools › Dungeons"; a group equal to the page's title once ("Map")
		local group, title = ns.Menu.GroupTitle(pageId), PageTitle(pageId)
		local prefix = (group and group ~= title) and (KeyHex("muted") .. Escape(group) .. CRUMB .. "|r") or ""
		frame.pageId = pageId
		frame.title:SetText(prefix .. Escape(title))
		frame.count:SetText(#item.group.list)
		frame:SetHeight(item.h)
	elseif item.type == "row" then
		local entry = item.hit.e
		local off = IsOff(entry)
		frame.hair:SetShown(previous == "row" or previous == "more")
		frame.label:SetText(Highlight(entry.text.label, units, "label"))
		frame.label:SetTextColor(Style.Color(off and "muted" or "text"))
		frame.line2:SetText(Line2(item.hit, units))
		FillValue(frame, entry, off)
	elseif item.type == "more" then
		frame.hair:SetShown(previous == "row" or previous == "more")
		frame.text:SetText(("%d more on %s"):format(item.n, Escape(PageTitle(item.group.pageId))))
	elseif item.type == "empty" then
		frame.big:SetText("Nothing matches \226\128\156" .. Escape(S.query or "") .. "\226\128\157")
		local fix = Suggest(units)
		local y = -40
		if fix then
			frame.fix.query = fix
			frame.fix:Set("Did you mean " .. KeyHex("text") .. Escape(fix) .. "|r?")
			frame.fix:ClearAllPoints()
			frame.fix:SetPoint("TOPLEFT", 12, y)
			frame.fix:Show()
			y = y - 22
		else
			frame.fix:Hide()
		end
		frame.about:ClearAllPoints()
		frame.about:SetPoint("TOPLEFT", 12, y)
		frame.try:ClearAllPoints()
		frame.try:SetPoint("TOPLEFT", 12, y - 20)
		frame.game:ClearAllPoints()
		frame.game:SetPoint("TOPLEFT", 12, y - 48)
	end
end

-- The rows on screen: per page (best group first) its title, up to five results, then "N more" for the rest (those
-- matched only in a tooltip wait there too, unless the group was unfolded).
local function BuildItems()
	local items = {}
	for _, group in ipairs(S.res.groups) do
		items[#items + 1] = { type = "head", group = group, key = "h:" .. tostring(group.pageId) }
		local shown = {}
		if S.expanded[group.pageId] then
			shown = group.list
		else
			for i, hit in ipairs(group.list) do
				local strong = i == 1
				for _, field in ipairs(hit.fields) do if field ~= "tip" then strong = true end end
				if strong and #shown < PER_PAGE then shown[#shown + 1] = hit end
			end
		end
		for _, hit in ipairs(shown) do items[#items + 1] = { type = "row", hit = hit, key = "r:" .. hit.e.order } end
		if #shown < #group.list then items[#items + 1] = { type = "more", group = group, n = #group.list - #shown, key = "m:" .. tostring(group.pageId) } end
	end
	return items
end

local function Selectable(item) return item and (item.type == "row" or item.type == "more") end

local function FirstSelectable()
	for i, item in ipairs(S.items) do if Selectable(item) then return i end end
	return nil
end

local function ScrollRange()
	return math.max(0, UI.list:GetHeight() - UI.scroll:GetHeight())
end

local function UpdateThumb()
	local range, visible = ScrollRange(), UI.scroll:GetHeight()
	if range <= 0 or visible <= 0 then UI.thumb:Hide() return end
	local height = math.max(24, visible * visible / (visible + range))
	UI.thumb:SetHeight(height)
	UI.thumb:ClearAllPoints()
	UI.thumb:SetPoint("TOPRIGHT", UI.scroll, "TOPRIGHT", 8, -(UI.scroll:GetVerticalScroll() / range) * (visible - height))
	UI.thumb:Show()
end

local function ScrollTo(to, animate)
	to = math.max(0, math.min(ScrollRange(), to))
	local from = UI.scroll:GetVerticalScroll()
	if not animate or math.abs(to - from) < 0.5 then
		Motion.Stop(UI.scroll, "scroll")
		UI.scroll:SetVerticalScroll(to)
		UpdateThumb()
		return
	end
	-- 140 ms, the same as the bar: they move as one
	Motion.Run(UI.scroll, "scroll", 0.14, 0, function(p)
		UI.scroll:SetVerticalScroll(from + (to - from) * p)
		UpdateThumb()
	end)
end

-- The one chosen-row bar: it only ever slides (140) and its fill fades in or out (120). Quiet (edge only) until an
-- arrow key or the mouse chooses; Enter opens what it is on either way.
local function PlaceBar(scrollIt, instant)
	local bar, item = UI.bar, S.items[S.sel]
	if not item then
		bar:Hide()
		return
	end
	bar:SetHeight(item.h)
	local to = item.y
	if instant or not bar:IsShown() then
		Motion.Stop(bar, "y")
		SetY(bar, to)
	elseif math.abs((bar.curY or to) - to) > 0.5 then
		local from = bar.curY
		Motion.Run(bar, "y", 0.14, 0, function(p) SetY(bar, from + (to - from) * p) end)
	end
	local fillTo = S.live and 1 or 0
	if instant then
		Motion.Stop(bar, "fill")
		bar.fill:SetAlpha(fillTo)
	elseif math.abs(bar.fill:GetAlpha() - fillTo) > 0.01 then
		local fillFrom = bar.fill:GetAlpha()
		Motion.Run(bar, "fill", 0.12, 0, function(p) bar.fill:SetAlpha(fillFrom + (fillTo - fillFrom) * p) end)
	end
	Motion.Stop(bar, "alpha")
	bar:SetAlpha(1)
	bar:Show()
	if scrollIt then
		-- keep it in view; a group's title stays in view with its first row
		local current, visible = UI.scroll:GetVerticalScroll(), UI.scroll:GetHeight()
		local previous = S.items[S.sel - 1]
		local want = (previous and previous.type == "head") and previous.y or item.y
		if want < current then ScrollTo(want, true)
		elseif item.y + item.h > current + visible then ScrollTo(item.y + item.h - visible, true) end
	end
end

-- The panel comes out of the field (top right, under it): solid in 120, settled from 0.98 and 4 up in 180. The page
-- under it fades out in 120. It leaves the same way back, faster (140).
local function PanelIn()
	local results = UI.results
	local height = UI.content:GetHeight()
	if height and height > 0 then results:SetHeight(height) end
	results:Show()
	ns.Panel.FadePage(0, 0.12)
	Motion.Run(results, "alpha", 0.12, 0, function(p) results:SetAlpha(p) end)
	Motion.Run(results, "place", 0.18, 0, function(p)
		results:SetScale(0.98 + 0.02 * p)
		results:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, 4 * (1 - p))
	end)
end

local function PanelOut()
	local results = UI.results
	S.panelShown = false
	if not results:IsShown() then return end
	Motion.Run(results, "alpha", 0.14, 0, function(p) results:SetAlpha(1 - p) end, function()
		results:Hide()
		ReleaseAll()
		UI.bar:Hide()
	end)
	Motion.Run(results, "place", 0.14, 0, function(p)
		results:SetScale(1 - 0.02 * p)
		results:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, 4 * p)
	end)
end

-- Draws the results for S.res. The panel enters once per search session; every later keystroke reconciles the list
-- in place, keyed by entry: a kept row keeps its frame and glides to its new place (180) from wherever it is now; a
-- new row fades in where it lands (140, after 30); a removed row fades where it was (100). Nothing re-enters.
local function RenderResults()
	local fresh = not S.panelShown
	if fresh then
		S.panelShown = true
		ReleaseAll()
		UI.bar:Hide()
		UI.scroll:SetVerticalScroll(0)
		PanelIn()
	end
	local units = S.res.units
	local items = S.res.total > 0 and BuildItems() or { { type = "empty", key = "empty" } }
	local y = 0
	for i, item in ipairs(items) do
		item.index = i
		item.h = HEIGHT[item.type]
		if item.type == "head" and i > 1 then item.h = item.h + GROUP_GAP end -- the gap belongs to the title (opaque)
		item.y = y
		y = y + item.h
	end
	UI.list:SetHeight(math.max(1, y))

	local nextLive = {}
	for i, item in ipairs(items) do
		local frame = UI.live[item.key]
		if frame then
			UI.live[item.key] = nil
			local from = frame.curY or item.y
			if math.abs(from - item.y) > 0.5 then
				if fresh or Motion.reduced then
					SetY(frame, item.y)
				else
					local to = item.y
					Motion.Run(frame, "y", 0.18, 0, function(p) SetY(frame, from + (to - from) * p) end)
				end
			end
		else
			frame = Acquire(item.type)
			frame.key = item.key
			SetY(frame, item.y)
			if not fresh then
				frame:SetAlpha(0)
				Motion.Run(frame, "alpha", 0.14, 0.03, function(p) frame:SetAlpha(p) end)
			end
		end
		Fill(frame, item, units, items[i - 1] and items[i - 1].type)
		item.frame = frame
		nextLive[item.key] = frame
	end
	for key, frame in pairs(UI.live) do
		UI.live[key] = nil
		if fresh or Motion.reduced then
			Release(frame)
		else
			-- out of the flow at its old place, fading, then back to the pool
			-- its index now belongs to another result: a click or hover on the fading row must not pick that one
			frame.key = nil
			frame.itemIndex = nil
			frame:EnableMouse(false)
			local start = frame:GetAlpha()
			Motion.Run(frame, "alpha", 0.10, 0, function(p) frame:SetAlpha(start * (1 - p)) end, function() Release(frame) end)
		end
	end
	UI.live = nextLive

	-- title row, footer, menu
	local total, pages = S.res.total, #S.res.groups
	UI.count:SetText(total > 0 and ("%d in %d page%s"):format(total, pages, pages > 1 and "s" or "") or "")
	local _, backTitle = ns.Panel.CurrentPage()
	local back = "Esc back to " .. Escape(backTitle or "the page")
	UI.footer:SetText(total > 0 and ("Up and Down choose  \194\183  Enter open  \194\183  " .. back) or back)
	UpdateThumb()
	S.items = total > 0 and items or {}
	if ns.Panel.SetNavCounts then
		local counts
		if total > 0 then
			counts = {}
			for _, group in ipairs(S.res.groups) do counts[group.pageId] = #group.list end
		end
		ns.Panel.SetNavCounts(counts)
	end

	-- The chosen row: typing always means "the first result, quietly"; the bar is already there, so it only moves when
	-- the user had moved it, and it never jumps between groups on its own.
	if #S.items == 0 then
		if UI.bar:IsShown() then
			Motion.Run(UI.bar, "alpha", 0.10, 0, function(p) UI.bar:SetAlpha(1 - p) end, function() UI.bar:Hide() end)
		end
		return
	end
	if not S.keepSel then
		S.sel = FirstSelectable()
		S.live = false
	end
	S.keepSel = false
	if not Selectable(S.items[S.sel]) then
		S.sel = FirstSelectable()
		S.live = false
	end
	PlaceBar(not fresh, fresh or not UI.bar:IsShown())
end

local function BuildResults(content)
	local results = CreateFrame("Frame", nil, content)
	UI.results, UI.content = results, content
	-- anchored at its top right only, so a scale change comes from the field's corner
	results:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, 0)
	results:SetSize(ns.Panel.CONTENT, math.max(1, content:GetHeight() or 1))
	content:HookScript("OnSizeChanged", function(_, _, height) if height then results:SetHeight(height) end end)
	results:SetFrameLevel(content:GetFrameLevel() + 40)
	results:EnableMouse(true)
	results:EnableMouseWheel(true)
	results:SetScript("OnMouseWheel", function() end) -- the page under it does not scroll
	Style.Solid(results, "BACKGROUND", "bg"):SetAllPoints()
	results:Hide()

	local title = Style.Text(results, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("Results")
	UI.count = Style.Text(results, 11, "muted")
	UI.count:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 10, 2)

	local scroll = CreateFrame("ScrollFrame", nil, results)
	scroll:SetPoint("TOPLEFT", 0, -30)
	scroll:SetPoint("BOTTOMRIGHT", 0, FOOTER)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(_, delta) ScrollTo(scroll:GetVerticalScroll() - delta * HEIGHT.row * 2) end)
	UI.scroll = scroll
	local list = CreateFrame("Frame", nil, scroll)
	list:SetSize(ns.Panel.CONTENT, 1)
	scroll:SetScrollChild(list)
	UI.list = list
	UI.thumb = Style.Solid(scroll, "OVERLAY", "line")
	UI.thumb:SetWidth(3)
	UI.thumb:Hide()

	local bar = CreateFrame("Frame", nil, list)
	bar:SetWidth(ns.Panel.CONTENT)
	bar:SetFrameLevel(list:GetFrameLevel() + 1)
	bar.fill = Style.Solid(bar, "BACKGROUND", "panelHi")
	bar.fill:SetAllPoints()
	bar.fill:SetAlpha(0)
	bar.edge = Style.Solid(bar, "ARTWORK", "accent")
	bar.edge:SetPoint("TOPLEFT")
	bar.edge:SetPoint("BOTTOMLEFT")
	bar.edge:SetWidth(2)
	bar:Hide()
	UI.bar = bar

	local footer = CreateFrame("Frame", nil, results)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	local footerLine = Style.Solid(footer, "BORDER", "line")
	footerLine:SetPoint("TOPLEFT")
	footerLine:SetPoint("TOPRIGHT")
	footerLine:SetHeight(1)
	UI.footer = Style.Text(footer, 11, "muted")
	UI.footer:SetPoint("LEFT", 0, -1)
	UI.footer:SetPoint("RIGHT", 0, -1)
	UI.footer:SetJustifyH("LEFT")
	UI.footer:SetWordWrap(false)
end

--------------------------------------------------------------------------------
-- The field and its keys
--------------------------------------------------------------------------------

-- A colour that changes over 120 ms (hover and focus feedback).
local function FadeColor(slot, key, animate, apply)
	local r, g, b = Style.Color(key)
	local from = UI.colors[slot]
	UI.colors[slot] = { r, g, b }
	if not animate or not from then
		Motion.Stop(UI.field, slot)
		apply(r, g, b)
		return
	end
	Motion.Run(UI.field, slot, 0.12, 0, function(p)
		apply(from[1] + (r - from[1]) * p, from[2] + (g - from[2]) * p, from[3] + (b - from[3]) * p)
	end)
end

local function PaintField(animate)
	local text = UI.box:GetText() or ""
	local focused = S.focused
	FadeColor("edge", focused and "accent" or (S.hover and "lineHi" or "line"), animate, function(r, g, b) UI.border:SetRGBA(r, g, b, 1) end)
	FadeColor("icon", focused and "text" or "muted", animate, function(r, g, b) UI.icon:SetVertexColor(r, g, b) end)
	UI.placeholder:SetShown(text == "")
	UI.clear:SetShown(text ~= "")
	local shortcutTo = (text == "" and not focused) and 1 or 0
	if math.abs(UI.shortcut:GetAlpha() - shortcutTo) > 0.01 then
		local from = UI.shortcut:GetAlpha()
		if animate then
			Motion.Run(UI.shortcut, "alpha", 0.12, 0, function(p) UI.shortcut:SetAlpha(from + (shortcutTo - from) * p) end)
		else
			UI.shortcut:SetAlpha(shortcutTo)
		end
	end
	-- 200 at rest, 300 while focused or holding a query; the right edge stays, it grows to the left (280)
	local width = (focused or text ~= "") and FIELD_OPEN or FIELD_REST
	if S.fieldWidth ~= width then
		local from = UI.field:GetWidth()
		S.fieldWidth = width
		if animate then
			Motion.Run(UI.field, "width", 0.28, 0, function(p) UI.field:SetWidth(from + (width - from) * p) end)
		else
			UI.field:SetWidth(width)
		end
	end
end

-- Back to the page the results covered: the panel retracts into the field, the page fades back at its scroll (200).
local function BackToPage()
	S.res = nil
	S.mode = "page"
	PanelOut()
	ns.Panel.FadePage(1, 0.2)
	if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
end

local function OnInput()
	local raw = UI.box:GetText() or ""
	if raw == S.lastInput then return end
	S.lastInput = raw
	PaintField(true)
	local text = raw:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then
		if S.mode == "results" then BackToPage() end
		return
	end
	local res = Search.Find(text)
	if res.total == 0 then
		-- One letter never flips the area to "Nothing matches" and back: it waits for a second.
		if #text < 2 then return end
		-- Hold: the first letter or two of a later word ("font s", "hp t") usually matches nothing yet; the list on
		-- screen stays instead of flashing to "Nothing matches" and back on the next letter.
		local lastWord = text:match("(%S+)$") or ""
		if text:find("%s") and #lastWord <= 2 and S.mode == "results" and S.res and S.res.total > 0
			and S.shownQuery and text:sub(1, #S.shownQuery) == S.shownQuery then return end
	end
	S.res, S.shownQuery, S.query = res, text, text
	wipe(S.expanded)
	S.mode = "results"
	RenderResults()
end

-- Down / Up (and Tab / Shift-Tab): the chosen result, stopping at the ends. The first key from the quiet state wakes
-- the bar (Down also moves to the second result; Up only wakes it).
local function Move(direction)
	if #S.items == 0 then return end
	if not S.live then
		S.live = true
		if direction < 0 then PlaceBar(true) return end
	end
	local i = S.sel
	repeat i = i + direction until i < 1 or i > #S.items or Selectable(S.items[i])
	if i >= 1 and i <= #S.items then S.sel = i end
	PlaceBar(true)
end

local function Arrow(key)
	-- OnArrowPressed and OnKeyDown may both report one press: the second in the same frame is dropped
	local now = GetTime()
	if S.arrowAt == now and S.arrowKey == key then return end
	S.arrowAt, S.arrowKey = now, key
	if key == "UP" then Move(-1) elseif key == "DOWN" then Move(1) end
end

-- Leaves the field with its query held (width 300, the cross shown): after a jump.
local function BlurKeep()
	UI.box:ClearFocus()
	S.focused = false
	PaintField(true)
end

-- Opens the chosen result: "N more" unfolds its page's rows in place; anything else jumps.
local function Choose()
	local item = S.items[S.sel]
	if not item then return end
	if item.type == "more" then
		S.expanded[item.group.pageId] = true
		S.keepSel, S.live = true, true
		RenderResults()
		PlaceBar(true)
		return
	end
	local entry = item.hit.e
	S.lastPick = S.sel
	BlurKeep()
	S.mode = "page"
	PanelOut()
	if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
	-- The page key and its own tab, with the row (controller Ruling 27): the jump lands on the tab that shows it. A whole
	-- page marks its title switch ("pageSwitch"), not the open tab's own (final review 2026-10-19).
	local target, top
	if entry.kind == "page" then target = entry.hasSwitch and "pageSwitch" or nil top = not entry.hasSwitch
	elseif entry.kind == "section" then
		target = entry.sectionRef and { section = entry.sectionRef } or (entry.firstOption and { option = entry.firstOption }) or nil
	else target = { option = entry.option } end
	ns.Panel.ShowPage(entry.pageId, { fromSearch = true, how = "jump", tab = entry.tabIndex, target = target, top = top })
end

function Hover(index)
	if not index or not Selectable(S.items[index]) then return end
	if S.sel ~= index or not S.live then
		S.sel, S.live = index, true
		PlaceBar(false)
	end
end

function Pick(index)
	if not index or not Selectable(S.items[index]) then return end
	S.sel, S.live = index, true
	Choose()
end

-- A group title: its page, at the top.
function OpenPageTop(pageId)
	BlurKeep()
	S.mode = "page"
	PanelOut()
	if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
	ns.Panel.ShowPage(pageId, { fromSearch = true, how = "jump", top = true })
end

-- Empties the query and goes back to the page; keepFocus: the field keeps the caret (Esc, the cross).
local function ClearSearch(keepFocus)
	UI.box:SetText("")
	S.lastInput = ""
	if S.mode == "results" then BackToPage() end
	S.res, S.shownQuery, S.lastPick = nil, nil, nil
	if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
	if keepFocus then
		UI.box:SetFocus()
		S.focused = true
	end
	PaintField(true)
end

function TypeQuery(text)
	UI.box:SetText(text)
	UI.box:SetFocus()
	S.focused = true
	OnInput()
	PaintField(true)
end

local function OnFocus()
	S.focused = true
	PaintField(true)
	-- Back to the same results with the last choice chosen, so the next hit is one Down + Enter away.
	local text = (UI.box:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if text ~= "" and S.mode ~= "results" then
		S.res = Search.Find(text)
		S.shownQuery, S.query = text, text
		S.mode = "results"
		if S.lastPick then S.sel, S.live, S.keepSel = S.lastPick, true, true end
		RenderResults()
	end
end

local function OnEscape()
	if (UI.box:GetText() or "") ~= "" then
		ClearSearch(true)
	else
		UI.box:ClearFocus()
	end
end

-- Ctrl+F while the window is shown focuses the field. The window itself never takes the keyboard: 0.24-0.26 enabled
-- it and passed every other key on (SetPropagateKeyboardInput), and the user lost movement, Enter and Esc with the
-- window open (2026-09-28, twice; keys from an addon frame are held back in combat). Now Ctrl+F is an override
-- binding that exists only while the window is shown (SetOverrideBindingClick on a button of ours, Blizzard's own
-- mechanism for temporary keys), so no other key ever passes through our frames. Override bindings are restricted in
-- combat: they are set and cleared out of combat, and a change combat held back is made when it ends.
-- And no text field of the window keeps the keyboard: focus is let go when the window hides and when combat starts.
local keyFrame
local SHORTCUT = "CTRL-F"
local shortcutButton
local bindingSet = false

-- The text field of the options window that has the keyboard, if one has.
local function OurFocus()
	local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
	if not (focus and UI.window) then return nil end
	local frame = focus
	while frame do
		if frame == UI.window then return focus end
		frame = frame.GetParent and frame:GetParent() or nil
	end
end

local function ReleaseFocus()
	local focus = OurFocus()
	if focus then focus:ClearFocus() end
end

local function SetShortcut(on)
	if InCombatLockdown() or not (UI.window and shortcutButton) then return end
	if on and not bindingSet then
		bindingSet = pcall(SetOverrideBindingClick, UI.window, true, SHORTCUT, shortcutButton:GetName())
		if not bindingSet and UI.shortcut then UI.shortcut:Hide() end
	elseif not on and bindingSet then
		pcall(ClearOverrideBindings, UI.window)
		bindingSet = false
	end
end

function Search.Attach(window, header, anchor, content)
	if UI.field then return end
	UI.window = window
	UI.colors = {}

	local field = CreateFrame("Frame", nil, header)
	field:SetSize(FIELD_REST, 24)
	field:SetPoint("RIGHT", anchor, "LEFT", -16, 0)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	UI.field = field
	S.fieldWidth = FIELD_REST
	UI.border = Style.Border(field, "line")
	UI.icon = field:CreateTexture(nil, "ARTWORK")
	UI.icon:SetSize(10, 10)
	UI.icon:SetPoint("LEFT", 8, 0)
	UI.icon:SetAtlas("common-search-magnifyingglass")
	UI.icon:SetVertexColor(Style.Color("muted"))

	local box = CreateFrame("EditBox", nil, field)
	box:SetAllPoints()
	box:SetAutoFocus(false)
	box:SetMaxLetters(60)
	box:SetAltArrowKeyMode(false)
	box:SetTextInsets(24, 24, 0, 0)
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	UI.box = box

	UI.placeholder = Style.Text(field, 12, "muted")
	UI.placeholder:SetPoint("LEFT", 24, 0)
	UI.placeholder:SetText("Search options")
	UI.shortcut = Style.Text(field, 11, "faint")
	UI.shortcut:SetPoint("RIGHT", -8, 0)
	UI.shortcut:SetText("Ctrl+F")

	local clear = CreateFrame("Button", nil, field)
	clear:SetSize(18, 18)
	clear:SetPoint("RIGHT", -4, 0)
	clear:SetFrameLevel(box:GetFrameLevel() + 2)
	clear.text = Style.Text(clear, 12, "muted")
	clear.text:SetPoint("CENTER", 0, 1)
	clear.text:SetText("x")
	clear:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	clear:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	clear:SetScript("OnClick", function() ClearSearch(true) end)
	clear:Hide()
	UI.clear = clear

	box:SetScript("OnTextChanged", function() OnInput() end)
	box:SetScript("OnEditFocusGained", OnFocus)
	box:SetScript("OnEditFocusLost", function()
		S.focused = false
		PaintField(true)
	end)
	box:SetScript("OnEnter", function() S.hover = true PaintField(true) end)
	box:SetScript("OnLeave", function() S.hover = false PaintField(true) end)
	box:SetScript("OnArrowPressed", function(_, key) Arrow(key) end)
	box:SetScript("OnKeyDown", function(_, key) if key == "UP" or key == "DOWN" then Arrow(key) end end)
	box:SetScript("OnTabPressed", function() Move(IsShiftKeyDown() and -1 or 1) end)
	box:SetScript("OnEnterPressed", function() if S.mode == "results" then Choose() end end)
	box:SetScript("OnEscapePressed", OnEscape)
	PaintField(false)

	BuildResults(content)

	-- Ctrl+F (see SetShortcut): a named button of ours the override binding clicks.
	shortcutButton = CreateFrame("Button", "SpookieUISearchShortcut", window)
	shortcutButton:SetScript("OnClick", function()
		if UI.window:IsShown() then
			UI.box:SetFocus()
			UI.box:HighlightText()
		end
	end)
	window:EnableKeyboard(false)
	-- Combat's start and end only while the window shows, and the end once more when it hid in combat (the binding's
	-- clear waits for it) - audit 2026-10-08 L6, plan 2026-10-12 Task 28.
	keyFrame = CreateFrame("Frame")
	local function KeyEvents(shown)
		if shown then
			keyFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
			keyFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		else
			keyFrame:UnregisterEvent("PLAYER_REGEN_DISABLED")
			if not InCombatLockdown() then keyFrame:UnregisterEvent("PLAYER_REGEN_ENABLED") end
		end
	end
	window:HookScript("OnShow", function() SetShortcut(true) KeyEvents(true) end)
	window:HookScript("OnHide", function()
		ReleaseFocus()
		SetShortcut(false)
		KeyEvents(false)
	end)
	keyFrame:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then
			ReleaseFocus() -- the movement keys reach the character the moment combat starts
		else
			SetShortcut(UI.window:IsShown()) -- a change combat held back
			if not UI.window:IsShown() then KeyEvents(false) end
		end
	end)
	SetShortcut(window:IsShown())
	KeyEvents(window:IsShown())
end

-- A page change from the menu: the query and its results go at once (the new page arrives with its own motion).
function Search.Dismiss()
	if not UI.box then return end
	if S.mode ~= "results" and (UI.box:GetText() or "") == "" then return end
	S.mode = "page"
	S.panelShown = false
	S.res, S.shownQuery, S.lastPick = nil, nil, nil
	Motion.Stop(UI.results, "alpha")
	Motion.Stop(UI.results, "place")
	UI.results:Hide()
	ReleaseAll()
	UI.bar:Hide()
	UI.box:SetText("")
	S.lastInput = ""
	if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
	PaintField(false)
end

-- The window closes: the results go without motion; the query is kept for the next opening.
function Search.OnWindowHide()
	if not UI.box then return end
	UI.box:ClearFocus()
	S.focused = false
	if S.mode == "results" then
		S.mode = "page"
		S.panelShown = false
		Motion.Stop(UI.results, "alpha")
		Motion.Stop(UI.results, "place")
		UI.results:Hide()
		ReleaseAll()
		UI.bar:Hide()
		if ns.Panel.SetNavCounts then ns.Panel.SetNavCounts(nil) end
	end
	PaintField(false)
end

function Search.IsOpen()
	return S.mode == "results"
end

--------------------------------------------------------------------------------
-- Driving it without a keyboard: the harness (docs/harness/run.lua) and /spookie search <words>
--------------------------------------------------------------------------------

-- Types a query into the field, as if the player did (the field is focused first).
function Search.Type(text)
	if not UI.box then return false end
	UI.box:SetText(text or "")
	if not S.focused then OnFocus() end
	OnInput()
	return S.mode == "results"
end

-- The results panel's footer line ("... Esc back to <page>"), or nil before the panel was built.
function Search.FooterText()
	return UI.footer and UI.footer:GetText()
end

-- A key in the focused field: "UP", "DOWN", "TAB", "ENTER", "ESCAPE".
function Search.Press(key)
	if not UI.box then return end
	if key == "UP" or key == "DOWN" then Move(key == "UP" and -1 or 1)
	elseif key == "TAB" then Move(1)
	elseif key == "ENTER" then if S.mode == "results" then Choose() end
	elseif key == "ESCAPE" then OnEscape() end
end

-- The results of a query as plain lines (best first): for checking the ranking in the game or the harness.
function Search.Lines(text, limit)
	local res = Search.Find(text or "")
	local lines = {}
	for _, group in ipairs(res.groups) do
		for _, hit in ipairs(group.list) do
			local entry = hit.e
			local where = { PageTitle(entry.pageId) }
			if entry.text.tab then where[#where + 1] = entry.text.tab end
			if entry.sectionName and entry.kind ~= "section" then where[#where + 1] = entry.sectionName end
			lines[#lines + 1] = ("%s (%s, %s) %.1f"):format(entry.text.label, entry.kind, table.concat(where, " > "), hit.score)
			if #lines >= (limit or 8) then return lines, res.total end
		end
	end
	return lines, res.total
end

function Search.Print(text)
	if not text or text == "" then
		ns.Print("/spookie search <words>: the options search's best results, to check its ranking.")
		return
	end
	local lines, total = Search.Lines(text, 8)
	ns.Print(("search \"%s\": %d result%s"):format(text, total, total == 1 and "" or "s"))
	for i, line in ipairs(lines) do ns.Print(("  %d. %s"):format(i, line)) end
end
