-- kindle/patches/2-sui-qs-swipe.lua against stand-ins for KOReader's top
-- menus and the Gestures plugin: every swipe down from the top strip opens
-- Simple UI's quick settings tab, including swipes that start on the left
-- or right edge, which the Gestures plugin would otherwise take for its
-- "Left/Right edge down" gestures (brightness, warmth).

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PATCH = here .. "/../kindle/patches/2-sui-qs-swipe.lua"

local SCREEN_W, SCREEN_H = 1272, 1696 -- Paperwhite 12th gen

local warnings, plugin_patches

-- A top menu like KOReader's: tabs, the last one being the main menu, and
-- the stock tab choice (left third, right third, else the last used).
local function fakeMenu()
    local Menu = {}
    function Menu._getTabIndexFromLocation(self, ges)
        if not ges then return 1 end
        if ges.pos.x > SCREEN_W * 2 / 3 then return #self.tab_item_table end
        if ges.pos.x < SCREEN_W / 3 then return 1 end
        return 1
    end
    return Menu
end

local function install()
    warnings, plugin_patches = {}, {}
    package.loaded["logger"] = { warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end }
    package.loaded["userpatch"] = {
        getUpValue = function() end,
        registerPatchPluginFunc = function(name, fn) plugin_patches[name] = fn end,
    }
    package.loaded["device"] = { screen = { getWidth = function() return SCREEN_W end,
                                            getHeight = function() return SCREEN_H end } }
    _G.G_defaults = { readSetting = function(_, key)
        if key == "DTAP_ZONE_MENU" then return { x = 0, y = 0, w = 1, h = 1 / 8 } end
    end }
    local FMMenu, ReaderMenu = fakeMenu(), fakeMenu()
    package.loaded["apps/filemanager/filemanagermenu"] = FMMenu
    package.loaded["apps/reader/modules/readermenu"] = ReaderMenu
    package.loaded["screens/sui_quicksettings_bar"] = nil
    dofile(PATCH)
    return FMMenu, ReaderMenu
end

-- The Gestures plugin, patched the way userpatch does it on load.
local function gestures()
    local done = {}
    local Gestures = {}
    function Gestures.gestureAction(_self, action, _ges)
        done[#done + 1] = action
        return true
    end
    assert(plugin_patches.gestures, "patch did not register for the gestures plugin")
    plugin_patches.gestures(Gestures)
    return Gestures, done
end

local function swipe(x, y) return { ges = "swipe", direction = "south", pos = { x = x, y = y } } end

local function menuWithQS()
    return { tab_item_table = { { name = "a" }, { _sui_qs_panel = true }, { name = "main" } } }
end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.top_swipe_on_the_right_opens_quick_settings()
    local _, ReaderMenu = install()
    local menu = setmetatable(menuWithQS(), { __index = ReaderMenu })
    assert(menu:_getTabIndexFromLocation(swipe(SCREEN_W - 200, 40)) == 2)
    assert(#warnings == 0, table.concat(warnings, "; "))
end

function tests.right_edge_swipe_from_the_top_is_left_to_the_menu()
    install()
    local Gestures, done = gestures()
    local handled = Gestures:gestureAction("one_finger_swipe_right_edge_down", swipe(SCREEN_W - 30, 40))
    assert(not handled, "the edge gesture took the top swipe")
    assert(#done == 0, "warmth changed")
end

function tests.left_edge_swipe_from_the_top_is_left_to_the_menu()
    install()
    local Gestures, done = gestures()
    assert(not Gestures:gestureAction("one_finger_swipe_left_edge_down", swipe(30, 100)))
    assert(#done == 0, "brightness changed")
end

function tests.edge_swipes_below_the_top_strip_still_work()
    install()
    local Gestures, done = gestures()
    assert(Gestures:gestureAction("one_finger_swipe_right_edge_down", swipe(SCREEN_W - 30, SCREEN_H / 2)))
    assert(Gestures:gestureAction("one_finger_swipe_right_edge_up", swipe(SCREEN_W - 30, 40)))
    assert(Gestures:gestureAction("tap_top_right_corner", { ges = "tap", pos = { x = SCREEN_W - 10, y = 10 } }))
    assert(#done == 3, "actions run: " .. #done)
end

-- ── Runner ──────────────────────────────────────────────────────────────────

local names = {}
for name in pairs(tests) do table.insert(names, name) end
table.sort(names)
local failed = 0
for _, name in ipairs(names) do
    local ok, err = pcall(tests[name])
    if ok then print("ok   " .. name)
    else failed = failed + 1; print("FAIL " .. name .. "\n    " .. tostring(err)) end
end
print(string.format("qs_swipe_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
