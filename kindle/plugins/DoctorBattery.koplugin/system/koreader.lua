local _ = require("gettext")

local Version = require("version")
local DataStorage = require("datastorage")

local KOReaderInfo = {}

--------------------------------------------------
-- KOReader information
--------------------------------------------------

function KOReaderInfo:getInfo()

    local revision = Version:getCurrentRevision() or _("Not available")
    local short = Version:getShortVersion() or _("Not available")
    local build = Version:getBuildDate() or _("Not available")

    local luajit = _("Not available")
    if jit and jit.version then
        luajit = jit.version
    end

    local datadir = DataStorage:getFullDataDir()


    return {

        version = short,
        build = tostring(build),
        luajit = luajit,
        datadir = datadir,
        frontend = revision,

    }

end

return KOReaderInfo