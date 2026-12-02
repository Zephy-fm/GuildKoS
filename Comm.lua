local _, NS = ...

NS.Comm = {}

local MAX_PAYLOAD_BYTES = 255
local MAX_ZONE_LEN = 32
local SEND_INTERVAL = 0.15
local SYNC_REQUEST_COOLDOWN = 10
local SYNC_FORCE_COOLDOWN = 3
local AUTO_CATCHUP_COOLDOWN = 15

local UNESCAPE_MAP = {
    ["\\"] = "\\",
    ["t"] = "\t",
    ["n"] = "\n",
    ["r"] = "\r",
}

local commFrame = CreateFrame("Frame")
local highQueue = {}
local bulkQueue = {}
local elapsedSinceSend = 0
local queueRunning = false

local seenPeers = {}
local peerCount = 0
local lastSyncTime = nil
local lastSyncRequestAt = 0

local pendingOfferToken = 0
local pendingOfferMeta = nil
local pendingCatchupToken = 0
local pendingCatchupTarget = nil
local lastAutoCatchupAt = 0

local function IsMessagingLockedDown()
    if C_ChatInfo and type(C_ChatInfo.InChatMessagingLockdown) == "function" then
        local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
        if ok and locked then
            return true
        end
    end
    return false
end

local function RegisterPrefix(prefix)
    if C_ChatInfo and type(C_ChatInfo.RegisterAddonMessagePrefix) == "function" then
        local ok, result = pcall(C_ChatInfo.RegisterAddonMessagePrefix, prefix)
        if ok then
            return result
        end
        return false
    elseif type(RegisterAddonMessagePrefix) == "function" then
        local ok, result = pcall(RegisterAddonMessagePrefix, prefix)
        if ok then
            return result
        end
        return false
    end
    return false
end

local function SendAddonPayload(prefix, payload)
    if not IsInGuild or not IsInGuild() then
        return false
    end
    if IsMessagingLockedDown() then
        return false
    end
    if not payload or payload == "" or #payload > MAX_PAYLOAD_BYTES then
        return false
    end
    if C_ChatInfo and type(C_ChatInfo.SendAddonMessage) == "function" then
        local ok, result = pcall(C_ChatInfo.SendAddonMessage, prefix, payload, "GUILD")
        if ok then
            return result
        end
        return false
    elseif type(SendAddonMessage) == "function" then
        local ok, result = pcall(SendAddonMessage, prefix, payload, "GUILD")
        if ok then
            return result
        end
        return false
    end
    return false
end

local function EscapeField(val)
    local s = tostring(val or "")
    s = s:gsub("\\", "\\\\")
    s = s:gsub("\t", "\\t")
    s = s:gsub("\n", "\\n")
    s = s:gsub("\r", "\\r")
    return s
end

local function UnescapeField(s)
    if not s then
        return ""
    end
    return (s:gsub("\\([\\tnr])", UNESCAPE_MAP))
end

local function SplitFields(msg)
    local fields = {}
    local start = 1
    while true do
        local pos = string.find(msg, "\t", start, true)
        if not pos then
            fields[#fields + 1] = UnescapeField(string.sub(msg, start))
            break
        end
        fields[#fields + 1] = UnescapeField(string.sub(msg, start, pos - 1))
        start = pos + 1
    end
    return fields
end

-- Trim a UTF-8 string cleanly so we don't split multi-byte characters
local function TrimUTF8(str, maxBytes)
    if #str <= maxBytes then
        return str
    end
    local cut = maxBytes
    while cut > 0 do
        local b = string.byte(str, cut)
        -- If next byte (cut + 1) is a UTF-8 continuation byte (0x80..0xBF), step back
        local nextByte = string.byte(str, cut + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then
            break
        end
        cut = cut - 1
    end
    return string.sub(str, 1, cut)
end

local function FitEscapedField(rawStr, maxBytes)
    if maxBytes <= 0 or not rawStr or rawStr == "" then
        return ""
    end
    local escaped = EscapeField(rawStr)
    if #escaped <= maxBytes then
        return escaped
    end
    local limit = math.min(#rawStr, maxBytes)
    while limit > 0 do
        local candidate = TrimUTF8(rawStr, limit)
        escaped = EscapeField(candidate)
        if #escaped <= maxBytes then
            return escaped
        end
        limit = limit - 1
    end
    return ""
end

local function SanitizeZoneForComm(rawZone)
    if type(rawZone) ~= "string" or NS.IsSecretValue(rawZone) then
        return ""
    end
    local cleaned = rawZone:gsub("[\r\n\t]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    if #cleaned > MAX_ZONE_LEN then
        cleaned = TrimUTF8(cleaned, MAX_ZONE_LEN)
        cleaned = cleaned:gsub("%s+$", "")
    end
    return cleaned
end

local function SanitizeKillerClassForComm(rawClass)
    if type(rawClass) ~= "string" or NS.IsSecretValue(rawClass) then
        return ""
    end
    local cleaned = rawClass:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    if cleaned == "" or #cleaned > 20 or not cleaned:match("^[A-Z]+$") then
        return ""
    end
    return cleaned
end

local function BuildUpsertPayload(entry)
    local prefix = table.concat({
        "U",
        EscapeField(entry.name),
        EscapeField(entry.listType),
        EscapeField(entry.addedBy),
        EscapeField(entry.addedByClass),
        tostring(tonumber(entry.addedAt) or 0),
        tostring(tonumber(entry.updatedAt) or 0),
        EscapeField(entry.updatedBy),
        EscapeField(entry.targetClass),
    }, "\t") .. "\t"

    local faction = NS.NormalizeFaction and NS.NormalizeFaction(entry.targetFaction) or nil
    if not faction and entry.listType == NS.LIST_KOS and NS.GetEnemyFaction then
        faction = NS.GetEnemyFaction()
    end
    local factionSuffix = ""
    if faction == "Alliance" then
        factionSuffix = "\tA"
    elseif faction == "Horde" then
        factionSuffix = "\tH"
    end

    local remaining = MAX_PAYLOAD_BYTES - #prefix - #factionSuffix
    if remaining < 0 then
        factionSuffix = ""
        remaining = MAX_PAYLOAD_BYTES - #prefix
        if remaining < 0 then
            return nil
        end
    end

    local rawReason = tostring(entry.reason or "")
    local escapedReason = EscapeField(rawReason)
    if #escapedReason > remaining then
        -- Shrink rawReason until its escaped form fits within remaining bytes
        local limit = math.min(#rawReason, remaining)
        while limit > 0 do
            local candidate = TrimUTF8(rawReason, limit)
            escapedReason = EscapeField(candidate)
            if #escapedReason <= remaining then
                break
            end
            limit = limit - 1
        end
        if #escapedReason > remaining then
            escapedReason = ""
        end
    end

    return prefix .. escapedReason .. factionSuffix
end

local function BuildDeletePayload(nameKey, deletedAt, deletedBy)
    local payload = table.concat({
        "D",
        EscapeField(nameKey),
        tostring(tonumber(deletedAt) or time()),
        EscapeField(deletedBy),
    }, "\t")
    if #payload > MAX_PAYLOAD_BYTES then
        return nil
    end
    return payload
end

local function BuildKillHistoryPayload(nameKey, rec)
    local key = NS.NameKey(nameKey)
    local ts = tonumber(rec and rec.timestamp)
    if not key or not ts or ts <= 0 or type(rec.killers) ~= "table" or #rec.killers == 0 then
        return nil
    end

    local baseHeader = table.concat({
        "KH",
        EscapeField(key),
        tostring(math.floor(ts)),
    }, "\t") .. "\t"

    local maxZoneBudget = math.min(64, MAX_PAYLOAD_BYTES - #baseHeader - 16)
    local sanitizedZone = SanitizeZoneForComm(rec.zone)
    local escapedZone = (maxZoneBudget > 0 and sanitizedZone ~= "")
        and FitEscapedField(sanitizedZone, maxZoneBudget)
        or ""

    local prefix = baseHeader .. escapedZone .. "\t"
    local remaining = MAX_PAYLOAD_BYTES - #prefix
    if remaining <= 0 then
        return nil
    end

    local maxKillers = NS.KILL_MAX_NAMES or 5
    local encodedParts = {}
    local usedBytes = 0

    for i = 1, #rec.killers do
        if #encodedParts >= maxKillers then
            break
        end
        local k = rec.killers[i]
        if type(k) == "table" then
            local rawName = NS.NormalizeName(k.name)
            if rawName then
                rawName = rawName:gsub("[;:]+", "")
                rawName = NS.NormalizeName(rawName)
            end
            if rawName then
                local cleanClass = SanitizeKillerClassForComm(k.classFile)
                local token = EscapeField(rawName) .. ":" .. cleanClass
                local sepLen = (#encodedParts > 0) and 1 or 0
                if usedBytes + sepLen + #token <= remaining then
                    encodedParts[#encodedParts + 1] = token
                    usedBytes = usedBytes + sepLen + #token
                elseif #encodedParts == 0 then
                    local nameBudget = remaining - 1 - #cleanClass
                    local fittedName = (nameBudget > 0) and FitEscapedField(rawName, nameBudget) or ""
                    if fittedName ~= "" then
                        encodedParts[1] = fittedName .. ":" .. cleanClass
                        usedBytes = #encodedParts[1]
                    else
                        fittedName = FitEscapedField(rawName, remaining - 1)
                        if fittedName ~= "" then
                            encodedParts[1] = fittedName .. ":"
                            usedBytes = #encodedParts[1]
                        end
                    end
                    break
                else
                    break
                end
            end
        end
    end

    if #encodedParts == 0 then
        return nil
    end

    local payload = prefix .. table.concat(encodedParts, ";")
    if #payload > MAX_PAYLOAD_BYTES then
        return nil
    end
    return payload
end

local function ParseKillersEncoded(killersEncoded)
    local killers = {}
    if type(killersEncoded) ~= "string" or killersEncoded == "" then
        return killers
    end
    local maxKillers = NS.KILL_MAX_NAMES or 5
    for token in string.gmatch(killersEncoded, "[^;]+") do
        if #killers >= maxKillers then
            break
        end
        local colonPos = string.find(token, ":", 1, true)
        local rawName, rawClass
        if colonPos then
            rawName = string.sub(token, 1, colonPos - 1)
            rawClass = string.sub(token, colonPos + 1)
        else
            rawName = token
            rawClass = nil
        end
        local normName = NS.NormalizeName(rawName)
        if normName then
            local cleanClass = SanitizeKillerClassForComm(rawClass)
            killers[#killers + 1] = {
                name = normName,
                classFile = (cleanClass ~= "" and cleanClass) or nil,
            }
        end
    end
    return killers
end

local function OnQueueUpdate(_, elapsed)
    elapsedSinceSend = elapsedSinceSend + elapsed
    if elapsedSinceSend < SEND_INTERVAL then
        return
    end
    elapsedSinceSend = 0

    if #highQueue == 0 and #bulkQueue == 0 then
        queueRunning = false
        commFrame:SetScript("OnUpdate", nil)
        return
    end

    if IsMessagingLockedDown() then
        return
    end

    local payload
    if #highQueue > 0 then
        payload = table.remove(highQueue, 1)
    elseif #bulkQueue > 0 then
        payload = table.remove(bulkQueue, 1)
    end

    if payload then
        SendAddonPayload(NS.COMM_PREFIX, payload)
    end

    if #highQueue == 0 and #bulkQueue == 0 then
        queueRunning = false
        commFrame:SetScript("OnUpdate", nil)
    end
end

local function Enqueue(payload, isBulk)
    if not payload or payload == "" or #payload > MAX_PAYLOAD_BYTES then
        return
    end
    if not IsInGuild or not IsInGuild() then
        return
    end

    if isBulk then
        bulkQueue[#bulkQueue + 1] = payload
    else
        highQueue[#highQueue + 1] = payload
    end

    if not queueRunning then
        queueRunning = true
        elapsedSinceSend = SEND_INTERVAL
        commFrame:SetScript("OnUpdate", OnQueueUpdate)
    end
end

local function RecordPeer(sender)
    local senderKey = NS.NameKey(sender)
    if not senderKey then
        return
    end
    local isNew = (seenPeers[senderKey] == nil)
    seenPeers[senderKey] = time()
    if isNew then
        peerCount = peerCount + 1
    end
end

local function QueueSyncEntries(peerMaxTs, peerCountRemote)
    local entries = NS.DB:GetAllRawEntries()
    local _, ourCount = NS.DB:GetSyncMeta()
    local sendAll = (peerMaxTs == 0) or (peerCountRemote == 0) or (ourCount > peerCountRemote)

    for key, entry in pairs(entries) do
        if type(entry) == "table" then
            local ts = entry.deleted
                and (tonumber(entry.deletedAt) or tonumber(entry.updatedAt) or 0)
                or (tonumber(entry.updatedAt) or tonumber(entry.addedAt) or 0)
            if sendAll or ts > peerMaxTs then
                if entry.deleted then
                    local payload = BuildDeletePayload(
                        entry.key or key,
                        entry.deletedAt or entry.updatedAt or time(),
                        entry.deletedBy or ""
                    )
                    if payload then
                        Enqueue(payload, true)
                    end
                else
                    local payload = BuildUpsertPayload(entry)
                    if payload then
                        Enqueue(payload, true)
                    end
                end
            end

            if not entry.deleted and entry.listType == NS.LIST_KOS and type(entry.killHistory) == "table" then
                local entryKey = entry.key or key
                for i = 1, #entry.killHistory do
                    local rec = entry.killHistory[i]
                    if type(rec) == "table" then
                        local recTs = tonumber(rec.timestamp) or 0
                        if sendAll or recTs > peerMaxTs then
                            local khPayload = BuildKillHistoryPayload(entryKey, rec)
                            if khPayload then
                                Enqueue(khPayload, true)
                            end
                        end
                    end
                end
            end
        end
    end
end

local function ScheduleCatchupSync(targetMaxTs, targetCount, minDelay)
    local now = GetTime and GetTime() or time()
    if lastAutoCatchupAt > 0 and (now - lastAutoCatchupAt) < AUTO_CATCHUP_COOLDOWN then
        return
    end

    if pendingCatchupTarget then
        if targetMaxTs > pendingCatchupTarget.maxTs then
            pendingCatchupTarget.maxTs = targetMaxTs
        end
        if targetCount > pendingCatchupTarget.count then
            pendingCatchupTarget.count = targetCount
        end
        return
    end

    pendingCatchupToken = pendingCatchupToken + 1
    local myToken = pendingCatchupToken
    pendingCatchupTarget = {
        maxTs = targetMaxTs,
        count = targetCount,
    }

    local baseDelay = minDelay or 1.5
    local delay = baseDelay + math.random() * 2.0
    local function ExecuteCatchup()
        if myToken ~= pendingCatchupToken or not pendingCatchupTarget then
            return
        end
        local target = pendingCatchupTarget
        pendingCatchupTarget = nil

        local curMaxTs, curCount = NS.DB:GetSyncMeta()
        if curMaxTs >= target.maxTs and curCount >= target.count then
            return
        end

        local fireNow = GetTime and GetTime() or time()
        if lastAutoCatchupAt > 0 and (fireNow - lastAutoCatchupAt) < AUTO_CATCHUP_COOLDOWN then
            return
        end

        if NS.Comm:RequestSync(false) then
            lastAutoCatchupAt = fireNow
        end
    end

    if C_Timer and C_Timer.After then
        C_Timer.After(delay, ExecuteCatchup)
    else
        ExecuteCatchup()
    end
end

local function HandleSyncRequest(fields)
    local peerMaxTs = tonumber(fields[2]) or 0
    local peerCountRemote = tonumber(fields[3]) or 0
    local ourMaxTs, ourCount = NS.DB:GetSyncMeta()

    -- If we were waiting to ask a newer peer for catch-up, and another behind
    -- guildmate just sent an SR at or below our baseline, their reply on GUILD
    -- will cover us too — suppress our redundant SR.
    if pendingCatchupTarget and peerMaxTs <= ourMaxTs and peerCountRemote <= ourCount then
        pendingCatchupToken = pendingCatchupToken + 1
        pendingCatchupTarget = nil
    end

    -- Two-way catch-up: if this peer advertises newer or additional data,
    -- schedule a jittered SR so they broadcast what we are missing.
    local peerIsAhead = (peerMaxTs > ourMaxTs) or (peerCountRemote > ourCount)
    if peerIsAhead then
        ScheduleCatchupSync(peerMaxTs, peerCountRemote)
    end

    if ourCount == 0 then
        return
    end

    local shouldRespond = (ourMaxTs > peerMaxTs)
        or (ourCount > peerCountRemote)
        or (peerMaxTs == 0 and ourCount > 0)
    if not shouldRespond then
        return
    end

    pendingOfferToken = pendingOfferToken + 1
    local myToken = pendingOfferToken
    pendingOfferMeta = {
        peerMaxTs = peerMaxTs,
        peerCount = peerCountRemote,
        ourMaxTs = ourMaxTs,
        ourCount = ourCount,
    }

    local delay = 0.5 + math.random() * 1.7
    local function ExecuteOffer()
        if myToken ~= pendingOfferToken or not pendingOfferMeta then
            return
        end
        local meta = pendingOfferMeta
        pendingOfferMeta = nil

        local curMaxTs, curCount = NS.DB:GetSyncMeta()
        if curCount == 0 then
            return
        end

        local offerPayload = table.concat({
            "SO",
            tostring(curMaxTs),
            tostring(curCount),
        }, "\t")
        Enqueue(offerPayload, false)
        QueueSyncEntries(meta.peerMaxTs, meta.peerCount)
        lastSyncTime = time()
        NS.FireCallback("SYNC_STATUS_UPDATED")
    end

    if C_Timer and C_Timer.After then
        C_Timer.After(delay, ExecuteOffer)
    else
        ExecuteOffer()
    end
end

local function HandleSyncOffer(fields)
    local offerMaxTs = tonumber(fields[2]) or 0
    local offerCount = tonumber(fields[3]) or 0

    if pendingOfferMeta then
        if offerMaxTs >= pendingOfferMeta.ourMaxTs and offerCount >= pendingOfferMeta.ourCount then
            pendingOfferToken = pendingOfferToken + 1
            pendingOfferMeta = nil
        end
    end

    -- If another guildmate advertises newer/more data in an SO, wait slightly longer
    -- so any in-flight broadcast stream can finish before deciding whether to request catch-up
    local ourMaxTs, ourCount = NS.DB:GetSyncMeta()
    if offerMaxTs > ourMaxTs or offerCount > ourCount then
        ScheduleCatchupSync(offerMaxTs, offerCount, 4.5)
    end

    lastSyncTime = time()
    NS.FireCallback("SYNC_STATUS_UPDATED")
end

local function HandleAddonMessage(prefix, message, channel, sender)
    if NS.IsSecretValue(prefix) or prefix ~= NS.COMM_PREFIX then
        return
    end
    if NS.IsSecretValue(channel) or channel ~= "GUILD" then
        return
    end
    if not message or NS.IsSecretValue(message) or message == "" then
        return
    end
    if NS.IsSecretValue(sender) then
        return
    end

    -- Ignore our own echoed guild addon messages
    local playerName = NS.GetPlayerInfo()
    local senderKey = NS.NameKey(sender)
    local playerKey = NS.NameKey(playerName)
    if senderKey and playerKey and senderKey == playerKey then
        return
    end

    RecordPeer(sender)

    local fields = SplitFields(message)
    local msgType = fields[1]

    if msgType == "U" then
        local targetFaction = NS.NormalizeFaction and NS.NormalizeFaction(fields[11]) or nil
        NS.DB:UpsertEntry({
            name = fields[2],
            listType = fields[3],
            addedBy = fields[4],
            addedByClass = fields[5],
            addedAt = tonumber(fields[6]),
            updatedAt = tonumber(fields[7]),
            updatedBy = fields[8],
            targetClass = fields[9],
            reason = fields[10] or "",
            targetFaction = targetFaction,
        }, true)
        lastSyncTime = time()
        NS.FireCallback("SYNC_STATUS_UPDATED")
    elseif msgType == "D" then
        NS.DB:DeleteEntry(fields[2], fields[4], tonumber(fields[3]), true)
        lastSyncTime = time()
        NS.FireCallback("SYNC_STATUS_UPDATED")
    elseif msgType == "K" then
        local victimName = fields[2]
        local killerName = fields[3]
        local killerClass = fields[4]
        local zone = fields[5]
        if NS.Detector and NS.Detector.HandleIncomingKill then
            NS.Detector:HandleIncomingKill(victimName, killerName, killerClass, zone)
        end
        NS.FireCallback("SYNC_STATUS_UPDATED")
    elseif msgType == "KH" then
        local nameKey = fields[2]
        local timestamp = tonumber(fields[3])
        local zone = fields[4]
        local killers = ParseKillersEncoded(fields[5])
        if nameKey and nameKey ~= "" and timestamp and #killers > 0 then
            NS.DB:RecordKill(nameKey, killers, timestamp, zone, true)
        end
        lastSyncTime = time()
        NS.FireCallback("SYNC_STATUS_UPDATED")
    elseif msgType == "SR" then
        HandleSyncRequest(fields)
        NS.FireCallback("SYNC_STATUS_UPDATED")
    elseif msgType == "SO" then
        HandleSyncOffer(fields)
    end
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

function NS.Comm:Init()
    RegisterPrefix(NS.COMM_PREFIX)
    SafeRegisterEvent(commFrame, "CHAT_MSG_ADDON")
    commFrame:SetScript("OnEvent", function(_, event, prefix, message, channel, sender)
        if event == "CHAT_MSG_ADDON" then
            HandleAddonMessage(prefix, message, channel, sender)
        end
    end)
end

function NS.Comm:BroadcastUpsert(entry)
    if not entry then
        return
    end
    local payload = BuildUpsertPayload(entry)
    if payload then
        Enqueue(payload, false)
    end
end

function NS.Comm:BroadcastDelete(key, deletedAt, deletedBy)
    if not key then
        return
    end
    local payload = BuildDeletePayload(key, deletedAt, deletedBy)
    if payload then
        Enqueue(payload, false)
    end
end

function NS.Comm:BroadcastKillHistoryRecord(nameKey, rec)
    if not nameKey or type(rec) ~= "table" then
        return false
    end
    local payload = BuildKillHistoryPayload(nameKey, rec)
    if payload and #payload <= MAX_PAYLOAD_BYTES then
        Enqueue(payload, true)
        return true
    end
    return false
end

function NS.Comm:BroadcastKill(victimName, killerName, killerClass, zone)
    local normVictim = NS.NormalizeName(victimName)
    local normKiller = NS.NormalizeName(killerName)
    if not normVictim or not normKiller then
        return
    end
    local prefix = table.concat({
        "K",
        EscapeField(normVictim),
        EscapeField(normKiller),
        EscapeField(killerClass),
    }, "\t")
    if #prefix > MAX_PAYLOAD_BYTES then
        return
    end
    local payload = prefix
    local sanitizedZone = SanitizeZoneForComm(zone)
    if sanitizedZone ~= "" then
        local remaining = MAX_PAYLOAD_BYTES - #prefix - 1
        if remaining > 0 then
            local escapedZone = FitEscapedField(sanitizedZone, remaining)
            if escapedZone ~= "" then
                payload = prefix .. "\t" .. escapedZone
            end
        end
    end
    if #payload <= MAX_PAYLOAD_BYTES then
        Enqueue(payload, false)
    end
end

function NS.Comm:RequestSync(force)
    if not IsInGuild or not IsInGuild() then
        return false
    end

    local now = GetTime and GetTime() or time()
    local cooldown = force and SYNC_FORCE_COOLDOWN or SYNC_REQUEST_COOLDOWN
    if lastSyncRequestAt > 0 and (now - lastSyncRequestAt) < cooldown then
        return false
    end
    lastSyncRequestAt = now

    local maxTs, count
    if force then
        maxTs, count = 0, 0
    else
        maxTs, count = NS.DB:GetSyncMeta()
    end

    local payload = table.concat({
        "SR",
        tostring(maxTs),
        tostring(count),
    }, "\t")
    Enqueue(payload, false)
    NS.FireCallback("SYNC_STATUS_UPDATED")
    return true
end

function NS.Comm:GetSyncStatus()
    return {
        peerCount = peerCount,
        lastSyncTime = lastSyncTime,
    }
end
