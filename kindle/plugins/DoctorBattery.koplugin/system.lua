local DeviceInfo = require("system.device")
local HardwareInfo = require("system.hardware")
local MemoryInfo = require("system.memory")
local StorageInfo = require("system.storage")
local KOReaderInfo = require("system.koreader")
local NetworkInfo = require("system.network")
local SystemInfo = require("system.systeminfo")
local CPUInfo = require("system.cpu")
local PluginsInfo = require("system.plugins")
local KOReaderInfo = require("system.koreader")
local PatchesInfo = require("system.patches")

local System = {}

--------------------------------------------------
-- Device information
--------------------------------------------------

function System:getDeviceInfo()
    return DeviceInfo:getInfo()
end

--------------------------------------------------
-- Hardware information
--------------------------------------------------

function System:getHardwareInfo()
    return HardwareInfo:getInfo()
end

--------------------------------------------------
-- Memory information
--------------------------------------------------

function System:getMemoryInfo()
    return MemoryInfo:getInfo()
end

--------------------------------------------------
-- Storage information
--------------------------------------------------

function System:getStorageInfo()
    return StorageInfo:getInfo()
end

--------------------------------------------------
-- KOReader information
--------------------------------------------------

function System:getKOReaderInfo()
    return KOReaderInfo:getInfo()
end

--------------------------------------------------
-- Network information
--------------------------------------------------

function System:getNetworkInfo()
    return NetworkInfo:getInfo()
end

--------------------------------------------------
-- System information
--------------------------------------------------

function System:getSystemInfo()
    return SystemInfo:getInfo()
end

--------------------------------------------------
-- CPU information
--------------------------------------------------

function System:getCPUInfo()
    return CPUInfo:getInfo()
end

--------------------------------------------------
-- Plugins information
--------------------------------------------------

function System:getPluginsInfo()
    return PluginsInfo:getInfo()
end

--------------------------------------------------
-- KOReader information
--------------------------------------------------

function System:getKOReaderInfo()
    return KOReaderInfo:getInfo()
end

--------------------------------------------------
-- Patches
--------------------------------------------------

function System:getPatchesInfo()
    return PatchesInfo:getInfo()
end

return System