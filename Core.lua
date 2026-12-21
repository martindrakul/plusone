-- PlusOne: shared helpers, saved data, a small event hub and timers.

local ADDON, ns = ...

ns.ADDON = ADDON
ns.HEX = "ff4fc3f7"
ns.PROTOCOL = 3   -- 3: item entries (d = 0) and received dates; older versions can't read them

do
	local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
	local v = getMeta and getMeta(ADDON, "Version")
	if not v or v == "" or v:find("@", 1, true) then v = "dev" end
	ns.VERSION = v
end

---------------------------------------------------------------------- values & names

-- Under Midnight-era rules some event arguments are "secret" and can't be read.
function ns.readable(v)
	return type(v) == "string" and not (issecretvalue and issecretvalue(v))
end

function ns.now()
	return GetServerTime()
end

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
ns.trim = trim

local function realmNames()
	local a = GetRealmName and GetRealmName() or nil
	local b = GetNormalizedRealmName and GetNormalizedRealmName() or nil
	return a, b
end

local function squash(s)
	return (s:gsub("[%s%-']", ""):lower())
end

local function isMyRealm(v)
	local a, b = realmNames()
	local sv = squash(v)
	return (a and sv == squash(a)) or (b and sv == squash(b)) or false
end

local function forever()
	return RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled() and true or false
end

-- The spelling we show and store: "Moorwyn Stormgaard".
-- Names can't contain spaces or hyphens themselves, so on Forever we see
-- "First Last", "First Last-Realm", "First-Last" and "First-Last-Realm".
function ns.displayName(name)
	if not ns.readable(name) then return nil end
	local s = trim(name):gsub("%s+", " ")
	if s == "" then return nil end
	if s:find(" ", 1, true) then
		s = trim(s:match("^([^%-]*)"))
	elseif s:find("-", 1, true) then
		local parts = {}
		for p in s:gmatch("[^%-]+") do parts[#parts + 1] = p end
		if #parts >= 3 then
			s = parts[1] .. " " .. parts[2]
		elseif #parts == 2 then
			if isMyRealm(parts[2]) or not forever() then s = parts[1] else s = parts[1] .. " " .. parts[2] end
		else
			s = parts[1] or ""
		end
	end
	return s ~= "" and s or nil
end

-- Lower-case lookup key: "moorwyn stormgaard".
function ns.key(name)
	local d = ns.displayName(name)
	return d and d:lower() or nil
end

-- Tidy a typed name: "moorwyn   stormgaard" -> "Moorwyn Stormgaard".
function ns.normalizeTyped(input)
	local d = ns.displayName(input)
	if not d then return nil end
	if not d:find(" ", 1, true) then d = d:gsub("%-", " ") end
	local parts = {}
	for word in d:gmatch("%S+") do
		parts[#parts + 1] = word:sub(1, 1):upper() .. word:sub(2):lower()
	end
	return table.concat(parts, " ")
end

local function surnameSeparator()
	local consts = Constants and Constants.CharacterNameSeparatorConsts
	return consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " "
end

-- Forever: UnitName returns first name and surname.
function ns.unitName(unit)
	local first, second = UnitName(unit)
	if not ns.readable(first) or first == "" then return nil end
	if ns.readable(second) and second ~= "" then
		local r1, r2 = realmNames()
		if second ~= r1 and second ~= r2 then
			return first .. surnameSeparator() .. second
		end
	end
	return first
end

function ns.myName()
	return ns.unitName("player")
end

function ns.myKey()
	return ns.key(ns.myName())
end

function ns.classHex(classFile)
	if classFile and classFile ~= "" then
		local c = C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
		if c and c.GenerateHexColor then return c:GenerateHexColor() end
		local rc = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
		if rc and rc.colorStr then return rc.colorStr end
	end
	return "ffd8d8d8"
end

function ns.lockdown()
	if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
		return C_ChatInfo.InChatMessagingLockdown() and true or false
	end
	return false
end

function ns.inRaid()
	return IsInRaid and IsInRaid() and true or false
end

function ns.inGroup()
	return IsInGroup and IsInGroup() and true or false
end

---------------------------------------------------------------------- ids & hashing

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

function ns.base36(n)
	n = math.floor(n or 0)
	if n <= 0 then return "0" end
	local s = ""
	while n > 0 do
		local d = n % 36
		s = DIGITS:sub(d + 1, d + 1) .. s
		n = math.floor(n / 36)
	end
	return s
end

function ns.unbase36(s)
	if type(s) ~= "string" or s == "" or s:find("[^0-9a-z]") then return nil end
	return tonumber(s, 36)
end

function ns.randomId(len)
	local t = {}
	for i = 1, len do
		local d = math.random(1, 36)
		t[i] = DIGITS:sub(d, d)
	end
	return table.concat(t)
end

-- 32-bit djb2. Plain arithmetic so it gives the same answer everywhere.
function ns.hash(s)
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + s:byte(i)) % 4294967296
	end
	return h
end

---------------------------------------------------------------------- output

function ns.print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(("|c%sPlusOne|r: %s"):format(ns.HEX, msg))
end

function ns.debug(fmt, ...)
	if ns.db and ns.db.settings and ns.db.settings.debug then
		ns.print("|cff888888" .. fmt:format(...) .. "|r")
	end
end

function ns.kindLabel(k)
	if k == "M" then return "MS" end
	if k == "O" then return "OS" end
	return "MS and OS"
end

function ns.itemLink(itemID)
	if not itemID then return nil end
	local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local _, link = getInfo(itemID)
	return link
end

---------------------------------------------------------------------- events

local frame = CreateFrame("Frame")
local handlers = {}

-- Internal events start with PLUSONE_ and never reach the game.
function ns.on(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		if not event:find("^PLUSONE_") then frame:RegisterEvent(event) end
	end
	table.insert(handlers[event], fn)
end

function ns.fire(event, ...)
	local list = handlers[event]
	if not list then return end
	for _, fn in ipairs(list) do
		local ok, err = pcall(fn, ...)
		if not ok then ns.debug("error in %s: %s", event, tostring(err)) end
	end
end

frame:SetScript("OnEvent", function(_, event, ...) ns.fire(event, ...) end)

function ns.after(seconds, fn)
	local handle = { cancelled = false }
	C_Timer.After(seconds, function()
		if not handle.cancelled then fn() end
	end)
	return handle
end

function ns.cancel(handle)
	if handle then handle.cancelled = true end
end

function ns.every(seconds, fn)
	return C_Timer.NewTicker(seconds, fn)
end

---------------------------------------------------------------------- saved data

local SETTINGS_DEFAULTS = {
	autoGargul = true,       -- log +1s from Gargul awards you make
	gargulPlusOnes = true,   -- put PlusOne's numbers into Gargul's +1 column
	announce = true,         -- post +1 changes in raid chat
	rollWindow = "officers", -- "officers", "everyone" or "never"
	rollButtons = "auto",    -- MS/OS/Pass popup: "auto" (not with Gargul or LootReserve), "always", "never"
	skipUnusable = true,     -- no roll window for items we can't use (passes for us in a loot session)
	rollSeconds = 30,        -- loot sessions: how long a roll runs
	debug = false,
}

function ns.initDB()
	PlusOneDB = type(PlusOneDB) == "table" and PlusOneDB or {}
	local db = PlusOneDB
	db.guilds = type(db.guilds) == "table" and db.guilds or {}
	db.settings = type(db.settings) == "table" and db.settings or {}
	-- Rolls ran 20 seconds before 3.4. Keep a time someone picked, move the old default.
	if db.settings.rollSeconds == 20 and not db.settings.rollSecondsPicked then db.settings.rollSeconds = nil end
	for k, v in pairs(SETTINGS_DEFAULTS) do
		if db.settings[k] == nil then db.settings[k] = v end
	end
	db.ui = type(db.ui) == "table" and db.ui or {}
	ns.db = db
	return db
end

-- Data for one guild, shared by all characters on the account that are in it.
function ns.guildData(guildName)
	if not ns.db or not guildName then return nil end
	local g = ns.db.guilds[guildName]
	if type(g) ~= "table" then
		g = {}
		ns.db.guilds[guildName] = g
	end
	g.entries = type(g.entries) == "table" and g.entries or {}
	return g
end

ns.on("ADDON_LOADED", function(name)
	if name ~= ADDON then return end
	ns.initDB()
	ns.fire("PLUSONE_LOADED")
end)
