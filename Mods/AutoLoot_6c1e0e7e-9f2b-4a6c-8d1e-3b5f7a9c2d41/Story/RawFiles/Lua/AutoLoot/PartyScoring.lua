-- AutoLoot/PartyScoring.lua
-- Pure score functions for party-member selection.
-- Kept free of Osi/Ext calls so the formulas can be tested and tuned in one place.

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot

local PartyScoring = {}
AutoLoot.PartyScoring = PartyScoring

PartyScoring.WEIGHTS = {
    mage = {
        intelligence = 5,
        magicSchool = 20,
        wand = 10,
        intelligenceWeapon = 20,
    },
    scroll = {
        intelligence = 100,
        magicSchool = 10,
        wand = 5,
    },
    archer = {
        finesse = 5,
        huntsman = 35,
        ranged = 20,
        bow = 20,
    },
    strength = {
        strength = 10,
        warfare = 30,
        twoHanded = 20,
        singleHanded = 15,
        shieldAbility = 15,
        polymorph = 15,
        strengthWeapon = 20,
        shield = 10,
        nonStrengthRolePenalty = 200,
    },
    -- Shields: Constitution is the primary tank stat, an already equipped
    -- shield proves the role, and SingleHanded is only a tie-breaker.
    shield = {
        constitution = 10,
        shieldAbility = 25,
        singleHanded = 8,
        equippedShield = 120,
        nonShieldRolePenalty = 200,
    },
}

local function SumSchools(schools)
    local total = 0
    for _, v in ipairs(schools or {}) do
        total = total + (tonumber(v) or 0)
    end
    return total
end

function PartyScoring.ScoreMage(intel, schools, wand, weaponCategory)
    local w = PartyScoring.WEIGHTS.mage
    local magic = SumSchools(schools) * w.magicSchool
    local weapon = (weaponCategory == "Intelligence") and w.intelligenceWeapon or 0
    return ((tonumber(intel) or 0) * w.intelligence) + magic + ((tonumber(wand) or 0) * w.wand) + weapon
end

function PartyScoring.ScoreScroll(intel, schools, wand)
    local w = PartyScoring.WEIGHTS.scroll
    return ((tonumber(intel) or 0) * w.intelligence)
        + (SumSchools(schools) * w.magicSchool)
        + ((tonumber(wand) or 0) * w.wand)
end

function PartyScoring.ScoreArcher(fin, huntsman, ranged, weaponCategory)
    local w = PartyScoring.WEIGHTS.archer
    return ((tonumber(fin) or 0) * w.finesse)
        + ((tonumber(huntsman) or 0) * w.huntsman)
        + ((tonumber(ranged) or 0) * w.ranged)
        + ((weaponCategory == "Archer") and w.bow or 0)
end

function PartyScoring.ScoreStrength(str, warfare, twoHanded, singleHanded, shieldAbility, polymorph, weaponCategory, hasShield)
    local w = PartyScoring.WEIGHTS.strength
    local score = ((tonumber(str) or 0) * w.strength)
        + ((tonumber(warfare) or 0) * w.warfare)
        + ((tonumber(twoHanded) or 0) * w.twoHanded)
        + ((tonumber(singleHanded) or 0) * w.singleHanded)
        + ((tonumber(shieldAbility) or 0) * w.shieldAbility)
        + ((tonumber(polymorph) or 0) * w.polymorph)

    if weaponCategory == "Strength" then score = score + w.strengthWeapon end
    if hasShield then score = score + w.shield end

    if weaponCategory == "Archer" or weaponCategory == "Rogue" or weaponCategory == "Intelligence" then
        score = score - w.nonStrengthRolePenalty
    end

    return score
end

-- Shields: Constitution (10), Shield ability (25), SingleHanded (8) and a
-- large bonus for already carrying a shield (120). This intentionally ignores
-- Strength/Warfare so a high-Constitution shield user beats a pure damage
-- warrior. Archer/rogue weapon users get a role penalty.
function PartyScoring.ScoreShield(con, shieldAbility, singleHanded, hasShield, weaponCategory)
    local w = PartyScoring.WEIGHTS.shield
    local score = ((tonumber(con) or 0) * w.constitution)
        + ((tonumber(shieldAbility) or 0) * w.shieldAbility)
        + ((tonumber(singleHanded) or 0) * w.singleHanded)

    if hasShield then score = score + w.equippedShield end

    if weaponCategory == "Archer" or weaponCategory == "Rogue" then
        score = score - w.nonShieldRolePenalty
    end

    return score
end

-- Smart accessory routing (rings/amulets/belts). Every bonus is weighted by
-- its size and by how close the member is to the party maximum for that stat,
-- so a "+2 Warfare, +1 Intelligence" ring goes to the warrior (Warfare is at
-- the party maximum) rather than to the mage whose raw Intelligence is large.
-- `bonuses` is a list of { stat, kind, amount }, `values` maps a stat name to
-- this member's value and `maxima` maps it to the best party value.
function PartyScoring.ScoreAccessory(bonuses, values, maxima)
    local score = 0
    for _, bonus in ipairs(bonuses or {}) do
        local amount = tonumber(bonus.amount) or 0
        local value = tonumber(values and values[bonus.stat]) or 0
        local max = tonumber(maxima and maxima[bonus.stat]) or 0
        if amount > 0 and value > 0 and max > 0 then
            score = score + (amount * (value / max))
        end
    end
    return score
end

-- Grenades are routed only by the talents that make someone a good thrower:
-- Ambidextrous (20), Slingshot (15), Far Out Man (10). Nothing else - no
-- attributes, lore abilities or equipment - may influence this score.
-- `flags` maps the lowercase talent keys to true/false for one character.
PartyScoring.GRENADE_TALENT_POINTS = {
    ambidextrous = 20,
    slingshot = 15,
    faroutman = 10,
}

PartyScoring.GRENADE_TALENT_ORDER = { "ambidextrous", "slingshot", "faroutman" }

function PartyScoring.ScoreGrenade(flags)
    flags = flags or {}
    local score = 0
    local parts = {}
    for _, key in ipairs(PartyScoring.GRENADE_TALENT_ORDER) do
        local points = PartyScoring.GRENADE_TALENT_POINTS[key]
        if flags[key] and points then
            score = score + points
            parts[#parts + 1] = string.format("%s=%d", key, points)
        end
    end
    return score, table.concat(parts, " ")
end

return PartyScoring
