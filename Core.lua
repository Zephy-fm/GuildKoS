local addonName, NS = ...

local function ResolveVersion()
    local ver = nil
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        local ok, v = pcall(C_AddOns.GetAddOnMetadata, addonName or "GuildKoS", "Version")
        if ok and type(v) == "string" then
            ver = v
        end
    elseif GetAddOnMetadata then
        local ok, v = pcall(GetAddOnMetadata, addonName or "GuildKoS", "Version")
        if ok and type(v) == "string" then
            ver = v
        end
    end
    if not ver or ver == "" or string.find(ver, "@", 1, true) then
        return "1.0.0"
    end
    return (ver:gsub("^[vV]", ""))
end

-- Shared constants
NS.ADDON_NAME = "GuildKoS"
NS.VERSION = ResolveVersion()
NS.COMM_PREFIX = "GKOS1"
NS.MAX_REASON_LEN = 140
NS.LIST_KOS = "KOS"
NS.LIST_WATCH = "WATCH"
NS.ALERT_PLAYER_COOLDOWN = 300
NS.ALERT_GLOBAL_COOLDOWN = 60
NS.SIGHTING_DURATION = 30
NS.KILL_COOLDOWN = 5
NS.KILL_AGGREGATE_WINDOW = 1.2
NS.KILL_MAX_NAMES = 5
NS.MAX_KILL_HISTORY = 25
NS.KILL_HISTORY_DEDUP_WINDOW = 10

-- Safely check for WoW 16001+ secret values
local function IsSecretValue(value)
    if issecretvalue and issecretvalue(value) then
        return true
    end
    return false
end

NS.IsSecretValue = IsSecretValue

-- Safely register a frame event without throwing on client builds that lack the event
function NS.SafeRegisterEvent(frame, eventName)
    if not frame or type(frame.RegisterEvent) ~= "function" or type(eventName) ~= "string" or eventName == "" then
        return false
    end
    local ok = pcall(frame.RegisterEvent, frame, eventName)
    return ok == true
end

local function CapitalizeWord(word)
    local firstByte = string.byte(word, 1)
    if not firstByte or firstByte >= 128 then
        return word
    end
    local firstChar = string.upper(string.sub(word, 1, 1))
    local rest = string.sub(word, 2):gsub("[A-Z]", string.lower)
    return firstChar .. rest
end

-- Normalize character name:
-- - strips -Realm suffix
-- - trims leading/trailing whitespace
-- - collapses repeated spaces to a single space
-- - capitalizes the first letter of each name part (supports "Firstname Lastname")
function NS.NormalizeName(rawName)
    if rawName == nil or IsSecretValue(rawName) or type(rawName) ~= "string" then
        return nil
    end
    local name = rawName:gsub("^%s+", ""):gsub("%s+$", "")
    name = name:gsub("%-.*$", "")
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    name = name:gsub("%s+", " ")
    if name == "" then
        return nil
    end
    name = name:gsub("%S+", CapitalizeWord)
    return name
end

-- Canonical case-insensitive key for lookups
function NS.NameKey(rawName)
    local normalized = NS.NormalizeName(rawName)
    if not normalized then
        return nil
    end
    return string.lower(normalized)
end

-- Safely read and normalize a unit's full name (supports WoW Forever "Firstname Lastname")
function NS.GetUnitNameNormalized(unit)
    if not unit or type(unit) ~= "string" then
        return nil
    end
    if type(UnitExists) ~= "function" then
        return nil
    end
    local okExists, exists = pcall(UnitExists, unit)
    if not okExists or IsSecretValue(exists) or not exists then
        return nil
    end

    -- Prefer GetUnitName(unit, false): on WoW Forever 16001 it returns the complete
    -- "Firstname Lastname" single string, whereas UnitName(unit) splits first/last
    -- across multiple return values.
    if type(GetUnitName) == "function" then
        local okFull, fullName = pcall(GetUnitName, unit, false)
        if okFull and type(fullName) == "string" and not IsSecretValue(fullName) then
            local norm = NS.NormalizeName(fullName)
            if norm then
                return norm
            end
        end
    end

    if type(UnitName) == "function" then
        local ok, first, second = pcall(UnitName, unit)
        if ok and type(first) == "string" and not IsSecretValue(first) then
            if type(second) == "string" and not IsSecretValue(second) and second ~= "" then
                local okRealm, realm = false, nil
                if type(GetRealmName) == "function" then
                    okRealm, realm = pcall(GetRealmName)
                end
                if not (okRealm and type(realm) == "string" and second == realm) then
                    local combined = NS.NormalizeName(first .. " " .. second)
                    if combined then
                        return combined
                    end
                end
            end
            return NS.NormalizeName(first)
        end
    end

    return nil
end

-- Return current player's normalized name and class file token
function NS.GetPlayerInfo()
    local playerName = NS.GetUnitNameNormalized("player") or ""
    local _, classFile = UnitClass("player")
    return playerName, classFile
end

-- Return current guild database key ("Realm:GuildName") and guild name, or nil, nil
function NS.GetGuildKey()
    if not IsInGuild or not IsInGuild() then
        return nil, nil
    end
    local guildName = GetGuildInfo and GetGuildInfo("player")
    if not guildName or guildName == "" then
        return nil, nil
    end
    local realm = (GetRealmName and GetRealmName()) or "UnknownRealm"
    return realm .. ":" .. guildName, guildName
end

-- Wrap text in class color escape sequence (fallback white)
function NS.ColorByClass(text, classFile)
    local str = tostring(text or "")
    if classFile and classFile ~= "" then
        if C_ClassColor and C_ClassColor.GetClassColor then
            local colorObj = C_ClassColor.GetClassColor(classFile)
            if colorObj then
                if colorObj.WrapTextInColorCode then
                    return colorObj:WrapTextInColorCode(str)
                elseif colorObj.GenerateHexColor then
                    return "|c" .. colorObj:GenerateHexColor() .. str .. "|r"
                end
            end
        end
        if RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile] then
            local c = RAID_CLASS_COLORS[classFile]
            if c.colorStr then
                return "|c" .. c.colorStr .. str .. "|r"
            elseif c.r and c.g and c.b then
                return string.format(
                    "|cff%02x%02x%02x%s|r",
                    math.floor(c.r * 255 + 0.5),
                    math.floor(c.g * 255 + 0.5),
                    math.floor(c.b * 255 + 0.5),
                    str
                )
            end
        end
    end
    return "|cffffffff" .. str .. "|r"
end

-- Format Unix timestamp as relative time string
function NS.FormatRelativeTime(timestamp)
    if not timestamp or type(timestamp) ~= "number" or timestamp <= 0 then
        return "unknown"
    end
    local diff = time() - timestamp
    if diff < 60 then
        return "just now"
    elseif diff < 3600 then
        return string.format("%dm ago", math.floor(diff / 60))
    elseif diff < 86400 then
        return string.format("%dh ago", math.floor(diff / 3600))
    else
        return string.format("%dd ago", math.floor(diff / 86400))
    end
end

-- Format Unix timestamp with absolute date/time and relative time
function NS.FormatKillTimestamp(timestamp)
    local ts = tonumber(timestamp)
    if not ts or ts <= 0 then
        return "unknown"
    end
    local rel = NS.FormatRelativeTime(ts)
    if type(date) == "function" then
        local ok, formatted = pcall(date, "%b %d %H:%M", ts)
        if ok and type(formatted) == "string" and formatted ~= "" then
            return formatted .. " (" .. rel .. ")"
        end
    end
    return rel
end

-- Print a prefixed message to the default chat frame
function NS.Print(msg)
    local formatted = "|cffff4444[GuildKoS]|r " .. tostring(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(formatted)
    else
        print(formatted)
    end
end

-- Return true only when the player is in the open world (not in a BG, arena, or instance)
function NS.IsInOpenWorld()
    if C_PvP and type(C_PvP.IsBattleground) == "function" then
        local ok, isBG = pcall(C_PvP.IsBattleground)
        if ok and isBG then
            return false
        end
    end
    if C_PvP and type(C_PvP.IsArena) == "function" then
        local ok, isArena = pcall(C_PvP.IsArena)
        if ok and isArena then
            return false
        end
    end
    if type(UnitInBattleground) == "function" then
        local ok, inBG = pcall(UnitInBattleground, "player")
        if ok and inBG then
            return false
        end
    end
    if type(IsInInstance) == "function" then
        local ok, inInstance, instanceType = pcall(IsInInstance)
        if ok and (inInstance == true or (instanceType and instanceType ~= "" and instanceType ~= "none")) then
            return false
        end
    end
    return true
end

-- Check whether the local player is a guild leader or officer
function NS.IsPlayerOfficer()
    if not IsInGuild or not IsInGuild() then
        return false
    end
    if IsGuildLeader and IsGuildLeader() then
        return true
    end
    if C_GuildInfo and C_GuildInfo.IsGuildOfficer and C_GuildInfo.IsGuildOfficer() then
        return true
    end
    if CanEditOfficerNote and CanEditOfficerNote() then
        return true
    end
    if CanGuildRemove and CanGuildRemove() then
        return true
    end
    return false
end

-- Check whether guild roster data is currently populated
function NS.IsGuildRosterLoaded()
    if not IsInGuild or not IsInGuild() then
        return false
    end
    if GetNumGuildMembers then
        local total = GetNumGuildMembers()
        return total and total > 0
    end
    return false
end

-- Check whether a named guild member is an officer/GM via roster
function NS.IsGuildMemberOfficer(memberName)
    local targetKey = NS.NameKey(memberName)
    if not targetKey then
        return false
    end

    local playerName = NS.GetPlayerInfo()
    local playerKey = NS.NameKey(playerName)
    if playerKey and targetKey == playerKey then
        return NS.IsPlayerOfficer()
    end

    if not IsInGuild or not IsInGuild() or not GetNumGuildMembers or not GetGuildRosterInfo then
        return false
    end

    local totalMembers = GetNumGuildMembers() or 0
    for i = 1, totalMembers do
        local name, _, rankIndex = GetGuildRosterInfo(i)
        if name and NS.NameKey(name) == targetKey then
            return rankIndex ~= nil and rankIndex <= 1
        end
    end

    return false
end

-- Permission check: only the original adder or a guild officer/GM can edit or remove an entry
function NS.CanEditEntry(entry, actorName)
    if not entry then
        return true
    end

    local adderKey = NS.NameKey(entry.addedBy)
    if actorName == nil then
        local playerName = NS.GetPlayerInfo()
        local playerKey = NS.NameKey(playerName)
        if playerKey and adderKey and playerKey == adderKey then
            return true
        end
        return NS.IsPlayerOfficer()
    end

    local actorKey = NS.NameKey(actorName)
    if actorKey and adderKey and actorKey == adderKey then
        return true
    end
    return NS.IsGuildMemberOfficer(actorName)
end

-- Lightweight callback bus
local callbacks = {}

function NS.RegisterCallback(eventName, fn)
    if type(eventName) ~= "string" or type(fn) ~= "function" then
        return
    end
    local list = callbacks[eventName]
    if not list then
        list = {}
        callbacks[eventName] = list
    end
    for i = 1, #list do
        if list[i] == fn then
            return
        end
    end
    list[#list + 1] = fn
end

function NS.FireCallback(eventName, ...)
    local list = callbacks[eventName]
    if not list or #list == 0 then
        return
    end
    -- Iterate over a shallow copy in case a handler registers new callbacks
    local snapshot = {}
    for i = 1, #list do
        snapshot[i] = list[i]
    end
    for i = 1, #snapshot do
        local ok, err = pcall(snapshot[i], ...)
        if not ok then
            if geterrorhandler then
                geterrorhandler()(err)
            else
                NS.Print("Callback error (" .. tostring(eventName) .. "): " .. tostring(err))
            end
        end
    end
end

-- Request guild roster update safely
local function RequestGuildRosterUpdate()
    if not IsInGuild or not IsInGuild() then
        return
    end
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
    elseif GuildRoster then
        GuildRoster()
    end
end

-- Addon lifecycle frame
local lifecycleFrame = CreateFrame("Frame")
local initialized = false
local initialSyncScheduled = false
local lastGuildKey = nil
local rosterSeen = false

local function ScheduleSync(delay)
    if C_Timer and C_Timer.After then
        C_Timer.After(delay, function()
            if NS.Comm and NS.Comm.RequestSync then
                NS.Comm:RequestSync(false)
            end
        end)
    elseif NS.Comm and NS.Comm.RequestSync then
        NS.Comm:RequestSync(false)
    end
end

NS.SafeRegisterEvent(lifecycleFrame, "ADDON_LOADED")
NS.SafeRegisterEvent(lifecycleFrame, "PLAYER_ENTERING_WORLD")
NS.SafeRegisterEvent(lifecycleFrame, "ZONE_CHANGED_NEW_AREA")
NS.SafeRegisterEvent(lifecycleFrame, "PLAYER_GUILD_UPDATE")
NS.SafeRegisterEvent(lifecycleFrame, "GUILD_ROSTER_UPDATE")

lifecycleFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= addonName and arg1 ~= NS.ADDON_NAME then
            return
        end
        if initialized then
            return
        end
        initialized = true

        local modules = {
            { name = "DB", mod = NS.DB },
            { name = "Commands", mod = NS.Commands },
            { name = "Comm", mod = NS.Comm },
            { name = "Detector", mod = NS.Detector },
            { name = "Tooltip", mod = NS.Tooltip },
            { name = "Popup", mod = NS.Popup },
            { name = "Sightings", mod = NS.Sightings },
            { name = "UI", mod = NS.UI },
            { name = "Minimap", mod = NS.Minimap },
        }
        for i = 1, #modules do
            local entry = modules[i]
            local mod = entry.mod
            if mod and mod.Init then
                local ok, err = pcall(mod.Init, mod)
                if not ok then
                    NS.Print("Init error (" .. entry.name .. "): " .. tostring(err))
                end
            end
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        RequestGuildRosterUpdate()
        lastGuildKey = NS.GetGuildKey()
        NS.FireCallback("LIST_UPDATED")
        NS.FireCallback("WORLD_STATE_CHANGED", NS.IsInOpenWorld())

        if not initialSyncScheduled then
            initialSyncScheduled = true
            local jitterDelay = 2.5 + math.random() * 1.5
            ScheduleSync(jitterDelay)
        end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        NS.FireCallback("WORLD_STATE_CHANGED", NS.IsInOpenWorld())
    elseif event == "PLAYER_GUILD_UPDATE" then
        RequestGuildRosterUpdate()
        local currentGuildKey = NS.GetGuildKey()
        if currentGuildKey ~= lastGuildKey then
            lastGuildKey = currentGuildKey
            if currentGuildKey then
                ScheduleSync(2.0 + math.random())
            end
        end
        NS.FireCallback("LIST_UPDATED")
    elseif event == "GUILD_ROSTER_UPDATE" then
        local currentGuildKey = NS.GetGuildKey()
        if not rosterSeen or currentGuildKey ~= lastGuildKey then
            rosterSeen = true
            lastGuildKey = currentGuildKey
            NS.FireCallback("LIST_UPDATED")
        end
    end
end)
