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

local ok, err = pcall(function()
    patch(require("apps/filemanager/filemanagermenu"))
    patch(require("apps/reader/modules/readermenu"))
end)
if not ok then logger.warn("qs swipe patch:", err) end
