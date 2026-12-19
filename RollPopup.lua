-- The roll popup: when an item goes up for rolls, guild members get MS, OS and Pass
-- buttons in a frame like Blizzard's own loot roll, so nobody has to remember which
-- /roll range is which. People with Gargul or LootReserve get those addons' roll
-- windows instead, unless they choose otherwise (/po buttons).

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
	"stop your rolls", "disenchant",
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
	if link then RollPopup.offer(link, seconds) end
end

---------------------------------------------------------------------- the frame

local function quality(itemID, link)
	local q = itemID and C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
	return q or tonumber(link and link:match("|cnIQ(%d)")) or 4
end

local function qualityColor(q)
	local c = ColorManager and ColorManager.GetColorDataForItemQuality and ColorManager.GetColorDataForItemQuality(q)
	c = c or (ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q])
	if c and c.r then return c.r, c.g, c.b end
	return 0.64, 0.21, 0.93
end

local function borderAtlas(q)
	if ColorManager and ColorManager.GetAtlasDataForLootBorderItemQuality then
		return ColorManager.GetAtlasDataForLootBorderItemQuality(q)
			or ColorManager.GetAtlasDataForLootBorderItemQuality(2)
	end
	return LOOT_BORDER_BY_QUALITY and LOOT_BORDER_BY_QUALITY[q] or nil
end

local function hasAtlas(name)
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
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
	end)
end

-- One of the round buttons, with the art of Blizzard's Need, Greed and Pass.
local function rollButton(kind, atlas, file, title)
	local b = CreateFrame("Button", nil, frame)
	b:SetSize(32, 32)
	if hasAtlas(atlas .. "-up") then
		b:SetNormalAtlas(atlas .. "-up")
		b:SetHighlightAtlas(atlas .. "-highlight", "ADD")
		b:SetPushedAtlas(atlas .. "-down")
	else
		b:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-" .. file .. "-Up")
		b:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-" .. file .. "-Highlight", "ADD")
		b:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-" .. file .. "-Down")
	end
	b:SetScript("OnClick", function() RollPopup.choose(kind) end)
	ns.UI.tooltip(b, function(tt)
		tt:AddLine(title)
		if kind == "P" then
			tt:AddLine("Close this without rolling.", 1, 1, 1, true)
		else
			local lo, hi = ranges(kind)
			tt:AddLine(("Rolls %d-%d."):format(lo, hi), 1, 1, 1)
			if ns.Raid.counting() then
				local ms, os = ns.Ledger.counts(ns.myKey())
				tt:AddLine(("You have %s +%d."):format(ns.kindLabel(kind), kind == "M" and ms or os), 0.7, 0.7, 0.7)
				local order = kind == "M" and current and ns.Wishlist.order(ns.myKey(), current.itemID)
				if order then
					tt:AddLine(("It's #%d on your wishlist, so your MS roll goes ahead of anyone without it."):format(order), 1, 0.82, 0, true)
				end
			end
		end
		tt:AddLine("Right-click the frame to choose when it shows up.", 0.5, 0.5, 0.5, true)
	end)
	return b
end

local function build()
	frame = CreateFrame("Frame", "PlusOneRollPopup", UIParent)
	frame:SetSize(277, 67)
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
	local pos = ns.db.ui.rollPopup
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 300)
	end
	frame:Hide()

	-- The same art as Blizzard's group loot roll.
	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\LootFrame\\LootToast")
	bg:SetTexCoord(0.28222656, 0.55273438, 0.30859375, 0.57031250)
	bg:SetAllPoints()
	frame.border = frame:CreateTexture(nil, "BORDER")
	frame.border:SetTexture("Interface\\LootFrame\\LootToast")
	frame.border:SetTexCoord(0.00097656, 0.28027344, 0.43750000, 0.73437500)
	frame.border:SetSize(286, 76)
	frame.border:SetPoint("CENTER")

	local item = CreateFrame("Button", nil, frame)
	item:SetSize(34, 34)
	item:SetPoint("TOPLEFT", 10, -11)
	frame.icon = item:CreateTexture(nil, "ARTWORK")
	frame.icon:SetAllPoints()
	frame.iconBorder = item:CreateTexture(nil, "OVERLAY")
	frame.iconBorder:SetSize(42, 42)
	frame.iconBorder:SetPoint("CENTER", 0, -2)
	item:SetScript("OnEnter", function(self)
		if not current then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink(current.itemID and ("item:" .. current.itemID) or current.link)
		GameTooltip:Show()
	end)
	item:SetScript("OnLeave", function() GameTooltip:Hide() end)
	item:SetScript("OnClick", function()
		if current and HandleModifiedItemClick then HandleModifiedItemClick(current.link) end
	end)

	frame.name = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	frame.name:SetSize(125, 26)
	frame.name:SetPoint("TOPLEFT", 60, -10)
	frame.name:SetJustifyH("LEFT")
	frame.name:SetJustifyV("MIDDLE")
	if frame.name.SetMaxLines then frame.name:SetMaxLines(2) end

	frame.plus = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	frame.plus:SetPoint("TOPLEFT", 60, -39)
	frame.plus:SetWidth(130)
	frame.plus:SetJustifyH("LEFT")
	frame.plus:SetWordWrap(false)

	-- Laid out like Blizzard's: Need and Pass on top, Greed under Need.
	frame.ms = rollButton("M", "lootroll-toast-icon-need", "Dice", "Main spec")
	frame.ms:SetPoint("TOPLEFT", 202, -7)
	frame.pass = rollButton("P", "lootroll-toast-icon-pass", "Pass", "Pass")
	frame.pass:SetPoint("LEFT", frame.ms, "RIGHT", 6, 2)
	frame.os = rollButton("O", "lootroll-toast-icon-greed", "Coin", "Off spec")
	frame.os:SetPoint("TOP", frame.ms, "BOTTOM", 0, 5)

	-- Under the toast: your wishlist and where you stand for main and off spec.
	frame.info = CreateFrame("Frame", nil, frame)
	frame.info:SetSize(277, 50)
	frame.info:SetPoint("TOP", frame, "BOTTOM", 0, 2)
	local infoBg = frame.info:CreateTexture(nil, "BACKGROUND")
	infoBg:SetAllPoints()
	infoBg:SetColorTexture(0, 0, 0, 0.75)
	local function infoLine(anchor, y)
		local fs = frame.info:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		fs:SetPoint("TOPLEFT", anchor or frame.info, anchor and "BOTTOMLEFT" or "TOPLEFT", anchor and 0 or 10, y)
		fs:SetWidth(257)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		return fs
	end
	frame.wish = infoLine(nil, -6)
	frame.msLine = infoLine(frame.wish, -3)
	frame.osLine = infoLine(frame.msLine, -3)

	frame.timer = CreateFrame("StatusBar", nil, frame)
	frame.timer:SetSize(190, 8)
	frame.timer:SetPoint("BOTTOMLEFT", 3, 2)
	frame.timer:SetStatusBarTexture("Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar")
	frame.timer:SetStatusBarColor(1, 1, 0)
	local timerBg = frame.timer:CreateTexture(nil, "BACKGROUND")
	timerBg:SetAllPoints()
	timerBg:SetColorTexture(0, 0, 0)

	frame:SetScript("OnUpdate", function()
		if not current then return end
		local left = current.expires - GetTime()
		if left <= 0 then
			RollPopup.close()
			return
		end
		if current.seconds then frame.timer:SetValue(left) end
	end)
end

function RollPopup.refresh()
	if not frame or not current then return end
	local q = quality(current.itemID, current.link)
	local r, g, b = qualityColor(q)
	frame.icon:SetTexture(ns.UI.itemIcon(current.itemID) or 134400)
	local atlas = borderAtlas(q)
	if atlas then frame.iconBorder:SetAtlas(atlas) end
	frame.iconBorder:SetShown(atlas ~= nil)
	frame.name:SetText(current.link:match("|h%[(.-)%]|h") or "")
	frame.name:SetVertexColor(r, g, b)
	frame.border:SetVertexColor(r, g, b)
	local lines = {}
	if ns.Raid.counting() then
		local ms, os = ns.Ledger.counts(ns.myKey())
		frame.plus:SetText(("Your +1s:  |cffffffffMS +%d   OS +%d|r"):format(ms, os))
		if ns.Wishlist.enabled() then
			local order = current.itemID and ns.Wishlist.order(ns.myKey(), current.itemID)
			lines[#lines + 1] = order and ("|cffffd100On your wishlist: #%d on your list|r"):format(order)
				or "|cff999999Not on your wishlist|r"
		end
		lines[#lines + 1] = "Main spec: " .. RollPopup.standingText("M")
		lines[#lines + 1] = "Off spec: " .. RollPopup.standingText("O") .. " |cff999999(after main spec)|r"
	else
		frame.plus:SetText("|cff999999No +1s in this raid|r")
		lines[1] = "No +1s in this raid: main spec first,"
		lines[2] = "then the highest roll wins."
	end
	-- The lines under the toast, top down; the strip fits however many there are.
	frame.wish:SetText(lines[1] or "")
	frame.msLine:SetText(lines[2] or "")
	frame.osLine:SetText(lines[3] or "")
	frame.info:SetHeight(12 + 15 * #lines)
	frame.timer:SetShown(current.seconds ~= nil)
	if current.seconds then
		frame.timer:SetMinMaxValues(0, current.seconds)
		frame.timer:SetValue(math.max(0, current.expires - GetTime()))
	end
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

-- "2nd in line" or "3rd in line, tied with 2 (the roll decides)".
function RollPopup.standingText(kind)
	local place, level = ns.Rolls.standing(ns.myKey(), current and current.itemID, kind)
	local text = ("|cffffffff%s in line|r"):format(ordinal(place))
	if level > 0 then text = text .. (", tied with %d (the roll decides)"):format(level) end
	return text
end

---------------------------------------------------------------------- showing and answering

function RollPopup.open(link, seconds, preview)
	if not ns.db then return end
	if not frame then build() end
	local now = GetTime()
	current = {
		link = link, itemID = ns.Rolls.itemIDFromLink(link), started = now,
		seconds = seconds, expires = now + (seconds or NO_TIMER_SECONDS), preview = preview,
	}
	RollPopup.refresh()
	frame:Show()
	PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
end

-- A roll call was heard: show the buttons, unless it repeats one already up or
-- already answered (Gargul's warning plus the loot master's own, say).
function RollPopup.offer(link, seconds)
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
	RollPopup.open(link, seconds)
	return true
end

function RollPopup.choose(kind)
	local c = current
	if not c then return end
	if kind == "M" or kind == "O" then
		local lo, hi = ranges(kind)
		if c.preview then
			ns.print(("Preview: %s would roll %d-%d."):format(ns.kindLabel(kind), lo, hi))
		elseif RandomRoll then
			RandomRoll(lo, hi)
		end
	end
	if not c.preview then answered[c.link] = c.expires end
	RollPopup.close()
end

function RollPopup.close()
	current = nil
	if frame and frame:IsShown() then frame:Hide() end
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
ns.on("GET_ITEM_INFO_RECEIVED", function() RollPopup.refresh() end)
