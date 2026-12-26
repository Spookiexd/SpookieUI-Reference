-- Professions > the Recipes window, v2 (docs/mockups/professions-recipes-v2.html and its spec table, approved
-- 2026-10-09; stills docs/mockups/professions-recipes-v2*.png): one tab per profession you have, Other for the rest,
-- Waylaid Crates at the right; one merged recipe list; one detail plate. Blizzard's window is never written: crafting
-- stays Blizzard's - ours is drawn over it while our side tab is chosen.
--   * Frame: ButtonFrameTemplate with its portrait (the shown profession's icon, the crate on Waylaid Crates), title
--     "Recipes", 673 x 594 (ProfessionsFrame's size on Forever). Docked: placed ONCE when it opens, on Blizzard's
--     window's top left converted to a UIParent point, and never re-anchored or resized after (2026-10-09, the user:
--     the window jumped outside its box when switching profession - Blizzard's SetTab sets ProfessionsFrame's width per
--     page and UpdateUIPanelPositions re-places it, gathering lines shrink it, and the old code docked to its top left
--     and copied its size on every ProfessionsFrame.TabSet). A child of UIParent (a child of ProfessionsFrame becomes
--     protected for good, measured 2026-09-19), a frame level above Blizzard's in its strata, hidden with Blizzard's
--     window. Alone (its key binding, For me's crafted rows): movable by its title, clamped, its place saved; Esc closes
--     it (UISpecialFrames).
--   * Tabs at y 24, 32 high, from x 62 (after the portrait), 2 apart, never overlapping: each tab's art inside its own
--     width (Blizzard's uiframe-tab / -activetab atlases drawn by us: PanelTopTabButtonTemplate's art hangs 3 left and
--     7 right of the button and resizes itself on show). Width = 10 + 18 (14 icon) + label + 10 (+12 for Other's arrow).
--     Waylaid Crates right-aligned 10 from the edge. When they do not fit: "Crates", then short labels (Leather,
--     Smithing, Engineer, Enchant), then icons only (the name in the tooltip), then the last tabs go into Other. A
--     profession picked from Other gets a temporary tab after yours in the disabled colour, gone when you pick one of
--     yours.
--   * The rank plate (14, 64; 272 x 38): "Journeyman Leatherworking" 13 gold, bags-greenarrow 12 x 13 six after it when
--     the next rank can be trained (tooltip: rank, trainer, place, cost, "Click: guide me there"; click = Guide me),
--     nothing otherwise; the skill bar 272 x 16 (professions-skillbar bg / frame, green fill), "132 / 150" centred on
--     it. Search (SearchBoxTemplate, 196 x 20 at 14, 110) and Filter (ns.MenuButton, 72 x 22 at 216,
--     109) in their own row; a gathering profession and Waylaid Crates put a line there instead.
--   * The list (RecipesList.lua) at 8, 136, 284 x 446: Learn now (newest first), Higher skill, each later rank (the next
--     open, later folded), Alliance / Horde only and Source not known yet (folded, a one-line tip under the header),
--     Known (folded) - Sources.lua's S.Groups. Rows look like items, the only
--     number is the skill a recipe needs. Filter: Gear (For every class - the default, gear you cannot wear shows a red
--     icon - / For my class: hidden, with a note), Sort (By skill / By profit), Sources (checks).
--   * The detail (RecipesDetail.lua) in the right well; Waylaid Crates (Crates.lua) uses the same skeleton.
--   * Motion (spec table): another tab - the content layer out 100 ms ease-in 8 toward where it came from, the new in
--     220 ms ease-out from 12 on the tab's side, the portrait fades in 160; a row - the bar slides 140, changed
--     sections out 90 ease-in and in 160 ease-out after 50, unchanged sections stay, the model only when the NPC
--     changes; fold / search (RecipesList.lua). Hover and tooltips are Blizzard's, the menus ours (UI/ContextMenu.lua),
--     instant. Nothing moves in combat or with Reduce motion (end states).
-- Atlases checked in Forever's UiTextureAtlasMember (build 70245; most profession ones carry "-c60", RecipesList.lua's
-- L.AtlasName finds either): uiframe-tab-left/right, _uiframe-tab-center, uiframe-activetab-*, professions-skillbar-
-- bg / -frame, bags-greenarrow, professions-recipe-header-*, professions_recipe_active / _hover, shop-list-rule,
-- profession-square-frame-slot, common-insideframe, professions-background-summarylist, profession-background-
-- template2, profession-background-card-<line> (no Skinning card: Leatherworking's).
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local Profit = ns.ProfessionProfit
local CR = ns.ProfessionCreate
local L = ns.RecipesList
local D = ns.RecipesDetail
local C = ns.RecipesCrates
local Motion = ns.Motion
local Guard = ns.Guard("recipes window")
local Plain, Call = P.Plain, P.Call

local R = {}
ns.Recipes = R

local W, H = 673, 594 -- ProfessionsFrame's size on Forever (Camelot/Blizzard_ProfessionsFrame.xml)
R.W, R.H = W, H
-- Tab icon 12 (was 14 until 0.90.9: report 20261013-144237, on the unchosen tabs its edge touched the top line).
local TAB_X, TAB_Y, TAB_H, TAB_GAP, TAB_PAD, TAB_ICON_SIZE = 62, 24, 32, 2, 10, 12
local CONTENT_Y = 58
local LEFT = { x = 6, y = 58, w = 288, h = 530 }
local LIST = { x = 8, y = 136, w = 284, h = 446 }
local PLATE = { x = 14, y = 64, w = 272 }
local SEARCH = { x = 14, y = 110, w = 196 }
local FILTER = { x = 216, y = 109, w = 72 }
R.LAYOUT = { LEFT = LEFT, LIST = LIST, FILTER = FILTER, TAB_X = TAB_X, TAB_GAP = TAB_GAP }
local TAB_ICON = "Interface\\Icons\\INV_Scroll_03"
local CRATE_ICON = 248549
local OPEN_IN, CLOSE_OUT = 0.2, 0.14
local SWAP_OUT, SWAP_IN, SWAP_OUT_X, SWAP_IN_X, PORTRAIT_IN = 0.1, 0.22, 8, 12, 0.16
local SECTION_OUT, SECTION_IN, SECTION_DELAY = 0.09, 0.16, 0.05
local DOT = " \194\183 "
local SHORT_LABEL = { Leatherworking = "Leather", Blacksmithing = "Smithing", Engineering = "Engineer", Enchanting = "Enchant" }
R.SHORT_LABEL = SHORT_LABEL

local frame, tab
local state = {
	mode = nil,     -- "docked" / "alone"
	view = nil,     -- the tab shown: a skill line, or "crates"
	extra = nil,    -- a profession you do not have, picked from Other (its temporary tab)
	lastView = nil, -- the tab last shown since the reload (OpeningView)
	search = "",
	selected = {},  -- view -> element key
	folded = {},    -- view -> { group = true / false } (nil: the group's default)
	place = {},     -- view -> the chosen place on the plate
	left = nil,     -- where the window was when it closed (Leave)
}
R.state = state

local function EaseIn(t) return t * t * t end
local function DB() return P.DB() end
-- The window (docked, its side tab, alone): its profession tabs (recipesWindow) or its Waylaid Crates tab (crates), or
-- both (0.89.3: two switches; with the profession tabs off the window has the Crates tab alone).
local function Wanted() return P.WindowOn() or P.CratesOn() end
local function Calm() return L.Calm() end
local function Color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local Hex = D.Hex
local GREY, LRED = D.GREY, D.LRED

-- "Requires Leatherworking (100)": light red only while your skill is below it, then with your skill beside it.
function R.RequiresText(info, need, skill)
	local text = ("Requires %s (%d)"):format(info and info.name or "skill", need)
	if need > (skill or 0) then return text .. DOT .. ("you have %d"):format(skill or 0), P.COLOR.LIGHT_RED end
	return text, P.COLOR.HIGHLIGHT
end

local function FilterTable()
	local db = DB()
	if not db then return {} end
	if type(db.recipesFilter) ~= "table" then db.recipesFilter = {} end
	return db.recipesFilter
end

--------------------------------------------------------------------------------
-- What the window shows
--------------------------------------------------------------------------------

local function IsLine(view) return type(view) == "number" end

-- line, info, prof (nil when you do not have it), for the view shown.
local function LineState(view)
	view = view or state.view
	if not IsLine(view) then return nil end
	return view, P.LineInfo(view), P.MyProfession(view)
end

local function Folded(view, key, default)
	local f = state.folded[view]
	if f and f[key] ~= nil then return f[key] end
	return default and true or false
end

-- The rank you hold (the highest whose cap you have), its name.
local function RankNow(line, cap)
	local now
	for _, rank in ipairs(P.Ranks(line)) do if (rank.cap or 0) <= (cap or 0) then now = rank end end
	return now
end

local crateModel -- the Waylaid Crates state, read once per redraw
local function CrateModel() crateModel = C.Model() return crateModel end

local function Elements()
	local view = state.view
	local out = {}
	if view == "crates" then
		out = C.Elements(CrateModel(), state.folded.crates or {})
		return out
	end
	local line, info, prof = LineState()
	if not (line and info) then return out end
	if info.gathering then
		local ranks = P.Ranks(line)
		out[#out + 1] = { key = "h:ranks", kind = "header", title = "Ranks", count = #ranks, group = "ranks", folded = Folded(view, "ranks", false) }
		if not out[1].folded then
			for _, rank in ipairs(ranks) do out[#out + 1] = { key = "rk:" .. rank.name, kind = "item", rank = rank, line = line, group = "ranks" } end
		end
		return out
	end
	-- Never opened by this character: which recipes it knows is unknown until Blizzard's window was open once.
	if prof and not P.HasReadLine(line) and #P.Recipes(line) > 0 then return out end
	local filter = FilterTable()
	local groups = S.Groups(line, { skill = prof and prof.skill or 0, cap = prof and prof.cap or 0, mine = prof ~= nil, search = state.search,
		gearFilter = filter.gear, sort = filter.sort, db = DB() })
	local searching = state.search ~= ""
	for _, g in ipairs(groups) do
		local folded = not searching and Folded(view, g.key, g.folded)
		local short, tip = S.GroupTip(g.key)
		out[#out + 1] = { key = "h:" .. g.key, kind = "header", title = g.title, count = #g.rows, range = g.range, group = g.key, folded = folded, tip = tip }
		if not folded then
			-- What the group is, in one line under its header (report 2026-10-11: "Not for you" said nothing).
			if short then out[#out + 1] = { key = "n:" .. g.key, kind = "note", text = short, tip = tip, group = g.key } end
			for _, row in ipairs(g.rows) do
				out[#out + 1] = { key = "r:" .. row.recipe.spell, kind = "item", row = row, recipe = row.recipe, group = g.key, skill = prof and prof.skill or 0 }
			end
		end
	end
	if groups.hidden > 0 then
		out[#out + 1] = { key = "n:hidden", kind = "note", text = ("%d recipes for other classes hidden"):format(groups.hidden),
			tip = "Filter > Gear: For every class shows them." }
	end
	return out
end
R.Elements = Elements

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function SlotWord(itemID)
	if not (itemID and C_Item and C_Item.GetItemInfoInstant) then return nil end
	local _, _, _, equipLoc = Call(C_Item.GetItemInfoInstant, itemID)
	equipLoc = Plain(equipLoc, "string")
	if not (equipLoc and ns.Gear and ns.Gear.IsGear(equipLoc)) then return nil end
	return Plain(_G[equipLoc], "string")
end

-- How many your bags make (the fewest reagent sets you hold).
function R.CanMake(recipe)
	if #recipe.reagents == 0 then return nil end
	local n = math.huge
	for _, r in ipairs(recipe.reagents) do n = math.min(n, math.floor(D.HaveCount(r.id) / math.max(1, r.n))) end
	return n
end

local function RecipeIcon(recipe)
	if recipe.item then return D.ItemIcon(recipe.item) end
	return (C_Spell and Plain(Call(C_Spell.GetSpellTexture, recipe.spell), "number")) or 134400
end

-- The row's source word; nil for a vendor, the usual case (report 2026-10-11: "Vendor" on every row was noise). With
-- no source known at all it says so (it read "Place not known", as if a place were missing from a known source).
local function KindWord(row)
	local o = row.option
	if not o then return "Source not known yet" end
	-- A pattern bought with Merchant's Favor is said (2026-10-13, the user: the Leatherworking tab did not say the
	-- Brawler's Leather Hood pattern comes from the crates).
	if o.kind == "vendor" and (o.favor or 0) > 0 then return "Waylaid Crates" end
	if o.kind == "vendor" or (o.kind == "hint" and o.code == 5) then return nil end
	if o.kind == "hint" then return S.HINT_LABEL[o.code or 0] or "Source" end
	return S.KIND_LABEL[o.kind] or "Source"
end

-- Parts joined with the dot, the missing ones left out.
local function Joined(...)
	local out = {}
	for i = 1, select("#", ...) do
		local part = select(i, ...)
		if part and part ~= "" then out[#out + 1] = part end
	end
	return table.concat(out, DOT)
end

local function InitRecipeRow(row, e)
	local r, recipe = e.row, e.recipe
	local gear = S.Gear(recipe.item)
	local ready = gear and not gear.loading
	row.btn:Set({ icon = RecipeIcon(recipe), quality = r.quality, arrow = ready and gear.upgrade, red = ready and not gear.usable })
	row.name:SetText(r.name)
	Color(row.name, P.QualityColor(r.quality))
	local slot = SlotWord(recipe.item)
	local sub
	if r.known then
		local n = R.CanMake(recipe)
		sub = (slot and (slot .. DOT) or "") .. (n and ("makes " .. Hex(P.COLOR.HIGHLIGHT) .. n .. "|r") or "Known")
		if not slot and not n then sub = "Known" end
		row.right:SetText("")
	else
		if ready and gear.levelShort then sub = Joined(LRED("Level " .. gear.req), KindWord(r))
		else sub = Joined(slot, KindWord(r)) end
		row.right:SetText(tostring(r.need))
		Color(row.right, P.DifficultyColor(math.max(e.skill or 0, r.need), recipe.yellow, recipe.grey))
	end
	row.sub:SetText(sub)
end

local function RankReady(prof, rank)
	return prof and (prof.skill or 0) >= (rank.skill or 0) and P.Level() >= (rank.level or 0)
end

local function InitRankRow(row, e)
	local _, info, prof = LineState()
	local rank = e.rank
	local cap = prof and prof.cap or 0
	local done = (rank.cap or 0) <= cap
	row.btn:Set({ icon = "Interface\\Icons\\" .. (info and info.icon or "INV_Misc_QuestionMark"), quality = 1, dim = done })
	row.name:SetText(rank.name .. " " .. (info and info.name or ""))
	Color(row.name, done and P.COLOR.DISABLED or P.COLOR.HIGHLIGHT)
	if done then
		row.sub:SetText((rank.cap == cap) and "Your rank" or "Learned")
	else
		row.sub:SetText(("Cap %d%sskill %d, level %d"):format(rank.cap or 0, DOT, rank.skill or 0, rank.level or 0))
		if prof and RankReady(prof, rank) then L.Chip(row, "Ready", P.COLOR.GREEN) end
	end
end

local function InitRow(row, e)
	if e.rank then InitRankRow(row, e)
	elseif state.view == "crates" then C.InitRow(row, e, crateModel or CrateModel())
	elseif e.row then InitRecipeRow(row, e) end
end

-- The tooltip beside the window (left of it when the window is on the right half of the screen), level with the row.
local function TooltipBeside(row)
	GameTooltip:SetOwner(row, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local right = Plain(frame:GetRight(), "number") or 0
	local screen = Plain(UIParent:GetWidth(), "number") or 1920
	local left = Plain(row:GetLeft(), "number") or 0
	if right > screen / 2 + 120 then
		local fl = Plain(frame:GetLeft(), "number") or left
		GameTooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -(left - fl) - 4, 0)
	else
		local rr = Plain(row:GetRight(), "number") or right
		GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", (right - rr) + 4, 0)
	end
end

local function LinkOf(recipe)
	if recipe.item then
		local _, link = Call(C_Item.GetItemInfo, recipe.item)
		link = Plain(link, "string")
		if link then return link end
	end
	if C_Spell and C_Spell.GetSpellLink then return Plain(Call(C_Spell.GetSpellLink, recipe.spell), "string") end
	return nil
end

local function RowTooltip(row, e)
	TooltipBeside(row) -- first: SetOwner clears the tooltip
	if e.recipe then
		local recipe = e.recipe
		if recipe.item then GameTooltip:SetItemByID(recipe.item) else GameTooltip:SetSpellByID(recipe.spell) end
		local N, W2 = P.COLOR.NORMAL, P.COLOR.HIGHLIGHT
		GameTooltip:AddLine(" ")
		local option = e.row.option
		if option and not e.row.known then
			local first = option.npc and (option.npc.name .. (option.npc.zone and (", " .. option.npc.zone) or "")) or nil
			GameTooltip:AddLine("Learn: " .. (S.KIND_LABEL[option.kind] or "Source") .. (first and (DOT .. first) or ""), N[1], N[2], N[3], true)
		end
		local _, info = LineState()
		local text, c = R.RequiresText(info, e.row.need, e.skill or 0)
		if e.row.known then text, c = "You know it", W2 end
		GameTooltip:AddLine(text, c[1], c[2], c[3])
		local G = P.COLOR.GREEN
		GameTooltip:AddLine("Shift-click: link the item", G[1], G[2], G[3])
	elseif e.rank then
		local _, info = LineState()
		GameTooltip:SetText(e.rank.name .. " " .. (info and info.name or ""), 1, 1, 1)
		GameTooltip:AddLine(("Raises your cap to %d"):format(e.rank.cap or 0), 1, 1, 1)
	elseif e.kind == "header" then
		if not e.tip then GameTooltip:Hide() return end
		GameTooltip:SetText(e.title or "", 1, 1, 1)
		GameTooltip:AddLine(e.tip, nil, nil, nil, true)
	else
		local id = e.crate and e.crate.id or (e.unread and 248549) or (e.sealed and e.sealed.id) or (e.shop and e.shop.id) or (e.buy and e.buy.id)
		-- An Auction House crate: the item (its name alone while the client has not loaded it: C.ItemTip), then what it
		-- costs all in, in compact money (Waylaid Crates v3).
		if e.buy then
			local b, G = e.buy, P.COLOR.GREEN
			C.ItemTip(nil, id, b.def[1])
			GameTooltip:AddLine(" ")
			GameTooltip:AddDoubleLine("Crate", P.CoinShort(b.crate), 1, 1, 1, 1, 1, 1)
			GameTooltip:AddDoubleLine(("%d %s"):format(b.fillN, C.ItemName(b.fillID)), P.CoinShort(b.fill), 1, 1, 1, 1, 1, 1)
			GameTooltip:AddDoubleLine("Coin back", P.CoinShort(-b.coin), 1, 1, 1, 1, 1, 1)
			GameTooltip:AddDoubleLine(("Per Favor (%d)"):format(b.favor), C.PerText(b.per), G[1], G[2], G[3], 1, 1, 1)
		elseif id then GameTooltip:SetItemByID(id) end
	end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- The detail
--------------------------------------------------------------------------------

local function GuidePlace(place, role)
	if not (place and place.npc and place.guidable) then return false end
	return S.Guide(place.npc, role)
end

-- The plate's spec for a list of places on the current view. pick (another window's plate, Unlearned.lua's detail):
-- { selected, onChoose(i) } in place of this window's chosen place.
local function PlateFor(title, card, places, role, sig, pick)
	local view = state.view
	local selected = math.min(pick and pick.selected or state.place[view] or 1, math.max(1, #places))
	local place = places[selected]
	return {
		-- Never the other side's NPC on the plate (D7: they will not serve you).
		title = title, card = card, places = places, selected = selected, npc = place and not place.dim and place.npc or nil,
		nameplate = D.NameplateOf(place), guidable = place and place.guidable, why = place and (place.why or (place.noPlace and "No one place to go.")) or "No source is known.",
		onGuide = function() return GuidePlace(place, role) end,
		onChoose = function(i) if pick and pick.onChoose then pick.onChoose(i) else R.ChoosePlace(i) end end,
		sig = sig .. ":" .. selected,
	}
end

-- A recipe's stack on detail d. opts.favorFacts(y): the crates tab's Price / To go / Standing instead of Skill;
-- opts.pick: the plate's chosen place of another window (PlateFor).
local function RecipeDetail(d, recipe, opts)
	opts = opts or {}
	local line = recipe.line
	local info = P.LineInfo(line)
	local prof = P.MyProfession(line)
	local skill = prof and prof.skill or 0
	local facts = D.ItemFacts(recipe.item)
	local item = recipe.item and P.Item(recipe.item)
	local quality = facts.quality or (item and item.quality) or 1
	-- Blizzard's form head (0.91.7, report 20261014-050738): the name, what it needs, how many it makes (on the ring) - the item's
	-- stats and the gear comparison are its tooltip's (hover the icon).
	local need = S.Required(recipe)
	local lines = {}
	if need and need > 0 and info and info.name then
		local text = (ITEM_MIN_SKILL or "Requires %s (%d)"):format(info.name, need)
		lines[#lines + 1] = need > skill and LRED(text) or text
	end
	D.PaintHead(d, { form = true, icon = RecipeIcon(recipe), quality = quality, count = recipe.count, name = facts.name or S.Name(recipe), lines = lines,
		itemID = recipe.item, sig = "r" .. recipe.spell .. ":" .. tostring(need > skill) })
	local y = D.REAGENTS_Y
	if opts.favorFacts then y = opts.favorFacts(y) end
	y = D.PaintReagents(d, y, recipe.reagents)
	if not opts.favorFacts then y = D.PaintFacts(d, y, recipe) end
	y = y + 12
	local known = P.IsLearned(recipe) and prof ~= nil
	if known and not opts.favorFacts then
		local n = R.CanMake(recipe)
		local open = state.mode == "docked" and P.OpenLine() == line
		local name = info and info.name or "Blizzard's window"
		D.PaintKnown(d, y, {
			text = n and n > 0 and ("Your bags make " .. Hex(P.COLOR.HIGHLIGHT) .. n .. "|r.") or "Your bags are short of reagents.",
			button = "Show in " .. name, enabled = open,
			why = open and ("Closes this page: Blizzard's crafting page shows %s. Pick %s in its list."):format(name, S.Name(recipe))
				or ("Open %s in Blizzard's window first: SpookieUI never opens it for you."):format(name),
			onClick = function() if open then R.Close(false) end end, sig = "k" .. recipe.spell .. ":" .. tostring(open),
		})
		return
	end
	local options = opts.options or S.Options(recipe, { all = opts.favorFacts ~= nil })
	local places = D.PlacesOf(options, true)
	if #places == 0 then places = { { label = "Source", who = "Not known yet: Wowhead Forever lists no trainer, pattern, drop or quest for it.", noPlace = true, why = "Where is not known yet." } } end
	local role = (info and info.name or "Profession") .. " Trainer"
	D.PaintLearn(d, y, PlateFor("Learned from:", nil, places, role, "w" .. recipe.spell, opts.pick), opts.animate)
end
R.RecipeDetail = RecipeDetail

local function RankDetail(d, e, animate)
	local line, info = LineState()
	local rank = e.rank
	D.PaintHead(d, { icon = "Interface\\Icons\\" .. (info and info.icon or "INV_Misc_QuestionMark"), quality = 1,
		name = rank.name .. " " .. (info and info.name or ""), nameColor = P.COLOR.HIGHLIGHT,
		lines = { ("Raises your cap to %d%scosts %s"):format(rank.cap or 0, DOT, (rank.cost or 0) > 0 and P.Money(rank.cost) or GREY("unknown")),
			GREY(("Needs skill %d and level %d"):format(rank.skill or 0, rank.level or 0)) }, sig = "rk" .. rank.name })
	local trainers = (rank.set or 0) > 0 and S.NearestTrainers(rank.set) or {}
	local places = D.PlacesOf(#trainers > 0 and { { kind = "trainer", npcs = trainers, npc = trainers[1], cost = rank.cost } } or {}, false)
	if #places == 0 then places = { { label = "Trainer", who = "Not known yet", noPlace = true, why = "No trainer of your side is known for this rank." } } end
	D.PaintPlate(d, 120, PlateFor("Where to train it", D.CardAtlas(info), places, (info and info.name or "Profession") .. " Trainer", "rk" .. line .. rank.name), animate)
end

local function PaintDetail(d, e, animate)
	D.Clear(d)
	d.element = e
	if not e then d:Hide() return end
	if state.view == "crates" then
		C.PaintDetail(d, e, crateModel or CrateModel(), { animate = animate, recipeDetail = function(dd, recipe, opts)
			opts.animate = animate
			RecipeDetail(dd, recipe, opts)
		end })
	elseif e.rank then RankDetail(d, e, animate)
	elseif e.recipe then RecipeDetail(d, e.recipe, { options = e.row.options, animate = animate }) end
	d:Show()
end

local function ModelFor(d)
	if not (d and d:IsShown()) then return nil end
	if d.where:IsShown() then return d.where.modelArea end
	if d.npc and d.learn:IsShown() then return d.learn.modelArea end
	return nil
end

-- Shows an element's detail; animate: the parts that changed cross-fade (old 90 ms ease-in, new 160 ms after 50), the
-- parts that did not stay; the model changes only with its NPC.
local function ShowDetail(e, animate)
	local old, new = frame.detail, frame.detailOther
	if not animate or Calm() or not (old:IsShown() and old.element) then
		Motion.Stop(old, "alpha")
		old:SetAlpha(1)
		for _, key in ipairs(D.SECTIONS) do if old[key] then Motion.Stop(old[key], "alpha") old[key]:SetAlpha(1) end end
		PaintDetail(old, e, false)
		new:Hide()
		D.ShowModel(frame.model, ModelFor(old), old.npc, false)
		return
	end
	frame.detail, frame.detailOther = new, old
	PaintDetail(new, e, false) -- the place bar slides only on a place chosen (ChoosePlace)
	if not e then return end
	local changed = {}
	for _, key in ipairs(D.Changed(old, new)) do changed[key] = true end
	new:SetAlpha(1)
	new:Show()
	for _, key in ipairs(D.SECTIONS) do
		local part = new[key]
		if part then
			Motion.Stop(part, "alpha")
			if changed[key] then
				part:SetAlpha(0)
				Motion.Run(part, "alpha", SECTION_IN, SECTION_DELAY, function(p) part:SetAlpha(p) end)
			else
				part:SetAlpha(1)
				if old[key] then old[key]:SetAlpha(0) end -- the old copy goes at once: nothing doubles
			end
		end
	end
	Motion.Run(old, "alpha", SECTION_OUT, 0, function(p) old:SetAlpha(1 - p) end, function()
		old:Hide()
		old:SetAlpha(1)
		for _, key in ipairs(D.SECTIONS) do if old[key] then old[key]:SetAlpha(1) end end
	end, EaseIn)
	D.ShowModel(frame.model, ModelFor(new), new.npc, true)
end

-- Another place on the plate: the bar slides, the NPC changes when it is another one; nothing else moves.
function R.ChoosePlace(i)
	if not frame then return end
	local d = frame.detail
	if (state.place[state.view] or 1) == i then return end
	state.place[state.view] = i
	local e = d.element
	if not e then return end
	-- Repaint the same element in place: unchanged parts keep their text, the plate moves its bar.
	PaintDetail(d, e, true)
	D.ShowModel(frame.model, ModelFor(d), d.npc, true)
end

--------------------------------------------------------------------------------
-- The rank plate, the search row's line, the empty text, the art
--------------------------------------------------------------------------------

local function PaintBar(bar, value, max, text, color)
	local share = math.max(0, math.min(1, (value or 0) / math.max(1, max or 1)))
	bar.fill:SetWidth(math.max(0.01, (PLATE.w - 6) * share))
	bar.fill:SetShown(share > 0)
	bar.share = share
	bar.fill:SetVertexColor(color[1], color[2], color[3])
	bar.text:SetText(text or "")
end

local function PaintPlate()
	local p = frame.plate
	p.arrow.spec = nil
	p.arrow:Hide()
	p.icon:Hide()
	p.value:SetText("")
	p.note:Hide()
	p.bar:Show()
	p.title:ClearAllPoints()
	p.title:SetPoint("TOPLEFT", 0, 0)
	if state.view == "crates" then
		local spec = C.PlateSpec(crateModel or CrateModel())
		p.icon:SetTexture(spec.icon)
		p.icon:Show()
		p.title:SetPoint("TOPLEFT", 22, -1)
		p.title:SetText(spec.title)
		p.value:SetText(spec.value)
		local c = spec.bar.reaction and FACTION_BAR_COLORS and FACTION_BAR_COLORS[spec.bar.reaction]
		PaintBar(p.bar, spec.bar.value, spec.bar.max, spec.bar.text, c and { c.r, c.g, c.b } or { 0.07, 0.66, 0.24 })
		p.bar.tip = spec.bar.tip
		p.titleHit.tip = spec.titleTip
		p.titleHit:SetShown(spec.titleTip ~= nil)
		frame.info:SetText(spec.info)
		frame.info.tip = spec.infoTip
		return
	end
	p.bar.tip = nil
	p.titleHit.tip = nil
	p.titleHit:Hide()
	local line, info, prof = LineState()
	if not info then
		p.title:SetText("Recipes")
		PaintBar(p.bar, 0, 1, #P.MyProfessions() == 0 and "Learn a profession at a trainer" or "", P.COLOR.EASY)
		return
	end
	frame.info:SetText(info.gathering and (info.name .. " has no recipes. Its ranks raise the cap.") or "")
	frame.info.tip = nil
	local titleText
	if not prof then
		titleText = info.name
		p.bar:Hide()
		p.note:SetText("Not learned by this character")
		p.note:Show()
		local first = P.Ranks(line)[1]
		if first and P.Level() >= (first.level or 0) then
			local trainers = S.NearestTrainers(first.set or 0)
			p.arrow.spec = { head = "Learn " .. info.name, rank = first, trainer = trainers[1], role = info.name .. " Trainer" }
		end
	else
		local now = RankNow(line, prof.cap)
		titleText = (now and (now.name .. " ") or "") .. info.name
		PaintBar(p.bar, prof.skill, prof.cap, ("%d / %d"):format(prof.skill or 0, prof.cap or 0), { 0.25, 0.49, 0.13 })
		local st = S.RankState(prof)
		if st and st.ready then
			p.arrow.spec = { head = st.rank.name .. " ready to train", rank = st.rank, trainer = st.trainers[1], role = info.name .. " Trainer" }
		end
	end
	p.title:SetText(titleText)
	if p.arrow.spec then
		local w = Plain(p.title:GetUnboundedStringWidth(), "number") or 120
		p.arrow:ClearAllPoints()
		p.arrow:SetPoint("TOPLEFT", p.title, "TOPLEFT", math.floor(w + 6), 1)
		p.arrow:Show()
	end
end
R.PaintPlate = function() if frame then PaintPlate() end end

local function GuideRank()
	local spec = frame and frame.plate.arrow.spec
	local trainer = spec and spec.trainer
	if not (trainer and S.HasPlace(trainer)) then return false end
	return S.Guide(trainer, spec.role)
end

local function PaintEmpty(elements)
	local _, info, prof = LineState()
	local text
	if #elements == 0 then
		if state.view == "crates" then text = nil
		elseif not info then
			text = #P.MyProfessions() == 0 and "Learn a profession at a trainer to see its recipes here." or "Pick a profession."
		elseif prof and not P.HasReadLine(info.line) and #P.Recipes(info.line) > 0 then
			text = ("Open %s once to read the recipes you know."):format(info.name)
		elseif state.search ~= "" then
			text = ('No recipe matches "%s".'):format(state.search)
		else
			text = "You know every recipe."
		end
	end
	frame.empty:SetText(text or "")
	frame.empty:SetShown(text ~= nil)
end

local function PaintCard()
	local atlas
	if state.view == "crates" then atlas = D.CardAtlas({ name = "Leatherworking" })
	else local _, info = LineState() atlas = D.CardAtlas(info) end
	if atlas then frame.card:SetAtlas(atlas) frame.card:Show() else frame.card:Hide() end
end

local function ViewIcon(view)
	if view == "crates" then return D.ItemIcon(CRATE_ICON) end
	local info = IsLine(view) and P.LineInfo(view)
	return info and ("Interface\\Icons\\" .. info.icon) or TAB_ICON
end

local function PaintPortrait(animate)
	local icon = ViewIcon(state.view)
	if frame.SetPortraitToAsset then pcall(frame.SetPortraitToAsset, frame, icon) end
	local portrait = frame.GetPortrait and select(2, pcall(frame.GetPortrait, frame))
	if type(portrait) == "table" and portrait.SetAlpha then
		if animate and not Calm() then
			portrait:SetAlpha(0)
			Motion.Run(portrait, "alpha", PORTRAIT_IN, 0, function(p) portrait:SetAlpha(p) end)
		else
			Motion.Stop(portrait, "alpha")
			portrait:SetAlpha(1)
		end
	end
end

--------------------------------------------------------------------------------
-- Tabs (ours, drawn with Blizzard's tab atlases; never overlapping)
--------------------------------------------------------------------------------

local measure
local function TextWidth(text)
	if not measure then
		measure = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		measure:Hide()
	end
	measure:SetText(text)
	local w = Plain(measure:GetUnboundedStringWidth(), "number")
	return math.ceil(w or (#text * 5.5))
end
R.TextWidth = function(text) return frame and TextWidth(text) or #text * 5.5 end

-- A tab's width: 10 + 18 (icon) + label + 10 (+12 for an arrow); icon only: 10 + 14 + 10.
local function TabWidth(label, icon, arrow)
	local w = TAB_PAD * 2 + (icon and 18 or 0) + (label and label ~= "" and TextWidth(label) or -4) + (arrow and 12 or 0)
	return w
end
R.TabWidth = function(...) return TabWidth(...) end

local TAB_ART = {
	{ "left", "uiframe-tab-left", "uiframe-activetab-left" },
	{ "right", "uiframe-tab-right", "uiframe-activetab-right" },
	{ "middle", "_uiframe-tab-center", "_uiframe-activetab-center" },
}

local function NewTab(parent)
	local t = CreateFrame("Button", nil, parent)
	t:SetHeight(TAB_H)
	t:RegisterForClicks("LeftButtonUp")
	t.art = {}
	for _, spec in ipairs(TAB_ART) do t.art[spec[1]] = t:CreateTexture(nil, "BACKGROUND") end
	t.icon = t:CreateTexture(nil, "ARTWORK")
	t.icon:SetSize(TAB_ICON_SIZE, TAB_ICON_SIZE)
	t.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
	t.iconEdge = t:CreateTexture(nil, "BORDER")
	t.iconEdge:SetColorTexture(0, 0, 0, 0.8)
	t.iconEdge:SetPoint("TOPLEFT", t.icon, "TOPLEFT", -1, 1)
	t.iconEdge:SetPoint("BOTTOMRIGHT", t.icon, "BOTTOMRIGHT", 1, -1)
	t.text = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	t.text:SetJustifyH("LEFT")
	t.text:SetWordWrap(false)
	t.arrowTex = t:CreateTexture(nil, "OVERLAY")
	t.arrowTex:SetSize(9, 9)
	t.arrowTex:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
	t.hl = t:CreateTexture(nil, "HIGHLIGHT")
	t.hl:SetPoint("TOPLEFT", 4, -8)
	t.hl:SetPoint("BOTTOMRIGHT", -4, 2)
	t.hl:SetColorTexture(1, 1, 1, 0.06)
	return t
end

-- Paints one tab: x, width, label, icon, on (chosen), dim (the temporary Other tab), arrow (Other).
local function PaintTab(t, spec)
	t:ClearAllPoints()
	t:SetPoint("TOPLEFT", frame, "TOPLEFT", spec.x, -TAB_Y)
	t:SetWidth(spec.w)
	local on = spec.on
	local h = on and 31 or 27
	local cap = math.min(22, math.floor(spec.w / 2))
	for _, a in ipairs(TAB_ART) do
		local tex = t.art[a[1]]
		local name = L.AtlasName(on and a[3] or a[2])
		if name then tex:SetAtlas(name) else tex:SetColorTexture(0.18, 0.15, 0.12, 0.9) end
		tex:SetTexCoord(0, 1, 1, 0.25) -- PanelTopTabButtonMixin's flip: the bottom 75% upside down
		tex:SetHeight(h)
		tex:ClearAllPoints()
	end
	t.art.left:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", 0, 0)
	t.art.left:SetWidth(cap)
	t.art.right:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 0, 0)
	t.art.right:SetWidth(cap)
	t.art.middle:SetPoint("BOTTOMLEFT", t.art.left, "BOTTOMRIGHT")
	t.art.middle:SetPoint("BOTTOMRIGHT", t.art.right, "BOTTOMLEFT")
	t.icon:SetShown(spec.icon ~= nil)
	t.iconEdge:SetShown(spec.icon ~= nil)
	t.text:SetText(spec.label or "")
	t.text:ClearAllPoints()
	t.text:SetPoint("TOPLEFT", TAB_PAD + (spec.icon and 18 or 0), -(on and 15 or 17)) -- 0.90.9: 1 lower, clear of the top line
	if spec.icon then
		t.icon:SetTexture(spec.icon)
		t.icon:ClearAllPoints()
		-- Centred on the label's line, 4 left of it (report 2026-10-11: a fixed top sat high beside the text).
		-- (0.99.495, report 20261212-041720) An icon-only tab has an empty label, and an empty text has no height: the
		-- icon sat on the line's top, 5 too high (the report's frame record: its middle 17.5 under the tab's top, the
		-- label's top). The same place by the font's own height.
		if spec.label and spec.label ~= "" then
			t.icon:SetPoint("RIGHT", t.text, "LEFT", -4, 0)
		else
			local _, size = t.text:GetFont()
			t.icon:SetPoint("RIGHT", t, "TOPLEFT", TAB_PAD + 14, -((on and 15 or 17) + (Plain(size, "number") or 10) / 2))
		end
	end
	local c = spec.dim and P.COLOR.DISABLED or (on and P.COLOR.HIGHLIGHT or P.COLOR.NORMAL)
	if spec.dim and on then c = { 0.78, 0.78, 0.78 } end
	Color(t.text, c)
	t.arrowTex:SetShown(spec.arrow and true or false)
	if spec.arrow then
		t.arrowTex:ClearAllPoints()
		t.arrowTex:SetPoint("TOPLEFT", spec.w - TAB_PAD - 9, -(on and 16 or 18))
	end
	t.spec = spec
	t:Show()
end

-- The tab set for the professions you have (and a temporary one): { views, mode, cratesLabel, overflow }, laid out in
-- the room between the portrait and Waylaid Crates. Pure on its inputs (the harness feeds widths). crates / lines
-- false (0.89.3, their switches): no Waylaid Crates tab / no profession tabs and no Other; nil means shown.
function R.LayoutTabs(profs, width, crates, lines)
	width = width or W
	crates, lines = crates ~= false, lines ~= false
	local room = width - TAB_X - 10
	-- A profession picked under Other (not yours) is shown IN the Other tab - its icon and name, the arrow to pick
	-- another - not as a tab of its own (reports 20261208-095546 and 105405, "...": the extra tab
	-- left no room, so every tab fell to a bare icon).
	local extra
	local mine = {}
	for _, p in ipairs(profs) do
		if p.notMine and lines then extra = p else mine[#mine + 1] = p end
	end
	profs = mine
	-- (0.99.495, report 20261212-041720, "...": with five
	-- professions of his own, the picked one's name in the Other tab took the room of the others' labels, and every tab
	-- fell to a bare icon) your own tabs are laid out as if nothing were picked - the Other tab at its plain width -
	-- and the picked profession's label takes the room that is left: its name, its short name, or only its icon and
	-- the arrow (the window's own heading names it).
	local otherW = lines and TabWidth("Other", nil, true) or 0
	local function LabelOf(p, mode)
		if mode == "icon" then return "" end
		if mode == "short" then return SHORT_LABEL[p.name] or p.name end
		return p.name
	end
	local function Sum(list, mode, cw)
		local sum = 0
		for _, p in ipairs(list) do sum = sum + TabWidth(LabelOf(p, mode), true) + TAB_GAP end
		return sum + (lines and otherW + TAB_GAP or 0) + cw + 8
	end
	local cratesLabel = crates and "Waylaid Crates" or nil
	local cw = crates and TabWidth(cratesLabel, true) or 0
	local mode, shown, overflow = "full", {}, {}
	if lines then
		for i, p in ipairs(profs) do shown[i] = p end
	end
	if Sum(shown, "full", cw) > room then
		if crates then
			cratesLabel = "Crates"
			cw = TabWidth(cratesLabel, true)
		end
		if Sum(shown, "full", cw) <= room then mode = "full"
		elseif Sum(shown, "short", cw) <= room then mode = "short"
		else mode = "icon" end
	end
	while Sum(shown, mode, cw) > room and #shown > 1 do
		table.insert(overflow, 1, table.remove(shown))
	end
	local otherLabel = "Other"
	if lines and extra then
		local rest = Sum(shown, mode, cw) - otherW
		otherLabel = ""
		for _, label in ipairs({ extra.name, SHORT_LABEL[extra.name] or extra.name }) do
			if rest + TabWidth(label, true, true) <= room then otherLabel = label break end
		end
		otherW = TabWidth(otherLabel, true, true)
	end
	local out = { mode = mode, cratesLabel = cratesLabel, overflow = overflow, tabs = {} }
	local x = TAB_X
	for _, p in ipairs(shown) do
		local label = LabelOf(p, mode)
		local w = TabWidth(label, true)
		out.tabs[#out.tabs + 1] = { view = p.line, x = x, w = w, label = label, name = p.name, icon = p.icon, dim = p.notMine }
		x = x + w + TAB_GAP
	end
	if lines then
		out.tabs[#out.tabs + 1] = { view = "other", x = x, w = otherW, label = otherLabel, arrow = true,
			icon = extra and extra.icon or nil, name = extra and extra.name or nil, current = extra and extra.line or nil, dim = extra and true or nil }
	end
	if crates then
		out.tabs[#out.tabs + 1] = { view = "crates", x = width - 10 - cw, w = cw, label = cratesLabel, name = "Waylaid Crates", icon = "crates" }
	end
	return out
end

local function TabProfs()
	local list = {}
	for _, prof in ipairs(P.MyProfessions()) do
		local info = P.LineInfo(prof.line)
		if info then list[#list + 1] = { line = prof.line, name = info.name, icon = "Interface\\Icons\\" .. info.icon } end
	end
	if state.extra then
		local info = P.LineInfo(state.extra)
		if info then list[#list + 1] = { line = state.extra, name = info.name, icon = "Interface\\Icons\\" .. info.icon, notMine = true } end
	end
	return list
end

-- A tab says only its name, and only when its label does not - cut short, a short name, a bare icon (report
-- 2026-10-11: the skill and rank lines over the window were clutter; the window's own header shows them).
local function TabTooltip(self)
	local spec = self.spec
	if not (spec and self.text and (self.text:IsTruncated() or (spec.name ~= nil and spec.label ~= spec.name))) then return end
	GameTooltip:SetOwner(self, "ANCHOR_NONE")
	GameTooltip:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
	GameTooltip:SetText(spec.name or spec.label or "", 1, 1, 1)
	GameTooltip:Show()
end

local function OtherMenu(owner)
	ns.ContextMenu(owner, function(_, root)
		if root.SetTag then root:SetTag("MENU_SPOOKIEUI_RECIPES_OTHER") end
		root:CreateTitle("Other professions")
		local mine = {}
		for _, prof in ipairs(P.MyProfessions()) do mine[prof.line] = true end
		local lines = {}
		for _, overflow in ipairs(frame.tabLayout and frame.tabLayout.overflow or {}) do
			lines[#lines + 1] = { line = overflow.line, name = overflow.name }
		end
		local data = P.Data()
		local others = {}
		for line, row in pairs(data and data.lines or {}) do
			if not mine[line] then others[#others + 1] = { line = line, name = row[1], icon = row[2] } end
		end
		table.sort(others, function(a, b) return a.name < b.name end)
		for _, o in ipairs(others) do lines[#lines + 1] = o end
		for _, o in ipairs(lines) do
			local info = P.LineInfo(o.line)
			local text = ("|TInterface\\Icons\\%s:14:14:0:0|t %s"):format(info and info.icon or "INV_Misc_QuestionMark", o.name)
			root:CreateButton(text, function() R.PickOther(o.line) end)
		end
	end)
end

local function PaintTabs()
	frame.tabLayout = R.LayoutTabs(TabProfs(), nil, P.CratesOn(), P.WindowOn())
	frame.tabPool = frame.tabPool or {}
	local used = 0
	for _, spec in ipairs(frame.tabLayout.tabs) do
		used = used + 1
		local t = frame.tabPool[used]
		if not t then
			t = NewTab(frame.tabBar)
			t:SetScript("OnClick", Guard(function(self)
				local view = self.spec and self.spec.view
				if not view then return end
				PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841)
				if view == "other" then OtherMenu(self) else R.SetView(view, true) end
			end))
			t:SetScript("OnEnter", Guard(TabTooltip))
			t:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
			frame.tabPool[used] = t
		end
		local icon = spec.icon == "crates" and D.ItemIcon(CRATE_ICON) or spec.icon
		PaintTab(t, { x = spec.x, w = spec.w, label = spec.label, icon = icon, on = spec.view == state.view or (spec.current ~= nil and spec.current == state.view), dim = spec.dim,
			arrow = spec.arrow, view = spec.view, name = spec.name })
	end
	for i = used + 1, #frame.tabPool do frame.tabPool[i]:Hide() end
end
function R.Tabs() return frame and frame.tabPool or {} end

--------------------------------------------------------------------------------
-- Redraw, select, switch
--------------------------------------------------------------------------------

local function SelectedKey() return state.selected[state.view] end
local function ElementByKey(key) return key and frame.list.byKey[key] or nil end

-- The whole content. how: nil / "replace" (at once), "search", "fold" (in place), "refresh" (at once, from data the
-- player did not ask for: the scroll stays where the player left it).
R.redraws = 0 -- counted for the harness
function R.Redraw(how)
	if not frame then return end
	R.redraws = R.redraws + 1
	if state.view == "crates" then CrateModel() end
	local elements = Elements()
	L.SetElements(frame.list, elements, how)
	local key = SelectedKey()
	if not ElementByKey(key) and how ~= "search" and how ~= "fold" then
		local first = L.FirstItem(frame.list)
		key = first and first.key or nil
		state.place[state.view] = nil
	end
	state.selected[state.view] = key
	local inPlace = how == "search" or how == "fold"
	if ElementByKey(key) then
		if not inPlace then
			L.Select(frame.list, key, false)
			if how ~= "refresh" then L.ScrollTo(frame.list, key) end
		end
	elseif not inPlace then
		L.Select(frame.list, nil, false)
	end
	if #elements == 0 and state.view ~= "crates" then
		ShowDetail(nil, false)
	elseif ElementByKey(key) and (not inPlace or not frame.detail.element or frame.detail.element.key ~= key or how == "refresh") then
		ShowDetail(ElementByKey(key), false)
	elseif ElementByKey(key) and inPlace then
		-- The same element in a new element table: keep the detail, point it at the new one.
		frame.detail.element = ElementByKey(key)
	end
	PaintPlate()
	PaintEmpty(elements)
	local searchRow = IsLine(state.view) and not (P.LineInfo(state.view) or {}).gathering
	frame.search:SetShown(searchRow)
	if frame.filter then frame.filter:SetShown(searchRow) end
	frame.info:SetShown(not searchRow)
end

local function SelectElement(e, animate)
	if not e or e.kind == "header" or e.kind == "note" then return end
	if state.selected[state.view] ~= e.key then state.place[state.view] = nil end
	state.selected[state.view] = e.key
	L.Select(frame.list, e.key, animate)
	ShowDetail(e, animate)
end
R.SelectElement = SelectElement

local function TabIndex(view)
	for i, spec in ipairs(frame.tabLayout and frame.tabLayout.tabs or {}) do if spec.view == view then return i end end
	return 0
end

-- Moves the content layer: x units right of its place.
local function ContentX(x)
	frame.content:ClearAllPoints()
	frame.content:SetPoint("TOPLEFT", frame, "TOPLEFT", x, 0)
	frame.content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", x, 0)
end

local function Swap(view)
	state.view = view
	state.lastView = view
	state.search = ""
	if frame.search:GetText() ~= "" then frame.search:SetText("") end
	local db = DB()
	if db then db.recipesTab = view end
	PaintTabs()
	PaintCard()
	R.Redraw("replace")
end

-- Another tab: the frame and the tabs stay; the content layer goes 8 toward where it came from (100 ms ease-in) and
-- the new one comes from 12 on the tab's side (220 ms ease-out); the portrait fades in (160).
function R.SetView(view, animate)
	if not frame then state.view = view return end
	if view == state.view then return end
	if IsLine(view) and P.MyProfession(view) and state.extra then state.extra = nil end
	local from = state.view
	if not animate or Calm() or not frame:IsShown() then
		Motion.Stop(frame.content, "swap")
		ContentX(0)
		frame.content:SetAlpha(1)
		Swap(view)
		PaintPortrait(false)
		return
	end
	local fromIndex = TabIndex(from)
	PaintTabs() -- Blizzard's tabs: instant (the new one chosen at once)
	state.view = view
	PaintTabs()
	local dir = TabIndex(view) >= fromIndex and 1 or -1
	state.view = from
	local content = frame.content
	Motion.Run(content, "swap", SWAP_OUT, 0, function(p)
		content:SetAlpha(1 - p)
		ContentX(-dir * SWAP_OUT_X * p)
	end, function()
		Swap(view)
		PaintPortrait(true)
		ContentX(dir * SWAP_IN_X)
		content:SetAlpha(0)
		Motion.Run(content, "swap", SWAP_IN, 0, function(p)
			content:SetAlpha(p)
			ContentX(dir * SWAP_IN_X * (1 - p))
		end)
	end, EaseIn)
end

-- A profession you do not have, from Other: its temporary tab after yours (an overflowed one of yours: its own view).
function R.PickOther(line)
	if not P.MyProfession(line) then state.extra = line end
	R.SetView(line, true)
	if frame then PaintTabs() end
end

-- Compatibility for callers that think in lines.
function R.SetLine(line, animate) R.SetView(line, animate) end

--------------------------------------------------------------------------------
-- Search, Filter
--------------------------------------------------------------------------------

local function Refilter()
	S.Invalidate()
	R.Redraw("search")
end

local function FilterMenu(_, root)
	if root.SetTag then root:SetTag("MENU_SPOOKIEUI_RECIPES_FILTER") end
	local db = DB() or {}
	root:CreateTitle("Gear")
	root:CreateRadio("For my class", function() return FilterTable().gear == "mine" end, function() FilterTable().gear = "mine" Refilter() end)
	root:CreateRadio("For every class", function() return FilterTable().gear ~= "mine" end, function() FilterTable().gear = nil Refilter() end)
	root:CreateTitle("Sort")
	root:CreateRadio("By skill", function() return FilterTable().sort ~= "profit" end, function() FilterTable().sort = nil Refilter() end)
	root:CreateRadio("By profit", function() return FilterTable().sort == "profit" end, function() FilterTable().sort = "profit" Refilter() end)
	root:CreateTitle("Sources")
	local kinds = db.sources == "trainerVendor" and { "trainer", "vendor" } or S.KINDS
	for _, kind in ipairs(kinds) do
		root:CreateCheckbox(S.KIND_LABEL[kind], function() return FilterTable()[kind] ~= false end, function()
			local f = FilterTable()
			f[kind] = f[kind] == false and true or false
			Refilter()
		end)
	end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function BuildPlate(parent)
	local p = CreateFrame("Frame", nil, parent)
	p:SetSize(PLATE.w, 38)
	p:SetPoint("TOPLEFT", frame, "TOPLEFT", PLATE.x, -PLATE.y)
	p.icon = p:CreateTexture(nil, "ARTWORK")
	p.icon:SetSize(16, 16)
	p.icon:SetPoint("TOPLEFT", 0, 0)
	p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
	p.title:SetJustifyH("LEFT")
	p.title:SetWordWrap(false)
	p.value = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
	p.value:SetPoint("TOPRIGHT", 0, 0)
	p.value:SetJustifyH("RIGHT")
	-- The title line's hover (the crates' Merchant's Favor: what it is; PaintPlate sets .tip, a function filling the
	-- tooltip). Made before the rank arrow, which lies over it.
	p.titleHit = CreateFrame("Frame", nil, p)
	p.titleHit:SetPoint("TOPLEFT", 0, 0)
	p.titleHit:SetSize(PLATE.w, 17)
	p.titleHit:EnableMouse(true)
	p.titleHit:SetScript("OnEnter", Guard(function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		self.tip(GameTooltip)
		GameTooltip:Show()
	end))
	p.titleHit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	p.titleHit:Hide()
	-- The skill bar (and the crates' standing): Blizzard's skill bar art, a green fill, the text centred on its height.
	local bar = CreateFrame("Frame", nil, p)
	bar:SetSize(PLATE.w, 16)
	bar:SetPoint("TOPLEFT", 0, -19)
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	L.SetAtlasOr(bar.bg, "professions-skillbar-bg", 0, 0, 0, 0.7)
	-- The fill: a plain texture 3 inside the frame's rim, its width the share (PaintBar).
	bar.fill = bar:CreateTexture(nil, "ARTWORK")
	bar.fill:SetColorTexture(1, 1, 1, 1)
	bar.fill:SetPoint("TOPLEFT", 3, -3)
	bar.fill:SetHeight(10)
	bar.frameArt = CreateFrame("Frame", nil, bar)
	bar.frameArt:SetAllPoints()
	bar.frameArt:SetFrameLevel(bar:GetFrameLevel() + 2)
	bar.frameTex = bar.frameArt:CreateTexture(nil, "OVERLAY")
	bar.frameTex:SetAllPoints()
	L.SetAtlasOr(bar.frameTex, "professions-skillbar-frame", 0, 0, 0, 0)
	bar.text = bar.frameArt:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.text:SetPoint("LEFT", 0, 0)
	bar.text:SetPoint("RIGHT", 0, 0)
	bar.text:SetJustifyH("CENTER")
	bar.text:SetJustifyV("MIDDLE") -- centred on the bar's height (the user, 2026-10-09: text on bars sat high)
	bar:EnableMouse(true)
	bar:SetScript("OnEnter", Guard(function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end))
	bar:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	p.bar = bar
	p.note = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall2")
	p.note:SetPoint("TOPLEFT", 0, -20)
	p.note:Hide()
	-- The next rank's arrow: bags-greenarrow 12 x 13 beside the title; the tooltip says what and where, a click guides.
	local arrow = CreateFrame("Button", nil, p)
	arrow:SetSize(14, 15)
	arrow.tex = arrow:CreateTexture(nil, "ARTWORK")
	arrow.tex:SetSize(12, 13)
	arrow.tex:SetPoint("TOPLEFT", 1, -1)
	L.SetAtlasOr(arrow.tex, "bags-greenarrow", 0.1, 1, 0.1, 1)
	arrow.glow = arrow:CreateTexture(nil, "HIGHLIGHT")
	arrow.glow:SetAllPoints(arrow.tex)
	L.SetAtlasOr(arrow.glow, "bags-greenarrow", 0.1, 1, 0.1, 1)
	arrow.glow:SetBlendMode("ADD")
	arrow.glow:SetAlpha(0.5)
	arrow:SetScript("OnClick", Guard(function() GuideRank() end))
	arrow:SetScript("OnEnter", Guard(function(self)
		local spec = self.spec
		if not spec then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local G, N = P.COLOR.GREEN, P.COLOR.NORMAL
		local trainer = spec.trainer
		GameTooltip:SetText(spec.head .. (trainer and (DOT .. trainer.name .. (trainer.zone and (", " .. trainer.zone) or "")) or ""), G[1], G[2], G[3])
		if (spec.rank.cost or 0) > 0 then GameTooltip:AddDoubleLine("Costs", P.Money(spec.rank.cost), N[1], N[2], N[3], 1, 1, 1) end
		GameTooltip:AddLine(" ")
		if trainer and S.HasPlace(trainer) then GameTooltip:AddLine("Click: guide me there", G[1], G[2], G[3])
		else GameTooltip:AddLine("No trainer of your side with a place on the map is known.", 1, 1, 1, true) end
		GameTooltip:Show()
	end))
	arrow:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	arrow:Hide()
	p.arrow = arrow
	return p
end

local function Build()
	if frame then return frame end
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIRecipes", UIParent, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then return nil end
	frame = f
	if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
	f:SetSize(W, H)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:Hide()
	if f.SetTitle then pcall(f.SetTitle, f, "Recipes") end
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIRecipes") end -- Esc closes it
	f.onCloseCallback = function()
		R.Close(true, "x")
		return false
	end
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self)
		if state.mode == "alone" and not InCombatLockdown() then self:StartMoving() end
	end)
	f:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		if state.mode ~= "alone" then return end
		local point, _, relPoint, x, y = self:GetPoint(1)
		local db = DB()
		if db and point then db.recipesPoint = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) } end
	end))
	if f.Inset then
		f.Inset:ClearAllPoints()
		f.Inset:SetPoint("TOPLEFT", 4, -CONTENT_Y)
		f.Inset:SetPoint("BOTTOMRIGHT", -4, 4)
	end
	-- Blizzard's professions page behind everything.
	f.page = f:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.page:SetPoint("TOPLEFT", 3, -21)
	f.page:SetPoint("BOTTOMRIGHT", -3, 3)
	if not L.SetAtlasOr(f.page, "profession-background-template2", 0.08, 0.07, 0.06, 1) then f.page:SetAlpha(1) else f.page:SetAlpha(0.9) end
	-- The tabs (their own frame: they never move with the content).
	f.tabBar = CreateFrame("Frame", nil, f)
	f.tabBar:SetAllPoints()
	-- The content layer: everything under the tabs; a tab switch moves and fades only this.
	local content = CreateFrame("Frame", nil, f)
	content:SetPoint("TOPLEFT")
	content:SetPoint("BOTTOMRIGHT")
	f.content = content
	f.swap = content -- the old name (harness, self-test)
	-- Left: Blizzard's recipe list background. Right: the well (card art inside common-insideframe).
	f.leftBg = content:CreateTexture(nil, "BACKGROUND")
	f.leftBg:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT.x, -LEFT.y)
	f.leftBg:SetSize(LEFT.w, LEFT.h)
	L.SetAtlasOr(f.leftBg, "professions-background-summarylist", 0.06, 0.05, 0.04, 0.9)
	local well = CreateFrame("Frame", nil, content)
	well:SetPoint("TOPLEFT", f, "TOPLEFT", D.WELL.x, -D.WELL.y)
	well:SetSize(D.WELL.w, D.WELL.h)
	f.well = well
	well.back = well:CreateTexture(nil, "BACKGROUND")
	well.back:SetAllPoints()
	well.back:SetColorTexture(0.078, 0.063, 0.047, 1)
	f.card = well:CreateTexture(nil, "BACKGROUND", nil, 1)
	f.card:SetPoint("TOPLEFT", 4, -4)
	f.card:SetPoint("BOTTOMRIGHT", -4, 4)
	f.card:SetAlpha(0.6)
	f.edge = D.Nine(well, "common-insideframe", 12, 24, "BORDER")
	f.plate = BuildPlate(content)
	f.info = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall2")
	f.info:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -(SEARCH.y + 3))
	f.info:SetWidth(278) -- to the left column's right edge (6 + 288)
	f.info:SetJustifyH("LEFT")
	f.info:SetWordWrap(false)
	f.infoHit = CreateFrame("Frame", nil, content)
	f.infoHit:SetAllPoints(f.info)
	f.infoHit:EnableMouse(true)
	f.infoHit:SetScript("OnEnter", Guard(function(self)
		if not f.info.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(f.info:GetText() or "", 1, 1, 1, 1, true)
		GameTooltip:AddLine(f.info.tip, nil, nil, nil, true)
		GameTooltip:Show()
	end))
	f.infoHit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	-- Search: SearchBoxTemplate at its own 20 height, in its own row; Filter beside it.
	local search = CreateFrame("EditBox", nil, content, "SearchBoxTemplate")
	search:SetSize(SEARCH.w, 20)
	search:SetPoint("TOPLEFT", f, "TOPLEFT", SEARCH.x + 4, -SEARCH.y) -- the template's left cap hangs 4 out
	search:SetAutoFocus(false)
	search:HookScript("OnTextChanged", Guard(function(self)
		local text = Plain(self:GetText(), "string") or ""
		if text == state.search then return end
		state.search = text
		R.Redraw("search")
	end))
	search:SetScript("OnEscapePressed", function(self)
		if (Plain(self:GetText(), "string") or "") ~= "" then self:SetText("") else self:ClearFocus() end
	end)
	search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	f.search = search
	-- Our dropdown button and menu (UI/ContextMenu.lua): Blizzard's DropdownButton opens its menu system, which crashes
	-- the client from addon code (build 70338).
	local filter = ns.MenuButton(content, { width = FILTER.w, height = 22, text = "Filter", generator = FilterMenu })
	filter:SetPoint("TOPLEFT", f, "TOPLEFT", FILTER.x, -FILTER.y)
	f.filter = filter
	-- The list.
	local list = L.New(content, LIST.w, LIST.h, {
		init = InitRow,
		onClick = function(e, _, row)
			-- the crates tab: a crate or a Favor buy to the chat line or the AH's search box (Crates.lua C.LinkClick)
			if state.view == "crates" and C.LinkClick(C.ElementItem(e)) then return end
			if e.recipe and ((IsModifiedClick and IsModifiedClick("CHATLINK")) or IsShiftKeyDown()) then
				local link = LinkOf(e.recipe)
				if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
				return
			end
			SelectElement(e, true)
			if row then RowTooltip(row, e) end
		end,
		onHeader = function(e)
			local view = state.view
			state.folded[view] = state.folded[view] or {}
			state.folded[view][e.group] = not e.folded
			R.Redraw("fold")
		end,
		onEnter = function(row, e) RowTooltip(row, e) end,
	})
	list.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", LIST.x, -LIST.y)
	f.list = list
	f.empty = content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	f.empty:SetPoint("TOPLEFT", f, "TOPLEFT", LIST.x + 12, -LIST.y - 10)
	f.empty:SetWidth(LIST.w - 30)
	f.empty:SetJustifyH("LEFT")
	f.empty:SetWordWrap(true)
	f.empty:Hide()
	-- The detail's head ring and reagent slots are Blizzard's templates (load on demand): loaded first when the window
	-- opens before any profession window this session (never in combat).
	if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.LoadAddOn and not C_AddOns.IsAddOnLoaded("Blizzard_ProfessionsTemplates")
		and not InCombatLockdown() then
		pcall(C_AddOns.LoadAddOn, "Blizzard_ProfessionsTemplates")
	end
	-- Two details (a selection cross-fades the parts that changed) and the one model over the shown one.
	f.detail = D.New(well, R)
	f.detail:SetPoint("TOPLEFT")
	f.detailOther = D.New(well, R)
	f.detailOther:SetPoint("TOPLEFT")
	f.detailOther:Hide()
	f.model = D.NewModel(well)
	f:HookScript("OnShow", Guard(function() R.LiveEvents(true) end))
	f:SetScript("OnHide", Guard(function()
		R.LiveEvents(false)
		R.Leave()
		state.search = ""
		if frame.search:GetText() ~= "" then frame.search:SetText("") end
		if state.mode == "alone" then state.mode = nil end
		C.HideUse()
		R.PaintTab()
	end))
	-- 0.97.8: alone and never dragged, a panel beside Blizzard's (UI/PanelSlots.lua); docked it stays over Blizzard's
	-- window. A move takes the Waylaid Crates' use layer away (laid again under the pointer). Added after the OnHide
	-- script above (its hooks would go with a later SetScript).
	ns.PanelSlots.Add(f, {
		key = "recipes",
		managed = function()
			local db = DB()
			return state.mode == "alone" and not (db and ns.ValidPlace and ns.ValidPlace(db.recipesPoint) and type(db.recipesPoint[1]) == "string")
		end,
		forget = function()
			local db = DB()
			if not db then return false end
			db.recipesPoint = nil
		end,
		place = function(x, y)
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
			f:SetSize(W, H)
		end,
		moved = function() C.HideUse() end,
		close = function() R.Close(false) end,
	})
	return f
end
R.Build = Build

--------------------------------------------------------------------------------
-- The side tab on Blizzard's window
--------------------------------------------------------------------------------

local function LastBlizzardTab()
	local pf = _G.ProfessionsFrame
	if not pf then return nil end
	local last
	if type(pf.ProfessionsOverviewTab) == "table" and pf.ProfessionsOverviewTab:IsShown() then last = pf.ProfessionsOverviewTab end
	for _, t in ipairs(type(pf.rightProfessionTabs) == "table" and pf.rightProfessionTabs or {}) do
		if type(t) == "table" and t:IsShown() then last = t end
	end
	return last
end
R.LastBlizzardTab = LastBlizzardTab

-- Our two tabs (Recipes, then Level up: the profession planner) sit as a group of their own under Blizzard's, a wider gap
-- between the groups than inside one (the user 2026-12-02: "...")
local GROUP_GAP, TAB_GAP = 24, 4
local planTab
function R.PlaceTab()
	if not tab then return end
	local anchor = LastBlizzardTab()
	tab:ClearAllPoints()
	if anchor then
		tab:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -GROUP_GAP)
	else
		tab:SetPoint("TOPLEFT", _G.ProfessionsFrame, "TOPRIGHT", 0, -60)
	end
	if planTab then
		planTab:ClearAllPoints()
		planTab:SetPoint("TOPLEFT", tab, "BOTTOMLEFT", 0, -TAB_GAP)
		-- A rogue has one Blizzard tab more (Poisons): the group then ran past the window's bottom edge (the user
		-- 2026-12-02: "..."). The gap above our group shrinks (to 8 at least) until Level up ends inside the window.
		local pf = _G.ProfessionsFrame
		-- (in our tab's units: the window may carry another scale)
		local k = (Plain(pf and pf:GetEffectiveScale(), "number") or 1) / (Plain(tab:GetEffectiveScale(), "number") or 1)
		local bottom = pf and Plain(pf:GetBottom(), "number")
		bottom = bottom and bottom * k
		local ours = Plain(planTab:GetBottom(), "number")
		if anchor and bottom and ours and ours < bottom + 6 then
			local gap = math.max(8, GROUP_GAP - math.ceil(bottom + 6 - ours))
			tab:ClearAllPoints()
			tab:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -gap)
		end
	end
	R.RaiseTab()
end

local function Layer()
	local base = Plain(frame:GetFrameLevel(), "number") or 1
	-- The portrait under the border: the border's portrait ring lies over the icon's edge, as in Blizzard's own windows
	-- (reports 20261208-105519/105537, "...": on top, it covered the ring).
	local pc = frame.PortraitContainer
	if type(pc) == "table" and pc.SetFrameLevel then pc:SetFrameLevel(base + 1) end
	if type(frame.NineSlice) == "table" and frame.NineSlice.SetFrameLevel then frame.NineSlice:SetFrameLevel(base + 2) end
	frame.tabBar:SetFrameLevel(base + 3)
	frame.content:SetFrameLevel(base + 4)
end
R.Layer = function() if frame then Layer() end end

function R.RaiseTab()
	local pf = _G.ProfessionsFrame
	if not (tab and pf) then return end
	local strata = Plain(pf:GetFrameStrata(), "string")
	if strata then tab:SetFrameStrata(strata) end
	local anchor = LastBlizzardTab() or pf
	tab:SetFrameLevel(math.min((Plain(anchor:GetFrameLevel(), "number") or 1) + 1, 9000))
	if planTab then
		if strata then planTab:SetFrameStrata(strata) end
		planTab:SetFrameLevel(math.min((Plain(anchor:GetFrameLevel(), "number") or 1) + 1, 9000))
	end
	if frame and frame:IsShown() and state.mode == "docked" then
		if strata then frame:SetFrameStrata(strata) end
		frame:SetFrameLevel(math.min((Plain(pf:GetFrameLevel(), "number") or 1) + 20, 8900))
		Layer()
	end
end

-- Blizzard's side tabs on its window (the overview and one per profession), read only.
local function BlizzardTabs()
	local pf = _G.ProfessionsFrame
	local out = {}
	if type(pf) ~= "table" then return out end
	if type(pf.ProfessionsOverviewTab) == "table" then out[#out + 1] = pf.ProfessionsOverviewTab end
	for _, t in ipairs(type(pf.rightProfessionTabs) == "table" and pf.rightProfessionTabs or {}) do
		if type(t) == "table" then out[#out + 1] = t end
	end
	return out
end
R.BlizzardTabs = BlizzardTabs

-- One active tab on the window's edge (report 2026-10-11, "this icon should never be active when another tab is"):
-- ours shows its selected art only while our window is docked and shown, and then Blizzard's checked tab hides its
-- selected art (the alpha of its SelectedTexture, a widget value: Blizzard's SetChecked keeps showing / hiding it as
-- it likes and nothing of theirs reads the alpha); when ours closes their art is back. Every state of ours is set
-- here, whatever was set before: the selected art, the template's pulsing TabGlow (never ours) and the hover art.
function R.TabActive() return frame ~= nil and frame:IsShown() and state.mode == "docked" end

-- Blizzard's selected art we dimmed (texture -> true): only those are put back, never one we did not change; nothing of
-- theirs is touched in combat (put right after it, PLAYER_REGEN_ENABLED) or with the module off (review 2026-10-11).
local dimmed = setmetatable({}, { __mode = "k" })
local regenWatch = CreateFrame("Frame")
regenWatch:SetScript("OnEvent", function(self) self:UnregisterAllEvents() Guard(R.PaintTab)() end)
function R.PaintBlizzardTabs(on)
	if InCombatLockdown and InCombatLockdown() then
		regenWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	if on and P.On() then
		for _, t in ipairs(BlizzardTabs()) do
			local selected = t.SelectedTexture
			if type(selected) == "table" and selected.SetAlpha and not dimmed[selected] then
				if pcall(selected.SetAlpha, selected, 0) then dimmed[selected] = true end
			end
		end
	else
		for selected in pairs(dimmed) do
			pcall(selected.SetAlpha, selected, 1)
			dimmed[selected] = nil
		end
	end
	return true
end
function R.Dimmed() local n = 0 for _ in pairs(dimmed) do n = n + 1 end return n end

function R.PaintTab()
	local on = R.TabActive()
	R.PaintBlizzardTabs(on)
	if not tab then return end
	if tab.SetChecked then pcall(tab.SetChecked, tab, on) end
	if tab.SelectedTexture then tab.SelectedTexture:SetShown(on) end
	if tab.TabGlowAnimation and tab.TabGlowAnimation.Stop then pcall(tab.TabGlowAnimation.Stop, tab.TabGlowAnimation) end
	if tab.TabGlow then tab.TabGlow:SetAlpha(0) end
	R.PaintTabHover()
	-- Unlearned's list over Blizzard's steps aside while our docked window shows (Unlearned.lua U.Wanted).
	local U = ns.ProfessionUnlearned
	if U and U.Update then Guard(U.Update)() end
end

-- The hover art: the template draws it in the HIGHLIGHT layer; ours is moved to OVERLAY (BuildTab) and shown only
-- while the pointer is on the tab, so nothing can leave it lit (report 2026-10-11).
function R.PaintTabHover(over)
	local hover = tab and tab.HighlightTexture
	if not hover then return end
	if over == nil then over = tab:IsShown() and Plain(tab:IsMouseOver(), "boolean") == true end
	hover:SetShown(over and not R.TabActive())
end

local function SideTabTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Recipes", 1, 1, 1)
	local N = P.COLOR.NORMAL
	GameTooltip:AddLine("What you can learn, where, and what pays", N[1], N[2], N[3], true)
	local G = P.COLOR.GREEN
	GameTooltip:AddLine((frame and frame:IsShown()) and "Click: close" or "Click: open", G[1], G[2], G[3])
	GameTooltip:Show()
end

-- The template's state art as ours wants it: not selected, no glow, the hover art out of the HIGHLIGHT layer (shown by
-- OnEnter, hidden by OnLeave / OnHide / a click that opens: R.PaintTabHover).
function R.PrepTabArt(t)
	if t.SetChecked then pcall(t.SetChecked, t, false) end -- checked only while our content shows (R.PaintTab)
	if t.SelectedTexture then t.SelectedTexture:Hide() end
	if t.TabGlow then t.TabGlow:SetAlpha(0) end
	if t.HighlightTexture and t.HighlightTexture.SetDrawLayer then
		t.HighlightTexture:SetDrawLayer("OVERLAY", 1)
		t.HighlightTexture:Hide()
	end
end

local function BuildTab()
	if tab then return tab end
	local ok, t = pcall(CreateFrame, "Frame", "SpookieUIRecipesTab", UIParent, "LargeSideTabButtonTemplate")
	if not ok or type(t) ~= "table" then return nil end
	tab = t
	t:EnableMouse(true)
	if t.Icon then
		t.Icon:SetTexture(TAB_ICON)
		if t.SetFillToInterior then pcall(t.SetFillToInterior, t, true, 50) end
		t.Icon:ClearAllPoints()
		t.Icon:SetPoint("CENTER", -4, 0)
	end
	R.PrepTabArt(t)
	t:SetScript("OnEnter", Guard(function(self) R.PaintTabHover(true) SideTabTooltip(self) end))
	t:SetScript("OnLeave", function(self)
		R.PaintTabHover(false)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
	end)
	t:HookScript("OnShow", Guard(function() R.PaintTab() end))
	t:HookScript("OnHide", Guard(function() R.PaintTabHover(false) end))
	t:HookScript("OnMouseUp", Guard(function(self, button, upInside)
		if button ~= "LeftButton" or upInside == false then return end
		if t.Icon then t.Icon:ClearAllPoints() t.Icon:SetPoint("CENTER", -4, 0) end
		R.ToggleDocked()
		if GameTooltip:IsOwned(self) then SideTabTooltip(self) end
	end))
	t:Hide()
	return t
end

-- Level up: opens the profession planner (/spookie plan), the same art as the Recipes tab.
-- the green up arrows of Blizzard's XP perk (the user 2026-12-02: "..."), when this client has the file
-- (GetFileIDFromPath answers nil for a file it does not have: checked in the game, not assumed); else the planner's book
local PLAN_ICONS = { "Interface\\Icons\\Achievement_GuildPerk_FastTrack_Rank2", "Interface\\Icons\\Achievement_GuildPerk_FastTrack" }
local function PlanIcon()
	for _, path in ipairs(PLAN_ICONS) do
		local id = GetFileIDFromPath and GetFileIDFromPath(path)
		if Plain(id, "number") then return path end
	end
	return "Interface\\Icons\\INV_Misc_Book_09"
end
local function BuildPlanTab()
	if planTab then return planTab end
	local ok, t = pcall(CreateFrame, "Frame", "SpookieUIPlannerTab", UIParent, "LargeSideTabButtonTemplate")
	if not ok or type(t) ~= "table" then return nil end
	planTab = t
	t:EnableMouse(true)
	if t.Icon then
		t.Icon:SetTexture(PlanIcon())
		if t.SetFillToInterior then pcall(t.SetFillToInterior, t, true, 50) end
		t.Icon:ClearAllPoints()
		t.Icon:SetPoint("CENTER", -4, 0)
	end
	R.PrepTabArt(t)
	t:SetScript("OnEnter", Guard(function(self)
		if self.HighlightTexture then self.HighlightTexture:Show() end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Level up", 1, 1, 1)
		local N = P.COLOR.NORMAL
		GameTooltip:AddLine("The cheapest or fastest way to a skill", N[1], N[2], N[3], true)
		local G = P.COLOR.GREEN
		GameTooltip:AddLine("Click: open", G[1], G[2], G[3])
		GameTooltip:Show()
	end))
	t:SetScript("OnLeave", function(self)
		if self.HighlightTexture then self.HighlightTexture:Hide() end
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
	end)
	t:HookScript("OnMouseUp", Guard(function(_, button, upInside)
		if button ~= "LeftButton" or upInside == false then return end
		if t.Icon then t.Icon:ClearAllPoints() t.Icon:SetPoint("CENTER", -4, 0) end
		if ns.Planner and ns.Planner.Toggle then ns.Planner.Toggle() end
	end))
	t:Hide()
	return t
end

function R.UpdateTab()
	local pf = _G.ProfessionsFrame
	local show = Wanted() and type(pf) == "table" and pf:IsShown()
	if show then
		BuildTab()
		if ns.Planner then BuildPlanTab() end
		if tab then
			R.PlaceTab()
			tab:Show()
			if planTab then planTab:Show() end
		end
	else
		if tab then tab:Hide() end
		if planTab then planTab:Hide() end
	end
end

--------------------------------------------------------------------------------
-- Open, close
--------------------------------------------------------------------------------

-- Docked: placed ONCE, on Blizzard's window's top left as a UIParent point, at our own fixed size; nothing re-anchors
-- or resizes it while it stays open, whatever Blizzard's window does (gathering lines shrink it; SetTab re-places it).
local function Dock()
	local pf = _G.ProfessionsFrame
	local left, top = Plain(pf:GetLeft(), "number"), Plain(pf:GetTop(), "number")
	frame:ClearAllPoints()
	if left and top then
		local k = (Plain(pf:GetEffectiveScale(), "number") or 1) / (Plain(UIParent:GetEffectiveScale(), "number") or 1)
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.floor(left * k + 0.5), math.floor(top * k + 0.5))
	else
		frame:SetPoint("TOPLEFT", pf, "TOPLEFT", 0, 0) -- no rectangle yet (never in the game: it is shown)
	end
	frame:SetSize(W, H)
	local strata = Plain(pf:GetFrameStrata(), "string")
	if strata then frame:SetFrameStrata(strata) end
	frame:SetFrameLevel(math.min((Plain(pf:GetFrameLevel(), "number") or 1) + 20, 8900))
	R.dockedAt = { frame:GetPoint(1) }
end

local function PlaceAlone()
	frame:SetSize(W, H)
	if ns.PanelSlots.Place(frame) then return end -- in its panel slot (never dragged)
	frame:ClearAllPoints()
	local db = DB()
	local point = db and db.recipesPoint
	if type(point) == "table" and ns.ValidPlace and ns.ValidPlace(point) and type(point[1]) == "string" then
		frame:SetPoint(point[1], UIParent, point[2] or point[1], point[3] or 0, point[4] or 0)
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	frame:SetSize(W, H)
end

-- The tab a window opens on: Blizzard's profession when docked, else the last one shown this session, else the last
-- one shown before (a line you have, or the crates), else the last profession read, else your first. Only a line the
-- data knows and that has a tab (report 2026-10-11: the window opened on a line it could not show - no tab chosen,
-- "Pick a profession." - while Leatherworking was right there): Blizzard's window can report a line we have no data
-- for (P.OpenLine returns any id it is given, a 0 included).
local function Openable(view)
	if view == "crates" then return P.CratesOn() end
	return P.WindowOn() and IsLine(view) and P.LineInfo(view) ~= nil and P.MyProfession(view) ~= nil
end
local function OpeningView(docked)
	if docked then
		local line = P.OpenLine()
		if Openable(line) then return line end
	end
	if Openable(state.lastView) then return state.lastView end
	local db = DB()
	local last = db and db.recipesTab
	if Openable(last) then return last end
	local line = P.LastLine()
	if Openable(line) then return line end
	for _, prof in ipairs(P.MyProfessions()) do
		if Openable(prof.line) then return prof.line end
	end
	if P.CratesOn() or not P.WindowOn() then return "crates" end
	return nil -- the profession tabs alone and no profession: nothing to open
end

-- (0.99.525, report 20261215-000044: "...") Closed and opened again within BACK_FOR seconds: the same
-- tab - a profession you do not have too - with its search and its scroll; the chosen recipe is kept per tab anyway.
-- Not when Blizzard's window has another profession open by then: that one was asked for.
local BACK_FOR = 600
function R.Leave()
	if not (frame and state.view) then return end
	state.left = { at = GetTime(), view = state.view, search = state.search, line = P.OpenLine() or state.leftLine,
		scroll = Plain(frame.list.scroll:GetVerticalScroll(), "number") or 0 }
end
local function Back(docked)
	local left = state.left
	if not left or GetTime() - left.at > BACK_FOR then return nil end
	if docked and left.line and P.OpenLine() and P.OpenLine() ~= left.line then return nil end
	if left.view == "crates" then return P.CratesOn() and left or nil end
	return P.WindowOn() and IsLine(left.view) and P.LineInfo(left.view) ~= nil and left or nil
end
local NO_VIEW = "Recipes: learn a profession at a trainer to see its recipes here."
R.OpeningView = OpeningView

-- again: opened by its tab or key, so it may go back to where it was; a certain recipe asked for goes there.
local function Show(mode, view, animate, again)
	local back = again and Back(mode == "docked") or nil
	if back then view = back.view end
	state.mode = mode
	state.leftLine = P.OpenLine() -- (Blizzard's window may be gone before ours hides)
	if mode == "docked" then Dock() else PlaceAlone() end
	if IsLine(view) and not P.MyProfession(view) then state.extra = view end
	state.view = view
	state.lastView = view
	state.search = back and back.search or ""
	if (Plain(frame.search:GetText(), "string") or "") ~= state.search then frame.search:SetText(state.search) end
	Motion.Stop(frame.content, "swap")
	ContentX(0)
	frame.content:SetAlpha(1)
	PaintTabs()
	PaintCard()
	PaintPortrait(false)
	frame:Show()
	Layer()
	R.Redraw("replace")
	if back then L.SetScroll(frame.list, back.scroll) end
	-- (0.99.525, report 20261215-000023: the profit card of Blizzard's form stood on our recipe's NPC. The card hides
	-- under a window of ours it knows - this one is made on its first opening, after the card last looked.)
	if ns.ProfessionProfit and ns.ProfessionProfit.Update then ns.ProfessionProfit.Update() end
	R.PaintTab()
	if animate and not Calm() then
		frame:SetAlpha(0)
		Motion.Run(frame, "open", OPEN_IN, 0, function(p) frame:SetAlpha(p) end)
	else
		Motion.Stop(frame, "open")
		frame:SetAlpha(1)
	end
end

-- Over Blizzard's window; animate: from the side tab (200 ms), else at once.
function R.OpenDocked(animate)
	local pf = _G.ProfessionsFrame
	if not (Wanted() and pf and pf:IsShown()) then return false end
	local view = OpeningView(true)
	if view == nil then ns.Print(NO_VIEW) return false end
	if not Build() then return false end
	Show("docked", view, animate, true)
	R.RaiseTab()
	return true
end

-- Closes; remember: the player closed it (the tab or the X), so it stays closed next time (D4).
function R.Close(remember, how)
	if not (frame and frame:IsShown()) then return end
	if remember then
		local db = DB()
		if db and state.mode == "docked" then db.recipesOpen = false end
	end
	local pf = _G.ProfessionsFrame
	if how == "tab" and state.mode == "docked" and pf and not Calm() then
		Motion.Run(frame, "open", CLOSE_OUT, 0, function(p) frame:SetAlpha(1 - p) end, function()
			frame:Hide()
			frame:SetAlpha(1)
			R.PaintTab()
		end, EaseIn)
	else
		Motion.Stop(frame, "open")
		frame:Hide()
		frame:SetAlpha(1)
	end
	R.PaintTab()
end

function R.ToggleDocked()
	if frame and frame:IsShown() and state.mode == "docked" then
		R.Close(true, "tab")
	else
		local db = DB()
		if db then db.recipesOpen = true end
		R.OpenDocked(true)
	end
end

-- The key binding: over Blizzard's window when it is open, else alone.
function R.ToggleAlone()
	if not Wanted() then ns.Print("The Recipes window is off (options: Professions).") return end
	local pf = _G.ProfessionsFrame
	if pf and pf:IsShown() then R.ToggleDocked() return end
	if frame and frame:IsShown() then R.Close(false) return end
	local view = OpeningView(false)
	if view == nil then ns.Print(NO_VIEW) return end
	if not Build() then return end
	Show("alone", view, false, true)
end

--------------------------------------------------------------------------------
-- Hooks on Blizzard's window (HookScript and EventRegistry only; no method hook, build 70291)
--------------------------------------------------------------------------------

-- ProfessionsFrame is toplevel: any click on it raises it and its children, our docked window and side tab are put
-- above it again one frame later (review 2026-10-11), only while it shows and our tab is on it (plan 2026-10-12 Task 28:
-- not for the profit line or the create row alone, which put nothing over it).
local clickWatch = CreateFrame("Frame")
clickWatch:SetScript("OnEvent", function() C_Timer.After(0, Guard(R.RaiseTab)) end)
local function WatchClicks(on)
	clickWatch:UnregisterAllEvents()
	if on and (not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("GLOBAL_MOUSE_DOWN")) then
		clickWatch:RegisterEvent("GLOBAL_MOUSE_DOWN")
	end
end

local function OnBlizzardShow()
	WatchClicks(Wanted())
	P.TradeEvents(P.On())
	R.UpdateTab()
	R.PaintTab() -- Blizzard's window opens on its own content: ours only from its side tab (2026-10-09)
	C_Timer.After(0, Guard(R.PaintTab)) -- again after Blizzard's own tab refresh in its OnShow / OnEvent
end

local function OnBlizzardHide()
	WatchClicks(false)
	P.TradeEvents(false)
	if tab then tab:Hide() end
	if planTab then planTab:Hide() end
	if frame and frame:IsShown() and state.mode == "docked" then
		Motion.Stop(frame, "open")
		frame:Hide()
		frame:SetAlpha(1)
	end
end

-- Blizzard's window shows another profession while ours is docked (from the spellbook, a key: a click on one of its
-- side tabs closes ours first, R.Hook): ours follows - its frame stays where it is.
local function OnProfession()
	if not (frame and frame:IsShown() and state.mode == "docked") then return end
	local line = P.OpenLine()
	if line and line ~= state.view and P.MyProfession(line) then R.SetView(line, true) end
end

local hooked -- the Blizzard window hooked (once per frame)
function R.Hook()
	local pf = _G.ProfessionsFrame
	if type(pf) ~= "table" or hooked == pf then return end
	hooked = pf
	pf:HookScript("OnShow", Guard(OnBlizzardShow))
	pf:HookScript("OnHide", Guard(OnBlizzardHide))
	pf:HookScript("OnMouseDown", Guard(R.RaiseTab))
	-- One of Blizzard's side tabs clicked (its own release ran first and checked it): that tab is the active one now,
	-- so ours closes (report 2026-10-11: two tabs looked active). HookScript only; nothing of theirs is called.
	for _, t in ipairs(BlizzardTabs()) do
		if t.HookScript then
			t:HookScript("OnMouseUp", Guard(function(_, button, upInside)
				if button ~= "LeftButton" or upInside == false then return end
				if R.TabActive() then R.Close(false) end
				R.PaintTab()
			end))
		end
	end
	-- Rulebook "hooksecurefunc on a Blizzard manager frame broke its own event handler (build 70291)": no hook on
	-- RefreshRightTabs. Its callers: OnShow (OnBlizzardShow -> UpdateTab places the tab), OnEvent on TRADE_SKILL_SHOW
	-- and SKILL_LINES_CHANGED (this OnEvent script runs right after Blizzard's), and the
	-- Professions.ShowSelectedCraftingPage callback (below, one frame later: callback order is not fixed).
	pf:HookScript("OnEvent", function(_, event)
		if event == "TRADE_SKILL_SHOW" or event == "SKILL_LINES_CHANGED" then Guard(R.PlaceTab)() end
	end)
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("Professions.ShowSelectedCraftingPage", function()
			C_Timer.After(0, Guard(function() R.PlaceTab() R.PaintTab() end))
		end, R)
		-- Another of Blizzard's tabs chosen (Specializations ...) shows that, so ours closes. Never a re-dock: Blizzard
		-- sets its width on every SetTab (the gathering lines' narrower page), and ours stays where it opened.
		EventRegistry:RegisterCallback("ProfessionsFrame.TabSet", function(_, _, tabID) Guard(function()
			if frame and frame:IsShown() and state.mode == "docked" then
				local recipesTab = Plain(pf.recipesTabID, "number")
				if type(tabID) == "number" and recipesTab and tabID ~= recipesTab then R.Close(false) end
			end
			R.PlaceTab()
		end)() end, R)
		EventRegistry:RegisterCallback("Professions.ProfessionSelected", function() Guard(OnProfession)() end, R)
	end
	if Profit.Hook then Profit.Hook() end
	if CR.Hook then CR.Hook() end
	if pf:IsShown() then OnBlizzardShow() end
end

local function Shown() return frame and frame:IsShown() end

P.Listen("learned", function(line)
	if not Shown() then return end
	if state.mode == "docked" and line and line ~= state.view and P.MyProfession(line) then R.SetView(line, true) return end
	if line == state.view then R.Redraw("refresh") end
end)
P.Listen("trainerSeen", function() if Shown() then R.Redraw("refresh") end end)
P.Listen("prices", function() if Shown() then R.Redraw("refresh") end end)
P.Listen("favorPrices", function() C.Forget() if Shown() and state.view == "crates" then R.Redraw("refresh") end end)
P.Listen("refresh", function()
	if not Wanted() then
		if Shown() then frame:Hide() end
		if tab then tab:Hide() end
		if planTab then planTab:Hide() end
		P.TradeEvents(false)
		WatchClicks(false)
	else
		R.UpdateTab()
		local pf = _G.ProfessionsFrame
		P.TradeEvents(pf and pf:IsShown() and P.On() or false)
		WatchClicks(pf and pf:IsShown() and true or false)
		if Shown() then
			-- A tab switched off while it shows (the profession tabs or the crates): the window moves to one that is on.
			if not Openable(state.view) and not (state.extra and state.view == state.extra and P.WindowOn()) then
				state.extra = nil
				local view = OpeningView(state.mode == "docked")
				if view == nil then R.Close(false) else R.SetView(view, false) end
			end
			if Shown() then
				PaintTabs()
				R.Redraw("refresh")
			end
		end
	end
end)

-- What the window shows changes with the bags (reagent counts, crates), the currency, the standing, combat (Fill
-- crate greys), an item that loaded (a name, an arrow): one redraw a moment later, only while it shows.
-- Registered only while the window shows (plan 2026-10-12 Task 28: nothing while it is closed or off); item info only
-- while the window waits for an item (RecipesDetail.lua D.Wait).
local LaterRedraw = ns.Debounce(0.25, Guard(function() if Shown() then R.Redraw("refresh") end end))
local liveEvents = CreateFrame("Frame")
-- (the Auction House opening or closing: the crates tab's Buy comes and goes, Crates.lua)
local LIVE_EVENTS = { "CURRENCY_DISPLAY_UPDATE", "UPDATE_FACTION", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }
local function Valid(event) return not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) end
function R.LiveEvents(on) -- the window's OnShow (true) and OnHide (false)
	liveEvents:UnregisterAllEvents()
	if not on then return end
	for _, event in ipairs(LIVE_EVENTS) do
		if Valid(event) then liveEvents:RegisterEvent(event) end
	end
	if D.Waiting(true) and Valid("GET_ITEM_INFO_RECEIVED") then liveEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
end
D.onWait = function()
	if Shown() and not liveEvents:IsEventRegistered("GET_ITEM_INFO_RECEIVED") and Valid("GET_ITEM_INFO_RECEIVED") then
		liveEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	end
end
liveEvents:SetScript("OnEvent", function(_, event, arg1)
	if event == "GET_ITEM_INFO_RECEIVED" then
		-- Only an item the window drew while it was missing, once (RecipesDetail.lua D.Wait).
		if D.Answered(Plain(arg1, "number")) and Shown() then S.ForgetGear() LaterRedraw() end
		if not D.Waiting() then liveEvents:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
		return
	end
	if not Shown() then return end
	if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
		if state.view == "crates" then R.Redraw("refresh") end -- Fill crate greys / comes back at once
		return
	end
	if (event == "CURRENCY_DISPLAY_UPDATE" or event == "UPDATE_FACTION" or event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED")
		and state.view ~= "crates" then return end
	LaterRedraw()
end)
if ns.Bags and ns.Bags.OnDelayed then ns.Bags.OnDelayed(function() if Shown() then LaterRedraw() end end) end

-- A recipe shown in the window (For me's crafted rows): over Blizzard's window when it is open, else alone; the
-- recipe's line (a temporary tab when you do not have it), its group unfolded, its row selected and in view.
function R.OpenRecipe(spell)
	local recipe = type(spell) == "number" and P.Recipe(spell)
	if not recipe then return false end
	if not P.WindowOn() then ns.Print("The Recipes window is off (options: Professions).") return false end
	if not Build() then return false end
	local pf = _G.ProfessionsFrame
	local docked = Wanted() and pf and pf:IsShown()
	if not (frame:IsShown() and state.view == recipe.line) then
		Show(docked and "docked" or "alone", recipe.line, false)
		if docked then R.RaiseTab() end
	end
	local key = "r:" .. recipe.spell
	if not frame.list.byKey[key] then
		-- Unfold its group (every group of the line), and show every gear and source kind.
		state.folded[recipe.line] = {}
		for _, g in ipairs({ "now", "higher", "na", "unknown", "known" }) do state.folded[recipe.line][g] = false end
		for _, rank in ipairs(P.Ranks(recipe.line)) do state.folded[recipe.line]["rank:" .. rank.name] = false end
		R.Redraw("replace")
	end
	R.PaintTab()
	local element = frame.list.byKey[key]
	if not element then return false end
	SelectElement(element, false)
	L.ScrollTo(frame.list, key)
	return true
end

-- For the self-test and the harness.
function R.Frame() return frame end
function R.Tab() return tab end
function R.List() return frame and frame.list end
function R.Detail() return frame and frame.detail end
function R.Model() return frame and frame.model end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", Guard(R.Hook))
end
