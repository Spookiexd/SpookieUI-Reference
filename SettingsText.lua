-- The settings as text: the share strings' codec and the difference from the defaults.
--
-- Encode/Decode: every string SpookieUI hands out to paste somewhere else (a profile "!SUI-PROF1!", a UI package
-- "!SUI-UI1!", a bar set "!SUI-BARS1!", a BiS list "!SUI-BIS1!") is its prefix + Base64(compressed(CBOR)) with
-- C_EncodingUtil, decoded under the format's own caps (2026-10-19: one copy instead of four, the outputs, limits and
-- error keys of each prefix unchanged). Diff (the difference from a fresh install's defaults) is what profiles and
-- exports store. The old text format (Serialize / Parse) went in 0.99.86: nothing had read it since profiles
-- moved to CBOR. Named Backup.lua until
-- 2026-10-19, after the settings backup in "SUI-n" account macros that SpookieUI 0.12-0.14 kept while build 69913
-- lost SavedVariables at a cold start; build 70009 fixed that, and the code that read those macros back one last time
-- and deleted them is gone (workarounds audit 2026-10-18).

local _, ns = ...

local B = {}
ns.SettingsText = B

--------------------------------------------------------------------------------
-- The share strings
--------------------------------------------------------------------------------

-- The client's codec, or nil when this client lacks a part of it.
local function Codec()
	local E = C_EncodingUtil
	if type(E) ~= "table" or not (E.SerializeCBOR and E.DeserializeCBOR and E.CompressString and E.DecompressString and E.EncodeBase64 and E.DecodeBase64) then return nil end
	return E
end
B.Codec = Codec

-- data as prefix .. Base64(compressed(CBOR)); nil and "client" when this client cannot.
function B.Encode(prefix, data)
	local E = Codec()
	if not E then return nil, "client" end
	local ok, text = pcall(function() return prefix .. E.EncodeBase64(E.CompressString(E.SerializeCBOR(data))) end)
	if not ok or type(text) ~= "string" then return nil, "client" end
	return text
end

-- A pasted string back to its data table, or nil and an error key. A pasted string is someone else's data: its length
-- is capped before anything else, the bytes after Base64 before they are inflated, the inflated bytes before CBOR.
-- caps = {
--   text = characters pasted, at most; long = the error past it ("long" when left out),
--   raw = bytes after Base64, at most (nil: no cap), inflated = bytes after inflating, at most,
--   newer = the error for a later format of this prefix's kind ("format" when left out),
--   kinds = { BIS = "bis", ... } other SpookieUI strings named by their kind, other = the error for any other
--   "!SUI-XX1!" string (nil: "foreign"),
-- }
-- Errors: "empty" (nothing at all), the caps' keys, "client" (no codec), "foreign" (anything else).
function B.Decode(text, prefix, caps)
	if type(text) ~= "string" then return nil, "empty" end
	if #text > caps.text then return nil, caps.long or "long" end
	text = text:gsub("%s+", "")
	if text == "" then return nil, "empty" end
	if text:sub(1, #prefix) ~= prefix then
		for kind, key in pairs(caps.kinds or {}) do
			if text:match("^!SUI%-" .. kind .. "%d+!") then return nil, key end
		end
		local kind, version = prefix:match("^!SUI%-(%u+)(%d+)!$")
		local later = tonumber(text:match("^!SUI%-" .. kind .. "(%d+)!") or "")
		if later and later > tonumber(version) then return nil, caps.newer or "format" end
		if caps.other and text:match("^!SUI%-%u+%d*!") then return nil, caps.other end
		return nil, "foreign"
	end
	local E = Codec()
	if not E then return nil, "client" end
	local ok, data = pcall(function()
		local raw = E.DecodeBase64(text:sub(#prefix + 1))
		if type(raw) ~= "string" or raw == "" or (caps.raw and #raw > caps.raw) then return nil end
		local inflated = E.DecompressString(raw)
		if type(inflated) ~= "string" or inflated == "" or #inflated > caps.inflated then return nil end
		return E.DeserializeCBOR(inflated)
	end)
	if not ok or type(data) ~= "table" then return nil, "foreign" end
	return data
end

-- Records the addon gathers on its own as you play, not settings you chose.
local NOT_SETTINGS = ns.RECORDS -- one list for reset, setup and this (Core.lua)

--------------------------------------------------------------------------------
-- The difference from the defaults
--------------------------------------------------------------------------------

local Same = ns.Same
B.Same = Same

-- The difference of a set of module settings (by module id; the live SpookieUIDB.modules when left out) from a base's
-- defaults: "spookie" = Spookie's own (def.defaults), "qol" = Quality of life's (ns.QolDefaults), anything else = a fresh
-- install's (ns.Defaults). Records are
-- never part of it. With knownOnly, a key without a default in either set is left out too (Profiles.lua: what an
-- export carries is what an import can check).
function B.Diff(settingsByModule, base, knownOnly)
	settingsByModule = settingsByModule or SpookieUIDB.modules
	local out = {}
	for id, def in pairs(ns.modules) do
		local settings = settingsByModule[id]
		local defaults = ns.BaseDefaults(def, base)
		local changed = {}
		local any = false
		for key, value in pairs(type(settings) == "table" and settings or {}) do
			local known = not knownOnly or (def.defaults and def.defaults[key] ~= nil) or (def.neutral and def.neutral[key] ~= nil)
			if known and not NOT_SETTINGS[key] and not Same(value, defaults[key]) then changed[key], any = value, true end
		end
		if any then out[id] = changed end
	end
	return out
end
