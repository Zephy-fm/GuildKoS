local addonName, NS = ...

NS.Detector = {}
local Detector = NS.Detector

-- Runtime state
local recentSightings = {}
local lastKosAlertByPlayer = {}
local lastKosAlertGlobal = nil
local lastWatchAlertByPlayer = {}
local lastWatchAlertGlobal = nil
local lastOutboundKill = {}
local lastPersonalKill = {}
local lastKillAnnounced = {}
local pendingKills = {}
local seenAliveInCombat = {}
local recentEnemyMeta = {}
local recentAggressors = {}
local notifiedGroupKeys = {}

local ALIVE_KILL_WINDOW = 20
local RECENT_ENEMY_META_TTL = 180
local MAX_RECENT_ENEMY_META = 150

local cleanupTicker = nil
local eventFrame = nil
local initialized = false
local lastSightingUIRefresh = 0
local lastEnemyMetaPrune = 0
local selfKillPattern = nil
local honorGainPatterns = nil

local function IsSecret(value)
    return type(issecretvalue) == "function" and issecretvalue(value)
end

local function SafeRegisterEvent(frame, eventName)
    if NS.SafeRegisterEvent then
        return NS.SafeRegisterEvent(frame, eventName)
    end
    if not frame or type(frame.RegisterEvent) ~= "function" or type(eventName) ~= "string" or eventName == "" then
        return false
    end
    local ok = pcall(frame.RegisterEvent, frame, eventName)
    return ok == true
end

local function IsOpenWorld()
    return not NS.IsInOpenWorld or NS.IsInOpenWorld()
end

local function SanitizeZone(zone)
    if type(zone) ~= "string" or IsSecret(zone) then
        return nil
    end
    local cleaned = string.gsub(zone, "[\r\n\t]+", " ")
    cleaned = string.match(cleaned, "^%s*(.-)%s*$")
    if not cleaned or cleaned == "" then
        return nil
    end
    if #cleaned > 32 then
        cleaned = string.sub(cleaned, 1, 32)
        cleaned = string.match(cleaned, "^%s*(.-)%s*$")
        if not cleaned or cleaned == "" then
            return nil
        end
    end
    return cleaned
end

local function GetCurrentZoneName()
    local zone = nil
    if type(GetRealZoneText) == "function" then
        local ok, value = pcall(GetRealZoneText)
        if ok and type(value) == "string" and not IsSecret(value) then
            zone = SanitizeZone(value)
        end
    end
    if not zone and type(GetZoneText) == "function" then
        local ok, value = pcall(GetZoneText)
        if ok and type(value) == "string" and not IsSecret(value) then
            zone = SanitizeZone(value)
        end
    end
    return zone or ""
end

local function Now()
    return (type(GetTime) == "function" and GetTime()) or 0
end

local function PlayConfiguredAlertSound(soundName, channel, fallbackSoundID)
    if NS.PlayConfiguredSound then
        pcall(NS.PlayConfiguredSound, soundName, channel)
    elseif type(PlaySound) == "function" and fallbackSoundID then
        pcall(PlaySound, fallbackSoundID, channel or "Master")
    end
end

local function IsInSanctuary()
    if NS.IsInSanctuaryOrNeutralHub then
        local ok, inSanctuary = pcall(NS.IsInSanctuaryOrNeutralHub)
        if ok and not IsSecret(inSanctuary) and inSanctuary == true then
            return true
        end
    end
    return false
end

local function RefreshSightingsUI(force)
    if not (NS.Sightings and NS.Sightings.Refresh) then
        return
    end
    local now = Now()
    if not force and (now - lastSightingUIRefresh) < 0.2 then
        return
    end
    lastSightingUIRefresh = now
    pcall(NS.Sightings.Refresh, NS.Sightings)
end

local function StopCleanupTicker()
    if cleanupTicker then
        if cleanupTicker.Cancel then
            cleanupTicker:Cancel()
        end
        cleanupTicker = nil
    end
end

local function CleanupExpiredSightings()
    local now = Now()
    local removed = false

    for key, sighting in pairs(recentSightings) do
        if not sighting.expiresAt or sighting.expiresAt <= now then
            recentSightings[key] = nil
            removed = true
        end
    end

    for key, info in pairs(seenAliveInCombat) do
        local seenAt = type(info) == "table" and info.seenAt or (type(info) == "number" and info or 0)
        if (now - seenAt) > ALIVE_KILL_WINDOW then
            seenAliveInCombat[key] = nil
        end
    end

    local aggWindow = NS.AGGRESSOR_WINDOW or 15
    for key, info in pairs(recentAggressors) do
        if type(info) ~= "table" or (now - (info.lastInteraction or 0)) > aggWindow then
            recentAggressors[key] = nil
        end
    end

    if next(recentSightings) == nil then
        StopCleanupTicker()
    end

    if removed then
        RefreshSightingsUI(true)
    end
end

local function EnsureCleanupTicker()
    if cleanupTicker or next(recentSightings) == nil then
        return
    end
    if C_Timer and C_Timer.NewTicker then
        cleanupTicker = C_Timer.NewTicker(1, CleanupExpiredSightings)
    end
end

local function BuildSelfKillPattern()
    local template = (type(SELFKILLOTHER) == "string" and SELFKILLOTHER ~= "") and SELFKILLOTHER or "You have slain %s!"
    local escaped = string.gsub(template, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    escaped = string.gsub(escaped, "%%%%%d+%%%$s", "(.+)")
    escaped = string.gsub(escaped, "%%%%s", "(.+)")
    return "^" .. escaped .. "$"
end

local function BuildHonorGainPattern(template)
    if type(template) ~= "string" or template == "" then
        return nil
    end
    local escaped = string.gsub(template, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    local replaced
    escaped, replaced = string.gsub(escaped, "%%%%1%%%$s", "(.+)", 1)
    if replaced == 0 then
        escaped, replaced = string.gsub(escaped, "%%%%s", "(.+)", 1)
    end
    if replaced == 0 then
        return nil
    end
    escaped = string.gsub(escaped, "%%%%%d+%%%$[diu]", "%%-?[%%d,]+")
    escaped = string.gsub(escaped, "%%%%[diu]", "%%-?[%%d,]+")
    escaped = string.gsub(escaped, "%%%%%d+%%%$[%%%%%.%d]*[fg]", "%%-?[%%d%%.,]+")
    escaped = string.gsub(escaped, "%%%%[%%%%%.%d]*[fg]", "%%-?[%%d%%.,]+")
    escaped = string.gsub(escaped, "%%%%%d+%%%$s", ".+")
    escaped = string.gsub(escaped, "%%%%s", ".+")
    return "^" .. escaped .. "$"
end

local function BuildHonorGainPatterns()
    local patterns = {}
    local seen = {}

    local function AddPattern(pat)
        if pat and pat ~= "" and not seen[pat] then
            seen[pat] = true
            patterns[#patterns + 1] = pat
        end
    end

    AddPattern(BuildHonorGainPattern(COMBATLOG_HONORGAIN))
    AddPattern(BuildHonorGainPattern(COMBATLOG_HONORGAIN_NO_RANK))
    AddPattern("^(.+) dies, honorable kill")

    return patterns
end

local function FormatKillerList(killers)
    local colored = {}
    for i = 1, #killers do
        local killer = killers[i]
        colored[i] = NS.ColorByClass(killer.name, killer.classFile)
    end

    local count = #colored
    if count == 0 then
        return ""
    elseif count == 1 then
        return colored[1]
    elseif count == 2 then
        return colored[1] .. " & " .. colored[2]
    else
        return table.concat(colored, ", ", 1, count - 1) .. " & " .. colored[count]
    end
end

local function PrintChatLine(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(msg)
    elseif type(print) == "function" then
        print(msg)
    end
end

local function FlushKillBucket(victimKey)
    local bucket = pendingKills[victimKey]
    if not bucket then
        return
    end
    pendingKills[victimKey] = nil

    if #bucket.killers == 0 then
        return
    end

    lastKillAnnounced[victimKey] = Now()

    if NS.DB and NS.DB.RecordKill then
        NS.DB:RecordKill(victimKey, bucket.killers, bucket.timestamp or time(), bucket.zone, false)
    end

    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    if settings.showKillAnnouncements == false or not IsOpenWorld() then
        return
    end

    local entry = NS.DB and NS.DB:GetEntry(victimKey)
    local victimName = (entry and entry.name) or bucket.victimName
    local victimClass = (entry and entry.targetClass) or bucket.victimClass
    local reason = (entry and entry.reason) or bucket.reason
    local addedBy = (entry and entry.addedBy) or bucket.addedBy or "Unknown"
    local addedByClass = (entry and entry.addedByClass) or bucket.addedByClass

    local victimText
    if victimClass and victimClass ~= "" then
        victimText = NS.ColorByClass(victimName, victimClass)
    else
        victimText = "|cffff4444" .. victimName .. "|r"
    end

    local killersText = FormatKillerList(bucket.killers)
    local reasonText = (reason and reason ~= "") and reason or "No reason given"
    local adderColored = NS.ColorByClass(addedBy, addedByClass)

    local line1 = string.format("|cffff3333Guild KoS Kill:|r %s killed by %s", victimText, killersText)
    local line2 = string.format("%s (added by %s)", reasonText, adderColored)

    PrintChatLine(line1)
    PrintChatLine(line2)
end

local function HandleDetectedEntry(entry, classFile, isSameFaction, unitFaction)
    if not IsOpenWorld() then
        return
    end
    if not entry then
        return
    end

    local validClass = (type(classFile) == "string" and not IsSecret(classFile) and classFile ~= "") and classFile or nil
    if validClass and NS.DB and NS.DB.UpdateTargetClass then
        NS.DB:UpdateTargetClass(entry.key, validClass)
    end

    local validFaction = (type(unitFaction) == "string" and not IsSecret(unitFaction) and unitFaction ~= "")
        and (NS.NormalizeFaction and NS.NormalizeFaction(unitFaction) or unitFaction)
        or nil
    local effectiveClass = validClass or entry.targetClass
    local effectiveFaction = validFaction
        or entry.targetFaction
        or (entry.listType == NS.LIST_KOS and NS.GetEnemyFaction and NS.GetEnemyFaction() or nil)
    local now = Now()
    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    local playerCD = NS.ALERT_PLAYER_COOLDOWN or 300
    local globalCD = NS.ALERT_GLOBAL_COOLDOWN or 60

    if entry.listType == NS.LIST_KOS then
        local existing = recentSightings[entry.key]
        local isNewOrChanged = (not existing)
            or (existing.targetClass ~= effectiveClass)
            or (existing.targetFaction ~= effectiveFaction)
            or (existing.listType ~= NS.LIST_KOS)

        recentSightings[entry.key] = {
            key = entry.key,
            name = entry.name,
            listType = NS.LIST_KOS,
            isSameFaction = false,
            targetClass = effectiveClass,
            targetFaction = effectiveFaction,
            reason = entry.reason,
            addedBy = entry.addedBy,
            addedByClass = entry.addedByClass,
            lastSeen = now,
            expiresAt = now + (NS.SIGHTING_DURATION or 30),
        }

        EnsureCleanupTicker()
        RefreshSightingsUI(isNewOrChanged)

        local mutedInSanctuary = (settings.muteKosInSanctuary == true) and IsInSanctuary()
        if not mutedInSanctuary then
            local lastPlayer = lastKosAlertByPlayer[entry.key]
            local playerReady = (not lastPlayer) or ((now - lastPlayer) >= playerCD)
            local globalReady = (not lastKosAlertGlobal) or ((now - lastKosAlertGlobal) >= globalCD)

            if playerReady and globalReady and (settings.kosAlertEnabled or settings.kosAlertSound) then
                lastKosAlertByPlayer[entry.key] = now
                lastKosAlertGlobal = now

                if NS.FireCallback then
                    NS.FireCallback("ALERT_TRIGGERED", entry, false)
                end

                if settings.kosAlertEnabled and NS.Sightings and NS.Sightings.ShowAlert then
                    pcall(NS.Sightings.ShowAlert, NS.Sightings, entry, false)
                end

                if settings.kosAlertSound then
                    local fallbackID = (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959
                    PlayConfiguredAlertSound(
                        settings.kosSoundName or "Raid Warning",
                        settings.kosSoundChannel or "Master",
                        fallbackID
                    )
                end
            end
        end
    elseif entry.listType == NS.LIST_WATCH then
        if settings.showWatchedInSightings == true then
            local blockedByFaction = (isSameFaction == true) and (not settings.showSameFactionWatchInSightings)
            if not blockedByFaction then
                local existing = recentSightings[entry.key]
                local isNewOrChanged = (not existing)
                    or (existing.targetClass ~= effectiveClass)
                    or (existing.targetFaction ~= effectiveFaction)
                    or (existing.listType ~= NS.LIST_WATCH)
                    or (existing.isSameFaction ~= isSameFaction)

                recentSightings[entry.key] = {
                    key = entry.key,
                    name = entry.name,
                    listType = NS.LIST_WATCH,
                    isSameFaction = isSameFaction,
                    targetClass = effectiveClass,
                    targetFaction = effectiveFaction,
                    reason = entry.reason,
                    addedBy = entry.addedBy,
                    addedByClass = entry.addedByClass,
                    lastSeen = now,
                    expiresAt = now + (NS.SIGHTING_DURATION or 30),
                }

                EnsureCleanupTicker()
                RefreshSightingsUI(isNewOrChanged)
            end
        end

        local alertBlockedByFaction = (isSameFaction == true) and (not settings.watchAlertSameFaction)
        local mutedInSanctuary = (settings.muteWatchInSanctuary == true) and IsInSanctuary()
        if not alertBlockedByFaction and not mutedInSanctuary and (settings.watchAlertEnabled or settings.watchAlertSound) then
            local lastPlayer = lastWatchAlertByPlayer[entry.key]
            local playerReady = (not lastPlayer) or ((now - lastPlayer) >= playerCD)
            local globalReady = (not lastWatchAlertGlobal) or ((now - lastWatchAlertGlobal) >= globalCD)

            if playerReady and globalReady then
                lastWatchAlertByPlayer[entry.key] = now
                lastWatchAlertGlobal = now

                if NS.FireCallback then
                    NS.FireCallback("ALERT_TRIGGERED", entry, false)
                end

                if settings.watchAlertEnabled and NS.Sightings and NS.Sightings.ShowAlert then
                    pcall(NS.Sightings.ShowAlert, NS.Sightings, entry, false)
                end

                if settings.watchAlertSound then
                    local fallbackID = (SOUNDKIT and SOUNDKIT.MAP_PING) or 3175
                    PlayConfiguredAlertSound(
                        settings.watchSoundName or "Map Ping",
                        settings.watchSoundChannel or "Master",
                        fallbackID
                    )
                end
            end
        end
    end
end

local function IsNameplateUnit(unit)
    return type(unit) == "string" and not IsSecret(unit) and string.match(unit, "^nameplate%d+$") ~= nil
end

local function IsAliveTrackableUnit(unit)
    if type(unit) ~= "string" or IsSecret(unit) then
        return false
    end
    return unit == "target" or unit == "mouseover" or IsNameplateUnit(unit)
end

local function IsKillObserveUnit(unit)
    if type(unit) ~= "string" or IsSecret(unit) then
        return false
    end
    return unit == "target" or IsNameplateUnit(unit)
end

local function IsPlayerInCombat()
    if type(InCombatLockdown) ~= "function" then
        return false
    end
    local ok, inCombat = pcall(InCombatLockdown)
    if not ok or IsSecret(inCombat) then
        return false
    end
    return inCombat == true
end

local function IsUnitHostile(unit)
    local checkedAny = false

    if type(UnitIsFriend) == "function" then
        local ok, isFriend = pcall(UnitIsFriend, "player", unit)
        if ok and not IsSecret(isFriend) and isFriend then
            return false
        end
    end

    if type(UnitCanAttack) == "function" then
        local ok, canAttack = pcall(UnitCanAttack, "player", unit)
        if ok and not IsSecret(canAttack) and type(canAttack) == "boolean" then
            checkedAny = true
            if canAttack then
                return true
            end
        end
    end

    if type(UnitIsEnemy) == "function" then
        local ok, isEnemy = pcall(UnitIsEnemy, "player", unit)
        if ok and not IsSecret(isEnemy) and type(isEnemy) == "boolean" then
            checkedAny = true
            if isEnemy then
                return true
            end
        end
    end

    return not checkedAny
end

local function IsUnitDeadOrGhostSafe(unit)
    if type(UnitIsDeadOrGhost) ~= "function" then
        return false
    end
    local ok, deadOrGhost = pcall(UnitIsDeadOrGhost, unit)
    if not ok or IsSecret(deadOrGhost) then
        return true
    end
    return deadOrGhost == true
end

local function IsUnitAlive(unit)
    if type(UnitIsDeadOrGhost) ~= "function" then
        return false
    end
    local ok, deadOrGhost = pcall(UnitIsDeadOrGhost, unit)
    if not ok or IsSecret(deadOrGhost) then
        return false
    end
    return deadOrGhost == false
end

local function IsUnitDead(unit)
    if type(UnitIsDead) ~= "function" then
        return false
    end
    local ok, isDead = pcall(UnitIsDead, unit)
    if not ok or IsSecret(isDead) then
        return false
    end
    return isDead == true
end

local function ExtractUnitMeta(unit)
    if IsSecret(unit) or type(unit) ~= "string" or unit == "" then
        return nil
    end
    if type(UnitExists) ~= "function" or type(UnitIsPlayer) ~= "function" then
        return nil
    end

    local okExists, exists = pcall(UnitExists, unit)
    if not okExists or IsSecret(exists) or not exists then
        return nil
    end

    local okPlayer, isPlayer = pcall(UnitIsPlayer, unit)
    if not okPlayer or IsSecret(isPlayer) or not isPlayer then
        return nil
    end

    local normName = nil
    if NS.GetUnitNameNormalized then
        local okNorm, value = pcall(NS.GetUnitNameNormalized, unit)
        if okNorm and type(value) == "string" and not IsSecret(value) and value ~= "" then
            normName = value
        end
    elseif type(GetUnitName) == "function" then
        local okFull, fullName = pcall(GetUnitName, unit, false)
        if okFull and type(fullName) == "string" and not IsSecret(fullName) then
            normName = NS.NormalizeName and NS.NormalizeName(fullName) or nil
        end
    elseif type(UnitName) == "function" then
        local okName, rawName = pcall(UnitName, unit)
        if okName and type(rawName) == "string" and not IsSecret(rawName) then
            normName = NS.NormalizeName and NS.NormalizeName(rawName) or nil
        end
    end
    if not normName then
        return nil
    end

    local key = NS.NameKey and NS.NameKey(normName) or nil
    if not key then
        return nil
    end

    local classFile = nil
    if type(UnitClass) == "function" then
        local okClass, _, cf = pcall(UnitClass, unit)
        if okClass and type(cf) == "string" and not IsSecret(cf) and cf ~= "" then
            classFile = cf
        end
    end

    local faction = nil
    if NS.GetUnitFaction then
        local okUF, uf = pcall(NS.GetUnitFaction, unit)
        if okUF and type(uf) == "string" and not IsSecret(uf) and uf ~= "" then
            faction = uf
        end
    end

    local isSameFaction = nil
    if NS.IsUnitSameFaction then
        local okFaction, same = pcall(NS.IsUnitSameFaction, unit)
        if okFaction and not IsSecret(same) and type(same) == "boolean" then
            isSameFaction = same
        end
    end

    local level = nil
    if type(UnitLevel) == "function" then
        local okLevel, lvl = pcall(UnitLevel, unit)
        if okLevel and not IsSecret(lvl) and type(lvl) == "number" and lvl > 0 then
            level = math.floor(lvl)
        end
    end

    local guildName = nil
    if type(GetGuildInfo) == "function" then
        local okGuild, gName = pcall(GetGuildInfo, unit)
        if okGuild and type(gName) == "string" and not IsSecret(gName) then
            local cleanedGuild = string.match(gName, "^%s*(.-)%s*$")
            if cleanedGuild and cleanedGuild ~= "" then
                guildName = cleanedGuild
            end
        end
    end

    return {
        name = normName,
        key = key,
        classFile = classFile,
        faction = faction,
        isSameFaction = isSameFaction,
        level = level,
        guildName = guildName,
    }
end

local function PruneRecentEnemyMeta(now)
    local count = 0
    for key, info in pairs(recentEnemyMeta) do
        if type(info) ~= "table" or (now - (info.lastSeen or 0)) > RECENT_ENEMY_META_TTL then
            recentEnemyMeta[key] = nil
        else
            count = count + 1
        end
    end

    if count > MAX_RECENT_ENEMY_META then
        local entries = {}
        for key, info in pairs(recentEnemyMeta) do
            entries[#entries + 1] = {
                key = key,
                lastSeen = info.lastSeen or 0,
            }
        end
        table.sort(entries, function(a, b)
            return a.lastSeen < b.lastSeen
        end)
        local toRemove = count - MAX_RECENT_ENEMY_META
        for i = 1, toRemove do
            recentEnemyMeta[entries[i].key] = nil
        end
    end
end

local function CacheRecentEnemyMeta(meta)
    if not meta or not meta.key then
        return
    end
    local now = Now()
    local existing = recentEnemyMeta[meta.key]
    recentEnemyMeta[meta.key] = {
        name = meta.name,
        targetClass = meta.classFile or (existing and existing.targetClass) or nil,
        targetFaction = meta.faction or (existing and existing.targetFaction) or nil,
        guildName = meta.guildName or (existing and existing.guildName) or nil,
        lastSeen = now,
    }
    if (now - lastEnemyMetaPrune) >= 30 then
        lastEnemyMetaPrune = now
        PruneRecentEnemyMeta(now)
    end
end

local function TrackAggressor(unit, preExtractedMeta)
    if not IsOpenWorld() then
        return
    end
    if IsSecret(unit) or type(unit) ~= "string" or unit == "" then
        return
    end

    local meta = preExtractedMeta or ExtractUnitMeta(unit)
    if not meta or meta.isSameFaction ~= false then
        return
    end
    if IsUnitDeadOrGhostSafe(unit) then
        return
    end

    local engaged = false
    if type(UnitIsUnit) == "function" then
        local okTarget, targetingPlayer = pcall(UnitIsUnit, unit .. "target", "player")
        if okTarget and not IsSecret(targetingPlayer) and targetingPlayer == true then
            engaged = true
        end
    end
    if not engaged and unit == "target" and IsPlayerInCombat() then
        engaged = true
    end
    if not engaged then
        return
    end

    local now = Now()
    CacheRecentEnemyMeta(meta)

    local existing = recentAggressors[meta.key]
    recentAggressors[meta.key] = {
        key = meta.key,
        name = meta.name,
        targetClass = meta.classFile or (existing and existing.targetClass) or nil,
        targetFaction = meta.faction or (existing and existing.targetFaction) or nil,
        guildName = meta.guildName or (existing and existing.guildName) or nil,
        lastInteraction = now,
    }

    if IsAliveTrackableUnit(unit) and IsUnitHostile(unit) and (IsPlayerInCombat() or unit == "target") then
        local existingSeen = seenAliveInCombat[meta.key]
        seenAliveInCombat[meta.key] = {
            name = meta.name,
            targetClass = meta.classFile or (type(existingSeen) == "table" and existingSeen.targetClass) or nil,
            targetFaction = meta.faction or (type(existingSeen) == "table" and existingSeen.targetFaction) or nil,
            guildName = meta.guildName or (type(existingSeen) == "table" and existingSeen.guildName) or nil,
            seenAt = now,
        }
    end
end

local function CollectNearbyVisibleAllies()
    local inRaid = false
    if type(IsInRaid) == "function" then
        local okRaid, val = pcall(IsInRaid)
        if okRaid and not IsSecret(val) and val == true then
            inRaid = true
        end
    end

    local inGroup = inRaid
    if not inGroup and type(IsInGroup) == "function" then
        local okGroup, val = pcall(IsInGroup)
        if okGroup and not IsSecret(val) and val == true then
            inGroup = true
        end
    end

    if not inGroup then
        return {}, 1
    end

    local prefix = inRaid and "raid" or "party"
    local maxCount
    if inRaid then
        maxCount = 40
        if type(GetNumGroupMembers) == "function" then
            local okNum, num = pcall(GetNumGroupMembers)
            if okNum and not IsSecret(num) and type(num) == "number" and num >= 0 then
                maxCount = math.min(40, math.floor(num))
            end
        end
    else
        maxCount = 4
    end

    local maxAllies = math.max(0, (NS.KILL_MAX_NAMES or 5) - 1)
    local allies = {}
    local seenAllyKeys = {}
    local totalAllyCount = 1

    for i = 1, maxCount do
        local u = prefix .. i
        local isSelf = false
        if type(UnitIsUnit) == "function" then
            local okSelf, same = pcall(UnitIsUnit, u, "player")
            if okSelf and not IsSecret(same) and same == true then
                isSelf = true
            end
        end

        if not isSelf then
            local exists = false
            if type(UnitExists) == "function" then
                local okExists, ex = pcall(UnitExists, u)
                if okExists and not IsSecret(ex) and ex then
                    exists = true
                end
            end

            if exists and not IsUnitDeadOrGhostSafe(u) then
                local visible = true
                if type(UnitIsVisible) == "function" then
                    local okVis, vis = pcall(UnitIsVisible, u)
                    if not okVis or IsSecret(vis) or vis ~= true then
                        visible = false
                    end
                end

                if visible then
                    totalAllyCount = totalAllyCount + 1

                    if #allies < maxAllies then
                        local allyName = nil
                        if NS.GetUnitNameNormalized then
                            local okName, val = pcall(NS.GetUnitNameNormalized, u)
                            if okName and type(val) == "string" and not IsSecret(val) and val ~= "" then
                                allyName = val
                            end
                        end

                        local allyKey = allyName and NS.NameKey and NS.NameKey(allyName) or nil
                        if allyName and allyKey and not seenAllyKeys[allyKey] then
                            seenAllyKeys[allyKey] = true

                            local allyClass = nil
                            if type(UnitClass) == "function" then
                                local okClass, _, cf = pcall(UnitClass, u)
                                if okClass and type(cf) == "string" and not IsSecret(cf) and cf ~= "" then
                                    allyClass = cf
                                end
                            end

                            local isGuildmate = false
                            if type(UnitIsInMyGuild) == "function" then
                                local okGuild, inGuild = pcall(UnitIsInMyGuild, u)
                                if okGuild and not IsSecret(inGuild) and inGuild == true then
                                    isGuildmate = true
                                end
                            end

                            allies[#allies + 1] = {
                                name = allyName,
                                classFile = allyClass,
                                isGuildmate = isGuildmate,
                            }
                        end
                    end
                end
            end
        end
    end

    return allies, totalAllyCount
end

local function GetActiveAggressorsSnapshot()
    TrackAggressor("target")

    local sweptAnyPlateToken = false
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local okPlates, plates = pcall(C_NamePlate.GetNamePlates)
        if okPlates and not IsSecret(plates) and type(plates) == "table" then
            for i = 1, #plates do
                local plate = plates[i]
                if type(plate) == "table" and not IsSecret(plate) then
                    local token = plate.namePlateUnitToken
                    if type(token) == "string" and not IsSecret(token) and token ~= "" then
                        sweptAnyPlateToken = true
                        TrackAggressor(token)
                    end
                end
            end
        end
    end

    if not sweptAnyPlateToken and type(UnitExists) == "function" then
        for i = 1, 40 do
            local token = "nameplate" .. i
            local okEx, ex = pcall(UnitExists, token)
            if okEx and not IsSecret(ex) and ex then
                TrackAggressor(token)
            end
        end
    end

    local now = Now()
    local window = NS.AGGRESSOR_WINDOW or 15
    local active = {}
    for key, info in pairs(recentAggressors) do
        if type(info) ~= "table" or (now - (info.lastInteraction or 0)) > window then
            recentAggressors[key] = nil
        else
            active[#active + 1] = info
        end
    end

    table.sort(active, function(a, b)
        local ta = a.lastInteraction or 0
        local tb = b.lastInteraction or 0
        if ta ~= tb then
            return ta > tb
        end
        return (a.name or "") < (b.name or "")
    end)

    local maxNames = NS.KILL_MAX_NAMES or 5
    local top5 = {}
    local limit = math.min(maxNames, #active)
    for i = 1, limit do
        local item = active[i]
        top5[i] = {
            key = item.key,
            name = item.name,
            targetClass = item.targetClass,
            targetFaction = item.targetFaction,
            guildName = item.guildName,
        }
    end

    return top5, #active
end

local function RecordDirectKill(victimRawName, victimMeta)
    if not IsOpenWorld() then
        return
    end
    if IsSecret(victimRawName) or type(victimRawName) ~= "string" then
        return
    end

    local normName = NS.NormalizeName and NS.NormalizeName(victimRawName) or nil
    local victimKey = normName and NS.NameKey and NS.NameKey(normName) or nil
    if not normName or not victimKey then
        return
    end

    local now = Now()
    local cooldown = NS.KILL_COOLDOWN or 5
    local zone = GetCurrentZoneName()
    local entry = (NS.DB and NS.DB.GetEntry) and NS.DB:GetEntry(victimKey) or nil

    local lastPersonal = lastPersonalKill[victimKey]
    if not lastPersonal or (now - lastPersonal) >= cooldown then
        lastPersonalKill[victimKey] = now

        local cachedMeta = recentEnemyMeta[victimKey]
        local aggMeta = recentAggressors[victimKey]
        local meta = {
            name = (victimMeta and victimMeta.name)
                or (cachedMeta and cachedMeta.name)
                or (aggMeta and aggMeta.name)
                or (entry and entry.name)
                or normName,
            targetClass = (victimMeta and (victimMeta.targetClass or victimMeta.classFile))
                or (cachedMeta and cachedMeta.targetClass)
                or (aggMeta and aggMeta.targetClass)
                or (entry and entry.targetClass)
                or nil,
            targetFaction = (victimMeta and (victimMeta.targetFaction or victimMeta.faction))
                or (cachedMeta and cachedMeta.targetFaction)
                or (aggMeta and aggMeta.targetFaction)
                or (entry and entry.targetFaction)
                or (NS.GetEnemyFaction and NS.GetEnemyFaction())
                or nil,
            guildName = (victimMeta and victimMeta.guildName)
                or (cachedMeta and cachedMeta.guildName)
                or (aggMeta and aggMeta.guildName)
                or nil,
        }

        local allies, allyCount = CollectNearbyVisibleAllies()
        local _, activeEnemyCount = GetActiveAggressorsSnapshot()
        local enemyCount = math.max(1, activeEnemyCount or 0)

        if NS.DB and NS.DB.RecordPersonalKill then
            NS.DB:RecordPersonalKill(meta, allies, allyCount, enemyCount, time(), zone)
        end

        recentAggressors[victimKey] = nil
        seenAliveInCombat[victimKey] = nil
    end

    if not entry or entry.listType ~= NS.LIST_KOS then
        return
    end

    local lastSent = lastOutboundKill[victimKey]
    if lastSent and (now - lastSent) < cooldown then
        return
    end
    lastOutboundKill[victimKey] = now

    local okInfo, playerName, playerClass = pcall(NS.GetPlayerInfo)
    if not okInfo or IsSecret(playerName) or type(playerName) ~= "string" or playerName == "" then
        return
    end
    if IsSecret(playerClass) or type(playerClass) ~= "string" then
        playerClass = nil
    end

    if NS.Comm and NS.Comm.BroadcastKill then
        NS.Comm:BroadcastKill(entry.name, playerName, playerClass, zone)
    end

    Detector:HandleIncomingKill(entry.name, playerName, playerClass, zone)
end

local function HandlePlayerDead()
    if not IsOpenWorld() then
        return
    end

    local top5, totalEnemies = GetActiveAggressorsSnapshot()
    if #top5 > 0 then
        local _, allyCount = CollectNearbyVisibleAllies()
        if NS.DB and NS.DB.RecordPersonalDeath then
            NS.DB:RecordPersonalDeath(top5, allyCount, totalEnemies, time(), GetCurrentZoneName())
        end
    end

    recentAggressors = {}
    seenAliveInCombat = {}
end

local function ObserveEnemyLifeState(unit, meta, entry)
    if not IsOpenWorld() then
        return
    end
    if not meta or not meta.key then
        return
    end
    if not IsAliveTrackableUnit(unit) then
        return
    end

    local now = Now()
    local key = meta.key

    if IsUnitDead(unit) then
        local seenInfo = seenAliveInCombat[key]
        if seenInfo then
            seenAliveInCombat[key] = nil
            local seenAt = type(seenInfo) == "table" and seenInfo.seenAt or (type(seenInfo) == "number" and seenInfo or 0)
            if (now - seenAt) <= ALIVE_KILL_WINDOW then
                local mergedMeta = {
                    name = meta.name or (type(seenInfo) == "table" and seenInfo.name) or nil,
                    targetClass = meta.classFile or (type(seenInfo) == "table" and seenInfo.targetClass) or nil,
                    targetFaction = meta.faction or (type(seenInfo) == "table" and seenInfo.targetFaction) or nil,
                    guildName = meta.guildName or (type(seenInfo) == "table" and seenInfo.guildName) or nil,
                }
                RecordDirectKill(mergedMeta.name or meta.name, mergedMeta)
            end
        end
        return
    end

    local isEnemyPlayer = (meta.isSameFaction == false)
        or (meta.isSameFaction == nil and entry and entry.listType == NS.LIST_KOS)
    if isEnemyPlayer and IsUnitHostile(unit) and IsUnitAlive(unit) and (IsPlayerInCombat() or unit == "target") then
        local existing = seenAliveInCombat[key]
        seenAliveInCombat[key] = {
            name = meta.name,
            targetClass = meta.classFile or (type(existing) == "table" and existing.targetClass) or nil,
            targetFaction = meta.faction or (type(existing) == "table" and existing.targetFaction) or nil,
            guildName = meta.guildName or (type(existing) == "table" and existing.guildName) or nil,
            seenAt = now,
        }
    end
end

local function ScanUnit(unit)
    if not IsOpenWorld() then
        return
    end

    local meta = ExtractUnitMeta(unit)
    if not meta then
        return
    end

    local entry = (NS.DB and NS.DB.GetEntry) and NS.DB:GetEntry(meta.key) or nil

    if meta.isSameFaction == false then
        if NS.DB and NS.DB.RecordRecentlySeen then
            NS.DB:RecordRecentlySeen({
                name = meta.name,
                targetClass = meta.classFile,
                targetFaction = meta.faction,
                level = meta.level,
                guildName = meta.guildName,
                zone = GetCurrentZoneName(),
                timestamp = time(),
            })
        end
        CacheRecentEnemyMeta(meta)
        TrackAggressor(unit, meta)
    end

    if entry then
        if meta.faction and NS.DB and NS.DB.UpdateTargetFaction then
            NS.DB:UpdateTargetFaction(entry.key, meta.faction)
        end
        HandleDetectedEntry(entry, meta.classFile, meta.isSameFaction, meta.faction)
    end

    ObserveEnemyLifeState(unit, meta, entry)
end

local function CheckUnitHealthOrFlags(unit)
    if not IsOpenWorld() then
        return
    end
    if not IsKillObserveUnit(unit) then
        return
    end

    local meta = ExtractUnitMeta(unit)
    if not meta then
        return
    end

    local entry = (NS.DB and NS.DB.GetEntry) and NS.DB:GetEntry(meta.key) or nil
    if meta.isSameFaction == false then
        CacheRecentEnemyMeta(meta)
        TrackAggressor(unit, meta)
    end
    ObserveEnemyLifeState(unit, meta, entry)
end

local function HandleHonorGainChat(msg)
    if IsSecret(msg) or type(msg) ~= "string" then
        return
    end

    if not honorGainPatterns then
        honorGainPatterns = BuildHonorGainPatterns()
    end

    for i = 1, #honorGainPatterns do
        local victimName = string.match(msg, honorGainPatterns[i])
        if victimName and victimName ~= "" then
            RecordDirectKill(victimName)
            return
        end
    end

    if not selfKillPattern then
        selfKillPattern = BuildSelfKillPattern()
    end

    local slainName = string.match(msg, selfKillPattern)
    if slainName and slainName ~= "" then
        RecordDirectKill(slainName)
    end
end

local function UpdateSightingFromEntry(sighting, entry)
    local updated = false
    local targetClass = entry.targetClass or sighting.targetClass
    local targetFaction = entry.targetFaction or sighting.targetFaction

    if sighting.listType ~= entry.listType then
        sighting.listType = entry.listType
        updated = true
    end
    if entry.listType == NS.LIST_KOS and sighting.isSameFaction ~= false then
        sighting.isSameFaction = false
        updated = true
    end
    if sighting.name ~= entry.name then
        sighting.name = entry.name
        updated = true
    end
    if sighting.targetClass ~= targetClass then
        sighting.targetClass = targetClass
        updated = true
    end
    if sighting.targetFaction ~= targetFaction then
        sighting.targetFaction = targetFaction
        updated = true
    end
    if sighting.reason ~= entry.reason then
        sighting.reason = entry.reason
        updated = true
    end
    if sighting.addedBy ~= entry.addedBy then
        sighting.addedBy = entry.addedBy
        updated = true
    end
    if sighting.addedByClass ~= entry.addedByClass then
        sighting.addedByClass = entry.addedByClass
        updated = true
    end

    return updated
end

local function SyncRecentSightings()
    if next(recentSightings) == nil then
        return
    end

    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    local showWatch = settings.showWatchedInSightings == true
    local showSameFactionWatch = settings.showSameFactionWatchInSightings == true
    local changed = false

    for key, sighting in pairs(recentSightings) do
        local entry = (NS.DB and NS.DB.GetEntry) and NS.DB:GetEntry(key) or nil
        if not entry then
            recentSightings[key] = nil
            changed = true
        elseif entry.listType == NS.LIST_WATCH then
            if (not showWatch) or (sighting.isSameFaction == true and not showSameFactionWatch) then
                recentSightings[key] = nil
                changed = true
            elseif UpdateSightingFromEntry(sighting, entry) then
                changed = true
            end
        elseif entry.listType == NS.LIST_KOS then
            if UpdateSightingFromEntry(sighting, entry) then
                changed = true
            end
        else
            recentSightings[key] = nil
            changed = true
        end
    end

    if next(recentSightings) == nil then
        StopCleanupTicker()
    end

    if changed then
        RefreshSightingsUI(true)
    end
end

local function OnListUpdated()
    if not (NS.DB and NS.DB.GetEntry) then
        return
    end

    SyncRecentSightings()
end

local function OnSettingsUpdated()
    SyncRecentSightings()
end

local function CheckGroupForWatchedPlayers()
    local inRaid = false
    if type(IsInRaid) == "function" then
        local okRaid, val = pcall(IsInRaid)
        if okRaid and not IsSecret(val) and val == true then
            inRaid = true
        end
    end

    local inGroup = inRaid
    if not inGroup and type(IsInGroup) == "function" then
        local okGroup, val = pcall(IsInGroup)
        if okGroup and not IsSecret(val) and val == true then
            inGroup = true
        end
    end

    if not inGroup then
        notifiedGroupKeys = {}
        return
    end

    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    if settings.notifyGroupWatch == false then
        return
    end

    if not (NS.DB and NS.DB.GetEntry) then
        return
    end

    local prefix = inRaid and "raid" or "party"
    local maxCount
    if inRaid then
        if type(GetNumGroupMembers) == "function" then
            local okNum, num = pcall(GetNumGroupMembers)
            if okNum and not IsSecret(num) and type(num) == "number" and num >= 0 then
                maxCount = num
            else
                maxCount = 40
            end
        else
            maxCount = 40
        end
    else
        maxCount = 4
    end

    local currentKeys = {}
    for i = 1, maxCount do
        local unit = prefix .. i
        local isSelf = false
        if type(UnitIsUnit) == "function" then
            local okSelf, same = pcall(UnitIsUnit, unit, "player")
            if okSelf and not IsSecret(same) and same == true then
                isSelf = true
            end
        end

        if not isSelf then
            local normName = nil
            if NS.GetUnitNameNormalized then
                local okNorm, val = pcall(NS.GetUnitNameNormalized, unit)
                if okNorm and type(val) == "string" and not IsSecret(val) then
                    normName = val
                end
            end

            local key = normName and NS.NameKey and NS.NameKey(normName) or nil
            if key then
                currentKeys[key] = true
                if not notifiedGroupKeys[key] then
                    local entry = NS.DB:GetEntry(key)
                    if entry and entry.listType == NS.LIST_WATCH then
                        notifiedGroupKeys[key] = true

                        local classFile = nil
                        if type(UnitClass) == "function" then
                            local okClass, _, cf = pcall(UnitClass, unit)
                            if okClass and type(cf) == "string" and not IsSecret(cf) and cf ~= "" then
                                classFile = cf
                            end
                        end
                        if classFile and NS.DB.UpdateTargetClass then
                            NS.DB:UpdateTargetClass(entry.key, classFile)
                        end

                        local memberFaction = nil
                        if NS.GetUnitFaction then
                            local okFaction, mf = pcall(NS.GetUnitFaction, unit)
                            if okFaction and type(mf) == "string" and not IsSecret(mf) and mf ~= "" then
                                memberFaction = mf
                            end
                        end
                        if memberFaction and NS.DB.UpdateTargetFaction then
                            NS.DB:UpdateTargetFaction(entry.key, memberFaction)
                        end

                        local groupType = inRaid and "Raid" or "Party"
                        local memberColored = NS.ColorByClass
                            and NS.ColorByClass(entry.name, classFile or entry.targetClass)
                            or entry.name
                        local adderColored = NS.ColorByClass
                            and NS.ColorByClass(entry.addedBy or "Unknown", entry.addedByClass)
                            or (entry.addedBy or "Unknown")
                        local reason = (entry.reason and entry.reason ~= "") and entry.reason or "No reason given"

                        if NS.Print then
                            NS.Print(string.format("%s member %s is on the watch list.", groupType, memberColored))
                        end
                        if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
                            DEFAULT_CHAT_FRAME:AddMessage(string.format("%s (%s)", reason, adderColored), 1.0, 0.88, 0.35)
                        elseif type(print) == "function" then
                            print(string.format("%s (%s)", reason, adderColored))
                        end
                    end
                end
            end
        end
    end

    for key in pairs(notifiedGroupKeys) do
        if not currentKeys[key] then
            notifiedGroupKeys[key] = nil
        end
    end
end

local function OnWorldStateChanged(isOpenWorld)
    if isOpenWorld == nil then
        isOpenWorld = IsOpenWorld()
    end
    if not isOpenWorld then
        recentSightings = {}
        seenAliveInCombat = {}
        recentAggressors = {}
        StopCleanupTicker()
        RefreshSightingsUI(true)
    end
    CheckGroupForWatchedPlayers()
end

local function OnEvent(_, event, arg1)
    if event == "GROUP_ROSTER_UPDATE" or event == "GROUP_JOINED" then
        CheckGroupForWatchedPlayers()
        return
    end
    if not IsOpenWorld() then
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then
        ScanUnit("mouseover")
    elseif event == "PLAYER_TARGET_CHANGED" then
        ScanUnit("target")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        ScanUnit(arg1)
    elseif event == "UNIT_TARGET" then
        if type(arg1) == "string" and not IsSecret(arg1) then
            if string.match(arg1, "^party%d+$") or string.match(arg1, "^raid%d+$") then
                ScanUnit(arg1 .. "target")
            elseif arg1 == "target" or IsNameplateUnit(arg1) then
                TrackAggressor(arg1)
            end
        end
    elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED" then
        if type(arg1) == "string" and not IsSecret(arg1) then
            if arg1 == "target" or IsNameplateUnit(arg1) then
                TrackAggressor(arg1)
            end
        end
    elseif event == "UNIT_HEALTH" or event == "UNIT_FLAGS" then
        CheckUnitHealthOrFlags(arg1)
    elseif event == "CHAT_MSG_COMBAT_HONOR_GAIN" or event == "CHAT_MSG_SYSTEM" then
        HandleHonorGainChat(arg1)
    elseif event == "PLAYER_DEAD" then
        HandlePlayerDead()
    end
end

function Detector:CheckUnit(unit)
    ScanUnit(unit)
end

function Detector:HandleIncomingKill(victimName, killerName, killerClass, zone)
    if type(victimName) ~= "string" or IsSecret(victimName) then
        return
    end
    if type(killerName) ~= "string" or IsSecret(killerName) then
        return
    end
    if not (NS.DB and NS.DB.GetEntry) then
        return
    end

    local victimKey = NS.NameKey(victimName)
    local normKiller = NS.NormalizeName(killerName)
    local killerKey = normKiller and NS.NameKey(normKiller)
    if not victimKey or not killerKey then
        return
    end

    local entry = NS.DB:GetEntry(victimKey)
    if not entry or entry.listType ~= NS.LIST_KOS then
        return
    end

    local now = Now()
    local cooldown = NS.KILL_COOLDOWN or 5
    local lastAnnounced = lastKillAnnounced[victimKey]
    if lastAnnounced and (now - lastAnnounced) < cooldown then
        return
    end

    local validKillerClass = (type(killerClass) == "string" and not IsSecret(killerClass) and killerClass ~= "") and killerClass or nil
    local sanitizedZone = SanitizeZone(zone)
    local maxNames = NS.KILL_MAX_NAMES or 5
    local bucket = pendingKills[victimKey]
    local isNewBucket = false

    if not bucket then
        bucket = {
            victimName = entry.name,
            victimClass = entry.targetClass,
            reason = entry.reason,
            addedBy = entry.addedBy,
            addedByClass = entry.addedByClass,
            timestamp = time(),
            zone = sanitizedZone,
            killers = {},
            killerKeys = {},
        }
        pendingKills[victimKey] = bucket
        isNewBucket = true
    end

    bucket.zone = bucket.zone or sanitizedZone

    if not bucket.killerKeys[killerKey] and #bucket.killers < maxNames then
        bucket.killerKeys[killerKey] = true
        table.insert(bucket.killers, {
            name = normKiller,
            classFile = validKillerClass,
        })
    end

    if isNewBucket then
        local window = NS.KILL_AGGREGATE_WINDOW or 1.2
        if C_Timer and C_Timer.After then
            C_Timer.After(window, function()
                FlushKillBucket(victimKey)
            end)
        else
            FlushKillBucket(victimKey)
        end
    end
end

function Detector:GetRecentSightings()
    if not IsOpenWorld() then
        return {}
    end

    local now = Now()
    local list = {}

    for _, sighting in pairs(recentSightings) do
        if sighting.expiresAt and sighting.expiresAt > now then
            table.insert(list, sighting)
        end
    end

    table.sort(list, function(a, b)
        if a.lastSeen ~= b.lastSeen then
            return a.lastSeen > b.lastSeen
        end
        return (a.name or "") < (b.name or "")
    end)

    return list
end

function Detector:CheckGroupForWatchedPlayers()
    CheckGroupForWatchedPlayers()
end

function Detector:TriggerTestAlert()
    local okInfo, playerName, playerClass = pcall(NS.GetPlayerInfo)
    if not okInfo or IsSecret(playerName) or type(playerName) ~= "string" or playerName == "" then
        playerName = "Guildmaster"
    end
    if not okInfo or IsSecret(playerClass) or type(playerClass) ~= "string" or playerClass == "" then
        playerClass = "PALADIN"
    end

    local sampleEntry = {
        key = "arthas menethil",
        name = "Arthas Menethil",
        listType = NS.LIST_KOS,
        targetClass = "ROGUE",
        targetFaction = (NS.GetEnemyFaction and NS.GetEnemyFaction()) or "Horde",
        reason = "Ganked guildies in Stranglethorn Vale",
        addedBy = playerName,
        addedByClass = playerClass,
    }

    if NS.FireCallback then
        NS.FireCallback("ALERT_TRIGGERED", sampleEntry, true)
    end

    if NS.Sightings and NS.Sightings.ShowAlert then
        pcall(NS.Sightings.ShowAlert, NS.Sightings, sampleEntry, true)
    end

    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    local fallbackID = (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959
    PlayConfiguredAlertSound(
        settings.kosSoundName or "Raid Warning",
        settings.kosSoundChannel or "Master",
        fallbackID
    )
end

function Detector:TriggerTestWatchAlert()
    local okInfo, playerName, playerClass = pcall(NS.GetPlayerInfo)
    if not okInfo or IsSecret(playerName) or type(playerName) ~= "string" or playerName == "" then
        playerName = "Guildmaster"
    end
    if not okInfo or IsSecret(playerClass) or type(playerClass) ~= "string" or playerClass == "" then
        playerClass = "PALADIN"
    end

    local sampleEntry = {
        key = "jamais vu",
        name = "Jamais Vu",
        listType = NS.LIST_WATCH,
        targetClass = "PRIEST",
        targetFaction = (NS.GetPlayerFaction and NS.GetPlayerFaction()) or "Alliance",
        reason = "Steals mining nodes while others fight mobs",
        addedBy = playerName,
        addedByClass = playerClass,
    }

    if NS.FireCallback then
        NS.FireCallback("ALERT_TRIGGERED", sampleEntry, true)
    end

    if NS.Sightings and NS.Sightings.ShowAlert then
        pcall(NS.Sightings.ShowAlert, NS.Sightings, sampleEntry, true)
    end

    local settings = (NS.DB and NS.DB:GetSettings()) or {}
    local fallbackID = (SOUNDKIT and SOUNDKIT.MAP_PING) or 3175
    PlayConfiguredAlertSound(
        settings.watchSoundName or "Map Ping",
        settings.watchSoundChannel or "Master",
        fallbackID
    )
end

function Detector:Init()
    if initialized then
        return
    end
    initialized = true

    selfKillPattern = BuildSelfKillPattern()
    honorGainPatterns = BuildHonorGainPatterns()

    eventFrame = CreateFrame("Frame")
    eventFrame:SetScript("OnEvent", OnEvent)
    SafeRegisterEvent(eventFrame, "UPDATE_MOUSEOVER_UNIT")
    SafeRegisterEvent(eventFrame, "PLAYER_TARGET_CHANGED")
    SafeRegisterEvent(eventFrame, "NAME_PLATE_UNIT_ADDED")
    SafeRegisterEvent(eventFrame, "UNIT_TARGET")
    SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_START")
    SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_SUCCEEDED")
    SafeRegisterEvent(eventFrame, "UNIT_HEALTH")
    SafeRegisterEvent(eventFrame, "UNIT_FLAGS")
    SafeRegisterEvent(eventFrame, "CHAT_MSG_SYSTEM")
    SafeRegisterEvent(eventFrame, "CHAT_MSG_COMBAT_HONOR_GAIN")
    SafeRegisterEvent(eventFrame, "PLAYER_DEAD")
    SafeRegisterEvent(eventFrame, "GROUP_ROSTER_UPDATE")
    SafeRegisterEvent(eventFrame, "GROUP_JOINED")

    if NS.RegisterCallback then
        NS.RegisterCallback("LIST_UPDATED", OnListUpdated)
        NS.RegisterCallback("SETTINGS_UPDATED", OnSettingsUpdated)
        NS.RegisterCallback("WORLD_STATE_CHANGED", OnWorldStateChanged)
    end
end
