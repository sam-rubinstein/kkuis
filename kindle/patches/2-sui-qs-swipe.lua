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
-- edge changed the light instead of opening the panel. Simple UI also forwards
-- fullscreen side swipes directly to Gestures and consumes configured actions
-- even if gestureAction returns nil. Open the menu directly for top swipes:
-- returning nil alone cannot pass these forwarded swipes on to the menu.

local logger = require("logger")
local userpatch = require("userpatch")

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

local EDGE_DOWN = { one_finger_swipe_left_edge_down = true, one_finger_swipe_right_edge_down = true }

local function showQSForEdge(ui, ges)
    local menu = ui and ui.menu
    if not menu or menu.activation_menu == "tap" then return end
    -- ReaderMenu delegates zones to ReaderUI; FileManagerMenu owns its zones.
    -- Match the live GestureRange so custom zones and rotation work on every
    -- screen size, including swipes forwarded by the Simple UI homescreen.
    local owner, prefix = menu, "filemanager_"
    if ui._zones and ui._zones.readermenu_swipe then
        owner, prefix = ui, "readermenu_"
    end
    for _, suffix in ipairs({ "swipe", "ext_swipe" }) do
        local zone = owner._zones and owner._zones[prefix .. suffix]
        if zone and zone.gs_range:match(ges) then
            menu:_getTabIndexFromLocation(ges) -- build tabs and inject the panel on first use
            if qsTabIndex(menu) then return zone.handler(ges) end
            return
        end
    end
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
        if EDGE_DOWN[action] and ges and ges.ges == "swipe" and ges.direction == "south" then
            local ok, handled = pcall(showQSForEdge, self.ui, ges)
            if not ok then logger.warn("qs swipe patch:", handled) end
            if ok and handled then return true end
        end
        -- Keep assigned actions when the panel is off or the menu declines.
        return orig(self, action, ges)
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
