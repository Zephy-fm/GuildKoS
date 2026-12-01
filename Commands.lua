local _, NS = ...

NS.Commands = {}

local function PrintHelp()
    NS.Print("Commands (v" .. NS.VERSION .. "):")
    NS.Print("  |cffffd100/gkos|r - Toggle the GuildKoS window")
    NS.Print("  |cffffd100/gkos help|r - Show this command list")
    NS.Print("  |cffffd100/gkos add|r - Add your current enemy player target to Kill on Sight")
    NS.Print("  |cffffd100/gkos add <Firstname Lastname>|r - Add a player by name to Kill on Sight")
    NS.Print("  |cffffd100/gkos watch|r - Add your current player target (any faction) to Watch List")
    NS.Print("  |cffffd100/gkos watch <Firstname Lastname>|r - Add a player by name to Watch List")
    NS.Print("  |cffffd100/gkos reset|r - Reset Recent Sightings window position")
end

local function SafeUnitBool(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, ...)
    if not ok or NS.IsSecretValue(result) then
        return false
    end
    return result == true or result == 1
end

local function SafeUnitClass(unit)
    if type(UnitClass) ~= "function" then
        return nil
    end
    local ok, _, classFile = pcall(UnitClass, unit)
    if not ok or type(classFile) ~= "string" or NS.IsSecretValue(classFile) then
        return nil
    end
    return classFile
end

local function OpenPopup(listType, name, classFile, faction)
    if NS.Popup and NS.Popup.OpenAdd then
        NS.Popup:OpenAdd(listType, name, classFile, faction)
    else
        NS.Print("Popup UI is not available.")
    end
end

local function HandleAdd(arg)
    if not IsInGuild or not IsInGuild() then
        NS.Print("You must be in a guild to add players to GuildKoS.")
        return
    end

    if arg and arg ~= "" then
        local name = NS.NormalizeName(arg)
        if not name then
            NS.Print("Please provide a valid player name: /gkos add <Firstname Lastname>")
            return
        end
        local enemyFaction = NS.GetEnemyFaction and NS.GetEnemyFaction() or nil
        OpenPopup(NS.LIST_KOS, name, nil, enemyFaction)
        return
    end

    -- Target-based add: must exist, be a player, and be enemy faction (not friendly)
    if not SafeUnitBool(UnitExists, "target") then
        NS.Print("No target selected. Target an enemy player or use: /gkos add <Firstname Lastname>")
        return
    end
    if not SafeUnitBool(UnitIsPlayer, "target") then
        NS.Print("Your target must be a player to add to Kill on Sight.")
        return
    end

    if NS.IsUnitSameFaction("target") ~= false then
        NS.Print("Kill on Sight targets must be enemy faction players. Use /gkos watch for same-faction players.")
        return
    end

    local targetName = NS.GetUnitNameNormalized("target")
    if not targetName then
        NS.Print("Could not read target's name.")
        return
    end
    local targetClass = SafeUnitClass("target")
    local targetFaction = (NS.GetUnitFaction and NS.GetUnitFaction("target"))
        or (NS.GetEnemyFaction and NS.GetEnemyFaction())
        or nil
    OpenPopup(NS.LIST_KOS, targetName, targetClass, targetFaction)
end

local function HandleWatch(arg)
    if not IsInGuild or not IsInGuild() then
        NS.Print("You must be in a guild to add players to the Watch List.")
        return
    end

    if arg and arg ~= "" then
        local name = NS.NormalizeName(arg)
        if not name then
            NS.Print("Please provide a valid player name: /gkos watch <Firstname Lastname>")
            return
        end
        OpenPopup(NS.LIST_WATCH, name, nil, nil)
        return
    end

    -- Target-based watch: must exist and be a player (any faction allowed)
    if not SafeUnitBool(UnitExists, "target") then
        NS.Print("No target selected. Target a player or use: /gkos watch <Firstname Lastname>")
        return
    end
    if not SafeUnitBool(UnitIsPlayer, "target") then
        NS.Print("Your target must be a player to add to the Watch List.")
        return
    end

    local targetName = NS.GetUnitNameNormalized("target")
    if not targetName then
        NS.Print("Could not read target's name.")
        return
    end
    local targetClass = SafeUnitClass("target")
    local targetFaction = NS.GetUnitFaction and NS.GetUnitFaction("target") or nil
    OpenPopup(NS.LIST_WATCH, targetName, targetClass, targetFaction)
end

local function HandleReset()
    if NS.DB and NS.DB.GetSettings then
        local settings = NS.DB:GetSettings()
        if settings then
            settings.sightingsPos = nil
        end
    end
    if NS.Sightings and NS.Sightings.ResetPosition then
        NS.Sightings:ResetPosition()
    else
        NS.Print("Recent Sightings window position reset to default.")
    end
end

local function HandleSlashCommand(msg)
    local trimmed = tostring(msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then
        if NS.UI and NS.UI.Toggle then
            NS.UI:Toggle()
        end
        return
    end

    local cmd, rest = trimmed:match("^(%S+)%s*(.-)$")
    cmd = cmd and string.lower(cmd) or ""
    rest = rest and rest:gsub("^%s+", ""):gsub("%s+$", "") or ""

    if cmd == "help" then
        PrintHelp()
    elseif cmd == "add" then
        HandleAdd(rest)
    elseif cmd == "watch" then
        HandleWatch(rest)
    elseif cmd == "reset" then
        HandleReset()
    else
        NS.Print("Unknown command '" .. cmd .. "'. Type |cffffd100/gkos help|r for available commands.")
    end
end

function NS.Commands:Init()
    SLASH_GUILDKOS1 = "/gkos"
    SlashCmdList["GUILDKOS"] = HandleSlashCommand
end
