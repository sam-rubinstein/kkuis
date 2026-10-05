local lfs = require("libs/libkoreader-lfs")

local Export = {}

local REPORT_DIR = "/mnt/us/DoctorBattery/Reports"

--------------------------------------------------
-- Create report directory
--------------------------------------------------

local function ensureDirectory()

    if lfs.attributes("/mnt/us/DoctorBattery", "mode") ~= "directory" then
        lfs.mkdir("/mnt/us/DoctorBattery")
    end

    if lfs.attributes(REPORT_DIR, "mode") ~= "directory" then
        lfs.mkdir(REPORT_DIR)
    end

end

--------------------------------------------------
-- Timestamp
--------------------------------------------------

local function getTimestamp()

    return os.date("%Y%m%d_%H%M%S")

end

--------------------------------------------------
-- Save report
--------------------------------------------------

function Export:save(name, text)

    ensureDirectory()

    local filename = string.format(
        "%s_Report_%s.txt",
        name,
        getTimestamp()
    )

    local filepath = REPORT_DIR .. "/" .. filename

    local file = io.open(filepath, "w")

    if not file then
        return nil
    end

    file:write(text)
    file:close()

    return filepath

end

return Export