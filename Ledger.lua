-- The ledger: an append-only set of entries that every member keeps a copy of.
-- Counts, resets and guild settings are all worked out from the set, so it doesn't
-- matter in which order entries arrive or who passed them on.
--
-- Entry types
--   A  add:    player p gets delta d on kind k (M = main spec, O = off spec), item i.
--              With an item, d can be 0: the item was received without a +1. x holds
--              the day it was received when that isn't the day it was entered (items
--              added for past raids).
--   V  undo:   cancels entry x
--   R  reset:  kind k (M, O or * for both) back to zero for everyone
--   S  set:    player p's kind k is d from now on (nothing creates these yet; kept so a
--              later version can import counts from elsewhere)
--   C  config: guild settings in n (who counts as officer, roll ranges, ...)
--
-- A player's count is the latest of (reset, set) for that kind, plus every add made
-- after it.

local _, ns = ...

local Ledger = {}
ns.Ledger = Ledger

local WEEK = 604800
local MIN_TIME = 1700000000
local FIELDS = 11

local data        -- PlusOneDB.guilds[guild]
local stored      -- data.entries: id -> encoded string
local byId = {}   -- id -> decoded entry
local byWeek = {} -- week -> { id = true }
local weekInfo = {} -- week -> { n, h } (nil when it needs recounting)
local digest      -- { n, h } or nil

local derived     -- worked-out state, nil when it needs rebuilding

Ledger.DEFAULT_CONFIG = {
	rank = 1,          -- guild ranks 0..rank are officers
	trusted = {},      -- key -> display name
	msMin = 1, msMax = 100,
	osMin = 1, osMax = 99,
	quality = 2,       -- lowest item quality logged automatically from Gargul (2 = uncommon)
	wishlists = true,  -- TMB wishlists come first for main spec rolls
	quiet = false,     -- quiet raid chat: only roll calls and who won
	rankPrio = nil,    -- rank priority on rolls: rank index -> 1 raider, 2 trial, 3 alt (nil = off)
}

---------------------------------------------------------------------- encoding

local function clean(s, max)
	if s == nil then return "" end
	s = tostring(s):gsub("[%^\n\r|~%z]", " ")
	if max and #s > max then
		local cut = max
		while cut > 0 do
			local b = s:byte(cut + 1)
			if b and b >= 128 and b < 192 then cut = cut - 1 else break end
		end
		s = s:sub(1, cut)
	end
	return s
end
Ledger.clean = clean

function Ledger.encode(e)
	return table.concat({
		e.ty, e.id, ns.base36(e.t), clean(e.by, 48), clean(e.p, 48), e.k or "",
		e.d and tostring(e.d) or "", e.i and tostring(e.i) or "", clean(e.x, 64),
		clean(e.g, 40), clean(e.n, 160),
	}, "^")
end

local function field(v)
	if v == nil or v == "" then return nil end
	return v
end

function Ledger.validate(e)
	if type(e) ~= "table" then return false end
	if e.ty ~= "A" and e.ty ~= "V" and e.ty ~= "R" and e.ty ~= "S" and e.ty ~= "C" then return false end
	if type(e.id) ~= "string" or e.id == "" or #e.id > 64 or e.id:find("[%^%s|~]") then return false end
	if type(e.t) ~= "number" or e.t < MIN_TIME then return false end
	if not ns.key(e.by) then return false end
	if e.ty == "A" then
		if not ns.key(e.p) then return false end
		if e.k ~= "M" and e.k ~= "O" then return false end
		if type(e.d) ~= "number" or e.d ~= math.floor(e.d) or math.abs(e.d) > 100 then return false end
		if e.i ~= nil and (type(e.i) ~= "number" or e.i <= 0) then return false end
		if e.d == 0 and not e.i then return false end
		if e.x ~= nil then
			local at = type(e.x) == "string" and ns.unbase36(e.x)
			if not at or at < MIN_TIME or at > e.t + 86400 then return false end
		end
	elseif e.ty == "V" then
		if type(e.x) ~= "string" or e.x == "" or e.x == e.id then return false end
	elseif e.ty == "R" then
		if e.k ~= "M" and e.k ~= "O" and e.k ~= "*" then return false end
	elseif e.ty == "S" then
		if not ns.key(e.p) then return false end
		if e.k ~= "M" and e.k ~= "O" then return false end
		if type(e.d) ~= "number" or e.d ~= math.floor(e.d) or math.abs(e.d) > 1000 then return false end
	elseif e.ty == "C" then
		if type(e.n) ~= "string" or e.n == "" then return false end
	end
	return true
end

function Ledger.decode(s)
	if type(s) ~= "string" then return nil end
	local f = {}
	for part in (s .. "^"):gmatch("([^%^]*)%^") do f[#f + 1] = part end
	if #f ~= FIELDS then return nil end
	local e = {
		ty = f[1], id = f[2], t = ns.unbase36(f[3]), by = field(f[4]), p = field(f[5]),
		k = field(f[6]), d = tonumber(f[7]), i = tonumber(f[8]), x = field(f[9]),
		g = field(f[10]), n = field(f[11]),
	}
	if not Ledger.validate(e) then return nil end
	return e
end

---------------------------------------------------------------------- config strings

function Ledger.encodeConfig(cfg)
	local trusted = {}
	for _, name in pairs(cfg.trusted or {}) do trusted[#trusted + 1] = clean(name, 48):gsub("[,;=]", " ") end
	table.sort(trusted)
	local s = ("r=%d;tr=%s;ms=%d-%d;os=%d-%d;q=%d;wl=%d;qc=%d"):format(
		cfg.rank, table.concat(trusted, ","), cfg.msMin, cfg.msMax, cfg.osMin, cfg.osMax, cfg.quality,
		cfg.wishlists == false and 0 or 1, cfg.quiet and 1 or 0)
	-- One digit per guild rank, from the guild master down. Left out when off, so older
	-- versions read the same settings as before.
	if type(cfg.rankPrio) == "table" then
		local top = -1
		for i in pairs(cfg.rankPrio) do if i > top then top = i end end
		local digits = {}
		for i = 0, math.min(top, 9) do digits[#digits + 1] = tostring(cfg.rankPrio[i] or 3) end
		if #digits > 0 then s = s .. ";rp=" .. table.concat(digits) end
	end
	return s
end

local function copyDefaults()
	local d = Ledger.DEFAULT_CONFIG
	return {
		rank = d.rank, trusted = {}, msMin = d.msMin, msMax = d.msMax,
		osMin = d.osMin, osMax = d.osMax, quality = d.quality, wishlists = d.wishlists, quiet = d.quiet,
		rankPrio = nil,
	}
end

function Ledger.decodeConfig(s)
	local cfg = copyDefaults()
	if type(s) ~= "string" then return cfg end
	for k, v in s:gmatch("([%a]+)=([^;]*)") do
		if k == "r" then
			local n = tonumber(v)
			if n and n >= 0 and n <= 9 then cfg.rank = math.floor(n) end
		elseif k == "tr" then
			for name in v:gmatch("[^,]+") do
				local key = ns.key(name)
				if key then cfg.trusted[key] = ns.displayName(name) end
			end
		elseif k == "ms" or k == "os" then
			local lo, hi = v:match("^(%d+)%-(%d+)$")
			lo, hi = tonumber(lo), tonumber(hi)
			if lo and hi and lo >= 0 and hi > lo and hi <= 1000000 then
				if k == "ms" then cfg.msMin, cfg.msMax = lo, hi else cfg.osMin, cfg.osMax = lo, hi end
			end
		elseif k == "q" then
			local n = tonumber(v)
			if n and n >= 0 and n <= 7 then cfg.quality = math.floor(n) end
		elseif k == "wl" then
			cfg.wishlists = v ~= "0"
		elseif k == "qc" then
			cfg.quiet = v == "1"
		elseif k == "rp" then
			if v:match("^[123]+$") and #v <= 10 then
				cfg.rankPrio = {}
				for i = 1, #v do cfg.rankPrio[i - 1] = tonumber(v:sub(i, i)) end
			end
		end
	end
	return cfg
end

---------------------------------------------------------------------- storage

local function weekOf(t) return math.floor(t / WEEK) end
Ledger.weekOf = weekOf

local function index(e)
	byId[e.id] = e
	local w = weekOf(e.t)
	byWeek[w] = byWeek[w] or {}
	byWeek[w][e.id] = true
	weekInfo[w] = nil
	digest = nil
	derived = nil
end

function Ledger.attach(guildName)
	data = ns.guildData(guildName)
	stored = data and data.entries or nil
	byId, byWeek, weekInfo, digest, derived = {}, {}, {}, nil, nil
	if not stored then return end
	local bad = 0
	for id, s in pairs(stored) do
		local e = Ledger.decode(s)
		if e and e.id == id then index(e) else stored[id] = nil bad = bad + 1 end
	end
	if bad > 0 then ns.debug("dropped %d unreadable entries", bad) end
	ns.fire("PLUSONE_LEDGER_CHANGED")
end

function Ledger.detach()
	data, stored = nil, nil
	byId, byWeek, weekInfo, digest, derived = {}, {}, {}, nil, nil
	ns.fire("PLUSONE_LEDGER_CHANGED")
end

function Ledger.ready()
	return stored ~= nil
end

-- This guild's saved data (PlusOneDB.guilds[guild]), for things kept beside the ledger.
function Ledger.data()
	return data
end

function Ledger.get(id)
	return byId[id]
end

function Ledger.has(id)
	return byId[id] ~= nil
end

-- Store a validated entry. Returns true when it was new.
function Ledger.insert(e)
	if not stored or not Ledger.validate(e) then return false end
	if byId[e.id] then return false end
	stored[e.id] = Ledger.encode(e)
	index(e)
	if Ledger.onInsert then Ledger.onInsert(e) end
	return true
end

function Ledger.newId()
	return ns.base36(ns.now()) .. ns.randomId(5)
end

---------------------------------------------------------------------- digests

local function countWeek(w)
	local info = weekInfo[w]
	if info then return info end
	local ids = {}
	for id in pairs(byWeek[w] or {}) do ids[#ids + 1] = id end
	table.sort(ids)
	info = { n = #ids, h = ns.hash(table.concat(ids, "\n")) }
	weekInfo[w] = info
	return info
end

-- week -> { n = count, h = hash }, only weeks that have entries.
function Ledger.weeks()
	local out = {}
	for w, ids in pairs(byWeek) do
		if next(ids) then out[w] = countWeek(w) end
	end
	return out
end

function Ledger.digest()
	if digest then return digest.n, digest.h end
	local weeks = Ledger.weeks()
	local list, total = {}, 0
	for w, info in pairs(weeks) do
		-- The hash goes up to 2^32: %d would overflow the game's 32-bit format. %.0f
		-- writes the same digits, so the digest matches older versions where they worked.
		list[#list + 1] = ("%d:%d:%.0f"):format(w, info.n, info.h)
		total = total + info.n
	end
	table.sort(list)
	digest = { n = total, h = ns.hash(table.concat(list, ",")) }
	return digest.n, digest.h
end

-- Every stored entry, encoded, in a fixed order (for exporting).
function Ledger.allEncoded()
	local ids, out = {}, {}
	for id in pairs(stored or {}) do ids[#ids + 1] = id end
	table.sort(ids)
	for _, id in ipairs(ids) do out[#out + 1] = stored[id] end
	return out
end

function Ledger.encodedInWeek(w)
	local out = {}
	for id in pairs(byWeek[w] or {}) do
		if stored[id] then out[#out + 1] = stored[id] end
	end
	table.sort(out)
	return out
end

---------------------------------------------------------------------- derived state

local function later(a, b)
	if a.t ~= b.t then return a.t > b.t end
	return a.id > b.id
end

-- When the item in an entry was received: the raid day it was entered for, or when it was logged.
local function received(e)
	return (e.x and e.ty == "A" and ns.unbase36(e.x)) or e.t
end
Ledger.received = received

local function rebuild()
	local voidedBy = {}
	for _, e in pairs(byId) do
		if e.ty == "V" then
			local prev = voidedBy[e.x]
			if not prev or later(prev, e) then voidedBy[e.x] = e end
		end
	end

	local cfgEntry
	local resetM, resetO = 0, 0
	for id, e in pairs(byId) do
		if not voidedBy[id] then
			if e.ty == "C" then
				if not cfgEntry or later(e, cfgEntry) then cfgEntry = e end
			elseif e.ty == "R" then
				if (e.k == "M" or e.k == "*") and e.t > resetM then resetM = e.t end
				if (e.k == "O" or e.k == "*") and e.t > resetO then resetO = e.t end
			end
		end
	end

	-- Latest officer-note value per player and kind.
	local sets = {}
	for id, e in pairs(byId) do
		if e.ty == "S" and not voidedBy[id] then
			local key = ns.key(e.p)
			sets[key] = sets[key] or {}
			local prev = sets[key][e.k]
			if not prev or later(e, prev) then sets[key][e.k] = e end
		end
	end

	-- Where counting starts for a player and kind: the later of the last reset and
	-- the last officer-note value.
	local function anchor(key, kind)
		local reset = (kind == "M") and resetM or resetO
		local set = sets[key] and sets[key][kind]
		if set and set.t > reset then return set.t, set.d end
		return reset, 0
	end

	local standings = {}
	local function row(key, name, t)
		local r = standings[key]
		if not r then
			local msT, msBase = anchor(key, "M")
			local osT, osBase = anchor(key, "O")
			r = { key = key, name = name, ms = msBase, os = osBase, msFrom = msT, osFrom = osT, lastT = 0, nameT = 0 }
			standings[key] = r
		end
		if t >= r.nameT then r.name, r.nameT = name, t end
		return r
	end
	for key, kinds in pairs(sets) do
		for _, e in pairs(kinds) do row(key, e.p, e.t) end
	end
	for id, e in pairs(byId) do
		if e.ty == "A" and not voidedBy[id] then
			local key = ns.key(e.p)
			local r = row(key, e.p, e.t)
			local from = (e.k == "M") and r.msFrom or r.osFrom
			if e.t > from then
				if e.k == "M" then r.ms = r.ms + e.d else r.os = r.os + e.d end
			end
			local got = received(e)
			if e.i and e.d >= 0 and e.g ~= "de" and got >= r.lastT then
				r.lastT, r.lastItem, r.lastKind, r.lastPlus = got, e.i, e.k, e.d > 0
			end
		end
	end

	derived = {
		voidedBy = voidedBy,
		config = cfgEntry and Ledger.decodeConfig(cfgEntry.n) or copyDefaults(),
		configEntry = cfgEntry,
		resetM = resetM, resetO = resetO,
		standings = standings,
	}
end

local function state()
	if not derived then rebuild() end
	return derived
end

function Ledger.config()
	if not stored then return copyDefaults() end
	return state().config
end

function Ledger.configEntry()
	return stored and state().configEntry or nil
end

-- key -> { key, name, ms, os, lastItem, lastKind, lastPlus, lastT }
function Ledger.standings()
	if not stored then return {} end
	return state().standings
end

function Ledger.counts(key)
	local row = key and Ledger.standings()[key]
	if not row then return 0, 0 end
	return row.ms, row.os
end

function Ledger.voidedBy(id)
	return stored and state().voidedBy[id] or nil
end

function Ledger.isLive(id)
	return byId[id] ~= nil and not Ledger.voidedBy(id)
end

function Ledger.resetTimes()
	if not stored then return 0, 0 end
	local s = state()
	return s.resetM, s.resetO
end

-- Does this entry still count towards today's numbers? (Not when it was undone, or a
-- reset or an officer-note value came after it.)
function Ledger.counting(e)
	if e.ty ~= "A" or not Ledger.isLive(e.id) then return false end
	local r = Ledger.standings()[ns.key(e.p)]
	if not r then return false end
	return e.t > ((e.k == "M") and r.msFrom or r.osFrom)
end

-- Awards, changes and resets, newest first. Undo entries show up as a mark on the
-- entry they undid. filterKey limits it to one player (plus resets).
function Ledger.history(filterKey)
	local out = {}
	for _, e in pairs(byId) do
		if e.ty == "R" or ((e.ty == "A" or e.ty == "S") and (not filterKey or ns.key(e.p) == filterKey)) then
			out[#out + 1] = e
		end
	end
	table.sort(out, later)
	return out
end

-- Items received, newest first: live entries with an item, with or without a +1.
-- filterKey limits it to one player.
-- An item that went to the disenchanter (see Actions.disenchant).
function Ledger.isDisenchant(e)
	return type(e) == "table" and e.g == "de"
end

function Ledger.loot(filterKey)
	local out = {}
	for id, e in pairs(byId) do
		if e.ty == "A" and e.i and e.d >= 0 and (not filterKey or ns.key(e.p) == filterKey) and Ledger.isLive(id) then
			out[#out + 1] = e
		end
	end
	table.sort(out, function(a, b)
		local ra, rb = received(a), received(b)
		if ra ~= rb then return ra > rb end
		return later(a, b)
	end)
	return out
end

-- Live award entries for a player and item made in the last `seconds`.
function Ledger.recentAward(key, itemID, seconds)
	local since = ns.now() - (seconds or 600)
	for id, e in pairs(byId) do
		if e.ty == "A" and e.d >= 0 and e.t >= since and e.i == itemID and ns.key(e.p) == key and Ledger.isLive(id) then
			return e
		end
	end
	return nil
end

-- Entries that came from one Gargul award: the live ones, and whether any exist at all.
function Ledger.fromGargul(checksum)
	local live, any = {}, false
	for id, e in pairs(byId) do
		if e.ty == "A" and e.g == checksum then
			any = true
			if Ledger.isLive(id) then live[#live + 1] = e end
		end
	end
	return live, any
end

function Ledger.count()
	local n = 0
	for _ in pairs(byId) do n = n + 1 end
	return n
end
