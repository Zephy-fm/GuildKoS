local addonName, NS = ...

NS.UI = {}
local UI = NS.UI

local WINDOW_WIDTH = 584
local WINDOW_HEIGHT = 408
local SIDEBAR_WIDTH = 142
local ROW_HEIGHT = 50
local ROW_SPACING = 3

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local MAIN_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
    tile = false,
    edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 },
}

local INSET_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local ROW_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 8,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

local HISTORY_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 10,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local mainFrame = nil
local initialized = false
local activeTab = "kos" -- "kos", "watch", "settings", "commands"
local searchQuery = ""
local navButtons = {}
local rowPool = {}
local historyPool = {}
local expandedKeys = {}
local settingCheckboxes = {}
local RefreshListView

local function ApplyBackdrop(target, backdrop, r, g, b, a, br, bg, bb, ba)
    if target and target.SetBackdrop then
        target:SetBackdrop(backdrop)
        target:SetBackdropColor(r, g, b, a)
        if br then
            target:SetBackdropBorderColor(br, bg, bb, ba or 1)
        end
    end
end

local function SafeCreateFrame(frameType, name, parent, template)
    if template then
        local ok, created = pcall(CreateFrame, frameType, name, parent, template)
        if ok and created then
            return created
        end
    end
    return CreateFrame(frameType, name, parent)
end

local function ApplyEditBoxFont(editBox)
    if not editBox or not editBox.SetFontObject then
        return
    end
    local fontObj = ChatFontNormal or GameFontHighlight or "ChatFontNormal"
    local ok = pcall(editBox.SetFontObject, editBox, fontObj)
    if not ok then
        pcall(editBox.SetFontObject, editBox, "ChatFontNormal")
    end
end

local function GetSettingsSafe()
    if NS.DB and NS.DB.GetSettings then
        return NS.DB:GetSettings()
    end
    return nil
end

local function ReadSyncStatus()
    if not (NS.Comm and NS.Comm.GetSyncStatus) then
        return 0, nil
    end
    local a, b = NS.Comm:GetSyncStatus()
    if type(a) == "table" then
        return tonumber(a.peerCount) or 0, a.lastSyncTime
    end
    return tonumber(a) or 0, b
end

local function FormatTargetName(name, classFile, listType)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    if listType == NS.LIST_KOS then
        return "|cffff6666" .. (name or "Unknown") .. "|r"
    end
    return "|cffffcc44" .. (name or "Unknown") .. "|r"
end

local function GetEntryKillHistory(entry)
    if not entry then
        return {}, 0
    end
    if NS.DB and NS.DB.GetKillHistory then
        local history, totalCount = NS.DB:GetKillHistory(entry.key)
        if type(history) == "table" then
            return history, tonumber(totalCount) or #history
        end
    end
    local history = (type(entry.killHistory) == "table") and entry.killHistory or {}
    local totalCount = tonumber(entry.killCount) or #history
    return history, totalCount
end

local function FormatKillerList(killers)
    if type(killers) ~= "table" or #killers == 0 then
        return "|cff9a9a9aUnknown|r"
    end

    local colored = {}
    for i = 1, #killers do
        local killer = killers[i]
        if type(killer) == "table" and killer.name and killer.name ~= "" then
            if NS.ColorByClass then
                colored[#colored + 1] = NS.ColorByClass(killer.name, killer.classFile)
            else
                colored[#colored + 1] = killer.name
            end
        elseif type(killer) == "string" and killer ~= "" then
            colored[#colored + 1] = killer
        end
    end

    local count = #colored
    if count == 0 then
        return "|cff9a9a9aUnknown|r"
    elseif count == 1 then
        return colored[1]
    elseif count == 2 then
        return colored[1] .. " & " .. colored[2]
    else
        return table.concat(colored, ", ", 1, count - 1) .. " & " .. colored[count]
    end
end

local function FormatKillRecordLine(rec)
    local ts = rec and rec.timestamp
    local timeStr = ""
    if ts and NS.FormatKillTimestamp then
        timeStr = NS.FormatKillTimestamp(ts) or ""
    elseif ts and NS.FormatRelativeTime then
        timeStr = NS.FormatRelativeTime(ts) or ""
    end

    local killersStr = FormatKillerList(rec and rec.killers)
    local zoneStr = ""
    if rec and type(rec.zone) == "string" and rec.zone ~= "" then
        zoneStr = " |cff8a8d96— " .. rec.zone .. "|r"
    end

    if timeStr ~= "" then
        return string.format("|cff9ea3ad%s|r  %s%s", timeStr, killersStr, zoneStr)
    end
    return killersStr .. zoneStr
end

local function MeasureLineHeight(line, text, lineWidth)
    line:SetWidth(lineWidth)
    line:SetText(text)
    local measured = (line.GetStringHeight and line:GetStringHeight()) or 0
    if measured and measured > 0 then
        return math.max(14, math.ceil(measured))
    end
    local plain = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local charsPerLine = math.max(24, math.floor(lineWidth / 5.5))
    local wrappedLines = math.max(1, math.ceil(#plain / charsPerLine))
    return wrappedLines * 14
end

local function SaveMainPosition()
    if not mainFrame then
        return
    end
    local settings = GetSettingsSafe()
    if not settings then
        return
    end
    local point, _, relativePoint, x, y = mainFrame:GetPoint(1)
    if point and relativePoint and x and y then
        settings.mainFramePos = {
            point = point,
            relativePoint = relativePoint,
            x = math.floor(x + 0.5),
            y = math.floor(y + 0.5),
        }
    end
end

local function RestoreMainPosition()
    if not mainFrame then
        return
    end
    local settings = GetSettingsSafe()
    local pos = settings and settings.mainFramePos
    mainFrame:ClearAllPoints()
    if type(pos) == "table" and pos.point and pos.relativePoint and pos.x and pos.y then
        mainFrame:SetPoint(pos.point, UIParent, pos.relativePoint, pos.x, pos.y)
    else
        mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
end

local function GetValidTargetPrefill(listType)
    if not (UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target")) then
        return nil, nil
    end
    if UnitIsUnit and UnitIsUnit("target", "player") then
        return nil, nil
    end
    if listType == NS.LIST_KOS then
        local myFaction = UnitFactionGroup and UnitFactionGroup("player")
        local targetFaction = UnitFactionGroup and UnitFactionGroup("target")
        local isFriend = UnitIsFriend and UnitIsFriend("player", "target")
        if isFriend or (myFaction and targetFaction and myFaction == targetFaction) then
            return nil, nil
        end
    end

    local targetName = nil
    if NS.GetUnitNameNormalized then
        targetName = NS.GetUnitNameNormalized("target")
    elseif UnitName and NS.NormalizeName then
        targetName = NS.NormalizeName(UnitName("target"))
    end
    if not targetName or targetName == "" then
        return nil, nil
    end

    local targetClass = UnitClass and select(2, UnitClass("target")) or nil
    return targetName, targetClass
end

local function RegisterConfirmDeleteDialog()
    if type(StaticPopupDialogs) ~= "table" then
        return
    end
    if StaticPopupDialogs["GUILDKOS_CONFIRM_DELETE"] then
        return
    end

    StaticPopupDialogs["GUILDKOS_CONFIRM_DELETE"] = {
        text = "Remove |cffffd100%s|r from GuildKoS?",
        button1 = "Remove",
        button2 = "Cancel",
        OnAccept = function(_, data)
            if not data or not data.key then
                return
            end
            if NS.DB and NS.DB.DeleteEntry then
                local ok, err = NS.DB:DeleteEntry(data.key, nil, nil, false)
                if ok then
                    expandedKeys[data.key] = nil
                    if NS.Print then
                        NS.Print(string.format("Removed %s from GuildKoS.", data.name or data.key))
                    end
                elseif err and NS.Print then
                    NS.Print(err)
                end
            end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function NormalizeTabName(tabName)
    if type(tabName) ~= "string" then
        return nil
    end
    local lower = string.lower(tabName)
    if lower == "kos" or lower == "killonsight" then
        return "kos"
    elseif lower == "watch" or lower == "watchlist" then
        return "watch"
    elseif lower == "settings" or lower == "options" then
        return "settings"
    elseif lower == "commands" or lower == "help" then
        return "commands"
    end
    return nil
end

local function ShowEntryTooltip(row)
    local entry = row.entry
    if not entry or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()

    local listBadge = (entry.listType == NS.LIST_KOS) and "|cffff4444Kill on Sight|r" or "|cffe6b800Watch List|r"
    GameTooltip:AddDoubleLine(
        FormatTargetName(entry.name, entry.targetClass, entry.listType),
        listBadge
    )

    local reasonText = (entry.reason and entry.reason ~= "") and entry.reason or "No reason given"
    GameTooltip:AddLine(reasonText, 1, 1, 1, true)
    GameTooltip:AddLine(" ")

    local adder = NS.ColorByClass and NS.ColorByClass(entry.addedBy or "Unknown", entry.addedByClass) or (entry.addedBy or "Unknown")
    local addedAgo = (NS.FormatRelativeTime and entry.addedAt) and NS.FormatRelativeTime(entry.addedAt) or ""
    if addedAgo ~= "" then
        GameTooltip:AddLine(string.format("Added by %s (%s)", adder, addedAgo), 0.78, 0.78, 0.78)
    else
        GameTooltip:AddLine(string.format("Added by %s", adder), 0.78, 0.78, 0.78)
    end

    if entry.updatedBy and entry.updatedBy ~= "" and entry.updatedAt and entry.addedAt and entry.updatedAt > entry.addedAt then
        local updatedAgo = NS.FormatRelativeTime and NS.FormatRelativeTime(entry.updatedAt) or ""
        if updatedAgo ~= "" then
            GameTooltip:AddLine(string.format("Edited by %s (%s)", entry.updatedBy, updatedAgo), 0.65, 0.68, 0.74)
        end
    end

    if entry.listType == NS.LIST_KOS then
        local _, killCount = GetEntryKillHistory(entry)
        if killCount > 0 then
            GameTooltip:AddLine(string.format("Guild Kills: %d", killCount), 0.95, 0.45, 0.45)
        else
            GameTooltip:AddLine("Guild Kills: 0", 0.70, 0.70, 0.70)
        end
    end

    if NS.CanEditEntry and NS.CanEditEntry(entry) then
        GameTooltip:AddLine("You can edit or remove this entry.", 0.45, 0.88, 0.45)
    else
        GameTooltip:AddLine("Only the original adder or an officer can modify this entry.", 0.65, 0.65, 0.65)
    end

    if entry.listType == NS.LIST_KOS then
        GameTooltip:AddLine("Click row to view kill history.", 0.65, 0.72, 0.82)
    end

    GameTooltip:Show()
end

local function AcquireRow(parent, index)
    local row = rowPool[index]
    if row then
        return row
    end

    row = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    row:SetHeight(ROW_HEIGHT)
    row:EnableMouse(true)

    local hoverBg = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    hoverBg:SetAllPoints(row)
    hoverBg:SetColorTexture(0.90, 0.74, 0.24, 0.08)
    hoverBg:Hide()
    row.hoverBg = hoverBg

    -- Expand/collapse indicator (shown on KoS rows only)
    local expandText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    expandText:SetPoint("TOPLEFT", row, "TOPLEFT", 7, -7)
    expandText:SetWidth(20)
    expandText:SetJustifyH("LEFT")
    expandText:SetWordWrap(false)
    expandText:SetTextColor(0.86, 0.72, 0.26)
    expandText:SetText("[+]")
    expandText:Hide()
    row.expandText = expandText

    -- Colored status dot
    local dot = row:CreateTexture(nil, "ARTWORK")
    dot:SetSize(8, 8)
    dot:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -10)
    row.dot = dot

    -- Action buttons on the right (shown only when CanEditEntry is true)
    local removeBtn = SafeCreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    removeBtn:SetSize(58, 22)
    removeBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    if removeBtn.SetText then
        removeBtn:SetText("Remove")
    end
    removeBtn:SetScript("OnClick", function()
        if row.entry and StaticPopup_Show then
            StaticPopup_Show("GUILDKOS_CONFIRM_DELETE", row.entry.name or "this player", nil, row.entry)
        end
    end)
    row.removeBtn = removeBtn

    local editBtn = SafeCreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    editBtn:SetSize(46, 22)
    editBtn:SetPoint("RIGHT", removeBtn, "LEFT", -4, 0)
    if editBtn.SetText then
        editBtn:SetText("Edit")
    end
    editBtn:SetScript("OnClick", function()
        if row.entry and NS.Popup and NS.Popup.OpenEdit then
            NS.Popup:OpenEdit(row.entry)
        end
    end)
    row.editBtn = editBtn

    -- Relative timestamp aligned to right of top line
    local timeText = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -122, -9)
    timeText:SetJustifyH("RIGHT")
    timeText:SetWordWrap(false)
    timeText:SetTextColor(0.56, 0.59, 0.65)
    row.timeText = timeText

    -- Target name (top-left, clipped cleanly before timestamp)
    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameText:SetPoint("TOPLEFT", dot, "TOPRIGHT", 7, 3)
    nameText:SetPoint("RIGHT", timeText, "LEFT", -6, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    -- Reason + (addedBy) on second line
    local reasonText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    reasonText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 25, 8)
    reasonText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -122, 8)
    reasonText:SetJustifyH("LEFT")
    reasonText:SetWordWrap(false)
    reasonText:SetTextColor(0.86, 0.85, 0.82)
    row.reasonText = reasonText

    row:SetScript("OnEnter", function(self)
        self.hoverBg:Show()
        ShowEntryTooltip(self)
    end)
    row:SetScript("OnLeave", function(self)
        self.hoverBg:Hide()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row:SetScript("OnMouseUp", function(self, button, upInside)
        if button ~= "LeftButton" or upInside == false then
            return
        end
        local entry = self.entry
        if not entry or activeTab ~= "kos" or entry.listType ~= NS.LIST_KOS or not entry.key then
            return
        end
        if expandedKeys[entry.key] then
            expandedKeys[entry.key] = nil
        else
            expandedKeys[entry.key] = true
        end
        RefreshListView()
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            ShowEntryTooltip(self)
        end
    end)

    rowPool[index] = row
    return row
end

local function AcquireHistoryDrawer(parent, index)
    local drawer = historyPool[index]
    if drawer then
        return drawer
    end

    drawer = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    ApplyBackdrop(drawer, HISTORY_BACKDROP, 0.04, 0.04, 0.06, 0.94, 0.58, 0.24, 0.20, 0.78)

    local headerText = drawer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headerText:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -8)
    headerText:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -10, -8)
    headerText:SetJustifyH("LEFT")
    headerText:SetWordWrap(false)
    headerText:SetTextColor(1.0, 0.82, 0.0)
    drawer.headerText = headerText

    local headerDivider = drawer:CreateTexture(nil, "ARTWORK")
    headerDivider:SetHeight(1)
    headerDivider:SetPoint("TOPLEFT", drawer, "TOPLEFT", 8, -23)
    headerDivider:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -8, -23)
    headerDivider:SetColorTexture(0.65, 0.36, 0.22, 0.45)
    drawer.headerDivider = headerDivider

    drawer.lines = {}
    drawer:Hide()

    historyPool[index] = drawer
    return drawer
end

local function AcquireDrawerLine(drawer, lineIndex)
    local line = drawer.lines[lineIndex]
    if line then
        return line
    end

    line = drawer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    line:SetJustifyH("LEFT")
    line:SetWordWrap(true)
    if line.SetNonSpaceWrap then
        line:SetNonSpaceWrap(false)
    end
    drawer.lines[lineIndex] = line
    return line
end

local function PopulateHistoryDrawer(drawer, history, totalCount, scrollChildWidth)
    local count = (type(history) == "table") and #history or 0
    local total = tonumber(totalCount) or count
    if total < count then
        total = count
    end

    if total > count then
        drawer.headerText:SetText(string.format("Kill History (showing latest %d of %d)", count, total))
    else
        drawer.headerText:SetText(string.format("Kill History (%d)", total))
    end

    local drawerWidth = math.max(180, scrollChildWidth - 18)
    local lineWidth = math.max(140, drawerWidth - 20)
    local contentY = 28
    local usedLines = 0

    if count == 0 then
        usedLines = 1
        local line = AcquireDrawerLine(drawer, 1)
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -contentY)
        line:SetTextColor(0.62, 0.65, 0.70)
        local lineHeight = MeasureLineHeight(line, "No guild kills recorded yet.", lineWidth)
        line:Show()
        contentY = contentY + lineHeight
    else
        for i = 1, count do
            usedLines = i
            local line = AcquireDrawerLine(drawer, i)
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -contentY)
            line:SetTextColor(0.90, 0.89, 0.86)
            local lineText = FormatKillRecordLine(history[i])
            local lineHeight = MeasureLineHeight(line, lineText, lineWidth)
            line:Show()
            contentY = contentY + lineHeight
            if i < count then
                contentY = contentY + 4
            end
        end
    end

    for i = usedLines + 1, #drawer.lines do
        drawer.lines[i]:Hide()
    end

    local drawerHeight = contentY + 8
    drawer:SetHeight(drawerHeight)
    return drawerHeight
end

local function MatchesSearch(entry, queryLower)
    if not queryLower or queryLower == "" then
        return true
    end
    local name = string.lower(entry.name or "")
    if string.find(name, queryLower, 1, true) then
        return true
    end
    local reason = string.lower(entry.reason or "")
    if string.find(reason, queryLower, 1, true) then
        return true
    end
    local adder = string.lower(entry.addedBy or "")
    if string.find(adder, queryLower, 1, true) then
        return true
    end
    return false
end

local function UpdateSyncDisplays()
    if not mainFrame then
        return
    end
    local peerCount, lastSyncTime = ReadSyncStatus()
    local peerWord = (peerCount == 1) and "peer" or "peers"

    if mainFrame.footerPeerText then
        mainFrame.footerPeerText:SetText(string.format("Sync: %d %s", peerCount, peerWord))
    end

    if mainFrame.syncStatusText then
        local syncTimeStr = "Never"
        if lastSyncTime and lastSyncTime > 0 and NS.FormatRelativeTime then
            syncTimeStr = NS.FormatRelativeTime(lastSyncTime)
        end
        mainFrame.syncStatusText:SetText(string.format(
            "Guild Sync: |cffffffff%d|r %s seen  |  Last sync: |cffffffff%s|r",
            peerCount,
            peerWord,
            syncTimeStr
        ))
    end
end

local function UpdateHeaderAndNav()
    if not mainFrame then
        return
    end

    local guildKey, guildName = nil, nil
    if NS.GetGuildKey then
        guildKey, guildName = NS.GetGuildKey()
    end

    if guildKey and guildName then
        mainFrame.titleText:SetText(string.format("GuildKoS — %s", guildName))
    else
        mainFrame.titleText:SetText("GuildKoS — No Guild")
    end

    local kosCount, watchCount = 0, 0
    if NS.DB and NS.DB.GetCounts then
        kosCount, watchCount = NS.DB:GetCounts()
    end

    if navButtons.kos and navButtons.kos.badge then
        navButtons.kos.badge:SetText(tostring(kosCount or 0))
    end
    if navButtons.watch and navButtons.watch.badge then
        navButtons.watch.badge:SetText(tostring(watchCount or 0))
    end

    for key, btn in pairs(navButtons) do
        local isSelected = (key == activeTab)
        btn.activeBar:SetShown(isSelected)
        btn.activeBg:SetShown(isSelected)
        if isSelected then
            btn.label:SetTextColor(1.0, 0.82, 0.0)
        else
            btn.label:SetTextColor(0.80, 0.78, 0.72)
        end
    end

    UpdateSyncDisplays()
end

RefreshListView = function()
    if not mainFrame or not mainFrame.listView then
        return
    end

    local isKosTab = (activeTab == "kos")
    local listType = (activeTab == "watch") and NS.LIST_WATCH or NS.LIST_KOS
    local guildKey = NS.GetGuildKey and NS.GetGuildKey() or nil

    local entries = {}
    if guildKey and NS.DB and NS.DB.GetAllEntries then
        local all = NS.DB:GetAllEntries(listType) or {}
        local queryLower = string.lower((searchQuery or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        for i = 1, #all do
            if MatchesSearch(all[i], queryLower) then
                entries[#entries + 1] = all[i]
            end
        end
    end

    local scrollChild = mainFrame.scrollChild
    local rawScrollWidth = mainFrame.scrollFrame and mainFrame.scrollFrame.GetWidth and mainFrame.scrollFrame:GetWidth()
    local scrollWidth = (rawScrollWidth and rawScrollWidth > 0) and rawScrollWidth or 384
    local scrollChildWidth = math.max(200, scrollWidth - 6)
    scrollChild:SetWidth(scrollChildWidth)

    local count = #entries
    local yOffset = 0
    local usedDrawers = 0

    for i = 1, count do
        local entry = entries[i]
        local row = AcquireRow(scrollChild, i)
        row.entry = entry

        local isKosRow = isKosTab and entry.listType == NS.LIST_KOS
        local isExpanded = isKosRow and entry.key and (expandedKeys[entry.key] == true) or false
        local history, killCount = nil, 0
        if isKosRow then
            history, killCount = GetEntryKillHistory(entry)
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -yOffset)
        row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -yOffset)

        local isEven = (i % 2 == 0)
        local borderR, borderG, borderB, borderA = 0.30, 0.28, 0.22, 0.55
        if isExpanded then
            borderR, borderG, borderB, borderA = 0.62, 0.30, 0.22, 0.80
        end
        if isEven then
            ApplyBackdrop(row, ROW_BACKDROP, 0.11, 0.12, 0.16, 0.88, borderR, borderG, borderB, borderA)
        else
            ApplyBackdrop(row, ROW_BACKDROP, 0.08, 0.09, 0.13, 0.88, borderR, borderG, borderB, borderA)
        end

        row.dot:ClearAllPoints()
        if isKosRow then
            row.expandText:SetText(isExpanded and "[-]" or "[+]")
            if isExpanded then
                row.expandText:SetTextColor(1.0, 0.85, 0.25)
            else
                row.expandText:SetTextColor(0.86, 0.72, 0.26)
            end
            row.expandText:Show()
            row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", 28, -10)
        else
            row.expandText:Hide()
            row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -10)
        end

        if entry.listType == NS.LIST_KOS then
            row.dot:SetColorTexture(0.92, 0.22, 0.22, 1.0)
        else
            row.dot:SetColorTexture(0.88, 0.68, 0.10, 1.0)
        end

        local canEdit = (NS.CanEditEntry and NS.CanEditEntry(entry)) and true or false
        row.editBtn:SetShown(canEdit)
        row.removeBtn:SetShown(canEdit)

        local rightPad = canEdit and -122 or -12
        local leftPad = isKosRow and 28 or 25
        row.timeText:ClearAllPoints()
        row.timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", rightPad, -9)
        row.reasonText:ClearAllPoints()
        row.reasonText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", leftPad, 8)
        row.reasonText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", rightPad, 8)

        row.nameText:SetText(FormatTargetName(entry.name, entry.targetClass, entry.listType))

        local ts = entry.updatedAt or entry.addedAt
        local relTime = (ts and NS.FormatRelativeTime) and NS.FormatRelativeTime(ts) or ""
        if isKosRow and killCount > 0 then
            local killWord = (killCount == 1) and "kill" or "kills"
            local killBadge = string.format("|cffff6666%d %s|r", killCount, killWord)
            if relTime ~= "" then
                row.timeText:SetText(killBadge .. " · " .. relTime)
            else
                row.timeText:SetText(killBadge)
            end
        else
            row.timeText:SetText(relTime)
        end

        local reason = (entry.reason and entry.reason ~= "") and entry.reason or "No reason given"
        local adder = (entry.addedBy and entry.addedBy ~= "") and entry.addedBy or "Unknown"
        local adderColored = NS.ColorByClass and NS.ColorByClass(adder, entry.addedByClass) or adder
        row.reasonText:SetText(string.format("%s |cff9a9a9a(%s|cff9a9a9a)|r", reason, adderColored))

        row:Show()
        yOffset = yOffset + ROW_HEIGHT + ROW_SPACING

        if isExpanded then
            usedDrawers = usedDrawers + 1
            local drawer = AcquireHistoryDrawer(scrollChild, usedDrawers)
            local drawerHeight = PopulateHistoryDrawer(drawer, history, killCount, scrollChildWidth)
            drawer:ClearAllPoints()
            drawer:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 14, -yOffset)
            drawer:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -yOffset)
            drawer:Show()
            yOffset = yOffset + drawerHeight + ROW_SPACING
        end
    end

    for i = count + 1, #rowPool do
        rowPool[i].entry = nil
        rowPool[i]:Hide()
    end

    for i = usedDrawers + 1, #historyPool do
        historyPool[i]:Hide()
    end

    local totalHeight = (yOffset > 0) and yOffset or 1
    scrollChild:SetHeight(totalHeight)
    if mainFrame.scrollFrame.UpdateScrollChildRect then
        mainFrame.scrollFrame:UpdateScrollChildRect()
    end

    if count == 0 then
        if not guildKey then
            mainFrame.emptyText:SetText("You are not currently in a guild.\nJoin a guild to share Kill on Sight and Watch lists.")
        elseif searchQuery and searchQuery:gsub("%s+", "") ~= "" then
            mainFrame.emptyText:SetText("No matching entries found.")
        elseif listType == NS.LIST_KOS then
            mainFrame.emptyText:SetText("No players on the Kill on Sight list yet.\nClick '+ Add' or use /gkos add to add one.")
        else
            mainFrame.emptyText:SetText("No players on the Watch List yet.\nClick '+ Add' or use /gkos watch to add one.")
        end
        mainFrame.emptyText:Show()
    else
        mainFrame.emptyText:Hide()
    end
end

local function RefreshSettingsView()
    local settings = GetSettingsSafe()
    if not settings then
        return
    end
    for key, cb in pairs(settingCheckboxes) do
        cb:SetChecked(settings[key] == true)
    end
    UpdateSyncDisplays()
end

local function SwitchTab(tabKey)
    activeTab = tabKey or "kos"
    if not mainFrame then
        return
    end

    local isListTab = (activeTab == "kos" or activeTab == "watch")
    mainFrame.listView:SetShown(isListTab)
    mainFrame.settingsView:SetShown(activeTab == "settings")
    mainFrame.commandsView:SetShown(activeTab == "commands")

    if isListTab and mainFrame.addBtn then
        if activeTab == "kos" then
            mainFrame.listHeaderLabel:SetText("|cffff4d4dKill on Sight|r")
        else
            mainFrame.listHeaderLabel:SetText("|cffe6b800Watch List|r")
        end
    end

    UI:Refresh()
end

local function CreateNavButton(parent, tabKey, labelText, yOffset, badgeColor)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, yOffset)
    btn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, yOffset)
    btn:SetHeight(32)

    local activeBg = btn:CreateTexture(nil, "BACKGROUND")
    activeBg:SetAllPoints(btn)
    activeBg:SetColorTexture(0.22, 0.19, 0.11, 0.72)
    activeBg:Hide()
    btn.activeBg = activeBg

    local hoverBg = btn:CreateTexture(nil, "HIGHLIGHT")
    hoverBg:SetAllPoints(btn)
    hoverBg:SetColorTexture(1.0, 0.85, 0.35, 0.12)

    local activeBar = btn:CreateTexture(nil, "ARTWORK")
    activeBar:SetWidth(3)
    activeBar:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, -2)
    activeBar:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 2)
    activeBar:SetColorTexture(1.0, 0.82, 0.0, 1.0)
    activeBar:Hide()
    btn.activeBar = activeBar

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", btn, "LEFT", 11, 0)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    btn.label = label

    if badgeColor then
        local badge = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        badge:SetPoint("RIGHT", btn, "RIGHT", -9, 0)
        badge:SetJustifyH("RIGHT")
        badge:SetTextColor(badgeColor[1], badgeColor[2], badgeColor[3])
        badge:SetText("0")
        btn.badge = badge
    end

    btn:SetScript("OnClick", function()
        SwitchTab(tabKey)
    end)

    navButtons[tabKey] = btn
    return btn
end

local function CreateSettingCheckbox(parent, settingKey, labelText, yOffset, onChange)
    local cb = SafeCreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, yOffset)
    if cb.SetHitRectInsets then
        cb:SetHitRectInsets(0, -340, 0, 0)
    end

    local label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", cb, "RIGHT", 6, 0)
    label:SetWidth(350)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    cb.label = label

    cb:SetScript("OnClick", function(self)
        local settings = GetSettingsSafe()
        if not settings then
            return
        end
        local checked = self:GetChecked() and true or false
        settings[settingKey] = checked
        if onChange then
            onChange(checked)
        end
        if NS.FireCallback then
            NS.FireCallback("SETTINGS_UPDATED")
        end
    end)

    settingCheckboxes[settingKey] = cb
    return cb
end

local function BuildListView(contentArea)
    local listView = CreateFrame("Frame", nil, contentArea)
    listView:SetAllPoints(contentArea)

    local headerLabel = listView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerLabel:SetPoint("TOPLEFT", listView, "TOPLEFT", 2, -2)
    headerLabel:SetText("|cffff4d4dKill on Sight|r")
    mainFrame.listHeaderLabel = headerLabel

    -- Search box container
    local searchBg = SafeCreateFrame("Frame", nil, listView, BACKDROP_TEMPLATE)
    searchBg:SetPoint("TOPLEFT", listView, "TOPLEFT", 0, -24)
    searchBg:SetPoint("TOPRIGHT", listView, "TOPRIGHT", -88, -24)
    searchBg:SetHeight(24)
    ApplyBackdrop(searchBg, INSET_BACKDROP, 0.03, 0.04, 0.06, 0.95, 0.50, 0.44, 0.28, 0.85)

    local searchBox = CreateFrame("EditBox", nil, searchBg)
    searchBox:SetPoint("TOPLEFT", searchBg, "TOPLEFT", 8, -3)
    searchBox:SetPoint("BOTTOMRIGHT", searchBg, "BOTTOMRIGHT", -22, 3)
    ApplyEditBoxFont(searchBox)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(64)
    searchBox:SetTextColor(1, 1, 1)

    local searchPlaceholder = searchBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    searchPlaceholder:SetPoint("LEFT", searchBg, "LEFT", 9, 0)
    searchPlaceholder:SetText("Search player, reason, or adder...")

    local clearBtn = CreateFrame("Button", nil, searchBg)
    clearBtn:SetSize(16, 16)
    clearBtn:SetPoint("RIGHT", searchBg, "RIGHT", -4, 0)
    local clearLabel = clearBtn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    clearLabel:SetAllPoints(clearBtn)
    clearLabel:SetText("x")
    clearBtn:Hide()
    clearBtn:SetScript("OnClick", function()
        searchBox:SetText("")
        searchBox:ClearFocus()
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        searchQuery = self:GetText() or ""
        local isEmpty = (searchQuery == "")
        searchPlaceholder:SetShown(isEmpty)
        clearBtn:SetShown(not isEmpty)
        RefreshListView()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    searchBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    searchBg:EnableMouse(true)
    searchBg:SetScript("OnMouseDown", function()
        searchBox:SetFocus()
    end)
    mainFrame.searchBox = searchBox

    -- + Add button
    local addBtn = SafeCreateFrame("Button", nil, listView, "UIPanelButtonTemplate")
    addBtn:SetSize(80, 24)
    addBtn:SetPoint("TOPRIGHT", listView, "TOPRIGHT", 0, -24)
    if addBtn.SetText then
        addBtn:SetText("+ Add")
    end
    addBtn:SetScript("OnClick", function()
        local listType = (activeTab == "watch") and NS.LIST_WATCH or NS.LIST_KOS
        local prefillName, prefillClass = GetValidTargetPrefill(listType)
        if NS.Popup and NS.Popup.OpenAdd then
            NS.Popup:OpenAdd(listType, prefillName, prefillClass)
        end
    end)
    mainFrame.addBtn = addBtn

    -- Inset list container
    local listContainer = SafeCreateFrame("Frame", nil, listView, BACKDROP_TEMPLATE)
    listContainer:SetPoint("TOPLEFT", listView, "TOPLEFT", 0, -54)
    listContainer:SetPoint("BOTTOMRIGHT", listView, "BOTTOMRIGHT", 0, 0)
    ApplyBackdrop(listContainer, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local scrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSListScrollFrame", listContainer, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listContainer, "BOTTOMRIGHT", -26, 6)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(376, 1)
    if scrollFrame.SetScrollChild then
        scrollFrame:SetScrollChild(scrollChild)
    end

    local emptyText = listContainer:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", listContainer, "CENTER", -8, 6)
    emptyText:SetWidth(330)
    emptyText:SetJustifyH("CENTER")
    emptyText:SetTextColor(0.65, 0.67, 0.72)
    emptyText:Hide()

    mainFrame.listView = listView
    mainFrame.scrollFrame = scrollFrame
    mainFrame.scrollChild = scrollChild
    mainFrame.emptyText = emptyText
end

local function BuildSettingsView(contentArea)
    local settingsView = CreateFrame("Frame", nil, contentArea)
    settingsView:SetAllPoints(contentArea)
    settingsView:Hide()

    local panelBg = SafeCreateFrame("Frame", nil, settingsView, BACKDROP_TEMPLATE)
    panelBg:SetAllPoints(settingsView)
    ApplyBackdrop(panelBg, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local alertsHeader = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    alertsHeader:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -10)
    alertsHeader:SetTextColor(1.0, 0.82, 0.0)
    alertsHeader:SetText("Alerts & Recent Sightings")

    CreateSettingCheckbox(panelBg, "showRecentSightings", "Show Recent Sightings window (KoS only)", -30, function()
        if NS.Sightings and NS.Sightings.UpdateVisibility then
            NS.Sightings:UpdateVisibility()
        end
    end)

    CreateSettingCheckbox(panelBg, "lockSightings", "Lock Recent Sightings window position", -54, function()
        if NS.Sightings and NS.Sightings.UpdateVisibility then
            NS.Sightings:UpdateVisibility()
        end
    end)

    CreateSettingCheckbox(panelBg, "kosAlertEnabled", "Enable KoS detection UI alert banner", -78)
    CreateSettingCheckbox(panelBg, "kosAlertSound", "Play KoS detection alert sound", -102)
    CreateSettingCheckbox(panelBg, "watchAlertSound", "Play Watched detection alert sound", -126)

    local openWorldNote = panelBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    openWorldNote:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -154)
    openWorldNote:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, -154)
    openWorldNote:SetJustifyH("LEFT")
    openWorldNote:SetWordWrap(true)
    openWorldNote:SetTextColor(0.82, 0.75, 0.56)
    openWorldNote:SetText("Open-world only: live detection, alerts, tooltips, sightings, and kill tracking pause automatically in battlegrounds and instances.")

    local divider = panelBg:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -188)
    divider:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, -188)
    divider:SetColorTexture(0.65, 0.54, 0.24, 0.45)

    local generalHeader = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    generalHeader:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -197)
    generalHeader:SetTextColor(1.0, 0.82, 0.0)
    generalHeader:SetText("Chat & Interface")

    CreateSettingCheckbox(panelBg, "showKillAnnouncements", "Show Guild KoS Kill announcements in chat", -216)
    CreateSettingCheckbox(panelBg, "showMinimapButton", "Show Minimap button", -240, function()
        if NS.Minimap and NS.Minimap.UpdateVisibility then
            NS.Minimap:UpdateVisibility()
        end
    end)

    local divider2 = panelBg:CreateTexture(nil, "ARTWORK")
    divider2:SetHeight(1)
    divider2:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -270)
    divider2:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, -270)
    divider2:SetColorTexture(0.65, 0.54, 0.24, 0.45)

    -- Action buttons
    local testAlertBtn = SafeCreateFrame("Button", nil, panelBg, "UIPanelButtonTemplate")
    testAlertBtn:SetSize(136, 24)
    testAlertBtn:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -282)
    if testAlertBtn.SetText then
        testAlertBtn:SetText("Test KoS Alert")
    end
    testAlertBtn:SetScript("OnClick", function()
        if NS.Detector and NS.Detector.TriggerTestAlert then
            NS.Detector:TriggerTestAlert()
        end
    end)

    local forceSyncBtn = SafeCreateFrame("Button", nil, panelBg, "UIPanelButtonTemplate")
    forceSyncBtn:SetSize(136, 24)
    forceSyncBtn:SetPoint("LEFT", testAlertBtn, "RIGHT", 10, 0)
    if forceSyncBtn.SetText then
        forceSyncBtn:SetText("Force Guild Sync")
    end
    forceSyncBtn:SetScript("OnClick", function()
        if NS.Comm and NS.Comm.RequestSync then
            local sent = NS.Comm:RequestSync(true)
            if NS.Print then
                if sent then
                    NS.Print("Requested full guild list sync over hidden addon channel.")
                elseif not (NS.GetGuildKey and NS.GetGuildKey()) then
                    NS.Print("You must be in a guild to sync.")
                else
                    NS.Print("Sync requested recently; please wait a few seconds before syncing again.")
                end
            end
        end
    end)

    local syncStatusText = panelBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    syncStatusText:SetPoint("TOPLEFT", testAlertBtn, "BOTTOMLEFT", 2, -10)
    syncStatusText:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, -316)
    syncStatusText:SetJustifyH("LEFT")
    syncStatusText:SetTextColor(0.75, 0.77, 0.82)
    syncStatusText:SetText("Guild Sync: 0 peers seen  |  Last sync: Never")

    mainFrame.settingsView = settingsView
    mainFrame.openWorldNote = openWorldNote
    mainFrame.syncStatusText = syncStatusText
end

local function BuildCommandsView(contentArea)
    local commandsView = CreateFrame("Frame", nil, contentArea)
    commandsView:SetAllPoints(contentArea)
    commandsView:Hide()

    local panelBg = SafeCreateFrame("Frame", nil, commandsView, BACKDROP_TEMPLATE)
    panelBg:SetAllPoints(commandsView)
    ApplyBackdrop(panelBg, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local cmdHeader = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cmdHeader:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, -12)
    cmdHeader:SetTextColor(1.0, 0.82, 0.0)
    cmdHeader:SetText("Slash Commands")

    local commandsList = {
        { "/gkos", "Toggle the GuildKoS window" },
        { "/gkos help", "Show command help in chat" },
        { "/gkos add", "Add your hostile player target to Kill on Sight" },
        { "/gkos add <First Last>", "Add a player by name to Kill on Sight" },
        { "/gkos watch", "Add your player target (any faction) to Watch List" },
        { "/gkos watch <First Last>", "Add a player by name to Watch List" },
    }

    local y = -34
    for i = 1, #commandsList do
        local item = commandsList[i]
        local cmdText = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        cmdText:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y)
        cmdText:SetWidth(164)
        cmdText:SetJustifyH("LEFT")
        cmdText:SetTextColor(1.0, 0.88, 0.42)
        cmdText:SetText(item[1])

        local descText = panelBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        descText:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 178, y)
        descText:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -12, y)
        descText:SetJustifyH("LEFT")
        descText:SetWordWrap(true)
        descText:SetTextColor(0.86, 0.86, 0.84)
        descText:SetText(item[2])

        y = y - 22
    end

    local divider = panelBg:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y - 6)
    divider:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, y - 6)
    divider:SetColorTexture(0.65, 0.54, 0.24, 0.45)

    local cooldownHeader = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cooldownHeader:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y - 16)
    cooldownHeader:SetTextColor(1.0, 0.82, 0.0)
    cooldownHeader:SetText("Alerts & Cooldowns")

    local cooldownBody = panelBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cooldownBody:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y - 36)
    cooldownBody:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, y - 36)
    cooldownBody:SetJustifyH("LEFT")
    cooldownBody:SetWordWrap(true)
    cooldownBody:SetTextColor(0.82, 0.83, 0.86)
    cooldownBody:SetText(
        "• KoS detections trigger a UI alert at most once every 5 minutes per player and once every 1 minute overall.\n"
        .. "• Watched players never show a UI alert or appear in Recent Sightings (optional sound only).\n"
        .. "• Recent Sightings clear players after 30s and allow click-to-target outside combat."
    )

    local permHeader = panelBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    permHeader:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y - 102)
    permHeader:SetTextColor(1.0, 0.82, 0.0)
    permHeader:SetText("Permissions & Guild Sync")

    local permBody = panelBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    permBody:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 14, y - 122)
    permBody:SetPoint("TOPRIGHT", panelBg, "TOPRIGHT", -14, y - 122)
    permBody:SetJustifyH("LEFT")
    permBody:SetWordWrap(true)
    permBody:SetTextColor(0.82, 0.83, 0.86)
    permBody:SetText(
        "• Any guild member can add players to Kill on Sight or the Watch List.\n"
        .. "• Only the original adder, Guild Officers, or the Guild Master can edit or remove entries.\n"
        .. "• Updates and KoS kills sync silently over hidden guild addon channels."
    )

    mainFrame.commandsView = commandsView
end

local function EnsureMainFrame()
    if mainFrame then
        return mainFrame
    end

    mainFrame = SafeCreateFrame("Frame", "GuildKoSMainFrame", UIParent, BACKDROP_TEMPLATE)
    if not mainFrame then
        return nil
    end
    mainFrame:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
    mainFrame:SetFrameStrata("MEDIUM")
    mainFrame:SetFrameLevel(20)
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:SetClampedToScreen(true)
    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    mainFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveMainPosition()
    end)
    mainFrame:Hide()

    ApplyBackdrop(mainFrame, MAIN_BACKDROP, 0.07, 0.08, 0.11, 0.96)

    if type(UISpecialFrames) == "table" then
        local exists = false
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == "GuildKoSMainFrame" then
                exists = true
                break
            end
        end
        if not exists then
            table.insert(UISpecialFrames, "GuildKoSMainFrame")
        end
    end

    -- Title bar background strip
    local titleBarBg = mainFrame:CreateTexture(nil, "BACKGROUND", nil, 1)
    titleBarBg:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 7, -7)
    titleBarBg:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -7, -7)
    titleBarBg:SetHeight(32)
    titleBarBg:SetColorTexture(0.11, 0.10, 0.12, 0.95)

    local titleDivider = mainFrame:CreateTexture(nil, "ARTWORK")
    titleDivider:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -39)
    titleDivider:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -10, -39)
    titleDivider:SetHeight(1)
    titleDivider:SetColorTexture(0.85, 0.68, 0.18, 0.65)

    local crest = mainFrame:CreateTexture(nil, "ARTWORK")
    crest:SetSize(18, 18)
    crest:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 16, -14)
    crest:SetTexture("Interface\\Icons\\Ability_DualWield")
    crest:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local titleText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("LEFT", crest, "RIGHT", 8, 0)
    titleText:SetPoint("RIGHT", mainFrame, "TOPRIGHT", -40, -23)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)
    titleText:SetTextColor(1.0, 0.82, 0.0)
    titleText:SetText("GuildKoS — No Guild")
    mainFrame.titleText = titleText

    local closeBtn = SafeCreateFrame("Button", nil, mainFrame, "UIPanelCloseButton")
    if closeBtn.GetWidth and (closeBtn:GetWidth() or 0) <= 0 and closeBtn.SetSize then
        closeBtn:SetSize(24, 24)
    end
    closeBtn:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -4, -4)
    closeBtn:SetScript("OnClick", function()
        mainFrame:Hide()
    end)

    -- Left-side vertical navigation panel
    local sidebar = SafeCreateFrame("Frame", nil, mainFrame, BACKDROP_TEMPLATE)
    sidebar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -46)
    sidebar:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 12, 12)
    sidebar:SetWidth(SIDEBAR_WIDTH)
    ApplyBackdrop(sidebar, INSET_BACKDROP, 0.05, 0.06, 0.08, 0.94, 0.45, 0.39, 0.22, 0.80)
    mainFrame.sidebar = sidebar

    CreateNavButton(sidebar, "kos", "Kill on Sight", -8, { 1.0, 0.36, 0.36 })
    CreateNavButton(sidebar, "watch", "Watch List", -42, { 0.95, 0.78, 0.18 })
    CreateNavButton(sidebar, "settings", "Settings", -84, nil)
    CreateNavButton(sidebar, "commands", "Commands", -118, nil)

    local navSep = sidebar:CreateTexture(nil, "ARTWORK")
    navSep:SetHeight(1)
    navSep:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 10, -78)
    navSep:SetPoint("TOPRIGHT", sidebar, "TOPRIGHT", -10, -78)
    navSep:SetColorTexture(0.55, 0.46, 0.22, 0.40)

    -- Sidebar footer: version & live sync peer count
    local footerDivider = sidebar:CreateTexture(nil, "ARTWORK")
    footerDivider:SetHeight(1)
    footerDivider:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", 10, 42)
    footerDivider:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -10, 42)
    footerDivider:SetColorTexture(0.55, 0.46, 0.22, 0.40)

    local versionText = sidebar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    versionText:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", 10, 24)
    versionText:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -10, 24)
    versionText:SetJustifyH("LEFT")
    versionText:SetTextColor(0.68, 0.66, 0.60)
    versionText:SetText("v" .. (NS.VERSION or "1.0.0"))
    mainFrame.versionText = versionText

    local footerPeerText = sidebar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    footerPeerText:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", 10, 10)
    footerPeerText:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -10, 10)
    footerPeerText:SetJustifyH("LEFT")
    footerPeerText:SetTextColor(0.58, 0.65, 0.72)
    footerPeerText:SetText("Sync: 0 peers")
    mainFrame.footerPeerText = footerPeerText

    -- Right content area
    local contentArea = CreateFrame("Frame", nil, mainFrame)
    contentArea:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 10, 0)
    contentArea:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -12, 12)
    mainFrame.contentArea = contentArea

    BuildListView(contentArea)
    BuildSettingsView(contentArea)
    BuildCommandsView(contentArea)

    RestoreMainPosition()

    mainFrame:SetScript("OnShow", function()
        UI:Refresh()
    end)

    return mainFrame
end

function UI:Refresh()
    if not mainFrame then
        return
    end
    UpdateHeaderAndNav()
    if activeTab == "kos" or activeTab == "watch" then
        RefreshListView()
    elseif activeTab == "settings" then
        RefreshSettingsView()
    end
end

function UI:Show(tabName)
    EnsureMainFrame()
    if not mainFrame then
        return
    end
    local normalized = NormalizeTabName(tabName)
    if normalized then
        activeTab = normalized
    end
    SwitchTab(activeTab)
    mainFrame:Show()
    mainFrame:Raise()
end

function UI:Hide()
    if mainFrame then
        mainFrame:Hide()
    end
end

function UI:Toggle()
    EnsureMainFrame()
    if not mainFrame then
        return
    end
    if mainFrame:IsShown() then
        self:Hide()
    else
        self:Show(activeTab)
    end
end

function UI:Init()
    if initialized then
        return
    end
    initialized = true

    RegisterConfirmDeleteDialog()
    EnsureMainFrame()
    SwitchTab(activeTab)

    if NS.RegisterCallback then
        NS.RegisterCallback("LIST_UPDATED", function()
            if mainFrame and mainFrame:IsShown() then
                UI:Refresh()
            end
        end)
        NS.RegisterCallback("SETTINGS_UPDATED", function()
            if mainFrame and mainFrame:IsShown() then
                UI:Refresh()
            end
        end)
        NS.RegisterCallback("SYNC_STATUS_UPDATED", function()
            if mainFrame and mainFrame:IsShown() then
                UpdateSyncDisplays()
            end
        end)
    end
end
