-- Trader, the look (0.99.487; the user, 2026-12-11, on 0.99.486 beside the sketch they approved: "..." - then: three colour themes picked in the options, sketch A's as the default, one like the chart's navy, and a
-- third of my choice). Flat panels with a hairline edge, a heading per panel, small flat buttons (the main action
-- filled), as docs/mockups/trader-v2/make.js draws sketch A. Every colour is a role of the theme; Skin.Apply(theme)
-- paints every part made here again, so a change in the options shows at once on an open window.
-- The meaning colours (up, down, under, coins, your buys and sales) are the same in every theme.
--   bronze (default): sketch A - warm dark brown panels, bronze edges, gold headings, a red main button.
--   slate: the chart's own navy blue-grey (TraderChart.lua's BACK / EDGE) over every panel, steel-blue headings, a blue
--     main button.
--   graphite: SpookieUI's own options look - neutral dark grey, white headings, cyan only for what is on (the selected
--     row, the chosen duration and time frame, the main button's edge).

local _, ns = ...

local Skin = {}
ns.TraderSkin = Skin

local function FromHexCode(hex, a)
	local r, g, b = tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
	return { r / 255, g / 255, b / 255, a or 1 }
end

-- Roles: win (the window), title (its bar), titleText, panel, edge (a panel's hairline), rule (a line inside a panel),
-- head (a panel's heading), text, muted, label (a field's name), sel (the selected row) and selBar (its left mark),
-- btn / btnEdge / btnText (a plain button), main / mainEdge / mainText (the main action), on / onEdge / onText (a
-- chosen segment), input / inputEdge, chart / chartEdge / grid (the chart's own back, edge and lines), offer /
-- offerEdge / offerText (the "post as many again" box), hover (a row under the pointer).
Skin.THEMES = {
	bronze = {
		label = "Bronze",
		win = FromHexCode("17130f"), title = FromHexCode("221a12"), titleText = FromHexCode("f0c94a"), panel = FromHexCode("1f1a15"), edge = FromHexCode("3c3022"),
		rule = FromHexCode("2f261c"), head = FromHexCode("f0c94a"), text = FromHexCode("ece4d2"), muted = FromHexCode("9b8f7a"), label = FromHexCode("cbbfa8"),
		sel = FromHexCode("3a2f17"), selBar = FromHexCode("f0c94a"), btn = FromHexCode("2e2720"), btnEdge = FromHexCode("6b5a42"), btnText = FromHexCode("e6dcc8"),
		main = FromHexCode("8a1d13"), mainEdge = FromHexCode("c9973a"), mainText = FromHexCode("ffd75a"), on = FromHexCode("5a4416"), onEdge = FromHexCode("c9973a"),
		onText = FromHexCode("ffd75a"), input = FromHexCode("0f0c09"), inputEdge = FromHexCode("4a3c2a"), chart = FromHexCode("1f1a15"), chartEdge = FromHexCode("3c3022"),
		grid = { 1, 1, 1, 0.06 }, offer = FromHexCode("1d2a1a"), offerEdge = FromHexCode("4f7a3e"), offerText = FromHexCode("bfe8a8"), hover = { 1, 1, 1, 0.06 },
		frameEdge = FromHexCode("6b5432"),
	},
	slate = {
		label = "Slate",
		win = FromHexCode("0e1117"), title = FromHexCode("151a24"), titleText = FromHexCode("c9d6ea"), panel = FromHexCode("131720"), edge = FromHexCode("2c3344"),
		rule = FromHexCode("222838"), head = FromHexCode("8fb4e3"), text = FromHexCode("e3e8f1"), muted = FromHexCode("8a93a6"), label = FromHexCode("b4bdcd"),
		sel = FromHexCode("1f2c44"), selBar = FromHexCode("5aa9e6"), btn = FromHexCode("1c2230"), btnEdge = FromHexCode("3a4357"), btnText = FromHexCode("dfe5ef"),
		main = FromHexCode("1f5f8f"), mainEdge = FromHexCode("5aa9e6"), mainText = FromHexCode("ffffff"), on = FromHexCode("1f3d5f"), onEdge = FromHexCode("5aa9e6"),
		onText = FromHexCode("ffffff"), input = FromHexCode("0a0d12"), inputEdge = FromHexCode("33394a"), chart = FromHexCode("13161e"), chartEdge = FromHexCode("333847"),
		grid = { 1, 1, 1, 0.055 }, offer = FromHexCode("15291f"), offerEdge = FromHexCode("3f7a5a"), offerText = FromHexCode("b8ecd0"), hover = { 1, 1, 1, 0.05 },
		frameEdge = FromHexCode("3a4357"),
	},
	graphite = {
		label = "Graphite",
		win = FromHexCode("111111"), title = FromHexCode("181818"), titleText = FromHexCode("eeeeee"), panel = FromHexCode("191919"), edge = FromHexCode("2e2e2e"),
		rule = FromHexCode("262626"), head = FromHexCode("f2f2f2"), text = FromHexCode("e6e6e6"), muted = FromHexCode("8c8c8c"), label = FromHexCode("b8b8b8"),
		sel = FromHexCode("10343b"), selBar = FromHexCode("2dc3e0"), btn = FromHexCode("222222"), btnEdge = FromHexCode("3d3d3d"), btnText = FromHexCode("e6e6e6"),
		main = FromHexCode("2a2a2a"), mainEdge = FromHexCode("2dc3e0"), mainText = FromHexCode("ffffff"), on = FromHexCode("10343b"), onEdge = FromHexCode("2dc3e0"),
		onText = FromHexCode("ffffff"), input = FromHexCode("0c0c0c"), inputEdge = FromHexCode("3a3a3a"), chart = FromHexCode("151515"), chartEdge = FromHexCode("2e2e2e"),
		grid = { 1, 1, 1, 0.05 }, offer = FromHexCode("142722"), offerEdge = FromHexCode("2f6b5d"), offerText = FromHexCode("bfeee2"), hover = { 1, 1, 1, 0.05 },
		frameEdge = FromHexCode("3d3d3d"),
	},
}
Skin.ORDER = { "bronze", "slate", "graphite" }
Skin.DEFAULT = "bronze"

local current = Skin.THEMES[Skin.DEFAULT]
local painted = {} -- every part made here: { kind, obj, ... }, painted again by Apply

function Skin.Name(key) return Skin.THEMES[key] and key or Skin.DEFAULT end
function Skin.Get() return current end
function Skin.C(role) return current[role] end
local function RGBA(c) return c[1], c[2], c[3], c[4] or 1 end
Skin.RGBA = RGBA
-- A colour role as the |cff code chat text uses.
function Skin.Code(role) return ns.Hex(current[role]) end

local function Paint(part)
	local kind, obj = part[1], part[2]
	if kind == "fill" then
		obj:SetColorTexture(RGBA(current[part[3]]))
	elseif kind == "edge" then
		for _, tex in ipairs(obj) do tex:SetColorTexture(RGBA(current[part[3]])) end
	elseif kind == "text" then
		obj:SetTextColor(RGBA(current[part[3]]))
	elseif kind == "button" then
		obj:Repaint()
	elseif kind == "call" then
		part[3](current)
	end
end
local function Keep(part) painted[#painted + 1] = part Paint(part) end

-- Paints every part with the theme (by key); returns the key used.
function Skin.Apply(key)
	key = Skin.Name(key)
	current = Skin.THEMES[key]
	for _, part in ipairs(painted) do Paint(part) end
	return key
end

-- A flat fill of a role over the whole frame (or the anchors given after).
function Skin.Fill(frame, role, layer, sub)
	local tex = frame:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
	tex:SetAllPoints()
	Keep({ "fill", tex, role })
	return tex
end

-- A hairline around a frame, of a role.
function Skin.Edge(frame, role, layer)
	local edges = {}
	for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local tex = frame:CreateTexture(nil, layer or "BORDER")
		if side == "TOP" or side == "BOTTOM" then
			tex:SetPoint(side .. "LEFT")
			tex:SetPoint(side .. "RIGHT")
			tex:SetHeight(1)
		else
			tex:SetPoint("TOP" .. side)
			tex:SetPoint("BOTTOM" .. side)
			tex:SetWidth(1)
		end
		edges[i] = tex
	end
	Keep({ "edge", edges, role })
	return edges
end

-- A line across a frame at y (from its top), x from..to (to nil: the right edge minus `from`).
function Skin.Rule(frame, y, from, width)
	local tex = frame:CreateTexture(nil, "ARTWORK")
	tex:SetPoint("TOPLEFT", from or 12, -y)
	tex:SetSize(width or (frame:GetWidth() - 2 * (from or 12)), 1)
	Keep({ "fill", tex, "rule" })
	return tex
end

-- A text of a role (font: a Blizzard font object's name).
function Skin.Text(parent, font, role, layer)
	local fs = parent:CreateFontString(nil, layer or "ARTWORK", font or "GameFontHighlight")
	Keep({ "text", fs, role or "text" })
	return fs
end

-- A panel: a frame with the panel fill and its hairline; it takes no mouse (the window under it is dragged and takes
-- dropped items). A heading at its top left when given, under it a rule at HEAD_H.
Skin.HEAD_H = 30
function Skin.Panel(parent, width, height, heading)
	local panel = CreateFrame("Frame", nil, parent)
	panel:SetSize(width, height)
	Skin.Fill(panel, "panel")
	Skin.Edge(panel, "edge")
	if heading then
		panel.heading = Skin.Text(panel, "GameFontNormalLarge", "head")
		panel.heading:SetPoint("TOPLEFT", 12, -8)
		panel.heading:SetText(heading)
		Skin.Rule(panel, Skin.HEAD_H, 1, width - 2)
	end
	return panel
end

-- A flat button: kind "plain" (fill btn, edge btnEdge), "main" (the one action of its place) or "seg" (a choice:
-- LockHighlight marks it chosen). Keeps Button's own Enable / Disable / IsEnabled / SetText, and LockHighlight /
-- UnlockHighlight as "chosen".
function Skin.Button(parent, width, height, label, kind, font)
	kind = kind or "plain"
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	local fill = b:CreateTexture(nil, "BACKGROUND")
	fill:SetAllPoints()
	local edges = {}
	for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local tex = b:CreateTexture(nil, "BORDER")
		if side == "TOP" or side == "BOTTOM" then
			tex:SetPoint(side .. "LEFT") tex:SetPoint(side .. "RIGHT") tex:SetHeight(1)
		else
			tex:SetPoint("TOP" .. side) tex:SetPoint("BOTTOM" .. side) tex:SetWidth(1)
		end
		edges[i] = tex
	end
	local hover = b:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(1, 1, 1, 0.08)
	local text = b:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
	text:SetPoint("CENTER")
	b:SetFontString(text)
	b:SetText(label or "")
	b.kind = kind
	local chosen = false
	function b:Repaint()
		local t = current
		local on = kind == "seg" and chosen
		local f, e, c = t.btn, t.btnEdge, t.btnText
		if kind == "main" then f, e, c = t.main, t.mainEdge, t.mainText end
		if on then f, e, c = t.on, t.onEdge, t.onText end
		fill:SetColorTexture(RGBA(f))
		for _, tex in ipairs(edges) do tex:SetColorTexture(RGBA(e)) end
		local enabled = self:IsEnabled()
		text:SetTextColor(RGBA(enabled and c or t.muted))
		-- (0.99.488: 0.55 read as a button to press - report 20261211-152720, Post with none in the bags, clicked twice)
		fill:SetAlpha(enabled and 1 or 0.25)
		for _, tex in ipairs(edges) do tex:SetAlpha(enabled and 1 or 0.4) end
	end
	function b:LockHighlight() chosen = true self:Repaint() end
	function b:UnlockHighlight() chosen = false self:Repaint() end
	b:HookScript("OnEnable", function(self) self:Repaint() end)
	b:HookScript("OnDisable", function(self) self:Repaint() end)
	b:SetMotionScriptsWhileDisabled(true)
	Keep({ "button", b })
	return b
end

-- An edit box with the theme's input fill and edge (Blizzard's InputBoxTemplate art left out).
function Skin.Input(parent, width, height, font)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(width, height)
	box:SetFontObject(font or "GameFontHighlight")
	box:SetTextInsets(6, 6, 0, 0)
	box:SetAutoFocus(false)
	Skin.Fill(box, "input")
	Skin.Edge(box, "inputEdge")
	return box
end

-- Something else painted by the theme: fn(theme) now and at every Apply.
function Skin.OnApply(fn) Keep({ "call", nil, fn }) end
