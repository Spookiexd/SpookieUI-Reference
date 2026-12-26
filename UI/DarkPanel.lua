-- The dark panel look the dungeon run window (docs/mockups/dungeon-run-v4) and Farming (docs/mockups/farming-v5) share:
-- the palette, plates and one-pixel edges, the soft shadow, numbers with coins, icon buttons, tick boxes, a menu, a list
-- that draws only the rows in view. No state, no events of its own; nothing is made before a window asks for it.
local _, ns = ...

local Plain = ns.Plain
-- (every file of ours is named with its .png: the client looks for .blp and .tga alone when a path has no extension)
local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\DungeonWindow\\"
local FONT = "Fonts\\FRIZQT__.TTF"
-- a white disc with a soft edge, 64 px (docs/tools/make-smooth-art.py)
local DISC = "Interface\\AddOns\\SpookieUI\\Media\\Textures\\Disc64.png"
local COIN = { g = "Interface\\MoneyFrame\\UI-GoldIcon", s = "Interface\\MoneyFrame\\UI-SilverIcon", c = "Interface\\MoneyFrame\\UI-CopperIcon" }

local function Rgb(h) return { tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255 } end
local C = {
	bg = Rgb("#12100e"), gold = Rgb("#ffd100"), soft = Rgb("#e6cc80"), edge = Rgb("#6b5630"), corner = Rgb("#f0cd78"),
	mute = Rgb("#b5ab98"), dim = Rgb("#8f8673"), line = Rgb("#3b3122"), line2 = Rgb("#2c251a"), ok = Rgb("#4fd35a"), bad = Rgb("#ff6a5c"),
	ring = Rgb("#b8893c"), rare = Rgb("#b9c3cf"), dead = Rgb("#4a4030"), tgt = Rgb("#ffe15c"), hover = Rgb("#ffe9a6"), white = { 1, 1, 1 },
	btn = Rgb("#fff1c4"), btnOff = Rgb("#8d8672"), btnEdge = Rgb("#c9a24f"), ready = Rgb("#f0cd78"),
	mark = Rgb("#1f1a13"), used = Rgb("#6f5a35"), full = Rgb("#7a443a"), fullText = Rgb("#d98b7d"),
	pop = Rgb("#0d0b09"), popEdge = Rgb("#57482d"), rowLine = Rgb("#241e16"), left = Rgb("#f0c55e"), listText = Rgb("#d9d1c0"),
	card = Rgb("#15110d"), menu = Rgb("#120f0c"), check = Rgb("#8d7442"), checkOn = Rgb("#f0c94e"), dash = Rgb("#e9c765"),
	prA = Rgb("#a3741d"), prB = Rgb("#ffd761"), prBg = Rgb("#2c251a"), xRow = Rgb("#7d735f"), thumb = Rgb("#7d683f"), track = Rgb("#221d15"),
	quality = { [0] = Rgb("#9d9d9d"), [1] = Rgb("#ffffff"), [2] = Rgb("#1eff00"), [3] = Rgb("#0070dd"), [4] = Rgb("#a335ee"), [5] = Rgb("#ff8000") },
	-- (Farming, docs/mockups/farming-v5)
	field = Rgb("#0b0907"), place = Rgb("#a89e8a"), rowHover = Rgb("#1d1811"), side = Rgb("#0f0d0b"),
}

local function Tex(parent, layer, sub, color, alpha)
	local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	if color then t:SetColorTexture(color[1], color[2], color[3], alpha or 1) end
	return t
end

local function Font(parent, size, color, layer, flags)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY")
	fs:SetFont(FONT, size, flags or "")
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	fs:SetWordWrap(false)
	return fs
end

local function Shadowed(fs)
	fs:SetShadowColor(0, 0, 0, 1)
	fs:SetShadowOffset(0, -1)
	return fs
end

-- The string width of text at a size (one hidden measuring string per size); a stand-in when the client gives none.
local meters = {}
local function Measure(size, text)
	local m = meters[size]
	if not m then
		m = UIParent:CreateFontString(nil, "BACKGROUND")
		m:SetFont(FONT, size, "")
		m:Hide()
		meters[size] = m
	end
	m:SetText(text)
	local w = Plain(m.GetUnboundedStringWidth and m:GetUnboundedStringWidth() or m:GetStringWidth(), "number")
	if not w or w <= 0 then w = #text * size * 0.55 end
	return w
end

local function Atlas(texture, atlas, file)
	local Hook = ns.Hook
	if Hook and Hook.Look then return Hook.Look(texture, atlas, file) end
	texture:SetTexture(file)
	return true
end

local function Gradient(texture, orientation, a, b)
	texture:SetColorTexture(1, 1, 1, 1)
	if CreateColor and texture.SetGradient then
		texture:SetGradient(orientation, CreateColor(a[1], a[2], a[3], a[4]), CreateColor(b[1], b[2], b[3], b[4]))
	end
end

-- A one-unit frame edge in a colour: four line textures at an inset (outside when negative).
local function Edge(parent, layer, sub, color, inset, alpha)
	local e = {}
	for i = 1, 4 do e[i] = Tex(parent, layer, sub, color, alpha) end
	e[1]:SetPoint("TOPLEFT", inset, -inset) e[1]:SetPoint("TOPRIGHT", -inset, -inset)
	e[2]:SetPoint("BOTTOMLEFT", inset, inset) e[2]:SetPoint("BOTTOMRIGHT", -inset, inset)
	e[3]:SetPoint("TOPLEFT", inset, -inset) e[3]:SetPoint("BOTTOMLEFT", inset, inset)
	e[4]:SetPoint("TOPRIGHT", -inset, -inset) e[4]:SetPoint("BOTTOMRIGHT", -inset, inset)
	-- one screen pixel each, whatever the UI scale (a 1-unit line at 0.66 scale fell on 1 or 2 pixels: uneven edges)
	local function Thin(t, horizontal)
		if PixelUtil and PixelUtil.SetHeight then
			if horizontal then PixelUtil.SetHeight(t, 1, 1) else PixelUtil.SetWidth(t, 1, 1) end
		elseif horizontal then t:SetHeight(1) else t:SetWidth(1) end
	end
	Thin(e[1], true) Thin(e[2], true) Thin(e[3], false) Thin(e[4], false)
	function e:SetShown(on) for i = 1, 4 do self[i]:SetShown(on) end end
	function e:SetColor(c, a) for i = 1, 4 do self[i]:SetColorTexture(c[1], c[2], c[3], a or 1) end end
	return e
end

-- The soft shadow (Media/DungeonWindow/Shadow.png: the mock-up's card shadows round a 64 box at 32, 28): eight pieces
-- round the frame, outside it. alpha scales it.
local function Shadow(frame, alpha)
	local s = {}
	local F = MEDIA .. "Shadow.png"
	local L, T, Rt, B = 32, 28, 32, 36
	local function Piece(l, r, t, b)
		local p = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
		p:SetTexture(F)
		p:SetTexCoord(l / 128, r / 128, t / 128, b / 128)
		p:SetAlpha(alpha or 1)
		s[#s + 1] = p
		return p
	end
	local tl = Piece(0, L, 0, T) tl:SetSize(L, T) tl:SetPoint("BOTTOMRIGHT", frame, "TOPLEFT")
	local tr = Piece(128 - Rt, 128, 0, T) tr:SetSize(Rt, T) tr:SetPoint("BOTTOMLEFT", frame, "TOPRIGHT")
	local bl = Piece(0, L, 128 - B, 128) bl:SetSize(L, B) bl:SetPoint("TOPRIGHT", frame, "BOTTOMLEFT")
	local br = Piece(128 - Rt, 128, 128 - B, 128) br:SetSize(Rt, B) br:SetPoint("TOPLEFT", frame, "BOTTOMRIGHT")
	local t = Piece(L, 128 - Rt, 0, T) t:SetHeight(T) t:SetPoint("BOTTOMLEFT", frame, "TOPLEFT") t:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT")
	local b = Piece(L, 128 - Rt, 128 - B, 128) b:SetHeight(B) b:SetPoint("TOPLEFT", frame, "BOTTOMLEFT") b:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT")
	local l = Piece(0, L, T, 128 - B) l:SetWidth(L) l:SetPoint("TOPRIGHT", frame, "TOPLEFT") l:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT")
	local r = Piece(128 - Rt, 128, T, 128 - B) r:SetWidth(Rt) r:SetPoint("TOPLEFT", frame, "TOPRIGHT") r:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT")
	function s:SetShown(on) for i = 1, #self do self[i]:SetShown(on) end end
	return s
end

-- The window's plate: 1 black, 2 gold-brown, 3 black outside its box (box-shadow 0 0 0 1/2/3), the background.
local function Plate(frame, bgColor, bgAlpha)
	local p = {}
	p.o = Tex(frame, "BACKGROUND", -7, { 0, 0, 0 }) p.o:SetPoint("TOPLEFT", -3, 3) p.o:SetPoint("BOTTOMRIGHT", 3, -3)
	p.g = Tex(frame, "BACKGROUND", -6, C.edge) p.g:SetPoint("TOPLEFT", -2, 2) p.g:SetPoint("BOTTOMRIGHT", 2, -2)
	p.i = Tex(frame, "BACKGROUND", -5, { 0, 0, 0 }) p.i:SetPoint("TOPLEFT", -1, 1) p.i:SetPoint("BOTTOMRIGHT", 1, -1)
	p.bg = Tex(frame, "BACKGROUND", -4, bgColor, bgAlpha) p.bg:SetAllPoints()
	function p:SetShown(on) self.o:SetShown(on) self.g:SetShown(on) self.i:SetShown(on) end
	return p
end

-- A filled disc (the game's round portrait mask as a picture), tinted.
local function Disc(parent, layer, sub, size, color)
	local t = parent:CreateTexture(nil, layer, nil, sub)
	t:SetTexture(DISC)
	t:SetSize(size, size)
	t:SetPoint("CENTER")
	if color then t:SetVertexColor(color[1], color[2], color[3]) end
	return t
end

-- Copper -> |T coin |t text, for the list rows and cards (the numbers that count use NumberText).
local function CoinText(copper, rate)
	local out = {}
	for _, p in ipairs(ns.DungeonWindowModel.CoinParts(copper, rate)) do
		out[#out + 1] = p[1] .. "|T" .. COIN[p[2]] .. ":11:11:1:0|t"
	end
	return table.concat(out, " ")
end

-- Digits in equal cells (motion.md: the coin icon does not shiver while a number counts): every digit takes the
-- width of a 0, other characters their own; coins 11 units with 1 before and 3 after (the last none).
local function NumberText(parent, size, color, shadow)
	local n = { fs = {}, coins = {}, size = size, color = color or C.white, shadow = shadow }
	n.frame = CreateFrame("Frame", nil, parent)
	n.frame:SetSize(1, size + 3)
	function n:Set(parts)
		local x, fi, ci = 0, 0, 0
		local zero = Measure(self.size, "0")
		for k, part in ipairs(parts) do
			local text = part[1]
			for ch in text:gmatch(".") do
				fi = fi + 1
				local f = self.fs[fi]
				if not f then
					f = Font(self.frame, self.size, self.color)
					f:SetJustifyH("CENTER")
					if self.shadow then Shadowed(f) end
					self.fs[fi] = f
				end
				local w = ch:match("%d") and zero or Measure(self.size, ch)
				f:ClearAllPoints()
				f:SetPoint("LEFT", self.frame, "LEFT", x, 0)
				f:SetWidth(w + 0.5)
				f:SetText(ch)
				f:Show()
				x = x + w
			end
			if part[2] then
				ci = ci + 1
				local c = self.coins[ci]
				if not c then c = self.frame:CreateTexture(nil, "ARTWORK") c:SetSize(11, 11) self.coins[ci] = c end
				c:SetTexture(COIN[part[2]])
				c:ClearAllPoints()
				c:SetPoint("LEFT", self.frame, "LEFT", x + 1, -1)
				c:Show()
				x = x + 12 + (k < #parts and 3 or 0)
			end
		end
		for i = fi + 1, #self.fs do self.fs[i]:Hide() end
		for i = ci + 1, #self.coins do self.coins[i]:Hide() end
		self.frame:SetWidth(math.max(1, x))
		self.width = x
	end
	return n
end

-- An icon button of the banner (size: 18, or the caller's).
local function IconButton(parent, file, size)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(size or 18, size or 18)
	b.bg = Tex(b, "BACKGROUND", 0, { 0, 0, 0 }, 0.55)
	b.bg:SetAllPoints()
	b.edge = Edge(b, "BORDER", 0, C.btnEdge, 0)
	b.glow = b:CreateTexture(nil, "BACKGROUND", nil, -1)
	b.glow:SetTexture(MEDIA .. "Glow.png")
	b.glow:SetSize(40, 40)
	b.glow:SetPoint("CENTER")
	b.glow:SetVertexColor(1, 0.8, 0.31)
	b.glow:SetAlpha(0)
	b.shade = b:CreateTexture(nil, "ARTWORK", nil, 0)
	b.shade:SetSize(12, 12)
	b.shade:SetPoint("CENTER", 0, -1)
	b.shade:SetVertexColor(0, 0, 0, 0.9)
	b.icon = b:CreateTexture(nil, "ARTWORK", nil, 1)
	b.icon:SetSize(12, 12)
	b.icon:SetPoint("CENTER")
	function b:SetIcon(name)
		self.icon:SetTexture(MEDIA .. name .. ".png")
		self.shade:SetTexture(MEDIA .. name .. ".png")
		self.iconName = name
	end
	b:SetIcon(file)
	-- look: "normal" | "on" | "off" (disabled grey) ; hover adds the "on" look to a normal button
	function b:Look(look)
		self.look = look
		local on = look == "on" or (look == "normal" and self.hover)
		local c = look == "off" and C.btnOff or (on and C.gold or C.btn)
		self.icon:SetVertexColor(c[1], c[2], c[3])
		self.bg:SetShown(on)
		self.edge:SetShown(on)
	end
	b:SetScript("OnEnter", function(self) self.hover = true if self.look ~= "custom" then self:Look(self.look or "normal") end end)
	b:SetScript("OnLeave", function(self) self.hover = false if self.look ~= "custom" then self:Look(self.look or "normal") end end)
	b:Look("normal")
	return b
end

-- The window's gold corners (two bars, 13 x 2, on the plate's outer edge).
local function Corners(frame)
	for _, point in ipairs({ "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }) do
		local x, y = point:find("LEFT") and -3 or 3, point:find("TOP") and 3 or -3
		for i = 1, 2 do
			local t = Tex(frame, "BORDER", 5, C.corner)
			t:SetSize(i == 1 and 13 or 2, i == 1 and 2 or 13)
			t:SetPoint(point, x, y)
		end
	end
end

-- A texture showing an icon file cut to its picture (no built-in border).
local function Icon(parent, size, layer, sub)
	local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	t:SetSize(size, size)
	t:SetTexCoord(0.054, 0.946, 0.054, 0.946)
	return t
end

-- A text in a width: the size asked for, else smaller down to 10; past that the client's own "..." (cut = true).
local function FitText(fs, text, width, size)
	local at = size
	while at > 10 and Measure(at, text) > width do at = at - 1 end
	fs:SetFont(FONT, at, "")
	fs:SetText(text)
	fs:SetWidth(width)
	fs.cut = Measure(at, text) > width + 0.5
	return fs.cut
end

-- A tick box with its label (14, the check a little over its edge); the whole row is the button. get() tells its state.
local function Tick(parent, label, get, onClick)
	local b = CreateFrame("Button", nil, parent)
	b.box = CreateFrame("Frame", nil, b)
	b.box:SetSize(14, 14)
	b.box:SetPoint("LEFT")
	b.fill = Tex(b.box, "BACKGROUND", 0, C.field) b.fill:SetAllPoints()
	b.edge = Edge(b.box, "BORDER", 0, C.edge, 0)
	b.mark = b.box:CreateTexture(nil, "ARTWORK")
	b.mark:SetSize(20, 20)
	b.mark:SetPoint("CENTER")
	Atlas(b.mark, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
	b.text = Font(b, 12, C.white)
	b.text:SetPoint("LEFT", b.box, "RIGHT", 6, 0)
	b.text:SetText(label)
	b:SetSize(20 + math.ceil(Measure(12, label)), 22)
	b:SetScript("OnEnter", function(self) self.edge:SetColor(C.hover) end)
	b:SetScript("OnLeave", function(self) self.edge:SetColor(C.edge) end)
	b:SetScript("OnClick", onClick)
	function b:Draw() self.mark:SetShown(get() and true or false) end
	b:Draw()
	return b
end

-- Blizzard's big red button (Modules/Guide/DungeonsFinderArt.lua) at the sketch's 28.
local function RedButton(parent, text, width) return ns.LFGArt.RedButton(parent, text, width, 28) end

-- A menu of the panel look under a button: items = { { head = "Count" } | { tick = label, get, click } | { text = label,
-- click, shown (optional function) } }. m:Toggle(owner), m:Close(); a click outside closes it.
local function Menu(parent, width, items)
	local m = CreateFrame("Frame", nil, parent)
	m:SetWidth(width)
	m:EnableMouse(true)
	m:SetClampedToScreen(true)
	m:Hide()
	Plate(m, C.bg, 1).o:Hide()
	Shadow(m, 0.8)
	m.rows = {}
	for i, item in ipairs(items) do
		local row
		if item.head then
			row = CreateFrame("Frame", nil, m)
			row:SetHeight(18)
			row.text = Font(row, 11, C.soft)
			row.text:SetPoint("BOTTOMLEFT", 10, 2)
			row.text:SetText(item.head)
		else
			row = item.tick and Tick(m, item.tick, item.get, function(self) item.click() self:Draw() end) or CreateFrame("Button", nil, m)
			row:SetHeight(22)
			row.hl = Tex(row, "BACKGROUND", -1, C.rowHover)
			row.hl:SetAllPoints()
			row.hl:Hide()
			row:HookScript("OnEnter", function(self) self.hl:Show() end)
			row:HookScript("OnLeave", function(self) self.hl:Hide() end)
			if item.tick then
				row.box:ClearAllPoints()
				row.box:SetPoint("LEFT", 10, 0)
			else
				row.text = Font(row, 12, C.white)
				row.text:SetPoint("LEFT", 10, 0)
				row.text:SetText(item.text)
				row:SetScript("OnClick", function() m:Close() item.click() end)
			end
		end
		row.item = item
		m.rows[i] = row
	end
	function m:Draw()
		local y = 6
		for _, row in ipairs(self.rows) do
			local on = not row.item.shown or row.item.shown()
			row:SetShown(on)
			if on then
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", 0, -y)
				row:SetPoint("TOPRIGHT", 0, -y)
				if row.Draw then row:Draw() end
				y = y + row:GetHeight()
			end
		end
		self:SetHeight(y + 6)
	end
	function m:Close()
		if not self:IsShown() then return end
		self:Hide()
	end
	function m:Toggle(owner)
		if self:IsShown() then self:Close() return end
		self.owner = owner
		self:Draw()
		self:SetFrameLevel(parent:GetFrameLevel() + 40)
		self:ClearAllPoints()
		self:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -4)
		self:Show()
	end
	m:SetScript("OnShow", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
		if self.onChange then self.onChange(true) end
	end)
	m:SetScript("OnHide", function(self)
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		self:Hide() -- (its parent went: closed when that comes back)
		if self.onChange then self.onChange(false) end
	end)
	m:SetScript("OnEvent", function(self)
		if not self:IsMouseOver() and not (self.owner and self.owner:IsMouseOver()) then self:Close() end
	end)
	return m
end

-- A list that has frames for the rows in view only: l:Set(rows, keep) (keep: stay where it was scrolled), l:Draw().
-- make(button) builds a row's parts once, draw(button, row, index) fills it. The wheel moves three rows; the thin thumb
-- shows only when there is more than fits, and can be dragged.
local function List(parent, rowHeight, make, draw)
	local l = CreateFrame("Frame", nil, parent)
	l:SetClipsChildren(true)
	l:EnableMouseWheel(true)
	l.rows, l.buttons, l.offset = {}, {}, 0
	l.track = CreateFrame("Frame", nil, l)
	l.track:SetPoint("TOPRIGHT", -1, -2)
	l.track:SetPoint("BOTTOMRIGHT", -1, 2)
	l.track:SetWidth(5)
	l.track:SetFrameLevel(l:GetFrameLevel() + 6)
	Tex(l.track, "BACKGROUND", 0, C.track):SetAllPoints()
	l.thumb = CreateFrame("Frame", nil, l.track)
	l.thumb:SetWidth(5)
	l.thumb:EnableMouse(true)
	l.thumb:SetHitRectInsets(-5, -1, 0, 0)
	l.thumb.fill = Tex(l.thumb, "ARTWORK", 0, C.thumb)
	l.thumb.fill:SetAllPoints()
	local function Height() return Plain(l:GetHeight(), "number") or 0 end
	local function Most() return math.max(0, #l.rows * rowHeight - Height()) end
	function l:Draw()
		local height, most = Height(), Most()
		self.offset = math.max(0, math.min(self.offset, most))
		local first = math.floor(self.offset / rowHeight)
		local shown = math.min(#self.rows - first, math.ceil(height / rowHeight) + 1)
		for i = 1, math.max(shown, #self.buttons) do
			local b = self.buttons[i]
			if i <= shown then
				if not b then
					b = CreateFrame("Button", nil, self)
					b:SetHeight(rowHeight)
					make(b)
					self.buttons[i] = b
				end
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", 0, self.offset - (first + i - 1) * rowHeight)
				b:SetPoint("RIGHT")
				b.row, b.index = self.rows[first + i], first + i
				draw(b, b.row, b.index)
				b:Show()
			elseif b then
				b.row = nil
				b:Hide()
			end
		end
		self.track:SetShown(most > 0)
		if most > 0 then
			local room = height - 4
			local size = math.max(24, room * height / (#self.rows * rowHeight))
			self.thumb:SetHeight(size)
			self.thumb:ClearAllPoints()
			self.thumb:SetPoint("TOP", 0, -(room - size) * self.offset / most)
		end
	end
	function l:Set(rows, keep)
		self.rows = rows
		if not keep then self.offset = 0 end
		self:Draw()
	end
	-- Brings a row into view.
	function l:Reveal(index)
		local top = (index - 1) * rowHeight
		if top < self.offset then self.offset = top elseif top + rowHeight > self.offset + Height() then self.offset = top + rowHeight - Height() else return end
		self:Draw()
	end
	l:SetScript("OnMouseWheel", function(self, delta)
		local was = self.offset
		self.offset = math.max(0, math.min(Most(), was - delta * rowHeight * 3))
		if self.offset ~= was then self:Draw() end
	end)
	local function Stop() l.thumb:SetScript("OnUpdate", nil) l.thumb.fill:SetColorTexture(C.thumb[1], C.thumb[2], C.thumb[3], 1) end
	l.thumb:SetScript("OnMouseDown", function(self)
		local scale = l:GetEffectiveScale()
		local _, y0 = GetCursorPosition()
		local from = l.offset
		self.fill:SetColorTexture(C.corner[1], C.corner[2], C.corner[3], 1)
		self:SetScript("OnUpdate", function()
			if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then Stop() return end
			local _, y = GetCursorPosition()
			local room = Height() - 4 - (Plain(self:GetHeight(), "number") or 24)
			if room <= 0 then return end
			local to = math.max(0, math.min(Most(), from + (y0 - y) / scale / room * Most()))
			if to ~= l.offset then l.offset = to l:Draw() end
		end)
	end)
	l.thumb:SetScript("OnMouseUp", Stop)
	l.thumb:SetScript("OnHide", Stop)
	l:SetScript("OnSizeChanged", function(self) self:Draw() end)
	return l
end

-- An icon button's tooltip is one word or two: the game's own.
local function Hint(button, text)
	button.hint = text
	button:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self.hint, 1, 1, 1)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
end

ns.DarkPanel = { C = C, Rgb = Rgb, FONT = FONT, MEDIA = MEDIA, Tex = Tex, Font = Font, Shadowed = Shadowed, Measure = Measure, Atlas = Atlas,
	Gradient = Gradient, Edge = Edge, Shadow = Shadow, Plate = Plate, Disc = Disc, CoinText = CoinText, NumberText = NumberText, IconButton = IconButton,
	Corners = Corners, Icon = Icon, FitText = FitText, Tick = Tick, RedButton = RedButton, Menu = Menu, List = List, Hint = Hint }
