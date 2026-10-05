local _ = require("gettext")

local NetworkInfo = {}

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
-- Network information
--------------------------------------------------

function NetworkInfo:getInfo()

    local hostname = run("hostname") or _("Not available")

local ssid = run("iwgetid -r")

if ssid == "" or not ssid then
    ssid = _("Not connected")
end

    local ip = run("hostname -I 2>/dev/null")

    if ip == "" or not ip then
        ip = run("ip addr show wlan0 | awk '/inet / {print $2}' | cut -d/ -f1")
    end

    if ip == "" or not ip then
        ip = _("Not connected")
    end

    local mac = run("cat /sys/class/net/wlan0/address")

    if mac == "" or not mac then
        mac = _("Not available")
    end

    local connected = (ip ~= _("Not connected"))

    return {

        connection = "Wi-Fi",
        status = connected and _("Connected") or _("Disconnected"),
        wifi = ssid,
        ip = ip,
        mac = mac,
        hostname = hostname,

    }

end

return NetworkInfo