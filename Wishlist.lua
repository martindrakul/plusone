-- Wishlists from TMB (ThatsMyBis). The loot master imports TMB into Gargul as usual;
-- PlusOne picks the wishlists up from there and shares them with the guild, so
-- everyone sees who is next in line for an item.
--
-- The rule: for a main spec roll, raiders with the item on their wishlist go first.
-- A higher place on their own list wins (their #1 beats someone's #3), then fewer MS
-- +1s, then the roll. An item counts as crossed off once the loot log shows they
-- received it. Only ranks from the chosen one up get wishlist priority (Raider and
-- above by default).
--
-- The whole list travels as one message ("L"), newest wins. "J" says which list you
-- have, "K" asks someone for theirs. Older PlusOne versions ignore these messages.

local _, ns = ...

local Wishlist = {}
ns.Wishlist = Wishlist

local MIN_TIME = 1700000000
local WISH = 2              -- Gargul: TMB entry types, 1 = officer prio, 2 = wishlist
local REQUEST_COOLDOWN = 20
local SERVE_COOLDOWN = 30

local current         -- { at, by, minRank, hash, body, items = { [itemID] = { { key, order } } }, entries, players }
local pendingSnap     -- one we couldn't check yet (guild roster not loaded)
local receivedIndex   -- key -> { [itemID] = true }, nil when the loot log changed
local requestedAt = 0
local served = {}     -- key -> GetTime() we last sent them the list
local replyTimer

---------------------------------------------------------------------- encoding

local function byOrder(a, b)
	if a.order ~= b.order then return a.order < b.order end
	return a.key < b.key
end

local function cleanKey(key)
	return type(key) == "string" and key ~= "" and not key:find("[,|=;~%.]") and key or nil
end

-- items: itemID -> { { key, order }, ... }
-- "name,name,...|<item36>=<name index36>.<order>,...;<item36>=..."
function Wishlist.encode(items)
	local keys, index = {}, {}
	local ids = {}
	for itemID, list in pairs(items) do
		ids[#ids + 1] = itemID
		for _, e in ipairs(list) do
			if not index[e.key] then
				index[e.key] = true
				keys[#keys + 1] = e.key
			end
		end
	end
	table.sort(keys)
	for i, k in ipairs(keys) do index[k] = i end
	table.sort(ids)
	local parts = {}
	for _, id in ipairs(ids) do
		local list = {}
		for _, e in ipairs(items[id]) do list[#list + 1] = e end
		table.sort(list, byOrder)
		local es = {}
		for _, e in ipairs(list) do es[#es + 1] = ns.base36(index[e.key]) .. "." .. e.order end
		parts[#parts + 1] = ns.base36(id) .. "=" .. table.concat(es, ",")
	end
	return table.concat(keys, ",") .. "|" .. table.concat(parts, ";")
end

function Wishlist.decode(body)
	if type(body) ~= "string" then return nil end
	local namesPart, itemsPart = body:match("^([^|]*)|(.*)$")
	if not namesPart then return nil end
	local keys = {}
	for k in namesPart:gmatch("[^,]+") do keys[#keys + 1] = k end
	local items, entries, players = {}, 0, {}
	for id36, list in itemsPart:gmatch("([0-9a-z]+)=([^;]*)") do
		local id = ns.unbase36(id36)
		if id and id > 0 then
			local out, seen = {}, {}
			for i36, o in list:gmatch("([0-9a-z]+)%.(%d+)") do
				local key = cleanKey(keys[ns.unbase36(i36) or 0])
				local order = tonumber(o)
				if key and order and order > 0 and not seen[key] then
					seen[key] = true
					out[#out + 1] = { key = key, order = order }
					players[key] = true
					entries = entries + 1
				end
			end
			if #out > 0 then
				table.sort(out, byOrder)
				items[id] = out
			end
		end
	end
	local n = 0
	for _ in pairs(players) do n = n + 1 end
	return items, entries, n
end

local function payload(s)
	return table.concat({ ns.base36(s.at), s.by, s.minRank and tostring(s.minRank) or "", s.hash, s.body }, "~")
end

local function parsePayload(rest)
	local at36, by, minRank, hash, body = rest:match("^([0-9a-z]+)~([^~]+)~(%d*)~([0-9a-z]+)~(.*)$")
	if not at36 then return nil end
	return { at = ns.unbase36(at36), by = by, minRank = tonumber(minRank), hash = hash, body = body }
end

local function stamp(s)
	if not s then return "0~0" end
	return ns.base36(s.at) .. "~" .. s.hash
end

-- Is a newer than b? The later one wins; the same second, the larger hash.
local function newer(a, b)
	if not a then return false end
	if not b then return true end
	if a.at ~= b.at then return a.at > b.at end
	return a.hash ~= b.hash and a.hash > b.hash
end

---------------------------------------------------------------------- storing

local function store()
	return ns.Ledger.data()
end

local function load(s)
	local items, entries, players = Wishlist.decode(s.body)
	if not items then return false end
	current = {
		at = s.at, by = s.by, minRank = s.minRank, hash = s.hash, body = s.body,
		items = items, entries = entries, players = players,
	}
	return true
end

local function valid(s)
	if not s or type(s.at) ~= "number" or s.at < MIN_TIME or s.at > ns.now() + 86400 then return false end
	if not cleanKey(s.by) or type(s.body) ~= "string" then return false end
	return ns.base36(ns.hash(s.body)) == s.hash
end

-- Keep a list if it's newer than ours and an officer shared it (or passes it on).
-- Returns true when it replaced ours.
function Wishlist.take(s, senderKey)
	if not valid(s) or not newer(s, current) then return false end
	if not (ns.isEditor(s.by) or ns.isEditor(senderKey)) then
		-- Until the roster has loaded nobody looks like an officer: try again then.
		if not ns.Guild.loaded then pendingSnap = { s = s, sender = senderKey } end
		return false
	end
	if not load(s) then return false end
	local d = store()
	if d then d.wishlist = { at = s.at, by = s.by, minRank = s.minRank, hash = s.hash, body = s.body } end
	pendingSnap = nil
	ns.fire("PLUSONE_WISHLIST")
	return true
end

---------------------------------------------------------------------- reading

-- The guild settings can turn wishlists off: then they count nowhere and show
-- nowhere, and nothing new is shared. The lists are kept for when they're back on.
function Wishlist.enabled()
	return ns.Ledger.config().wishlists ~= false
end

local OFF = "TMB wishlists are turned off in the guild settings."
Wishlist.OFF = OFF

function Wishlist.available()
	return current ~= nil and current.entries > 0
end

-- { at, by, minRank, items, entries, players } or nil
function Wishlist.info()
	if not current then return nil end
	local items = 0
	for _ in pairs(current.items) do items = items + 1 end
	return { at = current.at, by = current.by, minRank = current.minRank, items = items,
		entries = current.entries, players = current.players }
end

function Wishlist.minRank()
	return current and current.minRank
end

-- Can this player get wishlist priority? Guild members of the chosen rank or higher.
function Wishlist.eligible(key)
	if not current or not key or not ns.Guild.has(key) then return false end
	if current.minRank == nil then return true end
	local r = ns.Guild.rankOf(key)
	return r ~= nil and r <= current.minRank
end

function Wishlist.received(key, itemID)
	if not receivedIndex then
		receivedIndex = {}
		for _, e in ipairs(ns.Ledger.loot()) do
			local k = not ns.Ledger.isDisenchant(e) and ns.key(e.p)
			if k then
				receivedIndex[k] = receivedIndex[k] or {}
				receivedIndex[k][e.i] = true
			end
		end
	end
	return receivedIndex[key] ~= nil and receivedIndex[key][itemID] == true
end

-- Everyone with this item on their list. Those still in line come first, each with
-- .place (1 = next); then those who already received it or don't have the rank.
function Wishlist.line(itemID)
	local out = {}
	if not Wishlist.enabled() then return out end
	local list = current and itemID and current.items[itemID]
	if not list then return out end
	for _, e in ipairs(list) do
		local x = { key = e.key, order = e.order, itemID = itemID }
		x.received = Wishlist.received(e.key, itemID)
		x.eligible = Wishlist.eligible(e.key)
		x.ms = ns.Ledger.counts(e.key)
		x.inLine = x.eligible and not x.received
		out[#out + 1] = x
	end
	table.sort(out, function(a, b)
		if a.inLine ~= b.inLine then return a.inLine end
		if a.order ~= b.order then return a.order < b.order end
		if a.inLine and a.ms ~= b.ms then return a.ms < b.ms end
		return a.key < b.key
	end)
	local place = 0
	for _, x in ipairs(out) do
		if x.inLine then
			place = place + 1
			x.place = place
		end
	end
	return out
end

-- Their place on their own list, when it gives them priority for this item.
function Wishlist.order(key, itemID)
	if not Wishlist.enabled() then return nil end
	local list = current and itemID and current.items[itemID]
	if not list then return nil end
	for _, e in ipairs(list) do
		if e.key == key then
			if Wishlist.eligible(key) and not Wishlist.received(key, itemID) then return e.order end
			return nil
		end
	end
	return nil
end

-- Their place in line for an item (1 = next), or nil.
function Wishlist.place(key, itemID)
	for _, x in ipairs(Wishlist.line(itemID)) do
		if x.key == key then return x.place end
	end
	return nil
end

-- Every entry, one row per player and item: { itemID, key, order, place, received, eligible }.
function Wishlist.rows()
	local out = {}
	if not current then return out end
	for itemID in pairs(current.items) do
		for _, x in ipairs(Wishlist.line(itemID)) do out[#out + 1] = x end
	end
	return out
end

---------------------------------------------------------------------- sharing

local function send(kind, rest, dist, target)
	return ns.Sync.send(kind, rest, dist, target)
end

-- Share a new list with the guild (officers only).
local function publish(items, minRank)
	local body = Wishlist.encode(items)
	local at = ns.now()
	if current and at <= current.at then at = current.at + 1 end
	local s = { at = at, by = ns.myKey(), minRank = minRank, hash = ns.base36(ns.hash(body)), body = body }
	if not Wishlist.take(s, ns.myKey()) then return false end
	send("L", payload(s), "GUILD")
	return true
end

-- The guild rank called Raider, if there is one: the default for who gets priority.
function Wishlist.defaultMinRank()
	for index, name in pairs(ns.Guild.ranks or {}) do
		if type(name) == "string" and name:lower() == "raider" then return index end
	end
	return nil
end

-- The wishlists in Gargul's TMB data: itemID -> { { key, order } }. Officer prio
-- entries and off-spec wishes (marked "(OS)" by TMB) are left out.
function Wishlist.fromGargul()
	local tmb = ns.GargulBridge.tmb()
	if type(tmb) ~= "table" or type(tmb.Items) ~= "table" then return nil end
	local items, players, entries = {}, {}, 0
	for id, list in pairs(tmb.Items) do
		local itemID = tonumber(id)
		if itemID and itemID > 0 and type(list) == "table" then
			local best = {}
			for _, e in pairs(list) do
				if type(e) == "table" and type(e.character) == "string"
					and (e.type == nil or tonumber(e.type) == WISH)
					and not e.character:lower():find("(os)", 1, true) then
					local key = cleanKey(ns.key(e.character))
					local order = tonumber(e.prio)
					if key and order and order > 0 and (not best[key] or order < best[key]) then
						best[key] = math.floor(order)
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

-- Gargul has TMB data imported after the list PlusOne has now.
function Wishlist.gargulIsNewer()
	local tmb = ns.GargulBridge.tmb()
	local at = type(tmb) == "table" and type(tmb.MetaData) == "table" and tonumber(tmb.MetaData.importedAt)
	if not at or at <= 0 then return false end
	return not current or at > current.at
end

-- Share wishlists with the guild (officers): items = itemID -> { { key, order } }.
-- source names where they came from, for the messages. auto: stay quiet unless
-- something was shared. Returns true when the guild has these wishlists now.
function Wishlist.share(items, entries, players, source, auto)
	local function say(msg) if not auto then ns.print(msg) end end
	if not ns.Ledger.ready() then say("You need to be in a guild for this.") return false end
	if not Wishlist.enabled() then say(OFF) return false, OFF end
	if not ns.iAmEditor() then
		say("Only those who can change +1s can share wishlists.")
		return false
	end
	-- Someone else's raid can share their TMB data through Gargul: don't pass a
	-- list on to the guild unless it's mostly our own members.
	if ns.Guild.loaded then
		local total, ours = 0, 0
		for key in pairs(players) do
			total = total + 1
			if ns.Guild.members[key] then ours = ours + 1 end
		end
		if ours * 2 < total then
			ns.print(("Only %d of the %d players in the %s data are in your guild, so PlusOne didn't share it."):format(ours, total, source))
			return false
		end
	end
	local body = Wishlist.encode(items)
	local minRank
	if current then minRank = current.minRank else minRank = Wishlist.defaultMinRank() end
	if current and current.hash == ns.base36(ns.hash(body)) and current.minRank == minRank then
		say("The wishlists are already up to date.")
		return true
	end
	if not publish(items, minRank) then say("Couldn't share the wishlists.") return false end
	local n = 0
	for _ in pairs(players) do n = n + 1 end
	ns.print(("Shared %s wishlists with the guild: %d entries from %d players."):format(source, entries, n))
	return true
end

-- Share the wishlists from Gargul's TMB data with the guild. auto: after an import in
-- Gargul, so stay quiet unless something was shared.
function Wishlist.updateFromGargul(auto)
	local function say(msg) if not auto then ns.print(msg) end end
	if not ns.Ledger.ready() then say("You need to be in a guild for this.") return false end
	if not Wishlist.enabled() then say(OFF) return false end
	if not ns.iAmEditor() then
		say("Only those who can change +1s can share wishlists.")
		return false
	end
	if not ns.GargulBridge.available() then say("Gargul isn't loaded.") return false end
	local items, entries, players = Wishlist.fromGargul()
	if not items or entries == 0 then
		say("Gargul has no TMB wishlists. Import TMB in Gargul first (/gl tmb).")
		return false
	end
	return Wishlist.share(items, entries, players, "TMB", auto)
end

-- Which ranks get wishlist priority: minRank and higher (nil = every rank).
function Wishlist.setMinRank(minRank)
	if not current or not ns.iAmEditor() then return false end
	if current.minRank == minRank then return true end
	return publish(current.items, minRank)
end

-- Clear the wishlists for everyone (officers).
function Wishlist.clear()
	if not ns.iAmEditor() then
		ns.print("Only those who can change +1s can clear the wishlists.")
		return false
	end
	if not current then ns.print("There are no wishlists to clear.") return false end
	publish({}, current.minRank)
	ns.print("Cleared the wishlists for the whole guild.")
	return true
end

-- Tell the guild which list we have; anyone with a newer one answers.
function Wishlist.announce()
	send("J", stamp(current), "GUILD")
end

local function onStamp(rest, sender, skey, dist)
	local at36, hash = rest:match("^([0-9a-z]+)~([0-9a-z]+)$")
	if not at36 then return end
	local theirs = { at = ns.unbase36(at36) or 0, hash = hash }
	if theirs.at == 0 then theirs = nil end
	if newer(theirs, current) then
		if GetTime() - requestedAt >= REQUEST_COOLDOWN then
			requestedAt = GetTime()
			send("K", "", "WHISPER", sender)
		end
		return
	end
	if not newer(current, theirs) then
		-- Someone else has the same list as us and already said so.
		if replyTimer then ns.cancel(replyTimer) replyTimer = nil end
		return
	end
	-- Ours is newer. Say so on the guild channel after a moment, unless someone beats us.
	if dist ~= "GUILD" or replyTimer then return end
	replyTimer = ns.after(1 + math.random() * 5, function()
		replyTimer = nil
		Wishlist.announce()
	end)
end

local function onRequest(sender, skey)
	if not current then return end
	if served[skey] and GetTime() - served[skey] < SERVE_COOLDOWN then return end
	served[skey] = GetTime()
	send("L", payload(current), "WHISPER", sender)
end

local function onList(rest, skey)
	local s = parsePayload(rest)
	if s then Wishlist.take(s, skey) end
end

function Wishlist.onMessage(kind, rest, sender, skey, dist)
	if kind == "L" then
		onList(rest, skey)
	elseif kind == "J" then
		onStamp(rest, sender, skey, dist)
	elseif kind == "K" and dist == "WHISPER" then
		onRequest(sender, skey)
	end
end

---------------------------------------------------------------------- tooltips

local TOOLTIP_LINES = 5

function Wishlist.tooltipLines(tt, itemID)
	if not current or not itemID or not tt or not tt.AddLine then return end
	local inLine = {}
	for _, x in ipairs(Wishlist.line(itemID)) do
		if x.place then inLine[#inLine + 1] = x end
	end
	if #inLine == 0 then return end
	tt:AddLine(" ")
	tt:AddLine("PlusOne wishlist", 1, 0.82, 0)
	local me = ns.myKey()
	for i = 1, math.min(TOOLTIP_LINES, #inLine) do
		local x = inLine[i]
		local who = ns.UI.colorName(ns.UI.nameOf(x.key), x.key)
		if x.key == me then who = who .. " |cffffd100(you)|r" end
		tt:AddDoubleLine(("%d. %s"):format(i, who), ("#%d on their list"):format(x.order), 1, 1, 1, 0.6, 0.6, 0.6)
	end
	if #inLine > TOOLTIP_LINES then
		tt:AddLine(("and %d more"):format(#inLine - TOOLTIP_LINES), 0.6, 0.6, 0.6)
	end
end

local tooltipsHooked = false
local function hookTooltips()
	if tooltipsHooked then return end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		tooltipsHooked = true
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
			if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
			local id = data and tonumber(data.id)
			if id then Wishlist.tooltipLines(tt, id) end
		end)
	end
end

---------------------------------------------------------------------- events

ns.on("PLUSONE_GUILD_READY", function()
	current, pendingSnap, receivedIndex = nil, nil, nil
	local d = store()
	local s = d and d.wishlist
	if type(s) == "table" and valid(s) then load(s) end
	ns.fire("PLUSONE_WISHLIST")
	ns.after(15 + math.random() * 10, Wishlist.announce)
end)

ns.on("PLUSONE_GUILD_LEFT", function()
	current, pendingSnap, receivedIndex = nil, nil, nil
	ns.fire("PLUSONE_WISHLIST")
end)

ns.on("PLUSONE_LEDGER_CHANGED", function() receivedIndex = nil end)

ns.on("PLUSONE_ROSTER", function()
	if pendingSnap then
		local p = pendingSnap
		pendingSnap = nil
		Wishlist.take(p.s, p.sender)
	end
end)

ns.on("PLAYER_LOGIN", hookTooltips)
