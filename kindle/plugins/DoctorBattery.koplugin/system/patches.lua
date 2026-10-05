local _ = require("gettext")
local userpatch = require("userpatch")

local PatchesInfo = {}

function PatchesInfo:getInfo()

    local text = ""

    local count = 0

    for _, _ in pairs(userpatch.execution_status) do
        count = count + 1
    end

    text = text .. _("Applied patches") .. ": " .. count .. "\n\n"

    for name, ok in pairs(userpatch.execution_status) do

        if ok then
            text = text .. "🟢 "
        else
            text = text .. "🔴 "
        end

        text = text .. name .. "\n"

    end

    if count == 0 then
        text = _("No patches loaded")
    end

    return {
        patches = text,
    }

end

return PatchesInfo