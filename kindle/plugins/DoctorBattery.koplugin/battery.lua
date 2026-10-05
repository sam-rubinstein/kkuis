local Battery = {}

local lfs = require("libs/libkoreader-lfs")

local BASE

local POWER_SUPPLY = "/sys/class/power_supply/"

local function detectBatteryPath()

    for entry in lfs.dir(POWER_SUPPLY) do

        if entry ~= "." and entry ~= ".." then

            local path = POWER_SUPPLY .. entry .. "/"

                        local typeFile = io.open(path .. "type", "r")

            if typeFile then

                local batteryType = typeFile:read("*all")
                typeFile:close()

                if batteryType then
                    batteryType = batteryType:gsub("%s+", "")
                end

                if batteryType == "Battery" then
                    return path
                end

            end

        end

    end

    return nil

end

BASE = detectBatteryPath()

local DEBUG_FILES = {
    "capacity",
    "status",
    "health",
    "temp",

    "voltage_now",
    "voltage_max",
    "voltage_min",
    "voltage_max_design",
    "voltage_min_design",

    "current_now",
    "current_avg",
    "current_max",

    "charge_now",
    "charge_full",
    "charge_full_design",
    "charge_counter",

    "energy_now",
    "energy_full",
    "energy_full_design",

    "battery_mah",
    "battery_cycle",
    "cycle_count",

    "battery_safe_charging",
    "battery_stressed",
}

local FILE_ALIASES = {

    -- Battery cycles
    battery_cycle = {
        "cycle_count",
        "battery_cycle",
    },

    -- Charge / Energy
    charge_now = {
        "charge_now",
        "energy_now",
    },

    charge_full = {
        "charge_full",
        "energy_full",
    },

    charge_full_design = {
        "charge_full_design",
        "energy_full_design",
    },

    -- Voltage
    voltage_min = {
        "voltage_min",
        "voltage_min_design",
    },

}

local function readFile(name)

    local candidates = FILE_ALIASES[name] or { name }

    for _, filename in ipairs(candidates) do

        local file = io.open(BASE .. filename, "r")

        if file then

            local value = file:read("*all")
            file:close()

            if value then
                value = value:gsub("%s+", "")
            end

            return value

        end

    end

    return nil

end

local function number(name)
    return tonumber(readFile(name) or "0")
end



function Battery:getInfo()

    local info = {}

    --------------------------------------------------
    -- Percentuale batteria
    --------------------------------------------------

    info.capacity = number("capacity")

    --------------------------------------------------
    -- Stato
    --------------------------------------------------

    info.status = readFile("status") or "Unknown"

    --------------------------------------------------
    -- Salute
    --------------------------------------------------

    info.health = readFile("health") or "Unknown"

    --------------------------------------------------
    -- Temperatura (°C)
    --------------------------------------------------

    info.temperature = number("temp")

    --------------------------------------------------
    -- Tensione (Volt)
    --------------------------------------------------

    info.voltage = number("voltage_now") / 1000000
    info.voltageMax = number("voltage_max") / 1000000
    info.voltageMin = number("voltage_min") / 1000000

    --------------------------------------------------
    -- Corrente (mA)
    --------------------------------------------------

    info.current = number("current_now") / 1000
    info.currentAvg = number("current_avg") / 1000
    info.currentMax = number("current_max") / 1000

    --------------------------------------------------
    -- Capacità (mAh)
    --------------------------------------------------

    info.chargeNow = number("charge_now") / 1000
    info.chargeFull = number("charge_full") / 1000
    info.chargeDesign = number("charge_full_design") / 1000

    -- Capacità stimata dal fuel gauge
    info.batteryMah = number("battery_mah")

    --------------------------------------------------
    -- Cicli
    --------------------------------------------------

    info.cycles = number("battery_cycle")

    --------------------------------------------------
    -- Protezioni
    --------------------------------------------------

    info.safeCharging = number("battery_safe_charging") == 1
    info.stressed = number("battery_stressed") == 1

    --------------------------------------------------
    -- Usura
    --------------------------------------------------

    if info.chargeDesign > 0 then
        info.wear = 100 - (info.chargeFull / info.chargeDesign * 100)

        if info.wear < 0 then
            info.wear = 0
        end
    else
        info.wear = 0
    end

    return info
end

function Battery:exportDebugReport(path)

    local report = io.open(path, "w")

    if not report then
        return false, "Unable to create report file"
    end

    report:write("DoctorBattery Debug Report\n")
    report:write("==========================\n\n")

    report:write("Base path:\n")
    report:write(BASE .. "\n\n")

    report:write("Files check:\n")

for _, name in ipairs(DEBUG_FILES) do
    if readFile(name) then
        report:write("[OK] " .. name .. "\n")
    else
        report:write("[MISSING] " .. name .. "\n")
    end
end

report:write("\n")

    for _, name in ipairs(DEBUG_FILES) do
        local value = readFile(name)

        if value == nil then
            value = "Not found"
        end

        report:write(string.format("%-24s = %s\n", name, value))
    end

    report:close()

    return true

end

return Battery