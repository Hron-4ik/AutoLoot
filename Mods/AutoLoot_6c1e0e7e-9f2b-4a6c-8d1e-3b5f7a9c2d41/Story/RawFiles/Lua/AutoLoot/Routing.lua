-- AutoLoot/Routing.lua
-- Explicit pickup routing rules. All game/party dependencies are injected via
-- a context table so this file has no direct Osi/Ext calls and can be tested.

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot

local Routing = {}
AutoLoot.Routing = Routing
if Ext and Ext.Utils and Ext.Utils.Print then
    Ext.Utils.Print("[AutoLoot] Routing module loaded")
end

local function Has(fn, ...)
    if not fn then return false end
    local ok, res = pcall(fn, ...)
    -- Osiris predicates return 1/0, while the pure Lua filters return true/false.
    -- Accept both forms; 0 must stay false.
    return ok and (res == true or tonumber(res) == 1)
end

local function Valid(g)
    return g and g ~= "" and tostring(g):lower() ~= "s_player"
end

function Routing.Resolve(ctx, itemGuid, pickerGuid, cat, sIdLower, tmplLower, cfg)
    if not ctx or not Valid(pickerGuid) then return pickerGuid end

    sIdLower = tostring(sIdLower or ""):lower()
    tmplLower = tostring(tmplLower or ""):lower()

    if not cfg or cfg.SMART_PARTY_DISTRIBUTION == false then
        return pickerGuid
    end

    local function log(fmt, ...)
        if ctx.Log and ctx.CharLabel then
            ctx.Log(string.format(fmt, ...), true)
        end
    end

    local function short(g)
        return ctx.Short and ctx.Short(g) or tostring(g)
    end

    local function label(g)
        return ctx.CharLabel and ctx.CharLabel(g) or tostring(g)
    end

    -- Record why the item went to this recipient. FindBestPartyMemberForItemEx
    -- stores it for `!autoloot_explain`; mocks may omit the callback.
    local function done(target, reason)
        if ctx.SetRouteReason then
            pcall(ctx.SetRouteReason, reason)
        end
        return target
    end

    -- 0. Companion-specific unique gear (e.g. Beast's bicorne) -> its owner.
    local owner = ctx.GetUniqueOwnerRecipient
        and ctx.GetUniqueOwnerRecipient(itemGuid, pickerGuid, sIdLower, tmplLower)
    if Valid(owner) then
        log("[AutoLoot][ROUTE-EXPLICIT] Unique owner %s -> %s (picker: %s)",
            short(itemGuid), label(owner), label(pickerGuid))
        return done(owner, "unique owner gear")
    end

    -- 1. Arrows & arrow crafting components -> archer.
    local isArrow = (cat == "arrows")
        or Has(ctx.IsArrowCraftingComponent, itemGuid, sIdLower, tmplLower)
    if isArrow then
        local archer = ctx.GetBestArcher and ctx.GetBestArcher(pickerGuid)
        local target = Valid(archer) and archer or pickerGuid
        log("[AutoLoot][ROUTE-EXPLICIT] Arrow %s -> %s (picker: %s)",
            short(itemGuid), label(target), label(pickerGuid))
        return done(target, "arrow or arrow component -> archer")
    end

    -- 1b. Crafting ingredients/materials -> picker. This runs before
    -- scroll/food/book routing because CON_* herbs, eggs and potatoes look like
    -- food, paper sheets look like books, and wagon wheels look like quest
    -- items. Archer components were already resolved above; prepared meals are
    -- excluded inside the predicate.
    if ctx.IsCraftingIngredient
       and Has(ctx.IsCraftingIngredient, itemGuid, sIdLower, tmplLower) then
        log("[AutoLoot][ROUTE-EXPLICIT] Ingredient %s -> picker %s",
            short(itemGuid), label(pickerGuid))
        return done(pickerGuid, "crafting ingredient -> picker")
    end

    -- 2. Scrolls -> highest Intelligence, magic schools as tie-breaker.
    local isScroll = (cat == "scrolls")
        or Has(ctx.IsScrollItem, itemGuid, sIdLower, tmplLower)
        or sIdLower:find("scroll", 1, true) or tmplLower:find("scroll", 1, true)
        or sIdLower:find("scrl", 1, true) or tmplLower:find("scrl", 1, true)
    if isScroll then
        local mage = ctx.GetBestScrollRecipient and ctx.GetBestScrollRecipient(pickerGuid)
        local target = Valid(mage) and mage or pickerGuid
        log("[AutoLoot][ROUTE-EXPLICIT] Scroll %s -> %s (picker: %s)",
            short(itemGuid), label(target), label(pickerGuid))
        return done(target, "scroll -> Intelligence/magic school")
    end

    -- 3. Alcohol -> highest Luck; poisoned alcohol -> undead.
    if Has(ctx.IsAlcoholItem, itemGuid, sIdLower, tmplLower) then
        local isPoisoned = Has(ctx.IsPoisonedFoodOrDrink, itemGuid, sIdLower, tmplLower)
        if isPoisoned then
            return done((ctx.GetUndeadPartyMember and ctx.GetUndeadPartyMember(pickerGuid)) or pickerGuid,
                "poisoned alcohol -> undead")
        end
        local lucky = ctx.GetBestLuckyMember and ctx.GetBestLuckyMember(pickerGuid)
        if Valid(lucky) and not (ctx.IsCharacterUndead and ctx.IsCharacterUndead(lucky)) then
            log("[AutoLoot][ROUTE-EXPLICIT] Alcohol %s -> %s (picker: %s)",
                short(itemGuid), label(lucky), label(pickerGuid))
            return done(lucky, "alcohol -> highest Luck")
        end
        return done((ctx.GetLivingPartyMember and ctx.GetLivingPartyMember(pickerGuid)) or pickerGuid,
            "alcohol -> living fallback")
    end

    -- 3b. Food with an attribute bonus -> the living member with the highest
    -- corresponding attribute. Raw fish/meat are categorized as materials but
    -- still have food bonuses in the game stats.
    local isFood = (cat == "food") or Has(ctx.IsFoodOrDrink, itemGuid, sIdLower, tmplLower)
    if isFood then
        if Has(ctx.IsPoisonedFoodOrDrink, itemGuid, sIdLower, tmplLower) then
            return done((ctx.GetUndeadPartyMember and ctx.GetUndeadPartyMember(pickerGuid)) or pickerGuid,
                "poisoned food -> undead")
        end
        local foodAttr = ctx.GetFoodTargetAttribute
            and ctx.GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
        if foodAttr and foodAttr ~= "Lucky" and foodAttr ~= "Tank" then
            local target = ctx.GetHighestLivingAttributeMember
                and ctx.GetHighestLivingAttributeMember(pickerGuid, foodAttr)
            if Valid(target) then
                log("[AutoLoot][ROUTE-EXPLICIT] Food %s (%s) -> %s (picker: %s)",
                    short(itemGuid), tostring(foodAttr), label(target), label(pickerGuid))
                return done(target, "food bonus -> highest " .. tostring(foodAttr))
            end
        end
        -- Plain food without a stat bonus (raw pumpkin) must still never stay
        -- on an undead picker. Use the existing living-member fallback instead
        -- of letting the item fall through to the picker/materials branch.
        if Has(ctx.IsCharacterUndead, pickerGuid) and ctx.GetLivingPartyMember then
            local living = ctx.GetLivingPartyMember(pickerGuid)
            if Valid(living) then
                log("[AutoLoot][ROUTE-EXPLICIT] Food %s -> living %s (picker: %s)",
                    short(itemGuid), label(living), label(pickerGuid))
                return done(living, "plain food -> living member")
            end
        end
    end

    -- 4a. Skillbooks -> the specialist for their school. This must run before
    -- the generic book/note rule, otherwise every skillbook goes to the trader.
    if ctx.IsSkillbook and Has(ctx.IsSkillbook, itemGuid, sIdLower, tmplLower) then
        local recipient = ctx.GetSkillbookRecipient
            and ctx.GetSkillbookRecipient(itemGuid, sIdLower, tmplLower, pickerGuid)
        local target = Valid(recipient) and recipient or pickerGuid
        log("[AutoLoot][ROUTE-EXPLICIT] Skillbook %s -> %s (picker: %s)",
            short(itemGuid), label(target), label(pickerGuid))
        return done(target, "skillbook -> school specialist")
    end

    -- 4b. Books/notes and keys go to the party trader (highest Barter).
    if ctx.IsReadableBookOrNote and ctx.IsReadableBookOrNote(itemGuid, cat, sIdLower, tmplLower) then
        local trader = ctx.GetBestTreasurer and ctx.GetBestTreasurer(pickerGuid)
        if Valid(trader) then
            log("[AutoLoot][ROUTE-EXPLICIT] Book %s -> trader %s (picker: %s)",
                short(itemGuid), label(trader), label(pickerGuid))
            return done(trader, "book or note -> treasurer")
        end
    end
    -- Lockpicks go to the thief, unless the best thief is undead.
    if ctx.IsLockpickItem and ctx.IsLockpickItem(itemGuid, cat, sIdLower, tmplLower) then
        local thief = ctx.GetBestThief and ctx.GetBestThief(pickerGuid)
        if thief and thief ~= "" and not (ctx.IsCharacterUndead and ctx.IsCharacterUndead(thief)) then
            log("[AutoLoot][ROUTE-EXPLICIT] Lockpick %s -> thief %s (picker: %s)",
                short(itemGuid), label(thief), label(pickerGuid))
            return done(thief, "lockpick -> thief")
        end
        local trader = ctx.GetBestTreasurer and ctx.GetBestTreasurer(pickerGuid)
        if trader and trader ~= "" then
            log("[AutoLoot][ROUTE-EXPLICIT] Lockpick %s -> trader %s (undead/no thief)",
                short(itemGuid), label(trader))
            return done(trader, "lockpick -> treasurer fallback")
        end
    end

    if ctx.IsKeyItem and ctx.IsKeyItem(itemGuid, cat, sIdLower, tmplLower) then
        local trader = ctx.GetBestTreasurer and ctx.GetBestTreasurer(pickerGuid)
        if Valid(trader) then
            log("[AutoLoot][ROUTE-EXPLICIT] Key %s -> trader %s (picker: %s)",
                short(itemGuid), label(trader), label(pickerGuid))
            return done(trader, "key -> treasurer")
        end
    end

    -- 4. Crafting ingredients/materials -> stay with the picker.
    -- Arrow components were already handled above and still go to the archer.
    if cat == "materials" or cat == "ingredients"
       or Has(ctx.IsCraftingMaterial, itemGuid, sIdLower, tmplLower) then
        log("[AutoLoot][ROUTE-EXPLICIT] Ingredient %s -> picker %s",
            short(itemGuid), label(pickerGuid))
        return done(pickerGuid, "crafting ingredient -> picker")
    end

    -- 4b. Belts/rings/amulets -> the member who already specializes in the
    -- stats the item boosts (+2 Warfare/+1 INT -> warrior, +1 Thievery ->
    -- thief). Items with no attribute/ability bonus stay with the picker.
    if ctx.IsAccessoryForRouting and ctx.IsAccessoryForRouting(itemGuid, cat, sIdLower, tmplLower) then
        local target, bonusText = nil, nil
        local smart = not (cfg and cfg.SMART_ACCESSORY_ROUTING == false)
        if smart and ctx.GetBestAccessoryMember then
            local ok, best, text = pcall(ctx.GetBestAccessoryMember, itemGuid, pickerGuid, sIdLower)
            if ok then
                target, bonusText = best, text
            end
        end
        if not Valid(target) then
            log("[AutoLoot][ROUTE-EXPLICIT] Accessory %s%s -> picker %s",
                short(itemGuid), bonusText or "", label(pickerGuid))
            return done(pickerGuid, "accessory with no routed bonus")
        end
        log("[AutoLoot][ROUTE-EXPLICIT] Accessory %s%s -> %s (picker: %s)",
            short(itemGuid), bonusText or "", label(target), label(pickerGuid))
        return done(target, "accessory -> stat specialist")
    end

    -- 4c. Grenades -> the member with the best throwing talents:
    -- Ambidextrous 20, Slingshot 15, Far Out Man 10. Nothing else counts.
    -- With no such talent in the party the picker keeps the grenade.
    if cfg and cfg.SMART_GRENADE_ROUTING ~= false and ctx.IsGrenadeItem
       and Has(ctx.IsGrenadeItem, itemGuid, cat, sIdLower, tmplLower) then
        local target, talentText = nil, ""
        if ctx.GetBestGrenadeMember then
            local ok, best, text = pcall(ctx.GetBestGrenadeMember, pickerGuid)
            if ok then
                target, talentText = best, text or ""
            end
        end
        if not Valid(target) then
            log("[AutoLoot][ROUTE-EXPLICIT] Grenade %s -> picker %s",
                short(itemGuid), label(pickerGuid))
            return done(pickerGuid, "grenade -> no talented thrower")
        end
        log("[AutoLoot][ROUTE-EXPLICIT] Grenade %s [%s] -> %s (picker: %s)",
            short(itemGuid), talentText, label(target), label(pickerGuid))
        return done(target, "grenade -> throwing talents")
    end

    -- 5. Shields -> Constitution, an already equipped shield, Shield ability,
    -- and SingleHanded as a tie-breaker (see PartyScoring.ScoreShield).
    if ctx.IsShieldItem and Has(ctx.IsShieldItem, itemGuid, sIdLower, tmplLower) then
        if cfg and cfg.SMART_SHIELD_ROUTING == false then
            log("[AutoLoot][ROUTE-EXPLICIT] Shield %s -> picker %s (routing disabled)",
                short(itemGuid), label(pickerGuid))
            return done(pickerGuid, "shield routing disabled")
        end
        local target = ctx.GetBestShieldMember and ctx.GetBestShieldMember(pickerGuid)
        target = Valid(target) and target or pickerGuid
        log("[AutoLoot][ROUTE-EXPLICIT] Shield %s -> %s (picker: %s)",
            short(itemGuid), label(target), label(pickerGuid))
        return done(target, "shield -> Constitution + equipped shield + SingleHanded")
    end

    -- 5b. Gear -> the member who actually uses the required attribute:
    -- Strength plate/swords -> warrior, Finesse leather/daggers/bows -> rogue
    -- or ranger, Intelligence cloth/staves/wands -> mage.
    local isStrength = Has(ctx.IsStrengthItem, itemGuid, sIdLower, tmplLower)
    local smartAttr = not (cfg and cfg.SMART_ATTRIBUTE_ROUTING == false)
    local gearAttr = nil
    if smartAttr then
        if ctx.GetGearRequiredAttribute then
            local ok, a = pcall(ctx.GetGearRequiredAttribute, itemGuid, cat, sIdLower, tmplLower)
            if ok then gearAttr = a end
        elseif ctx.GetArmorRequiredAttribute then
            local ok, a = pcall(ctx.GetArmorRequiredAttribute, itemGuid, cat, sIdLower, tmplLower)
            if ok then gearAttr = a end
        end
    end
    if isStrength and not smartAttr then
        return done(pickerGuid, "attribute routing disabled")
    end
    if isStrength and not gearAttr then gearAttr = "Strength" end

    if gearAttr then
        local target = nil
        if gearAttr == "Archer" and ctx.GetBestArcher then
            local ok, best = pcall(ctx.GetBestArcher, pickerGuid)
            if ok then target = best end
        elseif ctx.GetBestAttributeMember and gearAttr ~= "Archer" then
            local ok, best = pcall(ctx.GetBestAttributeMember, pickerGuid, gearAttr)
            if ok then target = best end
        end
        if not Valid(target) and gearAttr == "Strength" and ctx.GetBestStrengthMember then
            target = ctx.GetBestStrengthMember(pickerGuid)
        end
        target = Valid(target) and target or pickerGuid
        log("[AutoLoot][ROUTE-EXPLICIT] Gear %s (%s) -> %s (picker: %s)",
            short(itemGuid), gearAttr, label(target), label(pickerGuid))
        return done(target, "gear -> required " .. tostring(gearAttr))
    end

    -- 6. Everything else: existing category logic.
    local legacy = nil
    if ctx.FindBestPartyMemberForItem then
        legacy = ctx.FindBestPartyMemberForItem(itemGuid, pickerGuid, cat, sIdLower, tmplLower, cfg)
    end
    return done(Valid(legacy) and legacy or pickerGuid, "legacy category router")
end

return Routing
