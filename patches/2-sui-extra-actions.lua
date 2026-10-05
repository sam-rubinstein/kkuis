-- 2-sui-extra-actions.lua
-- Adds Simple UI quick actions that work reliably from inside a book:
--   close_book      close the book and show the Simple UI home screen
--   open_bookshelf  open the Bookshelf plugin (instead of KOReader's library)
--   airplane_toggle toggle airplanemode.koplugin without leaving the book
--   sleep           put the device to sleep (same as the power button)
-- and tiles for the home screen's last page:
--   kui_cleanup     delete finished books and chapters (2-manga-cleanup.lua)
--   kui_insights    Reading Insights
--   kui_battery     DoctorBattery (action from 2-doctorbattery-action.lua)
--
-- Why not Simple UI "custom" actions: inside a book Simple UI runs those by
-- closing the book, waiting 0.05 s and replaying the action on the new file
-- manager. When closing takes longer (mid-book) the replay is silently
-- dropped. These run directly instead.
--
-- Simple UI drops unknown action ids from its bars while it starts, so the
-- actions are registered the moment its quick-actions module is loaded.

local Event     = require("ui/event")
local UIManager = require("ui/uimanager")
local logger    = require("logger")
local _         = require("gettext")

local ICONS = "/mnt/us/koreader/settings/simpleui/sui_icons/hg-"

local function liveUIs()
    local RUI = package.loaded["apps/reader/readerui"]
    local FM  = package.loaded["apps/filemanager/filemanager"]
    return RUI and RUI.instance, FM and FM.instance
end

-- Close whichever top menu (reader or file manager) the button was tapped in.
local function closeMenus(rui, fm)
    if rui and rui.menu and rui.menu.onCloseReaderMenu then
        pcall(rui.menu.onCloseReaderMenu, rui.menu)
    end
    if fm and fm.menu and fm.menu.onCloseFileManagerMenu then
        pcall(fm.menu.onCloseFileManagerMenu, fm.menu)
    end
end

local function simpleuiPlugin(ctx, rui, fm)
    return (ctx and ctx.plugin) or (fm and fm._simpleui_plugin) or (rui and rui.simpleui)
end

local function closeBook(ctx)
    local rui, fm = liveUIs()
    local plugin = simpleuiPlugin(ctx, rui, fm)
    closeMenus(rui, fm)
    UIManager:scheduleIn(0, function()
        if rui then
            local ok, Patches = pcall(require, "infra/sui_patches")
            if ok and Patches and Patches.closeReaderToHomescreen then
                Patches.closeReaderToHomescreen(plugin, false)
                return
            end
        end
        if plugin and plugin.onSimpleUIGoHomescreen then plugin:onSimpleUIGoHomescreen() end
    end)
end

local function openBookshelf(_ctx)
    local rui, fm = liveUIs()
    closeMenus(rui, fm)
    UIManager:scheduleIn(0, function()
        local ui = rui or fm
        local shelf = ui and ui.bookshelf
        if shelf and shelf.onSetBookshelf then
            shelf:onSetBookshelf(true)
        else
            UIManager:broadcastEvent(Event:new("SetBookshelf", true))
        end
    end)
end

local function toggleAirplane(_ctx)
    local ok, Dispatcher = pcall(require, "dispatcher")
    if ok and Dispatcher then
        Dispatcher:execute({ airplanemode_toggle = true })
    end
end

-- Close the menu first so it's gone when the device wakes up, then suspend
-- the way Simple UI's own power dialog does.
local function sleep(_ctx)
    local Device = require("device")
    if not Device:canSuspend() then return end
    local rui, fm = liveUIs()
    closeMenus(rui, fm)
    UIManager:scheduleIn(0, function()
        UIManager:flushSettings()
        UIManager:suspend()
    end)
end

-- "Clean up" tile: patches/2-manga-cleanup.lua does the work.
local function cleanup(_ctx)
    local Cleanup = package.loaded["kindle_ui_cleanup"]
    if Cleanup then Cleanup.cleanupFinished() end
end

-- Tile that runs a dispatcher action (Insights, DoctorBattery).
local function dispatch(action)
    return function(_ctx)
        local ok, Dispatcher = pcall(require, "dispatcher")
        if ok and Dispatcher then
            Dispatcher:execute({ [action] = true })
        end
    end
end

local function register(QA)
    if QA._extra_actions_registered then return end
    QA._extra_actions_registered = true
    QA.register{
        id = "close_book", label = _("Close book"),
        icon = ICONS .. "logout-square-01.svg",
        is_in_place = true, execute = closeBook,
    }
    QA.register{
        id = "open_bookshelf", label = _("Library"),
        icon = ICONS .. "bookshelf-02.svg",
        is_in_place = true, execute = openBookshelf,
    }
    QA.register{
        id = "airplane_toggle", label = _("Airplane"),
        icon = ICONS .. "airplane-mode.svg",
        is_in_place = true, execute = toggleAirplane,
    }
    QA.register{
        id = "sleep", label = _("Sleep"),
        icon = ICONS .. "moon-02.svg",
        is_in_place = true, execute = sleep,
    }
    QA.register{
        id = "kui_cleanup", label = _("Clean up"),
        icon = ICONS .. "delete-02.svg",
        is_in_place = true, execute = cleanup,
    }
    QA.register{
        id = "kui_insights", label = _("Insights"),
        icon = ICONS .. "waterfall-up-02.svg",
        is_in_place = true, execute = dispatch("reading_insights_popup"),
    }
    QA.register{
        id = "kui_battery", label = _("Battery"),
        icon = ICONS .. "stethoscope.svg",
        is_in_place = true, execute = dispatch("doctorbattery_show"),
    }
    logger.info("extra actions patch: registered close_book, open_bookshelf, airplane_toggle, sleep,",
        "kui_cleanup, kui_insights, kui_battery")
end

-- Register as soon as Simple UI first requires its quick-actions module.
local orig_require = require
require = function(name, ...)
    local mod = orig_require(name, ...)
    if name == "features/sui_quickactions" and type(mod) == "table" and mod.register then
        local ok, err = pcall(register, mod)
        if not ok then logger.warn("extra actions patch:", err) end
        require = orig_require
    end
    return mod
end
