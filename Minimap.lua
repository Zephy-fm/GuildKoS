local addonName, NS = ...

NS.Minimap = {}
local MinimapBtn = NS.Minimap

local button = nil
local initialized = false
local isDragging = false

local function GetSettingsSafe()
    if NS.DB and NS.DB.GetSettings then
        return NS.DB:GetSettings()
    end
    return nil
end

local function GetMinimapRadius()
    if Minimap and Minimap.GetWidth then
        local ok, w = pcall(Minimap.GetWidth, Minimap)
        if ok and type(w) == "number" and w > 40 then
            return (w / 2) + 5
        end
    end
    return 80
end

local function UpdateFrameLevel(target)
    if not target then
        return
    end
    local minimapLevel = 1
    if Minimap and Minimap.GetFrameLevel then
        local ok, level = pcall(Minimap.GetFrameLevel, Minimap)
        if ok and type(level) == "number" then
            minimapLevel = level
        end
    end
    if target.SetFrameStrata then
        target:SetFrameStrata("MEDIUM")
    end
    if target.SetFrameLevel then
        target:SetFrameLevel(math.max(8, minimapLevel + 5))
    end
end

local function UpdatePosition()
    if not button or not Minimap then
        return
    end
    local settings = GetSettingsSafe()
    local angle = (settings and tonumber(settings.minimapAngle)) or 225
    local rad = math.rad(angle)
    local radius = GetMinimapRadius()
    local x = math.cos(rad) * radius
    local y = math.sin(rad) * radius

    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function OnDragUpdate()
    if not isDragging or not Minimap or not Minimap.GetCenter then
        return
    end
    local okCenter, mx, my = pcall(Minimap.GetCenter, Minimap)
    if not okCenter or not mx or not my then
        return
    end
    local scale = 1
    if Minimap.GetEffectiveScale then
        local okScale, s = pcall(Minimap.GetEffectiveScale, Minimap)
        if okScale and type(s) == "number" and s > 0 then
            scale = s
        end
    end
    local cx, cy = GetCursorPosition()
    cx = cx / scale
    cy = cy / scale

    local angle = math.deg(math.atan2(cy - my, cx - mx))
    if angle < 0 then
        angle = angle + 360
    end

    local settings = GetSettingsSafe()
    if settings then
        settings.minimapAngle = angle
    end
    UpdatePosition()
end

local function ShowTooltip(self)
    if not GameTooltip then
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:ClearLines()

    local version = NS.VERSION or "1.0.0"
    GameTooltip:AddDoubleLine("|cffffd100GuildKoS|r", "|cff999999v" .. version .. "|r")

    local guildKey, guildName = nil, nil
    if NS.GetGuildKey then
        guildKey, guildName = NS.GetGuildKey()
    end

    if guildKey and guildName then
        GameTooltip:AddLine("<" .. guildName .. ">", 0.35, 0.90, 0.45)
        local kosCount, watchCount = 0, 0
        if NS.DB and NS.DB.GetCounts then
            kosCount, watchCount = NS.DB:GetCounts()
        end
        GameTooltip:AddDoubleLine("Kill on Sight:", tostring(kosCount or 0), 1.0, 0.32, 0.32, 1.0, 1.0, 1.0)
        GameTooltip:AddDoubleLine("Watch List:", tostring(watchCount or 0), 0.95, 0.78, 0.18, 1.0, 1.0, 1.0)
    else
        GameTooltip:AddLine("No Guild", 0.70, 0.70, 0.70)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff00ff00Left-click:|r Toggle GuildKoS window", 0.85, 0.85, 0.85)
    GameTooltip:AddLine("|cff00ff00Right-click:|r Open Settings", 0.85, 0.85, 0.85)
    GameTooltip:AddLine("|cff00ff00Drag:|r Move button around minimap", 0.85, 0.85, 0.85)
    GameTooltip:Show()
end

local function EnsureButton()
    if button or not Minimap then
        return button
    end

    local btn = CreateFrame("Button", "GuildKoSMinimapButton", Minimap)
    if not btn then
        return nil
    end

    btn:SetSize(31, 31)
    UpdateFrameLevel(btn)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    if btn.SetHighlightTexture then
        pcall(btn.SetHighlightTexture, btn, "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
    end

    -- Circular dark backdrop inside tracking ring
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(22, 22)
    bg:SetPoint("CENTER", btn, "CENTER", 0, 0)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetVertexColor(0.18, 0.04, 0.04, 0.95)
    btn.bg = bg

    -- Crisp crossed-swords icon, circularly masked when supported
    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    icon:SetTexture("Interface\\Icons\\Ability_DualWield")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn.icon = icon

    if btn.CreateMaskTexture and icon.AddMaskTexture then
        pcall(function()
            local mask = btn:CreateMaskTexture()
            if mask then
                mask:SetSize(20, 20)
                mask:SetPoint("CENTER", icon, "CENTER", 0, 0)
                mask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                icon:AddMaskTexture(mask)
                btn.iconMask = mask
            end
        end)
    end

    -- Classic WoW circular minimap border
    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    btn.border = border

    btn:SetScript("OnMouseDown", function(self)
        self.icon:SetPoint("CENTER", self, "CENTER", 1, -1)
    end)
    btn:SetScript("OnMouseUp", function(self)
        self.icon:SetPoint("CENTER", self, "CENTER", 0, 0)
    end)

    btn:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            if NS.UI and NS.UI.Show then
                NS.UI:Show("settings")
            end
        else
            if NS.UI and NS.UI.Toggle then
                NS.UI:Toggle()
            end
        end
    end)

    btn:SetScript("OnDragStart", function(self)
        isDragging = true
        self:LockHighlight()
        if GameTooltip then
            GameTooltip:Hide()
        end
        self:SetScript("OnUpdate", OnDragUpdate)
    end)

    btn:SetScript("OnDragStop", function(self)
        isDragging = false
        self:UnlockHighlight()
        self:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnEnter", ShowTooltip)
    btn:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    button = btn
    UpdatePosition()
    return button
end

function MinimapBtn:UpdateVisibility()
    if not Minimap then
        return
    end
    local ok, btn = pcall(EnsureButton)
    if not ok or not btn then
        return
    end
    local settings = GetSettingsSafe()
    local shouldShow = (not settings) or (settings.showMinimapButton ~= false)
    if shouldShow then
        UpdateFrameLevel(btn)
        pcall(UpdatePosition)
        btn:Show()
    else
        btn:Hide()
    end
end

function MinimapBtn:Init()
    if initialized then
        return
    end
    initialized = true

    pcall(EnsureButton)
    self:UpdateVisibility()

    if NS.RegisterCallback then
        NS.RegisterCallback("SETTINGS_UPDATED", function()
            MinimapBtn:UpdateVisibility()
        end)
        NS.RegisterCallback("WORLD_STATE_CHANGED", function()
            MinimapBtn:UpdateVisibility()
        end)
    end
end
