local DeviceInfo = require("system.device")
local HardwareInfo = require("system.hardware")

local System = {}

--------------------------------------------------
-- Device information
--------------------------------------------------

function System:getDeviceInfo()
    return DeviceInfo:getInfo()
end

--------------------------------------------------
-- Hardware information
--------------------------------------------------

function System:getHardwareInfo()
    return HardwareInfo:getInfo()
end

return System