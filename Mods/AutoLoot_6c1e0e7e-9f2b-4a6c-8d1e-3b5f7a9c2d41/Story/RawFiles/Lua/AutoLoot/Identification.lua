-- AutoLoot/Identification.lua
-- Loremaster checks, magnifying glass verification, and automated item identification

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
local CONFIG = AutoLoot.CONFIG or _G.CONFIG

local function Log(msg)
    if AutoLoot and AutoLoot.Log then
        AutoLoot.Log(msg)
    else
        local cfg = AutoLoot.CONFIG or _G.CONFIG or CONFIG
        if cfg and cfg.DEBUG then
            Ext.Utils.Print("[AutoLoot] " .. tostring(msg))
        end
    end
end

local function Short(g)
    if g == nil then return "?" end
    local ok, s = pcall(tostring, g)
    if not ok or type(s) ~= "string" then return "?" end
    return string.sub(s, 1, 8)
end

local function IsMagnifyingGlass(iguid, it)
    if not it and iguid then
        local SafeGetItem = SafeGetItemEntity or (AutoLoot and AutoLoot.SafeGetItemEntity) or _G.SafeGetItemEntity
        if SafeGetItem then
            it = SafeGetItem(iguid)
        end
    end
    if not it then
        if iguid then
            local tmpl = tostring(Osi.GetTemplate(iguid) or ""):lower()
            if tmpl:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true) or tmpl:find("identifying", 1, true) then
                return true
            end
        end
        return false
    end

    local tmpl = tostring(it.CurrentTemplate and it.CurrentTemplate.Id or it.RootTemplate and it.RootTemplate.Id or ""):lower()
    local tmplName = tostring(it.CurrentTemplate and it.CurrentTemplate.Name or it.RootTemplate and it.RootTemplate.Name or ""):lower()
    local stat = tostring(it.StatsId or (it.Stats and it.Stats.Name) or ""):lower()
    local osiTmpl = iguid and tostring(Osi.GetTemplate(iguid) or ""):lower() or ""

    if stat:find("identifying", 1, true)
       or stat:find("magnifying", 1, true)
       or tmpl:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true)
       or tmpl:find("identifying", 1, true)
       or tmplName:find("identifying", 1, true)
       or osiTmpl:find("identifying", 1, true)
       or osiTmpl:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true) then
        return true
    end
    return false
end

local function GetPartyCharacters()
    local partyChars = {}
    local seenChars = {}
    local function addChar(g)
        if not g or g == "" or IsNullGuid(g) or not IsPlayerOrPartyMember(g, true) then return end
        local ok, dead = pcall(Osi.CharacterIsDead, g)
        if not ok or dead == 1 or dead == true then return end
        local norm = (type(NormalizeGuid) == "function" and NormalizeGuid(g)) or g
        if not seenChars[norm] then
            seenChars[norm] = true
            table.insert(partyChars, norm)
        end
    end

    -- 1. Cached players from AutoLoot
    if type(GetCachedPlayers) == "function" then
        for _, p in ipairs(GetCachedPlayers()) do addChar(p) end
    end

    -- 2. Active players from AutoLoot.State
    for g, _ in pairs(AutoLoot.State or {}) do addChar(g) end

    -- 3. Extender GetAllCharacterGuids (fallback only if no players found)
    if #partyChars == 0 then
        local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
                    or (_G.HasActiveLevel and _G.HasActiveLevel())
        if hasLvl then
            pcall(function()
                local guids = Ext.Entity.GetAllCharacterGuids()
                if guids then
                    for _, g in ipairs(guids) do
                        local SafeGetChar = SafeGetCharacterEntity or (AutoLoot and AutoLoot.SafeGetCharacterEntity) or _G.SafeGetCharacterEntity
                        local ch = (SafeGetChar and SafeGetChar(g)) or nil
                        if ch and (ch.IsPlayer or ch.InParty) then
                            addChar(ch.MyGuid or g)
                        end
                    end
                end
            end)
        end
    end

    return partyChars
end

local function GetAllPartyInventoryItems()
    local result = {}
    local seen = {}

    local function addItemsFromEntity(ent)
        if not ent then return end
        local ok, items = pcall(function() return ent:GetInventoryItems() end)
        if ok and items then
            for _, ig in ipairs(items) do
                if ig and not seen[ig] then
                    seen[ig] = true
                    table.insert(result, ig)
                    -- Check if sub-container (backpack, pouch, etc.)
                    local SafeGetItem = SafeGetItemEntity or (AutoLoot and AutoLoot.SafeGetItemEntity) or _G.SafeGetItemEntity
                    local it = nil
                    if type(ig) == "string" and SafeGetItem then
                        it = SafeGetItem(ig)
                    elseif type(ig) == "number" and ig ~= 0 then
                        pcall(function() it = Ext.Entity.GetItem(ig) end)
                    end
                    if it then
                        addItemsFromEntity(it)
                    end
                end
            end
        end
    end

    local partyChars = GetPartyCharacters()

    for _, pg in ipairs(partyChars) do
        local ch = (type(SafeGetCharacterEntity) == "function" and SafeGetCharacterEntity(pg))
                or (AutoLoot and AutoLoot.SafeGetCharacterEntity and AutoLoot.SafeGetCharacterEntity(pg))
                or nil
        if ch then
            addItemsFromEntity(ch)
        end

        local getCont = AutoLoot.GetContainerContents or _G.GetContainerContents
        if getCont then
            local extra = nil
            pcall(function() extra = getCont(pg, true) end)
            if extra then
                for _, ig in ipairs(extra) do
                    if ig and not seen[ig] then
                        seen[ig] = true
                        table.insert(result, ig)
                    end
                end
            end
        end
    end

    return result, partyChars
end

local function HasMagnifyingGlass(allItems, partyChars)
    for _, ig in ipairs(allItems) do
        if IsMagnifyingGlass(ig) then
            return true
        end
    end

    for _, pg in ipairs(partyChars) do
        local count = 0
        pcall(function() count = Osi.CharacterGetItemTemplateCount(pg, "32288ce4-3d8d-46b3-a655-598350a96201", 0) end)
        if count and count > 0 then return true end
        pcall(function() count = Osi.CharacterGetItemTemplateCount(pg, "TOOL_IdentifyingGlass_32288ce4-3d8d-46b3-a655-598350a96201", 0) end)
        if count and count > 0 then return true end
    end

    return false
end

AutoLoot.PartyHasMagnifyingGlass = function()
    return HasMagnifyingGlass(GetAllPartyInventoryItems())
end

local function GetMaxLoremaster(partyChars)
    local maxL = 0

    for _, p in ipairs(partyChars) do
        local l = 0
        pcall(function() l = Osi.CharacterGetAbility(p, "Loremaster") or 0 end)
        if not l or l == 0 then
            local ch = (type(SafeGetCharacterEntity) == "function" and SafeGetCharacterEntity(p))
                    or (AutoLoot and AutoLoot.SafeGetCharacterEntity and AutoLoot.SafeGetCharacterEntity(p))
                    or nil
            if ch and ch.Stats and type(ch.Stats.Loremaster) == "number" then
                l = ch.Stats.Loremaster
            end
        end
        if l and l > maxL then maxL = l end
    end
    return maxL
end

AutoLoot.GetPartyMaxLoremaster = function()
    return GetMaxLoremaster(GetPartyCharacters())
end

AutoLoot.GetItemRequiredLoremaster = function(it)
    local lvl = 1
    if it and it.Stats then
        if type(it.Stats.Level) == "number" and it.Stats.Level > 0 then
            lvl = it.Stats.Level
        elseif type(it.Stats.StatsLevel) == "number" and it.Stats.StatsLevel > 0 then
            lvl = it.Stats.StatsLevel
        end
    end
    if lvl >= 18 then return 5
    elseif lvl >= 15 then return 4
    elseif lvl >= 11 then return 3
    elseif lvl >= 7 then return 2
    else return 1 end
end

local function ItemNeedsIdentification(itemGuid, it)
    if not it and itemGuid then
        local isEquip = false
        pcall(function() isEquip = (Osi.ItemIsEquipable(itemGuid) == 1) end)
        if not isEquip then return false end
        local SafeGetItem = SafeGetItemEntity or (AutoLoot and AutoLoot.SafeGetItemEntity) or _G.SafeGetItemEntity
        if SafeGetItem then it = SafeGetItem(itemGuid) end
    end
    if not it or not it.Stats then return false end

    -- Extender property: it.Stats.IsIdentified (0 = unidentified, 1 = identified)
    local isId = nil
    pcall(function() isId = it.Stats.IsIdentified end)
    if isId == nil then
        pcall(function() isId = it.IsIdentified end)
    end
    local isUnidentified = isId == 0 or isId == false or isId == "0"
    if not isUnidentified then
        return false -- Already identified
    end

    return true
end

local function ReadIdentifiedState(it)
    local isId = nil
    pcall(function() isId = it.Stats.IsIdentified end)
    if isId == nil then
        pcall(function() isId = it.IsIdentified end)
    end
    return isId
end

local function GetIdentificationItemEntity(itemGuid)
    local normalizedGuid = (type(NormalizeGuid) == "function" and NormalizeGuid(itemGuid)) or itemGuid
    local candidates = { itemGuid }
    if normalizedGuid and normalizedGuid ~= itemGuid then
        table.insert(candidates, normalizedGuid)
    end

    for _, guid in ipairs(candidates) do
        local ok, entity = pcall(Ext.Entity.GetItem, guid)
        if ok and entity and entity.MyGuid then return entity end
    end

    local SafeGetItem = SafeGetItemEntity or (AutoLoot and AutoLoot.SafeGetItemEntity) or _G.SafeGetItemEntity
    return SafeGetItem and SafeGetItem(itemGuid) or nil
end

local function AutoIdentifyItem(itemGuid, charGuid, allowUnknownState, partyLoremaster)
    local function Skip(reason)
        if allowUnknownState then
            local once = (AutoLoot and AutoLoot.LogOnce) or _G.LogOnce
            if once then
                once("autoident:" .. tostring(reason),
                    string.format("Auto-identify skipped for %s: %s", Short(itemGuid or ""), reason))
            else
                Log(string.format("Auto-identify skipped for %s: %s", Short(itemGuid or ""), reason))
            end
        end
        return false
    end

    if not itemGuid or itemGuid == "" then return Skip("missing item GUID") end

    -- Only equipable items (weapons, armor, shields, rings, etc.) can ever be unidentified
    local isEquip = false
    local equipOk, equipError = pcall(function() isEquip = (Osi.ItemIsEquipable(itemGuid) == 1) end)
    if not equipOk then return Skip("ItemIsEquipable failed: " .. tostring(equipError)) end
    if not isEquip then return Skip("item is not equipable") end

    local isDestroyed = false
    pcall(function() isDestroyed = (Osi.ItemIsDestroyed(itemGuid) == 1) end)
    if isDestroyed then return Skip("item is destroyed") end

    charGuid = charGuid or (type(GetAnyActivePlayerGuid) == "function" and GetAnyActivePlayerGuid()) or (type(GetPartyLeaderGuid) == "function" and GetPartyLeaderGuid())
    if not charGuid then return Skip("no party character available") end

    local it = GetIdentificationItemEntity(itemGuid)
    if not it then return Skip("item entity is unavailable") end

    local identifiedBefore = ReadIdentifiedState(it)
    if identifiedBefore == 1 or identifiedBefore == true or identifiedBefore == "1" then
        return Skip("item already reports identified state " .. tostring(identifiedBefore))
    end
    if not ItemNeedsIdentification(itemGuid, it) and not (allowUnknownState and identifiedBefore == nil) then
        return Skip("item does not report an unidentified state (state " .. tostring(identifiedBefore) .. ")")
    end

    if partyLoremaster == nil then
        if not AutoLoot.PartyHasMagnifyingGlass(charGuid) then
            return Skip("party has no identifying glass")
        end
        partyLoremaster = AutoLoot.GetPartyMaxLoremaster(charGuid)
    end
    local reqLoremaster = AutoLoot.GetItemRequiredLoremaster(it)
    if partyLoremaster < reqLoremaster then
        return Skip(string.format("Loremaster too low (required %d, party %d)", reqLoremaster, partyLoremaster))
    end

    local norm = (type(NormalizeGuid) == "function" and NormalizeGuid(itemGuid)) or itemGuid
    local setOk, setError = pcall(function() Osi.NRD_ItemSetIdentified(itemGuid, 1) end)
    if norm and norm ~= itemGuid then
        local normalizedOk, normalizedError = pcall(function() Osi.NRD_ItemSetIdentified(norm, 1) end)
        if not normalizedOk and not setOk then
            setError = tostring(setError) .. "; normalized GUID: " .. tostring(normalizedError)
        end
        setOk = setOk or normalizedOk
    end
    local afterNative = GetIdentificationItemEntity(itemGuid) or it
    local nativeState = ReadIdentifiedState(afterNative)
    if not setOk or nativeState == false or nativeState == 0 or nativeState == "0" then
        -- NRD_ItemSetIdentified comes from Script Extender. Keep a vanilla
        -- Osiris fallback so auto-identification still works if it is absent.
        local vanillaOk, vanillaError = pcall(function() Osi.ItemSetIdentified(itemGuid, 1) end)
        if not vanillaOk and norm and norm ~= itemGuid then
            vanillaOk = pcall(function() Osi.ItemSetIdentified(norm, 1) end)
        end
        if vanillaOk then
            setOk, setError = true, nil
        else
            setError = tostring(setError) .. "; ItemSetIdentified: " .. tostring(vanillaError)
        end
    end
    local syncOk, syncError = pcall(function()
        Osi.ItemSetForceSynch(itemGuid, 1)
        if norm and norm ~= itemGuid then
            Osi.ItemSetForceSynch(norm, 1)
        end
    end)
    local refreshed = GetIdentificationItemEntity(itemGuid) or it
    local identifiedAfter = refreshed and ReadIdentifiedState(refreshed) or nil

    local statsId = tostring(it.StatsId or (it.Stats and it.Stats.Name) or "Item")
    if identifiedAfter == 1 or identifiedAfter == true or identifiedAfter == "1" then
        pcall(function() Osi.PlaySound(charGuid, "UI_Game_Party_Equip") end)
        Log(string.format("Auto-identified item %s (%s, Level %s, Req Loremaster %d, Party %d; state %s -> %s)",
            Short(itemGuid), statsId, tostring((it.Stats and it.Stats.Level) or "?"),
            reqLoremaster, partyLoremaster, tostring(identifiedBefore), tostring(identifiedAfter)))
        return true
    end

    Log(string.format("Auto-identification unconfirmed for %s (%s): state %s -> %s, NRD call %s%s, force sync %s%s",
        Short(itemGuid), tostring(it.StatsId or (it.Stats and it.Stats.Name) or "Item"),
        tostring(identifiedBefore), tostring(identifiedAfter),
        tostring(setOk), setError and (": " .. tostring(setError)) or "",
        tostring(syncOk), syncError and (": " .. tostring(syncError)) or ""))
    return false
end

AutoLoot.AutoIdentifyItem = AutoIdentifyItem

AutoLoot.AutoIdentifyPartyInventory = function()
    local allItems, partyChars = GetAllPartyInventoryItems()
    if #allItems == 0 then
        Log("Auto-identify inventory scan skipped: no party inventory items found")
        return
    end

    local hasGlass = HasMagnifyingGlass(allItems, partyChars)
    if not hasGlass then
        local once = (AutoLoot and AutoLoot.LogOnce) or _G.LogOnce
        if once then
            once("autoident:scan:no-glass", "Auto-identify inventory scan skipped: party has no identifying glass")
        else
            Log("Auto-identify inventory scan skipped: party has no identifying glass")
        end
        return
    end

    local charGuid = (type(GetAnyActivePlayerGuid) == "function" and GetAnyActivePlayerGuid()) or (type(GetPartyLeaderGuid) == "function" and GetPartyLeaderGuid())
    local partyLoremaster = GetMaxLoremaster(partyChars)
    local count = 0
    local attempted = 0
    for _, ig in ipairs(allItems) do
        attempted = attempted + 1
        if AutoIdentifyItem(ig, charGuid, false, partyLoremaster) then
            count = count + 1
        end
    end
    Log(string.format("Auto-identify inventory scan complete: checked %d item(s), identified %d", attempted, count))
end

-- Export identification to _G
_G.PartyHasMagnifyingGlass = AutoLoot.PartyHasMagnifyingGlass
_G.GetPartyMaxLoremaster = AutoLoot.GetPartyMaxLoremaster
_G.GetItemRequiredLoremaster = AutoLoot.GetItemRequiredLoremaster
_G.AutoIdentifyItem = AutoLoot.AutoIdentifyItem
_G.AutoIdentifyPartyInventory = AutoLoot.AutoIdentifyPartyInventory
