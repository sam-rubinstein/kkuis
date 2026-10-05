local Device = require("device")
local _ = require("gettext")

local HardwareInfo = {}

--------------------------------------------------
-- Utilities
--------------------------------------------------

local function yesNo(value)
    return value and _("Yes") or _("No")
end

local function getCapability(name)

    local value = Device[name]

    if type(value) == "function" then
        local ok, result = pcall(value, Device)
        if ok then
            return result
        end
        return false
    end

    if type(value) == "boolean" then
        return value
    end

    return false

end

--------------------------------------------------
-- Hardware information
--------------------------------------------------

function HardwareInfo:getInfo()

    return {

        touch = yesNo(getCapability("isTouchDevice")),
        multitouch = yesNo(getCapability("hasMultitouch")),
        frontlight = yesNo(getCapability("hasFrontlight")),
        warmlight = yesNo(getCapability("hasNaturalLight")),
        colorscreen = yesNo(getCapability("hasColorScreen")),
        stylus = yesNo(getCapability("hasStylus")),
        buttons = yesNo(getCapability("hasKeys")),
        keyboard = yesNo(getCapability("hasKeyboard")),
        lightsensor = yesNo(getCapability("hasLightSensor")),
        gyroscope = yesNo(getCapability("hasGyroscope")),

    }

end

return HardwareInfo