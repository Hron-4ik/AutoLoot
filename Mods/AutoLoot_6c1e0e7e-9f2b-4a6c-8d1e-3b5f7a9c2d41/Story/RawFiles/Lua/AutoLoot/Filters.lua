-- AutoLoot/Filters.lua
-- Item filtering, keyword analysis, proxy checks, forbidden item detection, and rarity validation

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
local CONFIG = AutoLoot.CONFIG or _G.CONFIG
local MODE_OFF = _G.MODE_OFF or 0
local MODE_NORMAL = _G.MODE_NORMAL or 1
local MODE_STEAL = _G.MODE_STEAL or 2
local HasUseAction = AutoLoot.HasUseAction or _G.HasUseAction
local IsContainerLocked = AutoLoot.IsContainerLocked or _G.IsContainerLocked
local MatchesKeywordSet = AutoLoot.MatchesKeywordSet or _G.MatchesKeywordSet
local IsUsefulBarrel = nil
local GEM_PATTERNS = {
    "loot_gem", "diamond", "sapphire", "emerald", "pearl", "black_pearl",
    "malachite", "amethyst", "garnet", "topaz", "onyx", "tourmaline", "aquamarine",
    "opal", "jewel"
}
_G.GEM_PATTERNS = GEM_PATTERNS
AutoLoot.GEM_PATTERNS = GEM_PATTERNS

local JUNK_PATTERNS = {
    "plate", "dish", "bowl", "platter", "fork", "spoon", "saucer", "tray",
    "knife", "cutlery", "tableware",
    "chalice", "goblet", "jug", "pitcher", "pottery",
    "candlestick", "candelabra", "candelab", "hourglass",
    "hair_brush", "hair_comb", "toy_soldier", "toy_blocks",
    "pipe_smoking",
    "painting", "portrait", "picture", "shrinepainting",
    "broken_", "_broken", "ruined_", "_ruined", "debris_", "damaged_", "trash_", "junk_"
}
_G.JUNK_PATTERNS = JUNK_PATTERNS
AutoLoot.JUNK_PATTERNS = JUNK_PATTERNS
local NOT_GOLD_CURRENCY_KEYWORDS = AutoLoot.NOT_GOLD_CURRENCY_KEYWORDS or _G.NOT_GOLD_CURRENCY_KEYWORDS or {
    "ring", "necklace", "amulet", "belt", "key",
    "arm_", "wep_", "armor", "armour", "shield", "helmet", "boots", "gloves",
    "sword", "axe", "mace", "dagger", "bow", "crossbow", "wand", "staff", "spear",
    "ore", "ingot", "bar",
    "cup", "chalice", "plate", "dish", "vase", "statue", "goblet", "pitcher", "pot",
    "chest", "barrel", "crate", "box"
}

local function IsOsirisDb(db)
    if not db then return false end
    local str = tostring(db)
    if str:find("Proxy") then return false end
    local ok, fn = pcall(function() return db.Get end)
    return ok and type(fn) == "function"
end

local function IsGoldItem(guid, sId, tmpl)
    local s = tostring(sId or ""):lower()
    local t = tostring(tmpl or ""):lower()

    if s == "" and t == "" and (not guid or guid == "") then return false end

    for _, kw in ipairs(NOT_GOLD_CURRENCY_KEYWORDS) do
        if (s ~= "" and s:find(kw, 1, true)) or (t ~= "" and t:find(kw, 1, true)) then
            return false
        end
    end

    if s == "gold" or s == "_gold" or s:match("^gold_") or s:match("_gold$") or s:find("currency", 1, true) then
        return true
    end

    if t:find("loot_gold", 1, true) or t:find("^gold_") or t == "gold" then
        return true
    end

    -- If tmpl is a GUID, resolve it via Ext.Template.GetTemplate
    if Ext.Template and Ext.Template.GetTemplate and #t >= 32 then
        local ok, tObj = pcall(Ext.Template.GetTemplate, tmpl)
        if ok and tObj and tObj.Name then
            local tName = tostring(tObj.Name):lower()
            local blocked = false
            for _, kw in ipairs(NOT_GOLD_CURRENCY_KEYWORDS) do
                if tName:find(kw, 1, true) then blocked = true; break end
            end
            if not blocked and (tName:find("loot_gold", 1, true) or tName:find("^gold_") or tName == "gold") then
                return true
            end
        end
    end

    -- If we have guid, check SafeGetItemEntity (only for items)
    local it = SafeGetItemEntity(guid)
    if it and it.RootTemplate and it.RootTemplate.Name then
        local rName = tostring(it.RootTemplate.Name):lower()
        local blocked = false
        for _, kw in ipairs(NOT_GOLD_CURRENCY_KEYWORDS) do
            if rName:find(kw, 1, true) then blocked = true; break end
        end
        if not blocked and (rName:find("loot_gold", 1, true) or rName:find("^gold_") or rName == "gold") then
            return true
        end
    end

    return false
end

local function IsItemProxy(e)
    if not e then return false end
    if type(e) ~= "table" and type(e) ~= "userdata" then return false end
    return true
end

local function GetContainerEntity(cg)
    if not cg or cg == "" then return nil, nil end
    local ent = (SafeGetItemEntity and SafeGetItemEntity(cg))
             or (AutoLoot and AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(cg))
    if ent then return ent, "item" end
    return nil, nil
end

local function GetContainerItemCount(cg)
    local ent = GetContainerEntity(cg)
    if ent then
        local ok, list = pcall(function() return ent:GetInventoryItems() end)
        if ok and type(list) == "table" and #list > 0 then return #list, list end
        ok, list = pcall(function() return ent:GetInventoryItemGuids() end)
        if ok and type(list) == "table" and #list > 0 then return #list, list end
    end
    local norm = NormalizeGuid(cg)
    if norm and norm ~= cg then
        local ent2 = GetContainerEntity(norm)
        if ent2 then
            local ok, list = pcall(function() return ent2:GetInventoryItems() end)
            if ok and type(list) == "table" and #list > 0 then return #list, list end
            ok, list = pcall(function() return ent2:GetInventoryItemGuids() end)
            if ok and type(list) == "table" and #list > 0 then return #list, list end
        end
    end
    return 0, {}
end

local function MarkContainerKnown(cg)
    if not cg or cg == "" then return false end
    if IsUsefulBarrel and IsUsefulBarrel(cg) then return false end
    local ent = GetContainerEntity(cg)
    local okA, okB = false, false
    if ent then
        okA = pcall(function() ent.Known = true end)
        okB = pcall(function() ent.IsContainer = true end)
        pcall(function()
            if ent.Flags then
                ent.Flags.Known = true
                ent.Flags.IsContainer = true
            end
        end)
    end
    pcall(function() Osi.ItemSetKnown(cg, 1) end)
    local norm = NormalizeGuid(cg)
    if norm and norm ~= cg then
        pcall(function() Osi.ItemSetKnown(norm, 1) end)
    end
    -- Notify client so client-side UI immediately marks container as WasOpened (gray icon)
    pcall(function()
        local netId = ent and ent.NetID
        if netId then
            if Ext.Net and Ext.Net.BroadcastMessage then
                Ext.Net.BroadcastMessage("AutoLoot_ContainerOpened", tostring(netId))
            elseif Ext.BroadcastMessage then
                Ext.BroadcastMessage("AutoLoot_ContainerOpened", tostring(netId))
            end
        end
    end)
    return (okA or okB) == true
end


local function RefreshShovelDatabases(force)
    if not WorldReady then return end
    if Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable() then return end
    local now = Ext.Utils.MonotonicTime()
    local last = lastShovelDbRefresh or AutoLoot.lastShovelDbRefresh or 0
    if not force and (now - last) < 4000 then return end
    lastShovelDbRefresh = now
    AutoLoot.lastShovelDbRefresh = now
    _G.lastShovelDbRefresh = now

    local function addMound(rawGuid, rewardId)
        if not rawGuid or rawGuid == "" then return end
        ShovelDirtMounds[rawGuid] = true
        local norm = NormalizeGuid(rawGuid)
        if norm and norm ~= "" then
            ShovelDirtMounds[norm] = true
        end
        if rewardId and rewardId ~= "" then
            ShovelMoundToReward[rawGuid] = rewardId
            if norm and norm ~= "" then
                ShovelMoundToReward[norm] = rewardId
            end
        end
    end

    local function addRewardObject(rawGuid, rewardId, isChar)
        if not rawGuid or rawGuid == "" then return end
        ShovelRewardObjects[rawGuid] = true
        local norm = NormalizeGuid(rawGuid)
        if norm and norm ~= "" then
            ShovelRewardObjects[norm] = true
        end
        if rewardId and rewardId ~= "" then
            ShovelObjectToReward[rawGuid] = rewardId
            if norm and norm ~= "" then
                ShovelObjectToReward[norm] = rewardId
            end
            if not ShovelRewardToObjects[rewardId] then
                ShovelRewardToObjects[rewardId] = { items = {}, characters = {} }
            end
            local function listHas(tbl, val)
                for _, v in ipairs(tbl) do if v == val then return true end end
                return false
            end
            if isChar then
                if not listHas(ShovelRewardToObjects[rewardId].characters, rawGuid) then
                    table.insert(ShovelRewardToObjects[rewardId].characters, rawGuid)
                end
            else
                if not listHas(ShovelRewardToObjects[rewardId].items, rawGuid) then
                    table.insert(ShovelRewardToObjects[rewardId].items, rawGuid)
                end
            end
        end
    end

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelArea) then
            local rows = Osi.DB_ShovelArea:Get(nil, nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = trigger, r[2] = rewardId, r[3] = dirt pile item
                    addMound(r[3], r[2])
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelRewardItemAppear) then
            local rows = Osi.DB_ShovelRewardItemAppear:Get(nil, nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = rewardId, r[2] = itemGuid, r[3] = trigger
                    addRewardObject(r[2], r[1], false)
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelRewardItemSpawn) then
            local rows = Osi.DB_ShovelRewardItemSpawn:Get(nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = rewardId, r[2] = itemGuid
                    addRewardObject(r[2], r[1], false)
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelRewardItemScatter) then
            local rows = Osi.DB_ShovelRewardItemScatter:Get(nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = rewardId, r[2] = itemGuid
                    addRewardObject(r[2], r[1], false)
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelRewardItemAdd) then
            local rows = Osi.DB_ShovelRewardItemAdd:Get(nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = rewardId, r[2] = itemGuid
                    addRewardObject(r[2], r[1], false)
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_ShovelRewardCharacterAppear) then
            local rows = Osi.DB_ShovelRewardCharacterAppear:Get(nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    -- r[1] = rewardId, r[2] = charGuid
                    addRewardObject(r[2], r[1], true)
                end
            end
        end
    end)

    pcall(function()
        if IsOsirisDb(Osi.DB_BidirShovelPileTunnel) then
            local rows = Osi.DB_BidirShovelPileTunnel:Get(nil, nil, nil, nil, nil, nil, nil)
            if rows then
                for _, r in ipairs(rows) do
                    addMound(r[3], nil)
                    addMound(r[6], nil)
                end
            end
        end
    end)
end

local function IsOffStage(guid, it, isCharacter)
    if not guid or guid == "" then return false end
    local norm = NormalizeGuid(guid)

    it = it or (isCharacter and SafeGetCharacterEntity(guid)) or SafeGetItemEntity(guid)
    if it then
        local off = false
        pcall(function()
            if it.OffStage == true or (it.Flags and it.Flags.OffStage == true) then
                off = true
            end
        end)
        if off then return true end
    end

    local okOff, isOff = pcall(Osi.ObjectIsOffStage, guid)
    if okOff and isOff == 1 then return true end
    if norm and norm ~= guid then
        local okOff2, isOff2 = pcall(Osi.ObjectIsOffStage, norm)
        if okOff2 and isOff2 == 1 then return true end
    end

    return false
end

local DIRT_PILE_TEMPLATE_UUIDS = {
    ["fa197087-94d6-4d0f-adec-b4a350c023b1"] = true, -- PUZ_SandWhitepile_A
    ["da112729-eea0-457e-8db4-8b2c664465db"] = true, -- PUZ_Forestpile_A_Dynamic
    ["340d2b77-5cdd-4e17-8758-ad35225c9ddf"] = true, -- PUZ_Dirtpile_A_Dynamic
    ["af77f97d-241e-492e-952e-f4daafc7f09a"] = true, -- UNIQUE_PUZ_Dirtpile_A
    ["02683aa2-71d0-44fc-8f0c-1eae41aec024"] = true, -- UNIQUE_PUZ_Forestpile_A
    ["a2887ae5-6f9a-43da-a235-0e44e0c450fe"] = true, -- PUZ_Dirtpile_A_Lava
    ["b229d498-d8ee-4de6-843f-7bbbe8bea89f"] = true, -- PUZ_Snowpile_A
    ["b136017e-8325-46c5-ab11-4a2013179381"] = true, -- PUZ_RubblePile_R3m_B
}

local DIRT_MOUND_KEYWORDS = {
    "dirtmound", "dirt_mound", "dirtpile", "dirt_pile",
    "sandwhitepile", "sandpile", "sand_pile",
    "forestpile", "forest_pile", "snowpile", "snow_pile", "rubblepile", "rubble_pile",
    "shallowgrave", "shallow_grave",
}

local function IsDirtMound(guid)
    if not guid or guid == "" then return false end
    local norm = NormalizeGuid(guid)

    RefreshShovelDatabases(false)
    if ShovelDirtMounds[guid] or (norm and ShovelDirtMounds[norm]) then
        return true
    end

    local tmplUuid = tostring(Osi.GetTemplate(guid) or ""):lower()
    local normTmplUuid = NormalizeGuid(tmplUuid)
    if DIRT_PILE_TEMPLATE_UUIDS[tmplUuid] or (normTmplUuid and DIRT_PILE_TEMPLATE_UUIDS[normTmplUuid]) then
        return true
    end

    local it = SafeGetItemEntity(guid)
    if not it and norm and norm ~= guid then
        it = SafeGetItemEntity(norm)
    end

    local namesToCheck = {}
    if tmplUuid ~= "" then table.insert(namesToCheck, tmplUuid) end

    if it then
        pcall(function()
            if it.RootTemplate and it.RootTemplate.Name then
                table.insert(namesToCheck, tostring(it.RootTemplate.Name):lower())
            end
        end)
        pcall(function()
            if it.StatsId then
                table.insert(namesToCheck, tostring(it.StatsId):lower())
            end
        end)
        pcall(function()
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then
                table.insert(namesToCheck, tostring(it.CustomDisplayName):lower())
            end
        end)
        pcall(function()
            if it.DisplayName and it.DisplayName ~= "" then
                table.insert(namesToCheck, tostring(it.DisplayName):lower())
            end
        end)
    end

    if Ext.Template and Ext.Template.GetTemplate and #tmplUuid >= 32 then
        pcall(function()
            local tObj = Ext.Template.GetTemplate(tmplUuid)
            if tObj and tObj.Name then
                table.insert(namesToCheck, tostring(tObj.Name):lower())
            end
        end)
    end

    for _, nameStr in ipairs(namesToCheck) do
        for _, kw in ipairs(DIRT_MOUND_KEYWORDS) do
            if nameStr:find(kw, 1, true) then
                return true
            end
        end
    end

    local isDirtTagged = false
    pcall(function()
        if Osi.IsTagged(guid, "DIRT") == 1 then
            isDirtTagged = true
        end
    end)
    if isDirtTagged then return true end

    return false
end

local function IsBuriedOrDirtMound(guid)
    if not guid or guid == "" then return false end
    local norm = NormalizeGuid(guid)

    local dug = DugUpTreasures or AutoLoot.DugUpTreasures or {}
    -- 0. Check if this treasure was already excavated / dug up
    if dug[guid] or (norm and dug[norm]) then
        return false
    end

    -- 1. Dirt mounds are ALWAYS treated as dirt mounds (never looted as containers)
    if IsDirtMound(guid) then
        return true
    end

    -- 2. Check if it is a registered shovel reward object (chest, sack, item, corpse)
    RefreshShovelDatabases(false)
    local rew = ShovelRewardObjects or AutoLoot.ShovelRewardObjects or {}
    if rew[guid] or (norm and rew[norm]) then
        -- If off-stage, it is STILL BURIED underground
        if IsOffStage(guid, nil, false) or (norm and IsOffStage(norm, nil, false)) then
            return true
        end
        -- If on-stage, it has been dug up!
        dug[guid] = true
        if norm then dug[norm] = true end
        return false
    end

    -- 3. Check if object is off-stage (hidden/buried underground)
    local it = SafeGetItemEntity(guid)
    if not it and norm and norm ~= guid then
        it = SafeGetItemEntity(norm)
    end
    if IsOffStage(guid, it, false) then
        return true
    end

    -- 4. Check if interaction is disabled by engine/script
    if it then
        local disabled = false
        pcall(function()
            if it.Flags and it.Flags.InteractionDisabled == true then
                disabled = true
            end
        end)
        if disabled then return true end
    end

    -- 5. Check Osiris tags
    local isBuriedTagged = false
    pcall(function()
        if Osi.IsTagged(guid, "BURIED") == 1 then
            isBuriedTagged = true
        end
    end)
    if isBuriedTagged and IsOffStage(guid, it, false) then return true end

    return false
end

local function IsProtectedContainer(guid)
    if not guid or guid == "" then return false end
    if IsBuriedOrDirtMound(guid) then return true end
    if #CONFIG.PROTECTED_CONTAINER_KEYWORDS == 0 then return false end
    return MatchesKeywordSet(guid, CONFIG.PROTECTED_CONTAINER_KEYWORDS)
end

-- IsBedrollItem, IsCookingPotItem

local function IsPortableContainer(guid)
    if not guid or guid == "" then return false end
    if IsBedrollItem(guid, nil, nil) then return false end
    if IsCookingPotItem(guid, nil, nil) then return false end
    if IsBuriedOrDirtMound(guid) then return false end
    local isCont = false
    pcall(function() isCont = (Osi.ItemIsContainer(guid) == 1) end)
    if not isCont then return false end
    if Osi.ItemIsInInventory(guid) == 1 then return false end

    local it = SafeGetItemEntity(guid)
    local pickFlag = nil
    if it then
        pcall(function()
            if it.CanBePickedUp ~= nil then
                pickFlag = it.CanBePickedUp
            elseif it.Flags and it.Flags.CanBePickedUp ~= nil then
                pickFlag = it.Flags.CanBePickedUp
            elseif it.RootTemplate and it.RootTemplate.CanBePickedUp ~= nil then
                pickFlag = it.RootTemplate.CanBePickedUp
            elseif it.RootTemplate and it.RootTemplate.Flags and it.RootTemplate.Flags.CanBePickedUp ~= nil then
                pickFlag = it.RootTemplate.Flags.CanBePickedUp
            end
        end)
    end
    if pickFlag == false then return false end

    local tmpl = tostring(Osi.GetTemplate(guid) or ""):lower()
    if tmpl:find("bucket", 1, true) then return false end

    local rules = AutoLoot.ItemRules
    local canPick = (pickFlag == true)
    if not canPick and rules and rules.IsPortableBagName(tmpl) then
        canPick = true
    end
    -- Some movable world containers do not expose CanBePickedUp in the item proxy.
    -- If the flag is missing (nil), allow known movable container templates;
    -- explicit false still means a static container and is rejected above.
    if not canPick and pickFlag == nil and rules and rules.IsMovableContainerName(tmpl) then
        canPick = true
    end
    if not canPick then return false end

    if MatchesKeywordSet(guid, CONFIG.PORTABLE_PICKUP_BLACKLIST) then return false end
    if #CONFIG.PORTABLE_PICKUP_WHITELIST > 0 then
        if not MatchesKeywordSet(guid, CONFIG.PORTABLE_PICKUP_WHITELIST) then return false end
    end
    return true
end

local CachedOwnershipTriggers = nil
local LastOwnershipTriggersFetch = 0

local function GetOwnershipTriggers()
    if not WorldReady or (Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable()) then
        return CachedOwnershipTriggers or {}
    end
    local now = Ext.Utils.MonotonicTime()
    if CachedOwnershipTriggers and (now - LastOwnershipTriggersFetch < 5000) then
        return CachedOwnershipTriggers
    end
    CachedOwnershipTriggers = {}
    LastOwnershipTriggersFetch = now
    if IsOsirisDb(Osi.DB_OwnershipTrigger) then
        local ok, rows = pcall(function() return Osi.DB_OwnershipTrigger:Get(nil) end)
        if ok and type(rows) == "table" then
            for _, r in ipairs(rows) do
                if r and r[1] and r[1] ~= "" then
                    table.insert(CachedOwnershipTriggers, r[1])
                end
            end
        end
    end
    if IsOsirisDb(Osi.DB_ItemOwnerShipTriggers) then
        local ok, rows = pcall(function() return Osi.DB_ItemOwnerShipTriggers:Get(nil, nil, nil) end)
        if ok and type(rows) == "table" then
            for _, r in ipairs(rows) do
                if r and r[2] and r[2] ~= "" then
                    table.insert(CachedOwnershipTriggers, r[2])
                end
            end
        end
    end
    return CachedOwnershipTriggers
end

local function IsItemInOwnershipTrigger(guid)
    if not guid or guid == "" then return false end
    local triggers = GetOwnershipTriggers()
    if not triggers or #triggers == 0 then return false end
    for _, trig in ipairs(triggers) do
        local inTrig = 0
        pcall(function() inTrig = Osi.ObjectIsInTrigger(guid, trig) end)
        if inTrig == 1 then
            return true, trig
        end
    end
    return false
end

local function IsItemForbiddenInNormalMode(guid, charGuid)
    if not guid or guid == "" then return false end
    local norm = NormalizeGuid(guid)

    -- 1. Shovel excavated rewards and dirt mounds must NEVER be forbidden
    local dug = DugUpTreasures or AutoLoot.DugUpTreasures or {}
    if dug[guid] or (norm and dug[norm]) then
        return false
    end
    if ShovelRewardObjects[guid] or (norm and ShovelRewardObjects[norm]) then
        return false
    end

    charGuid = charGuid or GetAnyActivePlayerGuid()
    local cfg = GetPlayerConfig(charGuid)
    if cfg and cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL == true then
        return false
    end

    -- 2. Check ItemGetOwner (direct character owner)
    local owner = nil
    pcall(function() owner = Osi.ItemGetOwner(guid) end)
    if IsNullGuid(owner) and norm and norm ~= guid then
        pcall(function() owner = Osi.ItemGetOwner(norm) end)
    end
    if not IsNullGuid(owner) then
        if (charGuid and owner == charGuid) or IsPlayerOrPartyMember(owner) then
            return false
        end
        local isDead = false
        pcall(function() isDead = (Osi.CharacterIsDead(owner) == 1) end)
        if not isDead then
            Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: Owner (%s)", Short(guid), Short(owner)))
            return true
        end
    end

    -- 3. Check ItemGetOriginalOwner
    local orig = nil
    pcall(function() orig = Osi.ItemGetOriginalOwner(guid) end)
    if IsNullGuid(orig) and norm and norm ~= guid then
        pcall(function() orig = Osi.ItemGetOriginalOwner(norm) end)
    end
    if not IsNullGuid(orig) then
        if (charGuid and orig == charGuid) or IsPlayerOrPartyMember(orig) then
            return false
        end
        local isDead = false
        pcall(function() isDead = (Osi.CharacterIsDead(orig) == 1) end)
        if not isDead then
            Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: OriginalOwner (%s)", Short(guid), Short(orig)))
            return true
        end
    end

    -- 4. Check GetInventoryOwner (only if parent container/character is owned by an NPC)
    local invOwner = nil
    pcall(function() invOwner = Osi.GetInventoryOwner(guid) end)
    if IsNullGuid(invOwner) and norm and norm ~= guid then
        pcall(function() invOwner = Osi.GetInventoryOwner(norm) end)
    end
    if not IsNullGuid(invOwner) then
        -- An item in player inventory or excavated treasure is never forbidden
        local normInv = NormalizeGuid(invOwner)
        if (charGuid and invOwner == charGuid) or IsPlayerOrPartyMember(invOwner)
           or (DugUpTreasures and DugUpTreasures[invOwner]) or (normInv and DugUpTreasures and DugUpTreasures[normInv])
           or (ShovelRewardObjects and ShovelRewardObjects[invOwner]) or (normInv and ShovelRewardObjects and ShovelRewardObjects[normInv]) then
            return false
        end

        local isCont = false
        pcall(function() isCont = (Osi.ItemIsContainer(invOwner) == 1) end)
        if isCont then
            -- invOwner is a container item (chest, barrel, box)
            -- A container only forbids its contents if the container itself has a living NPC owner
            local contOwner = nil
            pcall(function() contOwner = Osi.ItemGetOwner(invOwner) end)
            if IsNullGuid(contOwner) and normInv and normInv ~= invOwner then
                pcall(function() contOwner = Osi.ItemGetOwner(normInv) end)
            end
            if not IsNullGuid(contOwner) and not IsPlayerOrPartyMember(contOwner) and (not charGuid or contOwner ~= charGuid) then
                local isDead = false
                pcall(function() isDead = (Osi.CharacterIsDead(contOwner) == 1) end)
                if not isDead then
                    Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: ContainerOwner (%s)", Short(guid), Short(contOwner)))
                    return true
                end
            end
        else
            local isDead = false
            pcall(function() isDead = (Osi.CharacterIsDead(invOwner) == 1) end)
            if not isDead and not IsNullGuid(invOwner) and Osi.ObjectIsCharacter and Osi.ObjectIsCharacter(invOwner) == 1 then
                local ch = SafeGetCharacterEntity(invOwner)
                if ch and ch.MyGuid then
                    Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: InventoryOwner (%s)", Short(guid), Short(invOwner)))
                    return true
                end
            end
        end
    end

    -- 5. Check QryCrimeItemHasNPCOwner
    local hasNpc = 0
    pcall(function() hasNpc = Osi.QryCrimeItemHasNPCOwner(guid) end)
    if hasNpc ~= 1 and norm and norm ~= guid then
        pcall(function() hasNpc = Osi.QryCrimeItemHasNPCOwner(norm) end)
    end
    if hasNpc == 1 then
        Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: QryCrimeItemHasNPCOwner == 1", Short(guid)))
        return true
    end

    -- 6. Check Extender entity properties (CanOnlyBeUsedByOwner, OwnerCharacterHandle)
    local it = SafeGetItemEntity(guid) or (norm and SafeGetItemEntity(norm))
    if it then
        if it.CanOnlyBeUsedByOwner then
            Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: CanOnlyBeUsedByOwner", Short(guid)))
            return true
        end
        if it.OwnerCharacterHandle then
            local hInt = (Ext.Utils and Ext.Utils.HandleToInteger and Ext.Utils.HandleToInteger(it.OwnerCharacterHandle))
                      or (type(it.OwnerCharacterHandle) == "number" and it.OwnerCharacterHandle)
                      or nil
            if hInt and hInt ~= 0 then
                local okCh, chEnt = pcall(Ext.Entity.GetCharacter, it.OwnerCharacterHandle)
                if okCh and chEnt and chEnt.MyGuid then
                    local isP = chEnt.IsPlayer or chEnt.InParty
                    if not isP and not chEnt.Dead then
                        Log(string.format("[AutoLoot] Skipped red/owned item: %s - reason: OwnerCharacterHandle (%s)", Short(guid), tostring(chEnt.DisplayName or "")))
                        return true
                    end
                end
            end
        end
    end

    return false
end


IsBedrollItem = function(guid, sId, tmpl)
    local s = tostring(sId or ""):lower()
    local t = tostring(tmpl or ""):lower()
    if s:find("bedroll", 1, true) or s:find("sleepingbag", 1, true) or s:find("sleeping_bag", 1, true) then
        return true
    end
    if t:find("bedroll", 1, true) or t:find("sleepingbag", 1, true) or t:find("sleeping_bag", 1, true) then
        return true
    end
    if guid and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            local matched = false
            pcall(function()
                if it.StatsId then
                    local sid = tostring(it.StatsId):lower()
                    if sid:find("bedroll", 1, true) or sid:find("sleepingbag", 1, true) or sid:find("sleeping_bag", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.RootTemplate and it.RootTemplate.Name then
                    local rtName = tostring(it.RootTemplate.Name):lower()
                    if rtName:find("bedroll", 1, true) or rtName:find("sleepingbag", 1, true) or rtName:find("sleeping_bag", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.DisplayName and it.DisplayName ~= "" then
                    local dn = tostring(it.DisplayName):lower()
                    if dn:find("bedroll", 1, true) or dn:find("спальник", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.CustomDisplayName and it.CustomDisplayName ~= "" then
                    local cdn = tostring(it.CustomDisplayName):lower()
                    if cdn:find("bedroll", 1, true) or cdn:find("спальник", 1, true) then
                        matched = true
                    end
                end
            end)
            if matched then return true end
        end
    end
    return false
end

IsCookingPotItem = function(guid, sId, tmpl)
    local s = tostring(sId or ""):lower()
    local t = tostring(tmpl or ""):lower()
    if s:find("cookingpot", 1, true) or s:find("cooking_pot", 1, true) or s:find("kitchen_pot", 1, true) then
        return true
    end
    if t:find("cookingpot", 1, true) or t:find("cooking_pot", 1, true) or t:find("kitchen_pot", 1, true) then
        return true
    end
    if guid and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            local matched = false
            pcall(function()
                if it.StatsId then
                    local sid = tostring(it.StatsId):lower()
                    if sid:find("cookingpot", 1, true) or sid:find("cooking_pot", 1, true) or sid:find("kitchen_pot", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.RootTemplate and it.RootTemplate.Name then
                    local rtName = tostring(it.RootTemplate.Name):lower()
                    if rtName:find("cookingpot", 1, true) or rtName:find("cooking_pot", 1, true) or rtName:find("kitchen_pot", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.DisplayName and it.DisplayName ~= "" then
                    local dn = tostring(it.DisplayName):lower()
                    if dn:find("cooking pot", 1, true) or dn:find("котелок", 1, true) then
                        matched = true
                    end
                end
                if not matched and it.CustomDisplayName and it.CustomDisplayName ~= "" then
                    local cdn = tostring(it.CustomDisplayName):lower()
                    if cdn:find("cooking pot", 1, true) or cdn:find("котелок", 1, true) then
                        matched = true
                    end
                end
            end)
            if matched then return true end
        end
    end
    return false
end

local DEFINITE_NON_CONTAINER_KEYWORDS = {
    "cup", "mug", "goblet", "chalice", "glass", "tankard",
    "bottle", "flask", "vial", "jar", "jug", "pitcher", "teapot",
    "plate", "dish", "bowl", "saucer", "tray", "platter",
    "pot", "pan", "cauldron", "kettle",
    "fork", "spoon", "knife", "cutlery",
    "bedroll", "sleepingbag",
    "candle", "candlestick", "candelabra",
    "skull", "bone", "rib", "pelvis",
    "quiver", "pipe", "comb", "brush", "feather", "inkpot", "quill", "broom", "shovel", "hammer", "nail",
    -- Art, decor, and statues
    "painting", "portrait", "picture", "shrinepainting",
    "statue", "figurine", "doll", "monument", "sculpture",
    -- Bedding & household
    "pillow", "cushion", "blanket", "sheet",
    -- Shells & marine
    "shell", "starfish", "clam", "oyster", "mussel", "cockle", "scallop",
    -- Books, scrolls, notes, documents
    "book", "tome", "grimoire", "scroll", "scrl", "letter", "note", "paper", "parchment", "cheatbook", "thecheatbook", "manual", "encyclopedia", "recipe",
    -- Ammo & explosives
    "arrow", "grenade", "bomb", "mine",
    -- Keys & locks
    "key", "lockpick",
    -- Herbs, tea, mushrooms, nature, food
    "herb", "tea", "mushroom", "whisperwood", "amadouvier", "flower", "plant", "food", "drink", "meat", "apple", "fish",
    -- Tools, lab & junk
    "mortar", "pestle", "tong", "identifying", "skeleton", "intestine", "essence", "ore", "gem", "branch", "stick", "wood"
}

IsUsefulBarrel = function(guidOrSid, optSid, optTmpl)
    local sIdStr = ""
    local tmplStr = ""
    local nameStr = ""

    if optSid or optTmpl then
        sIdStr = tostring(optSid or ""):lower()
        tmplStr = tostring(optTmpl or ""):lower()
    end

    if guidOrSid and type(guidOrSid) == "string" and guidOrSid ~= "" then
        if #guidOrSid > 20 and guidOrSid:find("-") then
            local it = SafeGetItemEntity(guidOrSid)
            if it then
                pcall(function()
                    if it.StatsId then sIdStr = sIdStr .. " " .. tostring(it.StatsId):lower() end
                    if it.RootTemplate and it.RootTemplate.Name then
                        tmplStr = tmplStr .. " " .. tostring(it.RootTemplate.Name):lower()
                    end
                    if it.DisplayName then nameStr = nameStr .. " " .. tostring(it.DisplayName):lower() end
                    if it.CustomDisplayName then nameStr = nameStr .. " " .. tostring(it.CustomDisplayName):lower() end
                end)
            end
            local rawTmpl = tostring(Osi.GetTemplate(guidOrSid) or ""):lower()
            if rawTmpl ~= "" then tmplStr = tmplStr .. " " .. rawTmpl end
        else
            sIdStr = sIdStr .. " " .. guidOrSid:lower()
        end
    end

    local combined = sIdStr .. " " .. tmplStr .. " " .. nameStr
    if not (combined:find("barrel", 1, true) or combined:find("deathfog", 1, true)) then
        return false
    end

    local usefulKws = (CONFIG and CONFIG.USEFUL_BARREL_KEYWORDS) or {
        "water", "oil", "poison", "beer",
        "deathfog", "death_fog", "death", "fog",
        "ooze", "slime", "mud", "sap", "acid", "venom", "toxic",
    }
    for _, kw in ipairs(usefulKws) do
        if combined:find(kw, 1, true) then
            return true
        end
    end
    return false
end

local function IsContainerLike(entityGuid)
    if not entityGuid or entityGuid == "" then return false end

    -- 1. Definite non-containers by rule/protection
    if IsTableware and IsTableware(entityGuid) then return false end
    if IsBedrollItem(entityGuid, nil, nil) then return false end
    if IsCookingPotItem(entityGuid, nil, nil) then return false end
    if IsBuriedOrDirtMound(entityGuid) then return false end
    if IsProtectedContainer(entityGuid) then return false end
    if IsGoldItem(entityGuid, nil, nil) then return false end

    local norm = NormalizeGuid(entityGuid)
    if norm and norm ~= entityGuid then
        if IsTableware and IsTableware(norm) then return false end
        if IsBedrollItem(norm, nil, nil) then return false end
        if IsCookingPotItem(norm, nil, nil) then return false end
        if IsBuriedOrDirtMound(norm) then return false end
        if IsProtectedContainer(norm) then return false end
        if IsGoldItem(norm, nil, nil) then return false end
    end

    -- Useful barrels are items to pick up, NEVER containers to search
    local cfg = GetPlayerConfig()
    if (cfg == nil or cfg.PICKUP_USEFUL_BARRELS ~= false) and (IsUsefulBarrel(entityGuid) or (norm and IsUsefulBarrel(norm))) then
        return false
    end

    local it = SafeGetItemEntity(entityGuid)
    if not it and norm and norm ~= entityGuid then
        it = SafeGetItemEntity(norm)
    end

    -- 2. Inspect template: items like cups, mugs, bottles, buckets, tools, junk, paintings, statues, books are NEVER loot containers
    local rawTmpl = tostring(Osi.GetTemplate(entityGuid) or ""):lower()
    if rawTmpl == "" and norm and norm ~= entityGuid then
        rawTmpl = tostring(Osi.GetTemplate(norm) or ""):lower()
    end
    if rawTmpl == "" and it and it.RootTemplate and it.RootTemplate.Name then
        rawTmpl = tostring(it.RootTemplate.Name):lower()
    end
    local sId = (it and tostring(it.StatsId or ""):lower()) or ""
    local combined = rawTmpl .. " " .. sId

    if rawTmpl:find("fishfactory", 1, true) or rawTmpl:find("fish_bucket", 1, true) then
        return true
    end

    local isKnownContainerName = combined:find("cont_", 1, true)
       or combined:find("chest", 1, true) or combined:find("crate", 1, true)
       or combined:find("barrel", 1, true) or combined:find("basket", 1, true)
       or combined:find("vase", 1, true) or combined:find("urn", 1, true) or combined:find("amphora", 1, true)
       or combined:find("coffin", 1, true) or combined:find("sarcophagus", 1, true)
       or combined:find("backpack", 1, true) or combined:find("pouch", 1, true)
       or combined:find("purse", 1, true) or combined:find("sack", 1, true)
       or combined:find("fishfactory", 1, true) or combined:find("bucket", 1, true)
       or (combined:find("bag", 1, true) and not combined:find("sleeping", 1, true) and not combined:find("bedroll", 1, true))

    if not isKnownContainerName then
        if combined:find("con_", 1, true)
           or combined:find("lab_", 1, true)
           or combined:find("tool_", 1, true)
           or combined:find("loot_", 1, true)
           or combined:find("junk_", 1, true)
           or combined:find("wpn_", 1, true)
           or combined:find("arm_", 1, true)
           or combined:find("eq_", 1, true)
           or combined:find("grn_", 1, true)
           or combined:find("arr_", 1, true)
           or combined:find("book", 1, true)
           or combined:find("scrl", 1, true)
           or combined:find("scroll", 1, true)
           or combined:find("rcp_", 1, true)
           or combined:find("recipe", 1, true)
           or combined:find("key", 1, true)
           or combined:find("lockpick", 1, true)
           or combined:find("herb", 1, true)
           or combined:find("mushroom", 1, true)
           or combined:find("tea", 1, true)
           or combined:find("mortar", 1, true)
           or combined:find("pestle", 1, true)
           or combined:find("skeleton", 1, true)
           or combined:find("whisperwood", 1, true)
           or combined:find("painting", 1, true)
           or combined:find("statue", 1, true)
           or combined:find("pillow", 1, true)
           or combined:find("shell", 1, true)
           or combined:find("fur_cutlery", 1, true)
           or combined:find("fur_poor_plate", 1, true)
           or combined:find("fur_cookingpan", 1, true) then
            return false
        end

        for _, kw in ipairs(DEFINITE_NON_CONTAINER_KEYWORDS) do
            if combined:find(kw, 1, true) then
                return false
            end
        end
    end

    -- 3. Doors are NEVER containers
    if it then
        local isDoor = false
        pcall(function() isDoor = (it.IsDoor == true or it.IsSecretDoor == true) end)
        if isDoor then return false end
    end

    -- 4. Check Osiris ItemIsEquipable: weapons, armors, shields, rings, etc. are NEVER containers
    local isEquip = false
    pcall(function() isEquip = (Osi.ItemIsEquipable(entityGuid) == 1) end)
    if isEquip then return false end
    if norm and norm ~= entityGuid then
        pcall(function() isEquip = (Osi.ItemIsEquipable(norm) == 1) end)
        if isEquip then return false end
    end

    -- 5. Check ladders and torches (never containers)
    local isOtherItem = false
    pcall(function()
        if Osi.ItemIsLadder(entityGuid) == 1 or Osi.ItemIsTorch(entityGuid) == 1 then
            isOtherItem = true
        end
    end)
    if isOtherItem then return false end
    if norm and norm ~= entityGuid then
        pcall(function()
            if Osi.ItemIsLadder(norm) == 1 or Osi.ItemIsTorch(norm) == 1 then
                isOtherItem = true
            end
        end)
        if isOtherItem then return false end
    end

    -- 6. Items that can be picked up are NEVER search-containers unless explicitly container templates
    local tmplLower = rawTmpl:lower()
    if it then
        local canPick = false
        pcall(function() canPick = (it.CanBePickedUp == true) end)
        if canPick then
            local isExplicitCont = tmplLower:find("cont_", 1, true)
                or tmplLower:find("chest", 1, true) or tmplLower:find("crate", 1, true)
                or tmplLower:find("barrel", 1, true) or tmplLower:find("basket", 1, true)
                or tmplLower:find("vase", 1, true) or tmplLower:find("urn", 1, true) or tmplLower:find("amphora", 1, true)
                or tmplLower:find("coffin", 1, true) or tmplLower:find("sarcophagus", 1, true)
                or tmplLower:find("backpack", 1, true) or tmplLower:find("pouch", 1, true)
                or tmplLower:find("purse", 1, true) or tmplLower:find("sack", 1, true)
                or tmplLower:find("fishfactory", 1, true) or tmplLower:find("bucket", 1, true)
                or (tmplLower:find("bag", 1, true) and not tmplLower:find("sleeping", 1, true) and not tmplLower:find("bedroll", 1, true))
            if not isExplicitCont then
                return false
            end
        end
    end

    -- 7. Primary engine check: Osi.ItemIsContainer
    local ok, isCont = pcall(function() return Osi.ItemIsContainer(entityGuid) end)
    if ok and isCont == 1 then return true end
    if norm and norm ~= entityGuid then
        local okNorm, isContNorm = pcall(function() return Osi.ItemIsContainer(norm) end)
        if okNorm and isContNorm == 1 then return true end
    end

    -- 8. Check Extender engine flag it.IsContainer
    if it then
        local flagCont = false
        pcall(function() flagCont = (it.IsContainer == true) end)
        if flagCont then return true end
    end

    -- 8. Secondary check: Root template name check (ONLY root template, NEVER statsId!)
    local tmplLower = rawTmpl:lower()
    if tmplLower ~= "" then
        -- Never match doors or gates
        if tmplLower:find("door", 1, true) or tmplLower:find("gate", 1, true) then return false end

        -- All editor container root templates contain CONT_
        if tmplLower:find("cont_", 1, true) then return true end

        -- Specific portable container root templates (pouches, backpacks, purses, sacks, bags)
        -- Explicitly exclude bedrolls / sleeping bags
        if not tmplLower:find("sleeping", 1, true) and not tmplLower:find("bedroll", 1, true) then
            if tmplLower:find("backpack", 1, true)
               or tmplLower:find("pouch", 1, true)
               or tmplLower:find("purse", 1, true)
               or tmplLower:find("sack", 1, true)
               or tmplLower:find("bag", 1, true) then
                return true
            end
        end
    end

    -- 9. Check UseAction "OpenClose" on actual containers (never doors, gates, or interactive non-containers)
    if HasUseAction(entityGuid, "OpenClose") or (norm and norm ~= entityGuid and HasUseAction(norm, "OpenClose")) then
        local isDoorCheck = false
        if it then pcall(function() isDoorCheck = (it.IsDoor == true or it.IsSecretDoor == true) end) end
        if not isDoorCheck and not tmplLower:find("door", 1, true) and not tmplLower:find("gate", 1, true) then
            if tmplLower:find("cont_", 1, true) or tmplLower:find("chest", 1, true) or tmplLower:find("crate", 1, true)
               or tmplLower:find("urn", 1, true) or tmplLower:find("vase", 1, true) or tmplLower:find("amphora", 1, true)
               or tmplLower:find("coffin", 1, true) or tmplLower:find("sarcophagus", 1, true) or tmplLower:find("barrel", 1, true)
               or tmplLower:find("basket", 1, true) or tmplLower:find("dresser", 1, true) or tmplLower:find("cupboard", 1, true)
               or tmplLower:find("wardrobe", 1, true) or tmplLower:find("cabinet", 1, true) or tmplLower:find("drawer", 1, true) then
                return true
            end
        end
    end

    return false
end

local function IsUtilityItem(guid, s, tmpl)
    if IsBedrollItem(guid, s, tmpl) or IsCookingPotItem(guid, s, tmpl) then return true end
    local sStr = tostring(s or ""):lower()
    local tStr = tostring(tmpl or ""):lower()
    for _, kw in ipairs(CONFIG.UTILITY_KEYWORDS) do
        if sStr:find(kw, 1, true) or tStr:find(kw, 1, true) then return true end
    end
    if guid and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            local okRt, rt = pcall(function() return it.RootTemplate and it.RootTemplate.Name end)
            if okRt and rt then
                local rtStr = tostring(rt):lower()
                for _, kw in ipairs(CONFIG.UTILITY_KEYWORDS) do
                    if rtStr:find(kw, 1, true) then return true end
                end
            end
        end
    end
    return false
end
local function IsWhitelisted(s, t) for _, kw in ipairs(CONFIG.WHITELIST_KEYWORDS) do if s:find(kw, 1, true) then return true end if t:find(kw, 1, true) then return true end end return false end
local function IsBookOrScroll(s, tmpl)
    local sStr = tostring(s or ""):lower()
    local tStr = tostring(tmpl or ""):lower()
    local combined = sStr .. " " .. tStr
    return combined:find("book", 1, true) ~= nil
        or combined:find("scroll", 1, true) ~= nil
        or combined:find("scrl", 1, true) ~= nil
        or combined:find("rcp", 1, true) ~= nil
        or combined:find("recipe", 1, true) ~= nil
        or combined:find("note", 1, true) ~= nil
        or combined:find("letter", 1, true) ~= nil
        or combined:find("paper", 1, true) ~= nil
        or combined:find("sheet", 1, true) ~= nil
        or combined:find("lore", 1, true) ~= nil
        or combined:find("tome", 1, true) ~= nil
        or combined:find("manual", 1, true) ~= nil
        or combined:find("diary", 1, true) ~= nil
        or combined:find("journal", 1, true) ~= nil
end

local function IsEquipmentItem(guid, sId, tmpl)
    if guid and type(guid) == "string" and guid ~= "" then
        local isEquip = false
        pcall(function() isEquip = (Osi.ItemIsEquipable(guid) == 1) end)
        if isEquip then return true end

        local it = SafeGetItemEntity(guid)
        if it and it.Stats then
            local itType = tostring(it.Stats.ItemType or ""):lower()
            if itType == "weapon" or itType == "armor" or itType == "shield" then
                return true
            end
            local slot = tostring(it.Stats.Slot or it.Stats.ItemSlot or ""):lower()
            if slot ~= "" and slot ~= "none" then
                return true
            end
        end
    end

    local sStr = tostring(sId or ""):lower()
    local tStr = tostring(tmpl or ""):lower()
    local combined = sStr .. " " .. tStr

    if combined:find("wpn_", 1, true) or combined:find("arm_", 1, true) or combined:find("shield", 1, true)
       or combined:find("weapon", 1, true) or combined:find("armor", 1, true) or combined:find("armour", 1, true)
       or combined:find("sword", 1, true) or combined:find("dagger", 1, true) or combined:find("spear", 1, true)
       or combined:find("bow", 1, true) or combined:find("axe", 1, true) or combined:find("mace", 1, true)
       or combined:find("wand", 1, true) or combined:find("staff", 1, true) or combined:find("crossbow", 1, true)
       or combined:find("helmet", 1, true) or combined:find("boot", 1, true) or combined:find("glove", 1, true)
       or combined:find("cuirass", 1, true) or combined:find("breast", 1, true) or combined:find("belt", 1, true)
       or combined:find("ring", 1, true) or combined:find("amulet", 1, true) or combined:find("necklace", 1, true)
       or combined:find("robe", 1, true) or combined:find("pants", 1, true) or combined:find("leggings", 1, true) then
        if not combined:find("bowstring", 1, true) and not combined:find("bowl", 1, true) and not combined:find("elbow", 1, true) then
            return true
        end
    end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
            if dn ~= "" then
                if dn:find("оружие", 1, true) or dn:find("доспех", 1, true) or dn:find("броня", 1, true)
                   or dn:find("щит", 1, true) or dn:find("меч", 1, true) or dn:find("кинжал", 1, true)
                   or dn:find("копье", 1, true) or dn:find("лук", 1, true) or dn:find("арбалет", 1, true)
                   or dn:find("топор", 1, true) or dn:find("булава", 1, true) or dn:find("молот", 1, true)
                   or dn:find("посох", 1, true) or dn:find("жезл", 1, true) or dn:find("шлем", 1, true)
                   or dn:find("перчатки", 1, true) or dn:find("сапоги", 1, true) or dn:find("ботинки", 1, true)
                   or dn:find("пояс", 1, true) or dn:find("кираса", 1, true) or dn:find("нагрудник", 1, true)
                   or dn:find("штаны", 1, true) or dn:find("поножи", 1, true) or dn:find("мантия", 1, true)
                   or dn:find("кольцо", 1, true) or dn:find("амулет", 1, true) or dn:find("ожерелье", 1, true) then
                    if not dn:find("чеснок", 1, true) and not dn:find("лук-порей", 1, true) and not dn:find("лук репчатый", 1, true) then
                        return true
                    end
                end
            end
        end
    end

    return false
end
_G.IsEquipmentItem = IsEquipmentItem
AutoLoot.IsEquipmentItem = IsEquipmentItem

local function IsFishBoneItem(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    if (combined:find("fish", 1, true) and (combined:find("bone", 1, true) or combined:find("skeleton", 1, true)))
       or combined:find("fishbone", 1, true) or combined:find("bone_fish", 1, true)
       or combined:find("fishskeleton", 1, true) or combined:find("fish_skeleton", 1, true)
       or combined:find("skeleton_fish", 1, true) then
        return true
    end

    if (combined:find("рыб", 1, true) and (combined:find("кост", 1, true) or combined:find("скелет", 1, true)))
       or combined:find("рыбья кость", 1, true) or combined:find("кость рыбы", 1, true)
       or combined:find("рыбий скелет", 1, true) or combined:find("скелет рыбы", 1, true)
       or combined:find("рыбная кость", 1, true) then
        return true
    end

    return false
end
_G.IsFishBoneItem = IsFishBoneItem
AutoLoot.IsFishBoneItem = IsFishBoneItem

local function IsCupOrMugItem(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    if combined:find("cupboard", 1, true) or combined:find("шкаф", 1, true) or combined:find("буфет", 1, true) then
        return false
    end

    if combined:find("cup", 1, true) or combined:find("mug", 1, true)
       or combined:find("chalice", 1, true) or combined:find("goblet", 1, true)
       or combined:find("tankard", 1, true) or combined:find("drink_glass", 1, true)
       or combined:find("glass_cup", 1, true) or combined:find("wine_glass", 1, true)
       or combined:find("beer_glass", 1, true) or combined:find("water_glass", 1, true) then
        return true
    end

    if combined:find("чашк", 1, true) or combined:find("кружк", 1, true)
       or combined:find("бокал", 1, true) or combined:find("кубок", 1, true)
       or combined:find("стакан", 1, true) then
        return true
    end

    return false
end
_G.IsCupOrMugItem = IsCupOrMugItem
AutoLoot.IsCupOrMugItem = IsCupOrMugItem

local function IsPassionOfLucian(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    if (combined:find("passion", 1, true) and combined:find("lucian", 1, true))
       or (combined:find("страст", 1, true) and combined:find("люциан", 1, true))
       or combined:find("lucianpainting", 1, true)
       or combined:find("lucian_painting", 1, true)
       or combined:find("passion_of_lucian", 1, true)
       or combined:find("passionoflucian", 1, true) then
        return true
    end

    return false
end
_G.IsPassionOfLucian = IsPassionOfLucian
AutoLoot.IsPassionOfLucian = IsPassionOfLucian

local function IsPaintingItem(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    local explicitPainting = false
    local entityTags = nil
    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
            -- Object.txt sets "ObjectCategory" "Painting" for vanilla wall art.
            -- Some modded paintings only expose it through Stats.ItemType.
            pcall(function()
                local st = it.Stats
                if st then
                    local itemType = tostring(st.ItemType or ""):lower()
                    local objectCategory = tostring(st.ObjectCategory or ""):lower()
                    if itemType == "painting" or objectCategory == "painting" then
                        explicitPainting = true
                    end
                end
            end)
            pcall(function()
                if type(it.Tags) == "table" then
                    entityTags = {}
                    for _, tag in pairs(it.Tags) do
                        entityTags[tostring(tag):lower()] = true
                    end
                end
            end)
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    if explicitPainting then return true end
    if entityTags and (entityTags["painting"] or entityTags["artwork"]) then
        return true
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    local rules = AutoLoot.ItemRules
    if rules and rules.IsPaintingText then
        if rules.IsPaintingText(combined, "") then return true end
    elseif combined:find("painting", 1, true)
       or combined:find("portrait", 1, true)
       or combined:find("picture", 1, true)
       or combined:find("shrinepainting", 1, true)
       or combined:find("torn_painting", 1, true)
       or combined:find("oilpainting", 1, true)
       or combined:find("картина", 1, true)
       or combined:find("картинк", 1, true)
       or combined:find("портрет", 1, true)
       or combined:find("полотно", 1, true) then
        return true
    end

    -- Last resort for modded wall art that only carries an engine tag.
    if guid and type(guid) == "string" and guid ~= "" then
        local tagged = false
        pcall(function()
            if Osi.ItemHasTag then
                tagged = Osi.ItemHasTag(guid, "PAINTING") == 1
                    or Osi.ItemHasTag(guid, "ARTWORK") == 1
            end
        end)
        if tagged then return true end
    end

    return false
end
_G.IsPaintingItem = IsPaintingItem
AutoLoot.IsPaintingItem = IsPaintingItem

local function IsPoisonedFoodOrDrink(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    if combined:find("poison", 1, true)
       or combined:find("toxic", 1, true)
       or combined:find("ooze", 1, true)
       or combined:find("venom", 1, true)
       or combined:find("отравл", 1, true)
       or combined:find("ядовит", 1, true)
       or combined:find("с ядом", 1, true) then
        return true
    end

    return false
end
_G.IsPoisonedFoodOrDrink = IsPoisonedFoodOrDrink
AutoLoot.IsPoisonedFoodOrDrink = IsPoisonedFoodOrDrink

local function IsScrollItem(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    if combined:find("skillbook", 1, true) or combined:find("book_skill", 1, true) then
        return false
    end

    if combined:find("scroll", 1, true)
       or combined:find("scrl_", 1, true)
       or combined:find("_scrl", 1, true)
       or combined:find("scrl", 1, true)
       or combined:find("свиток", 1, true)
       or combined:find("свитка", 1, true) then
        return true
    end

    return false
end
_G.IsScrollItem = IsScrollItem
AutoLoot.IsScrollItem = IsScrollItem

local function IsCraftingMaterial(guid, sId, tmpl)
    local names = {}
    if sId and sId ~= "" then table.insert(names, tostring(sId):lower()) end
    if tmpl and tmpl ~= "" then table.insert(names, tostring(tmpl):lower()) end

    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
        local tmplOsi = ""
        pcall(function() tmplOsi = Osi.GetTemplate(guid) or "" end)
        if tmplOsi ~= "" then table.insert(names, tostring(tmplOsi):lower()) end
    end

    local combined = table.concat(names, " ")
    if combined == "" then return false end

    local rules = AutoLoot.ItemRules
    if not rules then
        Log("[AutoLoot] ItemRules module is not loaded; crafting classification skipped", true)
        return false
    end

    -- Strong ingredient words must win over IsEquipmentItem false positives.
    if rules.IsStrongIngredientText(combined) then
        return true
    end

    -- STRICT EXCLUSION: Equipment, books, scrolls, keys, containers, and pure junk
    if IsEquipmentItem and IsEquipmentItem(guid, sId, tmpl) then return false end

    if rules.IsCraftingMaterialText(combined) then
        return true
    end

    -- Cups and mugs are also used for scooping liquids/potions/tea.
    if IsCupOrMugItem and IsCupOrMugItem(guid, sId, tmpl) then
        return true
    end

    return false
end
_G.IsCraftingMaterial = IsCraftingMaterial
AutoLoot.IsCraftingMaterial = IsCraftingMaterial

local TABLEWARE_KEYWORDS = {
    "plate", "dish", "platter", "saucer", "tray",
    "fork", "spoon", "knife", "cutlery", "tableware", "pottery"
}

local function IsTableware(guid, sId, tmpl)
    -- STRICT EXCLUSION: Equipment, fish bones, cups, mugs, food, and drinks are NEVER tableware junk!
    if IsEquipmentItem and IsEquipmentItem(guid, sId, tmpl) then return false end
    if IsFishBoneItem and IsFishBoneItem(guid, sId, tmpl) then return false end
    if IsCupOrMugItem and IsCupOrMugItem(guid, sId, tmpl) then return false end
    if IsFoodOrDrink and IsFoodOrDrink(guid, sId, tmpl) then return false end
    if IsPaintingItem and IsPaintingItem(guid, sId, tmpl) then return false end
    if IsCraftingMaterial and IsCraftingMaterial(guid, sId, tmpl) then return false end

    local sIdStr = tostring(sId or ""):lower()
    local tmplStr = tostring(tmpl or ""):lower()
    local names = { sIdStr, tmplStr }

    if guid and type(guid) == "string" and guid ~= "" then
        -- Combat equipment is NEVER tableware
        local isEquip = false
        pcall(function() isEquip = (Osi.ItemIsEquipable(guid) == 1) end)
        if isEquip then return false end

        local it = SafeGetItemEntity(guid)
        if it then
            pcall(function()
                if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
                if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
                if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
                if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
                if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
                if it.Stats and it.Stats.ItemType then
                    local itType = tostring(it.Stats.ItemType):lower()
                    if itType == "weapon" or itType == "armor" or itType == "shield" then
                        isEquip = true
                    end
                end
            end)
        end
        if isEquip then return false end
    end

    local combined = table.concat(names, " ")

    -- Exclude non-tableware items:
    -- Combat equipment, food, drinks, liquids, cups, mugs, bowls, and bones are NEVER tableware junk!
    if combined:find("wpn_", 1, true) or combined:find("arm_", 1, true) or combined:find("shield", 1, true)
       or combined:find("weapon", 1, true) or combined:find("armor", 1, true)
       or combined:find("sword", 1, true) or combined:find("dagger", 1, true) or combined:find("spear", 1, true)
       or combined:find("bow", 1, true) or combined:find("axe", 1, true) or combined:find("mace", 1, true)
       or combined:find("wand", 1, true) or combined:find("staff", 1, true)
       or combined:find("cup", 1, true) or combined:find("mug", 1, true) or combined:find("bowl", 1, true)
       or combined:find("bone", 1, true) or combined:find("skeleton", 1, true) or combined:find("skel_", 1, true)
       or combined:find("water", 1, true) or combined:find("wine", 1, true) or combined:find("beer", 1, true)
       or combined:find("juice", 1, true) or combined:find("orange", 1, true) or combined:find("tea", 1, true)
       or combined:find("milk", 1, true) or combined:find("honey", 1, true) or combined:find("cider", 1, true)
       or combined:find("drink", 1, true) or combined:find("food", 1, true) or combined:find("stew", 1, true)
       or combined:find("soup", 1, true) or combined:find("meat", 1, true) or combined:find("fish", 1, true)
       or combined:find("identifying", 1, true) or combined:find("magnifying", 1, true) or combined:find("spyglass", 1, true)
       or combined:find("hourglass", 1, true) or combined:find("candle", 1, true) or combined:find("torch", 1, true)
       or combined:find("lantern", 1, true) or combined:find("teapot", 1, true) or combined:find("tea_pot", 1, true)
       or combined:find("kettle", 1, true) or combined:find("cooking", 1, true) or combined:find("kitchen_pot", 1, true)
       or combined:find("inkpot", 1, true) or combined:find("mortar", 1, true)
       or combined:find("bedroll", 1, true) or combined:find("sleeping", 1, true)
       or combined:find("ladder", 1, true) or combined:find("bench", 1, true) or combined:find("chair", 1, true)
       or combined:find("stool", 1, true) or combined:find("table", 1, true) or combined:find("mattress", 1, true)
       or combined:find("bed", 1, true) or combined:find("barrel", 1, true) or combined:find("crate", 1, true)
       or combined:find("chest", 1, true) or combined:find("vase", 1, true) or combined:find("statue", 1, true)
       or combined:find("book", 1, true) or combined:find("scroll", 1, true) or combined:find("scrl", 1, true)
       or combined:find("key", 1, true) or combined:find("lockpick", 1, true)
       or combined:find("potion", 1, true) or combined:find("poison", 1, true) then
        return false
    end

    -- Strict check for quest / ritual bowls (Meister Siva's obsidian ritual bowl)
    if combined:find("ritual", 1, true) or combined:find("obsidian", 1, true)
       or combined:find("siva", 1, true) or combined:find("meister", 1, true) then
        return false
    end

    -- Strict check for Russian food, drink, cup, mug, fish bones keywords
    if combined:find("чашк", 1, true) or combined:find("кружк", 1, true)
       or combined:find("бокал", 1, true) or combined:find("кубок", 1, true) or combined:find("стакан", 1, true)
       or combined:find("рыбья кость", 1, true) or combined:find("кость рыбы", 1, true)
       or combined:find("рыбий скелет", 1, true) or combined:find("рыб", 1, true)
       or combined:find("вода", 1, true) or combined:find("вино", 1, true) or combined:find("пиво", 1, true)
       or combined:find("чай", 1, true) or combined:find("сок", 1, true) or combined:find("молоко", 1, true)
       or combined:find("напиток", 1, true) or combined:find("еда", 1, true) then
        return false
    end

    for _, kw in ipairs(TABLEWARE_KEYWORDS) do
        if combined:find(kw, 1, true) then
            return true
        end
    end

    return false
end
_G.IsTableware = IsTableware
AutoLoot.IsTableware = IsTableware

local function IsBannedFurniture(guidOrSId, sIdOrTmpl, tmplMaybe)
    local guid, sId, tmpl
    if tmplMaybe ~= nil then
        guid, sId, tmpl = guidOrSId, sIdOrTmpl, tmplMaybe
    else
        guid, sId, tmpl = nil, guidOrSId, sIdOrTmpl
    end
    local sIdStr = tostring(sId or "")
    local tmplStr = tostring(tmpl or "")
    if sIdStr == "" and tmplStr == "" then return false end
    local sIdL = sIdStr:lower()
    local tmplL = tmplStr:lower()
    if IsTableware(guid, sIdL, tmplL) then return false end
    if IsWhitelisted(sIdL, tmplL) then return false end
    if IsBookOrScroll(sIdL, tmplL) then return false end
    if IsUsefulBarrel(guid or sIdL, sIdL, tmplL) then return false end
    if IsBedrollItem(guid, sIdL, tmplL) or IsCookingPotItem(guid, sIdL, tmplL) then return false end
    if IsFoodOrDrink and IsFoodOrDrink(sIdL, tmplL) then return false end
    if guid and type(guid) == "string" and guid ~= "" then
        local isEquip = false
        pcall(function() isEquip = (Osi.ItemIsEquipable(guid) == 1) end)
        if isEquip then return false end
    end
    if sIdL:find("wpn_", 1, true) or tmplL:find("wpn_", 1, true) or sIdL:find("spear", 1, true) or tmplL:find("spear", 1, true) then return false end
    if sIdL:find("arm_", 1, true) or tmplL:find("armor", 1, true) or sIdL:find("shield", 1, true) or tmplL:find("shield", 1, true) then return false end
    if sIdL:find("eq_", 1, true) or tmplL:find("eq_", 1, true) or sIdL:find("sword", 1, true) or tmplL:find("sword", 1, true) or sIdL:find("dagger", 1, true) or tmplL:find("dagger", 1, true) or sIdL:find("knife", 1, true) or tmplL:find("knife", 1, true) then return false end
    if sIdL:find("bow", 1, true) or tmplL:find("bow", 1, true) or sIdL:find("mace", 1, true) or tmplL:find("mace", 1, true) or sIdL:find("axe", 1, true) or tmplL:find("axe", 1, true) or sIdL:find("wand", 1, true) or tmplL:find("wand", 1, true) or sIdL:find("staff", 1, true) or tmplL:find("staff", 1, true) then return false end
    if sIdL:find("ring", 1, true) or tmplL:find("ring", 1, true) or sIdL:find("amulet", 1, true) or tmplL:find("amulet", 1, true) or sIdL:find("belt", 1, true) or tmplL:find("belt", 1, true) then return false end
    if sIdL:find("helmet", 1, true) or tmplL:find("helmet", 1, true) or sIdL:find("glove", 1, true) or tmplL:find("glove", 1, true) or sIdL:find("boot", 1, true) or tmplL:find("boot", 1, true) then return false end
    for _, kw in ipairs(CONFIG.UTILITY_KEYWORDS) do
        if sIdL:find(kw, 1, true) or tmplL:find(kw, 1, true) then return false end
    end
    local combined = sIdL .. " " .. tmplL

    local dn = ""
    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            pcall(function()
                if it.CustomDisplayName and it.CustomDisplayName ~= "" then
                    dn = tostring(it.CustomDisplayName):lower()
                elseif it.DisplayName and it.DisplayName ~= "" then
                    dn = tostring(it.DisplayName):lower()
                end
            end)
        end
    end
    if dn ~= "" then
        combined = combined .. " " .. dn
    end

    if combined:find("loot_", 1, true) or combined:find("tool_", 1, true) or combined:find("junk_", 1, true) or combined:find("con_", 1, true)
       or combined:find("food_", 1, true) or combined:find("drink_", 1, true) or combined:find("fish", 1, true) or combined:find("mug", 1, true)
       or combined:find("dec_", 1, true) or combined:find("item_", 1, true) or combined:find("plate", 1, true) or combined:find("cup", 1, true)
       or combined:find("dish", 1, true) or combined:find("relic", 1, true) or combined:find("ingot", 1, true)
       or combined:find("bone", 1, true) or combined:find("skeleton", 1, true) or combined:find("skull", 1, true)
       or combined:find("fork", 1, true) or combined:find("spoon", 1, true) or combined:find("knife", 1, true)
       or combined:find("bowl", 1, true) or combined:find("platter", 1, true) or combined:find("saucer", 1, true)
       or combined:find("tray", 1, true) or combined:find("cutlery", 1, true) or combined:find("tableware", 1, true)
       or combined:find("goblet", 1, true) or combined:find("chalice", 1, true) or combined:find("glass", 1, true)
       or combined:find("jug", 1, true) or combined:find("pitcher", 1, true) or combined:find("pottery", 1, true) then
        return false
    end
    for _, p in ipairs(CONFIG.BANNED_STAT_PREFIXES) do
        local pL = p:lower()
        if sIdL:find("^" .. pL) or tmplL:find("^" .. pL) then return true end
    end
    for _, kw in ipairs(CONFIG.BANNED_STAT_KEYWORDS) do
        if combined:find(kw, 1, true) then
            if kw == "pot" and (combined:find("cooking", 1, true) or combined:find("kitchen", 1, true) or combined:find("ink", 1, true)) then
                -- ignore pot match for cooking/kitchen pots and ink pots
            elseif (kw == "bed_" or kw == "_bed") and (combined:find("bedroll", 1, true) or combined:find("sleepingbag", 1, true)) then
                -- ignore bed match for bedrolls/sleepingbags
            else
                return true
            end
        end
    end
    return false
end

local FOOD_SUBSTRINGS = {
    "egg","flask","bottle","potion","food","drink","water",
    "empty_flask","emptyflask","empty_bottle","emptybottle",
    "cup","mug","drink_glass","glass_cup","wine_glass","beer_glass","water_glass","chalice","goblet","tankard",
    "bread","meat","fish","stew","pie","soup","carrot","potato","cheese","onion","honey",
    "dinner","ham","porridge","pizza","apple","orange","lemon","beer","wine","ale","cider","mead","ambrosia"
}

-- Совпадение по границе слова, а не по подстроке
local function HasWord(combined, kw)
    local start = 1
    while true do
        local init = combined:find(kw, start, true)
        if not init then return false end
        local before = init > 1 and combined:sub(init - 1, init - 1) or ""
        local after  = combined:sub(init + #kw, init + #kw)
        if not before:match("%a") and not after:match("%a") then
            return true
        end
        start = init + 1
    end
end

local function IsFoodOrDrink(guidOrS, sIdOrTmpl, tmplMaybe)
    local names = {}
    local guid = nil

    if tmplMaybe ~= nil then
        guid = guidOrS
        if sIdOrTmpl and sIdOrTmpl ~= "" then table.insert(names, tostring(sIdOrTmpl):lower()) end
        if tmplMaybe and tmplMaybe ~= "" then table.insert(names, tostring(tmplMaybe):lower()) end
    else
        local first = tostring(guidOrS or ""):lower()
        local second = tostring(sIdOrTmpl or ""):lower()
        if first:find("-") and #first >= 36 then
            guid = guidOrS
        else
            table.insert(names, first)
        end
        table.insert(names, second)
    end

    local isPotionItem = false
    if guid and type(guid) == "string" and guid ~= "" then
        local it = SafeGetItemEntity(guid)
        if it then
            if it.Stats then
                local st = tostring(it.Stats.ItemType or ""):lower()
                if st == "potion" then
                    isPotionItem = true
                elseif st == "food" or st == "drink" then
                    return true
                end
            end
            if it.StatsId and it.StatsId ~= "" then table.insert(names, tostring(it.StatsId):lower()) end
            if it.CustomDisplayName and it.CustomDisplayName ~= "" then table.insert(names, tostring(it.CustomDisplayName):lower()) end
            if it.DisplayName and it.DisplayName ~= "" then table.insert(names, tostring(it.DisplayName):lower()) end
            if it.RootTemplate and it.RootTemplate.Name then table.insert(names, tostring(it.RootTemplate.Name):lower()) end
            if it.CurrentTemplate and it.CurrentTemplate.Name then table.insert(names, tostring(it.CurrentTemplate.Name):lower()) end
        end
    end

    local combined = table.concat(names, " ")

    -- STRICT EXCLUSION: Identifying/magnifying glasses, spyglasses, hourglasses are NEVER food/drink!
    if combined:find("identifying", 1, true) or combined:find("magnifying", 1, true)
       or combined:find("hourglass", 1, true) or combined:find("spyglass", 1, true)
       or combined:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true)
       or combined:find("tool_identifying", 1, true)
       or combined:find("инструмент_опознания", 1, true) or combined:find("лупа", 1, true) then
        return false
    end

    -- STRICT EXCLUSION: Fish bones are crafting materials, NOT food/drink!
    if (combined:find("fish", 1, true) and (combined:find("bone", 1, true) or combined:find("skeleton", 1, true)))
       or combined:find("fishbone", 1, true) or combined:find("bone_fish", 1, true)
       or combined:find("рыбья кость", 1, true) or combined:find("кость рыбы", 1, true)
       or combined:find("рыбий скелет", 1, true) then
        return false
    end

    -- Разбитые бутылки — крафтовый материал, не еда/напиток
    if combined:find("broken", 1, true) and combined:find("bottle", 1, true) then
        return false
    end

    -- Scrolls and potions have their own categories and recipients. Treating
    -- them as food made DetermineItemCategory return "food" before the potion
    -- and scroll checks, which then sent them to the first living companion.
    if isPotionItem
       or combined:find("scroll", 1, true) or combined:find("scrl", 1, true)
       or combined:find("свиток", 1, true) or combined:find("свитка", 1, true)
       or HasWord(combined, "potion") then
        return false
    end

    -- Skillbooks, grenades, bombs, arrows, weapons and armor can contain
    -- food-like words ("Water Rain", "Oil Flask", "Water Balloon") but are
    -- never food/drink. Without these guards DetermineItemCategory returned
    -- "food" and sent them to the first living companion.
    if combined:find("skillbook", 1, true) or combined:find("book_skill", 1, true)
       or combined:find("grenade", 1, true) or combined:find("bomb", 1, true)
       or combined:find("grn_", 1, true)
       or combined:find("arrow", 1, true) or combined:find("wpn_", 1, true)
       or combined:find("arm_", 1, true) then
        return false
    end

    -- Empty vessels are crafting materials, not drinks.
    if combined:find("empty", 1, true)
       and (combined:find("bottle", 1, true) or combined:find("flask", 1, true)
            or combined:find("jar", 1, true) or combined:find("cup", 1, true)
            or combined:find("mug", 1, true)) then
        return false
    end

    if HasWord(combined, "con") or HasWord(combined, "food")
       or HasWord(combined, "drink") or HasWord(combined, "potion")
       or HasWord(combined, "egg") or HasWord(combined, "flask")
       or HasWord(combined, "bottle") then
        return true
    end

    for _, kw in ipairs(FOOD_SUBSTRINGS) do
        if HasWord(combined, kw) then return true end
    end

    if combined:find("еда", 1, true) or combined:find("пища", 1, true)
       or combined:find("напиток", 1, true) or combined:find("питье", 1, true)
       or combined:find("вода", 1, true) or combined:find("вино", 1, true)
       or combined:find("пиво", 1, true) or combined:find("эль", 1, true)
       or combined:find("сидр", 1, true) or combined:find("чай", 1, true)
       or combined:find("сок", 1, true) or combined:find("молоко", 1, true)
       or combined:find("рагу", 1, true) or combined:find("суп", 1, true)
       or combined:find("похлебка", 1, true) or combined:find("пирог", 1, true)
       or combined:find("хлеб", 1, true) or combined:find("сыр", 1, true)
       or combined:find("яблоко", 1, true) or combined:find("зелье", 1, true)
       or combined:find("бутылка", 1, true) or combined:find("фляга", 1, true) then
        return true
    end

    return false
end
local function GetRarityRank(r) if not r then return 0 end return CONFIG.RARITY_RANK[r] or 0 end
local function MeetsMinRarity(r, minRarity)
    return GetRarityRank(r) >= GetRarityRank(minRarity or CONFIG.MIN_RARITY_TO_PICKUP)
end

-- IsValidPickupItem, GetContainerContents, CollectItem

local function TryNotify(g, n, r, itemGuid)
    local cfg = GetPlayerConfig(g)
    if not cfg.NOTIFY_VALUABLE_ITEMS then return end
    if GetRarityRank(r) < GetRarityRank(CONFIG.MIN_RARITY_FOR_NOTIFY) then return end
    local displayName = n
    if itemGuid then
        local it = SafeGetItemEntity(itemGuid)
        if it then
            pcall(function()
                if it.CustomDisplayName and it.CustomDisplayName ~= "" then
                    displayName = it.CustomDisplayName
                elseif it.DisplayName and it.DisplayName ~= "" then
                    displayName = it.DisplayName
                end
            end)
        end
    end
    Log(string.format("Valuable loot: %s [%s] picked by %s", tostring(displayName), tostring(r), tostring(g)))
    pcall(function()
        if displayName and displayName ~= "" then
            Osi.CharacterStatusText(g, tostring(displayName) .. " [" .. tostring(r) .. "]")
        end
    end)
end

local BAG_KEYWORDS = {
    keys = { "keyring", "keys", "key", "связка", "ключ", "отмыч", "lockpick", "cont_io_keys" },
    potions = { "potion", "flask", "elixir", "зель", "пузырек", "флакон", "снадобье", "эликсир", "cont_io_potions" },
    scrolls = { "scroll", "parchment", "свит", "cont_io_scrolls" },
    arrows = { "arrow", "quiver", "колчан", "стрел", "наконечник", "cont_io_arrows" },
    bombs = { "grenade", "bomb", "гранат", "бомб", "cont_io_bombs" },
    grenades = { "grenade", "bomb", "гранат", "бомб", "cont_io_bombs" },
    ammo = { "arrow", "quiver", "grenade", "bomb", "ammo", "снаряд", "гранат", "бомб", "колчан", "стрел" },
    runes = { "rune", "руна", "рунич", "cont_io_runes" },
    essence = { "essence", "эссенци", "cont_io_essence" },
    gems = { "gem", "jewel", "diamond", "ruby", "sapphire", "emerald", "pearl", "драгоцен", "алмаз", "рубин", "сапфир", "изумруд", "жемчуг", "cont_io_gems" },
    materials = { "material", "craft", "ingredient", "reagent", "herb", "ore", "ingot", "материал", "крафт", "ингредиент", "реагент", "руда", "слиток", "трав", "гриб", "ресурс", "компонент", "cont_io_materials" },
    ingredients = { "ingredient", "reagent", "craft", "herb", "ингредиент", "реагент", "трав", "гриб", "ресурс", "крафт", "компонент", "cont_io_materials" },
    food = { "food", "drink", "meal", "ration", "alcohol", "beer", "wine", "еда", "пищ", "напит", "блюдо", "мясо", "хлеб", "сыр", "алког", "пиво", "вино", "похлебк", "суп", "cont_io_food" },
    books = { "book", "tome", "letter", "note", "journal", "книг", "том", "дневник", "письм", "записк", "cont_io_books" },
    skillbooks = { "skillbook", "skill", "навык", "умени", "заклинани", "cont_io_skillbooks" },
    magicweapons = { "staff", "wand", "посох", "палочк", "волшеб", "магич", "cont_io_magicweapons" },
    rangedweapons = { "ranged", "bow", "crossbow", "лук", "арбалет", "стрелков", "дальнобойн", "cont_io_rangedweapons" },
    bluntweapons = { "blunt", "mace", "club", "hammer", "warhammer", "flail", "дробящ", "булав", "молот", "палиц", "дубин", "cont_io_bluntweapons" },
    bladedweapons = { "bladed", "blade", "sword", "dagger", "knife", "axe", "scythe", "spear", "клинков", "рубящ", "колющ", "меч", "кинжал", "нож", "топор", "коса", "копь", "cont_io_bladedweapons" },
    shields = { "shield", "щит", "cont_io_shields" },
    helmetsandgloves = { "helmet", "hat", "cap", "glove", "bracer", "gauntlet", "шлем", "шапк", "перчатк", "наруч", "cont_io_helmetsandgloves" },
    bootsandbelts = { "boot", "shoe", "greave", "belt", "сапог", "ботинк", "обув", "пояс", "cont_io_bootsandbelts" },
    chestandpants = { "chest", "pants", "armor", "armour", "cuirass", "robe", "tunic", "shirt", "leggings", "breast", "доспех", "нагрудник", "кирас", "роба", "штаны", "поножи", "туник", "cont_io_chestandpants" },
    accessories = { "accessory", "accessories", "ring", "amulet", "necklace", "belt", "кольц", "амулет", "ожерел", "аксессуар", "cont_io_accessories" },
    questitems = { "quest", "квест", "задани", "cont_io_questitems" },
    junk = { "junk", "trash", "ware", "purse", "хлам", "мусор", "товар", "кошелек", "пожитк", "cont_io_purseandwares" },
}


local function GetItemRarity(guid)
    if not guid or guid == "" then return "Common" end
    local it = SafeGetItemEntity(guid)
    if it then
        local r = nil
        pcall(function() r = it.Rarity end)
        if r and r ~= "" then return r end
    end
    return "Common"
end

local function IsModSettingsBook(itemGuid, sIdLower, tmplLower)
    if not itemGuid or itemGuid == "" then return false end
    local it = SafeGetItemEntity(itemGuid)
    local sId = tostring(sIdLower or (it and it.StatsId) or ""):lower()
    local tmpl = tostring(tmplLower or Osi.GetTemplate(itemGuid) or ""):lower()
    local rtName = ""
    pcall(function()
        if it and it.RootTemplate and it.RootTemplate.Name then
            rtName = tostring(it.RootTemplate.Name):lower()
        end
    end)

    if IsAutoLootTemplate and IsAutoLootTemplate(tmpl, itemGuid) then return true end

    local combined = sId .. " " .. tmpl .. " " .. rtName
    if combined:find("autoloot", 1, true)
       or combined:find("settings", 1, true)
       or combined:find("setting_book", 1, true)
       or combined:find("settings_book", 1, true)
       or combined:find("book_settings", 1, true)
       or combined:find("leaderlib", 1, true)
       or combined:find("epip", 1, true)
       or combined:find("pip_", 1, true)
       or combined:find("config", 1, true)
       or combined:find("cheatbook", 1, true)
       or combined:find("thecheatbook", 1, true)
       or combined:find("modmenu", 1, true)
       or combined:find("mod_options", 1, true)
       or combined:find("modoptions", 1, true)
       or combined:find("rulebook", 1, true)
       or combined:find("rules_book", 1, true)
       or combined:find("odinblade_settings", 1, true)
       or combined:find("odin_settings", 1, true)
       or combined:find("mod_settings", 1, true)
       or combined:find("modsettings", 1, true) then
        return true
    end
    return false
end

local function IsGameJunkItem(itemGuid, sIdLower, tmplLower)
    if not itemGuid or itemGuid == "" then return false end

    -- Story / Quest Protection
    local isStory = false
    pcall(function() isStory = (Osi.ItemIsStoryItem(itemGuid) == 1) end)
    if isStory then return false end

    -- Never mark mod settings books as junk
    if IsModSettingsBook(itemGuid, sIdLower, tmplLower) then return false end

    -- STRICT PROTECTION: Equipment, fish bones, cups, mugs, food, and drinks are NEVER junk!
    if IsEquipmentItem and IsEquipmentItem(itemGuid, sIdLower, tmplLower) then return false end
    if IsFishBoneItem and IsFishBoneItem(itemGuid, sIdLower, tmplLower) then return false end
    if IsCupOrMugItem and IsCupOrMugItem(itemGuid, sIdLower, tmplLower) then return false end
    if IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower) then return false end
    if IsPassionOfLucian and IsPassionOfLucian(itemGuid, sIdLower, tmplLower) then return false end
    if IsCraftingMaterial and IsCraftingMaterial(itemGuid, sIdLower, tmplLower) then return false end

    local it = SafeGetItemEntity(itemGuid)
    local sId = tostring(sIdLower or (it and it.StatsId) or ""):lower()
    local tmpl = tostring(tmplLower or Osi.GetTemplate(itemGuid) or ""):lower()

    -- USER DIRECTIVE: Broken bottles, fish bones/skeletons, ruby, cups, mugs are crafting ingredients, NOT junk!
    if (sId:find("broken", 1, true) and sId:find("bottle", 1, true))
       or (tmpl:find("broken", 1, true) and tmpl:find("bottle", 1, true))
       or sId:find("broken_bottle", 1, true) or tmpl:find("broken_bottle", 1, true)
       or sId:find("brokenbottle", 1, true) or tmpl:find("brokenbottle", 1, true)
       or sId:find("bottle_broken", 1, true) or tmpl:find("bottle_broken", 1, true) then
        return false
    end
    if (sId:find("fish", 1, true) and (sId:find("bone", 1, true) or sId:find("skeleton", 1, true)))
       or (tmpl:find("fish", 1, true) and (tmpl:find("bone", 1, true) or tmpl:find("skeleton", 1, true)))
       or sId:find("fishbone", 1, true) or tmpl:find("fishbone", 1, true)
       or sId:find("bone_fish", 1, true) or tmpl:find("bone_fish", 1, true)
       or sId:find("fishskeleton", 1, true) or tmpl:find("fishskeleton", 1, true)
       or sId:find("fish_skeleton", 1, true) or tmpl:find("fish_skeleton", 1, true)
       or sId:find("skeleton_fish", 1, true) or tmpl:find("skeleton_fish", 1, true) then
        return false
    end

    -- USER DIRECTIVE: Ruby is needed for crafting, NOT junk!
    if sId:find("ruby", 1, true) or tmpl:find("ruby", 1, true) then
        return false
    end

    -- USER DIRECTIVE: Cups and mugs are needed for crafting (scooping liquids, potions, tea), NOT junk!
    if sId:find("cup", 1, true) or tmpl:find("cup", 1, true)
       or sId:find("mug", 1, true) or tmpl:find("mug", 1, true) then
        return false
    end

    -- Check game tags
    local isTaggedJunk = false
    pcall(function()
        if (Osi.ItemHasTag and (Osi.ItemHasTag(itemGuid, "JUNK") == 1 or Osi.ItemHasTag(itemGuid, "Junk") == 1 or Osi.ItemHasTag(itemGuid, "CON_Junk") == 1))
           or (Osi.IsTagged and (Osi.IsTagged(itemGuid, "JUNK") == 1 or Osi.IsTagged(itemGuid, "Junk") == 1 or Osi.IsTagged(itemGuid, "CON_Junk") == 1)) then
            isTaggedJunk = true
        end
    end)
    if isTaggedJunk then return true end

    -- Check entity properties & stats
    if it then
        local r = ""
        pcall(function() r = tostring(it.Rarity or ""):lower() end)
        if r == "junk" then return true end

        if it.Stats then
            local stRarity = ""
            pcall(function() stRarity = tostring(it.Stats.Rarity or ""):lower() end)
            if stRarity == "junk" then return true end

            local stType = ""
            pcall(function() stType = tostring(it.Stats.ItemType or ""):lower() end)
            if stType == "junk" then return true end
        end
    end

    -- Template and stats prefixes from the game
    if sId:find("^junk_") or tmpl:find("^junk_")
       or sId:find("loot_junk", 1, true) or tmpl:find("loot_junk", 1, true)
       or sId:find("trash_", 1, true) or tmpl:find("trash_", 1, true)
       or sId:find("_debris", 1, true) or tmpl:find("_debris", 1, true) then
        return true
    end

    return false
end

local function IsJunkItem(guid, sId, tmpl)
    if not guid or guid == "" then return false end

    local ok, res = pcall(function()
        local sIdL = tostring(sId or ""):lower()
        local tmplL = tostring(tmpl or ""):lower()
        local both = sIdL .. " " .. tmplL

        -- Never treat mod settings books as junk
        if IsModSettingsBook(guid, sIdL, tmplL) then return false end

        -- STRICT PROTECTION: Equipment, fish bones, cups, mugs, food, and drinks are NEVER junk!
        if IsEquipmentItem and IsEquipmentItem(guid, sIdL, tmplL) then return false end
        if IsFishBoneItem and IsFishBoneItem(guid, sIdL, tmplL) then return false end
        if IsCupOrMugItem and IsCupOrMugItem(guid, sIdL, tmplL) then return false end
        if IsFoodOrDrink and IsFoodOrDrink(guid, sIdL, tmplL) then return false end
        if IsPassionOfLucian and IsPassionOfLucian(guid, sIdL, tmplL) then return false end
        if IsCraftingMaterial and IsCraftingMaterial(guid, sIdL, tmplL) then return false end

        -- USER DIRECTIVE: Paintings are marked as junk/wares for sale, EXCEPT The Passion of Lucian and story paintings!
        if IsPaintingItem and IsPaintingItem(guid, sIdL, tmplL) then
            local isStory = false
            pcall(function() isStory = (Osi.ItemIsStoryItem(guid) == 1) end)
            if isStory then return false end
            return true
        end

        -- Broken bottles, fish bones/skeletons, cups, mugs, ruby are NEVER junk!
        if (sIdL:find("broken", 1, true) and sIdL:find("bottle", 1, true))
           or (tmplL:find("broken", 1, true) and tmplL:find("bottle", 1, true))
           or sIdL:find("broken_bottle", 1, true) or tmplL:find("broken_bottle", 1, true)
           or sIdL:find("brokenbottle", 1, true) or tmplL:find("brokenbottle", 1, true)
           or sIdL:find("bottle_broken", 1, true) or tmplL:find("bottle_broken", 1, true) then
            return false
        end
        if (sIdL:find("fish", 1, true) and (sIdL:find("bone", 1, true) or sIdL:find("skeleton", 1, true)))
           or (tmplL:find("fish", 1, true) and (tmplL:find("bone", 1, true) or tmplL:find("skeleton", 1, true)))
           or sIdL:find("fishbone", 1, true) or tmplL:find("fishbone", 1, true)
           or sIdL:find("bone_fish", 1, true) or tmplL:find("bone_fish", 1, true)
           or sIdL:find("fishskeleton", 1, true) or tmplL:find("fishskeleton", 1, true)
           or sIdL:find("fish_skeleton", 1, true) or tmplL:find("fish_skeleton", 1, true)
           or sIdL:find("skeleton_fish", 1, true) or tmplL:find("skeleton_fish", 1, true) then
            return false
        end
        if sIdL:find("ruby", 1, true) or tmplL:find("ruby", 1, true) then
            return false
        end
        if sIdL:find("cup", 1, true) or tmplL:find("cup", 1, true)
           or sIdL:find("mug", 1, true) or tmplL:find("mug", 1, true) then
            return false
        end

        -- 1. Story / Quest Protection (exempt tableware - world tableware may have story flag set by level designers)
        local isStory = false
        pcall(function() isStory = (Osi.ItemIsStoryItem(guid) == 1) end)
        if isStory and not IsTableware(guid, sIdL, tmplL) then return false end

        -- 1.2 Tableware (spoons, plates, dishes, bowls, forks, platters, saucers, trays, knives, goblets) -> ALWAYS JUNK / WARES
        if IsTableware(guid, sIdL, tmplL) then return true end

        -- 1.5. Items flagged as junk by the game itself
        if IsGameJunkItem(guid, sIdL, tmplL) then return true end

        -- 2. Base engine type checks
        if both:find("key", 1, true) or both:find("lockpick", 1, true) then return false end
        if both:find("book", 1, true) or both:find("scroll", 1, true) or both:find("scrl", 1, true) then return false end
        local isCont = false
        pcall(function() isCont = (Osi.ItemIsContainer(guid) == 1) end)
        if isCont then return false end
        if IsFoodOrDrink and IsFoodOrDrink(nil, both) then return false end

        -- 3. Equipment entity check (weapons, armors, shields, jewelry)
        local it = SafeGetItemEntity(guid)
        if it and it.Stats then
            local itemType = ""
            pcall(function() itemType = tostring(it.Stats.ItemType or ""):lower() end)
            if itemType == "weapon" or itemType == "armor" or itemType == "shield" then
                return false
            end
            local slot = ""
            pcall(function() slot = tostring(it.Stats.Slot or it.Stats.ItemSlot or ""):lower() end)
            if slot ~= "" and slot ~= "none" then
                return false
            end
        end

        -- 4. Currency Check
        if both:find("gold_pile", 1, true) or both:find("goldpile", 1, true) or both:find("loot_gold", 1, true)
           or sIdL == "gold" or tmplL == "gold" then
            return false
        end

        -- 5. Functional Gameplay Whitelist (Never Junk)
        -- Tools, quest objects, and ritual items are STRICTLY PROTECTED and NEVER marked as junk!
        if both:find("tool", 1, true)
           or both:find("identifying", 1, true)
           or both:find("magnif", 1, true)
           or both:find("lockpick", 1, true)
           or both:find("shovel", 1, true)
           or both:find("bedroll", 1, true)
           or both:find("sleeping", 1, true)
           or both:find("pyramid", 1, true)
           or both:find("quill", 1, true)
           or both:find("inkpot", 1, true)
           or both:find("mortar", 1, true)
           or both:find("repair", 1, true)
           or both:find("needle", 1, true)
           or both:find("chisel", 1, true)
           or both:find("tongs", 1, true)
           or both:find("hammer", 1, true)
           or both:find("shears", 1, true)
           or both:find("voodoo", 1, true)
           or both:find("honeycomb", 1, true)
           or both:find("quest", 1, true)
           or both:find("source", 1, true)
           or both:find("ritual", 1, true)
           or both:find("obsidian", 1, true)
           or both:find("siva", 1, true)
           or both:find("meister", 1, true)
           or both:find("purging", 1, true)
           or both:find("sworn", 1, true)
           or both:find("covenant", 1, true) then
            return false
        end

        -- Broken bottles are crafting ingredients for Nailbomb grenades: NEVER JUNK!
        if (both:find("bottle", 1, true) and both:find("broken", 1, true))
           or both:find("broken_bottle", 1, true)
           or both:find("brokenbottle", 1, true)
           or both:find("bottle_broken", 1, true) then
            return false
        end

        -- Fish bones are crafting ingredients: NEVER JUNK!
        if (both:find("fish", 1, true) and both:find("bone", 1, true))
           or both:find("fishbone", 1, true)
           or both:find("bone_fish", 1, true) then
            return false
        end

        -- Ruby is a crafting ingredient: NEVER JUNK!
        if both:find("ruby", 1, true) then
            return false
        end

        local protectedPatterns = {
            -- Weapons and Armor
            "weapon", "sword", "axe", "mace", "dagger", "knife_1h", "bow_", "_bow",
            "crossbow", "spear", "staff", "wand", "shield",
            "helmet", "breastplate", "gloves", "boots", "leggings", "pants", "belt",
            "ring", "amulet", "necklace",
            -- Potions, Drinks, and Food
            "potion", "flask", "food", "dinner", "bread", "cheese", "meat", "fish", "apple", "beer", "wine",
            "con_potion", "con_food", "con_drink",
            -- Body parts & flesh (eaten by Elves)
            "bodypart", "body_part", "severed", "corpse_meat", "corpsemeat", "giblet",
            -- Scrolls and Skillbooks
            "skillbook", "scrl_", "scroll", "recipe", "tome",
            -- Keys and Traps
            "key", "traptool", "trapkit",
            -- Cooking utensils and crafting containers
            "cookingpot", "cooking_pot", "kitchen_pot",
            -- Teapots and Kettles (used for brewing tea buffs)
            "teapot", "tea_pot", "kettle",
            -- Crafting: Cups and Mugs (used in crafting)
            "cup", "mug", "glass_cup", "drink_glass", "wine_glass", "beer_glass",
            "bottle_empty", "flask_empty", "grenade_empty",
            -- Crafting: Broken bottles (used in Nailbomb grenades)
            "broken_bottle", "brokenbottle", "bottle_broken",
            -- Crafting: Cloth and Rags (used in crafting)
            "cloth", "rag", "dirty_cloth", "cloth_dirty", "torn_cloth", "towel", "bandage",
            -- Crafting ingredients and resources (from complete crafting recipes)
            "ingredient", "reagent", "herb", "mushroom", "flower", "essence", "rune", "powder",
            "ore_", "_ore", "ingot", "leather_scrap", "wood_log", "log_wood", "nail", "rope", "thread", "wire", "sinew", "scale",
            "pillow", "feather", "soap",
            "tooth", "teeth", "antler", "tusk", "horn", "claw", "fang",
            "starfish", "shell", "intestine", "tail",
            "hair", "loot_fur", "_fur_", "animal_fur", "fur_scrap", "wool", "yarn",
            "linen", "sheet", "handkerchief", "panties", "sock",
            "doll", "figurine", "honey",
            "sharp_rock", "sharp_metal", "sharp_piece", "pieceofrock",
            -- Story, Ritual, and Quest protections (Meister Siva's ritual bowl, etc.)
            "ritual", "obsidian", "siva", "meister",
            -- Ammo and throwables
            "arrow", "grenade", "bomb", "mine"
        }
        for _, p in ipairs(protectedPatterns) do
            if both:find(p, 1, true) then return false end
        end

        -- Books protection unless ruined/burnt
        if isBook or both:find("book", 1, true) then
            if not (both:find("ruined", 1, true) or both:find("burnt", 1, true) or both:find("burned", 1, true) or both:find("debris", 1, true)) then
                return false
            end
        end

        -- 6. Precious Stones / Gems
        -- Gems (diamond, ruby, sapphire, emerald, pearl, etc.) are valuable trade goods to be sold
        for _, gp in ipairs(GEM_PATTERNS) do
            if both:find(gp, 1, true) then
                return true
            end
        end

        -- 7. Clutter Junk (Tableware, broken items - only Common or None rarity)
        local rar = GetItemRarity(guid)
        if rar and rar ~= "Common" and rar ~= "None" then
            return false
        end

        for _, j in ipairs(JUNK_PATTERNS) do
            if both:find(j, 1, true) then
                return true
            end
        end

        return false
    end)

    if ok then return res else return false end
end

local function DetermineItemCategory(guid, sIdL, tmplL, cfg)
    sIdL = tostring(sIdL or ""):lower()
    tmplL = tostring(tmplL or ""):lower()

    -- Auto-junk (gems, tableware, paintings, clutter) is only turned into
    -- "wares" when the player enabled MARK_JUNK_AS_WARES. Otherwise such items
    -- must keep their real nature and stay with the picker.
    local allowJunk = (cfg == nil) or (cfg.MARK_JUNK_AS_WARES ~= false)

    -- 0. Identifying / Magnifying Glass (must be checked BEFORE tools/food/materials!)
    if sIdL:find("identifying", 1, true) or tmplL:find("identifying", 1, true)
       or sIdL:find("magnifying", 1, true) or tmplL:find("magnifying", 1, true)
       or tmplL:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true)
       or sIdL:find("tool_identifying", 1, true) then
        return "identifyingglass"
    end

    -- 1. Keys & Lockpicks
    -- NOTE: "key" must match a whole word, otherwise whiskey/turkey/monkey
    -- get sorted into the keys bag and handed to the thief.
    local isKey = false
    pcall(function() isKey = (Osi.ItemIsKey(guid) == 1) end)
    local isKeyWord = HasWord(sIdL, "key") or HasWord(tmplL, "key")
                   or HasWord(sIdL, "keys") or HasWord(tmplL, "keys")
                   or sIdL:find("keyring", 1, true) or tmplL:find("keyring", 1, true)
                   or sIdL:find("lockpick", 1, true) or tmplL:find("lockpick", 1, true)
    if isKey or isKeyWord then
        return "keys"
    end

    -- 2. Quest items
    local isStory = false
    pcall(function() isStory = (Osi.ItemIsStoryItem(guid) == 1) end)
    if isStory or sIdL:find("quest", 1, true) or tmplL:find("quest", 1, true) then
        return "questitems"
    end

    -- 2.1 The Passion of Lucian and Paintings
    -- USER DIRECTIVE: Картины тоже помечаются как мусор (junk/wares), за исключением The Passion of Lucian!
    if IsPaintingItem and IsPaintingItem(guid, sIdL, tmplL) then
        if isStory or (IsPassionOfLucian and IsPassionOfLucian(guid, sIdL, tmplL)) then
            return "questitems"
        end
        if allowJunk then
            return "junk"
        end
    end

    -- 2.2 Crafting Materials & Ingredients
    -- USER DIRECTIVE: All crafting ingredients must be categorized as materials, NOT junk/wares!
    if IsCraftingMaterial and IsCraftingMaterial(guid, sIdL, tmplL) then
        return "materials"
    end

    -- 2.4. Fish bones & crafting materials (Broken bottles, fish bones/skeletons, ruby) -> ALWAYS materials, never wares!
    -- USER DIRECTIVE: Broken bottles and fish bones are crafting ingredients, NOT junk/wares!
    -- USER DIRECTIVE: Ruby is needed for crafting, NOT wares!
    if (IsFishBoneItem and IsFishBoneItem(guid, sIdL, tmplL))
       or (sIdL:find("broken", 1, true) and sIdL:find("bottle", 1, true))
       or (tmplL:find("broken", 1, true) and tmplL:find("bottle", 1, true))
       or sIdL:find("broken_bottle", 1, true) or tmplL:find("broken_bottle", 1, true)
       or sIdL:find("brokenbottle", 1, true) or tmplL:find("brokenbottle", 1, true)
       or sIdL:find("bottle_broken", 1, true) or tmplL:find("bottle_broken", 1, true)
       or (sIdL:find("fish", 1, true) and (sIdL:find("bone", 1, true) or sIdL:find("skeleton", 1, true)))
       or (tmplL:find("fish", 1, true) and (tmplL:find("bone", 1, true) or tmplL:find("skeleton", 1, true)))
       or sIdL:find("fishbone", 1, true) or tmplL:find("fishbone", 1, true)
       or sIdL:find("bone_fish", 1, true) or tmplL:find("bone_fish", 1, true)
       or sIdL:find("fishskeleton", 1, true) or tmplL:find("fishskeleton", 1, true)
       or sIdL:find("fish_skeleton", 1, true) or tmplL:find("fish_skeleton", 1, true)
       or sIdL:find("skeleton_fish", 1, true) or tmplL:find("skeleton_fish", 1, true)
       or sIdL:find("ruby", 1, true) or tmplL:find("ruby", 1, true) then
        return "materials"
    end

    -- 2.45. Cups & Mugs: crafting tools/containers (scooping liquids, making potions/tea) -> NEVER wares/junk!
    -- USER DIRECTIVE: Кружки и чашки нужны для крафта, как и рыбья кость!
    if (IsCupOrMugItem and IsCupOrMugItem(guid, sIdL, tmplL))
       or sIdL:find("cup", 1, true) or tmplL:find("cup", 1, true)
       or sIdL:find("mug", 1, true) or tmplL:find("mug", 1, true) then
        if (IsFoodOrDrink and IsFoodOrDrink(guid, sIdL, tmplL))
           or sIdL:find("tea", 1, true) or tmplL:find("tea", 1, true)
           or sIdL:find("beer", 1, true) or tmplL:find("beer", 1, true)
           or sIdL:find("water", 1, true) or tmplL:find("water", 1, true)
           or sIdL:find("wine", 1, true) or tmplL:find("wine", 1, true)
           or sIdL:find("drink", 1, true) or tmplL:find("drink", 1, true) then
            return "food"
        end
        return "materials"
    end

    -- 2.48. Food & Drink -> ALWAYS food!
    if IsFoodOrDrink and IsFoodOrDrink(guid, sIdL, tmplL) then
        return "food"
    end

    -- 2.5. Already marked as wares (explicitly marked by player or AutoLoot junk marking)
    -- USER DIRECTIVE: Items marked as wares must immediately be categorized as "junk" (wares),
    -- so they don't get trapped in Book bags, Armor bags, or Weapon bags!
    -- Protected items (equipment, fish bones, cups/mugs, food/drink) are NEVER wares!
    if not (IsModSettingsBook and IsModSettingsBook(guid, sIdL, tmplL)) then
        local isWare = false
        if AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(guid) then
            isWare = true
        elseif _G.IsItemMarkedAsWares and _G.IsItemMarkedAsWares(guid) then
            isWare = true
        end
        if isWare and not (IsEquipmentItem and IsEquipmentItem(guid, sIdL, tmplL))
                  and not (IsFishBoneItem and IsFishBoneItem(guid, sIdL, tmplL))
                  and not (IsCupOrMugItem and IsCupOrMugItem(guid, sIdL, tmplL))
                  and not (IsFoodOrDrink and IsFoodOrDrink(guid, sIdL, tmplL)) then
            return "junk"
        end
    end

    -- 2.7. Precious Stones / Gems (EXCEPT ruby) -> Wares/Junk for sale!
    -- USER DIRECTIVE: Все драгоценные камни стоит сразу помечать как товары, за исключением рубина.
    local isGem = false
    if GEM_PATTERNS then
        for _, gp in ipairs(GEM_PATTERNS) do
            if sIdL:find(gp, 1, true) or tmplL:find(gp, 1, true) then
                isGem = true
                break
            end
        end
    end
    if (isGem or sIdL:find("gem", 1, true) or tmplL:find("gem", 1, true)
       or sIdL:find("diamond", 1, true) or tmplL:find("diamond", 1, true)
       or sIdL:find("sapphire", 1, true) or tmplL:find("sapphire", 1, true)
       or sIdL:find("emerald", 1, true) or tmplL:find("emerald", 1, true)
       or sIdL:find("pearl", 1, true) or tmplL:find("pearl", 1, true))
       and not (sIdL:find("ruby", 1, true) or tmplL:find("ruby", 1, true))
       and allowJunk then
        return "junk"
    end

    -- 2.8. Tableware (spoons, plates, dishes, bowls, forks, platters, saucers, trays, knives, cups, mugs, etc.) -> Wares/Junk for sale!
    -- USER DIRECTIVE: Ложки, тарелки, миски и вилки можно смело помечать как товар.
    if allowJunk and IsTableware(guid, sIdL, tmplL) then
        return "junk"
    end

    -- 3. Skillbooks
    if sIdL:find("skillbook", 1, true) or tmplL:find("skillbook", 1, true)
       or sIdL:find("book_skill", 1, true) or tmplL:find("book_skill", 1, true) then
        return "skillbooks"
    end

    -- 4. Potions & Elixirs
    if sIdL:find("potion", 1, true) or tmplL:find("potion", 1, true) or sIdL:find("^con_potion") or sIdL:find("elixir", 1, true) then
        return "potions"
    end

    -- 5. Scrolls
    -- USER DIRECTIVE: все свитки лучше передавать магу при их подборе
    if (IsScrollItem and IsScrollItem(guid, sIdL, tmplL))
       or sIdL:find("scroll", 1, true) or tmplL:find("scroll", 1, true)
       or sIdL:find("scrl", 1, true) or tmplL:find("scrl", 1, true) then
        return "scrolls"
    end

    -- 6. Bombs & Grenades
    if sIdL:find("grenade", 1, true) or tmplL:find("grenade", 1, true)
       or sIdL:find("bomb", 1, true) or tmplL:find("bomb", 1, true)
       or sIdL:find("^grn_", 1, true) or tmplL:find("^grn_", 1, true) then
        return "bombs"
    end

    -- 7. Arrows & Quivers & Arrow Crafting Components (Arrowheads, Shafts, Antlers, Sinew)
    local isArr = false
    if (sIdL:find("arrow", 1, true) and not sIdL:find("yarrow", 1, true) and not sIdL:find("sparrow", 1, true) and not sIdL:find("narrow", 1, true))
       or (tmplL:find("arrow", 1, true) and not tmplL:find("yarrow", 1, true) and not tmplL:find("sparrow", 1, true) and not tmplL:find("narrow", 1, true))
       or sIdL:find("quiver", 1, true) or tmplL:find("quiver", 1, true)
       or sIdL:find("antler", 1, true) or tmplL:find("antler", 1, true)
       or sIdL:find("sinew", 1, true) or tmplL:find("sinew", 1, true)
       or sIdL:find("bowstring", 1, true) or tmplL:find("bowstring", 1, true) then
        isArr = true
    end
    if isArr then
        return "arrows"
    end

    -- 8. Runes & Rune frames
    if sIdL:find("rune", 1, true) or tmplL:find("rune", 1, true) then
        return "runes"
    end

    -- 9. Essences
    if sIdL:find("essence", 1, true) or tmplL:find("essence", 1, true) or sIdL:find("pixie", 1, true) or tmplL:find("pixie", 1, true) then
        return "essence"
    end

    -- 11. Ingredients & Raw Materials
    if sIdL:find("ingredient", 1, true) or tmplL:find("ingredient", 1, true)
       or sIdL:find("reagent", 1, true) or tmplL:find("reagent", 1, true)
       or sIdL:find("herb", 1, true) or tmplL:find("herb", 1, true)
       or sIdL:find("flower", 1, true) or tmplL:find("flower", 1, true)
       or sIdL:find("mushroom", 1, true) or tmplL:find("mushroom", 1, true)
       or sIdL:find("ore_", 1, true) or sIdL:find("_ore", 1, true)
       or sIdL:find("ingot", 1, true) or tmplL:find("ingot", 1, true)
       or sIdL:find("thread", 1, true) or tmplL:find("thread", 1, true)
       or sIdL:find("leather_scrap", 1, true) or tmplL:find("leather_scrap", 1, true)
       or sIdL:find("cloth_scrap", 1, true) or tmplL:find("cloth_scrap", 1, true)
       or sIdL:find("bone_", 1, true) or tmplL:find("bone_", 1, true) then
        return "materials"
    end

    -- 12. Food & Drink
    if IsFoodOrDrink and IsFoodOrDrink(guid, sIdL .. " " .. tmplL) then
        return "food"
    end

    -- 13. Regular readable books / letters / notes (non-skillbooks)
    if sIdL:find("book", 1, true) or tmplL:find("book", 1, true)
       or sIdL:find("letter", 1, true) or tmplL:find("letter", 1, true)
       or sIdL:find("tome", 1, true) or tmplL:find("tome", 1, true)
       or sIdL:find("parchment", 1, true) or tmplL:find("parchment", 1, true)
       or sIdL:find("journal", 1, true) or tmplL:find("journal", 1, true) then
        return "books"
    end

    -- 14. Magic Weapons (Staves, Wands)
    if sIdL:find("staff", 1, true) or tmplL:find("staff", 1, true)
       or sIdL:find("wand", 1, true) or tmplL:find("wand", 1, true)
       or sIdL:find("wpn_staff", 1, true) or tmplL:find("wpn_staff", 1, true)
       or sIdL:find("wpn_wand", 1, true) or tmplL:find("wpn_wand", 1, true) then
        return "magicweapons"
    end

    -- 15. Ranged Weapons (Bows, Crossbows)
    if (sIdL:find("bow", 1, true) or tmplL:find("bow", 1, true))
       and not sIdL:find("bowl", 1, true) and not tmplL:find("bowl", 1, true)
       and not sIdL:find("elbow", 1, true) and not tmplL:find("elbow", 1, true) then
        return "rangedweapons"
    end
    if sIdL:find("crossbow", 1, true) or tmplL:find("crossbow", 1, true) then
        return "rangedweapons"
    end

    -- 16. Blunt Weapons (Maces, Hammers, Clubs, Warhammers, Flails)
    if sIdL:find("mace", 1, true) or tmplL:find("mace", 1, true)
       or sIdL:find("club", 1, true) or tmplL:find("club", 1, true)
       or sIdL:find("hammer", 1, true) or tmplL:find("hammer", 1, true)
       or sIdL:find("warhammer", 1, true) or tmplL:find("warhammer", 1, true)
       or sIdL:find("flail", 1, true) or tmplL:find("flail", 1, true) then
        return "bluntweapons"
    end

    -- 17. Bladed Weapons (Swords, Daggers, Axes, Greatswords, Scythes, Spears)
    if sIdL:find("sword", 1, true) or tmplL:find("sword", 1, true)
       or sIdL:find("dagger", 1, true) or tmplL:find("dagger", 1, true)
       or sIdL:find("knife", 1, true) or tmplL:find("knife", 1, true)
       or sIdL:find("axe", 1, true) or tmplL:find("axe", 1, true)
       or sIdL:find("greatsword", 1, true) or tmplL:find("greatsword", 1, true)
       or sIdL:find("scythe", 1, true) or tmplL:find("scythe", 1, true)
       or sIdL:find("spear", 1, true) or tmplL:find("spear", 1, true)
       or sIdL:find("cleaver", 1, true) or tmplL:find("cleaver", 1, true) then
        return "bladedweapons"
    end

    -- 18. Shields
    if sIdL:find("shield", 1, true) or tmplL:find("shield", 1, true)
       or sIdL:find("arm_shield", 1, true) or tmplL:find("arm_shield", 1, true) then
        return "shields"
    end

    -- 19. Helmets and Gloves
    if sIdL:find("helmet", 1, true) or tmplL:find("helmet", 1, true)
       or sIdL:find("hat", 1, true) or tmplL:find("hat", 1, true)
       or sIdL:find("glove", 1, true) or tmplL:find("glove", 1, true)
       or sIdL:find("bracer", 1, true) or tmplL:find("bracer", 1, true)
       or sIdL:find("gauntlet", 1, true) or tmplL:find("gauntlet", 1, true)
       or sIdL:find("arm_helmet", 1, true) or tmplL:find("arm_helmet", 1, true)
       or sIdL:find("arm_glove", 1, true) or tmplL:find("arm_glove", 1, true)
       or sIdL:find("arm_hat", 1, true) or tmplL:find("arm_hat", 1, true) then
        return "helmetsandgloves"
    end

    -- 20. Boots and Belts
    if sIdL:find("boot", 1, true) or tmplL:find("boot", 1, true)
       or sIdL:find("shoe", 1, true) or tmplL:find("shoe", 1, true)
       or sIdL:find("greave", 1, true) or tmplL:find("greave", 1, true)
       or sIdL:find("belt", 1, true) or tmplL:find("belt", 1, true)
       or sIdL:find("arm_boot", 1, true) or tmplL:find("arm_boot", 1, true)
       or sIdL:find("arm_belt", 1, true) or tmplL:find("arm_belt", 1, true) then
        return "bootsandbelts"
    end

    -- 21. Chest and Pants (Armor)
    if sIdL:find("upperbody", 1, true) or tmplL:find("upperbody", 1, true)
       or sIdL:find("lowerbody", 1, true) or tmplL:find("lowerbody", 1, true)
       or sIdL:find("breast", 1, true) or tmplL:find("breast", 1, true)
       or sIdL:find("cuirass", 1, true) or tmplL:find("cuirass", 1, true)
       or sIdL:find("robe", 1, true) or tmplL:find("robe", 1, true)
       or sIdL:find("tunic", 1, true) or tmplL:find("tunic", 1, true)
       or sIdL:find("shirt", 1, true) or tmplL:find("shirt", 1, true)
       or sIdL:find("pants", 1, true) or tmplL:find("pants", 1, true)
       or sIdL:find("leggings", 1, true) or tmplL:find("leggings", 1, true)
       or ((sIdL:find("plate", 1, true) or tmplL:find("plate", 1, true))
           and not sIdL:find("rich_plate", 1, true) and not tmplL:find("rich_plate", 1, true)
           and not sIdL:find("silver", 1, true) and not sIdL:find("gold", 1, true)
           and not sIdL:find("dish", 1, true) and not sIdL:find("item_rich", 1, true))
       or sIdL:find("arm_upperbody", 1, true) or tmplL:find("arm_upperbody", 1, true)
       or sIdL:find("arm_lowerbody", 1, true) or tmplL:find("arm_lowerbody", 1, true) then
        return "chestandpants"
    end

    -- 22. Accessories (Rings, Amulets, Necklaces)
    if sIdL:find("ring", 1, true) or tmplL:find("ring", 1, true)
       or sIdL:find("amulet", 1, true) or tmplL:find("amulet", 1, true)
       or sIdL:find("necklace", 1, true) or tmplL:find("necklace", 1, true)
       or sIdL:find("arm_ring", 1, true) or tmplL:find("arm_ring", 1, true)
       or sIdL:find("arm_amulet", 1, true) or tmplL:find("arm_amulet", 1, true) then
        return "accessories"
    end

    -- 23. Junk / Wares fallback
    local allowJunk = (cfg == nil) or (cfg.MARK_JUNK_AS_WARES ~= false)
    if allowJunk and (IsGameJunkItem(guid, sIdL, tmplL) or IsJunkItem(guid, sIdL, tmplL)) then
        return "junk"
    end

    return nil
end

local function IsProtectedWorldQuestItem(guid, sIdL, tmplL, rtName)
    local combined = (sIdL or "") .. " " .. (tmplL or "") .. " " .. (rtName or "")
    if IsPassionOfLucian and IsPassionOfLucian(guid, sIdL, tmplL) then
        return true, "The Passion of Lucian quest painting"
    end
if combined:find("1661491d-bc49-4930-a871-f61826632a06", 1, true) 
       or combined:find("eternalstormblade", 1, true) 
       or combined:find("eternal_stormblade", 1, true) then
        return true, "Eternal Stormblade (arena trigger)"
    end

    -- 1. Teleportation Pyramids (placed on ground as teleport beacons)
    if combined:find("pyramid", 1, true) then return true, "teleporter pyramid" end

    -- 2. Meister Siva's Source Mastery Ritual Items (placed in incinerator/ground)
    if combined:find("ritualbowl", 1, true) or combined:find("ritual_bowl", 1, true)
       or combined:find("obsidianblade", 1, true) or combined:find("obsidian_blade", 1, true)
       or combined:find("ritualblade", 1, true) or combined:find("ritual_blade", 1, true) then
        return true, "Meister Siva ritual item"
    end

    -- 3. Puzzle conductors, capacitors, and weights (Nameless Isle Academy, Arx Cathedral, etc.)
    if combined:find("phase_capacitor", 1, true) or combined:find("phasecapacitor", 1, true)
       or combined:find("puz_capacitor", 1, true) or combined:find("puz_relay", 1, true)
       or combined:find("puz_weight", 1, true) or combined:find("puzzleweight", 1, true)
       or combined:find("puzzle_weight", 1, true) or combined:find("puz_block", 1, true) then
        return true, "puzzle capacitor/weight"
    end

    -- 4. Soul Jars & Phylacteries on altars / in world
    if combined:find("souljar", 1, true) or combined:find("soul_jar", 1, true)
       or combined:find("phylactery", 1, true) then
        return true, "soul jar/phylactery"
    end

    -- 5. Quest scene objects & interactive proxies (Withermoore's spear, Alexander statue/head, etc.)
    if combined:find("hideandseek_spear", 1, true)
       or combined:find("fluffyspear", 1, true)
       or combined:find("braccus_spear", 1, true)
       or combined:find("spear_braccus", 1, true)
       or combined:find("alexandarstatue", 1, true)
       or combined:find("alexanderhead", 1, true)
       or combined:find("donotuse_rc_", 1, true) then
        return true, "quest scene/interaction object"
    end

    -- 6. Source Fountain, Source Well, Source Altar — критически важные квестовые объекты!
    --    Фонтан истока не работает из инвентаря, нельзя его трогать!
    if combined:find("sourcefountain", 1, true) or combined:find("source_fountain", 1, true)
       or combined:find("sourcewell", 1, true) or combined:find("source_well", 1, true)
       or combined:find("sourcealtar", 1, true) or combined:find("source_altar", 1, true)
       or combined:find("quest_source", 1, true)
       or (sIdL:find("quest_", 1, true) and (sIdL:find("fountain", 1, true) or sIdL:find("well", 1, true) or sIdL:find("altar", 1, true))) then
        return true, "Source Fountain/Well/Altar quest object"
    end

    return false, nil
end

IsValidPickupItem = function(guid, charGuid, mode, isFromContainer, cfg)
    if not guid or guid == "" then return false end
    local _itPick = SafeGetItemEntity(guid)
    if _itPick and _itPick.CanBePickedUp == false then return false end
    if IsBuriedOrDirtMound(guid) then return false end
    local norm = NormalizeGuid(guid)
    if norm and norm ~= guid and IsBuriedOrDirtMound(norm) then return false end
    if IsDroppedItem(guid) then
        DebugLog("drop_" .. guid, string.format("Item %s (%s) skipped: in dropped grace period", Short(guid), tostring(tmpl)))
        return false
    end
    if norm and IsDroppedItem(norm) then
        DebugLog("drop_" .. guid, string.format("Item %s (%s) skipped: norm in dropped grace period", Short(guid), tostring(tmpl)))
        return false
    end
    if IsUncollectable(guid) then
        DebugLog("uncoll_" .. guid, string.format("Item %s (%s) skipped: marked uncollectable", Short(guid), tostring(tmpl)))
        return false
    end
    local tmpl = Osi.GetTemplate(guid)
    -- Hidden NPC natural weapons must never enter a party inventory. They are
    -- invisible, unbreakable and undroppable, but still weigh tens of kilograms
    -- each; a corpse loot pass used to collect them.
    local rulesEarly = AutoLoot.ItemRules or _G.ItemRules
    if rulesEarly and rulesEarly.IsHiddenNpcTemplateItem and rulesEarly.IsHiddenNpcTemplateItem(nil, tmpl) then
        DebugLog("hidden_npc_" .. guid, string.format(
            "Item %s (%s) skipped: hidden NPC natural weapon", Short(guid), tostring(tmpl)))
        return false
    end
    if Osi.ItemIsDestroyed(guid) == 1 then return false end
    if not isFromContainer and Osi.ItemIsInInventory(guid) == 1 then return false end

    cfg = cfg or GetPlayerConfig(charGuid)

    local _itEarly = SafeGetItemEntity(guid)
    local _sIdEarly = _itEarly and _itEarly.StatsId
    if IsForbiddenJunkItem(_sIdEarly, tmpl) then
        DebugLog("forbidden_junk_" .. guid, string.format("Item %s (%s) skipped: forbidden junk", Short(guid), tostring(tmpl)))
        return false
    end

    -- In any mode other than STEAL, never steal owned items/containers!
    if mode ~= MODE_STEAL then
        if IsItemForbiddenInNormalMode(guid, charGuid) then
            DebugLog("owned_" .. guid, string.format("Item %s (%s) skipped: forbidden in normal mode (owned)", Short(guid), tostring(tmpl)))
            return false
        end
    end

    -- ALWAYS prioritize gold pickup!
    if IsGoldItem(guid, nil, tmpl) then
        return true
    end

    local item = SafeGetItemEntity(guid)
    if not item then
        if isFromContainer then return true end
        DebugLog("noent_" .. guid, string.format("Item %s (%s) skipped: no entity found", Short(guid), tostring(tmpl)))
        return false
    end
    if not IsItemProxy(item) then
        DebugLog("notproxy_" .. guid, string.format("Item %s (%s) skipped: not item proxy", Short(guid), tostring(tmpl)))
        return false
    end

    local sId = tostring(item.StatsId or ""); local sIdL = sId:lower()
    local tmplL = tostring(tmpl or ""):lower()
    local rtName = ""; pcall(function() rtName = tostring(item.RootTemplate and item.RootTemplate.Name or ""):lower() end)

    -- Herb Gardens (official Larian Gift Bag AS_GrowYourHerbs): a planted
    -- seed/crop must remain in the ground while it grows. Auto-pickup would
    -- cancel the GROWING status and destroy the garden. The scanner's garden
    -- harvest path handles ripe crops; unripe crops are skipped here. Seeds
    -- inside a container are normal loot and must stay collectable.
    if not isFromContainer and AutoLoot.ItemRules then
        local rules = AutoLoot.ItemRules
        local candidate = (rules.IsGardenCrop and rules.IsGardenCrop(sIdL, tmplL, rtName))
            or (rules.IsGardenSeedling and rules.IsGardenSeedling(sIdL, tmplL, rtName))
        if candidate then
            -- A plain seed on the ground is ordinary loot. A growing or grown
            -- crop is protected here. The planting bucket
            -- (CON_GYH_Seedling_Bucket*) is protected while it is an active
            -- crop, but after a harvest it is just an empty pot with soil and
            -- should be collected. Loot.IsEmptyGardenPlot allows that only
            -- after a short grace period, which also covers the moment between
            -- planting and the GROWING status being applied.
            local isPlot = rules.IsGardenSeedling
                and rules.IsGardenSeedling(sIdL, tmplL, rtName)
            local isCrop = true
            if AutoLoot.IsGardenCropItem then
                local ok, active = pcall(AutoLoot.IsGardenCropItem, guid)
                if ok then isCrop = active and true or false end
            end
            local isEmptyPlot = false
            if isPlot and not isCrop and AutoLoot.IsEmptyGardenPlot then
                local ok, ready = pcall(AutoLoot.IsEmptyGardenPlot, guid)
                isEmptyPlot = ok and ready and true or false
            end
            if (isPlot or isCrop) and not isEmptyPlot then
                DebugLog("garden_seedling", string.format("Item %s (%s) skipped: planted Herb Gardens crop", Short(guid), tostring(tmpl)))
                return false
            end
        end
    end

    -- Gargoyle's Maze Crumbling Skulls: never auto-pickup so player can solve the maze puzzle!
    if tmplL:find("2c242e1c-795f-4ef2-89cf-d357a8097a2f", 1, true)
       or tmplL:find("labyrinth_puz_oneusekey", 1, true)
       or tmplL:find("maze_oneusekey", 1, true)
       or sIdL:find("labyrinth_puz_oneusekey", 1, true)
       or rtName:find("labyrinth_puz_oneusekey", 1, true)
       or (item and item.Key and tostring(item.Key):lower() == "tower_garden_door_key") then
        return false
    end

    -- Teapots & Kettles: never auto-pickup from world so player can use them for tea brewing
    if sIdL:find("teapot", 1, true) or tmplL:find("teapot", 1, true)
       or sIdL:find("tea_pot", 1, true) or tmplL:find("tea_pot", 1, true)
       or sIdL:find("kettle", 1, true) or tmplL:find("kettle", 1, true) then
        DebugLog("teapot_" .. guid, string.format("Item %s (%s) skipped: teapot/kettle", Short(guid), tostring(tmpl)))
        return false
    end

    -- Environment Clutter & Lightsources: NEVER auto-pickup candles, torches, lanterns, chandeliers, etc.
    -- Do not apply this to actual weapons: some maces/torches use a light-source
    -- root template and were incorrectly skipped as environment candles.
    local isWeaponLike = sIdL:find("wpn_", 1, true) or tmplL:find("wpn_", 1, true)
                      or sIdL:find("weapon", 1, true) or tmplL:find("weapon", 1, true)
    if not isWeaponLike and (
       sIdL:find("candle", 1, true) or tmplL:find("candle", 1, true)
       or sIdL:find("candlestick", 1, true) or tmplL:find("candlestick", 1, true)
       or sIdL:find("candelab", 1, true) or tmplL:find("candelab", 1, true)
       or sIdL:find("chandelier", 1, true) or tmplL:find("chandelier", 1, true)
       or sIdL:find("lantern", 1, true) or tmplL:find("lantern", 1, true)
       or sIdL:find("torch", 1, true) or tmplL:find("torch", 1, true)
       or sIdL:find("brazier", 1, true) or tmplL:find("brazier", 1, true)
       or sIdL:find("campfire", 1, true) or tmplL:find("campfire", 1, true)
       or sIdL:find("fireplace", 1, true) or tmplL:find("fireplace", 1, true)
       or sIdL:find("^lts_", 1, true) or tmplL:find("^lts_", 1, true)
       or tmplL:find("_candle_", 1, true) or tmplL:find("_candlestick_", 1, true)
       or rtName:find("candle", 1, true) or rtName:find("candlestick", 1, true)) then
        DebugLog("candle_" .. guid, string.format("Item %s (%s) skipped: environment candle/lightsource", Short(guid), tostring(tmpl)))
        return false
    end

    -- Environment decoration: декоративные кучи костей скелетов (не крафтинг, не предметы!)
    -- SKEL_Human_Bones_Pile_* — это декорации уровня, их нельзя подбирать
    if tmplL:find("skel_", 1, true) and (tmplL:find("bones_pile", 1, true) or tmplL:find("bone_pile", 1, true)
       or tmplL:find("bonespile", 1, true) or tmplL:find("bonepile", 1, true)) then
        DebugLog("bonepile_" .. guid, string.format("Item %s (%s) skipped: environment bone pile decoration", Short(guid), tostring(tmpl)))
        return false
    end

    -- Engine dummy/internal items: WPN_Dummy_For_Equipment и подобные внутренние предметы движка
    if sIdL:find("dummy_for_", 1, true) or sIdL:find("wpn_dummy", 1, true)
       or tmplL:find("dummy_for_equipment", 1, true) or rtName:find("dummy_for_equipment", 1, true) then
        DebugLog("dummy_" .. guid, string.format("Item %s (%s) skipped: engine dummy/internal item", Short(guid), tostring(tmpl)))
        return false
    end

    if IsGoldItem(guid, sIdL, tmplL) then return true end

    local isUsefulBarrel = cfg.PICKUP_USEFUL_BARRELS and IsUsefulBarrel(guid, sIdL, tmplL)
    local isUtility = IsUtilityItem(guid, sIdL, tmplL)
    local isFood = IsFoodOrDrink(sIdL, tmplL)
    local isBookOrScroll = IsBookOrScroll(sIdL, tmplL)
    local isTableware = IsTableware(guid, sIdL, tmplL)
    local isEquipment = false
    pcall(function() isEquipment = (Osi.ItemIsEquipable(guid) == 1) end)
    local isMaterialOrClutter = sIdL:find("bone", 1, true) or tmplL:find("bone", 1, true)
                             or sIdL:find("skeleton", 1, true) or tmplL:find("skeleton", 1, true)
                             or sIdL:find("skull", 1, true) or tmplL:find("skull", 1, true)
                             or sIdL:find("broken", 1, true) or tmplL:find("broken", 1, true)
                             or sIdL:find("ruby", 1, true) or tmplL:find("ruby", 1, true)
                             or sIdL:find("cup", 1, true) or tmplL:find("cup", 1, true)
                             or sIdL:find("mug", 1, true) or tmplL:find("mug", 1, true)
                             or sIdL:find("shell", 1, true) or tmplL:find("shell", 1, true)
                             or sIdL:find("ingot", 1, true) or tmplL:find("ingot", 1, true)
                             or sIdL:find("ore", 1, true) or tmplL:find("ore", 1, true)
                             or sIdL:find("potion", 1, true) or tmplL:find("potion", 1, true)
                             or sIdL:find("grenade", 1, true) or tmplL:find("grenade", 1, true)
                             or sIdL:find("scroll", 1, true) or tmplL:find("scroll", 1, true)
                             or sIdL:find("arrow", 1, true) or tmplL:find("arrow", 1, true)
                             or sIdL:find("feather", 1, true) or tmplL:find("feather", 1, true)
                             or sIdL:find("pillow", 1, true) or tmplL:find("pillow", 1, true)
                             or sIdL:find("soap", 1, true) or tmplL:find("soap", 1, true)
                             or sIdL:find("junk", 1, true) or tmplL:find("junk", 1, true)

    -- Trap-disarming kits are tools, not traps. Their stat id is
    -- TOOL_Trap_DisarmToolkit ("Саперный набор" / "Trap Disarming Kit") and it
    -- contains the word "trap", so the guard below used to discard them
    -- silently. Keep them lootable; real traps still match through the
    -- isTrapLike / puz_trap / mine_ branch.
    local isTrapTool = (sIdL:find("disarmtoolkit", 1, true) ~= nil)
                    or (tmplL:find("disarmtoolkit", 1, true) ~= nil)
                    or (sIdL:find("trapkit", 1, true) ~= nil)
                    or (tmplL:find("trapkit", 1, true) ~= nil)
                    -- Deployable trap items ("Undeployed Firestorm Trap",
                    -- "Неустановленная ловушка ...") are loot, not devices.
                    or (sIdL:find("undeployed", 1, true) ~= nil)
                    or (tmplL:find("undeployed", 1, true) ~= nil)
                    or ((sIdL:find("tool_", 1, true) ~= nil) and (sIdL:find("trap", 1, true) ~= nil))
                    -- TRP_* stats are trap *items* (e.g. TRP_Trap_Molotov_A).
                    -- The "undeployed" keyword only exists in the English name,
                    -- so under any other localization the pickup was skipped
                    -- again. Real terrain traps/mines stay rejected below.
                    or ((sIdL:find("trp_", 1, true) ~= nil or tmplL:find("trp_", 1, true) ~= nil)
                        and not tmplL:find("puz_trap", 1, true)
                        and not tmplL:find("puz_mine", 1, true)
                        and not tmplL:find("mine_", 1, true))
    local isTrapLike = not isTrapTool and ((sIdL:find("trap", 1, true) ~= nil)
                                        or (tmplL:find("trap", 1, true) ~= nil))

    local isTerrainOrLadderOrTrap = (Osi.ItemIsLadder and Osi.ItemIsLadder(guid) == 1)
                                 or sIdL:find("ladder", 1, true) or tmplL:find("ladder", 1, true)
                                 or isTrapLike
                                 or sIdL:find("mine_", 1, true) or tmplL:find("mine_", 1, true)
                                 or tmplL:find("puz_trap", 1, true) or tmplL:find("puz_mine", 1, true)
                                 or sIdL:find("lever", 1, true) or tmplL:find("lever", 1, true)
                                 or sIdL:find("button", 1, true) or tmplL:find("button", 1, true)
    if isTerrainOrLadderOrTrap then
        DebugLog("trap_" .. guid, string.format("Item %s (%s) skipped: terrain trap/ladder/lever",
            Short(guid), tostring(tmpl)))
        return false
    end

    local isLootCandidate = isTableware or isFood or isBookOrScroll or isUtility or isEquipment or isMaterialOrClutter

    if not isFromContainer and not isUsefulBarrel and not isLootCandidate then
        local canPick = true; pcall(function() canPick = (item.CanBePickedUp ~= false) end)
        if not canPick then
            DebugLog("cantpick_" .. guid, string.format("Item %s (%s) skipped: CanBePickedUp == false", Short(guid), tostring(tmpl)))
            return false
        end
    end

    local isPortable = cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(guid)
    if not isFromContainer and isPortable then
        return true
    end

    -- Ground containers should be searched, NEVER vacuumed into inventory as items
    -- (unless portable pickup is enabled and it's a portable container, or it's a useful barrel)
    if not isFromContainer and not isUsefulBarrel and not isPortable and not isTableware then
        if IsContainerLike(guid) then
            DebugLog("cont_ground_" .. guid, string.format("Item %s (%s) skipped: is container (not portable pickup)", Short(guid), tostring(tmpl)))
            return false
        end
    end

    -- Only equipable weapons and armor should be filtered by MIN_RARITY_TO_PICKUP!
    -- Tableware, clutter, junk, bones, materials, food, books do not have equipment rarity.
    if not isFromContainer and isEquipment then
        local r = nil; pcall(function() r = item.Rarity end)
        if not MeetsMinRarity(r, cfg.MIN_RARITY_TO_PICKUP) then
            DebugLog("rarity_" .. guid, string.format("Item %s (%s) skipped: rarity %s < %s", Short(guid), tostring(tmpl), tostring(r), tostring(cfg.MIN_RARITY_TO_PICKUP)))
            return false
        end
    end

    if isFromContainer then return true end

    -- Protect specific world quest, ritual, and puzzle objects on the ground:
    if not isFromContainer then
        local isProtQuest, questReason = IsProtectedWorldQuestItem(guid, sIdL, tmplL, rtName)
        if isProtQuest then
            local isPartyItem = IsPlayerOrPartyMember(Osi.ItemGetOwner(guid)) or IsPlayerOrPartyMember(Osi.ItemGetOriginalOwner(guid))
            local strictProtect = tmplL:find("pyramid", 1, true) or sIdL:find("pyramid", 1, true)
                               or tmplL:find("ritual", 1, true) or sIdL:find("ritual", 1, true)
                               or tmplL:find("obsidian", 1, true) or sIdL:find("obsidian", 1, true)
                               or tmplL:find("phase", 1, true) or sIdL:find("phase", 1, true)
                               or tmplL:find("capacitor", 1, true) or sIdL:find("capacitor", 1, true)
                               or tmplL:find("fluffyspear", 1, true) or tmplL:find("hideandseek_spear", 1, true)
            if strictProtect or not isPartyItem then
                DebugLog("quest_prop_" .. guid, string.format("Item %s (%s) skipped: %s", Short(guid), tostring(tmpl), tostring(questReason)))
                return false
            end
        end
    end

    -- Story items protection for objects in the world:
    -- Quest props, puzzle devices, and ritual items are already protected above by IsProtectedWorldQuestItem!
    -- Equipable items, weapons, armors, utilities, foods, tableware, books, gold, and junk are lootable!
    if Osi.ItemIsStoryItem(guid) == 1 then
        local isKey = sIdL:find("key", 1, true) or tmplL:find("key", 1, true) or tmplL:find("lockpick", 1, true)
        local isBook = isBookOrScroll
        local isPartyItem = IsPlayerOrPartyMember(Osi.ItemGetOwner(guid)) or IsPlayerOrPartyMember(Osi.ItemGetOriginalOwner(guid))
        if not isEquipment then
            isEquipment = sIdL:find("wpn_", 1, true) or tmplL:find("wpn_", 1, true)
                       or sIdL:find("arm_", 1, true) or tmplL:find("armor", 1, true)
                       or sIdL:find("eq_", 1, true) or tmplL:find("eq_", 1, true)
                       or sIdL:find("shield", 1, true) or tmplL:find("shield", 1, true)
                       or sIdL:find("ring", 1, true) or tmplL:find("ring", 1, true)
                       or sIdL:find("amulet", 1, true) or tmplL:find("amulet", 1, true)
                       or sIdL:find("sword", 1, true) or tmplL:find("sword", 1, true)
                       or sIdL:find("dagger", 1, true) or tmplL:find("dagger", 1, true)
        end
        local allowStory = (isUsefulBarrel and CONFIG.USEFUL_BARREL_IGNORE_STORY)
                           or IsWhitelisted(sIdL, tmplL)
                           or isKey
                           or isBook
                           or isPartyItem
                           or isEquipment
                           or isUtility
                           or isFood
                           or isTableware
                           or isMaterialOrClutter
                           or (mode == MODE_STEAL)
                           or (cfg and cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL == true)
                           or IsJunkItem(guid, sIdL, tmplL)
        if not allowStory then
            DebugLog("story_" .. guid, string.format("Item %s (%s) skipped: story item blocked", Short(guid), tostring(tmpl)))
            return false
        end
    end
    if isUsefulBarrel then return true end
    if not isLootCandidate then
        if sId == "" and tmplL == "" and not isPortable then
            DebugLog("emptyid_" .. guid, string.format("Item %s (%s) skipped: empty sId & tmpl", Short(guid), tostring(tmpl)))
            return false
        end
        if IsBannedFurniture(guid, sId, tmpl) then
            DebugLog("furn_" .. guid, string.format("Item %s (%s, sId=%s) skipped: banned furniture", Short(guid), tostring(tmpl), tostring(sId)))
            return false
        end
    end
    return true
end



-- Export filters to _G
_G.IsGoldItem = IsGoldItem
_G.IsItemProxy = IsItemProxy
_G.GetContainerEntity = GetContainerEntity
_G.GetContainerItemCount = GetContainerItemCount
_G.MarkContainerKnown = MarkContainerKnown
_G.RefreshShovelDatabases = RefreshShovelDatabases
_G.IsOffStage = IsOffStage
_G.IsDirtMound = IsDirtMound
_G.IsBuriedOrDirtMound = IsBuriedOrDirtMound
_G.IsProtectedContainer = IsProtectedContainer
_G.IsPortableContainer = IsPortableContainer
_G.GetOwnershipTriggers = GetOwnershipTriggers
_G.IsItemInOwnershipTrigger = IsItemInOwnershipTrigger
_G.IsItemForbiddenInNormalMode = IsItemForbiddenInNormalMode
_G.IsBedrollItem = IsBedrollItem
_G.IsCookingPotItem = IsCookingPotItem
_G.IsContainerLike = IsContainerLike
_G.IsUsefulBarrel = IsUsefulBarrel
_G.IsUtilityItem = IsUtilityItem
_G.IsWhitelisted = IsWhitelisted
_G.IsBannedFurniture = IsBannedFurniture
_G.IsFoodOrDrink = IsFoodOrDrink
_G.HasWord = HasWord
_G.GetRarityRank = GetRarityRank
_G.MeetsMinRarity = MeetsMinRarity
_G.GetItemRarity = GetItemRarity
_G.IsJunkItem = IsJunkItem
_G.IsGameJunkItem = IsGameJunkItem
_G.IsModSettingsBook = IsModSettingsBook
_G.IsValidPickupItem = IsValidPickupItem
_G.BAG_KEYWORDS = BAG_KEYWORDS
_G.DetermineItemCategory = DetermineItemCategory

AutoLoot.IsGoldItem = IsGoldItem
AutoLoot.IsItemProxy = IsItemProxy
AutoLoot.GetContainerEntity = GetContainerEntity
AutoLoot.GetContainerItemCount = GetContainerItemCount
AutoLoot.MarkContainerKnown = MarkContainerKnown
AutoLoot.RefreshShovelDatabases = RefreshShovelDatabases
AutoLoot.IsOffStage = IsOffStage
AutoLoot.IsDirtMound = IsDirtMound
AutoLoot.IsBuriedOrDirtMound = IsBuriedOrDirtMound
AutoLoot.IsProtectedContainer = IsProtectedContainer
AutoLoot.IsPortableContainer = IsPortableContainer
AutoLoot.GetOwnershipTriggers = GetOwnershipTriggers
AutoLoot.IsItemInOwnershipTrigger = IsItemInOwnershipTrigger
AutoLoot.IsItemForbiddenInNormalMode = IsItemForbiddenInNormalMode
AutoLoot.IsBedrollItem = IsBedrollItem
AutoLoot.IsCookingPotItem = IsCookingPotItem
AutoLoot.IsContainerLike = IsContainerLike
AutoLoot.IsUsefulBarrel = IsUsefulBarrel
AutoLoot.IsUtilityItem = IsUtilityItem
AutoLoot.IsWhitelisted = IsWhitelisted
AutoLoot.IsBannedFurniture = IsBannedFurniture
AutoLoot.IsFoodOrDrink = IsFoodOrDrink
AutoLoot.HasWord = HasWord
AutoLoot.GetRarityRank = GetRarityRank
AutoLoot.MeetsMinRarity = MeetsMinRarity
AutoLoot.GetItemRarity = GetItemRarity
AutoLoot.IsJunkItem = IsJunkItem
AutoLoot.IsGameJunkItem = IsGameJunkItem
AutoLoot.IsTableware = IsTableware
_G.IsTableware = IsTableware
AutoLoot.IsModSettingsBook = IsModSettingsBook
AutoLoot.IsValidPickupItem = IsValidPickupItem
AutoLoot.BAG_KEYWORDS = BAG_KEYWORDS
AutoLoot.DetermineItemCategory = DetermineItemCategory
AutoLoot.IsEquipmentItem = IsEquipmentItem
_G.IsEquipmentItem = IsEquipmentItem
AutoLoot.IsFishBoneItem = IsFishBoneItem
_G.IsFishBoneItem = IsFishBoneItem
AutoLoot.IsCupOrMugItem = IsCupOrMugItem

_G.IsCupOrMugItem = IsCupOrMugItem
AutoLoot.IsPassionOfLucian = IsPassionOfLucian
_G.IsPassionOfLucian = IsPassionOfLucian
AutoLoot.IsPaintingItem = IsPaintingItem
_G.IsPaintingItem = IsPaintingItem
AutoLoot.IsPoisonedFoodOrDrink = IsPoisonedFoodOrDrink
_G.IsPoisonedFoodOrDrink = IsPoisonedFoodOrDrink
AutoLoot.IsScrollItem = IsScrollItem
_G.IsScrollItem = IsScrollItem
AutoLoot.IsCraftingMaterial = IsCraftingMaterial
_G.IsCraftingMaterial = IsCraftingMaterial

local function IsForbiddenJunkItem(sId, tmpl)
    local s = tostring(sId or ""):upper()
    local t = tostring(tmpl or ""):upper()
    if s == " and t == " then return false end
    if s:match("^DONOTUSE_") or t:match("^DONOTUSE_") then return true end
    if s:match("^HELPER_") or t:match("^HELPER_") then return true end
    local combined = s .. " " .. t
    if combined:find("KRAKEN_STATIC_TENTACLE", 1, true) then return true end
    if combined:find("UNI_CREATURES_", 1, true) then return true end
    if s:match("FUR_.*BOOKCASE.*BOTTLES") or t:match("FUR_.*BOOKCASE.*BOTTLES") then return true end
    if s:match("BOOK_.*POSTER") or t:match("BOOK_.*POSTER") then return true end
    if s:match("BOOKROW") or t:match("BOOKROW") then return true end
    if s:match("FUR_.*BOOKCASE") or t:match("FUR_.*BOOKCASE") then return true end
    if s:match("FUR_.*CUPBOARD") or t:match("FUR_.*CUPBOARD") then return true end
    if s:match("FUR_.*CABINET") or t:match("FUR_.*CABINET") then return true end
    if s:match("LAB_GLASSWARE") or t:match("LAB_GLASSWARE") then return true end
    return false
end
_G.IsForbiddenJunkItem = IsForbiddenJunkItem
AutoLoot.IsForbiddenJunkItem = IsForbiddenJunkItem