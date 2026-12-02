local addonName, NS = ...

NS.UI = {}
local UI = NS.UI

local MIN_WINDOW_WIDTH = 584
local MIN_WINDOW_HEIGHT = 408
local MAX_WINDOW_WIDTH = 1100
local MAX_WINDOW_HEIGHT = 820
local SIDEBAR_WIDTH = 138
local ROW_HEIGHT = 50
local ROW_SPACING = 3
local DROPDOWN_ROW_HEIGHT = 22
local STICKY_BAR_HEIGHT = 56
local STATS_COL_RESULT_W = 48
local STATS_COL_SCALE_W = 64
local STATS_COL_WHEN_W = 58
local STATS_SUBROW_MIN_H = 18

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

local SECTION_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 10,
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

local DROPDOWN_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local FALLBACK_CHANNELS = { "Master", "SFX", "Dialog", "Ambience" }
local FALLBACK_SOUNDS = {
    { name = "Map Ping", kind = "kit", value = 3175, source = "Blizzard" },
    { name = "Raid Warning", kind = "kit", value = 8959, source = "Blizzard" },
}

local mainFrame = nil
local initialized = false
local activeTab = "kos" -- "kos", "watch", "recent", "stats", "settings", "commands"
local searchQuery = ""
local recentSearchQuery = ""
local statsSearchQuery = ""
local navButtons = {}
local rowPool = {}
local historyPool = {}
local expandedKeys = {}
local recentRowPool = {}
local killStatsRowPool = {}
local killStatsDrawerPool = {}
local expandedStatsKeys = {}
local settingCheckboxes = {}
local isUpdatingLayout = false

-- Custom zero-taint dropdown state
local dropdownMenu = nil
local dropdownDismissCatcher = nil
local dropdownScrollFrame = nil
local dropdownScrollChild = nil
local dropdownRowPool = {}
local activeDropdownOwner = nil
local activeDropdownConfig = nil

-- Forward declarations
local RefreshListView
local RefreshRecentView
local RefreshKillStatsView
local RefreshSettingsView
local UpdateFluidLayout
local CloseActiveDropdown

local function IsSecret(value)
    return NS.IsSecretValue and NS.IsSecretValue(value) or false
end

local function SafeCall(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    return pcall(fn, ...)
end

local function ClampNumber(val, minVal, maxVal)
    local n = tonumber(val)
    if not n then
        return minVal
    end
    if n < minVal then
        return minVal
    end
    if n > maxVal then
        return maxVal
    end
    return n
end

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

local function GetChannelsList()
    if type(NS.SOUND_CHANNELS) == "table" and #NS.SOUND_CHANNELS > 0 then
        return NS.SOUND_CHANNELS
    end
    return FALLBACK_CHANNELS
end

local function GetSoundsList()
    if type(NS.GetAvailableSounds) == "function" then
        local ok, list = pcall(NS.GetAvailableSounds)
        if ok and type(list) == "table" and #list > 0 then
            return list
        end
    end
    return FALLBACK_SOUNDS
end

local function PlaySoundPreview(soundName, channel)
    if type(NS.PlayConfiguredSound) == "function" then
        pcall(NS.PlayConfiguredSound, soundName, channel)
    end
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

local function NormalizeFactionSafe(raw)
    if NS.NormalizeFaction then
        return NS.NormalizeFaction(raw)
    end
    if type(raw) ~= "string" then
        return nil
    end
    local lower = string.lower(raw)
    if lower == "alliance" then
        return "Alliance"
    elseif lower == "horde" then
        return "Horde"
    end
    return nil
end

local function ResolveEntryFaction(entry)
    if not entry then
        return nil
    end
    local faction = NormalizeFactionSafe(entry.targetFaction)
    if not faction and entry.listType == NS.LIST_KOS and NS.GetEnemyFaction then
        faction = NormalizeFactionSafe(NS.GetEnemyFaction())
    end
    return faction
end

local function GetFactionIconSafe(faction)
    if not faction then
        return nil
    end
    if NS.GetFactionIcon then
        return NS.GetFactionIcon(faction)
    end
    if faction == "Alliance" then
        return "Interface\\Icons\\INV_BannerPVP_02", 0.08, 0.92, 0.08, 0.92
    elseif faction == "Horde" then
        return "Interface\\Icons\\INV_BannerPVP_01", 0.08, 0.92, 0.08, 0.92
    end
    return nil
end

local function FormatFactionColoredSafe(faction)
    if not faction then
        return nil
    end
    if NS.FormatFactionColored then
        return NS.FormatFactionColored(faction)
    end
    if faction == "Alliance" then
        return "|cff3b82f6Alliance|r"
    elseif faction == "Horde" then
        return "|cffff4040Horde|r"
    end
    return nil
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

local function GetEntryKillCount(entry)
    if not entry then
        return 0
    end
    local count = tonumber(entry.killCount)
    if count then
        return count
    end
    if type(entry.killHistory) == "table" then
        return #entry.killHistory
    end
    return 0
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

local function MeasureLineHeight(line, text, lineWidth, lineStep)
    local step = lineStep or 14
    line:SetWidth(lineWidth)
    line:SetText(text)
    local measured = (line.GetStringHeight and line:GetStringHeight()) or 0
    if measured and measured > 0 then
        return math.max(step, math.ceil(measured))
    end
    local plain = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local charsPerLine = math.max(20, math.floor(lineWidth / 5.6))
    local totalLines = 0
    local startPos = 1
    while true do
        local nl = string.find(plain, "\n", startPos, true)
        local segment = nl and string.sub(plain, startPos, nl - 1) or string.sub(plain, startPos)
        totalLines = totalLines + math.max(1, math.ceil(#segment / charsPerLine))
        if not nl then
            break
        end
        startPos = nl + 1
    end
    return math.max(step, totalLines * step)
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

local function SaveMainSize()
    if not mainFrame or not mainFrame.GetWidth or not mainFrame.GetHeight then
        return
    end
    local settings = GetSettingsSafe()
    if not settings then
        return
    end
    local w = mainFrame:GetWidth()
    local h = mainFrame:GetHeight()
    if w and h and w > 0 and h > 0 then
        settings.mainFrameSize = {
            width = math.floor(ClampNumber(w, MIN_WINDOW_WIDTH, MAX_WINDOW_WIDTH) + 0.5),
            height = math.floor(ClampNumber(h, MIN_WINDOW_HEIGHT, MAX_WINDOW_HEIGHT) + 0.5),
        }
    end
end

local function RestoreMainSize()
    if not mainFrame then
        return
    end
    local settings = GetSettingsSafe()
    local saved = settings and settings.mainFrameSize
    local w = MIN_WINDOW_WIDTH
    local h = MIN_WINDOW_HEIGHT
    if type(saved) == "table" then
        if saved.width then
            w = ClampNumber(saved.width, MIN_WINDOW_WIDTH, MAX_WINDOW_WIDTH)
        end
        if saved.height then
            h = ClampNumber(saved.height, MIN_WINDOW_HEIGHT, MAX_WINDOW_HEIGHT)
        end
    end
    mainFrame:SetSize(w, h)
end

local function GetValidTargetPrefill(listType)
    local okExists, exists = SafeCall(UnitExists, "target")
    if not okExists or IsSecret(exists) or not exists then
        return nil, nil, nil
    end
    local okPlayer, isPlayer = SafeCall(UnitIsPlayer, "target")
    if not okPlayer or IsSecret(isPlayer) or not isPlayer then
        return nil, nil, nil
    end
    local okSelf, isSelf = SafeCall(UnitIsUnit, "target", "player")
    if okSelf and not IsSecret(isSelf) and isSelf then
        return nil, nil, nil
    end

    if listType == NS.LIST_KOS then
        local okFriend, isFriend = SafeCall(UnitIsFriend, "player", "target")
        if okFriend and not IsSecret(isFriend) and isFriend then
            return nil, nil, nil
        end
        local okMyFac, myFaction = SafeCall(UnitFactionGroup, "player")
        local okTgtFac, targetFactionCheck = SafeCall(UnitFactionGroup, "target")
        if okMyFac and okTgtFac and not IsSecret(myFaction) and not IsSecret(targetFactionCheck)
            and myFaction and targetFactionCheck and myFaction == targetFactionCheck
        then
            return nil, nil, nil
        end
    end

    local targetName = nil
    if NS.GetUnitNameNormalized then
        local okNorm, norm = SafeCall(NS.GetUnitNameNormalized, "target")
        if okNorm and not IsSecret(norm) then
            targetName = norm
        end
    elseif NS.NormalizeName then
        local okName, rawName = SafeCall(UnitName, "target")
        if okName and not IsSecret(rawName) and rawName then
            targetName = NS.NormalizeName(rawName)
        end
    end
    if not targetName or targetName == "" then
        return nil, nil, nil
    end

    local targetClass = nil
    local okClass, _, classFile = SafeCall(UnitClass, "target")
    if okClass and not IsSecret(classFile) and type(classFile) == "string" and classFile ~= "" then
        targetClass = classFile
    end

    local targetFaction = nil
    if NS.GetUnitFaction then
        local okFac, fac = SafeCall(NS.GetUnitFaction, "target")
        if okFac and not IsSecret(fac) then
            targetFaction = NormalizeFactionSafe(fac)
        end
    elseif type(UnitFactionGroup) == "function" then
        local okFac, fac = SafeCall(UnitFactionGroup, "target")
        if okFac and not IsSecret(fac) then
            targetFaction = NormalizeFactionSafe(fac)
        end
    end

    return targetName, targetClass, targetFaction
end

local function RegisterConfirmDeleteDialog()
    if type(StaticPopupDialogs) ~= "table" then
        return
    end
    if not StaticPopupDialogs["GUILDKOS_CONFIRM_DELETE"] then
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

    if not StaticPopupDialogs["GUILDKOS_CONFIRM_CLEAR_RECENT"] then
        StaticPopupDialogs["GUILDKOS_CONFIRM_CLEAR_RECENT"] = {
            text = "Clear all Recently Seen open-world enemy records?",
            button1 = "Clear",
            button2 = "Cancel",
            OnAccept = function()
                if NS.DB and NS.DB.ClearRecentlySeen then
                    NS.DB:ClearRecentlySeen()
                end
                if NS.Print then
                    NS.Print("Cleared Recently Seen list.")
                end
            end,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
        }
    end

    if not StaticPopupDialogs["GUILDKOS_CONFIRM_CLEAR_STATS"] then
        StaticPopupDialogs["GUILDKOS_CONFIRM_CLEAR_STATS"] = {
            text = "Clear all personal Kill Stats records?\nThis cannot be undone.",
            button1 = "Clear",
            button2 = "Cancel",
            OnAccept = function()
                expandedStatsKeys = {}
                if NS.DB and NS.DB.ClearKillStats then
                    NS.DB:ClearKillStats()
                end
                if NS.Print then
                    NS.Print("Cleared personal Kill Stats.")
                end
            end,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
        }
    end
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
    elseif lower == "recent" or lower == "recentlyseen" or lower == "recently_seen" or lower == "seen" then
        return "recent"
    elseif lower == "stats" or lower == "killstats" or lower == "kill_stats" or lower == "kills" then
        return "stats"
    elseif lower == "settings" or lower == "options" then
        return "settings"
    elseif lower == "commands" or lower == "help" then
        return "commands"
    end
    return nil
end

--------------------------------------------------------------------------------
-- Custom Zero-Taint Classic Dropdown System (Self-Contained Backdrop Menu)
--------------------------------------------------------------------------------

CloseActiveDropdown = function()
    activeDropdownOwner = nil
    activeDropdownConfig = nil
    if dropdownMenu then
        dropdownMenu:Hide()
    end
    if dropdownDismissCatcher then
        dropdownDismissCatcher:Hide()
    end
end

local function EnsureDropdownMenu()
    if dropdownMenu then
        return dropdownMenu
    end

    dropdownDismissCatcher = CreateFrame("Button", nil, UIParent)
    dropdownDismissCatcher:SetAllPoints(UIParent)
    if dropdownDismissCatcher.SetFrameStrata then
        dropdownDismissCatcher:SetFrameStrata("DIALOG")
    end
    if dropdownDismissCatcher.SetFrameLevel then
        dropdownDismissCatcher:SetFrameLevel(90)
    end
    dropdownDismissCatcher:EnableMouse(true)
    dropdownDismissCatcher:Hide()
    dropdownDismissCatcher:SetScript("OnClick", function()
        CloseActiveDropdown()
    end)

    dropdownMenu = SafeCreateFrame("Frame", "GuildKoSDropdownMenu", UIParent, BACKDROP_TEMPLATE)
    if dropdownMenu.SetFrameStrata then
        dropdownMenu:SetFrameStrata("DIALOG")
    end
    if dropdownMenu.SetFrameLevel then
        dropdownMenu:SetFrameLevel(100)
    end
    if dropdownMenu.SetClampedToScreen then
        dropdownMenu:SetClampedToScreen(true)
    end
    dropdownMenu:EnableMouse(true)
    ApplyBackdrop(dropdownMenu, DROPDOWN_BACKDROP, 0.05, 0.06, 0.09, 0.98, 0.72, 0.58, 0.24, 0.95)
    dropdownMenu:Hide()

    dropdownScrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSDropdownScrollFrame", dropdownMenu, "UIPanelScrollFrameTemplate")
    dropdownScrollFrame:SetPoint("TOPLEFT", dropdownMenu, "TOPLEFT", 6, -6)
    dropdownScrollFrame:SetPoint("BOTTOMRIGHT", dropdownMenu, "BOTTOMRIGHT", -6, 6)

    dropdownScrollChild = CreateFrame("Frame", nil, dropdownScrollFrame)
    dropdownScrollChild:SetSize(140, 1)
    if dropdownScrollFrame.SetScrollChild then
        dropdownScrollFrame:SetScrollChild(dropdownScrollChild)
    end

    dropdownMenu.scrollFrame = dropdownScrollFrame
    dropdownMenu.scrollChild = dropdownScrollChild
    dropdownMenu.rowPool = dropdownRowPool
    if mainFrame then
        mainFrame.dropdownMenu = dropdownMenu
    end

    return dropdownMenu
end

local function AcquireDropdownRow(index)
    local row = dropdownRowPool[index]
    if row then
        return row
    end

    row = CreateFrame("Button", nil, dropdownScrollChild)
    row:SetHeight(DROPDOWN_ROW_HEIGHT)
    row:EnableMouse(true)

    local selectedBg = row:CreateTexture(nil, "BACKGROUND")
    selectedBg:SetAllPoints(row)
    selectedBg:SetColorTexture(0.28, 0.22, 0.09, 0.78)
    selectedBg:Hide()
    row.selectedBg = selectedBg

    local hoverBg = row:CreateTexture(nil, "HIGHLIGHT")
    hoverBg:SetAllPoints(row)
    hoverBg:SetColorTexture(1.0, 0.84, 0.30, 0.16)

    local activeBar = row:CreateTexture(nil, "ARTWORK")
    activeBar:SetWidth(2)
    activeBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -2)
    activeBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 2)
    activeBar:SetColorTexture(1.0, 0.82, 0.0, 1.0)
    activeBar:Hide()
    row.activeBar = activeBar

    local previewBtn = CreateFrame("Button", nil, row)
    previewBtn:SetSize(18, 18)
    previewBtn:SetPoint("RIGHT", row, "RIGHT", -3, 0)
    previewBtn:EnableMouse(true)
    if previewBtn.SetFrameLevel and row.GetFrameLevel then
        previewBtn:SetFrameLevel((row:GetFrameLevel() or 100) + 3)
    end

    local previewIcon = previewBtn:CreateTexture(nil, "ARTWORK")
    previewIcon:SetSize(13, 13)
    previewIcon:SetPoint("CENTER", previewBtn, "CENTER", 0, 0)
    previewIcon:SetTexture("Interface\\Common\\VoiceChat-Speaker")
    if previewIcon.SetVertexColor then
        previewIcon:SetVertexColor(0.95, 0.78, 0.22, 0.95)
    end
    previewBtn.icon = previewIcon

    previewBtn:SetScript("OnEnter", function(self)
        if self.icon and self.icon.SetVertexColor then
            self.icon:SetVertexColor(1.0, 0.94, 0.55, 1.0)
        end
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("Preview sound", 1.0, 0.82, 0.0)
            GameTooltip:Show()
        end
    end)
    previewBtn:SetScript("OnLeave", function(self)
        if self.icon and self.icon.SetVertexColor then
            self.icon:SetVertexColor(0.95, 0.78, 0.22, 0.95)
        end
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    previewBtn:SetScript("OnClick", function()
        if row.option and activeDropdownConfig and activeDropdownConfig.onPreview then
            activeDropdownConfig.onPreview(row.option)
        end
    end)
    previewBtn:Hide()
    row.previewBtn = previewBtn

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", row, "LEFT", 8, 0)
    label:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    row.label = label

    row:SetScript("OnClick", function(self)
        local cfg = activeDropdownConfig
        local opt = self.option
        CloseActiveDropdown()
        if opt and cfg and cfg.onSelect then
            cfg.onSelect(opt)
        end
    end)

    dropdownRowPool[index] = row
    return row
end

local function OpenDropdownMenu(anchorBtn, config)
    if not anchorBtn or type(config) ~= "table" then
        return
    end

    if activeDropdownOwner == anchorBtn and dropdownMenu and dropdownMenu:IsShown() then
        CloseActiveDropdown()
        return
    end

    CloseActiveDropdown()
    EnsureDropdownMenu()

    local items = config.items or {}
    local itemCount = #items
    if itemCount == 0 then
        return
    end

    local maxVisible = config.maxVisible or 9
    local needsScroll = (itemCount > maxVisible)
    local visibleCount = math.min(itemCount, maxVisible)
    local anchorWidth = (anchorBtn.GetWidth and anchorBtn:GetWidth()) or 0
    local menuWidth = math.max(config.minWidth or 124, anchorWidth)
    local menuHeight = visibleCount * DROPDOWN_ROW_HEIGHT + 12

    dropdownMenu:SetSize(menuWidth, menuHeight)
    dropdownMenu:ClearAllPoints()
    if config.alignRight then
        dropdownMenu:SetPoint("TOPRIGHT", anchorBtn, "BOTTOMRIGHT", 0, -2)
    else
        dropdownMenu:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -2)
    end

    dropdownScrollFrame:ClearAllPoints()
    dropdownScrollFrame:SetPoint("TOPLEFT", dropdownMenu, "TOPLEFT", 6, -6)
    if needsScroll then
        dropdownScrollFrame:SetPoint("BOTTOMRIGHT", dropdownMenu, "BOTTOMRIGHT", -24, 6)
    else
        dropdownScrollFrame:SetPoint("BOTTOMRIGHT", dropdownMenu, "BOTTOMRIGHT", -6, 6)
    end

    local scrollBar = dropdownScrollFrame.ScrollBar
    if scrollBar and scrollBar.SetShown then
        scrollBar:SetShown(needsScroll)
    end

    local rowWidth = math.max(80, menuWidth - (needsScroll and 30 or 12))
    local showPreview = (config.showPreview == true)
    local selectedValue = config.selectedValue

    for i = 1, itemCount do
        local opt = items[i]
        local row = AcquireDropdownRow(i)
        row.option = opt

        local optValue = (opt.value ~= nil) and opt.value or opt.name
        local optLabel = opt.label or opt.name or tostring(optValue or "")
        local isSelected = (selectedValue ~= nil and optValue == selectedValue)

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", dropdownScrollChild, "TOPLEFT", 0, -((i - 1) * DROPDOWN_ROW_HEIGHT))
        row:SetPoint("TOPRIGHT", dropdownScrollChild, "TOPRIGHT", 0, -((i - 1) * DROPDOWN_ROW_HEIGHT))

        row.selectedBg:SetShown(isSelected)
        row.activeBar:SetShown(isSelected)
        row.previewBtn:SetShown(showPreview)

        row.label:ClearAllPoints()
        row.label:SetPoint("LEFT", row, "LEFT", 8, 0)
        if showPreview then
            row.label:SetPoint("RIGHT", row.previewBtn, "LEFT", -4, 0)
        else
            row.label:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        end

        if isSelected then
            row.label:SetTextColor(1.0, 0.84, 0.16)
        else
            row.label:SetTextColor(0.90, 0.89, 0.85)
        end
        row.label:SetText(optLabel)
        row:Show()
    end

    for i = itemCount + 1, #dropdownRowPool do
        dropdownRowPool[i].option = nil
        dropdownRowPool[i]:Hide()
    end

    dropdownScrollChild:SetSize(rowWidth, math.max(1, itemCount * DROPDOWN_ROW_HEIGHT))
    if dropdownScrollFrame.SetVerticalScroll then
        dropdownScrollFrame:SetVerticalScroll(0)
    end
    if dropdownScrollFrame.UpdateScrollChildRect then
        dropdownScrollFrame:UpdateScrollChildRect()
    end

    activeDropdownOwner = anchorBtn
    activeDropdownConfig = config

    dropdownDismissCatcher:Show()
    dropdownMenu:Show()
    if dropdownMenu.Raise then
        dropdownMenu:Raise()
    end
end

local function CreateDropdownButton(parent, opts)
    opts = opts or {}
    local btn = SafeCreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
    btn:SetSize(opts.width or 140, opts.height or 22)
    btn:EnableMouse(true)
    ApplyBackdrop(btn, INSET_BACKDROP, 0.05, 0.06, 0.09, 0.96, 0.55, 0.46, 0.24, 0.88)

    local arrowTex = btn:CreateTexture(nil, "ARTWORK")
    arrowTex:SetSize(13, 13)
    arrowTex:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    arrowTex:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
    if arrowTex.SetTexCoord then
        arrowTex:SetTexCoord(0.12, 0.88, 0.12, 0.88)
    end
    if arrowTex.SetVertexColor then
        arrowTex:SetVertexColor(0.92, 0.78, 0.30, 0.95)
    end
    btn.arrowTex = arrowTex

    local rightAnchor = arrowTex
    if opts.hasSpeaker then
        local speakerBtn = CreateFrame("Button", nil, btn)
        speakerBtn:SetSize(18, 18)
        speakerBtn:SetPoint("RIGHT", arrowTex, "LEFT", -2, 0)
        speakerBtn:EnableMouse(true)
        if speakerBtn.SetFrameLevel and btn.GetFrameLevel then
            speakerBtn:SetFrameLevel((btn:GetFrameLevel() or 20) + 3)
        end

        local speakerIcon = speakerBtn:CreateTexture(nil, "ARTWORK")
        speakerIcon:SetSize(13, 13)
        speakerIcon:SetPoint("CENTER", speakerBtn, "CENTER", 0, 0)
        speakerIcon:SetTexture("Interface\\Common\\VoiceChat-Speaker")
        if speakerIcon.SetVertexColor then
            speakerIcon:SetVertexColor(0.95, 0.78, 0.22, 0.95)
        end
        speakerBtn.icon = speakerIcon

        speakerBtn:SetScript("OnEnter", function(self)
            if self.icon and self.icon.SetVertexColor then
                self.icon:SetVertexColor(1.0, 0.94, 0.55, 1.0)
            end
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine("Preview sound", 1.0, 0.82, 0.0)
                GameTooltip:Show()
            end
        end)
        speakerBtn:SetScript("OnLeave", function(self)
            if self.icon and self.icon.SetVertexColor then
                self.icon:SetVertexColor(0.95, 0.78, 0.22, 0.95)
            end
            if GameTooltip then
                GameTooltip:Hide()
            end
        end)
        speakerBtn:SetScript("OnClick", function()
            if opts.onPreview then
                opts.onPreview()
            end
        end)

        btn.speakerBtn = speakerBtn
        rightAnchor = speakerBtn
    end

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", btn, "LEFT", 8, 0)
    label:SetPoint("RIGHT", rightAnchor, "LEFT", -4, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetTextColor(0.94, 0.92, 0.86)
    btn.label = label

    btn:SetScript("OnEnter", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(0.86, 0.72, 0.28, 1.0)
        end
    end)
    btn:SetScript("OnLeave", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(0.55, 0.46, 0.24, 0.88)
        end
    end)
    btn:SetScript("OnClick", function(self)
        if opts.onOpen then
            opts.onOpen(self)
        end
    end)

    function btn:SetValueText(text)
        self.label:SetText(text or "")
    end

    return btn
end

--------------------------------------------------------------------------------
-- List View Helpers & Sorting
--------------------------------------------------------------------------------

local function GetEffectiveSortMode(isKosTab)
    local settings = GetSettingsSafe()
    local mode = settings and settings.listSortMode or "newest"
    if mode ~= "newest" and mode ~= "name" and mode ~= "kills" then
        mode = "newest"
    end
    if not isKosTab and mode == "kills" then
        return "newest"
    end
    return mode
end

local function FormatSortLabel(mode)
    if mode == "name" then
        return "Sort: Name A-Z"
    elseif mode == "kills" then
        return "Sort: Most Kills"
    end
    return "Sort: Newest"
end

local function UpdateSortDropdownLabel()
    if not mainFrame or not mainFrame.sortDropdown then
        return
    end
    local isKosTab = (activeTab == "kos")
    local mode = GetEffectiveSortMode(isKosTab)
    mainFrame.sortDropdown:SetValueText(FormatSortLabel(mode))
end

local function SortEntries(entries, sortMode)
    if sortMode == "name" then
        table.sort(entries, function(a, b)
            local na = string.lower(a.name or "")
            local nb = string.lower(b.name or "")
            if na ~= nb then
                return na < nb
            end
            local ta = tonumber(a.updatedAt) or tonumber(a.addedAt) or 0
            local tb = tonumber(b.updatedAt) or tonumber(b.addedAt) or 0
            return ta > tb
        end)
    elseif sortMode == "kills" then
        table.sort(entries, function(a, b)
            local ka = GetEntryKillCount(a)
            local kb = GetEntryKillCount(b)
            if ka ~= kb then
                return ka > kb
            end
            local ta = tonumber(a.updatedAt) or tonumber(a.addedAt) or 0
            local tb = tonumber(b.updatedAt) or tonumber(b.addedAt) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    else
        table.sort(entries, function(a, b)
            local ta = tonumber(a.updatedAt) or tonumber(a.addedAt) or 0
            local tb = tonumber(b.updatedAt) or tonumber(b.addedAt) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    end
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

    local faction = ResolveEntryFaction(entry)
    if faction then
        local factionColored = FormatFactionColoredSafe(faction) or faction
        GameTooltip:AddLine("Faction: " .. factionColored, 0.78, 0.78, 0.78)
    end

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

    -- Faction banner icon (14x14) or fallback status dot (8x8)
    local dot = row:CreateTexture(nil, "ARTWORK")
    dot:SetSize(14, 14)
    dot:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -7)
    row.dot = dot
    row.factionIcon = dot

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
    nameText:SetPoint("TOPLEFT", row, "TOPLEFT", 30, -7)
    nameText:SetPoint("RIGHT", timeText, "LEFT", -6, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    -- Reason + (addedBy) on second line
    local reasonText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    reasonText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 30, 8)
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

local function GetContentScrollWidth(scrollFrame)
    local rawWidth = scrollFrame and scrollFrame.GetWidth and scrollFrame:GetWidth()
    if rawWidth and rawWidth > 60 then
        return math.max(200, math.floor(rawWidth - 6))
    end
    local winW = (mainFrame and mainFrame.GetWidth and mainFrame:GetWidth()) or MIN_WINDOW_WIDTH
    if not winW or winW < MIN_WINDOW_WIDTH then
        winW = MIN_WINDOW_WIDTH
    end
    -- mainFrame width - left(12) - sidebar(138) - gap(10) - right(12) - scrollInsets(32) - pad(6)
    return math.max(200, math.floor(winW - SIDEBAR_WIDTH - 72))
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

    local recentCount = 0
    if NS.DB and NS.DB.GetRecentlySeenCount then
        recentCount = tonumber(NS.DB:GetRecentlySeenCount()) or 0
    end

    local statsPlayerCount = 0
    if NS.DB and NS.DB.GetKillStatsTotals then
        local _, _, pCount = NS.DB:GetKillStatsTotals()
        statsPlayerCount = tonumber(pCount) or 0
    elseif NS.DB and NS.DB.GetAllKillStatsEntries then
        local allStats = NS.DB:GetAllKillStatsEntries()
        statsPlayerCount = type(allStats) == "table" and #allStats or 0
    end

    if navButtons.kos and navButtons.kos.badge then
        navButtons.kos.badge:SetText(tostring(kosCount or 0))
    end
    if navButtons.watch and navButtons.watch.badge then
        navButtons.watch.badge:SetText(tostring(watchCount or 0))
    end
    if navButtons.recent and navButtons.recent.badge then
        navButtons.recent.badge:SetText(tostring(recentCount))
    end
    if navButtons.stats and navButtons.stats.badge then
        navButtons.stats.badge:SetText(tostring(statsPlayerCount))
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
    local sortMode = GetEffectiveSortMode(isKosTab)

    UpdateSortDropdownLabel()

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

    SortEntries(entries, sortMode)

    local scrollChild = mainFrame.scrollChild
    local scrollChildWidth = GetContentScrollWidth(mainFrame.scrollFrame)
    scrollChild:SetWidth(scrollChildWidth)

    if mainFrame.emptyText then
        mainFrame.emptyText:SetWidth(math.max(220, scrollChildWidth - 20))
    end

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

        local iconX = isKosRow and 29 or 10
        row.dot:ClearAllPoints()
        if isKosRow then
            row.expandText:SetText(isExpanded and "[-]" or "[+]")
            if isExpanded then
                row.expandText:SetTextColor(1.0, 0.85, 0.25)
            else
                row.expandText:SetTextColor(0.86, 0.72, 0.26)
            end
            row.expandText:Show()
        else
            row.expandText:Hide()
        end

        local faction = ResolveEntryFaction(entry)
        local tex, left, right, top, bottom = GetFactionIconSafe(faction)
        if tex then
            row.dot:SetSize(14, 14)
            row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", iconX, -7)
            row.dot:SetTexture(tex)
            if row.dot.SetTexCoord then
                row.dot:SetTexCoord(left or 0.08, right or 0.92, top or 0.08, bottom or 0.92)
            end
            if row.dot.SetVertexColor then
                row.dot:SetVertexColor(1, 1, 1, 1)
            end
        else
            row.dot:SetSize(8, 8)
            row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", iconX + 3, -10)
            if entry.listType == NS.LIST_KOS then
                row.dot:SetColorTexture(0.92, 0.22, 0.22, 1.0)
            else
                row.dot:SetColorTexture(0.88, 0.68, 0.10, 1.0)
            end
            if row.dot.SetTexCoord then
                row.dot:SetTexCoord(0, 1, 0, 1)
            end
            if row.dot.SetVertexColor then
                row.dot:SetVertexColor(1, 1, 1, 1)
            end
        end

        local canEdit = (NS.CanEditEntry and NS.CanEditEntry(entry)) and true or false
        row.editBtn:SetShown(canEdit)
        row.removeBtn:SetShown(canEdit)

        local rightPad = canEdit and -122 or -12
        local nameLeft = iconX + 20
        local leftPad = isKosRow and 29 or 30
        row.timeText:ClearAllPoints()
        row.timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", rightPad, -9)
        row.nameText:ClearAllPoints()
        row.nameText:SetPoint("TOPLEFT", row, "TOPLEFT", nameLeft, -7)
        row.nameText:SetPoint("RIGHT", row.timeText, "LEFT", -6, 0)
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

--------------------------------------------------------------------------------
-- Shared Helpers for Recently Seen & Kill Stats Views
--------------------------------------------------------------------------------

local function FormatScaleLabelSafe(allyCount, enemyCount)
    if type(NS.FormatScaleLabel) == "function" then
        local label, colorCode = NS.FormatScaleLabel(allyCount, enemyCount)
        if type(label) == "string" and label ~= "" then
            return label, colorCode or "|cff4ade80"
        end
    end
    local a = math.max(1, math.floor(tonumber(allyCount) or 1))
    local e = math.max(1, math.floor(tonumber(enemyCount) or 1))
    local left = (a > 5) and "RAID" or tostring(a)
    local right = (e > 5) and "RAID" or tostring(e)
    local label = left .. "v" .. right
    local colorCode
    if a > 5 or e > 5 then
        colorCode = "|cffff9933"
    elseif a > 1 or e > 1 then
        colorCode = "|cff60a5fa"
    else
        colorCode = "|cff4ade80"
    end
    return label, colorCode
end

local function GetKillStatsEntrySafe(nameOrKey)
    if not nameOrKey or not (NS.DB and NS.DB.GetKillStatsEntry) then
        return nil
    end
    return NS.DB:GetKillStatsEntry(nameOrKey)
end

local function GetListEntrySafe(nameOrKey)
    if not nameOrKey or not (NS.DB and NS.DB.GetEntry) then
        return nil
    end
    return NS.DB:GetEntry(nameOrKey)
end

local function FormatWLInline(wins, losses)
    local w = tonumber(wins) or 0
    local l = tonumber(losses) or 0
    return string.format("|cff4ade80W:%d|r |cff8a8d96/|r |cffff5555L:%d|r", w, l)
end

local function FormatPlayerDisplayName(name, classFile, fallbackColor)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name or "Unknown", classFile)
    end
    return (fallbackColor or "|cffffffff") .. (name or "Unknown") .. "|r"
end

local function ApplyFactionIconOrFallback(iconTex, row, rawFaction, iconX)
    local faction = NormalizeFactionSafe(rawFaction)
    local tex, left, right, top, bottom = GetFactionIconSafe(faction)
    iconTex:ClearAllPoints()
    if tex then
        iconTex:SetSize(14, 14)
        iconTex:SetPoint("TOPLEFT", row, "TOPLEFT", iconX, -7)
        iconTex:SetTexture(tex)
        if iconTex.SetTexCoord then
            iconTex:SetTexCoord(left or 0.08, right or 0.92, top or 0.08, bottom or 0.92)
        end
        if iconTex.SetVertexColor then
            iconTex:SetVertexColor(1, 1, 1, 1)
        end
    else
        iconTex:SetSize(8, 8)
        iconTex:SetPoint("TOPLEFT", row, "TOPLEFT", iconX + 3, -10)
        iconTex:SetColorTexture(0.88, 0.68, 0.10, 1.0)
        if iconTex.SetTexCoord then
            iconTex:SetTexCoord(0, 1, 0, 1)
        end
        if iconTex.SetVertexColor then
            iconTex:SetVertexColor(1, 1, 1, 1)
        end
    end
end

local function AttachPromotionControls(row)
    local rowLevel = (row.GetFrameLevel and row:GetFrameLevel()) or 20

    local watchBtn = SafeCreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    watchBtn:SetSize(58, 22)
    watchBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    if watchBtn.SetFrameLevel then
        watchBtn:SetFrameLevel(rowLevel + 3)
    end
    if watchBtn.SetText then
        watchBtn:SetText("+ Watch")
    end
    watchBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        local entry = row.entry
        if entry and NS.Popup and NS.Popup.OpenAdd then
            NS.Popup:OpenAdd(NS.LIST_WATCH, entry.name, entry.targetClass, entry.targetFaction)
        end
    end)
    row.watchBtn = watchBtn

    local kosBtn = SafeCreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    kosBtn:SetSize(50, 22)
    kosBtn:SetPoint("RIGHT", watchBtn, "LEFT", -4, 0)
    if kosBtn.SetFrameLevel then
        kosBtn:SetFrameLevel(rowLevel + 3)
    end
    if kosBtn.SetText then
        kosBtn:SetText("+ KoS")
    end
    kosBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        local entry = row.entry
        if entry and NS.Popup and NS.Popup.OpenAdd then
            NS.Popup:OpenAdd(NS.LIST_KOS, entry.name, entry.targetClass, entry.targetFaction)
        end
    end)
    row.kosBtn = kosBtn

    local statusBadge = SafeCreateFrame("Frame", nil, row, BACKDROP_TEMPLATE)
    statusBadge:SetSize(56, 20)
    statusBadge:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    if statusBadge.SetFrameLevel then
        statusBadge:SetFrameLevel(rowLevel + 2)
    end
    local statusText = statusBadge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetAllPoints(statusBadge)
    statusText:SetJustifyH("CENTER")
    statusText:SetWordWrap(false)
    statusBadge.text = statusText
    statusBadge:Hide()
    row.statusBadge = statusBadge
end

local function UpdatePromotionControls(row, entry)
    local existing = entry and GetListEntrySafe(entry.key or entry.name) or nil
    if existing and existing.listType == NS.LIST_KOS then
        row.kosBtn:Hide()
        row.watchBtn:Hide()
        row.statusBadge:ClearAllPoints()
        row.statusBadge:SetSize(56, 20)
        row.statusBadge:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        ApplyBackdrop(row.statusBadge, ROW_BACKDROP, 0.26, 0.06, 0.06, 0.90, 0.80, 0.24, 0.24, 0.85)
        row.statusBadge.text:SetText("|cffff5555On KoS|r")
        row.statusBadge:Show()
        return -70
    elseif existing and existing.listType == NS.LIST_WATCH then
        row.watchBtn:Hide()
        row.kosBtn:ClearAllPoints()
        row.kosBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        row.kosBtn:Show()
        row.statusBadge:ClearAllPoints()
        row.statusBadge:SetSize(58, 20)
        row.statusBadge:SetPoint("RIGHT", row.kosBtn, "LEFT", -4, 0)
        ApplyBackdrop(row.statusBadge, ROW_BACKDROP, 0.24, 0.18, 0.04, 0.90, 0.82, 0.64, 0.14, 0.85)
        row.statusBadge.text:SetText("|cffe6b800Watched|r")
        row.statusBadge:Show()
        return -126
    else
        row.statusBadge:Hide()
        row.watchBtn:ClearAllPoints()
        row.watchBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        row.watchBtn:Show()
        row.kosBtn:ClearAllPoints()
        row.kosBtn:SetPoint("RIGHT", row.watchBtn, "LEFT", -4, 0)
        row.kosBtn:Show()
        return -124
    end
end

--------------------------------------------------------------------------------
-- Recently Seen View Helpers, Pooled Rows & Refresh
--------------------------------------------------------------------------------

local function GetEffectiveRecentSortMode()
    local settings = GetSettingsSafe()
    local mode = settings and settings.recentSortMode or "recent"
    if mode ~= "recent" and mode ~= "name" and mode ~= "wins" and mode ~= "losses" then
        mode = "recent"
    end
    return mode
end

local function FormatRecentSortLabel(mode)
    if mode == "name" then
        return "Sort: Name A-Z"
    elseif mode == "wins" then
        return "Sort: Most Kills"
    elseif mode == "losses" then
        return "Sort: Most Deaths"
    end
    return "Sort: Last Seen"
end

local function UpdateRecentSortDropdownLabel()
    if not mainFrame or not mainFrame.recentSortDropdown then
        return
    end
    mainFrame.recentSortDropdown:SetValueText(FormatRecentSortLabel(GetEffectiveRecentSortMode()))
end

local function SortRecentEntries(entries, sortMode)
    if sortMode == "name" then
        table.sort(entries, function(a, b)
            local na = string.lower(a.name or "")
            local nb = string.lower(b.name or "")
            if na ~= nb then
                return na < nb
            end
            return (tonumber(a.lastSeen) or 0) > (tonumber(b.lastSeen) or 0)
        end)
    elseif sortMode == "wins" then
        table.sort(entries, function(a, b)
            local sa = GetKillStatsEntrySafe(a.key or a.name)
            local sb = GetKillStatsEntrySafe(b.key or b.name)
            local wa = sa and tonumber(sa.wins) or 0
            local wb = sb and tonumber(sb.wins) or 0
            if wa ~= wb then
                return wa > wb
            end
            local ta = tonumber(a.lastSeen) or 0
            local tb = tonumber(b.lastSeen) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    elseif sortMode == "losses" then
        table.sort(entries, function(a, b)
            local sa = GetKillStatsEntrySafe(a.key or a.name)
            local sb = GetKillStatsEntrySafe(b.key or b.name)
            local la = sa and tonumber(sa.losses) or 0
            local lb = sb and tonumber(sb.losses) or 0
            if la ~= lb then
                return la > lb
            end
            local ta = tonumber(a.lastSeen) or 0
            local tb = tonumber(b.lastSeen) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    else
        table.sort(entries, function(a, b)
            local ta = tonumber(a.lastSeen) or 0
            local tb = tonumber(b.lastSeen) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    end
end

local function MatchesRecentSearch(entry, queryLower)
    if not queryLower or queryLower == "" then
        return true
    end
    if string.find(string.lower(entry.name or ""), queryLower, 1, true) then
        return true
    end
    if string.find(string.lower(entry.guildName or ""), queryLower, 1, true) then
        return true
    end
    if string.find(string.lower(entry.zone or ""), queryLower, 1, true) then
        return true
    end
    return false
end

local function ShowRecentRowTooltip(row)
    local entry = row.entry
    if not entry or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()

    GameTooltip:AddDoubleLine(
        FormatPlayerDisplayName(entry.name, entry.targetClass, "|cff93c5fd"),
        "|cff93c5fdRecently Seen|r"
    )

    local faction = NormalizeFactionSafe(entry.targetFaction)
    if faction then
        local factionColored = FormatFactionColoredSafe(faction) or faction
        GameTooltip:AddLine("Faction: " .. factionColored, 0.78, 0.78, 0.78)
    end

    local lvl = tonumber(entry.level)
    if lvl and lvl > 0 then
        GameTooltip:AddLine("Level: " .. tostring(math.floor(lvl)), 0.86, 0.86, 0.84)
    end

    if type(entry.guildName) == "string" and entry.guildName ~= "" then
        GameTooltip:AddLine("Guild: <" .. entry.guildName .. ">", 0.78, 0.84, 0.90)
    end

    if type(entry.zone) == "string" and entry.zone ~= "" then
        GameTooltip:AddLine("Zone: " .. entry.zone, 0.82, 0.82, 0.82)
    end

    local seenStr = nil
    if entry.lastSeen and NS.FormatKillTimestamp then
        seenStr = NS.FormatKillTimestamp(entry.lastSeen)
    elseif entry.lastSeen and NS.FormatRelativeTime then
        seenStr = NS.FormatRelativeTime(entry.lastSeen)
    end
    if seenStr and seenStr ~= "" then
        GameTooltip:AddLine("Last Seen: " .. seenStr, 0.72, 0.75, 0.80)
    end

    local stats = GetKillStatsEntrySafe(entry.key or entry.name)
    local wins = stats and tonumber(stats.wins) or 0
    local losses = stats and tonumber(stats.losses) or 0
    GameTooltip:AddLine("Personal Record: " .. FormatWLInline(wins, losses), 0.78, 0.78, 0.78)

    local existing = GetListEntrySafe(entry.key or entry.name)
    if existing and existing.listType == NS.LIST_KOS then
        GameTooltip:AddLine("Status: On Guild Kill on Sight", 1.0, 0.38, 0.38)
    elseif existing and existing.listType == NS.LIST_WATCH then
        GameTooltip:AddLine("Status: On Guild Watch List", 0.95, 0.78, 0.18)
    end

    GameTooltip:Show()
end

local function AcquireRecentRow(parent, index)
    local row = recentRowPool[index]
    if row then
        return row
    end

    row = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    row:SetHeight(ROW_HEIGHT)
    row:EnableMouse(true)

    local hoverBg = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    hoverBg:SetAllPoints(row)
    hoverBg:SetColorTexture(0.58, 0.77, 0.99, 0.08)
    hoverBg:Hide()
    row.hoverBg = hoverBg

    local factionIcon = row:CreateTexture(nil, "ARTWORK")
    factionIcon:SetSize(14, 14)
    factionIcon:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -7)
    row.factionIcon = factionIcon

    AttachPromotionControls(row)

    local timeText = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -124, -9)
    timeText:SetJustifyH("RIGHT")
    timeText:SetWordWrap(false)
    timeText:SetTextColor(0.56, 0.59, 0.65)
    row.timeText = timeText

    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameText:SetPoint("TOPLEFT", row, "TOPLEFT", 30, -7)
    nameText:SetPoint("RIGHT", timeText, "LEFT", -6, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    local metaText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    metaText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 30, 8)
    metaText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -124, 8)
    metaText:SetJustifyH("LEFT")
    metaText:SetWordWrap(false)
    metaText:SetTextColor(0.76, 0.78, 0.82)
    row.metaText = metaText

    row:SetScript("OnEnter", function(self)
        self.hoverBg:Show()
        ShowRecentRowTooltip(self)
    end)
    row:SetScript("OnLeave", function(self)
        self.hoverBg:Hide()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    recentRowPool[index] = row
    return row
end

RefreshRecentView = function()
    if not mainFrame or not mainFrame.recentView then
        return
    end

    local sortMode = GetEffectiveRecentSortMode()
    UpdateRecentSortDropdownLabel()

    local entries = {}
    if NS.DB and NS.DB.GetRecentlySeenEntries then
        local all = NS.DB:GetRecentlySeenEntries() or {}
        local queryLower = string.lower((recentSearchQuery or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        for i = 1, #all do
            if MatchesRecentSearch(all[i], queryLower) then
                entries[#entries + 1] = all[i]
            end
        end
    end

    SortRecentEntries(entries, sortMode)

    local scrollChild = mainFrame.recentScrollChild
    local scrollChildWidth = GetContentScrollWidth(mainFrame.recentScrollFrame)
    scrollChild:SetWidth(scrollChildWidth)

    if mainFrame.recentEmptyText then
        mainFrame.recentEmptyText:SetWidth(math.max(220, scrollChildWidth - 20))
    end

    local count = #entries
    local yOffset = 0

    for i = 1, count do
        local entry = entries[i]
        local row = AcquireRecentRow(scrollChild, i)
        row.entry = entry

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -yOffset)
        row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -yOffset)

        local isEven = (i % 2 == 0)
        if isEven then
            ApplyBackdrop(row, ROW_BACKDROP, 0.11, 0.12, 0.16, 0.88, 0.28, 0.34, 0.44, 0.55)
        else
            ApplyBackdrop(row, ROW_BACKDROP, 0.08, 0.09, 0.13, 0.88, 0.28, 0.34, 0.44, 0.55)
        end

        ApplyFactionIconOrFallback(row.factionIcon, row, entry.targetFaction, 10)
        local rightPad = UpdatePromotionControls(row, entry)

        row.timeText:ClearAllPoints()
        row.timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", rightPad, -9)
        row.nameText:ClearAllPoints()
        row.nameText:SetPoint("TOPLEFT", row, "TOPLEFT", 30, -7)
        row.nameText:SetPoint("RIGHT", row.timeText, "LEFT", -6, 0)
        row.metaText:ClearAllPoints()
        row.metaText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 30, 8)
        row.metaText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", rightPad, 8)

        local displayName = FormatPlayerDisplayName(entry.name, entry.targetClass, "|cff93c5fd")
        local stats = GetKillStatsEntrySafe(entry.key or entry.name)
        local wins = stats and tonumber(stats.wins) or 0
        local losses = stats and tonumber(stats.losses) or 0
        if wins > 0 or losses > 0 then
            row.nameText:SetText(displayName .. "  " .. FormatWLInline(wins, losses))
        else
            row.nameText:SetText(displayName)
        end

        local relTime = (entry.lastSeen and NS.FormatRelativeTime) and NS.FormatRelativeTime(entry.lastSeen) or ""
        row.timeText:SetText(relTime)

        local parts = {}
        local lvl = tonumber(entry.level)
        if lvl and lvl > 0 then
            parts[#parts + 1] = "Lv " .. tostring(math.floor(lvl))
        end
        if type(entry.guildName) == "string" and entry.guildName ~= "" then
            parts[#parts + 1] = "<" .. entry.guildName .. ">"
        end
        if type(entry.zone) == "string" and entry.zone ~= "" then
            parts[#parts + 1] = entry.zone
        end
        if #parts > 0 then
            row.metaText:SetText(table.concat(parts, " |cff8a8d96·|r "))
        else
            row.metaText:SetText("|cff7d828cOpen world|r")
        end

        row:Show()
        yOffset = yOffset + ROW_HEIGHT + ROW_SPACING
    end

    for i = count + 1, #recentRowPool do
        recentRowPool[i].entry = nil
        recentRowPool[i]:Hide()
    end

    scrollChild:SetHeight((yOffset > 0) and yOffset or 1)
    if mainFrame.recentScrollFrame.UpdateScrollChildRect then
        mainFrame.recentScrollFrame:UpdateScrollChildRect()
    end

    if count == 0 then
        if recentSearchQuery and recentSearchQuery:gsub("%s+", "") ~= "" then
            mainFrame.recentEmptyText:SetText("No matching recently seen enemies found.")
        else
            mainFrame.recentEmptyText:SetText("No enemy players seen in the open world yet.\nTarget, mouseover, or spot enemy nameplates in the open world.")
        end
        mainFrame.recentEmptyText:Show()
    else
        mainFrame.recentEmptyText:Hide()
    end
end

--------------------------------------------------------------------------------
-- Kill Stats View Helpers, Columnar Drawer, Pooled Rows & Refresh
--------------------------------------------------------------------------------

local function GetEffectiveKillStatsSortMode()
    local settings = GetSettingsSafe()
    local mode = settings and settings.killStatsSortMode or "recent"
    if mode ~= "recent" and mode ~= "wins" and mode ~= "losses" and mode ~= "name" then
        mode = "recent"
    end
    return mode
end

local function FormatKillStatsSortLabel(mode)
    if mode == "wins" then
        return "Sort: Most Kills"
    elseif mode == "losses" then
        return "Sort: Most Deaths"
    elseif mode == "name" then
        return "Sort: Name A-Z"
    end
    return "Sort: Last Encounter"
end

local function UpdateKillStatsSortDropdownLabel()
    if not mainFrame or not mainFrame.statsSortDropdown then
        return
    end
    mainFrame.statsSortDropdown:SetValueText(FormatKillStatsSortLabel(GetEffectiveKillStatsSortMode()))
end

local function SortKillStatsEntries(entries, sortMode)
    if sortMode == "wins" then
        table.sort(entries, function(a, b)
            local wa = tonumber(a.wins) or 0
            local wb = tonumber(b.wins) or 0
            if wa ~= wb then
                return wa > wb
            end
            local la = tonumber(a.losses) or 0
            local lb = tonumber(b.losses) or 0
            if la ~= lb then
                return la < lb
            end
            local ta = tonumber(a.lastEventAt) or 0
            local tb = tonumber(b.lastEventAt) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    elseif sortMode == "losses" then
        table.sort(entries, function(a, b)
            local la = tonumber(a.losses) or 0
            local lb = tonumber(b.losses) or 0
            if la ~= lb then
                return la > lb
            end
            local wa = tonumber(a.wins) or 0
            local wb = tonumber(b.wins) or 0
            if wa ~= wb then
                return wa < wb
            end
            local ta = tonumber(a.lastEventAt) or 0
            local tb = tonumber(b.lastEventAt) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    elseif sortMode == "name" then
        table.sort(entries, function(a, b)
            local na = string.lower(a.name or "")
            local nb = string.lower(b.name or "")
            if na ~= nb then
                return na < nb
            end
            return (tonumber(a.lastEventAt) or 0) > (tonumber(b.lastEventAt) or 0)
        end)
    else
        table.sort(entries, function(a, b)
            local ta = tonumber(a.lastEventAt) or 0
            local tb = tonumber(b.lastEventAt) or 0
            if ta ~= tb then
                return ta > tb
            end
            return string.lower(a.name or "") < string.lower(b.name or "")
        end)
    end
end

local function MatchesKillStatsSearch(entry, queryLower)
    if not queryLower or queryLower == "" then
        return true
    end
    if string.find(string.lower(entry.name or ""), queryLower, 1, true) then
        return true
    end
    if string.find(string.lower(entry.guildName or ""), queryLower, 1, true) then
        return true
    end
    if type(entry.events) == "table" then
        for i = 1, #entry.events do
            local ev = entry.events[i]
            if type(ev) == "table" and type(ev.zone) == "string" and ev.zone ~= "" then
                if string.find(string.lower(ev.zone), queryLower, 1, true) then
                    return true
                end
            end
        end
    end
    return false
end

local function FormatNamedParticipants(list, totalOtherCount, maxNames)
    local limit = maxNames or 4
    local colored = {}
    if type(list) == "table" then
        for i = 1, #list do
            if #colored >= limit then
                break
            end
            local p = list[i]
            if type(p) == "table" and type(p.name) == "string" and p.name ~= "" then
                if NS.ColorByClass then
                    colored[#colored + 1] = NS.ColorByClass(p.name, p.classFile)
                else
                    colored[#colored + 1] = p.name
                end
            elseif type(p) == "string" and p ~= "" then
                colored[#colored + 1] = p
            end
        end
    end

    local shownCount = #colored
    local listLen = (type(list) == "table") and #list or 0
    local total = math.max(listLen, tonumber(totalOtherCount) or 0)
    local extra = math.max(0, total - shownCount)

    if shownCount == 0 then
        if extra > 0 then
            return string.format("%d %s", extra, (extra == 1) and "other" or "others")
        end
        return nil
    end

    if extra > 0 then
        return table.concat(colored, ", ") .. string.format(" & %d %s", extra, (extra == 1) and "other" or "others")
    elseif shownCount == 1 then
        return colored[1]
    elseif shownCount == 2 then
        return colored[1] .. " & " .. colored[2]
    else
        return table.concat(colored, ", ", 1, shownCount - 1) .. " & " .. colored[shownCount]
    end
end

local function FormatEncounterDetails(ev, ownerEntry)
    local zone = (ev and type(ev.zone) == "string" and ev.zone ~= "") and ev.zone or nil
    local evType = ev and ev.type or "KILL"

    local withNames = nil
    if evType == "DEATH" then
        local ownerKey = ownerEntry and (ownerEntry.key or (NS.NameKey and NS.NameKey(ownerEntry.name)) or string.lower(ownerEntry.name or "")) or nil
        local others = {}
        if ev and type(ev.attackers) == "table" then
            for i = 1, #ev.attackers do
                local att = ev.attackers[i]
                if type(att) == "table" and type(att.name) == "string" and att.name ~= "" then
                    local attKey = (NS.NameKey and NS.NameKey(att.name)) or string.lower(att.name)
                    if not ownerKey or attKey ~= ownerKey then
                        others[#others + 1] = att
                    end
                elseif type(att) == "string" and att ~= "" then
                    local attKey = (NS.NameKey and NS.NameKey(att)) or string.lower(att)
                    if not ownerKey or attKey ~= ownerKey then
                        others[#others + 1] = att
                    end
                end
            end
        end
        local otherCount = math.max(#others, (tonumber(ev and ev.enemyCount) or 1) - 1)
        withNames = FormatNamedParticipants(others, otherCount, 4)
    else
        local allies = (ev and type(ev.allies) == "table") and ev.allies or nil
        local otherAllyCount = math.max(allies and #allies or 0, (tonumber(ev and ev.allyCount) or 1) - 1)
        withNames = FormatNamedParticipants(allies, otherAllyCount, 4)
    end

    if withNames and withNames ~= "" then
        if zone then
            return "with " .. withNames .. " |cff8a8d96·|r " .. zone
        end
        return "with " .. withNames
    end
    return zone or "Unknown zone"
end

local function ShowKillStatsRowTooltip(row)
    local entry = row.entry
    if not entry or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()

    GameTooltip:AddDoubleLine(
        FormatPlayerDisplayName(entry.name, entry.targetClass, "|cff6ee7b7"),
        "|cff6ee7b7Kill Stats|r"
    )

    GameTooltip:AddLine("Record: " .. FormatWLInline(entry.wins, entry.losses), 0.90, 0.90, 0.90)

    local faction = NormalizeFactionSafe(entry.targetFaction)
    if faction then
        local factionColored = FormatFactionColoredSafe(faction) or faction
        GameTooltip:AddLine("Faction: " .. factionColored, 0.78, 0.78, 0.78)
    end

    if type(entry.guildName) == "string" and entry.guildName ~= "" then
        GameTooltip:AddLine("Guild: <" .. entry.guildName .. ">", 0.78, 0.84, 0.90)
    end

    local latestEv = (type(entry.events) == "table") and entry.events[1] or nil
    if latestEv and type(latestEv.zone) == "string" and latestEv.zone ~= "" then
        GameTooltip:AddLine("Last Encounter Zone: " .. latestEv.zone, 0.82, 0.82, 0.82)
    end

    if entry.lastEventAt then
        local tsStr = (NS.FormatKillTimestamp and NS.FormatKillTimestamp(entry.lastEventAt))
            or (NS.FormatRelativeTime and NS.FormatRelativeTime(entry.lastEventAt))
            or ""
        if tsStr ~= "" then
            GameTooltip:AddLine("Last Encounter: " .. tsStr, 0.72, 0.75, 0.80)
        end
    end

    local existing = GetListEntrySafe(entry.key or entry.name)
    if existing and existing.listType == NS.LIST_KOS then
        GameTooltip:AddLine("Status: On Guild Kill on Sight", 1.0, 0.38, 0.38)
    elseif existing and existing.listType == NS.LIST_WATCH then
        GameTooltip:AddLine("Status: On Guild Watch List", 0.95, 0.78, 0.18)
    end

    GameTooltip:AddLine("Click row to view encounter history.", 0.65, 0.72, 0.82)
    GameTooltip:Show()
end

local function ShowEncounterSubRowTooltip(subRow)
    local ev = subRow.event
    local ownerEntry = subRow.ownerEntry
    if not ev or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(subRow, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()

    local isDeath = (ev.type == "DEATH")
    local resultLabel = isDeath and "|cffff5555DEATH|r" or "|cff4ade80KILL|r"
    local scaleLabel, scaleColor = FormatScaleLabelSafe(ev.allyCount, ev.enemyCount)
    GameTooltip:AddDoubleLine(resultLabel, scaleColor .. scaleLabel .. "|r")

    local exactTs = (ev.timestamp and NS.FormatKillTimestamp and NS.FormatKillTimestamp(ev.timestamp))
        or (ev.timestamp and NS.FormatRelativeTime and NS.FormatRelativeTime(ev.timestamp))
        or "unknown"
    GameTooltip:AddLine("When: " .. exactTs, 0.85, 0.86, 0.90)

    local zone = (type(ev.zone) == "string" and ev.zone ~= "") and ev.zone or "Unknown zone"
    GameTooltip:AddLine("Zone: " .. zone, 0.82, 0.82, 0.82)

    if isDeath then
        local attStr = FormatNamedParticipants(ev.attackers, tonumber(ev.enemyCount) or 1, 5)
        if attStr and attStr ~= "" then
            GameTooltip:AddLine("Attackers: " .. attStr, 0.92, 0.84, 0.84, true)
        end
    else
        local otherAllies = math.max((type(ev.allies) == "table" and #ev.allies or 0), (tonumber(ev.allyCount) or 1) - 1)
        local allyStr = FormatNamedParticipants(ev.allies, otherAllies, 4)
        if allyStr and allyStr ~= "" then
            GameTooltip:AddLine("With Allies: " .. allyStr, 0.84, 0.92, 0.86, true)
        elseif ownerEntry and ownerEntry.name then
            GameTooltip:AddLine("Solo kill on " .. FormatPlayerDisplayName(ownerEntry.name, ownerEntry.targetClass, "|cffffffff"), 0.84, 0.92, 0.86, true)
        end
    end

    GameTooltip:Show()
end

local function AcquireKillStatsRow(parent, index)
    local row = killStatsRowPool[index]
    if row then
        return row
    end

    row = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    row:SetHeight(ROW_HEIGHT)
    row:EnableMouse(true)

    local hoverBg = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    hoverBg:SetAllPoints(row)
    hoverBg:SetColorTexture(0.43, 0.91, 0.72, 0.08)
    hoverBg:Hide()
    row.hoverBg = hoverBg

    local expandText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    expandText:SetPoint("TOPLEFT", row, "TOPLEFT", 7, -7)
    expandText:SetWidth(20)
    expandText:SetJustifyH("LEFT")
    expandText:SetWordWrap(false)
    expandText:SetTextColor(0.86, 0.72, 0.26)
    expandText:SetText("[+]")
    row.expandText = expandText

    local factionIcon = row:CreateTexture(nil, "ARTWORK")
    factionIcon:SetSize(14, 14)
    factionIcon:SetPoint("TOPLEFT", row, "TOPLEFT", 29, -7)
    row.factionIcon = factionIcon

    AttachPromotionControls(row)

    local timeText = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -124, -9)
    timeText:SetJustifyH("RIGHT")
    timeText:SetWordWrap(false)
    timeText:SetTextColor(0.56, 0.59, 0.65)
    row.timeText = timeText

    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameText:SetPoint("TOPLEFT", row, "TOPLEFT", 49, -7)
    nameText:SetPoint("RIGHT", timeText, "LEFT", -6, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    local metaText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    metaText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 29, 8)
    metaText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -124, 8)
    metaText:SetJustifyH("LEFT")
    metaText:SetWordWrap(false)
    metaText:SetTextColor(0.76, 0.78, 0.82)
    row.metaText = metaText

    row:SetScript("OnEnter", function(self)
        self.hoverBg:Show()
        ShowKillStatsRowTooltip(self)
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
        CloseActiveDropdown()
        local entry = self.entry
        if not entry or not entry.key then
            return
        end
        if expandedStatsKeys[entry.key] then
            expandedStatsKeys[entry.key] = nil
        else
            expandedStatsKeys[entry.key] = true
        end
        RefreshKillStatsView()
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            ShowKillStatsRowTooltip(self)
        end
    end)

    killStatsRowPool[index] = row
    return row
end

local function AcquireKillStatsDrawer(parent, index)
    local drawer = killStatsDrawerPool[index]
    if drawer then
        return drawer
    end

    drawer = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    ApplyBackdrop(drawer, HISTORY_BACKDROP, 0.04, 0.05, 0.07, 0.95, 0.26, 0.56, 0.44, 0.78)

    local headerBg = drawer:CreateTexture(nil, "BACKGROUND", nil, 1)
    headerBg:SetPoint("TOPLEFT", drawer, "TOPLEFT", 4, -4)
    headerBg:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -4, -4)
    headerBg:SetHeight(19)
    headerBg:SetColorTexture(0.08, 0.11, 0.13, 0.88)
    drawer.headerBg = headerBg

    local hdrResult = drawer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrResult:SetPoint("TOPLEFT", drawer, "TOPLEFT", 6, -7)
    hdrResult:SetWidth(STATS_COL_RESULT_W)
    hdrResult:SetJustifyH("CENTER")
    hdrResult:SetWordWrap(false)
    hdrResult:SetTextColor(1.0, 0.82, 0.0)
    hdrResult:SetText("Result")
    drawer.hdrResult = hdrResult

    local hdrScale = drawer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrScale:SetPoint("TOPLEFT", drawer, "TOPLEFT", 6 + STATS_COL_RESULT_W + 4, -7)
    hdrScale:SetWidth(STATS_COL_SCALE_W)
    hdrScale:SetJustifyH("CENTER")
    hdrScale:SetWordWrap(false)
    hdrScale:SetTextColor(1.0, 0.82, 0.0)
    hdrScale:SetText("Scale")
    drawer.hdrScale = hdrScale

    local hdrWhen = drawer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrWhen:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -6, -7)
    hdrWhen:SetWidth(STATS_COL_WHEN_W)
    hdrWhen:SetJustifyH("RIGHT")
    hdrWhen:SetWordWrap(false)
    hdrWhen:SetTextColor(1.0, 0.82, 0.0)
    hdrWhen:SetText("When")
    drawer.hdrWhen = hdrWhen

    local hdrDetails = drawer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrDetails:SetPoint("TOPLEFT", drawer, "TOPLEFT", 6 + STATS_COL_RESULT_W + 4 + STATS_COL_SCALE_W + 6, -7)
    hdrDetails:SetPoint("RIGHT", hdrWhen, "LEFT", -6, 0)
    hdrDetails:SetJustifyH("LEFT")
    hdrDetails:SetWordWrap(false)
    hdrDetails:SetTextColor(1.0, 0.82, 0.0)
    hdrDetails:SetText("Details")
    drawer.hdrDetails = hdrDetails

    local headerDivider = drawer:CreateTexture(nil, "ARTWORK")
    headerDivider:SetHeight(1)
    headerDivider:SetPoint("TOPLEFT", drawer, "TOPLEFT", 6, -24)
    headerDivider:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -6, -24)
    headerDivider:SetColorTexture(0.32, 0.62, 0.48, 0.48)
    drawer.headerDivider = headerDivider

    local emptyLine = drawer:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyLine:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -30)
    emptyLine:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -10, -30)
    emptyLine:SetJustifyH("LEFT")
    emptyLine:SetTextColor(0.62, 0.65, 0.70)
    emptyLine:SetText("No encounter details recorded.")
    emptyLine:Hide()
    drawer.emptyLine = emptyLine

    drawer.eventRows = {}
    drawer:Hide()

    killStatsDrawerPool[index] = drawer
    return drawer
end

local function AcquireKillStatsEventRow(drawer, eventIndex)
    local subRow = drawer.eventRows[eventIndex]
    if subRow then
        return subRow
    end

    subRow = CreateFrame("Frame", nil, drawer)
    subRow:SetHeight(STATS_SUBROW_MIN_H)
    subRow:EnableMouse(true)

    local bg = subRow:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(subRow)
    bg:SetColorTexture(0.06, 0.07, 0.10, 0.40)
    subRow.bg = bg

    local hoverBg = subRow:CreateTexture(nil, "BACKGROUND", nil, 1)
    hoverBg:SetAllPoints(subRow)
    hoverBg:SetColorTexture(0.90, 0.74, 0.24, 0.10)
    hoverBg:Hide()
    subRow.hoverBg = hoverBg

    local resultText = subRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    resultText:SetPoint("TOPLEFT", subRow, "TOPLEFT", 2, -3)
    resultText:SetWidth(STATS_COL_RESULT_W)
    resultText:SetJustifyH("CENTER")
    resultText:SetWordWrap(false)
    subRow.resultText = resultText

    local scaleText = subRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    scaleText:SetPoint("TOPLEFT", subRow, "TOPLEFT", 2 + STATS_COL_RESULT_W + 4, -3)
    scaleText:SetWidth(STATS_COL_SCALE_W)
    scaleText:SetJustifyH("CENTER")
    scaleText:SetWordWrap(false)
    subRow.scaleText = scaleText

    local whenText = subRow:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    whenText:SetPoint("TOPRIGHT", subRow, "TOPRIGHT", -2, -3)
    whenText:SetWidth(STATS_COL_WHEN_W)
    whenText:SetJustifyH("RIGHT")
    whenText:SetWordWrap(false)
    whenText:SetTextColor(0.62, 0.65, 0.70)
    subRow.whenText = whenText

    local detailText = subRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailText:SetPoint("TOPLEFT", subRow, "TOPLEFT", 2 + STATS_COL_RESULT_W + 4 + STATS_COL_SCALE_W + 6, -3)
    detailText:SetJustifyH("LEFT")
    detailText:SetWordWrap(true)
    if detailText.SetNonSpaceWrap then
        detailText:SetNonSpaceWrap(false)
    end
    detailText:SetTextColor(0.88, 0.89, 0.90)
    subRow.detailText = detailText

    subRow:SetScript("OnEnter", function(self)
        self.hoverBg:Show()
        ShowEncounterSubRowTooltip(self)
    end)
    subRow:SetScript("OnLeave", function(self)
        self.hoverBg:Hide()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    drawer.eventRows[eventIndex] = subRow
    return subRow
end

local function PopulateKillStatsDrawer(drawer, entry, scrollChildWidth)
    local events = (entry and type(entry.events) == "table") and entry.events or {}
    local count = #events
    local drawerWidth = math.max(220, scrollChildWidth - 18)
    -- Sub-row width = drawerWidth - 8 (4px left/right inset inside drawer)
    -- Fixed columns inside sub-row: left(2) + Result(48) + gap(4) + Scale(64) + gap(6) + gap(6) + When(58) + right(2) = 190
    local subRowWidth = math.max(200, drawerWidth - 8)
    local detailWidth = math.max(60, subRowWidth - (2 + STATS_COL_RESULT_W + 4 + STATS_COL_SCALE_W + 6 + 6 + STATS_COL_WHEN_W + 2))

    local contentY = 27
    local usedRows = 0

    if count == 0 then
        drawer.emptyLine:Show()
        contentY = contentY + 20
    else
        drawer.emptyLine:Hide()
        for i = 1, count do
            usedRows = i
            local ev = events[i]
            local subRow = AcquireKillStatsEventRow(drawer, i)
            subRow.event = ev
            subRow.ownerEntry = entry

            if i % 2 == 0 then
                subRow.bg:SetColorTexture(0.09, 0.11, 0.14, 0.55)
            else
                subRow.bg:SetColorTexture(0.05, 0.06, 0.09, 0.35)
            end

            local isDeath = (ev.type == "DEATH")
            subRow.resultText:SetText(isDeath and "|cffff5555DEATH|r" or "|cff4ade80KILL|r")

            local scaleLabel, scaleColor = FormatScaleLabelSafe(ev.allyCount, ev.enemyCount)
            subRow.scaleText:SetText(scaleColor .. scaleLabel .. "|r")

            local relWhen = (ev.timestamp and NS.FormatRelativeTime) and NS.FormatRelativeTime(ev.timestamp) or ""
            subRow.whenText:SetText(relWhen)

            local detailStr = FormatEncounterDetails(ev, entry)
            local measuredH = MeasureLineHeight(subRow.detailText, detailStr, detailWidth, 13)
            local rowH = math.max(STATS_SUBROW_MIN_H, measuredH + 6)

            subRow:ClearAllPoints()
            subRow:SetPoint("TOPLEFT", drawer, "TOPLEFT", 4, -contentY)
            subRow:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -4, -contentY)
            subRow:SetHeight(rowH)
            subRow:Show()

            contentY = contentY + rowH + 2
        end
    end

    for i = usedRows + 1, #drawer.eventRows do
        drawer.eventRows[i].event = nil
        drawer.eventRows[i].ownerEntry = nil
        drawer.eventRows[i]:Hide()
    end

    local drawerHeight = contentY + 6
    drawer:SetHeight(drawerHeight)
    return drawerHeight
end

RefreshKillStatsView = function()
    if not mainFrame or not mainFrame.killStatsView then
        return
    end

    local sortMode = GetEffectiveKillStatsSortMode()
    UpdateKillStatsSortDropdownLabel()

    -- Update top-bar totals readout
    local totalWins, totalDeaths, totalPlayers = 0, 0, 0
    if NS.DB and NS.DB.GetKillStatsTotals then
        local w, d, p = NS.DB:GetKillStatsTotals()
        totalWins = tonumber(w) or 0
        totalDeaths = tonumber(d) or 0
        totalPlayers = tonumber(p) or 0
    end
    if mainFrame.statsTotalsText then
        mainFrame.statsTotalsText:SetText(string.format(
            "|cff4ade80%d %s|r |cff8a8d96·|r |cffff6666%d %s|r |cff9ea3ad(%d %s)|r",
            totalWins,
            (totalWins == 1) and "Kill" or "Kills",
            totalDeaths,
            (totalDeaths == 1) and "Death" or "Deaths",
            totalPlayers,
            (totalPlayers == 1) and "player" or "players"
        ))
    end

    local entries = {}
    if NS.DB and NS.DB.GetAllKillStatsEntries then
        local all = NS.DB:GetAllKillStatsEntries() or {}
        local queryLower = string.lower((statsSearchQuery or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        for i = 1, #all do
            if MatchesKillStatsSearch(all[i], queryLower) then
                entries[#entries + 1] = all[i]
            end
        end
    end

    SortKillStatsEntries(entries, sortMode)

    local scrollChild = mainFrame.killStatsScrollChild
    local scrollChildWidth = GetContentScrollWidth(mainFrame.killStatsScrollFrame)
    scrollChild:SetWidth(scrollChildWidth)

    if mainFrame.killStatsEmptyText then
        mainFrame.killStatsEmptyText:SetWidth(math.max(220, scrollChildWidth - 20))
    end

    local count = #entries
    local yOffset = 0
    local usedDrawers = 0

    for i = 1, count do
        local entry = entries[i]
        local row = AcquireKillStatsRow(scrollChild, i)
        row.entry = entry

        local isExpanded = entry.key and (expandedStatsKeys[entry.key] == true) or false

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -yOffset)
        row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -yOffset)

        local isEven = (i % 2 == 0)
        local borderR, borderG, borderB, borderA = 0.26, 0.38, 0.32, 0.55
        if isExpanded then
            borderR, borderG, borderB, borderA = 0.34, 0.68, 0.52, 0.82
        end
        if isEven then
            ApplyBackdrop(row, ROW_BACKDROP, 0.11, 0.12, 0.16, 0.88, borderR, borderG, borderB, borderA)
        else
            ApplyBackdrop(row, ROW_BACKDROP, 0.08, 0.09, 0.13, 0.88, borderR, borderG, borderB, borderA)
        end

        row.expandText:SetText(isExpanded and "[-]" or "[+]")
        if isExpanded then
            row.expandText:SetTextColor(1.0, 0.85, 0.25)
        else
            row.expandText:SetTextColor(0.86, 0.72, 0.26)
        end

        ApplyFactionIconOrFallback(row.factionIcon, row, entry.targetFaction, 29)
        local rightPad = UpdatePromotionControls(row, entry)

        row.timeText:ClearAllPoints()
        row.timeText:SetPoint("TOPRIGHT", row, "TOPRIGHT", rightPad, -9)
        row.nameText:ClearAllPoints()
        row.nameText:SetPoint("TOPLEFT", row, "TOPLEFT", 49, -7)
        row.nameText:SetPoint("RIGHT", row.timeText, "LEFT", -6, 0)
        row.metaText:ClearAllPoints()
        row.metaText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 29, 8)
        row.metaText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", rightPad, 8)

        local displayName = FormatPlayerDisplayName(entry.name, entry.targetClass, "|cff6ee7b7")
        row.nameText:SetText(displayName .. "  " .. FormatWLInline(entry.wins, entry.losses))

        local relTime = (entry.lastEventAt and NS.FormatRelativeTime) and NS.FormatRelativeTime(entry.lastEventAt) or ""
        row.timeText:SetText(relTime)

        local latestEv = (type(entry.events) == "table") and entry.events[1] or nil
        local lastZone = (latestEv and type(latestEv.zone) == "string" and latestEv.zone ~= "") and latestEv.zone or nil
        local metaParts = {}
        if type(entry.guildName) == "string" and entry.guildName ~= "" then
            metaParts[#metaParts + 1] = "<" .. entry.guildName .. ">"
        end
        if lastZone then
            metaParts[#metaParts + 1] = "Last encounter: " .. lastZone
        end
        if #metaParts > 0 then
            row.metaText:SetText(table.concat(metaParts, " |cff8a8d96·|r "))
        else
            row.metaText:SetText("|cff7d828cOpen world PvP|r")
        end

        row:Show()
        yOffset = yOffset + ROW_HEIGHT + ROW_SPACING

        if isExpanded then
            usedDrawers = usedDrawers + 1
            local drawer = AcquireKillStatsDrawer(scrollChild, usedDrawers)
            local drawerHeight = PopulateKillStatsDrawer(drawer, entry, scrollChildWidth)
            drawer:ClearAllPoints()
            drawer:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 14, -yOffset)
            drawer:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -yOffset)
            drawer:Show()
            yOffset = yOffset + drawerHeight + ROW_SPACING
        end
    end

    for i = count + 1, #killStatsRowPool do
        killStatsRowPool[i].entry = nil
        killStatsRowPool[i]:Hide()
    end

    for i = usedDrawers + 1, #killStatsDrawerPool do
        killStatsDrawerPool[i]:Hide()
    end

    scrollChild:SetHeight((yOffset > 0) and yOffset or 1)
    if mainFrame.killStatsScrollFrame.UpdateScrollChildRect then
        mainFrame.killStatsScrollFrame:UpdateScrollChildRect()
    end

    if count == 0 then
        if statsSearchQuery and statsSearchQuery:gsub("%s+", "") ~= "" then
            mainFrame.killStatsEmptyText:SetText("No matching Kill Stats records found.")
        else
            mainFrame.killStatsEmptyText:SetText("No open-world PvP kills or deaths recorded yet.\nDefeating or dying to enemy players in the open world logs them here.")
        end
        mainFrame.killStatsEmptyText:Show()
    else
        mainFrame.killStatsEmptyText:Hide()
    end
end

--------------------------------------------------------------------------------
-- Settings View Helpers, Checkboxes, Tooltips & Fluid Layout
--------------------------------------------------------------------------------

local function SetCheckboxEnabled(cb, enabled)
    if not cb then
        return
    end
    cb.isSubEnabled = enabled and true or false
    if cb.SetEnabled then
        cb:SetEnabled(cb.isSubEnabled)
    end
    if cb.SetAlpha then
        cb:SetAlpha(cb.isSubEnabled and 1.0 or 0.45)
    end
    if cb.label and cb.label.SetTextColor then
        if cb.isSubEnabled then
            cb.label:SetTextColor(0.92, 0.91, 0.88)
        else
            cb.label:SetTextColor(0.55, 0.55, 0.58)
        end
    end
end

local function CreateSectionBox(parent, titleText)
    local box = SafeCreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    ApplyBackdrop(box, SECTION_BACKDROP, 0.06, 0.07, 0.10, 0.88, 0.48, 0.41, 0.24, 0.70)

    local header = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -10)
    header:SetPoint("TOPRIGHT", box, "TOPRIGHT", -12, -10)
    header:SetJustifyH("LEFT")
    header:SetTextColor(1.0, 0.82, 0.0)
    header:SetText(titleText)
    box.header = header

    local divider = box:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -28)
    divider:SetPoint("TOPRIGHT", box, "TOPRIGHT", -10, -28)
    divider:SetColorTexture(0.65, 0.54, 0.24, 0.42)
    box.divider = divider

    return box
end

local function CreateSettingCheckbox(parent, opts)
    local settingKey = opts.key
    local labelText = opts.label
    local indent = opts.indent or 0
    local yOffset = opts.yOffset or -34
    local tooltipTitle = opts.tooltipTitle or labelText
    local tooltipBody = opts.tooltipBody or ""
    local onChange = opts.onChange

    local cb = SafeCreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", 10 + indent, yOffset)
    if cb.SetMotionScriptsWhileDisabled then
        cb:SetMotionScriptsWhileDisabled(true)
    end
    cb.settingKey = settingKey
    cb.indent = indent
    cb.tooltipTitle = tooltipTitle
    cb.tooltipBody = tooltipBody
    cb.isSubEnabled = true

    local label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", cb, "RIGHT", 6, 0)
    label:SetWidth(310)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetTextColor(0.92, 0.91, 0.88)
    label:SetText(labelText)
    cb.label = label

    if cb.SetHitRectInsets then
        cb:SetHitRectInsets(0, -300, 0, 0)
    end

    cb:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(self.tooltipTitle or "", 1.0, 0.82, 0.0)
        if self.tooltipBody and self.tooltipBody ~= "" then
            GameTooltip:AddLine(self.tooltipBody, 1.0, 1.0, 1.0, true)
        end
        GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    cb:SetScript("OnClick", function(self)
        CloseActiveDropdown()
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
        RefreshSettingsView()
    end)

    settingCheckboxes[settingKey] = cb
    return cb
end

local function CreateSoundChannelRow(parent, soundCaption, soundSettingKey, channelSettingKey, defaultSound, defaultChannel)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(40)

    local soundLabel = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    soundLabel:SetPoint("TOPLEFT", row, "TOPLEFT", 2, 0)
    soundLabel:SetJustifyH("LEFT")
    soundLabel:SetTextColor(0.76, 0.72, 0.58)
    soundLabel:SetText(soundCaption)
    row.soundLabel = soundLabel

    local channelLabel = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    channelLabel:SetJustifyH("LEFT")
    channelLabel:SetTextColor(0.76, 0.72, 0.58)
    channelLabel:SetText("Sound Channel")
    row.channelLabel = channelLabel

    local soundDropdown = CreateDropdownButton(row, {
        width = 200,
        height = 22,
        hasSpeaker = true,
        onPreview = function()
            local settings = GetSettingsSafe()
            local sName = (settings and settings[soundSettingKey]) or defaultSound
            local sChan = (settings and settings[channelSettingKey]) or defaultChannel
            PlaySoundPreview(sName, sChan)
        end,
        onOpen = function(triggerBtn)
            local settings = GetSettingsSafe()
            local currentSound = (settings and settings[soundSettingKey]) or defaultSound
            local currentChannel = (settings and settings[channelSettingKey]) or defaultChannel
            local rawSounds = GetSoundsList()
            local items = {}
            for i = 1, #rawSounds do
                local s = rawSounds[i]
                local labelStr = s.name or "Unknown"
                if s.source == "SharedMedia" then
                    labelStr = labelStr .. " |cff8a8d96(LSM)|r"
                end
                items[#items + 1] = {
                    value = s.name,
                    name = s.name,
                    label = labelStr,
                }
            end
            OpenDropdownMenu(triggerBtn, {
                items = items,
                selectedValue = currentSound,
                showPreview = true,
                maxVisible = 9,
                minWidth = 200,
                onPreview = function(opt)
                    local st = GetSettingsSafe()
                    local ch = (st and st[channelSettingKey]) or defaultChannel
                    PlaySoundPreview(opt.name, ch)
                end,
                onSelect = function(opt)
                    local st = GetSettingsSafe()
                    if st then
                        st[soundSettingKey] = opt.name
                    end
                    local ch = (st and st[channelSettingKey]) or currentChannel
                    triggerBtn:SetValueText(opt.name)
                    PlaySoundPreview(opt.name, ch)
                    if NS.FireCallback then
                        NS.FireCallback("SETTINGS_UPDATED")
                    end
                end,
            })
        end,
    })
    soundDropdown:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -14)
    row.soundDropdown = soundDropdown

    local channelDropdown = CreateDropdownButton(row, {
        width = 110,
        height = 22,
        hasSpeaker = false,
        onOpen = function(triggerBtn)
            local settings = GetSettingsSafe()
            local currentChannel = (settings and settings[channelSettingKey]) or defaultChannel
            local channels = GetChannelsList()
            local items = {}
            for i = 1, #channels do
                items[#items + 1] = {
                    value = channels[i],
                    name = channels[i],
                    label = channels[i],
                }
            end
            OpenDropdownMenu(triggerBtn, {
                items = items,
                selectedValue = currentChannel,
                showPreview = false,
                maxVisible = 6,
                minWidth = 104,
                alignRight = true,
                onSelect = function(opt)
                    local st = GetSettingsSafe()
                    if st then
                        st[channelSettingKey] = opt.value
                    end
                    triggerBtn:SetValueText(opt.value)
                    if NS.FireCallback then
                        NS.FireCallback("SETTINGS_UPDATED")
                    end
                end,
            })
        end,
    })
    channelDropdown:SetPoint("LEFT", soundDropdown, "RIGHT", 8, 0)
    channelLabel:SetPoint("TOPLEFT", channelDropdown, "TOPLEFT", 2, 14)
    row.channelDropdown = channelDropdown

    return row
end

local function LayoutSettingsView(scrollWidth)
    if not mainFrame or not mainFrame.settingsScrollChild then
        return
    end

    local child = mainFrame.settingsScrollChild
    local sectionWidth = math.max(200, scrollWidth - 4)
    child:SetWidth(scrollWidth)

    -- Update checkbox label widths and hit rects cleanly
    for _, cb in pairs(settingCheckboxes) do
        local labelWidth = math.max(120, sectionWidth - 46 - (cb.indent or 0))
        if cb.label then
            cb.label:SetWidth(labelWidth)
        end
        if cb.SetHitRectInsets then
            cb:SetHitRectInsets(0, -labelWidth, 0, 0)
        end
    end

    -- Section 1: Recent Sightings
    local sec1 = mainFrame.settingsSec1
    local noteWidth = math.max(160, sectionWidth - 24)
    local noteHeight = 32
    if mainFrame.openWorldNote then
        noteHeight = MeasureLineHeight(
            mainFrame.openWorldNote,
            mainFrame.openWorldNote:GetText() or "",
            noteWidth,
            13
        )
    end
    local sec1Height = 136 + noteHeight + 12
    sec1:ClearAllPoints()
    sec1:SetPoint("TOPLEFT", child, "TOPLEFT", 0, 0)
    sec1:SetWidth(sectionWidth)
    sec1:SetHeight(sec1Height)

    -- Section 2: Alerts (checkboxes on top, divider, sound settings at bottom)
    local sec2 = mainFrame.settingsSec2
    local pairRowWidth = math.max(180, sectionWidth - 46)
    local gap = 8
    local soundW = math.max(110, math.floor((pairRowWidth - gap) * 0.65))
    local channelW = math.max(76, pairRowWidth - gap - soundW)

    local function LayoutSoundPair(pairRow)
        if not pairRow then
            return
        end
        pairRow:SetWidth(pairRowWidth)
        pairRow.soundDropdown:SetWidth(soundW)
        pairRow.channelDropdown:SetWidth(channelW)
    end

    LayoutSoundPair(mainFrame.kosSoundRow)
    LayoutSoundPair(mainFrame.watchSoundRow)

    local sec2Height = 310
    local sec2Top = sec1Height + 8
    sec2:ClearAllPoints()
    sec2:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -sec2Top)
    sec2:SetWidth(sectionWidth)
    sec2:SetHeight(sec2Height)

    -- Section 3: Group Alerts, Chat & Interface
    local sec3 = mainFrame.settingsSec3
    local sec3Height = 116
    local sec3Top = sec2Top + sec2Height + 8
    sec3:ClearAllPoints()
    sec3:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -sec3Top)
    sec3:SetWidth(sectionWidth)
    sec3:SetHeight(sec3Height)

    local totalHeight = sec3Top + sec3Height + 8
    child:SetHeight(totalHeight)
    if mainFrame.settingsScrollFrame and mainFrame.settingsScrollFrame.UpdateScrollChildRect then
        mainFrame.settingsScrollFrame:UpdateScrollChildRect()
    end
end

RefreshSettingsView = function()
    local settings = GetSettingsSafe()
    if not settings then
        return
    end

    for key, cb in pairs(settingCheckboxes) do
        cb:SetChecked(settings[key] == true)
    end

    -- Sub-option enable/disable state
    local sightingsWatchOn = (settings.showWatchedInSightings == true)
    SetCheckboxEnabled(settingCheckboxes.showSameFactionWatchInSightings, sightingsWatchOn)

    local watchAlertOrSoundOn = (settings.watchAlertEnabled == true) or (settings.watchAlertSound == true)
    SetCheckboxEnabled(settingCheckboxes.watchAlertSameFaction, watchAlertOrSoundOn)

    -- Sound & Channel dropdown displays
    if mainFrame then
        if mainFrame.kosSoundDropdown then
            mainFrame.kosSoundDropdown:SetValueText(settings.kosSoundName or "Raid Warning")
        end
        if mainFrame.kosChannelDropdown then
            mainFrame.kosChannelDropdown:SetValueText(settings.kosSoundChannel or "Master")
        end
        if mainFrame.watchSoundDropdown then
            mainFrame.watchSoundDropdown:SetValueText(settings.watchSoundName or "Map Ping")
        end
        if mainFrame.watchChannelDropdown then
            mainFrame.watchChannelDropdown:SetValueText(settings.watchSoundChannel or "Master")
        end
        if mainFrame.kosSoundRow and mainFrame.kosSoundRow.SetAlpha then
            mainFrame.kosSoundRow:SetAlpha((settings.kosAlertSound == true) and 1.0 or 0.65)
        end
        if mainFrame.watchSoundRow and mainFrame.watchSoundRow.SetAlpha then
            mainFrame.watchSoundRow:SetAlpha((settings.watchAlertSound == true) and 1.0 or 0.65)
        end
    end

    UpdateSyncDisplays()
end

--------------------------------------------------------------------------------
-- Commands View Fluid Layout
--------------------------------------------------------------------------------

local function LayoutCommandsView(scrollWidth)
    if not mainFrame or not mainFrame.commandsScrollChild or not mainFrame.commandRows then
        return
    end

    local child = mainFrame.commandsScrollChild
    child:SetWidth(scrollWidth)

    local y = 32
    local cmdColW = 160
    local descWidth = math.max(120, scrollWidth - cmdColW - 26)

    for i = 1, #mainFrame.commandRows do
        local pair = mainFrame.commandRows[i]
        pair.cmdText:ClearAllPoints()
        pair.cmdText:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)
        pair.cmdText:SetWidth(cmdColW)

        pair.descText:ClearAllPoints()
        pair.descText:SetPoint("TOPLEFT", child, "TOPLEFT", 10 + cmdColW + 6, -y)
        local descH = MeasureLineHeight(pair.descText, pair.descText:GetText() or "", descWidth, 14)

        y = y + math.max(20, descH + 6)
    end

    local bodyWidth = math.max(160, scrollWidth - 24)

    y = y + 6
    mainFrame.cmdDivider:ClearAllPoints()
    mainFrame.cmdDivider:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)
    mainFrame.cmdDivider:SetPoint("TOPRIGHT", child, "TOPRIGHT", -10, -y)

    y = y + 12
    mainFrame.cmdCooldownHeader:ClearAllPoints()
    mainFrame.cmdCooldownHeader:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)

    y = y + 20
    mainFrame.cmdCooldownBody:ClearAllPoints()
    mainFrame.cmdCooldownBody:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)
    local cooldownH = MeasureLineHeight(mainFrame.cmdCooldownBody, mainFrame.cmdCooldownBody:GetText() or "", bodyWidth, 14)

    y = y + cooldownH + 14
    mainFrame.cmdPermHeader:ClearAllPoints()
    mainFrame.cmdPermHeader:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)

    y = y + 20
    mainFrame.cmdPermBody:ClearAllPoints()
    mainFrame.cmdPermBody:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -y)
    local permH = MeasureLineHeight(mainFrame.cmdPermBody, mainFrame.cmdPermBody:GetText() or "", bodyWidth, 14)

    local totalHeight = y + permH + 14
    child:SetHeight(totalHeight)
    if mainFrame.commandsScrollFrame and mainFrame.commandsScrollFrame.UpdateScrollChildRect then
        mainFrame.commandsScrollFrame:UpdateScrollChildRect()
    end
end

--------------------------------------------------------------------------------
-- Fluid Layout Coordinator (Resize Safe)
--------------------------------------------------------------------------------

UpdateFluidLayout = function()
    if not mainFrame or isUpdatingLayout then
        return
    end
    isUpdatingLayout = true

    local ok, err = pcall(function()
        if mainFrame.scrollFrame and mainFrame.scrollChild then
            local listW = GetContentScrollWidth(mainFrame.scrollFrame)
            mainFrame.scrollChild:SetWidth(listW)
            if mainFrame.emptyText then
                mainFrame.emptyText:SetWidth(math.max(220, listW - 20))
            end
            if activeTab == "kos" or activeTab == "watch" then
                RefreshListView()
            end
        end

        if mainFrame.recentScrollFrame and mainFrame.recentScrollChild then
            local recentW = GetContentScrollWidth(mainFrame.recentScrollFrame)
            mainFrame.recentScrollChild:SetWidth(recentW)
            if mainFrame.recentEmptyText then
                mainFrame.recentEmptyText:SetWidth(math.max(220, recentW - 20))
            end
            if activeTab == "recent" then
                RefreshRecentView()
            end
        end

        if mainFrame.killStatsScrollFrame and mainFrame.killStatsScrollChild then
            local statsW = GetContentScrollWidth(mainFrame.killStatsScrollFrame)
            mainFrame.killStatsScrollChild:SetWidth(statsW)
            if mainFrame.killStatsEmptyText then
                mainFrame.killStatsEmptyText:SetWidth(math.max(220, statsW - 20))
            end
            if activeTab == "stats" then
                RefreshKillStatsView()
            end
        end

        if mainFrame.settingsScrollFrame and mainFrame.settingsScrollChild then
            local settingsW = GetContentScrollWidth(mainFrame.settingsScrollFrame)
            LayoutSettingsView(settingsW)
        end

        if mainFrame.commandsScrollFrame and mainFrame.commandsScrollChild then
            local commandsW = GetContentScrollWidth(mainFrame.commandsScrollFrame)
            LayoutCommandsView(commandsW)
        end
    end)

    isUpdatingLayout = false
    if not ok and NS.Print then
        NS.Print("Layout error: " .. tostring(err))
    end
end

--------------------------------------------------------------------------------
-- Tab Switching & View Builders
--------------------------------------------------------------------------------

local function SwitchTab(tabKey)
    CloseActiveDropdown()
    activeTab = tabKey or "kos"
    if not mainFrame then
        return
    end

    local isListTab = (activeTab == "kos" or activeTab == "watch")
    mainFrame.listView:SetShown(isListTab)
    if mainFrame.recentView then
        mainFrame.recentView:SetShown(activeTab == "recent")
    end
    if mainFrame.killStatsView then
        mainFrame.killStatsView:SetShown(activeTab == "stats")
    end
    mainFrame.settingsView:SetShown(activeTab == "settings")
    mainFrame.commandsView:SetShown(activeTab == "commands")

    if isListTab and mainFrame.listHeaderLabel then
        if activeTab == "kos" then
            mainFrame.listHeaderLabel:SetText("|cffff4d4dKill on Sight|r")
        else
            mainFrame.listHeaderLabel:SetText("|cffe6b800Watch List|r")
        end
        UpdateSortDropdownLabel()
    end

    UpdateFluidLayout()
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

    local badge = nil
    if badgeColor then
        badge = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        badge:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
        badge:SetJustifyH("RIGHT")
        badge:SetTextColor(badgeColor[1], badgeColor[2], badgeColor[3])
        badge:SetText("0")
        btn.badge = badge
    end

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", btn, "LEFT", 10, 0)
    if badge then
        label:SetPoint("RIGHT", badge, "LEFT", -4, 0)
    else
        label:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
    end
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(labelText)
    btn.label = label

    btn:SetScript("OnClick", function()
        SwitchTab(tabKey)
    end)

    navButtons[tabKey] = btn
    return btn
end

local function BuildListView(contentArea)
    local listView = CreateFrame("Frame", nil, contentArea)
    listView:SetAllPoints(contentArea)

    local headerLabel = listView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerLabel:SetPoint("TOPLEFT", listView, "TOPLEFT", 2, -3)
    headerLabel:SetText("|cffff4d4dKill on Sight|r")
    mainFrame.listHeaderLabel = headerLabel

    -- Compact Classic Sort dropdown on top-right of list header bar
    local sortDropdown = CreateDropdownButton(listView, {
        width = 132,
        height = 20,
        hasSpeaker = false,
        onOpen = function(triggerBtn)
            local isKosTab = (activeTab == "kos")
            local currentMode = GetEffectiveSortMode(isKosTab)
            local items = {
                { value = "newest", label = "Newest" },
                { value = "name", label = "Name A-Z" },
            }
            if isKosTab then
                items[#items + 1] = { value = "kills", label = "Most Kills" }
            end
            OpenDropdownMenu(triggerBtn, {
                items = items,
                selectedValue = currentMode,
                showPreview = false,
                maxVisible = 5,
                minWidth = 132,
                alignRight = true,
                onSelect = function(opt)
                    local settings = GetSettingsSafe()
                    if settings then
                        settings.listSortMode = opt.value
                    end
                    UpdateSortDropdownLabel()
                    RefreshListView()
                end,
            })
        end,
    })
    sortDropdown:SetPoint("TOPRIGHT", listView, "TOPRIGHT", 0, 0)
    sortDropdown:SetValueText("Sort: Newest")
    mainFrame.sortDropdown = sortDropdown

    -- Search box container
    local searchBg = SafeCreateFrame("Frame", nil, listView, BACKDROP_TEMPLATE)
    searchBg:SetPoint("TOPLEFT", listView, "TOPLEFT", 0, -26)
    searchBg:SetPoint("TOPRIGHT", listView, "TOPRIGHT", -88, -26)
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
        CloseActiveDropdown()
        searchBox:SetFocus()
    end)
    mainFrame.searchBox = searchBox

    -- + Add button
    local addBtn = SafeCreateFrame("Button", nil, listView, "UIPanelButtonTemplate")
    addBtn:SetSize(80, 24)
    addBtn:SetPoint("TOPRIGHT", listView, "TOPRIGHT", 0, -26)
    if addBtn.SetText then
        addBtn:SetText("+ Add")
    end
    addBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        local listType = (activeTab == "watch") and NS.LIST_WATCH or NS.LIST_KOS
        local prefillName, prefillClass, prefillFaction = GetValidTargetPrefill(listType)
        if NS.Popup and NS.Popup.OpenAdd then
            NS.Popup:OpenAdd(listType, prefillName, prefillClass, prefillFaction)
        end
    end)
    mainFrame.addBtn = addBtn

    -- Inset list container
    local listContainer = SafeCreateFrame("Frame", nil, listView, BACKDROP_TEMPLATE)
    listContainer:SetPoint("TOPLEFT", listView, "TOPLEFT", 0, -56)
    listContainer:SetPoint("BOTTOMRIGHT", listView, "BOTTOMRIGHT", 0, 0)
    ApplyBackdrop(listContainer, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local scrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSListScrollFrame", listContainer, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listContainer, "BOTTOMRIGHT", -26, 6)
    if scrollFrame.HookScript then
        pcall(scrollFrame.HookScript, scrollFrame, "OnVerticalScroll", function()
            CloseActiveDropdown()
        end)
    end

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

local function BuildRecentView(contentArea)
    local recentView = CreateFrame("Frame", nil, contentArea)
    recentView:SetAllPoints(contentArea)
    recentView:Hide()

    local headerLabel = recentView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerLabel:SetPoint("TOPLEFT", recentView, "TOPLEFT", 2, -3)
    headerLabel:SetText("|cff93c5fdRecently Seen|r")
    mainFrame.recentHeaderLabel = headerLabel

    local clearAllBtn = SafeCreateFrame("Button", nil, recentView, "UIPanelButtonTemplate")
    clearAllBtn:SetSize(48, 20)
    clearAllBtn:SetPoint("TOPRIGHT", recentView, "TOPRIGHT", 0, 0)
    if clearAllBtn.SetText then
        clearAllBtn:SetText("Clear")
    end
    clearAllBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        if StaticPopup_Show then
            StaticPopup_Show("GUILDKOS_CONFIRM_CLEAR_RECENT")
        elseif NS.DB and NS.DB.ClearRecentlySeen then
            NS.DB:ClearRecentlySeen()
        end
    end)
    mainFrame.recentClearBtn = clearAllBtn

    local sortDropdown = CreateDropdownButton(recentView, {
        width = 126,
        height = 20,
        hasSpeaker = false,
        onOpen = function(triggerBtn)
            local currentMode = GetEffectiveRecentSortMode()
            local items = {
                { value = "recent", label = "Last Seen" },
                { value = "name", label = "Name A-Z" },
                { value = "wins", label = "Most Kills" },
                { value = "losses", label = "Most Deaths" },
            }
            OpenDropdownMenu(triggerBtn, {
                items = items,
                selectedValue = currentMode,
                showPreview = false,
                maxVisible = 6,
                minWidth = 126,
                alignRight = true,
                onSelect = function(opt)
                    local settings = GetSettingsSafe()
                    if settings then
                        settings.recentSortMode = opt.value
                    end
                    UpdateRecentSortDropdownLabel()
                    RefreshRecentView()
                end,
            })
        end,
    })
    sortDropdown:SetPoint("RIGHT", clearAllBtn, "LEFT", -6, 0)
    sortDropdown:SetValueText("Sort: Last Seen")
    mainFrame.recentSortDropdown = sortDropdown

    local subtitleLabel = recentView:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    subtitleLabel:SetPoint("LEFT", headerLabel, "RIGHT", 6, 0)
    subtitleLabel:SetPoint("RIGHT", sortDropdown, "LEFT", -6, 0)
    subtitleLabel:SetJustifyH("LEFT")
    subtitleLabel:SetWordWrap(false)
    subtitleLabel:SetTextColor(0.58, 0.62, 0.68)
    subtitleLabel:SetText("(Last 50 enemies · Open world)")
    mainFrame.recentSubtitleLabel = subtitleLabel

    -- Search box container
    local searchBg = SafeCreateFrame("Frame", nil, recentView, BACKDROP_TEMPLATE)
    searchBg:SetPoint("TOPLEFT", recentView, "TOPLEFT", 0, -26)
    searchBg:SetPoint("TOPRIGHT", recentView, "TOPRIGHT", 0, -26)
    searchBg:SetHeight(24)
    ApplyBackdrop(searchBg, INSET_BACKDROP, 0.03, 0.04, 0.06, 0.95, 0.36, 0.48, 0.64, 0.85)

    local searchBox = CreateFrame("EditBox", nil, searchBg)
    searchBox:SetPoint("TOPLEFT", searchBg, "TOPLEFT", 8, -3)
    searchBox:SetPoint("BOTTOMRIGHT", searchBg, "BOTTOMRIGHT", -22, 3)
    ApplyEditBoxFont(searchBox)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(64)
    searchBox:SetTextColor(1, 1, 1)

    local searchPlaceholder = searchBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    searchPlaceholder:SetPoint("LEFT", searchBg, "LEFT", 9, 0)
    searchPlaceholder:SetText("Search player, guild, or zone...")

    local clearSearchBtn = CreateFrame("Button", nil, searchBg)
    clearSearchBtn:SetSize(16, 16)
    clearSearchBtn:SetPoint("RIGHT", searchBg, "RIGHT", -4, 0)
    local clearLabel = clearSearchBtn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    clearLabel:SetAllPoints(clearSearchBtn)
    clearLabel:SetText("x")
    clearSearchBtn:Hide()
    clearSearchBtn:SetScript("OnClick", function()
        searchBox:SetText("")
        searchBox:ClearFocus()
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        recentSearchQuery = self:GetText() or ""
        local isEmpty = (recentSearchQuery == "")
        searchPlaceholder:SetShown(isEmpty)
        clearSearchBtn:SetShown(not isEmpty)
        RefreshRecentView()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    searchBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    searchBg:EnableMouse(true)
    searchBg:SetScript("OnMouseDown", function()
        CloseActiveDropdown()
        searchBox:SetFocus()
    end)
    mainFrame.recentSearchBox = searchBox

    -- Inset list container
    local listContainer = SafeCreateFrame("Frame", nil, recentView, BACKDROP_TEMPLATE)
    listContainer:SetPoint("TOPLEFT", recentView, "TOPLEFT", 0, -56)
    listContainer:SetPoint("BOTTOMRIGHT", recentView, "BOTTOMRIGHT", 0, 0)
    ApplyBackdrop(listContainer, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.36, 0.48, 0.64, 0.85)

    local scrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSRecentScrollFrame", listContainer, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listContainer, "BOTTOMRIGHT", -26, 6)
    if scrollFrame.HookScript then
        pcall(scrollFrame.HookScript, scrollFrame, "OnVerticalScroll", function()
            CloseActiveDropdown()
        end)
    end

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

    mainFrame.recentView = recentView
    mainFrame.recentScrollFrame = scrollFrame
    mainFrame.recentScrollChild = scrollChild
    mainFrame.recentEmptyText = emptyText
    mainFrame.recentRowPool = recentRowPool
end

local function BuildKillStatsView(contentArea)
    local killStatsView = CreateFrame("Frame", nil, contentArea)
    killStatsView:SetAllPoints(contentArea)
    killStatsView:Hide()

    local headerLabel = killStatsView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerLabel:SetPoint("TOPLEFT", killStatsView, "TOPLEFT", 2, -3)
    headerLabel:SetText("|cff6ee7b7Kill Stats|r")
    mainFrame.statsHeaderLabel = headerLabel

    local clearAllBtn = SafeCreateFrame("Button", nil, killStatsView, "UIPanelButtonTemplate")
    clearAllBtn:SetSize(48, 20)
    clearAllBtn:SetPoint("TOPRIGHT", killStatsView, "TOPRIGHT", 0, 0)
    if clearAllBtn.SetText then
        clearAllBtn:SetText("Clear")
    end
    clearAllBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        if StaticPopup_Show then
            StaticPopup_Show("GUILDKOS_CONFIRM_CLEAR_STATS")
        elseif NS.DB and NS.DB.ClearKillStats then
            expandedStatsKeys = {}
            NS.DB:ClearKillStats()
        end
    end)
    mainFrame.statsClearBtn = clearAllBtn

    local sortDropdown = CreateDropdownButton(killStatsView, {
        width = 134,
        height = 20,
        hasSpeaker = false,
        onOpen = function(triggerBtn)
            local currentMode = GetEffectiveKillStatsSortMode()
            local items = {
                { value = "recent", label = "Last Encounter" },
                { value = "wins", label = "Most Kills" },
                { value = "losses", label = "Most Deaths" },
                { value = "name", label = "Name A-Z" },
            }
            OpenDropdownMenu(triggerBtn, {
                items = items,
                selectedValue = currentMode,
                showPreview = false,
                maxVisible = 6,
                minWidth = 134,
                alignRight = true,
                onSelect = function(opt)
                    local settings = GetSettingsSafe()
                    if settings then
                        settings.killStatsSortMode = opt.value
                    end
                    UpdateKillStatsSortDropdownLabel()
                    RefreshKillStatsView()
                end,
            })
        end,
    })
    sortDropdown:SetPoint("RIGHT", clearAllBtn, "LEFT", -6, 0)
    sortDropdown:SetValueText("Sort: Last Encounter")
    mainFrame.statsSortDropdown = sortDropdown

    local totalsText = killStatsView:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    totalsText:SetPoint("LEFT", headerLabel, "RIGHT", 8, 0)
    totalsText:SetPoint("RIGHT", sortDropdown, "LEFT", -6, 0)
    totalsText:SetJustifyH("LEFT")
    totalsText:SetWordWrap(false)
    totalsText:SetText("|cff4ade800 Kills|r |cff8a8d96·|r |cffff66660 Deaths|r |cff9ea3ad(0 players)|r")
    mainFrame.statsTotalsText = totalsText

    -- Search box container
    local searchBg = SafeCreateFrame("Frame", nil, killStatsView, BACKDROP_TEMPLATE)
    searchBg:SetPoint("TOPLEFT", killStatsView, "TOPLEFT", 0, -26)
    searchBg:SetPoint("TOPRIGHT", killStatsView, "TOPRIGHT", 0, -26)
    searchBg:SetHeight(24)
    ApplyBackdrop(searchBg, INSET_BACKDROP, 0.03, 0.04, 0.06, 0.95, 0.28, 0.56, 0.44, 0.85)

    local searchBox = CreateFrame("EditBox", nil, searchBg)
    searchBox:SetPoint("TOPLEFT", searchBg, "TOPLEFT", 8, -3)
    searchBox:SetPoint("BOTTOMRIGHT", searchBg, "BOTTOMRIGHT", -22, 3)
    ApplyEditBoxFont(searchBox)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(64)
    searchBox:SetTextColor(1, 1, 1)

    local searchPlaceholder = searchBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    searchPlaceholder:SetPoint("LEFT", searchBg, "LEFT", 9, 0)
    searchPlaceholder:SetText("Search player, guild, or zone...")

    local clearSearchBtn = CreateFrame("Button", nil, searchBg)
    clearSearchBtn:SetSize(16, 16)
    clearSearchBtn:SetPoint("RIGHT", searchBg, "RIGHT", -4, 0)
    local clearLabel = clearSearchBtn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    clearLabel:SetAllPoints(clearSearchBtn)
    clearLabel:SetText("x")
    clearSearchBtn:Hide()
    clearSearchBtn:SetScript("OnClick", function()
        searchBox:SetText("")
        searchBox:ClearFocus()
    end)

    searchBox:SetScript("OnTextChanged", function(self)
        statsSearchQuery = self:GetText() or ""
        local isEmpty = (statsSearchQuery == "")
        searchPlaceholder:SetShown(isEmpty)
        clearSearchBtn:SetShown(not isEmpty)
        RefreshKillStatsView()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    searchBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    searchBg:EnableMouse(true)
    searchBg:SetScript("OnMouseDown", function()
        CloseActiveDropdown()
        searchBox:SetFocus()
    end)
    mainFrame.statsSearchBox = searchBox

    -- Inset list container
    local listContainer = SafeCreateFrame("Frame", nil, killStatsView, BACKDROP_TEMPLATE)
    listContainer:SetPoint("TOPLEFT", killStatsView, "TOPLEFT", 0, -56)
    listContainer:SetPoint("BOTTOMRIGHT", killStatsView, "BOTTOMRIGHT", 0, 0)
    ApplyBackdrop(listContainer, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.28, 0.56, 0.44, 0.85)

    local scrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSKillStatsScrollFrame", listContainer, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listContainer, "BOTTOMRIGHT", -26, 6)
    if scrollFrame.HookScript then
        pcall(scrollFrame.HookScript, scrollFrame, "OnVerticalScroll", function()
            CloseActiveDropdown()
        end)
    end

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

    mainFrame.killStatsView = killStatsView
    mainFrame.killStatsScrollFrame = scrollFrame
    mainFrame.killStatsScrollChild = scrollChild
    mainFrame.killStatsEmptyText = emptyText
    mainFrame.killStatsRowPool = killStatsRowPool
    mainFrame.killStatsDrawerPool = killStatsDrawerPool
end

local function BuildSettingsView(contentArea)
    local settingsView = CreateFrame("Frame", nil, contentArea)
    settingsView:SetAllPoints(contentArea)
    settingsView:Hide()

    -- Upper scrollable settings container (above sticky action bar)
    local panelBg = SafeCreateFrame("Frame", nil, settingsView, BACKDROP_TEMPLATE)
    panelBg:SetPoint("TOPLEFT", settingsView, "TOPLEFT", 0, 0)
    panelBg:SetPoint("BOTTOMRIGHT", settingsView, "BOTTOMRIGHT", 0, STICKY_BAR_HEIGHT + 6)
    ApplyBackdrop(panelBg, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local settingsScrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSSettingsScrollFrame", panelBg, "UIPanelScrollFrameTemplate")
    settingsScrollFrame:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 6, -6)
    settingsScrollFrame:SetPoint("BOTTOMRIGHT", panelBg, "BOTTOMRIGHT", -26, 6)
    if settingsScrollFrame.HookScript then
        pcall(settingsScrollFrame.HookScript, settingsScrollFrame, "OnVerticalScroll", function()
            CloseActiveDropdown()
        end)
    end

    local settingsScrollChild = CreateFrame("Frame", nil, settingsScrollFrame)
    settingsScrollChild:SetSize(376, 600)
    if settingsScrollFrame.SetScrollChild then
        settingsScrollFrame:SetScrollChild(settingsScrollChild)
    end

    ----------------------------------------------------------------------------
    -- Section 1: Recent Sightings
    ----------------------------------------------------------------------------
    local sec1 = CreateSectionBox(settingsScrollChild, "Recent Sightings")

    CreateSettingCheckbox(sec1, {
        key = "showRecentSightings",
        label = "Show Recent Sightings window",
        yOffset = -34,
        tooltipBody = "Default OFF – Shows a floating click-to-target list of nearby KoS players (auto-clears after 30s). Automatically pauses and hides in dungeons, battlegrounds, arenas, and raids.",
        onChange = function()
            if NS.Sightings and NS.Sightings.UpdateVisibility then
                NS.Sightings:UpdateVisibility()
            end
        end,
    })

    CreateSettingCheckbox(sec1, {
        key = "showWatchedInSightings",
        label = "Include Watch List in Recent Sightings",
        yOffset = -58,
        tooltipBody = "Default OFF – Also populates Recent Sightings with detected enemy-faction players on your Watch List (highlighted in amber).",
        onChange = function()
            if NS.Sightings then
                if NS.Sightings.UpdateVisibility then
                    NS.Sightings:UpdateVisibility()
                end
                if NS.Sightings.Refresh then
                    NS.Sightings:Refresh()
                end
            end
        end,
    })

    CreateSettingCheckbox(sec1, {
        key = "showSameFactionWatchInSightings",
        label = "Include same faction",
        indent = 22,
        yOffset = -82,
        tooltipBody = "Default OFF – When Watch List sightings are enabled, also show same-faction Watch List players in Recent Sightings.",
        onChange = function()
            if NS.Sightings and NS.Sightings.Refresh then
                NS.Sightings:Refresh()
            end
        end,
    })

    CreateSettingCheckbox(sec1, {
        key = "autoHideSightingsEmpty",
        label = "Auto-hide Recent Sightings when nobody is nearby",
        yOffset = -106,
        tooltipBody = "Default OFF – Automatically hides the Recent Sightings window when empty and shows it when someone is spotted. Note: because click-to-target rows are protected during combat, showing/hiding defers until combat ends.",
        onChange = function()
            if NS.Sightings and NS.Sightings.UpdateVisibility then
                NS.Sightings:UpdateVisibility()
            end
        end,
    })

    local openWorldNote = sec1:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    openWorldNote:SetPoint("TOPLEFT", sec1, "TOPLEFT", 12, -134)
    openWorldNote:SetPoint("TOPRIGHT", sec1, "TOPRIGHT", -12, -134)
    openWorldNote:SetJustifyH("LEFT")
    openWorldNote:SetWordWrap(true)
    openWorldNote:SetTextColor(0.82, 0.75, 0.56)
    openWorldNote:SetText("Open-world only: live detection, alerts, tooltips, Recent Sightings, and kill tracking pause and hide automatically in dungeons, battlegrounds, arenas, and raids.")

    ----------------------------------------------------------------------------
    -- Section 2: Alerts (Checkboxes on top, divider, Sound Settings at bottom)
    ----------------------------------------------------------------------------
    local sec2 = CreateSectionBox(settingsScrollChild, "Alerts")

    CreateSettingCheckbox(sec2, {
        key = "kosAlertEnabled",
        label = "Enable KoS detection alerts",
        yOffset = -34,
        tooltipBody = "Default ON – Alerts you when a KoS player is nearby (max once per 5 minutes per player, once per minute overall).",
    })

    CreateSettingCheckbox(sec2, {
        key = "muteKosInSanctuary",
        label = "Mute KoS alerts in sanctuary / neutral cities",
        yOffset = -58,
        tooltipBody = "Default OFF – Suppresses KoS detection alerts in Gadgetzan, Booty Bay, and other neutral/sanctuary hubs.",
    })

    CreateSettingCheckbox(sec2, {
        key = "watchAlertEnabled",
        label = "Enable Watch List detection alerts",
        yOffset = -82,
        tooltipBody = "Default OFF – Alerts you with an amber banner when a Watch List player is nearby (max once per 5 minutes per player, once per minute overall).",
    })

    CreateSettingCheckbox(sec2, {
        key = "watchAlertSameFaction",
        label = "Include same faction",
        indent = 22,
        yOffset = -106,
        tooltipBody = "Default OFF – When Watch List detection alerts or sound are enabled, also trigger for same-faction Watch List players.",
    })

    CreateSettingCheckbox(sec2, {
        key = "muteWatchInSanctuary",
        label = "Mute Watch List alerts in sanctuary / neutral cities",
        yOffset = -130,
        tooltipBody = "Default OFF – Suppresses Watch List detection alerts in Gadgetzan, Booty Bay, and other neutral/sanctuary hubs.",
    })

    local soundDivider = sec2:CreateTexture(nil, "ARTWORK")
    soundDivider:SetHeight(1)
    soundDivider:SetPoint("TOPLEFT", sec2, "TOPLEFT", 12, -160)
    soundDivider:SetPoint("TOPRIGHT", sec2, "TOPRIGHT", -12, -160)
    soundDivider:SetColorTexture(0.65, 0.54, 0.24, 0.42)

    CreateSettingCheckbox(sec2, {
        key = "kosAlertSound",
        label = "Play KoS detection alert sound",
        yOffset = -168,
        tooltipBody = "Default ON – Plays the selected sound effect on its chosen channel whenever a KoS alert triggers.",
    })

    local kosSoundRow = CreateSoundChannelRow(
        sec2,
        "KoS Alert Sound",
        "kosSoundName",
        "kosSoundChannel",
        "Raid Warning",
        "Master"
    )
    kosSoundRow:SetPoint("TOPLEFT", sec2, "TOPLEFT", 34, -193)

    CreateSettingCheckbox(sec2, {
        key = "watchAlertSound",
        label = "Play Watched detection alert sound",
        yOffset = -238,
        tooltipBody = "Default OFF – Plays the selected sound effect on its chosen channel when a Watch List player is detected.",
    })

    local watchSoundRow = CreateSoundChannelRow(
        sec2,
        "Watched Alert Sound",
        "watchSoundName",
        "watchSoundChannel",
        "Map Ping",
        "Master"
    )
    watchSoundRow:SetPoint("TOPLEFT", sec2, "TOPLEFT", 34, -263)

    ----------------------------------------------------------------------------
    -- Section 3: Group Alerts, Chat & Interface
    ----------------------------------------------------------------------------
    local sec3 = CreateSectionBox(settingsScrollChild, "Group Alerts, Chat & Interface")

    CreateSettingCheckbox(sec3, {
        key = "notifyGroupWatch",
        label = "Notify if a Party/Raid member is on the watch list",
        yOffset = -34,
        tooltipBody = "Default ON – Works everywhere (open world, battlegrounds, instances). Prints a quiet chat notice when a party or raid member is on your guild Watch List.",
    })

    CreateSettingCheckbox(sec3, {
        key = "showKillAnnouncements",
        label = "Show Guild KoS Kills in chat window",
        yOffset = -58,
        tooltipBody = "Default ON – When a guild member kills a KoS player in the open world, displays a grouped kill message in your chat box.",
    })

    CreateSettingCheckbox(sec3, {
        key = "showMinimapButton",
        label = "Show Minimap button",
        yOffset = -82,
        tooltipBody = "Default ON – Displays the draggable GuildKoS button around your minimap. You can always open the window with /gkos.",
        onChange = function()
            if NS.Minimap and NS.Minimap.UpdateVisibility then
                NS.Minimap:UpdateVisibility()
            end
        end,
    })

    ----------------------------------------------------------------------------
    -- Sticky Bottom Action Bar (outside scroll area)
    ----------------------------------------------------------------------------
    local stickyBar = SafeCreateFrame("Frame", nil, settingsView, BACKDROP_TEMPLATE)
    stickyBar:SetPoint("BOTTOMLEFT", settingsView, "BOTTOMLEFT", 0, 0)
    stickyBar:SetPoint("BOTTOMRIGHT", settingsView, "BOTTOMRIGHT", 0, 0)
    stickyBar:SetHeight(STICKY_BAR_HEIGHT)
    ApplyBackdrop(stickyBar, INSET_BACKDROP, 0.05, 0.06, 0.09, 0.96, 0.55, 0.46, 0.24, 0.90)

    local testKosAlertBtn = SafeCreateFrame("Button", nil, stickyBar, "UIPanelButtonTemplate")
    testKosAlertBtn:SetSize(116, 22)
    testKosAlertBtn:SetPoint("TOPLEFT", stickyBar, "TOPLEFT", 10, -8)
    if testKosAlertBtn.SetText then
        testKosAlertBtn:SetText("Test KoS Alert")
    end
    testKosAlertBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        if NS.Detector and NS.Detector.TriggerTestAlert then
            NS.Detector:TriggerTestAlert()
        end
    end)

    local testWatchAlertBtn = SafeCreateFrame("Button", nil, stickyBar, "UIPanelButtonTemplate")
    testWatchAlertBtn:SetSize(124, 22)
    testWatchAlertBtn:SetPoint("LEFT", testKosAlertBtn, "RIGHT", 8, 0)
    if testWatchAlertBtn.SetText then
        testWatchAlertBtn:SetText("Test Watch Alert")
    end
    testWatchAlertBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
        if NS.Detector and NS.Detector.TriggerTestWatchAlert then
            NS.Detector:TriggerTestWatchAlert()
        end
    end)

    local forceSyncBtn = SafeCreateFrame("Button", nil, stickyBar, "UIPanelButtonTemplate")
    forceSyncBtn:SetSize(124, 22)
    forceSyncBtn:SetPoint("LEFT", testWatchAlertBtn, "RIGHT", 8, 0)
    if forceSyncBtn.SetText then
        forceSyncBtn:SetText("Force Guild Sync")
    end
    forceSyncBtn:SetScript("OnClick", function()
        CloseActiveDropdown()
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

    local syncStatusText = stickyBar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    syncStatusText:SetPoint("TOPLEFT", stickyBar, "TOPLEFT", 12, -35)
    syncStatusText:SetPoint("TOPRIGHT", stickyBar, "TOPRIGHT", -12, -35)
    syncStatusText:SetJustifyH("LEFT")
    syncStatusText:SetWordWrap(false)
    syncStatusText:SetTextColor(0.75, 0.77, 0.82)
    syncStatusText:SetText("Guild Sync: 0 peers seen  |  Last sync: Never")

    mainFrame.settingsView = settingsView
    mainFrame.settingsScrollFrame = settingsScrollFrame
    mainFrame.settingsScrollChild = settingsScrollChild
    mainFrame.settingsSec1 = sec1
    mainFrame.settingsSec2 = sec2
    mainFrame.settingsSec3 = sec3
    mainFrame.settingsStickyBar = stickyBar
    mainFrame.openWorldNote = openWorldNote
    mainFrame.kosSoundRow = kosSoundRow
    mainFrame.kosSoundDropdown = kosSoundRow.soundDropdown
    mainFrame.kosChannelDropdown = kosSoundRow.channelDropdown
    mainFrame.watchSoundRow = watchSoundRow
    mainFrame.watchSoundDropdown = watchSoundRow.soundDropdown
    mainFrame.watchChannelDropdown = watchSoundRow.channelDropdown
    mainFrame.testKosAlertBtn = testKosAlertBtn
    mainFrame.testWatchAlertBtn = testWatchAlertBtn
    mainFrame.forceSyncBtn = forceSyncBtn
    mainFrame.syncStatusText = syncStatusText
    mainFrame.settingCheckboxes = settingCheckboxes
end

local function BuildCommandsView(contentArea)
    local commandsView = CreateFrame("Frame", nil, contentArea)
    commandsView:SetAllPoints(contentArea)
    commandsView:Hide()

    local panelBg = SafeCreateFrame("Frame", nil, commandsView, BACKDROP_TEMPLATE)
    panelBg:SetAllPoints(commandsView)
    ApplyBackdrop(panelBg, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.94, 0.48, 0.41, 0.24, 0.85)

    local cmdScrollFrame = SafeCreateFrame("ScrollFrame", "GuildKoSCommandsScrollFrame", panelBg, "UIPanelScrollFrameTemplate")
    cmdScrollFrame:SetPoint("TOPLEFT", panelBg, "TOPLEFT", 6, -6)
    cmdScrollFrame:SetPoint("BOTTOMRIGHT", panelBg, "BOTTOMRIGHT", -26, 6)

    local cmdScrollChild = CreateFrame("Frame", nil, cmdScrollFrame)
    cmdScrollChild:SetSize(376, 360)
    if cmdScrollFrame.SetScrollChild then
        cmdScrollFrame:SetScrollChild(cmdScrollChild)
    end

    local cmdHeader = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cmdHeader:SetPoint("TOPLEFT", cmdScrollChild, "TOPLEFT", 10, -8)
    cmdHeader:SetTextColor(1.0, 0.82, 0.0)
    cmdHeader:SetText("Slash Commands")

    local commandsList = {
        { "/gkos", "Toggle the GuildKoS window" },
        { "/gkos help", "Show command help in chat" },
        { "/gkos add", "Add your hostile player target to Kill on Sight" },
        { "/gkos add <First Last>", "Add a player by name to Kill on Sight" },
        { "/gkos watch", "Add your player target (any faction) to Watch List" },
        { "/gkos watch <First Last>", "Add a player by name to Watch List" },
        { "/gkos reset", "Reset Recent Sightings window position" },
    }

    local commandRows = {}
    for i = 1, #commandsList do
        local item = commandsList[i]
        local cmdText = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        cmdText:SetWidth(160)
        cmdText:SetJustifyH("LEFT")
        cmdText:SetWordWrap(false)
        cmdText:SetTextColor(1.0, 0.88, 0.42)
        cmdText:SetText(item[1])

        local descText = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        descText:SetJustifyH("LEFT")
        descText:SetWordWrap(true)
        descText:SetTextColor(0.86, 0.86, 0.84)
        descText:SetText(item[2])

        commandRows[i] = { cmdText = cmdText, descText = descText }
    end

    local divider = cmdScrollChild:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetColorTexture(0.65, 0.54, 0.24, 0.45)

    local cooldownHeader = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cooldownHeader:SetTextColor(1.0, 0.82, 0.0)
    cooldownHeader:SetText("Alerts, Sightings & Group Notices")

    local cooldownBody = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cooldownBody:SetJustifyH("LEFT")
    cooldownBody:SetWordWrap(true)
    cooldownBody:SetTextColor(0.82, 0.83, 0.86)
    cooldownBody:SetText(
        "• KoS and Watch List detection alerts trigger at most once every 5 minutes per player and once every 1 minute overall (with optional sanctuary/neutral city mute).\n"
        .. "• Recent Sightings clear players after 30s, allow click-to-target outside combat, and provide an on-frame Lock Position toggle (use /gkos reset to restore default position).\n"
        .. "• Party/Raid Watch List notifications run everywhere (open world, battlegrounds, and instances) to quietly notify you in chat when a group member is on the Watch List."
    )

    local permHeader = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    permHeader:SetTextColor(1.0, 0.82, 0.0)
    permHeader:SetText("Permissions & Guild Sync")

    local permBody = cmdScrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    permBody:SetJustifyH("LEFT")
    permBody:SetWordWrap(true)
    permBody:SetTextColor(0.82, 0.83, 0.86)
    permBody:SetText(
        "• Any guild member can add players to Kill on Sight or the Watch List.\n"
        .. "• Only the original adder, Guild Officers, or the Guild Master can edit or remove entries.\n"
        .. "• Updates and KoS kills sync silently over hidden guild addon channels."
    )

    mainFrame.commandsView = commandsView
    mainFrame.commandsScrollFrame = cmdScrollFrame
    mainFrame.commandsScrollChild = cmdScrollChild
    mainFrame.commandRows = commandRows
    mainFrame.cmdDivider = divider
    mainFrame.cmdCooldownHeader = cooldownHeader
    mainFrame.cmdCooldownBody = cooldownBody
    mainFrame.cmdPermHeader = permHeader
    mainFrame.cmdPermBody = permBody
end

--------------------------------------------------------------------------------
-- Main Frame Creation & Lifecycle
--------------------------------------------------------------------------------

local function EnsureMainFrame()
    if mainFrame then
        return mainFrame
    end

    mainFrame = SafeCreateFrame("Frame", "GuildKoSMainFrame", UIParent, BACKDROP_TEMPLATE)
    if not mainFrame then
        return nil
    end

    mainFrame:SetSize(MIN_WINDOW_WIDTH, MIN_WINDOW_HEIGHT)
    mainFrame:SetFrameStrata("MEDIUM")
    mainFrame:SetFrameLevel(20)
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:SetClampedToScreen(true)

    if mainFrame.SetResizable then
        mainFrame:SetResizable(true)
    end
    if mainFrame.SetResizeBounds then
        mainFrame:SetResizeBounds(MIN_WINDOW_WIDTH, MIN_WINDOW_HEIGHT, MAX_WINDOW_WIDTH, MAX_WINDOW_HEIGHT)
    else
        if mainFrame.SetMinResize then
            mainFrame:SetMinResize(MIN_WINDOW_WIDTH, MIN_WINDOW_HEIGHT)
        end
        if mainFrame.SetMaxResize then
            mainFrame:SetMaxResize(MAX_WINDOW_WIDTH, MAX_WINDOW_HEIGHT)
        end
    end

    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", function(self)
        CloseActiveDropdown()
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
        CloseActiveDropdown()
        mainFrame:Hide()
    end)

    -- Left-side fixed-width vertical navigation panel (138px)
    local sidebar = SafeCreateFrame("Frame", nil, mainFrame, BACKDROP_TEMPLATE)
    sidebar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -46)
    sidebar:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 12, 12)
    sidebar:SetWidth(SIDEBAR_WIDTH)
    ApplyBackdrop(sidebar, INSET_BACKDROP, 0.05, 0.06, 0.08, 0.94, 0.45, 0.39, 0.22, 0.80)
    mainFrame.sidebar = sidebar

    CreateNavButton(sidebar, "kos", "Kill on Sight", -8, { 1.0, 0.36, 0.36 })
    CreateNavButton(sidebar, "watch", "Watch List", -42, { 0.95, 0.78, 0.18 })
    CreateNavButton(sidebar, "recent", "Recently Seen", -76, { 0.58, 0.77, 0.99 })
    CreateNavButton(sidebar, "stats", "Kill Stats", -110, { 0.43, 0.91, 0.72 })

    local navSep = sidebar:CreateTexture(nil, "ARTWORK")
    navSep:SetHeight(1)
    navSep:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 10, -146)
    navSep:SetPoint("TOPRIGHT", sidebar, "TOPRIGHT", -10, -146)
    navSep:SetColorTexture(0.55, 0.46, 0.22, 0.40)

    CreateNavButton(sidebar, "settings", "Settings", -152, nil)
    CreateNavButton(sidebar, "commands", "Commands", -186, nil)
    mainFrame.navButtons = navButtons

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

    -- Right fluid-stretch content area
    local contentArea = CreateFrame("Frame", nil, mainFrame)
    contentArea:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 10, 0)
    contentArea:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -12, 12)
    mainFrame.contentArea = contentArea

    BuildListView(contentArea)
    BuildRecentView(contentArea)
    BuildKillStatsView(contentArea)
    BuildSettingsView(contentArea)
    BuildCommandsView(contentArea)

    -- Bottom-right resize grip button
    local resizeGrip = CreateFrame("Button", nil, mainFrame)
    resizeGrip:SetSize(16, 16)
    resizeGrip:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -5, 5)
    if resizeGrip.SetFrameLevel and mainFrame.GetFrameLevel then
        resizeGrip:SetFrameLevel((mainFrame:GetFrameLevel() or 20) + 12)
    end
    if resizeGrip.SetNormalTexture then
        resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    end
    if resizeGrip.SetHighlightTexture then
        resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    end
    if resizeGrip.SetPushedTexture then
        resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    end
    resizeGrip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and mainFrame.StartSizing then
            CloseActiveDropdown()
            mainFrame:StartSizing("BOTTOMRIGHT")
        end
    end)
    resizeGrip:SetScript("OnMouseUp", function()
        if mainFrame.StopMovingOrSizing then
            mainFrame:StopMovingOrSizing()
        end
        SaveMainSize()
        SaveMainPosition()
        UpdateFluidLayout()
    end)
    mainFrame.resizeGrip = resizeGrip

    RestoreMainSize()
    RestoreMainPosition()

    mainFrame:SetScript("OnSizeChanged", function(self)
        if not self or not self:IsShown() or isUpdatingLayout then
            return
        end
        CloseActiveDropdown()
        UpdateFluidLayout()
    end)
    mainFrame:SetScript("OnShow", function()
        UpdateFluidLayout()
        UI:Refresh()
    end)
    mainFrame:SetScript("OnHide", function()
        CloseActiveDropdown()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    UpdateFluidLayout()

    return mainFrame
end

function UI:Refresh()
    if not mainFrame then
        return
    end
    UpdateHeaderAndNav()
    if activeTab == "kos" or activeTab == "watch" then
        RefreshListView()
    elseif activeTab == "recent" then
        RefreshRecentView()
    elseif activeTab == "stats" then
        RefreshKillStatsView()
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
    CloseActiveDropdown()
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
        NS.RegisterCallback("RECENTLY_SEEN_UPDATED", function()
            if mainFrame and mainFrame:IsShown() then
                UpdateHeaderAndNav()
                if activeTab == "recent" then
                    RefreshRecentView()
                end
            end
        end)
        NS.RegisterCallback("KILL_STATS_UPDATED", function()
            if mainFrame and mainFrame:IsShown() then
                UpdateHeaderAndNav()
                if activeTab == "stats" then
                    RefreshKillStatsView()
                elseif activeTab == "recent" then
                    RefreshRecentView()
                end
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
