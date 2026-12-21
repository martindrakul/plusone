std = "lua51"
max_line_length = false
exclude_files = { "Libs/", ".release/" }
unused_args = false
globals = { "PlusOneDB", "SlashCmdList", "SLASH_PLUSONE1", "SLASH_PLUSONE2", "StaticPopupDialogs", "PlusOne_OnAddonCompartmentClick", "UISpecialFrames" }
read_globals = {
  "C_AddOns", "GetAddOnMetadata", "issecretvalue", "GetServerTime", "GetRealmName", "GetNormalizedRealmName",
  "RegionalUniqueNamesEnabled", "UnitName", "Constants", "C_ClassColor", "RAID_CLASS_COLORS", "C_ChatInfo",
  "IsInRaid", "IsInGroup", "DEFAULT_CHAT_FRAME", "C_Item", "GetItemInfo", "CreateFrame", "C_Timer",
  "C_GuildInfo", "GuildRoster", "IsInGuild", "GetGuildInfo", "GetNumGuildMembers", "GetGuildRosterInfo",
  "GuildControlGetNumRanks", "GuildControlGetRankName", "UnitClass", "GetNumGroupMembers", "UnitExists",
  "Enum", "IsInInstance", "GetTime", "RANDOM_ROLL_RESULT", "UIParent", "GameTooltip", "MenuUtil",
  "UIDropDownMenu_Initialize", "ToggleDropDownMenu", "UIDropDownMenu_CreateInfo", "UIDropDownMenu_AddButton",
  "YES", "NO", "OKAY", "CANCEL", "StaticPopup_Show", "IsShiftKeyDown", "date", "IsModifiedClick",
  "ChatFrameUtil", "ChatEdit_InsertLink", "tinsert", "SendChatMessage", "_G", "GuildRosterSetOfficerNote", "C_PartyInfo", "UnitIsUnit", "UnitIsGroupLeader",
  "ButtonFrameTemplate_HideButtonBar", "ButtonFrameTemplate_HidePortrait", "CreateDataProvider",
  "CreateScrollBoxListLinearView", "GetItemIcon", "ITEM_QUALITY_COLORS", "PanelTemplates_SetNumTabs",
  "PanelTemplates_SetTab", "PlaySound", "SOUNDKIT", "ScrollBoxConstants", "ScrollUtil", "hooksecurefunc",
  "time", "C_DateAndTime", "GetCursorInfo", "ClearCursor",
  "IsAddOnLoaded", "ColorManager", "LOOT_BORDER_BY_QUALITY", "C_Texture", "HandleModifiedItemClick",
  "RandomRoll", "GetInventoryItemLink", "TooltipDataProcessor", "ItemRefTooltip",
  "LibStub", "GetLootThreshold", "GetNumLootItems", "GetLootSlotLink", "GetLootSlotInfo", "GetLootSourceInfo",
  "GetMasterLootCandidate", "GiveMasterLoot", "LOOT_ITEM", "LOOT_ITEM_SELF", "C_Container",
  "UnitIsGroupAssistant", "C_TooltipInfo", "BIND_TRADE_TIME_REMAINING",
  "Minimap", "GetMinimapShape", "GetCursorPosition", "IsEveryoneAssistant",
  "RaidNotice_AddMessage", "RaidWarningFrame", "ChatTypeInfo",
  "TradeFrame", "GetTradePlayerItemLink", "ERR_TRADE_COMPLETE", "InitiateTrade", "CheckInteractDistance",
}
