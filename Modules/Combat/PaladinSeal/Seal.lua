-- Paladin seals, the state (2026-12-17; build notes docs/research/2026-12-17-paladin-seal-build.md): what the game
-- says, read the safe way, and the recorder that keeps how it answered.
--
-- Where each part comes from (unknown = the part is not shown, never guessed; rulebook section 6):
--   the seal and its time   the cast clock: UNIT_SPELLCAST_SUCCEEDED for you with a seal's id starts 30 s. A secret or
--                           missing id starts nothing. Corrected from the buff read by id (GetPlayerAuraBySpellID) when it
--                           answers plainly; out of combat "no buff" ends it. Death ends it. A /reload in combat knows no
--                           seal until the next cast or the fight's end.
--   Holy Shield             the same, 10 s.
--   the stored copies       the pips are always the engine's own slots (Display.lua); the number is read only for the
--                           next button: by id, plainly. A plain "none" counts as 0 only out of combat or for a spell the
--                           game calls NeverSecret; else unknown, and the engine's gate shows the swap by itself.
--   Judgement ready         GetSpellCooldown plainly; else our own clock from your cast and the length last seen plainly
--                           (else the base cooldown, else 10 s); never seen and never cast: unknown (no Judgement call).
--   mana for both           your mana and the two seals' costs, all plain; else unknown (no swap call).
--   Hammer of Wrath         IsSpellUsable and IsSpellInRange on the target, plain true only.
--   the swing               PLAYER_SWING's plain length (melee).
-- The recorder (ns.RECORDS sealFacts, per game build; global SpookieUIPaladinSealTrace, which every F7 report copies): per
-- question in combat (C.) and calm (o.), how often it answered plain / secret / nothing / error, with one plain example
-- (never a name); at each fight's end our own swing count against the real copies; how many calls each path made; the
-- engine slots built or refused; the game's secrecy level of the seals, Echoes and Holy Shield at login.
local _, ns = ...

local M = ns.PaladinSealModel
local issecret = issecretvalue or function() return false end

local S = {}
ns.PaladinSeal = S

S.clock = function() return GetTime() end -- (the harness swaps it)
S.FACTS_VER = 1
S.FACTS_KEEP = 8
ns.RECORDS.sealFacts = true

local db             -- the module's settings
local on = false     -- listening
local seal, shield   -- { kind, id, start, dur, born } / { start, dur, born }
local home           -- the seal copies are built with
local swing          -- { start, dur }
local swings = 0     -- melee swings this fight (our own count, for the recorder only)
local judge = {}     -- { readyAt, len, lastCast }
local knownId = {}   -- kind -> the highest rank you know
local talent = false
local keys = {}      -- kind -> the key text of the first action button holding it ("" none)

--------------------------------------------------------------------------------
-- The recorder
--------------------------------------------------------------------------------

function S.Record()
	local settings = db or (ns.GetDB and ns.GetDB("paladinSeal"))
	if type(settings) ~= "table" then return nil end
	local record = settings.sealFacts
	if not S.build then
		local ok, _, build = pcall(GetBuildInfo)
		S.build = (ok and not issecret(build) and build) and tostring(build) or "?"
	end
	local build = S.build
	if type(record) ~= "table" or record.ver ~= S.FACTS_VER or record.build ~= build then
		record = { ver = S.FACTS_VER, build = build, tally = {}, ends = {}, calls = {}, slots = {}, secrecy = {}, casts = 0, swings = 0 }
		settings.sealFacts = record
	end
	_G.SpookieUIPaladinSealTrace = record
	return record
end

-- One question to the game, guarded and counted: the answer's kind ("plain", "secret", "nothing", "error") and, when
-- plain, the value. pick: which of the results counts (default the first).
function S.Ask(key, pick, fn, ...)
	local record = S.Record()
	local tally
	if record then
		key = (InCombatLockdown() and "C." or "o.") .. key
		tally = record.tally[key]
		if not tally then tally = { 0, 0, 0, 0 } record.tally[key] = tally end
	end
	if type(fn) ~= "function" then
		if tally then tally[4] = tally[4] + 1 tally[5] = "missing" end
		return "error"
	end
	local result = { pcall(fn, ...) }
	if not result[1] then
		if tally then tally[4] = tally[4] + 1 tally[5] = tally[5] or tostring(result[2]):gsub("^.-:%d+: ", ""):sub(1, 40) end
		return "error"
	end
	local v = result[(pick or 1) + 1]
	if issecret(v) then
		if tally then tally[2] = tally[2] + 1 end
		return "secret"
	end
	if v == nil then
		if tally then tally[3] = tally[3] + 1 end
		return "nothing"
	end
	if tally then
		tally[1] = tally[1] + 1
		if tally[5] == nil then tally[5] = (type(v) == "table" and "table" or tostring(v)):sub(1, 14) end
		-- a yes / no answer: how often each (Hammer always usable, or only under 20 %?)
		if v == true then tally[6] = (tally[6] or 0) + 1 elseif v == false then tally[7] = (tally[7] or 0) + 1 end
	end
	return "plain", v, result
end

local function Count(name)
	local record = S.Record()
	if record then record.calls[name] = (record.calls[name] or 0) + 1 end
end
S.Count = Count

--------------------------------------------------------------------------------
-- Spells you know, keys
--------------------------------------------------------------------------------

local function Known(id)
	local ok, yes = pcall(IsPlayerSpell, id)
	return ok and not issecret(yes) and yes == true
end

function S.ReadKnown()
	knownId = {}
	for kind, def in pairs(M.KINDS) do
		for i = #def.ids, 1, -1 do
			if Known(def.ids[i]) then knownId[kind] = def.ids[i] break end
		end
	end
	local shieldId
	for i = #M.SHIELD, 1, -1 do if Known(M.SHIELD[i]) then shieldId = M.SHIELD[i] break end end
	knownId.hs = shieldId
	talent = Known(M.UNSEALED)
	S.ReadKeys()
end
function S.KnownId(kind) return knownId[kind] end
function S.Talent() return talent end

-- The action bar's binding per page (Blizzard_ActionBar MultiActionBars.xml commandNamePrefix; the main bar ACTIONBUTTON).
local PAGE_COMMAND = { [1] = "ACTIONBUTTON", [3] = "MULTIACTIONBAR3BUTTON", [4] = "MULTIACTIONBAR4BUTTON", [5] = "MULTIACTIONBAR2BUTTON",
	[6] = "MULTIACTIONBAR1BUTTON", [13] = "MULTIACTIONBAR5BUTTON", [14] = "MULTIACTIONBAR6BUTTON", [15] = "MULTIACTIONBAR7BUTTON" }
local function KeyOfSlot(slot)
	if type(slot) ~= "number" then return nil end
	local page, index = math.floor((slot - 1) / 12) + 1, (slot - 1) % 12 + 1
	local command = PAGE_COMMAND[page]
	if not command then return nil end
	local ok, key = pcall(GetBindingKey, command .. index)
	if not ok or type(key) ~= "string" or key == "" then return nil end
	local okText, text = pcall(GetBindingText, key, true)
	text = (okText and type(text) == "string" and text ~= "") and text or key
	return text
end
function S.ReadKeys()
	keys = {}
	local find = C_ActionBar and C_ActionBar.FindSpellActionButtons
	for kind, def in pairs(M.KINDS) do
		local text
		if find then
			for i = #def.ids, 1, -1 do
				local ok, slots = pcall(find, def.ids[i])
				if ok and type(slots) == "table" and not issecret(slots) then
					for _, slot in ipairs(slots) do text = KeyOfSlot(slot) if text then break end end
				end
				if text then break end
			end
		end
		keys[kind] = text or ""
	end
end
function S.KeyOf(kind) return keys[kind] or "" end

-- The icon of a kind (the client's own art), or the question mark.
function S.IconOf(kind)
	local def = M.KINDS[kind]
	local id = knownId[kind] or (def and def.ids[#def.ids]) or (kind == "hs" and M.SHIELD[#M.SHIELD]) or nil
	local get = C_Spell and C_Spell.GetSpellTexture
	if id and get then
		local ok, icon = pcall(get, id)
		if ok and icon and not issecret(icon) then return icon end
	end
	return 134400 -- INV_Misc_QuestionMark
end

--------------------------------------------------------------------------------
-- Reading the buffs (by id; never a list, never in combat unless the answer is plain)
--------------------------------------------------------------------------------

-- One field of a table the game gave, counted per field (key.field: plain / secret / nothing / error), plain or nil:
-- the report proves which fields can be read, not only that a table came back.
function S.FieldOf(key, t, name)
	local state, v = S.Ask(key .. "." .. name, 1, function() return t[name] end)
	if state ~= "plain" then return nil end
	return v
end

local NEVER_SECRET = Enum and Enum.SecrecyLevel and Enum.SecrecyLevel.NeverSecret or 0
local secrecy = {} -- id -> the game's level, read once at the start
local function NeverSecret(id) return secrecy[id] == NEVER_SECRET end
-- Whether a plain "no buff" can be trusted now: out of combat with auras not secret, or a NeverSecret spell.
local function NoneMeansNone(id)
	if NeverSecret(id) then return true end
	if InCombatLockdown() then return false end
	local should = C_Secrets and C_Secrets.ShouldAurasBeSecret
	if should then
		local ok, yes = pcall(should)
		if not ok or issecret(yes) or yes then return false end
	end
	return true
end
S.NoneMeansNone = NoneMeansNone

function S.ReadSecrecy()
	local get = C_Secrets and C_Secrets.GetSpellAuraSecrecy
	local record = S.Record()
	local summary = {}
	local function Level(id, group)
		if not get then return end
		local ok, v = pcall(get, id)
		if ok and not issecret(v) and type(v) == "number" then
			secrecy[id] = v
			summary[group .. v] = (summary[group .. v] or 0) + 1
		else
			summary[group .. "?"] = (summary[group .. "?"] or 0) + 1
		end
	end
	for _, kind in ipairs(M.SEAL_KINDS) do for _, id in ipairs(M.KINDS[kind].ids) do Level(id, "seal") end end
	for id in pairs(M.ECHO_OF) do Level(id, "echo") end
	for _, id in ipairs(M.SHIELD) do Level(id, "hs") end
	if record then record.secrecy = summary end
end

-- The plain buff of one id: "plain", { expires, dur, count } | "none" (trusted) | nil (unknown).
-- In combat only for a spell the game calls NeverSecret (else the engine's slots and gate answer; nothing is asked).
local function ReadBuff(key, id)
	if InCombatLockdown() and not NeverSecret(id) then return nil end
	local kind, aura = S.Ask(key, 1, C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, id)
	if kind == "plain" then
		local expires, dur, count = S.FieldOf(key, aura, "expirationTime"), S.FieldOf(key, aura, "duration"), S.FieldOf(key, aura, "applications")
		return "plain", { expires = type(expires) == "number" and expires or nil, dur = type(dur) == "number" and dur or nil,
			count = type(count) == "number" and count or nil }
	end
	if kind == "nothing" and NoneMeansNone(id) then return "none" end
	return nil
end

-- The seal from the buffs (each rank by id); corrects or ends the cast clock where the answer is plain.
function S.ReadSeal()
	local found, anyUnknown = nil, false
	for _, kind in ipairs(M.SEAL_KINDS) do
		for _, id in ipairs(M.KINDS[kind].ids) do
			local state, buff = ReadBuff("aura.seal", id)
			if state == "plain" then found = { kind = kind, id = id, buff = buff } break end
			if state == nil then anyUnknown = true end
		end
		if found then break end
	end
	local now = S.clock()
	-- the first calm read after a cast: the cast's id against the buff's id ("20920>20920", "20920>none"), so the first
	-- report shows whether every seal's buff carries an id of our table
	if seal and seal.castId and not seal.matched and not anyUnknown then
		seal.matched = true
		local record = S.Record()
		if record then
			record.match = record.match or {}
			if #record.match < S.FACTS_KEEP then record.match[#record.match + 1] = seal.castId .. ">" .. (found and found.id or "none") end
		end
	end
	if found then
		local b = found.buff
		local dur = (b.dur and b.dur > 0) and b.dur or M.SEAL_TIME
		local same = seal and seal.kind == found.kind
		local start = (b.expires and b.expires > 0) and (b.expires - dur) or (same and seal.start) or now
		if not same then home = M.NextHome(home, found.kind) end
		seal = { kind = found.kind, id = found.id, start = start, dur = dur, born = same and seal.born or nil, confirmed = true,
			castId = same and seal.castId or nil, matched = true }
	elseif not anyUnknown then
		-- no seal buff: it ended (cancelled, dispelled, run out). A cast clock never seen as a buff stays until its 30 s
		-- (a buff id missing from our table must not hide the arc a second after the cast; the match line records it)
		if not (seal and not seal.confirmed and seal.start + seal.dur > now) then seal = nil end
	end
	-- Holy Shield the same way
	local hsFound, hsUnknown
	for _, id in ipairs(M.SHIELD) do
		local state, buff = ReadBuff("aura.shield", id)
		if state == "plain" then hsFound = buff break end
		if state == nil then hsUnknown = true end
	end
	if hsFound then
		local dur = (hsFound.dur and hsFound.dur > 0) and hsFound.dur or M.SHIELD_TIME
		shield = { start = (hsFound.expires and hsFound.expires > 0) and (hsFound.expires - dur) or (shield and shield.start) or now, dur = dur, born = shield and shield.born }
	elseif not hsUnknown then
		shield = nil
	end
end

-- The stored copies of one seal: a plain number, or nil (unknown).
function S.Copies(kind)
	local echo = M.KINDS[kind] and M.KINDS[kind].echo
	if not echo then return nil end
	local state, buff = ReadBuff("aura.echo", echo)
	if state == "plain" then return math.max(1, buff.count or 1) end -- (a present Echo is one copy at least)
	if state == "none" then return 0 end
	return nil
end

--------------------------------------------------------------------------------
-- Judgement, mana, Hammer of Wrath, the target
--------------------------------------------------------------------------------

function S.JudgeReadyAt(now)
	local id = knownId.jd
	if not id then return nil end
	local kind, info = S.Ask("cd.judge", 1, C_Spell and C_Spell.GetSpellCooldown, id)
	if kind == "plain" then
		local start, dur = S.FieldOf("cd.judge", info, "startTime"), S.FieldOf("cd.judge", info, "duration")
		if type(start) == "number" and type(dur) == "number" then
			if dur > M.GCD + 0.05 then
				judge.len = dur
				judge.readyAt = start + dur
			else
				judge.readyAt = math.min(judge.readyAt or now, now) -- off cooldown (or only the global cooldown)
				if judge.lastCast and judge.len and judge.lastCast + judge.len > now then judge.readyAt = judge.lastCast + judge.len end
			end
			return judge.readyAt
		end
	end
	return judge.readyAt -- our own clock (a cast sets it), or nil
end

local function BaseJudgeLength()
	if judge.len then return judge.len end
	local kind, ms = S.Ask("cd.judge.base", 1, GetSpellBaseCooldown, M.JUDGEMENT)
	if kind == "plain" and type(ms) == "number" and ms > 2000 then return ms / 1000 end
	return 10
end

local MANA = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
local function Cost(kind)
	local id = knownId[kind]
	if not id then return nil end
	local state, list = S.Ask("cost", 1, C_Spell and C_Spell.GetSpellPowerCost, id)
	if state ~= "plain" or type(list) ~= "table" then return nil end
	for i = 1, 4 do
		local okEntry, entry = pcall(function() return list[i] end)
		if not okEntry or issecret(entry) then return nil end -- unreadable: unknown, never "free"
		if entry == nil then break end
		local kindOf, cost = S.FieldOf("cost", entry, "type"), S.FieldOf("cost", entry, "cost")
		if kindOf == nil or cost == nil then return nil end
		if kindOf == MANA then return cost end
	end
	return 0 -- a plain list with no mana cost
end
-- Mana for the swap and the swap back: false only when the game says so plainly. 1 your mana against both costs (all
-- plain); 2 IsSpellUsable's "not enough power" for each seal (plain); else unknown, which does not block the call
-- (UnitPower is secret on the live client: references/live/combat/secrets.txt). The path is counted (mana.power /
-- mana.usable / mana.unknown, once per change).
local lastManaPath
local function ManaPath(path)
	if path ~= lastManaPath then lastManaPath = path Count("mana." .. path) end
end
function S.ManaBoth(a, b)
	local ca, cb = Cost(a), Cost(b)
	if ca and cb then
		local state, mana = S.Ask("mana", 1, UnitPower, "player", MANA)
		if state == "plain" and type(mana) == "number" then ManaPath("power") return mana >= ca + cb end
	end
	local short, known = false, 0
	for _, kind in ipairs({ a, b }) do
		local id = knownId[kind]
		if id then
			local state, lacks = S.Ask("usable.nomana", 2, C_Spell and C_Spell.IsSpellUsable, id)
			if state == "plain" then
				known = known + 1
				if lacks == true then short = true end
			end
		end
	end
	if short then ManaPath("usable") return false end
	if known == 2 then ManaPath("usable") return true end
	ManaPath("unknown")
	return nil
end

local function AskPlain(key, fn, ...)
	local state, v = S.Ask(key, 1, fn, ...)
	if state ~= "plain" then return nil end
	return v
end
function S.Hammer()
	local id = knownId.hm
	if not id then return nil, nil end
	local usable = AskPlain("usable.hammer", C_Spell and C_Spell.IsSpellUsable, id)
	local range = AskPlain("range.hammer", C_Spell and C_Spell.IsSpellInRange, id, "target")
	local inRange
	if range == true or range == 1 then inRange = true elseif range == false or range == 0 then inRange = false end
	if usable ~= true and usable ~= false then usable = nil end
	return usable, inRange
end
function S.TargetOk()
	local can = AskPlain("target.attack", UnitCanAttack, "player", "target")
	if can == false then return false end
	if can ~= true then return nil end
	local dead = AskPlain("target.dead", UnitIsDead, "target")
	if dead == true then return false end
	if dead ~= false then return nil end
	return true
end

--------------------------------------------------------------------------------
-- The decision, for the display (a few times a second while it shows)
--------------------------------------------------------------------------------

local lastCall, lastGate
function S.Decide(now)
	now = now or S.clock()
	local st = { now = now, inCombat = InCombatLockdown() and true or false, seal = seal, home = home, talent = talent, swing = swing,
		known = {} }
	for kind in pairs(M.KINDS) do st.known[kind] = knownId[kind] ~= nil end
	if not (seal and st.inCombat) then lastCall, lastGate = nil, nil return nil, nil, "calm" end
	st.targetOk = S.TargetOk()
	st.judgeReadyAt = S.JudgeReadyAt(now)
	st.hammerUsable, st.hammerInRange = S.Hammer()
	local pair = home and M.PAIRS[home]
	if talent and pair then
		st.manaBoth = S.ManaBoth(home, pair.spend)
		st.counts = {}
		st.counts[home] = S.Copies(home)
		st.counts[pair.spend] = S.Copies(pair.spend)
	end
	local call, gate, why = M.Decide(st)
	-- counted once per change, not per look
	if call ~= lastCall then if call then Count("lua." .. call) end lastCall = call end
	if gate ~= lastGate then if gate then Count("gate." .. gate) end lastGate = gate end
	return call, gate, why
end

-- What is up, as one string: a read that changes it wakes the display.
function S.Signature()
	return (seal and (seal.kind .. math.floor(seal.start * 10)) or "-") .. "/" .. (shield and math.floor(shield.start * 10) or "-")
end

-- Whose copies the diamonds show now (one strip on the rectangle at a time): under the home seal its own; under the
-- spender the home's until the first swing (that hit releases them), then the spender's; any other seal its own.
function S.PipKind()
	if not seal then return nil end
	local pair = home and M.PAIRS[home]
	if pair and seal.kind == pair.spend and seal.kind ~= home then
		return (seal.swung or 0) > 0 and pair.spend or home
	end
	return seal.kind
end

-- What the display draws: the seal, Holy Shield, the home seal, the swing, the copies' seal.
function S.Seal() return seal end
function S.Shield() return shield end
function S.Home() return home end
function S.Swing() return swing end

--------------------------------------------------------------------------------
-- Events (only while on, and only for a paladin)
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local readSoon -- a buff read asked for, out of combat
local keysSoon -- a key read asked for
local function ReadLater()
	if readSoon then return end
	readSoon = true
	C_Timer.After(0.2, function()
		readSoon = nil
		if not on or InCombatLockdown() then return end
		local before = S.Signature()
		ns.GuardCall("paladin seal read", S.ReadSeal)
		-- Judgement's state while it can still be read plainly (the first call in a fight needs it)
		ns.GuardCall("paladin seal judgement", S.JudgeReadyAt, S.clock())
		if S.Signature() ~= before and S.onChange then S.onChange() end
	end)
end

local function FightEnded()
	-- the truth beside our own count: the copies the buff says, read plainly now
	local record = S.Record()
	if record and swings > 0 and home then
		local real = S.Copies(home)
		local line = swings .. ">" .. (real == nil and "?" or tostring(real)) .. "/" .. tostring(home)
		if #record.ends < S.FACTS_KEEP then record.ends[#record.ends + 1] = line end
	end
	swings = 0
	ReadLater()
end

function S.OnEvent(event, ...)
	local now = S.clock()
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, id = ...
		if issecret(unit) then S.Ask("cast.unit", 1, function() return unit end) elseif unit ~= "player" then return end
		local kind = S.Ask("cast.id", 1, function() return id end)
		if kind ~= "plain" or type(id) ~= "number" then return end
		local record = S.Record()
		local sealKind = M.SEAL_OF[id]
		if sealKind then
			if record then record.casts = record.casts + 1 end
			home = M.NextHome(home, sealKind)
			seal = { kind = sealKind, id = id, start = now, dur = M.SEAL_TIME, born = now, castId = id }
		elseif M.SHIELD_ID[id] then
			shield = { start = now, dur = M.SHIELD_TIME, born = now }
		elseif id == M.JUDGEMENT then
			judge.lastCast = now
			judge.readyAt = now + BaseJudgeLength()
		end
		if S.onChange then S.onChange() end
	elseif event == "PLAYER_SWING" then
		local dur, kind = ...
		S.Ask("swing.dur", 1, function() return dur end)
		if issecret(dur) or issecret(kind) or type(dur) ~= "number" or kind == 2 then return end
		swing = { start = now, dur = dur }
		if seal then seal.swung = (seal.swung or 0) + 1 end -- (the diamonds: whose copies, S.PipKind)
		if InCombatLockdown() then
			swings = swings + 1
			local record = S.Record()
			if record then record.swings = record.swings + 1 end
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		FightEnded()
		if S.onChange then S.onChange() end
	elseif event == "PLAYER_REGEN_DISABLED" then
		swings = 0
		-- Judgement's state at the fight's start, while it may still answer plainly (seeds our own clock)
		S.JudgeReadyAt(now)
		if S.onChange then S.onChange() end
	elseif event == "UNIT_AURA" then
		if not InCombatLockdown() then ReadLater() end
	elseif event == "PLAYER_DEAD" then
		seal, shield, swing = nil, nil, nil
		if S.onChange then S.onChange() end
	elseif event == "SPELLS_CHANGED" or event == "PLAYER_TALENT_UPDATE" or event == "CHARACTER_POINTS_CHANGED" then
		S.ReadKnown()
		if S.onChange then S.onChange() end
	elseif event == "UPDATE_BINDINGS" or event == "ACTIONBAR_SLOT_CHANGED" then
		-- (ACTIONBAR_SLOT_CHANGED comes once per slot when a bar pages or a spec loads: one read after them)
		if keysSoon then return end
		keysSoon = true
		C_Timer.After(0.2, function()
			keysSoon = nil
			if not on then return end
			ns.GuardCall("paladin seal keys", S.ReadKeys)
			if S.onKeys then S.onKeys() end
		end)
	elseif event == "PLAYER_ENTERING_WORLD" then
		S.ReadKnown()
		ReadLater()
		if S.onChange then S.onChange() end
	end
end
events:SetScript("OnEvent", ns.Guard("paladin seal")(function(_, event, ...) S.OnEvent(event, ...) end))

local UNIT_EVENTS = { "UNIT_SPELLCAST_SUCCEEDED", "UNIT_AURA" }
local EVENTS = { "PLAYER_SWING", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_DEAD", "SPELLS_CHANGED",
	"PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED", "UPDATE_BINDINGS", "ACTIONBAR_SLOT_CHANGED", "PLAYER_ENTERING_WORLD" }

-- On: listen, learn what you know and read the buffs. Off: nothing heard, the state forgotten.
function S.SetEnabled(enabled, settings)
	db = settings or db
	enabled = enabled and true or false
	if enabled == on then return end
	on = enabled
	events:UnregisterAllEvents()
	if not on then
		seal, shield, swing, home = nil, nil, nil, nil
		return
	end
	local valid = C_EventUtils and C_EventUtils.IsEventValid
	for _, event in ipairs(UNIT_EVENTS) do
		if not valid or valid(event) then events:RegisterUnitEvent(event, "player") end
	end
	for _, event in ipairs(EVENTS) do
		if not valid or valid(event) then events:RegisterEvent(event) end
	end
	S.Record()
	S.ReadSecrecy()
	S.ReadKnown()
	if not InCombatLockdown() then ns.GuardCall("paladin seal read", S.ReadSeal) end
end
function S.Enabled() return on end
function S.Events() return events end

-- For the harness: forget everything.
function S.ResetForTest()
	seal, shield, swing, home, swings, judge, lastCall, lastGate = nil, nil, nil, nil, 0, {}, nil, nil
	secrecy = {}
end
