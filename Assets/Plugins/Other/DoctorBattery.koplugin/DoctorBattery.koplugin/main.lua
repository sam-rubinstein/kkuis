require("doctorbattery_l10n").install()

local Diagnosis = require("diagnosis")
local Battery = require("battery")
local System = require("system")
local Export = require("system.export")
local Scanner = require("system.scanner")

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")

local _ = require("gettext")
local DoctorBattery = WidgetContainer:extend{
    name = "doctorbattery",
}

-- Forward declaration
local showMainMenu
local showSystemMenu
----------------------------------------------------------
-- PAGINA 1 - Summary
----------------------------------------------------------

local function buildSummary(info)

    return string.format(

        _("🩺 DoctorBattery\n" ..
        "━━━━━━━━━━━━━━━━\n\n" ..

        "📋 BATTERY STATUS\n\n" ..

        "🔋 Charge: %d%%\n" ..
        "❤️ Health: %s\n" ..
        "⚡ Status: %s\n" ..
        "🔄 Charge Cycles: %d"),

        info.capacity,
        info.health,
        info.status,
        info.cycles
    )
end

----------------------------------------------------------
-- PAGINA 2 - Diagnosis
----------------------------------------------------------

local function buildDiagnosis(info)

    return
        _("🩺 DoctorBattery\n" ..
        "━━━━━━━━━━━━━━━━\n\n" ..
        "🩺 Diagnosis\n\n") ..
        info.diagnosis
end

----------------------------------------------------------
-- PAGINA 3 - Technical Parameters
----------------------------------------------------------

local function buildTechnical(info)

    return string.format(

        _("🩺 DoctorBattery\n" ..
        "━━━━━━━━━━━━━━━━\n\n" ..

        "⚙️ ELECTRICAL PARAMETERS\n\n" ..

        "🌡️ Temperature: %d °C\n" ..
        "🔌 Current voltage: %.3f V\n" ..
        "⬆️ Maximum voltage : %.3f V\n" ..
        "⬇️ Minimum voltage: %.3f V\n\n" ..

        "⚡ Current: %.1f mA\n" ..
        "📊 Average current: %.1f mA\n" ..
        "⬆️ Maximum current: %.0f mA\n\n" ..

        "🔋 Current capacity: %.0f mAh\n" ..
        "📈 Full Charge Capacity: %.0f mAh\n" ..
        "🏭 Design Capacity: %.0f mAh\n" ..
        "📦 Estimated Gauge: %.0f mAh\n\n" ..

        "📉 Wear: %.1f%%\n" ..
        "🛡️ Safe Charging: %s\n" ..
        "⚠️ Stress: %s"),

        info.temperature,
        info.voltage,
        info.voltageMax,
        info.voltageMin,

        info.current,
        info.currentAvg,
        info.currentMax,

        info.chargeNow,
        info.chargeFull,
        info.chargeDesign,
        info.batteryMah,

        info.wear,
        info.safeCharging and _("Enable") or _("Disabled"),
        info.stressed and _("Present") or _("Absent")
    )
end

----------------------------------------------------------
-- PAGINA 4 - Information
----------------------------------------------------------

local function buildInfo()

    return
        _("🩺 DoctorBattery\n" ..
        "━━━━━━━━━━━━━━━━\n\n" ..

        "ℹ️ Information\n\n" ..

        "DoctorBattery analyzes the battery status\n" ..
        "using the data provided by the system..\n\n" ..

        "The reported values are estimates and do not\n" ..
        "replace the manufacturer's diagnostic tools.\n\n" ..

        "Developed for KOReader\n" ..
        "By Lo Shady")
end

----------------------------------------------------------
-- PAGINA DEVICE
----------------------------------------------------------

local function buildDevice()

    local device = System:getDeviceInfo()

    local text = ""

    text = text .. "📱 " .. _("Model") .. "\n"
    text = text .. device.model .. "\n\n"

    text = text .. "🧩 " .. _("Platform") .. "\n"
    text = text .. device.platform .. "\n\n"

    text = text .. "📦 " .. _("Firmware") .. "\n"
    text = text .. device.firmware

    return text

end

----------------------------------------------------------
-- PAGINA HARDWARE
----------------------------------------------------------

local function buildHardware()

    local hardware = System:getHardwareInfo()

    local text = ""

    text = text .. "🖐 " .. _("Touch Screen") .. "\n"
    text = text .. hardware.touch .. "\n\n"

    text = text .. "✌️ " .. _("Multi-touch") .. "\n"
    text = text .. hardware.multitouch .. "\n\n"

    text = text .. "💡 " .. _("Frontlight") .. "\n"
    text = text .. hardware.frontlight .. "\n\n"

    text = text .. "🌙 " .. _("Warm Light") .. "\n"
    text = text .. hardware.warmlight .. "\n\n"

    text = text .. "🌈 " .. _("Color Screen") .. "\n"
    text = text .. hardware.colorscreen .. "\n\n"

    text = text .. "🖊 " .. _("Stylus") .. "\n"
    text = text .. hardware.stylus .. "\n\n"

    text = text .. "🔘 " .. _("Physical Buttons") .. "\n"
    text = text .. hardware.buttons .. "\n\n"

    text = text .. "⌨️ " .. _("Keyboard") .. "\n"
    text = text .. hardware.keyboard .. "\n\n"

    text = text .. "☀️ " .. _("Light Sensor") .. "\n"
    text = text .. hardware.lightsensor .. "\n\n"

    text = text .. "🧭 " .. _("Gyroscope") .. "\n"
    text = text .. hardware.gyroscope

    return text

end

----------------------------------------------------------
-- PAGINA MEMORY
----------------------------------------------------------

local function buildMemory()

    local memory = System:getMemoryInfo()

    local text = ""

    text = text .. "🧠 " .. _("Total RAM") .. "\n"
    text = text .. memory.total .. "\n\n"

    text = text .. "📗 " .. _("Free RAM") .. "\n"
    text = text .. memory.free .. "\n\n"

    text = text .. "📕 " .. _("Used RAM") .. "\n"
    text = text .. memory.used .. "\n\n"

    text = text .. "📊 " .. _("RAM Usage") .. "\n"
    text = text .. memory.percent

    return text

end

----------------------------------------------------------
-- PAGINA STORAGE
----------------------------------------------------------

local function buildStorage()

    local storage = System:getStorageInfo()

    local text = ""

    text = text .. "💽 " .. _("Total Storage") .. "\n"
    text = text .. storage.total .. "\n\n"

    text = text .. "📂 " .. _("Available") .. "\n"
    text = text .. storage.available .. "\n\n"

    text = text .. "📦 " .. _("Used") .. "\n"
    text = text .. storage.used .. "\n\n"

    text = text .. "📊 " .. _("Usage") .. "\n"
    text = text .. storage.percent

    return text

end

----------------------------------------------------------
-- PAGINA KOREADER
----------------------------------------------------------

local function buildKOReader()

    local koreader = System:getKOReaderInfo()

    local text = ""

    text = text .. "📖 " .. _("Version") .. "\n"
    text = text .. koreader.version .. "\n\n"

    text = text .. "📅 " .. _("Build") .. "\n"
    text = text .. koreader.build .. "\n\n"

    text = text .. "⚡ " .. _("LuaJIT") .. "\n"
    text = text .. koreader.luajit .. "\n\n"

    text = text .. "📂 " .. _("Data Directory") .. "\n"
    text = text .. koreader.datadir .. "\n\n"

    text = text .. "🧬 " .. _("Git Revision") .. "\n"
    text = text .. koreader.frontend

    return text

end

----------------------------------------------------------
-- PAGINA NETWORK
----------------------------------------------------------

local function buildNetwork()

    local network = System:getNetworkInfo()

    local text = ""

    text = text .. "📡 " .. _("Connection") .. "\n"
    text = text .. network.connection .. "\n\n"

    text = text .. "📶 " .. _("Status") .. "\n"
    text = text .. network.status .. "\n\n"

    text = text .. "📍 " .. _("Wi-Fi") .. "\n"
    text = text .. network.wifi .. "\n\n"

    text = text .. "🌍 " .. _("IP Address") .. "\n"
    text = text .. network.ip .. "\n\n"

    text = text .. "🔗 " .. _("MAC Address")
    text = text .. network.mac .. "\n\n"

    text = text .. "📛 " .. _("Hostname") .. "\n"
    text = text .. network.hostname

    return text

end

----------------------------------------------------------
-- PAGINA SYSTEM
----------------------------------------------------------

local function buildSystem()

    local system = System:getSystemInfo()

    local text = ""

    text = text .. "🖥 " .. _("Operating System") .. "\n"
    text = text .. system.os .. "\n\n"

    text = text .. "🐧 " .. _("Kernel") .. "\n"
    text = text .. system.kernel .. "\n\n"

    text = text .. "⏱ " .. _("Uptime") .. "\n"
    text = text .. system.uptime .. "\n\n"

    text = text .. "🕒 " .. _("Local Time") .. "\n"
    text = text .. system.time .. "\n\n"

    text = text .. "👤 " .. _("User") .. "\n"
    text = text .. system.user

    return text

end

----------------------------------------------------------
-- PAGINA CPU
----------------------------------------------------------

local function buildCPU()

    local cpu = System:getCPUInfo()

    local text = ""

    text = text .. "⚙️ " .. _("CPU Model") .. "\n"
    text = text .. cpu.model .. "\n\n"

    text = text .. "🏗 " .. _("Architecture") .. "\n"
    text = text .. cpu.architecture .. "\n\n"

    text = text .. "🧮 " .. _("CPU Cores") .. "\n"
    text = text .. cpu.cores .. "\n\n"

    text = text .. "⚡ " .. _("Max Frequency") .. "\n"
    text = text .. cpu.frequency .. "\n\n"

    text = text .. "🎛 " .. _("Governor") .. "\n"
    text = text .. cpu.governor

    return text

end

----------------------------------------------------------
-- PAGINA PLUGINS
----------------------------------------------------------

local function buildPlugins()

    local plugins = System:getPluginsInfo()

    return plugins.plugins

end

----------------------------------------------------------
-- PAGINA PATCHES
----------------------------------------------------------

local function buildPatches()

    local patches = System:getPatchesInfo()

    return patches.patches

end

----------------------------------------------------------
-- BUILD FULL DEBUG REPORT
----------------------------------------------------------

local function buildFullReport()

    local text = ""

    text = text .. "==================================================\n"
    text = text .. "DoctorBattery Debug Report\n"
    text = text .. "==================================================\n\n"

    text = text .. "[DEVICE]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildDevice() .. "\n\n"

    text = text .. "[HARDWARE]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildHardware() .. "\n\n"

    text = text .. "[CPU]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildCPU() .. "\n\n"

    text = text .. "[MEMORY]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildMemory() .. "\n\n"

    text = text .. "[STORAGE]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildStorage() .. "\n\n"

    text = text .. "[NETWORK]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildNetwork() .. "\n\n"

    text = text .. "[SYSTEM]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildSystem() .. "\n\n"

    text = text .. "[KOREADER]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildKOReader() .. "\n\n"

    text = text .. "[PLUGINS]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildPlugins() .. "\n\n"

    text = text .. "[PATCHES]\n"
    text = text .. "--------------------------------------------------\n"
    text = text .. buildPatches() .. "\n"

    return text

end

----------------------------------------------------------
-- EXPORT SINGLE CATEGORY
----------------------------------------------------------

local function exportCategory(title, text)

    local path = Export:save(title, text)

    if path then
        UIManager:show(
            InfoMessage:new{
                title = _("Export Complete"),
                text = _("Saved to:\n\n") .. path,
            }
        )
    else
        UIManager:show(
            InfoMessage:new{
                title = _("Export Error"),
                text = _("Unable to save report."),
            }
        )
    end

end

----------------------------------------------------------
-- EXPORT HARDWARE SCAN
----------------------------------------------------------

local function exportHardwareScan()

    local results = Scanner.run()

    local text = ""

    for _, line in ipairs(results) do
        text = text .. line .. "\n"
    end

    local path = DataStorage:getDataDir() .. "/hardware_scan.txt"

    local file = io.open(path, "w")

    if file then

        file:write(text)
        file:close()

        UIManager:show(
            InfoMessage:new{
                title = _("Hardware Scan"),
                text = _("Saved to:\n\n") .. path,
            }
        )

    else

        UIManager:show(
            InfoMessage:new{
                title = _("Error"),
                text = _("Unable to save scan."),
            }
        )

    end

end

----------------------------------------------------------
-- EXPORT DEBUG REPORT
----------------------------------------------------------

local function showExportMenu(info)

    local dialog

    dialog = ButtonDialog:new{
        title = _("Export Debug Report"),
        buttons = {

            {
    {
        text = _("📄 Export Everything"),
        callback = function()

            local report = buildFullReport()

            local path = Export:save(
                   "DoctorBattery",
                      report
             )

            if path then
                UIManager:show(
                    InfoMessage:new{
                        title = _("Export Complete"),
                        text = _("Saved to:\n\n") .. path,
                    }
                )
            else
                UIManager:show(
                    InfoMessage:new{
                        title = _("Export Error"),
                        text = _("Unable to save report."),
                    }
                )
            end

        end,
    },
},

            {
                {
                    text = _("📱 Device"),
                    callback = function()

    exportCategory(
        "Device",
        buildDevice()
    )

end,
                },
            },

            {
                {
                    text = _("🛠 Hardware"),
                    callback = function()
    exportCategory("Hardware", buildHardware())
end,
                },
            },

            {
                {
                    text = _("⚙ CPU"),
                    callback = function()
    exportCategory("CPU", buildCPU())
end,
                },
            },

            {
                {
                    text = _("🧠 Memory"),
                    callback = function()
    exportCategory("Memory", buildMemory())
end,
                },
            },

            {
                {
                    text = _("💽 Storage"),
                    callback = function()
    exportCategory("Storage", buildStorage())
end,
                },
            },

            {
                {
                    text = _("🌐 Network"),
                    callback = function()
    exportCategory("Network", buildNetwork())
end,
                },
            },

            {
                {
                    text = _("ℹ System"),
                    callback = function()
    exportCategory("System", buildSystem())
end,
                },
            },

            {
                {
                    text = _("📖 KOReader"),
                    callback = function()
    exportCategory("KOReader", buildKOReader())
end,
                },
            },

            {
                {
                    text = _("🧩 Plugins"),
                    callback = function()
    exportCategory("Plugins", buildPlugins())
end,
                },
            },

            {
                {
                    text = _("🩹 Patches"),
                    callback = function()
    exportCategory("Patches", buildPatches())
end,
                },
            },

            {
                {
                    text = _("⬅ Back"),
                    callback = function()
                        UIManager:close(dialog)
                        showSystemMenu(info)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)

end

----------------------------------------------------------
-- MENU SYSTEM INFORMATION
----------------------------------------------------------

showSystemMenu = function(info)

    local dialog

    dialog = ButtonDialog:new{

        title = _("🖥 System Information"),

        buttons = {

            {
                {
                    text = _("📱 Device"),
                    callback = function()

UIManager:close(dialog)

    UIManager:show(
        InfoMessage:new{
            title = _("Device"),
            text = buildDevice(),
            dismiss_callback = function()
                showSystemMenu(info)
            end,
        }
    )

end,
                },
            },

{
    {
        text = _("🛠 Hardware"),
        callback = function()

UIManager:close(dialog)

            UIManager:show(
                InfoMessage:new{
                    title = _("Hardware"),
                    text = buildHardware(),
                    dismiss_callback = function()
                        showSystemMenu(info)
                    end,
                }
            )

        end,
    },
},

            {
                {
                    text = _("📦 KOReader"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("KOReader"),
                                text = buildKOReader(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

            {
                {
                    text = _("🧩 Plugins"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("Plugins"),
                                text = buildPlugins(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

            {
                {
                    text = _("🩹 Patches"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("Patches"),
                                text = buildPatches(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

            {
    {
        text = _("💾 Memory"),
        callback = function()

UIManager:close(dialog)

            UIManager:show(
                InfoMessage:new{
                    title = _("Memory"),
                    text = buildMemory(),
                    dismiss_callback = function()
                        showSystemMenu(info)
                    end,
                }
            )

        end,
    },
},

            {
                {
                    text = _("💽 Storage"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("Storage"),
                                text = buildStorage(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

            {
                {
                    text = _("🌐 Network"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("Network"),
                                text = buildNetwork(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

{
    {
        text = _("⚙️ CPU"),
        callback = function()

UIManager:close(dialog)

            UIManager:show(
                InfoMessage:new{
                    title = _("CPU"),
                    text = buildCPU(),
                    dismiss_callback = function()
                        showSystemMenu(info)
                    end,
                }
            )

        end,
    },
},

            {
                {
                    text = _("ℹ️ System"),
                    callback = function()

UIManager:close(dialog)

                        UIManager:show(
                            InfoMessage:new{
                                title = _("System"),
                                text = buildSystem(),
                                dismiss_callback = function()
                                    showSystemMenu(info)
                                end,
                            }
                        )
                    end,
                },
            },

{
    {
        text = _("📤 Export Debug Report"),
        callback = function()

            UIManager:close(dialog)

            showExportMenu(info)

        end,
    },
},

{
    {
        text = _("🔎 Hardware Scan"),
        callback = function()

            UIManager:close(dialog)

            exportHardwareScan()

        end,
    },
},

            {
                {
                    text = _("⬅ Back"),
                    callback = function()
                        UIManager:close(dialog)
                        showMainMenu(info)
                    end,
                },
            },

        },
    }

    UIManager:show(dialog)

end

----------------------------------------------------------
-- PAGINA GENERICA
----------------------------------------------------------

local function showPage(title, text, info)

    UIManager:show(
        InfoMessage:new{
            title = title,
            text = text,
            dismiss_callback = function()
                showMainMenu(info)
            end,
        }
    )

end

----------------------------------------------------------
-- MENU PRINCIPALE
----------------------------------------------------------

showMainMenu = function(info)

    local dialog

    dialog = ButtonDialog:new{

        title = _("🩺 DoctorBattery"),

        buttons = {

            {
                {
                    text = _("📋 Summary"),
                    callback = function()
                        UIManager:close(dialog)
                        showPage(_("Summary"), buildSummary(info), info)
                    end,
                },
            },

            {
                {
                    text = _("🩺 Diagnosis"),
                    callback = function()
                        UIManager:close(dialog)
                        showPage(_("Diagnosis"), buildDiagnosis(info), info)
                    end,
                },
            },

            {
                {
                    text = _("⚙️ Technical Parameters"),
                    callback = function()
                        UIManager:close(dialog)
                        showPage(_("Technical Parameters"), buildTechnical(info), info)
                    end,
                },
            },

            {
                {
                    text = _("🖥 System Information"),
                    callback = function()
                        UIManager:close(dialog)
                        showSystemMenu(info)
                    end,
                },
            },

            {
                {
                    text = _("ℹ️ Information"),
                    callback = function()
                        UIManager:close(dialog)
                        showPage(_("Information"), buildInfo(), info)
                    end,
                },
            },
{
    {
        text = _("🛠 Export Debug Report"),
        callback = function()

            UIManager:close(dialog)

            local path = DataStorage:getDataDir() .. "/doctorbattery_debug.txt"

            local ok, err = Battery:exportDebugReport(path)

            if ok then
                UIManager:show(
                    InfoMessage:new{
                        title = _("Debug Report"),
                        text = _("Debug report saved to:\n\n") .. path,
                    }
                )
            else
                UIManager:show(
                    InfoMessage:new{
                        title = _("Error"),
                        text = err,
                    }
                )
            end

        end,
    },
},

            {
                {
                    text = _("❌ Close"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },

        },
    }

    UIManager:show(dialog)

end

----------------------------------------------------------
-- INIZIALIZZAZIONE PLUGIN
----------------------------------------------------------

function DoctorBattery:init()
    self.ui.menu:registerToMainMenu(self)
end

----------------------------------------------------------
-- MENU KOREADER
----------------------------------------------------------

function DoctorBattery:addToMainMenu(menu_items)

    menu_items.doctorbattery = {

        text = _("DoctorBattery"),
        sorting_hint = "tools",

        callback = function()

    local info = Battery:getInfo()
    info = Diagnosis:analyze(info)

    showMainMenu(info)

end,

    }

end

----------------------------------------------------------
-- FINE FILE
----------------------------------------------------------

return DoctorBattery