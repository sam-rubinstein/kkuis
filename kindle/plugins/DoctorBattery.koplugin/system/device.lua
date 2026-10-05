local Device = require("device")
local _ = require("gettext")

local DeviceInfo = {}

--------------------------------------------------
-- Read first line of a file
--------------------------------------------------

local function readFirstLine(path)

    local file = io.open(path, "r")

    if not file then
        return nil
    end

    local line = file:read("*line")

    file:close()

    return line

end

--------------------------------------------------
-- Clean firmware version
--------------------------------------------------

local function cleanFirmwareVersion(version)

    if not version then
        return nil
    end

    version = version:gsub("^Kindle%s*", "")
    version = version:gsub("%s*%b()", "")
    version = version:gsub("%s+$", "")

    return version

end

--------------------------------------------------
-- Device information
--------------------------------------------------

function DeviceInfo:getInfo()

    local info = {}

    --------------------------------------------------
    -- Platform
    --------------------------------------------------

    if Device:isKindle() then
        info.platform = "Kindle"
    elseif Device:isKobo() then
        info.platform = "Kobo"
    elseif Device:isAndroid() then
        info.platform = "Android"
    else
        info.platform = "Unknown"
    end

    --------------------------------------------------
    -- Model
    --------------------------------------------------

    info.model = Device.model or _("Unknown")

    --------------------------------------------------
    -- Firmware
    --------------------------------------------------

    if Device:isKobo() and Device.getFirmwareVersion then

        local ok, version = pcall(function()
            return Device:getFirmwareVersion()
        end)

        if ok and version then
            info.firmware = cleanFirmwareVersion(tostring(version))
        else
            info.firmware = _("Not detected")
        end

    elseif Device:isKindle() then

        local version = readFirstLine("/etc/prettyversion.txt")

        if version and version ~= "" then
            info.firmware = cleanFirmwareVersion(version)
        else
            info.firmware = _("Not detected")
        end

    else

        info.firmware = _("Not detected")

    end

    return info

end

return DeviceInfo