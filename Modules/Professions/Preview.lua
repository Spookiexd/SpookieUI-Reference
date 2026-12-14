-- Professions > the options page's preview strip (wave 9 spec "Options", docs/mockups/wave9-options.png; docs/DESIGN.md
-- section 3 "Preview scene"): our side tab, the bottom of Blizzard's recipe form with both read-outs, and the alert row.
-- The part the row under the pointer changes is at full alpha, the rest at 0.35; a value change redraws it in place.
-- The pieces are drawn in the game's language (Blizzard's atlases and fonts), as they appear there.
local _, ns = ...

local P = ns.Professions
local CR = ns.ProfessionCreate

local Preview = {}
P.Preview = Preview

local DIM = 0.35
local TAB_ICON = "Interface\\Icons\\INV_Scroll_03"

local function HasAtlas(name) return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil end

function Preview.Build(f)
	if f.profTab then return end
	-- The side tab.
	local t = CreateFrame("Frame", nil, f)
	t:SetSize(55, 55)
	t:SetPoint("LEFT", 16, 0)
	t.bg = t:CreateTexture(nil, "BACKGROUND")
	t.bg:SetAllPoints()
	if HasAtlas("common-sidetab") then t.bg:SetAtlas("common-sidetab") else t.bg:SetColorTexture(0.2, 0.15, 0.08, 1) end
	t.icon = t:CreateTexture(nil, "ARTWORK")
	t.icon:SetSize(44, 44)
	t.icon:SetPoint("CENTER", -4, 0)
	t.icon:SetTexture(TAB_ICON)
	t.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	f.profTab = t
	-- The bottom of Blizzard's form with both read-outs.
	local form = CreateFrame("Frame", nil, f)
	form:SetSize(330, 76)
	form:SetPoint("LEFT", t, "RIGHT", 24, 0)
	form.bg = form:CreateTexture(nil, "BACKGROUND")
	form.bg:SetAllPoints()
	if HasAtlas("Profession-background-card-tailoring") then form.bg:SetAtlas("Profession-background-card-tailoring")
	elseif HasAtlas("Profession-background-card-tailoring-c60") then form.bg:SetAtlas("Profession-background-card-tailoring-c60")
	else form.bg:SetColorTexture(0.1, 0.08, 0.06, 1) end
	form.bg:SetTexCoord(0, 1, 0.75, 1)
	form.profit = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	form.profit:SetPoint("BOTTOMRIGHT", -17, 32)
	form.profit:SetJustifyH("RIGHT")
	form.create = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	form.create:SetPoint("BOTTOMRIGHT", -17, 14)
	form.create:SetJustifyH("RIGHT")
	f.profForm = form
	-- The alert row (the stack's look: a 20 icon with a 1-unit black edge, GameFontNormalMed2).
	local row = CreateFrame("Frame", nil, f)
	row:SetSize(220, 22)
	row:SetPoint("LEFT", form, "RIGHT", 24, 0)
	row.edge = row:CreateTexture(nil, "BACKGROUND")
	row.edge:SetColorTexture(0, 0, 0, 1)
	row.edge:SetSize(22, 22)
	row.edge:SetPoint("LEFT")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(20, 20)
	row.icon:SetPoint("CENTER", row.edge, "CENTER")
	row.icon:SetTexture("Interface\\Icons\\Trade_Tailoring")
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalMed2")
	row.text:SetPoint("LEFT", 28, 0)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	f.profAlert = row
end

-- Test mode's scene (menu v3, plan 2026-10-19 Task 12; held while Professions' stand-ins run): three stand-in Tailoring
-- recipes as the Recipes window lists them, each with its profit line (green earns, light red loses: what Sells for
-- and Reagents at say, here stand-in numbers), and under them the create row of a Create All of 12 at 3 s a cast, in
-- the module's own words (CreateRow.lua CR.Text). A row that is off sits at 0.35, as in the still picture. The next
-- rank is in the alert stack itself (RankAlert.lua SampleRow).
local RECIPES = {
	{ id = 4238, name = "Linen Bag", profit = 1240, vendorProfit = 85 },
	{ id = 4307, name = "Heavy Linen Gloves", profit = 375, vendorProfit = 41 },
	{ id = 6238, name = "Brown Linen Robe", profit = -72, vendorProfit = -18 },
}
local testFrames = setmetatable({}, { __mode = "k" }) -- every frame the scene was built on

function Preview.BuildTest(f)
	if f.recipes then return end
	testFrames[f] = true
	f.recipes = {}
	for i, recipe in ipairs(RECIPES) do
		local row = CreateFrame("Frame", nil, f)
		row:SetSize(360, 16)
		row:SetPoint("TOPLEFT", 16, -6 - (i - 1) * 18)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(16, 16)
		row.icon:SetPoint("LEFT")
		row.icon:SetTexture(C_Item.GetItemIconByID(recipe.id) or "Interface\\Icons\\Trade_Tailoring")
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.name:SetJustifyH("LEFT")
		row.profit = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.profit:SetPoint("RIGHT")
		row.profit:SetJustifyH("RIGHT")
		f.recipes[i] = row
	end
	f.createRow = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.createRow:SetPoint("TOPLEFT", 38, -6 - #RECIPES * 18 - 4)
	f.createRow:SetJustifyH("LEFT")
end

function Preview.UpdateTest(f)
	Preview.BuildTest(f)
	local db = P.DB() or {}
	local green, light, normal = P.Hex(P.COLOR.GREEN), P.Hex(P.COLOR.LIGHT_RED), P.Hex(P.COLOR.NORMAL)
	for i, recipe in ipairs(RECIPES) do
		local row = f.recipes[i]
		row.name:SetText(C_Item.GetItemNameByID(recipe.id) or recipe.name)
		local copper = db.sellsFor == "vendor" and recipe.vendorProfit or recipe.profit
		row.profit:SetText(normal .. "Profit|r  " .. (copper < 0 and light or green) .. P.SignedMoney(copper) .. "|r")
		row.profit:SetAlpha(db.profitLine and 1 or DIM)
	end
	local mode = db.createRow or "full"
	local text = CR and CR.Text and CR.Text(mode == "off" and "time" or mode, 12, 3, 20, nil, 0) or "12 in 36 s"
	f.createRow:SetText(normal .. "Create All|r  " .. text)
	f.createRow:SetAlpha(mode ~= "off" and 1 or DIM)
end

-- The test scene on screen (Professions.lua's test, Shown).
function Preview.TestShown()
	for f in pairs(testFrames) do if f:IsVisible() then return true end end
	return false
end

-- focus: nil (everything), "tab", "profit", "create", "alert".
function Preview.Update(f, focus)
	Preview.Build(f)
	local db = P.DB() or {}
	local function A(part, wanted) return ((focus == nil or focus == part) and wanted) and 1 or DIM end
	f.profTab:SetAlpha(A("tab", db.recipesWindow or db.crates))
	local form = f.profForm
	local green, light = P.Hex(P.COLOR.GREEN), P.Hex(P.COLOR.LIGHT_RED)
	local profit = db.sellsFor == "vendor" and (light .. P.SignedMoney(-72) .. "|r") or (green .. P.SignedMoney(3375) .. "|r")
	form.profit:SetText(P.Hex(P.COLOR.NORMAL) .. "Profit|r  " .. profit)
	form.profit:SetAlpha(A("profit", db.profitLine))
	local mode = db.createRow or "full"
	local text = CR and CR.Text and CR.Text(mode == "off" and "time" or mode, 5, 5, 9, nil, 0) or "5 in 25 s"
	form.create:SetText(text)
	form.create:SetAlpha(A("create", mode ~= "off"))
	form.bg:SetAlpha((focus == nil or focus == "profit" or focus == "create") and 1 or DIM)
	local alert = f.profAlert
	if db.rankAlert == "cap" then
		alert.text:SetText("Tailoring is capped: train Expert")
		alert.text:SetTextColor(P.COLOR.ORANGE[1], P.COLOR.ORANGE[2], P.COLOR.ORANGE[3])
	else
		alert.text:SetText("Train Expert Tailoring")
		alert.text:SetTextColor(P.COLOR.NORMAL[1], P.COLOR.NORMAL[2], P.COLOR.NORMAL[3])
	end
	alert:SetAlpha(A("alert", db.rankAlert ~= nil and db.rankAlert ~= "off"))
end
