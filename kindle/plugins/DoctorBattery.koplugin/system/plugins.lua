local _ = require("gettext")

local PluginLoader = require("pluginloader")

local PluginsInfo = {}

--------------------------------------------------
-- Plugins information
--------------------------------------------------

function PluginsInfo:getInfo()

    -- Ensure plugins are loaded
    PluginLoader:loadPlugins()

    local names = {}

    for name, _ in pairs(PluginLoader.loaded_plugins or {}) do
        table.insert(names, "📦 " .. name)
    end

    table.sort(names)

    local text

    if #names > 0 then
        text = "🧩 " .. _("Loaded Plugins") ..
               " (" .. tostring(#names) .. ")\n\n" ..
               table.concat(names, "\n")
    else
        text = _("No plugins loaded")
    end

    return {
        plugins = text,
    }

end

return PluginsInfo