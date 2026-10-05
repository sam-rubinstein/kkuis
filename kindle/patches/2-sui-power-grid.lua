-- 2-sui-power-grid.lua
-- Replaces Simple UI's Power menu (a plain button list) with a grid of large
-- round buttons with an icon and a label under each, like a phone power menu.
--
-- Install: copy to koreader/patches/ and restart KOReader.
-- Icons:   koreader/icons/hugeicons15/<name>.svg (black) and
--          koreader/icons/hugeicons15w/<name>.svg (white, for the accent button).
--
-- Simple UI looks actions up by id at tap time, so re-registering "power"
-- through its public QA.register() is enough; Simple UI itself is not edited.

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox      = require("ui/widget/confirmbox")
local Device          = require("device")
local Event           = require("ui/event")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local ImageWidget     = require("ui/widget/imagewidget")
local InfoMessage     = require("ui/widget/infomessage")
local InputContainer  = require("ui/widget/container/inputcontainer")
local Size            = require("ui/size")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local logger          = require("logger")
local _               = require("gettext")

local Screen = Device.screen

local ICON_DIR       = "icons/hugeicons15/"
local ICON_DIR_WHITE = "icons/hugeicons15w/"

-- ── One round button ────────────────────────────────────────────────────────

local PowerButton = InputContainer:extend{
    diameter = nil,
    icon     = nil,     -- icon file name without extension
    label    = nil,
    accent   = false,   -- black circle, white icon
    callback = nil,
}

function PowerButton:init()
    local d = self.diameter
    local icon_size = math.floor(d * 0.36)
    local icon_dir = self.accent and ICON_DIR_WHITE or ICON_DIR
    local circle = FrameContainer:new{
        radius     = math.floor(d / 2),
        bordersize = 0,
        padding    = 0,
        margin     = 0,
        background = self.accent and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_LIGHT_GRAY,
        CenterContainer:new{
            dimen = Geom:new{ w = d, h = d },
            ImageWidget:new{
                file   = icon_dir .. self.icon .. ".svg",
                width  = icon_size,
                height = icon_size,
                alpha  = true,
                is_icon = true,
            },
        },
    }
    self[1] = VerticalGroup:new{
        align = "center",
        circle,
        VerticalSpan:new{ width = Screen:scaleBySize(10) },
        TextWidget:new{
            text = self.label,
            face = Font:getFace("cfont", 22),
        },
    }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function PowerButton:onTap()
    if self.callback then self.callback() end
    return true
end

-- ── The grid dialog ─────────────────────────────────────────────────────────

local PowerGrid = InputContainer:extend{
    buttons  = nil,   -- { { icon, label, accent, callback }, ... }
    on_close = nil,
}

function PowerGrid:init()
    local screen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.dimen = screen

    local diameter = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.2)
    local col_gap  = math.floor(diameter * 0.45)
    local row_gap  = Screen:scaleBySize(22)

    local rows = VerticalGroup:new{ align = "center" }
    local row
    for i, b in ipairs(self.buttons) do
        if i % 2 == 1 then
            if row then
                rows[#rows + 1] = row
                rows[#rows + 1] = VerticalSpan:new{ width = row_gap }
            end
            row = HorizontalGroup:new{ align = "top" }
        else
            row[#row + 1] = HorizontalSpan:new{ width = col_gap }
        end
        local cb = b.callback
        row[#row + 1] = PowerButton:new{
            diameter = diameter,
            icon     = b.icon,
            label    = b.label,
            accent   = b.accent,
            callback = function() self:dismiss(); cb() end,
        }
    end
    if row then rows[#rows + 1] = row end

    self.panel = FrameContainer:new{
        radius     = Screen:scaleBySize(18),
        bordersize = Size.border.window,
        background = Blitbuffer.COLOR_WHITE,
        padding    = Screen:scaleBySize(28),
        rows,
    }
    self[1] = CenterContainer:new{ dimen = screen, self.panel }

    -- Taps outside the panel close it; taps on the panel's padding do nothing.
    self.ges_events = {
        TapClose = { GestureRange:new{ ges = "tap", range = screen } },
    }
end

function PowerGrid:onShow()
    UIManager:setDirty(self, function() return "ui", self.panel.dimen end)
end

function PowerGrid:onTapClose(_arg, ges)
    if self.panel.dimen and ges and ges.pos and ges.pos:intersectWith(self.panel.dimen) then
        return true
    end
    self:dismiss()
    return true
end

function PowerGrid:onClose()
    self:dismiss()
    return true
end

function PowerGrid:dismiss()
    if self._closed then return end
    self._closed = true
    UIManager:close(self, "flashui", self.panel.dimen)
    if self.on_close then self.on_close() end
end

-- ── Actions ─────────────────────────────────────────────────────────────────

local function leave(text, after)
    UIManager._simpleui_exiting = true
    UIManager:show(InfoMessage:new{ text = text, timeout = 3 })
    UIManager:forceRePaint()
    UIManager:nextTick(after)
end

local function buildButtons()
    local buttons = {}
    if Device:canSuspend() then
        buttons[#buttons + 1] = { icon = "moon-02", label = _("Sleep"), accent = true,
            callback = function()
                UIManager:flushSettings()
                UIManager:suspend()
            end }
    end
    if Device:canRestart() then
        buttons[#buttons + 1] = { icon = "refresh", label = _("Restart KOReader"),
            callback = function()
                leave(_("Restarting…"), function()
                    UIManager:broadcastEvent(Event:new("Restart"))
                end)
            end }
    end
    -- KOReader doesn't offer reboot on Kindle; the device's own command works.
    if Device:canReboot() or Device:isKindle() then
        buttons[#buttons + 1] = { icon = "power-service", label = _("Reboot Kindle"),
            callback = function()
                if Device:canReboot() then
                    UIManager:askForReboot()
                    return
                end
                UIManager:show(ConfirmBox:new{
                    text = _("Reboot the Kindle?"),
                    ok_text = _("Reboot"),
                    ok_callback = function()
                        UIManager:flushSettings()
                        leave(_("Rebooting…"), function()
                            os.execute("sync; reboot")
                        end)
                    end,
                })
            end }
    end
    buttons[#buttons + 1] = { icon = "logout-03", label = _("Quit"),
        callback = function()
            leave(_("Quitting…"), function()
                UIManager:broadcastEvent(Event:new("Exit"))
            end)
        end }
    return buttons
end

local function showPowerGrid(plugin)
    if plugin and plugin._power_dialog then return end
    local BB = package.loaded["screens/sui_bottombar"]
    local prev_action = plugin and plugin.active_action
    if BB and plugin then pcall(BB.setTempTabActive, plugin, "power", true, prev_action) end

    local grid
    grid = PowerGrid:new{
        buttons = buildButtons(),
        on_close = function()
            if plugin then plugin._power_dialog = nil end
            if BB and plugin and not UIManager._simpleui_exiting then
                pcall(BB.setTempTabActive, plugin, "power", false, prev_action)
            end
        end,
    }
    if plugin then plugin._power_dialog = grid end
    UIManager:show(grid)
end

-- ── Hook into Simple UI ─────────────────────────────────────────────────────

local function register()
    local QA = package.loaded["features/sui_quickactions"]
    if not QA or not QA.register or QA._power_grid_registered then return false end
    local Config = package.loaded["infra/sui_config"]
    QA.register{
        id    = "power",
        label = _("Power"),
        icon  = Config and Config.ICON and Config.ICON.power or nil,
        is_in_place = true,
        is_async_in_place = true,
        execute = function(ctx)
            local plugin = ctx and ctx.plugin
            if not plugin then
                local RUI = package.loaded["apps/reader/readerui"]
                local FM  = package.loaded["apps/filemanager/filemanager"]
                plugin = (FM and FM.instance and FM.instance._simpleui_plugin)
                      or (RUI and RUI.instance and RUI.instance.simpleui)
            end
            showPowerGrid(plugin)
        end,
    }
    QA.showPowerDialog = showPowerGrid
    QA._power_grid_registered = true
    logger.info("power grid patch: registered")
    return true
end

-- Simple UI loads its modules while the file manager / reader starts, after
-- user patches run, so register once those exist.
local function hook(module_name)
    local ok, Module = pcall(require, module_name)
    if not ok or not Module or not Module.init then return end
    local orig_init = Module.init
    Module.init = function(...)
        local ret = orig_init(...)
        if not register() then UIManager:nextTick(register) end
        return ret
    end
end

hook("apps/filemanager/filemanager")
hook("apps/reader/readerui")
