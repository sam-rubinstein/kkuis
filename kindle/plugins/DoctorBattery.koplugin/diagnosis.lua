local _ = require("gettext")

local Diagnosis = {}

local function translate(value, dictionary)
    return dictionary[value] or value
end

--------------------------------------------------
-- Battery Score
--------------------------------------------------

local function checkScore(info, diagnosis)

    local score = 100

    -- Penalità usura
    score = score - math.floor(info.wear)

    -- Penalità cicli
    if info.cycles >= 1000 then
        score = score - 20
    elseif info.cycles >= 700 then
        score = score - 10
    elseif info.cycles >= 300 then
        score = score - 5
    end

    -- Penalità stress
    if info.stressed then
        score = score - 15
    end

    -- Penalità temperatura
    if info.temperature < 10 or info.temperature > 45 then
        score = score - 10
    elseif info.temperature > 35 then
        score = score - 5
    end

    if score < 0 then
        score = 0
    end

    local icon

    if score >= 90 then
        icon = "🟢"
    elseif score >= 75 then
        icon = "🟡"
    elseif score >= 60 then
        icon = "🟠"
    else
        icon = "🔴"
    end

    table.insert(
        diagnosis,
        string.format(_("%s Battery Score: %d/100"), icon, score)
    )

    table.insert(diagnosis, "")

end

--------------------------------------------------
-- Controllo usura
--------------------------------------------------

local function checkWear(info, diagnosis)

    if info.wear < 5 then

        table.insert(
            diagnosis,
            _("🟢 Battery in excellent condition")
        )

    elseif info.wear < 15 then

        table.insert(
            diagnosis,
            _("🟡 Battery in good condition")
        )

    else

        table.insert(
            diagnosis,
            _("🔴 Worn battery")
        )

    end

end

--------------------------------------------------
-- Controllo cicli
--------------------------------------------------

local function checkCycles(info, diagnosis)

    table.insert(
        diagnosis,
        string.format(_("• Charge Cycles: %d"), info.cycles)
    )

    if info.cycles < 300 then

        table.insert(
            diagnosis,
            _("🟢 Battery is still young")
        )

    elseif info.cycles < 700 then

        table.insert(
            diagnosis,
            _("🟡 Wear is within normal limits")
        )

    elseif info.cycles < 1000 then

        table.insert(
            diagnosis,
            _("🟠 High cycle count")
        )

    else

        table.insert(
            diagnosis,
            _("🔴 Very high cycle count")
        )

    end

end

--------------------------------------------------
-- Controllo capacità
--------------------------------------------------

local function checkCapacity(info, diagnosis)

    table.insert(
        diagnosis,
        string.format(
            _("• Full Charge Capacity: %.0f / %.0f mAh"),
            info.chargeFull,
            info.chargeDesign
        )
    )

    local percent = (info.chargeFull / info.chargeDesign) * 100

    if percent >= 95 then

        table.insert(
            diagnosis,
            string.format(
                _("🟢 Excellent capacity (%.1f%%)"),
                percent
            )
        )

    elseif percent >= 90 then

        table.insert(
            diagnosis,
            string.format(
                _("🟡 Good capacity (%.1f%%)"),
                percent
            )
        )

    elseif percent >= 80 then

        table.insert(
            diagnosis,
            string.format(
                _("🟠 Reduced capacity (%.1f%%)"),
                percent
            )
        )

    else

        table.insert(
            diagnosis,
            string.format(
                _("🔴 Severely degraded capacity (%.1f%%)"),
                percent
            )
        )

    end

end

--------------------------------------------------
-- Controllo temperatura
--------------------------------------------------

local function checkTemperature(info, diagnosis)

    local t = info.temperature

    if t < 0 then

        table.insert(
            diagnosis,
            string.format(_("🔴 Critical temperature: %.1f°C"), t)
        )

    elseif t < 10 then

        table.insert(
            diagnosis,
            string.format(_("🟡 Battery is cold (%.1f°C)"), t)
        )

    elseif t <= 35 then

        table.insert(
            diagnosis,
            string.format(_("🟢 Optimal temperature (%.1f°C)"), t)
        )

    elseif t <= 45 then

        table.insert(
            diagnosis,
            string.format(_("🟠 Battery is warm (%.1f°C)"), t)
        )

    else

        table.insert(
            diagnosis,
            string.format(_("🔴 Battery is overheating (%.1f°C)"), t)
        )

    end

end

--------------------------------------------------
-- Controllo protezione ricarica
--------------------------------------------------

local function checkCharging(info, diagnosis)

    if info.safeCharging then

        table.insert(
            diagnosis,
            _("🟢 Charging protection enabled")
        )

        table.insert(
            diagnosis,
            _("• The system is limiting charging to help preserve battery lifespan.")
        )

    else

        table.insert(
            diagnosis,
            _("🟢 Normal charging")
        )

    end

end

--------------------------------------------------
-- Controllo stress
--------------------------------------------------

local function checkStress(info, diagnosis)

    if info.stressed then

        table.insert(
            diagnosis,
            _("🔴 The battery shows signs of stress")
        )

        table.insert(
            diagnosis,
            _("• Avoid deep discharges and high temperatures to preserve battery lifespan.")
        )

    else

        table.insert(
            diagnosis,
            _("🟢 No signs of battery stress detected")
        )

    end

end

--------------------------------------------------
-- Analisi completa
--------------------------------------------------

function Diagnosis:analyze(info)

    --------------------------------------------------
    -- Traduzione stato
    --------------------------------------------------

    info.status = translate(info.status, {
    Discharging = _("Discharging"),
    Charging = _("Charging"),
    Full = _("Fully charged"),
    Unknown = _("Unknown"),
})

    --------------------------------------------------
    -- Traduzione salute
    --------------------------------------------------

    info.health = translate(info.health, {
    Good = _("Excellent"),
    Dead = _("Dead"),
    Overheat = _("Overheated"),
    Cold = _("Too cold"),
    Unknown = _("Unknown"),
})

    --------------------------------------------------
    -- Diagnosi
    --------------------------------------------------

    local diagnosis = {}

    checkScore(info, diagnosis)
    checkWear(info, diagnosis)
    checkCycles(info, diagnosis)
    checkCapacity(info, diagnosis)
    checkTemperature(info, diagnosis)
    checkCharging(info, diagnosis)
    checkStress(info, diagnosis)

    info.diagnosis = table.concat(diagnosis, "\n")

    return info

end

return Diagnosis