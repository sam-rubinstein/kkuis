local _ = require("gettext")

local CPUInfo = {}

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
-- CPU information
--------------------------------------------------

function CPUInfo:getInfo()

    local model = run("grep -m1 'model name' /proc/cpuinfo | cut -d: -f2")
    if model == "" or not model then
        model = run("grep -m1 'Hardware' /proc/cpuinfo | cut -d: -f2")
    end
    if model == "" or not model then
        model = _("Not available")
    end

    local architecture = run("uname -m") or _("Not available")

    local cores = run("grep -c '^processor' /proc/cpuinfo") or _("Not available")

    local frequency = run("cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")

    if frequency and frequency ~= "" then
        frequency = string.format("%.0f MHz", tonumber(frequency) / 1000)
    else
        frequency = _("Not available")
    end

    local governor = run("cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")

    if governor == "" or not governor then
        governor = _("Not available")
    end

    return {

        model = model,
        architecture = architecture,
        cores = cores,
        frequency = frequency,
        governor = governor,

    }

end

return CPUInfo