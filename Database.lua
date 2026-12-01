local _, NS = ...

NS.DB = {}

local TOMBSTONE_TTL = 30 * 24 * 60 * 60 -- 30 days in seconds
local MAX_ZONE_LEN = 32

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

    gdb.entries[key] = entry

    if NS.Comm and NS.Comm.BroadcastUpsert then
        NS.Comm:BroadcastUpsert(entry)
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
