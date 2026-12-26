-- Frames a 3D model so the whole creature shows: full height with MARGIN (8% of the box) above the head and below
-- the feet, centred across and up, gnome to tauren to dragon (the user, 2026-10-09: heads cut off at the top of the
-- recipe detail's, the dungeon quest zoom's and the loot view's model boxes). One helper for every full-body model box of
-- ours: UI/TooltipModel.lua, Modules/Professions/Recipes.lua, Modules/Guide/DungeonsFinderArt.lua (Art.ModelBox: the
-- quest zoom and the loot view), Modules/Guide/DungeonsFinderForMe.lua (the doll). Not the face squares (Rares.lua,
-- the unit frame portraits): those want the portrait camera.
--
-- Forever facts (Blizzard_APIDocumentationGenerated in references/wow-ui-source-forever):
--   * PlayerModel / DressUpModel (SimpleModelAPI + CharacterModelBase) have no bounding box call. They have the
--     full-body camera (SetPortraitZoom(0)) scaled by SetCamDistanceScale, GetDisplayInfo, ZeroCachedCenterXY, and a
--     custom camera (MakeCurrentCameraCustom, SetCameraPosition / SetCameraTarget in MODEL space). ModelFrames.lua's
--     Model_ApplyUICamera sets its camera in camera (scene) space and converts it with TransformCameraSpaceToModelSpace
--     first; so do we (below).
--   * A ModelScene actor has GetActiveBoundingBox (boxBottom, boxTop: x y z each, CatalogShop and ModelSceneActorMixin
--     unpack six numbers) and SetModelByCreatureDisplayID.
-- So the bounds come from one hidden probe: a ModelScene (alpha 0, 1 x 1) whose one actor loads each display id once
-- (a queue; cached per display id, false when no bounds come). With bounds, the model gets a custom camera: target the
-- bounds' middle height on the turning axis, distance so the height fills 84% of the box height, or the turning width
-- (twice the farthest corner from the axis) 84% of the box width, whichever is farther.
--
-- 0.86.5 in game (2026-10-09, the user's screenshots of the rare Roloch hovered three times): once centred at ~75% of
-- the box, twice at ~45%, sitting on the bottom edge. Why, and what is done about each:
--   1. Scale. The bounds are in scene units (the creature display's scale in); SetCameraPosition takes model units
--      (the scale out, once the model has loaded). A camera set after the load came out too far and too high by the
--      display scale: small and low. A camera set before the load (scale still 1) came out right. Which one won was
--      down to load timing: hence centred once, low the next. Now the camera is placed in scene space and converted
--      with TransformCameraSpaceToModelSpace, as Model_ApplyUICamera does: right in either state.
--   2. Timing. A fit could run on a stale size (the tooltip sizes after) or before the client's own camera reset on
--      load. Now every fit is re-run once on the next frame (Settle) with the size and model state of then, and on
--      OnShow too; the same steps in the same order every time (Reset), so the same model in the same box gives the
--      same camera on every show.
--   3. The first show of a display drew the full-body fallback (another size) until the bounds came. Now the model
--      is kept unseen (SetModelAlpha 0) while its bounds are pending, then shown framed; the fallback only shows when
--      no bounds come at all (always the same for that display).
--   4. Leftovers: SetPosition(0, 0, 0), ZeroCachedCenterXY (CharacterModelBase's cached centre, Blizzard's garrison
--      models zero it on load) and the camera are reset on every fit, so it turns about its own axis, centred.
--   5. Size: the old distance measured the height at the model's near edge (+ half its depth), ~75% at best. Now the
--      height is measured at the turning axis (84% fill) with a guard that the near half stays inside the box.
-- FOV: a PlayerModel's camera FOV is not readable and appears in none of Blizzard's source (Model_ApplyUICamera's
-- numbers come from the client's UiCamera table, not the Lua; GetCameraFOVDefaults is the world camera, 90 degrees
-- wide). Calibrated from the one screenshot where the camera was right (point 1): Roloch filled 74% of a 248 x 150
-- box at a distance worked out with FOV 0.6 over the box's shorter side, the formula predicts 75%; so 0.6 stays. The
-- probe (/spookie probe lfg) prints the box, the bounds, the distance, the FOV, the expected fill, the model units per
-- scene unit and the probe ModelScene's own FOV, for a recalibration from the user's numbers.
-- Without bounds (no display id, the probe failed, or no custom camera methods): SetPortraitZoom(0) +
-- SetCamDistanceScale, more for a box wider than tall and for a model taller than it is wide. Never turns the model:
-- rotation stays with each caller (after, run after every fit).

local _, ns = ...

local ModelFit = {}
ns.ModelFit = ModelFit

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("model fit")

ModelFit.MARGIN = 0.08 -- of the box, above the head and below the feet (or each side): the model fills 84%
ModelFit.FOV = 0.6 -- radians over the box's shorter side; calibrated from the 0.86.5 screenshot (header)
ModelFit.FALLBACK_SCALE = 1.4 -- SetCamDistanceScale of the full-body camera for a square box and a human
-- 0.99.188 (the user 2026-11-22, Farming's Scourge Warder and the map's rare cards): the full-body camera showed the
-- whole creature, then the custom camera took over once the bounds came (OnModelLoaded / the probe, up to seconds
-- later) - a visible jump, and too close: head and feet cut off (FOV 0.6 was calibrated while the scale bug of point 1
-- above was live). Off: every fit keeps the client's full-body camera, which frames the creature's real size itself; the
-- bounds only shape its distance (FallbackScale's height-to-width ratio). The custom camera stays here behind this
-- switch for a recalibration.
ModelFit.CUSTOM_CAMERA = false
local HUMAN_RATIO = 2.1 -- a human's height over its width (ModelSceneActorMixin's normalisation box: 2.118 / 0.9984)
local PROBE_WAIT = 3 -- seconds the probe waits for a display before it gives up on it (false: no bounds)

local function Number(value)
	if type(value) == "number" and not issecretvalue(value) and value == value then return value end
	return nil
end

-- bounds[display] = { h = height, span = turning width (2 x the farthest corner from the axis), z = middle height,
-- w = width, depth } or false (none came); nil: not asked yet.
local bounds = {}
local waiting = setmetatable({}, { __mode = "k" }) -- model -> the display id it waits on
local queue, probe = {}, nil
local Fit -- forward: the probe re-fits the models that waited

-- GetActiveBoundingBox: six numbers, or two Vector3D tables (the documentation's types). Nil when nothing usable.
local function ReadBox(actor)
	if not (actor and actor.GetActiveBoundingBox) then return nil end
	local ok, a, b, c, d, e, f = pcall(actor.GetActiveBoundingBox, actor)
	if not ok then return nil end
	if type(a) == "table" and type(b) == "table" and a.GetXYZ and b.GetXYZ then
		local x1, y1, z1 = a:GetXYZ()
		local x2, y2, z2 = b:GetXYZ()
		a, b, c, d, e, f = x1, y1, z1, x2, y2, z2
	end
	a, b, c, d, e, f = Number(a), Number(b), Number(c), Number(d), Number(e), Number(f)
	if not (a and b and c and d and e and f) then return nil end
	local h = f - c
	-- The turning radius: the box corner farthest from the axis (the model turns about its origin, not its middle).
	local r = math.max(math.sqrt(a * a + b * b), math.sqrt(a * a + e * e), math.sqrt(d * d + b * b), math.sqrt(d * d + e * e))
	if not (h > 0.01 and h < 500 and r < 500) then return nil end
	return { h = h, span = 2 * math.max(r, 0.005), z = (c + f) / 2, w = math.abs(d - a), depth = math.abs(e - b) }
end

local Next
local function Done(display, box)
	bounds[display] = box or false
	if probe then probe.current = nil end
	-- Taken out first: Fit can queue a model again (Request), and a key added to waiting mid-pairs breaks next().
	local ready = {}
	for model, wanted in pairs(waiting) do
		if wanted == display then ready[#ready + 1] = model end
	end
	for _, model in ipairs(ready) do
		waiting[model] = nil
		Fit(model)
	end
	Next()
end

local function ProbeLoaded()
	local display = probe and probe.current
	if not display then return end
	local actor = probe.actor
	if actor.IsGeoReady and actor:IsGeoReady() == false then return end -- not yet: the timeout or the next load event
	local box = ReadBox(actor)
	if box then Done(display, box) end
end

local function Probe()
	if probe ~= nil then return probe or nil end
	probe = false
	local ok, scene = pcall(CreateFrame, "ModelScene", nil, UIParent)
	if not (ok and type(scene) == "table" and scene.CreateActor) then return nil end
	local okActor, actor = pcall(scene.CreateActor, scene)
	if not (okActor and type(actor) == "table" and actor.SetModelByCreatureDisplayID and actor.GetActiveBoundingBox) then return nil end
	scene:SetSize(1, 1)
	scene:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
	scene:SetAlpha(0)
	if scene.EnableMouse then scene:EnableMouse(false) end
	if actor.HasScript and actor:HasScript("OnModelLoaded") then actor:SetScript("OnModelLoaded", Guard(ProbeLoaded)) end
	-- The engine's default model camera FOV, for the probe line only (a PlayerModel's own is not readable).
	if scene.GetCameraFieldOfView then
		local okFov, fov = pcall(scene.GetCameraFieldOfView, scene)
		ModelFit.sceneFov = okFov and Number(fov) or nil
	end
	probe = { scene = scene, actor = actor }
	return probe
end

Next = function()
	local p = Probe()
	if not p or p.current then return end
	local display = table.remove(queue, 1)
	while display and bounds[display] ~= nil do display = table.remove(queue, 1) end
	if not display then return end
	p.current = display
	local token = {}
	p.token = token
	if p.actor.ClearModel then pcall(p.actor.ClearModel, p.actor) end
	if not pcall(p.actor.SetModelByCreatureDisplayID, p.actor, display) then Done(display, nil) return end
	if not p.actor.IsLoaded or p.actor:IsLoaded() then ProbeLoaded() end
	if p.current == display and C_Timer and C_Timer.After then
		C_Timer.After(PROBE_WAIT, function()
			if p.current ~= display or p.token ~= token then return end
			Done(display, ReadBox(p.actor)) -- a last read; nil: no bounds for this display
		end)
	end
end

-- The display asked for now goes first: it is the one on screen (a recipe opened behind a queue of tooltip models
-- waited for all of them, ~5 s small, report 2026-10-11).
local function Request(display)
	if bounds[display] ~= nil then return end
	for i, d in ipairs(queue) do if d == display then table.remove(queue, i) break end end
	table.insert(queue, 1, display)
	if not Probe() then bounds[display] = false return end
	-- One measured for a box that shows something else by now does not hold this one up (a boss clicked after another
	-- waited out the first one's PROBE_WAIT, report 20261214-040611).
	local current = probe.current
	if current and current ~= display then
		local wanted = false
		for _, d in pairs(waiting) do if d == current then wanted = true break end end
		if not wanted then probe.current = nil end
	end
	Next()
end

-- tan of half the FOV up and across, for a box w x hh: FOV is over the shorter side.
local function Tans(w, hh, fov)
	local short = math.min(w, hh)
	local t = math.tan((fov or ModelFit.FOV) / 2)
	return t * hh / short, t * w / short
end

-- The custom camera's distance from the turning axis for a model of height h, turning width span, in a box w x hh
-- (pure, for the harness): the height plus margins fills the box height, or the turning width plus margins the box
-- width, whichever is farther; never so near that the near half's top (h/2 up, span/4 nearer) leaves the box.
function ModelFit.Distance(h, span, w, hh, margin, fov)
	margin = margin or ModelFit.MARGIN
	local tanV, tanH = Tans(w, hh, fov)
	local fill = math.max(0.2, 1 - 2 * margin)
	local byHeight = h / (fill * 2 * tanV)
	local byWidth = span / (fill * 2 * tanH)
	local nearHalf = h / (2 * tanV) + span / 4
	return math.max(byHeight, byWidth, nearHalf)
end

-- How much of the box height and width the model fills at distance d (pure: the harness and the probe line).
function ModelFit.Fill(h, span, d, w, hh, fov)
	local tanV, tanH = Tans(w, hh, fov)
	return h / (2 * d * tanV), span / (2 * d * tanH)
end

-- The full-body camera's distance scale when no custom camera is set (pure, for the harness): FALLBACK_SCALE, more
-- for a box wider than tall, more for a model taller than a human for its width (b: its bounds, or nil).
function ModelFit.FallbackScale(w, hh, b)
	local scale = ModelFit.FALLBACK_SCALE
	if w > hh then scale = scale * math.sqrt(w / hh) end
	if b and b.h and b.span then scale = scale * math.min(1.5, math.max(1, (b.h / b.span) / HUMAN_RATIO)) end
	return scale
end

-- The model's display id: what the client says, else the last one given to SetDisplayInfo / SetCreature (Attach's
-- hooks; GetDisplayInfo can answer 0 until the model has loaded).
local function DisplayOf(model)
	if model.GetDisplayInfo then
		local ok, display = pcall(model.GetDisplayInfo, model)
		display = ok and Number(display) or nil
		if display and display > 0 then return display end
	end
	return model.spookieFitDisplay
end

local function Try(model, method, ...)
	local fn = model[method]
	if type(fn) ~= "function" then return false end
	return (pcall(fn, model, ...))
end

-- A point in camera (scene) space to model space, as Model_ApplyUICamera does; ok false: no transform on this client
-- (the point is used as it is).
local function ToModel(model, x, y, z)
	if model.TransformCameraSpaceToModelSpace and CreateVector3D then
		local ok, v = pcall(model.TransformCameraSpaceToModelSpace, model, CreateVector3D(x, y, z))
		if ok and type(v) == "table" and v.GetXYZ then
			local mx, my, mz = v:GetXYZ()
			mx, my, mz = Number(mx), Number(my), Number(mz)
			if mx and my and mz then return mx, my, mz, true end
		end
	end
	return x, y, z, false
end

-- Model units per scene unit along the camera axis (1 / the display's scale once loaded); nil without the transform.
local function UnitsPerScene(model)
	local x0, y0, z0, ok0 = ToModel(model, 0, 0, 0)
	local x1, y1, z1, ok1 = ToModel(model, 1, 0, 0)
	if not (ok0 and ok1) then return nil end
	return math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2 + (z1 - z0) ^ 2)
end

-- The same start on every fit: the client's own camera back (RefreshCamera, CharacterModelBase), the full-body
-- camera at scale 1, the model at the origin.
local function Reset(model)
	Try(model, "RefreshCamera")
	Try(model, "SetPortraitZoom", 0)
	Try(model, "SetCamDistanceScale", 1)
	Try(model, "SetPosition", 0, 0, 0)
end

-- A model left unseen longer than the probe can take is shown with what it has: one stuck waiting stayed a dark
-- silhouette (report 2026-10-11, Dungeon loot's Faldrim Anvilmar). The frame's own alpha is the caller's (RareCard fades it).
local function Show(model, shown)
	model.spookieFitHidden = not shown or nil
	Try(model, "SetModelAlpha", shown and 1 or 0)
	if not shown and C_Timer and C_Timer.After then
		local token = {}
		model.spookieFitHideToken = token
		C_Timer.After(PROBE_WAIT + 1, function()
			if model.spookieFitHideToken == token and model.spookieFitHidden then
				model.spookieFitHidden = nil
				Try(model, "SetModelAlpha", 1)
			end
		end)
	end
end

-- Frames the model now. Returns how: "bounds" (custom camera from the bounds), "fallback", "pending" (the fallback
-- camera, the model unseen until its bounds come), or "wait" (no size yet: OnSizeChanged fits it).
local function Frame(model)
	local w, hh = model:GetSize()
	w, hh = Number(w), Number(hh)
	if not (w and hh and w > 1 and hh > 1) then return "wait" end
	model.spookieFitW, model.spookieFitH = w, hh
	local margin = model.spookieFitMargin or ModelFit.MARGIN
	local display = DisplayOf(model)
	-- No display id yet and the model still loading (SetCreature: the id comes with the load): unseen until
	-- OnModelLoaded fits it again, not drawn small with the fallback first.
	if not display and model.spookieFitLoading then
		Reset(model)
		model.spookieFitWay = "pending"
		Show(model, false)
		-- A load that never reports (no model for that NPC): drawn with the fallback after the probe's wait.
		if C_Timer and C_Timer.After then
			C_Timer.After(PROBE_WAIT, Guard(function()
				if model.spookieFitLoading then model.spookieFitLoading = nil Fit(model) end
			end))
		end
		return "pending"
	end
	local b = display and bounds[display]
	if display and b == nil then
		waiting[model] = display
		Request(display)
		b = bounds[display] -- the probe may have answered at once
	else
		waiting[model] = nil
	end
	Reset(model)
	if ModelFit.CUSTOM_CAMERA and b and model.MakeCurrentCameraCustom and model.SetCameraPosition and model.SetCameraTarget then
		local d = ModelFit.Distance(b.h, b.span, w, hh, margin)
		Try(model, "ZeroCachedCenterXY") -- the model's origin on the turning axis, where the camera looks
		local ok = Try(model, "MakeCurrentCameraCustom")
		if ok then
			local px, py, pz = ToModel(model, d, 0, b.z)
			local tx, ty, tz = ToModel(model, 0, 0, b.z)
			ok = Try(model, "SetCameraTarget", tx, ty, tz) and Try(model, "SetCameraPosition", px, py, pz)
		end
		if ok then
			model.spookieFitWay, model.spookieFitDistance = "bounds", d
			Show(model, true)
			local at = model.spookieFitReleasedAt
			if at and model.spookieFitReleased == display then
				model.spookieFitReleasedAt = nil
				if model.spookieFitReframed then model.spookieFitReframed(model, display, (GetTime and GetTime() or at) - at) end
			end
			return "bounds"
		end
		Reset(model) -- a half-set custom camera: back to the full-body one
	end
	local scale = ModelFit.FallbackScale(w, hh, b or nil)
	Try(model, "SetCamDistanceScale", scale)
	local pending = display ~= nil and b == nil and model.spookieFitReleased ~= display
	model.spookieFitWay, model.spookieFitDistance = pending and "pending" or "fallback", scale
	Show(model, not pending)
	return model.spookieFitWay
end

-- The caller has waited long enough: the model shown now, at the distance it has, and no later fit hides it again.
-- Its bounds still come, and frame it then (0.99.617; until then they were kept for the next showing only, "it would
-- jump" - and Dungeon loot, the one caller, showed every model with the fallback camera: 25 of 25 lines of
-- dungeons.loadTrace in report 20261223-171050, Cinder a fifth of its box high). model.spookieFitReframed(model,
-- display, seconds since the release), when set, hears of it.
function ModelFit.Release(model)
	local display = DisplayOf(model)
	if model.spookieFitWay ~= "pending" or not display then return end
	model.spookieFitReleased, model.spookieFitReleasedAt = display, GetTime and GetTime() or nil
	model.spookieFitWay = "fallback"
	Show(model, true)
end

-- Frame, then the caller's own after-fit (Attach's after: its turn), on every way but "wait".
local function Run(model)
	local way = Frame(model)
	local after = way ~= "wait" and model.spookieFitAfter
	if after then after(model) end
	return way
end

-- Once more on the next frame, with the size and model state of then (a tooltip sizes after its lines; the client
-- resets a model's camera as it loads). One per model per frame; the settle itself does not settle again.
local function Settle(model)
	if model.spookieFitSettling or not (C_Timer and C_Timer.After) then return end
	model.spookieFitSettling = true
	C_Timer.After(0, Guard(function()
		model.spookieFitSettling = nil
		if model.IsVisible and not model:IsVisible() then return end -- OnShow fits it
		Run(model)
	end))
end

Fit = function(model)
	if type(model) ~= "table" then return "wait" end
	local way = Run(model)
	if way ~= "wait" then Settle(model) end
	return way
end
ModelFit.Fit = Fit

-- Once per model frame: fits it on OnModelLoaded, OnSizeChanged and OnShow (hooked: a caller's own OnModelLoaded set
-- with SetScript before this stays; one set after must HookScript, or SetScript drops this), and keeps the display id
-- it was given (DisplayOf). after(model): optional, run after every fit (the caller's turn: a camera change must not
-- leave the model facing elsewhere); margin: optional.
function ModelFit.Attach(model, after, margin)
	if type(model) ~= "table" then return model end
	model.spookieFitAfter, model.spookieFitMargin = after, margin
	if model.spookieFitAttached then return model end
	model.spookieFitAttached = true
	local fit = Guard(function(self) Fit(self) end)
	if model.HookScript and model.HasScript then
		for _, script in ipairs({ "OnModelLoaded", "OnSizeChanged", "OnShow" }) do
			if model:HasScript(script) then
				model:HookScript(script, script == "OnModelLoaded" and Guard(function(self) self.spookieFitLoading = nil Fit(self) end) or fit)
			end
		end
	end
	if hooksecurefunc then
		local function Keep(display) display = Number(display) model.spookieFitDisplay = display and display > 0 and display or nil end
		if type(model.SetDisplayInfo) == "function" then hooksecurefunc(model, "SetDisplayInfo", function(_, display) Keep(display) end) end
		-- SetCreature without a display id: the id comes with the load, the model waits unseen until then (Frame).
		if type(model.SetCreature) == "function" then hooksecurefunc(model, "SetCreature", function(_, _, display) Keep(display) model.spookieFitLoading = not model.spookieFitDisplay or nil end) end
		for _, method in ipairs({ "ClearModel", "SetUnit" }) do
			if type(model[method]) == "function" then hooksecurefunc(model, method, function() Keep(nil) model.spookieFitLoading = nil end) end
		end
	end
	return model
end

-- For the probe and the harness: how a model was framed, with every number a recalibration needs.
function ModelFit.Describe(model)
	if type(model) ~= "table" then return "no model" end
	local display = DisplayOf(model)
	local b = display and bounds[display]
	local w, hh = model.spookieFitW, model.spookieFitH
	local d, way = model.spookieFitDistance, model.spookieFitWay
	local fill = "-"
	if b and w and way == "bounds" and d then
		local fh, fw = ModelFit.Fill(b.h, b.span, d, w, hh)
		fill = ("%d%% high %d%% wide"):format(math.floor(fh * 100 + 0.5), math.floor(fw * 100 + 0.5))
	end
	local function Three(method)
		if not model[method] then return "-" end
		local ok, x, y, z = pcall(model[method], model)
		x, y, z = ok and Number(x), ok and Number(y), ok and Number(z)
		return x and ("%.2f %.2f %.2f"):format(x, y or 0, z or 0) or "-"
	end
	local units = UnitsPerScene(model)
	return ("box %s, display %s, bounds %s, way %s, distance %s, fov %.2f (scene %s), fill %s, model units/scene %s, camera %s -> %s%s"):format(
		w and ("%dx%d"):format(math.floor(w + 0.5), math.floor(hh + 0.5)) or "-", tostring(display),
		b and ("h %.2f turn %.2f mid %.2f (w %.2f d %.2f)"):format(b.h, b.span, b.z, b.w or 0, b.depth or 0) or tostring(b),
		tostring(way), d and ("%.2f"):format(d) or "-", ModelFit.FOV,
		ModelFit.sceneFov and ("%.2f"):format(ModelFit.sceneFov) or "-", fill, units and ("%.3f"):format(units) or "-",
		Three("GetCameraPosition"), Three("GetCameraTarget"), model.spookieFitHidden and ", unseen" or "")
end

-- docs/harness: the bounds cache and the queue, to reset between checks; rebuild: the probe is made again on next use.
function ModelFit.Reset(rebuild)
	for k in pairs(bounds) do bounds[k] = nil end
	for k in pairs(waiting) do waiting[k] = nil end
	for i = #queue, 1, -1 do queue[i] = nil end
	if probe then probe.current = nil end
	if rebuild then probe = nil end
end
function ModelFit.Bounds(display) return bounds[display] end
