-- Moving PlusOne data by hand, for an officer who won't be online when others are.
--
-- Export packs everything this PlusOne has (items, +1 changes, undos, resets, guild
-- settings) into one block of text. Import, on another officer's PlusOne, adds what
-- it doesn't have yet. Every entry travels exactly as stored, IDs included, so
-- importing twice, or syncing with the original owner later, never doubles anything.
-- The trust rule is the one syncing uses for the author: only changes made by
-- officers (and guild settings by those who may change them) are taken.
--
-- The text: a readable line, then "PLUSONE1:" and the data, compressed and written
-- with letters, digits and brackets only (LibDeflate). Line breaks and spaces in the
-- middle (a chat window or a file wrapping it) don't matter. Inside:
--   guild tag~exporter~time (base36)~entry count
--   one encoded entry per line

local _, ns = ...

local Transfer = {}
ns.Transfer = Transfer

local MARK = "PLUSONE1:"

local function deflate()
	return LibStub and LibStub("LibDeflate", true)
end

-- The export text and how many entries it holds, or nil and why not.
function Transfer.export()
	if not ns.Ledger.ready() or not ns.Sync.tag() then return nil, "Your guild hasn't loaded yet." end
	if not ns.iAmEditor() then return nil, "Only those who can change +1s can export PlusOne data." end
	local LD = deflate()
	if not LD then return nil, "PlusOne's compression library is missing. Reinstall PlusOne." end
	local lines = ns.Ledger.allEncoded()
	local head = table.concat({ ns.Sync.tag(), ns.myName() or "?", ns.base36(ns.now()), #lines }, "~")
	local packed = LD:EncodeForPrint(LD:CompressDeflate(head .. "\n" .. table.concat(lines, "\n"), { level = 9 }))
	local text = ("PlusOne data from %s, %s: %d change%s. Paste all of it into PlusOne's Data tab.\n%s%s"):format(
		ns.myName() or "?", date("%d %b %Y %H:%M", ns.now()), #lines, #lines == 1 and "" or "s", MARK, packed)
	return text, #lines
end

-- What an export text holds, without importing it: { tag, by, at, count, lines }, or
-- nil and why not.
function Transfer.read(text)
	if type(text) ~= "string" then return nil, "Paste a PlusOne data export first." end
	local start = text:find(MARK, 1, true)
	if not start then return nil, "That isn't a PlusOne data export. It starts with \"PlusOne data from\"." end
	local blob = text:sub(start + #MARK):gsub("[^%w%(%)]", "")
	local LD = deflate()
	if not LD then return nil, "PlusOne's compression library is missing. Reinstall PlusOne." end
	local raw = blob ~= "" and LD:DecodeForPrint(blob)
	local body = raw and LD:DecompressDeflate(raw)
	if not body then
		return nil, "That export is cut off or damaged. Copy all of it, from \"PlusOne data from\" to the very end."
	end
	local head, rest = body:match("^([^\n]*)\n?(.*)$")
	local tag, by, at, count = (head or ""):match("^([%w]+)~([^~]*)~([%w]*)~(%d+)$")
	if not tag then return nil, "That export is damaged." end
	local lines = {}
	for line in rest:gmatch("[^\n]+") do lines[#lines + 1] = line end
	return { tag = tag, by = by, at = tonumber(at, 36), count = tonumber(count), lines = lines }
end

-- Import an export text. Returns a summary { added, have, refused, bad, by, at }, or
-- nil and why not.
function Transfer.import(text)
	if not ns.Ledger.ready() or not ns.Sync.tag() then return nil, "Your guild hasn't loaded yet." end
	if not ns.iAmEditor() then return nil, "Only those who can change +1s can import PlusOne data." end
	local x, err = Transfer.read(text)
	if not x then return nil, err end
	if x.tag ~= ns.Sync.tag() then return nil, "That export is from another guild." end
	if x.count ~= #x.lines then
		return nil, "That export is cut off or damaged. Copy all of it, from \"PlusOne data from\" to the very end."
	end
	local r = { added = 0, have = 0, refused = 0, bad = 0, by = x.by, at = x.at }
	for _, line in ipairs(x.lines) do
		local e = ns.Ledger.decode(line)
		if not e then
			r.bad = r.bad + 1
		elseif ns.Ledger.has(e.id) then
			r.have = r.have + 1
		elseif ns.Sync.acceptable(e, nil) then   -- the author must be an officer, not just us
			if ns.Ledger.insert(e) then r.added = r.added + 1 else r.bad = r.bad + 1 end
		else
			r.refused = r.refused + 1
		end
	end
	if r.added > 0 then
		ns.fire("PLUSONE_LEDGER_CHANGED")
		-- Tell the guild: anyone missing these syncs them from us.
		ns.Sync.hello()
	end
	return r
end

-- A sentence for the import result.
function Transfer.describe(r)
	local from = r.by and r.by ~= "" and r.by or "the export"
	local when = r.at and date("%d %b %H:%M", r.at) or "?"
	local parts = {}
	if r.added > 0 then
		parts[#parts + 1] = ("Added %d change%s from %s's export (%s)."):format(r.added, r.added == 1 and "" or "s", from, when)
	else
		parts[#parts + 1] = ("Nothing new in %s's export (%s)."):format(from, when)
	end
	if r.have > 0 then parts[#parts + 1] = ("%d %s already here."):format(r.have, r.have == 1 and "was" or "were") end
	if r.refused > 0 then
		parts[#parts + 1] = r.refused == 1 and "1 wasn't made by an officer and was left out."
			or ("%d weren't made by an officer and were left out."):format(r.refused)
	end
	if r.bad > 0 then parts[#parts + 1] = ("%d couldn't be read."):format(r.bad) end
	return table.concat(parts, " ")
end
