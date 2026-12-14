-- The layer book (0.99.145; the user approved it 2026-11-16): the players who answered our swaps or moved us, kept
-- across reloads and logins so a Swap asks them first - LayerSwap's "book" without its names. Never a name on disk:
-- each player is kept as hash(salt .. lower(name-realm)), FNV-1a 64-bit in pure Lua, with a random salt made once per
-- account (SpookieUIDB.layerBook.salt), so the saved file names nobody and two accounts' books do not match.
-- A hash cannot be whispered, so the book only ORDERS the zone search's rows (Modules/Guide/Layer.lua WhoAnswered):
-- each row's name is hashed in memory and looked up.
-- An entry: { at = server time last seen, host = true when it last said it can invite, moved = times it moved us,
-- last = asks of ours it still goes last in (it answered busy or Host off: 0.99.410), pref = its Preferred Play pair
-- "<language>.<location>" and prefAt = when it told it (0.99.410) }.
-- At most MAX entries (the oldest go first), none older than KEEP_FOR.
-- Pure: no frames, no events. Off = free: nothing is made or saved until Layer runs and calls it.

local _, ns = ...

local B = {}
ns.LayerBook = B

B.MAX, B.KEEP_FOR = 500, 7 * 24 * 3600

local TWO32 = 4294967296
local PRIME_LO = 0x1b3 -- FNV-1a 64-bit prime 2^40 + 0x1b3: the 2^40 part is the high word times 2^8

-- a xor b for two bytes, by arithmetic (no bit library needed)
local function Xor8(a, b)
	local r, p = 0, 1
	for _ = 1, 8 do
		local x, y = a % 2, b % 2
		if x ~= y then r = r + p end
		a, b, p = (a - x) / 2, (b - y) / 2, p * 2
	end
	return r
end

-- FNV-1a 64-bit of a string, as 16 hex digits. The 64-bit state is two 32-bit halves held in doubles; every product
-- stays under 2^53, so each step is exact.
function B.Fnv64(text)
	local hi, lo = 0xcbf29ce4, 0x84222325
	for i = 1, #text do
		local low8 = lo % 256
		lo = lo - low8 + Xor8(low8, text:byte(i))
		local m = lo * PRIME_LO
		local carry = math.floor(m / TWO32)
		hi = (hi * PRIME_LO + lo * 256 + carry) % TWO32
		lo = m % TWO32
	end
	return ("%04x%04x%04x%04x"):format(math.floor(hi / 65536), hi % 65536, math.floor(lo / 65536), lo % 65536)
end

local function Store()
	if type(SpookieUIDB) ~= "table" then return nil end
	local book = SpookieUIDB.layerBook
	if type(book) ~= "table" then book = {} SpookieUIDB.layerBook = book end
	if type(book.salt) ~= "string" or #book.salt < 16 then
		local parts = {}
		for i = 1, 4 do parts[i] = ("%04x"):format(math.random(0, 65535)) end
		book.salt = table.concat(parts) .. ("%x"):format((GetServerTime() or 0) % 65536)
	end
	if type(book.entries) ~= "table" then book.entries = {} end
	return book
end

local function Realm(text)
	return (type(text) == "string" and text or ""):gsub("[%s%-']", ""):lower()
end
local function OwnRealm()
	local realm = ns.Plain(GetNormalizedRealmName and GetNormalizedRealmName(), "string")
	if not realm or realm == "" then realm = ns.RealmName() end
	return Realm(realm)
end

-- A player's key in the book: "First Surname-Realm" (or without the realm: ours), lowered, the realm without spaces.
function B.Key(name, book)
	if type(name) ~= "string" or name == "" then return nil end
	book = book or Store()
	if not book then return nil end
	local short, realm = name:match("^([^%-]+)%-(.+)$")
	short = short or name
	return B.Fnv64(book.salt .. short:lower() .. "-" .. ((realm and Realm(realm)) or OwnRealm()))
end

-- An entry still kept, or nil.
function B.Get(name)
	local book = Store()
	local key = book and B.Key(name, book)
	local e = key and book.entries[key]
	if type(e) ~= "table" or type(e.at) ~= "number" then return nil end
	if GetServerTime() - e.at > B.KEEP_FOR then book.entries[key] = nil return nil end
	return e
end

-- The order of a row: 1 a host that moved us, 2 a host, 3 another user who answered, nil a stranger.
function B.Rank(name)
	local e = B.Get(name)
	if not e then return nil end
	if e.host and (e.moved or 0) > 0 then return 1 end
	if e.host then return 2 end
	return 3
end

-- Whether this player goes last in this ask (it answered busy or Host off lately); each such ask counts one off.
function B.Later(name)
	local e = B.Get(name)
	local n = e and tonumber(e.last)
	if not (n and n > 0) then return false end
	e.last = n > 1 and n - 1 or nil
	return true
end

-- Whether this host told our own pair within PREF_FOR.
B.PREF_FOR = 7 * 24 * 3600
function B.SamePref(name, mine)
	if not mine then return false end
	local e = B.Get(name)
	return e ~= nil and e.pref == mine and type(e.prefAt) == "number" and GetServerTime() - e.prefAt <= B.PREF_FOR
end

-- Drops what is past KEEP_FOR, then the oldest over MAX.
function B.Prune()
	local book = Store()
	if not book then return end
	local now, list = GetServerTime(), {}
	for key, e in pairs(book.entries) do
		if type(e) ~= "table" or type(e.at) ~= "number" or now - e.at > B.KEEP_FOR then book.entries[key] = nil
		else list[#list + 1] = { key, e.at } end
	end
	if #list <= B.MAX then return end
	table.sort(list, function(a, b) return a[2] > b[2] end)
	for i = B.MAX + 1, #list do book.entries[list[i][1]] = nil end
end

-- Seen: a heard or same reply (host = what it said), or it moved us (moved = true, a host then).
local added = 0
function B.Note(name, o)
	local book = Store()
	local key = book and B.Key(name, book)
	if not key then return end
	o = o or {}
	local e = book.entries[key]
	if type(e) ~= "table" then e = {} book.entries[key] = e added = added + 1 end
	e.at = GetServerTime()
	if o.host ~= nil then e.host = o.host and true or nil end
	if o.moved then e.moved = (tonumber(e.moved) or 0) + 1 e.host = true end
	if o.last ~= nil then e.last = (tonumber(o.last) or 0) > 0 and tonumber(o.last) or nil end
	if o.pref then e.pref, e.prefAt = o.pref, e.at end
	if added >= 25 then added = 0 B.Prune() end
end

function B.Count()
	local book = type(SpookieUIDB) == "table" and SpookieUIDB.layerBook
	local n = 0
	for _ in pairs(type(book) == "table" and type(book.entries) == "table" and book.entries or {}) do n = n + 1 end
	return n
end
