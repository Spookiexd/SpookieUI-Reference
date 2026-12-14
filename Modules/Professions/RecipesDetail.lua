-- Professions > Recipes window: the detail well and its parts (docs/mockups/professions-recipes-v2.html, spec "Detail
-- well", "Where plate", "Gathering tab"; stills professions-recipes-v2*.png). The well sits at 298, 58 (369 x 530):
-- the profession's card art inside common-insideframe. A detail is one stack, each part under the one before (never a
-- fixed y), 12 inside the well:
--   * head (12): a 42 item button (quality line) and the name, up to three 11 lines 15 apart (a crate, a rank; a recipe's
--     head is Blizzard's form since 0.91.7, below);
--   * reagents (88), facts: a recipe's (0.91.7, below);
--   * the plate (a crate's hand-in, a rank's trainers), 12 under: a title ("Where to learn it") + rule, then one plate to the well's bottom (at least 200
--     high): the profession's card art at 0.55, a warm light behind the NPC darkening to the right, a 1-unit gold edge.
--     The NPC stands in the model area (148 wide, the plate's top to its 44 nameplate: name 13 gold, "Vendor · Zone"
--     10); places at x 160, 177 wide, 40 per row, at most 4 then "n more places" (tooltip lists them): kind 12 gold,
--     price / chance 11 at the right, "Name · Zone" 11. Clicking a place chooses it (the gold bar slides 140 ms; the
--     NPC changes only when it is another one). Guide me 96 x 22 at its bottom right, disabled with the reason in its
--     tooltip.
-- 0.91.7 (report 20261014-050738: "..."): a recipe's detail is Blizzard's crafting form as Unlearned.lua copies it -
--   * head (form): the round output ring (ProfessionsOutputButtonTemplate) at 4 / -4, the name in GameFontHighlightMed2
--     14 right of it in the item's quality colour, under it "Requires Leatherworking (90)" (ITEM_MIN_SKILL, red while
--     your skill is lower) and how many it makes on the ring (its Count) - no item type line, no stats, no gear comparison;
--   * reagents: "Reagents:" (PROFESSIONS_REAGENT_CONTAINER_LABEL) and Blizzard's slots (ProfessionsReagentSlotBaseTemplate,
--     the basic reagent's look: SetModifyingRequired(false)) "0/8 Medium Leather", rows of two from left to right,
--     then down (0.91.9, report 20261014-060551: "...");
--   * facts: the Profit line alone (the skill line and its band went: the head says what it needs);
--   * learn: "Learned from:" and a line per place in small white text, wrapped (never cut), the chosen one under
--     Blizzard's selected bar (one bar, sliding 140 ms to the chosen line); a click chooses; Guide me (the well's bottom
--     right) goes to the chosen one; lines that would reach Guide me go to "n more places";
--   * the chosen place's NPC under the lines (0.91.9, the same report: "show the model of the npc again, mob that drops
--     it or the vendor who sells it"): the model in the well's bottom left, at most MODEL_H high and as high as the room
--     left (none under MODEL_MIN), its name under it; no NPC (a trainer set, a world drop, the other side's), no model.
-- The plate below ("where") stays for the crates' hand-in and a rank's trainers.
-- The model: one PlayerModel per window (a child of the content layer, over whichever detail shows), framed by
-- UI/ModelFit.lua (whole body, 8% margin), faced once; it never turns by itself. A new NPC: out 120 ms ease-in, in
-- 200 ms from 6 left after 90; Reduce motion or combat: at once.
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local L = ns.RecipesList
local Motion = ns.Motion
local Guard = ns.Guard("recipes detail")
local Plain, Call = P.Plain, P.Call

local D = {}
ns.RecipesDetail = D

D.WELL = { x = 298, y = 58, w = 369, h = 530 }
D.PAD = 12
D.INNER = D.WELL.w - 2 * D.PAD -- 345
D.HEAD_Y, D.REAGENTS_Y = 12, 88
-- Blizzard's reagent slots (ProfessionsReagentSlotBaseTemplate 180 x 50, 5 apart), two to a row in the well.
D.REAGENT_ROW, D.REAGENT_COL, D.REAGENT_GAP, D.REAGENT_PER_ROW, D.MAX_REAGENTS = 55, 172, 5, 2, 8
D.LEARN_MAX = 4
D.PLATE_MIN, D.NAMEPLATE_H, D.MODEL_W = 200, 44, 148
-- The model's own height, the same on every recipe (the plate's PLATE_MIN less its nameplate): it stands on the
-- nameplate, centred, so one NPC is framed alike whatever height the plate takes (report 2026-10-11: a recipe with
-- more reagents made the plate taller and the same NPC smaller).
D.MODEL_H = D.PLATE_MIN - D.NAMEPLATE_H
-- The learn section's model: no lower than MODEL_MIN (else none), its name NPC_NAME_H under it.
D.MODEL_MIN, D.NPC_NAME_H = 80, 18
D.PLACES_X, D.PLACES_W, D.PLACE_H, D.MAX_PLACES = 160, 177, 40, 4
D.MODEL_FACING = 0.45
local DOT = " \194\183 "
local MODEL_OUT, MODEL_IN, MODEL_DELAY, MODEL_SHIFT = 0.12, 0.2, 0.09, 6
local SLIDE = 0.14

local function EaseIn(t) return t * t * t end
local function Color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local Hex = P.Hex
D.Hex = Hex

-- Blizzard's grey and light red as text codes.
local GREY = function(text) return Hex(P.COLOR.DISABLED) .. text .. "|r" end
local LRED = function(text) return Hex(P.COLOR.LIGHT_RED) .. text .. "|r" end
local GREEN = function(text) return Hex(P.COLOR.GREEN) .. text .. "|r" end
local WHITE = function(text) return Hex(P.COLOR.HIGHLIGHT) .. text .. "|r" end
D.GREY, D.LRED, D.GREEN, D.WHITE = GREY, LRED, GREEN, WHITE

--------------------------------------------------------------------------------
-- Shared pieces
--------------------------------------------------------------------------------

-- A 9-slice of an atlas (common-insideframe: corners of `corner` units from `px` source pixels), built from the
-- atlas's file and texture coordinates; a 1-unit gold edge when the atlas is missing.
function D.Nine(frame, atlas, corner, px, layer)
	local name = L.AtlasName(atlas)
	local info = name and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	local pieces = {}
	if type(info) == "table" and info.file and info.width and info.width > 0 then
		local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
		local cx, cy = (r - l) * px / info.width, (b - t) * px / info.height
		local xs = { l, l + cx, r - cx, r }
		local ys = { t, t + cy, b - cy, b }
		for row = 1, 3 do
			for col = 1, 3 do
				local tex = frame:CreateTexture(nil, layer or "BORDER")
				tex:SetTexture(info.file)
				tex:SetTexCoord(xs[col], xs[col + 1], ys[row], ys[row + 1])
				if col == 1 then tex:SetPoint("LEFT", frame, "LEFT") tex:SetWidth(corner)
				elseif col == 3 then tex:SetPoint("RIGHT", frame, "RIGHT") tex:SetWidth(corner)
				else tex:SetPoint("LEFT", frame, "LEFT", corner, 0) tex:SetPoint("RIGHT", frame, "RIGHT", -corner, 0) end
				if row == 1 then tex:SetPoint("TOP", frame, "TOP") tex:SetHeight(corner)
				elseif row == 3 then tex:SetPoint("BOTTOM", frame, "BOTTOM") tex:SetHeight(corner)
				else tex:SetPoint("TOP", frame, "TOP", 0, -corner) tex:SetPoint("BOTTOM", frame, "BOTTOM", 0, corner) end
				if col == 2 and row == 2 then tex:Hide() end -- the middle stays open: the art shows through
				pieces[#pieces + 1] = tex
			end
		end
		return pieces
	end
	for _, spec in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
		local e = frame:CreateTexture(nil, layer or "BORDER")
		e:SetColorTexture(0.6, 0.48, 0.25, 0.7)
		e:SetPoint(spec[1]) e:SetPoint(spec[2])
		if spec[3] == "h" then e:SetHeight(1) else e:SetWidth(1) end
		pieces[#pieces + 1] = e
	end
	return pieces
end

-- A section title: 12 gold text + Blizzard's shop-list-rule to the right edge.
function D.Title(parent, text, width)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	fs:SetPoint("TOPLEFT", 0, 0)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	local rule = parent:CreateTexture(nil, "ARTWORK")
	rule:SetHeight(8)
	rule:SetPoint("LEFT", fs, "RIGHT", 8, -1)
	rule:SetPoint("RIGHT", parent, "TOPLEFT", width or D.INNER, -7)
	L.SetAtlasOr(rule, "shop-list-rule", 0.6, 0.48, 0.25, 0.4)
	rule:SetAlpha(0.8)
	fs.rule = rule
	return fs
end

local function Font(parent, template, x, y, width, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", template)
	fs:SetPoint("TOPLEFT", x, -y)
	if width then fs:SetWidth(width) end
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end
D.Font = Font

-- A Blizzard red button (SharedButtonSmallTemplate, Camelot's art), UIPanelButtonTemplate where it is missing.
function D.Button(parent, text, width)
	local ok, b = pcall(CreateFrame, "Button", nil, parent, "SharedButtonSmallTemplate")
	if not ok or type(b) ~= "table" then b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate") end
	b:SetSize(width or 96, 22)
	b:SetText(text)
	b:SetMotionScriptsWhileDisabled(true) -- a disabled button still says why
	return b
end

function D.ItemIcon(id)
	local icon = id and C_Item and C_Item.GetItemIconByID and Call(C_Item.GetItemIconByID, id)
	if type(icon) == "number" or type(icon) == "string" then return icon end
	return 134400
end

function D.HaveCount(id)
	if ns.Bags and ns.Bags.Count then return ns.Bags.Count(id) or 0 end
	local n = C_Item and C_Item.GetItemCount and Plain(Call(C_Item.GetItemCount, id, false, false, true), "number")
	return n or 0
end

local function TextHeight(fs)
	local h = Plain(fs:GetStringHeight(), "number")
	return (h and h > 0) and h or 12
end

--------------------------------------------------------------------------------
-- Item facts (the head's lines)
--------------------------------------------------------------------------------

-- Items the window drew before the client had them (the name, the stats, the arrow wait on them): one redraw when
-- GET_ITEM_INFO_RECEIVED answers one of these, once per item and session (rulebook "Ask for data once": an item that
-- never resolves never brings a redraw loop).
-- GET_ITEM_INFO_RECEIVED is listened to only while the window shows and something waits (plan 2026-10-12 Task 28):
-- D.onWait (Recipes.lua) hears of a new wait.
local waiting, answered = {}, {}
function D.Wait(itemID)
	if not itemID or answered[itemID] or waiting[itemID] then return end
	waiting[itemID] = true
	if D.onWait then D.onWait() end
end
function D.Answered(itemID)
	if not (itemID and waiting[itemID]) then return false end
	waiting[itemID], answered[itemID] = nil, true
	return true
end
-- prune: waits the client answered while the window was closed (nothing listened then) are done, as the window opens
-- (its first draw has them); never from the event itself, where a pruned item's own answer would bring no redraw.
function D.Waiting(prune)
	if prune and C_Item and C_Item.IsItemDataCachedByID then
		for itemID in pairs(waiting) do
			if Plain(Call(C_Item.IsItemDataCachedByID, itemID), "boolean") then waiting[itemID], answered[itemID] = nil, true end
		end
	end
	return next(waiting) ~= nil
end


-- { name, quality, link, slot ("Shoulder"), subType ("Leather"), itemType, gear, req } for an item (nil fields while the
-- client has not loaded it; the data's name and quality meanwhile). Its stats are the item's tooltip's (0.91.7).
function D.ItemFacts(itemID)
	local out = {}
	local data = itemID and P.Item(itemID)
	out.name, out.quality = data and data.name, data and data.quality
	if not (itemID and C_Item and C_Item.GetItemInfo) then return out end
	local name, link, quality, _, req, itemType, subType, _, equipLoc = Call(C_Item.GetItemInfo, itemID)
	name, link = Plain(name, "string"), Plain(link, "string")
	if not name then D.Wait(itemID) return out end
	-- The data's name and quality first (Forever's own ItemSparse), the client's where the data has none.
	out.name, out.quality, out.link = out.name or name, out.quality or Plain(quality, "number"), link
	out.req, out.itemType, out.subType = Plain(req, "number") or 0, Plain(itemType, "string"), Plain(subType, "string")
	equipLoc = Plain(equipLoc, "string")
	out.gear = ns.Gear and ns.Gear.IsGear and equipLoc and ns.Gear.IsGear(equipLoc) or false
	out.slot = equipLoc and equipLoc ~= "" and Plain(_G[equipLoc], "string") or nil
	return out
end


--------------------------------------------------------------------------------
-- One detail frame (two per window: a selection cross-fades the parts that changed)
--------------------------------------------------------------------------------

local function NewHead(d)
	local h = CreateFrame("Frame", nil, d)
	h:SetSize(D.INNER, 66)
	h:SetPoint("TOPLEFT", D.PAD, -D.HEAD_Y)
	h.btn = L.ItemButton(h, 42)
	h.btn:SetPoint("TOPLEFT", 0, -2)
	h.name = Font(h, "GameFontNormalMed3", 54, 2, D.INNER - 56)
	h.name.cutWithTip = true
	h.lines = {}
	for i = 1, 3 do
		h.lines[i] = Font(h, "GameFontHighlightSmall2", 54, 7 + i * 15, D.INNER - 56)
		h.lines[i].cutWithTip = true
	end
	-- Blizzard's form head (spec.form): the round output ring, made once.
	local ok, out = pcall(CreateFrame, "Button", nil, h, "ProfessionsOutputButtonTemplate")
	if not (ok and type(out) == "table") then
		out = CreateFrame("Button", nil, h)
	end
	if type(rawget(out, "Icon")) ~= "table" then
		out.Icon = out:CreateTexture(nil, "ARTWORK")
		out.Icon:SetAllPoints()
	end
	if type(rawget(out, "Count")) ~= "table" then
		out.Count = out:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
		out.Count:SetPoint("BOTTOMRIGHT", -4, 4)
	end
	out:SetSize(47, 47)
	out:SetPoint("TOPLEFT", 4, -4)
	out:SetScript("OnClick", nil)
	out:EnableMouse(false) -- the head's own tooltip (below) answers over it
	out:Hide()
	h.out = out
	-- The item's own tooltip on the icon and name.
	h:EnableMouse(true)
	h:SetScript("OnEnter", Guard(function(self)
		if not self.itemID then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:Show()
	end))
	h:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	return h
end

-- spec: { icon, quality, arrow, red, dim, count, name, nameColor, lines = { text, ... }, itemID, form }
-- form: Blizzard's crafting form head (a recipe): the round output ring, the name in GameFontHighlightMed2, the lines
-- small under it.
local NAME_FONT = rawget(_G, "GameFontHighlightMed2") and "GameFontHighlightMed2" or "GameFontNormalMed3"
function D.PaintHead(d, spec)
	local h = d.head
	local form = spec.form and true or false
	h.btn:SetShown(not form)
	h.out:SetShown(form)
	h.name:ClearAllPoints()
	if form then
		local icon = spec.icon or 134400
		if SetItemButtonTexture then pcall(SetItemButtonTexture, h.out, icon) end
		-- Build 70755: SetItemButtonTexture resets the icon's tex coords to 0-1; CircularGiantItemButtonTemplate's crop back.
		if type(h.out.Icon) == "table" then h.out.Icon:SetTexture(icon) h.out.Icon:SetTexCoord(0.078125, 0.921875, 0.078125, 0.921875) end
		-- How many it makes on the ring, as Professions.SetupOutputIconCommon writes it.
		local many = (spec.count or 1) > 1
		if type(h.out.Count) == "table" then h.out.Count:SetText(many and tostring(spec.count) or "") end
		if type(h.out.CountShadow) == "table" then h.out.CountShadow:SetShown(many) end
		if SetItemButtonQuality and spec.quality then pcall(SetItemButtonQuality, h.out, spec.quality, spec.itemID) end
		h.name:SetFontObject(NAME_FONT)
		h.name:SetPoint("TOPLEFT", h.out, "TOPRIGHT", 14, -6)
		h.name:SetWidth(D.INNER - 70)
	else
		h.btn:Set({ icon = spec.icon, quality = spec.quality, arrow = spec.arrow, red = spec.red, dim = spec.dim, count = spec.count })
		h.name:SetFontObject("GameFontNormalMed3")
		h.name:SetPoint("TOPLEFT", 54, -2)
		h.name:SetWidth(D.INNER - 56)
	end
	h.name:SetText(spec.name or "")
	Color(h.name, spec.nameColor or P.QualityColor(spec.quality))
	for i, fs in ipairs(h.lines) do
		fs:ClearAllPoints()
		if form then
			fs:SetFontObject("GameFontHighlightSmall")
			fs:SetPoint("TOPLEFT", h.name, "BOTTOMLEFT", 0, -5 - (i - 1) * 14)
			fs:SetWidth(D.INNER - 70)
		else
			fs:SetFontObject("GameFontHighlightSmall2")
			fs:SetPoint("TOPLEFT", 54, -(7 + i * 15))
			fs:SetWidth(D.INNER - 56)
		end
		fs:SetText(spec.lines and spec.lines[i] or "")
		fs:SetTextColor(1, 1, 1)
	end
	h.itemID = spec.itemID
	h:Show()
	d.sig.head = spec.sig
end

local function NewReagents(d)
	local g = CreateFrame("Frame", nil, d)
	g:SetSize(D.INNER, 20 + math.ceil(D.MAX_REAGENTS / D.REAGENT_PER_ROW) * D.REAGENT_ROW)
	g.title = g:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	g.title:SetPoint("TOPLEFT", 0, 0)
	g.title:SetJustifyH("LEFT")
	g.slots = {}
	for i = 1, D.MAX_REAGENTS do
		local ok, slot = pcall(CreateFrame, "Frame", nil, g, "ProfessionsReagentSlotBaseTemplate")
		if not (ok and type(slot) == "table" and type(rawget(slot, "Button")) == "table" and type(rawget(slot, "Name")) == "table") then
			slot = CreateFrame("Frame", nil, g)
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
		slot:SetSize(D.REAGENT_COL - D.REAGENT_GAP, D.REAGENT_ROW - D.REAGENT_GAP)
		-- Blizzard's slots 5 apart from 1 / -20, two to a row: left to right, then down.
		local col, row = (i - 1) % D.REAGENT_PER_ROW, math.floor((i - 1) / D.REAGENT_PER_ROW)
		slot:SetPoint("TOPLEFT", 1 + col * D.REAGENT_COL, -20 - row * D.REAGENT_ROW)
		-- The basic reagent's look (ProfessionsReagentSlotMixin:Init -> SetModifyingRequired(false): UI-Quickslot2), never
		-- SetItemButtonQuality's bag frame (the thick silver frames of report 20261014-035622).
		local button = slot.Button
		if button.SetModifyingRequired then pcall(button.SetModifyingRequired, button, false) end
		if type(button.IconBorder) == "table" and button.IconBorder.Hide then button.IconBorder:Hide() end
		button:SetScript("OnEnter", Guard(function(self)
			if not slot.itemID then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(slot.itemID)
			GameTooltip:Show()
		end))
		button:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
		button:SetScript("OnClick", Guard(function()
			if slot.itemID and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink and C_Item and C_Item.GetItemInfo then
				local _, link = C_Item.GetItemInfo(slot.itemID)
				if link then ChatEdit_InsertLink(link) end
			end
		end))
		slot:Hide()
		g.slots[i] = slot
	end
	g.none = Font(g, "GameFontDisableSmall", 1, 22)
	g.none:SetText(NONE or "None")
	return g
end

-- A reagent's text as Blizzard's slot writes it (TRADESKILL_REAGENT_COUNT "%s/%d", then the name) and whether you have
-- enough (white; else DISABLED_REAGENT_COLOR, Blizzard's reagent grey).
function D.ReagentText(have, need, name)
	return ("%s %s"):format((TRADESKILL_REAGENT_COUNT or "%s/%d"):format(have, need), name or ""), have >= need
end

-- reagents: { { id, n } }; y: the section's top in the detail. Returns where the next part starts.
function D.PaintReagents(d, y, reagents)
	local g = d.reagents
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	local count = math.min(#reagents, D.MAX_REAGENTS)
	local more = #reagents - count
	local label = PROFESSIONS_REAGENT_CONTAINER_LABEL or "Reagents:"
	g.title:SetText(more > 0 and (label .. " " .. GREY(("(%d more in Blizzard's window)"):format(more))) or label)
	local sig = {}
	for i, slot in ipairs(g.slots) do
		local r = i <= count and reagents[i] or nil
		slot:SetShown(r ~= nil)
		slot.itemID = r and r.id or nil
		if r then
			local have = D.HaveCount(r.id)
			local icon = D.ItemIcon(r.id)
			if SetItemButtonTexture then pcall(SetItemButtonTexture, slot.Button, icon) end
			if type(slot.Button.Icon) == "table" then slot.Button.Icon:SetTexture(icon) end
			local text, enough = D.ReagentText(have, r.n, S.ItemName(r.id))
			slot.Name:SetText(text)
			Color(slot.Name, enough and P.COLOR.HIGHLIGHT or P.COLOR.REAGENT_SHORT)
			sig[#sig + 1] = r.id .. "x" .. r.n .. "h" .. have
		end
	end
	g.none:SetShown(count == 0)
	g:Show()
	d.sig.reagents = table.concat(sig, ",")
	local rows = math.max(1, math.ceil(count / D.REAGENT_PER_ROW))
	return y + 20 + rows * D.REAGENT_ROW + 4
end

local function NewFacts(d)
	local g = CreateFrame("Frame", nil, d)
	g:SetSize(D.INNER, 16)
	g.profitLabel = Font(g, "GameFontNormalSmall", 0, 1)
	g.profitLabel:SetText("Profit:")
	g.profit = Font(g, "GameFontHighlightSmall", 44, 1, 290)
	g.profitHit = CreateFrame("Frame", nil, g)
	g.profitHit:SetPoint("TOPLEFT", 0, 2)
	g.profitHit:SetSize(220, 16)
	g.profitHit:EnableMouse(true)
	g.profitHit:SetScript("OnEnter", Guard(function(self)
		if self.recipe and ns.ProfessionProfit then ns.ProfessionProfit.Tooltip(self, self.recipe) end
	end))
	g.profitHit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	return g
end

-- The Profit line (an item that sells, priced; a bind-on-pickup output sells to nobody but a vendor - still shown when
-- it has a price). Returns where the next part starts.
function D.PaintFacts(d, y, recipe)
	local g = d.facts
	local Profit = ns.ProfessionProfit
	local result = Profit and recipe.item and Profit.For(recipe)
	local item = recipe.item and P.Item(recipe.item)
	local show = result and result.profit ~= nil and not (item and item.bop)
	if not show then g:Hide() d.sig.facts = nil return y end
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	g.profitHit.recipe = recipe
	local text, c = Profit.ValueText(result, true)
	g.profit:SetText(Hex(c) .. text .. "|r " .. GREY("per craft"))
	g:Show()
	d.sig.facts = recipe.spell .. ":" .. text
	return y + 20
end

--------------------------------------------------------------------------------
-- The plate: where to learn it (or train it, or hand it in)
--------------------------------------------------------------------------------

local function NewPlace(plate, i)
	local r = CreateFrame("Button", nil, plate.places)
	r:SetSize(D.PLACES_W, D.PLACE_H - 2)
	r:SetPoint("TOPLEFT", 0, -(i - 1) * D.PLACE_H)
	r.hover = r:CreateTexture(nil, "HIGHLIGHT")
	r.hover:SetPoint("TOPLEFT", -4, 0)
	r.hover:SetPoint("BOTTOMRIGHT", 2, 0)
	L.SetAtlasOr(r.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
	r.hover:SetAlpha(0.45)
	r.kind = Font(r, "GameFontNormal", 4, 6, 110)
	r.right = Font(r, "GameFontHighlightSmall2", D.PLACES_W - 86, 7, 82, "RIGHT")
	r.who = Font(r, "GameFontHighlightSmall2", 4, 22, D.PLACES_W - 8)
	r.who.cutWithTip = true
	r:SetScript("OnClick", Guard(function(self) if plate.onChoose then plate.onChoose(self.index) end end))
	r:SetScript("OnEnter", Guard(function(self)
		local place = self.place
		if not place then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(place.label or "", 1, 1, 1)
		if place.longText then GameTooltip:AddLine(place.longText, nil, nil, nil, true) end
		if place.why and not place.guidable then GameTooltip:AddLine(place.why, P.COLOR.DISABLED[1], P.COLOR.DISABLED[2], P.COLOR.DISABLED[3], true) end
		GameTooltip:Show()
	end))
	r:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	return r
end

local function NewPlate(d)
	local w = CreateFrame("Frame", nil, d)
	w:SetSize(D.INNER, D.PLATE_MIN + 18)
	w.title = D.Title(w, "Where to learn it")
	local plate = CreateFrame("Frame", nil, w)
	plate:SetPoint("TOPLEFT", 0, -18)
	plate:SetPoint("TOPRIGHT", 0, -18)
	plate:SetHeight(D.PLATE_MIN)
	plate:SetClipsChildren(true)
	w.plate = plate
	plate.bg = plate:CreateTexture(nil, "BACKGROUND", nil, -2)
	plate.bg:SetAllPoints()
	plate.bg:SetColorTexture(0.043, 0.031, 0.024, 1)
	-- The profession's card art, cut to its illustration (the card's lower part) at 0.55.
	local art = CreateFrame("Frame", nil, plate)
	art:SetAllPoints()
	plate.artHost = art
	plate.art = art:CreateTexture(nil, "BACKGROUND", nil, 1)
	plate.art:SetSize(520, 700)
	plate.art:SetPoint("BOTTOMLEFT", plate, "BOTTOMLEFT", -150, -174)
	plate.art:SetAlpha(0.55)
	-- A warm light behind the NPC, darkening to the right (behind the places).
	plate.warm = art:CreateTexture(nil, "BORDER")
	plate.warm:SetPoint("TOPLEFT")
	plate.warm:SetPoint("BOTTOMLEFT")
	plate.warm:SetWidth(170)
	plate.warm:SetColorTexture(1, 1, 1, 1)
	if plate.warm.SetGradient and CreateColor then plate.warm:SetGradient("HORIZONTAL", CreateColor(1, 0.84, 0.59, 0.10), CreateColor(1, 0.84, 0.59, 0)) else plate.warm:SetColorTexture(1, 0.84, 0.59, 0.05) end
	plate.fade = art:CreateTexture(nil, "BORDER", nil, 1)
	plate.fade:SetPoint("TOPLEFT", plate, "TOPLEFT", 131, 0)
	plate.fade:SetPoint("BOTTOMLEFT", plate, "BOTTOMLEFT", 131, 0)
	plate.fade:SetWidth(49)
	plate.fade:SetColorTexture(1, 1, 1, 1)
	if plate.fade.SetGradient and CreateColor then plate.fade:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0.62)) else plate.fade:SetColorTexture(0, 0, 0, 0.3) end
	plate.dark = art:CreateTexture(nil, "BORDER", nil, 1)
	plate.dark:SetPoint("TOPLEFT", plate.fade, "TOPRIGHT")
	plate.dark:SetPoint("BOTTOMRIGHT")
	plate.dark:SetColorTexture(0, 0, 0, 0.68)
	-- The nameplate at the model's foot.
	local np = CreateFrame("Frame", nil, plate)
	np:SetSize(D.MODEL_W, D.NAMEPLATE_H)
	np:SetPoint("BOTTOMLEFT")
	np:SetFrameLevel(plate:GetFrameLevel() + 6) -- over the model
	np.back = np:CreateTexture(nil, "BACKGROUND")
	np.back:SetAllPoints()
	np.back:SetColorTexture(1, 1, 1, 1)
	if np.back.SetGradient and CreateColor then np.back:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.6), CreateColor(0, 0, 0, 0)) else np.back:SetColorTexture(0, 0, 0, 0.4) end
	np.rule = np:CreateTexture(nil, "ARTWORK")
	np.rule:SetPoint("TOPLEFT", 12, -2)
	np.rule:SetPoint("TOPRIGHT", -12, -2)
	np.rule:SetHeight(6)
	L.SetAtlasOr(np.rule, "shop-list-rule", 0.6, 0.48, 0.25, 0.4)
	np.rule:SetAlpha(0.7)
	np.name = Font(np, "GameFontNormalMed1", 4, 11, D.MODEL_W - 8, "CENTER")
	np.name.cutWithTip = true
	np.sub = Font(np, "GameFontHighlightSmall", 4, 28, D.MODEL_W - 8, "CENTER")
	np.sub:SetAlpha(0.75)
	np.sub.cutWithTip = true
	plate.nameplate = np
	-- Places (or the hand-in's lines) beside the model.
	plate.places = CreateFrame("Frame", nil, plate)
	plate.places:SetPoint("TOPLEFT", D.PLACES_X, -8)
	plate.places:SetSize(D.PLACES_W, D.MAX_PLACES * D.PLACE_H)
	plate.places:SetFrameLevel(plate:GetFrameLevel() + 6)
	plate.bar = plate.places:CreateTexture(nil, "BACKGROUND")
	plate.bar:SetSize(D.PLACES_W + 6, D.PLACE_H - 2)
	L.SetAtlasOr(plate.bar, "professions_recipe_active", 1, 0.82, 0, 0.18)
	plate.bar:SetAlpha(0.9)
	plate.rows = {}
	for i = 1, D.MAX_PLACES do plate.rows[i] = NewPlace(plate, i) end
	plate.more = CreateFrame("Frame", nil, plate.places)
	plate.more:SetSize(D.PLACES_W, 14)
	plate.more:SetPoint("TOPLEFT", 4, -(D.MAX_PLACES * D.PLACE_H + 2))
	plate.more.text = Font(plate.more, "GameFontDisableSmall", 0, 0, D.PLACES_W)
	plate.more:EnableMouse(true)
	plate.more:SetScript("OnEnter", Guard(function(self)
		if not self.names then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.text:GetText() or "", 1, 1, 1)
		for _, line in ipairs(self.names) do GameTooltip:AddLine(line, 1, 1, 1) end
		GameTooltip:Show()
	end))
	plate.more:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	-- Lines (the hand-in plate: Camp, Waiting, Next buy).
	plate.lines = {}
	for i = 1, 3 do
		local label = Font(plate.places, "GameFontNormal", 4, (i - 1) * 40, 170)
		local text = Font(plate.places, "GameFontHighlightSmall2", 4, (i - 1) * 40 + 16, D.PLACES_W - 8)
		text.cutWithTip = true
		plate.lines[i] = { label = label, text = text }
	end
	plate.guide = D.Button(plate, "Guide me", 96)
	plate.guide:SetPoint("BOTTOMRIGHT", -8, 8)
	plate.guide:SetFrameLevel(plate:GetFrameLevel() + 8)
	plate.edges = D.Nine(plate, "common-insideframe", 10, 24, "OVERLAY")
	w.modelArea = CreateFrame("Frame", nil, plate) -- where the window's one model stands (R places it here)
	w.modelArea:SetPoint("TOPLEFT")
	w.modelArea:SetPoint("BOTTOMLEFT", 0, D.NAMEPLATE_H)
	w.modelArea:SetWidth(D.MODEL_W)
	return w
end

-- One place of a source option, as the plate lists it: { label, right, who, npc, dim, guidable, why, option, longText }.
function D.PlacesOf(options, limitTrainers)
	local out = {}
	for _, option in ipairs(options or {}) do
		local label = option.kind == "hint" and (S.HINT_LABEL[option.code or 0] or "Source") or S.KIND_LABEL[option.kind] or "Source"
		local npcs = option.npcs or {}
		if #npcs == 0 then
			local who
			if option.kind == "world" then who = "Any mob near its level"
			elseif option.kind == "ah" then who = option.price and "Bought from players" or "No price in your scans yet"
			elseif option.kind == "quest" then who = S.LongText(option):gsub("^Quest" .. DOT, "")
			else who = "Where not known yet" end
			out[#out + 1] = { label = label, right = option.kind == "ah" and option.price and P.Money(option.price) or nil, who = who,
				noPlace = true, option = option, guidable = false, why = option.why, longText = S.LongText(option) }
		else
			local max = (option.kind == "trainer" and limitTrainers) and 3 or #npcs
			for i = 1, math.min(#npcs, max) do
				local npc = npcs[i]
				local right
				if option.kind == "drop" then right = S.Percent(option.chance or 0)
				elseif option.kind == "trainer" then right = (option.cost or 0) > 0 and P.Money(option.cost) or nil
				elseif option.kind == "vendor" then
					local favor, price = npc.favor or option.favor, npc.price or option.price
					-- A Waylaid Crates camp vendor: Favor with its icon (Crates.lua), not the item's copper price.
					local C = ns.RecipesCrates
					if (favor or 0) > 0 then right = C and C.Favor and C.Favor(favor, 11) or S.FavorText(favor)
					else right = (price or 0) > 0 and P.Money(price) or nil end
				end
				local guidable = S.HasPlace(npc) and not option.other
				local why = option.other and option.why or (not S.HasPlace(npc) and ((npc.zone and ("In " .. npc.zone .. ": ") or "") .. "no place on the map is known.") or nil)
				out[#out + 1] = { label = label .. ((option.kind == "vendor" and npc.limited) and (" " .. GREY("limited")) or ""), right = right,
					who = npc.name, zone = npc.zone, npc = npc, dim = option.other, guidable = guidable, why = why, option = option,
					longText = S.PlaceText(npc, option) }
			end
		end
	end
	return out
end

local function PaintPlaces(plate, places, selected, animate)
	plate.places:Show()
	for _, line in ipairs(plate.lines) do line.label:Hide() line.text:Hide() end
	for i, r in ipairs(plate.rows) do
		local place = places[i]
		r:SetShown(place ~= nil)
		r.index, r.place = i, place
		if place then
			r.kind:SetText(place.label)
			Color(r.kind, place.dim and P.COLOR.DISABLED or P.COLOR.NORMAL)
			r.right:SetText(place.right or "")
			Color(r.right, place.dim and P.COLOR.DISABLED or P.COLOR.HIGHLIGHT)
			local who = place.who or ""
			if place.zone then who = who .. GREY(DOT .. place.zone .. (place.dim and place.npc and (" (" .. (S.SIDE_NAME[place.npc.side] or "other side") .. ")") or "")) end
			r.who:SetText(who)
			Color(r.who, place.dim and P.COLOR.DISABLED or P.COLOR.HIGHLIGHT)
		end
	end
	local extra = #places - D.MAX_PLACES
	plate.more:SetShown(extra > 0)
	if extra > 0 then
		plate.more.text:SetText(("%d more places"):format(extra))
		local names = {}
		for i = D.MAX_PLACES + 1, #places do names[#names + 1] = (places[i].who or "") .. (places[i].zone and (", " .. places[i].zone) or "") end
		plate.more.names = names
	end
	local at = places[selected] and selected or nil
	plate.bar:SetShown(at ~= nil and at <= D.MAX_PLACES)
	if at and at <= D.MAX_PLACES then
		local to = -(at - 1) * D.PLACE_H
		local from = plate.barY
		plate.barY = to
		if animate and from and from ~= to and not L.Calm() then
			Motion.Run(plate, "bar", SLIDE, 0, function(p)
				plate.bar:ClearAllPoints()
				plate.bar:SetPoint("TOPLEFT", -4, from + (to - from) * p)
			end)
		else
			Motion.Stop(plate, "bar")
			plate.bar:ClearAllPoints()
			plate.bar:SetPoint("TOPLEFT", -4, to)
		end
	end
end

-- The plate at y. spec: { title, card (atlas), places (D.PlacesOf) and selected, or lines = { { label, text } }; npc
-- (the one standing in it; nil: none), nameplate = { name, sub }, guidable, why, onGuide, onChoose, sig }.
-- Returns the plate's bottom.
function D.PaintPlate(d, y, spec, animate)
	local w = d.where
	w:ClearAllPoints()
	w:SetPoint("TOPLEFT", D.PAD, -y)
	w.title:SetText(spec.title or "Where to learn it")
	local height = math.max(D.PLATE_MIN, D.WELL.h - D.PAD - y - 18)
	w:SetHeight(height + 18)
	local plate = w.plate
	plate:SetHeight(height)
	if spec.card then plate.art:SetAtlas(spec.card) plate.art:Show() else plate.art:Hide() end
	plate.onChoose = spec.onChoose
	if spec.lines then
		for _, r in ipairs(plate.rows) do r:Hide() end
		plate.bar:Hide()
		plate.more:Hide()
		for i, line in ipairs(plate.lines) do
			local l = spec.lines[i]
			line.label:SetShown(l ~= nil)
			line.text:SetShown(l ~= nil)
			if l then line.label:SetText(l[1]) line.text:SetText(l[2]) end
		end
	else
		PaintPlaces(plate, spec.places or {}, spec.selected or 1, animate)
	end
	local np = plate.nameplate
	np.name:SetText(spec.nameplate and spec.nameplate.name or "")
	np.sub:SetText(spec.nameplate and spec.nameplate.sub or "")
	plate.guide:SetEnabled(spec.guidable and true or false)
	plate.guide.why = spec.why
	plate.guide.note = spec.guideNote
	plate.guide.onGuide = spec.onGuide
	plate.guide.npcName = spec.nameplate and spec.nameplate.name
	w:Show()
	d.sig.where = spec.sig
	d.npc = spec.npc
	return y + 18 + height
end

--------------------------------------------------------------------------------
-- Learned from: a recipe's places (0.91.7, the Unlearned detail's look)
--------------------------------------------------------------------------------

local function NewLearnLine(g, i)
	local r = CreateFrame("Button", nil, g)
	r:SetWidth(D.INNER)
	r.hover = r:CreateTexture(nil, "HIGHLIGHT")
	r.hover:SetPoint("TOPLEFT", -4, 2)
	r.hover:SetPoint("BOTTOMRIGHT", 2, -2)
	L.SetAtlasOr(r.hover, "professions_recipe_hover", 1, 1, 1, 0.08)
	r.hover:SetAlpha(0.45)
	r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.text:SetPoint("TOPLEFT", 0, 0)
	r.text:SetWidth(D.INNER - 4)
	r.text:SetJustifyH("LEFT")
	r.text:SetWordWrap(true) -- never cut (the UI check of report 20261014-050738: "Lotherias · Teldrassil (Allianc...")
	r:SetScript("OnClick", Guard(function(self) if g.onChoose then g.onChoose(self.index) end end))
	r:SetScript("OnEnter", Guard(function(self)
		local place = self.place
		if not place then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(place.label or "", 1, 1, 1)
		if place.longText then GameTooltip:AddLine(place.longText, nil, nil, nil, true) end
		if place.why and not place.guidable then GameTooltip:AddLine(place.why, P.COLOR.DISABLED[1], P.COLOR.DISABLED[2], P.COLOR.DISABLED[3], true) end
		GameTooltip:Show()
	end))
	r:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	r:Hide()
	return r
end

local function NewLearn(d)
	local g = CreateFrame("Frame", nil, d)
	g:SetSize(D.INNER, 60)
	g.title = g:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	g.title:SetPoint("TOPLEFT", 0, 0)
	g.title:SetJustifyH("LEFT")
	-- The chosen place's bar (Blizzard's selected recipe), one for the section so it slides between lines.
	g.bar = g:CreateTexture(nil, "BACKGROUND")
	g.bar:SetWidth(D.INNER + 6)
	L.SetAtlasOr(g.bar, "professions_recipe_active", 1, 0.82, 0, 0.18)
	g.bar:SetAlpha(0.9)
	g.bar:Hide()
	g.lines = {}
	for i = 1, D.LEARN_MAX do g.lines[i] = NewLearnLine(g, i) end
	g.more = CreateFrame("Frame", nil, g)
	g.more:SetSize(D.INNER, 14)
	g.more.text = Font(g.more, "GameFontDisableSmall", 0, 0, D.INNER)
	g.more:EnableMouse(true)
	g.more:SetScript("OnEnter", Guard(function(self)
		if not self.names then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.text:GetText() or "", 1, 1, 1)
		for _, line in ipairs(self.names) do GameTooltip:AddLine(line, 1, 1, 1) end
		GameTooltip:Show()
	end))
	g.more:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	-- Guide me at the well's bottom right, where the plate's stood: the section's child, so it hides and fades with it.
	g.guide = D.Button(g, "Guide me", 96)
	g.guide:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -D.PAD - 8, D.PAD + 8)
	-- The chosen place's NPC: where the window's one model stands (Recipes.lua ModelFor), its name under it.
	g.modelArea = CreateFrame("Frame", nil, g)
	g.modelArea:SetWidth(D.MODEL_W)
	g.modelArea:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", D.PAD, D.PAD + D.NPC_NAME_H)
	g.nameplate = CreateFrame("Frame", nil, g)
	g.nameplate:SetSize(D.MODEL_W, D.NPC_NAME_H)
	g.nameplate:SetPoint("TOP", g.modelArea, "BOTTOM", 0, 0)
	g.nameplate.name = Font(g.nameplate, "GameFontNormal", 0, 2, D.MODEL_W, "CENTER")
	g.nameplate:Hide()
	return g
end

-- A place as one line: its kind in Blizzard's gold, who and where in white, its price; the other side's in grey.
function D.LearnText(place)
	local who = place.who or ""
	if place.zone then who = who .. DOT .. place.zone end
	if place.dim and place.npc then who = who .. " (" .. (S.SIDE_NAME[place.npc.side] or "other side") .. ")" end
	local text = (place.dim and GREY or function(t) return Hex(P.COLOR.NORMAL) .. t .. "|r" end)(place.label or "Source") .. DOT
		.. (place.dim and GREY(who) or who)
	if place.right then text = text .. DOT .. place.right end
	return text
end

-- Where the lines must end: above Guide me (22 high, 8 over the well's padding) and the "n more places" line.
local function LearnLimit(y)
	return D.WELL.h - D.PAD - 8 - 22 - 6 - 16 - y
end

-- spec (Recipes.lua PlateFor's): { title, places, selected, guidable, why, onGuide, onChoose, sig }; animate: the bar
-- slides to a newly chosen line. Returns its bottom.
function D.PaintLearn(d, y, spec, animate)
	local g = d.learn
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	g.title:SetText(spec.title or "Learned from:")
	g.onChoose = spec.onChoose
	local places, selected = spec.places or {}, spec.selected or 1
	local limit = LearnLimit(y)
	local at, shown, barAt, barH = 18, 0, nil, nil
	for i, r in ipairs(g.lines) do
		local place = places[i]
		if place then
			r.text:SetText(D.LearnText(place))
			if not place.dim then r.text:SetTextColor(1, 1, 1) end
			local h = TextHeight(r.text)
			-- The first place always; the others while they end above Guide me.
			if i > 1 and at + h > limit then place = nil end
			if place then
				r:SetHeight(h)
				r:ClearAllPoints()
				r:SetPoint("TOPLEFT", 0, -at)
				if i == selected then barAt, barH = at, h end
				at = at + h + 6
				shown = i
			end
		end
		r.index, r.place = i, place
		r:SetShown(place ~= nil)
	end
	local extra = #places - shown
	g.more:SetShown(extra > 0)
	if extra > 0 then
		g.more:ClearAllPoints()
		g.more:SetPoint("TOPLEFT", 0, -at)
		g.more.text:SetText(("%d more places"):format(extra))
		local names = {}
		for i = shown + 1, #places do names[#names + 1] = (places[i].who or "") .. (places[i].zone and (", " .. places[i].zone) or "") end
		g.more.names = names
		at = at + 16
	end
	-- The bar: only when there is a choice; slides 140 ms from the line it stood on (Reduce motion, combat: at once).
	local bar = g.bar
	bar:SetShown(barAt ~= nil and #places > 1)
	if barAt and #places > 1 then
		local to, from = -barAt + 2, g.barY
		g.barY = to
		bar:SetHeight(barH + 4)
		if animate and from and from ~= to and not L.Calm() then
			Motion.Run(g, "bar", SLIDE, 0, function(p)
				bar:ClearAllPoints()
				bar:SetPoint("TOPLEFT", -4, from + (to - from) * p)
			end)
		else
			Motion.Stop(g, "bar")
			bar:ClearAllPoints()
			bar:SetPoint("TOPLEFT", -4, to)
		end
	else
		g.barY = nil
	end
	g:SetHeight(at)
	-- The NPC under the lines, as high as the room left (MODEL_H at most).
	local room = D.WELL.h - D.PAD - D.NPC_NAME_H - (y + at + 8)
	local npc = spec.npc
	if npc and room < D.MODEL_MIN then npc = nil end
	g.modelArea.modelH = npc and math.min(D.MODEL_H, room) or nil
	g.modelArea:SetHeight(g.modelArea.modelH or 1)
	g.nameplate.name:SetText(npc and npc.name or "")
	g.nameplate:SetShown(npc ~= nil)
	local guide = g.guide
	guide:SetEnabled(spec.guidable and true or false)
	guide.why = spec.why
	guide.onGuide = spec.onGuide
	guide.npcName = spec.nameplate and spec.nameplate.name
	g:Show()
	d.sig.learn = spec.sig
	d.npc = npc
	return y + at
end

local function NewKnown(d)
	local g = CreateFrame("Frame", nil, d)
	g:SetSize(D.INNER, 80)
	g.title = D.Title(g, "You know it")
	g.text = Font(g, "GameFontDisableSmall2", 0, 24, D.INNER)
	g.button = D.Button(g, "Show in Blizzard's window", 200)
	g.button:SetPoint("TOPLEFT", 0, -46)
	return g
end

function D.PaintKnown(d, y, spec)
	local g = d.known
	g:ClearAllPoints()
	g:SetPoint("TOPLEFT", D.PAD, -y)
	g.text:SetText(spec.text or "")
	g.button:SetText(spec.button or "")
	g.button:SetEnabled(spec.enabled and true or false)
	g.button.why = spec.why
	g.button.onClick = spec.onClick
	g:Show()
	d.sig.known = spec.sig
	return y + 80
end

--------------------------------------------------------------------------------
-- The detail frame
--------------------------------------------------------------------------------

local SECTIONS = { "head", "reagents", "facts", "where", "learn", "known", "extra" }
D.SECTIONS = SECTIONS

function D.New(parent, window)
	local d = CreateFrame("Frame", nil, parent)
	d:SetSize(D.WELL.w, D.WELL.h)
	d.window = window
	d.sig = {}
	d.head = NewHead(d)
	d.reagents = NewReagents(d)
	d.facts = NewFacts(d)
	d.where = NewPlate(d)
	d.learn = NewLearn(d)
	d.known = NewKnown(d)
	for _, guide in ipairs({ d.where.plate.guide, d.learn.guide }) do
		guide:SetScript("OnClick", Guard(function(self) if self.onGuide then self.onGuide() end end))
		guide:SetScript("OnEnter", Guard(function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if self:IsEnabled() then
				GameTooltip:SetText(self.npcName or "Guide me", 1, 1, 1)
				GameTooltip:AddLine("Click: guide me there", P.COLOR.GREEN[1], P.COLOR.GREEN[2], P.COLOR.GREEN[3])
				if self.note then GameTooltip:AddLine(self.note, 1, 1, 1, true) end
			else
				GameTooltip:SetText("Guide me", 1, 1, 1)
				GameTooltip:AddLine(self.why or "No place on the map is known.", 1, 1, 1, true)
			end
			GameTooltip:Show()
		end))
		guide:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	end
	local show = d.known.button
	show:SetScript("OnClick", Guard(function(self) if self.onClick then self.onClick() end end))
	show:SetScript("OnEnter", Guard(function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self:GetText() or "", 1, 1, 1)
		GameTooltip:AddLine(self.why or "", 1, 1, 1, true)
		GameTooltip:Show()
	end))
	show:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	d.empty = Font(d, "GameFontDisable", 20, 20, D.INNER)
	d.empty:SetText("Choose a recipe.")
	D.Clear(d)
	return d
end

-- Every part hidden (a paint shows what it uses).
function D.Clear(d)
	for _, key in ipairs(SECTIONS) do
		if d[key] then d[key]:Hide() end
		d.sig[key] = nil
	end
	d.npc = nil
	d.empty:Hide()
	if d.extraParts then for _, part in pairs(d.extraParts) do part:Hide() end end
end

-- The parts whose signature changed between two paints (the cross-fade fades only those).
function D.Changed(old, new)
	local out = {}
	for _, key in ipairs(SECTIONS) do
		if new[key] and new[key]:IsShown() and (not old or old.sig[key] == nil or old.sig[key] ~= new.sig[key]) then out[#out + 1] = key end
	end
	return out
end

--------------------------------------------------------------------------------
-- The model (one per window)
--------------------------------------------------------------------------------

function D.NewModel(parent)
	local box = CreateFrame("Frame", nil, parent)
	box:SetSize(D.MODEL_W, 160)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, box)
	if ok and type(model) == "table" and model.SetDisplayInfo then
		model:SetAllPoints()
		-- Whole body with 8% above and below (UI/ModelFit.lua), then the one facing: it never turns by itself.
		if ns.ModelFit then ns.ModelFit.Attach(model, function(self) if self.SetFacing then pcall(self.SetFacing, self, D.MODEL_FACING) end end) end
		box.model = model
	end
	box.none = box:CreateTexture(nil, "ARTWORK")
	box.none:SetSize(44, 44)
	box.none:SetPoint("CENTER")
	box.none:SetTexture(134400)
	box.none:SetAlpha(0.35)
	box.none:Hide()
	box:EnableMouse(false)
	box:Hide()
	return box
end

local function SameNpc(a, b)
	if a == nil or b == nil then return a == b end
	return a.id == b.id and a.display == b.display
end

local function LoadNpc(box, npc)
	local shown = false
	-- No source NPC: the "?" alone. The model is cleared and hidden too - left as it was, the last NPC (or a bare
	-- PlayerModel's default) stood in front of the "?" (report 20261013-144217).
	if box.model and not npc then
		pcall(box.model.ClearModel, box.model)
		box.model:Hide()
	end
	if box.model and npc then
		pcall(box.model.ClearModel, box.model)
		local TM = ns.TooltipModel
		shown = TM and TM.Set and TM.Set(box.model, npc.display, npc.id) or false
		if not shown and npc.id then shown = pcall(box.model.SetCreature, box.model, npc.id) and true or false end
		if shown then
			if ns.ModelFit then ns.ModelFit.Fit(box.model) end
			if box.model.SetFacing then pcall(box.model.SetFacing, box.model, D.MODEL_FACING) end
		end
		box.model:SetShown(shown)
	end
	box.none:SetShown(not shown)
	return shown
end

-- The model on an area (a plate's modelArea) showing npc; animate: a new NPC fades out and back in from 6 left.
function D.ShowModel(box, area, npc, animate)
	if not area then box:Hide() box.npc = nil return end
	box:ClearAllPoints()
	box:SetSize(D.MODEL_W, area.modelH or D.MODEL_H)
	box:SetPoint("BOTTOM", area, "BOTTOM", 0, 0)
	box.area = area
	box:SetFrameLevel((Plain(area:GetFrameLevel(), "number") or 1) + 2)
	if box:IsShown() and SameNpc(box.npc, npc) then return end
	local was = box:IsShown() and box.npc ~= nil
	box.npc = npc
	if not animate or L.Calm() or not was then
		Motion.Stop(box, "model")
		box:SetAlpha(1)
		LoadNpc(box, npc)
		box:Show()
		return
	end
	Motion.Run(box, "model", MODEL_OUT, 0, function(p) box:SetAlpha(1 - p) end, function()
		LoadNpc(box, box.npc)
		Motion.Run(box, "model", MODEL_IN, MODEL_DELAY - MODEL_OUT > 0 and MODEL_DELAY - MODEL_OUT or 0, function(p)
			box:SetAlpha(p)
			box:ClearAllPoints()
			box:SetPoint("BOTTOM", box.area, "BOTTOM", -MODEL_SHIFT * (1 - p), 0)
		end)
	end, EaseIn)
end

--------------------------------------------------------------------------------
-- Text helpers the window and the crates share
--------------------------------------------------------------------------------

-- The nameplate's second line for a place: "Vendor · The Barrens".
function D.NameplateOf(place)
	if not place then return nil end
	if place.npc then return { name = place.npc.name, sub = (place.option and S.KIND_LABEL[place.option.kind] or place.label or "") .. (place.zone and (DOT .. place.zone) or "") } end
	return { name = place.label, sub = place.who }
end

-- The card art of a skill line (Camelot's Profession-background-card-<name>-c60; Skinning has none: Leatherworking's).
local CARD_KIT = { ["first aid"] = "firstaid", skinning = "leatherworking" }
function D.CardAtlas(info)
	if not info then return nil end
	local name = (info.name or ""):lower()
	local kit = CARD_KIT[name] or name:gsub("%s", "")
	return L.AtlasName("profession-background-card-" .. kit) or L.AtlasName("Profession-background-card-" .. kit)
end

D.TextHeight = TextHeight
