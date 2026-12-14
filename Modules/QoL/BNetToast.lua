-- Quality of life > Interface > Chat: the Battle.net toast ("<friend> has come online / gone offline", friend
-- requests, community invites) in a place of the player's own (the user, 2026-11-07: "...").
--
-- Blizzard has no place for it: no Edit Mode system. BNToastFrame (Blizzard_BNet/BNet.xml, SocialToastTemplate, LOW,
-- 250 wide, 50 or 63 high) is a sub-system of ChatAlertFrame (BNet.lua: AddAutoAnchoredSubSystem, priority 1), and
-- each AlertContainerMixin:UpdateAnchors (Blizzard_FrameXML/Mainline/AlertFrames.lua) chains it again on top of the
-- one under it: AlertFrameAutoAnchoredMixin:AdjustAnchors -> ClearAllPoints + SetPoint(BOTTOMLEFT on the Social
-- button's TOPLEFT, or the container's BOTTOMLEFT when that is hidden). UpdateAnchors runs as the toast shows and
-- again whenever another alert of the chain shows or hides while it is up (the Social button, text-to-speech, a chat
-- button side change). So a place of ours is kept by a watcher of our own: shown from the toast's OnShow (HookScript),
-- hidden from its OnHide, an OnUpdate only for the toast's few seconds on the screen, which puts the toast back each
-- frame its first point is not ours. Not hooksecurefunc(ChatAlertFrame, "UpdateAnchors"): a hook on a Blizzard Lua
-- method breaks Blizzard's own calls to it on Forever (rulebook "hooksecurefunc on a Blizzard manager frame", 0.87.13).
-- Neither frame is protected (Interface.lua moves ChatAlertFrame itself for the Social button). The time alarm
-- (TimeAlertFrame, priority 2) chains on top of the toast and follows it, as it does in Blizzard's place.
--
-- The size (0.99.112): interface.bnToastScale, a percent (50-200, 100 = untouched) set with SetScale on BNToastFrame
-- around its bottom-left, in Blizzard's place too; Interface > Chat > Battle.net toast size and the move mode's element
-- dialog are the one setting.
-- The place: interface.bnToastPoint = { x, y }, the toast's bottom-left from the screen's centre in UIParent units;
-- false = Blizzard's place (nothing of the toast is touched then; after going back to false Blizzard's chain places it
-- as the next one shows). Set in the one move mode (UI/MoveMode.lua, "Battle.net toast") over a
-- stand-in of ours drawn like the toast (its backdrop, icon and two lines; Blizzard's toast is never shown from here),
-- or put back by Interface > Chat > Battle.net toast > Reset.

local _, ns = ...

local MODULE_ID = "interface"
local Guard = ns.Guard("bnet toast")
local issecret = issecretvalue or function() return false end

local T = {}
ns.BNetToast = T

local WIDTH, HEIGHT = 250, 63 -- the online toast's size (SocialToastTemplate 250 x 50; BNet.lua SetHeight(63))
local hooked = false
local watcher -- our frame whose OnUpdate keeps the toast at its place while it shows
local holder, sample

local function Num(value)
	if issecret(value) or type(value) ~= "number" or value ~= value then return nil end
	return value
end

local function Settings() return ns.GetDB and ns.GetDB(MODULE_ID) or nil end

local Corner
local DOCK_GAP = 4
-- No saved place (the user 2026-11-23): against the screen's left edge, just above the chat tabs (not over them), read
-- from the first chat tab's place each time, so it sits there on any screen; as a saved place would be (the bottom-left
-- from the screen's centre). nil without a readable tab: Blizzard's place.
local function DockedPoint()
	local _, top = Corner(rawget(_G, "ChatFrame1Tab"), true)
	if not top then return nil end
	local w, h = Num(UIParent:GetWidth()), Num(UIParent:GetHeight())
	if not (w and h) then return nil end
	return { -w / 2, top + DOCK_GAP - h / 2 }
end

local function SavedPoint()
	local db = Settings()
	local p = db and db.bnToastPoint
	if type(p) == "table" and Num(p[1]) and Num(p[2]) then return p end
	return DockedPoint()
end


-- A frame's corner in UIParent units: x = its left (its right with right), y = its bottom (its top with top); or nil.
function Corner(frame, top, right)
	if type(frame) ~= "table" or not frame.GetRect then return nil end
	local ok, l, b, w, h = pcall(frame.GetRect, frame)
	l, b, w, h = ok and Num(l), ok and Num(b), ok and Num(w), ok and Num(h)
	if not (l and b and w and h) then return nil end
	local okS, fs = pcall(frame.GetEffectiveScale, frame)
	local us = Num(UIParent:GetEffectiveScale())
	fs = okS and Num(fs) or nil
	local k = (fs and us and us > 0) and fs / us or 1
	return (right and (l + w) or l) * k, (top and (b + h) or b) * k
end

-- Where Blizzard puts the toast's bottom-left, in UIParent units from the bottom-left (AlertFrames.lua
-- GetPointsForJustification): on top of the Social button when it shows (BOTTOMLEFT on TOPLEFT), else on the
-- container's own bottom (BOTTOMLEFT on BOTTOMLEFT: the initial frame's lookup); the right edges with the chat buttons on
-- the right (the container's justification, a field read). Read while the move mode's box needs a place; a shown toast
-- in Blizzard's place is read as it is.
local function BlizzardCorner()
	local toast = rawget(_G, "BNToastFrame")
	if not SavedPoint() and type(toast) == "table" and toast:IsShown() then
		local x, y = Corner(toast)
		if x then return x, y end
	end
	local alert = rawget(_G, "ChatAlertFrame")
	local right = type(alert) == "table" and rawget(alert, "justification") == "RIGHT"
	local shift = right and -WIDTH or 0
	local quick = rawget(_G, "QuickJoinToastButton")
	if type(quick) == "table" and quick:IsShown() then
		local x, y = Corner(quick, true, right)
		if x then return x + shift, y end
	end
	local x, y = Corner(alert, false, right)
	if x then return x + shift, y end
	return 35, 250 -- about the chat's top-left on a 768-high screen
end

-- The toast's offsets for the saved place, in its own units (UIParent's -> the toast's scale); nil without one.
local function Target(toast, p)
	local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
	local okS, fs = pcall(toast.GetEffectiveScale, toast)
	local us = Num(UIParent:GetEffectiveScale())
	fs = okS and Num(fs) or nil
	local k = (fs and us and fs > 0) and us / fs or 1
	return (W / 2 + p[1]) * k, (H / 2 + p[2]) * k
end

-- The toast at the saved place (in combat too: neither frame is protected).
local function PlaceToast()
	local p = SavedPoint()
	local toast = rawget(_G, "BNToastFrame")
	if not (p and type(toast) == "table" and toast.SetPoint) then return end
	local x, y = Target(toast, p)
	toast:ClearAllPoints()
	toast:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
end

-- True while the toast's first point is ours (Blizzard's chain anchors it to another alert or the container).
local function AtPlace(toast, p)
	local ok, point, rel, _, x, y = pcall(toast.GetPoint, toast, 1)
	if not ok or point ~= "BOTTOMLEFT" or rel ~= UIParent then return false end
	x, y = Num(x), Num(y)
	local tx, ty = Target(toast, p)
	return x ~= nil and y ~= nil and math.abs(x - tx) < 0.5 and math.abs(y - ty) < 0.5
end

local function Watch(self)
	local p = SavedPoint()
	local toast = rawget(_G, "BNToastFrame")
	if not (p and type(toast) == "table" and toast:IsShown()) then self:Hide() return end
	if not AtPlace(toast, p) then PlaceToast() end
end

local function Hook()
	if hooked then return end
	local toast = rawget(_G, "BNToastFrame")
	if type(toast) ~= "table" or not toast.HookScript then return end
	hooked = true
	watcher = CreateFrame("Frame")
	watcher:Hide()
	watcher:SetScript("OnUpdate", Guard(Watch))
	-- Stays until /reload; the watcher only runs while a moved toast shows.
	toast:HookScript("OnShow", Guard(function()
		if not SavedPoint() then return end
		PlaceToast()
		watcher:Show()
	end))
	toast:HookScript("OnHide", function() watcher:Hide() end)
end

--------------------------------------------------------------------------------
-- The move mode's holder and stand-in
--------------------------------------------------------------------------------

-- The size (0.99.112, interface.bnToastScale: 50-200 %) as a scale factor; 1 = Blizzard's.
local function Scale()
	local db = Settings()
	local percent = Num(db and db.bnToastScale)
	if not percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- The toast at our size: SetScale on BNToastFrame (not protected; Blizzard never sets its scale), only once a size of
-- ours is chosen (and once more back to 1). Its bottom-left anchor stays put: Blizzard's chain anchors it there with
-- no offset, and our place's offsets are read in its own units (Target).
local scaled = false
local function ScaleToast()
	local k = Scale()
	if k == 1 and not scaled then return end
	local toast = rawget(_G, "BNToastFrame")
	if type(toast) ~= "table" or not toast.SetScale then return end
	if math.abs((Num(toast:GetScale()) or 1) - k) > 0.001 then toast:SetScale(k) end -- a float scale: never exact
	scaled = k ~= 1
end

local function PlaceHolder()
	if not holder then return end
	local k = Scale()
	holder:SetScale(k)
	holder:ClearAllPoints()
	local p = SavedPoint()
	if p then
		holder:SetPoint("BOTTOMLEFT", UIParent, "CENTER", p[1] / k, p[2] / k)
	else
		local x, y = BlizzardCorner()
		holder:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / k, y / k)
	end
end

local function Holder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpookieUIBNetToastHolder", UIParent)
	holder:SetSize(WIDTH, HEIGHT)
	holder:SetFrameStrata("LOW")
	holder:SetMovable(true) -- the move mode's drag (StartMoving)
	holder:SetClampedToScreen(true)
	holder:EnableMouse(false)
	PlaceHolder()
	return holder
end
T.Holder = Holder

-- Drawn like the online toast (BNet.xml): the toast backdrop, the friends icon, the name in Battle.net blue and the
-- line under it in grey, in the friends font. Our own frame inside the holder.
local function Sample()
	if sample then return sample end
	sample = CreateFrame("Frame", nil, Holder(), "BackdropTemplate")
	sample:SetAllPoints()
	local backdrop = rawget(_G, "BACKDROP_TOAST_12_12")
	if type(backdrop) == "table" and sample.SetBackdrop then pcall(sample.SetBackdrop, sample, backdrop) end
	local icon = sample:CreateTexture(nil, "BORDER")
	icon:SetSize(40, 40)
	icon:SetPoint("LEFT", 4, 0)
	icon:SetTexture("Interface\\FriendsFrame\\UI-Toast-ToastIcons")
	icon:SetTexCoord(0, 0.25, 0.5, 1)
	local function Line(y, r, g, b, text)
		local fs = sample:CreateFontString(nil, "BORDER")
		local font = rawget(_G, "FriendsFont_Normal")
		if type(font) == "table" then fs:SetFontObject(font) else ns.Style.SetFont(fs, ns.Style.GAME_FONT, 12, "") end
		fs:SetPoint("TOPLEFT", 44, y)
		fs:SetPoint("RIGHT", -20, 0)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		fs:SetTextColor(r, g, b)
		fs:SetText(text)
		return fs
	end
	-- the online toast's three lines (BNet.lua ShowToast: account name, character, "has come online"), 10 high, 4 apart
	Line(-10, 0.510, 0.773, 1, "Battle.net friend")
	Line(-24, 0.510, 0.773, 1, "Character")
	Line(-38, 0.486, 0.518, 0.541, rawget(_G, "BN_TOAST_ONLINE") or "has come online.")
	sample:Hide()
	return sample
end

function T.Sample(on)
	if on then
		PlaceHolder()
		Sample():Show()
	elseif sample then
		sample:Hide()
	end
end

-- After a drop or a nudge: the holder's bottom-left into bnToastPoint, the toast placed again.
local function Save()
	local db = Settings()
	local rect = ns.MoveMode and ns.MoveMode.Rect(Holder())
	if db and rect then
		local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
		db.bnToastPoint = { math.floor(rect.l - W / 2 + 0.5), math.floor(rect.b - H / 2 + 0.5) }
	end
	T.Refresh()
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

-- No saved place: above the chat tabs (DockedPoint) when the tab is readable, else Blizzard's place: nothing is called. Blizzard's chain places the toast again the next time one shows
-- (UpdateAnchors runs as it shows); a toast up right now stays where it is for its few seconds. Calling Blizzard's
-- UpdateAnchors from here would run its whole chain under our taint.
function T.Refresh()
	ScaleToast()
	if SavedPoint() then
		Hook()
		local toast = rawget(_G, "BNToastFrame")
		if watcher and type(toast) == "table" and toast:IsShown() then
			PlaceToast()
			watcher:Show()
		end
	elseif watcher then
		watcher:Hide()
	end
	PlaceHolder()
end

function T.Move()
	local MoveMode = ns.MoveMode
	if not MoveMode or InCombatLockdown() then return false end
	if MoveMode.IsActive() then MoveMode.Choose("bnetToast") return true end
	return MoveMode.Enter("own", "bnetToast")
end

function T.Reset()
	if InCombatLockdown() then return end
	ns.SetOption(MODULE_ID, "bnToastPoint", false)
	T.Refresh()
end

-- Every text PlaceNote can say (the options row measures its note column by them: UI/Panel.lua NoteRoom).
T.PLACE_NOTES = { "Moved", "Blizzard's place", "Above the chat tabs" }
function T.PlaceNote()
	local db = Settings()
	if type(db and db.bnToastPoint) == "table" then return T.PLACE_NOTES[1] end
	return DockedPoint() and T.PLACE_NOTES[3] or T.PLACE_NOTES[2]
end

-- The toast's left and top from the screen's centre (UIParent units), where it sits now (saved or docked), or nil in
-- Blizzard's place: Reminders' default sits on it (the user 2026-11-23).
function ns.BNetToastTop()
	local p = SavedPoint()
	if not p then return nil end
	return p[1], p[2] + HEIGHT * Scale()
end

ns.MoveMode.Register("bnetToast", {
	label = "Battle.net toast", module = MODULE_ID, keys = { "bnToastPoint" }, default = { -347, -99 },
	quick = { { key = "bnToastScale", label = "Size" } }, size = "bnToastScale", -- a generic Size (0.99.112)
	enabled = function() return true end,
	frame = Holder,
	sample = Guard(function(on) T.Sample(on) end),
	save = Save,
	apply = function() T.Refresh() end,
})
