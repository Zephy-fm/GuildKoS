local addonName, NS = ...

NS.Popup = {}
local Popup = NS.Popup

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local FRAME_BACKDROP = {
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

local frame = nil
local initialized = false

local state = {
    mode = "ADD", -- "ADD" or "EDIT"
    listType = nil,
    prefillName = nil,
    prefillClass = nil,
    editEntry = nil,
}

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

local function FormatTargetDisplay(name, classFile, listType)
    if classFile and classFile ~= "" and NS.ColorByClass then
        return NS.ColorByClass(name, classFile)
    end
    if listType == NS.LIST_KOS then
        return "|cffff6666" .. name .. "|r"
    end
    return "|cffffcc44" .. name .. "|r"
end

local function SanitizeReason(raw)
    if type(raw) ~= "string" then
        return ""
    end
    local cleaned = raw:gsub("[\r\n\t]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    local maxLen = NS.MAX_REASON_LEN or 140
    if #cleaned > maxLen then
        cleaned = cleaned:sub(1, maxLen)
    end
    return cleaned
end

local function UpdateCharCounter()
    if not frame then
        return
    end
    local maxLen = NS.MAX_REASON_LEN or 140
    local text = frame.reasonBox:GetText() or ""
    local len = #text
    frame.charCountText:SetText(string.format("%d / %d", len, maxLen))
    if len >= maxLen then
        frame.charCountText:SetTextColor(1.0, 0.35, 0.35)
    elseif len >= maxLen - 20 then
        frame.charCountText:SetTextColor(1.0, 0.78, 0.25)
    else
        frame.charCountText:SetTextColor(0.62, 0.65, 0.70)
    end
end

local function SetErrorMessage(msg)
    if not frame then
        return
    end
    if msg and msg ~= "" then
        frame.errorText:SetText(msg)
        frame.errorText:Show()
    else
        frame.errorText:SetText("")
        frame.errorText:Hide()
    end
end

local function SubmitPopup()
    if not frame then
        return
    end

    if not NS.GetGuildKey or not NS.GetGuildKey() then
        local errMsg = "You must be in a guild to add or edit entries."
        SetErrorMessage(errMsg)
        if NS.Print then
            NS.Print(errMsg)
        end
        return
    end

    local rawName = state.prefillName
    if not rawName or rawName == "" then
        rawName = frame.nameBox:GetText()
    end

    local normalizedName = NS.NormalizeName and NS.NormalizeName(rawName) or nil
    if not normalizedName or normalizedName == "" then
        SetErrorMessage("Please enter a valid player name.")
        if frame.nameBox:IsShown() then
            frame.nameBox:SetFocus()
        end
        return
    end

    local reason = SanitizeReason(frame.reasonBox:GetText())

    if not (NS.DB and NS.DB.UpsertEntry) then
        SetErrorMessage("Database is not ready.")
        return
    end

    local payload = {
        name = normalizedName,
        listType = state.listType or NS.LIST_KOS,
        reason = reason,
        targetClass = state.prefillClass,
    }

    local entry, err = NS.DB:UpsertEntry(payload, false)
    if not entry then
        local errMsg = err or "Unable to save entry."
        SetErrorMessage(errMsg)
        if NS.Print then
            NS.Print(errMsg)
        end
        return
    end

    SetErrorMessage(nil)
    frame:Hide()

    if NS.Print then
        local displayName = FormatTargetDisplay(entry.name, entry.targetClass, entry.listType)
        local listLabel = (entry.listType == NS.LIST_KOS) and "|cffff4444Kill on Sight|r" or "|cffe6b800Watch List|r"
        if state.mode == "EDIT" then
            NS.Print(string.format("Updated %s on %s.", displayName, listLabel))
        else
            NS.Print(string.format("Added %s to %s.", displayName, listLabel))
        end
    end
end

local function EnsureFrame()
    if frame then
        return frame
    end

    frame = SafeCreateFrame("Frame", "GuildKoSPopupFrame", UIParent, BACKDROP_TEMPLATE)
    if not frame then
        return nil
    end
    frame:SetSize(376, 254)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    frame:SetFrameStrata("DIALOG")
    frame:SetFrameLevel(100)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    frame:Hide()

    ApplyBackdrop(frame, FRAME_BACKDROP, 0.08, 0.09, 0.12, 0.97)

    if type(UISpecialFrames) == "table" then
        local alreadyRegistered = false
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == "GuildKoSPopupFrame" then
                alreadyRegistered = true
                break
            end
        end
        if not alreadyRegistered then
            table.insert(UISpecialFrames, "GuildKoSPopupFrame")
        end
    end

    -- Top accent strip
    local headerAccent = frame:CreateTexture(nil, "ARTWORK")
    headerAccent:SetHeight(2)
    headerAccent:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -36)
    headerAccent:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -36)
    headerAccent:SetColorTexture(0.85, 0.68, 0.18, 0.55)
    frame.headerAccent = headerAccent

    -- Title text
    local titleText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -14)
    titleText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -38, -14)
    titleText:SetJustifyH("LEFT")
    titleText:SetTextColor(1.0, 0.82, 0.0)
    frame.titleText = titleText

    -- Close button
    local closeBtn = SafeCreateFrame("Button", nil, frame, "UIPanelCloseButton")
    if closeBtn.GetWidth and (closeBtn:GetWidth() or 0) <= 0 and closeBtn.SetSize then
        closeBtn:SetSize(24, 24)
    end
    closeBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
    closeBtn:SetScript("OnClick", function()
        frame:Hide()
    end)

    -- Target Label
    local targetHeader = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    targetHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -46)
    targetHeader:SetTextColor(0.78, 0.76, 0.70)
    targetHeader:SetText("Target Player:")
    frame.targetHeader = targetHeader

    -- Read-only target name display (when prefilled or editing)
    local targetDisplayBg = SafeCreateFrame("Frame", nil, frame, BACKDROP_TEMPLATE)
    targetDisplayBg:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -62)
    targetDisplayBg:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -18, -62)
    targetDisplayBg:SetHeight(26)
    ApplyBackdrop(targetDisplayBg, INSET_BACKDROP, 0.04, 0.05, 0.07, 0.90, 0.45, 0.38, 0.22, 0.75)
    frame.targetDisplayBg = targetDisplayBg

    local targetNameText = targetDisplayBg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    targetNameText:SetPoint("LEFT", targetDisplayBg, "LEFT", 10, 0)
    targetNameText:SetPoint("RIGHT", targetDisplayBg, "RIGHT", -10, 0)
    targetNameText:SetJustifyH("LEFT")
    frame.targetNameText = targetNameText

    -- Editable target name input (when no prefillName is provided)
    local nameBoxBg = SafeCreateFrame("Frame", nil, frame, BACKDROP_TEMPLATE)
    nameBoxBg:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -62)
    nameBoxBg:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -18, -62)
    nameBoxBg:SetHeight(26)
    ApplyBackdrop(nameBoxBg, INSET_BACKDROP, 0.03, 0.04, 0.06, 0.95, 0.55, 0.48, 0.30, 0.85)
    frame.nameBoxBg = nameBoxBg

    local nameBox = CreateFrame("EditBox", nil, nameBoxBg)
    nameBox:SetPoint("TOPLEFT", nameBoxBg, "TOPLEFT", 8, -4)
    nameBox:SetPoint("BOTTOMRIGHT", nameBoxBg, "BOTTOMRIGHT", -8, 4)
    ApplyEditBoxFont(nameBox)
    nameBox:SetAutoFocus(false)
    nameBox:SetMaxLetters(64)
    nameBox:SetTextColor(1, 1, 1)
    nameBox:SetScript("OnEscapePressed", function()
        frame:Hide()
    end)
    nameBox:SetScript("OnTabPressed", function()
        frame.reasonBox:SetFocus()
    end)
    nameBox:SetScript("OnEnterPressed", function()
        local currentReason = frame.reasonBox:GetText() or ""
        if currentReason == "" then
            frame.reasonBox:SetFocus()
        else
            SubmitPopup()
        end
    end)
    nameBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if frame.namePlaceholder then
            frame.namePlaceholder:SetShown(text == "")
        end
        SetErrorMessage(nil)
    end)
    frame.nameBox = nameBox

    local namePlaceholder = nameBoxBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    namePlaceholder:SetPoint("LEFT", nameBoxBg, "LEFT", 9, 0)
    namePlaceholder:SetText("Firstname Lastname")
    frame.namePlaceholder = namePlaceholder

    nameBoxBg:EnableMouse(true)
    nameBoxBg:SetScript("OnMouseDown", function()
        nameBox:SetFocus()
    end)

    -- Reason Label
    local reasonHeader = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    reasonHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -98)
    reasonHeader:SetTextColor(0.78, 0.76, 0.70)
    reasonHeader:SetText("Reason (optional):")
    frame.reasonHeader = reasonHeader

    -- Character counter aligned right on reason header row
    local charCountText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    charCountText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -98)
    charCountText:SetJustifyH("RIGHT")
    frame.charCountText = charCountText

    -- Reason inset container
    local reasonBg = SafeCreateFrame("Frame", nil, frame, BACKDROP_TEMPLATE)
    reasonBg:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -114)
    reasonBg:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -18, -114)
    reasonBg:SetHeight(72)
    ApplyBackdrop(reasonBg, INSET_BACKDROP, 0.03, 0.04, 0.06, 0.95, 0.55, 0.48, 0.30, 0.85)
    frame.reasonBg = reasonBg

    local reasonBox = CreateFrame("EditBox", nil, reasonBg)
    reasonBox:SetPoint("TOPLEFT", reasonBg, "TOPLEFT", 8, -7)
    reasonBox:SetPoint("BOTTOMRIGHT", reasonBg, "BOTTOMRIGHT", -8, 7)
    ApplyEditBoxFont(reasonBox)
    reasonBox:SetMultiLine(true)
    reasonBox:SetAutoFocus(false)
    reasonBox:SetMaxLetters(NS.MAX_REASON_LEN or 140)
    reasonBox:SetTextColor(1, 1, 1)
    reasonBox:SetScript("OnEscapePressed", function()
        frame:Hide()
    end)
    reasonBox:SetScript("OnEnterPressed", function()
        SubmitPopup()
    end)
    reasonBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if frame.reasonPlaceholder then
            frame.reasonPlaceholder:SetShown(text == "")
        end
        UpdateCharCounter()
        SetErrorMessage(nil)
    end)
    frame.reasonBox = reasonBox

    local reasonPlaceholder = reasonBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    reasonPlaceholder:SetPoint("TOPLEFT", reasonBg, "TOPLEFT", 9, -8)
    reasonPlaceholder:SetText("e.g. Corpse camped guildies in Stranglethorn Vale")
    frame.reasonPlaceholder = reasonPlaceholder

    reasonBg:EnableMouse(true)
    reasonBg:SetScript("OnMouseDown", function()
        reasonBox:SetFocus()
    end)

    -- Inline error text
    local errorText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    errorText:SetPoint("TOPLEFT", reasonBg, "BOTTOMLEFT", 2, -5)
    errorText:SetPoint("TOPRIGHT", reasonBg, "BOTTOMRIGHT", -2, -5)
    errorText:SetJustifyH("LEFT")
    errorText:SetTextColor(1.0, 0.32, 0.32)
    errorText:Hide()
    frame.errorText = errorText

    -- Buttons
    local confirmBtn = SafeCreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    confirmBtn:SetSize(124, 24)
    confirmBtn:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -18, 16)
    confirmBtn:SetScript("OnClick", function()
        SubmitPopup()
    end)
    frame.confirmBtn = confirmBtn

    local cancelBtn = SafeCreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    cancelBtn:SetSize(90, 24)
    cancelBtn:SetPoint("RIGHT", confirmBtn, "LEFT", -8, 0)
    if cancelBtn.SetText then
        cancelBtn:SetText("Cancel")
    end
    cancelBtn:SetScript("OnClick", function()
        frame:Hide()
    end)
    frame.cancelBtn = cancelBtn

    frame:SetScript("OnHide", function()
        frame.nameBox:ClearFocus()
        frame.reasonBox:ClearFocus()
        SetErrorMessage(nil)
    end)

    return frame
end

function Popup:Init()
    if initialized then
        return
    end
    initialized = true
    EnsureFrame()
end

function Popup:Hide()
    if frame then
        frame:Hide()
    end
end

function Popup:OpenAdd(listType, prefillName, prefillClass)
    if not NS.GetGuildKey or not NS.GetGuildKey() then
        if NS.Print then
            NS.Print("You must be in a guild to add players to GuildKoS.")
        end
        return
    end

    local f = EnsureFrame()
    if not f then
        return
    end
    local resolvedType = (listType == NS.LIST_WATCH) and NS.LIST_WATCH or NS.LIST_KOS
    local normalized = (prefillName and NS.NormalizeName) and NS.NormalizeName(prefillName) or nil

    state.mode = "ADD"
    state.listType = resolvedType
    state.prefillName = normalized
    state.prefillClass = (type(prefillClass) == "string" and prefillClass ~= "") and prefillClass or nil
    state.editEntry = nil

    if resolvedType == NS.LIST_KOS then
        f.titleText:SetText("|cffff4d4dAdd to Guild KoS|r")
        f.headerAccent:SetColorTexture(0.85, 0.22, 0.22, 0.75)
        f.confirmBtn:SetText("Kill on Sight")
    else
        f.titleText:SetText("|cffffcc33Add to Watch List|r")
        f.headerAccent:SetColorTexture(0.85, 0.68, 0.18, 0.75)
        f.confirmBtn:SetText("Add to Watch")
    end

    if normalized and normalized ~= "" then
        f.targetHeader:SetText("Target Player:")
        f.targetNameText:SetText(FormatTargetDisplay(normalized, state.prefillClass, resolvedType))
        f.targetDisplayBg:Show()
        f.nameBoxBg:Hide()
        f.nameBox:SetText("")
    else
        f.targetHeader:SetText("Target Player Name:")
        f.targetDisplayBg:Hide()
        f.nameBoxBg:Show()
        f.nameBox:SetText("")
        f.namePlaceholder:Show()
    end

    f.reasonBox:SetText("")
    f.reasonPlaceholder:Show()
    UpdateCharCounter()
    SetErrorMessage(nil)

    f:Show()
    f:Raise()

    if normalized and normalized ~= "" then
        f.reasonBox:SetFocus()
    else
        f.nameBox:SetFocus()
    end
end

function Popup:OpenEdit(entry)
    if not entry or not entry.name then
        return
    end

    if NS.CanEditEntry and not NS.CanEditEntry(entry) then
        if NS.Print then
            NS.Print("Only the original adder or a guild officer can edit this entry.")
        end
        return
    end

    local f = EnsureFrame()
    if not f then
        return
    end
    local resolvedType = (entry.listType == NS.LIST_WATCH) and NS.LIST_WATCH or NS.LIST_KOS

    state.mode = "EDIT"
    state.listType = resolvedType
    state.prefillName = entry.name
    state.prefillClass = entry.targetClass
    state.editEntry = entry

    if resolvedType == NS.LIST_KOS then
        f.titleText:SetText("|cffff4d4dEdit Guild KoS Entry|r")
        f.headerAccent:SetColorTexture(0.85, 0.22, 0.22, 0.75)
    else
        f.titleText:SetText("|cffffcc33Edit Watch List Entry|r")
        f.headerAccent:SetColorTexture(0.85, 0.68, 0.18, 0.75)
    end

    f.targetHeader:SetText("Target Player:")
    f.targetNameText:SetText(FormatTargetDisplay(entry.name, entry.targetClass, resolvedType))
    f.targetDisplayBg:Show()
    f.nameBoxBg:Hide()
    f.nameBox:SetText("")

    local existingReason = entry.reason or ""
    f.reasonBox:SetText(existingReason)
    f.reasonPlaceholder:SetShown(existingReason == "")
    f.confirmBtn:SetText("Save Changes")

    UpdateCharCounter()
    SetErrorMessage(nil)

    f:Show()
    f:Raise()
    f.reasonBox:SetFocus()
    f.reasonBox:SetCursorPosition(#existingReason)
end
