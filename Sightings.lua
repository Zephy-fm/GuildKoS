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
local pendingPositionReset = false
local inVisibilityUpdate = false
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

local function SetFrameBackdropColors(target, r, g, b, a, br, bg, bb, ba)
    if not target then
        return
    end
    if target.SetBackdropColor then
        target:SetBackdropColor(r, g, b, a)
    end
    if br and target.SetBackdropBorderColor then
        target:SetBackdropBorderColor(br, bg, bb, ba or 1)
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
    if type(InCombatLockdown) ~= "function" then
        return false
    end
    local ok, locked = pcall(InCombatLockdown)
    return ok and locked == true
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

local function FormatTargetName(name, classFile, isWatch)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    if isWatch then
        return "|cffe6b800" .. (name or "Unknown") .. "|r"
    end
    return "|cffff6666" .. (name or "Unknown") .. "|r"
end

local function FormatAlertTargetName(name, classFile)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    return "|cffffffff" .. (name or "Unknown") .. "|r"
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

local function ResolveSightingFaction(sighting)
    if not sighting then
        return nil
    end
    local faction = NormalizeFactionSafe(sighting.targetFaction)
    if not faction and sighting.listType ~= NS.LIST_WATCH and NS.GetEnemyFaction then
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

-- Pure Texture property updates (SetTexture/SetTexCoord/SetVertexColor/SetColorTexture/SetAlpha):
-- 100% safe during combat lockdown with zero layout/geometry thrash on secure row buttons.
local function ApplyRowFactionVisual(row, faction, isWatch, expiredInCombat)
    if not row then
        return
    end
    local tex, left, right, top, bottom = GetFactionIconSafe(faction)
    if tex and row.factionIcon then
        row.factionIcon:SetTexture(tex)
        if row.factionIcon.SetTexCoord then
            row.factionIcon:SetTexCoord(left or 0.08, right or 0.92, top or 0.08, bottom or 0.92)
        end
        if row.factionIcon.SetVertexColor then
            if expiredInCombat then
                row.factionIcon:SetVertexColor(0.55, 0.55, 0.55, 1.0)
            else
                row.factionIcon:SetVertexColor(1.0, 1.0, 1.0, 1.0)
            end
        end
        row.factionIcon:SetAlpha(expiredInCombat and 0.65 or 1.0)
        if row.fallbackDot then
            row.fallbackDot:SetAlpha(0)
        end
    else
        if row.factionIcon then
            row.factionIcon:SetAlpha(0)
        end
        if row.fallbackDot then
            if expiredInCombat then
                row.fallbackDot:SetColorTexture(0.45, 0.45, 0.45, 0.7)
            elseif isWatch then
                row.fallbackDot:SetColorTexture(0.95, 0.76, 0.12, 1.0)
            else
                row.fallbackDot:SetColorTexture(0.95, 0.22, 0.22, 1.0)
            end
            row.fallbackDot:SetAlpha(1.0)
        end
    end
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
        if row.factionIcon then
            row.factionIcon:SetAlpha(0)
        end
        if row.fallbackDot then
            row.fallbackDot:SetAlpha(0)
        end
        return
    end

    local isWatch = sighting.listType == NS.LIST_WATCH
    local faction = ResolveSightingFaction(sighting)

    if expiredInCombat then
        row.nameText:SetText("|cff888888" .. (sighting.name or "") .. "|r")
        row.reasonText:SetText("|cff666666Expired (clears after combat)|r")
        row.timerText:SetText("|cff666666--|r")
        ApplyRowFactionVisual(row, faction, isWatch, true)
        SetFrameBackdropColors(row, 0.10, 0.10, 0.10, 0.78, 0.40, 0.40, 0.40, 0.65)
        return
    end

    local remaining = GetRemainingSeconds(sighting)
    row.nameText:SetText(FormatTargetName(sighting.name, sighting.targetClass, isWatch))

    local defaultReason = isWatch and "Watch List" or "Kill on Sight"
    local reason = (sighting.reason and sighting.reason ~= "") and sighting.reason or defaultReason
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

    ApplyRowFactionVisual(row, faction, isWatch, false)

    if isWatch then
        SetFrameBackdropColors(row, 0.16, 0.13, 0.04, 0.88, 0.78, 0.60, 0.12, 0.80)
        if row.highlight then
            row.highlight:SetColorTexture(0.95, 0.76, 0.12, 0.18)
        end
    else
        SetFrameBackdropColors(row, 0.14, 0.05, 0.06, 0.85, 0.55, 0.18, 0.18, 0.70)
        if row.highlight then
            row.highlight:SetColorTexture(0.95, 0.25, 0.25, 0.18)
        end
    end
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
    local isWatch = s.listType == NS.LIST_WATCH
    local badge = isWatch and "|cffe6b800Watch List|r" or "|cffff4444Kill on Sight|r"
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    GameTooltip:ClearLines()
    GameTooltip:AddDoubleLine(
        FormatTargetName(s.name, s.targetClass, isWatch),
        badge
    )
    local reason = (s.reason and s.reason ~= "") and s.reason or "No reason given"
    GameTooltip:AddLine(reason, 1, 1, 1, true)
    local faction = ResolveSightingFaction(s)
    if faction then
        local factionColored = FormatFactionColoredSafe(faction) or faction
        GameTooltip:AddLine("Faction: " .. factionColored, 0.78, 0.78, 0.78)
    end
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
    row.highlight = highlight

    local factionIcon = row:CreateTexture(nil, "ARTWORK")
    factionIcon:SetSize(14, 14)
    factionIcon:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
    factionIcon:SetAlpha(0)
    row.factionIcon = factionIcon

    local fallbackDot = row:CreateTexture(nil, "ARTWORK")
    fallbackDot:SetSize(7, 7)
    fallbackDot:SetPoint("CENTER", factionIcon, "CENTER", 0, 0)
    fallbackDot:SetColorTexture(0.95, 0.22, 0.22, 1.0)
    fallbackDot:SetAlpha(0)
    row.fallbackDot = fallbackDot
    row.dot = fallbackDot

    local timerText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    timerText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -7, -4)
    timerText:SetJustifyH("RIGHT")
    timerText:SetWidth(34)
    row.timerText = timerText

    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameText:SetPoint("TOPLEFT", factionIcon, "TOPRIGHT", 5, 0)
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

local function UpdateLockButtonVisuals()
    if not sightingsFrame or not sightingsFrame.lockBtn then
        return
    end

    local btn = sightingsFrame.lockBtn
    local settings = GetSettingsSafe()
    local isLocked = settings and settings.lockSightings == true

    if isLocked then
        if btn.hasLockIcon and btn.lockIcon then
            if btn.lockLabel then
                btn.lockLabel:Hide()
            end
            btn.lockIcon:Show()
            if btn.lockIcon.SetVertexColor then
                if btn.isHovered then
                    btn.lockIcon:SetVertexColor(1.0, 0.92, 0.45)
                else
                    btn.lockIcon:SetVertexColor(0.95, 0.78, 0.28)
                end
            end
            if not IsLockedDown() and btn.SetWidth then
                btn:SetWidth(16)
            end
        else
            if btn.lockIcon then
                btn.lockIcon:Hide()
            end
            if btn.lockLabel then
                btn.lockLabel:SetText("[Locked]")
                if btn.isHovered then
                    btn.lockLabel:SetTextColor(1.0, 0.90, 0.35)
                else
                    btn.lockLabel:SetTextColor(0.88, 0.74, 0.36)
                end
                btn.lockLabel:Show()
            end
            if not IsLockedDown() and btn.SetWidth then
                btn:SetWidth(50)
            end
        end
    else
        if btn.lockIcon then
            btn.lockIcon:Hide()
        end
        if btn.lockLabel then
            btn.lockLabel:SetText("Lock Position")
            if btn.isHovered then
                btn.lockLabel:SetTextColor(1.0, 0.90, 0.35)
            else
                btn.lockLabel:SetTextColor(0.88, 0.74, 0.36)
            end
            btn.lockLabel:Show()
        end
        if not IsLockedDown() and btn.SetWidth then
            btn:SetWidth(74)
        end
    end
end

local function ShowLockTooltip(btn)
    if not GameTooltip then
        return
    end
    local settings = GetSettingsSafe()
    local isLocked = settings and settings.lockSightings == true
    GameTooltip:SetOwner(btn, "ANCHOR_TOP")
    GameTooltip:ClearLines()
    if isLocked then
        GameTooltip:SetText("Recent Sightings Locked", 1, 0.82, 0)
        GameTooltip:AddLine("Click to unlock and drag the window.", 0.9, 0.9, 0.9)
    else
        GameTooltip:SetText("Lock Recent Sightings Position", 1, 0.82, 0)
        GameTooltip:AddLine("Click to lock the window in place.", 0.9, 0.9, 0.9)
    end
    GameTooltip:AddLine("Use /gkos reset to restore default position.", 0.72, 0.72, 0.72)
    GameTooltip:Show()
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

    -- Clickable Lock Position / Lock icon control just left of hide button
    local lockBtn = CreateFrame("Button", nil, sightingsFrame)
    lockBtn:SetSize(74, 16)
    lockBtn:SetPoint("RIGHT", hideBtn, "LEFT", -4, 0)
    lockBtn.isHovered = false

    local lockLabel = lockBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lockLabel:SetPoint("RIGHT", lockBtn, "RIGHT", 0, 0)
    lockLabel:SetJustifyH("RIGHT")
    lockLabel:SetTextColor(0.88, 0.74, 0.36)
    lockLabel:SetText("Lock Position")
    lockBtn.lockLabel = lockLabel

    local lockIcon = lockBtn:CreateTexture(nil, "ARTWORK")
    lockIcon:SetSize(14, 14)
    lockIcon:SetPoint("RIGHT", lockBtn, "RIGHT", 0, 0)
    local hasLockIcon = false
    if lockIcon.SetTexture then
        local okTex, res = pcall(lockIcon.SetTexture, lockIcon, "Interface\\Buttons\\LockButton-Locked-Up")
        if okTex and res ~= false then
            hasLockIcon = true
            if lockIcon.SetTexCoord then
                pcall(lockIcon.SetTexCoord, lockIcon, 0.22, 0.78, 0.22, 0.78)
            end
        end
    end
    lockIcon:Hide()
    lockBtn.lockIcon = lockIcon
    lockBtn.hasLockIcon = hasLockIcon

    lockBtn:SetScript("OnEnter", function(self)
        self.isHovered = true
        UpdateLockButtonVisuals()
        ShowLockTooltip(self)
    end)
    lockBtn:SetScript("OnLeave", function(self)
        self.isHovered = false
        UpdateLockButtonVisuals()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    lockBtn:SetScript("OnClick", function(self)
        local settings = GetSettingsSafe()
        if not settings then
            return
        end
        settings.lockSightings = not (settings.lockSightings == true)
        if settings.lockSightings and isDragging and sightingsFrame then
            if not IsLockedDown() then
                sightingsFrame:StopMovingOrSizing()
                isDragging = false
                SaveSightingsPosition()
            else
                pendingSecureUpdate = true
            end
        end
        UpdateLockButtonVisuals()
        if self.isHovered then
            ShowLockTooltip(self)
        end
        if NS.FireCallback then
            NS.FireCallback("SETTINGS_UPDATED")
        end
    end)
    sightingsFrame.lockBtn = lockBtn

    local titleText = sightingsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    titleText:SetPoint("LEFT", headerBg, "LEFT", 8, 0)
    titleText:SetPoint("RIGHT", lockBtn, "LEFT", -4, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)
    titleText:SetTextColor(1.0, 0.82, 0.0)
    titleText:SetText("KoS Nearby (0)")
    sightingsFrame.titleText = titleText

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

    UpdateLockButtonVisuals()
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
    alertFrame.topBar = topBar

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
    local list = (NS.Detector and NS.Detector.GetRecentSightings) and NS.Detector:GetRecentSightings() or {}
    local shouldShow = (settings and settings.showRecentSightings == true)
        and IsOpenWorld()
        and ((not settings.autoHideSightingsEmpty) or (#list > 0))
    local isLocked = settings and settings.lockSightings == true

    if not shouldShow and not sightingsFrame then
        return
    end

    if IsLockedDown() then
        UpdateLockButtonVisuals()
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

    UpdateLockButtonVisuals()

    if shouldShow then
        if isLocked and isDragging then
            sightingsFrame:StopMovingOrSizing()
            isDragging = false
            SaveSightingsPosition()
        end
        inVisibilityUpdate = true
        pcall(self.Refresh, self)
        inVisibilityUpdate = false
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
    local settings = GetSettingsSafe()
    local list = (NS.Detector and NS.Detector.GetRecentSightings) and NS.Detector:GetRecentSightings() or {}

    if not inVisibilityUpdate and settings and settings.autoHideSightingsEmpty and settings.showRecentSightings == true and IsOpenWorld() then
        if #list > 0 and (not sightingsFrame or not sightingsFrame:IsShown()) then
            self:UpdateVisibility()
            if not IsLockedDown() then
                return
            end
        elseif #list == 0 and sightingsFrame and sightingsFrame:IsShown() then
            self:UpdateVisibility()
            if not IsLockedDown() then
                return
            end
        end
    end

    if not sightingsFrame then
        return
    end

    UpdateLockButtonVisuals()

    local totalCount = #list
    local displayCount = math.min(totalCount, MAX_ROWS)

    -- Always update header count immediately (non-secure FontString)
    if settings and settings.showWatchedInSightings == true then
        sightingsFrame.titleText:SetText(string.format("Recent Sightings (%d)", totalCount))
        if sightingsFrame.emptyText then
            sightingsFrame.emptyText:SetText("No KoS or watched players nearby.")
        end
    else
        sightingsFrame.titleText:SetText(string.format("KoS Nearby (%d)", totalCount))
        if sightingsFrame.emptyText then
            sightingsFrame.emptyText:SetText("No KoS enemies detected nearby.")
        end
    end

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

function Sightings:ResetPosition()
    local settings = GetSettingsSafe()
    if settings then
        settings.sightingsPos = nil
    end

    if IsLockedDown() then
        pendingPositionReset = true
        pendingSecureUpdate = true
        if NS.Print then
            NS.Print("Recent Sightings position will reset when combat ends.")
        end
        return
    end

    pendingPositionReset = false
    if isDragging and sightingsFrame then
        sightingsFrame:StopMovingOrSizing()
        isDragging = false
    end
    if sightingsFrame then
        RestoreSightingsPosition()
    end
    if NS.Print then
        NS.Print("Recent Sightings window position reset to default.")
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
    local isWatch = entry.listType == NS.LIST_WATCH

    if isWatch then
        if isTest then
            f.headerText:SetText("|cffffd100TEST:|r |cffe6b800WATCH LIST DETECTED|r")
        else
            f.headerText:SetText("|cffe6b800WATCH LIST DETECTED|r")
        end
        SetFrameBackdropColors(f, 0.16, 0.12, 0.03, 0.95, 0.95, 0.78, 0.22, 1.0)
        if f.topBar then
            f.topBar:SetColorTexture(0.92, 0.72, 0.16, 0.75)
        end
    else
        if isTest then
            f.headerText:SetText("|cffffd100TEST:|r |cffff4444GUILD KoS DETECTED|r")
        else
            f.headerText:SetText("|cffff4444GUILD KoS DETECTED|r")
        end
        SetFrameBackdropColors(f, 0.16, 0.03, 0.04, 0.95, 0.95, 0.72, 0.18, 1.0)
        if f.topBar then
            f.topBar:SetColorTexture(0.95, 0.25, 0.22, 0.70)
        end
    end

    f.nameText:SetText(FormatAlertTargetName(entry.name or "Unknown", entry.targetClass))

    local defaultReason = isWatch and "Watch List" or "Kill on Sight"
    local reason = (entry.reason and entry.reason ~= "") and entry.reason or defaultReason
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
                if not pendingPositionReset then
                    SaveSightingsPosition()
                end
            end
            if pendingPositionReset and not IsLockedDown() then
                pendingPositionReset = false
                if sightingsFrame then
                    RestoreSightingsPosition()
                end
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
