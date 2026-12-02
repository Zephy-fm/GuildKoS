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
NS.MAX_RECENTLY_SEEN = 50
NS.MAX_KILL_STATS_EVENTS = 50
NS.AGGRESSOR_WINDOW = 15
NS.SOUND_CHANNELS = { "Master", "SFX", "Dialog", "Ambience" }

local VALID_SOUND_CHANNELS = {
    Master = true,
    SFX = true,
    Dialog = true,
    Ambience = true,
}

local BUILTIN_SOUND_DEFS = {
    { name = "Alarm Clock 2", kitKey = "ALARM_CLOCK_WARNING_2", fallback = 12889 },
    { name = "Alarm Clock 3", kitKey = "ALARM_CLOCK_WARNING_3", fallback = 12867 },
    { name = "Auction Open", kitKey = "AUCTION_WINDOW_OPEN", fallback = 5274 },
    { name = "BNet Toast", kitKey = "UI_BNET_TOAST", fallback = 18019 },
    { name = "Group Invite", kitKey = "IG_PLAYER_INVITE", fallback = 880 },
    { name = "Level Up", kitKey = "LEVEL_UP", fallback = 888 },
    { name = "Map Ping", kitKey = "MAP_PING", fallback = 3175 },
    { name = "PvP Enter Queue", kitKey = "PVP_ENTER_QUEUE", fallback = 8458 },
    { name = "PvP Queue Ready", kitKey = "PVP_THROUGH_QUEUE", fallback = 8459 },
    { name = "Quest Complete", kitKey = "IG_QUEST_LIST_COMPLETE", fallback = 878 },
    { name = "Raid Warning", kitKey = "RAID_WARNING", fallback = 8959 },
    { name = "Ready Check", kitKey = "READY_CHECK", fallback = 8960 },
    { name = "Whisper Alert", kitKey = "TELL_MESSAGE", fallback = 3081 },
}

local BUILTIN_SOUND_BY_NAME = {}
for i = 1, #BUILTIN_SOUND_DEFS do
    local def = BUILTIN_SOUND_DEFS[i]
    BUILTIN_SOUND_BY_NAME[def.name] = def
end

local NEUTRAL_SANCTUARY_HUBS = {
    ["gadgetzan"] = true,
    ["booty bay"] = true,
    ["everlook"] = true,
    ["ratchet"] = true,
    ["steamwheedle port"] = true,
    ["light's hope chapel"] = true,
    ["cenarion hold"] = true,
    ["marshal's refuge"] = true,
    ["thorium point"] = true,
    ["area 52"] = true,
    ["mudsprocket"] = true,
    ["shattrath city"] = true,
    ["dalaran"] = true,
    ["moonglade"] = true,
}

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
    local classFile = nil
    if type(UnitClass) == "function" then
        local ok, _, cls = pcall(UnitClass, "player")
        if ok and type(cls) == "string" and not IsSecretValue(cls) then
            classFile = cls
        end
    end
    return playerName, classFile
end

-- Return current guild database key ("Realm:GuildName") and guild name, or nil, nil
function NS.GetGuildKey()
    if not IsInGuild or not IsInGuild() then
        return nil, nil
    end
    if type(GetGuildInfo) ~= "function" then
        return nil, nil
    end
    local okGuild, guildName = pcall(GetGuildInfo, "player")
    if not okGuild or IsSecretValue(guildName) or type(guildName) ~= "string" or guildName == "" then
        return nil, nil
    end
    local realm = "UnknownRealm"
    if type(GetRealmName) == "function" then
        local okRealm, r = pcall(GetRealmName)
        if okRealm and not IsSecretValue(r) and type(r) == "string" and r ~= "" then
            realm = r
        end
    end
    return realm .. ":" .. guildName, guildName
end

-- Return personal local database scope key ("Realm:Faction")
function NS.GetPersonalScopeKey()
    local realm = "UnknownRealm"
    if type(GetRealmName) == "function" then
        local okRealm, r = pcall(GetRealmName)
        if okRealm and not IsSecretValue(r) and type(r) == "string" and r ~= "" then
            realm = r
        end
    end
    local faction = (NS.GetPlayerFaction and NS.GetPlayerFaction()) or "Unknown"
    return realm .. ":" .. faction
end

-- Format encounter scale label ("1v1", "3v1", "RAIDv1", "RAIDvRAID") and 3-tier color code
function NS.FormatScaleLabel(allyCount, enemyCount)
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

local function ResolveBuiltInSoundId(def)
    if type(SOUNDKIT) == "table" and def and def.kitKey then
        local id = SOUNDKIT[def.kitKey]
        if type(id) == "number" then
            return id
        end
    end
    return def and def.fallback or 8959
end

local function GetSharedMedia()
    if not LibStub then
        return nil
    end
    local ok, lsm = pcall(LibStub, "LibSharedMedia-3.0", true)
    if ok and type(lsm) == "table" then
        return lsm
    end
    if type(LibStub) == "table" and type(LibStub.GetLibrary) == "function" then
        local ok2, lsm2 = pcall(LibStub.GetLibrary, LibStub, "LibSharedMedia-3.0", true)
        if ok2 and type(lsm2) == "table" then
            return lsm2
        end
    end
    return nil
end

local function CompareSoundsByName(a, b)
    local la = string.lower(a.name or "")
    local lb = string.lower(b.name or "")
    if la ~= lb then
        return la < lb
    end
    return (a.name or "") < (b.name or "")
end

-- Return list of available sounds: built-in Blizzard sounds (A-Z), then optional LibSharedMedia-3.0 sounds (A-Z)
function NS.GetAvailableSounds()
    local sounds = {}
    local seen = {}

    for i = 1, #BUILTIN_SOUND_DEFS do
        local def = BUILTIN_SOUND_DEFS[i]
        sounds[#sounds + 1] = {
            name = def.name,
            kind = "kit",
            value = ResolveBuiltInSoundId(def),
            source = "Blizzard",
        }
        seen[def.name] = true
    end
    table.sort(sounds, CompareSoundsByName)

    local lsm = GetSharedMedia()
    if lsm then
        local sharedSounds = {}
        local usedHash = false

        if type(lsm.HashTable) == "function" then
            local okHash, hash = pcall(lsm.HashTable, lsm, "sound")
            if okHash and type(hash) == "table" then
                usedHash = true
                for name, val in pairs(hash) do
                    if type(name) == "string" and name ~= "" and not IsSecretValue(name) and not seen[name]
                        and val ~= nil and not IsSecretValue(val) then
                        if type(val) == "number" then
                            sharedSounds[#sharedSounds + 1] = {
                                name = name,
                                kind = "kit",
                                value = val,
                                source = "SharedMedia",
                            }
                            seen[name] = true
                        elseif type(val) == "string" and val ~= "" then
                            sharedSounds[#sharedSounds + 1] = {
                                name = name,
                                kind = "file",
                                value = val,
                                source = "SharedMedia",
                            }
                            seen[name] = true
                        end
                    end
                end
            end
        end

        if not usedHash and type(lsm.List) == "function" and type(lsm.Fetch) == "function" then
            local okList, list = pcall(lsm.List, lsm, "sound")
            if okList and type(list) == "table" then
                for i = 1, #list do
                    local name = list[i]
                    if type(name) == "string" and name ~= "" and not IsSecretValue(name) and not seen[name] then
                        local okFetch, val = pcall(lsm.Fetch, lsm, "sound", name, true)
                        if okFetch and val ~= nil and not IsSecretValue(val) then
                            if type(val) == "number" then
                                sharedSounds[#sharedSounds + 1] = {
                                    name = name,
                                    kind = "kit",
                                    value = val,
                                    source = "SharedMedia",
                                }
                                seen[name] = true
                            elseif type(val) == "string" and val ~= "" then
                                sharedSounds[#sharedSounds + 1] = {
                                    name = name,
                                    kind = "file",
                                    value = val,
                                    source = "SharedMedia",
                                }
                                seen[name] = true
                            end
                        end
                    end
                end
            end
        end

        table.sort(sharedSounds, CompareSoundsByName)
        for i = 1, #sharedSounds do
            sounds[#sounds + 1] = sharedSounds[i]
        end
    end

    return sounds
end

-- Play a configured built-in or optional LibSharedMedia-3.0 sound on a validated channel
function NS.PlayConfiguredSound(soundName, channel)
    local ch = "Master"
    if type(channel) == "string" and not IsSecretValue(channel) and VALID_SOUND_CHANNELS[channel] then
        ch = channel
    end

    if type(soundName) == "string" and soundName ~= "" and not IsSecretValue(soundName) then
        local builtIn = BUILTIN_SOUND_BY_NAME[soundName]
        if builtIn then
            local soundId = ResolveBuiltInSoundId(builtIn)
            if type(PlaySound) == "function" then
                local ok = pcall(PlaySound, soundId, ch)
                return ok == true
            end
            return false
        end

        local lsm = GetSharedMedia()
        if lsm and type(lsm.Fetch) == "function" then
            local okFetch, mediaVal = pcall(lsm.Fetch, lsm, "sound", soundName, true)
            if okFetch and mediaVal ~= nil and not IsSecretValue(mediaVal) then
                if type(mediaVal) == "number" then
                    if type(PlaySound) == "function" then
                        local ok = pcall(PlaySound, mediaVal, ch)
                        return ok == true
                    end
                    return false
                elseif type(mediaVal) == "string" and mediaVal ~= "" then
                    if type(PlaySoundFile) == "function" then
                        local ok = pcall(PlaySoundFile, mediaVal, ch)
                        return ok == true
                    end
                    return false
                end
            end
        end
    end

    local fallbackId = ResolveBuiltInSoundId(BUILTIN_SOUND_BY_NAME["Raid Warning"])
    if type(PlaySound) == "function" then
        local ok = pcall(PlaySound, fallbackId, ch)
        return ok == true
    end
    return false
end

local function MatchesNeutralHubText(fn)
    if type(fn) ~= "function" then
        return false
    end
    local ok, text = pcall(fn)
    if not ok or type(text) ~= "string" or IsSecretValue(text) then
        return false
    end
    local cleaned = text:gsub("^%s+", ""):gsub("%s+$", "")
    if cleaned == "" then
        return false
    end
    return NEUTRAL_SANCTUARY_HUBS[string.lower(cleaned)] == true
end

-- Return true if the player is in a sanctuary zone or known neutral hub
function NS.IsInSanctuaryOrNeutralHub()
    if type(GetZonePVPInfo) == "function" then
        local ok, pvpType = pcall(GetZonePVPInfo)
        if ok and type(pvpType) == "string" and not IsSecretValue(pvpType) then
            if string.lower(pvpType) == "sanctuary" then
                return true
            end
        end
    elseif C_PvP and type(C_PvP.GetZonePVPInfo) == "function" then
        local ok, pvpType = pcall(C_PvP.GetZonePVPInfo)
        if ok and type(pvpType) == "string" and not IsSecretValue(pvpType) then
            if string.lower(pvpType) == "sanctuary" then
                return true
            end
        end
    end

    if MatchesNeutralHubText(GetSubZoneText)
        or MatchesNeutralHubText(GetMinimapZoneText)
        or MatchesNeutralHubText(GetZoneText) then
        return true
    end

    return false
end

-- Normalize faction string to canonical "Alliance" or "Horde" (or nil)
function NS.NormalizeFaction(raw)
    if raw == nil or IsSecretValue(raw) or type(raw) ~= "string" then
        return nil
    end
    local cleaned = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if cleaned == "" then
        return nil
    end
    local lower = string.lower(cleaned)
    if lower == "alliance" or lower == "a" then
        return "Alliance"
    elseif lower == "horde" or lower == "h" then
        return "Horde"
    end
    return nil
end

-- Safely read local player's faction ("Alliance", "Horde", or nil)
function NS.GetPlayerFaction()
    if type(UnitFactionGroup) ~= "function" then
        return nil
    end
    local ok, faction = pcall(UnitFactionGroup, "player")
    if not ok or IsSecretValue(faction) or type(faction) ~= "string" then
        return nil
    end
    return NS.NormalizeFaction(faction)
end

-- Return the opposing faction of the local player ("Horde" for Alliance, "Alliance" for Horde, else nil)
function NS.GetEnemyFaction()
    local playerFaction = NS.GetPlayerFaction()
    if playerFaction == "Alliance" then
        return "Horde"
    elseif playerFaction == "Horde" then
        return "Alliance"
    end
    return nil
end

-- Safely read a unit's faction ("Alliance", "Horde", or nil)
function NS.GetUnitFaction(unit)
    if type(unit) ~= "string" or unit == "" or IsSecretValue(unit) then
        return nil
    end
    if type(UnitExists) ~= "function" or type(UnitFactionGroup) ~= "function" then
        return nil
    end
    local okExists, exists = pcall(UnitExists, unit)
    if not okExists or IsSecretValue(exists) or not exists then
        return nil
    end
    local okFaction, faction = pcall(UnitFactionGroup, unit)
    if not okFaction or IsSecretValue(faction) or type(faction) ~= "string" then
        return nil
    end
    return NS.NormalizeFaction(faction)
end

-- Return classic faction banner texture path and texcoords (or nil)
function NS.GetFactionIcon(faction)
    local norm = NS.NormalizeFaction(faction)
    if norm == "Alliance" then
        return "Interface\\Icons\\INV_BannerPVP_02", 0.08, 0.92, 0.08, 0.92
    elseif norm == "Horde" then
        return "Interface\\Icons\\INV_BannerPVP_01", 0.08, 0.92, 0.08, 0.92
    end
    return nil
end

-- Return faction name wrapped in faction color escape sequence (or nil)
function NS.FormatFactionColored(faction)
    local norm = NS.NormalizeFaction(faction)
    if norm == "Alliance" then
        return "|cff3b82f6Alliance|r"
    elseif norm == "Horde" then
        return "|cffff4040Horde|r"
    end
    return nil
end

-- Determine whether a unit belongs to the player's faction: true (same), false (enemy), nil (indeterminate)
function NS.IsUnitSameFaction(unit)
    if type(unit) ~= "string" or unit == "" then
        return nil
    end
    if type(UnitExists) ~= "function" then
        return nil
    end
    local okExists, exists = pcall(UnitExists, unit)
    if not okExists or IsSecretValue(exists) or not exists then
        return nil
    end

    local friendResult = nil
    if type(UnitIsFriend) == "function" then
        local okFriend, isFriend = pcall(UnitIsFriend, "player", unit)
        if okFriend and not IsSecretValue(isFriend) then
            if isFriend == true or isFriend == 1 then
                return true
            elseif isFriend == false then
                friendResult = false
            end
        end
    end

    if type(UnitFactionGroup) == "function" then
        local okPlayer, playerFaction = pcall(UnitFactionGroup, "player")
        local okUnit, unitFaction = pcall(UnitFactionGroup, unit)
        if okPlayer and okUnit
            and type(playerFaction) == "string" and playerFaction ~= "" and not IsSecretValue(playerFaction)
            and type(unitFaction) == "string" and unitFaction ~= "" and not IsSecretValue(unitFaction) then
            return playerFaction == unitFaction
        end
    end

    return friendResult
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
        NS.FireCallback("RECENTLY_SEEN_UPDATED")
        NS.FireCallback("KILL_STATS_UPDATED")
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
