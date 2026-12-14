-- The layer swap protocol (2026-11-15): the plain-text addon messages LayerSwap users exchange, so SpookieUI's Layer
-- (Modules/Guide/Layer.lua) and LayerSwap find each other and swap layers together. Written from the protocol as
-- data-sources/out/layerswap-research-2026-11-15.md section 2 "Messages" describes it (LayerSwap 1.14.23); LayerSwap is
-- All Rights Reserved, so nothing of its code is here: this file only reads and writes the same message shapes.
-- docs/specs/2026-11-15-layer-protocol.md lists them, docs/harness/layer.lua checks every shape against that list.
--
-- One prefix, "LayerSwap", every message a hidden addon WHISPER (live realms refuse addon messages to channels;
-- AreOutgoingAddonChatMessagesRestricted). The shapes:
--   ask     "inv layer <LS <zone> not <id> [not <id> ...] r2 <x>,<y>>"  leaving a layer (more "not": layers seen there)
--           "inv layer <LS <zone> want <id> r2 <x>,<y>>"                to one layer
--           "inv layer <LS <zone> r2 <x>,<y>>"                          any layer
--           r2: the rules the asker keeps (LayerSwap 1.14.42), behind a zone only (the re-ask to a host whose layer was
--                                                                    unknown, and an ask without a layer read)
--           p<language>.<location> after the rules (LayerSwap 1.14.70): the asker's Preferred Play pair (Options > Social);
--           the game places a player outside a group by it, so a host with the same pair moves it for good
--           zone = the zone-level uiMapID, x / y = percent on that map with one decimal.
--   heard   "heard <asker>|<id or ->|<zone or ->|<mark>"           every user in the asker's zone answers an ask:
--                                                                    its own layer, its zone, and one letter: h = can
--                                                                    invite now, s = hosting but skips this ask, p = hosting
--                                                                    but not now (a fight, a group, its break ...), o = Host
--                                                                    off (p and o: LayerSwap 1.14.61, 27 Nov 2026); "-" from
--                                                                    older clients (either of p / o, not told apart)
--   pref    "pref <language>.<location>"                             a host's own Preferred Play pair, sent with its invite
--                                                                    to an asker whose ask carried one (LayerSwap 1.14.70)
--   same    "same"                                                   a host on the asker's own layer
--   claim   "claim <asker>"                                          a host says it invites (guild route only; read)
-- A layer id is "<server>-<zoneUID>" from a creature's GUID; two ids are one layer when the server part matches (the key).
-- Pure: no frames, no events, no state.

local _, ns = ...

local P = {}
ns.LayerProtocol = P

P.PREFIX = "LayerSwap"
P.ASK = "inv layer"
P.SAME = "same"
P.MAX_BYTES = 255 -- SendAddonMessage's text limit
-- The rules an ask says its sender keeps ("r2" in the tag, LayerSwap 1.14.42, 21 Nov 2026): the game's 10 moves an hour
-- and no ask in a fight. Hosts read past it.
-- r3 (LayerSwap 1.14.52, here 2026-11-29): the asker also declines by itself an invite the game marks as from its own
-- layer (Layer.lua SameShardInvite), so a host whose own layer is unread invites it (LayerSwap Host.BLIND_RULES = 3).
P.RULES = 3

local ID = "%d+%-%d+"

-- A layer id's key: the server part ("6843" of "6843-8"); the id itself when it has no dash.
function P.Key(id)
	if type(id) ~= "string" then return nil end
	return id:match("^(%d+)%-") or id
end

-- Two ids on one layer: the same key.
function P.SameLayer(a, b)
	if type(a) ~= "string" or type(b) ~= "string" then return false end
	return a == b or P.Key(a) == P.Key(b)
end

-- The layer id a creature GUID carries ("Creature-0-<server>-<map>-<zoneUID>-<npc>-<spawn>"; a vehicle's has the same
-- shape), nil for anything else (players, pets carry their own kind; items, objects).
function P.IdOfGuid(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, server, _, zoneUID = strsplit("-", guid)
	if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
	if not (server and zoneUID and server:match("^%d+$") and zoneUID:match("^%d+$")) then return nil end
	return server .. "-" .. zoneUID
end

-- A name as the game hands a sender over ("First Surname-Realm") without its realm: how names travel in heard and claim.
function P.Short(name)
	if type(name) ~= "string" or name == "" then return nil end
	return name:match("^([^%-]+)") or name
end

local function Percent(v)
	if type(v) ~= "number" or v ~= v or v < 0 or v > 1 then return nil end
	return ("%.1f"):format(v * 100)
end

-- The ask. o = { zone = uiMapID, want = id, avoid = id, more = { id, ... } (layers seen there, after avoid), x, y (0-1) }.
-- want wins over avoid; more goes along only with avoid; the position only with a zone. Kept under 255 bytes: extra
-- "not" entries are dropped from the end.
function P.Ask(o)
	o = o or {}
	local words = { "<LS" }
	if o.zone then words[#words + 1] = tostring(o.zone) end
	if o.want then
		words[#words + 1] = "want " .. o.want
	elseif o.avoid then
		words[#words + 1] = "not " .. o.avoid
		for _, id in ipairs(o.more or {}) do
			if id ~= o.avoid then words[#words + 1] = "not " .. id end
		end
	end
	local px, py = Percent(o.x), Percent(o.y)
	local pos = (o.zone and px and py) and (px .. "," .. py) or nil
	local function Text()
		local all = {}
		for i, w in ipairs(words) do all[i] = w end
		-- the rules the asker keeps (LayerSwap 1.14.42): behind a zone only, between the layers and the position
		if o.zone then all[#all + 1] = "r" .. P.RULES end
		if o.zone and type(o.pref) == "string" and o.pref:match("^%d+%.%d+$") then all[#all + 1] = "p" .. o.pref end
		if pos then all[#all + 1] = pos end
		return P.ASK .. " " .. table.concat(all, " ") .. ">"
	end
	local text = Text()
	while #text > P.MAX_BYTES and #words > 3 and words[#words]:match("^not ") do
		table.remove(words)
		text = Text()
	end
	return text
end

-- Whether a text is an ask (any text starting "inv layer").
function P.IsAsk(text)
	return type(text) == "string" and text:find("^inv layer") ~= nil
end

-- What an ask says: { zone = number or nil, want, avoid (the first "not"), avoids = { every "not" in order }, x, y
-- (percent) }. An ask without the tag gives an empty reading (no zone: a host stays out).
function P.ReadAsk(text)
	local out = { avoids = {} }
	if type(text) ~= "string" then return out end
	local body = text:match("<LS([^<>]*)>")
	if not body then return out end
	out.tagged = true
	out.zone = tonumber(body:match("^%s*(%d+)%s") or body:match("^%s*(%d+)%s*$"))
	out.want = body:match("want%s+(" .. ID .. ")")
	for id in body:gmatch("not%s+(" .. ID .. ")") do out.avoids[#out.avoids + 1] = id end
	out.avoid = out.avoids[1]
	out.rules = tonumber((" " .. body .. " "):match("%sr(%d+)%s"))
	out.pref = (" " .. body .. " "):match("%sp(%d+%.%d+)%s")
	local x, y = body:match("(%d+%.?%d*),(%d+%.?%d*)%s*$")
	x, y = tonumber(x), tonumber(y)
	if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then out.x, out.y = x, y end
	return out
end

-- heard: the asker's name (as the asker's own client names it: "First Surname"), the replier's layer id, its zone and
-- its mark: "h" / "s" / "p" / "o" (true = "h", false / nil = "o").
local MARKS = { h = true, s = true, p = true, o = true }
function P.Heard(asker, id, zone, mark)
	if mark == true then mark = "h" elseif not MARKS[mark] then mark = "o" end
	return ("heard %s|%s|%s|%s"):format(tostring(asker), id or "-", zone and tostring(zone) or "-", mark)
end

-- asker, id or nil, zone (number) or nil, host (boolean: "h"), mark ("h" / "s" / "p" / "o", or "-" from an older
-- client or anything else); nil when the text is no heard.
function P.ReadHeard(text)
	if type(text) ~= "string" then return nil end
	local asker, id, zone, mark = text:match("^heard (.-)|([^|]*)|([^|]*)|([^|]*)$")
	if not asker then return nil end
	if not MARKS[mark] then mark = "-" end
	return asker, (id ~= "-" and id ~= "") and id or nil, tonumber(zone), mark == "h", mark
end

-- pref: a host's Preferred Play pair "<language>.<location>".
function P.Pref(key) return "pref " .. tostring(key) end
function P.ReadPref(text)
	if type(text) ~= "string" then return nil end
	return text:match("^pref (%d+%.%d+)$")
end

function P.IsSame(text) return text == P.SAME end

function P.Claim(asker) return "claim " .. tostring(asker) end
function P.ReadClaim(text)
	if type(text) ~= "string" then return nil end
	return text:match("^claim (.+)$")
end
