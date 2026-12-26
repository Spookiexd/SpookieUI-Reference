-- Find anything, an item's own panel (0.99.522; reports 20261214-193324, -193502, -193602: "...", "Molten Core isn't open", "when you click on Elemental
-- Fire ... a sliding panel going to the left that has options like Show farms and displays the AH price or vendor price,
-- whatever is highest"). Approved mock-up: docs/mockups/find-material-v1.
--   A click on an item's row slides it out from behind the search panel, to its left: the item, its higher price, and
--     what one can do. Show farms: who drops it, the likeliest first - the open world, the rares, the dungeons, and the
--     raids not open yet last and grey. A click on one marks its places, and the map glides to it beside the panels.
--   What a row says is the Classic database's drop chance, "1 in 6 kills". No pace and no respawn time: neither is known
--     on Forever (the user, 2026-12-14: "...").
-- Who drops it and where: FindWorld.lua W.Farms. One panel per search panel (the map's, the minimap's), made at the
-- first click on an item. A child of the search panel: it goes when that one goes.

local _, ns = ...

local Rail = ns.MapRail
local Guard = ns.Guard("find item")
local Plain = ns.Plain

local MP = {}
ns.MaterialPanel = MP

local WIDTH, PAD, GAP = 286, 12, 8
local HEAD, ACTION, ROW, GROUP, BACK = 58, 32, 28, 20, 22
local ICONS = "Interface\\Icons\\"
MP.WIDTH, MP.GAP = WIDTH, GAP
MP.HOURGLASS = "Interface\\Common\\mini-hourglass"
local GROUPS = { { "open", "Open world" }, { "rare", "Rare, not always up" }, { "dungeon", "In dungeons" }, { "closed", "Not open yet" } }

-- What one of an item is worth: copper and where, the higher of the newest Auction House price and the vendor's.
function MP.Price(itemID)
	local A = ns.Auction
	local latest = A and A.Latest and ns.Call(A.Latest, tostring(itemID))
	local auction = type(latest) == "table" and Plain(latest.price, "number") or nil
	local vendor = Plain(select(11, ns.Call(C_Item.GetItemInfo, itemID)), "number")
	if vendor and vendor <= 0 then vendor = nil end
	if auction and (not vendor or auction >= vendor) then return auction, "Auction House" end
	if vendor then return vendor, "Vendor" end
	return nil
end

-- A price in its two largest coins, for a row.
function MP.Short(copper)
	if copper >= 10000 then copper = copper - copper % 100 end
	if copper >= 1000000 then copper = copper - copper % 10000 end
	return ns.Money(copper)
end

-- "1 in 6 kills" from a source of the pack (FindWorld.lua W.Sources).
function MP.Chance(src)
	local pct = src.pct
	if pct == nil then return "" end
	if pct == 0 then return "under 1 %" end
	if pct >= 90 then return "Almost always" end
	return ("1 in %d %s"):format(math.max(1, math.floor(100 / pct + 0.5)), src.how == "skin" and "skins" or "kills")
end

-- The farms a panel has the height for: every group keeps its first as long as it can, the open world its three. The
-- list's order stays. room: what is left for rows and headings.
function MP.Fit(farms, room)
	local n = {}
	for _, f in ipairs(farms) do
		n[f.kind] = n[f.kind] or 0
		n[f.kind] = n[f.kind] + 1
	end
	local function Height()
		local h = 0
		for _, count in pairs(n) do if count > 0 then h = h + GROUP + count * ROW end end
		return h
	end
	for _, step in ipairs({ { "closed", 1 }, { "dungeon", 1 }, { "rare", 1 }, { "open", 3 }, { "closed", 0 }, { "dungeon", 0 }, { "rare", 0 }, { "open", 1 } }) do
		while Height() > room and (n[step[1]] or 0) > step[2] do n[step[1]] = n[step[1]] - 1 end
	end
	local out, taken = {}, {}
	for _, f in ipairs(farms) do
		taken[f.kind] = (taken[f.kind] or 0) + 1
		if taken[f.kind] <= n[f.kind] then out[#out + 1] = f end
	end
	return out
end

-- The nearest vendor of your side or neutral that sells the item (Data/ReagentVendors.lua: classic-db's vendor lists),
-- as a world point - or nil. 2026-12-22, the user searching Deathweed: "..." - a vendor's item is
-- bought: "Buy it" comes first, with the vendor's name.
function MP.NearestSeller(itemID)
	local data = ns.Data and ns.Data.ReagentVendors
	local list = data and data.items and itemID and data.items[itemID]
	local Nav = ns.Nav
	if not (list and Nav and Nav.Measure) then return nil end
	local side = ns.MySide and ns.MySide() or nil
	local best, least
	for token in list:gmatch("[^,]+") do
		local v = data.vendors[tonumber(token:match("%d+"))]
		if v and (v[2] == "N" or v[2] == side) then
			local place = { c = v[3], wx = v[4], wy = v[5], wz = v[6], title = v[1] }
			local yards = Nav.Measure(place)
			if yards and (not least or yards < least) then best, least = place, yards end
		end
	end
	return best
end

local function Build(p)
	local W, F = ns.FindWorld, ns.MapFind
	local frame = CreateFrame("Frame", nil, p.frame)
	frame:SetFrameLevel(math.max(1, p.frame:GetFrameLevel() - 3)) -- (it comes out from behind the search panel)
	frame:SetSize(WIDTH, HEAD)
	frame:EnableMouse(true)
	frame:Hide()
	Rail.PanelArt(frame)
	local m = { frame = frame, rows = {}, heads = {}, actions = {} }
	local entry, view, chosen, marked -- the row it is of; "home" / "farms"; the chosen farm; the marker this panel put on the map

	local function Place(dx)
		frame:ClearAllPoints()
		frame:SetPoint("TOPRIGHT", p.frame, "TOPLEFT", -GAP + (dx or 0), 0)
	end

	local icon = frame:CreateTexture(nil, "ARTWORK")
	icon:SetSize(34, 34)
	icon:SetPoint("TOPLEFT", PAD, -12)
	icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
	local name = Rail.Font(frame, "GameFontHighlight")
	name:SetPoint("TOPLEFT", PAD + 43, -14)
	name:SetWidth(WIDTH - PAD * 2 - 43 - 24)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)
	local price = Rail.Font(frame, "GameFontHighlightSmall")
	price:SetPoint("TOPLEFT", PAD + 43, -32)
	price:SetJustifyH("LEFT")
	local x = Rail.CloseX(frame, function() m.Close() end)
	x:ClearAllPoints()
	x:SetPoint("TOPRIGHT", -8, -10)
	local rule = frame:CreateTexture(nil, "ARTWORK")
	rule:SetPoint("TOPLEFT", PAD, -HEAD + 4)
	rule:SetPoint("TOPRIGHT", -PAD, -HEAD + 4)
	rule:SetHeight(1)
	rule:SetColorTexture(Rail.Gold())
	rule:SetAlpha(0.25)
	m.name, m.price = name, price
	-- (the item's own tooltip on its icon and name)
	local hit = CreateFrame("Frame", nil, frame)
	hit:SetPoint("TOPLEFT", PAD, -10)
	hit:SetSize(WIDTH - PAD * 2 - 24, 38)
	hit:EnableMouse(true)
	hit:SetScript("OnEnter", Guard(function(self)
		if not entry then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetItemByID(entry.world.item)
		GameTooltip:Show()
	end))
	hit:SetScript("OnLeave", function() GameTooltip:Hide() end)

	local function Highlight(button)
		local hl = button:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
		hl:SetBlendMode("ADD")
		hl:SetAlpha(0.6)
	end

	-- What one can do
	for index = 1, 5 do
		local b = CreateFrame("Button", nil, frame)
		b:SetSize(WIDTH - 16, ACTION)
		b:SetPoint("TOPLEFT", 8, -(HEAD + 2 + (index - 1) * ACTION))
		Highlight(b)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetSize(22, 22)
		b.icon:SetPoint("LEFT", 4, 0)
		b.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
		b.text = Rail.Font(b, "GameFontHighlight")
		b.text:SetPoint("LEFT", 36, 0)
		b.right = Rail.Font(b, "GameFontDisableSmall")
		b.right:SetPoint("RIGHT", -6, 0)
		b:SetScript("OnClick", Guard(function(self) if self.act then self.act() end end))
		m.actions[index] = b
	end

	-- What its drops need (W.Needs: "Needs Cenarion Beacon in your bags, in Felwood"), under what one can do
	local need = Rail.Font(frame, "GameFontHighlightSmall")
	need:SetWidth(WIDTH - PAD * 2)
	need:SetJustifyH("LEFT")
	need:SetTextColor(W.NEED_COLOR[1], W.NEED_COLOR[2], W.NEED_COLOR[3])
	need:Hide()
	m.need = need

	-- The farms
	local back = CreateFrame("Button", nil, frame)
	back:SetSize(WIDTH - 16, BACK)
	back:SetPoint("TOPLEFT", 8, -HEAD)
	Highlight(back)
	back.text = Rail.Font(back, "GameFontNormalSmall")
	back.text:SetPoint("LEFT", 4, 0)
	back.text:SetText("< Back")
	back:SetScript("OnClick", Guard(function() m.Show("home") end))
	m.back = back
	local guide = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	guide:SetHeight(24)
	guide:SetPoint("BOTTOMLEFT", PAD, 12)
	guide:SetPoint("BOTTOMRIGHT", -PAD, 12)
	guide:SetText("Guide me there")
	guide:SetScript("OnClick", Guard(function() if chosen then p.GuideTo(chosen.place, chosen.name) end end))
	m.guide = guide

	local function FarmTip(row)
		local f = row.farm
		if not f then return end
		Rail.TipLeft(row, frame, Rail.PANEL_GAP)
		GameTooltip:AddLine(f.name, Rail.White())
		GameTooltip:AddLine((f.level and (f.level .. "  ") or "") .. (f.where or ""), Rail.Grey())
		GameTooltip:AddLine(W.SourceLine(f.src, entry.name), Rail.White())
		W.NeedLine(GameTooltip, entry.world.id)
		if f.kind == "closed" then GameTooltip:AddLine("Not open yet", 1, 0.5, 0.25)
		elseif f.place then GameTooltip:AddLine("Click: show on the map", Rail.Green()) end
		GameTooltip:Show()
	end
	local function Row(index)
		local row = m.rows[index]
		if row then return row end
		row = CreateFrame("Button", nil, frame)
		row:SetSize(WIDTH - 16, ROW)
		Highlight(row)
		row.mark = row:CreateTexture(nil, "BACKGROUND")
		row.mark:SetAllPoints()
		row.mark:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
		row.mark:SetBlendMode("ADD")
		row.mark:SetAlpha(0.55)
		row.right = Rail.Font(row, "GameFontHighlightSmall", 11)
		row.right:SetPoint("RIGHT", -6, 0)
		row.name = Rail.Font(row, "GameFontHighlight")
		row.name:SetPoint("TOPLEFT", 4, -2)
		row.name:SetWidth(WIDTH - 16 - 4 - 90)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.name.cutWithTip = true
		row.where = Rail.Font(row, "GameFontHighlightSmall")
		row.where:SetPoint("TOPLEFT", 4, -15)
		row.where:SetWidth(WIDTH - 16 - 4 - 90)
		row.where:SetJustifyH("LEFT")
		row.where:SetWordWrap(false)
		row.where:SetTextColor(Rail.Grey())
		row.where.cutWithTip = true
		row:SetScript("OnEnter", Guard(FarmTip))
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", Guard(function(self) if self.farm and self.farm.place then m.Choose(self.farm) end end))
		m.rows[index] = row
		return row
	end
	local function Head(index)
		local h = m.heads[index]
		if h then return h end
		h = { text = Rail.Font(frame, "GameFontNormalSmall"), glass = frame:CreateTexture(nil, "ARTWORK") }
		h.glass:SetTexture(MP.HOURGLASS)
		h.glass:SetSize(12, 12)
		m.heads[index] = h
		return h
	end

	local function Paint()
		for _, row in ipairs(m.rows) do
			local f = row:IsShown() and row.farm or nil
			local on = f ~= nil and f == chosen
			row.mark:SetShown(on)
			if f then
				if f.kind == "closed" then row.name:SetTextColor(Rail.Grey())
				elseif on then row.name:SetTextColor(Rail.Gold())
				else row.name:SetTextColor(Rail.White()) end
			end
		end
		guide:SetEnabled(chosen ~= nil and chosen.place ~= nil)
	end

	-- How much of the map this panel and the search panel hide, from its right edge (MapFind.lua F.Glide's third word).
	local function Cover() return p.kind == "map" and (WIDTH + GAP + p.frame:GetWidth() + Rail.PANEL_GAP + 44) or 0 end

	-- A farm chosen: its places on the map (the one this panel marked before goes), and the map beside the panels.
	function m.Choose(farm)
		chosen = farm
		local key = farm.hit and farm.kind ~= "dungeon" and farm.hit.key or nil
		if marked and marked ~= key then W.Unfind(marked) marked = nil end
		if key and not W.IsFound(key) then
			W.Find(key)
			marked = key
		end
		if farm.place then F.Glide(farm.place, nil, Cover()) end
		Paint()
	end

	local function Home(farms)
		local item, best, open = entry.world, nil, 0
		for _, f in ipairs(farms) do
			if f.kind == "open" then open = open + 1 end
			if not best and f.kind ~= "closed" and f.place then best = f end
		end
		local list = {}
		local seller = MP.NearestSeller(item.id)
		if seller then
			list[#list + 1] = { ICONS .. "INV_Misc_Coin_02", "Buy it", seller.title, function()
				p.GuideTo(seller, seller.title)
				F.Glide(seller, nil, Cover())
			end }
		end
		if #farms > 0 then
			list[#list + 1] = { ICONS .. "Ability_Tracking", "Show farms", open > 0 and (open == 1 and "1 place" or open .. " places") or "", function() m.Show("farms") end }
		end
		if (entry.reach and entry.reach.total or 0) > 0 then
			local on = W.IsFound(item.key)
			list[#list + 1] = { ICONS .. "INV_Misc_Map_01", on and "Take it off the map" or "Show all on the map", "", function()
				if W.IsFound(item.key) then W.Unfind(item.key) else
					W.Find(item.key)
					if entry.place then F.Glide(entry.place, nil, Cover()) end
				end
				m.Show("home")
			end }
		end
		local to = best and best.place or not best and #farms == 0 and entry.place or nil
		if to then
			list[#list + 1] = { ICONS .. "Ability_Hunter_Pathfinding", best and "Guide me to the best" or "Guide me to the nearest", "", function()
				p.GuideTo(to, best and best.name or entry.name)
				F.Glide(to, nil, Cover())
			end }
		end
		local farming, recorder = ns.FarmWindow, ns.FarmRecorder
		if farming and recorder and recorder.Enabled and recorder.Enabled() and #farms > 0 then
			list[#list + 1] = { ICONS .. "INV_Misc_Bag_10", "Open in Farming", "", function()
				farming.Open("farms", entry.name)
			end }
		end
		for index, b in ipairs(m.actions) do
			local a = list[index]
			b:SetShown(a ~= nil)
			if a then
				b.icon:SetTexture(a[1])
				b.text:SetText(a[2])
				b.right:SetText(a[3])
				b.act = a[4]
			end
		end
		local height = HEAD + 2 + #list * ACTION + 10
		local text = W.Needs(item.id)
		need:SetShown(text ~= nil)
		if text then
			need:ClearAllPoints()
			need:SetPoint("TOPLEFT", PAD, -(height - 4))
			need:SetText(text)
			height = height + (Plain(need:GetStringHeight(), "number") or 12) + 8
		end
		return height
	end

	-- the height there is under the panel's top: to the map's edge, or to the screen's
	local function Room()
		local top = Plain(p.frame:GetTop(), "number")
		local canvas = p.kind == "map" and WorldMapFrame and (WorldMapFrame.ScrollContainer or WorldMapFrame) or nil
		local bottom = canvas and Plain(canvas:GetBottom(), "number") or 0
		if not top then return math.huge end
		if canvas then bottom = bottom * canvas:GetEffectiveScale() / p.frame:GetEffectiveScale() end
		return top - bottom - 8
	end

	local function Farms(farms)
		local y, count, heads = HEAD + BACK, 0, 0
		farms = MP.Fit(farms, Room() - HEAD - BACK - 44)
		for _, group in ipairs(GROUPS) do
			local first = true
			for _, f in ipairs(farms) do
				if f.kind == group[1] then
					if first then
						first = false
						heads = heads + 1
						local h, closed = Head(heads), f.kind == "closed"
						h.glass:ClearAllPoints()
						h.glass:SetPoint("TOPLEFT", PAD, -(y + 5))
						h.glass:SetShown(closed)
						h.text:ClearAllPoints()
						h.text:SetPoint("TOPLEFT", closed and PAD + 16 or PAD, -(y + 5))
						h.text:SetText(group[2])
						h.text:Show()
						y = y + GROUP
					end
					count = count + 1
					local row = Row(count)
					row.farm = f
					row:ClearAllPoints()
					row:SetPoint("TOPLEFT", 8, -y)
					row.name:SetText(f.name)
					row.where:SetText((f.level and (f.level .. "  ") or "") .. (f.where or ""))
					row.right:SetText(MP.Chance(f.src))
					if f.kind == "closed" then row.right:SetTextColor(Rail.Grey()) else row.right:SetTextColor(Rail.White()) end
					row:Show()
					y = y + ROW
				end
			end
		end
		for index = count + 1, #m.rows do m.rows[index]:Hide() m.rows[index].farm = nil end
		for index = heads + 1, #m.heads do m.heads[index].text:Hide() m.heads[index].glass:Hide() end
		return y + 8 + 24 + 12
	end

	function m.Show(which)
		if not entry then return end
		view = which
		local farms = W.Farms(entry.world)
		local onFarms = which == "farms" and #farms > 0
		for _, b in ipairs(m.actions) do b:Hide() end
		for _, row in ipairs(m.rows) do row:Hide() row.farm = nil end
		for _, h in ipairs(m.heads) do h.text:Hide() h.glass:Hide() end
		need:Hide()
		back:SetShown(onFarms)
		guide:SetShown(onFarms)
		frame:SetHeight(onFarms and Farms(farms) or Home(farms))
		if onFarms then
			local kept
			for _, f in ipairs(farms) do if f == chosen then kept = f end end
			if kept then Paint()
			elseif farms[1].kind ~= "closed" and farms[1].place then m.Choose(farms[1])
			else chosen = nil Paint() end
		end
	end

	local function PaintHead()
		icon:SetTexture(select(2, W.Look(entry.world)))
		name:SetText(entry.name)
		local r, g, b = Rail.White()
		local quality = Plain(select(3, ns.Call(C_Item.GetItemInfo, entry.world.item)), "number")
		if quality and quality > 1 and C_Item.GetItemQualityColor then
			local qr, qg, qb = C_Item.GetItemQualityColor(quality)
			if type(qr) == "number" then r, g, b = qr, qg, qb end
		end
		name:SetTextColor(r, g, b)
		local copper, where = MP.Price(entry.world.item)
		price:SetText(copper and (ns.Money(copper) .. "  |cff9d9d9d" .. where .. "|r") or "|cff9d9d9dNo price yet|r")
	end

	-- A row of the search panel (MapFindData.lua ThingRow) whose thing is an item.
	function m.Open(e)
		if frame:IsShown() and not m.leaving and entry and entry.key == e.key then m.Close() return end
		local was = frame:IsShown() and not m.leaving
		if marked then W.Unfind(marked) end -- (the last item's chosen farm)
		entry, chosen, marked = e, nil, nil
		PaintHead()
		m.Show("home")
		m.leaving = nil
		if was then Place(0) else Rail.Arrive(frame, Place, 60, 0) end
	end
	function m.Close(instant)
		if not frame:IsShown() or m.leaving then
			if instant then m.leaving = nil Rail.Snap(frame, Place) end
			return
		end
		if instant then Rail.Snap(frame, Place) return end
		m.leaving = true
		Rail.Leave(frame, Place, 40, 0, function() m.leaving = nil end)
	end
	function m.Shown() return frame:IsShown() and not m.leaving end
	function m.Key() return m.Shown() and entry and entry.key or nil end
	function m.View() return view, chosen end
	-- (the client had not loaded the item: its vendor price and its quality come now)
	frame:SetScript("OnEvent", Guard(function(_, _, itemID) if entry and itemID == entry.world.item then PaintHead() end end))
	frame:SetScript("OnShow", function(self) self:RegisterEvent("GET_ITEM_INFO_RECEIVED") end)
	frame:SetScript("OnHide", function(self) self:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end)
	p.frame:HookScript("OnHide", function() m.Close(true) end)
	return m
end

-- The item panel of a search panel (MapFind.lua).
function MP.For(p)
	if not p.material then p.material = Build(p) end
	return p.material
end
