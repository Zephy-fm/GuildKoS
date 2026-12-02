local _, NS = ...

NS.DB = {}

local TOMBSTONE_TTL = 30 * 24 * 60 * 60 -- 30 days in seconds
local MAX_ZONE_LEN = 32
local MAX_GUILD_LEN = 48
local MAX_STORED_ALLIES = 4
local MAX_DEATH_ATTACKERS = 5
local RECENT_NOTIFY_INTERVAL = 5
local DEATH_DEDUP_WINDOW = 5

local lastRecentNotifyAt = {}

local DEFAULT_SETTINGS = {
    showRecentSightings = false,
    showWatchedInSightings = false,
    showSameFactionWatchInSightings = false,
    autoHideSightingsEmpty = false,
    lockSightings = false,
    kosAlertEnabled = true,
    muteKosInSanctuary = false,
    kosAlertSound = true,
    kosSoundName = "Raid Warning",
    kosSoundChannel = "Master",
    watchAlertEnabled = false,
    watchAlertSameFaction = false,
    muteWatchInSanctuary = false,
    watchAlertSound = false,
    watchSoundName = "Map Ping",
    watchSoundChannel = "Master",
    notifyGroupWatch = true,
    showKillAnnouncements = true,
    showMinimapButton = true,
    minimapAngle = 225,
    sightingsPos = nil,
    mainFramePos = nil,
    mainFrameSize = nil,
    listSortMode = "newest",
    recentSortMode = "recent",
    killStatsSortMode = "recent",
}

local function EnsureDBStructure()
    if type(GuildKoSDB) ~= "table" then
        GuildKoSDB = {}
    end
    if type(GuildKoSDB.settings) ~= "table" then
        GuildKoSDB.settings = {}
    end
    for k, v in pairs(DEFAULT_SETTINGS) do
        if GuildKoSDB.settings[k] == nil then
            GuildKoSDB.settings[k] = v
        end
    end
    if type(GuildKoSDB.guilds) ~= "table" then
        GuildKoSDB.guilds = {}
    end
    if type(GuildKoSDB.recentlySeen) ~= "table" then
        GuildKoSDB.recentlySeen = {}
    end
    if type(GuildKoSDB.killStats) ~= "table" then
        GuildKoSDB.killStats = {}
    end
end

local function PruneOldTombstones()
    local now = time()
    for _, guildData in pairs(GuildKoSDB.guilds) do
        if type(guildData) == "table" and type(guildData.entries) == "table" then
            for key, entry in pairs(guildData.entries) do
                if type(entry) ~= "table" then
                    guildData.entries[key] = nil
                elseif entry.deleted then
                    local deletedAt = tonumber(entry.deletedAt) or tonumber(entry.updatedAt) or 0
                    if deletedAt > 0 and (now - deletedAt) > TOMBSTONE_TTL then
                        guildData.entries[key] = nil
                    end
                end
            end
        end
    end
end

local function SanitizeReason(rawReason)
    if type(rawReason) ~= "string" then
        return ""
    end
    local cleaned = rawReason:gsub("[\r\n\t]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    if #cleaned > NS.MAX_REASON_LEN then
        cleaned = cleaned:sub(1, NS.MAX_REASON_LEN)
    end
    return cleaned
end

local function TrimUTF8(str, maxBytes)
    if #str <= maxBytes then
        return str
    end
    local cut = maxBytes
    while cut > 0 do
        local nextByte = string.byte(str, cut + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then
            break
        end
        cut = cut - 1
    end
    return string.sub(str, 1, cut)
end

local function SanitizeZone(rawZone)
    if type(rawZone) ~= "string" or NS.IsSecretValue(rawZone) then
        return nil
    end
    local cleaned = rawZone:gsub("[\r\n\t]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    if #cleaned > MAX_ZONE_LEN then
        cleaned = TrimUTF8(cleaned, MAX_ZONE_LEN)
        cleaned = cleaned:gsub("%s+$", "")
    end
    if cleaned == "" then
        return nil
    end
    return cleaned
end

local function SanitizeClassFile(rawClass)
    if type(rawClass) ~= "string" or NS.IsSecretValue(rawClass) then
        return nil
    end
    local cleaned = rawClass:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    if cleaned == "" or #cleaned > 20 or not cleaned:match("^[A-Z]+$") then
        return nil
    end
    return cleaned
end

local function SanitizeGuildName(rawGuild)
    if type(rawGuild) ~= "string" or NS.IsSecretValue(rawGuild) then
        return nil
    end
    local cleaned = rawGuild:gsub("[\r\n\t]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    if #cleaned > MAX_GUILD_LEN then
        cleaned = TrimUTF8(cleaned, MAX_GUILD_LEN)
        cleaned = cleaned:gsub("%s+$", "")
    end
    if cleaned == "" then
        return nil
    end
    return cleaned
end

local function SanitizeLevel(rawLevel)
    if rawLevel == nil or NS.IsSecretValue(rawLevel) then
        return nil
    end
    local lvl = tonumber(rawLevel)
    if not lvl or lvl <= 0 then
        return nil
    end
    return math.floor(lvl)
end

local function GetPersonalScopeKey()
    if NS.GetPersonalScopeKey then
        return NS.GetPersonalScopeKey()
    end
    return "UnknownRealm:Unknown"
end

local function GetRecentlySeenScopeDB()
    EnsureDBStructure()
    local scopeKey = GetPersonalScopeKey()
    local scope = GuildKoSDB.recentlySeen[scopeKey]
    if type(scope) ~= "table" then
        scope = {}
        GuildKoSDB.recentlySeen[scopeKey] = scope
    end
    return scope, scopeKey
end

local function GetKillStatsScopeDB()
    EnsureDBStructure()
    local scopeKey = GetPersonalScopeKey()
    local scope = GuildKoSDB.killStats[scopeKey]
    if type(scope) ~= "table" then
        scope = {
            entries = {},
            totalDeaths = 0,
            lastDeathAt = 0,
        }
        GuildKoSDB.killStats[scopeKey] = scope
    else
        if type(scope.entries) ~= "table" then
            scope.entries = {}
        end
        if type(scope.totalDeaths) ~= "number" then
            scope.totalDeaths = tonumber(scope.totalDeaths) or 0
        end
        if type(scope.lastDeathAt) ~= "number" then
            scope.lastDeathAt = tonumber(scope.lastDeathAt) or 0
        end
    end
    return scope, scopeKey
end

local function UpsertKillStatsPlayerEntry(scope, info, ts)
    local name = NS.NormalizeName(info.name)
    local key = NS.NameKey(name)
    if not name or not key then
        return nil, false
    end

    local targetClass = SanitizeClassFile(info.targetClass or info.classFile)
    local targetFaction = NS.NormalizeFaction and NS.NormalizeFaction(info.targetFaction) or nil
    local guildName = SanitizeGuildName(info.guildName)

    local entry = scope.entries[key]
    local metaChanged = false
    if type(entry) == "table" then
        entry.key = key
        if entry.name ~= name then
            entry.name = name
            metaChanged = true
        end
        if targetClass and entry.targetClass ~= targetClass then
            entry.targetClass = targetClass
            metaChanged = true
        end
        if targetFaction and entry.targetFaction ~= targetFaction then
            entry.targetFaction = targetFaction
            metaChanged = true
        end
        if guildName and entry.guildName ~= guildName then
            entry.guildName = guildName
            metaChanged = true
        end
        entry.wins = tonumber(entry.wins) or 0
        entry.losses = tonumber(entry.losses) or 0
        entry.lastEventAt = tonumber(entry.lastEventAt) or 0
        if type(entry.events) ~= "table" then
            entry.events = {}
        end
    else
        entry = {
            key = key,
            name = name,
            targetClass = targetClass,
            targetFaction = targetFaction,
            guildName = guildName,
            wins = 0,
            losses = 0,
            lastEventAt = ts,
            events = {},
        }
        scope.entries[key] = entry
        metaChanged = true
    end

    return entry, metaChanged
end

local function CopyParticipants(list)
    local copy = {}
    for i = 1, #list do
        copy[i] = {
            name = list[i].name,
            classFile = list[i].classFile,
        }
    end
    return copy
end

function NS.DB:Init()
    EnsureDBStructure()
    PruneOldTombstones()
end

function NS.DB:GetSettings()
    EnsureDBStructure()
    return GuildKoSDB.settings
end

function NS.DB:GetGuildDB()
    EnsureDBStructure()
    local guildKey = NS.GetGuildKey()
    if not guildKey then
        return nil
    end
    local gdb = GuildKoSDB.guilds[guildKey]
    if type(gdb) ~= "table" then
        gdb = { entries = {} }
        GuildKoSDB.guilds[guildKey] = gdb
    elseif type(gdb.entries) ~= "table" then
        gdb.entries = {}
    end
    return gdb
end

local function EnsureEntryFaction(entry)
    if type(entry) ~= "table" or entry.deleted then
        return entry
    end
    local norm = NS.NormalizeFaction and NS.NormalizeFaction(entry.targetFaction) or nil
    if norm then
        entry.targetFaction = norm
    elseif entry.listType == NS.LIST_KOS and NS.GetEnemyFaction then
        local enemy = NS.GetEnemyFaction()
        if enemy then
            entry.targetFaction = enemy
        end
    end
    return entry
end

function NS.DB:GetEntry(nameOrKey)
    local key = NS.NameKey(nameOrKey)
    if not key then
        return nil
    end
    local gdb = self:GetGuildDB()
    if not gdb then
        return nil
    end
    local entry = gdb.entries[key]
    if entry and not entry.deleted then
        return EnsureEntryFaction(entry)
    end
    return nil
end

function NS.DB:GetRawEntry(nameOrKey)
    local key = NS.NameKey(nameOrKey)
    if not key then
        return nil
    end
    local gdb = self:GetGuildDB()
    if not gdb then
        return nil
    end
    return gdb.entries[key]
end

function NS.DB:GetAllRawEntries()
    local gdb = self:GetGuildDB()
    if not gdb then
        return {}
    end
    return gdb.entries
end

function NS.DB:GetAllEntries(listType)
    local results = {}
    local gdb = self:GetGuildDB()
    if not gdb then
        return results
    end

    for _, entry in pairs(gdb.entries) do
        if entry and not entry.deleted then
            if not listType or entry.listType == listType then
                EnsureEntryFaction(entry)
                results[#results + 1] = entry
            end
        end
    end

    table.sort(results, function(a, b)
        local ta = a.updatedAt or a.addedAt or 0
        local tb = b.updatedAt or b.addedAt or 0
        if ta ~= tb then
            return ta > tb
        end
        return string.lower(a.name or "") < string.lower(b.name or "")
    end)

    return results
end

function NS.DB:GetCounts()
    local kosCount = 0
    local watchCount = 0
    local gdb = self:GetGuildDB()
    if not gdb then
        return kosCount, watchCount
    end

    for _, entry in pairs(gdb.entries) do
        if entry and not entry.deleted then
            if entry.listType == NS.LIST_KOS then
                kosCount = kosCount + 1
            elseif entry.listType == NS.LIST_WATCH then
                watchCount = watchCount + 1
            end
        end
    end

    return kosCount, watchCount
end

function NS.DB:GetSyncMeta()
    local maxTimestamp = 0
    local entryCount = 0
    local gdb = self:GetGuildDB()
    if not gdb then
        return maxTimestamp, entryCount
    end

    for _, entry in pairs(gdb.entries) do
        if type(entry) == "table" then
            entryCount = entryCount + 1
            local ts = entry.deleted
                and (tonumber(entry.deletedAt) or tonumber(entry.updatedAt) or 0)
                or (tonumber(entry.updatedAt) or tonumber(entry.addedAt) or 0)
            if ts > maxTimestamp then
                maxTimestamp = ts
            end
            if not entry.deleted then
                local lastKillAt = tonumber(entry.lastKillAt) or 0
                if lastKillAt > maxTimestamp then
                    maxTimestamp = lastKillAt
                end
                if type(entry.killHistory) == "table" then
                    entryCount = entryCount + #entry.killHistory
                end
            end
        end
    end

    return maxTimestamp, entryCount
end

function NS.DB:UpsertEntry(data, fromSync)
    if type(data) ~= "table" then
        return nil, "Invalid entry data."
    end

    local gdb = self:GetGuildDB()
    if not gdb then
        return nil, "You must be in a guild to use GuildKoS."
    end

    local name = NS.NormalizeName(data.name)
    local key = NS.NameKey(name)
    if not name or not key then
        return nil, "Please enter a valid player name."
    end

    local listType = data.listType
    if listType ~= NS.LIST_KOS and listType ~= NS.LIST_WATCH then
        return nil, "Invalid list type."
    end

    local reason = SanitizeReason(data.reason)
    local now = time()
    local existing = gdb.entries[key]

    local targetFaction
    if not fromSync and existing and not existing.deleted and data.targetFaction ~= nil then
        targetFaction = NS.NormalizeFaction and NS.NormalizeFaction(data.targetFaction) or nil
    else
        targetFaction = (NS.NormalizeFaction and NS.NormalizeFaction(data.targetFaction))
            or (existing and not existing.deleted and NS.NormalizeFaction and NS.NormalizeFaction(existing.targetFaction))
            or nil
    end
    if listType == NS.LIST_KOS and not targetFaction and NS.GetEnemyFaction then
        targetFaction = NS.GetEnemyFaction()
    end

    if fromSync then
        local incomingUpdatedAt = tonumber(data.updatedAt) or tonumber(data.addedAt) or now
        local actor = NS.NormalizeName(data.updatedBy) or NS.NormalizeName(data.addedBy)

        if existing then
            local existingTs = existing.deleted
                and (tonumber(existing.deletedAt) or tonumber(existing.updatedAt) or 0)
                or (tonumber(existing.updatedAt) or tonumber(existing.addedAt) or 0)
            if incomingUpdatedAt <= existingTs then
                return nil, nil
            end
            if not existing.deleted then
                if NS.IsGuildRosterLoaded() and (not actor or not NS.CanEditEntry(existing, actor)) then
                    return nil, nil
                end
            end
        end

        local addedBy = NS.NormalizeName(data.addedBy)
            or (existing and not existing.deleted and existing.addedBy)
            or actor
            or "Unknown"
        local addedByClass = (data.addedByClass and data.addedByClass ~= "" and data.addedByClass)
            or (existing and not existing.deleted and existing.addedByClass)
            or nil
        local addedAt = tonumber(data.addedAt)
            or (existing and not existing.deleted and existing.addedAt)
            or incomingUpdatedAt
        local updatedBy = actor or addedBy
        local targetClass = (data.targetClass and data.targetClass ~= "" and data.targetClass)
            or (existing and existing.targetClass)
            or nil

        local preserveKills = existing and not existing.deleted
        local entry = {
            key = key,
            name = name,
            listType = listType,
            reason = reason,
            addedBy = addedBy,
            addedByClass = addedByClass,
            addedAt = addedAt,
            updatedAt = incomingUpdatedAt,
            updatedBy = updatedBy,
            targetClass = targetClass,
            targetFaction = targetFaction,
            deleted = false,
            killHistory = preserveKills and existing.killHistory or nil,
            killCount = preserveKills and existing.killCount or nil,
            lastKillAt = preserveKills and existing.lastKillAt or nil,
        }

        gdb.entries[key] = entry
        NS.FireCallback("LIST_UPDATED")
        return entry, nil
    end

    -- Local create or edit
    local playerName, playerClass = NS.GetPlayerInfo()
    local entry

    if existing and not existing.deleted then
        if not NS.CanEditEntry(existing, nil) then
            return nil, "Only the original adder or a guild officer can edit this entry."
        end
        local updatedAt = math.max(now, (tonumber(existing.updatedAt) or 0) + 1)
        entry = {
            key = key,
            name = name,
            listType = listType,
            reason = reason,
            addedBy = existing.addedBy or playerName,
            addedByClass = existing.addedByClass or playerClass,
            addedAt = existing.addedAt or now,
            updatedAt = updatedAt,
            updatedBy = playerName,
            targetClass = (data.targetClass and data.targetClass ~= "" and data.targetClass)
                or existing.targetClass
                or nil,
            targetFaction = targetFaction,
            deleted = false,
            killHistory = existing.killHistory,
            killCount = existing.killCount,
            lastKillAt = existing.lastKillAt,
        }
    else
        local ts = now
        if existing and existing.deleted then
            local tombstoneTs = tonumber(existing.deletedAt) or tonumber(existing.updatedAt) or 0
            ts = math.max(now, tombstoneTs + 1)
        end
        entry = {
            key = key,
            name = name,
            listType = listType,
            reason = reason,
            addedBy = playerName,
            addedByClass = playerClass,
            addedAt = ts,
            updatedAt = ts,
            updatedBy = playerName,
            targetClass = (data.targetClass and data.targetClass ~= "" and data.targetClass)
                or (existing and existing.targetClass)
                or nil,
            targetFaction = targetFaction,
            deleted = false,
        }
    end

    local promotedToKos = (listType == NS.LIST_KOS)
        and (not existing or existing.deleted or existing.listType ~= NS.LIST_KOS)

    gdb.entries[key] = entry

    if NS.Comm and NS.Comm.BroadcastUpsert then
        NS.Comm:BroadcastUpsert(entry)
    end

    if promotedToKos then
        local statsEntry = self:GetKillStatsEntry(key)
        if statsEntry and type(statsEntry.events) == "table" then
            local maxCarry = NS.MAX_KILL_HISTORY or 25
            local maxKillers = NS.KILL_MAX_NAMES or 5
            local carried = 0
            local normPlayer = NS.NormalizeName(playerName)
            local playerKey = NS.NameKey(normPlayer)
            local cleanPlayerClass = SanitizeClassFile(playerClass)

            for i = 1, #statsEntry.events do
                if carried >= maxCarry then
                    break
                end
                local ev = statsEntry.events[i]
                if type(ev) == "table" and ev.type == "KILL" then
                    carried = carried + 1
                    local killers = {}
                    local seenKillerKeys = {}
                    if normPlayer and playerKey then
                        killers[#killers + 1] = {
                            name = normPlayer,
                            classFile = cleanPlayerClass,
                        }
                        seenKillerKeys[playerKey] = true
                    end
                    if type(ev.allies) == "table" then
                        for j = 1, #ev.allies do
                            if #killers >= maxKillers then
                                break
                            end
                            local ally = ev.allies[j]
                            if type(ally) == "table" and ally.isGuildmate == true then
                                local allyName = NS.NormalizeName(ally.name)
                                local allyKey = NS.NameKey(allyName)
                                if allyName and allyKey and not seenKillerKeys[allyKey] then
                                    killers[#killers + 1] = {
                                        name = allyName,
                                        classFile = SanitizeClassFile(ally.classFile),
                                    }
                                    seenKillerKeys[allyKey] = true
                                end
                            end
                        end
                    end
                    if #killers > 0 then
                        local evTs = tonumber(ev.timestamp)
                        if not evTs or evTs <= 0 then
                            evTs = now
                        end
                        local recorded = self:RecordKill(key, killers, evTs, ev.zone, false)
                        if recorded and NS.Comm and NS.Comm.BroadcastKillHistoryRecord then
                            NS.Comm:BroadcastKillHistoryRecord(key, {
                                timestamp = evTs,
                                zone = ev.zone,
                                killers = killers,
                            })
                        end
                    end
                end
            end
        end
    end

    NS.FireCallback("LIST_UPDATED")
    return entry, nil
end

function NS.DB:DeleteEntry(nameOrKey, actorName, deletedAt, fromSync)
    local gdb = self:GetGuildDB()
    if not gdb then
        return false, "You must be in a guild to use GuildKoS."
    end

    local key = NS.NameKey(nameOrKey)
    if not key then
        return false, "Invalid player name."
    end

    local existing = gdb.entries[key]
    local now = time()

    if fromSync then
        local ts = tonumber(deletedAt) or now
        local normActor = NS.NormalizeName(actorName)
        local actor = normActor or "Unknown"

        if existing then
            local existingTs = existing.deleted
                and (tonumber(existing.deletedAt) or tonumber(existing.updatedAt) or 0)
                or (tonumber(existing.updatedAt) or tonumber(existing.addedAt) or 0)
            if ts <= existingTs then
                return false, nil
            end
            if not existing.deleted then
                if NS.IsGuildRosterLoaded() and (not normActor or not NS.CanEditEntry(existing, normActor)) then
                    return false, nil
                end
            end
            existing.deleted = true
            existing.deletedAt = ts
            existing.deletedBy = actor
            existing.updatedAt = ts
            existing.killHistory = nil
            existing.killCount = nil
            existing.lastKillAt = nil
        else
            gdb.entries[key] = {
                key = key,
                name = NS.NormalizeName(nameOrKey) or key,
                deleted = true,
                deletedAt = ts,
                deletedBy = actor,
                updatedAt = ts,
            }
        end

        NS.FireCallback("LIST_UPDATED")
        return true, nil
    end

    -- Local delete
    if not existing or existing.deleted then
        return false, "Entry not found."
    end

    if not NS.CanEditEntry(existing, actorName) then
        return false, "Only the original adder or a guild officer can remove this entry."
    end

    local playerName = NS.GetPlayerInfo()
    local deleter = NS.NormalizeName(actorName) or playerName
    local ts = math.max(tonumber(deletedAt) or now, (tonumber(existing.updatedAt) or 0) + 1)

    existing.deleted = true
    existing.deletedAt = ts
    existing.deletedBy = deleter
    existing.updatedAt = ts
    existing.killHistory = nil
    existing.killCount = nil
    existing.lastKillAt = nil

    if NS.Comm and NS.Comm.BroadcastDelete then
        NS.Comm:BroadcastDelete(key, existing.deletedAt, existing.deletedBy)
    end

    NS.FireCallback("LIST_UPDATED")
    return true, nil
end

function NS.DB:UpdateTargetClass(nameOrKey, classFile)
    if not classFile or classFile == "" then
        return false
    end
    local entry = self:GetEntry(nameOrKey)
    if not entry then
        return false
    end
    if entry.targetClass and entry.targetClass ~= "" then
        return false
    end
    entry.targetClass = classFile
    NS.FireCallback("LIST_UPDATED")
    return true
end

function NS.DB:UpdateTargetFaction(nameOrKey, rawFaction)
    local faction = NS.NormalizeFaction and NS.NormalizeFaction(rawFaction) or nil
    if not faction then
        return false
    end
    local entry = self:GetEntry(nameOrKey)
    if not entry then
        return false
    end
    if entry.targetFaction and entry.targetFaction ~= "" then
        return false
    end
    entry.targetFaction = faction
    NS.FireCallback("LIST_UPDATED")
    return true
end

function NS.DB:RecordKill(nameOrKey, killers, timestamp, zone, fromSync)
    local entry = self:GetEntry(nameOrKey)
    if not entry or entry.listType ~= NS.LIST_KOS then
        return false
    end

    if type(killers) ~= "table" then
        return false
    end

    local maxKillers = NS.KILL_MAX_NAMES or 5
    local sanitizedKillers = {}
    local seenKillers = {}
    for i = 1, #killers do
        local k = killers[i]
        if type(k) == "table" then
            local normName = NS.NormalizeName(k.name)
            local killerKey = NS.NameKey(normName)
            if normName and killerKey then
                local validClass = SanitizeClassFile(k.classFile)
                local existingKiller = seenKillers[killerKey]
                if existingKiller then
                    if not existingKiller.classFile and validClass then
                        existingKiller.classFile = validClass
                    end
                elseif #sanitizedKillers < maxKillers then
                    local killerObj = {
                        name = normName,
                        classFile = validClass,
                    }
                    sanitizedKillers[#sanitizedKillers + 1] = killerObj
                    seenKillers[killerKey] = killerObj
                end
            end
        end
    end

    if #sanitizedKillers == 0 then
        return false
    end

    local sanitizedZone = SanitizeZone(zone)
    local ts = tonumber(timestamp)
    if not ts or ts <= 0 then
        ts = time()
    end

    if type(entry.killHistory) ~= "table" then
        entry.killHistory = {}
    end
    entry.killCount = tonumber(entry.killCount) or #entry.killHistory
    if entry.killCount < #entry.killHistory then
        entry.killCount = #entry.killHistory
    end

    local dedupWindow = NS.KILL_HISTORY_DEDUP_WINDOW or 10
    local maxHistory = NS.MAX_KILL_HISTORY or 25
    local matchedRec = nil
    local bestDiff = nil

    for i = 1, #entry.killHistory do
        local rec = entry.killHistory[i]
        if type(rec) == "table" then
            local diff = math.abs((tonumber(rec.timestamp) or 0) - ts)
            if diff <= dedupWindow and (not bestDiff or diff < bestDiff) then
                matchedRec = rec
                bestDiff = diff
            end
        end
    end

    local changed = false
    if matchedRec then
        if type(matchedRec.killers) ~= "table" then
            matchedRec.killers = {}
        end
        local existingByKey = {}
        for i = 1, #matchedRec.killers do
            local existingKiller = matchedRec.killers[i]
            if type(existingKiller) == "table" then
                local kKey = NS.NameKey(existingKiller.name)
                if kKey then
                    existingByKey[kKey] = existingKiller
                end
            end
        end

        for i = 1, #sanitizedKillers do
            local k = sanitizedKillers[i]
            local kKey = NS.NameKey(k.name)
            local existingKiller = kKey and existingByKey[kKey]
            if existingKiller then
                if (not existingKiller.classFile or existingKiller.classFile == "") and k.classFile then
                    existingKiller.classFile = k.classFile
                    changed = true
                end
            elseif #matchedRec.killers < maxKillers then
                local copy = {
                    name = k.name,
                    classFile = k.classFile,
                }
                matchedRec.killers[#matchedRec.killers + 1] = copy
                if kKey then
                    existingByKey[kKey] = copy
                end
                changed = true
            end
        end

        if (not matchedRec.zone or matchedRec.zone == "") and sanitizedZone then
            matchedRec.zone = sanitizedZone
            changed = true
        end
    else
        entry.killHistory[#entry.killHistory + 1] = {
            timestamp = ts,
            killers = sanitizedKillers,
            zone = sanitizedZone,
        }
        entry.killCount = entry.killCount + 1
        table.sort(entry.killHistory, function(a, b)
            return (tonumber(a.timestamp) or 0) > (tonumber(b.timestamp) or 0)
        end)
        while #entry.killHistory > maxHistory do
            table.remove(entry.killHistory)
        end
        changed = true
    end

    entry.lastKillAt = math.max(tonumber(entry.lastKillAt) or 0, ts)

    if changed then
        NS.FireCallback("LIST_UPDATED")
    end
    return changed
end

function NS.DB:GetKillHistory(nameOrKey)
    local entry = self:GetEntry(nameOrKey)
    if not entry then
        return {}, 0
    end
    local history = type(entry.killHistory) == "table" and entry.killHistory or {}
    local totalCount = tonumber(entry.killCount) or #history
    if totalCount < #history then
        totalCount = #history
    end
    return history, totalCount
end

-- Recently Seen (local-only, rolling 50 open-world enemy players per realm:faction)
function NS.DB:RecordRecentlySeen(info)
    if type(info) ~= "table" then
        return false
    end
    local name = NS.NormalizeName(info.name)
    local key = NS.NameKey(name)
    if not name or not key then
        return false
    end

    local targetClass = SanitizeClassFile(info.targetClass or info.classFile)
    local targetFaction = NS.NormalizeFaction and NS.NormalizeFaction(info.targetFaction) or nil
    local level = SanitizeLevel(info.level)
    local guildName = SanitizeGuildName(info.guildName)
    local zone = SanitizeZone(info.zone)
    local ts = tonumber(info.timestamp)
    if not ts or ts <= 0 then
        ts = time()
    end

    local scope, scopeKey = GetRecentlySeenScopeDB()
    local notifyKey = scopeKey .. "\0" .. key
    local existing = scope[key]
    local shouldFire = false

    if type(existing) == "table" then
        existing.key = key
        if existing.name ~= name then
            existing.name = name
            shouldFire = true
        end
        if targetClass and existing.targetClass ~= targetClass then
            existing.targetClass = targetClass
            shouldFire = true
        end
        if targetFaction and existing.targetFaction ~= targetFaction then
            existing.targetFaction = targetFaction
            shouldFire = true
        end
        if level and existing.level ~= level then
            existing.level = level
            shouldFire = true
        end
        if guildName and existing.guildName ~= guildName then
            existing.guildName = guildName
            shouldFire = true
        end
        if zone and existing.zone ~= zone then
            existing.zone = zone
            shouldFire = true
        end
        local prevLastSeen = tonumber(existing.lastSeen) or 0
        local newLastSeen = math.max(prevLastSeen, ts)
        existing.lastSeen = newLastSeen

        local prevNotified = lastRecentNotifyAt[notifyKey] or prevLastSeen
        if (newLastSeen - prevNotified) >= RECENT_NOTIFY_INTERVAL then
            shouldFire = true
        end
        if shouldFire then
            lastRecentNotifyAt[notifyKey] = newLastSeen
        end
    else
        scope[key] = {
            key = key,
            name = name,
            targetClass = targetClass,
            targetFaction = targetFaction,
            level = level,
            guildName = guildName,
            zone = zone,
            lastSeen = ts,
        }
        shouldFire = true
        lastRecentNotifyAt[notifyKey] = ts
    end

    local maxEntries = NS.MAX_RECENTLY_SEEN or 50
    local list = {}
    for k, entry in pairs(scope) do
        if type(entry) == "table" then
            list[#list + 1] = { k = k, lastSeen = tonumber(entry.lastSeen) or 0 }
        else
            scope[k] = nil
        end
    end

    if #list > maxEntries then
        table.sort(list, function(a, b)
            if a.lastSeen ~= b.lastSeen then
                return a.lastSeen < b.lastSeen
            end
            return tostring(a.k) < tostring(b.k)
        end)
        local toEvict = #list - maxEntries
        for i = 1, toEvict do
            local evictKey = list[i].k
            scope[evictKey] = nil
            lastRecentNotifyAt[scopeKey .. "\0" .. tostring(evictKey)] = nil
        end
        shouldFire = true
    end

    if shouldFire then
        NS.FireCallback("RECENTLY_SEEN_UPDATED")
    end
    return true
end

function NS.DB:GetRecentlySeenEntries()
    local scope = GetRecentlySeenScopeDB()
    local results = {}
    for _, entry in pairs(scope) do
        if type(entry) == "table" then
            results[#results + 1] = entry
        end
    end
    table.sort(results, function(a, b)
        local ta = tonumber(a.lastSeen) or 0
        local tb = tonumber(b.lastSeen) or 0
        if ta ~= tb then
            return ta > tb
        end
        return string.lower(a.name or "") < string.lower(b.name or "")
    end)
    return results
end

function NS.DB:GetRecentlySeenCount()
    local scope = GetRecentlySeenScopeDB()
    local count = 0
    for _, entry in pairs(scope) do
        if type(entry) == "table" then
            count = count + 1
        end
    end
    return count
end

function NS.DB:ClearRecentlySeen()
    EnsureDBStructure()
    local scopeKey = GetPersonalScopeKey()
    GuildKoSDB.recentlySeen[scopeKey] = {}
    local prefix = scopeKey .. "\0"
    local prefixLen = #prefix
    for k in pairs(lastRecentNotifyAt) do
        if string.sub(k, 1, prefixLen) == prefix then
            lastRecentNotifyAt[k] = nil
        end
    end
    NS.FireCallback("RECENTLY_SEEN_UPDATED")
end

-- Kill Stats (persistent local open-world source of truth per realm:faction)
function NS.DB:GetKillStatsEntry(nameOrKey)
    local key = NS.NameKey(nameOrKey)
    if not key then
        return nil
    end
    local scope = GetKillStatsScopeDB()
    local entry = scope.entries[key]
    if type(entry) == "table" then
        return entry
    end
    return nil
end

function NS.DB:GetAllKillStatsEntries()
    local scope = GetKillStatsScopeDB()
    local results = {}
    for _, entry in pairs(scope.entries) do
        if type(entry) == "table" then
            results[#results + 1] = entry
        end
    end
    table.sort(results, function(a, b)
        local ta = tonumber(a.lastEventAt) or 0
        local tb = tonumber(b.lastEventAt) or 0
        if ta ~= tb then
            return ta > tb
        end
        return string.lower(a.name or "") < string.lower(b.name or "")
    end)
    return results
end

function NS.DB:GetKillStatsTotals()
    local scope = GetKillStatsScopeDB()
    local totalWins = 0
    local playerCount = 0
    for _, entry in pairs(scope.entries) do
        if type(entry) == "table" then
            playerCount = playerCount + 1
            totalWins = totalWins + (tonumber(entry.wins) or 0)
        end
    end
    local totalUniqueDeaths = tonumber(scope.totalDeaths) or 0
    return totalWins, totalUniqueDeaths, playerCount
end

function NS.DB:RecordPersonalKill(victimInfo, allies, allyCount, enemyCount, timestamp, zone)
    if type(victimInfo) ~= "table" then
        return false
    end
    local name = NS.NormalizeName(victimInfo.name)
    local key = NS.NameKey(name)
    if not name or not key then
        return false
    end

    local ts = tonumber(timestamp)
    if not ts or ts <= 0 then
        ts = time()
    end

    local sanitizedZone = SanitizeZone(zone)
    local cleanAllyCount = math.max(1, math.floor(tonumber(allyCount) or 1))
    local cleanEnemyCount = math.max(1, math.floor(tonumber(enemyCount) or 1))

    local playerName = NS.GetPlayerInfo and NS.GetPlayerInfo() or nil
    local playerKey = NS.NameKey(playerName)

    local sanitizedAllies = {}
    local seenAllies = {}
    if type(allies) == "table" then
        for i = 1, #allies do
            local a = allies[i]
            if type(a) == "table" then
                local allyName = NS.NormalizeName(a.name)
                local allyKey = NS.NameKey(allyName)
                if allyName and allyKey and allyKey ~= key and allyKey ~= playerKey then
                    local cleanClass = SanitizeClassFile(a.classFile)
                    local isGuildmate = (a.isGuildmate == true)
                    local existingAlly = seenAllies[allyKey]
                    if existingAlly then
                        if not existingAlly.classFile and cleanClass then
                            existingAlly.classFile = cleanClass
                        end
                        if isGuildmate then
                            existingAlly.isGuildmate = true
                        end
                    elseif #sanitizedAllies < MAX_STORED_ALLIES then
                        local allyObj = {
                            name = allyName,
                            classFile = cleanClass,
                            isGuildmate = isGuildmate,
                        }
                        sanitizedAllies[#sanitizedAllies + 1] = allyObj
                        seenAllies[allyKey] = allyObj
                    end
                end
            end
        end
    end

    if cleanAllyCount < (1 + #sanitizedAllies) then
        cleanAllyCount = 1 + #sanitizedAllies
    end

    local scope = GetKillStatsScopeDB()
    local entry, metaChanged = UpsertKillStatsPlayerEntry(scope, victimInfo, ts)
    if not entry then
        return false
    end

    local dedupWindow = NS.KILL_HISTORY_DEDUP_WINDOW or 10
    local maxEvents = NS.MAX_KILL_STATS_EVENTS or 50
    local matchedEv = nil
    local bestDiff = nil

    for i = 1, #entry.events do
        local ev = entry.events[i]
        if type(ev) == "table" and ev.type == "KILL" then
            local diff = math.abs((tonumber(ev.timestamp) or 0) - ts)
            if diff <= dedupWindow and (not bestDiff or diff < bestDiff) then
                matchedEv = ev
                bestDiff = diff
            end
        end
    end

    local changed = metaChanged
    if matchedEv then
        if type(matchedEv.allies) ~= "table" then
            matchedEv.allies = {}
        end
        local existingByKey = {}
        for i = 1, #matchedEv.allies do
            local exAlly = matchedEv.allies[i]
            if type(exAlly) == "table" then
                local aKey = NS.NameKey(exAlly.name)
                if aKey then
                    existingByKey[aKey] = exAlly
                end
            end
        end

        for i = 1, #sanitizedAllies do
            local a = sanitizedAllies[i]
            local aKey = NS.NameKey(a.name)
            local exAlly = aKey and existingByKey[aKey]
            if exAlly then
                if (not exAlly.classFile or exAlly.classFile == "") and a.classFile then
                    exAlly.classFile = a.classFile
                    changed = true
                end
                if not exAlly.isGuildmate and a.isGuildmate then
                    exAlly.isGuildmate = true
                    changed = true
                end
            elseif #matchedEv.allies < MAX_STORED_ALLIES then
                local copy = {
                    name = a.name,
                    classFile = a.classFile,
                    isGuildmate = a.isGuildmate,
                }
                matchedEv.allies[#matchedEv.allies + 1] = copy
                if aKey then
                    existingByKey[aKey] = copy
                end
                changed = true
            end
        end

        local mergedAllyCount = math.max(tonumber(matchedEv.allyCount) or 1, cleanAllyCount, 1 + #matchedEv.allies)
        if mergedAllyCount ~= matchedEv.allyCount then
            matchedEv.allyCount = mergedAllyCount
            changed = true
        end
        local mergedEnemyCount = math.max(tonumber(matchedEv.enemyCount) or 1, cleanEnemyCount)
        if mergedEnemyCount ~= matchedEv.enemyCount then
            matchedEv.enemyCount = mergedEnemyCount
            changed = true
        end
        if (not matchedEv.zone or matchedEv.zone == "") and sanitizedZone then
            matchedEv.zone = sanitizedZone
            changed = true
        end
    else
        entry.events[#entry.events + 1] = {
            type = "KILL",
            timestamp = ts,
            zone = sanitizedZone,
            allyCount = cleanAllyCount,
            enemyCount = cleanEnemyCount,
            allies = sanitizedAllies,
        }
        entry.wins = (tonumber(entry.wins) or 0) + 1
        table.sort(entry.events, function(a, b)
            return (tonumber(a.timestamp) or 0) > (tonumber(b.timestamp) or 0)
        end)
        while #entry.events > maxEvents do
            table.remove(entry.events)
        end
        changed = true
    end

    entry.lastEventAt = math.max(tonumber(entry.lastEventAt) or 0, ts)

    if changed then
        NS.FireCallback("KILL_STATS_UPDATED")
        NS.FireCallback("RECENTLY_SEEN_UPDATED")
    end
    return changed
end

function NS.DB:RecordPersonalDeath(attackers, allyCount, enemyCount, timestamp, zone)
    if type(attackers) ~= "table" or #attackers == 0 then
        return false
    end

    local cleanAttackers = {}
    local seenKeys = {}
    for i = 1, #attackers do
        if #cleanAttackers >= MAX_DEATH_ATTACKERS then
            break
        end
        local a = attackers[i]
        if type(a) == "table" then
            local normName = NS.NormalizeName(a.name)
            local aKey = NS.NameKey(normName)
            if normName and aKey and not seenKeys[aKey] then
                seenKeys[aKey] = true
                cleanAttackers[#cleanAttackers + 1] = {
                    key = aKey,
                    name = normName,
                    targetClass = SanitizeClassFile(a.targetClass or a.classFile),
                    targetFaction = NS.NormalizeFaction and NS.NormalizeFaction(a.targetFaction) or nil,
                    guildName = SanitizeGuildName(a.guildName),
                }
            end
        end
    end

    if #cleanAttackers == 0 then
        return false
    end

    local ts = tonumber(timestamp)
    if not ts or ts <= 0 then
        ts = time()
    end

    local scope = GetKillStatsScopeDB()
    if (scope.lastDeathAt or 0) > 0 and math.abs(ts - scope.lastDeathAt) < DEATH_DEDUP_WINDOW then
        return false
    end

    scope.lastDeathAt = ts
    scope.totalDeaths = (tonumber(scope.totalDeaths) or 0) + 1

    local sanitizedZone = SanitizeZone(zone)
    local participants = {}
    for i = 1, #cleanAttackers do
        participants[i] = {
            name = cleanAttackers[i].name,
            classFile = cleanAttackers[i].targetClass,
        }
    end

    local cleanAllyCount = math.max(1, math.floor(tonumber(allyCount) or 1))
    local cleanEnemyCount = math.max(#participants, math.floor(tonumber(enemyCount) or #participants))
    local maxEvents = NS.MAX_KILL_STATS_EVENTS or 50

    for i = 1, #cleanAttackers do
        local att = cleanAttackers[i]
        local entry = UpsertKillStatsPlayerEntry(scope, att, ts)
        if entry then
            entry.losses = (tonumber(entry.losses) or 0) + 1
            entry.events[#entry.events + 1] = {
                type = "DEATH",
                timestamp = ts,
                zone = sanitizedZone,
                allyCount = cleanAllyCount,
                enemyCount = cleanEnemyCount,
                attackers = CopyParticipants(participants),
            }
            table.sort(entry.events, function(a, b)
                return (tonumber(a.timestamp) or 0) > (tonumber(b.timestamp) or 0)
            end)
            while #entry.events > maxEvents do
                table.remove(entry.events)
            end
            entry.lastEventAt = math.max(tonumber(entry.lastEventAt) or 0, ts)
        end
    end

    NS.FireCallback("KILL_STATS_UPDATED")
    NS.FireCallback("RECENTLY_SEEN_UPDATED")
    return true
end

function NS.DB:ClearKillStats()
    EnsureDBStructure()
    local scopeKey = GetPersonalScopeKey()
    GuildKoSDB.killStats[scopeKey] = {
        entries = {},
        totalDeaths = 0,
        lastDeathAt = 0,
    }
    NS.FireCallback("KILL_STATS_UPDATED")
    NS.FireCallback("RECENTLY_SEEN_UPDATED")
end
