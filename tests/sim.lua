-- Offline simulation of a guild of WoW Forever clients running PlusOne, talking
-- through a fake server that routes GUILD, RAID and WHISPER addon messages.
-- Run: lua5.1 tests/sim.lua .

local ADDON_DIR = arg[1] or "."
local FILES = { "Libs/LibStub/LibStub.lua", "Libs/LibDeflate/LibDeflate.lua", "Core.lua", "Guild.lua", "Ledger.lua", "Comm.lua", "Sync.lua", "Raid.lua", "Rolls.lua", "Gargul.lua", "Wishlist.lua", "TMBImport.lua", "Transfer.lua", "LootSession.lua", "Trade.lua",
	"UI.lua", "AddItem.lua", "RollWindow.lua", "RollPopup.lua", "LootWindow.lua", "Buttons.lua", "Commands.lua" }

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
	function o:SetPoint(point, rel, relPoint, x, y)
		self._points = self._points or {}
		self._points[#self._points + 1] = { point, rel, relPoint, x, y }
	end
	function o:ClearAllPoints() self._points = {} end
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
-- The game's string.format stores %d (and %i %c %o %u %x %X) arguments in a 32-bit
-- int and errors above 2147483647; plain Lua doesn't. Do what the game does.
do
	local rawFormat = string.format
	local INT_MAX = 2147483647
	string.format = function(fmt, ...) -- luacheck: ignore 122
		if type(fmt) == "string" and fmt:find("%", 1, true) then
			local args, i = { ... }, 0
			for conv in fmt:gmatch("%%[-+ #0]*%d*%.?%d*([%a%%])") do
				if conv ~= "%" then
					i = i + 1
					local v = tonumber(args[i])
					if conv:find("^[dicouxX]$") and v and (v > INT_MAX or v < -INT_MAX - 1) then
						error("integer overflow attempting to store " .. rawFormat("%.0f", v), 2)
					end
				end
			end
		end
		return rawFormat(fmt, ...)
	end
end

local corpses, lastCorpse = {}, 100
local setMasterLooter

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
		if unit == "NPC" then
			if c.tradeWith then return c.tradeWith[1], c.tradeWith[2] end
			return nil
		end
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
			local others = 0
			for i, k in ipairs(g) do
				if k ~= c.key then others = others + 1 end
				if k == g.ml then
					if g.raid then return 2, nil, i end
					return 2, (k == c.key) and 0 or others, nil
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
		return m.first .. " " .. m.last .. "-Normal", RANKS[m.rank + 1], m.rank, m.level or 60, m.class, "Zone", "", note,
			m.online, 0, m.class, 0, 0, false, false, 4, m.guid
	end
	env.GuildControlGetNumRanks = function() return #RANKS end
	env.GuildControlGetRankName = function(i) return RANKS[i] end
	env.RANDOM_ROLL_RESULT = "%s rolls %d (%d-%d)"
	env.RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { colorStr = "ffffffff" } end })
	env.UIParent = newObject(c, "Frame")
	env.Minimap = newObject(c, "Frame")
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
	-- A client's timers stop when it logs out, like the game's.
	env.C_Timer = {
		After = function(d, fn) schedule(clock + d, function(...) if c.online then fn(...) end end) end,
		NewTicker = function(d, fn)
			local h = {}
			local t = schedule(clock + d, function(...) if c.online then fn(...) end end, d)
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
			assert(dist == "RAID" or dist == "PARTY" or dist == "RAID_WARNING", "chat to " .. tostring(dist))
			if dist == "RAID_WARNING" and c.refuseRaidWarnings then error("not allowed") end
			c.chatDist = dist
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

	-- Master loot: corpses[guid] is shared, like the server's. c.looting is the corpse
	-- whose loot window is open.
	c.gave = {}
	local function myGroup() return c.group and groups[c.group] end
	local function lootItem(slot)
		local corpse = c.looting and corpses[c.looting]
		return corpse and corpse.slots[slot], corpse
	end
	env.GetLootThreshold = function() local g = myGroup() return g and g.threshold or 2 end
	env.SetLootThreshold = function(q)
		local g = myGroup()
		if g and (g.leader or g[1]) == c.key then g.threshold = q end
	end
	env.C_PartyInfo.SetLootMethod = function(method, name)
		local g = myGroup()
		if not g or (g.leader or g[1]) ~= c.key then return false end
		c.setLootMethodCalls = (c.setLootMethodCalls or 0) + 1
		setMasterLooter(c.group, method == 2 and name and name:lower() or nil)
		return true
	end
	env.GetNumLootItems = function()
		local corpse = c.looting and corpses[c.looting]
		return corpse and #corpse.slots or 0
	end
	env.GetLootSlotLink = function(slot)
		local it = lootItem(slot)
		return it and not it.taken and it.link or nil
	end
	env.GetLootSlotInfo = function(slot)
		local it = lootItem(slot)
		if not it or it.taken then return nil end
		return 134400, it.name, 1, nil, it.quality, false
	end
	env.GetLootSourceInfo = function() return c.looting, 1 end
	env.GetMasterLootCandidate = function(slot, i)
		local g = myGroup()
		local it, corpse = lootItem(slot)
		if not g or not it or it.taken then return nil end
		local k = g[i]
		if not k or (clients[k] and clients[k].notCandidate) then return nil end
		local m = roster[k]
		if not m then return nil end
		if corpse.firstNames then return m.first end
		return m.first .. "-" .. m.last
	end
	env.GiveMasterLoot = function(slot, i)
		local g = myGroup()
		local it = lootItem(slot)
		c.gave[#c.gave + 1] = { slot = slot, i = i }
		if not g or not it or it.taken then return end
		if c.nextLootError then
			local err = c.nextLootError
			c.nextLootError = nil
			c.fire("UI_ERROR_MESSAGE", 0, err)
			return
		end
		if c.silentLootFailure then c.silentLootFailure = nil return end
		local k = g[i]
		it.taken = k
		local r = clients[k]
		if r then
			for b = 1, 16 do if not r.bag[b] then r.bag[b] = it.id break end end
		end
		if not c.slowLootEvents then c.fire("LOOT_SLOT_CLEARED", slot) end
		local m = roster[k]
		if c.noLootMessage then return end
		for _, gk in ipairs(g) do
			local o = clients[gk]
			if o and o.online and o.group == c.group then
				o.fire("CHAT_MSG_LOOT", gk == k and ("You receive loot: " .. it.link .. ".")
					or (m.first .. " " .. m.last .. " receives loot: " .. it.link .. "."))
			end
		end
	end
	function c.openLoot(guid)
		c.looting = guid
		c.fire("LOOT_READY", false)
		c.fire("LOOT_OPENED", false, false)
	end
	function c.closeLoot()
		c.looting = nil
		c.fire("LOOT_CLOSED")
	end
	env.LOOT_ITEM = "%s receives loot: %s."
	env.LOOT_ITEM_SELF = "You receive loot: %s."
	env.ERR_LOOT_MASTER_INV_FULL = "That player's inventory is full"
	env.ERR_LOOT_TOO_FAR = "You are too far away to loot that corpse."
	env.ERR_LOOT_PLAYER_NOT_FOUND = "Player not found"
	env.UnitIsGroupAssistant = function() return false end
	env.StaticPopup_Hide = function() end

	-- Bags (bag 0 only) and the trade window.
	c.bag, c.tradeItems = {}, {}
	env.C_Container = {
		GetContainerNumFreeSlots = function(bag) return bag == 0 and 10 or 0 end,
		GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end,
		GetContainerItemID = function(bag, slot) return bag == 0 and c.bag[slot] or nil end,
		GetContainerItemInfo = function(bag, slot)
			local id = bag == 0 and c.bag[slot]
			return id and { itemID = id, isBound = true } or nil
		end,
		UseContainerItem = function(bag, slot)
			if bag == 0 and c.bag[slot] and env.TradeFrame:IsShown() then
				c.tradeItems[#c.tradeItems + 1] = ("|cnIQ4:|Hitem:%d::::|h[Item %d]|h|r"):format(c.bag[slot], c.bag[slot])
				c.bag[slot] = nil
				c.fire("TRADE_PLAYER_ITEM_CHANGED")
			end
		end,
	}
	-- Tooltips of bag items: bound loot says how long it can still be traded.
	env.BIND_TRADE_TIME_REMAINING = "You may trade this item with players that were also eligible to loot this item for the next %s."
	env.C_TooltipInfo = {
		GetBagItem = function(bag, slot)
			local id = bag == 0 and c.bag[slot]
			if not id then return nil end
			local left = c.tradeLeft and c.tradeLeft[id]
			if left == nil then left = "3 hours 59 min" end
			local lines = { { leftText = "Item " .. id } }
			if left then lines[2] = { leftText = env.BIND_TRADE_TIME_REMAINING:format(left) } end
			return { lines = lines }
		end,
		-- An item's tooltip: c.cantUse[itemID] adds a red line ("plate" as the armor type on
		-- the right, else the text); c.uncached[itemID] means not loaded yet.
		GetHyperlink = function(link)
			local id = tonumber(tostring(link):match("item:(%d+)"))
			if not id or (c.uncached and c.uncached[id]) then
				return { lines = { { leftText = "Retrieving item information", leftColor = { r = 1, g = 0.1, b = 0.1 } } } }
			end
			local white, red = { r = 1, g = 1, b = 1 }, { r = 1, g = 0.125, b = 0.125 }
			local lines = {
				{ leftText = "Item " .. id, leftColor = { r = 0.64, g = 0.21, b = 0.93 } },
				{ leftText = "Binds when picked up", leftColor = white },
			}
			local why = c.cantUse and c.cantUse[id]
			if why == "plate" then
				lines[#lines + 1] = { leftText = "Chest", leftColor = white, rightText = "Plate", rightColor = red }
			elseif why then
				lines[#lines + 1] = { leftText = why, leftColor = red }
			else
				lines[#lines + 1] = { leftText = "Chest", leftColor = white, rightText = "Cloth", rightColor = white }
			end
			return { lines = lines }
		end,
	}
	env.TradeFrame = newObject(c, "Frame")
	env.TradeFrame._shown = false
	env.GetTradePlayerItemLink = function(i) return c.tradeItems[i] end
	env.ERR_TRADE_COMPLETE = "Trade complete."
	env.CheckInteractDistance = function() return true end
	env.InitiateTrade = function(unit) c.tradeAsked = unit end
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

setMasterLooter = function(id, key)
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
do
	-- The game's %d stops at 2^31; week hashes go up to 2^32 (the guild's real data had
	-- 4238139429). Make every hash that big for a moment: nothing may break.
	local realHash = boa.ns.hash
	boa.ns.hash = function() return 4238139429 end
	boa.ns.Ledger.insert({ ty = "A", id = boa.ns.Ledger.newId(), t = boa.ns.now(), by = "Ofi Cer", p = "Rai Der", k = "M", d = 0, n = "big hash" })
	local okDigest = pcall(boa.ns.Ledger.digest)
	local okHello = pcall(boa.ns.Sync.hello)
	boa.ns.hash = realHash
	boa.ns.Ledger.insert({ ty = "A", id = boa.ns.Ledger.newId(), t = boa.ns.now(), by = "Ofi Cer", p = "Rai Der", k = "M", d = 0, n = "small hash" })
	check(okDigest, "a week hash above 2^31 doesn't break the digest")
	check(okHello, "nor saying hello")
	eq(("%d:%d:%.0f"):format(7, 3, 123456), "7:3:123456", "(small hashes are written the same as before)")
	advance(30)
end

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
ofi.env.Gargul.PlusOnes:addPlusOnes("Rai Der")  -- the officer ticks Gargul's +1 box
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
check(not ofi.ns.Session.active(), "answering no +1s doesn't start a loot session")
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
ofi.env.Gargul.PlusOnes:addPlusOnes("So Cial")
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
ofi.env.Gargul.PlusOnes:addPlusOnes("Mem Ber")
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
check(ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.text:find("starts your loot session", 1, true) ~= nil,
	"the question says counting +1s starts the loot session")
ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.OnAccept(ofi.popup)
advance(3)
check(boa.ns.Raid.known() and boa.ns.Raid.counting(), "answering yes is shared too")
check(ofi.ns.Session.active() and ofi.ns.Session.isLootMaster(), "counting +1s starts the master looter's loot session")
check(boa.ns.Session.active(), "and the raid sees it")
ofi.printed = {}
ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.OnAccept(ofi.popup)
advance(1)
check(not printedContains(ofi, "already running"), "saying yes again doesn't try to start a second one")
ofi.ns.Session.stop()
advance(2)
setMasterLooter("raid3", "boa woa")
advance(2)
ofi.env.StaticPopupDialogs.PLUSONE_RAID_MODE.OnAccept(ofi.popup)
advance(2)
check(not ofi.ns.Session.active(), "no session when you're not the master looter any more")
setMasterLooter("raid3", "ofi cer")
advance(2)

print("-- a +1 for an item Gargul logged without one")
do
	ofi.env.Gargul.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19030::::|h[Wild Thing]|h|r" }
	ofi.gargul("GL.ROLLOFF_STARTED")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 41 (1-99)")
	local _, boaOS = counts(ofi, "Boa Woa")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "NOTICKED000000000000", itemID = 19030, awardedTo = "Boa Woa", awardedBy = "Ofi Cer", OS = true })
	advance(3)
	local logged = ofi.ns.Ledger.recentAward("boa woa", 19030, 600)
	check(logged and logged.d == 0, "Gargul's award with its +1 box unticked is logged without a +1")
	eq(select(2, counts(ofi, "Boa Woa")), boaOS, "(no +1 yet)")
	ofi.ns.RollWindow.show()
	ofi.ns.RollWindow.refresh()
	ofi.printed = {}
	ofi.env.PlusOneRollFrame.giveOS:Click()
	advance(3)
	check(not printedContains(ofi, "already got"), "Give OS +1 isn't refused")
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 1, "it gives the OS +1, and the raid has it")
	local live = 0
	for _, e in ipairs(boa.ns.Ledger.loot("boa woa")) do
		if e.i == 19030 then live = live + 1 end
	end
	eq(live, 1, "the item is logged once, not twice")
	local now = ofi.ns.Ledger.recentAward("boa woa", 19030, 600)
	check(now and now.d == 1 and now.k == "O" and now.g == logged.g, "the entry still belongs to the Gargul award")
	check(ofi.raidChat[#ofi.raidChat]:find("OS +1", 1, true) ~= nil, "and it's announced like any +1")
	ofi.env.PlusOneRollFrame.giveOS:Click()
	advance(3)
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 1, "a second click doesn't add another")
	check(printedContains(ofi, "already got a +1 for this item"), "and says why")

	-- The same, picking MS for an item Gargul had down as OS.
	ofi.env.Gargul.RollOff.CurrentRollOff = { itemLink = "|cnIQ4:|Hitem:19031::::|h[Other Thing]|h|r" }
	ofi.gargul("GL.ROLLOFF_STARTED")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 77 (1-100)")
	local boaMS = counts(ofi, "Boa Woa")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "NOTICKED000000000001", itemID = 19031, awardedTo = "Boa Woa", awardedBy = "Ofi Cer", OS = true })
	advance(3)
	ofi.ns.RollWindow.refresh()
	ofi.env.PlusOneRollFrame.giveMS:Click()
	advance(3)
	eq(counts(boa, "Boa Woa"), boaMS + 1, "Give MS +1 makes it an MS +1")
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 1, "and the OS count is left alone")
	ofi.ns.RollWindow.hide()

	-- Or afterwards, from the loot log: right-click the item.
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "NOTICKED000000000002", itemID = 19032, awardedTo = "Boa Woa", awardedBy = "Ofi Cer" })
	advance(3)
	local plain = ofi.ns.Ledger.recentAward("boa woa", 19032, 600)
	ofi.menu = nil
	ofi.ns.UI.lootMenu(ofi.env.UIParent, plain)
	check(ofi.menu and ofi.menu:find("Count as an MS +1") and ofi.menu:find("Count as an OS +1"),
		"the loot log offers an MS or an OS +1 for an item logged without one")
	ofi.menu:pick("Count as an OS +1")
	advance(3)
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 2, "picking OS gives an OS +1, even though Gargul had it down as MS")
	local now = ofi.ns.Ledger.recentAward("boa woa", 19032, 600)
	ofi.menu = nil
	ofi.ns.UI.lootMenu(ofi.env.UIParent, now)
	check(ofi.menu and ofi.menu:find("Make it an MS +1") and ofi.menu:find("Don't count as a +1"), "a +1 can be switched to the other kind")
	ofi.menu:pick("Make it an MS +1")
	advance(3)
	eq(counts(boa, "Boa Woa"), boaMS + 2, "switched to MS")
	eq(select(2, counts(boa, "Boa Woa")), boaOS + 1, "and the OS +1 is taken back")
end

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
	G.PlusOnes:addPlusOnes("So Cial")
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
	ofi.env.Gargul.PlusOnes:addPlusOnes("Rai Der")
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
	ofi.env.Gargul.PlusOnes:addPlusOnes("Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "LOOTPLUS000000000000", itemID = 19100, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(3)
	eq(#lootOf(boa), logBefore + 1, "a Gargul award shows in everyone's loot log")
	eq(lootOf(boa, "Rai Der")[1].i, 19100, "with the item")
	eq(counts(boa, "Rai Der"), raiNow + 1, "and its +1")

	-- Nothing ticked in Gargul (a recipe, a quest item): logged without a +1.
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "UNTICKEDRECIPE000000", itemID = 19202, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(3)
	eq(lootOf(boa, "Rai Der")[1].i, 19202, "a Gargul award without the +1 box ticked is logged")
	eq(lootOf(boa, "Rai Der")[1].d, 0, "without a +1")
	eq(counts(boa, "Rai Der"), raiNow + 1, "(+1s unchanged)")
	-- The +1 box still counts with "Keep Gargul's +1s in sync" turned off.
	ofi.env.PlusOneDB.settings.gargulPlusOnes = false
	ofi.env.Gargul.PlusOnes:addPlusOnes("Rai Der")
	ofi.gargul("GL.ITEM_AWARDED", { checksum = "TICKEDNOSYNC00000000", itemID = 19203, awardedTo = "Rai Der", awardedBy = "Ofi Cer" })
	advance(3)
	eq(counts(boa, "Rai Der"), raiNow + 2, "Gargul's +1 box gives a +1 with the sync turned off too")
	ofi.env.PlusOneDB.settings.gargulPlusOnes = true
	ofi.ns.Actions.adjust("Rai Der", "M", -1, { note = "test cleanup" })
	advance(3)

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
	for i = chatBefore + 1, #ofi.raidChat do if ofi.raidChat[i]:find("Rai Der", 1, true) then posted = true end end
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
	check(#rawget(main, "Tabs") == 6, "six tabs along the bottom")
	ofi.ns.UI.selectTab("standings")
	ofi.ns.UI.state.filter = "guild"
	ofi.ns.UI.refresh()
	local count = 0
	for _, r in ipairs(ofi.ns.UI.standingsItems()) do count = count + 1 check(r.key ~= "pu gger", "only guild members") end
	check(count >= 5, "the whole guild is listed")
	-- Max level: the default outside a group.
	roster["mem ber"].level = 42
	ofi.env.C_GuildInfo.GuildRoster()
	advance(2)
	check(ofi.ns.Guild.members["mem ber"].level == 42, "(the roster has levels)")
	ofi.ns.UI.state.filter = nil
	local realInGroup = ofi.ns.inGroup
	ofi.ns.inGroup = function() return false end
	eq(ofi.ns.UI.currentFilter(), "max", "outside a group, Standings shows max level characters by default")
	ofi.ns.inGroup = function() return true end
	eq(ofi.ns.UI.currentFilter(), "raid", "in a group, your group")
	ofi.ns.inGroup = realInGroup
	ofi.ns.UI.state.filter = "max"
	local maxShown = {}
	for _, r in ipairs(ofi.ns.UI.standingsItems()) do maxShown[r.key] = true end
	check(not maxShown["mem ber"] and maxShown["rai der"] and maxShown["ofi cer"], "the Max level filter leaves out lower levels")
	roster["mem ber"].level = nil
	ofi.env.C_GuildInfo.GuildRoster()
	advance(2)
	ofi.ns.UI.state.filter = "guild"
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
	check(tab(ofi, 5):IsShown(), "officers see the Settings tab")
	eq(ofi.ns.UI.state.tab, "settings", "and can open it")
	mem.ns.UI.selectTab("settings")
	check(not tab(mem, 5):IsShown(), "members don't see the Settings tab")
	eq(mem.ns.UI.state.tab, "standings", "and can't open it")
	ofi.ns.UI.refresh()
	check(tab(ofi, 6):IsShown(), "officers see the Data tab")
	mem.ns.UI.selectTab("data")
	check(not tab(mem, 6):IsShown(), "members don't see the Data tab")
	eq(mem.ns.UI.state.tab, "standings", "and can't open it")
	mem.env.SlashCmdList.PLUSONE("data")
	check(printedContains(mem, "Only those who can change +1s can export"), "/po data tells members why")
	check(not mem.ns.Transfer.export(), "members can't export")
	check(not mem.ns.Transfer.import("PLUSONE1:abc"), "nor import")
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
	check(tab(mem, 5):IsShown(), "a raid leader on the Also allowed list sees Settings")
	eq(exportShown(mem), 1, "and Export (on the History tab)")
	trusted["mem ber"] = nil
	ofi.ns.Actions.saveConfig({ rank = saved.rank, trusted = trusted, quality = saved.quality,
		msMin = saved.msMin, msMax = saved.msMax, osMin = saved.osMin, osMax = saved.osMax })
	advance(5)
	mem.ns.UI.refresh()
	check(not tab(mem, 5):IsShown(), "taken off the list: Settings hidden again")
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
	check((popup(rai)._title or ""):find("Cloak of Tests", 1, true) ~= nil, "the item is named in the title")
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
	check(not up(rai), "nor a ranking posted from the roll window (older versions)")
	rw("Ranking for " .. CLOAK .. ": 1) Stran Ger 55 MS +1")
	check(not up(rai), "nor one from this version")
	rw("Stran Ger MS +1 for " .. CLOAK .. ". Now MS +2 / OS +0")
	check(not up(rai), "nor a +1 change")
	rw("Nobody rolled on " .. CLOAK .. ".")
	check(not up(rai), "nor nobody rolling")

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
	check(popup(rai).plus:GetText():find("Not counted", 1, true) ~= nil, "a raid without +1s says so instead of the counts")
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

print("-- TMB wishlists")
do
	if not rai.online then
		local db = rai.env.PlusOneDB
		clients["rai der"] = nil
		rai = newClient("Rai", "Der", { db = db })
	end
	rosterChanged()
	advance(60)
	local everyone = { boa, ofi, rai, mem, so }
	local G = ofi.env.Gargul
	local function link(id, name) return ("|cnIQ4:|Hitem:%d::::|h[%s]|h|r"):format(id, name) end
	local function tmb(items, at)
		return { MetaData = { importedAt = at or ofi.env.GetServerTime() }, Items = items }
	end
	local LIST = {
		["30001"] = {
			{ character = "rai-der", prio = 2, type = 2 },
			{ character = "mem-ber", prio = 1, type = 2 },
			{ character = "boa-woa", prio = 3, type = 2 },
		},
		["30002"] = {
			{ character = "rai-der", prio = 1, type = 2 },
			{ character = "boa-woa(OS)", prio = 1, type = 2 },
			{ character = "ofi-cer", prio = 1, type = 1 },
		},
		["30004"] = {
			{ character = "boa-woa", prio = 1, type = 2 },
			{ character = "ofi-cer", prio = 1, type = 2 },
		},
	}
	check(not rai.ns.Wishlist.available(), "no wishlists until TMB is imported")

	-- A member with Gargul can't share them.
	mem.env.Gargul.DB = { TMB = tmb(LIST) }
	mem.gargul("GL.TMB_IMPORTED")
	advance(5)
	check(not rai.ns.Wishlist.available(), "a member's TMB import in Gargul isn't shared")
	mem.env.SlashCmdList.PLUSONE("wishlist update")
	check(printedContains(mem, "Only those who can change +1s can share wishlists"), "and /po wishlist update says why")

	-- The loot master imports TMB in Gargul: PlusOne shares it with the guild.
	G.DB = { TMB = tmb(LIST) }
	ofi.gargul("GL.TMB_IMPORTED")
	advance(30)
	local all = true
	for _, c in ipairs(everyone) do all = all and c.ns.Wishlist.available() end
	check(all, "importing TMB in Gargul shares the wishlists with everyone online")
	local info = rai.ns.Wishlist.info()
	eq(info.entries, 6, "only wishlist entries: officer prio and off-spec wishes are left out")
	eq(info.minRank, 2, "Raider and above get priority by default")
	eq(info.by, "ofi cer", "shared by the loot master")

	-- Who is next in line.
	eq(rai.ns.Wishlist.place("rai der", 30001), 1, "Rai has it #2 on her list, Boa #3: Rai is next")
	eq(rai.ns.Wishlist.place("boa woa", 30001), 2, "then Boa")
	eq(rai.ns.Wishlist.place("mem ber", 30001), nil, "a Member's wish gives no priority, even at #1")
	eq(mem.ns.Wishlist.order("rai der", 30002), 1, "everyone sees the same list")
	eq(rai.ns.Wishlist.place("boa woa", 30002), nil, "an off-spec wish doesn't count")

	-- The roll window ranks wishlisters first.
	makeGroup("raidW", { "ofi cer", "boa woa", "rai der", "mem ber" }, true, "ofi cer")
	setMasterLooter("raidW", "ofi cer")
	advance(5)
	ofi.ns.Raid.choose(true)
	advance(2)
	local R = ofi.ns.Rolls
	R.start(link(30001, "Cloak of Tests"), "test")
	R.add("Mem Ber", 99, 1, 100)
	R.add("Boa Woa", 40, 1, 100)
	R.add("Rai Der", 10, 1, 100)
	local list = R.ranked()
	eq(list[1].key, "rai der", "the best wishlist place wins, whatever the roll")
	eq(list[2].key, "boa woa", "the next wishlister after")
	eq(list[3].key, "mem ber", "then everyone else, by +1s and roll")
	eq(list[1].wishOrder, 2, "with their place on their list")
	ofi.ns.RollWindow.postRanking()
	check((ofi.raidChat[#ofi.raidChat] or ""):find("Rai Der 10 MS list #2", 1, true) ~= nil, "Post to raid shows the wishlist place")
	R.stop()

	-- Same place on their lists: fewer MS +1s, then the roll.
	R.start(link(30004, "Ring of Ties"), "test")
	R.add("Boa Woa", 20, 1, 100)
	R.add("Ofi Cer", 70, 1, 100)
	list = R.ranked()
	local bms, oms = counts(ofi, "Boa Woa"), counts(ofi, "Ofi Cer")
	local want = (bms < oms and "boa woa") or (oms < bms and "ofi cer") or "ofi cer"
	eq(list[1].key, want, "both #1 on their lists: fewer MS +1s first, then the higher roll")
	R.stop()
	-- And in line on the Wishlists tab and tooltips: whoever has fewer MS +1s.
	local b, o = counts(rai, "Boa Woa"), counts(rai, "Ofi Cer")
	local fewer = b < o and "boa woa" or "ofi cer"
	local more = fewer == "boa woa" and "ofi cer" or "boa woa"
	eq(rai.ns.Wishlist.place(fewer, 30004), 1, "same list place: fewer MS +1s is next in line")
	eq(rai.ns.Wishlist.place(more, 30004), 2, "then the other")
	-- Off spec and raids that don't count +1s ignore wishlists.
	R.start(link(30002, "Band of Tests"), "test")
	R.add("Rai Der", 95, 1, 99)
	R.add("Mem Ber", 5, 1, 100)
	list = R.ranked()
	eq(list[1].key, "mem ber", "an OS roll gets no wishlist priority")
	eq(list[2].wishOrder, nil, "and isn't marked")
	R.stop()
	ofi.ns.Raid.choose(false)
	advance(2)
	R.start(link(30001, "Cloak of Tests"), "test")
	R.add("Mem Ber", 99, 1, 100)
	R.add("Rai Der", 10, 1, 100)
	eq(R.ranked()[1].key, "mem ber", "a raid without +1s ranks by roll only")
	R.stop()
	ofi.ns.Raid.choose(true)
	advance(2)

	-- The roll buttons tell you your place.
	ofi.fire("CHAT_MSG_RAID_WARNING", "x", "Ofi Cer")
	rai.fire("CHAT_MSG_RAID_WARNING", "You have 30 seconds to roll on " .. link(30001, "Cloak of Tests"), "Ofi Cer")
	check(rai.env.PlusOneRollPopup and rai.env.PlusOneRollPopup.wish:GetText():find("on your list", 1, true) ~= nil,
		"the roll window says it's on your wishlist")
	check(rai.env.PlusOneRollPopup.msLine:GetText():find("1st in line", 1, true) ~= nil,
		"and that puts you 1st in line for main spec")
	rai.ns.RollPopup.close()

	-- Tooltips list who is next.
	local lines = {}
	local fakeTip = {
		AddLine = function(_, t) lines[#lines + 1] = t end,
		AddDoubleLine = function(_, l, r) lines[#lines + 1] = l .. " | " .. r end,
	}
	mem.ns.Wishlist.tooltipLines(fakeTip, 30001)
	local text = table.concat(lines, "\n")
	check(text:find("PlusOne wishlist", 1, true) ~= nil and text:find("1. ", 1, true) ~= nil
		and text:find("#2 on their list", 1, true) ~= nil, "item tooltips list who is next and their list place")
	check(text:find("Mem", 1, true) == nil, "people without priority aren't listed there")
	lines = {}
	mem.ns.Wishlist.tooltipLines(fakeTip, 99999)
	eq(#lines, 0, "items nobody wants get no extra lines")

	-- Receiving the item crosses it off.
	ofi.ns.Actions.addItem("Rai Der", 30001, "M", true)
	advance(5)
	eq(boa.ns.Wishlist.place("rai der", 30001), nil, "once Rai receives it, she's off that item's list")
	eq(boa.ns.Wishlist.place("boa woa", 30001), 1, "and Boa is next")
	local awarded
	for _, e in ipairs(ofi.ns.Ledger.loot("rai der")) do if e.i == 30001 then awarded = e.id end end
	ofi.ns.Actions.undo(awarded)
	advance(5)
	eq(boa.ns.Wishlist.place("rai der", 30001), 1, "undoing the award puts her back")

	-- Officers choose which ranks get priority.
	ofi.ns.Wishlist.setMinRank(3)
	advance(30)
	eq(rai.ns.Wishlist.minRank(), 3, "changing the ranks reaches everyone")
	eq(rai.ns.Wishlist.place("mem ber", 30001), 1, "Members now count: Mem's #1 goes first")
	ofi.ns.Wishlist.setMinRank(2)
	advance(30)
	check(not mem.ns.Wishlist.setMinRank(nil), "members can't change it")

	-- The Wishlists tab.
	mem.ns.UI.showWishlists("")
	local items = mem.ns.UI.wishItems()
	check(#items == 5, ("the Wishlists tab lists every wish still in line (%d)"):format(#items))
	mem.ns.UI.state.wishShowAll = true
	eq(#mem.ns.UI.wishItems(), 6, "Show received adds the rest")
	mem.ns.UI.state.wishShowAll = false
	mem.env.SlashCmdList.PLUSONE("wishlist Rai")
	items = mem.ns.UI.wishItems()
	local onlyRai = #items > 0
	for _, x in ipairs(items) do onlyRai = onlyRai and x.key == "rai der" end
	check(onlyRai, "/po wishlist Rai shows Rai's wishlist")
	mem.ns.UI.showWishlists("")
	local function updateShown(c)
		for _, f in ipairs(c.frames) do
			if f._text == "From Gargul" and f:IsShown() then return true end
		end
		return false
	end
	ofi.ns.UI.showWishlists("")
	check(updateShown(ofi), "officers with Gargul get From Gargul")
	check(not updateShown(mem), "members don't")
	mem.env.SlashCmdList.PLUSONE("status")
	check(printedContains(mem, "Wishlists: 6 entries from 4 players"), "/po status mentions the wishlists")

	-- Someone who was offline catches up when they log in.
	local soDB = so.env.PlusOneDB
	logout(so)
	advance(5)
	LIST["30005"] = { { character = "so-cial", prio = 1, type = 2 }, { character = "rai-der", prio = 3, type = 2 } }
	G.DB = { TMB = tmb(LIST) }
	ofi.env.SlashCmdList.PLUSONE("wishlist update")
	advance(30)
	eq(rai.ns.Wishlist.info().entries, 8, "/po wishlist update shares a new import")
	so = newClient("So", "Cial", { db = soDB })
	advance(60)
	eq(so.ns.Wishlist.info() and so.ns.Wishlist.info().entries, 8, "logging in later catches up on the newest wishlists")
	ofi.env.SlashCmdList.PLUSONE("wishlist update")
	check(printedContains(ofi, "already up to date"), "updating again with nothing new changes nothing")

	-- Someone else's raid shared their TMB data through Gargul.
	G.DB = { TMB = tmb({ ["30001"] = {
		{ character = "stran-ger", prio = 1, type = 2 }, { character = "oth-er", prio = 1, type = 2 },
		{ character = "rai-der", prio = 5, type = 2 },
	} }) }
	ofi.ns.Wishlist.updateFromGargul()
	advance(30)
	check(printedContains(ofi, "Only 1 of the 3 players in the TMB data are in your guild"), "another guild's list isn't shared")
	eq(rai.ns.Wishlist.info().entries, 8, "and the guild keeps its own")

	-- Lists from someone who can't change +1s are ignored.
	local fake = "rai der|" .. mem.ns.base36(30001) .. "=1.1"
	local h = mem.ns.base36(mem.ns.hash(fake))
	mem.ns.Sync.send("L", table.concat({ mem.ns.base36(mem.env.GetServerTime() + 100), "mem ber", "", h, fake }, "~"), "GUILD")
	advance(10)
	eq(rai.ns.Wishlist.info().entries, 8, "a member can't push their own wishlists")

	-- Room for a whole raid's lists in one message.
	local big = {}
	for item = 1, 40 do
		big[19000 + item * 7] = {}
		for p = 1, 30 do table.insert(big[19000 + item * 7], { key = ("player%02d long"):format(p), order = (p + item) % 25 + 1 }) end
	end
	local body = ofi.ns.Wishlist.encode(big)
	check(#body < 150 * 220 - 200, ("1200 wishes fit in one message (%d bytes)"):format(#body))
	local back, n = ofi.ns.Wishlist.decode(body)
	eq(n, 1200, "and decode back the same")
	eq(back[19007][1].order, 1, "in list order")

	disband("raidW")
	advance(2)
end

print("-- loot sessions")
do
	-- A corpse with items: { itemID, name, quality }.
	local function corpse(list, opts)
		lastCorpse = lastCorpse + 1
		local guid = "Creature-0-0-0-0-" .. lastCorpse
		local x = { slots = {} }
		for i, it in ipairs(list) do
			local q = it[3] or 4
			x.slots[i] = { id = it[1], name = it[2], quality = q,
				link = ("|cnIQ%d:|Hitem:%d::::|h[%s]|h|r"):format(q, it[1], it[2]) }
		end
		for k, v in pairs(opts or {}) do x[k] = v end
		corpses[guid] = x
		return guid
	end
	local function entryOf(itemID)
		local found
		for _, e in ipairs(ofi.ns.Session.items()) do if e.itemID == itemID then found = e end end
		return found
	end
	local function has(c, itemID)
		for _, id in pairs(c.bag) do if id == itemID then return true end end
		return false
	end
	local function logged(c, key, itemID)
		for _, x in ipairs(c.ns.Ledger.loot(key)) do if x.i == itemID then return x end end
		return nil
	end
	local function lastRaid(text) return (ofi.raidChat[#ofi.raidChat] or ""):find(text, 1, true) ~= nil end
	if not rai.online then
		local db = rai.env.PlusOneDB
		clients["rai der"] = nil
		rai = newClient("Rai", "Der", { db = db })
		advance(30)
	end

	-- Guild groups only.
	makeGroup("pugL", { "ofi cer", "out sider" }, true, "ofi cer")
	advance(2)
	ofi.ns.Session.start()
	check(printedContains(ofi, "Loot sessions are for guild groups only"), "no loot session with pugs in the group")
	check(not ofi.ns.Session.active(), "(none started)")
	disband("pugL")
	advance(2)

	local raiders = { boa, rai, mem, so }
	makeGroup("raidL", { "ofi cer", "boa woa", "rai der", "mem ber", "so cial" }, true, "ofi cer")
	advance(5)
	ofi.ns.Raid.choose(true)
	advance(2)
	boa.ns.Session.start()
	check(printedContains(boa, "Ask the group leader to set it"), "without master loot, only the leader can start one")
	check(not boa.ns.Session.active(), "(boa didn't)")
	mem.ns.Session.start()
	check(printedContains(mem, "Only those who can change +1s can run a loot session"), "and only someone who can change +1s")
	mem.ns.Sync.send("S", "fakeid~mem ber~~2", "RAID")
	advance(2)
	check(not rai.ns.Session.active(), "a member's session is ignored")

	-- Rai has a change the loot master never saw.
	local hidden = { ty = "A", id = rai.ns.Ledger.newId(), t = rai.ns.now(), by = "Boa Woa", p = "Mem Ber", k = "O", d = 1 }
	check(rai.ns.Ledger.insert(hidden), "(a change only Rai has)")
	check(not ofi.ns.Ledger.has(hidden.id), "(the loot master doesn't have it)")

	-- The leader starts one: PlusOne makes them the master looter.
	ofi.ns.Session.start("so cial")
	check(not ofi.ns.Session.active(), "(it switches to master loot first)")
	advance(3)
	check(ofi.ns.Raid.isMasterLooter(), "the leader becomes the master looter")
	eq(groups.raidL.threshold, nil, "the loot threshold is left alone")
	check(ofi.ns.Session.isLootMaster(), "and the session starts")
	check(printedContains(ofi, "Roll calls go out as raid warnings"), "saying the roll calls go out as raid warnings")
	advance(3)
	local everyone = true
	for _, c in ipairs(raiders) do everyone = everyone and c.ns.Session.active() and c.ns.Session.info().ml == "ofi cer" end
	check(everyone, "everyone's PlusOne knows about it")
	check(printedContains(rai, "Ofi Cer started a loot session"), "and tells them how to roll")
	eq(rai.ns.Session.disenchanter(), "so cial", "everyone knows the disenchanter")
	check(ofi.ns.Sync.groupCheck() and ofi.ns.Sync.groupCheck().state ~= "done", "starting it checks the raid's +1 data")
	advance(45)
	check(ofi.ns.Ledger.has(hidden.id), "the check pulls in a change a raider has and the loot master doesn't")
	local gc = ofi.ns.Sync.groupCheck()
	check(gc.state == "done" and gc.gained == 1 and #gc.differ == 0, "then the raid's data matches")
	check(printedContains(ofi, "Got 1 change from the raid that you didn't have"), "the loot master is told what came in")
	check(printedContains(ofi, "Your +1 data matches the raid's (4 others with PlusOne)"), "and that it matches now")
	check(boa.ns.Ledger.has(hidden.id) and so.ns.Ledger.has(hidden.id), "the rest of the raid gets it too")
	-- A raider whose data still differs after syncing: the loot master is warned.
	local realDigest = mem.ns.Ledger.digest
	mem.ns.Ledger.digest = function() return 999999, 12345 end
	ofi.ns.Sync.checkGroup()
	advance(45)
	gc = ofi.ns.Sync.groupCheck()
	check(gc.state == "done" and #gc.differ == 1 and gc.differ[1].name == "Mem Ber", "a raider whose data still differs is listed")
	check(printedContains(ofi, "Your +1 data still differs from Mem Ber"), "and the loot master is warned")
	ofi.ns.LootWindow.show()
	check(ofi.env.PlusOneLootFrame.status:GetText():find("Data differs from 1 raider", 1, true) ~= nil, "the loot window shows it")
	mem.ns.Ledger.digest = realDigest
	mem.ns.Sync.hello()
	advance(3)
	eq(#ofi.ns.Sync.groupCheck().differ, 0, "once they catch up, the warning goes")
	check(ofi.env.PlusOneLootFrame.status:GetText():find("Loot session:", 1, true) ~= nil, "(back to the usual status)")
	ofi.ns.LootWindow.hide()
	mem.ns.Sync.send("S", "fakeid~mem ber~~2", "RAID")
	advance(2)
	eq(rai.ns.Session.info().ml, "ofi cer", "a member's fake session doesn't replace the real one")

	-- Trash dies. Looting the corpse puts everything the game master-loots on the list.
	local trash = corpse({ { 31001, "Cloak of Sessions" }, { 31009, "Green Thing", 2 }, { 31002, "Ring of Dust", 3 },
		{ 31008, "Grey Thing", 0 } })
	ofi.openLoot(trash)
	advance(1)
	local cloak, ring, green = entryOf(31001), entryOf(31002), entryOf(31009)
	check(cloak ~= nil and cloak.state == "corpse", "an epic goes on the list")
	check(ring ~= nil and green ~= nil, "and so do rares and uncommons")
	check(entryOf(31008) == nil, "but not what's under the loot threshold")
	check(ofi.env.PlusOneLootFrame and ofi.env.PlusOneLootFrame:IsShown(), "the loot window opens by itself")
	ofi.closeLoot()
	ofi.openLoot(trash)
	eq(#ofi.ns.Session.items(), 3, "looting the corpse again doesn't add them twice")
	check(not mem.env.PlusOneLootFrame or not mem.env.PlusOneLootFrame:IsShown(), "raiders don't get the loot window")

	-- Roll it off, all in the loot window.
	local LW = ofi.env.PlusOneLootFrame
	local P = LW.panel
	local function tickPlus(box)
		box:SetChecked(not box:GetChecked())
		box._scripts.OnClick(box)
	end
	local function chatSince(n, text)
		for i = n + 1, #ofi.raidChat do if ofi.raidChat[i]:find(text, 1, true) then return true end end
		return false
	end
	ofi.ns.LootWindow.select(cloak)
	eq(ofi.ns.LootWindow.selected(), cloak, "picking an item shows it on the right of the loot window")
	check(P.rollBtn:IsShown() and P.rollBtn:GetText() == "Start roll", "with Start roll")
	local chat0 = #ofi.raidChat
	ofi.ns.RollWindow.hide()
	P.rollBtn:Click()
	check(chatSince(chat0, "You have 30 seconds to roll on"), "rolls open with a raid warning and 30 seconds")
	eq(ofi.chatDist, "RAID_WARNING", "(as a raid warning)")
	eq(P.rollBtn:GetText(), "Stop roll", "the button turns into Stop roll")
	check(not (ofi.env.PlusOneRollFrame and ofi.env.PlusOneRollFrame:IsShown()), "the rolls are in the loot window, not a second window")
	for _, c in ipairs(raiders) do c.fire("CHAT_MSG_RAID_WARNING", ofi.raidChat[chat0 + 1], "Ofi Cer") end
	check(mem.env.PlusOneRollPopup and mem.env.PlusOneRollPopup:IsShown(), "raiders get the roll window, even with Gargul installed")
	local pop = rai.env.PlusOneRollPopup
	check(pop.msLine:GetText():find("in line", 1, true) ~= nil, "it says where you stand for main spec")
	check(pop.osLine:GetText():find("after main spec", 1, true) ~= nil, "and for off spec")
	check(pop.status:GetText():find("30s left", 1, true) ~= nil and pop.status:GetText():find("Ofi Cer", 1, true) ~= nil,
		"who called it and the time left")
	check(P.answers:GetText():find("Waiting on 4", 1, true) ~= nil, "the loot master sees who hasn't answered")
	check(not ofi.ns.Session.give(cloak, "boa woa", "M", true, "pick") and printedContains(ofi, "Rolls are still open for"),
		"nothing is handed out while its rolls are open")
	rai.env.PlusOneRollPopup.ms:Click()
	boa.env.PlusOneRollPopup.os:Click()
	so.env.PlusOneRollPopup.pass:Click()
	advance(1)
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 55 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 90 (1-99)")
	check(P.answers:GetText():find("Rolled 2", 1, true) ~= nil and P.answers:GetText():find("Passed 1", 1, true) ~= nil,
		"rolls and passes are counted")
	check(P.answers:GetText():find("Waiting on 1: Mem Ber", 1, true) ~= nil, "and it names who it's still waiting on")
	mem.env.PlusOneRollPopup.pass:Click()
	advance(1)
	check(P.answers:GetText():find("Everyone has answered", 1, true) ~= nil, "once everyone has, it says so")
	advance(30)
	check(chatSince(chat0, "5 seconds left to roll!"), "the last seconds are counted down")
	check(chatSince(chat0, "Stop your rolls!"), "the roll closes with Stop your rolls!")
	check(lastRaid("Rai Der wins") and lastRaid("MS 55") and not lastRaid("PlusOne"), "then the raid is told who's first, without a PlusOne label")
	eq(cloak.state, "rolled", "the item is rolled")
	local ms0 = counts(ofi, "Rai Der")
	check(P.plusRow:IsShown() and not P.plusMS:GetChecked() and not P.plusOS:GetChecked(),
		"the loot window offers MS +1 and OS +1 for the winner, nothing ticked")
	tickPlus(P.plusOS)
	tickPlus(P.plusMS)
	check(P.plusMS:GetChecked() and not P.plusOS:GetChecked(), "only one of them can be ticked")
	check(LW.award:IsShown() and LW.award:IsEnabled(), "Award is ready")
	LW.award:Click()
	advance(1)
	check(has(rai, 31001), "Award gives it to the winner straight from the corpse")
	eq(ofi.gave[#ofi.gave] and ofi.gave[#ofi.gave].i, 3, "(to the right player)")
	eq(counts(ofi, "Rai Der"), ms0 + 1, "with an MS +1 when MS +1 is ticked")
	check(logged(ofi, "rai der", 31001) ~= nil, "and in the loot log")
	check(lastRaid("Rai Der won") and lastRaid("with 55 (MS +1)."), "the raid is told who won, with their roll and +1")
	eq(cloak.state, "given", "it's done")
	local nextUp = ofi.ns.LootWindow.selected()
	check(nextUp ~= nil and nextUp ~= cloak and not nextUp.done, "the loot window moves on to the next item")

	-- A recipe or a quest item: nothing ticked, no +1. Stopped early.
	local questCorpse = corpse({ { 31021, "Pattern: Something Nice", 4 } })
	ofi.openLoot(questCorpse)
	local recipe = entryOf(31021)
	ofi.ns.LootWindow.select(recipe)
	P.rollBtn:Click()
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 40 (1-100)")
	advance(2)
	chat0 = #ofi.raidChat
	P.rollBtn:Click()
	check(chatSince(chat0, "Stop your rolls!") and recipe.state == "rolled", "Stop roll ends the roll early")
	check(lastRaid("Rai Der wins"), "and the raid is told who's first")
	advance(30)
	check(not chatSince(chat0, "seconds left"), "no countdown after it was stopped")
	check(not P.plusMS:GetChecked() and not P.plusOS:GetChecked(), "the +1 boxes start unticked for every item")
	local raiMSq, raiOSq = counts(ofi, "Rai Der")
	LW.award:Click()
	advance(1)
	check(has(rai, 31021), "the winner gets it")
	local m3, o3 = counts(ofi, "Rai Der")
	check(m3 == raiMSq and o3 == raiOSq, "with nothing ticked, no +1")
	local q = logged(ofi, "rai der", 31021)
	check(q ~= nil and q.d == 0, "it's in the loot log without a +1")
	check(lastRaid("Rai Der won") and lastRaid("with 40.") and not lastRaid("+1"), "the raid is told, without a +1")
	ofi.closeLoot()
	ofi.openLoot(trash)

	-- Nobody wants it: the disenchanter, from the same window.
	ofi.ns.LootWindow.select(ring)
	P.rollBtn:Click()
	check(not ofi.ns.Session.roll(green) and printedContains(ofi, "Rolls are still open for"), "one roll at a time")
	advance(31)
	check(lastRaid("Nobody rolled on"), "nobody rolling is announced too")
	local deMS, deOS = counts(ofi, "So Cial")
	check(LW.de:IsShown() and LW.de:IsEnabled(), "Disenchant is ready")
	LW.de:Click()
	advance(1)
	check(has(so, 31002), "it goes to the disenchanter")
	local m2, o2 = counts(ofi, "So Cial")
	check(m2 == deMS and o2 == deOS, "without a +1")
	local de = logged(ofi, "so cial", 31002)
	check(de ~= nil and ofi.ns.Ledger.isDisenchant(de), "logged as disenchanted")
	advance(5)
	local deOnRai = logged(rai, "so cial", 31002)
	check(deOnRai ~= nil and rai.ns.Ledger.isDisenchant(deOnRai), "everyone's loot log shows it as disenchanted")

	-- A tie for first: only the tied players roll again.
	ofi.ns.Raid.choose(false)
	advance(2)
	local tieCorpse = corpse({ { 31030, "Trinket of Ties" } })
	ofi.openLoot(tieCorpse)
	local trinket = entryOf(31030)
	ofi.ns.Session.roll(trinket)
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 77 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 77 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Mem Ber rolls 20 (1-100)")
	ofi.ns.Session.stopRoll(trinket)
	check(lastRaid("is a tie between"), "a tie for first is announced")
	check(P.reroll:IsShown(), "and Reroll tie shows up")
	check(LW.award:IsEnabled(), "(Award still works, if you'd rather pick)")
	for _, c in ipairs(raiders) do c.ns.RollPopup.close() end
	chat0 = #ofi.raidChat
	P.reroll:Click()
	advance(1)
	check(chatSince(chat0, "roll again (15 seconds)"), "the raid is told who rerolls")
	for _, c in ipairs(raiders) do c.fire("CHAT_MSG_RAID_WARNING", ofi.raidChat[chat0 + 1], "Ofi Cer") end
	check(rai.env.PlusOneRollPopup:IsShown() and rai.ns.RollPopup.current().reroll == "M", "the tied players get the roll window again")
	check(rai.env.PlusOneRollPopup.plus:GetText():find("You tied for first", 1, true) ~= nil, "saying why")
	check(not mem.env.PlusOneRollPopup:IsShown() and not so.env.PlusOneRollPopup:IsShown(), "nobody else gets it")
	check(P.answers:GetText():find("Waiting on 2", 1, true) ~= nil, "the loot master waits on the tied players only")
	rai.env.PlusOneRollPopup.ms:Click()
	eq(rai.rolls[#rai.rolls], "1-100", "they reroll in the range they tied in")
	ofi.fire("CHAT_MSG_SYSTEM", "Mem Ber rolls 99 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 30 (1-100)")
	boa.env.PlusOneRollPopup.pass:Click()
	advance(1)
	check(P.answers:GetText():find("Everyone has answered", 1, true) ~= nil, "passing on a reroll counts as an answer")
	advance(15)
	check(lastRaid("Rai Der wins") and lastRaid("reroll 30"), "the reroll decides it")
	local tr = ofi.ns.Session.ranked(trinket)
	check(tr[1].key == "rai der" and tr[2].key == "boa woa", "the higher reroll wins, though Boa rolled first")
	check(tr[3].key == "mem ber" and tr[3].reroll == nil, "Mem wasn't in the tie, so Mem's roll during the reroll doesn't count")
	LW.award:Click()
	advance(1)
	check(has(rai, 31030), "(awarded)")
	ofi.ns.Raid.choose(true)
	advance(2)

	-- Two of the same item: the second goes to the runner-up from the same rolls.
	ofi.closeLoot()
	local twins = corpse({ { 31040, "Twin Blade" }, { 31040, "Twin Blade" } })
	ofi.openLoot(twins)
	local copies = {}
	for _, e in ipairs(ofi.ns.Session.items()) do if e.itemID == 31040 then copies[#copies + 1] = e end end
	eq(#copies, 2, "both copies are listed")
	ofi.ns.Session.roll(copies[1])
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 80 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "Mem Ber rolls 60 (1-100)")
	ofi.ns.Session.stopRoll(copies[1])
	local twinList = ofi.ns.Session.ranked(copies[1])
	local firstKey, secondKey = twinList[1].key, twinList[2].key
	LW.award:Click()
	advance(1)
	check(has(firstKey == "boa woa" and boa or mem, 31040), "the first copy goes to the winner")
	check(copies[2].rolls == copies[1].rolls and copies[2].state == "rolled", "the second copy takes the same rolls")
	eq(ofi.ns.Session.ranked(copies[2])[1].key, secondKey, "without the winner, so the runner-up is first")
	check(lastRaid("is next in line"), "the raid is told who's next")
	eq(ofi.ns.LootWindow.selected(), copies[2], "and the loot window shows the second copy")
	LW.award:Click()
	advance(1)
	check(has(secondKey == "boa woa" and boa or mem, 31040), "the second copy goes to the runner-up")
	ofi.closeLoot()

	-- Rolls typed by hand, as from someone without PlusOne: /roll, /roll 100, /roll 99.
	local handCorpse = corpse({ { 31050, "Staff of Typing" } })
	ofi.openLoot(handCorpse)
	local staff = entryOf(31050)
	ofi.ns.Session.roll(staff)
	ofi.fire("CHAT_MSG_SYSTEM", "Mem Ber rolls 12 (1-100)")
	ofi.fire("CHAT_MSG_SYSTEM", "So Cial rolls 70 (1-99)")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 40 (1-50)")
	local typed = ofi.ns.Session.ranked(staff)
	check(typed[1].key == "mem ber" and typed[1].kind == "M", "/roll and /roll 100 count as main spec")
	check(typed[2].key == "so cial" and typed[2].kind == "O", "/roll 99 counts as off spec")
	check(typed[3].key == "boa woa" and typed[3].kind == nil, "another range is listed last and doesn't win")
	check(P.answers:GetText():find("Rolled 3", 1, true) ~= nil, "typed rolls count as answers")
	ofi.ns.Session.stopRoll(staff)
	check(lastRaid("Mem Ber wins"), "and the raid is told who's first")
	advance(45)
	check(not printedContains(ofi, "haven't awarded it yet"), "(no reminder for a minute)")
	advance(30)
	check(printedContains(ofi, "Mem Ber won") and printedContains(ofi, "but you haven't awarded it yet!"),
		"won but not awarded after a minute: the loot master gets a reminder")
	ofi.closeLoot()

	-- Quiet raid chat: only the roll call, a tie reroll and who won.
	local qcfg = {}
	for k, v in pairs(ofi.ns.Ledger.config()) do qcfg[k] = v end
	qcfg.quiet = true
	check(ofi.ns.Actions.saveConfig(qcfg), "(an officer turns on quiet raid chat)")
	advance(3)
	check(rai.ns.quietChat() and ofi.ns.quietChat(), "the setting reaches everyone")
	local quietCorpse = corpse({ { 31070, "Ring of Silence" } })
	ofi.openLoot(quietCorpse)
	local qring = entryOf(31070)
	for _, c in ipairs(raiders) do c.ns.RollPopup.close() end
	chat0 = #ofi.raidChat
	ofi.ns.Session.roll(qring)
	check(chatSince(chat0, "You have 30 seconds to roll on"), "quiet: the roll call is still posted")
	for _, c in ipairs(raiders) do c.fire("CHAT_MSG_RAID_WARNING", ofi.raidChat[chat0 + 1], "Ofi Cer") end
	check(rai.env.PlusOneRollPopup:IsShown(), "(raiders get their roll window)")
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 38 (1-100)")
	advance(5)
	ofi.ns.Session.stopRoll(qring)
	advance(1)
	check(not rai.env.PlusOneRollPopup:IsShown(), "stopping early still closes raiders' roll windows, with no Stop your rolls! in chat")
	advance(30)
	eq(#ofi.raidChat, chat0 + 1, "nothing else is posted: no countdown, no Stop your rolls!, no who's first")
	tickPlus(P.plusMS)
	LW.award:Click()
	advance(1)
	check(lastRaid("Rai Der won") and lastRaid("with 38 (MS +1)."), "who won is posted")
	eq(#ofi.raidChat, chat0 + 2, "(and only that)")
	ofi.ns.Actions.adjust("Boa Woa", "M", 1)
	advance(1)
	eq(#ofi.raidChat, chat0 + 2, "quiet: +1 changes aren't posted")
	qcfg.quiet = false
	ofi.ns.Actions.saveConfig(qcfg)
	advance(3)
	ofi.ns.Actions.adjust("Boa Woa", "M", -1)
	advance(1)
	check(lastRaid("Boa Woa MS -1") and lastRaid("Now MS") and not lastRaid("PlusOne"),
		"otherwise +1 changes are posted, without a PlusOne label")
	ofi.closeLoot()

	-- Items a raider can't use: no roll window, and their PlusOne passes for them.
	boa.cantUse = { [31080] = "plate" }
	so.cantUse = { [31080] = "Classes: Warrior, Paladin" }
	mem.uncached = { [31080] = true }
	local plateCorpse = corpse({ { 31080, "Breastplate of Others" } })
	ofi.openLoot(plateCorpse)
	local plate = entryOf(31080)
	for _, c in ipairs(raiders) do c.ns.RollPopup.close() end
	chat0 = #ofi.raidChat
	ofi.ns.Session.roll(plate)
	for _, c in ipairs(raiders) do c.fire("CHAT_MSG_RAID_WARNING", ofi.raidChat[chat0 + 1], "Ofi Cer") end
	advance(1)
	check(not boa.env.PlusOneRollPopup:IsShown(), "no roll window for armor you can't wear")
	check(not so.env.PlusOneRollPopup:IsShown(), "nor for another class's tier token")
	check(rai.env.PlusOneRollPopup:IsShown(), "those who can use it get it")
	check(mem.env.PlusOneRollPopup:IsShown(), "an item the game hasn't loaded yet shows for now")
	check(P.answers:GetText():find("Passed 2", 1, true) ~= nil, "their PlusOne tells the loot master they pass")
	mem.cantUse, mem.uncached = { [31080] = "plate" }, nil
	mem.fire("GET_ITEM_INFO_RECEIVED", 31080, true)
	advance(1)
	check(not mem.env.PlusOneRollPopup:IsShown(), "once it has loaded and they can't use it, it closes")
	check(P.answers:GetText():find("Passed 3", 1, true) ~= nil, "(and passes)")
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 70 (1-100)")
	eq(ofi.ns.Session.ranked(plate)[1].key, "boa woa", "they can still /roll for it themselves")
	ofi.ns.Session.stopRoll(plate)
	local greaves = "|cffa335ee|Hitem:31081::::::::|h[Greaves of Others]|h|r"
	boa.cantUse[31081] = "plate"
	boa.ns.db.settings.skipUnusable = false
	boa.ns.RollPopup.offer(greaves, 30)
	check(boa.env.PlusOneRollPopup:IsShown(), "with Skip items I can't use turned off, it shows anyway")
	boa.ns.RollPopup.close()
	boa.ns.db.settings.skipUnusable = true
	boa.cantUse, so.cantUse, mem.cantUse = nil, nil, nil
	ofi.closeLoot()

	-- Rolled and awarded away from the corpse: handed out once the corpse is opened again.
	local farCorpse = corpse({ { 31090, "Axe of Distance" } })
	ofi.openLoot(farCorpse)
	local axe = entryOf(31090)
	ofi.closeLoot()
	ofi.ns.Session.roll(axe)
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 66 (1-100)")
	ofi.ns.Session.stopRoll(axe)
	local axeChat = #ofi.raidChat
	local raiAxe = counts(ofi, "Rai Der")
	ofi.ns.LootWindow.select(axe)
	tickPlus(P.plusMS)
	LW.award:Click()
	advance(1)
	eq(axe.state, "waiting", "awarded away from the corpse, it waits for the corpse to be opened")
	check(not has(rai, 31090), "(not handed out yet)")
	LW.award:Click()
	advance(75)
	check(printedContains(ofi, "Rai Der won") and printedContains(ofi, "but it's still on the corpse: loot it to hand it out!"),
		"awarded but the corpse wasn't looted: the loot master gets a reminder")
	ofi.openLoot(farCorpse)
	advance(2)
	check(has(rai, 31090) and axe.state == "given", "opening the corpse again hands it out")
	eq(counts(ofi, "Rai Der"), raiAxe + 1, "with one +1, even after clicking Award twice")
	local wonLines = 0
	for i = axeChat + 1, #ofi.raidChat do if ofi.raidChat[i]:find(" won ", 1, true) then wonLines = wonLines + 1 end end
	eq(wonLines, 1, "and one award line in chat")
	local reminders = 0
	for _, line in ipairs(ofi.printed) do if line:find("Axe of Distance", 1, true) and line:find("still on the corpse", 1, true) then reminders = reminders + 1 end end
	advance(300)
	local after = 0
	for _, line in ipairs(ofi.printed) do if line:find("Axe of Distance", 1, true) and line:find("still on the corpse", 1, true) then after = after + 1 end end
	eq(after, reminders, "no more reminders once it's handed out")

	-- The game refuses a raid warning: the roll call goes to raid chat instead.
	ofi.refuseRaidWarnings = true
	local rwCorpse = corpse({ { 31091, "Shield of Refusal" } })
	ofi.openLoot(rwCorpse)
	chat0 = #ofi.raidChat
	ofi.ns.Session.roll(entryOf(31091))
	check(chatSince(chat0, "You have 30 seconds to roll on") and ofi.chatDist == "RAID", "refused as a raid warning, the roll call goes to raid chat")
	check(printedContains(ofi, "The game wouldn't post a raid warning"), "and the loot master is told why")
	ofi.ns.Session.stopRoll(entryOf(31091))
	ofi.refuseRaidWarnings = nil
	ofi.closeLoot()
	ofi.closeLoot()
	ofi.openLoot(trash)

	-- Straight to the disenchanter from the loot window, without a roll.
	local deRow
	for _, r in ipairs(ofi.ns.LootWindow.rows()) do if r.kind == "item" and r.e == green then deRow = r end end
	check(deRow ~= nil, "the loot window lists the item")
	ofi.ns.Session.give(green, "so cial", nil, false, "de")
	advance(1)
	check(has(so, 31009) and green.state == "disenchanted", "DE without rolling")

	-- Bags full: nothing is logged and the item stays.
	local boss = corpse({ { 31007, "Bracers of Silence" }, { 31003, "Belt of Waiting" } }, { firstNames = true })
	ofi.openLoot(boss)
	local bracers, belt = entryOf(31007), entryOf(31003)
	local boaMS = counts(ofi, "Boa Woa")
	ofi.nextLootError = ofi.env.ERR_LOOT_MASTER_INV_FULL
	ofi.ns.Session.give(bracers, "boa woa", "M", true, "pick")
	advance(2)
	check(not has(boa, 31007), "bags full: it stays on the corpse")
	eq(counts(ofi, "Boa Woa"), boaMS, "and no +1 is logged")
	check(printedContains(ofi, "Boa Woa's bags are full"), "the master looter is told why")
	check(not bracers.done and bracers.state ~= "giving", "it can be handed out again")
	ofi.silentLootFailure = true
	ofi.ns.Session.give(bracers, "boa woa", "M", true, "pick")
	advance(2)
	check(printedContains(ofi, "The game didn't hand it out"), "a hand-out that doesn't go through is noticed")
	eq(counts(ofi, "Boa Woa"), boaMS, "(still no +1)")
	ofi.ns.Session.give(bracers, "boa woa", "M", true, "pick")
	advance(1)
	check(has(boa, 31007), "the game naming players by first name only still finds the right one")
	eq(counts(ofi, "Boa Woa"), boaMS + 1, "logged once it's handed out")

	-- Someone the game won't give loot to.
	mem.notCandidate = true
	ofi.ns.Session.give(belt, "mem ber", "M", true, "pick")
	advance(1)
	check(printedContains(ofi, "can't take"), "someone who can't take loot from the corpse doesn't get it")
	check(not belt.done and not has(mem, 31003), "(it stays)")
	mem.notCandidate = false

	-- The loot window closed: the award waits for the corpse.
	ofi.closeLoot()
	local memMS0 = counts(ofi, "Mem Ber")
	ofi.ns.Session.give(belt, "mem ber", "M", true, "pick")
	eq(belt.state, "waiting", "with the corpse closed the award waits")
	check(printedContains(ofi, "Open the loot on the corpse again"), "and the master looter is told to open it")
	eq(counts(ofi, "Mem Ber"), memMS0, "nothing logged yet")
	ofi.openLoot(boss)
	advance(1)
	check(has(mem, 31003), "opening the corpse hands it out")
	eq(counts(ofi, "Mem Ber"), memMS0 + 1, "and logs it")

	-- The slot clears late (or not at all): the loot message is enough.
	local boss2 = corpse({ { 31004, "Helm of Greed" }, { 31005, "Boots of Elsewhere" }, { 31006, "Gloves of Later" } })
	ofi.openLoot(boss2)
	ofi.slowLootEvents = true
	local raiMS0 = counts(ofi, "Rai Der")
	ofi.ns.Session.give(entryOf(31006), "rai der", "M", true, "pick")
	ofi.slowLootEvents = false
	check(entryOf(31006).state == "given" and counts(ofi, "Rai Der") == raiMS0 + 1, "the loot message confirms a hand-out")

	-- The master looter takes one, and awards it later by trade.
	local helm = entryOf(31004)
	local ofiMS, ofiOS = counts(ofi, "Ofi Cer")
	ofi.ns.Session.keep(helm)
	advance(1)
	check(has(ofi, 31004) and helm.state == "kept", "the master looter can take an item themselves")
	local ofiMS2, ofiOS2 = counts(ofi, "Ofi Cer")
	check(ofiMS2 == ofiMS and ofiOS2 == ofiOS and not logged(ofi, "ofi cer", 31004), "(not logged)")
	ofi.closeLoot()
	local raiMS1, raiOS1 = counts(ofi, "Rai Der")
	ofi.ns.Session.roll(helm)
	ofi.fire("CHAT_MSG_SYSTEM", "Rai Der rolls 30 (1-100)")
	advance(31)
	eq(ofi.ns.LootWindow.selected(), helm, "(the loot window shows it)")
	tickPlus(P.plusOS)
	LW.award:Click()
	check(helm.state == "given", "it can be rolled and awarded later")
	local queued
	for _, t in ipairs(ofi.ns.Trade.pending()) do if t.itemID == 31004 and t.to == "rai der" then queued = t end end
	check(queued ~= nil, "awarding it puts it on the trade list")
	local raiMS2, raiOS2 = counts(ofi, "Rai Der")
	check(raiOS2 == raiOS1 + 1 and raiMS2 == raiMS1, "with the +1 that was ticked (OS here, though they rolled MS)")
	ofi.tradeWith = { "Rai", "Der" }
	ofi.env.TradeFrame:Show()
	ofi.fire("TRADE_SHOW")
	advance(1)
	check(ofi.tradeItems[1] ~= nil and ofi.tradeItems[1]:find("item:31004", 1, true) ~= nil, "opening a trade with the winner puts the item in")
	ofi.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	eq(#ofi.ns.Trade.pending(), 0, "once traded, it's off the list")
	check(printedContains(ofi, "Traded"), "and the loot master is told")
	ofi.env.TradeFrame:Hide()
	ofi.tradeWith, ofi.tradeItems = nil, {}

	-- The loot window closes before the game says whether it went through.
	local boss4 = corpse({ { 31012, "Wand of Doubt" }, { 31013, "Orb of Leftovers" } })
	ofi.openLoot(boss4)
	local wand = entryOf(31012)
	local soMS0 = counts(ofi, "So Cial")
	ofi.slowLootEvents, ofi.noLootMessage = true, true
	ofi.ns.Session.give(wand, "so cial", "M", true, "pick")
	ofi.closeLoot()
	ofi.slowLootEvents, ofi.noLootMessage = false, false
	advance(2)
	eq(wand.state, "waiting", "not knowing yet, the item waits")
	ofi.ns.Session.give(wand, "mem ber", "M", true, "pick")
	check(printedContains(ofi, "isn't sure"), "and can't be given to someone else meanwhile")
	ofi.openLoot(boss4)
	advance(1)
	eq(wand.state, "given", "looting the corpse again shows it went through")
	eq(counts(ofi, "So Cial"), soMS0 + 1, "logged for the right player, once")
	check(has(so, 31012) and not has(mem, 31012), "(So Cial has it)")
	-- The corpse's last item: a late loot message settles it.
	local orb = entryOf(31013)
	ofi.slowLootEvents, ofi.noLootMessage = true, true
	ofi.ns.Session.give(orb, "so cial", "M", false, "pick")
	ofi.closeLoot()
	ofi.slowLootEvents, ofi.noLootMessage = false, false
	advance(2)
	check(ofi.ns.Session.unsure(orb), "(unsure)")
	ofi.fire("CHAT_MSG_LOOT", "So Cial receives loot: " .. orb.link .. ".")
	eq(orb.state, "given", "a late loot message settles it")
	-- No message at all: the master looter says.
	local boss5 = corpse({ { 31014, "Shard of Silence" } })
	ofi.openLoot(boss5)
	local shard = entryOf(31014)
	ofi.slowLootEvents, ofi.noLootMessage = true, true
	ofi.ns.Session.give(shard, "mem ber", "M", true, "pick")
	ofi.closeLoot()
	ofi.slowLootEvents, ofi.noLootMessage = false, false
	advance(2)
	local memBefore = counts(ofi, "Mem Ber")
	ofi.ns.Session.confirm(shard, true)
	eq(shard.state, "given", "otherwise the master looter can say it went through")
	eq(counts(ofi, "Mem Ber"), memBefore + 1, "and it's logged")

	-- Handed out from the game's own loot window instead.
	ofi.openLoot(boss2)
	local boots = entryOf(31005)
	local raiBefore2 = counts(ofi, "Rai Der")
	ofi.env.GiveMasterLoot(boots.slot, 3)
	advance(1)
	eq(boots.state, "gone", "an item handed out without PlusOne is noticed")
	eq(counts(ofi, "Rai Der"), raiBefore2, "and not logged")
	check(printedContains(ofi, "handed out without PlusOne (to Rai Der)"), "the master looter is told who got it")
	ofi.closeLoot()

	-- The master looter loots items for themselves (to roll and trade later): not awarded.
	local boss6 = corpse({ { 31060, "Gem of Later" }, { 31061, "Idol of Sooner" }, { 31062, "Charm of Elsewhere" } })
	ofi.openLoot(boss6)
	local gem, idol, charm = entryOf(31060), entryOf(31061), entryOf(31062)
	ofi.tradeLeft = { [31060] = "3 hours 40 min", [31061] = "1 hour 5 min" }
	local ofiMS0, ofiOS0 = counts(ofi, "Ofi Cer")
	ofi.env.GiveMasterLoot(gem.slot, 1)
	ofi.env.GiveMasterLoot(idol.slot, 1)
	advance(1)
	check(gem.state == "kept" and not gem.done and idol.state == "kept",
		"an item the master looter loots for themselves isn't awarded: it's in their bags")
	local ofiMS1, ofiOS1 = counts(ofi, "Ofi Cer")
	check(ofiMS1 == ofiMS0 and ofiOS1 == ofiOS0 and not logged(ofi, "ofi cer", 31060), "and nothing is logged")
	check(printedContains(ofi, "is in your bags, not awarded yet"), "the master looter is told")
	ofi.closeLoot()
	local pos = {}
	for i, r in ipairs(ofi.ns.LootWindow.rows()) do if r.kind == "item" then pos[r.e] = i end end
	check(pos[charm] < pos[idol] and pos[idol] < pos[gem],
		"the loot window lists what's still on a corpse, then what's in your bags by the time left to trade")
	ofi.ns.LootWindow.select(idol)
	check(P.state:GetText():find("1h 0%dm left to trade") ~= nil, "with the time left to trade")
	check(P.rollBtn:IsShown() and P.rollBtn:GetText() == "Start roll", "it can still be rolled")
	P.rollBtn:Click()
	ofi.fire("CHAT_MSG_SYSTEM", "Boa Woa rolls 60 (1-100)")
	ofi.ns.Session.stopRoll(idol)
	local boaMS6 = counts(ofi, "Boa Woa")
	tickPlus(P.plusMS)
	LW.award:Click()
	check(idol.state == "given" and counts(ofi, "Boa Woa") == boaMS6 + 1, "and awarded later, with its +1 then")
	local idolTrade
	for _, t in ipairs(ofi.ns.Trade.pending()) do if t.itemID == 31061 and t.to == "boa woa" then idolTrade = t end end
	check(idolTrade ~= nil, "it goes on the trade list")
	ofi.ns.Trade.remove(idolTrade)
	ofi.tradeLeft = nil

	-- The master looter reloads in the middle of a session.
	local boss3 = corpse({ { 31011, "Cape of Reloads" } })
	ofi.openLoot(boss3)
	ofi.closeLoot()
	local ofiSaved = ofi.env.PlusOneDB
	logout(ofi)
	ofi = newClient("Ofi", "Cer", { db = ofiSaved, gargul = true, realmSuffix = "Normal" })
	ofi.group = "raidL"
	advance(30)
	check(ofi.ns.Session.isLootMaster(), "after a reload the master looter's session is still running")
	local cape = entryOf(31011)
	check(cape ~= nil and cape.state == "corpse", "with its list")
	local gemAgain = entryOf(31060)
	check(gemAgain ~= nil and gemAgain.state == "kept" and gemAgain.keptAt ~= nil and not gemAgain.done,
		"items in your bags are still listed, not awarded, when they were looted")
	ofi.openLoot(boss3)
	ofi.ns.Session.give(entryOf(31011), "boa woa", "M", false, "pick")
	advance(1)
	check(has(boa, 31011), "and it can still hand items out")
	ofi.closeLoot()

	-- A raider reloads.
	local raiSaved = rai.env.PlusOneDB
	logout(rai)
	rai = newClient("Rai", "Der", { db = raiSaved })
	rai.group = "raidL"
	advance(30)
	check(rai.ns.Session.active() and rai.ns.Session.info().ml == "ofi cer", "after a reload you're back in the session")

	-- Someone else becomes the master looter: the session ends.
	setMasterLooter("raidL", "boa woa")
	advance(3)
	check(not ofi.ns.Session.active(), "the session ends when you're not the master looter any more")
	check(printedContains(ofi, "Still in your bags, not awarded") and printedContains(ofi, "Gem of Later"),
		"the master looter is reminded of what's still in their bags")
	check(printedContains(ofi, "not the master looter any more"), "with a message")
	check(not rai.ns.Session.active(), "for everyone")

	-- Ending a session reaches everyone.
	setMasterLooter("raidL", "ofi cer")
	advance(2)
	ofi.ns.Session.start()
	advance(3)
	check(boa.ns.Session.active(), "(a new one)")
	eq(ofi.ns.Session.disenchanter(), "so cial", "a new session picks last time's disenchanter")
	ofi.ns.Session.stop()
	advance(3)
	check(not boa.ns.Session.active(), "ending the session reaches everyone")
	check(printedContains(boa, "Ofi Cer ended the loot session"), "with a message")

	-- No disenchanter yet: Start session asks who disenchants.
	ofi.ns.db.settings.lastDE = nil
	ofi.ns.LootWindow.show()
	local LWs = ofi.env.PlusOneLootFrame
	ofi.menu = nil
	LWs.toggle:Click()
	check(not ofi.ns.Session.active() and ofi.menu and ofi.menu:find("Who disenchants?") ~= nil,
		"Start session asks who disenchants first")
	ofi.menu:pick("Boa Woa")
	advance(3)
	check(ofi.ns.Session.active() and ofi.ns.Session.disenchanter() == "boa woa", "then starts with them")
	check(ofi.env.PlusOneLootButton.glow:IsShown(), "the loot session button glows while the session runs")
	eq(rai.ns.Session.disenchanter(), "boa woa", "(everyone knows)")
	eq(ofi.ns.db.settings.lastDE, "boa woa", "and remembers them for next time")
	ofi.ns.Session.stop()
	advance(3)

	check(not ofi.env.PlusOneLootButton.glow:IsShown(), "and stops when it ends")
	ofi.ns.Session.start()
	advance(3)
	check(ofi.ns.Session.active() and ofi.ns.Session.disenchanter() == "boa woa", "(a session with last time's disenchanter)")
	ofi.menu = nil
	ofi.env.PlusOneLootButton:Click("RightButton")
	check(ofi.menu and ofi.menu:find("End") == nil and ofi.menu:find("Start") == nil,
		"the loot session button can't start or end a session, so a stray click can't end one")
	ofi.ns.Session.stop()
	advance(3)

	ofi.ns.LootWindow.hide()
	disband("raidL")
	advance(2)
end

print("-- minimap and loot session buttons")
do
	local function shown(c, name) return c.env[name] ~= nil and c.env[name]:IsShown() end
	check(shown(ofi, "PlusOneMinimapButton") and shown(mem, "PlusOneMinimapButton"), "everyone gets a minimap button")
	if ofi.env.PlusOneFrame then ofi.env.PlusOneFrame:Hide() end
	ofi.env.PlusOneMinimapButton:Click("LeftButton")
	check(shown(ofi, "PlusOneFrame"), "left-click opens PlusOne")
	ofi.env.PlusOneMinimapButton:Click("LeftButton")
	check(not ofi.env.PlusOneFrame:IsShown(), "and closes it")
	check(shown(ofi, "PlusOneLootButton"), "officers get the floating loot session button")
	check(not shown(mem, "PlusOneLootButton"), "members don't")
	ofi.ns.LootWindow.hide()
	ofi.env.PlusOneLootButton:Click("LeftButton")
	check(ofi.env.PlusOneLootFrame:IsShown(), "left-clicking it opens the loot window")
	ofi.env.PlusOneLootButton:Click("LeftButton")
	check(not ofi.env.PlusOneLootFrame:IsShown(), "and closes it")

	ofi.menu = nil
	ofi.env.PlusOneMinimapButton:Click("RightButton")
	check(ofi.menu and ofi.menu:find("Hide the loot session button") ~= nil, "the minimap button's menu can hide the loot session button")
	ofi.menu:pick("Hide the loot session button")
	check(not shown(ofi, "PlusOneLootButton"), "(hidden)")
	ofi.env.PlusOneMinimapButton:Click("RightButton")
	ofi.menu:pick("Show the loot session button")
	check(shown(ofi, "PlusOneLootButton"), "and show it again")
	mem.menu = nil
	mem.env.PlusOneMinimapButton:Click("RightButton")
	check(mem.menu and mem.menu:find("loot session button") == nil, "members' menu doesn't offer it")
	ofi.env.PlusOneLootButton:Click("RightButton")
	ofi.menu:pick("Hide this button")
	check(not shown(ofi, "PlusOneLootButton") and ofi.ns.db.ui.lootButton.hidden, "the button can hide itself, and stays hidden")
	ofi.env.SlashCmdList.PLUSONE("lootbutton")
	check(shown(ofi, "PlusOneLootButton"), "/po lootbutton brings it back")

	ofi.env.PlusOneMinimapButton:Click("RightButton")
	ofi.menu:pick("Hide this minimap button")
	check(not shown(ofi, "PlusOneMinimapButton") and printedContains(ofi, "/po minimap"), "the minimap button can be hidden, saying how to get it back")
	ofi.env.SlashCmdList.PLUSONE("minimap")
	check(shown(ofi, "PlusOneMinimapButton"), "/po minimap brings it back")
	local mm = ofi.env.PlusOneMinimapButton
	function ofi.env.Minimap:GetCenter() return 100, 100 end
	function ofi.env.Minimap:GetEffectiveScale() return 1 end
	ofi.env.GetCursorPosition = function() return 100, 180 end
	mm._scripts.OnDragStart(mm)
	mm._scripts.OnUpdate(mm, 0.1)
	mm._scripts.OnDragStop(mm)
	eq(math.floor(ofi.ns.db.ui.minimap.angle + 0.5), 90, "dragging moves it around the minimap, and it stays there")
	check(mm._scripts.OnUpdate == nil, "(and stops following the mouse when you let go)")
end

print("-- TMB import")
do
	local JSON = '{"wishlists":{"30001":["rai-der|1|2|0","boa-woa|2|2|0","mem-ber(OS)|1|2|0","ofi-cer|1|1|0"],"30002":["boa-woa|1|2|0","stran-ger|1|2|0"]},"groups":{"0":"Main"},"notes":{}}'
	local PACKED = "eJw9jkEKwyAURO8yqxYUvnbnHUoXXZYsTGsSofEXtWQRvXuJNFnOMO8xKxafprdPOcGsuBCRgnkgWi9fLhZVdCEI9Gzlwrbof57dLHsXT7f7+djw4OWzMaoQOtFserPt9L5MOdogx8PfVYEx8vfTThAMrtYHVIHA2W1lrT/ISDWQ"
	local data = ofi.ns.TMB.decode(PACKED)
	check(type(data) == "table" and type(data.wishlists) == "table", "TMB's compressed export is read (base64, zlib, JSON)")
	local items, n = ofi.ns.TMB.wishlists(data)
	eq(n, 4, "wishlist entries only: off-spec wishes and officer prio are left out")
	eq(items[30001][1].key == "rai der" and items[30001][1].order or (items[30001][2] and items[30001][2].order), 1, "with each player's place on their list")
	local plain = ofi.ns.TMB.decode(JSON)
	check(plain and plain.groups and plain.groups["0"] == "Main", "the plain JSON export works too")
	local old = ofi.ns.TMB.decode('{"wishlists":{"30001":["rai-der|x|3|x|2|x|0"]}}')
	local oi = ofi.ns.TMB.wishlists(old)
	eq(oi[30001] and oi[30001][1].order, 3, "and the old format, with more parts")
	local bad, err = ofi.ns.TMB.decode("not an export")
	check(bad == nil and err:find("isn't a TMB export", 1, true) ~= nil, "anything else is refused with a reason")
	eq(ofi.ns.TMB.json('{"a":"\\u00e9\\n","b":[1,2.5,-3e2,true,false,null]}').a, "\195\169\n", "JSON strings with escapes")

	check(not mem.ns.TMB.import(PACKED), "members can't import")
	ofi.env.SlashCmdList.PLUSONE("tmb")
	check(ofi.env.PlusOneTMBImportFrame and ofi.env.PlusOneTMBImportFrame:IsShown(), "/po tmb opens the paste window")
	ofi.env.PlusOneTMBImportFrame.edit:GetEditBox():SetText(PACKED)
	for _, f in ipairs(ofi.frames) do
		if f._text == "Import" and f:IsShown() and f._scripts.OnClick then f._scripts.OnClick(f) end
	end
	advance(30)
	check(not ofi.env.PlusOneTMBImportFrame:IsShown(), "Import closes it")
	check(printedContains(ofi, "Shared TMB wishlists with the guild: 4 entries from 3 players"), "and shares the wishlists")
	eq(rai.ns.Wishlist.info().entries, 4, "everyone has the imported wishlists")
	eq(rai.ns.Wishlist.order("rai der", 30001), 1, "Rai is #1 for the cloak now")
end

print("-- wishlists switched off")
do
	local function tabShown(c, i) return rawget(c.env.PlusOneFrame, "Tabs")[i]:IsShown() end
	local function findFrame(c, kind, text)
		for _, f in ipairs(c.frames) do
			local t = f._kind == "CheckButton" and f.Text and f.Text:GetText() or f._text
			if f._kind == kind and t == text and f:IsShown() then return f end
		end
		return nil
	end
	makeGroup("raidOff", { "ofi cer", "rai der", "boa woa", "mem ber", "so cial" }, true, "ofi cer")
	setMasterLooter("raidOff", "ofi cer")
	advance(5)
	ofi.ns.Raid.choose(true)
	advance(3)
	local LINK = "|cnIQ4:|Hitem:30001::::|h[Cloak]|h|r"
	-- Someone with no more MS +1s than Rai, who rolls higher.
	local rival, rivalMS
	for _, k in ipairs({ "boa woa", "mem ber", "so cial" }) do
		local ms = ofi.ns.Ledger.counts(k)
		if not rivalMS or ms < rivalMS then rival, rivalMS = k, ms end
	end
	check(rivalMS <= ofi.ns.Ledger.counts("rai der"), "(a rival with no more MS +1s than Rai)")
	local function firstFor()
		ofi.ns.Rolls.start(LINK, "test")
		ofi.ns.Rolls.add("Rai Der", 10, 1, 100)
		ofi.ns.Rolls.add(ofi.ns.UI.nameOf(rival), 90, 1, 100)
		local first = ofi.ns.Rolls.ranked()[1]
		ofi.ns.Rolls.stop()
		ofi.ns.Rolls.clear()
		return first and first.key
	end
	check(rai.ns.Wishlist.enabled(), "wishlists are on to start with")
	eq(firstFor(), "rai der", "(Rai's wishlist puts a low roll first)")

	-- An officer turns them off in Settings.
	ofi.ns.UI.show()
	ofi.ns.UI.selectTab("settings")
	local box = findFrame(ofi, "CheckButton", "Use TMB wishlists")
	check(box ~= nil and box:GetChecked(), "Settings has Use TMB wishlists, ticked")
	box:SetChecked(false)
	box._scripts.OnClick(box)
	local save = findFrame(ofi, "Button", "Save")
	save._scripts.OnClick(save)
	advance(5)
	check(not rai.ns.Wishlist.enabled() and not mem.ns.Wishlist.enabled(), "turning it off reaches everyone")
	eq(rai.ns.Wishlist.order("rai der", 30001), nil, "wishlists no longer count")
	eq(firstFor(), rival, "rolls are ranked by +1s and the roll only")
	eq(#rai.ns.Wishlist.line(30001), 0, "nobody is in line (no tooltip lines)")
	rai.ns.RollPopup.open(LINK, 20)
	local pop = rai.env.PlusOneRollPopup
	check(pop.wish == nil and pop.msLine ~= nil and pop.osLine ~= nil, "the roll window drops the wishlist line")
	rai.ns.RollPopup.close()
	rai.ns.UI.show()
	rai.ns.UI.selectTab("wishlists")
	check(not tabShown(rai, 3), "the Wishlists tab is hidden")
	local histPoints = rawget(rai.env.PlusOneFrame, "Tabs")[4]._points or {}
	check(histPoints[#histPoints] and histPoints[#histPoints][2] == rawget(rai.env.PlusOneFrame, "Tabs")[2],
		"History moves up next to Loot, no gap")
	eq(rai.ns.UI.state.tab, "standings", "and can't be opened")
	rai.ns.UI.showWishlists()
	check(printedContains(rai, "turned off in the guild settings"), "/po wishlist says why")
	check(not ofi.ns.TMB.import('{"wishlists":{"30002":["rai-der|1|2|0"]}}'), "a TMB import isn't shared")
	check(printedContains(ofi, "TMB wishlists are turned off"), "(with the reason)")
	eq(ofi.ns.Wishlist.updateFromGargul(true), false, "nor an import in Gargul")
	eq(rai.ns.Wishlist.info().entries, 4, "the lists are kept")

	-- And on again.
	ofi.ns.UI.selectTab("settings")
	box = findFrame(ofi, "CheckButton", "Use TMB wishlists")
	check(box ~= nil and not box:GetChecked(), "(unticked now)")
	box:SetChecked(true)
	box._scripts.OnClick(box)
	save = findFrame(ofi, "Button", "Save")
	save._scripts.OnClick(save)
	advance(5)
	check(rai.ns.Wishlist.enabled(), "turned back on")
	eq(rai.ns.Wishlist.order("rai der", 30001), 1, "the same lists count again")
	eq(firstFor(), "rai der", "(wishlist first again)")
	rai.ns.UI.refresh()
	check(tabShown(rai, 3), "and the tab is back")
	eq(rai.ns.Ledger.decodeConfig("r=1;tr=;ms=1-100;os=1-99;q=2").wishlists, true, "settings saved before this switch mean on")
	eq(rai.ns.Ledger.decodeConfig("r=1;tr=;ms=1-100;os=1-99;q=2;wl=1").quiet, false, "settings from before quiet raid chat mean not quiet")
	eq(rai.ns.Ledger.decodeConfig(rai.ns.Ledger.encodeConfig({ rank = 1, trusted = {}, msMin = 1, msMax = 100, osMin = 1, osMax = 99,
		quality = 2, wishlists = true, quiet = true })).quiet, true, "quiet raid chat is saved with the guild settings")
	ofi.env.PlusOneFrame:Hide()
	rai.env.PlusOneFrame:Hide()
	disband("raidOff")
	advance(2)
end

print("-- data export and import")
do
	local function findButton(c, text)
		for _, f in ipairs(c.frames) do
			if f._kind == "Button" and f._text == text and f:IsShown() and f._scripts.OnClick then return f end
		end
		return nil
	end
	-- The loot master has a change nobody else saw (made while alone).
	local lonely = { ty = "A", id = ofi.ns.Ledger.newId(), t = ofi.ns.now(), by = "Ofi Cer", p = "Rai Der", k = "O", d = 1,
		i = 31555, n = "raid while the others were offline" }
	check(ofi.ns.Ledger.insert(lonely), "(a change only the loot master has)")
	check(not boa.ns.Ledger.has(lonely.id), "(boa doesn't have it)")

	-- Export from the Data tab.
	ofi.ns.UI.show()
	ofi.ns.UI.selectTab("data")
	eq(ofi.ns.UI.state.tab, "data", "officers can open the Data tab")
	local create = findButton(ofi, "Create export")
	check(create ~= nil, "it has Create export")
	create._scripts.OnClick(create)
	local text, n = ofi.ns.Transfer.export()
	check(text:find("^PlusOne data from Ofi Cer") ~= nil and text:find("PLUSONE1:", 1, true) ~= nil, "the export is one block of text")
	local stored = 0
	for _ in pairs(ofi.ns.Ledger.data().entries) do stored = stored + 1 end
	local inside = ofi.ns.Transfer.read(text)
	check(n == stored and #inside.lines == stored, "with every change the loot master has")
	local r0, err0 = mem.ns.Transfer.import(text)
	check(not r0 and err0:find("Only those who can change", 1, true) ~= nil, "a member can't import, even a good export")
	local outText = ofi.ns.UI.page("data").out:GetText() or ""
	check(outText:find("PLUSONE1:", 1, true) ~= nil, "Create export puts it in the box, ready to copy")

	-- Import on another officer's PlusOne, even after a chat window wrapped it.
	local wrapped = text:gsub("(" .. ("."):rep(70) .. ")", "%1\n")
	local _, raiOS = counts(boa, "Rai Der")
	boa.ns.UI.show()
	boa.ns.UI.selectTab("data")
	local dataPage = boa.ns.UI.page("data")
	dataPage.inBox:SetText(wrapped)
	dataPage.import._scripts.OnClick(dataPage.import)
	check(boa.ns.Ledger.has(lonely.id), "importing adds the change boa didn't have, with the same ID")
	local _, raiOS2 = counts(boa, "Rai Der")
	eq(raiOS2, raiOS + 1, "and it counts")
	check(printedContains(boa, "Added 1 change from Ofi Cer's export"), "boa is told what came in")
	local again = boa.ns.Transfer.import(text)
	check(again and again.added == 0 and again.have == n, "importing twice adds nothing")
	check(boa.ns.Transfer.describe(again):find("Nothing new", 1, true) ~= nil, "(and says so)")
	advance(90)
	eq(digest(boa), digest(ofi), "syncing with the loot master later doubles nothing")
	advance(26 * 60)   -- by the next round of hellos at the latest
	check(rai.ns.Ledger.has(lonely.id) and so.ns.Ledger.has(lonely.id), "the rest of the guild gets it by syncing")
	advance(1800)
	check(mem.ns.Ledger.has(lonely.id) and digest(mem) == digest(ofi), "everyone, at the latest at their regular sync")

	-- What isn't taken.
	local cut = text:sub(1, #text - 40)
	local r, err = boa.ns.Transfer.import(cut)
	check(not r and err:find("cut off", 1, true) ~= nil, "a cut-off export is refused")
	r, err = boa.ns.Transfer.import("hello there")
	check(not r and err:find("isn't a PlusOne data export", 1, true) ~= nil, "so is any other text")
	local LD = boa.env.LibStub("LibDeflate")
	local function pack(body) return "PLUSONE1:" .. LD:EncodeForPrint(LD:CompressDeflate(body)) end
	r, err = boa.ns.Transfer.import(pack(boa.ns.Sync.tag() .. "~Ofi Cer~0~2\n" .. ofi.ns.Ledger.allEncoded()[1]))
	check(not r and err:find("cut off", 1, true) ~= nil, "an export missing some of its changes is refused")
	r, err = boa.ns.Transfer.import(pack("othertag~Some One~0~0\n"))
	check(not r and err:find("another guild", 1, true) ~= nil, "an export from another guild is refused")
	local fake = boa.ns.Ledger.encode({ ty = "A", id = boa.ns.Ledger.newId(), t = boa.ns.now(), by = "Pu Gger",
		p = "Rai Der", k = "M", d = 5 })
	r = boa.ns.Transfer.import(pack(boa.ns.Sync.tag() .. "~Pu Gger~0~1\n" .. fake))
	check(r and r.added == 0 and r.refused == 1, "a change not made by an officer is left out")
	check(boa.ns.Transfer.describe(r):find("wasn't made by an officer", 1, true) ~= nil, "(and the officer is told)")
	ofi.env.PlusOneFrame:Hide()
	boa.env.PlusOneFrame:Hide()
end

print("-- a new member starts at the guild's median +1s")
do
	ofi.ns.Actions.reset("*", "median test")
	advance(3)
	-- Raider ranks and up: Boa 1/0 (GM), Ofi 0/0 (Officer), Rai 3/2. The trial rank (Member, just
	-- below Raider): Mem 4/1, Trus 10/9 (level 30 doesn't matter). So 2/0 is a Social: an alt rank.
	for _, x in ipairs({ { "Boa Woa", 1, 0 }, { "Rai Der", 3, 2 }, { "Mem Ber", 4, 1 }, { "So Cial", 2, 0 }, { "Trus Ted", 10, 9 } }) do
		ofi.ns.Actions.adjust(x[1], "M", x[2], { silent = true })
		if x[3] > 0 then ofi.ns.Actions.adjust(x[1], "O", x[3], { silent = true }) end
	end
	roster["trus ted"].level = 30
	addMember("Fresh", "Face", 4, "PALADIN")
	ofi.env.C_GuildInfo.GuildRoster()
	advance(3)
	ofi.ns.Actions.adjust("Fresh Face", "M", 1, { silent = true })   -- won something as a trial
	advance(3)
	local medMS, medOS, n = ofi.ns.UI.guildMedian("fresh face")
	eq(n, 5, "the median is taken from raiders and trials, with or without +1s (not alts, not the newcomer)")
	eq(medMS, 3, "MS: 0, 1, 3, 4, 10 -> 3")
	eq(medOS, 1, "OS: 0, 0, 1, 2, 9 -> 1")
	ofi.ns.Actions.adjust("Ofi Cer", "O", 1, { silent = true })
	advance(3)
	eq(select(2, ofi.ns.UI.guildMedian("fresh face")), 1, "OS: 0, 1, 1, 2, 9 -> 1")
	ofi.ns.Actions.adjust("Ofi Cer", "O", -1, { silent = true })
	ofi.ns.Actions.adjust("Ofi Cer", "M", 2, { silent = true })
	advance(3)
	eq(select(1, ofi.ns.UI.guildMedian("boa woa")), 4, "an even number: MS 2, 3, 4, 10 -> 3.5, rounded up to 4")
	ofi.ns.Actions.adjust("Ofi Cer", "M", -2, { silent = true })
	advance(3)
	ofi.popup = nil
	ofi.ns.UI.playerMenu(ofi.env.UIParent, "fresh face")
	check(ofi.menu and ofi.menu:find("Bring up to the guild median...") ~= nil, "officers get it in the Standings right-click menu")
	ofi.menu:pick("Bring up to the guild median...")
	local p = ofi.popup
	check(p and p.which == "PLUSONE_MEDIAN", "it asks first")
	local text = p and p.text or ""
	check(text:find("MS +3, OS +1", 1, true) and text:find("5 raiders and trials", 1, true), "showing the guild median and where it's from")
	check(text:find("Fresh Face has MS +1, OS +0", 1, true) and text:find("Give Fresh Face MS +2 and OS +1?", 1, true),
		"what they have, and what they'd get to reach it")
	local said = #ofi.raidChat
	local realInRaid = ofi.ns.inRaid
	ofi.ns.inRaid = function() return true end   -- would a +1 be announced right now? yes
	ofi.env.StaticPopupDialogs.PLUSONE_MEDIAN.OnAccept(p, p.data)
	ofi.ns.inRaid = realInRaid
	advance(3)
	eq(counts(boa, "Fresh Face"), 3, "Give tops up their MS +1s to the median, for everyone")
	eq(select(2, counts(boa, "Fresh Face")), 1, "and their OS +1s")
	eq(#ofi.raidChat, said, "without announcing it in raid chat")
	check(printedContains(ofi, "Fresh Face now has MS +3, OS +1."), "and says where they're at")
	local noted = false
	for _, e in ipairs(ofi.ns.Ledger.history and ofi.ns.Ledger.history("fresh face") or {}) do
		if (e.n or ""):find("guild median", 1, true) then noted = true end
	end
	if ofi.ns.Ledger.history then check(noted, "History says why") end
	ofi.popup = nil
	ofi.ns.UI.offerMedian("fresh face")
	check(ofi.popup == nil and printedContains(ofi, "already has the guild median or more"), "asking again: they're there already")
	mem.popup, mem.printed = nil, {}
	mem.ns.UI.offerMedian("fresh face")
	check(mem.popup == nil and printedContains(mem, "Only officers can change +1s."), "only officers can")
	ofi.ns.Actions.reset("*", "median test, again")
	advance(3)
	roster["trus ted"].level = nil
end

print("-- rank priority: raiders, then trials, then alts")
do
	-- Ranks here: Guild Master 0 (Boa), Officer 1 (Ofi), Raider 2 (Rai), Member 3 (Mem, Trus), Social 4 (So).
	local draft = { }
	ofi.menu = nil
	ofi.ns.UI.rankPrioMenu(ofi.env.UIParent, draft)
	ofi.menu:pick("Turn on")
	local m = draft.rankPrio
	check(m and m[0] == 1 and m[1] == 1 and m[2] == 1, "turning it on: Raider and every rank above it (GM, officers) start as raiders")
	check(m and m[3] == 2, "the rank just below Raider (Member here) as trials, when no rank is called Trial")
	check(m and m[4] == 3, "and the ranks below that as alts")
	ofi.menu = nil
	ofi.ns.UI.rankPrioMenu(ofi.env.UIParent, draft)
	check(ofi.menu:find("Guild Master: Raider") and ofi.menu:find("Officer: Raider") and ofi.menu:find("Member: Trial")
		and ofi.menu:find("Social: Alt"), "each rank is listed with what it counts as")
	ofi.menu:find("Officer: Raider"):pick("Alt")
	ofi.menu = nil
	ofi.ns.UI.rankPrioMenu(ofi.env.UIParent, draft)
	check(ofi.menu:find("Officer: Alt") ~= nil, "the menu shows the change")
	check(draft.rankPrio[3] == 2 and draft.rankPrio[1] == 3, "any rank can be set as a raider, trial or alt, officers too")
	local cfg = ofi.ns.Ledger.config()
	local new = {}
	for k, v in pairs(cfg) do new[k] = v end
	new.rankPrio = draft.rankPrio
	check(ofi.ns.Actions.saveConfig(new) ~= nil, "saved with the guild settings")
	advance(5)
	local bm = boa.ns.Ledger.config().rankPrio
	check(bm and bm[0] == 1 and bm[1] == 3 and bm[2] == 1 and bm[3] == 2 and bm[4] == 3, "and the rest of the guild has it")
	local _, _, nPrio = ofi.ns.UI.guildMedian("fresh face")
	eq(nPrio, 4, "the guild median follows the setting: the officer set as an alt is left out (Boa, Rai, Mem, Trus)")
	local enc = ofi.ns.Ledger.encodeConfig(new)
	check(enc:find(";rp=13123", 1, true) ~= nil, "stored as one digit per rank")
	local off = {}
	for k, v in pairs(new) do off[k] = v end
	off.rankPrio = nil
	check(not ofi.ns.Ledger.encodeConfig(off):find("rp=", 1, true), "and left out when it's off, so older versions read the settings as before")
	check(ofi.ns.Ledger.decodeConfig("r=1;rp=9x").rankPrio == nil, "a garbled setting is ignored")

	local function roll(key, name, kind, n, order) return { key = key, name = name, kind = kind, roll = n, order = order } end
	local session = { rolls = {
		["rai der"] = roll("rai der", "Rai Der", "M", 20, 1),        -- raider
		["mem ber"] = roll("mem ber", "Mem Ber", "M", 90, 2),        -- trial
		["so cial"] = roll("so cial", "So Cial", "M", 99, 3),        -- alt
		["ofi cer"] = roll("ofi cer", "Ofi Cer", "M", 98, 4),        -- an officer counted as an alt
		["boa woa"] = roll("boa woa", "Boa Woa", "O", 100, 5),       -- the GM, off spec
	} }
	ofi.ns.Actions.adjust("Rai Der", "M", 3, { silent = true })
	advance(3)
	check(ofi.ns.Raid.counting(), "(this raid counts +1s)")
	local order = {}
	for _, r in ipairs(ofi.ns.Rolls.ranked(session)) do order[#order + 1] = r.name end
	eq(table.concat(order, ", "), "Rai Der, Mem Ber, So Cial, Ofi Cer, Boa Woa",
		"main spec: the raider (even with 3 +1s and a 20), then the trial, then alts by roll; off spec last")
	local ranked = ofi.ns.Rolls.ranked(session)
	eq(ofi.ns.Rolls.tierName(ranked[1]), nil, "raiders get no label")
	eq(ofi.ns.Rolls.tierName(ranked[2]), "Trial", "trials are labelled")
	eq(ofi.ns.Rolls.tierName(ranked[4]), "Alt", "and so are alts, officers included")
	local realInGroup, realInRaid, realKeys = ofi.ns.inGroup, ofi.ns.inRaid, ofi.ns.Guild.groupKeys
	ofi.ns.inGroup = function() return true end
	ofi.ns.inRaid = function() return true end
	ofi.ns.Guild.groupKeys = function() return { ["rai der"] = "Rai Der", ["mem ber"] = "Mem Ber", ["so cial"] = "So Cial" } end
	ofi.ns.RollWindow.postRanking(ranked, "[Thing]")
	check(ofi.raidChat[#ofi.raidChat]:find("2) Mem Ber (Trial) 90", 1, true) ~= nil, "Post to raid says why the trial is behind")
	eq(select(1, ofi.ns.Rolls.standing("mem ber", nil, "M")), 2, "the roll window's place in line counts rank too: the trial is 2nd")
	eq(select(1, ofi.ns.Rolls.standing("so cial", nil, "M")), 3, "the alt 3rd")
	ofi.ns.Guild.groupKeys = realKeys
	ofi.ns.inRaid = realInRaid
	local realCounting = ofi.ns.Raid.counting
	ofi.ns.Raid.counting = function() return false end
	order = {}
	for _, r in ipairs(ofi.ns.Rolls.ranked(session)) do order[#order + 1] = r.name end
	eq(table.concat(order, ", "), "So Cial, Ofi Cer, Mem Ber, Rai Der, Boa Woa", "in a raid that doesn't count +1s, rank doesn't count either")
	ofi.ns.Raid.counting = realCounting
	ofi.ns.inGroup = realInGroup
	new.rankPrio = nil
	ofi.ns.Actions.saveConfig(new)
	advance(5)
	check(boa.ns.Ledger.config().rankPrio == nil, "turned off again")
end

print(("\n%d passed, %d failed. %d addon messages, %d bytes, %d note writes."):format(passed, failed, server.sent, server.bytes, server.noteWrites))
os.exit(failed == 0 and 0 or 1)
