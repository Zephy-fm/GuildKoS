local addonName, NS = ...

NS.Sightings = {}
local Sightings = NS.Sightings

local MAX_ROWS = 8
local ROW_HEIGHT = 34
local ROW_SPACING = 2
local HEADER_HEIGHT = 28
local FOOTER_PAD = 8
local FRAME_WIDTH = 236

local ALERT_FADE_IN = 0.25
local ALERT_HOLD = 4.5
local ALERT_FADE_OUT = 1.0

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local SECURE_ROW_TEMPLATE = BackdropTemplateMixin and "SecureActionButtonTemplate, BackdropTemplate" or "SecureActionButtonTemplate"

local SIGHTINGS_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
    tile = false,
    edgeSize = 18,
    insets = { left = 5, right = 5, top = 5, bottom = 5 },
}

local ROW_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 8,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

local ALERT_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
    tile = false,
    edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 },
}

local sightingsFrame = nil
local alertFrame = nil
local combatFrame = nil
local rows = {}
local initialized = false
local pendingSecureUpdate = false
local isDragging = false
local lastCountdownTick = 0
local alertElapsed = 0
local alertActive = false
local alertIsTest = false

local function ApplyBackdrop(target, backdrop, r, g, b, a, br, bg, bb, ba)
    if target and target.SetBackdrop then
        target:SetBackdrop(backdrop)
        target:SetBackdropColor(r, g, b, a)
        if br then
            target:SetBackdropBorderColor(br, bg, bb, ba or 1)
        end
    end
end

local function SafeRegisterEvent(targetFrame, eventName)
    if NS.SafeRegisterEvent then
        return NS.SafeRegisterEvent(targetFrame, eventName)
    end
    if not targetFrame or type(targetFrame.RegisterEvent) ~= "function" or type(eventName) ~= "string" or eventName == "" then
        return false
    end
    local ok = pcall(targetFrame.RegisterEvent, targetFrame, eventName)
    return ok == true
end

local function IsLockedDown()
    return type(InCombatLockdown) == "function" and InCombatLockdown()
end

local function IsOpenWorld()
    return not NS.IsInOpenWorld or (NS.IsInOpenWorld() and true or false)
end

local function HideLiveAlert()
    if alertIsTest then
        return
    end
    alertActive = false
    alertElapsed = 0
    if alertFrame then
        alertFrame:SetAlpha(0)
        alertFrame:Hide()
    end
end

local function GetSettingsSafe()
    if NS.DB and NS.DB.GetSettings then
        return NS.DB:GetSettings()
    end
    return nil
end

local function FormatTargetName(name, classFile)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    return "|cffff6666" .. (name or "Unknown") .. "|r"
end

local function FormatAlertTargetName(name, classFile)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    return "|cffffffff" .. (name or "Unknown") .. "|r"
end

local function GetRemainingSeconds(sighting)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local remaining = (sighting and sighting.expiresAt or 0) - now
    if remaining < 0 then
        return 0
    end
    return math.ceil(remaining)
end

local function SaveSightingsPosition()
    if not sightingsFrame then
        return
    end
    local settings = GetSettingsSafe()
    if not settings then
        return
    end
    local point, _, relativePoint, x, y = sightingsFrame:GetPoint(1)
    if point and relativePoint and x and y then
        settings.sightingsPos = {
            point = point,
            relativePoint = relativePoint,
            x = math.floor(x + 0.5),
            y = math.floor(y + 0.5),
        }
    end
end

local function RestoreSightingsPosition()
    if not sightingsFrame or IsLockedDown() then
        return
    end
    local settings = GetSettingsSafe()
    local pos = settings and settings.sightingsPos
    sightingsFrame:ClearAllPoints()
    if type(pos) == "table" and pos.point and pos.relativePoint and pos.x and pos.y then
        sightingsFrame:SetPoint(pos.point, UIParent, pos.relativePoint, pos.x, pos.y)
    else
        sightingsFrame:SetPoint("RIGHT", UIParent, "RIGHT", -36, 60)
    end
end

local function UpdateRowDisplay(row, sighting, expiredInCombat)
    row.sighting = sighting

    if not sighting then
        row.nameText:SetText("")
        row.reasonText:SetText("")
        row.timerText:SetText("")
        return
    end

    if expiredInCombat then
        row.nameText:SetText("|cff888888" .. (sighting.name or "") .. "|r")
        row.reasonText:SetText("|cff666666Expired (clears after combat)|r")
        row.timerText:SetText("|cff666666--|r")
        row.dot:SetColorTexture(0.45, 0.45, 0.45, 0.7)
        return
    end

    local remaining = GetRemainingSeconds(sighting)
    row.nameText:SetText(FormatTargetName(sighting.name, sighting.targetClass))

    local reason = (sighting.reason and sighting.reason ~= "") and sighting.reason or "Kill on Sight"
    local adder = sighting.addedBy and NS.ColorByClass and NS.ColorByClass(sighting.addedBy, sighting.addedByClass) or (sighting.addedBy or "")
    if adder ~= "" then
        row.reasonText:SetText(string.format("%s |cff999999(%s|cff999999)|r", reason, adder))
    else
        row.reasonText:SetText(reason)
    end

    if remaining <= 5 then
        row.timerText:SetTextColor(1.0, 0.35, 0.35)
    elseif remaining <= 12 then
        row.timerText:SetTextColor(1.0, 0.78, 0.25)
    else
        row.timerText:SetTextColor(0.82, 0.84, 0.88)
    end
    row.timerText:SetText(string.format("%ds", remaining))
    row.dot:SetColorTexture(0.95, 0.22, 0.22, 1.0)
end

local function UpdateCountdowns()
    if not sightingsFrame or not sightingsFrame:IsShown() then
        return
    end
    local list = (NS.Detector and NS.Detector.GetRecentSightings) and NS.Detector:GetRecentSightings() or {}
    local byKey = {}
    for i = 1, #list do
        local s = list[i]
        if s and s.key then
            byKey[s.key] = s
        end
    end

    local needsRefresh = false
    for i = 1, MAX_ROWS do
        local row = rows[i]
        if row and row:IsShown() and row.boundKey then
            local active = byKey[row.boundKey]
            if active then
                UpdateRowDisplay(row, active, false)
            else
                if IsLockedDown() then
                    pendingSecureUpdate = true
                    UpdateRowDisplay(row, row.sighting, true)
                else
                    needsRefresh = true
                end
            end
        end
    end

    if needsRefresh and not IsLockedDown() then
        Sightings:Refresh()
    end
end

local function ShowRowTooltip(row)
    local s = row.sighting
    if not s or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    GameTooltip:ClearLines()
    GameTooltip:AddDoubleLine(
        FormatTargetName(s.name, s.targetClass),
        "|cffff4444Kill on Sight|r"
    )
    local reason = (s.reason and s.reason ~= "") and s.reason or "No reason given"
    GameTooltip:AddLine(reason, 1, 1, 1, true)
    if s.addedBy and s.addedBy ~= "" then
        local adder = NS.ColorByClass and NS.ColorByClass(s.addedBy, s.addedByClass) or s.addedBy
        GameTooltip:AddLine("Added by " .. adder, 0.78, 0.78, 0.78)
    end
    local remaining = GetRemainingSeconds(s)
    if remaining > 0 then
        GameTooltip:AddLine(string.format("Clears in %ds", remaining), 0.65, 0.68, 0.74)
    end
    GameTooltip:AddLine("Left-click to target (/targetexact)", 0.45, 0.88, 0.45)
    GameTooltip:Show()
end

local function CreateSightingRow(parent, index)
    local row = CreateFrame("Button", "GuildKoSSightingRow" .. index, parent, SECURE_ROW_TEMPLATE)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -(HEADER_HEIGHT + 4 + (index - 1) * (ROW_HEIGHT + ROW_SPACING)))
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -(HEADER_HEIGHT + 4 + (index - 1) * (ROW_HEIGHT + ROW_SPACING)))
    row:RegisterForClicks("LeftButtonDown", "LeftButtonUp")
    row:SetAttribute("type", "macro")
    row:SetAttribute("macrotext", "")
    row:Hide()

    ApplyBackdrop(row, ROW_BACKDROP, 0.14, 0.05, 0.06, 0.85, 0.55, 0.18, 0.18, 0.70)

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints(row)
    highlight:SetColorTexture(0.95, 0.25, 0.25, 0.18)

    local dot = row:CreateTexture(nil, "ARTWORK")
    dot:SetSize(7, 7)
    dot:SetPoint("TOPLEFT", row, "TOPLEFT", 7, -7)
    dot:SetColorTexture(0.95, 0.22, 0.22, 1.0)
    row.dot = dot

    local timerText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    timerText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -7, -4)
    timerText:SetJustifyH("RIGHT")
    timerText:SetWidth(34)
    row.timerText = timerText

    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameText:SetPoint("TOPLEFT", dot, "TOPRIGHT", 6, 3)
    nameText:SetPoint("RIGHT", timerText, "LEFT", -4, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    local reasonText = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    reasonText:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 4)
    reasonText:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -7, 4)
    reasonText:SetJustifyH("LEFT")
    reasonText:SetWordWrap(false)
    reasonText:SetTextColor(0.84, 0.82, 0.78)
    row.reasonText = reasonText

    row:SetScript("OnEnter", function(self)
        ShowRowTooltip(self)
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    return row
end

local function EnsureSightingsFrame()
    if sightingsFrame then
        return sightingsFrame
    end
    if IsLockedDown() then
        pendingSecureUpdate = true
        return nil
    end

    sightingsFrame = CreateFrame("Frame", "GuildKoSSightingsFrame", UIParent, BACKDROP_TEMPLATE)
    sightingsFrame:SetSize(FRAME_WIDTH, HEADER_HEIGHT + 34)
    sightingsFrame:SetFrameStrata("MEDIUM")
    sightingsFrame:SetMovable(true)
    sightingsFrame:EnableMouse(true)
    sightingsFrame:SetClampedToScreen(true)
    sightingsFrame:RegisterForDrag("LeftButton")
    sightingsFrame:Hide()

    ApplyBackdrop(sightingsFrame, SIGHTINGS_BACKDROP, 0.09, 0.04, 0.05, 0.92, 0.85, 0.65, 0.18, 0.95)

    -- Header bar tint
    local headerBg = sightingsFrame:CreateTexture(nil, "BACKGROUND")
    headerBg:SetPoint("TOPLEFT", sightingsFrame, "TOPLEFT", 5, -5)
    headerBg:SetPoint("TOPRIGHT", sightingsFrame, "TOPRIGHT", -5, -5)
    headerBg:SetHeight(HEADER_HEIGHT - 3)
    headerBg:SetColorTexture(0.28, 0.06, 0.07, 0.90)

    local headerDivider = sightingsFrame:CreateTexture(nil, "ARTWORK")
    headerDivider:SetPoint("TOPLEFT", sightingsFrame, "TOPLEFT", 7, -HEADER_HEIGHT)
    headerDivider:SetPoint("TOPRIGHT", sightingsFrame, "TOPRIGHT", -7, -HEADER_HEIGHT)
    headerDivider:SetHeight(1)
    headerDivider:SetColorTexture(0.88, 0.68, 0.18, 0.65)

    local titleText = sightingsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    titleText:SetPoint("LEFT", headerBg, "LEFT", 8, 0)
    titleText:SetTextColor(1.0, 0.82, 0.0)
    titleText:SetText("KoS Nearby (0)")
    sightingsFrame.titleText = titleText

    local hintText = sightingsFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hintText:SetPoint("RIGHT", headerBg, "RIGHT", -22, 0)
    hintText:SetTextColor(0.75, 0.68, 0.55)
    hintText:SetText("Drag")
    sightingsFrame.hintText = hintText

    -- Subtle hide button on header right
    local hideBtn = CreateFrame("Button", nil, sightingsFrame)
    hideBtn:SetSize(16, 16)
    hideBtn:SetPoint("RIGHT", headerBg, "RIGHT", -4, 0)
    local hideLabel = hideBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hideLabel:SetAllPoints(hideBtn)
    hideLabel:SetText("x")
    hideLabel:SetTextColor(0.82, 0.75, 0.65)
    hideBtn:SetScript("OnEnter", function()
        hideLabel:SetTextColor(1.0, 0.35, 0.35)
        if GameTooltip then
            GameTooltip:SetOwner(hideBtn, "ANCHOR_TOP")
            GameTooltip:SetText("Hide Recent Sightings Window", 1, 0.82, 0)
            GameTooltip:AddLine("Re-enable anytime in GuildKoS Settings.", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end
    end)
    hideBtn:SetScript("OnLeave", function()
        hideLabel:SetTextColor(0.82, 0.75, 0.65)
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    hideBtn:SetScript("OnClick", function()
        local settings = GetSettingsSafe()
        if settings then
            settings.showRecentSightings = false
            if NS.FireCallback then
                NS.FireCallback("SETTINGS_UPDATED")
            end
        end
        Sightings:UpdateVisibility()
    end)

    -- Empty placeholder text
    local emptyText = sightingsFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("TOPLEFT", sightingsFrame, "TOPLEFT", 12, -(HEADER_HEIGHT + 8))
    emptyText:SetPoint("TOPRIGHT", sightingsFrame, "TOPRIGHT", -12, -(HEADER_HEIGHT + 8))
    emptyText:SetJustifyH("CENTER")
    emptyText:SetTextColor(0.62, 0.60, 0.58)
    emptyText:SetText("No KoS enemies detected nearby.")
    sightingsFrame.emptyText = emptyText

    -- Dragging (strictly blocked during combat lockdown or when locked)
    sightingsFrame:SetScript("OnDragStart", function(self)
        if IsLockedDown() then
            return
        end
        local settings = GetSettingsSafe()
        if settings and settings.lockSightings then
            return
        end
        isDragging = true
        self:StartMoving()
    end)
    sightingsFrame:SetScript("OnDragStop", function(self)
        if not isDragging then
            return
        end
        if IsLockedDown() then
            pendingSecureUpdate = true
            return
        end
        self:StopMovingOrSizing()
        isDragging = false
        SaveSightingsPosition()
    end)

    -- Throttled countdown updater (runs only while visible)
    sightingsFrame:SetScript("OnUpdate", function(_, elapsed)
        lastCountdownTick = lastCountdownTick + elapsed
        if lastCountdownTick < 0.5 then
            return
        end
        lastCountdownTick = 0
        UpdateCountdowns()
    end)

    -- Pre-allocate pooled secure rows once on lazy frame creation (strictly outside combat)
    for i = 1, MAX_ROWS do
        rows[i] = CreateSightingRow(sightingsFrame, i)
    end

    RestoreSightingsPosition()

    return sightingsFrame
end

local function EnsureAlertFrame()
    if alertFrame then
        return alertFrame
    end

    -- Purely non-secure visual frame (EnableMouse(false), no secure children)
    -- so combat alerts can resize/show/hide cleanly without causing taint.
    alertFrame = CreateFrame("Frame", "GuildKoSAlertBanner", UIParent, BACKDROP_TEMPLATE)
    alertFrame:SetSize(430, 92)
    alertFrame:SetPoint("TOP", UIParent, "TOP", 0, -140)
    alertFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    alertFrame:SetFrameLevel(200)
    alertFrame:EnableMouse(false)
    alertFrame:Hide()

    ApplyBackdrop(alertFrame, ALERT_BACKDROP, 0.16, 0.03, 0.04, 0.95, 0.95, 0.72, 0.18, 1.0)

    local topBar = alertFrame:CreateTexture(nil, "ARTWORK")
    topBar:SetHeight(2)
    topBar:SetPoint("TOPLEFT", alertFrame, "TOPLEFT", 14, -27)
    topBar:SetPoint("TOPRIGHT", alertFrame, "TOPRIGHT", -14, -27)
    topBar:SetColorTexture(0.95, 0.25, 0.22, 0.70)

    local headerText = alertFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerText:SetPoint("TOP", alertFrame, "TOP", 0, -11)
    headerText:SetTextColor(1.0, 0.82, 0.0)
    headerText:SetText("GUILD KoS DETECTED")
    alertFrame.headerText = headerText

    local nameText = alertFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    nameText:SetPoint("TOP", alertFrame, "TOP", 0, -33)
    nameText:SetWidth(396)
    nameText:SetJustifyH("CENTER")
    nameText:SetWordWrap(false)
    alertFrame.nameText = nameText

    local detailText = alertFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailText:SetPoint("TOP", nameText, "BOTTOM", 0, -5)
    detailText:SetPoint("LEFT", alertFrame, "LEFT", 18, 0)
    detailText:SetPoint("RIGHT", alertFrame, "RIGHT", -18, 0)
    detailText:SetJustifyH("CENTER")
    detailText:SetWordWrap(true)
    if detailText.SetMaxLines then
        detailText:SetMaxLines(2)
    end
    alertFrame.detailText = detailText

    alertFrame:SetScript("OnUpdate", function(self, elapsed)
        if not alertActive then
            return
        end
        alertElapsed = alertElapsed + elapsed
        local totalDuration = ALERT_FADE_IN + ALERT_HOLD + ALERT_FADE_OUT

        if alertElapsed < ALERT_FADE_IN then
            self:SetAlpha(alertElapsed / ALERT_FADE_IN)
        elseif alertElapsed < (ALERT_FADE_IN + ALERT_HOLD) then
            self:SetAlpha(1.0)
        elseif alertElapsed < totalDuration then
            local fadeProgress = (alertElapsed - ALERT_FADE_IN - ALERT_HOLD) / ALERT_FADE_OUT
            self:SetAlpha(math.max(0, 1.0 - fadeProgress))
        else
            alertActive = false
            alertIsTest = false
            self:SetAlpha(0)
            self:Hide()
        end
    end)

    return alertFrame
end

function Sightings:UpdateVisibility()
    local settings = GetSettingsSafe()
    local shouldShow = (settings and settings.showRecentSightings == true) and IsOpenWorld()
    local isLocked = settings and settings.lockSightings == true

    if not shouldShow and not sightingsFrame then
        return
    end

    if IsLockedDown() then
        -- Update non-secure hint text immediately (safe in combat)
        if sightingsFrame and sightingsFrame.hintText then
            sightingsFrame.hintText:SetText(isLocked and "Locked" or "Drag")
        end
        pendingSecureUpdate = true
        return
    end

    if shouldShow and not sightingsFrame then
        if not EnsureSightingsFrame() then
            return
        end
    end

    if not sightingsFrame then
        return
    end

    if sightingsFrame.hintText then
        sightingsFrame.hintText:SetText(isLocked and "Locked" or "Drag")
    end

    if shouldShow then
        if isLocked and isDragging then
            sightingsFrame:StopMovingOrSizing()
            isDragging = false
            SaveSightingsPosition()
        end
        self:Refresh()
        sightingsFrame:Show()
    else
        if isDragging then
            sightingsFrame:StopMovingOrSizing()
            isDragging = false
            SaveSightingsPosition()
        end
        sightingsFrame:Hide()
    end
end

function Sightings:Refresh()
    if not sightingsFrame then
        return
    end

    local settings = GetSettingsSafe()
    local isLocked = settings and settings.lockSightings == true
    if sightingsFrame.hintText then
        sightingsFrame.hintText:SetText(isLocked and "Locked" or "Drag")
    end

    local list = (NS.Detector and NS.Detector.GetRecentSightings) and NS.Detector:GetRecentSightings() or {}
    local totalCount = #list
    local displayCount = math.min(totalCount, MAX_ROWS)

    -- Always update header count immediately (non-secure FontString)
    sightingsFrame.titleText:SetText(string.format("KoS Nearby (%d)", totalCount))

    if IsLockedDown() then
        -- NEVER modify secure row visibility, macrotext attributes, or frame geometry in combat!
        pendingSecureUpdate = true

        local byKey = {}
        for i = 1, totalCount do
            local s = list[i]
            if s and s.key then
                byKey[s.key] = s
            end
        end

        for i = 1, MAX_ROWS do
            local row = rows[i]
            if row and row:IsShown() and row.boundKey then
                local active = byKey[row.boundKey]
                if active then
                    UpdateRowDisplay(row, active, false)
                else
                    UpdateRowDisplay(row, row.sighting, true)
                end
            end
        end
        return
    end

    for i = 1, MAX_ROWS do
        local row = rows[i]
        if i <= displayCount then
            local s = list[i]
            local safeName = (s.name or ""):gsub("[\r\n]", "")
            row.boundKey = s.key
            row:SetAttribute("type", "macro")
            row:SetAttribute("macrotext", "/targetexact " .. safeName)
            UpdateRowDisplay(row, s, false)
            row:Show()
        else
            row.boundKey = nil
            row.sighting = nil
            row:SetAttribute("macrotext", "")
            row:Hide()
        end
    end

    if displayCount == 0 then
        sightingsFrame.emptyText:Show()
        sightingsFrame:SetHeight(HEADER_HEIGHT + 34)
    else
        sightingsFrame.emptyText:Hide()
        local contentHeight = (displayCount * ROW_HEIGHT) + ((displayCount - 1) * ROW_SPACING)
        sightingsFrame:SetHeight(HEADER_HEIGHT + 6 + contentHeight + FOOTER_PAD)
    end
end

function Sightings:ShowAlert(entry, isTest)
    if not entry then
        return
    end
    if not isTest and not IsOpenWorld() then
        return
    end

    local f = EnsureAlertFrame()

    if isTest then
        f.headerText:SetText("|cffffd100TEST:|r |cffff4444GUILD KoS DETECTED|r")
    else
        f.headerText:SetText("|cffff4444GUILD KoS DETECTED|r")
    end

    f.nameText:SetText(FormatAlertTargetName(entry.name or "Unknown", entry.targetClass))

    local reason = (entry.reason and entry.reason ~= "") and entry.reason or "Kill on Sight"
    local adder = (entry.addedBy and entry.addedBy ~= "") and entry.addedBy or "Unknown"
    local adderColored = NS.ColorByClass and NS.ColorByClass(adder, entry.addedByClass) or adder
    f.detailText:SetText(string.format("%s (%s)", reason, adderColored))

    -- Adjust height dynamically if wrapped reason is tall
    local textHeight = f.detailText:GetStringHeight() or 14
    local desiredHeight = math.max(92, 66 + math.ceil(textHeight) + 14)
    f:SetHeight(desiredHeight)

    alertElapsed = 0
    alertActive = true
    alertIsTest = isTest and true or false
    f:SetAlpha(0)
    f:Show()
end

function Sightings:Init()
    if initialized then
        return
    end
    initialized = true

    EnsureAlertFrame()

    combatFrame = CreateFrame("Frame")
    SafeRegisterEvent(combatFrame, "PLAYER_REGEN_ENABLED")
    SafeRegisterEvent(combatFrame, "PLAYER_REGEN_DISABLED")
    combatFrame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_REGEN_DISABLED" then
            if isDragging and sightingsFrame then
                if not IsLockedDown() then
                    sightingsFrame:StopMovingOrSizing()
                    isDragging = false
                    SaveSightingsPosition()
                else
                    pendingSecureUpdate = true
                end
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            if isDragging and sightingsFrame and not IsLockedDown() then
                sightingsFrame:StopMovingOrSizing()
                isDragging = false
                SaveSightingsPosition()
            end
            if pendingSecureUpdate then
                pendingSecureUpdate = false
                Sightings:UpdateVisibility()
            end
        end
    end)

    if NS.RegisterCallback then
        NS.RegisterCallback("SETTINGS_UPDATED", function()
            Sightings:UpdateVisibility()
        end)
        NS.RegisterCallback("LIST_UPDATED", function()
            if sightingsFrame and sightingsFrame:IsShown() then
                Sightings:Refresh()
            end
        end)
        NS.RegisterCallback("WORLD_STATE_CHANGED", function(isOpenWorld)
            local openWorld = isOpenWorld
            if openWorld == nil then
                openWorld = IsOpenWorld()
            end
            if not openWorld then
                HideLiveAlert()
            end
            Sightings:UpdateVisibility()
        end)
    end

    self:UpdateVisibility()
end
