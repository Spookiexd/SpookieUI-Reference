-- A creature's 3D model at the foot of GameTooltip, shared by the Guide's tooltips: a beast on the Hunter pets page
-- (the user, 2026-10-03: "...") and a rare mob's map pin (the
-- user, 2026-10-03: "show the model of the mob too"). Moved here from Modules/Guide/HunterPets.lua unchanged. Since
-- 2026-10-09 the rare pins show the rare card instead (Modules/Guide/RareCard.lua, its own model on a stage); the
-- Hunter pets beasts still use this area.
--
-- One shared area, built on first use: a PlayerModel on a faint dark inset, under the tooltip's lines. The model is
-- the creature's display id from the data (classic-db's first model), else its npc id (SetCreature: a creature
-- Forever added, or one the pet recorder logged); when neither gives a model, the tooltip has no model area.
-- The space is blank tooltip lines the area is anchored to. Not GameTooltip_InsertFrame: it writes into
-- GameTooltip.insertedFrames, a Blizzard table (rulebook: no writes into Blizzard tables). Hooks instead: the area
-- goes when the tooltip hides or is cleared for anything else, and drops its model when it goes.
-- It turns slowly while shown (its own OnUpdate, which runs only while the tooltip shows it); with Reduce motion it
-- stands still at a three-quarter view.
--
-- Also here: ns.TooltipModel.Set / HasModel, the same display-then-npc-id lookup for a model frame of one's own (the
-- rare target button's portrait square).

local _, ns = ...

local Motion = ns.Motion
local TooltipModel = {}
ns.TooltipModel = TooltipModel

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("tooltip model")

local MODEL_W, MODEL_H, MODEL_GAP = 180, 150, 6
local MODEL_SPIN = 0.5 -- radians a second
local MODEL_FACING = 0.6 -- a three-quarter view to start from
local modelArea -- the shared area; false when this client cannot make a PlayerModel

local function Number(value, fallback)
	if type(value) == "number" and not issecretvalue(value) then return value end
	return fallback
end

local function HideModel()
	if modelArea and modelArea:IsShown() then modelArea:Hide() end
end

-- CharacterModelBase's SetRotation (what Blizzard's model frames turn with), else the plain model's SetFacing. Not
-- animated (SetRotation's animate defaults to true): a new show starts at MODEL_FACING, not swinging there from where
-- the last creature had turned to.
local function Turn(model, radians)
	if model.SetRotation then model:SetRotation(radians, false) else model:SetFacing(radians) end
end

-- Whole body with 8% room above and below, centred (UI/ModelFit.lua: the same camera on every show; it fits again on
-- the next frame, once the tooltip has its width), so a wolf and a kodo both fit; facing where the turn has got to.
local function ModelCamera(model)
	ns.ModelFit.Fit(model)
	Turn(model, modelArea and modelArea.facing or MODEL_FACING)
end

-- The frames of ours whose OnEnter draws a tooltip with a model (TooltipModel.Own, called where they are created).
-- Only theirs is run again to redraw: never a Blizzard frame's. Running a Blizzard frame's script from addon code
-- runs it tainted and every field it writes stays tainted (the player frame's health bar: lockShow, rulebook "Never
-- call a Blizzard frame's script handlers"). Any other owner simply gets no redraw; its next hover has the model.
local ownOwners = setmetatable({}, { __mode = "k" })
function TooltipModel.Own(frame)
	if type(frame) == "table" then ownOwners[frame] = true end
	return frame
end
function TooltipModel.IsOwn(frame) return frame ~= nil and ownOwners[frame] == true end

-- Loading resets the camera, so it is set again. A model the client had to fetch first: the tooltip it was for is
-- drawn again (once per creature), now with the model - when that tooltip's owner is one of ours.
local function ModelLoaded(model)
	ModelCamera(model)
	local area = modelArea
	local owner, key = area and area.pending, area and area.pendingKey
	if not owner then return end
	area.pending, area.pendingKey, area.retried = nil, nil, key
	if not ownOwners[owner] then return end
	if GameTooltip:IsShown() and GameTooltip:GetOwner() == owner then
		local onEnter = owner:GetScript("OnEnter") -- own frame: only owners registered with TooltipModel.Own get here
		if onEnter then onEnter(owner) end
	end
end

local function ModelArea()
	if modelArea ~= nil then return modelArea or nil end
	modelArea = false
	local area = CreateFrame("Frame", nil, GameTooltip)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, area)
	if not (ok and model and model.SetDisplayInfo) then return nil end
	area:SetSize(MODEL_W, MODEL_H)
	area:Hide()
	-- Black over the tooltip's own background, a little deeper toward the foot: ground under the creature.
	local back = area:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(1, 1, 1, 1)
	if back.SetGradient and CreateColor then
		back:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.45), CreateColor(0, 0, 0, 0.12))
	else
		back:SetColorTexture(0, 0, 0, 0.3)
	end
	if model.SetKeepModelOnHide then model:SetKeepModelOnHide(true) end -- set while the tooltip is still hidden; cleared in OnHide
	if model.HasScript and model:HasScript("OnModelLoaded") then model:SetScript("OnModelLoaded", Guard(ModelLoaded)) end
	-- After the SetScript above, which it hooks onto; re-fits when the tooltip resizes or the bounds arrive, then turns
	-- the model back to where the turn has got to.
	ns.ModelFit.Attach(model, function(self) Turn(self, area.facing or MODEL_FACING) end)
	model:SetPoint("TOPLEFT", 1, -1)
	model:SetPoint("BOTTOMRIGHT", -1, 1)
	area.model = model
	area.facing = MODEL_FACING
	area:SetScript("OnUpdate", function(self, elapsed)
		if Motion.reduced then return end
		self.facing = (self.facing + MODEL_SPIN * (Number(elapsed, 0))) % (2 * math.pi)
		Turn(self.model, self.facing)
	end)
	area:SetScript("OnHide", function(self)
		if self:IsShown() then self:Hide() end -- hidden with the tooltip: stays hidden for the tooltip's next owner
		self.pending, self.pendingKey = nil, nil
		pcall(self.model.ClearModel, self.model)
		self.facing = MODEL_FACING
		if GameTooltip.GetMinimumWidth and Number(GameTooltip:GetMinimumWidth(), 0) == MODEL_W then GameTooltip:SetMinimumWidth(0) end
	end)
	GameTooltip:HookScript("OnHide", Guard(HideModel))
	GameTooltip:HookScript("OnTooltipCleared", Guard(HideModel))
	modelArea = area
	return area
end

-- True when the model frame has a model file (SetCreature on a creature the client does not know gives none).
local function HasModel(model)
	if not model.GetModelFileID then return true end
	local ok, file = pcall(model.GetModelFileID, model)
	return ok and Number(file, 0) ~= 0
end
TooltipModel.HasModel = HasModel

-- The display id first, then the npc id; true once one of them gave the frame a model file.
local function SetModel(model, display, npcId)
	display, npcId = Number(display), Number(npcId)
	if display and display > 0 and pcall(model.SetDisplayInfo, model, display) and HasModel(model) then return true end
	if npcId and npcId > 0 and pcall(model.SetCreature, model, npcId) and HasModel(model) then return true end
	return false
end
TooltipModel.Set = SetModel

-- Puts the creature's model under GameTooltip's lines, before GameTooltip:Show(). owner: the frame whose OnEnter drew
-- the tooltip; key: the creature's data entry (one redraw per creature). When the client has to fetch the model
-- first, the area waits unseen (no lines) and OnModelLoaded draws the owner's tooltip again, once per creature, if
-- the owner is ours (TooltipModel.Own); when no model comes, the tooltip simply has none.
function TooltipModel.Add(owner, display, npcId, key)
	display, npcId = Number(display), Number(npcId)
	if not (display and display > 0) and not (npcId and npcId > 0) then return end
	local area = ModelArea()
	if not area then return end
	local model = area.model
	area:SetParent(GameTooltip)
	area:ClearAllPoints()
	area:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT")
	area:SetHeight(MODEL_H)
	area:Show()
	area.facing = MODEL_FACING
	if not SetModel(model, display, npcId) then
		if area.retried == key then area:Hide() return end
		area.pending, area.pendingKey = owner, key
		area:SetAlpha(0)
		return
	end
	area.pending = nil
	area:SetAlpha(1)
	ModelCamera(model)
	-- Blank lines as tall as the area (the way Blizzard's GameTooltip_InsertFrame counts them), the area on the first.
	local spacing = Number(GameTooltip.GetCustomLineSpacing and GameTooltip:GetCustomLineSpacing(), 2)
	local probe = GameTooltip.GetLeftLine and GameTooltip:GetLeftLine(2) -- a body line: line 1 is the larger title
	local lineHeight = Number(probe and probe.GetLineHeight and probe:GetLineHeight(), 12)
	if lineHeight <= 0 then lineHeight = 12 end
	local first = Number(GameTooltip:NumLines(), 0) + 1
	for _ = 1, math.ceil((MODEL_H + MODEL_GAP) / (lineHeight + spacing)) do GameTooltip:AddLine(" ") end
	local anchor = GameTooltip.GetLeftLine and GameTooltip:GetLeftLine(first)
	area:ClearAllPoints()
	if anchor then area:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -MODEL_GAP) else area:SetPoint("BOTTOMLEFT", GameTooltip, "BOTTOMLEFT", 10, 10) end
	area:SetPoint("RIGHT", GameTooltip, "RIGHT", -10, 0) -- as wide as the tooltip: the model stays centred
	area:SetHeight(MODEL_H)
	if GameTooltip.SetMinimumWidth and Number(GameTooltip.GetMinimumWidth and GameTooltip:GetMinimumWidth(), 0) < MODEL_W then
		GameTooltip:SetMinimumWidth(MODEL_W)
	end
end

-- docs/harness/run.lua: the tooltip's model area, once built.
function TooltipModel.Area() return modelArea or nil end
