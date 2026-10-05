-- 2-doctorbattery-action.lua
-- DoctorBattery only offers a menu entry. This registers a dispatcher action
-- ("Open DoctorBattery") so gestures, Simple UI quick actions and the
-- Shortcuts Toolbar can open it directly.

local Dispatcher = require("dispatcher")
local _ = require("gettext")

Dispatcher:registerAction("doctorbattery_show", {
    category = "none",
    event    = "DoctorBatteryShow",
    title    = _("Open DoctorBattery"),
    general  = true,
})

-- Runs the plugin's own menu callback, so its behaviour stays its own.
local function open(ui)
    -- KOReader names plugins after their folder (DoctorBattery.koplugin).
    local plugin = ui and (ui.DoctorBattery or ui.doctorbattery)
    if not plugin or not plugin.addToMainMenu then return false end
    local items = {}
    local ok = pcall(plugin.addToMainMenu, plugin, items)
    local entry = ok and items.doctorbattery
    if entry and entry.callback then
        entry.callback()
        return true
    end
    return false
end

for _i, name in ipairs({ "apps/reader/readerui", "apps/filemanager/filemanager" }) do
    local ok, Module = pcall(require, name)
    if ok and Module then
        Module.onDoctorBatteryShow = function(self)
            open(self)
            return true
        end
    end
end
