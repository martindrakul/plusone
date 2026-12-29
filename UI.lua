-- The main window, built from Blizzard's own templates so it looks like the rest of
-- the game: Standings, Loot, Wishlists, History and Settings tabs along the bottom.

local _, ns = ...

local UI = {}
ns.UI = UI

local Ledger, Guild = ns.Ledger, ns.Guild

local WIDTH, HEIGHT = 720, 500
local ROW_H = 20
local PORTRAIT = "Interface\\Icons\\INV_Misc_Note_02"
local GREY = "|cff808080"

UI.state = {
	tab = "standings",
	filter = nil,          -- "raid", "online", "max", "guild", "plus"; nil = raid when in one, else max level
	sortKey = "name",
	sortAsc = true,
	search = "",
	selected = nil,        -- key of the selected player in Standings
	lootFor = nil,         -- key: only this player's loot
	lootSearch = "",
	lootRange = 0,         -- days back, 0 = all
	lootPlus = "all",      -- "all", "plus", "none"
	wishSearch = "",
	wishShowAll = false,   -- also list received wishes and ranks without priority
	wishSort = "item",     -- "item" or "player"
	wishSortAsc = true,
	historyFor = nil,      -- key
}

local frame
local pages = {}
local refreshPending

local QUALITY_NAMES = { [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary" }

---------------------------------------------------------------------- building blocks

local function label(parent, font, text)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	if text then fs:SetText(text) end
	return fs
end
UI.label = label

local function button(parent, text, width, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	if onClick then b:SetScript("OnClick", onClick) end
	return b
end
UI.button = button

local function editBox(parent, width, numeric)
	local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	e:SetSize(width, 20)
	e:SetAutoFocus(false)
	if numeric then e:SetNumeric(true) e:SetMaxLetters(7) end
	e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	return e
end
UI.editBox = editBox

local function searchBox(parent, width, onChange)
	local e = CreateFrame("EditBox", nil, parent, "SearchBoxTemplate")
	e:SetSize(width, 20)
	e:HookScript("OnTextChanged", function(self) onChange(self:GetText() or "") end)
	return e
end

local function tooltip(owner, fn)
	owner:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		fn(GameTooltip, self)
		GameTooltip:Show()
	end)
	owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
end
UI.tooltip = tooltip

local function checkbox(parent, text, get, set)
	local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	cb:SetSize(26, 26)
	if cb.Text then
		cb.Text:SetFontObject("GameFontHighlight")
		cb.Text:SetText(text)
		cb.Text:ClearAllPoints()
		cb.Text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
	end
	cb:SetScript("OnClick", function(self)
		PlaySound(self:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		set(self:GetChecked() and true or false)
	end)
	cb.sync = function(self) self:SetChecked(get() and true or false) end
	return cb
end
UI.checkbox = checkbox

-- A Blizzard dropdown. generator(dropdown, rootDescription) fills its menu.
local function dropdown(parent, width, generator)
	local dd = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
	dd:SetWidth(width)
	dd:SetupMenu(generator)
	return dd
end
UI.dropdown = dropdown

-- A context menu. entries: { text, fn, title = true, divider = true, disabled = true,
-- sub = { more entries } }
local function addEntries(parent, entries)
	for _, e in ipairs(entries) do
		if e.title then
			parent:CreateTitle(e.text)
		elseif e.divider then
			parent:CreateDivider()
		else
			local b = parent:CreateButton(e.text, e.fn)
			if e.disabled and b.SetEnabled then b:SetEnabled(false) end
			if e.sub then addEntries(b, e.sub) end
		end
	end
end

function UI.menu(owner, entries)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root) addEntries(root, entries) end)
end

-- A section heading like the ones in Blizzard's options: gold text over a thin line.
local function heading(parent, text)
	local h = label(parent, "GameFontNormal", text)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.12)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -4)
	line:SetPoint("RIGHT", parent, "RIGHT", -12, 0)
	h.line = line
	return h
end

-- Column headers like the Who and guild lists. cols: { key, text, width } (the last
-- one may have width 0 to fill the rest). Returns the header bar; each col gets an x.
local SORT_ARROW = "Interface\\Buttons\\UI-SortArrow"
local function columnHeaders(parent, cols, onSort)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(24)
	bar.buttons = {}
	local x, prev = 2, nil
	for i, c in ipairs(cols) do
		local b = CreateFrame("Button", nil, bar, "ColumnDisplayButtonNoScriptsTemplate")
		b:SetText(c.text)
		b:SetHeight(24)
		if i == 1 then
			b:SetPoint("BOTTOMLEFT", 2, 0)
		else
			b:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", -2, 0)
		end
		if c.width == 0 then
			b:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -2, 0)
		else
			b:SetWidth(c.width)
		end
		c.x = x + 6
		x = x + (c.width or 0) - 2
		if c.sort and onSort then
			b.arrow = b:CreateTexture(nil, "OVERLAY")
			b.arrow:SetTexture(SORT_ARROW)
			b.arrow:SetSize(9, 8)
			b.arrow:SetPoint("LEFT", b:GetFontString() or b, "RIGHT", 3, -1)
			b.arrow:Hide()
			b:SetScript("OnClick", function()
				PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
				onSort(c.key)
			end)
		end
		b.col = c
		bar.buttons[i] = b
		prev = b
	end
	function bar:showSort(key, asc)
		for _, b in ipairs(self.buttons) do
			if b.arrow then
				b.arrow:SetShown(b.col.key == key)
				if asc then b.arrow:SetTexCoord(0, 0.5625, 1, 0) else b.arrow:SetTexCoord(0, 0.5625, 0, 1) end
			end
		end
	end
	return bar
end

-- A scrolling list of rows (Blizzard's ScrollBox with the thin scroll bar).
-- build(row) makes a row's parts once; update(row, data) fills them in.
local function scrollList(parent, build, update)
	local box = CreateFrame("Frame", nil, parent, "WowScrollBoxList")
	local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 6, -2)
	bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 6, 2)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW_H)
	view:SetElementInitializer("Button", function(row, data)
		if not row.built then
			row.built = true
			row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
			row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
			row.selectedTex:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
			row.selectedTex:SetBlendMode("ADD")
			row.selectedTex:SetVertexColor(0.85, 0.65, 0.1, 0.7)
			row.selectedTex:SetAllPoints()
			row.selectedTex:Hide()
			build(row)
		end
		row.data = data
		update(row, data)
	end)
	ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
	local list = { box = box, bar = bar }
	list.empty = label(parent, "GameFontDisable")
	list.empty:SetPoint("CENTER", box, "CENTER", 0, 20)
	list.empty:SetJustifyH("CENTER")
	function list:setItems(items, emptyText)
		box:SetDataProvider(CreateDataProvider(items), ScrollBoxConstants.RetainScrollPosition)
		self.empty:SetText(#items == 0 and (emptyText or "") or "")
	end
	function list:refreshRows()
		box:ForEachFrame(function(row, data)
			row.data = data
			update(row, data)
		end)
	end
	return list
end
UI.scrollList = scrollList
UI.columnHeaders = columnHeaders

-- Place a column's text in a row.
local function cell(row, col, font, justify)
	local fs = label(row, font or "GameFontHighlightSmall")
	fs:SetPoint("LEFT", row, "LEFT", col.x - 2, 0)
	if col.width and col.width > 0 then fs:SetWidth(col.width - 10) else fs:SetPoint("RIGHT", row, "RIGHT", -4, 0) end
	if justify then fs:SetJustifyH(justify) end
	return fs
end

local function colorName(name, key)
	return ("|c%s%s|r"):format(ns.classHex(Guild.classOf(key)), name or "?")
end
UI.colorName = colorName

local function itemIcon(itemID)
	if not itemID then return nil end
	if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(itemID) end
	return GetItemIcon and GetItemIcon(itemID) or nil
end
UI.itemIcon = itemIcon

local function itemText(itemID)
	if not itemID then return "" end
	local link = ns.itemLink(itemID)
	if link then return link end
	if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
	return ("%sitem %d|r"):format(GREY, itemID)
end
UI.itemText = itemText

local function itemName(itemID)
	local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	return (getInfo and getInfo(itemID)) or ("item " .. itemID)
end

-- An item cell: its icon, then its link. onEnter(self) shows its tooltip.
local function itemCell(row, col, onEnter)
	local holder = CreateFrame("Button", nil, row)
	holder:SetPoint("LEFT", row, "LEFT", col.x - 2, 0)
	holder:SetHeight(ROW_H)
	if col.width and col.width > 0 then holder:SetWidth(col.width - 8) else holder:SetPoint("RIGHT", row, "RIGHT", -4, 0) end
	holder.icon = holder:CreateTexture(nil, "ARTWORK")
	holder.icon:SetSize(16, 16)
	holder.icon:SetPoint("LEFT")
	holder.text = label(holder, "GameFontHighlightSmall")
	holder.text:SetPoint("LEFT", holder.icon, "RIGHT", 4, 0)
	holder.text:SetPoint("RIGHT")
	function holder:setItem(itemID, suffix)
		self.itemID = itemID
		self.icon:SetTexture(itemIcon(itemID))
		self.icon:SetShown(itemID ~= nil)
		self.text:SetText(itemID and (itemText(itemID) .. (suffix or "")) or "")
	end
	holder:SetScript("OnClick", function(self, mouse) row:Click(mouse) end)
	holder:SetScript("OnDoubleClick", function() local f = row:GetScript("OnDoubleClick") if f then f(row) end end)
	holder:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	holder:SetScript("OnEnter", function(self)
		row:LockHighlight()
		if onEnter then onEnter(self) end
	end)
	holder:SetScript("OnLeave", function()
		row:UnlockHighlight()
		GameTooltip:Hide()
	end)
	return holder
end
UI.itemCell = itemCell

local function linkItem(itemID)
	local link = itemID and ns.itemLink(itemID)
	local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
	if link and insert then insert(link) end
end

local function shortDate(t) return date("%a %d %b", t) end
local function longDate(t) return date("%d %b %Y", t) end

local function countText(n)
	if n == 0 then return GREY .. "0|r" end
	if n < 0 then return ("|cffff6060%d|r"):format(n) end
	return ("|cffffffff%d|r"):format(n)
end

local function nameOf(key)
	if not key then return nil end
	local m = Guild.members[key]
	if m and m.name then return m.name end
	local s = Ledger.standings()[key]
	return s and s.name or key
end
UI.nameOf = nameOf

---------------------------------------------------------------------- popups

local function popupEditBox(dialog)
	if not dialog then return nil end
	if dialog.GetEditBox then
		local ok, box = pcall(dialog.GetEditBox, dialog)
		if ok and box then return box end
	end
	return dialog.editBox or dialog.EditBox or (dialog.GetName and _G[(dialog:GetName() or "") .. "EditBox"])
end

local function setupPopups()
	if type(StaticPopupDialogs) ~= "table" or StaticPopupDialogs.PLUSONE_RESET then return end
	StaticPopupDialogs["PLUSONE_RESET"] = {
		text = "Reset %s +1s for everyone in the guild?\n\nYou can undo this from the History tab.",
		button1 = YES or "Yes", button2 = NO or "No",
		OnAccept = function(_, data) ns.Actions.reset(data) end,
		timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
	}
	StaticPopupDialogs["PLUSONE_NOTE"] = {
		text = "%s\n\nNote (optional):",
		button1 = OKAY or "OK", button2 = CANCEL or "Cancel",
		hasEditBox = true, maxLetters = 120,
		OnAccept = function(self, data)
			local box = popupEditBox(self)
			ns.Actions.adjust(data.name, data.kind, data.delta, { note = box and box:GetText() or nil })
		end,
		EditBoxOnEnterPressed = function(self)
			local parent = self:GetParent()
			local data = parent and parent.data
			if data then ns.Actions.adjust(data.name, data.kind, data.delta, { note = self:GetText() }) end
			if parent then parent:Hide() end
		end,
		EditBoxOnEscapePressed = function(self) local p = self:GetParent() if p then p:Hide() end end,
		OnShow = function(self) local box = popupEditBox(self) if box then box:SetText("") box:SetFocus() end end,
		timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
	}
	StaticPopupDialogs["PLUSONE_MEDIAN"] = {
		text = "%s",
		button1 = "Give", button2 = CANCEL or "Cancel",
		OnAccept = function(_, data) if data then UI.giveMedian(data) end end,
		timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
	}
	StaticPopupDialogs["PLUSONE_REMOVE_ITEM"] = {
		text = "Remove %s from the loot log?\n\nIts +1 goes too. You can bring it back from the History tab.",
		button1 = YES or "Yes", button2 = NO or "No",
		OnAccept = function(_, data) ns.Actions.undo(data, "removed from the loot log") end,
		timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
	}
end
UI.setupPopups = setupPopups

function UI.confirmReset(kind)
	if not ns.iAmEditor() then ns.print("Only officers can reset +1s.") return end
	setupPopups()
	local what = (kind == "*") and "MS and OS" or ns.kindLabel(kind)
	local dialog = StaticPopup_Show("PLUSONE_RESET", what)
	if dialog then dialog.data = kind end
end

function UI.adjustWithNote(name, kind, delta)
	if not ns.iAmEditor() then ns.print("Only officers can change +1s.") return end
	setupPopups()
	local what = ("%s %s %s%d"):format(name, ns.kindLabel(kind), delta > 0 and "+" or "", delta)
	local dialog = StaticPopup_Show("PLUSONE_NOTE", what)
	if dialog then dialog.data = { name = name, kind = kind, delta = delta } end
end

-- The guild's median +1s: the middle of everyone at max level whose rank counts as a
-- raider or a trial (the rank priority setting, or what it would start as), with or
-- without +1s (an unlucky raider on 0 counts), leaving out `except`. Alts don't count.
-- A fair place to start someone new. Halves round up, so a newcomer never starts
-- ahead of the middle. Returns ms, os, and how many members it's taken from.
function UI.guildMedian(except)
	local map = Ledger.config().rankPrio or UI.defaultRankPrio()
	local top = Guild.maxLevel()
	local ms, os = {}, {}
	for key, m in pairs(Guild.members) do
		local tier = m.rankIndex and (map[m.rankIndex] or 3)
		local maxed = not top or not m.level or m.level >= top
		if key ~= except and tier and tier <= 2 and maxed then
			local a, b = Ledger.counts(key)
			ms[#ms + 1], os[#os + 1] = a, b
		end
	end
	local function median(list)
		local n = #list
		if n == 0 then return 0 end
		table.sort(list)
		if n % 2 == 1 then return list[(n + 1) / 2] end
		return math.ceil((list[n / 2] + list[n / 2 + 1]) / 2)
	end
	return median(ms), median(os), #ms
end

-- Show what bringing this player up to the guild median would give them, with a
-- button to give it.
function UI.offerMedian(key)
	if not ns.iAmEditor() then ns.print("Only officers can change +1s.") return end
	local name = nameOf(key)
	if not name then return end
	local medMS, medOS, n = UI.guildMedian(key)
	if n == 0 then
		ns.print("No raiders or trials at max level found to take a median from. Check Settings → Rank priority on rolls.")
		return
	end
	local ms, os = Ledger.counts(key)
	local addMS, addOS = math.max(0, medMS - ms), math.max(0, medOS - os)
	local from = ("Guild median: MS +%d, OS +%d\n|cffaaaaaa(the middle of the %d raiders and trials at max level)|r"):format(medMS, medOS, n)
	if addMS == 0 and addOS == 0 then
		ns.print(("%s already has the guild median or more (MS +%d, OS +%d; they have MS +%d, OS +%d)."):format(name, medMS, medOS, ms, os))
		return
	end
	local gives = {}
	if addMS > 0 then gives[#gives + 1] = ("MS +%d"):format(addMS) end
	if addOS > 0 then gives[#gives + 1] = ("OS +%d"):format(addOS) end
	local text = ("%s\n\n%s has MS +%d, OS +%d.\n\nGive %s %s?"):format(from, name, ms, os, name, table.concat(gives, " and "))
	setupPopups()
	local dialog = StaticPopup_Show("PLUSONE_MEDIAN", text)
	if dialog then dialog.data = { name = name, ms = addMS, os = addOS, medMS = medMS, medOS = medOS } end
end

function UI.giveMedian(d)
	local note = ("Starting +1s: the guild median (MS +%d, OS +%d)"):format(d.medMS, d.medOS)
	local done = false
	if d.ms > 0 and ns.Actions.adjust(d.name, "M", d.ms, { note = note, silent = true }) then done = true end
	if d.os > 0 and ns.Actions.adjust(d.name, "O", d.os, { note = note, silent = true }) then done = true end
	if done then
		local ms, os = Ledger.counts(ns.key(d.name))
		ns.print(("%s now has MS +%d, OS +%d."):format(d.name, ms, os))
	end
end

-- Officer actions on one player, as a menu.
local function playerMenu(owner, key)
	local name = nameOf(key)
	if not name then return end
	local entries = { { title = true, text = name } }
	entries[#entries + 1] = { text = "Show their loot", fn = function() UI.showLoot(key) end }
	entries[#entries + 1] = { text = "Show their history", fn = function() UI.showHistory(key) end }
	if ns.iAmEditor() then
		local ms, os = Ledger.counts(key)
		entries[#entries + 1] = { divider = true }
		entries[#entries + 1] = { text = "Add item...", fn = function() ns.AddItem.open(key) end }
		entries[#entries + 1] = { text = "Give MS +1", fn = function() ns.Actions.adjust(name, "M", 1) end }
		entries[#entries + 1] = { text = "Give OS +1", fn = function() ns.Actions.adjust(name, "O", 1) end }
		entries[#entries + 1] = { text = "Take away MS +1", fn = function() ns.Actions.adjust(name, "M", -1) end, disabled = ms <= 0 }
		entries[#entries + 1] = { text = "Take away OS +1", fn = function() ns.Actions.adjust(name, "O", -1) end, disabled = os <= 0 }
		entries[#entries + 1] = { text = "Bring up to the guild median...", fn = function() UI.offerMedian(key) end }
		entries[#entries + 1] = { text = "With a note", sub = {
			{ text = "MS +1...", fn = function() UI.adjustWithNote(name, "M", 1) end },
			{ text = "OS +1...", fn = function() UI.adjustWithNote(name, "O", 1) end },
			{ text = "MS -1...", fn = function() UI.adjustWithNote(name, "M", -1) end, disabled = ms <= 0 },
			{ text = "OS -1...", fn = function() UI.adjustWithNote(name, "O", -1) end, disabled = os <= 0 },
		} }
	end
	UI.menu(owner, entries)
end
UI.playerMenu = playerMenu

-- The attic: the strip between the title and the list, right of the portrait.
local function atticPoint(region, x)
	region:SetPoint("TOPLEFT", frame, "TOPLEFT", 64 + (x or 0), -30)
end

local function bottomLeft(region, x)
	region:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 4 + (x or 0), 4)
end

local function bottomRight(region, x)
	region:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6 - (x or 0), 10)
end

-- Headers at the top of the inset, list below them.
local function listInInset(page, cols, onSort, build, update)
	local headers = columnHeaders(page, cols, onSort)
	headers:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 2, -3)
	headers:SetPoint("TOPRIGHT", frame.Inset, "TOPRIGHT", -22, -3)
	local list = scrollList(page, build, update)
	list.box:SetPoint("TOPLEFT", headers, "BOTTOMLEFT", 0, -2)
	list.box:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -22, 4)
	return headers, list
end

---------------------------------------------------------------------- standings

local FILTERS = {
	{ id = "raid", text = "My group" },
	{ id = "online", text = "Online" },
	{ id = "max", text = "Max level" },
	{ id = "guild", text = "Whole guild" },
	{ id = "plus", text = "Has +1s" },
}

local function currentFilter()
	return UI.state.filter or (ns.inGroup() and "raid" or "max")
end

UI.currentFilter = currentFilter

local function standingsItems()
	local st = Ledger.standings()
	local rows = {}
	local function add(key, name)
		if rows[key] or not Guild.has(key) then return end
		local s = st[key]
		local m = Guild.members[key]
		rows[key] = {
			key = key,
			name = (m and m.name) or (s and s.name) or name,
			rank = m and m.rankName or "",
			rankIndex = m and m.rankIndex or 99,
			ms = s and s.ms or 0, os = s and s.os or 0,
			lastItem = s and s.lastItem, lastKind = s and s.lastKind, lastPlus = s and s.lastPlus, lastT = s and s.lastT,
			online = m and m.online,
		}
	end
	local filter = currentFilter()
	if filter == "raid" then
		for key, name in pairs(Guild.groupKeys()) do add(key, name) end
	elseif filter == "online" then
		for key, m in pairs(Guild.members) do if m.online then add(key, m.name) end end
	elseif filter == "max" then
		local top = Guild.maxLevel()
		for key, m in pairs(Guild.members) do
			if not top or not m.level or m.level >= top then add(key, m.name) end
		end
	elseif filter == "guild" then
		for key, m in pairs(Guild.members) do add(key, m.name) end
	else
		for key, s in pairs(st) do
			if s.ms ~= 0 or s.os ~= 0 then add(key, s.name) end
		end
	end
	local search = UI.state.search:lower()
	local out = {}
	for _, r in pairs(rows) do
		if search == "" or r.name:lower():find(search, 1, true) then out[#out + 1] = r end
	end
	local key, asc = UI.state.sortKey, UI.state.sortAsc
	table.sort(out, function(a, b)
		local va, vb
		if key == "ms" then va, vb = a.ms, b.ms
		elseif key == "os" then va, vb = a.os, b.os
		elseif key == "rank" then va, vb = a.rankIndex, b.rankIndex
		elseif key == "last" then va, vb = a.lastT or 0, b.lastT or 0
		end
		if va ~= nil and va ~= vb then
			if asc then return va < vb end
			return va > vb
		end
		if key == "name" and not asc then return a.name:lower() > b.name:lower() end
		return a.name:lower() < b.name:lower()
	end)
	return out
end
UI.standingsItems = standingsItems

local STANDINGS_COLS = {
	{ key = "name", text = "Name", width = 170, sort = true },
	{ key = "rank", text = "Rank", width = 120, sort = true },
	{ key = "ms", text = "MS +1", width = 66, sort = true },
	{ key = "os", text = "OS +1", width = 66, sort = true },
	{ key = "last", text = "Last item", width = 0, sort = true },
}

local function buildStandings(page)
	page.search = searchBox(page, 160, function(text)
		UI.state.search = text
		UI.refreshSoon()
	end)
	atticPoint(page.search, 6)

	page.filter = dropdown(page, 140, function(_, root)
		for _, f in ipairs(FILTERS) do
			root:CreateRadio(f.text, function(id) return currentFilter() == id end, function(id)
				UI.state.filter = id
				UI.refresh()
			end, f.id)
		end
	end)
	page.filter:SetPoint("LEFT", page.search, "RIGHT", 12, 0)

	page.summary = label(page, "GameFontNormalSmall")
	page.summary:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -35)
	page.summary:SetJustifyH("RIGHT")

	local function sort(key)
		if UI.state.sortKey == key then
			UI.state.sortAsc = not UI.state.sortAsc
		else
			UI.state.sortKey = key
			UI.state.sortAsc = (key == "name" or key == "rank")
		end
		UI.refresh()
	end
	local c = STANDINGS_COLS
	page.headers, page.list = listInInset(page, c, sort, function(row)
		row.name = cell(row, c[1], "GameFontHighlightSmall")
		row.rank = cell(row, c[2], "GameFontDisableSmall")
		row.ms = cell(row, c[3], "GameFontHighlightSmall", "CENTER")
		row.os = cell(row, c[4], "GameFontHighlightSmall", "CENTER")
		row.item = itemCell(row, c[5], function(self)
			local d = row.data
			if not d or not d.lastItem then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink("item:" .. d.lastItem)
			GameTooltip:AddLine(("%s, %s, %s"):format(ns.kindLabel(d.lastKind), d.lastPlus and "+1" or "no +1", longDate(d.lastT)), 0.7, 0.7, 0.7)
			GameTooltip:Show()
		end)
		row:SetScript("OnClick", function(self, mouse)
			local d = self.data
			if not d then return end
			if mouse == "RightButton" then
				playerMenu(self, d.key)
				return
			end
			if IsModifiedClick and IsModifiedClick("CHATLINK") and d.lastItem then
				linkItem(d.lastItem)
				return
			end
			UI.state.selected = d.key
			page.list:refreshRows()
			UI.refreshButtons()
		end)
		row:SetScript("OnDoubleClick", function(self)
			if self.data then UI.showLoot(self.data.key) end
		end)
	end, function(row, d)
		row.name:SetText(colorName(d.name, d.key) .. ((d.online == false) and (GREY .. " (offline)|r") or ""))
		row.rank:SetText(d.rank or "")
		row.ms:SetText(countText(d.ms))
		row.os:SetText(countText(d.os))
		row.item:setItem(d.lastItem)
		row.selectedTex:SetShown(UI.state.selected == d.key)
	end)

	page.addItem = button(page, "Add Item...", 110, function()
		ns.AddItem.open(UI.state.selected)
	end)
	bottomLeft(page.addItem)
	page.adjust = button(page, "Change +1s...", 120, function(self)
		if UI.state.selected then playerMenu(self, UI.state.selected) end
	end)
	page.adjust:SetPoint("LEFT", page.addItem, "RIGHT", 0, 0)
	page.hint = label(page, "GameFontDisableSmall")
	bottomRight(page.hint, 6)
	page.hint:SetJustifyH("RIGHT")
end

local function refreshStandings(page)
	local items = standingsItems()
	page.list:setItems(items, UI.state.search ~= "" and "Nobody by that name." or "Nobody here yet.")
	page.headers:showSort(UI.state.sortKey, UI.state.sortAsc)
	page.filter:GenerateMenu()
	page.summary:SetText(("%d %s"):format(#items, #items == 1 and "member" or "members"))
	local editor = ns.iAmEditor()
	page.addItem:SetShown(editor)
	page.adjust:SetShown(editor)
	page.adjust:SetEnabled(UI.state.selected ~= nil)
	local text
	if ns.inGroup() and not ns.Raid.counting() then
		text = "|cffff8800This raid doesn't count +1s.|r  "
	else
		text = ""
	end
	if editor then
		text = text .. "Right-click a name for options. Double-click to see their loot."
	else
		text = text .. "Double-click a name to see their loot."
	end
	page.hint:SetText(text)
end

---------------------------------------------------------------------- loot

local RANGES = {
	{ days = 0, text = "All time" },
	{ days = 7, text = "Last 7 days" },
	{ days = 30, text = "Last 30 days" },
	{ days = 90, text = "Last 90 days" },
}
local PLUS_FILTERS = {
	{ id = "all", text = "All items" },
	{ id = "plus", text = "With a +1" },
	{ id = "none", text = "Without a +1" },
}

local function lootItems()
	local out = {}
	local s = UI.state
	local since = s.lootRange > 0 and (ns.now() - s.lootRange * 86400) or nil
	local search = s.lootSearch:lower()
	for _, e in ipairs(Ledger.loot(s.lootFor)) do
		local ok = true
		if since and Ledger.received(e) < since then ok = false end
		if ok and s.lootPlus == "plus" and e.d <= 0 then ok = false end
		if ok and s.lootPlus == "none" and e.d > 0 then ok = false end
		if ok and search ~= "" then
			ok = e.p:lower():find(search, 1, true) ~= nil or itemName(e.i):lower():find(search, 1, true) ~= nil
		end
		if ok then out[#out + 1] = e end
	end
	return out
end
UI.lootItems = lootItems

local LOOT_COLS = {
	{ key = "date", text = "Date", width = 96 },
	{ key = "item", text = "Item", width = 260 },
	{ key = "player", text = "Player", width = 140 },
	{ key = "spec", text = "Spec", width = 60 },
	{ key = "plus", text = "+1", width = 0 },
}

local function lootTooltip(tt, e)
	tt:SetHyperlink("item:" .. e.i)
	tt:AddLine(" ")
	if ns.Ledger.isDisenchant(e) then
		tt:AddDoubleLine(e.p, "disenchanted", 1, 1, 1, 0.69, 0.56, 1)
	else
		tt:AddDoubleLine(e.p, ("%s, %s"):format(ns.kindLabel(e.k), e.d > 0 and "+1" or "no +1"), 1, 1, 1, 1, 1, 1)
	end
	if e.x then
		tt:AddLine(("Received %s, added by %s on %s"):format(longDate(Ledger.received(e)), e.by, longDate(e.t)), 0.7, 0.7, 0.7, true)
	else
		tt:AddLine(("Logged by %s, %s"):format(e.by, date("%d %b %Y %H:%M", e.t)), 0.7, 0.7, 0.7)
	end
	if e.n then tt:AddLine(e.n, 1, 0.82, 0, true) end
end

local function lootMenu(owner, e)
	local entries = { { title = true, text = itemName(e.i) .. " - " .. e.p } }
	entries[#entries + 1] = { text = "Show " .. e.p .. "'s loot", fn = function() UI.showLoot(ns.key(e.p)) end }
	if ns.iAmEditor() then
		entries[#entries + 1] = { divider = true }
		if e.d > 0 then
			local other = e.k == "O" and "M" or "O"
			entries[#entries + 1] = { text = ("Make it an %s +1"):format(other == "O" and "OS" or "MS"),
				fn = function() ns.Actions.setPlusOne(e.id, true, other) end }
			entries[#entries + 1] = { text = "Don't count as a +1", fn = function() ns.Actions.setPlusOne(e.id, false) end }
		else
			entries[#entries + 1] = { text = "Count as an MS +1", fn = function() ns.Actions.setPlusOne(e.id, true, "M") end }
			entries[#entries + 1] = { text = "Count as an OS +1", fn = function() ns.Actions.setPlusOne(e.id, true, "O") end }
		end
		entries[#entries + 1] = { text = "Remove from the log...", fn = function()
			setupPopups()
			local dialog = StaticPopup_Show("PLUSONE_REMOVE_ITEM", itemText(e.i))
			if dialog then dialog.data = e.id end
		end }
	end
	UI.menu(owner, entries)
end

UI.lootMenu = lootMenu   -- for the tests

local function buildLoot(page)
	page.search = searchBox(page, 130, function(text)
		UI.state.lootSearch = text
		UI.refreshSoon()
	end)
	atticPoint(page.search, 6)

	page.range = dropdown(page, 120, function(_, root)
		for _, r in ipairs(RANGES) do
			root:CreateRadio(r.text, function(days) return UI.state.lootRange == days end, function(days)
				UI.state.lootRange = days
				UI.refresh()
			end, r.days)
		end
	end)
	page.range:SetPoint("LEFT", page.search, "RIGHT", 12, 0)

	page.plus = dropdown(page, 120, function(_, root)
		for _, f in ipairs(PLUS_FILTERS) do
			root:CreateRadio(f.text, function(id) return UI.state.lootPlus == id end, function(id)
				UI.state.lootPlus = id
				UI.refresh()
			end, f.id)
		end
	end)
	page.plus:SetPoint("LEFT", page.range, "RIGHT", 8, 0)

	page.who = label(page, "GameFontNormalSmall")
	page.who:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -35)
	page.who:SetJustifyH("RIGHT")
	page.everyone = button(page, "Everyone", 80, function()
		UI.state.lootFor = nil
		UI.refresh()
	end)
	page.everyone:SetHeight(20)
	page.everyone:SetPoint("RIGHT", page.who, "LEFT", -6, 0)

	local c = LOOT_COLS
	page.headers, page.list = listInInset(page, c, nil, function(row)
		row.date = cell(row, c[1], "GameFontDisableSmall")
		row.player = cell(row, c[3])
		row.spec = cell(row, c[4], "GameFontHighlightSmall", "CENTER")
		row.plus = cell(row, c[5], "GameFontHighlightSmall")
		local function enter(self)
			local e = row.data
			if not e then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			lootTooltip(GameTooltip, e)
			GameTooltip:Show()
		end
		row.item = itemCell(row, c[2], enter)
		row:SetScript("OnEnter", enter)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function(self, mouse)
			local e = self.data
			if not e then return end
			if mouse == "RightButton" then lootMenu(self, e) return end
			if IsModifiedClick and IsModifiedClick("CHATLINK") then linkItem(e.i) end
		end)
	end, function(row, e)
		row.date:SetText(shortDate(Ledger.received(e)))
		row.item:setItem(e.i)
		row.player:SetText(colorName(e.p, ns.key(e.p)))
		if ns.Ledger.isDisenchant(e) then
			row.spec:SetText("|cffb08fffDE|r")
		else
			row.spec:SetText(e.k == "M" and "|cff7fd17fMS|r" or "|cff7fb3ffOS|r")
		end
		row.plus:SetText(e.d > 0 and "|cff20ff20+1|r" or (GREY .. "no +1|r"))
	end)

	page.addItem = button(page, "Add Item...", 110, function() ns.AddItem.open(UI.state.lootFor) end)
	bottomLeft(page.addItem)
	page.export = button(page, "Export", 90, function() UI.showExport("loot") end)
	page.export:SetPoint("LEFT", page.addItem, "RIGHT", 0, 0)
	page.session = button(page, "Loot session", 110, function() ns.LootWindow.toggle() end)
	page.session:SetPoint("LEFT", page.export, "RIGHT", 0, 0)
	tooltip(page.session, function(tt)
		tt:AddLine("Loot session")
		tt:AddLine("Hand out loot with PlusOne instead of Gargul, in guild raids: rolls, awards, the disenchanter and trades.", 1, 1, 1, true)
	end)
	page.hint = label(page, "GameFontDisableSmall")
	bottomRight(page.hint, 6)
	page.hint:SetJustifyH("RIGHT")
end

local function refreshLoot(page)
	local items = lootItems()
	local s = UI.state
	local empty
	if s.lootSearch ~= "" or s.lootRange > 0 or s.lootPlus ~= "all" then
		empty = "No items match."
	elseif s.lootFor then
		empty = nameOf(s.lootFor) .. " hasn't received anything yet."
	else
		empty = "No items logged yet. Items handed out with Gargul show up here."
	end
	page.list:setItems(items, empty)
	page.range:GenerateMenu()
	page.plus:GenerateMenu()
	if s.lootFor then
		local ms, os = Ledger.counts(s.lootFor)
		page.who:SetText(("%s  MS +%d  OS +%d"):format(colorName(nameOf(s.lootFor), s.lootFor), ms, os))
		page.everyone:Show()
	else
		page.who:SetText(("%d %s"):format(#items, #items == 1 and "item" or "items"))
		page.everyone:Hide()
	end
	local editor = ns.iAmEditor()
	page.addItem:SetShown(editor)
	page.export:SetShown(editor)
	page.session:SetShown(editor)
	page.hint:SetText(editor and "Right-click an item to change or remove it. Shift-click to link it." or "Shift-click an item to link it in chat.")
end

---------------------------------------------------------------------- wishlists

local WISH_COLS = {
	{ key = "item", text = "Item", width = 240, sort = true },
	{ key = "line", text = "In line", width = 62 },
	{ key = "player", text = "Player", width = 150, sort = true },
	{ key = "list", text = "Their list", width = 76 },
	{ key = "status", text = "Status", width = 0 },
}

local function wishRankLabel(minRank)
	if minRank == nil then return "Every rank" end
	if minRank == 0 then return Guild.rankName(0) .. " only" end
	return Guild.rankName(minRank) .. " and above"
end

local function wishStatus(x)
	if x.place == 1 then return "|cff20ff20Next|r" end
	if x.inLine then return "" end
	if x.received then return GREY .. "Received|r" end
	if not Guild.has(x.key) then return GREY .. "Not in the guild|r" end
	local minRank = ns.Wishlist.minRank()
	return GREY .. (minRank and ("Below " .. Guild.rankName(minRank)) or "No priority") .. "|r"
end

local function wishItems()
	local s = UI.state
	local search = s.wishSearch:lower()
	local out = {}
	for _, x in ipairs(ns.Wishlist.rows()) do
		local ok = s.wishShowAll or x.inLine
		if ok and search ~= "" then
			ok = nameOf(x.key):lower():find(search, 1, true) ~= nil
				or itemName(x.itemID):lower():find(search, 1, true) ~= nil
		end
		if ok then
			x.itemName = itemName(x.itemID)
			x.name = nameOf(x.key)
			out[#out + 1] = x
		end
	end
	local byPlayer = s.wishSort == "player"
	local asc = s.wishSortAsc
	table.sort(out, function(a, b)
		local ka, kb
		if byPlayer then ka, kb = a.name:lower(), b.name:lower() else ka, kb = a.itemName:lower(), b.itemName:lower() end
		if ka ~= kb then
			if asc then return ka < kb end
			return ka > kb
		end
		if byPlayer then
			if a.order ~= b.order then return a.order < b.order end
			return a.itemID < b.itemID
		end
		if a.itemID ~= b.itemID then return a.itemID < b.itemID end
		if a.inLine ~= b.inLine then return a.inLine end
		if (a.place or 0) ~= (b.place or 0) then return (a.place or 0) < (b.place or 0) end
		if a.order ~= b.order then return a.order < b.order end
		return a.key < b.key
	end)
	return out
end
UI.wishItems = wishItems

local function wishMenu(owner, x)
	local name = nameOf(x.key)
	UI.menu(owner, {
		{ title = true, text = itemName(x.itemID) .. " - " .. name },
		{ text = "Show " .. name .. "'s wishlist", fn = function() UI.showWishlists(name) end },
		{ text = "Show everyone who wants this item", fn = function() UI.showWishlists(itemName(x.itemID)) end },
		{ text = "Show " .. name .. "'s loot", fn = function() UI.showLoot(x.key) end },
	})
end

local function buildWishlists(page)
	page.search = searchBox(page, 120, function(text)
		UI.state.wishSearch = text
		UI.refreshSoon()
	end)
	atticPoint(page.search, 6)

	page.showAll = checkbox(page, "Show received", function() return UI.state.wishShowAll end, function(v)
		UI.state.wishShowAll = v
		UI.refresh()
	end)
	page.showAll:SetPoint("LEFT", page.search, "RIGHT", 10, 0)
	tooltip(page.showAll, function(tt)
		tt:AddLine("Show received")
		tt:AddLine("Also list wishes that are crossed off (the item was received) and players whose rank doesn't get wishlist priority.", 1, 1, 1, true)
	end)

	-- Officers: which ranks get priority, and sharing a new TMB import from Gargul.
	page.import = button(page, "Import TMB...", 110, function() UI.showTMBImport() end)
	page.import:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -30)
	tooltip(page.import, function(tt)
		tt:AddLine("Import TMB")
		tt:AddLine("Paste the export from TMB (ThatsMyBis) and the wishlists are shared with the whole guild. No Gargul needed.", 1, 1, 1, true)
	end)
	page.update = button(page, "From Gargul", 96, function() ns.Wishlist.updateFromGargul() end)
	page.update:SetPoint("RIGHT", page.import, "LEFT", -4, 0)
	tooltip(page.update, function(tt)
		tt:AddLine("From Gargul")
		tt:AddLine("Shares the wishlists from the TMB data imported in Gargul with the whole guild. Importing TMB in Gargul does this by itself.", 1, 1, 1, true)
	end)
	page.rank = dropdown(page, 150, function(_, root)
		root:CreateTitle("Wishlist priority for")
		local choices = {}
		for index = 0, 9 do
			if Guild.ranks[index] then choices[#choices + 1] = index end
		end
		for _, index in ipairs(choices) do
			root:CreateRadio(wishRankLabel(index), function(v) return ns.Wishlist.minRank() == v end, function(v)
				ns.Wishlist.setMinRank(v)
				UI.refresh()
			end, index)
		end
		root:CreateRadio(wishRankLabel(nil), function() return ns.Wishlist.minRank() == nil end, function()
			ns.Wishlist.setMinRank(nil)
			UI.refresh()
		end, -1)
	end)
	page.rank:SetPoint("RIGHT", page.update, "LEFT", -8, 0)

	local c = WISH_COLS
	page.headers, page.list = listInInset(page, c, function(key)
		if UI.state.wishSort == key then
			UI.state.wishSortAsc = not UI.state.wishSortAsc
		else
			UI.state.wishSort = key
			UI.state.wishSortAsc = true
		end
		UI.refresh()
	end, function(row)
		row.line = cell(row, c[2], "GameFontHighlight", "CENTER")
		row.player = cell(row, c[3])
		row.list = cell(row, c[4], "GameFontHighlightSmall", "CENTER")
		row.status = cell(row, c[5], "GameFontHighlightSmall")
		local function enter(self)
			local x = row.data
			if not x then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink("item:" .. x.itemID)
			GameTooltip:Show()
		end
		row.item = itemCell(row, c[1], enter)
		row:SetScript("OnClick", function(self, mouse)
			local x = self.data
			if not x then return end
			if mouse == "RightButton" then wishMenu(self, x) return end
			if IsModifiedClick and IsModifiedClick("CHATLINK") then linkItem(x.itemID) end
		end)
	end, function(row, x)
		row.item:setItem(x.itemID)
		row.line:SetText(x.place and tostring(x.place) or "")
		row.player:SetText(colorName(x.name or nameOf(x.key), x.key))
		row.list:SetText("#" .. x.order)
		row.status:SetText(wishStatus(x))
	end)

	page.hint = label(page, "GameFontDisableSmall")
	page.hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 10)
	page.hint:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
	page.hint:SetJustifyH("LEFT")
end

local function refreshWishlists(page)
	local s = UI.state
	local info = ns.Wishlist.info()
	local items = wishItems()
	local empty
	if not info or info.entries == 0 then
		empty = "No wishlists yet.\nWhen an officer imports TMB, the wishlists show up here for everyone."
	elseif s.wishSearch ~= "" then
		empty = "Nothing matches."
	else
		empty = "Everything on the wishlists has been received."
	end
	page.list:setItems(items, empty)
	page.headers:showSort(s.wishSort, s.wishSortAsc)
	page.showAll:sync()
	local editor = ns.iAmEditor()
	local gargul = editor and ns.GargulBridge.available()
	page.import:SetShown(editor)
	page.update:SetShown(gargul)
	page.rank:ClearAllPoints()
	page.rank:SetPoint("RIGHT", gargul and page.update or page.import, "LEFT", -8, 0)
	page.rank:SetShown(editor and info ~= nil)
	page.rank:GenerateMenu()
	local text
	if info and info.entries > 0 then
		text = ("Shared by %s on %s.  %s get priority.  Their list = place on their own TMB list."):format(
			nameOf(info.by), longDate(info.at), wishRankLabel(info.minRank))
	else
		text = ""
	end
	if editor and ns.GargulBridge.available() and ns.Wishlist.gargulIsNewer() then
		text = "|cffff8800Gargul has newer TMB data: click From Gargul to share it.|r  " .. text
	end
	page.hint:SetText(text)
end

function UI.showWishlists(search)
	if not ns.Wishlist.enabled() then ns.print(ns.Wishlist.OFF) return end
	UI.state.wishSearch = search or ""
	UI.selectTab("wishlists")
	UI.show()
	local page = pages.wishlists
	if page and page.search then page.search:SetText(UI.state.wishSearch) end
end

---------------------------------------------------------------------- history

-- plain: no colours or links, for entries that were undone.
local function describe(e, plain)
	if e.ty == "S" then
		local what = ("%s: %s +1s set to %d"):format(e.p, ns.kindLabel(e.k), e.d)
		if plain then return what end
		return ("%s: %s +1s set to |cffffffff%d|r"):format(colorName(e.p, ns.key(e.p)), ns.kindLabel(e.k), e.d)
	end
	if e.ty == "R" then
		local what = e.k == "*" and "MS and OS" or ns.kindLabel(e.k)
		if plain then return ("Reset %s +1s for everyone"):format(what) end
		return ("|cffffd100Reset|r %s +1s for everyone"):format(what)
	end
	local change
	if ns.Ledger.isDisenchant(e) then
		change = "received to disenchant"
	elseif e.d == 0 then
		change = ("received (%s, no +1)"):format(ns.kindLabel(e.k))
	else
		change = ("%s %s%d"):format(ns.kindLabel(e.k), e.d > 0 and "+" or "", e.d)
	end
	if plain then
		local s = ("%s  %s"):format(e.p, change)
		if e.i then s = s .. "  [" .. itemName(e.i) .. "]" end
		return s
	end
	local s = ("%s  %s"):format(colorName(e.p, ns.key(e.p)), change)
	if e.i then s = s .. "  " .. itemText(e.i) end
	return s
end

local HISTORY_COLS = {
	{ key = "when", text = "When", width = 110 },
	{ key = "what", text = "Change", width = 440 },
	{ key = "by", text = "By", width = 0 },
}

local function buildHistory(page)
	page.title = label(page, "GameFontNormal")
	page.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 72, -35)

	page.everyone = button(page, "Everyone", 80, function()
		UI.state.historyFor = nil
		UI.refresh()
	end)
	page.everyone:SetHeight(20)
	page.everyone:SetPoint("LEFT", page.title, "RIGHT", 10, 0)

	page.summary = label(page, "GameFontNormalSmall")
	page.summary:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -35)
	page.summary:SetJustifyH("RIGHT")

	local c = HISTORY_COLS
	page.headers, page.list = listInInset(page, c, nil, function(row)
		row.time = cell(row, c[1], "GameFontDisableSmall")
		row.text = cell(row, c[2])
		row.by = cell(row, c[3], "GameFontDisableSmall")
		tooltip(row, function(tt)
			local e = row.data
			if not e then return end
			if e.i then
				tt:SetHyperlink("item:" .. e.i)
				tt:AddLine(" ")
			end
			tt:AddLine(describe(e, true), 1, 1, 1, true)
			tt:AddLine(("By %s on %s"):format(e.by, date("%d %b %Y %H:%M", e.t)), 0.8, 0.8, 0.8)
			if e.x then tt:AddLine(("For the raid on %s"):format(longDate(Ledger.received(e))), 0.8, 0.8, 0.8) end
			if e.n then tt:AddLine(e.n, 1, 0.82, 0, true) end
			local v = Ledger.voidedBy(e.id)
			if v then
				tt:AddLine(("Undone by %s on %s"):format(v.by, date("%d %b %H:%M", v.t)), 1, 0.4, 0.4)
				if v.n then tt:AddLine(v.n, 1, 0.6, 0.6, true) end
			elseif e.ty == "A" and e.d ~= 0 and not Ledger.counting(e) then
				tt:AddLine("Doesn't count any more: a reset came after it.", 0.7, 0.7, 0.7, true)
			end
			if ns.iAmEditor() then tt:AddLine("Right-click to undo.", 0.5, 0.5, 0.5) end
		end)
		row:SetScript("OnClick", function(self, mouse)
			local e = self.data
			if not e then return end
			if mouse == "RightButton" then
				local voided = Ledger.voidedBy(e.id)
				local entries = { { title = true, text = date("%d %b %H:%M", e.t) .. " by " .. e.by } }
				if e.p then entries[#entries + 1] = { text = "Show only " .. e.p, fn = function()
					UI.state.historyFor = ns.key(e.p)
					UI.refresh()
				end } end
				if ns.iAmEditor() and not voided and e.ty ~= "S" then
					entries[#entries + 1] = { text = "Undo", fn = function() ns.Actions.undo(e.id) end }
				end
				UI.menu(self, entries)
			elseif IsModifiedClick and IsModifiedClick("CHATLINK") and e.i then
				linkItem(e.i)
			end
		end)
	end, function(row, e)
		row.time:SetText(date("%d %b %H:%M", e.t))
		local voided = Ledger.voidedBy(e.id)
		local text
		if voided then
			text = GREY .. describe(e, true) .. (e.n and ("  " .. e.n) or "") .. "  (undone)|r"
		else
			text = describe(e)
			if e.n then text = text .. "  |cffaaaaaa" .. e.n .. "|r" end
			if e.ty == "A" and e.d ~= 0 and not Ledger.counting(e) then text = text .. GREY .. "  (not counted)|r" end
		end
		row.text:SetText(text)
		row.by:SetText(e.by)
	end)

	page.reset = button(page, "Reset +1s...", 110, function(self)
		UI.menu(self, {
			{ title = true, text = "Reset +1s for everyone" },
			{ text = "MS only", fn = function() UI.confirmReset("M") end },
			{ text = "OS only", fn = function() UI.confirmReset("O") end },
			{ text = "MS and OS", fn = function() UI.confirmReset("*") end },
		})
	end)
	bottomLeft(page.reset)
	page.export = button(page, "Export standings", 130, function() UI.showExport("standings") end)
	page.export:SetPoint("LEFT", page.reset, "RIGHT", 0, 0)
	page.hint = label(page, "GameFontDisableSmall")
	bottomRight(page.hint, 6)
	page.hint:SetJustifyH("RIGHT")
end

local function refreshHistory(page)
	local key = UI.state.historyFor
	if key then
		local ms, os = Ledger.counts(key)
		page.title:SetText(("%s  MS +%d  OS +%d"):format(colorName(nameOf(key), key), ms, os))
		page.everyone:Show()
	else
		page.title:SetText("Every change, newest first")
		page.everyone:Hide()
	end
	local items = Ledger.history(key)
	page.list:setItems(items, "Nothing yet.")
	page.summary:SetText(("%d %s"):format(#items, #items == 1 and "entry" or "entries"))
	local editor = ns.iAmEditor()
	page.reset:SetShown(editor)
	page.export:SetShown(editor)
	page.hint:SetText(editor and "Hover for details. Right-click to undo." or "Hover for details.")
end

function UI.showHistory(key)
	UI.state.historyFor = key
	UI.selectTab("history")
	UI.show()
end

function UI.showLoot(key)
	UI.state.lootFor = key
	UI.selectTab("loot")
	UI.show()
end

---------------------------------------------------------------------- export

local exportFrame

function UI.exportText(what)
	if what == "loot" then
		local lines = { "Date,Player,Item,Item ID,Spec,+1,Logged by,Note" }
		for _, e in ipairs(lootItems()) do
			lines[#lines + 1] = ("%s,%s,%s,%d,%s,%s,%s,%s"):format(date("%Y-%m-%d", Ledger.received(e)), e.p,
				(itemName(e.i):gsub(",", " ")), e.i, ns.Ledger.isDisenchant(e) and "DE" or ns.kindLabel(e.k),
				e.d > 0 and "yes" or "no", e.by, ((e.n or ""):gsub(",", " ")))
		end
		return table.concat(lines, "\n")
	end
	local rows = {}
	for _, r in pairs(Ledger.standings()) do
		if r.ms ~= 0 or r.os ~= 0 then rows[#rows + 1] = r end
	end
	table.sort(rows, function(a, b) return a.name:lower() < b.name:lower() end)
	local lines = { "Name,MS +1,OS +1,Last item" }
	for _, r in ipairs(rows) do
		local item = r.lastItem and itemName(r.lastItem) or ""
		lines[#lines + 1] = ("%s,%d,%d,%s"):format(r.name, r.ms, r.os, (item:gsub(",", " ")))
	end
	return table.concat(lines, "\n")
end

function UI.showExport(what)
	if not ns.iAmEditor() then return end
	if not exportFrame then
		exportFrame = CreateFrame("Frame", "PlusOneExportFrame", UIParent, "ButtonFrameTemplate")
		ButtonFrameTemplate_HidePortrait(exportFrame)
		ButtonFrameTemplate_HideButtonBar(exportFrame)
		exportFrame:SetSize(460, 360)
		exportFrame:SetPoint("CENTER")
		exportFrame:SetFrameStrata("DIALOG")
		exportFrame:SetToplevel(true)
		exportFrame:EnableMouse(true)
		exportFrame:SetMovable(true)
		exportFrame:RegisterForDrag("LeftButton")
		exportFrame:SetScript("OnDragStart", exportFrame.StartMoving)
		exportFrame:SetScript("OnDragStop", exportFrame.StopMovingOrSizing)
		local hint = label(exportFrame, "GameFontHighlightSmall", "Press Ctrl+C to copy, then paste into a spreadsheet.")
		hint:SetPoint("TOPLEFT", 14, -32)
		local edit = CreateFrame("Frame", nil, exportFrame.Inset, "ScrollingEditBoxTemplate")
		edit:SetPoint("TOPLEFT", 6, -6)
		edit:SetPoint("BOTTOMRIGHT", -22, 6)
		local bar = CreateFrame("EventFrame", nil, exportFrame.Inset, "MinimalScrollBar")
		bar:SetPoint("TOPLEFT", edit, "TOPRIGHT", 6, 0)
		bar:SetPoint("BOTTOMLEFT", edit, "BOTTOMRIGHT", 6, 0)
		ScrollUtil.RegisterScrollBoxWithScrollBar(edit:GetScrollBox(), bar)
		exportFrame.edit = edit
		tinsert(UISpecialFrames, "PlusOneExportFrame")
	end
	exportFrame:SetTitle(what == "loot" and "Export loot (CSV)" or "Export standings (CSV)")
	exportFrame.edit:SetText(UI.exportText(what))
	exportFrame:Show()
	local box = exportFrame.edit:GetEditBox()
	box:SetFocus()
	box:HighlightText()
end

-- Officers paste TMB's export here (the text from TMB's Gargul export).
local importFrame

function UI.showTMBImport()
	if not ns.iAmEditor() then return end
	if not importFrame then
		importFrame = CreateFrame("Frame", "PlusOneTMBImportFrame", UIParent, "ButtonFrameTemplate")
		ButtonFrameTemplate_HidePortrait(importFrame)
		importFrame:SetSize(460, 380)
		importFrame:SetPoint("CENTER")
		importFrame:SetFrameStrata("DIALOG")
		importFrame:SetToplevel(true)
		importFrame:EnableMouse(true)
		importFrame:SetMovable(true)
		importFrame:RegisterForDrag("LeftButton")
		importFrame:SetScript("OnDragStart", importFrame.StartMoving)
		importFrame:SetScript("OnDragStop", importFrame.StopMovingOrSizing)
		importFrame:SetTitle("Import TMB wishlists")
		local hint = label(importFrame, "GameFontHighlightSmall",
			"On TMB, open your guild's exports, copy the Gargul export and paste it here (Ctrl+V).")
		hint:SetPoint("TOPLEFT", 14, -32)
		hint:SetPoint("RIGHT", importFrame, "RIGHT", -14, 0)
		hint:SetJustifyH("LEFT")
		local edit = CreateFrame("Frame", nil, importFrame.Inset, "ScrollingEditBoxTemplate")
		edit:SetPoint("TOPLEFT", 6, -6)
		edit:SetPoint("BOTTOMRIGHT", -22, 6)
		local bar = CreateFrame("EventFrame", nil, importFrame.Inset, "MinimalScrollBar")
		bar:SetPoint("TOPLEFT", edit, "TOPRIGHT", 6, 0)
		bar:SetPoint("BOTTOMLEFT", edit, "BOTTOMRIGHT", 6, 0)
		ScrollUtil.RegisterScrollBoxWithScrollBar(edit:GetScrollBox(), bar)
		importFrame.edit = edit
		importFrame.status = label(importFrame, "GameFontHighlightSmall")
		importFrame.status:SetPoint("BOTTOMLEFT", 12, 8)
		importFrame.status:SetPoint("RIGHT", importFrame, "RIGHT", -120, 0)
		importFrame.status:SetJustifyH("LEFT")
		importFrame.go = button(importFrame, "Import", 100, function()
			local ok, err = ns.TMB.import(importFrame.edit:GetEditBox():GetText())
			if ok then
				importFrame:Hide()
			else
				importFrame.status:SetText("|cffff4040" .. (err or "Couldn't import that.") .. "|r")
			end
		end)
		importFrame.go:SetPoint("BOTTOMRIGHT", -6, 4)
		tinsert(UISpecialFrames, "PlusOneTMBImportFrame")
	end
	importFrame.edit:SetText("")
	importFrame.status:SetText("")
	importFrame:Show()
	importFrame.edit:GetEditBox():SetFocus()
end

---------------------------------------------------------------------- data (export & import)

-- A scrolling text box with its scroll bar.
local function textArea(parent)
	local edit = CreateFrame("Frame", nil, parent, "ScrollingEditBoxTemplate")
	local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", edit, "TOPRIGHT", 6, 0)
	bar:SetPoint("BOTTOMLEFT", edit, "BOTTOMRIGHT", 6, 0)
	ScrollUtil.RegisterScrollBoxWithScrollBar(edit:GetScrollBox(), bar)
	local bg = parent:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", edit, "TOPLEFT", -4, 4)
	bg:SetPoint("BOTTOMRIGHT", edit, "BOTTOMRIGHT", 4, -4)
	bg:SetColorTexture(0, 0, 0, 0.35)
	return edit
end

local function buildData(page)
	local inset = frame.Inset
	local left = CreateFrame("Frame", nil, page)
	left:SetPoint("TOPLEFT", inset, "TOPLEFT", 12, -10)
	left:SetPoint("BOTTOMRIGHT", inset, "BOTTOM", -8, 8)
	local right = CreateFrame("Frame", nil, page)
	right:SetPoint("TOPLEFT", inset, "TOP", 8, -10)
	right:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -12, 8)

	page.intro = label(page, "GameFontHighlightSmall",
		"Move PlusOne data by hand, for example from an officer who won't be online with the rest of you.")
	page.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", 72, -36)

	------------------------------------------------ export (left)
	local h = heading(left, "Send your data")
	h:SetPoint("TOPLEFT", 0, 0)
	page.outNote = label(left, "GameFontDisableSmall")
	page.outNote:SetPoint("TOPLEFT", 0, -26)
	page.outNote:SetPoint("RIGHT", left, "RIGHT", -4, 0)
	page.outNote:SetWordWrap(true)
	page.outNote:SetJustifyH("LEFT")
	page.export = button(left, "Create export", 130, function()
		local text, n = ns.Transfer.export()
		if not text then
			page.outStatus:SetText("|cffff4040" .. (n or "Couldn't create the export.") .. "|r")
			return
		end
		page.out:SetText(text)
		local box = page.out:GetEditBox()
		box:SetFocus()
		box:HighlightText()
		page.outStatus:SetText(("%d changes, %d characters. Copy it with Ctrl+C."):format(n, #text))
	end)
	page.export:SetPoint("TOPLEFT", 0, -78)
	page.outStatus = label(left, "GameFontHighlightSmall")
	page.outStatus:SetPoint("LEFT", page.export, "RIGHT", 8, 0)
	page.outStatus:SetPoint("RIGHT", left, "RIGHT", -4, 0)
	page.outStatus:SetJustifyH("LEFT")
	page.out = textArea(left)
	page.out:SetPoint("TOPLEFT", 4, -112)
	page.out:SetPoint("BOTTOMRIGHT", -22, 4)

	------------------------------------------------ import (right)
	local h2 = heading(right, "Bring in data")
	h2:SetPoint("TOPLEFT", 0, 0)
	local inNote = label(right, "GameFontDisableSmall",
		"Paste another officer's export (Ctrl+V), then Import. PlusOne adds only what it doesn't have yet, so importing twice, or syncing with them later, never doubles anything. Only changes made by officers are taken. Everyone else gets the new data by syncing with you.")
	inNote:SetPoint("TOPLEFT", 0, -26)
	inNote:SetPoint("RIGHT", right, "RIGHT", -4, 0)
	inNote:SetWordWrap(true)
	inNote:SetJustifyH("LEFT")
	page.inBox = textArea(right)
	page.inBox:SetPoint("TOPLEFT", 4, -112)
	page.inBox:SetPoint("BOTTOMRIGHT", -22, 62)
	page.import = button(right, "Import", 110, function()
		local r, err = ns.Transfer.import(page.inBox:GetEditBox():GetText())
		if not r then
			page.inStatus:SetText("|cffff4040" .. (err or "Couldn't import that.") .. "|r")
			return
		end
		local msg = ns.Transfer.describe(r)
		page.inStatus:SetText((r.added > 0 and "|cff7fd17f" or "") .. msg .. (r.added > 0 and "|r" or ""))
		ns.print(msg)
		if r.added > 0 then page.inBox:SetText("") end
	end)
	page.import:SetPoint("BOTTOMLEFT", 0, 30)
	page.inStatus = label(right, "GameFontHighlightSmall")
	page.inStatus:SetPoint("TOPLEFT", page.import, "BOTTOMLEFT", 2, -6)
	page.inStatus:SetPoint("RIGHT", right, "RIGHT", -4, 0)
	page.inStatus:SetWordWrap(true)
	page.inStatus:SetJustifyH("LEFT")
end

local function refreshData(page)
	local n = #Ledger.allEncoded()
	page.outNote:SetText(("Everything your PlusOne has (%d changes): items, +1s, undos, resets and guild settings, as one block of text. Send it to another officer, for example in Discord, where long text becomes a file."):format(n))
end

---------------------------------------------------------------------- settings

local function copyRankPrio(map)
	if type(map) ~= "table" then return nil end
	local out = {}
	for i, t in pairs(map) do out[i] = t end
	return out
end

-- Rank priority when it's first turned on: the rank called Raider and every rank above
-- it (guild master, officers, raid leads) as raiders; a rank with "trial" in its name
-- as trials, or if there isn't one, the rank just below Raider (often called Member);
-- the rest as alts. Without a Raider rank, every rank starts as a raider.
local function defaultRankPrio()
	local maxIndex = -1
	for i in pairs(Guild.ranks) do if i > maxIndex then maxIndex = i end end
	local raider = ns.Wishlist.defaultMinRank() or maxIndex
	local trial
	for i = raider + 1, maxIndex do
		if (Guild.ranks[i] or ""):lower():find("trial", 1, true) then trial = trial or i end
	end
	trial = trial or (raider < maxIndex and raider + 1 or nil)
	local map = {}
	for i = 0, maxIndex do
		if i <= raider then map[i] = 1 elseif i == trial then map[i] = 2 else map[i] = 3 end
	end
	return map
end
UI.defaultRankPrio = defaultRankPrio

-- The menu behind the Rank priority button: off, or each rank as raider, trial or alt.
function UI.rankPrioMenu(owner, draft)
	local entries = { { title = true, text = "Rank priority on rolls" } }
	local map = draft.rankPrio
	if map then
		entries[#entries + 1] = { text = "Turn off", fn = function() draft.rankPrio = nil UI.refresh() end }
		entries[#entries + 1] = { divider = true }
		local maxIndex = -1
		for i in pairs(Guild.ranks) do if i > maxIndex then maxIndex = i end end
		for i = 0, maxIndex do
			local sub = {}
			for t, tierName in ipairs(ns.Rolls.TIERS) do
				local mark = (map[i] or 3) == t and "|cff00ff00> |r" or "   "
				sub[#sub + 1] = { text = mark .. tierName, fn = function() map[i] = t UI.refresh() end }
			end
			entries[#entries + 1] = { text = ("%s: %s"):format(Guild.rankName(i), ns.Rolls.TIERS[map[i] or 3]), sub = sub }
		end
	else
		entries[#entries + 1] = { text = "Turn on", fn = function() draft.rankPrio = defaultRankPrio() UI.refresh() end }
	end
	UI.menu(owner, entries)
end

-- "Raider: Guild Master, Officer, Raider", one line per tier, for the tooltip.
local function rankPrioLines(map)
	local lines = {}
	if not map then return lines end
	local maxIndex = -1
	for i in pairs(Guild.ranks) do if i > maxIndex then maxIndex = i end end
	for t, tierName in ipairs(ns.Rolls.TIERS) do
		local names = {}
		for i = 0, maxIndex do if (map[i] or 3) == t then names[#names + 1] = Guild.rankName(i) end end
		if #names > 0 then lines[#lines + 1] = tierName .. ": " .. table.concat(names, ", ") end
	end
	return lines
end

local function draftFrom(cfg)
	local trusted = {}
	for k, v in pairs(cfg.trusted) do trusted[k] = v end
	return {
		rank = cfg.rank, trusted = trusted, quality = cfg.quality,
		msMin = cfg.msMin, msMax = cfg.msMax, osMin = cfg.osMin, osMax = cfg.osMax,
		wishlists = cfg.wishlists ~= false, quiet = cfg.quiet == true, rankPrio = copyRankPrio(cfg.rankPrio),
	}
end

local function buildSettings(page)
	local inset = frame.Inset
	local left = CreateFrame("Frame", nil, page)
	left:SetPoint("TOPLEFT", inset, "TOPLEFT", 12, -10)
	left:SetPoint("BOTTOMRIGHT", inset, "BOTTOM", -8, 8)
	local right = CreateFrame("Frame", nil, page)
	right:SetPoint("TOPLEFT", inset, "TOP", 8, -10)
	right:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -12, 8)

	page.intro = label(page, "GameFontHighlightSmall")
	page.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", 72, -36)

	------------------------------------------------ guild settings (left)
	local y = 0
	local h = heading(left, "Guild settings")
	h:SetPoint("TOPLEFT", 0, y)
	y = y - 26
	page.guildNote = label(left, "GameFontDisableSmall")
	page.guildNote:SetPoint("TOPLEFT", 0, y)
	page.guildNote:SetPoint("RIGHT", left, "RIGHT", 0, 0)
	page.guildNote:SetWordWrap(true)
	y = y - 36

	local rankLabel = label(left, "GameFontNormalSmall", "Who can add and change +1s")
	rankLabel:SetPoint("TOPLEFT", 0, y)
	y = y - 16
	page.rank = dropdown(left, 220, function(_, root)
		local maxIndex = -1
		for i in pairs(Guild.ranks) do if i > maxIndex then maxIndex = i end end
		for i = 0, maxIndex do
			local text = i == 0 and Guild.rankName(0) or ("%s and above"):format(Guild.rankName(i))
			root:CreateRadio(text, function(v) return page.draft and page.draft.rank == v end, function(v)
				page.draft.rank = v
				UI.refresh()
			end, i)
		end
	end)
	page.rank:SetPoint("TOPLEFT", 0, y - 4)
	y = y - 36

	local trustedLabel = label(left, "GameFontNormalSmall", "Also allowed (for example a raid leader of a lower rank)")
	trustedLabel:SetPoint("TOPLEFT", 0, y)
	y = y - 18
	page.trustedAdd = editBox(left, 150)
	page.trustedAdd:SetPoint("TOPLEFT", 6, y)
	page.trustedAddButton = button(left, "Add", 60, function()
		local name = ns.normalizeTyped(page.trustedAdd:GetText() or "")
		if name then
			page.draft.trusted[name:lower()] = name
			page.trustedAdd:SetText("")
			UI.refresh()
		end
	end)
	page.trustedAddButton:SetPoint("LEFT", page.trustedAdd, "RIGHT", 6, 0)
	page.trustedAdd:SetScript("OnEnterPressed", function() page.trustedAddButton:Click() end)
	page.trustedRemove = button(left, "Remove...", 80, function(self)
		local entries = { { title = true, text = "Remove from the list" } }
		for key, name in pairs(page.draft.trusted) do
			entries[#entries + 1] = { text = name, fn = function()
				page.draft.trusted[key] = nil
				UI.refresh()
			end }
		end
		UI.menu(self, entries)
	end)
	page.trustedRemove:SetPoint("LEFT", page.trustedAddButton, "RIGHT", 2, 0)
	y = y - 24
	page.trustedList = label(left, "GameFontHighlightSmall")
	page.trustedList:SetPoint("TOPLEFT", 2, y)
	page.trustedList:SetPoint("RIGHT", left, "RIGHT", 0, 0)
	page.trustedList:SetWordWrap(true)
	y = y - 30

	local rangeLabel = label(left, "GameFontNormalSmall", "Roll ranges")
	rangeLabel:SetPoint("TOPLEFT", 0, y)
	y = y - 20
	local msLabel = label(left, "GameFontHighlightSmall", "MS")
	msLabel:SetPoint("TOPLEFT", 2, y - 3)
	page.msMin = editBox(left, 40, true)
	page.msMin:SetPoint("LEFT", msLabel, "RIGHT", 10, 0)
	local dash1 = label(left, "GameFontHighlightSmall", "-")
	dash1:SetPoint("LEFT", page.msMin, "RIGHT", 4, 0)
	page.msMax = editBox(left, 50, true)
	page.msMax:SetPoint("LEFT", dash1, "RIGHT", 8, 0)
	local osLabel = label(left, "GameFontHighlightSmall", "OS")
	osLabel:SetPoint("LEFT", page.msMax, "RIGHT", 18, 0)
	page.osMin = editBox(left, 40, true)
	page.osMin:SetPoint("LEFT", osLabel, "RIGHT", 10, 0)
	local dash2 = label(left, "GameFontHighlightSmall", "-")
	dash2:SetPoint("LEFT", page.osMin, "RIGHT", 4, 0)
	page.osMax = editBox(left, 50, true)
	page.osMax:SetPoint("LEFT", dash2, "RIGHT", 8, 0)
	y = y - 32

	local qualityLabel = label(left, "GameFontNormalSmall", "Lowest quality from Gargul")
	qualityLabel:SetPoint("TOPLEFT", 0, y)
	local prioLabel = label(left, "GameFontNormalSmall", "Rank priority on rolls")
	prioLabel:SetPoint("TOPLEFT", 172, y)
	y = y - 16
	page.quality = dropdown(left, 160, function(_, root)
		for q = 0, 5 do
			local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
			local text = color and color.hex and (color.hex .. QUALITY_NAMES[q] .. "|r") or QUALITY_NAMES[q]
			root:CreateRadio(text, function(v) return page.draft and page.draft.quality == v end, function(v)
				page.draft.quality = v
				UI.refresh()
			end, q)
		end
	end)
	page.quality:SetPoint("TOPLEFT", 0, y - 4)
	page.rankPrio = button(left, "Off", 150, function(self)
		if page.draft then UI.rankPrioMenu(self, page.draft) end
	end)
	page.rankPrio:SetPoint("TOPLEFT", 172, y - 4)
	tooltip(page.rankPrio, function(tt)
		tt:AddLine("Rank priority on rolls")
		tt:AddLine("Raiders go first, then trials, then alts. Click to turn it on and set each guild rank (officers too) as a raider, trial or alt.", 1, 1, 1, true)
		tt:AddLine("Main spec still comes before off spec, so an alt's MS roll beats a raider's OS roll. Within the same group: fewer +1s, then the higher roll. Only in raids that count +1s.", 1, 1, 1, true)
		for _, l in ipairs(rankPrioLines(page.draft and page.draft.rankPrio)) do tt:AddLine(l, 0.7, 0.9, 1, true) end
	end)
	y = y - 36

	page.wishlists = checkbox(left, "Use TMB wishlists",
		function() return page.draft and page.draft.wishlists end,
		function(v) if page.draft then page.draft.wishlists = v end UI.refresh() end)
	page.wishlists:SetPoint("TOPLEFT", -4, y)
	tooltip(page.wishlists, function(tt)
		tt:AddLine("TMB wishlists")
		tt:AddLine("On: raiders with an item on their TMB wishlist go first for a main spec roll, then fewer +1s, then the roll.", 1, 1, 1, true)
		tt:AddLine("Off: rolls are ranked by +1s only. The Wishlists tab and the wishlist lines are hidden, and TMB imports aren't shared. The lists are kept, so turning this back on brings them back.", 1, 1, 1, true)
	end)
	page.quiet = checkbox(left, "Quiet raid chat",
		function() return page.draft and page.draft.quiet end,
		function(v) if page.draft then page.draft.quiet = v end UI.refresh() end)
	page.quiet:SetPoint("LEFT", page.wishlists, "LEFT", 170, 0)
	tooltip(page.quiet, function(tt)
		tt:AddLine("Quiet raid chat")
		tt:AddLine("PlusOne posts only what players without the addon need: the roll call (\"You have 30 seconds to roll on...\"), a tie reroll, and who won (\"Rai won [item] with 38 (MS +1).\").", 1, 1, 1, true)
		tt:AddLine("Not posted: the countdown, Stop your rolls!, who's first, ties, disenchants, +1 changes and whether a raid counts +1s. Raiders with PlusOne still see everything in their own windows.", 1, 1, 1, true)
		tt:AddLine("For everyone in the guild's PlusOne.", 0.7, 0.7, 0.7, true)
	end)
	y = y - 34

	page.save = button(left, "Save", 90, function()
		local d = page.draft
		local cfg = {
			rank = d.rank, trusted = d.trusted, quality = d.quality, wishlists = d.wishlists, quiet = d.quiet,
			rankPrio = d.rankPrio,
			msMin = tonumber(page.msMin:GetText()) or d.msMin, msMax = tonumber(page.msMax:GetText()) or d.msMax,
			osMin = tonumber(page.osMin:GetText()) or d.osMin, osMax = tonumber(page.osMax:GetText()) or d.osMax,
		}
		if cfg.msMax <= cfg.msMin or cfg.osMax <= cfg.osMin then
			ns.print("Each roll range needs a higher top than bottom.")
			return
		end
		if cfg.msMin == cfg.osMin and cfg.msMax == cfg.osMax then
			ns.print("MS and OS need different roll ranges.")
			return
		end
		if ns.Actions.saveConfig(cfg) then
			page.draft = nil
			ns.print("Guild settings saved and sent to the guild.")
			UI.refresh()
		end
	end)
	page.save:SetPoint("TOPLEFT", 0, y)
	page.discard = button(left, "Undo changes", 110, function()
		page.draft = nil
		UI.refresh()
	end)
	page.discard:SetPoint("LEFT", page.save, "RIGHT", 4, 0)
	y = y - 26
	page.changedBy = label(left, "GameFontDisableSmall")
	page.changedBy:SetPoint("TOPLEFT", 0, y)

	------------------------------------------------ yours (right)
	y = 0
	h = heading(right, "Just for you")
	h:SetPoint("TOPLEFT", 0, y)
	y = y - 24
	local s = function() return ns.db.settings end
	local function place(cb, tipTitle, tipText)
		cb:SetPoint("TOPLEFT", -4, y)
		if tipTitle then
			tooltip(cb, function(tt)
				tt:AddLine(tipTitle)
				tt:AddLine(tipText, 1, 1, 1, true)
			end)
		end
		y = y - 26
	end
	page.autoGargul = checkbox(right, "Log the Gargul awards I hand out",
		function() return s().autoGargul end, function(v) s().autoGargul = v end)
	place(page.autoGargul, "Gargul awards",
		"Every item you award to a guild member is logged. It counts as a +1 only when you tick Gargul's +1 box (an OS +1 when you tick its offspec box too), so quest items and recipes stay free. In a raid that doesn't count +1s, nothing gets a +1. Disenchants are skipped. Turned off, only awards with Gargul's +1 box ticked are logged.")
	page.gargulPlusOnes = checkbox(right, "Keep Gargul's +1s in sync",
		function() return s().gargulPlusOnes end, function(v)
			s().gargulPlusOnes = v
			if v then ns.GargulBridge.exportPlusOnes() end
		end)
	place(page.gargulPlusOnes, "Gargul's +1s",
		"Gargul's roll table shows each roller's +1s for what they rolled (MS or OS). Changing a +1 with the arrows in Gargul's +1 window logs it here too. Players outside the guild are left alone.")
	page.announce = checkbox(right, "Post +1s I give in raid chat",
		function() return s().announce end, function(v) s().announce = v end)
	place(page.announce)

	y = y - 4
	local rollLabel = label(right, "GameFontNormalSmall", "Open the roll window when an item is up")
	rollLabel:SetPoint("TOPLEFT", 0, y)
	y = y - 16
	page.rollWindow = dropdown(right, 220, function(_, root)
		local opts = {
			{ "officers", "If I can change +1s" },
			{ "everyone", "Always" },
			{ "never", "Never (use /po roll)" },
		}
		for _, o in ipairs(opts) do
			root:CreateRadio(o[2], function(v) return s().rollWindow == v end, function(v)
				s().rollWindow = v
				UI.refresh()
			end, o[1])
		end
	end)
	page.rollWindow:SetPoint("TOPLEFT", 0, y - 4)
	y = y - 40

	local buttonsLabel = label(right, "GameFontNormalSmall", "Show MS / OS / Pass buttons when an item is up")
	buttonsLabel:SetPoint("TOPLEFT", 0, y)
	y = y - 16
	page.rollButtons = dropdown(right, 220, function(_, root)
		for _, o in ipairs({ "auto", "always", "never" }) do
			root:CreateRadio(ns.RollPopup.modeText(o), function(v) return ns.RollPopup.mode() == v end, function(v)
				ns.RollPopup.setMode(v)
				UI.refresh()
			end, o)
		end
	end)
	page.rollButtons:SetPoint("TOPLEFT", 0, y - 4)
	-- Hooked, not set: the dropdown template has its own hover handlers.
	page.rollButtons:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Roll window")
		GameTooltip:AddLine("When the loot master opens rolls on an item, a window offers Main spec, Off spec and Pass, each rolling the guild's range for you. Gargul and LootReserve show their own roll windows, so by default you don't get both (except in a PlusOne loot session). Everyone can change this with /po buttons.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	page.rollButtons:HookScript("OnLeave", function() GameTooltip:Hide() end)
	y = y - 32
	page.skipUnusable = checkbox(right, "Skip items I can't use",
		function() return s().skipUnusable ~= false end, function(v) s().skipUnusable = v end)
	place(page.skipUnusable, "Skip items I can't use",
		"No roll window for items your character can't use: armor you can't wear (like plate), weapons your class can't use, other classes' tier tokens, or a level or profession you don't have. In a loot session PlusOne tells the loot master you pass. You can still /roll for it yourself.")
	y = y - 4

	h = heading(right, "Status")
	h:SetPoint("TOPLEFT", 0, y)
	y = y - 24
	page.status = label(right, "GameFontHighlightSmall")
	page.status:SetPoint("TOPLEFT", 0, y)
	page.status:SetPoint("RIGHT", right, "RIGHT", 0, 0)
	page.status:SetWordWrap(true)
	page.status:SetJustifyV("TOP")
	page.status:SetSpacing(3)

	page.sync = button(page, "Sync now", 100, function() ns.Sync.now() end)
	bottomLeft(page.sync)
	page.who = button(page, "Who has PlusOne?", 140, function() ns.Sync.who() end)
	page.who:SetPoint("LEFT", page.sync, "RIGHT", 0, 0)
end

local function refreshSettings(page)
	local cfg = Ledger.config()
	local canEdit = ns.iCanConfigure()
	if not canEdit then page.draft = nil end -- view only: always show what's saved
	local fresh = not page.draft
	page.draft = page.draft or draftFrom(cfg)
	local d = page.draft

	page.intro:SetText(canEdit and "Guild settings are shared with everyone once you save them."
		or "Only officer ranks can change the guild settings.")
	page.guildNote:SetText("Everyone in the guild can see standings and loot. Only the ranks below, and the people on the list, can change them.")
	page.rank:GenerateMenu()
	local names = {}
	for _, n in pairs(d.trusted) do names[#names + 1] = n end
	table.sort(names)
	page.trustedList:SetText(#names > 0 and table.concat(names, ", ") or (GREY .. "Nobody|r"))
	if fresh or not page.msMin:HasFocus() then page.msMin:SetText(tostring(d.msMin)) end
	if fresh or not page.msMax:HasFocus() then page.msMax:SetText(tostring(d.msMax)) end
	if fresh or not page.osMin:HasFocus() then page.osMin:SetText(tostring(d.osMin)) end
	if fresh or not page.osMax:HasFocus() then page.osMax:SetText(tostring(d.osMax)) end
	page.quality:GenerateMenu()
	page.rankPrio:SetText(d.rankPrio and "On (click to set ranks)" or "Off")
	page.wishlists:sync()
	page.quiet:sync()

	for _, w in ipairs({ page.rank, page.trustedAdd, page.trustedAddButton, page.trustedRemove,
		page.msMin, page.msMax, page.osMin, page.osMax, page.quality, page.rankPrio, page.wishlists, page.quiet, page.save, page.discard }) do
		w:SetEnabled(canEdit)
	end
	local ce = Ledger.configEntry()
	if ce then
		page.changedBy:SetText(("Last changed by %s, %s"):format(ce.by, date("%d %b %H:%M", ce.t)))
	else
		page.changedBy:SetText("Using the defaults so far.")
	end

	local bridge = ns.GargulBridge.available()
	page.autoGargul:sync()
	page.autoGargul:SetEnabled(bridge)
	page.gargulPlusOnes:sync()
	page.gargulPlusOnes:SetEnabled(bridge)
	page.announce:sync()
	page.skipUnusable:sync()
	page.rollWindow:GenerateMenu()
	page.rollButtons:GenerateMenu()

	local role = ns.iAmEditor() and "|cff20ff20can change +1s|r" or "can view (not change)"
	local peers, same = 0, 0
	local myN, myH = Ledger.digest()
	for _, p in pairs(ns.Sync.peers) do
		if GetTime() - p.seen < 3600 then
			peers = peers + 1
			if p.n == myN and p.h == ns.base36(myH) then same = same + 1 end
		end
	end
	local lines = {
		("You %s in %s."):format(role, Guild.name or "no guild"),
		("%d entries, %d items logged. Gargul %s."):format(Ledger.count(), #Ledger.loot(), bridge and "found" or "not installed"),
		("Heard from %d member%s with PlusOne in the last hour, %d with the same data."):format(peers, peers == 1 and "" or "s", same),
	}
	if ns.inGroup() then
		local by = ns.Raid.decidedBy()
		if not ns.Raid.known() then
			lines[#lines + 1] = "This raid counts +1s (nobody has said otherwise)."
		elseif ns.Raid.counting() then
			lines[#lines + 1] = ("This raid counts +1s (%s said so)."):format(by or "an officer")
		else
			lines[#lines + 1] = ("|cffff8800This raid doesn't count +1s|r (%s said so)."):format(by or "an officer")
		end
	end
	if ns.Sync.pendingCount() > 0 then
		lines[#lines + 1] = ("%d entries waiting until the roster shows their author can change +1s."):format(ns.Sync.pendingCount())
	end
	if ns.Comm.waitingForLockdown then
		lines[#lines + 1] = "|cffff8800Addon messages are paused during this fight. Changes go out after it.|r"
	end
	page.status:SetText(table.concat(lines, "\n"))
end

---------------------------------------------------------------------- window

local TABS = {
	{ id = "standings", text = "Standings", build = buildStandings, refresh = refreshStandings },
	{ id = "loot", text = "Loot", build = buildLoot, refresh = refreshLoot },
	-- Hidden when the guild settings turn wishlists off.
	{ id = "wishlists", text = "Wishlists", build = buildWishlists, refresh = refreshWishlists, wishlists = true },
	{ id = "history", text = "History", build = buildHistory, refresh = refreshHistory },
	-- Only for those who can change +1s (Guild Master, the chosen ranks, the "Also allowed" list).
	{ id = "settings", text = "Settings", build = buildSettings, refresh = refreshSettings, officersOnly = true },
	-- Export and import, for the same people.
	{ id = "data", text = "Data", build = buildData, refresh = refreshData, officersOnly = true },
}

local function savePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.ui.main = { point = point, relPoint = relPoint, x = x, y = y }
end

local function build()
	setupPopups()
	frame = CreateFrame("Frame", "PlusOneFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetPortraitToAsset(PORTRAIT)
	frame:SetTitle("PlusOne")
	local pos = ns.db.ui.main
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("CENTER")
	end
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
	frame:Hide()
	tinsert(UISpecialFrames, "PlusOneFrame")

	for i, t in ipairs(TABS) do
		local tab = CreateFrame("Button", "PlusOneFrameTab" .. i, frame, "PanelTabButtonTemplate")
		tab:SetID(i)
		tab:SetText(t.text)
		tab:SetScript("OnClick", function()
			PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
			UI.selectTab(t.id)
		end)
		if i == 1 then tab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 11, 2) end
		t.index = i
		t.tab = tab

		local page = CreateFrame("Frame", nil, frame)
		page:SetAllPoints(frame)
		page:Hide()
		pages[t.id] = page
		t.build(page)
	end
	PanelTemplates_SetNumTabs(frame, #TABS)

	frame:SetScript("OnShow", function()
		PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
		UI.refresh()
	end)
	frame:SetScript("OnHide", function() PlaySound(SOUNDKIT.IG_CHARACTER_INFO_CLOSE) end)
end

function UI.selectTab(id)
	UI.state.tab = id
	if frame then UI.refresh() end
end

function UI.refreshButtons()
	local page = pages.standings
	if page and page.adjust then page.adjust:SetEnabled(UI.state.selected ~= nil) end
end

function UI.refresh()
	if not frame or not frame:IsShown() then return end
	frame:SetTitle(Guild.name and ("PlusOne - " .. Guild.name) or "PlusOne")
	local editor = ns.iAmEditor()
	local wishlists = ns.Wishlist.enabled()
	local prev
	for _, t in ipairs(TABS) do
		local shown = true
		if t.officersOnly then shown = editor end
		if t.wishlists then shown = wishlists end
		t.tab:SetShown(shown)
		if not shown and UI.state.tab == t.id then UI.state.tab = "standings" end
		-- Each shown tab sits next to the one before it, so a hidden one leaves no gap.
		if shown then
			t.tab:ClearAllPoints()
			if prev then
				t.tab:SetPoint("TOPLEFT", prev, "TOPRIGHT", 3, 0)
			else
				t.tab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 11, 2)
			end
			prev = t.tab
		end
	end
	for _, t in ipairs(TABS) do
		local active = UI.state.tab == t.id
		pages[t.id]:SetShown(active)
		if active then
			PanelTemplates_SetTab(frame, t.index)
			t.refresh(pages[t.id])
		end
	end
end

local function refreshSoon()
	if refreshPending or not frame or not frame:IsShown() then return end
	refreshPending = ns.after(0.2, function()
		refreshPending = nil
		UI.refresh()
	end)
end
UI.refreshSoon = refreshSoon

-- A tab's page, once built (for tests and other modules).
function UI.page(id)
	return pages[id]
end

function UI.show()
	if not ns.db then return end
	if not frame then build() end
	frame:Show()
	UI.refresh()
end

function UI.toggle()
	if frame and frame:IsShown() then frame:Hide() else UI.show() end
end

for _, event in ipairs({ "PLUSONE_LEDGER_CHANGED", "PLUSONE_ROSTER", "PLUSONE_GROUP", "PLUSONE_PEERS", "PLUSONE_RAID_MODE",
	"PLUSONE_COMM_LOCKDOWN", "PLUSONE_COMM_RESUMED", "PLUSONE_WISHLIST", "GET_ITEM_INFO_RECEIVED" }) do
	ns.on(event, refreshSoon)
end

function PlusOne_OnAddonCompartmentClick()
	UI.toggle()
end
