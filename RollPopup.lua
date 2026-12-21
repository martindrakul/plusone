-- The roll window raiders get: when an item goes up for rolls, guild members get a
-- window with the item, the time left, their +1s, where they stand for main and off
-- spec, and Main spec / Off spec / Pass buttons, so nobody has to remember which
-- /roll range is which. Pass tells the loot master. A tie for first opens it again
-- for the tied players only. People with Gargul or LootReserve get those addons' roll
-- windows instead, except in a PlusOne loot session (/po buttons).

local _, ns = ...

local RollPopup = {}
ns.RollPopup = RollPopup

local frame
local current           -- { link, itemID, started, seconds, expires, preview }
local answered = {}     -- item link -> until when we ignore repeats of that roll call

local NO_TIMER_SECONDS = 60   -- how long it stays up when the call doesn't say
local OTHER_ROLLERS = { "Gargul", "LootReserve" }

local MODES = {
	{ "auto", "Unless I have Gargul or LootReserve" },
	{ "always", "Always" },
	{ "never", "Never" },
}

local LINK = "|c[^|]*|Hitem:[^|]+|h%[[^%]]*%]|h|r"
local BARE_LINK = "|Hitem:[^|]+|h%[[^%]]*%]|h"

-- Lines that link an item without asking anyone to roll on it.
local NOT_A_CALL = {
	"award", "congrat", "winner", "%f[%a]won%f[%A]", "%f[%a]wins%f[%A]", "goes to",
	"stop your rolls", "disenchant", "ranking", "nobody rolled", "next in line", "tie between",
	"now ms %+", "seconds left",
}

---------------------------------------------------------------------- who gets it

function RollPopup.mode()
	return ns.db and ns.db.settings.rollButtons or "auto"
end

function RollPopup.modeText(mode)
	for _, m in ipairs(MODES) do if m[1] == (mode or RollPopup.mode()) then return m[2] end end
	return "?"
end

-- The name of an installed addon that shows its own roll buttons, if any.
function RollPopup.otherRoller()
	local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	for _, name in ipairs(OTHER_ROLLERS) do
		if loaded and loaded(name) then return name end
		if type(_G[name]) == "table" then return name end
	end
	return nil
end

function RollPopup.wanted()
	if not ns.db then return false end
	local mode = RollPopup.mode()
	if mode == "never" then return false end
	-- In a PlusOne loot session, PlusOne runs the rolls: Gargul's window won't come.
	if mode == "auto" and RollPopup.otherRoller() and not ns.Session.active() then return false end
	if not ns.Ledger.ready() or not ns.inGroup() then return false end
	return ns.Guild.isGuildGroup()
end

function RollPopup.setMode(mode)
	if not ns.db then return end
	ns.db.settings.rollButtons = mode
	if mode == "never" then RollPopup.close() end
	ns.fire("PLUSONE_SETTINGS")
end

---------------------------------------------------------------------- reading chat

local function wordIn(text, word)
	local start = 1
	while true do
		local s, e = text:find(word, start, true)
		if not s then return false end
		local before = s > 1 and text:sub(s - 1, s - 1) or ""
		local after = text:sub(e + 1, e + 1)
		if not before:match("%w") and not after:match("%w") then return true end
		start = e + 1
	end
end

-- "Reroll [item] Boa and Rai" or "[item] to Boa" is about someone, not a call for everyone.
local function mentionsGroupMember(text)
	for key in pairs(ns.Guild.groupKeys()) do
		local first = key:match("^(%S+)")
		if first and #first >= 3 and wordIn(text, first) then return true end
	end
	return false
end

-- Is this line someone opening rolls on an item? Returns the item link, and the
-- seconds allowed when the line says (Gargul does).
function RollPopup.parseCall(msg)
	if not ns.readable(msg) then return nil end
	local links = {}
	for l in msg:gmatch(LINK) do links[#links + 1] = l end
	local rest = msg:gsub(LINK, " ")
	for l in rest:gmatch(BARE_LINK) do links[#links + 1] = l end
	rest = rest:gsub(BARE_LINK, " ")
	if #links ~= 1 then return nil end   -- none, or a list of drops
	local link = links[1]

	-- Gargul: "You have 30 seconds to roll on [item]", sometimes with " - note" after.
	local seconds = tonumber(msg:match("You have (%d+) seconds to roll on "))
	if seconds then return link, seconds end

	local text = rest:lower()
	if text:find("^%s*plusone") then return nil end   -- a ranking posted from the roll window
	for _, pattern in ipairs(NOT_A_CALL) do
		if text:find(pattern) then return nil end
	end
	if mentionsGroupMember(text) then return nil end
	local asks = text:find("%f[%a]roll")
		or (text:find("%f[%a]ms%f[%A]") and text:find("%f[%a]os%f[%A]"))
	if not asks then return nil end
	return link, nil
end

function RollPopup.isStop(msg)
	if not ns.readable(msg) then return false end
	local text = msg:lower()
	return text:find("stop your rolls", 1, true) ~= nil or text:find("stop rolling", 1, true) ~= nil
end

local function isLooter(sender)
	local key = ns.key(sender)
	if ns.Session.isLootMasterKey(key) then return true end
	local unit = ns.Raid.masterLooterUnit()
	return key ~= nil and unit ~= nil and ns.key(ns.unitName(unit)) == key
end

-- trusted: raid warnings and the leader's lines. Plain raid and party chat only
-- counts from the master looter.
local function heard(msg, sender, trusted)
	if not ns.readable(msg) or not ns.readable(sender) then return end
	if ns.key(sender) == ns.myKey() then return end
	if not trusted and not isLooter(sender) then return end
	if RollPopup.isStop(msg) then
		answered = {}
		RollPopup.close()
		return
	end
	local link, seconds = RollPopup.parseCall(msg)
	if link then RollPopup.offer(link, seconds, ns.displayName(sender) or sender) end
end

---------------------------------------------------------------------- items we can't use

local function isRed(c)
	if not c then return false end
	local r, g, b = c.r, c.g, c.b
	if r == nil and c.GetRGB then r, g, b = c:GetRGB() end
	return type(r) == "number" and r > 0.9 and g < 0.3 and b < 0.3
end

-- Can we use this item? The game writes what stops us in red in its tooltip: an armor
-- type we can't wear (Plate), a weapon we can't use, another class's tier token
-- ("Classes: ..."), a level or profession we don't have. Returns false for those,
-- true when it's fine, nil when the game hasn't loaded the item yet.
function RollPopup.usable(link)
	if not link or not (C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return true end
	local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
	if not ok or not data or not data.lines or #data.lines < 2 then return nil end
	for _, line in ipairs(data.lines) do
		local left = type(line.leftText) == "string" and ns.readable(line.leftText) and line.leftText ~= ""
		local right = type(line.rightText) == "string" and ns.readable(line.rightText) and line.rightText ~= ""
		if (left and isRed(line.leftColor)) or (right and isRed(line.rightColor)) then return false end
	end
	return true
end

function RollPopup.skipsUnusable()
	return ns.db and ns.db.settings.skipUnusable ~= false
end

-- No roll window for an item we can't use. In a loot session, tell the loot master
-- we pass, so they aren't left waiting on us.
local function skipUnusable(link, seconds)
	answered[link] = GetTime() + (seconds or NO_TIMER_SECONDS)
	if ns.Session.active() and not ns.Session.isLootMaster() then
		ns.Session.sendPass(ns.Rolls.itemIDFromLink(link))
	end
end

---------------------------------------------------------------------- the frame

local function quality(itemID, link)
	local q = itemID and C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
	return q or tonumber(link and link:match("|cnIQ(%d)")) or 4
end

local function qualityHex(q, link)
	local c = ColorManager and ColorManager.GetColorDataForItemQuality and ColorManager.GetColorDataForItemQuality(q)
	c = c or (ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q])
	if c and c.r then return ("%02x%02x%02x"):format(c.r * 255, c.g * 255, c.b * 255) end
	return (link and link:match("^|cff(%x%x%x%x%x%x)")) or "a335ee"
end

local function ranges(kind)
	local cfg = ns.Ledger.config()
	if kind == "M" then return cfg.msMin, cfg.msMax end
	return cfg.osMin, cfg.osMax
end

local function savePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.ui.rollPopup = { point = point, relPoint = relPoint, x = x, y = y }
end

local function showModeMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Show these roll buttons")
		for _, m in ipairs(MODES) do
			root:CreateRadio(m[2], function(v) return RollPopup.mode() == v end, function(v)
				RollPopup.setMode(v)
				ns.print("Roll buttons: " .. RollPopup.modeText(v) .. ".")
			end, m[1])
		end
		root:CreateDivider()
		root:CreateCheckbox("Skip items I can't use", function() return RollPopup.skipsUnusable() end, function()
			ns.db.settings.skipUnusable = not RollPopup.skipsUnusable()
			ns.fire("PLUSONE_SETTINGS")
		end)
	end)
end

local WIDTH = 340
local LABEL_W = 78
local ROWS = 4

local function rollButton(kind, text)
	local b = ns.UI.button(frame, text, 106, function() RollPopup.choose(kind) end)
	ns.UI.tooltip(b, function(tt)
		local c = current
		if kind == "P" then
			tt:AddLine("Pass")
			tt:AddLine("You don't want it. The loot master sees that you passed.", 1, 1, 1, true)
		else
			local k = (c and c.reroll) or kind
			local lo, hi = ranges(k)
			tt:AddLine(c and c.reroll and "Roll again" or ns.kindLabel(k))
			tt:AddLine(("Rolls %d-%d."):format(lo, hi), 1, 1, 1)
			if k == "M" and c and not c.reroll and ns.Raid.counting() then
				local order = ns.Wishlist.order(ns.myKey(), c.itemID)
				if order then
					tt:AddLine(("It's #%d on your wishlist, so your main spec roll goes ahead of anyone without it."):format(order), 1, 0.82, 0, true)
				end
			end
		end
		tt:AddLine("Right-click the window to choose when it shows up.", 0.5, 0.5, 0.5, true)
	end)
	return b
end

local function build()
	frame = CreateFrame("Frame", "PlusOneRollPopup", UIParent, "ButtonFrameTemplate")
	frame:SetSize(WIDTH, 200)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	frame:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then showModeMenu(self) end
	end)
	frame:SetScript("OnHide", function() current = nil end)
	local pos = ns.db.ui.rollPopup
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 260)
	end
	frame:Hide()

	-- The portrait is the item: hover for its tooltip, shift-click to link it.
	frame.item = CreateFrame("Button", nil, frame)
	frame.item:SetPoint("TOPLEFT", -4, 6)
	frame.item:SetSize(58, 58)
	frame.item:SetFrameLevel(frame:GetFrameLevel() + 500)
	frame.item:SetScript("OnEnter", function(self)
		if not current then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink(current.itemID and ("item:" .. current.itemID) or current.link)
		GameTooltip:Show()
	end)
	frame.item:SetScript("OnLeave", function() GameTooltip:Hide() end)
	frame.item:SetScript("OnClick", function()
		if current and HandleModifiedItemClick then HandleModifiedItemClick(current.link) end
	end)

	-- Under the title: what this is, and the time left.
	frame.status = ns.UI.label(frame, "GameFontHighlightSmall")
	frame.status:SetPoint("TOPLEFT", 64, -30)
	frame.status:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
	frame.timer = CreateFrame("StatusBar", nil, frame)
	frame.timer:SetPoint("TOPLEFT", 64, -46)
	frame.timer:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
	frame.timer:SetHeight(10)
	frame.timer:SetStatusBarTexture("Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar")
	frame.timer:SetStatusBarColor(1, 0.82, 0)
	local timerBg = frame.timer:CreateTexture(nil, "BACKGROUND")
	timerBg:SetAllPoints()
	timerBg:SetColorTexture(0, 0, 0, 0.6)

	-- Label and value rows in the inset; values wrap instead of being cut off.
	frame.labels, frame.values = {}, {}
	for i = 1, ROWS do
		local l = frame.Inset:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		l:SetJustifyH("LEFT")
		l:SetWidth(LABEL_W)
		local v = frame.Inset:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		v:SetJustifyH("LEFT")
		v:SetJustifyV("TOP")
		v:SetWordWrap(true)
		v:SetWidth(WIDTH - LABEL_W - 40)
		if i == 1 then
			v:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", LABEL_W + 14, -10)
		else
			v:SetPoint("TOPLEFT", frame.values[i - 1], "BOTTOMLEFT", 0, -6)
		end
		l:SetPoint("TOPLEFT", v, "TOPLEFT", -LABEL_W - 4, 0)
		frame.labels[i], frame.values[i] = l, v
	end
	frame.plus, frame.wish, frame.msLine, frame.osLine = frame.values[1], frame.values[2], frame.values[3], frame.values[4]

	frame.ms = rollButton("M", "Main spec")
	frame.ms:SetPoint("BOTTOMLEFT", 6, 4)
	frame.os = rollButton("O", "Off spec")
	frame.os:SetPoint("LEFT", frame.ms, "RIGHT", 2, 0)
	frame.pass = rollButton("P", "Pass")
	frame.pass:SetPoint("BOTTOMRIGHT", -6, 4)

	frame:SetScript("OnUpdate", function(self, elapsed)
		if not current then return end
		local left = current.expires - GetTime()
		if left <= 0 then
			RollPopup.close()
			return
		end
		self.tick = (self.tick or 0) + elapsed
		if self.tick < 0.2 then return end
		self.tick = 0
		if current.seconds then frame.timer:SetValue(left) end
		RollPopup.refreshStatus()
	end)
end

local function ordinal(n)
	local last2, last = n % 100, n % 10
	if last2 < 11 or last2 > 13 then
		if last == 1 then return n .. "st" end
		if last == 2 then return n .. "nd" end
		if last == 3 then return n .. "rd" end
	end
	return n .. "th"
end

-- "2nd in line" or "3rd in line, tied with 2: the roll decides".
function RollPopup.standingText(kind)
	local place, level = ns.Rolls.standing(ns.myKey(), current and current.itemID, kind)
	local text = ("%s in line"):format(ordinal(place))
	if level > 0 then text = text .. (", tied with %d: the roll decides"):format(level) end
	return text
end

function RollPopup.refreshStatus()
	if not frame or not current then return end
	local who = current.fromName and ("from " .. current.fromName) or ""
	local what = current.reroll and "|cffff4040Tie for first: roll again|r" or "Roll for this item"
	if current.preview then what = "Preview: the buttons don't roll" end
	local left = current.seconds and ("   |cffffffff%ds left|r"):format(math.max(0, math.ceil(current.expires - GetTime()))) or ""
	frame.status:SetText(("%s %s%s"):format(what, who ~= "" and ("|cff999999" .. who .. "|r") or "", left))
end

function RollPopup.refresh()
	if not frame or not current then return end
	local c = current
	local q = quality(c.itemID, c.link)
	frame:SetPortraitToAsset(ns.UI.itemIcon(c.itemID) or 134400)
	frame:SetTitle(("|cff%s%s|r"):format(qualityHex(q, c.link), c.link:match("|h%[(.-)%]|h") or "Item"))
	RollPopup.refreshStatus()

	local rows = {}
	if c.reroll then
		local lo, hi = ranges(c.reroll)
		rows[#rows + 1] = { "Tie", ("You tied for first with %s. Roll again (%d-%d): the higher reroll wins it."):format(ns.kindLabel(c.reroll), lo, hi) }
	elseif ns.Raid.counting() then
		local ms, os = ns.Ledger.counts(ns.myKey())
		rows[#rows + 1] = { "Your +1s", ("MS +%d     OS +%d"):format(ms, os) }
		if ns.Wishlist.enabled() then
			local order = c.itemID and ns.Wishlist.order(ns.myKey(), c.itemID)
			rows[#rows + 1] = { "Wishlist", order and ("|cffffd100#%d on your list:|r your main spec roll goes first"):format(order)
				or "|cff999999Not on your list|r" }
		end
		rows[#rows + 1] = { "Main spec", RollPopup.standingText("M") }
		rows[#rows + 1] = { "Off spec", RollPopup.standingText("O") .. " |cff999999(after main spec)|r" }
	else
		rows[#rows + 1] = { "Your +1s", "|cff999999Not counted in this raid|r" }
		rows[#rows + 1] = { "Who wins", "Main spec first, then the highest roll." }
	end
	local height = 0
	for i = 1, ROWS do
		local r = rows[i]
		frame.labels[i]:SetText(r and r[1] or "")
		frame.values[i]:SetText(r and r[2] or "")
		frame.labels[i]:SetShown(r ~= nil)
		frame.values[i]:SetShown(r ~= nil)
		if r then height = height + math.max(14, frame.values[i]:GetStringHeight() or 14) + 6 end
	end
	-- The rows by what they say: +1s, wishlist, main spec, off spec.
	frame.plus, frame.wish, frame.msLine, frame.osLine = nil, nil, nil, nil
	for i, r in ipairs(rows) do
		if r[1] == "Your +1s" or r[1] == "Tie" then frame.plus = frame.values[i] end
		if r[1] == "Wishlist" then frame.wish = frame.values[i] end
		if r[1] == "Main spec" or r[1] == "Who wins" then frame.msLine = frame.values[i] end
		if r[1] == "Off spec" then frame.osLine = frame.values[i] end
	end
	-- Title and timer, the rows, then the buttons.
	frame:SetHeight(60 + 10 + height + 8 + 30)

	frame.timer:SetShown(c.seconds ~= nil)
	if c.seconds then
		frame.timer:SetMinMaxValues(0, c.seconds)
		frame.timer:SetValue(math.max(0, c.expires - GetTime()))
	end
	if c.reroll then
		local lo, hi = ranges(c.reroll)
		frame.ms:SetText(("Roll again (%d-%d)"):format(lo, hi))
		frame.ms:SetWidth(160)
		frame.os:Hide()
	else
		frame.ms:SetText("Main spec")
		frame.ms:SetWidth(106)
		frame.os:Show()
	end
end

---------------------------------------------------------------------- showing and answering

function RollPopup.open(link, seconds, preview, opts)
	if not ns.db then return end
	if not frame then build() end
	local now = GetTime()
	opts = opts or {}
	current = {
		link = link, itemID = ns.Rolls.itemIDFromLink(link), started = now,
		seconds = seconds, expires = now + (seconds or NO_TIMER_SECONDS), preview = preview,
		reroll = opts.reroll, fromName = opts.fromName,
	}
	frame:Show()
	RollPopup.refresh()
	PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
end

-- A roll call was heard: show the buttons, unless it repeats one already up or
-- already answered (Gargul's warning plus the loot master's own, say).
function RollPopup.offer(link, seconds, fromName)
	if not RollPopup.wanted() then return false end
	local now = GetTime()
	if answered[link] and now < answered[link] then return false end
	if current and not current.preview and current.link == link and now - current.started < 20 then
		if seconds and not current.seconds then
			current.seconds, current.expires = seconds, now + seconds
			RollPopup.refresh()
		end
		return true
	end
	if RollPopup.skipsUnusable() and RollPopup.usable(link) == false then
		skipUnusable(link, seconds)
		return false
	end
	RollPopup.open(link, seconds, nil, { fromName = fromName })
	return true
end

-- The loot master says we tied for first: roll again, in the range we rolled.
function RollPopup.reroll(itemID, seconds, kind)
	if not ns.db or not ns.inGroup() then return false end
	local link = ns.itemLink(itemID) or ("|cffa335ee|Hitem:%d::::::::|h[item %d]|h|r"):format(itemID, itemID)
	answered[link] = nil
	local info = ns.Session.info()
	RollPopup.open(link, seconds, nil, { reroll = kind == "O" and "O" or "M", fromName = info and info.mlName })
	return true
end

function RollPopup.choose(kind)
	local c = current
	if not c then return end
	if c.reroll and kind ~= "P" then kind = c.reroll end
	if kind == "M" or kind == "O" then
		local lo, hi = ranges(kind)
		if c.preview then
			ns.print(("Preview: %s would roll %d-%d."):format(ns.kindLabel(kind), lo, hi))
		elseif RandomRoll then
			RandomRoll(lo, hi)
		end
	elseif kind == "P" and not c.preview and ns.Session.active() and not ns.Session.isLootMaster() then
		ns.Session.sendPass(c.itemID)
	end
	if not c.preview then answered[c.link] = c.expires end
	RollPopup.close()
end

function RollPopup.close()
	current = nil
	if frame and frame:IsShown() then frame:Hide() end
end

-- The loot master stopped the rolls on an item (or all, without an itemID).
function RollPopup.rollsClosed(itemID)
	if not current or current.preview then return end
	if itemID and itemID > 0 and current.itemID and current.itemID ~= itemID then return end
	answered = {}
	RollPopup.close()
end

function RollPopup.current()
	return current
end

-- /po buttons test: see it without waiting for a raid. The buttons don't roll.
function RollPopup.preview()
	local link = GetInventoryItemLink and GetInventoryItemLink("player", 16)
	link = link or ns.itemLink(6948) or "|cffffffff|Hitem:6948::::::::|h[Hearthstone]|h|r"
	RollPopup.open(link, 20, true)
end

function RollPopup.command(rest)
	local v = (rest or ""):lower()
	if v == "on" then v = "always" elseif v == "off" then v = "never" end
	if v == "test" or v == "preview" then
		RollPopup.preview()
		return
	end
	if v == "auto" or v == "always" or v == "never" then
		RollPopup.setMode(v)
	elseif v ~= "" then
		ns.print("Usage: /po buttons auto|always|never|test")
		return
	end
	local text = "Roll buttons: " .. RollPopup.modeText() .. "."
	local other = RollPopup.otherRoller()
	if RollPopup.mode() == "auto" and other then
		text = text .. (" You have %s, so you get its roll window instead."):format(other)
	end
	ns.print(text)
end

---------------------------------------------------------------------- events

ns.on("CHAT_MSG_RAID_WARNING", function(msg, sender) heard(msg, sender, true) end)
ns.on("CHAT_MSG_RAID_LEADER", function(msg, sender) heard(msg, sender, true) end)
ns.on("CHAT_MSG_PARTY_LEADER", function(msg, sender) heard(msg, sender, true) end)
ns.on("CHAT_MSG_RAID", function(msg, sender) heard(msg, sender, false) end)
ns.on("CHAT_MSG_PARTY", function(msg, sender) heard(msg, sender, false) end)
ns.on("GROUP_LEFT", function()
	answered = {}
	if current and not current.preview then RollPopup.close() end
end)
ns.on("PLUSONE_LEDGER_CHANGED", function() RollPopup.refresh() end)
ns.on("PLUSONE_RAID_MODE", function() RollPopup.refresh() end)
ns.on("PLUSONE_WISHLIST", function() RollPopup.refresh() end)
ns.on("GET_ITEM_INFO_RECEIVED", function(itemID)
	-- The item has loaded: now we can tell whether we can use it.
	local c = current
	if c and not c.preview and not c.reroll and c.itemID == itemID and RollPopup.skipsUnusable()
		and RollPopup.usable(c.link) == false then
		skipUnusable(c.link, c.expires - GetTime())
		RollPopup.close()
		return
	end
	RollPopup.refresh()
end)
