-- Importing TMB (ThatsMyBis) straight into PlusOne, no Gargul needed: paste the text
-- from TMB's Gargul export (the same text Gargul takes) and PlusOne shares the
-- wishlists with the guild. TMB sends it zlib-compressed and base64-encoded JSON;
-- older exports are the plain JSON.

local _, ns = ...

local TMB = {}
ns.TMB = TMB

local WISH = 2   -- TMB entry types: 1 = officer prio, 2 = wishlist

---------------------------------------------------------------------- base64

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64 = {}
for i = 1, 64 do b64[B64:sub(i, i)] = i - 1 end
b64["-"], b64["_"] = 62, 63   -- the URL-safe alphabet too

function TMB.unbase64(s)
	s = s:gsub("%s", "")
	local out, bits, n = {}, 0, 0
	for i = 1, #s do
		local c = s:sub(i, i)
		if c == "=" then break end
		local v = b64[c]
		if not v then return nil end
		bits = bits * 64 + v
		n = n + 6
		if n >= 8 then
			n = n - 8
			local p = 2 ^ n
			out[#out + 1] = string.char(math.floor(bits / p) % 256)
			bits = bits % p
		end
	end
	return table.concat(out)
end

---------------------------------------------------------------------- JSON

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function utf8(cp)
	if cp < 0x80 then return string.char(cp) end
	if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40) end
	if cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
		0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

function TMB.json(s)
	local pos = 1
	local value

	local function fail(what) error(("JSON: %s at %d"):format(what, pos), 0) end
	local function skip() pos = s:find("[^ \t\r\n]", pos) or (#s + 1) end

	local function str()
		pos = pos + 1
		local out = {}
		while true do
			local j = s:find('["\\]', pos)
			if not j then fail("unfinished text") end
			out[#out + 1] = s:sub(pos, j - 1)
			pos = j
			if s:sub(j, j) == '"' then
				pos = j + 1
				return table.concat(out)
			end
			local e = s:sub(j + 1, j + 1)
			if e == "u" then
				local cp = tonumber(s:sub(j + 2, j + 5), 16)
				if not cp then fail("bad \\u") end
				pos = j + 6
				if cp >= 0xD800 and cp <= 0xDBFF and s:sub(pos, pos + 1) == "\\u" then
					local low = tonumber(s:sub(pos + 2, pos + 5), 16)
					if low and low >= 0xDC00 and low <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
						pos = pos + 6
					end
				end
				out[#out + 1] = utf8(cp)
			elseif ESCAPES[e] then
				out[#out + 1] = ESCAPES[e]
				pos = j + 2
			else
				fail("bad escape")
			end
		end
	end

	function value()
		skip()
		local c = s:sub(pos, pos)
		if c == "{" then
			pos = pos + 1
			local t = {}
			skip()
			if s:sub(pos, pos) == "}" then pos = pos + 1 return t end
			while true do
				skip()
				if s:sub(pos, pos) ~= '"' then fail("expected a name") end
				local k = str()
				skip()
				if s:sub(pos, pos) ~= ":" then fail("expected :") end
				pos = pos + 1
				t[k] = value()
				skip()
				local d = s:sub(pos, pos)
				pos = pos + 1
				if d == "}" then return t end
				if d ~= "," then fail("expected , or }") end
			end
		elseif c == "[" then
			pos = pos + 1
			local t = {}
			skip()
			if s:sub(pos, pos) == "]" then pos = pos + 1 return t end
			while true do
				t[#t + 1] = value()
				skip()
				local d = s:sub(pos, pos)
				pos = pos + 1
				if d == "]" then return t end
				if d ~= "," then fail("expected , or ]") end
			end
		elseif c == '"' then
			return str()
		elseif s:sub(pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif s:sub(pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif s:sub(pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		else
			local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
			if not num or num == "" then fail("unexpected " .. (c ~= "" and c or "end")) end
			pos = pos + #num
			return tonumber(num)
		end
	end

	local ok, result = pcall(value)
	if not ok then return nil, result end
	return result
end

---------------------------------------------------------------------- TMB's export

local function inflate(data)
	local LibDeflate = LibStub and LibStub("LibDeflate", true)
	if not LibDeflate then return nil end
	local ok, out = pcall(function() return LibDeflate:DecompressZlib(data) end)
	return ok and out or nil
end

-- The export as a table, whichever form it came in.
function TMB.decode(text)
	if type(text) ~= "string" then return nil, "Nothing to import." end
	text = ns.trim(text)
	if text == "" then return nil, "Nothing to import." end
	local json = text
	if text:sub(1, 1) ~= "{" then
		local raw = TMB.unbase64(text)
		json = raw and inflate(raw)
		if not json then
			return nil, "That isn't a TMB export. Copy the text from TMB's Gargul export as it is."
		end
	end
	local data, err = TMB.json(json)
	if type(data) ~= "table" then return nil, "The TMB export couldn't be read (" .. tostring(err) .. ")." end
	if type(data.wishlists) ~= "table" then return nil, "The TMB export has no wishlists." end
	return data
end

-- itemID -> { { key, order } } from the export's wishlists. Officer prio entries and
-- off-spec wishes (marked "(OS)") are left out. Entries are "name|order|type|group";
-- older exports have more parts, with the order third and the type fifth.
function TMB.wishlists(data)
	local items, players, entries = {}, {}, 0
	local nameAt, orderAt, typeAt
	for id, list in pairs(data.wishlists) do
		local itemID = tonumber(id)
		if itemID and itemID > 0 and type(list) == "table" then
			local best = {}
			for _, line in pairs(list) do
				if type(line) == "string" then
					local parts = {}
					for p in (line .. "|"):gmatch("([^|]*)|") do parts[#parts + 1] = p end
					if not nameAt then
						if #parts > 4 then nameAt, orderAt, typeAt = 1, 3, 5 else nameAt, orderAt, typeAt = 1, 2, 3 end
					end
					local name, order, kind = parts[nameAt], tonumber(parts[orderAt]), tonumber(parts[typeAt])
					if name and name ~= "" and order and order > 0 and (kind == nil or kind == WISH)
						and not name:lower():find("(os)", 1, true) then
						local key = ns.key(name)
						if key and not key:find("[,|=;~%.]") and (not best[key] or order < best[key]) then
							best[key] = math.floor(order)
						end
					end
				end
			end
			for key, order in pairs(best) do
				items[itemID] = items[itemID] or {}
				table.insert(items[itemID], { key = key, order = order })
				players[key] = true
				entries = entries + 1
			end
		end
	end
	return items, entries, players
end

-- Officers: read the pasted export and share its wishlists with the guild.
function TMB.import(text)
	local data, err = TMB.decode(text)
	if not data then ns.print(err) return false, err end
	local items, entries, players = TMB.wishlists(data)
	if entries == 0 then
		local msg = "The TMB export has no wishlist entries."
		ns.print(msg)
		return false, msg
	end
	return ns.Wishlist.share(items, entries, players, "TMB")
end
