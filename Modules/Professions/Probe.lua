-- /spookie profprobe (wave 9 spec "Probe before building"): what Forever's Professions window and trade-skill API really
-- answer, read only, with a profession open (and, for the trainer line, a profession trainer's window open):
--   (1) ProfessionsFrame and CraftingPage size, the SchematicForm's geometry and where Track Recipe and the Create row sit
--   (2) the right tabs' size and the last shown one (our side tab goes 10 under it)
--   (3) GetAllRecipeIDs count vs learned (does Forever list unlearned recipes?)
--   (4) GetTrainerServiceInfo's return order at a profession trainer
--   (5) C_Spell.GetSpellInfo(recipe).castTime at the character's level
--   (6) CreateMultipleInputBox:GetValue()
--   (7) whether ProfessionsRecipeListMixin.Event.OnRecipeSelected fired since the window opened
--   (8) the Recipes window's rectangle and where it was docked (it must not move when Blizzard's window shrinks)
--   (9) Waylaid Crates: the Favor balance, the camp faction's standing, Favor prices read, a crate's tooltip lines (the
--       bundle list), and - with the camp's turn-in NPC targeted - your map position there (the Horde spot is a guess)
-- Nothing is clicked, selected, written or opened.
local _, ns = ...

local P = ns.Professions
local Plain, Call = P.Plain, P.Call

local function Say(text) DEFAULT_CHAT_FRAME:AddMessage("|cff2dc3e0SpookieUI profprobe|r " .. tostring(text)) end

local function N(v) v = Plain(v, "number") return v and ("%.1f"):format(v) or "?" end

local function Rect(frame)
	if type(frame) ~= "table" or not frame.GetLeft then return "missing" end
	return ("%s x %s at l%s t%s r%s b%s, shown %s"):format(N(Call(frame.GetWidth, frame)), N(Call(frame.GetHeight, frame)),
		N(Call(frame.GetLeft, frame)), N(Call(frame.GetTop, frame)), N(Call(frame.GetRight, frame)), N(Call(frame.GetBottom, frame)),
		tostring(Plain(Call(frame.IsShown, frame), "boolean")))
end

-- A child's place relative to the form's bottom right (what our read-outs are anchored to).
local function FromCorner(child, form)
	if type(child) ~= "table" or type(form) ~= "table" then return "missing" end
	local r, b = Plain(Call(form.GetRight, form), "number"), Plain(Call(form.GetBottom, form), "number")
	local cl, cr, ct, cb = Plain(Call(child.GetLeft, child), "number"), Plain(Call(child.GetRight, child), "number"),
		Plain(Call(child.GetTop, child), "number"), Plain(Call(child.GetBottom, child), "number")
	if not (r and b and cl and cr and ct and cb) then return "no rectangle" end
	return ("left %.0f..right %.0f from the form's right, bottom %.0f..top %.0f from its bottom"):format(cl - r, cr - r, cb - b, ct - b)
end

local function Types(...)
	local out = {}
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		out[#out + 1] = ("%d=%s:%s"):format(i, type(v), Plain(v, type(v)) ~= nil and tostring(v):sub(1, 24) or (issecretvalue and issecretvalue(v) and "secret" or tostring(v)))
	end
	return table.concat(out, " ")
end

function P.Probe()
	local pf = _G.ProfessionsFrame
	Say(("SpookieUI %s, client %s, data build %s"):format(ns.VERSION, tostring((GetBuildInfo())), tostring(P.Data() and P.Data().build)))
	if type(pf) ~= "table" or not pf:IsShown() then
		Say("open a profession (its window) first; the trainer line needs a profession trainer open too.")
	end
	if type(pf) == "table" then
		local page = pf.CraftingPage
		local form = page and page.SchematicForm
		Say("(1) ProfessionsFrame " .. Rect(pf))
		Say("    CraftingPage " .. Rect(page) .. (page and page.GetDesiredPageWidth and (", desired width " .. tostring(Call(page.GetDesiredPageWidth, page))) or ""))
		Say("    SchematicForm " .. Rect(form) .. ", level " .. tostring(form and Call(form.GetFrameLevel, form)))
		Say("    TrackRecipeCheckbox " .. FromCorner(form and form.TrackRecipeCheckbox, form))
		Say("    CreateAllButton " .. FromCorner(page and page.CreateAllButton, form) .. "; CreateButton " .. FromCorner(page and page.CreateButton, form))
		Say("    CreateMultipleInputBox " .. FromCorner(page and page.CreateMultipleInputBox, form))
		local readouts = _G.SpookieUIProfessionsReadouts
		if readouts then Say("    our read-outs " .. Rect(readouts) .. ", level " .. tostring(Call(readouts.GetFrameLevel, readouts))) end
		-- Unlearned's list and detail against the highest of Blizzard's frames they cover (report 2026-10-12: the list
		-- was shown but stayed under Blizzard's rows).
		local unlearned = ns.ProfessionUnlearned
		if unlearned and unlearned.Levels then Say("    Unlearned: " .. tostring(Call(unlearned.Levels))) end
		if unlearned and unlearned.Why then Say("    Unlearned why: " .. tostring(Call(unlearned.Why))) end
		-- (2)
		local tabs, last = {}, nil
		if type(pf.ProfessionsOverviewTab) == "table" then tabs[#tabs + 1] = "overview " .. Rect(pf.ProfessionsOverviewTab) end
		for i, t in ipairs(type(pf.rightProfessionTabs) == "table" and pf.rightProfessionTabs or {}) do
			if type(t) == "table" and t:IsShown() then last = i tabs[#tabs + 1] = ("#%d %s"):format(i, Rect(t)) end
		end
		Say(("(2) right tabs: %d shown, last #%s"):format(#tabs, tostring(last)))
		for _, line in ipairs(tabs) do Say("    " .. line) end
		local ours = ns.Recipes and ns.Recipes.Tab and ns.Recipes.Tab()
		if ours then
			Say("    our tab " .. Rect(ours))
			-- Its looks (report 2026-10-11: it looked active beside Blizzard's active tab).
			local function Shown(t) return t and tostring(Call(t.IsShown, t)) .. "/" .. tostring(Call(t.GetAlpha, t)) or "none" end
			local R = ns.Recipes
			Say(("    our tab: selected %s, hover %s, glow %s; our window active %s"):format(Shown(ours.SelectedTexture),
				Shown(ours.HighlightTexture), Shown(ours.TabGlow), tostring(R.TabActive and R.TabActive())))
			for i, t in ipairs(R.BlizzardTabs and R.BlizzardTabs() or {}) do
				if t:IsShown() then Say(("    Blizzard tab %d: selected %s"):format(i, Shown(t.SelectedTexture))) end
			end
		end
	end
	-- (3)
	local ui = C_TradeSkillUI
	if ui and ui.GetAllRecipeIDs then
		local ids = Call(ui.GetAllRecipeIDs)
		local total, learned = 0, 0
		for _, id in ipairs(type(ids) == "table" and ids or {}) do
			total = total + 1
			local info = Call(ui.GetRecipeInfo, id)
			if type(info) == "table" and Plain(info.learned, "boolean") then learned = learned + 1 end
		end
		local line = P.OpenLine()
		local dataCount = line and #P.Recipes(line) or 0
		Say(("(3) GetAllRecipeIDs %d, learned %d, not learned %d; line %s, data recipes %d; linked %s guild %s npc %s"):format(total, learned, total - learned,
			tostring(line), dataCount, tostring(Plain(Call(ui.IsTradeSkillLinked), "boolean")), tostring(Plain(Call(ui.IsTradeSkillGuild), "boolean")),
			tostring(Plain(Call(ui.IsNPCCrafting), "boolean"))))
		local info = Call(ui.GetBaseProfessionInfo)
		if type(info) == "table" then
			Say(("    base profession: id %s parent %s name %s skill %s/%s"):format(tostring(info.professionID), tostring(info.parentProfessionID),
				tostring(info.professionName), tostring(info.skillLevel), tostring(info.maxSkillLevel)))
		end
		-- The skill the Recipes window colours "Requires" by (GetProfessionInfo's rank, P.MyProfession), beside the open
		-- window's: they should agree (2026-10-09, a red "Requires (100)" the user read as wrong).
		local mine = line and P.MyProfession(line)
		Say(("    GetProfessionInfo: skill %s/%s"):format(tostring(mine and mine.skill), tostring(mine and mine.cap)))
	else
		Say("(3) C_TradeSkillUI.GetAllRecipeIDs is missing")
	end
	-- (4)
	if GetNumTrainerServices and IsTradeskillTrainer and Plain(Call(IsTradeskillTrainer), "boolean") then
		local count = Plain(Call(GetNumTrainerServices), "number") or 0
		Say(("(4) profession trainer: %d services"):format(count))
		for i = 1, math.min(count, 4) do
			Say(("    #%d info: %s"):format(i, Types(Call(GetTrainerServiceInfo, i))))
			Say(("        skill req: %s; cost: %s"):format(Types(Call(GetTrainerServiceSkillReq, i)), Types(Call(GetTrainerServiceCost, i))))
		end
		local scan = ns.ProfessionSources and ns.ProfessionSources.scan
		if scan then Say(("    our scan: %d reads, %d required skills written"):format(scan.reads, scan.written)) end
	else
		Say("(4) no profession trainer open")
	end
	-- (5), (6), (7)
	local profit = ns.ProfessionProfit
	local current = profit and profit.Current and profit.Current()
	if current then
		local info = C_Spell and C_Spell.GetSpellInfo and Call(C_Spell.GetSpellInfo, current.spell)
		Say(("(5) recipe %d castTime %s ms at level %d (data reagents %d)"):format(current.spell, tostring(type(info) == "table" and info.castTime),
			P.Level(), #(current.reagents or {})))
	else
		Say("(5) no recipe selected in Blizzard's form (pick one)")
	end
	local box = type(pf) == "table" and pf.CraftingPage and pf.CraftingPage.CreateMultipleInputBox
	if type(box) == "table" and box.GetValue then
		Say(("(6) CreateMultipleInputBox:GetValue() = %s, shown %s, enabled %s"):format(tostring(Call(box.GetValue, box)),
			tostring(Plain(Call(box.IsShown, box), "boolean")), tostring(Plain(Call(box.IsEnabled, box), "boolean"))))
	else
		Say("(6) CreateMultipleInputBox missing")
	end
	Say(("(7) OnRecipeSelected fired %d time(s) since login"):format(profit and profit.selectedSeen or 0))
	-- (8) The Recipes window v2: placed once and never moved (compare with (1) after switching to a gathering line).
	local R = ns.Recipes
	local win = R and R.Frame and R.Frame()
	if win then Say("(8) our window " .. Rect(win) .. ", docked at " .. (R.dockedAt and tostring(R.dockedAt[4]) .. "," .. tostring(R.dockedAt[5]) or "-")) end
	-- (9) Waylaid Crates: what the tab reads (unknowns in the data: the Horde camp's spot, Artisan Favor, bundle lists).
	local data = ns.Data and ns.Data.WaylaidCrates
	if data then
		local cur = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Call(C_CurrencyInfo.GetCurrencyInfo, data.currency)
		Say(("(9) Merchant's Favor: %s (icon %s)"):format(tostring(type(cur) == "table" and cur.quantity), tostring(type(cur) == "table" and cur.iconFileID)))
		local side = ns.MySide and ns.MySide() or "?"
		local rep = C_Reputation and C_Reputation.GetFactionDataByID and Call(C_Reputation.GetFactionDataByID, data.faction[side] or 0)
		Say(("    faction %s: %s"):format(tostring(data.faction[side]), type(rep) == "table" and ("%s reaction %s standing %s (%s-%s)"):format(tostring(rep.name),
			tostring(rep.reaction), tostring(rep.currentStanding), tostring(rep.currentReactionThreshold), tostring(rep.nextReactionThreshold)) or "no answer"))
		local db = P.DB()
		local n = 0
		for _ in pairs(db and type(db.favorPrices) == "table" and db.favorPrices or {}) do n = n + 1 end
		Say(("    Favor prices read at vendors: %d"):format(n))
		-- A crate in the bags: its tooltip's lines, to check the bundle list against Data/WaylaidCrates.lua.
		for id in pairs(data.crates) do
			if ns.Bags and ns.Bags.Count(id) > 0 and C_TooltipInfo and C_TooltipInfo.GetItemByID then
				local tip = Call(C_TooltipInfo.GetItemByID, id)
				local lines = {}
				for i, line in ipairs(type(tip) == "table" and tip.lines or {}) do
					if i <= 12 then lines[#lines + 1] = tostring(Plain(line.leftText, "string") or "?") end
				end
				Say(("    crate %d tooltip: %s"):format(id, table.concat(lines, " | ")))
				break
			end
		end
		local camp = data.camps[side]
		local target = UnitGUID and Plain(UnitGUID("target"), "string")
		if camp and target and target:find("%-" .. camp.npc .. "%-") and C_Map and C_Map.GetBestMapForUnit then
			local map = C_Map.GetBestMapForUnit("player")
			local pos = map and C_Map.GetPlayerMapPosition(map, "player")
			if pos then Say(("    standing at %s: map %s %.1f, %.1f (record this in Data/WaylaidCrates.lua)"):format(camp.name, tostring(map), pos.x * 100, pos.y * 100)) end
		end
	end
end
