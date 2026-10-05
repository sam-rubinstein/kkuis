local _ = require("gettext")

local SystemInfo = {}

--------------------------------------------------
-- Execute shell command
--------------------------------------------------

local function run(cmd)

    local pipe = io.popen(cmd)

    if not pipe then
        return nil
    end

    local output = pipe:read("*a")

    pipe:close()

    if output then
        output = output:gsub("^%s+", ""):gsub("%s+$", "")
    end

    return output

end

--------------------------------------------------
-- System information
--------------------------------------------------

function SystemInfo:getInfo()

    local os = run("uname -o 2>/dev/null")

    if os == "" or not os then
        os = "Linux"
    end

    local kernel = run("uname -r") or _("Not available")

    local uptime = run("uptime -p 2>/dev/null")

    if uptime == "" or not uptime then
        uptime = run("cat /proc/uptime | awk '{print int($1)}'")
        if uptime and uptime ~= "" then
            uptime = uptime .. " seconds"
        else
            uptime = _("Not available")
        end
    end

    local time = run("date '+%Y-%m-%d %H:%M:%S'") or _("Not available")

    local user = run("whoami") or _("Not available")

    return {

        os = os,
        kernel = kernel,
        uptime = uptime,
        time = time,
        user = user,

    }

end

return SystemInfo