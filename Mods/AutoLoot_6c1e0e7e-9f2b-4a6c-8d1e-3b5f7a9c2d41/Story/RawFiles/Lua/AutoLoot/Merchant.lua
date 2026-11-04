-- AutoLoot/Merchant.lua
-- Persistent junk merchant: Skeleton dressed in civilian rags with a bucket helmet
-- 1 merchant per party, items saved permanently in savegame (kept in hidden void when not summoned),
-- gold scales with party level (1k -> 8k), immortal, cannot fight, cannot join combat,
-- cannot be pickpocketed, neutral/friendly circle, dismisses cleanly on dialog or trade exit.

local MERCHANT_TEMPLATE_FULL = "AutoLoot_Skeleton_Merchant_b0a71d9c-43e8-4f52-9c16-7a2d5e8f301b"
local MERCHANT_TEMPLATE_RAW  = "b0a71d9c-43e8-4f52-9c16-7a2d5e8f301b"
local LEGACY_MERCHANT_TEMPLATE = "5ab5d036-4606-4265-962e-c2e4d2d2408b"

local PURGE_HOOD_FULL        = "EQ_Robe_Purge_Helmet_A_cfa72ec3-f93e-4579-baaa-febfa5995c2c"
local PURGE_HOOD_RAW         = "cfa72ec3-f93e-4579-baaa-febfa5995c2c"

local LEATHER_HELMET_FULL    = "EQ_Armor_StarterLeather_A_Helmet_A_bcc6e4a3-d8b5-43ac-848e-fb456e78276b"
local LEATHER_HELMET_RAW     = "bcc6e4a3-d8b5-43ac-848e-fb456e78276b"

local LEATHER_UPPER_FULL     = "EQ_Armor_StarterLeather_UpperBody_A_a667c7d2-a104-4aca-891f-6839f1d0d134"
local LEATHER_UPPER_RAW      = "a667c7d2-a104-4aca-891f-6839f1d0d134"

local LEATHER_LOWER_FULL     = "EQ_Armor_StarterLeather_LowerBody_A_255b3e98-9ed5-4710-924c-84425b11648e"
local LEATHER_LOWER_RAW      = "255b3e98-9ed5-4710-924c-84425b11648e"

local LEATHER_BOOTS_FULL     = "EQ_Armor_StarterLeather_Legs_A_1f64742e-476b-4511-86cd-347655c35ad9"
local LEATHER_BOOTS_RAW      = "1f64742e-476b-4511-86cd-347655c35ad9"

local LEATHER_GLOVES_FULL    = "EQ_Armor_StarterLeather_Arms_A_9d919a7d-f09b-469e-8783-574f77204dc9"
local LEATHER_GLOVES_RAW     = "9d919a7d-f09b-469e-8783-574f77204dc9"

local MERCHANT_TAG = "AUTOLOOT_JUNK_MERCHANT"
local MERCHANT_DIALOG = "AutoLoot_MerchantDialog"
local MERCHANT_NAMES = {
    Chinese = "骷髅商人",
    Chinesetraditional = "骷髏商人",
    English = "Skeleton Merchant",
    French = "Marchand squelette",
    German = "Skelett-Händler",
    Italian = "Mercante scheletro",
    Japanese = "スケルトン商人",
    Korean = "해골 상인",
    Polish = "Szkieletowy kupiec",
    Czech = "Kostlivý obchodník",
    Portuguesebrazil = "Esqueleto mercador",
    Russian = "Скелет-торговец",
    Spanish = "Mercader esqueleto",
    Amlatspanish = "Mercader esqueleto",
    Turkish = "İskelet Tüccar",
    Ukrainian = "Скелет-торговець",
    Indonesian = "Pedagang Kerangka",
    Vietnamese = "Thương nhân Bộ xương",
    Thai = "พ่อค้าโครงกระดูก",
}

local function GetMerchantName()
    local lang = _G.ActiveLanguage or (AutoLoot and AutoLoot.ActiveLanguage) or "English"
    return MERCHANT_NAMES[lang] or MERCHANT_NAMES.English
end

local function Log(msg)
    if AutoLoot and AutoLoot.Log then
        AutoLoot.Log(msg)
    else
        Ext.Utils.Print("[AutoLoot] " .. tostring(msg))
    end
end

local function Short(g)
    if not g then return "?" end
    return string.sub(tostring(g), 1, 8)
end

local function ScheduleCheck(delayMs, cb)
    if AutoLoot and AutoLoot.ScheduleCheck then
        AutoLoot.ScheduleCheck(delayMs, cb)
    elseif _G.ScheduleCheck then
        _G.ScheduleCheck(delayMs, cb)
    else
        cb()
    end
end


local function ExtractRawGuid(guid)
    if not guid then return nil end
    local s = tostring(guid):lower()
    return s:match("[a-f0-9]%x%x%x%x%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%x%x%x%x%x%x%x%x")
end

local function SafeTeleport(target, x, y, z)
    if not target or target == "" then return end
    local ok, err = pcall(function()
        Osi.TeleportToPosition(target, x, y, z, "", 0, 1)
    end)
    if not ok then
        pcall(function()
            Osi.TeleportToPosition(target, x, y, z, "", 0)
        end)
    end
end

local function SafeGetCharacterEntity(guid)
    if not guid or guid == "" then return nil end
    local fn = AutoLoot.SafeGetCharacterEntity or _G.SafeGetCharacterEntity
    if fn and fn ~= SafeGetCharacterEntity then
        return fn(guid)
    end
    local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
                or (_G.HasActiveLevel and _G.HasActiveLevel())
    if not hasLvl then return nil end
    local raw = ExtractRawGuid(guid) or guid
    local ok, ch = pcall(Ext.Entity.GetCharacter, raw)
    if ok and ch and ch.MyGuid then return ch end
    local ok2, ch2 = pcall(Ext.Entity.GetCharacter, guid)
    if ok2 and ch2 and ch2.MyGuid then return ch2 end
    return nil
end

local function IsValidActiveCharacter(guid)
    if not guid or guid == "" then return false end
    local ch = SafeGetCharacterEntity(guid)
    if not ch then return false end
    local isDead = false
    local raw = ExtractRawGuid(guid) or guid
    pcall(function() isDead = (Osi.CharacterIsDead(raw) == 1) end)
    if isDead then return false end
    return true
end

local function RestoreMistakenGolem()
    local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
                or (_G.HasActiveLevel and _G.HasActiveLevel())
    if not hasLvl then return end

    local golemGuid = "584db8ce-8dcf-4906-bc6f-e51eb057de08"
    local ch = SafeGetCharacterEntity(golemGuid)
    if not ch then return end

    if AutoLoot.JunkMerchantGuid and tostring(AutoLoot.JunkMerchantGuid):find("584db8ce") then
        AutoLoot.JunkMerchantGuid = nil
    end

    local hasModTag = false
    pcall(function()
        if ch.HasTag and ch:HasTag(MERCHANT_TAG) then hasModTag = true end
    end)
    local curName = nil
    pcall(function() curName = ch.CustomDisplayName end)
    local isRenamed = curName and (curName:find("Скупщик") or curName:find("Junk") or curName == "AutoLoot_JunkMerchant_Name")

    if hasModTag or isRenamed then
        Log("RestoreMistakenGolem: restoring Kniles' Flesh Golem 584db8ce to vanilla state...")
        pcall(function()
            Osi.ClearTag(golemGuid, MERCHANT_TAG)
            Osi.ClearTag(golemGuid, "GHOST")
            Osi.ClearTag(golemGuid, "ANIMAL")
            Osi.ClearTag(golemGuid, "ELEMENTAL")
            -- Ensure vanilla block pickpocket tag is preserved
            Osi.SetTag(golemGuid, "BLOCK_PICKPOCKET")

            ch.CustomDisplayName = nil
            Osi.CharacterSetCustomName(golemGuid, "")

            -- Unequip and remove bucket helmet & rags
            local helmet = Osi.CharacterGetEquippedItem(golemGuid, "Helmet")
            if helmet and helmet ~= "" then
                Osi.ItemLockUnEquip(helmet, 0)
                Osi.CharacterUnEquipItem(golemGuid, helmet)
                Osi.ItemRemove(helmet)
            end
            local breast = Osi.CharacterGetEquippedItem(golemGuid, "Breast")
            if breast and breast ~= "" then
                Osi.ItemLockUnEquip(breast, 0)
                Osi.CharacterUnEquipItem(golemGuid, breast)
                Osi.ItemRemove(breast)
            end
            local legs = Osi.CharacterGetEquippedItem(golemGuid, "Leggings")
            if legs and legs ~= "" then
                Osi.ItemLockUnEquip(legs, 0)
                Osi.CharacterUnEquipItem(golemGuid, legs)
                Osi.ItemRemove(legs)
            end

            Osi.SetVisible(golemGuid, 1)
            Osi.CharacterSetCanTrade(golemGuid, 0)
            Osi.CharacterSetImmortal(golemGuid, 0)
            Osi.CharacterSetCanFight(golemGuid, 1)
            Osi.SetCanFight(golemGuid, 1)
            Osi.SetCanJoinCombat(golemGuid, 1)

            -- Teleport back to cage if cage door exists
            local cageDoor = "S_FTJ_Torturer_Cage_Door_01_99b8a45e-32a4-4ab0-a378-93050a1c4fb4"
            local dx, dy, dz = Osi.GetPosition(cageDoor)
            if dx then
                SafeTeleport(golemGuid, dx, dy, dz)
                Log(string.format("RestoreMistakenGolem: teleported flesh golem back to cage at (%.1f, %.1f, %.1f)", dx, dy, dz))
            end
        end)
    end
end

local function IsJunkMerchant(guid)
    if not guid or guid == "" then return false end
    local raw = ExtractRawGuid(guid)
    local s = tostring(guid):lower()

    -- Explicitly blacklist Kniles' Flesh Golem (584db8ce) or any non-skeleton entity
    if s:find("584db8ce") or (raw and raw:find("584db8ce")) then
        return false
    end

    local ch = SafeGetCharacterEntity(guid)
    if not ch then return false end

    local hasMerchantTag = false
    pcall(function()
        hasMerchantTag = ch.HasTag and ch:HasTag(MERCHANT_TAG) or false
    end)
    if hasMerchantTag then
        if raw then AutoLoot.JunkMerchantGuid = raw end
        return true
    end

    -- Accept both the original template and the localized replacement during save migration.
    local tId = nil
    pcall(function()
        if ch.RootTemplate and ch.RootTemplate.Id then
            tId = tostring(ch.RootTemplate.Id):lower()
        elseif ch.Template and ch.Template.Id then
            tId = tostring(ch.Template.Id):lower()
        end
    end)

    if tId and (tId:find(LEGACY_MERCHANT_TEMPLATE) or tId:find(MERCHANT_TEMPLATE_RAW)) then
        if raw then AutoLoot.JunkMerchantGuid = raw end
        return true
    end

    return false
end

local function FindMerchantGuid()
    if AutoLoot.JunkMerchantGuid and AutoLoot.JunkMerchantGuid ~= "" then
        if IsJunkMerchant(AutoLoot.JunkMerchantGuid) and IsValidActiveCharacter(AutoLoot.JunkMerchantGuid) then
            return AutoLoot.JunkMerchantGuid
        end
        AutoLoot.JunkMerchantGuid = nil
    end

    local okG, allChars = pcall(Ext.Entity.GetAllCharacterGuids)
    if okG and allChars then
        for _, cg in pairs(allChars) do
            if IsJunkMerchant(cg) and IsValidActiveCharacter(cg) then
                local raw = ExtractRawGuid(cg) or cg
                AutoLoot.JunkMerchantGuid = raw
                return raw
            end
        end
    end
    return nil
end

local function GetTargetMerchantGold()
    local maxLevel = 1
    pcall(function()
        local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
                     or (_G.GetCachedPlayers and _G.GetCachedPlayers())
                     or {}
        for _, pg in ipairs(players) do
            local lvl = Osi.CharacterGetLevel(pg)
            if lvl and lvl > maxLevel then maxLevel = lvl end
        end
    end)

    if maxLevel <= 4 then
        return 1000
    elseif maxLevel <= 8 then
        return 2000
    elseif maxLevel <= 12 then
        return 4000
    elseif maxLevel <= 15 then
        return 6000
    else
        return 8000
    end
end

local function RestockMerchantGold(merchantGuid, force)
    if not merchantGuid or merchantGuid == "" then return end
    local targetGold = GetTargetMerchantGold()
    local curGold = 0
    pcall(function() curGold = Osi.CharacterGetGold(merchantGuid) or 0 end)

    local now = Ext.Utils.MonotonicTime()
    local lastRestock = AutoLoot.LastMerchantRestockTime or 0
    local oneHourMs = 3600 * 1000
    local hourlyDue = (lastRestock == 0) or ((now - lastRestock) >= oneHourMs)

    if force or AutoLoot.MerchantNeedsRestock or hourlyDue or curGold < targetGold then
        local toAdd = 0
        if curGold < targetGold then
            toAdd = targetGold - curGold
        else
            toAdd = targetGold
        end

        if toAdd > 0 then
            pcall(function()
                Osi.CharacterAddGold(merchantGuid, toAdd)
            end)
            local newGold = 0
            pcall(function() newGold = Osi.CharacterGetGold(merchantGuid) or 0 end)
            if newGold < targetGold then
                local needed = targetGold - newGold
                pcall(function()
                    Osi.ItemTemplateAddTo("LOOT_Gold_Big_A_1c3c9c74-34a1-4685-989e-410dc080be6f", merchantGuid, needed, 0)
                end)
                pcall(function() newGold = Osi.CharacterGetGold(merchantGuid) or 0 end)
            end
            Log(string.format("Junk merchant gold restocked: +%d gold (current purse: %d gold, target tier: %d gold)", toAdd, newGold, targetGold))
        end

        AutoLoot.LastMerchantRestockTime = now
        AutoLoot.MerchantNeedsRestock = false
    else
        Log(string.format("Junk merchant gold check: purse has %d gold (target: %d), no restock needed", curGold, targetGold))
    end
end

-- Remove any loose junk or old bucket items from merchant inventory
local function CleanMerchantInventory(m)
    pcall(function()
        local invItems = nil
        if AutoLoot and AutoLoot.GetContainerContents then
            invItems = AutoLoot.GetContainerContents(m, true)
        elseif _G.GetContainerContents then
            invItems = _G.GetContainerContents(m, true)
        end
        if invItems then
            for _, ig in ipairs(invItems) do
                local t = tostring(Osi.GetTemplate(ig) or ""):lower()
                if t:find("0f653d13-3152-46d6-86a1-4b64b37e0668", 1, true) or t:find("fur_bucket", 1, true) then
                    Osi.ItemRemove(ig)
                end
            end
        end
    end)
end

-- Ensure visual equipment: Starter leather hood, jacket, pants, boots, and gloves
local function EnsureMerchantSlot(m, slotName, fullTemplate, rawGuid, fallbackFull, fallbackRaw)
    local cur = nil
    pcall(function() cur = Osi.CharacterGetEquippedItem(m, slotName) end)
    if cur and cur ~= "" then
        local curTmpl = tostring(Osi.GetTemplate(cur) or ""):lower()
        if curTmpl:find(rawGuid:lower(), 1, true) or (fallbackRaw and curTmpl:find(fallbackRaw:lower(), 1, true)) then
            pcall(function()
                Osi.ItemLockUnEquip(cur, 1)
                Osi.ItemSetCanBePickedUp(cur, 0)
                Osi.ItemSetCanBeMoved(cur, 0)
                Osi.ItemSetStoryItem(cur, 1)
            end)
            return cur
        else
            -- Unequip and remove old mismatched item (e.g. civilian rags or old bucket)
            pcall(function()
                Osi.ItemLockUnEquip(cur, 0)
                Osi.CharacterUnEquipItem(m, cur)
                Osi.ItemRemove(cur)
            end)
        end
    end

    local function tryEquip(fTmpl, rGuid)
        if not fTmpl or not rGuid then return nil end
        local itm = nil
        pcall(function() itm = Osi.GetItemForItemTemplateInInventory(m, fTmpl) end)
        if not itm or itm == "" then
            pcall(function() itm = Osi.GetItemForItemTemplateInInventory(m, rGuid) end)
        end
        if not itm or itm == "" then
            pcall(function() Osi.ItemTemplateAddTo(fTmpl, m, 1, 0) end)
            pcall(function() itm = Osi.GetItemForItemTemplateInInventory(m, fTmpl) end)
            if not itm or itm == "" then
                pcall(function() Osi.ItemTemplateAddTo(rGuid, m, 1, 0) end)
                pcall(function() itm = Osi.GetItemForItemTemplateInInventory(m, rGuid) end)
            end
        end
        if not itm or itm == "" then
            local invItems = nil
            if AutoLoot and AutoLoot.GetContainerContents then
                invItems = AutoLoot.GetContainerContents(m, true)
            elseif _G.GetContainerContents then
                invItems = _G.GetContainerContents(m, true)
            end
            if invItems then
                for _, ig in ipairs(invItems) do
                    local t = tostring(Osi.GetTemplate(ig) or ""):lower()
                    if t:find(rGuid:lower(), 1, true) then
                        itm = ig
                        break
                    end
                end
            end
        end

        if itm and itm ~= "" then
            pcall(function()
                Osi.CharacterEquipItem(m, itm)
                Osi.ItemLockUnEquip(itm, 1)
                Osi.ItemSetCanBePickedUp(itm, 0)
                Osi.ItemSetCanBeMoved(itm, 0)
                Osi.ItemSetStoryItem(itm, 1)
            end)
            local ch = SafeGetCharacterEntity(m)
            if ch and ch.PlayerData then
                pcall(function() ch.PlayerData.HelmetOptionState = true end)
            end
            Log(string.format("Merchant %s equipped %s in slot %s (item %s)", Short(m), fTmpl, slotName, Short(itm)))
            return itm
        end
        return nil
    end

    local res = tryEquip(fullTemplate, rawGuid)
    if not res and fallbackFull and fallbackRaw then
        res = tryEquip(fallbackFull, fallbackRaw)
    end
    return res
end

local function EnsureMerchantEquipped(m)
    if not m or m == "" then return end
    CleanMerchantInventory(m)
    pcall(function()
        EnsureMerchantSlot(m, "Breast", LEATHER_UPPER_FULL, LEATHER_UPPER_RAW)
        EnsureMerchantSlot(m, "Leggings", LEATHER_LOWER_FULL, LEATHER_LOWER_RAW)
        EnsureMerchantSlot(m, "Boots", LEATHER_BOOTS_FULL, LEATHER_BOOTS_RAW)
        EnsureMerchantSlot(m, "Gloves", LEATHER_GLOVES_FULL, LEATHER_GLOVES_RAW)
    end)
end

-- Configure status: Immortal, Neutral NPC, Cannot Fight, Max relation, Level 30, Cannot be pickpocketed
local function ConfigureMerchantStatus(m)
    if not m or m == "" then return end
    local raw = ExtractRawGuid(m) or m
    local targets = { m }
    if raw then
        table.insert(targets, raw)
        table.insert(targets, "CHARACTERGUID_" .. raw)
    end
    for _, target in ipairs(targets) do
        pcall(function() Osi.SetTag(target, "BLOCK_PICKPOCKET") end)
        pcall(function() Osi.SetTag(target, MERCHANT_TAG) end)
    end
    pcall(function() Osi.DB_CannotPickpocketTags("BLOCK_PICKPOCKET") end)
    pcall(function() Osi.SetInvulnerable_UseProcSetInvulnerable(m, 1) end)

    pcall(function()
        Osi.CharacterSetImmortal(m, 1)
        Osi.CharacterSetCanFight(m, 0)
        Osi.SetCanFight(m, 0)
        Osi.SetCanJoinCombat(m, 0)
        Osi.CharacterSetCanTrade(m, 1)
        Osi.SetFaction(m, "Neutral NPC")
        Osi.CharacterSetRelationIndivFactionToFaction(m, "Player", 100)
        Osi.CharacterSetRelationIndivFactionToFaction(m, "Hero", 100)
        Osi.CharacterSetHitpointsPercentage(m, 100.0)
        Osi.CharacterLevelUpTo(m, 30)

        -- Pickpocket blocking tags on all GUID representations
        for _, t in ipairs(targets) do
            Osi.SetTag(t, "GHOST")
            Osi.SetTag(t, "ANIMAL")
            Osi.SetTag(t, "ELEMENTAL")
            Osi.CharacterSetCustomName(t, GetMerchantName())
        end

        pcall(function() Osi.DB_CannotPickpocketTags("BLOCK_PICKPOCKET") end)
        pcall(function() Osi.DB_CannotPickpocketTags("GHOST") end)
        pcall(function() Osi.DB_CannotPickpocketTags("ANIMAL") end)
        pcall(function() Osi.DB_CannotPickpocketTags(MERCHANT_TAG) end)

        local ch = SafeGetCharacterEntity(m)
        if ch then
            pcall(function() ch.CustomDisplayName = GetMerchantName() end)
            if ch.PlayerData then
                pcall(function() ch.PlayerData.HelmetOptionState = true end)
            end
        end

        local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
                     or (_G.GetCachedPlayers and _G.GetCachedPlayers())
                     or {}
        for _, p in ipairs(players) do
            pcall(function()
                Osi.CharacterSetRelationIndivFactionToIndivFaction(m, p, 100)
                local curAtt = Osi.CharacterGetAttitudeTowardsPlayer(m, p) or 0
                if curAtt < 100 then
                    Osi.CharacterAddAttitudeTowardsPlayer(m, p, 100 - curAtt)
                end
                -- Register in DB_Pickpocketed so Osiris/crime logic flags merchant as already pickpocketed
                for _, t in ipairs(targets) do
                    Osi.DB_Pickpocketed(p, t, "NULL_00000000-0000-0000-0000-000000000000")
                end
            end)
            -- Also add to PlayerData.PreviousPickpocketTargets if supported
            pcall(function()
                local pch = SafeGetCharacterEntity(p)
                if pch and pch.PlayerData and pch.PlayerData.PreviousPickpocketTargets then
                    local pTargets = pch.PlayerData.PreviousPickpocketTargets
                    local exists = false
                    for _, t in ipairs(pTargets) do
                        if t == raw or t == m then exists = true; break end
                    end
                    if not exists then table.insert(pTargets, raw or m) end
                end
            end)
        end
    end)
end

local function EnsureMerchantExists(playerGuid)
    local curM = FindMerchantGuid()
    if curM and curM ~= "" and IsValidActiveCharacter(curM) then
        local currentTemplate = ""
        pcall(function() currentTemplate = tostring(Osi.GetTemplate(curM) or ""):lower() end)
        if currentTemplate:find(LEGACY_MERCHANT_TEMPLATE, 1, true)
            or currentTemplate:find("humans_hero_male_undead", 1, true) then
            local ok, err = pcall(function()
                Osi.CharacterTransform(curM, MERCHANT_TEMPLATE_FULL, 0, 0, 0, 0, 0, 1, 0)
            end)
            if ok then
                Log("Migrated existing merchant to localized skeleton template")
            else
                Log("Failed to migrate existing merchant template: " .. tostring(err))
            end
        end
        pcall(function()
            Osi.DB_AutoLoot_JunkMerchant(curM)
            Osi.DB_Dialogs(curM, MERCHANT_DIALOG)
            Osi.SetTag(curM, MERCHANT_TAG)
        end)
        EnsureMerchantEquipped(curM)
        ConfigureMerchantStatus(curM)
        return curM
    end

    AutoLoot.JunkMerchantGuid = nil

    local px, py, pz
    pcall(function() px, py, pz = Osi.GetPosition(playerGuid) end)
    if not px then
        Log("EnsureMerchantExists: could not get position for player " .. Short(playerGuid))
        return nil
    end

    Log(string.format("EnsureMerchantExists: spawning fresh merchant near player %s at (%.1f, %.1f, %.1f)...", Short(playerGuid), px, py, pz))

    local newMerchant = nil
    pcall(function()
        newMerchant = Osi.CharacterCreateAtPosition(px, py, pz, MERCHANT_TEMPLATE_FULL, 0)
    end)
    if not newMerchant or newMerchant == "" then
        pcall(function()
            newMerchant = Osi.CharacterCreateAtPosition(px, py, pz, MERCHANT_TEMPLATE_RAW, 0)
        end)
    end

    if not newMerchant or newMerchant == "" then
        Log("EnsureMerchantExists: CharacterCreateAtPosition FAILED to create character!")
        return nil
    end

    Log("EnsureMerchantExists: successfully spawned merchant " .. tostring(newMerchant))
    AutoLoot.JunkMerchantGuid = newMerchant

    pcall(function()
        Osi.DB_AutoLoot_JunkMerchant(newMerchant)
        Osi.DB_Dialogs(newMerchant, MERCHANT_DIALOG)
        Osi.SetTag(newMerchant, MERCHANT_TAG)
        Osi.SetTag(newMerchant, "BLOCK_PICKPOCKET")

        local mName = GetMerchantName()
        Osi.CharacterSetCustomName(newMerchant, mName)
        local ch = SafeGetCharacterEntity(newMerchant)
        if ch then
            pcall(function() ch.CustomDisplayName = mName end)
        end

        EnsureMerchantEquipped(newMerchant)
        ConfigureMerchantStatus(newMerchant)

        local initGold = GetTargetMerchantGold()
        Osi.CharacterAddGold(newMerchant, initGold)
        AutoLoot.LastMerchantRestockTime = Ext.Utils.MonotonicTime()
        Log(string.format("Junk merchant created: %s (%s) with %d gold", Short(newMerchant), mName, initGold))
    end)

    return newMerchant
end

local function SummonJunkMerchant(playerGuid)
    if not playerGuid or playerGuid == "" then
        local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
                     or (_G.GetCachedPlayers and _G.GetCachedPlayers())
                     or {}
        playerGuid = players[1]
    end
    if not playerGuid or playerGuid == "" then
        Log("SummonJunkMerchant: no player found to summon merchant next to!")
        return
    end

    Log("SummonJunkMerchant: requested for player " .. Short(playerGuid))

    local m = EnsureMerchantExists(playerGuid)
    if not m then
        Log("SummonJunkMerchant: failed to find or create junk merchant!")
        return
    end

    local px, py, pz
    pcall(function() px, py, pz = Osi.GetPosition(playerGuid) end)
    if not px then return end

    -- Safe placement next to player
    pcall(function()
        Osi.TeleportTo(m, playerGuid, "", 0, 1)
    end)
    local spawnX = px + 1.2
    local spawnY = py
    local spawnZ = pz + 1.2
    SafeTeleport(m, spawnX, spawnY, spawnZ)

    pcall(function()
        Osi.SetVisible(m, 1)
        Osi.CharacterSetCanTrade(m, 1)
        Osi.CharacterLookAt(m, playerGuid, 1)
        Osi.CharacterLookAt(playerGuid, m, 1)
        Osi.PlayEffect(m, "RS3_FX_Skills_Voodoo_Smoke_Root_Cast_01", "")
        Osi.PlaySound(m, "UI_Game_Cast_Success")
    end)

    AutoLoot.MerchantIsSummoned = true
    EnsureMerchantEquipped(m)
    ConfigureMerchantStatus(m)
    RestockMerchantGold(m, false)
    Log(string.format("Junk merchant %s summoned next to %s at (%.1f, %.1f, %.1f)", Short(m), Short(playerGuid), spawnX, spawnY, spawnZ))

    pcall(function()
        if Ext.Net and Ext.Net.BroadcastMessage then
            Ext.Net.BroadcastMessage("AutoLoot_SyncMerchant", tostring(m))
        end
    end)

    ScheduleCheck(350, function()
        pcall(function()
            EnsureMerchantEquipped(m)
            ConfigureMerchantStatus(m)
            Osi.CharacterSetCanTrade(m, 1)
            Osi.Proc_StartDialog(0, MERCHANT_DIALOG, m, playerGuid)
            Log(string.format("Proc_StartDialog(%s, %s, %s) executed", MERCHANT_DIALOG, Short(m), Short(playerGuid)))
        end)
    end)
end

local function DismissJunkMerchant()
    AutoLoot.MerchantIsSummoned = false
    AutoLoot.MerchantOpeningTrade = false
    AutoLoot.MerchantInTrade = false

    local m = FindMerchantGuid()
    if not m or m == "" then return end

    pcall(function()
        Osi.PlayEffect(m, "RS3_FX_Skills_Voodoo_Smoke_Root_Cast_01", "")
        Osi.PlaySound(m, "UI_Game_Inventory_Close")
        Osi.SetVisible(m, 0)
        Osi.CharacterSetCanTrade(m, 0)
        Osi.CharacterSetCanFight(m, 0)
    end)
    -- Delay teleporting into the abyss so the dialog exit camera has fully blended back to the player
    ScheduleCheck(1500, function()
        SafeTeleport(m, 0.0, 0.0, -500.0)
    end)
    Log(string.format("Junk merchant %s dismissed into shadow (safe hidden position)", Short(m)))
end

-- Hook DialogStartRequested: if player clicks on merchant directly
Ext.Osiris.RegisterListener("DialogStartRequested", 2, "before", function(target, player)
    if IsJunkMerchant(target) then
        pcall(function()
            RestockMerchantGold(target, false)
            EnsureMerchantEquipped(target)
            ConfigureMerchantStatus(target)
            AutoLoot.MerchantIsSummoned = true
            Osi.CharacterSetCanTrade(target, 1)
            Osi.Proc_StartDialog(0, MERCHANT_DIALOG, target, player)
        end)
    end
end)

local lastTradeEndTime = 0
Ext.Osiris.RegisterListener("TradeEnds", 2, "after", function(arg1, arg2)
    local isM = false
    if IsJunkMerchant(arg1) or IsJunkMerchant(arg2) then
        isM = true
    end
    if isM then
        local now = Ext.Utils.MonotonicTime()
        if (now - lastTradeEndTime) > 1000 then
            lastTradeEndTime = now
            Log("Junk merchant trade window closed; returning to dialogue")
        end
        AutoLoot.MerchantOpeningTrade = false
        AutoLoot.MerchantInTrade = false
    end
end)

local CANNOT_PICKPOCKET_TEXTS = {
    English = "Cannot pickpocket!",
    Russian = "Нельзя обокрасть!",
    German = "Taschendiebstahl nicht möglich!",
    French = "Vol à la tire impossible !",
    Spanish = "¡No se puede robar!",
    Amlatspanish = "¡No se puede robar!",
    Italian = "Impossibile borseggiare!",
    Polish = "Nie można okraść!",
    Chinese = "无法扒窃！",
    Chinesetraditional = "無法扒竊！",
    Japanese = "スリはできません！",
    Korean = "소매치기할 수 없습니다!",
    Turkish = "Yankesicilik yapılamaz!",
    Ukrainian = "Не можна обікрасти!",
    Indonesian = "Tidak bisa mencopet!",
    Vietnamese = "Không thể móc túi!",
    Thai = "ขโมยไม่ได้!",
}

local function GetCannotPickpocketText()
    local lang = _G.ActiveLanguage or (AutoLoot and AutoLoot.ActiveLanguage) or "English"
    return CANNOT_PICKPOCKET_TEXTS[lang] or "Cannot pickpocket!"
end

-- Completely block pickpocketing on the junk merchant
local function BlockPickpocketAttempt(player, target, context)
    pcall(function()
        Osi.DB_PickpocketingBlocked(1)
        Osi.StartPickpocket(player, target, 0)
        Osi.Proc_StartDialog(1, "GEB_AD_CannotPickpocket", player)
        Osi.CharacterStatusText(target, GetCannotPickpocketText())
        Osi.PlaySound(target, "UI_Game_Inventory_Error")
    end)
    Log(string.format("Pickpocket BLOCKED (%s) on junk merchant %s from player %s", tostring(context), Short(target), Short(player)))
end

Ext.Osiris.RegisterListener("RequestPickpocket", 2, "before", function(player, target)
    if IsJunkMerchant(target) then
        BlockPickpocketAttempt(player, target, "RequestPickpocket before")
    end
end)

Ext.Osiris.RegisterListener("RequestPickpocket", 2, "after", function(player, target)
    if IsJunkMerchant(target) then
        pcall(function()
            Osi.DB_PickpocketingBlocked(1)
            Osi.StartPickpocket(player, target, 0)
        end)
        Log(string.format("Pickpocket BLOCKED (RequestPickpocket after) on junk merchant %s from player %s", Short(target), Short(player)))
    end
end)

Ext.Osiris.RegisterListener("CharacterPickpocketSuccess", 4, "before", function(thief, victim, item, amount)
    if IsJunkMerchant(victim) then
        pcall(function()
            Osi.ItemToInventory(item, victim, amount, 0, 0)
            Osi.CharacterStatusText(victim, GetCannotPickpocketText())
            Osi.PlaySound(victim, "UI_Game_Inventory_Error")
        end)
        Log(string.format("CharacterPickpocketSuccess: reverted item %s to junk merchant from %s", Short(item), Short(thief)))
    end
end)

-- Combat and damage immunity: prevent damage and restore HP if the engine still reports a hit.
Ext.Osiris.RegisterListener("CharacterReceivedDamage", 3, "after", function(target, damage, source)
    if IsJunkMerchant(target) then
        pcall(function()
            Osi.CharacterSetHitpointsPercentage(target, 100.0)
            Osi.LeaveCombat(target)
        end)
    end
end)

Ext.Osiris.RegisterListener("ObjectEnteredCombat", 2, "after", function(target, combatId)
    if IsJunkMerchant(target) then
        pcall(function()
            Osi.LeaveCombat(target)
        end)
    end
end)

-- Restock gold on party level-up
Ext.Osiris.RegisterListener("CharacterLeveledUp", 1, "after", function(char)
    local isP = false
    if IsPlayerOrPartyMember then
        isP = IsPlayerOrPartyMember(char)
    elseif AutoLoot and AutoLoot.IsPlayerOrPartyMember then
        isP = AutoLoot.IsPlayerOrPartyMember(char)
    end
    if isP then
        AutoLoot.MerchantNeedsRestock = true
        local m = FindMerchantGuid()
        if m and m ~= "" then
            RestockMerchantGold(m, true)
        end
    end
end)

-- Distance Watchdog: if player walks away (> 10m), merchant quietly dismisses
local LastWatchdogTime = 0
Ext.Events.Tick:Subscribe(function()
    if not AutoLoot.MerchantIsSummoned then return end
    local m = FindMerchantGuid()
    if not m or m == "" then return end

    local now = Ext.Utils.MonotonicTime()
    if (now - LastWatchdogTime) < 2000 then return end
    LastWatchdogTime = now

    local mx, my, mz
    pcall(function() mx, my, mz = Osi.GetPosition(m) end)
    if not mx then return end

    local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
                 or (_G.GetCachedPlayers and _G.GetCachedPlayers())
                 or {}
    local minDist = 999999
    for _, p in ipairs(players) do
        local px, py, pz
        pcall(function() px, py, pz = Osi.GetPosition(p) end)
        if px then
            local dx = mx - px
            local dy = my - py
            local dz = mz - pz
            local dist = math.sqrt(dx*dx + dy*dy + dz*dz)
            if dist < minDist then minDist = dist end
        end
    end

    if minDist > 10.0 then
        Log(string.format("Junk merchant auto-dismissed: player moved away (dist: %.1fm > 10m)", minDist))
        DismissJunkMerchant()
    end
end)

-- Cleanup leftover merchant from previous sessions: tuck him into the void safely after world is ready
local function CleanupOrphanedMerchant()
    local isReady = (_G.WorldReady == true or (AutoLoot and AutoLoot.WorldReady == true))
    local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
                or (_G.HasActiveLevel and _G.HasActiveLevel())
    if not isReady or not hasLvl then return end
    if Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable() then return end

    RestoreMistakenGolem()

    local okG, allChars = pcall(Ext.Entity.GetAllCharacters)
    if okG and allChars then
        for _, ch in pairs(allChars) do
            local cg = ch and (ch.MyGuid or ch.Guid)
            if cg and IsJunkMerchant(cg) then
                AutoLoot.JunkMerchantGuid = cg
                AutoLoot.MerchantIsSummoned = false
                pcall(function()
                    Osi.SetVisible(cg, 0)
                    Osi.CharacterSetCanTrade(cg, 0)
                    Osi.CharacterSetCanFight(cg, 0)
                end)
                SafeTeleport(cg, 0.0, 0.0, -500.0)
                EnsureMerchantEquipped(cg)
                ConfigureMerchantStatus(cg)
                Log("CleanupOrphanedMerchant: tucked leftover merchant into void: " .. Short(cg))
                break
            end
        end
    end
end

Ext.Osiris.RegisterListener("SavegameLoaded", 4, "after", function()
    ScheduleCheck(4000, CleanupOrphanedMerchant)
end)
Ext.Osiris.RegisterListener("RegionStarted", 1, "after", function()
    ScheduleCheck(4000, CleanupOrphanedMerchant)
end)
Ext.Osiris.RegisterListener("GameStarted", 2, "after", function()
    ScheduleCheck(4000, CleanupOrphanedMerchant)
end)

-- Export functions
AutoLoot.IsJunkMerchant = IsJunkMerchant
AutoLoot.SummonJunkMerchant = SummonJunkMerchant
AutoLoot.DismissJunkMerchant = DismissJunkMerchant
AutoLoot.RestockMerchantGold = RestockMerchantGold
AutoLoot.EnsureMerchantExists = EnsureMerchantExists
AutoLoot.EnsureMerchantEquipped = EnsureMerchantEquipped
AutoLoot.ConfigureMerchantStatus = ConfigureMerchantStatus
AutoLoot.CleanupOrphanedMerchant = CleanupOrphanedMerchant

_G.IsJunkMerchant = IsJunkMerchant
_G.SummonJunkMerchant = SummonJunkMerchant
_G.DismissJunkMerchant = DismissJunkMerchant
