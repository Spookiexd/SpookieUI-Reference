-- Professions > Unlearned in Blizzard's recipe list (reports 2026-10-11 and 2026-10-12, screenshot 033932: "I want to
-- see all Leather Boots, the ones I have yet to learn above the ones I know"; rebuilt 0.90.15 after reports
-- 20261013-183825 / 183838: "it should not switch to another list - the ones I have not learned should grow in the same
-- direction as the others, highest rank at the top; the category bars and the reagents should look the same").
-- Forever's Blizzard list never shows a recipe you do not know, whatever its unlearned filter says (CreateRow.lua
-- CR.ApplyUnlearned: tried once per session, "Blizzard's own false" in game), so while our Filter's Unlearned is ticked
-- a list of ours lies over Blizzard's ScrollBox - built from Blizzard's own pieces, so it is Blizzard's list by
-- construction:
--   * our WowScrollBoxList + MinimalScrollBar, a tree list view with Blizzard's indent, padding and row heights
--     (ProfessionsRecipeListMixin:OnLoad), rows made from Blizzard's templates ProfessionsRecipeListCategoryTemplate
--     (the gold bar with its fold button) and ProfessionsRecipeListRecipeTemplate (difficulty arrows, "[n]" you can
--     make), initialised by Blizzard's own mixin Init (again once the box has its width: U.Reinit). A recipe not learned
--     yet is a row with recipeInfo.learned false, marked quietly (0.91.1, report 20261013-200125): Blizzard's small
--     lock where the skill-up arrows stand and its name in Blizzard's grey warmed toward red (NotLearned); a category
--     with nothing you know gets the disabled title colour (ProfessionsRecipeListCategoryMixin:Init).
--   * every recipe of the open profession in Blizzard's categories (uiOrder, then name; a recipe the client gives no
--     category goes by the kind of item it makes, else "Other recipes" at the end), the ones you lack merged with the
--     ones you know by Blizzard's own order (SortCategoryData in effect: the skill a recipe turns grey at, highest
--     first, then item level, then the name): highest rank at the top. Searching, parent categories head their
--     children, as Blizzard's search does (Provider). The tree is kept between ticks (KeptTree).
--   * the ones you lack come from our recipe data (Data/Professions*.lua through S.Groups: the sources, the filters),
--     drawn with the client's recipe info when it has one (GetRecipeInfo answers for them since 2026-10-13); the ones
--     you know are Blizzard's filtered list (its search and filters applied: GetFilteredRecipeIDs).
--   * a click on a recipe you know selects it in Blizzard's own list (RecipeList:SelectRecipe, 0.91.8); on one you lack
--     a schematic form of ours made from Blizzard's own template (SchematicFormCraftingTemplate, Init with the recipe)
--     over Blizzard's form: the source NPC's model and name in its empty lower part (0.91.9, reports 20261014-060434 /
--     -060450) and a strip where Create would be with Guide me on Create's place. If that template
--     refuses (in game 0.91.0 it did; the reason goes to /spookie profprobe), Blizzard's form copied from its own pieces
--     stands there (PaintBlizzardForm: output, Reagents:, slots, "Learned from:").
--   * Blizzard's search box filters both; Have Materials hides the ones you lack, Has skill up keeps the ones that
--     still give points, an unticked slot hides that slot's gear. Tooltips: the item, and where to learn it.
--   * Why a list of ours and not rows in Blizzard's: its rows come from Professions.GenerateCraftingDataProvider over
--     C_TradeSkillUI.GetFilteredRecipeIDs; adding nodes to its ScrollBox data provider writes Blizzard's shared tables
--     from addon code (rulebook "Never write into Blizzard's shared tables or frames"), and a click on such a row runs
--     its SelectRecipe -> CraftingPage / SchematicForm Init with a recipe the client does not list, under our taint.
--     Ours touches nothing of Blizzard's: children of UIParent anchored to its ScrollBox / form, one strata above the
--     window (0.90.14: on its own level ours stayed under its rows). They step aside while our docked Recipes window
--     shows. Blizzard's list, its search box (only its text is read), its selection and its form stay as they are.
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local D = ns.RecipesDetail
local CR = ns.ProfessionCreate
local Guard = ns.Guard("professions unlearned")
local Plain, Call = P.Plain, P.Call

local U = {}
ns.ProfessionUnlearned = U

local LEVEL_GAP = 10 -- over the highest of Blizzard's frames under ours
local MAX_LEVEL = 9000
local OTHER = "Other recipes" -- recipes whose category is not known
local OTHER_ID = -2 -- its category id (never a client one)
local CREATE_ROW = 34 -- the row under Blizzard's form with Create All / Create, covered by the detail's strip
-- Blizzard's relative difficulties (Enum.TradeskillRelativeDifficulty: Optimal 0, Medium 1, Easy 2, Trivial 3).

local recipeList -- Blizzard's CraftingPage.RecipeList (read only)
local panel -- ours over Blizzard's ScrollBox: panel.box (our ScrollBox), panel.bar, panel.view
local detail -- ours over Blizzard's form
local state = { folded = {}, search = "", line = nil, selected = nil, place = 1 }
U.state = state

local function UI() return C_TradeSkillUI or {} end
local function Flag(fn) return fn and Plain(Call(fn), "boolean") == true or false end

--------------------------------------------------------------------------------
-- What it lists (pure enough for the harness)
--------------------------------------------------------------------------------

-- The NPC a recipe not learned yet comes from (its first place: the trainer, the vendor, the mob that drops it), for the
-- detail's model; nil for a place with no one NPC and for the other side's (they will not serve you).
function U.SourceNpc(row)
	local o = row and row.option
	if o and o.npc and not o.other then return o.npc end
	return nil
end

-- A category from the client: { categoryID, name, uiOrder, parentCategoryID }, or nil (cache: one read per category per
-- redraw).
local function Category(id, cache)
	if not id then return nil end
	if cache[id] == nil then
		local info = Call(UI().GetCategoryInfo, id)
		local name = type(info) == "table" and Plain(info.name, "string")
		cache[id] = name and { categoryID = id, name = name, uiOrder = Plain(info.uiOrder, "number") or 0,
			parentCategoryID = Plain(info.parentCategoryID, "number") } or false
	end
	return cache[id] or nil
end

-- The kind of item a recipe makes: "class:subclass:slot", or nil.
local function Shape(item)
	if not (item and C_Item and C_Item.GetItemInfoInstant) then return nil end
	local _, _, _, equipLoc, _, classID, subclassID = Call(C_Item.GetItemInfoInstant, item)
	classID = Plain(classID, "number")
	if not classID then return nil end
	return ("%d:%d:%s"):format(classID, Plain(subclassID, "number") or -1, Plain(equipLoc, "string") or "")
end
U.Shape = Shape

-- The recipes the client lists as yours: every one (for the categories of the kinds of item) and, in Blizzard's order,
-- the ones its filters and search leave (GetFilteredRecipeIDs; GetAllRecipeIDs when there is none).
local function ClientRecipes()
	local ui = UI()
	local all, known = {}, {}
	local ids = Call(ui.GetAllRecipeIDs)
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		id = Plain(id, "number")
		local info = id and Call(ui.GetRecipeInfo, id)
		-- The ones the client says are not learned are left to our data (their sources, the filters).
		if type(info) == "table" and Plain(info.learned, "boolean") ~= false then
			all[#all + 1] = { id = id, info = info }
			known[id] = all[#all]
		end
	end
	local filtered = Call(ui.GetFilteredRecipeIDs)
	if type(filtered) ~= "table" then return all, all, known end
	local shown = {}
	for _, id in ipairs(filtered) do
		id = Plain(id, "number")
		if id and known[id] then shown[#shown + 1] = known[id] end
	end
	return all, shown, known
end

-- Blizzard's filters as they read for a recipe not learned yet: Have Materials hides it (nothing to make), Has skill
-- up keeps the ones that still give points at your skill, an unticked slot hides that slot's gear.
local function FilterFor(skill)
	local ui = UI()
	local f = { makeable = Flag(ui.GetOnlyShowMakeableRecipes), skillUp = Flag(ui.GetOnlyShowSkillUpRecipes), slots = nil }
	if Flag(ui.AreAnyInventorySlotsFiltered) and ui.IsInventorySlotFiltered and ui.GetFilterableInventorySlotName then
		f.slots = {}
		local count = Plain(Call(ui.GetAllFilterableInventorySlotsCount), "number") or 0
		for i = 1, count do
			if Plain(Call(ui.IsInventorySlotFiltered, i), "boolean") == true then
				local name = Plain(Call(ui.GetFilterableInventorySlotName, i), "string")
				if name then f.slots[name] = true end
			end
		end
	end
	f.skill = skill
	return f
end

local function Passes(recipe, f)
	if f.makeable then return false end
	if f.skillUp and (recipe.grey or 0) <= f.skill then return false end
	if f.slots and recipe.item and C_Item and C_Item.GetItemInfoInstant then
		local equipLoc = Plain(select(4, Call(C_Item.GetItemInfoInstant, recipe.item)), "string")
		local slot = equipLoc and equipLoc ~= "" and Plain(_G[equipLoc], "string")
		if slot and f.slots[slot] then return false end
	end
	return true
end

-- The icon of a recipe: the client's, else its item's, else its spell's.
local function Icon(recipe, info)
	local icon = info and Plain(info.icon, "number")
	if icon then return icon end
	if recipe and recipe.item and D and D.ItemIcon then return D.ItemIcon(recipe.item) end
	local spell = recipe and recipe.spell
	return (spell and C_Spell and Plain(Call(C_Spell.GetSpellTexture, spell), "number")) or 134400
end

-- The recipe info a row of Blizzard's template draws a recipe not learned yet with: the client's fields when it has
-- the recipe (copied: nothing of the client's is changed), our data's otherwise; learned false (its disabled colour),
-- no skill-up arrows (nothing to make yet).
local function UnlearnedInfo(r, client)
	local recipe = r.recipe
	local c = type(client) == "table" and client or {}
	return {
		recipeID = recipe.spell, name = Plain(c.name, "string") or r.name, learned = false, icon = Icon(recipe, c),
		categoryID = Plain(c.categoryID, "number"), maxTrivialLevel = Plain(c.maxTrivialLevel, "number") or recipe.grey,
		relativeDifficulty = Plain(c.relativeDifficulty, "number"), canSkillUp = false, numSkillUps = 0, disabled = false,
		numAvailable = 0, favorite = false,
		-- Blizzard's form Init passes recipeInfo.isRecraft on to C_TradeSkillUI.GetRecipeSchematic(recipeID, isRecraft),
		-- which takes a boolean: nil there was "bad argument #2" (/spookie profprobe, 0.91.3) and the form refused.
		isRecraft = false,
	}
end

-- Blizzard's order of the recipes in a category (Blizzard_Professions.lua SortCategoryData). It compares
-- recipeInfo.difficulty first, a field TradeSkillRecipeInfo does not have (nil on both sides: equal), so in effect: the
-- skill it turns grey at (maxTrivialLevel, highest first), then the item level (highest first), then the name
-- (strcmputf8i: case-insensitive). A recipe you lack sorts by the same rule (its grey skill from our data when the
-- client gives none), so the highest rank sits at the top whether you know it or not (review 0.90.15). Each entry's
-- sort numbers are worked out once (Order).
-- 0.91.6: first the skill the recipe needs, highest first - the number our rows show between the lock and the name
-- (report 20261014-050554: "...": White Leather Jerkin, needing 60, stood above the 80s
-- because it turns grey later). Then Blizzard's keys as above. A recipe you know uses the same number from our data.
-- A recipe you know needs your skill at most, whatever our data says (reports 20261014-084917 / -084931: at 97 you know
-- Toughened Leather Armor and Dark Leather Cloak, our classic trainer data says 120 and 110 - Forever's own skill rows
-- carry no requirement - and they stood among the recipes you cannot learn yet).
local function Order(e)
	local info, recipe = e.recipeInfo, e.recipe
	e.need = recipe and S.Required(recipe) or 0
	if e.learned and (e.skill or 0) > 0 and e.need > e.skill then e.need = e.skill end
	e.trivial = Plain(info.maxTrivialLevel, "number") or (recipe and recipe.grey) or 0
	e.itemLevel = Plain(info.itemLevel, "number") or 0
	e.name = Plain(info.name, "string") or ""
	e.lower = e.name:lower()
end
U.Order = Order
local function Before(a, b)
	if a.need ~= b.need then return a.need > b.need end
	if a.trivial ~= b.trivial then return a.trivial > b.trivial end
	if a.itemLevel ~= b.itemLevel then return a.itemLevel > b.itemLevel end
	return a.lower < b.lower
end
U.Before = Before

-- The tree for a skill line: { { info = categoryInfo, key, entries = { entry, ... } }, ... } in Blizzard's order, the
-- number of recipes not learned yet listed and the number you know listed. An entry: { key ("u:<spell>" / "r:<id>"),
-- learned, recipeInfo (what Blizzard's row draws), recipe (our data, nil for one we lack data for), row (S.Groups' row
-- of one you lack: its sources), skill }.
function U.Tree(line)
	local out = {}
	if not line then return out, 0, 0 end
	local prof = P.MyProfession(line)
	local skill = prof and prof.skill or 0
	local cache, groups, shapes = {}, {}, {}
	local function Group(c)
		local key = c and ("c" .. c.categoryID) or "other"
		local g = groups[key]
		if not g then
			g = { key = key, info = c and { categoryID = c.categoryID, name = c.name, uiOrder = c.uiOrder, parentCategoryID = c.parentCategoryID }
				or { categoryID = OTHER_ID, name = OTHER, uiOrder = math.huge }, entries = {}, learned = 0, other = c == nil }
			groups[key] = g
			out[#out + 1] = g
		end
		return g
	end
	local all, shown, known = ClientRecipes()
	-- The kinds of item each category makes, from every recipe you know (a filter must not move what you lack).
	for _, r in ipairs(all) do
		local c = Category(Plain(r.info.categoryID, "number"), cache)
		local recipe = P.Recipe(r.id)
		local shape = c and recipe and Shape(recipe.item)
		if shape and not shapes[shape] then shapes[shape] = c end
	end
	local learnedCount = 0
	for _, r in ipairs(shown) do
		local g = Group(Category(Plain(r.info.categoryID, "number"), cache))
		g.entries[#g.entries + 1] = { key = "r:" .. r.id, learned = true, recipeInfo = r.info, recipe = P.Recipe(r.id), spell = r.id, skill = skill }
		g.learned = g.learned + 1
		learnedCount = learnedCount + 1
	end
	local total = 0
	local filter = FilterFor(skill)
	local ui = UI()
	local rows = S.Groups(line, { skill = skill, cap = prof and prof.cap or 0, mine = prof ~= nil, search = state.search, db = P.DB() })
	for _, sg in ipairs(rows) do
		if sg.key == "known" then
			-- Learned (P.IsLearned) but not in the client's recipe list yet: Forever's list lags a fresh trainer learn
			-- (report 20261128-203838: Heavy Wool Bandage learned, gone from both halves). Shown as learned from our
			-- data until the client lists it.
			for _, row in ipairs(sg.rows) do
				local recipe = row.recipe
				if not known[recipe.spell] and Passes(recipe, filter) then
					local info = UnlearnedInfo(row, Call(ui.GetRecipeInfo, recipe.spell))
					info.learned = true
					local c = Category(info.categoryID, cache)
					if not c then
						local shape = Shape(recipe.item)
						c = shape and shapes[shape] or nil
					end
					local g = Group(c)
					g.entries[#g.entries + 1] = { key = "r:" .. recipe.spell, learned = true, recipeInfo = info, recipe = recipe, spell = recipe.spell, skill = skill }
					g.learned = g.learned + 1
					learnedCount = learnedCount + 1
				end
			end
		else
			for _, row in ipairs(sg.rows) do
				local recipe = row.recipe
				if not known[recipe.spell] and Passes(recipe, filter) then
					local info = UnlearnedInfo(row, Call(ui.GetRecipeInfo, recipe.spell))
					local c = Category(info.categoryID, cache)
					if not c then
						local shape = Shape(recipe.item)
						c = shape and shapes[shape] or nil
					end
					local g = Group(c)
					g.entries[#g.entries + 1] = { key = "u:" .. recipe.spell, learned = false, recipeInfo = info, recipe = recipe, row = row, skill = skill }
					total = total + 1
				end
			end
		end
	end
	-- Blizzard's category order (uiOrder, then name); ours without a category last.
	table.sort(out, function(a, b)
		if a.other ~= b.other then return b.other end
		if a.info.uiOrder ~= b.info.uiOrder then return a.info.uiOrder < b.info.uiOrder end
		return a.info.name < b.info.name
	end)
	for _, g in ipairs(out) do
		-- A category with nothing you know: Blizzard's disabled title colour (categoryInfo.unlearned).
		g.info.unlearned = g.learned == 0 or nil
		for _, e in ipairs(g.entries) do Order(e) end
		table.sort(g.entries, Before)
	end
	return out, total, learnedCount
end

-- The open profession's line when the list has something to show (a crafting line in our data, your own trade skill).
local function OpenLine()
	if P.ForeignTradeSkill() then return nil end
	local line = P.OpenLine()
	local info = line and P.LineInfo(line)
	if not info or info.gathering or #P.Recipes(line) == 0 then return nil end
	return line
end
U.OpenLine = OpenLine

--------------------------------------------------------------------------------
-- Tooltips and links
--------------------------------------------------------------------------------

-- The first place Guide me can take you to (never the other side's NPC), or nil.
function U.GuidePlace(row)
	for _, o in ipairs(row and row.options or {}) do
		if o.guidable and o.npc and not o.other then return o end
	end
	return nil
end

-- Beside the window, not on the form (report 20261014-041647: "..."): its top at the window's top, left
-- of it clear of the side tabs that stand 55 out of the window's right edge (/spookie profprobe: tabs 724-779).
local TIP_GAP = 58
local function Tooltip(owner, e)
	local pf = _G.ProfessionsFrame
	if type(pf) == "table" and pf.IsShown and pf:IsShown() then
		GameTooltip:SetOwner(owner, "ANCHOR_NONE")
		GameTooltip:ClearAllPoints()
		GameTooltip:SetPoint("TOPLEFT", pf, "TOPRIGHT", TIP_GAP, 0)
	else
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	end
	local G, Dis = P.COLOR.GREEN, P.COLOR.DISABLED
	local recipe = e.recipe
	if e.learned then
		if recipe and recipe.item then GameTooltip:SetItemByID(recipe.item) else GameTooltip:SetSpellByID(e.spell) end
		GameTooltip:Show()
		return
	end
	local r = e.row
	if not (r and recipe) then GameTooltip:Hide() return end
	if recipe.item then GameTooltip:SetItemByID(recipe.item) else GameTooltip:SetSpellByID(recipe.spell) end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Not learned yet", Dis[1], Dis[2], Dis[3])
	local N, Wt = P.COLOR.NORMAL, P.COLOR.HIGHLIGHT
	GameTooltip:AddLine("Where to learn it", N[1], N[2], N[3])
	local options = r.options or {}
	if #options == 0 then
		GameTooltip:AddLine("Not known yet: no trainer, pattern, drop or quest is known for it.", Dis[1], Dis[2], Dis[3], true)
	end
	for i = 1, math.min(#options, 3) do
		local o = options[i]
		local c = o.other and Dis or Wt
		GameTooltip:AddLine(S.LongText(o) .. ((o.other and o.npc) and (" (" .. (S.SIDE_NAME[o.npc.side] or "other side") .. ")") or ""), c[1], c[2], c[3], true)
	end
	if #options > 3 then GameTooltip:AddLine(("%d more places: click"):format(#options - 3), Dis[1], Dis[2], Dis[3]) end
	local R = ns.Recipes
	if R and R.RequiresText then
		local text, c = R.RequiresText(P.LineInfo(recipe.line), r.need, e.skill or 0)
		GameTooltip:AddLine(text, c[1], c[2], c[3])
	end
	GameTooltip:AddLine("Click: where to learn it, Guide me", G[1], G[2], G[3])
	local place = U.GuidePlace(r)
	if place then GameTooltip:AddLine("Right-click: Guide me to " .. place.npc.name, G[1], G[2], G[3]) end
	GameTooltip:AddLine("Shift-click: link it", G[1], G[2], G[3])
	GameTooltip:Show()
end
U.Tooltip = Tooltip

local function LinkOf(recipe, spell)
	if recipe and recipe.item and C_Item and C_Item.GetItemInfo then
		local _, link = Call(C_Item.GetItemInfo, recipe.item)
		link = Plain(link, "string")
		if link then return link end
	end
	spell = spell or (recipe and recipe.spell)
	if spell and C_Spell and C_Spell.GetSpellLink then return Plain(Call(C_Spell.GetSpellLink, spell), "string") end
	return nil
end

--------------------------------------------------------------------------------
-- Frame levels: above the highest of Blizzard's frames ours cover
--------------------------------------------------------------------------------

-- The highest frame level of a frame and its shown children, depth generations down (Blizzard's rows are children
-- of its ScrollBox's ScrollTarget).
local TopLevel = P.TopLevel -- (Professions.lua since 0.99.378: Profit.lua's card in the recipe form uses it too)

local function CraftingPage()
	local pf = _G.ProfessionsFrame
	return type(pf) == "table" and pf.CraftingPage or nil
end

--------------------------------------------------------------------------------
-- The detail: a recipe not learned yet, over Blizzard's form
--------------------------------------------------------------------------------

-- Blizzard's crafting page background (Camelot Blizzard_ProfessionsFrame.xml: Profession-Background-Template2 at its
-- size, 3 / 21 in from the page's top left), shown through our detail where it covers the form: on a frame of its own,
-- clipped by the detail, so the cut is exactly the form's.
local function PageArt(f)
	local page = CraftingPage()
	if f.art or not page then return end
	local clip = CreateFrame("Frame", nil, f)
	clip:SetAllPoints()
	clip:SetClipsChildren(true)
	local holder = CreateFrame("Frame", nil, clip)
	holder:SetAllPoints(page)
	local art = holder:CreateTexture(nil, "BACKGROUND")
	if C_Texture and C_Texture.GetAtlasInfo and type(C_Texture.GetAtlasInfo("Profession-Background-Template2")) == "table" then
		art:SetAtlas("Profession-Background-Template2", true)
	else
		art:SetColorTexture(0.078, 0.063, 0.047, 1)
		art:SetSize(800, 640)
	end
	art:SetPoint("TOPLEFT", page, "TOPLEFT", 3, -21)
	f.art = art
end

-- The strip where Blizzard's Create All / Create stand: a Guide me button in Blizzard's panel button look (the "Learn:"
-- text went in 0.91.9 - report 20261014-060450: the model and its name say it); its tooltip has every place.
local function Strip(f)
	local s = CreateFrame("Frame", nil, f)
	s:SetPoint("BOTTOMLEFT", 0, 0)
	s:SetPoint("BOTTOMRIGHT", 0, 0)
	s:SetHeight(CREATE_ROW)
	s:EnableMouse(true)
	-- Blizzard's Camelot crafting buttons (ProfessionsCraftingPageMixin:GetButtonTemplate: SharedButtonSmallTemplate),
	-- set on Blizzard's Create's place and size as the detail shows (PlaceStrip).
	local template = C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo("SharedButtonSmallTemplate") and "SharedButtonSmallTemplate" or "UIPanelButtonTemplate"
	-- 0.99.430 (docs/mockups/unlearned-recipe-v1, approved 2026-12-06): the source's kind on Create's place ("Trainer",
	-- "Vendor", "Drop", "Quest") opens its own window (U.ToggleSource); Guide me moved into that window. No one NPC to
	-- show (a world drop, the Auction House): the button is off and its tooltip says why. (s.guide keeps its name.)
	s.guide = CreateFrame("Button", nil, s, template)
	s.guide:SetSize(80, 22)
	s.guide:SetPoint("RIGHT", -7, 1)
	s.guide:SetText("Trainer")
	s.guide:SetMotionScriptsWhileDisabled(true)
	s:SetScript("OnEnter", Guard(function(self) if f.entry then Tooltip(self, f.entry) end end))
	s:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	s.guide:SetScript("OnClick", Guard(function() if f.entry then U.ToggleSource(f.entry) end end))
	s.guide:SetScript("OnEnter", Guard(function(self)
		local e = f.entry
		local o = e and e.row and e.row.option
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(o and S.KIND_LABEL[o.kind] or "Source")
		local npc = U.SourceNpc(e and e.row)
		if npc then
			GameTooltip:AddLine(npc.name .. ((npc.zone and npc.zone ~= "") and (" \194\183 " .. npc.zone) or ""), 1, 1, 1)
			GameTooltip:AddLine("Click: show the " .. (S.KIND_LABEL[o.kind] or "source"):lower(), P.COLOR.GREEN[1], P.COLOR.GREEN[2], P.COLOR.GREEN[3])
		else
			local text = o and S.Text and S.Text(o)
			GameTooltip:AddLine(text and text ~= "" and text or "No one place to go.", 1, 1, 1, true)
		end
		GameTooltip:Show()
	end))
	s.guide:SetScript("OnLeave", GameTooltip_Hide)
	-- The recipe's Wowhead Forever page as a link to copy (report 20261014-063658: "..."): the same button on Create All's place, the Guide's copy box over it.
	s.wowhead = CreateFrame("Button", nil, s, template)
	s.wowhead:SetSize(112, 22)
	s.wowhead:SetPoint("LEFT", 7, 1)
	s.wowhead:SetText("Wowhead")
	s.wowhead:SetScript("OnClick", Guard(function(self)
		local e = f.entry
		local url = e and U.WowheadURL(e.spell or (e.recipe and e.recipe.spell))
		if url and ns.LFGArt and ns.LFGArt.CopyBox then ns.LFGArt.CopyBox(self, url) end
	end))
	s.wowhead:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Wowhead")
		GameTooltip:AddLine("A link to this recipe on Wowhead: where to get it, comments.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	s.wowhead:SetScript("OnLeave", GameTooltip_Hide)
	return s
end
function U.WowheadURL(spell)
	return type(spell) == "number" and ("https://www.wowhead.com/forever/spell=%d"):format(spell) or nil
end

-- Our detail: over Blizzard's form and its Create row, in its strata + 1. A schematic form from Blizzard's own template
-- shows the recipe (output, reagents); the Recipes window's detail stack stands in when that is refused.
local function BuildDetail()
	if detail then return detail end
	local f = CreateFrame("Frame", "SpookieUIUnlearnedDetail", UIParent)
	f:SetSize(360, 484 + CREATE_ROW)
	f:EnableMouse(true) -- Blizzard's form under it (its Create buttons) is not reached through it
	f:Hide()
	f.fill = f:CreateTexture(nil, "BACKGROUND", nil, -8)
	f.fill:SetAllPoints()
	f.fill:SetColorTexture(0.078, 0.063, 0.047, 1)
	PageArt(f)
	f.strip = Strip(f)
	detail = f
	return f
end


-- The detail's layers, set after every level change (SetFrameLevel puts each child back to its parent's level + 1, and
-- the Camelot template is useParentLevel: its own regions - the recipe's name, its description, the common-insideframe
-- border - draw at its parent's level). Report 20261014-050651 ("..."): the page art's
-- holder stood two levels over the detail, so over every region of the form's own - name, description and border
-- gone, while its child frames (icon, reagents, Track Recipe) one level up still showed. Now: the page art at + 1, the
-- form and the copy at + 3 (their children above), the strip at + 5.
function U.DetailLayers(f)
	f = f or detail
	if not f then return end
	local base = f:GetFrameLevel()
	local holder = f.art and f.art:GetParent()
	if holder then
		holder:GetParent():SetFrameLevel(base + 1)
		holder:SetFrameLevel(base + 1)
	end
	if f.form then
		if f.form.SetUsingParentLevel then pcall(f.form.SetUsingParentLevel, f.form, false) end
		f.form:SetFrameLevel(base + 3)
	end
	if f.bf then f.bf:SetFrameLevel(base + 3) end
	f.strip:SetFrameLevel(base + 5)
	-- The NPC over the form (its name at + 5, the model at + 7: ShowModel's area + 2).
	if f.modelArea then f.modelArea:SetFrameLevel(base + 5) end
	if f.model then f.model:SetFrameLevel(base + 7) end
	-- the profit card and the skill-up line over the form (0.99.430)
	if f.card then f.card:SetFrameLevel(base + 6) end
	if f.skill then f.skill:SetFrameLevel(base + 6) end
end

-- Ours dressed as Blizzard's form is (report 20261014-050636: "..."): the
-- window's SchematicForm is not the bare template - Blizzard_ProfessionsCrafting.xml gives it a Background texture
-- (the profession's illustration, ProfessionsCraftingPageMixin:Init: GetProfessionBackgroundAtlas, IgnoreAtlasSize),
-- and the page's OverrideArt (Camelot Blizzard_ProfessionsCrafting.lua) moves Track Recipe and sizes the output icon.
-- Read from Blizzard's own form each time (another profession, another illustration) and set on ours.
local REAGENTS_PER_ROW = 2 -- reagents to a row in both forms (report 20261014-071022)

-- Our form's reagents two to a row (Blizzard's Init lays them in columns of 4, Blizzard_ProfessionsRecipeSchematicForm
-- .lua:1296): its own layout call again on our copy's slots, row by row - after every Init of our copy, not only ours:
-- its OnShow runs Init again (line 180), so on the first click, the detail shown after ours, Blizzard's columns came
-- back (report 20261014-084840: "...").
function U.ReagentRows(form)
	local okB, basic = false, nil
	if form.GetSlotsByReagentType and Enum and Enum.CraftingReagentType then
		okB, basic = pcall(form.GetSlotsByReagentType, form, Enum.CraftingReagentType.Basic)
	end
	if okB and type(basic) == "table" and #basic > 0 and Professions and Professions.LayoutReagentSlots
		and GridLayoutMixin and GridLayoutMixin.Direction and form.Reagents then
		pcall(Professions.LayoutReagentSlots, basic, form.Reagents, 5, -5, REAGENTS_PER_ROW, GridLayoutMixin.Direction.TopLeftToBottomRight)
	end
end
local function HookReagentRows(form)
	if form.spookieRowsHooked or type(form.Init) ~= "function" then return end
	form.spookieRowsHooked = true
	hooksecurefunc(form, "Init", Guard(function(self) U.ReagentRows(self) end))
end
local function DressForm(form, blizzardForm)
	local theirs = blizzardForm.Background
	local bg = form.spookieBackground
	if not bg then
		bg = form:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		form.spookieBackground = bg
	end
	local okA, atlas = false, nil
	if type(theirs) == "table" and theirs.GetAtlas then okA, atlas = pcall(theirs.GetAtlas, theirs) end
	local okS, shown = false, nil
	if type(theirs) == "table" and theirs.IsShown then okS, shown = pcall(theirs.IsShown, theirs) end
	atlas = okA and Plain(atlas, "string") or nil
	if atlas and okS and Plain(shown, "boolean") then
		bg:SetAtlas(atlas, false)
		bg:Show()
	else
		bg:Hide()
	end
	local mine, real = form.TrackRecipeCheckbox, blizzardForm.TrackRecipeCheckbox
	if type(mine) == "table" and type(real) == "table" and real.GetPoint then
		local okP, point, rel, relPoint, x, y = pcall(real.GetPoint, real, 1)
		if okP and point then
			mine:ClearAllPoints()
			mine:SetPoint(point, rel == blizzardForm and form or rel, relPoint, x, y)
		end
	end
	U.ReagentRows(form)
	local myIcon = type(form.OutputIcon) == "table" and form.OutputIcon.Icon
	local realIcon = type(blizzardForm.OutputIcon) == "table" and blizzardForm.OutputIcon.Icon
	if type(myIcon) == "table" and type(realIcon) == "table" and realIcon.GetSize then
		local okZ, w, h = pcall(realIcon.GetSize, realIcon)
		w, h = okZ and Plain(w, "number"), okZ and Plain(h, "number")
		if w and h then myIcon:SetSize(w, h) end
	end
end

-- The strip on Blizzard's own row: Guide me where Create stands and as large.
local function PlaceStrip(f, page)
	local s = f.strip
	local create = page and page.CreateButton
	if type(create) == "table" and create.GetSize then
		s.guide:ClearAllPoints()
		s.guide:SetPoint("CENTER", create, "CENTER")
		local okZ, w, h = pcall(create.GetSize, create)
		w, h = okZ and Plain(w, "number"), okZ and Plain(h, "number")
		if w and h and w > 0 and h > 0 then s.guide:SetSize(w, h) end
	end
	local createAll = page and page.CreateAllButton
	if type(createAll) == "table" and createAll.GetSize then
		s.wowhead:ClearAllPoints()
		s.wowhead:SetPoint("CENTER", createAll, "CENTER")
		local okZ, w, h = pcall(createAll.GetSize, createAll)
		w, h = okZ and Plain(w, "number"), okZ and Plain(h, "number")
		if w and h and w > 0 and h > 0 then s.wowhead:SetSize(w, h) end
	end
end

-- The schematic form of ours, from Blizzard's template (made on first use; false when the client refused it).
local function Form(f)
	if f.form ~= nil then return f.form or nil end
	local camelot = C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo("SchematicFormCraftingTemplate")
	local ok, form = pcall(CreateFrame, "Frame", nil, f, camelot and "SchematicFormCraftingTemplate" or "ProfessionsRecipeSchematicFormTemplate")
	f.form = ok and type(form) == "table" and form or false
	if f.form then
		f.form:SetPoint("TOPLEFT")
		f.form:SetPoint("BOTTOMRIGHT", 0, CREATE_ROW)
		-- The template's recipe-level DropdownButton: Blizzard's menu from addon code kills the client (rulebook 5.4,
		-- UI/ContextMenu.lua). Init hides it unless unlockedRecipeLevel is set (we never copy that); deaf as well, so no
		-- click on our own copy ever opens it (review 0.90.15).
		local dropdown = f.form.RecipeLevelDropdown
		if type(dropdown) == "table" and dropdown.EnableMouse then pcall(dropdown.EnableMouse, dropdown, false) end
	end
	return f.form or nil
end

-- Blizzard's form copied from its own pieces (0.91.1), when its template form does not take a recipe you lack (in game
-- 0.91.0 it did not, and the Recipes window's detail stood in: small icons, Skill and Profit lines - report
-- 20261013-200346: "make the 0/1 numbers look like the real game, the whole formatting Blizzard's"). The parts and
-- places of ProfessionsRecipeSchematicFormTemplate (Blizzard_ProfessionsRecipeSchematicForm.xml, as the Camelot window
-- draws it, screenshot 20261013-200423): the output in ProfessionsOutputButtonTemplate (the round icon in its quality
-- ring) at 28 / -33, the name in GameFontHighlightMed2 14 right of it in the item's quality colour, "Requires
-- Leatherworking (175)" under it (ITEM_MIN_SKILL, red while your skill is lower); "Reagents:" in
-- ProfessionsReagentContainerTemplate (PROFESSIONS_REAGENT_CONTAINER_LABEL), each reagent in
-- ProfessionsReagentSlotBaseTemplate (Blizzard's slot art, the 39 icon button and its two-line name) laid out as
-- Professions.LayoutReagentSlots does - 5 apart, from 1 / -20, but two to a row, left to right then down (report
-- 20261014-071022: "build on the right column before four in the first", the NPC's model gets the room) - with its
-- text as Blizzard writes it:
-- TRADESKILL_REAGENT_COUNT ("0/8") and the name, white once you have enough, else DISABLED_REAGENT_COLOR. Ours on top in
-- the same look: "Learned from:" with up to three places (a click: Guide me there) under the reagents. No model, no
-- profit: Blizzard's form has neither.
local BF = { SLOT_W = 180, SLOT_H = 50, GAP_X = 5, GAP_Y = 5, STRIDE = REAGENTS_PER_ROW, MAX = 8, SOURCES = 3, LINE_H = 16 }
-- Rows that n reagents take, two to a row (one at least: "None")
function BF.Rows(n) return math.max(1, math.ceil((n or 0) / BF.STRIDE)) end
U.BF = BF

local function Made(kind, parent, template)
	local ok, frame = pcall(CreateFrame, kind, nil, parent, template)
	if ok and type(frame) == "table" then return frame, true end
	return CreateFrame(kind, nil, parent), false
end

local function Colour(fs, c, fallback)
	c = c or fallback
	if type(c) == "table" and c.GetRGB then fs:SetTextColor(c:GetRGB()) elseif type(c) == "table" then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function ItemTip(owner, id)
	if not id then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(id)
	GameTooltip:Show()
end
local function HideTip(owner) if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end end

local function NewSlot(parent)
	local slot, templated = Made("Frame", parent, "ProfessionsReagentSlotBaseTemplate")
	slot:SetSize(BF.SLOT_W, BF.SLOT_H)
	if not (templated and type(slot.Button) == "table" and type(slot.Name) == "table") then
		slot.Button = CreateFrame("Button", nil, slot)
		slot.Button:SetSize(39, 39)
		slot.Button:SetPoint("LEFT")
		slot.Button.Icon = slot.Button:CreateTexture(nil, "ARTWORK")
		slot.Button.Icon:SetAllPoints()
		slot.Name = slot:CreateFontString(nil, "BORDER", "GameFontHighlight")
		slot.Name:SetSize(108, 36)
		slot.Name:SetPoint("LEFT", 46, 0)
		slot.Name:SetJustifyH("LEFT")
	end
	-- Ours, not Blizzard's mixin scripts (they read a transaction we do not have): the item's tooltip, Shift-click links.
	local b = slot.Button
	b:SetScript("OnEnter", function(self) Guard(ItemTip)(self, slot.itemID) end)
	b:SetScript("OnLeave", function(self) HideTip(self) end)
	b:SetScript("OnClick", Guard(function()
		if slot.itemID and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink and C_Item and C_Item.GetItemInfo then
			local _, link = C_Item.GetItemInfo(slot.itemID)
			if link then ChatEdit_InsertLink(link) end
		end
	end))
	return slot
end

local function NewSource(parent)
	local line = CreateFrame("Button", nil, parent)
	line:SetHeight(BF.LINE_H)
	line.text = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	line.text:SetPoint("LEFT")
	line.text:SetPoint("RIGHT")
	line.text:SetJustifyH("LEFT")
	line.text:SetWordWrap(false)
	local hl = line:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.06)
	line:SetScript("OnClick", Guard(function(self)
		local o = self.option
		if o and o.guidable and o.npc and not o.other then S.Guide(o.npc, S.KIND_LABEL[o.kind]) end
	end))
	line:SetScript("OnEnter", function(self)
		local o = self.option
		if not o then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(S.LongText(o), 1, 1, 1, true)
		if o.guidable and o.npc and not o.other then GameTooltip:AddLine("Click: Guide me there", P.COLOR.GREEN[1], P.COLOR.GREEN[2], P.COLOR.GREEN[3]) end
		GameTooltip:Show()
	end)
	line:SetScript("OnLeave", function(self) HideTip(self) end)
	return line
end

-- Made once per detail.
local function BlizzardForm(f)
	if f.bf then return f.bf end
	local bf = CreateFrame("Frame", nil, f)
	bf:SetPoint("TOPLEFT")
	bf:SetPoint("BOTTOMRIGHT", 0, CREATE_ROW)
	bf.output = Made("Button", bf, "ProfessionsOutputButtonTemplate")
	bf.output:SetSize(47, 47)
	bf.output:SetPoint("TOPLEFT", 28, -33)
	bf.output:SetScript("OnEnter", function(self) Guard(ItemTip)(self, bf.itemID) end)
	bf.output:SetScript("OnLeave", function(self) HideTip(self) end)
	bf.output:SetScript("OnClick", nil)
	if type(bf.output.Icon) ~= "table" then
		bf.output.Icon = bf.output:CreateTexture(nil, "ARTWORK")
		bf.output.Icon:SetAllPoints()
	end
	local okName, name = pcall(bf.CreateFontString, bf, nil, "ARTWORK", "GameFontHighlightMed2")
	bf.name = okName and name or bf:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	bf.name:SetPoint("LEFT", bf.output, "RIGHT", 14, 17)
	bf.name:SetWidth(250)
	bf.name:SetJustifyH("LEFT")
	bf.name:SetJustifyV("TOP")
	bf.req = bf:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	bf.req:SetPoint("TOPLEFT", bf.name, "BOTTOMLEFT", 0, -5)
	bf.req:SetJustifyH("LEFT")
	bf.reagents = Made("Frame", bf, "ProfessionsReagentContainerTemplate")
	bf.reagents:SetSize(BF.SLOT_W, 20)
	bf.reagents:SetPoint("TOPLEFT", bf.output, "BOTTOMLEFT", -2, -40)
	if type(bf.reagents.Label) ~= "table" then
		bf.reagents.Label = bf.reagents:CreateFontString(nil, "BACKGROUND", "GameFontNormalSmall")
		bf.reagents.Label:SetSize(180, 20)
		bf.reagents.Label:SetPoint("TOPLEFT")
		bf.reagents.Label:SetJustifyH("LEFT")
	end
	bf.labelText = PROFESSIONS_REAGENT_CONTAINER_LABEL or "Reagents:"
	bf.reagents.Label:SetText(bf.labelText)
	bf.slots = {}
	for i = 1, BF.MAX do
		local slot = NewSlot(bf.reagents)
		local col, row = (i - 1) % BF.STRIDE, math.floor((i - 1) / BF.STRIDE)
		slot:SetPoint("TOPLEFT", bf.reagents, "TOPLEFT", 1 + col * (BF.SLOT_W + BF.GAP_X), -20 - row * (BF.SLOT_H + BF.GAP_Y))
		slot:Hide()
		bf.slots[i] = slot
	end
	bf.none = bf.reagents:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	bf.none:SetPoint("TOPLEFT", 1, -22)
	bf.none:SetText(NONE or "None")
	-- Ours, in the reagent container's look: the gold small label and white small lines.
	bf.learn = bf:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	bf.learn:SetJustifyH("LEFT")
	bf.learn:SetText("Learned from:")
	bf.sources = {}
	for i = 1, BF.SOURCES do
		local line = NewSource(bf)
		line:SetPoint("TOPLEFT", bf.learn, "BOTTOMLEFT", 0, -4 - (i - 1) * BF.LINE_H)
		line:SetWidth(300)
		bf.sources[i] = line
	end
	bf.more = bf:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	bf.more:SetJustifyH("LEFT")
	f.bf = bf
	return bf
end

-- The reagent slot's text as Blizzard writes it, and whether you have enough (white) or not (its reagent grey).
function U.ReagentText(have, need, name)
	local count = (TRADESKILL_REAGENT_COUNT or "%s/%d"):format(have, need)
	return ("%s %s"):format(count, name), have >= need
end

-- Paints the copy for entry e (a recipe you lack).
local function PaintBlizzardForm(f, e)
	local bf = BlizzardForm(f)
	local recipe = e.recipe
	local item = recipe.item and P.Item(recipe.item)
	bf.itemID = recipe.item
	local icon = Icon(recipe, e.recipeInfo)
	if SetItemButtonTexture then pcall(SetItemButtonTexture, bf.output, icon) end
	bf.output.Icon:SetTexture(icon)
	-- Build 70755: SetItemButtonTexture resets the icon's tex coords to 0-1; CircularGiantItemButtonTemplate's crop back.
	bf.output.Icon:SetTexCoord(0.078125, 0.921875, 0.078125, 0.921875)
	local quality = item and item.quality
	if SetItemButtonQuality and quality then pcall(SetItemButtonQuality, bf.output, quality, recipe.item) end
	bf.name:SetText(Plain(e.recipeInfo.name, "string") or S.Name(recipe))
	Colour(bf.name, P.QualityColor(quality))
	local lineInfo = P.LineInfo(recipe.line)
	local need = (e.row and e.row.need) or S.Required(recipe) or 0
	if need > 0 then
		local short = (e.skill or 0) < need
		bf.req:SetText((ITEM_MIN_SKILL or "Requires %s (%d)"):format(lineInfo and lineInfo.name or "", need))
		Colour(bf.req, short and RED_FONT_COLOR or HIGHLIGHT_FONT_COLOR, short and P.COLOR.LIGHT_RED or P.COLOR.HIGHLIGHT)
		bf.req:Show()
	else
		bf.req:Hide()
	end
	local reagents = recipe.reagents or {}
	bf.texts = {}
	for i, slot in ipairs(bf.slots) do
		local r = reagents[i]
		if r then
			local text, enough = U.ReagentText(D.HaveCount(r.id), r.n, S.ItemName(r.id))
			slot.itemID = r.id
			local ri = D.ItemIcon(r.id)
			if SetItemButtonTexture then pcall(SetItemButtonTexture, slot.Button, ri) end
			if type(slot.Button.Icon) == "table" then slot.Button.Icon:SetTexture(ri) end
			-- The button's look as Blizzard's slot gives a basic reagent (ProfessionsReagentSlotMixin:Init ->
			-- Button:SetModifyingRequired(false): UI-Quickslot2, the thin dark square). No SetItemButtonQuality: that is
			-- the bag look, Interface\Common\WhiteIconFrame in the quality colour - the thick silver frames of report
			-- 20261014-035622 ("the borders of the items here aren't as the original").
			local b = slot.Button
			if b.SetModifyingRequired then pcall(b.SetModifyingRequired, b, false) end
			if type(b.IconBorder) == "table" and b.IconBorder.Hide then b.IconBorder:Hide() end
			slot.Name:SetText(text)
			Colour(slot.Name, enough and HIGHLIGHT_FONT_COLOR or DISABLED_REAGENT_COLOR, enough and P.COLOR.HIGHLIGHT or P.COLOR.REAGENT_SHORT)
			bf.texts[i] = text
			slot:Show()
		else
			slot.itemID = nil
			slot:Hide()
		end
	end
	bf.none:SetShown(#reagents == 0)
	local rows = BF.Rows(#reagents)
	bf.learn:ClearAllPoints()
	bf.learn:SetPoint("TOPLEFT", bf.reagents, "TOPLEFT", 1, -20 - rows * (BF.SLOT_H + BF.GAP_Y) - 10)
	local options = e.row and e.row.options or {}
	for i, lineFrame in ipairs(bf.sources) do
		local o = options[i]
		lineFrame.option = o
		if o then
			lineFrame.text:SetText(S.LongText(o) .. ((o.other and o.npc) and (" (" .. (S.SIDE_NAME[o.npc.side] or "other side") .. ")") or ""))
			Colour(lineFrame.text, o.other and DISABLED_FONT_COLOR or HIGHLIGHT_FONT_COLOR, o.other and P.COLOR.DISABLED or P.COLOR.HIGHLIGHT)
			lineFrame:Show()
		else
			lineFrame:Hide()
		end
	end
	if #options == 0 then
		bf.sources[1].text:SetText("Not known yet: no trainer, pattern, drop or quest is known for it.")
		Colour(bf.sources[1].text, DISABLED_FONT_COLOR, P.COLOR.DISABLED)
		bf.sources[1]:Show()
	end
	bf.more:ClearAllPoints()
	bf.more:SetPoint("TOPLEFT", bf.learn, "BOTTOMLEFT", 0, -4 - BF.SOURCES * BF.LINE_H)
	bf.more:SetText(#options > BF.SOURCES and ("%d more places: see the row's tooltip"):format(#options - BF.SOURCES) or "")
	bf:Show()
	return bf
end

-- Did Blizzard's template form take the recipe? Init sets its transaction for it at once; the output name (OutputText)
-- comes later from the item loader and keeps the last recipe's text meanwhile, so it is not read (review 0.90.15: the
-- first click on an uncached item showed the stand-in, the second Blizzard's form).
local function FormDrew(form, e)
	local t = form.transaction
	local ok, id = pcall(function() return type(t) == "table" and t.GetRecipeID and t:GetRecipeID() end)
	return ok and Plain(id, "number") == e.recipe.spell or false
end

function U.Detail() return detail end

function U.HideDetail()
	if detail and detail:IsShown() then
		detail:Hide()
		if detail.model then detail.model:Hide() detail.model.npc = nil end
	end
	U.HideSource()
end

-- The form's height, where its reagents start (Blizzard's slots from 140, 55 a row) and the copied form's "Learned
-- from:" lines under them: the room the profit card has (PaintCard). The source NPC's model stood here until 0.99.430;
-- it is in the source's own window now.
local FORM_H, REAGENTS_TOP, SOURCES_H = 484, 140, 80
-- Under the name, where they stand (report 20261014-070948: "..."): "Vendor · The Barrens".
function U.WhereText(option, npc)
	if not npc then return "" end
	local kind = option and S.KIND_LABEL[option.kind]
	local zone = npc.zone ~= "" and npc.zone or nil
	if kind and zone then return kind .. " \194\183 " .. zone end
	return zone or kind or ""
end
-- Under where, what it costs there, the currency written out (report 20261015-135150: "..."): "30 Merchant's Favor" with its icon, a vendor's or trainer's money.
function U.PriceText(option, npc)
	if not (option and npc) then return "" end
	if option.kind == "vendor" then
		local favor, price = npc.favor or option.favor, npc.price or option.price
		if (favor or 0) > 0 then
			local C = ns.RecipesCrates
			local icon = C and C.FavorIcon and C.FavorIcon()
			return (icon and ("|T" .. tostring(icon) .. ":12:12:0:0|t ") or "") .. S.FavorText(favor)
		end
		return (price or 0) > 0 and P.Money(price) or ""
	elseif option.kind == "trainer" then
		return (option.cost or 0) > 0 and P.Money(option.cost) or ""
	end
	return ""
end
-- The profit card and the skill-up line (0.99.430, docs/mockups/unlearned-recipe-v1): the learned form's card
-- (Profit.BuildCard / PaintCard) where the NPC's model stood, 28 in from both sides (lined up with "Reagents:"), its
-- bottom 46 over the form's bottom as on Blizzard's form; the room from under the last reagent row.
local CARD_SIDE = 28
local function PaintCard(f, e)
	local Profit = ns.ProfessionProfit
	if not Profit then return end
	if not f.card then
		f.card = Profit.BuildCard(f)
		f.card:ClearAllPoints()
		f.card:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", CARD_SIDE, CREATE_ROW + Profit.CARD.BOTTOM)
		f.card:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -CARD_SIDE, CREATE_ROW + Profit.CARD.BOTTOM)
		f.card:SetScript("OnEnter", Guard(function(self)
			local r = f.entry and f.entry.recipe
			if r then Profit.Tooltip(self, r, "ANCHOR_TOPLEFT") end
		end))
		f.skill = Profit.SkillLine(f)
	end
	local recipe = e.recipe
	local rows = BF.Rows(#(recipe.reagents or {}))
	local top = REAGENTS_TOP + rows * (BF.SLOT_H + BF.GAP_Y) + (f.drew and 8 or SOURCES_H)
	local room = FORM_H - Profit.CARD.BOTTOM - Profit.CARD.GAP - top
	local okP, result = pcall(Profit.For, recipe)
	if okP and result then Profit.PaintCard(f.card, result, nil, room) else f.card:Hide() end
	Profit.PaintSkill(f.skill, recipe, f.drew and f.form or nil)
end

--------------------------------------------------------------------------------
-- The source's own window (0.99.430, docs/mockups/unlearned-recipe-v1, approved 2026-12-06: "the NPC under a button
-- that opens its own window"): Blizzard's ButtonFrameTemplate without its portrait, 248 x 360, right of the Professions
-- window's side tabs (TIP_GAP), its bottom level with the window's. Title: the NPC; the model; "Trainer · Feralas";
-- "Cost: 45s"; Guide me (the main action, left) and Close; Blizzard's arrows "1 / 2" when your side has several.
-- It follows the recipe picked: the same NPC stays, another one is shown, none closes it.
--------------------------------------------------------------------------------
local WIN_W, WIN_H = 248, 360
local source -- the window, built on first use
local function SourceList(row)
	local out = {}
	for _, o in ipairs(row and row.options or {}) do
		if o.npc and not o.other then
			for _, npc in ipairs(o.npcs or { o.npc }) do out[#out + 1] = { option = o, npc = npc } end
		end
	end
	return out
end

local function PaintSource()
	local w = source
	local item = w.list[w.index]
	if not item then w:Hide() return end
	local npc, option = item.npc, item.option
	if w.SetTitle then pcall(w.SetTitle, w, npc.name or "") end
	w.where:SetText(U.WhereText(option, npc))
	local price = U.PriceText(option, npc)
	w.price:SetText(price ~= "" and ("Cost: " .. price) or "")
	local many = #w.list > 1
	w.pager:SetShown(many)
	w.pager.text:SetText(("%d / %d"):format(w.index, #w.list))
	w.pager.prev:SetEnabled(w.index > 1)
	w.pager.next:SetEnabled(w.index < #w.list)
	-- the two lines over the pager when it shows, else over the buttons
	local base = many and 56 or 34
	w.price:ClearAllPoints()
	w.price:SetPoint("BOTTOM", w, "BOTTOM", 0, base)
	w.where:ClearAllPoints()
	w.where:SetPoint("BOTTOM", w.price, "TOP", 0, 4)
	w.area:ClearAllPoints()
	w.area:SetPoint("TOPLEFT", w, "TOPLEFT", 16, -34)
	w.area:SetPoint("BOTTOMRIGHT", w, "BOTTOMRIGHT", -14, base + 40)
	w.area.modelH = math.max(D.MODEL_MIN, (Plain(w.area:GetHeight(), "number") or 220))
	D.ShowModel(w.model, w.area, npc, false)
	w.model:SetFrameLevel((Plain(w.area:GetFrameLevel(), "number") or 1) + 2)
	local can = S.HasPlace(npc) and ns.Nav ~= nil
	w.guide:SetEnabled(can)
	local zone = type(npc.zone) == "string" and npc.zone ~= "" and npc.zone or nil
	w.guide.why = not can and ((zone and ("In " .. zone .. ": ") or "") .. "no place on the map is known.") or nil
end

local function BuildSource()
	if source then return source end
	local ok, w = pcall(CreateFrame, "Frame", "SpookieUIRecipeSource", UIParent, "ButtonFrameTemplate")
	if not ok or type(w) ~= "table" then return nil end
	if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, w) end
	if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, w) end
	w:SetSize(WIN_W, WIN_H)
	w:SetToplevel(true)
	w:EnableMouse(true)
	w:Hide()
	if w.Inset then
		w.Inset:ClearAllPoints()
		w.Inset:SetPoint("TOPLEFT", 9, -24)
		w.Inset:SetPoint("BOTTOMRIGHT", -6, 26)
	end
	w.area = CreateFrame("Frame", nil, w)
	w.model = D.NewModel(w)
	w.where = w:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	w.where:SetWidth(WIN_W - 30)
	w.where:SetWordWrap(false)
	w.price = w:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	w.price:SetWidth(WIN_W - 30)
	w.price:SetWordWrap(false)
	-- the pager: Blizzard's page arrows (PagingControls' look) round "1 / 2"
	local pager = CreateFrame("Frame", nil, w)
	pager:SetSize(120, 26)
	pager:SetPoint("BOTTOM", w, "BOTTOM", 0, 30)
	pager.text = pager:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pager.text:SetPoint("CENTER")
	local function Arrow(dir)
		local b = CreateFrame("Button", nil, pager)
		b:SetSize(26, 26)
		local art = dir < 0 and "Interface\\Buttons\\UI-SpellbookIcon-PrevPage" or "Interface\\Buttons\\UI-SpellbookIcon-NextPage"
		b:SetNormalTexture(art .. "-Up")
		b:SetPushedTexture(art .. "-Down")
		b:SetDisabledTexture(art .. "-Disabled")
		b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
		b:SetScript("OnClick", Guard(function()
			source.index = math.max(1, math.min(#source.list, source.index + dir))
			PaintSource()
		end))
		return b
	end
	pager.prev, pager.next = Arrow(-1), Arrow(1)
	pager.prev:SetPoint("RIGHT", pager.text, "LEFT", -12, 0)
	pager.next:SetPoint("LEFT", pager.text, "RIGHT", 12, 0)
	w.pager = pager
	-- Close (right) and Guide me (the main action, left of it), 80 x 22, 1 apart, 6 from the right
	w.close = CreateFrame("Button", nil, w, "UIPanelButtonTemplate")
	w.close:SetSize(80, 22)
	w.close:SetPoint("BOTTOMRIGHT", -6, 4)
	w.close:SetText("Close")
	w.close:SetScript("OnClick", Guard(function() U.CloseSource() end))
	w.guide = CreateFrame("Button", nil, w, "UIPanelButtonTemplate")
	w.guide:SetSize(80, 22)
	w.guide:SetPoint("RIGHT", w.close, "LEFT", -1, 0)
	w.guide:SetText("Guide me")
	w.guide:SetMotionScriptsWhileDisabled(true)
	w.guide:SetScript("OnClick", Guard(function()
		local item = w.list and w.list[w.index]
		if item then S.Guide(item.npc, S.KIND_LABEL[item.option.kind]) end
	end))
	w.guide:SetScript("OnEnter", Guard(function(self)
		local item = w.list and w.list[w.index]
		if not item then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Guide me")
		if self.why then
			GameTooltip:AddLine(self.why, 1, 1, 1, true)
		else
			GameTooltip:AddLine(item.npc.name or "", 1, 1, 1)
			GameTooltip:AddLine("Click: guide me there", P.COLOR.GREEN[1], P.COLOR.GREEN[2], P.COLOR.GREEN[3])
		end
		GameTooltip:Show()
	end))
	w.guide:SetScript("OnLeave", GameTooltip_Hide)
	-- the X closes it as Close does (Blizzard's template asks first: false keeps it to us)
	w.onCloseCallback = function() Guard(U.CloseSource)() return false end
	-- Esc closes it at once (Blizzard's CloseSpecialWindows; Farming and the BiS dialog do the same)
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIRecipeSource") end
	source = w
	return w
end

local function PlaceSource(w, dx)
	local pf = _G.ProfessionsFrame
	w:ClearAllPoints()
	if type(pf) == "table" and pf.IsShown and pf:IsShown() then
		w:SetPoint("BOTTOMLEFT", pf, "BOTTOMRIGHT", TIP_GAP + (dx or 0), 0)
		local strata = Plain(Call(pf.GetFrameStrata, pf), "string")
		w:SetFrameStrata(strata and P.STRATA_ABOVE[strata] or "HIGH")
	else
		w:SetPoint("CENTER")
	end
end

-- Its motion (docs/mockups/unlearned-recipe-v1): in over 200 ms, ease-out, from 8 left (toward the button), the model
-- 80 ms after; out over 140 ms, 6 back toward the button. Reduce motion or a fight: at once. Esc: at once.
local function Calm()
	local L = ns.RecipesList
	return not (ns.Motion and L and L.Calm) or L.Calm()
end
local function EaseOut(t) return 1 - (1 - t) * (1 - t) * (1 - t) end
local function EaseIn(t) return t * t * t end
local function OpenMotion(w)
	if Calm() then w:SetAlpha(1) PlaceSource(w) return end
	w:SetAlpha(0)
	PlaceSource(w, -8)
	ns.Motion.Run(w, "source", 0.2, 0, function(p) w:SetAlpha(p) PlaceSource(w, -8 * (1 - p)) end,
		function() w:SetAlpha(1) PlaceSource(w) end, EaseOut)
	if w.model then
		w.model:SetAlpha(0)
		ns.Motion.Run(w.model, "source", 0.2, 0.08, function(p) w.model:SetAlpha(p) end, function() w.model:SetAlpha(1) end, EaseOut)
	end
end
function U.CloseSource()
	local w = source
	if not (w and w:IsShown()) then return end
	if Calm() then w:Hide() return end
	ns.Motion.Run(w, "source", 0.14, 0, function(p) w:SetAlpha(1 - p) PlaceSource(w, -6 * p) end,
		function() w:Hide() w:SetAlpha(1) PlaceSource(w) end, EaseIn)
end

-- The Trainer button: opens the window for e's source, closes it when it shows the same.
function U.ToggleSource(e)
	local list = SourceList(e and e.row)
	if #list == 0 then return end
	local w = BuildSource()
	if not w then return end
	if w:IsShown() and w.key == (e and e.key) then U.CloseSource() return end
	local was = w:IsShown() and w:GetAlpha() > 0.99
	w.key, w.list, w.index = e.key, list, 1
	PlaceSource(w)
	w:Show()
	PaintSource()
	if not was then OpenMotion(w) end
end

-- Another recipe picked while it shows: the same first NPC stays as it is, another is shown, none closes it.
function U.SyncSource(e)
	local w = source
	if not (w and w:IsShown()) then return end
	local list = SourceList(e and e.row)
	if #list == 0 then w:Hide() return end
	local was = w.list and w.list[w.index]
	w.key, w.list = e.key, list
	if not (was and was.npc == list[1].npc) then w.index = 1 end
	w.index = math.min(w.index, #list)
	PaintSource()
end

function U.HideSource()
	if not source then return end
	if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(source, "source") end
	source:Hide()
	source:SetAlpha(1)
end

-- The node of a recipe you know in Blizzard's list, in a folded category too (FindByPredicate with excludeCollapsed
-- false, TreeListDataProvider.lua:382); nil when its list does not hold it.
function U.FindBlizzardRecipe(spell)
	local box = recipeList and recipeList.ScrollBox
	local okP, provider = false, nil
	if box and box.GetDataProvider then okP, provider = pcall(box.GetDataProvider, box) end
	if not (okP and type(provider) == "table" and provider.FindElementDataByPredicate) then return nil end
	local okF, node = pcall(provider.FindElementDataByPredicate, provider, function(n)
		local data = n.GetData and n:GetData()
		local info = type(data) == "table" and data.recipeInfo
		return type(info) == "table" and info.recipeID == spell and not info.favoritesInstance
	end, false)
	return okF and node or nil
end

-- Paints entry e (a recipe not learned yet) on the detail and shows it.
function U.ShowDetail(e)
	local page = CraftingPage()
	local blizzardForm = page and page.SchematicForm
	if not (e and e.recipe and type(blizzardForm) == "table") then return false end
	local f = BuildDetail()
	if f.element ~= e.key then state.place = 1 end
	f.element, f.entry = e.key, e
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", blizzardForm, "TOPLEFT", 0, 0)
	f:SetPoint("BOTTOMRIGHT", blizzardForm, "BOTTOMRIGHT", 0, -CREATE_ROW)
	-- Blizzard's own form template, Init with the recipe (pcall: the client may refuse a recipe you lack).
	local form, drew = Form(f), false
	if form then
		local ok, err = pcall(form.Init, form, e.recipeInfo)
		drew = ok and FormDrew(form, e)
		-- Why it did not, for /spookie profprobe (the first 80 characters).
		local held
		if ok and not drew then
			local t = form.transaction
			local okT, id = pcall(function() return type(t) == "table" and t.GetRecipeID and t:GetRecipeID() end)
			held = type(t) ~= "table" and "no transaction" or ("transaction for " .. tostring(okT and id or "?"))
		end
		f.formError = (not ok and tostring(err):sub(1, 80)) or (held and ("Init ran, " .. held)) or nil
		if drew then Guard(DressForm)(form, blizzardForm) end
		HookReagentRows(form)
		form:SetShown(drew)
	else
		f.formError = "the template could not be made"
	end
	f.drew = drew
	if drew then
		if f.bf then f.bf:Hide() end
	else
		PaintBlizzardForm(f, e)
	end
	local option = e.row and e.row.option
	local npc = U.SourceNpc(e.row)
	f.strip.guide:SetText(option and S.KIND_LABEL[option.kind] or "Source")
	f.strip.guide:SetEnabled(npc ~= nil)
	f.strip.guide:Show()
	PlaceStrip(f, page)
	-- 0.99.430 (docs/mockups/unlearned-recipe-v1): the profit card where the NPC's model stood, the skill-up line under
	-- the name; the NPC is in its own window now (the Trainer button), which follows the recipe picked.
	if f.modelArea then f.modelArea:Hide() end
	if f.model then f.model:Hide() f.model.npc = nil end
	PaintCard(f, e)
	U.SyncSource(e)
	f:Show()
	U.Raise()
	U.DetailLayers(f)
	return true
end

--------------------------------------------------------------------------------
-- Clicks
--------------------------------------------------------------------------------

-- Our rows' chosen look follows the selection (Blizzard's SelectedOverlay through the template's SetSelected).
local function PaintSelection()
	local box = panel and panel.box
	if not (box and box.ForEachFrame) then return end
	pcall(box.ForEachFrame, box, function(frame, node)
		local data = node and node.GetData and node:GetData()
		if type(data) == "table" and data.entry and frame.SetSelected then pcall(frame.SetSelected, frame, data.entry.key == state.selected) end
	end)
end

local function Select(key)
	state.selected = key
	PaintSelection()
end



-- A click on a row: Shift links it; a recipe you know is shown in Blizzard's crafting page; one not learned yet in
-- Blizzard's form when it can, else our detail (the right button: Guide me to its first place).
function U.Click(e, button)
	if not (e and (e.recipe or e.spell)) then return nil end
	if (IsModifiedClick and IsModifiedClick("CHATLINK")) or (IsShiftKeyDown and IsShiftKeyDown()) then
		local link = LinkOf(e.recipe, e.spell)
		if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
		return "link"
	end
	if e.learned then
		if button == "RightButton" then return nil end
		U.HideDetail()
		Select(e.key)
		-- Selected in Blizzard's own list (under ours), which every recipe you know is in: its form follows. Not
		-- C_TradeSkillUI.OpenRecipe (0.91.0-0.91.7): Blizzard's OPEN_RECIPE_RESPONSE handler (Blizzard_ProfessionsFrame.lua
		-- 164) selects only when the answer's expansion skill line is the open profession's; Forever answers the recipe's
		-- child line (2945 under 165, /spookie profprobe), so it took the "another profession" branch, built the window
		-- again on the next list update and selected the first recipe - report 20261014-060357: "...". SelectRecipe runs under our taint; what it leads to - the form, Create's
		-- C_TradeSkillUI.CraftRecipe - is not protected (its only rule is on secret arguments, a recipe id is none).
		-- RecipeList:SelectRecipe searches open categories only (ScrollBoxTreeView.lua:31, ExcludeCollapsed): in a folded
		-- one it found nothing and the form kept the last recipe (report 20261014-070914: Toughened Leather Armor showed
		-- Dark Leather Boots, "..."). The node is found folded or not, and selected by
		-- Blizzard's own selection behaviour - SelectRecipe's own second step.
		local node = U.FindBlizzardRecipe(e.spell)
		local behavior = recipeList and recipeList.selectionBehavior
		if node and type(behavior) == "table" and behavior.SelectElementData then
			pcall(behavior.SelectElementData, behavior, node)
		elseif recipeList and recipeList.SelectRecipe then
			pcall(recipeList.SelectRecipe, recipeList, { recipeID = e.spell }, false)
		end
		return "select"
	end
	if button == "RightButton" then
		local place = U.GuidePlace(e.row)
		if place then S.Guide(place.npc, S.KIND_LABEL[place.kind]) return "guide" end
		return nil
	end
	Select(e.key)
	U.ShowDetail(e)
	-- Only a recipe of the open line: Blizzard keeps an OpenRecipe of another skill line and switches the window to it
	-- on the next list update (Blizzard_ProfessionsFrame.lua OnEvent; review 0.90.15).
	-- The client answers the recipe's child skill line (the expansion line under 165 Leatherworking), never 165 itself:
	-- in game 0.91.0 the try never ran ("Blizzard's form nil"). So: the open child line, or the recipe in the open line.
	local ui = UI()
	local lineOf = Plain(Call(ui.GetTradeSkillLineForRecipe, e.recipe.spell), "number")
	local child = Plain(Call(ui.GetProfessionChildSkillLineID), "number")
	local inLine = lineOf == nil or lineOf == state.line or (child ~= nil and child ~= 0 and lineOf == child)
		or Plain(Call(ui.IsRecipeInSkillLine, e.recipe.spell, child or state.line), "boolean") == true
	U.lastLine = ("recipe line %s, open %s / child %s, in line %s"):format(tostring(lineOf), tostring(state.line), tostring(child), tostring(inLine))
	return "detail"
end

--------------------------------------------------------------------------------
-- The list: Blizzard's ScrollBox, view and row templates, our data provider
--------------------------------------------------------------------------------

-- Our list's top categories while it shows (CreateRow.lua's Minimize / Maximize folds the list on screen), else nil.
function U.FoldNodes()
	if not (panel and panel:IsShown() and panel.box and panel.box.GetDataProvider) then return nil end
	local ok, provider = pcall(panel.box.GetDataProvider, panel.box)
	if not (ok and type(provider) == "table" and provider.GetChildrenNodes) then return nil end
	local okNodes, nodes = pcall(provider.GetChildrenNodes, provider)
	local out = {}
	for _, node in ipairs(okNodes and type(nodes) == "table" and nodes or {}) do
		local data = node.GetData and node:GetData()
		if type(data) == "table" and data.categoryInfo then out[#out + 1] = node end
	end
	return out
end

-- One of ours folded or opened, and remembered as a header click is (the next redraw keeps it).
-- skipInvalidate: the caller lays the list out once after folding many (CreateRow.lua's Minimize).
function U.SetFolded(node, fold, skipInvalidate)
	pcall(node.SetCollapsed, node, fold, false, skipInvalidate)
	local data = node.GetData and node:GetData()
	local line = state.line
	if line and type(data) == "table" and data.key then
		state.folded[line] = state.folded[line] or {}
		state.folded[line][data.key] = fold and true or nil
	end
end

local function Header(button, which, node)
	if ListHeaderMixin and ListHeaderMixin.OnClick then pcall(ListHeaderMixin.OnClick, button, which) end
	node:ToggleCollapsed()
	if button.UpdateCollapsedState then pcall(button.UpdateCollapsedState, button, node:IsCollapsed()) end
	local data = node:GetData()
	local line = state.line
	if line and data and data.key then
		state.folded[line] = state.folded[line] or {}
		state.folded[line][data.key] = node:IsCollapsed() and true or nil
	end
end
U.Header = Header

local function RecipeEnter(button, e)
	if button.SetLabelFontColors and HIGHLIGHT_FONT_COLOR then pcall(button.SetLabelFontColors, button, HIGHLIGHT_FONT_COLOR) end
	Tooltip(button, e)
end

local function RecipeLeave(button)
	if button.SetLabelFontColors and button.GetLabelColor then
		local ok, color = pcall(button.GetLabelColor, button)
		if ok and color then pcall(button.SetLabelFontColors, button, color) end
	end
	if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

-- A recipe you lack, marked on Blizzard's row (report 20261013-200125: "..."): both, quietly -
--   * the lock Blizzard's own row template draws for a locked recipe (its LockedIcon: Interface\LFGFrame\
--     UI-LFG-ICON-LOCK, a file every client has), small, where the skill-up arrows stand (LEFT, 9 out, as Init places
--     SkillUps);
--   * the name in Blizzard's disabled grey warmed a third of the way to RED_FONT_COLOR: its own colours, mixed, never
--     typed (DESIGN.md).
-- Our row's GetLabelColor is wrapped once (a field on our own frame: Blizzard's mixin table is not touched), so Init and
-- the hover's colour reset both use it; a reused row that shows a recipe you know gets Blizzard's colour again.
local LOCK_FILE = "Interface\\LFGFrame\\UI-LFG-ICON-LOCK"
local notLearnedColor
function U.NotLearnedColor()
	if not notLearnedColor then
		-- A colour's three parts, whatever shape it has (ColorMixin, { r, g, b }, { 1, 2, 3 }); the fallback when none.
		local function RGB(c, fr, fg, fb)
			if type(c) ~= "table" then return fr, fg, fb end
			if c.GetRGB then
				local ok, r, g, b = pcall(c.GetRGB, c)
				if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
			end
			local r, g, b = c.r or c[1], c.g or c[2], c.b or c[3]
			if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
			return fr, fg, fb
		end
		local dr, dg, db = RGB(DISABLED_FONT_COLOR, P.COLOR.DISABLED[1], P.COLOR.DISABLED[2], P.COLOR.DISABLED[3])
		local rr, rg, rb = RGB(RED_FONT_COLOR, P.COLOR.LIGHT_RED[1], P.COLOR.LIGHT_RED[2], P.COLOR.LIGHT_RED[3])
		local t = 1 / 3
		local mr, mg, mb = dr + (rr - dr) * t, dg + (rg - dg) * t, db + (rb - db) * t
		notLearnedColor = CreateColor and CreateColor(mr, mg, mb) or { mr, mg, mb }
	end
	return notLearnedColor
end
local function NotLearned(button)
	if button.spookieLock then return end
	local base = button.GetLabelColor
	button.GetLabelColor = function(self)
		local en = self.spookieEntry
		if en and not en.learned then return U.NotLearnedColor() end
		if base then return base(self) end
		return NORMAL_FONT_COLOR
	end
	local lock = button:CreateTexture(nil, "OVERLAY")
	lock:SetTexture(LOCK_FILE)
	lock:SetSize(12, 12)
	lock:SetPoint("LEFT", button, "LEFT", -7, 0)
	lock:Hide()
	button.spookieLock = lock
end

-- A row of a recipe you lack, drawn as Blizzard's Init draws one with learned = false, canSkillUp = false, not disabled
-- and nothing to make (ProfessionsRecipeListRecipeMixin:Init): its name in the row's label colour, no skill-up arrows,
-- no lock button, no "[n]", the label as wide as its text within the row. Without Blizzard's Init itself, which for
-- every row also asks C_TradeSkillUI.GetCraftableCount (a reagent count over your bags) and walks the recipe's rank
-- chain (Professions.GetHighestLearnedRecipe) - meaningless for a recipe you lack, and in game about 3 ms a row
-- (/spookie profprobe 0.91.3: 83 ms for the first screen of rows; report 20261014-035731: scrolling lagged).
-- Between our lock and the name, the skill it needs (report 20261014-035810): green when you could learn it now, red
-- while your skill is lower. A row you know gets Blizzard's own anchor back (the label on the SkillUps' right, 4 out).
U.rowInits = { learned = { n = 0, ms = 0 }, lacked = { n = 0, ms = 0 } }
local function LabelBack(button)
	if not button.spookieMoved then return end
	button.spookieMoved = false
	button.Label:ClearAllPoints()
	button.Label:SetPoint("LEFT", button.SkillUps, "RIGHT", 4, 0)
	if button.spookieSkill then button.spookieSkill:Hide() end
end
local function InitLacked(button, e)
	local info = e.recipeInfo
	button.Label:SetText(info.name or "")
	button.learned = false
	if button.SetLabelFontColors and button.GetLabelColor then button:SetLabelFontColors(button:GetLabelColor()) end
	if button.LockedIcon then button.LockedIcon:Hide() end
	if button.SkillUps then button.SkillUps:Hide() end
	if button.Count then button.Count:Hide() end
	local skill = button.spookieSkill
	if not skill then
		skill = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		skill:SetPoint("LEFT", button.spookieLock, "RIGHT", 2, 0)
		button.spookieSkill = skill
	end
	local need = e.recipe and S.Required(e.recipe) or nil
	local mine = e.skill or 0
	if need and need > 0 then
		skill:SetText(need)
		local c = need > mine and RED_FONT_COLOR or GREEN_FONT_COLOR
		if c and c.GetRGB then skill:SetTextColor(c:GetRGB()) end
		skill:Show()
	else
		skill:SetText("")
		skill:Hide()
	end
	button.Label:ClearAllPoints()
	if skill:IsShown() then
		button.Label:SetPoint("LEFT", skill, "RIGHT", 4, 0)
	else
		button.Label:SetPoint("LEFT", button.spookieLock, "RIGHT", 4, 0)
	end
	button.spookieMoved = true
	-- Blizzard's width rule: the row less its padding, never wider than the text.
	local rowW = Plain(button:GetWidth(), "number") or 0
	local left = 9 + (skill:IsShown() and ((Plain(skill:GetStringWidth(), "number") or 0) + 6) or 0) + 4
	button.Label:SetWidth(rowW)
	button.Label:SetWidth(math.max(0, math.min(rowW - left - 10, Plain(button.Label:GetStringWidth(), "number") or 0)))
end

-- Blizzard's element factory and row templates (ProfessionsRecipeListMixin:OnLoad), our clicks and tooltips.
local function Factory(factory, node)
	local data = node:GetData()
	if data.categoryInfo then
		factory("ProfessionsRecipeListCategoryTemplate", function(button, n)
			if button.Init then Guard(button.Init)(button, n) end
			button:SetScript("OnClick", function(b, which) Guard(Header)(b, which, n) end)
		end)
	elseif data.recipeInfo then
		factory("ProfessionsRecipeListRecipeTemplate", function(button, n)
			local e = n:GetData().entry
			-- Before Init: Blizzard's Init colours the name by GetLabelColor, which reads the entry (NotLearned).
			button.spookieEntry = e
			NotLearned(button)
			local t0 = debugprofilestop and debugprofilestop()
			if e.learned then
				LabelBack(button)
				if button.Init then Guard(button.Init)(button, n, false) end
			else
				Guard(InitLacked)(button, e)
			end
			if t0 then
				local c = U.rowInits[e.learned and "learned" or "lacked"]
				c.n, c.ms = c.n + 1, c.ms + (debugprofilestop() - t0)
			end
			button.spookieLock:SetShown(not e.learned)
			if button.SetSelected then pcall(button.SetSelected, button, e.key == state.selected) end
			button:SetScript("OnClick", function(b, which)
				local result = Guard(U.Click)(b.spookieEntry, which)
				if result and PlaySound and SOUNDKIT and SOUNDKIT.UI_90_BLACKSMITHING_TREEITEMCLICK then PlaySound(SOUNDKIT.UI_90_BLACKSMITHING_TREEITEMCLICK) end
			end)
			button:SetScript("OnEnter", function(b) Guard(RecipeEnter)(b, b.spookieEntry) end)
			button:SetScript("OnLeave", function(b) Guard(RecipeLeave)(b) end)
		end)
	else
		factory("Frame")
	end
end
U.Factory = Factory

-- Blizzard's row heights: a recipe 20, a category 25 (20 + its padding), the top and bottom padding of a category.
local function Extent(_, node)
	local data = node:GetData()
	if data.recipeInfo then return 20 end
	if data.categoryInfo then return 25 end
	if data.topPadding then return 1 end
	if data.bottomPadding then return 10 end
	return 0
end
U.Extent = Extent

local function Build()
	if panel then return panel end
	panel = CreateFrame("Frame", "SpookieUIUnlearnedList", UIParent)
	panel:Hide()
	panel:EnableMouse(true) -- nothing reaches Blizzard's rows under it
	panel:EnableMouseWheel(true)
	panel:SetScript("OnMouseWheel", function() end)
	-- Opaque, with Blizzard's own list background (Professions-background-summarylist over the whole RecipeList),
	-- cut to our area: the same art behind our rows as behind Blizzard's.
	panel.fill = panel:CreateTexture(nil, "BACKGROUND", nil, -8)
	panel.fill:SetAllPoints()
	panel.fill:SetColorTexture(0, 0, 0, 1)
	local clip = CreateFrame("Frame", nil, panel)
	clip:SetAllPoints()
	clip:SetClipsChildren(true)
	panel.clip = clip
	panel.artHolder = CreateFrame("Frame", nil, clip)
	panel.art = panel.artHolder:CreateTexture(nil, "BACKGROUND")
	panel.art:SetAllPoints()
	panel.art:SetAtlas("Professions-background-summarylist")
	-- Blizzard's ScrollBox, scroll bar and tree view, as ProfessionsRecipeListTemplate and its OnLoad make them.
	panel.box = CreateFrame("Frame", nil, panel, "WowScrollBoxList")
	panel.bar = CreateFrame("EventFrame", nil, panel, "MinimalScrollBar")
	panel.bar:SetPoint("TOPLEFT", panel.box, "TOPRIGHT", 0, 0)
	panel.bar:SetPoint("BOTTOMLEFT", panel.box, "BOTTOMRIGHT", 0, 0)
	local view = CreateScrollBoxListTreeListView(10, 5, 5, 0, 5, 1)
	view:SetElementFactory(function(factory, node) Factory(factory, node) end)
	view:SetElementExtentCalculator(Extent)
	panel.view = view
	ScrollUtil.InitScrollBoxListWithScrollBar(panel.box, panel.bar, view)
	-- No result: where and how Blizzard's list says it (NoResultsText), on a frame of its own above the background.
	panel.top = CreateFrame("Frame", nil, panel)
	panel.top:SetAllPoints()
	panel.empty = panel.top:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	panel.empty:SetPoint("TOP", 0, -26)
	panel.empty:SetWidth(200)
	panel.empty:SetWordWrap(true)
	panel.empty:Hide()
	panel:SetScript("OnHide", function() U.HideDetail() end)
	return panel
end
U.Build = Build

-- Our frames on Blizzard's: the box exactly on its ScrollBox, the background on the whole list, the panel over the box
-- and its scroll bar.
local function Place()
	local box, bar = recipeList.ScrollBox, recipeList.ScrollBar
	local hasBar = type(bar) == "table" and bar.GetObjectType ~= nil
	panel:ClearAllPoints()
	panel:SetPoint("TOPLEFT", box, "TOPLEFT", -4, 2)
	panel:SetPoint("BOTTOMRIGHT", hasBar and bar or box, "BOTTOMRIGHT", hasBar and 2 or 16, -1)
	panel.box:ClearAllPoints()
	panel.box:SetAllPoints(box)
	panel.artHolder:ClearAllPoints()
	panel.artHolder:SetAllPoints(recipeList)
end

-- One strata above ProfessionsFrame's (0.90.14). In its own strata, a level above the highest of Blizzard's frames
-- was not enough: F7 report 20261013-180702 had ours shown at the ScrollBox's place (MEDIUM, level 117) and the mouse
-- still on Blizzard's row (MEDIUM, level 103) - the user never saw the list. A strata above draws over the whole
-- window whatever its levels do; the list hides with Blizzard's list, so it never stands over another window long.
local ABOVE = P.STRATA_ABOVE -- (Professions.lua since 0.99.379: Profit.lua's card uses it too)

-- The panel's layers, set after every level change (SetFrameLevel puts each child back to its parent's level + 1).
-- Report 20261013-221240: every row shown, taking the mouse, its name set and 97 wide, the lock shown - and nothing
-- drawn. The background (Blizzard's list art) sits in a frame under a clipping frame, two levels over the panel, and the
-- rows of the box (one level over the panel) at two too: between frames of one level in one strata the draw order is
-- not fixed, so the opaque art could draw over every row (and after a few ticks not: the "toggle it 5 times" of
-- report 20261013-195940). Now: the art at panel + 1, the box and its scroll bar at + 3 (their rows above that), the
-- empty-list text at + 6.
function U.Layers()
	local base = panel:GetFrameLevel()
	panel.clip:SetFrameLevel(base + 1)
	panel.artHolder:SetFrameLevel(base + 1)
	panel.box:SetFrameLevel(base + 3)
	panel.bar:SetFrameLevel(base + 3)
	panel.top:SetFrameLevel(base + 6)
end
function U.Raise()
	if not recipeList then return end
	local box = recipeList.ScrollBox
	local strata = Plain(box:GetFrameStrata(), "string")
	strata = strata and ABOVE[strata] or "HIGH"
	local listTop = 0
	if panel then
		panel:SetFrameStrata(strata)
		listTop = math.min(math.max(TopLevel(recipeList, 1), TopLevel(box, 3), TopLevel(box.ScrollTarget, 2)) + LEVEL_GAP, MAX_LEVEL)
		panel:SetFrameLevel(listTop)
		U.Layers()
	end
	if detail and detail:IsShown() then
		local pf = _G.ProfessionsFrame
		local pfStrata = type(pf) == "table" and Plain(pf:GetFrameStrata(), "string")
		detail:SetFrameStrata(pfStrata and ABOVE[pfStrata] or strata)
		local page = CraftingPage()
		local top = math.max(TopLevel(page, 1), TopLevel(page and page.SchematicForm, 3), listTop)
		detail:SetFrameLevel(math.min(top + LEVEL_GAP, MAX_LEVEL))
		U.DetailLayers(detail)
	end
end

-- Raised one frame after any click while ours show: ProfessionsFrame is toplevel, and a click on any part of it (its
-- search box, Create, a reagent) raises it and its children above ours (review 2026-10-11).
local mouseWatch = CreateFrame("Frame")
mouseWatch:SetScript("OnEvent", function() C_Timer.After(0, Guard(U.Raise)) end)
local function WatchClicks(on)
	mouseWatch:UnregisterAllEvents()
	if on and (not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("GLOBAL_MOUSE_DOWN")) then
		mouseWatch:RegisterEvent("GLOBAL_MOUSE_DOWN")
	end
end

-- Blizzard's list rebuilt (a filter of our Filter menu, a craft, the bags: TRADE_SKILL_LIST_UPDATE): ours again 0.2 s
-- after the last one, only while ours shows.
-- 0.91.4: TRADE_SKILL_LIST_UPDATE comes with every bag change and craft; until 0.91.3 each one built the whole list
-- again (probe: tree 33 ms + provider 37 ms + rows 83 ms) - a hitch per bag change while the list was up. What it can
-- change in ours: the "[n]" you can make on the rows you know (Blizzard's Init draws it: the shown rows Init again),
-- and, with Have Materials ticked, which recipes you know are listed (the tree again). A filter, a search, a recipe
-- learned or a setting have their own paths (TreeSignature, "learned", "refresh").
local ListSoon = ns.Debounce(0.2, Guard(function()
	if not (panel and panel:IsShown()) then return end
	-- (U.learnPending: report 20261123-050208, Tanning Rack gone from both lists after it was learned - at
	-- NEW_RECIPE_LEARNED our data knows it but the client's list does not yet; its rebuild that follows is this one)
	if U.learnPending or Flag(UI().GetOnlyShowMakeableRecipes) or U.TreeChanged() then
		-- with Have Materials a bag change moves recipes in or out; a filter changed (Has skill up, a slot) built anew
		if U.learnPending or Flag(UI().GetOnlyShowMakeableRecipes) then U.ForgetTree() end
		U.learnPending = nil
		U.Redraw("refresh")
	else
		U.listRefreshes = (U.listRefreshes or 0) + 1
		U.Reinit()
	end
end), true)
local listWatch = CreateFrame("Frame")
listWatch:SetScript("OnEvent", function() ListSoon() end)
local function WatchList(on)
	listWatch:UnregisterAllEvents()
	if on then listWatch:RegisterEvent("TRADE_SKILL_LIST_UPDATE") end
end

-- Blizzard's selection, on a recipe you know shown in its form (our chosen row follows it unless a recipe not learned
-- yet is open in our detail).
local function BlizzardSelection()
	local Profit = ns.ProfessionProfit
	local current = Profit and Profit.Current and Profit.Current()
	return current and current.spell and ("r:" .. current.spell) or nil
end

-- The data provider for a tree (U.Tree): a category node each (folded as you left it), Blizzard's top and bottom
-- padding, a recipe node per entry. U.nodes keeps the shown order ("h:<category>", the recipes' keys) for the harness
-- and the probe.
-- Searching, Blizzard keeps the parent categories as headers over their children (Blizzard_Professions.lua
-- GenerateCraftingDataProvider: discardRootCategories only when not searching - it strips every category without
-- recipes of its own, which leaves one level, as ours is then). In game 24 of Leatherworking's 25 categories have a
-- parent (probe 0.91.0), so a search shows them under it, as Blizzard's list does.
local function Provider(tree, line)
	local provider = CreateTreeDataProvider()
	local root = provider:GetRootNode()
	local folded = state.folded[line] or {}
	U.nodes = {}
	local parents, cache = {}, {}
	for _, g in ipairs(tree) do
		local under = root
		local pid = state.search ~= "" and g.info.parentCategoryID or nil
		if pid then
			local pn = parents[pid]
			if not pn then
				local pc = Category(pid, cache)
				if pc then
					pn = root:Insert({ categoryInfo = { categoryID = pid, name = pc.name, uiOrder = pc.uiOrder }, key = "p" .. pid })
					if folded["p" .. pid] and pn.SetCollapsed then pn:SetCollapsed(true) end
					U.nodes[#U.nodes + 1] = "h:p" .. pid
					parents[pid] = pn
				end
			end
			under = pn or root
		end
		local node = under:Insert({ categoryInfo = g.info, key = g.key })
		U.nodes[#U.nodes + 1] = "h:" .. g.key
		if folded[g.key] and node.SetCollapsed then node:SetCollapsed(true) end
		node:Insert({ topPadding = true })
		for _, e in ipairs(g.entries) do
			node:Insert({ recipeInfo = e.recipeInfo, entry = e, key = e.key })
			if not folded[g.key] then U.nodes[#U.nodes + 1] = e.key end
		end
		node:Insert({ bottomPadding = true })
	end
	return provider
end

-- Blizzard's Init on every row shown, again (the box's width known now).
U.reinits = 0
function U.Reinit()
	local view = panel and panel.view
	if not (view and view.ReinitializeFrames) then return end
	U.reinits = U.reinits + 1
	local t0 = debugprofilestop and debugprofilestop()
	pcall(view.ReinitializeFrames, view)
	if t0 then U.cost.reinit = debugprofilestop() - t0 end
end


-- The tree, kept (report 20261013-195940: every tick of Unlearned lagged): U.Tree reads every recipe of the line from
-- the client (GetRecipeInfo about 600 times for Leatherworking) and our data, so a tick that changes nothing reuses the
-- last one. Built again when what it shows changed - the line, the search, Blizzard's filters (the signature) - or
-- Blizzard's list was rebuilt (a craft, the bags: TRADE_SKILL_LIST_UPDATE), a recipe was learned, a setting changed or
-- the window was closed meanwhile (U.ForgetTree).
local treeKept = { sig = nil }
function U.ForgetTree() treeKept.sig = nil end

local function TreeSignature(line)
	local ui = UI()
	local slots = ""
	if Flag(ui.AreAnyInventorySlotsFiltered) and ui.IsInventorySlotFiltered then
		for i = 1, Plain(Call(ui.GetAllFilterableInventorySlotsCount), "number") or 0 do
			slots = slots .. (Plain(Call(ui.IsInventorySlotFiltered, i), "boolean") == true and "1" or "0")
		end
	end
	return table.concat({ tostring(line), state.search, tostring(Flag(ui.GetOnlyShowMakeableRecipes)),
		tostring(Flag(ui.GetOnlyShowSkillUpRecipes)), slots }, "\31")
end
-- What the last tick cost, in ms (/spookie profprobe; report 20261013-221240: the game lags at the tick): building the
-- tree, the data provider, Blizzard's ScrollBox laying out and Init-ing the rows, and the last Init again.
U.cost = {}
-- Whether what the kept tree was built from changed (a filter, a slot, the search): ListSoon above.
function U.TreeChanged() return TreeSignature(state.line) ~= treeKept.sig end
local function KeptTree(line)
	local sig = TreeSignature(line)
	if treeKept.sig ~= sig then
		local t0 = debugprofilestop and debugprofilestop()
		treeKept.tree, treeKept.total, treeKept.learned = U.Tree(line)
		if t0 then U.cost.tree = debugprofilestop() - t0 end
		treeKept.sig = sig
		U.treeBuilds = (U.treeBuilds or 0) + 1
	end
	return treeKept.tree, treeKept.total, treeKept.learned
end

U.redraws = 0 -- full list rebuilds, for the harness (one per open)
U.nodes = {}
function U.Redraw(how)
	if not (panel and panel:IsShown()) then return end
	U.redraws = U.redraws + 1
	local line = state.line
	local info = line and P.LineInfo(line)
	local box = panel.box
	-- Which recipes you know is read from Blizzard's window a moment after it opens (Professions.lua ReadLearned):
	-- until then nothing is listed, or the ones you know would show as not learned (review 2026-10-11).
	if line and not P.HasReadLine(line) then
		U.tree, U.nodes = {}, {}
		pcall(box.SetDataProvider, box, CreateTreeDataProvider())
		panel.empty:SetText(("Reading your %s recipes..."):format(info and info.name or ""))
		panel.empty:Show()
		U.HideDetail()
		return
	end
	local tree, total, learned = KeptTree(line)
	U.tree, U.total, U.learned = tree, total, learned
	-- Blizzard's folds, read as ours came up (U.ImportFolds), onto every category of ours
	local import = state.foldImport
	local reveal
	if import and line then
		state.foldImport = nil
		local folds = {}
		for _, g in ipairs(tree) do
			local v = import.map[g.key]
			if v == nil then v = import.rest end
			if v then folds[g.key] = true end
		end
		-- The recipe chosen when ours came up stays in sight (report 20261014-085220: "..."): its category open, the list scrolled to it below.
		reveal = state.selected or BlizzardSelection()
		for _, g in ipairs(tree) do
			for _, e in ipairs(g.entries) do if e.key == reveal then folds[g.key] = nil end end
		end
		state.folded[line] = folds
	end
	local retain = how ~= "replace" and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil
	local t0 = debugprofilestop and debugprofilestop()
	local provider = Provider(tree, line)
	local t1 = debugprofilestop and debugprofilestop()
	pcall(box.SetDataProvider, box, provider, retain)
	if t0 then U.cost.provider, U.cost.fill = t1 - t0, debugprofilestop() - t1 end
	if #tree == 0 then
		if state.search ~= "" then panel.empty:SetText("No recipe matches the search.")
		else panel.empty:SetText(("No %s recipe matches the filters."):format(info and info.name or "")) end
		panel.empty:Show()
	else
		panel.empty:Hide()
	end
	-- The selection: kept while its recipe is in the tree (a folded category keeps it); a recipe not learned yet that
	-- left (learned, filtered) takes its detail with it; else Blizzard's.
	local kept = false
	for _, g in ipairs(tree) do for _, e in ipairs(g.entries) do if e.key == state.selected then kept = true end end end
	if state.selected and not kept then
		if state.selected:sub(1, 2) == "u:" then U.HideDetail() end
		state.selected = nil
	end
	Select(state.selected or BlizzardSelection())
	if reveal and state.selected == reveal and box.ScrollToElementDataByPredicate then
		pcall(box.ScrollToElementDataByPredicate, box, function(node)
			local data = node.GetData and node:GetData()
			return type(data) == "table" and data.entry ~= nil and data.entry.key == reveal
		end, ScrollBoxConstants and ScrollBoxConstants.AlignCenter, 0, ScrollBoxConstants and ScrollBoxConstants.NoScrollInterpolation)
	end
end

local function SearchText()
	local search = recipeList and recipeList.SearchBox
	local text = type(search) == "table" and search.GetText and Plain(Call(search.GetText, search), "string") or ""
	text = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	return text
end

-- Whether the list should show now (never over our docked Recipes window).
function U.Wanted()
	local R = ns.Recipes
	if R and R.TabActive and R.TabActive() then return false end
	return recipeList ~= nil and P.On() and CR.WantUnlearned() and recipeList:IsVisible() and OpenLine() ~= nil or false
end

-- For /spookie profprobe (report 20261013-144622: Unlearned ticked and our list never showed): each part of Wanted,
-- and for a recipe you lack whether Blizzard's form shows it (native detail) and whether our template form drew it.
function U.Why()
	local R = ns.Recipes
	local line = P.OpenLine()
	local info = line and P.LineInfo(line)
	return ("attached %s, module on %s, ticked %s, Blizzard's list visible %s, docked Recipes %s, foreign %s, line %s (%s), data recipes %d, gathering %s -> wanted %s, panel shown %s, rows %d (tree builds %d, reinits %d, list refreshes %d; row Init avg: yours %.2f ms, lacked %.2f ms; last tick: tree %.1f ms, provider %.1f ms, fill %.1f ms, re-Init %.1f ms); detail: our template form %s%s"):format(
		tostring(recipeList ~= nil), tostring(P.On()), tostring(CR.WantUnlearned()), tostring(recipeList ~= nil and recipeList:IsVisible()),
		tostring(R and R.TabActive and R.TabActive() or false), tostring(P.ForeignTradeSkill()), tostring(line), tostring(info and info.name),
		line and #P.Recipes(line) or 0, tostring(info and info.gathering),
		tostring(U.Wanted()), tostring(panel ~= nil and panel:IsShown()), U.nodes and #U.nodes or 0, U.treeBuilds or 0, U.reinits, U.listRefreshes or 0,
		U.rowInits.learned.n > 0 and U.rowInits.learned.ms / U.rowInits.learned.n or 0,
		U.rowInits.lacked.n > 0 and U.rowInits.lacked.ms / U.rowInits.lacked.n or 0,
		U.cost.tree or 0, U.cost.provider or 0, U.cost.fill or 0, U.cost.reinit or 0,
		tostring(detail and (detail.form == false and "refused" or detail.drew)),
		(detail and detail.formError) and (" (" .. detail.formError .. ")") or "") .. "; " .. tostring(U.lastLine or "no recipe you lack clicked") .. U.CategoryShape()
end

-- Whether Forever's categories nest (review 0.90.15: Blizzard builds parent categories and their rank bars from
-- parentCategoryID / hasProgressBar; ours is one level): how many of the open line's categories have a parent or a bar.
function U.CategoryShape()
	local ui = UI()
	local ids = Call(ui.GetAllRecipeIDs)
	local seen, cats, parents, bars = {}, 0, 0, 0
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local info = Call(ui.GetRecipeInfo, Plain(id, "number"))
		local c = type(info) == "table" and Plain(info.categoryID, "number")
		if c and not seen[c] then
			seen[c] = true
			cats = cats + 1
			local ci = Call(ui.GetCategoryInfo, c)
			if type(ci) == "table" then
				if Plain(ci.parentCategoryID, "number") then parents = parents + 1 end
				if Plain(ci.hasProgressBar, "boolean") then bars = bars + 1 end
			end
		end
	end
	return ("; categories %d, with a parent %d, with a rank bar %d"):format(cats, parents, bars)
end

-- Shown or hidden as the setting, Blizzard's list and the open profession say. The rows are built again only when
-- something they show changed (the line, the search, the list newly shown) or force is given (a recipe learned, a
-- setting, a filter): the window's open asks several times (its OnShow, our Filter's, the profession chosen).
-- The folds follow the switch between the two lists (the user, 2026-10-14: "...").
-- Blizzard's categories (its list's provider, every level) by category id: the node and whether it is folded.
local function BlizzardCategories()
	local box = recipeList and recipeList.ScrollBox
	local okP, provider = false, nil
	if box and box.GetDataProvider then okP, provider = pcall(box.GetDataProvider, box) end
	local out = {}
	if not (okP and type(provider) == "table" and provider.GetChildrenNodes) then return out end
	local function Walk(nodes)
		for _, node in ipairs(type(nodes) == "table" and nodes or {}) do
			local data = node.GetData and node:GetData()
			local id = type(data) == "table" and type(data.categoryInfo) == "table" and Plain(data.categoryInfo.categoryID, "number")
			if id then
				out[#out + 1] = { node = node, id = id }
				if node.GetNodes then
					local okK, kids = pcall(node.GetNodes, node)
					if okK then Walk(kids) end
				end
			end
		end
	end
	local okN, nodes = pcall(provider.GetChildrenNodes, provider)
	if okN then Walk(nodes) end
	return out
end

-- Ours shown: Blizzard's folds read, laid onto our categories at the next redraw (a category only ours has - every one
-- of its recipes not learned yet - folds as most of Blizzard's do).
function U.ImportFolds()
	local cats = BlizzardCategories()
	if #cats == 0 then return end
	local map, closed = {}, 0
	for _, c in ipairs(cats) do
		local okC, collapsed = pcall(c.node.IsCollapsed, c.node)
		collapsed = okC and collapsed == true
		map["c" .. c.id] = collapsed
		if collapsed then closed = closed + 1 end
	end
	state.foldImport = { map = map, rest = closed * 2 > #cats }
end

-- Ours hidden (Unlearned unticked): our folds onto Blizzard's categories, then its list laid out once.
function U.ExportFolds()
	local folded = state.line and state.folded[state.line]
	if not folded then return end
	local last
	for _, c in ipairs(BlizzardCategories()) do
		local want = folded["c" .. c.id] == true
		local okC, now = pcall(c.node.IsCollapsed, c.node)
		if okC and (now == true) ~= want then
			pcall(c.node.SetCollapsed, c.node, want, false, true)
			last = c.node
		end
	end
	if last and last.Invalidate then pcall(last.Invalidate, last) end
end

function U.Update(force)
	if not recipeList then return end
	if not U.Wanted() then
		if panel and panel:IsShown() then
			-- Unticked with Blizzard's list in view: it takes our folds (closing the window is not a switch)
			if recipeList:IsVisible() then Guard(U.ExportFolds)() end
			panel:Hide()
			if CR.RelabelFold then CR.RelabelFold() end -- Minimize / Maximize reads Blizzard's list again
		end
		U.HideDetail()
		WatchClicks(false)
		WatchList(false)
		return
	end
	local t0 = debugprofilestop and debugprofilestop()
	local wasShown0 = panel and panel:IsShown()
	U.cost.tree, U.cost.provider, U.cost.fill = 0, 0, 0
	U.UpdateBody(force)
	-- Recorder (2026-11-28: "1-2 s lag when ticking Unlearned"): a slow show writes its parts to chat, for the
	-- probe report's trail - only where SpookieProbe is loaded (the user's own install, never friends').
	if t0 and not wasShown0 and panel and panel:IsShown() then
		local total = debugprofilestop() - t0
		local probe = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("SpookieProbe")
		if total > 150 and probe then
			print(("SpookieUI perf: Unlearned show %.0f ms (tree %.0f, provider %.0f, fill %.0f, rows %d)"):format(
				total, U.cost.tree or 0, U.cost.provider or 0, U.cost.fill or 0, U.nodes and #U.nodes or 0))
		end
	end
end

function U.UpdateBody(force)
	Build()
	local wasShown = panel:IsShown()
	if not wasShown then
		Place()
		Guard(U.ImportFolds)()
	end
	local line, search = OpenLine(), SearchText()
	local changed = not wasShown or line ~= state.line or search ~= state.search
	local how = (wasShown and line == state.line) and "refresh" or "replace"
	if line ~= state.line then
		state.selected = nil
		U.HideDetail()
	end
	state.line, state.search = line, search
	panel:Show()
	WatchClicks(true)
	WatchList(true)
	U.Raise()
	if changed or force then U.Redraw(how) end
	if not wasShown and CR.RelabelFold then CR.RelabelFold() end -- Minimize / Maximize reads ours now
end

-- Typing in Blizzard's search box: one redraw 0.1 s after the last key, not one per key (review 2026-10-11).
local SearchSoon = ns.Debounce(0.1, Guard(function()
	if not (panel and panel:IsShown()) then return end
	local text = SearchText()
	if text == state.search then return end
	state.search = text
	U.Redraw("search")
end), true)

-- Hooks on Blizzard's list (once per frame): shown / hidden with it, its search read.
function U.Attach(rl)
	if type(rl) ~= "table" or type(rl.ScrollBox) ~= "table" or recipeList == rl then return end
	recipeList = rl
	rl:HookScript("OnShow", Guard(function() U.Update() end))
	-- Closed: crafts and bags may change before it opens again, unwatched (WatchList), so the tree is built anew then.
	rl:HookScript("OnHide", Guard(function() if panel then panel:Hide() end U.HideDetail() WatchClicks(false) WatchList(false) U.ForgetTree() end))
	local search = rl.SearchBox
	if type(search) == "table" and search.HookScript then
		search:HookScript("OnTextChanged", function() if panel and panel:IsShown() then SearchSoon() end end)
	end
	-- Another profession shown in the same window: its list (one frame later: Blizzard's callback order is not fixed).
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("Professions.ProfessionSelected", function()
			C_Timer.After(0, Guard(U.Update))
		end, U)
	end
	U.Update()
end

function U.Panel() return panel end
function U.Attached() return recipeList end
-- docs/harness/profs1011.lua: the list and the detail made again on its stand-ins for Blizzard's ScrollBox and form.
function U.ForgetFramesForTest()
	if panel then panel:Hide() end
	if detail then detail:Hide() end
	panel, detail = nil, nil
	U.ForgetTree()
	state.selected, state.line = nil, nil
end
function U.List() return panel and panel.box end

-- For /spookie profprobe: where ours sit against Blizzard's frames they cover.
function U.Levels()
	if not recipeList then return "not attached" end
	local box = recipeList.ScrollBox
	local page = CraftingPage()
	return ("list %s %s level %s (Blizzard's list top %d), detail %s level %s (form top %d)"):format(
		tostring(panel and panel:IsShown()), tostring(panel and panel:GetFrameStrata()), tostring(panel and panel:GetFrameLevel()),
		math.max(TopLevel(recipeList, 1), TopLevel(box, 3), TopLevel(box.ScrollTarget, 2)),
		tostring(detail and detail:IsShown()), tostring(detail and detail:GetFrameLevel()),
		TopLevel(page and page.SchematicForm, 3))
end

-- A recipe learned, a trainer's skill read, the module or a setting changed: the rows again.
P.Listen("learned", function()
	U.ForgetTree()
	if panel and panel:IsShown() then
		U.Update(true)
		-- the client lists the new recipe a moment later: built again then (ListSoon), or after 1 s if no rebuild came
		U.learnPending = true
		C_Timer.After(1, Guard(function()
			if U.learnPending and panel and panel:IsShown() then U.learnPending = nil U.ForgetTree() U.Redraw("refresh") end
		end))
	end
end)
P.Listen("trainerSeen", function() U.ForgetTree() if panel and panel:IsShown() then U.Redraw("refresh") end end)
P.Listen("refresh", function() U.ForgetTree() U.Update(true) end)
-- Blizzard's form shows another recipe: our chosen row on it, unless a recipe not learned yet is open in our detail.
P.Listen("recipeSelected", function()
	if not (panel and panel:IsShown()) then return end
	if detail and detail:IsShown() then return end
	Select(BlizzardSelection())
end)

-- Blizzard_Professions loaded before SpookieUI (a /reload with the window open): Recipes.lua's R.Hook ran CR.Hook while
-- this file was not loaded yet, so the list is attached here.
do
	local pf = _G.ProfessionsFrame
	local page = type(pf) == "table" and pf.CraftingPage
	local rl = type(page) == "table" and page.RecipeList
	if type(rl) == "table" then Guard(U.Attach)(rl) end
end
