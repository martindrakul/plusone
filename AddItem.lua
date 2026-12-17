-- The Add Item window: officers log an item someone received, for tonight's raid or
-- one in the past, with or without a +1. It stays open after adding, so a whole raid's
-- loot can be entered one item after another.

local _, ns = ...

local AddItem = {}
ns.AddItem = AddItem

local UI, Guild = ns.UI, ns.Guild

local DAY = 86400
local MANY = 30   -- more guild members than this: the player list is split by first letter

local f
local state = { key = nil, itemID = nil, day = nil, kind = "M", plus = true }

-- Noon on a calendar day, local time (noon so a daylight saving change can't move the date).
local function noon(t)
	local d = date("*t", t)
	return time({ year = d.year, month = d.month, day = d.day, hour = 12 })
end

local function today()
	return noon(time())
end

-- An item from a link, an item ID, a Wowhead link, or a name the game already knows.
function AddItem.parse(text)
	text = ns.trim(text or "")
	if text == "" then return nil end
	local id = tonumber(text:match("|Hitem:(%d+)")) or tonumber(text:match("item[=:](%d+)")) or tonumber(text:match("^(%d+)$"))
	if id then return id > 0 and id or nil end
	local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local _, link = getInfo(text)
	return link and tonumber(link:match("|Hitem:(%d+)")) or nil
end

local function members()
	local list = {}
	for key, m in pairs(Guild.members) do list[#list + 1] = { key = key, name = m.name } end
	table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
	return list
end

local function playerMenu(_, root)
	local function radio(parent, key, name)
		parent:CreateRadio(UI.colorName(name, key), function(k) return state.key == k end, function(k)
			state.key = k
			AddItem.refresh()
		end, key)
	end
	local list = members()
	if ns.inGroup() then
		local group, any = Guild.groupKeys(), false
		for _, m in ipairs(list) do
			if group[m.key] then
				if not any then root:CreateTitle("In your group") any = true end
				radio(root, m.key, m.name)
			end
		end
		if any then
			root:CreateDivider()
			root:CreateTitle("Everyone")
		end
	end
	if #list <= MANY then
		for _, m in ipairs(list) do radio(root, m.key, m.name) end
		if root.SetScrollMode then root:SetScrollMode(400) end
	else
		local letters = {}
		for _, m in ipairs(list) do
			local letter = m.name:sub(1, 1):upper()
			if not letters[letter] then letters[letter] = root:CreateButton(letter) end
			radio(letters[letter], m.key, m.name)
		end
	end
end

local function setItem(itemID)
	state.itemID = itemID
	AddItem.refresh()
end

local function build()
	f = CreateFrame("Frame", "PlusOneAddItemFrame", UIParent, "ButtonFrameTemplate")
	ButtonFrameTemplate_HidePortrait(f)
	f:SetSize(360, 420)
	f:SetPoint("CENTER", 220, 0)
	f:SetTitle("Add Item")
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:Hide()
	tinsert(UISpecialFrames, "PlusOneAddItemFrame")

	local inset = f.Inset
	local y = -12
	local function caption(text)
		local l = UI.label(inset, "GameFontNormalSmall", text)
		l:SetPoint("TOPLEFT", 14, y)
		y = y - 16
		return l
	end

	caption("Player")
	f.player = UI.dropdown(inset, 220, playerMenu)
	f.player:SetDefaultText("Pick a guild member")
	f.player:SetPoint("TOPLEFT", 12, y - 2)
	y = y - 40

	caption("Item")
	f.item = UI.editBox(inset, 290)
	f.item:SetPoint("TOPLEFT", 20, y)
	f.item:SetScript("OnTextChanged", function(self) setItem(AddItem.parse(self:GetText())) end)
	f.item:SetScript("OnEnterPressed", function(self)
		self:ClearFocus()
		AddItem.submit()
	end)
	local function takeCursorItem()
		local kind, itemID = GetCursorInfo()
		if kind == "item" and itemID then
			ClearCursor()
			f.item:SetText(tostring(itemID))
			f.item:ClearFocus()
		end
	end
	f.item:SetScript("OnReceiveDrag", takeCursorItem)
	f.item:HookScript("OnMouseDown", function() if GetCursorInfo() then takeCursorItem() end end)
	y = y - 24
	f.preview = CreateFrame("Button", nil, inset)
	f.preview:SetPoint("TOPLEFT", 16, y)
	f.preview:SetSize(300, 20)
	f.preview.icon = f.preview:CreateTexture(nil, "ARTWORK")
	f.preview.icon:SetSize(18, 18)
	f.preview.icon:SetPoint("LEFT")
	f.preview.text = UI.label(f.preview, "GameFontHighlightSmall")
	f.preview.text:SetPoint("LEFT", f.preview.icon, "RIGHT", 6, 0)
	f.preview.text:SetPoint("RIGHT")
	UI.tooltip(f.preview, function(tt)
		if state.itemID then tt:SetHyperlink("item:" .. state.itemID) end
	end)
	y = y - 34

	caption("Raid day")
	f.prevDay = CreateFrame("Button", nil, inset)
	f.prevDay:SetSize(26, 26)
	f.prevDay:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
	f.prevDay:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
	f.prevDay:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
	f.prevDay:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	f.prevDay:SetPoint("TOPLEFT", 10, y + 2)
	f.prevDay:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		state.day = noon(state.day - DAY)
		AddItem.refresh()
	end)
	f.dayText = UI.label(inset, "GameFontHighlight")
	f.dayText:SetPoint("LEFT", f.prevDay, "RIGHT", 6, 0)
	f.dayText:SetWidth(170)
	f.dayText:SetJustifyH("CENTER")
	f.nextDay = CreateFrame("Button", nil, inset)
	f.nextDay:SetSize(26, 26)
	f.nextDay:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
	f.nextDay:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
	f.nextDay:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Disabled")
	f.nextDay:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	f.nextDay:SetPoint("LEFT", f.dayText, "RIGHT", 6, 0)
	f.nextDay:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		state.day = math.min(today(), noon(state.day + DAY))
		AddItem.refresh()
	end)
	f.todayButton = UI.button(inset, "Today", 60, function()
		state.day = today()
		AddItem.refresh()
	end)
	f.todayButton:SetHeight(20)
	f.todayButton:SetPoint("LEFT", f.nextDay, "RIGHT", 4, 0)
	y = y - 38

	caption("Won for")
	local function radio(kind, text, x)
		local rb = CreateFrame("CheckButton", nil, inset, "UIRadioButtonTemplate")
		rb:SetPoint("TOPLEFT", x, y)
		rb.text:SetFontObject("GameFontHighlight")
		rb.text:SetText(text)
		rb:SetScript("OnClick", function()
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			state.kind = kind
			AddItem.refresh()
		end)
		return rb
	end
	f.ms = radio("M", "Main spec (MS)", 18)
	f.os = radio("O", "Off spec (OS)", 170)
	y = y - 26

	f.plus = UI.checkbox(inset, "Counts as a +1", function() return state.plus end, function(v) state.plus = v end)
	f.plus:SetPoint("TOPLEFT", 12, y)
	UI.tooltip(f.plus, function(tt)
		tt:AddLine("Counts as a +1")
		tt:AddLine("Untick for loot that shouldn't add to their +1s, like an item nobody else needed. It's still logged.", 1, 1, 1, true)
	end)
	y = y - 34

	caption("Note (optional)")
	f.note = UI.editBox(inset, 290)
	f.note:SetPoint("TOPLEFT", 20, y)
	f.note:SetMaxLetters(120)
	f.note:SetScript("OnEnterPressed", function(self)
		self:ClearFocus()
		AddItem.submit()
	end)

	f.add = UI.button(f, "Add", 100, function() AddItem.submit() end)
	f.add:SetPoint("BOTTOMRIGHT", -6, 4)
	f.status = UI.label(f, "GameFontHighlightSmall")
	f.status:SetPoint("BOTTOMLEFT", 12, 10)
	f.status:SetPoint("RIGHT", f.add, "LEFT", -8, 0)

	-- Shift-clicking an item (bags, chat, the loot log) while the item box has focus fills it in.
	local function onLink(link)
		if f:IsShown() and f.item:HasFocus() and type(link) == "string" and link:find("|Hitem:", 1, true) then
			f.item:SetText(link)
		end
	end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		hooksecurefunc(ChatFrameUtil, "InsertLink", onLink)
	elseif ChatEdit_InsertLink then
		hooksecurefunc("ChatEdit_InsertLink", onLink)
	end

	f:SetScript("OnShow", function() PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN) end)
end

function AddItem.refresh()
	if not f or not f:IsShown() then return end
	f.player:GenerateMenu()
	local id = state.itemID
	if id then
		f.preview.icon:SetTexture(UI.itemIcon(id))
		f.preview.icon:Show()
		f.preview.text:SetText(UI.itemText(id))
	else
		f.preview.icon:Hide()
		local typed = ns.trim(f.item:GetText() or "") ~= ""
		f.preview.text:SetText(typed and "|cffff6060Not an item the game knows. Try its ID or a Wowhead link.|r"
			or "|cff808080Shift-click or drag an item, or type its ID or a Wowhead link.|r")
	end
	local t = today()
	state.day = math.min(state.day or t, t)
	f.dayText:SetText(date("%a %d %b %Y", state.day) .. (state.day == t and " (today)" or ""))
	f.nextDay:SetEnabled(state.day < t)
	f.todayButton:SetEnabled(state.day < t)
	f.ms:SetChecked(state.kind == "M")
	f.os:SetChecked(state.kind == "O")
	f.plus:sync()
	f.add:SetEnabled(state.key ~= nil and id ~= nil)
end

function AddItem.submit()
	if not f then return end
	if not state.key then f.status:SetText("|cffff6060Pick a player first.|r") return end
	if not state.itemID then f.status:SetText("|cffff6060Pick an item first.|r") return end
	local name = UI.nameOf(state.key)
	local received = state.day < today() and state.day or nil
	local e = ns.Actions.addItem(name, state.itemID, state.kind, state.plus, received, f.note:GetText())
	if e then
		PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		f.status:SetText(("Added %s for %s%s."):format(UI.itemText(state.itemID), UI.colorName(name, state.key),
			state.plus and (" (" .. ns.kindLabel(state.kind) .. " +1)") or ""))
		f.item:SetText("")
		f.note:SetText("")
		state.itemID = nil
		AddItem.refresh()
		f.item:SetFocus()
	end
end

-- Open for a player (key, optional). Officers only.
function AddItem.open(key)
	if not ns.iAmEditor() then ns.print("Only officers can add items.") return end
	if not f then build() end
	if key and Guild.has(key) then state.key = key end
	state.day = state.day or today()
	f.status:SetText("")
	f:Show()
	AddItem.refresh()
	f.item:SetFocus()
end

function AddItem.hide()
	if f then f:Hide() end
end

ns.on("GET_ITEM_INFO_RECEIVED", function() AddItem.refresh() end)
ns.on("PLUSONE_ROSTER", function() AddItem.refresh() end)
