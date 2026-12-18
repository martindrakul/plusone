-- Offline simulation of a guild of WoW Forever clients running PlusOne, talking
-- through a fake server that routes GUILD, RAID and WHISPER addon messages.
-- Run: lua5.1 tests/sim.lua .

local ADDON_DIR = arg[1] or "."
local FILES = { "Core.lua", "Guild.lua", "Ledger.lua", "Comm.lua", "Sync.lua", "Raid.lua", "Rolls.lua", "Gargul.lua",
	"UI.lua", "AddItem.lua", "RollWindow.lua", "RollPopup.lua", "Commands.lua" }

---------------------------------------------------------------- clock & timers
local clock = 1000
local serverOffset = 0   -- lets entries spread over weeks without simulating every second
local timers = {}
local function schedule(at, fn, interval)
	local t = { at = at, fn = fn, interval = interval }
	timers[#timers + 1] = t
	return t
end
local function advance(dt)
	local target = clock + dt
	while true do
		local nextT, idx
		for i, t in ipairs(timers) do
			if not t.cancelled and t.at <= target and (not nextT or t.at < nextT) then nextT, idx = t.at, i end
		end
		if not idx then break end
		local t = timers[idx]
		clock = t.at
		if t.interval then t.at = t.at + t.interval else table.remove(timers, idx) end
		t.fn(t.handle)
	end
	clock = target
	for i = #timers, 1, -1 do if timers[i].cancelled then table.remove(timers, i) end end
end

local function strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

---------------------------------------------------------------- world
local GUILD = "Our RL Needs Therapy"
local RANKS = { "Guild Master", "Officer", "Raider", "Member", "Social" }
local roster = {}            -- key -> { first, last, rank, class, online }
local clients = {}           -- key -> client
local groups = {}            -- group id -> { keys in order }
local server = { sent = 0, bytes = 0, maxLen = 0, byKind = {} }

local guidSeq = 0
local function addMember(first, last, rank, class)
	guidSeq = guidSeq + 1
	roster[(first .. " " .. last):lower()] = { first = first, last = last, rank = rank, class = class, online = false,
		note = "", guid = ("Player-1-%08d"):format(guidSeq) }
end
server.noteWrites = 0

local function deliver(c, event, ...)
	local args = { ... }
	schedule(clock + 0.05, function() if c.online then c.fire(event, unpack(args)) end end)
end

function server.send(from, prefix, text, dist, target)
	assert(#text <= 255, "addon message too long: " .. #text)
	assert(#prefix <= 16, "prefix too long")
	if from.lockdown then return 11 end
	if server.addonDown then return 0 end -- accepted, never delivered
	if server.guildDown and dist == "GUILD" then return 0 end
	server.sent = server.sent + 1
	server.bytes = server.bytes + #text
	if #text > server.maxLen then server.maxLen = #text end
	local kind = text:match("^[0-9a-z]+:1:%d+:(.)")
	if kind then server.byKind[kind] = (server.byKind[kind] or 0) + 1 end
	local sender = from.realmSuffix and (from.name .. "-" .. from.realmSuffix) or from.name
	local function to(c)
		if c.online and c.prefixes[prefix] then
			deliver(c, "CHAT_MSG_ADDON", prefix, text, dist, sender)
		end
	end
	if dist == "GUILD" then
		if not from.guild then return 10 end
		for _, c in pairs(clients) do if c.guild == from.guild then to(c) end end
	elseif dist == "RAID" or dist == "PARTY" then
		local g = from.group and groups[from.group]
		if not g then return 5 end
		for _, k in ipairs(g) do if clients[k] then to(clients[k]) end end
	elseif dist == "WHISPER" then
		local c = clients[(target or ""):lower()]
		if not c or not c.online then return 12 end
		to(c)
	else
		error("unexpected distribution " .. tostring(dist))
	end
	return 0
end

---------------------------------------------------------------- frame stubs
local function newObject(client, kind)
	local o = { _scripts = {}, _shown = true, _text = "", _focus = false, _kind = kind }
	setmetatable(o, { __index = function(t, k)
		if type(k) == "string" and k:match("^%u") then return function() end end
		return nil
	end })
	function o:SetScript(name, fn) self._scripts[name] = fn end
	function o:GetScript(name) return self._scripts[name] end
	function o:HookScript(name, fn) self._scripts[name] = fn end
	function o:GetName() return self._name end
	function o:CreateTexture() return newObject(client, "Texture") end
	function o:CreateFontString() return newObject(client, "FontString") end
	function o:Show() self._shown = true if self._scripts.OnShow then self._scripts.OnShow(self) end end
	function o:Hide() self._shown = false end
	function o:SetShown(v) if v then self:Show() else self:Hide() end end
	function o:IsShown() return self._shown end
	function o:SetText(text) self._text = text end
	function o:GetText() return self._text end
	function o:HasFocus() return self._focus end
	function o:SetFocus() self._focus = true end
	function o:ClearFocus() self._focus = false end
	function o:SetEnabled(v) self._enabled = v and true or false end
	function o:IsEnabled() return self._enabled ~= false end
	function o:SetChecked(v) self._checked = v end
	function o:GetChecked() return self._checked end
	function o:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
	function o:GetMinMaxValues() return 0, 0 end
	function o:GetFrameLevel() return 1 end
	function o:GetParent() return self._parent end
	function o:Click(button) if self._scripts.OnClick then self._scripts.OnClick(self, button or "LeftButton") end end
	function o:AddMessage(text) client.printed[#client.printed + 1] = text end
	function o:RegisterEvent(event)
		client.registered[event] = client.registered[event] or {}
		table.insert(client.registered[event], self)
	end
	return o
end

-- A Blizzard menu description (dropdowns and context menus). Remembers what was added
-- so tests can look for an entry and pick it.
local function fakeMenu()
	local d = { items = {} }
	local function add(kind, text, a, b, data)
		local child = fakeMenu()
		child.kind, child.text, child.a, child.b, child.data = kind, text, a, b, data
		d.items[#d.items + 1] = child
		if kind == "radio" and type(a) == "function" then child.selected = a(data) end
		return child
	end
	function d:CreateButton(text, fn, data) return add("button", text, fn, nil, data) end
	function d:CreateRadio(text, isSel, setSel, data) return add("radio", text, isSel, setSel, data) end
	function d:CreateCheckbox(text, isSel, setSel, data) return add("checkbox", text, isSel, setSel, data) end
	function d:CreateTitle(text) return add("title", text) end
	function d:CreateDivider() return add("divider") end
	function d:SetScrollMode() end
	function d:SetEnabled(v) self.enabled = v end
	-- Find an entry whose text contains `text` (searching submenus too).
	function d:find(text)
		for _, item in ipairs(self.items) do
			if item.text and item.text:find(text, 1, true) then return item end
			local inner = item:find(text)
			if inner then return inner end
		end
		return nil
	end
	-- Pick an entry the way a click would.
	function d:pick(text)
		local item = self:find(text)
		assert(item, "no menu entry " .. text)
		assert(item.enabled ~= false, "menu entry is disabled: " .. text)
		if item.kind == "button" then item.a(item.data) else item.b(item.data) end
		return item
	end
	return d
end

-- The parts of Blizzard's templates PlusOne uses.
local function applyTemplate(c, o, template, parent)
	local function child(kind) local x = newObject(c, kind) x._parent = o return x end
	if template:find("ButtonFrameTemplate", 1, true) then
		o.Inset = child("Frame")
		o.PortraitContainer = { portrait = child("Texture") }
		o.TitleContainer = { TitleText = child("FontString") }
		o.CloseButton = child("Button")
		function o:SetTitle(t) self._title = t end
		function o:GetTitleText() return self.TitleContainer.TitleText end
		function o:SetPortraitToAsset(t) self._portrait = t end
	elseif template == "PanelTabButtonTemplate" then
		local tabs = rawget(parent, "Tabs") or {}
		rawset(parent, "Tabs", tabs)
		tabs[#tabs + 1] = o
		o.Text = child("FontString")
	elseif template == "WowScrollBoxList" then
		o._frames = {}
		function o:SetDataProvider(dp)
			self._dp, self._count = dp, 0
			for _, data in dp:Enumerate() do
				if self._count >= 40 then break end
				self._count = self._count + 1
				local row = self._frames[self._count] or newObject(c, "Button")
				row._parent = self
				self._frames[self._count] = row
				row._data = data
				self._view.init(row, data)
			end
		end
		function o:ForEachFrame(fn)
			for i = 1, self._count or 0 do fn(self._frames[i], self._frames[i]._data) end
		end
		function o:rows() return self._frames, self._count or 0 end
	elseif template == "WowStyle1DropdownTemplate" then
		function o:SetupMenu(gen) self._gen = gen self:GenerateMenu() end
		function o:GenerateMenu() if self._gen then self._root = fakeMenu() self._gen(self, self._root) end end
		function o:SetDefaultText(t) self._default = t end
	elseif template == "UICheckButtonTemplate" then
		o.Text = child("FontString")
	elseif template == "UIRadioButtonTemplate" then
		o.text = child("FontString")
	elseif template == "ScrollingEditBoxTemplate" then
		local box = child("EditBox")
		function o:GetEditBox() return box end
		function o:GetScrollBox() return child("Frame") end
		function o:SetText(t) box:SetText(t) end
		function o:GetText() return box:GetText() end
	end
end

---------------------------------------------------------------- client factory
local function newClient(first, last, opts)
	opts = opts or {}
	local key = (first .. " " .. last):lower()
	local member = roster[key]
	local c = {
		name = first .. " " .. last, key = key, online = true, lockdown = false, instance = false,
		guild = member and GUILD or opts.guild, prefixes = {}, registered = {}, printed = {}, chat = {},
		raidChat = {}, frames = {}, realmSuffix = opts.realmSuffix,
	}
	clients[key] = c
	c.group = opts.group
	if member then member.online = true end
	local class = (member and member.class) or opts.class or "WARRIOR"
	local function myRank() return member and roster[key] and roster[key].rank or 9 end

	local env = setmetatable({}, { __index = _G })
	c.env = env
	env._G = env
	env.strtrim, env.wipe, env.tinsert = strtrim, function(t) for k in pairs(t) do t[k] = nil end return t end, table.insert
	env.date = function(fmt, t) return os.date("!" .. fmt, t) end
	env.GetTime = function() return clock end
	env.GetServerTime = function() return 1800000000 + math.floor(clock + serverOffset) end
	env.GetRealmName = function() return "Normal" end
	env.GetNormalizedRealmName = function() return "Normal" end
	env.RegionalUniqueNamesEnabled = function() return true end
	env.UnitName = function(unit)
		if unit == "player" then return first, last end
		local i = unit:match("^raid(%d+)$") or unit:match("^party(%d+)$")
		local g = c.group and groups[c.group]
		if i and g then
			local k = g[tonumber(i)]
			if unit:match("^party") then
				local others = {}
				for _, gk in ipairs(g) do if gk ~= c.key then others[#others + 1] = gk end end
				k = others[tonumber(i)]
			end
			local m = k and (roster[k] or (clients[k] and clients[k].stranger))
			if m then return m.first, m.last end
		end
		return nil
	end
	env.UnitClass = function(unit)
		local f, l = env.UnitName(unit)
		local m = f and (roster[(f .. " " .. l):lower()] or (clients[(f .. " " .. l):lower()] or {}).stranger)
		local cls = m and m.class or class
		return cls, cls
	end
	env.UnitExists = function(unit) return env.UnitName(unit) ~= nil end
	env.UnitIsGroupLeader = function(unit)
		local g = c.group and groups[c.group]
		local f, l = env.UnitName(unit)
		if not g or not f then return false end
		return (f .. " " .. l):lower() == (g.leader or g[1])
	end
	env.Enum = { LootMethod = { Freeforall = 0, Masterlooter = 2, Group = 3, Personal = 5 } }
	env.C_PartyInfo = {
		GetLootMethod = function()
			local g = c.group and groups[c.group]
			if not g or not g.ml then return 3 end
			for i, k in ipairs(g) do
				if k == g.ml then
					if g.raid then return 2, nil, i end
					return 2, (k == c.key) and 0 or i, nil
				end
			end
			return 3
		end,
	}
	env.UnitIsUnit = function(a, b)
		local f1, l1 = env.UnitName(a)
		local f2, l2 = env.UnitName(b)
		return f1 ~= nil and f1 == f2 and l1 == l2
	end
	env.IsInRaid = function() return c.group ~= nil and groups[c.group].raid end
	env.IsInGroup = function() return c.group ~= nil end
	env.GetNumGroupMembers = function() return c.group and #groups[c.group] or 0 end
	env.IsInInstance = function() return c.instance, c.instance and "raid" or "none" end
	env.IsInGuild = function() return c.guild ~= nil end
	env.GetGuildInfo = function() return c.guild end
	env.C_GuildInfo = {
		GuildRoster = function()
			c.rosterRequested = (c.rosterRequested or 0) + 1
			schedule(clock + 0.5, function() if c.online then c.fire("GUILD_ROSTER_UPDATE") end end)
		end,
		CanViewOfficerNote = function() return myRank() <= 2 end,
		CanEditOfficerNote = function() return myRank() <= 1 end,
		SetNote = function(guid, note, isPublic)
			assert(not isPublic, "should write the officer note")
			assert(#note <= 31, "officer note too long: " .. note)
			assert(myRank() <= 1, c.name .. " can't edit officer notes")
			for _, m in pairs(roster) do
				if m.guid == guid then
					m.note = note
					server.noteWrites = server.noteWrites + 1
				end
			end
			for _, other in pairs(clients) do
				if other.online and other.guild == GUILD then
					schedule(clock + 0.5, function() other.fire("GUILD_ROSTER_UPDATE") end)
				end
			end
			return true
		end,
	}
	local function rosterList()
		local list = {}
		if c.guild ~= GUILD then return list end
		for _, m in pairs(roster) do list[#list + 1] = m end
		table.sort(list, function(a, b) return a.first < b.first end)
		return list
	end
	env.GetNumGuildMembers = function() return #rosterList() end
	env.GetGuildRosterInfo = function(i)
		local m = rosterList()[i]
		if not m then return nil end
		local note = myRank() <= 2 and m.note or ""
		return m.first .. " " .. m.last .. "-Normal", RANKS[m.rank + 1], m.rank, 60, m.class, "Zone", "", note,
			m.online, 0, m.class, 0, 0, false, false, 4, m.guid
	end
	env.GuildControlGetNumRanks = function() return #RANKS end
	env.GuildControlGetRankName = function(i) return RANKS[i] end
	env.RANDOM_ROLL_RESULT = "%s rolls %d (%d-%d)"
	env.RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { colorStr = "ffffffff" } end })
	env.UIParent = newObject(c, "Frame")
	env.GameTooltip = newObject(c, "Frame")
	env.UISpecialFrames = {}
	env.SlashCmdList = {}
	env.DEFAULT_CHAT_FRAME = newObject(c, "Frame")
	env.IsShiftKeyDown = function() return c.shift or false end
	env.IsModifiedClick = function() return false end
	env.StaticPopupDialogs = {}
	env.StaticPopup_Show = function(which, a)
		local dialog = newObject(c, "Frame")
		dialog.editBox = newObject(c, "EditBox")
		dialog.which, dialog.text = which, a
		c.popup = dialog
		return dialog
	end
	env.C_Item = {
		GetItemInfo = function(id) return "Item " .. id, ("|cnIQ4:|Hitem:%d::::::::60:::::|h[Item %d]|h|r"):format(id, id) end,
		GetItemQualityByID = function(id) return c.quality and c.quality[id] or 4 end,
		RequestLoadItemDataByID = function() end,
		GetItemIconByID = function() return 134400 end,
	}
	env.C_Timer = {
		After = function(d, fn) schedule(clock + d, fn) end,
		NewTicker = function(d, fn)
			local h = {}
			local t = schedule(clock + d, fn, d)
			function h:Cancel() t.cancelled = true end
			t.handle = h
			return h
		end,
	}
	env.C_ChatInfo = {
		RegisterAddonMessagePrefix = function(p) c.prefixes[p] = true return 0 end,
		SendAddonMessage = function(p, text, dist, target) return server.send(c, p, text, dist, target) end,
		InChatMessagingLockdown = function() return c.lockdown end,
		SendChatMessage = function(msg, dist)
			assert(dist == "RAID" or dist == "PARTY", "chat to " .. tostring(dist))
			assert(#msg <= 255, "chat message too long")
			c.raidChat[#c.raidChat + 1] = msg
		end,
	}
	env.CreateFrame = function(kind, name, parent, template)
		local o = newObject(c, kind)
		o._name, o._parent = name, parent
		c.frames[#c.frames + 1] = o
		if name then env[name] = o end
		if kind == "Frame" and name then o._shown = false end
		if template then applyTemplate(c, o, template, parent) end
		return o
	end
	env.PlaySound = function() end
	env.SOUNDKIT = setmetatable({}, { __index = function() return 1 end })
	env.ScrollBoxConstants = { RetainScrollPosition = true }
	env.ITEM_QUALITY_COLORS = {}
	env.PanelTemplates_SetNumTabs = function(f, n) f.numTabs = n end
	env.PanelTemplates_SetTab = function(f, id) f.selectedTab = id end
	env.ButtonFrameTemplate_HidePortrait = function() end
	env.ButtonFrameTemplate_HideButtonBar = function() end
	env.CreateDataProvider = function(tbl)
		return { items = tbl or {}, Enumerate = function(self) return ipairs(self.items) end, GetSize = function(self) return #self.items end }
	end
	env.CreateScrollBoxListLinearView = function()
		local v = {}
		function v:SetElementExtent() end
		function v:SetElementInitializer(_, fn) self.init = fn end
		return v
	end
	env.ScrollUtil = {
		InitScrollBoxListWithScrollBar = function(box, _, view) box._view = view end,
		RegisterScrollBoxWithScrollBar = function() end,
	}
	env.MenuUtil = {
		CreateContextMenu = function(owner, gen)
			local root = fakeMenu()
			gen(owner, root)
			c.menu = root
		end,
	}
	env.ChatFrameUtil = { InsertLink = function(link) c.inserted = link return false end }
	env.hooksecurefunc = function(tbl, name, fn)
		if type(tbl) == "string" then tbl, name, fn = env, tbl, name end
		local orig = tbl[name]
		tbl[name] = function(...)
			local r = { orig(...) }
			fn(...)
			return unpack(r)
		end
	end
	env.time = function(t) return os.time(t) end
	env.GetCursorInfo = function() if c.cursorItem then return "item", c.cursorItem end return nil end
	env.ClearCursor = function() c.cursorItem = nil end
	c.rolls = {}
	env.RandomRoll = function(lo, hi) c.rolls[#c.rolls + 1] = lo .. "-" .. hi end
	env.Gargul = opts.gargul and {
		Events = {
			listeners = {},
			register = function(self, id, event, cb)
				self.listeners[event] = self.listeners[event] or {}
				self.listeners[event][id] = cb
			end,
		},
		RollOff = { CurrentRollOff = {} },
		PlusOnes = {
			data = {},
			changeEvents = 0,
			-- Like Gargul: every change fires GL.PLUSONES_CHANGED straight away.
			changed = function(self)
				self.changeEvents = self.changeEvents + 1
				for _, cb in pairs(env.Gargul.Events.listeners["GL.PLUSONES_CHANGED"] or {}) do cb("GL.PLUSONES_CHANGED") end
			end,
			setPlusOnes = function(self, name, v, dontBroadcast)
				assert(dontBroadcast, "PlusOne shouldn't make Gargul broadcast")
				assert(v >= 0, "Gargul +1s can't be negative")
				self.data[name:lower()] = v
				self:changed()
			end,
			getPlusOnes = function(self, name) return self.data[name:lower()] or 0 end,
			deletePlusOnes = function(self, name, dontBroadcast)
				assert(dontBroadcast, "PlusOne shouldn't make Gargul broadcast")
				self.data[name:lower()] = nil
				self:changed()
			end,
			all = function(self)
				local out = {}
				for k, v in pairs(self.data) do out[k] = { total = v } end
				return out
			end,
			-- Gargul's arrows, +1 tickbox and +1 brackets.
			queueUpdate = function(self, name, v, delete)
				if v then self:setPlusOnes(name, v, true) end
				if delete then self:deletePlusOnes(name, true) end
			end,
			addPlusOnes = function(self, name) self:queueUpdate(name, self:getPlusOnes(name) + 1) end,
			subtractPlusOnes = function(self, name) self:queueUpdate(name, math.max(self:getPlusOnes(name) - 1, 0)) end,
			clearPlusOnes = function(self)
				self.data = {}
				self:changed()
			end,
			-- Data another player shares with you.
			receiveUpdate = function(self, name, v)
				self:setPlusOnes(name, v, true)
			end,
		},
	} or nil

	function c.fire(event, ...)
		for _, f in ipairs(c.registered[event] or {}) do
			local fn = f._scripts.OnEvent
			if fn then fn(f, event, ...) end
		end
	end
	function c.gargul(event, ...)
		for _, cb in pairs(env.Gargul.Events.listeners[event] or {}) do cb(event, ...) end
	end

	local ns = {}
	for _, file in ipairs(FILES) do
		local chunk = assert(loadfile(ADDON_DIR .. "/" .. file))
		setfenv(chunk, env)
		chunk("PlusOne", ns)
	end
	c.ns = ns
	if opts.db then env.PlusOneDB = opts.db end
	c.fire("ADDON_LOADED", "PlusOne")
	c.fire("PLAYER_LOGIN")
	c.fire("PLAYER_ENTERING_WORLD", true, false)
	return c
end

local function logout(c)
	c.online = false
	if roster[c.key] then roster[c.key].online = false end
	for _, other in pairs(clients) do
		if other.online and other.guild == c.guild then other.fire("GUILD_ROSTER_UPDATE") end
	end
end

local function rosterChanged()
	for _, c in pairs(clients) do if c.online then c.fire("GUILD_ROSTER_UPDATE") end end
end

local function makeGroup(id, keys, raid, leader)
	local old = groups[id]
	groups[id] = { raid = raid, ml = old and old.ml, leader = leader }
	for i, k in ipairs(keys) do
		groups[id][i] = k
		local c = clients[k]
		if c then
			local joined = c.group ~= id
			c.group = id
			if joined and c.online then c.fire("GROUP_JOINED") end
		end
	end
	for _, k in ipairs(keys) do if clients[k] and clients[k].online then clients[k].fire("GROUP_ROSTER_UPDATE") end end
end

local function setMasterLooter(id, key)
	groups[id].ml = key
	for _, k in ipairs(groups[id]) do
		local c = clients[k]
		if c and c.online and c.group == id then c.fire("PARTY_LOOT_METHOD_CHANGED") end
	end
end

local function disband(id)
	for _, k in ipairs(groups[id] or {}) do
		local c = clients[k]
		if c and c.group == id then
			c.group = nil
			if c.online then c.fire("GROUP_LEFT") c.fire("GROUP_ROSTER_UPDATE") end
		end
	end
	groups[id] = nil
end

---------------------------------------------------------------- test helpers
local passed, failed = 0, 0
local function check(cond, msg)
	if cond then passed = passed + 1 else failed = failed + 1 print("FAIL: " .. msg) end
end
local function eq(a, b, msg)
	check(a == b, ("%s (expected %s, got %s)"):format(msg, tostring(b), tostring(a)))
end
local function counts(c, name) return c.ns.Ledger.counts(name:lower()) end
local function digest(c) local n, h = c.ns.Ledger.digest() return n .. ":" .. h end
local function printedContains(c, text)
	for _, l in ipairs(c.printed) do if l:find(text, 1, true) then return true end end
	return false
end

---------------------------------------------------------------- scenario
addMember("Boa", "Woa", 0, "WARRIOR")
addMember("Ofi", "Cer", 1, "PRIEST")
addMember("Rai", "Der", 2, "MAGE")
addMember("Mem", "Ber", 3, "ROGUE")
addMember("So", "Cial", 4, "HUNTER")
addMember("Trus", "Ted", 3, "DRUID")

local boa = newClient("Boa", "Woa")
local ofi = newClient("Ofi", "Cer", { gargul = true, realmSuffix = "Normal" })
local rai = newClient("Rai", "Der")
local mem = newClient("Mem", "Ber", { gargul = true })
rosterChanged()
advance(30)

print("-- basics")
eq(ofi.ns.Guild.name, GUILD, "guild detected")
check(ofi.ns.Ledger.ready(), "ledger attached")
check(ofi.ns.iAmEditor(), "officer rank is an editor")
check(boa.ns.iAmEditor(), "guild master is an editor")
check(not rai.ns.iAmEditor(), "raider is not an editor by default")
check(not mem.ns.iAmEditor(), "member is not an editor")
eq(ofi.ns.key("Rai Der-Normal"), "rai der", "realm suffix stripped")
eq(ofi.ns.key("Rai-Der"), "rai der", "hyphen spelling turned into a space")
eq(ofi.ns.normalizeTyped("  rai   der "), "Rai Der", "typed names tidied")
eq(ofi.ns.key("Cline-Gloomhaunt-ClassicBetaPvP2"), "cline gloomhaunt", "First-Last-Realm spelling")
eq(ofi.ns.key("Cline Gloomhaunt-CAMWOW EU5 Realm 5 PvE"), "cline gloomhaunt", "realm with spaces")
eq(ofi.ns.key("Cline-Normal"), "cline", "single name with my realm")
eq(ofi.ns.displayName("Rai Der"), "Rai Der", "plain names kept")
check(ofi.ns.Sync.peers["boa woa"] ~= nil, "hellos heard on GUILD")

print("-- give and sync live")
local e1 = ofi.ns.Actions.adjust("Rai Der", "M", 1, { itemID = 19019, note = "first" })
check(e1 ~= nil, "officer can give a +1")
advance(5)
for _, c in ipairs({ boa, ofi, rai, mem }) do
	local ms, os = counts(c, "Rai Der")
	eq(ms .. "/" .. os, "1/0", c.name .. " sees Rai Der MS +1")
end
check(mem.ns.Actions.adjust("Rai Der", "M", 1) == nil, "member can't give +1s")
check(printedContains(mem, "Only officers"), "member told why")

-- A hacked member client broadcasting its own entry is ignored by everyone.
do
	local fake = { ty = "A", id = "fake1", t = 1800000000 + math.floor(clock + serverOffset), by = "Mem Ber", p = "Mem Ber", k = "M", d = -5 }
	mem.ns.Comm.send("E", mem.ns.Sync.tag() .. "~" .. mem.ns.Ledger.encode(fake), "GUILD")
	advance(3)
	check(not ofi.ns.Ledger.has("fake1"), "entry authored by a member rejected")
	eq(ofi.ns.Sync.pendingCount(), 1, "rejected entry parked as pending")
end

print("-- standings, undo, reset")
boa.ns.Actions.adjust("Rai Der", "O", 1)
boa.ns.Actions.adjust("Mem Ber", "M", 1)
advance(3)
eq(select(2, counts(rai, "Rai Der")), 1, "OS +1 synced")
local undoTarget = ofi.ns.Ledger.get(e1.id)
check(ofi.ns.Actions.undo(undoTarget.id, "wrong person") ~= nil, "undo works")
advance(3)
eq(counts(mem, "Rai Der"), 0, "undo synced")
check(not ofi.ns.Actions.undo(undoTarget.id), "can't undo twice")
ofi.ns.Actions.adjust("Rai Der", "M", 1)
advance(2)
local reset = boa.ns.Actions.reset("M", "new phase")
advance(3)
eq(counts(rai, "Rai Der"), 0, "MS reset for everyone")
eq(select(2, counts(rai, "Rai Der")), 1, "OS untouched by an MS reset")
boa.ns.Actions.undo(reset.id)
advance(3)
eq(counts(rai, "Rai Der"), 1, "undoing the reset brings MS back")
eq(digest(boa), digest(mem), "everyone has the same data")

print("-- late joiner catches up")
local so = newClient("So", "Cial")
rosterChanged()
advance(60)
eq(digest(so), digest(boa), "late joiner synced")
eq(counts(so, "Rai Der") .. "/" .. select(2, counts(so, "Rai Der")), "1/1", "late joiner sees counts")
check(server.byKind["C"] and server.byKind["C"] <= 3, "only a few members claimed the newcomer")

print("-- offline officer comes back with changes made elsewhere")
logout(rai)
ofi.ns.Actions.adjust("Rai Der", "M", 1)
boa.ns.Actions.adjust("So Cial", "O", 1)
advance(3)
local raiDB = rai.env.PlusOneDB
clients["rai der"] = nil
rai = newClient("Rai", "Der", { db = raiDB })
rosterChanged()
advance(60)
eq(digest(rai), digest(boa), "returning member synced")
eq(counts(rai, "Rai Der"), 2, "returning member sees new +1")

print("-- boss fight lockdown")
ofi.lockdown = true
ofi.ns.Actions.adjust("Mem Ber", "O", 1)
advance(10)
eq(select(2, counts(boa, "Mem Ber")), 0, "nothing arrives during the fight")
check(ofi.ns.Comm.waitingForLockdown, "officer's client knows it's waiting")
ofi.lockdown = false
advance(10)
eq(select(2, counts(boa, "Mem Ber")), 1, "queued change arrives after the fight")

print("-- guild settings")
check(not rai.ns.iCanConfigure(), "raider can't change settings")
local cfg = boa.ns.Ledger.config()
cfg.rank = 2
cfg.trusted = { ["trus ted"] = "Trus Ted" }
check(boa.ns.Actions.saveConfig(cfg) ~= nil, "guild master saves settings")
advance(5)
check(rai.ns.iAmEditor(), "raider rank is now an editor")
check(mem.ns.isEditor("trus ted"), "trusted player is an editor")
check(not mem.ns.canConfigure("trus ted"), "trusted player can't change settings")
eq(ofi.ns.Sync.pendingCount(), 1, "fake member entry still pending")
check(not ofi.ns.Actions.saveConfig({ rank = 0, trusted = {}, msMin = 1, msMax = 100, osMin = 1, osMax = 99, quality = 2 }),
	"officer can't lock themselves out")

print("-- Gargul")
makeGroup("raid1", { "ofi cer", "rai der", "mem ber", "boa woa" }, true)
local award = { checksum = "ABCDEF1234567890ABCD", itemID = 18814, itemLink = "|cnIQ4:|Hitem:18814::::|h[Choker]|h|r",
	awardedTo = "Rai Der", awardedBy = "Ofi Cer", OS = true }
ofi.gargul("GL.ITEM_AWARDED", award)
mem.gargul("GL.ITEM_AWARDED", award)  -- everyone in the raid hears about the award
advance(5)
eq(select(2, counts(boa, "Rai Der")), 2, "Gargul OS award logged once")
check(#ofi.raidChat >= 1 and ofi.raidChat[#ofi.raidChat]:find("OS +1", 1, true), "award announced in raid chat")
local edited = { checksum = award.checksum, itemID = 18814, itemLink = award.itemLink, awardedTo = "Mem Ber", awardedBy = "Ofi Cer", OS = false }
ofi.gargul("GL.ITEM_AWARD_EDITED", edited)
advance(5)
eq(select(2, counts(boa, "Rai Der")), 1, "edit takes the +1 away from the old winner")
eq(counts(boa, "Mem Ber"), 2, "edit gives MS +1 to the new winner")
ofi.gargul("GL.ITEM_AWARD_EDITED", edited)
advance(2)
eq(counts(boa, "Mem Ber"), 2, "repeating the same edit changes nothing")
ofi.gargul("GL.ITEM_AWARD_EDITED", edited) -- e.g. the item got traded
advance(1)
eq(counts(boa, "Mem Ber"), 2, "edits that don't change the winner are ignored")
ofi.gargul("GL.ITEM_UNAWARDED", edited)
advance(5)
eq(counts(boa, "Mem Ber"), 1, "deleting the award removes the +1")
ofi.gargul("GL.ITEM_AWARDED", { checksum = "DE00000000000000000", itemID = 1, awardedTo = "||de||", awardedBy = "Ofi Cer" })
ofi.gargul("GL.ITEM_AWARDED", { checksum = "BONUS000000000000000", itemID = 2, awardedTo = "Rai Der", awardedBy = "Ofi Cer", isBonusLoot = true })
ofi.quality = { [3] = 1 }
ofi.gargul("GL.ITEM_AWARDED", { checksum = "WHITE000000000000000", itemID = 3, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
advance(3)
eq(counts(boa, "Rai Der"), 2, "disenchant, bonus loot and low quality items skipped")
-- Given from the roll window first, then awarded in Gargul, then traded: one +1.
local raiBefore = counts(boa, "Rai Der")
ofi.ns.Actions.adjust("Rai Der", "M", 1, { itemID = 5 })
local dup = { checksum = "DUPE0000000000000000", itemID = 5, awardedTo = "Rai Der", awardedBy = "Ofi Cer" }
ofi.gargul("GL.ITEM_AWARDED", dup)
ofi.gargul("GL.ITEM_AWARD_EDITED", dup)
advance(3)
eq(counts(boa, "Rai Der"), raiBefore + 1, "roll window give plus Gargul award counts once")
-- An officer undoes a Gargul +1 on purpose; a later edit event doesn't bring it back.
local solo = { checksum = "SOLO0000000000000000", itemID = 6, awardedTo = "Rai Der", awardedBy = "Ofi Cer" }
ofi.gargul("GL.ITEM_AWARDED", solo)
advance(2)
ofi.ns.Actions.undo("gSOLO0000000000000000")
ofi.gargul("GL.ITEM_AWARD_EDITED", solo)
advance(2)
eq(counts(boa, "Rai Der"), raiBefore + 1, "undone Gargul +1 stays undone")
ofi.ns.Actions.adjust("Rai Der", "M", -1, { note = "test cleanup" })
advance(2)
mem.gargul("GL.ITEM_AWARDED", { checksum = "MEMAWARD000000000000", itemID = 4, awardedTo = "Rai Der", awardedBy = "Mem Ber" })
advance(2)
check(printedContains(mem, "aren't logged"), "non-officer loot master told awards aren't logged")

print("-- rolls")
ofi.gargul("GL.ROLLOFF_STARTED")  -- no item: ignored
check(ofi.ns.Rolls.session == nil, "roll-off without an item ignored")
ofi.env.Gargul.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19019::::|h[Thunderfury]|h|r" }
ofi.gargul("GL.ROLLOFF_STARTED")
eq(ofi.ns.Rolls.session and ofi.ns.Rolls.session.itemID, 19019, "Gargul roll-off opens a session")
check(ofi.env.PlusOneRollFrame and ofi.env.PlusOneRollFrame:IsShown(), "roll window opens for the officer")
ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 55 (1-100)")
ofi.fire("CHAT_MSG_SYSTEM", "Mem Ber rolls 40 (1-100)")
ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 99 (1-99)")
ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 100 (1-100)")
ofi.fire("CHAT_MSG_SYSTEM", "Stran Ger rolls 100 (1-100)")
ofi.fire("CHAT_MSG_SYSTEM", "Ofi Cer rolls 7 (1-50)")
local ranked = ofi.ns.Rolls.ranked()
eq(#ranked, 4, "rolls from outside the raid ignored")
eq(ranked[1].name, "Mem Ber", "fewer MS +1s beats a higher roll")
check(ranked[1].plusOnes < ranked[2].plusOnes and ranked[1].roll < ranked[2].roll, "the winner had fewer +1s and a lower roll")
eq(ranked[2].name, "Rai Der", "then the next")
eq(ranked[2].roll, 55, "re-rolls don't replace the first roll")
eq(ranked[2].extra, 1, "re-roll flagged")
eq(ranked[3].name, "Boa Woa", "off spec after main spec")
eq(ranked[4].kind, nil, "other ranges last")
ofi.ns.RollWindow.refresh()
ofi.env.PlusOneRollFrame.giveMS:Click()
advance(3)
eq(counts(boa, "Mem Ber"), 2, "give button logs a +1 for the top roll")
ofi.env.PlusOneRollFrame.giveMS:Click()
advance(1)
eq(counts(boa, "Mem Ber"), 2, "double click doesn't double count")
ofi.ns.RollWindow.postRanking()
local top = ofi.ns.Rolls.ranked()[1]
check(ofi.raidChat[#ofi.raidChat]:find("1) " .. top.name .. " " .. top.roll .. " MS +" .. top.plusOnes, 1, true) ~= nil,
	"ranking posted with the current counts")
mem.fire("CHAT_MSG_RAID_WARNING", "Roll for |cnIQ4:|Hitem:12345::::|h[Thing]|h|r")
eq(mem.ns.Rolls.session and mem.ns.Rolls.session.itemID, 12345, "raid warning with an item starts a session")
check(not (mem.env.PlusOneRollFrame and mem.env.PlusOneRollFrame:IsShown()), "roll window stays closed for members by default")

print("-- other guild in the same raid")
addMember("Out", "Sider", 4, "PALADIN")
roster["out sider"] = nil
local outsider = newClient("Out", "Sider", { guild = "Another Guild" })
outsider.stranger = { first = "Out", last = "Sider", class = "PALADIN" }
makeGroup("raid1", { "ofi cer", "rai der", "mem ber", "boa woa", "out sider" }, true)
advance(15)
local before = digest(boa)
ofi.ns.Actions.adjust("Rai Der", "O", 1)
advance(5)
check(not outsider.ns.Ledger.ready() or outsider.ns.Ledger.count() == 0, "other guild's client stored nothing")
check(digest(boa) ~= before, "own guild still got it")

print("-- many entries, fresh client")
for i = 1, 120 do
	serverOffset = serverOffset + 3600 * 3
	local who = ({ "Rai Der", "Mem Ber", "So Cial", "Boa Woa" })[i % 4 + 1]
	ofi.ns.Actions.adjust(who, (i % 3 == 0) and "O" or "M", 1, { itemID = 1000 + i, note = ("raid night %d with a slightly longer note"):format(i) })
	advance(0.5)
end
advance(300)
eq(digest(boa), digest(ofi), "everyone online kept up")
local tt = newClient("Trus", "Ted")
rosterChanged()
advance(400)
eq(digest(tt), digest(ofi), "fresh client got months of history")
check(server.maxLen <= 255, "every addon message fits")

print("-- officer demoted later")
local oldOfficerEntry = boa.ns.Ledger.get(e1.id)
check(oldOfficerEntry ~= nil, "old entry present")
roster["ofi cer"].rank = 3
rosterChanged()
advance(5)
local newbie
addMember("New", "Bie", 4, "SHAMAN")
newbie = newClient("New", "Bie")
-- Only non-officers online besides the newbie: entries by the demoted officer can't be vouched for.
for _, c in ipairs({ boa, rai, ofi, tt }) do logout(c) end
rosterChanged()
advance(120)
check(newbie.ns.Sync.pendingCount() > 0, "entries by a demoted officer wait when only members relay them")
local boaDB = boa.env.PlusOneDB
clients["boa woa"] = nil
boa = newClient("Boa", "Woa", { db = boaDB })
rosterChanged()
advance(200)
eq(digest(newbie), digest(boa), "once an officer is online the rest comes through")
do
	local db = tt.env.PlusOneDB
	clients["trus ted"] = nil
	tt = newClient("Trus", "Ted", { db = db })
	rosterChanged()
	advance(60)
end
eq(newbie.ns.Sync.pendingCount(), 0, "nothing left pending (the forged entry was never stored, so never passed on)")

print("-- order doesn't matter")
do
	local lines = {}
	for id, s in pairs(boa.env.PlusOneDB.guilds[GUILD].entries) do lines[#lines + 1] = s end
	table.sort(lines, function(a, b) return a:reverse() < b:reverse() end)
	check(#lines > 100, "plenty of entries")
	local L = newbie.ns.Ledger
	local st1 = {}
	for k, r in pairs(boa.ns.Ledger.standings()) do st1[k] = r.ms .. "/" .. r.os end
	local st2 = {}
	for k, r in pairs(L.standings()) do st2[k] = r.ms .. "/" .. r.os end
	local same = true
	for k, v in pairs(st1) do if st2[k] ~= v then same = false end end
	check(same, "standings identical however the entries arrived")
end

print("-- slash commands and UI")
roster["ofi cer"].rank = 1
ofi = (function()
	local db = ofi.env.PlusOneDB
	clients["ofi cer"] = nil
	return newClient("Ofi", "Cer", { db = db, gargul = true })
end)()
rosterChanged()
advance(60)
local slash = ofi.env.SlashCmdList.PLUSONE
local raiMS = counts(boa, "Rai Der")
slash("add rai der ms for the sword")
advance(2)
eq(counts(boa, "Rai Der"), raiMS + 1, "/po add works with a two-word name")
slash("remove Rai Der ms oops")
advance(2)
eq(counts(boa, "Rai Der"), raiMS, "/po remove works")
slash("reset os")
check(ofi.popup and ofi.popup.which == "PLUSONE_RESET", "/po reset asks first")
ofi.env.StaticPopupDialogs.PLUSONE_RESET.OnAccept(ofi.popup, "O")
advance(3)
eq(select(2, counts(boa, "Rai Der")), 0, "OS reset accepted")
slash("")
check(ofi.env.PlusOneFrame:IsShown(), "/po opens the window")
for _, tab in ipairs({ "standings", "history", "settings" }) do
	ofi.ns.UI.selectTab(tab)
	mem.ns.UI.show()
	mem.ns.UI.selectTab(tab)
end
ofi.ns.UI.showHistory("rai der")
check(ofi.ns.UI.exportText():find("Rai Der," .. raiMS .. ",0", 1, true) ~= nil, "export has the counts")
slash("status")
slash("who")
advance(15)
check(printedContains(ofi, "have PlusOne") or printedContains(ofi, "has PlusOne"), "/po who lists members")
check(printedContains(ofi, "Guild addon messages work"), "/po who confirms guild messages work")
slash("nonsense")
check(printedContains(ofi, "/po roll"), "help shown for unknown commands")

eq(server.noteWrites, 0, "PlusOne never tries to write officer notes (Blizzard blocks it)")

print("-- guild addon messages not getting through")
server.guildDown = true
for id in pairs(groups) do groups[id] = nil end
for _, c in pairs(clients) do
	c.group = nil
	if c.online then c.fire("GROUP_ROSTER_UPDATE") end
end
advance(5)
local soBefore = counts(boa, "So Cial")
ofi.ns.Actions.adjust("So Cial", "M", 1)
advance(5)
eq(counts(boa, "So Cial"), soBefore + 1, "the other officer gets it by whisper")
eq(counts(tt, "So Cial"), soBefore + 1, "so does the trusted player")
eq(counts(mem, "So Cial"), soBefore, "members wait for their next hello")
addMember("Late", "Comer", 4, "MAGE")
local late = newClient("Late", "Comer")
rosterChanged()
advance(90)
eq(digest(late), digest(ofi), "a member logging in catches up from an officer by whisper")
advance(26 * 60)
eq(digest(mem), digest(ofi), "online members catch up at their regular hello")
eq(digest(so), digest(ofi), "every online member does")
ofi.printed = {}
ofi.env.SlashCmdList.PLUSONE("who")
advance(20)
check(printedContains(ofi, "have PlusOne"), "/po who still finds members by whisper")
check(printedContains(ofi, "didn't reach anyone"), "/po who says guild addon messages don't get through")
server.guildDown = false

print("-- does this raid count +1s?")
makeGroup("raid2", { "ofi cer", "boa woa", "mem ber", "so cial" }, true)
advance(10)
ofi.popup, boa.popup = nil, nil
check(ofi.ns.Raid.counting() and not ofi.ns.Raid.known(), "a new raid counts +1s until someone says otherwise")
setMasterLooter("raid2", "ofi cer")
advance(2)
eq(ofi.popup and ofi.popup.which, "PLUSONE_RAID_MODE", "the master looter is asked")
check(not (boa.popup and boa.popup.which == "PLUSONE_RAID_MODE"), "nobody else is asked")
ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.OnCancel(ofi.popup, nil, "clicked")
advance(3)
check(not ofi.ns.Raid.counting(), "master looter chose no +1s")
check(not boa.ns.Raid.counting() and not mem.ns.Raid.counting(), "the rest of the raid knows")
check(ofi.raidChat[#ofi.raidChat]:find("doesn't count", 1, true) ~= nil, "said in raid chat")
local soMS = counts(boa, "So Cial")
ofi.gargul("GL.ITEM_AWARDED", { checksum = "FREE0000000000000000", itemID = 7, awardedTo = "So Cial", awardedBy = "Ofi Cer" })
ofi.gargul("GL.ITEM_AWARD_EDITED", { checksum = "FREE0000000000000000", itemID = 7, awardedTo = "So Cial", awardedBy = "Ofi Cer", OS = true })
advance(3)
eq(counts(boa, "So Cial"), soMS, "awards aren't logged in a raid that doesn't count")
ofi.env.Gargul.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19020::::|h[Thing]|h|r" }
ofi.gargul("GL.ROLLOFF_STARTED")
local lowMS, highMS = "Mem Ber", "So Cial"
if counts(ofi, "So Cial") < counts(ofi, "Mem Ber") then lowMS, highMS = "So Cial", "Mem Ber" end
ofi.fire("CHAT_MSG_SYSTEM", lowMS .. " rolls 20 (1-100)")
ofi.fire("CHAT_MSG_SYSTEM", highMS .. " rolls 90 (1-100)")
eq(ofi.ns.Rolls.ranked()[1].name, highMS, "without +1s the highest roll comes first")
check(not ofi.env.PlusOneRollFrame.giveMS:IsShown(), "no give buttons in a raid that doesn't count")
do
	local db = ofi.env.PlusOneDB
	clients["ofi cer"] = nil
	ofi = newClient("Ofi", "Cer", { db = db, gargul = true, group = "raid2" })
	rosterChanged()
	advance(15)
end
check(not (ofi.popup and ofi.popup.which == "PLUSONE_RAID_MODE"), "not asked again after a reload")
check(not ofi.ns.Raid.counting(), "still not counting after a reload")
makeGroup("raid2", { "ofi cer", "boa woa", "mem ber", "so cial", "late comer" }, true)
advance(15)
check(late.ns.Raid.known() and not late.ns.Raid.counting(), "someone joining later is told")
ofi.env.SlashCmdList.PLUSONE("raid yes")
advance(3)
check(boa.ns.Raid.counting() and late.ns.Raid.counting(), "/po raid yes switches it back for everyone")
ofi.gargul("GL.ITEM_AWARDED", { checksum = "COUNTED0000000000000", itemID = 8, awardedTo = "So Cial", awardedBy = "Ofi Cer" })
advance(3)
eq(counts(boa, "So Cial"), soMS + 1, "awards count again")

print("-- disenchanting")
ofi.env.Gargul.PackMule = { disenchanter = "Mem Ber" }
local memMS = counts(boa, "Mem Ber")
ofi.gargul("GL.ITEM_AWARDED", { checksum = "DEHANDED000000000000", itemID = 9, awardedTo = "Mem Ber", awardedBy = "Ofi Cer", Rolls = {} })
ofi.gargul("GL.ITEM_AWARDED", { checksum = "DEEXPORT000000000000", itemID = 10, awardedTo = "_disenchanted", awardedBy = "Ofi Cer" })
ofi.gargul("GL.ITEM_AWARDED", { checksum = "DEBUTTON000000000000", itemID = 11, awardedTo = "||de||", awardedBy = "Ofi Cer" })
advance(3)
eq(counts(boa, "Mem Ber"), memMS, "items handed to the disenchanter (who didn't roll) don't count")
ofi.gargul("GL.ITEM_AWARDED", { checksum = "DEWON000000000000000", itemID = 12, awardedTo = "Mem Ber", awardedBy = "Ofi Cer",
	Rolls = { { player = "Mem Ber", amount = 77, classification = "MS" } } })
advance(3)
eq(counts(boa, "Mem Ber"), memMS + 1, "the disenchanter still gets a +1 for an item they rolled on and won")
ofi.gargul("GL.ITEM_AWARD_EDITED", { checksum = "DEWON000000000000000", itemID = 12, awardedTo = "||de||", awardedBy = "Ofi Cer" })
advance(3)
eq(counts(boa, "Mem Ber"), memMS, "changing an award to disenchant takes the +1 back")

disband("raid2")
advance(3)
check(ofi.ns.Raid.counting() and not ofi.ns.Raid.known(), "leaving the raid forgets the answer")
makeGroup("raid3", { "ofi cer", "boa woa" }, true)
ofi.popup = nil
setMasterLooter("raid3", "ofi cer")
advance(2)
eq(ofi.popup and ofi.popup.which, "PLUSONE_RAID_MODE", "asked again in the next raid")
ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.OnAccept(ofi.popup)
advance(3)
check(boa.ns.Raid.known() and boa.ns.Raid.counting(), "answering yes is shared too")

print("-- Gargul's +1 column")
do
	local G = ofi.env.Gargul
	G.PlusOnes.data["nax waterboy"] = 1   -- not in the guild: none of PlusOne's business
	G.PlusOnes.data["mem ber"] = 7        -- in the guild, a number PlusOne doesn't have
	ofi.ns.Actions.adjust("Rai Der", "M", 1)
	advance(3)
	local function g(name) return G.PlusOnes:getPlusOnes(name) end
	eq(g("Rai Der"), (counts(ofi, "Rai Der")), "Gargul shows MS +1s")
	eq(g("So Cial"), math.max(0, (counts(ofi, "So Cial"))), "for everyone with +1s")
	eq(G.PlusOnes.data["mem ber"] or 0, (counts(ofi, "Mem Ber")), "a guild member's stray Gargul number is corrected")
	eq(G.PlusOnes.data["nax waterboy"], 1, "someone outside the guild is left alone in Gargul")
	G.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19021::::|h[Thing]|h|r", Rolls = {} }
	ofi.gargul("GL.ROLLOFF_STARTED")
	G.RollOff.CurrentRollOff.Rolls = {
		{ player = "Rai Der", amount = 40, min = 1, max = 100, classification = "MS" },
		{ player = "So Cial", amount = 80, min = 1, max = 99, classification = "OS" },
	}
	ofi.gargul("GL.ROLLOFF_ROLL_ACCEPTED")
	local _, soOS = counts(ofi, "So Cial")
	eq(g("So Cial"), soOS, "an OS roller shows their OS +1s straight away")
	eq(g("Rai Der"), (counts(ofi, "Rai Der")), "an MS roller shows their MS +1s")
	ofi.gargul("GL.ROLLOFF_STOPPED")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "GARGULOS000000000000", itemID = 19021, awardedTo = "So Cial", awardedBy = "Ofi Cer", OS = true })
	advance(3)
	eq(g("So Cial"), soOS + 1, "the winner's OS +1 goes up in Gargul too")
	ofi.gargul("GL.ROLLOFF_STARTED")
	eq(g("So Cial"), (counts(ofi, "So Cial")), "the next roll-off starts from MS +1s again")
	ofi.env.SlashCmdList.PLUSONE("raid no")
	advance(3)
	G.RollOff.CurrentRollOff.Rolls = { { player = "Rai Der", amount = 40, min = 1, max = 100 } }
	ofi.gargul("GL.ROLLOFF_ROLL_ACCEPTED")
	eq(g("Rai Der"), 0, "in a raid that doesn't count, rollers show 0 so Gargul ranks by roll")
	ofi.env.SlashCmdList.PLUSONE("raid yes")
	ofi.env.PlusOneDB.settings.gargulPlusOnes = false
	G.PlusOnes.data = {}
	ofi.ns.Actions.adjust("Rai Der", "M", 1)
	advance(3)
	eq(g("Rai Der"), 0, "turned off: Gargul's numbers are left alone")
	ofi.env.PlusOneDB.settings.gargulPlusOnes = true
	advance(3)
end

print("-- changes made in Gargul")
do
	local G = ofi.env.Gargul
	local function g(name) return G.PlusOnes:getPlusOnes(name) end
	local function ms(c, name) return (counts(c, name)) end
	local function os_(c, name) return select(2, counts(c, name)) end
	G.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19030::::|h[Thing]|h|r", Rolls = {} }
	ofi.gargul("GL.ROLLOFF_STARTED")
	advance(3)
	eq(g("Rai Der"), ms(ofi, "Rai Der"), "Gargul starts in sync")

	-- The arrows in Gargul's +1 window.
	local raiStart = ms(ofi, "Rai Der")
	G.PlusOnes:queueUpdate("Rai Der", g("Rai Der") + 1)
	advance(1)
	eq(ms(ofi, "Rai Der"), raiStart, "a Gargul +1 waits a moment in case an award follows")
	eq(g("Rai Der"), raiStart + 1, "and isn't put back while it waits")
	advance(5)
	eq(ms(ofi, "Rai Der"), raiStart + 1, "Gargul's up arrow adds an MS +1 in PlusOne")
	eq(ms(boa, "Rai Der"), raiStart + 1, "and it syncs to the other officers")
	eq(g("Rai Der"), raiStart + 1, "Gargul still shows the new number")
	G.PlusOnes:subtractPlusOnes("Rai Der")
	advance(5)
	eq(ms(ofi, "Rai Der"), raiStart, "Gargul's down arrow takes one off")
	G.PlusOnes:addPlusOnes("Rai Der")
	G.PlusOnes:addPlusOnes("Rai Der")
	advance(5)
	eq(ms(boa, "Rai Der"), raiStart + 2, "two quick clicks add two")
	G.PlusOnes:queueUpdate("Rai Der", 0)
	G.PlusOnes:subtractPlusOnes("Rai Der")
	advance(5)
	eq(ms(ofi, "Rai Der"), 0, "taking +1s off stops at 0")
	ofi.ns.Actions.adjust("Rai Der", "M", raiStart)
	advance(3)

	-- Gargul keeps lowercase names when showing everyone.
	local soStart = ms(ofi, "So Cial")
	G.PlusOnes:queueUpdate("so cial", g("so cial") + 1)
	advance(5)
	eq(ms(ofi, "So Cial"), soStart + 1, "a lowercase Gargul name is matched")
	eq(ofi.ns.Ledger.standings()["so cial"].name, "So Cial", "and logged with the guild's spelling")

	-- Someone who rolled OS shows their OS +1s in Gargul, so the arrow changes OS.
	G.RollOff.CurrentRollOff.Rolls = { { player = "So Cial", amount = 50, min = 1, max = 99 } }
	ofi.gargul("GL.ROLLOFF_ROLL_ACCEPTED")
	local soOS = os_(ofi, "So Cial")
	eq(g("So Cial"), soOS, "OS roller shows OS +1s")
	G.PlusOnes:addPlusOnes("So Cial")
	advance(5)
	eq(os_(ofi, "So Cial"), soOS + 1, "the arrow on an OS roller adds an OS +1")
	eq(ms(ofi, "So Cial"), soStart + 1, "and leaves MS alone")

	-- Gargul's +1 tickbox: Gargul adds its +1 and then records the award, in one click.
	soOS = os_(ofi, "So Cial")
	G.PlusOnes:addPlusOnes("So Cial")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "TICKED00000000000000", itemID = 19030, awardedTo = "So Cial", awardedBy = "Ofi Cer", OS = true })
	advance(5)
	eq(os_(ofi, "So Cial"), soOS + 1, "Gargul's +1 tickbox and the award count once")
	eq(g("So Cial"), soOS + 1, "Gargul shows that")
	local raiMS2 = ms(ofi, "Rai Der")
	G.PlusOnes:addPlusOnes("Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "DE000TICKED000000000", itemID = 19030, awardedTo = "||de||", awardedBy = "Ofi Cer" })
	advance(5)
	eq(ms(ofi, "Rai Der"), raiMS2 + 1, "a +1 for someone other than the award's winner is still logged")

	-- A raid that doesn't count +1s: the tickbox doesn't sneak one in.
	ofi.env.SlashCmdList.PLUSONE("raid no")
	advance(3)
	ofi.gargul("GL.ROLLOFF_STARTED")
	advance(3)
	local raiNow = ms(ofi, "Rai Der")
	G.PlusOnes:addPlusOnes("Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "NOCOUNT0000000000000", itemID = 19030, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(5)
	eq(ms(ofi, "Rai Der"), raiNow, "tickbox in a raid that doesn't count: no +1")
	eq(g("Rai Der"), raiNow, "and Gargul's number is put back")
	ofi.env.SlashCmdList.PLUSONE("raid yes")
	advance(3)

	-- Award logging turned off: only ticked awards count.
	ofi.env.PlusOneDB.settings.autoGargul = false
	raiNow = ms(ofi, "Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "UNTICKED000000000000", itemID = 19031, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(5)
	eq(ms(ofi, "Rai Der"), raiNow, "logging off: an award without the tickbox isn't logged")
	G.PlusOnes:addPlusOnes("Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "TICKEDOFF00000000000", itemID = 19032, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(5)
	eq(ms(ofi, "Rai Der"), raiNow + 1, "logging off: a ticked award is logged")
	ofi.gargul("GL.ITEM_UNAWARDED", { checksum = "TICKEDOFF00000000000", itemID = 19032, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(5)
	eq(ms(ofi, "Rai Der"), raiNow, "and deleting that award takes it back")
	ofi.env.PlusOneDB.settings.autoGargul = true

	-- Clear, import or shared data: PlusOne's numbers go back.
	local kept = ms(ofi, "Rai Der")
	ofi.printed = {}
	G.PlusOnes:clearPlusOnes()
	advance(5)
	eq(g("Rai Der"), kept, "Gargul's Clear: PlusOne puts its numbers back")
	eq(ms(ofi, "Rai Der"), kept, "and nothing is reset in PlusOne")
	check(printedContains(ofi, "put its numbers back"), "the officer is told why")
	G.PlusOnes:receiveUpdate("Rai Der", 9)
	advance(5)
	eq(g("Rai Der"), kept, "shared Gargul data is put back too")
	eq(ms(ofi, "Rai Der"), kept, "without changing PlusOne")
	local events = G.PlusOnes.changeEvents
	advance(30)
	eq(G.PlusOnes.changeEvents, events, "PlusOne and Gargul don't keep changing each other")

	-- A member who isn't an officer.
	local MG = mem.env.Gargul
	advance(3)
	local memSees = MG.PlusOnes:getPlusOnes("Rai Der")
	mem.printed = {}
	MG.PlusOnes:addPlusOnes("Rai Der")
	advance(5)
	eq(ms(boa, "Rai Der"), kept, "a member's Gargul arrows don't change +1s")
	eq(MG.PlusOnes:getPlusOnes("Rai Der"), memSees, "their Gargul number is put back")
	check(printedContains(mem, "+1 in Gargul was put back"), "and they're told why")

	-- Sync turned off: Gargul is on its own.
	ofi.env.PlusOneDB.settings.gargulPlusOnes = false
	G.PlusOnes:addPlusOnes("Rai Der")
	G.PlusOnes:clearPlusOnes()
	advance(5)
	eq(ms(ofi, "Rai Der"), kept, "sync off: Gargul changes aren't logged")
	eq(g("Rai Der"), 0, "sync off: Gargul's numbers are left alone")
	ofi.env.PlusOneDB.settings.gargulPlusOnes = true
end

print("-- players outside the guild")
do
	local G = ofi.env.Gargul
	local pug = newClient("Pu", "Gger")   -- in no guild
	pug.stranger = { first = "Pu", last = "Gger", class = "ROGUE" }
	advance(5)
	makeGroup("pugs", { "ofi cer", "rai der", "boa woa", "pu gger" }, true)
	advance(10)
	local function total(c, name) local a, b = counts(c, name) return a + b end
	ofi.printed = {}
	check(ofi.ns.Actions.adjust("Pu Gger", "M", 1) == nil, "no +1 for someone outside the guild")
	check(printedContains(ofi, "isn't in the guild"), "the officer is told why")
	advance(3)
	eq(total(boa, "Pu Gger"), 0, "nothing logged for the pug")

	-- Gargul awards
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "PUGAWARD000000000000", itemID = 19040, awardedTo = "Pu Gger", awardedBy = "Ofi Cer" })
	advance(3)
	eq(total(boa, "Pu Gger"), 0, "a Gargul award to a pug isn't logged")
	local raiHad = counts(boa, "Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "MOVEDTOPUG0000000000", itemID = 19041, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(3)
	eq(counts(boa, "Rai Der"), raiHad + 1, "an award to a guild member is still logged")
	ofi.gargul("GL.ITEM_AWARD_EDITED", { checksum = "MOVEDTOPUG0000000000", itemID = 19041, awardedTo = "Pu Gger", awardedBy = "Ofi Cer" })
	advance(3)
	eq(counts(boa, "Rai Der"), raiHad, "moving the award to a pug takes the +1 back")
	eq(total(boa, "Pu Gger"), 0, "and the pug doesn't get it")

	-- Gargul's arrows on a pug
	G.PlusOnes:addPlusOnes("Pu Gger")
	advance(6)
	eq(total(ofi, "Pu Gger"), 0, "Gargul's arrows can't give a pug a +1")
	eq(G.PlusOnes:getPlusOnes("Pu Gger"), 1, "and PlusOne leaves the pug's Gargul number alone")

	-- Rolls
	local RW = ofi.ns.RollWindow
	RW.show()
	RW.hide()
	ofi.ns.Rolls.start("|cnIQ4:|Hitem:19042::::|h[Thing]|h|r", "raidwarning")
	check(ofi.env.PlusOneRollFrame:IsShown(), "raid led by a guild member: the roll window opens")
	ofi.fire("CHAT_MSG_SYSTEM", "Pu Gger rolls 99 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 12 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 50 (1-99)")
	local list = ofi.ns.Rolls.ranked()
	eq(#list, 2, "the pug's roll is ignored")
	eq(list[1].key, "rai der", "guild MS roll first")
	eq(list[2].key, "boa woa", "then guild OS")
	RW.postRanking()
	local posted = ofi.raidChat[#ofi.raidChat]
	check(posted and posted:find("Rai Der", 1, true) and not posted:find("Pu Gger", 1, true), "posted ranking leaves the pug out")
	ofi.ns.Rolls.start("|cnIQ4:|Hitem:19043::::|h[Other]|h|r", "raidwarning")
	ofi.fire("CHAT_MSG_SYSTEM", "Pu Gger rolls 70 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Out Sider rolls 70 (1-100)")
	RW.refresh()
	eq(#ofi.ns.Rolls.ranked(), 0, "only pugs rolled: nothing listed")
	check(not ofi.env.PlusOneRollFrame.giveMS:IsEnabled(), "nobody to give a +1 to")

	-- Standings
	ofi.ns.UI.state.filter = "raid"
	local shown = {}
	for _, r in ipairs(ofi.ns.UI.standingsItems()) do shown[r.key] = true end
	check(shown["rai der"] and shown["ofi cer"] and not shown["pu gger"], "Raid filter in standings shows guild members only")
	ofi.ns.UI.state.filter = nil

	-- Someone else's group
	makeGroup("pugs", { "pu gger", "ofi cer", "rai der", "boa woa" }, true, "pu gger")
	advance(3)
	check(not ofi.ns.Guild.isGuildGroup(), "a raid led by a pug isn't a guild group")
	RW.hide()
	ofi.ns.Rolls.start("|cnIQ4:|Hitem:19044::::|h[Pug Loot]|h|r", "raidwarning")
	check(not ofi.env.PlusOneRollFrame:IsShown(), "in a pug's raid the roll window doesn't pop up")
	ofi.env.SlashCmdList.PLUSONE("roll")
	check(ofi.env.PlusOneRollFrame:IsShown(), "/po roll still opens it")
	setMasterLooter("pugs", "ofi cer")
	advance(3)
	check(ofi.ns.Guild.isGuildGroup(), "with a guild master looter it's a guild group again")
	disband("pugs")
	advance(3)
end

print("-- loot log")
do
	local function lootOf(c, name)
		local out = {}
		for _, e in ipairs(c.ns.Ledger.loot(name and name:lower())) do out[#out + 1] = e end
		return out
	end
	makeGroup("loot", { "ofi cer", "rai der", "boa woa", "mem ber" }, true)
	advance(10)
	ofi.env.SlashCmdList.PLUSONE("raid yes")
	advance(3)
	local logBefore = #lootOf(boa)
	local raiNow = counts(boa, "Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "LOOTPLUS000000000000", itemID = 19100, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(3)
	eq(#lootOf(boa), logBefore + 1, "a Gargul award shows in everyone's loot log")
	eq(lootOf(boa, "Rai Der")[1].i, 19100, "with the item")
	eq(counts(boa, "Rai Der"), raiNow + 1, "and its +1")

	-- A raid that doesn't count +1s still logs the items.
	ofi.env.SlashCmdList.PLUSONE("raid no")
	advance(3)
	local chatBefore = #ofi.raidChat
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "LOOTFREE000000000000", itemID = 19101, awardedTo = "Rai Der", awardedBy = "Ofi Cer", OS = true })
	advance(3)
	local free = lootOf(boa, "Rai Der")[1]
	eq(free.i, 19101, "an item from a raid that doesn't count is logged")
	eq(free.d, 0, "without a +1")
	eq(free.k, "O", "for the spec it was won for")
	eq(counts(boa, "Rai Der"), raiNow + 1, "+1s unchanged")
	local posted = false
	for i = chatBefore + 1, #ofi.raidChat do if ofi.raidChat[i]:find("PlusOne: Rai Der", 1, true) then posted = true end end
	check(not posted, "nothing posted in raid chat for an item without a +1")
	-- Moving it to someone else keeps it without a +1.
	ofi.gargul("GL.ITEM_AWARD_EDITED", { checksum = "LOOTFREE000000000000", itemID = 19101, awardedTo = "Boa Woa", awardedBy = "Ofi Cer", OS = true })
	advance(3)
	eq(lootOf(boa, "Boa Woa")[1].i, 19101, "edited award moves to the new winner")
	eq(lootOf(boa, "Boa Woa")[1].d, 0, "still without a +1")
	check(lootOf(boa, "Rai Der")[1].i ~= 19101, "and leaves the old winner's log")
	ofi.env.SlashCmdList.PLUSONE("raid yes")
	advance(3)

	-- Officers can change their minds.
	local boaMS = counts(boa, "Boa Woa")
	local boaOS = select(2, counts(boa, "Boa Woa"))
	check(ofi.ns.Actions.setPlusOne(lootOf(ofi, "Boa Woa")[1].id, true), "count an item as a +1")
	advance(3)
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 1, "it adds an OS +1")
	eq(lootOf(boa, "Boa Woa")[1].d, 1, "and the log shows it")
	eq(lootOf(boa, "Boa Woa")[1].i, 19101, "same item")
	check(ofi.ns.Actions.setPlusOne(lootOf(ofi, "Boa Woa")[1].id, false), "and back")
	advance(3)
	eq(select(2, counts(boa, "Boa Woa")), boaOS, "+1 gone again")
	eq(#lootOf(boa, "Boa Woa") > 0 and lootOf(boa, "Boa Woa")[1].i, 19101, "item still logged")
	check(not mem.ns.Actions.setPlusOne(lootOf(mem, "Boa Woa")[1].id, true), "members can't change it")
	ofi.ns.Actions.undo(lootOf(ofi, "Boa Woa")[1].id)
	advance(3)
	check(#lootOf(boa, "Boa Woa") == 0 or lootOf(boa, "Boa Woa")[1].i ~= 19101, "removed from the log")
	eq(counts(boa, "Boa Woa"), boaMS, "MS untouched throughout")

	print("-- adding items for past raids")
	local now = ofi.ns.now()
	local lastWeek = now - 7 * 86400
	raiNow = counts(boa, "Rai Der")
	chatBefore = #ofi.raidChat
	local e = ofi.ns.Actions.addItem("Rai Der", 19102, "M", true, lastWeek, "from last Thursday")
	advance(3)
	check(e ~= nil, "officer adds an item for last week's raid")
	eq(counts(boa, "Rai Der"), raiNow + 1, "it counts as a +1")
	local got = lootOf(boa, "Rai Der")
	local found
	for _, x in ipairs(got) do if x.i == 19102 then found = x end end
	check(found and boa.ns.Ledger.received(found) == lastWeek, "with the raid's date, everywhere")
	check(found and found.n == "from last Thursday", "and the note")
	eq(#ofi.raidChat, chatBefore, "past items aren't announced in raid chat")
	check(got[1].i ~= 19102, "sorted by the day it was received, not when it was typed in")
	e = ofi.ns.Actions.addItem("Rai Der", 19103, "O", false, lastWeek - 86400)
	advance(3)
	eq(select(2, counts(boa, "Rai Der")), select(2, counts(ofi, "Rai Der")), "synced")
	check(e and e.d == 0, "an item can be added without a +1")
	check(not ofi.ns.Actions.addItem("Rai Der", 19104, "M", true, now + 3 * 86400), "no items from the future")
	check(not ofi.ns.Actions.addItem("Pu Gger", 19104, "M", true), "nor for someone outside the guild")
	check(not mem.ns.Actions.addItem("Rai Der", 19104, "M", true), "members can't add items")
	check(not ofi.ns.Actions.addItem("Rai Der", nil, "M", true), "an item is needed")

	-- The Add Item window.
	local AI = ofi.ns.AddItem
	eq(AI.parse("|cnIQ4:|Hitem:19019::::|h[Thunderfury]|h|r"), 19019, "item link understood")
	eq(AI.parse("19019"), 19019, "item ID understood")
	eq(AI.parse("https://www.wowhead.com/classic/item=19019/thunderfury"), 19019, "Wowhead link understood")
	eq(AI.parse("  "), nil, "nothing typed")
	mem.printed = {}
	mem.ns.AddItem.open()
	check(printedContains(mem, "Only officers"), "members can't open Add Item")
	AI.open("rai der")
	local f = ofi.env.PlusOneAddItemFrame
	check(f and f:IsShown(), "Add Item opens for officers")
	check(f.player._root:find("Rai Der").selected, "player picked from where it was opened")
	check(not f.add:IsEnabled(), "Add waits for an item")
	f.item:SetFocus()
	ofi.env.ChatFrameUtil.InsertLink("|cnIQ4:|Hitem:19105::::|h[Some Helm]|h|r")
	check(f.item:GetText():find("19105", 1, true) ~= nil, "shift-clicking an item fills it in")
	f.item:GetScript("OnTextChanged")(f.item)
	check(f.add:IsEnabled(), "Add is ready")
	ofi.cursorItem = 19106
	f.item:GetScript("OnReceiveDrag")(f.item)
	eq(f.item:GetText(), "19106", "dragging an item onto the box fills it in")
	f.item:GetScript("OnTextChanged")(f.item)
	f.prevDay:Click()
	f.prevDay:Click()
	f.prevDay:Click()
	check(f.nextDay:IsEnabled(), "a past day is picked")
	f.os:Click()
	f.plus:SetChecked(false)
	f.plus:Click()
	raiNow = counts(boa, "Rai Der")
	local raiOS = select(2, counts(boa, "Rai Der"))
	f.add:Click()
	advance(3)
	local added
	for _, x in ipairs(lootOf(boa, "Rai Der")) do if x.i == 19106 then added = x end end
	check(added ~= nil, "the item from the window is logged")
	check(added and added.k == "O" and added.d == 0, "as OS without a +1")
	check(added and boa.ns.Ledger.received(added) < ofi.ns.now() - 2 * 86400, "for the day picked")
	eq(counts(boa, "Rai Der"), raiNow, "MS unchanged")
	eq(select(2, counts(boa, "Rai Der")), raiOS, "OS unchanged")
	eq(f.item:GetText(), "", "item box cleared for the next one")
	check(f.status:GetText():find("Added", 1, true) ~= nil, "says what was added")
	f.player._root:pick("Boa Woa")
	f.item:SetText("19107")
	f.item:GetScript("OnTextChanged")(f.item)
	f.plus:SetChecked(true)
	f.plus:Click()
	f.ms:Click()
	f.item:GetScript("OnEnterPressed")(f.item)
	advance(3)
	local boaGot
	for _, x in ipairs(lootOf(boa, "Boa Woa")) do if x.i == 19107 then boaGot = x end end
	check(boaGot and boaGot.k == "M" and boaGot.d == 1, "Enter adds it too, for the next player, as MS +1")
	f.nextDay:Click()
	f.nextDay:Click()
	f.nextDay:Click()
	f.nextDay:Click()
	check(not f.nextDay:IsEnabled(), "can't go past today")

	print("-- the window")
	local po = ofi.env.SlashCmdList.PLUSONE
	po("")
	local main = ofi.env.PlusOneFrame
	if not main:IsShown() then po("") end
	check(main:IsShown(), "window open")
	check(#rawget(main, "Tabs") == 4, "four tabs along the bottom")
	ofi.ns.UI.selectTab("standings")
	ofi.ns.UI.state.filter = "guild"
	ofi.ns.UI.refresh()
	local count = 0
	for _, r in ipairs(ofi.ns.UI.standingsItems()) do count = count + 1 check(r.key ~= "pu gger", "only guild members") end
	check(count >= 5, "the whole guild is listed")
	ofi.ns.UI.playerMenu(main, "rai der")
	raiNow = counts(boa, "Rai Der")
	ofi.menu:pick("Give MS +1")
	advance(3)
	eq(counts(boa, "Rai Der"), raiNow + 1, "right-click menu gives a +1")
	ofi.ns.UI.playerMenu(main, "rai der")
	ofi.menu:pick("Show their loot")
	eq(ofi.ns.UI.state.tab, "loot", "and opens their loot")
	eq(ofi.ns.UI.state.lootFor, "rai der", "for them")
	ofi.ns.UI.state.lootPlus = "none"
	local noPlus = ofi.ns.UI.lootItems()
	for _, x in ipairs(noPlus) do check(x.d == 0, "the 'without a +1' filter") end
	ofi.ns.UI.state.lootPlus = "all"
	ofi.ns.UI.state.lootSearch = "Item 19102"
	eq(#ofi.ns.UI.lootItems(), 1, "search by item name")
	ofi.ns.UI.state.lootSearch = ""
	ofi.ns.UI.state.lootRange = 2
	for _, x in ipairs(ofi.ns.UI.lootItems()) do check(ofi.ns.Ledger.received(x) >= ofi.ns.now() - 2 * 86400, "date range filter") end
	ofi.ns.UI.state.lootRange = 0
	ofi.ns.UI.state.lootFor = nil
	ofi.ns.UI.refresh()
	check(ofi.ns.UI.exportText("loot"):find("Rai Der", 1, true) ~= nil, "loot exports as CSV")
	ofi.ns.UI.showExport("loot")
	for _, tab in ipairs({ "standings", "loot", "history", "settings" }) do
		ofi.ns.UI.selectTab(tab)
		mem.ns.UI.show()
		mem.ns.UI.selectTab(tab)
	end
	ofi.ns.UI.selectTab("settings")
	local mainMember = mem.env.PlusOneFrame
	check(mainMember:IsShown(), "members can open the window too")
	advance(5)

	-- Settings and Export are only for those who can change +1s.
	local function tab(c, i) return rawget(c.env.PlusOneFrame, "Tabs")[i] end
	ofi.ns.UI.refresh()
	check(tab(ofi, 4):IsShown(), "officers see the Settings tab")
	eq(ofi.ns.UI.state.tab, "settings", "and can open it")
	mem.ns.UI.selectTab("settings")
	check(not tab(mem, 4):IsShown(), "members don't see the Settings tab")
	eq(mem.ns.UI.state.tab, "standings", "and can't open it")
	for _, t in ipairs({ "loot", "history" }) do
		ofi.ns.UI.selectTab(t)
		mem.ns.UI.selectTab(t)
	end
	local function exportShown(c)
		local shown = 0
		for _, fr in ipairs(c.frames) do
			if fr._kind == "Button" and fr._text and tostring(fr._text):find("^Export") and fr:IsShown() then shown = shown + 1 end
		end
		return shown
	end
	eq(exportShown(ofi), 2, "officers see both Export buttons")
	eq(exportShown(mem), 0, "members see no Export buttons")
	mem.ns.UI.showExport("loot")
	check(not mem.env.PlusOneExportFrame, "and can't open the export")
	-- Someone added to the "Also allowed" list gets them.
	local saved = ofi.ns.Ledger.config()
	local trusted = {}
	for k, v in pairs(saved.trusted) do trusted[k] = v end
	trusted["mem ber"] = "Mem Ber"
	ofi.ns.Actions.saveConfig({ rank = saved.rank, trusted = trusted, quality = saved.quality,
		msMin = saved.msMin, msMax = saved.msMax, osMin = saved.osMin, osMax = saved.osMax })
	advance(5)
	mem.ns.UI.refresh()
	check(tab(mem, 4):IsShown(), "a raid leader on the Also allowed list sees Settings")
	eq(exportShown(mem), 1, "and Export (on the History tab)")
	trusted["mem ber"] = nil
	ofi.ns.Actions.saveConfig({ rank = saved.rank, trusted = trusted, quality = saved.quality,
		msMin = saved.msMin, msMax = saved.msMax, osMin = saved.osMin, osMax = saved.osMax })
	advance(5)
	mem.ns.UI.refresh()
	check(not tab(mem, 4):IsShown(), "taken off the list: Settings hidden again")
end

print("-- roll buttons for raiders")
do
	makeGroup("raidR", { "ofi cer", "boa woa", "rai der", "mem ber" }, true, "ofi cer")
	setMasterLooter("raidR", "ofi cer")
	advance(5)
	local everyone = { ofi, boa, rai, mem }
	local function say(event, msg, sender)
		for _, c in ipairs(everyone) do c.fire(event, msg, sender or "Ofi Cer") end
	end
	local function rw(msg, sender) say("CHAT_MSG_RAID_WARNING", msg, sender) end
	local function popup(c) return c.env.PlusOneRollPopup end
	local function up(c) return popup(c) ~= nil and popup(c):IsShown() end
	local function closeAll() for _, c in ipairs(everyone) do c.ns.RollPopup.close() end end
	local function tick(c) local f = popup(c) if f then f._scripts.OnUpdate(f, 0.1) end end
	local CLOAK = "|cnIQ4:|Hitem:30001::::|h[Cloak of Tests]|h|r"
	local RING = "|cnIQ4:|Hitem:30002::::|h[Ring of Tests]|h|r"

	rw("You have 30 seconds to roll on " .. CLOAK)
	check(up(boa) and up(rai), "Gargul's roll call shows MS / OS / Pass to guildies without Gargul")
	check(not up(mem), "someone with Gargul gets Gargul's own window instead")
	check(not up(ofi), "and so does the loot master")
	eq(rai.ns.RollPopup.current().seconds, 30, "with Gargul's 30 seconds on the timer")
	eq(popup(rai).name:GetText(), "Cloak of Tests", "the item is named")
	local ms, os = rai.ns.Ledger.counts("rai der")
	check(popup(rai).plus:GetText():find(("MS +%d"):format(ms), 1, true) ~= nil
		and popup(rai).plus:GetText():find(("OS +%d"):format(os), 1, true) ~= nil, "and your own +1s are on it")

	popup(rai).ms:Click()
	eq(rai.rolls[#rai.rolls], "1-100", "MS rolls the guild's MS range")
	check(not up(rai), "and the frame goes away")
	rw("You have 30 seconds to roll on " .. CLOAK)
	check(not up(rai), "the same call again (a second warning) doesn't bring it back")
	eq(#rai.rolls, 1, "and nothing rolls twice")
	popup(boa).pass:Click()
	check(not up(boa), "Pass closes it")
	eq(#boa.rolls, 0, "without rolling")
	rw("Stop your rolls!")
	rw("You have 20 seconds to roll on " .. CLOAK)
	check(up(rai) and up(boa), "after the roll ends, a second copy of the same item gets buttons again")
	popup(boa).os:Click()
	eq(boa.rolls[#boa.rolls], "1-99", "OS rolls the OS range")
	rw("Stop your rolls!")
	check(not up(rai), "Stop your rolls! closes it")

	rw("You have 10 seconds to roll on " .. RING)
	advance(11)
	tick(rai)
	check(not up(rai), "it goes away when the time runs out")
	closeAll()

	rw(CLOAK .. " was awarded to Rai Der. Congrats!")
	check(not up(rai) and not up(boa), "an award announcement isn't a roll call")
	rw(CLOAK .. " " .. RING)
	check(not up(rai), "nor is a list of what dropped")
	rw(CLOAK)
	check(not up(rai), "nor an item on its own")
	rw("Tie! Boa and Rai roll again for " .. CLOAK)
	check(not up(rai) and not up(boa), "nor a reroll for named players")
	rw("PlusOne " .. CLOAK .. ": 1) Rai Der 55 MS +1")
	check(not up(rai), "nor a ranking posted from the roll window")

	rw("Roll MS/OS for " .. RING)
	check(up(rai), "a roll call typed by hand works too")
	check(rai.ns.RollPopup.current().seconds == nil and not popup(rai).timer:IsShown(), "without a timer when it doesn't say how long")
	advance(61)
	tick(rai)
	check(not up(rai), "and it closes itself after a minute")
	closeAll()
	rw(RING .. " MS / OS")
	check(up(rai), "MS / OS with an item counts as a roll call")
	closeAll()

	say("CHAT_MSG_RAID", "roll " .. RING, "Boa Woa")
	check(not up(rai), "raid chat from someone who isn't the loot master is ignored")
	say("CHAT_MSG_RAID", "roll " .. RING, "Ofi Cer")
	check(up(rai), "but the loot master can call rolls in raid chat")
	closeAll()
	boa.fire("CHAT_MSG_RAID_WARNING", "roll " .. RING, "Boa Woa")
	check(not up(boa), "your own roll call doesn't pop up for you")

	rai.env.SlashCmdList.PLUSONE("buttons never")
	rw("You have 30 seconds to roll on " .. RING)
	check(not up(rai), "/po buttons never turns it off")
	check(printedContains(rai, "Roll buttons: Never"), "and says so")
	rai.env.SlashCmdList.PLUSONE("buttons auto")
	mem.env.SlashCmdList.PLUSONE("buttons")
	check(printedContains(mem, "You have Gargul, so you get its roll window instead"), "/po buttons explains why you don't see it")
	mem.env.SlashCmdList.PLUSONE("buttons always")
	rw("You have 30 seconds to roll on " .. RING)
	check(up(mem), "/po buttons always shows it next to Gargul's")
	mem.env.SlashCmdList.PLUSONE("buttons auto")
	closeAll()

	rai.ns.Raid.choose(false)
	advance(2)
	rw("You have 30 seconds to roll on " .. RING)
	check(popup(rai).plus:GetText():find("No +1s", 1, true) ~= nil, "a raid without +1s says so instead of the counts")
	rai.ns.Raid.choose(true)
	advance(2)
	closeAll()

	-- Right-clicking the frame picks when it shows up.
	rai.ns.RollPopup.preview()
	popup(rai)._scripts.OnMouseUp(popup(rai), "RightButton")
	check(rai.menu and rai.menu:find("Unless I have Gargul") ~= nil, "right-click offers the choices")
	rai.menu:pick("Never")
	eq(rai.ns.db.settings.rollButtons, "never", "and picking one sticks")
	rai.ns.RollPopup.setMode("auto")

	rai.env.SlashCmdList.PLUSONE("buttons test")
	check(up(rai), "/po buttons test shows a preview")
	local rollsBefore = #rai.rolls
	popup(rai).ms:Click()
	eq(#rai.rolls, rollsBefore, "the preview doesn't roll")
	check(printedContains(rai, "Preview: MS would roll 1-100"), "it says what would happen")

	-- A pug run by another guild.
	makeGroup("pugR", { "out sider", "rai der" }, true, "out sider")
	advance(5)
	rai.fire("CHAT_MSG_RAID_WARNING", "You have 30 seconds to roll on " .. RING, "Out Sider")
	check(not up(rai), "no buttons in someone else's guild's raid")
	disband("pugR")
	disband("raidR")
	advance(2)
end

print(("\n%d passed, %d failed. %d addon messages, %d bytes, %d note writes."):format(passed, failed, server.sent, server.bytes, server.noteWrites))
os.exit(failed == 0 and 0 or 1)
