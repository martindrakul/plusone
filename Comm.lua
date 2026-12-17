-- Addon messages: splitting long payloads into chunks, pacing, waiting out boss
-- fights (when the server refuses addon messages) and putting chunks back together.

local _, ns = ...

local Comm = {}
ns.Comm = Comm

Comm.PREFIX = "PlusOne"

local CHUNK = 228          -- addon messages max out at 255 bytes, header included
local MAX_CHUNKS = 150
local PARTIAL_TTL = 90
local MAX_QUEUE = 2000

local Result = (Enum and Enum.SendAddonMessageResult) or {}
local R_SUCCESS = Result.Success or 0
local R_THROTTLE = Result.AddonMessageThrottle or 3
local R_CHANNEL_THROTTLE = Result.ChannelThrottle or 8
local R_LOCKDOWN = Result.AddOnMessageLockdown or 11
local R_OFFLINE = Result.TargetOffline or 12
local R_NOT_IN_GROUP = Result.NotInGroup or 5

local queue = {}
local buckets = {}
local pausedUntil = 0
local ticker
local partials = {}
local seq = math.random(0, 46000)

Comm.waitingForLockdown = false

function Comm.split(text, size)
	local chunks = {}
	local i, n = 1, #text
	if n == 0 then return { "" } end
	while i <= n do
		local j = math.min(i + size - 1, n)
		if j < n then
			while j > i do
				local b = text:byte(j + 1)
				if b and b >= 128 and b < 192 then j = j - 1 else break end
			end
		end
		chunks[#chunks + 1] = text:sub(i, j)
		i = j + 1
	end
	return chunks
end

local function inInstance()
	local inside = IsInInstance()
	return inside and true or false
end

-- Broadcasts share a bucket of 8 refilling at 1 per second, the same budget the server
-- gives each prefix. Whispers outside instances aren't throttled the same way.
local function takeToken(dist)
	local name, size, rate
	if dist == "WHISPER" and not inInstance() then
		name, size, rate = "w", 20, 10
	else
		name, size, rate = "b", 8, 1
	end
	local t = GetTime()
	local b = buckets[name]
	if not b then
		b = { tokens = size, last = t }
		buckets[name] = b
	end
	b.tokens = math.min(size, b.tokens + math.max(0, t - b.last) * rate)
	b.last = t
	if b.tokens >= 1 then
		b.tokens = b.tokens - 1
		return true
	end
	return false
end

local function rawSend(item)
	local ok, result = pcall(C_ChatInfo.SendAddonMessage, Comm.PREFIX, item.text, item.dist, item.target)
	if not ok then
		ns.debug("send error: %s", tostring(result))
		return "error"
	end
	if result == nil or result == true then return R_SUCCESS end
	return result
end

local function dropTarget(target)
	for i = #queue, 1, -1 do
		if queue[i].dist == "WHISPER" and queue[i].target == target then table.remove(queue, i) end
	end
end

local function dropDist(dist)
	for i = #queue, 1, -1 do
		if queue[i].dist == dist then table.remove(queue, i) end
	end
end

local function stopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end

local pump

local function startTicker()
	if not ticker then ticker = C_Timer.NewTicker(0.1, function() pump() end) end
end

pump = function()
	local t = GetTime()
	if t < pausedUntil then return end
	local sent = 0
	while queue[1] and sent < 10 do
		local item = queue[1]
		if (item.dist == "RAID" or item.dist == "PARTY") and not ns.inGroup() then
			dropDist(item.dist)
		elseif item.dist == "GUILD" and not (IsInGuild and IsInGuild()) then
			dropDist("GUILD")
		else
			if not takeToken(item.dist) then break end
			local result = rawSend(item)
			if result == R_SUCCESS then
				table.remove(queue, 1)
				sent = sent + 1
				if Comm.waitingForLockdown then
					Comm.waitingForLockdown = false
					ns.fire("PLUSONE_COMM_RESUMED")
				end
			elseif result == R_LOCKDOWN then
				-- Boss fights and battlegrounds: keep everything and try again later.
				if not Comm.waitingForLockdown then
					Comm.waitingForLockdown = true
					ns.fire("PLUSONE_COMM_LOCKDOWN")
				end
				pausedUntil = t + 5
				return
			elseif result == R_THROTTLE or result == R_CHANNEL_THROTTLE then
				pausedUntil = t + 2
				return
			elseif result == R_OFFLINE then
				dropTarget(item.target)
			elseif result == R_NOT_IN_GROUP then
				dropDist(item.dist)
			else
				table.remove(queue, 1)
				ns.debug("dropped a %s message (result %s)", item.dist, tostring(result))
			end
		end
	end
	if not queue[1] then stopTicker() end
end

-- kind: one character naming the message type. dist: GUILD, RAID or WHISPER.
function Comm.send(kind, payload, dist, target)
	if dist == "WHISPER" and not target then return false end
	local body = kind .. payload
	local chunks = Comm.split(body, CHUNK)
	if #chunks > MAX_CHUNKS then
		ns.debug("message too long (%d chunks), not sent", #chunks)
		return false
	end
	if #queue + #chunks > MAX_QUEUE then
		ns.debug("send queue full, message dropped")
		return false
	end
	seq = (seq + 1) % 46656
	local sid = ns.base36(seq)
	for i, c in ipairs(chunks) do
		queue[#queue + 1] = {
			dist = dist, target = target,
			text = ("%s:%d:%d:%s"):format(sid, i, #chunks, c),
		}
	end
	startTicker()
	pump()
	return true
end

function Comm.pending()
	return #queue
end

---------------------------------------------------------------------- receiving

local handler

function Comm.setHandler(fn)
	handler = fn
end

local function deliver(body, sender, dist)
	if not handler or body == "" then return end
	local ok, err = pcall(handler, body:sub(1, 1), body:sub(2), sender, dist)
	if not ok then ns.debug("error handling message from %s: %s", sender, tostring(err)) end
end

local function sweep(now)
	for k, p in pairs(partials) do
		if now - p.t > PARTIAL_TTL then partials[k] = nil end
	end
end

function Comm.receive(prefix, text, dist, sender)
	if prefix ~= Comm.PREFIX then return end
	if not ns.readable(text) or not ns.readable(sender) then return end
	local name = ns.displayName(sender)
	local key = name and name:lower()
	if not key or key == ns.myKey() then return end
	local sid, i, n, chunk = text:match("^([0-9a-z]+):(%d+):(%d+):(.*)$")
	i, n = tonumber(i), tonumber(n)
	if not sid or not i or not n or n < 1 or n > MAX_CHUNKS or i < 1 or i > n then return end
	if n == 1 then return deliver(chunk, name, dist) end
	local now = GetTime()
	sweep(now)
	local pk = key .. ":" .. dist .. ":" .. sid
	local p = partials[pk]
	if not p or p.n ~= n then
		p = { n = n, got = 0, parts = {}, t = now }
		partials[pk] = p
	end
	if not p.parts[i] then
		p.parts[i] = chunk
		p.got = p.got + 1
		p.t = now
	end
	if p.got == n then
		partials[pk] = nil
		deliver(table.concat(p.parts), name, dist)
	end
end

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
	C_ChatInfo.RegisterAddonMessagePrefix(Comm.PREFIX)
end

ns.on("CHAT_MSG_ADDON", Comm.receive)
