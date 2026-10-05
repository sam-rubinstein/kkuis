local _ = require("gettext")

local MemoryInfo = {}

--------------------------------------------------
-- Read value from /proc/meminfo
--------------------------------------------------

local function getMemInfo()

    local mem = {}

    local file = io.open("/proc/meminfo", "r")

    if not file then
        return nil
    end

    for line in file:lines() do

        local key, value = line:match("^(%w+):%s+(%d+)")

        if key and value then
            mem[key] = tonumber(value)
        end

    end

    file:close()

    return mem

end

--------------------------------------------------
-- Memory information
--------------------------------------------------

function MemoryInfo:getInfo()

    local mem = getMemInfo()

    if not mem then
        return {
            total = _("Not available"),
            free = _("Not available"),
            used = _("Not available"),
            percent = _("Not available"),
        }
    end

    local total = mem.MemTotal or 0
    local available = mem.MemAvailable or mem.MemFree or 0
    local used = total - available

    local percent = 0

    if total > 0 then
        percent = math.floor((used / total) * 100 + 0.5)
    end

    return {

        total = string.format("%.1f MB", total / 1024),
        free = string.format("%.1f MB", available / 1024),
        used = string.format("%.1f MB", used / 1024),
        percent = string.format("%d%%", percent),

    }

end

return MemoryInfo