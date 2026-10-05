-- 2-sui-frontlight-min.lua
-- Simple UI's quick settings panel (swipe down from the top) has
-- [−] [slider] [＋] [Max] for the frontlight. This adds [Min] in front:
-- frontlight at its lowest level, i.e. off.
--
-- Simple UI builds the panel in a local function (buildPanel in
-- screens/sui_quicksettings_bar.lua); it's wrapped through the upvalues of
-- QSBar.install -> patchTouchMenu, and the frontlight row is found next to
-- the slider Simple UI hands back in its refs. The slider gets narrower by
-- the button's width so the row keeps its size.

local Button = require("ui/widget/button")
local Device = require("device")
local HorizontalSpan = require("ui/widget/horizontalspan")
local logger = require("logger")
local userpatch = require("userpatch")
local _ = require("gettext")

local Screen = Device.screen

-- The widget in `tree` whose direct children include `child`.
local function findParent(tree, child)
    if type(tree) ~= "table" then return nil end
    for i = 1, #tree do
        if tree[i] == child then return tree end
        local found = findParent(tree[i], child)
        if found then return found end
    end
end

local function addMinButton(panel, refs, touch_menu)
    if not (refs and refs.fl_progress and refs.setBrightness and refs.fl_state) then return end
    local row = findParent(panel, refs.fl_progress)
    if not row then return end
    local gap = Screen:scaleBySize(4)       -- Simple UI's slider_gap
    local btn_w = Screen:scaleBySize(50)    -- same as its Max button
    local min_btn = Button:new{
        text = _("Min"),
        width = btn_w,
        show_parent = touch_menu.show_parent,
        callback = function() refs.setBrightness(refs.fl_state.min) end,
    }
    table.insert(row, 1, HorizontalSpan:new{ width = gap })
    table.insert(row, 1, min_btn)
    refs.fl_progress.width = refs.fl_progress.width - btn_w - gap
    refs.fl_progress.dimen = nil
    if row.resetLayout then row:resetLayout() end
end

local function install()
    local QSBar = package.loaded["screens/sui_quicksettings_bar"]
    if not QSBar or QSBar._kui_min_button then return end
    local patchTouchMenu = userpatch.getUpValue(QSBar.install, "patchTouchMenu")
    if type(patchTouchMenu) ~= "function" then
        logger.warn("frontlight min patch: Simple UI changed, patchTouchMenu not found")
        return
    end
    local buildPanel, idx = userpatch.getUpValue(patchTouchMenu, "buildPanel")
    if type(buildPanel) ~= "function" then
        logger.warn("frontlight min patch: Simple UI changed, buildPanel not found")
        return
    end
    QSBar._kui_min_button = true
    -- The closures that call buildPanel share this upvalue, so they get the wrapper.
    userpatch.replaceUpValue(patchTouchMenu, idx, function(touch_menu, ...)
        local panel, refs = buildPanel(touch_menu, ...)
        local ok, err = pcall(addMinButton, panel, refs, touch_menu)
        if not ok then logger.warn("frontlight min patch:", err) end
        return panel, refs
    end)
end

userpatch.registerPatchPluginFunc("simpleui", function()
    -- Anything going wrong here must not stop KOReader from starting.
    local ok, err = pcall(install)
    if not ok then logger.warn("frontlight min patch:", err) end
end)
