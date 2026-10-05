local _ = require("gettext")

local StorageInfo = {}

--------------------------------------------------
-- Get filesystem usage
--------------------------------------------------

local function getStorage()

    local pipe = io.popen("df -k /mnt/us 2>/dev/null")

    if not pipe then
        return nil
    end

    local lines = {}

    for line in pipe:lines() do
        table.insert(lines, line)
    end

    pipe:close()

    if #lines < 2 then
        return nil
    end

    local total, used, available =
        lines[2]:match("%S+%s+(%d+)%s+(%d+)%s+(%d+)")

    if not total then
        return nil
    end

    total = tonumber(total)
    used = tonumber(used)
    available = tonumber(available)

    local percent = math.floor((used / total) * 100 + 0.5)

    return {

        total = string.format("%.1f GB", total / 1024 / 1024),
        used = string.format("%.1f GB", used / 1024 / 1024),
        available = string.format("%.1f GB", available / 1024 / 1024),
        percent = string.format("%d%%", percent),

    }

end

--------------------------------------------------
-- Storage information
--------------------------------------------------

function StorageInfo:getInfo()

    local info = getStorage()

    if not info then
        return {

            total = _("Not available"),
            used = _("Not available"),
            available = _("Not available"),
            percent = _("Not available"),

        }

    end

    return info

end

return StorageInfo