-- 2-sui-qs-swipe.lua
-- Swiping down from the top opens KOReader's top menu, and stock KOReader
-- picks the tab from where the swipe starts: right third -> last tab (the
-- main "hamburger" menu), left third -> first tab, middle -> whichever tab
-- was open last. This makes every top swipe open Simple UI's quick settings
-- panel instead. Taps on the top of the screen keep the stock behaviour.
--
-- File manager and reader both choose the tab in _getTabIndexFromLocation,
-- which is wrapped here. The panel tab is found by the _sui_qs_panel flag
-- Simple UI puts on it. In the reader, Simple UI only adds that tab inside
-- onShowMenu, which runs after the tab is chosen, so on the first swipe it's
-- added here through Simple UI's own injectPanelTab (it skips duplicates).
--
-- The Gestures plugin's "Left edge down" and "Right edge down" swipes
-- (brightness and warmth here) cover the outer 1/8 of the screen from top to
-- bottom and come before the menu swipe, so a top swipe starting near an
-- edge changed the light instead of opening the panel. Those two now pass
-- swipes that start in the top menu strip on to the menu.

local logger = require("logger")
local userpatch = require("userpatch")
local Screen = require("device").screen

local EDGE_DOWN = { one_finger_swipe_left_edge_down = true, one_finger_swipe_right_edge_down = true }

-- Whether a swipe starts in the strip where a swipe down opens the top menu.
local function inMenuStrip(ges)
    if not (ges and ges.pos) then return false end
    local zone = G_defaults and G_defaults:readSetting("DTAP_ZONE_MENU")
    local top, height = (zone and zone.y) or 0, (zone and zone.h) or 1 / 8
    local y = ges.pos.y / Screen:getHeight()
    return y >= top and y < top + height
end

local function patchGestures(Gestures)
    if Gestures._kui_qs_swipe then return end
    local orig = Gestures.gestureAction
    if type(orig) ~= "function" then
        logger.warn("qs swipe patch: KOReader changed, Gestures.gestureAction not found")
        return
    end
    Gestures._kui_qs_swipe = true
    Gestures.gestureAction = function(self, action, ges)
        -- Not handled here: KOReader then tries the menu's swipe zone.
        if EDGE_DOWN[action] and inMenuStrip(ges) then return end
        return orig(self, action, ges)
    end
end

local function qsTabIndex(menu)
    if type(menu.tab_item_table) ~= "table" then return nil end
    for i, tab in ipairs(menu.tab_item_table) do
        if tab._sui_qs_panel then return i end
    end
end

local function injectQSTab(menu)
    local QSBar = package.loaded["screens/sui_quicksettings_bar"]
    if not QSBar then return end
    local injectPanelTab = userpatch.getUpValue(QSBar.install, "injectPanelTab")
    if type(injectPanelTab) == "function" then injectPanelTab(menu) end
end

local function patch(Menu)
    if Menu._kui_qs_swipe then return end
    local orig = Menu._getTabIndexFromLocation
    if type(orig) ~= "function" then
        logger.warn("qs swipe patch: KOReader changed, _getTabIndexFromLocation not found")
        return
    end
    Menu._kui_qs_swipe = true
    Menu._getTabIndexFromLocation = function(self, ges)
        -- Also builds tab_item_table when it's missing.
        local index = orig(self, ges)
        if not (ges and ges.ges == "swipe") then return index end
        local ok, qs = pcall(function()
            local i = qsTabIndex(self)
            if not i then
                injectQSTab(self)
                i = qsTabIndex(self)
            end
            return i
        end)
        if not ok then logger.warn("qs swipe patch:", qs) end
        -- No panel tab (Simple UI off, or its QS bar disabled): stock behaviour.
        return ok and qs or index
    end
end

local ok, err = pcall(function()
    patch(require("apps/filemanager/filemanagermenu"))
    patch(require("apps/reader/modules/readermenu"))
end)
if not ok then logger.warn("qs swipe patch:", err) end

userpatch.registerPatchPluginFunc("gestures", function(Gestures)
    -- Runs while plugins load: a failure here must not stop KOReader starting.
    local patched, perr = pcall(patchGestures, Gestures)
    if not patched then logger.warn("qs swipe patch:", perr) end
end)
