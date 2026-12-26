-- Professions > Create row (wave 9 spec section 5, D2): under the Profit line in Blizzard's recipe form, how long Create
-- All takes and whether the bags hold it - "Crafting time: 25 s for 5 · room for 9", one craft "Crafting time: 3 s ·
-- room for 9" (0.99.526, report 20261215-001705: "..."), short of room "bags hold 4"
-- (orange), and while Create All runs "Crafting 3 of 5 · 12 s left" (+ " · bags full after 4").
--   * The amount is read from Blizzard's CreateMultipleInputBox:GetValue() - read only, never SetValue (D2: the bag
--     room is a warning, not a cap; the game stops a run itself when the bags are full) - after its OnTextChanged and
--     its arrows' OnClick (HookScript), and on a recipe selected.
--   * Time: C_Spell.GetSpellInfo(recipe).castTime (Forever scales cast times with level, so the live value is read).
--   * Room: free slots of bags that take the output x its stack size, plus room in stacks of the same item, plus the
--     slots the reagents empty as you craft (simulated in order, smallest stacks first). BAG_UPDATE_DELAYED only while
--     the form shows a recipe.
--   * A run: armed by a click on Blizzard's Create / Create All (HookScript: our code after theirs, nothing of theirs
--     run), started by UNIT_SPELLCAST_START of the recipe's spell with an amount above 1, counted on
--     UNIT_SPELLCAST_SUCCEEDED, ended on UPDATE_TRADESKILL_CAST_STOPPED, an interrupt or the amount reached. The
--     spellcast events are registered (RegisterUnitEvent "player") only while armed or running; one 1 s ticker only
--     while it runs. Text swaps only: no motion in Blizzard's form.
local _, ns = ...

local P = ns.Professions
local Profit = ns.ProfessionProfit
local Guard = ns.Guard("professions create row")
local Plain, Call = P.Plain, P.Call

local CR = {}
ns.ProfessionCreate = CR

local ROOM_LIMIT = 99 -- "room for 99+" past this

--------------------------------------------------------------------------------
-- Pure parts (docs/harness/wave9.lua)
--------------------------------------------------------------------------------

-- 25 -> "25 s", 70 -> "1 min 10 s", 120 -> "2 min".
function CR.Time(seconds)
	seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
	if seconds < 60 then return seconds .. " s" end
	local minutes, rest = math.floor(seconds / 60), seconds % 60
	if rest == 0 then return minutes .. " min" end
	return ("%d min %d s"):format(minutes, rest)
end

-- How many crafts fit. bags = { { accepts = bool (takes the output), slots = { { id, count } | false, ... } }, ... };
-- item, stack: the output and its stack size; count: made per craft; reagents = { { id, n } }; limit: stop there.
function CR.Room(bags, item, stack, count, reagents, limit)
	stack = math.max(1, stack or 1)
	count = math.max(1, count or 1)
	limit = limit or ROOM_LIMIT
	local space, free = 0, 0
	local stacks = {} -- reagent id -> its stacks { count, accepts }
	local wanted = {}
	for _, r in ipairs(reagents or {}) do wanted[r.id] = true end
	for _, bag in ipairs(bags or {}) do
		for _, slot in ipairs(bag.slots or {}) do
			if slot then
				if bag.accepts and slot.id == item then space = space + math.max(0, stack - (slot.count or 0)) end
				if wanted[slot.id] then
					stacks[slot.id] = stacks[slot.id] or {}
					table.insert(stacks[slot.id], { count = slot.count or 0, accepts = bag.accepts })
				end
			elseif bag.accepts then
				free = free + 1
			end
		end
	end
	for _, list in pairs(stacks) do table.sort(list, function(a, b) return a.count < b.count end) end
	for k = 1, limit do
		-- The reagents go first: a stack used up frees its slot.
		for _, r in ipairs(reagents or {}) do
			local need = r.n or 0
			local list = stacks[r.id]
			while need > 0 and list and list[1] do
				local s = list[1]
				local take = math.min(s.count, need)
				s.count, need = s.count - take, need - take
				if s.count <= 0 then
					table.remove(list, 1)
					if s.accepts then free = free + 1 end
				end
			end
		end
		local left = count
		if space >= left then
			space = space - left
		else
			left = left - space
			local slots = math.ceil(left / stack)
			if free < slots then return k - 1 end
			free = free - slots
			space = slots * stack - left
		end
	end
	return limit
end

--------------------------------------------------------------------------------
-- Live reads
--------------------------------------------------------------------------------

local function Page()
	local frame = _G.ProfessionsFrame
	return type(frame) == "table" and frame.CraftingPage or nil
end

-- The amount on Blizzard's spinner (read only); 1 when it is hidden or disabled.
function CR.Amount()
	local page = Page()
	local box = page and page.CreateMultipleInputBox
	if type(box) ~= "table" or not box.GetValue then return 1 end
	if not (box:IsShown() and box:IsEnabled()) then return 1 end
	local value = Plain(Call(box.GetValue, box), "number")
	return value and value >= 1 and math.floor(value) or 1
end

-- Seconds per craft (castTime is in milliseconds), or nil.
function CR.CastSeconds(spell)
	local info = C_Spell and C_Spell.GetSpellInfo and Call(C_Spell.GetSpellInfo, spell)
	local ms = type(info) == "table" and Plain(info.castTime, "number")
	if ms then return ms / 1000 end
	return nil
end

local function ItemStack(id)
	local item = P.Item(id)
	if item and item.stack then return item.stack end
	if C_Item and C_Item.GetItemMaxStackSizeByID then
		local n = Plain(Call(C_Item.GetItemMaxStackSizeByID, id), "number")
		if n then return n end
	end
	return 1
end

-- Whether a bag takes the output: a general bag (family 0) always; a special bag when the item's family matches; the
-- reagent bag when the output is a crafting reagent.
local function Accepts(bag, family, item, reagentFlag)
	if bag == 0 then return true end
	if Enum and Enum.BagIndex and bag == Enum.BagIndex.ReagentBag then return reagentFlag end
	local _, bagFamily = Call(C_Container.GetContainerNumFreeSlots, bag)
	bagFamily = Plain(bagFamily, "number") or 0
	if bagFamily == 0 then return true end
	return family ~= nil and bit and bit.band and bit.band(family, bagFamily) ~= 0 or false
end

function CR.LiveBags(item)
	local bags = {}
	if not (C_Container and C_Container.GetContainerNumSlots) then return bags end
	local family = C_Item and C_Item.GetItemFamily and Plain(Call(C_Item.GetItemFamily, item), "number")
	local reagentFlag = false
	if C_Item and C_Item.GetItemInfo then
		local values = { Call(C_Item.GetItemInfo, item) }
		reagentFlag = Plain(values[17], "boolean") or false
	end
	local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
	for bag = 0, last do
		local n = Plain(Call(C_Container.GetContainerNumSlots, bag), "number") or 0
		if n > 0 then
			local entry = { accepts = Accepts(bag, family, item, reagentFlag), slots = {} }
			for slot = 1, n do
				local info = Call(C_Container.GetContainerItemInfo, bag, slot)
				local id = type(info) == "table" and Plain(info.itemID, "number")
				entry.slots[slot] = id and { id = id, count = Plain(info.stackCount, "number") or 1 } or false
			end
			bags[#bags + 1] = entry
		end
	end
	return bags
end

local roomCache = {}
function CR.RoomFor(recipe)
	if not recipe.item then return nil end
	if roomCache[recipe.spell] then return roomCache[recipe.spell] end
	local room = CR.Room(CR.LiveBags(recipe.item), recipe.item, ItemStack(recipe.item), Profit.Count(recipe), recipe.reagents, ROOM_LIMIT)
	roomCache[recipe.spell] = room
	return room
end
function CR.ForgetRoom() roomCache = {} end

--------------------------------------------------------------------------------
-- The run
--------------------------------------------------------------------------------

local run -- { spell, total, done, cast, started, roomAt }
local ticker
local events = CreateFrame("Frame")
local bagEvents = CreateFrame("Frame")
local armedUntil = 0

local function StopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end

local function Unarm()
	events:UnregisterAllEvents()
	StopTicker()
end

local function EndRun()
	run = nil
	Unarm()
	CR.Paint()
end
CR.EndRun = EndRun

local SPELL_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED" }
local function Arm()
	events:UnregisterAllEvents()
	for _, event in ipairs(SPELL_EVENTS) do events:RegisterUnitEvent(event, "player") end
	if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("UPDATE_TRADESKILL_CAST_STOPPED") then
		events:RegisterEvent("UPDATE_TRADESKILL_CAST_STOPPED")
	end
	armedUntil = GetTime() + 3
	C_Timer.After(3.1, Guard(function()
		if not run and GetTime() >= armedUntil then Unarm() end
	end))
end
CR.Arm = Arm

function CR.OnEvent(event, unit, _, spellID)
	local current = Profit.Current()
	spellID = Plain(spellID, "number")
	if event == "UNIT_SPELLCAST_START" then
		if not run and current and spellID == current.spell then
			local amount = CR.Amount()
			if amount > 1 then
				local cast = CR.CastSeconds(spellID) or 0
				run = { spell = spellID, total = amount, done = 0, cast = cast, castStart = GetTime(),
					room = current.item and CR.RoomFor(current) or nil }
				StopTicker()
				ticker = C_Timer.NewTicker(1, Guard(function() CR.Paint() end))
			end
		elseif run and spellID == run.spell then
			run.castStart = GetTime()
		end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if run and spellID == run.spell then
			run.done = run.done + 1
			run.castStart = GetTime()
			if run.done >= run.total then EndRun() return end
		end
	-- FAILED (another press mid-run: "Another action is in progress") leaves Blizzard's Create All running: not an end.
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
		if run and (spellID == nil or spellID == run.spell) then EndRun() return end
	elseif event == "UPDATE_TRADESKILL_CAST_STOPPED" then
		if run then EndRun() return end
	end
	CR.Paint()
end
events:SetScript("OnEvent", Guard(function(_, event, ...) CR.OnEvent(event, ...) end))

function CR.Run() return run end
-- The self-test's fake run (Tests/Wave9B.lua prof.create): as UNIT_SPELLCAST_START would start one, then fed events.
function CR.TestRun(spell, total, cast)
	run = { spell = spell, total = total, done = 0, cast = cast or 0, castStart = GetTime() }
	StopTicker()
	ticker = C_Timer.NewTicker(1, Guard(function() CR.Paint() end))
	return run
end
function CR.Ticking() return ticker ~= nil end

--------------------------------------------------------------------------------
-- The line
--------------------------------------------------------------------------------

local DOT = " \194\183 "

-- The text for a state (pure enough for the harness): mode "full" / "time"; amount; cast seconds; room (crafts that
-- fit, nil = unknown); run (as above, with now).
-- shorter: the run's text without its "bags full after" part, or the time without its words, "5 in 25 s" (the line must
-- fit beside Track Recipe; CR.Paint picks the longest that fits).
function CR.Text(mode, amount, cast, room, runState, now, shorter)
	local orange = P.Hex(P.COLOR.ORANGE)
	if runState then
		local current = math.min(runState.done + 1, runState.total)
		local left = (runState.total - runState.done) * (runState.cast or 0) - math.max(0, (now or 0) - (runState.castStart or now or 0))
		local text = ("Crafting %d of %d%s%s left"):format(current, runState.total, DOT, CR.Time(math.max(0, left)))
		if mode == "full" and runState.room and runState.room < runState.total and not shorter then
			text = text .. DOT .. orange .. ("bags full after %d"):format(runState.room) .. "|r"
		end
		return text
	end
	local parts = {}
	if cast then
		local time = CR.Time(cast * math.max(1, amount))
		if shorter then parts[1] = amount > 1 and ("%d in %s"):format(amount, time) or ("Takes " .. time)
		else parts[1] = "Crafting time: " .. time .. (amount > 1 and (" for %d"):format(amount) or "") end
	end
	if mode == "full" and room then
		if room < amount then
			parts[#parts + 1] = orange .. ("bags hold %d"):format(room) .. "|r"
		else
			parts[#parts + 1] = ("room for %d%s"):format(room, room >= ROOM_LIMIT and "+" or "")
		end
	end
	return table.concat(parts, DOT)
end

function CR.Paint()
	local strip = Profit.Strip and Profit.Strip()
	if not strip then return end
	local db = P.DB()
	local current = Profit.Current()
	local mode = db and db.createRow or "off"
	if mode == "off" or not current then strip.create:SetText("") return end
	local amount, cast, room, now = CR.Amount(), CR.CastSeconds(current.spell), mode == "full" and CR.RoomFor(current) or nil, GetTime()
	strip.create:SetText(CR.Text(mode, amount, cast, room, run, now))
	local width = Plain(strip.create:GetUnboundedStringWidth(), "number")
	if width and width > CR.LineWidth() then strip.create:SetText(CR.Text(mode, amount, cast, room, run, now, true)) end
end

-- The width the Create row has: from the card's left edge to Track Recipe's box (8 apart). 0.99.378: the row lies
-- left of Track Recipe (it was right-aligned at the form's edge, over Track Recipe's label, and never seen).
function CR.LineWidth()
	local form = Profit.Form and Profit.Form()
	local width = form and Plain(form:GetWidth(), "number") or 360
	return width - Profit.CARD.LEFT - Profit.CARD.TRACK_LEFT - 8
end

-- Bag changes count only while the form shows a recipe.
bagEvents:SetScript("OnEvent", Guard(function()
	CR.ForgetRoom()
	CR.Paint()
end))
local function WatchBags(on)
	bagEvents:UnregisterAllEvents()
	if on then bagEvents:RegisterEvent("BAG_UPDATE_DELAYED") end
end

P.Listen("recipeSelected", function(recipe)
	CR.ForgetRoom()
	local db = P.DB()
	WatchBags(recipe ~= nil and db and db.createRow == "full")
	if not recipe and run then EndRun() end
	CR.Paint()
end)
P.Listen("refresh", function() CR.ForgetRoom() CR.Paint() end)

-- The art of Blizzard's Filter button (Blizzard_Menu Mainline MenuTemplates.xml, the Filter dropdown template:
-- common-dropdown-b-button and its -hover / -pressed / -pressedhover, 4 outside the button). The atlas has the yellow
-- arrow drawn into its right end; plain = true draws it without: the atlas's left 74 % stretched, then its left end
-- (11 of 97 px) mirrored as the right end (report 2026-10-11, "Minimize should not have an arrow").
local BUTTON_ATLAS = "common-dropdown-b-button"
local CAP_U, CAP_W, BODY_U = 11 / 97, 11, 0.74

local function AtlasCoords(atlas)
	local info = C_Texture and C_Texture.GetAtlasInfo and Call(C_Texture.GetAtlasInfo, atlas)
	if type(info) ~= "table" then return nil end
	local file = info.file or info.filename
	local l, r = Plain(info.leftTexCoord, "number"), Plain(info.rightTexCoord, "number")
	local t, b = Plain(info.topTexCoord, "number"), Plain(info.bottomTexCoord, "number")
	if not (file and l and r and t and b) or (type(file) ~= "number" and type(file) ~= "string") then return nil end
	return file, l, r, t, b
end

local function PaintArt(button, state)
	local atlas = BUTTON_ATLAS .. (state and ("-" .. state) or "")
	if not button.plain then button.bg:SetAtlas(atlas) return end
	local file, l, r, t, b = AtlasCoords(atlas)
	if not file then -- no atlas info: the whole atlas, arrow and all, rather than nothing
		button.bg:SetAtlas(atlas)
		button.bg:SetPoint("BOTTOMRIGHT", 4, -4)
		button.cap:Hide()
		return
	end
	button.bg:SetTexture(file)
	button.bg:SetTexCoord(l, l + (r - l) * BODY_U, t, b)
	button.bg:SetPoint("BOTTOMRIGHT", 4 - CAP_W, -4)
	button.cap:SetTexture(file)
	button.cap:SetTexCoord(l + (r - l) * CAP_U, l, t, b) -- left > right: mirrored
	button.cap:Show()
end

-- A button in that art: bg (and, plain, the right end cap), the states on hover and press. opts = { plain, font,
-- hoverFont }.
local function ArtButton(parent, opts)
	local button = CreateFrame("Button", nil, parent)
	button.plain = opts.plain
	button.bg = button:CreateTexture(nil, "BACKGROUND")
	button.bg:SetPoint("TOPLEFT", -4, 4)
	button.bg:SetPoint("BOTTOMRIGHT", 4, -4)
	button.cap = button:CreateTexture(nil, "BACKGROUND")
	button.cap:SetPoint("TOPRIGHT", 4, 4)
	button.cap:SetPoint("BOTTOMRIGHT", 4, -4)
	button.cap:SetWidth(CAP_W)
	button.cap:Hide()
	button:SetNormalFontObject(opts.font or GameFontNormal)
	button:SetHighlightFontObject(opts.hoverFont or GameFontHighlight)
	button:SetPushedTextOffset(2, -1) -- Blizzard's displaced text (SetDisplacedRegions 2, -1)
	local function State(self, down)
		local over = self:IsMouseOver()
		PaintArt(self, down and (over and "pressedhover" or "pressed") or (over and "hover" or nil))
	end
	button:SetScript("OnEnter", function(self) State(self, false) end)
	button:SetScript("OnLeave", function(self) PaintArt(self, nil) end)
	button:SetScript("OnMouseDown", function(self) State(self, true) end)
	button:SetScript("OnMouseUp", function(self) State(self, false) end)
	PaintArt(button, nil)
	return button
end

-- Minimize / Maximize beside the Filter button (report 2026-10-11): every category of the recipe list folded or opened
-- in one click. The Filter is made narrower and the search box ends at our button; the categories are the list's own
-- tree nodes (SetCollapsed, as Blizzard_Professions.lua does when it builds the list). The Filter's art without its
-- arrow, the small font (report 2026-10-11: "no arrow, a smaller font").
-- The categories of the list on screen: ours while Unlearned's list stands over Blizzard's (report 20261014-050921:
-- "..." - the button folded Blizzard's list under ours), else
-- Blizzard's.
local function Categories(list)
	local U = ns.ProfessionUnlearned
	local ours = U and U.FoldNodes and U.FoldNodes()
	if ours then return ours end
	local box = list.ScrollBox
	local ok, provider = pcall(box.GetDataProvider, box)
	if not (ok and type(provider) == "table" and provider.GetChildrenNodes) then return {} end
	local okNodes, nodes = pcall(provider.GetChildrenNodes, provider)
	local out = {}
	for _, node in ipairs(okNodes and type(nodes) == "table" and nodes or {}) do
		local data = node.GetData and node:GetData()
		if type(data) == "table" and data.categoryInfo then out[#out + 1] = node end
	end
	return out
end

local function AnyOpen(list)
	for _, node in ipairs(Categories(list)) do
		if not node:IsCollapsed() then return true end
	end
	return false
end

local function FoldButton(list)
	local filter, search = list.FilterDropdown, list.SearchBox
	if type(filter) ~= "table" or type(search) ~= "table" or type(list.ScrollBox) ~= "table" then return end
	local button = ArtButton(list, { plain = true, font = GameFontNormalSmall, hoverFont = GameFontHighlightSmall })
	button:SetSize(70, 18)
	pcall(filter.SetWidth, filter, 70)
	button:SetPoint("RIGHT", filter, "LEFT", -4, 0)
	search:SetPoint("RIGHT", button, "LEFT", -6, 0)
	-- The list fills a moment after it shows: an empty list read as all folded and said Maximize (report 2026-10-11).
	-- Before any category is there it says Minimize, and it is read again a frame and a short while after.
	local function Label()
		local cats = Categories(list)
		button:SetText((#cats == 0 or AnyOpen(list)) and "Minimize" or "Maximize")
	end
	local function LabelSoon() Label() C_Timer.After(0, Guard(Label)) C_Timer.After(0.3, Guard(Label)) end
	button:SetScript("OnClick", Guard(function()
		local fold = AnyOpen(list)
		local U = ns.ProfessionUnlearned
		local ours = U and U.FoldNodes and U.FoldNodes() ~= nil
		-- Every category folded without its own invalidation, then the list laid out once (report 20261014-060327: two
		-- seconds of lag per click with Unlearned on). TreeNodeMixin:SetCollapsed invalidates the whole provider unless
		-- told to skip (Blizzard_SharedXML/TreeListDataProvider.lua), and each invalidation lays out every row: 25
		-- categories over ~550 rows of ours were 25 layouts.
		local last
		for _, node in ipairs(Categories(list)) do
			if ours then U.SetFolded(node, fold, true) else pcall(node.SetCollapsed, node, fold, false, true) end
			last = node
		end
		if last and last.Invalidate then pcall(last.Invalidate, last) end
		Label()
	end))
	button:SetScript("OnShow", Guard(LabelSoon))
	list:HookScript("OnShow", Guard(LabelSoon))
	if list.ScrollBox.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
		pcall(list.ScrollBox.RegisterCallback, list.ScrollBox, ScrollBoxListMixin.Event.OnDataRangeChanged, Guard(Label), button)
	end
	Label()
	CR.RelabelFold = LabelSoon -- Unlearned's list shown or hidden: the label reads the other list
	CR.foldButton = button
	return button
end
CR.FoldButton = FoldButton

-- Folds that stay (the user, 2026-11-06: "...").
-- Blizzard's list remembers its folds only as the page hides (ProfessionsCraftingPageMixin:OnHide -> StoreCollapses)
-- and builds the list anew from that memory at every TRADE_SKILL_LIST_UPDATE (any bag change, a craft: its Init), so a
-- category folded since the window opened - by our Minimize or by its own header - opens again. Ours: the folds read
-- whenever the list on screen lays out again (OnDataRangeChanged: a fold, a scroll), per profession, and laid back onto
-- a list Blizzard built anew (another data provider), the next frame. Never while searching (Blizzard's search opens
-- every category). Only the tree nodes' own SetCollapsed, as the Minimize button; nothing of Blizzard's is written.
CR.folds = {} -- line -> categoryID -> true (folded) / false (open)
local function SearchingIn(list)
	local box = list.SearchBox
	local ok, has = pcall(function() return box and box.HasText and box:HasText() end)
	return ok and has == true
end
function CR.ReadFolds(list, line)
	local map = {}
	for _, node in ipairs(Categories(list)) do
		local data = node:GetData()
		local id = type(data) == "table" and type(data.categoryInfo) == "table" and data.categoryInfo.categoryID
		if type(id) == "number" then map[id] = node:IsCollapsed() == true end
	end
	if next(map) then CR.folds[line] = map end
end
function CR.LayFolds(list, line)
	local map = CR.folds[line]
	if not map then return false end
	local last
	for _, node in ipairs(Categories(list)) do
		local data = node:GetData()
		local id = type(data) == "table" and type(data.categoryInfo) == "table" and data.categoryInfo.categoryID
		local want = type(id) == "number" and map[id]
		if want ~= nil and (node:IsCollapsed() == true) ~= want then
			pcall(node.SetCollapsed, node, want, false, true)
			last = node
		end
	end
	if last and last.Invalidate then pcall(last.Invalidate, last) end
	return last ~= nil
end
function CR.KeepFolds(list)
	local box = list.ScrollBox
	if not (box and box.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event) then return end
	local seen -- the data provider the folds were last read from
	local function OnRange()
		local U = ns.ProfessionUnlearned
		if U and U.FoldNodes and U.FoldNodes() then return end -- ours over Blizzard's: Unlearned keeps its own folds
		local line = P.OpenLine()
		if not line or SearchingIn(list) then seen = nil return end
		local ok, provider = pcall(box.GetDataProvider, box)
		if not ok or provider == nil then return end
		if provider ~= seen then
			-- built anew: our folds back on, a frame later (not inside Blizzard's own layout); from then every fold of
			-- it (a header, Minimize: the provider's OnSizeChanged) is read at once
			seen = provider
			if provider.RegisterCallback and DataProviderMixin and DataProviderMixin.Event then
				pcall(provider.RegisterCallback, provider, DataProviderMixin.Event.OnSizeChanged, Guard(function()
					local _, current = pcall(box.GetDataProvider, box)
					if current == provider and P.OpenLine() == line and not SearchingIn(list) then CR.ReadFolds(list, line) end
				end), CR.folds)
			end
			C_Timer.After(0, Guard(function()
				local now = select(2, pcall(box.GetDataProvider, box))
				if now == seen and P.OpenLine() == line and not SearchingIn(list) then CR.LayFolds(list, line) end
			end))
		else
			CR.ReadFolds(list, line)
		end
	end
	pcall(box.RegisterCallback, box, ScrollBoxListMixin.Event.OnDataRangeChanged, Guard(OnRange), CR.folds)
end

-- The place in the list kept while searching (report 20261124-234856: "agil" typed, the list jumped to the top again
-- and again). ProfessionsCraftingPageMixin:Init rebuilds the list on every TRADE_SKILL_LIST_UPDATE and, with text in
-- the search box, with DiscardScrollPosition (Blizzard_ProfessionsCrafting.lua). The player's own scroll is read from
-- OnScroll on the list they scrolled (a rebuild's jump comes with a new data provider and is not read); after a
-- rebuild with the same search text the list goes back there. A new text starts at the top, as Blizzard does.
function CR.KeepSearchScroll(page, list)
	local box = list and list.ScrollBox
	if not (box and box.RegisterCallback and box.GetDerivedScrollOffset and box.ScrollToOffset and BaseScrollBoxEvents) then return end
	if type(page.Init) ~= "function" then return end
	local kept = { text = nil, offset = 0, provider = nil }
	local function Text()
		local ok, text = pcall(function() return list.SearchBox:GetText() end)
		return ok and Plain(text, "string") or ""
	end
	local function Provider() return select(2, pcall(box.GetDataProvider, box)) end
	pcall(box.RegisterCallback, box, BaseScrollBoxEvents.OnScroll, Guard(function()
		local provider = Provider()
		if kept.provider == nil then kept.provider = provider end -- the list built before this hook went in
		if provider ~= kept.provider then return end -- a rebuild's jump, not the player
		local ok, offset = pcall(box.GetDerivedScrollOffset, box)
		if ok and type(offset) == "number" then kept.text, kept.offset = Text(), offset end
	end), CR.folds)
	-- OnDataProviderReassigned comes before SetDataProvider's ScrollToBegin (ScrollBox.lua): read a frame later.
	if not (ScrollBoxListMixin and ScrollBoxListMixin.Event and ScrollBoxListMixin.Event.OnDataProviderReassigned) then return end
	pcall(box.RegisterCallback, box, ScrollBoxListMixin.Event.OnDataProviderReassigned, function() C_Timer.After(0, Guard(function()
		local text = Text()
		local provider = Provider()
		local restore = text ~= "" and provider ~= kept.provider and text == kept.text and kept.offset > 0
		kept.provider = provider
		if restore then
			pcall(box.ScrollToOffset, box, kept.offset, ScrollBoxConstants and ScrollBoxConstants.NoScrollInterpolation)
		elseif text ~= kept.text then
			kept.text, kept.offset = text, 0
		end
	end)) end, CR.folds)
end

-- Unlearned (reports 2026-10-11): the recipes not learned yet, in the list on the left. Forever's Filter menu has no
-- Learned / Unlearned (Camelot Professions.SetupFilterMenu keeps Has skill up, Have Materials and Slots only), and the
-- client's own filter does nothing there: 0.87.44 set C_TradeSkillUI.SetShowUnlearned(true) and the list did not
-- change (report 2026-10-11, screenshot 100000: Unlearned ticked, the same learned recipes) - Forever's
-- GetFilteredRecipeIDs / GetAllRecipeIDs answer only what you know (/spookie profprobe line 3). So while it is ticked
-- Unlearned.lua's list of ours lies over Blizzard's ScrollBox: Blizzard's categories with the recipes not learned yet
-- (our recipe data) above the ones you know in each (report 2026-10-12; why not rows in Blizzard's own list: see
-- there). Kept for the session (professions.showUnlearned, set off as the list is first hooked: FilterButton).
--   * What is ticked is our setting, never the client's read-back: the first build's box above the list re-read
--     GetShowUnlearned right after each click, the client answered false, and every tick was undone at once (report
--     2026-10-11: 13 clicks, the box never ticked, the setting saved as true).
--   * The client's own filter is left alone: 0.90.13 tried it once a session (Forever began answering unlearned
--     recipes on 2026-10-13), but Camelot's list build sets it back to Professions.GetDefaultShowUnlearned() - false -
--     after every rebuild, so Blizzard's list never shows them by design; the try went in 0.93 (workarounds audit
--     2026-10-18).
local UNLEARNED_ALPHA = 0.6

function CR.WantUnlearned()
	local db = P.DB()
	return db and P.WindowOn() and db.showUnlearned == true or false
end

-- Our list (Unlearned.lua) shown or hidden as the setting says.
function CR.ApplyUnlearned()
	local U = ns.ProfessionUnlearned
	if U and U.Update then U.Update() end
	return true
end

-- The menu's Unlearned: the setting flipped, the list follows at once.
function CR.ToggleUnlearned()
	local db = P.DB()
	if not db then return end
	db.showUnlearned = not (db.showUnlearned == true)
	CR.ApplyUnlearned()
	if CR.ValidateFilter then CR.ValidateFilter() end
end

-- A row of Blizzard's list as it is initialised: an unlearned recipe dimmed, every other row as Blizzard left it.
function CR.DimRow(row, node)
	if type(row) ~= "table" or not row.SetAlpha then return end
	local data = type(node) == "table" and node.GetData and node:GetData() or node
	local info = type(data) == "table" and data.recipeInfo
	-- A category name wider than its row (report 20261124-234856: "..." broke over two lines
	-- into the row below): one line, the text made just small enough, never under 80%. Reset on every row: rows are reused.
	local fs = row.ButtonText
	if type(fs) == "table" and fs.SetTextScale then
		pcall(fs.SetTextScale, fs, 1)
		if type(data) == "table" and data.categoryInfo and fs.GetUnboundedStringWidth then
			local okW, full = pcall(fs.GetUnboundedStringWidth, fs)
			local room = fs:GetWidth()
			if okW and type(full) == "number" and room and room > 0 and full > room then
				pcall(fs.SetTextScale, fs, math.max(0.8, room / full))
			end
		end
	end
	local unlearned = type(info) == "table" and Plain(info.learned, "boolean") == false
	row:SetAlpha(unlearned and UNLEARNED_ALPHA or 1)
end

--------------------------------------------------------------------------------
-- Our Filter button (report 2026-10-11: Unlearned belongs under Filter, beside Has skill up). Blizzard's Filter is a
-- DropdownButton whose menu we may not open or add to from addon code (rulebook 5.4), so ours takes its place: the
-- same size and art (Blizzard's made see-through and deaf out of combat, ours over it), "Filter", the arrow, the red
-- reset X when a filter is not the default, and ns.DropdownMenu with the entries of Camelot's
-- Professions.SetupFilterMenu (Blizzard_ProfessionsTemplates Camelot/Blizzard_Professions.lua + the shared
-- InitSkillUpFilter / InitMakeableFilter / InitSlotsFilter), the same C_TradeSkillUI calls, plus Unlearned. Each set
-- fires TRADE_SKILL_LIST_UPDATE and Blizzard's window rebuilds its own list, as from its own menu.
--------------------------------------------------------------------------------

local function UI() return C_TradeSkillUI or {} end
local function Flag(fn) return fn and Plain(Call(fn), "boolean") == true or false end

local function Gathering()
	local prof = _G.Professions
	if type(prof) ~= "table" or not (prof.GetProfessionType and prof.GetProfessionInfo and prof.ProfessionType) then return false end
	local ok, kind = pcall(function() return prof.GetProfessionType(prof.GetProfessionInfo()) end)
	return ok and kind ~= nil and kind == prof.ProfessionType.Gathering
end

local function SlotCount()
	local ui = UI()
	return ui.GetAllFilterableInventorySlotsCount and Plain(Call(ui.GetAllFilterableInventorySlotsCount), "number") or 0
end

local function SlotShown(index)
	local ui = UI()
	return not (ui.IsInventorySlotFiltered and Plain(Call(ui.IsInventorySlotFiltered, index), "boolean") == true)
end

-- Blizzard's SetAllInventorySlotsFiltered (Check All = true, Uncheck All = false), our own loop.
local function SetAllSlots(shown)
	local ui = UI()
	if not ui.SetInventorySlotFilter then return end
	for index = 1, SlotCount() do Call(ui.SetInventorySlotFilter, index, shown) end
end

-- Filters as the window starts: no skill-up or materials filter, every slot, learned only (the client's default;
-- Blizzard's own default turns Unlearned on, Professions.SetDefaultFilters).
function CR.FiltersDefault()
	local ui = UI()
	if Flag(ui.GetOnlyShowSkillUpRecipes) or Flag(ui.GetOnlyShowMakeableRecipes) then return false end
	if Flag(ui.AreAnyInventorySlotsFiltered) then return false end
	return not CR.WantUnlearned()
end

-- The red X: every filter back to the default, as Blizzard's reset does for the parts its Camelot menu has.
function CR.ResetFilters()
	local ui = UI()
	if ui.SetOnlyShowSkillUpRecipes and Flag(ui.GetOnlyShowSkillUpRecipes) then Call(ui.SetOnlyShowSkillUpRecipes, false) end
	if ui.SetOnlyShowMakeableRecipes and Flag(ui.GetOnlyShowMakeableRecipes) then Call(ui.SetOnlyShowMakeableRecipes, false) end
	if ui.ClearInventorySlotFilter and Flag(ui.AreAnyInventorySlotsFiltered) then Call(ui.ClearInventorySlotFilter) end
	if ui.GetShowLearned and ui.SetShowLearned and Plain(Call(ui.GetShowLearned), "boolean") == false then Call(ui.SetShowLearned, true) end
	local db = P.DB()
	if db then db.showUnlearned = false end
	CR.ApplyUnlearned()
end

-- The menu (ns.DropdownMenu's generator): Camelot's entries in Camelot's order, then Unlearned.
function CR.FilterMenu(_, root)
	local ui = UI()
	root:SetTag("SPOOKIEUI_PROFESSIONS_FILTER")
	root:CreateTitle(FILTER or "Filter") -- the Blizzard look's metal title band (an empty band without it, 0.90.13)
	if ui.GetOnlyShowSkillUpRecipes and ui.SetOnlyShowSkillUpRecipes and not Flag(ui.IsTradeSkillGuild) then
		root:CreateCheckbox(TRADESKILL_FILTER_HAS_SKILL_UP or "Has skill up", function() return Flag(ui.GetOnlyShowSkillUpRecipes) end, function()
			Call(ui.SetOnlyShowSkillUpRecipes, not Flag(ui.GetOnlyShowSkillUpRecipes))
		end)
	end
	if ui.GetOnlyShowMakeableRecipes and ui.SetOnlyShowMakeableRecipes then
		root:CreateCheckbox(CRAFT_IS_MAKEABLE or "Have Materials", function() return Flag(ui.GetOnlyShowMakeableRecipes) end, function()
			Call(ui.SetOnlyShowMakeableRecipes, not Flag(ui.GetOnlyShowMakeableRecipes))
		end)
	end
	-- Ours (Unlearned.lua), whatever the client's filter does; a gathering line has no recipes to list.
	if not Gathering() then
		root:CreateCheckbox(TRADE_SKILLS_UNLEARNED_TAB or "Unlearned", CR.WantUnlearned, CR.ToggleUnlearned) -- the game's own word
	end
	if not Gathering() and ui.SetInventorySlotFilter and SlotCount() > 0 then
		local slots = root:CreateButton(TRADESKILL_FILTER_SLOTS or "Slots")
		slots:CreateButton(CHECK_ALL or "Check All", function() SetAllSlots(true) return ns.MenuResponse.Refresh end)
		slots:CreateButton(UNCHECK_ALL or "Uncheck All", function() SetAllSlots(false) return ns.MenuResponse.Refresh end)
		for index = 1, SlotCount() do
			local name = ui.GetFilterableInventorySlotName and Plain(Call(ui.GetFilterableInventorySlotName, index), "string")
			slots:CreateCheckbox(name or ("Slot " .. index), SlotShown, function(i)
				Call(ui.SetInventorySlotFilter, i, not SlotShown(i))
			end, index)
		end
	end
end

-- Blizzard's Filter out of sight and out of the mouse's way (ours sits over it), or back; out of combat only.
local swapWant, swapFrame
local function SwapBlizzardFilter(filter, hide)
	swapWant = hide
	if InCombatLockdown and InCombatLockdown() then
		swapFrame = swapFrame or CreateFrame("Frame")
		swapFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		swapFrame:SetScript("OnEvent", Guard(function(self)
			self:UnregisterAllEvents()
			SwapBlizzardFilter(filter, swapWant)
		end))
		return false
	end
	pcall(filter.SetAlpha, filter, hide and 0 or 1)
	pcall(filter.EnableMouse, filter, not hide)
	local reset = filter.ResetButton
	if type(reset) == "table" and reset.EnableMouse then pcall(reset.EnableMouse, reset, not hide) end
	return true
end

local function FilterButton(list)
	local filter = list.FilterDropdown
	if type(filter) ~= "table" or type(list.ScrollBox) ~= "table" then return end
	local button = ArtButton(list, { font = GameFontNormal, hoverFont = GameFontNormal })
	button:SetAllPoints(filter)
	button:SetFrameLevel((Plain(filter:GetFrameLevel(), "number") or 1) + 5)
	button:SetText(FILTER or "Filter")
	-- The reset X (UIResetButtonTemplate's art, where the template puts it: centred on the top right corner).
	local reset = CreateFrame("Button", nil, button)
	reset:SetSize(23, 23)
	reset:SetPoint("CENTER", button, "TOPRIGHT", -3, 0)
	reset:SetNormalAtlas("auctionhouse-ui-filter-redx")
	reset:SetHighlightAtlas("auctionhouse-ui-filter-redx", "ADD")
	local highlight = reset:GetHighlightTexture()
	if highlight then highlight:SetAlpha(0.4) end
	reset:Hide()
	button.reset = reset
	local function Validate() reset:SetShown(not CR.FiltersDefault()) end
	CR.ValidateFilter = Validate
	reset:SetScript("OnClick", Guard(function()
		CR.ResetFilters()
		reset:Hide()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end))
	-- Blizzard's look (report 20261013-144622: "...", it sits in Blizzard's window).
	button:SetScript("OnClick", Guard(function(self) ns.DropdownMenu(self, CR.FilterMenu, { style = "blizzard" }) end))
	-- ns.ContextMenu runs this after every pick: the X follows the filters at once.
	button.onMenuPick = Guard(Validate)
	-- Set again on every open (the client may start a session with its own value).
	local function OnOpen() CR.ApplyUnlearned() Validate() end
	list:HookScript("OnShow", Guard(function() OnOpen() C_Timer.After(0.3, Guard(OnOpen)) end))
	local box = list.ScrollBox
	if box.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
		if ScrollBoxListMixin.Event.OnInitializedFrame then
			pcall(box.RegisterCallback, box, ScrollBoxListMixin.Event.OnInitializedFrame, Guard(function(_, row, node) CR.DimRow(row, node) end), button)
		end
		pcall(box.RegisterCallback, box, ScrollBoxListMixin.Event.OnDataRangeChanged, Guard(Validate), button)
	end
	-- Unlearned starts off in every session, as Blizzard's own filters do (report 20261013-144622: "..." - the tick was remembered from the last time). This runs once per session, as the window's list
	-- is first hooked.
	local db = P.DB()
	if db then db.showUnlearned = false end
	-- With the Recipes window (options audit 2026-10-18: any feature swapped it in, the Next rank alert alone too).
	local function Switch()
		local on = P.WindowOn()
		button:SetShown(on)
		SwapBlizzardFilter(filter, on)
	end
	P.Listen("refresh", function() Switch() if list:IsVisible() then OnOpen() end end)
	Switch()
	if list:IsVisible() then OnOpen() else Validate() end
	CR.filterButton = button
	return button
end
CR.FilterButton = FilterButton

local hooked -- the crafting page hooked (once per frame)
function CR.Hook()
	local page = Page()
	if not page or hooked == page then return end
	hooked = page
	local box = page.CreateMultipleInputBox
	if type(box) == "table" and box.HookScript then
		box:HookScript("OnTextChanged", Guard(CR.Paint))
		for _, key in ipairs({ "IncrementButton", "DecrementButton" }) do
			local arrow = box[key]
			if type(arrow) == "table" and arrow.HookScript then arrow:HookScript("OnClick", Guard(CR.Paint)) end
		end
	end
	for _, key in ipairs({ "CreateAllButton", "CreateButton" }) do
		local button = page[key]
		if type(button) == "table" and button.HookScript then
			button:HookScript("OnClick", Guard(function()
				local db = P.DB()
				if db and db.createRow ~= "off" then Arm() end
			end))
		end
	end
	local frame = _G.ProfessionsFrame
	if frame then frame:HookScript("OnHide", Guard(function() WatchBags(false) if run then EndRun() end end)) end
	if type(page.RecipeList) == "table" then
		Guard(FoldButton)(page.RecipeList)
		Guard(CR.KeepFolds)(page.RecipeList)
		Guard(CR.KeepSearchScroll)(page, page.RecipeList)
		Guard(FilterButton)(page.RecipeList)
		local U = ns.ProfessionUnlearned -- Unlearned.lua loads after this file
		if U and U.Attach then Guard(U.Attach)(page.RecipeList) end
	end
end
