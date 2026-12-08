-- Stats: your level, gear and character sheet, read out of combat (the game hides some of
-- them in combat) and kept so the advice still works right after logging in.

local _, ns = ...

local function best(f, from, to)
    local top
    for school = from, to do
        local v = ns.call(f, school)
        if type(v) == "number" and (not top or v > top) then top = v end
    end
    return top
end

function ns.readStats()
    if ns.call(InCombatLockdown) then return ns.char.stats end
    local s = {}
    s.level = ns.call(UnitLevel, "player")
    local _, class = ns.call(UnitClass, "player")
    s.class = class
    local avg, equipped = ns.call(GetAverageItemLevel)
    s.ilvl = equipped or avg
    if s.ilvl then s.ilvl = math.floor(s.ilvl + 0.5) end

    local spec = ns.call(GetSpecialization) or (C_SpecializationInfo and ns.call(C_SpecializationInfo.GetSpecialization))
    if spec then
        local _, specName = ns.call(GetSpecializationInfo, spec)
        s.spec = specName
    end

    local minMH, maxMH, minOH, maxOH = ns.call(UnitDamage, "player")
    local mhSpeed, ohSpeed = ns.call(UnitAttackSpeed, "player")
    -- gone: what the game did answer about, and you no longer have (an off-hand you took off),
    -- so it isn't carried over from the last read below.
    local gone = {}
    if minMH and maxMH then s.mhAvg, s.mhSpeed = (minMH + maxMH) / 2, mhSpeed end
    if minOH and maxOH and ohSpeed and maxOH > 0 then
        s.ohAvg, s.ohSpeed = (minOH + maxOH) / 2, ohSpeed
    elseif minMH and maxMH then
        gone.ohAvg, gone.ohSpeed = true, true
    end
    local rSpeed, rMin, rMax = ns.call(UnitRangedDamage, "player")
    if rSpeed and rSpeed > 0 and rMin and rMax then
        s.rAvg, s.rSpeed = (rMin + rMax) / 2, rSpeed
    elseif rSpeed then
        gone.rAvg, gone.rSpeed = true, true
    end
    s.crit = ns.call(GetCritChance)
    s.rcrit = ns.call(GetRangedCritChance)
    s.spellPower = best(GetSpellBonusDamage, 2, 7)
    s.spellCrit = best(GetSpellCritChance, 2, 7)
    s.hp = ns.call(UnitHealthMax, "player")
    local _, armor = ns.call(UnitArmor, "player")
    s.armor = armor
    -- Professions, by name with their skill: some farms need Skinning.
    if GetProfessions then
        local list = { ns.call(GetProfessions) }
        local profs
        for i = 1, 5 do
            if list[i] then
                local name, _, skill = ns.call(GetProfessionInfo, list[i])
                if name then
                    profs = profs or {}
                    profs[name] = skill or 0
                end
            end
        end
        if profs then s.profs = profs end
    end

    -- Keep what was read before for anything this client wouldn't say.
    for k, v in pairs(ns.char.stats or {}) do
        if s[k] == nil and not gone[k] then s[k] = v end
    end
    s.t = time()
    if ns.learn then s.speed, s.speedFrom = ns.learn.speedFactor(s) end
    ns.char.stats = s
    return s
end

function ns.stats()
    local s = ns.char.stats
    if not s or not s.level then s = ns.readStats() end
    return s
end
