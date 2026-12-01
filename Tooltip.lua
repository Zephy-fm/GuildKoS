local addonName, NS = ...

NS.Tooltip = {}
local Tooltip = NS.Tooltip

local initialized = false
local renderedTooltips = setmetatable({}, { __mode = "k" })
local clearHooked = setmetatable({}, { __mode = "k" })

local function IsSecret(value)
    return type(issecretvalue) == "function" and issecretvalue(value)
end

local function ClearRenderFlag(tooltip)
    if tooltip then
        renderedTooltips[tooltip] = nil
    end
end

local function EnsureClearHooks(tooltip)
    if not tooltip or clearHooked[tooltip] or type(tooltip.HookScript) ~= "function" then
        return
    end
    clearHooked[tooltip] = true

    if type(tooltip.HasScript) ~= "function" or tooltip:HasScript("OnTooltipCleared") then
        pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", ClearRenderFlag)
    end
    if type(tooltip.HasScript) ~= "function" or tooltip:HasScript("OnHide") then
        pcall(tooltip.HookScript, tooltip, "OnHide", ClearRenderFlag)
    end
end

local function OnTooltipUnit(tooltip, isLegacy)
    if NS.IsInOpenWorld and not NS.IsInOpenWorld() then
        return
    end
    if not GameTooltip or tooltip ~= GameTooltip then
        return
    end
    if type(tooltip.IsForbidden) == "function" then
        local okForbidden, forbidden = pcall(tooltip.IsForbidden, tooltip)
        if not okForbidden or forbidden then
            return
        end
    end
    if type(tooltip.GetUnit) ~= "function" or type(tooltip.AddLine) ~= "function" then
        return
    end
    if not (NS.DB and NS.DB.GetEntry) then
        return
    end

    if isLegacy then
        EnsureClearHooks(tooltip)
        if renderedTooltips[tooltip] then
            return
        end
    end

    local okUnit, rawName, unit = pcall(tooltip.GetUnit, tooltip)
    if not okUnit or IsSecret(unit) or type(unit) ~= "string" or unit == "" then
        return
    end

    if NS.Detector and NS.Detector.CheckUnit then
        pcall(NS.Detector.CheckUnit, NS.Detector, unit)
    end

    if type(UnitExists) ~= "function" or type(UnitIsPlayer) ~= "function" then
        return
    end

    local okExists, exists = pcall(UnitExists, unit)
    if not okExists or IsSecret(exists) or not exists then
        return
    end

    local okPlayer, isPlayer = pcall(UnitIsPlayer, unit)
    if not okPlayer or IsSecret(isPlayer) or not isPlayer then
        return
    end

    local normName = nil
    if NS.GetUnitNameNormalized then
        local okNorm, value = pcall(NS.GetUnitNameNormalized, unit)
        if okNorm and type(value) == "string" and not IsSecret(value) then
            normName = value
        end
    elseif type(GetUnitName) == "function" then
        local okFull, fullName = pcall(GetUnitName, unit, false)
        if okFull and type(fullName) == "string" and not IsSecret(fullName) then
            normName = NS.NormalizeName(fullName)
        end
    elseif type(UnitName) == "function" then
        local okName, unitName = pcall(UnitName, unit)
        if okName and type(unitName) == "string" and not IsSecret(unitName) then
            normName = NS.NormalizeName(unitName)
        end
    end
    if not normName and type(rawName) == "string" and not IsSecret(rawName) then
        normName = NS.NormalizeName(rawName)
    end
    if not normName then
        return
    end

    local entry = NS.DB:GetEntry(normName)
    if not entry then
        return
    end

    if type(UnitClass) == "function" then
        local okClass, _, classFile = pcall(UnitClass, unit)
        if okClass and type(classFile) == "string" and not IsSecret(classFile) and classFile ~= "" then
            if NS.DB.UpdateTargetClass then
                NS.DB:UpdateTargetClass(entry.key, classFile)
            end
        end
    end

    if NS.GetUnitFaction and NS.DB.UpdateTargetFaction then
        local okFaction, unitFaction = pcall(NS.GetUnitFaction, unit)
        if okFaction and type(unitFaction) == "string" and not IsSecret(unitFaction) and unitFaction ~= "" then
            NS.DB:UpdateTargetFaction(entry.key, unitFaction)
        end
    end

    if isLegacy then
        renderedTooltips[tooltip] = true
    end

    tooltip:AddLine(" ")

    if entry.listType == NS.LIST_KOS then
        tooltip:AddLine("Kill on Sight:", 1.0, 0.2, 0.2)
    else
        tooltip:AddLine("Watched:", 0.85, 0.65, 0.0)
    end

    local adderColored = NS.ColorByClass(entry.addedBy or "Unknown", entry.addedByClass)
    local reasonText = (entry.reason and entry.reason ~= "") and entry.reason or "No reason given"
    tooltip:AddLine(string.format("%s (%s)", reasonText, adderColored), 1, 1, 1, true)

    if isLegacy and type(tooltip.Show) == "function" then
        pcall(tooltip.Show, tooltip)
    end
end

function Tooltip:Init()
    if initialized then
        return
    end
    initialized = true

    if TooltipDataProcessor and type(TooltipDataProcessor.AddTooltipPostCall) == "function"
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
            OnTooltipUnit(tooltip, false)
        end)
    elseif GameTooltip and type(GameTooltip.HookScript) == "function" then
        if type(GameTooltip.HasScript) ~= "function" or GameTooltip:HasScript("OnTooltipSetUnit") then
            pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(tooltip)
                OnTooltipUnit(tooltip, true)
            end)
        end
    end
end
