-- 2-sui-frontlight-min.lua
-- Simple UI's quick settings panel (swipe down from the top) has
-- [−] [slider] [＋] [Max] for the frontlight, and the same row for warmth
-- on Kindles with a warm light. This adds [Min] in front of both:
-- frontlight at its lowest level (off), warmth at its coolest.
--
-- Simple UI builds the panel in a local function (buildPanel in
-- screens/sui_quicksettings_bar.lua); it's wrapped through the upvalues of
-- QSBar.install -> patchTouchMenu, and the frontlight row is found next to
-- the slider Simple UI hands back in its refs. Simple UI doesn't hand back
-- the warmth row, so it's found by its step buttons (a ButtonProgressWidget),
-- and its Min reuses the setWarmth closure behind the row's buttons, so
-- −/＋ carry on from the new value. Each slider gets narrower by the
-- button's width so the rows keep their size.

local Button = require("ui/widget/button")
local ButtonProgressWidget = require("ui/widget/buttonprogresswidget")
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

-- The first widget in `tree` made by `class`.
local function findInstance(tree, class)
    if type(tree) ~= "table" then return nil end
    if getmetatable(tree) == class then return tree end
    for i = 1, #tree do
        local found = findInstance(tree[i], class)
        if found then return found end
    end
end

-- Puts [Min] in front of `row` and narrows `slider` so the row keeps its width.
local function prependMin(row, slider, touch_menu, callback)
    local gap = Screen:scaleBySize(4)       -- Simple UI's slider_gap
    local btn_w = Screen:scaleBySize(50)    -- same as its Max button
    local min_btn = Button:new{
        text = _("Min"),
        width = btn_w,
        show_parent = touch_menu.show_parent,
        callback = callback,
    }
    min_btn._kui_min = true
    table.insert(row, 1, HorizontalSpan:new{ width = gap })
    table.insert(row, 1, min_btn)
    slider.width = slider.width - btn_w - gap
    slider.dimen = nil
end

local function addMinButton(panel, refs, touch_menu)
    if not (refs and refs.fl_progress and refs.setBrightness and refs.fl_state) then return end
    local row = findParent(panel, refs.fl_progress)
    if not row then return end
    prependMin(row, refs.fl_progress, touch_menu, function() refs.setBrightness(refs.fl_state.min) end)
    if row.resetLayout then row:resetLayout() end
end

local function addWarmthMinButton(panel, touch_menu)
    local steps = findInstance(panel, ButtonProgressWidget)
    local row = steps and findParent(panel, steps)
    if not row then return end   -- no warm light, or the warmth slider is off
    -- Found by closure, not label: Simple UI translates its own labels.
    local setWarmth, nl
    for i = 1, #row do
        if row[i]._kui_min then return end
        if type(row[i].callback) == "function" then
            setWarmth = userpatch.getUpValue(row[i].callback, "setWarmth")
            nl = userpatch.getUpValue(row[i].callback, "nl")
            if type(setWarmth) == "function" and type(nl) == "table" then break end
        end
    end
    if type(setWarmth) ~= "function" or type(nl) ~= "table" then
        logger.warn("frontlight min patch: Simple UI changed, warmth buttons not found")
        return
    end
    prependMin(row, steps, touch_menu, function() setWarmth(nl.min) end)
    -- The step buttons are laid out when built, so rebuild them at the new width.
    steps:update()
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
        ok, err = pcall(addWarmthMinButton, panel, touch_menu)
        if not ok then logger.warn("frontlight min patch:", err) end
        return panel, refs
    end)
end

userpatch.registerPatchPluginFunc("simpleui", function()
    -- Anything going wrong here must not stop KOReader from starting.
    local ok, err = pcall(install)
    if not ok then logger.warn("frontlight min patch:", err) end
end)
